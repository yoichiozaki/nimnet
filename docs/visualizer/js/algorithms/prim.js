import { M, fmt } from '../util.js';
import { Recorder, dsPQ, dsKV, PQ_VIEW } from '../frames.js';
import { MinHeap } from '../heap.js';
import { T, requireNodes, requireUndirected } from './common.js';

export default {
  id: 'prim',
  category: 'mst',
  name: M('Prim’s algorithm', 'プリム法'),
  description: M(
    'Grows a minimum spanning tree from a root: a priority queue holds the edges leaving the tree, and the cheapest one that reaches a new node is added (cut property). On a disconnected graph it restarts from the next unreached node, producing a minimum spanning forest.',
    '根から最小全域木を成長させます。木から出る辺を優先度付きキューに入れ、新しい頂点に到達する最も軽い辺を追加します（カット性質）。非連結グラフでは未到達の頂点から再開し、最小全域森を作ります。',
  ),
  complexity: { time: 'O(E log V)', space: 'O(E)' },
  reference: {
    text: 'R. C. Prim, “Shortest connection networks and some generalizations”, Bell System Technical Journal 36 (1957); V. Jarník (1930)',
    url: 'https://doi.org/10.1002/j.1538-7305.1957.tb01515.x',
  },
  nimnet: {
    call: 'primMST(g, start)',
    code: (c) => [
      `let mst = ${c.s !== undefined && c.s !== null ? `g.primMST(${c.s})` : 'g.primMST()'}`,
      'var total = 0.0',
      'for (u, v) in mst.edges:',
      '  total += mst.getEdgeAttr(u, v).getWeight()',
      '  echo u, " - ", v',
      'echo "total weight: ", total',
    ],
  },
  requires: { directed: 'undirected', source: 'optional', weights: 'any' },
  defaultPreset: 'weighted',
  legend: { nodes: ['current', 'done', 'frontier'], edges: ['considering', 'candidate', 'tree', 'rejected'] },
  pseudocode: [
    'Prim(G, r):',
    '  T ← ∅; inTree ← {r}',
    '  PQ ← edges (r, v, w) keyed by w',
    '  while PQ ≠ ∅:',
    '    (w, u, v) ← PQ.extractMin()',
    '    if v ∈ inTree: discard   ▹ both ends already in the tree',
    '    T ← T ∪ {(u, v)}; inTree ← inTree ∪ {v}',
    '    for each edge (v, x, w′) with x ∉ inTree:',
    '      PQ.insert((w′, v, x))',
    '  if some node is still outside: pick a new root r and repeat',
    '  return T',
  ],

  run(g, { source }) {
    requireNodes(g);
    requireUndirected(g);
    const rec = new Recorder(g);
    const adj = g.adjacency();
    const ids = g.nodeIds();
    const L = (id) => g.label(id);
    const inTree = new Set();
    const tree = [];
    let total = 0;
    let seq = 0;
    let popped = 0;
    const pq = new MinHeap((a, b) => a.w - b.w || a.u - b.u || a.v - b.v || a.seq - b.seq);
    rec.setDS(() => [
      dsPQ(M('Priority queue of crossing edges', '木から出る辺の優先度付きキュー'), pq.smallest(PQ_VIEW).map((e) => ({ key: fmt(e.w), label: `${L(e.u)}–${L(e.v)}`, stale: inTree.has(e.v) })), pq.size),
      dsKV(T.vars, [
        { label: M('tree edges |T|', '木の辺数 |T|'), value: tree.length },
        { label: M('total weight', '重み合計'), value: fmt(total) },
        { label: M('nodes in tree', '木の頂点数'), value: `${inTree.size} / ${ids.length}` },
      ]),
    ]);
    const metrics = () => rec.metric('treeEdges', tree.length).metric('totalWeight', fmt(total)).metric('pqPops', popped);
    const grow = (v) => {
      inTree.add(v);
      rec.node(v, 'done');
      for (const { v: x, w, key } of adj.get(v)) {
        if (inTree.has(x)) continue;
        pq.push({ w, u: v, v: x, key, seq: seq++ });
        if (rec.edgeStates[key] !== 'tree') rec.edgeByKey(key, 'candidate');
        if (rec.nodeStates[x] !== 'done') rec.node(x, 'frontier');
      }
    };
    metrics();
    rec.snap(0, M('Prim’s algorithm grows one tree, always adding the lightest edge that leaves it.', 'プリム法は 1 本の木を成長させ、常に木から出る最も軽い辺を追加します。'));
    const roots = [];
    const order = source !== undefined && source !== null && g.hasNode(source) ? [source, ...ids.filter((id) => id !== source)] : ids;
    for (const r of order) {
      if (inTree.has(r)) continue;
      roots.push(r);
      if (roots.length > 1) {
        rec.snap(9, M(`Every remaining edge stays inside the tree, but ${L(r)} is not reached: the graph is disconnected. Start a new tree at ${L(r)}.`, `残りの辺はすべて木の内部ですが ${L(r)} は未到達です：グラフは非連結です。${L(r)} から新しい木を始めます。`));
      }
      grow(r);
      rec.node(r, 'current');
      metrics();
      rec.snap(2, M(`Root ${L(r)} joins the tree; its ${adj.get(r).length} incident edges enter the priority queue.`, `根 ${L(r)} を木に加え、接続する ${adj.get(r).length} 本の辺を優先度付きキューに入れます。`));
      rec.node(r, 'done');
      while (pq.size) {
        const e = pq.pop();
        popped++;
        if (inTree.has(e.v)) {
          rec.edgeByKey(e.key, 'considering');
          metrics();
          rec.snap(5, M(`Extract ${L(e.u)}–${L(e.v)} (w = ${fmt(e.w)}): ${L(e.v)} is already in the tree, so it would close a cycle — discard.`, `${L(e.u)}–${L(e.v)}（重み ${fmt(e.w)}）を取り出しました：${L(e.v)} は木の中にあるので閉路ができます — 破棄。`));
          rec.edgeByKey(e.key, rec.edgeStates[e.key] === 'tree' ? 'tree' : 'rejected');
          continue;
        }
        rec.edgeByKey(e.key, 'considering').node(e.v, 'current');
        metrics();
        rec.snap(4, M(`Extract the lightest crossing edge ${L(e.u)}–${L(e.v)} (w = ${fmt(e.w)}).`, `木から出る最も軽い辺 ${L(e.u)}–${L(e.v)}（重み ${fmt(e.w)}）を取り出します。`));
        tree.push([e.u, e.v, e.w]);
        total += e.w;
        rec.edgeByKey(e.key, 'tree');
        grow(e.v);
        rec.node(e.v, 'current');
        metrics();
        rec.snap(6, M(`Add ${L(e.u)}–${L(e.v)} to T (cut property: it is the lightest edge across the cut). Total = ${fmt(total)}.`, `${L(e.u)}–${L(e.v)} を T に追加（カット性質：カットを横切る最軽量の辺）。合計 = ${fmt(total)}。`));
        rec.snap(8, M(`Push the edges from ${L(e.v)} to nodes outside the tree.`, `${L(e.v)} から木の外への辺をプッシュします。`));
        rec.node(e.v, 'done');
      }
    }
    for (const [k, st] of Object.entries(rec.edgeStates)) if (st !== 'tree') rec.edgeByKey(k, 'rejected');
    metrics();
    const forest = roots.length > 1;
    rec.snap(10, M(`Done: ${forest ? `minimum spanning forest with ${roots.length} trees` : 'minimum spanning tree'}, ${tree.length} edges, total weight ${fmt(total)}.`, `完了：${forest ? `${roots.length} 本の木からなる最小全域森` : '最小全域木'}、辺 ${tree.length} 本、重み合計 ${fmt(total)}。`));
    return rec.finish({ edges: tree, weight: total, roots });
  },
};
