// Independent, deliberately simple reference implementations used to check the
// visualizer's algorithm generators. Not a test file itself (no *.test.mjs).
// Everything here works on plain adjacency data and avoids the helpers in
// js/algorithms/common.js so that bugs there cannot hide.

import { Graph } from '../js/graph.js';
import { mulberry32 } from '../js/rng.js';

/** Weight of an edge as the algorithms see it (unweighted graphs count 1). */
export const weight = (g, e) => (g.weighted ? e.w : 1);

/** Directed arcs [u, v, w]; undirected edges produce both directions. */
export function arcList(g) {
  const out = [];
  for (const e of g.edges.values()) {
    out.push([e.u, e.v, weight(g, e)]);
    if (!g.directed) out.push([e.v, e.u, weight(g, e)]);
  }
  return out;
}

export function outNeighbours(g) {
  const adj = new Map([...g.nodes.keys()].map((id) => [id, []]));
  for (const [u, v] of arcList(g)) adj.get(u).push(v);
  return adj;
}

/**
 * Seeded random graph. Nodes get random positions (used by A*), weights are
 * integers in [minW, maxW].
 */
export function randomGraph({ n = 8, p = 0.3, seed = 1, directed = false, weighted = true, minW = 1, maxW = 9 } = {}) {
  const rand = mulberry32(seed);
  const g = new Graph({ directed, weighted });
  for (let i = 0; i < n; i++) g.addNode({ id: i, x: Math.round(rand() * 760) + 20, y: Math.round(rand() * 520) + 20 });
  for (let u = 0; u < n; u++) {
    for (let v = directed ? 0 : u + 1; v < n; v++) {
      if (u === v) continue;
      if (rand() < p) g.addEdge(u, v, minW + Math.floor(rand() * (maxW - minW + 1)));
    }
  }
  return g;
}

/** Random bipartite graph: left = 0..a-1, right = a..a+b-1. */
export function randomBipartite({ a = 4, b = 4, p = 0.4, seed = 1 } = {}) {
  const rand = mulberry32(seed);
  const g = new Graph({ directed: false, weighted: false });
  for (let i = 0; i < a + b; i++) g.addNode({ id: i, x: i < a ? 100 : 500, y: 40 + 60 * (i < a ? i : i - a) });
  for (let u = 0; u < a; u++) for (let v = a; v < a + b; v++) if (rand() < p) g.addEdge(u, v, 1);
  return g;
}

/** All-pairs shortest path distances (Infinity when unreachable). */
export function floydWarshall(g) {
  const ids = g.nodeIds();
  const d = new Map(ids.map((u) => [u, new Map(ids.map((v) => [v, u === v ? 0 : Infinity]))]));
  for (const [u, v, w] of arcList(g)) if (w < d.get(u).get(v)) d.get(u).set(v, w);
  for (const k of ids) {
    const dk = d.get(k);
    for (const i of ids) {
      const di = d.get(i);
      const dik = di.get(k);
      if (dik === Infinity) continue;
      for (const j of ids) {
        const alt = dik + dk.get(j);
        if (alt < di.get(j)) di.set(j, alt);
      }
    }
  }
  return d;
}

/** Hop distances from s (BFS, ignoring weights). */
export function hopDistances(g, s) {
  const adj = outNeighbours(g);
  const dist = new Map([[s, 0]]);
  const queue = [s];
  for (let i = 0; i < queue.length; i++) {
    const u = queue[i];
    for (const v of adj.get(u)) {
      if (!dist.has(v)) {
        dist.set(v, dist.get(u) + 1);
        queue.push(v);
      }
    }
  }
  return dist;
}

/** Set of nodes reachable from s (s included). */
export function reachable(g, s, { skipNode = null, skipEdge = null } = {}) {
  const adj = new Map([...g.nodes.keys()].map((id) => [id, []]));
  for (const e of g.edges.values()) {
    if (e === skipEdge) continue;
    adj.get(e.u).push(e.v);
    if (!g.directed) adj.get(e.v).push(e.u);
  }
  const seen = new Set([s]);
  const stack = [s];
  while (stack.length) {
    const u = stack.pop();
    for (const v of adj.get(u)) {
      if (v === skipNode || seen.has(v)) continue;
      seen.add(v);
      stack.push(v);
    }
  }
  return seen;
}

/** Number of connected components of an undirected graph, optionally without a node or an edge. */
export function componentCount(g, opts = {}) {
  const seen = new Set();
  let count = 0;
  for (const id of g.nodeIds()) {
    if (id === opts.skipNode || seen.has(id)) continue;
    count++;
    for (const v of reachable(g, id, opts)) seen.add(v);
  }
  return count;
}

export function bruteForceBridges(g) {
  const base = componentCount(g);
  const out = [];
  for (const e of g.edges.values()) if (componentCount(g, { skipEdge: e }) > base) out.push([Math.min(e.u, e.v), Math.max(e.u, e.v)]);
  return out.sort((a, b) => a[0] - b[0] || a[1] - b[1]);
}

export function bruteForceArticulationPoints(g) {
  const base = componentCount(g);
  // Removing an isolated node lowers the count by one; anything above base - 1 is a cut vertex.
  return g.nodeIds().filter((id) => componentCount(g, { skipNode: id }) > base - (g.degree(id) === 0 ? 1 : 0));
}

/** True iff the directed graph has a cycle (three-colour DFS). */
export function hasDirectedCycle(g) {
  const adj = outNeighbours(g);
  const state = new Map();
  const visit = (u) => {
    state.set(u, 1);
    for (const v of adj.get(u)) {
      if (state.get(v) === 1) return true;
      if (!state.has(v) && visit(v)) return true;
    }
    state.set(u, 2);
    return false;
  };
  return g.nodeIds().some((u) => !state.has(u) && visit(u));
}

/** Minimum s-t cut capacity by enumerating every vertex subset S with s ∈ S, t ∉ S. */
export function bruteForceMinCut(g, s, t) {
  const ids = g.nodeIds().filter((id) => id !== s && id !== t);
  const arcs = [...g.edges.values()].map((e) => [e.u, e.v, weight(g, e)]);
  let best = Infinity;
  for (let mask = 0; mask < 1 << ids.length; mask++) {
    const S = new Set([s]);
    ids.forEach((id, i) => {
      if (mask & (1 << i)) S.add(id);
    });
    let cap = 0;
    for (const [u, v, w] of arcs) if (S.has(u) && !S.has(v)) cap += w;
    best = Math.min(best, cap);
  }
  return best;
}

/**
 * Maximum bipartite matching size with Kuhn's simple augmenting-path method
 * (one DFS per left vertex); `left` is one side of the bipartition.
 */
export function kuhnMatchingSize(g, left) {
  const adj = outNeighbours(g);
  const matchOf = new Map();
  let size = 0;
  for (const u of left) {
    const seen = new Set();
    const augment = (x) => {
      for (const y of adj.get(x)) {
        if (seen.has(y)) continue;
        seen.add(y);
        if (!matchOf.has(y) || augment(matchOf.get(y))) {
          matchOf.set(y, x);
          return true;
        }
      }
      return false;
    };
    if (augment(u)) size++;
  }
  return size;
}

/** Maximum matching size by exhaustive search over edges (small graphs only, ≲ 25 edges). */
export function bruteForceMatchingSize(g) {
  const edges = [...g.edges.values()].map((e) => [e.u, e.v]);
  if (edges.length > 30) throw new Error('bruteForceMatchingSize: graph too large');
  const used = new Set();
  let best = 0;
  const go = (i, size) => {
    if (size + (edges.length - i) <= best) return;
    if (i === edges.length) {
      best = Math.max(best, size);
      return;
    }
    const [u, v] = edges[i];
    if (!used.has(u) && !used.has(v)) {
      used.add(u);
      used.add(v);
      go(i + 1, size + 1);
      used.delete(u);
      used.delete(v);
    }
    go(i + 1, size);
  };
  go(0, 0);
  return best;
}

/** Minimum spanning forest weight (Kruskal with a plain union-find). */
export function msfWeight(g) {
  const parent = new Map(g.nodeIds().map((id) => [id, id]));
  const find = (x) => (parent.get(x) === x ? x : find(parent.get(x)));
  let total = 0;
  let count = 0;
  for (const e of [...g.edges.values()].sort((a, b) => weight(g, a) - weight(g, b))) {
    const a = find(e.u);
    const b = find(e.v);
    if (a !== b) {
      parent.set(a, b);
      total += weight(g, e);
      count++;
    }
  }
  return { weight: total, edges: count };
}

/** Core numbers straight from the definition: the largest k whose k-core contains v. */
export function bruteForceCoreNumbers(g) {
  const ids = g.nodeIds();
  const adj = new Map(ids.map((id) => [id, new Set()]));
  for (const e of g.edges.values()) {
    adj.get(e.u).add(e.v);
    adj.get(e.v).add(e.u);
  }
  const core = Object.fromEntries(ids.map((id) => [id, 0]));
  for (let k = 1; k <= ids.length; k++) {
    const alive = new Set(ids);
    let changed = true;
    while (changed) {
      changed = false;
      for (const v of [...alive]) {
        let deg = 0;
        for (const w of adj.get(v)) if (alive.has(w)) deg++;
        if (deg < k) {
          alive.delete(v);
          changed = true;
        }
      }
    }
    if (alive.size === 0) break;
    for (const v of alive) core[v] = k;
  }
  return core;
}

/** Newman–Girvan modularity (weighted, resolution γ) of a partition of an undirected graph. */
export function referenceModularity(g, communities, gamma = 1) {
  const comm = new Map();
  communities.forEach((c, i) => c.forEach((v) => comm.set(v, i)));
  let m = 0;
  const strength = new Map(g.nodeIds().map((id) => [id, 0]));
  let inside = 0;
  for (const e of g.edges.values()) {
    const w = weight(g, e);
    m += w;
    strength.set(e.u, strength.get(e.u) + w);
    strength.set(e.v, strength.get(e.v) + w);
    if (comm.get(e.u) === comm.get(e.v)) inside += w;
  }
  if (m === 0) return 0;
  const tot = new Map();
  for (const [v, s] of strength) tot.set(comm.get(v), (tot.get(comm.get(v)) || 0) + s);
  let q = inside / m;
  for (const s of tot.values()) q -= gamma * (s / (2 * m)) ** 2;
  return q;
}

/**
 * PageRank by plain power iteration over a dense transition matrix:
 * dangling nodes jump uniformly, teleport probability 1 − α.
 */
export function referencePageRank(g, alpha = 0.85, iterations = 500) {
  const ids = g.nodeIds();
  const n = ids.length;
  const index = new Map(ids.map((id, i) => [id, i]));
  const outDeg = new Array(n).fill(0);
  const arcs = arcList(g);
  for (const [u] of arcs) outDeg[index.get(u)]++;
  let x = new Array(n).fill(1 / n);
  for (let it = 0; it < iterations; it++) {
    const y = new Array(n).fill(0);
    let dangling = 0;
    for (let i = 0; i < n; i++) if (outDeg[i] === 0) dangling += x[i];
    for (const [u, v] of arcs) y[index.get(v)] += (alpha * x[index.get(u)]) / outDeg[index.get(u)];
    for (let i = 0; i < n; i++) y[i] += (1 - alpha) / n + (alpha * dangling) / n;
    x = y;
  }
  return Object.fromEntries(ids.map((id, i) => [id, x[i]]));
}

/** Sum of weights along a node path, or NaN if some step is not an edge/arc. */
export function pathWeight(g, path) {
  let total = 0;
  for (let i = 0; i + 1 < path.length; i++) {
    const e = g.getEdge(path[i], path[i + 1]);
    if (!e) return NaN;
    total += weight(g, e);
  }
  return total;
}

/** Normalise a partition (array of node arrays) for order-insensitive comparison. */
export function canonicalPartition(parts) {
  return parts.map((p) => p.slice().sort((a, b) => a - b)).sort((a, b) => a[0] - b[0]);
}
