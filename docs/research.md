---
layout: default
title: Research Notes
nav_order: 5
---

# Research notes
{: .no_toc }

These notes explain how the research-driven update chose its algorithms.
For each area we compared the current literature, NetworkX 3.6 and the
earlier NimNet code, then picked methods that are exact or have proven
guarantees and also run fast in practice. The
[algorithm catalog]({{ site.baseurl }}/algorithms) lists the resulting
procedures.

1. TOC
{:toc}

## Findings that shaped the update

- **Shortest paths below the sorting barrier.** Duan, Mao, Mao, Shu and Yin
  (STOC 2025, [arXiv:2504.17033](https://arxiv.org/abs/2504.17033)) give a
  deterministic O(m log^(2/3) n) algorithm for directed single-source
  shortest paths with non-negative real weights. NimNet implements it as
  `bmsspShortestPaths`. A follow-up by Duan, Mao, Shu and Yin (ICALP 2026,
  [arXiv:2602.07868](https://arxiv.org/abs/2602.07868)) improves the bound
  further. Dijkstra's universal optimality (Haeupler et al.,
  [arXiv:2311.11793](https://arxiv.org/abs/2311.11793)) applies to
  producing nodes *in distance order*, so it does not contradict these
  results. In our measurements BMSSP is about 1.4–1.6× slower than a binary
  heap Dijkstra on the sizes we tested. NimNet therefore keeps Dijkstra as
  the default and offers BMSSP as a reference implementation.
- **Linear-time planarity.** The Left-Right test (de Fraysseix and
  Rosenstiehl; [Brandes 2009](https://www.cs.ubc.ca/~will/536E/papers/LRPlanarityBrandes.pdf))
  replaced the earlier heuristic. NetworkX notes that its own adjacency
  sorting is not linear. NimNet uses a counting sort, so the whole test,
  including the embedding, runs in O(n + m).
- **Exact weighted matching.** Edmonds' blossom algorithm in Galil's
  primal–dual form (O(n³)) now provides `maximumWeightMatching`. The older
  greedy procedures remain as 1/2-approximations.
- **Real Leiden.** The earlier `leidenCommunities` only ran Louvain with an
  extra pass. It is now the full Leiden algorithm, with local moving, a
  refinement phase that keeps communities well-connected, and aggregation
  based on the refined partition. It supports modularity and CPM quality
  functions.
- **Flow engines.** NimNet now provides highest-label push–relabel with
  global relabelling (Goldberg–Tarjan; Cherkassky–Goldberg), Dinitz, and
  Boykov–Kolmogorov. Gomory–Hu trees use Gusfield's method. The
  almost-linear max-flow of Chen et al.
  ([arXiv:2203.00671](https://arxiv.org/abs/2203.00671)) assumes integral,
  polynomially bounded capacities and is not practical to implement, so it
  is not included.
- **Exact diameter in practice.** BoundingDiameters (Takes–Kosters) and
  iFUB usually need only a few BFS runs on real-world graphs, but their
  worst case is still O(nm).
- **Truss conventions.** NimNet uses the convention where every edge of a
  k-truss lies in at least k − 2 triangles. With this convention every
  k-clique is a k-truss, and every non-empty k-truss lies in the
  (k − 1)-core. The NetworkX `k_truss` page states these relationships
  inconsistently, so we did not copy them.
- **Densest subgraph.** Density here means |E(S)| / |S|. The proven
  iteration bound for Greedy++ depends on the optimum density λ*:
  O(Δ log n / (λ* ε²)).
- **Steiner trees.** Mehlhorn's O(m + n log n) and the Kou–Markowsky–Berman
  method both achieve a factor of 2 − 2/ℓ, where ℓ is the number of leaves
  of an optimal tree. Byrka et al. reach ln 4 + ε, which is better in
  theory but impractical.

## Areas not implemented

- Karlin–Klein–Oveis Gharan's (3/2 − ε)-approximation for metric TSP
  ([arXiv:2007.01409](https://arxiv.org/abs/2007.01409)). The improvement
  ε is greater than 10⁻³⁶, so this is a theoretical milestone rather than a
  practical algorithm.
- Babai's quasipolynomial graph isomorphism algorithm
  ([DOI](https://doi.org/10.1145/2897518.2897542)). In practice VF2++ with
  colour refinement is far faster on the inputs NimNet targets.
- The Duan–Pettie (1 − ε)-approximate weighted matching
  ([DOI](https://doi.org/10.1145/2529989)). It is a candidate for future
  work on very large graphs.

## References

These DOIs were checked against the DOI resolver.

### Planarity, matching, assignment, TSP and isomorphism
- de Fraysseix, Rosenstiehl. A characterization of planar graphs by Trémaux orders. *Combinatorica* 1985. [doi:10.1007/BF02579375](https://doi.org/10.1007/BF02579375)
- de Fraysseix, Pach, Pollack. How to draw a planar graph on a grid. *Combinatorica* 1990. [doi:10.1007/BF02122694](https://doi.org/10.1007/BF02122694)
- Chrobak, Payne. A linear-time algorithm for drawing a planar graph on a grid. *IPL* 1995. [doi:10.1016/0020-0190(95)00020-D](https://doi.org/10.1016/0020-0190(95)00020-d)
- Edmonds. Paths, trees, and flowers. *Canad. J. Math.* 1965. [doi:10.4153/CJM-1965-045-4](https://doi.org/10.4153/CJM-1965-045-4)
- Galil. Efficient algorithms for finding maximum matching in graphs. *ACM Comput. Surv.* 1986. [doi:10.1145/6462.6502](https://doi.org/10.1145/6462.6502)
- Jonker, Volgenant. A shortest augmenting path algorithm for dense and sparse linear assignment problems. *Computing* 1987. [doi:10.1007/BF02278710](https://doi.org/10.1007/BF02278710)
- Crouse. On implementing 2D rectangular assignment algorithms. *IEEE TAES* 2016. [doi:10.1109/TAES.2016.140952](https://doi.org/10.1109/TAES.2016.140952)
- Held, Karp. A dynamic programming approach to sequencing problems. *SIAM J.* 1962. [doi:10.1137/0110015](https://doi.org/10.1137/0110015)
- Dueck, Scheuer. Threshold accepting. *J. Comput. Phys.* 1990. [doi:10.1016/0021-9991(90)90201-B](https://doi.org/10.1016/0021-9991(90)90201-B)
- Cordella, Foggia, Sansone, Vento. A (sub)graph isomorphism algorithm for matching large graphs. *IEEE TPAMI* 2004. [doi:10.1109/TPAMI.2004.75](https://doi.org/10.1109/TPAMI.2004.75)
- Jüttner, Madarasi. VF2++ — an improved subgraph isomorphism algorithm. *Discrete Appl. Math.* 2018. [doi:10.1016/j.dam.2018.02.018](https://doi.org/10.1016/j.dam.2018.02.018)
- McKay, Piperno. Practical graph isomorphism, II. *J. Symb. Comput.* 2014. [doi:10.1016/j.jsc.2013.09.003](https://doi.org/10.1016/j.jsc.2013.09.003)

### Communities
- Blondel, Guillaume, Lambiotte, Lefebvre. Fast unfolding of communities in large networks. *J. Stat. Mech.* 2008. [doi:10.1088/1742-5468/2008/10/P10008](https://doi.org/10.1088/1742-5468/2008/10/P10008)
- Traag, Waltman, van Eck. From Louvain to Leiden. *Sci. Rep.* 2019. [doi:10.1038/s41598-019-41695-z](https://doi.org/10.1038/s41598-019-41695-z)
- Rosvall, Bergstrom. Maps of random walks on complex networks reveal community structure. *PNAS* 2008. [doi:10.1073/pnas.0706851105](https://doi.org/10.1073/pnas.0706851105)
- Raghavan, Albert, Kumara. Near linear time algorithm to detect community structures. *Phys. Rev. E* 2007. [doi:10.1103/PhysRevE.76.036106](https://doi.org/10.1103/PhysRevE.76.036106)
- Traag, Šubelj. Large network community detection by fast label propagation. *Sci. Rep.* 2023. [doi:10.1038/s41598-023-29610-z](https://doi.org/10.1038/s41598-023-29610-z)
- Palla, Derényi, Farkas, Vicsek. Uncovering the overlapping community structure. *Nature* 2005. [doi:10.1038/nature03607](https://doi.org/10.1038/nature03607)

### Flow and cuts
- Edmonds, Karp. Theoretical improvements in algorithmic efficiency for network flow problems. *JACM* 1972. [doi:10.1145/321694.321699](https://doi.org/10.1145/321694.321699)
- Goldberg, Tarjan. A new approach to the maximum-flow problem. *JACM* 1988. [doi:10.1145/48014.61051](https://doi.org/10.1145/48014.61051)
- Cherkassky, Goldberg. On implementing the push–relabel method. *Algorithmica* 1997. [doi:10.1007/PL00009180](https://doi.org/10.1007/PL00009180)
- Boykov, Kolmogorov. An experimental comparison of min-cut/max-flow algorithms. *IEEE TPAMI* 2004. [doi:10.1109/TPAMI.2004.60](https://doi.org/10.1109/TPAMI.2004.60)
- Gusfield. Very simple methods for all pairs network flow analysis. *SIAM J. Comput.* 1990. [doi:10.1137/0219009](https://doi.org/10.1137/0219009)
- Stoer, Wagner. A simple min-cut algorithm. *JACM* 1997. [doi:10.1145/263867.263872](https://doi.org/10.1145/263867.263872)

### Cliques, colouring and cores
- Bron, Kerbosch. Algorithm 457. *CACM* 1973. [doi:10.1145/362342.362367](https://doi.org/10.1145/362342.362367)
- Tomita, Tanaka, Takahashi. The worst-case time complexity for generating all maximal cliques. *TCS* 2006. [doi:10.1016/j.tcs.2006.06.015](https://doi.org/10.1016/j.tcs.2006.06.015)
- Eppstein, Löffler, Strash. Listing all maximal cliques in sparse graphs in near-optimal time. 2010. [arXiv:1006.5440](https://arxiv.org/abs/1006.5440)
- San Segundo, Rodríguez-Losada, Jiménez. An exact bit-parallel algorithm for the maximum clique problem. *Comput. Oper. Res.* 2011. [doi:10.1016/j.cor.2010.07.019](https://doi.org/10.1016/j.cor.2010.07.019)
- Brélaz. New methods to color the vertices of a graph. *CACM* 1979. [doi:10.1145/359094.359101](https://doi.org/10.1145/359094.359101)
- San Segundo. A new DSATUR-based algorithm for exact vertex coloring. *Comput. Oper. Res.* 2012. [doi:10.1016/j.cor.2011.10.008](https://doi.org/10.1016/j.cor.2011.10.008)
- Matula, Beck. Smallest-last ordering and clustering and graph coloring algorithms. *JACM* 1983. [doi:10.1145/2402.322385](https://doi.org/10.1145/2402.322385)
- Wang, Cheng. Truss decomposition in massive networks. *PVLDB* 2012. [doi:10.14778/2311906.2311909](https://doi.org/10.14778/2311906.2311909)
- Hébert-Dufresne, Grochow, Allard. Multi-scale structure and topological anomaly detection via a new network statistic: the onion decomposition. *Sci. Rep.* 2016. [doi:10.1038/srep31708](https://doi.org/10.1038/srep31708)

### Density and distances
- Charikar. Greedy approximation algorithms for finding dense components in a graph. *APPROX* 2000. [doi:10.1007/3-540-44436-X_10](https://doi.org/10.1007/3-540-44436-X_10)
- Boob et al. Flowless: extracting densest subgraphs without flow computations. *WWW* 2020. [doi:10.1145/3366423.3380140](https://doi.org/10.1145/3366423.3380140)
- Chekuri, Quanrud, Torres. Densest subgraph: supermodularity, iterative peeling, and flow. *SODA* 2022. [doi:10.1137/1.9781611977073.64](https://doi.org/10.1137/1.9781611977073.64)
- Harb, Quanrud, Chekuri. Faster and scalable algorithms for densest subgraph and decomposition. *NeurIPS* 2022. [doi:10.52202/068431-1955](https://doi.org/10.52202/068431-1955)
- Takes, Kosters. Determining the diameter of small world networks. *CIKM* 2011. [doi:10.1145/2063576.2063748](https://doi.org/10.1145/2063576.2063748)
- Crescenzi et al. On computing the diameter of real-world undirected graphs. *TCS* 2013. [doi:10.1016/j.tcs.2012.09.018](https://doi.org/10.1016/j.tcs.2012.09.018)
- Horton. A polynomial-time algorithm to find the shortest cycle basis of a graph. *SIAM J. Comput.* 1987. [doi:10.1137/0216026](https://doi.org/10.1137/0216026)
- Kavitha et al. A faster algorithm for minimum cycle basis of graphs. *Algorithmica* 2008. [doi:10.1007/s00453-007-9064-z](https://doi.org/10.1007/s00453-007-9064-z)
- Boldi, Rosa, Vigna. HyperANF. *WWW* 2011. [doi:10.1145/1963405.1963493](https://doi.org/10.1145/1963405.1963493)
- Flajolet et al. HyperLogLog. *DMTCS* 2007. [doi:10.46298/dmtcs.3545](https://doi.org/10.46298/dmtcs.3545)

### Shortest paths, trees and decompositions
- Dijkstra. A note on two problems in connexion with graphs. *Numer. Math.* 1959. [doi:10.1007/BF01386390](https://doi.org/10.1007/BF01386390)
- Fredman, Tarjan. Fibonacci heaps and their uses. *JACM* 1987. [doi:10.1145/28869.28874](https://doi.org/10.1145/28869.28874)
- Thorup. Undirected single-source shortest paths with positive integer weights in linear time. *JACM* 1999. [doi:10.1145/316542.316548](https://doi.org/10.1145/316542.316548)
- Duan, Mao, Mao, Shu, Yin. Breaking the sorting barrier for directed single-source shortest paths. *STOC* 2025. [arXiv:2504.17033](https://arxiv.org/abs/2504.17033)
- Edmonds. Optimum branchings. *J. Res. NBS* 1967. [doi:10.6028/jres.071b.032](https://doi.org/10.6028/jres.071b.032)
- Tarjan. Finding optimum branchings. *Networks* 1977. [doi:10.1002/net.3230070103](https://doi.org/10.1002/net.3230070103)
- Gabow, Galil, Spencer, Tarjan. Efficient algorithms for finding minimum spanning trees. *Combinatorica* 1986. [doi:10.1007/BF02579168](https://doi.org/10.1007/BF02579168)
- Eades, Lin, Smyth. A fast and effective heuristic for the feedback arc set problem. *IPL* 1993. [doi:10.1016/0020-0190(93)90079-O](https://doi.org/10.1016/0020-0190(93)90079-O)
- Rose, Tarjan, Lueker. Algorithmic aspects of vertex elimination on graphs. *SIAM J. Comput.* 1976. [doi:10.1137/0205021](https://doi.org/10.1137/0205021)
- Tarjan, Yannakakis. Simple linear-time algorithms to test chordality. *SIAM J. Comput.* 1984. [doi:10.1137/0213035](https://doi.org/10.1137/0213035)
- Bodlaender, Koster. Treewidth computations I. Upper bounds. *Inf. Comput.* 2010. [doi:10.1016/j.ic.2009.03.008](https://doi.org/10.1016/j.ic.2009.03.008)
- Bodlaender et al. On exact algorithms for treewidth. *ACM TALG* 2012. [doi:10.1145/2390176.2390188](https://doi.org/10.1145/2390176.2390188)
- Byrka, Grandoni, Rothvoß, Sanità. An improved LP-based approximation for Steiner tree. *STOC* 2010. [doi:10.1145/1806689.1806769](https://doi.org/10.1145/1806689.1806769)

### Local methods, walks and centrality
- Andersen, Chung, Lang. Local graph partitioning using PageRank vectors. *FOCS* 2006. [doi:10.1109/FOCS.2006.44](https://doi.org/10.1109/FOCS.2006.44)
- Kloster, Gleich. Heat kernel based community detection. *KDD* 2014. [doi:10.1145/2623330.2623706](https://doi.org/10.1145/2623330.2623706)
- Perozzi, Al-Rfou, Skiena. DeepWalk. *KDD* 2014. [doi:10.1145/2623330.2623732](https://doi.org/10.1145/2623330.2623732)
- Grover, Leskovec. node2vec. *KDD* 2016. [doi:10.1145/2939672.2939754](https://doi.org/10.1145/2939672.2939754)
- Vose. A linear algorithm for generating random numbers with a given distribution. *IEEE TSE* 1991. [doi:10.1109/32.92917](https://doi.org/10.1109/32.92917)
- Brandes, Pich. Centrality estimation in large networks. *IJBC* 2007. [doi:10.1142/S0218127407018403](https://doi.org/10.1142/S0218127407018403)
- Riondato, Kornaropoulos. Fast approximation of betweenness centrality through sampling. *WSDM* 2014. [doi:10.1145/2556195.2556224](https://doi.org/10.1145/2556195.2556224)
- Borassi, Natale. KADABRA is an adaptive algorithm for betweenness via random approximation. *ACM JEA* 2019. [doi:10.1145/3284359](https://doi.org/10.1145/3284359)
- Eppstein, Wang. Fast approximation of centrality. *JGAA* 2004. [doi:10.7155/jgaa.00081](https://doi.org/10.7155/jgaa.00081)
