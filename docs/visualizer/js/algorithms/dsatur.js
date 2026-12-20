import { M } from '../util.js';
import { Recorder, dsTable, dsSets } from '../frames.js';
import { C, requireNodes, requireUndirected, undirectedNeighbors } from './common.js';
import { colorClasses } from './greedy_coloring.js';

export default {
  id: 'dsatur',
  category: 'coloring',
  name: M('DSatur colouring', 'DSatur 彩色'),
  description: M(
    'A dynamic greedy order: always colour the uncoloured node whose neighbours already use the most distinct colours (highest saturation), breaking ties by the number of uncoloured neighbours. Exact on bipartite graphs, cycles and wheels, and usually better than a fixed order.',
    '動的な貪欲順序：隣接頂点がすでに使っている色の種類が最も多い（飽和度が最大の）未彩色頂点を常に先に塗ります。同点なら未彩色の隣接頂点が多い方を選びます。二部グラフ・閉路・車輪グラフでは最適で、固定順序より良い結果になることが多い手法です。',
  ),
  complexity: { time: 'O((V + E) log V)', space: 'O(V + E)' },
  reference: {
    text: 'D. Brélaz, “New methods to color the vertices of a graph”, CACM 22(4) (1979)',
    url: 'https://doi.org/10.1145/359094.359101',
  },
  nimnet: {
    call: 'greedyColor(g, "DSATUR")',
    code: () => [
      'let colors = g.greedyColor("DSATUR")',
      'echo colors',
      'var used = 0',
      'for c in colors.values: used = max(used, c + 1)',
      'echo "colours used: ", used',
    ],
  },
  requires: { directed: 'undirected', source: false, weights: 'ignored' },
  defaultPreset: 'crown',
  legend: { nodes: ['current'], edges: ['considering'] },
  pseudocode: [
    'DSatur(G):',
    '  sat[v] ← 0; colour[v] ← nil for every v',
    '  while some node is uncoloured:',
    '    u ← uncoloured node with max sat (ties: most uncoloured neighbours, then smallest id)',
    '    colour[u] ← smallest colour not used by a neighbour of u',
    '    for each uncoloured neighbour v of u: sat[v] ← #distinct colours around v',
    '  return colour',
  ],

  run(g) {
    requireNodes(g);
    requireUndirected(g);
    const rec = new Recorder(g);
    const nb = undirectedNeighbors(g);
    const ids = g.nodeIds();
    const L = (id) => g.label(id);
    const color = {};
    const nbColors = new Map(ids.map((id) => [id, new Set()]));
    const udeg = new Map(ids.map((id) => [id, nb.get(id).length]));
    let used = 0;
    let pick = null;
    const priority = (a, b) => nbColors.get(b).size - nbColors.get(a).size || udeg.get(b) - udeg.get(a) || a - b;
    const uncolored = () => ids.filter((id) => color[id] === undefined).sort(priority);
    rec.setDS(() => [
      dsTable(M('Uncoloured nodes by priority', '優先順位順の未彩色頂点'), [C.node, M('sat', '飽和度'), M('uncoloured deg', '未彩色次数')], uncolored().slice(0, 14).map((id) => ({
        cells: [L(id), String(nbColors.get(id).size), String(udeg.get(id))],
        hl: id === pick,
      }))),
      dsSets(M('Colour classes', '色クラス'), colorClasses(color)),
    ]);
    const metrics = () => rec.metric('colorsUsed', used).metric('colored', Object.keys(color).length);
    for (const id of ids) rec.label(id, 'sat 0');
    metrics();
    rec.snap(1, M('Every node starts uncoloured with saturation 0 (badges show “sat”).', '全頂点は未彩色・飽和度 0 から始めます（バッジは「sat」）。'));
    for (let k = 0; k < ids.length; k++) {
      const u = uncolored()[0];
      pick = u;
      rec.node(u, 'current');
      rec.snap(3, M(`Pick ${L(u)}: saturation ${nbColors.get(u).size}, ${udeg.get(u)} uncoloured neighbour(s) — the highest priority.`, `${L(u)} を選択：飽和度 ${nbColors.get(u).size}、未彩色の隣接頂点 ${udeg.get(u)} 個 — 最優先です。`));
      let c = 0;
      while (nbColors.get(u).has(c)) c++;
      color[u] = c;
      used = Math.max(used, c + 1);
      rec.color(u, c).label(u, `c${c}`);
      metrics();
      rec.snap(4, M(`Colour ${L(u)} with c${c}, the smallest colour not used around it. Colours used: ${used}.`, `${L(u)} を c${c}（周囲で使われていない最小の色）で塗ります。使用色数：${used}。`));
      const touched = [];
      for (const v of nb.get(u)) {
        if (color[v] !== undefined) continue;
        udeg.set(v, udeg.get(v) - 1);
        nbColors.get(v).add(c);
        rec.edge(u, v, 'considering').label(v, `sat ${nbColors.get(v).size}`);
        touched.push(v);
      }
      pick = null;
      if (touched.length) {
        rec.snap(5, M(`Update the saturation of ${touched.map(L).join(', ')}.`, `${touched.map(L).join('、')} の飽和度を更新します。`));
        for (const v of touched) rec.edge(u, v, null);
      }
      rec.node(u, null);
    }
    metrics();
    rec.snap(6, M(`Done: a proper colouring with ${used} colour(s).`, `完了：${used} 色による正しい彩色。`));
    return rec.finish({ color, colors: used });
  },
};
