## Neighbourhood function of a graph, exact and approximated with HyperANF.
##
## The neighbourhood function ``N(t)`` counts the ordered pairs ``(u, v)``
## with ``d(u, v) <= t``; ``N(0) = n`` (every node reaches itself) and
## directed graphs follow out-edges. Results are returned as
## ``@[N(0), N(1), ..., N(T)]`` where ``T`` is the last step at which
## ``N`` still grows (``N(T)`` is the number of reachable pairs).
##
## References:
## - Boldi, Rosa & Vigna, "HyperANF: approximating the
##   neighbourhood function of very large graphs on a budget", WWW 2011.
## - Flajolet, Fusy, Gandouet & Meunier, "HyperLogLog: the
##   analysis of a near-optimal cardinality estimation algorithm", AofA 2007.
## - Palmer, Gibbons & Faloutsos, "ANF: a fast and scalable
##   tool for data mining in massive graphs", KDD 2002.

import std/[tables, math, bitops]
import ../graph
import ../digraph

type
  IntAdj = object
    off, nbr: seq[int]

proc buildSucc[N, A](adj: Table[N, A]): IntAdj =
  var index = initTable[N, int](adj.len)
  for u in adj.keys:
    index[u] = index.len
  result.off = newSeq[int](adj.len + 1)
  var i = 0
  for u, nbrs in adj.pairs:
    for v in nbrs.keys:
      if v != u:
        result.nbr.add(index[v])
    inc i
    result.off[i] = result.nbr.len

proc exactNf(a: IntAdj): seq[float] =
  let n = a.off.len - 1
  if n == 0:
    return
  var counts: seq[int]
  var dist = newSeq[int](n)
  for i in 0 ..< n:
    dist[i] = -1
  var queue = newSeq[int](n)
  for s in 0 ..< n:
    var head = 0
    var tail = 1
    queue[0] = s
    dist[s] = 0
    while head < tail:
      let u = queue[head]
      inc head
      if dist[u] >= counts.len:
        counts.add(0)
      inc counts[dist[u]]
      for k in a.off[u] ..< a.off[u + 1]:
        let v = a.nbr[k]
        if dist[v] < 0:
          dist[v] = dist[u] + 1
          queue[tail] = v
          inc tail
    for j in 0 ..< tail:
      dist[queue[j]] = -1
  result = newSeq[float](counts.len)
  var acc = 0
  for t in 0 ..< counts.len:
    acc += counts[t]
    result[t] = float(acc)

func splitmix64(x: uint64): uint64 =
  var z = x + 0x9E3779B97F4A7C15'u64
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

proc hyperAnf(a: IntAdj, log2m: int, seed: int64): seq[float] =
  if log2m < 4 or log2m > 16:
    raise newException(ValueError, "log2m must be in 4 .. 16")
  let n = a.off.len - 1
  if n == 0:
    return
  let m = 1 shl log2m
  let words = m div 8          # eight 1-byte registers per word
  const high = 0x8080808080808080'u64
  var cur = newSeq[uint64](n * words)
  let salt = splitmix64(cast[uint64](seed))
  for v in 0 ..< n:
    let h = splitmix64(uint64(v) xor salt)
    let j = int(h shr (64 - log2m))
    let rest = h shl log2m
    let rho = if rest == 0: 64 - log2m + 1 else: countLeadingZeroBits(rest) + 1
    cur[v * words + (j shr 3)] = uint64(rho) shl (8 * (j and 7))
  var nxt = cur
  var pow2neg: array[66, float]
  var p = 1.0
  for r in 0 ..< pow2neg.len:
    pow2neg[r] = p
    p *= 0.5
  let mf = float(m)
  let alpha = case m
    of 16: 0.673
    of 32: 0.697
    of 64: 0.709
    else: 0.7213 / (1.0 + 1.079 / mf)
  template estimate(v: int): float =
    var s = 0.0
    var zeros = 0
    for k in v * words ..< (v + 1) * words:
      var x = cur[k]
      for b in 0 ..< 8:
        let r = int(x and 0xFF'u64)
        x = x shr 8
        s += pow2neg[r]
        if r == 0:
          inc zeros
    var e = alpha * mf * mf / s
    if e <= 2.5 * mf and zeros > 0:
      e = mf * ln(mf / float(zeros))
    e
  var est = newSeq[float](n)
  for v in 0 ..< n:
    est[v] = estimate(v)
  result.add(sum(est))
  var changed = newSeq[bool](n)
  for v in 0 ..< n:
    changed[v] = true
  var changedNext = newSeq[bool](n)
  while true:
    # Synchronous round: nxt(v) = cur(v) ∪ cur(w) over changed successors w.
    for v in 0 ..< n:
      changedNext[v] = false
      let base = v * words
      var merged = false
      for arc in a.off[v] ..< a.off[v + 1]:
        let w = a.nbr[arc]
        if not changed[w]:
          continue
        merged = true
        let wb = w * words
        for k in 0 ..< words:
          let x = nxt[base + k]
          let y = cur[wb + k]
          if x != y:
            # Bytewise max of registers < 128 (SWAR).
            let mask = ((((x or high) - y) and high) shr 7) * 0xFF'u64
            nxt[base + k] = (x and mask) or (y and not mask)
      if merged:
        for k in base ..< base + words:
          if nxt[k] != cur[k]:
            changedNext[v] = true
            break
    var anyChange = false
    for v in 0 ..< n:
      if changedNext[v]:
        anyChange = true
        for k in v * words ..< (v + 1) * words:
          cur[k] = nxt[k]
        est[v] = estimate(v)
    if not anyChange:
      break
    result.add(sum(est))
    swap(changed, changedNext)

proc approximateNeighbourhoodFunction*[N](g: Graph[N], log2m = 10,
                                          seed: int64 = 0): seq[float] =
  ## Approximate neighbourhood function ``@[N(0), ..., N(T)]`` with HyperANF
  ## (Boldi, Rosa & Vigna, WWW 2011): every node keeps a HyperLogLog counter
  ## (Flajolet et al., AofA 2007) of ``2^log2m`` registers for its ball
  ## ``B(v, t)``, and ``B(v, t + 1)`` is the register-wise maximum over
  ## ``B(v, t)`` and the balls of its neighbours (only counters that changed
  ## in the previous round are re-read). Each value has relative standard
  ## error about ``1.04 / sqrt(2^log2m)`` (~3.3% for ``log2m = 10``).
  ## Deterministic for a given ``seed``.
  ##
  ## O(T · (m + n · 2^log2m)) time and O(n · 2^log2m) bytes for
  ## ``T`` rounds (the diameter). Raises ``ValueError`` unless
  ## ``4 <= log2m <= 16``. An empty graph returns ``@[]``.
  hyperAnf(buildSucc(g.adj), log2m, seed)

proc approximateNeighbourhoodFunction*[N](g: DiGraph[N], log2m = 10,
                                          seed: int64 = 0): seq[float] =
  ## Directed HyperANF following out-edges, so ``N(t)`` counts pairs
  ## ``(u, v)`` with a directed path of length ``<= t`` from ``u`` to ``v``;
  ## see the ``Graph`` overload.
  hyperAnf(buildSucc(g.adj), log2m, seed)

proc neighbourhoodFunction*[N](g: Graph[N]): seq[float] =
  ## Exact neighbourhood function ``@[N(0), ..., N(T)]`` by one BFS per node
  ## (reference values for HyperANF). O(n · (n + m)) time, O(n + m) space.
  ## An empty graph returns ``@[]``.
  exactNf(buildSucc(g.adj))

proc neighbourhoodFunction*[N](g: DiGraph[N]): seq[float] =
  ## Exact directed neighbourhood function (out-edges); see the ``Graph``
  ## overload.
  exactNf(buildSucc(g.adj))

proc effectiveDiameter*(nf: openArray[float], alpha = 0.9): float =
  ## Interpolated effective diameter of a neighbourhood function: the
  ## (fractional) ``t`` at which ``N(t)`` reaches ``alpha · N(T)``, linearly
  ## interpolating between consecutive steps (Palmer et al., KDD 2002;
  ## Boldi, Rosa & Vigna, WWW 2011). Returns ``0.0`` when ``N(0)`` already
  ## suffices or ``nf`` is empty. O(T). Raises ``ValueError`` unless
  ## ``0 < alpha <= 1``.
  if not (alpha > 0.0 and alpha <= 1.0):
    raise newException(ValueError, "alpha must be in (0, 1]")
  if nf.len == 0:
    return 0.0
  let target = alpha * nf[^1]
  var t = 0
  while t < nf.high and nf[t] < target:
    inc t
  if t == 0:
    return 0.0
  float(t - 1) + (target - nf[t - 1]) / (nf[t] - nf[t - 1])

proc effectiveDiameter*[N](g: Graph[N], alpha = 0.9, log2m = 10,
                           seed: int64 = 0): float =
  ## Approximate effective diameter of ``g`` from its HyperANF
  ## neighbourhood function (see ``approximateNeighbourhoodFunction``).
  ## O(T · (m + n · 2^log2m)).
  if not (alpha > 0.0 and alpha <= 1.0):
    raise newException(ValueError, "alpha must be in (0, 1]")
  effectiveDiameter(approximateNeighbourhoodFunction(g, log2m, seed), alpha)

proc effectiveDiameter*[N](g: DiGraph[N], alpha = 0.9, log2m = 10,
                           seed: int64 = 0): float =
  ## Directed variant of the approximate effective diameter.
  if not (alpha > 0.0 and alpha <= 1.0):
    raise newException(ValueError, "alpha must be in (0, 1]")
  effectiveDiameter(approximateNeighbourhoodFunction(g, log2m, seed), alpha)

proc averageDistance*(nf: openArray[float]): float =
  ## Average distance over the ordered pairs ``(u, v)``, ``u != v``, with
  ## ``v`` reachable from ``u``: ``Σ t · (N(t) - N(t - 1)) / (N(T) - N(0))``
  ## (Boldi, Rosa & Vigna, WWW 2011). Returns ``0.0`` if there is no such
  ## pair. O(T).
  if nf.len < 2 or nf[^1] - nf[0] <= 0.0:
    return 0.0
  var acc = 0.0
  for t in 1 ..< nf.len:
    acc += float(t) * (nf[t] - nf[t - 1])
  acc / (nf[^1] - nf[0])

proc averageDistanceApprox*[N](g: Graph[N], log2m = 10, seed: int64 = 0): float =
  ## Approximate average distance between reachable distinct nodes from the
  ## HyperANF neighbourhood function. O(T · (m + n · 2^log2m)).
  averageDistance(approximateNeighbourhoodFunction(g, log2m, seed))

proc averageDistanceApprox*[N](g: DiGraph[N], log2m = 10, seed: int64 = 0): float =
  ## Directed variant of ``averageDistanceApprox``.
  averageDistance(approximateNeighbourhoodFunction(g, log2m, seed))
