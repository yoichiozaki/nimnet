## TSP (Travelling Salesman Problem) solvers
##
## Heuristics (nearest neighbor, greedy, 2-opt, Or-opt), the Christofides
## 3/2-approximation, exact Held-Karp dynamic programming, and the simulated
## annealing / threshold accepting metaheuristics. Unless stated otherwise
## the procs operate on complete weighted graphs. Tours are closed: the
## start node is repeated at the end (a single node yields ``@[node]``).

import std/[tables, sets, algorithm, math, random]
import ../types
import ../graph
import ../digraph
import ./matching

proc tspNearestNeighbor*[N](g: Graph[N], start: N): (seq[N], float) =
  ## Solve TSP using nearest neighbor heuristic.
  ## Returns (tour, total_weight).
  ## Graph should be complete with edge weights.
  let nodes = g.nodeSeq()
  let n = nodes.len
  if n <= 1:
    return (nodes, 0.0)

  var visited = initHashSet[N]()
  var tour: seq[N] = @[start]
  visited.incl(start)
  var totalWeight = 0.0
  var current = start

  while visited.len < n:
    var bestNext: N
    var bestWeight = Inf
    var found = false
    for neighbor in g.neighbors(current):
      if neighbor notin visited:
        let w = g.getEdgeAttr(current, neighbor).getWeight()
        if w < bestWeight:
          bestWeight = w
          bestNext = neighbor
          found = true
    if not found:
      break
    tour.add(bestNext)
    visited.incl(bestNext)
    totalWeight += bestWeight
    current = bestNext

  # Return to start
  if g.hasEdge(current, start):
    totalWeight += g.getEdgeAttr(current, start).getWeight()
    tour.add(start)

  result = (tour, totalWeight)

proc tspGreedy*[N](g: Graph[N]): (seq[N], float) =
  ## Solve TSP using greedy heuristic.
  ## Builds tour by adding shortest edges that don't create premature cycles.
  let nodes = g.nodeSeq()
  let n = nodes.len
  if n <= 1:
    return (nodes, 0.0)

  type WeightedEdgeEntry = tuple[weight: float, u, v: N]
  var edges: seq[WeightedEdgeEntry] = @[]
  for (u, v) in g.edges:
    let w = g.getEdgeAttr(u, v).getWeight()
    edges.add((w, u, v))
  edges.sort(proc(a, b: WeightedEdgeEntry): int = cmp(a.weight, b.weight))

  var degree = initTable[N, int]()
  var adj = initTable[N, seq[N]]()
  for node in nodes:
    degree[node] = 0
    adj[node] = @[]
  var totalWeight = 0.0
  var edgeCount = 0

  proc wouldCreatePrematureCycle(u, v: N): bool =
    if edgeCount < n - 1:
      # Check if u and v are already connected
      var visited = initHashSet[N]()
      var stack = @[u]
      visited.incl(u)
      while stack.len > 0:
        let current = stack.pop()
        if current == v:
          return true
        for neighbor in adj[current]:
          if neighbor notin visited:
            visited.incl(neighbor)
            stack.add(neighbor)
      return false
    return false

  for (w, u, v) in edges:
    if degree[u] >= 2 or degree[v] >= 2:
      continue
    if edgeCount < n - 1 and wouldCreatePrematureCycle(u, v):
      continue
    adj[u].add(v)
    adj[v].add(u)
    degree[u].inc
    degree[v].inc
    totalWeight += w
    edgeCount.inc
    if edgeCount == n:
      break

  # Build tour from adjacency list
  var tour: seq[N] = @[]
  var visited = initHashSet[N]()
  # Find start node (preferably degree-1 endpoint, else any)
  var start = nodes[0]
  for node in nodes:
    if degree[node] == 1:
      start = node
      break

  var current = start
  tour.add(current)
  visited.incl(current)
  while true:
    var moved = false
    for neighbor in adj[current]:
      if neighbor notin visited:
        tour.add(neighbor)
        visited.incl(neighbor)
        current = neighbor
        moved = true
        break
    if not moved:
      break

  tour.add(start)
  result = (tour, totalWeight)

proc tsp2Opt*[N](g: Graph[N], initialTour: seq[N]): (seq[N], float) =
  ## Improve a TSP tour using 2-opt local search.
  ## Repeatedly reverses segments that reduce total distance.
  var tour = initialTour
  let n = tour.len - 1  # exclude duplicate start node at end

  proc tourWeight(): float =
    var total = 0.0
    for i in 0 ..< tour.len - 1:
      if g.hasEdge(tour[i], tour[i+1]):
        total += g.getEdgeAttr(tour[i], tour[i+1]).getWeight()
      else:
        total += Inf
    result = total

  var improved = true
  while improved:
    improved = false
    for i in 1 ..< n - 1:
      for j in i + 1 ..< n:
        # Check if reversing segment [i..j] improves
        let a = tour[i-1]
        let b = tour[i]
        let c = tour[j]
        let d = tour[j+1]

        if not g.hasEdge(a, b) or not g.hasEdge(c, d):
          continue
        if not g.hasEdge(a, c) or not g.hasEdge(b, d):
          continue

        let oldDist = g.getEdgeAttr(a, b).getWeight() + g.getEdgeAttr(c, d).getWeight()
        let newDist = g.getEdgeAttr(a, c).getWeight() + g.getEdgeAttr(b, d).getWeight()

        if newDist < oldDist - 1e-10:
          # Reverse the segment
          var left = i
          var right = j
          while left < right:
            swap(tour[left], tour[right])
            left.inc
            right.dec
          improved = true

  result = (tour, tourWeight())

# ---------------------------------------------------------------------------
# Dense, index-based helpers shared by the procs below
# ---------------------------------------------------------------------------

type
  TspMove* = enum
    ## Neighborhood used by ``tspSimulatedAnnealing`` and
    ## ``tspThresholdAccepting``. The start node never moves.
    tmSwap      ## exchange two nodes (NetworkX move ``"1-1"``)
    tmRelocate  ## move one node to another position (NetworkX ``"1-0"``)
    tmTwoOpt    ## reverse a contiguous segment (2-opt)

  TspProposal = object
    i, j: int
    delta: float

proc tspDenseWeights[N](g: Graph[N] | DiGraph[N], nodes: var seq[N],
    indices: var Table[N, int]): seq[float] =
  ## Row-major n x n weights; ``Inf`` marks a missing edge, the diagonal is 0
  ## (self-loops are ignored). Raises ``ValueError`` for NaN or ``-Inf``.
  indices = initTable[N, int]()
  for node in g.nodes:
    indices[node] = nodes.len
    nodes.add(node)
  let n = nodes.len
  result = newSeq[float](n * n)
  for k in 0 ..< n * n:
    result[k] = Inf
  for i in 0 ..< n:
    result[i * n + i] = 0.0
  for i, node in nodes:
    for neighbor, attr in g.adj[node].pairs:
      let j = indices[neighbor]
      if i != j:
        let w = attr.weight
        if classify(w) in {fcNan, fcNegInf}:
          raise newException(ValueError, "TSP edge weights must not be NaN or -Inf")
        result[i * n + j] = w

proc tspRequireComplete[N](g: Graph[N], nodes: seq[N], w: seq[float],
    procName: string) =
  let n = nodes.len
  for node in nodes:
    var degree = g.adj[node].len
    if g.adj[node].hasKey(node):
      dec degree
    if degree != n - 1:
      raise newException(NimNetError, procName & " requires a complete graph")
  for x in w:
    if x == Inf:
      raise newException(ValueError, procName & " requires finite edge weights")

proc tspCycleWeight(w: seq[float], n: int, perm: seq[int]): float =
  if perm.len <= 1:
    return 0.0
  for k in 0 ..< perm.len:
    result += w[perm[k] * n + perm[(k + 1) mod perm.len]]

proc tspClosedTour[N](nodes: seq[N], perm: seq[int]): seq[N] =
  for i in perm:
    result.add(nodes[i])
  if perm.len > 1:
    result.add(nodes[perm[0]])

proc tspPermFromTour[N](tour: seq[N], indices: Table[N, int], n: int,
    requireAll: bool, procName: string): seq[int] =
  ## Convert a closed tour (``@[a, ..., a]``; ``@[a]`` for one node) into
  ## distinct node indices, validating it.
  if tour.len == 0:
    if requireAll and n > 0:
      raise newException(NimNetError, procName & " requires a tour visiting every node")
    return
  var body = tour.len
  if tour.len > 1:
    if tour[0] != tour[^1]:
      raise newException(NimNetError,
        procName & " requires a closed tour (first node repeated at the end)")
    body = tour.len - 1
  var seen = newSeq[bool](n)
  for k in 0 ..< body:
    let i = indices.getOrDefault(tour[k], -1)
    if i == -1:
      raise newException(NodeNotFound, procName & ": tour contains a node not in the graph")
    if seen[i]:
      raise newException(NimNetError, procName & ": tour visits a node twice")
    seen[i] = true
    result.add(i)
  if requireAll and result.len != n:
    raise newException(NimNetError, procName & " requires a tour visiting every node")

func tspImproves(newSum, oldSum: float): bool {.inline.} =
  ## Strict improvement with a relative tolerance so local search and
  ## best-tour bookkeeping cannot loop on rounding noise.
  if oldSum == Inf:
    newSum < Inf
  else:
    newSum < oldSum - 1e-12 * (abs(oldSum) + abs(newSum))

proc tspTwoOptPass(w: seq[float], n: int, perm: var seq[int]): bool =
  for i in 1 .. n - 2:
    for j in i + 1 .. n - 1:
      let a = perm[i - 1]
      let b = perm[i]
      let c = perm[j]
      let d = perm[(j + 1) mod n]
      if tspImproves(w[a * n + c] + w[b * n + d], w[a * n + b] + w[c * n + d]):
        var left = i
        var right = j
        while left < right:
          swap(perm[left], perm[right])
          inc left
          dec right
        result = true

proc tspOrOptPass(w: seq[float], n: int, perm: var seq[int]): bool =
  ## One first-improvement Or-opt scan: move a segment of 1-3 consecutive
  ## non-start nodes, possibly reversed, between two other adjacent nodes.
  for segLen in 1 .. 3:
    if n - segLen < 3:
      break
    for i in 1 .. n - segLen:
      let e = i + segLen - 1
      let prev = perm[i - 1]
      let next = perm[(e + 1) mod n]
      let s0 = perm[i]
      let sL = perm[e]
      let removed = w[prev * n + s0] + w[sL * n + next]
      let bridged = w[prev * n + next]
      for k in 0 ..< n:
        if k >= i - 1 and k <= e:
          continue
        let a = perm[k]
        let b = perm[(k + 1) mod n]
        let oldSum = removed + w[a * n + b]
        let forward = bridged + w[a * n + s0] + w[sL * n + b]
        let backward = bridged + w[a * n + sL] + w[s0 * n + b]
        let useBackward = backward < forward
        if tspImproves(min(forward, backward), oldSum):
          var segment = perm[i .. e]
          if useBackward:
            algorithm.reverse(segment)
          var rest = newSeqOfCap[int](n)
          for t in 0 ..< n:
            if t < i or t > e:
              rest.add(perm[t])
              if perm[t] == a:
                rest.add(segment)
          perm = rest
          return true

proc tspLocalSearch(w: seq[float], n: int, perm: var seq[int]) =
  while true:
    let a = tspTwoOptPass(w, n, perm)
    let b = tspOrOptPass(w, n, perm)
    if not (a or b):
      break

proc tspGreedyEdgePerm(w: seq[float], n: int): seq[int] =
  ## Greedy edge matching construction (shortest feasible edge first) on a
  ## complete symmetric matrix, returned as a cyclic order starting at 0.
  result = newSeq[int](n)
  for i in 0 ..< n:
    result[i] = i
  if n <= 3:
    return
  var edges = newSeqOfCap[(float, int, int)](n * (n - 1) div 2)
  for i in 0 ..< n:
    for j in i + 1 ..< n:
      edges.add((w[i * n + j], i, j))
  edges.sort()
  var parent = newSeq[int](n)
  for i in 0 ..< n:
    parent[i] = i
  proc ufFind(parent: var seq[int], x: int): int =
    var r = x
    while parent[r] != r:
      r = parent[r]
    var y = x
    while parent[y] != r:
      let nxt = parent[y]
      parent[y] = r
      y = nxt
    r
  var nbr = newSeq[array[2, int]](n)
  var degree = newSeq[int](n)
  var added = 0
  for (_, i, j) in edges:
    if added == n - 1:
      break
    if degree[i] >= 2 or degree[j] >= 2:
      continue
    let ri = ufFind(parent, i)
    let rj = ufFind(parent, j)
    if ri == rj:
      continue
    parent[ri] = rj
    nbr[i][degree[i]] = j
    inc degree[i]
    nbr[j][degree[j]] = i
    inc degree[j]
    inc added
  var ends: seq[int]
  for i in 0 ..< n:
    if degree[i] < 2:
      ends.add(i)
  nbr[ends[0]][degree[ends[0]]] = ends[1]
  nbr[ends[1]][degree[ends[1]]] = ends[0]
  var prev = 0
  var cur = nbr[0][0]
  var k = 1
  while cur != 0:
    result[k] = cur
    inc k
    let nxt = if nbr[cur][0] == prev: nbr[cur][1] else: nbr[cur][0]
    prev = cur
    cur = nxt

# ---------------------------------------------------------------------------
# Or-opt local search
# ---------------------------------------------------------------------------

proc tspOrOpt*[N](g: Graph[N], tour: seq[N]): (seq[N], float) =
  ## Improve a closed tour with Or-opt local search: repeatedly move a
  ## segment of 1, 2 or 3 consecutive nodes (in either orientation) to
  ## the best-improving position until no move shortens the tour.
  ## The tour must be closed (``@[a, ..., a]``) and visit distinct nodes;
  ## it need not contain every node. The start node stays first.
  ## Missing edges count as ``Inf`` (as in ``tsp2Opt``); self-loops are
  ## ignored. Returns the improved tour and its total weight.
  ## Each improving scan costs O(n^2) for an n-node tour.
  ## Raises ``NimNetError`` for an open or repeating tour, ``NodeNotFound``
  ## for unknown nodes and ``ValueError`` for NaN or ``-Inf`` weights.
  ##
  ## Reference: I. Or, "Traveling salesman-type combinatorial problems and
  ## their relation to the logistics of regional blood banking", PhD
  ## thesis, Northwestern University, 1976.
  var nodes: seq[N]
  var indices: Table[N, int]
  let w = tspDenseWeights(g, nodes, indices)
  let n = nodes.len
  var perm = tspPermFromTour(tour, indices, n, false, "tspOrOpt")
  let k = perm.len
  if k == 0:
    return (newSeq[N](), 0.0)
  # Work on the sub-matrix of the tour nodes so that partial tours work.
  var sub = newSeq[float](k * k)
  for a in 0 ..< k:
    for b in 0 ..< k:
      sub[a * k + b] = w[perm[a] * n + perm[b]]
  var local = newSeq[int](k)
  for a in 0 ..< k:
    local[a] = a
  while tspOrOptPass(sub, k, local):
    discard
  var mapped = newSeq[int](k)
  for a in 0 ..< k:
    mapped[a] = perm[local[a]]
  (tspClosedTour(nodes, mapped), tspCycleWeight(w, n, mapped))

# ---------------------------------------------------------------------------
# Christofides
# ---------------------------------------------------------------------------

proc tspChristofides*[N](g: Graph[N]): (seq[N], float) =
  ## Approximate a minimum-weight Hamiltonian cycle with the Christofides
  ## (Christofides-Serdyukov) algorithm: minimum spanning tree, an exact
  ## minimum-weight perfect matching on its odd-degree nodes (weighted
  ## blossom, see ``minimumWeightMatching``), an Eulerian circuit of the
  ## union, and shortcutting of repeated nodes. On metric instances
  ## (triangle inequality) the tour weighs at most 3/2 of the optimum.
  ##
  ## ``g`` must be complete (self-loops are ignored) with finite weights.
  ## The tour starts at the first node of ``g.nodes``. Returns
  ## ``(@[], 0.0)`` for an empty graph, ``(@[a], 0.0)`` for one node and
  ## ``(@[a, b, a], 2w)`` for two. O(n^3) time (dominated by the matching)
  ## and O(n^2) space. Raises ``NimNetError`` for an incomplete graph and
  ## ``ValueError`` for NaN or infinite weights.
  ##
  ## References: N. Christofides, "Worst-case analysis of a new heuristic
  ## for the travelling salesman problem", Report 388, GSIA, Carnegie
  ## Mellon University, 1976; A. I. Serdyukov, "On some extremal walks in
  ## graphs", Upravlyaemye Sistemy 17, 1978.
  var nodes: seq[N]
  var indices: Table[N, int]
  let w = tspDenseWeights(g, nodes, indices)
  let n = nodes.len
  if n == 0:
    return (newSeq[N](), 0.0)
  if n == 1:
    return (@[nodes[0]], 0.0)
  tspRequireComplete(g, nodes, w, "tspChristofides")

  # Dense Prim minimum spanning tree.
  var inTree = newSeq[bool](n)
  var key = newSeq[float](n)
  var parent = newSeq[int](n)
  for v in 0 ..< n:
    key[v] = Inf
    parent[v] = -1
  key[0] = 0.0
  var edgeU, edgeV: seq[int]
  var degree = newSeq[int](n)
  for _ in 0 ..< n:
    var u = -1
    for v in 0 ..< n:
      if not inTree[v] and (u == -1 or key[v] < key[u]):
        u = v
    inTree[u] = true
    if parent[u] >= 0:
      edgeU.add(parent[u])
      edgeV.add(u)
      inc degree[u]
      inc degree[parent[u]]
    for v in 0 ..< n:
      if not inTree[v] and w[u * n + v] < key[v]:
        key[v] = w[u * n + v]
        parent[v] = u

  # Exact minimum-weight perfect matching on the odd-degree nodes.
  var odd: seq[int]
  for v in 0 ..< n:
    if degree[v] mod 2 == 1:
      odd.add(v)
  var oddGraph = newGraph[int]()
  for a in 0 ..< odd.len:
    for b in a + 1 ..< odd.len:
      oddGraph.addWeightedEdge(odd[a], odd[b], w[odd[a] * n + odd[b]])
  for (a, b) in minimumWeightMatching(oddGraph):
    edgeU.add(a)
    edgeV.add(b)

  # Iterative Hierholzer on the Eulerian multigraph, then shortcutting.
  var incident = newSeq[seq[int]](n)
  for e in 0 ..< edgeU.len:
    incident[edgeU[e]].add(e)
    incident[edgeV[e]].add(e)
  var used = newSeq[bool](edgeU.len)
  var cursor = newSeq[int](n)
  var stack = @[0]
  var circuit: seq[int]
  while stack.len > 0:
    let v = stack[^1]
    while cursor[v] < incident[v].len and used[incident[v][cursor[v]]]:
      inc cursor[v]
    if cursor[v] < incident[v].len:
      let e = incident[v][cursor[v]]
      used[e] = true
      stack.add(if edgeU[e] == v: edgeV[e] else: edgeU[e])
    else:
      circuit.add(v)
      discard stack.pop()
  var seen = newSeq[bool](n)
  var perm = newSeqOfCap[int](n)
  for v in circuit:
    if not seen[v]:
      seen[v] = true
      perm.add(v)
  (tspClosedTour(nodes, perm), tspCycleWeight(w, n, perm))

# ---------------------------------------------------------------------------
# Held-Karp
# ---------------------------------------------------------------------------

proc tspHeldKarpCore(w: seq[float], n: int): (seq[int], float) =
  ## Bellman-Held-Karp DP over subsets of nodes 1..n-1 with node 0 fixed
  ## as start; ``dp[mask * m + j]`` is the cheapest path from 0 through
  ## ``mask`` ending at node ``j + 1``.
  let m = n - 1
  let full = (1 shl m) - 1
  var dp = newSeq[float]((full + 1) * m)
  for k in 0 ..< dp.len:
    dp[k] = Inf
  for j in 0 ..< m:
    dp[(1 shl j) * m + j] = w[j + 1]
  for mask in 1 .. full:
    let base = mask * m
    for j in 0 ..< m:
      if (mask and (1 shl j)) == 0:
        continue
      let cur = dp[base + j]
      if cur == Inf:
        continue
      let row = (j + 1) * n + 1
      for k in 0 ..< m:
        if (mask and (1 shl k)) != 0:
          continue
        let cand = cur + w[row + k]
        let idx = (mask or (1 shl k)) * m + k
        if cand < dp[idx]:
          dp[idx] = cand
  var best = Inf
  var last = -1
  for j in 0 ..< m:
    let total = dp[full * m + j] + w[(j + 1) * n]
    if total < best:
      best = total
      last = j
  if last == -1:
    return (newSeq[int](), Inf)
  # Walk back by re-deriving the predecessor whose stored sum matches exactly.
  var reversedPath = @[last]
  var mask = full
  var j = last
  while mask != (1 shl j):
    let prevMask = mask xor (1 shl j)
    let target = dp[mask * m + j]
    var found = -1
    for i in 0 ..< m:
      if (prevMask and (1 shl i)) != 0 and
          dp[prevMask * m + i] + w[(i + 1) * n + j + 1] == target:
        found = i
        break
    reversedPath.add(found)
    mask = prevMask
    j = found
  var perm = @[0]
  for k in countdown(reversedPath.high, 0):
    perm.add(reversedPath[k] + 1)
  (perm, best)

proc tspHeldKarpImpl[N](g: Graph[N] | DiGraph[N], maxNodes: int): (seq[N], float) =
  var nodes: seq[N]
  var indices: Table[N, int]
  let w = tspDenseWeights(g, nodes, indices)
  let n = nodes.len
  if n > maxNodes or n > 30:
    raise newException(NimNetError, "tspHeldKarp supports at most " &
      $min(maxNodes, 30) & " nodes; got " & $n)
  if n == 0:
    return (newSeq[N](), 0.0)
  if n == 1:
    return (@[nodes[0]], 0.0)
  let (perm, best) = tspHeldKarpCore(w, n)
  if best == Inf:
    raise newException(NimNetUnfeasible, "graph has no Hamiltonian cycle")
  (tspClosedTour(nodes, perm), best)

proc tspHeldKarp*[N](g: Graph[N], maxNodes = 20): (seq[N], float) =
  ## Return an optimal (minimum-weight) Hamiltonian cycle using the exact
  ## Bellman-Held-Karp dynamic program over node subsets, in O(2^n n^2)
  ## time and O(2^n n) memory (bitmask-indexed arrays; ~80 MB at n = 20).
  ##
  ## The graph need not be complete: missing edges are never used. Weights
  ## may be negative; self-loops are ignored. The tour starts at the first
  ## node of ``g.nodes``. Returns ``(@[], 0.0)`` for an empty graph,
  ## ``(@[a], 0.0)`` for one node and ``(@[a, b, a], 2w)`` for two.
  ## Raises ``NimNetError`` when the graph has more than ``maxNodes``
  ## nodes (default 20, hard cap 30), ``NimNetUnfeasible`` when no
  ## Hamiltonian cycle exists and ``ValueError`` for NaN or ``-Inf`` weights.
  ##
  ## References: R. Bellman, "Dynamic programming treatment of the
  ## travelling salesman problem", J. ACM 9(1), 1962; M. Held and R. M.
  ## Karp, "A dynamic programming approach to sequencing problems", SIAM
  ## J. Applied Mathematics 10(1), 1962.
  tspHeldKarpImpl(g, maxNodes)

proc tspHeldKarp*[N](g: DiGraph[N], maxNodes = 20): (seq[N], float) =
  ## Exact asymmetric TSP on a directed graph with the Bellman-Held-Karp
  ## dynamic program: the tour follows edge directions. Same complexity,
  ## limits, edge cases and exceptions as the undirected overload
  ## (two nodes need both ``a -> b`` and ``b -> a``).
  ##
  ## References: R. Bellman, J. ACM 9(1), 1962; M. Held and R. M. Karp,
  ## SIAM J. Applied Mathematics 10(1), 1962.
  tspHeldKarpImpl(g, maxNodes)

# ---------------------------------------------------------------------------
# Simulated annealing and threshold accepting
# ---------------------------------------------------------------------------

proc tspPropose(w: seq[float], n: int, perm: seq[int], move: TspMove,
    rng: var Rand): TspProposal =
  ## Draw a random move (positions 1..n-1; requires n >= 4) and its O(1)
  ## weight change for symmetric weights.
  case move
  of tmSwap:
    var i = rng.rand(1 .. n - 1)
    var j = rng.rand(1 .. n - 2)
    if j >= i:
      inc j
    if i > j:
      swap(i, j)
    let x = perm[i]
    let y = perm[j]
    let p = perm[i - 1]
    let q = perm[(j + 1) mod n]
    if j == i + 1:
      result.delta = (w[p * n + y] + w[x * n + q]) - (w[p * n + x] + w[y * n + q])
    else:
      let xn = perm[i + 1]
      let yp = perm[j - 1]
      result.delta = (w[p * n + y] + w[y * n + xn] + w[yp * n + x] + w[x * n + q]) -
        (w[p * n + x] + w[x * n + xn] + w[yp * n + y] + w[y * n + q])
    result.i = i
    result.j = j
  of tmRelocate:
    let i = rng.rand(1 .. n - 1)
    var j = rng.rand(1 .. n - 2)
    if j >= i:
      inc j
    let x = perm[i]
    let p = perm[i - 1]
    let q = perm[(i + 1) mod n]
    # Neighbors of the insertion gap in the sequence without x.
    let ra = (j - 1) mod (n - 1)
    let rb = j mod (n - 1)
    let a = if ra < i: perm[ra] else: perm[ra + 1]
    let b = if rb < i: perm[rb] else: perm[rb + 1]
    result.delta = (w[p * n + q] + w[a * n + x] + w[x * n + b]) -
      (w[p * n + x] + w[x * n + q] + w[a * n + b])
    result.i = i
    result.j = j
  of tmTwoOpt:
    var i = rng.rand(1 .. n - 1)
    var j = rng.rand(1 .. n - 2)
    if j >= i:
      inc j
    if i > j:
      swap(i, j)
    let a = perm[i - 1]
    let b = perm[i]
    let c = perm[j]
    let d = perm[(j + 1) mod n]
    result.delta = (w[a * n + c] + w[b * n + d]) - (w[a * n + b] + w[c * n + d])
    result.i = i
    result.j = j

proc tspApply(perm: var seq[int], move: TspMove, p: TspProposal) =
  case move
  of tmSwap:
    swap(perm[p.i], perm[p.j])
  of tmRelocate:
    let x = perm[p.i]
    perm.delete(p.i)
    perm.insert(x, p.j)
  of tmTwoOpt:
    var left = p.i
    var right = p.j
    while left < right:
      swap(perm[left], perm[right])
      inc left
      dec right

proc tspMetaSetup[N](g: Graph[N], initCycle: seq[N], procName: string,
    nodes: var seq[N], w: var seq[float], perm: var seq[int]) =
  var indices: Table[N, int]
  w = tspDenseWeights(g, nodes, indices)
  let n = nodes.len
  tspRequireComplete(g, nodes, w, procName)
  if initCycle.len == 0:
    perm = tspGreedyEdgePerm(w, n)
  else:
    perm = tspPermFromTour(initCycle, indices, n, true, procName)

proc tspLocalScale(w: seq[float], n: int, perm: seq[int]): float =
  ## Mean positive weight change of swapping two consecutive tour nodes
  ## (requires n >= 4). It tracks local edge lengths and ignores constant
  ## weight offsets, so it scales automatic temperatures and thresholds.
  var uphill = 0.0
  var magnitude = 0.0
  var count = 0
  for i in 0 ..< n:
    let a = perm[i]
    let b = perm[(i + 1) mod n]
    let c = perm[(i + 2) mod n]
    let d = perm[(i + 3) mod n]
    let delta = (w[a * n + c] + w[b * n + d]) - (w[a * n + b] + w[c * n + d])
    magnitude += abs(delta)
    if delta > 0.0:
      uphill += delta
      inc count
  if count > 0:
    uphill / float(count)
  elif magnitude > 0.0:
    magnitude / float(n)
  else:
    let avgEdge = tspCycleWeight(w, n, perm) / float(n)
    if avgEdge > 0.0: avgEdge else: 1.0

proc tspSimulatedAnnealing*[N](g: Graph[N], initCycle: seq[N] = @[],
    move = tmTwoOpt, temperature = -1.0, alpha = 0.01, maxIterations = 10,
    innerIterations = 0, seed: int64 = 0, polish = true): (seq[N], float) =
  ## Approximate a minimum-weight Hamiltonian cycle by simulated annealing.
  ##
  ## Starting from ``initCycle`` (a closed tour through every node; empty
  ## means the greedy-edge construction, starting at the first node of
  ## ``g.nodes``), each outer iteration tries ``innerIterations`` random
  ## ``move`` proposals, always accepting improvements and accepting a
  ## worsening ``delta`` with probability ``exp(-delta / T)``; then
  ## ``T *= 1 - alpha``. The search stops after ``maxIterations``
  ## consecutive outer iterations without improving the best tour (NetworkX
  ## ``simulated_annealing_tsp`` scheme). ``temperature < 0`` (default)
  ## uses ``0.1 * s``, where ``s`` is the mean positive weight change of
  ## swapping two consecutive nodes of the initial tour (invariant to
  ## constant weight offsets; NetworkX uses a fixed ``100``);
  ## ``temperature = 0`` is a randomized descent. ``innerIterations <= 0``
  ## means ``max(100, 10 n)`` (NetworkX uses ``N_inner = 100`` and the
  ## ``tmSwap`` move by default). With ``polish`` the best tour is finished by
  ## 2-opt + Or-opt local search. Results are deterministic for a given
  ## ``seed`` (``std/random``). The returned tour is never worse than the
  ## initial one; the start node stays first.
  ##
  ## ``g`` must be complete with finite weights (self-loops ignored);
  ## moves assume symmetric weights. Graphs with at most 3 nodes return the
  ## initial tour. Each move costs O(1) (O(n) when applied).
  ## Raises ``NimNetError`` for an incomplete graph or an invalid
  ## ``initCycle``, ``NodeNotFound`` for unknown ``initCycle`` nodes and
  ## ``ValueError`` for non-finite weights or ``alpha`` outside [0, 1).
  ##
  ## References: S. Kirkpatrick, C. D. Gelatt and M. P. Vecchi,
  ## "Optimization by simulated annealing", Science 220(4598), 1983; V.
  ## Cerny, "Thermodynamical approach to the traveling salesman problem",
  ## Journal of Optimization Theory and Applications 45, 1985.
  if not (alpha >= 0.0 and alpha < 1.0):
    raise newException(ValueError, "alpha must be in [0, 1)")
  var nodes: seq[N]
  var w: seq[float]
  var perm: seq[int]
  tspMetaSetup(g, initCycle, "tspSimulatedAnnealing", nodes, w, perm)
  let n = nodes.len
  if n <= 3:
    return (tspClosedTour(nodes, perm), tspCycleWeight(w, n, perm))
  var rng = initRand(seed)
  let inner = if innerIterations > 0: innerIterations else: max(100, 10 * n)
  var temp =
    if temperature >= 0.0: temperature
    else: 0.1 * tspLocalScale(w, n, perm)
  var cost = tspCycleWeight(w, n, perm)
  var best = perm
  var bestCost = cost
  var stale = 0
  while stale <= maxIterations:
    inc stale
    for _ in 0 ..< inner:
      let p = tspPropose(w, n, perm, move, rng)
      if p.delta <= 0.0 or (temp > 0.0 and rng.rand(1.0) < exp(-p.delta / temp)):
        tspApply(perm, move, p)
        cost += p.delta
        if tspImproves(cost, bestCost):
          cost = tspCycleWeight(w, n, perm)
          if tspImproves(cost, bestCost):
            best = perm
            bestCost = cost
            stale = 0
    temp *= 1.0 - alpha
  if polish:
    tspLocalSearch(w, n, best)
  (tspClosedTour(nodes, best), tspCycleWeight(w, n, best))

proc tspThresholdAccepting*[N](g: Graph[N], initCycle: seq[N] = @[],
    move = tmTwoOpt, threshold = -1.0, alpha = 0.1, maxIterations = 10,
    innerIterations = 0, seed: int64 = 0, polish = true): (seq[N], float) =
  ## Approximate a minimum-weight Hamiltonian cycle by threshold accepting,
  ## a deterministic-acceptance variant of simulated annealing.
  ##
  ## Same scheme and parameters as ``tspSimulatedAnnealing`` except that a
  ## random ``move`` is accepted whenever its weight change is at most
  ## ``threshold``, and the threshold shrinks by ``1 - alpha`` after an
  ## outer iteration that accepted at least one move (NetworkX
  ## ``threshold_accepting_tsp`` scheme). ``threshold < 0`` (default)
  ## uses ``0.3 * s`` with the local scale ``s`` described in
  ## ``tspSimulatedAnnealing`` (NetworkX uses a fixed ``1``);
  ## ``threshold = 0`` is a randomized descent. Deterministic per ``seed``;
  ## never worse than the initial tour. Same requirements, edge cases and
  ## exceptions as ``tspSimulatedAnnealing``.
  ##
  ## Reference: G. Dueck and T. Scheuer, "Threshold accepting: a general
  ## purpose optimization algorithm appearing superior to simulated
  ## annealing", J. Computational Physics 90(1), 1990.
  if not (alpha >= 0.0 and alpha < 1.0):
    raise newException(ValueError, "alpha must be in [0, 1)")
  var nodes: seq[N]
  var w: seq[float]
  var perm: seq[int]
  tspMetaSetup(g, initCycle, "tspThresholdAccepting", nodes, w, perm)
  let n = nodes.len
  if n <= 3:
    return (tspClosedTour(nodes, perm), tspCycleWeight(w, n, perm))
  var rng = initRand(seed)
  let inner = if innerIterations > 0: innerIterations else: max(100, 10 * n)
  var limit =
    if threshold >= 0.0: threshold
    else: 0.3 * tspLocalScale(w, n, perm)
  var cost = tspCycleWeight(w, n, perm)
  var best = perm
  var bestCost = cost
  var stale = 0
  while stale <= maxIterations:
    inc stale
    var accepted = false
    for _ in 0 ..< inner:
      let p = tspPropose(w, n, perm, move, rng)
      if p.delta <= limit:
        accepted = true
        tspApply(perm, move, p)
        cost += p.delta
        if tspImproves(cost, bestCost):
          cost = tspCycleWeight(w, n, perm)
          if tspImproves(cost, bestCost):
            best = perm
            bestCost = cost
            stale = 0
    if accepted:
      limit *= 1.0 - alpha
  if polish:
    tspLocalSearch(w, n, best)
  (tspClosedTour(nodes, best), tspCycleWeight(w, n, best))
