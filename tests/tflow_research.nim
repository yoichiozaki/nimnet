## Research-grade tests for the maximum-flow / minimum-cut engines
## (flow.nim) and the Stoer-Wagner, Dinitz and Gomory-Hu procs
## (network_flow.nim).

import nimnet/[types, graph, digraph]
import nimnet/algorithms/[flow, network_flow]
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
  dg.addWeightedEdge(b, c, 1.0)
  var ug = newGraph[OpaqueNode]()
  ug.addWeightedEdge(a, b, 2.0)
  ug.addWeightedEdge(b, c, 1.0)
  doAssert maximumFlow(dg, a, c)[0] == 1.0
  doAssert maximumFlow(ug, a, c, faDinitz)[0] == 1.0
  doAssert maximumFlowValue(dg, a, c) == 1.0
  doAssert maximumFlowValue(ug, a, c, faEdmondsKarp) == 1.0
  doAssert minimumCutValue(dg, a, c) == 1.0
  doAssert minimumCutValue(ug, a, c) == 1.0
  doAssert minimumCut(dg, a, c)[0] == 1.0
  doAssert minimumCut(ug, a, c, faBoykovKolmogorov)[0] == 1.0
  doAssert edmondsKarp(dg, a, c)[0] == 1.0
  doAssert edmondsKarp(ug, a, c)[0] == 1.0
  doAssert preflowPush(dg, a, c)[0] == 1.0
  doAssert preflowPush(ug, a, c)[0] == 1.0
  doAssert boykovKolmogorov(dg, a, c)[0] == 1.0
  doAssert boykovKolmogorov(ug, a, c)[0] == 1.0
  doAssert dinitz(dg, a, c)[0] == 1.0
  doAssert dinitz(ug, a, c)[0] == 1.0
  doAssert gomoryHuTree(ug).numberOfEdges() == 2
  doAssert gomoryHuTree(ug, faDinitz).numberOfEdges() == 2
  doAssert stoerWagnerMinCut(ug)[0] == 1.0

import std/[unittest, tables, sets, random]

const Algorithms = [faEdmondsKarp, faDinitz, faPreflowPush, faBoykovKolmogorov]

# -----------------------------------------------------------------------------
# Oracles and validators
# -----------------------------------------------------------------------------

type Arc = tuple[u, v: int, cap: float]

proc arcsOf(g: DiGraph[int]): seq[Arc] =
  for (u, v, attr) in g.edgesWithAttr:
    if u != v:
      result.add((u, v, max(attr.weight, 0.0)))

proc arcsOf(g: Graph[int]): seq[Arc] =
  for (u, v, attr) in g.edgesWithAttr:
    if u != v:
      result.add((u, v, max(attr.weight, 0.0)))
      result.add((v, u, max(attr.weight, 0.0)))

proc cutCapacity(arcs: seq[Arc], inS: proc (x: int): bool): float =
  for a in arcs:
    if inS(a.u) and not inS(a.v):
      result += a.cap

proc bruteMinStCut(n: int, arcs: seq[Arc], s, t: int): float =
  ## Enumerates all 2^(n-2) s-t cuts of nodes ``0 ..< n``.
  var others: seq[int]
  for v in 0 ..< n:
    if v != s and v != t: others.add(v)
  result = Inf
  for mask in 0 ..< (1 shl others.len):
    var bits = 1 shl s
    for k in 0 ..< others.len:
      if (mask and (1 shl k)) != 0:
        bits = bits or (1 shl others[k])
    var c = 0.0
    for a in arcs:
      if (bits and (1 shl a.u)) != 0 and (bits and (1 shl a.v)) == 0:
        c += a.cap
    result = min(result, c)

proc bruteGlobalMinCut(n: int, arcs: seq[Arc]): float =
  ## Enumerates every bipartition with node 0 on the first side.
  result = Inf
  for mask in 0 ..< (1 shl (n - 1)) - 1:
    let bits = 1 or (mask shl 1)
    var c = 0.0
    for a in arcs:
      if (bits and (1 shl a.u)) != 0 and (bits and (1 shl a.v)) == 0:
        c += a.cap
    result = min(result, c)

proc close(a, b, tol: float): bool = abs(a - b) <= tol

proc flowDictErrors[G](g: G, s, t: int, value: float,
                       f: Table[int, Table[int, float]], tol: float): seq[string] =
  ## Empty when ``f`` is a valid flow of ``value`` that has an entry for
  ## every edge (both directions for undirected graphs) and nothing else.
  var balance = initTable[int, float]()
  for v in g.nodes:
    if not f.hasKey(v):
      result.add("missing node " & $v)
      return
    balance[v] = 0.0
  var entries = 0
  for (u, v, attr) in g.edgesWithAttr:
    let cap = max(attr.weight, 0.0)
    var dirs = @[(u, v)]
    when G is Graph[int]:
      if u != v: dirs.add((v, u))
    for (x, y) in dirs:
      inc entries
      if not f[x].hasKey(y):
        result.add("missing entry " & $x & "->" & $y)
        return
      let fl = f[x][y]
      if fl < 0.0 or fl > cap + tol:
        result.add("capacity violated on " & $x & "->" & $y & ": " & $fl)
      if x == y and fl != 0.0:
        result.add("self-loop flow")
      balance[x] -= fl
      balance[y] += fl
    when G is Graph[int]:
      if u != v and f[u][v] > 0.0 and f[v][u] > 0.0:
        result.add("flow in both directions of " & $u & "-" & $v)
  var total = 0
  for u, row in f.pairs:
    total += row.len
  if total != entries:
    result.add("unexpected entries: " & $total & " vs " & $entries)
  for v, b in balance.pairs:
    let want = if v == s: -value elif v == t: value else: 0.0
    if not close(b, want, tol):
      result.add("conservation violated at " & $v & ": " & $b & " vs " & $want)

proc checkCase[G](g: G, n, s, t: int): seq[string] =
  ## Runs every engine and API entry point on one instance and returns all
  ## discrepancies against the brute-force oracle.
  let arcs = arcsOf(g)
  var capSum = 1.0
  for a in arcs: capSum += a.cap
  let tol = 1e-9 * capSum
  let oracle = bruteMinStCut(n, arcs, s, t)
  var firstSide: HashSet[int]
  for k, alg in Algorithms:
    let (value, f) = maximumFlow(g, s, t, alg)
    if not close(value, oracle, tol):
      result.add($alg & " value " & $value & " vs oracle " & $oracle)
    for e in flowDictErrors(g, s, t, value, f, tol):
      result.add($alg & ": " & e)
    let v2 = maximumFlowValue(g, s, t, alg)
    if not close(v2, oracle, tol):
      result.add($alg & " maximumFlowValue " & $v2)
    let (cv, side, other) = minimumCut(g, s, t, alg)
    if not close(cv, oracle, tol):
      result.add($alg & " minimumCut value " & $cv)
    if s notin side or t notin other or side.len + other.len != n or
        (side * other).len != 0:
      result.add($alg & " bad partition")
    let pc = cutCapacity(arcs, proc (x: int): bool = x in side)
    if not close(pc, oracle, tol):
      result.add($alg & " partition capacity " & $pc)
    if k == 0: firstSide = side
    elif side != firstSide:
      result.add($alg & " partition differs from Edmonds-Karp")

proc randomCapacity(r: var Rand, intCaps: bool): float =
  if r.rand(1.0) < 0.15: return 0.0
  if intCaps: float(r.rand(1 .. 6)) else: r.rand(10.0)

proc randomDiGraph(r: var Rand, n: int, p: float, intCaps: bool): DiGraph[int] =
  result = newDiGraph[int]()
  for v in 0 ..< n: result.addNode(v)
  for u in 0 ..< n:
    for v in 0 ..< n:
      if u != v and r.rand(1.0) < p:
        result.addWeightedEdge(u, v, randomCapacity(r, intCaps))
  if r.rand(1.0) < 0.2:
    let x = r.rand(n - 1)
    result.addWeightedEdge(x, x, 5.0)

proc randomGraph(r: var Rand, n: int, p: float, intCaps: bool): Graph[int] =
  result = newGraph[int]()
  for v in 0 ..< n: result.addNode(v)
  for u in 0 ..< n:
    for v in u + 1 ..< n:
      if r.rand(1.0) < p:
        result.addWeightedEdge(u, v, randomCapacity(r, intCaps))
  if r.rand(1.0) < 0.2:
    let x = r.rand(n - 1)
    result.addWeightedEdge(x, x, 5.0)

proc pickTerminals(r: var Rand, n: int): (int, int) =
  let s = r.rand(n - 1)
  var t = r.rand(n - 2)
  if t >= s: inc t
  (s, t)

# Seeded 64-bit LCG shared with the networkx script below.
type Lcg = object
  x: uint64

proc next(r: var Lcg): int =
  r.x = r.x * 6364136223846793005'u64 + 1442695040888963407'u64
  int(r.x shr 33)

proc lcgDiGraph(seed, n, m, maxCap: int): DiGraph[int] =
  var r = Lcg(x: uint64(seed))
  result = newDiGraph[int]()
  for v in 0 ..< n: result.addNode(v)
  for _ in 0 ..< m:
    let u = r.next() mod n
    let v = r.next() mod n
    let c = r.next() mod maxCap
    if u != v and not result.hasEdge(u, v):
      result.addWeightedEdge(u, v, float(c))

proc lcgGraph(seed, n, m, maxW: int): Graph[int] =
  var r = Lcg(x: uint64(seed))
  result = newGraph[int]()
  for v in 0 ..< n: result.addNode(v)
  for i in 0 ..< n:
    result.addWeightedEdge(i, (i + 1) mod n, float(1 + r.next() mod maxW))
  for _ in 0 ..< m:
    let u = r.next() mod n
    let v = r.next() mod n
    let w = 1 + r.next() mod maxW
    if u != v and not result.hasEdge(u, v):
      result.addWeightedEdge(u, v, float(w))

# networkx 3.6.1 oracle used for the constants below (same LCG):
#
#   import networkx as nx
#   MASK = (1 << 64) - 1
#   class Lcg:
#       def __init__(self, seed): self.x = seed & MASK
#       def next(self):
#           self.x = (self.x * 6364136223846793005 + 1442695040888963407) & MASK
#           return self.x >> 33
#   def digraph_case(seed, n, m, maxcap):
#       r = Lcg(seed); g = nx.DiGraph(); g.add_nodes_from(range(n))
#       for _ in range(m):
#           u = r.next() % n; v = r.next() % n; c = r.next() % maxcap
#           if u != v and not g.has_edge(u, v): g.add_edge(u, v, capacity=c)
#       return g
#   def graph_case(seed, n, m, maxw):
#       r = Lcg(seed); g = nx.Graph(); g.add_nodes_from(range(n))
#       for i in range(n): g.add_edge(i, (i + 1) % n, weight=1 + r.next() % maxw)
#       for _ in range(m):
#           u = r.next() % n; v = r.next() % n; w = 1 + r.next() % maxw
#           if u != v and not g.has_edge(u, v): g.add_edge(u, v, weight=w)
#       return g
#   for seed, n in [(1, 50), (2, 60), (3, 75), (4, 80), (5, 90), (6, 100)]:
#       print(seed, n, nx.maximum_flow_value(digraph_case(seed, n, 5 * n, 20), 0, n - 1))
#   for seed, n in [(11, 30), (12, 45), (13, 60)]:
#       g = graph_case(seed, n, 3 * n, 20); h = nx.Graph(); h.add_nodes_from(g)
#       for u, v, d in g.edges(data=True): h.add_edge(u, v, capacity=d["weight"])
#       print(seed, n, nx.stoer_wagner(g)[0], nx.maximum_flow_value(h, 0, n // 2))
const
  NxDiFlow = [(1, 50, 21.0), (2, 60, 15.0), (3, 75, 14.0), (4, 80, 25.0),
              (5, 90, 26.0), (6, 100, 65.0)]
  NxUndirected = [(11, 30, 19.0, 63.0), (12, 45, 19.0, 62.0),
                  (13, 60, 34.0, 69.0)]

proc treePathMin(tree: Graph[int], u, v: int): float =
  ## Minimum edge weight on the unique tree path between ``u`` and ``v``.
  var best = initTable[int, float]()
  best[u] = Inf
  var stack = @[u]
  while stack.len > 0:
    let x = stack.pop()
    for y, attr in tree.adj[x].pairs:
      if not best.hasKey(y):
        best[y] = min(best[x], attr.weight)
        stack.add(y)
  best.getOrDefault(v, NaN)

proc treeComponentWithout(tree: Graph[int], start, cutU, cutV: int): HashSet[int] =
  result.incl(start)
  var stack = @[start]
  while stack.len > 0:
    let x = stack.pop()
    for y in tree.adj[x].keys:
      if (x == cutU and y == cutV) or (x == cutV and y == cutU): continue
      if y notin result:
        result.incl(y)
        stack.add(y)

proc gomoryHuErrors(g: Graph[int], n: int, alg: FlowAlgorithm): seq[string] =
  let tree = gomoryHuTree(g, alg)
  let arcs = arcsOf(g)
  var capSum = 1.0
  for a in arcs: capSum += a.cap
  let tol = 1e-9 * capSum
  if tree.numberOfNodes() != n or tree.numberOfEdges() != max(n - 1, 0):
    result.add("tree has wrong size")
    return
  for v in 0 ..< n:
    if not tree.hasNode(v): result.add("tree misses node " & $v)
  if n > 0 and treeComponentWithout(tree, 0, -1, -1).len != n:
    result.add("tree does not span")
    return
  for u in 0 ..< n:
    for v in u + 1 ..< n:
      let want = maximumFlowValue(g, u, v)
      let got = treePathMin(tree, u, v)
      if not close(got, want, tol):
        result.add("pair " & $u & "," & $v & ": tree " & $got & " vs flow " & $want)
  for (u, v, attr) in tree.edgesWithAttr:
    let side = treeComponentWithout(tree, u, u, v)
    let c = cutCapacity(arcs, proc (x: int): bool = x in side)
    if not close(c, attr.weight, tol):
      result.add("tree edge " & $u & "-" & $v & " is not a cut of its weight")

# -----------------------------------------------------------------------------
# Tests
# -----------------------------------------------------------------------------

suite "maximum flow engines: hand-checked cases":
  test "CLRS network (value 23) on every engine":
    var g = newDiGraph[string]()
    for (u, v, c) in [("s", "v1", 16.0), ("s", "v2", 13.0), ("v1", "v3", 12.0),
                      ("v2", "v1", 4.0), ("v2", "v4", 14.0), ("v3", "v2", 9.0),
                      ("v3", "t", 20.0), ("v4", "v3", 7.0), ("v4", "t", 4.0)]:
      g.addWeightedEdge(u, v, c)
    for alg in Algorithms:
      let (value, f) = maximumFlow(g, "s", "t", alg)
      check value == 23.0
      check f["s"]["v1"] + f["s"]["v2"] == 23.0
      check f["v3"]["t"] + f["v4"]["t"] == 23.0
      let (cv, side, other) = minimumCut(g, "s", "t", alg)
      check cv == 23.0
      check side == toHashSet(["s", "v1", "v2", "v4"])
      check other == toHashSet(["v3", "t"])
    check edmondsKarp(g, "s", "t")[0] == 23.0
    check dinitz(g, "s", "t")[0] == 23.0
    check preflowPush(g, "s", "t")[0] == 23.0
    check boykovKolmogorov(g, "s", "t")[0] == 23.0

  test "undirected graph uses each edge in both directions":
    var g = newGraph[int]()
    g.addWeightedEdge(1, 2, 3.0)
    g.addWeightedEdge(2, 3, 2.0)
    g.addWeightedEdge(1, 3, 1.0)
    g.addWeightedEdge(3, 4, 5.0)
    for alg in Algorithms:
      let (value, f) = maximumFlow(g, 4, 1, alg)
      check value == 3.0
      check f[4][3] == 3.0 and f[3][4] == 0.0
      check f[3][2] == 2.0 and f[2][3] == 0.0
      check f[2][1] == 2.0 and f[1][2] == 0.0
      check f[3][1] == 1.0
      check flowDictErrors(g, 4, 1, value, f, 1e-12).len == 0

  test "antiparallel arcs report net non-negative flows":
    var g = newDiGraph[int]()
    for (u, v, c) in [(0, 1, 2.0), (0, 2, 2.0), (1, 2, 3.0), (2, 1, 3.0),
                      (1, 3, 1.0), (2, 3, 3.0)]:
      g.addWeightedEdge(u, v, c)
    for alg in Algorithms:
      let (value, f) = maximumFlow(g, 0, 3, alg)
      check value == 4.0
      check f[1][2] == 1.0
      check f[2][1] == 0.0
      check flowDictErrors(g, 0, 3, value, f, 1e-12).len == 0
      check dinitz(g, 0, 3)[1][2][1] >= 0.0

  test "zero capacities, self-loops, isolated and disconnected nodes":
    var g = newDiGraph[int]()
    g.addWeightedEdge(0, 1, 0.0)
    g.addWeightedEdge(1, 2, 4.0)
    g.addWeightedEdge(1, 1, 9.0)
    g.addNode(7)
    for alg in Algorithms:
      let (value, f) = maximumFlow(g, 0, 2, alg)
      check value == 0.0
      check f[0][1] == 0.0 and f[1][2] == 0.0 and f[1][1] == 0.0
      check f[7].len == 0
      let (cv, side, other) = minimumCut(g, 0, 2, alg)
      check cv == 0.0
      check side == toHashSet([0])
      check other == toHashSet([1, 2, 7])
      check maximumFlowValue(g, 0, 7, alg) == 0.0

  test "negative and NaN weights count as zero capacity":
    var g = newDiGraph[int]()
    g.addWeightedEdge(0, 1, -5.0)
    g.addWeightedEdge(0, 2, NaN)
    g.addWeightedEdge(0, 3, 2.0)
    for v in 1 .. 3: g.addWeightedEdge(v, 4, 10.0)
    for alg in Algorithms:
      let (value, f) = maximumFlow(g, 0, 4, alg)
      check value == 2.0
      check f[0][1] == 0.0 and f[0][2] == 0.0

  test "default edge weight is unit capacity":
    var g = newGraph[int]()
    g.addEdgesFrom([(0, 1), (1, 2), (0, 2), (2, 3), (0, 3)])
    for alg in Algorithms:
      check maximumFlowValue(g, 0, 3, alg) == 2.0

  test "terminal errors":
    var g = newDiGraph[int]()
    g.addWeightedEdge(0, 1, 1.0)
    var u = newGraph[int]()
    u.addWeightedEdge(0, 1, 1.0)
    for alg in Algorithms:
      expect NodeNotFound: discard maximumFlow(g, 5, 1, alg)
      expect NodeNotFound: discard maximumFlowValue(g, 0, 5, alg)
      expect NodeNotFound: discard minimumCut(u, 0, 9, alg)
      expect NimNetError: discard maximumFlow(g, 0, 0, alg)
      expect NimNetError: discard maximumFlowValue(u, 1, 1, alg)
      expect NimNetError: discard minimumCut(g, 1, 1, alg)
    expect NimNetError: discard dinitz(g, 0, 0)
    expect NimNetError: discard edmondsKarp(u, 0, 0)

  test "infinite capacities":
    var g = newDiGraph[int]()
    g.addWeightedEdge(0, 1, Inf)
    g.addWeightedEdge(1, 2, Inf)
    g.addWeightedEdge(0, 2, 1.0)
    var u = newGraph[int]()
    u.addWeightedEdge(0, 1, Inf)
    u.addWeightedEdge(1, 2, Inf)
    for alg in Algorithms:
      expect NimNetUnbounded: discard maximumFlow(g, 0, 2, alg)
      expect NimNetUnbounded: discard maximumFlowValue(u, 2, 0, alg)
      expect NimNetUnbounded: discard minimumCut(g, 0, 2, alg)
    # Infinite arcs that do not form an s-t path are fine.
    var h = newDiGraph[int]()
    h.addWeightedEdge(0, 1, Inf)
    h.addWeightedEdge(1, 3, 3.0)
    h.addWeightedEdge(0, 3, 2.0)
    h.addWeightedEdge(3, 0, Inf)
    h.addWeightedEdge(2, 1, Inf)
    for alg in Algorithms:
      let (value, f) = maximumFlow(h, 0, 3, alg)
      check value == 5.0
      check f[0][1] == 3.0
      check f[3][0] == 0.0
      check flowDictErrors(h, 0, 3, value, f, 1e-9).len == 0
      let (cv, side, _) = minimumCut(h, 0, 3, alg)
      check cv == 5.0
      check side == toHashSet([0, 1, 2]) or side == toHashSet([0, 1])

suite "maximum flow engines: randomized cross-validation":
  test "500 random DiGraphs agree with the brute-force min-cut oracle":
    var r = initRand(20240611)
    var failures: seq[string]
    for trial in 0 ..< 500:
      let n = r.rand(2 .. 12)
      let g = randomDiGraph(r, n, r.rand(0.1 .. 0.7), r.rand(1.0) < 0.5)
      let (s, t) = pickTerminals(r, n)
      for e in checkCase(g, n, s, t):
        failures.add("trial " & $trial & ": " & e)
    check failures.len == 0
    if failures.len > 0: echo failures[0 ..< min(5, failures.len)]

  test "500 random Graphs agree with the brute-force min-cut oracle":
    var r = initRand(777)
    var failures: seq[string]
    for trial in 0 ..< 500:
      let n = r.rand(2 .. 12)
      let g = randomGraph(r, n, r.rand(0.1 .. 0.8), r.rand(1.0) < 0.5)
      let (s, t) = pickTerminals(r, n)
      for e in checkCase(g, n, s, t):
        failures.add("trial " & $trial & ": " & e)
    check failures.len == 0
    if failures.len > 0: echo failures[0 ..< min(5, failures.len)]

  test "engines agree on larger random networks and grids":
    var r = initRand(99)
    for trial in 0 ..< 6:
      let n = 150 + 50 * trial
      var g = newDiGraph[int]()
      for v in 0 ..< n: g.addNode(v)
      for _ in 0 ..< 8 * n:
        let u = r.rand(n - 1)
        let v = r.rand(n - 1)
        if u != v:
          g.addWeightedEdge(u, v, if trial mod 2 == 0: float(r.rand(0 .. 30))
                                  else: r.rand(50.0))
      var values: seq[float]
      for alg in Algorithms:
        let (value, f) = maximumFlow(g, 0, n - 1, alg)
        check flowDictErrors(g, 0, n - 1, value, f, 1e-7).len == 0
        values.add(value)
      for v in values: check close(v, values[0], 1e-7)
    let side = 25
    var grid = newGraph[int]()
    for i in 0 ..< side:
      for j in 0 ..< side:
        if i + 1 < side: grid.addWeightedEdge(i * side + j, (i + 1) * side + j,
                                              float(r.rand(1 .. 9)))
        if j + 1 < side: grid.addWeightedEdge(i * side + j, i * side + j + 1,
                                              float(r.rand(1 .. 9)))
    let sink = side * side - 1
    let ref0 = maximumFlowValue(grid, 0, sink, faEdmondsKarp)
    for alg in Algorithms:
      let (value, f) = maximumFlow(grid, 0, sink, alg)
      check value == ref0
      check flowDictErrors(grid, 0, sink, value, f, 1e-9).len == 0

  test "networkx maximum_flow_value constants (n = 50 .. 100)":
    for (seed, n, expected) in NxDiFlow:
      let g = lcgDiGraph(seed, n, 5 * n, 20)
      for alg in Algorithms:
        check maximumFlowValue(g, 0, n - 1, alg) == expected
        let (value, f) = maximumFlow(g, 0, n - 1, alg)
        check value == expected
        check flowDictErrors(g, 0, n - 1, value, f, 1e-9).len == 0
    for (seed, n, _, expected) in NxUndirected:
      let g = lcgGraph(seed, n, 3 * n, 20)
      for alg in Algorithms:
        check maximumFlowValue(g, 0, n div 2, alg) == expected

suite "Gomory-Hu tree (Gusfield)":
  test "small cases":
    check gomoryHuTree(newGraph[int]()).numberOfNodes() == 0
    var one = newGraph[int]()
    one.addNode(4)
    let t1 = gomoryHuTree(one)
    check t1.numberOfNodes() == 1 and t1.numberOfEdges() == 0
    var two = newGraph[int]()
    two.addNode(1)
    two.addNode(2)
    let t2 = gomoryHuTree(two)
    check t2.numberOfEdges() == 1
    check t2[1, 2].weight == 0.0

  test "weighted triangle with a pendant edge":
    var g = newGraph[int]()
    g.addWeightedEdge(0, 1, 3.0)
    g.addWeightedEdge(1, 2, 2.0)
    g.addWeightedEdge(0, 2, 1.0)
    g.addWeightedEdge(2, 3, 5.0)
    for alg in Algorithms:
      let tree = gomoryHuTree(g, alg)
      check tree.numberOfEdges() == 3
      check treePathMin(tree, 0, 1) == 4.0
      check treePathMin(tree, 0, 2) == 3.0
      check treePathMin(tree, 1, 3) == 3.0
      check treePathMin(tree, 2, 3) == 5.0
      check gomoryHuErrors(g, 4, alg).len == 0

  test "random graphs: path minima equal max flows and tree edges are cuts":
    var r = initRand(4242)
    var failures: seq[string]
    for trial in 0 ..< 160:
      let n = r.rand(2 .. 9)
      let g = randomGraph(r, n, r.rand(0.15 .. 0.9), r.rand(1.0) < 0.5)
      for e in gomoryHuErrors(g, n, Algorithms[trial mod Algorithms.len]):
        failures.add("trial " & $trial & ": " & e)
    check failures.len == 0
    if failures.len > 0: echo failures[0 ..< min(5, failures.len)]

  test "seeded larger graphs":
    for (seed, n, _, expected) in NxUndirected:
      let g = lcgGraph(seed, n, 3 * n, 20)
      let tree = gomoryHuTree(g)
      check tree.numberOfEdges() == n - 1
      check treePathMin(tree, 0, n div 2) == expected
    let g = lcgGraph(21, 24, 60, 9)
    check gomoryHuErrors(g, 24, faPreflowPush).len == 0

suite "Stoer-Wagner global minimum cut":
  test "trivial graphs":
    let (w0, a0, b0) = stoerWagnerMinCut(newGraph[int]())
    check w0 == 0.0 and a0.len == 0 and b0.len == 0
    var one = newGraph[int]()
    one.addNode(3)
    let (w1, a1, b1) = stoerWagnerMinCut(one)
    check w1 == 0.0 and a1 == toHashSet([3]) and b1.len == 0

  test "disconnected graph has a zero cut":
    var g = newGraph[int]()
    g.addWeightedEdge(0, 1, 5.0)
    g.addWeightedEdge(2, 3, 5.0)
    let (w, a, b) = stoerWagnerMinCut(g)
    check w == 0.0
    check a.len == 2 and b.len == 2 and (a * b).len == 0

  test "self-loops are ignored":
    var g = newGraph[int]()
    g.addWeightedEdge(0, 1, 2.0)
    g.addWeightedEdge(1, 2, 3.0)
    g.addWeightedEdge(2, 0, 4.0)
    g.addWeightedEdge(0, 0, 100.0)
    let (w, a, b) = stoerWagnerMinCut(g)
    check w == 5.0
    check (a == toHashSet([1]) and b == toHashSet([0, 2])) or
          (b == toHashSet([1]) and a == toHashSet([0, 2]))

  test "random graphs match the brute-force global minimum cut":
    var r = initRand(31337)
    var failures: seq[string]
    for trial in 0 ..< 400:
      let n = r.rand(2 .. 12)
      let g = randomGraph(r, n, r.rand(0.2 .. 0.9), r.rand(1.0) < 0.5)
      let arcs = arcsOf(g)
      let tol = 1e-9 * (1.0 + arcs.len.float * 10.0)
      let oracle = bruteGlobalMinCut(n, arcs)
      let (w, a, b) = stoerWagnerMinCut(g)
      if not close(w, oracle, tol):
        failures.add("trial " & $trial & ": " & $w & " vs " & $oracle)
      if a.len == 0 or b.len == 0 or a.len + b.len != n or (a * b).len != 0:
        failures.add("trial " & $trial & ": bad partition")
      elif not close(cutCapacity(arcs, proc (x: int): bool = x in a), w, tol):
        failures.add("trial " & $trial & ": partition is not a cut of weight " & $w)
    check failures.len == 0
    if failures.len > 0: echo failures[0 ..< min(5, failures.len)]

  test "networkx stoer_wagner constants":
    for (seed, n, expected, _) in NxUndirected:
      let g = lcgGraph(seed, n, 3 * n, 20)
      let (w, a, b) = stoerWagnerMinCut(g)
      check w == expected
      check a.len + b.len == n
      check cutCapacity(arcsOf(g), proc (x: int): bool = x in a) == expected
