// Built-in example graphs. Each preset builds a fresh Graph with positions and
// suggests a source/target. Random presets are seeded, so they are reproducible.

import { M } from './util.js';
import { Graph } from './graph.js';
import { mulberry32, randInt, shuffled } from './rng.js';
import { forceLayout, circularLayout, layeredLayout, bipartiteLayout, normalize, applyPositions } from './layout.js';

const KARATE_EDGES = [
  [0, 1], [0, 2], [0, 3], [0, 4], [0, 5], [0, 6], [0, 7], [0, 8], [0, 10], [0, 11], [0, 12], [0, 13], [0, 17], [0, 19], [0, 21], [0, 31],
  [1, 2], [1, 3], [1, 7], [1, 13], [1, 17], [1, 19], [1, 21], [1, 30],
  [2, 3], [2, 7], [2, 8], [2, 9], [2, 13], [2, 27], [2, 28], [2, 32],
  [3, 7], [3, 12], [3, 13], [4, 6], [4, 10], [5, 6], [5, 10], [5, 16], [6, 16],
  [8, 30], [8, 32], [8, 33], [9, 33], [13, 33], [14, 32], [14, 33], [15, 32], [15, 33], [18, 32], [18, 33], [19, 33],
  [20, 32], [20, 33], [22, 32], [22, 33], [23, 25], [23, 27], [23, 29], [23, 32], [23, 33], [24, 25], [24, 27], [24, 31],
  [25, 31], [26, 29], [26, 33], [27, 33], [28, 31], [28, 33], [29, 32], [29, 33], [30, 32], [30, 33], [31, 32], [31, 33], [32, 33],
];

/** Build a graph from [id, x, y, label?] rows and [u, v, w?] edges. Positions are normalised to the canvas box. */
function make({ directed = false, weighted = false, nodes, edges, normalizePositions = true }) {
  const g = new Graph({ directed, weighted });
  for (const [id, x, y, label] of nodes) g.addNode({ id, x, y, label });
  for (const [u, v, w = 1] of edges) g.addEdge(u, v, w);
  if (normalizePositions) applyPositions(g, normalize(new Map(g.nodeIds().map((id) => [id, { x: g.node(id).x, y: g.node(id).y }]))));
  return g;
}

function withLayout(g, layout) {
  applyPositions(g, layout);
  return g;
}

function karate() {
  const g = new Graph();
  for (let i = 0; i < 34; i++) g.addNode({ id: i });
  for (const [u, v] of KARATE_EDGES) g.addEdge(u, v);
  return { graph: withLayout(g, forceLayout(g, { seed: 7, iterations: 400 })), source: 0, target: 33 };
}

function petersen() {
  const nodes = [];
  for (let i = 0; i < 5; i++) {
    const a = -Math.PI / 2 + (2 * Math.PI * i) / 5;
    nodes.push([i, 230 * Math.cos(a), 230 * Math.sin(a)]);
    nodes.push([i + 5, 110 * Math.cos(a), 110 * Math.sin(a)]);
  }
  const edges = [];
  for (let i = 0; i < 5; i++) {
    edges.push([i, (i + 1) % 5], [i, i + 5], [i + 5, ((i + 2) % 5) + 5]);
  }
  return { graph: make({ nodes, edges }), source: 0, target: 7 };
}

/** A* demo grid with a wall: 10 × 7 cells, wall in column 5 (rows 1–5). */
function grid() {
  const cols = 10;
  const rows = 7;
  const wall = (r, c) => c === 5 && r >= 1 && r <= 5;
  const nodes = [];
  const edges = [];
  const id = (r, c) => r * cols + c;
  for (let r = 0; r < rows; r++) for (let c = 0; c < cols; c++) if (!wall(r, c)) nodes.push([id(r, c), c * 80, r * 80]);
  for (let r = 0; r < rows; r++) {
    for (let c = 0; c < cols; c++) {
      if (wall(r, c)) continue;
      if (c + 1 < cols && !wall(r, c + 1)) edges.push([id(r, c), id(r, c + 1), 1]);
      if (r + 1 < rows && !wall(r + 1, c)) edges.push([id(r, c), id(r + 1, c), 1]);
    }
  }
  return { graph: make({ nodes, edges }), source: id(3, 1), target: id(3, 8) };
}

function gnp({ n = 14, p = 0.25, seed = 1 } = {}) {
  n = Math.max(1, Math.min(120, Math.trunc(n)));
  const rand = mulberry32(seed);
  const g = new Graph();
  for (let i = 0; i < n; i++) g.addNode({ id: i });
  for (let u = 0; u < n; u++) for (let v = u + 1; v < n; v++) if (rand() < p) g.addEdge(u, v);
  return { graph: withLayout(g, forceLayout(g, { seed })), source: 0, target: n - 1 };
}

/** Random connected weighted graph: random spanning tree plus extra edges, integer weights 1–9. */
function randomWeighted({ n = 12, p = 0.2, seed = 1 } = {}) {
  n = Math.max(1, Math.min(120, Math.trunc(n)));
  const rand = mulberry32(seed);
  const g = new Graph({ weighted: true });
  for (let i = 0; i < n; i++) g.addNode({ id: i });
  const order = shuffled([...Array(n).keys()], rand);
  for (let i = 1; i < n; i++) g.addEdge(order[i], order[randInt(rand, 0, i - 1)], randInt(rand, 1, 9));
  for (let u = 0; u < n; u++) for (let v = u + 1; v < n; v++) if (!g.hasEdge(u, v) && rand() < p) g.addEdge(u, v, randInt(rand, 1, 9));
  return { graph: withLayout(g, forceLayout(g, { seed })), source: 0, target: n - 1 };
}

function randomDag({ n = 12, p = 0.25, seed = 1 } = {}) {
  n = Math.max(1, Math.min(120, Math.trunc(n)));
  const rand = mulberry32(seed);
  const g = new Graph({ directed: true });
  const perm = shuffled([...Array(n).keys()], rand);
  for (let i = 0; i < n; i++) g.addNode({ id: i });
  for (let i = 0; i < n; i++) for (let j = i + 1; j < n; j++) if (rand() < p) g.addEdge(perm[i], perm[j]);
  return { graph: withLayout(g, layeredLayout(g)), source: perm[0], target: perm[n - 1] };
}

/** CLRS “getting dressed” DAG (Fig. 22.7). */
function dag() {
  const names = ['undershorts', 'pants', 'belt', 'shirt', 'tie', 'jacket', 'socks', 'shoes', 'watch'];
  const g = new Graph({ directed: true });
  names.forEach((label, id) => g.addNode({ id, label }));
  for (const [u, v] of [[0, 1], [0, 7], [1, 2], [1, 7], [2, 5], [3, 2], [3, 4], [4, 5], [6, 7]]) g.addEdge(u, v);
  return { graph: withLayout(g, layeredLayout(g)), source: 0 };
}

/** CLRS flow network (Fig. 26.1, 2nd ed.): max flow 23. */
function flow() {
  return {
    graph: make({
      directed: true,
      weighted: true,
      nodes: [[0, 0, 200, 's'], [1, 200, 60, 'v1'], [2, 200, 340, 'v2'], [3, 460, 60, 'v3'], [4, 460, 340, 'v4'], [5, 660, 200, 't']],
      edges: [[0, 1, 16], [0, 2, 13], [1, 2, 10], [2, 1, 4], [1, 3, 12], [3, 2, 9], [2, 4, 14], [4, 3, 7], [3, 5, 20], [4, 5, 4]],
    }),
    source: 0,
    target: 5,
  };
}

/** Bipartite graph whose last augmenting path is long (great for Hopcroft–Karp). */
function bipartite() {
  const g = new Graph();
  for (let i = 0; i < 12; i++) g.addNode({ id: i });
  for (const [u, v] of [[0, 6], [0, 7], [1, 6], [2, 7], [2, 8], [2, 9], [3, 8], [3, 10], [4, 9], [4, 11], [5, 10], [5, 11]]) g.addEdge(u, v);
  return { graph: withLayout(g, bipartiteLayout(g, { left: [0, 1, 2, 3, 4, 5] })) };
}

function complete5() {
  const g = new Graph();
  for (let i = 0; i < 5; i++) g.addNode({ id: i });
  for (let u = 0; u < 5; u++) for (let v = u + 1; v < 5; v++) g.addEdge(u, v);
  return { graph: withLayout(g, circularLayout(g)), source: 0, target: 3 };
}

function k33() {
  const g = new Graph();
  for (let i = 0; i < 6; i++) g.addNode({ id: i });
  for (const u of [0, 1, 2]) for (const v of [3, 4, 5]) g.addEdge(u, v);
  return { graph: withLayout(g, bipartiteLayout(g, { left: [0, 1, 2] })), source: 0, target: 5 };
}

/** A small weighted “road map”: weights ≈ Euclidean distances / 20. */
function road() {
  const pts = [
    ['A', 40, 300], ['B', 170, 140], ['C', 190, 420], ['D', 330, 260], ['E', 350, 60], ['F', 380, 470],
    ['G', 520, 170], ['H', 540, 360], ['I', 680, 60], ['J', 700, 260], ['K', 720, 470], ['L', 860, 280],
  ];
  const nodes = pts.map(([label, x, y], id) => [id, x, y, label]);
  const pairs = [[0, 1], [0, 2], [1, 3], [1, 4], [2, 3], [2, 5], [3, 6], [3, 7], [4, 6], [4, 8], [5, 7], [5, 10], [6, 8], [6, 9], [7, 9], [7, 10], [8, 9], [9, 11], [10, 11], [8, 11]];
  const edges = pairs.map(([u, v]) => [u, v, Math.round(Math.hypot(pts[u][1] - pts[v][1], pts[u][2] - pts[v][2]) / 20)]);
  return { graph: make({ nodes, edges, weighted: true }), source: 0, target: 11 };
}

/** CLRS Fig. 24.4: directed, negative weights, no negative cycle. */
function negative() {
  return {
    graph: make({
      directed: true,
      weighted: true,
      nodes: [[0, 0, 200, 's'], [1, 220, 40, 't'], [2, 520, 40, 'x'], [3, 220, 360, 'y'], [4, 520, 360, 'z']],
      edges: [[0, 1, 6], [0, 3, 7], [1, 2, 5], [1, 3, 8], [1, 4, -4], [2, 1, -2], [3, 2, -3], [3, 4, 9], [4, 0, 2], [4, 2, 7]],
    }),
    source: 0,
    target: 4,
  };
}

/** Same network but x→t now weighs −8, creating the negative cycle t → x → t (total −3). */
function negcycle() {
  const r = negative();
  r.graph.setWeight(2, 1, -8);
  return r;
}

/** CLRS Fig. 22.9: four strongly connected components. */
function scc() {
  return {
    graph: make({
      directed: true,
      nodes: [[0, 0, 0, 'a'], [1, 200, 0, 'b'], [2, 400, 0, 'c'], [3, 600, 0, 'd'], [4, 0, 220, 'e'], [5, 200, 220, 'f'], [6, 400, 220, 'g'], [7, 600, 220, 'h']],
      edges: [[0, 1], [1, 2], [1, 4], [1, 5], [2, 3], [2, 6], [3, 2], [3, 7], [4, 0], [4, 5], [5, 6], [6, 5], [6, 7]],
    }),
    source: 0,
  };
}

/** Three triangles chained by bridges plus two pendant vertices. */
function bridgesPreset() {
  return {
    graph: make({
      nodes: [
        [0, 0, 120], [1, 90, 0], [2, 150, 160], [3, 300, 160], [4, 380, 40], [5, 450, 180],
        [6, 600, 180], [7, 700, 80], [8, 720, 260], [9, 560, 330], [10, 40, -80],
      ],
      edges: [[0, 1], [1, 2], [2, 0], [2, 3], [3, 4], [4, 5], [5, 3], [5, 6], [6, 7], [7, 8], [8, 6], [6, 9], [1, 10]],
    }),
    source: 0,
  };
}

/** CLRS Fig. 23.1: the classic MST example (MST weight 37). */
function weighted() {
  return {
    graph: make({
      weighted: true,
      nodes: [[0, 0, 150, 'a'], [1, 130, 30, 'b'], [2, 300, 30, 'c'], [3, 470, 30, 'd'], [4, 600, 150, 'e'], [5, 470, 270, 'f'], [6, 300, 270, 'g'], [7, 130, 270, 'h'], [8, 215, 150, 'i']],
      edges: [[0, 1, 4], [0, 7, 8], [1, 2, 8], [1, 7, 11], [2, 3, 7], [2, 5, 4], [2, 8, 2], [3, 4, 9], [3, 5, 14], [4, 5, 10], [5, 6, 2], [6, 7, 1], [6, 8, 6], [7, 8, 7]],
    }),
    source: 0,
    target: 4,
  };
}

/**
 * Crown graph on 2·4 vertices (K4,4 minus a perfect matching) with interleaved
 * ids: u_i = 2i, v_i = 2i + 1. Greedy colouring in id order needs 4 colours,
 * DSatur finds the optimal 2.
 */
function crown() {
  const k = 4;
  const nodes = [];
  for (let i = 0; i < k; i++) {
    nodes.push([2 * i, i * 160, 0]);
    nodes.push([2 * i + 1, i * 160, 260]);
  }
  const edges = [];
  for (let i = 0; i < k; i++) for (let j = 0; j < k; j++) if (i !== j) edges.push([2 * i, 2 * j + 1]);
  return { graph: make({ nodes, edges }), source: 0 };
}

/** Ring of 4 cliques (K5) joined by single edges. */
function cliques() {
  const g = new Graph();
  const k = 4;
  const size = 5;
  for (let c = 0; c < k; c++) {
    const ca = -Math.PI / 2 + (2 * Math.PI * c) / k;
    for (let i = 0; i < size; i++) {
      const a = (2 * Math.PI * i) / size + ca;
      g.addNode({ id: c * size + i, x: 260 * Math.cos(ca) + 85 * Math.cos(a), y: 260 * Math.sin(ca) + 85 * Math.sin(a) });
    }
    for (let i = 0; i < size; i++) for (let j = i + 1; j < size; j++) g.addEdge(c * size + i, c * size + j);
  }
  for (let c = 0; c < k; c++) g.addEdge(c * size, ((c + 1) % k) * size + 1);
  applyPositions(g, normalize(new Map(g.nodeIds().map((id) => [id, { x: g.node(id).x, y: g.node(id).y }]))));
  return { graph: g, source: 0 };
}

/** A tiny directed “web”: page H is a dead end (dangling node). */
function web() {
  return {
    graph: make({
      directed: true,
      nodes: [[0, 300, 220, 'A'], [1, 120, 80, 'B'], [2, 120, 360, 'C'], [3, 480, 80, 'D'], [4, 660, 120, 'E'], [5, 480, 360, 'F'], [6, 660, 330, 'G'], [7, 820, 230, 'H']],
      edges: [[0, 1], [0, 2], [0, 3], [1, 0], [1, 2], [2, 0], [3, 4], [3, 5], [4, 0], [4, 7], [5, 4], [5, 6], [6, 7], [6, 4], [2, 1]],
    }),
    source: 0,
  };
}

function empty() {
  return { graph: new Graph() };
}

const RANDOM_PARAMS = [
  { key: 'n', label: M('nodes n', '頂点数 n'), default: 14, min: 2, max: 120, step: 1 },
  { key: 'p', label: M('edge probability p', '辺の確率 p'), default: 0.25, min: 0, max: 1, step: 0.05 },
  { key: 'seed', label: M('seed', 'シード'), default: 1, min: 0, max: 99999, step: 1 },
];

export const PRESETS = [
  { id: 'karate', name: M('Zachary’s karate club', 'ザカリーの空手クラブ'), build: karate },
  { id: 'petersen', name: M('Petersen graph', 'ピーターセングラフ'), build: petersen },
  { id: 'grid', name: M('Grid with a wall (A*)', '壁のある格子（A*）'), build: grid },
  { id: 'road', name: M('Road map (weighted)', '道路地図（重み付き）'), build: road },
  { id: 'weighted', name: M('Weighted graph (CLRS 23.1)', '重み付きグラフ（CLRS 23.1）'), build: weighted },
  { id: 'negative', name: M('Negative weights (CLRS 24.4)', '負の重み（CLRS 24.4）'), build: negative },
  { id: 'negcycle', name: M('Negative cycle', '負閉路'), build: negcycle },
  { id: 'dag', name: M('DAG: getting dressed', 'DAG：着替えの順序'), build: dag },
  { id: 'scc', name: M('Directed graph with SCCs (CLRS 22.9)', '強連結成分をもつ有向グラフ（CLRS 22.9）'), build: scc },
  { id: 'bridges', name: M('Bridges & cut vertices', '橋と関節点'), build: bridgesPreset },
  { id: 'flow', name: M('Flow network (CLRS 26.1)', 'フローネットワーク（CLRS 26.1）'), build: flow },
  { id: 'bipartite', name: M('Bipartite graph', '二部グラフ'), build: bipartite },
  { id: 'crown', name: M('Crown graph (colouring trap)', '王冠グラフ（彩色の罠）'), build: crown },
  { id: 'cliques', name: M('Ring of cliques', 'クリークの環'), build: cliques },
  { id: 'web', name: M('Tiny web (PageRank)', '小さな Web（PageRank）'), build: web },
  { id: 'k5', name: M('Complete graph K5', '完全グラフ K5'), build: complete5 },
  { id: 'k33', name: M('Complete bipartite K3,3', '完全二部グラフ K3,3'), build: k33 },
  { id: 'gnp', name: M('Random G(n, p)', 'ランダム G(n, p)'), build: gnp, params: RANDOM_PARAMS },
  { id: 'randomWeighted', name: M('Random weighted (connected)', 'ランダム重み付き（連結）'), build: randomWeighted, params: RANDOM_PARAMS.map((p) => (p.key === 'n' ? { ...p, default: 12 } : p.key === 'p' ? { ...p, default: 0.2 } : p)) },
  { id: 'randomDag', name: M('Random DAG', 'ランダム DAG'), build: randomDag, params: RANDOM_PARAMS.map((p) => (p.key === 'n' ? { ...p, default: 12 } : p)) },
  { id: 'empty', name: M('Empty canvas', '空のキャンバス'), build: empty },
];

const BY_ID = new Map(PRESETS.map((p) => [p.id, p]));

export function getPreset(id) {
  return BY_ID.get(id);
}

/** Build a preset by id with optional params. Returns {graph, source, target}. */
export function buildPreset(id, params = {}) {
  const p = BY_ID.get(id);
  if (!p) throw new Error(`unknown preset: ${id}`);
  const merged = {};
  for (const q of p.params || []) {
    const v = Number(params[q.key]);
    merged[q.key] = Number.isFinite(v) ? Math.min(q.max, Math.max(q.min, v)) : q.default;
  }
  const r = p.build(merged);
  return { graph: r.graph, source: r.source ?? null, target: r.target ?? null };
}
