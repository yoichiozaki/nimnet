## k-core, k-truss and onion decompositions
##
## Identifies dense subgraph regions through iterative degree (core) or
## triangle-support (truss) pruning. All decompositions run on dense
## ``0..n-1`` node indices (``g.nodes`` order) with bucket queues, so the
## node type only needs ``hash`` and ``==``.
##
## References:
## * Batagelj V., Zaversnik M. "An O(m) algorithm for cores decomposition
##   of networks". arXiv:cs/0310049, 2003.
## * Wang J., Cheng J. "Truss decomposition in massive networks". PVLDB
##   5(9), 2012.
## * Hébert-Dufresne L., Grochow J. A., Allard A. "Multi-scale structure
##   and topological anomaly detection via a new network statistic: The
##   onion decomposition". Scientific Reports 6, 31708, 2016.

import std/tables
import ../graph
import ../digraph

# =============================================================================
# Internal helpers
# =============================================================================

proc coreIndex[N](g: Graph[N], nodes: var seq[N]): seq[seq[int]] =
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

proc coreBZ(adj: seq[seq[int]], deg: var seq[int]) =
  ## Batagelj–Zaversnik core decomposition. ``deg`` holds the initial
  ## degrees on entry (possibly including a constant self-loop term) and
  ## the core numbers on exit. Removing ``v`` decrements the degree of every
  ## entry of ``adj[v]`` (with multiplicity). O(n + m + max degree).
  let n = adj.len
  if n == 0: return
  var md = 0
  for v in 0 ..< n: md = max(md, deg[v])
  var bin = newSeq[int](md + 1)
  for v in 0 ..< n: inc bin[deg[v]]
  var start = 0
  for d in 0 .. md:
    let num = bin[d]
    bin[d] = start
    start += num
  var pos = newSeq[int](n)
  var vert = newSeq[int](n)
  for v in 0 ..< n:
    pos[v] = bin[deg[v]]
    vert[pos[v]] = v
    inc bin[deg[v]]
  for d in countdown(md, 1): bin[d] = bin[d - 1]
  bin[0] = 0
  for i in 0 ..< n:
    let v = vert[i]
    for u in adj[v]:
      if deg[u] > deg[v]:
        let du = deg[u]
        let pu = pos[u]
        let pw = bin[du]
        let w = vert[pw]
        if u != w:
          pos[u] = pw
          vert[pu] = w
          pos[w] = pu
          vert[pw] = u
        inc bin[du]
        dec deg[u]

# =============================================================================
# k-core decomposition
# =============================================================================

proc coreNumber*[N](g: Graph[N]): Table[N, int] =
  ## Compute the core number of each node: the largest k such that the node
  ## belongs to the k-core (maximal subgraph of minimum degree k).
  ##
  ## Batagelj–Zaversnik bucket algorithm on int arrays, O(n + m). A
  ## self-loop contributes 2 to the degree of its node and is never peeled
  ## (NetworkX instead rejects graphs with self-loops).
  result = initTable[N, int]()
  var nodes: seq[N]
  let adj = coreIndex(g, nodes)
  var deg = newSeq[int](adj.len)
  for i in 0 ..< adj.len: deg[i] = g.degree(nodes[i])
  coreBZ(adj, deg)
  for i in 0 ..< adj.len:
    result[nodes[i]] = deg[i]

proc coreNumber*[N](g: DiGraph[N], mode: string = "all"): Table[N, int] =
  ## Core numbers of a directed graph (Batagelj–Zaversnik, O(n + m)).
  ##
  ## * ``"all"`` (default, NetworkX ``core_number`` semantics): the degree
  ##   is in-degree + out-degree, so a reciprocated pair counts twice.
  ## * ``"in"``: k-in-cores (every node keeps in-degree >= k).
  ## * ``"out"``: k-out-cores (every node keeps out-degree >= k).
  ##
  ## A self-loop contributes to the degree (1 per direction) but is never
  ## peeled. Unknown modes raise ``ValueError``.
  if mode != "all" and mode != "in" and mode != "out":
    raise newException(ValueError, "unknown core mode: " & mode)
  result = initTable[N, int]()
  var nodes: seq[N]
  var idx = initTable[N, int]()
  for v in g.adj.keys:
    idx[v] = nodes.len
    nodes.add(v)
  let n = nodes.len
  var adj = newSeq[seq[int]](n)
  var deg = newSeq[int](n)
  for i in 0 ..< n:
    let v = nodes[i]
    if mode != "out":
      # In-degree of successors drops when v is removed.
      deg[i] += g.pred[v].len
      for w in g.adj[v].keys:
        if not (w == v): adj[i].add(idx[w])
    if mode != "in":
      deg[i] += g.adj[v].len
      for w in g.pred[v].keys:
        if not (w == v): adj[i].add(idx[w])
  coreBZ(adj, deg)
  for i in 0 ..< n:
    result[nodes[i]] = deg[i]

proc kCore*[N](g: Graph[N], k: int): Graph[N] =
  ## Return the k-core subgraph: the maximal subgraph where every node
  ## has degree >= k within the subgraph.
  let cores = coreNumber(g)
  result = newGraph[N]()
  for n in g.nodes:
    if cores.getOrDefault(n, 0) >= k:
      result.addNode(n)
  for (u, v) in g.edges:
    if cores.getOrDefault(u, 0) >= k and cores.getOrDefault(v, 0) >= k:
      result.addEdge(u, v)

proc kShell*[N](g: Graph[N], k: int): Graph[N] =
  ## Return the k-shell: nodes with core number exactly k.
  let cores = coreNumber(g)
  result = newGraph[N]()
  for n in g.nodes:
    if cores.getOrDefault(n, 0) == k:
      result.addNode(n)
  for (u, v) in g.edges:
    if cores.getOrDefault(u, 0) == k and cores.getOrDefault(v, 0) == k:
      result.addEdge(u, v)

proc kCrust*[N](g: Graph[N], k: int): Graph[N] =
  ## Return the k-crust: nodes with core number <= k.
  let cores = coreNumber(g)
  result = newGraph[N]()
  for n in g.nodes:
    if cores.getOrDefault(n, 0) <= k:
      result.addNode(n)
  for (u, v) in g.edges:
    if cores.getOrDefault(u, 0) <= k and cores.getOrDefault(v, 0) <= k:
      result.addEdge(u, v)

proc kCorona*[N](g: Graph[N], k: int): Graph[N] =
  ## Return the k-corona: nodes in the k-core that have exactly k
  ## neighbors in the k-core.
  let cores = coreNumber(g)
  result = newGraph[N]()
  for n in g.nodes:
    if cores.getOrDefault(n, 0) >= k:
      var coreNeighbors = 0
      for u in g.neighbors(n):
        if cores.getOrDefault(u, 0) >= k:
          coreNeighbors += 1
      if coreNeighbors == k:
        result.addNode(n)
  for (u, v) in g.edges:
    if u in result and v in result:
      result.addEdge(u, v)

# =============================================================================
# Truss decomposition (Wang & Cheng 2012)
# =============================================================================

type
  TrussData = object
    eu, ev: seq[int]       ## edge endpoints (indices), ``g.edges`` order
    truss: seq[int]

proc trussCompute[N](g: Graph[N], nodes: var seq[N]): TrussData =
  ## Truss number of every non-loop edge. Supports are counted by the
  ## degree-oriented triangle listing in O(m^1.5); edges are then peeled in
  ## non-decreasing support with a bucket queue, decrementing the support
  ## of the two other edges of each surviving triangle (Wang & Cheng 2012).
  ## Triangle partners are found by binary search in sorted adjacency, so
  ## the total time is O(m^1.5 log n) and the memory O(n + m).
  let n = g.numberOfNodes()
  nodes = newSeqOfCap[N](n)
  var idx = initTable[N, int](n)
  for v in g.nodes:
    idx[v] = nodes.len
    nodes.add(v)
  # Edges in g.edges order (u before v in node order), loops skipped.
  for i in 0 ..< n:
    for w in g.adj[nodes[i]].keys:
      let j = idx[w]
      if j > i:
        result.eu.add(i)
        result.ev.add(j)
  let m = result.eu.len
  result.truss = newSeq[int](m)
  if m == 0: return
  # CSR adjacency sorted by neighbour index, with edge ids.
  var deg = newSeq[int](n)
  for e in 0 ..< m:
    inc deg[result.eu[e]]
    inc deg[result.ev[e]]
  var off = newSeq[int](n + 1)
  for v in 0 ..< n: off[v + 1] = off[v] + deg[v]
  var fill = newSeq[int](n)
  for v in 0 ..< n: fill[v] = off[v]
  var tmpN = newSeq[int](2 * m)
  var tmpE = newSeq[int](2 * m)
  for e in 0 ..< m:
    let a = result.eu[e]
    let b = result.ev[e]
    tmpN[fill[a]] = b
    tmpE[fill[a]] = e
    inc fill[a]
    tmpN[fill[b]] = a
    tmpE[fill[b]] = e
    inc fill[b]
  # Transposing yields neighbour lists sorted by index without sorting.
  var nbr = newSeq[int](2 * m)
  var eid = newSeq[int](2 * m)
  for v in 0 ..< n: fill[v] = off[v]
  for u in 0 ..< n:
    for k in off[u] ..< off[u + 1]:
      let w = tmpN[k]
      nbr[fill[w]] = u
      eid[fill[w]] = tmpE[k]
      inc fill[w]
  tmpN = @[]
  tmpE = @[]
  # Support: orient u -> w when (deg, index) of u is smaller.
  template lower(a, b: int): bool =
    deg[a] < deg[b] or (deg[a] == deg[b] and a < b)
  var ooff = newSeq[int](n + 1)
  for u in 0 ..< n:
    var c = 0
    for k in off[u] ..< off[u + 1]:
      if lower(u, nbr[k]): inc c
    ooff[u + 1] = ooff[u] + c
  var onbr = newSeq[int](m)
  var oeid = newSeq[int](m)
  for u in 0 ..< n:
    var p = ooff[u]
    for k in off[u] ..< off[u + 1]:
      if lower(u, nbr[k]):
        onbr[p] = nbr[k]
        oeid[p] = eid[k]
        inc p
  var sup = newSeq[int](m)
  var stamp = newSeq[int](n)
  for v in 0 ..< n: stamp[v] = -1
  var markE = newSeq[int](n)
  for u in 0 ..< n:
    for k in ooff[u] ..< ooff[u + 1]:
      stamp[onbr[k]] = u
      markE[onbr[k]] = oeid[k]
    for k in ooff[u] ..< ooff[u + 1]:
      let v = onbr[k]
      let euv = oeid[k]
      for t in ooff[v] ..< ooff[v + 1]:
        let w = onbr[t]
        if stamp[w] == u:
          inc sup[euv]
          inc sup[markE[w]]
          inc sup[oeid[t]]
  onbr = @[]
  oeid = @[]
  # Bucket queue over supports (Batagelj–Zaversnik layout on edges).
  var ms = 0
  for e in 0 ..< m: ms = max(ms, sup[e])
  var bin = newSeq[int](ms + 1)
  for e in 0 ..< m: inc bin[sup[e]]
  var start = 0
  for d in 0 .. ms:
    let num = bin[d]
    bin[d] = start
    start += num
  var pos = newSeq[int](m)
  var order = newSeq[int](m)
  for e in 0 ..< m:
    pos[e] = bin[sup[e]]
    order[pos[e]] = e
    inc bin[sup[e]]
  for d in countdown(ms, 1): bin[d] = bin[d - 1]
  bin[0] = 0
  var done = newSeq[bool](m)

  template decrement(f: int) =
    let df = sup[f]
    let pf = pos[f]
    let pw = bin[df]
    let x = order[pw]
    if f != x:
      pos[f] = pw
      order[pf] = x
      pos[x] = pf
      order[pw] = f
    inc bin[df]
    dec sup[f]

  for i in 0 ..< m:
    let e = order[i]
    done[e] = true
    var x = result.eu[e]
    var y = result.ev[e]
    if deg[x] > deg[y]: swap(x, y)
    let lvl = sup[e]
    for k in off[x] ..< off[x + 1]:
      let w = nbr[k]
      let f = eid[k]
      if w == y or done[f]: continue
      # Binary search for edge (y, w).
      var lo = off[y]
      var hi = off[y + 1]
      while lo < hi:
        let mid = (lo + hi) shr 1
        if nbr[mid] < w: lo = mid + 1 else: hi = mid
      if lo == off[y + 1] or nbr[lo] != w: continue
      let h = eid[lo]
      if done[h]: continue
      if sup[f] > lvl: decrement(f)
      if sup[h] > lvl: decrement(h)
    result.truss[e] = lvl + 2

proc trussDecomposition*[N](g: Graph[N]): seq[tuple[u, v: N, truss: int]] =
  ## Truss decomposition: the truss number of every edge, i.e. the largest
  ## ``k`` such that the edge belongs to the k-truss (NetworkX ``k_truss``
  ## convention: in the k-truss every edge lies in at least ``k - 2``
  ## triangles, so every edge has truss number >= 2).
  ##
  ## Edges are listed in ``g.edges`` order and orientation. Self-loops are
  ## ignored (neither listed nor counted as triangle support).
  ##
  ## Wang & Cheng, "Truss decomposition in massive networks" (PVLDB 2012):
  ## O(m^1.5) triangle counting plus bucket peeling, O(m^1.5 log n) overall
  ## (binary-search edge lookups), O(n + m) memory.
  var nodes: seq[N]
  let d = trussCompute(g, nodes)
  result = newSeqOfCap[tuple[u, v: N, truss: int]](d.eu.len)
  for e in 0 ..< d.eu.len:
    result.add((nodes[d.eu[e]], nodes[d.ev[e]], d.truss[e]))

proc trussNumbers*[N](g: Graph[N]): Table[(N, N), int] =
  ## Truss number of every edge as a table keyed by both orientations
  ## ``(u, v)`` and ``(v, u)``. See ``trussDecomposition`` for the
  ## definition and complexity. Self-loops are ignored.
  var nodes: seq[N]
  let d = trussCompute(g, nodes)
  result = initTable[(N, N), int](2 * d.eu.len)
  for e in 0 ..< d.eu.len:
    let a = nodes[d.eu[e]]
    let b = nodes[d.ev[e]]
    result[(a, b)] = d.truss[e]
    result[(b, a)] = d.truss[e]

proc kTruss*[N](g: Graph[N], k: int): Graph[N] =
  ## Return the k-truss of g: the maximal subgraph where every edge
  ## participates in at least (k-2) triangles (NetworkX ``k_truss``).
  ##
  ## For ``k >= 2`` the result holds the edges whose truss number is at
  ## least ``k`` (see ``trussDecomposition``) and their endpoints, so nodes
  ## left without edges are dropped. For ``k < 2`` a copy of all nodes and
  ## edges of ``g`` is returned. Node and edge attributes are not copied
  ## and self-loops are ignored for ``k >= 2``. O(m^1.5 log n).
  result = newGraph[N]()
  if k < 2:
    for n in g.nodes:
      result.addNode(n)
    for (u, v) in g.edges:
      result.addEdge(u, v)
    return
  var nodes: seq[N]
  let d = trussCompute(g, nodes)
  for e in 0 ..< d.eu.len:
    if d.truss[e] >= k:
      result.addEdge(nodes[d.eu[e]], nodes[d.ev[e]])

# =============================================================================
# Onion Decomposition (#109)
# =============================================================================

proc onionLayers*[N](g: Graph[N]): Table[N, int] =
  ## Onion decomposition (Hébert-Dufresne, Grochow & Allard, Scientific
  ## Reports, 2016) with NetworkX ``onion_layers`` semantics: isolated nodes form
  ## layer 1; then, with the current core starting at 1, each layer is the
  ## set of all remaining nodes whose remaining degree is at most the
  ## current core, removed simultaneously; whenever no remaining node
  ## qualifies, the current core is raised to the minimum remaining degree.
  ## Layers are numbered consecutively from 1 (outermost).
  ##
  ## Frontier lists plus monotone degree buckets: O(n + m). Self-loops are
  ## ignored (NetworkX rejects them).
  result = initTable[N, int]()
  var nodes: seq[N]
  let adj = coreIndex(g, nodes)
  let n = adj.len
  if n == 0: return
  var deg = newSeq[int](n)
  var md = 0
  for v in 0 ..< n:
    deg[v] = adj[v].len
    md = max(md, deg[v])
  var layerOf = newSeq[int](n)
  var removed = newSeq[bool](n)
  var inFront = newSeq[bool](n)
  var remaining = n
  var layer = 1
  for v in 0 ..< n:
    if deg[v] == 0:
      layerOf[v] = 1
      removed[v] = true
      dec remaining
  if remaining < n: layer = 2
  var core = 1
  var buckets = newSeq[seq[int]](md + 1)
  var frontier, current: seq[int]
  for v in 0 ..< n:
    if removed[v]: continue
    if deg[v] <= core:
      inFront[v] = true
      frontier.add(v)
    else:
      buckets[deg[v]].add(v)
  var p = core + 1
  while remaining > 0:
    if frontier.len == 0:
      # Raise the core to the minimum remaining degree (all are > core).
      while true:
        var found = false
        for v in buckets[p]:
          if not removed[v] and not inFront[v] and deg[v] == p:
            found = true
            break
        if found: break
        inc p
      core = p
      for v in buckets[p]:
        if not removed[v] and not inFront[v] and deg[v] == p:
          inFront[v] = true
          frontier.add(v)
    swap(current, frontier)
    frontier.setLen(0)
    for v in current:
      removed[v] = true
      layerOf[v] = layer
    remaining -= current.len
    for v in current:
      for u in adj[v]:
        if removed[u]: continue
        dec deg[u]
        if deg[u] <= core:
          if not inFront[u]:
            inFront[u] = true
            frontier.add(u)
        else:
          buckets[deg[u]].add(u)
    inc layer
  for v in 0 ..< n:
    result[nodes[v]] = layerOf[v]
