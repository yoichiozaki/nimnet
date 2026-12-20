// Frame recorder: algorithms mutate a small "visual state" and call snap() to
// append an immutable frame. Frames are plain frozen objects, independent of
// the DOM, so the algorithms can be unit tested in Node.
//
// Frame shape:
// {
//   index, line,                 // pseudocode line (0-based) to highlight
//   msg: {en, ja},               // narration
//   nodeStates: {id: state},     // CSS state classes (see render.js / legend)
//   edgeStates: {edgeKey: state},
//   nodeLabels: {id: text},      // small badge under a node (distance, d/f, ...)
//   nodeColors: {id: int},       // categorical colour index (communities, colouring...)
//   nodeScale: {id: number},     // node size multiplier (PageRank)
//   edgeLabels: {edgeKey: text}, // replaces the weight label (e.g. flow "3/5")
//   ds: [...],                   // data-structure views (queue, stack, pq, table, ...)
//   metrics: {key: value},       // counters shown under the canvas
//   extra: {...}                 // algorithm specific (e.g. residual arcs)
// }

import { deepFreeze } from './util.js';

export const MAX_FRAMES = 4000;
export const MIN_FRAME_BUDGET = 250;
/** Roughly (nodes + edges) × frames; bounds the recording time on dense graphs. */
export const FRAME_WORK = 1_000_000;

/** How many frames to record for a graph: fewer for big, dense graphs. */
export function frameBudget(graph) {
  const size = graph ? (graph.order || 0) + (graph.size || 0) : 0;
  return Math.max(MIN_FRAME_BUDGET, Math.min(MAX_FRAMES, Math.floor(FRAME_WORK / Math.max(1, size))));
}

/** The per-frame visual maps. Algorithms may read them but mutate only via the methods below. */
const MAPS = ['nodeStates', 'edgeStates', 'nodeLabels', 'nodeColors', 'nodeScale', 'edgeLabels', 'metrics'];

export class Recorder {
  constructor(graph, { maxFrames = frameBudget(graph) } = {}) {
    this.g = graph;
    this.frames = [];
    this.maxFrames = Math.max(2, maxFrames);
    this.truncated = false;
    this.pending = null;
    for (const m of MAPS) this[m] = {};
    // Copy-on-write: consecutive frames share a frozen copy of every map that
    // did not change in between, so snapshots of large graphs stay cheap.
    this.shared = {};
    this.dirty = new Set(MAPS);
    this.dsFn = () => [];
    this.extraFn = () => ({});
  }

  /** Frozen copy of a visual map, reused while it is unchanged. */
  sharedCopy(name) {
    if (this.dirty.has(name)) {
      this.shared[name] = Object.freeze({ ...this[name] });
      this.dirty.delete(name);
    }
    return this.shared[name];
  }

  build(index, line, msg) {
    return deepFreeze({
      index,
      line,
      msg: { en: msg.en, ja: msg.ja },
      nodeStates: this.sharedCopy('nodeStates'),
      edgeStates: this.sharedCopy('edgeStates'),
      nodeLabels: this.sharedCopy('nodeLabels'),
      nodeColors: this.sharedCopy('nodeColors'),
      nodeScale: this.sharedCopy('nodeScale'),
      edgeLabels: this.sharedCopy('edgeLabels'),
      ds: this.dsFn(),
      metrics: this.sharedCopy('metrics'),
      extra: this.extraFn() || {},
    });
  }

  /** Display label of a node. */
  L(id) {
    return this.g.label(id);
  }

  key(u, v) {
    return this.g.key(u, v);
  }

  /** Set (or delete, for null/undefined) one entry of a visual map. */
  setIn(name, key, value) {
    const map = this[name];
    if (value === null || value === undefined) {
      if (!Object.hasOwn(map, key)) return this;
      delete map[key];
    } else {
      if (Object.hasOwn(map, key) && map[key] === value) return this;
      map[key] = value;
    }
    this.dirty.add(name);
    return this;
  }

  node(id, state) {
    return this.setIn('nodeStates', id, state);
  }

  edge(u, v, state) {
    return this.edgeByKey(this.key(u, v), state);
  }

  edgeByKey(key, state) {
    return this.setIn('edgeStates', key, state);
  }

  label(id, text) {
    return this.setIn('nodeLabels', id, text === null || text === undefined ? text : String(text));
  }

  color(id, c) {
    return this.setIn('nodeColors', id, c);
  }

  scale(id, s) {
    return this.setIn('nodeScale', id, s);
  }

  edgeLabel(u, v, text) {
    return this.setIn('edgeLabels', this.key(u, v), text === null || text === undefined ? text : String(text));
  }

  metric(name, value) {
    return this.setIn('metrics', name, value);
  }

  /** Register a function returning the current data-structure views. */
  setDS(fn) {
    this.dsFn = fn;
    return this;
  }

  /** Register a function returning extra per-frame data. */
  setExtra(fn) {
    this.extraFn = fn;
    return this;
  }

  /** False once the frame budget is used up: skip purely visual bookkeeping. */
  get recording() {
    return this.frames.length < this.maxFrames - 1;
  }

  /** Append an immutable snapshot of the current visual state. */
  snap(line, msg) {
    if (this.recording) {
      this.frames.push(this.build(this.frames.length, line, msg));
    } else {
      // Keep time and memory bounded on huge inputs: only remember the newest
      // step; finish() renders it so the final state is always visible.
      this.truncated = true;
      this.pending = { line, msg: { en: msg.en, ja: msg.ja } };
    }
    return this;
  }

  /**
   * Close the recording and return {frames, result}. `mapColor` optionally
   * renumbers categorical colours in every frame (used so that the final
   * communities get the most distinguishable palette entries).
   */
  finish(result, { mapColor } = {}) {
    if (this.pending) {
      this.frames.push(this.build(this.frames.length, this.pending.line, this.pending.msg));
      this.pending = null;
    }
    let frames = this.frames;
    if (mapColor) {
      const cache = new Map();
      const remap = (obj) => {
        if (!cache.has(obj)) {
          const out = {};
          for (const [k, v] of Object.entries(obj)) out[k] = mapColor(v);
          cache.set(obj, Object.freeze(out));
        }
        return cache.get(obj);
      };
      frames = frames.map((f) => {
        const ds = f.ds.map((d) => (d.kind === 'sets' ? { ...d, sets: d.sets.map((s) => ({ ...s, color: mapColor(s.color) })) } : d));
        return deepFreeze({ ...f, nodeColors: remap(f.nodeColors), ds });
      });
    }
    return { frames: Object.freeze(frames), result, truncated: this.truncated };
  }
}

// ---------------------------------------------------------------------------
// Builders for data-structure views (kept tiny so frames stay compact).

/** Ordered collection of nodes: kind = 'queue' | 'stack' | 'list'. */
export const dsNodes = (kind, title, items, extra = {}) => ({ kind, title, items: items.slice(), ...extra });

/** How many priority-queue entries a frame keeps for display (the panel shows fewer). */
export const PQ_VIEW = 40;

/**
 * Priority queue entries [{key, node, stale?}] already sorted for display.
 * `total` is the full queue size when only the first entries are passed.
 */
export const dsPQ = (title, entries, total = entries.length) => ({ kind: 'pq', title, items: entries, total: Math.max(total, entries.length) });

/** Table with header cells and rows [{cells, hl?, dim?}]. */
export const dsTable = (title, columns, rows) => ({ kind: 'table', title, columns, rows });

/** Key/value list [{label: {en, ja}, value}]. */
export const dsKV = (title, items) => ({ kind: 'kv', title, items });

/** Groups of nodes [{color, nodes, label?}] (components, communities...). */
export const dsSets = (title, sets) => ({ kind: 'sets', title, sets });

/** Line chart of a numeric series. */
export const dsChart = (title, series, { log = false, yLabel = '' } = {}) => ({ kind: 'chart', title, series: series.slice(), log, yLabel });

/** Union-find forest: parent map {id: parentId}, roots point to themselves. */
export const dsForest = (title, parent, highlight = []) => ({ kind: 'forest', title, parent: { ...parent }, highlight: highlight.slice() });
