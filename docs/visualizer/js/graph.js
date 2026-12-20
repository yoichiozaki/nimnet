// Graph model shared by the editor, the renderer and the algorithms.
// Nodes have integer ids (so the graph maps 1:1 onto NimNet's Graph[int]),
// a position in "world" coordinates and an optional label.
// Simple graphs only: no self-loops, no parallel edges (antiparallel arcs are
// allowed in directed graphs).

import { byNumber } from './util.js';

export class Graph {
  constructor({ directed = false, weighted = false } = {}) {
    this.directed = !!directed;
    this.weighted = !!weighted;
    /** @type {Map<number, {id:number,x:number,y:number,label?:string}>} */
    this.nodes = new Map();
    /** @type {Map<string, {u:number,v:number,w:number}>} */
    this.edges = new Map();
    this.nextId = 0;
  }

  static edgeKey(u, v, directed) {
    if (directed) return `${u}>${v}`;
    return u < v ? `${u}-${v}` : `${v}-${u}`;
  }

  key(u, v) {
    return Graph.edgeKey(u, v, this.directed);
  }

  get order() {
    return this.nodes.size;
  }

  get size() {
    return this.edges.size;
  }

  hasNode(id) {
    return this.nodes.has(id);
  }

  node(id) {
    return this.nodes.get(id);
  }

  /** Display label of a node (its label or its id). */
  label(id) {
    const n = this.nodes.get(id);
    return n && n.label ? n.label : String(id);
  }

  addNode({ id, x = 0, y = 0, label } = {}) {
    if (id === undefined || id === null) id = this.nextId;
    if (!Number.isInteger(id) || id < 0) throw new Error(`invalid node id: ${id}`);
    if (this.nodes.has(id)) throw new Error(`duplicate node id: ${id}`);
    const n = { id, x: Number(x) || 0, y: Number(y) || 0 };
    if (label !== undefined && label !== null && String(label) !== '') n.label = String(label);
    this.nodes.set(id, n);
    if (id >= this.nextId) this.nextId = id + 1;
    return id;
  }

  removeNode(id) {
    if (!this.nodes.delete(id)) return false;
    for (const [k, e] of this.edges) if (e.u === id || e.v === id) this.edges.delete(k);
    return true;
  }

  moveNode(id, x, y) {
    const n = this.nodes.get(id);
    if (n) {
      n.x = x;
      n.y = y;
    }
  }

  /** Add (or update the weight of) an edge. Returns its key, or null for self-loops/unknown nodes. */
  addEdge(u, v, w = 1) {
    if (u === v || !this.nodes.has(u) || !this.nodes.has(v)) return null;
    const weight = Number(w);
    const k = this.key(u, v);
    const [a, b] = this.directed || u < v ? [u, v] : [v, u];
    this.edges.set(k, { u: a, v: b, w: Number.isFinite(weight) ? weight : 1 });
    return k;
  }

  hasEdge(u, v) {
    return this.edges.has(this.key(u, v));
  }

  getEdge(u, v) {
    return this.edges.get(this.key(u, v));
  }

  removeEdge(u, v) {
    return this.edges.delete(this.key(u, v));
  }

  setWeight(u, v, w) {
    const e = this.getEdge(u, v);
    if (e && Number.isFinite(Number(w))) e.w = Number(w);
  }

  /** Effective weight used by algorithms: the stored weight, or 1 for unweighted graphs. */
  weightOf(e) {
    return this.weighted ? e.w : 1;
  }

  nodeIds() {
    return [...this.nodes.keys()].sort(byNumber);
  }

  /** Edges sorted by (u, v). */
  edgeList() {
    return [...this.edges.values()].sort((a, b) => a.u - b.u || a.v - b.v);
  }

  /** Directed arcs {u, v, w, key}: every edge once for digraphs, both orientations for graphs. */
  arcs() {
    const out = [];
    for (const e of this.edgeList()) {
      const key = this.key(e.u, e.v);
      const w = this.weightOf(e);
      out.push({ u: e.u, v: e.v, w, key });
      if (!this.directed) out.push({ u: e.v, v: e.u, w, key });
    }
    return out;
  }

  /** Map id -> sorted out-neighbours [{v, w, key}] (all neighbours for undirected graphs). */
  adjacency() {
    const adj = new Map();
    for (const id of this.nodeIds()) adj.set(id, []);
    for (const a of this.arcs()) adj.get(a.u).push({ v: a.v, w: a.w, key: a.key });
    for (const list of adj.values()) list.sort((x, y) => x.v - y.v);
    return adj;
  }

  /** Map id -> sorted in-neighbours [{v: predecessor, w, key}]. Same as adjacency() if undirected. */
  reverseAdjacency() {
    if (!this.directed) return this.adjacency();
    const adj = new Map();
    for (const id of this.nodeIds()) adj.set(id, []);
    for (const a of this.arcs()) adj.get(a.v).push({ v: a.u, w: a.w, key: a.key });
    for (const list of adj.values()) list.sort((x, y) => x.v - y.v);
    return adj;
  }

  /** Total degree (in + out for digraphs). */
  degree(id) {
    let d = 0;
    for (const e of this.edges.values()) if (e.u === id || e.v === id) d++;
    return d;
  }

  /**
   * Switch between directed and undirected. Undirected -> directed keeps one arc
   * per edge, oriented from the lower to the higher id. Directed -> undirected
   * merges antiparallel arcs (keeping the smaller weight).
   */
  setDirected(directed) {
    directed = !!directed;
    if (directed === this.directed) return;
    const old = this.edgeList();
    this.directed = directed;
    this.edges.clear();
    for (const e of old) {
      const existing = this.getEdge(e.u, e.v);
      if (existing) existing.w = Math.min(existing.w, e.w);
      else this.addEdge(e.u, e.v, e.w);
    }
  }

  clone() {
    return Graph.fromJSON(this.toJSON());
  }

  toJSON() {
    return {
      directed: this.directed,
      weighted: this.weighted,
      nodes: this.nodeIds().map((id) => {
        const n = this.nodes.get(id);
        const o = { id, x: n.x, y: n.y };
        if (n.label) o.label = n.label;
        return o;
      }),
      edges: this.edgeList().map((e) => ({ u: e.u, v: e.v, w: e.w })),
    };
  }

  static fromJSON(obj) {
    if (!obj || typeof obj !== 'object') throw new Error('graph JSON must be an object');
    const g = new Graph({ directed: obj.directed, weighted: obj.weighted });
    if (!Array.isArray(obj.nodes) || !Array.isArray(obj.edges)) throw new Error('graph JSON needs nodes and edges arrays');
    for (const n of obj.nodes) {
      const x = Number(n.x ?? 0);
      const y = Number(n.y ?? 0);
      g.addNode({ id: Number(n.id), x: Number.isFinite(x) ? x : 0, y: Number.isFinite(y) ? y : 0, label: n.label });
    }
    for (const e of obj.edges) {
      const u = Number(e.u);
      const v = Number(e.v);
      if (!g.hasNode(u) || !g.hasNode(v)) throw new Error(`edge references unknown node: ${u}-${v}`);
      if (g.addEdge(u, v, e.w ?? 1) === null) throw new Error(`invalid edge: ${u}-${v}`);
    }
    return g;
  }
}

// ---------------------------------------------------------------------------
// Compact, URL-safe encoding used for "Share" links (#g=...&a=...).

function utf8ToBase64Url(text) {
  const bytes = new TextEncoder().encode(text);
  let bin = '';
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function base64UrlToUtf8(b64) {
  const s = b64.replace(/-/g, '+').replace(/_/g, '/');
  const padded = s + '='.repeat((4 - (s.length % 4)) % 4);
  const bin = atob(padded);
  const bytes = Uint8Array.from(bin, (c) => c.charCodeAt(0));
  return new TextDecoder().decode(bytes);
}

/** Encode a graph as a compact base64url string (positions rounded to integers). */
export function encodeGraph(g) {
  const compact = {
    d: g.directed ? 1 : 0,
    w: g.weighted ? 1 : 0,
    n: g.nodeIds().map((id) => {
      const n = g.node(id);
      const row = [id, Math.round(n.x), Math.round(n.y)];
      if (n.label) row.push(n.label);
      return row;
    }),
    e: g.edgeList().map((e) => [e.u, e.v, e.w]),
  };
  return utf8ToBase64Url(JSON.stringify(compact));
}

/** Upper bounds for graphs decoded from (untrusted) share links. */
export const SHARE_LIMITS = { nodes: 500, edges: 5000, label: 40 };

export function decodeGraph(str) {
  const c = JSON.parse(base64UrlToUtf8(str));
  if (!c || typeof c !== 'object' || Array.isArray(c)) throw new Error('invalid graph encoding');
  const nodes = c.n || [];
  const edges = c.e || [];
  if (!Array.isArray(nodes) || !Array.isArray(edges)) throw new Error('invalid graph encoding');
  if (nodes.length > SHARE_LIMITS.nodes || edges.length > SHARE_LIMITS.edges) throw new Error('graph too large');
  if (nodes.some((n) => !Array.isArray(n) || !Number.isInteger(n[0]) || n[0] < 0 || n[0] > 1e9)) throw new Error('invalid node id');
  if (edges.some((e) => !Array.isArray(e))) throw new Error('invalid edge');
  return Graph.fromJSON({
    directed: !!c.d,
    weighted: !!c.w,
    nodes: nodes.map(([id, x, y, label]) => ({ id, x, y, label: label === undefined || label === null ? undefined : String(label).slice(0, SHARE_LIMITS.label) })),
    edges: edges.map(([u, v, w]) => ({ u, v, w })),
  });
}

/**
 * Encode the shareable app state into a URL hash (without the leading '#').
 * An unmodified example graph is stored by its preset id (`p`, plus numeric
 * params `pp=n:12,seed:3`) instead of the full graph (`g`).
 */
export function encodeState({ graph, preset, presetParams, algo, source, target, options, lang }) {
  const p = new URLSearchParams();
  if (algo) p.set('a', algo);
  if (preset) {
    p.set('p', preset);
    const pp = Object.entries(presetParams || {}).filter(([, v]) => Number.isFinite(Number(v)));
    if (pp.length) p.set('pp', pp.map(([k, v]) => `${k}:${Number(v)}`).join(','));
  } else if (graph) {
    p.set('g', encodeGraph(graph));
  }
  if (source !== undefined && source !== null) p.set('s', String(source));
  if (target !== undefined && target !== null) p.set('t', String(target));
  if (options && Object.keys(options).length) p.set('o', utf8ToBase64Url(JSON.stringify(options)));
  if (lang) p.set('l', lang);
  return p.toString();
}

/** Inverse of encodeState. Invalid parts are ignored (returned as undefined). */
export function decodeState(hash) {
  const p = new URLSearchParams(String(hash || '').replace(/^#/, ''));
  const out = {};
  if (p.has('a')) out.algo = p.get('a');
  if (p.has('g')) {
    try {
      out.graph = decodeGraph(p.get('g'));
    } catch {
      out.graphError = true;
    }
  }
  if (p.has('p')) {
    out.preset = p.get('p');
    const params = {};
    for (const part of (p.get('pp') || '').split(',')) {
      const [k, v] = part.split(':');
      const n = Number(v);
      if (k && v !== undefined && v !== '' && Number.isFinite(n)) params[k] = n;
    }
    out.presetParams = params;
  }
  const num = (k) => {
    if (!p.has(k)) return undefined;
    const n = Number(p.get(k));
    return Number.isInteger(n) ? n : undefined;
  };
  out.source = num('s');
  out.target = num('t');
  if (p.has('o')) {
    try {
      const o = JSON.parse(base64UrlToUtf8(p.get('o')));
      if (o && typeof o === 'object' && !Array.isArray(o)) out.options = o;
    } catch {
      /* ignore malformed options */
    }
  }
  if (p.has('l')) out.lang = p.get('l') === 'ja' ? 'ja' : 'en';
  return out;
}
