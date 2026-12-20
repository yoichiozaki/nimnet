import { M, fmt, clamp } from '../util.js';
import { Recorder, dsTable, dsChart, dsKV } from '../frames.js';
import { C, requireNodes } from './common.js';

/** Reference-style PageRank (unweighted, uniform teleport and dangling redistribution) — matches NimNet. */
export function pageRankIterations(g, { alpha = 0.85, tol = 1e-6, maxIter = 100 } = {}) {
  const ids = g.nodeIds();
  const n = ids.length;
  const out = new Map(ids.map((id) => [id, []]));
  const inn = new Map(ids.map((id) => [id, []]));
  for (const a of g.arcs()) {
    out.get(a.u).push(a.v);
    inn.get(a.v).push(a.u);
  }
  let pr = Object.fromEntries(ids.map((id) => [id, 1 / n]));
  const history = [{ pr, delta: null }];
  for (let it = 0; it < maxIter; it++) {
    let dangling = 0;
    for (const id of ids) if (out.get(id).length === 0) dangling += pr[id];
    const base = (1 - alpha + alpha * dangling) / n;
    const next = {};
    let delta = 0;
    for (const v of ids) {
      let r = base;
      for (const u of inn.get(v)) r += (alpha * pr[u]) / out.get(u).length;
      next[v] = r;
      delta += Math.abs(r - pr[v]);
    }
    pr = next;
    history.push({ pr, delta, dangling, base });
    if (delta < tol) break;
  }
  return { history, out, inn };
}

export default {
  id: 'pagerank',
  category: 'centrality',
  name: M('PageRank', 'PageRank'),
  description: M(
    'The stationary distribution of a random surfer who follows a random out-link with probability α and teleports to a uniformly random node otherwise (dead ends always teleport). Power iteration repeatedly redistributes the scores until the total change drops below the tolerance. Node size ∝ √PageRank.',
    'ランダムサーファー（確率 α でランダムな出リンクをたどり、それ以外は一様ランダムな頂点へテレポート。行き止まりでは必ずテレポート）の定常分布です。べき乗法でスコアの再分配を繰り返し、変化量の合計が許容誤差を下回るまで続けます。頂点の大きさ ∝ √PageRank。',
  ),
  complexity: { time: 'O(k (V + E)) for k iterations', space: 'O(V)' },
  reference: {
    text: 'L. Page, S. Brin, R. Motwani & T. Winograd, “The PageRank citation ranking: bringing order to the web”, Stanford InfoLab (1999)',
    url: 'http://ilpubs.stanford.edu:8090/422/',
  },
  options: [
    { key: 'alpha', type: 'number', label: M('Damping α', '減衰率 α'), default: 0.85, min: 0, max: 1, step: 0.05 },
  ],
  nimnet: {
    call: 'pageRank(g, alpha = 0.85)',
    code: (c) => {
      const a = Number(c.options.alpha ?? 0.85);
      return [
        `let pr = g.pageRank(alpha = ${Number.isInteger(a) ? a.toFixed(1) : String(a)})`,
        'for v, score in pr:',
        '  echo v, ": ", score',
      ];
    },
  },
  requires: { directed: 'any', source: false, weights: 'ignored' },
  defaultPreset: 'web',
  legend: { nodes: ['current'], edges: ['considering'] },
  pseudocode: [
    'PageRank(G, α, tol):',
    '  PR[v] ← 1/N for every v',
    '  repeat:',
    '    D ← Σ PR[u] over dangling nodes u (no out-edges)',
    '    for each v: PR′[v] ← (1 − α + α·D)/N + α · Σ_{u→v} PR[u] / outdeg(u)',
    '    δ ← Σ_v |PR′[v] − PR[v]|;  PR ← PR′',
    '  until δ < tol (10⁻⁶) or 100 iterations',
    '  return PR',
  ],

  run(g, { options = {} } = {}) {
    requireNodes(g);
    let alpha = Number(options.alpha ?? 0.85);
    if (!Number.isFinite(alpha)) alpha = 0.85;
    alpha = clamp(alpha, 0, 1);
    const rec = new Recorder(g);
    const ids = g.nodeIds();
    const n = ids.length;
    const L = (id) => g.label(id);
    const { history, out, inn } = pageRankIterations(g, { alpha });
    let iter = 0;
    let cur = history[0].pr;
    let hl = null;
    const deltas = [];
    rec.setDS(() => [
      dsTable(M('Ranking', 'ランキング'), [M('#', '#'), C.node, M('PageRank', 'PageRank')], ids.slice().sort((a, b) => cur[b] - cur[a] || a - b).slice(0, 12).map((id, i) => ({ cells: [String(i + 1), L(id), cur[id].toFixed(4)], hl: id === hl }))),
      dsChart(M('Convergence: δ per iteration (log scale)', '収束：反復ごとの δ（対数軸）'), deltas, { log: true, yLabel: 'δ' }),
      dsKV(M('Variables', '変数'), [
        { label: M('iteration', '反復'), value: iter },
        { label: M('α', 'α'), value: alpha },
        { label: M('Σ PR', 'Σ PR'), value: Object.values(cur).reduce((a, b) => a + b, 0).toFixed(6) },
      ]),
    ]);
    const paint = (pr) => {
      for (const id of ids) rec.scale(id, clamp(Math.sqrt(pr[id] * n), 0.6, 2.6)).label(id, pr[id].toFixed(3));
    };
    const metrics = () => rec.metric('iteration', iter).metric('delta', deltas.length ? deltas[deltas.length - 1].toExponential(2) : '–');
    paint(cur);
    metrics();
    rec.snap(1, M(`Every node starts with PageRank 1/N = ${fmt(1 / n, 4)}.${g.directed ? '' : ' Undirected edges count as links in both directions.'}`, `全頂点の PageRank を 1/N = ${fmt(1 / n, 4)} で始めます。${g.directed ? '' : '無向辺は双方向のリンクとみなします。'}`));
    const dangling = ids.filter((id) => out.get(id).length === 0);
    for (let k = 1; k < history.length; k++) {
      const { pr, delta, dangling: D, base } = history[k];
      iter = k;
      if (k === 1) {
        rec.snap(3, M(`Dangling nodes (no out-links): ${dangling.map(L).join(', ') || 'none'}; their total rank D = ${fmt(D, 4)} is spread uniformly.`, `行き止まり頂点（出リンクなし）：${dangling.map(L).join('、') || 'なし'}。その合計 D = ${fmt(D, 4)} を一様に配ります。`));
        if (n <= 24) {
          for (const v of ids) {
            hl = v;
            rec.node(v, 'current');
            for (const u of inn.get(v)) rec.edge(u, v, 'considering');
            const parts = inn.get(v).map((u) => `${fmt(cur[u], 3)}/${out.get(u).length}`);
            rec.snap(4, M(`PR′[${L(v)}] = ${fmt(base, 4)} + ${alpha}·(${parts.join(' + ') || '0'}) = ${fmt(pr[v], 4)}.`, `PR′[${L(v)}] = ${fmt(base, 4)} + ${alpha}·(${parts.join(' + ') || '0'}) = ${fmt(pr[v], 4)}。`));
            for (const u of inn.get(v)) rec.edge(u, v, null);
            rec.node(v, null);
          }
          hl = null;
        }
      }
      cur = pr;
      deltas.push(delta);
      paint(cur);
      metrics();
      rec.snap(5, M(`Iteration ${k}: total change δ = ${delta.toExponential(2)}.${k === 1 ? ' Node sizes now reflect the new scores.' : ''}`, `反復 ${k}：変化量の合計 δ = ${delta.toExponential(2)}。${k === 1 ? '頂点の大きさが新しいスコアを表します。' : ''}`));
    }
    const top = ids.slice().sort((a, b) => cur[b] - cur[a] || a - b);
    const converged = deltas.length && deltas[deltas.length - 1] < 1e-6;
    hl = top[0];
    rec.snap(6, converged
      ? M(`Converged after ${iter} iterations (δ < 10⁻⁶).`, `${iter} 回の反復で収束しました（δ < 10⁻⁶）。`)
      : M(`Stopped after ${iter} iterations without reaching δ < 10⁻⁶.`, `${iter} 回の反復で停止しました（δ < 10⁻⁶ には未到達）。`));
    rec.node(top[0], 'current');
    rec.snap(7, M(`Highest PageRank: ${L(top[0])} (${cur[top[0]].toFixed(4)}). The scores sum to 1.`, `PageRank 最大は ${L(top[0])}（${cur[top[0]].toFixed(4)}）。スコアの合計は 1 です。`));
    return rec.finish({ pr: cur, iterations: iter, deltas });
  },
};
