## Tests for the VF2++ engine in ``nimnet/algorithms/isomorphism``:
## graph isomorphism, induced subgraph isomorphism and subgraph
## monomorphism on ``Graph`` and ``DiGraph``, with labels and predicates.

import nimnet/[types, graph, digraph]
import nimnet/algorithms/isomorphism
import std/hashes

type OpaqueNode = object
  id: int

func hash(n: OpaqueNode): Hash = hash(n.id)
func `==`(a, b: OpaqueNode): bool = a.id == b.id

block importSmoke:
  var g = newGraph[OpaqueNode]()
  g.addEdge(OpaqueNode(id: 1), OpaqueNode(id: 2))
  var d = newDiGraph[OpaqueNode]()
  d.addEdge(OpaqueNode(id: 1), OpaqueNode(id: 2))
  let lab = proc (n: OpaqueNode): string = "x"
  let nm = proc (a, b: OpaqueNode): bool = true
  let em = proc (a, b: EdgeAttr): bool = true
  doAssert vf2ppIsIsomorphic(g, g)
  doAssert vf2ppIsIsomorphic(d, d, nm, em, lab, lab)
  doAssert vf2ppIsomorphism(g, g).found
  doAssert vf2ppIsomorphism(d, d, nodeLabel = lab).found
  var c = 0
  for m in vf2ppAllIsomorphisms(g, g): inc c
  for m in vf2ppAllIsomorphisms(d, d): inc c
  doAssert c == 3
  doAssert vf2ppAllIsomorphisms(g, g, limit = 1).len == 1
  doAssert vf2ppAllIsomorphisms(d, d).len == 1
  doAssert isSubgraphIsomorphic(g, g) and isSubgraphIsomorphic(d, d)
  doAssert isSubgraphMonomorphic(g, g, nodeLabel = lab)
  doAssert isSubgraphMonomorphic(d, d, edgeMatch = em)
  for m in subgraphIsomorphisms(g, g): inc c
  for m in subgraphIsomorphisms(d, d): inc c
  for m in subgraphMonomorphisms(g, g): inc c
  for m in subgraphMonomorphisms(d, d): inc c
  doAssert c == 9
  doAssert subgraphIsomorphisms(g, g, nodeMatch = nm).len == 2
  doAssert subgraphIsomorphisms(d, d, limit = 5).len == 1
  doAssert subgraphMonomorphisms(g, g, edgeMatch = em).len == 2
  doAssert subgraphMonomorphisms(d, d).len == 1
  doAssert isIsomorphic(g, g) and isIsomorphic(d, d)
  discard graphIsomorphismMapping(g, g)
  discard graphIsomorphismMapping(d, d)
  doAssert couldBeIsomorphic(g, g) and couldBeIsomorphic(d, d)

import std/[unittest, tables, sets, random, sequtils, algorithm, bitops]

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

type
  Mat = seq[seq[int]]  ## 0 = no edge, otherwise the edge weight (1 or 2)
  Kind = enum
    kIso, kInduced, kMono

proc newMat(n: int): Mat = newSeqWith(n, newSeq[int](n))

proc randMat(rng: var Rand; n: int; directed: bool; p, loopP: float;
             weighted: bool): Mat =
  result = newMat(n)
  for i in 0 ..< n:
    if rng.rand(1.0) < loopP:
      result[i][i] = (if weighted: rng.rand(1 .. 2) else: 1)
    for j in 0 ..< n:
      if i == j or (not directed and j < i):
        continue
      if rng.rand(1.0) < p:
        let w = if weighted: rng.rand(1 .. 2) else: 1
        result[i][j] = w
        if not directed:
          result[j][i] = w

proc subMat(m: Mat; sel: seq[int]): Mat =
  ## Row/column ``a`` of the result is row/column ``sel[a]`` of ``m``.
  result = newMat(sel.len)
  for a in 0 ..< sel.len:
    for b in 0 ..< sel.len:
      result[a][b] = m[sel[a]][sel[b]]

proc build[G](m: Mat; ids: seq[int]; rng: var Rand): G =
  when G is Graph[int]:
    result = newGraph[int]()
  else:
    result = newDiGraph[int]()
  var order = toSeq(0 ..< m.len)
  rng.shuffle(order)
  for i in order:
    result.addNode(ids[i])
  var es: seq[(int, int)]
  for i in 0 ..< m.len:
    for j in 0 ..< m.len:
      if m[i][j] != 0 and (G is DiGraph[int] or i <= j):
        es.add((i, j))
  rng.shuffle(es)
  for (i, j) in es:
    result.addWeightedEdge(ids[i], ids[j], float(m[i][j]))

proc oracle(P, T: Mat; induced: bool; nodeOk: proc (i, t: int): bool;
            edgeOk: proc (pw, tw: int): bool): HashSet[seq[int]] =
  ## Brute force: every injection ``f`` from the nodes of ``P`` into the
  ## nodes of ``T`` such that each edge (and self-loop) of ``P`` is an edge
  ## of ``T`` accepted by ``edgeOk`` and, if ``induced``, each non-edge of
  ## ``P`` is a non-edge of ``T``.
  let k = P.len
  let n = T.len
  var res = initHashSet[seq[int]]()
  var f = newSeq[int](k)
  var used = newSeq[bool](n)
  proc rec(i: int) =
    if i == k:
      res.incl f
      return
    for t in 0 ..< n:
      if used[t] or not nodeOk(i, t):
        continue
      f[i] = t
      var ok = true
      for j in 0 .. i:
        for (a, b) in [(i, j), (j, i)]:
          let pw = P[a][b]
          let tw = T[f[a]][f[b]]
          if pw != 0:
            if tw == 0 or not edgeOk(pw, tw):
              ok = false
          elif induced and tw != 0:
            ok = false
      if ok:
        used[t] = true
        rec(i + 1)
        used[t] = false
  rec(0)
  res

proc alwaysNode(i, t: int): bool = true
proc alwaysEdge(pw, tw: int): bool = true

proc engineAll[G](g1, g2: G; kind: Kind; nm: proc (a, b: int): bool;
                  em: proc (a, b: EdgeAttr): bool;
                  l1, l2: proc (n: int): string): seq[Table[int, int]] =
  case kind
  of kIso:
    for mp in vf2ppAllIsomorphisms(g1, g2, nm, em, l1, l2): result.add mp
  of kInduced:
    for mp in subgraphIsomorphisms(g1, g2, nm, em, l1, l2): result.add mp
  of kMono:
    for mp in subgraphMonomorphisms(g1, g2, nm, em, l1, l2): result.add mp

proc engineExists[G](g1, g2: G; kind: Kind; nm: proc (a, b: int): bool;
                     em: proc (a, b: EdgeAttr): bool;
                     l1, l2: proc (n: int): string): bool =
  case kind
  of kIso: vf2ppIsIsomorphic(g1, g2, nm, em, l1, l2)
  of kInduced: isSubgraphIsomorphic(g1, g2, nm, em, l1, l2)
  of kMono: isSubgraphMonomorphic(g1, g2, nm, em, l1, l2)

proc engineLimited[G](g1, g2: G; kind: Kind; nm: proc (a, b: int): bool;
                      em: proc (a, b: EdgeAttr): bool;
                      l1, l2: proc (n: int): string;
                      limit: int): seq[Table[int, int]] =
  case kind
  of kIso: vf2ppAllIsomorphisms(g1, g2, nm, em, l1, l2, limit)
  of kInduced: subgraphIsomorphisms(g1, g2, nm, em, l1, l2, limit)
  of kMono: subgraphMonomorphisms(g1, g2, nm, em, l1, l2, limit)

type RandomStats = object
  pairs, positives: array[Kind, int]
  autChecks, failures: int

proc randomRun[G](iterations: int; seed: int64): RandomStats =
  ## Cross-validates all three problem kinds against ``oracle`` on random
  ## graphs with at most 7 nodes (optionally with self-loops, weights,
  ## labels, node and edge predicates).
  const directed = G is DiGraph[int]
  var rng = initRand(seed)
  var stats: RandomStats
  for it in 0 ..< iterations:
    let kind = Kind(it mod 3)
    let n1 = if rng.rand(1.0) < 0.05: 0 else: rng.rand(1 .. 7)
    let p = rng.rand(0.15 .. 0.85)
    let loopP = if rng.rand(1.0) < 0.3: 0.25 else: 0.0
    let weighted = rng.rand(1.0) < 0.4
    let m1 = randMat(rng, n1, directed, p, loopP, weighted)
    var corr: seq[int]  # g2 index -> corresponding g1 index (-1: none)
    var m2: Mat
    if kind == kIso:
      corr = toSeq(0 ..< n1)
      rng.shuffle(corr)
      m2 = subMat(m1, corr)
      let r = rng.rand(1.0)
      if r > 0.8:
        m2 = randMat(rng, n1, directed, p, loopP, weighted)
      elif r > 0.6 and n1 >= 2:
        let a = rng.rand(0 ..< n1)
        var b = rng.rand(0 ..< n1 - 1)
        if b >= a: inc b
        m2[a][b] = (if m2[a][b] == 0: 1 else: 0)
        if not directed: m2[b][a] = m2[a][b]
    else:
      let k = if rng.rand(1.0) < 0.05: n1 + 1 else: rng.rand(0 .. n1)
      if k <= n1 and rng.rand(1.0) < 0.85:
        var all = toSeq(0 ..< n1)
        rng.shuffle(all)
        corr = all[0 ..< k]
        m2 = subMat(m1, corr)
        if kind == kMono:
          for a in 0 ..< k:
            for b in 0 ..< k:
              if m2[a][b] != 0 and (directed or a <= b) and rng.rand(1.0) < 0.3:
                m2[a][b] = 0
                m2[b][a] = (if directed: m2[b][a] else: 0)
      else:
        corr = newSeqWith(k, -1)
        m2 = randMat(rng, k, directed, p, loopP, weighted)
    let k2 = m2.len
    var pool1 = toSeq(0 ..< 100)
    var pool2 = toSeq(100 ..< 200)
    rng.shuffle(pool1)
    rng.shuffle(pool2)
    let id1 = pool1[0 ..< n1]
    let id2 = pool2[0 ..< k2]
    var lab, val, ix: Table[int, int]
    for i in 0 ..< n1:
      lab[id1[i]] = rng.rand(0 .. 1)
      val[id1[i]] = rng.rand(0 .. 2)
      ix[id1[i]] = i
    for j in 0 ..< k2:
      let c = corr[j]
      lab[id2[j]] = (if c >= 0 and rng.rand(1.0) < 0.9: lab[id1[c]] else: rng.rand(0 .. 1))
      val[id2[j]] = (if c >= 0: val[id1[c]] + rng.rand(0 .. 1) else: rng.rand(0 .. 2))
      ix[id2[j]] = j
    let g1 = build[G](m1, id1, rng)
    let g2 = build[G](m2, id2, rng)
    let useLab = rng.rand(1.0) < 0.4
    let labMode = rng.rand(0 .. 2)
    let useNode = rng.rand(1.0) < 0.3
    let useEdge = rng.rand(1.0) < 0.4
    let labT = lab
    let valT = val
    var l1, l2: proc (n: int): string
    if useLab:
      let f = proc (n: int): string = $labT[n]
      if labMode != 2: l1 = f
      if labMode != 1: l2 = f
    var nm: proc (a, b: int): bool
    if useNode:
      nm = proc (a, b: int): bool = valT[a] <= valT[b]
    var em: proc (a, b: EdgeAttr): bool
    if useEdge:
      em = proc (a, b: EdgeAttr): bool = a.weight <= b.weight
    let isoKind = kind == kIso
    let (pm, tm, pid, tid) =
      if isoKind: (m1, m2, id1, id2) else: (m2, m1, id2, id1)
    let nodeOk = proc (i, t: int): bool =
      if useLab and labT[pid[i]] != labT[tid[t]]:
        return false
      if useNode:
        let (a, b) = if isoKind: (pid[i], tid[t]) else: (tid[t], pid[i])
        if valT[a] > valT[b]:
          return false
      true
    let edgeOk = proc (pw, tw: int): bool =
      if not useEdge: true
      elif isoKind: pw <= tw
      else: tw <= pw
    let expected =
      if isoKind and pm.len != tm.len: initHashSet[seq[int]]()
      else: oracle(pm, tm, kind != kMono, nodeOk, edgeOk)
    let ixT = ix
    let pLen = pm.len
    proc toF(mp: Table[int, int]): seq[int] =
      var f = newSeq[int](pLen)
      for a, b in mp:
        if isoKind: f[ixT[a]] = ixT[b]
        else: f[ixT[b]] = ixT[a]
      f

    template expectTrue(cond: bool) =
      if not cond:
        inc stats.failures
        if stats.failures <= 3:
          echo "FAILED ", astToStr(cond), " directed=", directed, " it=", it,
            " kind=", kind, " opts=", (useLab, labMode, useNode, useEdge),
            "\n  m1=", m1, "\n  m2=", m2, " expected=", expected.len

    inc stats.pairs[kind]
    if expected.len > 0: inc stats.positives[kind]
    let all = engineAll(g1, g2, kind, nm, em, l1, l2)
    var got = initHashSet[seq[int]]()
    var sizesOk = true
    for mp in all:
      if mp.len != pLen: sizesOk = false
      else: got.incl toF(mp)
    expectTrue sizesOk
    expectTrue got.len == all.len
    expectTrue got == expected
    expectTrue engineExists(g1, g2, kind, nm, em, l1, l2) == (expected.len > 0)
    let lim = rng.rand(0 .. 3)
    expectTrue engineLimited(g1, g2, kind, nm, em, l1, l2, lim).len ==
      min(lim, expected.len)
    if isoKind:
      let first = vf2ppIsomorphism(g1, g2, nm, em, l1, l2)
      expectTrue first.found == (expected.len > 0)
      if first.found:
        expectTrue first.mapping.len == pLen and toF(first.mapping) in expected
      # automorphisms of g1: |Aut| must match the brute force
      let aut = oracle(m1, m1, true, alwaysNode, alwaysEdge).len
      expectTrue vf2ppAllIsomorphisms(g1, g1).len == aut
      inc stats.autChecks
  stats

proc graphFrom(n: int; adjF: proc (a, b: int): bool): Graph[int] =
  result = newGraph[int]()
  for i in 0 ..< n:
    result.addNode(i)
  for i in 0 ..< n:
    for j in i + 1 ..< n:
      if adjF(i, j):
        result.addEdge(i, j)

proc graphFromEdges(n: int; es: openArray[(int, int)]): Graph[int] =
  result = newGraph[int]()
  for i in 0 ..< n:
    result.addNode(i)
  for (a, b) in es:
    result.addEdge(a, b)

proc digraphFromEdges(n: int; es: openArray[(int, int)]): DiGraph[int] =
  result = newDiGraph[int]()
  for i in 0 ..< n:
    result.addNode(i)
  for (a, b) in es:
    result.addEdge(a, b)

proc shrikhande(): Graph[int] =
  graphFrom(16, proc (a, b: int): bool =
    let dx = ((a div 4) - (b div 4) + 4) mod 4
    let dy = ((a mod 4) - (b mod 4) + 4) mod 4
    (dx, dy) in [(0, 1), (0, 3), (1, 0), (3, 0), (1, 1), (3, 3)])

proc rook4(): Graph[int] =
  graphFrom(16, proc (a, b: int): bool =
    (a div 4 == b div 4) xor (a mod 4 == b mod 4))

proc petersen(): Graph[int] =
  result = newGraph[int]()
  for i in 0 ..< 5:
    result.addEdge(i, (i + 1) mod 5)
    result.addEdge(i, i + 5)
    result.addEdge(5 + i, 5 + (i + 2) mod 5)

proc cube(): Graph[int] =
  graphFrom(8, proc (a, b: int): bool = countSetBits(a xor b) == 1)

proc clebsch(): Graph[int] =
  ## Folded 5-cube: 16 nodes, 5-regular, |Aut| = 1920.
  graphFrom(16, proc (a, b: int): bool =
    let x = a xor b
    countSetBits(x) == 1 or x == 15)

proc cycleGraph(n: int): Graph[int] =
  result = newGraph[int]()
  for i in 0 ..< n:
    result.addEdge(i, (i + 1) mod n)

proc pathGraph(n: int): Graph[int] =
  result = newGraph[int]()
  result.addNode(0)
  for i in 0 ..< n - 1:
    result.addEdge(i, i + 1)

proc directedCycle(n: int): DiGraph[int] =
  result = newDiGraph[int]()
  for i in 0 ..< n:
    result.addEdge(i, (i + 1) mod n)

proc permutedCopy[G](g: G; rng: var Rand; offset = 1_000_000): (G, Table[int, int]) =
  ## Copy of ``g`` with nodes relabelled by a random bijection (returned as
  ## ``g`` node -> copy node) and random insertion orders.
  let ns = toSeq(g.nodes)
  var img = ns
  rng.shuffle(img)
  var mp = initTable[int, int]()
  for i, x in ns:
    mp[x] = img[i] + offset
  when G is Graph[int]:
    var h = newGraph[int]()
  else:
    var h = newDiGraph[int]()
  var order = ns
  rng.shuffle(order)
  for x in order:
    h.addNode(mp[x])
  var es: seq[(int, int, float)]
  for (u, v) in g.edges:
    es.add((u, v, g.adj[u][v].weight))
  rng.shuffle(es)
  for (u, v, w) in es:
    h.addWeightedEdge(mp[u], mp[v], w)
  (h, mp)

proc verifyIso[G](g1, g2: G; mp: Table[int, int]): bool =
  ## Edge-by-edge check that ``mp`` is an isomorphism ``g1 -> g2``.
  if mp.len != g1.numberOfNodes or g1.numberOfNodes != g2.numberOfNodes or
     g1.numberOfEdges != g2.numberOfEdges:
    return false
  var seen = initHashSet[int]()
  for k, v in mp:
    if k notin g1.adj or v notin g2.adj or v in seen:
      return false
    seen.incl v
  for (u, v) in g1.edges:
    if not g2.hasEdge(mp[u], mp[v]):
      return false
  true

proc verifyEmbedding[G](g1, g2: G; mp: Table[int, int]; induced: bool): bool =
  ## ``mp`` maps ``g1`` nodes to ``g2`` nodes; checks that it embeds ``g2``.
  if mp.len != g2.numberOfNodes:
    return false
  var inv = initTable[int, int]()
  for k, v in mp:
    if k notin g1.adj or v notin g2.adj or v in inv:
      return false
    inv[v] = k
  for (u, v) in g2.edges:
    if not g1.hasEdge(inv[u], inv[v]):
      return false
  if induced:
    # adjacency pairs inside the image must equal those of g2
    var cnt = 0
    for k, _ in mp:
      for y in g1.adj[k].keys:
        if y in mp: inc cnt
    var cnt2 = 0
    for v in g2.nodes:
      cnt2 += g2.adj[v].len
    if cnt != cnt2:
      return false
  true

proc random3Regular(n: int; rng: var Rand): Graph[int] =
  ## Configuration (pairing) model, resampled until simple.
  while true:
    var stubs = newSeq[int](3 * n)
    for i in 0 ..< 3 * n:
      stubs[i] = i div 3
    rng.shuffle(stubs)
    var g = newGraph[int]()
    for i in 0 ..< n:
      g.addNode(i)
    var ok = true
    for k in countup(0, stubs.len - 1, 2):
      let a = stubs[k]
      let b = stubs[k + 1]
      if a == b or g.hasEdge(a, b):
        ok = false
        break
      g.addEdge(a, b)
    if ok:
      return g

proc gnp[G](n: int; p: float; rng: var Rand): G =
  when G is Graph[int]:
    result = newGraph[int]()
  else:
    result = newDiGraph[int]()
  for i in 0 ..< n:
    result.addNode(i)
  for i in 0 ..< n:
    for j in 0 ..< n:
      if i != j and (G is DiGraph[int] or i < j) and rng.rand(1.0) < p:
        result.addEdge(i, j)

proc distSums[G](g: G): seq[int] =
  ## Sorted multiset of per-node (out-)distance sums: an isomorphism
  ## invariant used to certify that a perturbed copy is non-isomorphic.
  let ns = toSeq(g.nodes)
  let n = ns.len
  var ix = initTable[int, int]()
  for i, x in ns:
    ix[x] = i
  var adj = newSeq[seq[int]](n)
  for i, x in ns:
    for y in g.adj[x].keys:
      adj[i].add ix[y]
  var dist = newSeq[int](n)
  var queue = newSeq[int]()
  for s in 0 ..< n:
    for i in 0 ..< n:
      dist[i] = -1
    dist[s] = 0
    queue.setLen(0)
    queue.add s
    var head = 0
    var total = 0
    while head < queue.len:
      let x = queue[head]
      inc head
      total += dist[x]
      for y in adj[x]:
        if dist[y] < 0:
          dist[y] = dist[x] + 1
          queue.add y
    result.add total + (n - queue.len) * n
  result.sort()

proc swapped[G](g: G; rng: var Rand): G =
  ## Double-edge swap (u-v, x-y) -> (u-y, x-v) that preserves the (in/out)
  ## degree sequence and provably changes the isomorphism class.
  let es = toSeq(g.edges)
  let base = distSums(g)
  while true:
    let (a, b) = es[rng.rand(es.high)]
    var (c, d) = es[rng.rand(es.high)]
    when G is Graph[int]:
      if rng.rand(1) == 1:
        swap(c, d)
    if toHashSet([a, b, c, d]).len < 4 or g.hasEdge(a, d) or g.hasEdge(c, b):
      continue
    var h = g
    h.removeEdge(a, b)
    h.removeEdge(c, d)
    h.addEdge(a, d)
    h.addEdge(c, b)
    if distSums(h) != base:
      return h

proc gridGraph(rows, cols: int): Graph[int] =
  result = newGraph[int]()
  for r in 0 ..< rows:
    for c in 0 ..< cols:
      let v = r * cols + c
      result.addNode(v)
      if c + 1 < cols: result.addEdge(v, v + 1)
      if r + 1 < rows: result.addEdge(v, v + cols)

proc randomTree(n: int; rng: var Rand): Graph[int] =
  result = newGraph[int]()
  result.addNode(0)
  for i in 1 ..< n:
    result.addEdge(i, rng.rand(0 ..< i))

# ---------------------------------------------------------------------------
# Hand-checked cases
# ---------------------------------------------------------------------------

suite "VF2++ isomorphism: small cases":
  test "empty graphs and single nodes":
    let e1 = newGraph[int]()
    let e2 = newGraph[string]()
    check vf2ppIsIsomorphic(e1, e2)
    let r = vf2ppIsomorphism(e1, e2)
    check r.found and r.mapping.len == 0
    check vf2ppAllIsomorphisms(e1, e2).len == 1
    check isIsomorphic(e1, e2)
    check graphIsomorphismMapping(e1, e2).len == 0
    var s1 = newGraph[int]()
    s1.addNode(7)
    var s2 = newGraph[string]()
    s2.addNode("x")
    check vf2ppIsIsomorphic(s1, s2)
    check vf2ppIsomorphism(s1, s2).mapping == {7: "x"}.toTable
    check not vf2ppIsIsomorphic(s1, e2)
    check isSubgraphIsomorphic(s1, e2) and isSubgraphMonomorphic(s1, e2)
    check subgraphMonomorphisms(s1, e2).len == 1
    check subgraphMonomorphisms(s1, e2)[0].len == 0
    check not isSubgraphIsomorphic(e1, s2)
    check not isSubgraphMonomorphic(e1, s2)
    let de = newDiGraph[int]()
    check vf2ppIsIsomorphic(de, de)
    check vf2ppAllIsomorphisms(de, de).len == 1

  test "disconnected graphs":
    let twoTriangles = graphFromEdges(6, [(0, 1), (1, 2), (2, 0), (3, 4), (4, 5), (5, 3)])
    let hexagon = cycleGraph(6)
    check couldBeIsomorphic(twoTriangles, hexagon)
    check not vf2ppIsIsomorphic(twoTriangles, hexagon)
    check not isIsomorphic(twoTriangles, hexagon)
    check graphIsomorphismMapping(twoTriangles, hexagon).len == 0
    check vf2ppAllIsomorphisms(twoTriangles, twoTriangles).len == 72
    check vf2ppAllIsomorphisms(hexagon, hexagon).len == 12
    var withIsolated = cycleGraph(3)
    withIsolated.addNode(9)
    var other = graphFromEdges(4, [(1, 2), (2, 3), (3, 1)])
    check vf2ppIsomorphism(withIsolated, other).mapping[9] == 0
    check subgraphMonomorphisms(twoTriangles, cycleGraph(3)).len == 12
    check isSubgraphMonomorphic(hexagon, pathGraph(6))
    check not isSubgraphIsomorphic(hexagon, pathGraph(6))
    check isSubgraphIsomorphic(hexagon, pathGraph(5))
    check not isSubgraphMonomorphic(twoTriangles, pathGraph(4))

  test "self-loops are matched exactly":
    var a = cycleGraph(3)
    a.addEdge(0, 0)
    var b = graphFromEdges(3, [(0, 1), (1, 2), (2, 0), (2, 2)])
    let r = vf2ppIsomorphism(a, b)
    check r.found and r.mapping[0] == 2
    check vf2ppAllIsomorphisms(a, b).len == 2
    var c = cycleGraph(3)
    c.addEdge(1, 1)
    c.addEdge(2, 2)
    check not vf2ppIsIsomorphic(a, c)
    check not couldBeIsomorphic(a, c)
    # a loopless star K_{1,2} plus a loop on a leaf vs loop on the centre
    let leafLoop = graphFromEdges(3, [(0, 1), (0, 2), (1, 1)])
    let centreLoop = graphFromEdges(3, [(0, 1), (0, 2), (0, 0)])
    check couldBeIsomorphic(leafLoop, leafLoop)
    check not vf2ppIsIsomorphic(leafLoop, centreLoop)
    var loopNode = newGraph[int]()
    loopNode.addEdge(1, 1)
    var plainNode = newGraph[int]()
    plainNode.addNode(5)
    check not isSubgraphIsomorphic(loopNode, plainNode)
    check isSubgraphMonomorphic(loopNode, plainNode)
    check not isSubgraphMonomorphic(plainNode, loopNode)
    check isSubgraphIsomorphic(a, plainNode)
    check subgraphIsomorphisms(a, plainNode).len == 2
    check subgraphMonomorphisms(a, plainNode).len == 3
    check subgraphMonomorphisms(a, loopNode).len == 1
    var dl = newDiGraph[int]()
    dl.addEdge(1, 2)
    dl.addEdge(2, 2)
    var dl2 = newDiGraph[int]()
    dl2.addEdge(1, 2)
    dl2.addEdge(1, 1)
    check not vf2ppIsIsomorphic(dl, dl2)
    check vf2ppIsomorphism(dl, dl).mapping == {1: 1, 2: 2}.toTable

  test "different node types and mapping direction":
    let gi = pathGraph(3)  # 0 - 1 - 2
    var gs = newGraph[string]()
    gs.addEdge("a", "b")
    gs.addEdge("b", "c")
    let r = vf2ppIsomorphism(gi, gs)
    check r.found and r.mapping[1] == "b"
    var edge = newGraph[string]()
    edge.addEdge("x", "y")
    let monos = subgraphMonomorphisms(gi, edge)
    check monos.len == 4
    for mp in monos:
      check mp.len == 2
      check 1 in mp
      check toSeq(mp.values).sorted == @["x", "y"]
    let named = subgraphMonomorphisms(gi, edge,
      nodeMatch = proc (a: int; b: string): bool = (a == 0) == (b == "x"))
    check named.len == 1 and named[0] == {0: "x", 1: "y"}.toTable
    let lab1 = proc (n: int): string = (if n == 1: "mid" else: "end")
    let lab2 = proc (n: string): string = (if n == "b": "mid" else: "end")
    check vf2ppIsIsomorphic(gi, gs, nodeLabel = lab1, nodeLabel2 = lab2)
    let lab3 = proc (n: string): string = (if n == "a": "mid" else: "end")
    check not vf2ppIsIsomorphic(gi, gs, nodeLabel = lab1, nodeLabel2 = lab3)
    check subgraphIsomorphisms(gi, edge, nodeLabel = lab1,
      nodeLabel2 = proc (n: string): string = (if n == "x": "mid" else: "end")).len == 2
    expect ValueError:
      discard vf2ppIsIsomorphic(gi, gs, nodeLabel = lab1)
    expect ValueError:
      discard isSubgraphMonomorphic(gi, edge, nodeLabel2 = lab2)

  test "a single nodeLabel labels both graphs of the same node type":
    var a = pathGraph(3)
    var b = newGraph[int]()
    b.addEdge(10, 11)
    b.addEdge(11, 12)
    let lab = proc (n: int): string = (if n in [1, 11]: "x" else: "y")
    check vf2ppIsIsomorphic(a, b, nodeLabel = lab)
    check vf2ppIsIsomorphic(a, b, nodeLabel2 = lab)
    check vf2ppIsomorphism(a, b, nodeLabel = lab).mapping[1] == 11
    let lab2 = proc (n: int): string = (if n in [0, 11]: "x" else: "y")
    check not vf2ppIsIsomorphic(a, b, nodeLabel = lab2)
    check not vf2ppIsIsomorphic(a, b, nodeLabel2 = lab2)
    check vf2ppIsomorphism(a, b, nodeLabel = lab2).found == false
    check isSubgraphMonomorphic(a, b, nodeLabel = proc (n: int): string = "z")

  test "edge predicates and limits":
    var a = newGraph[int]()
    a.addWeightedEdge(1, 2, 2.0)
    a.addWeightedEdge(2, 3, 1.0)
    var b = newGraph[int]()
    b.addWeightedEdge(7, 8, 1.0)
    b.addWeightedEdge(8, 9, 2.0)
    let sameW = proc (x, y: EdgeAttr): bool = x.weight == y.weight
    let r = vf2ppIsomorphism(a, b, edgeMatch = sameW)
    check r.found and r.mapping == {1: 9, 2: 8, 3: 7}.toTable
    check vf2ppAllIsomorphisms(a, b, edgeMatch = sameW).len == 1
    check vf2ppAllIsomorphisms(a, b).len == 2
    var heavy = newGraph[int]()
    heavy.addWeightedEdge(0, 1, 2.0)
    # g1 edge weight >= g2 edge weight: argument order is (g1 attr, g2 attr)
    let geq = proc (x, y: EdgeAttr): bool = x.weight >= y.weight
    check subgraphMonomorphisms(a, heavy, edgeMatch = geq).len == 2
    check subgraphMonomorphisms(b, heavy, edgeMatch = geq).len == 2
    let leq = proc (x, y: EdgeAttr): bool = x.weight <= y.weight
    check subgraphMonomorphisms(a, heavy, edgeMatch = leq).len == 4
    var k4 = newGraph[int]()
    for i in 0 ..< 4:
      for j in i + 1 ..< 4:
        k4.addEdge(i, j)
    let tri = cycleGraph(3)
    check subgraphMonomorphisms(k4, tri).len == 24
    check subgraphMonomorphisms(k4, tri, limit = 5).len == 5
    check subgraphMonomorphisms(k4, tri, limit = 0).len == 0
    check subgraphIsomorphisms(k4, tri, limit = 100).len == 24
    check vf2ppAllIsomorphisms(k4, k4, limit = 7).len == 7
    check vf2ppAllIsomorphisms(k4, k4).len == 24
    check not isSubgraphIsomorphic(k4, pathGraph(3))
    check subgraphMonomorphisms(k4, pathGraph(3)).len == 24

  test "directed graphs":
    let chain = digraphFromEdges(3, [(0, 1), (1, 2)])
    let collider = digraphFromEdges(3, [(0, 1), (2, 1)])
    let fork = digraphFromEdges(3, [(1, 0), (1, 2)])
    check not vf2ppIsIsomorphic(chain, collider)
    check not vf2ppIsIsomorphic(collider, fork)
    check not couldBeIsomorphic(chain, fork)
    check not isIsomorphic(chain, collider)
    check vf2ppAllIsomorphisms(collider, collider).len == 2
    let c5 = directedCycle(5)
    check vf2ppAllIsomorphisms(c5, c5).len == 5
    var rev = newDiGraph[int]()
    for i in 0 ..< 5:
      rev.addEdge((i + 1) mod 5, i)
    let r = vf2ppIsomorphism(c5, rev)
    check r.found and verifyIso(c5, rev, r.mapping)
    check graphIsomorphismMapping(c5, rev).len == 5
    check isSubgraphMonomorphic(c5, digraphFromEdges(3, [(0, 1), (1, 2)]))
    check subgraphMonomorphisms(c5, digraphFromEdges(3, [(0, 1), (1, 2)])).len == 5
    check not isSubgraphMonomorphic(c5, collider)
    let recip = digraphFromEdges(2, [(0, 1), (1, 0)])
    let single = digraphFromEdges(2, [(0, 1)])
    check isSubgraphMonomorphic(recip, single)
    check not isSubgraphIsomorphic(recip, single)
    check subgraphMonomorphisms(recip, single).len == 2

# ---------------------------------------------------------------------------
# Randomized cross-validation against brute force (n <= 7)
# ---------------------------------------------------------------------------

suite "VF2++ isomorphism: brute-force oracle":
  test "undirected random pairs (iso, induced, mono, |Aut|)":
    let s = randomRun[Graph[int]](360, 20240611)
    check s.failures == 0
    check s.pairs[kIso] + s.pairs[kInduced] + s.pairs[kMono] == 360
    for k in Kind:
      check s.positives[k] * 4 >= s.pairs[k]
      check s.positives[k] < s.pairs[k]
    check s.autChecks == s.pairs[kIso]

  test "directed random pairs (iso, induced, mono, |Aut|)":
    let s = randomRun[DiGraph[int]](360, 777)
    check s.failures == 0
    for k in Kind:
      check s.positives[k] * 4 >= s.pairs[k]
      check s.positives[k] < s.pairs[k]

# ---------------------------------------------------------------------------
# Hard instances
# ---------------------------------------------------------------------------

suite "VF2++ isomorphism: hard instances":
  test "Shrikhande vs 4x4 rook's graph (both srg(16,6,2,2))":
    let sh = shrikhande()
    let rk = rook4()
    check sh.numberOfEdges == 48 and rk.numberOfEdges == 48
    check couldBeIsomorphic(sh, rk)
    check not vf2ppIsIsomorphic(sh, rk)
    check not isIsomorphic(rk, sh)
    check not vf2ppIsomorphism(sh, rk).found
    check vf2ppAllIsomorphisms(sh, sh).len == 192
    check vf2ppAllIsomorphisms(rk, rk).len == 1152
    var rng = initRand(5)
    let (shp, _) = permutedCopy(sh, rng)
    let r = vf2ppIsomorphism(sh, shp)
    check r.found and verifyIso(sh, shp, r.mapping)
    check not vf2ppIsIsomorphic(shp, rk)
    # rook neighbourhoods are two triangles (K4 = row/column), Shrikhande
    # neighbourhoods are hexagons (K4-free)
    let k4 = graphFrom(4, proc (a, b: int): bool = true)
    check subgraphMonomorphisms(rk, k4).len == 8 * 24
    check not isSubgraphMonomorphic(sh, k4)

  test "automorphism group sizes":
    check vf2ppAllIsomorphisms(petersen(), petersen()).len == 120
    check vf2ppAllIsomorphisms(cube(), cube()).len == 48
    check vf2ppAllIsomorphisms(clebsch(), clebsch()).len == 1920
    check vf2ppAllIsomorphisms(cycleGraph(50), cycleGraph(50)).len == 100
    check vf2ppAllIsomorphisms(directedCycle(40), directedCycle(40)).len == 40
    check vf2ppAllIsomorphisms(pathGraph(30), pathGraph(30)).len == 2

  test "Petersen graph substructures":
    let p = petersen()
    check not isSubgraphMonomorphic(p, cycleGraph(3))
    check not isSubgraphMonomorphic(p, cycleGraph(4))
    check subgraphMonomorphisms(p, cycleGraph(5)).len == 120
    check subgraphIsomorphisms(p, cycleGraph(5)).len == 120
    var prism = newGraph[int]()
    for i in 0 ..< 5:
      prism.addEdge(i, (i + 1) mod 5)
      prism.addEdge(i + 5, 5 + (i + 1) mod 5)
      prism.addEdge(i, i + 5)
    check couldBeIsomorphic(p, prism)
    check not vf2ppIsIsomorphic(p, prism)

  test "long cycles and paths use no recursion":
    var rng = initRand(10_000)
    let c = cycleGraph(10_000)
    let (cp, _) = permutedCopy(c, rng)
    let r = vf2ppIsomorphism(c, cp)
    check r.found and verifyIso(c, cp, r.mapping)
    let p = pathGraph(10_000)
    let (pp, _) = permutedCopy(p, rng)
    let rp = vf2ppIsomorphism(pp, p)
    check rp.found and verifyIso(pp, p, rp.mapping)
    var twoCycles = newGraph[int]()
    for i in 0 ..< 5000:
      twoCycles.addEdge(i, (i + 1) mod 5000)
      twoCycles.addEdge(5000 + i, 5000 + (i + 1) mod 5000)
    check couldBeIsomorphic(c, twoCycles)
    check not vf2ppIsIsomorphic(c, twoCycles)
    let dc = directedCycle(10_000)
    let (dcp, _) = permutedCopy(dc, rng)
    let rd = vf2ppIsomorphism(dc, dcp)
    check rd.found and verifyIso(dc, dcp, rd.mapping)
    let c2 = cycleGraph(2000)
    let mono = subgraphMonomorphisms(c2, pathGraph(2000), limit = 1)
    check mono.len == 1 and verifyEmbedding(c2, pathGraph(2000), mono[0], false)
    check not isSubgraphIsomorphic(c2, pathGraph(2000))
    let ind = subgraphIsomorphisms(c2, pathGraph(1999), limit = 1)
    check ind.len == 1 and verifyEmbedding(c2, pathGraph(1999), ind[0], true)

# ---------------------------------------------------------------------------
# Large random graphs: permuted copies and degree-preserving perturbations
# ---------------------------------------------------------------------------

suite "VF2++ isomorphism: large random graphs":
  test "random 3-regular graphs (n = 200 .. 10000)":
    var rng = initRand(3)
    for n in [200, 1000, 2000, 10000]:
      let g = random3Regular(n, rng)
      let (h, _) = permutedCopy(g, rng)
      let r = vf2ppIsomorphism(g, h)
      check r.found and verifyIso(g, h, r.mapping)
      check isIsomorphic(h, g)
      if n <= 1000:
        let bad = swapped(g, rng)
        check couldBeIsomorphic(g, bad)
        check not vf2ppIsIsomorphic(h, bad)
        check graphIsomorphismMapping(bad, g).len == 0

  test "G(n, p), trees and grids":
    var rng = initRand(11)
    let g = gnp[Graph[int]](1000, 0.006, rng)
    let (h, _) = permutedCopy(g, rng)
    let r = vf2ppIsomorphism(g, h)
    check r.found and verifyIso(g, h, r.mapping)
    let bad = swapped(g, rng)
    check not vf2ppIsIsomorphic(bad, h)
    let t = randomTree(2000, rng)
    let (th, _) = permutedCopy(t, rng)
    let rt = vf2ppIsomorphism(t, th)
    check rt.found and verifyIso(t, th, rt.mapping)
    let grid = gridGraph(40, 50)
    let (gh, _) = permutedCopy(grid, rng)
    let rg = vf2ppIsomorphism(gh, grid)
    check rg.found and verifyIso(gh, grid, rg.mapping)
    check vf2ppAllIsomorphisms(grid, gh).len == 4
    check not vf2ppIsIsomorphic(grid, gridGraph(25, 80))

  test "random digraphs":
    var rng = initRand(17)
    let g = gnp[DiGraph[int]](800, 0.005, rng)
    let (h, _) = permutedCopy(g, rng)
    let r = vf2ppIsomorphism(g, h)
    check r.found and verifyIso(g, h, r.mapping)
    check isIsomorphic(g, h)
    let bad = swapped(g, rng)
    check couldBeIsomorphic(g, bad)
    check not vf2ppIsIsomorphic(g, bad)

  test "labelled graphs with node and edge predicates":
    var rng = initRand(23)
    var g = gnp[Graph[int]](500, 0.01, rng)
    var labels = initTable[int, string]()
    for v in g.nodes:
      labels[v] = $"abc"[rng.rand(0 .. 2)]
    for (u, v) in toSeq(g.edges):
      g.addWeightedEdge(u, v, float(rng.rand(1 .. 3)))
    let (h, mp) = permutedCopy(g, rng)
    for v, w in mp:
      labels[w] = labels[v]
    let labelsT = labels
    let lab = proc (n: int): string = labelsT[n]
    let sameW = proc (a, b: EdgeAttr): bool = a.weight == b.weight
    let r = vf2ppIsomorphism(g, h, edgeMatch = sameW, nodeLabel = lab)
    check r.found and verifyIso(g, h, r.mapping)
    var labelsOk = true
    var weightsOk = true
    for v, w in r.mapping:
      if labels[v] != labels[w]: labelsOk = false
    for (u, v) in g.edges:
      if g.adj[u][v].weight != h.adj[r.mapping[u]][r.mapping[v]].weight:
        weightsOk = false
    check labelsOk and weightsOk
    check vf2ppIsIsomorphic(g, h,
      nodeMatch = proc (a, b: int): bool = labelsT[a] == labelsT[b])

# ---------------------------------------------------------------------------
# Constants computed with NetworkX 3.6.1
# ---------------------------------------------------------------------------
#
# import networkx as nx
# from networkx.algorithms.isomorphism import GraphMatcher, DiGraphMatcher
# pats = {"tri": nx.cycle_graph(3), "p4": nx.path_graph(4), "c4": nx.cycle_graph(4)}
# dpats = {"dcyc3": nx.DiGraph([(0, 1), (1, 2), (2, 0)]),
#          "dpath3": nx.DiGraph([(0, 1), (1, 2), (2, 3)]),
#          "ffl": nx.DiGraph([(0, 1), (1, 2), (0, 2)])}
# for (n, p, seed) in [(12, 0.4, 1), (15, 0.3, 2), (10, 0.5, 3)]:
#     G = nx.gnp_random_graph(n, p, seed=seed)
#     print(sorted(G.edges()))
#     for name, P in pats.items():
#         mono = sum(1 for _ in GraphMatcher(G, P).subgraph_monomorphisms_iter())
#         ind = sum(1 for _ in GraphMatcher(G, P).subgraph_isomorphisms_iter())
#         print(name, mono, ind)
# for (n, p, seed) in [(10, 0.3, 4), (12, 0.25, 5)]:
#     G = nx.gnp_random_graph(n, p, seed=seed, directed=True)
#     print(sorted(G.edges()))
#     for name, P in dpats.items():
#         mono = sum(1 for _ in DiGraphMatcher(G, P).subgraph_monomorphisms_iter())
#         ind = sum(1 for _ in DiGraphMatcher(G, P).subgraph_isomorphisms_iter())
#         print(name, mono, ind)
#
# Each count is the number of injective mappings, i.e. (number of copies of
# the pattern) x |Aut(pattern)|, exactly like the iterators of this module.

const
  nxGnp1 = [(0, 1), (0, 4), (0, 9), (0, 10), (1, 4), (1, 7), (1, 10), (1, 11),
    (2, 5), (2, 6), (2, 8), (2, 9), (3, 4), (3, 5), (3, 6), (3, 8), (3, 9),
    (4, 6), (4, 9), (4, 10), (5, 11), (7, 8), (7, 9), (8, 9), (9, 11)]
  nxGnp2 = [(0, 3), (0, 4), (0, 12), (1, 7), (1, 8), (1, 9), (2, 4), (2, 5),
    (2, 7), (2, 11), (3, 10), (5, 8), (5, 11), (5, 13), (7, 8), (7, 12),
    (8, 10), (8, 12), (8, 14), (9, 10), (9, 12), (10, 11), (10, 12), (11, 13),
    (12, 13), (13, 14)]
  nxGnp3 = [(0, 1), (0, 3), (0, 6), (0, 7), (0, 9), (1, 2), (1, 4), (1, 6),
    (1, 8), (2, 7), (3, 4), (3, 5), (3, 7), (4, 7), (4, 9), (5, 8), (5, 9),
    (6, 7), (6, 9), (7, 9)]
  nxDgnp4 = [(0, 1), (0, 2), (0, 4), (0, 5), (1, 0), (1, 3), (1, 4), (1, 5),
    (1, 6), (2, 1), (2, 8), (3, 2), (3, 5), (4, 9), (5, 2), (5, 3), (5, 6),
    (6, 1), (6, 3), (6, 5), (7, 2), (7, 3), (7, 4), (7, 8), (8, 0), (8, 2),
    (8, 9), (9, 0), (9, 7), (9, 8)]
  nxDgnp5 = [(0, 7), (1, 0), (1, 3), (1, 6), (1, 7), (1, 11), (2, 1), (2, 4),
    (2, 5), (2, 7), (2, 8), (3, 4), (3, 11), (4, 0), (4, 1), (4, 5), (5, 2),
    (5, 4), (5, 8), (6, 0), (6, 1), (6, 2), (6, 4), (7, 1), (7, 5), (7, 8),
    (8, 5), (8, 6), (8, 7), (8, 11), (9, 0), (9, 4), (9, 10), (10, 0), (10, 3),
    (10, 8), (10, 11)]

suite "VF2++ isomorphism: NetworkX constants":
  test "undirected pattern counts (triangle, P4, C4)":
    let tri = cycleGraph(3)
    let p4 = pathGraph(4)
    let c4 = cycleGraph(4)
    # (graph, [tri mono, tri induced, p4 mono, p4 induced, c4 mono, c4 induced])
    let cases = [
      (graphFromEdges(12, nxGnp1), [60, 60, 556, 156, 192, 104]),
      (graphFromEdges(15, nxGnp2), [36, 36, 480, 224, 112, 80]),
      (graphFromEdges(10, nxGnp3), [48, 48, 406, 86, 184, 96])]
    for (g, want) in cases:
      check subgraphMonomorphisms(g, tri).len == want[0]
      check subgraphIsomorphisms(g, tri).len == want[1]
      check subgraphMonomorphisms(g, p4).len == want[2]
      check subgraphIsomorphisms(g, p4).len == want[3]
      check subgraphMonomorphisms(g, c4).len == want[4]
      check subgraphIsomorphisms(g, c4).len == want[5]
      var viaIter = 0
      for mp in subgraphMonomorphisms(g, p4):
        if verifyEmbedding(g, p4, mp, false): inc viaIter
      check viaIter == want[2]

  test "directed pattern counts (3-cycle, directed P4, feed-forward loop)":
    let dcyc3 = digraphFromEdges(3, [(0, 1), (1, 2), (2, 0)])
    let dpath3 = digraphFromEdges(4, [(0, 1), (1, 2), (2, 3)])
    let ffl = digraphFromEdges(3, [(0, 1), (1, 2), (0, 2)])
    let cases = [
      (digraphFromEdges(10, nxDgnp4), [27, 12, 154, 3, 25, 2]),
      (digraphFromEdges(12, nxDgnp5), [27, 6, 208, 7, 28, 9])]
    for (g, want) in cases:
      check subgraphMonomorphisms(g, dcyc3).len == want[0]
      check subgraphIsomorphisms(g, dcyc3).len == want[1]
      check subgraphMonomorphisms(g, dpath3).len == want[2]
      check subgraphIsomorphisms(g, dpath3).len == want[3]
      check subgraphMonomorphisms(g, ffl).len == want[4]
      check subgraphIsomorphisms(g, ffl).len == want[5]
      var viaIter = 0
      for mp in subgraphIsomorphisms(g, dpath3):
        if verifyEmbedding(g, dpath3, mp, true): inc viaIter
      check viaIter == want[3]
