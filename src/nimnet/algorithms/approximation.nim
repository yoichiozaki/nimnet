## Approximation algorithms for NP-hard graph problems

import std/[tables, sets, deques, random, algorithm, heapqueue]
import ../types
import ../graph

# =============================================================================
# Approximate Node Connectivity (#134)
# =============================================================================

proc approxNodeConnectivity*[N](g: Graph[N]): int =
  ## Approximate the node connectivity using a sampling approach.
  ## Based on White and Newman's algorithm.
  let n = g.numberOfNodes()
  if n <= 1: return 0
  result = n - 1
  let nodes = g.nodeSeq()
  for i in 0 ..< min(nodes.len, 10):
    for j in i + 1 ..< min(nodes.len, 10):
      # Find node-disjoint paths between nodes[i] and nodes[j]
      var pathCount = 0
      var excludeNodes = initHashSet[N]()
      for _ in 0 ..< n:
        # BFS ignoring excluded nodes
        var visited = initTable[N, N]()  # node -> parent
        var queue = initDeque[N]()
        let s = nodes[i]
        let t = nodes[j]
        queue.addLast(s)
        var found = false
        while queue.len > 0:
          let u = queue.popFirst()
          if u == t:
            found = true
            break
          for v in g.neighbors(u):
            if v notin visited and v notin excludeNodes:
              visited[v] = u
              queue.addLast(v)
        if not found: break
        pathCount.inc
        # Exclude internal nodes of found path
        var curr = t
        while curr in visited and visited[curr] != s:
          curr = visited[curr]
          if curr != s and curr != t:
            excludeNodes.incl(curr)
      if pathCount < result:
        result = pathCount

# =============================================================================
# Steiner Tree (#134)
# =============================================================================

type
  SteinerTreeMethod* = enum
    ## Approximation algorithm used by `steinerTree`.
    stmMehlhorn = "mehlhorn" ## Mehlhorn (1988), O(m + n log n). Default.
    stmKou = "kou"           ## Kou, Markowsky & Berman (1981), O(t (m + n log n)).

  SteinerCsr = object
    n: int
    start, nbr: seq[int]
    w: seq[float]

proc steinerCsr[N](g: Graph[N], nodes: seq[N], idx: Table[N, int]): SteinerCsr =
  result.n = nodes.len
  result.start = newSeq[int](nodes.len + 1)
  for i, u in nodes:
    for v, attr in g.adj[u].pairs:
      if v == u: continue
      let w = attr.weight
      if not (w >= 0.0 and w < Inf):
        raise newException(ValueError,
          "steinerTree requires finite non-negative edge weights")
      result.nbr.add(idx[v])
      result.w.add(w)
    result.start[i + 1] = result.nbr.len

proc steinerDijkstra(c: SteinerCsr, sources: openArray[int],
                     dist: var seq[float], src, pred: var seq[int],
                     predW: var seq[float]) =
  ## Multi-source Dijkstra; ``src[v]`` is the source whose region contains v.
  dist = newSeq[float](c.n)
  src = newSeq[int](c.n)
  pred = newSeq[int](c.n)
  predW = newSeq[float](c.n)
  for v in 0 ..< c.n:
    dist[v] = Inf
    src[v] = -1
    pred[v] = -1
  var heap = initHeapQueue[(float, int)]()
  for s in sources:
    dist[s] = 0.0
    src[s] = s
    heap.push((0.0, s))
  while heap.len > 0:
    let (d, u) = heap.pop()
    if d > dist[u]: continue
    for k in c.start[u] ..< c.start[u + 1]:
      let v = c.nbr[k]
      let nd = d + c.w[k]
      if nd < dist[v]:
        dist[v] = nd
        src[v] = src[u]
        pred[v] = u
        predW[v] = c.w[k]
        heap.push((nd, v))

proc steinerFind(parent: var seq[int], x: int): int =
  var r = x
  while parent[r] != r:
    r = parent[r]
  var c = x
  while parent[c] != r:
    let nx = parent[c]
    parent[c] = r
    c = nx
  r

proc steinerKruskal(n: int, edges: var seq[(float, int, int)]): seq[(int, int)] =
  ## Minimum spanning forest edges of the given edge list over ``0 ..< n``.
  edges.sort()
  var parent = newSeq[int](n)
  for i in 0 ..< n:
    parent[i] = i
  for (_, a, b) in edges:
    let ra = steinerFind(parent, a)
    let rb = steinerFind(parent, b)
    if ra != rb:
      parent[ra] = rb
      result.add((a, b))

proc steinerPrune(n: int, treeEdges: seq[(int, int)],
                  isTerminal: seq[bool]): seq[(int, int)] =
  ## Repeatedly delete non-terminal leaves of a forest.
  var deg = newSeq[int](n)
  var inc0 = newSeq[seq[int]](n)
  for e, (a, b) in treeEdges:
    inc deg[a]
    inc deg[b]
    inc0[a].add(e)
    inc0[b].add(e)
  var dead = newSeq[bool](treeEdges.len)
  var stack: seq[int]
  for v in 0 ..< n:
    if deg[v] == 1 and not isTerminal[v]: stack.add(v)
  while stack.len > 0:
    let v = stack.pop()
    if deg[v] != 1: continue
    for e in inc0[v]:
      if dead[e]: continue
      dead[e] = true
      dec deg[v]
      let (a, b) = treeEdges[e]
      let o = if a == v: b else: a
      dec deg[o]
      if deg[o] == 1 and not isTerminal[o]: stack.add(o)
  for e, edge in treeEdges:
    if not dead[e]: result.add(edge)

proc mehlhornCore(c: SteinerCsr, terms: seq[int]): seq[(int, int)] =
  var dist, predW: seq[float]
  var src, pred: seq[int]
  steinerDijkstra(c, terms, dist, src, pred, predW)
  # Cheapest bridging edge for every pair of adjacent Voronoi regions.
  var best = initTable[(int, int), (float, int, int)]()
  for u in 0 ..< c.n:
    if src[u] < 0: continue
    for k in c.start[u] ..< c.start[u + 1]:
      let v = c.nbr[k]
      if v < u or src[v] == src[u]: continue
      let cost = dist[u] + c.w[k] + dist[v]
      let key = (min(src[u], src[v]), max(src[u], src[v]))
      if key notin best or cost < best[key][0]:
        best[key] = (cost, u, v)
  var candidates = newSeqOfCap[(float, int, int)](best.len)
  var bridgeOf = initTable[(int, int), (int, int)](best.len)
  for key, val in best.pairs:
    candidates.add((val[0], key[0], key[1]))
    bridgeOf[key] = (val[1], val[2])
  let mst = steinerKruskal(c.n, candidates)
  if mst.len != terms.len - 1:
    raise newException(NimNetNoPath, "terminal nodes are not connected")
  # Expanding every bridge into its two shortest-path-tree branches yields
  # a tree (each region contributes a subtree of its shortest-path tree).
  var seen = newSeq[bool](c.n)
  var treeEdges: seq[(int, int)]
  for (a, b) in mst:
    let (u, v) = bridgeOf[(min(a, b), max(a, b))]
    treeEdges.add((u, v))
    for x0 in [u, v]:
      var x = x0
      while pred[x] >= 0 and not seen[x]:
        seen[x] = true
        treeEdges.add((pred[x], x))
        x = pred[x]
  var isTerminal = newSeq[bool](c.n)
  for t in terms: isTerminal[t] = true
  result = steinerPrune(c.n, treeEdges, isTerminal)

proc kouCore(c: SteinerCsr, terms: seq[int]): seq[(int, int)] =
  let t = terms.len
  var preds = newSeq[seq[int]](t)
  var predWs = newSeq[seq[float]](t)
  var dmat = newSeq[float](t * t)
  for i in 0 ..< t:
    var dist: seq[float]
    var src: seq[int]
    steinerDijkstra(c, [terms[i]], dist, src, preds[i], predWs[i])
    for j in 0 ..< t:
      dmat[i * t + j] = dist[terms[j]]
  # Prim's algorithm on the dense metric closure of the terminals.
  var inTree = newSeq[bool](t)
  var key = newSeq[float](t)
  var link = newSeq[int](t)
  for j in 0 ..< t:
    key[j] = Inf
    link[j] = -1
  key[0] = 0.0
  var closureEdges: seq[(int, int)]
  for _ in 0 ..< t:
    var best = -1
    for j in 0 ..< t:
      if not inTree[j] and (best < 0 or key[j] < key[best]):
        best = j
    if key[best] == Inf:
      raise newException(NimNetNoPath, "terminal nodes are not connected")
    inTree[best] = true
    if link[best] >= 0: closureEdges.add((link[best], best))
    for j in 0 ..< t:
      if not inTree[j] and dmat[best * t + j] < key[j]:
        key[j] = dmat[best * t + j]
        link[j] = best
  # Union of the shortest paths, then its minimum spanning tree.
  var unionEdges = initTable[(int, int), float]()
  for (i, j) in closureEdges:
    var x = terms[j]
    while x != terms[i]:
      let p = preds[i][x]
      unionEdges[(min(p, x), max(p, x))] = predWs[i][x]
      x = p
  var edges = newSeqOfCap[(float, int, int)](unionEdges.len)
  for key, w in unionEdges.pairs:
    edges.add((w, key[0], key[1]))
  let mst = steinerKruskal(c.n, edges)
  var isTerminal = newSeq[bool](c.n)
  for x in terms: isTerminal[x] = true
  result = steinerPrune(c.n, mst, isTerminal)

proc steinerTree*[N](g: Graph[N], terminalNodes: HashSet[N],
                     heuristic = stmMehlhorn): Graph[N] =
  ## Approximate minimum-weight Steiner tree of ``g`` spanning
  ## ``terminalNodes``, using edge weights (``EdgeAttr.weight``).
  ##
  ## Both heuristics return a tree whose weight is at most
  ## ``2 (1 - 1/l)`` times the optimum, ``l`` being the number of leaves of
  ## an optimal tree, and whose leaves are all terminals:
  ##
  ## * ``stmMehlhorn`` (default, as in NetworkX 3.6): multi-source Dijkstra
  ##   Voronoi regions around the terminals, minimum spanning tree of the
  ##   region graph, expansion of the bridging paths. O(m + n log n).
  ## * ``stmKou``: minimum spanning tree of the metric closure of the
  ##   terminals, union of shortest paths, its minimum spanning tree, pruning
  ##   of non-terminal leaves. O(t (m + n log n) + t^2).
  ##
  ## The result contains the tree edges with their original attributes and
  ## their endpoints (with node attributes). With at most one terminal the
  ## result contains only the terminal(s). Self-loops are ignored.
  ##
  ## Raises ``NodeNotFound`` if a terminal is not in ``g``, ``NimNetNoPath``
  ## if the terminals are not in one connected component, and ``ValueError``
  ## for negative or non-finite edge weights.
  ##
  ## References: K. Mehlhorn, "A faster approximation algorithm for the
  ## Steiner problem in graphs", Information Processing Letters 27, 1988; L.
  ## Kou, G. Markowsky and L. Berman, "A fast algorithm for Steiner
  ## trees", Acta Informatica 15, 1981.
  for t in terminalNodes.items:
    if t notin g:
      raise newException(NodeNotFound, "terminal node not found in graph")
  let nodes = g.nodeSeq()
  var idx = initTable[N, int](max(1, nodes.len))
  for i, v in nodes:
    idx[v] = i
  let c = steinerCsr(g, nodes, idx)
  if terminalNodes.len <= 1:
    result = newGraph[N](g.name)
    for t in terminalNodes.items:
      result.addNode(t, g.getNodeAttr(t))
    return
  var terms = newSeqOfCap[int](terminalNodes.len)
  for t in terminalNodes.items:
    terms.add(idx[t])
  terms.sort()
  let treeEdges =
    case heuristic
    of stmMehlhorn: mehlhornCore(c, terms)
    of stmKou: kouCore(c, terms)
  var edges = newSeqOfCap[(N, N)](treeEdges.len)
  for (a, b) in treeEdges:
    edges.add((nodes[a], nodes[b]))
  result = g.edgeSubgraph(edges)

proc steinerTree*[N](g: Graph[N], terminalNodes: openArray[N],
                     heuristic = stmMehlhorn): Graph[N] =
  ## Overload of `steinerTree` taking the terminals as an array (duplicates
  ## are ignored).
  steinerTree(g, terminalNodes.toHashSet(), heuristic)

# =============================================================================
# Ramsey R(2,2) (#134)
# =============================================================================

proc ramseyR2*[N](g: Graph[N]): (HashSet[N], HashSet[N]) =
  ## Find a clique and independent set of the graph.
  ## Returns (clique, independent_set).
  var clique = initHashSet[N]()
  var indep = initHashSet[N]()
  var remaining = initHashSet[N]()
  for n in g.nodes:
    remaining.incl(n)
  while remaining.len > 0:
    var v: N
    for n in remaining:
      v = n; break
    remaining.excl(v)
    # Check if v connects to all current clique nodes
    var connectsToAll = true
    for c in clique:
      if not g.hasEdge(v, c):
        connectsToAll = false
        break
    if connectsToAll:
      clique.incl(v)
    else:
      indep.incl(v)
  result = (clique, indep)

# =============================================================================
# Max Cut Approximation (#134)
# =============================================================================

proc maxCut*[N](g: Graph[N]): (HashSet[N], HashSet[N]) =
  ## Approximate max cut using a greedy algorithm.
  ## Returns two sets that maximize the number of edges between them.
  var s1 = initHashSet[N]()
  var s2 = initHashSet[N]()
  for node in g.nodes:
    # Count edges to each side
    var toS1 = 0
    var toS2 = 0
    for nbr in g.neighbors(node):
      if nbr in s1: toS1.inc
      elif nbr in s2: toS2.inc
    if toS1 >= toS2:
      s2.incl(node)
    else:
      s1.incl(node)
  result = (s1, s2)

# =============================================================================
# Approximate Max Clique (#134)
# =============================================================================

proc approxMaxClique*[N](g: Graph[N]): HashSet[N] =
  ## Find an approximate maximum clique using a greedy approach.
  result = initHashSet[N]()
  # Sort nodes by degree (descending)
  var degNodes: seq[(int, N)]
  for n in g.nodes:
    degNodes.add((g.degree(n), n))
  degNodes.sort(proc(a, b: (int, N)): int =
    if a[0] > b[0]: -1
    elif a[0] < b[0]: 1
    else: 0)
  for (_, node) in degNodes:
    var fits = true
    for c in result:
      if not g.hasEdge(node, c):
        fits = false
        break
    if fits:
      result.incl(node)

# =============================================================================
# Approximate Average Clustering (#134)
# =============================================================================

proc approxAverageClusteringCoefficient*[N](g: Graph[N], trials: int = 1000, seed: int = 0): float =
  ## Approximate average clustering coefficient by sampling nodes.
  let n = g.numberOfNodes()
  if n == 0: return 0.0
  var rng = if seed != 0: initRand(seed) else: initRand()
  let nodes = g.nodeSeq()
  var totalCC = 0.0
  let sampleSize = min(trials, n)
  for _ in 0 ..< sampleSize:
    let node = nodes[rng.rand(n - 1)]
    let nbrs = g.neighborSeq(node)
    if nbrs.len < 2:
      continue
    var triangles = 0
    for i in 0 ..< nbrs.len:
      for j in i + 1 ..< nbrs.len:
        if g.hasEdge(nbrs[i], nbrs[j]):
          triangles.inc
    let pairs = nbrs.len * (nbrs.len - 1) div 2
    totalCC += float(triangles) / float(pairs)
  result = totalCC / float(sampleSize)

# =============================================================================
# Approximate Diameter (#134)
# =============================================================================

proc approxDiameter*[N](g: Graph[N]): int =
  ## Approximate the diameter using double-sweep BFS.
  if g.numberOfNodes() == 0: return 0
  # Start from a random node, BFS to find farthest, then BFS from there
  var startNode: N
  for n in g.nodes:
    startNode = n; break
  proc bfsFarthest(start: N): (N, int) =
    var dist = initTable[N, int]()
    dist[start] = 0
    var queue = initDeque[N]()
    queue.addLast(start)
    var farthest = start
    var maxDist = 0
    while queue.len > 0:
      let u = queue.popFirst()
      for v in g.neighbors(u):
        if v notin dist:
          dist[v] = dist[u] + 1
          queue.addLast(v)
          if dist[v] > maxDist:
            maxDist = dist[v]
            farthest = v
    (farthest, maxDist)
  let (far1, _) = bfsFarthest(startNode)
  let (_, diam) = bfsFarthest(far1)
  result = diam
