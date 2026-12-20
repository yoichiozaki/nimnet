---
layout: default
title: Algorithm Catalog
nav_order: 4
---

# Algorithm catalog
{: .no_toc }

This page lists the algorithms added or replaced in the research-driven
update. Each row gives the main NimNet procedure, the method it uses and
its time bound. Here *n* is the number of nodes and *m* the number of
edges. The [research notes]({{ site.baseurl }}/research) give the sources
and the reasons for each choice. The
[API reference]({{ site.baseurl }}/api/nimnet.html) documents every
procedure.

1. TOC
{:toc}

## Planarity

| Procedure | Method | Time |
|:--|:--|:--|
| `isPlanar`, `checkPlanarity` | Left-Right planarity test (de Fraysseix–Rosenstiehl; Brandes) | O(n + m) |
| `kuratowskiSubgraph` | Edge-deletion certificate on top of LR | O(m·(n + m)) |
| `PlanarEmbedding`, `faces`, `traverseFace` | Combinatorial (rotation-system) embedding | O(n + m) |
| `combinatorialEmbeddingToPos`, `planarLayout` | Triangulation plus canonical ordering (de Fraysseix–Pach–Pollack, Chrobak–Payne shift) | O(n) after embedding |

## Matching, assignment and travelling salesman

| Procedure | Method | Time |
|:--|:--|:--|
| `maximumWeightMatching`, `minimumWeightMatching` | Edmonds primal–dual blossom algorithm (Galil) | O(n³) |
| `linearSumAssignment` | Shortest augmenting path (Jonker–Volgenant, Crouse) | O(n³) |
| `minimumWeightFullMatching` | Bipartite assignment over `linearSumAssignment` | O(n³) |
| `tspChristofides` | MST plus minimum-weight perfect matching on odd vertices (factor 3/2) | O(n³) |
| `tspHeldKarp` | Exact bitmask dynamic programming | O(2ⁿ n²) |
| `tspOrOpt`, `tspSimulatedAnnealing`, `tspThresholdAccepting` | Local search and metaheuristics (Dueck–Scheuer) | per iteration |

## Isomorphism

| Procedure | Method | Time |
|:--|:--|:--|
| `vf2ppIsIsomorphic`, `vf2ppIsomorphism`, `vf2ppAllIsomorphisms` | VF2++ with colour-refinement candidate pruning (Jüttner–Madarasi) | exponential worst case; near-linear on typical inputs |
| `isSubgraphIsomorphic`, `subgraphIsomorphisms` | VF2++ for induced subgraphs | exponential worst case |
| `isSubgraphMonomorphic`, `subgraphMonomorphisms` | VF2++ for non-induced subgraphs | exponential worst case |

## Community detection

| Procedure | Method | Time |
|:--|:--|:--|
| `leidenCommunities` | Leiden: local moving, refinement and aggregation, with modularity or CPM quality (Traag–Waltman–van Eck) | about O(m) per iteration |
| `infomapCommunities`, `mapEquation` | Map equation optimisation with two-level codelength (Rosvall–Bergstrom) | about O(m) per sweep |
| `asynLpaCommunities` | Asynchronous label propagation (Raghavan–Albert–Kumara) | O(m) per sweep |
| `fastLabelPropagationCommunities` | Queue-based fast label propagation (Traag–Šubelj) | about O(m) |
| `kCliqueCommunities` | Clique percolation (Palla et al.) | output-sensitive |

## Flow and cuts

| Procedure | Method | Time |
|:--|:--|:--|
| `maximumFlow` with `faPreflowPush` (default) | Highest-label push–relabel with global relabelling and gap heuristic | O(n²√m) |
| `maximumFlow` with `faDinitz` | Dinitz blocking flows | O(n²m) |
| `maximumFlow` with `faBoykovKolmogorov` | Two search trees with tree reuse | O(n²m·\|C\|) |
| `maximumFlow` with `faEdmondsKarp` | Shortest augmenting paths | O(nm²) |
| `gomoryHuTree` | Gusfield's method: n − 1 max-flow calls | n − 1 flows |
| `stoerWagner` | Stoer–Wagner with a binary heap | O(nm + n² log n) |

## Cohesive subgraphs and colouring

| Procedure | Method | Time |
|:--|:--|:--|
| `findCliques` | Bron–Kerbosch with Tomita pivoting and degeneracy ordering (Eppstein–Löffler–Strash) | O(d·n·3^(d/3)) |
| `maxClique`, `cliqueNumber` | Branch and bound with colouring bounds | exponential worst case |
| `maxWeightClique` | Weighted branch and bound | exponential worst case |
| `greedyColor` | DSatur, smallest-last, independent set, connected BFS/DFS and random orders | O(n + m) to O((n + m) log n) |
| `exactColoring`, `chromaticNumberExact` | Exact DSatur branch and bound | exponential worst case |
| `trussDecomposition`, `kTruss`, `trussNumbers` | Triangle-support peeling (Wang–Cheng) | O(m^1.5 log n) |
| `onionLayers` | Bucketed onion decomposition | O(n + m) |
| `densestSubgraph` | Charikar peeling, Greedy++, FISTA or exact | per algorithm |

## Distances and shortest paths

| Procedure | Method | Time |
|:--|:--|:--|
| `diameter`, `radius`, `center`, `periphery`, `eccentricityMap` | BoundingDiameters (Takes–Kosters) | O(nm) worst case; few BFS in practice |
| `diameterIFub` | iFUB (Crescenzi et al.) | O(nm) worst case |
| `bidirectionalDijkstra`, `bidirectionalShortestPath` | Two-sided search | O(m + n log n) |
| `multiSourceDijkstra` | Super-source Dijkstra | O(m + n log n) |
| `bmsspShortestPathLengths`, `bmsspShortestPaths` | Bounded multi-source shortest paths: Duan et al. (2025), which breaks the sorting barrier | O(m log^(2/3) n) |
| `minimumCycleBasis` | De Pina with support vectors | O(N·n·m log n), N = m − n + c |
| `approximateNeighbourhoodFunction`, `effectiveDiameter`, `averageDistanceApprox` | HyperANF with HyperLogLog counters (Boldi–Rosa–Vigna) | O(m) per iteration |

## Directed trees, chordality and decompositions

| Procedure | Method | Time |
|:--|:--|:--|
| `maximumBranching`, `minimumSpanningArborescence`, etc. | Edmonds / Chu–Liu with Tarjan's heap-based contraction | O(m log n) |
| `greedyFeedbackArcSet` | Eades–Lin–Smyth bucket heuristic | O(m) |
| `minimumFeedbackArcSet` | Exact subset dynamic programming per strongly connected component | O(2ᵏ k) |
| `lexBfsOrdering`, `maximumCardinalitySearch` | Partition refinement and bucket search | O(n + m) |
| `isChordal`, `chordalGraphCliques`, `chordalGraphTreewidth` | Maximum cardinality search plus PEO check (Tarjan–Yannakakis) | O(n + m) |
| `completeToChordal` | MCS-M minimal triangulation | O(n(n + m)) |
| `steinerTree` | Mehlhorn (default) or Kou–Markowsky–Berman, factor 2(1 − 1/ℓ) | O(m + n log n) for Mehlhorn |
| `treewidthMinDegree`, `treewidthMinFillIn` | Greedy elimination heuristics (Bodlaender–Koster) | about O(n·m) |
| `treewidthExact` | Exact subset dynamic programming | O*(2ⁿ) |

## Local methods, sampling and centrality

| Procedure | Method | Time |
|:--|:--|:--|
| `approximatePersonalizedPageRank` | Andersen–Chung–Lang push | O(1/(αε)) |
| `approximateHeatKernelPageRank` | hk-relax (Kloster–Gleich) | local; depends on t and ε |
| `sweepCut`, `pageRankNibble`, `localCluster` | Conductance sweep over the diffusion vector | local |
| `randomWalks`, `node2vecWalks` | DeepWalk and node2vec walks with alias sampling (Vose) | O(1) per step |
| `randomWalkWithRestartScores` | Power iteration | O(m) per iteration |
| `approximateBetweennessCentrality` | Pivot sampling (Brandes–Pich) | O(k·m) |
| `riondatoKornaropoulosBetweenness` | VC-dimension sample bound | O(r·m) |
| `approximateClosenessCentrality` | Eppstein–Wang sampling | O(k·m) |
| `betweennessCentrality`, `edgeBetweennessCentrality`, `loadCentrality`, `percolationCentrality` | Brandes accumulation over compact arrays | O(nm) |
| `closenessCentrality`, `harmonicCentrality` | BFS from every node over compact arrays | O(n(n + m)) |
| `eigenvectorCentrality`, `katzCentrality`, `hits` | Power iteration over compact arrays | O(iterations·(n + m)) |

## Benchmarks from the update

These timings come from release builds on one 20-core Windows machine,
measured during development. They show orders of magnitude, not
guarantees.

| Operation | Graph | Before | After |
|:--|:--|--:|--:|
| `diameter` | Barabási–Albert, n = 50 000 | ≈ 1 231 s | 0.335 s |
| `betweennessCentrality` | Barabási–Albert, n = 20 000 | 425 s | 23 s |
| `closenessCentrality` | Barabási–Albert, n = 20 000 | 181 s | 9.9 s |
| `katzCentrality` | Barabási–Albert, n = 20 000 | 5.3 s | 0.22 s |
| `maxClique` | G(200, 0.5) | 18.9 s | 11 ms |
| `vf2ppIsIsomorphic` (old `isIsomorphic` before) | random 3-regular, n = 30 | > 60 s | 0.15 ms |
| `leidenCommunities` | 2 000 nodes | 4.1 s | 8 ms |
| `steinerTree` | n = 20 000, 50 terminals | 5 987 ms | 12.2 ms |
| `isChordal` | 3-tree, n = 5 000 | 845 ms | 1.97 ms |
| `treeDecomposition` | n = 1 000 | 2 089 ms | 9.8 ms |
| `isPlanar` | triangulation, n = 100 000 | — | 147 ms |
| `maximumWeightMatching` | n = 1 000 | — | 119 ms |
| `linearSumAssignment` | 1 000 × 1 000 | — | 58 ms |
