import { M } from '../util.js';
import { Recorder, dsNodes, dsTable, dsKV } from '../frames.js';
import { T, C, requireNodes, requireUndirected, undirectedNeighbors } from './common.js';

export default {
  id: 'bridges',
  category: 'connectivity',
  name: M('Bridges & articulation points', '橋と関節点'),
  description: M(
    'One DFS computes disc[u] (discovery time) and low[u] (earliest discovery time reachable from u’s subtree using one back edge). A tree edge (u, v) is a bridge if low[v] > disc[u]; u is an articulation point if low[v] ≥ disc[u] for some child v (the root needs two or more children).',
    '1 回の DFS で disc[u]（発見時刻）と low[u]（u の部分木から後退辺 1 本で到達できる最小の発見時刻）を求めます。木辺 (u, v) は low[v] > disc[u] なら橋、ある子 v で low[v] ≥ disc[u] なら u は関節点です（根は子が 2 つ以上必要）。',
  ),
  complexity: { time: 'O(V + E)', space: 'O(V)' },
  reference: {
    text: 'R. E. Tarjan, “A note on finding the bridges of a graph”, Inf. Proc. Letters 2 (1974); J. Hopcroft & R. E. Tarjan, CACM 16(6) (1973)',
    url: 'https://doi.org/10.1145/362248.362272',
  },
  nimnet: {
    call: 'bridges(g) / articulationPoints(g)',
    code: () => ['echo "bridges: ", g.bridges()', 'echo "articulation points: ", g.articulationPoints()'],
  },
  requires: { directed: 'undirected', source: false, weights: 'ignored' },
  defaultPreset: 'bridges',
  legend: { nodes: ['current', 'frontier', 'done', 'articulation'], edges: ['considering', 'tree', 'back', 'bridge'] },
  pseudocode: [
    'BridgesAndCutVertices(G):',
    '  time ← 0; disc[v] ← undefined for all v',
    '  for each v ∈ V with disc[v] undefined: DFS(v, nil)',
    'DFS(u, p):',
    '  disc[u] ← low[u] ← time; time ← time + 1; children ← 0',
    '  for each neighbour v of u:',
    '    if v = p: continue   ▹ do not reuse the tree edge',
    '    if disc[v] is defined: low[u] ← min(low[u], disc[v])   ▹ back edge',
    '    else:',
    '      DFS(v, u); children ← children + 1',
    '      low[u] ← min(low[u], low[v])',
    '      if low[v] > disc[u]: (u, v) is a bridge',
    '      if p ≠ nil and low[v] ≥ disc[u]: u is an articulation point',
    '  if p = nil and children ≥ 2: u is an articulation point',
  ],

  run(g) {
    requireNodes(g);
    requireUndirected(g);
    const rec = new Recorder(g);
    const nb = undirectedNeighbors(g);
    const ids = g.nodeIds();
    const L = (id) => g.label(id);
    const disc = {};
    const low = {};
    const parent = {};
    const children = {};
    const bridges = [];
    const cut = new Set();
    const call = [];
    let time = 0;
    let hl = null;
    rec.setDS(() => [
      dsNodes('stack', T.callStack, call.map((f) => f.u)),
      dsTable(M('disc / low', 'disc / low'), [C.node, M('disc', 'disc'), M('low', 'low'), C.parent], ids.filter((id) => disc[id] !== undefined).map((id) => ({
        cells: [L(id), String(disc[id]), String(low[id]), parent[id] === undefined ? '–' : L(parent[id])],
        hl: id === hl,
      }))),
      dsKV(M('Results so far', 'これまでの結果'), [
        { label: M('bridges', '橋'), value: bridges.map(([a, b]) => `${L(a)}–${L(b)}`).join(', ') || '–' },
        { label: M('articulation points', '関節点'), value: [...cut].sort((a, b) => a - b).map(L).join(', ') || '–' },
      ]),
    ]);
    const metrics = () => rec.metric('bridges', bridges.length).metric('articulationPoints', cut.size);
    const badge = (u) => rec.label(u, `${disc[u]}/${low[u]}`);
    const open = (u, p) => {
      disc[u] = low[u] = time++;
      children[u] = 0;
      if (p !== undefined) parent[u] = p;
      call.push({ u, i: 0 });
      hl = u;
      badge(u);
      rec.node(u, 'current');
      rec.snap(4, M(`DFS(${L(u)}): disc[${L(u)}] = low[${L(u)}] = ${disc[u]}.`, `DFS(${L(u)})：disc[${L(u)}] = low[${L(u)}] = ${disc[u]}。`));
    };
    metrics();
    rec.snap(1, M('time ← 0. Badges will show “disc/low”.', 'time ← 0。バッジは「disc/low」を表示します。'));
    for (const root of ids) {
      if (disc[root] !== undefined) continue;
      rec.snap(2, M(`Start a DFS tree at ${L(root)}.`, `${L(root)} から DFS 木を開始します。`));
      open(root, undefined);
      while (call.length) {
        const fr = call[call.length - 1];
        const u = fr.u;
        const list = nb.get(u);
        if (fr.i < list.length) {
          const v = list[fr.i++];
          const key = g.key(u, v);
          rec.node(u, 'current');
          if (v === parent[u]) {
            rec.snap(6, M(`${L(v)} is the DFS parent of ${L(u)} — do not go back along the tree edge.`, `${L(v)} は ${L(u)} の DFS 上の親 — 木辺を逆戻りしません。`));
            continue;
          }
          if (disc[v] !== undefined) {
            if (disc[v] < disc[u]) {
              const before = low[u];
              low[u] = Math.min(low[u], disc[v]);
              hl = u;
              badge(u);
              rec.edgeByKey(key, 'back');
              rec.snap(7, M(`Back edge ${L(u)}–${L(v)}: low[${L(u)}] = min(${before}, disc[${L(v)}] = ${disc[v]}) = ${low[u]}.`, `後退辺 ${L(u)}–${L(v)}：low[${L(u)}] = min(${before}, disc[${L(v)}] = ${disc[v]}) = ${low[u]}。`));
            }
            continue;
          }
          rec.edgeByKey(key, 'considering');
          rec.snap(9, M(`${L(v)} is undiscovered: tree edge ${L(u)}–${L(v)}, recurse.`, `${L(v)} は未発見：木辺 ${L(u)}–${L(v)}、再帰します。`));
          rec.edgeByKey(key, 'tree').node(u, 'frontier');
          children[u]++;
          open(v, u);
          continue;
        }
        call.pop();
        rec.node(u, cut.has(u) ? 'articulation' : 'done');
        const p = parent[u];
        if (p === undefined) {
          if (children[u] >= 2) {
            cut.add(u);
            rec.node(u, 'articulation');
            metrics();
            rec.snap(13, M(`Root ${L(u)} has ${children[u]} DFS children → removing it disconnects them: articulation point.`, `根 ${L(u)} は DFS 上の子を ${children[u]} 個持つ → 取り除くと子どうしが分断されるので関節点です。`));
          } else {
            rec.snap(13, M(`Root ${L(u)} has ${children[u]} DFS child(ren) → not an articulation point.`, `根 ${L(u)} の DFS 上の子は ${children[u]} 個 → 関節点ではありません。`));
          }
          continue;
        }
        const before = low[p];
        low[p] = Math.min(low[p], low[u]);
        hl = p;
        badge(p);
        rec.node(p, 'current');
        rec.snap(10, M(`Return from ${L(u)} to ${L(p)}: low[${L(p)}] = min(${before}, low[${L(u)}] = ${low[u]}) = ${low[p]}.`, `${L(u)} から ${L(p)} に戻る：low[${L(p)}] = min(${before}, low[${L(u)}] = ${low[u]}) = ${low[p]}。`));
        const key = g.key(p, u);
        if (low[u] > disc[p]) {
          bridges.push(p < u ? [p, u] : [u, p]);
          rec.edgeByKey(key, 'bridge');
          metrics();
          rec.snap(11, M(`low[${L(u)}] = ${low[u]} > disc[${L(p)}] = ${disc[p]}: nothing in ${L(u)}’s subtree reaches above ${L(p)} → ${L(p)}–${L(u)} is a bridge.`, `low[${L(u)}] = ${low[u]} > disc[${L(p)}] = ${disc[p]}：${L(u)} の部分木から ${L(p)} より上に戻れない → ${L(p)}–${L(u)} は橋です。`));
        }
        if (parent[p] !== undefined && low[u] >= disc[p] && !cut.has(p)) {
          cut.add(p);
          rec.node(p, 'articulation');
          metrics();
          rec.snap(12, M(`low[${L(u)}] = ${low[u]} ≥ disc[${L(p)}] = ${disc[p]}: ${L(u)}’s subtree depends on ${L(p)} → ${L(p)} is an articulation point.`, `low[${L(u)}] = ${low[u]} ≥ disc[${L(p)}] = ${disc[p]}：${L(u)} の部分木は ${L(p)} を経由しないと戻れない → ${L(p)} は関節点です。`));
        }
      }
    }
    hl = null;
    for (const id of ids) rec.node(id, cut.has(id) ? 'articulation' : 'done');
    bridges.sort((a, b) => a[0] - b[0] || a[1] - b[1]);
    const points = [...cut].sort((a, b) => a - b);
    metrics();
    rec.snap(13, M(`Done: ${bridges.length} bridge(s) [${bridges.map(([a, b]) => `${L(a)}–${L(b)}`).join(', ')}] and ${points.length} articulation point(s) [${points.map(L).join(', ')}].`, `完了：橋 ${bridges.length} 本 [${bridges.map(([a, b]) => `${L(a)}–${L(b)}`).join(', ')}]、関節点 ${points.length} 個 [${points.map(L).join(', ')}]。`));
    return rec.finish({ bridges, articulationPoints: points });
  },
};
