import { M } from '../util.js';
import { Recorder, dsNodes, dsSets, dsKV } from '../frames.js';
import { requireNodes, requireUndirected, undirectedNeighbors } from './common.js';

/** Order the nodes for greedy colouring (exported for the tests). */
export function greedyOrder(g, strategy) {
  const nb = undirectedNeighbors(g);
  const ids = g.nodeIds();
  if (strategy === 'sequential') return ids;
  if (strategy === 'largest_first') return ids.slice().sort((a, b) => nb.get(b).length - nb.get(a).length || a - b);
  // smallest_last: repeatedly remove a minimum-degree node; colour in reverse removal order.
  const deg = new Map(ids.map((id) => [id, nb.get(id).length]));
  const removed = new Set();
  const order = [];
  while (order.length < ids.length) {
    let best = null;
    for (const id of ids) if (!removed.has(id) && (best === null || deg.get(id) < deg.get(best))) best = id;
    removed.add(best);
    order.push(best);
    for (const v of nb.get(best)) if (!removed.has(v)) deg.set(v, deg.get(v) - 1);
  }
  return order.reverse();
}

/** Colour classes as sets for the DS view. */
export function colorClasses(color) {
  const classes = new Map();
  for (const [id, c] of Object.entries(color)) {
    if (!classes.has(c)) classes.set(c, []);
    classes.get(c).push(Number(id));
  }
  return [...classes.entries()].sort((a, b) => a[0] - b[0]).map(([c, nodes]) => ({ color: c, nodes: nodes.sort((a, b) => a - b), label: `c${c}` }));
}

const STRATEGIES = {
  largest_first: M('largest degree first', '次数の大きい順'),
  smallest_last: M('smallest last (degeneracy)', '最小次数を最後に（退化順序）'),
  sequential: M('sequential (node id)', '頂点番号順'),
};

export default {
  id: 'greedyColor',
  category: 'coloring',
  name: M('Greedy colouring', '貪欲彩色'),
  description: M(
    'Visits the nodes in a fixed order and gives each one the smallest colour not used by an already-coloured neighbour. Uses at most Δ + 1 colours; the order matters a lot (smallest-last uses at most degeneracy + 1). Compare with DSatur on the “Crown” preset.',
    '決めた順序で頂点を訪れ、彩色済みの隣接頂点が使っていない最小の色を割り当てます。色数は高々 Δ + 1 で、順序が結果を大きく左右します（smallest-last なら高々 退化次数 + 1）。「クラウン」プリセットで DSatur と比べてみてください。',
  ),
  complexity: { time: 'O(V + E)', space: 'O(V)' },
  reference: {
    text: 'D. J. A. Welsh & M. B. Powell, “An upper bound for the chromatic number of a graph…”, Computer J. 10 (1967); D. W. Matula & L. L. Beck, JACM 30(3) (1983)',
    url: 'https://doi.org/10.1093/comjnl/10.1.85',
  },
  options: [
    {
      key: 'order',
      type: 'select',
      label: M('Node order', '頂点の順序'),
      default: 'largest_first',
      choices: Object.entries(STRATEGIES).map(([value, label]) => ({ value, label })),
    },
  ],
  nimnet: {
    call: 'greedyColor(g, strategy)',
    code: (c) => [
      `let colors = g.greedyColor("${c.options.order || 'largest_first'}")`,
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
    'GreedyColoring(G, strategy):',
    '  order ← nodes sorted by the strategy',
    '  for each u in order:',
    '    used ← { colour[v] : v ∈ N(u) already coloured }',
    '    colour[u] ← smallest c ∈ {0, 1, 2, …} with c ∉ used',
    '  return colour',
  ],

  run(g, { options = {} } = {}) {
    requireNodes(g);
    requireUndirected(g);
    const strategy = STRATEGIES[options.order] ? options.order : 'largest_first';
    const rec = new Recorder(g);
    const nb = undirectedNeighbors(g);
    const L = (id) => g.label(id);
    const order = greedyOrder(g, strategy);
    const color = {};
    let cursor = -1;
    let used = 0;
    rec.setDS(() => [
      dsNodes('list', M('Colouring order', '彩色順序'), order, { cursor }),
      dsSets(M('Colour classes', '色クラス'), colorClasses(color)),
      dsKV(M('Variables', '変数'), [{ label: M('colours used', '使用色数'), value: used }]),
    ]);
    const metrics = () => rec.metric('colorsUsed', used).metric('colored', Object.keys(color).length);
    metrics();
    rec.snap(1, M(`Order (${STRATEGIES[strategy].en}): ${order.map(L).join(', ')}.`, `順序（${STRATEGIES[strategy].ja}）：${order.map(L).join('、')}。`));
    for (cursor = 0; cursor < order.length; cursor++) {
      const u = order[cursor];
      const nbColors = new Set();
      rec.node(u, 'current');
      for (const v of nb.get(u)) {
        if (color[v] !== undefined) {
          nbColors.add(color[v]);
          rec.edge(u, v, 'considering');
        }
      }
      const usedList = [...nbColors].sort((a, b) => a - b);
      rec.snap(3, M(`${L(u)}: coloured neighbours use {${usedList.map((c) => `c${c}`).join(', ')}}.`, `${L(u)}：彩色済みの隣接頂点が使う色は {${usedList.map((c) => `c${c}`).join(', ')}}。`));
      let c = 0;
      while (nbColors.has(c)) c++;
      color[u] = c;
      used = Math.max(used, c + 1);
      rec.color(u, c).label(u, `c${c}`);
      metrics();
      rec.snap(4, M(`Give ${L(u)} the smallest free colour c${c}. Colours used so far: ${used}.`, `${L(u)} に空いている最小の色 c${c} を割り当てます。使用色数：${used}。`));
      for (const v of nb.get(u)) if (color[v] !== undefined) rec.edge(u, v, null);
      rec.node(u, null);
    }
    cursor = -1;
    metrics();
    rec.snap(5, M(`Done: a proper colouring with ${used} colour(s) (strategy ${STRATEGIES[strategy].en}).`, `完了：${used} 色による正しい彩色（戦略：${STRATEGIES[strategy].ja}）。`));
    return rec.finish({ color, colors: used, order });
  },
};
