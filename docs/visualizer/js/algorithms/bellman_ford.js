import { M, fmt } from '../util.js';
import { Recorder, dsTable, dsKV } from '../frames.js';
import { T, C, requireSource } from './common.js';

export default {
  id: 'bellmanFord',
  category: 'shortest',
  name: M('Bellman–Ford', 'ベルマン–フォード法'),
  description: M(
    'Shortest paths that tolerate negative edge weights. Relaxes every edge |V| − 1 times (stopping early when nothing changes); if an edge can still be relaxed afterwards, a negative cycle is reachable from the source.',
    '負の重みを許す単一始点最短経路アルゴリズムです。全辺の緩和を |V| − 1 回繰り返し（変化がなければ早期終了）、その後も緩和できる辺があれば始点から到達可能な負閉路が存在します。',
  ),
  complexity: { time: 'O(V · E)', space: 'O(V)' },
  reference: {
    text: 'R. Bellman, “On a routing problem”, Quarterly of Applied Mathematics 16 (1958); L. R. Ford Jr., “Network Flow Theory” (1956)',
    url: 'https://doi.org/10.1090/qam/102435',
  },
  nimnet: {
    call: 'bellmanFordDistances(g, s) / bellmanFordPath(g, s, t)',
    code: (c) => [
      'if g.hasNegativeCycle():',
      '  echo "negative cycle!"',
      'else:',
      `  echo g.bellmanFordDistances(${c.s})`,
      ...(c.t !== undefined && c.t !== null ? [`  echo "path: ", g.bellmanFordPath(${c.s}, ${c.t})`] : []),
    ],
  },
  requires: { directed: 'any', source: true, target: 'optional', weights: 'any' },
  defaultPreset: 'negative',
  legend: { nodes: ['current', 'done', 'path', 'cycle'], edges: ['considering', 'tree', 'path', 'cycle'] },
  pseudocode: [
    'BellmanFord(G, s):',
    '  for each v ∈ V: dist[v] ← ∞; parent[v] ← nil',
    '  dist[s] ← 0',
    '  for i ← 1 to |V| − 1:',
    '    for each edge (u, v, w):',
    '      if dist[u] + w < dist[v]:',
    '        dist[v] ← dist[u] + w; parent[v] ← u',
    '    if nothing changed in this pass: break',
    '  for each edge (u, v, w):',
    '    if dist[u] + w < dist[v]: report a negative cycle',
    '  return dist, parent',
  ],

  run(g, { source: s, target: t }) {
    requireSource(g, s);
    if (t !== undefined && t !== null && !g.hasNode(t)) t = undefined;
    const rec = new Recorder(g);
    const ids = g.nodeIds();
    const arcs = g.arcs();
    const L = (id) => g.label(id);
    const n = ids.length;
    const dist = {};
    const parent = {};
    let pass = 0;
    let relaxations = 0;
    let checks = 0;
    let hl = null;
    for (const id of ids) {
      dist[id] = Infinity;
      rec.label(id, '∞');
    }
    // Show every single edge check on small inputs; on large ones only changes.
    const verbose = arcs.length * Math.max(1, n - 1) <= 900;
    rec.setDS(() => [
      dsKV(T.vars, [
        { label: M('pass i', 'パス i'), value: `${pass} / ${Math.max(0, n - 1)}` },
        { label: M('edges per pass', '1 パスの辺数'), value: arcs.length },
      ]),
      dsTable(T.dist, [C.node, C.dist, C.parent], ids.map((id) => ({
        cells: [L(id), fmt(dist[id]), parent[id] === undefined ? '–' : L(parent[id])],
        hl: id === hl,
        dim: dist[id] === Infinity,
      }))),
    ]);
    const metrics = () => rec.metric('pass', pass).metric('relaxations', relaxations).metric('edgeChecks', checks);
    metrics();
    rec.snap(1, M(`Initialise: dist = ∞ for all nodes. ${g.directed ? '' : 'Undirected edges are treated as two opposite arcs.'}`, `初期化：全頂点の距離を ∞ に。${g.directed ? '' : '無向辺は向きの異なる 2 本の弧として扱います。'}`));
    dist[s] = 0;
    rec.label(s, 0).node(s, 'done');
    rec.snap(2, M(`dist[${L(s)}] = 0.`, `dist[${L(s)}] = 0。`));

    const relax = (a, line) => {
      const { u, v, w, key } = a;
      checks++;
      if (dist[u] === Infinity) {
        if (verbose) {
          rec.edgeByKey(key, 'considering');
          metrics();
          rec.snap(line, M(`Edge ${L(u)}→${L(v)}: dist[${L(u)}] = ∞, cannot relax.`, `辺 ${L(u)}→${L(v)}：dist[${L(u)}] = ∞ なので緩和できません。`));
          rec.edgeByKey(key, parent[v] === u || (!g.directed && parent[u] === v) ? 'tree' : null);
        }
        return false;
      }
      const nd = dist[u] + w;
      if (nd < dist[v]) return true;
      if (verbose) {
        const prev = rec.edgeStates[key];
        rec.edgeByKey(key, 'considering');
        hl = v;
        metrics();
        rec.snap(line, M(`Edge ${L(u)}→${L(v)}: ${fmt(dist[u])} + ${fmt(w)} = ${fmt(nd)} ≥ ${fmt(dist[v])}, no change.`, `辺 ${L(u)}→${L(v)}：${fmt(dist[u])} + ${fmt(w)} = ${fmt(nd)} ≥ ${fmt(dist[v])} なので変化なし。`));
        rec.edgeByKey(key, prev);
      }
      return false;
    };

    for (pass = 1; pass <= n - 1; pass++) {
      let changed = false;
      metrics();
      rec.snap(3, M(`Pass ${pass} of at most ${n - 1}: try to relax every edge.`, `パス ${pass}（最大 ${n - 1}）：すべての辺の緩和を試みます。`));
      for (const a of arcs) {
        if (!relax(a, 5)) continue;
        const { u, v, w, key } = a;
        const nd = dist[u] + w;
        rec.edgeByKey(key, 'considering');
        hl = v;
        rec.node(u, 'current');
        rec.snap(5, M(`Edge ${L(u)}→${L(v)}: ${fmt(dist[u])} + ${fmt(w)} = ${fmt(nd)} < ${fmt(dist[v])} — relax!`, `辺 ${L(u)}→${L(v)}：${fmt(dist[u])} + ${fmt(w)} = ${fmt(nd)} < ${fmt(dist[v])} — 緩和！`));
        if (parent[v] !== undefined) rec.edge(parent[v], v, null);
        dist[v] = nd;
        parent[v] = u;
        relaxations++;
        changed = true;
        rec.edgeByKey(key, 'tree').label(v, fmt(nd)).node(v, 'done').node(u, 'done');
        metrics();
        rec.snap(6, M(`dist[${L(v)}] = ${fmt(nd)}, parent[${L(v)}] = ${L(u)}.`, `dist[${L(v)}] = ${fmt(nd)}、parent[${L(v)}] = ${L(u)}。`));
      }
      hl = null;
      if (!changed) {
        rec.snap(7, M(`Nothing changed in pass ${pass}: distances are final — stop early.`, `パス ${pass} で変化なし：距離は確定したので早期終了します。`));
        break;
      }
    }
    pass = Math.min(pass, n - 1);

    // Negative-cycle check: one more pass.
    let witness = null;
    rec.snap(8, M('Extra pass: if any edge can still be relaxed, there is a negative cycle.', '追加のパス：まだ緩和できる辺があれば負閉路が存在します。'));
    for (const a of arcs) {
      if (dist[a.u] !== Infinity && dist[a.u] + a.w < dist[a.v] - 1e-12) {
        witness = a;
        break;
      }
    }
    let cycle = null;
    if (witness) {
      // Any cycle in the parent-pointer graph has negative weight. Keep relaxing
      // (silently) until such a cycle appears; this takes at most |V| passes.
      const parentCycle = () => {
        const state = {};
        for (const start of ids) {
          if (state[start]) continue;
          const trail = [];
          let x = start;
          while (x !== undefined && !state[x]) {
            state[x] = 1;
            trail.push(x);
            x = parent[x];
          }
          if (x !== undefined && state[x] === 1) {
            const c = trail.slice(trail.indexOf(x));
            return c.reverse();
          }
          for (const y of trail) state[y] = 2;
        }
        return null;
      };
      dist[witness.v] = dist[witness.u] + witness.w;
      parent[witness.v] = witness.u;
      for (let round = 0; round <= n && !(cycle = parentCycle()); round++) {
        for (const a of arcs) {
          if (dist[a.u] !== Infinity && dist[a.u] + a.w < dist[a.v]) {
            dist[a.v] = dist[a.u] + a.w;
            parent[a.v] = a.u;
          }
        }
      }
      cycle = cycle || [witness.u, witness.v];
      for (let i = 0; i < cycle.length; i++) {
        const u = cycle[i];
        const v = cycle[(i + 1) % cycle.length];
        rec.edge(u, v, 'cycle').node(u, 'cycle');
      }
      const total = cycle.reduce((acc, u, i) => {
        const e = g.getEdge(u, cycle[(i + 1) % cycle.length]);
        return acc + (e ? g.weightOf(e) : 0);
      }, 0);
      if (rec.edgeStates[witness.key] !== 'cycle') rec.edgeByKey(witness.key, 'considering');
      rec.snap(9, M(`Edge ${L(witness.u)}→${L(witness.v)} can still be relaxed → negative cycle ${[...cycle, cycle[0]].map(L).join(' → ')} (total weight ${fmt(total)}). Shortest paths are undefined.`, `辺 ${L(witness.u)}→${L(witness.v)} はまだ緩和できる → 負閉路 ${[...cycle, cycle[0]].map(L).join(' → ')}（重み合計 ${fmt(total)}）。最短経路は定義できません。`));
    } else {
      let msg = M('No edge can be relaxed any more: no negative cycle is reachable. Distances are final.', 'これ以上緩和できる辺はありません：到達可能な負閉路はなく、距離は確定です。');
      if (t !== undefined && t !== null && dist[t] < Infinity) {
        const path = [t];
        while (path[path.length - 1] !== s) path.push(parent[path[path.length - 1]]);
        path.reverse();
        for (let i = 0; i + 1 < path.length; i++) rec.edge(path[i], path[i + 1], 'path');
        for (const id of path) rec.node(id, 'path');
        msg = M(`${msg.en} Shortest path to ${L(t)}: ${path.map(L).join(' → ')} (length ${fmt(dist[t])}).`, `${msg.ja}${L(t)} への最短経路：${path.map(L).join(' → ')}（長さ ${fmt(dist[t])}）。`);
      }
      rec.snap(10, msg);
    }
    return rec.finish({ dist, parent, negativeCycle: cycle });
  },
};
