## Tests for research-driven distance algorithms: BoundingDiameters / iFUB
## distance measures, bidirectional and multi-source searches, de Pina's
## minimum cycle basis and HyperANF.

import nimnet/[types, graph, digraph]
import nimnet/algorithms/[distance_measures, shortest_paths, cycles, hyperanf]
import std/hashes
type OpaqueNode = object
  id: int
func hash(n: OpaqueNode): Hash = hash(n.id)
func `==`(a, b: OpaqueNode): bool = a.id == b.id
block importSmoke:
  var g = newGraph[OpaqueNode]()
  var d = newDiGraph[OpaqueNode]()
  for i in 0 ..< 4:
    g.addWeightedEdge(OpaqueNode(id: i), OpaqueNode(id: (i + 1) mod 4), 1.0)
    d.addWeightedEdge(OpaqueNode(id: i), OpaqueNode(id: (i + 1) mod 4), 1.0)
  let a = OpaqueNode(id: 0)
  let b = OpaqueNode(id: 2)
  discard eccentricity(g, a)
  discard eccentricityMap(g)
  discard eccentricityMap(g, useBounds = false)
  discard diameter(g)
  discard radius(g)
  discard center(g)
  discard periphery(g)
  discard diameterIFub(g)
  discard bidirectionalDijkstra(g, a, b)
  discard bidirectionalDijkstra(d, a, b)
  discard bidirectionalShortestPath(g, a, b)
  discard bidirectionalShortestPath(d, a, b)
  discard multiSourceDijkstra(g, [a])
  discard multiSourceDijkstra(d, [a], cutoff = 2.0)
  discard multiSourceDijkstra(g, [a], b)
  discard multiSourceDijkstra(d, [a], b)
  discard cycleBasis(g)
  discard minimumCycleBasis(g)
  discard minimumCycleBasis(g, weighted = false)
  discard approximateNeighbourhoodFunction(g)
  discard approximateNeighbourhoodFunction(d)
  discard neighbourhoodFunction(g)
  discard neighbourhoodFunction(d)
  discard effectiveDiameter(g)
  discard effectiveDiameter(d)
  discard averageDistanceApprox(g)
  discard averageDistanceApprox(d)
import std/[unittest, tables, sets, random, math, algorithm]

func `$`(n: OpaqueNode): string = "O" & $n.id

proc o(i: int): OpaqueNode = OpaqueNode(id: i)

# ---------------------------------------------------------------------------
# Local generators (self-contained, deterministic for a given Rand)
# ---------------------------------------------------------------------------

proc gnp(r: var Rand, n: int, p: float): Graph[int] =
  result = newGraph[int]()
  for i in 0 ..< n:
    result.addNode(i)
  for i in 0 ..< n:
    for j in i + 1 ..< n:
      if r.rand(1.0) < p:
        result.addEdge(i, j)

proc randTree(r: var Rand, n: int): Graph[int] =
  result = newGraph[int]()
  for i in 0 ..< n:
    result.addNode(i)
  for i in 1 ..< n:
    result.addEdge(i, r.rand(i - 1))

proc pathG(n: int): Graph[int] =
  result = newGraph[int]()
  for i in 0 ..< n:
    result.addNode(i)
  for i in 1 ..< n:
    result.addEdge(i - 1, i)

proc cycleG(n: int): Graph[int] =
  result = pathG(n)
  if n >= 3:
    result.addEdge(n - 1, 0)

proc gridG(rows, cols: int): Graph[int] =
  result = newGraph[int]()
  for i in 0 ..< rows:
    for j in 0 ..< cols:
      result.addNode(i * cols + j)
      if i > 0: result.addEdge((i - 1) * cols + j, i * cols + j)
      if j > 0: result.addEdge(i * cols + j - 1, i * cols + j)

proc baG(r: var Rand, n, m: int): Graph[int] =
  ## Preferential attachment: each new node links to m distinct targets.
  result = newGraph[int]()
  var ends: seq[int]
  for i in 0 .. m:
    result.addNode(i)
    for j in 0 ..< i:
      result.addEdge(i, j)
      ends.add(i)
      ends.add(j)
  for v in m + 1 ..< n:
    var targets = initHashSet[int]()
    while targets.len < m:
      targets.incl(ends[r.rand(ends.high)])
    for t in targets:
      result.addEdge(v, t)
      ends.add(v)
      ends.add(t)

proc toOpaque(g: Graph[int]): Graph[OpaqueNode] =
  result = newGraph[OpaqueNode]()
  for n in g.nodes:
    result.addNode(o(n))
  for (u, v) in g.edges:
    result.addWeightedEdge(o(u), o(v), g.adj[u][v].weight)

proc numComponents[N](g: Graph[N]): int =
  var seen = initHashSet[N]()
  for s in g.nodes:
    if s in seen:
      continue
    inc result
    seen.incl(s)
    var stack = @[s]
    while stack.len > 0:
      let u = stack.pop()
      for v in g.adj[u].keys:
        if v notin seen:
          seen.incl(v)
          stack.add(v)

# ---------------------------------------------------------------------------
# Distance measures
# ---------------------------------------------------------------------------

proc distancesAgree[N](g: Graph[N]): bool =
  # Oracle: one plain BFS per node on an int-indexed copy.
  var nodes: seq[N]
  var index = initTable[N, int]()
  for n in g.nodes:
    index[n] = nodes.len
    nodes.add(n)
  var nbrs = newSeq[seq[int]](nodes.len)
  for i, n in nodes:
    for v in g.adj[n].keys:
      nbrs[i].add(index[v])
  var eccSeq = newSeq[int](nodes.len)
  var dist = newSeq[int](nodes.len)
  for s in 0 ..< nodes.len:
    for k in 0 ..< nodes.len:
      dist[k] = -1
    dist[s] = 0
    var q = @[s]
    var i = 0
    while i < q.len:
      let u = q[i]
      inc i
      for v in nbrs[u]:
        if dist[v] < 0:
          dist[v] = dist[u] + 1
          eccSeq[s] = max(eccSeq[s], dist[v])
          q.add(v)
  var ecc = initTable[N, int]()
  for i, n in nodes:
    ecc[n] = eccSeq[i]
  var d = 0
  var r = 0
  if nodes.len > 0:
    r = high(int)
    for n in nodes:
      d = max(d, ecc[n])
      r = min(r, ecc[n])
  var cen, per: seq[N]
  for n in nodes:
    if ecc[n] == r: cen.add(n)
    if ecc[n] == d: per.add(n)
  result = diameter(g) == d and diameter(g, useBounds = false) == d and
    diameterIFub(g) == d and radius(g) == r and
    radius(g, useBounds = false) == r and center(g) == cen and
    center(g, useBounds = false) == cen and periphery(g) == per and
    periphery(g, useBounds = false) == per and eccentricityMap(g) == ecc and
    eccentricityMap(g, useBounds = false) == ecc
  for k in 0 ..< min(3, nodes.len):
    if eccentricity(g, nodes[k]) != ecc[nodes[k]]:
      result = false

suite "bounded distance measures":
  test "hand-checked path, cycle and star":
    let p = pathG(7)
    check diameter(p) == 6
    check diameterIFub(p) == 6
    check radius(p) == 3
    check center(p) == @[3]
    check sorted(periphery(p)) == @[0, 6]
    let c = cycleG(9)
    check diameter(c) == 4
    check radius(c) == 4
    check center(c).len == 9
    var s = newGraph[int]()
    for i in 1 .. 6:
      s.addEdge(0, i)
    check diameter(s) == 2
    check radius(s) == 1
    check center(s) == @[0]
    check periphery(s).len == 6

  test "larger grids and BA graphs (iFUB root choice)":
    let g1 = gridG(100, 37)
    check diameter(g1) == 135
    check diameterIFub(g1) == 135
    check radius(g1) == 68
    check sorted(periphery(g1)) == @[0, 36, 3663, 3699]
    var r = initRand(7)
    let ba = baG(r, 1500, 2)
    let dPlain = diameter(ba, useBounds = false)
    check diameter(ba) == dPlain
    check diameterIFub(ba) == dPlain
    check radius(ba) == radius(ba, useBounds = false)

  test "empty, single node, isolated nodes, self-loops":
    let e = newGraph[int]()
    check diameter(e) == 0
    check radius(e) == 0
    check diameterIFub(e) == 0
    check center(e).len == 0
    check periphery(e).len == 0
    check eccentricityMap(e).len == 0
    var one = newGraph[int]()
    one.addNode(5)
    check diameter(one) == 0
    check radius(one) == 0
    check center(one) == @[5]
    var g = pathG(4)
    g.addNode(10)
    g.addEdge(2, 2)
    check distancesAgree(g)
    check radius(g) == 0
    check diameter(g) == 3
    expect NodeNotFound:
      discard eccentricity(g, 99)

  test "randomized: bounds agree with per-node BFS on 336 graphs":
    var r = initRand(20240611)
    var ok = 0
    var total = 0
    for i in 0 ..< 336:
      var g: Graph[int]
      case i mod 8
      of 0: g = gnp(r, 1 + r.rand(59), 0.02 + r.rand(0.25))
      of 1: g = randTree(r, 1 + r.rand(79))
      of 2: g = pathG(1 + r.rand(59))
      of 3: g = gridG(1 + r.rand(9), 1 + r.rand(9))
      of 4: g = baG(r, 4 + r.rand(76), 1 + r.rand(2))
      of 5: g = cycleG(3 + r.rand(47))
      of 6:
        # Disconnected: two trees, isolated nodes and self-loops.
        g = randTree(r, 1 + r.rand(30))
        let t2 = randTree(r, 1 + r.rand(30))
        for (u, v) in t2.edges:
          g.addEdge(u + 100, v + 100)
        g.addNode(500)
        g.addEdge(0, 0)
      else:
        # Two dense blobs joined by a long path (diameter far from radius).
        g = gnp(r, 10, 0.5)
        let h = gnp(r, 10, 0.5)
        for (u, v) in h.edges:
          g.addEdge(u + 50, v + 50)
        let len = 1 + r.rand(12)
        var prev = 0
        for k in 0 ..< len:
          g.addEdge(prev, 1000 + k)
          prev = 1000 + k
        g.addEdge(prev, 50)
      inc total
      if distancesAgree(g):
        inc ok
    check total == 336
    check ok == total

  test "randomized: generic node type (OpaqueNode) on 48 graphs":
    var r = initRand(77)
    var ok = 0
    for i in 0 ..< 48:
      let g = case i mod 3
        of 0: toOpaque(gnp(r, 2 + r.rand(40), 0.08))
        of 1: toOpaque(baG(r, 5 + r.rand(60), 2))
        else: toOpaque(randTree(r, 2 + r.rand(60)))
      if distancesAgree(g):
        inc ok
    check ok == 48

# ---------------------------------------------------------------------------
# Bidirectional and multi-source searches
# ---------------------------------------------------------------------------

proc randWeightedGraph(r: var Rand, n: int, p: float): Graph[int] =
  result = newGraph[int]()
  for i in 0 ..< n:
    result.addNode(i)
  for i in 0 ..< n:
    for j in i + 1 ..< n:
      if r.rand(1.0) < p:
        result.addWeightedEdge(i, j, float(r.rand(10)))

proc randWeightedDiGraph(r: var Rand, n: int, p: float): DiGraph[int] =
  result = newDiGraph[int]()
  for i in 0 ..< n:
    result.addNode(i)
  for i in 0 ..< n:
    for j in 0 ..< n:
      if i != j and r.rand(1.0) < p:
        result.addWeightedEdge(i, j, float(r.rand(10)))

proc pathWeight[G](g: G, path: seq[int]): float =
  for k in 1 ..< path.len:
    result += g.adj[path[k - 1]][path[k]].weight

proc validPath[G](g: G, path: seq[int], s, t: int): bool =
  if path.len == 0 or path[0] != s or path[^1] != t:
    return false
  if path.toHashSet.len != path.len:
    return false
  for k in 1 ..< path.len:
    if not g.hasEdge(path[k - 1], path[k]):
      return false
  true

proc oracleLen[G](g: G, s, t: int): float =
  ## Existing single-pair Dijkstra; Inf when unreachable.
  try:
    dijkstraPathLength(g, s, t)
  except NimNetNoPath:
    Inf

proc bidiAgrees[G](g: G, s, t: int): bool =
  let want = oracleLen(g, s, t)
  var hopWant = -1
  try:
    hopWant = shortestPathLength(g, s, t)
  except NimNetNoPath:
    discard
  if want == Inf:
    var raisedW, raisedU = false
    try:
      discard bidirectionalDijkstra(g, s, t)
    except NimNetNoPath:
      raisedW = true
    try:
      discard bidirectionalShortestPath(g, s, t)
    except NimNetNoPath:
      raisedU = true
    return raisedW and raisedU and hopWant == -1
  let (d, path) = bidirectionalDijkstra(g, s, t)
  let hops = bidirectionalShortestPath(g, s, t)
  d == want and validPath(g, path, s, t) and pathWeight(g, path) == d and
    validPath(g, hops, s, t) and hops.len - 1 == hopWant

proc multiAgrees[G](g: G, sources: seq[int], cutoff: float): bool =
  let n = g.numberOfNodes
  let (dist, paths) = multiSourceDijkstra(g, sources, cutoff = cutoff)
  var expectCount = 0
  for v in 0 ..< n:
    var best = Inf
    for s in sources:
      best = min(best, if s == v: 0.0 else: oracleLen(g, s, v))
    if best < Inf and best <= cutoff:
      inc expectCount
      if v notin dist or dist[v] != best:
        return false
      let p = paths[v]
      if p.len == 0 or p[0] notin sources or p[^1] != v or
          pathWeight(g, p) != best:
        return false
      for k in 1 ..< p.len:
        if not g.hasEdge(p[k - 1], p[k]):
          return false
    # Targeted overload (no cutoff).
    if best == Inf:
      try:
        discard multiSourceDijkstra(g, sources, v)
        return false
      except NimNetNoPath:
        discard
    else:
      let (dt, pt) = multiSourceDijkstra(g, sources, v)
      if dt != best or pt[^1] != v or pt[0] notin sources or pathWeight(g, pt) != best:
        return false
  dist.len == expectCount and paths.len == expectCount

suite "bidirectional and multi-source searches":
  test "hand-checked weighted shortcut":
    var g = newGraph[string]()
    g.addWeightedEdge("a", "b", 1.0)
    g.addWeightedEdge("b", "c", 1.0)
    g.addWeightedEdge("c", "d", 1.0)
    g.addWeightedEdge("a", "d", 5.0)
    check bidirectionalDijkstra(g, "a", "d") == (3.0, @["a", "b", "c", "d"])
    check bidirectionalShortestPath(g, "a", "d") == @["a", "d"]
    check bidirectionalDijkstra(g, "c", "c") == (0.0, @["c"])
    check bidirectionalShortestPath(g, "c", "c") == @["c"]
    let (dist, paths) = multiSourceDijkstra(g, ["a", "d"])
    check dist["b"] == 1.0
    check dist["c"] == 1.0
    check paths["c"] == @["d", "c"]
    check multiSourceDijkstra(g, ["a", "d"], "c") == (1.0, @["d", "c"])
    check multiSourceDijkstra(g, ["a", "c"], "c") == (0.0, @["c"])
    let (dc, _) = multiSourceDijkstra(g, ["a"], cutoff = 1.5)
    check dc.len == 2

  test "directed: direction is respected":
    var d = newDiGraph[int]()
    d.addWeightedEdge(1, 2, 2.0)
    d.addWeightedEdge(2, 3, 2.0)
    d.addWeightedEdge(3, 1, 2.0)
    check bidirectionalDijkstra(d, 1, 3) == (4.0, @[1, 2, 3])
    check bidirectionalDijkstra(d, 3, 2) == (4.0, @[3, 1, 2])
    check bidirectionalShortestPath(d, 3, 2) == @[3, 1, 2]
    d.addNode(9)
    expect NimNetNoPath:
      discard bidirectionalDijkstra(d, 1, 9)
    expect NimNetNoPath:
      discard bidirectionalShortestPath(d, 9, 1)
    expect NimNetNoPath:
      discard multiSourceDijkstra(d, [9], 1)

  test "errors: missing nodes, empty sources, negative weights":
    var g = newGraph[int]()
    g.addWeightedEdge(0, 1, -1.0)
    g.addNode(2)
    expect NodeNotFound:
      discard bidirectionalDijkstra(g, 0, 7)
    expect NodeNotFound:
      discard bidirectionalShortestPath(g, 7, 0)
    expect NodeNotFound:
      discard multiSourceDijkstra(g, [7])
    expect NodeNotFound:
      discard multiSourceDijkstra(g, [0], 7)
    expect ValueError:
      discard multiSourceDijkstra(g, newSeq[int]())
    expect ValueError:
      discard bidirectionalDijkstra(g, 0, 1)
    expect ValueError:
      discard multiSourceDijkstra(g, [0])
    var d = newDiGraph[int]()
    d.addWeightedEdge(0, 1, -2.0)
    expect ValueError:
      discard bidirectionalDijkstra(d, 0, 1)

  test "zero-weight cycles keep paths simple":
    var g = newGraph[int]()
    for i in 0 ..< 6:
      g.addWeightedEdge(i, (i + 1) mod 6, 0.0)
    g.addWeightedEdge(0, 3, 0.0)
    for (s, t) in [(0, 3), (1, 4), (2, 5), (5, 2)]:
      let (d, p) = bidirectionalDijkstra(g, s, t)
      check d == 0.0
      check validPath(g, p, s, t)

  test "randomized: bidirectional == Dijkstra/BFS on 560 (di)graphs":
    var r = initRand(4242)
    var ok = 0
    var total = 0
    var unreachable = 0
    for i in 0 ..< 560:
      let n = 1 + r.rand(24)
      let p = 0.03 + r.rand(0.3)
      var pairs = @[(0, 0)]
      for k in 0 ..< 4:
        pairs.add((r.rand(n - 1), r.rand(n - 1)))
      if i mod 2 == 0:
        let g = randWeightedGraph(r, n, p)
        for (s, t) in pairs:
          inc total
          if oracleLen(g, s, t) == Inf: inc unreachable
          if bidiAgrees(g, s, t): inc ok
      else:
        let g = randWeightedDiGraph(r, n, p)
        for (s, t) in pairs:
          inc total
          if oracleLen(g, s, t) == Inf: inc unreachable
          if bidiAgrees(g, s, t): inc ok
    check ok == total
    check unreachable > 100

  test "randomized: multi-source == min over single-source runs on 160 (di)graphs":
    var r = initRand(99)
    var ok = 0
    for i in 0 ..< 160:
      let n = 1 + r.rand(15)
      let p = 0.05 + r.rand(0.3)
      var sources: seq[int]
      for k in 0 .. r.rand(2):
        sources.add(r.rand(n - 1))
      let cutoff = if i mod 3 == 0: float(r.rand(12)) else: Inf
      if i mod 2 == 0:
        if multiAgrees(randWeightedGraph(r, n, p), sources, cutoff): inc ok
      else:
        if multiAgrees(randWeightedDiGraph(r, n, p), sources, cutoff): inc ok
    check ok == 160

# ---------------------------------------------------------------------------
# Minimum cycle basis
# ---------------------------------------------------------------------------

type EdgeIndex = Table[(int, int), int]

proc edgeIndex(g: Graph[int]): EdgeIndex =
  result = initTable[(int, int), int]()
  for (u, v) in g.edges:
    if u != v:
      result[(min(u, v), max(u, v))] = result.len

proc cycleMask(ei: EdgeIndex, c: seq[int]): uint64 =
  for k in 0 ..< c.len:
    let a = c[k]
    let b = c[(k + 1) mod c.len]
    result = result xor (1'u64 shl ei[(min(a, b), max(a, b))])

proc insertVec(basis: var array[64, uint64], x: uint64): bool =
  var v = x
  for bit in countdown(63, 0):
    if (v shr bit and 1'u64) == 0:
      continue
    if basis[bit] == 0:
      basis[bit] = v
      return true
    v = v xor basis[bit]
  false

proc cycleWeight(g: Graph[int], c: seq[int]): float =
  if c.len == 1:
    return g.adj[c[0]][c[0]].weight
  for k in 0 ..< c.len:
    result += g.adj[c[k]][c[(k + 1) mod c.len]].weight

proc bruteMcbWeight(g: Graph[int], n: int): (float, int) =
  ## Horton/matroid greedy over ALL simple cycles: sort by weight and keep
  ## each cycle independent (GF(2)) of the previously kept ones.
  let ei = edgeIndex(g)
  var cyclesFound: seq[(float, uint64)]
  var path: seq[int]
  var onPath: array[16, bool]
  proc dfs(s, u: int, w: float, mask: uint64) =
    for v in g.adj[u].keys:
      if v == s and path.len >= 3 and path[1] < u:
        let e = ei[(min(u, s), max(u, s))]
        cyclesFound.add((w + g.adj[u][s].weight, mask xor (1'u64 shl e)))
      elif v > s and not onPath[v]:
        onPath[v] = true
        path.add(v)
        dfs(s, v, w + g.adj[u][v].weight,
            mask xor (1'u64 shl ei[(min(u, v), max(u, v))]))
        discard path.pop()
        onPath[v] = false
  for s in 0 ..< n:
    path = @[s]
    onPath[s] = true
    dfs(s, s, 0.0, 0'u64)
    onPath[s] = false
  cyclesFound.sort(proc(a, b: (float, uint64)): int = cmp(a[0], b[0]))
  var basis: array[64, uint64]
  var total = 0.0
  var rank = 0
  for (w, m) in cyclesFound:
    if insertVec(basis, m):
      total += w
      inc rank
  for u in g.nodes:
    if g.hasEdge(u, u):
      total += g.adj[u][u].weight
      inc rank
  (total, rank)

proc isSimpleCycle(g: Graph[int], c: seq[int]): bool =
  if c.len == 1:
    return g.hasEdge(c[0], c[0])
  if c.len < 3 or c.toHashSet.len != c.len:
    return false
  for k in 0 ..< c.len:
    if not g.hasEdge(c[k], c[(k + 1) mod c.len]):
      return false
  true

proc lcgGraph(n, attempts: int, seed: uint64): Graph[int] =
  ## Same generator as the networkx script below.
  result = newGraph[int]()
  for i in 0 ..< n:
    result.addNode(i)
  var state = seed
  template next(): uint64 =
    state = state * 6364136223846793005'u64 + 1442695040888963407'u64
    state shr 33
  for k in 0 ..< attempts:
    let u = int(next() mod uint64(n))
    let v = int(next() mod uint64(n))
    let w = float(next() mod 20'u64 + 1)
    if u != v and not result.hasEdge(u, v):
      result.addWeightedEdge(u, v, w)

suite "minimum cycle basis (de Pina)":
  test "hand-checked: weights change the basis":
    var g = newGraph[int]()
    g.addWeightedEdge(0, 1, 1.0)
    g.addWeightedEdge(1, 2, 1.0)
    g.addWeightedEdge(2, 3, 1.0)
    g.addWeightedEdge(3, 0, 1.0)
    g.addWeightedEdge(0, 2, 10.0)
    let mcb = minimumCycleBasis(g)
    check mcb.len == 2
    check mcb[0].len == 4                # the square (weight 4) comes first
    check cycleWeight(g, mcb[0]) == 4.0
    check cycleWeight(g, mcb[1]) == 12.0
    let unw = minimumCycleBasis(g, weighted = false)
    check unw.len == 2
    check unw[0].len == 3 and unw[1].len == 3

  test "triangle, K4, tree, empty, self-loops, disconnected":
    var tri = newGraph[int]()
    tri.addEdgesFrom([(1, 2), (2, 3), (3, 1)])
    check minimumCycleBasis(tri).len == 1
    check sorted(minimumCycleBasis(tri)[0]) == @[1, 2, 3]
    var k4 = newGraph[int]()
    for i in 0 ..< 4:
      for j in i + 1 ..< 4:
        k4.addEdge(i, j)
    let b = minimumCycleBasis(k4)
    check b.len == 3
    for c in b:
      check c.len == 3
    check minimumCycleBasis(pathG(5)).len == 0
    check minimumCycleBasis(newGraph[int]()).len == 0
    var loops = newGraph[int]()
    loops.addWeightedEdge(7, 7, 2.0)
    loops.addEdgesFrom([(1, 2), (2, 3), (3, 1)])
    loops.addNode(9)
    let lb = minimumCycleBasis(loops)
    check lb.len == 2
    check @[7] in lb
    var two = newGraph[int]()
    two.addEdgesFrom([(1, 2), (2, 3), (3, 1), (10, 11), (11, 12), (12, 13), (13, 10)])
    let tb = minimumCycleBasis(two)
    check tb.len == 2
    check tb[0].len == 3 and tb[1].len == 4

  test "negative weight raises ValueError; generic nodes work":
    var g = newGraph[int]()
    g.addEdgesFrom([(1, 2), (2, 3)])
    g.addWeightedEdge(3, 1, -1.0)
    expect ValueError:
      discard minimumCycleBasis(g)
    check minimumCycleBasis(g, weighted = false).len == 1
    let og = toOpaque(cycleG(5))
    let ob = minimumCycleBasis(og)
    check ob.len == 1 and ob[0].len == 5
    check cycleBasis(og).len == 1

  test "randomized: total weight equals brute force on 240 small graphs":
    var r = initRand(31337)
    var ok = 0
    for i in 0 ..< 240:
      let n = 1 + r.rand(8)
      let p = 0.2 + r.rand(0.45)
      var g = newGraph[int]()
      for v in 0 ..< n:
        g.addNode(v)
      for u in 0 ..< n:
        for v in u + 1 ..< n:
          if r.rand(1.0) < p:
            g.addWeightedEdge(u, v, float(r.rand(10)))
      if i mod 7 == 0:
        let x = r.rand(n - 1)
        g.addWeightedEdge(x, x, float(r.rand(5)))
      let (bw, brank) = bruteMcbWeight(g, n)
      let mcb = minimumCycleBasis(g)
      let ei = edgeIndex(g)
      var total = 0.0
      var good = true
      var basis: array[64, uint64]
      var loopsSeen = 0
      var prevW = -1.0
      for c in mcb:
        if not isSimpleCycle(g, c):
          good = false
          break
        let w = cycleWeight(g, c)
        if w < prevW: good = false
        prevW = w
        total += w
        if c.len == 1:
          inc loopsSeen
        elif not insertVec(basis, cycleMask(ei, c)):
          good = false        # dependent cycle
      let dim = g.numberOfEdges - n + numComponents(g)
      if good and total == bw and mcb.len == brank and mcb.len == dim:
        inc ok
    check ok == 240

  test "networkx constants on seeded larger graphs":
    # Python (networkx 3.6.1):
    #   MASK = (1 << 64) - 1
    #   def lcg_graph(n, attempts, seed):
    #       state = seed & MASK
    #       def nxt():
    #           nonlocal state
    #           state = (state * 6364136223846793005 + 1442695040888963407) & MASK
    #           return state >> 33
    #       G = nx.Graph(); G.add_nodes_from(range(n))
    #       for _ in range(attempts):
    #           u = nxt() % n; v = nxt() % n; w = nxt() % 20 + 1
    #           if u != v and not G.has_edge(u, v): G.add_edge(u, v, weight=w)
    #       return G
    #   cbw = nx.minimum_cycle_basis(G, weight="weight")  # total weight
    #   cbu = nx.minimum_cycle_basis(G)                    # total length
    const cases = [
      (n: 30, att: 60, seed: 1'u64, m: 53, count: 24, w: 984.0, u: 108),
      (n: 50, att: 120, seed: 2'u64, m: 110, count: 62, w: 2206.0, u: 250),
      (n: 80, att: 200, seed: 3'u64, m: 192, count: 114, w: 4240.0, u: 479),
      (n: 60, att: 300, seed: 4'u64, m: 273, count: 214, w: 5533.0, u: 739),
      (n: 60, att: 50, seed: 5'u64, m: 48, count: 2, w: 94.0, u: 11),
      (n: 120, att: 400, seed: 6'u64, m: 391, count: 272, w: 8402.0, u: 1121)]
    for cs in cases:
      let g = lcgGraph(cs.n, cs.att, cs.seed)
      check g.numberOfEdges == cs.m
      let mcb = minimumCycleBasis(g)
      check mcb.len == cs.count
      var tw = 0.0
      for c in mcb:
        check isSimpleCycle(g, c)
        tw += cycleWeight(g, c)
      check tw == cs.w
      var tu = 0
      for c in minimumCycleBasis(g, weighted = false):
        tu += c.len
      check tu == cs.u

  test "cycleBasis: fundamental cycles are valid and span m - n + c":
    var r = initRand(5)
    var ok = 0
    for i in 0 ..< 60:
      let g = gnp(r, 1 + r.rand(12), 0.1 + r.rand(0.4))
      let ei = edgeIndex(g)
      let cb = cycleBasis(g)
      var basis: array[64, uint64]
      var good = cb.len == g.numberOfEdges - g.numberOfNodes + numComponents(g)
      for c in cb:
        if not isSimpleCycle(g, c) or not insertVec(basis, cycleMask(ei, c)):
          good = false
      if good: inc ok
    check ok == 60

# ---------------------------------------------------------------------------
# HyperANF
# ---------------------------------------------------------------------------

proc bfsAverageDistance[G](g: G): float =
  var total = 0.0
  var pairs = 0.0
  for s in g.nodes:
    var dist = initTable[int, int]()
    dist[s] = 0
    var q = @[s]
    var i = 0
    while i < q.len:
      let u = q[i]
      inc i
      for v in g.adj[u].keys:
        if v notin dist:
          dist[v] = dist[u] + 1
          total += float(dist[v])
          pairs += 1.0
          q.add(v)
  if pairs == 0.0: 0.0 else: total / pairs

proc maxRelError(approx, exact: seq[float]): float =
  for t in 0 ..< max(approx.len, exact.len):
    let a = approx[min(t, approx.high)]
    let e = exact[min(t, exact.high)]
    result = max(result, abs(a - e) / e)

suite "neighbourhood function (HyperANF)":
  test "exact values on small graphs":
    check neighbourhoodFunction(pathG(3)) == @[3.0, 7.0, 9.0]
    var d = newDiGraph[int]()
    d.addEdge(0, 1)
    d.addEdge(1, 2)
    check neighbourhoodFunction(d) == @[3.0, 5.0, 6.0]
    check neighbourhoodFunction(newGraph[int]()).len == 0
    check approximateNeighbourhoodFunction(newGraph[int]()).len == 0
    var one = newGraph[int]()
    one.addNode(1)
    one.addEdge(1, 1)
    check neighbourhoodFunction(one) == @[1.0]
    check approximateNeighbourhoodFunction(one).len == 1
    check abs(approximateNeighbourhoodFunction(one)[0] - 1.0) < 0.01

  test "effective diameter and average distance of a neighbourhood function":
    check abs(effectiveDiameter([3.0, 7.0, 9.0]) - 1.55) < 1e-12
    check effectiveDiameter([3.0, 7.0, 9.0], alpha = 1.0) == 2.0
    check effectiveDiameter([3.0, 7.0, 9.0], alpha = 0.2) == 0.0
    check effectiveDiameter(newSeq[float]()) == 0.0
    check abs(averageDistance([3.0, 7.0, 9.0]) - (4.0 + 2.0 * 2.0) / 6.0) < 1e-12
    check averageDistance([5.0]) == 0.0
    expect ValueError:
      discard effectiveDiameter([1.0, 2.0], alpha = 0.0)
    expect ValueError:
      discard effectiveDiameter([1.0, 2.0], alpha = 1.5)
    expect ValueError:
      discard effectiveDiameter(pathG(4), alpha = -1.0)
    expect ValueError:
      discard approximateNeighbourhoodFunction(pathG(4), log2m = 3)
    expect ValueError:
      discard approximateNeighbourhoodFunction(pathG(4), log2m = 17)

  test "randomized: exact average distance matches BFS":
    var r = initRand(8)
    for i in 0 ..< 20:
      let g = gnp(r, 2 + r.rand(30), 0.05 + r.rand(0.2))
      check abs(averageDistance(neighbourhoodFunction(g)) - bfsAverageDistance(g)) < 1e-9
      let d = randWeightedDiGraph(r, 2 + r.rand(30), 0.05 + r.rand(0.1))
      check abs(averageDistance(neighbourhoodFunction(d)) - bfsAverageDistance(d)) < 1e-9

  test "HyperANF (log2m = 10) within 10% of exact N(t) on graphs of a few thousand nodes":
    var r = initRand(2011)
    let ba = baG(r, 3000, 2)
    let sparse = gnp(r, 2000, 0.0022)
    let grid = gridG(40, 50)
    var dg = newDiGraph[int]()
    for v in 0 ..< 2000:
      dg.addNode(v)
    for k in 0 ..< 6000:
      dg.addEdge(r.rand(1999), r.rand(1999))
    let exactBa = neighbourhoodFunction(ba)
    let exactSparse = neighbourhoodFunction(sparse)
    let exactGrid = neighbourhoodFunction(grid)
    let exactDg = neighbourhoodFunction(dg)
    for seed in [0'i64, 1, 2]:
      let a1 = approximateNeighbourhoodFunction(ba, 10, seed)
      check maxRelError(a1, exactBa) < 0.10
      check abs(averageDistance(a1) - averageDistance(exactBa)) <
        0.1 * averageDistance(exactBa)
      check abs(effectiveDiameter(a1) - effectiveDiameter(exactBa)) < 0.5
      let a2 = approximateNeighbourhoodFunction(dg, 10, seed)
      check maxRelError(a2, exactDg) < 0.10
      check abs(averageDistance(a2) - averageDistance(exactDg)) <
        0.1 * averageDistance(exactDg)
      check abs(effectiveDiameter(a2) - effectiveDiameter(exactDg)) < 0.5
    for seed in [3'i64, 4]:
      check maxRelError(approximateNeighbourhoodFunction(sparse, 10, seed), exactSparse) < 0.10
      check maxRelError(approximateNeighbourhoodFunction(grid, 10, seed), exactGrid) < 0.10
    # Graph-level wrappers use the same estimates.
    let a7 = approximateNeighbourhoodFunction(ba, 10, 7)
    check averageDistanceApprox(ba, 10, 7) == averageDistance(a7)
    check effectiveDiameter(ba, 0.9, 10, 7) == effectiveDiameter(a7)
    let d7 = approximateNeighbourhoodFunction(dg, 10, 7)
    check averageDistanceApprox(dg, 10, 7) == averageDistance(d7)
    check effectiveDiameter(dg, 0.5, 10, 7) == effectiveDiameter(d7, 0.5)
    # Deterministic per seed, different across seeds.
    check approximateNeighbourhoodFunction(ba, 10, 7) == a7
    check approximateNeighbourhoodFunction(ba, 10, 8) != a7
