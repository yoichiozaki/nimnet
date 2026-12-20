# NimNet Graph Algorithm Visualizer

An interactive, step-by-step visualizer for classic graph algorithms. It is
published with the NimNet documentation site at
<https://yoichiozaki.github.io/nimnet/visualizer/>.

It is a fully static app:

- vanilla ES modules, plain CSS and SVG;
- no build step, no npm dependencies, no CDN, no network requests;
- relative paths only, so it works under any base URL.

`index.html` has **no Jekyll front matter**, so Jekyll copies it verbatim.

## Features

- **21 algorithms** in 8 categories. Each has:
  - pseudocode with the current line highlighted;
  - live data-structure views (queue, stack, priority queue, distance/parent
    tables, union–find forest, flow values, colours, convergence chart);
  - a bilingual narration log (English / 日本語).
- **Editable graph**:
  - click empty space to add a node; drag to move a node;
  - Shift-drag between nodes, or use *Add edges* mode (`E`), to add an edge;
  - click an edge to edit its weight;
  - `Del` removes the selection; `Ctrl+Z` / `Ctrl+Y` undo and redo;
  - right-click (or long-press) a node to make it the source or the target;
  - switch directed / weighted; pan, zoom and fit (`F`).
- **Presets**:
  - Zachary karate club, Petersen, K5, K3,3;
  - grid, seeded random G(n, p), random weighted;
  - DAG, flow network, bipartite, road-like weighted map, and more.
- **Layouts**: force-directed, circular, grid, layered (DAG) and bipartite.
- **Player**:
  - step forward/back, play/pause, scrubber, speed (0.25×–30×);
  - keyboard shortcuts: `←` `→` `Space` `Home` `End` `+` `−`; press `?` for
    help.
- **Export as NimNet code**: generates a Nim snippet that builds the current
  graph (`var g = newGraph[int]()`, `g.addWeightedEdge(1, 2, 3.5)`, …) and
  calls the matching NimNet proc. One click copies it.
- **Share**: the graph, algorithm, source/target, options and layout are
  encoded in the URL hash.
- **Compare**: runs Dijkstra, A* and bidirectional Dijkstra on the same graph
  and compares settled nodes, path length and step count.
- **Accessibility and theming**:
  - keyboard operable, ARIA labels and live regions, skip link;
  - colour-blind-safe Okabe–Ito palette, plus shape/dash cues so a state is
    never shown by colour alone;
  - honours `prefers-reduced-motion`;
  - dark theme matching just-the-docs dark, plus a light theme;
  - the UI language defaults from `navigator.language`.

## Algorithms

| Category | Algorithms (module) |
| --- | --- |
| Traversal | BFS (`bfs`), DFS with discovery/finish times and edge classification (`dfs`) |
| Shortest paths | Dijkstra (`dijkstra`), A* with Euclidean heuristic (`astar`), Bellman–Ford with negative-cycle detection (`bellman_ford`), bidirectional Dijkstra (`bidirectional`) |
| Minimum spanning trees | Prim (`prim`), Kruskal with union–find forest (`kruskal`), Borůvka (`boruvka`) |
| Ordering & connectivity | Kahn topological sort (`kahn`), Tarjan SCC (`tarjan_scc`), bridges & articulation points (`bridges`) |
| Flows & matching | Edmonds–Karp with residual view and min cut (`edmonds_karp`), Dinic with level graph and blocking flow (`dinic`), Hopcroft–Karp (`hopcroft_karp`) |
| Graph colouring | Greedy colouring (`greedy_coloring`), DSatur (`dsatur`) |
| Centrality & cores | k-core peeling (`kcore`), PageRank power iteration (`pagerank`) |
| Community detection | Label propagation (`label_propagation`), Louvain (`louvain`) |

## Layout of the code

```
visualizer/
  index.html            page shell (three panels, player, dialogs)
  css/style.css         themes, layout, node/edge state styles
  js/
    app.js              UI wiring: state, URL hash, panels, dialogs, shortcuts
    graph.js            Graph model, JSON + compact share encoding, state codec
    layout.js           force-directed, circular, grid, layered, bipartite layouts
    presets.js          preset graphs (seeded where random)
    frames.js           Recorder (frame builder) and data-structure view helpers
    player.js           timeline player (injectable scheduler, so it is testable)
    render.js           SVG renderer (nodes, edges, arrows, labels, residual arcs)
    panels.js           pseudocode, data-structure views, narration log
    editor.js           pointer/keyboard graph editing
    export.js           "Export as NimNet code" and clipboard helper
    i18n.js             English/Japanese strings, state names, metric names
    heap.js, rng.js, util.js
    algorithms/
      index.js          registry: ALGORITHMS, CATEGORIES, options sanitising
      common.js         shared strings, input checks, UnionFind, FlowNetwork, …
      <algorithm>.js    one module per algorithm
  tests/                Node unit tests (node:test)
```

### Data flow

1. `app.js` holds the current `Graph`, the algorithm, the source/target and
   the options.
2. When any of these change, `app.js` calls
   `algo.run(graph, { source, target, options })`.
3. `run()` returns `{ frames, result, truncated }`.
4. The `Player` moves an index over `frames`. For each frame, `render.js`
   restyles the SVG and `panels.js` redraws the right panel.

Algorithms never touch the DOM. That keeps them pure, deterministic and
testable in Node.

### Frames

A frame is a frozen snapshot:

```js
{
  index, line,              // pseudocode line (0-based) to highlight
  msg: { en, ja },          // narration
  nodeStates, edgeStates,   // id/edge key -> state name, used as CSS class "st-<state>"
  nodeLabels, edgeLabels,   // small text shown next to nodes/edges (dist, flow/cap, …)
  nodeColors, nodeScale,    // colour index (colouring/communities), size factor (PageRank)
  ds: [ … ],                // data-structure views (see frames.js: dsNodes, dsPQ,
                            //   dsTable, dsKV, dsSets, dsChart, dsForest)
  metrics: { … },           // counters shown under the canvas
  extra,                    // algorithm-specific data, e.g. residual arcs for flows
}
```

Frames are built with `Recorder` (`js/frames.js`):

- **Mutate only through Recorder methods**: `node`, `edge`, `edgeByKey`,
  `label`, `color`, `scale`, `edgeLabel` and `metric`. Then call
  `snap(line, msg)` to emit a frame.
- **Copy-on-write**: maps are shared between frames until they change, so
  long runs stay cheap.
- **Lazy views**: `setDS(fn)` and `setExtra(fn)` take functions. They are
  evaluated only when a frame is actually recorded.
- **Frame budget**: big graphs get a budget,
  `frameBudget(g) = clamp(1e6 / (n + m), 250, 4000)` frames.
  - Past the budget, `snap()` only remembers the latest line and message.
  - `finish(result)` always emits the true final state and sets
    `truncated = true`; the UI then shows a notice.
  - Use `if (!rec.recording) …` to skip work that only matters for display.

## Adding an algorithm

1. **Create the module.** Add `js/algorithms/<id>.js` exporting a default
   object; use `bfs.js` as a compact template.

   ```js
   import { M } from '../util.js';
   import { Recorder, dsNodes } from '../frames.js';
   import { T, requireSource } from './common.js';

   export default {
     id: 'myalgo',                       // used in URLs (#a=myalgo)
     category: 'traversal',              // one of CATEGORIES in index.js
     name: M('My algorithm', '私のアルゴリズム'),
     description: M('What it does …', '説明 …'),
     complexity: { time: 'O(V + E)', space: 'O(V)' },
     reference: { text: 'Author, “Title” (year)', url: 'https://…' },
     nimnet: {
       call: 'myProc(g, s)',             // shown in the info card
       code: (c) => [`echo g.myProc(${c.s})`],  // lines appended by the exporter
       imports: [],                      // optional extra Nim imports
     },
     requires: { directed: 'any', source: true },   // 'any' | 'directed' | 'undirected'; target, weights …
     defaultPreset: 'petersen',
     legend: { nodes: ['current', 'done'], edges: ['tree'] },
     options: [],                        // optional: { key, type: 'number'|'select', … }
     pseudocode: ['MyAlgo(G, s):', '  …'],

     run(g, { source, target, options }) {
       requireSource(g, source);         // throws InputError with a bilingual message
       const rec = new Recorder(g);
       rec.setDS(() => [dsNodes('queue', T.queue, [])]);
       rec.node(source, 'current');
       rec.snap(0, M('Start …', '開始 …'));
       // … algorithm, calling rec.* and rec.snap(line, msg) …
       return rec.finish({ /* plain result object used by the tests */ });
     },
   };
   ```

2. **Register it.** Import the module in `js/algorithms/index.js` and add it
   to `ALGORITHMS`, in display order.

3. **New states or metrics.** If you use a new node/edge state or metric
   name, add it to `NODE_STATES`, `EDGE_STATES` or `METRICS` in `js/i18n.js`
   (in both languages). Add matching `.node.st-<state>` / `.edge.st-<state>`
   rules in `css/style.css`. Use a shape or dash cue as well as colour.

4. **UI strings.** Any new UI string goes in both the `en` and `ja` tables in
   `js/i18n.js`. The i18n tests check parity.

5. **Tests.**
   - `frames.test.mjs` automatically checks the structure of every
     registered algorithm: line ranges, bilingual messages, frozen frames,
     the budget and the legend.
   - Add a correctness test to `tests/algorithms.test.mjs`. Compare the
     `result` with an independent reference implementation in
     `tests/_reference.mjs`, on a few presets and seeded random graphs.
   - `export.test.mjs` checks that the generated Nim code calls your proc.

## Running the tests

The tests use Node's built-in runner only (Node 20+):

```sh
node --test docs/visualizer/tests/
```

They cover:

- each algorithm's results against brute-force or reference computations
  (distances, MST weight, topological order, SCCs, bridges/articulation
  points by removal, max flow vs brute-force min cut, matching size,
  proper colourings, core numbers, PageRank, modularity);
- frame well-formedness;
- graph (de)serialisation and share-link hardening;
- NimNet code export, i18n parity, layouts, presets, player and heap.

## Running locally

Browsers block ES modules on `file:` URLs, so serve the `docs` folder:

```sh
python -m http.server 8765 --bind 127.0.0.1 --directory docs
# open http://127.0.0.1:8765/visualizer/
```

## Security notes

- All user-controlled text (node labels, share links) is written with
  `textContent` and SVG attributes, never `innerHTML`.
- Share links are size-limited: 500 nodes, 5,000 edges, 40-character labels.
  The decoder validates input and rejects malformed links. The interactive
  editor is limited to 250 nodes.
- There are no external requests, so the page works offline.

## Integration notes for the docs site

- Link to the page from the docs navigation as `visualizer/`.
- Optionally exclude `visualizer/tests/` and `visualizer/README.md` from the
  Jekyll build. They are harmless if published.
- Add `node --test docs/visualizer/tests/` to CI.
