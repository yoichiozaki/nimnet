import { M, fmt } from '../util.js';
import { Recorder, dsPQ, dsTable, PQ_VIEW } from '../frames.js';
import { MinHeap } from '../heap.js';
import { T, C, requireSource, requireNonNegative, pathTo } from './common.js';

export default {
  id: 'dijkstra',
  category: 'shortest',
  name: M('Dijkstra’s algorithm', 'ダイクストラ法'),
  description: M(
    'Single-source shortest paths for non-negative weights. Repeatedly settles the closest unsettled node taken from a binary-heap priority queue and relaxes its outgoing edges. Outdated heap entries are skipped (lazy deletion).',
    '非負の重みのグラフで単一始点最短経路を求めます。二分ヒープの優先度付きキューから最も近い未確定頂点を取り出して確定し、出ていく辺を緩和します。古いヒープ要素は読み飛ばします（遅延削除）。',
  ),
  complexity: { time: 'O((V + E) log V)', space: 'O(V + E)' },
  reference: {
    text: 'E. W. Dijkstra, “A note on two problems in connexion with graphs”, Numerische Mathematik 1 (1959)',
    url: 'https://doi.org/10.1007/BF01386390',
  },
  nimnet: {
    call: 'dijkstraPath(g, s, t) / dijkstraPathLength(g, s, t)',
    code: (c) => {
      if (c.t !== undefined && c.t !== null) return [`echo "path: ", g.dijkstraPath(${c.s}, ${c.t})`, `echo "length: ", g.dijkstraPathLength(${c.s}, ${c.t})`];
      if (!c.directed) return [`let (dist, paths) = g.singleSourceDijkstra(${c.s})`, 'echo dist', 'echo paths'];
      return ['for v in g.nodes:', `  if g.hasPath(${c.s}, v):`, `    echo v, ": ", g.dijkstraPathLength(${c.s}, v)`];
    },
  },
  requires: { directed: 'any', source: true, target: 'optional', weights: 'nonnegative' },
  defaultPreset: 'road',
  legend: { nodes: ['current', 'frontier', 'done', 'path'], edges: ['considering', 'tree', 'nontree', 'path'] },
  pseudocode: [
    'Dijkstra(G, s, t):',
    '  for each v ∈ V: dist[v] ← ∞; parent[v] ← nil',
    '  dist[s] ← 0; PQ ← {(0, s)}; S ← ∅',
    '  while PQ ≠ ∅:',
    '    (d, u) ← PQ.extractMin()',
    '    if u ∈ S: continue   ▹ stale entry (lazy deletion)',
    '    S ← S ∪ {u}   ▹ dist[u] is now final',
    '    if u = t: break   ▹ target settled',
    '    for each edge (u, v, w):',
    '      if dist[u] + w < dist[v]:   ▹ relax',
    '        dist[v] ← dist[u] + w; parent[v] ← u',
    '        PQ.insert((dist[v], v))',
    '  return dist, parent',
  ],

  run(g, { source: s, target: t }) {
    requireSource(g, s);
    requireNonNegative(g);
    if (t !== undefined && t !== null && !g.hasNode(t)) t = undefined;
    const rec = new Recorder(g);
    const adj = g.adjacency();
    const ids = g.nodeIds();
    const L = (id) => g.label(id);
    const dist = {};
    const parent = {};
    const settled = new Set();
    let seq = 0;
    const pq = new MinHeap((a, b) => a.key - b.key || a.node - b.node || a.seq - b.seq);
    let hl = null;
    let relaxations = 0;
    let pushes = 0;
    for (const id of ids) dist[id] = Infinity;
    const isStale = (e) => settled.has(e.node) || e.key > dist[e.node];
    rec.setDS(() => [
      dsPQ(T.pq, pq.smallest(PQ_VIEW).map((e) => ({ key: fmt(e.key), label: L(e.node), node: e.node, stale: isStale(e) })), pq.size),
      dsTable(T.dist, [C.node, C.dist, C.parent], ids.filter((id) => dist[id] < Infinity).map((id) => ({
        cells: [L(id), fmt(dist[id]), parent[id] === undefined ? '–' : L(parent[id])],
        hl: id === hl,
        dim: settled.has(id),
      }))),
    ]);
    const metrics = () => rec.metric('settled', settled.size).metric('relaxations', relaxations).metric('pqPushes', pushes);
    for (const id of ids) rec.label(id, '∞');
    metrics();
    rec.snap(1, M('Initialise every tentative distance to ∞.', 'すべての暫定距離を ∞ に初期化します。'));
    dist[s] = 0;
    pq.push({ key: 0, node: s, seq: seq++ });
    pushes++;
    rec.label(s, 0).node(s, 'frontier');
    metrics();
    rec.snap(2, M(`dist[${L(s)}] = 0; push (0, ${L(s)}) into the priority queue.`, `dist[${L(s)}] = 0；(0, ${L(s)}) を優先度付きキューに入れます。`));

    let reachedTarget = false;
    while (pq.size) {
      const { key: d, node: u } = pq.pop();
      hl = u;
      if (settled.has(u) || d > dist[u]) {
        rec.snap(5, M(`Popped (${fmt(d)}, ${L(u)}) but ${L(u)} is already settled with ${fmt(dist[u])} — stale entry, skip.`, `(${fmt(d)}, ${L(u)}) を取り出しましたが ${L(u)} は距離 ${fmt(dist[u])} で確定済み — 古い要素なので無視します。`));
        continue;
      }
      rec.node(u, 'current');
      rec.snap(4, M(`Extract the minimum (${fmt(d)}, ${L(u)}): no unsettled node is closer to ${L(s)}.`, `最小要素 (${fmt(d)}, ${L(u)}) を取り出します。これより ${L(s)} に近い未確定頂点はありません。`));
      settled.add(u);
      metrics();
      rec.snap(6, M(`Settle ${L(u)}: dist[${L(u)}] = ${fmt(dist[u])} is final (all weights are ≥ 0).`, `${L(u)} を確定：dist[${L(u)}] = ${fmt(dist[u])} は最終値です（重みはすべて 0 以上）。`));
      if (u === t) {
        reachedTarget = true;
        rec.node(u, 'done');
        rec.snap(7, M(`The target ${L(t)} is settled — stop early.`, `終点 ${L(t)} が確定したので早期終了します。`));
        break;
      }
      for (const { v, w, key } of adj.get(u)) {
        const prev = rec.edgeStates[key];
        rec.edgeByKey(key, 'considering');
        if (settled.has(v)) {
          rec.snap(8, M(`Edge ${L(u)}→${L(v)}: ${L(v)} is already settled — skip.`, `辺 ${L(u)}→${L(v)}：${L(v)} は確定済みなのでスキップ。`));
          rec.edgeByKey(key, prev ?? 'nontree');
          continue;
        }
        const nd = dist[u] + w;
        hl = v;
        if (nd < dist[v]) {
          rec.snap(9, M(`Relax ${L(u)}→${L(v)}: ${fmt(dist[u])} + ${fmt(w)} = ${fmt(nd)} < ${fmt(dist[v])}. Improvement!`, `緩和 ${L(u)}→${L(v)}：${fmt(dist[u])} + ${fmt(w)} = ${fmt(nd)} < ${fmt(dist[v])}。改善できます！`));
          if (parent[v] !== undefined) rec.edge(parent[v], v, 'nontree');
          dist[v] = nd;
          parent[v] = u;
          relaxations++;
          pq.push({ key: nd, node: v, seq: seq++ });
          pushes++;
          rec.edgeByKey(key, 'tree').label(v, fmt(nd)).node(v, 'frontier');
          metrics();
          rec.snap(11, M(`dist[${L(v)}] = ${fmt(nd)}, parent[${L(v)}] = ${L(u)}; push (${fmt(nd)}, ${L(v)}).`, `dist[${L(v)}] = ${fmt(nd)}、parent[${L(v)}] = ${L(u)}；(${fmt(nd)}, ${L(v)}) をプッシュ。`));
        } else {
          rec.snap(9, M(`Edge ${L(u)}→${L(v)}: ${fmt(dist[u])} + ${fmt(w)} = ${fmt(nd)} ≥ ${fmt(dist[v])}, no improvement.`, `辺 ${L(u)}→${L(v)}：${fmt(dist[u])} + ${fmt(w)} = ${fmt(nd)} ≥ ${fmt(dist[v])} なので改善なし。`));
          rec.edgeByKey(key, prev === 'tree' ? 'tree' : 'nontree');
        }
      }
      rec.node(u, 'done');
      hl = u;
    }
    hl = null;
    let path = [];
    if (t !== undefined && t !== null) {
      path = pathTo(parent, s, t);
      for (let i = 0; i + 1 < path.length; i++) rec.edge(path[i], path[i + 1], 'path');
      for (const id of path) rec.node(id, 'path');
      if (path.length) {
        rec.snap(12, M(`Shortest path ${path.map(L).join(' → ')} with length ${fmt(dist[t])}.`, `最短経路 ${path.map(L).join(' → ')}（長さ ${fmt(dist[t])}）。`));
      } else {
        rec.snap(12, M(`${L(t)} is unreachable from ${L(s)}.`, `${L(t)} には ${L(s)} から到達できません。`));
      }
    } else {
      rec.snap(12, M(`All reachable nodes settled. The tree edges form a shortest-path tree rooted at ${L(s)}.`, `到達可能な頂点がすべて確定しました。木辺は ${L(s)} を根とする最短経路木です。`));
    }
    return rec.finish({ dist, parent, path, settled: [...settled], reachedTarget });
  },
};
