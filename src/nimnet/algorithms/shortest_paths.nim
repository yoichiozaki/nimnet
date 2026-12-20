## Shortest path algorithms for nimnet

import std/[tables, sets, deques, algorithm, heapqueue]
import ../types
import ../graph
import ../digraph

# Helper type for priority queue (avoids requiring `<` on N)
type
  DijkEntry[N] = object
    dist: float
    node: N

func `<`*[N](a, b: DijkEntry[N]): bool = a.dist < b.dist

type
  IdxDijkEntry = object
    d: float
    idx: int

func `<`*(a, b: IdxDijkEntry): bool = a.d < b.d

type
  AstarEntry[N] = object
    fScore: float
    gScore: float
    node: N

func `<`*[N](a, b: AstarEntry[N]): bool = a.fScore < b.fScore

# =============================================================================
# Unweighted shortest paths (BFS-based)
# =============================================================================

proc shortestPath*[N](g: Graph[N], source, target: N): seq[N] =
  ## Find the shortest path between source and target (unweighted).
  ## Raises NimNetNoPath if no path exists.
  if not g.hasNode(source):
    raise newException(NodeNotFound, "Source node not found")
  if not g.hasNode(target):
    raise newException(NodeNotFound, "Target node not found")
  if source == target:
    return @[source]
  var pred = initTable[N, N]()
  var visited = initHashSet[N](g.numberOfNodes())
  visited.incl(source)
  var queue = initDeque[N]()
  queue.addLast(source)
  var found = false
  while queue.len > 0:
    let current = queue.popFirst()
    for neighbor in g.adj[current].keys:
      if neighbor notin visited:
        visited.incl(neighbor)
        pred[neighbor] = current
        if neighbor == target:
          found = true
          break
        queue.addLast(neighbor)
    if found:
      break
  if not found:
    raise newException(NimNetNoPath, "No path between source and target")
  # Reconstruct path
  var path: seq[N]
  var current = target
  while current != source:
    path.add(current)
    current = pred[current]
  path.add(source)
  path.reverse()
  result = path

proc shortestPath*[N](g: DiGraph[N], source, target: N): seq[N] =
  ## Shortest path in directed graph.
  if not g.hasNode(source):
    raise newException(NodeNotFound, "Source node not found")
  if not g.hasNode(target):
    raise newException(NodeNotFound, "Target node not found")
  if source == target:
    return @[source]
  var pred = initTable[N, N]()
  var visited = initHashSet[N](g.numberOfNodes())
  visited.incl(source)
  var queue = initDeque[N]()
  queue.addLast(source)
  var found = false
  while queue.len > 0:
    let current = queue.popFirst()
    for neighbor in g.adj[current].keys:
      if neighbor notin visited:
        visited.incl(neighbor)
        pred[neighbor] = current
        if neighbor == target:
          found = true
          break
        queue.addLast(neighbor)
    if found:
      break
  if not found:
    raise newException(NimNetNoPath, "No path between source and target")
  var path: seq[N]
  var current = target
  while current != source:
    path.add(current)
    current = pred[current]
  path.add(source)
  path.reverse()
  result = path

proc shortestPathLength*[N](g: Graph[N], source, target: N): int =
  ## Return length of shortest path (number of edges).
  let path = shortestPath(g, source, target)
  path.len - 1

proc shortestPathLength*[N](g: DiGraph[N], source, target: N): int =
  ## Return length of shortest path in a directed graph (number of edges).
  let path = shortestPath(g, source, target)
  path.len - 1

proc hasPath*[N](g: Graph[N], source, target: N): bool =
  ## Return true if a path exists between source and target.
  if not g.hasNode(source) or not g.hasNode(target):
    return false
  if source == target:
    return true
  var visited = initHashSet[N](g.numberOfNodes())
  visited.incl(source)
  var queue = initDeque[N]()
  queue.addLast(source)
  while queue.len > 0:
    let current = queue.popFirst()
    for neighbor in g.adj[current].keys:
      if neighbor == target:
        return true
      if neighbor notin visited:
        visited.incl(neighbor)
        queue.addLast(neighbor)
  false

proc hasPath*[N](g: DiGraph[N], source, target: N): bool =
  ## Return true if a directed path exists from source to target.
  if not g.hasNode(source) or not g.hasNode(target):
    return false
  if source == target:
    return true
  var visited = initHashSet[N](g.numberOfNodes())
  visited.incl(source)
  var queue = initDeque[N]()
  queue.addLast(source)
  while queue.len > 0:
    let current = queue.popFirst()
    for neighbor in g.adj[current].keys:
      if neighbor == target:
        return true
      if neighbor notin visited:
        visited.incl(neighbor)
        queue.addLast(neighbor)
  false

proc singleSourceShortestPathLength*[N](g: Graph[N], source: N): Table[N, int] =
  ## Return shortest path lengths from source to all reachable nodes.
  if not g.hasNode(source):
    raise newException(NodeNotFound, "Source node not found")
  result = initTable[N, int]()
  result[source] = 0
  var queue = initDeque[N]()
  queue.addLast(source)
  while queue.len > 0:
    let current = queue.popFirst()
    let dist = result[current]
    for neighbor in g.adj[current].keys:
      if neighbor notin result:
        result[neighbor] = dist + 1
        queue.addLast(neighbor)

proc singleSourceShortestPathLength*[N](g: DiGraph[N], source: N): Table[N, int] =
  ## Return shortest path lengths from source in a directed graph.
  if not g.hasNode(source):
    raise newException(NodeNotFound, "Source node not found")
  result = initTable[N, int]()
  result[source] = 0
  var queue = initDeque[N]()
  queue.addLast(source)
  while queue.len > 0:
    let current = queue.popFirst()
    let dist = result[current]
    for neighbor in g.adj[current].keys:
      if neighbor notin result:
        result[neighbor] = dist + 1
        queue.addLast(neighbor)

# =============================================================================
# Dijkstra's Algorithm (binary heap — O((V+E) log V))
# =============================================================================

proc dijkstraPath*[N](g: Graph[N], source, target: N): seq[N] =
  ## Find shortest weighted path using Dijkstra's algorithm.
  ## Uses index-based arrays internally for cache-friendly performance.
  if not g.hasNode(source):
    raise newException(NodeNotFound, "Source node not found")
  if not g.hasNode(target):
    raise newException(NodeNotFound, "Target node not found")
  if source == target:
    return @[source]

  let n = g.numberOfNodes()

  # Build index mapping
  var nodeList = newSeqOfCap[N](n)
  var nodeIdx = initTable[N, int](n)
  var idx = 0
  for node in g.adj.keys:
    nodeList.add(node)
    nodeIdx[node] = idx
    idx.inc

  # Build CSR-like adjacency: flat arrays of (neighborIdx, weight)
  var adjOff = newSeq[int](n + 1)  # offsets into adjData
  var totalEdges = 0
  for i in 0 ..< n:
    totalEdges += g.adj[nodeList[i]].len
  var adjNbr = newSeqOfCap[int](totalEdges)
  var adjWgt = newSeqOfCap[float](totalEdges)
  var off = 0
  for i in 0 ..< n:
    adjOff[i] = off
    for v, attr in g.adj[nodeList[i]]:
      adjNbr.add(nodeIdx[v])
      adjWgt.add(attr.weight)
      off.inc
  adjOff[n] = off

  let srcIdx = nodeIdx[source]
  let tgtIdx = nodeIdx[target]

  # Array-based Dijkstra — no hash lookups in hot loop
  var dist = newSeq[float](n)
  var predArr = newSeq[int](n)
  var visited = newSeq[bool](n)
  for i in 0 ..< n:
    dist[i] = Inf
    predArr[i] = -1
  dist[srcIdx] = 0.0

  var pq: HeapQueue[IdxDijkEntry]
  pq.push(IdxDijkEntry(d: 0.0, idx: srcIdx))

  while pq.len > 0:
    let entry = pq.pop()
    let u = entry.idx
    if visited[u]:
      continue
    if u == tgtIdx:
      break
    visited[u] = true
    let uDist = entry.d
    for k in adjOff[u] ..< adjOff[u + 1]:
      let v = adjNbr[k]
      if not visited[v]:
        let newDist = uDist + adjWgt[k]
        if newDist < dist[v]:
          dist[v] = newDist
          predArr[v] = u
          pq.push(IdxDijkEntry(d: newDist, idx: v))

  if dist[tgtIdx] == Inf:
    raise newException(NimNetNoPath, "No path between source and target")

  var path: seq[N]
  var cur = tgtIdx
  while cur != srcIdx:
    path.add(nodeList[cur])
    cur = predArr[cur]
  path.add(nodeList[srcIdx])
  path.reverse()
  result = path

proc dijkstraPath*[N](g: DiGraph[N], source, target: N): seq[N] =
  ## Find shortest weighted path in a directed graph using Dijkstra's algorithm.
  if not g.hasNode(source):
    raise newException(NodeNotFound, "Source node not found")
  if not g.hasNode(target):
    raise newException(NodeNotFound, "Target node not found")
  if source == target:
    return @[source]

  let n = g.numberOfNodes()

  # Build index mapping
  var nodeList = newSeqOfCap[N](n)
  var nodeIdx = initTable[N, int](n)
  var idx = 0
  for node in g.adj.keys:
    nodeList.add(node)
    nodeIdx[node] = idx
    idx.inc

  # Build CSR-like adjacency
  var adjOff = newSeq[int](n + 1)
  var totalEdges = 0
  for i in 0 ..< n:
    totalEdges += g.adj[nodeList[i]].len
  var adjNbr = newSeqOfCap[int](totalEdges)
  var adjWgt = newSeqOfCap[float](totalEdges)
  var off = 0
  for i in 0 ..< n:
    adjOff[i] = off
    for v, attr in g.adj[nodeList[i]]:
      adjNbr.add(nodeIdx[v])
      adjWgt.add(attr.weight)
      off.inc
  adjOff[n] = off

  let srcIdx = nodeIdx[source]
  let tgtIdx = nodeIdx[target]

  var dist = newSeq[float](n)
  var predArr = newSeq[int](n)
  var visited = newSeq[bool](n)
  for i in 0 ..< n:
    dist[i] = Inf
    predArr[i] = -1
  dist[srcIdx] = 0.0

  var pq: HeapQueue[IdxDijkEntry]
  pq.push(IdxDijkEntry(d: 0.0, idx: srcIdx))

  while pq.len > 0:
    let entry = pq.pop()
    let u = entry.idx
    if visited[u]:
      continue
    if u == tgtIdx:
      break
    visited[u] = true
    let uDist = entry.d
    for k in adjOff[u] ..< adjOff[u + 1]:
      let v = adjNbr[k]
      if not visited[v]:
        let newDist = uDist + adjWgt[k]
        if newDist < dist[v]:
          dist[v] = newDist
          predArr[v] = u
          pq.push(IdxDijkEntry(d: newDist, idx: v))

  if dist[tgtIdx] == Inf:
    raise newException(NimNetNoPath, "No path between source and target")

  var path: seq[N]
  var cur = tgtIdx
  while cur != srcIdx:
    path.add(nodeList[cur])
    cur = predArr[cur]
  path.add(nodeList[srcIdx])
  path.reverse()
  result = path

proc dijkstraPathLength*[N](g: Graph[N], source, target: N): float =
  ## Return weighted shortest path length.
  if not g.hasNode(source):
    raise newException(NodeNotFound, "Source node not found")
  if not g.hasNode(target):
    raise newException(NodeNotFound, "Target node not found")
  if source == target:
    return 0.0

  let n = g.numberOfNodes()
  var nodeList = newSeqOfCap[N](n)
  var nodeIdx = initTable[N, int](n)
  var idx = 0
  for node in g.adj.keys:
    nodeList.add(node)
    nodeIdx[node] = idx
    idx.inc

  var adjOff = newSeq[int](n + 1)
  var totalEdges = 0
  for i in 0 ..< n:
    totalEdges += g.adj[nodeList[i]].len
  var adjNbr = newSeqOfCap[int](totalEdges)
  var adjWgt = newSeqOfCap[float](totalEdges)
  var off = 0
  for i in 0 ..< n:
    adjOff[i] = off
    for v, attr in g.adj[nodeList[i]]:
      adjNbr.add(nodeIdx[v])
      adjWgt.add(attr.weight)
      off.inc
  adjOff[n] = off

  let srcIdx = nodeIdx[source]
  let tgtIdx = nodeIdx[target]

  var dist = newSeq[float](n)
  var visited = newSeq[bool](n)
  for i in 0 ..< n:
    dist[i] = Inf
  dist[srcIdx] = 0.0

  var pq: HeapQueue[IdxDijkEntry]
  pq.push(IdxDijkEntry(d: 0.0, idx: srcIdx))

  while pq.len > 0:
    let entry = pq.pop()
    let u = entry.idx
    if visited[u]:
      continue
    if u == tgtIdx:
      return entry.d
    visited[u] = true
    let uDist = entry.d
    for k in adjOff[u] ..< adjOff[u + 1]:
      let v = adjNbr[k]
      if not visited[v]:
        let newDist = uDist + adjWgt[k]
        if newDist < dist[v]:
          dist[v] = newDist
          pq.push(IdxDijkEntry(d: newDist, idx: v))

  if dist[tgtIdx] == Inf:
    raise newException(NimNetNoPath, "No path between source and target")
  dist[tgtIdx]

proc dijkstraPathLength*[N](g: DiGraph[N], source, target: N): float =
  ## Return weighted shortest path length in a directed graph.
  if not g.hasNode(source):
    raise newException(NodeNotFound, "Source node not found")
  if not g.hasNode(target):
    raise newException(NodeNotFound, "Target node not found")
  if source == target:
    return 0.0

  let n = g.numberOfNodes()
  var nodeList = newSeqOfCap[N](n)
  var nodeIdx = initTable[N, int](n)
  var idx = 0
  for node in g.adj.keys:
    nodeList.add(node)
    nodeIdx[node] = idx
    idx.inc

  var adjOff = newSeq[int](n + 1)
  var totalEdges = 0
  for i in 0 ..< n:
    totalEdges += g.adj[nodeList[i]].len
  var adjNbr = newSeqOfCap[int](totalEdges)
  var adjWgt = newSeqOfCap[float](totalEdges)
  var off = 0
  for i in 0 ..< n:
    adjOff[i] = off
    for v, attr in g.adj[nodeList[i]]:
      adjNbr.add(nodeIdx[v])
      adjWgt.add(attr.weight)
      off.inc
  adjOff[n] = off

  let srcIdx = nodeIdx[source]
  let tgtIdx = nodeIdx[target]

  var dist = newSeq[float](n)
  var visited = newSeq[bool](n)
  for i in 0 ..< n:
    dist[i] = Inf
  dist[srcIdx] = 0.0

  var pq: HeapQueue[IdxDijkEntry]
  pq.push(IdxDijkEntry(d: 0.0, idx: srcIdx))

  while pq.len > 0:
    let entry = pq.pop()
    let u = entry.idx
    if visited[u]:
      continue
    if u == tgtIdx:
      return entry.d
    visited[u] = true
    let uDist = entry.d
    for k in adjOff[u] ..< adjOff[u + 1]:
      let v = adjNbr[k]
      if not visited[v]:
        let newDist = uDist + adjWgt[k]
        if newDist < dist[v]:
          dist[v] = newDist
          pq.push(IdxDijkEntry(d: newDist, idx: v))

  if dist[tgtIdx] == Inf:
    raise newException(NimNetNoPath, "No path between source and target")
  dist[tgtIdx]

proc singleSourceDijkstra*[N](g: Graph[N], source: N): (Table[N, float], Table[N, seq[N]]) =
  ## Return (distances, paths) from source to all reachable nodes.
  if not g.hasNode(source):
    raise newException(NodeNotFound, "Source node not found")

  let n = g.numberOfNodes()
  var nodeList = newSeqOfCap[N](n)
  var nodeIdx = initTable[N, int](n)
  var idx = 0
  for node in g.adj.keys:
    nodeList.add(node)
    nodeIdx[node] = idx
    idx.inc

  # Build CSR-like adjacency
  var adjOff = newSeq[int](n + 1)
  var totalEdges = 0
  for i in 0 ..< n:
    totalEdges += g.adj[nodeList[i]].len
  var adjNbr = newSeqOfCap[int](totalEdges)
  var adjWgt = newSeqOfCap[float](totalEdges)
  var off = 0
  for i in 0 ..< n:
    adjOff[i] = off
    for v, attr in g.adj[nodeList[i]]:
      adjNbr.add(nodeIdx[v])
      adjWgt.add(attr.weight)
      off.inc
  adjOff[n] = off

  let srcIdx = nodeIdx[source]

  var dist = newSeq[float](n)
  var predArr = newSeq[int](n)
  var visited = newSeq[bool](n)
  for i in 0 ..< n:
    dist[i] = Inf
    predArr[i] = -1
  dist[srcIdx] = 0.0

  var pq: HeapQueue[IdxDijkEntry]
  pq.push(IdxDijkEntry(d: 0.0, idx: srcIdx))

  while pq.len > 0:
    let entry = pq.pop()
    let u = entry.idx
    if visited[u]:
      continue
    visited[u] = true
    let uDist = entry.d
    for k in adjOff[u] ..< adjOff[u + 1]:
      let v = adjNbr[k]
      if not visited[v]:
        let newDist = uDist + adjWgt[k]
        if newDist < dist[v]:
          dist[v] = newDist
          predArr[v] = u
          pq.push(IdxDijkEntry(d: newDist, idx: v))

  # Convert results to Table
  var distResult = initTable[N, float](n)
  var pathsResult = initTable[N, seq[N]](n)
  distResult[source] = 0.0
  pathsResult[source] = @[source]
  for i in 0 ..< n:
    if i != srcIdx and dist[i] != Inf:
      distResult[nodeList[i]] = dist[i]
      var path: seq[N]
      var cur = i
      while cur != srcIdx:
        path.add(nodeList[cur])
        cur = predArr[cur]
      path.add(source)
      path.reverse()
      pathsResult[nodeList[i]] = path

  result = (distResult, pathsResult)

# =============================================================================
# Bellman-Ford Algorithm
# =============================================================================

proc bellmanFordPath*[N](g: Graph[N], source, target: N): seq[N] =
  ## Find shortest weighted path using Bellman-Ford. Supports negative weights.
  ## Raises NimNetUnfeasible if negative cycle is detected.
  if not g.hasNode(source):
    raise newException(NodeNotFound, "Source node not found")
  if not g.hasNode(target):
    raise newException(NodeNotFound, "Target node not found")
  if source == target:
    return @[source]

  var dist = initTable[N, float]()
  var pred = initTable[N, N]()
  for n in g.nodes:
    dist[n] = Inf
  dist[source] = 0.0

  let nodeCount = g.numberOfNodes()
  # Relax edges |V| - 1 times
  for i in 0 ..< nodeCount - 1:
    for (u, v, attr) in g.edgesWithAttr:
      let w = attr.getWeight()
      # Undirected: relax both directions
      if dist[u] + w < dist[v]:
        dist[v] = dist[u] + w
        pred[v] = u
      if dist[v] + w < dist[u]:
        dist[u] = dist[v] + w
        pred[u] = v

  # Check for negative cycles
  for (u, v, attr) in g.edgesWithAttr:
    let w = attr.getWeight()
    if dist[u] + w < dist[v] or dist[v] + w < dist[u]:
      raise newException(NimNetUnfeasible, "Negative cycle detected")

  if dist[target] == Inf:
    raise newException(NimNetNoPath, "No path between source and target")

  var path: seq[N]
  var current = target
  while current != source:
    path.add(current)
    current = pred[current]
  path.add(source)
  path.reverse()
  result = path

proc bellmanFordPath*[N](g: DiGraph[N], source, target: N): seq[N] =
  ## Find shortest weighted path in a directed graph using Bellman-Ford.
  if not g.hasNode(source):
    raise newException(NodeNotFound, "Source node not found")
  if not g.hasNode(target):
    raise newException(NodeNotFound, "Target node not found")
  if source == target:
    return @[source]

  var dist = initTable[N, float]()
  var pred = initTable[N, N]()
  for n in g.nodes:
    dist[n] = Inf
  dist[source] = 0.0

  let nodeCount = g.numberOfNodes()
  for i in 0 ..< nodeCount - 1:
    for (u, v, attr) in g.edgesWithAttr:
      let w = attr.getWeight()
      if dist[u] + w < dist[v]:
        dist[v] = dist[u] + w
        pred[v] = u

  # Check for negative cycles
  for (u, v, attr) in g.edgesWithAttr:
    let w = attr.getWeight()
    if dist[u] + w < dist[v]:
      raise newException(NimNetUnfeasible, "Negative cycle detected")

  if dist[target] == Inf:
    raise newException(NimNetNoPath, "No path between source and target")

  var path: seq[N]
  var current = target
  while current != source:
    path.add(current)
    current = pred[current]
  path.add(source)
  path.reverse()
  result = path

# =============================================================================
# A* search
# =============================================================================

proc astarPath*[N](g: Graph[N], source, target: N,
                   heuristic: proc(n: N): float): seq[N] =
  ## A* shortest path from source to target using a heuristic function.
  ## The heuristic should estimate the distance from node n to the target.
  ## Uses edge weights if present (default weight = 1.0).
  if not g.hasNode(source):
    raise newException(NodeNotFound, "Source node not found")
  if not g.hasNode(target):
    raise newException(NodeNotFound, "Target node not found")
  if source == target:
    return @[source]

  # Open set with (f_score, g_score, node) - use binary heap for O(log n) pop
  var openSet: HeapQueue[AstarEntry[N]]
  openSet.push(AstarEntry[N](fScore: heuristic(source), gScore: 0.0, node: source))
  var cameFrom = initTable[N, N]()
  var gScore = initTable[N, float]()
  gScore[source] = 0.0
  var closedSet = initHashSet[N](g.numberOfNodes())

  while openSet.len > 0:
    let entry = openSet.pop()
    let current = entry.node

    if current == target:
      # Reconstruct path
      var path: seq[N] = @[target]
      var node = target
      while node in cameFrom:
        node = cameFrom[node]
        path.add(node)
      path.reverse()
      return path

    if current in closedSet:
      continue
    closedSet.incl(current)

    for neighbor, edgeAttr in g.adj[current]:
      let tentativeG = gScore[current] + edgeAttr.getWeight()

      # If neighbor is closed and we don't have a better path, skip it.
      if neighbor in closedSet and tentativeG >= gScore.getOrDefault(neighbor, Inf):
        continue

      if neighbor notin gScore or tentativeG < gScore[neighbor]:
        cameFrom[neighbor] = current
        gScore[neighbor] = tentativeG
        let fScore = tentativeG + heuristic(neighbor)
        openSet.push(AstarEntry[N](fScore: fScore, gScore: tentativeG, node: neighbor))
        # Re-open neighbor if we found a better path.
        if neighbor in closedSet:
          closedSet.excl(neighbor)

  raise newException(NimNetNoPath, "No path between source and target")

proc astarPathLength*[N](g: Graph[N], source, target: N,
                          heuristic: proc(n: N): float): float =
  ## Return the length (total weight) of the A* shortest path.
  let path = astarPath(g, source, target, heuristic)
  result = 0.0
  for i in 0 ..< path.len - 1:
    result += g.adj[path[i]][path[i + 1]].getWeight()

# =============================================================================
# Bellman-Ford Enhancements
# =============================================================================

proc hasNegativeCycle*[N](g: Graph[N]): bool =
  ## Check whether the undirected graph contains a negative weight cycle.
  ## An undirected graph has a negative cycle if any edge has negative weight.
  for (u, v, attr) in g.edgesWithAttr:
    if attr.getWeight() < 0.0:
      return true
  return false

proc hasNegativeCycle*[N](g: DiGraph[N]): bool =
  ## Check whether the directed graph contains a negative weight cycle
  ## reachable from any node. Uses Bellman-Ford from each component.
  var visited = initHashSet[N]()

  for startNode in g.nodes:
    if startNode in visited:
      continue

    var dist = initTable[N, float]()
    for n in g.nodes:
      dist[n] = Inf
    dist[startNode] = 0.0
    visited.incl(startNode)

    let nodeCount = g.numberOfNodes()
    for i in 0 ..< nodeCount - 1:
      for (u, v, attr) in g.edgesWithAttr:
        let w = attr.getWeight()
        if dist[u] != Inf and dist[u] + w < dist[v]:
          dist[v] = dist[u] + w
          visited.incl(v)

    # Check for negative cycle
    for (u, v, attr) in g.edgesWithAttr:
      let w = attr.getWeight()
      if dist[u] != Inf and dist[u] + w < dist[v]:
        return true

  return false

proc bellmanFordDistances*[N](g: Graph[N], source: N): Table[N, float] =
  ## Compute shortest distances from ``source`` to all reachable nodes
  ## using Bellman-Ford. Supports negative weights.
  ##
  ## **Raises:** ``NimNetUnfeasible`` if negative cycle is detected.
  if not g.hasNode(source):
    raise newException(NodeNotFound, "Source node not found")

  for n in g.nodes:
    result[n] = Inf
  result[source] = 0.0

  let nodeCount = g.numberOfNodes()
  for i in 0 ..< nodeCount - 1:
    for (u, v, attr) in g.edgesWithAttr:
      let w = attr.getWeight()
      if result[u] + w < result[v]:
        result[v] = result[u] + w
      if result[v] + w < result[u]:
        result[u] = result[v] + w

  for (u, v, attr) in g.edgesWithAttr:
    let w = attr.getWeight()
    if result[u] + w < result[v] or result[v] + w < result[u]:
      raise newException(NimNetUnfeasible, "Negative cycle detected")

proc bellmanFordDistances*[N](g: DiGraph[N], source: N): Table[N, float] =
  ## Compute shortest distances from ``source`` to all reachable nodes
  ## in a directed graph using Bellman-Ford.
  if not g.hasNode(source):
    raise newException(NodeNotFound, "Source node not found")

  for n in g.nodes:
    result[n] = Inf
  result[source] = 0.0

  let nodeCount = g.numberOfNodes()
  for i in 0 ..< nodeCount - 1:
    for (u, v, attr) in g.edgesWithAttr:
      let w = attr.getWeight()
      if result[u] != Inf and result[u] + w < result[v]:
        result[v] = result[u] + w

  for (u, v, attr) in g.edgesWithAttr:
    let w = attr.getWeight()
    if result[u] != Inf and result[u] + w < result[v]:
      raise newException(NimNetUnfeasible, "Negative cycle detected")

# =============================================================================
# Yen's K-Shortest Simple Paths (#133)
# =============================================================================

proc shortestSimplePaths*[N](g: Graph[N], source, target: N, k: int = 10): seq[seq[N]] =
  ## Find the k shortest simple paths from source to target using Yen's algorithm.
  ## Returns up to k paths in order of length.
  if source == target:
    return @[@[source]]
  # Find first shortest path using Dijkstra
  var firstPath: seq[N]
  try:
    firstPath = dijkstraPath(g, source, target)
  except:
    return @[]
  if firstPath.len == 0:
    return @[]
  result = @[firstPath]
  var candidates: seq[(float, seq[N])] = @[]
  for ki in 1 ..< k:
    let lastPath = result[^1]
    for i in 0 ..< lastPath.len - 1:
      let spurNode = lastPath[i]
      let rootPath = lastPath[0 .. i]
      # Build modified graph excluding edges used by existing paths
      var excludeEdges = initHashSet[(N, N)]()
      for p in result:
        if p.len > i and p[0 .. i] == rootPath:
          excludeEdges.incl((p[i], p[i + 1]))
      var excludeNodes = initHashSet[N]()
      for j in 0 ..< i:
        excludeNodes.incl(rootPath[j])
      # Dijkstra on modified graph
      var dist = initTable[N, float]()
      var prev = initTable[N, N]()
      dist[spurNode] = 0.0
      var pq = initHeapQueue[DijkEntry[N]]()
      pq.push(DijkEntry[N](node: spurNode, dist: 0.0))
      while pq.len > 0:
        let entry = pq.pop()
        if entry.dist > dist.getOrDefault(entry.node, Inf): continue
        if entry.node == target: break
        for nbr in g.neighbors(entry.node):
          if nbr in excludeNodes: continue
          if (entry.node, nbr) in excludeEdges: continue
          let w = g[entry.node, nbr].getWeight()
          let nd = entry.dist + w
          if nd < dist.getOrDefault(nbr, Inf):
            dist[nbr] = nd
            prev[nbr] = entry.node
            pq.push(DijkEntry[N](node: nbr, dist: nd))
      if target in dist:
        var spurPath = @[target]
        var curr = target
        while curr != spurNode:
          curr = prev[curr]
          spurPath.add(curr)
        algorithm.reverse(spurPath)
        let totalPath = rootPath[0 ..< rootPath.len - 1] & spurPath
        let totalDist = block:
          var d = 0.0
          for idx in 0 ..< totalPath.len - 1:
            d += g[totalPath[idx], totalPath[idx + 1]].getWeight()
          d
        candidates.add((totalDist, totalPath))
    if candidates.len == 0: break
    candidates.sort(proc(a, b: (float, seq[N])): int =
      if a[0] < b[0]: -1
      elif a[0] > b[0]: 1
      else: 0)
    # Find best candidate not already in result
    var added = false
    var newCandidates: seq[(float, seq[N])]
    for c in candidates:
      if c[1] notin result:
        if not added:
          result.add(c[1])
          added = true
        else:
          newCandidates.add(c)
      else:
        newCandidates.add(c)
    candidates = newCandidates
    if not added: break

proc shortestSimplePaths*[N](g: DiGraph[N], source, target: N, k: int = 10): seq[seq[N]] =
  ## Find the k shortest simple paths in a directed graph.
  if source == target:
    return @[@[source]]
  var firstPath: seq[N]
  try:
    firstPath = dijkstraPath(g, source, target)
  except:
    return @[]
  if firstPath.len == 0: return @[]
  result = @[firstPath]
  var candidates: seq[(float, seq[N])] = @[]
  for ki in 1 ..< k:
    let lastPath = result[^1]
    for i in 0 ..< lastPath.len - 1:
      let spurNode = lastPath[i]
      let rootPath = lastPath[0 .. i]
      var excludeEdges = initHashSet[(N, N)]()
      for p in result:
        if p.len > i and p[0 .. i] == rootPath:
          excludeEdges.incl((p[i], p[i + 1]))
      var excludeNodes = initHashSet[N]()
      for j in 0 ..< i:
        excludeNodes.incl(rootPath[j])
      var dist = initTable[N, float]()
      var prev = initTable[N, N]()
      dist[spurNode] = 0.0
      var pq = initHeapQueue[DijkEntry[N]]()
      pq.push(DijkEntry[N](node: spurNode, dist: 0.0))
      while pq.len > 0:
        let entry = pq.pop()
        if entry.dist > dist.getOrDefault(entry.node, Inf): continue
        if entry.node == target: break
        for nbr in g.neighbors(entry.node):
          if nbr in excludeNodes: continue
          if (entry.node, nbr) in excludeEdges: continue
          let w = g[entry.node, nbr].getWeight()
          let nd = entry.dist + w
          if nd < dist.getOrDefault(nbr, Inf):
            dist[nbr] = nd
            prev[nbr] = entry.node
            pq.push(DijkEntry[N](node: nbr, dist: nd))
      if target in dist:
        var spurPath = @[target]
        var curr = target
        while curr != spurNode:
          curr = prev[curr]
          spurPath.add(curr)
        algorithm.reverse(spurPath)
        let totalPath = rootPath[0 ..< rootPath.len - 1] & spurPath
        let totalDist = block:
          var d = 0.0
          for idx in 0 ..< totalPath.len - 1:
            d += g[totalPath[idx], totalPath[idx + 1]].getWeight()
          d
        candidates.add((totalDist, totalPath))
    if candidates.len == 0: break
    candidates.sort(proc(a, b: (float, seq[N])): int =
      if a[0] < b[0]: -1
      elif a[0] > b[0]: 1
      else: 0)
    var added = false
    var newCandidates: seq[(float, seq[N])]
    for c in candidates:
      if c[1] notin result:
        if not added:
          result.add(c[1])
          added = true
        else:
          newCandidates.add(c)
      else:
        newCandidates.add(c)
    candidates = newCandidates
    if not added: break

# =============================================================================
# Bidirectional and multi-source searches
# =============================================================================
#
# These searches work directly on the adjacency tables so that they only touch
# the part of the graph they explore (no O(n + m) index/CSR preprocessing):
# a point-to-point query whose answer is close costs far less than one
# single-source run.

proc negativeWeightError() {.noinline, noreturn.} =
  raise newException(ValueError, "Dijkstra requires non-negative edge weights")

proc eraseLoops[N](path: seq[N]): seq[N] =
  ## Remove closed sub-walks (only possible with zero-weight cycles).
  var pos = initTable[N, int]()
  for x in path:
    let p = pos.getOrDefault(x, -1)
    if p >= 0:
      for j in p + 1 ..< result.len:
        pos.del(result[j])
      result.setLen(p + 1)
    else:
      pos[x] = result.len
      result.add(x)

proc bidirectionalDijkstraImpl[N](fwd, bwd: Table[N, Table[N, EdgeAttr]],
                                  source, target: N): (float, seq[N]) =
  if source notin fwd:
    raise newException(NodeNotFound, "Source node not found")
  if target notin fwd:
    raise newException(NodeNotFound, "Target node not found")
  if source == target:
    return (0.0, @[source])
  var distF = initTable[N, float]()
  var distB = initTable[N, float]()
  var predF = initTable[N, N]()
  var predB = initTable[N, N]()
  var doneF = initHashSet[N]()
  var doneB = initHashSet[N]()
  var heapF, heapB: HeapQueue[DijkEntry[N]]
  distF[source] = 0.0
  distB[target] = 0.0
  heapF.push(DijkEntry[N](dist: 0.0, node: source))
  heapB.push(DijkEntry[N](dist: 0.0, node: target))
  var mu = Inf
  var meetU, meetV: N
  var found = false
  while true:
    while heapF.len > 0 and heapF[0].node in doneF:
      discard heapF.pop()
    while heapB.len > 0 and heapB[0].node in doneB:
      discard heapB.pop()
    if heapF.len == 0 or heapB.len == 0:
      break
    # Stopping rule: no s-t path through unsettled nodes can beat mu.
    if heapF[0].dist + heapB[0].dist >= mu:
      break
    if heapF[0].dist <= heapB[0].dist:
      let e = heapF.pop()
      let u = e.node
      doneF.incl(u)
      for v, attr in fwd[u].pairs:
        if attr.weight < 0.0:
          negativeWeightError()
        let nd = e.dist + attr.weight
        if v notin doneF and nd < distF.getOrDefault(v, Inf):
          distF[v] = nd
          predF[v] = u
          heapF.push(DijkEntry[N](dist: nd, node: v))
        let db = distB.getOrDefault(v, Inf)
        if nd + db < mu:
          mu = nd + db
          meetU = u
          meetV = v
          found = true
    else:
      let e = heapB.pop()
      let v = e.node
      doneB.incl(v)
      for u, attr in bwd[v].pairs:
        if attr.weight < 0.0:
          negativeWeightError()
        let nd = e.dist + attr.weight
        if u notin doneB and nd < distB.getOrDefault(u, Inf):
          distB[u] = nd
          predB[u] = v
          heapB.push(DijkEntry[N](dist: nd, node: u))
        let df = distF.getOrDefault(u, Inf)
        if df + nd < mu:
          mu = df + nd
          meetU = u
          meetV = v
          found = true
  if not found:
    raise newException(NimNetNoPath, "No path between source and target")
  var path = @[meetU]
  var x = meetU
  while x in predF:
    x = predF[x]
    path.add(x)
  path.reverse()
  x = meetV
  path.add(x)
  while x in predB:
    x = predB[x]
    path.add(x)
  result = (mu, eraseLoops(path))

proc bidirectionalDijkstra*[N](g: Graph[N], source, target: N): (float, seq[N]) =
  ## Weighted shortest path by bidirectional Dijkstra: returns
  ## ``(length, path)``.
  ##
  ## A forward search from ``source`` and a backward search from ``target``
  ## advance the side with the smaller tentative distance; ``mu`` (best
  ## ``s``–``t`` path seen when an edge joins the two searches) is final as
  ## soon as ``topForward + topBackward >= mu`` (I. Pohl, "Bi-directional
  ## search", Machine Intelligence 6, 1971). Worst case O((n + m) log n),
  ## usually exploring two small balls instead of one large one.
  ##
  ## ``source == target`` returns ``(0.0, @[source])``. Raises
  ## ``NodeNotFound`` for a missing endpoint, ``NimNetNoPath`` if ``target``
  ## is unreachable, and ``ValueError`` if a scanned edge has a negative
  ## weight.
  bidirectionalDijkstraImpl(g.adj, g.adj, source, target)

proc bidirectionalDijkstra*[N](g: DiGraph[N], source, target: N): (float, seq[N]) =
  ## Directed bidirectional Dijkstra (backward search follows predecessor
  ## edges); see the ``Graph`` overload for semantics, complexity and
  ## reference.
  bidirectionalDijkstraImpl(g.adj, g.pred, source, target)

proc bidirectionalBfsImpl[N](fwd, bwd: Table[N, Table[N, EdgeAttr]],
                             source, target: N): seq[N] =
  if source notin fwd:
    raise newException(NodeNotFound, "Source node not found")
  if target notin fwd:
    raise newException(NodeNotFound, "Target node not found")
  if source == target:
    return @[source]
  var predF = initTable[N, N]()
  var predB = initTable[N, N]()
  predF[source] = source
  predB[target] = target
  var fringeF = @[source]
  var fringeB = @[target]
  var found = false
  var meet: N
  while fringeF.len > 0 and fringeB.len > 0 and not found:
    var next: seq[N]
    if fringeF.len <= fringeB.len:
      block scan:
        for v in fringeF:
          for w in fwd[v].keys:
            if w notin predF:
              predF[w] = v
              next.add(w)
            if w in predB:
              meet = w
              found = true
              break scan
      fringeF = next
    else:
      block scan:
        for v in fringeB:
          for w in bwd[v].keys:
            if w notin predB:
              predB[w] = v
              next.add(w)
            if w in predF:
              meet = w
              found = true
              break scan
      fringeB = next
  if not found:
    raise newException(NimNetNoPath, "No path between source and target")
  var x = meet
  result = @[x]
  while x != source:
    x = predF[x]
    result.add(x)
  result.reverse()
  x = meet
  while x != target:
    x = predB[x]
    result.add(x)

proc bidirectionalShortestPath*[N](g: Graph[N], source, target: N): seq[N] =
  ## Unweighted shortest path (fewest edges) by bidirectional BFS: whole BFS
  ## levels are expanded from whichever side currently has the smaller
  ## frontier, stopping when the frontiers touch (Pohl 1971; same scheme as
  ## NetworkX ``bidirectional_shortest_path``). Worst case O(n + m).
  ##
  ## ``source == target`` returns ``@[source]``. Raises ``NodeNotFound`` for
  ## a missing endpoint and ``NimNetNoPath`` if ``target`` is unreachable.
  bidirectionalBfsImpl(g.adj, g.adj, source, target)

proc bidirectionalShortestPath*[N](g: DiGraph[N], source, target: N): seq[N] =
  ## Directed bidirectional BFS (backward search follows predecessor
  ## edges); see the ``Graph`` overload.
  bidirectionalBfsImpl(g.adj, g.pred, source, target)

proc multiSourceImpl[N](adj: Table[N, Table[N, EdgeAttr]], sources: openArray[N],
                        hasTarget: bool, target: N, cutoff: float,
                        dist: var Table[N, float], pred: var Table[N, N],
                        order: var seq[N]): bool =
  ## Dijkstra seeded with every source at distance 0. Fills settled
  ## distances, predecessor links and the settle order; returns true when
  ## ``target`` was settled (only if ``hasTarget``).
  if sources.len == 0:
    raise newException(ValueError, "sources must not be empty")
  for s in sources:
    if s notin adj:
      raise newException(NodeNotFound, "Source node not found")
  if hasTarget and target notin adj:
    raise newException(NodeNotFound, "Target node not found")
  var tent = initTable[N, float]()
  var heap: HeapQueue[DijkEntry[N]]
  for s in sources:
    if s notin tent:
      tent[s] = 0.0
      heap.push(DijkEntry[N](dist: 0.0, node: s))
  while heap.len > 0:
    let e = heap.pop()
    let u = e.node
    if u in dist:
      continue
    dist[u] = e.dist
    order.add(u)
    if hasTarget and u == target:
      return true
    for v, attr in adj[u].pairs:
      if attr.weight < 0.0:
        negativeWeightError()
      let nd = e.dist + attr.weight
      if nd > cutoff or v in dist:
        continue
      if nd < tent.getOrDefault(v, Inf):
        tent[v] = nd
        pred[v] = u
        heap.push(DijkEntry[N](dist: nd, node: v))
  false

proc multiSourceAll[N](adj: Table[N, Table[N, EdgeAttr]], sources: openArray[N],
                       cutoff: float): (Table[N, float], Table[N, seq[N]]) =
  var dist = initTable[N, float]()
  var pred = initTable[N, N]()
  var order: seq[N]
  discard multiSourceImpl(adj, sources, false, default(N), cutoff, dist, pred, order)
  var paths = initTable[N, seq[N]](order.len)
  for v in order:
    if v in pred:
      var p = paths[pred[v]]
      p.add(v)
      paths[v] = p
    else:
      paths[v] = @[v]
  result = (dist, paths)

proc multiSourceTarget[N](adj: Table[N, Table[N, EdgeAttr]], sources: openArray[N],
                          target: N, cutoff: float): (float, seq[N]) =
  var dist = initTable[N, float]()
  var pred = initTable[N, N]()
  var order: seq[N]
  if not multiSourceImpl(adj, sources, true, target, cutoff, dist, pred, order):
    raise newException(NimNetNoPath, "No path from the sources to target")
  var path = @[target]
  var x = target
  while x in pred:
    x = pred[x]
    path.add(x)
  path.reverse()
  result = (dist[target], path)

proc multiSourceDijkstra*[N](g: Graph[N], sources: openArray[N],
                             cutoff = Inf): (Table[N, float], Table[N, seq[N]]) =
  ## Shortest weighted distances and paths from the nearest of several
  ## ``sources``: Dijkstra with every source seeded at distance 0 (as NetworkX
  ## ``multi_source_dijkstra``). Returns ``(distance, path)`` tables over the
  ## reached nodes; each path starts at its closest source. Nodes farther
  ## than ``cutoff`` are omitted. O((n + m) log n).
  ##
  ## Raises ``ValueError`` for an empty ``sources`` or a negative edge weight
  ## and ``NodeNotFound`` for a missing source. For ``Graph[float]`` pass
  ## ``cutoff`` by name to avoid selecting the ``target`` overload.
  multiSourceAll(g.adj, sources, cutoff)

proc multiSourceDijkstra*[N](g: DiGraph[N], sources: openArray[N],
                             cutoff = Inf): (Table[N, float], Table[N, seq[N]]) =
  ## Directed multi-source Dijkstra (follows out-edges); see the ``Graph``
  ## overload.
  multiSourceAll(g.adj, sources, cutoff)

proc multiSourceDijkstra*[N](g: Graph[N], sources: openArray[N], target: N,
                             cutoff = Inf): (float, seq[N]) =
  ## Shortest ``(length, path)`` from the nearest of ``sources`` to
  ## ``target``; the search stops as soon as ``target`` is settled.
  ## O((n + m) log n). Raises ``NodeNotFound`` for missing nodes,
  ## ``NimNetNoPath`` if ``target`` is unreachable within ``cutoff`` and
  ## ``ValueError`` for an empty ``sources`` or a negative edge weight.
  multiSourceTarget(g.adj, sources, target, cutoff)

proc multiSourceDijkstra*[N](g: DiGraph[N], sources: openArray[N], target: N,
                             cutoff = Inf): (float, seq[N]) =
  ## Directed variant of the targeted multi-source Dijkstra.
  multiSourceTarget(g.adj, sources, target, cutoff)
