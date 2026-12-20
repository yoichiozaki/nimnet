import nimnet/[types, graph, digraph]
import nimnet/algorithms/tsp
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
      g.addWeightedEdge(OpaqueNode(id: i), OpaqueNode(id: j), float(i + j))
      dg.addWeightedEdge(OpaqueNode(id: i), OpaqueNode(id: j), float(i + j))
      dg.addWeightedEdge(OpaqueNode(id: j), OpaqueNode(id: i), float(i * j))
  let tour = tspChristofides(g)[0]
  doAssert tour.len == 6
  doAssert tspOrOpt(g, tour)[0].len == 6
  doAssert tspHeldKarp(g)[0].len == 6
  doAssert tspHeldKarp(dg, maxNodes = 5)[0].len == 6
  doAssert tspSimulatedAnnealing(g)[0].len == 6
  doAssert tspSimulatedAnnealing(g, tour, move = tmSwap, seed = 3)[0].len == 6
  doAssert tspThresholdAccepting(g, tour, move = tmRelocate, polish = false)[0].len == 6
  doAssert tspThresholdAccepting(g, move = tmTwoOpt)[0].len == 6

import std/[unittest, random, math, algorithm, sets, tables]

proc tourWeight[N](g: Graph[N] | DiGraph[N], tour: seq[N]): float =
  for k in 0 ..< tour.len - 1:
    result += g.adj[tour[k]][tour[k + 1]].weight

proc isHamiltonianCycle[N](g: Graph[N] | DiGraph[N], tour: seq[N]): bool =
  ## Closed tour visiting every node exactly once along existing edges.
  let n = g.numberOfNodes
  if n == 0:
    return tour.len == 0
  if n == 1:
    return tour.len == 1 and g.hasNode(tour[0])
  if tour.len != n + 1 or tour[0] != tour[^1]:
    return false
  var seen = initHashSet[N]()
  for k in 0 ..< n:
    if not g.hasNode(tour[k]) or tour[k] in seen:
      return false
    seen.incl(tour[k])
    if not g.adj[tour[k]].hasKey(tour[k + 1]):
      return false
  true

proc bruteForceTsp(w: seq[seq[float]]): float =
  ## Exact optimum by enumerating permutations of nodes 1..n-1 (node 0
  ## fixed); ``Inf`` marks missing edges and an infeasible instance.
  let n = w.len
  if n <= 1:
    return 0.0
  var perm = newSeq[int](n - 1)
  for i in 0 ..< n - 1:
    perm[i] = i + 1
  result = Inf
  while true:
    var cost = w[0][perm[0]] + w[perm[^1]][0]
    for k in 0 ..< perm.len - 1:
      cost += w[perm[k]][perm[k + 1]]
    result = min(result, cost)
    if not perm.nextPermutation():
      break

proc randomWeightMatrix(rng: var Rand, n: int, p: float, directed: bool,
    floats: bool): seq[seq[float]] =
  result = newSeq[seq[float]](n)
  for i in 0 ..< n:
    result[i] = newSeq[float](n)
    for j in 0 ..< n:
      result[i][j] = if i == j: 0.0 else: Inf
  for i in 0 ..< n:
    for j in 0 ..< n:
      if i == j or (not directed and j < i):
        continue
      if rng.rand(1.0) < p:
        let x =
          if floats: rng.rand(-5.0 .. 20.0)
          else: float(rng.rand(-3 .. 12))
        result[i][j] = x
        if not directed:
          result[j][i] = x

proc graphFromMatrix(rng: var Rand, w: seq[seq[float]]): Graph[int] =
  ## Nodes are inserted in a shuffled order so that tours start anywhere.
  result = newGraph[int]()
  var order = newSeq[int](w.len)
  for i in 0 ..< w.len:
    order[i] = i
  rng.shuffle(order)
  for i in order:
    result.addNode(i)
    if rng.rand(1.0) < 0.2:
      result.addWeightedEdge(i, i, -100.0)  # self-loops must be ignored
  for i in 0 ..< w.len:
    for j in i + 1 ..< w.len:
      if w[i][j] != Inf:
        result.addWeightedEdge(i, j, w[i][j])

proc euclideanPoints(rng: var Rand, n: int): seq[(float, float)] =
  for _ in 0 ..< n:
    result.add((rng.rand(100.0), rng.rand(100.0)))

proc completeGraph(points: seq[(float, float)]): Graph[int] =
  result = newGraph[int]()
  for i in 0 ..< points.len:
    result.addNode(i)
  for i in 0 ..< points.len:
    for j in i + 1 ..< points.len:
      result.addWeightedEdge(i, j, hypot(points[i][0] - points[j][0],
        points[i][1] - points[j][1]))

proc distanceMatrix(points: seq[(float, float)]): seq[seq[float]] =
  result = newSeq[seq[float]](points.len)
  for i in 0 ..< points.len:
    result[i] = newSeq[float](points.len)
    for j in 0 ..< points.len:
      result[i][j] = hypot(points[i][0] - points[j][0], points[i][1] - points[j][1])

proc regularPolygon(rng: var Rand, n: int): (Graph[int], float) =
  ## Complete graph on the vertices of a regular n-gon inserted in random
  ## order; the optimal tour is the perimeter.
  var points: seq[(float, float)]
  for k in 0 ..< n:
    let angle = 2.0 * PI * float(k) / float(n)
    points.add((10.0 * cos(angle), 10.0 * sin(angle)))
  var labels = newSeq[int](n)
  for k in 0 ..< n:
    labels[k] = k
  rng.shuffle(labels)
  var g = newGraph[int]()
  for k in labels:
    g.addNode(k)
  for a in 0 ..< n:
    for b in a + 1 ..< n:
      g.addWeightedEdge(a, b, hypot(points[a][0] - points[b][0],
        points[a][1] - points[b][1]))
  (g, float(n) * 20.0 * sin(PI / float(n)))

proc randomClosedTour(rng: var Rand, g: Graph[int]): seq[int] =
  result = g.nodeSeq()
  rng.shuffle(result)
  result.add(result[0])

suite "tspHeldKarp":
  test "graphs with at most three nodes":
    var g = newGraph[int]()
    check tspHeldKarp(g) == (newSeq[int](), 0.0)
    g.addNode(7)
    g.addWeightedEdge(7, 7, 4.0)
    check tspHeldKarp(g) == (@[7], 0.0)
    g.addNode(8)
    expect NimNetUnfeasible:
      discard tspHeldKarp(g)
    g.addWeightedEdge(7, 8, 3.0)
    let (two, twoWeight) = tspHeldKarp(g)
    check two.len == 3 and two[0] == two[2] and twoWeight == 6.0
    check two.toHashSet == [7, 8].toHashSet
    g.addWeightedEdge(8, 9, 1.0)
    expect NimNetUnfeasible:
      discard tspHeldKarp(g)
    g.addWeightedEdge(9, 7, 2.0)
    let (three, threeWeight) = tspHeldKarp(g)
    check isHamiltonianCycle(g, three)
    check threeWeight == 6.0

  test "matches brute force on random undirected graphs":
    var rng = initRand(20240611)
    var feasible = 0
    for trial in 0 ..< 400:
      let n = rng.rand(1 .. 8)
      let p = if trial mod 4 == 0: 1.0 else: rng.rand(0.3 .. 1.0)
      let w = randomWeightMatrix(rng, n, p, false, trial mod 2 == 0)
      let g = graphFromMatrix(rng, w)
      let expected = bruteForceTsp(w)
      if expected == Inf:
        expect NimNetUnfeasible:
          discard tspHeldKarp(g)
      else:
        inc feasible
        let (tour, weight) = tspHeldKarp(g)
        check isHamiltonianCycle(g, tour)
        check abs(weight - expected) <= 1e-9
        check abs(tourWeight(g, tour) - weight) <= 1e-9
    check feasible > 250

  test "matches brute force on random directed graphs":
    var rng = initRand(77)
    var feasible = 0
    for trial in 0 ..< 300:
      let n = rng.rand(2 .. 7)
      let p = if trial mod 3 == 0: 1.0 else: rng.rand(0.4 .. 1.0)
      let w = randomWeightMatrix(rng, n, p, true, trial mod 2 == 1)
      var g = newDiGraph[int]()
      for i in 0 ..< n:
        g.addNode(i)
      for i in 0 ..< n:
        for j in 0 ..< n:
          if i != j and w[i][j] != Inf:
            g.addWeightedEdge(i, j, w[i][j])
      let expected = bruteForceTsp(w)
      if expected == Inf:
        expect NimNetUnfeasible:
          discard tspHeldKarp(g)
      else:
        inc feasible
        let (tour, weight) = tspHeldKarp(g)
        check isHamiltonianCycle(g, tour)
        check abs(weight - expected) <= 1e-9
        check abs(tourWeight(g, tour) - weight) <= 1e-9
    check feasible > 150

  test "directed tours follow edge directions":
    var g = newDiGraph[string]()
    g.addWeightedEdge("a", "b", 1.0)
    g.addWeightedEdge("b", "c", 1.0)
    g.addWeightedEdge("c", "a", 1.0)
    g.addWeightedEdge("a", "c", 0.1)
    g.addWeightedEdge("c", "b", 0.1)
    g.addWeightedEdge("b", "a", 0.1)
    let (tour, weight) = tspHeldKarp(g)
    check isHamiltonianCycle(g, tour)
    check abs(weight - 0.3) <= 1e-12
    var oneWay = newDiGraph[int]()
    oneWay.addWeightedEdge(1, 2, 1.0)
    expect NimNetUnfeasible:
      discard tspHeldKarp(oneWay)

  test "optimal on a regular polygon with 14 nodes":
    var rng = initRand(5)
    let (g, perimeter) = regularPolygon(rng, 14)
    let (tour, weight) = tspHeldKarp(g)
    check isHamiltonianCycle(g, tour)
    check abs(weight - perimeter) <= 1e-9

  test "rejects too many nodes and invalid weights":
    var rng = initRand(1)
    let small = completeGraph(euclideanPoints(rng, 6))
    expect NimNetError:
      discard tspHeldKarp(small, maxNodes = 5)
    check tspHeldKarp(small, maxNodes = 6)[0].len == 7
    let big = completeGraph(euclideanPoints(rng, 21))
    expect NimNetError:
      discard tspHeldKarp(big)
    var huge = newGraph[int]()
    for i in 0 ..< 31:
      huge.addNode(i)
    expect NimNetError:
      discard tspHeldKarp(huge, maxNodes = 64)
    var bad = completeGraph(euclideanPoints(rng, 4))
    bad.addWeightedEdge(0, 1, NaN)
    expect ValueError:
      discard tspHeldKarp(bad)

suite "tspChristofides":
  test "graphs with at most three nodes":
    var g = newGraph[string]()
    check tspChristofides(g) == (newSeq[string](), 0.0)
    g.addNode("x")
    check tspChristofides(g) == (@["x"], 0.0)
    g.addWeightedEdge("x", "y", 2.5)
    let (two, twoWeight) = tspChristofides(g)
    check isHamiltonianCycle(g, two)
    check twoWeight == 5.0
    g.addWeightedEdge("y", "z", 1.0)
    g.addWeightedEdge("z", "x", 1.5)
    g.addWeightedEdge("z", "z", 9.0)
    let (three, threeWeight) = tspChristofides(g)
    check isHamiltonianCycle(g, three)
    check threeWeight == 5.0

  test "requires a complete graph with finite weights":
    var g = newGraph[int]()
    g.addWeightedEdge(1, 2, 1.0)
    g.addWeightedEdge(2, 3, 1.0)
    expect NimNetError:
      discard tspChristofides(g)
    g.addWeightedEdge(1, 3, Inf)
    expect ValueError:
      discard tspChristofides(g)
    g.addWeightedEdge(1, 3, NaN)
    expect ValueError:
      discard tspChristofides(g)

  test "within 3/2 of the optimum on random Euclidean instances":
    var rng = initRand(4242)
    for trial in 0 ..< 200:
      let n = rng.rand(4 .. 10)
      let points = euclideanPoints(rng, n)
      let g = completeGraph(points)
      let optimum = bruteForceTsp(distanceMatrix(points))
      let (tour, weight) = tspChristofides(g)
      check isHamiltonianCycle(g, tour)
      check abs(tourWeight(g, tour) - weight) <= 1e-9
      check weight >= optimum - 1e-9
      check weight <= 1.5 * optimum + 1e-9

  test "within 3/2 of the optimum on shortest-path metrics":
    var rng = initRand(99)
    for trial in 0 ..< 150:
      let n = rng.rand(4 .. 9)
      var w = newSeq[seq[float]](n)
      for i in 0 ..< n:
        w[i] = newSeq[float](n)
      for i in 0 ..< n:
        for j in i + 1 ..< n:
          let x = float(rng.rand(1 .. 20))
          w[i][j] = x
          w[j][i] = x
      for k in 0 ..< n:
        for i in 0 ..< n:
          for j in 0 ..< n:
            w[i][j] = min(w[i][j], w[i][k] + w[k][j])
      let g = graphFromMatrix(rng, w)
      let optimum = bruteForceTsp(w)
      let (tour, weight) = tspChristofides(g)
      check isHamiltonianCycle(g, tour)
      check weight >= optimum - 1e-9
      check weight <= 1.5 * optimum + 1e-9

  test "larger instances stay within 3/2 of any tour":
    var rng = initRand(2024)
    for trial in 0 ..< 3:
      let g = completeGraph(euclideanPoints(rng, 60))
      let (tour, weight) = tspChristofides(g)
      check isHamiltonianCycle(g, tour)
      # weight <= 1.5 OPT <= 1.5 * (any tour), e.g. a 2-opt local optimum.
      check weight <= 1.5 * tsp2Opt(g, tspGreedy(g)[0])[1] + 1e-9

  test "regular polygon tour is the perimeter":
    var rng = initRand(8)
    let (g, perimeter) = regularPolygon(rng, 9)
    let (tour, weight) = tspChristofides(g)
    check isHamiltonianCycle(g, tour)
    check abs(weight - perimeter) <= 1e-9

suite "tspOrOpt":
  test "relocates a misplaced node":
    var g = newGraph[int]()
    for i in 0 ..< 6:
      for j in i + 1 ..< 6:
        g.addWeightedEdge(i, j, float(j - i))
    let (tour, weight) = tspOrOpt(g, @[0, 2, 1, 3, 4, 5, 0])
    check isHamiltonianCycle(g, tour)
    check tour[0] == 0
    check weight == 10.0

  test "repairs tours through missing edges":
    var g = newGraph[int]()
    for i in 0 ..< 6:
      g.addWeightedEdge(i, (i + 1) mod 6, 1.0)
    let (tour, weight) = tspOrOpt(g, @[0, 2, 1, 3, 4, 5, 0])
    check isHamiltonianCycle(g, tour)
    check weight == 6.0

  test "partial and degenerate tours":
    var g = newGraph[int]()
    for i in 0 ..< 7:
      for j in i + 1 ..< 7:
        g.addWeightedEdge(i, j, float(j - i))
    let (part, partWeight) = tspOrOpt(g, @[1, 4, 2, 5, 1])
    check part.len == 5 and part[0] == 1 and part[^1] == 1
    check part[0 .. 3].toHashSet == [1, 2, 4, 5].toHashSet
    check partWeight == 8.0
    check tspOrOpt(g, newSeq[int]()) == (newSeq[int](), 0.0)
    check tspOrOpt(g, @[3]) == (@[3], 0.0)
    check tspOrOpt(g, @[3, 3]) == (@[3], 0.0)
    check tspOrOpt(g, @[3, 6, 3]) == (@[3, 6, 3], 6.0)

  test "invalid tours are rejected":
    var g = newGraph[int]()
    for i in 0 ..< 4:
      for j in i + 1 ..< 4:
        g.addWeightedEdge(i, j, 1.0)
    expect NimNetError:
      discard tspOrOpt(g, @[0, 1, 2, 3])
    expect NimNetError:
      discard tspOrOpt(g, @[0, 1, 1, 2, 0])
    expect NodeNotFound:
      discard tspOrOpt(g, @[0, 1, 9, 0])

  test "never worsens and reaches an Or-opt local optimum":
    var rng = initRand(31337)
    for trial in 0 ..< 150:
      let n = rng.rand(4 .. 16)
      let g = completeGraph(euclideanPoints(rng, n))
      let start = randomClosedTour(rng, g)
      let (tour, weight) = tspOrOpt(g, start)
      check isHamiltonianCycle(g, tour)
      check tour[0] == start[0]
      check weight <= tourWeight(g, start) + 1e-9
      check abs(tourWeight(g, tour) - weight) <= 1e-9
      check tspOrOpt(g, tour)[1] >= weight - 1e-9

suite "tspSimulatedAnnealing and tspThresholdAccepting":
  test "graphs with at most three nodes":
    var g = newGraph[int]()
    check tspSimulatedAnnealing(g) == (newSeq[int](), 0.0)
    check tspThresholdAccepting(g) == (newSeq[int](), 0.0)
    g.addNode(4)
    check tspSimulatedAnnealing(g) == (@[4], 0.0)
    check tspThresholdAccepting(g, @[4]) == (@[4], 0.0)
    g.addWeightedEdge(4, 5, 2.0)
    check tspSimulatedAnnealing(g)[1] == 4.0
    check tspThresholdAccepting(g, @[5, 4, 5]) == (@[5, 4, 5], 4.0)
    g.addWeightedEdge(5, 6, 1.0)
    g.addWeightedEdge(6, 4, 3.0)
    let (tour, weight) = tspSimulatedAnnealing(g, @[6, 5, 4, 6])
    check tour == @[6, 5, 4, 6]
    check weight == 6.0
    check isHamiltonianCycle(g, tspThresholdAccepting(g)[0])

  test "valid tours for every move and never worse than the initial tour":
    var rng = initRand(123)
    for trial in 0 ..< 24:
      let n = rng.rand(4 .. 25)
      let g = completeGraph(euclideanPoints(rng, n))
      let start = randomClosedTour(rng, g)
      let startWeight = tourWeight(g, start)
      for move in [tmSwap, tmRelocate, tmTwoOpt]:
        for polish in [false, true]:
          let seed = int64(trial)
          let sa = tspSimulatedAnnealing(g, start, move = move, seed = seed,
            polish = polish, innerIterations = 50)
          let ta = tspThresholdAccepting(g, start, move = move, seed = seed,
            polish = polish, innerIterations = 50)
          for (tour, weight) in [sa, ta]:
            check isHamiltonianCycle(g, tour)
            check tour[0] == start[0]
            check weight <= startWeight + 1e-9
            check abs(tourWeight(g, tour) - weight) <= 1e-9

  test "deterministic for a given seed":
    var rng = initRand(9)
    let g = completeGraph(euclideanPoints(rng, 20))
    let start = randomClosedTour(rng, g)
    for move in [tmSwap, tmRelocate, tmTwoOpt]:
      for seed in [0'i64, 1, 987654321]:
        check tspSimulatedAnnealing(g, start, move = move, seed = seed, polish = false) ==
          tspSimulatedAnnealing(g, start, move = move, seed = seed, polish = false)
        check tspThresholdAccepting(g, start, move = move, seed = seed, polish = false) ==
          tspThresholdAccepting(g, start, move = move, seed = seed, polish = false)
    check tspSimulatedAnnealing(g, seed = 5) == tspSimulatedAnnealing(g, seed = 5)

  test "explicit temperature, threshold and schedule parameters":
    var rng = initRand(10)
    let g = completeGraph(euclideanPoints(rng, 15))
    let start = randomClosedTour(rng, g)
    let startWeight = tourWeight(g, start)
    for temp in [0.0, 1.0, 1e9]:
      let (tour, weight) = tspSimulatedAnnealing(g, start, temperature = temp,
        alpha = 0.5, maxIterations = 3, polish = false)
      check isHamiltonianCycle(g, tour)
      check weight <= startWeight + 1e-9
    for threshold in [0.0, 5.0, 1e9]:
      let (tour, weight) = tspThresholdAccepting(g, start, threshold = threshold,
        alpha = 0.0, maxIterations = 2, polish = false)
      check isHamiltonianCycle(g, tour)
      check weight <= startWeight + 1e-9
    let (descent, descentWeight) = tspSimulatedAnnealing(g, start, temperature = 0.0,
      maxIterations = 0, innerIterations = 1, polish = false)
    check isHamiltonianCycle(g, descent)
    check descentWeight <= startWeight + 1e-9

  test "polished tours are optimal on a convex polygon":
    var rng = initRand(17)
    for n in [8, 12, 20]:
      let (g, perimeter) = regularPolygon(rng, n)
      let start = randomClosedTour(rng, g)
      for seed in 0'i64 ..< 3:
        check abs(tspSimulatedAnnealing(g, start, seed = seed)[1] - perimeter) <= 1e-9
        check abs(tspThresholdAccepting(g, start, seed = seed)[1] - perimeter) <= 1e-9

  test "usually beat greedy + 2-opt on 30-node Euclidean instances":
    var rng = initRand(30)
    var saWins, taWins, runs = 0
    var saRatio, taRatio = 0.0
    for instance in 0 ..< 15:
      let g = completeGraph(euclideanPoints(rng, 30))
      let baseline = tsp2Opt(g, tspGreedy(g)[0])[1]
      for seed in 0'i64 ..< 2:
        inc runs
        let sa = tspSimulatedAnnealing(g, seed = seed)
        let ta = tspThresholdAccepting(g, seed = seed)
        check isHamiltonianCycle(g, sa[0]) and isHamiltonianCycle(g, ta[0])
        if sa[1] <= baseline + 1e-9: inc saWins
        if ta[1] <= baseline + 1e-9: inc taWins
        saRatio += sa[1] / baseline
        taRatio += ta[1] / baseline
    check saWins * 10 >= runs * 7
    check taWins * 10 >= runs * 7
    check saRatio / float(runs) < 1.0
    check taRatio / float(runs) < 1.0

  test "invalid input is rejected":
    var rng = initRand(3)
    var g = completeGraph(euclideanPoints(rng, 5))
    let tour = randomClosedTour(rng, g)
    for alpha in [-0.1, 1.0, NaN]:
      expect ValueError:
        discard tspSimulatedAnnealing(g, alpha = alpha)
      expect ValueError:
        discard tspThresholdAccepting(g, alpha = alpha)
    expect NimNetError:
      discard tspSimulatedAnnealing(g, tour[0 .. 3])
    expect NimNetError:
      discard tspThresholdAccepting(g, tour[0 .. ^2])
    expect NimNetError:
      discard tspSimulatedAnnealing(g, @[tour[0], tour[1], tour[1], tour[2], tour[3], tour[0]])
    expect NodeNotFound:
      discard tspThresholdAccepting(g, @[tour[0], tour[1], 99, tour[2], tour[3], tour[0]])
    var incomplete = g
    incomplete.removeEdge(tour[0], tour[1])
    expect NimNetError:
      discard tspSimulatedAnnealing(incomplete)
    expect NimNetError:
      discard tspThresholdAccepting(incomplete)
    g.addWeightedEdge(tour[0], tour[1], NaN)
    expect ValueError:
      discard tspSimulatedAnnealing(g)
