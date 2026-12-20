## Strongly local graph clustering on undirected graphs.
##
## The routines in this module only touch the part of the graph that is
## reached by a diffusion started at a seed set, so their running time is
## bounded by the tolerance instead of the graph size:
##
## - ``approximatePersonalizedPageRank`` — ACL push algorithm (Andersen,
##   Chung & Lang, FOCS 2006), work ``O(1 / (eps * alpha))``.
## - ``approximateHeatKernelPageRank`` — hk-relax (Kloster & Gleich, KDD 2014)
##   for Chung's heat kernel PageRank (PNAS 2007).
## - ``sweepCut`` — best-conductance prefix of the degree-normalized ordering.
## - ``pageRankNibble`` / ``localCluster`` — diffusion followed by a sweep.
##
## Conventions shared by every routine:
##
## * ``Graph`` only (undirected). Edge weights must be finite and nonnegative;
##   zero-weight edges are ignored. With ``weighted = false`` every edge has
##   weight 1 and degrees are read in O(1) from the adjacency table.
## * The degree ``d(u)`` is the weighted degree; a self-loop counts twice
##   (as in ``degree`` and ``volume``), so the random walk stays at ``u`` with
##   probability ``2 w(u, u) / d(u)``. This keeps the walk's stationary
##   distribution proportional to ``d``, which the error bounds rely on.
## * A node of degree zero keeps all mass it receives (the walk stays put).
## * Seed sets are normalized to a probability distribution: an
##   ``openArray`` gives every listed occurrence equal mass (duplicates
##   accumulate); a ``Table`` is scaled to sum to one.

import std/[tables, deques, math, algorithm]
import ../types
import ../graph

type
  PageRankPushResult*[N] = object
    ## Output of ``approximatePersonalizedPageRank``.
    ppr*: Table[N, float]
      ## Approximate personalized PageRank ``p`` (positive entries only).
    residual*: Table[N, float]
      ## Residual ``r``; contains every touched node (entries may be 0).
    pushes*: int     ## Number of push operations performed.
    work*: int       ## Adjacency entries scanned by all pushes.
    touched*: int    ## Number of distinct nodes whose state was created.

  HeatKernelPushResult*[N] = object
    ## Output of ``approximateHeatKernelPageRank``.
    heat*: Table[N, float]
      ## Approximate heat kernel PageRank (positive entries only).
    taylorDegree*: int   ## Degree ``N`` of the truncated Taylor series.
    pushes*: int         ## Number of push operations performed.
    work*: int           ## Adjacency entries scanned by all pushes.
    touched*: int        ## Number of distinct nodes that received mass.

  SweepCutResult*[N] = object
    ## Output of ``sweepCut``, ``pageRankNibble`` and ``localCluster``.
    cluster*: seq[N]
      ## Best-conductance prefix of ``order`` (empty if no prefix is valid).
    conductance*: float
      ## Conductance of ``cluster``; ``Inf`` when ``cluster`` is empty.
    volume*: float       ## Volume (sum of degrees) of ``cluster``.
    cut*: float          ## Total weight of edges leaving ``cluster``.
    order*: seq[N]       ## Sweep order: support sorted by decreasing score.
    profile*: seq[float]
      ## ``profile[i]`` is the conductance of ``order[0 .. i]``; ``Inf``
      ## where the smaller side has zero volume.

  LocalDiffusionKind* = enum
    ## Diffusion used by ``localCluster``.
    ldkPageRank,    ## ACL personalized PageRank push.
    ldkHeatKernel   ## hk-relax heat kernel PageRank push.

  PushState = object
    p, r, d: float
    queued: bool

# =============================================================================
# Shared helpers
# =============================================================================

proc checkedWeight(w: float): float {.inline.} =
  if not (w >= 0.0) or w == Inf:
    raise newException(ValueError,
      "edge weights must be finite and nonnegative")
  w

proc edgeWeight(a: EdgeAttr, weighted: bool): float {.inline.} =
  if weighted: checkedWeight(a.weight) else: 1.0

proc localDegree[N](g: Graph[N], v: N, weighted: bool): float =
  if weighted:
    for u, a in g.adj[v].pairs:
      let w = checkedWeight(a.weight)
      result += (if u == v: 2.0 * w else: w)
  else:
    result = float(g.adj[v].len)
    if g.adj[v].hasKey(v):
      result += 1.0

proc graphVolumeOf[N](g: Graph[N], weighted: bool): float =
  if not weighted:
    return 2.0 * float(g.numberOfEdges)
  for v in g.adj.keys:
    result += localDegree(g, v, weighted)

proc seedMass[N](g: Graph[N], seeds: openArray[N]): seq[(N, float)] =
  if seeds.len == 0:
    raise newException(ValueError, "seed set must not be empty")
  let m = 1.0 / float(seeds.len)
  for s in seeds:
    if not g.adj.hasKey(s):
      raise newException(NodeNotFound, "seed node not found in graph")
    result.add((s, m))

proc seedMass[N](g: Graph[N], seeds: Table[N, float]): seq[(N, float)] =
  var total = 0.0
  for s, w in seeds.pairs:
    if not g.adj.hasKey(s):
      raise newException(NodeNotFound, "seed node not found in graph")
    if not (w >= 0.0) or w == Inf:
      raise newException(ValueError,
        "seed weights must be finite and nonnegative")
    total += w
  if not (total > 0.0) or total == Inf:
    raise newException(ValueError, "seed weights must have a positive finite sum")
  for s, w in seeds.pairs:
    if w > 0.0:
      result.add((s, w / total))

proc validateTolerance(eps: float) =
  if not (eps > 0.0) or eps == Inf:
    raise newException(ValueError, "eps must be finite and positive")

# =============================================================================
# ACL push (approximate personalized PageRank)
# =============================================================================

proc pprPush[N](g: Graph[N], start: seq[(N, float)], alpha, eps: float,
                lazy, weighted: bool): PageRankPushResult[N] =
  if not (alpha > 0.0 and alpha <= 1.0):
    raise newException(ValueError, "alpha (teleport probability) must be in (0, 1]")
  validateTolerance(eps)
  var st = initTable[N, PushState]()
  var queue = initDeque[N]()
  for (s, m) in start:
    st.withValue(s, x):
      x.r += m
    do:
      st[s] = PushState(r: m, d: localDegree(g, s, weighted))
  for (s, _) in start:
    st.withValue(s, x):
      if not x.queued and x.r > 0.0 and x.r >= eps * x.d:
        x.queued = true
        queue.addLast(s)

  var pushes, work = 0
  while queue.len > 0:
    let u = queue.popFirst()
    var ru, du: float
    st.withValue(u, x):
      x.queued = false
      ru = x.r
      du = x.d
      if du == 0.0:
        x.p += ru
        x.r = 0.0
      elif lazy:
        x.p += alpha * ru
        x.r = (1.0 - alpha) * ru / 2.0
      else:
        x.p += alpha * ru
        x.r = 0.0
    inc pushes
    if du == 0.0:
      continue
    let spread =
      if lazy: (1.0 - alpha) * ru / (2.0 * du)
      else: (1.0 - alpha) * ru / du
    for v, a in g.adj[u].pairs:
      inc work
      var w = edgeWeight(a, weighted)
      if w == 0.0:
        continue
      if v == u:
        w *= 2.0
      let add = spread * w
      st.withValue(v, x):
        x.r += add
        if not x.queued and x.r > 0.0 and x.r >= eps * x.d:
          x.queued = true
          queue.addLast(v)
      do:
        let dv = localDegree(g, v, weighted)
        let q = add > 0.0 and add >= eps * dv
        st[v] = PushState(r: add, d: dv, queued: q)
        if q:
          queue.addLast(v)
    # The lazy remainder (or a self-loop) may keep ``u`` above threshold.
    st.withValue(u, x):
      if not x.queued and x.r > 0.0 and x.r >= eps * x.d:
        x.queued = true
        queue.addLast(u)

  result.ppr = initTable[N, float]()
  result.residual = initTable[N, float](st.len)
  for v, x in st.pairs:
    result.residual[v] = x.r
    if x.p > 0.0:
      result.ppr[v] = x.p
  result.pushes = pushes
  result.work = work
  result.touched = st.len

proc approximatePersonalizedPageRank*[N](g: Graph[N], seeds: openArray[N],
    alpha: float = 0.15, eps: float = 1.0e-4, lazy: bool = true,
    weighted: bool = true): PageRankPushResult[N] =
  ## Approximate personalized PageRank by the ACL push algorithm.
  ##
  ## NOTE: ``alpha`` is the *teleport (restart) probability* as in ACL, not
  ## the damping factor of ``pageRank`` (``alpha = 0.15`` here corresponds to
  ## damping 0.85). With ``lazy = true`` (ACL's setting) the target vector is
  ## ``pr = alpha s + (1 - alpha) pr W`` with the lazy walk
  ## ``W = (I + D^-1 A) / 2``; with ``lazy = false`` it uses ``W = D^-1 A``.
  ##
  ## Returns ``p`` and residual ``r`` with ``p = pr(s - r)``, total mass
  ## ``|p|_1 + |r|_1 = 1`` and ``r(v) < eps * d(v)`` for every node, hence
  ## ``0 <= pr(v) - p(v) <= eps * d(v)``.
  ##
  ## Complexity: every push removes at least ``alpha * eps * d(u)`` mass, so
  ## the total degree of pushed nodes is at most ``1 / (eps * alpha)``. Time
  ## and memory are ``O(1 / (eps * alpha))`` with ``weighted = false``,
  ## independent of the graph size; ``weighted = true`` additionally scans
  ## the adjacency of each touched node once to obtain its weighted degree.
  ##
  ## Raises ``ValueError`` for an empty seed set, ``alpha`` outside
  ## ``(0, 1]``, non-positive/non-finite ``eps`` or invalid edge weights, and
  ## ``NodeNotFound`` for seeds not in ``g``.
  ##
  ## Reference: R. Andersen, F. Chung, K. Lang, "Local graph partitioning
  ## using PageRank vectors", FOCS 2006.
  pprPush(g, seedMass(g, seeds), alpha, eps, lazy, weighted)

proc approximatePersonalizedPageRank*[N](g: Graph[N], seeds: Table[N, float],
    alpha: float = 0.15, eps: float = 1.0e-4, lazy: bool = true,
    weighted: bool = true): PageRankPushResult[N] =
  ## Weighted-seed overload of ``approximatePersonalizedPageRank``. Seed
  ## weights must be finite and nonnegative with a positive sum; they are
  ## normalized to a probability distribution. Same guarantees, complexity
  ## and reference (Andersen, Chung & Lang, FOCS 2006).
  pprPush(g, seedMass(g, seeds), alpha, eps, lazy, weighted)

# =============================================================================
# hk-relax (approximate heat kernel PageRank)
# =============================================================================

proc heatKernelTaylorDegree(t, tol: float): int =
  ## Smallest N >= 1 with exp(-t) * sum_{k > N} t^k / k! <= tol.
  let lt = ln(t)
  var n = 1
  while n < 100_000:
    let k = n + 1
    let logTerm = -t + float(k) * lt - lgamma(float(k + 1))
    if float(k + 1) > t:
      # Tail terms decay at least geometrically with ratio t / (k + 1).
      let bound = exp(logTerm) / (1.0 - t / float(k + 1))
      if bound <= tol:
        return n
    inc n
  n

proc cachedDegree[N](g: Graph[N], cache: var Table[N, float], v: N,
                     weighted: bool): float =
  cache.withValue(v, x):
    result = x[]
  do:
    result = localDegree(g, v, weighted)
    cache[v] = result

proc hkPush[N](g: Graph[N], start: seq[(N, float)], t, eps: float,
               weighted: bool): HeatKernelPushResult[N] =
  if not (t > 0.0 and t <= 700.0):
    raise newException(ValueError, "t must be in (0, 700]")
  validateTolerance(eps)
  var deg = initTable[N, float]()
  var ratio = 0.0
  for (s, m) in start:
    let d = cachedDegree(g, deg, s, weighted)
    if d > 0.0:
      ratio = max(ratio, m / d)
  let half = eps / 2.0
  let nTaylor = if ratio > 0.0: heatKernelTaylorDegree(t, half / ratio) else: 1
  # psi[j] = sum_{m=0}^{N-j} j! / (j+m)! t^m bounds the future growth of a
  # residual left at level j.
  var psi = newSeq[float](nTaylor + 1)
  psi[nTaylor] = 1.0
  for j in countdown(nTaylor - 1, 0):
    psi[j] = 1.0 + t / float(j + 1) * psi[j + 1]
  var thr = newSeq[float](nTaylor)
  for j in 0 ..< nTaylor:
    thr[j] = half / (float(nTaylor) * psi[j])

  var levels = newSeq[Table[N, float]](nTaylor)
  for j in 0 ..< nTaylor:
    levels[j] = initTable[N, float]()
  var x = initTable[N, float]()
  var queue = initDeque[(N, int)]()
  let scale = exp(-t)
  for (s, m) in start:
    levels[0].mgetOrPut(s, 0.0) += m * scale
  for s, r in levels[0].pairs:
    if r > 0.0 and r >= thr[0] * deg[s]:
      queue.addLast((s, 0))

  var pushes, work = 0
  while queue.len > 0:
    let (v, j) = queue.popFirst()
    let m = levels[j][v]
    levels[j][v] = 0.0
    inc pushes
    let dv = cachedDegree(g, deg, v, weighted)
    if dv == 0.0:
      # Only seeds (level 0) can be isolated; the walk stays put, so the
      # untruncated series returns the seed mass m * e^t exactly.
      x.mgetOrPut(v, 0.0) += m * (if j == 0: exp(t) else: psi[j])
      continue
    x.mgetOrPut(v, 0.0) += m
    let coef = t / float(j + 1) * m / dv
    let nextLevel = j + 1
    for u, a in g.adj[v].pairs:
      inc work
      var w = edgeWeight(a, weighted)
      if w == 0.0:
        continue
      if u == v:
        w *= 2.0
      let add = coef * w
      if nextLevel == nTaylor:
        x.mgetOrPut(u, 0.0) += add
      else:
        let du = cachedDegree(g, deg, u, weighted)
        let limit = thr[nextLevel] * du
        var old, now: float
        levels[nextLevel].withValue(u, r):
          old = r[]
          r[] += add
          now = r[]
        do:
          old = 0.0
          now = add
          levels[nextLevel][u] = add
        if old < limit and now >= limit:
          queue.addLast((u, nextLevel))

  var seen = initTable[N, bool]()
  for v in x.keys:
    seen[v] = true
  for j in 0 ..< nTaylor:
    for v in levels[j].keys:
      seen[v] = true
  result.heat = initTable[N, float]()
  for v, h in x.pairs:
    if h > 0.0:
      result.heat[v] = h
  result.taylorDegree = nTaylor
  result.pushes = pushes
  result.work = work
  result.touched = seen.len

proc approximateHeatKernelPageRank*[N](g: Graph[N], seeds: openArray[N],
    t: float = 10.0, eps: float = 1.0e-4,
    weighted: bool = true): HeatKernelPushResult[N] =
  ## Approximate the heat kernel PageRank ``h = s exp(-t (I - D^-1 A))``
  ## (Chung 2007) of the seed distribution ``s`` with hk-relax.
  ##
  ## The Taylor degree ``N`` is the smallest one whose truncation error is
  ## at most ``eps / 2`` in the degree-normalized norm; residuals of Taylor
  ## level ``j`` are pushed while ``r(v, j) >= eps d(v) / (2 N psi_j(t))``.
  ## The result satisfies ``0 <= h(v) - x(v) < eps * d(v)`` for every node
  ## with positive degree; isolated seeds keep exactly their seed mass.
  ##
  ## Complexity: strongly local; the work depends on ``t``, ``eps`` and the
  ## seed volume but not on the graph size (Kloster & Gleich bound the
  ## number of pushes by ``O(N e^t / eps)``). ``weighted = true`` scans each
  ## touched node's adjacency once to obtain its weighted degree.
  ##
  ## Raises ``ValueError`` for an empty seed set, ``t`` outside ``(0, 700]``,
  ## non-positive/non-finite ``eps`` or invalid weights; ``NodeNotFound`` for
  ## seeds not in ``g``.
  ##
  ## References: F. Chung, "The heat kernel as the pagerank of a graph",
  ## PNAS 2007; K. Kloster, D. F. Gleich, "Heat kernel based community
  ## detection", KDD 2014.
  hkPush(g, seedMass(g, seeds), t, eps, weighted)

proc approximateHeatKernelPageRank*[N](g: Graph[N], seeds: Table[N, float],
    t: float = 10.0, eps: float = 1.0e-4,
    weighted: bool = true): HeatKernelPushResult[N] =
  ## Weighted-seed overload of ``approximateHeatKernelPageRank``; seed
  ## weights are normalized to sum to one. Same guarantees, complexity and
  ## references (Chung, PNAS 2007; Kloster & Gleich, KDD 2014).
  hkPush(g, seedMass(g, seeds), t, eps, weighted)

# =============================================================================
# Sweep cut
# =============================================================================

proc sweepCut*[N](g: Graph[N], scores: Table[N, float], weighted: bool = true,
                  degreeNormalized: bool = true,
                  graphVolume: float = -1.0): SweepCutResult[N] =
  ## Sweep the nodes with positive score in decreasing order of
  ## ``score(v) / d(v)`` (or ``score(v)`` when ``degreeNormalized = false``)
  ## and return the prefix of minimum conductance
  ## ``cut(S) / min(vol(S), vol(G) - vol(S))``.
  ##
  ## Ties in the ordering keep the iteration order of ``scores``; ties in
  ## conductance pick the shortest prefix. Nodes of degree zero sort first.
  ## Prefixes whose smaller side has zero volume are invalid (profile value
  ## ``Inf``); if no prefix is valid the cluster is empty with conductance
  ## ``Inf``.
  ##
  ## ``graphVolume`` is ``vol(G)``; a negative value computes it: O(1) when
  ## ``weighted = false`` (``2 * numberOfEdges``), otherwise an O(V + E) scan.
  ## Pass it explicitly to keep weighted sweeps strictly local.
  ##
  ## Complexity: ``O(k log k + vol(support))`` for ``k`` scored nodes.
  ## Raises ``NodeNotFound`` for scored nodes not in ``g`` and ``ValueError``
  ## for NaN scores or invalid weights.
  ##
  ## Reference: R. Andersen, F. Chung, K. Lang, "Local graph partitioning
  ## using PageRank vectors", FOCS 2006 (sweep over ``p / d``).
  var nodes: seq[N]
  var degs: seq[float]
  var cand: seq[(float, int)]
  for v, s in scores.pairs:
    if not g.adj.hasKey(v):
      raise newException(NodeNotFound, "scored node not found in graph")
    if s != s:
      raise newException(ValueError, "scores must not be NaN")
    if s <= 0.0:
      continue
    let d = localDegree(g, v, weighted)
    let key =
      if not degreeNormalized: s
      elif d > 0.0: s / d
      else: Inf
    cand.add((key, nodes.len))
    nodes.add(v)
    degs.add(d)
  cand.sort(proc (a, b: (float, int)): int = cmp(b[0], a[0]))

  let volG =
    if graphVolume >= 0.0: graphVolume
    else: graphVolumeOf(g, weighted)
  var inSet = initTable[N, int](cand.len)
  var vol, cut = 0.0
  var best = Inf
  var bestLen = 0
  var bestVol, bestCut = 0.0
  result.order = newSeqOfCap[N](cand.len)
  result.profile = newSeqOfCap[float](cand.len)
  for i, c in cand:
    let v = nodes[c[1]]
    inSet[v] = i
    var inside = 0.0
    for u, a in g.adj[v].pairs:
      if inSet.hasKey(u):
        inside += edgeWeight(a, weighted)
    vol += degs[c[1]]
    cut += degs[c[1]] - 2.0 * inside
    if cut < 0.0:
      cut = 0.0
    let denom = min(vol, volG - vol)
    let phi = if denom > 0.0: cut / denom else: Inf
    result.order.add(v)
    result.profile.add(phi)
    if phi < best:
      best = phi
      bestLen = i + 1
      bestVol = vol
      bestCut = cut
  result.cluster = result.order[0 ..< bestLen]
  result.conductance = best
  result.volume = bestVol
  result.cut = bestCut

# =============================================================================
# Local clustering drivers
# =============================================================================

proc pageRankNibble*[N](g: Graph[N], seeds: openArray[N],
    alpha: float = 0.15, eps: float = 1.0e-4, lazy: bool = true,
    weighted: bool = true, graphVolume: float = -1.0): SweepCutResult[N] =
  ## PageRank-Nibble: ``approximatePersonalizedPageRank`` followed by
  ## ``sweepCut`` over ``p(v) / d(v)``. ``alpha`` is the teleport
  ## probability. ACL show that for a set of conductance ``phi`` a good
  ## fraction of its seeds yields a set of conductance
  ## ``O(sqrt(phi log vol(G)))`` for suitable ``alpha`` and ``eps``.
  ##
  ## Complexity: ``O(1/(eps alpha) * log(1/(eps alpha)))`` with
  ## ``weighted = false``; see ``approximatePersonalizedPageRank`` and
  ## ``sweepCut`` for the weighted case and exceptions.
  ##
  ## References: Andersen, Chung & Lang, FOCS 2006; D. A. Spielman, S.-H.
  ## Teng, "Nearly-linear time algorithms for graph partitioning, graph
  ## sparsification, and solving linear systems", STOC 2004 (Nibble).
  let pr = approximatePersonalizedPageRank(g, seeds, alpha, eps, lazy, weighted)
  sweepCut(g, pr.ppr, weighted, true, graphVolume)

proc localCluster*[N](g: Graph[N], seeds: openArray[N],
    diffusion: LocalDiffusionKind = ldkPageRank, alpha: float = 0.15,
    t: float = 10.0, eps: float = 1.0e-4, weighted: bool = true,
    graphVolume: float = -1.0): SweepCutResult[N] =
  ## Find a low-conductance cluster around ``seeds``: run the chosen local
  ## diffusion (``ldkPageRank``: lazy ACL push with teleport ``alpha``;
  ## ``ldkHeatKernel``: hk-relax with time ``t``) with tolerance ``eps`` and
  ## return the best ``sweepCut`` of the degree-normalized scores.
  ##
  ## Complexity is that of the diffusion plus the sweep; strongly local when
  ## ``weighted = false`` or ``graphVolume`` is supplied. Raises like
  ## ``approximatePersonalizedPageRank`` / ``approximateHeatKernelPageRank``.
  ##
  ## References: Andersen, Chung & Lang, FOCS 2006; Kloster & Gleich,
  ## "Heat kernel based community detection", KDD 2014.
  case diffusion
  of ldkPageRank:
    let pr = approximatePersonalizedPageRank(g, seeds, alpha, eps, true, weighted)
    sweepCut(g, pr.ppr, weighted, true, graphVolume)
  of ldkHeatKernel:
    let hk = approximateHeatKernelPageRank(g, seeds, t, eps, weighted)
    sweepCut(g, hk.heat, weighted, true, graphVolume)
