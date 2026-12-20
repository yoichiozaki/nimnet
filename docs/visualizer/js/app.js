// Application controller: owns the state, wires the editor, renderer, player
// and panels together, and keeps the URL hash in sync for sharing.

import { Graph, encodeState, decodeState } from './graph.js';
import { getAlgorithm, grouped, defaultOptions, sanitizeOptions } from './algorithms/index.js';
import { PRESETS, getPreset, buildPreset } from './presets.js';
import { computeLayout } from './layout.js';
import { Renderer } from './render.js';
import { Player } from './player.js';
import { t, tr, detectLang } from './i18n.js';
import { nimnetCode, copyText } from './export.js';
import { Editor } from './editor.js';
import { h, renderAlgoList, renderAlgoInfo, renderPseudocode, highlightLine, renderDS, renderMetrics, renderLegend } from './panels.js';
import { InputError, fmt, M } from './util.js';

const $ = (id) => document.getElementById(id);
const STORE = { theme: 'nimnet-visualizer:theme', lang: 'nimnet-visualizer:lang', speed: 'nimnet-visualizer:speed' };
const SPEEDS = [0.25, 0.5, 1, 1.5, 2, 3, 5, 8, 12, 20, 30];
const DEFAULT_SPEED_INDEX = 4;
const MAX_NODES = 250;
const LOG_WINDOW = 40;
const UNDO_LIMIT = 100;

const load = (key) => {
  try {
    return localStorage.getItem(key);
  } catch {
    return null;
  }
};
const save = (key, value) => {
  try {
    localStorage.setItem(key, value);
  } catch {
    /* storage unavailable (private mode) */
  }
};
const reducedMotion = () => !!(window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches);

const state = {
  graph: new Graph(),
  algo: getAlgorithm('bfs'),
  source: null,
  target: null,
  optionsByAlgo: {},
  frames: [],
  result: null,
  error: null,
  truncated: false,
  lang: 'en',
  theme: 'dark',
  residual: false,
  presetId: null,
  presetParams: null,
  pristine: false, // structure equals a freshly loaded preset (positions may differ)
  untouched: false, // nothing at all changed since the preset was loaded
  mode: 'select',
  selection: null,
  pendingEdge: null,
  undo: [],
  redo: [],
  speedIndex: DEFAULT_SPEED_INDEX,
};

let renderer;
let player;
let editor;
let recomputeTimer = null;
let hashTimer = null;
let toastTimer = null;
let tweenId = null;
let lastHash = '';
let autoFit = true;

const T = (key, vars) => t(state.lang, key, vars);
const TR = (m) => tr(state.lang, m);

// ---------------------------------------------------------------------------
// Small UI helpers

function toast(text) {
  const el = $('toast');
  el.textContent = text;
  el.classList.add('show');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => el.classList.remove('show'), 3800);
}

function nodeName(id) {
  const g = state.graph;
  if (!g.hasNode(id)) return String(id);
  const label = g.label(id);
  return label === String(id) ? label : `${label} (#${id})`;
}

function worldToClient(p) {
  const r = renderer.svg.getBoundingClientRect();
  const { x, y, k } = renderer.view;
  return { x: r.left + x + p.x * k, y: r.top + y + p.y * k };
}

function placeFloating(el, x, y) {
  el.style.left = '0px';
  el.style.top = '0px';
  const r = el.getBoundingClientRect();
  const left = Math.max(8, Math.min(window.innerWidth - r.width - 8, x + 10));
  const top = Math.max(8, Math.min(window.innerHeight - r.height - 8, y + 10));
  el.style.left = `${left}px`;
  el.style.top = `${top}px`;
}

function errorMessage(err) {
  if (err instanceof InputError) return err.msg;
  console.error(err);
  const msg = String((err && err.message) || err);
  return M(t('en', 'unexpectedError', { msg }), t('ja', 'unexpectedError', { msg }));
}

// ---------------------------------------------------------------------------
// Graph state, presets, undo/redo

function clampPresetParams(preset, params = {}) {
  if (!preset.params) return null;
  const out = {};
  for (const q of preset.params) {
    const v = Number(params[q.key]);
    out[q.key] = Number.isFinite(v) ? Math.min(q.max, Math.max(q.min, v)) : q.default;
  }
  return out;
}

function setGraph(graph, { source = null, target = null, presetId = null, presetParams = null } = {}) {
  cancelTween();
  state.graph = graph;
  state.source = source;
  state.target = target;
  state.presetId = presetId;
  state.presetParams = presetParams;
  state.pristine = !!presetId;
  state.untouched = !!presetId;
  state.selection = null;
  setPendingEdge(null);
  renderer.selection = null;
  renderer.setGraph(graph);
  autoFit = true;
  renderer.fit();
}

function loadPreset(id, params) {
  const preset = getPreset(id) || getPreset('petersen');
  const clamped = clampPresetParams(preset, params);
  const built = buildPreset(preset.id, clamped || {});
  setGraph(built.graph, { source: built.source, target: built.target, presetId: preset.id, presetParams: clamped });
  $('sel-preset').value = preset.id;
  renderPresetParams();
}

function snapshot() {
  return JSON.stringify({
    g: state.graph.toJSON(),
    s: state.source,
    t: state.target,
    p: state.presetId,
    pp: state.presetParams,
    pr: state.pristine,
    u: state.untouched,
  });
}

function restore(snap) {
  const o = JSON.parse(snap);
  cancelTween();
  state.graph = Graph.fromJSON(o.g);
  state.source = o.s;
  state.target = o.t;
  state.presetId = o.p;
  state.presetParams = o.pp;
  state.pristine = o.pr;
  state.untouched = o.u;
  state.selection = null;
  setPendingEdge(null);
  renderer.selection = null;
  renderer.setGraph(state.graph);
  graphChanged({ debounce: false, keep: 'auto' });
}

function pushUndo() {
  state.undo.push(snapshot());
  if (state.undo.length > UNDO_LIMIT) state.undo.shift();
  state.redo = [];
  updateUndoButtons();
}

function undo() {
  if (!state.undo.length) return;
  state.redo.push(snapshot());
  restore(state.undo.pop());
  updateUndoButtons();
  toast(T('undoDone'));
}

function redo() {
  if (!state.redo.length) return;
  state.undo.push(snapshot());
  restore(state.redo.pop());
  updateUndoButtons();
  toast(T('redoDone'));
}

function updateUndoButtons() {
  $('btn-undo').disabled = state.undo.length === 0;
  $('btn-redo').disabled = state.redo.length === 0;
}

/** Apply a change to the graph with an undo snapshot. */
function mutate(fn, { structural = true, debounce = true } = {}) {
  pushUndo();
  fn(state.graph);
  if (structural) state.pristine = false;
  state.untouched = false;
  graphChanged({ debounce });
}

function graphChanged({ debounce = true, keep = 'auto' } = {}) {
  if (state.source !== null && !state.graph.hasNode(state.source)) state.source = null;
  if (state.target !== null && !state.graph.hasNode(state.target)) state.target = null;
  if (state.selection && state.selection.type === 'node' && !state.graph.hasNode(state.selection.id)) select(null);
  if (state.selection && state.selection.type === 'edge' && !state.graph.edges.has(state.selection.key)) select(null);
  renderer.render();
  refreshGraphUI();
  if (debounce) scheduleRecompute(keep);
  else recompute({ keep });
}

// ---------------------------------------------------------------------------
// Running the algorithm

function endpointsFor(algo, g = state.graph) {
  let { source, target } = state;
  if (source !== null && !g.hasNode(source)) source = null;
  if (target !== null && !g.hasNode(target)) target = null;
  const ids = g.nodeIds();
  if (algo.requires.source === true && source === null && ids.length) source = ids[0];
  if (algo.requires.target === true && target === null && ids.length > 1) {
    target = [...ids].reverse().find((id) => id !== source) ?? null;
  }
  return {
    source: algo.requires.source ? source : null,
    target: algo.requires.target ? target : null,
    keepSource: source,
    keepTarget: target,
  };
}

function runAlgo(algo, g = state.graph) {
  const ep = endpointsFor(algo, g);
  const options = sanitizeOptions(algo, state.optionsByAlgo[algo.id] || {});
  return algo.run(g.clone(), { source: ep.source, target: ep.target, options });
}

function isCompatible(algo) {
  try {
    runAlgo(algo);
    return true;
  } catch (err) {
    return !(err instanceof InputError);
  }
}

function scheduleRecompute(keep = 'auto') {
  clearTimeout(recomputeTimer);
  $('narration').classList.add('stale');
  recomputeTimer = setTimeout(() => recompute({ keep }), 250);
}

function recompute({ keep = 'start' } = {}) {
  clearTimeout(recomputeTimer);
  recomputeTimer = null;
  $('narration').classList.remove('stale');
  const algo = state.algo;
  const ep = endpointsFor(algo);
  state.source = ep.keepSource;
  state.target = ep.keepTarget;
  const wasAtEnd = state.frames.length > 0 && player.atEnd;
  const prevIndex = player.index;
  let out = null;
  try {
    out = runAlgo(algo);
    state.error = null;
  } catch (err) {
    state.error = errorMessage(err);
  }
  state.frames = out ? out.frames : [];
  state.result = out ? out.result : null;
  state.truncated = !!(out && out.truncated);
  let index = 0;
  const n = state.frames.length;
  if (keep === 'end') index = n - 1;
  else if (keep === 'auto') index = wasAtEnd ? n - 1 : Math.min(prevIndex, n - 1);
  renderer.setEndpoints(ep.source, ep.target);
  refreshEndpointSelects();
  refreshNotice();
  player.load(n, Math.max(0, index));
  scheduleHash(0);
}

// ---------------------------------------------------------------------------
// Frame display

function showFrame(i) {
  const f = state.frames[i] || null;
  renderer.setFrame(f);
  const n = state.frames.length;
  const box = $('narration');
  box.classList.toggle('error', !!state.error);
  if (state.error) {
    $('narration-step').textContent = T('errorTitle');
    $('narration-text').textContent = TR(state.error);
  } else if (f) {
    $('narration-step').textContent = T('stepOf', { i: i + 1, n });
    $('narration-text').textContent = TR(f.msg);
  } else {
    $('narration-step').textContent = '';
    $('narration-text').textContent = T('emptyResult');
  }
  box.setAttribute('aria-live', player.playing ? 'off' : 'polite');
  highlightLine($('pseudocode'), f ? f.line : -1);
  renderDS($('ds'), f ? f.ds : [], state.graph, state.lang);
  renderMetrics($('metrics'), f ? f.metrics : {}, state.lang);
  updateLog(i);
  updatePlayerUI();
}

function updateLog(i) {
  const ol = $('log');
  const items = [];
  if (!state.error && state.frames.length) {
    const from = Math.max(0, i - LOG_WINDOW + 1);
    for (let j = from; j <= i; j++) {
      const f = state.frames[j];
      items.push(
        h(
          'li',
          { class: j === i ? 'current' : '' },
          h('button', { type: 'button', class: 'log-entry', 'data-step': j, 'aria-current': j === i ? 'step' : null }, h('span', { class: 'log-no', text: String(j + 1) }), h('span', { class: 'log-msg', text: TR(f.msg) })),
        ),
      );
    }
  }
  ol.replaceChildren(...items);
  ol.scrollTop = ol.scrollHeight;
}

function updatePlayerUI() {
  const n = state.frames.length;
  const i = player.index;
  const scrub = $('scrubber');
  scrub.max = String(Math.max(0, n - 1));
  scrub.value = String(i);
  scrub.disabled = n <= 1;
  scrub.setAttribute('aria-valuetext', n ? T('stepOf', { i: i + 1, n }) : T('emptyResult'));
  $('step-count').textContent = n ? `${i + 1} / ${n}` : '0 / 0';
  $('btn-first').disabled = n === 0 || i === 0;
  $('btn-prev').disabled = n === 0 || i === 0;
  $('btn-next').disabled = n === 0 || i >= n - 1;
  $('btn-last').disabled = n === 0 || i >= n - 1;
  const play = $('btn-play');
  play.disabled = n <= 1;
  const label = player.playing ? T('pause') : T('play');
  play.setAttribute('aria-label', label);
  play.title = label;
  play.setAttribute('aria-pressed', player.playing ? 'true' : 'false');
  $('play-icon').textContent = player.playing ? '❚❚' : '▶';
}

function updateSpeedUI() {
  const v = SPEEDS[state.speedIndex];
  $('speed').value = String(state.speedIndex);
  $('speed').max = String(SPEEDS.length - 1);
  $('speed').setAttribute('aria-valuetext', T('speedValue', { v: fmt(v) }));
  $('speed-value').textContent = T('speedValue', { v: fmt(v) });
}

function setSpeedIndex(i) {
  state.speedIndex = Math.max(0, Math.min(SPEEDS.length - 1, i));
  player.setSpeed(SPEEDS[state.speedIndex]);
  save(STORE.speed, String(state.speedIndex));
  updateSpeedUI();
}

function refreshNotice() {
  const el = $('notice');
  if (state.truncated) {
    el.textContent = T('truncated', { n: Math.max(0, state.frames.length - 1) });
    el.hidden = false;
  } else {
    el.hidden = true;
    el.textContent = '';
  }
}

// ---------------------------------------------------------------------------
// Left panel: algorithm chrome, parameters, graph section

function markActiveAlgo() {
  for (const b of document.querySelectorAll('#algo-list .algo-btn')) {
    const on = b.dataset.algo === state.algo.id;
    b.classList.toggle('active', on);
    b.setAttribute('aria-pressed', on ? 'true' : 'false');
  }
}

function renderOptionsUI() {
  const box = $('algo-options');
  const algo = state.algo;
  const cur = sanitizeOptions(algo, state.optionsByAlgo[algo.id] || {});
  state.optionsByAlgo[algo.id] = cur;
  const fields = [];
  for (const o of algo.options || []) {
    const id = `opt-${algo.id}-${o.key}`;
    let input;
    if (o.type === 'select') {
      input = h('select', { id }, ...o.choices.map((c) => h('option', { value: c.value, text: TR(c.label) })));
      input.value = cur[o.key];
    } else if (o.type === 'checkbox') {
      input = h('input', { id, type: 'checkbox' });
      input.checked = !!cur[o.key];
    } else {
      input = h('input', { id, type: 'number', min: o.min, max: o.max, step: o.step ?? 'any', value: String(cur[o.key]), inputmode: 'decimal' });
    }
    input.addEventListener('change', () => {
      const raw = { ...state.optionsByAlgo[algo.id], [o.key]: o.type === 'checkbox' ? input.checked : o.type === 'number' ? Number(input.value) : input.value };
      const clean = sanitizeOptions(algo, raw);
      state.optionsByAlgo[algo.id] = clean;
      if (o.type === 'number') input.value = String(clean[o.key]);
      recompute({ keep: 'start' });
    });
    fields.push(o.type === 'checkbox' ? h('label', { class: 'check' }, input, ' ', TR(o.label)) : h('div', { class: 'field' }, h('label', { for: id, text: TR(o.label) }), input));
  }
  box.replaceChildren(...fields);
}

function renderAlgoChrome() {
  const algo = state.algo;
  markActiveAlgo();
  renderAlgoInfo($('algo-info'), algo, state.lang);
  renderPseudocode($('pseudocode'), algo);
  renderOptionsUI();
  $('field-source').hidden = !algo.requires.source;
  $('field-target').hidden = !algo.requires.target;
  $('residual-toggle').hidden = !algo.residualView;
  $('chk-residual').checked = state.residual;
  renderer.setResidual(state.residual && !!algo.residualView);
  renderLegend($('legend'), algo, state.lang, { residual: state.residual && !!algo.residualView });
  $('btn-compare').classList.toggle('accent', algo.category === 'shortest');
}

function selectAlgorithm(id) {
  const algo = getAlgorithm(id);
  if (!algo || algo === state.algo) return;
  const prev = state.algo;
  state.algo = algo;
  if (!state.optionsByAlgo[id]) state.optionsByAlgo[id] = defaultOptions(algo);
  if (!algo.residualView) state.residual = false;
  const onPrevDefault = state.pristine && prev && state.presetId === prev.defaultPreset;
  if (onPrevDefault && state.presetId !== algo.defaultPreset) {
    pushUndo();
    loadPreset(algo.defaultPreset);
  } else if (!isCompatible(algo)) {
    pushUndo();
    loadPreset(algo.defaultPreset);
    toast(T('switchedPreset', { algo: TR(algo.name), name: TR(getPreset(algo.defaultPreset).name) }));
  }
  renderAlgoChrome();
  refreshGraphUI();
  recompute({ keep: 'start' });
}

function optionList(select, entries, value) {
  select.replaceChildren(...entries.map(([v, text]) => h('option', { value: v, text })));
  select.value = value;
}

function refreshEndpointSelects() {
  const g = state.graph;
  const algo = state.algo;
  const ids = g.nodeIds();
  const nodes = ids.map((id) => [String(id), nodeName(id)]);
  const none = [['', T('none')]];
  optionList($('sel-source'), algo.requires.source === true ? nodes : [...none, ...nodes], state.source === null ? '' : String(state.source));
  optionList($('sel-target'), algo.requires.target === true ? nodes : [...none, ...nodes], state.target === null ? '' : String(state.target));
}

function refreshGraphUI() {
  const g = state.graph;
  $('chk-directed').checked = g.directed;
  $('chk-weighted').checked = g.weighted;
  $('graph-stats').textContent = T('graphStats', { n: g.order, m: g.size });
  const ids = g.nodeIds();
  const nodes = ids.map((id) => [String(id), nodeName(id)]);
  const u = $('edge-u');
  const v = $('edge-v');
  const keepU = u.value;
  const keepV = v.value;
  optionList(u, nodes, keepU);
  optionList(v, nodes, keepV);
  if (!u.value && ids.length) u.value = String(ids[0]);
  if (!v.value && ids.length) v.value = String(ids[Math.min(1, ids.length - 1)]);
  $('edge-w').hidden = !g.weighted;
  $('edge-arrow').textContent = g.directed ? '→' : '–';
  refreshEndpointSelects();
  updateUndoButtons();
}

function renderPresetSelect() {
  const sel = $('sel-preset');
  const keep = sel.value || state.presetId || 'petersen';
  optionList(
    sel,
    PRESETS.map((p) => [p.id, TR(p.name)]),
    keep,
  );
}

function renderPresetParams() {
  const preset = getPreset($('sel-preset').value);
  const box = $('preset-params');
  if (!preset || !preset.params) {
    box.replaceChildren();
    return;
  }
  const current = preset.id === state.presetId && state.presetParams ? state.presetParams : {};
  box.replaceChildren(
    ...preset.params.map((q) => {
      const id = `pp-${q.key}`;
      return h(
        'div',
        { class: 'field' },
        h('label', { for: id, text: TR(q.label) }),
        h('input', { id, 'data-key': q.key, type: 'number', min: q.min, max: q.max, step: q.step, value: String(current[q.key] ?? q.default), inputmode: 'decimal' }),
      );
    }),
  );
}

function readPresetParams() {
  const out = {};
  for (const input of $('preset-params').querySelectorAll('input[data-key]')) out[input.dataset.key] = Number(input.value);
  return out;
}

// ---------------------------------------------------------------------------
// Selection, modes, popovers, context menu

function setStatus() {
  const el = $('status');
  if (state.pendingEdge !== null) el.textContent = T('pendingEdge', { id: nodeName(state.pendingEdge) });
  else if (state.selection && state.selection.type === 'node') el.textContent = T('statusSelectedNode', { id: nodeName(state.selection.id) });
  else if (state.selection && state.selection.type === 'edge') {
    const e = state.graph.edges.get(state.selection.key);
    el.textContent = e ? T('statusSelectedEdge', { u: state.graph.label(e.u), v: state.graph.label(e.v) }) : '';
  } else el.textContent = '';
}

function select(sel) {
  state.selection = sel;
  renderer.setSelection(sel);
  setStatus();
}

function setPendingEdge(id) {
  state.pendingEdge = id;
  if (editor && editor.pendingEdgeFrom !== id) editor.pendingEdgeFrom = id;
  if (renderer) renderer.svg.classList.toggle('pending-edge', id !== null);
  if (renderer) renderer.setSelection(id !== null ? { type: 'node', id } : state.selection);
  setStatus();
}

function setMode(mode) {
  state.mode = mode;
  for (const b of document.querySelectorAll('.seg-btn')) b.setAttribute('aria-pressed', b.dataset.mode === mode ? 'true' : 'false');
  const svg = $('canvas');
  svg.classList.toggle('mode-edge', mode === 'edge');
  svg.classList.toggle('mode-delete', mode === 'delete');
  if (editor) editor.setPendingEdge(null);
}

let popState = null;

function openPopover({ x, y, label, value = '', type = 'number', showInput = true, extra = null, onOk }) {
  closeMenus();
  const pop = $('pop');
  const input = $('pop-input');
  $('pop-label').textContent = label;
  input.type = type;
  input.step = type === 'number' ? 'any' : '';
  input.value = String(value);
  input.hidden = !showInput;
  $('pop-ok').hidden = !showInput;
  $('pop-extra').hidden = !extra;
  if (extra) $('pop-extra').textContent = extra.label;
  pop.hidden = false;
  placeFloating(pop, x, y);
  popState = { onOk, extra, returnFocus: document.activeElement };
  if (showInput) {
    input.focus();
    input.select();
  } else (extra ? $('pop-extra') : $('pop-cancel')).focus();
}

function closePopover({ restoreFocus = true } = {}) {
  if ($('pop').hidden) return;
  $('pop').hidden = true;
  const st = popState;
  popState = null;
  if (restoreFocus && st && st.returnFocus && st.returnFocus.focus && document.contains(st.returnFocus)) st.returnFocus.focus();
  else if (restoreFocus) $('canvas').focus({ preventScroll: true });
}

let ctxNode = null;

function openContextMenu(id, x, y) {
  closeMenus();
  ctxNode = id;
  const menu = $('ctx');
  menu.querySelector('[data-act="source"]').hidden = !state.algo.requires.source;
  menu.querySelector('[data-act="target"]').hidden = !state.algo.requires.target;
  menu.hidden = false;
  placeFloating(menu, x, y);
  select({ type: 'node', id });
  const first = [...menu.querySelectorAll('button')].find((b) => !b.hidden);
  if (first) first.focus();
}

function closeMenus() {
  if (!$('ctx').hidden) {
    $('ctx').hidden = true;
    ctxNode = null;
  }
}

function contextAction(act) {
  const id = ctxNode;
  closeMenus();
  if (id === null || !state.graph.hasNode(id)) return;
  $('canvas').focus({ preventScroll: true });
  if (act === 'source') {
    state.source = id;
    if (state.target === id && state.algo.requires.target === true) state.target = null;
    recompute({ keep: 'start' });
    toast(T('sourceSetTo', { id: nodeName(id) }));
  } else if (act === 'target') {
    state.target = id;
    recompute({ keep: 'start' });
    toast(T('targetSetTo', { id: nodeName(id) }));
  } else if (act === 'rename') {
    const n = state.graph.node(id);
    const p = worldToClient(n);
    openPopover({
      x: p.x,
      y: p.y,
      label: T('renamePrompt', { id }),
      value: n.label || '',
      type: 'text',
      onOk: (value) => {
        const label = String(value).trim().slice(0, 40);
        mutate(
          (g) => {
            const node = g.node(id);
            if (label) node.label = label;
            else delete node.label;
          },
          { structural: false, debounce: false },
        );
      },
    });
  } else if (act === 'delete') {
    deleteSelection({ type: 'node', id });
  }
}

function editEdge(key, clientX, clientY) {
  const e = state.graph.edges.get(key);
  if (!e) return;
  const g = state.graph;
  const del = { label: T('deleteEdge'), onClick: () => deleteSelection({ type: 'edge', key }) };
  if (!g.weighted) {
    openPopover({ x: clientX, y: clientY, label: `${g.label(e.u)} ${g.directed ? '→' : '–'} ${g.label(e.v)}`, showInput: false, extra: del });
    return;
  }
  openPopover({
    x: clientX,
    y: clientY,
    label: `${T('weightPrompt')}: ${g.label(e.u)} ${g.directed ? '→' : '–'} ${g.label(e.v)}`,
    value: e.w,
    extra: del,
    onOk: (value) => {
      const w = Number(value);
      if (String(value).trim() === '' || !Number.isFinite(w)) {
        toast(T('invalidWeight'));
        return;
      }
      if (w !== e.w) mutate((gr) => gr.setWeight(e.u, e.v, w), { debounce: false });
    },
  });
}

function addEdge(u, v, w) {
  const g = state.graph;
  if (u === v) {
    toast(T('sameNode'));
    return;
  }
  if (!g.hasNode(u) || !g.hasNode(v)) return;
  let weight = w;
  if (weight === undefined) {
    const existing = g.getEdge(u, v);
    const a = g.node(u);
    const b = g.node(v);
    weight = existing ? existing.w : Math.max(1, Math.round(Math.hypot(a.x - b.x, a.y - b.y) / 40));
  }
  mutate((gr) => gr.addEdge(u, v, weight));
  const key = g.key(u, v);
  select({ type: 'edge', key });
  toast(T('edgeAdded', { u: g.label(u), v: g.label(v), arrow: g.directed ? '→' : '–' }));
  return key;
}

function deleteSelection(sel = state.selection) {
  if (!sel) return;
  if (sel.type === 'node') {
    if (!state.graph.hasNode(sel.id)) return;
    mutate((g) => g.removeNode(sel.id));
  } else {
    const e = state.graph.edges.get(sel.key);
    if (!e) return;
    mutate((g) => g.removeEdge(e.u, e.v));
  }
  select(null);
}

// ---------------------------------------------------------------------------
// Layout animation and view fitting

function cancelTween() {
  if (tweenId !== null) cancelAnimationFrame(tweenId);
  tweenId = null;
}

const ease = (k) => (k < 0.5 ? 4 * k * k * k : 1 - Math.pow(-2 * k + 2, 3) / 2);

function animateView(target, duration = 320) {
  if (reducedMotion()) {
    renderer.view = target;
    renderer.applyView();
    return;
  }
  const from = { ...renderer.view };
  const t0 = performance.now();
  const step = (now) => {
    const k = Math.min(1, (now - t0) / duration);
    const e = ease(k);
    renderer.view = { x: from.x + (target.x - from.x) * e, y: from.y + (target.y - from.y) * e, k: from.k + (target.k - from.k) * e };
    renderer.applyView();
    if (k < 1) tweenId = requestAnimationFrame(step);
    else tweenId = null;
  };
  tweenId = requestAnimationFrame(step);
}

function fitAnimated() {
  const from = { ...renderer.view };
  renderer.fit();
  const target = { ...renderer.view };
  renderer.view = from;
  renderer.applyView();
  animateView(target);
}

function applyLayout(name) {
  const g = state.graph;
  if (g.order === 0) return;
  const target = computeLayout(name, g, { seed: 7 });
  pushUndo();
  state.untouched = false;
  const from = new Map([...g.nodes.values()].map((n) => [n.id, { x: n.x, y: n.y }]));
  const finish = () => {
    autoFit = true;
    fitAnimated();
    if (state.algo.requires.usesPositions) recompute({ keep: 'auto' });
    else scheduleHash();
  };
  cancelTween();
  if (reducedMotion()) {
    for (const [id, p] of target) g.moveNode(id, p.x, p.y);
    renderer.render();
    finish();
    return;
  }
  const t0 = performance.now();
  const D = 520;
  const step = (now) => {
    const k = Math.min(1, (now - t0) / D);
    const e = ease(k);
    for (const [id, p] of target) {
      const a = from.get(id);
      if (a && g.hasNode(id)) g.moveNode(id, a.x + (p.x - a.x) * e, a.y + (p.y - a.y) * e);
    }
    renderer.render();
    if (k < 1) tweenId = requestAnimationFrame(step);
    else {
      tweenId = null;
      finish();
    }
  };
  tweenId = requestAnimationFrame(step);
}

// ---------------------------------------------------------------------------
// URL hash (share links)

function currentHash() {
  const algo = state.algo;
  const ep = endpointsFor(algo);
  const opts = algo.options && algo.options.length ? state.optionsByAlgo[algo.id] : null;
  return encodeState({
    graph: state.untouched ? null : state.graph,
    preset: state.untouched ? state.presetId : null,
    presetParams: state.untouched ? state.presetParams : null,
    algo: algo.id,
    source: ep.source,
    target: ep.target,
    options: opts,
  });
}

function writeHash() {
  clearTimeout(hashTimer);
  hashTimer = null;
  const hash = `#${currentHash()}`;
  lastHash = hash;
  if (window.location.hash !== hash) {
    try {
      history.replaceState(null, '', hash);
    } catch {
      /* some sandboxes forbid history access */
    }
  }
}

function scheduleHash(delay = 400) {
  clearTimeout(hashTimer);
  hashTimer = setTimeout(writeHash, delay);
}

function loadFromHash(hash, { initial = false } = {}) {
  const d = decodeState(hash);
  const algo = getAlgorithm(d.algo) || getAlgorithm('bfs');
  state.algo = algo;
  state.residual = false;
  state.optionsByAlgo[algo.id] = sanitizeOptions(algo, d.options || {});
  if (d.lang && initial) state.lang = d.lang;
  if (!initial) pushUndo();
  if (d.graph && d.graph.order > 0 && d.graph.order <= MAX_NODES) {
    setGraph(d.graph);
  } else if (d.preset && getPreset(d.preset)) {
    loadPreset(d.preset, d.presetParams);
  } else {
    loadPreset(algo.defaultPreset);
    if (d.graphError || (d.graph && d.graph.order > MAX_NODES)) setTimeout(() => toast(T('hashError')), 0);
  }
  if (d.source !== undefined && state.graph.hasNode(d.source)) state.source = d.source;
  if (d.target !== undefined && state.graph.hasNode(d.target)) state.target = d.target;
  renderAlgoChrome();
  refreshGraphUI();
  recompute({ keep: 'start' });
}

// ---------------------------------------------------------------------------
// Language & theme

function applyLang() {
  const lang = state.lang;
  document.documentElement.lang = lang;
  document.title = T('pageTitle');
  for (const el of document.querySelectorAll('[data-i18n]')) {
    const v = T(el.dataset.i18n);
    if (typeof v === 'string') el.textContent = v;
  }
  for (const el of document.querySelectorAll('[data-i18n-aria]')) el.setAttribute('aria-label', T(el.dataset.i18nAria));
  for (const el of document.querySelectorAll('[data-i18n-title]')) el.setAttribute('title', T(el.dataset.i18nTitle));
  $('help-edit').replaceChildren(...T('helpEdit').map((s) => h('li', { text: s })));
  $('help-keys').replaceChildren(...T('helpKeys').map(([k, d]) => h('tr', {}, h('th', { scope: 'row' }, h('kbd', { text: k })), h('td', { text: d }))));
  renderAlgoList($('algo-list'), grouped(), state.algo.id, lang, selectAlgorithm);
  renderPresetSelect();
  renderPresetParams();
  renderAlgoChrome();
  refreshGraphUI();
  updateThemeButton();
  updateSpeedUI();
  refreshNotice();
  setStatus();
  showFrame(player.index);
}

function setLang(lang) {
  state.lang = lang === 'ja' ? 'ja' : 'en';
  save(STORE.lang, state.lang);
  applyLang();
}

function updateThemeButton() {
  const dark = state.theme === 'dark';
  const label = dark ? T('themeLight') : T('themeDark');
  $('btn-theme').setAttribute('aria-label', label);
  $('btn-theme').title = label;
  $('theme-icon').textContent = dark ? '☀' : '☾';
}

function setTheme(theme) {
  state.theme = theme === 'light' ? 'light' : 'dark';
  document.documentElement.setAttribute('data-theme', state.theme);
  save(STORE.theme, state.theme);
  updateThemeButton();
}

// ---------------------------------------------------------------------------
// Dialogs

function openDialog(dlg) {
  closeMenus();
  closePopover({ restoreFocus: false });
  player.pause();
  if (typeof dlg.showModal === 'function') dlg.showModal();
  else dlg.setAttribute('open', '');
}

function openExport() {
  const algo = state.algo;
  const ep = endpointsFor(algo);
  const code = nimnetCode(state.graph, algo, { source: ep.source, target: ep.target, options: state.optionsByAlgo[algo.id] || {} });
  $('export-code').value = code;
  openDialog($('dlg-export'));
  $('export-code').scrollTop = 0;
}

async function share() {
  writeHash();
  const ok = await copyText(window.location.href);
  toast(ok ? T('shareCopied') : T('copyFailed'));
}

function openCompare() {
  const ids = ['dijkstra', 'astar', 'bidijkstra'];
  const g = state.graph;
  const ep = endpointsFor(getAlgorithm('astar'));
  const body = $('compare-body');
  const thumbs = $('compare-thumbs');
  body.replaceChildren();
  thumbs.replaceChildren();
  const runs = [];
  if (ep.source === null || ep.target === null) {
    body.appendChild(h('tr', {}, h('td', { colspan: 5, class: 'muted', text: T('compareNeedsST') })));
  } else {
    for (const id of ids) {
      const algo = getAlgorithm(id);
      let out = null;
      let err = null;
      try {
        out = algo.run(g.clone(), { source: ep.source, target: ep.target, options: defaultOptions(algo) });
      } catch (e) {
        err = errorMessage(e);
      }
      const last = out && out.frames[out.frames.length - 1];
      const res = out && out.result;
      const settled = last ? (last.metrics.settled ?? last.metrics.expanded ?? null) : null;
      let dist = null;
      if (res) dist = typeof res.dist === 'number' ? res.dist : res.dist ? res.dist[ep.target] : null;
      const hops = res && Array.isArray(res.path) && res.path.length ? res.path.length - 1 : null;
      runs.push({ algo, out, err, last, settled, dist, hops });
    }
    const best = Math.min(...runs.filter((r) => r.settled !== null).map((r) => r.settled));
    for (const r of runs) {
      const name = h('th', { scope: 'row', text: TR(r.algo.name) });
      if (r.err) {
        body.appendChild(h('tr', {}, name, h('td', { colspan: 4, class: 'error', text: TR(r.err) })));
        continue;
      }
      body.appendChild(
        h(
          'tr',
          {},
          name,
          h('td', { class: r.settled === best ? 'best' : '', text: r.settled === null ? T('compareNA') : String(r.settled) }),
          h('td', { text: r.hops === null ? T('compareNA') : String(r.hops) }),
          h('td', { text: r.dist === null || r.dist === undefined ? T('compareNA') : fmt(r.dist) }),
          h('td', { text: String(r.out.frames.length) }),
        ),
      );
    }
  }
  openDialog($('dlg-compare'));
  const thumbRenderers = [];
  for (const r of runs) {
    if (!r.last) continue;
    const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    svg.setAttribute('role', 'img');
    svg.setAttribute('aria-label', `${TR(r.algo.name)} — ${T('compareFinal')}`);
    const fig = h('figure', { class: 'thumb' }, svg, h('figcaption', { text: `${TR(r.algo.name)} · ${T('compareSettled')}: ${r.settled ?? T('compareNA')}` }));
    thumbs.appendChild(fig);
    const rr = new Renderer(svg, { compact: true });
    rr.graph = g;
    rr.frame = r.last;
    rr.source = ep.source;
    rr.target = ep.target;
    rr.render();
    thumbRenderers.push(rr);
  }
  // Fit only once every thumbnail is in the grid, so each one measures its final size.
  for (const rr of thumbRenderers) rr.fit();
}

// ---------------------------------------------------------------------------
// Keyboard

function isTyping(el) {
  if (!el) return false;
  const tag = el.tagName;
  return tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' || el.isContentEditable;
}

function onKeyDown(e) {
  if (e.defaultPrevented) return;
  if (document.querySelector('dialog[open]')) return;
  const target = e.target;
  if (!$('ctx').hidden) {
    const items = [...$('ctx').querySelectorAll('button')].filter((b) => !b.hidden);
    const idx = items.indexOf(document.activeElement);
    if (e.key === 'Escape') {
      closeMenus();
      $('canvas').focus({ preventScroll: true });
      e.preventDefault();
    } else if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      const d = e.key === 'ArrowDown' ? 1 : -1;
      items[(idx + d + items.length) % items.length].focus();
      e.preventDefault();
    }
    return;
  }
  if (!$('pop').hidden && e.key === 'Escape') {
    closePopover();
    e.preventDefault();
    return;
  }
  const mod = e.ctrlKey || e.metaKey;
  if (mod && !e.altKey && !isTyping(target)) {
    const k = e.key.toLowerCase();
    if (k === 'z' && !e.shiftKey) {
      undo();
      e.preventDefault();
    } else if (k === 'y' || (k === 'z' && e.shiftKey)) {
      redo();
      e.preventDefault();
    }
    return;
  }
  if (mod || e.altKey || isTyping(target)) return;
  const onButton = target && (target.tagName === 'BUTTON' || target.tagName === 'A');
  switch (e.key) {
    case ' ':
    case 'Spacebar':
      if (onButton) return;
      player.toggle();
      break;
    case 'ArrowRight':
      player.pause();
      player.next();
      break;
    case 'ArrowLeft':
      player.pause();
      player.prev();
      break;
    case 'Home':
      player.pause();
      player.first();
      break;
    case 'End':
      player.pause();
      player.last();
      break;
    case '+':
    case '=':
      setSpeedIndex(state.speedIndex + 1);
      break;
    case '-':
    case '_':
      setSpeedIndex(state.speedIndex - 1);
      break;
    case 'Delete':
    case 'Backspace':
      if (!state.selection) return;
      deleteSelection();
      break;
    case 'e':
    case 'E':
      setMode(state.mode === 'edge' ? 'select' : 'edge');
      break;
    case 'f':
    case 'F':
      autoFit = true;
      fitAnimated();
      break;
    case '?':
      openDialog($('dlg-help'));
      break;
    case 'Escape':
      if (state.pendingEdge !== null) editor.setPendingEdge(null);
      else if (state.selection) select(null);
      else return;
      break;
    default:
      return;
  }
  e.preventDefault();
}

// ---------------------------------------------------------------------------
// Wiring

function wire() {
  $('btn-first').addEventListener('click', () => player.first());
  $('btn-prev').addEventListener('click', () => {
    player.pause();
    player.prev();
  });
  $('btn-play').addEventListener('click', () => player.toggle());
  $('btn-next').addEventListener('click', () => {
    player.pause();
    player.next();
  });
  $('btn-last').addEventListener('click', () => {
    player.pause();
    player.last();
  });
  $('scrubber').addEventListener('input', (e) => {
    player.pause();
    player.seek(Number(e.target.value));
  });
  $('speed').addEventListener('input', (e) => setSpeedIndex(Number(e.target.value)));
  $('log').addEventListener('click', (e) => {
    const b = e.target.closest('button[data-step]');
    if (b) {
      player.pause();
      player.seek(Number(b.dataset.step));
    }
  });

  for (const b of document.querySelectorAll('.seg-btn')) b.addEventListener('click', () => setMode(b.dataset.mode));
  $('btn-zoom-in').addEventListener('click', () => {
    autoFit = false;
    renderer.zoomAt(1.25);
  });
  $('btn-zoom-out').addEventListener('click', () => {
    autoFit = false;
    renderer.zoomAt(0.8);
  });
  $('btn-fit').addEventListener('click', () => {
    autoFit = true;
    fitAnimated();
  });
  $('chk-residual').addEventListener('change', (e) => {
    state.residual = e.target.checked;
    renderer.setResidual(state.residual);
    renderLegend($('legend'), state.algo, state.lang, { residual: state.residual });
  });

  $('sel-source').addEventListener('change', (e) => {
    state.source = e.target.value === '' ? null : Number(e.target.value);
    recompute({ keep: 'start' });
  });
  $('sel-target').addEventListener('change', (e) => {
    state.target = e.target.value === '' ? null : Number(e.target.value);
    recompute({ keep: 'start' });
  });
  $('btn-load-example').addEventListener('click', () => {
    pushUndo();
    loadPreset(state.algo.defaultPreset);
    refreshGraphUI();
    recompute({ keep: 'start' });
    toast(T('loadedPreset', { name: TR(getPreset(state.algo.defaultPreset).name) }));
  });
  $('sel-preset').addEventListener('change', renderPresetParams);
  $('btn-load-preset').addEventListener('click', () => {
    const id = $('sel-preset').value;
    pushUndo();
    loadPreset(id, readPresetParams());
    refreshGraphUI();
    recompute({ keep: 'start' });
    toast(T('loadedPreset', { name: TR(getPreset(id).name) }));
  });
  $('chk-directed').addEventListener('change', (e) => mutate((g) => g.setDirected(e.target.checked), { debounce: false }));
  $('chk-weighted').addEventListener('change', (e) =>
    mutate(
      (g) => {
        g.weighted = e.target.checked;
      },
      { debounce: false },
    ),
  );
  $('btn-layout').addEventListener('click', () => applyLayout($('sel-layout').value));
  $('btn-undo').addEventListener('click', undo);
  $('btn-redo').addEventListener('click', redo);
  $('btn-clear').addEventListener('click', () => {
    mutate(
      (g) => {
        g.nodes.clear();
        g.edges.clear();
        g.nextId = 0;
      },
      { debounce: false },
    );
    state.presetId = null;
    select(null);
  });
  $('form-edge').addEventListener('submit', (e) => {
    e.preventDefault();
    const u = Number($('edge-u').value);
    const v = Number($('edge-v').value);
    if ($('edge-u').value === '' || $('edge-v').value === '') return;
    let w;
    if (state.graph.weighted) {
      w = Number($('edge-w').value);
      if ($('edge-w').value.trim() === '' || !Number.isFinite(w)) {
        toast(T('invalidWeight'));
        return;
      }
    }
    addEdge(u, v, w);
  });

  $('btn-export').addEventListener('click', openExport);
  $('btn-copy').addEventListener('click', async () => {
    const ok = await copyText($('export-code').value);
    if (!ok) {
      $('export-code').focus();
      $('export-code').select();
    }
    toast(ok ? T('copied') : T('copyFailed'));
  });
  $('btn-share').addEventListener('click', share);
  $('btn-compare').addEventListener('click', openCompare);
  $('btn-help').addEventListener('click', () => openDialog($('dlg-help')));
  $('btn-lang').addEventListener('click', () => setLang(state.lang === 'en' ? 'ja' : 'en'));
  $('btn-theme').addEventListener('click', () => setTheme(state.theme === 'dark' ? 'light' : 'dark'));
  for (const dlg of document.querySelectorAll('dialog')) {
    dlg.addEventListener('click', (e) => {
      if (e.target === dlg) dlg.close();
    });
    // Explicit Esc handling: native close requests are not delivered in every
    // embedding (and not at all for the non-modal fallback).
    dlg.addEventListener('keydown', (e) => {
      if (e.key === 'Escape' && dlg.open) {
        e.preventDefault();
        dlg.close();
      }
    });
  }

  $('pop').addEventListener('submit', (e) => {
    e.preventDefault();
    const st = popState;
    const value = $('pop-input').value;
    closePopover();
    if (st && st.onOk) st.onOk(value);
  });
  $('pop-cancel').addEventListener('click', () => closePopover());
  $('pop-extra').addEventListener('click', () => {
    const st = popState;
    closePopover();
    if (st && st.extra) st.extra.onClick();
  });
  $('ctx').addEventListener('click', (e) => {
    const b = e.target.closest('button[data-act]');
    if (b) contextAction(b.dataset.act);
  });
  document.addEventListener(
    'pointerdown',
    (e) => {
      if (!$('pop').hidden && !$('pop').contains(e.target)) closePopover({ restoreFocus: false });
      if (!$('ctx').hidden && !$('ctx').contains(e.target)) closeMenus();
    },
    true,
  );
  document.addEventListener('keydown', onKeyDown);
  window.addEventListener('hashchange', () => {
    if (window.location.hash !== lastHash) loadFromHash(window.location.hash);
  });
  if (typeof ResizeObserver === 'function') {
    new ResizeObserver(() => {
      if (autoFit) renderer.fit();
    }).observe($('canvas-wrap'));
  } else {
    window.addEventListener('resize', () => autoFit && renderer.fit());
  }
}

function init() {
  const svg = $('canvas');
  renderer = new Renderer(svg);
  const storedSpeed = Number(load(STORE.speed));
  state.speedIndex = Number.isInteger(storedSpeed) && storedSpeed >= 0 && storedSpeed < SPEEDS.length && load(STORE.speed) !== null ? storedSpeed : DEFAULT_SPEED_INDEX;
  player = new Player({ onChange: (i) => showFrame(i), speed: SPEEDS[state.speedIndex] });
  editor = new Editor(svg, renderer, {
    getGraph: () => state.graph,
    getMode: () => state.mode,
    onAddNode: (x, y) => {
      if (state.graph.order >= MAX_NODES) {
        toast(T('nodeLimit', { n: MAX_NODES }));
        return;
      }
      let id = null;
      mutate((g) => {
        id = g.addNode({ x, y });
      });
      select({ type: 'node', id });
    },
    onAddEdge: (u, v) => {
      const key = addEdge(u, v);
      if (key && state.graph.weighted) {
        const e = state.graph.edges.get(key);
        const a = state.graph.node(e.u);
        const b = state.graph.node(e.v);
        const p = worldToClient({ x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 });
        editEdge(key, p.x, p.y);
      }
    },
    onMoveStart: () => {
      pushUndo();
      cancelTween();
    },
    onMove: () => renderer.render(),
    onMoveEnd: () => {
      state.untouched = false;
      if (state.algo.requires.usesPositions) scheduleRecompute('auto');
      else scheduleHash();
    },
    onSelect: (sel) => select(sel),
    onEdgeClick: (key, x, y) => editEdge(key, x, y),
    onDelete: (sel) => deleteSelection(sel),
    onContextMenu: (id, x, y) => openContextMenu(id, x, y),
    onViewChange: () => {
      autoFit = false;
    },
    onPendingEdge: (id) => setPendingEdge(id),
  });

  const storedTheme = load(STORE.theme);
  setTheme(storedTheme === 'light' || storedTheme === 'dark' ? storedTheme : document.documentElement.getAttribute('data-theme') || 'dark');
  const storedLang = load(STORE.lang);
  state.lang = storedLang === 'ja' || storedLang === 'en' ? storedLang : detectLang(navigator.languages && navigator.languages.length ? navigator.languages : [navigator.language]);

  wire();
  renderPresetSelect();
  loadFromHash(window.location.hash, { initial: true });
  applyLang();
  updateUndoButtons();
  requestAnimationFrame(() => renderer.fit());
}

if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init);
else init();
