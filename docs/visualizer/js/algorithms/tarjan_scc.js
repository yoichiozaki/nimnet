import { M } from '../util.js';
import { Recorder, dsNodes, dsTable, dsSets } from '../frames.js';
import { T, C, requireNodes, requireDirected } from './common.js';

export default {
  id: 'tarjan',
  category: 'connectivity',
  name: M('Strongly connected components (Tarjan)', '強連結成分（タージャン法）'),
  description: M(
    'A single depth-first search assigns each node a discovery index and a low-link: the smallest index reachable through its DFS subtree plus one edge back into the stack. A node whose low-link equals its own index is the root of a strongly connected component, which is popped off the stack.',
    '1 回の深さ優先探索で各頂点に発見番号 index と low-link（DFS 部分木から 1 本の辺でスタック上に戻れる最小の index）を与えます。low-link が自分の index と等しい頂点は強連結成分の根であり、その成分をスタックから取り出します。',
  ),
  complexity: { time: 'O(V + E)', space: 'O(V)' },
  reference: {
    text: 'R. E. Tarjan, “Depth-first search and linear graph algorithms”, SIAM J. Computing 1(2) (1972)',
    url: 'https://doi.org/10.1137/0201010',
  },
  nimnet: {
    call: 'stronglyConnectedComponents(g)',
    code: () => ['for comp in g.stronglyConnectedComponents():', '  echo comp'],
  },
  requires: { directed: 'directed', source: false, weights: 'ignored' },
  defaultPreset: 'scc',
  legend: { nodes: ['current', 'frontier', 'done'], edges: ['considering', 'tree', 'back', 'cross'] },
  pseudocode: [
    'TarjanSCC(G):',
    '  index ← 0; S ← empty stack',
    '  for each v ∈ V: if v.index is undefined: STRONGCONNECT(v)',
    'STRONGCONNECT(v):',
    '  v.index ← index; v.low ← index; index ← index + 1',
    '  S.push(v); v.onStack ← true',
    '  for each edge (v, w):',
    '    if w.index is undefined:',
    '      STRONGCONNECT(w); v.low ← min(v.low, w.low)',
    '    else if w.onStack:',
    '      v.low ← min(v.low, w.index)',
    '  if v.low = v.index:   ▹ v is the root of an SCC',
    '    repeat: w ← S.pop(); w.onStack ← false; add w to the SCC',
    '    until w = v',
    '  return all SCCs',
  ],

  run(g) {
    requireNodes(g);
    requireDirected(g);
    const rec = new Recorder(g);
    const adj = g.adjacency();
    const ids = g.nodeIds();
    const L = (id) => g.label(id);
    const index = {};
    const low = {};
    const onStack = new Set();
    const S = [];
    const call = [];
    const sccs = [];
    let counter = 0;
    let hl = null;
    rec.setDS(() => [
      dsNodes('stack', M('Tarjan stack S', 'タージャンのスタック S'), S),
      dsNodes('stack', T.callStack, call.map((f) => f.v)),
      dsTable(M('index / low-link', 'index / low-link'), [C.node, M('index', 'index'), M('low', 'low'), M('on S', 'S 上')], ids.filter((id) => index[id] !== undefined).map((id) => ({
        cells: [L(id), String(index[id]), String(low[id]), onStack.has(id) ? '✓' : ''],
        hl: id === hl,
        dim: !onStack.has(id),
      }))),
      dsSets(T.components, sccs.map((c, i) => ({ color: i, nodes: c }))),
    ]);
    const metrics = () => rec.metric('sccs', sccs.length).metric('visited', counter);
    const badge = (v) => rec.label(v, `${index[v]}/${low[v]}`);
    metrics();
    rec.snap(1, M('index ← 0, S ← ∅. Badges will show “index/low”.', 'index ← 0、S ← ∅。バッジは「index/low」を表示します。'));

    const open = (v, line, why) => {
      index[v] = low[v] = counter++;
      S.push(v);
      onStack.add(v);
      call.push({ v, i: 0 });
      hl = v;
      badge(v);
      rec.node(v, 'current');
      metrics();
      rec.snap(line, why);
      rec.snap(5, M(`Push ${L(v)} onto S (index = low = ${index[v]}).`, `${L(v)} を S にプッシュ（index = low = ${index[v]}）。`));
    };

    for (const root of ids) {
      if (index[root] !== undefined) continue;
      rec.snap(2, M(`${L(root)} has no index yet → STRONGCONNECT(${L(root)}).`, `${L(root)} はまだ index がない → STRONGCONNECT(${L(root)})。`));
      open(root, 4, M(`STRONGCONNECT(${L(root)}): index[${L(root)}] = low[${L(root)}] = ${counter}.`, `STRONGCONNECT(${L(root)})：index[${L(root)}] = low[${L(root)}] = ${counter}。`));
      while (call.length) {
        const frame = call[call.length - 1];
        const v = frame.v;
        const list = adj.get(v);
        if (frame.i < list.length) {
          const { v: w, key } = list[frame.i++];
          rec.node(v, 'current');
          if (index[w] === undefined) {
            rec.edgeByKey(key, 'considering');
            rec.snap(7, M(`Edge ${L(v)}→${L(w)}: ${L(w)} is unvisited → recurse.`, `辺 ${L(v)}→${L(w)}：${L(w)} は未訪問 → 再帰します。`));
            rec.edgeByKey(key, 'tree').node(v, 'frontier');
            open(w, 4, M(`STRONGCONNECT(${L(w)}): index[${L(w)}] = low[${L(w)}] = ${counter}.`, `STRONGCONNECT(${L(w)})：index[${L(w)}] = low[${L(w)}] = ${counter}。`));
          } else if (onStack.has(w)) {
            const before = low[v];
            low[v] = Math.min(low[v], index[w]);
            hl = v;
            badge(v);
            rec.edgeByKey(key, 'back');
            metrics();
            rec.snap(10, M(`Edge ${L(v)}→${L(w)}: ${L(w)} is on S (same SCC candidate). low[${L(v)}] = min(${before}, ${index[w]}) = ${low[v]}.`, `辺 ${L(v)}→${L(w)}：${L(w)} は S 上（同じ SCC の候補）。low[${L(v)}] = min(${before}, ${index[w]}) = ${low[v]}。`));
          } else {
            rec.edgeByKey(key, 'cross');
            rec.snap(9, M(`Edge ${L(v)}→${L(w)}: ${L(w)} already belongs to a finished SCC — ignore.`, `辺 ${L(v)}→${L(w)}：${L(w)} は完成済みの SCC に属するので無視します。`));
          }
          continue;
        }
        // All edges of v explored.
        call.pop();
        hl = v;
        if (low[v] === index[v]) {
          const comp = [];
          let w;
          do {
            w = S.pop();
            onStack.delete(w);
            comp.push(w);
          } while (w !== v);
          comp.sort((a, b) => a - b);
          sccs.push(comp);
          const ci = sccs.length - 1;
          for (const x of comp) rec.color(x, ci).node(x, 'done');
          metrics();
          rec.snap(11, M(`low[${L(v)}] = index[${L(v)}] = ${index[v]}: ${L(v)} is the root of an SCC.`, `low[${L(v)}] = index[${L(v)}] = ${index[v]}：${L(v)} は SCC の根です。`));
          rec.snap(13, M(`Pop S down to ${L(v)}: SCC #${sccs.length} = {${comp.map(L).join(', ')}}.`, `S を ${L(v)} まで取り出す：SCC #${sccs.length} = {${comp.map(L).join(', ')}}。`));
        } else {
          rec.node(v, 'frontier');
          rec.snap(11, M(`low[${L(v)}] = ${low[v]} < index[${L(v)}] = ${index[v]}: ${L(v)} stays on S (its SCC root is higher up).`, `low[${L(v)}] = ${low[v]} < index[${L(v)}] = ${index[v]}：${L(v)} は S に残ります（SCC の根はもっと上）。`));
        }
        if (call.length) {
          const p = call[call.length - 1].v;
          const before = low[p];
          low[p] = Math.min(low[p], low[v]);
          hl = p;
          badge(p);
          rec.node(p, 'current');
          metrics();
          rec.snap(8, M(`Return to ${L(p)}: low[${L(p)}] = min(${before}, low[${L(v)}] = ${low[v]}) = ${low[p]}.`, `${L(p)} に戻る：low[${L(p)}] = min(${before}, low[${L(v)}] = ${low[v]}) = ${low[p]}。`));
        }
      }
    }
    hl = null;
    metrics();
    rec.snap(14, M(`Found ${sccs.length} strongly connected component(s): ${sccs.map((c) => `{${c.map(L).join(', ')}}`).join(' ')}. They are discovered in reverse topological order of the condensation.`, `${sccs.length} 個の強連結成分：${sccs.map((c) => `{${c.map(L).join(', ')}}`).join(' ')}。成分は縮約グラフのトポロジカル順の逆順に見つかります。`));
    return rec.finish({ sccs });
  },
};
