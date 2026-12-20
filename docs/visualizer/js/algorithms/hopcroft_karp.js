import { M, InputError } from '../util.js';
import { Recorder, dsNodes, dsKV, dsTable } from '../frames.js';
import { C, requireNodes, requireUndirected, undirectedNeighbors, bipartition } from './common.js';

export default {
  id: 'hopcroftKarp',
  category: 'flow',
  name: M('Bipartite matching (Hopcroft–Karp)', '二部マッチング（ホップクロフト–カープ法）'),
  description: M(
    'Finds a maximum matching in a bipartite graph. Each phase runs a BFS that layers the graph by alternating paths (unmatched edge left→right, matched edge right→left) starting from the free left nodes, then a DFS finds a maximal set of vertex-disjoint shortest augmenting paths and flips them. Only O(√V) phases are needed.',
    '二部グラフの最大マッチングを求めます。各フェーズでは、自由な左側頂点から交互路（非マッチ辺で左→右、マッチ辺で右→左）で BFS による層分けを行い、DFS で頂点素な最短増加路の極大集合を見つけて反転させます。フェーズ数は O(√V) で済みます。',
  ),
  complexity: { time: 'O(E √V)', space: 'O(V)' },
  reference: {
    text: 'J. E. Hopcroft & R. M. Karp, “An n^{5/2} algorithm for maximum matchings in bipartite graphs”, SIAM J. Computing 2(4) (1973)',
    url: 'https://doi.org/10.1137/0202019',
  },
  nimnet: {
    call: 'maximumMatching(g)',
    code: () => ['let matching = g.maximumMatching()', 'echo "size: ", matching.len', 'for (u, v) in matching:', '  echo u, " - ", v'],
  },
  requires: { directed: 'undirected', source: false, weights: 'ignored', bipartite: true },
  defaultPreset: 'bipartite',
  legend: { nodes: ['current', 'matched', 'deadend'], edges: ['level', 'alt', 'matched', 'path'] },
  pseudocode: [
    'HopcroftKarp(G = (L ∪ R, E)):',
    '  matchL[u] ← nil, matchR[v] ← nil for all u ∈ L, v ∈ R',
    '  repeat:',
    '    BFS: free u ∈ L get layer 0; follow unmatched L→R, then matched R→L edges',
    '    if no free right node was reached: break   ▹ no augmenting path (Berge)',
    '    for each free u ∈ L: if DFS(u): |M| ← |M| + 1',
    '  return M',
    'DFS(u):',
    '  for each neighbour v of u:',
    '    w ← matchR[v]',
    '    if (w = nil and v is in the last layer) or (layer[w] = layer[u] + 1 and DFS(w)):',
    '      matchL[u] ← v; matchR[v] ← u   ▹ flip the alternating path',
    '      return true',
    '  layer[u] ← ∞; return false   ▹ dead end for this phase',
  ],

  run(g) {
    requireNodes(g);
    requireUndirected(g);
    const bp = bipartition(g);
    if (bp.oddCycle) {
      const [a, b] = bp.oddCycle;
      throw new InputError(M(`The graph is not bipartite: edge ${g.label(a)}–${g.label(b)} closes an odd cycle. Load the “Bipartite” preset or remove that edge.`, `二部グラフではありません：辺 ${g.label(a)}–${g.label(b)} が奇閉路を作ります。「二部グラフ」プリセットを読み込むか、その辺を削除してください。`));
    }
    const rec = new Recorder(g);
    const nb = undirectedNeighbors(g);
    const L = (id) => g.label(id);
    const left = bp.left;
    const right = bp.right;
    const matchL = {};
    const matchR = {};
    let layer = {};
    let distNil = Infinity;
    let phase = 0;
    let size = 0;
    let trail = [];
    const dead = new Set();
    rec.setDS(() => [
      dsNodes('list', M('Current alternating path', '現在の交互路'), trail),
      dsKV(M('Matching', 'マッチング'), [
        { label: M('|M|', '|M|'), value: size },
        { label: M('phase', 'フェーズ'), value: phase },
        { label: M('shortest augmenting path', '最短増加路の長さ'), value: distNil === Infinity ? '–' : `${2 * distNil - 1}` },
      ]),
      dsTable(M('matchL (left → right)', 'matchL（左 → 右）'), [C.node, M('partner', '相手'), M('layer', '層')], left.map((u) => ({
        cells: [L(u), matchL[u] === undefined ? '–' : L(matchL[u]), layer[u] === undefined || layer[u] === Infinity ? '∞' : String(layer[u])],
        hl: trail.includes(u),
      }))),
    ]);
    const metrics = () => rec.metric('matchingSize', size).metric('phases', phase);
    for (const u of left) rec.color(u, 1);
    for (const v of right) rec.color(v, 0);
    const paintMatching = () => {
      for (const e of g.edges.values()) {
        const [u, v] = bp.side[e.u] === 0 ? [e.u, e.v] : [e.v, e.u];
        rec.edge(e.u, e.v, matchL[u] === v ? 'matched' : null);
      }
      for (const id of g.nodeIds()) {
        const m = bp.side[id] === 0 ? matchL[id] : matchR[id];
        rec.node(id, m === undefined ? null : 'matched');
      }
    };
    metrics();
    rec.snap(1, M(`2-colour the graph: left side L = {${left.map(L).join(', ')}} (blue), right side R = {${right.map(L).join(', ')}} (orange). The matching starts empty.`, `グラフを 2 色に塗り分けます：左側 L = {${left.map(L).join(', ')}}（青）、右側 R = {${right.map(L).join(', ')}}（橙）。マッチングは空から始めます。`));

    const dfs = (u) => {
      for (const v of nb.get(u)) {
        const w = matchR[v];
        const ok = w === undefined ? layer[u] + 1 === distNil : layer[w] === layer[u] + 1;
        if (!ok) continue;
        trail.push(v);
        rec.edge(u, v, 'alt').node(v, 'current');
        if (w === undefined) {
          rec.snap(10, M(`${L(v)} is free and in the last layer: augmenting path ${trail.map(L).join(' – ')} found!`, `${L(v)} は自由で最後の層にあります：増加路 ${trail.map(L).join(' – ')} を発見！`));
        } else {
          trail.push(w);
          rec.edge(v, w, 'alt').node(w, 'current');
          rec.snap(9, M(`${L(v)} is matched to ${L(w)} (layer ${layer[w]} = layer[${L(u)}] + 1): follow the matched edge and continue from ${L(w)}.`, `${L(v)} は ${L(w)} とマッチ済み（層 ${layer[w]} = layer[${L(u)}] + 1）：マッチ辺をたどり ${L(w)} から続けます。`));
        }
        if (w === undefined || dfs(w)) {
          matchL[u] = v;
          matchR[v] = u;
          return true;
        }
        trail.pop();
        trail.pop();
        rec.edge(u, v, null).node(v, 'matched').edge(v, w, 'matched');
      }
      layer[u] = Infinity;
      dead.add(u);
      rec.node(u, 'deadend');
      rec.snap(13, M(`${L(u)} has no usable edge: dead end, remove it from this phase (layer ← ∞).`, `${L(u)} には使える辺がありません：行き止まりなので、このフェーズから除外します（layer ← ∞）。`));
      return false;
    };

    for (;;) {
      phase++;
      layer = {};
      distNil = Infinity;
      const q = [];
      for (const u of left) {
        if (matchL[u] === undefined) {
          layer[u] = 0;
          q.push(u);
        } else layer[u] = Infinity;
      }
      const levelEdges = [];
      for (let i = 0; i < q.length; i++) {
        const u = q[i];
        if (layer[u] >= distNil) continue;
        for (const v of nb.get(u)) {
          const w = matchR[v];
          if (w === undefined) {
            if (distNil === Infinity) distNil = layer[u] + 1;
            if (layer[u] + 1 === distNil) levelEdges.push([u, v]);
          } else if (layer[w] === Infinity) {
            layer[w] = layer[u] + 1;
            q.push(w);
            levelEdges.push([u, v]);
          } else if (layer[w] === layer[u] + 1) {
            levelEdges.push([u, v]);
          }
        }
      }
      paintMatching();
      for (const [u, v] of levelEdges) if (matchL[u] !== v) rec.edge(u, v, 'level');
      for (const u of left) rec.label(u, layer[u] === Infinity ? null : `ℓ${layer[u]}`);
      metrics();
      rec.snap(3, M(`Phase ${phase}: BFS from the free left nodes ${left.filter((u) => matchL[u] === undefined).map(L).join(', ') || '–'} along alternating paths (badges = layer).`, `フェーズ ${phase}：自由な左側頂点 ${left.filter((u) => matchL[u] === undefined).map(L).join('、') || '–'} から交互路に沿って BFS（バッジ = 層）。`));
      if (distNil === Infinity) {
        phase--;
        for (const u of left) rec.label(u, null);
        paintMatching();
        metrics();
        rec.snap(4, M('No free right node can be reached: there is no augmenting path, so the matching is maximum (Berge’s theorem).', '自由な右側頂点に到達できません：増加路がないので、このマッチングは最大です（ベルジュの定理）。'));
        break;
      }
      rec.snap(4, M(`A free right node is reachable: shortest augmenting paths have ${2 * distNil - 1} edge(s).`, `自由な右側頂点に到達可能：最短増加路の辺数は ${2 * distNil - 1} です。`));
      for (const u of left) {
        if (matchL[u] !== undefined || layer[u] !== 0) continue;
        trail = [u];
        rec.node(u, 'current');
        rec.snap(7, M(`DFS from the free left node ${L(u)}.`, `自由な左側頂点 ${L(u)} から DFS。`));
        if (dfs(u)) {
          size++;
          const path = trail.slice();
          paintMatching();
          for (let i = 0; i + 1 < path.length; i++) rec.edge(path[i], path[i + 1], 'path');
          metrics();
          rec.snap(11, M(`Flip the path ${path.map(L).join(' – ')}: unmatched edges become matched and vice versa. |M| = ${size}.`, `経路 ${path.map(L).join(' – ')} を反転：非マッチ辺はマッチ辺に、マッチ辺は非マッチ辺になります。|M| = ${size}。`));
          for (let i = 0; i + 1 < path.length; i++) rec.edge(path[i], path[i + 1], i % 2 === 0 ? 'matched' : null);
        } else {
          paintMatching();
        }
        trail = [];
        for (const x of dead) rec.node(x, 'deadend');
        for (const [a, b] of levelEdges) if (matchL[a] !== b && rec.edgeStates[g.key(a, b)] === undefined) rec.edge(a, b, 'level');
      }
      dead.clear();
      paintMatching();
      metrics();
      rec.snap(5, M(`Phase ${phase} done: |M| = ${size}.`, `フェーズ ${phase} 終了：|M| = ${size}。`));
    }
    const matching = left.filter((u) => matchL[u] !== undefined).map((u) => [u, matchL[u]]);
    for (const u of left) rec.label(u, null);
    paintMatching();
    metrics();
    rec.snap(6, M(`Maximum matching of size ${size}: ${matching.map(([u, v]) => `${L(u)}–${L(v)}`).join(', ') || '∅'}. (König: this also equals the size of a minimum vertex cover.)`, `サイズ ${size} の最大マッチング：${matching.map(([u, v]) => `${L(u)}–${L(v)}`).join(', ') || '∅'}。（ケーニヒの定理より最小頂点被覆のサイズとも等しい。）`));
    return rec.finish({ matching, size, left, right });
  },
};
