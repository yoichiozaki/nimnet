## Linear assignment and minimum-weight full bipartite matching
##
## ``linearSumAssignment`` solves the (rectangular) linear sum assignment
## problem with the shortest augmenting path method of Jonker and Volgenant
## as described by Crouse; ``minimumWeightFullMatching`` applies it to the
## biadjacency matrix of a weighted bipartite graph.

import std/[tables, sets, algorithm, math]
import ../types
import ../graph

proc lsapAugmentingPath(nc: int, cost: seq[float], u, v: seq[float],
    path: var seq[int], row4col: seq[int], shortestPathCosts: var seq[float],
    start: int, sr, sc: var seq[bool], remaining: var seq[int],
    minValOut: var float): int =
  ## Dijkstra-style search for a shortest augmenting path from row ``start``.
  ## Returns the sink column, or -1 if every remaining column is unreachable.
  var minVal = 0.0
  var numRemaining = nc
  for it in 0 ..< nc:
    # Filling in reverse order makes a constant matrix yield the identity.
    remaining[it] = nc - it - 1
  for i in 0 ..< sr.len:
    sr[i] = false
  for j in 0 ..< nc:
    sc[j] = false
    shortestPathCosts[j] = Inf
  var i = start
  var sinkCol = -1
  while sinkCol == -1:
    var index = -1
    var lowest = Inf
    sr[i] = true
    for it in 0 ..< numRemaining:
      let j = remaining[it]
      let r = minVal + cost[i * nc + j] - u[i] - v[j]
      if r < shortestPathCosts[j]:
        path[j] = i
        shortestPathCosts[j] = r
      # Prefer a free column among equal minima so that small integer
      # matrices terminate quickly.
      if shortestPathCosts[j] < lowest or
          (shortestPathCosts[j] == lowest and row4col[j] == -1):
        lowest = shortestPathCosts[j]
        index = it
    minVal = lowest
    if minVal == Inf:
      return -1
    let j = remaining[index]
    if row4col[j] == -1:
      sinkCol = j
    else:
      i = row4col[j]
    sc[j] = true
    dec numRemaining
    remaining[index] = remaining[numRemaining]
  minValOut = minVal
  sinkCol

proc linearSumAssignment*(cost: seq[seq[float]], maximize = false):
    tuple[rowInd, colInd: seq[int]] =
  ## Solve the linear sum assignment problem for a rectangular ``cost``
  ## matrix (rows = workers, columns = jobs): choose ``min(rows, cols)``
  ## entries, no two in the same row or column, minimizing (or, with
  ## ``maximize = true``, maximizing) their sum. Semantics follow
  ## ``scipy.optimize.linear_sum_assignment``: ``rowInd`` is increasing and
  ## ``cost[rowInd[k]][colInd[k]]`` are the chosen entries; a constant matrix
  ## yields the identity assignment.
  ##
  ## Forbidden pairs are expressed as ``Inf`` (``-Inf`` when maximizing).
  ## Uses the shortest augmenting path method (Jonker-Volgenant with Dijkstra
  ## and dual variables, as specified by Crouse) in O(r^2 c) time for an
  ## r x c matrix with r <= c (tall matrices are transposed) and O(r c) space.
  ## An empty matrix or one with zero columns yields empty sequences.
  ##
  ## Raises ``ValueError`` for ragged rows, NaN entries, ``-Inf`` entries
  ## (``+Inf`` when maximizing), and ``NimNetUnfeasible`` when no assignment
  ## of all ``min(rows, cols)`` lines avoids forbidden entries.
  ##
  ## References: R. Jonker and A. Volgenant, "A shortest augmenting path
  ## algorithm for dense and sparse linear assignment problems", Computing
  ## 38, 1987; D. F. Crouse, "On implementing 2D rectangular assignment
  ## algorithms", IEEE Transactions on Aerospace and Electronic Systems
  ## 52(4), 2016.
  let origRows = cost.len
  if origRows == 0:
    return
  let origCols = cost[0].len
  for row in cost:
    if row.len != origCols:
      raise newException(ValueError,
        "linearSumAssignment requires a rectangular cost matrix")
  if origCols == 0:
    return
  let transpose = origCols < origRows
  let nr = min(origRows, origCols)
  let nc = max(origRows, origCols)
  var c = newSeq[float](nr * nc)
  for i in 0 ..< origRows:
    for j in 0 ..< origCols:
      var x = cost[i][j]
      if maximize:
        x = -x
      if classify(x) in {fcNan, fcNegInf}:
        raise newException(ValueError,
          "cost matrix contains NaN or an infinity of the wrong sign")
      if transpose:
        c[j * nc + i] = x
      else:
        c[i * nc + j] = x

  var u = newSeq[float](nr)
  var v = newSeq[float](nc)
  var shortestPathCosts = newSeq[float](nc)
  var path = newSeq[int](nc)
  var col4row = newSeq[int](nr)
  var row4col = newSeq[int](nc)
  var sr = newSeq[bool](nr)
  var sc = newSeq[bool](nc)
  var remaining = newSeq[int](nc)
  for j in 0 ..< nc:
    path[j] = -1
    row4col[j] = -1
  for i in 0 ..< nr:
    col4row[i] = -1

  for curRow in 0 ..< nr:
    var minVal = 0.0
    let sinkCol = lsapAugmentingPath(nc, c, u, v, path, row4col,
      shortestPathCosts, curRow, sr, sc, remaining, minVal)
    if sinkCol < 0:
      raise newException(NimNetUnfeasible, "cost matrix is infeasible")
    u[curRow] += minVal
    for i in 0 ..< nr:
      if sr[i] and i != curRow:
        u[i] += minVal - shortestPathCosts[col4row[i]]
    for j in 0 ..< nc:
      if sc[j]:
        v[j] -= minVal - shortestPathCosts[j]
    var j = sinkCol
    while true:
      let i = path[j]
      row4col[j] = i
      swap(col4row[i], j)
      if i == curRow:
        break

  result.rowInd = newSeq[int](nr)
  result.colInd = newSeq[int](nr)
  if transpose:
    var order = newSeq[int](nr)
    for k in 0 ..< nr:
      order[k] = k
    order.sort(proc (a, b: int): int = cmp(col4row[a], col4row[b]))
    for k, col in order:
      result.rowInd[k] = col4row[col]
      result.colInd[k] = col
  else:
    for i in 0 ..< nr:
      result.rowInd[i] = i
      result.colInd[i] = col4row[i]

proc fullMatchingFromSides[N](g: Graph[N], nodes: seq[N],
    indices: Table[N, int], isTop: seq[bool]): Table[N, N] =
  var rowOf = newSeq[int](nodes.len)
  var top, bottom: seq[int]
  for i in 0 ..< nodes.len:
    if isTop[i]:
      rowOf[i] = top.len
      top.add(i)
    else:
      rowOf[i] = bottom.len
      bottom.add(i)
  result = initTable[N, N]()
  if top.len == 0 or bottom.len == 0:
    return
  var cost = newSeq[seq[float]](top.len)
  for r in 0 ..< top.len:
    cost[r] = newSeq[float](bottom.len)
    for c in 0 ..< bottom.len:
      cost[r][c] = Inf
  for r, i in top:
    for neighbor, attr in g.adj[nodes[i]].pairs:
      let j = indices[neighbor]
      if isTop[j]:
        raise newException(NimNetError,
          "topNodes and its complement must form a bipartition")
      cost[r][rowOf[j]] = attr.weight
  for i in bottom:
    for neighbor in g.adj[nodes[i]].keys:
      if not isTop[indices[neighbor]]:
        raise newException(NimNetError,
          "topNodes and its complement must form a bipartition")
  let assignment = linearSumAssignment(cost)
  for k in 0 ..< assignment.rowInd.len:
    let a = nodes[top[assignment.rowInd[k]]]
    let b = nodes[bottom[assignment.colInd[k]]]
    result[a] = b
    result[b] = a

proc minimumWeightFullMatching*[N](g: Graph[N], topNodes: HashSet[N]): Table[N, N] =
  ## Return a minimum-weight full matching of a weighted bipartite graph whose
  ## two sides are ``topNodes`` and the remaining nodes: a matching of size
  ## ``min(|top|, |bottom|)`` (every node of the smaller side is matched)
  ## minimizing the sum of edge ``weight`` values. Semantics follow NetworkX
  ## ``bipartite.minimum_weight_full_matching``: the result maps each matched
  ## node to its partner in both directions; unmatched nodes are absent.
  ##
  ## Edges with weight ``Inf`` count as absent. Solved as a rectangular
  ## linear assignment on the biadjacency matrix in O(r^2 c + E) time and
  ## O(r c) space, where r <= c are the side sizes. A side with no nodes
  ## yields an empty table.
  ##
  ## Raises ``NodeNotFound`` if ``topNodes`` contains a node not in ``g``,
  ## ``NimNetError`` for an edge (or self-loop) inside one side,
  ## ``ValueError`` for NaN or ``-Inf`` weights, and ``NimNetUnfeasible``
  ## when no full matching exists.
  ##
  ## References: R. M. Karp, "An algorithm to solve the m x n assignment
  ## problem in expected time O(mn log n)", Networks 10(2), 1980; D. F.
  ## Crouse, "On implementing 2D rectangular assignment algorithms",
  ## IEEE Transactions on Aerospace and Electronic Systems 52(4), 2016.
  var nodes: seq[N]
  var indices = initTable[N, int]()
  for node in g.nodes:
    indices[node] = nodes.len
    nodes.add(node)
  var isTop = newSeq[bool](nodes.len)
  for node in topNodes:
    let i = indices.getOrDefault(node, -1)
    if i == -1:
      raise newException(NodeNotFound, "topNodes contains a node not in the graph")
    isTop[i] = true
  fullMatchingFromSides(g, nodes, indices, isTop)

proc minimumWeightFullMatching*[N](g: Graph[N]): Table[N, N] =
  ## Return a minimum-weight full matching of a connected bipartite graph,
  ## inferring the two sides by 2-coloring (the side containing the first
  ## node of ``g.nodes`` is the top side). See the ``topNodes`` overload for
  ## semantics and complexity. An empty graph yields an empty table.
  ##
  ## Raises ``AmbiguousSolution`` if ``g`` is disconnected (the bipartition
  ## is not unique, as in NetworkX), ``NimNetError`` if ``g`` is not
  ## bipartite (including self-loops), ``ValueError`` for NaN or ``-Inf``
  ## weights, and ``NimNetUnfeasible`` when no full matching exists.
  ##
  ## Reference: D. F. Crouse, "On implementing 2D rectangular assignment
  ## algorithms", IEEE Transactions on Aerospace and Electronic Systems
  ## 52(4), 2016.
  var nodes: seq[N]
  var indices = initTable[N, int]()
  for node in g.nodes:
    indices[node] = nodes.len
    nodes.add(node)
  let n = nodes.len
  if n == 0:
    return initTable[N, N]()
  var color = newSeq[int](n)
  for i in 0 ..< n:
    color[i] = -1
  color[0] = 0
  var queue = @[0]
  var head = 0
  while head < queue.len:
    let i = queue[head]
    inc head
    for neighbor in g.adj[nodes[i]].keys:
      let j = indices[neighbor]
      if color[j] == -1:
        color[j] = 1 - color[i]
        queue.add(j)
      elif color[j] == color[i]:
        raise newException(NimNetError, "Graph is not bipartite")
  if queue.len != n:
    raise newException(AmbiguousSolution,
      "disconnected graph: the bipartition is ambiguous; pass topNodes")
  var isTop = newSeq[bool](n)
  for i in 0 ..< n:
    isTop[i] = color[i] == 0
  fullMatchingFromSides(g, nodes, indices, isTop)
