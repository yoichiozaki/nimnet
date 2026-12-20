## Tree decompositions and treewidth
##
## A *tree decomposition* of a graph ``G`` is a tree whose nodes carry
## *bags* (sets of vertices of ``G``) such that every vertex and every edge of
## ``G`` is contained in some bag and, for every vertex, the bags containing
## it form a connected subtree. Its *width* is the largest bag size minus one;
## the *treewidth* of ``G`` is the minimum width over all decompositions.
##
## Every elimination ordering of the vertices induces a tree decomposition of
## the same width; this module derives decompositions from orderings
## (symbolic elimination with redundant-bag absorption), computes orderings
## with the greedy min-degree and min-fill-in heuristics, and computes the
## exact treewidth of small graphs with the ``O*(2^n)`` dynamic program of
## Bodlaender et al.
##
## References:
## * H.L. Bodlaender and A.M.C.A. Koster, "Treewidth computations I.
##   Upper bounds", Information and Computation 208(3), 2010.
## * H.L. Bodlaender and A.M.C.A. Koster, "Treewidth computations II.
##   Lower bounds", Information and Computation 209(7), 2011.
## * H.L. Bodlaender, F.V. Fomin, A.M.C.A. Koster, D. Kratsch and
##   D.M. Thilikos, "On exact algorithms for treewidth", ACM Transactions on
##   Algorithms 9(1), 2012.
##
## Self-loops never affect treewidth and are ignored by every procedure.

import std/[tables, sets, heapqueue, bitops]
import ../types
import ../graph

type
  TreeDecompositionResult*[N] = tuple
    ## A tree decomposition: decomposition node ``i`` of ``tree`` carries the
    ## bag ``bags[i]``; ``width`` is the largest bag size minus one (-1 for
    ## the null graph).
    width: int
    bags: seq[HashSet[N]]
    tree: Graph[int]

const exactTreewidthMaxComponent = 20

# =============================================================================
# Index-based helpers
# =============================================================================

proc tdAdjacency[N](g: Graph[N], nodes: seq[N],
                    idx: Table[N, int]): seq[HashSet[int]] =
  result = newSeq[HashSet[int]](nodes.len)
  for i, u in nodes:
    result[i] = initHashSet[int]()
    for v in g.adj[u].keys:
      if v != u:
        result[i].incl(idx[v])

proc tdIndex[N](nodes: seq[N]): Table[N, int] =
  result = initTable[N, int](max(1, nodes.len))
  for i, v in nodes:
    result[v] = i

proc fillInOf(adj: seq[HashSet[int]], v: int): int =
  ## Number of non-adjacent pairs of neighbours of ``v``.
  var nb = newSeqOfCap[int](adj[v].len)
  for u in adj[v]:
    nb.add(u)
  for i in 0 ..< nb.len:
    for j in i + 1 ..< nb.len:
      if nb[j] notin adj[nb[i]]:
        inc result

proc greedyEliminationOrder(adjIn: seq[HashSet[int]], minFill: bool): seq[int] =
  ## Greedy elimination ordering: repeatedly eliminate a vertex of minimum
  ## degree (or minimum fill-in, ties by degree) and turn its neighbourhood
  ## into a clique. Stops early once the remaining graph is complete.
  ##
  ## For min-fill-in the number of edges inside every neighbourhood
  ## (``inner``) is maintained incrementally: adding an edge ``ab`` raises it
  ## for ``a``, ``b`` and their common neighbours, so each fill edge costs
  ## O(min(deg a, deg b)) instead of recomputing fill-in values from scratch.
  var adj = adjIn
  let n = adj.len
  result = newSeqOfCap[int](n)
  var eliminated = newSeq[bool](n)
  var m = 0
  for v in 0 ..< n:
    m += adj[v].len
  m = m div 2
  var rem = n
  var stamp = newSeq[int](n)
  var inner = newSeq[int](n)
  var heap = initHeapQueue[(int, int, int, int)]()
  for v in 0 ..< n:
    let d = adj[v].len
    if minFill:
      let f = fillInOf(adj, v)
      inner[v] = d * (d - 1) div 2 - f
      heap.push((f, d, v, 0))
    else:
      heap.push((d, 0, v, 0))
  var mark = newSeq[int](n)
  var epoch = 0
  var touched: seq[int]
  while rem > 0:
    if m == rem * (rem - 1) div 2:
      for v in 0 ..< n:
        if not eliminated[v]:
          result.add(v)
      break
    var v = -1
    while heap.len > 0:
      let e = heap.pop()
      if not eliminated[e[2]] and stamp[e[2]] == e[3]:
        v = e[2]
        break
    inc epoch
    touched.setLen(0)
    var nb = newSeqOfCap[int](adj[v].len)
    for u in adj[v]:
      nb.add(u)
      mark[u] = epoch
      touched.add(u)
    for i in 0 ..< nb.len:
      for j in i + 1 ..< nb.len:
        let a = nb[i]
        let b = nb[j]
        if b notin adj[a]:
          if minFill:
            let (s, t) = (if adj[a].len <= adj[b].len: (a, b) else: (b, a))
            var common = 0
            for w in adj[s]:
              if w in adj[t]:
                inc common
                inc inner[w]
                if mark[w] != epoch:
                  mark[w] = epoch
                  touched.add(w)
            inner[a] += common
            inner[b] += common
          adj[a].incl(b)
          adj[b].incl(a)
          inc m
    for u in nb:
      adj[u].excl(v)
      inner[u] -= nb.len - 1
    m -= nb.len
    adj[v] = initHashSet[int]()
    eliminated[v] = true
    dec rem
    result.add(v)
    for x in touched:
      if eliminated[x]: continue
      inc stamp[x]
      let d = adj[x].len
      if minFill:
        heap.push((d * (d - 1) div 2 - inner[x], d, x, stamp[x]))
      else:
        heap.push((d, 0, x, stamp[x]))

proc contractionDegeneracy(adjIn: seq[HashSet[int]]): int =
  ## Treewidth lower bound MMD+ (min-d): repeatedly contract a minimum-degree
  ## vertex into its minimum-degree neighbour; the largest minimum degree
  ## seen is a lower bound because treewidth is minor-monotone.
  ## (Bodlaender & Koster, Information and Computation 209, 2011.)
  var adj = adjIn
  let n = adj.len
  var alive = newSeq[bool](n)
  var heap = initHeapQueue[(int, int)]()
  for v in 0 ..< n:
    alive[v] = true
    heap.push((adj[v].len, v))
  var count = n
  while count >= 2 and heap.len > 0:
    let (d, v) = heap.pop()
    if not alive[v] or d != adj[v].len: continue
    result = max(result, d)
    alive[v] = false
    dec count
    if d == 0: continue
    var u = -1
    for w in adj[v]:
      if u < 0 or adj[w].len < adj[u].len or (adj[w].len == adj[u].len and w < u):
        u = w
    adj[u].excl(v)
    for w in adj[v]:
      if w == u: continue
      adj[w].excl(v)
      adj[w].incl(u)
      adj[u].incl(w)
      heap.push((adj[w].len, w))
    heap.push((adj[u].len, u))
    adj[v] = initHashSet[int]()

type SymbolicElimination = object
  nplus: seq[seq[int]]   # higher neighbours in the filled graph
  parent: seq[int]       # elimination-tree parent (-1 for roots)
  width: int

proc symbolicElimination(adj: seq[HashSet[int]], order: seq[int]): SymbolicElimination =
  ## Filled-graph higher adjacencies via the elimination tree:
  ## N+(v) = (later neighbours of v) + (N+(c) - v for children c of v).
  ## Runs in O(n + m + sum |N+(v)|) time.
  let n = adj.len
  var pos = newSeq[int](n)
  for i, v in order:
    pos[v] = i
  result.nplus = newSeq[seq[int]](n)
  result.parent = newSeq[int](n)
  result.width = -1
  var children = newSeq[seq[int]](n)
  var mark = newSeq[int](n)
  for v in 0 ..< n:
    mark[v] = -1
  for i, v in order:
    mark[v] = i
    var lst: seq[int]
    for u in adj[v]:
      if pos[u] > i and mark[u] != i:
        mark[u] = i
        lst.add(u)
    for c in children[v]:
      for u in result.nplus[c]:
        if mark[u] != i:
          mark[u] = i
          lst.add(u)
    var p = -1
    for u in lst:
      if p < 0 or pos[u] < pos[p]:
        p = u
    result.parent[v] = p
    if p >= 0:
      children[p].add(v)
    result.width = max(result.width, lst.len)
    result.nplus[v] = lst

proc findGroup(grp: var seq[int], x: int): int =
  var r = x
  while grp[r] != r:
    r = grp[r]
  var c = x
  while grp[c] != r:
    let nx = grp[c]
    grp[c] = r
    c = nx
  r

proc decompositionFromOrder[N](nodes: seq[N], adj: seq[HashSet[int]],
                               order: seq[int]): TreeDecompositionResult[N] =
  let n = nodes.len
  result.tree = newGraph[int]()
  if n == 0:
    result.width = -1
    result.bags = @[initHashSet[N]()]
    result.tree.addNode(0)
    return
  let se = symbolicElimination(adj, order)
  result.width = se.width
  # Absorb a parent bag into a child bag that contains it, which happens
  # exactly when |N+(child)| = |N+(parent)| + 1.
  var grp = newSeq[int](n)
  for v in 0 ..< n:
    grp[v] = v
  var absorbed = newSeq[bool](n)
  for v in order:
    let p = se.parent[v]
    if p >= 0 and not absorbed[p] and se.nplus[v].len == se.nplus[p].len + 1:
      absorbed[p] = true
      grp[findGroup(grp, p)] = findGroup(grp, v)
  var bagIndex = newSeq[int](n)
  for v in 0 ..< n:
    bagIndex[v] = -1
  for v in order:
    let r = findGroup(grp, v)
    if bagIndex[r] < 0:
      bagIndex[r] = result.bags.len
      var bag = initHashSet[N]()
      bag.incl(nodes[r])
      for u in se.nplus[r].items:
        bag.incl(nodes[u])
      result.bags.add(bag)
      result.tree.addNode(bagIndex[r])
  var lastRoot = -1
  for v in order:
    let a = bagIndex[findGroup(grp, v)]
    let p = se.parent[v]
    if p >= 0:
      let b = bagIndex[findGroup(grp, p)]
      if a != b:
        result.tree.addEdge(a, b)
    else:
      if lastRoot >= 0:
        result.tree.addEdge(lastRoot, a)
      lastRoot = a

# =============================================================================
# Public API
# =============================================================================

proc treeDecomposition*[N](g: Graph[N], ordering: openArray[N]): TreeDecompositionResult[N] =
  ## Tree decomposition induced by the elimination ordering ``ordering``
  ## (a permutation of the nodes of ``g``).
  ##
  ## Eliminating the nodes in this order, the bag of node ``v`` is ``v`` plus
  ## its neighbours at elimination time; it is attached to the bag of the
  ## first of those neighbours to be eliminated. Bags contained in a
  ## neighbouring bag are absorbed and the trees of different connected
  ## components are chained together. ``width`` is the width of the
  ## ordering. The null graph yields width -1 and a single empty bag.
  ##
  ## Complexity: O(n + m + sum of bag sizes) plus hashing of the bags.
  ##
  ## Raises ``NodeNotFound`` for an unknown node and ``ValueError`` if
  ## ``ordering`` is not a permutation of the nodes.
  ##
  ## Reference: H. L. Bodlaender and A. M. C. A. Koster, "Treewidth
  ## computations I. Upper bounds", Information and Computation 208, 2010.
  let nodes = g.nodeSeq()
  let idx = tdIndex(nodes)
  if ordering.len != nodes.len:
    raise newException(ValueError, "ordering must contain every node exactly once")
  var order = newSeq[int](nodes.len)
  var seen = newSeq[bool](nodes.len)
  for i, v in ordering:
    if v notin idx:
      raise newException(NodeNotFound, "ordering contains a node not in the graph")
    let j = idx[v]
    if seen[j]:
      raise newException(ValueError, "ordering must contain every node exactly once")
    seen[j] = true
    order[i] = j
  result = decompositionFromOrder(nodes, tdAdjacency(g, nodes, idx), order)

proc treewidthMinDegree*[N](g: Graph[N]): TreeDecompositionResult[N] =
  ## Treewidth upper bound and tree decomposition from the greedy
  ## minimum-degree elimination heuristic (NetworkX
  ## ``treewidth_min_degree``). ``width`` is at least the treewidth.
  ##
  ## Complexity: O(n log n + sum over eliminations of deg^2) expected.
  ##
  ## Reference: Bodlaender & Koster, "Treewidth computations I. Upper
  ## bounds", Information and Computation 208, 2010.
  let nodes = g.nodeSeq()
  let adj = tdAdjacency(g, nodes, tdIndex(nodes))
  result = decompositionFromOrder(nodes, adj, greedyEliminationOrder(adj, false))

proc treewidthMinFillIn*[N](g: Graph[N]): TreeDecompositionResult[N] =
  ## Treewidth upper bound and tree decomposition from the greedy
  ## minimum-fill-in elimination heuristic (NetworkX
  ## ``treewidth_min_fill_in``): eliminate a node whose neighbourhood needs
  ## the fewest fill edges to become a clique (ties: smaller degree).
  ## ``width`` is at least the treewidth; on chordal graphs it is exact.
  ##
  ## Fill-in values are maintained incrementally (each fill edge ``ab``
  ## updates the counts of ``a``, ``b`` and their common neighbours), giving
  ## O(sum over eliminations of deg^2 + sum over fill edges of
  ## min(deg a, deg b)) expected time plus heap operations.
  ##
  ## Reference: Bodlaender & Koster, "Treewidth computations I. Upper
  ## bounds", Information and Computation 208, 2010.
  let nodes = g.nodeSeq()
  let adj = tdAdjacency(g, nodes, tdIndex(nodes))
  result = decompositionFromOrder(nodes, adj, greedyEliminationOrder(adj, true))

proc exactComponentOrder(adjL: seq[HashSet[int]], ub: int,
                         ubOrder: seq[int]): seq[int] =
  ## Bodlaender et al. dynamic program
  ## TW(S + v) = min over v of max(TW(S), Q(S, v)), where Q(S, v) counts the
  ## vertices outside S + v reachable from v through S. States whose value
  ## reaches the upper bound ``ub`` are pruned; ``ubOrder`` is returned if
  ## nothing better than ``ub`` exists.
  let k = adjL.len
  var adjM = newSeq[int](k)
  for i in 0 ..< k:
    for j in adjL[i]:
      adjM[i] = adjM[i] or (1 shl j)
  let full = (1 shl k) - 1
  const unset = 127'i8
  var tw = newSeq[int8](full + 1)
  var choice = newSeq[int8](full + 1)
  for s in 1 .. full:
    tw[s] = unset
  tw[0] = -1
  var comps, compNbr: seq[int]
  for s in 0 ..< full:
    let cur = int(tw[s])
    if cur == int(unset): continue
    comps.setLen(0)
    compNbr.setLen(0)
    var rest = s
    while rest != 0:
      let first = 1 shl countTrailingZeroBits(rest)
      var comp = first
      var frontier = first
      var nbr = 0
      while frontier != 0:
        let u = countTrailingZeroBits(frontier)
        frontier = frontier and not (1 shl u)
        nbr = nbr or adjM[u]
        let nb = adjM[u] and s and not comp
        comp = comp or nb
        frontier = frontier or nb
      comps.add(comp)
      compNbr.add(nbr)
      rest = rest and not comp
    for v in 0 ..< k:
      let bit = 1 shl v
      if (s and bit) != 0: continue
      var reach = adjM[v]
      for j in 0 ..< comps.len:
        if (comps[j] and adjM[v]) != 0:
          reach = reach or compNbr[j]
      let val = max(cur, countSetBits(reach and not s and not bit))
      if val >= ub: continue
      let t = s or bit
      if val < int(tw[t]):
        tw[t] = int8(val)
        choice[t] = int8(v)
  if tw[full] == unset:
    return ubOrder
  result = newSeq[int](k)
  var s = full
  for p in countdown(k - 1, 0):
    let v = int(choice[s])
    result[p] = v
    s = s and not (1 shl v)

proc treewidthExact*[N](g: Graph[N]): TreeDecompositionResult[N] =
  ## Exact treewidth together with an optimal tree decomposition.
  ##
  ## Each connected component is solved separately: if the min-fill-in upper
  ## bound matches the MMD+ (contraction degeneracy) lower bound the
  ## heuristic decomposition is optimal; otherwise the ``O*(2^k)`` dynamic
  ## program over vertex subsets of Bodlaender et al. is run (O(2^k k^2)
  ## time, O(2^k) memory), pruned by the upper bound.
  ##
  ## Raises ``ValueError`` if the dynamic program is needed for a connected
  ## component with more than 20 nodes. Trees, chordal graphs and other
  ## graphs where the bounds meet are solved at any size.
  ##
  ## Reference: H.L. Bodlaender, F.V. Fomin, A.M.C.A. Koster, D. Kratsch
  ## and D.M. Thilikos, "On exact algorithms for treewidth",
  ## ACM Transactions on Algorithms 9(1), 2012.
  let nodes = g.nodeSeq()
  let n = nodes.len
  let adj = tdAdjacency(g, nodes, tdIndex(nodes))
  var compOf = newSeq[int](n)
  for v in 0 ..< n:
    compOf[v] = -1
  var order = newSeqOfCap[int](n)
  var local = newSeq[int](n)
  for s in 0 ..< n:
    if compOf[s] >= 0: continue
    var members = @[s]
    compOf[s] = s
    var head = 0
    while head < members.len:
      let u = members[head]
      inc head
      for w in adj[u].items:
        if compOf[w] < 0:
          compOf[w] = s
          members.add(w)
    let k = members.len
    for i, v in members:
      local[v] = i
    var adjL = newSeq[HashSet[int]](k)
    for i, v in members:
      adjL[i] = initHashSet[int]()
      for w in adj[v].items:
        adjL[i].incl(local[w])
    var localOrder = greedyEliminationOrder(adjL, true)
    let ub = symbolicElimination(adjL, localOrder).width
    if contractionDegeneracy(adjL) < ub:
      if k > exactTreewidthMaxComponent:
        raise newException(ValueError,
          "treewidthExact supports connected components of at most 20 nodes")
      localOrder = exactComponentOrder(adjL, ub, localOrder)
    for x in localOrder:
      order.add(members[x])
  result = decompositionFromOrder(nodes, adj, order)

proc treewidthUpperBound*[N](g: Graph[N]): int =
  ## Upper bound on the treewidth from the min-degree heuristic (the width
  ## of `treewidthMinDegree`); 0 for the null graph.
  if g.numberOfNodes() == 0:
    return 0
  let nodes = g.nodeSeq()
  let adj = tdAdjacency(g, nodes, tdIndex(nodes))
  result = symbolicElimination(adj, greedyEliminationOrder(adj, false)).width

proc treeDecomposition*[N](g: Graph[N]): (Graph[int], Table[int, HashSet[N]]) =
  ## Tree decomposition from min-degree elimination (see
  ## `treewidthMinDegree`), returned as ``(tree, bags)`` where ``bags`` maps
  ## each node of ``tree`` to its bag. The null graph yields an empty tree.
  var bags = initTable[int, HashSet[N]]()
  if g.numberOfNodes() == 0:
    return (newGraph[int](), bags)
  let td = treewidthMinDegree(g)
  for i, b in td.bags:
    bags[i] = b
  result = (td.tree, bags)

# =============================================================================
# Validation
# =============================================================================

proc validDecomposition[N](g: Graph[N], bagIds: seq[int],
                           bags: seq[HashSet[N]], tree: Graph[int]): bool =
  let k = bags.len
  if k == 0:
    return g.numberOfNodes() == 0
  if tree.numberOfNodes() != k or tree.numberOfEdges() != k - 1:
    return false
  var slot = initTable[int, int](k)
  for i, id in bagIds:
    if id notin tree or id in slot:
      return false
    slot[id] = i
  # Connectivity of the tree (k nodes, k - 1 edges, connected => tree).
  var seen = newSeq[bool](k)
  var stack = @[0]
  seen[0] = true
  var reached = 1
  while stack.len > 0:
    let a = stack.pop()
    for nb in tree.neighbors(bagIds[a]):
      if nb == bagIds[a]:
        return false
      let b = slot[nb]
      if not seen[b]:
        seen[b] = true
        inc reached
        stack.add(b)
  if reached != k:
    return false
  var occurrences = initTable[N, seq[int]]()
  for i, bag in bags:
    for v in bag.items:
      if v notin g:
        return false
      occurrences.mgetOrPut(v, @[]).add(i)
  for v in g.nodes:
    if v notin occurrences:
      return false
  for (u, v) in g.edges:
    if u == v: continue
    let ou = occurrences[u]
    let ov = occurrences[v]
    var covered = false
    if ou.len <= ov.len:
      for i in ou:
        if v in bags[i]:
          covered = true
          break
    else:
      for i in ov:
        if u in bags[i]:
          covered = true
          break
    if not covered:
      return false
  # Running intersection: the bags containing v induce a subtree, i.e. the
  # number of tree edges inside them is one less than their number.
  var sharedEdges = initTable[N, int]()
  for (x, y) in tree.edges:
    let a = bags[slot[x]]
    let b = bags[slot[y]]
    if a.len <= b.len:
      for v in a.items:
        if v in b: sharedEdges.mgetOrPut(v, 0) += 1
    else:
      for v in b.items:
        if v in a: sharedEdges.mgetOrPut(v, 0) += 1
  for v, occ in occurrences.pairs:
    if sharedEdges.getOrDefault(v, 0) != occ.len - 1:
      return false
  true

proc isValidTreeDecomposition*[N](g: Graph[N], bags: seq[HashSet[N]],
                                  tree: Graph[int]): bool =
  ## Return true if ``tree`` (with nodes ``0 ..< bags.len``) and ``bags``
  ## form a tree decomposition of ``g``: every node and every non-loop edge
  ## lies in a bag, every bag node belongs to ``g``, ``tree`` is a tree, and
  ## the bags containing any node form a subtree. An empty decomposition is
  ## valid only for the null graph. O(n + m + sum of bag sizes) expected.
  var ids = newSeq[int](bags.len)
  for i in 0 ..< bags.len:
    ids[i] = i
  validDecomposition(g, ids, bags, tree)

proc isValidTreeDecomposition*[N](g: Graph[N], td: TreeDecompositionResult[N]): bool =
  ## Return true if ``td`` is a valid tree decomposition of ``g`` whose
  ## ``width`` equals its largest bag size minus one.
  var maxBag = 0
  for b in td.bags:
    maxBag = max(maxBag, b.len)
  if td.width != maxBag - 1:
    return false
  isValidTreeDecomposition(g, td.bags, td.tree)

proc isValidTreeDecomposition*[N](g: Graph[N], tree: Graph[int],
                                  bags: Table[int, HashSet[N]]): bool =
  ## Validate a decomposition in the ``(tree, bags)`` form returned by
  ## `treeDecomposition(g)`; the nodes of ``tree`` must be the keys of
  ## ``bags``.
  var ids: seq[int]
  var bagSeq: seq[HashSet[N]]
  for id, bag in bags.pairs:
    ids.add(id)
    bagSeq.add(bag)
  validDecomposition(g, ids, bagSeq, tree)
