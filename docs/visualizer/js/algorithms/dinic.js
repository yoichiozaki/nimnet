import { M, fmt, EPS } from '../util.js';
import { Recorder, dsNodes, dsKV } from '../frames.js';
import { requireFlowInput, FlowNetwork } from './common.js';
import { flowHelpers } from './edmonds_karp.js';

export default {
  id: 'dinic',
  category: 'flow',
  name: M('Max flow (Dinic)', '最大流（ディニッツ法）'),
  description: M(
    'Works in phases. A BFS labels every node with its distance (level) from the source in the residual graph; only arcs going exactly one level deeper form the level graph. A DFS with current-arc pointers then saturates paths until the level graph is blocked (blocking flow). Dead ends are never revisited within a phase.',
    'フェーズごとに動きます。BFS で残余グラフ上の始点からの距離（レベル）を求め、ちょうど 1 レベル深くなる弧だけでレベルグラフを作ります。次に現在弧ポインタ付きの DFS で経路を飽和させ、レベルグラフが塞がるまで流します（ブロッキングフロー）。行き止まりはそのフェーズ内で二度と訪れません。',
  ),
  complexity: { time: 'O(V² E)', space: 'O(V + E)' },
  reference: {
    text: 'E. A. Dinic (Dinitz), “Algorithm for solution of a problem of maximum flow in networks with power estimation”, Soviet Math. Doklady 11 (1970)',
    url: 'https://doi.org/10.1007/11685654_10',
  },
  nimnet: {
    call: 'maximumFlow(g, s, t, faDinitz)',
    code: (c) => [
      `let (value, flow) = g.maximumFlow(${c.s}, ${c.t}, faDinitz)`,
      'echo "max flow: ", value',
      'for u, row in flow:',
      '  for v, f in row:',
      '    if f > 0: echo u, " -> ", v, ": ", f',
    ],
  },
  requires: { directed: 'directed', source: true, target: true, weights: 'capacity' },
  defaultPreset: 'flow',
  residualView: true,
  legend: { nodes: ['current', 'path', 'deadend', 'cutS', 'cutT'], edges: ['level', 'flow', 'saturated', 'path', 'pathback', 'cut'] },
  pseudocode: [
    'Dinic(G, s, t):',
    '  f ← 0',
    '  while BFS from s in G_f reaches t:   ▹ level[v] = BFS distance',
    '    level graph L ← residual arcs (u, v) with level[v] = level[u] + 1',
    '    it[v] ← first arc of v for every v   ▹ current-arc pointers',
    '    while (δ ← DFS(s, ∞)) > 0: f ← f + δ   ▹ blocking flow',
    'DFS(u, pushed):',
    '  if u = t: return pushed',
    '  for each arc (u, v) of L starting at it[u]:',
    '    if c_f(u, v) > 0 and (d ← DFS(v, min(pushed, c_f(u, v)))) > 0:',
    '      augment (u, v) by d; return d',
    '    it[u] ← next arc   ▹ this arc is useless for the rest of the phase',
    '  return 0   ▹ dead end: retreat',
    '  return f;  S ← nodes reachable from s in G_f is a min cut',
  ],

  run(g, { source: s, target: t }) {
    requireFlowInput(g, s, t);
    const rec = new Recorder(g);
    const fn = new FlowNetwork(g);
    const L = (id) => g.label(id);
    const ids = g.nodeIds();
    const { refreshEdges, showMinCut } = flowHelpers(g, rec, fn);
    let resStates = {};
    let level = {};
    let pathNodes = [];
    let value = 0;
    let phases = 0;
    let augmentations = 0;
    let phaseFlow = 0;
    rec.setExtra(() => fn.residualView(resStates));
    rec.setDS(() => [
      dsNodes('stack', M('DFS path (from s)', 'DFS の経路（s から）'), pathNodes),
      dsKV(M('Flow', 'フロー'), [
        { label: M('flow value |f|', '流量 |f|'), value: fmt(value) },
        { label: M('phase', 'フェーズ'), value: phases },
        { label: M('flow added this phase', 'このフェーズで追加した流量'), value: fmt(phaseFlow) },
        { label: M('level[t]', 'level[t]'), value: level[t] === undefined ? '∞' : level[t] },
      ]),
    ]);
    const metrics = () => rec.metric('flowValue', fmt(value)).metric('phases', phases).metric('augmentations', augmentations);
    const inLevel = (u, r) => fn.residual(r) > EPS && level[r.to] === level[u] + 1;
    const markLevelGraph = () => {
      if (!rec.recording) return;
      refreshEdges();
      resStates = {};
      for (const [u, list] of fn.res) {
        for (const r of list) {
          if (level[u] === undefined || !inLevel(u, r)) continue;
          resStates[`${u}>${r.to}`] = 'level';
          const key = fn.arcs[r.arc].key;
          if (!rec.edgeStates[key] || rec.edgeStates[key] === 'flow') rec.edgeByKey(key, 'level');
        }
      }
    };
    refreshEdges();
    metrics();
    rec.snap(1, M(`All flows start at 0 (labels show flow/capacity). Source ${L(s)}, sink ${L(t)}.`, `すべての流量を 0 にします（ラベルは 流量/容量）。始点 ${L(s)}、シンク ${L(t)}。`));
    for (;;) {
      level = { [s]: 0 };
      const q = [s];
      for (let i = 0; i < q.length; i++) {
        const u = q[i];
        for (const r of fn.res.get(u)) {
          if (level[r.to] === undefined && fn.residual(r) > EPS) {
            level[r.to] = level[u] + 1;
            q.push(r.to);
          }
        }
      }
      for (const id of ids) rec.node(id, null).label(id, level[id] === undefined ? null : `L${level[id]}`);
      phaseFlow = 0;
      if (level[t] === undefined) {
        resStates = {};
        refreshEdges();
        metrics();
        rec.snap(2, M(`BFS cannot reach the sink ${L(t)} in the residual graph: the flow is maximum.`, `BFS で残余グラフ上のシンク ${L(t)} に到達できません：最大流です。`));
        break;
      }
      phases++;
      markLevelGraph();
      metrics();
      rec.snap(2, M(`Phase ${phases}: BFS assigns levels (badges “L·”); the sink ${L(t)} is at level ${level[t]}.`, `フェーズ ${phases}：BFS でレベルを付けます（バッジ「L·」）。シンク ${L(t)} はレベル ${level[t]} です。`));
      rec.snap(3, M(`The level graph keeps only residual arcs that go exactly one level deeper (highlighted). Every s–t path in it is a shortest augmenting path.`, `レベルグラフは、ちょうど 1 レベル深くなる残余の弧だけを残します（強調表示）。その中の s–t 経路はすべて最短の増加路です。`));
      const it = {};
      for (const id of ids) it[id] = 0;
      const dead = new Set();
      rec.snap(4, M('Reset the current-arc pointer of every node to its first arc.', '全頂点の現在弧ポインタを最初の弧に戻します。'));
      const path = [s];
      const arcsOnPath = [];
      pathNodes = path;
      rec.node(s, 'current');
      for (;;) {
        const u = path[path.length - 1];
        if (u === t) {
          const caps = arcsOnPath.map((r) => fn.residual(r));
          const delta = Math.min(...caps);
          for (const r of arcsOnPath) fn.push(r, delta);
          value = fn.value(s);
          phaseFlow += delta;
          augmentations++;
          markLevelGraph();
          for (const r of arcsOnPath) rec.edgeByKey(fn.arcs[r.arc].key, r.dir === 1 ? 'path' : 'pathback');
          for (const id of path) rec.node(id, 'path');
          metrics();
          rec.snap(10, M(`Reached the sink: path ${path.map(L).join('→')}, bottleneck min(${caps.map((c) => fmt(c)).join(', ')}) = ${fmt(delta)}. Augment; |f| = ${fmt(value)}.`, `シンクに到達：経路 ${path.map(L).join('→')}、ボトルネック min(${caps.map((c) => fmt(c)).join(', ')}) = ${fmt(delta)}。増加させて |f| = ${fmt(value)}。`));
          for (const id of path) rec.node(id, dead.has(id) ? 'deadend' : null);
          markLevelGraph();
          path.length = 1;
          arcsOnPath.length = 0;
          rec.node(s, 'current');
          rec.snap(5, M(`Saturated arcs drop out of the level graph. Search again from ${L(s)}.`, `飽和した弧はレベルグラフから外れます。${L(s)} から再び探索します。`));
          continue;
        }
        const list = fn.res.get(u);
        let next = null;
        while (it[u] < list.length) {
          const r = list[it[u]];
          if (inLevel(u, r) && !dead.has(r.to)) {
            next = r;
            break;
          }
          it[u]++;
        }
        if (next) {
          path.push(next.to);
          arcsOnPath.push(next);
          rec.edgeByKey(fn.arcs[next.arc].key, next.dir === 1 ? 'path' : 'pathback');
          rec.node(u, 'path').node(next.to, 'current');
          rec.snap(9, M(`Advance ${L(u)}→${L(next.to)} (residual ${fmt(fn.residual(next))}${next.dir === -1 ? ', backward arc' : ''}).`, `${L(u)}→${L(next.to)} へ前進（残余 ${fmt(fn.residual(next))}${next.dir === -1 ? '、逆向きの弧' : ''}）。`));
          continue;
        }
        if (u === s) {
          rec.node(s, null);
          metrics();
          rec.snap(5, M(`No level-graph arc leaves ${L(s)} any more: blocking flow found (+${fmt(phaseFlow)} this phase). Rebuild the levels.`, `${L(s)} から出るレベルグラフの弧がもうありません：ブロッキングフロー完成（このフェーズで +${fmt(phaseFlow)}）。レベルを作り直します。`));
          break;
        }
        dead.add(u);
        path.pop();
        arcsOnPath.pop();
        const p = path[path.length - 1];
        it[p]++;
        markLevelGraph();
        for (const x of path) rec.node(x, 'path');
        for (const a of arcsOnPath) rec.edgeByKey(fn.arcs[a.arc].key, a.dir === 1 ? 'path' : 'pathback');
        rec.node(u, 'deadend').node(p, 'current');
        rec.snap(12, M(`${L(u)} is a dead end (no usable arc towards the sink). Retreat to ${L(p)} and advance its current-arc pointer past ${L(p)}→${L(u)}.`, `${L(u)} は行き止まり（シンクへ向かう使える弧がない）。${L(p)} へ戻り、現在弧ポインタを ${L(p)}→${L(u)} の次へ進めます。`));
      }
    }
    const cut = showMinCut(s, value);
    metrics();
    rec.snap(13, cut.msg);
    const flow = fn.arcs.map((a) => ({ u: a.u, v: a.v, flow: a.flow, cap: a.cap }));
    return rec.finish({ value, flow, cut: [...cut.S].sort((a, b) => a - b), cutCapacity: cut.cap, phases, augmentations });
  },
};
