import { M, fmt } from '../util.js';
import { Recorder, dsTable, dsKV } from '../frames.js';
import { T, C, requireNodes, requireUndirected, UnionFind } from './common.js';

export default {
  id: 'boruvka',
  category: 'mst',
  name: M('Borůvka’s algorithm', 'ボルーフカ法'),
  description: M(
    'Works in rounds: every component picks its cheapest outgoing edge, and all of those edges are added at once. Each round at least halves the number of components, so there are at most log₂ V rounds — which makes the method easy to parallelise.',
    'ラウンド制で動きます。各連結成分が外へ出る最も軽い辺を選び、それらを一度にすべて追加します。各ラウンドで成分数は半分以下になるので、ラウンド数は高々 log₂ V です。並列化しやすい手法です。',
  ),
  complexity: { time: 'O(E log V)', space: 'O(V + E)' },
  reference: {
    text: 'O. Borůvka, “O jistém problému minimálním” (1926); see Nešetřil, Milková & Nešetřilová, Discrete Math. 233 (2001)',
    url: 'https://doi.org/10.1016/S0012-365X(00)00224-7',
  },
  nimnet: {
    call: 'boruvkaMST(g)',
    code: () => [
      'let mst = g.boruvkaMST()',
      'for (u, v) in mst.edges:',
      '  echo u, " - ", v',
    ],
  },
  requires: { directed: 'undirected', source: false, weights: 'any' },
  defaultPreset: 'weighted',
  legend: { nodes: [], edges: ['candidate', 'tree', 'rejected'] },
  pseudocode: [
    'Boruvka(G):',
    '  T ← ∅; every node is its own component',
    '  while there is more than one component:',
    '    for each component C: cheapest[C] ← nil',
    '    for each edge (u, v, w) with comp(u) ≠ comp(v):',
    '      update cheapest[comp(u)] and cheapest[comp(v)]',
    '    if no cheapest edge exists: break   ▹ graph is disconnected',
    '    for each component C: add cheapest[C] to T (if not already merged)',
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
    // Strict total order on edges (ties broken by endpoints) — required for correctness.
    const better = (a, b) => !b || a.w < b.w || (a.w === b.w && (Math.min(a.u, a.v) < Math.min(b.u, b.v) || (Math.min(a.u, a.v) === Math.min(b.u, b.v) && Math.max(a.u, a.v) < Math.max(b.u, b.v))));
    const tree = [];
    let total = 0;
    let round = 0;
    let cheapest = new Map();
    const colorize = () => {
      for (const [root, members] of uf.groups()) for (const id of members) rec.color(id, root);
    };
    rec.setDS(() => [
      dsTable(M('Cheapest outgoing edge per component', '成分ごとの最軽量の外向き辺'), [M('component', '成分'), C.edge, C.w], [...uf.groups()].map(([root, members]) => {
        const e = cheapest.get(root);
        return { cells: [`{${members.map(L).join(',')}}`, e ? `${L(e.u)}–${L(e.v)}` : '–', e ? fmt(e.w) : '–'] };
      })),
      dsKV(T.vars, [
        { label: M('round', 'ラウンド'), value: round },
        { label: M('components', '連結成分数'), value: uf.groups().size },
        { label: M('total weight', '重み合計'), value: fmt(total) },
      ]),
    ]);
    const metrics = () => rec.metric('round', round).metric('treeEdges', tree.length).metric('totalWeight', fmt(total)).metric('components', uf.groups().size);
    colorize();
    metrics();
    rec.snap(1, M(`Start with ${ids.length} single-node components.`, `${ids.length} 個の単一頂点の成分から始めます。`));
    while (uf.groups().size > 1) {
      round++;
      cheapest = new Map();
      metrics();
      rec.snap(3, M(`Round ${round}: each of the ${uf.groups().size} components looks for its cheapest outgoing edge.`, `ラウンド ${round}：${uf.groups().size} 個の各成分が最も軽い外向き辺を探します。`));
      for (const e of edges) {
        const a = uf.find(e.u);
        const b = uf.find(e.v);
        if (a === b) {
          if (rec.edgeStates[e.key] !== 'tree') rec.edgeByKey(e.key, 'rejected');
          continue;
        }
        if (better(e, cheapest.get(a))) cheapest.set(a, e);
        if (better(e, cheapest.get(b))) cheapest.set(b, e);
      }
      for (const [k, st] of Object.entries(rec.edgeStates)) if (st === 'candidate') rec.edgeByKey(k, null);
      for (const e of cheapest.values()) rec.edgeByKey(e.key, 'candidate');
      if (cheapest.size === 0) {
        rec.snap(6, M('No edge leaves any component: the graph is disconnected, so the result is a minimum spanning forest.', 'どの成分からも外へ出る辺がありません：グラフは非連結なので、結果は最小全域森です。'));
        break;
      }
      rec.snap(5, M(`Scanned all edges: ${new Set([...cheapest.values()].map((e) => e.key)).size} distinct cheapest edges are highlighted.`, `全辺を走査：異なる最軽量辺 ${new Set([...cheapest.values()].map((e) => e.key)).size} 本を強調表示しています。`));
      const added = [];
      for (const e of [...cheapest.values()].sort((x, y) => x.w - y.w || x.u - y.u || x.v - y.v)) {
        if (uf.find(e.u) === uf.find(e.v)) continue;
        uf.union(e.u, e.v);
        tree.push([e.u, e.v, e.w]);
        total += e.w;
        added.push(e);
        rec.edgeByKey(e.key, 'tree');
      }
      colorize();
      metrics();
      rec.snap(7, M(`Add ${added.map((e) => `${L(e.u)}–${L(e.v)}`).join(', ')} at once. Components: ${uf.groups().size}; total weight ${fmt(total)}.`, `${added.map((e) => `${L(e.u)}–${L(e.v)}`).join('、')} を一度に追加。成分数：${uf.groups().size}、重み合計 ${fmt(total)}。`));
    }
    for (const e of edges) if (rec.edgeStates[e.key] !== 'tree') rec.edgeByKey(e.key, 'rejected');
    metrics();
    const comps = uf.groups().size;
    rec.snap(8, M(`Done after ${round} round(s): ${tree.length} edges, total weight ${fmt(total)}${comps > 1 ? ` (forest with ${comps} components)` : ''}.`, `${round} ラウンドで完了：辺 ${tree.length} 本、重み合計 ${fmt(total)}${comps > 1 ? `（${comps} 成分の森）` : ''}。`));
    return rec.finish({ edges: tree, weight: total, rounds: round });
  },
};
