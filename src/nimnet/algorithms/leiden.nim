## Leiden community detection.
##
## Implements the Leiden algorithm of V. A. Traag, L. Waltman and N. J. van
## Eck, "From Louvain to Leiden: guaranteeing well-connected communities",
## Scientific Reports 9, 5233 (2019). Each iteration runs three phases:
##
## 1. *Fast local moving*: nodes are taken from a queue (initially a random
##    permutation) and moved to the neighbouring (or an empty) community with
##    the largest strictly positive quality gain; when a node moves, its
##    neighbours outside the new community are re-queued.
## 2. *Refinement*: inside every community ``S`` of the local-moving partition,
##    the refined partition starts from singletons; well-connected singleton
##    nodes are merged, with probability proportional to
##    ``exp(gain / theta)``, into well-connected refined clusters of ``S``
##    whose merge gain is nonnegative.
## 3. *Aggregation*: the network is aggregated by the refined partition, while
##    the initial partition of the aggregate network is the unrefined one.
##
## Phases repeat until every community of the aggregate network is a single
## node. Refined clusters only ever grow along edges, so every returned
## community induces a connected subgraph (weakly connected for directed
## graphs).
##
## All quality functions share one form,
## ``H = sum_ij (A_ij - gamma' * a_i * b_j) * delta(c_i, c_j)``:
##
## * ``lqModularity`` on ``Graph``: ``a = b =`` weighted degree,
##   ``gamma' = gamma / (2m)`` (Newman & Girvan 2004 modularity with the
##   resolution of Reichardt & Bornholdt, Phys. Rev. E 74, 016110, 2006).
## * ``lqModularity`` on ``DiGraph``: ``a =`` out-strength, ``b =`` in-strength,
##   ``gamma' = gamma / m`` (E. A. Leicht and M. E. J. Newman, "Community
##   structure in directed networks", Phys. Rev. Lett. 100, 118703, 2008).
## * ``lqCPM``: ``a = b =`` node weight, ``gamma' = gamma`` (Traag, Van Dooren
##   and Nesterov, "Narrow scope for resolution-limit-free
##   community detection", Phys. Rev. E 84, 016114, 2011).

import std/[tables, sets, random, math]
import ../types
import ../graph
import ../digraph

type
  LeidenQuality* = enum
    ## Quality function optimised by ``leidenCommunities`` and evaluated by
    ## ``leidenQuality``.
    lqModularity ## Modularity with resolution (directed: Leicht-Newman).
    lqCPM        ## Constant Potts Model with optional node weights.

  LeidenNet = ref object
    ## Int-indexed symmetric CSR network used internally. ``wgt`` stores the
    ## symmetrised weight ``(A_uv + A_vu) / 2`` of every stored arc; self-loops
    ## are omitted because they never change move gains.
    n: int
    off: seq[int]
    nbr: seq[int]
    wgt: seq[float]
    a: seq[float]
    b: seq[float]

const leidenMaxIterations = 1000
  ## Safety cap on iterations when ``nIterations`` is negative.

func isFiniteFloat(x: float): bool {.inline.} =
  classify(x) notin {fcNan, fcInf, fcNegInf}

proc checkLeidenWeight(w: float) {.inline.} =
  if not isFiniteFloat(w) or w < 0.0:
    raise newException(ValueError,
      "Leiden edge and node weights must be finite and nonnegative")

proc checkLeidenParams(resolution, theta: float) =
  if not isFiniteFloat(resolution) or resolution < 0.0:
    raise newException(ValueError,
      "Leiden resolution must be finite and nonnegative")
  if not isFiniteFloat(theta) or theta <= 0.0:
    raise newException(ValueError, "Leiden theta must be finite and positive")

proc renumberLabels(labels: var seq[int]): int =
  ## Relabels ``labels`` (values in ``0 ..< labels.len``) to ``0 ..< k`` in
  ## order of first appearance and returns ``k``.
  var map = newSeq[int](labels.len)
  for i in 0 ..< map.len:
    map[i] = -1
  for i in 0 ..< labels.len:
    let l = labels[i]
    if map[l] < 0:
      map[l] = result
      inc result
    labels[i] = map[l]

proc leidenMoveNodes(net: LeidenNet, membership: var seq[int], res2: float,
    rng: var Rand) =
  ## Queue-based fast local moving (Algorithm A.2, ``MoveNodesFast``).
  let n = net.n
  var clA = newSeq[float](n)
  var clB = newSeq[float](n)
  var count = newSeq[int](n)
  for v in 0 ..< n:
    let c = membership[v]
    clA[c] += net.a[v]
    clB[c] += net.b[v]
    inc count[c]
  var empty = newSeqOfCap[int](n)
  for c in countdown(n - 1, 0):
    if count[c] == 0:
      empty.add(c)
  var queue = newSeq[int](n)
  for i in 0 ..< n:
    queue[i] = i
  rng.shuffle(queue)
  var inQueue = newSeq[bool](n)
  for i in 0 ..< n:
    inQueue[i] = true
  var head = 0
  var qlen = n
  var acc = newSeq[float](n)
  var touched = newSeq[bool](n)
  var nbrClusters = newSeqOfCap[int](16)
  while qlen > 0:
    let v = queue[head]
    head = (head + 1) mod n
    dec qlen
    inQueue[v] = false
    let cur = membership[v]
    let av = net.a[v]
    let bv = net.b[v]
    clA[cur] -= av
    clB[cur] -= bv
    dec count[cur]
    if count[cur] == 0:
      empty.add(cur)
    nbrClusters.setLen(0)
    for e in net.off[v] ..< net.off[v + 1]:
      let c = membership[net.nbr[e]]
      if not touched[c]:
        touched[c] = true
        nbrClusters.add(c)
      acc[c] += net.wgt[e]
    let stayDiff = acc[cur] - res2 * (av * clB[cur] + clA[cur] * bv)
    var best = cur
    var bestDiff = stayDiff
    if empty.len > 0 and 0.0 > bestDiff:
      best = empty[^1]
      bestDiff = 0.0
    for c in nbrClusters:
      if c != cur:
        let d = acc[c] - res2 * (av * clB[c] + clA[c] * bv)
        if d > bestDiff:
          best = c
          bestDiff = d
      acc[c] = 0.0
      touched[c] = false
    # Reject gains indistinguishable from floating-point roundoff.
    if best != cur and
        bestDiff - stayDiff <= 1e-12 * (abs(stayDiff) + abs(bestDiff)):
      best = cur
    clA[best] += av
    clB[best] += bv
    inc count[best]
    if empty.len > 0 and empty[^1] == best:
      empty.setLen(empty.len - 1)
    if best != cur:
      membership[v] = best
      for e in net.off[v] ..< net.off[v + 1]:
        let u = net.nbr[e]
        if not inQueue[u] and membership[u] != best:
          queue[(head + qlen) mod n] = u
          inc qlen
          inQueue[u] = true

proc leidenRefine(net: LeidenNet, membership: seq[int], k: int,
    res2, theta: float, rng: var Rand): seq[int] =
  ## Refinement phase (``RefinePartition`` / ``MergeNodesSubset``) applied to
  ## all communities at once; communities never interact here.
  let n = net.n
  var totA = newSeq[float](k)
  var totB = newSeq[float](k)
  for v in 0 ..< n:
    totA[membership[v]] += net.a[v]
    totB[membership[v]] += net.b[v]
  result = newSeq[int](n)
  for v in 0 ..< n:
    result[v] = v
  var rA = net.a
  var rB = net.b
  var ext = newSeq[float](n)
  for v in 0 ..< n:
    let s = membership[v]
    for e in net.off[v] ..< net.off[v + 1]:
      if membership[net.nbr[e]] == s:
        ext[v] += net.wgt[e]
  var nonSingleton = newSeq[bool](n)
  var order = newSeq[int](n)
  for i in 0 ..< n:
    order[i] = i
  rng.shuffle(order)
  var acc = newSeq[float](n)
  var touched = newSeq[bool](n)
  var cand = newSeqOfCap[int](16)
  var cum = newSeqOfCap[float](16)
  var diffs = newSeqOfCap[float](16)
  for v in order:
    let c0 = result[v]
    if nonSingleton[c0]:
      continue
    let s = membership[v]
    let av = net.a[v]
    let bv = net.b[v]
    # Only well-connected nodes may be merged.
    if ext[c0] < res2 * (rA[c0] * (totB[s] - rB[c0]) + (totA[s] - rA[c0]) * rB[c0]):
      continue
    rA[c0] = 0.0
    rB[c0] = 0.0
    ext[c0] = 0.0
    cand.setLen(0)
    cand.add(c0)
    touched[c0] = true
    for e in net.off[v] ..< net.off[v + 1]:
      let u = net.nbr[e]
      if membership[u] == s:
        let c = result[u]
        if not touched[c]:
          touched[c] = true
          cand.add(c)
        acc[c] += net.wgt[e]
    diffs.setLen(cand.len)
    var maxDiff = -Inf
    var bestIdx = 0
    for i in 0 ..< cand.len:
      let c = cand[i]
      diffs[i] = NaN
      # Only well-connected refined clusters are merge targets.
      if ext[c] >= res2 * (rA[c] * (totB[s] - rB[c]) + (totA[s] - rA[c]) * rB[c]):
        let d = acc[c] - res2 * (av * rB[c] + rA[c] * bv)
        if d >= 0.0:
          diffs[i] = d
          if d > maxDiff:
            maxDiff = d
            bestIdx = i
    cum.setLen(cand.len)
    var total = 0.0
    for i in 0 ..< cand.len:
      if not isNaN(diffs[i]):
        total += exp((diffs[i] - maxDiff) / theta)
      cum[i] = total
    var chosenIdx = bestIdx
    let r = rng.rand(total)
    for i in 0 ..< cand.len:
      if not isNaN(diffs[i]) and r < cum[i]:
        chosenIdx = i
        break
    let chosen = cand[chosenIdx]
    for c in cand:
      acc[c] = 0.0
      touched[c] = false
    rA[chosen] += av
    rB[chosen] += bv
    for e in net.off[v] ..< net.off[v + 1]:
      let u = net.nbr[e]
      if membership[u] == s:
        if result[u] == chosen:
          ext[chosen] -= net.wgt[e]
        else:
          ext[chosen] += net.wgt[e]
    if chosen != c0:
      result[v] = chosen
      nonSingleton[chosen] = true

proc leidenSplitComponents(net: LeidenNet, membership: seq[int]): seq[int] =
  ## Splits every community into its connected components.
  let n = net.n
  result = newSeq[int](n)
  for i in 0 ..< n:
    result[i] = -1
  var stack = newSeqOfCap[int](16)
  var next = 0
  for s in 0 ..< n:
    if result[s] >= 0:
      continue
    result[s] = next
    stack.add(s)
    while stack.len > 0:
      let v = stack.pop()
      for e in net.off[v] ..< net.off[v + 1]:
        let u = net.nbr[e]
        if result[u] < 0 and membership[u] == membership[v]:
          result[u] = next
          stack.add(u)
    inc next

proc leidenAggregate(net: LeidenNet, labels: seq[int], k: int): LeidenNet =
  ## Collapses every label class into one node; internal arcs are dropped.
  let n = net.n
  result = LeidenNet(n: k, off: newSeq[int](k + 1), a: newSeq[float](k),
    b: newSeq[float](k))
  var start = newSeq[int](k + 1)
  for v in 0 ..< n:
    inc start[labels[v] + 1]
  for c in 0 ..< k:
    start[c + 1] += start[c]
  var pos = start
  var members = newSeq[int](n)
  for v in 0 ..< n:
    members[pos[labels[v]]] = v
    inc pos[labels[v]]
  var acc = newSeq[float](k)
  var touched = newSeq[bool](k)
  var list = newSeqOfCap[int](16)
  result.nbr = newSeqOfCap[int](net.nbr.len)
  result.wgt = newSeqOfCap[float](net.nbr.len)
  for c in 0 ..< k:
    result.off[c] = result.nbr.len
    list.setLen(0)
    for idx in start[c] ..< start[c + 1]:
      let v = members[idx]
      result.a[c] += net.a[v]
      result.b[c] += net.b[v]
      for e in net.off[v] ..< net.off[v + 1]:
        let d = labels[net.nbr[e]]
        if d != c:
          if not touched[d]:
            touched[d] = true
            list.add(d)
          acc[d] += net.wgt[e]
    for d in list:
      result.nbr.add(d)
      result.wgt.add(acc[d])
      acc[d] = 0.0
      touched[d] = false
  result.off[k] = result.nbr.len

proc leidenObjective(net: LeidenNet, membership: seq[int], res2: float): float =
  ## Partition-dependent part of ``H`` (self-loop constants omitted).
  var clA = newSeq[float](net.n)
  var clB = newSeq[float](net.n)
  for v in 0 ..< net.n:
    let c = membership[v]
    clA[c] += net.a[v]
    clB[c] += net.b[v]
    for e in net.off[v] ..< net.off[v + 1]:
      if membership[net.nbr[e]] == c:
        result += net.wgt[e]
  for c in 0 ..< net.n:
    result -= 2.0 * res2 * clA[c] * clB[c]

proc leidenIteration(net0: LeidenNet, start: seq[int], res2, theta: float,
    rng: var Rand): seq[int] =
  ## One iteration of the Leiden algorithm (Algorithm A.1), starting from
  ## ``start``; returns a canonically numbered membership.
  var cur = net0
  var part = start
  var nodeAgg = newSeq[int](net0.n)
  for i in 0 ..< net0.n:
    nodeAgg[i] = i
  while true:
    leidenMoveNodes(cur, part, res2, rng)
    let k = renumberLabels(part)
    if k == cur.n:
      break
    var refined = leidenRefine(cur, part, k, res2, theta, rng)
    var r = renumberLabels(refined)
    if r == cur.n:
      # Nothing could be merged: aggregate on the connected pieces of the
      # unrefined partition instead, which keeps communities connected.
      refined = leidenSplitComponents(cur, part)
      r = renumberLabels(refined)
      part = refined
      if r == cur.n:
        break
    var nextPart = newSeq[int](r)
    for v in 0 ..< cur.n:
      nextPart[refined[v]] = part[v]
    for i in 0 ..< nodeAgg.len:
      nodeAgg[i] = refined[nodeAgg[i]]
    cur = leidenAggregate(cur, refined, r)
    part = nextPart
  result = newSeq[int](net0.n)
  for i in 0 ..< net0.n:
    result[i] = part[nodeAgg[i]]
  discard renumberLabels(result)

proc leidenRun(net: LeidenNet, res2, theta: float, nIterations: int,
    seed: int): seq[int] =
  var rng = if seed != 0: initRand(seed) else: initRand()
  result = newSeq[int](net.n)
  for i in 0 ..< net.n:
    result[i] = i
  if nIterations == 0:
    return
  let limit = if nIterations < 0: leidenMaxIterations else: nIterations
  var bestH = leidenObjective(net, result, res2)
  for _ in 0 ..< limit:
    let next = leidenIteration(net, result, res2, theta, rng)
    if nIterations < 0:
      if next == result:
        break
      let h = leidenObjective(net, next, res2)
      if h < bestH:
        break
      result = next
      if h == bestH:
        break
      bestH = h
    else:
      result = next

proc leidenGroups[N](nodes: seq[N], membership: seq[int]): seq[HashSet[N]] =
  var k = 0
  for c in membership:
    k = max(k, c + 1)
  result = newSeq[HashSet[N]](k)
  for c in 0 ..< k:
    result[c] = initHashSet[N]()
  for i in 0 ..< nodes.len:
    sets.incl(result[membership[i]], nodes[i])

proc leidenNodeIndex[N](nodes: seq[N]): Table[N, int] =
  result = initTable[N, int](nodes.len)
  for i in 0 ..< nodes.len:
    result[nodes[i]] = i

proc leidenNodeWeights[N](nodes: seq[N], index: Table[N, int],
    nodeWeights: Table[N, float]): seq[float] =
  result = newSeq[float](nodes.len)
  for i in 0 ..< nodes.len:
    let w = tables.getOrDefault(nodeWeights, nodes[i], 1.0)
    checkLeidenWeight(w)
    result[i] = w
  for node in tables.keys(nodeWeights):
    if not tables.hasKey(index, node):
      raise newException(NodeNotFound,
        "Leiden node weight given for a node not in the graph")

proc leidenBuildNet[N](g: Graph[N], nodes: seq[N], index: Table[N, int],
    quality: LeidenQuality, nodeWeights: Table[N, float]): LeidenNet =
  let n = nodes.len
  result = LeidenNet(n: n, off: newSeq[int](n + 1), a: newSeq[float](n))
  for i in 0 ..< n:
    result.off[i] = result.nbr.len
    for nb, attr in tables.pairs(g.adj[nodes[i]]):
      let w = attr.weight
      checkLeidenWeight(w)
      let j = index[nb]
      if j == i:
        result.a[i] += 2.0 * w
      else:
        result.nbr.add(j)
        result.wgt.add(w)
        result.a[i] += w
  result.off[n] = result.nbr.len
  if quality == lqCPM:
    result.a = leidenNodeWeights(nodes, index, nodeWeights)
  result.b = result.a

proc leidenBuildNet[N](g: DiGraph[N], nodes: seq[N], index: Table[N, int],
    quality: LeidenQuality, nodeWeights: Table[N, float]): LeidenNet =
  let n = nodes.len
  result = LeidenNet(n: n, off: newSeq[int](n + 1), a: newSeq[float](n),
    b: newSeq[float](n))
  var acc = newSeq[float](n)
  var touched = newSeq[bool](n)
  var list = newSeqOfCap[int](16)
  for i in 0 ..< n:
    result.off[i] = result.nbr.len
    list.setLen(0)
    for nb, attr in tables.pairs(g.adj[nodes[i]]):
      let w = attr.weight
      checkLeidenWeight(w)
      let j = index[nb]
      result.a[i] += w
      result.b[j] += w
      if j != i:
        if not touched[j]:
          touched[j] = true
          list.add(j)
        acc[j] += 0.5 * w
    for nb, attr in tables.pairs(g.pred[nodes[i]]):
      let j = index[nb]
      if j != i:
        if not touched[j]:
          touched[j] = true
          list.add(j)
        acc[j] += 0.5 * attr.weight
    for j in list:
      result.nbr.add(j)
      result.wgt.add(acc[j])
      acc[j] = 0.0
      touched[j] = false
  result.off[n] = result.nbr.len
  if quality == lqCPM:
    result.a = leidenNodeWeights(nodes, index, nodeWeights)
    result.b = result.a

proc leidenDispatch[G, N](g: G, resolution: float, seed: int,
    quality: LeidenQuality, nIterations: int, theta: float,
    nodeWeights: Table[N, float]): seq[HashSet[N]] =
  checkLeidenParams(resolution, theta)
  if quality == lqModularity and tables.len(nodeWeights) > 0:
    raise newException(ValueError, "Leiden nodeWeights only apply to lqCPM")
  let nodes = g.nodeSeq()
  if nodes.len == 0:
    return @[]
  let index = leidenNodeIndex(nodes)
  let net = leidenBuildNet(g, nodes, index, quality, nodeWeights)
  var res2: float
  if quality == lqModularity:
    var total = 0.0
    for x in net.a:
      total += x
    if not isFiniteFloat(total):
      raise newException(NimNetAlgorithmError,
        "Leiden total weighted degree is not finite")
    if total == 0.0:
      var singletons = newSeq[int](nodes.len)
      for i in 0 ..< nodes.len:
        singletons[i] = i
      return leidenGroups(nodes, singletons)
    res2 = resolution / (2.0 * total)
  else:
    res2 = 0.5 * resolution
  leidenGroups(nodes, leidenRun(net, res2, theta, nIterations, seed))

proc leidenCommunities*[N](g: Graph[N], resolution: float = 1.0, seed: int = 0,
    quality: LeidenQuality = lqModularity, nIterations: int = -1,
    theta: float = 0.01,
    nodeWeights: Table[N, float] = initTable[N, float]()): seq[HashSet[N]] =
  ## Partitions ``g`` into communities with the Leiden algorithm (Traag,
  ## Waltman & van Eck, "From Louvain to Leiden: guaranteeing well-connected
  ## communities", Scientific Reports 9, 5233, 2019).
  ##
  ## * ``quality = lqModularity`` maximises weighted modularity with
  ##   resolution ``gamma = resolution``:
  ##   ``Q = sum_C [ L_C / m - gamma * (D_C / (2m))^2 ]`` where ``m`` is the
  ##   total edge weight, ``L_C`` the internal weight (self-loops once) and
  ##   ``D_C`` the weighted degree sum (self-loops twice).
  ## * ``quality = lqCPM`` maximises the Constant Potts Model
  ##   ``H = sum_C [ L_C - gamma * N_C * (N_C - 1) / 2 ]`` (Traag, Van Dooren &
  ##   Nesterov, Phys. Rev. E 84, 016114, 2011), where ``N_C`` is the sum of
  ##   node weights (``nodeWeights``; missing nodes weigh 1.0). ``gamma`` acts
  ##   as a density threshold: large values give singletons, tiny positive
  ##   values give connected components.
  ##
  ## ``theta`` is the refinement randomness (paper default 0.01). Each
  ## iteration starts from the previous partition; ``nIterations < 0`` (the
  ## default) iterates until an iteration no longer improves the partition
  ## (capped at 1000 iterations), ``0`` returns singletons.
  ##
  ## Every returned community induces a connected subgraph and every node
  ## appears exactly once; communities are ordered by first node in
  ## ``g.nodeSeq()``. A nonzero ``seed`` makes the result repeatable for the
  ## same graph iteration order; ``0`` uses a nondeterministic seed.
  ## Empty graphs return ``@[]``; zero total weight under modularity returns
  ## singletons. Raises ``ValueError`` for negative/non-finite resolution,
  ## edge or node weights, nonpositive ``theta``, or ``nodeWeights`` with
  ## ``lqModularity``; ``NodeNotFound`` if ``nodeWeights`` names unknown nodes.
  ##
  ## Each local-moving, refinement and aggregation pass is O(V + E) with
  ## int-indexed arrays; memory is O(V + E). The result is a heuristic local
  ## optimum, not a guaranteed global optimum.
  leidenDispatch(g, resolution, seed, quality, nIterations, theta, nodeWeights)

proc leidenCommunities*[N](g: DiGraph[N], resolution: float = 1.0,
    seed: int = 0, quality: LeidenQuality = lqModularity,
    nIterations: int = -1, theta: float = 0.01,
    nodeWeights: Table[N, float] = initTable[N, float]()): seq[HashSet[N]] =
  ## Leiden communities of a directed graph (see the ``Graph`` overload for
  ## parameters, guarantees and complexity).
  ##
  ## ``lqModularity`` maximises the directed modularity of Leicht and Newman
  ## ("Community structure in directed networks", Phys. Rev. Lett. 100,
  ## 118703, 2008):
  ## ``Q = (1/m) sum_ij [A_ij - gamma * k_i^out k_j^in / m] delta(c_i, c_j)``.
  ## ``lqCPM`` maximises ``sum_C [ L_C - gamma * N_C * (N_C - 1) ]`` where
  ## ``L_C`` counts arcs inside ``C`` (ordered pairs, as in leidenalg).
  ## Local moves and merges follow arcs in either direction, so every
  ## community is weakly connected. O(V + E) per pass.
  leidenDispatch(g, resolution, seed, quality, nIterations, theta, nodeWeights)

proc leidenMembership[N](nodes: seq[N], index: Table[N, int],
    communities: seq[HashSet[N]]): seq[int] =
  result = newSeq[int](nodes.len)
  for i in 0 ..< nodes.len:
    result[i] = -1
  for c in 0 ..< communities.len:
    for node in sets.items(communities[c]):
      if not tables.hasKey(index, node):
        raise newException(ValueError, "communities contain a node not in the graph")
      let i = index[node]
      if result[i] >= 0:
        raise newException(ValueError, "communities are not a partition: duplicate node")
      result[i] = c
  for i in 0 ..< nodes.len:
    if result[i] < 0:
      raise newException(ValueError, "communities are not a partition: missing node")

proc leidenQuality*[N](g: Graph[N], communities: seq[HashSet[N]],
    quality: LeidenQuality = lqModularity, resolution: float = 1.0,
    nodeWeights: Table[N, float] = initTable[N, float]()): float =
  ## Evaluates the objective optimised by ``leidenCommunities`` for a
  ## partition of ``g``.
  ##
  ## * ``lqModularity``: weighted modularity
  ##   ``Q = sum_C [ L_C / m - resolution * (D_C / (2m))^2 ]`` (Newman &
  ##   Girvan, Phys. Rev. E 69, 026113, 2004; resolution of Reichardt &
  ##   Bornholdt, Phys. Rev. E 74, 016110, 2006), equal to NetworkX
  ##   ``modularity(G, communities, weight="weight", resolution=gamma)``.
  ##   Returns 0.0 when the total edge weight is zero.
  ## * ``lqCPM``: ``sum_C [ L_C - resolution * N_C * (N_C - 1) / 2 ]`` with
  ##   ``N_C`` the sum of node weights (default 1.0 per node).
  ##
  ## Self-loops count once in ``L_C`` and twice in ``D_C``. Raises
  ## ``ValueError`` if ``communities`` is not a partition of the nodes or
  ## weights are negative/non-finite. O(V + E) time.
  let nodes = g.nodeSeq()
  let index = leidenNodeIndex(nodes)
  let membership = leidenMembership(nodes, index, communities)
  let k = communities.len
  var internal = newSeq[float](k)
  var degree = newSeq[float](k)
  var m = 0.0
  for i in 0 ..< nodes.len:
    let ci = membership[i]
    for nb, attr in tables.pairs(g.adj[nodes[i]]):
      let w = attr.weight
      checkLeidenWeight(w)
      let j = index[nb]
      if j == i:
        m += w
        degree[ci] += 2.0 * w
        internal[ci] += w
      else:
        m += 0.5 * w
        degree[ci] += w
        if membership[j] == ci:
          internal[ci] += 0.5 * w
  if quality == lqModularity:
    if m == 0.0:
      return 0.0
    for c in 0 ..< k:
      let f = degree[c] / (2.0 * m)
      result += internal[c] / m - resolution * f * f
  else:
    let weights = leidenNodeWeights(nodes, index, nodeWeights)
    var size = newSeq[float](k)
    for i in 0 ..< nodes.len:
      size[membership[i]] += weights[i]
    for c in 0 ..< k:
      result += internal[c] - resolution * size[c] * (size[c] - 1.0) / 2.0

proc leidenQuality*[N](g: DiGraph[N], communities: seq[HashSet[N]],
    quality: LeidenQuality = lqModularity, resolution: float = 1.0,
    nodeWeights: Table[N, float] = initTable[N, float]()): float =
  ## Directed counterpart of ``leidenQuality``.
  ##
  ## * ``lqModularity``: Leicht-Newman directed modularity
  ##   ``Q = sum_C [ L_C / m - resolution * K_C^out * K_C^in / m^2 ]`` (Phys.
  ##   Rev. Lett. 100, 118703, 2008), equal to NetworkX ``modularity`` on a
  ##   ``DiGraph``; returns 0.0 when the total arc weight is zero.
  ## * ``lqCPM``: ``sum_C [ L_C - resolution * N_C * (N_C - 1) ]``.
  ##
  ## ``L_C`` sums arcs inside ``C`` (self-loops included). Raises
  ## ``ValueError`` if ``communities`` is not a partition. O(V + E) time.
  let nodes = g.nodeSeq()
  let index = leidenNodeIndex(nodes)
  let membership = leidenMembership(nodes, index, communities)
  let k = communities.len
  var internal = newSeq[float](k)
  var outDeg = newSeq[float](k)
  var inDeg = newSeq[float](k)
  var m = 0.0
  for i in 0 ..< nodes.len:
    let ci = membership[i]
    for nb, attr in tables.pairs(g.adj[nodes[i]]):
      let w = attr.weight
      checkLeidenWeight(w)
      let cj = membership[index[nb]]
      m += w
      outDeg[ci] += w
      inDeg[cj] += w
      if cj == ci:
        internal[ci] += w
  if quality == lqModularity:
    if m == 0.0:
      return 0.0
    for c in 0 ..< k:
      result += internal[c] / m - resolution * outDeg[c] * inDeg[c] / (m * m)
  else:
    let weights = leidenNodeWeights(nodes, index, nodeWeights)
    var size = newSeq[float](k)
    for i in 0 ..< nodes.len:
      size[membership[i]] += weights[i]
    for c in 0 ..< k:
      result += internal[c] - resolution * size[c] * (size[c] - 1.0)
