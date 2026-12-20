// Pointer/touch interactions on the canvas: add/move/delete nodes, draw edges,
// select edges, pan and zoom. The editor never mutates the graph itself except
// for live node dragging; every structural change goes through callbacks so
// the app can record undo snapshots and recompute the algorithm.

const CLICK_SLOP = 4; // px of movement that still counts as a click
const LONG_PRESS_MS = 550;

export class Editor {
  /**
   * @param {SVGSVGElement} svg
   * @param {import('./render.js').Renderer} renderer
   * @param {object} hooks callbacks: getGraph, getMode, onAddNode(x, y), onAddEdge(u, v),
   *   onMoveStart(id), onMove(id), onMoveEnd(id, moved), onSelect(sel|null), onEdgeClick(key, clientX, clientY),
   *   onDelete(sel), onContextMenu(id, clientX, clientY), onViewChange(), onPendingEdge(id|null)
   */
  constructor(svg, renderer, hooks) {
    this.svg = svg;
    this.r = renderer;
    this.hooks = hooks;
    this.pointers = new Map();
    this.drag = null;
    this.pendingEdgeFrom = null;
    this.pinch = null;
    this.longPress = null;

    svg.addEventListener('pointerdown', (e) => this.down(e));
    svg.addEventListener('pointermove', (e) => this.move(e));
    svg.addEventListener('pointerup', (e) => this.up(e));
    svg.addEventListener('pointercancel', (e) => this.cancel(e));
    svg.addEventListener('lostpointercapture', (e) => {
      if (this.pointers.has(e.pointerId)) this.cancel(e);
    });
    svg.addEventListener('wheel', (e) => this.wheel(e), { passive: false });
    svg.addEventListener('contextmenu', (e) => this.context(e));
  }

  hit(e) {
    const t = e.target;
    const nodeEl = t.closest && t.closest('g.node');
    if (nodeEl && this.svg.contains(nodeEl)) return { type: 'node', id: Number(nodeEl.dataset.id) };
    const edgeEl = t.closest && t.closest('g.edge');
    if (edgeEl && this.svg.contains(edgeEl)) return { type: 'edge', key: edgeEl.dataset.key };
    return { type: 'empty' };
  }

  /** Node under a client point (used while drawing an edge, when the target is the capturing svg). */
  nodeAt(clientX, clientY) {
    const els = document.elementsFromPoint ? document.elementsFromPoint(clientX, clientY) : [];
    for (const el of els) {
      const n = el.closest && el.closest('g.node');
      if (n && this.svg.contains(n)) return Number(n.dataset.id);
    }
    // Fallback: nearest node within its radius.
    const p = this.r.screenToWorld(clientX, clientY);
    const g = this.hooks.getGraph();
    let best = null;
    let bestD = Infinity;
    for (const n of g.nodes.values()) {
      const d = Math.hypot(n.x - p.x, n.y - p.y);
      if (d < bestD && d <= this.r.radius(n.id) + 4) {
        best = n.id;
        bestD = d;
      }
    }
    return best;
  }

  setPendingEdge(id) {
    this.pendingEdgeFrom = id;
    if (this.hooks.onPendingEdge) this.hooks.onPendingEdge(id);
  }

  clearLongPress() {
    if (this.longPress) clearTimeout(this.longPress.timer);
    this.longPress = null;
  }

  down(e) {
    if (e.button === 2) return; // handled by contextmenu
    if (e.pointerType === 'mouse' && e.button !== 0) return;
    if (document.activeElement !== this.svg && this.svg.focus) this.svg.focus({ preventScroll: true });
    this.pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
    try {
      this.svg.setPointerCapture(e.pointerId);
    } catch {
      /* not capturable (synthetic event) */
    }
    if (this.pointers.size === 2) {
      // Two fingers: switch to pinch-zoom, abandon the single-pointer gesture.
      this.clearLongPress();
      if (this.drag && this.drag.kind === 'node' && this.drag.moved) this.hooks.onMoveEnd(this.drag.id, true);
      this.drag = null;
      this.r.showPreview(null);
      const [a, b] = [...this.pointers.values()];
      this.pinch = { dist: Math.hypot(a.x - b.x, a.y - b.y) || 1 };
      return;
    }
    if (this.pointers.size > 2) return;
    const h = this.hit(e);
    const mode = this.hooks.getMode();
    const start = { x: e.clientX, y: e.clientY };
    if (h.type === 'node') {
      e.preventDefault();
      if (mode === 'edge' || e.shiftKey) {
        const g = this.hooks.getGraph();
        const n = g.node(h.id);
        this.drag = { kind: 'edge', from: h.id, start, moved: false, origin: { x: n.x, y: n.y } };
      } else {
        const g = this.hooks.getGraph();
        const n = g.node(h.id);
        const w = this.r.screenToWorld(e.clientX, e.clientY);
        this.drag = { kind: 'node', id: h.id, start, moved: false, offset: { x: n.x - w.x, y: n.y - w.y }, mode };
      }
      if (e.pointerType !== 'mouse') {
        this.longPress = {
          timer: setTimeout(() => {
            if (this.drag && !this.drag.moved) {
              const id = this.drag.kind === 'node' ? this.drag.id : this.drag.from;
              this.drag = null;
              this.r.showPreview(null);
              this.hooks.onContextMenu(id, start.x, start.y);
            }
          }, LONG_PRESS_MS),
        };
      }
    } else if (h.type === 'edge') {
      this.drag = { kind: 'edgeclick', key: h.key, start, moved: false, mode };
    } else {
      this.drag = { kind: 'pan', start, last: start, moved: false, mode };
    }
  }

  move(e) {
    if (!this.pointers.has(e.pointerId)) return;
    const prev = this.pointers.get(e.pointerId);
    this.pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
    if (this.pinch && this.pointers.size === 2) {
      const [a, b] = [...this.pointers.values()];
      const dist = Math.hypot(a.x - b.x, a.y - b.y) || 1;
      this.r.zoomAt(dist / this.pinch.dist, (a.x + b.x) / 2, (a.y + b.y) / 2);
      // Pan by the midpoint movement of the finger that moved (half of it).
      this.r.pan((e.clientX - prev.x) / 2, (e.clientY - prev.y) / 2);
      this.pinch.dist = dist;
      this.hooks.onViewChange();
      return;
    }
    const d = this.drag;
    if (!d) return;
    if (!d.moved && Math.hypot(e.clientX - d.start.x, e.clientY - d.start.y) > CLICK_SLOP) {
      d.moved = true;
      this.clearLongPress();
      if (d.kind === 'node') this.hooks.onMoveStart(d.id);
    }
    if (!d.moved) return;
    if (d.kind === 'node') {
      const w = this.r.screenToWorld(e.clientX, e.clientY);
      this.hooks.getGraph().moveNode(d.id, w.x + d.offset.x, w.y + d.offset.y);
      this.hooks.onMove(d.id);
    } else if (d.kind === 'edge') {
      const w = this.r.screenToWorld(e.clientX, e.clientY);
      this.r.showPreview(d.origin, w);
    } else if (d.kind === 'pan') {
      this.r.pan(e.clientX - d.last.x, e.clientY - d.last.y);
      d.last = { x: e.clientX, y: e.clientY };
      this.hooks.onViewChange();
    }
  }

  up(e) {
    if (!this.pointers.has(e.pointerId)) return;
    this.pointers.delete(e.pointerId);
    this.clearLongPress();
    if (this.pinch) {
      if (this.pointers.size < 2) this.pinch = null;
      return;
    }
    const d = this.drag;
    this.drag = null;
    if (!d) return;
    const mode = this.hooks.getMode();
    if (d.kind === 'node') {
      if (d.moved) {
        this.hooks.onMoveEnd(d.id, true);
      } else if (mode === 'delete') {
        this.hooks.onDelete({ type: 'node', id: d.id });
      } else {
        this.hooks.onSelect({ type: 'node', id: d.id });
      }
    } else if (d.kind === 'edge') {
      this.r.showPreview(null);
      if (d.moved) {
        const to = this.nodeAt(e.clientX, e.clientY);
        if (to !== null && to !== d.from) this.hooks.onAddEdge(d.from, to);
        this.setPendingEdge(null);
      } else if (this.pendingEdgeFrom !== null && this.pendingEdgeFrom !== d.from) {
        // Tap-tap edge creation (edge mode on touch screens / keyboardless use).
        this.hooks.onAddEdge(this.pendingEdgeFrom, d.from);
        this.setPendingEdge(null);
      } else if (this.pendingEdgeFrom === d.from) {
        this.setPendingEdge(null);
      } else {
        this.setPendingEdge(d.from);
      }
    } else if (d.kind === 'edgeclick') {
      if (d.moved) return;
      if (mode === 'delete') {
        this.hooks.onDelete({ type: 'edge', key: d.key });
      } else {
        this.hooks.onSelect({ type: 'edge', key: d.key });
        this.hooks.onEdgeClick(d.key, e.clientX, e.clientY);
      }
    } else if (d.kind === 'pan') {
      if (d.moved) return;
      if (this.pendingEdgeFrom !== null) {
        this.setPendingEdge(null);
        return;
      }
      if (mode === 'select') {
        const w = this.r.screenToWorld(e.clientX, e.clientY);
        this.hooks.onAddNode(w.x, w.y);
      } else {
        this.hooks.onSelect(null);
      }
    }
  }

  cancel(e) {
    this.pointers.delete(e.pointerId);
    this.clearLongPress();
    if (this.pointers.size < 2) this.pinch = null;
    const d = this.drag;
    this.drag = null;
    this.r.showPreview(null);
    if (d && d.kind === 'node' && d.moved) this.hooks.onMoveEnd(d.id, true);
  }

  wheel(e) {
    e.preventDefault();
    const delta = e.deltaMode === 1 ? e.deltaY * 16 : e.deltaY;
    this.r.zoomAt(Math.exp(-delta * 0.0015), e.clientX, e.clientY);
    this.hooks.onViewChange();
  }

  context(e) {
    e.preventDefault();
    const h = this.hit(e);
    if (h.type === 'node') this.hooks.onContextMenu(h.id, e.clientX, e.clientY);
  }
}
