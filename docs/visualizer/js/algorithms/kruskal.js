import { M, fmt } from '../util.js';
import { Recorder, dsTable, dsForest, dsKV } from '../frames.js';
import { T, C, requireNodes, requireUndirected, UnionFind } from './common.js';

export default {
  id: 'kruskal',
  category: 'mst',
  name: M('Kruskal’s algorithm', 'クラスカル法'),
  description: M(
    'Scans the edges from lightest to heaviest and keeps an edge whenever it joins two different trees. A union–find (disjoint-set) forest with union by rank and path compression answers “same tree?” in near-constant time.',
    '辺を軽い順に調べ、異なる木をつなぐ辺だけを採用します。「同じ木か？」の判定には、ランクによる併合と経路圧縮を使う Union-Find（素集合森）を用い、ほぼ定数時間で答えます。',
  ),
  complexity: { time: 'O(E log E)', space: 'O(V + E)' },
  reference: {
    text: 'J. B. Kruskal, “On the shortest spanning subtree of a graph and the traveling salesman problem”, Proc. AMS 7 (1956); R. E. Tarjan, union–find analysis, JACM 22 (1975)',
    url: 'https://doi.org/10.1090/S0002-9939-1956-0078686-7',
  },
  nimnet: {
    call: 'kruskalMST(g) / kruskalMSTWeight(g)',
    code: () => [
      'let mst = g.kruskalMST()',
      'for (u, v) in mst.edges:',
      '  echo u, " - ", v',
      'echo "total weight: ", g.kruskalMSTWeight()',
    ],
  },
  requires: { directed: 'undirected', source: false, weights: 'any' },
  defaultPreset: 'weighted',
  legend: { nodes: [], edges: ['considering', 'tree', 'rejected'] },
  pseudocode: [
    'Kruskal(G):',
    '  T ← ∅; MAKE-SET(v) for each v ∈ V',
    '  sort E by weight (non-decreasing)',
    '  for each edge (u, v, w) in sorted order:',
    '    if FIND(u) ≠ FIND(v):   ▹ different trees',
    '      T ← T ∪ {(u, v)}; UNION(u, v)',
    '    else: skip   ▹ would close a cycle',
    '    if |T| = |V| − 1: break',
    '  return T',
  ],

  run(g) {
    requireNodes(g);
    requireUndirected(g);
    const rec = new Recorder(g);
    const ids = g.nodeIds();
    const L = (id) => g.label(id);
    const uf = new UnionFind(ids);
    const edges = g.edgeList().map((e) => ({ u: e.u, v: e.v, w: g.weightOf(e), key: g.key(e.u, e.v) }));
    edges.sort((a, b) => a.w - b.w || a.u - b.u || a.v - b.v);
    const status = {};
    const tree = [];
    let total = 0;
    let idx = -1;
    let hl = [];
    // Show at most a window of the sorted edge list around the cursor.
    const windowRows = () => {
      const lo = Math.max(0, Math.min(idx - 4, edges.length - 12));
      return edges.slice(lo, lo + 12).map((e, i) => ({
        cells: [`${L(e.u)}–${L(e.v)}`, fmt(e.w), status[e.key] ? status[e.key] : ''],
        hl: lo + i === idx,
        dim: status[e.key] === '✗',
      }));
    };
    const colorize = () => {
      const groups = uf.groups();
      for (const [root, members] of groups) {
        for (const id of members) rec.color(id, members.length >= 2 ? root : null);
      }
    };
    rec.setDS(() => [
      dsTable(M(`Edges sorted by weight (${edges.length})`, `重み順の辺（${edges.length} 本）`), [C.edge, C.w, C.status], windowRows()),
      dsForest(M('Union–find forest (arrows point to parents)', 'Union-Find 森（矢印は親を指す）'), uf.parent, hl),
      dsKV(T.vars, [
        { label: M('|T|', '|T|'), value: `${tree.length} / ${Math.max(0, ids.length - 1)}` },
        { label: M('total weight', '重み合計'), value: fmt(total) },
      ]),
    ]);
    const metrics = () => rec.metric('treeEdges', tree.length).metric('totalWeight', fmt(total)).metric('edgeChecks', Math.max(0, idx + 1));
    metrics();
    rec.snap(1, M(`Every node starts in its own set (${ids.length} singleton trees).`, `各頂点はそれぞれ独立した集合です（単一頂点の木が ${ids.length} 本）。`));
    rec.snap(2, M(`Sort the ${edges.length} edges by weight.`, `${edges.length} 本の辺を重みでソートします。`));
    for (idx = 0; idx < edges.length; idx++) {
      if (tree.length === ids.length - 1) break;
      const e = edges[idx];
      rec.edgeByKey(e.key, 'considering');
      const ru = uf.find(e.u);
      const rv = uf.find(e.v);
      hl = [e.u, e.v];
      metrics();
      rec.snap(4, M(`Edge ${L(e.u)}–${L(e.v)} (w = ${fmt(e.w)}): FIND(${L(e.u)}) = ${L(ru)}, FIND(${L(e.v)}) = ${L(rv)}.`, `辺 ${L(e.u)}–${L(e.v)}（重み ${fmt(e.w)}）：FIND(${L(e.u)}) = ${L(ru)}、FIND(${L(e.v)}) = ${L(rv)}。`));
      if (ru !== rv) {
        const root = uf.union(e.u, e.v);
        tree.push([e.u, e.v, e.w]);
        total += e.w;
        status[e.key] = '✓';
        rec.edgeByKey(e.key, 'tree');
        colorize();
        hl = [root];
        metrics();
        rec.snap(5, M(`Different trees → keep the edge and UNION them (new root ${L(root)}). Total = ${fmt(total)}.`, `異なる木 → 辺を採用して UNION（新しい根 ${L(root)}）。合計 = ${fmt(total)}。`));
      } else {
        status[e.key] = '✗';
        rec.edgeByKey(e.key, 'rejected');
        metrics();
        rec.snap(6, M(`Same root ${L(ru)} → ${L(e.u)} and ${L(e.v)} are already connected; the edge would close a cycle. Skip.`, `同じ根 ${L(ru)} → ${L(e.u)} と ${L(e.v)} は既に連結で、閉路ができるのでスキップ。`));
      }
    }
    hl = [];
    idx = Math.min(idx, edges.length - 1);
    const done = tree.length === ids.length - 1;
    if (done && idx < edges.length - 1) {
      rec.snap(7, M(`|T| = |V| − 1 = ${tree.length}: the tree is complete; the remaining edges need not be examined.`, `|T| = |V| − 1 = ${tree.length}：木が完成したので残りの辺は調べなくてよいです。`));
    }
    const comps = uf.groups().size;
    metrics();
    rec.snap(8, M(`Done: ${comps > 1 ? `minimum spanning forest (${comps} components)` : 'minimum spanning tree'} with ${tree.length} edges, total weight ${fmt(total)}.`, `完了：${comps > 1 ? `最小全域森（${comps} 個の連結成分）` : '最小全域木'}、辺 ${tree.length} 本、重み合計 ${fmt(total)}。`));
    return rec.finish({ edges: tree, weight: total });
  },
};
