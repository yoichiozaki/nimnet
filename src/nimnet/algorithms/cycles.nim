## Cycle basis and simple cycle algorithms.

import std/[tables, sets, deques, heapqueue, algorithm, bitops]
import ../graph
import ../digraph

proc cycleBasis*[N](g: Graph[N]): seq[seq[N]] =
  ## Return a list of cycles forming a basis for the cycle space.
  ## Each non-tree edge in a BFS spanning tree defines one fundamental cycle.
  ## O(n + m) table operations plus the total length of the returned cycles.
  var gnodes = initHashSet[N]()
  for n in g.adj.keys:
    gnodes.incl(n)
  var cycles: seq[seq[N]]
  while gnodes.len > 0:
    var root: N
    for n in sets.items(gnodes):
      root = n
      break
    # BFS spanning tree: pred[v] = parent of v in tree; order[v] = BFS index
    var pred = initTable[N, N]()
    var depth = initTable[N, int]()
    var order = initTable[N, int]()
    var queue = initDeque[N]()
    pred[root] = root
    depth[root] = 0
    order[root] = 0
    queue.addLast(root)
    while queue.len > 0:
      let z = queue.popFirst()
      for nbr in g.adj[z].keys:
        if nbr notin pred:
          # Tree edge
          pred[nbr] = z
          depth[nbr] = depth[z] + 1
          order[nbr] = order.len
          queue.addLast(nbr)
    # Now find non-tree edges and extract cycles
    var visitOrder: seq[N]
    for k in pred.keys:
      visitOrder.add(k)
    var seenEdge = initHashSet[(int, int)]()
    for u in sets.items(toHashSet(visitOrder)):
      let iu = order[u]
      for v in g.adj[u].keys:
        if v notin pred:
          continue
        let iv = order[v]
        let edgeKey = (min(iu, iv), max(iu, iv))
        if edgeKey in seenEdge:
          continue
        seenEdge.incl(edgeKey)
        # Check if this is a non-tree edge (neither u->v or v->u is a tree edge)
        if pred.getOrDefault(u) == v or pred.getOrDefault(v) == u:
          continue  # tree edge
        if u == v:
          cycles.add(@[u])  # self-loop
          continue
        # Non-tree edge (u, v) — trace paths from u and v back to LCA
        var pathU: seq[N] = @[u]
        var pathV: seq[N] = @[v]
        var cu = u
        var cv = v
        while depth.getOrDefault(cu) > depth.getOrDefault(cv):
          cu = pred[cu]
          pathU.add(cu)
        while depth.getOrDefault(cv) > depth.getOrDefault(cu):
          cv = pred[cv]
          pathV.add(cv)
        while cu != cv:
          cu = pred[cu]
          cv = pred[cv]
          pathU.add(cu)
          pathV.add(cv)
        # Build cycle: pathU + reverse(pathV without LCA)
        var cycle: seq[N]
        for item in pathU:
          cycle.add(item)
        for i in countdown(pathV.len - 2, 0):
          cycle.add(pathV[i])
        cycles.add(cycle)
    # Remove processed nodes
    for k in pred.keys:
      gnodes.excl(k)
  result = cycles
proc simpleCyclesDirected*[N](g: DiGraph[N]): seq[seq[N]] =
  ## Return all simple cycles in a directed graph using Johnson's algorithm.
  ## Warning: can be exponential in the number of cycles.
  var res: seq[seq[N]]

  # Get all nodes as a sorted sequence for consistent ordering
  var allNodes: seq[N]
  for n in g.nodes:
    allNodes.add(n)

  # Build adjacency list
  var adj = initTable[N, seq[N]]()
  for n in allNodes:
    var nbrs: seq[N]
    for s in g.successors(n):
      nbrs.add(s)
    adj[n] = nbrs

  proc findCyclesFrom(startNode: N, adj: Table[N, seq[N]], nodeSet: HashSet[N]) =
    var blocked = initHashSet[N]()
    var blockMap = initTable[N, HashSet[N]]()
    var stack: seq[N]
    var foundCycle = false

    for n in sets.items(nodeSet):
      blockMap[n] = initHashSet[N]()

    proc unblock(u: N) =
      blocked.excl(u)
      if u in blockMap:
        for w in sets.items(blockMap[u]):
          if w in blocked:
            unblock(w)
        blockMap[u] = initHashSet[N]()

    proc circuit(v: N): bool =
      result = false
      stack.add(v)
      blocked.incl(v)
      if v in adj:
        for w in adj[v]:
          if w notin nodeSet:
            continue
          if w == startNode:
            res.add(stack & @[startNode])
            result = true
          elif w notin blocked:
            if circuit(w):
              result = true
      if result:
        unblock(v)
      else:
        if v in adj:
          for w in adj[v]:
            if w in nodeSet:
              if v notin blockMap[w]:
                blockMap[w].incl(v)
      discard stack.pop()

    discard circuit(startNode)

  # For each starting node, find cycles in the subgraph
  var remaining = initHashSet[N]()
  for n in allNodes:
    remaining.incl(n)

  for i in 0 ..< allNodes.len:
    let start = allNodes[i]
    if start notin remaining:
      continue
    findCyclesFrom(start, adj, remaining)
    remaining.excl(start)

  result = res

# =============================================================================
# Minimum cycle basis (weighted) — de Pina's algorithm
# =============================================================================

type
  McbCycle = object
    weight: float
    verts: seq[int]

proc mcbCore(n: int, eu, ev: seq[int], ew: seq[float]): seq[McbCycle] =
  ## de Pina's algorithm on an integer graph without self-loops.
  let m = eu.len
  var off = newSeq[int](n + 1)
  for e in 0 ..< m:
    inc off[eu[e] + 1]
    inc off[ev[e] + 1]
  for i in 0 ..< n:
    off[i + 1] += off[i]
  var arcTo = newSeq[int](2 * m)
  var arcEdge = newSeq[int](2 * m)
  var fill = off
  for e in 0 ..< m:
    arcTo[fill[eu[e]]] = ev[e]
    arcEdge[fill[eu[e]]] = e
    inc fill[eu[e]]
    arcTo[fill[ev[e]]] = eu[e]
    arcEdge[fill[ev[e]]] = e
    inc fill[ev[e]]
  # BFS spanning forest; every non-tree edge is a chord with its own bit.
  var isTree = newSeq[bool](m)
  var seen = newSeq[bool](n)
  var queue = newSeq[int](n)
  for r in 0 ..< n:
    if seen[r]:
      continue
    seen[r] = true
    var head = 0
    var tail = 0
    queue[tail] = r
    inc tail
    while head < tail:
      let u = queue[head]
      inc head
      for a in off[u] ..< off[u + 1]:
        let v = arcTo[a]
        if not seen[v]:
          seen[v] = true
          isTree[arcEdge[a]] = true
          queue[tail] = v
          inc tail
  var chordBit = newSeq[int](m)
  var chords: seq[int]
  for e in 0 ..< m:
    if isTree[e]:
      chordBit[e] = -1
    else:
      chordBit[e] = chords.len
      chords.add(e)
  let k = chords.len
  if k == 0:
    return
  let words = (k + 63) div 64
  # Witness vectors S_i over the chord coordinates, initially unit vectors.
  var witness = newSeq[seq[uint64]](k)
  for i in 0 ..< k:
    witness[i] = newSeq[uint64](words)
    witness[i][i shr 6] = 1'u64 shl (i and 63)
  var dist = newSeq[float](2 * n)
  for x in 0 ..< 2 * n:
    dist[x] = Inf
  var prevNode = newSeq[int](2 * n)
  var prevEdge = newSeq[int](2 * n)
  var touched: seq[int]
  var startStamp = newSeq[int](n)
  var edgeOdd = newSeq[bool](m)
  var edgeUsed = newSeq[bool](m)
  var onPath = newSeq[int](n)
  for v in 0 ..< n:
    onPath[v] = -1
  var oddAdj = newSeq[seq[int]](n)
  var heap: HeapQueue[(float, int)]
  for i in 0 ..< k:
    let si = witness[i]
    template flips(e: int): bool =
      chordBit[e] >= 0 and (si[chordBit[e] shr 6] and
        (1'u64 shl (chordBit[e] and 63))) != 0
    # Shortest odd closed walk: shortest (a, 0) -> (a, 1) path in the
    # parity-lifted graph, from one endpoint a of every edge in supp(S_i).
    var best = Inf
    var bestWalk: seq[int]
    for w in 0 ..< words:
      var bits = si[w]
      while bits != 0:
        let b = w * 64 + countTrailingZeroBits(bits)
        bits = bits and (bits - 1)
        let a = eu[chords[b]]
        if startStamp[a] == i + 1:
          continue
        startStamp[a] = i + 1
        for x in touched:
          dist[x] = Inf
        touched.setLen(0)
        heap.clear()
        dist[2 * a] = 0.0
        touched.add(2 * a)
        heap.push((0.0, 2 * a))
        while heap.len > 0:
          let (d, x) = heap.pop()
          if d > dist[x]:
            continue
          if d >= best:
            break
          if x == 2 * a + 1:
            best = d
            bestWalk.setLen(0)
            var cur = x
            while cur != 2 * a:
              bestWalk.add(prevEdge[cur])
              cur = prevNode[cur]
            break
          let v = x shr 1
          let p = x and 1
          for arc in off[v] ..< off[v + 1]:
            let e = arcEdge[arc]
            let y = 2 * arcTo[arc] + (if flips(e): 1 - p else: p)
            let nd = d + ew[e]
            if nd < dist[y]:
              if dist[y] == Inf:
                touched.add(y)
              dist[y] = nd
              prevNode[y] = x
              prevEdge[y] = e
              heap.push((nd, y))
    # Edges used an odd number of times form an Eulerian subgraph with odd
    # S_i-parity; split it into simple cycles and keep the lightest odd one.
    var oddEdges: seq[int]
    for e in bestWalk:
      edgeOdd[e] = not edgeOdd[e]
    for e in bestWalk:
      if edgeOdd[e]:
        edgeOdd[e] = false
        oddEdges.add(e)
        oddAdj[eu[e]].add(e)
        oddAdj[ev[e]].add(e)
    var chosen = McbCycle(weight: Inf)
    var chosenEdges: seq[int]
    for e0 in oddEdges:
      if edgeUsed[e0]:
        continue
      var path = @[eu[e0]]
      var pathEdges: seq[int]
      onPath[eu[e0]] = 0
      var cur = eu[e0]
      while true:
        var next = -1
        while oddAdj[cur].len > 0:
          let e = oddAdj[cur].pop()
          if not edgeUsed[e]:
            next = e
            break
        if next < 0:
          break
        edgeUsed[next] = true
        let y = if eu[next] == cur: ev[next] else: eu[next]
        if onPath[y] >= 0:
          let p = onPath[y]
          var cyc = McbCycle(verts: path[p .. ^1])
          var cycEdges = pathEdges[p .. ^1]
          cycEdges.add(next)
          var parity = false
          for e in cycEdges:
            cyc.weight += ew[e]
            if flips(e):
              parity = not parity
          if parity and cyc.weight < chosen.weight:
            chosen = cyc
            chosenEdges = cycEdges
          for j in p + 1 ..< path.len:
            onPath[path[j]] = -1
          path.setLen(p + 1)
          pathEdges.setLen(p)
          cur = y
        else:
          onPath[y] = path.len
          path.add(y)
          pathEdges.add(next)
          cur = y
      for v in path:
        onPath[v] = -1
    for e in oddEdges:
      edgeUsed[e] = false
      oddAdj[eu[e]].setLen(0)
      oddAdj[ev[e]].setLen(0)
    assert chosen.weight < Inf
    result.add(chosen)
    # Keep the later witnesses orthogonal to the new cycle.
    var cbits = newSeq[uint64](words)
    for e in chosenEdges:
      let b = chordBit[e]
      if b >= 0:
        cbits[b shr 6] = cbits[b shr 6] xor (1'u64 shl (b and 63))
    for j in i + 1 ..< k:
      var acc = 0
      for w in 0 ..< words:
        acc += countSetBits(cbits[w] and witness[j][w])
      if (acc and 1) == 1:
        for w in 0 ..< words:
          witness[j][w] = witness[j][w] xor si[w]

proc minimumCycleBasis*[N](g: Graph[N], weighted = true): seq[seq[N]] =
  ## Return a minimum weight cycle basis of ``g``: ``m - n + c`` simple
  ## cycles (``c`` connected components, self-loops counted as edges) that
  ## span the cycle space over GF(2) with the smallest total weight. Each
  ## cycle is listed as its nodes in traversal order (the start node is not
  ## repeated; a self-loop is ``@[u]``). Cycles are sorted by weight, then
  ## by length. With ``weighted = false`` every edge has weight 1.
  ##
  ## de Pina's algorithm (J. C. de Pina, PhD thesis, University of
  ## Amsterdam, 1995; K. Kavitha, K. Mehlhorn, D. Michail & K. Paluch, "An
  ## Õ(m²n) algorithm for minimum cycle basis of graphs", Algorithmica 52,
  ## 2008), as in NetworkX ``minimum_cycle_basis``: for each chord ``i`` it
  ## takes the lightest cycle with odd intersection with a witness vector
  ## ``S_i`` (shortest ``(a, 0) -> (a, 1)`` path in the parity-lifted graph)
  ## and then makes the later witnesses orthogonal to it with bitset
  ## updates. O(N · n · m log n) with ``N = m - n + c``.
  ##
  ## Raises ``ValueError`` if a used edge weight is negative.
  var nodes: seq[N]
  var index = initTable[N, int]()
  for u in g.adj.keys:
    index[u] = nodes.len
    nodes.add(u)
  var eu, ev: seq[int]
  var ew: seq[float]
  var entries: seq[(float, seq[N])]
  for u, nbrs in g.adj.pairs:
    let iu = index[u]
    for v, attr in nbrs.pairs:
      let w = if weighted: attr.weight else: 1.0
      if w < 0.0:
        raise newException(ValueError,
          "minimumCycleBasis requires non-negative edge weights")
      let iv = index[v]
      if iu < iv:
        eu.add(iu)
        ev.add(iv)
        ew.add(w)
      elif iu == iv:
        entries.add((w, @[u]))
  for cyc in mcbCore(nodes.len, eu, ev, ew):
    var verts = newSeq[N](cyc.verts.len)
    for j, x in cyc.verts:
      verts[j] = nodes[x]
    entries.add((cyc.weight, verts))
  entries.sort(proc(a, b: (float, seq[N])): int =
    result = cmp(a[0], b[0])
    if result == 0:
      result = cmp(a[1].len, b[1].len))
  result = newSeq[seq[N]](entries.len)
  for j in 0 ..< entries.len:
    result[j] = entries[j][1]
