## Planarity testing, planar embeddings and straight-line planar drawings.
##
## - ``isPlanar`` / ``checkPlanarity`` — linear-time Left-Right (LR)
##   planarity test of de Fraysseix & Rosenstiehl in the formulation of
##   Brandes, including the embedding phase that yields a combinatorial
##   embedding (rotation system).
## - ``PlanarEmbedding`` — rotation system (clockwise neighbour order of every
##   node) with face traversal (``traverseFace``, ``faces``) and validation
##   (``checkStructure``).
## - ``kuratowskiSubgraph`` — a subdivision of K5 or K3,3 that certifies
##   non-planarity (Kuratowski's theorem).
## - ``combinatorialEmbeddingToPos`` — crossing-free straight-line drawing on
##   an integer grid (shift method of de Fraysseix, Pach & Pollack in the
##   linear-time implementation of Chrobak & Payne).
##
## Directed graphs are handled by ignoring edge directions. Self-loops never
## affect planarity and are ignored; antiparallel ``DiGraph`` edges
## ``u -> v`` / ``v -> u`` are merged into one undirected edge.
##
## All algorithms run on int-indexed arrays and are iterative (no recursion),
## so paths or cycles with hundreds of thousands of nodes are handled without
## stack overflow.
##
## References:
##
## - Brandes, U.: "The Left-Right Planarity Test", manuscript, 2009.
## - de Fraysseix, H. and Rosenstiehl, P.: "A characterization of planar
##   graphs by Tremaux orders", Combinatorica 5(2):127-135, 1985.
## - de Fraysseix, H., Ossona de Mendez, P. and Rosenstiehl, P.: "Tremaux
##   trees and planarity", Int. J. Found. Comput. Sci. 17(5):1017-1029, 2006.
## - de Fraysseix, H., Pach, J. and Pollack, R.: "How to draw a planar graph
##   on a grid", Combinatorica 10(1):41-51, 1990.
## - Chrobak, M. and Payne, T. H.: "A linear-time algorithm for drawing a
##   planar graph on a grid", Inf. Process. Lett. 54(4):241-246, 1995.
## - Kuratowski, K.: "Sur le probleme des courbes gauches en topologie",
##   Fund. Math. 15:271-283, 1930.

import std/[tables, sets]
import ../types, ../graph, ../digraph

type
  PlanarEmbedding*[N] = object
    ## Combinatorial planar embedding (rotation system): for every node the
    ## cyclic clockwise order of its neighbours. Obtain one from
    ## ``checkPlanarity`` or build one with ``newPlanarEmbedding``.
    ##
    ## Stored as a CSR array of half-edges; ``twin`` links every half-edge
    ## ``u -> v`` to its reverse ``v -> u``.
    nodeList: seq[N]
    index: Table[N, int]
    off: seq[int]      ## CSR offsets, len = numberOfNodes + 1
    nbr: seq[int]      ## half-edge target (node index), clockwise per node
    twin: seq[int]     ## position of the reverse half-edge, -1 if missing
    src: seq[int]      ## half-edge origin (node index)
    wellFormed: bool   ## symmetric, no self-loops, no duplicate neighbours

  PlanarityResult*[N] = object
    ## Result of ``checkPlanarity``.
    isPlanar*: bool                    ## true iff the graph is planar
    embedding*: PlanarEmbedding[N]     ## valid only when ``isPlanar``
    counterexample*: Graph[N]          ## Kuratowski subgraph when requested
                                       ## and the graph is not planar

  Rotation = object
    off, nbr, twin: seq[int]

  LRInterval = object
    low, high: int

  LRPair = object
    left, right: LRInterval
    id: int

  LRState = object
    height, parentEdge: seq[int]
    src, dst: seq[int]
    lowpt, lowpt2, nesting: seq[int]
    refE, side, lowptEdge, stackBottom: seq[int]
    s: seq[LRPair]
    nextId: int

const noInterval = LRInterval(low: -1, high: -1)

# ---------------------------------------------------------------------------
# Left-Right planarity test (Brandes 2009), iterative port on int arrays
# ---------------------------------------------------------------------------

func isEmpty(i: LRInterval): bool {.inline.} = i.low < 0 and i.high < 0

func conflicting(st: LRState, i: LRInterval, b: int): bool {.inline.} =
  i.high >= 0 and st.lowpt[i.high] > st.lowpt[b]

func lowest(st: LRState, p: LRPair): int =
  result = high(int)
  if p.left.low >= 0: result = st.lowpt[p.left.low]
  if p.right.low >= 0: result = min(result, st.lowpt[p.right.low])

func topId(st: LRState): int {.inline.} =
  if st.s.len > 0: st.s[^1].id else: -1

proc pushPair(st: var LRState, p: LRPair) =
  var q = p
  q.id = st.nextId
  inc st.nextId
  st.s.add q

proc addConstraints(st: var LRState, ei, e: int): bool =
  var p = LRPair(left: noInterval, right: noInterval)
  # merge return edges of ei into p.right
  while st.s.len > 0:
    var q = st.s.pop()
    if not q.left.isEmpty: swap(q.left, q.right)
    if not q.left.isEmpty: return false
    if q.right.low >= 0 and st.lowpt[q.right.low] > st.lowpt[e]:
      if p.right.isEmpty: p.right = q.right
      elif p.right.low >= 0: st.refE[p.right.low] = q.right.high
      p.right.low = q.right.low
    elif q.right.low >= 0:
      st.refE[q.right.low] = st.lowptEdge[e]
    if st.topId == st.stackBottom[ei]: break
  # merge conflicting return edges of e1 .. e(i-1) into p.left
  while st.s.len > 0 and (st.conflicting(st.s[^1].left, ei) or
                          st.conflicting(st.s[^1].right, ei)):
    var q = st.s.pop()
    if st.conflicting(q.right, ei): swap(q.left, q.right)
    if st.conflicting(q.right, ei): return false
    if p.right.low >= 0: st.refE[p.right.low] = q.right.high
    if q.right.low >= 0: p.right.low = q.right.low
    if p.left.isEmpty: p.left = q.left
    elif p.left.low >= 0: st.refE[p.left.low] = q.left.high
    p.left.low = q.left.low
  if not (p.left.isEmpty and p.right.isEmpty):
    st.pushPair(p)
  true

proc removeBackEdges(st: var LRState, e: int) =
  let u = st.src[e]
  # drop entire conflict pairs whose return edges all end at u
  while st.s.len > 0 and st.lowest(st.s[^1]) == st.height[u]:
    let p = st.s.pop()
    if p.left.low >= 0: st.side[p.left.low] = -1
  if st.s.len > 0:
    # one more conflict pair to consider (identity is preserved)
    var p = st.s.pop()
    while p.left.high >= 0 and st.dst[p.left.high] == u:
      p.left.high = st.refE[p.left.high]
    if p.left.high < 0 and p.left.low >= 0:
      st.refE[p.left.low] = p.right.low
      st.side[p.left.low] = -1
      p.left.low = -1
    while p.right.high >= 0 and st.dst[p.right.high] == u:
      p.right.high = st.refE[p.right.high]
    if p.right.high < 0 and p.right.low >= 0:
      st.refE[p.right.low] = p.left.low
      st.side[p.right.low] = -1
      p.right.low = -1
    st.s.add p
  # side of e is the side of a highest return edge
  if st.lowpt[e] < st.height[u] and st.s.len > 0:
    let hl = st.s[^1].left.high
    let hr = st.s[^1].right.high
    if hl >= 0 and (hr < 0 or st.lowpt[hl] > st.lowpt[hr]):
      st.refE[e] = hl
    else:
      st.refE[e] = hr

proc sign(st: var LRState, e: int, chain: var seq[int]): int =
  ## Resolves relative sides into absolute ones along the ``ref`` chain.
  chain.setLen(0)
  var x = e
  while st.refE[x] >= 0:
    chain.add x
    x = st.refE[x]
  var nxt = x
  for i in countdown(chain.high, 0):
    let y = chain[i]
    st.side[y] *= st.side[nxt]
    st.refE[y] = -1
    nxt = y
  st.side[e]

proc bucketOrder(n: int; src, key: seq[int]; minKey, maxKey: int;
                 ooff, oedge: var seq[int]) =
  ## Groups edges by ``src`` with each group sorted by ``key`` (stable
  ## counting sort, O(n + m + maxKey - minKey)).
  let m = src.len
  let span = maxKey - minKey + 1
  var cnt = newSeq[int](span + 1)
  for k in 0 ..< m: inc cnt[key[k] - minKey + 1]
  for i in 1 .. span: cnt[i] += cnt[i - 1]
  var byKey = newSeq[int](m)
  for k in 0 ..< m:
    let b = key[k] - minKey
    byKey[cnt[b]] = k
    inc cnt[b]
  ooff = newSeq[int](n + 1)
  for k in 0 ..< m: inc ooff[src[k] + 1]
  for v in 0 ..< n: ooff[v + 1] += ooff[v]
  var fill = ooff
  oedge = newSeq[int](m)
  for k in byKey:
    oedge[fill[src[k]]] = k
    inc fill[src[k]]

proc lrPlanarity(n: int; eu, ev: seq[int]; embed: bool;
                 rot: var Rotation): bool =
  ## Core LR planarity test on nodes ``0 ..< n`` and the simple undirected
  ## edges ``(eu[k], ev[k])``. When ``embed`` is true and the graph is planar,
  ## ``rot`` receives a clockwise rotation system.
  let m = eu.len
  var deg = newSeq[int](n)
  for k in 0 ..< m:
    inc deg[eu[k]]
    inc deg[ev[k]]
  var nonIsolated = 0
  for v in 0 ..< n:
    if deg[v] > 0: inc nonIsolated
  if nonIsolated > 2 and m > 3 * nonIsolated - 6:
    return false

  # adjacency in CSR form: (neighbour, edge id)
  var aoff = newSeq[int](n + 1)
  for v in 0 ..< n: aoff[v + 1] = aoff[v] + deg[v]
  var anbr = newSeq[int](2 * m)
  var aedge = newSeq[int](2 * m)
  var ind = newSeq[int](n)
  for v in 0 ..< n: ind[v] = aoff[v]
  for k in 0 ..< m:
    let a = eu[k]
    let b = ev[k]
    anbr[ind[a]] = b
    aedge[ind[a]] = k
    inc ind[a]
    anbr[ind[b]] = a
    aedge[ind[b]] = k
    inc ind[b]
  for v in 0 ..< n: ind[v] = aoff[v]

  var st: LRState
  st.height = newSeq[int](n)
  st.parentEdge = newSeq[int](n)
  for v in 0 ..< n:
    st.height[v] = -1
    st.parentEdge[v] = -1
  st.src = newSeq[int](m)
  st.dst = newSeq[int](m)
  st.lowpt = newSeq[int](m)
  st.lowpt2 = newSeq[int](m)
  st.nesting = newSeq[int](m)
  var oriented = newSeq[bool](m)
  var roots: seq[int]
  var stack: seq[int]

  # Phase 1: DFS orientation, lowpoints and nesting depths
  for r in 0 ..< n:
    if st.height[r] != -1: continue
    st.height[r] = 0
    roots.add r
    stack.add r
    while stack.len > 0:
      let v = stack.pop()
      let e = st.parentEdge[v]
      while ind[v] < aoff[v + 1]:
        let w = anbr[ind[v]]
        let k = aedge[ind[v]]
        if not oriented[k]:
          oriented[k] = true
          st.src[k] = v
          st.dst[k] = w
          st.lowpt[k] = st.height[v]
          st.lowpt2[k] = st.height[v]
          if st.height[w] == -1:          # tree edge: descend first
            st.parentEdge[w] = k
            st.height[w] = st.height[v] + 1
            stack.add v
            stack.add w
            break
          st.lowpt[k] = st.height[w]      # back edge
        elif st.src[k] != v:
          inc ind[v]                      # already oriented the other way
          continue
        st.nesting[k] = 2 * st.lowpt[k]
        if st.lowpt2[k] < st.height[v]: inc st.nesting[k]   # chordal
        if e >= 0:
          if st.lowpt[k] < st.lowpt[e]:
            st.lowpt2[e] = min(st.lowpt[e], st.lowpt2[k])
            st.lowpt[e] = st.lowpt[k]
          elif st.lowpt[k] > st.lowpt[e]:
            st.lowpt2[e] = min(st.lowpt2[e], st.lowpt[k])
          else:
            st.lowpt2[e] = min(st.lowpt2[e], st.lowpt2[k])
        inc ind[v]

  # out-edges ordered by nesting depth (counting sort keeps this linear)
  var ooff, oedge: seq[int]
  var maxNest = 0
  for k in 0 ..< m: maxNest = max(maxNest, st.nesting[k])
  bucketOrder(n, st.src, st.nesting, 0, maxNest, ooff, oedge)

  # Phase 2: testing
  st.refE = newSeq[int](m)
  st.side = newSeq[int](m)
  st.lowptEdge = newSeq[int](m)
  st.stackBottom = newSeq[int](m)
  for k in 0 ..< m:
    st.refE[k] = -1
    st.side[k] = 1
    st.lowptEdge[k] = -1
  var visited = newSeq[bool](m)
  for v in 0 ..< n: ind[v] = ooff[v]
  for root in roots:
    stack.add root
    while stack.len > 0:
      let v = stack.pop()
      let e = st.parentEdge[v]
      var descended = false
      while ind[v] < ooff[v + 1]:
        let ei = oedge[ind[v]]
        if not visited[ei]:
          st.stackBottom[ei] = st.topId
          if ei == st.parentEdge[st.dst[ei]]:    # tree edge
            visited[ei] = true
            stack.add v
            stack.add st.dst[ei]
            descended = true
            break
          st.lowptEdge[ei] = ei                  # back edge
          st.pushPair(LRPair(left: noInterval,
                             right: LRInterval(low: ei, high: ei)))
        if st.lowpt[ei] < st.height[v]:          # ei has return edges
          if ind[v] == ooff[v]:
            st.lowptEdge[e] = st.lowptEdge[ei]
          elif not st.addConstraints(ei, e):
            return false
        inc ind[v]
      if not descended and e >= 0:
        st.removeBackEdges(e)

  if not embed:
    return true

  # Phase 3: embedding
  var chain: seq[int]
  var signed = newSeq[int](m)
  var maxAbs = 1
  for k in 0 ..< m:
    signed[k] = st.sign(k, chain) * (st.nesting[k] + 1)
    maxAbs = max(maxAbs, abs(signed[k]))
  bucketOrder(n, st.src, signed, -maxAbs, maxAbs, ooff, oedge)

  # circular doubly linked half-edge lists; 2k = src->dst, 2k+1 = dst->src
  var cwH = newSeq[int](2 * m)
  var ccwH = newSeq[int](2 * m)
  var firstH = newSeq[int](n)
  for v in 0 ..< n: firstH[v] = -1

  template insertAfter(r, h: int) =
    let nx = cwH[r]
    cwH[r] = h
    ccwH[h] = r
    cwH[h] = nx
    ccwH[nx] = h

  template insertBefore(r, h: int) =
    let pv = ccwH[r]
    ccwH[r] = h
    cwH[h] = r
    ccwH[h] = pv
    cwH[pv] = h

  for v in 0 ..< n:
    var prev = -1
    for i in ooff[v] ..< ooff[v + 1]:
      let h = 2 * oedge[i]
      if prev < 0:
        cwH[h] = h
        ccwH[h] = h
        firstH[v] = h
      else:
        insertAfter(prev, h)
      prev = h

  var leftRef = newSeq[int](n)
  var rightRef = newSeq[int](n)
  for v in 0 ..< n: ind[v] = ooff[v]
  for root in roots:
    stack.add root
    while stack.len > 0:
      let v = stack.pop()
      while ind[v] < ooff[v + 1]:
        let ei = oedge[ind[v]]
        inc ind[v]
        let w = st.dst[ei]
        let h = 2 * ei + 1
        if ei == st.parentEdge[w]:                # tree edge
          if firstH[w] < 0:
            cwH[h] = h
            ccwH[h] = h
          else:
            insertBefore(firstH[w], h)
          firstH[w] = h
          leftRef[v] = 2 * ei
          rightRef[v] = 2 * ei
          stack.add v
          stack.add w
          break
        if st.side[ei] == 1:                      # back edge on the right
          insertAfter(rightRef[w], h)
        else:                                     # back edge on the left
          insertBefore(leftRef[w], h)
          leftRef[w] = h

  # extract the CSR rotation system
  rot.off = newSeq[int](n + 1)
  for v in 0 ..< n: rot.off[v + 1] = rot.off[v] + deg[v]
  rot.nbr = newSeq[int](2 * m)
  rot.twin = newSeq[int](2 * m)
  var posOf = newSeq[int](2 * m)
  for v in 0 ..< n:
    let f = firstH[v]
    if f < 0: continue
    var h = f
    var p = rot.off[v]
    while true:
      posOf[h] = p
      rot.nbr[p] = (if (h and 1) == 0: st.dst[h shr 1] else: st.src[h shr 1])
      inc p
      h = cwH[h]
      if h == f: break
  for h in 0 ..< 2 * m:
    rot.twin[posOf[h]] = posOf[h xor 1]
  true

# ---------------------------------------------------------------------------
# Conversion between generic graphs and int-indexed edge lists
# ---------------------------------------------------------------------------

proc collectEdges[N](g: Graph[N]; nodes: var seq[N]; index: var Table[N, int];
                     eu, ev: var seq[int]) =
  index = initTable[N, int](g.adj.len)
  nodes = newSeqOfCap[N](g.adj.len)
  for u in g.adj.keys:
    index[u] = nodes.len
    nodes.add u
  for u, nb in g.adj.pairs:
    let iu = index[u]
    for v in nb.keys:
      let iv = index[v]
      if iu < iv:
        eu.add iu
        ev.add iv

proc collectEdges[N](g: DiGraph[N]; nodes: var seq[N]; index: var Table[N, int];
                     eu, ev: var seq[int]) =
  index = initTable[N, int](g.adj.len)
  nodes = newSeqOfCap[N](g.adj.len)
  for u in g.adj.keys:
    index[u] = nodes.len
    nodes.add u
  for u, nb in g.adj.pairs:
    let iu = index[u]
    for v in nb.keys:
      let iv = index[v]
      if iu == iv: continue
      if iu < iv or u notin g.adj[v]:
        eu.add iu
        ev.add iv

proc lrIsPlanar(n: int; eu, ev: seq[int]): bool =
  var rot: Rotation
  lrPlanarity(n, eu, ev, false, rot)

proc kuratowskiEdges(n: int; eu, ev: seq[int]): seq[int] =
  ## Edge-deletion with bisection: returns the ids of a minimal non-planar
  ## edge subset (a subdivision of K5 or K3,3). The input must be non-planar.
  let m = eu.len
  var alive = newSeq[bool](m)
  for k in 0 ..< m: alive[k] = true
  var stamp = newSeq[int](n)
  var local = newSeq[int](n)
  for v in 0 ..< n: stamp[v] = -1
  var stampId = 0
  var seu, sev: seq[int]

  proc aliveIsPlanar(): bool =
    inc stampId
    var cnt = 0
    seu.setLen(0)
    sev.setLen(0)
    for k in 0 ..< m:
      if not alive[k]: continue
      let a = eu[k]
      let b = ev[k]
      if stamp[a] != stampId:
        stamp[a] = stampId
        local[a] = cnt
        inc cnt
      if stamp[b] != stampId:
        stamp[b] = stampId
        local[b] = cnt
        inc cnt
      seu.add local[a]
      sev.add local[b]
    lrIsPlanar(cnt, seu, sev)

  var ranges: seq[(int, int)] = @[(0, m)]
  while ranges.len > 0:
    let (lo, hi) = ranges.pop()
    if hi <= lo: continue
    for k in lo ..< hi: alive[k] = false
    if not aliveIsPlanar():
      continue                 # the whole range is unnecessary
    for k in lo ..< hi: alive[k] = true
    if hi - lo == 1:
      continue                 # essential edge: keep it
    let mid = (lo + hi) div 2
    ranges.add (mid, hi)
    ranges.add (lo, mid)
  for k in 0 ..< m:
    if alive[k]: result.add k

proc buildCounterexample[N, G](g: G; nodes: seq[N]; eu, ev: seq[int];
                               kept: seq[int]): Graph[N] =
  result = newGraph[N]()
  for k in kept:
    let a = nodes[eu[k]]
    let b = nodes[ev[k]]
    result.addEdge(a, b, g.adj[a][b])

proc buildEmbedding[N](nodes: seq[N]; index: Table[N, int];
                       rot: Rotation): PlanarEmbedding[N] =
  result.nodeList = nodes
  result.index = index
  result.off = rot.off
  result.nbr = rot.nbr
  result.twin = rot.twin
  result.src = newSeq[int](rot.nbr.len)
  for v in 0 ..< nodes.len:
    for p in rot.off[v] ..< rot.off[v + 1]:
      result.src[p] = v
  result.wellFormed = true

# ---------------------------------------------------------------------------
# Public planarity API
# ---------------------------------------------------------------------------

proc isPlanar*[N](g: Graph[N]): bool =
  ## Returns true iff ``g`` can be drawn in the plane without edge crossings.
  ##
  ## Uses the Left-Right planarity test (de Fraysseix & Rosenstiehl 1985;
  ## Brandes 2009) in O(n + m) time and memory. The implementation is
  ## iterative and handles graphs with hundreds of thousands of nodes.
  ## Self-loops are ignored; the empty graph and graphs with at most four
  ## nodes are planar.
  var nodes: seq[N]
  var index: Table[N, int]
  var eu, ev: seq[int]
  collectEdges(g, nodes, index, eu, ev)
  lrIsPlanar(nodes.len, eu, ev)

proc isPlanar*[N](g: DiGraph[N]): bool =
  ## Planarity test for a directed graph; edge directions are ignored and
  ## antiparallel edges count once. O(n + m), see ``isPlanar`` for ``Graph``.
  var nodes: seq[N]
  var index: Table[N, int]
  var eu, ev: seq[int]
  collectEdges(g, nodes, index, eu, ev)
  lrIsPlanar(nodes.len, eu, ev)

proc checkPlanarityImpl[N, G](g: G; counterexample: bool): PlanarityResult[N] =
  var nodes: seq[N]
  var index: Table[N, int]
  var eu, ev: seq[int]
  collectEdges(g, nodes, index, eu, ev)
  var rot: Rotation
  result.isPlanar = lrPlanarity(nodes.len, eu, ev, true, rot)
  result.counterexample = newGraph[N]()
  if result.isPlanar:
    result.embedding = buildEmbedding(nodes, index, rot)
  elif counterexample:
    let kept = kuratowskiEdges(nodes.len, eu, ev)
    result.counterexample = buildCounterexample(g, nodes, eu, ev, kept)

proc checkPlanarity*[N](g: Graph[N], counterexample = false): PlanarityResult[N] =
  ## Tests planarity and returns a certificate, like
  ## ``networkx.check_planarity``.
  ##
  ## If ``g`` is planar, ``result.embedding`` is a planar embedding
  ## (rotation system) of ``g`` containing every node (isolated nodes have an
  ## empty rotation; self-loops are dropped). Otherwise, if
  ## ``counterexample`` is true, ``result.counterexample`` is a Kuratowski
  ## subgraph (see ``kuratowskiSubgraph``); it is an empty graph otherwise.
  ##
  ## Complexity: O(n + m) (LR test with embedding phase, Brandes 2009);
  ## computing the counterexample costs O(m * (n + m)) in the worst case.
  checkPlanarityImpl[N, Graph[N]](g, counterexample)

proc checkPlanarity*[N](g: DiGraph[N], counterexample = false): PlanarityResult[N] =
  ## ``checkPlanarity`` for a directed graph; edge directions are ignored and
  ## the embedding / counterexample are undirected.
  checkPlanarityImpl[N, DiGraph[N]](g, counterexample)

proc kuratowskiSubgraphImpl[N, G](g: G): Graph[N] =
  var nodes: seq[N]
  var index: Table[N, int]
  var eu, ev: seq[int]
  collectEdges(g, nodes, index, eu, ev)
  if lrIsPlanar(nodes.len, eu, ev):
    raise newException(NimNetUnfeasible,
      "kuratowskiSubgraph: graph is planar, no Kuratowski subgraph exists")
  let kept = kuratowskiEdges(nodes.len, eu, ev)
  buildCounterexample(g, nodes, eu, ev, kept)

proc kuratowskiSubgraph*[N](g: Graph[N]): Graph[N] =
  ## Returns a subgraph of the non-planar graph ``g`` that is a subdivision
  ## of K5 or K3,3 (Kuratowski 1930), certifying non-planarity. Edge
  ## attributes are copied from ``g``; only endpoints of kept edges appear.
  ##
  ## Method: edge deletion — an edge (or, by bisection, a whole block of
  ## edges) is removed whenever the remainder stays non-planar, so the result
  ## is a minimal non-planar subgraph, i.e. a Kuratowski subdivision. Each
  ## step is one O(n + m) LR test; worst case O(m * (n + m)), typically
  ## O(k log m) tests for a counterexample with k edges.
  ##
  ## Raises ``NimNetUnfeasible`` if ``g`` is planar.
  kuratowskiSubgraphImpl[N, Graph[N]](g)

proc kuratowskiSubgraph*[N](g: DiGraph[N]): Graph[N] =
  ## ``kuratowskiSubgraph`` for a directed graph (directions ignored); the
  ## result is undirected. Raises ``NimNetUnfeasible`` if ``g`` is planar.
  kuratowskiSubgraphImpl[N, DiGraph[N]](g)

# ---------------------------------------------------------------------------
# PlanarEmbedding
# ---------------------------------------------------------------------------

proc newPlanarEmbedding*[N](rotation: openArray[(N, seq[N])]): PlanarEmbedding[N] =
  ## Builds an embedding from an explicit rotation system: each entry is a
  ## node and its neighbours in clockwise order. Neighbours that have no
  ## entry of their own are added with an empty rotation. The result is not
  ## validated; use ``checkStructure``. O(n + m) expected time.
  ##
  ## Raises ``NimNetError`` if a node has more than one entry.
  result.index = initTable[N, int]()
  for i in 0 ..< rotation.len:
    if rotation[i][0] in result.index:
      raise newException(NimNetError,
        "newPlanarEmbedding: duplicate node in rotation system")
    result.index[rotation[i][0]] = result.nodeList.len
    result.nodeList.add rotation[i][0]
  for i in 0 ..< rotation.len:
    for w in rotation[i][1]:
      if w notin result.index:
        result.index[w] = result.nodeList.len
        result.nodeList.add w
  let n = result.nodeList.len
  result.off = newSeq[int](n + 1)
  for i in 0 ..< rotation.len:
    result.off[i + 1] = rotation[i][1].len
  for v in 0 ..< n: result.off[v + 1] += result.off[v]
  let h = result.off[n]
  result.nbr = newSeq[int](h)
  result.src = newSeq[int](h)
  result.twin = newSeq[int](h)
  for i in 0 ..< rotation.len:
    var p = result.off[i]
    for w in rotation[i][1]:
      result.nbr[p] = result.index[w]
      result.src[p] = i
      inc p
  result.wellFormed = true
  var where = initTable[int64, int]()
  for p in 0 ..< h:
    if result.src[p] == result.nbr[p]: result.wellFormed = false
    let key = int64(result.src[p]) * int64(n) + int64(result.nbr[p])
    if key in where: result.wellFormed = false
    else: where[key] = p
  for p in 0 ..< h:
    let key = int64(result.nbr[p]) * int64(n) + int64(result.src[p])
    result.twin[p] = where.getOrDefault(key, -1)
    if result.twin[p] < 0: result.wellFormed = false

proc numberOfNodes*[N](emb: PlanarEmbedding[N]): int {.inline.} =
  ## Number of nodes of the embedding. O(1).
  emb.nodeList.len

proc numberOfEdges*[N](emb: PlanarEmbedding[N]): int {.inline.} =
  ## Number of undirected edges (half-edges / 2). O(1).
  emb.nbr.len div 2

proc hasNode*[N](emb: PlanarEmbedding[N], v: N): bool {.inline.} =
  ## True if ``v`` is a node of the embedding. O(1) expected.
  v in emb.index

proc contains*[N](emb: PlanarEmbedding[N], v: N): bool {.inline.} =
  ## Enables ``v in emb``.
  v in emb.index

iterator nodes*[N](emb: PlanarEmbedding[N]): N =
  ## Iterates over the nodes of the embedding.
  for v in emb.nodeList: yield v

proc nodeIndex[N](emb: PlanarEmbedding[N], v: N): int =
  result = emb.index.getOrDefault(v, -1)
  if result < 0:
    raise newException(NodeNotFound, "node not in planar embedding")

proc hasEdge*[N](emb: PlanarEmbedding[N], u, v: N): bool =
  ## True if the half-edge ``u -> v`` exists. O(deg(u)).
  let iu = emb.index.getOrDefault(u, -1)
  let iv = emb.index.getOrDefault(v, -1)
  if iu < 0 or iv < 0: return false
  for p in emb.off[iu] ..< emb.off[iu + 1]:
    if emb.nbr[p] == iv: return true
  false

proc neighborsCwOrder*[N](emb: PlanarEmbedding[N], v: N): seq[N] =
  ## Neighbours of ``v`` in clockwise order. O(deg(v)).
  ## Raises ``NodeNotFound`` if ``v`` is not in the embedding.
  let iv = emb.nodeIndex(v)
  for p in emb.off[iv] ..< emb.off[iv + 1]:
    result.add emb.nodeList[emb.nbr[p]]

func nextFacePos(off, twin, src: seq[int]; p: int): int {.inline.} =
  ## Next half-edge on the face to the right of half-edge ``p = v -> w``:
  ## ``w -> x`` where ``x`` is the counter-clockwise neighbour of ``v`` at ``w``.
  let t = twin[p]
  let w = src[t]
  if t == off[w]: off[w + 1] - 1 else: t - 1

proc traverseFace*[N](emb: PlanarEmbedding[N], v, w: N): seq[N] =
  ## Returns the nodes of the face containing the half-edge ``v -> w``, in
  ## traversal order starting with ``v``. A face is traced by repeatedly
  ## moving from half-edge ``(u, x)`` to ``(x, y)`` where ``y`` is the
  ## counter-clockwise neighbour of ``u`` around ``x`` (same convention as
  ## ``networkx.PlanarEmbedding.traverse_face``). O(face length + deg(v)).
  ##
  ## Raises ``NodeNotFound`` / ``EdgeNotFound`` for missing nodes / half-edges
  ## and ``NimNetError`` if the rotation system is malformed.
  let iv = emb.nodeIndex(v)
  let iw = emb.nodeIndex(w)
  if not emb.wellFormed:
    raise newException(NimNetError, "traverseFace: malformed planar embedding")
  var start = -1
  for p in emb.off[iv] ..< emb.off[iv + 1]:
    if emb.nbr[p] == iw:
      start = p
      break
  if start < 0:
    raise newException(EdgeNotFound, "traverseFace: half-edge not in embedding")
  var p = start
  var steps = 0
  while true:
    result.add emb.nodeList[emb.src[p]]
    p = nextFacePos(emb.off, emb.twin, emb.src, p)
    inc steps
    if p == start: break
    if steps > emb.nbr.len:
      raise newException(NimNetError, "traverseFace: impossible face")

proc faces*[N](emb: PlanarEmbedding[N]): seq[seq[N]] =
  ## All faces of the embedding as node cycles (see ``traverseFace``). Every
  ## half-edge belongs to exactly one face; isolated nodes contribute no face
  ## and every connected component with at least one edge contributes its own
  ## outer face. O(n + m).
  ##
  ## Raises ``NimNetError`` if the rotation system is malformed.
  if not emb.wellFormed:
    raise newException(NimNetError, "faces: malformed planar embedding")
  var seen = newSeq[bool](emb.nbr.len)
  for start in 0 ..< emb.nbr.len:
    if seen[start]: continue
    var face: seq[N]
    var p = start
    while not seen[p]:
      seen[p] = true
      face.add emb.nodeList[emb.src[p]]
      p = nextFacePos(emb.off, emb.twin, emb.src, p)
    result.add face

proc checkStructure*[N](emb: PlanarEmbedding[N]): bool =
  ## Validates the rotation system: every half-edge ``u -> v`` has a reverse
  ## ``v -> u``, there are no self-loops or repeated neighbours, and every
  ## connected component with at least two nodes satisfies Euler's formula
  ## ``V - E + F = 2`` (equivalently ``V - E + F = 1 + C`` for the whole
  ## graph with all outer faces merged into one). O(n + m).
  if not emb.wellFormed: return false
  let n = emb.nodeList.len
  let h = emb.nbr.len
  var parent = newSeq[int](n)
  for v in 0 ..< n: parent[v] = v
  proc ufFind(parent: var seq[int], x: int): int =
    var y = x
    while parent[y] != y:
      parent[y] = parent[parent[y]]
      y = parent[y]
    y
  for p in 0 ..< h:
    let a = ufFind(parent, emb.src[p])
    let b = ufFind(parent, emb.nbr[p])
    if a != b: parent[a] = b
  var compV = newSeq[int](n)
  var compH = newSeq[int](n)
  var compF = newSeq[int](n)
  for v in 0 ..< n: inc compV[ufFind(parent, v)]
  for p in 0 ..< h: inc compH[ufFind(parent, emb.src[p])]
  var seen = newSeq[bool](h)
  for start in 0 ..< h:
    if seen[start]: continue
    inc compF[ufFind(parent, emb.src[start])]
    var p = start
    while not seen[p]:
      seen[p] = true
      p = nextFacePos(emb.off, emb.twin, emb.src, p)
    if p != start: return false
  for r in 0 ..< n:
    if compV[r] >= 2 and compV[r] - compH[r] div 2 + compF[r] != 2:
      return false
  true

proc toGraph*[N](emb: PlanarEmbedding[N]): Graph[N] =
  ## Underlying undirected graph of the embedding (all nodes and edges).
  ## O(n + m).
  result = newGraph[N]()
  for v in emb.nodeList: result.addNode(v)
  for p in 0 ..< emb.nbr.len:
    if emb.src[p] < emb.nbr[p]:
      result.addEdge(emb.nodeList[emb.src[p]], emb.nodeList[emb.nbr[p]])

# ---------------------------------------------------------------------------
# Straight-line grid drawing (de Fraysseix-Pach-Pollack / Chrobak-Payne)
# ---------------------------------------------------------------------------

func floorHalf(a: int): int {.inline.} =
  if a >= 0: a div 2 else: -((1 - a) div 2)

proc fppPositions(n: int; off, nbr, twin: seq[int]): seq[tuple[x, y: int]] =
  ## Straight-line grid drawing of a planar rotation system with ``n >= 4``
  ## nodes; follows ``networkx.combinatorial_embedding_to_pos``.
  # mutable half-edge structure: twin(h) = h xor 1, origin(h) = tgt[h xor 1]
  var tgt, cw, ccw: seq[int]
  var first = newSeq[int](n)
  for v in 0 ..< n: first[v] = -1
  let h0 = nbr.len
  var hid = newSeq[int](h0)
  var nextId = 0
  for p in 0 ..< h0:
    if p < twin[p]:
      hid[p] = nextId
      hid[twin[p]] = nextId + 1
      nextId += 2
  tgt = newSeq[int](h0)
  cw = newSeq[int](h0)
  ccw = newSeq[int](h0)
  var edgeSet = initHashSet[int64]()
  template edgeKey(a, b: int): int64 =
    int64(min(a, b)) * int64(n) + int64(max(a, b))
  for v in 0 ..< n:
    let lo = off[v]
    let hi = off[v + 1]
    if hi == lo: continue
    first[v] = hid[lo]
    for p in lo ..< hi:
      let h = hid[p]
      tgt[h] = nbr[p]
      cw[h] = hid[if p + 1 < hi: p + 1 else: lo]
      ccw[h] = hid[if p > lo: p - 1 else: hi - 1]
      edgeSet.incl edgeKey(v, nbr[p])

  template origin(h: int): int = tgt[h xor 1]
  template nextFace(h: int): int = ccw[h xor 1]

  proc newPair(tgt, cw, ccw: var seq[int]; a, b: int): int =
    result = tgt.len
    tgt.add b
    tgt.add a
    cw.add 0
    cw.add 0
    ccw.add 0
    ccw.add 0

  template insertAfter(r, h: int) =
    let nx = cw[r]
    cw[r] = h
    ccw[h] = r
    cw[h] = nx
    ccw[nx] = h

  template insertBefore(r, h: int) =
    let pv = ccw[r]
    ccw[r] = h
    cw[h] = r
    ccw[h] = pv
    cw[pv] = h

  template attachFirst(v, h: int) =
    if first[v] < 0:
      cw[h] = h
      ccw[h] = h
    else:
      insertBefore(first[v], h)
    first[v] = h

  # 1. connect the components
  var comp = newSeq[int](n)
  for v in 0 ..< n: comp[v] = -1
  var reps: seq[int]
  var stack: seq[int]
  for r in 0 ..< n:
    if comp[r] >= 0: continue
    comp[r] = reps.len
    reps.add r
    stack.add r
    while stack.len > 0:
      let v = stack.pop()
      for p in off[v] ..< off[v + 1]:
        if comp[nbr[p]] < 0:
          comp[nbr[p]] = comp[r]
          stack.add nbr[p]
  for i in 0 ..< reps.len - 1:
    let a = reps[i]
    let b = reps[i + 1]
    let h = newPair(tgt, cw, ccw, a, b)
    edgeSet.incl edgeKey(a, b)
    attachFirst(a, h)
    attachFirst(b, h xor 1)

  # 2. make the graph biconnected and collect the faces
  var counted = newSeq[bool](tgt.len)
  var faceMark = newSeq[int](n)
  for v in 0 ..< n: faceMark[v] = -1
  var faceStarts: seq[int]
  var outerFace: seq[int]
  var outerIdx = -1
  var faceId = 0
  for v in 0 ..< n:
    let f = first[v]
    if f < 0: continue
    var hv = f
    while true:
      if not counted[hv]:
        counted[hv] = true
        var face = @[v]
        faceMark[v] = faceId
        var hCur = hv
        var hNext = nextFace(hCur)
        while hNext != hv:
          let v2 = tgt[hCur]
          if faceMark[v2] == faceId:
            # v2 seen twice: add chord v1 -> v3 to ensure 2-connectedness
            let v1 = origin(hCur)
            let v3 = tgt[hNext]
            let hc = newPair(tgt, cw, ccw, v1, v3)
            counted.setLen(tgt.len)
            edgeSet.incl edgeKey(v1, v3)
            insertAfter(hCur, hc)
            insertBefore(hNext xor 1, hc xor 1)
            counted[hNext] = true
            counted[hc xor 1] = true
            hCur = hc
          else:
            faceMark[v2] = faceId
            face.add v2
            hCur = hNext
          hNext = nextFace(hCur)
          counted[hCur] = true
        faceStarts.add hv
        if face.len > outerFace.len:
          outerFace = face
          outerIdx = faceStarts.high
        inc faceId
      hv = cw[hv]
      if hv == f: break

  # 3. triangulate the internal faces
  for fi, h12start in faceStarts:
    if fi == outerIdx: continue
    var h12 = h12start
    var h23 = nextFace(h12)
    var h34 = nextFace(h23)
    let s1 = origin(h12)
    if s1 == tgt[h12] or s1 == tgt[h23]: continue
    while origin(h12) != tgt[h34]:
      let v1 = origin(h12)
      let v3 = tgt[h23]
      if edgeKey(v1, v3) in edgeSet:
        h12 = h23
        h23 = h34
      else:
        let hn = newPair(tgt, cw, ccw, v1, v3)
        edgeSet.incl edgeKey(v1, v3)
        insertAfter(h12, hn)
        insertBefore(h23 xor 1, hn xor 1)
        h12 = hn
        h23 = h34
      h34 = nextFace(h23)

  # 4. canonical ordering
  let v1 = outerFace[0]
  let v2 = outerFace[1]
  var ofCcw = newSeq[int](n)
  var ofCw = newSeq[int](n)
  for v in 0 ..< n:
    ofCcw[v] = -1
    ofCw[v] = -1
  var prev = v2
  for idx in 2 ..< outerFace.len:
    ofCcw[prev] = outerFace[idx]
    prev = outerFace[idx]
  ofCcw[prev] = v1
  prev = v1
  for idx in countdown(outerFace.len - 1, 1):
    ofCw[prev] = outerFace[idx]
    prev = outerFace[idx]
  var marked = newSeq[bool](n)
  var chords = newSeq[int](n)
  var inReady = newSeq[bool](n)
  var readyStack: seq[int]

  template isOuterFaceNbr(x, y: int): bool =
    (if ofCcw[x] < 0: ofCw[x] == y
     elif ofCw[x] < 0: ofCcw[x] == y
     else: ofCw[x] == y or ofCcw[x] == y)

  template isOnOuterFace(x: int): bool =
    (not marked[x]) and (ofCcw[x] >= 0 or x == v1)

  for v in outerFace: inReady[v] = true
  for v in outerFace:
    let f = first[v]
    var h = f
    while true:
      let w = tgt[h]
      if isOnOuterFace(w) and not isOuterFaceNbr(v, w):
        inc chords[v]
        inReady[v] = false
      h = cw[h]
      if h == f: break
  inReady[v1] = false
  inReady[v2] = false
  for v in outerFace:
    if inReady[v]: readyStack.add v

  var order = newSeq[int](n)
  var contours = newSeq[seq[int]](n)
  order[0] = v1
  order[1] = v2
  var newFaceMark = newSeq[int](n)
  for v in 0 ..< n: newFaceMark[v] = -1
  for k in countdown(n - 1, 2):
    var v = -1
    while readyStack.len > 0:
      let c = readyStack.pop()
      if inReady[c] and not marked[c]:
        v = c
        break
    if v < 0:
      raise newException(NimNetError,
        "combinatorialEmbeddingToPos: canonical ordering failed")
    inReady[v] = false
    marked[v] = true
    var wp = -1
    var wq = -1
    var hp = -1
    let f = first[v]
    var h = f
    while true:
      let w = tgt[h]
      if isOnOuterFace(w):
        if w == v1:
          wp = v1
          hp = h
        elif w == v2:
          wq = v2
        elif ofCw[w] == v:
          wp = w
          hp = h
        else:
          wq = w
      if wp >= 0 and wq >= 0: break
      h = cw[h]
      if h == f:
        raise newException(NimNetError,
          "combinatorialEmbeddingToPos: contour neighbours not found")
    var contour = @[wp]
    var hh = hp
    var w = wp
    while w != wq:
      hh = ccw[hh]
      let nxt = tgt[hh]
      contour.add nxt
      ofCw[w] = nxt
      ofCcw[nxt] = w
      w = nxt
    if contour.len == 2:
      for x in [wp, wq]:
        dec chords[x]
        if chords[x] == 0:
          inReady[x] = true
          readyStack.add x
    else:
      for i in 1 ..< contour.len - 1: newFaceMark[contour[i]] = k
      for i in 1 ..< contour.len - 1:
        let x = contour[i]
        inReady[x] = true
        let fx = first[x]
        var hx = fx
        while true:
          let y = tgt[hx]
          if isOnOuterFace(y) and not isOuterFaceNbr(x, y):
            inc chords[x]
            inReady[x] = false
            if newFaceMark[y] != k:
              inc chords[y]
              inReady[y] = false
          hx = cw[hx]
          if hx == fx: break
      for i in 1 ..< contour.len - 1:
        if inReady[contour[i]]: readyStack.add contour[i]
    order[k] = v
    contours[k] = contour

  # 5. shift method: relative offsets, then absolute positions
  var dx = newSeq[int](n)
  var y = newSeq[int](n)
  var leftT = newSeq[int](n)
  var rightT = newSeq[int](n)
  for v in 0 ..< n:
    leftT[v] = -1
    rightT[v] = -1
  let a = order[0]
  let b = order[1]
  let c = order[2]
  dx[a] = 0
  y[a] = 0
  rightT[a] = c
  dx[b] = 1
  y[b] = 0
  dx[c] = 1
  y[c] = 1
  rightT[c] = b
  for k in 3 ..< n:
    let vk = order[k]
    let cn = contours[k]
    let wp = cn[0]
    let wp1 = cn[1]
    let wq = cn[^1]
    let wq1 = cn[^2]
    let multi = cn.len > 2
    inc dx[wp1]
    inc dx[wq]
    var s = 0
    for i in 1 ..< cn.len: s += dx[cn[i]]
    dx[vk] = floorHalf(-y[wp] + s + y[wq])
    y[vk] = floorHalf(y[wp] + s + y[wq])
    dx[wq] = s - dx[vk]
    if multi: dx[wp1] -= dx[vk]
    rightT[wp] = vk
    rightT[vk] = wq
    if multi:
      leftT[vk] = wp1
      rightT[wq1] = -1
    else:
      leftT[vk] = -1
  result = newSeq[tuple[x, y: int]](n)
  var done = newSeq[bool](n)
  result[a] = (0, y[a])
  done[a] = true
  stack.setLen(0)
  stack.add a
  while stack.len > 0:
    let p = stack.pop()
    for child in [leftT[p], rightT[p]]:
      if child >= 0:
        result[child] = (result[p].x + dx[child], y[child])
        done[child] = true
        stack.add child
  for v in 0 ..< n:
    if not done[v]:
      raise newException(NimNetError,
        "combinatorialEmbeddingToPos: shift tree does not span all nodes")

proc combinatorialEmbeddingToPos*[N](emb: PlanarEmbedding[N]): Table[N, tuple[x, y: int]] =
  ## Crossing-free straight-line drawing of a planar embedding on an integer
  ## grid: node ``v`` is placed at ``result[v]`` and every edge is the
  ## straight segment between its endpoints; no two edges cross and no node
  ## lies on a non-incident edge.
  ##
  ## The embedding is first connected (one edge between consecutive
  ## components), made biconnected and internally triangulated (as
  ## ``networkx.planar_layout`` does); then a canonical ordering is computed
  ## and the shift method of de Fraysseix, Pach & Pollack (1990) is applied in
  ## the linear-time formulation of Chrobak & Payne (1995). Coordinates lie
  ## in ``[0, 2n - 4] x [0, n - 2]``. Graphs with fewer than four nodes are
  ## placed on the triangle (0, 0), (2, 0), (1, 1). O(n) time apart from
  ## O(1) expected hash-set operations.
  ##
  ## Raises ``NimNetError`` if ``checkStructure(emb)`` fails.
  if not emb.checkStructure:
    raise newException(NimNetError,
      "combinatorialEmbeddingToPos: not a valid planar embedding")
  result = initTable[N, tuple[x, y: int]]()
  let n = emb.nodeList.len
  if n < 4:
    const defaults = [(0, 0), (2, 0), (1, 1)]
    for i in 0 ..< n:
      result[emb.nodeList[i]] = (defaults[i][0], defaults[i][1])
    return
  let pos = fppPositions(n, emb.off, emb.nbr, emb.twin)
  for i in 0 ..< n:
    result[emb.nodeList[i]] = pos[i]
