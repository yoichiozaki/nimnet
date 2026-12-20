## Sampling-based approximations of betweenness and closeness centrality.
##
## - ``approximateBetweennessCentrality`` — Brandes & Pich pivot sampling
##   (``k`` random sources or explicit pivots), with NetworkX 3.6
##   ``betweenness_centrality(k=...)`` scaling. ``k = V`` is exact Brandes.
## - ``riondatoKornaropoulosBetweenness`` — uniform shortest-path sampling
##   with an ``(epsilon, delta)`` guarantee from the VC-dimension bound.
## - ``approximateClosenessCentrality`` — Eppstein & Wang pivot sampling.
##
## Shortest paths are hop counts with ``weighted = false`` (BFS) and sums of
## ``EdgeAttr.weight`` with ``weighted = true`` (Dijkstra; weights must be
## finite and positive, otherwise ``ValueError``). Self-loops never lie on a
## shortest path and are ignored. Nodes are indexed in ``g.nodes`` order, so
## results are deterministic for a given graph construction and ``seed``.

import std/[tables, random, heapqueue, math, bitops]
import ../types
import ../graph
import ../digraph

type
  SpCsr = object
    directed: bool
    off, nbr: seq[int]
    wt: seq[float]
    inOff, inNbr: seq[int]   # incoming arcs (directed graphs only)
    inWt: seq[float]

  SpWork = object
    dist, sigma, delta: seq[float]
    order: seq[int]          # nodes in nondecreasing distance order
    touched: seq[int]
    settled: seq[bool]
    heap: HeapQueue[(float, int)]

# =============================================================================
# Internal CSR and single-source shortest paths
# =============================================================================

proc buildRows[N](adj: Table[N, Table[N, EdgeAttr]], index: Table[N, int],
                  nodes: seq[N], weighted: bool, off, nbr: var seq[int],
                  wt: var seq[float]) =
  let n = nodes.len
  off = newSeq[int](n + 1)
  for i in 0 ..< n:
    for u, a in adj[nodes[i]].pairs:
      let j = index[u]
      if j == i:
        continue
      var w = 1.0
      if weighted:
        w = a.weight
        if not (w > 0.0) or w == Inf:
          raise newException(ValueError,
            "weighted shortest paths need finite positive edge weights")
      nbr.add(j)
      wt.add(w)
    off[i + 1] = nbr.len

proc indexNodes[N](adj: Table[N, Table[N, EdgeAttr]], nodes: var seq[N],
                   index: var Table[N, int]) =
  nodes = newSeqOfCap[N](adj.len)
  index = initTable[N, int](adj.len)
  for v in adj.keys:
    index[v] = nodes.len
    nodes.add(v)

proc toSpCsr[N](g: Graph[N], weighted: bool, nodes: var seq[N],
                index: var Table[N, int]): SpCsr =
  indexNodes(g.adj, nodes, index)
  result.directed = false
  buildRows(g.adj, index, nodes, weighted, result.off, result.nbr, result.wt)

proc toSpCsr[N](g: DiGraph[N], weighted: bool, nodes: var seq[N],
                index: var Table[N, int]): SpCsr =
  indexNodes(g.adj, nodes, index)
  result.directed = true
  buildRows(g.adj, index, nodes, weighted, result.off, result.nbr, result.wt)
  buildRows(g.pred, index, nodes, weighted, result.inOff, result.inNbr,
            result.inWt)

template forInArcs(c: SpCsr, x: int, v, wv, body: untyped) =
  if c.directed:
    for e in c.inOff[x] ..< c.inOff[x + 1]:
      let v = c.inNbr[e]
      let wv = c.inWt[e]
      body
  else:
    for e in c.off[x] ..< c.off[x + 1]:
      let v = c.nbr[e]
      let wv = c.wt[e]
      body

proc initWork(n: int): SpWork =
  result.dist = newSeq[float](n)
  for d in result.dist.mitems:
    d = Inf
  result.sigma = newSeq[float](n)
  result.delta = newSeq[float](n)
  result.settled = newSeq[bool](n)
  result.heap = initHeapQueue[(float, int)]()

proc resetWork(w: var SpWork) =
  for v in w.touched:
    w.dist[v] = Inf
    w.sigma[v] = 0.0
    w.delta[v] = 0.0
    w.settled[v] = false
  w.touched.setLen(0)
  w.order.setLen(0)
  w.heap.clear()

proc sssp(c: SpCsr, w: var SpWork, s: int, weighted: bool, target = -1) =
  ## Shortest-path DAG from ``s`` with path counts ``sigma``. With
  ## ``target >= 0`` the search stops once ``dist``/``sigma`` of ``target``
  ## and of all nodes closer than it are final.
  w.resetWork()
  w.dist[s] = 0.0
  w.sigma[s] = 1.0
  w.touched.add(s)
  if not weighted:
    w.order.add(s)
    var head = 0
    while head < w.order.len:
      let v = w.order[head]
      if target >= 0 and w.dist[v] >= w.dist[target]:
        break
      inc head
      let dv = w.dist[v] + 1.0
      for e in c.off[v] ..< c.off[v + 1]:
        let x = c.nbr[e]
        if w.dist[x] == Inf:
          w.dist[x] = dv
          w.order.add(x)
          w.touched.add(x)
        if w.dist[x] == dv:
          w.sigma[x] += w.sigma[v]
  else:
    w.heap.push((0.0, s))
    while w.heap.len > 0:
      let (d, v) = w.heap.pop()
      if w.settled[v] or d > w.dist[v]:
        continue
      w.settled[v] = true
      w.order.add(v)
      if v == target:
        break
      for e in c.off[v] ..< c.off[v + 1]:
        let x = c.nbr[e]
        let nd = d + c.wt[e]
        if nd < w.dist[x]:
          if w.dist[x] == Inf:
            w.touched.add(x)
          w.dist[x] = nd
          w.sigma[x] = w.sigma[v]
          w.heap.push((nd, x))
        elif nd == w.dist[x]:
          w.sigma[x] += w.sigma[v]

proc isPredecessor(w: SpWork, v, x: int, wv: float, weighted: bool): bool {.inline.} =
  if weighted: w.dist[v] + wv == w.dist[x]
  else: w.dist[v] + 1.0 == w.dist[x]

proc accumulate(c: SpCsr, w: var SpWork, s: int, weighted: bool,
                bc: var seq[float]) =
  ## Brandes dependency accumulation over the DAG of the last full ``sssp``.
  for i in countdown(w.order.high, 0):
    let x = w.order[i]
    let coeff = (1.0 + w.delta[x]) / w.sigma[x]
    if weighted:
      forInArcs(c, x, v, wv):
        if w.dist[v] + wv == w.dist[x]:
          w.delta[v] += w.sigma[v] * coeff
    else:
      let dPrev = w.dist[x] - 1.0
      let (lo, hi) = if c.directed: (c.inOff[x], c.inOff[x + 1])
                     else: (c.off[x], c.off[x + 1])
      for e in lo ..< hi:
        let v = if c.directed: c.inNbr[e] else: c.nbr[e]
        if w.dist[v] == dPrev:
          w.delta[v] += w.sigma[v] * coeff
    if x != s:
      bc[x] += w.delta[x]

proc toTable[N](nodes: seq[N], values: seq[float]): Table[N, float] =
  result = initTable[N, float](nodes.len)
  for i, v in nodes:
    result[v] = values[i]

# =============================================================================
# Brandes & Pich pivot sampling
# =============================================================================

proc pivotBetweenness[N](c: SpCsr, nodes: seq[N], sources: seq[int],
                         normalized, weighted: bool): Table[N, float] =
  let n = nodes.len
  let k = sources.len
  var bc = newSeq[float](n)
  var isSource = newSeq[bool](n)
  var w = initWork(n)
  for s in sources:
    isSource[s] = true
    sssp(c, w, s, weighted)
    accumulate(c, w, s, weighted, bc)
  # NetworkX 3.6 ``_rescale`` with endpoints=False.
  let nn = n - 1
  if nn >= 2:
    let corr = if c.directed: 1.0 else: 2.0
    if k == n:
      let scale = if normalized: 1.0 / (float(nn) * float(nn - 1))
                  else: 1.0 / corr
      for x in bc.mitems:
        x *= scale
    else:
      let kf = float(k)
      var sSrc, sNon: float
      if normalized:
        sSrc = if k > 1: 1.0 / ((kf - 1.0) * float(nn - 1)) else: NaN
        sNon = 1.0 / (kf * float(nn - 1))
      else:
        sSrc = if k > 1: float(nn) / ((kf - 1.0) * corr) else: NaN
        sNon = float(nn) / (kf * corr)
      for i in 0 ..< n:
        bc[i] *= (if isSource[i]: sSrc else: sNon)
  toTable(nodes, bc)

proc samplePivots[N](g: Graph[N] | DiGraph[N], k: int, normalized: bool,
                     seed: int64, weighted: bool): Table[N, float] =
  var nodes: seq[N]
  var index: Table[N, int]
  let c = toSpCsr(g, weighted, nodes, index)
  let n = nodes.len
  if k < 0 or k > n or (n > 0 and k == 0):
    raise newException(ValueError, "k must satisfy 1 <= k <= number of nodes")
  var perm = newSeq[int](n)
  for i in 0 ..< n:
    perm[i] = i
  if k < n:
    var r = initRand(seed)
    for i in 0 ..< k:
      swap(perm[i], perm[r.rand(i .. n - 1)])
    perm.setLen(k)
  pivotBetweenness(c, nodes, perm, normalized, weighted)

proc explicitPivots[N](g: Graph[N] | DiGraph[N], pivots: openArray[N],
                       normalized, weighted: bool): Table[N, float] =
  var nodes: seq[N]
  var index: Table[N, int]
  let c = toSpCsr(g, weighted, nodes, index)
  if nodes.len > 0 and pivots.len == 0:
    raise newException(ValueError, "at least one pivot is required")
  var seen = newSeq[bool](nodes.len)
  var sources = newSeqOfCap[int](pivots.len)
  for p in pivots:
    if not index.hasKey(p):
      raise newException(NodeNotFound, "pivot node not found in graph")
    let i = index[p]
    if seen[i]:
      raise newException(ValueError, "pivots must be distinct")
    seen[i] = true
    sources.add(i)
  pivotBetweenness(c, nodes, sources, normalized, weighted)

proc approximateBetweennessCentrality*[N](g: Graph[N], k: int,
    normalized: bool = true, seed: int64 = 0,
    weighted: bool = false): Table[N, float] =
  ## Betweenness estimated from ``k`` pivot sources drawn uniformly without
  ## replacement (Brandes & Pich): Brandes' dependency accumulation runs from
  ## each pivot and the sums are extrapolated exactly like NetworkX 3.6
  ## ``betweenness_centrality(G, k=k, normalized=..., endpoints=False)``,
  ## which is unbiased: pivots are scaled by ``1/((k-1)(V-2))`` and other
  ## nodes by ``1/(k(V-2))`` (normalized), or by ``(V-1)/((k-1)c)`` and
  ## ``(V-1)/(k c)`` with ``c = 2`` for undirected graphs (unnormalized).
  ## ``k = V`` gives exact Brandes betweenness (equal to
  ## ``betweennessCentrality`` when unweighted). With ``k = 1`` the pivot has
  ## no estimate and is ``NaN`` (as in NetworkX). Graphs with fewer than three
  ## nodes return zeros.
  ##
  ## Complexity: ``O(k (V + E))`` time unweighted, ``O(k (V + E) log V)``
  ## weighted; ``O(V + E)`` memory. Raises ``ValueError`` unless
  ## ``1 <= k <= V`` (an empty graph accepts ``k = 0`` and returns an empty
  ## table) or for invalid weights.
  ##
  ## References: U. Brandes, C. Pich, "Centrality estimation in large
  ## networks", Int. J. Bifurcation and Chaos 17(7), 2007; U. Brandes,
  ## "A faster algorithm for betweenness centrality", J. Math. Sociol. 2001.
  samplePivots(g, k, normalized, seed, weighted)

proc approximateBetweennessCentrality*[N](g: DiGraph[N], k: int,
    normalized: bool = true, seed: int64 = 0,
    weighted: bool = false): Table[N, float] =
  ## Directed overload of pivot-sampled betweenness (paths follow arc
  ## direction; unnormalized scaling uses ``c = 1``). Same complexity,
  ## exceptions and references (Brandes & Pich, IJBC 2007).
  samplePivots(g, k, normalized, seed, weighted)

proc approximateBetweennessCentrality*[N](g: Graph[N], pivots: openArray[N],
    normalized: bool = true, weighted: bool = false): Table[N, float] =
  ## Pivot-sampled betweenness with caller-chosen ``pivots`` (e.g. a
  ## degree-proportional strategy from Brandes & Pich), scaled as in the
  ## ``k``-overload with ``k = pivots.len`` and NetworkX's
  ## ``sampled_nodes = pivots``.
  ## Complexity: ``O(k (V + E))`` unweighted. Raises ``ValueError`` for an
  ## empty or duplicated pivot list (on a non-empty graph) and
  ## ``NodeNotFound`` for unknown pivots.
  ## Reference: Brandes & Pich, IJBC 2007.
  explicitPivots(g, pivots, normalized, weighted)

proc approximateBetweennessCentrality*[N](g: DiGraph[N], pivots: openArray[N],
    normalized: bool = true, weighted: bool = false): Table[N, float] =
  ## Directed overload of explicit-pivot betweenness. Same complexity,
  ## exceptions and reference (Brandes & Pich, IJBC 2007).
  explicitPivots(g, pivots, normalized, weighted)

# =============================================================================
# Riondato & Kornaropoulos shortest-path sampling
# =============================================================================

proc riondatoKornaropoulosSampleSize*(vertexDiameter: int, epsilon,
                                      delta: float, c: float = 0.5): int =
  ## Sample size ``r = ceil(c / epsilon^2 * (floor(log2(VD - 2)) + 1 +
  ## ln(1 / delta)))`` that guarantees, with probability at least
  ## ``1 - delta``, absolute error at most ``epsilon`` for every node's
  ## betweenness on the scale ``b(w) = sum_{s != t} sigma_st(w) / sigma_st /
  ## (V (V - 1))``. ``c ~= 0.5`` is the universal constant of the
  ## VC-dimension bound. Returns 0 when ``vertexDiameter < 3`` (no shortest
  ## path has an interior node).
  ##
  ## Complexity: O(1). Raises ``ValueError`` unless ``0 < epsilon < 1``,
  ## ``0 < delta < 1``, ``c > 0`` finite and ``vertexDiameter >= 0``.
  ##
  ## Reference: M. Riondato, E. M. Kornaropoulos, "Fast approximation of
  ## betweenness centrality through sampling", WSDM 2014 (Theorem 1).
  if not (epsilon > 0.0 and epsilon < 1.0):
    raise newException(ValueError, "epsilon must be in (0, 1)")
  if not (delta > 0.0 and delta < 1.0):
    raise newException(ValueError, "delta must be in (0, 1)")
  if not (c > 0.0) or c == Inf:
    raise newException(ValueError, "c must be finite and positive")
  if vertexDiameter < 0:
    raise newException(ValueError, "vertexDiameter must be nonnegative")
  if vertexDiameter < 3:
    return 0
  let lg = float(fastLog2(vertexDiameter - 2))
  int(ceil(c / (epsilon * epsilon) * (lg + 1.0 + ln(1.0 / delta))))

proc vertexDiameterBound(c: SpCsr, n: int, weighted: bool): int =
  ## Upper bound on the number of nodes of any shortest path. Unweighted
  ## undirected: per component, ``min(|C|, e1 + e2 + 1)`` with ``e1 >= e2``
  ## the two largest BFS distances from a root (a 2-approximation).
  ## Otherwise the largest weakly connected component size.
  var seen = newSeq[bool](n)
  var dist = newSeq[int](n)
  var queue = newSeqOfCap[int](n)
  for root in 0 ..< n:
    if seen[root]:
      continue
    seen[root] = true
    dist[root] = 0
    queue.setLen(0)
    queue.add(root)
    var head = 0
    var e1, e2 = 0
    while head < queue.len:
      let v = queue[head]
      inc head
      if v != root:
        if dist[v] >= e1:
          e2 = e1
          e1 = dist[v]
        elif dist[v] > e2:
          e2 = dist[v]
      for e in c.off[v] ..< c.off[v + 1]:
        let x = c.nbr[e]
        if not seen[x]:
          seen[x] = true
          dist[x] = dist[v] + 1
          queue.add(x)
      if c.directed:
        for e in c.inOff[v] ..< c.inOff[v + 1]:
          let x = c.inNbr[e]
          if not seen[x]:
            seen[x] = true
            dist[x] = dist[v] + 1
            queue.add(x)
    var bound = queue.len
    if not c.directed and not weighted:
      bound = min(bound, e1 + e2 + 1)
    result = max(result, bound)

proc rkImpl[N](g: Graph[N] | DiGraph[N], epsilon, delta: float,
               normalized: bool, seed: int64, weighted: bool,
               vertexDiameter: int, c: float): Table[N, float] =
  discard riondatoKornaropoulosSampleSize(3, epsilon, delta, c)
  if vertexDiameter < 0:
    raise newException(ValueError, "vertexDiameter must be nonnegative")
  var nodes: seq[N]
  var index: Table[N, int]
  let csr = toSpCsr(g, weighted, nodes, index)
  let n = nodes.len
  var counts = newSeq[float](n)
  if n >= 3:
    let vd = if vertexDiameter > 0: vertexDiameter
             else: vertexDiameterBound(csr, n, weighted)
    let r = riondatoKornaropoulosSampleSize(vd, epsilon, delta, c)
    if r > 0:
      var rng = initRand(seed)
      var w = initWork(n)
      for _ in 0 ..< r:
        let u = rng.rand(n - 1)
        var v = rng.rand(n - 2)
        if v >= u:
          inc v
        sssp(csr, w, u, weighted, v)
        if w.dist[v] == Inf:
          continue
        var cur = v
        while true:
          # Pick predecessor z with probability sigma[z] / sigma[cur].
          let pick = rng.rand(w.sigma[cur])
          var acc = 0.0
          var chosen = -1
          var last = -1
          forInArcs(csr, cur, z, wz):
            if chosen < 0 and isPredecessor(w, z, cur, wz, weighted):
              acc += w.sigma[z]
              last = z
              if pick < acc:
                chosen = z
          if chosen < 0:
            chosen = last
          if chosen == u:
            break
          counts[chosen] += 1.0
          cur = chosen
      let nf = float(n)
      let scale =
        if normalized: nf / (nf - 2.0)
        elif csr.directed: nf * (nf - 1.0)
        else: nf * (nf - 1.0) / 2.0
      for x in counts.mitems:
        x = x / float(r) * scale
  toTable(nodes, counts)

proc riondatoKornaropoulosBetweenness*[N](g: Graph[N],
    epsilon: float = 0.01, delta: float = 0.1, normalized: bool = true,
    seed: int64 = 0, weighted: bool = false, vertexDiameter: int = 0,
    c: float = 0.5): Table[N, float] =
  ## Betweenness estimated by sampling ``r`` uniform shortest paths
  ## (Riondato & Kornaropoulos): draw an ordered pair ``u != v`` uniformly,
  ## run BFS/Dijkstra from ``u`` (stopping once ``v`` is final), walk back
  ## from ``v`` choosing each predecessor ``z`` with probability
  ## ``sigma_uz / sigma_u(cur)`` and add ``1/r`` to every interior node.
  ## ``r = riondatoKornaropoulosSampleSize(VD, epsilon, delta, c)`` where
  ## ``VD`` is ``vertexDiameter`` if positive, otherwise an upper bound on
  ## the vertex diameter: ``min(|C|, e1 + e2 + 1)`` from one BFS per
  ## component for unweighted undirected graphs (2-approximation), else the
  ## largest connected component size.
  ##
  ## With probability ``>= 1 - delta`` every estimate is within ``epsilon``
  ## of the exact value on the RK scale ``b = sum_{s != t} sigma_st(w) /
  ## sigma_st / (V (V - 1))``. Returned values use NetworkX scaling:
  ## normalized ``= b * V / (V - 2)`` (so the error bound becomes
  ## ``epsilon * V / (V - 2)``) and unnormalized ``= b * V (V - 1) / 2``.
  ## Graphs with fewer than three nodes return zeros.
  ##
  ## Complexity: ``O(r (V + E))`` worst case (``log V`` factor weighted),
  ## independent of ``V`` in the number of samples; ``O(V + E)`` memory.
  ## Raises ``ValueError`` for invalid ``epsilon``/``delta``/``c``,
  ## negative ``vertexDiameter`` or invalid weights.
  ##
  ## Reference: M. Riondato, E. M. Kornaropoulos, "Fast approximation of
  ## betweenness centrality through sampling", WSDM 2014 (Algorithm 1).
  rkImpl(g, epsilon, delta, normalized, seed, weighted, vertexDiameter, c)

proc riondatoKornaropoulosBetweenness*[N](g: DiGraph[N],
    epsilon: float = 0.01, delta: float = 0.1, normalized: bool = true,
    seed: int64 = 0, weighted: bool = false, vertexDiameter: int = 0,
    c: float = 0.5): Table[N, float] =
  ## Directed overload of Riondato-Kornaropoulos betweenness. ``VD`` defaults
  ## to the largest weakly connected component size and unnormalized values
  ## are ``b * V (V - 1)``. Same guarantee, complexity, exceptions and
  ## reference (Riondato & Kornaropoulos, WSDM 2014).
  rkImpl(g, epsilon, delta, normalized, seed, weighted, vertexDiameter, c)

# =============================================================================
# Eppstein & Wang closeness sampling
# =============================================================================

proc eppsteinWangSampleSize*(n: int, epsilon, delta: float): int =
  ## Number of pivots ``k = ceil(ln(2 n / delta) / (2 epsilon^2))`` such that,
  ## with probability ``>= 1 - delta``, every estimated average distance
  ## ``1 / closeness`` is within ``epsilon * Delta`` of the truth (``Delta``
  ## = diameter of the component), by Hoeffding's inequality and a union
  ## bound. Returns 0 for ``n <= 0``.
  ##
  ## Complexity: O(1). Raises ``ValueError`` unless ``epsilon > 0`` and
  ## ``0 < delta < 1``.
  ##
  ## Reference: D. Eppstein, J. Wang, "Fast approximation of centrality",
  ## J. Graph Algorithms Appl. 8(1), 2004 (SODA 2001).
  if not (epsilon > 0.0) or epsilon == Inf:
    raise newException(ValueError, "epsilon must be finite and positive")
  if not (delta > 0.0 and delta < 1.0):
    raise newException(ValueError, "delta must be in (0, 1)")
  if n <= 0:
    return 0
  int(ceil(ln(2.0 * float(n) / delta) / (2.0 * epsilon * epsilon)))

proc approximateClosenessCentrality*[N](g: Graph[N], k: int,
    seed: int64 = 0, weighted: bool = false): Table[N, float] =
  ## Closeness estimated from ``k`` pivots per connected component
  ## (Eppstein & Wang). One BFS/Dijkstra per pivot accumulates
  ## ``S(v) = sum_p d(p, v)``. Pivots get their exact closeness
  ## ``(|C| - 1) / sum_u d(p, u)``; other nodes get ``k / S(v)``, the
  ## reciprocal of their mean distance to pivots drawn uniformly from the
  ## rest of the component. Components with at most ``k`` nodes are exact, so
  ## ``k >=`` largest component size reproduces ``closenessCentrality``
  ## (unweighted). Isolated nodes get 0. Use ``eppsteinWangSampleSize`` to
  ## pick ``k`` for an additive ``epsilon * diameter`` average-distance bound.
  ##
  ## Complexity: ``O(k (V + E))`` unweighted, ``O(k (V + E) log V)``
  ## weighted; ``O(V + E)`` memory. Raises ``ValueError`` for ``k < 1`` on
  ## a non-empty graph, or invalid weights.
  ##
  ## Reference: D. Eppstein, J. Wang, "Fast approximation of centrality",
  ## J. Graph Algorithms Appl. 8(1), 2004 (SODA 2001).
  var nodes: seq[N]
  var index: Table[N, int]
  let c = toSpCsr(g, weighted, nodes, index)
  let n = nodes.len
  if n > 0 and k < 1:
    raise newException(ValueError, "k must be at least 1")
  var closeness = newSeq[float](n)
  var sums = newSeq[float](n)
  var pivotTotal = newSeq[float](n)
  var isPivot = newSeq[bool](n)
  var compOf = newSeq[bool](n)
  var comp = newSeqOfCap[int](n)
  var rng = initRand(seed)
  var w = initWork(n)
  for root in 0 ..< n:
    if compOf[root]:
      continue
    comp.setLen(0)
    comp.add(root)
    compOf[root] = true
    var head = 0
    while head < comp.len:
      let v = comp[head]
      inc head
      for e in c.off[v] ..< c.off[v + 1]:
        let x = c.nbr[e]
        if not compOf[x]:
          compOf[x] = true
          comp.add(x)
    let nc = comp.len
    if nc == 1:
      continue
    var pivots = comp
    if nc > k:
      for i in 0 ..< k:
        swap(pivots[i], pivots[rng.rand(i .. nc - 1)])
      pivots.setLen(k)
    for p in pivots:
      isPivot[p] = true
      sssp(c, w, p, weighted)
      var total = 0.0
      for x in w.order:
        sums[x] += w.dist[x]
        total += w.dist[x]
      pivotTotal[p] = total
    let kc = float(pivots.len)
    for v in comp:
      if isPivot[v]:
        closeness[v] = float(nc - 1) / pivotTotal[v]
      elif sums[v] > 0.0:
        closeness[v] = kc / sums[v]
  toTable(nodes, closeness)
