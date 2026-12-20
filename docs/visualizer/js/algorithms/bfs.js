import { M, fmt } from '../util.js';
import { Recorder, dsNodes, dsTable } from '../frames.js';
import { T, C, requireSource } from './common.js';

export default {
  id: 'bfs',
  category: 'traversal',
  name: M('Breadth-first search (BFS)', '幅優先探索 (BFS)'),
  description: M(
    'Explores the graph in layers: first the source, then all nodes one edge away, then two edges away, … using a FIFO queue. The BFS tree gives shortest paths measured in number of edges.',
    '始点から近い順に「層」ごとに探索します（FIFO キューを使用）。BFS 木は辺の本数で測った最短経路になります。',
  ),
  complexity: { time: 'O(V + E)', space: 'O(V)' },
  reference: {
    text: 'E. F. Moore, “The shortest path through a maze”, Proc. Int. Symposium on the Theory of Switching (1959)',
    url: 'https://en.wikipedia.org/wiki/Breadth-first_search',
  },
  nimnet: {
    call: 'bfsEdges(g, s) / bfsTree(g, s)',
    code: (c) => [
      `for (u, v) in g.bfsEdges(${c.s}):`,
      '  echo u, " -> ", v',
      `echo "layers: ", g.bfsLayers(${c.s})`,
    ],
  },
  requires: { directed: 'any', source: true },
  defaultPreset: 'petersen',
  legend: { nodes: ['current', 'frontier', 'done', 'unreached'], edges: ['considering', 'tree', 'nontree'] },
  pseudocode: [
    'BFS(G, s):',
    '  for each v ∈ V: dist[v] ← ∞; parent[v] ← nil',
    '  dist[s] ← 0; Q ← [s]',
    '  while Q ≠ ∅:',
    '    u ← Q.dequeue()',
    '    for each v ∈ Adj[u]:',
    '      if dist[v] = ∞:',
    '        dist[v] ← dist[u] + 1; parent[v] ← u',
    '        Q.enqueue(v)',
    '  return dist, parent',
  ],

  run(g, { source: s }) {
    requireSource(g, s);
    const rec = new Recorder(g);
    const adj = g.adjacency();
    const ids = g.nodeIds();
    const dist = {};
    const parent = {};
    const order = [];
    const queue = [];
    let examined = 0;
    let hl = null;
    for (const id of ids) {
      dist[id] = Infinity;
      rec.label(id, '∞');
    }
    rec.setDS(() => [
      dsNodes('queue', T.queue, queue),
      dsTable(T.dist, [C.node, C.dist, C.parent], ids.map((id) => ({
        cells: [g.label(id), fmt(dist[id]), parent[id] === undefined ? '–' : g.label(parent[id])],
        hl: id === hl,
        dim: dist[id] === Infinity,
      }))),
    ]);
    const L = (id) => g.label(id);
    rec.metric('visited', 0).metric('edgesExamined', 0);
    rec.snap(1, M('Initialise: every distance is ∞ and no node has a parent.', '初期化：すべての距離を ∞、親を nil にします。'));

    dist[s] = 0;
    queue.push(s);
    order.push(s);
    rec.node(s, 'frontier').label(s, 0).metric('visited', 1);
    hl = s;
    rec.snap(2, M(`Start at the source ${L(s)}: dist = 0, enqueue it.`, `始点 ${L(s)} から開始：距離 0 としてキューに入れます。`));

    while (queue.length) {
      const u = queue.shift();
      hl = u;
      rec.node(u, 'current');
      rec.snap(4, M(`Dequeue ${L(u)} (dist ${dist[u]}) — the oldest node in the queue.`, `キューの先頭 ${L(u)}（距離 ${dist[u]}）を取り出します。`));
      for (const { v, key } of adj.get(u)) {
        examined++;
        const prev = rec.edgeStates[key];
        rec.edgeByKey(key, 'considering').metric('edgesExamined', examined);
        if (dist[v] === Infinity) {
          rec.snap(6, M(`Edge ${L(u)}→${L(v)}: ${L(v)} has not been seen yet (dist = ∞).`, `辺 ${L(u)}→${L(v)}：${L(v)} は未発見です（距離 = ∞）。`));
          dist[v] = dist[u] + 1;
          parent[v] = u;
          queue.push(v);
          order.push(v);
          hl = v;
          rec.edgeByKey(key, 'tree').node(v, 'frontier').label(v, dist[v]).metric('visited', order.length);
          rec.snap(8, M(`Discover ${L(v)}: dist = ${dist[v]}, parent = ${L(u)}. Enqueue ${L(v)}.`, `${L(v)} を発見：距離 = ${dist[v]}、親 = ${L(u)}。キューに追加します。`));
        } else {
          rec.snap(6, M(`Edge ${L(u)}→${L(v)}: ${L(v)} was already discovered (dist ${dist[v]}), nothing to do.`, `辺 ${L(u)}→${L(v)}：${L(v)} は発見済み（距離 ${dist[v]}）なので何もしません。`));
          rec.edgeByKey(key, prev === 'tree' ? 'tree' : 'nontree');
        }
        hl = u;
      }
      rec.node(u, 'done');
      rec.snap(3, M(`All neighbours of ${L(u)} handled; ${L(u)} is finished. Queue: [${queue.map(L).join(', ')}].`, `${L(u)} の隣接頂点をすべて処理しました。キュー：[${queue.map(L).join(', ')}]。`));
    }
    hl = null;
    const unreached = ids.filter((id) => dist[id] === Infinity);
    for (const id of unreached) rec.node(id, 'unreached');
    const maxDist = Math.max(...order.map((id) => dist[id]));
    rec.snap(9, M(
      `Done. Reached ${order.length} node(s) in ${maxDist + 1} layer(s)${unreached.length ? `; ${unreached.length} node(s) are unreachable` : ''}. The thick tree edges form the BFS tree (shortest paths in edges).`,
      `完了。${maxDist + 1} 層で ${order.length} 頂点に到達しました${unreached.length ? `（到達不能 ${unreached.length} 頂点）` : ''}。太い木辺が BFS 木（辺数最小の最短経路）です。`,
    ));
    return rec.finish({ dist, parent, order });
  },
};
