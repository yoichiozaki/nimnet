## Clique algorithms
##
## Maximal-clique enumeration, exact maximum clique, exact maximum-weight
## clique and related clique utilities.
##
## Every algorithm maps the nodes to dense ``0..n-1`` indices (in ``g.nodes``
## iteration order) and works on int arrays and 64-bit bitsets, so the node
## type only needs ``hash`` and ``==``. Self-loops are ignored: a node is
## never considered adjacent to itself (NetworkX semantics).
##
## References:
## * Eppstein D., Löffler M., Strash D. "Listing All Maximal Cliques in
##   Sparse Graphs in Near-Optimal Time". ISAAC 2010, LNCS 6506.
## * Tomita E., Tanaka A., Takahashi H. "The worst-case time complexity for
##   generating all maximal cliques and computational experiments".
##   Theoretical Computer Science 363(1), 2006.
## * Tomita E., Seki T. "An efficient branch-and-bound algorithm for
##   finding a maximum clique". DMTCS 2003, LNCS 2731.
## * Tomita E., Sutani Y., Higashi T., Takahashi S., Wakatsuki M. "A simple
##   and faster branch-and-bound algorithm for finding a maximum clique".
##   WALCOM 2010, LNCS 5942.
## * San Segundo P., Rodríguez-Losada D., Jiménez A. "An exact bit-parallel
##   algorithm for the maximum clique problem". Computers & Operations
##   Research 38(2), 2011.
## * Östergård P. R. J. "A new algorithm for the maximum-weight clique
##   problem". Nordic Journal of Computing 8(4), 2001.
## * Batagelj V., Zaversnik M. "An O(m) algorithm for cores decomposition
##   of networks". arXiv:cs/0310049, 2003.

import std/[sets, tables, algorithm, bitops, json, strutils]
import ../types
import ../graph

# =============================================================================
# Internal helpers: dense indices, bitsets, degeneracy ordering
# =============================================================================

proc cqIndexGraph[N](g: Graph[N], nodes: var seq[N]): seq[seq[int]] =
  ## Map nodes to ``0..n-1`` (``g.nodes`` order) and return loop-free
  ## adjacency lists.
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

proc cqDegeneracyOrder(adj: seq[seq[int]]): seq[int] =
  ## Batagelj–Zaversnik bucket peeling. Returns the vertices in degeneracy
  ## (smallest-last removal) order in O(n + m).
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

template cqWords(k: int): int = (k + 63) shr 6

proc cqSet(a: var seq[uint64], off, i: int) {.inline.} =
  a[off + (i shr 6)] = a[off + (i shr 6)] or (1'u64 shl (i and 63))

proc cqClr(a: var seq[uint64], off, i: int) {.inline.} =
  a[off + (i shr 6)] = a[off + (i shr 6)] and not (1'u64 shl (i and 63))

proc cqEmpty(a: seq[uint64], off, w: int): bool {.inline.} =
  for i in 0 ..< w:
    if a[off + i] != 0'u64: return false
  true

proc cqFirst(a: seq[uint64], off, w: int): int {.inline.} =
  ## Lowest set bit index, or -1.
  for i in 0 ..< w:
    let x = a[off + i]
    if x != 0'u64:
      return (i shl 6) + countTrailingZeroBits(x)
  -1

# =============================================================================
# Maximal clique enumeration (Eppstein–Löffler–Strash + Tomita pivoting)
# =============================================================================

type
  CqEnumCtx = object
    p, w, wx, fs: int
    nbrP: seq[uint64]     ## (p + x) rows of w words: adjacency into P-space
    nbrXL: seq[uint64]    ## p rows of wx words: adjacency of P vertices to X
    stack: seq[uint64]    ## per depth frame: P(w) XP(w) XX(wx) CAND(w)
    globalOf: seq[int]
    r: seq[int]
    collect: bool
    count: int
    cliques: seq[seq[int]]

proc cqReport(ctx: var CqEnumCtx) {.inline.} =
  inc ctx.count
  if ctx.collect:
    ctx.cliques.add(ctx.r)

proc cqTomita(ctx: var CqEnumCtx, d: int) =
  let w = ctx.w
  let wx = ctx.wx
  let base = d * ctx.fs
  let oP = base
  let oXP = base + w
  let oXX = base + 2 * w
  let oC = base + 2 * w + wx
  if cqEmpty(ctx.stack, oP, w):
    if cqEmpty(ctx.stack, oXP, w) and cqEmpty(ctx.stack, oXX, wx):
      cqReport(ctx)
    return
  var pSize = 0
  for i in 0 ..< w: pSize += popcount(ctx.stack[oP + i])
  # Tomita pivot: u in P ∪ X maximising |P ∩ N(u)|.
  var bestCnt = -1
  var pivotRow = 0
  for i in 0 ..< w:
    var x = ctx.stack[oP + i] or ctx.stack[oXP + i]
    while x != 0'u64:
      let u = (i shl 6) + countTrailingZeroBits(x)
      x = x and (x - 1)
      var cnt = 0
      let ro = u * w
      for k in 0 ..< w:
        cnt += popcount(ctx.stack[oP + k] and ctx.nbrP[ro + k])
      if cnt > bestCnt:
        bestCnt = cnt
        pivotRow = u
  if bestCnt < pSize:
    for i in 0 ..< wx:
      var x = ctx.stack[oXX + i]
      while x != 0'u64:
        let u = (i shl 6) + countTrailingZeroBits(x)
        x = x and (x - 1)
        var cnt = 0
        let ro = (ctx.p + u) * w
        for k in 0 ..< w:
          cnt += popcount(ctx.stack[oP + k] and ctx.nbrP[ro + k])
        if cnt > bestCnt:
          bestCnt = cnt
          pivotRow = ctx.p + u
  let pro = pivotRow * w
  for k in 0 ..< w:
    ctx.stack[oC + k] = ctx.stack[oP + k] and not ctx.nbrP[pro + k]
  let child = base + ctx.fs
  for i in 0 ..< w:
    while ctx.stack[oC + i] != 0'u64:
      let x = ctx.stack[oC + i]
      let v = (i shl 6) + countTrailingZeroBits(x)
      ctx.stack[oC + i] = x and (x - 1)
      let ro = v * w
      let rx = v * wx
      for k in 0 ..< w:
        ctx.stack[child + k] = ctx.stack[oP + k] and ctx.nbrP[ro + k]
        ctx.stack[child + w + k] = ctx.stack[oXP + k] and ctx.nbrP[ro + k]
      for k in 0 ..< wx:
        ctx.stack[child + 2 * w + k] = ctx.stack[oXX + k] and ctx.nbrXL[rx + k]
      ctx.r.add(ctx.globalOf[v])
      cqTomita(ctx, d + 1)
      discard ctx.r.pop()
      cqClr(ctx.stack, oP, v)
      cqSet(ctx.stack, oXP, v)

proc cqMaximalCliques(adj: seq[seq[int]], collect: bool): CqEnumCtx =
  ## Enumerate all maximal cliques of the index graph. Each clique is
  ## reported exactly once (at its earliest vertex in degeneracy order).
  let n = adj.len
  result.collect = collect
  if n == 0: return
  let order = cqDegeneracyOrder(adj)
  var pos = newSeq[int](n)
  for i, v in order: pos[v] = i
  var loc = newSeq[int](n)
  for i in 0 ..< n: loc[i] = -1
  var pList, xList: seq[int]
  for i in 0 ..< n:
    let v = order[i]
    pList.setLen(0)
    xList.setLen(0)
    for u in adj[v]:
      if pos[u] > i: pList.add(u) else: xList.add(u)
    if pList.len == 0:
      if xList.len == 0:
        result.r = @[v]
        cqReport(result)
      continue
    let p = pList.len
    let x = xList.len
    let w = cqWords(p)
    let wx = cqWords(x)
    result.p = p
    result.w = w
    result.wx = wx
    result.fs = 3 * w + wx
    result.globalOf.setLen(p + x)
    for k in 0 ..< p:
      loc[pList[k]] = k
      result.globalOf[k] = pList[k]
    for k in 0 ..< x:
      loc[xList[k]] = p + k
      result.globalOf[p + k] = xList[k]
    let rowsP = (p + x) * w
    if result.nbrP.len < rowsP: result.nbrP.setLen(rowsP)
    for k in 0 ..< rowsP: result.nbrP[k] = 0'u64
    let rowsX = p * wx
    if result.nbrXL.len < rowsX: result.nbrXL.setLen(rowsX)
    for k in 0 ..< rowsX: result.nbrXL[k] = 0'u64
    for pb in 0 ..< p:
      for u in adj[pList[pb]]:
        let l = loc[u]
        if l < 0: continue
        cqSet(result.nbrP, l * w, pb)
        if l >= p:
          cqSet(result.nbrXL, pb * wx, l - p)
    let need = (p + 2) * result.fs
    if result.stack.len < need: result.stack.setLen(need)
    for k in 0 ..< result.fs: result.stack[k] = 0'u64
    for k in 0 ..< p: cqSet(result.stack, 0, k)
    for k in 0 ..< x: cqSet(result.stack, 2 * w, k)
    result.r = @[v]
    cqTomita(result, 0)
    for u in pList: loc[u] = -1
    for u in xList: loc[u] = -1

proc findCliques*[N](g: Graph[N]): seq[HashSet[N]] =
  ## Find all maximal cliques of ``g``.
  ##
  ## Uses the Bron–Kerbosch algorithm with Tomita pivoting (pivot maximising
  ## ``|P ∩ N(u)|``) run once per vertex in degeneracy order, as proposed by
  ## Eppstein, Löffler & Strash ("Listing All Maximal Cliques in Sparse
  ## Graphs in Near-Optimal Time", ISAAC 2010), on bitset-encoded
  ## subproblems. Time O(d·n·3^(d/3)) where ``d`` is the degeneracy of
  ## ``g``; each subproblem only touches the neighbourhood of one vertex.
  ##
  ## Isolated nodes are returned as singleton cliques; self-loops are
  ## ignored. The empty graph yields an empty sequence. The output order is
  ## deterministic for a given graph but otherwise unspecified.
  var nodes: seq[N]
  let adj = cqIndexGraph(g, nodes)
  let ctx = cqMaximalCliques(adj, true)
  result = newSeqOfCap[HashSet[N]](ctx.cliques.len)
  for c in ctx.cliques:
    var s = initHashSet[N](c.len)
    for i in c: s.incl(nodes[i])
    result.add(s)

func numberOfCliques*[N](g: Graph[N]): int =
  ## Return the number of maximal cliques of ``g`` (isolated nodes count as
  ## singleton cliques). Counts with the same degeneracy-ordered
  ## Tomita/Eppstein–Löffler–Strash enumeration as ``findCliques`` without
  ## materialising the cliques.
  var nodes: seq[N]
  let adj = cqIndexGraph(g, nodes)
  cqMaximalCliques(adj, false).count

# =============================================================================
# Exact maximum clique (bit-parallel MCQ/MCS-style branch and bound)
# =============================================================================

type
  CqMaxCtx = object
    p, w: int
    adjB: seq[uint64]
    frames: seq[uint64]
    scratchU, scratchQ: seq[uint64]
    listV, listC: seq[int]
    cur: seq[int]
    globalOf: seq[int]
    root: int
    best: int
    bestClique: seq[int]

proc cqMaxExpand(ctx: var CqMaxCtx, d: int) =
  let w = ctx.w
  let oP = d * w
  let cs = ctx.cur.len + 1
  var kmin = ctx.best - cs + 1
  if kmin < 1: kmin = 1
  # Greedy sequential colouring of P (Tomita & Seki 2003, bit-parallel as in
  # San Segundo et al. 2011); only colours >= kmin are branching candidates.
  for k in 0 ..< w: ctx.scratchU[k] = ctx.frames[oP + k]
  let lo = d * ctx.p
  var cnt = 0
  var color = 0
  while not cqEmpty(ctx.scratchU, 0, w):
    inc color
    for k in 0 ..< w: ctx.scratchQ[k] = ctx.scratchU[k]
    var i = 0
    while i < w:
      let x = ctx.scratchQ[i]
      if x == 0'u64:
        inc i
        continue
      let v = (i shl 6) + countTrailingZeroBits(x)
      cqClr(ctx.scratchU, 0, v)
      let ro = v * w
      for k in i ..< w:
        ctx.scratchQ[k] = ctx.scratchQ[k] and not ctx.adjB[ro + k]
      cqClr(ctx.scratchQ, 0, v)
      if color >= kmin:
        ctx.listV[lo + cnt] = v
        ctx.listC[lo + cnt] = color
        inc cnt
  let child = oP + w
  for j in countdown(cnt - 1, 0):
    let v = ctx.listV[lo + j]
    if cs + ctx.listC[lo + j] <= ctx.best: return
    ctx.cur.add(v)
    let ro = v * w
    var empty = true
    for k in 0 ..< w:
      let y = ctx.frames[oP + k] and ctx.adjB[ro + k]
      ctx.frames[child + k] = y
      if y != 0'u64: empty = false
    if empty:
      if cs + 1 > ctx.best:
        ctx.best = cs + 1
        ctx.bestClique = @[ctx.root]
        for u in ctx.cur: ctx.bestClique.add(ctx.globalOf[u])
    else:
      cqMaxExpand(ctx, d + 1)
    discard ctx.cur.pop()
    cqClr(ctx.frames, oP, v)

proc cqMaxClique(adj: seq[seq[int]]): seq[int] =
  ## Exact maximum clique of the index graph. Decomposes along the
  ## degeneracy order (each vertex with its later neighbours) and solves the
  ## small subproblems with bit-parallel colouring branch and bound.
  let n = adj.len
  if n == 0: return @[]
  let order = cqDegeneracyOrder(adj)
  var pos = newSeq[int](n)
  for i, v in order: pos[v] = i
  var ctx: CqMaxCtx
  ctx.best = 1
  ctx.bestClique = @[order[n - 1]]
  var loc = newSeq[int](n)
  for i in 0 ..< n: loc[i] = -1
  var pList: seq[int]
  var ldeg: seq[int]
  for i in countdown(n - 1, 0):
    let v = order[i]
    pList.setLen(0)
    for u in adj[v]:
      if pos[u] > i: pList.add(u)
    let p = pList.len
    if 1 + p <= ctx.best: continue
    # Order the subproblem by non-increasing local degree (MCQ ordering).
    for k in 0 ..< p: loc[pList[k]] = k
    ldeg.setLen(p)
    for k in 0 ..< p:
      var c = 0
      for u in adj[pList[k]]:
        if loc[u] >= 0: inc c
      ldeg[k] = c
    var perm = newSeq[int](p)
    for k in 0 ..< p: perm[k] = k
    perm.sort(proc (a, b: int): int = cmp(ldeg[b], ldeg[a]))
    var maxLocalDeg = 0
    for k in 0 ..< p: maxLocalDeg = max(maxLocalDeg, ldeg[k])
    if 2 + maxLocalDeg <= ctx.best:
      for u in pList: loc[u] = -1
      continue
    ctx.globalOf.setLen(p)
    for k in 0 ..< p:
      ctx.globalOf[k] = pList[perm[k]]
      loc[pList[perm[k]]] = k
    let w = cqWords(p)
    ctx.p = p
    ctx.w = w
    ctx.adjB.setLen(p * w)
    for k in 0 ..< p * w: ctx.adjB[k] = 0'u64
    for k in 0 ..< p:
      for u in adj[ctx.globalOf[k]]:
        let l = loc[u]
        if l >= 0: cqSet(ctx.adjB, k * w, l)
    ctx.frames.setLen((p + 1) * w)
    ctx.listV.setLen((p + 1) * p)
    ctx.listC.setLen((p + 1) * p)
    ctx.scratchU.setLen(w)
    ctx.scratchQ.setLen(w)
    for k in 0 ..< w: ctx.frames[k] = 0'u64
    for k in 0 ..< p: cqSet(ctx.frames, 0, k)
    ctx.root = v
    ctx.cur.setLen(0)
    cqMaxExpand(ctx, 0)
    for u in pList: loc[u] = -1
  ctx.bestClique

proc maxClique*[N](g: Graph[N]): HashSet[N] =
  ## Return a maximum clique of ``g`` (exact).
  ##
  ## Branch and bound with greedy-colouring bounds (Tomita & Seki, DMTCS
  ## 2003 "MCQ"; Tomita et al., WALCOM 2010 "MCS") in the bit-parallel form
  ## of San Segundo et al. (Computers & OR 2011, "BBMC"), applied to the
  ## degeneracy-ordered subproblems "v plus its later neighbours" so the
  ## bitsets are at most degeneracy-sized. Exponential in the worst case
  ## (the problem is NP-hard) but fast on sparse and moderately dense graphs.
  ##
  ## Returns an empty set for the empty graph; self-loops are ignored. Ties
  ## between several maximum cliques are broken deterministically.
  var nodes: seq[N]
  let adj = cqIndexGraph(g, nodes)
  let best = cqMaxClique(adj)
  result = initHashSet[N](best.len)
  for i in best: result.incl(nodes[i])

proc cliqueNumber*[N](g: Graph[N]): int =
  ## Return the clique number ω(G), the size of a largest clique (exact).
  ## Uses the same branch and bound as ``maxClique``; 0 for the empty graph.
  var nodes: seq[N]
  let adj = cqIndexGraph(g, nodes)
  cqMaxClique(adj).len

# =============================================================================
# Extended Clique (#130)
# =============================================================================

proc enumerateAllCliques*[N](g: Graph[N]): seq[seq[N]] =
  ## Enumerate all cliques (not just maximal ones) in order of increasing
  ## size, starting with the singletons (NetworkX ``enumerate_all_cliques``).
  ##
  ## Each clique is generated once by extending it only with common
  ## neighbours of higher rank. When the node type supports ``<`` the rank
  ## is the ``<`` order (so the output is identical to previous releases:
  ## cliques are listed in ascending node order); otherwise the
  ## ``g.nodes`` iteration order is used, so only ``hash`` and ``==`` are
  ## required. Self-loops are ignored. Output size is exponential in the
  ## clique number; time is O(sum over cliques of the candidate-set size).
  let nodes = g.nodeSeq()
  let n = nodes.len
  result = newSeq[seq[N]]()
  if n == 0: return
  var idx = initTable[N, int](n)
  for i, v in nodes: idx[v] = i
  var rank = newSeq[int](n)
  when compiles(nodes[0] < nodes[0]):
    var perm = newSeq[int](n)
    for i in 0 ..< n: perm[i] = i
    perm.sort(proc (a, b: int): int =
      if nodes[a] < nodes[b]: -1
      elif nodes[b] < nodes[a]: 1
      else: cmp(a, b))
    for r, i in perm: rank[i] = r
  else:
    for i in 0 ..< n: rank[i] = i
  var adj = newSeq[seq[int]](n)
  for i in 0 ..< n:
    for w in g.adj[nodes[i]].keys:
      let j = idx[w]
      if j != i: adj[i].add(j)
    adj[i].sort()
  var mark = newSeq[int](n)
  for i in 0 ..< n: mark[i] = -1
  var stamp = 0
  var level = newSeq[(seq[int], seq[int])]()
  for i in 0 ..< n:
    result.add(@[nodes[i]])
    var cand: seq[int]
    for j in adj[i]:
      if rank[j] > rank[i]: cand.add(j)
    level.add((@[i], cand))
  while level.len > 0:
    var next = newSeq[(seq[int], seq[int])]()
    for (clique, cand) in level:
      for u in cand:
        inc stamp
        for w in adj[u]: mark[w] = stamp
        var newCand: seq[int]
        for w in cand:
          if rank[w] > rank[u] and mark[w] == stamp: newCand.add(w)
        var ext = clique
        ext.add(u)
        var asNodes = newSeqOfCap[N](ext.len)
        for k in ext: asNodes.add(nodes[k])
        result.add(asNodes)
        if newCand.len > 0:
          next.add((ext, newCand))
    level = next

# =============================================================================
# Exact maximum-weight clique
# =============================================================================

proc cqNodeWeight(attr: NodeAttr, key: string): float =
  if key.len == 0 or attr.isNil or attr.kind != JObject or not attr.hasKey(key):
    return 1.0
  let j = attr[key]
  case j.kind
  of JInt: float(j.getBiggestInt())
  of JFloat: j.getFloat()
  of JNull: 1.0
  of JString:
    try: parseFloat(j.getStr())
    except ValueError:
      raise newException(ValueError,
        "node attribute '" & key & "' is not numeric: " & j.getStr())
  else:
    raise newException(ValueError, "node attribute '" & key & "' is not numeric")

type
  CqWCtx = object
    w: int
    adjB: seq[uint64]
    wt: seq[float]        ## local weights
    posOf: seq[int]       ## local -> degeneracy position
    frames: seq[uint64]   ## per depth: P(w) BR(w)
    resid: seq[float]
    scratchQ: seq[uint64]
    indep: seq[int]
    cur: seq[int]
    globalOf: seq[int]
    root: int
    best: float
    bestClique: seq[int]
    cTab: seq[float]      ## Östergård c(i): best weight within positions >= i

proc cqWExpand(ctx: var CqWCtx, d: int, cw: float) =
  let w = ctx.w
  let oP = d * 2 * w
  let oB = oP + w
  if cw > ctx.best:
    ctx.best = cw
    ctx.bestClique = @[ctx.root]
    for u in ctx.cur: ctx.bestClique.add(ctx.globalOf[u])
  let first = cqFirst(ctx.frames, oP, w)
  if first < 0: return
  # Östergård bound: every clique inside P lives in positions >= pos(first).
  if cw + ctx.cTab[ctx.posOf[first]] <= ctx.best: return
  # Weighted independent-set cover bound (Tavares et al. 2015 / NetworkX):
  # peel greedy independent sets; vertices left when the accumulated bound
  # exceeds the target are the branching vertices.
  let target = ctx.best - cw
  for k in 0 ..< w:
    var x = ctx.frames[oP + k]
    ctx.frames[oB + k] = x
    while x != 0'u64:
      let v = (k shl 6) + countTrailingZeroBits(x)
      x = x and (x - 1)
      ctx.resid[v] = ctx.wt[v]
  var total = 0.0
  while not cqEmpty(ctx.frames, oB, w):
    for k in 0 ..< w: ctx.scratchQ[k] = ctx.frames[oB + k]
    ctx.indep.setLen(0)
    var minW = Inf
    var q = 0
    while q < w:
      let x = ctx.scratchQ[q]
      if x == 0'u64:
        inc q
        continue
      let v = (q shl 6) + countTrailingZeroBits(x)
      ctx.indep.add(v)
      if ctx.resid[v] < minW: minW = ctx.resid[v]
      let ro = v * w
      for k in q ..< w:
        ctx.scratchQ[k] = ctx.scratchQ[k] and not ctx.adjB[ro + k]
      cqClr(ctx.scratchQ, 0, v)
    total += minW
    if total > target: break
    for v in ctx.indep:
      ctx.resid[v] -= minW
      if ctx.resid[v] <= 0.0: cqClr(ctx.frames, oB, v)
  # Branch on the remaining vertices, highest local index first.
  let child = oP + 2 * w
  for k in countdown(w - 1, 0):
    while ctx.frames[oB + k] != 0'u64:
      let x = ctx.frames[oB + k]
      let v = (k shl 6) + 63 - countLeadingZeroBits(x)
      cqClr(ctx.frames, oB, v)
      cqClr(ctx.frames, oP, v)
      let ro = v * w
      for t in 0 ..< w:
        ctx.frames[child + t] = ctx.frames[oP + t] and ctx.adjB[ro + t]
      ctx.cur.add(v)
      cqWExpand(ctx, d + 1, cw + ctx.wt[v])
      discard ctx.cur.pop()

proc maxWeightClique*[N](g: Graph[N], weightKey: string = "weight"): (HashSet[N], float) =
  ## Find a maximum-weight clique; returns ``(clique, weight)`` where the
  ## weight of a clique is the sum of its node weights (NetworkX
  ## ``max_weight_clique`` semantics).
  ##
  ## Node weights are read from the node attribute JSON key ``weightKey``
  ## (``JInt``/``JFloat``, or a ``JString`` holding a number as written by
  ## ``setNodeAttr(g, n, key, "2.5")``). A missing key or ``null`` means
  ## weight 1.0; ``weightKey = ""`` uses unit weights for every node (so the
  ## result is a maximum clique). Non-numeric values raise ``ValueError``.
  ## As in NetworkX, nodes with weight <= 0 never enter the clique, so a
  ## graph without positive weights yields ``(empty set, 0.0)``.
  ##
  ## Exact branch and bound: degeneracy-ordered subproblems with
  ## Östergård's c(i) bound (P. R. J. Östergård, "A new algorithm for the
  ## maximum-weight clique problem", Nordic J. Computing 2001) combined with
  ## the weighted independent-set-cover bound used by NetworkX (Tavares et
  ## al. 2015), on bitsets. Exponential worst case (NP-hard). Float weights
  ## are compared exactly; integral weights are summed exactly.
  var nodes: seq[N]
  let adj = cqIndexGraph(g, nodes)
  let n = adj.len
  var weights = newSeq[float](n)
  for i in 0 ..< n:
    weights[i] = cqNodeWeight(g.getNodeAttr(nodes[i]), weightKey)
  # Restrict to positive-weight nodes.
  var keep = newSeq[int](n)
  var kept: seq[int]
  for i in 0 ..< n:
    if weights[i] > 0.0:
      keep[i] = kept.len
      kept.add(i)
    else:
      keep[i] = -1
  let m = kept.len
  if m == 0:
    return (initHashSet[N](), 0.0)
  var sub = newSeq[seq[int]](m)
  for a in 0 ..< m:
    for u in adj[kept[a]]:
      if keep[u] >= 0: sub[a].add(keep[u])
  var sw = newSeq[float](m)
  for a in 0 ..< m: sw[a] = weights[kept[a]]
  let order = cqDegeneracyOrder(sub)
  var pos = newSeq[int](m)
  for i, v in order: pos[v] = i
  var ctx: CqWCtx
  ctx.best = 0.0
  ctx.cTab = newSeq[float](m + 1)
  var loc = newSeq[int](m)
  for i in 0 ..< m: loc[i] = -1
  var pList: seq[int]
  for i in countdown(m - 1, 0):
    let v = order[i]
    pList.setLen(0)
    var sumP = 0.0
    for u in sub[v]:
      if pos[u] > i:
        pList.add(u)
        sumP += sw[u]
    if sw[v] + sumP > ctx.best:
      # Local order = increasing degeneracy position (needed by c(i) bound).
      pList.sort(proc (a, b: int): int = cmp(pos[a], pos[b]))
      let p = pList.len
      let w = max(1, cqWords(p))
      ctx.w = w
      ctx.globalOf.setLen(p)
      ctx.wt.setLen(p)
      ctx.posOf.setLen(p)
      for k in 0 ..< p:
        loc[pList[k]] = k
        ctx.globalOf[k] = kept[pList[k]]
        ctx.wt[k] = sw[pList[k]]
        ctx.posOf[k] = pos[pList[k]]
      ctx.adjB.setLen(p * w)
      for k in 0 ..< p * w: ctx.adjB[k] = 0'u64
      for k in 0 ..< p:
        for u in sub[pList[k]]:
          let l = loc[u]
          if l >= 0: cqSet(ctx.adjB, k * w, l)
      ctx.frames.setLen((p + 2) * 2 * w)
      for k in 0 ..< 2 * w: ctx.frames[k] = 0'u64
      for k in 0 ..< p: cqSet(ctx.frames, 0, k)
      ctx.resid.setLen(max(1, p))
      ctx.scratchQ.setLen(w)
      ctx.root = kept[v]
      ctx.cur.setLen(0)
      cqWExpand(ctx, 0, sw[v])
      for u in pList: loc[u] = -1
    ctx.cTab[i] = ctx.best
  var clique = initHashSet[N](ctx.bestClique.len)
  for i in ctx.bestClique: clique.incl(nodes[i])
  (clique, ctx.best)

proc makeMaxCliqueGraph*[N](g: Graph[N]): Graph[int] =
  ## Create the clique graph: one node per maximal clique (numbered in
  ## ``findCliques`` order) and an edge between two cliques sharing at
  ## least one vertex. O(C + sum over vertices of (#cliques containing it)²)
  ## after enumeration.
  var nodes: seq[N]
  let adj = cqIndexGraph(g, nodes)
  let ctx = cqMaximalCliques(adj, true)
  result = newGraph[int]()
  for i in 0 ..< ctx.cliques.len:
    result.addNode(i)
  var member = newSeq[seq[int]](adj.len)
  for ci, c in ctx.cliques:
    for v in c: member[v].add(ci)
  for lst in member:
    for a in 0 ..< lst.len:
      for b in a + 1 ..< lst.len:
        result.addEdge(lst[a], lst[b])

proc nodeCliqueNumber*[N](g: Graph[N], n: N): int =
  ## Return the size of the largest maximal clique containing node ``n``,
  ## i.e. ``1 + ω(G[N(n)])``, computed exactly with the ``maxClique``
  ## branch and bound restricted to the neighbourhood of ``n``.
  ## Returns 0 when ``n`` is not in the graph (no clique contains it).
  if n notin g.adj: return 0
  var nbrs: seq[N]
  var idx = initTable[N, int]()
  for w in g.adj[n].keys:
    if not (w == n):
      idx[w] = nbrs.len
      nbrs.add(w)
  var sub = newSeq[seq[int]](nbrs.len)
  for i in 0 ..< nbrs.len:
    for w in g.adj[nbrs[i]].keys:
      if w in idx:
        let j = idx[w]
        if j != i: sub[i].add(j)
  1 + cqMaxClique(sub).len
