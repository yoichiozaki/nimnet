## Spanner, Stoer-Wagner global minimum cut, Dinitz maximum flow and
## Gomory-Hu cut trees for nimnet.
##
## The flow-based procs reuse the int-indexed residual network and engines
## of `flow <flow.html>`_.

import std/[tables, sets, deques, algorithm, heapqueue]
import ../types
import ../graph
import ../digraph
import ./flow {.all.}

# =============================================================================
# Graph Spanner (#117)
# =============================================================================

proc spanner*[N](g: Graph[N], stretch: int, seed: int = 0): Graph[N] =
  ## Compute a sparse spanner of g with given stretch factor.
  ## Uses a greedy approach: add edges in weight order if they would
  ## violate the stretch property.
  result = newGraph[N]()
  for n in g.nodes:
    result.addNode(n)
  # Collect and sort edges by weight
  type WEdge = tuple[u, v: N, w: float]
  var edges: seq[WEdge]
  for (u, v) in g.edges:
    edges.add((u, v, g[u, v].getWeight()))
  edges.sort(proc(a, b: WEdge): int =
    if a.w < b.w: -1
    elif a.w > b.w: 1
    else: 0)
  for e in edges:
    # BFS in current spanner to check distance
    var dist = initTable[N, int]()
    dist[e.u] = 0
    var queue = initDeque[N]()
    queue.addLast(e.u)
    var found = false
    while queue.len > 0:
      let u = queue.popFirst()
      if u == e.v and dist[u] <= stretch:
        found = true
        break
      if dist[u] >= stretch: continue
      for v in result.neighbors(u):
        if v notin dist:
          dist[v] = dist[u] + 1
          queue.addLast(v)
    if not found:
      result.addEdge(e.u, e.v, g[e.u, e.v])


# =============================================================================
# Stoer-Wagner Minimum Cut (#117)
# =============================================================================

proc swFind(uf: var seq[int], x: int): int =
  var x = x
  while uf[x] != x:
    uf[x] = uf[uf[x]]
    x = uf[x]
  x

proc stoerWagnerCore(n: int, nbr: var seq[seq[int]], wt: var seq[seq[float]],
                     merges: var seq[(int, int)]): (float, int, int) =
  ## Maximum-adjacency phases with a lazy binary max-heap; contracted
  ## vertices are tracked with union-find and adjacency lists are compacted
  ## (parallel arcs summed, self-loops dropped) whenever they are scanned.
  ## Besides the last two vertices of a phase, every edge whose scan raised
  ## its endpoint's key ``q`` to at least the best cut found so far is
  ## contracted (``lambda(u, v) >= q``, Nagamochi & Ibaraki 1992), so far
  ## fewer than n-1 phases are usually needed.
  ## Returns ``(bestWeight, mergesBeforeBest, bestNode)``.
  var uf = newSeq[int](n)
  for i in 0 ..< n: uf[i] = i
  var alive = newSeq[int](n)
  var alivePos = newSeq[int](n)
  for i in 0 ..< n:
    alive[i] = i
    alivePos[i] = i
  var key = newSeq[float](n)
  var visited = newSeq[int](n)
  var acc = newSeq[float](n)
  var mark = newSeq[bool](n)
  var touched: seq[int]
  var pending: seq[(int, int)]
  var heap = initHeapQueue[(float, int)]()
  # Trivial cuts {v} seed the bound used by the contraction rule.
  var best = Inf
  var bestCount = 0
  var bestNode = -1
  for v in 0 ..< n:
    var d = 0.0
    for c in wt[v]: d += c
    if d < best:
      best = d
      bestNode = v
  var stamp = 0
  while alive.len > 1 and best > 0.0:
    inc stamp
    for v in alive: key[v] = 0.0
    heap.clear()
    var prev = -1
    var last = -1
    var v = alive[0]
    for step in 0 ..< alive.len:
      if step > 0:
        v = -1
        while heap.len > 0:
          let x = heap.pop()[1]
          if visited[x] != stamp:
            v = x
            break
        if v < 0:
          for x in alive:
            if visited[x] != stamp:
              v = x
              break
      visited[v] = stamp
      prev = last
      last = v
      # Compact v's adjacency, then relax the keys of its neighbours.
      touched.setLen(0)
      for k in 0 ..< nbr[v].len:
        let w = swFind(uf, nbr[v][k])
        if w != v:
          if not mark[w]:
            mark[w] = true
            acc[w] = 0.0
            touched.add(w)
          acc[w] += wt[v][k]
      nbr[v].setLen(touched.len)
      wt[v].setLen(touched.len)
      for k in 0 ..< touched.len:
        let w = touched[k]
        mark[w] = false
        nbr[v][k] = w
        wt[v][k] = acc[w]
        if visited[w] != stamp:
          key[w] += acc[w]
          if key[w] >= best: pending.add((v, w))
          heap.push((-key[w], w))
    if key[last] < best:
      best = key[last]
      bestCount = merges.len
      bestNode = last
    pending.add((prev, last))
    for (a, b) in pending:
      var ra = swFind(uf, a)
      var rb = swFind(uf, b)
      if ra == rb: continue
      if nbr[ra].len < nbr[rb].len: swap(ra, rb)
      uf[rb] = ra
      merges.add((ra, rb))
      nbr[ra].add(nbr[rb])
      wt[ra].add(wt[rb])
      nbr[rb] = @[]
      wt[rb] = @[]
      let p = alivePos[rb]
      let moved = alive[^1]
      alive[p] = moved
      alivePos[moved] = p
      alive.setLen(alive.len - 1)
    pending.setLen(0)
  (best, bestCount, bestNode)

proc stoerWagnerMinCut*[N](g: Graph[N]): (float, HashSet[N], HashSet[N]) =
  ## Global minimum cut of an undirected graph with non-negative edge
  ## weights (Stoer & Wagner, "A simple min-cut algorithm", JACM 44(4),
  ## 1997). Returns ``(cutWeight, partition1, partition2)``; both sides are
  ## non-empty when n >= 2. Each maximum-adjacency phase uses a lazy binary
  ## heap over union-find-contracted, self-compacting adjacency lists, and
  ## besides the last two vertices of the phase every edge whose scan
  ## raised the key of its endpoint to at least the best cut so far is
  ## contracted (Nagamochi & Ibaraki, "Computing edge-connectivity in
  ## multigraphs and capacitated graphs", SIAM J. Discrete Math. 5(1), 1992;
  ## Nagamochi, Ono & Ibaraki, Math. Programming 67, 1994). Worst case
  ## O(n m log n) time (the paper's O(n m + n^2 log n) needs a Fibonacci
  ## heap) and O(n + m) memory; in practice only a few phases run. Self-loops
  ## are ignored. Graphs with at most one node return ``(0.0, allNodes,
  ## {})``; a disconnected graph returns weight 0 with the component of the
  ## first node (in `nodeSeq` order) as ``partition1``.
  let nodes = g.nodeSeq()
  let n = nodes.len
  if n <= 1:
    var s1 = initHashSet[N]()
    for node in nodes:
      s1.incl(node)
    return (0.0, s1, initHashSet[N]())
  var idx = initTable[N, int](n)
  for i in 0 ..< n:
    idx[nodes[i]] = i
  var nbr = newSeq[seq[int]](n)
  var wt = newSeq[seq[float]](n)
  for u in g.adj.keys:
    let ui = idx[u]
    for v, attr in g.adj[u].pairs:
      let vi = idx[v]
      if ui != vi:
        nbr[ui].add(vi)
        wt[ui].add(attr.weight)
  # Connectivity check: a disconnected graph has a cut of weight zero.
  var seen = newSeq[bool](n)
  var stack = @[0]
  seen[0] = true
  var reached = 1
  while stack.len > 0:
    let u = stack.pop()
    for v in nbr[u]:
      if not seen[v]:
        seen[v] = true
        inc reached
        stack.add(v)
  if reached < n:
    var s1 = initHashSet[N]()
    var s2 = initHashSet[N]()
    for i in 0 ..< n:
      if seen[i]: s1.incl(nodes[i])
      else: s2.incl(nodes[i])
    return (0.0, s1, s2)
  var merges = newSeqOfCap[(int, int)](n - 1)
  let (best, bestCount, bestNode) = stoerWagnerCore(n, nbr, wt, merges)
  # Replay the merges made before the best cut was seen to recover its side.
  var nxt = newSeq[int](n)
  var tailOf = newSeq[int](n)
  for i in 0 ..< n:
    nxt[i] = -1
    tailOf[i] = i
  for k in 0 ..< bestCount:
    let (a, b) = merges[k]
    nxt[tailOf[a]] = b
    tailOf[a] = tailOf[b]
  var inBest = newSeq[bool](n)
  var x = bestNode
  while x >= 0:
    inBest[x] = true
    x = nxt[x]
  var s1 = initHashSet[N]()
  var s2 = initHashSet[N]()
  for i in 0 ..< n:
    if inBest[i]: s1.incl(nodes[i])
    else: s2.incl(nodes[i])
  result = (best, s1, s2)

# =============================================================================
# Dinitz Max Flow (#117)
# =============================================================================

proc dinitz*[N](g: DiGraph[N] | Graph[N], source, sink: N):
                (float, Table[N, Table[N, float]]) =
  ## Maximum flow with Dinitz's blocking-flow algorithm (Dinitz, "Algorithm
  ## for solution of a problem of maximum flow in networks with power
  ## estimation", Soviet Math. Doklady 11, 1970): BFS level graphs plus an
  ## iterative current-arc DFS, O(V^2 E) time and O(V + E) memory.
  ## Returns ``(flowValue, flowDict)`` with non-negative flows exactly like
  ## `maximumFlow`; raises `NodeNotFound`, `NimNetError` (``source ==
  ## sink``) or `NimNetUnbounded` (infinite-capacity path).
  maximumFlow(g, source, sink, faDinitz)

# =============================================================================
# Gomory-Hu Tree (#117)
# =============================================================================

proc gomoryHuTree*[N](g: Graph[N], algorithm: FlowAlgorithm = faPreflowPush): Graph[N] =
  ## Gomory-Hu cut tree of an undirected graph (Gomory & Hu, "Multi-terminal
  ## network flows", J. SIAM 9(4), 1961) computed with Gusfield's
  ## contraction-free method (Gusfield, "Very simple methods for all pairs
  ## network flow analysis", SIAM J. Comput. 19(1), 1990): n-1 maximum-flow
  ## computations on one shared residual network. The result spans every
  ## node with n-1 edges whose weights are minimum-cut values: for all
  ## ``u != v`` the minimum weight on the tree path between them equals the
  ## maximum ``u``-``v`` flow, and deleting a tree edge splits the nodes
  ## into a minimum cut of that weight. Disconnected graphs yield zero-weight
  ## edges between components. Edge weights are capacities (see
  ## `maximumFlow`); raises `NimNetUnbounded` if two nodes are joined by an
  ## infinite-capacity path. Time: n-1 runs of ``algorithm``.
  result = newGraph[N]()
  let nodes = g.nodeSeq()
  let n = nodes.len
  for v in nodes:
    result.addNode(v)
  if n <= 1:
    return
  let idx = flowNodeIndex(nodes)
  let pairs = flowPairsOf(g, idx)
  var fwd: seq[int]
  var net = buildFlowNet(n, pairs, fwd)
  var parent = newSeq[int](n)
  var weight = newSeq[float](n)
  for s in 1 ..< n:
    let t = parent[s]
    resetFlowNet(net)
    let value = solveFlowNet(net, s, t, algorithm, valueOnly = true)
    # Source side of a minimum cut: nodes that cannot reach t.
    let reachesSink = residualReach(net, t, forward = false)
    weight[s] = value
    for i in 0 ..< n:
      if i != s and not reachesSink[i] and parent[i] == t:
        parent[i] = s
    let pt = parent[t]
    if pt != t and not reachesSink[pt]:
      parent[s] = pt
      parent[t] = s
      weight[s] = weight[t]
      weight[t] = value
  for i in 1 ..< n:
    result.addEdge(nodes[i], nodes[parent[i]], newEdgeAttr(weight[i]))