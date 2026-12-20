import { M, fmt } from '../util.js';
import { Recorder, dsPQ, dsKV } from '../frames.js';
import { MinHeap } from '../heap.js';
import { T, requireSource, requireTarget, requireNonNegative } from './common.js';

export default {
  id: 'bidijkstra',
  category: 'shortest',
  name: M('Bidirectional Dijkstra', '双方向ダイクストラ法'),
  description: M(
    'Runs Dijkstra forward from the source and backward from the target at the same time, always advancing the side with the smaller queue minimum. μ tracks the best s–t path seen through an edge joining both searches; the search stops as soon as minF + minB ≥ μ.',
    '始点からの前向き探索と終点からの後ろ向き探索を同時に行い、常にキュー最小値の小さい側を進めます。μ は両探索をつなぐ辺を通る最良の s–t 経路長です。minF + minB ≥ μ になった時点で停止します。',
  ),
  complexity: { time: 'O((V + E) log V)', space: 'O(V)' },
  reference: {
    text: 'I. Pohl, “Bi-directional search”, Machine Intelligence 6 (1971); stopping rule as in A. V. Goldberg & C. Harrelson, SODA (2005)',
    url: 'https://dl.acm.org/doi/10.5555/1070432.1070455',
  },
  nimnet: {
    call: 'dijkstraPath(g, s, t)',
    note: M('NimNet computes the same shortest path with its (unidirectional) dijkstraPath.', 'NimNet では同じ最短経路を（片方向の）dijkstraPath で求められます。'),
    code: (c) => [
      '# NimNet’s dijkstraPath returns the same shortest path',
      `echo "path: ", g.dijkstraPath(${c.s}, ${c.t})`,
      `echo "length: ", g.dijkstraPathLength(${c.s}, ${c.t})`,
    ],
  },
  requires: { directed: 'any', source: true, target: true, weights: 'nonnegative' },
  defaultPreset: 'road',
  legend: { nodes: ['current', 'fwd', 'bwd', 'fwdFrontier', 'bwdFrontier', 'path'], edges: ['considering', 'fwd', 'bwd', 'candidate', 'path'] },
  pseudocode: [
    'BidirectionalDijkstra(G, s, t):',
    '  dF[s] ← 0; dB[t] ← 0; PQF ← {(0, s)}; PQB ← {(0, t)}',
    '  μ ← ∞   ▹ length of the best s–t path seen so far',
    '  while PQF ≠ ∅ and PQB ≠ ∅:',
    '    if minKey(PQF) + minKey(PQB) ≥ μ: break   ▹ stopping rule',
    '    side ← the search whose queue has the smaller minimum',
    '    u ← PQside.extractMin(); settle u on this side',
    '    for each edge (u, v, w) in this direction:',
    '      if d[u] + w < d[v]: d[v] ← d[u] + w; parent[v] ← u; PQside.insert(v)',
    '      if v was reached by the other side and d[u] + w + d′[v] < μ:',
    '        μ ← d[u] + w + d′[v]; meeting edge ← (u, v)',
    '  return μ and the path s ⇝ u → v ⇝ t through the meeting edge',
  ],

  run(g, { source: s, target: t }) {
    requireSource(g, s);
    requireTarget(g, t);
    requireNonNegative(g);
    const rec = new Recorder(g);
    const ids = g.nodeIds();
    const L = (id) => g.label(id);
    const sides = [
      { name: 'F', adj: g.adjacency(), dist: {}, parent: {}, settled: new Set(), pq: null, state: 'fwd', frontier: 'fwdFrontier' },
      { name: 'B', adj: g.reverseAdjacency(), dist: {}, parent: {}, settled: new Set(), pq: null, state: 'bwd', frontier: 'bwdFrontier' },
    ];
    let seq = 0;
    for (const side of sides) {
      side.pq = new MinHeap((a, b) => a.key - b.key || a.node - b.node || a.seq - b.seq);
      for (const id of ids) side.dist[id] = Infinity;
    }
    const [F, B] = sides;
    let mu = Infinity;
    let meet = null; // {a, b, w}: original edge a→b with a on the forward side
    const isStale = (side, e) => side.settled.has(e.node) || e.key > side.dist[e.node];
    const clean = (side) => {
      while (side.pq.size && isStale(side, side.pq.peek())) side.pq.pop();
    };
    const minKey = (side) => (side.pq.size ? side.pq.peek().key : Infinity);
    rec.setDS(() => [
      dsPQ(M('Forward queue PQF (from s)', '前向きキュー PQF（s から）'), F.pq.sorted().filter((e) => !isStale(F, e)).map((e) => ({ key: fmt(e.key), label: L(e.node), node: e.node }))),
      dsPQ(M('Backward queue PQB (to t)', '後ろ向きキュー PQB（t へ）'), B.pq.sorted().filter((e) => !isStale(B, e)).map((e) => ({ key: fmt(e.key), label: L(e.node), node: e.node }))),
      dsKV(T.vars, [
        { label: M('minKey(PQF) + minKey(PQB)', 'minKey(PQF) + minKey(PQB)'), value: fmt(minKey(F) + minKey(B)) },
        { label: M('μ (best path so far)', 'μ（これまでの最良経路長）'), value: fmt(mu) },
        { label: M('meeting edge', '合流辺'), value: meet ? `${L(meet.a)}→${L(meet.b)}` : '–' },
      ]),
    ]);
    const label = (id) => {
      const f = F.dist[id];
      const b = B.dist[id];
      if (f === Infinity && b === Infinity) return rec.label(id, null);
      return rec.label(id, `${f === Infinity ? '·' : fmt(f)}|${b === Infinity ? '·' : fmt(b)}`);
    };
    const nodeState = (id) => {
      if (F.settled.has(id) && B.settled.has(id)) return 'meet';
      if (F.settled.has(id)) return 'fwd';
      if (B.settled.has(id)) return 'bwd';
      if (F.dist[id] < Infinity) return 'fwdFrontier';
      if (B.dist[id] < Infinity) return 'bwdFrontier';
      return null;
    };
    const metrics = () => rec.metric('settled', F.settled.size + B.settled.size).metric('settledF', F.settled.size).metric('settledB', B.settled.size).metric('mu', fmt(mu));
    metrics();
    F.dist[s] = 0;
    B.dist[t] = 0;
    F.pq.push({ key: 0, node: s, seq: seq++ });
    B.pq.push({ key: 0, node: t, seq: seq++ });
    label(s);
    label(t);
    rec.node(s, nodeState(s)).node(t, nodeState(t));
    rec.snap(1, M(`Start two searches: forward from ${L(s)} and backward from ${L(t)} (labels show dF|dB).`, `2 つの探索を開始：${L(s)} から前向き、${L(t)} から後ろ向き（ラベルは dF|dB）。`));
    rec.snap(2, M('μ = ∞: no complete s–t path is known yet.', 'μ = ∞：まだ s–t 経路は見つかっていません。'));

    if (s === t) {
      mu = 0;
      meet = null;
      rec.node(s, 'path');
      metrics();
      rec.snap(11, M('Source equals target: the distance is 0.', '始点と終点が同じなので距離は 0 です。'));
      return rec.finish({ dist: 0, path: [s], settled: 0 });
    }

    for (;;) {
      clean(F);
      clean(B);
      if (!F.pq.size || !B.pq.size) {
        rec.snap(3, M('One of the queues is empty — no further improvement is possible.', '片方のキューが空になったので、これ以上改善できません。'));
        break;
      }
      const top = minKey(F) + minKey(B);
      if (top >= mu) {
        rec.snap(4, M(`Stopping rule: minF + minB = ${fmt(minKey(F))} + ${fmt(minKey(B))} = ${fmt(top)} ≥ μ = ${fmt(mu)}. No shorter path can exist — stop.`, `停止条件：minF + minB = ${fmt(minKey(F))} + ${fmt(minKey(B))} = ${fmt(top)} ≥ μ = ${fmt(mu)}。これより短い経路は存在しないので停止。`));
        break;
      }
      const side = minKey(F) <= minKey(B) ? F : B;
      const other = side === F ? B : F;
      const dirName = side === F ? M('forward', '前向き') : M('backward', '後ろ向き');
      rec.snap(4, M(`minF + minB = ${fmt(top)} < μ = ${fmt(mu)}: keep going. Advance the ${dirName.en} search (smaller minimum).`, `minF + minB = ${fmt(top)} < μ = ${fmt(mu)}：続行。最小値の小さい${dirName.ja}探索を進めます。`));
      const { node: u } = side.pq.pop();
      side.settled.add(u);
      rec.node(u, 'current');
      metrics();
      rec.snap(6, M(`${dirName.en[0].toUpperCase()}${dirName.en.slice(1)} search settles ${L(u)} at distance ${fmt(side.dist[u])}.`, `${dirName.ja}探索が ${L(u)} を距離 ${fmt(side.dist[u])} で確定します。`));
      for (const { v, w, key } of side.adj.get(u)) {
        if (side.settled.has(v)) continue;
        const prev = rec.edgeStates[key];
        rec.edgeByKey(key, 'considering');
        const nd = side.dist[u] + w;
        let improved = false;
        if (nd < side.dist[v]) {
          if (side.parent[v] !== undefined) {
            const oldKey = side === F ? g.key(side.parent[v], v) : g.key(v, side.parent[v]);
            if (rec.edgeStates[oldKey] === side.state) rec.edgeByKey(oldKey, null);
          }
          side.dist[v] = nd;
          side.parent[v] = u;
          side.pq.push({ key: nd, node: v, seq: seq++ });
          improved = true;
          label(v);
          rec.node(v, nodeState(v));
        }
        let msg = improved
          ? M(`Relax ${L(u)}→${L(v)} (${dirName.en}): d = ${fmt(nd)}.`, `${L(u)}→${L(v)} を緩和（${dirName.ja}）：d = ${fmt(nd)}。`)
          : M(`Edge ${L(u)}→${L(v)} (${dirName.en}): ${fmt(nd)} is not better than ${fmt(side.dist[v])}.`, `辺 ${L(u)}→${L(v)}（${dirName.ja}）：${fmt(nd)} は ${fmt(side.dist[v])} より良くありません。`);
        let line = 8;
        if (other.dist[v] < Infinity && nd + other.dist[v] < mu) {
          mu = nd + other.dist[v];
          meet = side === F ? { a: u, b: v, w } : { a: v, b: u, w };
          for (const [k, st] of Object.entries(rec.edgeStates)) if (st === 'candidate') rec.edgeByKey(k, null);
          metrics();
          msg = M(`${msg.en} ${L(v)} was already reached by the other search: new best path through ${L(meet.a)}→${L(meet.b)}, μ = ${fmt(mu)}.`, `${msg.ja}${L(v)} は反対側の探索で到達済み：辺 ${L(meet.a)}→${L(meet.b)} を通る新しい最良経路、μ = ${fmt(mu)}。`);
          line = 10;
        }
        rec.snap(line, msg);
        if (line === 10) rec.edgeByKey(key, 'candidate');
        else if (improved) rec.edgeByKey(key, side.state);
        else rec.edgeByKey(key, prev);
        if (line === 10 && improved) {
          // keep the tree edge too: the candidate marking wins visually for now
        }
      }
      rec.node(u, nodeState(u));
    }

    const path = [];
    if (meet) {
      const left = [];
      for (let x = meet.a; x !== undefined; x = F.parent[x]) left.push(x);
      left.reverse();
      const right = [];
      for (let x = meet.b; x !== undefined; x = B.parent[x]) right.push(x);
      path.push(...left, ...right);
      for (let i = 0; i + 1 < path.length; i++) rec.edge(path[i], path[i + 1], 'path');
      for (const id of path) rec.node(id, 'path');
      metrics();
      rec.snap(11, M(`Shortest path ${path.map(L).join(' → ')} with length μ = ${fmt(mu)}. Settled ${F.settled.size} (forward) + ${B.settled.size} (backward) nodes.`, `最短経路 ${path.map(L).join(' → ')}、長さ μ = ${fmt(mu)}。確定した頂点：前向き ${F.settled.size} + 後ろ向き ${B.settled.size}。`));
    } else {
      rec.snap(11, M(`${L(t)} is unreachable from ${L(s)} (μ = ∞).`, `${L(t)} には ${L(s)} から到達できません（μ = ∞）。`));
    }
    return rec.finish({ dist: mu, path, settled: F.settled.size + B.settled.size });
  },
};
