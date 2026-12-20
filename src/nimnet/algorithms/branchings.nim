## Optimum branchings and spanning arborescences
##
## A *branching* of a directed graph is a set of arcs in which every node has
## in-degree at most one and that contains no (directed) cycle, i.e. a forest
## of rooted out-trees. A *spanning arborescence* is a branching with exactly
## one root that reaches every node.
##
## All procedures use the O(m log n) implementation of the
## Chu–Liu/Edmonds algorithm due to Tarjan: every super-node keeps its incoming
## arcs in a mergeable leftist heap with lazy weight offsets, cycles are
## contracted with a union-find structure that supports rollback, and the
## contracted cycles are expanded again at the end (with the correction of
## Camerini, Fratta & Maffioli). Optimum branchings and arborescences without a
## fixed root are reduced to the rooted problem by adding a virtual super-root;
## the cost of the virtual arcs is kept as a separate lexicographic component,
## so no "big-M" constant (and no loss of floating-point precision) is needed.
##
## References:
## * Y.J. Chu and T.H. Liu, "On the shortest arborescence of a directed
##   graph", Scientia Sinica 14, 1965.
## * Jack Edmonds, "Optimum branchings", Journal of Research of the National
##   Bureau of Standards 71B, 1967.
## * R.E. Tarjan, "Finding optimum branchings", Networks 7, 1977.
## * P.M. Camerini, L. Fratta and F. Maffioli, "A note on finding optimum
##   branchings", Networks 9, 1979.
##
## Self-loops never belong to a branching and are ignored. Edge weights are
## read from ``EdgeAttr.weight`` and must be finite (otherwise ``ValueError``).
## The returned graphs contain every node of the input graph and copies of the
## selected arcs' ``EdgeAttr`` (weight and extra attributes).

import std/[tables, math]
import ../types
import ../digraph

type
  ArbCost = object
    ## Lexicographic arc cost: number of virtual arcs first, then weight.
    k: int
    w: float

  LeftistHeap = object
    ## Leftist heaps over arc indices with lazy additive offsets.
    key: seq[ArbCost]
    delta: seq[ArbCost]
    left, right, rank: seq[int]

  RollbackUnionFind = object
    parent: seq[int]               # negative size for roots
    history: seq[(int, int)]

  BranchingMode = enum
    bmMaxBranching, bmMinBranching, bmMaxArborescence, bmMinArborescence

func `<`(a, b: ArbCost): bool {.inline.} =
  a.k < b.k or (a.k == b.k and a.w < b.w)

func `+`(a, b: ArbCost): ArbCost {.inline.} =
  ArbCost(k: a.k + b.k, w: a.w + b.w)

func `-`(a, b: ArbCost): ArbCost {.inline.} =
  ArbCost(k: a.k - b.k, w: a.w - b.w)

func isZero(a: ArbCost): bool {.inline.} =
  a.k == 0 and a.w == 0.0

proc initLeftistHeap(costs: seq[ArbCost]): LeftistHeap =
  let m = costs.len
  result.key = costs
  result.delta = newSeq[ArbCost](m)
  result.left = newSeq[int](m)
  result.right = newSeq[int](m)
  result.rank = newSeq[int](m)
  for i in 0 ..< m:
    result.left[i] = -1
    result.right[i] = -1
    result.rank[i] = 1

proc pushDown(h: var LeftistHeap, x: int) {.inline.} =
  let d = h.delta[x]
  if not d.isZero:
    h.key[x] = h.key[x] + d
    let l = h.left[x]
    let r = h.right[x]
    if l >= 0: h.delta[l] = h.delta[l] + d
    if r >= 0: h.delta[r] = h.delta[r] + d
    h.delta[x] = ArbCost()

proc merge(h: var LeftistHeap, a, b: int): int =
  ## Merge two heaps. The recursion follows right spines, whose length is
  ## O(log m) in a leftist heap.
  if a < 0: return b
  if b < 0: return a
  h.pushDown(a)
  h.pushDown(b)
  var x = a
  var y = b
  if h.key[y] < h.key[x]: swap(x, y)
  h.right[x] = h.merge(h.right[x], y)
  let l = h.left[x]
  let r = h.right[x]
  if l < 0 or h.rank[l] < h.rank[r]:
    h.left[x] = r
    h.right[x] = l
  h.rank[x] = (if h.right[x] < 0: 1 else: h.rank[h.right[x]] + 1)
  result = x

proc initRollbackUnionFind(n: int): RollbackUnionFind =
  result.parent = newSeq[int](n)
  for i in 0 ..< n:
    result.parent[i] = -1

proc find(uf: RollbackUnionFind, x: int): int {.inline.} =
  result = x
  while uf.parent[result] >= 0:
    result = uf.parent[result]

proc time(uf: RollbackUnionFind): int {.inline.} = uf.history.len

proc rollback(uf: var RollbackUnionFind, t: int) =
  while uf.history.len > t:
    let (i, v) = uf.history.pop()
    uf.parent[i] = v

proc join(uf: var RollbackUnionFind, a, b: int): bool =
  var x = uf.find(a)
  var y = uf.find(b)
  if x == y: return false
  if uf.parent[x] > uf.parent[y]: swap(x, y)
  uf.history.add((x, uf.parent[x]))
  uf.history.add((y, uf.parent[y]))
  uf.parent[x] += uf.parent[y]
  uf.parent[y] = x
  true

proc optimumArborescence(nv, root: int; tails, heads: seq[int];
                         costs: seq[ArbCost]): seq[int] =
  ## Minimum-cost arborescence rooted at ``root`` on vertices ``0 ..< nv``.
  ## Returns, for every vertex, the index of its entering arc (-1 for the
  ## root), or an empty seq when some vertex is unreachable from ``root``.
  ## Tarjan's O(m log n) contraction algorithm.
  var h = initLeftistHeap(costs)
  var heap = newSeq[int](nv)
  for v in 0 ..< nv: heap[v] = -1
  for e in 0 ..< tails.len:
    heap[heads[e]] = h.merge(heap[heads[e]], e)
  var uf = initRollbackUnionFind(nv)
  var seen = newSeq[int](nv)
  for v in 0 ..< nv: seen[v] = -1
  seen[root] = root
  var path = newSeq[int](nv)
  var queue = newSeq[int](nv)
  var inEdge = newSeq[int](nv)
  for v in 0 ..< nv: inEdge[v] = -1
  # Contracted cycles: (super-node, union-find time, slice of cycleArcs).
  var cycles: seq[(int, int, int, int)]
  var cycleArcs: seq[int]
  for s in 0 ..< nv:
    var u = s
    var qi = 0
    while seen[u] < 0:
      # Cheapest arc entering the super-node u that does not start inside u.
      var chosen = -1
      while heap[u] >= 0:
        let top = heap[u]
        h.pushDown(top)
        let l = h.left[top]
        let r = h.right[top]
        if uf.find(tails[top]) == u:
          heap[u] = h.merge(l, r)   # arc internal to a contracted cycle
          continue
        let c = h.key[top]
        if l >= 0: h.delta[l] = h.delta[l] - c
        if r >= 0: h.delta[r] = h.delta[r] - c
        heap[u] = h.merge(l, r)
        chosen = top
        break
      if chosen < 0:
        return @[]
      queue[qi] = chosen
      path[qi] = u
      inc qi
      seen[u] = s
      u = uf.find(tails[chosen])
      if seen[u] == s:
        # Found a cycle: contract it into a single super-node.
        var cyc = -1
        let qEnd = qi
        let t = uf.time()
        while true:
          dec qi
          let w = path[qi]
          cyc = h.merge(cyc, heap[w])
          if not uf.join(u, w): break
        u = uf.find(u)
        heap[u] = cyc
        seen[u] = -1
        cycles.add((u, t, cycleArcs.len, qEnd - qi))
        for i in qi ..< qEnd:
          cycleArcs.add(queue[i])
    for i in 0 ..< qi:
      inEdge[uf.find(heads[queue[i]])] = queue[i]
  # Expand the contracted cycles, most recent first.
  for ci in countdown(cycles.high, 0):
    let (u, t, start, count) = cycles[ci]
    uf.rollback(t)
    let entering = inEdge[u]
    for i in start ..< start + count:
      let e = cycleArcs[i]
      inEdge[uf.find(heads[e])] = e
    inEdge[uf.find(heads[entering])] = entering
  inEdge[root] = -1
  result = inEdge

proc branchingImpl[N](g: DiGraph[N], mode: BranchingMode,
                      root: openArray[N]): DiGraph[N] =
  let nodes = g.nodeSeq()
  let n = nodes.len
  result = newDiGraph[N]()
  for v in nodes:
    result.addNode(v)
  let spanning = mode in {bmMaxArborescence, bmMinArborescence}
  if n == 0:
    if spanning:
      raise newException(NimNetPointlessConcept,
        "spanning arborescence is not defined for the null graph")
    return
  var idx = initTable[N, int](n)
  for i, v in nodes:
    idx[v] = i
  let hasRoot = root.len > 0
  var rootIdx = n
  if hasRoot:
    if root[0] notin idx:
      raise newException(NodeNotFound, "root node not found in graph")
    rootIdx = idx[root[0]]
  var tails, heads: seq[int]
  var costs: seq[ArbCost]
  for u, nbrs in g.adj.pairs:
    let iu = idx[u]
    for v, attr in nbrs.pairs:
      let w = attr.weight
      if classify(w) in {fcNan, fcInf, fcNegInf}:
        raise newException(ValueError, "branching edge weights must be finite")
      if u == v: continue
      let iv = idx[v]
      var c: float
      case mode
      of bmMaxBranching:
        if w <= 0.0: continue
        c = -w
      of bmMinBranching:
        if w >= 0.0: continue
        c = w
      of bmMaxArborescence:
        if hasRoot and iv == rootIdx: continue
        c = -w
      of bmMinArborescence:
        if hasRoot and iv == rootIdx: continue
        c = w
      tails.add(iu)
      heads.add(iv)
      costs.add(ArbCost(k: 0, w: c))
  let realArcs = tails.len
  var nv = n
  if not hasRoot:
    # Virtual super-root n with an arc to every node. For branchings the
    # virtual arcs are free; for spanning arborescences each one costs one
    # unit of the dominant lexicographic component.
    nv = n + 1
    let virtualCost = ArbCost(k: (if spanning: 1 else: 0), w: 0.0)
    for v in 0 ..< n:
      tails.add(n)
      heads.add(v)
      costs.add(virtualCost)
  let inEdge = optimumArborescence(nv, rootIdx, tails, heads, costs)
  if inEdge.len == 0:
    raise newException(NimNetUnfeasible,
      "no spanning arborescence rooted at the given root")
  if spanning and not hasRoot:
    var virtualUsed = 0
    for v in 0 ..< n:
      if inEdge[v] >= realArcs: inc virtualUsed
    if virtualUsed != 1:
      raise newException(NimNetUnfeasible, "no spanning arborescence in graph")
  for v in 0 ..< n:
    let e = inEdge[v]
    if e >= 0 and e < realArcs:
      let a = nodes[tails[e]]
      let b = nodes[heads[e]]
      result.addEdge(a, b, g.adj[a][b])

proc maximumBranching*[N](g: DiGraph[N]): DiGraph[N] =
  ## Return a maximum-weight branching of ``g`` (Edmonds 1967).
  ##
  ## The result contains every node of ``g`` and a set of arcs in which each
  ## node has in-degree at most one and that has no cycle, with the largest
  ## possible total weight. As in NetworkX ``maximum_branching``, arcs with
  ## weight ``<= 0`` are never selected (they cannot increase the weight), so
  ## the branching need not be spanning. Self-loops are ignored.
  ##
  ## Complexity: O(m log n) (Tarjan, "Finding optimum branchings",
  ## Networks 1977, with leftist heaps and rollback union-find).
  ## Raises ``ValueError`` for non-finite weights.
  ##
  ## References: J. Edmonds, "Optimum branchings", J. Res. NBS 71B, 1967;
  ## R.E. Tarjan, "Finding optimum branchings", Networks 7, 1977;
  ## Camerini, Fratta & Maffioli, Networks 9, 1979.
  branchingImpl(g, bmMaxBranching, newSeq[N]())

proc minimumBranching*[N](g: DiGraph[N]): DiGraph[N] =
  ## Return a minimum-weight branching of ``g``.
  ##
  ## Follows NetworkX ``minimum_branching`` semantics: the branching with the
  ## smallest total weight, so only arcs with negative weight can be selected
  ## (with all weights non-negative the result has no arcs). Self-loops are
  ## ignored. Complexity O(m log n). Raises ``ValueError`` for non-finite
  ## weights.
  ##
  ## Reference: J. Edmonds, "Optimum branchings", J. Res. NBS 71B, 1967;
  ## R.E. Tarjan, "Finding optimum branchings", Networks 7, 1977.
  branchingImpl(g, bmMinBranching, newSeq[N]())

proc maximumSpanningArborescence*[N](g: DiGraph[N]): DiGraph[N] =
  ## Return a maximum-weight spanning arborescence of ``g`` (any root).
  ##
  ## The root is chosen optimally. Raises ``NimNetUnfeasible`` if ``g`` has
  ## no spanning arborescence (NetworkX raises ``NetworkXException("No
  ## maximum spanning arborescence in G.")``), ``NimNetPointlessConcept`` for
  ## the null graph, and ``ValueError`` for non-finite weights.
  ## Self-loops are ignored. Complexity O(m log n).
  ##
  ## References: Chu & Liu, Scientia Sinica 1965; Edmonds, J. Res. NBS 1967;
  ## Tarjan, "Finding optimum branchings", Networks 1977.
  branchingImpl(g, bmMaxArborescence, newSeq[N]())

proc maximumSpanningArborescence*[N](g: DiGraph[N], root: N): DiGraph[N] =
  ## Return a maximum-weight spanning arborescence of ``g`` rooted at
  ## ``root``. Raises ``NodeNotFound`` if ``root`` is not in ``g`` and
  ## ``NimNetUnfeasible`` if some node is unreachable from ``root``.
  ## Complexity O(m log n) (Tarjan, Networks 1977).
  branchingImpl(g, bmMaxArborescence, [root])

proc minimumSpanningArborescence*[N](g: DiGraph[N]): DiGraph[N] =
  ## Return a minimum-weight spanning arborescence (directed MST) of ``g``.
  ##
  ## The root is chosen optimally. Raises ``NimNetUnfeasible`` if ``g`` has
  ## no spanning arborescence (NetworkX raises ``NetworkXException("No
  ## minimum spanning arborescence in G.")``), ``NimNetPointlessConcept`` for
  ## the null graph, and ``ValueError`` for non-finite weights.
  ## Self-loops are ignored. Complexity O(m log n).
  ##
  ## References: Chu & Liu, Scientia Sinica 1965; Edmonds, J. Res. NBS 1967;
  ## Tarjan, "Finding optimum branchings", Networks 1977.
  branchingImpl(g, bmMinArborescence, newSeq[N]())

proc minimumSpanningArborescence*[N](g: DiGraph[N], root: N): DiGraph[N] =
  ## Return a minimum-weight spanning arborescence of ``g`` rooted at
  ## ``root``. Raises ``NodeNotFound`` if ``root`` is not in ``g`` and
  ## ``NimNetUnfeasible`` if some node is unreachable from ``root``.
  ## Complexity O(m log n) (Tarjan, Networks 1977).
  branchingImpl(g, bmMinArborescence, [root])

func branchingWeight*[N](g: DiGraph[N]): float =
  ## Total weight of all arcs of ``g`` (e.g. of a branching returned by
  ## ``maximumBranching``). Equivalent to NetworkX ``branching_weight``.
  ## Complexity O(m).
  for _, nbrs in g.adj.pairs:
    for _, attr in nbrs.pairs:
      result += attr.weight
