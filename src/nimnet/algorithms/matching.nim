## Matching algorithms for graphs
##
## Exact maximum-cardinality matching (Edmonds' blossom algorithm),
## exact maximum/minimum-weight matching (Edmonds' primal-dual weighted
## blossom algorithm), greedy weighted matching, minimum edge covers, and
## matching validation.

import std/[tables, sets, algorithm, math]
import ../graph
import ../types

proc maximalMatching*[N](g: Graph[N]): seq[(N, N)] =
  ## Return a maximal matching — a set of edges where no two share
  ## a node, and no edge can be added without violating this.
  ## Self-loops are ignored. This need not have maximum cardinality.
  var matched = initHashSet[N]()
  for u in g.nodes:
    if u in matched:
      continue
    for v in g.adj[u].keys:
      if v notin matched and v != u:
        result.add((u, v))
        matched.incl(u)
        matched.incl(v)
        break

proc blossomMatching(adjacency: seq[seq[int]]): seq[int] =
  let n = adjacency.len
  var mate = newSeq[int](n)
  var parent = newSeq[int](n)
  var base = newSeq[int](n)
  var queued = newSeq[bool](n)
  var blossom = newSeq[bool](n)
  var queue = newSeqOfCap[int](n)
  for i in 0 ..< n:
    mate[i] = -1

  proc commonBase(a, b: int): int =
    var onPath = newSeq[bool](n)
    var u = a
    while true:
      u = base[u]
      onPath[u] = true
      if mate[u] == -1:
        break
      u = parent[mate[u]]
    u = b
    while true:
      u = base[u]
      if onPath[u]:
        return u
      u = parent[mate[u]]

  proc markPath(start, blossomBase, firstChild: int) =
    var u = start
    var child = firstChild
    while base[u] != blossomBase:
      blossom[base[u]] = true
      blossom[base[mate[u]]] = true
      parent[u] = child
      child = mate[u]
      u = parent[mate[u]]

  proc findAugmentingPath(root: int): int =
    for i in 0 ..< n:
      parent[i] = -1
      base[i] = i
      queued[i] = false
    queue.setLen(0)
    queue.add(root)
    queued[root] = true
    var head = 0
    while head < queue.len:
      let u = queue[head]
      head.inc
      for v in adjacency[u]:
        if base[u] == base[v] or mate[u] == v:
          continue
        if v == root or (mate[v] != -1 and parent[mate[v]] != -1):
          let blossomBase = commonBase(u, v)
          for i in 0 ..< n:
            blossom[i] = false
          markPath(u, blossomBase, v)
          markPath(v, blossomBase, u)
          # Reparent both sides so augmentation also expands nested blossoms.
          for i in 0 ..< n:
            if blossom[base[i]]:
              base[i] = blossomBase
              if not queued[i]:
                queued[i] = true
                queue.add(i)
        elif parent[v] == -1:
          parent[v] = u
          if mate[v] == -1:
            return v
          let next = mate[v]
          queued[next] = true
          queue.add(next)
    return -1

  for root in 0 ..< n:
    if mate[root] != -1:
      continue
    var u = findAugmentingPath(root)
    while u != -1:
      let v = parent[u]
      let next = mate[v]
      mate[u] = v
      mate[v] = u
      u = next
  result = mate

proc maximumCardinalityMatching*[N](g: Graph[N]): seq[(N, N)] =
  ## Return an exact maximum-cardinality matching in an undirected graph.
  ## Uses Edmonds' blossom/augmenting-path algorithm, including odd cycles,
  ## in O(V^3) time and O(V + E) auxiliary space, without recursive search.
  ## Each matched edge occurs once; its orientation and result order are
  ## unspecified. Weights and self-loops are ignored. Empty graphs and
  ## isolates are supported. Node ordering or string conversion is not used.
  var nodes = newSeqOfCap[N](g.numberOfNodes())
  var indices = initTable[N, int]()
  for node in g.nodes:
    indices[node] = nodes.len
    nodes.add(node)
  var adjacency = newSeq[seq[int]](nodes.len)
  for i, node in nodes:
    for neighbor in g.adj[node].keys:
      let j = indices[neighbor]
      if i != j:
        adjacency[i].add(j)
  let mate = blossomMatching(adjacency)
  for i, j in mate:
    if i < j:
      result.add((nodes[i], nodes[j]))

proc isMatching*[N](g: Graph[N], matching: seq[(N, N)]): bool =
  ## Return true if the given edges form a valid matching
  ## (no self-loops, and no two edges share a node).
  var used = initHashSet[N]()
  for (u, v) in matching:
    if u == v or not g.hasEdge(u, v):
      return false
    if u in used or v in used:
      return false
    used.incl(u)
    used.incl(v)
  result = true

proc isPerfectMatching*[N](g: Graph[N], matching: seq[(N, N)]): bool =
  ## Return true if the matching is perfect — every node is matched.
  if not isMatching(g, matching):
    return false
  result = matching.len * 2 == g.numberOfNodes()

proc maxWeightMatching*[N](g: Graph[N]): seq[(N, N)] =
  ## Return a greedy maximal matching, taking descending-weight edges.
  ## For finite nonnegative weights, its weight is at least half the maximum
  ## possible matching weight. It is not an exact weighted or cardinality
  ## solver. Negative edges are still considered for compatibility, with no
  ## approximation guarantee. Self-loops are ignored.
  ## See also ``approxMaxWeightMatching`` for the explicitly approximate name.
  type WeightedEdge = tuple[u, v: N, w: float]
  var edges: seq[WeightedEdge]
  for u, v, attr in g.edgesWithAttr:
    if u != v:
      edges.add((u: u, v: v, w: attr.getWeight()))

  edges.sort(proc(a, b: WeightedEdge): int =
    if a.w > b.w: -1
    elif a.w < b.w: 1
    else: 0
  )

  var matched = initHashSet[N]()
  for e in edges:
    if e.u notin matched and e.v notin matched:
      result.add((e.u, e.v))
      matched.incl(e.u)
      matched.incl(e.v)

proc minWeightMatching*[N](g: Graph[N]): seq[(N, N)] =
  ## Return a greedy maximal matching, taking ascending-weight edges.
  ## This heuristic has no general weight-approximation guarantee and does
  ## not minimize weight among maximum-cardinality matchings (nor among all
  ## matchings). Negative edges are considered; self-loops are ignored.
  ## See also ``approxMinWeightMatching`` for the explicitly approximate name.
  type WeightedEdge = tuple[u, v: N, w: float]
  var edges: seq[WeightedEdge]
  for u, v, attr in g.edgesWithAttr:
    if u != v:
      edges.add((u: u, v: v, w: attr.getWeight()))

  edges.sort(proc(a, b: WeightedEdge): int =
    if a.w < b.w: -1
    elif a.w > b.w: 1
    else: 0
  )

  var matched = initHashSet[N]()
  for e in edges:
    if e.u notin matched and e.v notin matched:
      result.add((e.u, e.v))
      matched.incl(e.u)
      matched.incl(e.v)

proc approxMaxWeightMatching*[N](g: Graph[N]): seq[(N, N)] =
  ## Alias for ``maxWeightMatching``: descending-weight greedy maximal
  ## matching, a 1/2-approximation for finite nonnegative edge weights.
  ## Negative weights have no guarantee; self-loops are ignored.
  maxWeightMatching(g)

proc approxMinWeightMatching*[N](g: Graph[N]): seq[(N, N)] =
  ## Alias for ``minWeightMatching``: ascending-weight greedy maximal
  ## matching, with no general weight-approximation or optimality guarantee.
  ## Self-loops are ignored.
  minWeightMatching(g)

# =============================================================================
# Edge Cover (#109)
# =============================================================================

proc minEdgeCover*[N](g: Graph[N]): seq[(N, N)] =
  ## Return a minimum edge cover of the graph.
  ## Uses exact maximum-cardinality matching, then covers unmatched nodes.
  ## The cover has ``V - |maximum matching|`` edges and takes O(V^3) time.
  ## A self-loop may cover its node. Empty graphs have an empty cover.
  ## Raises ``NimNetUnfeasible`` if an isolated node has no incident edge.
  for node in g.nodes:
    if g.adj[node].len == 0:
      raise newException(NimNetUnfeasible,
        "An edge cover does not exist for a graph with isolated nodes")
  let matching = maximumCardinalityMatching(g)
  var matched = initHashSet[N]()
  for (u, v) in matching:
    result.add((u, v))
    matched.incl(u)
    matched.incl(v)
  for node in g.nodes:
    if node notin matched:
      for nbr in g.adj[node].keys:
        result.add((node, nbr))
        matched.incl(node)
        matched.incl(nbr)
        break

proc isEdgeCover*[N](g: Graph[N], cover: seq[(N, N)]): bool =
  ## Check if the given set of edges forms a valid edge cover.
  var covered = initHashSet[N]()
  for (u, v) in cover:
    if not g.hasEdge(u, v):
      return false
    covered.incl(u)
    covered.incl(v)
  for node in g.nodes:
    if node notin covered:
      return false
  result = true

# =============================================================================
# Additional Matching (#135)
# =============================================================================

proc isMaximalMatching*[N](g: Graph[N], matching: seq[(N, N)]): bool =
  ## Check if matching is maximal (no non-loop edge can be added).
  if not isMatching(g, matching):
    return false
  var matched = initHashSet[N]()
  for (u, v) in matching:
    matched.incl(u)
    matched.incl(v)
  for (u, v) in g.edges:
    if u != v and u notin matched and v notin matched:
      return false  # Can add this edge
  result = true

# =============================================================================
# Exact weighted matching (Edmonds' primal-dual blossom algorithm)
# =============================================================================
#
# Vertices are ``0 ..< n``; non-trivial blossoms use ids ``n ..< 2n``. A
# trivial blossom shares its id with its vertex. Dual variables are stored
# pre-multiplied by two so that integral weights keep half-integral duals
# exact. The bookkeeping (labels, least-slack edges per blossom, delta types
# 1-4) follows the O(n^3) formulation surveyed by Galil (1986); the general
# layout is similar to J. van Rantwijk's widely used reference implementation.

type
  WeightedBlossomState = object
    n: int
    eu, ev: seq[int]
    ew: seq[float]
    adjStart, adjEdge: seq[int]
    mate, mateEdge: seq[int]
    label: seq[int]              # 0 free, 1 S, 2 T, +4 breadcrumb in scans
    labelFrom, labelTo, labelEdge: seq[int]
    inBlossom: seq[int]
    blossomParent, blossomBase: seq[int]
    childs: seq[seq[int]]
    edgeFrom, edgeTo, edgeIdx: seq[seq[int]]
    bestEdge: seq[int]
    blossomBestEdges: seq[seq[int]]
    hasBestEdges: seq[bool]
    dual: seq[float]
    allowEdge: seq[bool]
    queue: seq[int]
    unused: seq[int]
    bestEdgeTo: seq[int]
    leafBuf: seq[int]

func wbSlack(s: WeightedBlossomState, k: int): float {.inline.} =
  s.dual[s.eu[k]] + s.dual[s.ev[k]] - 2.0 * s.ew[k]

proc wbLeaves(s: WeightedBlossomState, b: int, res: var seq[int]) =
  res.setLen(0)
  if b < s.n:
    res.add(b)
    return
  var stack = @[b]
  while stack.len > 0:
    let t = stack.pop()
    if t < s.n:
      res.add(t)
    else:
      for c in s.childs[t]:
        stack.add(c)

proc wbAssignLabel(s: var WeightedBlossomState, w0, t0, v0, k0: int) =
  var w = w0
  var t = t0
  var v = v0
  var k = k0
  while true:
    let b = s.inBlossom[w]
    s.label[w] = t
    s.label[b] = t
    s.labelFrom[w] = v
    s.labelFrom[b] = v
    s.labelTo[w] = (if v == -1: -1 else: w)
    s.labelTo[b] = s.labelTo[w]
    s.labelEdge[w] = k
    s.labelEdge[b] = k
    s.bestEdge[w] = -1
    s.bestEdge[b] = -1
    if t == 1:
      s.wbLeaves(b, s.leafBuf)
      for x in s.leafBuf:
        s.queue.add(x)
      return
    # A T-blossom: its base is matched; label the mate S.
    let base = s.blossomBase[b]
    w = s.mate[base]
    k = s.mateEdge[base]
    v = base
    t = 1

proc wbScanBlossom(s: var WeightedBlossomState, v0, w0: int): int =
  ## Returns the base vertex of a new blossom, or -1 for an augmenting path.
  var path: seq[int]
  var v = v0
  var w = w0
  result = -1
  while v != -1:
    var b = s.inBlossom[v]
    if (s.label[b] and 4) != 0:
      result = s.blossomBase[b]
      break
    path.add(b)
    s.label[b] = 5
    if s.labelFrom[b] == -1:
      v = -1
    else:
      v = s.labelFrom[b]
      b = s.inBlossom[v]
      v = s.labelFrom[b]
    if w != -1:
      swap(v, w)
  for b in path:
    s.label[b] = 1

proc wbAddBlossom(s: var WeightedBlossomState, base, v0, w0, k0: int) =
  let bb = s.inBlossom[base]
  var bv = s.inBlossom[v0]
  var bw = s.inBlossom[w0]
  let b = s.unused.pop()
  s.blossomBase[b] = base
  s.blossomParent[b] = -1
  s.blossomParent[bb] = b
  var path: seq[int]
  var efrom = @[v0]
  var eto = @[w0]
  var eidx = @[k0]
  while bv != bb:
    s.blossomParent[bv] = b
    path.add(bv)
    efrom.add(s.labelFrom[bv])
    eto.add(s.labelTo[bv])
    eidx.add(s.labelEdge[bv])
    bv = s.inBlossom[s.labelFrom[bv]]
  path.add(bb)
  algorithm.reverse(path)
  algorithm.reverse(efrom)
  algorithm.reverse(eto)
  algorithm.reverse(eidx)
  while bw != bb:
    s.blossomParent[bw] = b
    path.add(bw)
    efrom.add(s.labelTo[bw])
    eto.add(s.labelFrom[bw])
    eidx.add(s.labelEdge[bw])
    bw = s.inBlossom[s.labelFrom[bw]]
  s.childs[b] = path
  s.edgeFrom[b] = efrom
  s.edgeTo[b] = eto
  s.edgeIdx[b] = eidx
  s.label[b] = 1
  s.labelFrom[b] = s.labelFrom[bb]
  s.labelTo[b] = s.labelTo[bb]
  s.labelEdge[b] = s.labelEdge[bb]
  s.dual[b] = 0.0
  s.wbLeaves(b, s.leafBuf)
  for x in s.leafBuf:
    if s.label[s.inBlossom[x]] == 2:
      # Former T-vertices become S-vertices inside the new S-blossom.
      s.queue.add(x)
    s.inBlossom[x] = b
  # Least-slack edges from the new blossom to every neighboring S-blossom.
  var touched: seq[int]
  var nblist: seq[int]
  for sub in path:
    nblist.setLen(0)
    if sub >= s.n and s.hasBestEdges[sub]:
      nblist = s.blossomBestEdges[sub]
      s.blossomBestEdges[sub].setLen(0)
      s.hasBestEdges[sub] = false
    else:
      s.wbLeaves(sub, s.leafBuf)
      for x in s.leafBuf:
        for idx in s.adjStart[x] ..< s.adjStart[x + 1]:
          nblist.add(s.adjEdge[idx])
    for k in nblist:
      let j = if s.inBlossom[s.ev[k]] == b: s.eu[k] else: s.ev[k]
      let bj = s.inBlossom[j]
      if bj != b and s.label[bj] == 1:
        let prev = s.bestEdgeTo[bj]
        if prev == -1:
          touched.add(bj)
          s.bestEdgeTo[bj] = k
        elif s.wbSlack(k) < s.wbSlack(prev):
          s.bestEdgeTo[bj] = k
    s.bestEdge[sub] = -1
  var best: seq[int]
  for bj in touched:
    best.add(s.bestEdgeTo[bj])
    s.bestEdgeTo[bj] = -1
  var mybest = -1
  var mybestSlack = 0.0
  for k in best:
    let ks = s.wbSlack(k)
    if mybest == -1 or ks < mybestSlack:
      mybest = k
      mybestSlack = ks
  s.blossomBestEdges[b] = best
  s.hasBestEdges[b] = true
  s.bestEdge[b] = mybest

proc wbExpandBlossom(s: var WeightedBlossomState, b0: int, endStage: bool) =
  var work = @[b0]
  while work.len > 0:
    let b = work.pop()
    for c in s.childs[b]:
      s.blossomParent[c] = -1
      if c < s.n:
        s.inBlossom[c] = c
      elif endStage and s.dual[c] == 0.0:
        # Zero-dual sub-blossoms are expanded as well at the end of a stage.
        work.add(c)
      else:
        s.wbLeaves(c, s.leafBuf)
        for x in s.leafBuf:
          s.inBlossom[x] = c
    if (not endStage) and s.label[b] == 2:
      # Relabel sub-blossoms of an expanded T-blossom along the even path
      # from the entry sub-blossom to the base.
      let childs = s.childs[b]
      let efrom = s.edgeFrom[b]
      let eto = s.edgeTo[b]
      let eidx = s.edgeIdx[b]
      let size = childs.len
      template wrap(i: int): int = (if i < 0: i + size else: i)
      let entryChild = s.inBlossom[s.labelTo[b]]
      var j = childs.find(entryChild)
      var jstep: int
      if (j and 1) != 0:
        j -= size
        jstep = 1
      else:
        jstep = -1
      var v = s.labelFrom[b]
      var w = s.labelTo[b]
      var k = s.labelEdge[b]
      while j != 0:
        var q, pk: int
        if jstep == 1:
          q = eto[wrap(j)]
          pk = eidx[wrap(j)]
        else:
          q = efrom[wrap(j - 1)]
          pk = eidx[wrap(j - 1)]
        s.label[w] = 0
        s.label[q] = 0
        s.wbAssignLabel(w, 2, v, k)
        s.allowEdge[pk] = true
        j += jstep
        if jstep == 1:
          v = efrom[wrap(j)]
          w = eto[wrap(j)]
          k = eidx[wrap(j)]
        else:
          w = efrom[wrap(j - 1)]
          v = eto[wrap(j - 1)]
          k = eidx[wrap(j - 1)]
        s.allowEdge[k] = true
        j += jstep
      # Relabel the base T-sub-blossom without stepping to its mate.
      let bw = childs[wrap(j)]
      s.label[w] = 2
      s.label[bw] = 2
      s.labelFrom[w] = v
      s.labelFrom[bw] = v
      s.labelTo[w] = w
      s.labelTo[bw] = w
      s.labelEdge[w] = k
      s.labelEdge[bw] = k
      s.bestEdge[bw] = -1
      j += jstep
      while childs[wrap(j)] != entryChild:
        let bv = childs[wrap(j)]
        if s.label[bv] == 1:
          j += jstep
          continue
        var reached = -1
        s.wbLeaves(bv, s.leafBuf)
        for x in s.leafBuf:
          if s.label[x] != 0:
            reached = x
            break
        if reached != -1:
          s.label[reached] = 0
          s.label[s.mate[s.blossomBase[bv]]] = 0
          s.wbAssignLabel(reached, 2, s.labelFrom[reached], s.labelEdge[reached])
        j += jstep
    s.label[b] = 0
    s.labelFrom[b] = -1
    s.labelTo[b] = -1
    s.labelEdge[b] = -1
    s.bestEdge[b] = -1
    s.blossomParent[b] = -1
    s.blossomBase[b] = -1
    s.childs[b].setLen(0)
    s.edgeFrom[b].setLen(0)
    s.edgeTo[b].setLen(0)
    s.edgeIdx[b].setLen(0)
    s.blossomBestEdges[b].setLen(0)
    s.hasBestEdges[b] = false
    s.dual[b] = 0.0
    s.unused.add(b)

proc wbAugmentBlossom(s: var WeightedBlossomState, b0, v0: int) =
  ## Swap matched/unmatched edges on the even path from vertex v0 to the base
  ## of blossom b0. Nested sub-blossoms touch disjoint vertices, so they are
  ## processed from an explicit work list instead of recursively.
  var work = @[(b0, v0)]
  while work.len > 0:
    let (b, v) = work.pop()
    var t = v
    while s.blossomParent[t] != b:
      t = s.blossomParent[t]
    if t >= s.n:
      work.add((t, v))
    let size = s.childs[b].len
    template wrap(i: int): int = (if i < 0: i + size else: i)
    let i = s.childs[b].find(t)
    var j = i
    var jstep: int
    if (i and 1) != 0:
      j -= size
      jstep = 1
    else:
      jstep = -1
    while j != 0:
      j += jstep
      t = s.childs[b][wrap(j)]
      var w, x, k: int
      if jstep == 1:
        w = s.edgeFrom[b][wrap(j)]
        x = s.edgeTo[b][wrap(j)]
        k = s.edgeIdx[b][wrap(j)]
      else:
        x = s.edgeFrom[b][wrap(j - 1)]
        w = s.edgeTo[b][wrap(j - 1)]
        k = s.edgeIdx[b][wrap(j - 1)]
      if t >= s.n:
        work.add((t, w))
      j += jstep
      t = s.childs[b][wrap(j)]
      if t >= s.n:
        work.add((t, x))
      s.mate[w] = x
      s.mate[x] = w
      s.mateEdge[w] = k
      s.mateEdge[x] = k
    # Rotate so that the sub-blossom containing v becomes the new base.
    if i > 0:
      s.childs[b] = s.childs[b][i ..^ 1] & s.childs[b][0 ..< i]
      s.edgeFrom[b] = s.edgeFrom[b][i ..^ 1] & s.edgeFrom[b][0 ..< i]
      s.edgeTo[b] = s.edgeTo[b][i ..^ 1] & s.edgeTo[b][0 ..< i]
      s.edgeIdx[b] = s.edgeIdx[b][i ..^ 1] & s.edgeIdx[b][0 ..< i]
    s.blossomBase[b] = v

proc wbAugmentMatching(s: var WeightedBlossomState, v, w, k: int) =
  for (start, other) in [(v, w), (w, v)]:
    var sv = start
    var j = other
    var ke = k
    while true:
      let bs = s.inBlossom[sv]
      if bs >= s.n:
        s.wbAugmentBlossom(bs, sv)
      s.mate[sv] = j
      s.mateEdge[sv] = ke
      if s.labelFrom[bs] == -1:
        break
      let bt = s.inBlossom[s.labelFrom[bs]]
      sv = s.labelFrom[bt]
      j = s.labelTo[bt]
      ke = s.labelEdge[bt]
      if bt >= s.n:
        s.wbAugmentBlossom(bt, j)
      s.mate[j] = sv
      s.mateEdge[j] = ke

proc weightedBlossomMatching(n: int, eu, ev: seq[int], ew: seq[float],
    maxCardinality: bool): seq[int] =
  ## Exact maximum-weight matching on vertices 0 ..< n given non-loop edges
  ## (eu[k], ev[k]) with weight ew[k]. Returns mate[v] or -1.
  let m = eu.len
  result = newSeq[int](n)
  for v in 0 ..< n:
    result[v] = -1
  if n == 0 or m == 0:
    return
  var s: WeightedBlossomState
  s.n = n
  s.eu = eu
  s.ev = ev
  s.ew = ew
  s.adjStart = newSeq[int](n + 1)
  for k in 0 ..< m:
    s.adjStart[eu[k] + 1].inc
    s.adjStart[ev[k] + 1].inc
  for v in 0 ..< n:
    s.adjStart[v + 1] += s.adjStart[v]
  s.adjEdge = newSeq[int](2 * m)
  var fill = s.adjStart
  for k in 0 ..< m:
    s.adjEdge[fill[eu[k]]] = k
    fill[eu[k]].inc
    s.adjEdge[fill[ev[k]]] = k
    fill[ev[k]].inc
  var maxWeight = 0.0
  for w in ew:
    if w > maxWeight:
      maxWeight = w
  let nb = 2 * n
  s.mate = newSeq[int](n)
  s.mateEdge = newSeq[int](n)
  s.inBlossom = newSeq[int](n)
  s.label = newSeq[int](nb)
  s.labelFrom = newSeq[int](nb)
  s.labelTo = newSeq[int](nb)
  s.labelEdge = newSeq[int](nb)
  s.blossomParent = newSeq[int](nb)
  s.blossomBase = newSeq[int](nb)
  s.childs = newSeq[seq[int]](nb)
  s.edgeFrom = newSeq[seq[int]](nb)
  s.edgeTo = newSeq[seq[int]](nb)
  s.edgeIdx = newSeq[seq[int]](nb)
  s.bestEdge = newSeq[int](nb)
  s.blossomBestEdges = newSeq[seq[int]](nb)
  s.hasBestEdges = newSeq[bool](nb)
  s.dual = newSeq[float](nb)
  s.allowEdge = newSeq[bool](m)
  s.bestEdgeTo = newSeq[int](nb)
  for v in 0 ..< n:
    s.mate[v] = -1
    s.mateEdge[v] = -1
    s.inBlossom[v] = v
    s.blossomBase[v] = v
    s.dual[v] = maxWeight
  for b in 0 ..< nb:
    s.blossomParent[b] = -1
    s.bestEdgeTo[b] = -1
  for b in n ..< nb:
    s.blossomBase[b] = -1
  for b in countdown(nb - 1, n):
    s.unused.add(b)

  while true:
    # Stage: find one augmenting path or prove optimality.
    for b in 0 ..< nb:
      s.label[b] = 0
      s.labelFrom[b] = -1
      s.labelTo[b] = -1
      s.labelEdge[b] = -1
      s.bestEdge[b] = -1
    for b in n ..< nb:
      s.blossomBestEdges[b].setLen(0)
      s.hasBestEdges[b] = false
    for k in 0 ..< m:
      s.allowEdge[k] = false
    s.queue.setLen(0)
    for v in 0 ..< n:
      if s.mate[v] == -1 and s.label[s.inBlossom[v]] == 0:
        s.wbAssignLabel(v, 1, -1, -1)
    var augmented = false
    while true:
      # Substage: grow the alternating forest through tight edges.
      while s.queue.len > 0 and not augmented:
        let v = s.queue.pop()
        for idx in s.adjStart[v] ..< s.adjStart[v + 1]:
          let k = s.adjEdge[idx]
          let w = if s.eu[k] == v: s.ev[k] else: s.eu[k]
          let bv = s.inBlossom[v]
          let bw = s.inBlossom[w]
          if bv == bw:
            continue
          var kslack = 0.0
          if not s.allowEdge[k]:
            kslack = s.wbSlack(k)
            if kslack <= 0.0:
              s.allowEdge[k] = true
          if s.allowEdge[k]:
            if s.label[bw] == 0:
              s.wbAssignLabel(w, 2, v, k)
            elif s.label[bw] == 1:
              let base = s.wbScanBlossom(v, w)
              if base >= 0:
                s.wbAddBlossom(base, v, w, k)
              else:
                s.wbAugmentMatching(v, w, k)
                augmented = true
                break
            elif s.label[w] == 0:
              # w lies inside a T-blossom; remember how it was reached.
              s.label[w] = 2
              s.labelFrom[w] = v
              s.labelTo[w] = w
              s.labelEdge[w] = k
          elif s.label[bw] == 1:
            if s.bestEdge[bv] == -1 or kslack < s.wbSlack(s.bestEdge[bv]):
              s.bestEdge[bv] = k
          elif s.label[w] == 0:
            if s.bestEdge[w] == -1 or kslack < s.wbSlack(s.bestEdge[w]):
              s.bestEdge[w] = k
      if augmented:
        break

      # No augmenting path under the current duals: compute the dual step.
      var deltaType = -1
      var delta = 0.0
      var deltaEdge = -1
      var deltaBlossom = -1
      if not maxCardinality:
        deltaType = 1
        delta = s.dual[0]
        for v in 1 ..< n:
          delta = min(delta, s.dual[v])
      for v in 0 ..< n:
        if s.label[s.inBlossom[v]] == 0 and s.bestEdge[v] != -1:
          let d = s.wbSlack(s.bestEdge[v])
          if deltaType == -1 or d < delta:
            delta = d
            deltaType = 2
            deltaEdge = s.bestEdge[v]
      for b in 0 ..< nb:
        if s.blossomParent[b] == -1 and s.blossomBase[b] >= 0 and
            s.label[b] == 1 and s.bestEdge[b] != -1:
          let d = s.wbSlack(s.bestEdge[b]) / 2.0
          if deltaType == -1 or d < delta:
            delta = d
            deltaType = 3
            deltaEdge = s.bestEdge[b]
      for b in n ..< nb:
        if s.blossomBase[b] >= 0 and s.blossomParent[b] == -1 and
            s.label[b] == 2 and (deltaType == -1 or s.dual[b] < delta):
          delta = s.dual[b]
          deltaType = 4
          deltaBlossom = b
      if deltaType == -1:
        # Maximum cardinality reached; final step keeps duals verifiable.
        deltaType = 1
        delta = s.dual[0]
        for v in 1 ..< n:
          delta = min(delta, s.dual[v])
        delta = max(0.0, delta)

      for v in 0 ..< n:
        let lb = s.label[s.inBlossom[v]]
        if lb == 1:
          s.dual[v] -= delta
        elif lb == 2:
          s.dual[v] += delta
      for b in n ..< nb:
        if s.blossomBase[b] >= 0 and s.blossomParent[b] == -1:
          if s.label[b] == 1:
            s.dual[b] += delta
          elif s.label[b] == 2:
            s.dual[b] -= delta

      case deltaType
      of 1:
        break
      of 2:
        s.allowEdge[deltaEdge] = true
        var v = s.eu[deltaEdge]
        if s.label[s.inBlossom[v]] != 1:
          v = s.ev[deltaEdge]
        s.queue.add(v)
      of 3:
        s.allowEdge[deltaEdge] = true
        s.queue.add(s.eu[deltaEdge])
      else:
        s.wbExpandBlossom(deltaBlossom, false)

    if not augmented:
      break
    # End of stage: expand S-blossoms whose dual dropped to zero.
    for b in n ..< nb:
      if s.blossomParent[b] == -1 and s.blossomBase[b] >= 0 and
          s.label[b] == 1 and s.dual[b] == 0.0:
        s.wbExpandBlossom(b, true)
  result = s.mate

proc indexWeightedEdges[N](g: Graph[N], nodes: var seq[N],
    eu, ev: var seq[int], ew: var seq[float]) =
  var indices = initTable[N, int]()
  for node in g.nodes:
    indices[node] = nodes.len
    nodes.add(node)
  for i, node in nodes:
    for neighbor, attr in g.adj[node].pairs:
      let j = indices[neighbor]
      if i < j:
        let w = attr.weight
        if classify(w) in {fcNan, fcInf, fcNegInf}:
          raise newException(ValueError,
            "weighted matching requires finite edge weights")
        eu.add(i)
        ev.add(j)
        ew.add(w)

proc maximumWeightMatching*[N](g: Graph[N], maxCardinality = false): seq[(N, N)] =
  ## Return an exact maximum-weight matching of an undirected graph.
  ##
  ## Uses Edmonds' primal-dual weighted blossom algorithm with least-slack
  ## edge bookkeeping, in O(V^3) time and O(V + E) space, without recursion.
  ## The weight of a matching is the sum of its edge weights (``weight``
  ## field, default 1.0). With ``maxCardinality = false`` the result has
  ## maximum total weight among all matchings, so negative-weight edges are
  ## never used and zero-weight edges may or may not be. With
  ## ``maxCardinality = true`` it has maximum weight among the
  ## maximum-cardinality matchings (negative edges are used when needed).
  ## Self-loops are ignored; empty and disconnected graphs are supported.
  ## Each matched edge occurs once; orientation and order are unspecified.
  ## Floating-point weights are supported (optimality up to rounding).
  ## Raises ``ValueError`` for NaN or infinite weights.
  ## Unlike ``maxWeightMatching`` (a greedy 1/2-approximation), this is exact.
  ##
  ## References: J. Edmonds, "Paths, trees, and flowers", Canadian Journal of
  ## Mathematics, 1965; J. Edmonds, "Maximum matching and a polyhedron with
  ## 0,1-vertices", J. Res. NBS, 1965; Z. Galil, "Efficient algorithms for
  ## finding maximum matching in graphs", ACM Computing Surveys, 1986.
  var nodes: seq[N]
  var eu, ev: seq[int]
  var ew: seq[float]
  indexWeightedEdges(g, nodes, eu, ev, ew)
  let mate = weightedBlossomMatching(nodes.len, eu, ev, ew, maxCardinality)
  for i, j in mate:
    if i < j:
      result.add((nodes[i], nodes[j]))

proc minimumWeightMatching*[N](g: Graph[N]): seq[(N, N)] =
  ## Return a minimum-weight maximum-cardinality matching: among all matchings
  ## of maximum cardinality, one with the smallest total weight (NetworkX
  ## ``min_weight_matching`` semantics). On a graph with a perfect matching
  ## this is a minimum-weight perfect matching.
  ##
  ## Each weight ``w`` is replaced by ``maxWeight + 1 - w`` and
  ## ``maximumWeightMatching(g, maxCardinality = true)`` is solved, so the
  ## cost is O(V^3) time and O(V + E) space. Negative weights are allowed;
  ## self-loops are ignored; an edgeless graph yields an empty matching.
  ## Raises ``ValueError`` for NaN or infinite weights.
  ## Unlike ``minWeightMatching`` (greedy, no guarantee), this is exact.
  ##
  ## References: J. Edmonds, "Paths, trees, and flowers", Canadian Journal of
  ## Mathematics, 1965; Z. Galil, "Efficient algorithms for finding maximum
  ## matching in graphs", ACM Computing Surveys, 1986.
  var nodes: seq[N]
  var eu, ev: seq[int]
  var ew: seq[float]
  indexWeightedEdges(g, nodes, eu, ev, ew)
  if eu.len == 0:
    return
  var maxWeight = ew[0]
  for w in ew:
    maxWeight = max(maxWeight, w)
  for k in 0 ..< ew.len:
    ew[k] = maxWeight + 1.0 - ew[k]
  let mate = weightedBlossomMatching(nodes.len, eu, ev, ew, true)
  for i, j in mate:
    if i < j:
      result.add((nodes[i], nodes[j]))
