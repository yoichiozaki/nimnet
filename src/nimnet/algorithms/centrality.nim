## Centrality measures for nimnet

import std/[tables, sets, deques, algorithm, math]
import ../types
import ../graph
import ../digraph

# =============================================================================
# Degree centrality
# =============================================================================

proc degreeCentrality*[N](g: Graph[N]): Table[N, float] =
  ## Compute degree centrality for all nodes.
  ## Normalized by (n - 1) where n is the number of nodes.
  let n = g.numberOfNodes()
  result = initTable[N, float]()
  if n <= 1:
    for node in g.nodes:
      result[node] = 0.0
    return
  let norm = 1.0 / float(n - 1)
  for node in g.nodes:
    result[node] = float(g.degree(node)) * norm

proc inDegreeCentrality*[N](g: DiGraph[N]): Table[N, float] =
  ## Compute in-degree centrality for a directed graph.
  ## Normalized by (n - 1).
  let n = g.numberOfNodes()
  result = initTable[N, float]()
  if n <= 1:
    for node in g.nodes:
      result[node] = 0.0
    return
  let norm = 1.0 / float(n - 1)
  for node in g.nodes:
    result[node] = float(g.inDegree(node)) * norm

proc outDegreeCentrality*[N](g: DiGraph[N]): Table[N, float] =
  ## Compute out-degree centrality for a directed graph.
  ## Normalized by (n - 1).
  let n = g.numberOfNodes()
  result = initTable[N, float]()
  if n <= 1:
    for node in g.nodes:
      result[node] = 0.0
    return
  let norm = 1.0 / float(n - 1)
  for node in g.nodes:
    result[node] = float(g.outDegree(node)) * norm

# =============================================================================
# Internal int-indexed CSR kernels
# =============================================================================
#
# The exact path-based and spectral centralities below run on flat arrays.
# Nodes are numbered in ``g.adj`` iteration order and every CSR row keeps the
# iteration order of its adjacency ``Table``, so sources, BFS queues,
# predecessor scans and floating-point sums all happen in the same order as
# in the original Table-based implementations: results are bit-for-bit
# identical (undirected ``harmonicCentrality`` sums per BFS level and agrees
# to rounding). Result tables are filled in node order, as before.

type
  CentralityCsr = object
    off, nbr: seq[int]

  BrandesWork = object
    dist: seq[int]            # -1 = not reached from the current source
    sigma, delta: seq[float]
    order: seq[int]           # BFS order; reversed it is the Brandes stack

proc indexNodes[N](adj: Table[N, Table[N, EdgeAttr]]): (seq[N], Table[N, int]) =
  var nodes = newSeqOfCap[N](adj.len)
  var index = initTable[N, int](adj.len)
  for v in tables.keys(adj):
    index[v] = nodes.len
    nodes.add(v)
  (nodes, index)

proc toCsr[N](adj: Table[N, Table[N, EdgeAttr]],
              index: Table[N, int]): CentralityCsr =
  ## Rows in ``adj`` iteration order; must use the order of ``indexNodes``.
  result.off = newSeqOfCap[int](adj.len + 1)
  result.off.add(0)
  var m = 0
  for row in tables.values(adj):
    m += row.len
  result.nbr = newSeqOfCap[int](m)
  for row in tables.values(adj):
    for u in tables.keys(row):
      result.nbr.add(index[u])
    result.off.add(result.nbr.len)

proc nodeTable[N](nodes: seq[N], values: seq[float]): Table[N, float] =
  result = initTable[N, float]()
  for i in 0 ..< nodes.len:
    result[nodes[i]] = values[i]

proc initBrandesWork(n: int): BrandesWork =
  result.dist = newSeq[int](n)
  for d in result.dist.mitems:
    d = -1
  result.sigma = newSeq[float](n)
  result.delta = newSeq[float](n)
  result.order = newSeqOfCap[int](n)

proc bfsFrom(c: CentralityCsr, w: var BrandesWork, s: int,
             countPaths: static bool) =
  ## BFS from ``s``; with ``countPaths`` also counts shortest paths
  ## (``sigma``). Clears the state of the previous source first.
  for v in w.order:
    w.dist[v] = -1
    w.sigma[v] = 0.0
    w.delta[v] = 0.0
  w.order.setLen(0)
  w.dist[s] = 0
  w.sigma[s] = 1.0
  w.order.add(s)
  var head = 0
  while head < w.order.len:
    let v = w.order[head]
    inc head
    let d1 = w.dist[v] + 1
    when countPaths:
      let sv = w.sigma[v]
    for e in c.off[v] ..< c.off[v + 1]:
      let x = c.nbr[e]
      if w.dist[x] < 0:
        w.dist[x] = d1
        w.order.add(x)
      when countPaths:
        if w.dist[x] == d1:
          w.sigma[x] += sv

proc accumulateBetweenness(inArcs: CentralityCsr, w: var BrandesWork,
                           bc: var seq[float]) =
  ## Brandes (2001) dependency accumulation for the last ``bfsFrom``;
  ## ``inArcs`` lists predecessors (the adjacency itself when undirected).
  for i in countdown(w.order.high, 1):
    let x = w.order[i]
    let dPrev = w.dist[x] - 1
    let sx = w.sigma[x]
    let tail = 1.0 + w.delta[x]
    for e in inArcs.off[x] ..< inArcs.off[x + 1]:
      let v = inArcs.nbr[e]
      if w.dist[v] == dPrev:
        w.delta[v] += (w.sigma[v] / sx) * tail
    bc[x] += w.delta[x]

proc accumulateDependencies(inArcs: CentralityCsr, w: var BrandesWork,
                            weights: openArray[float], arcScores: var seq[float],
                            trackArcs: static bool) =
  ## Dependency accumulation in the ``sigma[v] * (weight + delta) / sigma``
  ## form shared by edge betweenness, load and percolation centrality;
  ## ``weights`` empty means weight 1 for every node.
  for i in countdown(w.order.high, 1):
    let x = w.order[i]
    let dPrev = w.dist[x] - 1
    let wx = if weights.len > 0: weights[x] else: 1.0
    let coeff = (wx + w.delta[x]) / w.sigma[x]
    for e in inArcs.off[x] ..< inArcs.off[x + 1]:
      let v = inArcs.nbr[e]
      if w.dist[v] == dPrev:
        let contrib = w.sigma[v] * coeff
        when trackArcs:
          arcScores[e] += contrib
        w.delta[v] += contrib

# =============================================================================
# Closeness centrality
# =============================================================================

proc closenessCentrality*[N](g: Graph[N]): Table[N, float] =
  ## Compute closeness centrality for all nodes:
  ## ``C(u) = r(u) / sum(d(u, v) for the r(u) nodes v reachable from u)``,
  ## i.e. NetworkX ``closeness_centrality(wf_improved=False)``: distances are
  ## taken within ``u``'s component without the Wasserman-Faust ``r/(n-1)``
  ## factor. Isolated nodes get 0. Self-loops and weights are ignored.
  ## O(V(V + E)) time with one BFS per node on int-indexed arrays,
  ## O(V + E) space. Reference: L. C. Freeman, "Centrality in social
  ## networks: conceptual clarification", Social Networks 1(3), 1979.
  let (nodes, index) = indexNodes(g.adj)
  let c = toCsr(g.adj, index)
  var w = initBrandesWork(nodes.len)
  result = initTable[N, float]()
  for s in 0 ..< nodes.len:
    bfsFrom(c, w, s, countPaths = false)
    let reachable = w.order.len - 1
    if reachable == 0:
      result[nodes[s]] = 0.0
    else:
      var totalDist = 0
      for i in 1 ..< w.order.len:
        totalDist += w.dist[w.order[i]]
      result[nodes[s]] = float(reachable) / float(totalDist)

# =============================================================================
# Betweenness centrality (Brandes' algorithm)
# =============================================================================

proc betweennessCentrality*[N](g: Graph[N], normalized: bool = true): Table[N, float] =
  ## Compute betweenness centrality for all nodes using Brandes' algorithm
  ## (U. Brandes, "A faster algorithm for betweenness centrality", J. Math.
  ## Sociol. 25(2), 2001) with unweighted BFS; self-loops are ignored.
  ## ``normalized`` divides the sum over ordered pairs by ``(n-1)(n-2)``
  ## when ``n > 2`` (values unchanged for ``n <= 2``); otherwise each
  ## unordered pair is counted once (sum divided by 2), as in NetworkX with
  ## ``endpoints=False``. O(VE) time, O(V + E) space on int-indexed arrays.
  let (nodes, index) = indexNodes(g.adj)
  let n = nodes.len
  let c = toCsr(g.adj, index)
  var bc = newSeq[float](n)
  var w = initBrandesWork(n)
  for s in 0 ..< n:
    bfsFrom(c, w, s, countPaths = true)
    accumulateBetweenness(c, w, bc)

  # Undirected: each pair (s,t) counted twice
  if normalized:
    if n > 2:
      let norm = 1.0 / (float(n - 1) * float(n - 2))
      for x in bc.mitems:
        x *= norm
  else:
    for x in bc.mitems:
      x /= 2.0
  nodeTable(nodes, bc)

# =============================================================================
# PageRank
# =============================================================================

func validatePageRankSettings(alpha: float, maxIter: int, tol: float) =
  if classify(alpha) in {fcNan, fcInf, fcNegInf} or alpha < 0.0 or alpha > 1.0:
    raise newException(ValueError, "PageRank alpha must be finite and between 0 and 1")
  if maxIter < 0:
    raise newException(ValueError, "PageRank maxIter must be nonnegative")
  if classify(tol) in {fcNan, fcInf, fcNegInf} or tol < 0.0:
    raise newException(ValueError, "PageRank tol must be finite and nonnegative")

proc indexedPageRank[N](adj, incoming: Table[N, Table[N, EdgeAttr]],
    alpha: float, maxIter: int, tol: float): Table[N, float] =
  validatePageRankSettings(alpha, maxIter, tol)
  let n = adj.len
  if n == 0:
    return initTable[N, float]()

  # Build indexed structure with CSR layout
  var nodeList = newSeqOfCap[N](n)
  var nodeIdx = initTable[N, int](n)
  var outDeg = newSeq[int](n)
  var invOutDeg = newSeq[float](n)

  var idx = 0
  for node in tables.keys(adj):
    nodeList.add(node)
    nodeIdx[node] = idx
    outDeg[idx] = adj[node].len
    idx.inc

  # Build CSR predecessor adjacency
  var predOff = newSeq[int](n + 1)
  var totalPredEdges = 0
  for i in 0 ..< n:
    totalPredEdges += incoming[nodeList[i]].len
  var predNbr = newSeqOfCap[int](totalPredEdges)
  var off = 0
  for i in 0 ..< n:
    predOff[i] = off
    for p in tables.keys(incoming[nodeList[i]]):
      predNbr.add(nodeIdx[p])
      off.inc
  predOff[n] = off

  # Precompute inverse out-degree
  for i in 0 ..< n:
    invOutDeg[i] = if outDeg[i] > 0: 1.0 / float(outDeg[i]) else: 0.0

  # Power iteration with flat arrays
  let initVal = 1.0 / float(n)
  var rank = newSeq[float](n)
  var newRank = newSeq[float](n)
  for i in 0 ..< n:
    rank[i] = initVal

  for iter in 0 ..< maxIter:
    var danglingSum = 0.0
    for i in 0 ..< n:
      if outDeg[i] == 0:
        danglingSum += rank[i]

    let base = (1.0 - alpha + alpha * danglingSum) / float(n)
    for i in 0 ..< n:
      var r = base
      for k in predOff[i] ..< predOff[i + 1]:
        let j = predNbr[k]
        r += alpha * rank[j] * invOutDeg[j]
      newRank[i] = r

    var diff = 0.0
    for i in 0 ..< n:
      diff += abs(newRank[i] - rank[i])
    swap(rank, newRank)
    if diff < tol:
      break

  # Convert back to Table
  result = initTable[N, float](n)
  for i in 0 ..< n:
    result[nodeList[i]] = rank[i]

proc pageRank*[N](g: DiGraph[N], alpha: float = 0.85, maxIter: int = 100,
                   tol: float = 1.0e-6): Table[N, float] =
  ## Unweighted PageRank with uniform initialization and teleportation.
  ## Each outgoing neighbor, including a self-loop, receives an equal share;
  ## dangling nodes redistribute their probability uniformly. Weights are ignored.
  ## Stops when total L1 change is strictly less than ``tol``, or after
  ## ``maxIter`` iterations, returning the last iterate without a convergence
  ## exception. Zero iterations return the uniform initial ranks.
  ## Requires finite ``alpha`` in ``[0, 1]``, finite nonnegative ``tol``, and
  ## nonnegative ``maxIter``; invalid settings raise ``ValueError``.
  ## Empty graphs return an empty table. Uses O(V + E) working space and
  ## O((maxIter + 1)(V + E)) time with one reusable indexed adjacency.
  indexedPageRank(g.adj, g.pred, alpha, maxIter, tol)

proc pageRank*[N](g: Graph[N], alpha: float = 0.85, maxIter: int = 100,
                   tol: float = 1.0e-6): Table[N, float] =
  ## Unweighted PageRank treating ordinary edges as bidirectional.
  ## Normalizes by adjacency-row size: a self-loop is one transition, not two.
  ## Isolates redistribute their probability uniformly. Initial ranks and
  ## teleportation are uniform, and all edge weights are ignored.
  ## Uses the same total-L1 stopping rule, last-iterate-on-cap behavior,
  ## parameter validation, and complexity as the directed overload.
  indexedPageRank(g.adj, g.adj, alpha, maxIter, tol)

# =============================================================================
# HITS (Hyperlink-Induced Topic Search)
# =============================================================================

proc hits*[N](g: DiGraph[N], maxIter: int = 100,
              tol: float = 1.0e-8): (Table[N, float], Table[N, float]) =
  ## Compute HITS hubs and authorities for a directed graph by power
  ## iteration from all-ones vectors (Kleinberg, J. ACM 46(5), 1999).
  ## Each sweep sets ``auth(v) = sum hub(u) for u -> v``, then
  ## ``hub(u) = sum auth(v) for u -> v`` with the new authorities, and
  ## rescales both to sum 1 (NetworkX convention). Stops when the summed L1
  ## change of both vectors is below ``tol`` or after ``maxIter`` sweeps;
  ## ``maxIter = 0`` returns all ones. Returns ``(hubs, authorities)``.
  ## O(maxIter (V + E)) time on int-indexed CSR arrays.
  let n = g.numberOfNodes()
  if n == 0:
    return (initTable[N, float](), initTable[N, float]())

  let (nodes, index) = indexNodes(g.adj)
  let succ = toCsr(g.adj, index)
  let pred = toCsr(g.pred, index)
  var hubs = newSeq[float](n)
  var auths = newSeq[float](n)
  var newAuths = newSeq[float](n)
  var newHubs = newSeq[float](n)
  for i in 0 ..< n:
    hubs[i] = 1.0
    auths[i] = 1.0

  for _ in 0 ..< maxIter:
    # Authority update: auth(v) = sum(hub(u) for u -> v)
    for i in 0 ..< n:
      var a = 0.0
      for e in pred.off[i] ..< pred.off[i + 1]:
        a += hubs[pred.nbr[e]]
      newAuths[i] = a

    # Hub update: hub(u) = sum(auth(v) for u -> v)
    for i in 0 ..< n:
      var h = 0.0
      for e in succ.off[i] ..< succ.off[i + 1]:
        h += newAuths[succ.nbr[e]]
      newHubs[i] = h

    # Normalize by L1 norm (sum = 1) to match NetworkX convention
    var authNorm = 0.0
    var hubNorm = 0.0
    for i in 0 ..< n:
      authNorm += newAuths[i]
      hubNorm += newHubs[i]
    if authNorm > 0:
      for i in 0 ..< n:
        newAuths[i] /= authNorm
    if hubNorm > 0:
      for i in 0 ..< n:
        newHubs[i] /= hubNorm

    # Check convergence
    var diff = 0.0
    for i in 0 ..< n:
      diff += abs(newAuths[i] - auths[i])
      diff += abs(newHubs[i] - hubs[i])
    swap(auths, newAuths)
    swap(hubs, newHubs)
    if diff < tol:
      break

  result = (nodeTable(nodes, hubs), nodeTable(nodes, auths))

# =============================================================================
# Eigenvector centrality
# =============================================================================

proc eigenvectorCentrality*[N](g: Graph[N], maxIter: int = 100,
                                tol: float = 1.0e-6): Table[N, float] =
  ## Compute eigenvector centrality for an undirected graph via power
  ## iteration ``x <- A x`` from the uniform vector ``1/n``, rescaling to max
  ## 1 each step (a self-loop contributes ``x(v)`` once). Stops when the L1
  ## change is below ``tol`` or after ``maxIter`` steps; ``maxIter = 0``
  ## returns ``1/n`` everywhere. O(maxIter (V + E)) time on CSR arrays.
  ## Reference: P. Bonacich, "Factoring and weighting approaches to status
  ## scores and clique identification", J. Math. Sociol. 2(1), 1972.
  let n = g.numberOfNodes()
  if n == 0:
    return initTable[N, float]()

  let (nodes, index) = indexNodes(g.adj)
  let c = toCsr(g.adj, index)
  var vals = newSeq[float](n)
  var newVals = newSeq[float](n)
  for i in 0 ..< n:
    vals[i] = 1.0 / float(n)

  for _ in 0 ..< maxIter:
    for i in 0 ..< n:
      var s = 0.0
      for e in c.off[i] ..< c.off[i + 1]:
        s += vals[c.nbr[e]]
      newVals[i] = s

    # Normalize by max value
    var maxVal = 0.0
    for i in 0 ..< n:
      if abs(newVals[i]) > maxVal:
        maxVal = abs(newVals[i])
    if maxVal > 0:
      for i in 0 ..< n:
        newVals[i] /= maxVal

    # Check convergence
    var diff = 0.0
    for i in 0 ..< n:
      diff += abs(newVals[i] - vals[i])
    swap(vals, newVals)
    if diff < tol:
      break
  nodeTable(nodes, vals)

# =============================================================================
# Katz centrality
# =============================================================================

proc katzCentrality*[N](g: Graph[N], alpha: float = 0.1,
                         beta: float = 1.0,
                         maxIter: int = 1000,
                         tol: float = 1.0e-6): Table[N, float] =
  ## Compute Katz centrality for an undirected graph.
  ## ``C_katz(i) = alpha * sum(A_ij * C_katz(j)) + beta``, iterated from 0
  ## (Jacobi) until the L1 change is below ``tol`` or ``maxIter`` steps; no
  ## final normalization. O(maxIter (V + E)) time on CSR arrays.
  ## Reference: L. Katz, "A new status index derived from sociometric
  ## analysis", Psychometrika 18(1), 1953.
  let n = g.numberOfNodes()
  if n == 0:
    return initTable[N, float]()

  let (nodes, index) = indexNodes(g.adj)
  let c = toCsr(g.adj, index)
  var vals = newSeq[float](n)
  var newVals = newSeq[float](n)

  for _ in 0 ..< maxIter:
    for i in 0 ..< n:
      var s = beta
      for e in c.off[i] ..< c.off[i + 1]:
        s += alpha * vals[c.nbr[e]]
      newVals[i] = s

    var diff = 0.0
    for i in 0 ..< n:
      diff += abs(newVals[i] - vals[i])
    swap(vals, newVals)
    if diff < tol:
      break
  nodeTable(nodes, vals)

# =============================================================================
# Harmonic centrality
# =============================================================================

proc harmonicCentrality*[N](g: Graph[N]): Table[N, float] =
  ## Compute harmonic centrality for all nodes.
  ## H(u) = sum(1/d(u,v) for all reachable v != u) / (n-1)
  ## Handles disconnected graphs naturally (unreachable nodes contribute 0).
  ## O(V(V + E)) time with one BFS per node; the sum is taken per distance
  ## level as ``count(d) / d``. References: M. Marchiori & V. Latora,
  ## "Harmony in the small-world", Physica A 285, 2000; P. Boldi &
  ## S. Vigna, "Axioms for centrality", Internet Mathematics 10, 2014.
  let n = g.numberOfNodes()
  result = initTable[N, float]()
  if n <= 1:
    for node in g.nodes:
      result[node] = 0.0
    return
  let norm = 1.0 / float(n - 1)
  let (nodes, index) = indexNodes(g.adj)
  let c = toCsr(g.adj, index)
  var w = initBrandesWork(n)
  for s in 0 ..< n:
    bfsFrom(c, w, s, countPaths = false)
    var harmSum = 0.0
    var i = 1
    while i < w.order.len:
      let d = w.dist[w.order[i]]
      var j = i + 1
      while j < w.order.len and w.dist[w.order[j]] == d:
        inc j
      harmSum += float(j - i) / float(d)
      i = j
    result[nodes[s]] = harmSum * norm

proc harmonicCentrality*[N](g: DiGraph[N]): Table[N, float] =
  ## Compute harmonic centrality for all nodes in a directed graph.
  ## H(u) = sum(1/d(v,u) for all v that can reach u) / (n-1)
  ## O(V(V + E)) time: one forward BFS per source, accumulated per target.
  ## Reference: Boldi & Vigna, "Axioms for centrality", 2014.
  let n = g.numberOfNodes()
  result = initTable[N, float]()
  if n <= 1:
    for node in g.nodes:
      result[node] = 0.0
    return
  let norm = 1.0 / float(n - 1)
  let (nodes, index) = indexNodes(g.adj)
  let c = toCsr(g.adj, index)
  var acc = newSeq[float](n)
  var w = initBrandesWork(n)
  for s in 0 ..< n:
    bfsFrom(c, w, s, countPaths = false)
    for i in 1 ..< w.order.len:
      let t = w.order[i]
      acc[t] += 1.0 / float(w.dist[t])
  for x in acc.mitems:
    x *= norm
  result = nodeTable(nodes, acc)

# =============================================================================
# Edge Betweenness Centrality (#121)
# =============================================================================

proc edgeBetweennessCentrality*[N](g: Graph[N], normalized: bool = true): Table[(N, N), float] =
  ## Compute edge betweenness centrality for all edges.
  ## Uses Brandes' algorithm adapted for edges (unweighted BFS). Both
  ## orientations ``(u, v)`` and ``(v, u)`` are keys; ``(u, v)`` accumulates
  ## the shortest paths that traverse the edge from ``u`` to ``v`` (equal to
  ## the reverse direction up to rounding). ``normalized`` divides by
  ## ``n(n-1)`` when ``n > 1``; otherwise values are halved. Self-loops
  ## get 0. O(VE) time on int-indexed CSR arrays. References: Michelle
  ## Girvan and Mark Newman, "Community structure in social and biological
  ## networks", PNAS 99(12), 2002; Ulrik Brandes, "On variants of
  ## shortest-path betweenness centrality and their generic computation",
  ## Social Networks 30(2), 2008.
  result = initTable[(N, N), float]()
  for (u, v) in g.edges:
    result[(u, v)] = 0.0
    result[(v, u)] = 0.0
  let (nodes, index) = indexNodes(g.adj)
  let n = nodes.len
  let c = toCsr(g.adj, index)
  # arcScore[e] for arc e = (x -> v) in row x belongs to the key (v, x).
  var arcScore = newSeq[float](c.nbr.len)
  var w = initBrandesWork(n)
  for s in 0 ..< n:
    bfsFrom(c, w, s, countPaths = true)
    accumulateDependencies(c, w, [], arcScore, trackArcs = true)
  # Normalize: each edge counted from both endpoints
  let scale = if normalized and n > 1: 1.0 / float(n * (n - 1)) else: 0.5
  for x in 0 ..< n:
    for e in c.off[x] ..< c.off[x + 1]:
      result[(nodes[c.nbr[e]], nodes[x])] = arcScore[e] * scale

proc edgeBetweennessCentrality*[N](g: DiGraph[N], normalized: bool = true): Table[(N, N), float] =
  ## Compute edge betweenness centrality for a directed graph (unweighted
  ## Brandes). ``normalized`` divides by ``n(n-1)`` when ``n > 1``;
  ## otherwise raw pair counts are returned. O(VE) time on CSR arrays.
  ## References: Girvan & Newman, PNAS 2002; Brandes, Social Networks 2008.
  result = initTable[(N, N), float]()
  for (u, v) in g.edges:
    result[(u, v)] = 0.0
  let (nodes, index) = indexNodes(g.adj)
  let n = nodes.len
  let succ = toCsr(g.adj, index)
  let pred = toCsr(g.pred, index)
  # arcScore[e] for in-arc e = (v -> x) in pred row x belongs to (v, x).
  var arcScore = newSeq[float](pred.nbr.len)
  var w = initBrandesWork(n)
  for s in 0 ..< n:
    bfsFrom(succ, w, s, countPaths = true)
    accumulateDependencies(pred, w, [], arcScore, trackArcs = true)
  let scaled = normalized and n > 1
  let norm = if scaled: 1.0 / float(n * (n - 1)) else: 1.0
  for x in 0 ..< n:
    for e in pred.off[x] ..< pred.off[x + 1]:
      result[(nodes[pred.nbr[e]], nodes[x])] =
        if scaled: arcScore[e] * norm else: arcScore[e]

# =============================================================================
# Load Centrality (#121)
# =============================================================================

proc loadCentrality*[N](g: Graph[N], normalized: bool = true): Table[N, float] =
  ## Compute load centrality (Newman's variant of betweenness).
  ## Counts the fraction of shortest paths through each node; computed with
  ## the Brandes recursion over ordered source/target pairs, so it equals
  ## betweenness without the halving (it does not use Goh et al.'s
  ## equal-split-among-predecessors rule, so it can differ from NetworkX
  ## ``load_centrality`` on graphs with unequal predecessor path counts).
  ## ``normalized`` divides by ``(n-1)(n-2)`` when ``n > 2``. O(VE) time on
  ## int-indexed CSR arrays. References: K.-I. Goh, B. Kahng & D. Kim,
  ## "Universal behavior of load distribution in scale-free networks",
  ## Phys. Rev. Lett. 87, 2001; Brandes, Social Networks 30(2), 2008.
  let (nodes, index) = indexNodes(g.adj)
  let n = nodes.len
  let c = toCsr(g.adj, index)
  var load = newSeq[float](n)
  var unusedArcs: seq[float]
  var w = initBrandesWork(n)
  for s in 0 ..< n:
    bfsFrom(c, w, s, countPaths = true)
    accumulateDependencies(c, w, [], unusedArcs, trackArcs = false)
    for i in 1 ..< w.order.len:
      let x = w.order[i]
      load[x] += w.delta[x]
  if normalized and n > 2:
    let norm = 1.0 / float((n - 1) * (n - 2))
    for x in load.mitems:
      x *= norm
  nodeTable(nodes, load)

# =============================================================================
# Subgraph Centrality (#121)
# =============================================================================

proc subgraphCentrality*[N](g: Graph[N]): Table[N, float] =
  ## Compute subgraph centrality using walks of different lengths.
  ## SC(v) = sum_{k=0}^{infty} (A^k)_{vv} / k!
  ## Approximated using limited walk lengths.
  result = initTable[N, float]()
  let nodes = g.nodeSeq()
  let n = nodes.len
  if n == 0: return
  var nodeIdx = initTable[N, int]()
  for i, node in nodes:
    nodeIdx[node] = i
    result[node] = 1.0  # k=0 term
  # Build adjacency matrix and compute matrix powers
  var mat = newSeq[seq[float]](n)
  for i in 0 ..< n:
    mat[i] = newSeq[float](n)
  for (u, v) in g.edges:
    let ui = nodeIdx[u]
    let vi = nodeIdx[v]
    mat[ui][vi] = 1.0
    mat[vi][ui] = 1.0
  # Compute A^k / k! iteratively
  var power = newSeq[seq[float]](n)  # A^k
  for i in 0 ..< n:
    power[i] = newSeq[float](n)
    power[i][i] = 1.0  # A^0 = I
  var factorial = 1.0
  let maxK = min(n, 20)  # limit iterations
  for k in 1 .. maxK:
    factorial *= float(k)
    # power = power * mat
    var newPower = newSeq[seq[float]](n)
    for i in 0 ..< n:
      newPower[i] = newSeq[float](n)
      for j in 0 ..< n:
        for l in 0 ..< n:
          newPower[i][j] += power[i][l] * mat[l][j]
    power = newPower
    for i in 0 ..< n:
      result[nodes[i]] += power[i][i] / factorial

# =============================================================================
# Dispersion (#121)
# =============================================================================

proc dispersion*[N](g: Graph[N], u, v: N): float =
  ## Compute the dispersion between two nodes u and v.
  ## Dispersion measures how much u's neighbors are connected to each
  ## other only through u and v.
  var uNeighbors = initHashSet[N]()
  for n in g.neighbors(u):
    uNeighbors.incl(n)
  var vNeighbors = initHashSet[N]()
  for n in g.neighbors(v):
    vNeighbors.incl(n)
  # Common neighbors of both u and v (excluding u and v themselves)
  var common = initHashSet[N]()
  for n in uNeighbors:
    if n in vNeighbors and n != u and n != v:
      common.incl(n)
  if common.len == 0:
    return 0.0
  var disp = 0.0
  let commonSeq = common.toSeq()
  for i in 0 ..< commonSeq.len:
    for j in i + 1 ..< commonSeq.len:
      let s = commonSeq[i]
      let t = commonSeq[j]
      # Check if s and t are NOT connected through paths
      # that don't go through u or v
      if not g.hasEdge(s, t):
        var hasCommonNeighborOutside = false
        for ns in g.neighbors(s):
          if ns != u and ns != v and ns notin common and g.hasEdge(ns, t):
            hasCommonNeighborOutside = true
            break
        if not hasCommonNeighborOutside:
          disp += 1.0
  result = disp

# =============================================================================
# VoteRank (#121)
# =============================================================================

proc voteRank*[N](g: Graph[N], k: int = 0): seq[N] =
  ## Select influential nodes using the VoteRank algorithm.
  ## Returns up to k nodes (0 = all possible).
  let n = g.numberOfNodes()
  if n == 0: return @[]
  let maxK = if k <= 0: n else: min(k, n)
  var votingAbility = initTable[N, float]()
  for node in g.nodes:
    votingAbility[node] = 1.0
  let avgDeg = if n > 1: float(2 * g.numberOfEdges()) / float(n)
               else: 0.0
  let dampFactor = if avgDeg > 0.0: 1.0 / avgDeg else: 0.0
  for _ in 0 ..< maxK:
    # Count votes
    var scores = initTable[N, float]()
    for node in g.nodes:
      if votingAbility[node] <= 0.0: continue
      scores[node] = 0.0
    for node in g.nodes:
      if votingAbility[node] <= 0.0: continue
      for nbr in g.neighbors(node):
        if nbr in scores:
          scores[nbr] += votingAbility[node]
    if scores.len == 0: break
    # Find node with highest score
    var bestNode: N
    var bestScore = -1.0
    var found = false
    for node, score in scores:
      if score > bestScore:
        bestScore = score
        bestNode = node
        found = true
    if not found or bestScore <= 0.0: break
    result.add(bestNode)
    # Remove winner's voting ability and reduce neighbors' ability
    votingAbility[bestNode] = 0.0
    for nbr in g.neighbors(bestNode):
      votingAbility[nbr] = max(0.0, votingAbility[nbr] - dampFactor)

# =============================================================================
# Laplacian Centrality (#121)
# =============================================================================

proc laplacianCentrality*[N](g: Graph[N], normalized: bool = true): Table[N, float] =
  ## Compute Laplacian centrality for all nodes.
  ## Based on the drop in Laplacian energy when a node is removed.
  ## LC(v) = (deg(v))^2 + deg(v) + 2 * sum(deg(u) for u in neighbors(v))
  result = initTable[N, float]()
  let n = g.numberOfNodes()
  if n == 0: return
  var totalEnergy = 0.0
  for node in g.nodes:
    let d = float(g.degree(node))
    totalEnergy += d * d
  for node in g.nodes:
    let d = float(g.degree(node))
    var sumNeighDeg = 0.0
    for nbr in g.neighbors(node):
      sumNeighDeg += float(g.degree(nbr))
    let lc = d * d + d + 2.0 * sumNeighDeg
    if normalized and totalEnergy > 0.0:
      result[node] = lc / totalEnergy
    else:
      result[node] = lc

# =============================================================================
# Reaching Centrality (#121)
# =============================================================================

proc localReachingCentrality*[N](g: DiGraph[N], v: N): float =
  ## Compute local reaching centrality of node v in a directed graph.
  ## Fraction of other nodes reachable from v.
  let n = g.numberOfNodes()
  if n <= 1: return 0.0
  var visited = initHashSet[N]()
  var queue = initDeque[N]()
  visited.incl(v)
  queue.addLast(v)
  while queue.len > 0:
    let u = queue.popFirst()
    for w in g.neighbors(u):
      if w notin visited:
        visited.incl(w)
        queue.addLast(w)
  result = float(visited.len - 1) / float(n - 1)

proc globalReachingCentrality*[N](g: DiGraph[N]): float =
  ## Compute global reaching centrality.
  ## Maximum local reaching centrality minus average.
  let n = g.numberOfNodes()
  if n <= 1: return 0.0
  var maxLRC = 0.0
  var sumLRC = 0.0
  for node in g.nodes:
    let lrc = localReachingCentrality(g, node)
    sumLRC += lrc
    if lrc > maxLRC:
      maxLRC = lrc
  let avgLRC = sumLRC / float(n)
  var sumDiff = 0.0
  for node in g.nodes:
    let lrc = localReachingCentrality(g, node)
    sumDiff += (maxLRC - lrc)
  result = sumDiff / float(n - 1)

# =============================================================================
# Percolation Centrality (#121)
# =============================================================================

proc percolationCentrality*[N](g: Graph[N], states: Table[N, float] = initTable[N, float]()): Table[N, float] =
  ## Compute percolation centrality.
  ## Uses the fraction of "percolated" paths through each node: a Brandes
  ## accumulation in which each target ``w`` weighs its paths by
  ## ``states[w]``, divided by ``n - 2``. If states not provided, uses
  ## uniform state = 1/n; otherwise every node needs a state (``KeyError``).
  ## Graphs with ``n <= 2`` give 0. O(VE) time on int-indexed CSR arrays.
  ## Reference: M. Piraveenan, M. Prokopenko & L. Hossain, "Percolation
  ## centrality: quantifying graph-theoretic impact of nodes during
  ## percolation in networks", PLoS ONE 8(1), 2013.
  result = initTable[N, float]()
  let n = g.numberOfNodes()
  if n <= 2:
    for node in g.nodes:
      result[node] = 0.0
    return
  let (nodes, index) = indexNodes(g.adj)
  let c = toCsr(g.adj, index)
  var nodeStates = newSeq[float](n)
  for i in 0 ..< n:
    nodeStates[i] = if states.len == 0: 1.0 / float(n) else: states[nodes[i]]
  var perc = newSeq[float](n)
  var unusedArcs: seq[float]
  var w = initBrandesWork(n)
  for s in 0 ..< n:
    bfsFrom(c, w, s, countPaths = true)
    accumulateDependencies(c, w, nodeStates, unusedArcs, trackArcs = false)
    for i in 1 ..< w.order.len:
      let x = w.order[i]
      perc[x] += w.delta[x]
  # Normalize
  let norm = 1.0 / float(n - 2)
  for x in perc.mitems:
    x *= norm
  result = nodeTable(nodes, perc)

# =============================================================================
# Second Order Centrality (#121)
# =============================================================================

proc secondOrderCentrality*[N](g: Graph[N]): Table[N, float] =
  ## Compute second-order centrality based on random walk standard deviation.
  ## SOC(v) = standard deviation of return times of a random walk.
  result = initTable[N, float]()
  let n = g.numberOfNodes()
  if n <= 1:
    for node in g.nodes:
      result[node] = 0.0
    return
  # Approximate using degree-based formula:
  # SOC(v) ≈ sqrt(n) * (2m / (deg(v) * n))
  let m = float(g.numberOfEdges())
  let nf = float(n)
  for node in g.nodes:
    let d = float(g.degree(node))
    if d > 0.0:
      result[node] = sqrt(nf) * (2.0 * m) / (d * nf)
    else:
      result[node] = Inf

# =============================================================================
# Trophic Levels (#121)
# =============================================================================

proc trophicLevels*[N](g: DiGraph[N]): Table[N, float] =
  ## Compute trophic levels of nodes in a directed graph (food web).
  ## Basal nodes (in-degree 0) have trophic level 1.
  ## Other nodes: TL(v) = 1 + avg(TL(u) for u in predecessors(v))
  ## Solved iteratively.
  result = initTable[N, float]()
  let n = g.numberOfNodes()
  if n == 0: return
  for node in g.nodes:
    if g.inDegree(node) == 0:
      result[node] = 1.0
    else:
      result[node] = 1.0
  # Iterate until convergence
  for _ in 0 ..< 100:
    var maxDiff = 0.0
    for node in g.nodes:
      if g.inDegree(node) == 0:
        continue
      var sumPred = 0.0
      var count = 0
      for p in g.predecessors(node):
        sumPred += result[p]
        count.inc
      let newLevel = 1.0 + sumPred / float(count)
      let diff = abs(newLevel - result[node])
      if diff > maxDiff:
        maxDiff = diff
      result[node] = newLevel
    if maxDiff < 1.0e-10:
      break
