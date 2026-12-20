// Graph model, JSON serialisation and share-link encoding.

import { test, describe } from 'node:test';
import assert from 'node:assert/strict';

import { Graph, encodeGraph, decodeGraph, encodeState, decodeState, SHARE_LIMITS } from '../js/graph.js';
import { randomGraph } from './_reference.mjs';

function sample({ directed = false, weighted = true } = {}) {
  const g = new Graph({ directed, weighted });
  g.addNode({ id: 0, x: 10, y: 20, label: 'Tōkyō "駅"' });
  g.addNode({ id: 3, x: 100.4, y: -5 });
  g.addNode({ id: 7, x: 50, y: 60, label: 'h' });
  g.addNode({ id: 9 });
  g.addEdge(0, 3, 2.5);
  g.addEdge(7, 3, -1);
  g.addEdge(0, 7, 4);
  return g;
}

const b64url = (obj) => Buffer.from(JSON.stringify(obj)).toString('base64url');

describe('Graph model', () => {
  test('simple-graph invariants: no self-loops, unknown nodes or parallel edges', () => {
    const g = sample();
    assert.equal(g.addEdge(3, 3), null);
    assert.equal(g.addEdge(0, 42), null);
    assert.equal(g.addEdge(3, 0, 8), '0-3', 'undirected keys are min-max');
    assert.equal(g.size, 3, 'updating an edge does not duplicate it');
    assert.equal(g.getEdge(0, 3).w, 8);
    assert.throws(() => g.addNode({ id: 3 }), /duplicate/);
    assert.throws(() => g.addNode({ id: -1 }), /invalid node id/);
    assert.equal(g.addNode(), 10, 'new ids continue after the largest id');
    assert.ok(g.removeNode(3));
    assert.equal(g.size, 1, 'removing a node removes its edges');
  });

  test('weights are ignored (treated as 1) on unweighted graphs', () => {
    const g = sample({ weighted: false });
    assert.ok(g.arcs().every((a) => a.w === 1));
    g.weighted = true;
    assert.equal(g.weightOf(g.getEdge(0, 3)), 2.5);
  });

  test('adjacency lists both orientations of undirected edges, in id order', () => {
    const g = sample();
    assert.deepEqual(g.adjacency().get(3).map((x) => x.v), [0, 7]);
    const d = sample({ directed: true });
    assert.deepEqual(d.adjacency().get(3).map((x) => x.v), []);
    assert.deepEqual(d.reverseAdjacency().get(3).map((x) => x.v), [0, 7]);
    assert.equal(d.degree(3), 2);
  });

  test('setDirected orients by id and merges antiparallel arcs keeping the smaller weight', () => {
    const g = sample();
    g.setDirected(true);
    assert.ok(g.hasEdge(3, 7) && !g.hasEdge(7, 3), 'lower id → higher id');
    g.addEdge(7, 3, 0.5);
    g.addEdge(3, 0, 9);
    assert.equal(g.size, 5);
    g.setDirected(false);
    assert.equal(g.size, 3);
    assert.equal(g.getEdge(3, 7).w, -1);
    assert.equal(g.getEdge(0, 3).w, 2.5);
  });

  test('toJSON / fromJSON / clone round-trip', () => {
    for (const g of [sample(), sample({ directed: true }), randomGraph({ n: 30, p: 0.2, seed: 4, directed: true })]) {
      const copy = Graph.fromJSON(JSON.parse(JSON.stringify(g.toJSON())));
      assert.deepEqual(copy.toJSON(), g.toJSON());
      const c = g.clone();
      c.moveNode(c.nodeIds()[0], -999, -999);
      assert.notDeepEqual(c.toJSON(), g.toJSON(), 'clones are independent');
    }
    assert.throws(() => Graph.fromJSON({ nodes: [{ id: 0 }], edges: [{ u: 0, v: 1 }] }), /unknown node/);
    assert.throws(() => Graph.fromJSON({ nodes: [{ id: 0 }, { id: 1 }], edges: [{ u: 1, v: 1 }] }), /invalid edge/);
    assert.throws(() => Graph.fromJSON(null));
  });
});

describe('share links', () => {
  test('encodeGraph / decodeGraph round-trip (unicode labels, rounded positions)', () => {
    const g = sample({ directed: true });
    const s = encodeGraph(g);
    assert.match(s, /^[A-Za-z0-9_-]+$/, 'URL-safe');
    const back = decodeGraph(s);
    assert.equal(back.directed, true);
    assert.equal(back.weighted, true);
    assert.equal(back.label(0), 'Tōkyō "駅"');
    assert.equal(back.node(3).x, 100);
    assert.deepEqual(back.edgeList(), g.edgeList());
    assert.deepEqual(back.nodeIds(), g.nodeIds());
  });

  test('decodeGraph rejects malformed or oversized input', () => {
    assert.throws(() => decodeGraph('%%%'));
    assert.throws(() => decodeGraph(b64url([1, 2])), /invalid graph encoding/);
    assert.throws(() => decodeGraph(b64url({ n: [[-1, 0, 0]], e: [] })), /invalid node id/);
    assert.throws(() => decodeGraph(b64url({ n: [[1.5, 0, 0]], e: [] })), /invalid node id/);
    assert.throws(() => decodeGraph(b64url({ n: [[0, 0, 0]], e: [5] })), /invalid edge/);
    const many = Array.from({ length: SHARE_LIMITS.nodes + 1 }, (_, i) => [i, 0, 0]);
    assert.throws(() => decodeGraph(b64url({ n: many, e: [] })), /too large/);
    const g = decodeGraph(b64url({ n: [[0, 0, 0, 'x'.repeat(100)], [1, 'a', null]], e: [[0, 1, 'oops']] }));
    assert.equal(g.label(0).length, SHARE_LIMITS.label, 'labels are truncated');
    assert.deepEqual([g.node(1).x, g.node(1).y], [0, 0], 'non-numeric positions become 0');
    assert.equal(g.getEdge(0, 1).w, 1, 'non-numeric weights become 1');
  });

  test('encodeState / decodeState round-trip', () => {
    const g = sample();
    const hash = encodeState({ graph: g, algo: 'dijkstra', source: 0, target: 7, options: { order: 'smallest_last', x: 1.5 }, lang: 'ja' });
    const st = decodeState(`#${hash}`);
    assert.equal(st.algo, 'dijkstra');
    assert.deepEqual(st.graph.toJSON(), decodeGraph(encodeGraph(g)).toJSON());
    assert.equal(st.source, 0);
    assert.equal(st.target, 7);
    assert.deepEqual(st.options, { order: 'smallest_last', x: 1.5 });
    assert.equal(st.lang, 'ja');
  });

  test('presets are shared by id and parameters instead of the full graph', () => {
    const hash = encodeState({ graph: sample(), preset: 'gnp', presetParams: { n: 20, p: 0.3, seed: 7, bad: 'x' }, algo: 'bfs' });
    const p = new URLSearchParams(hash);
    assert.equal(p.has('g'), false);
    const st = decodeState(hash);
    assert.equal(st.preset, 'gnp');
    assert.deepEqual(st.presetParams, { n: 20, p: 0.3, seed: 7 });
    assert.equal(st.graph, undefined);
  });

  test('decodeState ignores malformed parts', () => {
    const st = decodeState('a=bfs&g=!!!&s=1.5&t=x&o=bm90IGpzb24&l=fr&pp=n:abc,seed:3,:4');
    assert.equal(st.algo, 'bfs');
    assert.equal(st.graphError, true);
    assert.equal(st.graph, undefined);
    assert.equal(st.source, undefined);
    assert.equal(st.target, undefined);
    assert.equal(st.options, undefined);
    assert.equal(st.lang, 'en');
    assert.deepEqual(decodeState('o=' + b64url([1, 2])).options, undefined, 'options must be an object');
    assert.deepEqual(decodeState(''), { source: undefined, target: undefined });
    assert.deepEqual(decodeState('p=gnp&pp=n:abc,seed:3,:4').presetParams, { seed: 3 });
  });
});
