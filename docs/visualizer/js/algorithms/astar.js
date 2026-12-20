import { M, fmt, InputError } from '../util.js';
import { Recorder, dsPQ, dsTable, dsKV, PQ_VIEW } from '../frames.js';
import { MinHeap } from '../heap.js';
import { T, C, requireSource, requireTarget, requireNonNegative, pathTo } from './common.js';

/**
 * Admissible straight-line heuristic: h(v) = k · ‖v − t‖ where
 * k = min over edges of w(u, v) / ‖u − v‖. Then k·‖u − v‖ ≤ w(u, v) for every
 * edge, so by the triangle inequality h never overestimates (it is consistent).
 */
export function heuristicScale(g) {
  let k = Infinity;
  for (const e of g.edges.values()) {
    const a = g.node(e.u);
    const b = g.node(e.v);
    const len = Math.hypot(a.x - b.x, a.y - b.y);
    if (len < 1e-9) continue;
    k = Math.min(k, g.weightOf(e) / len);
  }
  return Number.isFinite(k) ? Math.max(0, k) : 0;
}

export default {
  id: 'astar',
  category: 'shortest',
  name: M('A* search', 'A* 探索'),
  description: M(
    'Dijkstra guided by a heuristic h(v) estimating the remaining distance to the target. Nodes are expanded in order of f = g + h. Here h is the straight-line (Euclidean) distance scaled so that it never overestimates, which keeps the result optimal while exploring far fewer nodes.',
    'ヒューリスティック h(v)（終点までの残り距離の見積もり）で誘導するダイクストラ法です。f = g + h の小さい順に展開します。ここでは h を直線距離（ユークリッド距離）とし、過大評価しないように縮尺しているので、最適性を保ちつつ探索頂点数を大きく減らせます。',
  ),
  complexity: { time: 'O((V + E) log V) worst case', space: 'O(V)' },
  reference: {
    text: 'P. E. Hart, N. J. Nilsson, B. Raphael, “A Formal Basis for the Heuristic Determination of Minimum Cost Paths”, IEEE Trans. SSC 4(2) (1968)',
    url: 'https://doi.org/10.1109/TSSC.1968.300136',
  },
  nimnet: {
    call: 'astarPath(g, s, t, heuristic)',
    imports: ['std/math'],
    code: (c) => {
      if (c.directed) {
        return [
          '# NimNet’s astarPath works on undirected graphs; for a DiGraph use Dijkstra:',
          `echo "path: ", g.dijkstraPath(${c.s}, ${c.t})`,
        ];
      }
      const pos = c.graph.nodeIds().map((id) => {
        const n = c.graph.node(id);
        return `${id}: (${n.x.toFixed(1)}, ${n.y.toFixed(1)})`;
      });
      return [
        `let pos = {${pos.join(', ')}}.toTable`,
        `const k = ${heuristicScale(c.graph).toPrecision(6)}  # admissible scale: min w / edge length`,
        `let h = proc (n: int): float = k * hypot(pos[n][0] - pos[${c.t}][0], pos[n][1] - pos[${c.t}][1])`,
        `echo "path: ", g.astarPath(${c.s}, ${c.t}, h)`,
        `echo "length: ", g.astarPathLength(${c.s}, ${c.t}, h)`,
      ];
    },
  },
  requires: { directed: 'any', source: true, target: true, weights: 'nonnegative', usesPositions: true },
  defaultPreset: 'grid',
  legend: { nodes: ['current', 'frontier', 'done', 'path'], edges: ['considering', 'tree', 'nontree', 'path'] },
  pseudocode: [
    'A*(G, s, t, h):   ▹ h(v) = k·‖v − t‖ never overestimates',
    '  for each v ∈ V: g[v] ← ∞; parent[v] ← nil',
    '  g[s] ← 0; OPEN ← {(f = h(s), s)}; CLOSED ← ∅',
    '  while OPEN ≠ ∅:',
    '    u ← OPEN.extractMin()   ▹ smallest f = g + h',
    '    if u ∈ CLOSED: continue   ▹ stale entry',
    '    if u = t: return path to t',
    '    CLOSED ← CLOSED ∪ {u}',
    '    for each edge (u, v, w):',
    '      if g[u] + w < g[v]:',
    '        g[v] ← g[u] + w; parent[v] ← u',
    '        OPEN.insert((g[v] + h(v), v))',
    '  return failure   ▹ t is unreachable',
  ],

  run(g, { source: s, target: t }) {
    requireSource(g, s);
    requireTarget(g, t);
    requireNonNegative(g);
    const rec = new Recorder(g);
    const adj = g.adjacency();
    const ids = g.nodeIds();
    const L = (id) => g.label(id);
    const k = heuristicScale(g);
    const tn = g.node(t);
    const h = {};
    for (const id of ids) {
      const n = g.node(id);
      h[id] = k * Math.hypot(n.x - tn.x, n.y - tn.y);
    }
    if (!Number.isFinite(k)) throw new InputError(M('Could not compute a heuristic.', 'ヒューリスティックを計算できません。'));
    const gs = {};
    const parent = {};
    const closed = new Set();
    let seq = 0;
    const open = new MinHeap((a, b) => a.key - b.key || h[a.node] - h[b.node] || a.node - b.node || a.seq - b.seq);
    let hl = null;
    let pushes = 0;
    for (const id of ids) gs[id] = Infinity;
    const isStale = (e) => closed.has(e.node) || e.g > gs[e.node];
    rec.setDS(() => [
      dsPQ(M('OPEN set (priority = f)', 'OPEN 集合（優先度 = f）'), open.smallest(PQ_VIEW).map((e) => ({ key: fmt(e.key, 2), label: L(e.node), node: e.node, stale: isStale(e) })), open.size),
      dsTable(M('g, h and f = g + h', 'g, h, f = g + h'), [C.node, C.g, C.h, C.f, C.parent], ids.filter((id) => gs[id] < Infinity).map((id) => ({
        cells: [L(id), fmt(gs[id], 2), fmt(h[id], 2), fmt(gs[id] + h[id], 2), parent[id] === undefined ? '–' : L(parent[id])],
        hl: id === hl,
        dim: closed.has(id),
      }))),
      dsKV(T.vars, [{ label: M('heuristic scale k', 'ヒューリスティック係数 k'), value: fmt(k, 4) }]),
    ]);
    const metrics = () => rec.metric('expanded', closed.size).metric('pqPushes', pushes);
    metrics();
    rec.snap(1, M(`Initialise g = ∞ everywhere. Heuristic: h(v) = ${fmt(k, 4)} × straight-line distance to ${L(t)} (k = min weight / edge length, so h is admissible).`, `g をすべて ∞ に初期化。ヒューリスティック：h(v) = ${fmt(k, 4)} × ${L(t)} までの直線距離（k = 重み/辺の長さ の最小値なので h は許容的）。`));
    gs[s] = 0;
    open.push({ key: h[s], g: 0, node: s, seq: seq++ });
    pushes++;
    rec.node(s, 'frontier').label(s, `f=${fmt(h[s], 1)}`);
    metrics();
    rec.snap(2, M(`g(${L(s)}) = 0, h(${L(s)}) = ${fmt(h[s], 2)}: push ${L(s)} with f = ${fmt(h[s], 2)}.`, `g(${L(s)}) = 0、h(${L(s)}) = ${fmt(h[s], 2)}：f = ${fmt(h[s], 2)} で ${L(s)} をプッシュ。`));

    let found = false;
    while (open.size) {
      const e = open.pop();
      const u = e.node;
      hl = u;
      if (closed.has(u) || e.g > gs[u]) {
        rec.snap(5, M(`Popped ${L(u)} (f = ${fmt(e.key, 2)}) but it is stale — skip.`, `${L(u)}（f = ${fmt(e.key, 2)}）を取り出しましたが古い要素なので無視します。`));
        continue;
      }
      rec.node(u, 'current');
      rec.snap(4, M(`Extract ${L(u)} with the smallest f = g + h = ${fmt(gs[u], 2)} + ${fmt(h[u], 2)} = ${fmt(e.key, 2)}.`, `f = g + h = ${fmt(gs[u], 2)} + ${fmt(h[u], 2)} = ${fmt(e.key, 2)} が最小の ${L(u)} を取り出します。`));
      if (u === t) {
        found = true;
        closed.add(u);
        metrics();
        rec.snap(6, M(`Reached the target ${L(t)} — its g value ${fmt(gs[t], 2)} is optimal.`, `終点 ${L(t)} に到達。g = ${fmt(gs[t], 2)} が最適値です。`));
        break;
      }
      closed.add(u);
      metrics();
      rec.snap(7, M(`Close ${L(u)}.`, `${L(u)} を CLOSED に入れます。`));
      for (const { v, w, key } of adj.get(u)) {
        const prev = rec.edgeStates[key];
        rec.edgeByKey(key, 'considering');
        if (closed.has(v)) {
          rec.snap(8, M(`Edge ${L(u)}→${L(v)}: ${L(v)} is closed — skip.`, `辺 ${L(u)}→${L(v)}：${L(v)} は CLOSED なのでスキップ。`));
          rec.edgeByKey(key, prev ?? 'nontree');
          continue;
        }
        const ng = gs[u] + w;
        hl = v;
        if (ng < gs[v]) {
          if (parent[v] !== undefined) rec.edge(parent[v], v, 'nontree');
          gs[v] = ng;
          parent[v] = u;
          open.push({ key: ng + h[v], g: ng, node: v, seq: seq++ });
          pushes++;
          rec.edgeByKey(key, 'tree').node(v, 'frontier').label(v, `f=${fmt(ng + h[v], 1)}`);
          metrics();
          rec.snap(11, M(`Improve ${L(v)}: g = ${fmt(ng, 2)}, h = ${fmt(h[v], 2)}, f = ${fmt(ng + h[v], 2)}. Push it.`, `${L(v)} を改善：g = ${fmt(ng, 2)}、h = ${fmt(h[v], 2)}、f = ${fmt(ng + h[v], 2)}。プッシュします。`));
        } else {
          rec.snap(9, M(`Edge ${L(u)}→${L(v)}: g + w = ${fmt(ng, 2)} ≥ ${fmt(gs[v], 2)}, no improvement.`, `辺 ${L(u)}→${L(v)}：g + w = ${fmt(ng, 2)} ≥ ${fmt(gs[v], 2)} なので改善なし。`));
          rec.edgeByKey(key, prev === 'tree' ? 'tree' : 'nontree');
        }
      }
      rec.node(u, 'done');
    }
    hl = null;
    const path = found ? pathTo(parent, s, t) : [];
    for (let i = 0; i + 1 < path.length; i++) rec.edge(path[i], path[i + 1], 'path');
    for (const id of path) rec.node(id, 'path');
    if (found) {
      rec.snap(6, M(`Path ${path.map(L).join(' → ')} (length ${fmt(gs[t])}). Only ${closed.size} of ${ids.length} nodes were expanded.`, `経路 ${path.map(L).join(' → ')}（長さ ${fmt(gs[t])}）。展開したのは ${ids.length} 頂点中 ${closed.size} 頂点だけです。`));
    } else {
      rec.snap(12, M(`OPEN is empty: ${L(t)} is unreachable from ${L(s)}.`, `OPEN が空になりました：${L(t)} には ${L(s)} から到達できません。`));
    }
    return rec.finish({ dist: found ? gs[t] : Infinity, g: gs, path, expanded: closed.size, k });
  },
};
