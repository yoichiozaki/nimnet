// SVG renderer for a graph plus one algorithm frame. Elements are reused
// between frames (keyed by node id / edge key) and attributes are only written
// when they change, so stepping through frames stays cheap even for ~100 nodes.
// Visual state is expressed through CSS classes (see css/style.css), colours
// come from the Okabe–Ito colour-blind-safe palette, and every state also has
// a non-colour cue (ring style, dash pattern or width).

const SVGNS = 'http://www.w3.org/2000/svg';

export const PALETTE = ['#E69F00', '#56B4E9', '#009E73', '#F0E442', '#0072B2', '#D55E00', '#CC79A7', '#999999'];
export const NODE_R = 17;
const ARROW_L = 11;
const ARROW_W = 5.5;
const CURVE = 24;

let uid = 0;

function el(name, attrs = {}, parent = null) {
  const e = document.createElementNS(SVGNS, name);
  for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, v);
  if (parent) parent.appendChild(e);
  return e;
}

/** setAttribute that skips DOM writes when the value did not change. */
function sa(e, name, value) {
  const cache = e.__attrs || (e.__attrs = {});
  const v = String(value);
  if (cache[name] === v) return;
  cache[name] = v;
  e.setAttribute(name, v);
}

function setText(e, text) {
  const v = text === null || text === undefined ? '' : String(text);
  if (e.__text === v) return;
  e.__text = v;
  e.textContent = v;
}

function setClass(e, cls) {
  if (e.__cls === cls) return;
  e.__cls = cls;
  e.setAttribute('class', cls);
}

function setStyle(e, prop, value) {
  const cache = e.__style || (e.__style = {});
  const v = value === null || value === undefined ? '' : String(value);
  if (cache[prop] === v) return;
  cache[prop] = v;
  if (v === '') e.style.removeProperty(prop);
  else e.style.setProperty(prop, v);
}

/** Relative luminance of a #rrggbb colour. */
export function luminance(hex) {
  const n = parseInt(hex.slice(1), 16);
  const ch = [(n >> 16) & 255, (n >> 8) & 255, n & 255].map((c) => {
    const s = c / 255;
    return s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * ch[0] + 0.7152 * ch[1] + 0.0722 * ch[2];
}

/** Text colour (dark or white) with the better contrast on a palette colour. */
export function textOn(hex) {
  const L = luminance(hex);
  const contrastWhite = 1.05 / (L + 0.05);
  const contrastDark = (L + 0.05) / (luminance('#111111') + 0.05);
  return contrastDark >= contrastWhite ? '#111111' : '#ffffff';
}

/** Palette entry for a categorical index: base colour + pattern kind (0 = solid). */
export function paletteEntry(i) {
  const idx = Math.abs(Math.trunc(Number(i) || 0));
  return { color: PALETTE[idx % PALETTE.length], pattern: Math.floor(idx / PALETTE.length) % 5 };
}

function shortLabel(label) {
  return label.length <= 3;
}

export class Renderer {
  constructor(svg, { compact = false } = {}) {
    this.svg = svg;
    this.compact = compact;
    this.uid = ++uid;
    this.graph = null;
    this.frame = null;
    this.showResidual = false;
    this.selection = null;
    this.source = null;
    this.target = null;
    this.hover = null;
    this.view = { x: 0, y: 0, k: 1 };
    this.nodeEls = new Map();
    this.edgeEls = new Map();
    this.resEls = new Map();
    this.patterns = new Set();
    svg.classList.add('graph-svg');
    if (compact) svg.classList.add('compact');
    this.defs = el('defs', {}, svg);
    this.viewport = el('g', { class: 'viewport' }, svg);
    this.edgeLayer = el('g', { class: 'edges' }, this.viewport);
    this.resLayer = el('g', { class: 'residual' }, this.viewport);
    this.nodeLayer = el('g', { class: 'nodes' }, this.viewport);
    this.overlay = el('g', { class: 'overlay' }, this.viewport);
    this.preview = el('path', { class: 'edge-preview', d: '' }, this.overlay);
    this.applyView();
  }

  // ----- view transform -----------------------------------------------------

  applyView() {
    const { x, y, k } = this.view;
    sa(this.viewport, 'transform', `translate(${x.toFixed(2)} ${y.toFixed(2)}) scale(${k.toFixed(4)})`);
  }

  size() {
    // clientWidth/Height ignore CSS transforms (e.g. a dialog's opening animation).
    const s = this.svg;
    if (s.clientWidth > 0 && s.clientHeight > 0) return { w: s.clientWidth, h: s.clientHeight };
    const r = s.getBoundingClientRect();
    return { w: r.width || 800, h: r.height || 560 };
  }

  screenToWorld(clientX, clientY) {
    const r = this.svg.getBoundingClientRect();
    return { x: (clientX - r.left - this.view.x) / this.view.k, y: (clientY - r.top - this.view.y) / this.view.k };
  }

  zoomAt(factor, clientX, clientY) {
    const r = this.svg.getBoundingClientRect();
    const cx = clientX === undefined ? r.width / 2 : clientX - r.left;
    const cy = clientY === undefined ? r.height / 2 : clientY - r.top;
    const k = Math.min(6, Math.max(0.15, this.view.k * factor));
    const f = k / this.view.k;
    this.view = { k, x: cx - (cx - this.view.x) * f, y: cy - (cy - this.view.y) * f };
    this.applyView();
  }

  pan(dx, dy) {
    this.view = { ...this.view, x: this.view.x + dx, y: this.view.y + dy };
    this.applyView();
  }

  /** Fit the graph into the visible area. */
  fit(padding = this.compact ? 26 : 48) {
    const g = this.graph;
    const { w, h } = this.size();
    if (!g || g.order === 0) {
      this.view = { x: 0, y: 0, k: 1 };
      this.applyView();
      return;
    }
    let minX = Infinity;
    let minY = Infinity;
    let maxX = -Infinity;
    let maxY = -Infinity;
    for (const n of g.nodes.values()) {
      minX = Math.min(minX, n.x);
      maxX = Math.max(maxX, n.x);
      minY = Math.min(minY, n.y);
      maxY = Math.max(maxY, n.y);
    }
    const bw = Math.max(maxX - minX, 1) + 2 * (NODE_R + 18);
    const bh = Math.max(maxY - minY, 1) + 2 * (NODE_R + 22);
    const k = Math.min(2.2, Math.max(0.15, Math.min((w - 2 * padding) / bw, (h - 2 * padding) / bh)));
    this.view = { k, x: w / 2 - ((minX + maxX) / 2) * k, y: h / 2 - ((minY + maxY) / 2) * k };
    this.applyView();
  }

  // ----- inputs -----------------------------------------------------------

  setGraph(g) {
    this.graph = g;
    this.render();
  }

  setFrame(frame) {
    this.frame = frame;
    this.render();
  }

  setResidual(on) {
    this.showResidual = !!on;
    this.render();
  }

  setSelection(sel) {
    this.selection = sel;
    this.render();
  }

  setEndpoints(source, target) {
    this.source = source;
    this.target = target;
    this.render();
  }

  showPreview(from, to) {
    if (!from) {
      sa(this.preview, 'd', '');
      return;
    }
    sa(this.preview, 'd', `M${from.x.toFixed(1)},${from.y.toFixed(1)} L${to.x.toFixed(1)},${to.y.toFixed(1)}`);
  }

  // ----- drawing ------------------------------------------------------------

  fillFor(colorIndex) {
    const { color, pattern } = paletteEntry(colorIndex);
    if (pattern === 0) return { fill: color, text: textOn(color) };
    const id = `pc${this.uid}-${Math.abs(Math.trunc(colorIndex))}`;
    if (!this.patterns.has(id)) {
      this.patterns.add(id);
      const p = el('pattern', { id, patternUnits: 'userSpaceOnUse', width: 8, height: 8 }, this.defs);
      el('rect', { width: 8, height: 8, fill: color }, p);
      const ink = textOn(color) === '#111111' ? 'rgba(0,0,0,0.55)' : 'rgba(255,255,255,0.7)';
      const shapes = {
        1: ['path', { d: 'M-2,2 l4,-4 M0,8 l8,-8 M6,10 l4,-4', stroke: ink, 'stroke-width': 1.6 }],
        2: ['circle', { cx: 4, cy: 4, r: 1.7, fill: ink }],
        3: ['path', { d: 'M0,4 H8 M4,0 V8', stroke: ink, 'stroke-width': 1.3 }],
        4: ['path', { d: 'M0,2 H8 M0,6 H8', stroke: ink, 'stroke-width': 1.3 }],
      };
      const [tag, attrs] = shapes[pattern];
      el(tag, attrs, p);
    }
    return { fill: `url(#${id})`, text: textOn(color) };
  }

  radius(id) {
    const s = this.frame && this.frame.nodeScale && this.frame.nodeScale[id];
    return NODE_R * (s || 1);
  }

  render() {
    const g = this.graph;
    if (!g) return;
    const f = this.frame;
    const residualOn = !!(this.showResidual && f && f.extra && f.extra.residual);
    this.svg.classList.toggle('residual-on', residualOn);

    // --- edges
    const seenEdges = new Set();
    const arcSet = g.directed ? new Set([...g.edges.values()].map((e) => `${e.u}>${e.v}`)) : null;
    for (const [key, e] of g.edges) {
      seenEdges.add(key);
      let item = this.edgeEls.get(key);
      if (!item) {
        const root = el('g', { 'data-key': key }, this.edgeLayer);
        item = {
          root,
          title: el('title', {}, root),
          hit: el('path', { class: 'hit' }, root),
          line: el('path', { class: 'line' }, root),
          arrow: el('path', { class: 'arrow' }, root),
          wl: el('g', { class: 'wl' }, root),
        };
        item.wlRect = el('rect', { rx: 4, ry: 4 }, item.wl);
        item.wlText = el('text', { 'text-anchor': 'middle', 'dominant-baseline': 'central' }, item.wl);
        this.edgeEls.set(key, item);
      }
      const state = f && f.edgeStates[key];
      const sel = this.selection && this.selection.type === 'edge' && this.selection.key === key;
      setClass(item.root, `edge${state ? ` st-${state}` : ''}${sel ? ' selected' : ''}${g.directed ? ' directed' : ''}`);
      if (state === 'intra' && f.nodeColors[e.u] !== undefined) setStyle(item.root, '--ec', paletteEntry(f.nodeColors[e.u]).color);
      else setStyle(item.root, '--ec', null);
      const curved = g.directed && arcSet.has(`${e.v}>${e.u}`);
      const geo = this.edgeGeometry(e.u, e.v, curved ? CURVE : 0, g.directed);
      sa(item.hit, 'd', geo.d);
      sa(item.line, 'd', geo.d);
      sa(item.arrow, 'd', geo.arrow);
      const label = f && f.edgeLabels[key] !== undefined ? f.edgeLabels[key] : g.weighted ? formatWeight(e.w) : '';
      if (label) {
        sa(item.wl, 'transform', `translate(${geo.lx.toFixed(1)} ${geo.ly.toFixed(1)})`);
        setText(item.wlText, label);
        const wpx = 7 * label.length + 8;
        sa(item.wlRect, 'x', (-wpx / 2).toFixed(1));
        sa(item.wlRect, 'y', '-8.5');
        sa(item.wlRect, 'width', wpx.toFixed(1));
        sa(item.wlRect, 'height', '17');
        sa(item.wl, 'visibility', 'visible');
      } else {
        sa(item.wl, 'visibility', 'hidden');
      }
      setText(item.title, `${g.label(e.u)} ${g.directed ? '→' : '–'} ${g.label(e.v)}${g.weighted ? ` (w = ${formatWeight(e.w)})` : ''}`);
    }
    for (const [key, item] of this.edgeEls) {
      if (!seenEdges.has(key)) {
        item.root.remove();
        this.edgeEls.delete(key);
      }
    }

    // --- residual arcs
    const resSeen = new Set();
    if (residualOn) {
      const list = f.extra.residual;
      const resStates = f.extra.residualStates || {};
      const pairs = new Set(list.map((a) => `${a.u}>${a.v}`));
      for (const a of list) {
        if (!g.hasNode(a.u) || !g.hasNode(a.v)) continue;
        const key = `${a.u}>${a.v}`;
        const st = resStates[key];
        resSeen.add(key);
        let item = this.resEls.get(key);
        if (!item) {
          const root = el('g', {}, this.resLayer);
          item = { root, line: el('path', { class: 'line' }, root), arrow: el('path', { class: 'arrow' }, root), wl: el('g', { class: 'wl' }, root) };
          item.wlRect = el('rect', { rx: 4, ry: 4 }, item.wl);
          item.wlText = el('text', { 'text-anchor': 'middle', 'dominant-baseline': 'central' }, item.wl);
          this.resEls.set(key, item);
        }
        setClass(item.root, `res${a.back ? ' back' : ''}${st ? ` st-${st}` : ''}`);
        const geo = this.edgeGeometry(a.u, a.v, pairs.has(`${a.v}>${a.u}`) ? CURVE : 0, true);
        sa(item.line, 'd', geo.d);
        sa(item.arrow, 'd', geo.arrow);
        const label = formatWeight(a.cap);
        sa(item.wl, 'transform', `translate(${geo.lx.toFixed(1)} ${geo.ly.toFixed(1)})`);
        setText(item.wlText, label);
        const wpx = 7 * label.length + 8;
        sa(item.wlRect, 'x', (-wpx / 2).toFixed(1));
        sa(item.wlRect, 'y', '-8.5');
        sa(item.wlRect, 'width', wpx.toFixed(1));
        sa(item.wlRect, 'height', '17');
      }
    }
    for (const [key, item] of this.resEls) {
      if (!resSeen.has(key)) {
        item.root.remove();
        this.resEls.delete(key);
      }
    }

    // --- nodes
    const seenNodes = new Set();
    for (const [id, n] of g.nodes) {
      seenNodes.add(id);
      let item = this.nodeEls.get(id);
      if (!item) {
        const root = el('g', { 'data-id': id }, this.nodeLayer);
        item = { root, title: el('title', {}, root), halo: el('circle', { class: 'halo', r: NODE_R + 6 }, root) };
        item.scaler = el('g', { class: 'scaler' }, root);
        item.body = el('circle', { class: 'body', r: NODE_R }, item.scaler);
        item.text = el('text', { class: 'nid', 'text-anchor': 'middle', 'dominant-baseline': 'central' }, item.scaler);
        item.caption = el('text', { class: 'caption', 'text-anchor': 'middle' }, root);
        item.badgeBg = el('rect', { class: 'badge-bg', rx: 4, ry: 4, height: 16 }, root);
        item.badge = el('text', { class: 'badge', 'text-anchor': 'middle', 'dominant-baseline': 'central' }, root);
        item.tag = el('g', { class: 'tag' }, root);
        item.tagRect = el('rect', { x: -9, y: -9, width: 18, height: 18, rx: 4, ry: 4 }, item.tag);
        item.tagText = el('text', { 'text-anchor': 'middle', 'dominant-baseline': 'central' }, item.tag);
        this.nodeEls.set(id, item);
      }
      const state = f && f.nodeStates[id];
      const sel = this.selection && this.selection.type === 'node' && this.selection.id === id;
      const colorIdx = f && f.nodeColors[id];
      const colored = colorIdx !== undefined && colorIdx !== null;
      setClass(item.root, `node${state ? ` st-${state}` : ''}${sel ? ' selected' : ''}${colored ? ' colored' : ''}${id === this.source ? ' is-source' : ''}${id === this.target ? ' is-target' : ''}`);
      sa(item.root, 'transform', `translate(${n.x.toFixed(1)} ${n.y.toFixed(1)})`);
      const scale = (f && f.nodeScale[id]) || 1;
      setStyle(item.scaler, 'transform', scale === 1 ? null : `scale(${scale.toFixed(3)})`);
      const r = NODE_R * scale;
      sa(item.halo, 'r', (r + 6).toFixed(1));
      if (colored) {
        const { fill, text } = this.fillFor(colorIdx);
        setStyle(item.body, 'fill', fill);
        setStyle(item.text, 'fill', text);
      } else {
        setStyle(item.body, 'fill', null);
        setStyle(item.text, 'fill', null);
      }
      const label = g.label(id);
      const short = shortLabel(label);
      setText(item.text, short ? label : String(id));
      setText(item.caption, short ? '' : label);
      sa(item.caption, 'y', (-r - 8).toFixed(1));
      const badge = f && f.nodeLabels[id];
      if (badge !== undefined && badge !== null && badge !== '') {
        setText(item.badge, badge);
        const bw = 6.6 * String(badge).length + 8;
        sa(item.badge, 'y', (r + 13).toFixed(1));
        sa(item.badgeBg, 'x', (-bw / 2).toFixed(1));
        sa(item.badgeBg, 'y', (r + 5).toFixed(1));
        sa(item.badgeBg, 'width', bw.toFixed(1));
        sa(item.badgeBg, 'visibility', 'visible');
        sa(item.badge, 'visibility', 'visible');
      } else {
        sa(item.badgeBg, 'visibility', 'hidden');
        sa(item.badge, 'visibility', 'hidden');
      }
      const tag = id === this.source && id === this.target ? 'S=T' : id === this.source ? 'S' : id === this.target ? 'T' : '';
      if (tag) {
        setText(item.tagText, tag);
        const tw = tag.length > 1 ? 30 : 18;
        sa(item.tagRect, 'x', (-tw / 2).toFixed(1));
        sa(item.tagRect, 'width', tw);
        sa(item.tag, 'transform', `translate(${(-r * 0.85 - 4).toFixed(1)} ${(-r * 0.85 - 4).toFixed(1)})`);
        sa(item.tag, 'visibility', 'visible');
      } else {
        sa(item.tag, 'visibility', 'hidden');
      }
      setText(item.title, `${label}${label !== String(id) ? ` (id ${id})` : ''}${badge ? ` · ${badge}` : ''}${state ? ` · ${state}` : ''}`);
    }
    for (const [id, item] of this.nodeEls) {
      if (!seenNodes.has(id)) {
        item.root.remove();
        this.nodeEls.delete(id);
      }
    }
  }

  /** Path from the boundary of u to (just before) the boundary of v, optionally curved, with an arrowhead. */
  edgeGeometry(u, v, bend, arrow) {
    const g = this.graph;
    const a = g.node(u);
    const b = g.node(v);
    const ru = this.radius(u);
    const rv = this.radius(v);
    let dx = b.x - a.x;
    let dy = b.y - a.y;
    const len = Math.hypot(dx, dy) || 1e-6;
    dx /= len;
    dy /= len;
    const nx = -dy;
    const ny = dx;
    const cx = (a.x + b.x) / 2 + nx * bend;
    const cy = (a.y + b.y) / 2 + ny * bend;
    const dir = (px, py, qx, qy) => {
      const l = Math.hypot(qx - px, qy - py) || 1e-6;
      return [(qx - px) / l, (qy - py) / l];
    };
    const [sx, sy] = bend ? dir(a.x, a.y, cx, cy) : [dx, dy];
    const [ex, ey] = bend ? dir(b.x, b.y, cx, cy) : [-dx, -dy];
    const start = { x: a.x + sx * (ru + 1), y: a.y + sy * (ru + 1) };
    const tip = { x: b.x + ex * (rv + 2), y: b.y + ey * (rv + 2) };
    const end = arrow ? { x: tip.x + ex * (ARROW_L - 1), y: tip.y + ey * (ARROW_L - 1) } : { x: b.x + ex * (rv + 1), y: b.y + ey * (rv + 1) };
    const fx = (x) => x.toFixed(1);
    const d = bend ? `M${fx(start.x)},${fx(start.y)} Q${fx(cx)},${fx(cy)} ${fx(end.x)},${fx(end.y)}` : `M${fx(start.x)},${fx(start.y)} L${fx(end.x)},${fx(end.y)}`;
    let arrowD = '';
    if (arrow) {
      const ax = -ex;
      const ay = -ey;
      const bx = tip.x - ax * ARROW_L;
      const by = tip.y - ay * ARROW_L;
      arrowD = `M${fx(tip.x)},${fx(tip.y)} L${fx(bx - ay * ARROW_W)},${fx(by + ax * ARROW_W)} L${fx(bx + ay * ARROW_W)},${fx(by - ax * ARROW_W)} Z`;
    }
    const lx = bend ? 0.25 * a.x + 0.5 * cx + 0.25 * b.x : (a.x + b.x) / 2;
    const ly = bend ? 0.25 * a.y + 0.5 * cy + 0.25 * b.y : (a.y + b.y) / 2;
    return { d, arrow: arrowD, lx, ly };
  }
}

export function formatWeight(w) {
  if (!Number.isFinite(w)) return String(w);
  if (Number.isInteger(w)) return w < 0 ? `−${-w}` : String(w);
  const s = Number(w.toFixed(2)).toString();
  return s.startsWith('-') ? `−${s.slice(1)}` : s;
}
