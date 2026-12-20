## Graph coloring algorithms
##
## Greedy vertex coloring with the NetworkX ``greedy_color`` strategies
## (including DSatur), an upper bound on the chromatic number, the exact
## chromatic number / an optimal coloring by DSatur-based branch and bound,
## and equitable coloring.
##
## The coloring procedures map the nodes to dense ``0..n-1`` indices (in
## ``g.nodes`` order), so the node type only needs ``hash`` and ``==``.
## Self-loops are ignored when coloring (a node is never treated as its own
## neighbour, as in NetworkX ``greedy_color``); note that
## ``isProperColoring`` still rejects every coloring of a graph that has a
## self-loop.
##
## References:
## * Brélaz D. "New methods to color the vertices of a graph".
##   Communications of the ACM 22(4), 1979.
## * Matula D. W., Beck L. L. "Smallest-last ordering and clustering and
##   graph coloring algorithms". Journal of the ACM 30(3), 1983.
## * San Segundo P. "A new DSATUR-based algorithm for exact vertex
##   coloring". Computers & Operations Research 39(7), 2012.
## * Kosowski A., Manuszewski K. "Classical coloring of graphs". Graph
##   Colorings, Contemporary Mathematics 352, AMS 2004 (the strategy
##   catalogue used by NetworkX).

import std/[tables, sets, algorithm, heapqueue, random]
import ../graph
import ./clique

func isProperColoring*[N](g: Graph[N], coloring: Table[N, int]): bool =
  ## Check if the coloring is proper (no adjacent nodes share a color).
  for (u, v) in g.edges:
    if u in coloring and v in coloring:
      if coloring[u] == coloring[v]:
        return false
  return true

# =============================================================================
# Internal helpers (dense indices)
# =============================================================================

proc colIndexGraph[N](g: Graph[N], nodes: var seq[N]): seq[seq[int]] =
  ## Map nodes to ``0..n-1`` (``g.nodes`` order); loop-free adjacency lists.
  let n = g.numberOfNodes()
  nodes = newSeqOfCap[N](n)
  var idx = initTable[N, int](n)
  for v in g.nodes:
    idx[v] = nodes.len
    nodes.add(v)
  result = newSeq[seq[int]](n)
  for i in 0 ..< n:
    result[i] = newSeqOfCap[int](g.adj[nodes[i]].len)
    for w in g.adj[nodes[i]].keys:
      if not (w == nodes[i]):
        result[i].add(idx[w])

proc colFirstFit(adj: seq[seq[int]], order: seq[int]): seq[int] =
  ## Give every vertex, in ``order``, the smallest color unused by its
  ## already colored neighbours. O(n + m).
  let n = adj.len
  result = newSeq[int](n)
  for i in 0 ..< n: result[i] = -1
  var mark = newSeq[int](n + 1)
  for i in 0 .. n: mark[i] = -1
  for t, v in order:
    for u in adj[v]:
      let c = result[u]
      if c >= 0: mark[c] = t
    var c = 0
    while mark[c] == t: inc c
    result[v] = c

proc colLargestFirst(deg: seq[int]): seq[int] =
  ## Stable counting sort by non-increasing degree (ties keep index order).
  let n = deg.len
  var md = 0
  for d in deg: md = max(md, d)
  var start = newSeq[int](md + 2)
  for d in deg: inc start[md - d + 1]
  for i in 1 .. md + 1: start[i] += start[i - 1]
  result = newSeq[int](n)
  for v in 0 ..< n:
    let k = md - deg[v]
    result[start[k]] = v
    inc start[k]

proc colDegeneracyOrder(adj: seq[seq[int]]): seq[int] =
  ## Batagelj–Zaversnik bucket peeling: vertices in the order they are
  ## removed when repeatedly deleting a minimum-degree vertex. O(n + m).
  let n = adj.len
  result = newSeq[int](n)
  if n == 0: return
  var deg = newSeq[int](n)
  var md = 0
  for v in 0 ..< n:
    deg[v] = adj[v].len
    if deg[v] > md: md = deg[v]
  var bin = newSeq[int](md + 1)
  for v in 0 ..< n: inc bin[deg[v]]
  var start = 0
  for d in 0 .. md:
    let num = bin[d]
    bin[d] = start
    start += num
  var pos = newSeq[int](n)
  for v in 0 ..< n:
    pos[v] = bin[deg[v]]
    result[pos[v]] = v
    inc bin[deg[v]]
  for d in countdown(md, 1): bin[d] = bin[d - 1]
  bin[0] = 0
  for i in 0 ..< n:
    let v = result[i]
    for u in adj[v]:
      if deg[u] > deg[v]:
        let du = deg[u]
        let pu = pos[u]
        let pw = bin[du]
        let w = result[pw]
        if u != w:
          pos[u] = pw
          result[pu] = w
          pos[w] = pu
          result[pw] = u
        inc bin[du]
        dec deg[u]

proc colIndependentSetOrder(adj: seq[seq[int]]): seq[int] =
  ## NetworkX ``strategy_independent_set`` (GIS): repeatedly extract a
  ## maximal independent set from the uncolored vertices by taking a vertex
  ## of minimum degree in the remaining candidate subgraph and discarding
  ## its neighbours. Bucket queue per round: O(k·(n + m)) for k rounds.
  let n = adj.len
  result = newSeqOfCap[int](n)
  var done = newSeq[bool](n)
  var inCand = newSeq[bool](n)
  var deg = newSeq[int](n)
  var head = newSeq[int](n + 1)
  var nxt = newSeq[int](n)
  var prv = newSeq[int](n)
  var alive = newSeq[int](n)
  for i in 0 ..< n: alive[i] = i

  template unlink(x: int) =
    if prv[x] >= 0: nxt[prv[x]] = nxt[x] else: head[deg[x]] = nxt[x]
    if nxt[x] >= 0: prv[nxt[x]] = prv[x]

  template link(x: int) =
    prv[x] = -1
    nxt[x] = head[deg[x]]
    if head[deg[x]] >= 0: prv[head[deg[x]]] = x
    head[deg[x]] = x

  var removed: seq[int]
  var chosen: seq[int]
  while alive.len > 0:
    var maxD = 0
    for v in alive: inCand[v] = true
    for v in alive:
      var d = 0
      for u in adj[v]:
        if inCand[u]: inc d
      deg[v] = d
      maxD = max(maxD, d)
    for d in 0 .. maxD: head[d] = -1
    for i in countdown(alive.len - 1, 0): link(alive[i])
    var candCount = alive.len
    var minD = 0
    chosen.setLen(0)
    while candCount > 0:
      while head[minD] < 0: inc minD
      let v = head[minD]
      chosen.add(v)
      removed.setLen(0)
      removed.add(v)
      for u in adj[v]:
        if inCand[u]: removed.add(u)
      for x in removed:
        inCand[x] = false
        unlink(x)
        dec candCount
      for x in removed:
        for y in adj[x]:
          if inCand[y]:
            unlink(y)
            dec deg[y]
            link(y)
            if deg[y] < minD: minD = deg[y]
    for v in chosen:
      result.add(v)
      done[v] = true
    var k = 0
    for v in alive:
      if not done[v]:
        alive[k] = v
        inc k
    alive.setLen(k)

proc colConnectedOrder(adj: seq[seq[int]], dfs: bool): seq[int] =
  ## NetworkX ``strategy_connected_sequential``: each connected component
  ## in BFS or DFS (preorder) discovery order. O(n + m).
  let n = adj.len
  result = newSeqOfCap[int](n)
  var seen = newSeq[bool](n)
  var stack: seq[tuple[v, i: int]]
  for s in 0 ..< n:
    if seen[s]: continue
    seen[s] = true
    let first = result.len
    result.add(s)
    if not dfs:
      var h = first
      while h < result.len:
        let v = result[h]
        inc h
        for u in adj[v]:
          if not seen[u]:
            seen[u] = true
            result.add(u)
    else:
      stack.setLen(0)
      stack.add((s, 0))
      while stack.len > 0:
        let top = stack.len - 1
        let v = stack[top].v
        let i = stack[top].i
        if i < adj[v].len:
          stack[top].i = i + 1
          let u = adj[v][i]
          if not seen[u]:
            seen[u] = true
            result.add(u)
            stack.add((u, 0))
        else:
          discard stack.pop()

proc colDsatur(adj: seq[seq[int]]): seq[int] =
  ## Brélaz's DSatur: repeatedly color the uncolored vertex with the most
  ## distinct neighbour colors (saturation), breaking ties by degree in the
  ## uncolored subgraph and then by index, with the smallest feasible
  ## color. Lazy binary heap: O((n + m) log n).
  let n = adj.len
  result = newSeq[int](n)
  for i in 0 ..< n: result[i] = -1
  var sat = newSeq[int](n)
  var udeg = newSeq[int](n)
  var nbrColors = newSeq[HashSet[int]](n)
  var heap = initHeapQueue[(int, int, int)]()
  for v in 0 ..< n:
    udeg[v] = adj[v].len
    heap.push((0, -udeg[v], v))
  var colored = 0
  while colored < n:
    let (ns, nd, v) = heap.pop()
    if result[v] >= 0 or -ns != sat[v] or -nd != udeg[v]: continue
    var c = 0
    while c in nbrColors[v]: inc c
    result[v] = c
    inc colored
    for u in adj[v]:
      if result[u] < 0:
        dec udeg[u]
        if not nbrColors[u].containsOrIncl(c):
          inc sat[u]
        heap.push((-sat[u], -udeg[u], u))

proc colNumColors(colors: seq[int]): int =
  for c in colors: result = max(result, c + 1)

# =============================================================================
# Greedy coloring
# =============================================================================

proc greedyColor*[N](g: Graph[N], strategy: string = "largest_first",
                     seed: int = 0): Table[N, int] =
  ## Greedy (first-fit) graph coloring: nodes are colored in a strategy
  ## dependent order, each with the smallest color (``0, 1, ...``) not used
  ## by an already colored neighbour (NetworkX ``greedy_color``).
  ##
  ## Strategies:
  ## * ``"largest_first"`` (default): non-increasing degree, ties in
  ##   ``g.nodes`` order (self-loops count twice, as in ``degree``). O(n + m).
  ## * ``"smallest_last"``: reverse of the minimum-degree peeling order
  ##   (Matula & Beck 1983), bucket queue O(n + m); uses at most
  ##   degeneracy + 1 colors.
  ## * ``"sequential"``: ``g.nodes`` order. O(n + m).
  ## * ``"random_sequential"``: uniformly shuffled order from
  ##   ``initRand(seed)``. O(n + m).
  ## * ``"independent_set"``: greedy independent sets (GIS) - each round
  ##   extracts a maximal independent set of the uncolored nodes by
  ##   repeatedly taking a minimum-degree candidate. O(k·(n + m)) for k
  ##   colors.
  ## * ``"connected_sequential_bfs"`` / ``"connected_sequential"`` and
  ##   ``"connected_sequential_dfs"``: per connected component, BFS / DFS
  ##   discovery order. O(n + m).
  ## * ``"saturation_largest_first"`` / ``"DSATUR"`` / ``"dsatur"``: DSatur
  ##   (Brélaz 1979) - always color the node with the most distinctly
  ##   colored neighbours, ties by degree among uncolored nodes. Exact on
  ##   bipartite graphs, cycles and wheels. O((n + m) log n).
  ##
  ## An empty graph yields an empty table; an unknown strategy on a
  ## non-empty graph raises ``ValueError``. Self-loops are ignored.
  result = initTable[N, int]()
  var nodes: seq[N]
  let adj = colIndexGraph(g, nodes)
  let n = adj.len
  if n == 0:
    return
  var colors: seq[int]
  case strategy
  of "largest_first":
    var deg = newSeq[int](n)
    for i in 0 ..< n: deg[i] = g.degree(nodes[i])
    colors = colFirstFit(adj, colLargestFirst(deg))
  of "smallest_last":
    var order = colDegeneracyOrder(adj)
    order.reverse()
    colors = colFirstFit(adj, order)
  of "sequential":
    var order = newSeq[int](n)
    for i in 0 ..< n: order[i] = i
    colors = colFirstFit(adj, order)
  of "random_sequential":
    var order = newSeq[int](n)
    for i in 0 ..< n: order[i] = i
    var rng = initRand(seed)
    rng.shuffle(order)
    colors = colFirstFit(adj, order)
  of "independent_set":
    colors = colFirstFit(adj, colIndependentSetOrder(adj))
  of "connected_sequential", "connected_sequential_bfs":
    colors = colFirstFit(adj, colConnectedOrder(adj, false))
  of "connected_sequential_dfs":
    colors = colFirstFit(adj, colConnectedOrder(adj, true))
  of "saturation_largest_first", "DSATUR", "dsatur":
    colors = colDsatur(adj)
  else:
    raise newException(ValueError, "unknown coloring strategy: " & strategy)
  for i in 0 ..< n:
    result[nodes[i]] = colors[i]

proc chromaticNumber*[N](g: Graph[N]): int =
  ## Upper bound on the chromatic number: the fewer colors used by the
  ## ``"smallest_last"`` and ``"DSATUR"`` greedy colorings. O((n + m) log n).
  ## Not guaranteed to be optimal (it is exact e.g. for complete,
  ## bipartite, cycle and wheel graphs); use ``chromaticNumberExact`` for
  ## the exact value. Returns 0 for the empty graph.
  var nodes: seq[N]
  let adj = colIndexGraph(g, nodes)
  if adj.len == 0: return 0
  var order = colDegeneracyOrder(adj)
  order.reverse()
  min(colNumColors(colFirstFit(adj, order)), colNumColors(colDsatur(adj)))

# =============================================================================
# Exact coloring (DSatur-based branch and bound)
# =============================================================================

type
  ColExactCtx = object
    n, cap: int
    color: seq[int]
    cnt: seq[int]        ## cnt[v*cap + c] = neighbours of v colored c
    sat, udeg: seq[int]
    ub: int
    best: seq[int]
    target: int
    stop: bool

proc colAssign(ctx: var ColExactCtx, adj: seq[seq[int]], v, c: int) =
  ctx.color[v] = c
  for u in adj[v]:
    let k = u * ctx.cap + c
    if ctx.cnt[k] == 0: inc ctx.sat[u]
    inc ctx.cnt[k]
    dec ctx.udeg[u]

proc colUnassign(ctx: var ColExactCtx, adj: seq[seq[int]], v, c: int) =
  ctx.color[v] = -1
  for u in adj[v]:
    let k = u * ctx.cap + c
    dec ctx.cnt[k]
    if ctx.cnt[k] == 0: dec ctx.sat[u]
    inc ctx.udeg[u]

proc colExactSearch(ctx: var ColExactCtx, adj: seq[seq[int]],
                    colored, used: int) =
  if colored == ctx.n:
    ctx.ub = used
    ctx.best = ctx.color
    if used <= ctx.target: ctx.stop = true
    return
  var v = -1
  var bs = -1
  var bd = -1
  for u in 0 ..< ctx.n:
    if ctx.color[u] < 0:
      let s = ctx.sat[u]
      if s > bs or (s == bs and ctx.udeg[u] > bd):
        v = u
        bs = s
        bd = ctx.udeg[u]
  # A complete coloring must use fewer than ub colors to improve; the
  # selected vertex already sees ``bs`` distinct colors.
  if bs >= ctx.ub - 1: return
  var c = 0
  while c < min(used + 1, ctx.ub - 1):
    if ctx.cnt[v * ctx.cap + c] == 0:
      colAssign(ctx, adj, v, c)
      colExactSearch(ctx, adj, colored + 1, max(used, c + 1))
      colUnassign(ctx, adj, v, c)
      if ctx.stop: return
    inc c

proc colExactComponent(adj: seq[seq[int]], target: int): seq[int] =
  ## Optimal coloring of one connected component, or any coloring with at
  ## most ``target`` colors when one exists (``target`` is a lower bound
  ## already forced elsewhere).
  let n = adj.len
  if n == 1: return @[0]
  # Upper bound: best of DSatur and smallest-last.
  var bestColors = colDsatur(adj)
  var order = colDegeneracyOrder(adj)
  order.reverse()
  let sl = colFirstFit(adj, order)
  if colNumColors(sl) < colNumColors(bestColors): bestColors = sl
  let ub = colNumColors(bestColors)
  if ub <= max(target, 2):
    return bestColors
  # Lower bound and symmetry breaking: a maximum clique, pre-colored.
  var cg = newGraph[int]()
  for v in 0 ..< n:
    cg.addNode(v)
    for u in adj[v]:
      if u > v: cg.addEdge(v, u)
  var clique: seq[int]
  for v in maxClique(cg): clique.add(v)
  clique.sort()
  if ub <= max(target, clique.len):
    return bestColors
  var ctx: ColExactCtx
  ctx.n = n
  ctx.cap = ub
  ctx.color = newSeq[int](n)
  for i in 0 ..< n: ctx.color[i] = -1
  ctx.cnt = newSeq[int](n * ub)
  ctx.sat = newSeq[int](n)
  ctx.udeg = newSeq[int](n)
  for v in 0 ..< n: ctx.udeg[v] = adj[v].len
  ctx.ub = ub
  ctx.best = bestColors
  ctx.target = max(target, clique.len)
  for i, v in clique: colAssign(ctx, adj, v, i)
  colExactSearch(ctx, adj, clique.len, clique.len)
  ctx.best

proc colExact(adj: seq[seq[int]]): seq[int] =
  ## Optimal coloring of the whole index graph, component by component.
  let n = adj.len
  result = newSeq[int](n)
  var comp = newSeq[int](n)
  for i in 0 ..< n: comp[i] = -1
  var loc = newSeq[int](n)
  var chi = 0
  var members: seq[int]
  for s in 0 ..< n:
    if comp[s] >= 0: continue
    members.setLen(0)
    members.add(s)
    comp[s] = s
    var h = 0
    while h < members.len:
      let v = members[h]
      inc h
      for u in adj[v]:
        if comp[u] < 0:
          comp[u] = s
          members.add(u)
    for i, v in members: loc[v] = i
    var sub = newSeq[seq[int]](members.len)
    for i, v in members:
      sub[i] = newSeqOfCap[int](adj[v].len)
      for u in adj[v]: sub[i].add(loc[u])
    let col = colExactComponent(sub, chi)
    for i, v in members: result[v] = col[i]
    chi = max(chi, colNumColors(col))

proc exactColoring*[N](g: Graph[N]): Table[N, int] =
  ## Return an optimal (minimum number of colors) proper coloring of ``g``
  ## with colors ``0 ..< chromaticNumberExact(g)``.
  ##
  ## DSatur-based branch and bound (Brélaz 1979; San Segundo, "A new
  ## DSATUR-based algorithm for exact vertex coloring", Computers & OR,
  ## 2012), run per connected component: the incumbent comes from the DSatur
  ## and smallest-last heuristics, a maximum clique (exact, see
  ## ``maxClique``) is pre-colored as lower bound and symmetry breaker, the
  ## branching vertex has maximum saturation (ties: maximum uncolored
  ## degree), a new color is only opened as the next unused one, and the
  ## search stops as soon as the clique bound is met. Exponential in the
  ## worst case (the problem is NP-hard); intended for graphs with up to a
  ## few hundred nodes or with a tight clique bound. Self-loops are ignored.
  result = initTable[N, int]()
  var nodes: seq[N]
  let adj = colIndexGraph(g, nodes)
  let col = colExact(adj)
  for i in 0 ..< nodes.len:
    result[nodes[i]] = col[i]

proc chromaticNumberExact*[N](g: Graph[N]): int =
  ## Return the chromatic number χ(G) exactly (0 for the empty graph, 1 for
  ## a graph without edges). Uses the branch and bound of
  ## ``exactColoring``; self-loops are ignored.
  var nodes: seq[N]
  let adj = colIndexGraph(g, nodes)
  colNumColors(colExact(adj))

# =============================================================================
# Extended Coloring (#129)
# =============================================================================

proc equitableColor*[N](g: Graph[N], numColors: int): Table[N, int] =
  ## Compute an equitable coloring using at most numColors colors.
  ## Each color class differs in size by at most 1.
  ## Uses greedy approach with balancing.
  result = greedyColor(g)
  # Count color classes
  var colorCount = initTable[int, int]()
  for c in result.values:
    colorCount[c] = colorCount.getOrDefault(c, 0) + 1
  # Rebalance: try to move nodes to underrepresented colors
  let targetSize = (g.numberOfNodes() + numColors - 1) div numColors
  for _ in 0 ..< 10:
    var changed = false
    for node in g.nodes:
      let curColor = result[node]
      if colorCount.getOrDefault(curColor, 0) <= targetSize:
        continue
      # Try to move to an underrepresented valid color
      var usedByNeighbors = initHashSet[int]()
      for nbr in g.neighbors(node):
        usedByNeighbors.incl(result[nbr])
      for c in 0 ..< numColors:
        if c notin usedByNeighbors and
           colorCount.getOrDefault(c, 0) < targetSize and c != curColor:
          colorCount[curColor] = colorCount.getOrDefault(curColor, 0) - 1
          colorCount[c] = colorCount.getOrDefault(c, 0) + 1
          result[node] = c
          changed = true
          break
    if not changed: break
