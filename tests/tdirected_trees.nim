## Tests for optimum branchings, feedback arc sets, chordal graph recognition,
## Steiner tree heuristics and tree decompositions / treewidth.

import nimnet/[types, graph, digraph]
import nimnet/algorithms/[branchings, feedback_arc_set, chordal, approximation,
                          tree_decomposition]
import std/hashes

type OpaqueNode = object
  id: int

func hash(n: OpaqueNode): Hash = hash(n.id)
func `==`(a, b: OpaqueNode): bool = a.id == b.id

block importSmoke:
  let a = OpaqueNode(id: 1)
  let b = OpaqueNode(id: 2)
  let c = OpaqueNode(id: 3)
  let d = OpaqueNode(id: 4)
  var dg = newDiGraph[OpaqueNode]()
  dg.addWeightedEdge(a, b, 2.0)
  dg.addWeightedEdge(b, c, 1.0)
  dg.addWeightedEdge(c, a, 3.0)
  doAssert maximumBranching(dg).numberOfEdges() == 2
  doAssert minimumBranching(dg).numberOfEdges() == 0
  doAssert branchingWeight(maximumSpanningArborescence(dg)) == 5.0
  doAssert branchingWeight(maximumSpanningArborescence(dg, a)) == 3.0
  doAssert branchingWeight(minimumSpanningArborescence(dg)) == 3.0
  doAssert branchingWeight(minimumSpanningArborescence(dg, c)) == 5.0
  doAssert greedyFeedbackArcSet(dg).len == 1
  doAssert greedyFeedbackArcSet(dg, weighted = true).len == 1
  doAssert minimumFeedbackArcSet(dg).len == 1
  doAssert minimumFeedbackArcSet(dg, weighted = true) == @[(b, c)]
  doAssert isFeedbackArcSet(dg, [(b, c)])
  var g = newGraph[OpaqueNode]()
  g.addEdge(a, b)
  g.addEdge(b, c)
  g.addEdge(c, d)
  g.addEdge(d, a)
  doAssert lexBfsOrdering(g).len == 4
  doAssert lexBfsOrdering(g, b)[0] == b
  doAssert maximumCardinalitySearch(g).len == 4
  doAssert maximumCardinalitySearch(g, c)[0] == c
  doAssert not isChordal(g)
  doAssert perfectEliminationOrder(g).len == 0
  let (h, fill) = completeToChordal(g)
  doAssert fill.len == 1 and isChordal(h)
  doAssert perfectEliminationOrder(h).len == 4
  doAssert chordalGraphCliques(h).len == 2
  doAssert chordalGraphTreewidth(h) == 2
  doAssert steinerTree(g, [a, c]).numberOfEdges() == 2
  doAssert steinerTree(g, [a, c], stmKou).numberOfEdges() == 2
  let td = treewidthMinDegree(g)
  doAssert td.width == 2 and isValidTreeDecomposition(g, td)
  doAssert treewidthMinFillIn(g).width == 2
  doAssert treewidthExact(g).width == 2
  let byOrder = treeDecomposition(g, [a, b, c, d])
  doAssert isValidTreeDecomposition(g, byOrder.bags, byOrder.tree)
  let (tree, bags) = treeDecomposition(g)
  doAssert isValidTreeDecomposition(g, tree, bags)
  doAssert treewidthUpperBound(g) == 2

import std/[unittest, tables, sets, algorithm, math, bitops, times]
import nimnet/algorithms/properties

# -----------------------------------------------------------------------------
# Deterministic generator shared with the networkx oracle script below.
# -----------------------------------------------------------------------------

type Lcg = object
  state: uint64

proc initLcg(seed: uint64): Lcg = Lcg(state: seed)

proc next(r: var Lcg): int =
  r.state = r.state * 6364136223846793005'u64 + 1442695040888963407'u64
  int(r.state shr 33)

# networkx 3.6.1 oracle used for the constants in this file:
#
#   import networkx as nx
#   MASK = (1 << 64) - 1
#   class Lcg:
#       def __init__(self, seed): self.state = seed & MASK
#       def next(self):
#           self.state = (self.state * 6364136223846793005 + 1442695040888963407) & MASK
#           return self.state >> 33
#   def branching_graph(seed, n, pct):
#       rng = Lcg(seed); g = nx.DiGraph(); g.add_nodes_from(range(n))
#       for u in range(n):
#           for v in range(n):
#               if u != v and rng.next() % 100 < pct:
#                   g.add_edge(u, v, weight=rng.next() / 1048576.0 - 1024.0)
#       return g
#   def spanning(fn, g):
#       try: return repr(fn(g).size(weight="weight"))
#       except nx.NetworkXException: return "NaN"
#   for k, (n, pct) in enumerate([(30, 10), (35, 3), (40, 8), (45, 15), (50, 5),
#                                 (55, 2), (60, 6), (60, 12)]):
#       g = branching_graph(1000 + k, n, pct)
#       print(1000 + k, n, pct, nx.maximum_branching(g).size(weight="weight"),
#             nx.minimum_branching(g).size(weight="weight"),
#             spanning(nx.maximum_spanning_arborescence, g),
#             spanning(nx.minimum_spanning_arborescence, g))
#   def steiner_graph(seed, n, pct, t):
#       rng = Lcg(seed); g = nx.Graph(); g.add_nodes_from(range(n))
#       for v in range(1, n):
#           u = rng.next() % v
#           g.add_edge(u, v, weight=1.0 + rng.next() / 1048576.0)
#       for u in range(n):
#           for v in range(u + 1, n):
#               if g.has_edge(u, v): continue
#               if rng.next() % 100 < pct:
#                   g.add_edge(u, v, weight=1.0 + rng.next() / 1048576.0)
#       terms = []
#       while len(terms) < t:
#           x = rng.next() % n
#           if x not in terms: terms.append(x)
#       return g, terms
#   for k, (n, pct, t) in enumerate([(30, 10, 5), (35, 6, 8), (40, 8, 10), (45, 5, 6),
#                                    (50, 4, 12), (55, 7, 15), (60, 3, 9), (60, 10, 20)]):
#       g, terms = steiner_graph(2000 + k, n, pct, t)
#       st = nx.algorithms.approximation.steiner_tree
#       print(2000 + k, n, pct, t,
#             st(g, terms, method="mehlhorn").size(weight="weight"),
#             st(g, terms, method="kou").size(weight="weight"))

proc branchingGraph(seed: uint64, n, pct: int): DiGraph[int] =
  var rng = initLcg(seed)
  result = newDiGraph[int]()
  for v in 0 ..< n:
    result.addNode(v)
  for u in 0 ..< n:
    for v in 0 ..< n:
      if u != v and rng.next() mod 100 < pct:
        result.addWeightedEdge(u, v, float(rng.next()) / 1048576.0 - 1024.0)

proc steinerGraph(seed: uint64, n, pct, t: int): (Graph[int], seq[int]) =
  var rng = initLcg(seed)
  var g = newGraph[int]()
  for v in 0 ..< n:
    g.addNode(v)
  for v in 1 ..< n:
    let u = rng.next() mod v
    g.addWeightedEdge(u, v, 1.0 + float(rng.next()) / 1048576.0)
  for u in 0 ..< n:
    for v in u + 1 ..< n:
      if g.hasEdge(u, v): continue
      if rng.next() mod 100 < pct:
        g.addWeightedEdge(u, v, 1.0 + float(rng.next()) / 1048576.0)
  var terms: seq[int]
  while terms.len < t:
    let x = rng.next() mod n
    if x notin terms:
      terms.add(x)
  (g, terms)

func graphWeight[N](g: Graph[N]): float =
  for (_, _, attr) in g.edgesWithAttr:
    result += attr.weight

# -----------------------------------------------------------------------------
# Brute-force oracles
# -----------------------------------------------------------------------------

type ArbMode = enum
  amMaxBranching, amMinBranching, amMaxArb, amMinArb

proc acyclicParents(parent: seq[int]): bool =
  let n = parent.len
  for v in 0 ..< n:
    var x = v
    var steps = 0
    while x >= 0 and steps <= n:
      x = parent[x]
      inc steps
    if x >= 0:
      return false
  true

proc bruteOptimum(dg: DiGraph[int], n: int, mode: ArbMode,
                  root = -1): (bool, float) =
  ## Enumerates every choice of parent arcs.
  let spanning = mode in {amMaxArb, amMinArb}
  let maximize = mode in {amMaxBranching, amMaxArb}
  if n == 0:
    return (false, 0.0)
  var cand = newSeq[seq[int]](n)
  for v in 0 ..< n:
    if not spanning or root < 0 or v == root:
      cand[v].add(-1)
    if spanning and v == root:
      continue
    for u in 0 ..< n:
      if u != v and dg.hasEdge(u, v):
        let w = dg.adj[u][v].weight
        if mode == amMaxBranching and w <= 0.0: continue
        if mode == amMinBranching and w >= 0.0: continue
        cand[v].add(u)
    if cand[v].len == 0:
      return (false, 0.0)
  var found = false
  var best = 0.0
  var pick = newSeq[int](n)
  var parent = newSeq[int](n)
  while true:
    var roots = 0
    var w = 0.0
    for v in 0 ..< n:
      parent[v] = cand[v][pick[v]]
      if parent[v] < 0:
        inc roots
      else:
        w += dg.adj[parent[v]][v].weight
    if (not spanning or roots == 1) and acyclicParents(parent):
      if not found or (maximize and w > best) or (not maximize and w < best):
        best = w
        found = true
    var k = 0
    while k < n:
      inc pick[k]
      if pick[k] < cand[k].len: break
      pick[k] = 0
      inc k
    if k == n: break
  (found, best)

proc isBranchingOf(res, g: DiGraph[int], spanning: bool): bool =
  if res.numberOfNodes() != g.numberOfNodes(): return false
  let n = g.numberOfNodes()
  var parent = newSeq[int](n)
  for v in 0 ..< n:
    parent[v] = -1
  for (u, v, attr) in res.edgesWithAttr:
    if u == v or not g.hasEdge(u, v): return false
    if attr.weight != g.adj[u][v].weight: return false
    if parent[v] >= 0: return false
    parent[v] = u
  if not acyclicParents(parent): return false
  if spanning and res.numberOfEdges() != n - 1: return false
  if spanning: return isArborescence(res)
  isBranching(res)

proc fasCost(dg: DiGraph[int], arcs: seq[(int, int)], weighted: bool): float =
  for (u, v) in arcs:
    result += (if weighted: dg.adj[u][v].weight else: 1.0)

proc bruteMinFas(dg: DiGraph[int], n: int, weighted: bool): float =
  var arcs: seq[(int, int, float)]
  for (u, v, attr) in dg.edgesWithAttr:
    arcs.add((u, v, (if weighted: attr.weight else: 1.0)))
  var perm = newSeq[int](n)
  for i in 0 ..< n:
    perm[i] = i
  var pos = newSeq[int](n)
  result = Inf
  while true:
    for i, v in perm:
      pos[v] = i
    var cost = 0.0
    for (u, v, w) in arcs:
      if u == v or pos[v] < pos[u]:
        cost += w
    result = min(result, cost)
    if not perm.nextPermutation(): break

proc adjMasks(g: Graph[int], n: int): seq[int] =
  result = newSeq[int](n)
  for (u, v) in g.edges:
    if u != v:
      result[u] = result[u] or (1 shl v)
      result[v] = result[v] or (1 shl u)

proc bruteChordal(g: Graph[int], n: int): bool =
  ## Chordal iff no induced cycle of length >= 4.
  let adj = adjMasks(g, n)
  for s in 0 ..< (1 shl n):
    if countSetBits(s) < 4: continue
    var allTwo = true
    for v in 0 ..< n:
      if (s and (1 shl v)) != 0 and countSetBits(adj[v] and s) != 2:
        allTwo = false
        break
    if not allTwo: continue
    let first = 1 shl countTrailingZeroBits(s)
    var comp = first
    var frontier = first
    while frontier != 0:
      let u = countTrailingZeroBits(frontier)
      frontier = frontier and not (1 shl u)
      let nb = adj[u] and s and not comp
      comp = comp or nb
      frontier = frontier or nb
    if comp == s:
      return false
  true

proc cmpLabel(a, b: seq[int]): int =
  for i in 0 ..< min(a.len, b.len):
    if a[i] != b[i]:
      return cmp(a[i], b[i])
  cmp(a.len, b.len)

proc bruteMaximalCliques(g: Graph[int], n: int): seq[seq[int]] =
  let adj = adjMasks(g, n)
  for s in 1 ..< (1 shl n):
    var clique = true
    for v in 0 ..< n:
      if (s and (1 shl v)) != 0 and (adj[v] and s) != (s and not (1 shl v)):
        clique = false
        break
    if not clique: continue
    var maximal = true
    for v in 0 ..< n:
      if (s and (1 shl v)) == 0 and (adj[v] and s) == s:
        maximal = false
        break
    if maximal:
      var c: seq[int]
      for v in 0 ..< n:
        if (s and (1 shl v)) != 0: c.add(v)
      result.add(c)
  result.sort(cmpLabel)

proc normalizeCliques(cs: seq[HashSet[int]]): seq[seq[int]] =
  for c in cs:
    var s: seq[int]
    for v in c: s.add(v)
    s.sort()
    result.add(s)
  result.sort(cmpLabel)

proc isLexBfsOrder(g: Graph[int], order: seq[int]): bool =
  let n = g.numberOfNodes()
  if order.len != n: return false
  var labels = initTable[int, seq[int]]()
  for v in g.nodes:
    labels[v] = @[]
  var visited = initHashSet[int]()
  for i, v in order:
    if v in visited or v notin g: return false
    for u in g.nodes:
      if u notin visited and cmpLabel(labels[u], labels[v]) > 0:
        return false
    visited.incl(v)
    for u in g.neighbors(v):
      if u notin visited:
        labels[u].add(n - i)
  true

proc isMcsOrder(g: Graph[int], order: seq[int]): bool =
  let n = g.numberOfNodes()
  if order.len != n: return false
  var count = initTable[int, int]()
  for v in g.nodes:
    count[v] = 0
  var visited = initHashSet[int]()
  for v in order:
    if v in visited or v notin g: return false
    for u in g.nodes:
      if u notin visited and count[u] > count[v]:
        return false
    visited.incl(v)
    for u in g.neighbors(v):
      if u notin visited:
        inc count[u]
  true

proc isPeo(g: Graph[int], order: seq[int]): bool =
  if order.len != g.numberOfNodes(): return false
  var pos = initTable[int, int]()
  for i, v in order:
    pos[v] = i
  for v in order:
    var later: seq[int]
    for u in g.neighbors(v):
      if u != v and pos[u] > pos[v]:
        later.add(u)
    for i in 0 ..< later.len:
      for j in i + 1 ..< later.len:
        if not g.hasEdge(later[i], later[j]):
          return false
  true

proc randomGraph(rng: var Lcg, n, pct: int): Graph[int] =
  result = newGraph[int]()
  for v in 0 ..< n:
    result.addNode(v)
  for u in 0 ..< n:
    for v in u + 1 ..< n:
      if rng.next() mod 100 < pct:
        result.addEdge(u, v)

proc randomKTree(rng: var Lcg, n, k: int): Graph[int] =
  ## Random k-tree on max(n, k + 1) nodes: each new node joins a random
  ## existing k-clique.
  result = newGraph[int]()
  var cliques: seq[seq[int]]
  for u in 0 .. k:
    result.addNode(u)
    for v in 0 ..< u:
      result.addEdge(u, v)
  for skip in 0 .. k:
    var c: seq[int]
    for u in 0 .. k:
      if u != skip: c.add(u)
    cliques.add(c)
  for v in k + 1 ..< n:
    let base = cliques[rng.next() mod cliques.len]
    for u in base:
      result.addEdge(v, u)
    for skip in 0 ..< k:
      var c = base
      c[skip] = v
      cliques.add(c)

proc eliminationWidthMask(adj0: seq[int], order: seq[int]): int =
  var adj = adj0
  var alive = 0
  for v in 0 ..< adj.len:
    alive = alive or (1 shl v)
  result = -1
  for v in order:
    alive = alive and not (1 shl v)
    let nb = adj[v] and alive
    result = max(result, countSetBits(nb))
    for u in 0 ..< adj.len:
      if (nb and (1 shl u)) != 0:
        adj[u] = adj[u] or (nb and not (1 shl u))

proc bruteTreewidth(g: Graph[int], n: int): int =
  let adj = adjMasks(g, n)
  var perm = newSeq[int](n)
  for i in 0 ..< n:
    perm[i] = i
  result = high(int)
  if n == 0: return -1
  while true:
    result = min(result, eliminationWidthMask(adj, perm))
    if not perm.nextPermutation(): break

proc mstWeightMask(g: Graph[int], n, mask: int): float =
  ## Prim on the subgraph induced by ``mask``; Inf when disconnected.
  var inTree = 0
  var key = newSeq[float](n)
  for v in 0 ..< n:
    key[v] = Inf
  let first = countTrailingZeroBits(mask)
  key[first] = 0.0
  result = 0.0
  for _ in 0 ..< countSetBits(mask):
    var best = -1
    for v in 0 ..< n:
      if (mask and (1 shl v)) != 0 and (inTree and (1 shl v)) == 0 and
          (best < 0 or key[v] < key[best]):
        best = v
    if key[best] == Inf: return Inf
    result += key[best]
    inTree = inTree or (1 shl best)
    for u, attr in g.adj[best].pairs:
      if u != best and (mask and (1 shl u)) != 0 and (inTree and (1 shl u)) == 0:
        key[u] = min(key[u], attr.weight)

proc bruteSteiner(g: Graph[int], n: int, terms: seq[int]): float =
  var tmask = 0
  for t in terms:
    tmask = tmask or (1 shl t)
  result = Inf
  for s in 0 ..< (1 shl n):
    if (s and tmask) == tmask:
      result = min(result, mstWeightMask(g, n, s))

proc isSteinerTreeOf(t, g: Graph[int], terms: seq[int]): bool =
  if t.numberOfNodes() == 0: return terms.len == 0
  if t.numberOfEdges() != t.numberOfNodes() - 1: return false
  for x in terms:
    if x notin t: return false
  for (u, v, attr) in t.edgesWithAttr:
    if u == v or not g.hasEdge(u, v): return false
    if attr.weight != g.adj[u][v].weight: return false
  var seen = initHashSet[int]()
  var stack = @[terms[0]]
  seen.incl(terms[0])
  while stack.len > 0:
    let u = stack.pop()
    for v in t.neighbors(u):
      if v notin seen:
        seen.incl(v)
        stack.add(v)
  if seen.len != t.numberOfNodes(): return false
  if t.numberOfNodes() >= 2:
    let ts = terms.toHashSet
    for v in t.nodes:
      if t.degree(v) == 1 and v notin ts: return false
  true

proc gridGraph(k: int): Graph[int] =
  result = newGraph[int]()
  for r in 0 ..< k:
    for c in 0 ..< k:
      let v = r * k + c
      result.addNode(v)
      if c + 1 < k: result.addEdge(v, v + 1)
      if r + 1 < k: result.addEdge(v, v + k)

proc completeGraphN(n: int): Graph[int] =
  result = newGraph[int]()
  for u in 0 ..< n:
    result.addNode(u)
    for v in 0 ..< u:
      result.addEdge(u, v)

proc cycleGraphN(n: int): Graph[int] =
  result = newGraph[int]()
  for v in 0 ..< n:
    result.addEdge(v, (v + 1) mod n)

proc petersen(): Graph[int] =
  result = newGraph[int]()
  for i in 0 ..< 5:
    result.addEdge(i, (i + 1) mod 5)
    result.addEdge(i, i + 5)
    result.addEdge(5 + i, 5 + (i + 2) mod 5)

# =============================================================================
# Branchings
# =============================================================================

suite "optimum branchings":
  test "hand-checked examples":
    var g = newDiGraph[string]()
    g.addWeightedEdge("a", "b", 4.0)
    g.addWeightedEdge("b", "c", 5.0)
    g.addWeightedEdge("c", "a", 6.0)
    g.addWeightedEdge("a", "c", 1.0)
    g.addWeightedEdge("d", "a", -2.0)
    let mb = maximumBranching(g)
    check branchingWeight(mb) == 11.0
    check mb.numberOfNodes() == 4
    check branchingWeight(minimumBranching(g)) == -2.0
    expect NimNetUnfeasible:
      discard maximumSpanningArborescence(g, "a")
    let arb = maximumSpanningArborescence(g)
    check branchingWeight(arb) == 7.0  # d->a, a->b, b->c
    check isArborescence(arb)
    check branchingWeight(minimumSpanningArborescence(g)) == 3.0  # d->a, a->b, a->c
    check branchingWeight(minimumSpanningArborescence(g, "d")) == 3.0

  test "edge cases":
    var empty = newDiGraph[int]()
    check maximumBranching(empty).numberOfNodes() == 0
    check minimumBranching(empty).numberOfEdges() == 0
    expect NimNetPointlessConcept:
      discard maximumSpanningArborescence(empty)
    expect NimNetPointlessConcept:
      discard minimumSpanningArborescence(empty)
    var single = newDiGraph[int]()
    single.addWeightedEdge(7, 7, 5.0)
    check maximumBranching(single).numberOfEdges() == 0
    check minimumSpanningArborescence(single).numberOfNodes() == 1
    check minimumSpanningArborescence(single, 7).numberOfEdges() == 0
    expect NodeNotFound:
      discard minimumSpanningArborescence(single, 8)
    var disconnected = newDiGraph[int]()
    disconnected.addWeightedEdge(1, 2, 1.0)
    disconnected.addWeightedEdge(3, 4, 1.0)
    check branchingWeight(maximumBranching(disconnected)) == 2.0
    expect NimNetUnfeasible:
      discard minimumSpanningArborescence(disconnected)
    var bad = newDiGraph[int]()
    bad.addWeightedEdge(1, 2, NaN)
    expect ValueError:
      discard maximumBranching(bad)

  test "attributes of the selected arcs are preserved":
    var g = newDiGraph[int]()
    var attr = newEdgeAttr(3.0)
    attr.extra["label"] = "x"
    g.addEdge(1, 2, attr)
    g.addWeightedEdge(2, 3, 1.0)
    let b = maximumBranching(g)
    check b.adj[1][2].extra["label"] == "x"

  test "random digraphs match brute force (n <= 6)":
    var rng = initLcg(42)
    var graphs = 0
    for trial in 0 ..< 420:
      let n = 1 + trial mod 6
      let pct = [25, 40, 60, 80][(trial div 6) mod 4]
      let integerWeights = trial mod 3 == 0
      var g = newDiGraph[int]()
      for v in 0 ..< n:
        g.addNode(v)
      for u in 0 ..< n:
        for v in 0 ..< n:
          if u != v and rng.next() mod 100 < pct:
            let w =
              if integerWeights: float(rng.next() mod 7) - 3.0
              else: float(rng.next()) / 1048576.0 - 1024.0
            g.addWeightedEdge(u, v, w)
      if trial mod 5 == 0:
        g.addWeightedEdge(0, 0, 100.0)
      inc graphs
      let (_, maxB) = bruteOptimum(g, n, amMaxBranching)
      let mb = maximumBranching(g)
      check isBranchingOf(mb, g, false)
      check branchingWeight(mb) == (if n == 0: 0.0 else: maxB)
      let (_, minB) = bruteOptimum(g, n, amMinBranching)
      let nb = minimumBranching(g)
      check isBranchingOf(nb, g, false)
      check branchingWeight(nb) == minB
      for mode in [amMaxArb, amMinArb]:
        let root = if trial mod 2 == 0: -1 else: rng.next() mod n
        let (found, best) = bruteOptimum(g, n, mode, root)
        if found:
          let arb =
            if mode == amMaxArb:
              (if root < 0: maximumSpanningArborescence(g)
               else: maximumSpanningArborescence(g, root))
            else:
              (if root < 0: minimumSpanningArborescence(g)
               else: minimumSpanningArborescence(g, root))
          check isBranchingOf(arb, g, true)
          check branchingWeight(arb) == best
        else:
          expect NimNetUnfeasible:
            if mode == amMaxArb:
              if root < 0: discard maximumSpanningArborescence(g)
              else: discard maximumSpanningArborescence(g, root)
            else:
              if root < 0: discard minimumSpanningArborescence(g)
              else: discard minimumSpanningArborescence(g, root)
    check graphs >= 400

  test "networkx constants (n = 30 .. 60)":
    const cases = [
      (1000'u64, 30, 10, 19331.678953170776, -13980.869292259216, 18142.421546936035, -10626.19716835022),
      (1001'u64, 35, 3, 12870.414772033691, -8901.906601905823, NaN, NaN),
      (1002'u64, 40, 8, 20097.127650260925, -21100.99962902069, NaN, NaN),
      (1003'u64, 45, 15, 29954.469157218933, -33020.1183423996, 29500.447784423828, -32703.04459476471),
      (1004'u64, 50, 5, 21879.375339508057, -20947.149428367615, NaN, NaN),
      (1005'u64, 55, 2, 12838.40541934967, -11664.380400657654, NaN, NaN),
      (1006'u64, 60, 6, 35787.23278427124, -30435.04162788391, 31992.04797935486, -24581.193914413452),
      (1007'u64, 60, 12, 46146.52497291565, -47529.35366630554, 46146.52497291565, -47529.35366630554)]
    for (seed, n, pct, maxB, minB, maxA, minA) in cases:
      let g = branchingGraph(seed, n, pct)
      check branchingWeight(maximumBranching(g)) == maxB
      check branchingWeight(minimumBranching(g)) == minB
      if maxA.isNaN:
        expect NimNetUnfeasible:
          discard maximumSpanningArborescence(g)
        expect NimNetUnfeasible:
          discard minimumSpanningArborescence(g)
      else:
        let a = maximumSpanningArborescence(g)
        let b = minimumSpanningArborescence(g)
        check isBranchingOf(a, g, true) and isBranchingOf(b, g, true)
        check branchingWeight(a) == maxA
        check branchingWeight(b) == minA

  test "large dense digraph":
    let g = branchingGraph(77, 400, 10)
    let t0 = cpuTime()
    let a = minimumSpanningArborescence(g)
    check isBranchingOf(a, g, true)
    check cpuTime() - t0 < 10.0

# =============================================================================
# Feedback arc sets
# =============================================================================

suite "feedback arc sets":
  test "hand-checked examples":
    var g = newDiGraph[int]()
    for (u, v) in [(1, 2), (2, 3), (3, 1), (3, 4), (4, 3)]:
      g.addEdge(u, v)
    let fas = minimumFeedbackArcSet(g)
    check fas.len == 2
    check isFeedbackArcSet(g, fas)
    check not isFeedbackArcSet(g, newSeq[(int, int)]())
    check not isFeedbackArcSet(g, [(1, 3)])
    check isFeedbackArcSet(g, [(3, 1), (4, 3)])
    check isFeedbackArcSet(g, greedyFeedbackArcSet(g))

  test "self-loops, DAGs and empty graphs":
    var g = newDiGraph[int]()
    check greedyFeedbackArcSet(g).len == 0
    check minimumFeedbackArcSet(g).len == 0
    check isFeedbackArcSet(g, newSeq[(int, int)]())
    g.addEdge(1, 1)
    g.addEdge(1, 2)
    check greedyFeedbackArcSet(g) == @[(1, 1)]
    check minimumFeedbackArcSet(g) == @[(1, 1)]
    check not isFeedbackArcSet(g, newSeq[(int, int)]())
    var rng = initLcg(5)
    for trial in 0 ..< 30:
      var dag = newDiGraph[int]()
      let n = 2 + trial
      for u in 0 ..< n:
        dag.addNode(u)
        for v in u + 1 ..< n:
          if rng.next() mod 100 < 30:
            dag.addEdge(u, v)
      check greedyFeedbackArcSet(dag).len == 0
      check greedyFeedbackArcSet(dag, weighted = true).len == 0

  test "invalid inputs":
    var g = newDiGraph[int]()
    g.addWeightedEdge(1, 2, -1.0)
    g.addWeightedEdge(2, 1, 1.0)
    expect ValueError:
      discard greedyFeedbackArcSet(g, weighted = true)
    expect ValueError:
      discard minimumFeedbackArcSet(g, weighted = true)
    check minimumFeedbackArcSet(g).len == 1
    var big = newDiGraph[int]()
    for v in 0 ..< 21:
      big.addEdge(v, (v + 1) mod 21)
    expect ValueError:
      discard minimumFeedbackArcSet(big)
    check greedyFeedbackArcSet(big).len == 1

  test "exact equals brute force and greedy is valid (n <= 7)":
    var rng = initLcg(7)
    for trial in 0 ..< 150:
      let n = 1 + trial mod 7
      let pct = [20, 35, 55][trial mod 3]
      var g = newDiGraph[int]()
      for v in 0 ..< n:
        g.addNode(v)
      for u in 0 ..< n:
        for v in 0 ..< n:
          if rng.next() mod 100 < (if u == v: 5 else: pct):
            g.addWeightedEdge(u, v, float(1 + rng.next() mod 8))
      for weighted in [false, true]:
        let exact = minimumFeedbackArcSet(g, weighted)
        check isFeedbackArcSet(g, exact)
        check fasCost(g, exact, weighted) == bruteMinFas(g, n, weighted)
        let greedy = greedyFeedbackArcSet(g, weighted)
        check isFeedbackArcSet(g, greedy)
        check fasCost(g, greedy, weighted) >= fasCost(g, exact, weighted)

  test "Eades-Lin-Smyth bound |FAS| <= m/2 - n/6":
    var rng = initLcg(11)
    for trial in 0 ..< 200:
      let n = 2 + trial mod 40
      var g = newDiGraph[int]()
      g.addNode(0)
      for v in 1 ..< n:
        let u = rng.next() mod v
        if rng.next() mod 2 == 0: g.addEdge(u, v) else: g.addEdge(v, u)
      for u in 0 ..< n:
        for v in u + 1 ..< n:
          if g.hasEdge(u, v) or g.hasEdge(v, u): continue
          if rng.next() mod 100 < 25:
            if rng.next() mod 2 == 0: g.addEdge(u, v) else: g.addEdge(v, u)
      let fas = greedyFeedbackArcSet(g)
      check isFeedbackArcSet(g, fas)
      check float(fas.len) <= float(g.numberOfEdges()) / 2.0 - float(n) / 6.0 + 1e-9

  test "large sparse digraph":
    var rng = initLcg(13)
    var g = newDiGraph[int]()
    let n = 50_000
    for v in 0 ..< n:
      g.addNode(v)
    for _ in 0 ..< 4 * n:
      let u = rng.next() mod n
      let v = rng.next() mod n
      if u != v: g.addEdge(u, v)
    let t0 = cpuTime()
    let fas = greedyFeedbackArcSet(g)
    check cpuTime() - t0 < 10.0
    check isFeedbackArcSet(g, fas)
    check float(fas.len) <= float(g.numberOfEdges()) / 2.0

# =============================================================================
# Chordal graphs
# =============================================================================

suite "chordal graphs":
  test "known families":
    check isChordal(completeGraphN(6))
    check isChordal(petersen()) == false
    for n in 4 .. 9:
      check not isChordal(cycleGraphN(n))
    check isChordal(cycleGraphN(3))
    var wheel = cycleGraphN(5)
    for v in 0 ..< 5:
      wheel.addEdge(10, v)
    check not isChordal(wheel)
    var rng = initLcg(3)
    for k in 1 .. 4:
      let kt = randomKTree(rng, 60, k)
      check isChordal(kt)
      check chordalGraphTreewidth(kt) == k
      check chordalGraphCliques(kt).len == 60 - k
    var tri = newGraph[int]()
    tri.addEdge(1, 2)
    tri.addEdge(2, 3)
    tri.addEdge(3, 1)
    tri.addEdge(1, 1)
    check isChordal(tri)
    check perfectEliminationOrder(tri).len == 3

  test "edge cases":
    var empty = newGraph[int]()
    check isChordal(empty)
    check lexBfsOrdering(empty).len == 0
    check maximumCardinalitySearch(empty).len == 0
    check perfectEliminationOrder(empty).len == 0
    check chordalGraphCliques(empty).len == 0
    check chordalGraphTreewidth(empty) == -1
    let (h, fill) = completeToChordal(empty)
    check h.numberOfNodes() == 0 and fill.len == 0
    var isolated = newGraph[int]()
    for v in 0 ..< 3:
      isolated.addNode(v)
    check chordalGraphCliques(isolated).len == 3
    check chordalGraphTreewidth(isolated) == 0
    expect NodeNotFound:
      discard lexBfsOrdering(isolated, 9)
    expect NodeNotFound:
      discard maximumCardinalitySearch(isolated, 9)
    expect NimNetError:
      discard chordalGraphCliques(cycleGraphN(4))
    expect NimNetError:
      discard chordalGraphTreewidth(cycleGraphN(5))

  test "random graphs: orderings, chordality and cliques vs brute force":
    var rng = initLcg(17)
    var chordalSeen = 0
    var total = 0
    for trial in 0 ..< 360:
      let n = trial mod 10
      let pct = [15, 30, 50, 70, 85][(trial div 10) mod 5]
      var g =
        if trial mod 4 == 3 and n >= 2: randomKTree(rng, n, 1 + rng.next() mod (n - 1))
        else: randomGraph(rng, n, pct)
      let gn = g.numberOfNodes()
      inc total
      let lex = lexBfsOrdering(g)
      check isLexBfsOrder(g, lex)
      let mcs = maximumCardinalitySearch(g)
      check isMcsOrder(g, mcs)
      if gn > 0:
        let src = rng.next() mod gn
        let lex2 = lexBfsOrdering(g, src)
        check lex2[0] == src and isLexBfsOrder(g, lex2)
        let mcs2 = maximumCardinalitySearch(g, src)
        check mcs2[0] == src and isMcsOrder(g, mcs2)
      let expected = bruteChordal(g, gn)
      check isChordal(g) == expected
      let peo = perfectEliminationOrder(g)
      if expected:
        inc chordalSeen
        check isPeo(g, peo)
        var rev = lex
        rev.reverse()
        check isPeo(g, rev)
        let cliques = normalizeCliques(chordalGraphCliques(g))
        let brute = bruteMaximalCliques(g, gn)
        check cliques == brute
        var omega = 0
        for c in brute:
          omega = max(omega, c.len)
        check chordalGraphTreewidth(g) == omega - 1
      else:
        check peo.len == 0
      let (h, fill) = completeToChordal(g)
      check bruteChordal(h, gn)
      check h.numberOfEdges() == g.numberOfEdges() + fill.len
      if expected:
        check fill.len == 0
      for (a, b) in fill:
        check not g.hasEdge(a, b)
        var h2 = h.copy()
        h2.removeEdge(a, b)
        check not bruteChordal(h2, gn)  # MCS-M triangulations are minimal
    check total >= 300
    check chordalSeen >= 100

  test "large chordal and non-chordal graphs":
    var rng = initLcg(23)
    let kt = randomKTree(rng, 100_000, 3)
    let t0 = cpuTime()
    check isChordal(kt)
    check lexBfsOrdering(kt).len == 100_000
    check maximumCardinalitySearch(kt).len == 100_000
    check chordalGraphTreewidth(kt) == 3
    let ring = cycleGraphN(100_000)
    check not isChordal(ring)
    check cpuTime() - t0 < 20.0

# =============================================================================
# Steiner trees
# =============================================================================

suite "steiner trees":
  test "hand-checked example":
    # Star with expensive direct edges: the optimum uses the centre.
    var g = newGraph[string]()
    for t in ["a", "b", "c"]:
      g.addWeightedEdge("hub", t, 1.0)
    g.addWeightedEdge("a", "b", 2.5)
    g.addWeightedEdge("b", "c", 2.5)
    g.addWeightedEdge("a", "c", 2.5)
    g.addWeightedEdge("c", "x", 0.1)
    for heuristic in [stmMehlhorn, stmKou]:
      let t = steinerTree(g, ["a", "b", "c"], heuristic)
      check "x" notin t
      check graphWeight(t) == 3.0
      check t.numberOfEdges() == t.numberOfNodes() - 1

  test "edge cases and errors":
    var g = newGraph[int]()
    for i in 1 .. 4:
      g.addEdge(i, i + 1)
    g.addEdge(3, 3)
    let one = steinerTree(g, [3].toHashSet)
    check one.numberOfNodes() == 1 and one.numberOfEdges() == 0
    check steinerTree(g, initHashSet[int]()).numberOfNodes() == 0
    let path = steinerTree(g, [1, 5].toHashSet)
    check path.numberOfNodes() == 5 and path.numberOfEdges() == 4
    check steinerTree(g, [5, 1, 1]).numberOfEdges() == 4
    expect NodeNotFound:
      discard steinerTree(g, [1, 9])
    g.addEdge(10, 11)
    expect NimNetNoPath:
      discard steinerTree(g, [1, 11])
    expect NimNetNoPath:
      discard steinerTree(g, [1, 11], stmKou)
    check steinerTree(g, [1, 3]).numberOfEdges() == 2
    g.addWeightedEdge(20, 21, -1.0)
    expect ValueError:
      discard steinerTree(g, [1, 3])

  test "random graphs: valid trees within 2(1 - 1/t) of the optimum":
    var rng = initLcg(29)
    for trial in 0 ..< 200:
      let n = 2 + trial mod 7
      var g = newGraph[int]()
      for v in 0 ..< n:
        g.addNode(v)
      for v in 1 ..< n:
        g.addWeightedEdge(rng.next() mod v, v, 1.0 + float(rng.next() mod 1000) / 8.0)
      for u in 0 ..< n:
        for v in u + 1 ..< n:
          if not g.hasEdge(u, v) and rng.next() mod 100 < 40:
            g.addWeightedEdge(u, v, 1.0 + float(rng.next() mod 1000) / 8.0)
      let t = 2 + rng.next() mod (min(n, 5) - 1)
      var terms: seq[int]
      while terms.len < t:
        let x = rng.next() mod n
        if x notin terms: terms.add(x)
      let opt = bruteSteiner(g, n, terms)
      for heuristic in [stmMehlhorn, stmKou]:
        let st = steinerTree(g, terms, heuristic)
        check isSteinerTreeOf(st, g, terms)
        let w = graphWeight(st)
        check w >= opt - 1e-9
        check w <= 2.0 * (1.0 - 1.0 / float(t)) * opt + 1e-9

  test "networkx constants (n = 30 .. 60)":
    const cases = [
      (2000'u64, 30, 10, 5, 8298.901732444763, 8298.901732444763),
      (2001'u64, 35, 6, 8, 7873.289271354675, 7873.289271354675),
      (2002'u64, 40, 8, 10, 9281.148951530457, 9281.148951530457),
      (2003'u64, 45, 5, 6, 5423.446702957153, 5423.446702957153),
      (2004'u64, 50, 4, 12, 9767.568574905396, 9767.568574905396),
      (2005'u64, 55, 7, 15, 9129.58689212799, 9129.58689212799),
      (2006'u64, 60, 3, 9, 12186.53982257843, 12186.53982257843),
      (2007'u64, 60, 10, 20, 9629.257960319519, 9629.257960319519)]
    for (seed, n, pct, t, mehlhorn, kou) in cases:
      let (g, terms) = steinerGraph(seed, n, pct, t)
      let a = steinerTree(g, terms)
      let b = steinerTree(g, terms, stmKou)
      check isSteinerTreeOf(a, g, terms) and isSteinerTreeOf(b, g, terms)
      check graphWeight(a) == mehlhorn
      check graphWeight(b) == kou

  test "large graph":
    var rng = initLcg(31)
    var g = newGraph[int]()
    let n = 20_000
    g.addNode(0)
    for v in 1 ..< n:
      g.addWeightedEdge(rng.next() mod v, v, 1.0 + float(rng.next() mod 1000))
    for _ in 0 ..< n:
      let u = rng.next() mod n
      let v = rng.next() mod n
      if u != v and not g.hasEdge(u, v):
        g.addWeightedEdge(u, v, 1.0 + float(rng.next() mod 1000))
    var terms: seq[int]
    for i in 0 ..< 500:
      terms.add(i * 40)
    let t0 = cpuTime()
    let st = steinerTree(g, terms)
    check cpuTime() - t0 < 10.0
    check isSteinerTreeOf(st, g, terms)

# =============================================================================
# Tree decompositions
# =============================================================================

suite "tree decompositions":
  test "known treewidths":
    for k in 2 .. 4:
      let td = treewidthExact(gridGraph(k))
      check td.width == k
      check isValidTreeDecomposition(gridGraph(k), td)
    for n in 1 .. 8:
      check treewidthExact(completeGraphN(n)).width == n - 1
      check treewidthMinDegree(completeGraphN(n)).width == n - 1
    for n in 3 .. 30:
      check treewidthExact(cycleGraphN(n)).width == 2
    let p = petersen()
    let tp = treewidthExact(p)
    check tp.width == 4
    check isValidTreeDecomposition(p, tp)
    check treewidthMinFillIn(p).width >= 4
    var rng = initLcg(37)
    var tree = newGraph[int]()
    tree.addNode(0)
    for v in 1 ..< 300:
      tree.addEdge(rng.next() mod v, v)
    check treewidthExact(tree).width == 1
    check treewidthMinDegree(tree).width == 1
    check treewidthMinFillIn(tree).width == 1
    let kt = randomKTree(rng, 200, 3)
    check treewidthExact(kt).width == 3
    check treewidthMinFillIn(kt).width == 3

  test "edge cases":
    var empty = newGraph[int]()
    let te = treewidthExact(empty)
    check te.width == -1 and te.bags.len == 1 and te.bags[0].len == 0
    check te.tree.numberOfNodes() == 1
    check isValidTreeDecomposition(empty, te)
    check treewidthMinDegree(empty).width == -1
    check treewidthUpperBound(empty) == 0
    let (et, eb) = treeDecomposition(empty)
    check et.numberOfNodes() == 0 and eb.len == 0
    check isValidTreeDecomposition(empty, et, eb)
    var loops = newGraph[int]()
    loops.addEdge(1, 1)
    loops.addNode(2)
    loops.addNode(3)
    check treewidthExact(loops).width == 0
    check treewidthMinFillIn(loops).width == 0
    check treewidthUpperBound(loops) == 0
    check isValidTreeDecomposition(loops, treewidthMinDegree(loops))
    var two = gridGraph(3)
    for (u, v) in completeGraphN(4).edges:
      two.addEdge(100 + u, 100 + v)
    let t2 = treewidthExact(two)
    check t2.width == 3
    check isValidTreeDecomposition(two, t2)
    expect ValueError:
      discard treewidthExact(gridGraph(6))
    check treewidthMinFillIn(gridGraph(6)).width >= 6

  test "orderings and invalid decompositions":
    var g = newGraph[int]()
    g.addEdge(1, 2)
    g.addEdge(2, 3)
    let td = treeDecomposition(g, [2, 1, 3])
    check td.width == 2
    check isValidTreeDecomposition(g, td)
    expect ValueError:
      discard treeDecomposition(g, [1, 2])
    expect ValueError:
      discard treeDecomposition(g, [1, 2, 2])
    expect NodeNotFound:
      discard treeDecomposition(g, [1, 2, 4])
    var t = newGraph[int]()
    t.addEdge(0, 1)
    check not isValidTreeDecomposition(g, @[[1, 2].toHashSet, [3].toHashSet], t)
    check isValidTreeDecomposition(g, @[[1, 2].toHashSet, [2, 3].toHashSet], t)
    var t3 = newGraph[int]()
    t3.addEdge(0, 1)
    t3.addEdge(1, 2)
    check not isValidTreeDecomposition(g,
      @[[1, 2].toHashSet, [3].toHashSet, [2, 3].toHashSet], t3)
    check isValidTreeDecomposition(g,
      @[[1, 2].toHashSet, [2].toHashSet, [2, 3].toHashSet], t3)
    var cyc = t3
    cyc.addEdge(2, 0)
    check not isValidTreeDecomposition(g,
      @[[1, 2].toHashSet, [2].toHashSet, [2, 3].toHashSet], cyc)
    var forest = newGraph[int]()
    forest.addNode(0)
    forest.addNode(1)
    check not isValidTreeDecomposition(g, @[[1, 2].toHashSet, [2, 3].toHashSet], forest)
    check not isValidTreeDecomposition(g, @[[1, 2].toHashSet, [2, 3, 9].toHashSet], t)
    check not isValidTreeDecomposition(g, @[[1, 2].toHashSet, [2].toHashSet], t)
    var wrongWidth = td
    wrongWidth.width = 5
    check not isValidTreeDecomposition(g, wrongWidth)
    var bags = initTable[int, HashSet[int]]()
    bags[7] = [1, 2].toHashSet
    bags[9] = [2, 3].toHashSet
    var labelled = newGraph[int]()
    labelled.addEdge(7, 9)
    check isValidTreeDecomposition(g, labelled, bags)
    bags[9] = [3].toHashSet
    check not isValidTreeDecomposition(g, labelled, bags)

  test "random graphs: exact equals brute force, heuristics are valid upper bounds":
    var rng = initLcg(41)
    for trial in 0 ..< 120:
      let n = trial mod 8
      let pct = [20, 40, 60, 80][(trial div 8) mod 4]
      let g = randomGraph(rng, n, pct)
      let brute = bruteTreewidth(g, n)
      let ex = treewidthExact(g)
      check ex.width == brute
      check isValidTreeDecomposition(g, ex)
      let md = treewidthMinDegree(g)
      let mf = treewidthMinFillIn(g)
      check isValidTreeDecomposition(g, md)
      check isValidTreeDecomposition(g, mf)
      check md.width >= brute and mf.width >= brute
      check treewidthUpperBound(g) == max(md.width, 0)
      let (tree, bags) = treeDecomposition(g)
      check isValidTreeDecomposition(g, tree, bags)
      var order = g.nodeSeq()
      for i in countdown(order.high, 1):
        let j = rng.next() mod (i + 1)
        swap(order[i], order[j])
      let byOrder = treeDecomposition(g, order)
      check isValidTreeDecomposition(g, byOrder)
      check byOrder.width == eliminationWidthMask(adjMasks(g, n), order)

  test "larger exact instances":
    var rng = initLcg(43)
    for trial in 0 ..< 6:
      let g = randomGraph(rng, 14, 25)
      let ex = treewidthExact(g)
      check isValidTreeDecomposition(g, ex)
      check treewidthMinFillIn(g).width >= ex.width
      check treewidthMinDegree(g).width >= ex.width
