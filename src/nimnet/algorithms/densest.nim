## Densest subgraph
##
## Finds a node set ``S`` maximising the density ``|E(S)| / |S|`` (edges
## with both endpoints in ``S`` divided by the number of nodes, the
## NetworkX ``densest_subgraph`` convention; not the graph-theoretic
## ``2|E|/(|S|(|S|-1))``). A self-loop counts as one edge of ``E(S)``.
## Edge weights are ignored.
##
## References:
## * Charikar M. "Greedy approximation algorithms for finding dense
##   components in a graph". APPROX 2000, LNCS 1913.
## * Boob D., Gao Y., Peng R., Sawlani S., Tsourakakis C., Wang D.,
##   Wang J. "Flowless: Extracting densest subgraphs without flow
##   computations". The Web Conference (WWW) 2020.
## * Chekuri C., Quanrud K., Torres M. R. "Densest subgraph:
##   Supermodularity, iterative peeling, and flow". SODA 2022.
## * Harb E., Quanrud K., Chekuri C. "Faster and scalable algorithms for
##   densest subgraph and decomposition". NeurIPS 2022.
## * Goldberg A. V. "Finding a maximum density subgraph". Technical Report
##   UCB/CSD-84-171, UC Berkeley, 1984.
## * Dinkelbach W. "On nonlinear fractional programming". Management
##   Science 13(7), 1967.

import std/[tables, sets, heapqueue, math]
import ../graph

type
  DsInput = object
    n, m: int                 ## nodes; edges including self-loops
    adj: seq[seq[int]]        ## loop-free neighbour lists
    loops: seq[int]           ## 1 when the node has a self-loop
    eu, ev: seq[int]          ## all edges (g.edges order), loops included

proc dsIndex[N](g: Graph[N], nodes: var seq[N]): DsInput =
  let n = g.numberOfNodes()
  result.n = n
  nodes = newSeqOfCap[N](n)
  var idx = initTable[N, int](n)
  for v in g.nodes:
    idx[v] = nodes.len
    nodes.add(v)
  result.adj = newSeq[seq[int]](n)
  result.loops = newSeq[int](n)
  for i in 0 ..< n:
    for w in g.adj[nodes[i]].keys:
      let j = idx[w]
      if j == i:
        result.loops[i] = 1
        result.eu.add(i)
        result.ev.add(i)
      else:
        result.adj[i].add(j)
        if j > i:
          result.eu.add(i)
          result.ev.add(j)
  result.m = result.eu.len

proc dsBetter(e1, n1, e2, n2: int): bool {.inline.} =
  ## ``e1/n1 > e2/n2`` for non-negative counts (``n2 == 0`` means "none").
  if n2 == 0: return n1 > 0 and e1 > 0
  e1 * n2 > e2 * n1

proc dsSuffixSet(order: seq[int], step, n: int): seq[bool] =
  ## Nodes still present after the first ``step`` removals of ``order``.
  result = newSeq[bool](n)
  for i in step ..< order.len: result[order[i]] = true

# =============================================================================
# Charikar greedy peeling (bucket queue, O(n + m))
# =============================================================================

proc dsCharikar(d: DsInput): seq[bool] =
  let n = d.n
  var deg = newSeq[int](n)
  var md = 0
  for v in 0 ..< n:
    deg[v] = d.adj[v].len + d.loops[v]
    md = max(md, deg[v])
  var head = newSeq[int](md + 1)
  for i in 0 .. md: head[i] = -1
  var nxt = newSeq[int](n)
  var prv = newSeq[int](n)
  template unlink(x: int) =
    if prv[x] >= 0: nxt[prv[x]] = nxt[x] else: head[deg[x]] = nxt[x]
    if nxt[x] >= 0: prv[nxt[x]] = prv[x]
  template link(x: int) =
    prv[x] = -1
    nxt[x] = head[deg[x]]
    if head[deg[x]] >= 0: prv[head[deg[x]]] = x
    head[deg[x]] = x
  for v in countdown(n - 1, 0): link(v)
  var removed = newSeq[bool](n)
  var order = newSeqOfCap[int](n)
  var edges = d.m
  var bestE = 0
  var bestN = 0
  var bestStep = 0
  var minD = 0
  for step in 0 ..< n:
    if dsBetter(edges, n - step, bestE, bestN):
      bestE = edges
      bestN = n - step
      bestStep = step
    while head[minD] < 0: inc minD
    let v = head[minD]
    unlink(v)
    removed[v] = true
    order.add(v)
    edges -= d.loops[v]
    for u in d.adj[v]:
      if not removed[u]:
        unlink(u)
        dec deg[u]
        link(u)
        dec edges
    if minD > 0: dec minD
  dsSuffixSet(order, bestStep, n)

# =============================================================================
# Greedy++ (iterative load peeling)
# =============================================================================

proc dsGreedyPP(d: DsInput, iterations: int): seq[bool] =
  let n = d.n
  var loads = newSeq[int](n)
  var cur = newSeq[int](n)
  var deg = newSeq[int](n)
  var removed = newSeq[bool](n)
  var order = newSeqOfCap[int](n)
  var bestOrder: seq[int]
  var bestE = 0
  var bestN = 0
  var bestStep = 0
  for _ in 0 ..< iterations:
    var heap = initHeapQueue[(int, int, int)]()
    var counter = 0
    for v in 0 ..< n:
      deg[v] = d.adj[v].len + d.loops[v]
      cur[v] = loads[v] + deg[v]
      removed[v] = false
      heap.push((cur[v], counter, v))
      inc counter
    order.setLen(0)
    var edges = d.m
    var improved = false
    while order.len < n:
      let left = n - order.len
      if dsBetter(edges, left, bestE, bestN):
        bestE = edges
        bestN = left
        bestStep = order.len
        improved = true
      let (val, _, v) = heap.pop()
      if removed[v] or val != cur[v]: continue
      loads[v] += deg[v]
      edges -= d.loops[v]
      for u in d.adj[v]:
        if not removed[u]:
          dec deg[u]
          dec edges
          cur[u] = loads[u] + deg[u]
          heap.push((cur[u], counter, u))
          inc counter
      removed[v] = true
      order.add(v)
    if improved: bestOrder = order
  dsSuffixSet(bestOrder, bestStep, n)

# =============================================================================
# FISTA (Harb, Quanrud & Chekuri 2022) + fractional peeling
# =============================================================================

proc dsFista(d: DsInput, iterations: int): seq[bool] =
  let n = d.n
  let m = d.m
  let h = 2 * m
  # Half-edge e (< m) is eu[e] -> ev[e]; e + m is its reverse.
  var src = newSeq[int](h)
  for e in 0 ..< m:
    src[e] = d.eu[e]
    src[e + m] = d.ev[e]
  var maxDeg = 0
  for v in 0 ..< n: maxDeg = max(maxDeg, d.adj[v].len + 2 * d.loops[v])
  # Step 1/L with L = 2 * maxDeg; NetworkX's 0.9/maxDeg can fail to converge.
  let lr = 0.5 / float(maxDeg)
  var x = newSeq[float](h)
  var y = newSeq[float](h)
  var z = newSeq[float](h)
  var b = newSeq[float](n)
  for i in 0 ..< h:
    x[i] = 0.5
    y[i] = 0.5
  var tk = 1.0
  for _ in 0 ..< iterations:
    for v in 0 ..< n: b[v] = 0.0
    for i in 0 ..< h: b[src[i]] += y[i]
    for i in 0 ..< h: z[i] = y[i] - 2.0 * lr * b[src[i]]
    let tknew = (1.0 + sqrt(1.0 + 4.0 * tk * tk)) / 2.0
    for i in 0 ..< h:
      let r = if i < m: i + m else: i - m
      let nx = clamp((z[i] - z[r] + 1.0) / 2.0, 0.0, 1.0)
      y[i] = nx + ((tk - 1.0) / tknew) * (nx - x[i]) + (tk / tknew) * (nx - y[i])
      x[i] = nx
    tk = tknew
  for v in 0 ..< n: b[v] = 0.0
  for i in 0 ..< h: b[src[i]] += x[i]
  # For node v: (neighbour u, half-edge u -> v).
  var incid = newSeq[seq[(int, int)]](n)
  for e in 0 ..< m:
    let a = d.eu[e]
    let c = d.ev[e]
    if a != c:
      incid[c].add((a, e))
      incid[a].add((c, e + m))
  var heap = initHeapQueue[(float, int, int)]()
  var ver = newSeq[int](n)
  var counter = 0
  for v in 0 ..< n:
    heap.push((b[v], counter, v))
    ver[v] = counter
    inc counter
  var removed = newSeq[bool](n)
  var order = newSeqOfCap[int](n)
  var edges = m
  var bestE = 0
  var bestN = 0
  var bestStep = 0
  while order.len < n:
    let left = n - order.len
    if dsBetter(edges, left, bestE, bestN):
      bestE = edges
      bestN = left
      bestStep = order.len
    var v = -1
    while true:
      let (_, c, w) = heap.pop()
      if not removed[w] and ver[w] == c:
        v = w
        break
    edges -= d.loops[v]
    for (u, he) in incid[v]:
      if not removed[u]:
        let nb = b[u] - x[he]
        dec edges
        if nb < b[u]:
          b[u] = nb
          heap.push((nb, counter, u))
          ver[u] = counter
          inc counter
    removed[v] = true
    order.add(v)
  dsSuffixSet(order, bestStep, n)

# =============================================================================
# Exact: Goldberg's construction + Dinkelbach iteration, private Dinic
# =============================================================================

type
  DsFlow = object
    head, nxt, to, level, it: seq[int]
    cap: seq[int64]

proc dsAddArc(f: var DsFlow, a, b: int) =
  f.to.add(b)
  f.nxt.add(f.head[a])
  f.head[a] = f.to.len - 1
  f.cap.add(0)
  f.to.add(a)
  f.nxt.add(f.head[b])
  f.head[b] = f.to.len - 1
  f.cap.add(0)

proc dsBfs(f: var DsFlow, s, t: int): bool =
  for i in 0 ..< f.level.len: f.level[i] = -1
  f.level[s] = 0
  var q = @[s]
  var h = 0
  while h < q.len:
    let v = q[h]
    inc h
    var a = f.head[v]
    while a >= 0:
      let w = f.to[a]
      if f.cap[a] > 0 and f.level[w] < 0:
        f.level[w] = f.level[v] + 1
        q.add(w)
      a = f.nxt[a]
  f.level[t] >= 0

proc dsBlocking(f: var DsFlow, s, t: int): int64 =
  ## Iterative Dinic blocking flow (no recursion depth limits).
  var path: seq[int]
  var v = s
  while true:
    if v == t:
      var bott = high(int64)
      for a in path: bott = min(bott, f.cap[a])
      for a in path:
        f.cap[a] -= bott
        f.cap[a xor 1] += bott
      result += bott
      var k = 0
      while k < path.len and f.cap[path[k]] > 0: inc k
      path.setLen(k)
      v = if k == 0: s else: f.to[path[k - 1]]
      continue
    var advanced = false
    while f.it[v] >= 0:
      let a = f.it[v]
      let w = f.to[a]
      if f.cap[a] > 0 and f.level[w] == f.level[v] + 1:
        path.add(a)
        v = w
        advanced = true
        break
      f.it[v] = f.nxt[a]
    if not advanced:
      if v == s: break
      f.level[v] = -1
      let a = path.pop()
      v = f.to[a xor 1]
      f.it[v] = f.nxt[a]

proc dsExact(d: DsInput): seq[bool] =
  let n = d.n
  let s = n
  let t = n + 1
  var f: DsFlow
  f.head = newSeq[int](n + 2)
  for i in 0 ..< n + 2: f.head[i] = -1
  f.level = newSeq[int](n + 2)
  f.it = newSeq[int](n + 2)
  var deg = newSeq[int64](n)
  for v in 0 ..< n:
    deg[v] = int64(d.adj[v].len + 2 * d.loops[v])
  # Arc layout: 2v = s -> v, 2n + 2v = v -> t, then one pair per edge.
  for v in 0 ..< n: dsAddArc(f, s, v)
  for v in 0 ..< n: dsAddArc(f, v, t)
  var edgeArcs: seq[int]
  for e in 0 ..< d.m:
    if d.eu[e] != d.ev[e]:
      edgeArcs.add(f.to.len)
      dsAddArc(f, d.eu[e], d.ev[e])
  # Start from the whole graph: density p / q.
  var p = int64(d.m)
  var q = int64(n)
  var inS = newSeq[bool](n)
  var canReach = newSeq[bool](n + 2)
  while true:
    # Cut(S) = 2qm - 2(q|E(S)| - p|S|) with capacities
    # s->v: q·deg(v), v->t: 2p, u<->v: q.
    for v in 0 ..< n:
      f.cap[2 * v] = q * deg[v]
      f.cap[2 * v + 1] = 0
      f.cap[2 * n + 2 * v] = 2 * p
      f.cap[2 * n + 2 * v + 1] = 0
    for a in edgeArcs:
      f.cap[a] = q
      f.cap[a + 1] = q
    while dsBfs(f, s, t):
      for i in 0 ..< n + 2: f.it[i] = f.head[i]
      discard dsBlocking(f, s, t)
    # Maximal minimum cut: S = nodes that cannot reach t in the residual
    # graph (the largest maximiser of q|E(S)| - p|S|).
    for i in 0 ..< n + 2: canReach[i] = false
    canReach[t] = true
    var stack = @[t]
    while stack.len > 0:
      let x = stack.pop()
      var a = f.head[x]
      while a >= 0:
        let w = f.to[a]
        if not canReach[w] and f.cap[a xor 1] > 0:
          canReach[w] = true
          stack.add(w)
        a = f.nxt[a]
    var sz = 0'i64
    for v in 0 ..< n:
      inS[v] = not canReach[v]
      if inS[v]: inc sz
    var es = 0'i64
    for e in 0 ..< d.m:
      if inS[d.eu[e]] and inS[d.ev[e]]: inc es
    if sz == 0 or q * es - p * sz <= 0:
      break
    p = es
    q = sz
  inS

# =============================================================================
# Public API
# =============================================================================

proc densestSubgraph*[N](g: Graph[N], iterations: int = 1,
                         algorithm: string = "fista"):
                         tuple[density: float, nodes: HashSet[N]] =
  ## Densest subgraph (NetworkX ``approximation.densest_subgraph``):
  ## returns ``(density, S)`` where ``density = |E(S)| / |S|``. Graphs
  ## without edges yield ``(0.0, {})``.
  ##
  ## ``algorithm``:
  ## * ``"fista"`` (default, as NetworkX): FISTA projected gradient on the
  ##   convex load-balancing program for ``iterations`` steps, then
  ##   fractional peeling (Harb, Quanrud & Chekuri, NeurIPS 2022).
  ##   O(iterations·m + m log n); converges to the optimum as iterations
  ##   grow. Deviation from NetworkX: the step size is ``1/L = 1/(2Δ)``
  ##   (NetworkX uses ``0.9/Δ``, which exceeds ``1/L`` and can stall at
  ##   a suboptimal set, e.g. on a 3-node path plus a disjoint edge) and
  ##   arithmetic is float64 (NetworkX uses float32).
  ## * ``"greedy++"`` (alias ``"greedy_plus_plus"``): Greedy++ load peeling
  ##   (Boob et al., WWW 2020), a (1-ε)-approximation after
  ##   O(Δ log n / ε²) iterations (Chekuri, Quanrud & Torres, SODA 2022).
  ##   O(iterations·(n + m) log n). One iteration is Charikar's peeling.
  ##   A self-loop adds 1 to its node's peeling degree (NetworkX adds 2,
  ##   which prevents convergence on graphs with self-loops); loop-free
  ##   graphs are unaffected.
  ## * ``"charikar"``: Charikar's greedy peeling (APPROX 2000), a
  ##   1/2-approximation, bucket queue O(n + m); ``iterations`` is ignored.
  ## * ``"exact"``: optimal density via Goldberg's min-cut construction
  ##   (Goldberg 1984) solved by Dinkelbach iteration with an internal
  ##   Dinic max flow; returns the maximal densest subgraph (the union of
  ##   all optimal sets). Polynomial (a few max-flow calls on an
  ##   ``O(n + m)`` network); ``iterations`` is ignored.
  ##
  ## Approximate methods break ties deterministically. ``iterations < 1``
  ## raises ``ValueError`` for ``"fista"`` and ``"greedy++"``; unknown
  ## algorithms raise ``ValueError``.
  if algorithm notin ["fista", "greedy++", "greedy_plus_plus", "charikar", "exact"]:
    raise newException(ValueError, algorithm & " is not a valid choice for an algorithm.")
  result.nodes = initHashSet[N]()
  result.density = 0.0
  var nodes: seq[N]
  let d = dsIndex(g, nodes)
  if d.m == 0: return
  if algorithm in ["fista", "greedy++", "greedy_plus_plus"] and iterations < 1:
    raise newException(ValueError,
      "The number of iterations must be an integer >= 1. Provided: " & $iterations)
  let chosen =
    case algorithm
    of "fista": dsFista(d, iterations)
    of "greedy++", "greedy_plus_plus": dsGreedyPP(d, iterations)
    of "charikar": dsCharikar(d)
    else: dsExact(d)
  var cnt = 0
  for v in 0 ..< d.n:
    if chosen[v]:
      result.nodes.incl(nodes[v])
      inc cnt
  var es = 0
  for e in 0 ..< d.m:
    if chosen[d.eu[e]] and chosen[d.ev[e]]: inc es
  if cnt > 0:
    result.density = float(es) / float(cnt)
