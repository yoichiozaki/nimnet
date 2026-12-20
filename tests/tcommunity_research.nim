## Research-grade community detection: Leiden, Infomap, asynchronous and fast
## label propagation, k-clique percolation.

import nimnet/[types, graph, digraph]
import nimnet/algorithms/[leiden, infomap, community]
import std/hashes

type OpaqueNode = object
  id: int

func hash(n: OpaqueNode): Hash = hash(n.id)
func `==`(a, b: OpaqueNode): bool = a.id == b.id

block importSmoke:
  var g = newGraph[OpaqueNode]()
  g.addEdge(OpaqueNode(id: 1), OpaqueNode(id: 2))
  g.addEdge(OpaqueNode(id: 2), OpaqueNode(id: 3))
  g.addEdge(OpaqueNode(id: 1), OpaqueNode(id: 3))
  g.addEdge(OpaqueNode(id: 3), OpaqueNode(id: 4))
  var dg = newDiGraph[OpaqueNode]()
  dg.addEdge(OpaqueNode(id: 1), OpaqueNode(id: 2))
  dg.addEdge(OpaqueNode(id: 2), OpaqueNode(id: 1))
  dg.addEdge(OpaqueNode(id: 2), OpaqueNode(id: 3))
  let lc = leidenCommunities(g, seed = 1)
  discard leidenCommunities(g, 0.5, 2, lqCPM, 3, 0.05)
  discard leidenQuality(g, lc)
  discard leidenQuality(g, lc, lqCPM, 0.5)
  let ld = leidenCommunities(dg, seed = 1, quality = lqCPM, resolution = 0.2)
  discard leidenQuality(dg, ld)
  discard leidenQuality(dg, ld, lqCPM, 0.2)
  let ic = infomapCommunities(g, seed = 1, trials = 2, fineTune = false)
  discard mapEquation(g, ic)
  let id = infomapCommunities(dg, seed = 1, teleportationProb = 0.2,
    recordedTeleportation = true)
  discard mapEquation(dg, id, 0.2, true)
  discard asynLpaCommunities(g, seed = 1)
  discard asynLpaCommunities(g, seed = 1, weighted = false)
  discard fastLabelPropagationCommunities(g, seed = 1)
  discard fastLabelPropagationCommunities(dg, seed = 1, weighted = false)
  discard kCliqueCommunities(g, 3)

import std/[unittest, tables, sets, random, math, algorithm, sequtils]
import nimnet/algorithms/louvain
import nimnet/generators/small

# ---------------------------------------------------------------------------
# Helpers (independent of the code under test)
# ---------------------------------------------------------------------------

proc canon(comms: seq[HashSet[int]]): seq[seq[int]] =
  for c in comms:
    var s: seq[int]
    for x in c:
      s.add(x)
    s.sort()
    result.add(s)
  result.sort(proc (a, b: seq[int]): int =
    for i in 0 ..< min(a.len, b.len):
      if a[i] != b[i]:
        return cmp(a[i], b[i])
    cmp(a.len, b.len))

proc isPartitionOf[G](g: G, comms: seq[HashSet[int]]): bool =
  var seen = initHashSet[int]()
  for c in comms:
    if c.len == 0:
      return false
    for x in c:
      if x in seen or not g.hasNode(x):
        return false
      seen.incl(x)
  seen.len == g.numberOfNodes()

proc inducesConnected(g: Graph[int], c: HashSet[int]): bool =
  var seen = initHashSet[int]()
  var stack: seq[int]
  for x in c:
    stack.add(x)
    seen.incl(x)
    break
  while stack.len > 0:
    let v = stack.pop()
    for u in g.neighbors(v):
      if u in c and u notin seen:
        seen.incl(u)
        stack.add(u)
  seen.len == c.len

proc inducesWeaklyConnected(g: DiGraph[int], c: HashSet[int]): bool =
  var seen = initHashSet[int]()
  var stack: seq[int]
  for x in c:
    stack.add(x)
    seen.incl(x)
    break
  while stack.len > 0:
    let v = stack.pop()
    for u in g.successors(v):
      if u in c and u notin seen:
        seen.incl(u)
        stack.add(u)
    for u in g.predecessors(v):
      if u in c and u notin seen:
        seen.incl(u)
        stack.add(u)
  seen.len == c.len

proc randomGraph(n: int, p: float, seed: int, weighted = false): Graph[int] =
  var r = initRand(seed)
  result = newGraph[int]()
  for i in 0 ..< n:
    result.addNode(i)
  for i in 0 ..< n:
    for j in i + 1 ..< n:
      if r.rand(1.0) < p:
        if weighted:
          result.addWeightedEdge(i, j, 0.1 + r.rand(3.0))
        else:
          result.addEdge(i, j)

proc randomDiGraph(n: int, p: float, seed: int, weighted = false): DiGraph[int] =
  var r = initRand(seed)
  result = newDiGraph[int]()
  for i in 0 ..< n:
    result.addNode(i)
  for i in 0 ..< n:
    for j in 0 ..< n:
      if i != j and r.rand(1.0) < p:
        if weighted:
          result.addWeightedEdge(i, j, 0.1 + r.rand(3.0))
        else:
          result.addEdge(i, j)

proc ringOfCliquesG(k, s: int): Graph[int] =
  result = newGraph[int]()
  for c in 0 ..< k:
    for i in 0 ..< s:
      for j in i + 1 ..< s:
        result.addEdge(c * s + i, c * s + j)
    result.addEdge(c * s, ((c + 1) mod k) * s + 1)

proc cliqueBlocks(k, s: int): seq[seq[int]] =
  for c in 0 ..< k:
    var b: seq[int]
    for i in 0 ..< s:
      b.add(c * s + i)
    result.add(b)

proc plantedG(groups, size: int, pIn, pOut: float, seed: int): Graph[int] =
  var r = initRand(seed)
  result = newGraph[int]()
  let n = groups * size
  for i in 0 ..< n:
    result.addNode(i)
  for i in 0 ..< n:
    for j in i + 1 ..< n:
      let p = if i div size == j div size: pIn else: pOut
      if r.rand(1.0) < p:
        result.addEdge(i, j)

proc entropyBits(ps: seq[float]): float =
  var s = 0.0
  for p in ps:
    s += p
  for p in ps:
    if p > 0.0:
      result -= (p / s) * log2(p / s)

proc refMapEquation(g: Graph[int], comms: seq[HashSet[int]]): float =
  ## PNAS 2008 form ``q H(Q) + sum_i p_i_circ H(P^i)`` (self-loops once).
  var strength = initTable[int, float]()
  var total = 0.0
  for u in g.nodes:
    var s = 0.0
    for v, attr in g.adj[u]:
      s += attr.weight
    strength[u] = s
    total += s
  var q: seq[float]
  for c in comms:
    var ex = 0.0
    for u in c:
      for v, attr in g.adj[u]:
        if v notin c:
          ex += attr.weight / total
    q.add(ex)
  var qt = 0.0
  for x in q:
    qt += x
  if qt > 0.0:
    result = qt * entropyBits(q)
  for i, c in comms:
    var ps = @[q[i]]
    var pc = q[i]
    for u in c:
      ps.add(strength[u] / total)
      pc += strength[u] / total
    result += pc * entropyBits(ps)

proc labelIsMaximal[G](g: G, comms: seq[HashSet[int]], weighted: bool): bool =
  ## Stopping condition of label propagation: every non-isolated node's
  ## community has maximal (weighted) frequency among its neighbours.
  var label = initTable[int, int]()
  for i, c in comms:
    for x in c:
      label[x] = i
  for v in g.nodes:
    var freq = initTable[int, float]()
    var any = false
    when G is DiGraph[int]:
      for u, attr in g.adj[v]:
        freq.mgetOrPut(label[u], 0.0) += (if weighted: attr.weight else: 1.0)
        any = true
      for u, attr in g.pred[v]:
        freq.mgetOrPut(label[u], 0.0) += (if weighted: attr.weight else: 1.0)
        any = true
    else:
      for u, attr in g.adj[v]:
        freq.mgetOrPut(label[u], 0.0) += (if weighted: attr.weight else: 1.0)
        any = true
    if not any:
      continue
    var best = 0.0
    for _, f in freq:
      best = max(best, f)
    if freq.getOrDefault(label[v], -1.0) < best * (1.0 - 1e-9):
      return false
  true

proc bruteForceBest(g: Graph[int], quality: LeidenQuality,
    resolution: float): float =
  ## Best quality over all set partitions (restricted growth strings).
  let nodes = g.nodeSeq()
  let n = nodes.len
  var a = newSeq[int](n)
  result = -Inf
  while true:
    var k = 0
    for x in a:
      k = max(k, x + 1)
    var comms = newSeq[HashSet[int]](k)
    for i in 0 ..< k:
      comms[i] = initHashSet[int]()
    for i in 0 ..< n:
      comms[a[i]].incl(nodes[i])
    result = max(result, leidenQuality(g, comms, quality, resolution))
    var i = n - 1
    while i > 0:
      var mx = 0
      for j in 0 ..< i:
        mx = max(mx, a[j])
      if a[i] <= mx:
        inc a[i]
        for j in i + 1 ..< n:
          a[j] = 0
        break
      dec i
    if i == 0:
      break

proc isNodeOptimal(g: Graph[int], comms: seq[HashSet[int]],
    quality: LeidenQuality, resolution: float): bool =
  ## True when no single node move (to another or a new community)
  ## improves the quality.
  let base = leidenQuality(g, comms, quality, resolution)
  for v in g.nodes:
    var src = -1
    for i, c in comms:
      if v in c:
        src = i
    for t in 0 .. comms.len:
      if t == src:
        continue
      var moved = comms
      moved[src].excl(v)
      if t == comms.len:
        moved.add(toHashSet([v]))
      else:
        moved[t].incl(v)
      var cleaned: seq[HashSet[int]]
      for c in moved:
        if c.len > 0:
          cleaned.add(c)
      if leidenQuality(g, cleaned, quality, resolution) > base + 1e-10:
        return false
  true

proc bruteKClique(g: Graph[int], k: int): seq[seq[int]] =
  ## k-clique percolation from all k-cliques (combinations) and union-find.
  let nodes = g.nodeSeq().sorted()
  var cliques: seq[seq[int]]
  var cur: seq[int]
  proc rec(start: int) =
    if cur.len == k:
      cliques.add(cur)
      return
    for i in start ..< nodes.len:
      var ok = true
      for x in cur:
        if not g.hasEdge(x, nodes[i]) or x == nodes[i]:
          ok = false
          break
      if ok:
        cur.add(nodes[i])
        rec(i + 1)
        discard cur.pop()
  rec(0)
  var parent = newSeq[int](cliques.len)
  for i in 0 ..< parent.len:
    parent[i] = i
  proc find(x: int): int =
    var r = x
    while parent[r] != r:
      r = parent[r]
    r
  for i in 0 ..< cliques.len:
    for j in i + 1 ..< cliques.len:
      var shared = 0
      for x in cliques[i]:
        if x in cliques[j]:
          inc shared
      if shared >= k - 1:
        parent[find(i)] = find(j)
  var groups = initTable[int, HashSet[int]]()
  for i in 0 ..< cliques.len:
    let r = find(i)
    if r notin groups:
      groups[r] = initHashSet[int]()
    for x in cliques[i]:
      groups[r].incl(x)
  var comms: seq[HashSet[int]]
  for _, s in groups:
    comms.add(s)
  canon(comms)

proc allNodes[G](g: G): HashSet[int] =
  result = initHashSet[int]()
  for v in g.nodes:
    result.incl(v)

proc singletonsOf[G](g: G): seq[HashSet[int]] =
  for v in g.nodes:
    result.add(toHashSet([v]))

# Weighted graph with self-loops used for oracle constants.
proc oracleW(): Graph[int] =
  result = newGraph[int]()
  for (u, v, w) in [(0, 1, 2.0), (1, 2, 1.5), (0, 2, 0.5), (2, 3, 0.25),
      (3, 4, 3.0), (4, 5, 1.0), (3, 5, 2.0), (5, 5, 1.5), (1, 1, 0.75)]:
    result.addWeightedEdge(u, v, w)

proc oracleD(dangling: bool): DiGraph[int] =
  result = newDiGraph[int]()
  for (u, v, w) in [(0, 1, 1.0), (1, 2, 2.0), (2, 0, 1.0), (2, 3, 0.5),
      (3, 4, 1.0), (4, 5, 1.0), (5, 3, 3.0), (3, 3, 1.0), (5, 1, 0.5)]:
    result.addWeightedEdge(u, v, w)
  if dangling:
    result.addNode(6)

let halves = @[toHashSet([0, 1, 2]), toHashSet([3, 4, 5])]

# ---------------------------------------------------------------------------
# Leiden
# ---------------------------------------------------------------------------

suite "Leiden algorithm":
  test "Zachary karate club reaches (near-)optimal modularity":
    let g = karateClubGraph()
    var good = 0
    var best = 0.0
    for s in 1 .. 20:
      let c = leidenCommunities(g, seed = s)
      check isPartitionOf(g, c)
      let q = leidenQuality(g, c)
      best = max(best, q)
      if q >= 0.4188:
        inc good
    check good >= 16
    # Global optimum 0.4197896 (Brandes et al., IEEE TKDE 20, 2008).
    check abs(best - 0.41978961209730437) < 1e-9

  test "ring of cliques is recovered exactly":
    let g = ringOfCliquesG(8, 5)
    for s in 1 .. 5:
      let c = leidenCommunities(g, seed = s)
      check canon(c) == cliqueBlocks(8, 5)
      # networkx: modularity(ring_of_cliques(8, 5), cliques)
      check abs(leidenQuality(g, c) - 0.7840909090909091) < 1e-12
    # CPM has no resolution limit: 30 cliques stay separate.
    let big = ringOfCliquesG(30, 6)
    check canon(leidenCommunities(big, resolution = 0.5, seed = 3,
      quality = lqCPM)) == cliqueBlocks(30, 6)

  test "every community induces a connected subgraph":
    var checked = 0
    for gs in 1 .. 25:
      let g = randomGraph(40 + gs * 7, 3.0 / float(40 + gs * 7), gs,
        weighted = gs mod 2 == 0)
      for s in 1 .. 2:
        for (q, res) in [(lqModularity, 1.0), (lqModularity, 0.3),
            (lqModularity, 3.0), (lqCPM, 0.05), (lqCPM, 0.4)]:
          let c = leidenCommunities(g, resolution = res, seed = s, quality = q)
          check isPartitionOf(g, c)
          for x in c:
            check inducesConnected(g, x)
            inc checked
    # A sparse random graph on which (this library's) Louvain can return a
    # disconnected community for some seeds.
    var r = initRand(64)
    let n = 100 + r.rand(900)
    let deg = 2.0 + r.rand(3.0)
    var g = newGraph[int]()
    for i in 0 ..< n:
      g.addNode(i)
    for i in 0 ..< n:
      for j in i + 1 ..< n:
        if r.rand(1.0) < deg / float(n):
          g.addEdge(i, j)
    for s in 1 .. 10:
      for x in leidenCommunities(g, seed = s):
        check inducesConnected(g, x)
    check checked > 0

  test "directed communities are weakly connected":
    for gs in 1 .. 10:
      let g = randomDiGraph(60, 0.03, 100 + gs, weighted = gs mod 2 == 1)
      for (q, res) in [(lqModularity, 1.0), (lqCPM, 0.1)]:
        let c = leidenCommunities(g, resolution = res, seed = gs, quality = q)
        check isPartitionOf(g, c)
        for x in c:
          check inducesWeaklyConnected(g, x)

  test "CPM resolution extremes":
    var g = randomGraph(60, 0.04, 7)
    g.addEdge(100, 101)
    g.addNode(102)
    let high = leidenCommunities(g, resolution = 1.5, seed = 1, quality = lqCPM)
    check high.len == g.numberOfNodes()
    let low = leidenCommunities(g, resolution = 1e-6, seed = 1, quality = lqCPM)
    # Tiny gamma: communities are exactly the connected components.
    var comps: seq[HashSet[int]]
    var seen = initHashSet[int]()
    for v in g.nodes:
      if v in seen:
        continue
      var comp = toHashSet([v])
      var stack = @[v]
      while stack.len > 0:
        let x = stack.pop()
        for y in g.neighbors(x):
          if y notin comp:
            comp.incl(y)
            stack.add(y)
      for x in comp:
        seen.incl(x)
      comps.add(comp)
    check canon(low) == canon(comps)

  test "CPM node weights":
    var g = newGraph[int]()
    g.addEdgesFrom([(0, 1), (1, 2), (0, 2)])
    check leidenCommunities(g, resolution = 0.5, seed = 1,
      quality = lqCPM).len == 1
    let nw = {0: 10.0}.toTable
    let c = leidenCommunities(g, resolution = 0.5, seed = 1, quality = lqCPM,
      nodeWeights = nw)
    check canon(c) == @[@[0], @[1, 2]]
    # sum_C [L_C - gamma * binom(N_C, 2)] with N_C the summed node weight
    # (leidenalg convention): (0 - 0.5 * 45) + (1 - 0.5 * 1) = -22.0
    check abs(leidenQuality(g, c, lqCPM, 0.5, nw) + 22.0) < 1e-12

  test "edge weights drive the partition":
    var g = newGraph[int]()
    for i in 0 ..< 8:
      for j in i + 1 ..< 8:
        g.addWeightedEdge(i, j, if (i < 4) == (j < 4): 5.0 else: 1.0)
    for s in 1 .. 5:
      check canon(leidenCommunities(g, seed = s)) ==
        @[@[0, 1, 2, 3], @[4, 5, 6, 7]]
    var u = newGraph[int]()
    for i in 0 ..< 8:
      for j in i + 1 ..< 8:
        u.addEdge(i, j)
    check leidenCommunities(u, seed = 1).len == 1

  test "deterministic for a fixed seed":
    let g = randomGraph(150, 0.04, 11, weighted = true)
    let dg = randomDiGraph(80, 0.05, 12)
    for s in [1, 7, 12345]:
      check leidenCommunities(g, seed = s) == leidenCommunities(g, seed = s)
      check leidenCommunities(g, seed = s, quality = lqCPM, resolution = 0.2) ==
        leidenCommunities(g, seed = s, quality = lqCPM, resolution = 0.2)
      check leidenCommunities(dg, seed = s) == leidenCommunities(dg, seed = s)

  test "node-optimal and near the brute-force optimum on small graphs":
    # Leiden is a heuristic: it guarantees node optimality after a stable
    # iteration, not the global optimum (e.g. graph 504 has a local optimum
    # that networkx Louvain also returns).
    var exact = 0
    for gs in 1 .. 8:
      let g = randomGraph(8, 0.4, 500 + gs, weighted = gs mod 2 == 0)
      for (q, res) in [(lqModularity, 1.0), (lqCPM, 0.3)]:
        let opt = bruteForceBest(g, q, res)
        var best = -Inf
        for s in 1 .. 5:
          let c = leidenCommunities(g, resolution = res, seed = s, quality = q)
          check isNodeOptimal(g, c, q, res)
          best = max(best, leidenQuality(g, c, q, res))
        check best <= opt + 1e-9
        check best >= opt - 0.01 * abs(opt) - 1e-9
        if best >= opt - 1e-9:
          inc exact
    check exact >= 14

  test "never worse than Louvain on planted partitions":
    for gs in 1 .. 6:
      let g = plantedG(6, 30, 0.25, 0.02 + 0.01 * float(gs), 900 + gs)
      for s in 1 .. 3:
        let ql = leidenQuality(g, leidenCommunities(g, seed = s))
        let qv = leidenQuality(g, louvainCommunities(g, seed = s))
        check ql >= qv - 2e-3

  test "nIterations and backward-compatible positional call":
    let g = ringOfCliquesG(6, 4)
    check leidenCommunities(g, nIterations = 0, seed = 1).len == 24
    let one = leidenCommunities(g, nIterations = 1, seed = 1)
    check isPartitionOf(g, one)
    for x in one:
      check inducesConnected(g, x)
    check canon(leidenCommunities(g, 1.0, 42)) == cliqueBlocks(6, 4)

  test "directed modularity separates two directed cycles":
    var g = newDiGraph[int]()
    for c in 0 ..< 2:
      for i in 0 ..< 5:
        g.addEdge(c * 5 + i, c * 5 + (i + 1) mod 5)
        g.addEdge(c * 5 + (i + 1) mod 5, c * 5 + i)
    g.addEdge(0, 5)
    check canon(leidenCommunities(g, seed = 1)) ==
      @[@[0, 1, 2, 3, 4], @[5, 6, 7, 8, 9]]

  test "leidenQuality matches networkx modularity":
    # import networkx as nx; from networkx.algorithms.community import modularity
    # W = nx.Graph(); W.add_weighted_edges_from([(0,1,2.0),(1,2,1.5),(0,2,0.5),
    #   (2,3,0.25),(3,4,3.0),(4,5,1.0),(3,5,2.0),(5,5,1.5),(1,1,0.75)])
    # modularity(W, [{0,1,2},{3,4,5}], weight="weight", resolution=r)
    let w = oracleW()
    check abs(leidenQuality(w, halves) - 0.4557999999999999) < 1e-12
    check abs(leidenQuality(w, halves, resolution = 0.5) - 0.7179) < 1e-12
    check abs(leidenQuality(w, halves, resolution = 2.0) +
      0.06840000000000013) < 1e-12
    # D = nx.DiGraph(); D.add_weighted_edges_from([(0,1,1.0),(1,2,2.0),
    #   (2,0,1.0),(2,3,0.5),(3,4,1.0),(4,5,1.0),(5,3,3.0),(3,3,1.0),(5,1,0.5)])
    # modularity(D, [{0,1,2},{3,4,5}], weight="weight", resolution=r)
    let d = oracleD(false)
    check abs(leidenQuality(d, halves) - 0.39256198347107435) < 1e-12
    check abs(leidenQuality(d, halves, resolution = 0.7) -
      0.5475206611570247) < 1e-12
    # Unweighted graphs agree with community.modularity.
    let k = karateClubGraph()
    let c = leidenCommunities(k, seed = 3)
    check abs(leidenQuality(k, c) - modularity(k, c)) < 1e-12
    # CPM by hand: internal weight incl. self-loops L = 4.75 + 7.5,
    # N_C = 3 each, penalty gamma * binom(3, 2) per community.
    check abs(leidenQuality(w, halves, lqCPM, 0.5) -
      (4.75 + 7.5 - 2 * 0.5 * 3.0)) < 1e-12
    check abs(leidenQuality(d, halves, lqCPM, 0.5) -
      (4.0 + 6.0 - 2 * 0.5 * 6.0)) < 1e-12

  test "edge cases and errors":
    check leidenCommunities(newGraph[int]()).len == 0
    check leidenCommunities(newDiGraph[int]()).len == 0
    var single = newGraph[int]()
    single.addNode(5)
    check canon(leidenCommunities(single, seed = 1)) == @[@[5]]
    var noEdges = newGraph[int]()
    for i in 0 ..< 4:
      noEdges.addNode(i)
    check leidenCommunities(noEdges, seed = 1).len == 4
    check leidenQuality(noEdges, singletonsOf(noEdges)) == 0.0
    var loops = newGraph[int]()
    loops.addEdge(1, 1)
    loops.addEdge(2, 2)
    check leidenCommunities(loops, seed = 1).len == 2
    let g = ringOfCliquesG(3, 3)
    expect ValueError:
      discard leidenCommunities(g, resolution = -1.0)
    expect ValueError:
      discard leidenCommunities(g, resolution = NaN)
    expect ValueError:
      discard leidenCommunities(g, theta = 0.0)
    expect ValueError:
      discard leidenCommunities(g, nodeWeights = {0: 2.0}.toTable)
    expect NodeNotFound:
      discard leidenCommunities(g, quality = lqCPM,
        nodeWeights = {99: 2.0}.toTable)
    expect ValueError:
      discard leidenCommunities(g, quality = lqCPM,
        nodeWeights = {0: -2.0}.toTable)
    var neg = newGraph[int]()
    neg.addWeightedEdge(0, 1, -1.0)
    expect ValueError:
      discard leidenCommunities(neg)
    expect ValueError:
      discard leidenQuality(g, @[toHashSet([0, 1])])
    expect ValueError:
      discard leidenQuality(g, @[allNodes(g), toHashSet([0])])

# ---------------------------------------------------------------------------
# Infomap
# ---------------------------------------------------------------------------

suite "Infomap and the map equation":
  test "directed partition scores reject missing, repeated and foreign nodes":
    var g = newDiGraph[int]()
    g.addEdge(0, 1)
    for partition in [@[toHashSet([0])],
                      @[toHashSet([0, 1]), toHashSet([0])],
                      @[toHashSet([0, 1, 2])]]:
      expect ValueError:
        discard mapEquation(g, partition)
      expect ValueError:
        discard leidenQuality(g, partition)
    let oneModule = @[toHashSet([0, 1])]
    let padded = @[initHashSet[int](), toHashSet([0, 1])]
    check mapEquation(g, padded) == mapEquation(g, oneModule)
    check leidenQuality(g, padded) == leidenQuality(g, oneModule)

  test "directed networks without arcs encode only recorded teleportation":
    var g = newDiGraph[int]()
    let empty = newSeq[HashSet[int]]()
    check mapEquation(g, empty) == 0.0
    g.addNodesFrom([0, 1, 2, 3])
    let partition = @[toHashSet([0, 1, 2, 3])]
    check mapEquation(g, partition) == 0.0
    check abs(mapEquation(g, partition, recordedTeleportation = true) - 2.0) < 1e-12
    check leidenQuality(g, partition) == 0.0
    for weight in [Inf, NaN, -1.0]:
      g.addWeightedEdge(0, 1, weight)
      expect ValueError:
        discard mapEquation(g, partition)
      expect ValueError:
        discard leidenQuality(g, partition)

  test "one module codes the stationary distribution":
    for gs in 1 .. 6:
      var g = randomGraph(30, 0.15, 40 + gs, weighted = true)
      g.addWeightedEdge(3, 3, 2.0)
      var strength: seq[float]
      for u in g.nodes:
        var s = 0.0
        for v, attr in g.adj[u]:
          s += attr.weight
        strength.add(s)
      check abs(mapEquation(g, @[allNodes(g)]) - entropyBits(strength)) < 1e-9

  test "hand-computed and reference values":
    # Two triangles joined by an edge: independent PNAS formula in Python,
    # q H(Q) + sum_i p_i H(P^i) with p = degree / 2m.
    var t = newGraph[int]()
    t.addEdgesFrom([(0, 1), (1, 2), (0, 2), (3, 4), (4, 5), (3, 5), (2, 3)])
    check abs(mapEquation(t, halves) - 2.3207303568337903) < 1e-12
    check abs(mapEquation(t, @[allNodes(t)]) - 2.556656707462823) < 1e-12
    check abs(mapEquation(t, singletonsOf(t)) - 4.556656707462822) < 1e-12
    let w = oracleW()
    check abs(mapEquation(w, halves) - 1.7299874724842987) < 1e-12
    check abs(mapEquation(w, @[allNodes(w)]) - 2.523917825172039) < 1e-12
    for gs in 1 .. 10:
      let g = randomGraph(25, 0.2, 70 + gs, weighted = true)
      var r = initRand(gs)
      var comms = newSeq[HashSet[int]](4)
      for i in 0 ..< 4:
        comms[i] = initHashSet[int]()
      for v in g.nodes:
        comms[r.rand(3)].incl(v)
      var nonEmpty: seq[HashSet[int]]
      for c in comms:
        if c.len > 0:
          nonEmpty.add(c)
      check abs(mapEquation(g, nonEmpty) - refMapEquation(g, nonEmpty)) < 1e-9

  test "directed map equation matches PageRank-based oracle":
    # Python: pr = nx.pagerank(D, alpha=1-tau, weight="weight", tol=1e-15);
    # recorded: q_i = tau (n - n_i)/n sum p + (1-tau) link exit (dangling
    # nodes teleport with probability 1); unrecorded: link flow
    # pr_u w/w_u normalised, node flow = incoming link flow,
    # L = plogp(sum enter) - sum plogp(enter) - sum plogp(exit)
    #     + sum plogp(exit + p_i) - sum plogp(p_a).
    let d = oracleD(false)
    let d2 = oracleD(true)
    let halves2 = halves & @[toHashSet([6])]
    check abs(mapEquation(d, halves) - 1.920343724291273) < 1e-9
    check abs(mapEquation(d, @[allNodes(d)]) - 2.442780401335307) < 1e-9
    check abs(mapEquation(d, halves, 0.3) - 1.939052464076847) < 1e-9
    check abs(mapEquation(d, @[allNodes(d)], 0.3) - 2.476990851222753) < 1e-9
    check abs(mapEquation(d, halves, 0.15, true) - 2.2481886533754047) < 1e-9
    check abs(mapEquation(d, @[allNodes(d)], 0.15, true) -
      2.480729803797976) < 1e-9
    check abs(mapEquation(d, halves, 0.3, true) - 2.5276220776689513) < 1e-9
    check abs(mapEquation(d, @[allNodes(d)], 0.3, true) -
      2.5301506694757547) < 1e-9
    check abs(mapEquation(d2, halves2) - 1.9203437242912746) < 1e-9
    check abs(mapEquation(d2, halves2, 0.15, true) - 2.37083464469397) < 1e-9
    check abs(mapEquation(d2, @[allNodes(d2)], 0.15, true) -
      2.5856512328235617) < 1e-9
    check abs(mapEquation(d2, halves2, 0.3, true) - 2.72859251146872) < 1e-9
    check abs(mapEquation(d2, @[allNodes(d2)], 0.3, true) -
      2.685862731910563) < 1e-9

  test "recovers ring of cliques and planted partitions":
    let g = ringOfCliquesG(8, 5)
    for s in 1 .. 3:
      let c = infomapCommunities(g, seed = s)
      check canon(c) == cliqueBlocks(8, 5)
      check mapEquation(g, c) < mapEquation(g, @[allNodes(g)])
    let p = plantedG(4, 25, 0.5, 0.01, 31)
    check canon(infomapCommunities(p, seed = 2)) == cliqueBlocks(4, 25)
    var dg = newDiGraph[int]()
    for c in 0 ..< 6:
      for i in 0 ..< 5:
        for j in 0 ..< 5:
          if i != j:
            dg.addEdge(c * 5 + i, c * 5 + j)
      dg.addEdge(c * 5, ((c + 1) mod 6) * 5 + 1)
    for rec in [false, true]:
      let c = infomapCommunities(dg, seed = 1, recordedTeleportation = rec)
      check canon(c) == cliqueBlocks(6, 5)
      check mapEquation(dg, c, recordedTeleportation = rec) <
        mapEquation(dg, @[allNodes(dg)], recordedTeleportation = rec)

  test "Zachary karate club codelength":
    # The reference Infomap software reports 3 modules, L = 4.311793 bits.
    let g = karateClubGraph()
    let c = infomapCommunities(g, seed = 1, trials = 3)
    check c.len == 3
    check abs(mapEquation(g, c) - 4.311793) < 1e-6

  test "trials, fine-tuning and determinism":
    let g = plantedG(5, 20, 0.3, 0.05, 77)
    let a = infomapCommunities(g, seed = 9, trials = 2)
    check a == infomapCommunities(g, seed = 9, trials = 2)
    check isPartitionOf(g, a)
    let noTune = infomapCommunities(g, seed = 9, fineTune = false)
    check isPartitionOf(g, noTune)
    let more = infomapCommunities(g, seed = 9, trials = 4)
    check mapEquation(g, more) <= mapEquation(g, infomapCommunities(g,
      seed = 9, trials = 1)) + 1e-12
    let dg = randomDiGraph(50, 0.08, 5, weighted = true)
    check infomapCommunities(dg, seed = 4) == infomapCommunities(dg, seed = 4)
    check isPartitionOf(dg, infomapCommunities(dg, seed = 4, trials = 2))

  test "isolated nodes, components and edge cases":
    var g = newGraph[int]()
    g.addEdgesFrom([(0, 1), (1, 2), (0, 2), (3, 4), (4, 5), (3, 5)])
    g.addNode(9)
    let c = infomapCommunities(g, seed = 1)
    check canon(c) == @[@[0, 1, 2], @[3, 4, 5], @[9]]
    check infomapCommunities(newGraph[int]()).len == 0
    check infomapCommunities(newDiGraph[int]()).len == 0
    var noEdges = newGraph[int]()
    noEdges.addNodesFrom([1, 2, 3])
    check infomapCommunities(noEdges, seed = 1).len == 3
    check mapEquation(noEdges, singletonsOf(noEdges)) == 0.0
    check mapEquation(newGraph[int](), newSeq[HashSet[int]]()) == 0.0
    var k4 = newGraph[int]()
    for i in 0 ..< 4:
      for j in i + 1 ..< 4:
        k4.addEdge(i, j)
    check infomapCommunities(k4, seed = 1).len == 1
    expect ValueError:
      discard infomapCommunities(g, trials = 0)
    expect ValueError:
      discard infomapCommunities(newDiGraph[int](), teleportationProb = 0.0)
    expect ValueError:
      discard mapEquation(oracleD(false), halves, 1.5)
    expect ValueError:
      discard mapEquation(g, halves)
    var neg = newGraph[int]()
    neg.addWeightedEdge(0, 1, -2.0)
    expect ValueError:
      discard infomapCommunities(neg)

# ---------------------------------------------------------------------------
# Label propagation variants
# ---------------------------------------------------------------------------

suite "Asynchronous and fast label propagation":
  test "disjoint cliques are recovered":
    var g = newGraph[int]()
    for c in 0 ..< 5:
      for i in 0 ..< 5:
        for j in i + 1 ..< 5:
          g.addEdge(c * 5 + i, c * 5 + j)
    g.addNode(99)
    let expected = cliqueBlocks(5, 5) & @[@[99]]
    for s in 1 .. 5:
      check canon(asynLpaCommunities(g, seed = s)) == expected
      check canon(fastLabelPropagationCommunities(g, seed = s)) == expected
    # Directed K4 tournaments: in- and out-neighbours both count, and a
    # single label is the only stable state (a plain 4-cycle would also
    # admit two tied pairs).
    var dg = newDiGraph[int]()
    for c in 0 ..< 3:
      for i in 0 ..< 4:
        for j in i + 1 ..< 4:
          dg.addEdge(c * 4 + i, c * 4 + j)
    for s in 1 .. 5:
      check canon(fastLabelPropagationCommunities(dg, seed = s)) ==
        cliqueBlocks(3, 4)

  test "valid partitions satisfying the label propagation condition":
    for gs in 1 .. 15:
      let weighted = gs mod 2 == 0
      let g = randomGraph(80, 0.05, 200 + gs, weighted = weighted)
      let a = asynLpaCommunities(g, seed = gs, weighted = weighted)
      check isPartitionOf(g, a)
      check labelIsMaximal(g, a, weighted)
      let f = fastLabelPropagationCommunities(g, seed = gs, weighted = weighted)
      check isPartitionOf(g, f)
      check labelIsMaximal(g, f, weighted)
      let dg = randomDiGraph(60, 0.04, 300 + gs, weighted = weighted)
      let fd = fastLabelPropagationCommunities(dg, seed = gs, weighted = weighted)
      check isPartitionOf(dg, fd)
      check labelIsMaximal(dg, fd, weighted)

  test "deterministic per seed":
    let g = randomGraph(120, 0.04, 17, weighted = true)
    let dg = randomDiGraph(80, 0.05, 18)
    for s in [3, 99]:
      check asynLpaCommunities(g, seed = s) == asynLpaCommunities(g, seed = s)
      check fastLabelPropagationCommunities(g, seed = s) ==
        fastLabelPropagationCommunities(g, seed = s)
      check fastLabelPropagationCommunities(dg, seed = s) ==
        fastLabelPropagationCommunities(dg, seed = s)

  test "weights decide ties and edge cases":
    # Node 0 sees one heavy neighbour labelled like 3 and two light ones.
    var g = newGraph[int]()
    g.addWeightedEdge(0, 1, 1.0)
    g.addWeightedEdge(0, 2, 1.0)
    g.addWeightedEdge(0, 3, 5.0)
    g.addWeightedEdge(3, 4, 5.0)
    g.addWeightedEdge(1, 2, 0.1)
    for s in 1 .. 5:
      let c = asynLpaCommunities(g, seed = s)
      check labelIsMaximal(g, c, true)
      check fastLabelPropagationCommunities(g, seed = s).len >= 1
    check asynLpaCommunities(newGraph[int]()).len == 0
    check fastLabelPropagationCommunities(newGraph[int]()).len == 0
    check fastLabelPropagationCommunities(newDiGraph[int]()).len == 0
    var loops = newGraph[int]()
    loops.addEdge(1, 1)
    loops.addNode(2)
    check asynLpaCommunities(loops, seed = 1).len == 2
    check fastLabelPropagationCommunities(loops, seed = 1).len == 2
    var neg = newGraph[int]()
    neg.addWeightedEdge(0, 1, -1.0)
    expect ValueError:
      discard asynLpaCommunities(neg)
    expect ValueError:
      discard fastLabelPropagationCommunities(neg)
    check asynLpaCommunities(neg, seed = 1, weighted = false).len == 1

# ---------------------------------------------------------------------------
# k-clique percolation
# ---------------------------------------------------------------------------

suite "k-clique communities":
  test "Zachary karate club matches networkx":
    # sorted(sorted(c) for c in k_clique_communities(nx.karate_club_graph(), k))
    let g = karateClubGraph()
    check canon(kCliqueCommunities(g, 2)) == @[toSeq(0 .. 33)]
    check canon(kCliqueCommunities(g, 3)) == @[
      @[0, 1, 2, 3, 7, 8, 12, 13, 14, 15, 17, 18, 19, 20, 21, 22, 23, 26, 27,
        28, 29, 30, 31, 32, 33],
      @[0, 4, 5, 6, 10, 16], @[24, 25, 31]]
    check canon(kCliqueCommunities(g, 4)) == @[@[0, 1, 2, 3, 7, 13],
      @[8, 30, 32, 33], @[23, 29, 32, 33]]
    check canon(kCliqueCommunities(g, 5)) == @[@[0, 1, 2, 3, 7, 13]]
    check kCliqueCommunities(g, 6).len == 0

  test "custom graph with self-loop matches networkx":
    # C = nx.Graph(); C.add_edges_from([(0,1),(0,2),(0,3),(1,2),(1,3),(2,3),
    #   (2,4),(3,4),(2,5),(3,5),(4,5),(4,6),(5,6),(4,7),(5,7),(6,7),(3,6),
    #   (7,8),(8,9),(7,9),(9,9),(10,11)])
    var g = newGraph[int]()
    g.addEdgesFrom([(0, 1), (0, 2), (0, 3), (1, 2), (1, 3), (2, 3), (2, 4),
      (3, 4), (2, 5), (3, 5), (4, 5), (4, 6), (5, 6), (4, 7), (5, 7), (6, 7),
      (3, 6), (7, 8), (8, 9), (7, 9), (9, 9), (10, 11)])
    check canon(kCliqueCommunities(g, 2)) ==
      @[@[0, 1, 2, 3, 4, 5, 6, 7, 8, 9], @[10, 11]]
    check canon(kCliqueCommunities(g, 3)) ==
      @[@[0, 1, 2, 3, 4, 5, 6, 7], @[7, 8, 9]]
    check canon(kCliqueCommunities(g, 4)) ==
      @[@[0, 1, 2, 3], @[2, 3, 4, 5, 6, 7]]

  test "overlapping communities":
    var g = newGraph[int]()
    g.addEdgesFrom([(0, 1), (1, 2), (0, 2), (2, 3), (3, 4), (2, 4)])
    check canon(kCliqueCommunities(g, 3)) == @[@[0, 1, 2], @[2, 3, 4]]

  test "randomised cross-validation against brute-force percolation":
    for gs in 1 .. 20:
      let g = randomGraph(12, 0.45, 600 + gs)
      for k in 2 .. 5:
        check canon(kCliqueCommunities(g, k)) == bruteKClique(g, k)

  test "edge cases and errors":
    check kCliqueCommunities(newGraph[int](), 3).len == 0
    var g = newGraph[int]()
    g.addEdge(0, 1)
    g.addNode(2)
    check canon(kCliqueCommunities(g, 2)) == @[@[0, 1]]
    check kCliqueCommunities(g, 3).len == 0
    expect ValueError:
      discard kCliqueCommunities(g, 1)
