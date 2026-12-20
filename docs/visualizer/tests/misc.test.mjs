// Layouts, presets, the timeline player, the heap and the frame recorder.

import { test, describe } from 'node:test';
import assert from 'node:assert/strict';

import { Graph } from '../js/graph.js';
import { W, H, LAYOUTS, computeLayout, alignPrincipalAxis, layeredLayout, bipartiteLayout, forceLayout } from '../js/layout.js';
import { PRESETS, buildPreset, getPreset } from '../js/presets.js';
import { Player, MIN_SPEED, MAX_SPEED } from '../js/player.js';
import { MinHeap } from '../js/heap.js';
import { Recorder, PQ_VIEW, dsPQ } from '../js/frames.js';
import { M } from '../js/util.js';
import { randomGraph, randomBipartite, componentCount, hasDirectedCycle } from './_reference.mjs';
import { mulberry32 } from '../js/rng.js';

const inBox = (pos) => [...pos.values()].every((p) => Number.isFinite(p.x) && Number.isFinite(p.y) && p.x >= 0 && p.x <= W && p.y >= 0 && p.y <= H);

describe('layouts', () => {
  const graphs = [
    new Graph(),
    (() => {
      const g = new Graph();
      g.addNode({ id: 4 });
      return g;
    })(),
    randomGraph({ n: 25, p: 0.15, seed: 3 }),
    randomGraph({ n: 18, p: 0.2, seed: 5, directed: true }),
    randomBipartite({ a: 5, b: 7, p: 0.4, seed: 2 }),
  ];

  for (const name of Object.keys(LAYOUTS)) {
    test(`${name}: deterministic, finite and inside the canvas`, () => {
      for (const g of graphs) {
        const a = computeLayout(name, g, { seed: 9 });
        const b = computeLayout(name, g, { seed: 9 });
        assert.deepEqual([...a.keys()].sort((x, y) => x - y), g.nodeIds());
        assert.deepEqual([...a.entries()], [...b.entries()]);
        assert.ok(inBox(a), `${name} keeps nodes inside ${W}×${H}`);
      }
    });
  }

  test('layouts do not mutate the graph', () => {
    const g = randomGraph({ n: 12, p: 0.3, seed: 8 });
    const before = JSON.stringify(g.toJSON());
    for (const name of Object.keys(LAYOUTS)) computeLayout(name, g);
    assert.equal(JSON.stringify(g.toJSON()), before);
  });

  test('force layout separates nodes', () => {
    const g = randomGraph({ n: 30, p: 0.1, seed: 1 });
    const pos = [...forceLayout(g, { seed: 2 }).values()];
    let min = Infinity;
    for (let i = 0; i < pos.length; i++) for (let j = i + 1; j < pos.length; j++) min = Math.min(min, Math.hypot(pos[i].x - pos[j].x, pos[i].y - pos[j].y));
    assert.ok(min > 5, `closest pair ${min.toFixed(1)}px apart`);
  });

  test('layered layout puts every arc of a DAG left to right', () => {
    const { graph } = buildPreset('randomDag', { n: 20, seed: 4 });
    const pos = layeredLayout(graph);
    for (const e of graph.edgeList()) assert.ok(pos.get(e.u).x < pos.get(e.v).x, `${e.u}→${e.v}`);
  });

  test('bipartite layout uses two columns, one per side', () => {
    const g = randomBipartite({ a: 4, b: 6, p: 0.5, seed: 1 });
    const pos = bipartiteLayout(g);
    const xs = new Set([...pos.values()].map((p) => Math.round(p.x)));
    assert.equal(xs.size, 2);
    for (const e of g.edgeList()) assert.notEqual(Math.round(pos.get(e.u).x), Math.round(pos.get(e.v).x));
  });

  test('alignPrincipalAxis turns a vertical spread horizontal and preserves distances', () => {
    const rand = mulberry32(3);
    const pos = new Map(Array.from({ length: 20 }, (_, i) => [i, { x: 400 + rand() * 20, y: i * 30 }]));
    const out = alignPrincipalAxis(pos, true);
    const spread = (m, k) => Math.max(...[...m.values()].map((p) => p[k])) - Math.min(...[...m.values()].map((p) => p[k]));
    assert.ok(spread(out, 'x') > spread(out, 'y'));
    const d = (m, a, b) => Math.hypot(m.get(a).x - m.get(b).x, m.get(a).y - m.get(b).y);
    for (const [a, b] of [[0, 19], [3, 7], [5, 6]]) assert.ok(Math.abs(d(out, a, b) - d(pos, a, b)) < 1e-9, 'rigid rotation');
    const vertical = alignPrincipalAxis(out, false);
    assert.ok(spread(vertical, 'y') > spread(vertical, 'x'));
  });
});

describe('presets', () => {
  test('every preset builds a valid graph with optional source/target nodes', () => {
    for (const p of PRESETS) {
      assert.equal(getPreset(p.id), p);
      assert.ok(p.name.en && p.name.ja, `${p.id}: bilingual name`);
      const { graph, source, target } = buildPreset(p.id);
      assert.ok(graph instanceof Graph);
      for (const id of graph.nodeIds()) {
        const n = graph.node(id);
        assert.ok(Number.isFinite(n.x) && Number.isFinite(n.y), `${p.id}: node ${id} position`);
      }
      if (source !== null) assert.ok(graph.hasNode(source), `${p.id}: source`);
      if (target !== null) assert.ok(graph.hasNode(target), `${p.id}: target`);
      assert.deepEqual(buildPreset(p.id).graph.toJSON(), graph.toJSON(), `${p.id}: deterministic`);
    }
    assert.throws(() => buildPreset('nope'), /unknown preset/);
  });

  test('well-known presets have the expected size', () => {
    const size = (id) => {
      const { graph } = buildPreset(id);
      return [graph.order, graph.size];
    };
    assert.deepEqual(size('karate'), [34, 78]);
    assert.deepEqual(size('petersen'), [10, 15]);
    assert.deepEqual(size('k5'), [5, 10]);
    assert.deepEqual(size('k33'), [6, 9]);
    assert.equal(buildPreset('dag').graph.directed, true);
    assert.equal(hasDirectedCycle(buildPreset('dag').graph), false);
  });

  test('random presets honour their parameters and seed', () => {
    for (const id of ['gnp', 'randomWeighted', 'randomDag']) {
      const a = buildPreset(id, { n: 17, p: 0.3, seed: 5 });
      const b = buildPreset(id, { n: 17, p: 0.3, seed: 5 });
      const c = buildPreset(id, { n: 17, p: 0.3, seed: 6 });
      assert.equal(a.graph.order, 17, `${id}: n`);
      assert.deepEqual(a.graph.toJSON(), b.graph.toJSON(), `${id}: same seed, same graph`);
      assert.notDeepEqual(a.graph.toJSON(), c.graph.toJSON(), `${id}: other seed, other graph`);
      assert.equal(buildPreset(id, { n: 1e6 }).graph.order, getPreset(id).params.find((q) => q.key === 'n').max, `${id}: n is clamped`);
    }
    assert.equal(buildPreset('gnp', { n: 10, p: 1 }).graph.size, 45);
    assert.equal(buildPreset('gnp', { n: 10, p: 0 }).graph.size, 0);
    for (let seed = 0; seed < 5; seed++) {
      assert.equal(componentCount(buildPreset('randomWeighted', { n: 15, p: 0, seed }).graph), 1, 'randomWeighted is connected');
      assert.equal(hasDirectedCycle(buildPreset('randomDag', { n: 15, p: 0.5, seed }).graph), false, 'randomDag is acyclic');
    }
  });
});

describe('Player', () => {
  function fakeScheduler() {
    const s = {
      pending: new Map(),
      nextId: 1,
      last: null,
      set(fn, ms) {
        const id = s.nextId++;
        s.pending.set(id, fn);
        s.last = ms;
        return id;
      },
      clear(id) {
        s.pending.delete(id);
      },
      runAll() {
        let guard = 0;
        while (s.pending.size && guard++ < 1000) {
          const [id, fn] = s.pending.entries().next().value;
          s.pending.delete(id);
          fn();
        }
      },
    };
    return s;
  }

  test('stepping and seeking clamp to the timeline', () => {
    const seen = [];
    const p = new Player({ onChange: (i) => seen.push(i), scheduler: fakeScheduler() });
    p.load(5, 99);
    assert.equal(p.index, 4);
    p.first();
    p.prev();
    assert.equal(p.index, 0);
    p.next();
    p.next();
    p.seek(2.6);
    assert.equal(p.index, 3);
    p.seek(-4);
    assert.equal(p.index, 0);
    p.last();
    assert.ok(p.atEnd);
    assert.deepEqual(seen, [4, 0, 1, 2, 3, 0, 4], 'onChange fires once per real change');
    p.load(0);
    p.next();
    assert.equal(p.index, 0);
  });

  test('play runs to the end and stops; play at the end restarts', () => {
    const sched = fakeScheduler();
    const p = new Player({ scheduler: sched, speed: 4 });
    p.load(4);
    p.play();
    assert.equal(p.playing, true);
    assert.equal(sched.last, 250);
    sched.runAll();
    assert.equal(p.index, 3);
    assert.equal(p.playing, false);
    assert.equal(sched.pending.size, 0);
    p.play();
    assert.equal(p.index, 0, 'restarts from the beginning');
    p.toggle();
    assert.equal(p.playing, false);
    assert.equal(sched.pending.size, 0, 'pause cancels the timer');
    p.load(1);
    p.play();
    assert.equal(p.playing, false, 'nothing to play with a single frame');
  });

  test('speed is clamped and applied to the running timer', () => {
    const sched = fakeScheduler();
    const p = new Player({ scheduler: sched });
    p.setSpeed(1000);
    assert.equal(p.speed, MAX_SPEED);
    p.setSpeed(0);
    assert.equal(p.speed, MIN_SPEED);
    p.setSpeed('abc');
    assert.equal(p.speed, 2);
    p.load(10);
    p.play();
    p.setSpeed(10);
    assert.equal(sched.pending.size, 1, 'the old timer is replaced');
    assert.equal(sched.last, 100);
  });
});

describe('MinHeap', () => {
  test('pops in order and smallest(k) matches a full sort', () => {
    const rand = mulberry32(11);
    const h = new MinHeap((a, b) => a.key - b.key);
    const keys = Array.from({ length: 300 }, () => Math.floor(rand() * 50));
    keys.forEach((key, i) => h.push({ key, i }));
    for (const k of [0, 1, 7, PQ_VIEW, 299, 300, 500]) {
      assert.deepEqual(h.smallest(k).map((e) => e.key), h.sorted().slice(0, k).map((e) => e.key), `k = ${k}`);
    }
    assert.equal(h.size, 300, 'display helpers do not modify the heap');
    const out = [];
    while (h.size) out.push(h.pop().key);
    assert.deepEqual(out, keys.slice().sort((a, b) => a - b));
    assert.equal(h.pop(), undefined);
  });
});

describe('Recorder', () => {
  const g = (() => {
    const x = new Graph();
    for (let i = 0; i < 3; i++) x.addNode({ id: i });
    x.addEdge(0, 1);
    return x;
  })();

  test('unchanged visual maps are shared between consecutive frames', () => {
    const rec = new Recorder(g);
    rec.node(0, 'current').edge(0, 1, 'tree');
    rec.snap(0, M('a', 'あ'));
    rec.label(0, 5).node(0, 'current');
    rec.snap(0, M('b', 'い'));
    rec.edge(1, 0, null);
    rec.snap(0, M('c', 'う'));
    const { frames } = rec.finish({});
    assert.equal(frames[0].nodeStates, frames[1].nodeStates, 'no-op set keeps the shared copy');
    assert.notEqual(frames[0].nodeLabels, frames[1].nodeLabels);
    assert.deepEqual(frames[1].nodeLabels, { 0: '5' });
    assert.deepEqual(frames[2].edgeStates, {});
    assert.deepEqual(frames[1].edgeStates, { '0-1': 'tree' }, 'earlier frames are unaffected');
    assert.ok(Object.isFrozen(frames[2].edgeStates));
  });

  test('truncation keeps the newest step as the last frame', () => {
    const rec = new Recorder(g, { maxFrames: 3 });
    for (let i = 0; i < 6; i++) rec.node(i % 3, 'done').snap(i, M(`step ${i}`, `手順 ${i}`));
    assert.equal(rec.recording, false);
    const { frames, truncated } = rec.finish({ ok: true });
    assert.equal(truncated, true);
    assert.equal(frames.length, 3);
    assert.deepEqual(frames.map((f) => f.index), [0, 1, 2]);
    assert.equal(frames[2].line, 5);
    assert.equal(frames[2].msg.en, 'step 5');
    assert.deepEqual(frames[2].nodeStates, { 0: 'done', 1: 'done', 2: 'done' });
  });

  test('mapColor renumbers colours in every frame', () => {
    const rec = new Recorder(g);
    rec.color(0, 3).color(1, 7).snap(0, M('a', 'あ'));
    rec.color(2, 7).snap(0, M('b', 'い'));
    const { frames } = rec.finish({}, { mapColor: (c) => (c === 7 ? 0 : 1) });
    assert.deepEqual(frames[0].nodeColors, { 0: 1, 1: 0 });
    assert.deepEqual(frames[1].nodeColors, { 0: 1, 1: 0, 2: 0 });
  });

  test('dsPQ records the full queue size next to the displayed prefix', () => {
    assert.equal(dsPQ(M('q', 'q'), [{ key: 1, node: 0 }], 90).total, 90);
    assert.equal(dsPQ(M('q', 'q'), [{ key: 1, node: 0 }]).total, 1);
  });
});
