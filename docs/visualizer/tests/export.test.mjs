// "Export as NimNet code" and the clipboard helper.

import { test, describe } from 'node:test';
import assert from 'node:assert/strict';

import { Graph } from '../js/graph.js';
import { nimnetCode, copyText, exportContext } from '../js/export.js';
import { ALGORITHMS, getAlgorithm, defaultOptions } from '../js/algorithms/index.js';
import { buildPreset } from '../js/presets.js';

function sample({ directed = false, weighted = true } = {}) {
  const g = new Graph({ directed, weighted });
  for (const id of [1, 2, 3, 8, 9]) g.addNode({ id });
  g.addEdge(1, 2, 3.5);
  g.addEdge(2, 3, 2);
  return g;
}

describe('NimNet code export', () => {
  test('undirected weighted graph', () => {
    const code = nimnetCode(sample());
    const lines = code.split('\n');
    assert.ok(lines.includes('import nimnet, std/[tables, sets]'));
    assert.ok(lines.includes('var g = newGraph[int]()'));
    assert.ok(lines.includes('g.addWeightedEdge(1, 2, 3.5)'));
    assert.ok(lines.includes('g.addWeightedEdge(2, 3, 2.0)'), 'integral weights are written as Nim floats');
    assert.ok(lines.includes('for v in [8, 9]: g.addNode(v)'), 'isolated nodes are kept');
    assert.ok(code.endsWith('\n'));
  });

  test('directed unweighted graph with a single isolated node and labels', () => {
    const g = sample({ directed: true, weighted: false });
    g.removeNode(9);
    g.node(1).label = 'say "hi"\\';
    const lines = nimnetCode(g).split('\n');
    assert.ok(lines.includes('var g = newDiGraph[int]()'));
    assert.ok(lines.includes('g.addEdge(1, 2)'));
    assert.ok(lines.includes('g.addNode(8)'));
    assert.ok(!lines.some((l) => l.includes('addWeightedEdge')));
    assert.ok(lines.includes('# node labels: 1 = "say \\"hi\\"\\\\"'), 'labels are escaped Nim strings');
  });

  test('every algorithm appends a call to its NimNet proc', () => {
    for (const a of ALGORITHMS) {
      const { graph, source, target } = buildPreset(a.defaultPreset);
      const code = nimnetCode(graph, a, { source, target, options: defaultOptions(a) });
      assert.ok(code.includes(`# ${a.name.en} — ${a.nimnet.call}`), `${a.id}: header comment`);
      const procs = [...a.nimnet.call.matchAll(/([A-Za-z_]\w*)\(/g)].map((m) => m[1]);
      assert.ok(procs.some((p) => code.includes(`${p}(`)), `${a.id}: calls one of ${procs.join(', ')}`);
      for (const imp of a.nimnet.imports || []) assert.ok(code.split('\n')[2].includes(imp.replace(/^std\//, '')), `${a.id}: imports ${imp}`);
      for (const line of a.nimnet.code(exportContext(graph, { source, target, options: defaultOptions(a) }))) {
        assert.doesNotMatch(line, /undefined|null|NaN|\[object/, `${a.id}: no placeholder leaks in "${line}"`);
      }
    }
  });

  test('source and target are substituted into the call', () => {
    const g = buildPreset('road').graph;
    const code = nimnetCode(g, getAlgorithm('dijkstra'), { source: 2, target: 5 });
    assert.match(code, /\b2\b.*\b5\b/s);
    assert.ok(/dijkstra/i.test(code.split('\n').slice(-4).join('\n')));
  });
});

describe('copyText', () => {
  test('uses the async Clipboard API when available', async () => {
    let copied = null;
    const nav = { clipboard: { writeText: async (s) => { copied = s; } } };
    assert.equal(await copyText('abc', null, nav), true);
    assert.equal(copied, 'abc');
  });

  test('falls back to a hidden textarea and execCommand', async () => {
    const appended = [];
    const ta = { style: {}, setAttribute() {}, select() { this.selected = true; }, remove() { this.removed = true; } };
    const doc = {
      createElement: (tag) => (assert.equal(tag, 'textarea'), ta),
      body: { appendChild: (el) => appended.push(el) },
      execCommand: (cmd) => cmd === 'copy',
    };
    const nav = { clipboard: { writeText: async () => { throw new Error('denied'); } } };
    assert.equal(await copyText('xyz', doc, nav), true);
    assert.equal(ta.value, 'xyz');
    assert.ok(ta.selected && ta.removed && appended[0] === ta);
    assert.equal(await copyText('xyz', null, {}), false);
  });
});
