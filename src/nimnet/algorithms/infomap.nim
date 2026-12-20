## Infomap community detection with the two-level map equation.
##
## The map equation of M. Rosvall and C. T. Bergstrom ("Maps of random walks
## on complex networks reveal community structure", PNAS 105(4), 1118-1123,
## 2008), measures, in bits per step, the average description length of a
## random walk when nodes are encoded with one codebook per module plus an
## index codebook for module transitions:
##
## ``L(M) = plogp(sum_i q_i_in) - sum_i plogp(q_i_in) - sum_i plogp(q_i_out)
## + sum_i plogp(q_i_out + p_i) - sum_a plogp(p_a)``
##
## where ``plogp(x) = x * log2(x)``, ``p_a`` is the visit rate of node ``a``,
## ``p_i`` the total visit rate of module ``i`` and ``q_i_in`` / ``q_i_out``
## the flow entering / exiting module ``i``. When entry and exit flows agree
## this is ``q * H(Q) + sum_i p_i_circ * H(P_i)`` from the paper.
##
## Flow models:
##
## * ``Graph``: the walker follows edges proportionally to their weight, so
##   ``p_a = s_a / sum_b s_b`` with ``s_a`` the weighted degree (self-loops
##   counted once, as in the Infomap software) and each direction of an edge
##   ``{a, b}`` carries flow ``w_ab / sum_b s_b``.
## * ``DiGraph``: visit rates come from PageRank with teleportation
##   probability ``tau`` (default 0.15) to uniformly chosen nodes; dangling
##   nodes always teleport. With *recorded* teleportation (the 2008 paper) the
##   teleportation steps are encoded:
##   ``q_i_out = tau * (n - n_i) / n * sum_{a in i} p_a + (1 - tau) *
##   sum_{a in i, b notin i} p_a w_ab / w_a`` (dangling nodes teleport with
##   probability 1). With *unrecorded* teleportation (the default, as in the
##   Infomap software; R. Lambiotte and M. Rosvall, "Ranking and clustering of
##   nodes in networks with smart teleportation", Phys. Rev. E 85, 056107,
##   2012), only link steps are encoded: link flow is ``p_a w_ab / w_a``
##   normalised to sum one and node visit rates are the incoming link flow.
##
## ``infomapCommunities`` minimises ``L`` with the greedy core algorithm of
## Rosvall, Axelsson and Bergstrom ("The map equation", Eur. Phys. J. Special
## Topics 178, 13-23, 2009): nodes are moved in random order
## to the neighbouring module that most decreases ``L``, modules are
## aggregated into nodes and the procedure repeats on the aggregate network;
## optional fine-tuning re-applies the core algorithm to the original nodes
## starting from the best partition found.

import std/[tables, sets, random, math]
import ../types
import ../graph
import ../digraph

type
  InfoNet = ref object
    ## Int-indexed flow network. Out- and in-link CSR arrays store link flow
    ## without self-links; ``tele`` / ``teleIn`` are the recorded teleportation
    ## flow leaving a node and the probability of teleporting into it.
    n: int
    flow: seq[float]
    tele: seq[float]
    teleIn: seq[float]
    teleTotal: float
    outOff: seq[int]
    outNbr: seq[int]
    outFlow: seq[float]
    inOff: seq[int]
    inNbr: seq[int]
    inFlow: seq[float]
    outTotal: seq[float]
    inTotal: seq[float]

const
  infoMinImprovement = 1e-10
    ## Minimum codelength decrease (bits) for a move or a tuning round.
  infoMaxPasses = 100
    ## Maximum number of node-moving passes per aggregation level.
  infoMaxTuneRounds = 20
    ## Maximum number of fine-tuning rounds per trial.
  infoPageRankMaxIter = 1000
  infoPageRankTol = 1e-15

func plogp(x: float): float {.inline.} =
  if x > 0.0: x * log2(x) else: 0.0

func isFiniteInfo(x: float): bool {.inline.} =
  classify(x) notin {fcNan, fcInf, fcNegInf}

proc checkInfoWeight(w: float) {.inline.} =
  if not isFiniteInfo(w) or w < 0.0:
    raise newException(ValueError,
      "Infomap edge weights must be finite and nonnegative")

proc checkInfoTeleport(tau: float) =
  if not isFiniteInfo(tau) or tau <= 0.0 or tau > 1.0:
    raise newException(ValueError,
      "Infomap teleportation probability must be in (0, 1]")

proc infoRenumber(labels: var seq[int]): int =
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

proc infoIdentity(n: int): seq[int] =
  result = newSeq[int](n)
  for i in 0 ..< n:
    result[i] = i

proc infoSetLinks(net: InfoNet, off: seq[int], tgt: seq[int],
    linkFlow: seq[float]) =
  ## Fills the out- and in-link CSR arrays from a full arc list (self-links
  ## and zero-flow links are skipped).
  let n = net.n
  net.outOff = newSeq[int](n + 1)
  net.outNbr = newSeqOfCap[int](tgt.len)
  net.outFlow = newSeqOfCap[float](tgt.len)
  net.outTotal = newSeq[float](n)
  net.inTotal = newSeq[float](n)
  var inCount = newSeq[int](n + 1)
  for u in 0 ..< n:
    net.outOff[u] = net.outNbr.len
    for e in off[u] ..< off[u + 1]:
      let v = tgt[e]
      let f = linkFlow[e]
      if v != u and f > 0.0:
        net.outNbr.add(v)
        net.outFlow.add(f)
        net.outTotal[u] += f
        net.inTotal[v] += f
        inc inCount[v + 1]
  net.outOff[n] = net.outNbr.len
  for v in 0 ..< n:
    inCount[v + 1] += inCount[v]
  net.inOff = inCount
  net.inNbr = newSeq[int](net.outNbr.len)
  net.inFlow = newSeq[float](net.outNbr.len)
  var pos = inCount
  for u in 0 ..< n:
    for e in net.outOff[u] ..< net.outOff[u + 1]:
      let v = net.outNbr[e]
      net.inNbr[pos[v]] = u
      net.inFlow[pos[v]] = net.outFlow[e]
      inc pos[v]

proc infoNodeIndex[N](nodes: seq[N]): Table[N, int] =
  result = initTable[N, int](nodes.len)
  for i in 0 ..< nodes.len:
    result[nodes[i]] = i

proc infoBuildNet[N](g: Graph[N], nodes: seq[N], index: Table[N, int]): InfoNet =
  let n = nodes.len
  result = InfoNet(n: n, flow: newSeq[float](n), tele: newSeq[float](n),
    teleIn: newSeq[float](n))
  var off = newSeq[int](n + 1)
  var tgt = newSeqOfCap[int](n)
  var linkFlow = newSeqOfCap[float](n)
  var total = 0.0
  for i in 0 ..< n:
    off[i] = tgt.len
    for nb, attr in tables.pairs(g.adj[nodes[i]]):
      let w = attr.weight
      checkInfoWeight(w)
      tgt.add(index[nb])
      linkFlow.add(w)
      result.flow[i] += w
      total += w
  off[n] = tgt.len
  if not isFiniteInfo(total):
    raise newException(NimNetAlgorithmError, "Infomap total weight is not finite")
  if total > 0.0:
    for i in 0 ..< n:
      result.flow[i] /= total
    for e in 0 ..< linkFlow.len:
      linkFlow[e] /= total
  else:
    for e in 0 ..< linkFlow.len:
      linkFlow[e] = 0.0
  infoSetLinks(result, off, tgt, linkFlow)

proc infoBuildNet[N](g: DiGraph[N], nodes: seq[N], index: Table[N, int],
    tau: float, recorded: bool): InfoNet =
  let n = nodes.len
  result = InfoNet(n: n, flow: newSeq[float](n), tele: newSeq[float](n),
    teleIn: newSeq[float](n))
  var off = newSeq[int](n + 1)
  var tgt = newSeqOfCap[int](n)
  var w = newSeqOfCap[float](n)
  var wout = newSeq[float](n)
  for i in 0 ..< n:
    off[i] = tgt.len
    for nb, attr in tables.pairs(g.adj[nodes[i]]):
      checkInfoWeight(attr.weight)
      tgt.add(index[nb])
      w.add(attr.weight)
      wout[i] += attr.weight
    if not isFiniteInfo(wout[i]):
      raise newException(NimNetAlgorithmError,
        "Infomap node out-strength is not finite")
  off[n] = tgt.len
  # PageRank with uniform teleportation; dangling nodes always teleport.
  var p = newSeq[float](n)
  var pn = newSeq[float](n)
  for i in 0 ..< n:
    p[i] = 1.0 / float(n)
  for _ in 0 ..< infoPageRankMaxIter:
    var dangling = 0.0
    var sumP = 0.0
    for u in 0 ..< n:
      sumP += p[u]
      if wout[u] <= 0.0:
        dangling += p[u]
    let base = (tau * (sumP - dangling) + dangling) / float(n)
    for v in 0 ..< n:
      pn[v] = base
    for u in 0 ..< n:
      if wout[u] > 0.0:
        let s = (1.0 - tau) * p[u] / wout[u]
        for e in off[u] ..< off[u + 1]:
          pn[tgt[e]] += s * w[e]
    var sumN = 0.0
    for v in 0 ..< n:
      sumN += pn[v]
    var err = 0.0
    for v in 0 ..< n:
      pn[v] /= sumN
      err += abs(pn[v] - p[v])
    swap(p, pn)
    if err < infoPageRankTol:
      break
  var linkFlow = newSeq[float](tgt.len)
  if recorded:
    result.flow = p
    for u in 0 ..< n:
      result.teleIn[u] = 1.0 / float(n)
      if wout[u] > 0.0:
        result.tele[u] = tau * p[u]
        for e in off[u] ..< off[u + 1]:
          linkFlow[e] = (1.0 - tau) * p[u] * w[e] / wout[u]
      else:
        result.tele[u] = p[u]
      result.teleTotal += result.tele[u]
  else:
    var sumLink = 0.0
    for u in 0 ..< n:
      if wout[u] > 0.0:
        for e in off[u] ..< off[u + 1]:
          linkFlow[e] = p[u] * w[e] / wout[u]
          sumLink += linkFlow[e]
    if sumLink > 0.0:
      for u in 0 ..< n:
        for e in off[u] ..< off[u + 1]:
          linkFlow[e] /= sumLink
          result.flow[tgt[e]] += linkFlow[e]
  infoSetLinks(result, off, tgt, linkFlow)

proc infoAggregate(net: InfoNet, labels: seq[int], k: int): InfoNet =
  ## Collapses every module into one node; intra-module links are dropped.
  let n = net.n
  result = InfoNet(n: k, flow: newSeq[float](k), tele: newSeq[float](k),
    teleIn: newSeq[float](k), teleTotal: net.teleTotal)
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
  var off = newSeq[int](k + 1)
  var tgt = newSeqOfCap[int](net.outNbr.len)
  var linkFlow = newSeqOfCap[float](net.outNbr.len)
  var acc = newSeq[float](k)
  var touched = newSeq[bool](k)
  var list = newSeqOfCap[int](16)
  for c in 0 ..< k:
    off[c] = tgt.len
    list.setLen(0)
    for idx in start[c] ..< start[c + 1]:
      let v = members[idx]
      result.flow[c] += net.flow[v]
      result.tele[c] += net.tele[v]
      result.teleIn[c] += net.teleIn[v]
      for e in net.outOff[v] ..< net.outOff[v + 1]:
        let d = labels[net.outNbr[e]]
        if d != c:
          if not touched[d]:
            touched[d] = true
            list.add(d)
          acc[d] += net.outFlow[e]
    for d in list:
      tgt.add(d)
      linkFlow.add(acc[d])
      acc[d] = 0.0
      touched[d] = false
  off[k] = tgt.len
  infoSetLinks(result, off, tgt, linkFlow)

proc infoCodelength(net: InfoNet, membership: seq[int]): float =
  ## Two-level map equation of ``membership`` (labels in ``0 ..< net.n``).
  let n = net.n
  var mFlow = newSeq[float](n)
  var mExit = newSeq[float](n)
  var mEnter = newSeq[float](n)
  var mTele = newSeq[float](n)
  var mTeleIn = newSeq[float](n)
  var used = newSeq[bool](n)
  for v in 0 ..< n:
    let c = membership[v]
    used[c] = true
    mFlow[c] += net.flow[v]
    mTele[c] += net.tele[v]
    mTeleIn[c] += net.teleIn[v]
    for e in net.outOff[v] ..< net.outOff[v + 1]:
      if membership[net.outNbr[e]] != c:
        mExit[c] += net.outFlow[e]
        mEnter[membership[net.outNbr[e]]] += net.outFlow[e]
  var sumEnter = 0.0
  for c in 0 ..< n:
    if used[c]:
      let exitC = mExit[c] + mTele[c] * (1.0 - mTeleIn[c])
      let enterC = mEnter[c] + (net.teleTotal - mTele[c]) * mTeleIn[c]
      sumEnter += enterC
      result += plogp(exitC + mFlow[c]) - plogp(exitC) - plogp(enterC)
  result += plogp(sumEnter)
  for v in 0 ..< n:
    result -= plogp(net.flow[v])

proc infoOptimize(net: InfoNet, membership: var seq[int], rng: var Rand) =
  ## Greedy node moving at one aggregation level (core algorithm).
  let n = net.n
  var mFlow = newSeq[float](n)
  var mExit = newSeq[float](n)
  var mEnter = newSeq[float](n)
  var mTele = newSeq[float](n)
  var mTeleIn = newSeq[float](n)
  var count = newSeq[int](n)
  for v in 0 ..< n:
    let c = membership[v]
    inc count[c]
    mFlow[c] += net.flow[v]
    mTele[c] += net.tele[v]
    mTeleIn[c] += net.teleIn[v]
    for e in net.outOff[v] ..< net.outOff[v + 1]:
      let d = membership[net.outNbr[e]]
      if d != c:
        mExit[c] += net.outFlow[e]
        mEnter[d] += net.outFlow[e]
  var empty = newSeqOfCap[int](n)
  for c in countdown(n - 1, 0):
    if count[c] == 0:
      empty.add(c)
  let teleTotal = net.teleTotal
  template exitOf(c: int): float =
    mExit[c] + mTele[c] * (1.0 - mTeleIn[c])
  template enterOf(c: int): float =
    mEnter[c] + (teleTotal - mTele[c]) * mTeleIn[c]
  var order = infoIdentity(n)
  var fOut = newSeq[float](n)
  var fIn = newSeq[float](n)
  var touched = newSeq[bool](n)
  var cand = newSeqOfCap[int](16)
  for _ in 0 ..< infoMaxPasses:
    rng.shuffle(order)
    var sumEnter = 0.0
    for c in 0 ..< n:
      if count[c] > 0:
        sumEnter += enterOf(c)
    var moves = 0
    for v in order:
      let old = membership[v]
      cand.setLen(0)
      for e in net.outOff[v] ..< net.outOff[v + 1]:
        let c = membership[net.outNbr[e]]
        if not touched[c]:
          touched[c] = true
          cand.add(c)
        fOut[c] += net.outFlow[e]
      for e in net.inOff[v] ..< net.inOff[v + 1]:
        let c = membership[net.inNbr[e]]
        if not touched[c]:
          touched[c] = true
          cand.add(c)
        fIn[c] += net.inFlow[e]
      let flowV = net.flow[v]
      let teleV = net.tele[v]
      let teleInV = net.teleIn[v]
      let outV = net.outTotal[v]
      let inV = net.inTotal[v]
      let oExit = exitOf(old)
      let oEnter = enterOf(old)
      let oExitLink2 = mExit[old] - (outV - fOut[old]) + fIn[old]
      let oEnterLink2 = mEnter[old] - (inV - fIn[old]) + fOut[old]
      let oFlow2 = mFlow[old] - flowV
      let oTele2 = mTele[old] - teleV
      let oTeleIn2 = mTeleIn[old] - teleInV
      let oExit2 = oExitLink2 + oTele2 * (1.0 - oTeleIn2)
      let oEnter2 = oEnterLink2 + (teleTotal - oTele2) * oTeleIn2
      let dOldEnter = oEnter2 - oEnter
      let dOld = plogp(oExit2 + oFlow2) - plogp(oExit + mFlow[old]) -
        plogp(oExit2) + plogp(oExit) - plogp(oEnter2) + plogp(oEnter)
      let baseSum = plogp(sumEnter)
      var best = old
      var bestDelta = 0.0
      var bestDSum = 0.0
      template consider(c: int) =
        let nExit = exitOf(c)
        let nEnter = enterOf(c)
        let nExitLink2 = mExit[c] + (outV - fOut[c]) - fIn[c]
        let nEnterLink2 = mEnter[c] + (inV - fIn[c]) - fOut[c]
        let nFlow2 = mFlow[c] + flowV
        let nTele2 = mTele[c] + teleV
        let nTeleIn2 = mTeleIn[c] + teleInV
        let nExit2 = nExitLink2 + nTele2 * (1.0 - nTeleIn2)
        let nEnter2 = nEnterLink2 + (teleTotal - nTele2) * nTeleIn2
        let dSum = dOldEnter + nEnter2 - nEnter
        let delta = plogp(sumEnter + dSum) - baseSum + dOld +
          plogp(nExit2 + nFlow2) - plogp(nExit + mFlow[c]) -
          plogp(nExit2) + plogp(nExit) - plogp(nEnter2) + plogp(nEnter)
        if delta < bestDelta:
          bestDelta = delta
          best = c
          bestDSum = dSum
      for c in cand:
        if c != old:
          consider(c)
      if count[old] > 1 and empty.len > 0:
        consider(empty[^1])
      if best != old and bestDelta < -infoMinImprovement:
        let c = best
        mExit[c] = mExit[c] + (outV - fOut[c]) - fIn[c]
        mEnter[c] = mEnter[c] + (inV - fIn[c]) - fOut[c]
        mFlow[c] += flowV
        mTele[c] += teleV
        mTeleIn[c] += teleInV
        inc count[c]
        if empty.len > 0 and empty[^1] == c:
          empty.setLen(empty.len - 1)
        dec count[old]
        if count[old] == 0:
          mExit[old] = 0.0
          mEnter[old] = 0.0
          mFlow[old] = 0.0
          mTele[old] = 0.0
          mTeleIn[old] = 0.0
          empty.add(old)
        else:
          mExit[old] = oExitLink2
          mEnter[old] = oEnterLink2
          mFlow[old] = oFlow2
          mTele[old] = oTele2
          mTeleIn[old] = oTeleIn2
        membership[v] = c
        sumEnter += bestDSum
        inc moves
      for c in cand:
        fOut[c] = 0.0
        fIn[c] = 0.0
        touched[c] = false
    if moves == 0:
      break

proc infoCore(net0: InfoNet, start: seq[int], rng: var Rand): seq[int] =
  ## Core algorithm: optimise, aggregate, repeat until no modules merge.
  var cur = net0
  var part = start
  var nodeAgg = infoIdentity(net0.n)
  while true:
    infoOptimize(cur, part, rng)
    let k = infoRenumber(part)
    if k == cur.n:
      break
    for i in 0 ..< nodeAgg.len:
      nodeAgg[i] = part[nodeAgg[i]]
    cur = infoAggregate(cur, part, k)
    part = infoIdentity(k)
  result = newSeq[int](net0.n)
  for i in 0 ..< net0.n:
    result[i] = part[nodeAgg[i]]
  discard infoRenumber(result)

proc infomapRun(net: InfoNet, trials: int, fineTune: bool, seed: int): seq[int] =
  var rng = if seed != 0: initRand(seed) else: initRand()
  let n = net.n
  var bestL = Inf
  for _ in 0 ..< trials:
    var part = infoCore(net, infoIdentity(n), rng)
    var L = infoCodelength(net, part)
    if fineTune:
      for _ in 0 ..< infoMaxTuneRounds:
        let tuned = infoCore(net, part, rng)
        let lt = infoCodelength(net, tuned)
        if lt < L - infoMinImprovement:
          part = tuned
          L = lt
        else:
          break
    if L < bestL:
      bestL = L
      result = part
  let one = newSeq[int](n)
  if infoCodelength(net, one) < bestL - infoMinImprovement:
    result = one

proc infoGroups[N](nodes: seq[N], membership: seq[int]): seq[HashSet[N]] =
  var k = 0
  for c in membership:
    k = max(k, c + 1)
  result = newSeq[HashSet[N]](k)
  for c in 0 ..< k:
    result[c] = initHashSet[N]()
  for i in 0 ..< nodes.len:
    sets.incl(result[membership[i]], nodes[i])

proc infoMembership[N](nodes: seq[N], index: Table[N, int],
    communities: seq[HashSet[N]]): seq[int] =
  result = newSeq[int](nodes.len)
  for i in 0 ..< nodes.len:
    result[i] = -1
  var label = 0
  for c in 0 ..< communities.len:
    if sets.len(communities[c]) == 0:
      continue
    for node in sets.items(communities[c]):
      if not tables.hasKey(index, node):
        raise newException(ValueError, "communities contain a node not in the graph")
      let i = index[node]
      if result[i] >= 0:
        raise newException(ValueError, "communities are not a partition: duplicate node")
      result[i] = label
    inc label
  for i in 0 ..< nodes.len:
    if result[i] < 0:
      raise newException(ValueError, "communities are not a partition: missing node")

proc mapEquation*[N](g: Graph[N], communities: seq[HashSet[N]]): float =
  ## Two-level map equation ``L(M)`` in bits (Rosvall & Bergstrom, "Maps of
  ## random walks on complex networks reveal community structure", PNAS 105,
  ## 1118-1123, 2008) of the partition ``communities`` of an undirected,
  ## weighted graph.
  ##
  ## Node visit rates are ``p_a = s_a / sum_b s_b`` (weighted degree with
  ## self-loops counted once) and each direction of an edge carries flow
  ## ``w / sum_b s_b``. A single module gives the entropy ``H(p)`` of the
  ## visit rates; nodes without flow (isolated nodes) cost nothing. Returns
  ## 0.0 when the total edge weight is zero.
  ##
  ## Raises ``ValueError`` if ``communities`` is not a partition of the nodes
  ## (empty sets are ignored) or for negative/non-finite weights. O(V + E).
  let nodes = g.nodeSeq()
  let index = infoNodeIndex(nodes)
  let membership = infoMembership(nodes, index, communities)
  if nodes.len == 0:
    return 0.0
  infoCodelength(infoBuildNet(g, nodes, index), membership)

proc mapEquation*[N](g: DiGraph[N], communities: seq[HashSet[N]],
    teleportationProb: float = 0.15,
    recordedTeleportation: bool = false): float =
  ## Two-level map equation ``L(M)`` in bits of ``communities`` on a
  ## directed, weighted graph (Rosvall & Bergstrom, PNAS 105, 1118-1123,
  ## 2008).
  ##
  ## Visit rates are PageRank with teleportation probability
  ## ``teleportationProb`` to uniformly chosen nodes (dangling nodes always
  ## teleport). With ``recordedTeleportation = true`` teleportation steps are
  ## encoded as in the 2008 paper, so module exit flow is
  ## ``tau * (n - n_i) / n * p_i + (1 - tau) * (link flow out of i)``. With
  ## the default unrecorded teleportation (Lambiotte & Rosvall, Phys. Rev. E
  ## 85, 056107, 2012) only link steps are encoded: link flow
  ## ``p_a w_ab / w_a`` is normalised to sum one, node visit rates are the
  ## incoming link flow, and the index codebook uses module entry flow as in
  ## the Infomap software.
  ##
  ## Raises ``ValueError`` if ``communities`` is not a partition, for
  ## negative/non-finite weights, or ``teleportationProb`` outside ``(0, 1]``.
  ## O(V + E) plus O(k (V + E)) for ``k`` <= 1000 PageRank iterations.
  checkInfoTeleport(teleportationProb)
  let nodes = g.nodeSeq()
  let index = infoNodeIndex(nodes)
  let membership = infoMembership(nodes, index, communities)
  if nodes.len == 0:
    return 0.0
  infoCodelength(infoBuildNet(g, nodes, index, teleportationProb,
    recordedTeleportation), membership)

proc checkInfoTrials(trials: int) =
  if trials < 1:
    raise newException(ValueError, "Infomap trials must be at least 1")

proc infomapCommunities*[N](g: Graph[N], seed: int = 0, trials: int = 1,
    fineTune: bool = true): seq[HashSet[N]] =
  ## Two-level Infomap communities of an undirected, weighted graph: a
  ## partition minimising the map equation (see ``mapEquation``; Rosvall &
  ## Bergstrom, PNAS 105, 1118-1123, 2008).
  ##
  ## Uses the greedy core algorithm of Rosvall, Axelsson & Bergstrom ("The
  ## map equation", Eur. Phys. J. Special Topics 178, 13-23, 2009): nodes are
  ## visited in random order and moved to the neighbouring (or an empty)
  ## module with the largest codelength decrease, modules are aggregated and
  ## the process repeats until no modules merge. ``fineTune`` re-runs the
  ## core algorithm from the found partition on the original nodes while the
  ## codelength improves. The best of ``trials`` runs is kept, and the
  ## single-module partition is returned if it is strictly shorter.
  ##
  ## Isolated nodes carry no flow and stay singletons. Communities are ordered
  ## by first node in ``g.nodeSeq()``. A nonzero ``seed`` makes results
  ## repeatable; ``0`` uses a nondeterministic seed. Raises ``ValueError`` for
  ## ``trials < 1`` or negative/non-finite weights. Each pass is O(V + E);
  ## total time is O(trials * passes * (V + E)) in practice.
  checkInfoTrials(trials)
  let nodes = g.nodeSeq()
  if nodes.len == 0:
    return @[]
  let index = infoNodeIndex(nodes)
  let net = infoBuildNet(g, nodes, index)
  infoGroups(nodes, infomapRun(net, trials, fineTune, seed))

proc infomapCommunities*[N](g: DiGraph[N], seed: int = 0, trials: int = 1,
    fineTune: bool = true, teleportationProb: float = 0.15,
    recordedTeleportation: bool = false): seq[HashSet[N]] =
  ## Two-level Infomap communities of a directed, weighted graph (Rosvall &
  ## Bergstrom, PNAS 105, 1118-1123, 2008), minimising the directed map
  ## equation with PageRank flow (see the ``DiGraph`` ``mapEquation`` for the
  ## teleportation models and the ``Graph`` overload for the search
  ## procedure, determinism and complexity, plus O(k (V + E)) for ``k`` <=
  ## 1000 PageRank iterations).
  ##
  ## Raises ``ValueError`` for ``trials < 1``, negative/non-finite weights,
  ## or ``teleportationProb`` outside ``(0, 1]``.
  checkInfoTrials(trials)
  checkInfoTeleport(teleportationProb)
  let nodes = g.nodeSeq()
  if nodes.len == 0:
    return @[]
  let index = infoNodeIndex(nodes)
  let net = infoBuildNet(g, nodes, index, teleportationProb, recordedTeleportation)
  infoGroups(nodes, infomapRun(net, trials, fineTune, seed))
