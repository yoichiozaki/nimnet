// Helpers shared by the algorithm generators (DOM-free).

import { M, InputError, fmt, byNumber, deepFreeze } from '../util.js';

/** Data-structure titles reused by several algorithms. */
export const T = {
  queue: M('Queue (FIFO)', 'キュー (FIFO)'),
  stack: M('Stack', 'スタック'),
  callStack: M('Call stack', 'コールスタック'),
  pq: M('Priority queue (binary heap)', '優先度付きキュー（二分ヒープ）'),
  dist: M('Distance table', '距離表'),
  vars: M('Variables', '変数'),
  edges: M('Edges', '辺'),
  components: M('Components', '連結成分'),
  communities: M('Communities', 'コミュニティ'),
  colors: M('Colour classes', '色クラス'),
};

/** Column headers. */
export const C = {
  node: M('node', '頂点'),
  dist: M('dist', '距離'),
  parent: M('parent', '親'),
  edge: M('edge', '辺'),
  w: M('w', '重み'),
  status: M('status', '状態'),
  g: M('g', 'g'),
  h: M('h', 'h'),
  f: M('f', 'f'),
};

export function requireNodes(g) {
  if (g.order === 0) throw new InputError(M('The graph is empty — add some nodes first.', 'グラフが空です。まず頂点を追加してください。'));
}

export function requireSource(g, s) {
  requireNodes(g);
  if (s === undefined || s === null || !g.hasNode(s)) {
    throw new InputError(M('Choose a source node (right-click a node or use the Source selector).', '始点を選んでください（頂点を右クリック、または「始点」セレクタ）。'));
  }
}

export function requireTarget(g, t) {
  if (t === undefined || t === null || !g.hasNode(t)) {
    throw new InputError(M('Choose a target node (right-click a node or use the Target selector).', '終点を選んでください（頂点を右クリック、または「終点」セレクタ）。'));
  }
}

export function requireDirected(g) {
  if (!g.directed) throw new InputError(M('This algorithm needs a directed graph. Toggle “Directed” or load a directed preset.', 'このアルゴリズムには有向グラフが必要です。「有向」を切り替えるか有向のプリセットを読み込んでください。'));
}

export function requireUndirected(g) {
  if (g.directed) throw new InputError(M('This algorithm needs an undirected graph. Toggle “Directed” off or load an undirected preset.', 'このアルゴリズムには無向グラフが必要です。「有向」をオフにするか無向のプリセットを読み込んでください。'));
}

export function requireNonNegative(g, what = M('edge weights', '辺の重み')) {
  for (const e of g.edges.values()) {
    if (g.weightOf(e) < 0) {
      throw new InputError(M(`Negative ${what.en} are not allowed here (edge ${g.label(e.u)}–${g.label(e.v)} has ${fmt(e.w)}). Try Bellman–Ford.`, `負の${what.ja}は使えません（辺 ${g.label(e.u)}–${g.label(e.v)} = ${fmt(e.w)}）。ベルマン–フォード法を試してください。`));
    }
  }
}

/** Undirected neighbour lists (antiparallel arcs merged), sorted by id. */
export function undirectedNeighbors(g) {
  const nb = new Map();
  for (const id of g.nodeIds()) nb.set(id, new Set());
  for (const e of g.edges.values()) {
    nb.get(e.u).add(e.v);
    nb.get(e.v).add(e.u);
  }
  const out = new Map();
  for (const [id, set] of nb) out.set(id, [...set].sort(byNumber));
  return out;
}

/** Follow parent pointers back from t. Returns [] if t is unreachable. */
export function pathTo(parent, s, t) {
  if (parent[t] === undefined && t !== s) return [];
  const path = [t];
  const seen = new Set([t]);
  let x = t;
  while (x !== s) {
    x = parent[x];
    if (x === undefined || x === null || seen.has(x)) return [];
    seen.add(x);
    path.push(x);
  }
  return path.reverse();
}

/** Comma separated node labels. */
export const nodeList = (g, ids) => ids.map((id) => g.label(id)).join(', ');

/** Union-find with union by rank and path compression (records parent pointers for display). */
export class UnionFind {
  constructor(ids) {
    this.parent = {};
    this.rank = {};
    for (const id of ids) {
      this.parent[id] = id;
      this.rank[id] = 0;
    }
  }

  find(x) {
    let r = x;
    while (this.parent[r] !== r) r = this.parent[r];
    while (this.parent[x] !== r) {
      const next = this.parent[x];
      this.parent[x] = r;
      x = next;
    }
    return r;
  }

  /** Returns the new root, or null if already in the same set. */
  union(a, b) {
    let ra = this.find(a);
    let rb = this.find(b);
    if (ra === rb) return null;
    if (this.rank[ra] < this.rank[rb] || (this.rank[ra] === this.rank[rb] && rb < ra)) [ra, rb] = [rb, ra];
    this.parent[rb] = ra;
    if (this.rank[ra] === this.rank[rb]) this.rank[ra]++;
    return ra;
  }

  /** Map root -> sorted members. */
  groups() {
    const out = new Map();
    for (const id of Object.keys(this.parent).map(Number)) {
      const r = this.find(id);
      if (!out.has(r)) out.set(r, []);
      out.get(r).push(id);
    }
    for (const list of out.values()) list.sort(byNumber);
    return out;
  }
}

/**
 * Newman–Girvan modularity of a partition (array of node arrays) with
 * resolution gamma, using effective edge weights. Directed graphs are treated
 * as undirected.
 */
export function modularity(g, communities, gamma = 1) {
  const comm = new Map();
  communities.forEach((c, i) => c.forEach((v) => comm.set(v, i)));
  let m = 0;
  const deg = new Map();
  for (const id of g.nodeIds()) deg.set(id, 0);
  for (const e of g.edges.values()) {
    const w = g.weightOf(e);
    m += w;
    deg.set(e.u, deg.get(e.u) + w);
    deg.set(e.v, deg.get(e.v) + w);
  }
  if (m === 0) return 0;
  const inW = new Array(communities.length).fill(0);
  const tot = new Array(communities.length).fill(0);
  for (const e of g.edges.values()) {
    if (comm.get(e.u) === comm.get(e.v)) inW[comm.get(e.u)] += g.weightOf(e);
  }
  for (const [id, d] of deg) tot[comm.get(id)] += d;
  let q = 0;
  for (let i = 0; i < communities.length; i++) q += inW[i] / m - gamma * (tot[i] / (2 * m)) ** 2;
  return q;
}

/** BFS 2-colouring. Returns {left, right, side} or {oddCycle: [u, v]} if not bipartite. */
export function bipartition(g) {
  const nb = undirectedNeighbors(g);
  const side = {};
  for (const s of g.nodeIds()) {
    if (side[s] !== undefined) continue;
    side[s] = 0;
    const q = [s];
    for (let i = 0; i < q.length; i++) {
      const u = q[i];
      for (const v of nb.get(u)) {
        if (side[v] === undefined) {
          side[v] = 1 - side[u];
          q.push(v);
        } else if (side[v] === side[u]) {
          return { oddCycle: [u, v] };
        }
      }
    }
  }
  const ids = g.nodeIds();
  return { side, left: ids.filter((id) => side[id] === 0), right: ids.filter((id) => side[id] === 1) };
}

/**
 * Residual network used by the max-flow algorithms. Each original arc i has a
 * capacity and a flow; the residual graph has a forward arc (cap − flow) and a
 * backward arc (flow).
 */
export class FlowNetwork {
  constructor(g) {
    this.g = g;
    this.arcs = g.edgeList().map((e) => ({ u: e.u, v: e.v, cap: g.weightOf(e), flow: 0, key: g.key(e.u, e.v) }));
    this.res = new Map();
    for (const id of g.nodeIds()) this.res.set(id, []);
    this.arcs.forEach((a, i) => {
      this.res.get(a.u).push({ arc: i, dir: 1, to: a.v });
      this.res.get(a.v).push({ arc: i, dir: -1, to: a.u });
    });
    for (const list of this.res.values()) list.sort((x, y) => x.to - y.to || y.dir - x.dir);
    this.version = 0;
    this.cached = null;
  }

  residual(r) {
    const a = this.arcs[r.arc];
    return r.dir === 1 ? a.cap - a.flow : a.flow;
  }

  push(r, delta) {
    this.arcs[r.arc].flow += r.dir === 1 ? delta : -delta;
    this.version++;
  }

  value(s) {
    let v = 0;
    for (const a of this.arcs) {
      if (a.u === s) v += a.flow;
      if (a.v === s) v -= a.flow;
    }
    return v;
  }

  /** Residual arcs merged per ordered pair (frozen, cached until the flow changes). */
  residualArcs() {
    if (this.cached && this.cached.version === this.version) return this.cached.arcs;
    const merged = new Map();
    for (const [u, list] of this.res) {
      for (const r of list) {
        const c = this.residual(r);
        if (c <= 1e-12) continue;
        const k = `${u}>${r.to}`;
        const cur = merged.get(k);
        if (cur) cur.cap += c;
        else merged.set(k, { u, v: r.to, cap: c, back: r.dir === -1 });
      }
    }
    const arcs = deepFreeze([...merged.values()]);
    this.cached = { version: this.version, arcs };
    return arcs;
  }

  /**
   * Per-frame `extra` for the residual-graph view: the shared arc list plus a
   * copy of the highlight states keyed `u>v`.
   */
  residualView(states = {}) {
    return { residual: this.residualArcs(), residualStates: { ...states } };
  }

  /** Vertices reachable from s in the residual graph. */
  reachable(s) {
    const seen = new Set([s]);
    const q = [s];
    for (let i = 0; i < q.length; i++) {
      for (const r of this.res.get(q[i])) {
        if (!seen.has(r.to) && this.residual(r) > 1e-12) {
          seen.add(r.to);
          q.push(r.to);
        }
      }
    }
    return seen;
  }
}

/** Validate input common to max-flow algorithms. */
export function requireFlowInput(g, s, t) {
  requireDirected(g);
  requireSource(g, s);
  requireTarget(g, t);
  if (s === t) throw new InputError(M('Source and sink must be different nodes.', '始点と終点（シンク）は異なる頂点にしてください。'));
  requireNonNegative(g, M('capacities', '容量'));
}
