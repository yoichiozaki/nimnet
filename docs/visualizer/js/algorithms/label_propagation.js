import { M } from '../util.js';
import { Recorder, dsSets, dsKV, dsTable } from '../frames.js';
import { mulberry32, shuffled } from '../rng.js';
import { C, requireNodes, requireUndirected, undirectedNeighbors, modularity } from './common.js';

/** Map community labels to palette indices: final communities by size first, then the rest by id. */
export function communityColorMap(finalGroups, allLabels) {
  const map = new Map();
  finalGroups
    .slice()
    .sort((a, b) => b.nodes.length - a.nodes.length || a.label - b.label)
    .forEach((grp, i) => map.set(grp.label, i));
  let next = map.size;
  for (const lab of [...allLabels].sort((a, b) => a - b)) if (!map.has(lab)) map.set(lab, next++);
  return (c) => (map.has(c) ? map.get(c) : c);
}

export function groupsOf(labelOf, ids) {
  const by = new Map();
  for (const id of ids) {
    const l = labelOf[id];
    if (!by.has(l)) by.set(l, []);
    by.get(l).push(id);
  }
  return [...by.entries()].map(([label, nodes]) => ({ label, nodes: nodes.sort((a, b) => a - b) })).sort((a, b) => b.nodes.length - a.nodes.length || a.label - b.label);
}

export default {
  id: 'labelPropagation',
  category: 'community',
  name: M('Label propagation', 'ラベル伝播法'),
  description: M(
    'Every node starts with a unique label. Nodes are visited in random order and adopt the label that most of their neighbours carry. Dense groups quickly agree on one label, which reveals communities in near-linear time — but the result depends on the random order (change the seed!).',
    '各頂点は固有のラベルから始めます。ランダムな順に頂点を訪れ、隣接頂点で最も多いラベルを採用します。密な集団はすぐに 1 つのラベルに揃い、ほぼ線形時間でコミュニティが現れます。ただし結果はランダムな順序に依存します（シードを変えてみましょう）。',
  ),
  complexity: { time: 'O(E) per round', space: 'O(V)' },
  reference: {
    text: 'U. N. Raghavan, R. Albert & S. Kumara, “Near linear time algorithm to detect community structures in large-scale networks”, Phys. Rev. E 76 (2007)',
    url: 'https://doi.org/10.1103/PhysRevE.76.036106',
  },
  options: [{ key: 'seed', type: 'number', label: M('Random seed', '乱数シード'), default: 1, min: 0, max: 99999, step: 1 }],
  nimnet: {
    call: 'labelPropagationCommunities(g)',
    code: () => ['let comms = g.labelPropagationCommunities()', 'for c in comms: echo c', 'echo "modularity: ", g.modularity(comms)'],
  },
  requires: { directed: 'undirected', source: false, weights: 'ignored' },
  defaultPreset: 'cliques',
  legend: { nodes: ['current'], edges: ['considering'] },
  pseudocode: [
    'LabelPropagation(G):',
    '  label[v] ← v for every v',
    '  repeat:',
    '    for each v in a random order:',
    '      count the labels of v’s neighbours',
    '      if label[v] is among the most frequent: keep it',
    '      else: label[v] ← a most frequent label (smallest on ties)',
    '  until a full round changes nothing (or 100 rounds)',
    '  return the groups of equal labels',
  ],

  run(g, { options = {} } = {}) {
    requireNodes(g);
    requireUndirected(g);
    const seed = Number.isFinite(Number(options.seed)) ? Math.trunc(Number(options.seed)) : 1;
    const rng = mulberry32(seed);
    const rec = new Recorder(g);
    const nb = undirectedNeighbors(g);
    const ids = g.nodeIds();
    const L = (id) => g.label(id);
    const label = Object.fromEntries(ids.map((id) => [id, id]));
    const seen = new Set(ids);
    let round = 0;
    let changes = 0;
    let counts = [];
    let q = modularity(g, groupsOf(label, ids).map((x) => x.nodes));
    const qs = [];
    const verbose = ids.length <= 60;
    rec.setDS(() => [
      dsTable(M('Neighbour label counts', '隣接頂点のラベル数'), [M('label', 'ラベル'), M('count', '数')], counts),
      dsSets(M('Communities (labels)', 'コミュニティ（ラベル）'), groupsOf(label, ids).map((x) => ({ color: x.label, nodes: x.nodes, label: L(x.label) }))),
      dsKV(M('Variables', '変数'), [
        { label: M('round', 'ラウンド'), value: round },
        { label: M('changes this round', 'このラウンドの変更数'), value: changes },
        { label: M('modularity Q', 'モジュラリティ Q'), value: q.toFixed(4) },
      ]),
    ]);
    const metrics = () => rec.metric('round', round).metric('communities', groupsOf(label, ids).length).metric('modularity', q.toFixed(4));
    for (const id of ids) rec.color(id, id);
    metrics();
    rec.snap(1, M(`Each of the ${ids.length} nodes starts with its own label (colour).`, `${ids.length} 個の頂点はそれぞれ固有のラベル（色）から始めます。`));
    for (round = 1; round <= 100; round++) {
      changes = 0;
      const order = shuffled(ids, rng);
      metrics();
      rec.snap(3, M(`Round ${round}: visit the nodes in random order (seed ${seed}).`, `ラウンド ${round}：ランダムな順に頂点を訪れます（シード ${seed}）。`));
      for (const v of order) {
        const nbs = nb.get(v);
        if (!nbs.length) continue;
        const cnt = new Map();
        for (const u of nbs) cnt.set(label[u], (cnt.get(label[u]) || 0) + 1);
        const best = Math.max(...cnt.values());
        const winners = [...cnt.entries()].filter(([, c]) => c === best).map(([l]) => l).sort((a, b) => a - b);
        counts = [...cnt.entries()].sort((a, b) => b[1] - a[1] || a[0] - b[0]).slice(0, 8).map(([l, c]) => ({ cells: [L(l), String(c)], hl: c === best }));
        const old = label[v];
        if (winners.includes(old)) {
          if (verbose) {
            rec.node(v, 'current');
            for (const u of nbs) rec.edge(u, v, 'considering');
            rec.snap(5, M(`${L(v)}: its label ${L(old)} is already among the most frequent (${best}×) — keep it.`, `${L(v)}：ラベル ${L(old)} はすでに最多（${best} 個）の 1 つ — そのまま。`));
            for (const u of nbs) rec.edge(u, v, null);
            rec.node(v, null);
          }
          continue;
        }
        label[v] = winners[0];
        seen.add(winners[0]);
        changes++;
        q = modularity(g, groupsOf(label, ids).map((x) => x.nodes));
        rec.color(v, label[v]).node(v, 'current');
        for (const u of nbs) rec.edge(u, v, 'considering');
        metrics();
        rec.snap(6, M(`${L(v)}: most frequent neighbour label is ${L(winners[0])} (${best}×${winners.length > 1 ? `, tie with ${winners.slice(1).map(L).join(', ')}` : ''}) → relabel ${L(old)} → ${L(winners[0])}.`, `${L(v)}：隣接頂点で最多のラベルは ${L(winners[0])}（${best} 個${winners.length > 1 ? `、${winners.slice(1).map(L).join('、')} と同数` : ''}）→ ${L(old)} から ${L(winners[0])} に変更。`));
        for (const u of nbs) rec.edge(u, v, null);
        rec.node(v, null);
      }
      counts = [];
      qs.push(q);
      metrics();
      if (changes === 0) {
        rec.snap(7, M(`Round ${round} changed nothing: every node carries a most frequent label among its neighbours. Stop.`, `ラウンド ${round} では変更なし：全頂点が隣接頂点の最多ラベルを持っています。終了。`));
        break;
      }
      rec.snap(7, M(`Round ${round}: ${changes} label change(s); Q = ${q.toFixed(4)}.`, `ラウンド ${round}：ラベル変更 ${changes} 回、Q = ${q.toFixed(4)}。`));
    }
    round = Math.min(round, 100);
    const groups = groupsOf(label, ids);
    metrics();
    rec.snap(8, M(`${groups.length} communities, modularity Q = ${q.toFixed(4)}.`, `コミュニティ ${groups.length} 個、モジュラリティ Q = ${q.toFixed(4)}。`));
    return rec.finish({ communities: groups.map((x) => x.nodes), label, modularity: q, rounds: round }, { mapColor: communityColorMap(groups, seen) });
  },
};
