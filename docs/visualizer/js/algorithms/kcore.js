import { M } from '../util.js';
import { Recorder, dsTable, dsKV, dsSets } from '../frames.js';
import { C, requireNodes, requireUndirected, undirectedNeighbors } from './common.js';

export default {
  id: 'kcore',
  category: 'centrality',
  name: M('k-core decomposition', 'k-コア分解'),
  description: M(
    'The k-core is the largest subgraph in which every node has degree ≥ k. Peeling computes every node’s core number: repeatedly delete a node of minimum remaining degree; the current threshold k never decreases. Highly connected “cores” of a network stand out.',
    'k-コアは全頂点の次数が k 以上となる最大の部分グラフです。剥離法で各頂点のコア数を求めます：残り次数が最小の頂点を繰り返し削除し、そのときの閾値 k（単調非減少）を記録します。ネットワークの密な「中核」が浮かび上がります。',
  ),
  complexity: { time: 'O(V + E) with bucket queues', space: 'O(V)' },
  reference: {
    text: 'V. Batagelj & M. Zaveršnik, “An O(m) algorithm for cores decomposition of networks” (2003); S. B. Seidman, Social Networks 5 (1983)',
    url: 'https://arxiv.org/abs/cs/0310049',
  },
  nimnet: {
    call: 'coreNumber(g) / kCore(g, k)',
    code: () => [
      'let core = g.coreNumber()',
      'echo core',
      'var kmax = 0',
      'for c in core.values: kmax = max(kmax, c)',
      'echo "main core: ", toSeq(g.kCore(kmax).nodes)',
    ],
    imports: ['std/sequtils'],
  },
  requires: { directed: 'undirected', source: false, weights: 'ignored' },
  defaultPreset: 'karate',
  legend: { nodes: ['current', 'removed'], edges: ['removed'] },
  pseudocode: [
    'CoreNumbers(G):   ▹ peeling (Batagelj–Zaveršnik)',
    '  deg[v] ← degree of v for every v;  k ← 0',
    '  while nodes remain:',
    '    u ← a remaining node with minimum deg[u]',
    '    k ← max(k, deg[u]);  core[u] ← k',
    '    delete u: deg[v] ← deg[v] − 1 for each remaining neighbour v',
    '  return core   ▹ k-core = { v : core[v] ≥ k }',
  ],

  run(g) {
    requireNodes(g);
    requireUndirected(g);
    const rec = new Recorder(g);
    const nb = undirectedNeighbors(g);
    const ids = g.nodeIds();
    const L = (id) => g.label(id);
    const deg = new Map(ids.map((id) => [id, nb.get(id).length]));
    const removed = new Set();
    const core = {};
    let k = 0;
    let pick = null;
    const remaining = () => ids.filter((id) => !removed.has(id)).sort((a, b) => deg.get(a) - deg.get(b) || a - b);
    const shells = () => {
      const by = new Map();
      for (const [id, c] of Object.entries(core)) {
        if (!by.has(c)) by.set(c, []);
        by.get(c).push(Number(id));
      }
      return [...by.entries()].sort((a, b) => b[0] - a[0]).map(([c, nodes]) => ({ color: c, nodes: nodes.sort((a, b) => a - b), label: `k=${c}` }));
    };
    rec.setDS(() => [
      dsTable(M('Remaining nodes (min degree first)', '残りの頂点（次数の小さい順）'), [C.node, M('deg', '次数')], remaining().slice(0, 14).map((id) => ({ cells: [L(id), String(deg.get(id))], hl: id === pick }))),
      dsKV(M('Variables', '変数'), [
        { label: M('current k', '現在の k'), value: k },
        { label: M('remaining nodes', '残りの頂点数'), value: ids.length - removed.size },
      ]),
      dsSets(M('Shells (core number)', 'シェル（コア数）'), shells()),
    ]);
    const metrics = () => rec.metric('k', k).metric('removedNodes', removed.size);
    for (const id of ids) rec.label(id, `d${deg.get(id)}`);
    metrics();
    rec.snap(1, M('Start with the full graph; badges show each node’s current degree.', 'グラフ全体から始めます。バッジは各頂点の現在の次数です。'));
    while (removed.size < ids.length) {
      const u = remaining()[0];
      pick = u;
      rec.node(u, 'current');
      rec.snap(3, M(`${L(u)} has the minimum remaining degree ${deg.get(u)}.`, `${L(u)} の残り次数 ${deg.get(u)} が最小です。`));
      const raised = deg.get(u) > k;
      k = Math.max(k, deg.get(u));
      core[u] = k;
      rec.color(u, k).label(u, `k${k}`);
      metrics();
      rec.snap(4, raised
        ? M(`Every remaining node has degree ≥ ${k}: the remaining nodes form the ${k}-core. core[${L(u)}] = ${k}.`, `残りの頂点はすべて次数 ${k} 以上：残りの頂点が ${k}-コアです。core[${L(u)}] = ${k}。`)
        : M(`core[${L(u)}] = k = ${k}.`, `core[${L(u)}] = k = ${k}。`));
      removed.add(u);
      const dec = [];
      for (const v of nb.get(u)) {
        rec.edge(u, v, 'removed');
        if (removed.has(v)) continue;
        deg.set(v, deg.get(v) - 1);
        rec.label(v, `d${deg.get(v)}`);
        dec.push(v);
      }
      rec.node(u, 'removed');
      pick = null;
      metrics();
      rec.snap(5, M(`Delete ${L(u)}${dec.length ? `; the degrees of ${dec.map(L).join(', ')} drop by 1` : ''}.`, `${L(u)} を削除${dec.length ? `。${dec.map(L).join('、')} の次数が 1 減ります` : ''}。`));
    }
    for (const id of ids) rec.node(id, null).label(id, `k${core[id]}`);
    for (const e of g.edges.values()) rec.edge(e.u, e.v, null);
    const kmax = Math.max(...Object.values(core));
    const main = ids.filter((id) => core[id] === kmax);
    for (const id of ids) if (core[id] !== kmax) rec.node(id, 'removed');
    metrics();
    rec.snap(6, M(`Core numbers found (badges, colours). The main core is the ${kmax}-core: {${main.map(L).join(', ')}}.`, `コア数が求まりました（バッジと色）。主コアは ${kmax}-コア：{${main.map(L).join(', ')}}。`));
    return rec.finish({ core, kmax });
  },
};
