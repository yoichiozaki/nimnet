---
layout: default
title: Algorithm Visualizer
nav_order: 3
---

# Interactive algorithm visualizer
{: .no_toc }

[Open the visualizer]({{ site.baseurl }}/visualizer/){: .btn .btn-green .fs-5 .mb-4 }

The visualizer runs graph algorithms step by step in your browser, so you can
watch how they work. It is a dependency-free static page: it needs no Nim
installation and sends no network requests.

1. TOC
{:toc}

## What you can do

- **Step through algorithms.** Play, pause, move one step forward or back,
  or drag the timeline. The current pseudocode line is highlighted, and
  live panels show the queue, stack, priority queue, distance table or
  chart. A short narration explains each step, in English or Japanese.
- **Edit the graph.** Add, move and delete nodes and edges, edit weights,
  and undo or redo. Right-click a node to set it as the source or target.
- **Start from presets.** Zachary's karate club, Petersen, K₅, K₃,₃, grids,
  seeded random graphs, DAGs, flow networks, bipartite graphs and a road map,
  each with five layouts.
- **Compare algorithms.** Run Dijkstra, A* and bidirectional Dijkstra side by
  side and compare how many nodes each one explores.
- **Export and share.** Copy equivalent NimNet code for the current graph and
  algorithm, or share the exact setup with a URL.
- **Accessibility.** Dark and light themes, colour-blind-safe colours with
  shape and dash cues, keyboard shortcuts and ARIA labels.

## Algorithms

| Category | Algorithms |
|:--|:--|
| Traversal | Breadth-first search; depth-first search with discovery and finish times and edge classification |
| Shortest paths | Dijkstra, A*, Bellman–Ford with negative-cycle detection, bidirectional Dijkstra |
| Spanning trees | Prim, Kruskal, Borůvka |
| Ordering and connectivity | Kahn topological sort, Tarjan strongly connected components, bridges and articulation points |
| Flow and matching | Edmonds–Karp and Dinic, both with a residual graph view and the minimum cut; Hopcroft–Karp |
| Colouring | Greedy colouring, DSatur |
| Cores and centrality | k-core decomposition, PageRank |
| Communities | Label propagation, Louvain |

Each visualization is checked against a reference implementation in an
automated test suite (`node --test docs/visualizer/tests/*.test.mjs`), which
runs in CI.

## From the visualizer to NimNet

Each algorithm in the visualizer has a NimNet counterpart, documented in the
[API reference]({{ site.baseurl }}/api/nimnet.html). The
[algorithm catalog]({{ site.baseurl }}/algorithms) covers the more advanced
methods NimNet provides, such as linear-time planarity, exact weighted
matching, Leiden and Infomap, push–relabel flow and BMSSP shortest paths.
