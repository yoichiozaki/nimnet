// DOM builders for the side panels: algorithm picker and info card,
// pseudocode, data-structure views, counters and legend. All text goes through
// textContent (never innerHTML) because node labels may come from share links.

import { tr, t, NODE_STATES, EDGE_STATES, METRICS } from './i18n.js';
import { paletteEntry, textOn } from './render.js';
import { fmt } from './util.js';

/** Tiny hyperscript helper. */
export function h(tag, attrs = {}, ...children) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === null || v === undefined || v === false) continue;
    if (k === 'class') e.className = v;
    else if (k === 'text') e.textContent = v;
    else if (k === 'style' && typeof v === 'object') Object.assign(e.style, v);
    else if (k.startsWith('on') && typeof v === 'function') e.addEventListener(k.slice(2), v);
    else e.setAttribute(k, v === true ? '' : v);
  }
  for (const c of children.flat()) {
    if (c === null || c === undefined || c === false) continue;
    e.appendChild(typeof c === 'string' || typeof c === 'number' ? document.createTextNode(String(c)) : c);
  }
  return e;
}

const SVGNS = 'http://www.w3.org/2000/svg';
function s(tag, attrs = {}, parent = null) {
  const e = document.createElementNS(SVGNS, tag);
  for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, v);
  if (parent) parent.appendChild(e);
  return e;
}

// ----- algorithm picker -------------------------------------------------------

export function renderAlgoList(container, groups, currentId, lang, onSelect) {
  container.replaceChildren();
  for (const { category, algorithms } of groups) {
    const list = h('ul', { class: 'algo-group', role: 'group', 'aria-label': tr(lang, category.name) });
    for (const a of algorithms) {
      const active = a.id === currentId;
      list.appendChild(
        h(
          'li',
          {},
          h('button', {
            type: 'button',
            class: `algo-btn${active ? ' active' : ''}`,
            'aria-pressed': active ? 'true' : 'false',
            'data-algo': a.id,
            text: tr(lang, a.name),
            onclick: () => onSelect(a.id),
          }),
        ),
      );
    }
    container.appendChild(h('div', { class: 'algo-cat' }, h('h3', { text: tr(lang, category.name) }), list));
  }
}

function requirementText(algo, lang) {
  const r = algo.requires || {};
  const parts = [];
  parts.push(t(lang, r.directed === 'directed' ? 'needsDirected' : r.directed === 'undirected' ? 'needsUndirected' : 'worksBoth'));
  const w = { ignored: 'weightsIgnored', capacity: 'weightsCapacity', nonnegative: 'weightsNonNeg', any: 'weightsAny' }[r.weights];
  if (w) parts.push(t(lang, w));
  return parts.join(' ');
}

export function renderAlgoInfo(container, algo, lang) {
  container.replaceChildren(
    h('h2', { id: 'algo-title', text: tr(lang, algo.name) }),
    h('p', { class: 'algo-desc', text: tr(lang, algo.description) }),
    h('p', { class: 'algo-req', text: requirementText(algo, lang) }),
    h(
      'dl',
      { class: 'algo-meta' },
      h('dt', { text: t(lang, 'complexity') }),
      h('dd', {}, h('span', { class: 'cx' }, `${t(lang, 'time')}: `, h('code', { text: algo.complexity.time })), ' ', h('span', { class: 'cx' }, `${t(lang, 'space')}: `, h('code', { text: algo.complexity.space }))),
      h('dt', { text: t(lang, 'nimnetApi') }),
      h('dd', {}, h('code', { class: 'api', text: algo.nimnet.call })),
      h('dt', { text: t(lang, 'reference') }),
      h('dd', {}, algo.reference.url ? h('a', { href: algo.reference.url, target: '_blank', rel: 'noopener noreferrer', text: algo.reference.text }) : algo.reference.text),
    ),
  );
}

// ----- pseudocode ---------------------------------------------------------------

export function renderPseudocode(ol, algo) {
  ol.replaceChildren(
    ...algo.pseudocode.map((line, i) => {
      const [code, ...rest] = (line || '').split(/\s*[▹▸]\s*/);
      const indent = code.length - code.trimStart().length;
      const comment = rest.join(' ▹ ');
      return h(
        'li',
        { 'data-line': i },
        h('code', { style: { paddingLeft: `${indent}ch` } }, code.trim() || ' ', comment ? h('span', { class: 'pc-comment', text: `▹ ${comment}` }) : null),
      );
    }),
  );
}

export function highlightLine(ol, line) {
  let active = null;
  for (const li of ol.children) {
    const on = Number(li.dataset.line) === line;
    li.classList.toggle('active', on);
    if (on) {
      li.setAttribute('aria-current', 'step');
      active = li;
    } else li.removeAttribute('aria-current');
  }
  if (active) {
    const box = ol.parentElement;
    if (box && box.scrollHeight > box.clientHeight) {
      const top = active.offsetTop - box.offsetTop;
      if (top < box.scrollTop || top + active.offsetHeight > box.scrollTop + box.clientHeight) box.scrollTop = Math.max(0, top - box.clientHeight / 3);
    }
  }
}

// ----- data structures ----------------------------------------------------------

function chip(g, id, extra = '') {
  const label = g.hasNode(id) ? g.label(id) : String(id);
  return h('span', { class: `chip${extra}`, text: label });
}

function colorChip(g, id, colorIdx) {
  const c = chip(g, id);
  if (colorIdx !== undefined && colorIdx !== null) {
    const { color } = paletteEntry(colorIdx);
    c.style.background = color;
    c.style.color = textOn(color);
    c.style.borderColor = color;
  }
  return c;
}

function renderNodesDS(ds, g, lang) {
  const items = ds.items || [];
  const box = h('div', { class: `ds-nodes ds-${ds.kind}` });
  if (!items.length) {
    box.appendChild(h('span', { class: 'ds-empty', text: t(lang, 'empty') }));
    return box;
  }
  if (ds.kind === 'queue') box.appendChild(h('span', { class: 'ds-end', text: `${t(lang, 'front')} →` }));
  const ordered = ds.kind === 'stack' ? items.slice().reverse() : items;
  if (ds.kind === 'stack') box.appendChild(h('span', { class: 'ds-end', text: `${t(lang, 'top')} →` }));
  ordered.forEach((id, i) => {
    const idx = ds.kind === 'stack' ? items.length - 1 - i : i;
    let cls = '';
    if (ds.cursor !== undefined && idx === ds.cursor) cls = ' hl';
    else if (ds.cursor !== undefined && idx < ds.cursor) cls = ' dim';
    box.appendChild(chip(g, id, cls));
  });
  return box;
}

function renderPQ(ds, lang) {
  const items = ds.items || [];
  if (!items.length) return h('div', { class: 'ds-nodes' }, h('span', { class: 'ds-empty', text: t(lang, 'empty') }));
  const list = h('ol', { class: 'ds-pq' });
  const max = 14;
  const total = Math.max(ds.total ?? items.length, items.length);
  items.slice(0, max).forEach((e, i) => {
    list.appendChild(h('li', { class: `${i === 0 && !e.stale ? 'min' : ''}${e.stale ? ' stale' : ''}` }, h('span', { class: 'pq-key', text: String(e.key) }), h('span', { class: 'pq-label', text: String(e.label ?? e.node) })));
  });
  if (total > max) list.appendChild(h('li', { class: 'more', text: `+${total - max}` }));
  return list;
}

function renderTable(ds, lang) {
  const table = h('table', { class: 'ds-table' });
  table.appendChild(h('thead', {}, h('tr', {}, ...ds.columns.map((c) => h('th', { scope: 'col', text: tr(lang, c) })))));
  const body = h('tbody');
  for (const row of ds.rows) {
    body.appendChild(h('tr', { class: `${row.hl ? 'hl' : ''}${row.dim ? ' dim' : ''}` }, ...row.cells.map((c) => h('td', { text: tr(lang, c) }))));
  }
  if (!ds.rows.length) body.appendChild(h('tr', {}, h('td', { colspan: ds.columns.length, class: 'ds-empty', text: t(lang, 'empty') })));
  table.appendChild(body);
  return h('div', { class: 'ds-table-wrap' }, table);
}

function renderKV(ds, lang) {
  const dl = h('dl', { class: 'ds-kv' });
  for (const it of ds.items) {
    dl.appendChild(h('div', {}, h('dt', { text: tr(lang, it.label) }), h('dd', { text: typeof it.value === 'number' ? fmt(it.value, 4) : tr(lang, it.value) })));
  }
  return dl;
}

function renderSets(ds, g, lang) {
  const box = h('div', { class: 'ds-sets' });
  if (!ds.sets.length) box.appendChild(h('span', { class: 'ds-empty', text: t(lang, 'empty') }));
  for (const set of ds.sets.slice(0, 40)) {
    const { color } = paletteEntry(set.color);
    const row = h('div', { class: 'set' }, h('span', { class: 'swatch', style: { background: color }, 'aria-hidden': 'true' }));
    if (set.label !== undefined) row.appendChild(h('span', { class: 'set-label', text: tr(lang, set.label) }));
    const chips = h('span', { class: 'set-nodes' });
    for (const id of set.nodes.slice(0, 60)) chips.appendChild(colorChip(g, id, set.color));
    if (set.nodes.length > 60) chips.appendChild(h('span', { class: 'more', text: `+${set.nodes.length - 60}` }));
    row.appendChild(chips);
    box.appendChild(row);
  }
  return box;
}

function renderChart(ds) {
  const W = 280;
  const H = 96;
  const P = { l: 44, r: 8, t: 8, b: 18 };
  const svg = s('svg', { class: 'ds-chart', viewBox: `0 0 ${W} ${H}`, role: 'img' });
  const vals = ds.series.filter((v) => Number.isFinite(v) && (!ds.log || v > 0));
  if (!vals.length) return svg;
  const tf = (v) => (ds.log ? Math.log10(v) : v);
  let lo = Math.min(...vals.map(tf));
  let hi = Math.max(...vals.map(tf));
  if (hi - lo < 1e-12) {
    lo -= 0.5;
    hi += 0.5;
  }
  const n = ds.series.length;
  const x = (i) => P.l + (n <= 1 ? 0 : (i / (n - 1)) * (W - P.l - P.r));
  const y = (v) => P.t + (1 - (tf(v) - lo) / (hi - lo)) * (H - P.t - P.b);
  s('line', { x1: P.l, y1: P.t, x2: P.l, y2: H - P.b, class: 'axis' }, svg);
  s('line', { x1: P.l, y1: H - P.b, x2: W - P.r, y2: H - P.b, class: 'axis' }, svg);
  const lab = (v) => (ds.log ? `1e${Math.round(v)}` : fmt(v, 3));
  s('text', { x: P.l - 4, y: P.t + 4, 'text-anchor': 'end', class: 'tick' }, svg).textContent = lab(hi);
  s('text', { x: P.l - 4, y: H - P.b, 'text-anchor': 'end', class: 'tick' }, svg).textContent = lab(lo);
  s('text', { x: W - P.r, y: H - 4, 'text-anchor': 'end', class: 'tick' }, svg).textContent = `n = ${n}`;
  const pts = ds.series.map((v, i) => (Number.isFinite(v) && (!ds.log || v > 0) ? `${x(i).toFixed(1)},${y(v).toFixed(1)}` : null)).filter(Boolean);
  s('polyline', { points: pts.join(' '), class: 'series' }, svg);
  const last = ds.series[n - 1];
  if (Number.isFinite(last) && (!ds.log || last > 0)) s('circle', { cx: x(n - 1), cy: y(last), r: 3, class: 'last' }, svg);
  svg.setAttribute('aria-label', `${ds.yLabel || ''} ${ds.series.map((v) => fmt(v, 4)).join(', ')}`);
  return svg;
}

function renderForest(ds, g) {
  const parent = ds.parent;
  const hl = new Set(ds.highlight || []);
  const children = new Map();
  const roots = [];
  for (const k of Object.keys(parent)) {
    const id = Number(k);
    const p = parent[k];
    if (p === id) roots.push(id);
    else {
      if (!children.has(p)) children.set(p, []);
      children.get(p).push(id);
    }
  }
  roots.sort((a, b) => a - b);
  const build = (id, depth) => {
    const li = h('li', {}, chip(g, id, hl.has(id) ? ' hl' : ''));
    const kids = (children.get(id) || []).sort((a, b) => a - b);
    if (kids.length && depth < 30) li.appendChild(h('ul', {}, ...kids.map((c) => build(c, depth + 1))));
    return li;
  };
  const multi = roots.filter((r) => children.has(r));
  const singles = roots.filter((r) => !children.has(r));
  const box = h('div', { class: 'ds-forest' });
  if (multi.length) box.appendChild(h('ul', { class: 'forest' }, ...multi.map((r) => build(r, 0))));
  if (singles.length) box.appendChild(h('div', { class: 'ds-nodes singles' }, ...singles.map((r) => chip(g, r, hl.has(r) ? ' hl' : ''))));
  return box;
}

export function renderDS(container, dsList, g, lang) {
  container.replaceChildren();
  for (const ds of dsList || []) {
    let body;
    switch (ds.kind) {
      case 'queue':
      case 'stack':
      case 'list':
        body = renderNodesDS(ds, g, lang);
        break;
      case 'pq':
        body = renderPQ(ds, lang);
        break;
      case 'table':
        body = renderTable(ds, lang);
        break;
      case 'kv':
        body = renderKV(ds, lang);
        break;
      case 'sets':
        body = renderSets(ds, g, lang);
        break;
      case 'chart':
        body = renderChart(ds);
        break;
      case 'forest':
        body = renderForest(ds, g);
        break;
      default:
        body = h('pre', { text: JSON.stringify(ds) });
    }
    container.appendChild(h('section', { class: `ds ds-kind-${ds.kind}` }, h('h3', { text: tr(lang, ds.title) }), body));
  }
}

// ----- counters & legend ----------------------------------------------------------

export function renderMetrics(container, metrics, lang) {
  container.replaceChildren(
    ...Object.entries(metrics || {}).map(([k, v]) => h('span', { class: 'metric' }, h('span', { class: 'metric-k', text: METRICS[k] ? tr(lang, METRICS[k]) : k }), h('span', { class: 'metric-v', text: typeof v === 'number' ? fmt(v, 4) : String(v) }))),
  );
}

function legendSwatch(kind, state) {
  const svg = s('svg', { class: 'legend-swatch', width: kind === 'node' ? 22 : 34, height: 22, 'aria-hidden': 'true' });
  if (kind === 'node') {
    const g = s('g', { class: `node st-${state}`, transform: 'translate(11 11)' }, svg);
    s('circle', { class: 'halo', r: 10 }, g);
    const sc = s('g', { class: 'scaler' }, g);
    s('circle', { class: 'body', r: 7 }, sc);
  } else if (kind === 'res') {
    const g = s('g', { class: `res ${state}` }, svg);
    s('path', { class: 'line', d: 'M3,11 L31,11' }, g);
  } else {
    const g = s('g', { class: `edge st-${state}` }, svg);
    s('path', { class: 'line', d: 'M3,11 L31,11' }, g);
  }
  return svg;
}

export function renderLegend(container, algo, lang, { residual = false } = {}) {
  const items = [];
  const item = (swatch, label) => h('li', {}, swatch, h('span', { text: label }));
  items.push(item(legendSwatch('node', 'none'), t(lang, 'legendUnvisited')));
  for (const st of algo.legend.nodes || []) if (NODE_STATES[st]) items.push(item(legendSwatch('node', st), tr(lang, NODE_STATES[st])));
  for (const st of algo.legend.edges || []) if (EDGE_STATES[st]) items.push(item(legendSwatch('edge', st), tr(lang, EDGE_STATES[st])));
  if (residual) {
    items.push(item(legendSwatch('res', 'fwdres'), t(lang, 'legendResidual')));
    items.push(item(legendSwatch('res', 'back'), t(lang, 'legendResidualBack')));
  }
  container.replaceChildren(...items);
}
