import { M, fmt } from '../util.js';
import { Recorder, dsSets, dsKV, dsTable, dsChart } from '../frames.js';
import { mulberry32, shuffled } from '../rng.js';
import { requireNodes, requireUndirected, requireNonNegative, modularity } from './common.js';
import { communityColorMap, groupsOf } from './label_propagation.js';

const fmtNum = (x) => (Number.isInteger(x) ? x.toFixed(1) : String(x));

export default {
  id: 'louvain',
  category: 'community',
  name: M('Louvain method', 'Louvain 法'),
  description: M(
    'Greedy modularity optimisation in two alternating phases. Local moving: each node joins the neighbouring community that increases modularity Q the most. Aggregation: every community is collapsed into a single super-node (internal edges become self-loops) and the process repeats on the smaller graph until nothing moves.',
    'モジュラリティの貪欲最適化を 2 つのフェーズの繰り返しで行います。局所移動：各頂点を、モジュラリティ Q が最も増える隣接コミュニティへ移します。集約：各コミュニティを 1 つの超頂点に縮約し（内部の辺は自己ループになる）、何も動かなくなるまで小さくなったグラフで繰り返します。',
  ),
  complexity: { time: '≈ O(E log V) in practice', space: 'O(V + E)' },
  reference: {
    text: 'V. D. Blondel, J.-L. Guillaume, R. Lambiotte & E. Lefebvre, “Fast unfolding of communities in large networks”, J. Stat. Mech. (2008) P10008',
    url: 'https://doi.org/10.1088/1742-5468/2008/10/P10008',
  },
  options: [
    { key: 'resolution', type: 'number', label: M('Resolution γ', '解像度 γ'), default: 1, min: 0.1, max: 5, step: 0.1 },
    { key: 'seed', type: 'number', label: M('Random seed', '乱数シード'), default: 1, min: 0, max: 99999, step: 1 },
  ],
  nimnet: {
    call: 'louvainCommunities(g, resolution = 1.0, seed = 0)',
    code: (c) => [
      `let comms = g.louvainCommunities(resolution = ${fmtNum(Number(c.options.resolution ?? 1))}, seed = ${Math.trunc(Number(c.options.seed ?? 1)) || 0})`,
      'for c in comms: echo c',
      'echo "modularity: ", g.modularity(comms)',
    ],
  },
  requires: { directed: 'undirected', source: false, weights: 'nonnegative' },
  defaultPreset: 'karate',
  legend: { nodes: ['current'], edges: ['intra', 'considering'] },
  pseudocode: [
    'Louvain(G, γ):',
    '  put every node in its own community',
    '  repeat:                                  ▸ phase 1: local moving',
    '    for each node i in random order:',
    '      remove i from its community D',
    '      ΔQ(C) ← k_i,C / m − γ · Σtot(C) · k_i / (2m²)  for neighbouring C',
    '      move i to the C with the largest ΔQ (stay in D on ties)',
    '    until a full pass moves no node',
    '  if no node moved in this level: return communities',
    '  collapse each community into a super-node  ▸ phase 2: aggregation',
    '  (internal edge weight becomes a self-loop) and go back to phase 1',
  ],

  run(g, { options = {} } = {}) {
    requireNodes(g);
    requireUndirected(g);
    requireNonNegative(g);
    let gamma = Number(options.resolution ?? 1);
    if (!Number.isFinite(gamma) || gamma <= 0) gamma = 1;
    const seed = Number.isFinite(Number(options.seed)) ? Math.trunc(Number(options.seed)) : 1;
    const rng = mulberry32(seed);
    const rec = new Recorder(g);
    const ids = g.nodeIds();
    const L = (id) => g.label(id);

    // Super-node graph. Each super-node is named after a founding original id.
    let members = new Map(ids.map((id) => [id, [id]]));
    let adj = new Map(ids.map((id) => [id, new Map()]));
    let self = new Map(ids.map((id) => [id, 0]));
    let m = 0;
    for (const e of g.edges.values()) {
      const w = g.weightOf(e);
      m += w;
      adj.get(e.u).set(e.v, (adj.get(e.u).get(e.v) || 0) + w);
      adj.get(e.v).set(e.u, (adj.get(e.v).get(e.u) || 0) + w);
    }

    const label = Object.fromEntries(ids.map((id) => [id, id])); // original node -> community
    const commOf = new Map(ids.map((id) => [id, id])); // super-node -> community
    const groups = () => groupsOf(label, ids);
    let Q = modularity(g, groups().map((x) => x.nodes), gamma);
    const qSeries = [Q];
    let level = 0;
    let pass = 0;
    let moves = 0;
    let cand = [];
    rec.setDS(() => [
      dsTable(M('Candidate communities for the current node', '現在の頂点の移動先候補'), [M('community', 'コミュニティ'), M('k_i,C', 'k_i,C'), M('Σtot(C)', 'Σtot(C)'), M('ΔQ', 'ΔQ')], cand),
      dsChart(M('Modularity Q', 'モジュラリティ Q'), qSeries, { yLabel: 'Q' }),
      dsSets(M('Communities', 'コミュニティ'), groups().map((x) => ({ color: x.label, nodes: x.nodes, label: L(x.label) }))),
      dsKV(M('Variables', '変数'), [
        { label: M('level', 'レベル'), value: level },
        { label: M('pass', 'パス'), value: pass },
        { label: M('super-nodes', '超頂点数'), value: members.size },
        { label: M('m (total weight)', 'm（重みの合計）'), value: fmt(m, 3) },
        { label: M('γ', 'γ'), value: gamma },
        { label: M('Q', 'Q'), value: Q.toFixed(4) },
      ]),
    ]);
    const paintEdges = () => {
      for (const e of g.edges.values()) rec.edge(e.u, e.v, label[e.u] === label[e.v] ? 'intra' : null);
    };
    const metrics = () => rec.metric('level', level).metric('moves', moves).metric('communities', groups().length).metric('modularity', Q.toFixed(4));
    for (const id of ids) rec.color(id, id);
    metrics();
    rec.snap(1, M(`Start with ${ids.length} singleton communities. Q = ${Q.toFixed(4)}, total edge weight m = ${fmt(m, 3)}.`, `${ids.length} 個の単独コミュニティから始めます。Q = ${Q.toFixed(4)}、辺の重みの合計 m = ${fmt(m, 3)}。`));
    if (m === 0) {
      rec.snap(8, M('The graph has no edges (or only zero weights): modularity is undefined, every node stays alone.', '辺がない（または重みがすべて 0）ため、モジュラリティは定義されず各頂点は単独のままです。'));
      return rec.finish({ communities: groups().map((x) => x.nodes), modularity: 0, levels: 0 }, { mapColor: communityColorMap(groups(), new Set(ids)) });
    }

    const seen = new Set(ids);
    const verbose = ids.length <= 40;
    for (level = 1; level <= 20; level++) {
      const sup = [...members.keys()].sort((a, b) => a - b);
      const k = new Map(sup.map((i) => [i, 2 * self.get(i) + [...adj.get(i).values()].reduce((a, b) => a + b, 0)]));
      const tot = new Map();
      for (const i of sup) tot.set(commOf.get(i), (tot.get(commOf.get(i)) || 0) + k.get(i));
      let movedThisLevel = false;
      const highlight = (i, state) => {
        for (const v of members.get(i)) rec.node(v, state);
      };
      for (pass = 1; pass <= 50; pass++) {
        let movedThisPass = 0;
        const order = shuffled(sup, rng);
        if (level > 1 || pass > 1 || verbose) rec.snap(3, M(`Level ${level}, pass ${pass}: visit the ${sup.length} ${level === 1 ? 'nodes' : 'super-nodes'} in random order.`, `レベル ${level}・パス ${pass}：${sup.length} 個の${level === 1 ? '頂点' : '超頂点'}をランダムな順に訪れます。`));
        for (const i of order) {
          const D = commOf.get(i);
          const ki = k.get(i);
          tot.set(D, tot.get(D) - ki);
          const kin = new Map([[D, 0]]);
          for (const [j, w] of adj.get(i)) {
            const c = commOf.get(j);
            kin.set(c, (kin.get(c) || 0) + w);
          }
          const gain = (c) => kin.get(c) / m - (gamma * (tot.get(c) || 0) * ki) / (2 * m * m);
          let best = D;
          let bestGain = gain(D);
          for (const c of [...kin.keys()].sort((a, b) => a - b)) {
            const gc = gain(c);
            if (gc > bestGain + 1e-12) {
              best = c;
              bestGain = gc;
            }
          }
          const moved = best !== D;
          const name = level === 1 ? L(i) : M(`super-node ${L(i)} (${members.get(i).length} nodes)`, `超頂点 ${L(i)}（${members.get(i).length} 頂点）`);
          const nm = typeof name === 'string' ? M(name, name) : name;
          if (moved || verbose || level > 1) {
            cand = [...kin.keys()]
              .sort((a, b) => gain(b) - gain(a) || a - b)
              .slice(0, 8)
              .map((c) => ({ cells: [`${L(c)}${c === D ? ' (D)' : ''}`, fmt(kin.get(c), 3), fmt(tot.get(c) || 0, 3), (gain(c) - gain(D)).toFixed(4)], hl: c === best }));
            highlight(i, 'current');
            rec.snap(5, M(`${nm.en}: remove it from community ${L(D)} and evaluate ${kin.size} candidate communit${kin.size === 1 ? 'y' : 'ies'} (ΔQ shown relative to staying).`, `${nm.ja}：コミュニティ ${L(D)} から外し、候補 ${kin.size} 個を評価します（ΔQ は留まる場合との差）。`));
          }
          tot.set(best, (tot.get(best) || 0) + ki);
          if (moved) {
            commOf.set(i, best);
            for (const v of members.get(i)) {
              label[v] = best;
              rec.color(v, best);
            }
            movedThisPass++;
            moves++;
            movedThisLevel = true;
            Q = modularity(g, groups().map((x) => x.nodes), gamma);
            paintEdges();
            metrics();
            rec.snap(6, M(`Move ${nm.en} from ${L(D)} to ${L(best)}: ΔQ = +${(bestGain - gain(D)).toFixed(4)} → Q = ${Q.toFixed(4)}.`, `${nm.ja}を ${L(D)} から ${L(best)} へ移動：ΔQ = +${(bestGain - gain(D)).toFixed(4)} → Q = ${Q.toFixed(4)}。`));
          } else if (verbose || level > 1) {
            rec.snap(6, M(`${nm.en} stays in ${L(D)}: no neighbouring community improves Q.`, `${nm.ja}は ${L(D)} に留まります：Q を改善する隣接コミュニティがありません。`));
          }
          highlight(i, null);
          cand = [];
        }
        qSeries.push(Q);
        metrics();
        if (movedThisPass === 0) {
          rec.snap(7, M(`Pass ${pass} moved nothing: local optimum reached at this level (Q = ${Q.toFixed(4)}).`, `パス ${pass} では移動なし：このレベルの局所最適に到達（Q = ${Q.toFixed(4)}）。`));
          break;
        }
        rec.snap(7, M(`Pass ${pass} finished with ${movedThisPass} move(s); Q = ${Q.toFixed(4)}. Repeat until a pass moves nothing.`, `パス ${pass} で ${movedThisPass} 回移動、Q = ${Q.toFixed(4)}。移動がなくなるまで繰り返します。`));
      }
      if (!movedThisLevel) {
        rec.snap(8, M(`No node moved at level ${level}: the partition is final.`, `レベル ${level} では移動がありませんでした：分割が確定しました。`));
        break;
      }
      // Aggregation phase.
      const newMembers = new Map();
      const newAdj = new Map();
      const newSelf = new Map();
      for (const i of sup) {
        const c = commOf.get(i);
        if (!newMembers.has(c)) {
          newMembers.set(c, []);
          newAdj.set(c, new Map());
          newSelf.set(c, 0);
        }
        newMembers.get(c).push(...members.get(i));
        newSelf.set(c, newSelf.get(c) + self.get(i));
      }
      for (const i of sup) {
        const ci = commOf.get(i);
        for (const [j, w] of adj.get(i)) {
          const cj = commOf.get(j);
          if (ci === cj) {
            if (i < j) newSelf.set(ci, newSelf.get(ci) + w);
          } else {
            newAdj.get(ci).set(cj, (newAdj.get(ci).get(cj) || 0) + w);
          }
        }
      }
      for (const list of newMembers.values()) list.sort((a, b) => a - b);
      members = newMembers;
      adj = newAdj;
      self = newSelf;
      commOf.clear();
      for (const c of members.keys()) {
        commOf.set(c, c);
        seen.add(c);
      }
      paintEdges();
      metrics();
      rec.snap(9, M(`Aggregation: collapse the ${members.size} communities into super-nodes. Edges inside a community (highlighted) become self-loops; edges between communities are summed.`, `集約：${members.size} 個のコミュニティを超頂点に縮約します。コミュニティ内部の辺（強調表示）は自己ループに、コミュニティ間の辺は重みを合算します。`));
      if (members.size === 1) {
        rec.snap(8, M('Only one super-node is left — nothing more to merge.', '超頂点が 1 つだけになりました — これ以上の併合はありません。'));
        break;
      }
    }
    level = Math.min(level, 20);
    const final = groups();
    Q = modularity(g, final.map((x) => x.nodes), gamma);
    metrics();
    rec.snap(8, M(`Result: ${final.length} communities with modularity Q = ${Q.toFixed(4)}.`, `結果：コミュニティ ${final.length} 個、モジュラリティ Q = ${Q.toFixed(4)}。`));
    return rec.finish({ communities: final.map((x) => x.nodes), label: { ...label }, modularity: Q, levels: level }, { mapColor: communityColorMap(final, seen) });
  },
};
