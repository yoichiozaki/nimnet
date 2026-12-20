## Chordal graph algorithms for nimnet
##
## A graph is *chordal* (triangulated) if every cycle of length at least four
## has a chord. This module provides the linear-time vertex orderings used to
## recognize chordal graphs — Lexicographic Breadth-First Search (LexBFS) and
## Maximum Cardinality Search (MCS) — an O(n + m) chordality test, maximal
## clique enumeration and treewidth for chordal graphs, and a minimal
## triangulation (chordal completion) of arbitrary graphs.
##
## References:
## * D.J. Rose, R.E. Tarjan and G.S. Lueker, "Algorithmic aspects of vertex
##   elimination on graphs", SIAM Journal on Computing 5(2), 1976.
## * R.E. Tarjan and M. Yannakakis, "Simple linear-time algorithms to test
##   chordality of graphs, test acyclicity of hypergraphs, and selectively
##   reduce acyclic hypergraphs", SIAM Journal on Computing 13(3), 1984.
## * D.R. Fulkerson and O.A. Gross, "Incidence matrices and interval
##   graphs", Pacific Journal of Mathematics 15(3), 1965.
## * Anne Berry, J.R.S. Blair, P. Heggernes and B.W. Peyton, "Maximum
##   cardinality search for computing minimal triangulations of graphs",
##   Algorithmica 39, 2004.
##
## Self-loops are ignored by every procedure in this module.

import std/[tables, sets]
import ../types
import ../graph

type
  ChordalCsr = object
    ## Compressed adjacency of a simple undirected graph (self-loops removed).
    n: int
    start, nbr: seq[int]

proc toChordalCsr[N](g: Graph[N], nodes: seq[N]): ChordalCsr =
  let n = nodes.len
  var idx = initTable[N, int]()
  for i, v in nodes:
    idx[v] = i
  result.n = n
  result.start = newSeq[int](n + 1)
  result.nbr = newSeqOfCap[int](2 * g.numberOfEdges())
  for i, u in nodes:
    for v in g.adj[u].keys:
      if v != u:
        result.nbr.add(idx[v])
    result.start[i + 1] = result.nbr.len

proc indexOfNode[N](nodes: seq[N], source: N): int =
  for i, v in nodes:
    if v == source:
      return i
  raise newException(NodeNotFound, "source node not found in graph")

proc lexBfsCore(c: ChordalCsr, first: int): seq[int] =
  ## LexBFS by partition refinement. Classes are contiguous segments of
  ## ``order``; the class of neighbours split off a class is placed directly
  ## in front of it. O(n + m).
  let n = c.n
  result = newSeqOfCap[int](n)
  if n == 0: return
  var order = newSeq[int](n)
  var pos = newSeq[int](n)
  for i in 0 ..< n:
    order[i] = i
    pos[i] = i
  if first != 0:
    order[0] = first
    order[first] = 0
    pos[first] = 0
    pos[0] = first
  var cls = newSeq[int](n)
  var cstart = @[0]          # first unvisited position of every class
  var splitAt = @[-1]        # step in which the class was last split
  var splitTo = @[-1]        # class created by that split
  var visited = newSeq[bool](n)
  for head in 0 ..< n:
    let p = order[head]
    visited[p] = true
    inc cstart[cls[p]]
    result.add(p)
    for k in c.start[p] ..< c.start[p + 1]:
      let w = c.nbr[k]
      if visited[w]: continue
      let old = cls[w]
      var nc: int
      if splitAt[old] == head:
        nc = splitTo[old]
      else:
        nc = cstart.len
        cstart.add(cstart[old])
        splitAt.add(-1)
        splitTo.add(-1)
        splitAt[old] = head
        splitTo[old] = nc
      let target = cstart[old]
      let x = order[target]
      let pw = pos[w]
      order[target] = w
      pos[w] = target
      order[pw] = x
      pos[x] = pw
      inc cstart[old]
      cls[w] = nc

proc mcsCore(c: ChordalCsr, first: int): seq[int] =
  ## Maximum cardinality search with bucket lists. O(n + m).
  let n = c.n
  result = newSeqOfCap[int](n)
  if n == 0: return
  var weight = newSeq[int](n)
  var nxt = newSeq[int](n)
  var prv = newSeq[int](n)
  var head = newSeq[int](n)
  for i in 0 ..< n:
    head[i] = -1
  var visited = newSeq[bool](n)

  template link(v, b: int) =
    nxt[v] = head[b]
    prv[v] = -1
    if head[b] >= 0: prv[head[b]] = v
    head[b] = v

  template unlink(v, b: int) =
    if prv[v] >= 0: nxt[prv[v]] = nxt[v]
    else: head[b] = nxt[v]
    if nxt[v] >= 0: prv[nxt[v]] = prv[v]

  for v in countdown(n - 1, 0):
    if v != first:
      link(v, 0)
  link(first, 0)
  var maxW = 0
  for _ in 0 ..< n:
    while head[maxW] < 0:
      dec maxW
    let v = head[maxW]
    unlink(v, maxW)
    visited[v] = true
    result.add(v)
    for k in c.start[v] ..< c.start[v + 1]:
      let w = c.nbr[k]
      if visited[w]: continue
      unlink(w, weight[w])
      inc weight[w]
      link(w, weight[w])
      if weight[w] > maxW: maxW = weight[w]

proc isPerfectElimination(c: ChordalCsr, peo: seq[int]): bool =
  ## Tarjan–Yannakakis zero fill-in test of an elimination ordering. O(n + m).
  let n = c.n
  var posP = newSeq[int](n)
  for i, v in peo:
    posP[v] = i
  var follower = newSeq[int](n)
  var index = newSeq[int](n)
  for i in 0 ..< n:
    let w = peo[i]
    follower[w] = w
    index[w] = i
    for k in c.start[w] ..< c.start[w + 1]:
      let v = c.nbr[k]
      if posP[v] < i:
        index[v] = i
        if follower[v] == v: follower[v] = w
    for k in c.start[w] ..< c.start[w + 1]:
      let v = c.nbr[k]
      if posP[v] < i and index[follower[v]] < i:
        return false
  true

proc chordalPeo(c: ChordalCsr): seq[int] =
  ## Reverse MCS order, which is a perfect elimination ordering iff the
  ## graph is chordal; empty when the graph is not chordal.
  let visit = mcsCore(c, 0)
  result = newSeq[int](visit.len)
  for i, v in visit:
    result[visit.high - i] = v
  if not isPerfectElimination(c, result):
    result.setLen(0)

proc laterNeighbourCounts(c: ChordalCsr, peo: seq[int]):
    tuple[posP, follower, count: seq[int]] =
  let n = c.n
  result.posP = newSeq[int](n)
  result.follower = newSeq[int](n)
  result.count = newSeq[int](n)
  for i, v in peo:
    result.posP[v] = i
  for v in 0 ..< n:
    result.follower[v] = -1
    for k in c.start[v] ..< c.start[v + 1]:
      let u = c.nbr[k]
      if result.posP[u] > result.posP[v]:
        inc result.count[v]
        if result.follower[v] < 0 or result.posP[u] < result.posP[result.follower[v]]:
          result.follower[v] = u

proc lexBfsOrdering*[N](g: Graph[N]): seq[N] =
  ## Lexicographic breadth-first search ordering (visit order) of ``g``.
  ##
  ## Implemented by partition refinement in O(n + m). The search starts at the
  ## first node of ``g.nodes``; ties are broken deterministically. Every
  ## connected component is visited. For a chordal graph the reverse of the
  ## returned order is a perfect elimination ordering.
  ##
  ## Reference: D. J. Rose, R. E. Tarjan and G. S. Lueker, "Algorithmic
  ## aspects of vertex elimination on graphs", SIAM J. Comput. 5, 1976.
  let nodes = g.nodeSeq()
  let order = lexBfsCore(toChordalCsr(g, nodes), 0)
  result = newSeq[N](order.len)
  for i, v in order:
    result[i] = nodes[v]

proc lexBfsOrdering*[N](g: Graph[N], source: N): seq[N] =
  ## LexBFS ordering of ``g`` starting at ``source``. Raises ``NodeNotFound``
  ## if ``source`` is not in ``g``. O(n + m). See ``lexBfsOrdering(g)``.
  let nodes = g.nodeSeq()
  let first = indexOfNode(nodes, source)
  let order = lexBfsCore(toChordalCsr(g, nodes), first)
  result = newSeq[N](order.len)
  for i, v in order:
    result[i] = nodes[v]

proc maximumCardinalitySearch*[N](g: Graph[N]): seq[N] =
  ## Maximum cardinality search ordering (visit order) of ``g``: every step
  ## visits an unvisited node with the largest number of visited neighbours.
  ##
  ## O(n + m) with bucket lists. Starts at the first node of ``g.nodes``;
  ## ties are broken deterministically. For a chordal graph the reverse of the
  ## returned order is a perfect elimination ordering.
  ##
  ## Reference: R. E. Tarjan and M. Yannakakis, "Simple linear-time
  ## algorithms to test chordality of graphs, test acyclicity of hypergraphs,
  ## and selectively reduce acyclic hypergraphs", SIAM J. Comput. 13, 1984.
  let nodes = g.nodeSeq()
  let order = mcsCore(toChordalCsr(g, nodes), 0)
  result = newSeq[N](order.len)
  for i, v in order:
    result[i] = nodes[v]

proc maximumCardinalitySearch*[N](g: Graph[N], source: N): seq[N] =
  ## Maximum cardinality search ordering of ``g`` starting at ``source``.
  ## Raises ``NodeNotFound`` if ``source`` is not in ``g``. O(n + m).
  let nodes = g.nodeSeq()
  let first = indexOfNode(nodes, source)
  let order = mcsCore(toChordalCsr(g, nodes), first)
  result = newSeq[N](order.len)
  for i, v in order:
    result[i] = nodes[v]

# =============================================================================
# Perfect Elimination Ordering
# =============================================================================

proc perfectEliminationOrder*[N](g: Graph[N]): seq[N] =
  ## Compute a perfect elimination ordering of ``g`` (the reverse of a maximum
  ## cardinality search order). Every node's neighbours that come later in
  ## the ordering form a clique.
  ##
  ## Returns an empty seq if the graph is not chordal (and for the null
  ## graph). O(n + m).
  ##
  ## Reference: Tarjan & Yannakakis, SIAM J. Comput. 13, 1984.
  let nodes = g.nodeSeq()
  let peo = chordalPeo(toChordalCsr(g, nodes))
  result = newSeq[N](peo.len)
  for i, v in peo:
    result[i] = nodes[v]

# =============================================================================
# Is Chordal
# =============================================================================

proc isChordal*[N](g: Graph[N]): bool =
  ## Return true if every cycle of length at least four in ``g`` has a chord.
  ##
  ## Runs maximum cardinality search and the Tarjan–Yannakakis zero fill-in
  ## test on the resulting elimination ordering: O(n + m). Graphs with at
  ## most three nodes are chordal.
  ##
  ## Reference: R. E. Tarjan and M. Yannakakis, SIAM J. Comput. 13, 1984.
  let n = g.numberOfNodes()
  if n <= 3: return true
  let nodes = g.nodeSeq()
  let c = toChordalCsr(g, nodes)
  let visit = mcsCore(c, 0)
  var peo = newSeq[int](n)
  for i, v in visit:
    peo[n - 1 - i] = v
  result = isPerfectElimination(c, peo)

# =============================================================================
# Chordal Graph Cliques
# =============================================================================

proc chordalGraphCliques*[N](g: Graph[N]): seq[HashSet[N]] =
  ## Return the maximal cliques of a chordal graph.
  ##
  ## For a perfect elimination ordering, every maximal clique has the form
  ## ``{v} + later neighbours of v``; such a set is not maximal exactly when
  ## some node ``u`` has ``v`` as its first later neighbour and one more later
  ## neighbour than ``v``. Isolated nodes are returned as singleton cliques.
  ## O(n + m + output size).
  ##
  ## Raises ``NimNetError`` if ``g`` is not chordal (as NetworkX
  ## ``chordal_graph_cliques`` does).
  ##
  ## Reference: D. R. Fulkerson and O. A. Gross, Pacific J. Math. 15, 1965;
  ## Tarjan & Yannakakis, SIAM J. Comput. 13, 1984.
  let nodes = g.nodeSeq()
  let n = nodes.len
  if n == 0: return @[]
  let c = toChordalCsr(g, nodes)
  let peo = chordalPeo(c)
  if peo.len != n:
    raise newException(NimNetError, "input graph is not chordal")
  let info = laterNeighbourCounts(c, peo)
  var nonMaximal = newSeq[bool](n)
  for u in 0 ..< n:
    let f = info.follower[u]
    if f >= 0 and info.count[u] == info.count[f] + 1:
      nonMaximal[f] = true
  for v in peo:
    if nonMaximal[v]: continue
    var clique = initHashSet[N]()
    clique.incl(nodes[v])
    for k in c.start[v] ..< c.start[v + 1]:
      let u = c.nbr[k]
      if info.posP[u] > info.posP[v]:
        clique.incl(nodes[u])
    result.add(clique)

proc chordalGraphTreewidth*[N](g: Graph[N]): int =
  ## Treewidth of a chordal graph: the size of its largest clique minus one.
  ## Returns -1 for the null graph. O(n + m).
  ##
  ## Raises ``NimNetError`` if ``g`` is not chordal (as NetworkX
  ## ``chordal_graph_treewidth`` does).
  ##
  ## Reference: Tarjan & Yannakakis, SIAM J. Comput. 13, 1984.
  let nodes = g.nodeSeq()
  let n = nodes.len
  if n == 0: return -1
  let c = toChordalCsr(g, nodes)
  let peo = chordalPeo(c)
  if peo.len != n:
    raise newException(NimNetError, "input graph is not chordal")
  let info = laterNeighbourCounts(c, peo)
  result = 0
  for v in 0 ..< n:
    result = max(result, info.count[v])

# =============================================================================
# Complete to Chordal (minimal triangulation)
# =============================================================================

proc mcsMFill(c: ChordalCsr): seq[(int, int)] =
  ## Fill edges of the MCS-M minimal triangulation. Every step runs a
  ## bucket-based minimax search, so the total time is O(n (n + m)).
  let n = c.n
  var weight = newSeq[int](n)
  var numbered = newSeq[bool](n)
  var reach = newSeq[int](n)
  var reachStamp = newSeq[int](n)
  var doneStamp = newSeq[int](n)
  var buckets = newSeq[seq[int]](n + 1)
  var touched: seq[int]
  var raised: seq[int]
  for step in 1 .. n:
    var z = -1
    for v in 0 ..< n:
      if not numbered[v] and (z < 0 or weight[v] > weight[z]):
        z = v
    numbered[z] = true
    touched.setLen(0)
    # reach[y] = min over z-y paths through unnumbered nodes of the largest
    # weight of an internal node (-1 for neighbours of z).
    for k in c.start[z] ..< c.start[z + 1]:
      let y = c.nbr[k]
      if numbered[y]: continue
      reach[y] = -1
      reachStamp[y] = step
      touched.add(y)
      buckets[0].add(y)
    for b in 0 .. n:
      var bi = 0
      while bi < buckets[b].len:
        let y = buckets[b][bi]
        inc bi
        if doneStamp[y] == step or reach[y] + 1 != b: continue
        doneStamp[y] = step
        let through = max(reach[y], weight[y])
        for k in c.start[y] ..< c.start[y + 1]:
          let x = c.nbr[k]
          if numbered[x] or doneStamp[x] == step: continue
          if reachStamp[x] != step:
            reachStamp[x] = step
            reach[x] = high(int)
            touched.add(x)
          if through < reach[x]:
            reach[x] = through
            buckets[through + 1].add(x)
      buckets[b].setLen(0)
    raised.setLen(0)
    for y in touched:
      if reach[y] < weight[y]:
        raised.add(y)
        if reach[y] >= 0:
          result.add((z, y))
    for y in raised:
      inc weight[y]

proc completeToChordal*[N](g: Graph[N]): (Graph[N], seq[(N, N)]) =
  ## Return a chordal completion (triangulation) of ``g`` and the added fill
  ## edges.
  ##
  ## Uses MCS-M, which produces a *minimal* triangulation: no proper subset
  ## of the fill edges yields a chordal graph (not necessarily a minimum
  ## one). Chordal inputs are detected in O(n + m) and returned unchanged with
  ## no fill edges. The returned graph is a copy of ``g`` (attributes are
  ## preserved) plus the fill edges with default attributes.
  ##
  ## Complexity: O(n (n + m)).
  ##
  ## Reference: A. Berry, J. R. S. Blair, P. Heggernes and B. W. Peyton,
  ## "Maximum cardinality search for computing minimal triangulations of
  ## graphs", Algorithmica 39, 2004.
  var h = g.copy()
  var fillEdges = newSeq[(N, N)]()
  if isChordal(g):
    return (h, fillEdges)
  let nodes = g.nodeSeq()
  let c = toChordalCsr(g, nodes)
  for (a, b) in mcsMFill(c):
    h.addEdge(nodes[a], nodes[b])
    fillEdges.add((nodes[a], nodes[b]))
  result = (h, fillEdges)
