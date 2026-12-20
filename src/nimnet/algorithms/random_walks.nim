## Random-walk sampling for graph representation learning.
##
## - ``AliasTable`` — Walker/Vose alias method: O(k) construction, O(1)
##   sampling from a discrete distribution.
## - ``randomWalks`` — DeepWalk-style truncated first-order walks.
## - ``node2vecWalks`` — node2vec second-order (p, q)-biased walks, sampled
##   by rejection (KnightKing) so memory stays ``O(V + E)``.
## - ``randomWalkWithRestartScores`` — random walk with restart (personalized
##   PageRank) by power iteration.
##
## Walk conventions: nodes are indexed in ``g.nodes`` iteration order and
## neighbours in increasing index order, so results are deterministic for a
## given graph construction and ``seed`` (every seed, including 0, is
## reproducible). A walk has ``walkLength`` nodes and stops early at a node
## without usable outgoing edges (isolated node, directed sink, or only
## zero-weight edges). ``DiGraph`` walks follow successors. A self-loop is a
## single transition of weight ``w`` (as in ``pageRank``). With
## ``weighted = true`` transitions are proportional to edge weights (weights
## must be finite and nonnegative; zero-weight edges are ignored); with
## ``weighted = false`` all edges have weight 1.

import std/[tables, random, algorithm]
import ../types
import ../graph
import ../digraph

type
  AliasTable* = object
    ## Alias table over indices ``0 ..< len`` (Walker 1977; Vose 1991).
    prob: seq[float]
    alias: seq[int]

  WalkCsr = object
    off: seq[int]
    nbr: seq[int]       # neighbour indices, sorted within each row
    wt: seq[float]
    prob: seq[float]    # per-row alias tables aligned with ``nbr``
    alias: seq[int]     # local (row-relative) alias indices

# =============================================================================
# Alias method
# =============================================================================

proc validWeight(w: float): bool {.inline.} =
  w >= 0.0 and w != Inf

proc buildAliasInto(weights: openArray[float], prob: var openArray[float],
                    alias: var openArray[int], scaled: var seq[float],
                    small, large: var seq[int]) =
  ## Vose's alias construction; ``weights`` must be valid with positive sum.
  let k = weights.len
  var total = 0.0
  var anyPositive = -1
  for i, w in weights:
    total += w
    if w > 0.0 and anyPositive < 0:
      anyPositive = i
  let factor = float(k) / total
  scaled.setLen(k)
  small.setLen(0)
  large.setLen(0)
  for i in 0 ..< k:
    scaled[i] = weights[i] * factor
    alias[i] = i
    prob[i] = 1.0
    if scaled[i] < 1.0: small.add(i) else: large.add(i)
  while small.len > 0 and large.len > 0:
    let l = small.pop()
    let h = large.pop()
    prob[l] = scaled[l]
    alias[l] = h
    scaled[h] = (scaled[h] + scaled[l]) - 1.0
    if scaled[h] < 1.0: small.add(h) else: large.add(h)
  while large.len > 0:
    prob[large.pop()] = 1.0
  while small.len > 0:
    # Only rounding leftovers end up here; never promote a zero weight.
    let l = small.pop()
    if weights[l] > 0.0:
      prob[l] = 1.0
    else:
      prob[l] = 0.0
      alias[l] = anyPositive

proc initAliasTable*(weights: openArray[float]): AliasTable =
  ## Build an alias table sampling index ``i`` with probability
  ## ``weights[i] / sum(weights)``. Zero weights are never sampled.
  ##
  ## Complexity: O(k) time and memory for ``k`` weights.
  ## Raises ``ValueError`` if ``weights`` is empty, contains a negative,
  ## NaN or infinite value, or has a zero or overflowing sum.
  ##
  ## References: A. J. Walker, "An efficient method for generating discrete
  ## random variables with general distributions", ACM TOMS 1977;
  ## Michael D. Vose, "A linear algorithm for generating random numbers with
  ## a given distribution", IEEE TSE 1991.
  if weights.len == 0:
    raise newException(ValueError, "alias table needs at least one weight")
  var total = 0.0
  for w in weights:
    if not validWeight(w):
      raise newException(ValueError, "alias weights must be finite and nonnegative")
    total += w
  if not (total > 0.0) or total == Inf:
    raise newException(ValueError, "alias weights must have a positive finite sum")
  result.prob = newSeq[float](weights.len)
  result.alias = newSeq[int](weights.len)
  var scaled: seq[float]
  var small, large: seq[int]
  buildAliasInto(weights, result.prob, result.alias, scaled, small, large)

func len*(t: AliasTable): int {.inline.} =
  ## Number of outcomes of the alias table.
  t.prob.len

proc sample*(t: AliasTable, r: var Rand): int =
  ## Draw one index from the alias table in O(1) using two draws of ``r``.
  ## Raises ``ValueError`` for an empty (default-initialized) table.
  ## Reference: Walker (ACM TOMS 1977); Vose (IEEE TSE 1991).
  if t.prob.len == 0:
    raise newException(ValueError, "cannot sample from an empty alias table")
  let i = r.rand(t.prob.len - 1)
  if r.rand(1.0) < t.prob[i]: i else: t.alias[i]

# =============================================================================
# CSR construction
# =============================================================================

proc buildWalkCsr[N](adj: Table[N, Table[N, EdgeAttr]], weighted,
                     needAlias: bool, nodes: var seq[N]): WalkCsr =
  let n = adj.len
  var index = initTable[N, int](n)
  nodes = newSeqOfCap[N](n)
  for v in adj.keys:
    index[v] = nodes.len
    nodes.add(v)
  result.off = newSeq[int](n + 1)
  var row: seq[(int, float)]
  for i in 0 ..< n:
    row.setLen(0)
    for u, a in adj[nodes[i]].pairs:
      let w = if weighted: a.weight else: 1.0
      if not validWeight(w):
        raise newException(ValueError, "edge weights must be finite and nonnegative")
      if w > 0.0:
        row.add((index[u], w))
    row.sort(proc (a, b: (int, float)): int = cmp(a[0], b[0]))
    for e in row:
      result.nbr.add(e[0])
      result.wt.add(e[1])
    result.off[i + 1] = result.nbr.len
  if needAlias:
    let m = result.nbr.len
    result.prob = newSeq[float](m)
    result.alias = newSeq[int](m)
    var scaled: seq[float]
    var small, large: seq[int]
    for i in 0 ..< n:
      let lo = result.off[i]
      let hi = result.off[i + 1]
      if hi > lo:
        buildAliasInto(result.wt.toOpenArray(lo, hi - 1),
                       result.prob.toOpenArray(lo, hi - 1),
                       result.alias.toOpenArray(lo, hi - 1),
                       scaled, small, large)

proc hasArc(c: WalkCsr, a, b: int): bool {.inline.} =
  let lo = c.off[a]
  let hi = c.off[a + 1]
  if hi <= lo:
    return false
  binarySearch(c.nbr.toOpenArray(lo, hi - 1), b) >= 0

proc firstOrderStep(c: WalkCsr, cur: int, weighted: bool,
                    r: var Rand): int {.inline.} =
  let lo = c.off[cur]
  let k = c.off[cur + 1] - lo
  var i = r.rand(k - 1)
  if weighted and r.rand(1.0) >= c.prob[lo + i]:
    i = c.alias[lo + i]
  c.nbr[lo + i]

proc validateWalkParams(walkLength, numWalks: int) =
  if walkLength < 1:
    raise newException(ValueError, "walkLength must be at least 1")
  if numWalks < 0:
    raise newException(ValueError, "numWalks must be nonnegative")

proc validateBias(p, q: float) =
  if not (p > 0.0) or p == Inf or not (q > 0.0) or q == Inf:
    raise newException(ValueError, "p and q must be finite and positive")

proc walkIndices(c: WalkCsr, n, walkLength, numWalks: int, p, q: float,
                 weighted, secondOrder: bool, r: var Rand): seq[seq[int]] =
  let invP = 1.0 / p
  let invQ = 1.0 / q
  let upper = max(invP, max(1.0, invQ))
  let biased = secondOrder and not (p == 1.0 and q == 1.0)
  var order = newSeq[int](n)
  for i in 0 ..< n:
    order[i] = i
  result = newSeqOfCap[seq[int]](n * numWalks)
  for _ in 0 ..< numWalks:
    r.shuffle(order)
    for s in order:
      var walk = newSeqOfCap[int](walkLength)
      walk.add(s)
      var prev = -1
      var cur = s
      while walk.len < walkLength:
        if c.off[cur + 1] == c.off[cur]:
          break
        var nxt: int
        if not biased or prev < 0:
          nxt = firstOrderStep(c, cur, weighted, r)
        else:
          # Rejection sampling against the envelope max(1/p, 1, 1/q).
          while true:
            let x = firstOrderStep(c, cur, weighted, r)
            let bias =
              if x == prev: invP
              elif hasArc(c, prev, x): 1.0
              else: invQ
            if bias >= upper or r.rand(upper) < bias:
              nxt = x
              break
        walk.add(nxt)
        prev = cur
        cur = nxt
      result.add(walk)

proc walksImpl[N](adj: Table[N, Table[N, EdgeAttr]], walkLength, numWalks: int,
                  p, q: float, seed: int64, weighted,
                  secondOrder: bool): seq[seq[N]] =
  validateWalkParams(walkLength, numWalks)
  validateBias(p, q)
  var nodes: seq[N]
  let c = buildWalkCsr(adj, weighted, weighted, nodes)
  var r = initRand(seed)
  let idxWalks = walkIndices(c, nodes.len, walkLength, numWalks, p, q,
                             weighted, secondOrder, r)
  result = newSeq[seq[N]](idxWalks.len)
  for i, w in idxWalks:
    result[i] = newSeq[N](w.len)
    for j, x in w:
      result[i][j] = nodes[x]

# =============================================================================
# Public walk generators
# =============================================================================

proc randomWalks*[N](g: Graph[N], walkLength: int = 80, numWalks: int = 10,
                     seed: int64 = 0, weighted: bool = true): seq[seq[N]] =
  ## DeepWalk-style truncated random walks: ``numWalks`` rounds, each
  ## shuffling the nodes and starting one walk of up to ``walkLength`` nodes
  ## from every node. Each step moves to a neighbour chosen proportionally to
  ## the edge weight (uniformly when ``weighted = false`` or all weights are
  ## equal, which is DeepWalk's walk). Returns ``numWalks * V`` walks.
  ##
  ## Complexity: ``O(V + E log dmax)`` preprocessing (alias tables when
  ## weighted) plus ``O(numWalks * V * walkLength)`` sampling; memory
  ## ``O(V + E)`` besides the output.
  ## Raises ``ValueError`` for ``walkLength < 1``, ``numWalks < 0`` or invalid
  ## weights.
  ##
  ## Reference: B. Perozzi, R. Al-Rfou, S. Skiena, "DeepWalk: online learning
  ## of social representations", KDD 2014.
  walksImpl(g.adj, walkLength, numWalks, 1.0, 1.0, seed, weighted, false)

proc randomWalks*[N](g: DiGraph[N], walkLength: int = 80, numWalks: int = 10,
                     seed: int64 = 0, weighted: bool = true): seq[seq[N]] =
  ## Directed overload of ``randomWalks``: steps follow successors and walks
  ## stop at sinks. Same complexity, exceptions and reference (Perozzi,
  ## Al-Rfou & Skiena, KDD 2014).
  walksImpl(g.adj, walkLength, numWalks, 1.0, 1.0, seed, weighted, false)

proc node2vecWalks*[N](g: Graph[N], walkLength: int = 80, numWalks: int = 10,
                       p: float = 1.0, q: float = 1.0, seed: int64 = 0,
                       weighted: bool = true): seq[seq[N]] =
  ## node2vec second-order biased walks. After stepping ``t -> v`` the next
  ## node ``x`` is chosen with probability proportional to
  ## ``alpha_pq(t, x) * w(v, x)`` where ``alpha = 1/p`` if ``x == t``,
  ## ``1`` if ``x`` is adjacent to ``t`` and ``1/q`` otherwise. The first step
  ## of each walk is first-order. ``p = q = 1`` reduces to ``randomWalks``
  ## (and consumes the same random stream).
  ##
  ## Sampling uses rejection (KnightKing) instead of node2vec's per-edge alias
  ## tables: propose ``x`` from ``v``'s first-order alias table and accept
  ## with probability ``alpha / max(1/p, 1, 1/q)``. Memory is ``O(V + E)``
  ## (per-edge tables need ``O(sum deg^2)``); each step costs
  ## ``O(log dmax)`` per proposal and at most ``max(1/p,1,1/q) /
  ## min(1/p,1,1/q)`` proposals in expectation.
  ## Rows are sorted once, ``O(E log dmax)``. Output: ``numWalks * V`` walks.
  ##
  ## Raises ``ValueError`` for ``walkLength < 1``, ``numWalks < 0``,
  ## non-positive or non-finite ``p``/``q`` or invalid weights.
  ##
  ## References: A. Grover, J. Leskovec, "node2vec: Scalable feature learning
  ## for networks", KDD 2016; K. Yang et al., "KnightKing: a fast distributed
  ## graph random walk engine", SOSP 2019.
  walksImpl(g.adj, walkLength, numWalks, p, q, seed, weighted, true)

proc node2vecWalks*[N](g: DiGraph[N], walkLength: int = 80, numWalks: int = 10,
                       p: float = 1.0, q: float = 1.0, seed: int64 = 0,
                       weighted: bool = true): seq[seq[N]] =
  ## Directed overload of ``node2vecWalks``: steps follow successors, walks
  ## stop at sinks, and ``x`` counts as adjacent to the previous node ``t``
  ## when the arc ``t -> x`` exists (distance 1 from ``t``; the reference
  ## implementation instead tests ``x -> t``). Same complexity, exceptions
  ## and references (Grover & Leskovec, KDD 2016; Yang et al., SOSP 2019).
  walksImpl(g.adj, walkLength, numWalks, p, q, seed, weighted, true)

# =============================================================================
# Random walk with restart
# =============================================================================

proc rwrImpl[N](adj: Table[N, Table[N, EdgeAttr]], seeds: openArray[N],
                restartProb: float, maxIter: int, tol: float,
                weighted: bool): Table[N, float] =
  if not (restartProb > 0.0 and restartProb <= 1.0):
    raise newException(ValueError, "restartProb must be in (0, 1]")
  if maxIter < 0:
    raise newException(ValueError, "maxIter must be nonnegative")
  if not (tol >= 0.0) or tol == Inf:
    raise newException(ValueError, "tol must be finite and nonnegative")
  if seeds.len == 0:
    raise newException(ValueError, "seed set must not be empty")
  var nodes: seq[N]
  let c = buildWalkCsr(adj, weighted, false, nodes)
  let n = nodes.len
  var index = initTable[N, int](n)
  for i, v in nodes:
    index[v] = i
  var s = newSeq[float](n)
  for v in seeds:
    if not index.hasKey(v):
      raise newException(NodeNotFound, "seed node not found in graph")
    s[index[v]] += 1.0 / float(seeds.len)
  var outW = newSeq[float](n)
  for i in 0 ..< n:
    for e in c.off[i] ..< c.off[i + 1]:
      outW[i] += c.wt[e]
  var x = s
  var nx = newSeq[float](n)
  let damp = 1.0 - restartProb
  for _ in 0 ..< maxIter:
    var dangling = 0.0
    for i in 0 ..< n:
      nx[i] = 0.0
    for i in 0 ..< n:
      if outW[i] == 0.0:
        dangling += x[i]
      else:
        let share = damp * x[i] / outW[i]
        for e in c.off[i] ..< c.off[i + 1]:
          nx[c.nbr[e]] += share * c.wt[e]
    let back = restartProb + damp * dangling
    var diff = 0.0
    for i in 0 ..< n:
      nx[i] += back * s[i]
      diff += abs(nx[i] - x[i])
    swap(x, nx)
    if diff < tol:
      break
  result = initTable[N, float](n)
  for i in 0 ..< n:
    result[nodes[i]] = x[i]

proc randomWalkWithRestartScores*[N](g: Graph[N], seeds: openArray[N],
    restartProb: float = 0.15, maxIter: int = 100, tol: float = 1.0e-10,
    weighted: bool = true): Table[N, float] =
  ## Random walk with restart (personalized PageRank) scores for every node:
  ## the fixed point of ``x = c s + (1 - c) x P`` with restart probability
  ## ``c``, uniform restart distribution ``s`` over ``seeds`` and transition
  ## matrix ``P`` proportional to edge weights. Walkers at nodes without
  ## usable edges restart. Scores sum to one.
  ##
  ## Power iteration from ``x = s`` until the L1 change is below ``tol`` or
  ## ``maxIter`` iterations (returning the last iterate, like ``pageRank``).
  ## Complexity: ``O(V + E log dmax)`` setup plus ``O(maxIter (V + E))``.
  ## Raises ``ValueError`` for an empty seed set, ``restartProb`` outside
  ## ``(0, 1]``, negative ``maxIter``, invalid ``tol`` or weights, and
  ## ``NodeNotFound`` for unknown seeds.
  ##
  ## Reference: H. Tong, C. Faloutsos, J.-Y. Pan, "Fast random walk with
  ## restart and its applications", ICDM 2006.
  rwrImpl(g.adj, seeds, restartProb, maxIter, tol, weighted)

proc randomWalkWithRestartScores*[N](g: DiGraph[N], seeds: openArray[N],
    restartProb: float = 0.15, maxIter: int = 100, tol: float = 1.0e-10,
    weighted: bool = true): Table[N, float] =
  ## Directed overload of ``randomWalkWithRestartScores`` (walks follow
  ## successors; sinks restart). Same complexity, exceptions and reference
  ## (Tong, Faloutsos & Pan, ICDM 2006).
  rwrImpl(g.adj, seeds, restartProb, maxIter, tol, weighted)
