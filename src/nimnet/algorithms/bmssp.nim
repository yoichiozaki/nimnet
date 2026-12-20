## Sorting-barrier-breaking single-source shortest paths (BMSSP).
##
## Implementation of the deterministic SSSP algorithm of
## Ran Duan, Jiayi Mao, Xiao Mao, Xinkai Shu and Longhui Yin,
## "Breaking the Sorting Barrier for Directed Single-Source Shortest Paths",
## STOC 2025 (best paper), arXiv:2504.17033.
##
## The algorithm solves SSSP on directed graphs with non-negative real edge
## weights in `O(m log^(2/3) n)` time in the comparison-addition model, the
## first bound below Dijkstra's `O(m + n log n)` on sparse graphs. Instead of
## keeping a totally ordered frontier, it recursively solves *bounded
## multi-source shortest path* sub-problems:
##
## * `BMSSP(l, B, S)` (Algorithm 3) completes every vertex whose shortest path
##   passes through the frontier `S` and whose distance is below the bound `B`,
##   or stops early ("partial execution") with a smaller bound `B'` once it has
##   completed `Θ(k·2^(l·t))` vertices. Level `l` splits the work into pieces
##   of about `2^((l-1)·t)` frontier vertices obtained with `Pull` from the
##   block-based partial-sorting structure `D` of Lemma 3.3.
## * `FindPivots(B, S)` (Algorithm 1) runs `k` Bellman-Ford-like relaxation
##   rounds from `S`; only the roots of shortest-path-forest subtrees with at
##   least `k` vertices ("pivots") are handed to the recursion, which shrinks
##   the frontier by a factor of `k`.
## * The base case (Algorithm 2, `l = 0`) is a Dijkstra run from a single
##   vertex that stops after `k + 1` vertices.
## * `D` (Lemma 3.3) keeps two sequences of blocks of at most `M` items:
##   `D0` for batch-prepended items and `D1` for inserted items, whose block
##   upper bounds are indexed by a balanced search tree (a treap here). It
##   supports `Insert` in amortised `O(log(N/M))`, `BatchPrepend` of `L`
##   items in `O(L·log(L/M))` and `Pull` of the `M` smallest items with a
##   separating bound in amortised `O(M)`. Medians are found with an
##   introselect (median-of-three quickselect with a sorting fallback), i.e.
##   expected linear time instead of the worst-case linear selection used in
##   the paper.
##
## Parameters follow the paper: `k = ⌊log^(1/3) n⌋`, `t = ⌊log^(2/3) n⌋`
## (base-2 logarithms, both at least 1) and the top-level call is
## `BMSSP(⌈log n / t⌉, ∞, {s})`; the level is raised further if needed so that
## `k·2^(l·t) > n`, which guarantees a successful top-level execution. The
## recursion depth is only `O(log n / t) = O(log^(1/3) n)`.
##
## **Ties (Assumption 2.1).** The paper assumes all path lengths are distinct
## and shows how to enforce this with a lexicographic order on paths. Here
## every tentative distance is the triple `(length, hops, vertex index)`
## compared lexicographically, where `hops` counts the trailing edges of the
## path that did not strictly increase its floating-point length (for exact
## arithmetic: the trailing run of zero-weight edges). Distinct vertices
## therefore never compare equal, labels strictly increase along every edge
## (so predecessor pointers always form a forest, also across zero-weight
## cycles) and, unlike a plain total hop count, the order stays monotone
## under floating-point rounding. Correctness thus never depends on distinct
## lengths.
##
## **Clarifications of the pseudo-code.** Two details of Algorithm 3 are made
## explicit here:
##
## * `D` may still hold a vertex with an outdated, larger label after a
##   recursive call has already completed it (`Insert` only ever lowers
##   labels). Such stale entries are dropped right after `Pull`, so every
##   vertex is completed and returned exactly once; if nothing remains, the
##   recursive call is skipped and `B'_i = B_i`.
## * If `D` becomes empty, the execution is successful and returns `B' = B`
##   even when the last sub-call was partial; returning `min(B'_i, B)` there
##   would wrongly leave the vertices with labels in `[B'_i, B)` incomplete.
##
## **Constant-degree transformation.** The analysis assumes constant in- and
## out-degrees, obtained by replacing every vertex `v` by a zero-weight cycle
## with one node `x_vw` per neighbour `w` and every edge `(u, v)` by
## `x_uv -> x_vu` (Section 2). Pass `constantDegree = true` to run on this
## `O(m)`-vertex graph exactly as analysed; the predecessor of `v` is then the
## owner of the predecessor of the cycle node of `v` with the smallest label.
## The default practical variant skips the transformation: it computes the
## same distances, but the `O(m log^(2/3) n)` bound is then only guaranteed
## for bounded degrees.
##
## **Practical performance.** The algorithm is of theoretical significance;
## its constant factors (k relaxation rounds per level, the block structure,
## repeated edge relaxations on every recursion level) outweigh the
## `log^(1/3) n` saving at every size that fits in memory. On random sparse
## digraphs (`m = 4n`, `n = 10^4 .. 10^6`) the default variant is about
## 1.3–1.6 times slower than a binary-heap Dijkstra on the same compact
## representation, and `constantDegree = true` about 10–20 times slower.
## Prefer `dijkstraPath`, `singleSourceDijkstra` and friends for production
## use.
##
## Unreachable nodes are omitted from the results (the convention of
## `singleSourceDijkstra`), edges with weight `+Inf` are ignored and self-loops
## never lie on a shortest path. Negative or NaN weights raise
## `NimNetUnfeasible`.

import std/[tables, math, algorithm]
import ../types
import ../graph
import ../digraph

# =============================================================================
# Totally ordered labels (Assumption 2.1)
# =============================================================================

type
  Key = object
    ## Label (tentative distance) of vertex `v`: compared as (d, h, v).
    d: float
    h: int32
    v: int32

const
  infKey = Key(d: Inf, h: high(int32), v: high(int32))
  noBlock = -1'i32
  pendingBlock = -2'i32
  deadVertex = -1'i32

func `<`(a, b: Key): bool {.inline.} =
  if a.d != b.d: a.d < b.d
  elif a.h != b.h: a.h < b.h
  else: a.v < b.v

func keyCmp(a, b: Key): int =
  if a < b: -1
  elif b < a: 1
  else: 0

proc selectKth(a: var seq[Key]; lo0, hi0, k: int) =
  ## Reorders `a[lo0 ..< hi0]` so that `a[k]` is its element of rank
  ## `k - lo0`, with smaller items before and larger items after it.
  ## Median-of-three quickselect with a sorting fallback (introselect).
  var lo = lo0
  var hi = hi0 - 1
  var budget = 8
  var span = hi0 - lo0
  while span > 1:
    budget += 2
    span = span shr 1
  while hi > lo:
    if budget == 0:
      sort(a.toOpenArray(lo, hi), keyCmp)
      return
    dec budget
    let mid = lo + (hi - lo) div 2
    if a[mid] < a[lo]: swap(a[mid], a[lo])
    if a[hi] < a[lo]: swap(a[hi], a[lo])
    if a[hi] < a[mid]: swap(a[hi], a[mid])
    let pivot = a[mid]
    var i = lo
    var j = hi
    while i <= j:
      while a[i] < pivot: inc i
      while pivot < a[j]: dec j
      if i <= j:
        swap(a[i], a[j])
        inc i
        dec j
    if k <= j: hi = j
    elif k >= i: lo = i
    else: return

# =============================================================================
# Lemma 3.3: block-based partial sorting structure D
# =============================================================================

type
  DsBlock = object
    items: seq[Key]          ## dead items have `v == deadVertex`
    live: int
    ub: Key                  ## upper bound (D1 blocks only)
    prev, next: int32
    inD1: bool
    sentinel: bool           ## the D1 block whose upper bound is B

  DsSlot = object
    v, blk, pos: int32

  TreapNode = object
    key: Key
    blk: int32
    prio: uint32
    left, right: int32

  PartialSorter = object
    m: int
    bound: Key
    count: int
    blocks: seq[DsBlock]
    usedBlocks: int
    freeBlocks: seq[int32]
    d0Head, d1Head: int32
    loc: seq[int32]          ## vertex -> slot index or -1
    slots: seq[DsSlot]
    nodes: seq[TreapNode]
    freeNodes: seq[int32]
    root: int32
    rng: uint32
    tmp: seq[Key]
    ranges: seq[(int, int)]

proc initPartialSorter(capacity: int): PartialSorter =
  result.loc = newSeq[int32](capacity)
  for i in 0 ..< capacity: result.loc[i] = -1
  result.root = -1
  result.d0Head = -1
  result.d1Head = -1
  result.rng = 0x9E3779B9'u32

proc nextPrio(s: var PartialSorter): uint32 =
  var x = s.rng
  x = x xor (x shl 13)
  x = x xor (x shr 17)
  x = x xor (x shl 5)
  s.rng = x
  x

func nodeBefore(n: TreapNode; key: Key; blk: int32): bool {.inline.} =
  n.key < key or (not (key < n.key) and n.blk < blk)

proc treapSplit(s: var PartialSorter; x: int32; key: Key;
                blk: int32): (int32, int32) =
  ## Splits the subtree at `x` into nodes `< (key, blk)` and `>= (key, blk)`.
  if x < 0: return (-1'i32, -1'i32)
  if nodeBefore(s.nodes[x], key, blk):
    let (a, b) = treapSplit(s, s.nodes[x].right, key, blk)
    s.nodes[x].right = a
    result = (x, b)
  else:
    let (a, b) = treapSplit(s, s.nodes[x].left, key, blk)
    s.nodes[x].left = b
    result = (a, x)

proc treapMerge(s: var PartialSorter; a, b: int32): int32 =
  if a < 0: return b
  if b < 0: return a
  if s.nodes[a].prio > s.nodes[b].prio:
    s.nodes[a].right = treapMerge(s, s.nodes[a].right, b)
    result = a
  else:
    s.nodes[b].left = treapMerge(s, a, s.nodes[b].left)
    result = b

proc treapInsert(s: var PartialSorter; key: Key; blk: int32) =
  var id: int32
  if s.freeNodes.len > 0:
    id = s.freeNodes.pop()
  else:
    id = s.nodes.len.int32
    s.nodes.add TreapNode()
  s.nodes[id] = TreapNode(key: key, blk: blk, prio: s.nextPrio(),
                          left: -1, right: -1)
  let (a, b) = treapSplit(s, s.root, key, blk)
  s.root = treapMerge(s, treapMerge(s, a, id), b)

proc treapErase(s: var PartialSorter; key: Key; blk: int32) =
  let (a, b) = treapSplit(s, s.root, key, blk)
  let (mid, c) = treapSplit(s, b, key, blk + 1)
  if mid >= 0: s.freeNodes.add mid
  s.root = treapMerge(s, a, c)

proc treapLowerBound(s: PartialSorter; key: Key): int32 =
  ## Block with the smallest upper bound `>= key`, or -1.
  result = -1
  var x = s.root
  while x >= 0:
    if s.nodes[x].key < key:
      x = s.nodes[x].right
    else:
      result = s.nodes[x].blk
      x = s.nodes[x].left

proc allocBlock(s: var PartialSorter): int32 =
  if s.freeBlocks.len > 0:
    result = s.freeBlocks.pop()
  else:
    if s.usedBlocks == s.blocks.len:
      s.blocks.add DsBlock()
    result = s.usedBlocks.int32
    inc s.usedBlocks
  s.blocks[result].items.setLen 0
  s.blocks[result].live = 0
  s.blocks[result].prev = -1
  s.blocks[result].next = -1
  s.blocks[result].inD1 = false
  s.blocks[result].sentinel = false

proc unlink(s: var PartialSorter; b: int32) =
  let p = s.blocks[b].prev
  let nx = s.blocks[b].next
  if p >= 0:
    s.blocks[p].next = nx
  elif s.blocks[b].inD1:
    s.d1Head = nx
  else:
    s.d0Head = nx
  if nx >= 0: s.blocks[nx].prev = p

proc dropBlock(s: var PartialSorter; b: int32) =
  if s.blocks[b].sentinel:
    s.blocks[b].items.setLen 0
    return
  s.unlink(b)
  if s.blocks[b].inD1:
    s.treapErase(s.blocks[b].ub, b)
  s.blocks[b].items.setLen 0
  s.freeBlocks.add b

proc reset(s: var PartialSorter; m: int; bound: Key) =
  ## `Initialize(M, B)`: empties the structure in time proportional to the
  ## number of keys used since the previous reset.
  for sl in s.slots: s.loc[sl.v] = -1
  s.slots.setLen 0
  s.usedBlocks = 0
  s.freeBlocks.setLen 0
  s.nodes.setLen 0
  s.freeNodes.setLen 0
  s.root = -1
  s.count = 0
  s.m = max(1, m)
  s.bound = bound
  s.d0Head = -1
  let b = s.allocBlock()
  s.blocks[b].ub = bound
  s.blocks[b].inD1 = true
  s.blocks[b].sentinel = true
  s.d1Head = b
  s.treapInsert(bound, b)

proc removeAt(s: var PartialSorter; si: int32) =
  let b = s.slots[si].blk
  let p = s.slots[si].pos
  s.blocks[b].items[p].v = deadVertex
  dec s.blocks[b].live
  dec s.count
  s.slots[si].blk = noBlock
  if s.blocks[b].live == 0: s.dropBlock(b)

proc compact(s: var PartialSorter; b: int32) =
  var j = 0
  for i in 0 ..< s.blocks[b].items.len:
    let it = s.blocks[b].items[i]
    if it.v != deadVertex:
      s.blocks[b].items[j] = it
      s.slots[s.loc[it.v]].pos = j.int32
      inc j
  s.blocks[b].items.setLen j

proc splitBlock(s: var PartialSorter; b: int32) =
  ## Splits an overfull D1 block around its median (Lemma 3.3, Split).
  s.compact(b)
  let total = s.blocks[b].items.len
  if total <= s.m: return
  let mid = total div 2
  selectKth(s.blocks[b].items, 0, total, mid)
  let nb = s.allocBlock()
  var ub = s.blocks[b].items[0]
  for i in 0 ..< mid:
    let it = s.blocks[b].items[i]
    if ub < it: ub = it
    s.blocks[nb].items.add it
    s.slots[s.loc[it.v]].blk = nb
    s.slots[s.loc[it.v]].pos = i.int32
  for i in mid ..< total:
    let it = s.blocks[b].items[i]
    s.blocks[b].items[i - mid] = it
    s.slots[s.loc[it.v]].pos = int32(i - mid)
  s.blocks[b].items.setLen total - mid
  s.blocks[b].live = total - mid
  s.blocks[nb].live = mid
  s.blocks[nb].ub = ub
  s.blocks[nb].inD1 = true
  # link nb right before b in D1
  let p = s.blocks[b].prev
  s.blocks[nb].prev = p
  s.blocks[nb].next = b
  if p >= 0: s.blocks[p].next = nb
  else: s.d1Head = nb
  s.blocks[b].prev = nb
  s.treapInsert(ub, nb)

proc insert(s: var PartialSorter; key: Key) =
  ## `Insert(<v, value>)`: keeps the smaller value if `v` is already present.
  let v = key.v
  var si = s.loc[v]
  if si >= 0:
    let blk = s.slots[si].blk
    if blk >= 0:
      if not (key < s.blocks[blk].items[s.slots[si].pos]): return
      s.removeAt(si)
  else:
    si = s.slots.len.int32
    s.slots.add DsSlot(v: v, blk: noBlock, pos: -1)
    s.loc[v] = si
  var b = s.treapLowerBound(key)
  if b < 0: b = s.d1Head
  s.blocks[b].items.add key
  inc s.blocks[b].live
  inc s.count
  s.slots[si].blk = b
  s.slots[si].pos = int32(s.blocks[b].items.len - 1)
  if s.blocks[b].items.len > s.m: s.splitBlock(b)

proc buildRanges(s: var PartialSorter; lo, hi, cap: int) =
  if hi - lo <= cap:
    s.ranges.add (lo, hi)
  else:
    let mid = (lo + hi) div 2
    selectKth(s.tmp, lo, hi, mid)
    s.buildRanges(lo, mid, cap)
    s.buildRanges(mid, hi, cap)

proc batchPrepend(s: var PartialSorter; list: openArray[Key]) =
  ## `BatchPrepend(L)`: every value of `list` must be smaller than every
  ## value currently stored; duplicate keys keep their smallest value.
  if list.len == 0: return
  s.tmp.setLen 0
  for key in list:
    let v = key.v
    var si = s.loc[v]
    if si >= 0:
      let blk = s.slots[si].blk
      if blk == pendingBlock:
        if key < s.tmp[s.slots[si].pos]: s.tmp[s.slots[si].pos] = key
        continue
      elif blk >= 0:
        if not (key < s.blocks[blk].items[s.slots[si].pos]): continue
        s.removeAt(si)
    else:
      si = s.slots.len.int32
      s.slots.add DsSlot(v: v, blk: noBlock, pos: -1)
      s.loc[v] = si
    s.slots[si].blk = pendingBlock
    s.slots[si].pos = s.tmp.len.int32
    s.tmp.add key
  s.ranges.setLen 0
  if s.tmp.len <= s.m:
    s.ranges.add (0, s.tmp.len)
  else:
    s.buildRanges(0, s.tmp.len, (s.m + 1) div 2)
  for r in countdown(s.ranges.len - 1, 0):
    let (lo, hi) = s.ranges[r]
    let nb = s.allocBlock()
    for i in lo ..< hi:
      let it = s.tmp[i]
      s.blocks[nb].items.add it
      s.slots[s.loc[it.v]].blk = nb
      s.slots[s.loc[it.v]].pos = int32(i - lo)
    s.blocks[nb].live = hi - lo
    s.count += hi - lo
    s.blocks[nb].next = s.d0Head
    if s.d0Head >= 0: s.blocks[s.d0Head].prev = nb
    s.d0Head = nb

proc collectBlock(s: var PartialSorter; b: int32): int =
  if s.blocks[b].items.len > 2 * s.blocks[b].live: s.compact(b)
  for it in s.blocks[b].items:
    if it.v != deadVertex: s.tmp.add it
  s.blocks[b].live

proc minOfBlock(s: PartialSorter; b: int32; x: var Key) =
  for it in s.blocks[b].items:
    if it.v != deadVertex and it < x: x = it

proc pull(s: var PartialSorter; outKeys: var seq[int32]): Key =
  ## `Pull()`: removes the (at most M) keys with the smallest values and
  ## returns a bound `x` with `max(pulled) < x <= min(remaining)` (`x = B`
  ## when nothing remains).
  outKeys.setLen 0
  s.tmp.setLen 0
  var c0 = 0
  var b = s.d0Head
  while b >= 0 and c0 < s.m:
    c0 += s.collectBlock(b)
    b = s.blocks[b].next
  let first0 = b
  var c1 = 0
  b = s.d1Head
  while b >= 0 and c1 < s.m:
    if s.blocks[b].live > 0: c1 += s.collectBlock(b)
    b = s.blocks[b].next
  while b >= 0 and s.blocks[b].live == 0: b = s.blocks[b].next
  let first1 = b
  if first0 < 0 and first1 < 0 and s.tmp.len <= s.m:
    for it in s.tmp:
      outKeys.add it.v
      s.removeAt(s.loc[it.v])
    return s.bound
  let take = min(s.m, s.tmp.len)
  if take < s.tmp.len: selectKth(s.tmp, 0, s.tmp.len, take - 1)
  for i in 0 ..< take:
    outKeys.add s.tmp[i].v
    s.removeAt(s.loc[s.tmp[i].v])
  result = s.bound
  for i in take ..< s.tmp.len:
    if s.tmp[i] < result: result = s.tmp[i]
  if first0 >= 0: s.minOfBlock(first0, result)
  if first1 >= 0: s.minOfBlock(first1, result)

# =============================================================================
# Public test/experimentation wrapper for D
# =============================================================================

type
  BmsspBlockQueue* = object
    ## The block-based partial-sorting structure of Lemma 3.3 in
    ## Duan, Mao, Mao, Shu & Yin, "Breaking the Sorting Barrier for Directed
    ## Single-Source Shortest Paths" (STOC 2025), as used internally by
    ## `bmsspShortestPathLengths`. Exposed mainly for testing and
    ## experimentation. Stores pairs of an integer key in `0 ..< capacity`
    ## and a float value below the bound `B`; pairs are ordered by
    ## `(value, key)`, so equal values are tie-broken by key.
    ds: PartialSorter
    capacity: int
    boundValue: float

proc initBmsspBlockQueue*(capacity, m: int; bound = Inf): BmsspBlockQueue =
  ## `Initialize(M, B)` of Lemma 3.3 for keys in `0 ..< capacity`, block
  ## size `m` (values below 1 are treated as 1) and value upper bound
  ## `bound`. `O(capacity)` time. Raises `ValueError` for a negative
  ## capacity or a NaN bound.
  if capacity < 0: raise newException(ValueError, "capacity must be non-negative")
  if bound != bound: raise newException(ValueError, "bound must not be NaN")
  result.ds = initPartialSorter(capacity)
  result.capacity = capacity
  result.boundValue = bound
  result.ds.reset(m, Key(d: bound, h: high(int32), v: high(int32)))

proc len*(q: BmsspBlockQueue): int =
  ## Number of stored key/value pairs. `O(1)`.
  q.ds.count

proc checkPair(q: BmsspBlockQueue; key: int; value: float) =
  if key < 0 or key >= q.capacity:
    raise newException(ValueError, "key out of range")
  if value != value or not (value < q.boundValue):
    raise newException(ValueError, "value must be smaller than the bound")

proc insert*(q: var BmsspBlockQueue; key: int; value: float) =
  ## `Insert`: adds `(key, value)`; if `key` is present the smaller value is
  ## kept. Amortised `O(max(1, log(N/M)))` for `N` insertions. Raises
  ## `ValueError` for an out-of-range key or a value not below the bound.
  q.checkPair(key, value)
  q.ds.insert(Key(d: value, h: 0, v: key.int32))

proc batchPrepend*(q: var BmsspBlockQueue; items: openArray[(int, float)]) =
  ## `BatchPrepend`: adds pairs whose values are all smaller than every
  ## value currently stored (precondition, not checked); duplicate keys keep
  ## their smallest value. Amortised `O(L·max(1, log(L/M)))` for `L` items.
  ## Raises `ValueError` for an out-of-range key or a value not below the
  ## bound.
  var keys = newSeqOfCap[Key](items.len)
  for (key, value) in items:
    q.checkPair(key, value)
    keys.add Key(d: value, h: 0, v: key.int32)
  q.ds.batchPrepend(keys)

proc pull*(q: var BmsspBlockQueue): tuple[keys: seq[int], sepValue: float,
                                          sepKey: int] =
  ## `Pull`: removes and returns the at most `M` keys with the smallest
  ## `(value, key)` pairs together with the separator `(sepValue, sepKey)`,
  ## the smallest remaining pair, so that every pulled pair is smaller and
  ## every remaining pair is not. When the queue becomes empty the separator
  ## is `(bound, -1)`. Amortised `O(M)`.
  var raw: seq[int32]
  let x = q.ds.pull(raw)
  result.keys = newSeq[int](raw.len)
  for i, v in raw: result.keys[i] = v.int
  if x.v == high(int32) and x.h == high(int32):
    result.sepValue = q.boundValue
    result.sepKey = -1
  else:
    result.sepValue = x.d
    result.sepKey = x.v.int

# =============================================================================
# BMSSP core on an index-based CSR graph
# =============================================================================

type
  StampSet = object
    mark: seq[int32]
    cur: int32

  LevelBuf = object
    pivots: seq[int32]
    wset: seq[int32]
    pulled: seq[int32]       ## frontier S handed to level - 1
    kbuf: seq[Key]

  BmsspCore = object
    n: int
    off: seq[int]
    nbr: seq[int32]
    wgt: seq[float]
    dist: seq[float]
    hop: seq[int32]
    pred: seq[int32]
    predW: seq[float]
    k, t: int
    sorters: seq[PartialSorter]
    sorterReady: seq[bool]
    lv: seq[LevelBuf]
    wPrev, wCur: seq[int32]
    inW, inRound, rootKnown, sizeKnown, inU0: StampSet
    rootOf, treeSize: seq[int32]
    heap: seq[Key]
    u0: seq[int32]
    outU: seq[int32]
    outIdx: seq[int32]
    path: seq[int32]

proc initStampSet(n: int): StampSet =
  StampSet(mark: newSeq[int32](n), cur: 0)

proc nextStamp(s: var StampSet) =
  if s.cur == high(int32):
    for i in 0 ..< s.mark.len: s.mark[i] = 0
    s.cur = 0
  inc s.cur

template marked(s: StampSet; v: int32): bool = s.mark[v] == s.cur
template setMark(s: var StampSet; v: int32) = s.mark[v] = s.cur

template keyOf(c: BmsspCore; x: int32): Key =
  Key(d: c.dist[x], h: c.hop[x], v: x)

func shiftCap(e: int): int {.inline.} =
  if e >= 50: 1 shl 50 else: 1 shl e

proc heapPush(h: var seq[Key]; x: Key) =
  h.add x
  var i = h.len - 1
  while i > 0:
    let p = (i - 1) div 2
    if h[i] < h[p]:
      swap(h[i], h[p])
      i = p
    else:
      break

proc heapPop(h: var seq[Key]): Key =
  result = h[0]
  let last = h.pop()
  let n = h.len
  if n > 0:
    h[0] = last
    var i = 0
    while true:
      let l = 2 * i + 1
      if l >= n: break
      var c = l
      if l + 1 < n and h[l + 1] < h[l]: c = l + 1
      if h[c] < h[i]:
        swap(h[c], h[i])
        i = c
      else:
        break

template relaxInto(c: var BmsspCore; u: int32; e: int;
                   onAccept: untyped) =
  ## Relaxes edge `e` out of `u` with the non-strict test of Remark 3.4
  ## (`d[u] + w <= d[v]`). Injects `v` and `cand` into `onAccept`.
  let du = c.dist[u]
  let v {.inject.} = c.nbr[e]
  let w = c.wgt[e]
  let nd = du + w
  let nh = if nd > du: 0'i32 else: c.hop[u] + 1
  if nd < c.dist[v] or (nd == c.dist[v] and nh <= c.hop[v]):
    c.dist[v] = nd
    c.hop[v] = nh
    c.pred[v] = u
    c.predW[v] = w
    let cand {.inject.} = Key(d: nd, h: nh, v: v)
    onAccept

proc isTight(c: BmsspCore; x, p: int32): bool {.inline.} =
  let dp = c.dist[p]
  let nd = dp + c.predW[x]
  let nh = if nd > dp: 0'i32 else: c.hop[p] + 1
  nd == c.dist[x] and nh == c.hop[x]

proc findPivots(c: var BmsspCore; l: int; bound: Key) =
  ## Algorithm 1 on `S = lv[l+1].pulled`; fills `lv[l].pivots` (P) and
  ## `lv[l].wset` (W).
  c.lv[l].pivots.setLen 0
  c.lv[l].wset.setLen 0
  c.inW.nextStamp()
  c.wPrev.setLen 0
  for x in c.lv[l + 1].pulled:
    if not c.inW.marked(x):
      c.inW.setMark(x)
      c.lv[l].wset.add x
    c.wPrev.add x
  let limit = c.k * c.lv[l + 1].pulled.len
  for round in 1 .. c.k:
    c.inRound.nextStamp()
    c.wCur.setLen 0
    for i in 0 ..< c.wPrev.len:
      let u = c.wPrev[i]
      for e in c.off[u] ..< c.off[u + 1]:
        c.relaxInto(u, e):
          if cand < bound:
            if not c.inRound.marked(v):
              c.inRound.setMark(v)
              c.wCur.add v
            if not c.inW.marked(v):
              c.inW.setMark(v)
              c.lv[l].wset.add v
    if c.lv[l].wset.len > limit:
      for x in c.lv[l + 1].pulled: c.lv[l].pivots.add x
      return
    swap(c.wPrev, c.wCur)
  # F = tight predecessor edges inside W (a forest, see Assumption 2.1).
  c.rootKnown.nextStamp()
  for i in 0 ..< c.lv[l].wset.len:
    var x = c.lv[l].wset[i]
    c.path.setLen 0
    while not c.rootKnown.marked(x):
      let p = c.pred[x]
      if p >= 0 and c.inW.marked(p) and c.isTight(x, p):
        c.path.add x
        x = p
      else:
        c.rootKnown.setMark(x)
        c.rootOf[x] = x
    let r = c.rootOf[x]
    for y in c.path:
      c.rootKnown.setMark(y)
      c.rootOf[y] = r
  c.sizeKnown.nextStamp()
  for i in 0 ..< c.lv[l].wset.len:
    let r = c.rootOf[c.lv[l].wset[i]]
    if not c.sizeKnown.marked(r):
      c.sizeKnown.setMark(r)
      c.treeSize[r] = 0
    inc c.treeSize[r]
  for x in c.lv[l + 1].pulled:
    if c.rootOf[x] == x and c.treeSize[x] >= c.k:
      c.lv[l].pivots.add x

proc emit(c: var BmsspCore; v: int32) {.inline.} =
  ## Appends a completed vertex to the shared output buffer unless it has
  ## already been output.
  if c.outIdx[v] < 0:
    c.outIdx[v] = c.outU.len.int32
    c.outU.add v

proc baseCase(c: var BmsspCore; bound: Key): Key =
  ## Algorithm 2: Dijkstra from the single vertex in `lv[1].pulled`,
  ## stopping after `k + 1` vertices. Appends U to `outU`.
  let x = c.lv[1].pulled[0]
  c.inU0.nextStamp()
  c.u0.setLen 0
  c.u0.add x
  c.inU0.setMark(x)
  c.heap.setLen 0
  c.heap.heapPush(c.keyOf(x))
  var sourceDone = false
  while c.heap.len > 0 and c.u0.len < c.k + 1:
    let e = c.heap.heapPop()
    let u = e.v
    if e.d != c.dist[u] or e.h != c.hop[u]: continue
    if c.inU0.marked(u):
      if u != x or sourceDone: continue
      sourceDone = true
    else:
      c.inU0.setMark(u)
      c.u0.add u
    for ei in c.off[u] ..< c.off[u + 1]:
      let du = c.dist[u]
      let v = c.nbr[ei]
      let w = c.wgt[ei]
      let nd = du + w
      let nh = if nd > du: 0'i32 else: c.hop[u] + 1
      if (nd < c.dist[v] or (nd == c.dist[v] and nh <= c.hop[v])) and
          Key(d: nd, h: nh, v: v) < bound:
        c.dist[v] = nd
        c.hop[v] = nh
        c.pred[v] = u
        c.predW[v] = w
        c.heap.heapPush(Key(d: nd, h: nh, v: v))
  if c.u0.len <= c.k:
    for v in c.u0: c.emit(v)
    return bound
  result = c.keyOf(c.u0[0])
  for v in c.u0:
    if result < c.keyOf(v): result = c.keyOf(v)
  for v in c.u0:
    if c.keyOf(v) < result: c.emit(v)

proc bmssp(c: var BmsspCore; l: int; bound: Key): Key =
  ## Algorithm 3 on `S = lv[l+1].pulled`; appends U to `outU` and returns B'.
  if l == 0: return c.baseCase(bound)
  c.findPivots(l, bound)
  if not c.sorterReady[l]:
    c.sorters[l] = initPartialSorter(c.n)
    c.sorterReady[l] = true
  c.sorters[l].reset(shiftCap((l - 1) * c.t), bound)
  var lastBp = bound
  for x in c.lv[l].pivots:
    let kx = c.keyOf(x)
    c.sorters[l].insert(kx)
    if kx < lastBp: lastBp = kx
  let startU = c.outU.len
  let limit = if l * c.t >= 50: high(int) div 2 else: c.k * shiftCap(l * c.t)
  while c.outU.len - startU < limit and c.sorters[l].count > 0:
    let bi = c.sorters[l].pull(c.lv[l].pulled)
    # Skip stale entries: vertices already completed by an earlier sub-call
    # of this call (their label dropped below the value stored in D there)
    # have had their outgoing edges relaxed on this level already.
    var kept = 0
    for idx in 0 ..< c.lv[l].pulled.len:
      let x = c.lv[l].pulled[idx]
      if c.outIdx[x] < startU:
        c.lv[l].pulled[kept] = x
        inc kept
    c.lv[l].pulled.setLen kept
    let startUi = c.outU.len
    let bpi = if kept == 0: bi else: c.bmssp(l - 1, bi)
    c.lv[l].kbuf.setLen 0
    for idx in startUi ..< c.outU.len:
      let u = c.outU[idx]
      for e in c.off[u] ..< c.off[u + 1]:
        c.relaxInto(u, e):
          if not (cand < bi):
            if cand < bound: c.sorters[l].insert(cand)
          elif not (cand < bpi):
            c.lv[l].kbuf.add cand
    for x in c.lv[l].pulled:
      let kx = c.keyOf(x)
      if not (kx < bpi) and kx < bi: c.lv[l].kbuf.add kx
    c.sorters[l].batchPrepend(c.lv[l].kbuf)
    lastBp = bpi
  # An empty D means every vertex below B reachable through S is complete,
  # so the execution is successful even if the last sub-call was partial.
  result = if c.sorters[l].count == 0 or bound < lastBp: bound else: lastBp
  for i in 0 ..< c.lv[l].wset.len:
    let x = c.lv[l].wset[i]
    if c.keyOf(x) < result: c.emit(x)

proc autoParams(n: int): (int, int) =
  let lg = log2(max(n, 2).float)
  result[0] = max(1, int(floor(pow(lg, 1.0 / 3.0) + 1e-9)))
  result[1] = max(1, int(floor(pow(lg, 2.0 / 3.0) + 1e-9)))

proc solveCsr(n: int; off: seq[int]; nbr: seq[int32]; wgt: seq[float];
              source: int; kParam, tParam: int): tuple[dist: seq[float],
              hop: seq[int32], pred: seq[int32]] =
  ## Runs BMSSP(⌈log n / t⌉, ∞, {source}) and returns the final labels and
  ## the predecessor forest.
  var c: BmsspCore
  c.n = n
  c.off = off
  c.nbr = nbr
  c.wgt = wgt
  let (ak, at) = autoParams(n)
  c.k = if kParam > 0: kParam else: ak
  c.t = if tParam > 0: tParam else: at
  c.dist = newSeq[float](n)
  c.hop = newSeq[int32](n)
  c.pred = newSeq[int32](n)
  c.predW = newSeq[float](n)
  for i in 0 ..< n:
    c.dist[i] = Inf
    c.pred[i] = -1
  c.dist[source] = 0.0
  c.inW = initStampSet(n)
  c.inRound = initStampSet(n)
  c.rootKnown = initStampSet(n)
  c.sizeKnown = initStampSet(n)
  c.inU0 = initStampSet(n)
  c.rootOf = newSeq[int32](n)
  c.outIdx = newSeq[int32](n)
  for i in 0 ..< n: c.outIdx[i] = -1
  c.treeSize = newSeq[int32](n)
  var top = max(1, int(ceil(log2(max(n, 2).float) / c.t.float)))
  while top * c.t < 50 and c.k * shiftCap(top * c.t) <= n: inc top
  c.sorters = newSeq[PartialSorter](top + 1)
  c.sorterReady = newSeq[bool](top + 1)
  c.lv = newSeq[LevelBuf](top + 2)
  c.lv[top + 1].pulled = @[source.int32]
  let finalBound = c.bmssp(top, infKey)
  when not defined(release):
    var reached = 0
    for i in 0 ..< n:
      if c.dist[i] < Inf: inc reached
    assert finalBound == infKey, "BMSSP top level must be a successful execution"
    assert c.outU.len == reached, "BMSSP top level must complete every reachable vertex"
  else:
    discard finalBound
  result = (dist: move c.dist, hop: move c.hop, pred: move c.pred)

# =============================================================================
# Constant-degree transformation (Section 2)
# =============================================================================

proc constantDegreeTransform(n: int; off: seq[int]; nbr: seq[int32];
                             wgt: seq[float]): tuple[n2: int, off2: seq[int],
                             nbr2: seq[int32], wgt2: seq[float],
                             cycleStart: seq[int], owner: seq[int32]] =
  ## Replaces each vertex `v` by a zero-weight cycle with one node `x_vw` per
  ## distinct in- or out-neighbour `w` (a single node if `v` is isolated) and
  ## each edge `(u, v)` by `x_uv -> x_vu`. In- and out-degrees become <= 2.
  ## Out-neighbours of `v` occupy positions `0 ..< outdeg(v)` of its cycle.
  let m = nbr.len
  var srcOf = newSeq[int32](m)
  var inDeg = newSeq[int](n + 1)
  for u in 0 ..< n:
    for e in off[u] ..< off[u + 1]:
      srcOf[e] = u.int32
      inc inDeg[nbr[e]]
  var inOff = newSeq[int](n + 1)
  for v in 0 ..< n: inOff[v + 1] = inOff[v] + inDeg[v]
  var fill = newSeq[int](n)
  var inEdge = newSeq[int](m)
  for e in 0 ..< m:
    let v = nbr[e]
    inEdge[inOff[v] + fill[v]] = e
    inc fill[v]
  var seen = newSeq[int32](n)
  for i in 0 ..< n: seen[i] = -1
  var posOf = newSeq[int32](n)
  var inPos = newSeq[int32](m)
  var cycleStart = newSeq[int](n + 1)
  var cycleLen = newSeq[int](n)
  var total = 0
  for v in 0 ..< n:
    var cnt = 0'i32
    for e in off[v] ..< off[v + 1]:
      let w = nbr[e]
      seen[w] = v.int32
      posOf[w] = cnt
      inc cnt
    for j in inOff[v] ..< inOff[v + 1]:
      let fe = inEdge[j]
      let u = srcOf[fe]
      if seen[u] != v.int32:
        seen[u] = v.int32
        posOf[u] = cnt
        inc cnt
      inPos[fe] = posOf[u]
    cycleStart[v] = total
    cycleLen[v] = max(1, cnt.int)
    total += cycleLen[v]
  cycleStart[n] = total
  result.n2 = total
  result.off2 = newSeq[int](total + 1)
  result.nbr2 = newSeqOfCap[int32](total + m)
  result.wgt2 = newSeqOfCap[float](total + m)
  result.owner = newSeq[int32](total)
  for v in 0 ..< n:
    let base = cycleStart[v]
    let len = cycleLen[v]
    let outDeg = off[v + 1] - off[v]
    for i in 0 ..< len:
      let x = base + i
      result.owner[x] = v.int32
      result.off2[x] = result.nbr2.len
      if len >= 2:
        result.nbr2.add int32(base + (i + 1) mod len)
        result.wgt2.add 0.0
      if i < outDeg:
        let e = off[v] + i
        let w = nbr[e]
        result.nbr2.add int32(cycleStart[w] + inPos[e].int)
        result.wgt2.add wgt[e]
  result.off2[total] = result.nbr2.len
  result.cycleStart = cycleStart

proc solveIndexed(n: int; off: seq[int]; nbr: seq[int32]; wgt: seq[float];
                  source: int; constantDegree: bool;
                  k, t: int): (seq[float], seq[int32]) =
  if not constantDegree:
    let res = solveCsr(n, off, nbr, wgt, source, k, t)
    return (res.dist, res.pred)
  let tr = constantDegreeTransform(n, off, nbr, wgt)
  let res = solveCsr(tr.n2, tr.off2, tr.nbr2, tr.wgt2,
                     tr.cycleStart[source], k, t)
  var dist = newSeq[float](n)
  var pred = newSeq[int32](n)
  for v in 0 ..< n:
    let base = tr.cycleStart[v]
    dist[v] = res.dist[base]
    pred[v] = -1
    if v != source and dist[v] < Inf:
      # All nodes of v's zero-weight cycle share one distance. The node with
      # the smallest label was entered through an original edge, and the
      # labels of these entry nodes strictly increase along the induced
      # predecessors, so they form a tree.
      var best = base
      for x in base + 1 ..< tr.cycleStart[v + 1]:
        if res.hop[x] < res.hop[best]: best = x
      pred[v] = tr.owner[res.pred[best]]
  result = (dist, pred)

# =============================================================================
# Public API
# =============================================================================

proc bmsspPrepare[N](adj: Table[N, Table[N, EdgeAttr]]; source: N;
                     k, t: int): tuple[nodes: seq[N], src: int,
                     off: seq[int], nbr: seq[int32], wgt: seq[float]] =
  if k < 0 or t < 0:
    raise newException(ValueError, "k and t must be non-negative")
  let n = adj.len
  result.nodes = newSeqOfCap[N](n)
  var index = initTable[N, int32](n)
  for u in tables.keys(adj):
    index[u] = result.nodes.len.int32
    result.nodes.add u
  result.src = index[source]
  result.off = newSeq[int](n + 1)
  for i in 0 ..< n:
    result.off[i] = result.nbr.len
    let u = result.nodes[i]
    for v, attr in tables.pairs(adj[u]):
      let w = attr.weight
      if w < 0.0 or w != w:
        raise newException(NimNetUnfeasible,
          "BMSSP requires non-negative edge weights")
      if w == Inf or v == u: continue
      result.nbr.add index[v]
      result.wgt.add w
  result.off[n] = result.nbr.len

proc bmsspRun[N](adj: Table[N, Table[N, EdgeAttr]]; source: N;
                 constantDegree: bool; k, t: int;
                 withPred: bool): (Table[N, float], Table[N, N]) =
  let prep = bmsspPrepare(adj, source, k, t)
  let (dist, pred) = solveIndexed(prep.nodes.len, prep.off, prep.nbr,
                                  prep.wgt, prep.src, constantDegree, k, t)
  var distances = initTable[N, float]()
  var preds = initTable[N, N]()
  for i in 0 ..< prep.nodes.len:
    if dist[i] < Inf:
      distances[prep.nodes[i]] = dist[i]
      if withPred and pred[i] >= 0:
        preds[prep.nodes[i]] = prep.nodes[pred[i]]
  result = (distances, preds)

proc bmsspShortestPathLengths*[N](g: DiGraph[N]; source: N;
                                  constantDegree = false;
                                  k = 0; t = 0): Table[N, float] =
  ## Shortest-path distances from `source` to every reachable node of a
  ## directed graph with non-negative edge weights, computed with the
  ## recursive bounded multi-source shortest path algorithm of
  ## Duan, Mao, Mao, Shu & Yin, "Breaking the Sorting Barrier for Directed
  ## Single-Source Shortest Paths", STOC 2025 (arXiv:2504.17033).
  ##
  ## Time `O(m log^(2/3) n)` in the comparison-addition model when
  ## `constantDegree = true` (the graph is first transformed to bounded
  ## degree, `O(m)` vertices); the default practical variant skips the
  ## transformation and returns identical distances. In practice the
  ## algorithm is slower than a binary-heap Dijkstra (about 1.5 times by
  ## default, 10–20 times with `constantDegree = true`; see the module docs).
  ## `k` and `t` override the paper's parameters `⌊log^(1/3) n⌋` and
  ## `⌊log^(2/3) n⌋` (0 = automatic); any positive values give the same
  ## result.
  ##
  ## Unreachable nodes are omitted; `source` maps to 0.0. Raises
  ## `NodeNotFound` if `source` is missing, `NimNetUnfeasible` for a
  ## negative or NaN edge weight and `ValueError` for negative `k`/`t`.
  if not g.hasNode(source):
    raise newException(NodeNotFound, "Source node not found")
  bmsspRun(g.adj, source, constantDegree, k, t, false)[0]

proc bmsspShortestPathLengths*[N](g: Graph[N]; source: N;
                                  constantDegree = false;
                                  k = 0; t = 0): Table[N, float] =
  ## Undirected overload of `bmsspShortestPathLengths`: every edge is used
  ## in both directions. Same complexity, conventions and exceptions as the
  ## `DiGraph` version (Duan, Mao, Mao, Shu & Yin, STOC 2025).
  if not g.hasNode(source):
    raise newException(NodeNotFound, "Source node not found")
  bmsspRun(g.adj, source, constantDegree, k, t, false)[0]

proc bmsspShortestPaths*[N](g: DiGraph[N]; source: N;
                            constantDegree = false; k = 0; t = 0):
                            tuple[distances: Table[N, float],
                                  predecessors: Table[N, N]] =
  ## Distances and a shortest-path tree from `source` with the BMSSP
  ## algorithm of Duan, Mao, Mao, Shu & Yin, "Breaking the Sorting Barrier
  ## for Directed Single-Source Shortest Paths", STOC 2025.
  ##
  ## `predecessors[v]` is the node before `v` on a shortest path, so that
  ## `distances[v] == distances[predecessors[v]] + w(predecessors[v], v)`
  ## exactly; `source` and unreachable nodes have no entry, and unreachable
  ## nodes are also absent from `distances`. Equal path lengths are ordered
  ## by the total order of Assumption 2.1 (see the module docs), so the tree
  ## is acyclic even across zero-weight cycles. Complexity, parameters and
  ## exceptions as for `bmsspShortestPathLengths`.
  if not g.hasNode(source):
    raise newException(NodeNotFound, "Source node not found")
  let (d, p) = bmsspRun(g.adj, source, constantDegree, k, t, true)
  result = (distances: d, predecessors: p)

proc bmsspShortestPaths*[N](g: Graph[N]; source: N;
                            constantDegree = false; k = 0; t = 0):
                            tuple[distances: Table[N, float],
                                  predecessors: Table[N, N]] =
  ## Undirected overload of `bmsspShortestPaths` (edges usable in both
  ## directions). Same conventions, complexity and exceptions
  ## (Duan, Mao, Mao, Shu & Yin, STOC 2025).
  if not g.hasNode(source):
    raise newException(NodeNotFound, "Source node not found")
  let (d, p) = bmsspRun(g.adj, source, constantDegree, k, t, true)
  result = (distances: d, predecessors: p)
