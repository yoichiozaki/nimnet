// Frame well-formedness and algorithm metadata for every registered algorithm.

import { test, describe } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync, existsSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

import { ALGORITHMS, CATEGORIES, getAlgorithm, grouped, defaultOptions, sanitizeOptions } from '../js/algorithms/index.js';
import { PRESETS, buildPreset, getPreset } from '../js/presets.js';
import { MAX_FRAMES, MIN_FRAME_BUDGET, frameBudget } from '../js/frames.js';
import { NODE_STATES, EDGE_STATES, METRICS } from '../js/i18n.js';
import { exportContext } from '../js/export.js';
import { randomGraph, randomBipartite } from './_reference.mjs';

const DS_KINDS = new Set(['queue', 'stack', 'list', 'pq', 'table', 'kv', 'sets', 'chart', 'forest']);

const isMsg = (m) => m && typeof m.en === 'string' && m.en.trim() !== '' && typeof m.ja === 'string' && m.ja.trim() !== '';

function deepFrozen(value, path = 'frame') {
  if (value === null || typeof value !== 'object') return;
  assert.ok(Object.isFrozen(value), `${path} is frozen`);
  for (const [k, v] of Object.entries(value)) deepFrozen(v, `${path}.${k}`);
}

/** A random input graph that satisfies the algorithm's requirements. */
function randomInputFor(algo, seed) {
  const req = algo.requires || {};
  if (req.bipartite) return { graph: randomBipartite({ a: 5, b: 6, p: 0.4, seed }), source: null, target: null };
  const directed = req.directed === 'directed' ? true : req.directed === 'undirected' ? false : seed % 2 === 0;
  const graph = randomGraph({ n: 12, p: 0.25, seed, directed, minW: req.weights === 'any' ? -2 : 1, maxW: 9 });
  return { graph, source: 0, target: 11 };
}

function checkRun(algo, graph, out, label) {
  const { frames, truncated } = out;
  assert.ok(Array.isArray(frames) && frames.length > 0, `${label}: has frames`);
  assert.ok(frames.length <= frameBudget(graph), `${label}: within the frame budget`);
  assert.equal(typeof truncated, 'boolean');
  frames.forEach((f, i) => {
    const where = `${label} frame ${i}`;
    assert.equal(f.index, i, `${where}: sequential index`);
    assert.ok(Number.isInteger(f.line) && f.line >= 0 && f.line < algo.pseudocode.length, `${where}: line ${f.line} in range`);
    assert.ok(isMsg(f.msg), `${where}: bilingual message`);
    for (const [k, v] of Object.entries(f.nodeStates)) {
      assert.ok(graph.hasNode(Number(k)), `${where}: node state for a graph node (${k})`);
      assert.ok(v in NODE_STATES, `${where}: known node state ${v}`);
    }
    for (const [k, v] of Object.entries(f.edgeStates)) {
      assert.ok(graph.edges.has(k), `${where}: edge state for a graph edge (${k})`);
      assert.ok(v in EDGE_STATES, `${where}: known edge state ${v}`);
    }
    for (const k of Object.keys(f.nodeLabels)) assert.ok(graph.hasNode(Number(k)), `${where}: node label key`);
    for (const k of Object.keys(f.edgeLabels)) assert.ok(graph.edges.has(k), `${where}: edge label key`);
    for (const k of Object.keys(f.nodeColors || {})) assert.ok(graph.hasNode(Number(k)), `${where}: node colour key`);
    for (const [k, s] of Object.entries(f.nodeScale || {})) {
      assert.ok(graph.hasNode(Number(k)));
      assert.ok(Number.isFinite(s) && s > 0, `${where}: node scale is positive`);
    }
    for (const k of Object.keys(f.metrics)) assert.ok(k in METRICS, `${where}: known metric ${k}`);
    assert.ok(Array.isArray(f.ds));
    for (const ds of f.ds) {
      assert.ok(DS_KINDS.has(ds.kind), `${where}: data-structure kind ${ds.kind}`);
      assert.ok(isMsg(ds.title), `${where}: data-structure title is bilingual`);
      if (ds.kind === 'pq') assert.ok(Number.isInteger(ds.total) && ds.total >= ds.items.length, `${where}: pq total`);
    }
    if (algo.residualView) {
      assert.ok(Array.isArray(f.extra.residual), `${where}: residual arcs`);
      for (const r of f.extra.residual) {
        assert.ok(graph.hasNode(r.u) && graph.hasNode(r.v) && r.cap > 0, `${where}: residual arc ${r.u}>${r.v}`);
      }
      for (const k of Object.keys(f.extra.residualStates)) assert.match(k, /^\d+>\d+$/, `${where}: residual state key`);
    }
  });
  deepFrozen(frames[0]);
  deepFrozen(frames.at(-1));
  assert.ok(Object.isFrozen(frames), 'frames array is frozen');
}

describe('algorithm registry', () => {
  test('21 uniquely identified algorithms, each in a known category', () => {
    assert.equal(ALGORITHMS.length, 21);
    assert.equal(new Set(ALGORITHMS.map((a) => a.id)).size, ALGORITHMS.length);
    const cats = new Set(CATEGORIES.map((c) => c.id));
    for (const a of ALGORITHMS) {
      assert.ok(cats.has(a.category), `${a.id}: category`);
      assert.equal(getAlgorithm(a.id), a);
    }
    assert.equal(grouped().reduce((n, gr) => n + gr.algorithms.length, 0), ALGORITHMS.length);
    for (const c of CATEGORIES) assert.ok(isMsg(c.name));
  });

  for (const a of ALGORITHMS) {
    test(`${a.id}: metadata is complete and bilingual`, () => {
      assert.ok(isMsg(a.name), 'name');
      assert.ok(isMsg(a.description), 'description');
      assert.ok(a.complexity && typeof a.complexity.time === 'string' && typeof a.complexity.space === 'string', 'complexity');
      assert.ok(a.reference && typeof a.reference.text === 'string' && a.reference.text.length > 10, 'reference');
      if (a.reference.url) assert.match(a.reference.url, /^https?:\/\//);
      assert.ok(a.nimnet && typeof a.nimnet.call === 'string' && typeof a.nimnet.code === 'function', 'nimnet API');
      assert.ok(Array.isArray(a.pseudocode) && a.pseudocode.length > 1 && a.pseudocode.every((l) => typeof l === 'string'));
      assert.ok(getPreset(a.defaultPreset), `default preset ${a.defaultPreset} exists`);
      for (const s of a.legend.nodes) assert.ok(s in NODE_STATES, `legend node state ${s}`);
      for (const s of a.legend.edges) assert.ok(s in EDGE_STATES, `legend edge state ${s}`);
      for (const o of a.options || []) {
        assert.ok(o.key && isMsg(o.label), `option ${o.key}`);
        assert.ok(['number', 'select', 'checkbox'].includes(o.type));
        if (o.type === 'select') {
          assert.ok(o.choices.some((c) => c.value === o.default));
          for (const c of o.choices) assert.ok(isMsg(c.label));
        }
      }
      const p = buildPreset(a.defaultPreset);
      const lines = a.nimnet.code(exportContext(p.graph, { source: p.source, target: p.target, options: defaultOptions(a) }));
      assert.ok(Array.isArray(lines) && lines.length > 0 && lines.every((l) => typeof l === 'string'));
    });
  }

  test('sanitizeOptions drops unknown keys, clamps numbers and validates choices', () => {
    for (const a of ALGORITHMS) {
      const raw = { bogus: 1, __proto__x: 2 };
      for (const o of a.options || []) {
        if (o.type === 'number') raw[o.key] = 1e9;
        else if (o.type === 'select') raw[o.key] = 'not-a-choice';
        else raw[o.key] = 'yes';
      }
      const s = sanitizeOptions(a, raw);
      assert.deepEqual(Object.keys(s).sort(), (a.options || []).map((o) => o.key).sort());
      for (const o of a.options || []) {
        if (o.type === 'number') assert.equal(s[o.key], o.max ?? 1e9);
        else if (o.type === 'select') assert.equal(s[o.key], o.default);
        else assert.equal(s[o.key], true);
      }
    }
    assert.deepEqual(sanitizeOptions(getAlgorithm('pagerank'), { alpha: 'abc' }), defaultOptions(getAlgorithm('pagerank')));
  });

  test('every NimNet proc named in the API hints exists in src/nimnet', (t) => {
    const src = fileURLToPath(new URL('../../../src/nimnet/', import.meta.url));
    if (!existsSync(src)) {
      t.skip('NimNet sources not available');
      return;
    }
    const files = [];
    const walk = (dir) => {
      for (const name of readdirSync(dir)) {
        const p = join(dir, name);
        if (statSync(p).isDirectory()) walk(p);
        else if (name.endsWith('.nim')) files.push(readFileSync(p, 'utf8'));
      }
    };
    walk(src);
    const all = files.join('\n');
    for (const a of ALGORITHMS) {
      for (const [, name] of a.nimnet.call.matchAll(/([A-Za-z]\w*)\(/g)) {
        assert.match(all, new RegExp(`(proc|func|iterator|template)\\s+${name}\\*`), `${a.id}: NimNet exports ${name}`);
      }
    }
  });
});

describe('frames', () => {
  for (const a of ALGORITHMS) {
    test(`${a.id}: frames are well-formed on its default preset and on random inputs`, () => {
      const p = buildPreset(a.defaultPreset);
      checkRun(a, p.graph, a.run(p.graph, { source: p.source, target: p.target, options: defaultOptions(a) }), `${a.id}/${a.defaultPreset}`);
      for (const seed of [3, 8]) {
        const r = randomInputFor(a, seed);
        checkRun(a, r.graph, a.run(r.graph, { source: r.source, target: r.target, options: defaultOptions(a) }), `${a.id}/random-${seed}`);
      }
    });
  }

  test('frame budget shrinks with graph size within [MIN_FRAME_BUDGET, MAX_FRAMES]', () => {
    assert.equal(frameBudget(randomGraph({ n: 5, p: 0.5, seed: 1 })), MAX_FRAMES);
    const b = frameBudget(randomGraph({ n: 120, p: 0.5, seed: 2, weighted: false }));
    assert.ok(b >= MIN_FRAME_BUDGET && b < MAX_FRAMES, `budget ${b}`);
  });

  test('long runs are truncated to the frame budget but still end on the final state', () => {
    const g = randomGraph({ n: 120, p: 0.5, seed: 2, weighted: false });
    const out = getAlgorithm('dfs').run(g, { source: 0 });
    assert.equal(out.truncated, true);
    assert.ok(out.frames.length <= frameBudget(g));
    assert.equal(Object.keys(out.result.d).length, g.order, 'the result is still complete');
    const last = out.frames.at(-1);
    assert.ok(Object.values(last.nodeStates).filter((s) => s === 'done').length === g.order, 'last frame shows the finished search');
  });

  test('every preset accepted by an algorithm produces valid frames', () => {
    let runs = 0;
    for (const a of ALGORITHMS) {
      for (const p of PRESETS) {
        const { graph, source, target } = buildPreset(p.id);
        let out;
        try {
          out = a.run(graph, { source, target, options: defaultOptions(a) });
        } catch (e) {
          assert.equal(e.name, 'InputError', `${a.id}/${p.id}: only InputError may be thrown (${e.message})`);
          assert.ok(isMsg(e.msg), `${a.id}/${p.id}: the error message is bilingual`);
          continue;
        }
        runs++;
        checkRun(a, graph, out, `${a.id}/${p.id}`);
      }
    }
    assert.ok(runs > 150, `exercised ${runs} algorithm × preset combinations`);
  });
});
