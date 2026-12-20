## Maximum flow and minimum s-t cut algorithms.
##
## Every engine runs on one shared int-indexed residual network: nodes are
## mapped to ``0 ..< n``, arcs are stored in CSR order and every arc is
## paired with its reverse arc. An undirected edge, or a pair of
## antiparallel directed edges, becomes a single arc pair whose two arcs
## carry the two capacities, so reported flows are net flows.
##
## Capacity convention: the edge ``weight`` (default ``1.0``) is the
## capacity. Negative and NaN weights count as zero capacity, ``Inf`` is an
## unbounded capacity (``NimNetUnbounded`` is raised when an ``s``-``t``
## path of infinite capacity exists) and self-loops never carry flow.
## Residual capacities below ``1e-12`` times the largest finite capacity
## are treated as saturated, which keeps floating-point noise from creating
## spurious augmenting paths; integer capacities are handled exactly.
##
## Engines (see `FlowAlgorithm`):
## - Edmonds & Karp, "Theoretical improvements in algorithmic efficiency
##   for network flow problems", JACM 19(2), 1972.
## - Dinitz, "Algorithm for solution of a problem of maximum flow in
##   networks with power estimation", Soviet Math. Doklady 11, 1970.
## - Goldberg & Tarjan, "A new approach to the maximum-flow problem",
##   JACM 35(4), 1988, with the highest-label, gap and global-relabeling
##   heuristics of Cherkassky & Goldberg, "On implementing the push-relabel
##   method for the maximum flow problem", Algorithmica 19(4), 1997.
## - Boykov & Kolmogorov, "An experimental comparison of min-cut/max-flow
##   algorithms for energy minimization in vision", IEEE TPAMI 26(9), 2004.

import std/[tables, sets, deques]
import ../types
import ../graph
import ../digraph

type
  FlowAlgorithm* = enum
    ## Maximum-flow engine selector for `maximumFlow`, `maximumFlowValue`,
    ## `minimumCut` and `gomoryHuTree`.
    faEdmondsKarp       ## BFS shortest augmenting paths, O(V E^2).
    faDinitz            ## Blocking flows on BFS level graphs, O(V^2 E).
    faPreflowPush       ## Highest-label push-relabel, O(V^2 sqrt(E)).
    faBoykovKolmogorov  ## Bidirectional search trees reused across augmentations.

  FlowNet = object
    ## Int-indexed residual network shared by every engine.
    n: int
    first: seq[int]        ## arcs of node u are first[u] ..< first[u + 1]
    head: seq[int32]       ## arc target
    rev: seq[int32]        ## paired reverse arc
    cap: seq[float]        ## initial residual capacity (Inf replaced by a bound)
    res: seq[float]        ## current residual capacity
    infinite: seq[bool]    ## arcs with infinite capacity (empty when none)
    eps: float             ## residual capacities <= eps count as saturated

  FlowPairs = object
    ## Arc pairs extracted from a graph before CSR construction.
    tail, head: seq[int]
    capF, capR: seq[float] ## sanitized forward/reverse capacities (Inf kept)
    revReal: seq[bool]     ## whether the reverse arc is an edge of the graph
    selfLoops: seq[int]

  FlowProblem[N] = object
    nodes: seq[N]
    pairs: FlowPairs
    fwd: seq[int]          ## CSR index of the forward arc of every pair
    net: FlowNet
    s, t: int

  PushRelabelState = object
    h, cur: seq[int]
    excess: seq[float]
    activeHead, activeNext: seq[int]
    allHead, allNext, allPrev: seq[int]
    queue: seq[int]
    maxActive, maxAll: int

# =============================================================================
# Residual network construction
# =============================================================================

func sanitizeCapacity(c: float): float {.inline.} =
  if c > 0.0: c else: 0.0

proc addPair(fp: var FlowPairs, u, v: int, capF, capR: float, revReal: bool) =
  fp.tail.add(u)
  fp.head.add(v)
  fp.capF.add(capF)
  fp.capR.add(capR)
  fp.revReal.add(revReal)

proc buildFlowNet(n: int, fp: FlowPairs, fwd: var seq[int]): FlowNet =
  let p = fp.tail.len
  result.n = n
  result.first = newSeq[int](n + 1)
  for i in 0 ..< p:
    inc result.first[fp.tail[i] + 1]
    inc result.first[fp.head[i] + 1]
  for u in 0 ..< n:
    result.first[u + 1] += result.first[u]
  var pos = newSeq[int](n)
  for u in 0 ..< n:
    pos[u] = result.first[u]
  let m = 2 * p
  result.head = newSeq[int32](m)
  result.rev = newSeq[int32](m)
  result.cap = newSeq[float](m)
  fwd = newSeq[int](p)
  var maxFinite = 0.0
  var sumFinite = 0.0
  var hasInf = false
  for i in 0 ..< p:
    let u = fp.tail[i]
    let v = fp.head[i]
    let a = pos[u]
    inc pos[u]
    let b = pos[v]
    inc pos[v]
    result.head[a] = int32(v)
    result.head[b] = int32(u)
    result.rev[a] = int32(b)
    result.rev[b] = int32(a)
    result.cap[a] = fp.capF[i]
    result.cap[b] = fp.capR[i]
    fwd[i] = a
    for c in [fp.capF[i], fp.capR[i]]:
      if c == Inf:
        hasInf = true
      else:
        sumFinite += c
        if c > maxFinite: maxFinite = c
  if hasInf:
    # A finite stand-in larger than every finite cut keeps the arithmetic
    # finite once unbounded s-t paths have been ruled out.
    let big = if sumFinite > 0.0: 3.0 * sumFinite else: 1.0
    result.infinite = newSeq[bool](m)
    for a in 0 ..< m:
      if result.cap[a] == Inf:
        result.infinite[a] = true
        result.cap[a] = big
  result.eps = maxFinite * 1e-12
  result.res = result.cap

proc resetFlowNet(net: var FlowNet) =
  for a in 0 ..< net.res.len:
    net.res[a] = net.cap[a]

proc checkUnbounded(net: FlowNet, s, t: int) =
  if net.infinite.len == 0: return
  var seen = newSeq[bool](net.n)
  var stack = @[s]
  seen[s] = true
  while stack.len > 0:
    let u = stack.pop()
    for a in net.first[u] ..< net.first[u + 1]:
      if net.infinite[a]:
        let v = int(net.head[a])
        if not seen[v]:
          if v == t:
            raise newException(NimNetUnbounded,
              "Infinite capacity path, flow unbounded above.")
          seen[v] = true
          stack.add(v)

proc residualReach(net: FlowNet, root: int, forward: bool): seq[bool] =
  ## ``forward``: nodes reachable from ``root`` in the residual network;
  ## otherwise nodes that can reach ``root``.
  result = newSeq[bool](net.n)
  result[root] = true
  var queue = newSeq[int](net.n)
  queue[0] = root
  var qh = 0
  var qt = 1
  while qh < qt:
    let u = queue[qh]
    inc qh
    for a in net.first[u] ..< net.first[u + 1]:
      let v = int(net.head[a])
      if not result[v]:
        let r = if forward: net.res[a] else: net.res[net.rev[a]]
        if r > net.eps:
          result[v] = true
          queue[qt] = v
          inc qt

# =============================================================================
# Edmonds-Karp
# =============================================================================

proc edmondsKarpEngine(net: var FlowNet, s, t: int): float =
  let n = net.n
  let eps = net.eps
  var predArc = newSeq[int](n)
  var mark = newSeq[int](n)
  var queue = newSeq[int](n)
  var stamp = 0
  while true:
    inc stamp
    mark[s] = stamp
    queue[0] = s
    var qh = 0
    var qt = 1
    var found = false
    while qh < qt and not found:
      let u = queue[qh]
      inc qh
      for a in net.first[u] ..< net.first[u + 1]:
        if net.res[a] > eps:
          let v = int(net.head[a])
          if mark[v] != stamp:
            mark[v] = stamp
            predArc[v] = a
            if v == t:
              found = true
              break
            queue[qt] = v
            inc qt
    if not found: break
    var b = Inf
    var v = t
    while v != s:
      let a = predArc[v]
      if net.res[a] < b: b = net.res[a]
      v = int(net.head[net.rev[a]])
    v = t
    while v != s:
      let a = predArc[v]
      net.res[a] -= b
      net.res[net.rev[a]] += b
      v = int(net.head[net.rev[a]])
    result += b

# =============================================================================
# Dinitz
# =============================================================================

proc dinitzEngine(net: var FlowNet, s, t: int): float =
  let n = net.n
  let eps = net.eps
  var level = newSeq[int](n)
  var it = newSeq[int](n)
  var queue = newSeq[int](n)
  var path = newSeq[int](n)
  while true:
    for i in 0 ..< n: level[i] = -1
    level[s] = 0
    queue[0] = s
    var qh = 0
    var qt = 1
    while qh < qt:
      let u = queue[qh]
      inc qh
      if level[t] >= 0 and level[u] >= level[t]: break
      let next = level[u] + 1
      for a in net.first[u] ..< net.first[u + 1]:
        let v = int(net.head[a])
        if level[v] < 0 and net.res[a] > eps:
          level[v] = next
          queue[qt] = v
          inc qt
    let lt = level[t]
    if lt < 0: break
    for i in 0 ..< n: it[i] = net.first[i]
    # Iterative blocking-flow DFS with current-arc pointers.
    var depth = 0
    var u = s
    while true:
      if u == t:
        var b = Inf
        for k in 0 ..< depth:
          let r = net.res[path[k]]
          if r < b: b = r
        var firstSaturated = -1
        for k in 0 ..< depth:
          let a = path[k]
          net.res[a] -= b
          net.res[net.rev[a]] += b
          if firstSaturated < 0 and net.res[a] <= eps: firstSaturated = k
        result += b
        depth = firstSaturated
        u = if depth == 0: s else: int(net.head[path[depth - 1]])
        continue
      let want = level[u] + 1
      let aEnd = net.first[u + 1]
      var a = it[u]
      while a < aEnd:
        if net.res[a] > eps:
          let v = int(net.head[a])
          if level[v] == want and (want < lt or v == t): break
        inc a
      it[u] = a
      if a < aEnd:
        path[depth] = a
        inc depth
        u = int(net.head[a])
      else:
        if depth == 0: break
        level[u] = -1
        dec depth
        u = if depth == 0: s else: int(net.head[path[depth - 1]])
        inc it[u]

# =============================================================================
# Highest-label push-relabel
# =============================================================================

proc prAddActive(st: var PushRelabelState, v: int) {.inline.} =
  let hv = st.h[v]
  st.activeNext[v] = st.activeHead[hv]
  st.activeHead[hv] = v
  if hv > st.maxActive: st.maxActive = hv

proc prAddAll(st: var PushRelabelState, v: int) {.inline.} =
  let hv = st.h[v]
  let old = st.allHead[hv]
  st.allNext[v] = old
  st.allPrev[v] = -1
  if old >= 0: st.allPrev[old] = v
  st.allHead[hv] = v
  if hv > st.maxAll: st.maxAll = hv

proc prRemoveAll(st: var PushRelabelState, v: int) {.inline.} =
  let p = st.allPrev[v]
  let q = st.allNext[v]
  if p >= 0: st.allNext[p] = q
  else: st.allHead[st.h[v]] = q
  if q >= 0: st.allPrev[q] = p

proc prGlobalRelabel(st: var PushRelabelState, net: FlowNet, s, t: int) =
  ## Exact distance-to-sink labels by reverse BFS; unreached nodes are dead.
  let n = net.n
  for v in 0 ..< n:
    st.h[v] = n
    st.activeHead[v] = -1
    st.allHead[v] = -1
  st.maxActive = -1
  st.maxAll = -1
  st.h[t] = 0
  st.queue[0] = t
  var qh = 0
  var qt = 1
  while qh < qt:
    let u = st.queue[qh]
    inc qh
    let next = st.h[u] + 1
    for a in net.first[u] ..< net.first[u + 1]:
      let v = int(net.head[a])
      if st.h[v] == n and v != s and net.res[net.rev[a]] > net.eps:
        st.h[v] = next
        st.cur[v] = net.first[v]
        st.queue[qt] = v
        inc qt
        st.prAddAll(v)
        if st.excess[v] > net.eps: st.prAddActive(v)

proc prReturnExcess(st: var PushRelabelState, net: var FlowNet, s, t: int) =
  ## Second phase: turn the maximum preflow into a flow by pushing the
  ## excess of nodes that cannot reach the sink back to the source.
  let n = net.n
  let eps = net.eps
  var pending = false
  for v in 0 ..< n:
    if v != s and v != t and st.excess[v] > eps:
      pending = true
      break
  if not pending: return
  let top = 2 * n
  for v in 0 ..< n: st.h[v] = top
  st.h[s] = 0
  st.queue[0] = s
  var qh = 0
  var qt = 1
  while qh < qt:
    let u = st.queue[qh]
    inc qh
    for a in net.first[u] ..< net.first[u + 1]:
      let v = int(net.head[a])
      if st.h[v] == top and v != t and net.res[net.rev[a]] > eps:
        st.h[v] = st.h[u] + 1
        st.queue[qt] = v
        inc qt
  var bucket = newSeq[int](top)
  for k in 0 ..< top: bucket[k] = -1
  st.maxActive = -1
  for v in 0 ..< n:
    st.cur[v] = net.first[v]
    if v != s and v != t and st.excess[v] > eps and st.h[v] < top:
      st.activeNext[v] = bucket[st.h[v]]
      bucket[st.h[v]] = v
      if st.h[v] > st.maxActive: st.maxActive = st.h[v]
  while st.maxActive >= 0:
    let v = bucket[st.maxActive]
    if v < 0:
      dec st.maxActive
      continue
    bucket[st.maxActive] = st.activeNext[v]
    let aBeg = net.first[v]
    let aEnd = net.first[v + 1]
    var a = st.cur[v]
    while true:
      let target = st.h[v] - 1
      while a < aEnd:
        if net.res[a] > eps:
          let w = int(net.head[a])
          if w != t and st.h[w] == target:
            let d = min(st.excess[v], net.res[a])
            net.res[a] -= d
            net.res[net.rev[a]] += d
            if w != s and st.excess[w] <= eps:
              st.activeNext[w] = bucket[target]
              bucket[target] = w
              if target > st.maxActive: st.maxActive = target
            st.excess[w] += d
            st.excess[v] -= d
            if st.excess[v] <= eps: break
        inc a
      if st.excess[v] <= eps:
        st.cur[v] = a
        break
      var newH = top
      var minArc = aEnd
      for b in aBeg ..< aEnd:
        if net.res[b] > eps:
          let w = int(net.head[b])
          if w != t and st.h[w] + 1 < newH:
            newH = st.h[w] + 1
            minArc = b
      if newH >= top: break  # only reachable through rounding noise
      st.h[v] = newH
      a = minArc

proc preflowPushEngine(net: var FlowNet, s, t: int, valueOnly: bool): float =
  let n = net.n
  let eps = net.eps
  var st = PushRelabelState(
    h: newSeq[int](n), cur: newSeq[int](n), excess: newSeq[float](n),
    activeHead: newSeq[int](n), activeNext: newSeq[int](n),
    allHead: newSeq[int](n), allNext: newSeq[int](n), allPrev: newSeq[int](n),
    queue: newSeq[int](n))
  for a in net.first[s] ..< net.first[s + 1]:
    let c = net.res[a]
    if c > 0.0:
      let v = int(net.head[a])
      net.res[a] = 0.0
      net.res[net.rev[a]] += c
      st.excess[v] += c
      st.excess[s] -= c
  st.prGlobalRelabel(net, s, t)
  let threshold = 12 * n + 2 * net.head.len
  var work = 0
  while st.maxActive >= 0:
    let v = st.activeHead[st.maxActive]
    if v < 0:
      dec st.maxActive
      continue
    st.activeHead[st.maxActive] = st.activeNext[v]
    let aBeg = net.first[v]
    let aEnd = net.first[v + 1]
    var a = st.cur[v]
    while true:
      let target = st.h[v] - 1
      while a < aEnd:
        if net.res[a] > eps:
          let w = int(net.head[a])
          if st.h[w] == target:
            let d = min(st.excess[v], net.res[a])
            net.res[a] -= d
            net.res[net.rev[a]] += d
            if w != t and st.excess[w] <= eps: st.prAddActive(w)
            st.excess[w] += d
            st.excess[v] -= d
            if st.excess[v] <= eps: break
        inc a
      if st.excess[v] <= eps:
        st.cur[v] = a
        break
      work += 12 + (aEnd - aBeg)
      let oldH = st.h[v]
      if st.allHead[oldH] == v and st.allNext[v] < 0:
        # Gap heuristic: nothing remains at height oldH, so every node at
        # or above it is cut off from the sink.
        for k in oldH .. st.maxAll:
          var u = st.allHead[k]
          while u >= 0:
            st.h[u] = n
            u = st.allNext[u]
          st.allHead[k] = -1
          st.activeHead[k] = -1
        st.maxAll = oldH - 1
        st.maxActive = oldH - 1
        break
      st.prRemoveAll(v)
      var newH = n
      var minArc = aEnd
      for b in aBeg ..< aEnd:
        if net.res[b] > eps:
          let hw = st.h[int(net.head[b])] + 1
          if hw < newH:
            newH = hw
            minArc = b
      if newH >= n:
        st.h[v] = n
        break
      st.h[v] = newH
      st.prAddAll(v)
      a = minArc
    if work > threshold:
      st.prGlobalRelabel(net, s, t)
      work = 0
  result = st.excess[t]
  if not valueOnly:
    st.prReturnExcess(net, s, t)

# =============================================================================
# Boykov-Kolmogorov
# =============================================================================

proc boykovKolmogorovEngine(net: var FlowNet, s, t: int): float =
  const
    Free = -1
    Orphan = -2
    Terminal = -3
  let n = net.n
  let eps = net.eps
  # parent[v] is the arc from v to its tree parent (or a marker above).
  var parent = newSeq[int](n)
  var inSink = newSeq[bool](n)
  var ts = newSeq[int](n)
  var dist = newSeq[int](n)
  var queued = newSeq[bool](n)
  var active = initDeque[int]()
  var orphans = initDeque[int]()
  for v in 0 ..< n: parent[v] = Free
  parent[s] = Terminal
  parent[t] = Terminal
  inSink[t] = true
  active.addLast(s)
  queued[s] = true
  active.addLast(t)
  queued[t] = true
  var time = 0
  var current = -1

  template activate(v: int) =
    if not queued[v]:
      queued[v] = true
      active.addLast(v)

  while true:
    var i = current
    if i >= 0 and parent[i] == Free: i = -1
    if i < 0:
      while active.len > 0:
        let x = active.popFirst()
        queued[x] = false
        if parent[x] != Free:
          i = x
          break
      if i < 0: break
    # Growth stage.
    var meet = -1
    if not inSink[i]:
      for a in net.first[i] ..< net.first[i + 1]:
        if net.res[a] > eps:
          let j = int(net.head[a])
          if parent[j] == Free:
            inSink[j] = false
            parent[j] = int(net.rev[a])
            ts[j] = ts[i]
            dist[j] = dist[i] + 1
            activate(j)
          elif inSink[j]:
            meet = a
            break
          elif ts[j] <= ts[i] and dist[j] > dist[i]:
            parent[j] = int(net.rev[a])
            ts[j] = ts[i]
            dist[j] = dist[i] + 1
    else:
      for a in net.first[i] ..< net.first[i + 1]:
        let ra = int(net.rev[a])
        if net.res[ra] > eps:
          let j = int(net.head[a])
          if parent[j] == Free:
            inSink[j] = true
            parent[j] = ra
            ts[j] = ts[i]
            dist[j] = dist[i] + 1
            activate(j)
          elif not inSink[j]:
            meet = ra
            break
          elif ts[j] <= ts[i] and dist[j] > dist[i]:
            parent[j] = ra
            ts[j] = ts[i]
            dist[j] = dist[i] + 1
    inc time
    if meet < 0:
      current = -1
      continue
    current = i
    # Augmentation stage.
    let tailNode = int(net.head[net.rev[meet]])
    let headNode = int(net.head[meet])
    var b = net.res[meet]
    var v = tailNode
    while parent[v] != Terminal:
      let pa = parent[v]
      let r = net.res[net.rev[pa]]
      if r < b: b = r
      v = int(net.head[pa])
    v = headNode
    while parent[v] != Terminal:
      let pa = parent[v]
      let r = net.res[pa]
      if r < b: b = r
      v = int(net.head[pa])
    net.res[meet] -= b
    net.res[net.rev[meet]] += b
    v = tailNode
    while parent[v] != Terminal:
      let pa = parent[v]
      let up = int(net.head[pa])
      net.res[pa] += b
      net.res[net.rev[pa]] -= b
      if net.res[net.rev[pa]] <= eps:
        parent[v] = Orphan
        orphans.addFirst(v)
      v = up
    v = headNode
    while parent[v] != Terminal:
      let pa = parent[v]
      let up = int(net.head[pa])
      net.res[net.rev[pa]] += b
      net.res[pa] -= b
      if net.res[pa] <= eps:
        parent[v] = Orphan
        orphans.addFirst(v)
      v = up
    result += b
    # Adoption stage.
    while orphans.len > 0:
      let o = orphans.popFirst()
      let sinkSide = inSink[o]
      var best = -1
      var dmin = high(int)
      for a0 in net.first[o] ..< net.first[o + 1]:
        let r = if sinkSide: net.res[a0] else: net.res[net.rev[a0]]
        if r > eps:
          let j = int(net.head[a0])
          if inSink[j] == sinkSide and parent[j] != Free:
            # Check that j still originates from the terminal.
            var d = 0
            var x = j
            while true:
              if ts[x] == time:
                d += dist[x]
                break
              let pa = parent[x]
              if pa == Terminal:
                ts[x] = time
                dist[x] = 0
                break
              if pa == Orphan:
                d = high(int)
                break
              inc d
              x = int(net.head[pa])
            if d < high(int):
              if d < dmin:
                best = a0
                dmin = d
              x = j
              while ts[x] != time:
                ts[x] = time
                dist[x] = d
                dec d
                x = int(net.head[parent[x]])
      if best >= 0:
        parent[o] = best
        ts[o] = time
        dist[o] = dmin + 1
      else:
        for a0 in net.first[o] ..< net.first[o + 1]:
          let j = int(net.head[a0])
          if inSink[j] == sinkSide and parent[j] != Free:
            let r = if sinkSide: net.res[a0] else: net.res[net.rev[a0]]
            if r > eps: activate(j)
            let pa = parent[j]
            if pa >= 0 and int(net.head[pa]) == o:
              parent[j] = Orphan
              orphans.addLast(j)
        parent[o] = Free

proc solveFlowNet(net: var FlowNet, s, t: int, algorithm: FlowAlgorithm,
                  valueOnly: bool): float =
  checkUnbounded(net, s, t)
  case algorithm
  of faEdmondsKarp: edmondsKarpEngine(net, s, t)
  of faDinitz: dinitzEngine(net, s, t)
  of faPreflowPush: preflowPushEngine(net, s, t, valueOnly)
  of faBoykovKolmogorov: boykovKolmogorovEngine(net, s, t)

# =============================================================================
# Graph adapters
# =============================================================================

proc flowNodeIndex[N](nodes: seq[N]): Table[N, int] =
  result = initTable[N, int](nodes.len)
  for i in 0 ..< nodes.len:
    result[nodes[i]] = i

proc flowPairsOf[N](g: DiGraph[N], idx: Table[N, int]): FlowPairs =
  for u in g.adj.keys:
    let ui = idx[u]
    for v, attr in g.adj[u].pairs:
      if u == v:
        result.selfLoops.add(ui)
      else:
        let vi = idx[v]
        if g.adj[v].hasKey(u):
          if ui < vi:
            result.addPair(ui, vi, sanitizeCapacity(attr.weight),
                           sanitizeCapacity(g.adj[v][u].weight), true)
        else:
          result.addPair(ui, vi, sanitizeCapacity(attr.weight), 0.0, false)

proc flowPairsOf[N](g: Graph[N], idx: Table[N, int]): FlowPairs =
  for u in g.adj.keys:
    let ui = idx[u]
    for v, attr in g.adj[u].pairs:
      let vi = idx[v]
      if ui == vi:
        result.selfLoops.add(ui)
      elif ui < vi:
        let c = sanitizeCapacity(attr.weight)
        result.addPair(ui, vi, c, c, true)

proc initFlowProblem[N](g: DiGraph[N] | Graph[N], source, sink: N): FlowProblem[N] =
  if not g.hasNode(source):
    raise newException(NodeNotFound, "Source node not found")
  if not g.hasNode(sink):
    raise newException(NodeNotFound, "Sink node not found")
  if source == sink:
    raise newException(NimNetError, "source and sink are the same node")
  result.nodes = g.nodeSeq()
  let idx = flowNodeIndex(result.nodes)
  result.pairs = flowPairsOf(g, idx)
  result.net = buildFlowNet(result.nodes.len, result.pairs, result.fwd)
  result.s = idx[source]
  result.t = idx[sink]

proc flowDictOf[N](p: FlowProblem[N]): Table[N, Table[N, float]] =
  result = initTable[N, Table[N, float]](p.nodes.len)
  for v in p.nodes:
    result[v] = initTable[N, float]()
  for i in 0 ..< p.pairs.tail.len:
    let a = p.fwd[i]
    let f = p.net.cap[a] - p.net.res[a]
    let u = p.nodes[p.pairs.tail[i]]
    let v = p.nodes[p.pairs.head[i]]
    result[u][v] = clamp(f, 0.0, p.pairs.capF[i])
    if p.pairs.revReal[i]:
      result[v][u] = clamp(-f, 0.0, p.pairs.capR[i])
  for u in p.pairs.selfLoops:
    result[p.nodes[u]][p.nodes[u]] = 0.0

# =============================================================================
# Public API
# =============================================================================

proc maximumFlow*[N](g: DiGraph[N] | Graph[N], source, sink: N,
                     algorithm: FlowAlgorithm = faPreflowPush):
                     (float, Table[N, Table[N, float]]) =
  ## Maximum ``source``-``sink`` flow. Returns ``(flowValue, flowDict)``
  ## where ``flowDict[u][v]`` is the non-negative flow on edge ``(u, v)``;
  ## every node is a key and every edge has an entry (zero when unused).
  ## The flow satisfies capacity and conservation constraints. For an
  ## undirected `Graph` each edge has its weight as capacity in both
  ## directions and both ``flowDict[u][v]`` and ``flowDict[v][u]`` are
  ## present (at most one is positive); antiparallel directed arcs likewise
  ## carry net flow only.
  ##
  ## ``algorithm`` selects the engine (see `FlowAlgorithm`); the default
  ## highest-label push-relabel (Goldberg & Tarjan, JACM 1988; Cherkassky &
  ## Goldberg, Algorithmica 1997) runs in O(V^2 sqrt(E)) time.
  ## Raises `NodeNotFound` for a missing terminal, `NimNetError` when
  ## ``source == sink`` and `NimNetUnbounded` for an infinite-capacity path.
  ##
  ## .. code-block:: nim
  ##   var g = newDiGraph[int]()
  ##   g.addWeightedEdge(1, 2, 3.0)
  ##   g.addWeightedEdge(2, 3, 2.0)
  ##   g.addWeightedEdge(1, 3, 1.0)
  ##   let (value, flow) = maximumFlow(g, 1, 3)   # value == 3.0
  var p = initFlowProblem(g, source, sink)
  let value = solveFlowNet(p.net, p.s, p.t, algorithm, valueOnly = false)
  (value, flowDictOf(p))

proc maximumFlowValue*[N](g: DiGraph[N] | Graph[N], source, sink: N,
                          algorithm: FlowAlgorithm = faPreflowPush): float =
  ## Value of a maximum ``source``-``sink`` flow (see `maximumFlow` for the
  ## capacity convention and exceptions). With `faPreflowPush` only the
  ## first push-relabel phase runs, so no flow decomposition is paid for.
  var p = initFlowProblem(g, source, sink)
  solveFlowNet(p.net, p.s, p.t, algorithm, valueOnly = true)

proc minimumCutValue*[N](g: DiGraph[N] | Graph[N], source, sink: N,
                         algorithm: FlowAlgorithm = faPreflowPush): float =
  ## Capacity of a minimum ``source``-``sink`` cut, equal to the maximum flow
  ## value by the max-flow min-cut theorem (Ford & Fulkerson, Canadian J.
  ## Math. 8, 1956). Same complexity and exceptions as `maximumFlowValue`.
  maximumFlowValue(g, source, sink, algorithm)

proc minimumCut*[N](g: DiGraph[N] | Graph[N], source, sink: N,
                    algorithm: FlowAlgorithm = faPreflowPush):
                    (float, HashSet[N], HashSet[N]) =
  ## Minimum ``source``-``sink`` cut as ``(cutValue, sourceSide, sinkSide)``.
  ## ``sourceSide`` is the set of nodes reachable from ``source`` in the
  ## residual network of a maximum flow, i.e. the unique inclusion-minimal
  ## source side, so the partition does not depend on ``algorithm``.
  ## Complexity: one maximum flow plus O(V + E). Exceptions as `maximumFlow`.
  var p = initFlowProblem(g, source, sink)
  let value = solveFlowNet(p.net, p.s, p.t, algorithm, valueOnly = false)
  let reach = residualReach(p.net, p.s, forward = true)
  var sourceSet = initHashSet[N]()
  var sinkSet = initHashSet[N]()
  for i in 0 ..< p.nodes.len:
    if reach[i]: sourceSet.incl(p.nodes[i])
    else: sinkSet.incl(p.nodes[i])
  (value, sourceSet, sinkSet)

proc edmondsKarp*[N](g: DiGraph[N] | Graph[N], source, sink: N):
                     (float, Table[N, Table[N, float]]) =
  ## Maximum flow with the Edmonds-Karp shortest-augmenting-path algorithm
  ## (Edmonds & Karp, "Theoretical improvements in algorithmic efficiency
  ## for network flow problems", JACM 19(2), 1972) in O(V E^2) time.
  ## Returns ``(flowValue, flowDict)`` exactly like `maximumFlow`.
  maximumFlow(g, source, sink, faEdmondsKarp)

proc preflowPush*[N](g: DiGraph[N] | Graph[N], source, sink: N):
                     (float, Table[N, Table[N, float]]) =
  ## Maximum flow with highest-label push-relabel using the gap and global
  ## relabeling heuristics (Goldberg & Tarjan, "A new approach to the
  ## maximum-flow problem", JACM 35(4), 1988; Cherkassky & Goldberg,
  ## Algorithmica 19(4), 1997) in O(V^2 sqrt(E)) time. Returns
  ## ``(flowValue, flowDict)`` exactly like `maximumFlow`.
  maximumFlow(g, source, sink, faPreflowPush)

proc boykovKolmogorov*[N](g: DiGraph[N] | Graph[N], source, sink: N):
                          (float, Table[N, Table[N, float]]) =
  ## Maximum flow with the Boykov-Kolmogorov search-tree algorithm (Boykov &
  ## Kolmogorov, "An experimental comparison of min-cut/max-flow algorithms
  ## for energy minimization in vision", IEEE TPAMI 26(9), 2004). Very fast
  ## on grid-like graphs; ``O(V^2 E C)`` worst case for integer capacities
  ## with minimum cut capacity ``C``. Returns ``(flowValue, flowDict)`` exactly
  ## like `maximumFlow`.
  maximumFlow(g, source, sink, faBoykovKolmogorov)
