## Regression tests for the int-indexed CSR rewrite of the exact centralities
## in ``nimnet/algorithms/centrality``. The original Table-based
## implementations are ported verbatim below as oracles (renamed ``old*``);
## the new code must reproduce them bit for bit, including the iteration
## order of the returned tables (undirected ``harmonicCentrality`` sums per BFS
## level and is compared to 1e-12).

import nimnet/[types, graph, digraph]
import nimnet/algorithms/centrality
import std/hashes

type OpaqueNode = object
  id: int

func hash(n: OpaqueNode): Hash = hash(n.id)
func `==`(a, b: OpaqueNode): bool = a.id == b.id

block importSmoke:
  var g = newGraph[OpaqueNode]()
  g.addEdge(OpaqueNode(id: 1), OpaqueNode(id: 2))
  g.addEdge(OpaqueNode(id: 2), OpaqueNode(id: 3))
  g.addEdge(OpaqueNode(id: 3), OpaqueNode(id: 3))
  discard closenessCentrality(g)
  discard betweennessCentrality(g)
  discard betweennessCentrality(g, normalized = false)
  discard harmonicCentrality(g)
  discard eigenvectorCentrality(g)
  discard katzCentrality(g)
  discard edgeBetweennessCentrality(g)
  discard loadCentrality(g)
  discard percolationCentrality(g)
  var dg = newDiGraph[OpaqueNode]()
  dg.addEdge(OpaqueNode(id: 1), OpaqueNode(id: 2))
  dg.addEdge(OpaqueNode(id: 2), OpaqueNode(id: 1))
  dg.addEdge(OpaqueNode(id: 2), OpaqueNode(id: 3))
  discard hits(dg)
  discard harmonicCentrality(dg)
  discard edgeBetweennessCentrality(dg)
  discard pageRank(dg)
  discard pageRank(g)

import std/[unittest, tables, sets, deques, random, math, sequtils, monotimes,
            times, strformat]
import nimnet/generators/random as nnrandom
import nimnet/generators/small

# =============================================================================
# Oracles: the original Table-based implementations (verbatim)
# =============================================================================

proc oldClosenessCentrality[N](g: Graph[N]): Table[N, float] =
  ## Compute closeness centrality for all nodes.
  ## C(u) = (n-1) / sum(d(u, v) for all reachable v)
  result = initTable[N, float]()
  for source in g.adj.keys:
    # BFS for shortest path lengths
    var dist = initTable[N, int]()
    dist[source] = 0
    var queue = initDeque[N]()
    queue.addLast(source)
    while queue.len > 0:
      let current = queue.popFirst()
      let cd = dist[current]
      for neighbor in g.adj[current].keys:
        if neighbor notin dist:
          dist[neighbor] = cd + 1
          queue.addLast(neighbor)
    let reachable = dist.len - 1  # excluding self
    if reachable == 0:
      result[source] = 0.0
    else:
      var totalDist = 0
      for node, d in dist:
        if node != source:
          totalDist += d
      result[source] = float(reachable) / float(totalDist)

proc oldBetweennessCentrality[N](g: Graph[N], normalized: bool = true): Table[N, float] =
  ## Compute betweenness centrality for all nodes using Brandes' algorithm.
  result = initTable[N, float]()
  for n in g.adj.keys:
    result[n] = 0.0

  for s in g.adj.keys:
    # Single-source shortest paths
    var stack: seq[N]
    var pred = initTable[N, seq[N]]()
    for n in g.adj.keys:
      pred[n] = @[]
    var sigma = initTable[N, float]()
    for n in g.adj.keys:
      sigma[n] = 0.0
    sigma[s] = 1.0
    var dist = initTable[N, int]()
    dist[s] = 0

    var queue = initDeque[N]()
    queue.addLast(s)
    while queue.len > 0:
      let v = queue.popFirst()
      stack.add(v)
      let dv = dist[v]
      for w in g.adj[v].keys:
        # Path discovery
        if w notin dist:
          dist[w] = dv + 1
          queue.addLast(w)
        # Path counting
        if dist[w] == dv + 1:
          sigma[w] += sigma[v]
          pred[w].add(v)

    # Accumulation
    var delta = initTable[N, float]()
    for n in g.adj.keys:
      delta[n] = 0.0
    while stack.len > 0:
      let w = stack.pop()
      for v in pred[w]:
        delta[v] += (sigma[v] / sigma[w]) * (1.0 + delta[w])
      if w != s:
        result[w] += delta[w]

  # Undirected: each pair (s,t) counted twice
  if normalized:
    let n = g.numberOfNodes()
    if n > 2:
      let norm = 1.0 / (float(n - 1) * float(n - 2))
      for node in result.keys:
        result[node] *= norm
  else:
    for node in result.keys:
      result[node] /= 2.0

proc oldHits[N](g: DiGraph[N], maxIter: int = 100,
              tol: float = 1.0e-8): (Table[N, float], Table[N, float]) =
  ## Compute HITS hubs and authorities for a directed graph.
  ## Returns ``(hubs, authorities)``.
  let n = g.numberOfNodes()
  if n == 0:
    return (initTable[N, float](), initTable[N, float]())

  var nodeList = newSeqOfCap[N](n)
  for node in g.adj.keys:
    nodeList.add(node)

  var hubs = initTable[N, float]()
  var auths = initTable[N, float]()
  var newAuths = initTable[N, float]()
  var newHubs = initTable[N, float]()
  for node in nodeList:
    hubs[node] = 1.0
    auths[node] = 1.0
    newAuths[node] = 0.0
    newHubs[node] = 0.0

  for _ in 0 ..< maxIter:
    for node in nodeList:
      newAuths[node] = 0.0
      newHubs[node] = 0.0

    # Authority update: auth(v) = sum(hub(u) for u -> v)
    for node in nodeList:
      for pred in g.pred[node].keys:
        newAuths[node] += hubs[pred]

    # Hub update: hub(u) = sum(auth(v) for u -> v)
    for node in nodeList:
      for succ in g.adj[node].keys:
        newHubs[node] += newAuths[succ]

    # Normalize by L1 norm (sum = 1) to match NetworkX convention
    var authNorm = 0.0
    var hubNorm = 0.0
    for node in nodeList:
      authNorm += newAuths[node]
      hubNorm += newHubs[node]
    if authNorm > 0:
      for node in nodeList:
        newAuths[node] /= authNorm
    if hubNorm > 0:
      for node in nodeList:
        newHubs[node] /= hubNorm

    # Check convergence
    var diff = 0.0
    for node in nodeList:
      diff += abs(newAuths[node] - auths[node])
      diff += abs(newHubs[node] - hubs[node])
    swap(auths, newAuths)
    swap(hubs, newHubs)
    if diff < tol:
      break

  result = (hubs, auths)

proc oldEigenvectorCentrality[N](g: Graph[N], maxIter: int = 100,
                                tol: float = 1.0e-6): Table[N, float] =
  ## Compute eigenvector centrality for an undirected graph via power iteration.
  let n = g.numberOfNodes()
  if n == 0:
    return initTable[N, float]()

  var nodeList = newSeqOfCap[N](n)
  for node in g.adj.keys:
    nodeList.add(node)

  result = initTable[N, float]()
  var newVals = initTable[N, float]()
  for node in nodeList:
    result[node] = 1.0 / float(n)
    newVals[node] = 0.0

  for _ in 0 ..< maxIter:
    for node in nodeList:
      var s = 0.0
      for neighbor in g.adj[node].keys:
        s += result[neighbor]
      newVals[node] = s

    # Normalize by max value
    var maxVal = 0.0
    for node in nodeList:
      if abs(newVals[node]) > maxVal:
        maxVal = abs(newVals[node])
    if maxVal > 0:
      for node in nodeList:
        newVals[node] /= maxVal

    # Check convergence
    var diff = 0.0
    for node in nodeList:
      diff += abs(newVals[node] - result[node])
    swap(result, newVals)
    if diff < tol:
      break

proc oldKatzCentrality[N](g: Graph[N], alpha: float = 0.1,
                         beta: float = 1.0,
                         maxIter: int = 1000,
                         tol: float = 1.0e-6): Table[N, float] =
  ## Compute Katz centrality for an undirected graph.
  ## ``C_katz(i) = alpha * sum(A_ij * C_katz(j)) + beta``.
  let n = g.numberOfNodes()
  if n == 0:
    return initTable[N, float]()

  var nodeList = newSeqOfCap[N](n)
  for node in g.adj.keys:
    nodeList.add(node)

  result = initTable[N, float]()
  var newVals = initTable[N, float]()
  for node in nodeList:
    result[node] = 0.0
    newVals[node] = 0.0

  for _ in 0 ..< maxIter:
    for node in nodeList:
      var s = beta
      for neighbor in g.adj[node].keys:
        s += alpha * result[neighbor]
      newVals[node] = s

    var diff = 0.0
    for node in nodeList:
      diff += abs(newVals[node] - result[node])
    swap(result, newVals)
    if diff < tol:
      break

proc oldHarmonicCentrality[N](g: Graph[N]): Table[N, float] =
  ## Compute harmonic centrality for all nodes.
  ## H(u) = sum(1/d(u,v) for all reachable v != u) / (n-1)
  ## Handles disconnected graphs naturally (unreachable nodes contribute 0).
  let n = g.numberOfNodes()
  result = initTable[N, float]()
  if n <= 1:
    for node in g.nodes:
      result[node] = 0.0
    return
  let norm = 1.0 / float(n - 1)
  for source in g.nodes:
    var dist = initTable[N, int]()
    dist[source] = 0
    var queue = initDeque[N]()
    queue.addLast(source)
    while queue.len > 0:
      let current = queue.popFirst()
      let cd = dist[current]
      for neighbor in g.neighbors(current):
        if neighbor notin dist:
          dist[neighbor] = cd + 1
          queue.addLast(neighbor)
    var harmSum = 0.0
    for node, d in dist:
      if node != source and d > 0:
        harmSum += 1.0 / float(d)
    result[source] = harmSum * norm

proc oldHarmonicCentrality[N](g: DiGraph[N]): Table[N, float] =
  ## Compute harmonic centrality for all nodes in a directed graph.
  ## H(u) = sum(1/d(v,u) for all v that can reach u) / (n-1)
  let n = g.numberOfNodes()
  result = initTable[N, float]()
  if n <= 1:
    for node in g.nodes:
      result[node] = 0.0
    return
  # For each source, BFS gives distances to all reachable nodes.
  # For harmonic centrality of v, we need sum(1/d(u,v)) from all u.
  # So we accumulate contributions from each source's BFS.
  for node in g.nodes:
    result[node] = 0.0
  let norm = 1.0 / float(n - 1)
  for source in g.nodes:
    var dist = initTable[N, int]()
    dist[source] = 0
    var queue = initDeque[N]()
    queue.addLast(source)
    while queue.len > 0:
      let current = queue.popFirst()
      let cd = dist[current]
      for neighbor in g.neighbors(current):
        if neighbor notin dist:
          dist[neighbor] = cd + 1
          queue.addLast(neighbor)
    for target, d in dist:
      if target != source and d > 0:
        result[target] += 1.0 / float(d)
  for node in g.nodes:
    result[node] *= norm

proc oldEdgeBetweennessCentrality[N](g: Graph[N], normalized: bool = true): Table[(N, N), float] =
  ## Compute edge betweenness centrality for all edges.
  ## Uses Brandes' algorithm adapted for edges.
  result = initTable[(N, N), float]()
  for (u, v) in g.edges:
    result[(u, v)] = 0.0
    result[(v, u)] = 0.0
  let n = g.numberOfNodes()
  for source in g.nodes:
    var stack = newSeq[N]()
    var pred = initTable[N, seq[N]]()
    for node in g.nodes:
      pred[node] = newSeq[N]()
    var sigma = initTable[N, float]()
    var dist = initTable[N, int]()
    for node in g.nodes:
      sigma[node] = 0.0
      dist[node] = -1
    sigma[source] = 1.0
    dist[source] = 0
    var queue = initDeque[N]()
    queue.addLast(source)
    while queue.len > 0:
      let v = queue.popFirst()
      stack.add(v)
      for w in g.neighbors(v):
        if dist[w] < 0:
          queue.addLast(w)
          dist[w] = dist[v] + 1
        if dist[w] == dist[v] + 1:
          sigma[w] += sigma[v]
          pred[w].add(v)
    var delta = initTable[N, float]()
    for node in g.nodes:
      delta[node] = 0.0
    for i in countdown(stack.len - 1, 0):
      let w = stack[i]
      let coeff = (1.0 + delta[w]) / sigma[w]
      for v in pred[w]:
        let c = sigma[v] * coeff
        if (v, w) in result:
          result[(v, w)] += c
        elif (w, v) in result:
          result[(w, v)] += c
        delta[v] += c
  # Normalize: each edge counted from both endpoints
  if normalized and n > 1:
    let norm = 1.0 / float(n * (n - 1))
    for key in result.keys:
      result[key] *= norm
  else:
    for key in result.keys:
      result[key] *= 0.5

proc oldEdgeBetweennessCentrality[N](g: DiGraph[N], normalized: bool = true): Table[(N, N), float] =
  ## Compute edge betweenness centrality for a directed graph.
  result = initTable[(N, N), float]()
  for (u, v) in g.edges:
    result[(u, v)] = 0.0
  let n = g.numberOfNodes()
  for source in g.nodes:
    var stack = newSeq[N]()
    var pred = initTable[N, seq[N]]()
    for node in g.nodes:
      pred[node] = newSeq[N]()
    var sigma = initTable[N, float]()
    var dist = initTable[N, int]()
    for node in g.nodes:
      sigma[node] = 0.0
      dist[node] = -1
    sigma[source] = 1.0
    dist[source] = 0
    var queue = initDeque[N]()
    queue.addLast(source)
    while queue.len > 0:
      let v = queue.popFirst()
      stack.add(v)
      for w in g.neighbors(v):
        if dist[w] < 0:
          queue.addLast(w)
          dist[w] = dist[v] + 1
        if dist[w] == dist[v] + 1:
          sigma[w] += sigma[v]
          pred[w].add(v)
    var delta = initTable[N, float]()
    for node in g.nodes:
      delta[node] = 0.0
    for i in countdown(stack.len - 1, 0):
      let w = stack[i]
      let coeff = (1.0 + delta[w]) / sigma[w]
      for v in pred[w]:
        let c = sigma[v] * coeff
        if (v, w) in result:
          result[(v, w)] += c
        delta[v] += c
  if normalized and n > 1:
    let norm = 1.0 / float(n * (n - 1))
    for key in result.keys:
      result[key] *= norm

proc oldLoadCentrality[N](g: Graph[N], normalized: bool = true): Table[N, float] =
  ## Compute load centrality (Newman's variant of betweenness).
  ## Counts the fraction of shortest paths through each node.
  result = initTable[N, float]()
  for node in g.nodes:
    result[node] = 0.0
  let n = g.numberOfNodes()
  for source in g.nodes:
    var stack = newSeq[N]()
    var pred = initTable[N, seq[N]]()
    var sigma = initTable[N, float]()
    var dist = initTable[N, int]()
    for node in g.nodes:
      pred[node] = newSeq[N]()
      sigma[node] = 0.0
      dist[node] = -1
    sigma[source] = 1.0
    dist[source] = 0
    var queue = initDeque[N]()
    queue.addLast(source)
    while queue.len > 0:
      let v = queue.popFirst()
      stack.add(v)
      for w in g.neighbors(v):
        if dist[w] < 0:
          queue.addLast(w)
          dist[w] = dist[v] + 1
        if dist[w] == dist[v] + 1:
          sigma[w] += sigma[v]
          pred[w].add(v)
    var delta = initTable[N, float]()
    for node in g.nodes:
      delta[node] = 0.0
    for i in countdown(stack.len - 1, 0):
      let w = stack[i]
      let coeff = (1.0 + delta[w]) / sigma[w]
      for v in pred[w]:
        delta[v] += sigma[v] * coeff
    for node in g.nodes:
      if node != source:
        result[node] += delta[node]
  if normalized and n > 2:
    let norm = 1.0 / float((n - 1) * (n - 2))
    for node in g.nodes:
      result[node] *= norm

proc oldPercolationCentrality[N](g: Graph[N], states: Table[N, float] = initTable[N, float]()): Table[N, float] =
  ## Compute percolation centrality.
  ## Uses the fraction of "percolated" paths through each node.
  ## If states not provided, uses uniform state = 1/n.
  result = initTable[N, float]()
  let n = g.numberOfNodes()
  if n <= 2:
    for node in g.nodes:
      result[node] = 0.0
    return
  var nodeStates = states
  if nodeStates.len == 0:
    let s = 1.0 / float(n)
    for node in g.nodes:
      nodeStates[node] = s
  for node in g.nodes:
    result[node] = 0.0
  for source in g.nodes:
    var stack = newSeq[N]()
    var pred = initTable[N, seq[N]]()
    var sigma = initTable[N, float]()
    var dist = initTable[N, int]()
    for node in g.nodes:
      pred[node] = newSeq[N]()
      sigma[node] = 0.0
      dist[node] = -1
    sigma[source] = 1.0
    dist[source] = 0
    var queue = initDeque[N]()
    queue.addLast(source)
    while queue.len > 0:
      let v = queue.popFirst()
      stack.add(v)
      for w in g.neighbors(v):
        if dist[w] < 0:
          queue.addLast(w)
          dist[w] = dist[v] + 1
        if dist[w] == dist[v] + 1:
          sigma[w] += sigma[v]
          pred[w].add(v)
    var delta = initTable[N, float]()
    for node in g.nodes:
      delta[node] = 0.0
    for i in countdown(stack.len - 1, 0):
      let w = stack[i]
      let coeff = (nodeStates[w] + delta[w]) / sigma[w]
      for v in pred[w]:
        delta[v] += sigma[v] * coeff
    for node in g.nodes:
      if node != source:
        result[node] += delta[node]
  # Normalize
  let norm = 1.0 / float(n - 2)
  for node in g.nodes:
    result[node] *= norm

# =============================================================================
# Helpers
# =============================================================================

proc sameBits(a, b: float): bool =
  cast[uint64](a) == cast[uint64](b)

proc identical[K](got, want: Table[K, float]): bool =
  ## Same keys in the same iteration order and bit-identical values.
  if got.len != want.len:
    return false
  if toSeq(got.keys) != toSeq(want.keys):
    return false
  for k, v in want.pairs:
    if not sameBits(got[k], v):
      return false
  true

proc closeTables[K](got, want: Table[K, float], tol: float): bool =
  if got.len != want.len or toSeq(got.keys) != toSeq(want.keys):
    return false
  for k, v in want.pairs:
    if abs(got[k] - v) > tol:
      return false
  true

proc randomGraph(r: var Rand, n: int, p: float, selfLoops: bool): Graph[int] =
  ## Sparse random labels inserted in random order vary the table layouts.
  result = newGraph[int]()
  var labels = toSeq(0 ..< 4 * n + 1)
  r.shuffle(labels)
  labels.setLen(n)
  for v in labels:
    result.addNode(v)
  for i in 0 ..< n:
    for j in i + 1 ..< n:
      if r.rand(1.0) < p:
        result.addEdge(labels[i], labels[j])
    if selfLoops and r.rand(1.0) < 0.15:
      result.addEdge(labels[i], labels[i])

proc randomDiGraph(r: var Rand, n: int, p: float, selfLoops: bool): DiGraph[int] =
  result = newDiGraph[int]()
  var labels = toSeq(0 ..< 4 * n + 1)
  r.shuffle(labels)
  labels.setLen(n)
  for v in labels:
    result.addNode(v)
  for i in 0 ..< n:
    for j in 0 ..< n:
      if i != j and r.rand(1.0) < p:
        result.addEdge(labels[i], labels[j])
    if selfLoops and r.rand(1.0) < 0.15:
      result.addEdge(labels[i], labels[i])

proc relabel[M](g: Graph[int], f: proc (x: int): M): Graph[M] =
  result = newGraph[M]()
  for v in g.nodes:
    result.addNode(f(v))
  for (u, v) in g.edges:
    result.addEdge(f(u), f(v))

proc relabel[M](g: DiGraph[int], f: proc (x: int): M): DiGraph[M] =
  result = newDiGraph[M]()
  for v in g.nodes:
    result.addNode(f(v))
  for (u, v) in g.edges:
    result.addEdge(f(u), f(v))

proc checkUndirected[N](g: Graph[N], r: var Rand) =
  check identical(closenessCentrality(g), oldClosenessCentrality(g))
  check identical(betweennessCentrality(g), oldBetweennessCentrality(g))
  check identical(betweennessCentrality(g, normalized = false),
                  oldBetweennessCentrality(g, normalized = false))
  check closeTables(harmonicCentrality(g), oldHarmonicCentrality(g), 1e-12)
  check identical(eigenvectorCentrality(g), oldEigenvectorCentrality(g))
  check identical(eigenvectorCentrality(g, maxIter = 0),
                  oldEigenvectorCentrality(g, maxIter = 0))
  check identical(eigenvectorCentrality(g, maxIter = 7, tol = 0.0),
                  oldEigenvectorCentrality(g, maxIter = 7, tol = 0.0))
  check identical(katzCentrality(g), oldKatzCentrality(g))
  check identical(katzCentrality(g, alpha = 0.05, beta = 2.0, maxIter = 9),
                  oldKatzCentrality(g, alpha = 0.05, beta = 2.0, maxIter = 9))
  check identical(katzCentrality(g, alpha = 0.6, maxIter = 40),
                  oldKatzCentrality(g, alpha = 0.6, maxIter = 40))
  check identical(katzCentrality(g, maxIter = 0),
                  oldKatzCentrality(g, maxIter = 0))
  check identical(edgeBetweennessCentrality(g), oldEdgeBetweennessCentrality(g))
  check identical(edgeBetweennessCentrality(g, normalized = false),
                  oldEdgeBetweennessCentrality(g, normalized = false))
  check identical(loadCentrality(g), oldLoadCentrality(g))
  check identical(loadCentrality(g, normalized = false),
                  oldLoadCentrality(g, normalized = false))
  check identical(percolationCentrality(g), oldPercolationCentrality(g))
  var states = initTable[N, float]()
  for v in g.nodes:
    states[v] = r.rand(1.0)
  check identical(percolationCentrality(g, states),
                  oldPercolationCentrality(g, states))

proc checkDirected[N](g: DiGraph[N]) =
  let (h, a) = hits(g)
  let (oh, oa) = oldHits(g)
  check identical(h, oh)
  check identical(a, oa)
  let (h0, a0) = hits(g, maxIter = 0)
  let (oh0, oa0) = oldHits(g, maxIter = 0)
  check identical(h0, oh0)
  check identical(a0, oa0)
  let (h3, a3) = hits(g, maxIter = 3, tol = 0.0)
  let (oh3, oa3) = oldHits(g, maxIter = 3, tol = 0.0)
  check identical(h3, oh3)
  check identical(a3, oa3)
  check identical(harmonicCentrality(g), oldHarmonicCentrality(g))
  check identical(edgeBetweennessCentrality(g), oldEdgeBetweennessCentrality(g))
  check identical(edgeBetweennessCentrality(g, normalized = false),
                  oldEdgeBetweennessCentrality(g, normalized = false))

func `$`(n: OpaqueNode): string = "o" & $n.id

# =============================================================================
# Tests
# =============================================================================

suite "CSR centralities match the Table-based originals":
  test "random undirected graphs (disconnected, self-loops, isolates)":
    var r = initRand(20261220)
    for trial in 0 ..< 60:
      let n = r.rand(0 .. 28)
      let p = [0.03, 0.08, 0.15, 0.3, 0.7][trial mod 5]
      let g = randomGraph(r, n, p, selfLoops = trial mod 3 != 0)
      checkUndirected(g, r)

  test "random directed graphs (reciprocal arcs, sinks, self-loops)":
    var r = initRand(7)
    for trial in 0 ..< 60:
      let n = r.rand(0 .. 25)
      let p = [0.04, 0.1, 0.2, 0.5][trial mod 4]
      checkDirected(randomDiGraph(r, n, p, selfLoops = trial mod 2 == 0))

  test "generated graphs":
    var r = initRand(3)
    checkUndirected(karateClubGraph(), r)
    checkUndirected(barabasiAlbertGraph(120, 2, 9), r)
    checkUndirected(erdosRenyiGraph(90, 0.03, 4), r)
    checkUndirected(wattsStrogatzGraph(60, 4, 0.2, 5), r)

  test "generic node types":
    var r = initRand(11)
    for trial in 0 ..< 12:
      let g = randomGraph(r, 6 + trial, 0.25, selfLoops = true)
      checkUndirected(relabel(g, proc (x: int): string = "v" & $x), r)
      checkUndirected(relabel(g, proc (x: int): OpaqueNode = OpaqueNode(id: x)), r)
      checkUndirected(relabel(g, proc (x: int): (int, char) = (x div 3, char(65 + x mod 3))), r)
      let dg = randomDiGraph(r, 5 + trial, 0.2, selfLoops = true)
      checkDirected(relabel(dg, proc (x: int): string = "v" & $x))
      checkDirected(relabel(dg, proc (x: int): OpaqueNode = OpaqueNode(id: x)))

  test "tiny graphs and normalization corner cases":
    var r = initRand(5)
    var g = newGraph[int]()
    checkUndirected(g, r)
    g.addNode(4)
    checkUndirected(g, r)
    g.addEdge(4, 4)
    checkUndirected(g, r)
    g.addEdge(4, 9)
    checkUndirected(g, r)
    g.addEdge(9, 1)
    checkUndirected(g, r)
    var dg = newDiGraph[int]()
    checkDirected(dg)
    dg.addNode(2)
    checkDirected(dg)
    dg.addEdge(2, 2)
    checkDirected(dg)
    dg.addEdge(2, 3)
    checkDirected(dg)

suite "hand-checked values and errors":
  test "path and star":
    var p = newGraph[int]()
    p.addEdgesFrom([(0, 1), (1, 2), (2, 3)])
    let bc = betweennessCentrality(p)
    check bc[0] == 0.0 and bc[3] == 0.0
    check abs(bc[1] - 2.0 / 3.0) < 1e-15 and abs(bc[2] - 2.0 / 3.0) < 1e-15
    check betweennessCentrality(p, normalized = false)[1] == 2.0
    let cc = closenessCentrality(p)
    check cc[0] == 3.0 / 6.0 and cc[1] == 3.0 / 4.0
    check abs(harmonicCentrality(p)[0] - (1.0 + 0.5 + 1.0 / 3.0) / 3.0) < 1e-15
    let eb = edgeBetweennessCentrality(p, normalized = false)
    check eb[(0, 1)] == 1.5 and eb[(1, 0)] == 1.5 and eb[(1, 2)] == 2.0
    check loadCentrality(p, normalized = false)[1] == 4.0
    var s = newGraph[int]()
    s.addEdgesFrom([(0, 1), (0, 2), (0, 3), (0, 4)])
    check betweennessCentrality(s)[0] == 1.0
    check closenessCentrality(s)[0] == 1.0
    check closenessCentrality(s)[1] == 4.0 / 7.0

  test "disconnected closeness has no Wasserman-Faust factor":
    var g = newGraph[int]()
    g.addEdge(0, 1)
    g.addEdge(2, 3)
    g.addEdge(3, 4)
    g.addNode(5)
    let cc = closenessCentrality(g)
    check cc[0] == 1.0
    check cc[3] == 1.0
    check cc[2] == 2.0 / 3.0
    check cc[5] == 0.0

  test "percolation states must cover every node":
    var g = newGraph[int]()
    g.addEdgesFrom([(0, 1), (1, 2), (2, 3)])
    var states = {0: 1.0, 1: 0.5, 2: 0.2}.toTable
    expect KeyError: discard percolationCentrality(g, states)
    expect KeyError: discard oldPercolationCentrality(g, states)
    states[3] = 0.1
    check identical(percolationCentrality(g, states),
                    oldPercolationCentrality(g, states))

suite "performance":
  test "CSR vs Table-based on a 400-node BA graph":
    let g = barabasiAlbertGraph(400, 2, 1)
    proc msSince(t0: MonoTime): float =
      float((getMonoTime() - t0).inMicroseconds) / 1000.0
    var t0 = getMonoTime()
    let nb = betweennessCentrality(g)
    let tNew = msSince(t0)
    t0 = getMonoTime()
    let ob = oldBetweennessCentrality(g)
    let tOld = msSince(t0)
    check identical(nb, ob)
    t0 = getMonoTime()
    let nc = closenessCentrality(g)
    let cNew = msSince(t0)
    t0 = getMonoTime()
    let oc = oldClosenessCentrality(g)
    let cOld = msSince(t0)
    check identical(nc, oc)
    echo &"    400-node BA: betweenness {tOld:.1f} ms -> {tNew:.1f} ms; " &
      &"closeness {cOld:.1f} ms -> {cNew:.1f} ms"
