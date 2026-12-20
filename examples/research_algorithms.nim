## Tour of the research-driven algorithms added in the unreleased update.
##
## Run with:
##   nim c -r --threads:on -p:src examples/research_algorithms.nim

import std/[sets, tables, strformat]
import nimnet

let karate = karateClubGraph()

# Linear-time planarity with a certificate.
let k33 = completeBipartiteGraph(3, 3)
let pr = checkPlanarity(k33, counterexample = true)
echo &"K3,3 planar: {pr.isPlanar}, Kuratowski edges: {pr.counterexample.numberOfEdges}"

# VF2++ isomorphism.
echo &"Petersen ≅ Petersen: {vf2ppIsIsomorphic(petersenGraph(), petersenGraph())}"

# Exact weighted matching (Edmonds blossom).
var wg = newGraph[int]()
wg.addWeightedEdge(1, 2, 6.0)
wg.addWeightedEdge(2, 3, 10.0)
wg.addWeightedEdge(3, 4, 6.0)
echo &"Maximum-weight matching: {maximumWeightMatching(wg)}"

# Leiden communities (modularity).
let parts = leidenCommunities(karate, seed = 42)
echo &"Leiden found {parts.len} communities on the karate club"

# Push-relabel maximum flow.
var net = newDiGraph[string]()
net.addWeightedEdge("s", "a", 3.0)
net.addWeightedEdge("s", "b", 2.0)
net.addWeightedEdge("a", "t", 2.0)
net.addWeightedEdge("b", "t", 3.0)
net.addWeightedEdge("a", "b", 1.0)
echo &"Max flow s→t: {maximumFlowValue(net, \"s\", \"t\")}"

# Exact diameter with BoundingDiameters, and the BMSSP shortest paths.
echo &"Karate diameter: {diameter(karate)}"
let dist = bmsspShortestPathLengths(karate, 0)
echo &"BMSSP distance 0→33: {dist[33]}"

# Branch-and-bound maximum clique.
echo &"Maximum clique size: {maxClique(karate).len}"

# Local clustering from a seed node.
let local = localCluster(karate, [0])
echo &"Local cluster around node 0 has {local.cluster.len} nodes"

# Optimum branching (Edmonds / Tarjan).
var dg = newDiGraph[int]()
dg.addWeightedEdge(0, 1, 4.0)
dg.addWeightedEdge(0, 2, 1.0)
dg.addWeightedEdge(2, 1, 5.0)
echo &"Maximum branching weight: {branchingWeight(maximumBranching(dg))}"
