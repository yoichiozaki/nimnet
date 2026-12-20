## Distance measures for graphs
##
## Eccentricity, diameter, radius, center, periphery and barycenter of
## undirected, unweighted graphs.
##
## For a disconnected graph every quantity is computed per connected
## component: the eccentricity of a node is its largest distance to a node
## *reachable* from it, the diameter is the largest and the radius the
## smallest of these eccentricities. Isolated nodes have eccentricity 0.
##
## ``eccentricityMap``, ``diameter``, ``radius``, ``center`` and
## ``periphery`` use the BoundingDiameters algorithm by default
## (``useBounds = true``): eccentricity lower/upper bounds derived from a few
## BFS runs prune most of the nodes, so on real-world (small-world) graphs
## only a handful of BFS traversals are needed instead of one per node.
## ``useBounds = false`` runs one BFS per node. Both modes return identical
## results. All BFS runs work on an int-indexed CSR copy of the graph.
##
## References:
## - Takes & Kosters, "Determining the diameter of small world
##   networks", Proc. 20th ACM CIKM, 2011.
## - Takes & Kosters, "Computing the eccentricity distribution
##   of large graphs", Algorithms 6(1), 2013.
## - Crescenzi, Grossi, Habib, Lanzi & Marino, "On computing
##   the diameter of real-world undirected graphs", Theoretical Computer
##   Science 514, 2013 (iFUB).

import std/[tables, deques, algorithm]
import ../types
import ../graph

# =============================================================================
# Internal int-indexed CSR helpers
# =============================================================================

type
  UCsr = object
    off: seq[int]
    nbr: seq[int]

  BoundMode = enum
    bmEccentricities, bmDiameter, bmRadius, bmCenter, bmPeriphery

proc buildUCsr[N](g: Graph[N], nodes: var seq[N]): UCsr =
  ## Index nodes in ``g.nodes`` order; self-loops are dropped (they never
  ## change BFS distances).
  let n = g.adj.len
  nodes = newSeqOfCap[N](n)
  var index = initTable[N, int](n)
  for u in g.adj.keys:
    index[u] = nodes.len
    nodes.add(u)
  result.off = newSeq[int](n + 1)
  result.nbr = newSeqOfCap[int](2 * g.numberOfEdges())
  for i in 0 ..< n:
    result.off[i] = result.nbr.len
    for v in g.adj[nodes[i]].keys:
      let j = index[v]
      if j != i:
        result.nbr.add(j)
  result.off[n] = result.nbr.len

proc bfsFrom(c: UCsr, src: int, dist, queue: var seq[int]): tuple[ecc, count: int] =
  ## BFS from ``src``. ``dist`` must be -1 for every node on entry; the
  ## visited nodes end up in ``queue[0 ..< count]`` in BFS order. The caller
  ## restores ``dist`` with ``resetDist``.
  queue[0] = src
  dist[src] = 0
  var head = 0
  var tail = 1
  while head < tail:
    let u = queue[head]
    inc head
    let du = dist[u] + 1
    for k in c.off[u] ..< c.off[u + 1]:
      let v = c.nbr[k]
      if dist[v] < 0:
        dist[v] = du
        queue[tail] = v
        inc tail
  (dist[queue[tail - 1]], tail)

proc resetDist(dist: var seq[int], queue: seq[int], count: int) {.inline.} =
  for i in 0 ..< count:
    dist[queue[i]] = -1

proc componentsOf(c: UCsr, n: int): seq[seq[int]] =
  ## Connected components, each listed in BFS order, ordered by smallest index.
  var seen = newSeq[bool](n)
  for s in 0 ..< n:
    if seen[s]:
      continue
    var comp = @[s]
    seen[s] = true
    var head = 0
    while head < comp.len:
      let u = comp[head]
      inc head
      for k in c.off[u] ..< c.off[u + 1]:
        let v = c.nbr[k]
        if not seen[v]:
          seen[v] = true
          comp.add(v)
    result.add(comp)

proc boundComponent(c: UCsr, members: seq[int], mode: BoundMode,
                    globalBound: int, lo, hi, dist, queue, leafRep: var seq[int]): int =
  ## BoundingDiameters (Takes & Kosters) on one connected component.
  ## On return ``lo``/``hi`` hold valid eccentricity bounds for every member;
  ## they are exact wherever the requested ``mode`` needs exact values.
  ## Returns the component diameter (bmDiameter, combined with
  ## ``globalBound`` as a max), radius (bmRadius, combined as a min),
  ## radius (bmCenter), diameter (bmPeriphery) or 0 (bmEccentricities).
  let k = members.len
  if k <= 2:
    let e = k - 1
    for v in members:
      lo[v] = e
      hi[v] = e
    result = case mode
      of bmDiameter: max(globalBound, e)
      of bmRadius: min(globalBound, e)
      of bmCenter, bmPeriphery: e
      of bmEccentricities: 0
    return

  # Takes & Kosters (2013) pruning: all leaves hanging from the same node
  # share one eccentricity, so only one representative per node is tracked.
  var active = newSeqOfCap[int](k)
  var pruned: seq[(int, int)]
  for v in members:
    lo[v] = 0
    hi[v] = k
    if c.off[v + 1] - c.off[v] == 1:
      let p = c.nbr[c.off[v]]
      if leafRep[p] < 0:
        leafRep[p] = v
        active.add(v)
      else:
        pruned.add((v, leafRep[p]))
    else:
      active.add(v)
  for (_, rep) in pruned:
    leafRep[c.nbr[c.off[rep]]] = -1
  for v in active:
    if c.off[v + 1] - c.off[v] == 1:
      leafRep[c.nbr[c.off[v]]] = -1

  template deg(v: int): int = c.off[v + 1] - c.off[v]

  var cand = active
  var current = cand[0]
  for v in cand:
    if deg(v) > deg(current):
      current = v
  var pickHigh = true
  var minLo, maxLo, minHi, maxHi: int
  while cand.len > 0:
    let (e, cnt) = bfsFrom(c, current, dist, queue)
    for v in cand:
      let d = dist[v]
      lo[v] = max(lo[v], max(d, e - d))
      hi[v] = min(hi[v], e + d)
    resetDist(dist, queue, cnt)

    minLo = high(int)
    maxLo = 0
    minHi = high(int)
    maxHi = 0
    for v in active:
      minLo = min(minLo, lo[v])
      maxLo = max(maxLo, lo[v])
      minHi = min(minHi, hi[v])
      maxHi = max(maxHi, hi[v])

    var nextCand = newSeqOfCap[int](cand.len)
    var bestLo = -1
    var bestHi = -1
    for v in cand:
      var drop = lo[v] == hi[v]
      if not drop:
        case mode
        of bmEccentricities:
          discard
        of bmDiameter:
          let dl = max(maxLo, globalBound)
          drop = hi[v] <= globalBound or (hi[v] <= dl and 2 * lo[v] >= maxHi)
        of bmRadius:
          let ru = min(minHi, globalBound)
          drop = lo[v] >= globalBound or (lo[v] >= ru and hi[v] + 1 <= 2 * minLo)
        of bmCenter:
          drop = lo[v] > minHi and (minLo == minHi or hi[v] + 1 < 2 * minLo)
        of bmPeriphery:
          drop = hi[v] < maxLo and maxLo == maxHi
      if drop:
        continue
      nextCand.add(v)
      if bestLo < 0 or lo[v] < lo[bestLo] or
          (lo[v] == lo[bestLo] and deg(v) > deg(bestLo)):
        bestLo = v
      if bestHi < 0 or hi[v] > hi[bestHi] or
          (hi[v] == hi[bestHi] and deg(v) > deg(bestHi)):
        bestHi = v
    cand = nextCand
    if cand.len > 0:
      current = if pickHigh: bestHi else: bestLo
      pickHigh = not pickHigh

  for (leaf, rep) in pruned:
    lo[leaf] = lo[rep]
    hi[leaf] = hi[rep]
  result = case mode
    of bmDiameter: max(globalBound, maxLo)
    of bmRadius: min(globalBound, minHi)
    of bmCenter: minHi
    of bmPeriphery: maxLo
    of bmEccentricities: 0

proc allEccentricities(c: UCsr, n: int, useBounds: bool): seq[int] =
  result = newSeq[int](n)
  var dist = newSeq[int](n)
  for i in 0 ..< n:
    dist[i] = -1
  var queue = newSeq[int](n)
  if not useBounds:
    for s in 0 ..< n:
      let (e, cnt) = bfsFrom(c, s, dist, queue)
      result[s] = e
      resetDist(dist, queue, cnt)
    return
  var lo = newSeq[int](n)
  var hi = newSeq[int](n)
  var leafRep = dist
  for comp in componentsOf(c, n):
    discard boundComponent(c, comp, bmEccentricities, 0, lo, hi, dist, queue, leafRep)
  result = lo

proc boundedExtreme(c: UCsr, n: int, mode: BoundMode,
                    member: var seq[bool]): int =
  ## Diameter / radius value; for bmCenter / bmPeriphery also fills
  ## ``member`` (index-aligned) with the nodes attaining it.
  var dist = newSeq[int](n)
  for i in 0 ..< n:
    dist[i] = -1
  var queue = newSeq[int](n)
  var leafRep = dist
  var lo = newSeq[int](n)
  var hi = newSeq[int](n)
  var comps = componentsOf(c, n)
  case mode
  of bmDiameter:
    comps.sort(proc (a, b: seq[int]): int = cmp(b.len, a.len))
    result = 0
    for comp in comps:
      if comp.len - 1 <= result:
        continue
      result = boundComponent(c, comp, bmDiameter, result, lo, hi, dist, queue, leafRep)
  of bmRadius:
    comps.sort(proc (a, b: seq[int]): int = cmp(a.len, b.len))
    result = high(int)
    for comp in comps:
      # every component with >= 2 nodes has radius >= 1
      if comp.len >= 2 and result <= 1:
        continue
      result = boundComponent(c, comp, bmRadius, result, lo, hi, dist, queue, leafRep)
    if result == high(int):
      result = 0
  of bmCenter, bmPeriphery:
    member = newSeq[bool](n)
    var values = newSeq[int](comps.len)
    for ci, comp in comps:
      values[ci] = boundComponent(c, comp, mode, 0, lo, hi, dist, queue, leafRep)
    if comps.len == 0:
      return 0
    result = values[0]
    for v in values:
      result = if mode == bmCenter: min(result, v) else: max(result, v)
    for ci, comp in comps:
      if values[ci] != result:
        continue
      for v in comp:
        member[v] = if mode == bmCenter: hi[v] == result else: lo[v] == result
  of bmEccentricities:
    discard

# =============================================================================
# Public API
# =============================================================================

proc eccentricity*[N](g: Graph[N], n: N): int =
  ## Return the eccentricity of node ``n`` — the maximum shortest-path
  ## distance from ``n`` to any node reachable from it (0 for an isolated
  ## node). One BFS, O(n + m). Raises ``NodeNotFound`` if ``n`` is absent.
  if n notin g.adj:
    raise newException(NodeNotFound, "Node not found in graph")
  var dist = initTable[N, int]()
  dist[n] = 0
  var queue = initDeque[N]()
  queue.addLast(n)
  while queue.len > 0:
    let u = queue.popFirst()
    for v in g.adj[u].keys:
      if v notin dist:
        dist[v] = dist[u] + 1
        queue.addLast(v)
  result = 0
  for d in dist.values:
    if d > result:
      result = d

proc eccentricityMap*[N](g: Graph[N], useBounds = true): Table[N, int] =
  ## Return a table mapping each node to its eccentricity (computed per
  ## connected component; isolated nodes map to 0).
  ##
  ## With ``useBounds = true`` (default) uses the eccentricity-distribution
  ## variant of BoundingDiameters with leaf pruning (Takes & Kosters,
  ## "Computing the eccentricity distribution of large graphs", Algorithms
  ## 2013); with ``useBounds = false`` runs one BFS per node. Worst case
  ## O(n·(n + m)) either way, typically far fewer BFS runs with bounds.
  var nodes: seq[N]
  let c = buildUCsr(g, nodes)
  let ecc = allEccentricities(c, nodes.len, useBounds)
  result = initTable[N, int](nodes.len)
  for i, u in nodes:
    result[u] = ecc[i]

proc diameter*[N](g: Graph[N], useBounds = true): int =
  ## Return the diameter — the maximum eccentricity (largest finite
  ## shortest-path distance; components are treated independently, empty
  ## graph → 0).
  ##
  ## ``useBounds = true`` (default) uses BoundingDiameters (Takes & Kosters,
  ## "Determining the diameter of small world networks", CIKM 2011), which
  ## usually needs only a few BFS runs; ``false`` runs one BFS per node.
  ## Worst case O(n·(n + m)). See also ``diameterIFub``.
  var nodes: seq[N]
  let c = buildUCsr(g, nodes)
  if not useBounds:
    result = 0
    for e in allEccentricities(c, nodes.len, false):
      result = max(result, e)
    return
  var member: seq[bool]
  result = boundedExtreme(c, nodes.len, bmDiameter, member)

proc radius*[N](g: Graph[N], useBounds = true): int =
  ## Return the radius — the minimum eccentricity over all nodes
  ## (eccentricities per component; an isolated node gives 0; empty graph
  ## → 0). ``useBounds`` selects BoundingDiameters (Takes & Kosters, CIKM
  ## 2011) or one BFS per node. Worst case O(n·(n + m)).
  var nodes: seq[N]
  let c = buildUCsr(g, nodes)
  if not useBounds:
    result = high(int)
    for e in allEccentricities(c, nodes.len, false):
      result = min(result, e)
    if result == high(int):
      result = 0
    return
  var member: seq[bool]
  result = boundedExtreme(c, nodes.len, bmRadius, member)

proc center*[N](g: Graph[N], useBounds = true): seq[N] =
  ## Return the center — the nodes whose eccentricity equals the radius, in
  ## ``g.nodes`` order. ``useBounds`` selects BoundingDiameters (Takes &
  ## Kosters, CIKM 2011) or one BFS per node. Worst case O(n·(n + m)).
  var nodes: seq[N]
  let c = buildUCsr(g, nodes)
  if not useBounds:
    let ecc = allEccentricities(c, nodes.len, false)
    var r = high(int)
    for e in ecc:
      r = min(r, e)
    for i, u in nodes:
      if ecc[i] == r:
        result.add(u)
    return
  var member: seq[bool]
  discard boundedExtreme(c, nodes.len, bmCenter, member)
  for i, u in nodes:
    if member[i]:
      result.add(u)

proc periphery*[N](g: Graph[N], useBounds = true): seq[N] =
  ## Return the periphery — the nodes whose eccentricity equals the
  ## diameter, in ``g.nodes`` order. ``useBounds`` selects BoundingDiameters
  ## (Takes & Kosters, CIKM 2011) or one BFS per node. Worst case
  ## O(n·(n + m)).
  var nodes: seq[N]
  let c = buildUCsr(g, nodes)
  if not useBounds:
    let ecc = allEccentricities(c, nodes.len, false)
    var d = 0
    for e in ecc:
      d = max(d, e)
    for i, u in nodes:
      if ecc[i] == d:
        result.add(u)
    return
  var member: seq[bool]
  discard boundedExtreme(c, nodes.len, bmPeriphery, member)
  for i, u in nodes:
    if member[i]:
      result.add(u)

proc levelStarts(dist, order: seq[int], ecc: int): seq[int] =
  ## ``result[i] ..< result[i + 1]`` is the slice of the BFS ``order`` at
  ## distance ``i``; ``dist`` must still hold the BFS distances.
  result = newSeq[int](ecc + 2)
  for i in countdown(order.high, 0):
    result[dist[order[i]]] = i
  result[ecc + 1] = order.len

proc fringeCost(levels: seq[int], ecc, lb: int): int =
  ## Number of fringe BFS runs iFUB needs from this root, given ``lb``.
  var i = ecc
  while i > 0 and 2 * i > lb:
    result += levels[i + 1] - levels[i]
    dec i

proc ifubComponent(c: UCsr, members: seq[int], lowerBound: int,
                   dist, queue: var seq[int]): int =
  ## iFUB with 4-sweep start on one component; returns
  ## max(lowerBound, component diameter).
  let k = members.len
  if k <= 2:
    return max(lowerBound, k - 1)
  var lb = lowerBound

  proc middle(c: UCsr, b: int, dist: seq[int]): int =
    # walk back from ``b`` (BFS distances in ``dist``) to half its depth
    result = b
    let target = dist[b] div 2
    while dist[result] > target:
      let want = dist[result] - 1
      for kk in c.off[result] ..< c.off[result + 1]:
        if dist[c.nbr[kk]] == want:
          result = c.nbr[kk]
          break

  var hub = members[0]
  for v in members:
    if c.off[v + 1] - c.off[v] > c.off[hub + 1] - c.off[hub]:
      hub = v
  # The max-degree node starts the 4-sweep and is also kept as a candidate
  # root for the fringe phase.
  let (eh, cntH) = bfsFrom(c, hub, dist, queue)
  let hubOrder = queue[0 ..< cntH]
  let hubLevels = levelStarts(dist, hubOrder, eh)
  resetDist(dist, queue, cntH)
  lb = max(lb, eh)
  if 2 * eh <= lb:
    return lb
  # 4-sweep (Crescenzi et al.): two double sweeps, each restarted from the
  # middle of the previous longest path.
  var r = hub
  var a = hubOrder[cntH - 1]
  for sweep in 0 .. 1:
    if sweep == 1:
      let (e1, cnt1) = bfsFrom(c, r, dist, queue)
      a = queue[cnt1 - 1]
      resetDist(dist, queue, cnt1)
      lb = max(lb, e1)
      if 2 * e1 <= lb:
        return lb
    let (e2, cnt2) = bfsFrom(c, a, dist, queue)
    lb = max(lb, e2)
    r = middle(c, queue[cnt2 - 1], dist)
    resetDist(dist, queue, cnt2)

  let (er, cntR) = bfsFrom(c, r, dist, queue)
  var order = queue[0 ..< cntR]
  var levelStart = levelStarts(dist, order, er)
  resetDist(dist, queue, cntR)
  lb = max(lb, er)
  var eu = er
  # Root the fringe phase at whichever candidate needs fewer fringe BFS runs.
  if fringeCost(hubLevels, eh, lb) < fringeCost(levelStart, er, lb):
    order = hubOrder
    levelStart = hubLevels
    eu = eh
  var i = eu
  var ub = 2 * eu
  while ub > lb:
    var bi = 0
    for p in levelStart[i] ..< levelStart[i + 1]:
      let (ex, cnt) = bfsFrom(c, order[p], dist, queue)
      resetDist(dist, queue, cnt)
      bi = max(bi, ex)
      if max(lb, bi) >= 2 * i:
        return max(lb, bi)
    if max(lb, bi) > 2 * (i - 1):
      return max(lb, bi)
    lb = max(lb, bi)
    ub = 2 * (i - 1)
    dec i
  result = lb

proc diameterIFub*[N](g: Graph[N]): int =
  ## Return the diameter (same value as ``diameter``) using iFUB — iterative
  ## Fringe Upper Bound (Crescenzi, Grossi, Habib, Lanzi & Marino, "On
  ## computing the diameter of real-world undirected graphs", Theoretical
  ## Computer Science 514, 2013).
  ##
  ## The root is the 4-sweep midpoint or the maximum-degree node, whichever
  ## has fewer nodes in the fringe levels that must be scanned. BFS is run
  ## from the nodes of the deepest BFS levels of that root until the fringe
  ## bound ``2·(i − 1)`` falls below the best eccentricity.
  ## Worst case O(n·(n + m)); on real-world graphs typically a few BFS.
  ## Components are processed largest first; empty graph → 0.
  var nodes: seq[N]
  let c = buildUCsr(g, nodes)
  let n = nodes.len
  var dist = newSeq[int](n)
  for i in 0 ..< n:
    dist[i] = -1
  var queue = newSeq[int](n)
  var comps = componentsOf(c, n)
  comps.sort(proc (a, b: seq[int]): int = cmp(b.len, a.len))
  result = 0
  for comp in comps:
    if comp.len - 1 <= result:
      continue
    result = ifubComponent(c, comp, result, dist, queue)

proc barycenter*[N](g: Graph[N]): seq[N] =
  ## Return the barycenter — nodes minimizing the sum of distances
  ## to all other nodes.
  var sumDist = initTable[N, int]()
  for n in g.nodes:
    var dist = initTable[N, int]()
    dist[n] = 0
    var queue = initDeque[N]()
    queue.addLast(n)
    while queue.len > 0:
      let u = queue.popFirst()
      for v in g.neighbors(u):
        if v notin dist:
          dist[v] = dist[u] + 1
          queue.addLast(v)
    var s = 0
    for d in dist.values:
      s += d
    sumDist[n] = s

  var minSum = high(int)
  for s in sumDist.values:
    if s < minSum:
      minSum = s
  for n in g.nodes:
    if sumDist[n] == minSum:
      result.add(n)
