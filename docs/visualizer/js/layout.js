// Deterministic graph layouts. Every function returns Map<id, {x, y}> in world
// coordinates (roughly a W×H box) without mutating the graph; applyPositions()
// writes them back. They are DOM-free so they can be unit tested in Node.

import { mulberry32 } from './rng.js';

export const W = 800;
export const H = 560;
const MARGIN = 60;

const ids = (g) => g.nodeIds();

function neighborsUndirected(g) {
  const nb = new Map(ids(g).map((id) => [id, new Set()]));
  for (const e of g.edges.values()) {
    nb.get(e.u).add(e.v);
    nb.get(e.v).add(e.u);
  }
  return nb;
}

/** Scale/translate positions to fill the box [MARGIN, W − MARGIN] × [MARGIN, H − MARGIN], keeping the aspect ratio. */
export function normalize(pos, { width = W, height = H, margin = MARGIN } = {}) {
  if (pos.size === 0) return pos;
  let minX = Infinity;
  let minY = Infinity;
  let maxX = -Infinity;
  let maxY = -Infinity;
  for (const p of pos.values()) {
    minX = Math.min(minX, p.x);
    maxX = Math.max(maxX, p.x);
    minY = Math.min(minY, p.y);
    maxY = Math.max(maxY, p.y);
  }
  const spanX = maxX - minX;
  const spanY = maxY - minY;
  const availX = width - 2 * margin;
  const availY = height - 2 * margin;
  const s = Math.min(spanX > 1e-9 ? availX / spanX : Infinity, spanY > 1e-9 ? availY / spanY : Infinity);
  const scale = Number.isFinite(s) ? s : 1;
  const offX = margin + (availX - spanX * scale) / 2;
  const offY = margin + (availY - spanY * scale) / 2;
  const out = new Map();
  for (const [id, p] of pos) out.set(id, { x: offX + (p.x - minX) * scale, y: offY + (p.y - minY) * scale });
  return out;
}

/** Nodes on a circle, by id, starting at 12 o'clock. */
export function circularLayout(g, { width = W, height = H } = {}) {
  const list = ids(g);
  const n = list.length;
  const r = Math.min(width, height) / 2 - MARGIN;
  const out = new Map();
  list.forEach((id, i) => {
    const a = -Math.PI / 2 + (2 * Math.PI * i) / Math.max(n, 1);
    out.set(id, n === 1 ? { x: width / 2, y: height / 2 } : { x: width / 2 + r * Math.cos(a), y: height / 2 + r * Math.sin(a) });
  });
  return out;
}

/** Nodes on a square-ish grid in id order. */
export function gridLayout(g, { width = W, height = H } = {}) {
  const list = ids(g);
  const n = list.length;
  const cols = Math.max(1, Math.ceil(Math.sqrt((n * width) / height)));
  const out = new Map();
  list.forEach((id, i) => out.set(id, { x: (i % cols) * 100, y: Math.floor(i / cols) * 100 }));
  return normalize(out, { width, height });
}

/**
 * Fruchterman–Reingold force-directed layout with a seeded initial placement
 * and a weak gravity so that disconnected components stay on screen.
 */
export function forceLayout(g, { seed = 1, iterations = 300, width = W, height = H, initial = null } = {}) {
  const list = ids(g);
  const n = list.length;
  if (n === 0) return new Map();
  if (n === 1) return new Map([[list[0], { x: width / 2, y: height / 2 }]]);
  const rng = mulberry32(seed);
  const index = new Map(list.map((id, i) => [id, i]));
  const xs = new Float64Array(n);
  const ys = new Float64Array(n);
  for (let i = 0; i < n; i++) {
    const p = initial && initial.get(list[i]);
    xs[i] = p ? p.x : MARGIN + rng() * (width - 2 * MARGIN);
    ys[i] = p ? p.y : MARGIN + rng() * (height - 2 * MARGIN);
  }
  const edges = [];
  for (const e of g.edges.values()) {
    const a = index.get(e.u);
    const b = index.get(e.v);
    if (a !== b) edges.push([a, b]);
  }
  const area = (width - 2 * MARGIN) * (height - 2 * MARGIN);
  const k = Math.sqrt(area / n) * 0.8;
  const cx = width / 2;
  const cy = height / 2;
  let t = width / 8;
  const dx = new Float64Array(n);
  const dy = new Float64Array(n);
  for (let it = 0; it < iterations; it++) {
    dx.fill(0);
    dy.fill(0);
    for (let i = 0; i < n; i++) {
      for (let j = i + 1; j < n; j++) {
        let ddx = xs[i] - xs[j];
        let ddy = ys[i] - ys[j];
        let d2 = ddx * ddx + ddy * ddy;
        if (d2 < 1e-6) {
          ddx = (rng() - 0.5) * 0.1;
          ddy = (rng() - 0.5) * 0.1;
          d2 = ddx * ddx + ddy * ddy + 1e-6;
        }
        const f = (k * k) / d2;
        dx[i] += ddx * f;
        dy[i] += ddy * f;
        dx[j] -= ddx * f;
        dy[j] -= ddy * f;
      }
    }
    for (const [a, b] of edges) {
      const ddx = xs[a] - xs[b];
      const ddy = ys[a] - ys[b];
      const d = Math.sqrt(ddx * ddx + ddy * ddy) || 1e-3;
      const f = d / k;
      dx[a] -= ddx * f;
      dy[a] -= ddy * f;
      dx[b] += ddx * f;
      dy[b] += ddy * f;
    }
    for (let i = 0; i < n; i++) {
      dx[i] += (cx - xs[i]) * 0.02 * (k / 50);
      dy[i] += (cy - ys[i]) * 0.02 * (k / 50);
      const len = Math.sqrt(dx[i] * dx[i] + dy[i] * dy[i]);
      if (len > 0) {
        const step = Math.min(len, t);
        xs[i] += (dx[i] / len) * step;
        ys[i] += (dy[i] / len) * step;
      }
    }
    t = Math.max(0.5, t * 0.985);
  }
  const out = new Map();
  for (let i = 0; i < n; i++) out.set(list[i], { x: xs[i], y: ys[i] });
  return normalize(initial ? out : alignPrincipalAxis(out, width >= height), { width, height });
}

/**
 * Rotate positions about their centroid so that the direction of greatest
 * spread lies along the x axis (or the y axis when `horizontal` is false),
 * letting elongated layouts fill a wide canvas.
 */
export function alignPrincipalAxis(pos, horizontal = true) {
  if (pos.size < 2) return pos;
  let mx = 0;
  let my = 0;
  for (const p of pos.values()) {
    mx += p.x;
    my += p.y;
  }
  mx /= pos.size;
  my /= pos.size;
  let sxx = 0;
  let syy = 0;
  let sxy = 0;
  for (const p of pos.values()) {
    sxx += (p.x - mx) ** 2;
    syy += (p.y - my) ** 2;
    sxy += (p.x - mx) * (p.y - my);
  }
  const angle = 0.5 * Math.atan2(2 * sxy, sxx - syy) - (horizontal ? 0 : Math.PI / 2);
  const c = Math.cos(-angle);
  const s = Math.sin(-angle);
  const out = new Map();
  for (const [id, p] of pos) {
    const x = p.x - mx;
    const y = p.y - my;
    out.set(id, { x: mx + x * c - y * s, y: my + x * s + y * c });
  }
  return out;
}

/**
 * Layered (Sugiyama-style) layout, flowing left to right. Directed graphs use
 * longest-path layering after reversing DFS back edges; undirected graphs use
 * BFS layers from the smallest id of each component. Crossings are reduced
 * with a few barycentre sweeps.
 */
export function layeredLayout(g, { width = W, height = H } = {}) {
  const list = ids(g);
  if (list.length === 0) return new Map();
  const layer = new Map();
  const arcs = [];
  if (g.directed) {
    const out = new Map(list.map((id) => [id, []]));
    for (const e of g.edges.values()) out.get(e.u).push(e.v);
    for (const l of out.values()) l.sort((a, b) => a - b);
    // Remove cycles: DFS, keep tree/forward/cross arcs, reverse back arcs.
    const state = new Map();
    for (const s of list) {
      if (state.has(s)) continue;
      const stack = [[s, 0]];
      state.set(s, 1);
      while (stack.length) {
        const top = stack[stack.length - 1];
        const [u, i] = top;
        const nbrs = out.get(u);
        if (i < nbrs.length) {
          top[1]++;
          const v = nbrs[i];
          if (!state.has(v)) {
            state.set(v, 1);
            arcs.push([u, v]);
            stack.push([v, 0]);
          } else if (state.get(v) === 1) arcs.push([v, u]);
          else arcs.push([u, v]);
        } else {
          state.set(u, 2);
          stack.pop();
        }
      }
    }
    const indeg = new Map(list.map((id) => [id, 0]));
    const succ = new Map(list.map((id) => [id, []]));
    for (const [u, v] of arcs) {
      succ.get(u).push(v);
      indeg.set(v, indeg.get(v) + 1);
    }
    const q = list.filter((id) => indeg.get(id) === 0);
    for (const id of q) layer.set(id, 0);
    for (let i = 0; i < q.length; i++) {
      const u = q[i];
      for (const v of succ.get(u)) {
        layer.set(v, Math.max(layer.get(v) ?? 0, layer.get(u) + 1));
        indeg.set(v, indeg.get(v) - 1);
        if (indeg.get(v) === 0) q.push(v);
      }
    }
  } else {
    const nb = neighborsUndirected(g);
    for (const s of list) {
      if (layer.has(s)) continue;
      layer.set(s, 0);
      const q = [s];
      for (let i = 0; i < q.length; i++) {
        for (const v of [...nb.get(q[i])].sort((a, b) => a - b)) {
          if (!layer.has(v)) {
            layer.set(v, layer.get(q[i]) + 1);
            q.push(v);
          }
        }
      }
    }
    for (const e of g.edges.values()) arcs.push([e.u, e.v]);
  }
  const maxLayer = Math.max(...layer.values());
  const layers = Array.from({ length: maxLayer + 1 }, () => []);
  for (const id of list) layers[layer.get(id)].push(id);
  const nbAll = new Map(list.map((id) => [id, []]));
  for (const [u, v] of arcs) {
    nbAll.get(u).push(v);
    nbAll.get(v).push(u);
  }
  const posIn = new Map();
  const refresh = () => layers.forEach((l) => l.forEach((id, i) => posIn.set(id, i)));
  refresh();
  const sweep = (from, to, step) => {
    for (let li = from; li !== to; li += step) {
      const ref = li - step;
      const bary = new Map();
      for (const id of layers[li]) {
        const ns = nbAll.get(id).filter((v) => layer.get(v) === ref);
        bary.set(id, ns.length ? ns.reduce((a, v) => a + posIn.get(v), 0) / ns.length : posIn.get(id));
      }
      layers[li].sort((a, b) => bary.get(a) - bary.get(b) || a - b);
      layers[li].forEach((id, i) => posIn.set(id, i));
    }
  };
  for (let r = 0; r < 4; r++) {
    sweep(1, layers.length, 1);
    sweep(layers.length - 2, -1, -1);
  }
  const out = new Map();
  const maxSize = Math.max(...layers.map((l) => l.length));
  layers.forEach((l, li) => {
    l.forEach((id, i) => out.set(id, { x: li * 160, y: (i - (l.length - 1) / 2) * 90 + (maxSize * 90) / 2 }));
  });
  return normalize(out, { width, height });
}

/** Two columns for bipartite graphs (falls back to a circle otherwise). */
export function bipartiteLayout(g, { width = W, height = H, left = null } = {}) {
  const list = ids(g);
  const nb = neighborsUndirected(g);
  let side = null;
  if (left) {
    const L = new Set(left);
    side = new Map(list.map((id) => [id, L.has(id) ? 0 : 1]));
  } else {
    side = new Map();
    for (const s of list) {
      if (side.has(s)) continue;
      side.set(s, 0);
      const q = [s];
      for (let i = 0; i < q.length; i++) {
        for (const v of nb.get(q[i])) {
          if (!side.has(v)) {
            side.set(v, 1 - side.get(q[i]));
            q.push(v);
          } else if (side.get(v) === side.get(q[i])) return circularLayout(g, { width, height });
        }
      }
    }
  }
  const lefts = list.filter((id) => side.get(id) === 0);
  const rights = list.filter((id) => side.get(id) === 1);
  const out = new Map();
  lefts.forEach((id, i) => out.set(id, { x: 0, y: i * 80 + ((Math.max(lefts.length, rights.length) - lefts.length) * 80) / 2 }));
  const rank = new Map(lefts.map((id, i) => [id, i]));
  const bary = (id) => {
    const ns = [...nb.get(id)].filter((v) => rank.has(v));
    return ns.length ? ns.reduce((a, v) => a + rank.get(v), 0) / ns.length : Infinity;
  };
  rights
    .slice()
    .sort((a, b) => bary(a) - bary(b) || a - b)
    .forEach((id, i) => out.set(id, { x: 400, y: i * 80 + ((Math.max(lefts.length, rights.length) - rights.length) * 80) / 2 }));
  return normalize(out, { width, height, margin: 90 });
}

export const LAYOUTS = {
  force: forceLayout,
  circular: circularLayout,
  grid: gridLayout,
  layered: layeredLayout,
  bipartite: bipartiteLayout,
};

export function computeLayout(name, g, opts = {}) {
  const fn = LAYOUTS[name] || forceLayout;
  return fn(g, opts);
}

export function applyPositions(g, pos) {
  for (const [id, p] of pos) g.moveNode(id, p.x, p.y);
}
