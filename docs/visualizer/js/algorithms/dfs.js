import { M } from '../util.js';
import { Recorder, dsNodes, dsTable } from '../frames.js';
import { T, C, requireSource } from './common.js';

const WHITE = 0;
const GRAY = 1;
const BLACK = 2;

export default {
  id: 'dfs',
  category: 'traversal',
  name: M('Depth-first search (DFS)', '深さ優先探索 (DFS)'),
  description: M(
    'Goes as deep as possible before backtracking. Records discovery/finish times d/f and classifies every edge as tree, back, forward or cross (the last two only occur in directed graphs). Restarts from unvisited nodes to build a DFS forest.',
    '行けるところまで深く進んでから戻ります。発見時刻 d と終了時刻 f を記録し、各辺を木辺・後退辺・前進辺・横断辺に分類します（前進辺・横断辺は有向グラフのみ）。未訪問の頂点から再開して DFS 森を作ります。',
  ),
  complexity: { time: 'O(V + E)', space: 'O(V)' },
  reference: {
    text: 'R. E. Tarjan, “Depth-first search and linear graph algorithms”, SIAM J. Computing 1(2) (1972); CLRS §20.3',
    url: 'https://doi.org/10.1137/0201010',
  },
  nimnet: {
    call: 'dfsEdges(g, s) / dfsTree(g, s)',
    code: (c) => [
      `for (u, v) in g.dfsEdges(${c.s}):`,
      '  echo u, " -> ", v',
      `echo "preorder: ", g.dfsPreorderNodes(${c.s})`,
      `echo "postorder: ", g.dfsPostorderNodes(${c.s})`,
    ],
  },
  requires: { directed: 'any', source: true },
  defaultPreset: 'scc',
  legend: { nodes: ['current', 'frontier', 'done'], edges: ['considering', 'tree', 'back', 'forward', 'cross'] },
  pseudocode: [
    'DFS(G):',
    '  for each u ∈ V: color[u] ← WHITE; time ← 0',
    '  for each u ∈ V (source first):',
    '    if color[u] = WHITE: VISIT(u)',
    'VISIT(u):',
    '  time ← time + 1; d[u] ← time; color[u] ← GRAY',
    '  for each v ∈ Adj[u]:',
    '    if color[v] = WHITE:   ▹ tree edge',
    '      parent[v] ← u; VISIT(v)',
    '    else if color[v] = GRAY:   ▹ back edge',
    '    else if d[u] < d[v]:   ▹ forward edge (directed only)',
    '    else:   ▹ cross edge (directed only)',
    '  color[u] ← BLACK; time ← time + 1; f[u] ← time',
  ],

  run(g, { source: s }) {
    requireSource(g, s);
    const rec = new Recorder(g);
    const adj = g.adjacency();
    const ids = g.nodeIds();
    const L = (id) => g.label(id);
    const color = {};
    const d = {};
    const f = {};
    const parent = {};
    const cls = {};
    const stack = [];
    let time = 0;
    let hl = null;
    for (const id of ids) color[id] = WHITE;
    const colorName = (c) => ['WHITE', 'GRAY', 'BLACK'][c];
    const counts = { tree: 0, back: 0, forward: 0, cross: 0 };
    rec.setDS(() => [
      dsNodes('stack', T.callStack, stack.map((fr) => fr.u)),
      dsTable(M('Discovery / finish times', '発見時刻 / 終了時刻'), [C.node, M('d', 'd'), M('f', 'f'), M('color', '色')], ids.map((id) => ({
        cells: [L(id), d[id] ?? '–', f[id] ?? '–', colorName(color[id])],
        hl: id === hl,
        dim: color[id] === WHITE,
      }))),
    ]);
    const updateLabel = (u) => rec.label(u, `${d[u] ?? ''}/${f[u] ?? ''}`);
    const setMetrics = () => {
      rec.metric('treeEdges', counts.tree).metric('backEdges', counts.back);
      if (g.directed) rec.metric('forwardEdges', counts.forward).metric('crossEdges', counts.cross);
    };
    setMetrics();
    rec.snap(1, M('Initialise: all nodes WHITE (undiscovered), time = 0.', '初期化：全頂点を WHITE（未発見）、time = 0 にします。'));

    const visit = (u, line) => {
      time++;
      d[u] = time;
      color[u] = GRAY;
      stack.push({ u, i: 0 });
      if (stack.length > 1) rec.node(stack[stack.length - 2].u, 'frontier');
      rec.node(u, 'current');
      updateLabel(u);
      hl = u;
      rec.snap(line, M(`VISIT(${L(u)}): d[${L(u)}] = ${time}, colour it GRAY (on the call stack).`, `VISIT(${L(u)})：d[${L(u)}] = ${time}、GRAY（スタック上）にします。`));
    };

    const roots = [s, ...ids.filter((id) => id !== s)];
    for (const root of roots) {
      if (color[root] !== WHITE) continue;
      hl = root;
      rec.snap(3, M(`${L(root)} is WHITE: start a new DFS tree from it.`, `${L(root)} は WHITE なので、ここから新しい DFS 木を始めます。`));
      visit(root, 5);
      while (stack.length) {
        const top = stack[stack.length - 1];
        const u = top.u;
        const list = adj.get(u);
        if (top.i < list.length) {
          const { v, key } = list[top.i++];
          hl = u;
          if (!g.directed && cls[key]) {
            // Undirected edges are seen from both ends; the second look is a no-op.
            const prev = rec.edgeStates[key];
            rec.edgeByKey(key, 'considering');
            rec.snap(6, M(`Edge ${L(u)}–${L(v)} was already classified as a ${cls[key]} edge from the other end — skip.`, `辺 ${L(u)}–${L(v)} は反対側から既に${cls[key] === 'tree' ? '木辺' : '後退辺'}として分類済みなのでスキップします。`));
            rec.edgeByKey(key, prev);
            continue;
          }
          rec.edgeByKey(key, 'considering');
          rec.snap(6, M(`Examine edge ${L(u)}→${L(v)}; ${L(v)} is ${colorName(color[v])}.`, `辺 ${L(u)}→${L(v)} を調べます。${L(v)} は ${colorName(color[v])} です。`));
          if (color[v] === WHITE) {
            cls[key] = 'tree';
            counts.tree++;
            parent[v] = u;
            rec.edgeByKey(key, 'tree');
            setMetrics();
            rec.snap(8, M(`${L(v)} is undiscovered → tree edge. Recurse into ${L(v)}.`, `${L(v)} は未発見 → 木辺。${L(v)} へ再帰します。`));
            visit(v, 5);
          } else if (color[v] === GRAY) {
            cls[key] = 'back';
            counts.back++;
            rec.edgeByKey(key, 'back');
            setMetrics();
            rec.snap(9, M(`${L(v)} is GRAY (an ancestor on the stack) → back edge. It closes a cycle.`, `${L(v)} は GRAY（スタック上の祖先）→ 後退辺。閉路を作ります。`));
          } else if (d[u] < d[v]) {
            cls[key] = 'forward';
            counts.forward++;
            rec.edgeByKey(key, 'forward');
            setMetrics();
            rec.snap(10, M(`${L(v)} is BLACK and d[${L(u)}] = ${d[u]} < d[${L(v)}] = ${d[v]} → forward edge (to a descendant).`, `${L(v)} は BLACK で d[${L(u)}] = ${d[u]} < d[${L(v)}] = ${d[v]} → 前進辺（子孫への辺）。`));
          } else {
            cls[key] = 'cross';
            counts.cross++;
            rec.edgeByKey(key, 'cross');
            setMetrics();
            rec.snap(11, M(`${L(v)} is BLACK and was discovered earlier → cross edge (another subtree or tree).`, `${L(v)} は BLACK で先に発見済み → 横断辺（別の部分木・別の木へ）。`));
          }
        } else {
          stack.pop();
          color[u] = BLACK;
          time++;
          f[u] = time;
          updateLabel(u);
          rec.node(u, 'done');
          if (stack.length) rec.node(stack[stack.length - 1].u, 'current');
          hl = u;
          rec.snap(12, M(`All edges of ${L(u)} explored: colour it BLACK, f[${L(u)}] = ${time}.${stack.length ? ` Backtrack to ${L(stack[stack.length - 1].u)}.` : ''}`, `${L(u)} の辺をすべて調べたので BLACK にし、f[${L(u)}] = ${time}。${stack.length ? `${L(stack[stack.length - 1].u)} に戻ります。` : ''}`));
        }
      }
    }
    hl = null;
    const kinds = g.directed
      ? M(`${counts.tree} tree, ${counts.back} back, ${counts.forward} forward, ${counts.cross} cross`, `木辺 ${counts.tree}、後退辺 ${counts.back}、前進辺 ${counts.forward}、横断辺 ${counts.cross}`)
      : M(`${counts.tree} tree and ${counts.back} back edges`, `木辺 ${counts.tree}、後退辺 ${counts.back}`);
    rec.snap(0, M(`DFS finished: ${kinds.en}. ${counts.back ? 'Back edges mean the graph has a cycle.' : 'No back edges: the graph is acyclic.'}`, `DFS 完了：${kinds.ja}。${counts.back ? '後退辺があるのでグラフには閉路があります。' : '後退辺がないのでグラフは非巡回です。'}`));
    return rec.finish({ d, f, parent, classification: cls });
  },
};
