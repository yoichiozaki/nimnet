import { M, fmt, EPS } from '../util.js';
import { Recorder, dsNodes, dsKV } from '../frames.js';
import { requireFlowInput, FlowNetwork } from './common.js';

/** Shared helpers for the two max-flow visualisations. */
export function flowHelpers(g, rec, fn) {
  const L = (id) => g.label(id);
  const refreshEdges = () => {
    for (const a of fn.arcs) {
      rec.edgeLabel(a.u, a.v, `${fmt(a.flow)}/${fmt(a.cap)}`);
      rec.edgeByKey(a.key, a.flow <= EPS ? null : a.flow >= a.cap - EPS ? 'saturated' : 'flow');
    }
  };
  const showMinCut = (s, value) => {
    const S = fn.reachable(s);
    let cap = 0;
    const cutEdges = [];
    for (const id of g.nodeIds()) rec.node(id, S.has(id) ? 'cutS' : 'cutT').label(id, null);
    for (const a of fn.arcs) {
      if (S.has(a.u) && !S.has(a.v)) {
        rec.edgeByKey(a.key, 'cut');
        cap += a.cap;
        cutEdges.push([a.u, a.v]);
      } else if (a.flow > EPS) {
        rec.edgeByKey(a.key, a.flow >= a.cap - EPS ? 'saturated' : 'flow');
      } else {
        rec.edgeByKey(a.key, null);
      }
    }
    const names = cutEdges.map(([u, v]) => `${L(u)}→${L(v)}`).join(', ');
    return {
      S,
      cap,
      cutEdges,
      msg: M(
        `Maximum flow |f| = ${fmt(value)}. Min cut: S = {${[...S].sort((a, b) => a - b).map(L).join(', ')}} (nodes still reachable from the source in the residual graph). Cut edges ${names || '–'} have total capacity ${fmt(cap)} = |f| (max-flow min-cut theorem).`,
        `最大流 |f| = ${fmt(value)}。最小カット：S = {${[...S].sort((a, b) => a - b).map(L).join(', ')}}（残余グラフで始点からまだ到達できる頂点）。カット辺 ${names || '–'} の容量の合計は ${fmt(cap)} = |f|（最大流最小カット定理）。`,
      ),
    };
  };
  return { refreshEdges, showMinCut };
}

export default {
  id: 'edmondsKarp',
  category: 'flow',
  name: M('Max flow (Edmonds–Karp)', '最大流（エドモンズ–カープ法）'),
  description: M(
    'Ford–Fulkerson with breadth-first search: repeatedly find a shortest augmenting path in the residual graph (forward arcs with spare capacity, backward arcs that can cancel flow) and push the bottleneck amount along it. When no path remains, the nodes reachable from the source form a minimum cut.',
    'フォード–ファルカーソン法を幅優先探索で行います。残余グラフ（余裕のある順方向の弧と、流れを打ち消せる逆方向の弧）で最短の増加路を見つけ、ボトルネック分だけ流します。増加路がなくなったとき、始点から到達できる頂点集合が最小カットになります。',
  ),
  complexity: { time: 'O(V E²)', space: 'O(V + E)' },
  reference: {
    text: 'J. Edmonds & R. M. Karp, “Theoretical improvements in algorithmic efficiency for network flow problems”, JACM 19(2) (1972)',
    url: 'https://doi.org/10.1145/321694.321699',
  },
  nimnet: {
    call: 'edmondsKarp(g, s, t) / minimumCut(g, s, t)',
    code: (c) => [
      `let (value, flow) = g.edmondsKarp(${c.s}, ${c.t})`,
      'echo "max flow: ", value',
      'for u, row in flow:',
      '  for v, f in row:',
      '    if f > 0: echo u, " -> ", v, ": ", f',
      `let (cutValue, S, T) = g.minimumCut(${c.s}, ${c.t})`,
      'echo "min cut: ", cutValue, " S = ", S, " T = ", T',
    ],
  },
  requires: { directed: 'directed', source: true, target: true, weights: 'capacity' },
  defaultPreset: 'flow',
  residualView: true,
  legend: { nodes: ['current', 'frontier', 'done', 'path', 'cutS', 'cutT'], edges: ['flow', 'saturated', 'path', 'pathback', 'cut'] },
  pseudocode: [
    'EdmondsKarp(G, s, t):',
    '  f(e) ← 0 for every edge e',
    '  loop:',
    '    BFS from s in the residual graph G_f (arcs with c_f > 0)',
    '    if t was not reached: break',
    '    P ← the shortest augmenting path s ⇝ t found by the BFS',
    '    δ ← min{ c_f(e) : e ∈ P }   ▹ bottleneck',
    '    push δ along P (cancel flow on backward arcs)',
    '  return |f|;  S ← nodes reachable from s in G_f is a min cut',
  ],

  run(g, { source: s, target: t }) {
    requireFlowInput(g, s, t);
    const rec = new Recorder(g);
    const fn = new FlowNetwork(g);
    const L = (id) => g.label(id);
    const ids = g.nodeIds();
    let resStates = {};
    let queue = [];
    let value = 0;
    let augmentations = 0;
    let bfsRuns = 0;
    let lastPath = '–';
    let lastDelta = '–';
    const { refreshEdges, showMinCut } = flowHelpers(g, rec, fn);
    rec.setExtra(() => fn.residualView(resStates));
    rec.setDS(() => [
      dsNodes('queue', M('BFS queue (residual graph)', 'BFS キュー（残余グラフ）'), queue),
      dsKV(M('Flow', 'フロー'), [
        { label: M('flow value |f|', '流量 |f|'), value: fmt(value) },
        { label: M('augmenting paths', '増加路の数'), value: augmentations },
        { label: M('last path', '直前の増加路'), value: lastPath },
        { label: M('bottleneck δ', 'ボトルネック δ'), value: lastDelta },
      ]),
    ]);
    const metrics = () => rec.metric('flowValue', fmt(value)).metric('augmentations', augmentations).metric('bfsRuns', bfsRuns);
    refreshEdges();
    metrics();
    rec.snap(1, M(`All flows start at 0. Edge labels show flow/capacity. Source ${L(s)}, sink ${L(t)}. Toggle “Residual graph” to see G_f.`, `すべての流量を 0 にします。辺のラベルは 流量/容量 です。始点 ${L(s)}、シンク ${L(t)}。「残余グラフ」を切り替えると G_f が見られます。`));
    for (;;) {
      bfsRuns++;
      for (const id of ids) rec.node(id, null).label(id, null);
      const prev = {};
      const seen = new Set([s]);
      queue = [s];
      resStates = {};
      rec.node(s, 'frontier').label(s, 'L0');
      metrics();
      rec.snap(3, M(`BFS #${bfsRuns} from ${L(s)} in the residual graph.`, `残余グラフで ${L(s)} から BFS #${bfsRuns}。`));
      const level = { [s]: 0 };
      while (queue.length && !seen.has(t)) {
        const u = queue.shift();
        const found = [];
        for (const r of fn.res.get(u)) {
          if (seen.has(r.to) || fn.residual(r) <= EPS) continue;
          seen.add(r.to);
          prev[r.to] = { u, r };
          level[r.to] = level[u] + 1;
          queue.push(r.to);
          found.push(r.to);
          resStates[`${u}>${r.to}`] = 'tree';
          rec.node(r.to, 'frontier').label(r.to, `L${level[r.to]}`);
        }
        rec.node(u, 'done');
        rec.snap(3, found.length
          ? M(`Dequeue ${L(u)}: residual arcs reach ${found.map(L).join(', ')}.`, `${L(u)} を取り出す：残余の弧で ${found.map(L).join('、')} に到達。`)
          : M(`Dequeue ${L(u)}: no new node reachable through arcs with spare capacity.`, `${L(u)} を取り出す：余裕のある弧で新たに到達できる頂点はありません。`));
      }
      queue = [];
      if (!seen.has(t)) {
        resStates = {};
        refreshEdges();
        rec.snap(4, M(`The sink ${L(t)} is unreachable in the residual graph: no augmenting path exists, so the flow is maximum.`, `残余グラフでシンク ${L(t)} に到達できません：増加路はないので、この流れが最大流です。`));
        break;
      }
      const path = [t];
      const steps = [];
      for (let x = t; x !== s; x = prev[x].u) {
        steps.push(prev[x]);
        path.push(prev[x].u);
      }
      path.reverse();
      steps.reverse();
      resStates = {};
      for (const id of ids) rec.label(id, null);
      for (const st of steps) {
        resStates[`${st.u}>${st.r.to}`] = 'path';
        rec.edgeByKey(fn.arcs[st.r.arc].key, st.r.dir === 1 ? 'path' : 'pathback');
      }
      for (const id of ids) rec.node(id, path.includes(id) ? 'path' : null);
      lastPath = path.map(L).join('→');
      const caps = steps.map((st) => fn.residual(st.r));
      const delta = Math.min(...caps);
      const back = steps.filter((st) => st.r.dir === -1).length;
      rec.snap(5, M(`Shortest augmenting path (${steps.length} arcs): ${lastPath}${back ? ` — uses ${back} backward arc(s) that cancel existing flow` : ''}.`, `最短の増加路（弧 ${steps.length} 本）：${lastPath}${back ? `— 既存の流れを打ち消す逆向きの弧を ${back} 本使います` : ''}。`));
      lastDelta = fmt(delta);
      rec.snap(6, M(`Residual capacities along the path: ${caps.map((c) => fmt(c)).join(', ')} → bottleneck δ = ${fmt(delta)}.`, `経路上の残余容量：${caps.map((c) => fmt(c)).join(', ')} → ボトルネック δ = ${fmt(delta)}。`));
      for (const st of steps) fn.push(st.r, delta);
      value = fn.value(s);
      augmentations++;
      refreshEdges();
      for (const st of steps) rec.edgeByKey(fn.arcs[st.r.arc].key, st.r.dir === 1 ? 'path' : 'pathback');
      metrics();
      rec.snap(7, M(`Push δ = ${fmt(delta)} along the path. Flow value |f| = ${fmt(value)}.`, `経路に沿って δ = ${fmt(delta)} を流します。流量 |f| = ${fmt(value)}。`));
      refreshEdges();
    }
    const cut = showMinCut(s, value);
    metrics();
    rec.snap(8, cut.msg);
    const flow = fn.arcs.map((a) => ({ u: a.u, v: a.v, flow: a.flow, cap: a.cap }));
    return rec.finish({ value, flow, cut: [...cut.S].sort((a, b) => a - b), cutCapacity: cut.cap, augmentations });
  },
};
