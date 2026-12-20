// Small DOM-free helpers shared by the model, the algorithms and the UI.

/** A bilingual message. Every narration/UI text that algorithms emit uses it. */
export const M = (en, ja) => ({ en, ja });

/** Thrown by algorithms when the input graph is unsuitable (e.g. negative weights for Dijkstra). */
export class InputError extends Error {
  constructor(msg) {
    super(msg.en);
    this.name = 'InputError';
    this.msg = msg;
  }
}

/** Format a number for display: integers stay integers, others get up to `digits` decimals. */
export function fmt(x, digits = 3) {
  if (x === undefined || x === null) return '–';
  if (typeof x !== 'number') return String(x);
  if (Number.isNaN(x)) return 'NaN';
  if (x === Infinity) return '∞';
  if (x === -Infinity) return '−∞';
  if (Number.isInteger(x)) return x < 0 ? `−${-x}` : String(x);
  const s = Number(x.toFixed(digits)).toString();
  return s.startsWith('-') ? `−${s.slice(1)}` : s;
}

/** Recursively freeze plain objects/arrays (frames must be immutable). */
export function deepFreeze(value) {
  if (value && typeof value === 'object' && !Object.isFrozen(value)) {
    Object.freeze(value);
    for (const key of Object.keys(value)) deepFreeze(value[key]);
  }
  return value;
}

/** Numeric comparison used for deterministic ordering of node ids. */
export const byNumber = (a, b) => a - b;

export function clamp(x, lo, hi) {
  return Math.min(hi, Math.max(lo, x));
}

/** Tolerance for floating point comparisons in algorithms. */
export const EPS = 1e-9;
