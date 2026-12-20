import nimnet/[types, graph, digraph]
import nimnet/algorithms/[planarity, layout]
import std/hashes

type OpaqueNode = object
  id: int

func hash(n: OpaqueNode): Hash = hash(n.id)
func `==`(a, b: OpaqueNode): bool = a.id == b.id

block importSmoke:
  var g = newGraph[OpaqueNode]()
  var dg = newDiGraph[OpaqueNode]()
  for i in 0 ..< 5:
    for j in i + 1 ..< 5:
      g.addEdge(OpaqueNode(id: i), OpaqueNode(id: j))
      dg.addEdge(OpaqueNode(id: i), OpaqueNode(id: j))
  doAssert not isPlanar(g)
  doAssert not isPlanar(dg)
  doAssert kuratowskiSubgraph(g).numberOfEdges == 10
  doAssert kuratowskiSubgraph(dg).numberOfEdges == 10
  doAssert checkPlanarity(g, counterexample = true).counterexample.numberOfEdges == 10
  doAssert checkPlanarity(dg, true).counterexample.numberOfEdges == 10
  let a = OpaqueNode(id: 1)
  let b = OpaqueNode(id: 2)
  let c = OpaqueNode(id: 3)
  var t = newGraph[OpaqueNode]()
  t.addEdge(a, b)
  t.addEdge(b, c)
  t.addEdge(c, a)
  var dt = newDiGraph[OpaqueNode]()
  dt.addEdge(a, b)
  dt.addEdge(b, c)
  let res = checkPlanarity(t)
  doAssert res.isPlanar
  let emb = res.embedding
  doAssert emb.checkStructure
  doAssert emb.numberOfNodes == 3 and emb.numberOfEdges == 3
  doAssert emb.hasNode(a) and a in emb and emb.hasEdge(a, b)
  doAssert emb.neighborsCwOrder(a).len == 2
  doAssert emb.traverseFace(a, b).len == 3
  doAssert emb.faces.len == 2
  doAssert emb.toGraph.numberOfEdges == 3
  var cnt = 0
  for v in emb.nodes: inc cnt
  doAssert cnt == 3
  discard combinatorialEmbeddingToPos(emb)
  discard planarLayout(t)
  discard planarLayout(dt)
  doAssert checkPlanarity(dt).embedding.checkStructure
  let e2 = newPlanarEmbedding([(a, @[b, c]), (b, @[c, a]), (c, @[a, b])])
  doAssert e2.checkStructure

import std/[unittest, tables, sets, random, monotimes, times]

# ---------------------------------------------------------------------------
# Graph builders
# ---------------------------------------------------------------------------

proc toG(n: int, edges: openArray[(int, int)]): Graph[int] =
  result = newGraph[int]()
  for v in 0 ..< n: result.addNode(v)
  for (u, v) in edges: result.addEdge(u, v)

proc completeG(n: int): Graph[int] =
  result = newGraph[int]()
  for i in 0 ..< n:
    result.addNode(i)
    for j in i + 1 ..< n: result.addEdge(i, j)

proc completeBipartite(p, q: int): Graph[int] =
  result = newGraph[int]()
  for i in 0 ..< p:
    for j in 0 ..< q: result.addEdge(i, p + j)

proc gridG(r, c: int): Graph[int] =
  result = newGraph[int]()
  for i in 0 ..< r:
    for j in 0 ..< c:
      result.addNode(i * c + j)
      if i + 1 < r: result.addEdge(i * c + j, (i + 1) * c + j)
      if j + 1 < c: result.addEdge(i * c + j, i * c + j + 1)

proc cycleG(n: int): Graph[int] =
  result = newGraph[int]()
  for i in 0 ..< n: result.addEdge(i, (i + 1) mod n)

proc pathG(n: int): Graph[int] =
  result = newGraph[int]()
  result.addNode(0)
  for i in 0 ..< n - 1: result.addEdge(i, i + 1)

proc starG(n: int): Graph[int] =
  result = newGraph[int]()
  for v in 1 ..< n: result.addEdge(0, v)

proc wheelG(n: int): Graph[int] =
  ## hub 0 plus rim 1..n-1
  result = newGraph[int]()
  for i in 1 ..< n:
    result.addEdge(0, i)
    result.addEdge(i, if i + 1 < n: i + 1 else: 1)

proc hypercubeG(d: int): Graph[int] =
  result = newGraph[int]()
  for v in 0 ..< (1 shl d):
    for k in 0 ..< d:
      if (v and (1 shl k)) == 0: result.addEdge(v, v or (1 shl k))

proc lcfG(n: int, shifts: openArray[int]): Graph[int] =
  result = cycleG(n)
  for i in 0 ..< n:
    result.addEdge(i, (i + shifts[i mod shifts.len] + n) mod n)

proc petersenG(): Graph[int] =
  result = newGraph[int]()
  for i in 0 ..< 5:
    result.addEdge(i, (i + 1) mod 5)
    result.addEdge(i, i + 5)
    result.addEdge(5 + i, 5 + (i + 2) mod 5)

proc randomTreeEdges(n: int, r: var Rand, offset = 0): seq[(int, int)] =
  for v in 1 ..< n:
    result.add (offset + r.rand(v - 1), offset + v)

proc randomTriangulationEdges(n: int, r: var Rand): seq[(int, int)] =
  ## Maximal planar graph (3n - 6 edges) grown by repeated face splitting.
  result = @[(0, 1), (1, 2), (0, 2)]
  var faces = @[(0, 1, 2), (0, 2, 1)]
  for v in 3 ..< n:
    let k = r.rand(faces.high)
    let (a, b, c) = faces[k]
    result.add (a, v)
    result.add (b, v)
    result.add (c, v)
    faces[k] = (a, b, v)
    faces.add (b, c, v)
    faces.add (c, a, v)

proc relabel(n: int, edges: seq[(int, int)], r: var Rand): seq[(int, int)] =
  var perm = newSeq[int](n)
  for i in 0 ..< n: perm[i] = i
  r.shuffle(perm)
  for (u, v) in edges: result.add (perm[u], perm[v])
  r.shuffle(result)

proc subdivided(edges: seq[(int, int)], n: int, r: var Rand,
                maxInner: int): (int, seq[(int, int)]) =
  ## Replace every edge by a path with 0..maxInner new inner nodes.
  var next = n
  var res: seq[(int, int)]
  for (u, v) in edges:
    var prev = u
    for _ in 0 ..< r.rand(maxInner):
      res.add (prev, next)
      prev = next
      inc next
    res.add (prev, v)
  (next, res)

proc undirectedEdges(g: Graph[int]): HashSet[(int, int)] =
  for (u, v) in g.edges:
    if u != v: result.incl (min(u, v), max(u, v))

# ---------------------------------------------------------------------------
# Certificate validation
# ---------------------------------------------------------------------------

proc embeddingMatches(g: Graph[int], emb: PlanarEmbedding[int]): bool =
  ## Valid rotation system whose underlying graph is ``g`` without self-loops.
  if not emb.checkStructure: return false
  if emb.numberOfNodes != g.numberOfNodes: return false
  for v in g.nodes:
    if v notin emb: return false
  let ge = undirectedEdges(g)
  if emb.numberOfEdges != ge.len: return false
  for (u, v) in ge:
    if not (emb.hasEdge(u, v) and emb.hasEdge(v, u)): return false
  undirectedEdges(emb.toGraph) == ge

proc isKuratowski(h: Graph[int]): bool =
  ## True iff ``h`` (no isolated nodes) is a subdivision of K5 or K3,3.
  var deg = initTable[int, int]()
  for u in h.nodes:
    deg[u] = h.adj[u].len
    if u in h.adj[u]: return false
  var branch: seq[int]
  var inner = 0
  for u, d in deg:
    if d < 2: return false
    if d > 2: branch.add u
    else: inc inner
  var pairs = initHashSet[(int, int)]()
  var innerVisits = 0
  var degSum = 0
  for s in branch:
    for first in h.adj[s].keys:
      inc degSum
      var prev = s
      var cur = first
      while deg[cur] == 2:
        inc innerVisits
        var nxt = -1
        for x in h.adj[cur].keys:
          if x != prev: nxt = x
        prev = cur
        cur = nxt
      if cur == s: return false
      pairs.incl (min(s, cur), max(s, cur))
  if innerVisits != 2 * inner: return false   # stray cycles of degree-2 nodes
  if pairs.len * 2 != degSum: return false    # parallel branch paths
  if branch.len == 5:
    for s in branch:
      if deg[s] != 4: return false
    return pairs.len == 10
  if branch.len == 6:
    for s in branch:
      if deg[s] != 3: return false
    if pairs.len != 9: return false
    # 2-colour the branch graph; K3,3 iff bipartite with sides 3 + 3
    var side = initTable[int, int]()
    side[branch[0]] = 0
    var changed = true
    while changed:
      changed = false
      for (x, y) in pairs:
        if x in side and y notin side:
          side[y] = 1 - side[x]
          changed = true
        elif y in side and x notin side:
          side[x] = 1 - side[y]
          changed = true
    if side.len != 6: return false
    var zeros = 0
    for (x, y) in pairs:
      if side[x] == side[y]: return false
    for _, s in side:
      if s == 0: inc zeros
    return zeros == 3
  false

proc counterexampleOk(g: Graph[int], h: Graph[int]): bool =
  for (u, v) in h.edges:
    if u == v or not g.hasEdge(u, v): return false
  isKuratowski(h)

# ---------------------------------------------------------------------------
# Drawing validation
# ---------------------------------------------------------------------------

type IPt = tuple[x, y: int]

func orient(a, b, c: IPt): int =
  let v = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
  cmp(v, 0)

func onSegment(a, b, p: IPt): bool =
  orient(a, b, p) == 0 and min(a.x, b.x) <= p.x and p.x <= max(a.x, b.x) and
    min(a.y, b.y) <= p.y and p.y <= max(a.y, b.y)

func segmentsMeet(a, b, c, d: IPt): bool =
  let o1 = orient(a, b, c)
  let o2 = orient(a, b, d)
  let o3 = orient(c, d, a)
  let o4 = orient(c, d, b)
  if o1 * o2 < 0 and o3 * o4 < 0: return true
  onSegment(a, b, c) or onSegment(a, b, d) or onSegment(c, d, a) or
    onSegment(c, d, b)

proc drawingIsPlanar(g: Graph[int], pos: Table[int, IPt]): bool =
  ## Exact check: distinct node positions, no node on a non-incident edge and
  ## no two edges without a common endpoint meet.
  var seenPos = initHashSet[IPt]()
  for v in g.nodes:
    if v notin pos: return false
    if pos[v] in seenPos: return false
    seenPos.incl pos[v]
  var es: seq[(int, int)]
  for e in undirectedEdges(g): es.add e
  for (u, v) in es:
    for w in g.nodes:
      if w != u and w != v and onSegment(pos[u], pos[v], pos[w]): return false
  for i in 0 ..< es.len:
    for j in i + 1 ..< es.len:
      let (a, b) = es[i]
      let (c, d) = es[j]
      if a == c or a == d or b == c or b == d: continue
      if segmentsMeet(pos[a], pos[b], pos[c], pos[d]): return false
  true

proc floatDrawingHasCrossing(g: Graph[int], pos: Layout[int]): bool =
  ## Proper (interior) crossings of float segments, with a small tolerance.
  const eps = 1e-9
  proc o(a, b, c: Position): float =
    (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
  var es: seq[(int, int)]
  for e in undirectedEdges(g): es.add e
  for i in 0 ..< es.len:
    for j in i + 1 ..< es.len:
      let (a, b) = es[i]
      let (c, d) = es[j]
      if a == c or a == d or b == c or b == d: continue
      let o1 = o(pos[a], pos[b], pos[c])
      let o2 = o(pos[a], pos[b], pos[d])
      let o3 = o(pos[c], pos[d], pos[a])
      let o4 = o(pos[c], pos[d], pos[b])
      if ((o1 > eps and o2 < -eps) or (o1 < -eps and o2 > eps)) and
         ((o3 > eps and o4 < -eps) or (o3 < -eps and o4 > eps)):
        return true
  false

proc gridDrawingOk(g: Graph[int]): bool =
  let res = checkPlanarity(g)
  if not res.isPlanar: return false
  let pos = combinatorialEmbeddingToPos(res.embedding)
  if pos.len != g.numberOfNodes: return false
  let n = g.numberOfNodes
  if n >= 4:
    for p in pos.values:
      if p.x < 0 or p.x > 2 * n - 4 or p.y < 0 or p.y > n - 2: return false
  drawingIsPlanar(g, pos)

proc layoutOk(g: Graph[int], scale = 1.0, center: Position = (0.0, 0.0)): bool =
  let pos = planarLayout(g, scale, center)
  if pos.len != g.numberOfNodes: return false
  var maxOff = 0.0
  for p in pos.values:
    let off = max(abs(p.x - center.x), abs(p.y - center.y))
    if off > scale + 1e-9: return false
    maxOff = max(maxOff, off)
  if g.numberOfNodes >= 2 and abs(maxOff - scale) > 1e-9: return false
  not floatDrawingHasCrossing(g, pos)

# ---------------------------------------------------------------------------
# Deterministic G(n, p) generator shared with the networkx oracle
# ---------------------------------------------------------------------------

type SplitMix64 = object
  s: uint64

proc next(r: var SplitMix64): uint64 =
  r.s += 0x9E3779B97F4A7C15'u64
  var z = r.s
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

proc nextGnp(r: var SplitMix64): (int, seq[(int, int)]) =
  let n = 5 + int(r.next() mod 26'u64)
  let d10 = 15'u64 + r.next() mod 46'u64
  var edges: seq[(int, int)]
  for i in 0 ..< n:
    for j in i + 1 ..< n:
      if r.next() mod uint64(10 * (n - 1)) < d10:
        edges.add (i, j)
  (n, edges)

# Expected answers computed with networkx 3.6.1 (Python 3.13):
#
#   import networkx as nx
#   MASK = (1 << 64) - 1
#   class SplitMix64:
#       def __init__(self, seed): self.state = seed & MASK
#       def next(self):
#           self.state = (self.state + 0x9E3779B97F4A7C15) & MASK
#           z = self.state
#           z = ((z ^ (z >> 30)) * 0xBF58476D1CE4E5B9) & MASK
#           z = ((z ^ (z >> 27)) * 0x94D049BB133111EB) & MASK
#           return z ^ (z >> 31)
#   def gen(rng):
#       n = 5 + rng.next() % 26
#       d10 = 15 + rng.next() % 46
#       edges = [(i, j) for i in range(n) for j in range(i + 1, n)
#                if rng.next() % (10 * (n - 1)) < d10]   # evaluated in order
#       return n, edges
#   rng = SplitMix64(0x5EED1234)
#   for _ in range(400):
#       n, edges = gen(rng)
#       g = nx.Graph(); g.add_nodes_from(range(n)); g.add_edges_from(edges)
#       answers.append("1" if nx.check_planarity(g)[0] else "0")
#       counts.append(len(edges))
#
# (the edge list comprehension above consumes the generator in the same
# order as the explicit double loop used by the Nim generator).
const
  gnpSeed = 0x5EED1234'u64
  nxPlanar =
    "0011101000000010010000001000001100100100000000010000010010001110100010" &
    "1110100001011101000011100100101101010111001000000101001000110101000011" &
    "0101000000100001001000000000100100010010100010010000001000000000110000" &
    "0100000101110010001011000101010000001001011010100000100110100000001000" &
    "1000001011100011110000011000111001100011001100011011100000111010010010" &
    "01000001010000111000110110100000000001000100000001"
  nxEdgeCounts = [27, 37, 5, 15, 5, 32, 8, 16, 46, 30, 22, 49, 58, 29, 12, 24,
    25, 25, 15, 21, 15, 56, 19, 36, 22, 54, 10, 28, 38, 51, 12, 33, 36, 22, 14,
    54, 18, 19, 53, 89, 54, 16, 34, 35, 54, 66, 28, 20, 26, 26, 41, 50, 29, 17,
    10, 21, 23, 57, 39, 80, 9, 24, 16, 22, 27, 41, 43, 33, 15, 21, 12, 20, 33,
    31, 24, 41, 19, 50, 24, 5, 42, 28, 7, 26, 66, 31, 26, 37, 65, 42, 39, 30,
    29, 14, 42, 9, 46, 25, 20, 39, 7, 26, 55, 22, 52, 12, 28, 22, 34, 13, 45,
    36, 15, 31, 32, 29, 22, 10, 46, 27, 59, 8, 51, 15, 6, 59, 75, 32, 8, 11,
    50, 18, 10, 20, 37, 55, 50, 23, 20, 10, 51, 19, 24, 13, 43, 20, 37, 19, 41,
    34, 18, 86, 41, 10, 37, 10, 37, 32, 20, 36, 63, 61, 27, 22, 31, 50, 10, 27,
    7, 35, 39, 11, 39, 25, 17, 8, 22, 59, 7, 71, 9, 26, 24, 52, 30, 28, 81, 17,
    23, 12, 20, 15, 13, 54, 2, 71, 24, 62, 44, 58, 41, 31, 35, 25, 13, 29, 69,
    26, 16, 79, 15, 26, 51, 10, 25, 30, 24, 7, 28, 5, 17, 10, 65, 58, 11, 41,
    37, 16, 11, 52, 10, 7, 21, 37, 36, 7, 13, 13, 61, 22, 63, 27, 34, 51, 72,
    16, 4, 36, 50, 27, 18, 22, 11, 45, 17, 88, 24, 41, 29, 92, 41, 44, 16, 31,
    33, 27, 5, 59, 20, 71, 73, 53, 47, 45, 64, 27, 12, 36, 24, 53, 6, 58, 30,
    25, 57, 33, 10, 45, 26, 8, 16, 28, 60, 93, 17, 9, 28, 5, 62, 53, 32, 27,
    51, 26, 20, 28, 88, 33, 15, 11, 6, 48, 67, 14, 14, 49, 41, 35, 26, 12, 48,
    15, 21, 26, 50, 30, 27, 17, 33, 48, 32, 24, 9, 44, 19, 28, 10, 41, 24, 16,
    33, 88, 15, 39, 45, 16, 67, 53, 18, 37, 19, 17, 84, 18, 19, 27, 37, 13, 26,
    14, 39, 32, 15, 40, 31, 15, 14, 64, 48, 68, 17, 22, 10, 15, 24, 27, 17, 28,
    27, 51, 56, 65, 35, 46, 86, 39, 32, 17, 17, 62, 69, 14, 21, 10, 21, 41, 26,
    10, 75, 6]

proc elapsedMs(t0: MonoTime): int64 = (getMonoTime() - t0).inMilliseconds

# ---------------------------------------------------------------------------
# Tests
# ---------------------------------------------------------------------------

suite "planarity: small known graphs":
  test "empty, single node and single edge":
    let g0 = newGraph[int]()
    check isPlanar(g0)
    let r0 = checkPlanarity(g0)
    check r0.isPlanar
    check r0.embedding.numberOfNodes == 0
    check r0.embedding.checkStructure
    check r0.embedding.faces.len == 0
    check combinatorialEmbeddingToPos(r0.embedding).len == 0
    check planarLayout(g0).len == 0
    var g1 = newGraph[int]()
    g1.addNode(7)
    check isPlanar(g1)
    check embeddingMatches(g1, checkPlanarity(g1).embedding)
    check checkPlanarity(g1).embedding.faces.len == 0
    check planarLayout(g1, center = (3.0, -2.0))[7] == (3.0, -2.0)
    let g2 = toG(2, [(0, 1)])
    check isPlanar(g2)
    check embeddingMatches(g2, checkPlanarity(g2).embedding)
    check checkPlanarity(g2).embedding.faces == @[@[0, 1]]
    check gridDrawingOk(g2)
    check layoutOk(g2)
    let g3 = toG(3, [])
    check gridDrawingOk(g3)
    check layoutOk(g3, scale = 2.0)

  test "classic planar graphs":
    var k5e = completeG(5)
    k5e.removeEdge(0, 1)
    var k33e = completeBipartite(3, 3)
    k33e.removeEdge(0, 3)
    var octa = completeG(6)
    for (u, v) in [(0, 1), (2, 3), (4, 5)]: octa.removeEdge(u, v)
    let planar = @[
      ("K4", completeG(4)), ("K2,20", completeBipartite(2, 20)),
      ("K5 - e", k5e), ("K3,3 - e", k33e),
      ("grid 10x10", gridG(10, 10)), ("wheel 12", wheelG(12)),
      ("cube", hypercubeG(3)),
      ("dodecahedron", lcfG(20, [10, 7, 4, -4, -7, 10, -4, 7, -7, 4])),
      ("octahedron", octa),
      ("cycle 9", cycleG(9)), ("path 9", pathG(9))]
    for (name, g) in planar:
      checkpoint name
      check isPlanar(g)
      let r = checkPlanarity(g, counterexample = true)
      check r.isPlanar
      check r.counterexample.numberOfNodes == 0
      check embeddingMatches(g, r.embedding)
      # connected planar graph: F = E - V + 2
      check r.embedding.faces.len == g.numberOfEdges - g.numberOfNodes + 2
      expect NimNetUnfeasible:
        discard kuratowskiSubgraph(g)

  test "outerplanar fans and trees":
    var r = initRand(11)
    for n in [3, 4, 10, 40]:
      var fan = cycleG(n)
      for i in 2 ..< n - 1: fan.addEdge(0, i)
      check isPlanar(fan)
      check embeddingMatches(fan, checkPlanarity(fan).embedding)
    for trial in 0 ..< 20:
      let n = 2 + r.rand(60)
      let t = toG(n, randomTreeEdges(n, r))
      check isPlanar(t)
      let emb = checkPlanarity(t).embedding
      check embeddingMatches(t, emb)
      check emb.faces.len == 1
      check gridDrawingOk(t)

  test "classic non-planar graphs":
    var rr = initRand(5)
    let (sn, se) = subdivided(@[(0, 3), (0, 4), (0, 5), (1, 3), (1, 4),
                                (1, 5), (2, 3), (2, 4), (2, 5)], 6, rr, 3)
    let nonPlanar = @[
      ("K5", completeG(5)), ("K3,3", completeBipartite(3, 3)),
      ("K6", completeG(6)), ("K4,4", completeBipartite(4, 4)),
      ("Petersen", petersenG()), ("Q4", hypercubeG(4)),
      ("K3,3 subdivided", toG(sn, se))]
    for (name, g) in nonPlanar:
      checkpoint name
      check not isPlanar(g)
      let r = checkPlanarity(g, counterexample = true)
      check not r.isPlanar
      check counterexampleOk(g, r.counterexample)
      check counterexampleOk(g, kuratowskiSubgraph(g))
      expect NimNetUnfeasible:
        discard planarLayout(g)
    check kuratowskiSubgraph(completeG(5)).numberOfEdges == 10
    check kuratowskiSubgraph(completeBipartite(3, 3)).numberOfEdges == 9
    check undirectedEdges(kuratowskiSubgraph(toG(sn, se))) ==
      undirectedEdges(toG(sn, se))

  test "self-loops do not affect planarity":
    var k4 = completeG(4)
    for v in 0 ..< 4: k4.addEdge(v, v)
    check isPlanar(k4)
    let r = checkPlanarity(k4)
    check r.isPlanar
    check r.embedding.numberOfEdges == 6
    check embeddingMatches(k4, r.embedding)
    check gridDrawingOk(k4)
    var k5 = completeG(5)
    k5.addEdge(2, 2)
    check not isPlanar(k5)
    let c = checkPlanarity(k5, counterexample = true)
    check not c.isPlanar
    check counterexampleOk(k5, c.counterexample)
    check c.counterexample.numberOfEdges == 10

  test "disconnected graphs and isolated nodes":
    var g = completeG(4)
    for i in 0 ..< 5: g.addEdge(10 + i, 10 + (i + 1) mod 5)
    g.addNode(20)
    g.addNode(21)
    for v in 30 ..< 40: g.addEdge(v, v + 1)
    check isPlanar(g)
    let r = checkPlanarity(g)
    check embeddingMatches(g, r.embedding)
    # faces per component with edges: K4 -> 4, C5 -> 2, path -> 1
    check r.embedding.faces.len == 7
    check gridDrawingOk(g)
    check layoutOk(g)
    var bad = g
    for i in 0 ..< 5:
      for j in i + 1 ..< 5: bad.addEdge(50 + i, 50 + j)
    check not isPlanar(bad)
    let k = kuratowskiSubgraph(bad)
    check counterexampleOk(bad, k)
    for v in k.nodes: check v >= 50

  test "blocks sharing cut vertices":
    var g = completeG(4)
    for (u, v) in [(3, 4), (3, 5), (3, 6), (4, 5), (4, 6), (5, 6)]:
      g.addEdge(u, v)
    for (u, v) in [(6, 7), (7, 8), (8, 6), (8, 9)]:
      g.addEdge(u, v)
    check isPlanar(g)
    check embeddingMatches(g, checkPlanarity(g).embedding)
    check gridDrawingOk(g)

  test "DiGraph overloads ignore direction":
    var dk5 = newDiGraph[int]()
    for i in 0 ..< 5:
      for j in 0 ..< 5:
        if i != j: dk5.addEdge(i, j)    # both directions
    check not isPlanar(dk5)
    let k = kuratowskiSubgraph(dk5)
    check k.numberOfEdges == 10
    check isKuratowski(k)
    let c = checkPlanarity(dk5, counterexample = true)
    check not c.isPlanar
    check c.counterexample.numberOfEdges == 10
    var dk4 = newDiGraph[int]()
    for i in 0 ..< 4:
      for j in i + 1 ..< 4:
        if (i + j) mod 2 == 0: dk4.addEdge(i, j) else: dk4.addEdge(j, i)
    dk4.addEdge(1, 0)
    dk4.addEdge(2, 2)
    check isPlanar(dk4)
    let r = checkPlanarity(dk4)
    check r.isPlanar
    check r.embedding.checkStructure
    check r.embedding.numberOfEdges == 6
    check r.embedding.faces.len == 4
    let pos = planarLayout(dk4)
    check pos.len == 4
    var dk33 = newDiGraph[int]()
    for a in 0 ..< 3:
      for b in 3 ..< 6: dk33.addEdge(b, a)
    check not isPlanar(dk33)
    check isKuratowski(kuratowskiSubgraph(dk33))
    expect NimNetUnfeasible:
      discard kuratowskiSubgraph(dk4)
    expect NimNetUnfeasible:
      discard planarLayout(dk33)

suite "PlanarEmbedding API":
  test "hand-built triangle":
    let emb = newPlanarEmbedding([(1, @[2, 3]), (2, @[3, 1]), (3, @[1, 2])])
    check emb.checkStructure
    check emb.numberOfNodes == 3
    check emb.numberOfEdges == 3
    check emb.hasNode(2) and 2 in emb and 4 notin emb
    check emb.hasEdge(1, 2) and emb.hasEdge(2, 1) and not emb.hasEdge(1, 4)
    check emb.neighborsCwOrder(2) == @[3, 1]
    check emb.traverseFace(1, 2) == @[1, 2, 3]
    check emb.traverseFace(2, 1) == @[2, 1, 3]
    check emb.faces.len == 2
    var ns: seq[int]
    for v in emb.nodes: ns.add v
    check ns == @[1, 2, 3]
    check undirectedEdges(emb.toGraph) == toHashSet([(1, 2), (1, 3), (2, 3)])
    let pos = combinatorialEmbeddingToPos(emb)
    check pos.len == 3
    check drawingIsPlanar(toG(4, [(1, 2), (2, 3), (3, 1)]).subgraph([1, 2, 3]), pos)

  test "neighbours given only as targets get empty rotations":
    let emb = newPlanarEmbedding([(1, @[2])])
    check emb.numberOfNodes == 2
    check emb.neighborsCwOrder(2).len == 0
    check not emb.checkStructure     # 2 -> 1 is missing

  test "malformed rotation systems":
    check not newPlanarEmbedding([(1, @[1])]).checkStructure
    check not newPlanarEmbedding([(1, @[2, 2]), (2, @[1, 1])]).checkStructure
    let missing = newPlanarEmbedding([(1, @[2, 3]), (2, @[1]), (3, @[])])
    check not missing.checkStructure
    expect NimNetError:
      discard missing.faces
    expect NimNetError:
      discard missing.traverseFace(1, 2)
    expect NimNetError:
      discard combinatorialEmbeddingToPos(missing)
    expect NimNetError:
      discard newPlanarEmbedding([(1, @[2]), (2, @[1]), (1, @[2])])

  test "toroidal rotation of K4 fails Euler's formula":
    let emb = checkPlanarity(completeG(4)).embedding
    var rot: seq[(int, seq[int])]
    for v in emb.nodes: rot.add (v, emb.neighborsCwOrder(v))
    check newPlanarEmbedding(rot).checkStructure
    check newPlanarEmbedding(rot).faces.len == 4
    swap(rot[0][1][0], rot[0][1][1])
    let twisted = newPlanarEmbedding(rot)
    check not twisted.checkStructure
    check twisted.faces.len == 2           # genus 1: V - E + F = 0
    expect NimNetError:
      discard combinatorialEmbeddingToPos(twisted)

  test "lookup errors":
    let emb = checkPlanarity(pathG(3)).embedding
    expect NodeNotFound:
      discard emb.neighborsCwOrder(99)
    expect NodeNotFound:
      discard emb.traverseFace(0, 99)
    expect EdgeNotFound:
      discard emb.traverseFace(0, 2)
    check emb.traverseFace(0, 1) == @[0, 1, 2, 1]

  test "rotation systems round-trip through newPlanarEmbedding":
    var r = initRand(3)
    for trial in 0 ..< 20:
      let n = 4 + r.rand(40)
      var edges = randomTriangulationEdges(n, r)
      r.shuffle(edges)
      edges.setLen(edges.len - r.rand(edges.len div 2))
      let g = toG(n, relabel(n, edges, r))
      let emb = checkPlanarity(g).embedding
      check embeddingMatches(g, emb)
      var rot: seq[(int, seq[int])]
      for v in emb.nodes: rot.add (v, emb.neighborsCwOrder(v))
      let again = newPlanarEmbedding(rot)
      check again.checkStructure
      check again.faces == emb.faces

suite "Kuratowski subgraphs":
  test "edge attributes are copied":
    var g = completeG(5)
    g.addWeightedEdge(1, 3, 2.5)
    let k = kuratowskiSubgraph(g)
    check k.getEdgeAttr(1, 3).getWeight() == 2.5
    check k.getEdgeAttr(0, 1).getWeight() == 1.0

  test "subdivisions of K5 / K3,3 with planar attachments":
    var r = initRand(2024)
    let k5 = @[(0, 1), (0, 2), (0, 3), (0, 4), (1, 2), (1, 3), (1, 4), (2, 3),
               (2, 4), (3, 4)]
    let k33 = @[(0, 3), (0, 4), (0, 5), (1, 3), (1, 4), (1, 5), (2, 3), (2, 4),
                (2, 5)]
    for trial in 0 ..< 40:
      let base = if trial mod 2 == 0: k5 else: k33
      let baseN = if trial mod 2 == 0: 5 else: 6
      var (n, edges) = subdivided(base, baseN, r, 4)
      # glue a random triangulation and a random tree at single nodes
      let t = 3 + r.rand(25)
      let glue = r.rand(n - 1)
      for (a, b) in randomTriangulationEdges(t, r):
        let ma = if a == 0: glue else: n + a - 1
        let mb = if b == 0: glue else: n + b - 1
        edges.add (ma, mb)
      n += t - 1
      let tn = 2 + r.rand(15)
      let root = r.rand(n - 1)
      for (a, b) in randomTreeEdges(tn, r):
        let ma = if a == 0: root else: n + a - 1
        let mb = if b == 0: root else: n + b - 1
        edges.add (ma, mb)
      n += tn - 1
      let g = toG(n, relabel(n, edges, r))
      check not isPlanar(g)
      let c = checkPlanarity(g, counterexample = true)
      check not c.isPlanar
      check counterexampleOk(g, c.counterexample)
      # the subdivision is the only non-planar block: extra edges inside
      # the original non-planar part may still be added
      var h = g
      for _ in 0 ..< 3:
        let u = r.rand(n - 1)
        let v = r.rand(n - 1)
        if u != v: h.addEdge(u, v)
      check not isPlanar(h)
      check counterexampleOk(h, kuratowskiSubgraph(h))

  test "K3,3 hidden in random sparse graphs":
    var r = initRand(77)
    for trial in 0 ..< 30:
      let n = 12 + r.rand(50)
      var edges = randomTreeEdges(n, r)
      for _ in 0 ..< r.rand(n div 4):
        edges.add (r.rand(n - 1), r.rand(n - 1))
      var pick: seq[int]
      for v in 0 ..< n: pick.add v
      r.shuffle(pick)
      for a in 0 ..< 3:
        for b in 3 ..< 6: edges.add (pick[a], pick[b])
      var g = toG(n, edges)
      check not isPlanar(g)
      let k = kuratowskiSubgraph(g)
      check counterexampleOk(g, k)

  test "grid with a long interior chord":
    var g = gridG(15, 15)
    g.addEdge(3 * 15 + 3, 11 * 15 + 11)
    check not isPlanar(g)
    let k = kuratowskiSubgraph(g)
    check counterexampleOk(g, k)
    check k.hasEdge(3 * 15 + 3, 11 * 15 + 11)
    var corner = gridG(15, 15)
    corner.addEdge(0, 15 * 15 - 1)       # both on the outer face
    check isPlanar(corner)
    check embeddingMatches(corner, checkPlanarity(corner).embedding)

suite "cross-validation against networkx.check_planarity":
  test "400 deterministic G(n, p) graphs":
    var rng = SplitMix64(s: gnpSeed)
    var planarSeen = 0
    for i in 0 ..< nxEdgeCounts.len:
      let (n, edges) = rng.nextGnp()
      checkpoint "graph " & $i
      check edges.len == nxEdgeCounts[i]
      let g = toG(n, edges)
      let expected = nxPlanar[i] == '1'
      check isPlanar(g) == expected
      let r = checkPlanarity(g, counterexample = true)
      check r.isPlanar == expected
      if expected:
        inc planarSeen
        check embeddingMatches(g, r.embedding)
        check gridDrawingOk(g)
      else:
        check counterexampleOk(g, r.counterexample)
      var dg = newDiGraph[int]()
      for v in 0 ..< n: dg.addNode(v)
      for k in 0 ..< edges.len:
        let (u, v) = edges[k]
        if (k + i) mod 3 == 0: dg.addEdge(v, u) else: dg.addEdge(u, v)
      check isPlanar(dg) == expected
    check planarSeen == 133

  test "random subgraphs of triangulations are planar":
    var r = initRand(99)
    for trial in 0 ..< 100:
      let n = 4 + r.rand(60)
      var edges = randomTriangulationEdges(n, r)
      check edges.len == 3 * n - 6
      r.shuffle(edges)
      edges.setLen(edges.len - r.rand(edges.len - 1))
      let g = toG(n, relabel(n, edges, r))
      check isPlanar(g)
      let res = checkPlanarity(g)
      check embeddingMatches(g, res.embedding)
      # a maximal planar graph plus any new edge is non-planar
      if trial mod 5 == 0:
        let full = toG(n, randomTriangulationEdges(n, r))
        var extra = full
        block addOne:
          for u in 0 ..< n:
            for v in u + 1 ..< n:
              if not full.hasEdge(u, v):
                extra.addEdge(u, v)
                break addOne
        if extra.numberOfEdges > full.numberOfEdges:
          check not isPlanar(extra)

suite "straight-line planar drawings":
  test "grid, wheel, cube, dodecahedron and K4":
    for g in [completeG(4), gridG(10, 10), wheelG(15), hypercubeG(3),
              lcfG(20, [10, 7, 4, -4, -7, 10, -4, 7, -7, 4]), cycleG(30),
              completeBipartite(2, 12)]:
      check gridDrawingOk(g)
      check layoutOk(g)
      check layoutOk(g, scale = 5.0, center = (1.0, 2.0))

  test "random 50-node triangulations and their subgraphs":
    var r = initRand(42)
    for trial in 0 ..< 20:
      var edges = randomTriangulationEdges(50, r)
      let tri = toG(50, relabel(50, edges, r))
      check gridDrawingOk(tri)
      check layoutOk(tri)
      r.shuffle(edges)
      edges.setLen(edges.len - r.rand(edges.len - 1))
      let sparse = toG(50, edges)
      check gridDrawingOk(sparse)
      check layoutOk(sparse)

  test "disconnected graphs, trees and isolated nodes":
    var r = initRand(8)
    for trial in 0 ..< 15:
      var g = newGraph[int]()
      var offset = 0
      for comp in 0 ..< 1 + r.rand(4):
        let n = 1 + r.rand(12)
        for v in 0 ..< n: g.addNode(offset + v)
        if n >= 3 and r.rand(1) == 0:
          for (a, b) in randomTriangulationEdges(n, r):
            g.addEdge(offset + a, offset + b)
        else:
          for (a, b) in randomTreeEdges(n, r, offset): g.addEdge(a, b)
        offset += n
      check gridDrawingOk(g)
      check layoutOk(g)

  test "non-planar input raises":
    expect NimNetUnfeasible:
      discard planarLayout(completeG(5))
    expect NimNetUnfeasible:
      discard planarLayout(petersenG())

suite "scalability (iterative, linear time)":
  test "100k-node path (full pipeline) and cycle, 50k-leaf star":
    block:
      let g = pathG(100_000)
      let t0 = getMonoTime()
      check isPlanar(g)
      let tTest = elapsedMs(t0)
      let t1 = getMonoTime()
      let res = checkPlanarity(g)
      check res.isPlanar
      let tEmb = elapsedMs(t1)
      check res.embedding.checkStructure
      let t2 = getMonoTime()
      let pos = combinatorialEmbeddingToPos(res.embedding)
      let tPos = elapsedMs(t2)
      check pos.len == 100_000
      echo "  path 100k: isPlanar ", tTest, " ms, checkPlanarity ", tEmb,
        " ms, grid drawing ", tPos, " ms"
      check tTest < 10_000
    block:
      let g = cycleG(100_000)
      let t0 = getMonoTime()
      check isPlanar(g)
      echo "  cycle 100k: isPlanar ", elapsedMs(t0), " ms"
    block:
      let g = starG(50_000)
      let res = checkPlanarity(g)
      check res.isPlanar
      check res.embedding.checkStructure

  test "100k-node random triangulation":
    var r = initRand(100)
    let g = toG(100_000, randomTriangulationEdges(100_000, r))
    check g.numberOfEdges == 3 * 100_000 - 6
    let t0 = getMonoTime()
    check isPlanar(g)
    let tTest = elapsedMs(t0)
    let t1 = getMonoTime()
    let res = checkPlanarity(g)
    check res.isPlanar
    let tEmb = elapsedMs(t1)
    check res.embedding.checkStructure
    let t2 = getMonoTime()
    let pos = combinatorialEmbeddingToPos(res.embedding)
    let tPos = elapsedMs(t2)
    var uniq = initHashSet[IPt]()
    for p in pos.values: uniq.incl p
    check uniq.len == 100_000
    echo "  triangulation 100k: isPlanar ", tTest, " ms, checkPlanarity ",
      tEmb, " ms, grid drawing ", tPos, " ms"
    check tTest < 10_000

  test "large non-planar grid":
    var g = gridG(200, 200)
    g.addEdge(5 * 200 + 5, 150 * 200 + 150)
    let t0 = getMonoTime()
    check not isPlanar(g)
    echo "  grid 200x200 + chord: isPlanar ", elapsedMs(t0), " ms"