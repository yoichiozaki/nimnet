import nimnet/[types, graph]
import nimnet/algorithms/assignment
import std/[hashes, sets]

type OpaqueNode = object
  id: int

func hash(n: OpaqueNode): Hash = hash(n.id)
func `==`(a, b: OpaqueNode): bool = a.id == b.id

block importSmoke:
  var g = newGraph[OpaqueNode]()
  g.addWeightedEdge(OpaqueNode(id: 1), OpaqueNode(id: 2), 3.0)
  doAssert linearSumAssignment(@[@[1.0]]).rowInd == @[0]
  discard minimumWeightFullMatching(g, toHashSet([OpaqueNode(id: 1)]))
  discard minimumWeightFullMatching(g)

import std/[unittest, random, math, tables]
import nimnet/algorithms/matching

proc assignmentCost(cost: seq[seq[float]], a: tuple[rowInd, colInd: seq[int]]): float =
  for k in 0 ..< a.rowInd.len:
    result += cost[a.rowInd[k]][a.colInd[k]]

proc isValidAssignment(cost: seq[seq[float]], a: tuple[rowInd, colInd: seq[int]]): bool =
  let r = cost.len
  let c = if r == 0: 0 else: cost[0].len
  if a.rowInd.len != min(r, c) or a.colInd.len != a.rowInd.len:
    return false
  var rows = initHashSet[int]()
  var cols = initHashSet[int]()
  for k in 0 ..< a.rowInd.len:
    if k > 0 and a.rowInd[k] <= a.rowInd[k - 1]:
      return false
    if a.rowInd[k] notin 0 ..< r or a.colInd[k] notin 0 ..< c:
      return false
    rows.incl(a.rowInd[k])
    cols.incl(a.colInd[k])
  rows.len == a.rowInd.len and cols.len == a.colInd.len

proc bruteAssignment(cost: seq[seq[float]], maximize: bool): float =
  ## Optimal value over all injective maps from the smaller side.
  let r = cost.len
  let c = cost[0].len
  let small = min(r, c)
  let large = max(r, c)
  proc at(i, j: int): float =
    if r <= c: cost[i][j] else: cost[j][i]
  var best = if maximize: -Inf else: Inf
  var used = newSeq[bool](large)
  proc rec(i: int, acc: float, best: var float, used: var seq[bool]) =
    if i == small:
      best = if maximize: max(best, acc) else: min(best, acc)
      return
    for j in 0 ..< large:
      if not used[j]:
        used[j] = true
        rec(i + 1, acc + at(i, j), best, used)
        used[j] = false
  rec(0, 0.0, best, used)
  best

type ParkMiller = object
  state: int64

proc next(r: var ParkMiller): int64 =
  r.state = (r.state * 48271) mod 2147483647
  r.state

proc lcgMatrix(r, c: int, seed: int64, infPct: int): seq[seq[float]] =
  var rng = ParkMiller(state: seed)
  result = newSeq[seq[float]](r)
  for i in 0 ..< r:
    result[i] = newSeq[float](c)
    for j in 0 ..< c:
      if rng.next() mod 100 < infPct:
        result[i][j] = Inf
      else:
        result[i][j] = float(rng.next() mod 200000) / 100.0 - 500.0

suite "linearSumAssignment":
  test "empty and degenerate matrices":
    let e: seq[seq[float]] = @[]
    check linearSumAssignment(e).rowInd.len == 0
    let zeroCols = @[newSeq[float](), newSeq[float]()]
    check linearSumAssignment(zeroCols).colInd.len == 0
    let one = linearSumAssignment(@[@[-2.5]])
    check one.rowInd == @[0]
    check one.colInd == @[0]

  test "textbook example and maximize":
    let cost = @[@[4.0, 1.0, 3.0], @[2.0, 0.0, 5.0], @[3.0, 2.0, 2.0]]
    let a = linearSumAssignment(cost)
    check a.rowInd == @[0, 1, 2]
    check a.colInd == @[1, 0, 2]
    check assignmentCost(cost, a) == 5.0
    let b = linearSumAssignment(cost, maximize = true)
    check assignmentCost(cost, b) == 11.0

  test "constant matrix yields the identity (scipy #11602)":
    var cost = newSeq[seq[float]](5)
    for i in 0 ..< 5:
      cost[i] = @[1.0, 1.0, 1.0, 1.0, 1.0]
    let a = linearSumAssignment(cost)
    check a.rowInd == @[0, 1, 2, 3, 4]
    check a.colInd == @[0, 1, 2, 3, 4]

  test "wide and tall rectangular matrices":
    let wide = @[@[5.0, 1.0, 9.0, 4.0], @[2.0, 8.0, 3.0, 0.5]]
    let a = linearSumAssignment(wide)
    check a.rowInd == @[0, 1]
    check a.colInd == @[1, 3]
    let tall = @[@[5.0, 2.0], @[1.0, 8.0], @[9.0, 3.0], @[4.0, 0.5]]
    let b = linearSumAssignment(tall)
    check b.rowInd == @[1, 3]
    check b.colInd == @[0, 1]
    check assignmentCost(tall, b) == 1.5

  test "forbidden entries and infeasibility":
    let cost = @[@[Inf, 1.0], @[2.0, Inf]]
    let a = linearSumAssignment(cost)
    check assignmentCost(cost, a) == 3.0
    expect NimNetUnfeasible:
      discard linearSumAssignment(@[@[Inf, Inf], @[1.0, 2.0]])
    expect NimNetUnfeasible:
      discard linearSumAssignment(@[@[1.0, Inf], @[2.0, Inf], @[3.0, Inf]])
    let m = linearSumAssignment(@[@[-Inf, 4.0], @[1.0, -Inf]], maximize = true)
    check m.colInd == @[1, 0]

  test "invalid input":
    expect ValueError:
      discard linearSumAssignment(@[@[1.0, 2.0], @[3.0]])
    expect ValueError:
      discard linearSumAssignment(@[@[NaN, 2.0], @[3.0, 4.0]])
    expect ValueError:
      discard linearSumAssignment(@[@[-Inf, 2.0], @[3.0, 4.0]])
    expect ValueError:
      discard linearSumAssignment(@[@[Inf, 2.0], @[3.0, 4.0]], maximize = true)

  test "brute-force cross-validation (n <= 7, rectangular, maximize)":
    var rng = initRand(31337)
    for trial in 0 ..< 600:
      let r = rng.rand(1 .. 7)
      let c = rng.rand(1 .. 7)
      let maximize = trial mod 3 == 0
      var cost = newSeq[seq[float]](r)
      for i in 0 ..< r:
        cost[i] = newSeq[float](c)
        for j in 0 ..< c:
          cost[i][j] =
            if trial mod 2 == 0: float(rng.rand(-5 .. 9))
            else: rng.rand(-100.0 .. 100.0)
      let a = linearSumAssignment(cost, maximize)
      check isValidAssignment(cost, a)
      check abs(assignmentCost(cost, a) - bruteAssignment(cost, maximize)) < 1e-9

  test "brute force with forbidden entries":
    var rng = initRand(2718)
    for trial in 0 ..< 300:
      let r = rng.rand(1 .. 6)
      let c = rng.rand(1 .. 6)
      var cost = newSeq[seq[float]](r)
      for i in 0 ..< r:
        cost[i] = newSeq[float](c)
        for j in 0 ..< c:
          cost[i][j] = if rng.rand(1.0) < 0.35: Inf else: float(rng.rand(0 .. 20))
      let best = bruteAssignment(cost, false)
      if best == Inf:
        expect NimNetUnfeasible:
          discard linearSumAssignment(cost)
      else:
        let a = linearSumAssignment(cost)
        check isValidAssignment(cost, a)
        check assignmentCost(cost, a) == best

  test "SciPy 1.18.1 constants on seeded matrices":
    # Python: same Park-Miller generator, entries Inf with probability
    # infPct% else (r % 200000) / 100 - 500; values from
    # scipy.optimize.linear_sum_assignment(m) and (m, maximize=True).
    const cases = [
      (30, 30, 11'i64, 0, -13112.97, 41420.7),
      (25, 40, 12'i64, 0, -11238.09, 36325.13),
      (50, 20, 13'i64, 0, -9038.54, 28890.1),
      (40, 40, 14'i64, 30, -15219.59, NaN),
      (60, 45, 15'i64, 50, -19018.39, NaN)]
    for cs in cases:
      let m = lcgMatrix(cs[0], cs[1], cs[2], cs[3])
      let a = linearSumAssignment(m)
      check isValidAssignment(m, a)
      check abs(assignmentCost(m, a) - cs[4]) < 1e-6
      if cs[3] == 0:
        let b = linearSumAssignment(m, maximize = true)
        check isValidAssignment(m, b)
        check abs(assignmentCost(m, b) - cs[5]) < 1e-6

  test "agrees with exact minimum-weight perfect matching":
    var rng = initRand(99)
    for trial in 0 ..< 100:
      let n = rng.rand(1 .. 12)
      var cost = newSeq[seq[float]](n)
      var g = newGraph[int]()
      for i in 0 ..< n:
        cost[i] = newSeq[float](n)
        for j in 0 ..< n:
          cost[i][j] = rng.rand(0.0 .. 50.0)
          g.addWeightedEdge(i, n + j, cost[i][j])
      let a = linearSumAssignment(cost)
      var mw = 0.0
      for (u, v) in minimumWeightMatching(g):
        mw += g.adj[u][v].weight
      check abs(assignmentCost(cost, a) - mw) < 1e-9

suite "minimumWeightFullMatching":
  proc fullWeight(g: Graph[string], m: Table[string, string],
      top: HashSet[string]): float =
    for a, b in m:
      if a in top:
        result += g.adj[a][b].weight

  test "networkx docstring-style example":
    var g = newGraph[string]()
    for (u, v, w) in [("A", "x", 3.0), ("A", "y", 1.0), ("B", "x", 2.0),
        ("B", "y", 5.0), ("C", "y", 2.0), ("C", "z", 1.0)]:
      g.addWeightedEdge(u, v, w)
    let top = toHashSet(["A", "B", "C"])
    let m = minimumWeightFullMatching(g, top)
    check m.len == 6
    check m["A"] == "y"
    check m["y"] == "A"
    check m["B"] == "x"
    check m["C"] == "z"
    check fullWeight(g, m, top) == 4.0
    let inferred = minimumWeightFullMatching(g)
    check inferred.len == 6
    check fullWeight(g, inferred, top) == 4.0

  test "rectangular sides match every node of the smaller side":
    var g = newGraph[string]()
    for (u, v, w) in [("a", "1", 4.0), ("a", "2", 1.0), ("a", "3", 4.5),
        ("b", "1", 2.0), ("b", "2", 0.0), ("b", "3", 5.0)]:
      g.addWeightedEdge(u, v, w)
    let top = toHashSet(["1", "2", "3"])
    let m = minimumWeightFullMatching(g, top)
    check m.len == 4
    check m["b"] == "1"
    check m["a"] == "2"
    check "3" notin m

  test "errors and trivial graphs":
    var g = newGraph[string]()
    check minimumWeightFullMatching(g).len == 0
    g.addNode("solo")
    check minimumWeightFullMatching(g).len == 0
    check minimumWeightFullMatching(g, toHashSet(["solo"])).len == 0
    expect NodeNotFound:
      discard minimumWeightFullMatching(g, toHashSet(["ghost"]))
    var h = newGraph[string]()
    h.addWeightedEdge("a", "x", 1.0)
    h.addWeightedEdge("b", "y", 1.0)
    expect AmbiguousSolution:
      discard minimumWeightFullMatching(h)
    check minimumWeightFullMatching(h, toHashSet(["a", "b"])).len == 4
    expect NimNetError:
      discard minimumWeightFullMatching(h, toHashSet(["a", "x"]))
    var tri = newGraph[string]()
    tri.addEdge("a", "b")
    tri.addEdge("b", "c")
    tri.addEdge("c", "a")
    expect NimNetError:
      discard minimumWeightFullMatching(tri)
    var loop = newGraph[string]()
    loop.addEdge("a", "a")
    expect NimNetError:
      discard minimumWeightFullMatching(loop)
    var star = newGraph[string]()
    star.addEdge("hub", "x")
    star.addEdge("hub", "y")
    star.addNode("q")
    expect NimNetUnfeasible:
      # Top {x, y} needs two distinct partners but both only see "hub".
      discard minimumWeightFullMatching(star, toHashSet(["x", "y"]))

  test "random bipartite graphs agree with brute-force assignment":
    var rng = initRand(55)
    for trial in 0 ..< 200:
      let r = rng.rand(1 .. 6)
      let c = rng.rand(1 .. 6)
      var g = newGraph[string]()
      var cost = newSeq[seq[float]](r)
      var top = initHashSet[string]()
      for i in 0 ..< r:
        top.incl("t" & $i)
        g.addNode("t" & $i)
        cost[i] = newSeq[float](c)
      for j in 0 ..< c:
        g.addNode("b" & $j)
      for i in 0 ..< r:
        for j in 0 ..< c:
          if rng.rand(1.0) < 0.6:
            let w = float(rng.rand(-10 .. 30))
            cost[i][j] = w
            g.addWeightedEdge("t" & $i, "b" & $j, w)
          else:
            cost[i][j] = Inf
      let best = bruteAssignment(cost, false)
      if best == Inf:
        expect NimNetUnfeasible:
          discard minimumWeightFullMatching(g, top)
      else:
        let m = minimumWeightFullMatching(g, top)
        check m.len == 2 * min(r, c)
        for a, b in m:
          check m[b] == a
          check (a in top) != (b in top)
        check fullWeight(g, m, top) == best
