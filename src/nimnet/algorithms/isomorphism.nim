## Graph isomorphism, induced subgraph isomorphism and subgraph monomorphism
## with the VF2++ algorithm.
##
## All searches run on an int-indexed CSR copy of both graphs and use an
## explicit stack, so graphs with tens of thousands of nodes (e.g. long
## cycles or paths) do not hit recursion limits.
##
## Problem kinds (``g1`` is always the first argument):
##
## * **isomorphism** — a bijection ``g1 -> g2`` preserving adjacency and
##   non-adjacency (``vf2ppIsIsomorphic``, ``vf2ppIsomorphism``,
##   ``vf2ppAllIsomorphisms``);
## * **induced subgraph isomorphism** — ``g2`` is isomorphic to an *induced*
##   subgraph of ``g1`` (``isSubgraphIsomorphic``, ``subgraphIsomorphisms``),
##   the convention of NetworkX ``GraphMatcher.subgraph_is_isomorphic``;
## * **subgraph monomorphism** — ``g2`` is isomorphic to a (not necessarily
##   induced) subgraph of ``g1``: edges of ``g2`` must be edges of ``g1``
##   but extra edges of ``g1`` are allowed (``isSubgraphMonomorphic``,
##   ``subgraphMonomorphisms``).
##
## Every returned mapping is a ``Table`` whose keys are ``g1`` nodes and whose
## values are ``g2`` nodes (NetworkX convention). For subgraph problems only
## the matched ``g1`` nodes appear as keys.
##
## Both ``Graph`` and ``DiGraph`` are supported (two graphs of the same kind;
## for ``DiGraph`` edge directions must be preserved). Self-loops are matched
## exactly for isomorphism and induced subgraph isomorphism; for
## monomorphism a self-loop of ``g2`` requires a self-loop in ``g1``.
##
## Optional matching constraints:
##
## * ``nodeLabel``: a label per node; mapped nodes must carry equal labels.
##   Labels also drive the VF2++ matching order and cutting rules, so they
##   are much more efficient than an equivalent ``nodeMatch``. When ``g1`` and
##   ``g2`` share the node type a single ``nodeLabel`` labels both graphs;
##   otherwise pass ``nodeLabel`` (for ``g1``) and ``nodeLabel2`` (for ``g2``).
## * ``nodeMatch(a, b)``: arbitrary predicate on a ``g1`` node and a ``g2``
##   node.
## * ``edgeMatch(a, b)``: predicate on the ``EdgeAttr`` of a ``g1`` edge and
##   of the matched ``g2`` edge (also applied to matched self-loops).
##
## Algorithm. The search follows VF2++: pattern nodes are put in a static
## BFS-based matching order (root of each component = rarest label, then
## highest degree; inside a BFS level nodes with the most already-ordered
## neighbours come first, then higher degree, then rarer label). Candidates
## for a node are drawn from the neighbourhood of the image of an already
## matched neighbour, and every candidate pair passes the consistency rule
## plus label-wise cutting rules that compare, per label and per class
## (frontier / remaining, split by in/out direction for digraphs), the
## unmatched neighbourhoods of both nodes. For the isomorphism problem the
## node labels are additionally refined by an isomorphism-invariant colour
## refinement (component size, bounded-radius BFS profiles, then
## 1-dimensional Weisfeiler–Leman rounds), which rejects most non-isomorphic
## pairs outright and makes the search near-linear on asymmetric graphs such
## as random regular graphs, where plain VF2/VF2++ backtrack exponentially.
##
## The worst case of every search remains exponential (subgraph isomorphism
## is NP-complete).
##
## References:
##
## * Alpár Jüttner and Péter Madarasi, "VF2++ — An improved subgraph
##   isomorphism algorithm", *Discrete Applied Mathematics* 242, 69–81, 2018.
## * Luigi P. Cordella, Pasquale Foggia, Carlo Sansone and Mario Vento,
##   "A (sub)graph isomorphism algorithm for matching large graphs", *IEEE
##   Transactions on Pattern Analysis and Machine Intelligence* 26(10),
##   1367–1372, 2004.
## * Boris Weisfeiler and Andrei Leman, "The reduction of a graph to
##   canonical form and the algebra which appears therein", *NTI Series 2*,
##   1968; László Babai, Paul Erdős and Stanley M. Selkow, "Random graph
##   isomorphism", *SIAM Journal on Computing* 9(3), 628–635, 1980.

import std/[tables, heapqueue, algorithm, hashes]
import ../types, ../graph, ../digraph

type
  IsoProblem = enum
    ipIso, ipInduced, ipMono

  IsoGraph = object
    ## Int-indexed CSR copy of a graph. For undirected graphs only the
    ## ``out*`` arrays are used. Self-loops are kept out of the adjacency.
    n: int
    edges: int
    directed: bool
    outOff, inOff: seq[int]
    outAdj, inAdj: seq[int32]
    outAttr, inAttr: seq[EdgeAttr]
    selfLoop: seq[bool]
    selfAttr: seq[EdgeAttr]
    label: seq[int32]

  Vf2ppMatcher = object
    ## Resumable VF2++ search state. ``p`` is the graph whose nodes are all
    ## matched (g1 for isomorphism, g2 for subgraph problems), ``t`` the
    ## target graph.
    p, t: IsoGraph
    kind: IsoProblem
    nLabels: int
    order, anchor: seq[int32]
    anchorSucc: seq[bool]
    rootLo, rootHi: seq[int]
    bucket: seq[int32]
    coreP, coreT: seq[int32]
    pSucc, pPred, tSucc, tPred: seq[int32]
    frameSrc: seq[int8]
    framePos, frameHi: seq[int]
    depth: int
    started, done: bool
    stamp: int
    mark, markPos: seq[int]
    la: seq[int32]
    nodeOk: proc (pi, ti: int): bool
    edgeOk: proc (pa, ta: EdgeAttr): bool

  Vf2ppSearch[N1, N2] = object
    m: Vf2ppMatcher
    nodes1: seq[N1]
    nodes2: seq[N2]

# ---------------------------------------------------------------------------
# Int graph helpers
# ---------------------------------------------------------------------------

func outDeg(g: IsoGraph, i: int): int {.inline.} =
  g.outOff[i + 1] - g.outOff[i]

func inDeg(g: IsoGraph, i: int): int {.inline.} =
  if g.directed: g.inOff[i + 1] - g.inOff[i] else: g.outOff[i + 1] - g.outOff[i]

func totalDeg(g: IsoGraph, i: int): int {.inline.} =
  if g.directed: g.outDeg(i) + g.inDeg(i) else: g.outDeg(i)

iterator undirNbrs(g: IsoGraph, i: int): int =
  for k in g.outOff[i] ..< g.outOff[i + 1]:
    yield int(g.outAdj[k])
  if g.directed:
    for k in g.inOff[i] ..< g.inOff[i + 1]:
      yield int(g.inAdj[k])

proc buildIsoGraph[N](g: Graph[N], nodes: var seq[N], withAttrs: bool): IsoGraph =
  nodes = g.nodeSeq()
  let n = nodes.len
  var index = initTable[N, int](n)
  for i, v in nodes:
    index[v] = i
  result.n = n
  result.edges = g.numberOfEdges()
  result.outOff = newSeq[int](n + 1)
  result.selfLoop = newSeq[bool](n)
  result.label = newSeq[int32](n)
  if withAttrs:
    result.selfAttr = newSeq[EdgeAttr](n)
  result.outAdj = newSeqOfCap[int32](2 * result.edges)
  for i, v in nodes:
    for w, attr in pairs(g.adj[v]):
      if w == v:
        result.selfLoop[i] = true
        if withAttrs: result.selfAttr[i] = attr
      else:
        result.outAdj.add int32(index[w])
        if withAttrs: result.outAttr.add attr
    result.outOff[i + 1] = result.outAdj.len

proc buildIsoGraph[N](g: DiGraph[N], nodes: var seq[N], withAttrs: bool): IsoGraph =
  nodes = g.nodeSeq()
  let n = nodes.len
  var index = initTable[N, int](n)
  for i, v in nodes:
    index[v] = i
  result.n = n
  result.edges = g.numberOfEdges()
  result.directed = true
  result.outOff = newSeq[int](n + 1)
  result.inOff = newSeq[int](n + 1)
  result.selfLoop = newSeq[bool](n)
  result.label = newSeq[int32](n)
  if withAttrs:
    result.selfAttr = newSeq[EdgeAttr](n)
  result.outAdj = newSeqOfCap[int32](result.edges)
  result.inAdj = newSeqOfCap[int32](result.edges)
  for i, v in nodes:
    for w, attr in pairs(g.adj[v]):
      if w == v:
        result.selfLoop[i] = true
        if withAttrs: result.selfAttr[i] = attr
      else:
        result.outAdj.add int32(index[w])
        if withAttrs: result.outAttr.add attr
    result.outOff[i + 1] = result.outAdj.len
    for w, attr in pairs(g.pred[v]):
      if w != v:
        result.inAdj.add int32(index[w])
        if withAttrs: result.inAttr.add attr
    result.inOff[i + 1] = result.inAdj.len

proc applyLabels[N](g: var IsoGraph, nodes: seq[N], f: proc (n: N): string,
                    ids: var Table[string, int32]) =
  for i, v in nodes:
    let s = f(v)
    var id = ids.getOrDefault(s, -1'i32)
    if id < 0:
      id = int32(ids.len)
      ids[s] = id
    g.label[i] = id

# ---------------------------------------------------------------------------
# Quick rejection
# ---------------------------------------------------------------------------

proc isoSignature(g: IsoGraph): seq[(int32, int, int, bool)] =
  result = newSeq[(int32, int, int, bool)](g.n)
  for i in 0 ..< g.n:
    result[i] = (g.label[i], g.outDeg(i), g.inDeg(i), g.selfLoop[i])
  result.sort()

proc degreeKeys(g: IsoGraph, useIn: bool, selfMode: int): seq[(int64, int)] =
  ## selfMode 0: group by label; 1: group by (label, self-loop);
  ## 2: only self-loop nodes, grouped by label.
  for i in 0 ..< g.n:
    if selfMode == 2 and not g.selfLoop[i]:
      continue
    let grp =
      if selfMode == 1: int64(g.label[i]) * 2 + int64(ord(g.selfLoop[i]))
      else: int64(g.label[i])
    let d = if useIn: g.inDeg(i) else: g.outDeg(i)
    result.add((grp, -d))
  result.sort()

func dominated(p, t: seq[(int64, int)]): bool =
  ## True if, group by group, the i-th largest degree of ``p`` is at most the
  ## i-th largest degree of ``t`` (necessary for an injective degree-monotone
  ## and group-preserving map).
  var i = 0
  var j = 0
  while i < p.len:
    let grp = p[i][0]
    while j < t.len and t[j][0] < grp:
      inc j
    var k = j
    while i < p.len and p[i][0] == grp:
      if k >= t.len or t[k][0] != grp or -p[i][1] > -t[k][1]:
        return false
      inc i
      inc k
    j = k
  true

proc quickReject(p, t: IsoGraph, kind: IsoProblem): bool =
  if kind == ipIso:
    if p.n != t.n or p.edges != t.edges:
      return true
    return isoSignature(p) != isoSignature(t)
  if p.n > t.n or p.edges > t.edges:
    return true
  if kind == ipInduced and p.n == t.n:
    # a bijective induced embedding is an isomorphism
    return quickReject(p, t, ipIso)
  let selfMode = if kind == ipInduced: 1 else: 0
  if not dominated(degreeKeys(p, false, selfMode), degreeKeys(t, false, selfMode)):
    return true
  if p.directed and not dominated(degreeKeys(p, true, selfMode),
                                  degreeKeys(t, true, selfMode)):
    return true
  if kind == ipMono and not dominated(degreeKeys(p, false, 2), degreeKeys(t, false, 2)):
    return true
  false

# ---------------------------------------------------------------------------
# Isomorphism-invariant colour refinement (isomorphism problem only)
# ---------------------------------------------------------------------------

proc componentInfo(g: IsoGraph): seq[(int32, int32)] =
  ## Node count and degree sum of the weakly connected component of every
  ## node (O(n + m)).
  let n = g.n
  result = newSeq[(int32, int32)](n)
  var seen = newSeq[bool](n)
  var queue = newSeqOfCap[int32](n)
  for s in 0 ..< n:
    if seen[s]:
      continue
    seen[s] = true
    queue.setLen(0)
    queue.add int32(s)
    var head = 0
    var degSum = 0
    while head < queue.len:
      let x = int(queue[head])
      inc head
      degSum += g.totalDeg(x)
      for y in g.undirNbrs(x):
        if not seen[y]:
          seen[y] = true
          queue.add int32(y)
    let info = (int32(queue.len), int32(min(degSum, int(high(int32)))))
    for q in queue:
      result[q] = info

proc ballProfile(g: IsoGraph, v, budget: int, comp: (int32, int32),
                 seen: var seq[int], stamp: int,
                 dist: var seq[int32], queue: var seq[int32]): seq[int32] =
  ## Per BFS layer of the underlying undirected graph: edges inside the
  ## layer, edges to the next layer and the size of the next layer. The
  ## exploration stops before a layer whose degree sum would exceed
  ## ``budget``; the stopping rule only depends on invariant quantities.
  result = @[g.label[v], int32(g.outDeg(v)), int32(g.inDeg(v)),
             int32(ord(g.selfLoop[v])), comp[0], comp[1]]
  seen[v] = stamp
  dist[v] = 0
  queue.setLen(0)
  queue.add int32(v)
  var layerStart = 0
  var depth = 0'i32
  var spent = 0
  while layerStart < queue.len:
    let layerEnd = queue.len
    var cost = 0
    for q in layerStart ..< layerEnd:
      cost += g.totalDeg(int(queue[q]))
    if cost == 0:
      break
    if spent + cost > budget:
      result.add(-1'i32)
      break
    spent += cost
    var intra = 0'i32
    var fwd = 0'i32
    for q in layerStart ..< layerEnd:
      for y in g.undirNbrs(int(queue[q])):
        if seen[y] != stamp:
          seen[y] = stamp
          dist[y] = depth + 1
          queue.add int32(y)
          inc fwd
        elif dist[y] == depth + 1:
          inc fwd
        elif dist[y] == depth:
          inc intra
    result.add intra
    result.add fwd
    result.add int32(queue.len - layerEnd)
    layerStart = layerEnd
    inc depth

proc wlHash(g: IsoGraph, c: seq[int32], i: int, buf: var seq[int32]): Hash =
  ## Hash of (colour, sorted out-colours, sorted in-colours). A collision
  ## merges two colour classes in *both* graphs, so the colouring stays an
  ## isomorphism invariant; only its pruning power can drop.
  var h: Hash = hash(c[i])
  buf.setLen(0)
  for k in g.outOff[i] ..< g.outOff[i + 1]:
    buf.add c[g.outAdj[k]]
  buf.sort()
  h = h !& hash(buf.len)
  for x in buf:
    h = h !& hash(x)
  if g.directed:
    buf.setLen(0)
    for k in g.inOff[i] ..< g.inOff[i + 1]:
      buf.add c[g.inAdj[k]]
    buf.sort()
    h = h !& hash(buf.len)
    for x in buf:
      h = h !& hash(x)
  !$h

func sameHistogram(cp, ct: seq[int32], k: int): bool =
  var cnt = newSeq[int](k)
  for c in cp: inc cnt[c]
  for c in ct: dec cnt[c]
  for x in cnt:
    if x != 0:
      return false
  true

proc refineColours(p, t: var IsoGraph, nLabels: var int): bool =
  ## Jointly refine the labels of two graphs with the same number of nodes.
  ## Returns false when the colour histograms differ (not isomorphic).
  let n = p.n
  if n == 0:
    return true
  let budget = clamp(1_000_000 div n, 16, 512)
  var seen = newSeq[int](n)
  var dist = newSeq[int32](n)
  var queue = newSeqOfCap[int32](n)
  var ids = initTable[seq[int32], int32]()
  var cp = newSeq[int32](n)
  var ct = newSeq[int32](n)
  var stamp = 0
  let compP = componentInfo(p)
  let compT = componentInfo(t)
  for i in 0 ..< n:
    inc stamp
    cp[i] = ids.mgetOrPut(
      ballProfile(p, i, budget, compP[i], seen, stamp, dist, queue),
      int32(ids.len))
  for i in 0 ..< n:
    inc stamp
    ct[i] = ids.mgetOrPut(
      ballProfile(t, i, budget, compT[i], seen, stamp, dist, queue),
      int32(ids.len))
  var k = ids.len
  if not sameHistogram(cp, ct, k):
    return false
  let work = max(1, n + p.outAdj.len + p.inAdj.len)
  let maxRounds = clamp(20_000_000 div work, 2, 64)
  var buf: seq[int32]
  for _ in 0 ..< maxRounds:
    var sigIds = initTable[Hash, int32](2 * k)
    var np = newSeq[int32](n)
    var nt = newSeq[int32](n)
    for i in 0 ..< n:
      np[i] = sigIds.mgetOrPut(wlHash(p, cp, i, buf), int32(sigIds.len))
    for i in 0 ..< n:
      nt[i] = sigIds.mgetOrPut(wlHash(t, ct, i, buf), int32(sigIds.len))
    let k2 = sigIds.len
    if not sameHistogram(np, nt, k2):
      return false
    cp = np
    ct = nt
    let gained = k2 - k
    let before = k
    k = k2
    # Stop when stable or when refinement only creeps forward (long paths,
    # trees): the anchored search handles those cheaply, extra rounds don't.
    # Geometric growth (expanders, random regular graphs) keeps going.
    if gained <= 0 or (gained * 16 < before and gained * 256 < n):
      break
  p.label = cp
  t.label = ct
  nLabels = k
  true

# ---------------------------------------------------------------------------
# VF2++ matching order
# ---------------------------------------------------------------------------

proc computeOrder(m: var Vf2ppMatcher) =
  let n = m.p.n
  var rarity = newSeq[int](m.nLabels)
  for i in 0 ..< m.t.n:
    inc rarity[m.t.label[i]]
  var deg = newSeq[int](n)
  for i in 0 ..< n:
    deg[i] = m.p.totalDeg(i)
  var byLabel = newSeq[seq[int32]](m.nLabels)
  for i in 0 ..< n:
    byLabel[m.p.label[i]].add int32(i)
  for l in 0 ..< m.nLabels:
    byLabel[l].sort(proc (a, b: int32): int = cmp((-deg[a], a), (-deg[b], b)))
  var lp = newSeq[int](m.nLabels)
  var ordered = newSeq[bool](n)
  var visited = newSeq[bool](n)
  var usedDeg = newSeq[int](n)
  var levelOf = newSeq[int](n)
  var rootHeap = initHeapQueue[(int, int, int)]()
  for l in 0 ..< m.nLabels:
    if byLabel[l].len > 0:
      rootHeap.push((rarity[l], -deg[byLabel[l][0]], l))
  m.order = newSeqOfCap[int32](n)
  var cur, nxt: seq[int32]
  var levelHeap = initHeapQueue[(int, int, int, int)]()
  var level = 0
  while m.order.len < n:
    # Root of the next component: rarest label, then largest degree.
    var root = -1
    while root < 0:
      let e = rootHeap.pop()
      let l = e[2]
      while lp[l] < byLabel[l].len and ordered[byLabel[l][lp[l]]]:
        inc lp[l]
      if lp[l] >= byLabel[l].len:
        continue
      let cand = int(byLabel[l][lp[l]])
      let key = (rarity[l], -deg[cand], l)
      if key != e:
        rootHeap.push(key)
        continue
      root = cand
    visited[root] = true
    cur.setLen(0)
    cur.add int32(root)
    while cur.len > 0:
      inc level
      for w in cur:
        levelOf[w] = level
        levelHeap.push((-usedDeg[w], -deg[w], rarity[m.p.label[w]], int(w)))
      while levelHeap.len > 0:
        let e = levelHeap.pop()
        let w = e[3]
        if ordered[w] or -e[0] != usedDeg[w]:
          continue
        let lw = int(m.p.label[w])
        if e[2] != rarity[lw]:
          levelHeap.push((e[0], e[1], rarity[lw], w))
          continue
        ordered[w] = true
        m.order.add int32(w)
        dec rarity[lw]
        while lp[lw] < byLabel[lw].len and ordered[byLabel[lw][lp[lw]]]:
          inc lp[lw]
        if lp[lw] < byLabel[lw].len:
          rootHeap.push((rarity[lw], -deg[byLabel[lw][lp[lw]]], lw))
        for x in m.p.undirNbrs(w):
          inc usedDeg[x]
          if levelOf[x] == level and not ordered[x]:
            levelHeap.push((-usedDeg[x], -deg[x], rarity[m.p.label[x]], x))
      nxt.setLen(0)
      for w in cur:
        for x in m.p.undirNbrs(int(w)):
          if not visited[x]:
            visited[x] = true
            nxt.add int32(x)
      swap(cur, nxt)

  # Anchor of each node: an earlier neighbour whose image's neighbourhood
  # supplies the candidates (smallest neighbourhood in the pattern).
  var pos = newSeq[int](n)
  for d in 0 ..< n:
    pos[m.order[d]] = d
  m.anchor = newSeq[int32](n)
  m.anchorSucc = newSeq[bool](n)
  for d in 0 ..< n:
    let u = int(m.order[d])
    var best = -1
    var bestCost = high(int)
    var bestSucc = true
    if m.p.directed:
      for k in m.p.inOff[u] ..< m.p.inOff[u + 1]:
        let w = int(m.p.inAdj[k])
        if pos[w] < d and m.p.outDeg(w) < bestCost:
          best = w
          bestCost = m.p.outDeg(w)
          bestSucc = true
      for k in m.p.outOff[u] ..< m.p.outOff[u + 1]:
        let w = int(m.p.outAdj[k])
        if pos[w] < d and m.p.inDeg(w) < bestCost:
          best = w
          bestCost = m.p.inDeg(w)
          bestSucc = false
    else:
      for k in m.p.outOff[u] ..< m.p.outOff[u + 1]:
        let w = int(m.p.outAdj[k])
        if pos[w] < d and m.p.outDeg(w) < bestCost:
          best = w
          bestCost = m.p.outDeg(w)
    m.anchor[d] = int32(best)
    m.anchorSucc[d] = bestSucc

proc bucketLowerBound(m: Vf2ppMatcher, lab, deg: int): int =
  var lo = 0
  var hi = m.bucket.len
  while lo < hi:
    let mid = (lo + hi) shr 1
    let b = int(m.bucket[mid])
    if (int(m.t.label[b]), m.t.totalDeg(b)) < (lab, deg):
      lo = mid + 1
    else:
      hi = mid
  lo

proc setup(m: var Vf2ppMatcher, nLabels: int) =
  m.nLabels = nLabels
  if quickReject(m.p, m.t, m.kind):
    m.done = true
    return
  if m.kind == ipIso and not refineColours(m.p, m.t, m.nLabels):
    m.done = true
    return
  m.computeOrder()
  let np = m.p.n
  let nt = m.t.n
  m.coreP = newSeq[int32](np)
  m.coreT = newSeq[int32](nt)
  for i in 0 ..< np: m.coreP[i] = -1
  for i in 0 ..< nt: m.coreT[i] = -1
  m.pSucc = newSeq[int32](np)
  m.pPred = newSeq[int32](np)
  m.tSucc = newSeq[int32](nt)
  m.tPred = newSeq[int32](nt)
  m.frameSrc = newSeq[int8](np)
  m.framePos = newSeq[int](np)
  m.frameHi = newSeq[int](np)
  m.mark = newSeq[int](nt)
  m.markPos = newSeq[int](nt)
  m.la = newSeq[int32](m.nLabels * 8)
  var keyed = newSeq[(int32, int, int32)](nt)
  for i in 0 ..< nt:
    keyed[i] = (m.t.label[i], m.t.totalDeg(i), int32(i))
  keyed.sort()
  m.bucket = newSeq[int32](nt)
  for i in 0 ..< nt:
    m.bucket[i] = keyed[i][2]
  m.rootLo = newSeq[int](np)
  m.rootHi = newSeq[int](np)
  for d in 0 ..< np:
    if m.anchor[d] < 0:
      let u = int(m.order[d])
      let lab = int(m.p.label[u])
      let deg = m.p.totalDeg(u)
      m.rootLo[d] = m.bucketLowerBound(lab, deg)
      m.rootHi[d] =
        if m.kind == ipIso: m.bucketLowerBound(lab, deg + 1)
        else: m.bucketLowerBound(lab + 1, 0)

# ---------------------------------------------------------------------------
# Search
# ---------------------------------------------------------------------------

template classOf(succ, pred: seq[int32], w: int, directed: bool): int =
  if directed: (if pred[w] > 0: 1 else: 0) + (if succ[w] > 0: 2 else: 0)
  else: (if succ[w] > 0: 1 else: 0)

proc feasible(m: var Vf2ppMatcher, u, v: int): bool =
  if m.p.label[u] != m.t.label[v]:
    return false
  let directed = m.p.directed
  let pOut = m.p.outDeg(u)
  let tOut = m.t.outDeg(v)
  let pIn = if directed: m.p.inDeg(u) else: 0
  let tIn = if directed: m.t.inDeg(v) else: 0
  case m.kind
  of ipIso:
    if pOut != tOut or pIn != tIn or m.p.selfLoop[u] != m.t.selfLoop[v]:
      return false
    if m.pSucc[u] != m.tSucc[v] or m.pPred[u] != m.tPred[v]:
      return false
  of ipInduced:
    if pOut > tOut or pIn > tIn or m.p.selfLoop[u] != m.t.selfLoop[v]:
      return false
    if m.pSucc[u] != m.tSucc[v] or m.pPred[u] != m.tPred[v]:
      return false
  of ipMono:
    if pOut > tOut or pIn > tIn or (m.p.selfLoop[u] and not m.t.selfLoop[v]):
      return false
    if m.pSucc[u] > m.tSucc[v] or m.pPred[u] > m.tPred[v]:
      return false
  if m.nodeOk != nil and not m.nodeOk(u, v):
    return false
  if m.edgeOk != nil and m.p.selfLoop[u] and
      not m.edgeOk(m.p.selfAttr[u], m.t.selfAttr[v]):
    return false

  # Consistency: every matched neighbour of u maps to a neighbour of v (in
  # the same direction). Together with the equal matched-neighbour counts
  # above this also gives the converse for (induced) isomorphism.
  if m.pSucc[u] > 0:
    inc m.stamp
    let s = m.stamp
    for k in m.t.outOff[v] ..< m.t.outOff[v + 1]:
      let x = int(m.t.outAdj[k])
      if m.coreT[x] >= 0:
        m.mark[x] = s
        m.markPos[x] = k
    for k in m.p.outOff[u] ..< m.p.outOff[u + 1]:
      let img = m.coreP[m.p.outAdj[k]]
      if img >= 0:
        if m.mark[img] != s:
          return false
        if m.edgeOk != nil and not m.edgeOk(m.p.outAttr[k], m.t.outAttr[m.markPos[img]]):
          return false
  if directed and m.pPred[u] > 0:
    inc m.stamp
    let s = m.stamp
    for k in m.t.inOff[v] ..< m.t.inOff[v + 1]:
      let x = int(m.t.inAdj[k])
      if m.coreT[x] >= 0:
        m.mark[x] = s
        m.markPos[x] = k
    for k in m.p.inOff[u] ..< m.p.inOff[u + 1]:
      let img = m.coreP[m.p.inAdj[k]]
      if img >= 0:
        if m.mark[img] != s:
          return false
        if m.edgeOk != nil and not m.edgeOk(m.p.inAttr[k], m.t.inAttr[m.markPos[img]]):
          return false

  # Cutting rules: label-wise counts of unmatched neighbours per class
  # (class = which matched sets the neighbour is adjacent to).
  let nd = if directed: 2 else: 1
  let nc = if directed: 4 else: 2
  template accum(G, core, succ, pred: untyped, node: int, delta: int32) =
    for k in G.outOff[node] ..< G.outOff[node + 1]:
      let w = int(G.outAdj[k])
      if core[w] < 0:
        m.la[(int(G.label[w]) * nd) * nc + classOf(succ, pred, w, directed)] += delta
    if directed:
      for k in G.inOff[node] ..< G.inOff[node + 1]:
        let w = int(G.inAdj[k])
        if core[w] < 0:
          m.la[(int(G.label[w]) * nd + 1) * nc + classOf(succ, pred, w, directed)] += delta
  accum(m.p, m.coreP, m.pSucc, m.pPred, u, 1'i32)
  accum(m.t, m.coreT, m.tSucc, m.tPred, v, -1'i32)

  var ok = true
  template checkGroup(base: int) =
    case m.kind
    of ipIso:
      for c in 0 ..< nc:
        if m.la[base + c] != 0: ok = false
    of ipInduced:
      for c in 0 ..< nc:
        if m.la[base + c] > 0: ok = false
    of ipMono:
      # Matched edges can only add adjacency to matched nodes, so for every
      # up-closed set of classes the pattern count is at most the target's.
      if directed:
        let c0 = m.la[base]
        let c1 = m.la[base + 1]
        let c2 = m.la[base + 2]
        let c3 = m.la[base + 3]
        if c3 > 0 or c1 + c3 > 0 or c2 + c3 > 0 or c1 + c2 + c3 > 0 or
            c0 + c1 + c2 + c3 > 0:
          ok = false
      else:
        let c0 = m.la[base]
        let c1 = m.la[base + 1]
        if c1 > 0 or c0 + c1 > 0:
          ok = false
    for c in 0 ..< nc:
      m.la[base + c] = 0
  template sweep(G, core: untyped, node: int) =
    for k in G.outOff[node] ..< G.outOff[node + 1]:
      let w = int(G.outAdj[k])
      if core[w] < 0:
        checkGroup((int(G.label[w]) * nd) * nc)
    if directed:
      for k in G.inOff[node] ..< G.inOff[node + 1]:
        let w = int(G.inAdj[k])
        if core[w] < 0:
          checkGroup((int(G.label[w]) * nd + 1) * nc)
  sweep(m.p, m.coreP, u)
  sweep(m.t, m.coreT, v)
  ok

proc doMap(m: var Vf2ppMatcher, u, v: int) =
  m.coreP[u] = int32(v)
  m.coreT[v] = int32(u)
  if m.p.directed:
    for k in m.p.outOff[u] ..< m.p.outOff[u + 1]: inc m.pPred[m.p.outAdj[k]]
    for k in m.p.inOff[u] ..< m.p.inOff[u + 1]: inc m.pSucc[m.p.inAdj[k]]
    for k in m.t.outOff[v] ..< m.t.outOff[v + 1]: inc m.tPred[m.t.outAdj[k]]
    for k in m.t.inOff[v] ..< m.t.inOff[v + 1]: inc m.tSucc[m.t.inAdj[k]]
  else:
    for k in m.p.outOff[u] ..< m.p.outOff[u + 1]: inc m.pSucc[m.p.outAdj[k]]
    for k in m.t.outOff[v] ..< m.t.outOff[v + 1]: inc m.tSucc[m.t.outAdj[k]]

proc unmap(m: var Vf2ppMatcher, u: int) =
  let v = int(m.coreP[u])
  if m.p.directed:
    for k in m.p.outOff[u] ..< m.p.outOff[u + 1]: dec m.pPred[m.p.outAdj[k]]
    for k in m.p.inOff[u] ..< m.p.inOff[u + 1]: dec m.pSucc[m.p.inAdj[k]]
    for k in m.t.outOff[v] ..< m.t.outOff[v + 1]: dec m.tPred[m.t.outAdj[k]]
    for k in m.t.inOff[v] ..< m.t.inOff[v + 1]: dec m.tSucc[m.t.inAdj[k]]
  else:
    for k in m.p.outOff[u] ..< m.p.outOff[u + 1]: dec m.pSucc[m.p.outAdj[k]]
    for k in m.t.outOff[v] ..< m.t.outOff[v + 1]: dec m.tSucc[m.t.outAdj[k]]
  m.coreP[u] = -1
  m.coreT[v] = -1

proc initFrame(m: var Vf2ppMatcher, d: int) =
  let a = int(m.anchor[d])
  if a >= 0:
    let img = int(m.coreP[a])
    if not m.p.directed or m.anchorSucc[d]:
      m.frameSrc[d] = 0
      m.framePos[d] = m.t.outOff[img]
      m.frameHi[d] = m.t.outOff[img + 1]
    else:
      m.frameSrc[d] = 1
      m.framePos[d] = m.t.inOff[img]
      m.frameHi[d] = m.t.inOff[img + 1]
  else:
    m.frameSrc[d] = 2
    m.framePos[d] = m.rootLo[d]
    m.frameHi[d] = m.rootHi[d]

proc next(m: var Vf2ppMatcher): bool =
  ## Advance to the next complete mapping (stored in ``coreP``). Iterative
  ## depth-first search with an explicit per-depth candidate cursor.
  if m.done:
    return false
  let n = m.p.n
  if not m.started:
    m.started = true
    if n == 0:
      m.done = true
      return true
    m.depth = 0
    m.initFrame(0)
  else:
    m.depth = n - 1
    m.unmap(int(m.order[n - 1]))
  while true:
    let d = m.depth
    let u = int(m.order[d])
    var found = false
    while m.framePos[d] < m.frameHi[d]:
      let k = m.framePos[d]
      inc m.framePos[d]
      let v =
        case m.frameSrc[d]
        of 0: int(m.t.outAdj[k])
        of 1: int(m.t.inAdj[k])
        else: int(m.bucket[k])
      if m.coreT[v] < 0 and m.feasible(u, v):
        m.doMap(u, v)
        found = true
        break
    if found:
      if d + 1 == n:
        return true
      m.depth = d + 1
      m.initFrame(d + 1)
    else:
      if d == 0:
        m.done = true
        return false
      m.depth = d - 1
      m.unmap(int(m.order[d - 1]))

# ---------------------------------------------------------------------------
# Generic front end
# ---------------------------------------------------------------------------

proc initSearch[G1, G2, N1, N2](g1: G1, g2: G2, kind: IsoProblem,
    nodeMatch: proc (a: N1; b: N2): bool,
    edgeMatch: proc (a, b: EdgeAttr): bool,
    nodeLabel: proc (n: N1): string,
    nodeLabel2: proc (n: N2): string): Vf2ppSearch[N1, N2] =
  let withAttrs = edgeMatch != nil
  var gi1 = buildIsoGraph(g1, result.nodes1, withAttrs)
  var gi2 = buildIsoGraph(g2, result.nodes2, withAttrs)
  var l1 = nodeLabel
  var l2 = nodeLabel2
  when N1 is N2:
    if l1 == nil: l1 = l2
    if l2 == nil: l2 = l1
  else:
    if (l1 == nil) != (l2 == nil):
      raise newException(ValueError,
        "nodeLabel and nodeLabel2 must both be given when node types differ")
  var nLabels = 1
  if l1 != nil:
    var ids = initTable[string, int32]()
    applyLabels(gi1, result.nodes1, l1, ids)
    applyLabels(gi2, result.nodes2, l2, ids)
    nLabels = max(1, ids.len)
  result.m.kind = kind
  if kind == ipIso:
    result.m.p = move(gi1)
    result.m.t = move(gi2)
  else:
    result.m.p = move(gi2)
    result.m.t = move(gi1)
  if nodeMatch != nil:
    let ns1 = result.nodes1
    let ns2 = result.nodes2
    if kind == ipIso:
      result.m.nodeOk = proc (pi, ti: int): bool = nodeMatch(ns1[pi], ns2[ti])
    else:
      result.m.nodeOk = proc (pi, ti: int): bool = nodeMatch(ns1[ti], ns2[pi])
  if edgeMatch != nil:
    if kind == ipIso:
      result.m.edgeOk = edgeMatch
    else:
      result.m.edgeOk = proc (pa, ta: EdgeAttr): bool = edgeMatch(ta, pa)
  result.m.setup(nLabels)

proc currentMapping[N1, N2](s: Vf2ppSearch[N1, N2]): Table[N1, N2] =
  let n = s.m.p.n
  result = initTable[N1, N2](n)
  if s.m.kind == ipIso:
    for i in 0 ..< n:
      result[s.nodes1[i]] = s.nodes2[s.m.coreP[i]]
  else:
    for i in 0 ..< n:
      result[s.nodes1[s.m.coreP[i]]] = s.nodes2[i]

template searchExists(kind: IsoProblem): untyped =
  var s = initSearch(g1, g2, kind, nodeMatch, edgeMatch, nodeLabel, nodeLabel2)
  s.m.next()

template searchFirst(kind: IsoProblem): untyped =
  var s = initSearch(g1, g2, kind, nodeMatch, edgeMatch, nodeLabel, nodeLabel2)
  if s.m.next():
    result = (true, s.currentMapping())
  else:
    result = (false, initTable[N1, N2]())

template searchIter(kind: IsoProblem) =
  var s = initSearch(g1, g2, kind, nodeMatch, edgeMatch, nodeLabel, nodeLabel2)
  while s.m.next():
    yield s.currentMapping()

template searchCollect(kind: IsoProblem) =
  var s = initSearch(g1, g2, kind, nodeMatch, edgeMatch, nodeLabel, nodeLabel2)
  while (limit < 0 or result.len < limit) and s.m.next():
    result.add s.currentMapping()

# ---------------------------------------------------------------------------
# Public API — graph isomorphism
# ---------------------------------------------------------------------------

proc vf2ppIsIsomorphic*[N1, N2](g1: Graph[N1], g2: Graph[N2];
    nodeMatch: proc (a: N1; b: N2): bool = nil;
    edgeMatch: proc (a, b: EdgeAttr): bool = nil;
    nodeLabel: proc (n: N1): string = nil;
    nodeLabel2: proc (n: N2): string = nil): bool =
  ## Return true if ``g1`` and ``g2`` are isomorphic (VF2++, Jüttner &
  ## Madarasi, Discrete Applied Mathematics 2018), optionally respecting node
  ## labels and node/edge predicates (see the module documentation).
  ##
  ## Node/edge counts, the sorted (label, degree, self-loop) sequence and an
  ## invariant colour refinement are compared first, so most non-isomorphic
  ## pairs are rejected in O((n + m) log n) per refinement round without any
  ## search. Worst case exponential; empty graphs are isomorphic.
  ## Raises ``ValueError`` if exactly one label function is given while the
  ## node types differ.
  searchExists(ipIso)

proc vf2ppIsIsomorphic*[N1, N2](g1: DiGraph[N1], g2: DiGraph[N2];
    nodeMatch: proc (a: N1; b: N2): bool = nil;
    edgeMatch: proc (a, b: EdgeAttr): bool = nil;
    nodeLabel: proc (n: N1): string = nil;
    nodeLabel2: proc (n: N2): string = nil): bool =
  ## Directed version of ``vf2ppIsIsomorphic``: edge directions must be
  ## preserved (in- and out-neighbourhoods are matched separately).
  ## Reference: Jüttner & Madarasi, "VF2++ — An improved subgraph
  ## isomorphism algorithm", Discrete Applied Mathematics 2018.
  searchExists(ipIso)

proc vf2ppIsomorphism*[N1, N2](g1: Graph[N1], g2: Graph[N2];
    nodeMatch: proc (a: N1; b: N2): bool = nil;
    edgeMatch: proc (a, b: EdgeAttr): bool = nil;
    nodeLabel: proc (n: N1): string = nil;
    nodeLabel2: proc (n: N2): string = nil):
    tuple[found: bool, mapping: Table[N1, N2]] =
  ## Find one isomorphism ``g1 -> g2`` with VF2++ (Jüttner & Madarasi, 2018).
  ## Returns ``(true, mapping)`` with ``mapping[g1Node] = g2Node`` or
  ## ``(false, empty)``. Two empty graphs give ``(true, empty)``.
  ## Worst case exponential; see ``vf2ppIsIsomorphic`` for the options.
  searchFirst(ipIso)

proc vf2ppIsomorphism*[N1, N2](g1: DiGraph[N1], g2: DiGraph[N2];
    nodeMatch: proc (a: N1; b: N2): bool = nil;
    edgeMatch: proc (a, b: EdgeAttr): bool = nil;
    nodeLabel: proc (n: N1): string = nil;
    nodeLabel2: proc (n: N2): string = nil):
    tuple[found: bool, mapping: Table[N1, N2]] =
  ## Directed version of ``vf2ppIsomorphism`` (VF2++, Jüttner & Madarasi,
  ## Discrete Applied Mathematics 2018).
  searchFirst(ipIso)

iterator vf2ppAllIsomorphisms*[N1, N2](g1: Graph[N1], g2: Graph[N2];
    nodeMatch: proc (a: N1; b: N2): bool = nil;
    edgeMatch: proc (a, b: EdgeAttr): bool = nil;
    nodeLabel: proc (n: N1): string = nil;
    nodeLabel2: proc (n: N2): string = nil): Table[N1, N2] =
  ## Yield every isomorphism ``g1 -> g2`` exactly once (VF2++, Jüttner &
  ## Madarasi, 2018). For ``g1 == g2`` the number of yielded mappings is the
  ## size of the automorphism group. Mappings are produced lazily; the
  ## number of mappings itself can be exponential.
  searchIter(ipIso)

iterator vf2ppAllIsomorphisms*[N1, N2](g1: DiGraph[N1], g2: DiGraph[N2];
    nodeMatch: proc (a: N1; b: N2): bool = nil;
    edgeMatch: proc (a, b: EdgeAttr): bool = nil;
    nodeLabel: proc (n: N1): string = nil;
    nodeLabel2: proc (n: N2): string = nil): Table[N1, N2] =
  ## Directed version of the ``vf2ppAllIsomorphisms`` iterator
  ## (VF2++, Jüttner & Madarasi, 2018).
  searchIter(ipIso)

proc vf2ppAllIsomorphisms*[N1, N2](g1: Graph[N1], g2: Graph[N2];
    nodeMatch: proc (a: N1; b: N2): bool = nil;
    edgeMatch: proc (a, b: EdgeAttr): bool = nil;
    nodeLabel: proc (n: N1): string = nil;
    nodeLabel2: proc (n: N2): string = nil;
    limit = -1): seq[Table[N1, N2]] =
  ## Collect isomorphisms ``g1 -> g2`` (at most ``limit`` when
  ## ``limit >= 0``, all otherwise). VF2++ (Jüttner & Madarasi, 2018).
  searchCollect(ipIso)

proc vf2ppAllIsomorphisms*[N1, N2](g1: DiGraph[N1], g2: DiGraph[N2];
    nodeMatch: proc (a: N1; b: N2): bool = nil;
    edgeMatch: proc (a, b: EdgeAttr): bool = nil;
    nodeLabel: proc (n: N1): string = nil;
    nodeLabel2: proc (n: N2): string = nil;
    limit = -1): seq[Table[N1, N2]] =
  ## Directed version of ``vf2ppAllIsomorphisms`` with an optional ``limit``
  ## (VF2++, Jüttner & Madarasi, 2018).
  searchCollect(ipIso)

# ---------------------------------------------------------------------------
# Public API — induced subgraph isomorphism
# ---------------------------------------------------------------------------

proc isSubgraphIsomorphic*[N1, N2](g1: Graph[N1], g2: Graph[N2];
    nodeMatch: proc (a: N1; b: N2): bool = nil;
    edgeMatch: proc (a, b: EdgeAttr): bool = nil;
    nodeLabel: proc (n: N1): string = nil;
    nodeLabel2: proc (n: N2): string = nil): bool =
  ## Return true if ``g2`` is isomorphic to an *induced* subgraph of ``g1``
  ## (NetworkX ``GraphMatcher(g1, g2).subgraph_is_isomorphic()``): an
  ## injective map from ``g2`` into ``g1`` preserving both adjacency and
  ## non-adjacency. Uses the VF2++ order and cutting rules (Jüttner &
  ## Madarasi, 2018) with the VF2 subgraph rules (Cordella et al., IEEE
  ## TPAMI 2004). An empty ``g2`` is always contained. NP-complete;
  ## worst case exponential.
  searchExists(ipInduced)

proc isSubgraphIsomorphic*[N1, N2](g1: DiGraph[N1], g2: DiGraph[N2];
    nodeMatch: proc (a: N1; b: N2): bool = nil;
    edgeMatch: proc (a, b: EdgeAttr): bool = nil;
    nodeLabel: proc (n: N1): string = nil;
    nodeLabel2: proc (n: N2): string = nil): bool =
  ## Directed version of ``isSubgraphIsomorphic`` (VF2++, Jüttner &
  ## Madarasi, 2018; VF2, Cordella et al., 2004).
  searchExists(ipInduced)

iterator subgraphIsomorphisms*[N1, N2](g1: Graph[N1], g2: Graph[N2];
    nodeMatch: proc (a: N1; b: N2): bool = nil;
    edgeMatch: proc (a, b: EdgeAttr): bool = nil;
    nodeLabel: proc (n: N1): string = nil;
    nodeLabel2: proc (n: N2): string = nil): Table[N1, N2] =
  ## Yield every induced subgraph isomorphism as a mapping from matched
  ## ``g1`` nodes to ``g2`` nodes, each exactly once (an occurrence with
  ## automorphisms is yielded once per automorphism of ``g2``), like
  ## NetworkX ``subgraph_isomorphisms_iter``. VF2++ (Jüttner & Madarasi,
  ## 2018); worst case exponential.
  searchIter(ipInduced)

iterator subgraphIsomorphisms*[N1, N2](g1: DiGraph[N1], g2: DiGraph[N2];
    nodeMatch: proc (a: N1; b: N2): bool = nil;
    edgeMatch: proc (a, b: EdgeAttr): bool = nil;
    nodeLabel: proc (n: N1): string = nil;
    nodeLabel2: proc (n: N2): string = nil): Table[N1, N2] =
  ## Directed version of the ``subgraphIsomorphisms`` iterator (VF2++,
  ## Jüttner & Madarasi, 2018).
  searchIter(ipInduced)

proc subgraphIsomorphisms*[N1, N2](g1: Graph[N1], g2: Graph[N2];
    nodeMatch: proc (a: N1; b: N2): bool = nil;
    edgeMatch: proc (a, b: EdgeAttr): bool = nil;
    nodeLabel: proc (n: N1): string = nil;
    nodeLabel2: proc (n: N2): string = nil;
    limit = -1): seq[Table[N1, N2]] =
  ## Collect induced subgraph isomorphisms (``g1`` node -> ``g2`` node), at
  ## most ``limit`` when ``limit >= 0``. VF2++ (Jüttner & Madarasi, 2018).
  searchCollect(ipInduced)

proc subgraphIsomorphisms*[N1, N2](g1: DiGraph[N1], g2: DiGraph[N2];
    nodeMatch: proc (a: N1; b: N2): bool = nil;
    edgeMatch: proc (a, b: EdgeAttr): bool = nil;
    nodeLabel: proc (n: N1): string = nil;
    nodeLabel2: proc (n: N2): string = nil;
    limit = -1): seq[Table[N1, N2]] =
  ## Directed version of ``subgraphIsomorphisms`` with an optional ``limit``
  ## (VF2++, Jüttner & Madarasi, 2018).
  searchCollect(ipInduced)

# ---------------------------------------------------------------------------
# Public API — subgraph monomorphism
# ---------------------------------------------------------------------------

proc isSubgraphMonomorphic*[N1, N2](g1: Graph[N1], g2: Graph[N2];
    nodeMatch: proc (a: N1; b: N2): bool = nil;
    edgeMatch: proc (a, b: EdgeAttr): bool = nil;
    nodeLabel: proc (n: N1): string = nil;
    nodeLabel2: proc (n: N2): string = nil): bool =
  ## Return true if ``g2`` is isomorphic to a (not necessarily induced)
  ## subgraph of ``g1``: an injective map from ``g2`` into ``g1`` sending
  ## every edge of ``g2`` to an edge of ``g1`` (NetworkX
  ## ``GraphMatcher(g1, g2).subgraph_is_monomorphic()``). VF2++ order and
  ## monotone cutting rules (Jüttner & Madarasi, 2018; Cordella et al.,
  ## 2004). An empty ``g2`` is always contained. NP-complete; worst case
  ## exponential.
  searchExists(ipMono)

proc isSubgraphMonomorphic*[N1, N2](g1: DiGraph[N1], g2: DiGraph[N2];
    nodeMatch: proc (a: N1; b: N2): bool = nil;
    edgeMatch: proc (a, b: EdgeAttr): bool = nil;
    nodeLabel: proc (n: N1): string = nil;
    nodeLabel2: proc (n: N2): string = nil): bool =
  ## Directed version of ``isSubgraphMonomorphic`` (VF2++, Jüttner &
  ## Madarasi, 2018).
  searchExists(ipMono)

iterator subgraphMonomorphisms*[N1, N2](g1: Graph[N1], g2: Graph[N2];
    nodeMatch: proc (a: N1; b: N2): bool = nil;
    edgeMatch: proc (a, b: EdgeAttr): bool = nil;
    nodeLabel: proc (n: N1): string = nil;
    nodeLabel2: proc (n: N2): string = nil): Table[N1, N2] =
  ## Yield every subgraph monomorphism as a mapping from matched ``g1``
  ## nodes to ``g2`` nodes, each exactly once, like NetworkX
  ## ``subgraph_monomorphisms_iter`` (a copy of ``g2`` in ``g1`` is
  ## reported once per automorphism of ``g2``). VF2++ (Jüttner & Madarasi,
  ## 2018); worst case exponential.
  searchIter(ipMono)

iterator subgraphMonomorphisms*[N1, N2](g1: DiGraph[N1], g2: DiGraph[N2];
    nodeMatch: proc (a: N1; b: N2): bool = nil;
    edgeMatch: proc (a, b: EdgeAttr): bool = nil;
    nodeLabel: proc (n: N1): string = nil;
    nodeLabel2: proc (n: N2): string = nil): Table[N1, N2] =
  ## Directed version of the ``subgraphMonomorphisms`` iterator (VF2++,
  ## Jüttner & Madarasi, 2018).
  searchIter(ipMono)

proc subgraphMonomorphisms*[N1, N2](g1: Graph[N1], g2: Graph[N2];
    nodeMatch: proc (a: N1; b: N2): bool = nil;
    edgeMatch: proc (a, b: EdgeAttr): bool = nil;
    nodeLabel: proc (n: N1): string = nil;
    nodeLabel2: proc (n: N2): string = nil;
    limit = -1): seq[Table[N1, N2]] =
  ## Collect subgraph monomorphisms (``g1`` node -> ``g2`` node), at most
  ## ``limit`` when ``limit >= 0``. VF2++ (Jüttner & Madarasi, 2018).
  searchCollect(ipMono)

proc subgraphMonomorphisms*[N1, N2](g1: DiGraph[N1], g2: DiGraph[N2];
    nodeMatch: proc (a: N1; b: N2): bool = nil;
    edgeMatch: proc (a, b: EdgeAttr): bool = nil;
    nodeLabel: proc (n: N1): string = nil;
    nodeLabel2: proc (n: N2): string = nil;
    limit = -1): seq[Table[N1, N2]] =
  ## Directed version of ``subgraphMonomorphisms`` with an optional
  ## ``limit`` (VF2++, Jüttner & Madarasi, 2018).
  searchCollect(ipMono)

# ---------------------------------------------------------------------------
# Backwards-compatible API
# ---------------------------------------------------------------------------

proc isIsomorphic*[N, M](g1: Graph[N], g2: Graph[M]): bool =
  ## Test whether two graphs are isomorphic (structurally identical).
  ## Delegates to ``vf2ppIsIsomorphic`` (VF2++, Jüttner & Madarasi, Discrete
  ## Applied Mathematics 2018). Self-loops must match; empty graphs are
  ## isomorphic.
  vf2ppIsIsomorphic(g1, g2)

proc isIsomorphic*[N, M](g1: DiGraph[N], g2: DiGraph[M]): bool =
  ## Directed version of ``isIsomorphic``; delegates to ``vf2ppIsIsomorphic``.
  vf2ppIsIsomorphic(g1, g2)

proc graphIsomorphismMapping*[N, M](g1: Graph[N], g2: Graph[M]): Table[N, M] =
  ## Find an isomorphism mapping from ``g1`` to ``g2`` (``g1`` node ->
  ## ``g2`` node). Returns an empty table if the graphs are not isomorphic
  ## (and for two empty graphs); use ``vf2ppIsomorphism`` to tell these
  ## apart. Delegates to VF2++ (Jüttner & Madarasi, 2018).
  vf2ppIsomorphism(g1, g2).mapping

proc graphIsomorphismMapping*[N, M](g1: DiGraph[N], g2: DiGraph[M]): Table[N, M] =
  ## Directed version of ``graphIsomorphismMapping``; delegates to
  ## ``vf2ppIsomorphism``.
  vf2ppIsomorphism(g1, g2).mapping

proc couldBeIsomorphic*[N, M](g1: Graph[N], g2: Graph[M]): bool =
  ## Quick check: could these graphs be isomorphic?
  ## Compares node count, edge count and the sorted sequence of
  ## (degree, self-loop) pairs in O(n log n + m) — the VF2++ quick-rejection
  ## step. May give false positives, never false negatives.
  var nodes1: seq[N]
  var nodes2: seq[M]
  let a = buildIsoGraph(g1, nodes1, false)
  let b = buildIsoGraph(g2, nodes2, false)
  not quickReject(a, b, ipIso)

proc couldBeIsomorphic*[N, M](g1: DiGraph[N], g2: DiGraph[M]): bool =
  ## Directed version of ``couldBeIsomorphic`` (compares sorted
  ## (out-degree, in-degree, self-loop) triples).
  var nodes1: seq[N]
  var nodes2: seq[M]
  let a = buildIsoGraph(g1, nodes1, false)
  let b = buildIsoGraph(g2, nodes2, false)
  not quickReject(a, b, ipIso)
