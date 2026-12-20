import nimnet/[types, graph, digraph]
import nimnet/algorithms/bmssp
import std/hashes

type OpaqueNode = object
  id: int

func hash(n: OpaqueNode): Hash = hash(n.id)
func `==`(a, b: OpaqueNode): bool = a.id == b.id

block importSmoke:
  let a = OpaqueNode(id: 1)
  let b = OpaqueNode(id: 2)
  let c = OpaqueNode(id: 3)
  var dg = newDiGraph[OpaqueNode]()
  dg.addWeightedEdge(a, b, 2.0)
  dg.addWeightedEdge(b, c, 1.5)
  dg.addNode(OpaqueNode(id: 4))
  discard bmsspShortestPathLengths(dg, a)
  discard bmsspShortestPathLengths(dg, a, constantDegree = true)
  discard bmsspShortestPaths(dg, a)
  var ug = newGraph[OpaqueNode]()
  ug.addWeightedEdge(a, b, 2.0)
  ug.addWeightedEdge(b, c, 1.5)
  discard bmsspShortestPathLengths(ug, c, k = 1, t = 1)
  discard bmsspShortestPaths(ug, c)
  var q = initBmsspBlockQueue(4, 2)
  q.insert(0, 1.0)
  q.batchPrepend([(1, 0.5)])
  doAssert q.len == 2
  doAssert q.pull().keys.len == 2

import std/[unittest, tables, random, math, heapqueue, algorithm]

# ---------------------------------------------------------------------------
# Independent reference: textbook binary-heap Dijkstra on nodes 0 ..< n.
# ---------------------------------------------------------------------------

proc refDijkstra[G](g: G; n, s: int): seq[float] =
  result = newSeq[float](n)
  for i in 0 ..< n: result[i] = Inf
  result[s] = 0.0
  var heap = initHeapQueue[(float, int)]()
  heap.push((0.0, s))
  var done = newSeq[bool](n)
  while heap.len > 0:
    let (d, u) = heap.pop()
    if done[u] or d != result[u]: continue
    done[u] = true
    for v, attr in g.adj[u]:
      let nd = d + attr.weight
      if nd < result[v]:
        result[v] = nd
        heap.push((nd, v))

proc randomWeight(r: var Rand; mode: int): float =
  case mode
  of 0: r.rand(2).float                         # {0, 1, 2}: many ties
  of 1: (if r.rand(3) == 0: 1.0 else: 0.0)      # zero-weight cycles
  of 2: r.rand(10.0)
  of 3: r.rand(1.0) * pow(10.0, r.rand(-6 .. 6).float)
  of 4: r.rand(1000).float * 0.1                 # inexact decimal sums
  else: (if r.rand(19) == 0: Inf else: r.rand(2).float)

proc fillRandom[G](g: var G; r: var Rand; n, m, mode: int) =
  for i in 0 ..< n: g.addNode(i)
  for _ in 0 ..< m:
    let u = r.rand(n - 1)
    let v = if r.rand(30) == 0: u else: r.rand(n - 1)
    g.addWeightedEdge(u, v, r.randomWeight(mode))

proc checkAgainstReference[G](g: G; n, s: int; dist: Table[int, float]): bool =
  let expected = refDijkstra(g, n, s)
  var reach = 0
  for v in 0 ..< n:
    if expected[v] < Inf:
      inc reach
      if not dist.hasKey(v) or dist[v] != expected[v]:
        return false
  dist.len == reach

proc validTree[G](g: G; s: int; dist: Table[int, float];
                  preds: Table[int, int]): bool =
  if preds.hasKey(s) or preds.len != dist.len - 1: return false
  for v, p in preds:
    if not dist.hasKey(p) or not g.adj[p].hasKey(v): return false
    if dist[p] + g.adj[p][v].weight != dist[v]: return false
  for v in dist.keys:
    var x = v
    var steps = 0
    while x != s:
      if not preds.hasKey(x) or steps > dist.len: return false
      x = preds[x]
      inc steps
  true

proc variantRun[G](g: G; s, variant: int): Table[int, float] =
  case variant mod 6
  of 0: bmsspShortestPathLengths(g, s, k = 1, t = 1)
  of 1: bmsspShortestPathLengths(g, s, k = 2, t = 1)
  of 2: bmsspShortestPathLengths(g, s, k = 1, t = 2)
  of 3: bmsspShortestPathLengths(g, s, k = 3, t = 3)
  of 4: bmsspShortestPathLengths(g, s, constantDegree = true)
  else: bmsspShortestPathLengths(g, s, constantDegree = true, k = 1, t = 1)

proc randomSize(r: var Rand; i: int): (int, int) =
  if r.rand(3) == 0:
    let n = 1 + r.rand(99)
    (n, int(float(n * n) * (0.1 + r.rand(0.4))))
  else:
    let n = if i mod 2 == 0: 1 + r.rand(29) else: 1 + r.rand(299)
    (n, r.rand(4 * n))

suite "bmssp: hand-made cases":
  test "small directed graph":
    var g = newDiGraph[string]()
    g.addWeightedEdge("s", "a", 4.0)
    g.addWeightedEdge("s", "b", 1.0)
    g.addWeightedEdge("b", "a", 2.0)
    g.addWeightedEdge("a", "c", 1.0)
    g.addWeightedEdge("c", "s", 0.5)
    g.addNode("lonely")
    let d = bmsspShortestPathLengths(g, "s")
    check d == {"s": 0.0, "b": 1.0, "a": 3.0, "c": 4.0}.toTable
    let (dist, preds) = bmsspShortestPaths(g, "s")
    check dist == d
    check preds == {"b": "s", "a": "b", "c": "a"}.toTable

  test "undirected edges are used both ways":
    var g = newGraph[int]()
    g.addWeightedEdge(1, 2, 5.0)
    g.addWeightedEdge(2, 3, 1.0)
    g.addWeightedEdge(3, 1, 1.0)
    check bmsspShortestPathLengths(g, 2) == {2: 0.0, 3: 1.0, 1: 2.0}.toTable
    check bmsspShortestPaths(g, 2).predecessors == {3: 2, 1: 3}.toTable

  test "single node, self-loops and unreachable nodes":
    var g = newDiGraph[int]()
    g.addNode(7)
    check bmsspShortestPathLengths(g, 7) == {7: 0.0}.toTable
    g.addWeightedEdge(7, 7, 0.0)
    g.addWeightedEdge(8, 7, 1.0)
    let (dist, preds) = bmsspShortestPaths(g, 7, constantDegree = true)
    check dist == {7: 0.0}.toTable
    check preds.len == 0

  test "zero-weight cycle keeps a valid tree":
    var g = newDiGraph[int]()
    for i in 0 ..< 5: g.addWeightedEdge(i, (i + 1) mod 5, 0.0)
    g.addWeightedEdge(2, 9, 0.0)
    for cd in [false, true]:
      let (dist, preds) = bmsspShortestPaths(g, 0, constantDegree = cd,
                                             k = 1, t = 1)
      check dist.len == 6
      for v, x in dist: check x == 0.0
      check validTree(g, 0, dist, preds)

  test "infinite weights are ignored":
    var g = newDiGraph[int]()
    g.addWeightedEdge(0, 1, Inf)
    g.addWeightedEdge(0, 2, 1.0)
    check bmsspShortestPathLengths(g, 0) == {0: 0.0, 2: 1.0}.toTable

  test "errors":
    var g = newDiGraph[int]()
    g.addWeightedEdge(0, 1, 1.0)
    expect NodeNotFound: discard bmsspShortestPathLengths(g, 5)
    expect NodeNotFound: discard bmsspShortestPaths(g, 5)
    var ug = newGraph[int]()
    ug.addNode(0)
    expect NodeNotFound: discard bmsspShortestPathLengths(ug, 1)
    expect NodeNotFound: discard bmsspShortestPaths(ug, 1)
    expect ValueError: discard bmsspShortestPathLengths(g, 0, k = -1)
    g.addWeightedEdge(1, 2, -0.5)
    expect NimNetUnfeasible: discard bmsspShortestPathLengths(g, 0)
    g.addWeightedEdge(1, 2, NaN)
    expect NimNetUnfeasible: discard bmsspShortestPaths(g, 0)
    ug.addWeightedEdge(0, 3, -1.0)
    expect NimNetUnfeasible: discard bmsspShortestPathLengths(ug, 0)

suite "bmssp: agreement with Dijkstra":
  test "random directed graphs (1500 graphs)":
    var r = initRand(20250417)
    var mismatches = 0
    var badTrees = 0
    for i in 0 ..< 1500:
      let (n, m) = r.randomSize(i)
      var g = newDiGraph[int]()
      g.fillRandom(r, n, m, i mod 6)
      let s = r.rand(n - 1)
      let (dist, preds) = bmsspShortestPaths(g, s)
      if not checkAgainstReference(g, n, s, dist): inc mismatches
      if not validTree(g, s, dist, preds): inc badTrees
      if not checkAgainstReference(g, n, s, g.variantRun(s, i)): inc mismatches
    check mismatches == 0
    check badTrees == 0

  test "random undirected graphs (600 graphs)":
    var r = initRand(17033)
    var mismatches = 0
    var badTrees = 0
    for i in 0 ..< 600:
      let (n, m) = r.randomSize(i)
      var g = newGraph[int]()
      g.fillRandom(r, n, m div 2, i mod 6)
      let s = r.rand(n - 1)
      let (dist, preds) = bmsspShortestPaths(g, s,
                                             constantDegree = i mod 5 == 0)
      if not checkAgainstReference(g, n, s, dist): inc mismatches
      if not validTree(g, s, dist, preds): inc badTrees
      if not checkAgainstReference(g, n, s, g.variantRun(s, i + 3)):
        inc mismatches
    check mismatches == 0
    check badTrees == 0

  test "paths with forced deep recursion and the constant-degree graph":
    var r = initRand(42)
    var bad = 0
    for i in 0 ..< 200:
      let (n, m) = r.randomSize(i)
      var g = newDiGraph[int]()
      g.fillRandom(r, n, m, i mod 6)
      let s = r.rand(n - 1)
      for cd in [false, true]:
        let (dist, preds) = bmsspShortestPaths(g, s, constantDegree = cd,
                                               k = 1 + i mod 3, t = 1)
        if not checkAgainstReference(g, n, s, dist) or
            not validTree(g, s, dist, preds):
          inc bad
    check bad == 0

  test "dense graphs (n = 300)":
    var r = initRand(300)
    for mode in [0, 1, 3]:
      var g = newDiGraph[int]()
      g.fillRandom(r, 300, 40000, mode)
      let (dist, preds) = bmsspShortestPaths(g, 0)
      check checkAgainstReference(g, 300, 0, dist)
      check validTree(g, 0, dist, preds)

  test "large sparse graphs (n = 20000, m = 100000)":
    var r = initRand(2025)
    for mode in [0, 1, 2]:
      var g = newDiGraph[int]()
      g.fillRandom(r, 20000, 100000, mode)
      let s = r.rand(19999)
      let (dist, preds) = bmsspShortestPaths(g, s)
      check checkAgainstReference(g, 20000, s, dist)
      check validTree(g, s, dist, preds)
      if mode == 0:
        check checkAgainstReference(g, 20000, s,
          bmsspShortestPathLengths(g, s, constantDegree = true))
      elif mode == 1:
        check checkAgainstReference(g, 20000, s,
          bmsspShortestPathLengths(g, s, k = 1, t = 1))

suite "bmssp: block-based partial sorting structure (Lemma 3.3)":
  proc smallestPairs(model: Table[int, float]): seq[(float, int)] =
    for k, v in model: result.add (v, k)
    result.sort()

  test "random Insert / BatchPrepend / Pull against a model":
    var r = initRand(33)
    var failures = 0
    for trial in 0 ..< 300:
      let cap = 1 + r.rand(200)
      let m = 1 + r.rand(12)
      let bound = if trial mod 3 == 0: Inf else: 1000.0
      var q = initBmsspBlockQueue(cap, m, bound)
      var model = initTable[int, float]()
      for step in 0 ..< 200:
        let op = r.rand(9)
        if op <= 4:
          let key = r.rand(cap - 1)
          let value = r.rand(20).float
          q.insert(key, value)
          if not model.hasKey(key) or value < model[key]: model[key] = value
        elif op <= 6:
          var lo = 30.0
          for _, v in model: lo = min(lo, v)
          var batch: seq[(int, float)]
          for _ in 0 ..< r.rand(3 * m):
            let key = r.rand(cap - 1)
            let value = lo - 1.0 - r.rand(5).float
            batch.add (key, value)
            if not model.hasKey(key) or value < model[key]: model[key] = value
          q.batchPrepend(batch)
        else:
          let expected = smallestPairs(model)
          let res = q.pull()
          let take = min(m, expected.len)
          var got: seq[(float, int)]
          for key in res.keys:
            got.add (model.getOrDefault(key, NaN), key)
            model.del key
          got.sort()
          if got != expected[0 ..< take]: inc failures
          if take < expected.len:
            if res.sepValue != expected[take][0] or
                res.sepKey != expected[take][1]:
              inc failures
          elif res.sepValue != bound or res.sepKey != -1:
            inc failures
        if q.len != model.len: inc failures
    check failures == 0

  test "duplicate keys keep their smallest value":
    var q = initBmsspBlockQueue(10, 3)
    q.insert(4, 5.0)
    q.insert(4, 7.0)
    q.insert(4, 2.0)
    check q.len == 1
    q.batchPrepend([(1, 1.0), (1, 0.5), (4, 1.5), (2, 1.0)])
    check q.len == 3
    let res = q.pull()
    check res.keys.len == 3
    check res.sepValue == Inf and res.sepKey == -1
    check q.len == 0

  test "ties are broken by key and the separator is the next pair":
    var q = initBmsspBlockQueue(10, 2, 10.0)
    for key in [5, 3, 8, 1]: q.insert(key, 1.0)
    let res = q.pull()
    check res.keys.len == 2
    check (res.keys[0] in [1, 3]) and (res.keys[1] in [1, 3])
    check res.sepValue == 1.0 and res.sepKey == 5

  test "invalid input":
    var q = initBmsspBlockQueue(3, 2, 5.0)
    expect ValueError: q.insert(3, 1.0)
    expect ValueError: q.insert(0, 5.0)
    expect ValueError: q.batchPrepend([(-1, 1.0)])
    expect ValueError: discard initBmsspBlockQueue(-1, 2)
