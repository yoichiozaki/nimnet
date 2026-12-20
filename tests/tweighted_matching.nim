import nimnet/[types, graph]
import nimnet/algorithms/matching
import std/hashes

type OpaqueNode = object
  id: int

func hash(n: OpaqueNode): Hash = hash(n.id)
func `==`(a, b: OpaqueNode): bool = a.id == b.id

block importSmoke:
  var g = newGraph[OpaqueNode]()
  g.addEdge(OpaqueNode(id: 1), OpaqueNode(id: 2))
  doAssert maximumWeightMatching(g).len == 1
  doAssert maximumWeightMatching(g, maxCardinality = true).len == 1
  doAssert minimumWeightMatching(g).len == 1

import std/[unittest, random, math, tables, sets]

proc matchingWeight[N](g: Graph[N], m: seq[(N, N)]): float =
  for (u, v) in m:
    result += g.adj[u][v].weight

type BruteResult = object
  maxWeight: float         # max weight over all matchings
  maxCard: int             # maximum cardinality
  maxCardMaxWeight: float  # max weight among maximum-cardinality matchings
  maxCardMinWeight: float  # min weight among maximum-cardinality matchings

proc bruteForce(n: int, has: seq[seq[bool]], w: seq[seq[float]]): BruteResult =
  result.maxWeight = 0.0
  result.maxCard = 0
  result.maxCardMaxWeight = 0.0
  result.maxCardMinWeight = 0.0
  var best = result
  proc rec(mask, card: int, weight: float, best: var BruteResult) =
    if mask == 0:
      best.maxWeight = max(best.maxWeight, weight)
      if card > best.maxCard:
        best.maxCard = card
        best.maxCardMaxWeight = weight
        best.maxCardMinWeight = weight
      elif card == best.maxCard:
        best.maxCardMaxWeight = max(best.maxCardMaxWeight, weight)
        best.maxCardMinWeight = min(best.maxCardMinWeight, weight)
      return
    var u = 0
    while (mask and (1 shl u)) == 0:
      inc u
    let rest = mask and not (1 shl u)
    rec(rest, card, weight, best)
    for v in u + 1 ..< n:
      if (rest and (1 shl v)) != 0 and has[u][v]:
        rec(rest and not (1 shl v), card + 1, weight + w[u][v], best)
  rec((1 shl n) - 1, 0, 0.0, best)
  result = best

proc randomCase(rng: var Rand, n: int, floats: bool,
    g: var Graph[int], has: var seq[seq[bool]], w: var seq[seq[float]]) =
  g = newGraph[int]()
  has = newSeq[seq[bool]](n)
  w = newSeq[seq[float]](n)
  for i in 0 ..< n:
    has[i] = newSeq[bool](n)
    w[i] = newSeq[float](n)
    g.addNode(i)
  let p = rng.rand(0.15 .. 1.0)
  for i in 0 ..< n:
    if rng.rand(1.0) < 0.1:
      g.addWeightedEdge(i, i, 1000.0)  # self-loops must be ignored
    for j in i + 1 ..< n:
      if rng.rand(1.0) < p:
        let x =
          if floats: rng.rand(-4.0 .. 10.0)
          else: float(rng.rand(-4 .. 10))
        g.addWeightedEdge(i, j, x)
        has[i][j] = true
        has[j][i] = true
        w[i][j] = x
        w[j][i] = x

type ParkMiller = object
  state: int64

proc next(r: var ParkMiller): int64 =
  r.state = (r.state * 48271) mod 2147483647
  r.state

proc lcgGraph(n, p: int, seed: int64, floats: bool): Graph[int] =
  ## Mirrors the Python generator used to compute the NetworkX constants.
  result = newGraph[int]()
  var rng = ParkMiller(state: seed)
  for i in 0 ..< n:
    result.addNode(i)
  for i in 0 ..< n:
    for j in i + 1 ..< n:
      if rng.next() mod 100 < p:
        let r = rng.next()
        let w =
          if floats: float(r mod 100000) / 1000.0 - 20.0
          else: float(r mod 1000 - 200)
        result.addWeightedEdge(i, j, w)

suite "exact weighted matching: hand-checked cases":
  test "empty, single node and edgeless graphs":
    var g = newGraph[int]()
    check maximumWeightMatching(g).len == 0
    check maximumWeightMatching(g, true).len == 0
    check minimumWeightMatching(g).len == 0
    g.addNode(1)
    check maximumWeightMatching(g).len == 0
    check minimumWeightMatching(g).len == 0
    g.addNode(2)
    check maximumWeightMatching(g, true).len == 0

  test "path where greedy fails":
    var g = newGraph[int]()
    g.addWeightedEdge(0, 1, 1.1)
    g.addWeightedEdge(0, 2, 1.0)
    g.addWeightedEdge(1, 3, 1.0)
    let m = maximumWeightMatching(g)
    check m.len == 2
    check matchingWeight(g, m) == 2.0
    check isMatching(g, m)
    # The greedy contract is unchanged.
    check maxWeightMatching(g).len == 1

  test "negative and zero weights":
    var g = newGraph[int]()
    g.addWeightedEdge(0, 1, -5.0)
    g.addWeightedEdge(2, 3, 0.0)
    g.addWeightedEdge(1, 2, -1.0)
    let m = maximumWeightMatching(g)
    check matchingWeight(g, m) == 0.0
    for (u, v) in m:
      check g.adj[u][v].weight >= 0.0
    let mc = maximumWeightMatching(g, maxCardinality = true)
    check mc.len == 2
    check matchingWeight(g, mc) == -5.0
    let mn = minimumWeightMatching(g)
    check mn.len == 2
    check matchingWeight(g, mn) == -5.0

  test "self-loops are ignored":
    var g = newGraph[int]()
    g.addWeightedEdge(0, 0, 100.0)
    g.addWeightedEdge(1, 1, 100.0)
    check maximumWeightMatching(g).len == 0
    check minimumWeightMatching(g).len == 0
    g.addWeightedEdge(0, 1, 2.0)
    check maximumWeightMatching(g).len == 1
    check minimumWeightMatching(g).len == 1

  test "odd cycle with pendant edges":
    var g = newGraph[int]()
    g.addWeightedEdge(0, 1, 6.0)
    g.addWeightedEdge(1, 2, 6.0)
    g.addWeightedEdge(0, 2, 6.0)
    g.addWeightedEdge(2, 3, 5.0)
    g.addWeightedEdge(0, 4, 5.0)
    g.addWeightedEdge(1, 5, 5.0)
    let m = maximumWeightMatching(g)
    check isMatching(g, m)
    check matchingWeight(g, m) == 15.0

  test "classic blossom cases (NetworkX / Van Rantwijk test suite)":
    # Each case exercises S-blossoms, T-relabeling, nested and recursive
    # expansion, or least-slack updates; the optimum is unique.
    type Case = tuple[edges: seq[(int, int, float)], answer: seq[(int, int)]]
    let cases: seq[Case] = @[
      (@[(1, 2, 8.0), (1, 3, 9.0), (2, 3, 10.0), (3, 4, 7.0)],
        @[(1, 2), (3, 4)]),
      (@[(1, 2, 8.0), (1, 3, 9.0), (2, 3, 10.0), (3, 4, 7.0), (1, 6, 5.0),
        (4, 5, 6.0)], @[(1, 6), (2, 3), (4, 5)]),
      (@[(1, 2, 9.0), (1, 3, 8.0), (2, 3, 10.0), (1, 4, 5.0), (4, 5, 4.0),
        (1, 6, 3.0)], @[(1, 6), (2, 3), (4, 5)]),
      (@[(1, 2, 9.0), (1, 3, 8.0), (2, 3, 10.0), (1, 4, 5.0), (4, 5, 3.0),
        (1, 6, 4.0)], @[(1, 6), (2, 3), (4, 5)]),
      (@[(1, 2, 9.0), (1, 3, 8.0), (2, 3, 10.0), (1, 4, 5.0), (4, 5, 3.0),
        (3, 6, 4.0)], @[(1, 2), (3, 6), (4, 5)]),
      (@[(1, 2, 9.0), (1, 3, 9.0), (2, 3, 10.0), (2, 4, 8.0), (3, 5, 8.0),
        (4, 5, 10.0), (5, 6, 6.0)], @[(1, 3), (2, 4), (5, 6)]),
      (@[(1, 2, 10.0), (1, 7, 10.0), (2, 3, 12.0), (3, 4, 20.0), (3, 5, 20.0),
        (4, 5, 25.0), (5, 6, 10.0), (6, 7, 10.0), (7, 8, 8.0)],
        @[(1, 2), (3, 4), (5, 6), (7, 8)]),
      (@[(1, 2, 8.0), (1, 3, 8.0), (2, 3, 10.0), (2, 4, 12.0), (3, 5, 12.0),
        (4, 5, 14.0), (4, 6, 12.0), (5, 7, 12.0), (6, 7, 14.0), (7, 8, 12.0)],
        @[(1, 2), (3, 5), (4, 6), (7, 8)]),
      (@[(1, 2, 23.0), (1, 5, 22.0), (1, 6, 15.0), (2, 3, 25.0), (3, 4, 22.0),
        (4, 5, 25.0), (4, 8, 14.0), (5, 7, 13.0)],
        @[(1, 6), (2, 3), (4, 8), (5, 7)]),
      (@[(1, 2, 19.0), (1, 3, 20.0), (1, 8, 8.0), (2, 3, 25.0), (2, 4, 18.0),
        (3, 5, 18.0), (4, 5, 13.0), (4, 7, 7.0), (5, 6, 7.0)],
        @[(1, 8), (2, 3), (4, 7), (5, 6)]),
      (@[(1, 2, 45.0), (1, 5, 45.0), (2, 3, 50.0), (3, 4, 45.0), (4, 5, 50.0),
        (1, 6, 30.0), (3, 9, 35.0), (4, 8, 35.0), (5, 7, 26.0), (9, 10, 5.0)],
        @[(1, 6), (2, 3), (4, 8), (5, 7), (9, 10)]),
      (@[(1, 2, 45.0), (1, 5, 45.0), (2, 3, 50.0), (3, 4, 45.0), (4, 5, 50.0),
        (1, 6, 30.0), (3, 9, 35.0), (4, 8, 26.0), (5, 7, 40.0), (9, 10, 5.0)],
        @[(1, 6), (2, 3), (4, 8), (5, 7), (9, 10)]),
      (@[(1, 2, 45.0), (1, 5, 45.0), (2, 3, 50.0), (3, 4, 45.0), (4, 5, 50.0),
        (1, 6, 30.0), (3, 9, 35.0), (4, 8, 28.0), (5, 7, 26.0), (9, 10, 5.0)],
        @[(1, 6), (2, 3), (4, 8), (5, 7), (9, 10)]),
      (@[(1, 2, 45.0), (1, 7, 45.0), (2, 3, 50.0), (3, 4, 45.0), (4, 5, 95.0),
        (4, 6, 94.0), (5, 6, 94.0), (6, 7, 50.0), (1, 8, 30.0), (3, 11, 35.0),
        (5, 9, 36.0), (7, 10, 26.0), (11, 12, 5.0)],
        @[(1, 8), (2, 3), (4, 6), (5, 9), (7, 10), (11, 12)]),
      (@[(1, 2, 40.0), (1, 3, 40.0), (2, 3, 60.0), (2, 4, 55.0), (3, 5, 55.0),
        (4, 5, 50.0), (1, 8, 15.0), (5, 7, 30.0), (7, 6, 10.0), (8, 10, 10.0),
        (4, 9, 30.0)], @[(1, 2), (3, 5), (4, 9), (6, 7), (8, 10)])]
    proc normalized(m: seq[(int, int)]): HashSet[(int, int)] =
      for (u, v) in m:
        result.incl((min(u, v), max(u, v)))
    for c in cases:
      var g = newGraph[int]()
      for (u, v, w) in c.edges:
        g.addWeightedEdge(u, v, w)
      check normalized(maximumWeightMatching(g)) == normalized(c.answer)
      check normalized(minimumWeightMatching(g)) == normalized(c.answer)

  test "minimum weight prefers maximum cardinality (gh-8062)":
    var g = newGraph[int]()
    g.addWeightedEdge(1, 2, 1000.0)
    g.addWeightedEdge(2, 3, 2.0)
    g.addWeightedEdge(3, 4, 3000.0)
    let m = minimumWeightMatching(g)
    check m.len == 2
    check matchingWeight(g, m) == 4000.0

  test "max cardinality prefers more edges":
    var g = newGraph[int]()
    g.addWeightedEdge(1, 2, 2.0)
    g.addWeightedEdge(1, 3, -2.0)
    g.addWeightedEdge(2, 3, 1.0)
    g.addWeightedEdge(2, 4, -1.0)
    g.addWeightedEdge(3, 4, -6.0)
    check matchingWeight(g, maximumWeightMatching(g)) == 2.0
    let mc = maximumWeightMatching(g, maxCardinality = true)
    check mc.len == 2
    check matchingWeight(g, mc) == -3.0

  test "minimum weight perfect matching":
    var g = newGraph[int]()
    g.addWeightedEdge(0, 1, 1.0)
    g.addWeightedEdge(2, 3, 1000.0)
    g.addWeightedEdge(0, 2, 2.0)
    g.addWeightedEdge(1, 3, 2.0)
    let m = minimumWeightMatching(g)
    check isPerfectMatching(g, m)
    check matchingWeight(g, m) == 4.0

  test "generic hash-only nodes and disconnected components":
    var g = newGraph[OpaqueNode]()
    g.addWeightedEdge(OpaqueNode(id: 0), OpaqueNode(id: 1), 3.0)
    g.addWeightedEdge(OpaqueNode(id: 1), OpaqueNode(id: 2), 4.0)
    g.addWeightedEdge(OpaqueNode(id: 2), OpaqueNode(id: 3), 3.0)
    g.addWeightedEdge(OpaqueNode(id: 10), OpaqueNode(id: 11), 1.5)
    g.addNode(OpaqueNode(id: 20))
    let m = maximumWeightMatching(g)
    check m.len == 3
    check matchingWeight(g, m) == 7.5
    check minimumWeightMatching(g).len == 3

  test "non-finite weights are rejected":
    var g = newGraph[int]()
    g.addWeightedEdge(0, 1, NaN)
    expect ValueError:
      discard maximumWeightMatching(g)
    var h = newGraph[int]()
    h.addWeightedEdge(0, 1, Inf)
    expect ValueError:
      discard minimumWeightMatching(h)

suite "exact weighted matching: randomized brute-force cross-validation":
  test "600 random graphs with n <= 9, int and float weights, both modes":
    var rng = initRand(20240601)
    var checked = 0
    for trial in 0 ..< 600:
      let n = rng.rand(0 .. 9)
      let floats = trial mod 2 == 1
      var g: Graph[int]
      var has: seq[seq[bool]]
      var w: seq[seq[float]]
      randomCase(rng, n, floats, g, has, w)
      let brute = bruteForce(n, has, w)
      let tol = 1e-9
      let a = maximumWeightMatching(g)
      check isMatching(g, a)
      check abs(matchingWeight(g, a) - brute.maxWeight) <= tol
      let b = maximumWeightMatching(g, maxCardinality = true)
      check isMatching(g, b)
      check b.len == brute.maxCard
      check abs(matchingWeight(g, b) - brute.maxCardMaxWeight) <= tol
      let c = minimumWeightMatching(g)
      check isMatching(g, c)
      check c.len == brute.maxCard
      check abs(matchingWeight(g, c) - brute.maxCardMinWeight) <= tol
      inc checked
    check checked == 600

  test "dense random graphs with many ties (small integer weights)":
    var rng = initRand(77)
    for trial in 0 ..< 200:
      let n = rng.rand(4 .. 9)
      var g = newGraph[int]()
      var has = newSeq[seq[bool]](n)
      var w = newSeq[seq[float]](n)
      for i in 0 ..< n:
        has[i] = newSeq[bool](n)
        w[i] = newSeq[float](n)
      for i in 0 ..< n:
        for j in i + 1 ..< n:
          if rng.rand(1.0) < 0.8:
            let x = float(rng.rand(1 .. 3))
            g.addWeightedEdge(i, j, x)
            has[i][j] = true
            has[j][i] = true
            w[i][j] = x
            w[j][i] = x
      let brute = bruteForce(n, has, w)
      check matchingWeight(g, maximumWeightMatching(g)) == brute.maxWeight
      let b = maximumWeightMatching(g, true)
      check b.len == brute.maxCard
      check matchingWeight(g, b) == brute.maxCardMaxWeight
      check matchingWeight(g, minimumWeightMatching(g)) == brute.maxCardMinWeight

  test "maxCardinality size equals maximum cardinality on larger graphs":
    var rng = initRand(4096)
    for trial in 0 ..< 40:
      let n = rng.rand(20 .. 70)
      var g = newGraph[int]()
      for i in 0 ..< n:
        g.addNode(i)
      let p = rng.rand(0.03 .. 0.2)
      for i in 0 ..< n:
        for j in i + 1 ..< n:
          if rng.rand(1.0) < p:
            g.addWeightedEdge(i, j, rng.rand(-50.0 .. 100.0))
      let card = maximumCardinalityMatching(g).len
      let b = maximumWeightMatching(g, maxCardinality = true)
      check isMatching(g, b)
      check b.len == card
      let a = maximumWeightMatching(g)
      check isMatching(g, a)
      check matchingWeight(g, a) >= matchingWeight(g, b) - 1e-9
      check matchingWeight(g, a) >= matchingWeight(g, maxWeightMatching(g)) - 1e-9

suite "exact weighted matching: NetworkX 3.6.1 constants":
  test "seeded graphs with n = 40..60 match networkx totals":
    # Constants from networkx 3.6.1 with the same Park-Miller generator:
    #   class Lcg: next(): state = state * 48271 % 2147483647
    #   for i < j: if next() % 100 < p: r = next();
    #     w = (r % 100000) / 1000.0 - 20.0 if floats else (r % 1000) - 200
    #   a = nx.max_weight_matching(G)
    #   b = nx.max_weight_matching(G, maxcardinality=True)
    #   c = nx.min_weight_matching(G)
    # columns: n, p, seed, floats, edges, w(a), |a|, w(b), |b|, w(c), |c|
    const cases = [
      (40, 15, 12345'i64, false, 108, 10967.0, 19, 10967.0, 19, 967.0, 19),
      (50, 10, 777'i64, true, 124, 1254.932, 22, 1132.696, 24, 144.244, 24),
      (60, 8, 4242'i64, false, 139, 16004.0, 27, 15467.0, 30, 5386.0, 30),
      (60, 20, 99'i64, true, 356, 2120.343, 30, 2120.343, 30, -123.076, 30),
      (45, 30, 2024'i64, false, 303, 15426.0, 22, 15426.0, 22, -2368.0, 22)]
    for c in cases:
      let g = lcgGraph(c[0], c[1], c[2], c[3])
      check g.numberOfEdges() == c[4]
      let a = maximumWeightMatching(g)
      check isMatching(g, a)
      check abs(matchingWeight(g, a) - c[5]) < 1e-6
      check a.len == c[6]
      let b = maximumWeightMatching(g, maxCardinality = true)
      check isMatching(g, b)
      check abs(matchingWeight(g, b) - c[7]) < 1e-6
      check b.len == c[8]
      let mn = minimumWeightMatching(g)
      check isMatching(g, mn)
      check abs(matchingWeight(g, mn) - c[9]) < 1e-6
      check mn.len == c[10]
