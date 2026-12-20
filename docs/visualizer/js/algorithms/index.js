// Registry of all algorithm generators, grouped by category for the picker.

import { M } from '../util.js';
import bfs from './bfs.js';
import dfs from './dfs.js';
import dijkstra from './dijkstra.js';
import astar from './astar.js';
import bellmanFord from './bellman_ford.js';
import bidijkstra from './bidirectional.js';
import prim from './prim.js';
import kruskal from './kruskal.js';
import boruvka from './boruvka.js';
import kahn from './kahn.js';
import tarjan from './tarjan_scc.js';
import bridges from './bridges.js';
import edmondsKarp from './edmonds_karp.js';
import dinic from './dinic.js';
import hopcroftKarp from './hopcroft_karp.js';
import greedyColor from './greedy_coloring.js';
import dsatur from './dsatur.js';
import kcore from './kcore.js';
import pagerank from './pagerank.js';
import labelPropagation from './label_propagation.js';
import louvain from './louvain.js';

export const CATEGORIES = [
  { id: 'traversal', name: M('Traversal', '探索') },
  { id: 'shortest', name: M('Shortest paths', '最短経路') },
  { id: 'mst', name: M('Minimum spanning trees', '最小全域木') },
  { id: 'connectivity', name: M('Ordering & connectivity', '順序付けと連結性') },
  { id: 'flow', name: M('Flows & matching', 'フローとマッチング') },
  { id: 'coloring', name: M('Graph colouring', 'グラフ彩色') },
  { id: 'centrality', name: M('Centrality & cores', '中心性とコア') },
  { id: 'community', name: M('Community detection', 'コミュニティ検出') },
];

export const ALGORITHMS = [
  bfs,
  dfs,
  dijkstra,
  astar,
  bellmanFord,
  bidijkstra,
  prim,
  kruskal,
  boruvka,
  kahn,
  tarjan,
  bridges,
  edmondsKarp,
  dinic,
  hopcroftKarp,
  greedyColor,
  dsatur,
  kcore,
  pagerank,
  labelPropagation,
  louvain,
];

const BY_ID = new Map(ALGORITHMS.map((a) => [a.id, a]));

export function getAlgorithm(id) {
  return BY_ID.get(id);
}

/** [{category, algorithms: [...]}] in display order. */
export function grouped() {
  return CATEGORIES.map((category) => ({ category, algorithms: ALGORITHMS.filter((a) => a.category === category.id) })).filter((x) => x.algorithms.length);
}

/** Default option values of an algorithm. */
export function defaultOptions(algo) {
  const out = {};
  for (const o of algo.options || []) out[o.key] = o.default;
  return out;
}

/**
 * Sanitise user/URL supplied options against the algorithm's declarations.
 * Unknown keys are dropped, numbers are clamped, select values validated.
 */
export function sanitizeOptions(algo, raw = {}) {
  const out = defaultOptions(algo);
  for (const o of algo.options || []) {
    if (!(o.key in (raw || {}))) continue;
    const v = raw[o.key];
    if (o.type === 'select') {
      if (o.choices.some((c) => c.value === v)) out[o.key] = v;
    } else if (o.type === 'number') {
      const n = Number(v);
      if (Number.isFinite(n)) out[o.key] = Math.min(o.max ?? Infinity, Math.max(o.min ?? -Infinity, n));
    } else if (o.type === 'checkbox') {
      out[o.key] = !!v;
    }
  }
  return out;
}
