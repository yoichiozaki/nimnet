## Cohesive-subgraph algorithms: maximal/maximum/max-weight cliques,
## greedy/DSatur/exact coloring, core/truss/onion decompositions and
## densest subgraph. Randomized cross-validation against brute force,
## ported reference implementations and NetworkX 3.6 constants.

import nimnet/[types, graph, digraph]
import nimnet/algorithms/[clique, coloring, core, densest]
import std/hashes

type OpaqueNode = object
  id: int

func hash(n: OpaqueNode): Hash = hash(n.id)
func `==`(a, b: OpaqueNode): bool = a.id == b.id

const allStrategies = ["largest_first", "smallest_last", "sequential",
  "random_sequential", "independent_set", "connected_sequential",
  "connected_sequential_bfs", "connected_sequential_dfs",
  "saturation_largest_first", "DSATUR", "dsatur"]
const allDensest = ["fista", "greedy++", "greedy_plus_plus", "charikar", "exact"]

block importSmoke:
  # Instantiates every public proc with a hash/==-only node type before any
  # std module is imported by this test.
  let a = OpaqueNode(id: 1)
  let b = OpaqueNode(id: 2)
  let c = OpaqueNode(id: 3)
  let d = OpaqueNode(id: 4)
  var g = newGraph[OpaqueNode]()
  g.addEdge(a, b)
  g.addEdge(b, c)
  g.addEdge(a, c)
  g.addEdge(c, d)
  discard findCliques(g)
  discard numberOfCliques(g)
  discard maxClique(g)
  discard cliqueNumber(g)
  discard enumerateAllCliques(g)
  discard maxWeightClique(g)
  discard maxWeightClique(g, "")
  discard makeMaxCliqueGraph(g)
  discard nodeCliqueNumber(g, d)
  for s in allStrategies:
    discard isProperColoring(g, greedyColor(g, s))
  discard greedyColor(g, "random_sequential", 7)
  discard greedyColor(g)
  discard chromaticNumber(g)
  discard exactColoring(g)
  discard chromaticNumberExact(g)
  discard equitableColor(g, 3)
  discard coreNumber(g)
  discard kCore(g, 2)
  discard kShell(g, 2)
  discard kCrust(g, 1)
  discard kCorona(g, 1)
  discard trussDecomposition(g)
  discard trussNumbers(g)
  discard kTruss(g, 3)
  discard kTruss(g, 1)
  discard onionLayers(g)
  for alg in allDensest:
    discard densestSubgraph(g, 3, alg)
  discard densestSubgraph(g)
  var dg = newDiGraph[OpaqueNode]()
  dg.addEdge(a, b)
  dg.addEdge(b, a)
  discard coreNumber(dg)
  for mode in ["all", "in", "out"]:
    discard coreNumber(dg, mode)

import std/[unittest, tables, sets, random, algorithm, json, bitops]
import nimnet/generators/[classic, small]

# =============================================================================
# Helpers and brute-force oracles
# =============================================================================

proc mkGraph(n: int, edges: openArray[(int, int)]): Graph[int] =
  result = newGraph[int]()
  for i in 0 ..< n: result.addNode(i)
  for (u, v) in edges: result.addEdge(u, v)

proc randomEdges(rng: var Rand, n: int, p: float): seq[(int, int)] =
  for u in 0 ..< n:
    for v in u + 1 ..< n:
      if rng.rand(1.0) < p: result.add((u, v))

proc randomP(rng: var Rand): float =
  [0.1, 0.2, 0.3, 0.45, 0.6, 0.75, 0.9][rng.rand(6)]

proc adjMasks(n: int, edges: openArray[(int, int)]): seq[int] =
  ## Loop-free adjacency bitmasks.
  result = newSeq[int](n)
  for (u, v) in edges:
    if u != v:
      result[u] = result[u] or (1 shl v)
      result[v] = result[v] or (1 shl u)

proc isCliqueMask(am: seq[int], s: int): bool =
  for i in 0 ..< am.len:
    if ((s shr i) and 1) == 1 and (s and not (am[i] or (1 shl i))) != 0:
      return false
  true

proc toMask(s: HashSet[int]): int =
  for v in s: result = result or (1 shl v)

proc toMask(s: seq[int]): int =
  for v in s: result = result or (1 shl v)

proc bruteMaximalCliques(am: seq[int]): seq[int] =
  let n = am.len
  for s in 1 ..< (1 shl n):
    if isCliqueMask(am, s):
      var maximal = true
      for v in 0 ..< n:
        if ((s shr v) and 1) == 0 and (am[v] and s) == s:
          maximal = false
          break
      if maximal: result.add(s)
  result.sort()

proc bruteAllCliques(am: seq[int]): seq[int] =
  for s in 1 ..< (1 shl am.len):
    if isCliqueMask(am, s): result.add(s)
  result.sort()

proc kColorable(am: seq[int], k: int): bool =
  let n = am.len
  var col = newSeq[int](n)
  for i in 0 ..< n: col[i] = -1
  proc rec(i: int, col: var seq[int]): bool =
    if i == n: return true
    for c in 0 ..< k:
      var ok = true
      for j in 0 ..< i:
        if ((am[i] shr j) and 1) == 1 and col[j] == c:
          ok = false
          break
      if ok:
        col[i] = c
        if rec(i + 1, col): return true
    col[i] = -1
    false
  rec(0, col)

proc bruteChromatic(am: seq[int]): int =
  if am.len == 0: return 0
  result = 1
  while not kColorable(am, result): inc result

proc properIgnoringLoops(g: Graph[int], col: Table[int, int]): bool =
  for v in g.nodes:
    if v notin col: return false
  for (u, v) in g.edges:
    if u != v and col[u] == col[v]: return false
  true

proc numColors(col: Table[int, int]): int =
  ## Number of distinct colors; also checks that they are 0 ..< k.
  var seen = initHashSet[int]()
  var mx = -1
  for _, c in col:
    seen.incl(c)
    mx = max(mx, c)
  doAssert seen.len == mx + 1, "colors are not contiguous"
  seen.len

proc mycielskianOf(g: Graph[int]): Graph[int] =
  ## Mycielski construction: vertices v, copies v' = v + n, apex w = 2n.
  let n = g.numberOfNodes()
  result = newGraph[int]()
  for i in 0 .. 2 * n: result.addNode(i)
  for (u, v) in g.edges:
    result.addEdge(u, v)
    result.addEdge(u, v + n)
    result.addEdge(u + n, v)
  for i in 0 ..< n: result.addEdge(i + n, 2 * n)

proc wheelOf(k: int): Graph[int] =
  ## Hub 0 joined to the cycle 1..k.
  result = newGraph[int]()
  for i in 1 .. k:
    result.addEdge(0, i)
    result.addEdge(i, if i == k: 1 else: i + 1)

# --- Ported pre-rewrite implementations (oracles) ---------------------------

proc oldEnumerateAllCliques(g: Graph[int]): seq[seq[int]] =
  let nodes = g.nodeSeq()
  for n in nodes: result.add(@[n])
  var prev: seq[seq[int]]
  for n in nodes: prev.add(@[n])
  while prev.len > 0:
    var next: seq[seq[int]]
    for clique in prev:
      let lastNode = clique[^1]
      for n in nodes:
        if n <= lastNode: continue
        var allConnected = true
        for c in clique:
          if not g.hasEdge(n, c):
            allConnected = false
            break
        if allConnected:
          var extended = clique
          extended.add(n)
          next.add(extended)
          result.add(extended)
    prev = next

proc oldCoreNumber(g: Graph[int]): Table[int, int] =
  result = initTable[int, int]()
  if g.numberOfNodes() == 0: return
  var degrees = initTable[int, int]()
  var maxDeg = 0
  for n in g.nodes:
    degrees[n] = g.degree(n)
    maxDeg = max(maxDeg, degrees[n])
  var buckets = newSeq[seq[int]](maxDeg + 1)
  for n in g.nodes: buckets[degrees[n]].add(n)
  var processed = initHashSet[int]()
  for k in 0 .. maxDeg:
    while buckets[k].len > 0:
      let v = buckets[k].pop()
      if v in processed: continue
      processed.incl(v)
      result[v] = k
      for u in g.neighbors(v):
        if u notin processed:
          let oldDeg = degrees[u]
          if oldDeg > k:
            degrees[u] = oldDeg - 1
            buckets[oldDeg - 1].add(u)

proc oldKTruss(g: Graph[int], k: int): Graph[int] =
  ## Pre-rewrite iterative recounting k-truss (valid on loop-free graphs).
  result = newGraph[int]()
  if k < 2:
    for n in g.nodes: result.addNode(n)
    for (u, v) in g.edges: result.addEdge(u, v)
    return
  var adj = initTable[int, HashSet[int]]()
  for n in g.nodes: adj[n] = initHashSet[int]()
  for (u, v) in g.edges:
    adj[u].incl(v)
    adj[v].incl(u)
  var changed = true
  while changed:
    changed = false
    var toRemove: seq[(int, int)]
    for u in adj.keys:
      for v in adj[u]:
        if u < v:
          var triangles = 0
          for w in adj[u]:
            if w != v and w in adj[v]: inc triangles
          if triangles < k - 2: toRemove.add((u, v))
    for (u, v) in toRemove:
      if v in adj[u]:
        adj[u].excl(v)
        adj[v].excl(u)
        changed = true
  for u in adj.keys:
    if adj[u].len > 0: result.addNode(u)
  for u in adj.keys:
    for v in adj[u]:
      if u < v: result.addEdge(u, v)

proc nxOnionLayers(g: Graph[int]): Table[int, int] =
  ## Literal port of NetworkX 3.6 ``onion_layers`` (loop-free graphs).
  result = initTable[int, int]()
  var nbrs = initTable[int, HashSet[int]]()
  var degrees = initTable[int, int]()
  for v in g.nodes:
    nbrs[v] = initHashSet[int]()
    for w in g.neighbors(v): nbrs[v].incl(w)
    degrees[v] = g.degree(v)
  var currentCore = 1
  var currentLayer = 1
  var isolated: seq[int]
  for v in g.nodes:
    if degrees[v] == 0: isolated.add(v)
  if isolated.len > 0:
    for v in isolated:
      result[v] = currentLayer
      degrees.del(v)
    currentLayer = 2
  while degrees.len > 0:
    var minDegree = int.high
    for _, d in degrees: minDegree = min(minDegree, d)
    if minDegree > currentCore: currentCore = minDegree
    var thisLayer: seq[int]
    for v, d in degrees:
      if d <= currentCore: thisLayer.add(v)
    for v in thisLayer:
      result[v] = currentLayer
      for w in nbrs[v]:
        nbrs[w].excl(v)
        degrees[w] = degrees[w] - 1
      degrees.del(v)
    inc currentLayer

proc bruteTruss(n: int, edges: seq[(int, int)]): Table[(int, int), int] =
  ## Truss number by definition: the largest k such that the edge survives
  ## the iterated removal of edges in fewer than k - 2 triangles.
  let base = adjMasks(n, edges)
  result = initTable[(int, int), int]()
  for (u, v) in edges:
    if u != v: result[(min(u, v), max(u, v))] = 2
  for k in 3 .. n + 2:
    var cur = base
    var changed = true
    while changed:
      changed = false
      for u in 0 ..< n:
        for v in u + 1 ..< n:
          if ((cur[u] shr v) and 1) == 1 and
              countSetBits(cur[u] and cur[v]) < k - 2:
            cur[u] = cur[u] and not (1 shl v)
            cur[v] = cur[v] and not (1 shl u)
            changed = true
    for u in 0 ..< n:
      for v in u + 1 ..< n:
        if ((cur[u] shr v) and 1) == 1: result[(u, v)] = k

proc bruteDiCore(n: int, arcs: seq[(int, int)], mode: string): seq[int] =
  result = newSeq[int](n)
  for k in 1 .. 2 * n + 2:
    var alive = newSeq[bool](n)
    for v in 0 ..< n: alive[v] = true
    var changed = true
    while changed:
      changed = false
      for v in 0 ..< n:
        if not alive[v]: continue
        var d = 0
        for (a, b) in arcs:
          if alive[a] and alive[b]:
            if mode != "in" and a == v: inc d
            if mode != "out" and b == v: inc d
        if d < k:
          alive[v] = false
          changed = true
    for v in 0 ..< n:
      if alive[v]: result[v] = k

proc edgesIn(am: seq[int], loopMask, s: int): int =
  result = countSetBits(s and loopMask)
  for i in 0 ..< am.len:
    if ((s shr i) and 1) == 1:
      result += countSetBits(am[i] and s and ((1 shl i) - 1))

proc bruteDensest(am: seq[int], loopMask: int): tuple[e, s, union: int] =
  ## Optimal density e/s and the union of all optimal node sets.
  result = (0, 1, 0)
  for s in 1 ..< (1 shl am.len):
    let e = edgesIn(am, loopMask, s)
    let sz = countSetBits(s)
    if e * result.s > result.e * sz:
      result = (e, sz, s)
    elif e * result.s == result.e * sz and e > 0:
      result.union = result.union or s

proc densityOf(g: Graph[int], s: HashSet[int]): float =
  var e = 0
  for (u, v) in g.edges:
    if u in s and v in s: inc e
  if s.len == 0: 0.0 else: float(e) / float(s.len)

# =============================================================================
# Cliques
# =============================================================================

suite "cliques":
  test "small hand-checked cases":
    var g = mkGraph(5, [(0, 1), (1, 2), (0, 2), (2, 3)])
    var masks: seq[int]
    for c in findCliques(g): masks.add(toMask(c))
    masks.sort()
    check masks == @[0b00111, 0b01100, 0b10000]
    check numberOfCliques(g) == 3
    check cliqueNumber(g) == 3
    check maxClique(g) == toHashSet([0, 1, 2])
    check nodeCliqueNumber(g, 3) == 2
    check nodeCliqueNumber(g, 4) == 1
    check nodeCliqueNumber(g, 99) == 0
    let e = newGraph[int]()
    check findCliques(e).len == 0
    check numberOfCliques(e) == 0
    check cliqueNumber(e) == 0
    check maxClique(e).len == 0
    check enumerateAllCliques(e).len == 0
    check maxWeightClique(e) == (initHashSet[int](), 0.0)
    check makeMaxCliqueGraph(e).numberOfNodes() == 0
    check cliqueNumber(completeGraph(9)) == 9
    check cliqueNumber(petersenGraph()) == 2
    check cliqueNumber(cycleGraph(3)) == 3

  test "maximal cliques, omega, all cliques vs brute force (400 graphs)":
    var rng = initRand(2024)
    for iter in 0 ..< 400:
      let n = rng.rand(12)
      let edges = randomEdges(rng, n, randomP(rng))
      var g = mkGraph(n, edges)
      let am = adjMasks(n, edges)
      let expected = bruteMaximalCliques(am)
      var got: seq[int]
      for c in findCliques(g):
        check isCliqueMask(am, toMask(c))
        got.add(toMask(c))
      got.sort()
      check got == expected
      check numberOfCliques(g) == expected.len
      var omega = 0
      for s in expected: omega = max(omega, countSetBits(s))
      check cliqueNumber(g) == omega
      let mc = maxClique(g)
      check mc.len == omega
      check isCliqueMask(am, toMask(mc))
      for v in 0 ..< n:
        var best = 0
        for s in expected:
          if ((s shr v) and 1) == 1: best = max(best, countSetBits(s))
        check nodeCliqueNumber(g, v) == best
      # enumerateAllCliques: identical to the pre-rewrite output for ints.
      let all = enumerateAllCliques(g)
      check all == oldEnumerateAllCliques(g)
      var allMasks: seq[int]
      for i, c in all:
        if i > 0: check c.len >= all[i - 1].len
        allMasks.add(toMask(c))
      allMasks.sort()
      check allMasks == bruteAllCliques(am)
      # Clique graph: one node per findCliques entry, edges on overlap.
      let cl = findCliques(g)
      let cg = makeMaxCliqueGraph(g)
      check cg.numberOfNodes() == cl.len
      for i in 0 ..< cl.len:
        for j in i + 1 ..< cl.len:
          check cg.hasEdge(i, j) == ((cl[i] * cl[j]).len > 0)
      # Self-loops are ignored.
      if n > 0 and iter mod 3 == 0:
        var gl = g
        for v in 0 ..< n:
          if rng.rand(1) == 1: gl.addEdge(v, v)
        var gotL: seq[int]
        for c in findCliques(gl): gotL.add(toMask(c))
        gotL.sort()
        check gotL == expected
        check cliqueNumber(gl) == omega
        check maxWeightClique(gl)[1] == float(omega)

  test "max weight clique vs brute force with random node weights":
    var rng = initRand(77)
    for iter in 0 ..< 300:
      let n = rng.rand(1 .. 12)
      let edges = randomEdges(rng, n, randomP(rng))
      var g = mkGraph(n, edges)
      let am = adjMasks(n, edges)
      var w = newSeq[float](n)
      for v in 0 ..< n:
        case rng.rand(5)
        of 0:
          w[v] = 1.0                       # missing attribute
        of 1:
          w[v] = float(rng.rand(4)) + 0.5
          g.setNodeAttr(v, %*{"weight": w[v]})
        of 2:
          w[v] = float(rng.rand(-3 .. 0))  # never in a clique
          g.setNodeAttr(v, %*{"weight": int(w[v])})
        else:
          w[v] = float(rng.rand(1 .. 20))
          g.setNodeAttr(v, %*{"weight": int(w[v]), "other": "x"})
      var best = 0.0
      for s in bruteAllCliques(am):
        var tot = 0.0
        var ok = true
        for v in 0 ..< n:
          if ((s shr v) and 1) == 1:
            if w[v] <= 0.0: ok = false
            tot += w[v]
        if ok: best = max(best, tot)
      let (cl, cw) = maxWeightClique(g)
      check cw == best
      check isCliqueMask(am, toMask(cl))
      var tot = 0.0
      for v in cl:
        check w[v] > 0.0
        tot += w[v]
      check tot == cw
      # Unit weights (``weightKey = ""``) give a maximum clique.
      check maxWeightClique(g, "")[1] == float(cliqueNumber(g))

  test "max weight clique on larger graphs vs maximal-clique scan":
    var rng = initRand(5)
    for iter in 0 ..< 12:
      let n = 30 + rng.rand(30)
      let g0 = mkGraph(n, randomEdges(rng, n, [0.2, 0.4, 0.6][iter mod 3]))
      var g = g0
      var w = newSeq[float](n)
      for v in 0 ..< n:
        w[v] = float(rng.rand(1 .. 50))
        g.setNodeAttr(v, %*{"w": w[v]})
      var best = 0.0
      var omega = 0
      for c in findCliques(g):
        var tot = 0.0
        for v in c: tot += w[v]
        best = max(best, tot)
        omega = max(omega, c.len)
      check maxWeightClique(g, "w")[1] == best
      check maxWeightClique(g, "weight")[1] == float(omega)
      check cliqueNumber(g) == omega

  test "max weight clique attribute parsing":
    var g = mkGraph(4, [(0, 1), (1, 2), (0, 2), (2, 3)])
    g.setNodeAttr(3, "weight", "10.5")
    check maxWeightClique(g) == (toHashSet([2, 3]), 11.5)
    g.setNodeAttr(0, %*{"weight": nil})
    check maxWeightClique(g)[1] == 11.5
    g.setNodeAttr(1, "weight", "heavy")
    expect ValueError:
      discard maxWeightClique(g)
    var h = mkGraph(3, [(0, 1)])
    for v in 0 ..< 3: h.setNodeAttr(v, %*{"weight": -1})
    check maxWeightClique(h) == (initHashSet[int](), 0.0)

  test "generic node types":
    var g = newGraph[OpaqueNode]()
    for i in 0 ..< 6:
      for j in i + 1 ..< 6:
        if (i + j) mod 3 != 0: g.addEdge(OpaqueNode(id: i), OpaqueNode(id: j))
    var gi = newGraph[int]()
    for (u, v) in g.edges: gi.addEdge(u.id, v.id)
    check numberOfCliques(g) == numberOfCliques(gi)
    check cliqueNumber(g) == cliqueNumber(gi)
    check enumerateAllCliques(g).len == enumerateAllCliques(gi).len
    var s = newGraph[string]()
    s.addEdgesFrom([("a", "b"), ("b", "c"), ("a", "c")])
    check maxClique(s) == toHashSet(["a", "b", "c"])
    check enumerateAllCliques(s)[^1] == @["a", "b", "c"]

  test "maximum clique on larger random graphs":
    var rng = initRand(11)
    for iter in 0 ..< 8:
      let n = 60 + rng.rand(60)
      let g = mkGraph(n, randomEdges(rng, n, [0.1, 0.3, 0.5, 0.7][iter mod 4]))
      var omega = 0
      for c in findCliques(g): omega = max(omega, c.len)
      check cliqueNumber(g) == omega
      let mc = maxClique(g)
      check mc.len == omega
      for u in mc:
        for v in mc:
          if u != v: check g.hasEdge(u, v)

# =============================================================================
# Coloring
# =============================================================================

suite "coloring":
  test "every strategy yields a proper first-fit coloring":
    var rng = initRand(99)
    for iter in 0 ..< 120:
      let n = rng.rand(40)
      let edges = randomEdges(rng, n, randomP(rng))
      var g = mkGraph(n, edges)
      if iter mod 4 == 0 and n > 0:
        g.addEdge(0, 0)   # self-loops are ignored by the colorings
      var degen = 0
      for _, c in coreNumber(mkGraph(n, edges)): degen = max(degen, c)
      for s in allStrategies:
        let col = greedyColor(g, s, iter)
        check col.len == n
        check properIgnoringLoops(g, col)
        if n > 0:
          let k = numColors(col)
          if s == "smallest_last": check k <= degen + 1
      check greedyColor(g, "random_sequential", 5) ==
        greedyColor(g, "random_sequential", 5)
      let ub = chromaticNumber(g)
      check ub >= chromaticNumberExact(g)
      if n > 0:
        check ub <= numColors(greedyColor(g, "smallest_last"))
        check ub <= numColors(greedyColor(g, "DSATUR"))

  test "DSatur is exact on bipartite graphs, cycles and wheels":
    var rng = initRand(3)
    for iter in 0 ..< 60:
      let a = rng.rand(1 .. 10)
      let b = rng.rand(1 .. 10)
      var g = newGraph[int]()
      for i in 0 ..< a + b: g.addNode(i)
      for i in 0 ..< a:
        for j in a ..< a + b:
          if rng.rand(1.0) < 0.4: g.addEdge(i, j)
      let k = numColors(greedyColor(g, "DSATUR"))
      check k == (if g.numberOfEdges() > 0: 2 else: 1)
      check chromaticNumber(g) == k
      check chromaticNumberExact(g) == k
    for n in 3 .. 14:
      let expect = if n mod 2 == 0: 2 else: 3
      check numColors(greedyColor(cycleGraph(n), "DSATUR")) == expect
      check chromaticNumberExact(cycleGraph(n)) == expect
      let wexp = if n mod 2 == 0: 3 else: 4
      check numColors(greedyColor(wheelOf(n), "DSATUR")) == wexp
      check chromaticNumber(wheelOf(n)) == wexp
      check chromaticNumberExact(wheelOf(n)) == wexp

  test "exact chromatic number on known graphs":
    check chromaticNumberExact(newGraph[int]()) == 0
    check exactColoring(newGraph[int]()).len == 0
    check chromaticNumberExact(mkGraph(5, [])) == 1
    check chromaticNumberExact(petersenGraph()) == 3
    check chromaticNumber(completeGraph(4)) == 4
    for k in 1 .. 9:
      check chromaticNumberExact(completeGraph(k)) == k
    # Mycielski graphs: M2 = K2, M3 = C5, M4 = Grötzsch (11 nodes, 20
    # edges, triangle-free, chi = 4), M5 (23 nodes, chi = 5).
    var m = mkGraph(2, [(0, 1)])
    for k in 2 .. 5:
      check cliqueNumber(m) == 2
      check chromaticNumberExact(m) == k
      let col = exactColoring(m)
      check isProperColoring(m, col)
      check numColors(col) == k
      if k == 4:
        check m.numberOfNodes() == 11
        check m.numberOfEdges() == 20
      m = mycielskianOf(m)
    # Disconnected union and self-loops.
    var u = mkGraph(9, [(0, 1), (1, 2), (2, 0), (3, 4), (4, 5), (5, 6),
                        (6, 3), (3, 5), (4, 6)])
    check chromaticNumberExact(u) == 4
    u.addEdge(8, 8)
    check chromaticNumberExact(u) == 4
    check properIgnoringLoops(u, exactColoring(u))

  test "exact chromatic number vs brute force (300 graphs, n <= 9)":
    var rng = initRand(4242)
    for iter in 0 ..< 300:
      let n = rng.rand(9)
      let edges = randomEdges(rng, n, randomP(rng))
      let g = mkGraph(n, edges)
      let chi = bruteChromatic(adjMasks(n, edges))
      check chromaticNumberExact(g) == chi
      let col = exactColoring(g)
      check col.len == n
      check isProperColoring(g, col)
      if n > 0: check numColors(col) == chi
      check chromaticNumber(g) >= chi

  test "exact coloring on medium random graphs":
    var rng = initRand(8)
    for iter in 0 ..< 10:
      let n = 25 + rng.rand(15)
      let g = mkGraph(n, randomEdges(rng, n, [0.2, 0.5, 0.8][iter mod 3]))
      let chi = chromaticNumberExact(g)
      let col = exactColoring(g)
      check isProperColoring(g, col)
      check numColors(col) == chi
      check chi >= cliqueNumber(g)
      check chi <= chromaticNumber(g)

  test "strategy validation":
    let g = cycleGraph(5)
    expect ValueError:
      discard greedyColor(g, "no_such_strategy")
    check greedyColor(newGraph[int](), "no_such_strategy").len == 0
    check numColors(greedyColor(completeBipartiteGraph(3, 3))) == 2
    check equitableColor(cycleGraph(6), 3).len == 6

# =============================================================================
# Cores, trusses and onion layers
# =============================================================================

suite "core and truss decompositions":
  test "coreNumber matches the pre-rewrite implementation":
    var rng = initRand(17)
    for iter in 0 ..< 150:
      let n = rng.rand(30)
      var g = mkGraph(n, randomEdges(rng, n, randomP(rng)))
      if n > 0 and iter mod 2 == 0:
        for k in 0 .. rng.rand(3): g.addEdge(rng.rand(n - 1), rng.rand(n - 1))
      check coreNumber(g) == oldCoreNumber(g)
    # NetworkX: nx.core_number(nx.karate_club_graph())
    let kc = coreNumber(karateClubGraph())
    let nxCore = [4, 4, 4, 4, 3, 3, 3, 4, 4, 2, 3, 1, 2, 4, 2, 2, 2, 2, 2, 3,
                  2, 2, 2, 3, 3, 3, 2, 3, 3, 3, 4, 3, 4, 4]
    for v in 0 ..< 34: check kc[v] == nxCore[v]

  test "directed coreNumber vs brute force":
    var rng = initRand(23)
    for iter in 0 ..< 120:
      let n = rng.rand(10)
      var arcs: seq[(int, int)]
      var dg = newDiGraph[int]()
      for v in 0 ..< n: dg.addNode(v)
      for u in 0 ..< n:
        for v in 0 ..< n:
          if (u != v or iter mod 5 == 0) and rng.rand(1.0) < 0.3:
            arcs.add((u, v))
            dg.addEdge(u, v)
      for mode in ["all", "in", "out"]:
        let got = coreNumber(dg, mode)
        let expected = bruteDiCore(n, arcs, mode)
        for v in 0 ..< n: check got[v] == expected[v]
    # NetworkX: nx.core_number(nx.DiGraph([(0,1),(1,2),(2,0),(2,3),(3,4),
    #   (4,2),(0,2),(5,0),(1,5)]) + isolated node 6)
    var dg = newDiGraph[int]()
    for (u, v) in [(0, 1), (1, 2), (2, 0), (2, 3), (3, 4), (4, 2), (0, 2),
                   (5, 0), (1, 5)]:
      dg.addEdge(u, v)
    dg.addNode(6)
    check coreNumber(dg) == {0: 2, 1: 2, 2: 2, 3: 2, 4: 2, 5: 2, 6: 0}.toTable
    expect ValueError:
      discard coreNumber(dg, "both")

  test "truss numbers vs the definition (250 graphs)":
    var rng = initRand(31)
    for iter in 0 ..< 250:
      let n = rng.rand(14)
      let edges = randomEdges(rng, n, randomP(rng))
      var g = mkGraph(n, edges)
      let expected = bruteTruss(n, edges)
      let tn = trussNumbers(g)
      check tn.len == 2 * expected.len
      for (u, v) in edges:
        check tn[(u, v)] == expected[(u, v)]
        check tn[(v, u)] == expected[(u, v)]
      let td = trussDecomposition(g)
      var i = 0
      for (u, v) in g.edges:
        check td[i].u == u
        check td[i].v == v
        check td[i].truss == tn[(u, v)]
        inc i
      check i == td.len
      # Self-loops are neither listed nor counted as support.
      if n > 0:
        g.addEdge(0, 0)
        check trussNumbers(g) == tn
        check trussDecomposition(g).len == td.len

  test "kTruss equals the pre-rewrite implementation":
    var rng = initRand(37)
    for iter in 0 ..< 150:
      let n = rng.rand(25)
      let g = mkGraph(n, randomEdges(rng, n, randomP(rng)))
      for k in -1 .. 8:
        check kTruss(g, k) == oldKTruss(g, k)
    var t = mkGraph(4, [(0, 1), (1, 2), (0, 2), (2, 3)])
    t.addEdge(1, 1)
    let t3 = kTruss(t, 3)
    check t3.numberOfEdges() == 3
    check t3.numberOfNodes() == 3
    check not t3.hasNode(3)
    check kTruss(t, 1).numberOfEdges() == 5

  test "kTruss matches NetworkX on the karate club":
    # NetworkX 3.6:
    #   k = nx.karate_club_graph()
    #   [(t, nx.k_truss(k, t).number_of_nodes(),
    #     nx.k_truss(k, t).number_of_edges()) for t in range(2, 8)]
    let k = karateClubGraph()
    check k.numberOfEdges() == 78
    let expected = [(2, 34, 78), (3, 32, 67), (4, 12, 25), (5, 6, 14),
                    (6, 0, 0), (7, 0, 0)]
    for (t, nn, ne) in expected:
      let h = kTruss(k, t)
      check h.numberOfNodes() == nn
      check h.numberOfEdges() == ne
    check toHashSet(kTruss(k, 4).nodeSeq()) ==
      toHashSet([0, 1, 2, 3, 7, 8, 13, 23, 29, 30, 32, 33])
    var e5: seq[(int, int)]
    for (u, v) in kTruss(k, 5).edges: e5.add((min(u, v), max(u, v)))
    e5.sort()
    check e5 == @[(0, 1), (0, 2), (0, 3), (0, 7), (0, 13), (1, 2), (1, 3),
                  (1, 7), (1, 13), (2, 3), (2, 7), (2, 13), (3, 7), (3, 13)]

  test "truss decomposition on a larger graph agrees with kTruss oracle":
    var rng = initRand(41)
    let g = mkGraph(120, randomEdges(rng, 120, 0.15))
    let tn = trussNumbers(g)
    var maxT = 2
    for _, t in tn: maxT = max(maxT, t)
    for k in 2 .. maxT + 1:
      let h = oldKTruss(g, k)
      var cnt = 0
      for (u, v) in g.edges:
        if tn[(u, v)] >= k:
          inc cnt
          check h.hasEdge(u, v)
      check cnt == h.numberOfEdges()

  test "onionLayers follows NetworkX semantics":
    var rng = initRand(53)
    for iter in 0 ..< 200:
      let n = rng.rand(30)
      let g = mkGraph(n, randomEdges(rng, n, randomP(rng) / 2.0))
      check onionLayers(g) == nxOnionLayers(g)
      if n > 1:
        var gl = g
        gl.addEdge(1, 1)
        check onionLayers(gl) == onionLayers(g)
    # NetworkX: nx.onion_layers(nx.karate_club_graph())
    let nxOnion = [7, 6, 7, 6, 3, 3, 3, 5, 6, 2, 3, 1, 2, 6, 2, 2, 2, 2, 2, 3,
                   2, 2, 2, 4, 3, 3, 2, 4, 3, 3, 5, 4, 5, 5]
    let ol = onionLayers(karateClubGraph())
    for v in 0 ..< 34: check ol[v] == nxOnion[v]
    check onionLayers(newGraph[int]()).len == 0
    check onionLayers(mkGraph(3, [])) == {0: 1, 1: 1, 2: 1}.toTable
    check onionLayers(mkGraph(4, [(0, 1), (1, 2), (2, 0), (2, 3)])).len == 4

# =============================================================================
# Densest subgraph
# =============================================================================

suite "densest subgraph":
  test "exact and approximations vs brute force (250 graphs, n <= 12)":
    var rng = initRand(61)
    var worstPP, worstFista = 1.0
    for iter in 0 ..< 250:
      let n = rng.rand(1 .. 12)
      let edges = randomEdges(rng, n, randomP(rng))
      var g = mkGraph(n, edges)
      var loopMask = 0
      if iter mod 4 == 0:
        for v in 0 ..< n:
          if rng.rand(3) == 0:
            g.addEdge(v, v)
            loopMask = loopMask or (1 shl v)
      if g.numberOfEdges() == 0:
        for alg in allDensest:
          check densestSubgraph(g, 3, alg) == (0.0, initHashSet[int]())
        continue
      let opt = bruteDensest(adjMasks(n, edges), loopMask)
      let optD = opt.e / opt.s
      let ex = densestSubgraph(g, 1, "exact")
      check ex.density == optD
      check toMask(ex.nodes) == opt.union
      let ch = densestSubgraph(g, 1, "charikar")
      check 2.0 * ch.density >= optD - 1e-12
      for (alg, its) in [("charikar", 1), ("greedy++", 1), ("greedy++", 60),
                         ("fista", 1), ("fista", 300)]:
        let r = densestSubgraph(g, its, alg)
        check r.nodes.len > 0
        check r.density <= optD + 1e-12
        check abs(r.density - densityOf(g, r.nodes)) < 1e-12
      worstPP = min(worstPP, densestSubgraph(g, 60, "greedy++").density / optD)
      worstFista = min(worstFista, densestSubgraph(g, 300, "fista").density / optD)
    check worstPP >= 0.97
    check worstFista >= 0.999

  test "NetworkX reference values":
    # NetworkX 3.6:
    #   k = nx.karate_club_graph()
    #   nx.approximation.densest_subgraph(k, it, method=m)
    let k = karateClubGraph()
    let best16 = toHashSet([0, 1, 2, 3, 7, 8, 13, 19, 23, 27, 28, 29, 30, 31,
                            32, 33])
    for it in [1, 2, 5]:
      let f = densestSubgraph(k, it, "fista")
      check f.density == 2.625
      check f.nodes == best16
    # nimnet node order differs from NetworkX's, so one-pass peeling ties
    # may break differently; only converged values are compared.
    check densestSubgraph(k, 5, "greedy++") == (2.625, best16)
    check densestSubgraph(k, 1, "exact") == (2.625, best16)
    # nx.approximation.densest_subgraph(nx.star_graph(4)) == (0.8, {0..4})
    check densestSubgraph(starGraph(4)) == (0.8, toHashSet([0, 1, 2, 3, 4]))

  test "larger graphs: approximations bounded by the exact optimum":
    var rng = initRand(67)
    for iter in 0 ..< 6:
      let n = 150 + rng.rand(100)
      var g = mkGraph(n, randomEdges(rng, n, 0.04))
      # Plant a denser block.
      for u in 0 ..< 15:
        for v in u + 1 ..< 15:
          if rng.rand(1.0) < 0.7: g.addEdge(u, v)
      let ex = densestSubgraph(g, 1, "exact")
      check abs(ex.density - densityOf(g, ex.nodes)) < 1e-12
      let ch = densestSubgraph(g, 1, "charikar")
      check 2.0 * ch.density >= ex.density
      let pp = densestSubgraph(g, 100, "greedy++")
      let fi = densestSubgraph(g, 500, "fista")
      check pp.density <= ex.density + 1e-12
      check fi.density <= ex.density + 1e-12
      check pp.density >= 0.95 * ex.density
      check fi.density >= 0.95 * ex.density

  test "argument validation":
    let g = completeGraph(4)
    expect ValueError:
      discard densestSubgraph(g, 1, "simplex")
    expect ValueError:
      discard densestSubgraph(newGraph[int](), 1, "simplex")
    expect ValueError:
      discard densestSubgraph(g, 0, "fista")
    expect ValueError:
      discard densestSubgraph(g, 0, "greedy++")
    check densestSubgraph(g, 0, "charikar").density == 1.5
    check densestSubgraph(g, 0, "exact").density == 1.5
    check densestSubgraph(mkGraph(3, []), 0, "fista") == (0.0, initHashSet[int]())
    var loopOnly = mkGraph(2, [])
    loopOnly.addEdge(1, 1)
    for alg in allDensest:
      check densestSubgraph(loopOnly, 2, alg) == (1.0, toHashSet([1]))
