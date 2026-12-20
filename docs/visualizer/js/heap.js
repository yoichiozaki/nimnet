// Binary min-heap with a user supplied comparator. Used by Dijkstra, A*, Prim...

export class MinHeap {
  constructor(compare) {
    this.compare = compare;
    this.items = [];
  }

  get size() {
    return this.items.length;
  }

  peek() {
    return this.items[0];
  }

  push(item) {
    const a = this.items;
    a.push(item);
    let i = a.length - 1;
    while (i > 0) {
      const p = (i - 1) >> 1;
      if (this.compare(a[i], a[p]) >= 0) break;
      [a[i], a[p]] = [a[p], a[i]];
      i = p;
    }
  }

  pop() {
    const a = this.items;
    if (a.length === 0) return undefined;
    const top = a[0];
    const last = a.pop();
    if (a.length > 0) {
      a[0] = last;
      let i = 0;
      for (;;) {
        const l = 2 * i + 1;
        const r = l + 1;
        let m = i;
        if (l < a.length && this.compare(a[l], a[m]) < 0) m = l;
        if (r < a.length && this.compare(a[r], a[m]) < 0) m = r;
        if (m === i) break;
        [a[i], a[m]] = [a[m], a[i]];
        i = m;
      }
    }
    return top;
  }

  /** Contents in ascending order (for display only; does not modify the heap). */
  sorted() {
    return this.items.slice().sort(this.compare);
  }

  /** The k smallest entries in ascending order, in O(k log k) (for display only). */
  smallest(k) {
    const a = this.items;
    if (a.length <= k) return this.sorted();
    const out = [];
    const frontier = new MinHeap((i, j) => this.compare(a[i], a[j]));
    frontier.push(0);
    while (out.length < k && frontier.size) {
      const i = frontier.pop();
      out.push(a[i]);
      if (2 * i + 1 < a.length) frontier.push(2 * i + 1);
      if (2 * i + 2 < a.length) frontier.push(2 * i + 2);
    }
    return out;
  }
}
