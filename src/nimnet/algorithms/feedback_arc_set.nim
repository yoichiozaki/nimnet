## Feedback arc sets of directed graphs
##
## A *feedback arc set* (FAS) of a directed graph is a set of arcs whose
## removal makes the graph acyclic. Finding a minimum FAS is NP-hard; this
## module offers the linear-time greedy heuristic of Eades, Lin & Smyth and an
## exact exponential-time dynamic program for small strongly connected
## components.
##
## Self-loops are cycles of length one, so every self-loop belongs to every
## feedback arc set; all procedures include them in their result.

import std/[tables, heapqueue, math]
import ../digraph

type
  FasArcs = object
    ## Index-based arc lists of a digraph without self-loops (CSR).
    n: int
    outStart, outNbr: seq[int]
    outW: seq[float]
    inStart, inNbr: seq[int]
    inW: seq[float]

proc buildFasArcs[N](g: DiGraph[N], nodes: seq[N], idx: Table[N, int],
                     weighted: bool): FasArcs =
  let n = nodes.len
  result.n = n
  result.outStart = newSeq[int](n + 1)
  result.inStart = newSeq[int](n + 1)
  var tails, heads: seq[int]
  var ws: seq[float]
  for i, u in nodes:
    for v, attr in g.adj[u].pairs:
      if v == u: continue
      var w = 1.0
      if weighted:
        w = attr.weight
        if classify(w) in {fcNan, fcInf, fcNegInf} or w < 0.0:
          raise newException(ValueError,
            "feedback arc set weights must be finite and non-negative")
      tails.add(i)
      heads.add(idx[v])
      ws.add(w)
  let m = tails.len
  for e in 0 ..< m:
    inc result.outStart[tails[e] + 1]
    inc result.inStart[heads[e] + 1]
  for i in 0 ..< n:
    result.outStart[i + 1] += result.outStart[i]
    result.inStart[i + 1] += result.inStart[i]
  result.outNbr = newSeq[int](m)
  result.outW = newSeq[float](m)
  result.inNbr = newSeq[int](m)
  result.inW = newSeq[float](m)
  var op = result.outStart[0 ..< n]
  var ip = result.inStart[0 ..< n]
  for e in 0 ..< m:
    let a = tails[e]
    let b = heads[e]
    result.outNbr[op[a]] = b
    result.outW[op[a]] = ws[e]
    inc op[a]
    result.inNbr[ip[b]] = a
    result.inW[ip[b]] = ws[e]
    inc ip[b]

proc eadesLinSmythOrder(a: FasArcs, weighted: bool): seq[int] =
  ## Vertex sequence s1 s2 of the Eades–Lin–Smyth heuristic. Returns the
  ## position of every vertex in the sequence.
  let n = a.n
  var indeg = newSeq[int](n)
  var outdeg = newSeq[int](n)
  var delta = newSeq[float](n)          # weighted out - in
  for v in 0 ..< n:
    outdeg[v] = a.outStart[v + 1] - a.outStart[v]
    indeg[v] = a.inStart[v + 1] - a.inStart[v]
    for k in a.outStart[v] ..< a.outStart[v + 1]: delta[v] += a.outW[k]
    for k in a.inStart[v] ..< a.inStart[v + 1]: delta[v] -= a.inW[k]
  var removed = newSeq[bool](n)
  var sinks, sources: seq[int]
  # Unweighted: bucket stacks indexed by outdeg - indeg + n - 1 (lazy
  # deletion: an entry is valid only if the vertex is still in that bucket).
  var buckets: seq[seq[int]]
  var maxBucket = -1
  # Weighted: max-heap on delta via (-delta, vertex, stamp) entries.
  var heap = initHeapQueue[(float, int, int)]()
  var stamp = newSeq[int](n)

  proc classifyVertex(v: int) =
    if outdeg[v] == 0:
      sinks.add(v)
    elif indeg[v] == 0:
      sources.add(v)
    elif weighted:
      inc stamp[v]
      heap.push((-delta[v], v, stamp[v]))
    else:
      let b = outdeg[v] - indeg[v] + n - 1
      buckets[b].add(v)
      if b > maxBucket: maxBucket = b

  if not weighted:
    buckets = newSeq[seq[int]](max(1, 2 * n - 1))
  for v in countdown(n - 1, 0):
    classifyVertex(v)

  var s1 = newSeqOfCap[int](n)
  var s2 = newSeqOfCap[int](n)
  var remaining = n

  proc removeVertex(v: int) =
    removed[v] = true
    dec remaining
    for k in a.outStart[v] ..< a.outStart[v + 1]:
      let w = a.outNbr[k]
      if not removed[w]:
        dec indeg[w]
        delta[w] += a.outW[k]
        classifyVertex(w)
    for k in a.inStart[v] ..< a.inStart[v + 1]:
      let w = a.inNbr[k]
      if not removed[w]:
        dec outdeg[w]
        delta[w] -= a.inW[k]
        classifyVertex(w)

  while remaining > 0:
    while sinks.len > 0:
      let u = sinks.pop()
      if removed[u] or outdeg[u] != 0: continue
      removeVertex(u)
      s2.add(u)
    while sources.len > 0:
      let u = sources.pop()
      if removed[u] or indeg[u] != 0 or outdeg[u] == 0: continue
      removeVertex(u)
      s1.add(u)
    if remaining == 0: break
    var u = -1
    if weighted:
      while heap.len > 0:
        let (_, v, st) = heap.pop()
        if not removed[v] and st == stamp[v] and indeg[v] > 0 and outdeg[v] > 0:
          u = v
          break
    else:
      while u < 0 and maxBucket >= 0:
        if buckets[maxBucket].len == 0:
          dec maxBucket
          continue
        let v = buckets[maxBucket].pop()
        if not removed[v] and indeg[v] > 0 and outdeg[v] > 0 and
            outdeg[v] - indeg[v] + n - 1 == maxBucket:
          u = v
    if u < 0: break   # unreachable: every remaining vertex is in a bucket
    removeVertex(u)
    s1.add(u)
  result = newSeq[int](n)
  var p = 0
  for v in s1:
    result[v] = p
    inc p
  for i in countdown(s2.high, 0):
    result[s2[i]] = p
    inc p

proc greedyFeedbackArcSet*[N](g: DiGraph[N], weighted = false): seq[(N, N)] =
  ## Feedback arc set computed by the Eades–Lin–Smyth greedy heuristic.
  ##
  ## Builds a vertex sequence by repeatedly moving sinks to the end, sources
  ## to the front, and otherwise the vertex maximizing out-degree minus
  ## in-degree to the front; the arcs pointing backwards in that sequence (plus
  ## all self-loops) are returned, so removing them leaves a DAG. For a
  ## connected graph without 2-cycles the result has at most m/2 - n/6 arcs.
  ##
  ## With ``weighted = true`` the vertex score is the weighted out-degree minus
  ## the weighted in-degree (weights must be finite and non-negative,
  ## otherwise ``ValueError``).
  ##
  ## Complexity: O(n + m) unweighted (bucket queues), O(m log n) weighted.
  ##
  ## Reference: P. Eades, X. Lin and W. F. Smyth, "A fast and effective
  ## heuristic for the feedback arc set problem", Information Processing
  ## Letters 47, 1993.
  let nodes = g.nodeSeq()
  var idx = initTable[N, int](max(1, nodes.len))
  for i, v in nodes:
    idx[v] = i
  let arcs = buildFasArcs(g, nodes, idx, weighted)
  let pos = eadesLinSmythOrder(arcs, weighted)
  for i, u in nodes:
    for v in g.adj[u].keys:
      if v == u or pos[idx[v]] < pos[i]:
        result.add((u, v))

proc tarjanScc(a: FasArcs): seq[int] =
  ## Strongly connected component id of every vertex (iterative Tarjan).
  let n = a.n
  result = newSeq[int](n)
  var index = newSeq[int](n)
  var low = newSeq[int](n)
  var onStack = newSeq[bool](n)
  for v in 0 ..< n:
    index[v] = -1
  var stack: seq[int]
  var callStack: seq[(int, int)]
  var counter = 0
  var comp = 0
  for s in 0 ..< n:
    if index[s] >= 0: continue
    callStack.add((s, a.outStart[s]))
    index[s] = counter
    low[s] = counter
    inc counter
    stack.add(s)
    onStack[s] = true
    while callStack.len > 0:
      let (v, k) = callStack[^1]
      if k < a.outStart[v + 1]:
        callStack[^1] = (v, k + 1)
        let w = a.outNbr[k]
        if index[w] < 0:
          index[w] = counter
          low[w] = counter
          inc counter
          stack.add(w)
          onStack[w] = true
          callStack.add((w, a.outStart[w]))
        elif onStack[w]:
          low[v] = min(low[v], index[w])
      else:
        discard callStack.pop()
        if callStack.len > 0:
          let parent = callStack[^1][0]
          low[parent] = min(low[parent], low[v])
        if low[v] == index[v]:
          while true:
            let w = stack.pop()
            onStack[w] = false
            result[w] = comp
            if w == v: break
          inc comp

const exactFasMaxComponent = 20

proc exactComponentOrder(a: FasArcs, members: seq[int]): seq[int] =
  ## Ordering of ``members`` minimizing the weight of backward arcs
  ## (Lawler's subset dynamic program, O(2^k k) table lookups).
  let k = members.len
  var local = initTable[int, int](k)
  for i, v in members:
    local[v] = i
  let chunks = (k + 7) div 8
  # back[v][c][mask] = weight of arcs from v into the vertices of chunk c
  # selected by the 8-bit mask.
  var back = newSeq[float](k * chunks * 256)
  for i, v in members:
    for e in a.outStart[v] ..< a.outStart[v + 1]:
      let w = a.outNbr[e]
      if w notin local: continue
      let j = local[w]
      let c = j div 8
      let bit = 1 shl (j mod 8)
      let base = (i * chunks + c) * 256
      for mask in 0 ..< 256:
        if (mask and bit) != 0:
          back[base + mask] += a.outW[e]
  let full = (1 shl k) - 1
  var dp = newSeq[float](full + 1)
  var last = newSeq[int8](full + 1)
  for s in 1 .. full:
    dp[s] = Inf
  for s in 0 ..< full:
    let cur = dp[s]
    if cur == Inf: continue
    for i in 0 ..< k:
      if (s and (1 shl i)) != 0: continue
      var cost = cur
      for c in 0 ..< chunks:
        cost += back[(i * chunks + c) * 256 + ((s shr (8 * c)) and 255)]
      let t = s or (1 shl i)
      if cost < dp[t]:
        dp[t] = cost
        last[t] = int8(i)
  result = newSeq[int](k)
  var s = full
  for p in countdown(k - 1, 0):
    let i = int(last[s])
    result[p] = members[i]
    s = s and not (1 shl i)

proc minimumFeedbackArcSet*[N](g: DiGraph[N], weighted = false): seq[(N, N)] =
  ## Exact minimum (cardinality, or total weight with ``weighted = true``)
  ## feedback arc set.
  ##
  ## Arcs between different strongly connected components never lie on a
  ## cycle, so each strongly connected component is solved independently by
  ## Lawler's dynamic program over vertex subsets, which finds a linear
  ## ordering minimizing the backward arcs. Self-loops are always included.
  ##
  ## Limits: raises ``ValueError`` if a strongly connected component has more
  ## than 20 nodes, or (weighted) if a weight is negative or not finite.
  ##
  ## Complexity: O(n + m + sum over components of 2^k * k * ceil(k/8)) time and
  ## O(2^k) memory for the largest component size k.
  ##
  ## Reference: E. L. Lawler, "A comment on minimum feedback arc sets", IEEE
  ## Transactions on Circuit Theory 11, 1964.
  let nodes = g.nodeSeq()
  let n = nodes.len
  var idx = initTable[N, int](max(1, n))
  for i, v in nodes:
    idx[v] = i
  let arcs = buildFasArcs(g, nodes, idx, weighted)
  let comp = tarjanScc(arcs)
  var compCount = 0
  for v in 0 ..< n:
    compCount = max(compCount, comp[v] + 1)
  var members = newSeq[seq[int]](compCount)
  for v in 0 ..< n:
    members[comp[v]].add(v)
  var pos = newSeq[int](n)
  for c in 0 ..< compCount:
    if members[c].len > exactFasMaxComponent:
      raise newException(ValueError,
        "minimumFeedbackArcSet supports strongly connected components of at most 20 nodes")
    if members[c].len == 1:
      continue
    let order = exactComponentOrder(arcs, members[c])
    for p, v in order:
      pos[v] = p
  for i, u in nodes:
    for v in g.adj[u].keys:
      if v == u:
        result.add((u, v))
      else:
        let j = idx[v]
        if comp[i] == comp[j] and pos[j] < pos[i]:
          result.add((u, v))

proc isFeedbackArcSet*[N](g: DiGraph[N], arcs: openArray[(N, N)]): bool =
  ## Return true if removing ``arcs`` from ``g`` leaves a directed acyclic
  ## graph. Returns false if some arc of ``arcs`` is not an arc of ``g``.
  ## Duplicates are allowed. Complexity ``O(n + m + |arcs|)`` expected.
  let nodes = g.nodeSeq()
  let n = nodes.len
  var idx = initTable[N, int](max(1, n))
  for i, v in nodes:
    idx[v] = i
  var removedArcs = initTable[(int, int), bool]()
  for (u, v) in arcs:
    if not g.hasEdge(u, v):
      return false
    removedArcs[(idx[u], idx[v])] = true
  var indeg = newSeq[int](n)
  var succ = newSeq[seq[int]](n)
  for i, u in nodes:
    for v in g.adj[u].keys:
      let j = idx[v]
      if (i, j) in removedArcs: continue
      succ[i].add(j)
      inc indeg[j]
  var stack: seq[int]
  for v in 0 ..< n:
    if indeg[v] == 0: stack.add(v)
  var visited = 0
  while stack.len > 0:
    let v = stack.pop()
    inc visited
    for w in succ[v]:
      dec indeg[w]
      if indeg[w] == 0: stack.add(w)
  result = visited == n
