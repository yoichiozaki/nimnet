import { M } from '../util.js';
import { Recorder, dsNodes, dsTable } from '../frames.js';
import { T, C, requireNodes, requireDirected } from './common.js';

export default {
  id: 'kahn',
  category: 'connectivity',
  name: M('Topological sort (Kahn)', 'トポロジカルソート（カーン法）'),
  description: M(
    'Orders the nodes of a directed acyclic graph so that every edge points forward. Nodes with in-degree 0 wait in a queue; removing one decrements the in-degree of its successors. If nodes remain when the queue is empty, they lie on (or behind) a cycle.',
    '有向非巡回グラフの頂点を、すべての辺が前向きになるよう並べます。入次数 0 の頂点をキューに入れ、取り出すたびに後続頂点の入次数を 1 減らします。キューが空になっても頂点が残れば、それらは閉路上（または閉路の先）にあります。',
  ),
  complexity: { time: 'O(V + E)', space: 'O(V)' },
  reference: {
    text: 'A. B. Kahn, “Topological sorting of large networks”, CACM 5(11) (1962)',
    url: 'https://doi.org/10.1145/368996.369025',
  },
  nimnet: {
    call: 'topologicalSort(g)',
    code: () => ['echo g.topologicalSort()   # raises HasACycle if g has a cycle'],
  },
  requires: { directed: 'directed', source: false, weights: 'ignored' },
  defaultPreset: 'dag',
  legend: { nodes: ['current', 'frontier', 'done', 'cycle'], edges: ['considering', 'removed', 'cycle'] },
  pseudocode: [
    'Kahn(G):',
    '  compute indeg[v] for every v',
    '  Q ← all v with indeg[v] = 0;  order ← []',
    '  while Q ≠ ∅:',
    '    u ← Q.dequeue(); append u to order',
    '    for each edge (u, v):',
    '      indeg[v] ← indeg[v] − 1   ▹ remove the edge',
    '      if indeg[v] = 0: Q.enqueue(v)',
    '  if |order| < |V|: report a cycle',
    '  return order',
  ],

  run(g) {
    requireNodes(g);
    requireDirected(g);
    const rec = new Recorder(g);
    const adj = g.adjacency();
    const ids = g.nodeIds();
    const L = (id) => g.label(id);
    const indeg = {};
    for (const id of ids) indeg[id] = 0;
    for (const e of g.edges.values()) indeg[e.v]++;
    const queue = [];
    const order = [];
    let hl = null;
    rec.setDS(() => [
      dsNodes('queue', T.queue, queue),
      dsNodes('list', M('Topological order', 'トポロジカル順序'), order),
      dsTable(M('In-degrees (remaining edges)', '入次数（残っている辺）'), [C.node, M('indeg', '入次数')], ids.filter((id) => !order.includes(id)).map((id) => ({ cells: [L(id), String(indeg[id])], hl: id === hl, dim: indeg[id] === 0 }))),
    ]);
    const metrics = () => rec.metric('ordered', order.length).metric('queued', queue.length);
    for (const id of ids) rec.label(id, `in=${indeg[id]}`);
    metrics();
    rec.snap(1, M('Count the incoming edges of every node (badge “in=”).', '各頂点の入ってくる辺の数を数えます（バッジ「in=」）。'));
    for (const id of ids) {
      if (indeg[id] === 0) {
        queue.push(id);
        rec.node(id, 'frontier');
      }
    }
    metrics();
    rec.snap(2, M(`Nodes without incoming edges can go first: enqueue ${queue.map(L).join(', ') || 'none'}.`, `入ってくる辺のない頂点は先頭に置けます：${queue.map(L).join('、') || 'なし'} をキューへ。`));
    while (queue.length) {
      const u = queue.shift();
      order.push(u);
      hl = u;
      rec.node(u, 'current').label(u, `#${order.length}`);
      metrics();
      rec.snap(4, M(`Dequeue ${L(u)} and append it to the order (position ${order.length}).`, `${L(u)} を取り出して順序の ${order.length} 番目に追加します。`));
      for (const { v, key } of adj.get(u)) {
        indeg[v]--;
        hl = v;
        rec.edgeByKey(key, 'considering').label(v, `in=${indeg[v]}`);
        if (indeg[v] === 0) {
          queue.push(v);
          rec.node(v, 'frontier');
          metrics();
          rec.snap(7, M(`Remove ${L(u)}→${L(v)}: indeg[${L(v)}] becomes 0, so ${L(v)} is ready — enqueue it.`, `${L(u)}→${L(v)} を削除：indeg[${L(v)}] が 0 になったので ${L(v)} をキューへ。`));
        } else {
          metrics();
          rec.snap(6, M(`Remove ${L(u)}→${L(v)}: indeg[${L(v)}] = ${indeg[v]}, still waiting for other predecessors.`, `${L(u)}→${L(v)} を削除：indeg[${L(v)}] = ${indeg[v]}、まだ他の先行頂点を待ちます。`));
        }
        rec.edgeByKey(key, 'removed');
      }
      rec.node(u, 'done');
    }
    hl = null;
    const rest = ids.filter((id) => !order.includes(id));
    if (rest.length) {
      for (const id of rest) rec.node(id, 'cycle');
      for (const e of g.edges.values()) if (rest.includes(e.u) && rest.includes(e.v)) rec.edge(e.u, e.v, 'cycle');
      metrics();
      rec.snap(8, M(`The queue is empty but ${rest.length} node(s) remain (${rest.map(L).join(', ')}): each still has an incoming edge, so the graph contains a cycle. No topological order exists.`, `キューが空なのに ${rest.length} 個の頂点（${rest.map(L).join('、')}）が残っています：どれも入ってくる辺を持つので、グラフには閉路があります。トポロジカル順序は存在しません。`));
      return rec.finish({ order, cyclic: true, remaining: rest });
    }
    metrics();
    rec.snap(9, M(`Topological order: ${order.map(L).join(' → ')}. Every edge points from left to right in this order.`, `トポロジカル順序：${order.map(L).join(' → ')}。この順ではすべての辺が左から右を向きます。`));
    return rec.finish({ order, cyclic: false, remaining: [] });
  },
};
