## Calls the research-driven APIs through the umbrella `import nimnet` so that
## name collisions between re-exported modules are caught at compile time.

import std/[unittest, sets, tables, math, random]
import nimnet

proc weightedCycle(n: int): Graph[int] =
  result = newGraph[int]()
  for i in 0 ..< n:
    result.addWeightedEdge(i, (i + 1) mod n, float(i + 1))

suite "umbrella import of research algorithms":
  test "planarity, isomorphism and matching":
    let k5 = completeGraph(5)
    check not isPlanar(k5)
    check isPlanar(cycleGraph(6))
    check vf2ppIsIsomorphic(petersenGraph(), petersenGraph())
    let m = maximumWeightMatching(weightedCycle(6))
    check m.len == 3

  test "assignment and tsp":
    let r = linearSumAssignment(@[@[4.0, 1.0], @[2.0, 3.0]])
    check r.colInd == @[1, 0]
    var g = newGraph[int]()
    for i in 0 ..< 5:
      for j in i + 1 ..< 5:
        g.addWeightedEdge(i, j, float(abs(i - j)))
    check tspHeldKarp(g)[0].len >= 5

  test "flow, community and cohesion":
    var dg = newDiGraph[int]()
    dg.addWeightedEdge(0, 1, 3.0)
    dg.addWeightedEdge(1, 2, 2.0)
    check maximumFlowValue(dg, 0, 2) == 2.0
    let karate = karateClubGraph()
    check leidenCommunities(karate, seed = 1).len >= 2
    check infomapCommunities(karate).len >= 1
    check maxClique(karate).len == 5
    check trussDecomposition(karate).len > 0

  test "distances and shortest paths":
    let g = weightedCycle(8)
    check diameter(pathGraph(5)) == 4
    let d = bmsspShortestPathLengths(g, 0)
    check d[4] == dijkstraPathLength(g, 0, 4)
    check effectiveDiameter(pathGraph(10)) > 0.0

  test "local clustering, walks and approximate centrality":
    let karate = karateClubGraph()
    check localCluster(karate, [0]).cluster.len > 0
    check randomWalks(karate, walkLength = 5, numWalks = 1, seed = 1).len == 34
    check approximateBetweennessCentrality(karate, k = 10, seed = 1).len == 34
    var rng = initRand(1)
    let t = initAliasTable(@[1.0, 2.0])
    check t.sample(rng) in 0 .. 1
    check sample(@[1, 2, 3]) in 1 .. 3

  test "branchings, feedback arcs, chordal and steiner":
    var dg = newDiGraph[int]()
    dg.addWeightedEdge(0, 1, 2.0)
    dg.addWeightedEdge(1, 2, 3.0)
    dg.addWeightedEdge(2, 0, 1.0)
    check branchingWeight(maximumBranching(dg)) == 5.0
    check isFeedbackArcSet(dg, greedyFeedbackArcSet(dg))
    check isChordal(completeGraph(4))
    check steinerTree(pathGraph(5), [0, 4]).numberOfNodes == 5
    check treewidthExact(completeGraph(4)).width == 3
