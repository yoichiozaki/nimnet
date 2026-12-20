// Final results of every algorithm generator checked against independent
// reference computations (see _reference.mjs) on presets and seeded random graphs.

import { test, describe } from 'node:test';
import assert from 'node:assert/strict';

import { getAlgorithm, defaultOptions } from '../js/algorithms/index.js';
import { buildPreset } from '../js/presets.js';
import { Graph } from '../js/graph.js';
import { InputError } from '../js/util.js';
import {
  randomGraph,
  randomBipartite,
  floydWarshall,
  hopDistances,
  reachable,
  componentCount,
  bruteForceBridges,
  bruteForceArticulationPoints,
  hasDirectedCycle,
  bruteForceMinCut,
  bruteForceMatchingSize,
  kuhnMatchingSize,
  msfWeight,
  bruteForceCoreNumbers,
  referenceModularity,
  referencePageRank,
  pathWeight,
  canonicalPartition,
  outNeighbours,
  weight,
} from './_reference.mjs';

const SEEDS = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12];
const close = (a, b, eps = 1e-9) => Math.abs(a - b) <= eps * Math.max(1, Math.abs(a), Math.abs(b));

function run(id, g, { source = null, target = null, options = {} } = {}) {
  const algo = getAlgorithm(id);
  assert.ok(algo, `algorithm ${id} exists`);
  return algo.run(g, { source, target, options: { ...defaultOptions(algo), ...options } });
}

function preset(id, params) {
  return buildPreset(id, params);
}

const sortPairs = (pairs) => pairs.map(([a, b]) => [Math.min(a, b), Math.max(a, b)]).sort((x, y) => x[0] - y[0] || x[1] - y[1]);

function assertPartition(g, parts, what) {
  const seen = parts.flat();
  assert.equal(seen.length, g.order, `${what}: every node appears exactly once`);
  assert.deepEqual(new Set(seen), new Set(g.nodeIds()), `${what}: covers all nodes`);
}

// ---------------------------------------------------------------------------

describe('traversal', () => {
  test('BFS distances are hop counts and the parent tree is consistent', () => {
    const cases = [preset('petersen'), preset('karate'), preset('scc')].map((p) => [p.graph, p.source ?? p.graph.nodeIds()[0]]);
    for (const seed of SEEDS) cases.push([randomGraph({ n: 10, p: 0.2, seed, directed: seed % 2 === 0 }), 0]);
    for (const [g, s] of cases) {
      const { result } = run('bfs', g, { source: s });
      const ref = hopDistances(g, s);
      for (const v of g.nodeIds()) {
        assert.equal(result.dist[v], ref.has(v) ? ref.get(v) : Infinity, `dist[${v}]`);
        if (v !== s && ref.has(v)) {
          const p = result.parent[v];
          assert.ok(g.hasEdge(p, v), `parent edge ${p}->${v}`);
          assert.equal(result.dist[p] + 1, result.dist[v]);
        }
      }
      assert.deepEqual(new Set(result.order), new Set(ref.keys()), 'visit order covers the reachable set');
      for (let i = 1; i < result.order.length; i++) assert.ok(result.dist[result.order[i - 1]] <= result.dist[result.order[i]], 'BFS order is by layer');
    }
  });

  test('DFS times nest properly and edges are classified consistently', () => {
    const cases = [preset('scc').graph, preset('dag').graph, preset('petersen').graph];
    for (const seed of SEEDS) cases.push(randomGraph({ n: 9, p: 0.25, seed, directed: seed % 3 !== 0 }));
    for (const g of cases) {
      const s = g.nodeIds()[0];
      const { result } = run('dfs', g, { source: s });
      const { d, f, parent, classification } = result;
      const times = g.nodeIds().flatMap((v) => [d[v], f[v]]).sort((a, b) => a - b);
      assert.deepEqual(times, Array.from({ length: 2 * g.order }, (_, i) => i + 1), 'times are 1..2n, each used once');
      for (const v of g.nodeIds()) {
        assert.ok(d[v] < f[v]);
        if (parent[v] !== undefined && parent[v] !== null) {
          const u = parent[v];
          assert.ok(d[u] < d[v] && f[v] < f[u], `parenthesis: ${v} inside ${u}`);
        }
      }
      const counts = { tree: 0, back: 0, forward: 0, cross: 0 };
      for (const e of g.edges.values()) {
        const key = g.key(e.u, e.v);
        const kind = classification[key];
        assert.ok(kind in counts, `edge ${key} classified`);
        counts[kind]++;
        if (!g.directed) {
          assert.ok(kind === 'tree' || kind === 'back', 'undirected DFS has only tree and back edges');
          const [a, b] = d[e.u] < d[e.v] ? [e.u, e.v] : [e.v, e.u];
          assert.ok(f[b] < f[a], 'undirected edges join ancestor and descendant');
          if (kind === 'tree') assert.equal(parent[b], a);
          continue;
        }
        const { u, v } = e;
        if (kind === 'tree') assert.equal(parent[v], u);
        if (kind === 'back') assert.ok(d[v] <= d[u] && f[u] <= f[v], 'back edge goes to an ancestor');
        if (kind === 'forward') assert.ok(d[u] < d[v] && f[v] < f[u] && parent[v] !== u, 'forward edge goes to a non-child descendant');
        if (kind === 'cross') assert.ok(f[v] < d[u], 'cross edge goes to a finished, unrelated node');
      }
      assert.equal(counts.tree, g.order - (g.directed ? g.nodeIds().filter((v) => parent[v] === undefined || parent[v] === null).length : componentCount(g)));
      if (g.directed) assert.equal(counts.back > 0, hasDirectedCycle(g), 'back edges exist iff the digraph is cyclic');
    }
  });
});

// ---------------------------------------------------------------------------

describe('shortest paths', () => {
  const weightedCases = () => {
    const cases = [];
    for (const id of ['road', 'grid', 'weighted']) {
      const p = preset(id);
      cases.push({ g: p.graph, s: p.source ?? p.graph.nodeIds()[0], t: p.target ?? p.graph.nodeIds().at(-1) });
    }
    for (const seed of SEEDS) {
      const g = randomGraph({ n: 10, p: 0.3, seed, directed: seed % 2 === 1, maxW: 12 });
      cases.push({ g, s: 0, t: 9 });
    }
    return cases;
  };

  test('known preset distances', () => {
    const road = preset('road');
    assert.equal(run('dijkstra', road.graph, { source: road.source, target: road.target }).result.dist[road.target], 47);
    const grid = preset('grid');
    assert.equal(run('astar', grid.graph, { source: grid.source, target: grid.target }).result.dist, 13);
  });

  test('Dijkstra, A* and bidirectional Dijkstra agree with Floyd–Warshall', () => {
    for (const { g, s, t } of weightedCases()) {
      const fw = floydWarshall(g);
      const want = fw.get(s).get(t);

      const dj = run('dijkstra', g, { source: s, target: t }).result;
      for (const v of dj.settled) assert.equal(dj.dist[v], fw.get(s).get(v), `dijkstra settled dist[${v}]`);
      assert.equal(dj.reachedTarget, want < Infinity);
      const full = run('dijkstra', g, { source: s }).result;
      for (const v of g.nodeIds()) assert.equal(full.dist[v], fw.get(s).get(v), `dijkstra (no target) dist[${v}]`);
      assert.ok(dj.settled.length <= full.settled.length, 'early exit settles no more nodes');
      if (want < Infinity) {
        assert.equal(dj.path[0], s);
        assert.equal(dj.path.at(-1), t);
        assert.ok(close(pathWeight(g, dj.path), want), 'dijkstra path weight');
      } else assert.deepEqual(dj.path, []);

      const as = run('astar', g, { source: s, target: t }).result;
      const bd = run('bidijkstra', g, { source: s, target: t }).result;
      for (const [name, r] of [['A*', as], ['bidirectional', bd]]) {
        if (want === Infinity) {
          assert.equal(r.dist, null, `${name}: unreachable target`);
          assert.deepEqual(r.path, []);
        } else {
          assert.ok(close(r.dist, want), `${name}: dist ${r.dist} vs ${want}`);
          assert.equal(r.path[0], s);
          assert.equal(r.path.at(-1), t);
          assert.ok(close(pathWeight(g, r.path), want), `${name}: path weight`);
        }
      }
      assert.ok(as.expanded <= g.order, 'A* expands each node at most once');
    }
  });

  test('Bellman–Ford: distances, and negative cycles exactly when one is reachable', () => {
    const cases = [];
    for (const id of ['negative', 'negcycle', 'road']) {
      const p = preset(id);
      cases.push({ g: p.graph, s: p.source ?? p.graph.nodeIds()[0] });
    }
    for (const seed of SEEDS) cases.push({ g: randomGraph({ n: 8, p: 0.3, seed, directed: true, minW: -3, maxW: 9 }), s: 0 });
    for (const seed of SEEDS.slice(0, 4)) cases.push({ g: randomGraph({ n: 8, p: 0.3, seed, directed: false, minW: 1, maxW: 9 }), s: 0 });

    let sawCycle = 0;
    for (const { g, s } of cases) {
      const fw = floydWarshall(g);
      const reach = reachable(g, s);
      const expectCycle = [...reach].some((v) => fw.get(v).get(v) < 0);
      const r = run('bellmanFord', g, { source: s }).result;
      assert.equal(r.negativeCycle !== null, expectCycle, 'negative cycle detection');
      if (expectCycle) {
        sawCycle++;
        const cyc = r.negativeCycle;
        const closedWeight = (order) => {
          let total = 0;
          for (let i = 0; i < order.length; i++) {
            const e = g.getEdge(order[i], order[(i + 1) % order.length]);
            if (!e) return NaN;
            total += weight(g, e);
          }
          return total;
        };
        const w = [closedWeight(cyc), closedWeight(cyc.slice().reverse())].filter((x) => !Number.isNaN(x));
        assert.ok(w.length > 0, `reported cycle ${cyc} is a cycle of the graph`);
        assert.ok(Math.min(...w) < 0, 'reported cycle has negative weight');
      } else {
        for (const v of g.nodeIds()) assert.equal(r.dist[v], fw.get(s).get(v), `bellman-ford dist[${v}]`);
      }
    }
    assert.ok(sawCycle >= 2, 'the test data exercises negative cycles');
  });

  test('non-negative algorithms reject negative weights', () => {
    const g = preset('negative').graph;
    const s = g.nodeIds()[0];
    for (const id of ['dijkstra', 'astar', 'bidijkstra']) {
      assert.throws(() => run(id, g, { source: s, target: g.nodeIds().at(-1) }), InputError, id);
    }
  });
});

// ---------------------------------------------------------------------------

describe('minimum spanning trees', () => {
  test('weighted preset has MST weight 37 for Prim, Kruskal and Borůvka', () => {
    const g = preset('weighted').graph;
    for (const id of ['prim', 'kruskal', 'boruvka']) assert.equal(run(id, g, { source: g.nodeIds()[0] }).result.weight, 37, id);
  });

  test('spanning forest weight matches a reference Kruskal (ties, negatives, disconnected)', () => {
    const cases = [preset('road').graph, preset('karate').graph, preset('grid').graph];
    for (const seed of SEEDS) cases.push(randomGraph({ n: 11, p: 0.25, seed, minW: seed % 2 ? -4 : 1, maxW: seed % 3 ? 3 : 15 }));
    for (const g of cases) {
      const ref = msfWeight(g);
      for (const id of ['prim', 'kruskal', 'boruvka']) {
        const r = run(id, g, { source: g.nodeIds()[0] }).result;
        assert.ok(close(r.weight, ref.weight), `${id}: ${r.weight} vs ${ref.weight}`);
        assert.equal(r.edges.length, ref.edges, `${id}: edge count`);
        let sum = 0;
        for (const [u, v, w] of r.edges) {
          assert.ok(g.hasEdge(u, v), `${id}: ${u}-${v} is an edge`);
          sum += w;
        }
        assert.ok(close(sum, r.weight), `${id}: weight is the sum of its edges`);
        const forest = new Graph();
        for (const id2 of g.nodeIds()) forest.addNode({ id: id2 });
        for (const [u, v] of r.edges) forest.addEdge(u, v);
        assert.equal(componentCount(forest), componentCount(g), `${id}: spans every component without cycles`);
      }
    }
  });

  test('MST algorithms require an undirected graph', () => {
    for (const id of ['prim', 'kruskal', 'boruvka']) assert.throws(() => run(id, preset('dag').graph), InputError);
  });
});

// ---------------------------------------------------------------------------

describe('ordering and connectivity', () => {
  test('Kahn produces a topological order, or reports the cycle', () => {
    const cases = [preset('dag').graph, preset('scc').graph, preset('flow').graph, preset('randomDag', { n: 15, seed: 4 }).graph];
    for (const seed of SEEDS) cases.push(randomGraph({ n: 9, p: 0.15, seed, directed: true }));
    let cyclic = 0;
    let acyclic = 0;
    for (const g of cases) {
      const r = run('kahn', g).result;
      const expectCyclic = hasDirectedCycle(g);
      assert.equal(r.cyclic, expectCyclic);
      const pos = new Map(r.order.map((v, i) => [v, i]));
      assert.equal(pos.size, r.order.length, 'no repeats');
      for (const e of g.edges.values()) if (pos.has(e.v)) assert.ok(pos.has(e.u) && pos.get(e.u) < pos.get(e.v), `${e.u} before ${e.v}`);
      if (expectCyclic) {
        cyclic++;
        assert.ok(r.remaining.length > 0);
        assert.deepEqual(new Set([...r.order, ...r.remaining]), new Set(g.nodeIds()));
      } else {
        acyclic++;
        assert.equal(r.order.length, g.order);
      }
    }
    assert.ok(cyclic > 0 && acyclic > 0);
    assert.throws(() => run('kahn', preset('petersen').graph), InputError);
  });

  test('Tarjan SCCs equal the mutual-reachability classes', () => {
    const scc = run('tarjan', preset('scc').graph).result.sccs;
    assert.equal(scc.length, 4);
    const cases = [preset('scc').graph, preset('dag').graph, preset('web').graph];
    for (const seed of SEEDS) cases.push(randomGraph({ n: 10, p: 0.15, seed, directed: true }));
    for (const g of cases) {
      const reach = new Map(g.nodeIds().map((v) => [v, reachable(g, v)]));
      const ref = [];
      const done = new Set();
      for (const v of g.nodeIds()) {
        if (done.has(v)) continue;
        const cls = g.nodeIds().filter((w) => reach.get(v).has(w) && reach.get(w).has(v));
        cls.forEach((w) => done.add(w));
        ref.push(cls);
      }
      const { sccs } = run('tarjan', g).result;
      assertPartition(g, sccs, 'tarjan');
      assert.deepEqual(canonicalPartition(sccs), canonicalPartition(ref));
    }
  });

  test('bridges and articulation points match brute-force removal', () => {
    const cases = [preset('bridges').graph, preset('karate').graph, preset('petersen').graph, preset('grid').graph];
    for (const seed of SEEDS) cases.push(randomGraph({ n: 11, p: 0.18, seed, weighted: false }));
    for (const g of cases) {
      const r = run('bridges', g).result;
      assert.deepEqual(sortPairs(r.bridges), bruteForceBridges(g));
      assert.deepEqual(r.articulationPoints.slice().sort((a, b) => a - b), bruteForceArticulationPoints(g));
    }
  });
});

// ---------------------------------------------------------------------------

describe('flows and matching', () => {
  const flowCases = () => {
    const p = preset('flow');
    const cases = [{ g: p.graph, s: p.source, t: p.target }];
    for (const seed of SEEDS) cases.push({ g: randomGraph({ n: 8, p: 0.35, seed, directed: true, minW: 1, maxW: 9 }), s: 0, t: 7 });
    return cases;
  };

  for (const id of ['edmondsKarp', 'dinic']) {
    test(`${id}: max-flow value equals the brute-force min cut, flow is feasible`, () => {
      assert.equal(run(id, preset('flow').graph, { source: 0, target: 5 }).result.value, 23);
      for (const { g, s, t } of flowCases()) {
        const r = run(id, g, { source: s, target: t }).result;
        const minCut = bruteForceMinCut(g, s, t);
        assert.equal(r.value, minCut, `value ${r.value} vs min cut ${minCut}`);
        assert.equal(r.cutCapacity, r.value, 'reported cut capacity equals the flow value');
        const S = new Set(r.cut);
        assert.ok(S.has(s) && !S.has(t), 'cut separates s and t');
        let cap = 0;
        for (const e of g.edges.values()) if (S.has(e.u) && !S.has(e.v)) cap += weight(g, e);
        assert.equal(cap, r.value, 'reported S side is a minimum cut');
        const net = new Map(g.nodeIds().map((v) => [v, 0]));
        assert.equal(r.flow.length, g.size);
        for (const { u, v, flow, cap: c } of r.flow) {
          assert.equal(c, weight(g, g.getEdge(u, v)));
          assert.ok(flow >= 0 && flow <= c, `0 ≤ f(${u},${v}) ≤ c`);
          net.set(u, net.get(u) - flow);
          net.set(v, net.get(v) + flow);
        }
        for (const v of g.nodeIds()) {
          const expected = v === s ? -r.value : v === t ? r.value : 0;
          assert.ok(Math.abs(net.get(v) - expected) < 1e-9, `net flow into ${v} is ${expected}`);
        }
      }
    });
  }

  test('flow algorithms require a directed graph and distinct terminals', () => {
    for (const id of ['edmondsKarp', 'dinic']) {
      assert.throws(() => run(id, preset('petersen').graph, { source: 0, target: 1 }), InputError);
      assert.throws(() => run(id, preset('flow').graph, { source: 0, target: 0 }), InputError);
    }
  });

  test('Hopcroft–Karp finds a maximum matching', () => {
    assert.equal(run('hopcroftKarp', preset('bipartite').graph).result.size, 6);
    const cases = [preset('bipartite').graph, preset('k33').graph, preset('crown').graph, preset('grid').graph];
    for (const seed of SEEDS) cases.push(randomBipartite({ a: 3 + (seed % 4), b: 4 + (seed % 3), p: 0.35, seed }));
    for (const g of cases) {
      const r = run('hopcroftKarp', g).result;
      const used = new Set();
      const left = new Set(r.left);
      for (const [l, rr] of r.matching) {
        assert.ok(g.hasEdge(l, rr), `${l}-${rr} is an edge`);
        assert.ok(left.has(l) && !left.has(rr), 'pairs are (left, right)');
        assert.ok(!used.has(l) && !used.has(rr), 'vertex-disjoint');
        used.add(l);
        used.add(rr);
      }
      assert.equal(r.size, r.matching.length);
      const side = new Set(r.left);
      for (const e of g.edges.values()) assert.notEqual(side.has(e.u), side.has(e.v), 'left/right is a bipartition');
      assert.equal(r.size, kuhnMatchingSize(g, r.left), 'size equals an augmenting-path reference');
      if (g.size <= 20) assert.equal(r.size, bruteForceMatchingSize(g), 'size equals exhaustive search');
    }
    assert.throws(() => run('hopcroftKarp', preset('petersen').graph), InputError, 'odd cycles are rejected');
  });
});

// ---------------------------------------------------------------------------

describe('colouring and cores', () => {
  const proper = (g, color) => {
    for (const v of g.nodeIds()) assert.ok(Number.isInteger(color[v]) && color[v] >= 0, `node ${v} coloured`);
    for (const e of g.edges.values()) assert.notEqual(color[e.u], color[e.v], `edge ${e.u}-${e.v} is properly coloured`);
  };

  test('crown graph: greedy (largest first) needs 4 colours, DSatur 2', () => {
    const g = preset('crown').graph;
    assert.equal(run('greedyColor', g).result.colors, 4);
    assert.equal(run('dsatur', g).result.colors, 2);
  });

  test('every strategy produces a proper colouring within the usual bounds', () => {
    const cases = [preset('petersen').graph, preset('karate').graph, preset('k5').graph, preset('crown').graph, preset('grid').graph];
    for (const seed of SEEDS) cases.push(randomGraph({ n: 12, p: 0.3, seed, weighted: false }));
    for (const g of cases) {
      const maxDeg = Math.max(0, ...g.nodeIds().map((v) => g.degree(v)));
      const kmax = Math.max(0, ...Object.values(bruteForceCoreNumbers(g)));
      for (const order of ['largest_first', 'smallest_last', 'sequential']) {
        const r = run('greedyColor', g, { options: { order } }).result;
        proper(g, r.color);
        assert.equal(r.colors, new Set(Object.values(r.color)).size);
        assert.ok(r.colors <= maxDeg + 1, `${order}: at most Δ + 1 colours`);
        if (order === 'smallest_last') assert.ok(r.colors <= kmax + 1, 'smallest-last uses at most degeneracy + 1 colours');
      }
      const ds = run('dsatur', g).result;
      proper(g, ds.color);
      assert.equal(ds.colors, new Set(Object.values(ds.color)).size);
      assert.ok(ds.colors <= maxDeg + 1);
    }
    assert.equal(run('dsatur', preset('k5').graph).result.colors, 5);
  });

  test('DSatur is optimal on bipartite graphs', () => {
    for (const seed of SEEDS) {
      const g = randomBipartite({ a: 5, b: 5, p: 0.4, seed });
      const r = run('dsatur', g).result;
      proper(g, r.color);
      assert.ok(r.colors <= (g.size ? 2 : 1));
    }
  });

  test('core numbers match the peeling definition', () => {
    const cases = [preset('karate').graph, preset('petersen').graph, preset('cliques').graph];
    for (const seed of SEEDS) cases.push(randomGraph({ n: 14, p: 0.25, seed, weighted: false }));
    for (const g of cases) {
      const ref = bruteForceCoreNumbers(g);
      const r = run('kcore', g).result;
      for (const v of g.nodeIds()) assert.equal(r.core[v], ref[v], `core[${v}]`);
      assert.equal(r.kmax, Math.max(0, ...Object.values(ref)));
    }
    assert.equal(run('kcore', preset('karate').graph).result.kmax, 4);
  });
});

// ---------------------------------------------------------------------------

describe('centrality and communities', () => {
  test('PageRank sums to 1 and matches a reference power iteration', () => {
    const cases = [preset('web').graph, preset('karate').graph, preset('dag').graph];
    for (const seed of SEEDS) cases.push(randomGraph({ n: 10, p: 0.2, seed, directed: seed % 2 === 0 }));
    for (const g of cases) {
      for (const alpha of [0.85, 0.5]) {
        const r = run('pagerank', g, { options: { alpha } }).result;
        const ref = referencePageRank(g, alpha);
        const total = g.nodeIds().reduce((acc, v) => acc + r.pr[v], 0);
        assert.ok(Math.abs(total - 1) < 1e-9, `sum = ${total}`);
        for (const v of g.nodeIds()) assert.ok(Math.abs(r.pr[v] - ref[v]) < 1e-5, `pr[${v}] ${r.pr[v]} vs ${ref[v]}`);
        assert.equal(r.deltas.length, r.iterations);
      }
    }
    const cycle = new Graph({ directed: true });
    for (let i = 0; i < 5; i++) cycle.addNode({ id: i });
    for (let i = 0; i < 5; i++) cycle.addEdge(i, (i + 1) % 5);
    const pr = run('pagerank', cycle).result.pr;
    for (let i = 0; i < 5; i++) assert.ok(Math.abs(pr[i] - 0.2) < 1e-9, 'a directed cycle has uniform PageRank');
  });

  test('label propagation returns a stable partition with the right modularity', () => {
    const cases = [preset('cliques').graph, preset('karate').graph];
    for (const seed of SEEDS) cases.push(randomGraph({ n: 14, p: 0.25, seed, weighted: false }));
    for (const g of cases) {
      const r = run('labelPropagation', g).result;
      assertPartition(g, r.communities, 'label propagation');
      for (const c of r.communities) for (const v of c) assert.equal(r.label[v], r.label[c[0]], 'labels agree within a community');
      assert.ok(close(r.modularity, referenceModularity(g, r.communities), 1e-9));
      if (r.rounds < 100) {
        const adj = outNeighbours(g);
        for (const v of g.nodeIds()) {
          if (!adj.get(v).length) continue;
          const counts = new Map();
          for (const w of adj.get(v)) counts.set(r.label[w], (counts.get(r.label[w]) || 0) + 1);
          const best = Math.max(...counts.values());
          assert.equal(counts.get(r.label[v]), best, `node ${v} carries a most frequent neighbour label`);
        }
      }
      const again = run('labelPropagation', g).result;
      assert.deepEqual(again.label, r.label, 'deterministic for a fixed seed');
    }
    assert.equal(run('labelPropagation', preset('cliques').graph).result.communities.length >= 2, true);
  });

  test('Louvain: modularity is reported correctly and beats the single community', () => {
    const karate = run('louvain', preset('karate').graph).result;
    assert.ok(karate.modularity > 0.41 && karate.modularity < 0.4199, `karate Q = ${karate.modularity}`);
    const cases = [preset('karate').graph, preset('cliques').graph, preset('road').graph];
    for (const seed of SEEDS) cases.push(randomGraph({ n: 16, p: 0.2, seed, weighted: seed % 2 === 0, minW: 1, maxW: 5 }));
    for (const g of cases) {
      for (const resolution of [1, 0.5, 2]) {
        const r = run('louvain', g, { options: { resolution } }).result;
        assertPartition(g, r.communities, 'louvain');
        for (const c of r.communities) for (const v of c) assert.equal(r.label[v], r.label[c[0]]);
        assert.ok(close(r.modularity, referenceModularity(g, r.communities, resolution), 1e-9), 'reported Q matches an independent computation');
        assert.ok(r.modularity >= referenceModularity(g, [g.nodeIds()], resolution) - 1e-12, 'at least as good as one community');
        assert.ok(r.modularity >= referenceModularity(g, g.nodeIds().map((v) => [v]), resolution) - 1e-12, 'at least as good as singletons');
      }
    }
  });

  test('community algorithms reject directed graphs', () => {
    for (const id of ['labelPropagation', 'louvain', 'kcore', 'greedyColor', 'dsatur', 'bridges']) assert.throws(() => run(id, preset('dag').graph), InputError, id);
  });
});
