## Tests for local clustering (ACL push, hk-relax, sweep cut), random walks
## (alias tables, DeepWalk, node2vec, RWR) and sampling-based centrality
## (Brandes-Pich, Riondato-Kornaropoulos, Eppstein-Wang).

import nimnet/[types, graph, digraph]
import nimnet/algorithms/[local_clustering, random_walks, approx_centrality]
import std/hashes

type OpaqueNode = object
  id: int

func hash(n: OpaqueNode): Hash = hash(n.id)
func `==`(a, b: OpaqueNode): bool = a.id == b.id

block importSmoke:
  let a = OpaqueNode(id: 1)
  let b = OpaqueNode(id: 2)
  let c = OpaqueNode(id: 3)
  var g = newGraph[OpaqueNode]()
  g.addEdge(a, b)
  g.addEdge(b, c)
  g.addEdge(c, a)
  var dg = newDiGraph[OpaqueNode]()
  dg.addEdge(a, b)
  dg.addEdge(b, c)
  dg.addEdge(c, a)
  let pr = approximatePersonalizedPageRank(g, [a])
  discard approximatePersonalizedPageRank(g, pr.ppr)
  let hk = approximateHeatKernelPageRank(g, [a])
  discard approximateHeatKernelPageRank(g, hk.heat)
  discard sweepCut(g, pr.ppr)
  discard pageRankNibble(g, [a])
  discard localCluster(g, [a], ldkHeatKernel)
  let t = initAliasTable([1.0, 2.0])
  doAssert t.len == 2
  discard randomWalks(g, 3, 1)
  discard randomWalks(dg, 3, 1)
  discard node2vecWalks(g, 3, 1, p = 0.5, q = 2.0)
  discard node2vecWalks(dg, 3, 1, p = 0.5, q = 2.0)
  discard randomWalkWithRestartScores(g, [a])
  discard randomWalkWithRestartScores(dg, [a])
  discard approximateBetweennessCentrality(g, 2)
  discard approximateBetweennessCentrality(dg, 2)
  discard approximateBetweennessCentrality(g, [a, b])
  discard approximateBetweennessCentrality(dg, [a, b])
  discard riondatoKornaropoulosBetweenness(g, epsilon = 0.2)
  discard riondatoKornaropoulosBetweenness(dg, epsilon = 0.2)
  discard approximateClosenessCentrality(g, 2)
  doAssert riondatoKornaropoulosSampleSize(5, 0.1, 0.1) > 0
  doAssert eppsteinWangSampleSize(10, 0.1, 0.1) > 0

import std/[unittest, tables, sets, random, math, sequtils, algorithm,
            monotimes, times]
import nimnet/algorithms/[centrality, cuts]
import nimnet/generators/[classic, small]
import nimnet/generators/random as nnrandom

func `$`(n: OpaqueNode): string = "N" & $n.id

# =============================================================================
# Test helpers and dense oracles
# =============================================================================

proc randomTestGraph(n: int, p: float, seed: int64, weighted: bool,
                     selfLoop = false): Graph[int] =
  var r = initRand(seed)
  result = newGraph[int]()
  for i in 0 ..< n:
    result.addNode(i)
  for i in 0 ..< n:
    for j in i + 1 ..< n:
      if r.rand(1.0) < p:
        if weighted:
          result.addWeightedEdge(i, j, 0.5 + r.rand(2.0))
        else:
          result.addEdge(i, j)
  if selfLoop:
    if weighted:
      result.addWeightedEdge(0, 0, 0.7)
    else:
      result.addEdge(0, 0)

proc randomIntWeightGraph(n: int, p: float, seed: int64): Graph[int] =
  var r = initRand(seed)
  result = newGraph[int]()
  for i in 0 ..< n:
    result.addNode(i)
  for i in 0 ..< n:
    for j in i + 1 ..< n:
      if r.rand(1.0) < p:
        result.addWeightedEdge(i, j, float(1 + r.rand(2)))

proc randomIntWeightDiGraph(n: int, p: float, seed: int64): DiGraph[int] =
  var r = initRand(seed)
  result = newDiGraph[int]()
  for i in 0 ..< n:
    result.addNode(i)
  for i in 0 ..< n:
    for j in 0 ..< n:
      if i != j and r.rand(1.0) < p:
        result.addWeightedEdge(i, j, float(1 + r.rand(2)))

proc denseAdj(g: Graph[int], n: int, weighted: bool): seq[seq[float]] =
  ## ``A[u][u] = 2 w`` for self-loops (degree convention of the push code).
  result = newSeqWith(n, newSeq[float](n))
  for u in 0 ..< n:
    for v, a in g.adj[u].pairs:
      let w = if weighted: a.weight else: 1.0
      if u == v: result[u][u] += 2.0 * w
      else: result[u][v] += w

proc rowSums(A: seq[seq[float]]): seq[float] =
  result = newSeq[float](A.len)
  for u in 0 ..< A.len:
    for v in 0 ..< A.len:
      result[u] += A[u][v]

proc walkStep(A: seq[seq[float]], d, x: seq[float], lazy: bool): seq[float] =
  ## ``x W`` with ``W = D^-1 A`` (lazy: ``(I + W) / 2``); isolated nodes stay.
  let n = A.len
  result = newSeq[float](n)
  for u in 0 ..< n:
    if x[u] == 0.0:
      continue
    if d[u] == 0.0:
      result[u] += x[u]
      continue
    var move = x[u]
    if lazy:
      result[u] += 0.5 * x[u]
      move = 0.5 * x[u]
    for v in 0 ..< n:
      if A[u][v] != 0.0:
        result[v] += move * A[u][v] / d[u]

proc exactPpr(A: seq[seq[float]], s: seq[float], alpha: float,
              lazy: bool): seq[float] =
  let d = rowSums(A)
  var x = s
  for _ in 0 ..< 5000:
    var y = walkStep(A, d, x, lazy)
    var diff = 0.0
    for v in 0 ..< y.len:
      y[v] = alpha * s[v] + (1.0 - alpha) * y[v]
      diff += abs(y[v] - x[v])
    x = y
    if diff < 1e-15:
      break
  x

proc exactHeat(A: seq[seq[float]], s: seq[float], t: float): seq[float] =
  let d = rowSums(A)
  var term = s
  var h = s
  for k in 1 .. 400:
    term = walkStep(A, d, term, false)
    for v in 0 ..< term.len:
      term[v] *= t / float(k)
      h[v] += term[v]
  for v in 0 ..< h.len:
    h[v] *= exp(-t)
  h

proc exactRwr(W: seq[seq[float]], s: seq[float], c: float): seq[float] =
  ## Random walk with restart where walkers at sinks restart.
  let n = W.len
  let d = rowSums(W)
  var x = s
  for _ in 0 ..< 5000:
    var y = newSeq[float](n)
    var dangling = 0.0
    for u in 0 ..< n:
      if d[u] == 0.0:
        dangling += x[u]
      else:
        for v in 0 ..< n:
          y[v] += (1.0 - c) * x[u] * W[u][v] / d[u]
    var diff = 0.0
    for v in 0 ..< n:
      y[v] += (c + (1.0 - c) * dangling) * s[v]
      diff += abs(y[v] - x[v])
    x = y
    if diff < 1e-15:
      break
  x

proc weightedConductance(g: Graph[int], s: seq[int], weighted: bool): float =
  var inS = initHashSet[int]()
  for v in s: inS.incl(v)
  var volS, volG, cut = 0.0
  for u in g.nodes:
    for v, a in g.adj[u].pairs:
      let w = if weighted: a.weight else: 1.0
      let dw = if u == v: 2.0 * w else: w
      volG += dw
      if u in inS:
        volS += dw
        if v notin inS:
          cut += w
  let denom = min(volS, volG - volS)
  if denom > 0.0: cut / denom else: Inf

proc f1Score(found: seq[int], truth: HashSet[int]): float =
  var tp = 0
  for v in found:
    if v in truth: inc tp
  if tp == 0: return 0.0
  let prec = tp / found.len
  let rec = tp / truth.len
  2.0 * prec * rec / (prec + rec)

proc bruteBetweenness(W: seq[seq[float]], sources: seq[int]): seq[float] =
  ## Raw ordered-pair dependency sums from ``sources`` via Floyd-Warshall and
  ## explicit shortest-path counts. ``W[u][v] = Inf`` means no arc.
  let n = W.len
  var dist = W
  for i in 0 ..< n:
    dist[i][i] = 0.0
  for k in 0 ..< n:
    for i in 0 ..< n:
      for j in 0 ..< n:
        if dist[i][k] + dist[k][j] < dist[i][j]:
          dist[i][j] = dist[i][k] + dist[k][j]
  var sigma = newSeqWith(n, newSeq[float](n))
  for s in 0 ..< n:
    var order = toSeq(0 ..< n).filterIt(dist[s][it] < Inf)
    order.sort(proc (a, b: int): int = cmp(dist[s][a], dist[s][b]))
    sigma[s][s] = 1.0
    for t in order:
      if t == s: continue
      for u in 0 ..< n:
        if u != t and W[u][t] < Inf and dist[s][u] + W[u][t] == dist[s][t]:
          sigma[s][t] += sigma[s][u]
  result = newSeq[float](n)
  for s in sources:
    for t in 0 ..< n:
      if t == s or dist[s][t] == Inf: continue
      for v in 0 ..< n:
        if v == s or v == t: continue
        if dist[s][v] + dist[v][t] == dist[s][t]:
          result[v] += sigma[s][v] * sigma[v][t] / sigma[s][t]

proc denseWeights(g: Graph[int] | DiGraph[int], n: int,
                  weighted: bool): seq[seq[float]] =
  result = newSeqWith(n, newSeqWith(n, Inf))
  for u in 0 ..< n:
    for v, a in g.adj[u].pairs:
      if u != v:
        result[u][v] = if weighted: a.weight else: 1.0

proc nxPivotScale(raw: seq[float], pivots: seq[int], normalized,
                  directed: bool): seq[float] =
  ## NetworkX 3.6 ``_rescale(endpoints=False, sampled_nodes=pivots)``.
  let n = raw.len
  let nn = float(n - 1)
  let k = float(pivots.len)
  let corr = if directed: 1.0 else: 2.0
  result = raw
  for v in 0 ..< n:
    let src = v in pivots
    let scale =
      if normalized:
        (if src: 1.0 / ((k - 1.0) * (nn - 1.0)) else: 1.0 / (k * (nn - 1.0)))
      else:
        (if src: nn / ((k - 1.0) * corr) else: nn / (k * corr))
    result[v] *= scale

template checkClose(a, b: float, tol = 1e-9) =
  check abs(a - b) <= tol

# =============================================================================
# ACL push
# =============================================================================

suite "approximate personalized PageRank (ACL push)":
  test "hand-checked two-node graph":
    var g = newGraph[int]()
    g.addEdge(0, 1)
    let r = approximatePersonalizedPageRank(g, [0], alpha = 0.5, eps = 1e-12,
                                            lazy = false)
    # x0 = 0.5 + 0.5 x1, x1 = 0.5 x0  =>  (2/3, 1/3)
    checkClose(r.ppr[0], 2.0 / 3.0, 1e-10)
    checkClose(r.ppr[1], 1.0 / 3.0, 1e-10)
    let one = approximatePersonalizedPageRank(g, [0], alpha = 1.0)
    check one.ppr.len == 1
    checkClose(one.ppr[0], 1.0, 0.0)

  test "invariants and accuracy against dense PPR on random graphs":
    var trial = 0
    for weighted in [false, true]:
      for lazy in [true, false]:
        for alpha in [0.15, 0.3]:
          inc trial
          let n = 30
          let g = randomTestGraph(n, 0.12, 100 + trial, weighted,
                                  selfLoop = trial mod 2 == 0)
          let eps = 1e-3
          var seedTable = initTable[int, float]()
          seedTable[0] = 2.0
          seedTable[5] = 1.0
          let r =
            if trial mod 3 == 0: approximatePersonalizedPageRank(g, seedTable,
                alpha, eps, lazy, weighted)
            else: approximatePersonalizedPageRank(g, [0, 5, 0], alpha, eps,
                lazy, weighted)
          var s = newSeq[float](n)
          s[0] = 2.0 / 3.0
          s[5] = 1.0 / 3.0
          let A = denseAdj(g, n, weighted)
          let d = rowSums(A)
          let exact = exactPpr(A, s, alpha, lazy)
          var resid = newSeq[float](n)
          var massP, massR = 0.0
          for v in 0 ..< n:
            resid[v] = r.residual.getOrDefault(v, 0.0)
            let p = r.ppr.getOrDefault(v, 0.0)
            massP += p
            massR += resid[v]
            check resid[v] >= 0.0
            if d[v] == 0.0: check resid[v] == 0.0
            else: check resid[v] < eps * d[v]
            let gap = exact[v] - p
            check gap >= -1e-12
            check gap <= eps * d[v] + 1e-12
          checkClose(massP + massR, 1.0, 1e-12)
          check massP <= 1.0 + 1e-12
          # p = pr(s - r): the residual accounts exactly for the gap.
          let prR = exactPpr(A, resid, alpha, lazy)
          for v in 0 ..< n:
            checkClose(exact[v] - r.ppr.getOrDefault(v, 0.0), prR[v], 1e-10)
          if not weighted:
            check float(r.work) <= 1.0 / (eps * alpha)
          check r.touched <= n

  test "strongly local on a 1e6-node path":
    let g = pathGraph(1_000_000)
    let t0 = getMonoTime()
    let r = approximatePersonalizedPageRank(g, [500_000], alpha = 0.15,
                                            eps = 1e-4, weighted = false)
    let elapsed = getMonoTime() - t0
    echo "    ACL push on 1e6-node path: ", elapsed.inMicroseconds, " us, ",
      r.touched, " touched nodes, ", r.pushes, " pushes"
    check r.touched < 100
    check float(r.work) <= 1.0 / (1e-4 * 0.15)
    for v in r.ppr.keys:
      check abs(v - 500_000) < 100
    check elapsed.inMilliseconds < 1000
    let sc = pageRankNibble(g, [500_000], eps = 1e-4, weighted = false)
    check sc.cluster.len > 0
    check sc.cluster.len < 100

  test "isolated seeds and errors":
    var g = newGraph[int]()
    g.addNode(7)
    g.addEdge(0, 1)
    let r = approximatePersonalizedPageRank(g, [7])
    check r.ppr.len == 1
    checkClose(r.ppr[7], 1.0, 0.0)
    expect ValueError:
      discard approximatePersonalizedPageRank(g, newSeq[int]())
    expect NodeNotFound:
      discard approximatePersonalizedPageRank(g, [42])
    expect ValueError:
      discard approximatePersonalizedPageRank(g, [0], alpha = 0.0)
    expect ValueError:
      discard approximatePersonalizedPageRank(g, [0], alpha = 1.5)
    expect ValueError:
      discard approximatePersonalizedPageRank(g, [0], eps = 0.0)
    var zero = initTable[int, float]()
    zero[0] = 0.0
    expect ValueError:
      discard approximatePersonalizedPageRank(g, zero)
    var neg = newGraph[int]()
    neg.addWeightedEdge(0, 1, -1.0)
    expect ValueError:
      discard approximatePersonalizedPageRank(neg, [0])
    # Unweighted mode ignores weights entirely.
    discard approximatePersonalizedPageRank(neg, [0], weighted = false)

  test "generic node type matches the int graph":
    var gi = newGraph[int]()
    var go = newGraph[OpaqueNode]()
    for (u, v) in [(0, 1), (1, 2), (2, 0), (2, 3), (3, 4)]:
      gi.addEdge(u, v)
      go.addEdge(OpaqueNode(id: u), OpaqueNode(id: v))
    let ri = approximatePersonalizedPageRank(gi, [0], eps = 1e-6)
    let ro = approximatePersonalizedPageRank(go, [OpaqueNode(id: 0)], eps = 1e-6)
    for v in 0 .. 4:
      checkClose(ri.ppr.getOrDefault(v, 0.0),
                 ro.ppr.getOrDefault(OpaqueNode(id: v), 0.0), 1e-6)

# =============================================================================
# hk-relax
# =============================================================================

suite "approximate heat kernel PageRank (hk-relax)":
  test "error bound against the dense heat kernel":
    var trial = 0
    for weighted in [false, true]:
      for t in [3.0, 10.0]:
        inc trial
        let n = 30
        let g = randomTestGraph(n, 0.12, 300 + trial, weighted,
                                selfLoop = trial mod 2 == 1)
        let eps = 1e-3
        let r = approximateHeatKernelPageRank(g, [0, 5], t, eps, weighted)
        var s = newSeq[float](n)
        s[0] = 0.5
        s[5] = 0.5
        let A = denseAdj(g, n, weighted)
        let d = rowSums(A)
        let h = exactHeat(A, s, t)
        var mass = 0.0
        for v in 0 ..< n:
          let x = r.heat.getOrDefault(v, 0.0)
          mass += x
          let gap = h[v] - x
          check gap >= -1e-12
          if d[v] > 0.0:
            check gap < eps * d[v]
        check mass <= 1.0 + 1e-12
        check r.taylorDegree >= 1
        check r.touched <= n

  test "seed table overload, isolated seeds, Taylor degree and errors":
    let g = karateClubGraph()
    var st = initTable[int, float]()
    st[0] = 1.0
    st[33] = 1.0
    let a = approximateHeatKernelPageRank(g, [0, 33], 5.0, 1e-4)
    let b = approximateHeatKernelPageRank(g, st, 5.0, 1e-4)
    check a.heat.len == b.heat.len
    for v, x in a.heat.pairs:
      checkClose(x, b.heat[v], 1e-12)
    check approximateHeatKernelPageRank(g, [0], 20.0, 1e-4).taylorDegree >
          approximateHeatKernelPageRank(g, [0], 2.0, 1e-4).taylorDegree
    var iso = newGraph[int]()
    iso.addNode(1)
    iso.addEdge(2, 3)
    let r = approximateHeatKernelPageRank(iso, [1], 3.0, 1e-6)
    checkClose(r.heat[1], 1.0, 1e-12)
    let r2 = approximateHeatKernelPageRank(iso, [1, 2], 3.0, 1e-6)
    checkClose(r2.heat[1], 0.5, 1e-12)
    check r2.heat[2] + r2.heat[3] <= 0.5 + 1e-12
    check r2.heat[2] + r2.heat[3] > 0.5 - 2e-6
    expect ValueError:
      discard approximateHeatKernelPageRank(g, [0], 0.0)
    expect ValueError:
      discard approximateHeatKernelPageRank(g, [0], 701.0)
    expect ValueError:
      discard approximateHeatKernelPageRank(g, [0], 5.0, -1.0)
    expect NodeNotFound:
      discard approximateHeatKernelPageRank(g, [99])

# =============================================================================
# Sweep cut and local clustering
# =============================================================================

proc plantedClusterGraph(seed: int64): Graph[int] =
  var r = initRand(seed)
  result = newGraph[int]()
  for i in 0 ..< 400:
    result.addNode(i)
  for i in 0 ..< 20:
    for j in i + 1 ..< 20:
      if r.rand(1.0) < 0.6:
        result.addEdge(i, j)
  for i in 20 ..< 400:
    for j in i + 1 ..< 400:
      if r.rand(1.0) < 0.02:
        result.addEdge(i, j)
  for i in 0 ..< 20:
    result.addEdge(i, 20 + r.rand(379))

suite "sweep cut and local clustering":
  test "hand-checked two triangles":
    var g = newGraph[int]()
    for (u, v) in [(0, 1), (1, 2), (2, 0), (3, 4), (4, 5), (5, 3), (2, 3)]:
      g.addEdge(u, v)
    var sc = initTable[int, float]()
    sc[0] = 0.3
    sc[1] = 0.3
    sc[2] = 0.35
    sc[3] = 0.01
    let r = sweepCut(g, sc)
    check r.cluster.toHashSet == [0, 1, 2].toHashSet
    checkClose(r.conductance, 1.0 / 7.0)
    checkClose(r.volume, 7.0)
    checkClose(r.cut, 1.0)
    check r.order.len == 4
    check r.order[3] == 3
    checkClose(r.profile[3], 0.5)

  test "conductance equals recomputation on random graphs":
    for trial in 0 ..< 8:
      let weighted = trial mod 2 == 1
      let g = randomTestGraph(40, 0.1, 500 + trial, weighted,
                              selfLoop = trial mod 4 == 0)
      var r = initRand(trial)
      var scores = initTable[int, float]()
      for v in 0 ..< 40:
        if r.rand(1.0) < 0.7:
          scores[v] = r.rand(1.0)
      let res = sweepCut(g, scores, weighted)
      check res.profile.len == res.order.len
      var best = Inf
      for i in 0 ..< res.order.len:
        let phi = weightedConductance(g, res.order[0 .. i], weighted)
        if phi == Inf: check res.profile[i] == Inf
        else: checkClose(res.profile[i], phi)
        best = min(best, phi)
      checkClose(res.conductance, best)
      check res.conductance == weightedConductance(g, res.cluster, weighted) or
            abs(res.conductance - weightedConductance(g, res.cluster, weighted)) < 1e-9
      if not weighted and res.cluster.len > 0:
        checkClose(res.conductance, conductance(g, res.cluster.toHashSet))
      # Order is by decreasing score / degree.
      for i in 1 ..< res.order.len:
        let a = res.order[i - 1]
        let b = res.order[i]
        var da, db = 0.0
        for u, e in g.adj[a].pairs:
          da += (if u == a: 2.0 else: 1.0) * (if weighted: e.weight else: 1.0)
        for u, e in g.adj[b].pairs:
          db += (if u == b: 2.0 else: 1.0) * (if weighted: e.weight else: 1.0)
        let ka = if da > 0.0: scores[a] / da else: Inf
        let kb = if db > 0.0: scores[b] / db else: Inf
        check ka >= kb

  test "recovers a planted dense cluster from an inside seed":
    let truth = toSeq(0 ..< 20).toHashSet
    for seed in [1'i64, 2, 3]:
      let g = plantedClusterGraph(seed)
      let planted = weightedConductance(g, toSeq(0 ..< 20), false)
      let pr = pageRankNibble(g, [3], alpha = 0.05, eps = 1e-5,
                              weighted = false)
      check f1Score(pr.cluster, truth) >= 0.9
      check pr.conductance <= planted + 1e-12
      let hk = localCluster(g, [3], ldkHeatKernel, t = 5.0, eps = 1e-5,
                            weighted = false)
      check f1Score(hk.cluster, truth) >= 0.9
      let lc = localCluster(g, [3], alpha = 0.05, eps = 1e-5)
      check f1Score(lc.cluster, truth) >= 0.9

  test "edge cases":
    var g = newGraph[int]()
    g.addEdge(0, 1)
    g.addNode(2)
    let empty = sweepCut(g, initTable[int, float]())
    check empty.cluster.len == 0
    check empty.conductance == Inf
    var all = initTable[int, float]()
    all[0] = 1.0
    all[1] = 1.0
    let whole = sweepCut(g, all)
    # {0} has cut 1 and volume 1; the full component has an empty complement.
    check whole.cluster == @[whole.order[0]]
    checkClose(whole.conductance, 1.0)
    check whole.profile[1] == Inf
    var iso = initTable[int, float]()
    iso[2] = 1.0
    iso[0] = 0.5
    let r = sweepCut(g, iso)
    check r.order[0] == 2
    check r.profile[0] == Inf
    var onlyIso = initTable[int, float]()
    onlyIso[2] = 1.0
    let none = sweepCut(g, onlyIso)
    check none.cluster.len == 0
    check none.conductance == Inf
    var bad = initTable[int, float]()
    bad[0] = NaN
    expect ValueError:
      discard sweepCut(g, bad)
    var missing = initTable[int, float]()
    missing[9] = 1.0
    expect NodeNotFound:
      discard sweepCut(g, missing)
    var neg = initTable[int, float]()
    neg[0] = -1.0
    check sweepCut(g, neg).order.len == 0
    # An explicit graph volume changes only the denominator.
    var s1 = initTable[int, float]()
    s1[0] = 1.0
    checkClose(sweepCut(g, s1, graphVolume = 10.0).conductance, 1.0)

# =============================================================================
# Alias tables and random walks
# =============================================================================

proc checkFrequencies(counts: seq[int], probs: seq[float]) =
  var total = 0
  for c in counts: total += c
  for i in 0 ..< probs.len:
    let f = counts[i] / total
    let sd = sqrt(probs[i] * (1.0 - probs[i]) / float(total))
    check abs(f - probs[i]) <= 5.0 * sd + 1e-3

suite "alias tables":
  test "sampling frequencies match the distribution":
    let w = @[1.0, 2.0, 3.0, 0.0, 4.0]
    let t = initAliasTable(w)
    check t.len == 5
    var r = initRand(42)
    var counts = newSeq[int](5)
    for _ in 0 ..< 200_000:
      inc counts[t.sample(r)]
    check counts[3] == 0
    checkFrequencies(counts, w.mapIt(it / 10.0))
    let single = initAliasTable([5.0])
    for _ in 0 ..< 10:
      check single.sample(r) == 0
    let tiny = initAliasTable([0.0, 1e-300, 0.0])
    for _ in 0 ..< 100:
      check tiny.sample(r) == 1

  test "invalid weights":
    expect ValueError: discard initAliasTable(newSeq[float]())
    expect ValueError: discard initAliasTable([1.0, -1.0])
    expect ValueError: discard initAliasTable([1.0, NaN])
    expect ValueError: discard initAliasTable([1.0, Inf])
    expect ValueError: discard initAliasTable([0.0, 0.0])
    var r = initRand(1)
    var empty: AliasTable
    expect ValueError: discard empty.sample(r)

suite "random walks":
  test "DeepWalk walks: lengths, adjacency, starts and determinism":
    let g = karateClubGraph()
    let walks = randomWalks(g, walkLength = 10, numWalks = 3, seed = 7)
    check walks.len == 3 * 34
    var starts = initCountTable[int]()
    for w in walks:
      check w.len == 10
      starts.inc(w[0])
      for i in 1 ..< w.len:
        check g.hasEdge(w[i - 1], w[i])
    for v in g.nodes:
      check starts[v] == 3
    check walks == randomWalks(g, walkLength = 10, numWalks = 3, seed = 7)
    check walks != randomWalks(g, walkLength = 10, numWalks = 3, seed = 8)
    check randomWalks(g, numWalks = 0).len == 0
    for w in randomWalks(g, walkLength = 1, numWalks = 1):
      check w.len == 1

  test "early stop at sinks and isolated nodes":
    var dg = newDiGraph[int]()
    dg.addEdge(0, 1)
    dg.addEdge(1, 2)
    for w in randomWalks(dg, walkLength = 5, numWalks = 2, seed = 3):
      case w[0]
      of 0: check w == @[0, 1, 2]
      of 1: check w == @[1, 2]
      else: check w == @[2]
    var g = newGraph[int]()
    g.addNode(5)
    g.addEdge(0, 1)
    for w in node2vecWalks(g, walkLength = 4, numWalks = 1, p = 2.0, q = 0.5):
      if w[0] == 5: check w == @[5]
      else: check w.len == 4
    # Zero-weight edges are unusable when weighted.
    var z = newGraph[int]()
    z.addWeightedEdge(0, 1, 0.0)
    for w in randomWalks(z, walkLength = 3, numWalks = 1):
      check w.len == 1
    for w in randomWalks(z, walkLength = 3, numWalks = 1, weighted = false):
      check w.len == 3

  test "weighted first-order transitions":
    var g = newGraph[int]()
    g.addWeightedEdge(0, 1, 1.0)
    g.addWeightedEdge(0, 2, 2.0)
    g.addWeightedEdge(0, 3, 7.0)
    var counts = newSeq[int](4)
    var countsU = newSeq[int](4)
    for w in randomWalks(g, walkLength = 2, numWalks = 20_000, seed = 5):
      if w[0] == 0: inc counts[w[1]]
    for w in randomWalks(g, walkLength = 2, numWalks = 20_000, seed = 5,
                         weighted = false):
      if w[0] == 0: inc countsU[w[1]]
    check counts[0] == 0
    checkFrequencies(counts[1 .. 3], @[0.1, 0.2, 0.7])
    checkFrequencies(countsU[1 .. 3], @[1.0 / 3, 1.0 / 3, 1.0 / 3])

  test "node2vec transition frequencies match p/q probabilities":
    var g = newGraph[int]()
    g.addWeightedEdge(0, 1, 1.0)
    g.addWeightedEdge(1, 2, 2.0)
    g.addWeightedEdge(1, 3, 3.0)
    g.addWeightedEdge(0, 2, 1.0)
    for (p, q) in [(0.5, 2.0), (4.0, 0.25), (1.0, 1.0)]:
      let walks = node2vecWalks(g, walkLength = 30, numWalks = 1000, p = p,
                                q = q, seed = 11)
      var counts = newSeq[int](4)
      var valid = true
      for w in walks:
        valid = valid and w.len == 30
        for i in 1 ..< w.len:
          valid = valid and g.hasEdge(w[i - 1], w[i])
        for i in 2 ..< w.len:
          if w[i - 2] == 0 and w[i - 1] == 1:
            inc counts[w[i]]
      check valid
      # From 1 after 0: x=0 returns (1/p), x=2 is adjacent to 0 (1),
      # x=3 moves away (1/q); times edge weights 1, 2, 3.
      let un = @[1.0 / p, 2.0, 3.0 / q]
      let z = un[0] + un[1] + un[2]
      checkFrequencies(@[counts[0], counts[2], counts[3]], un.mapIt(it / z))
    check node2vecWalks(g, 8, 5, seed = 2) == randomWalks(g, 8, 5, seed = 2)
    check node2vecWalks(g, 8, 5, 0.3, 3.0, seed = 2) ==
          node2vecWalks(g, 8, 5, 0.3, 3.0, seed = 2)

  test "directed node2vec uses arcs from the previous node":
    var dg = newDiGraph[int]()
    for (u, v) in [(0, 1), (1, 0), (1, 2), (1, 3), (0, 2), (2, 0), (3, 0)]:
      dg.addEdge(u, v)
    let walks = node2vecWalks(dg, walkLength = 30, numWalks = 1500, p = 0.5,
                              q = 2.0, seed = 9, weighted = false)
    var counts = newSeq[int](4)
    var valid = true
    for w in walks:
      for i in 1 ..< w.len:
        valid = valid and dg.hasEdge(w[i - 1], w[i])
      for i in 2 ..< w.len:
        if w[i - 2] == 0 and w[i - 1] == 1:
          inc counts[w[i]]
    check valid
    let un = @[2.0, 1.0, 0.5]
    checkFrequencies(@[counts[0], counts[2], counts[3]], un.mapIt(it / 3.5))

  test "walk parameter validation":
    let g = karateClubGraph()
    expect ValueError: discard randomWalks(g, walkLength = 0)
    expect ValueError: discard randomWalks(g, numWalks = -1)
    expect ValueError: discard node2vecWalks(g, p = 0.0)
    expect ValueError: discard node2vecWalks(g, q = Inf)
    var bad = newGraph[int]()
    bad.addWeightedEdge(0, 1, -2.0)
    expect ValueError: discard randomWalks(bad)

  test "random walk with restart matches dense oracles":
    let g = randomTestGraph(25, 0.2, 77, true)
    let n = 25
    let A = denseAdj(g, n, true)
    var s = newSeq[float](n)
    s[0] = 0.5
    s[3] = 0.5
    for c in [0.15, 0.5]:
      let x = randomWalkWithRestartScores(g, [0, 3], restartProb = c)
      let want = exactRwr(A, s, c)
      var total = 0.0
      for v in 0 ..< n:
        checkClose(x[v], want[v], 1e-8)
        total += x[v]
      checkClose(total, 1.0, 1e-9)
    let dg = randomIntWeightDiGraph(20, 0.1, 5)
    var W = newSeqWith(20, newSeq[float](20))
    for u in 0 ..< 20:
      for v, a in dg.adj[u].pairs:
        W[u][v] = a.weight
    var s2 = newSeq[float](20)
    s2[1] = 1.0
    let xd = randomWalkWithRestartScores(dg, [1], restartProb = 0.2)
    let wd = exactRwr(W, s2, 0.2)
    for v in 0 ..< 20:
      checkClose(xd[v], wd[v], 1e-8)
    expect ValueError: discard randomWalkWithRestartScores(g, newSeq[int]())
    expect ValueError: discard randomWalkWithRestartScores(g, [0], 0.0)
    expect NodeNotFound: discard randomWalkWithRestartScores(g, [99])

# =============================================================================
# Approximate betweenness
# =============================================================================

proc checkTablesClose(a, b: Table[int, float], tol = 1e-9) =
  check a.len == b.len
  for v, x in a.pairs:
    checkClose(x, b[v], tol)

proc toSeqByIndex(t: Table[int, float], n: int): seq[float] =
  result = newSeq[float](n)
  for v in 0 ..< n:
    result[v] = t[v]

suite "approximate betweenness centrality":
  test "k = n equals exact betweennessCentrality":
    var graphs = @[karateClubGraph(), barabasiAlbertGraph(60, 2, 3),
                   erdosRenyiGraph(50, 0.06, 4), randomTestGraph(30, 0.1, 9,
                   false, selfLoop = true)]
    for g in graphs:
      for normalized in [true, false]:
        let exact = betweennessCentrality(g, normalized)
        let approx = approximateBetweennessCentrality(g, g.numberOfNodes,
                                                      normalized, seed = 1)
        checkTablesClose(approx, exact)
        var all: seq[int]
        for v in g.nodes: all.add(v)
        checkTablesClose(approximateBetweennessCentrality(g, all, normalized),
                         exact)

  test "explicit pivots match NetworkX 3.6 constants":
    # Constants from networkx 3.6.1:
    #   from networkx.algorithms.centrality.betweenness import (
    #       _single_source_shortest_path_basic,
    #       _single_source_dijkstra_path_basic, _accumulate_basic, _rescale)
    #   def pivot_bc(G, pivots, normalized, weight=None):
    #       bc = dict.fromkeys(G, 0.0)
    #       for s in pivots:
    #           S, P, sigma, _ = (_single_source_shortest_path_basic(G, s)
    #               if weight is None else
    #               _single_source_dijkstra_path_basic(G, s, weight))
    #           bc, _ = _accumulate_basic(bc, S, P, sigma, s)
    #       return _rescale(bc, len(G), normalized=normalized,
    #           directed=G.is_directed(), endpoints=False, sampled_nodes=pivots)
    #   pivot_bc(G, [0, 3, 7], True/False); pivot_bc(W, [0, 3, 7], True,
    #   'weight'); pivot_bc(D, [1, 4], True/False);
    #   nx.betweenness_centrality(D); nx.betweenness_centrality(W, weight='weight')
    let ue = [(0, 1), (0, 2), (1, 2), (1, 3), (2, 4), (3, 4), (3, 5), (4, 6),
              (5, 6), (5, 7), (6, 8), (7, 8), (7, 9), (8, 9)]
    let uw = [1.0, 2, 1, 3, 1, 1, 2, 1, 1, 2, 1, 3, 1, 1]
    let de = [(0, 1), (1, 2), (2, 0), (1, 3), (3, 4), (4, 5), (5, 3), (2, 4),
              (5, 6), (6, 7), (7, 5), (0, 7)]
    var g = newGraph[int]()
    var w = newGraph[int]()
    var d = newDiGraph[int]()
    for i in 0 ..< 10:
      g.addNode(i)
      w.addNode(i)
    for i in 0 ..< 8:
      d.addNode(i)
    for i, e in ue:
      g.addEdge(e[0], e[1])
      w.addWeightedEdge(e[0], e[1], uw[i])
    for e in de:
      d.addEdge(e[0], e[1])
    let uNorm = [0.0, 0.260416666666667, 0.145833333333333, 0.333333333333333,
                 0.190972222222222, 0.399305555555555, 0.138888888888889,
                 0.114583333333333, 0.065972222222222, 0.0]
    let uRaw = [0.0, 9.375, 5.25, 12.0, 6.875, 14.375, 5.0, 4.125, 2.375, 0.0]
    let wNorm = [0.0, 0.222222222222222, 0.409722222222222, 0.0,
                 0.576388888888889, 0.208333333333333, 0.416666666666667, 0.0,
                 0.208333333333333, 0.166666666666667]
    let dNorm = [0.083333333333333, 0.0, 0.291666666666667, 0.125,
                 0.333333333333333, 0.333333333333333, 0.083333333333333, 0.0]
    let dRaw = [3.5, 0.0, 12.25, 5.25, 14.0, 14.0, 3.5, 0.0]
    let dExact = [0.083333333333333, 0.083333333333333, 0.095238095238095,
                  0.119047619047619, 0.178571428571429, 0.321428571428571,
                  0.071428571428571, 0.119047619047619]
    let wExact = [0.0, 0.115740740740741, 0.365740740740741, 0.0,
                  0.560185185185185, 0.097222222222222, 0.541666666666667,
                  0.013888888888889, 0.25, 0.097222222222222]
    let a1 = approximateBetweennessCentrality(g, [0, 3, 7])
    let a2 = approximateBetweennessCentrality(g, [0, 3, 7], normalized = false)
    let a3 = approximateBetweennessCentrality(w, [0, 3, 7], weighted = true)
    let a4 = approximateBetweennessCentrality(d, [1, 4])
    let a5 = approximateBetweennessCentrality(d, [1, 4], normalized = false)
    let a6 = approximateBetweennessCentrality(d, 8)
    let a7 = approximateBetweennessCentrality(w, 10, weighted = true)
    for v in 0 ..< 10:
      checkClose(a1[v], uNorm[v], 1e-12)
      checkClose(a2[v], uRaw[v], 1e-12)
      checkClose(a3[v], wNorm[v], 1e-12)
      checkClose(a7[v], wExact[v], 1e-12)
    for v in 0 ..< 8:
      checkClose(a4[v], dNorm[v], 1e-12)
      checkClose(a5[v], dRaw[v], 1e-12)
      checkClose(a6[v], dExact[v], 1e-12)

  test "pivots match a brute-force oracle (weighted, directed)":
    for trial in 0 ..< 6:
      let n = 14
      var r = initRand(trial)
      var pivots: seq[int]
      for v in 0 ..< n:
        if r.rand(1.0) < 0.4: pivots.add(v)
      if pivots.len < 2: pivots = @[0, 1]
      let gu = randomIntWeightGraph(n, 0.25, 40 + trial)
      let gd = randomIntWeightDiGraph(n, 0.18, 60 + trial)
      for weighted in [false, true]:
        let rawU = bruteBetweenness(denseWeights(gu, n, weighted), pivots)
        let rawD = bruteBetweenness(denseWeights(gd, n, weighted), pivots)
        for normalized in [true, false]:
          let wantU = nxPivotScale(rawU, pivots, normalized, false)
          let wantD = nxPivotScale(rawD, pivots, normalized, true)
          let gotU = approximateBetweennessCentrality(gu, pivots, normalized,
                                                      weighted)
          let gotD = approximateBetweennessCentrality(gd, pivots, normalized,
                                                      weighted)
          for v in 0 ..< n:
            checkClose(gotU[v], wantU[v])
            checkClose(gotD[v], wantD[v])
        let allRawD = bruteBetweenness(denseWeights(gd, n, weighted),
                                       toSeq(0 ..< n))
        let exactD = approximateBetweennessCentrality(gd, n, normalized = false,
                                                      weighted = weighted)
        for v in 0 ..< n:
          checkClose(exactD[v], allRawD[v])

  test "random pivots are unbiased and deterministic per seed":
    let g = erdosRenyiGraph(30, 0.12, 21)
    let exact = betweennessCentrality(g)
    var mean = initTable[int, float]()
    let reps = 400
    for s in 0 ..< reps:
      let est = approximateBetweennessCentrality(g, 6, seed = s)
      for v, x in est.pairs:
        mean.mgetOrPut(v, 0.0) += x / float(reps)
    var maxErr = 0.0
    for v, x in exact.pairs:
      maxErr = max(maxErr, abs(mean[v] - x))
    check maxErr < 0.03
    checkTablesClose(approximateBetweennessCentrality(g, 6, seed = 3),
                     approximateBetweennessCentrality(g, 6, seed = 3), 0.0)
    let one = approximateBetweennessCentrality(g, 1, seed = 2)
    var nanCount = 0
    for x in one.values:
      if isNaN(x): inc nanCount
    check nanCount == 1

  test "Riondato-Kornaropoulos error is within epsilon":
    let graphs = @[erdosRenyiGraph(200, 0.03, 1), barabasiAlbertGraph(200, 2, 2),
                   wattsStrogatzGraph(200, 4, 0.1, 3), karateClubGraph()]
    let eps = 0.05
    for i, g in graphs:
      let n = float(g.numberOfNodes)
      let exact = betweennessCentrality(g)
      let rk = riondatoKornaropoulosBetweenness(g, epsilon = eps, delta = 0.1,
                                                seed = 10 + i)
      var maxErr = 0.0
      for v, x in exact.pairs:
        maxErr = max(maxErr, abs(rk[v] - x))
      check maxErr <= eps * n / (n - 2.0)
      # Unnormalized values rescale consistently.
      let raw = riondatoKornaropoulosBetweenness(g, epsilon = eps, delta = 0.1,
                                                 normalized = false,
                                                 seed = 10 + i)
      for v, x in rk.pairs:
        checkClose(raw[v], x * (n - 1.0) * (n - 2.0) / 2.0, 1e-9)

  test "Riondato-Kornaropoulos on directed and weighted graphs":
    let eps = 0.05
    for trial in 0 ..< 3:
      let n = 40
      let gd = randomIntWeightDiGraph(n, 0.08, 80 + trial)
      let gw = randomIntWeightGraph(n, 0.1, 90 + trial)
      for weighted in [false, true]:
        let exactD = nxPivotScale(bruteBetweenness(denseWeights(gd, n, weighted),
                                  toSeq(0 ..< n)), toSeq(0 ..< n), true, true)
        let rkD = riondatoKornaropoulosBetweenness(gd, epsilon = eps,
                                                   seed = trial,
                                                   weighted = weighted)
        let exactW = approximateBetweennessCentrality(gw, n, weighted = weighted)
        let rkW = riondatoKornaropoulosBetweenness(gw, epsilon = eps,
                                                   seed = trial,
                                                   weighted = weighted)
        let tol = eps * float(n) / float(n - 2)
        for v in 0 ..< n:
          check abs(rkD[v] - exactD[v]) <= tol
          check abs(rkW[v] - exactW[v]) <= tol

  test "sample size, small graphs and errors":
    # ceil(0.5 / 0.01 * (floor(log2(8)) + 1 + ln 10)) = ceil(315.13)
    check riondatoKornaropoulosSampleSize(10, 0.1, 0.1) == 316
    check riondatoKornaropoulosSampleSize(2, 0.1, 0.1) == 0
    check riondatoKornaropoulosSampleSize(3, 0.1, 0.1, c = 1.0) ==
          int(ceil(100.0 * (1.0 + ln(10.0))))
    expect ValueError: discard riondatoKornaropoulosSampleSize(10, 0.0, 0.1)
    expect ValueError: discard riondatoKornaropoulosSampleSize(10, 0.1, 1.0)
    expect ValueError: discard riondatoKornaropoulosSampleSize(10, 0.1, 0.1, 0.0)
    expect ValueError: discard riondatoKornaropoulosSampleSize(-1, 0.1, 0.1)
    let p3 = pathGraph(3)
    let rk = riondatoKornaropoulosBetweenness(p3, epsilon = 0.05, seed = 4)
    checkClose(rk[0], 0.0, 0.0)
    check abs(rk[1] - 1.0) <= 0.05 * 3.0
    let star = starGraph(6)
    let rs = riondatoKornaropoulosBetweenness(star, epsilon = 0.05)
    check abs(rs[0] - 1.0) <= 0.05 * 7.0 / 5.0
    var empty = newGraph[int]()
    check approximateBetweennessCentrality(empty, 0).len == 0
    check riondatoKornaropoulosBetweenness(empty).len == 0
    var two = newGraph[int]()
    two.addEdge(0, 1)
    for x in approximateBetweennessCentrality(two, 1).values:
      check x == 0.0
    for x in riondatoKornaropoulosBetweenness(two).values:
      check x == 0.0
    let g = karateClubGraph()
    expect ValueError: discard approximateBetweennessCentrality(g, 0)
    expect ValueError: discard approximateBetweennessCentrality(g, 35)
    expect ValueError: discard approximateBetweennessCentrality(g, [1, 1])
    expect ValueError: discard approximateBetweennessCentrality(g, newSeq[int]())
    expect NodeNotFound: discard approximateBetweennessCentrality(g, [99])
    expect ValueError: discard riondatoKornaropoulosBetweenness(g, epsilon = 1.0)
    expect ValueError:
      discard riondatoKornaropoulosBetweenness(g, vertexDiameter = -1)
    var neg = newGraph[int]()
    neg.addWeightedEdge(0, 1, 0.0)
    expect ValueError:
      discard approximateBetweennessCentrality(neg, 2, weighted = true)

  test "generic nodes and disconnected graphs":
    var gi = newGraph[int]()
    var go = newGraph[OpaqueNode]()
    for (u, v) in [(0, 1), (1, 2), (2, 3), (3, 0), (1, 3), (5, 6), (6, 7)]:
      gi.addEdge(u, v)
      go.addEdge(OpaqueNode(id: u), OpaqueNode(id: v))
    gi.addNode(9)
    go.addNode(OpaqueNode(id: 9))
    let ei = betweennessCentrality(gi)
    let eo = approximateBetweennessCentrality(go, go.numberOfNodes)
    for v, x in ei.pairs:
      checkClose(eo[OpaqueNode(id: v)], x)
    let rk = riondatoKornaropoulosBetweenness(go, epsilon = 0.05)
    for v, x in ei.pairs:
      check abs(rk[OpaqueNode(id: v)] - x) <= 0.05 * 9.0 / 7.0

# =============================================================================
# Approximate closeness
# =============================================================================

suite "approximate closeness centrality (Eppstein-Wang)":
  test "k >= component size is exact":
    var graphs = @[karateClubGraph(), barabasiAlbertGraph(80, 2, 5),
                   erdosRenyiGraph(60, 0.04, 6)]
    var dis = randomTestGraph(30, 0.08, 7, false)
    dis.addNode(100)
    graphs.add(dis)
    for g in graphs:
      let exact = closenessCentrality(g)
      checkTablesClose(approximateClosenessCentrality(g, g.numberOfNodes), exact,
                       1e-12)

  test "weighted exact case matches Floyd-Warshall":
    let g = randomIntWeightGraph(25, 0.15, 12)
    let n = 25
    var dist = denseWeights(g, n, true)
    for i in 0 ..< n: dist[i][i] = 0.0
    for k in 0 ..< n:
      for i in 0 ..< n:
        for j in 0 ..< n:
          dist[i][j] = min(dist[i][j], dist[i][k] + dist[k][j])
    let got = approximateClosenessCentrality(g, n, weighted = true)
    for v in 0 ..< n:
      var total = 0.0
      var reach = 0
      for u in 0 ..< n:
        if u != v and dist[v][u] < Inf:
          total += dist[v][u]
          inc reach
      let want = if reach > 0: float(reach) / total else: 0.0
      checkClose(got[v], want, 1e-12)

  test "sampled estimate meets the Eppstein-Wang bound":
    let g = barabasiAlbertGraph(500, 3, 8)
    let exact = closenessCentrality(g)
    let eps = 0.2
    let k = eppsteinWangSampleSize(500, eps, 0.1)
    check k == int(ceil(ln(2.0 * 500.0 / 0.1) / (2.0 * eps * eps)))
    let est = approximateClosenessCentrality(g, k, seed = 1)
    var ecc = 0
    # Diameter of g (BFS from every node is cheap at this size).
    for s in 0 ..< 500:
      var dist = newSeq[int](500)
      for d in dist.mitems: d = -1
      dist[s] = 0
      var frontier = @[s]
      while frontier.len > 0:
        var nxt: seq[int]
        for u in frontier:
          for v in g.neighbors(u):
            if dist[v] < 0:
              dist[v] = dist[u] + 1
              ecc = max(ecc, dist[v])
              nxt.add(v)
        frontier = nxt
    var maxAvgErr, meanRel = 0.0
    for v, c in exact.pairs:
      maxAvgErr = max(maxAvgErr, abs(1.0 / est[v] - 1.0 / c))
      meanRel += abs(est[v] - c) / c / 500.0
    check maxAvgErr <= eps * float(ecc)
    check meanRel < 0.03
    check approximateClosenessCentrality(g, 20, seed = 4) ==
          approximateClosenessCentrality(g, 20, seed = 4)

  test "edge cases and errors":
    var empty = newGraph[int]()
    check approximateClosenessCentrality(empty, 0).len == 0
    var single = newGraph[int]()
    single.addNode(1)
    check approximateClosenessCentrality(single, 1)[1] == 0.0
    let g = karateClubGraph()
    expect ValueError: discard approximateClosenessCentrality(g, 0)
    check eppsteinWangSampleSize(0, 0.1, 0.1) == 0
    expect ValueError: discard eppsteinWangSampleSize(10, 0.0, 0.1)
    expect ValueError: discard eppsteinWangSampleSize(10, 0.1, 1.0)

# =============================================================================
# Performance report
# =============================================================================

suite "performance report":
  test "approximate betweenness on a 20k-node BA graph":
    let g = barabasiAlbertGraph(20_000, 2, 42)
    let t0 = getMonoTime()
    let piv = approximateBetweennessCentrality(g, 100, seed = 1)
    let t1 = getMonoTime()
    let rk = riondatoKornaropoulosBetweenness(g, epsilon = 0.05, seed = 1)
    let t2 = getMonoTime()
    let cl = approximateClosenessCentrality(g, 50, seed = 1)
    let t3 = getMonoTime()
    echo "    20k BA: pivots k=100 ", (t1 - t0).inMilliseconds,
      " ms; RK eps=0.05 ", (t2 - t1).inMilliseconds, " ms; closeness k=50 ",
      (t3 - t2).inMilliseconds, " ms"
    var topPiv = newSeq[(float, int)]()
    for v, x in piv.pairs: topPiv.add((x, v))
    topPiv.sort(proc (a, b: (float, int)): int = cmp(b[0], a[0]))
    var bestRk = -1
    var bestVal = -1.0
    for v, x in rk.pairs:
      if x > bestVal:
        bestVal = x
        bestRk = v
    check bestRk in topPiv[0 ..< 10].mapIt(it[1])
    check cl.len == 20_000
