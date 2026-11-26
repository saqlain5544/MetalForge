# MetalForge v4.0 API Reference

Include the umbrella header `#include "metalforge.h"` (or `#import "metalforge.h"` in Objective-C to also include `mf_metal.h` and `mf_ui.h`), or import the native Zig module `const mf = @import("metalforge");`.

---

## 1. Zero-Alloc SVG Vector Engine (`include/mf_svg.h` / `src/svg.zig`)

Full SVG path `d` parser, bounded XML `<svg>` document loader, adaptive Bezier/arc flattener, concave ear-clipping triangulator, antialiased stroke tessellator, and 32 built-in 24×24 UI icons. Zero heap allocations; crash-proof against malformed/fuzz/NaN/NULL input.

### Constants, Enums & Types
- Capacity constants: `MF_SVG_MAX_SHAPES` (`64`), `MF_SVG_PATH_BUF_CAP` (`8192`)
- `MfSvgShapeKind` (Zig: `svg.ShapeKind`): `MF_SVG_SHAPE_PATH` (`0`), `MF_SVG_SHAPE_RECT` (`1`), `MF_SVG_SHAPE_CIRCLE` (`2`), `MF_SVG_SHAPE_ELLIPSE` (`3`), `MF_SVG_SHAPE_LINE` (`4`), `MF_SVG_SHAPE_POLYLINE` (`5`), `MF_SVG_SHAPE_POLYGON` (`6`)
- `MfSvgLineJoin` (Zig: `svg.LineJoin`): `MF_SVG_JOIN_MITER` (`0`), `MF_SVG_JOIN_BEVEL` (`1`), `MF_SVG_JOIN_ROUND` (`2`)
- `MfSvgLineCap` (Zig: `svg.LineCap`): `MF_SVG_CAP_BUTT` (`0`), `MF_SVG_CAP_ROUND` (`1`), `MF_SVG_CAP_SQUARE` (`2`)
- `MfIconId` (Zig: `svg.IconId`, `MF_ICON_COUNT = 32`):
  - `MF_ICON_PLAY` (`0`), `MF_ICON_PAUSE` (`1`), `MF_ICON_STOP` (`2`), `MF_ICON_SEARCH` (`3`), `MF_ICON_SETTINGS` (`4`), `MF_ICON_FOLDER` (`5`), `MF_ICON_FILE` (`6`), `MF_ICON_TERMINAL` (`7`), `MF_ICON_CODE` (`8`), `MF_ICON_CHART` (`9`), `MF_ICON_WAVEFORM` (`10`), `MF_ICON_VOLUME` (`11`), `MF_ICON_MUTE` (`12`), `MF_ICON_LOCK` (`13`), `MF_ICON_CHECK` (`14`), `MF_ICON_ALERT` (`15`), `MF_ICON_CLOSE` (`16`), `MF_ICON_PLUS` (`17`), `MF_ICON_MINUS` (`18`), `MF_ICON_CHEVRON_RIGHT` (`19`), `MF_ICON_CHEVRON_DOWN` (`20`), `MF_ICON_STAR` (`21`), `MF_ICON_HEART` (`22`), `MF_ICON_BOLT` (`23`), `MF_ICON_LAYERS` (`24`), `MF_ICON_SLIDERS` (`25`), `MF_ICON_DOWNLOAD` (`26`), `MF_ICON_UPLOAD` (`27`), `MF_ICON_SUN` (`28`), `MF_ICON_MOON` (`29`), `MF_ICON_GRAPH` (`30`), `MF_ICON_SPARKLES` (`31`)
- Types:
  - `MfSvgPoint` (Zig: `svg.Point`): `x`, `y`
  - `MfSvgSubpath` (Zig: `svg.Subpath`): `vertex_offset`, `vertex_count`, `closed`
  - `MfSvgPathResult` (Zig: `svg.PathResult`): `vertex_count`, `subpath_count`, `min_x`, `min_y`, `max_x`, `max_y`, `truncated`, `valid`
  - `MfSvgShape` (Zig: `svg.Shape`): `kind`, `fill` (`MfColor4`), `stroke` (`MfColor4`), `stroke_width`, `opacity`, `params[6]` (`rect: [x,y,w,h,rx,ry]`; `circle: [cx,cy,r]`; `ellipse: [cx,cy,rx,ry]`; `line: [x1,y1,x2,y2]`), `data_offset`, `data_len`, `has_fill`, `has_stroke`
  - `MfSvgDoc` (Zig: `svg.SvgDoc`): `viewbox_x`, `viewbox_y`, `viewbox_w`, `viewbox_h`, `width`, `height`, `shape_count`, `path_data_len`, `has_viewbox`, `truncated`, `shapes[MF_SVG_MAX_SHAPES]`, `path_data[MF_SVG_PATH_BUF_CAP]`
  - `MfSvgStrokeVertex` (Zig: `svg.StrokeVertex`): `x`, `y`, `aa` (`0.0` outer feather, `1.0` solid interior), `dist` (cumulative arc-length)
  - `MfSvgStrokeResult` (Zig: `svg.StrokeResult`): `vertex_count`, `index_count`, `truncated`

### Functions
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `MfSvgPathResult mf_svg_parse_path(const char *d, size_t d_len, float tolerance, MfSvgPoint *out_verts, uint32_t max_verts, MfSvgSubpath *out_subpaths, uint32_t max_subpaths)` | `svg.parsePath` | Parse SVG path `d` (`M/m, L/l, H/h, V/v, C/c, S/s, Q/q, T/t, A/a, Z/z`) with adaptive Bezier/arc flattening into caller-owned flat buffers |
| `bool mf_svg_parse_doc(const char *xml, size_t xml_len, MfSvgDoc *out_doc)` | `svg.parseDoc` | Parse mini-SVG XML document (`<svg>`, `<path>`, `<rect>`, `<circle>`, `<ellipse>`, `<line>`, `<polyline>`, `<polygon>`) into caller-owned bounded `MfSvgDoc` |
| `MfSvgPathResult mf_svg_shape_flatten(const MfSvgDoc *doc, uint32_t shape_idx, float tolerance, MfSvgPoint *out_verts, uint32_t max_verts, MfSvgSubpath *out_subpaths, uint32_t max_subpaths)` | `svg.shapeFlatten` | Flatten shape `shape_idx` inside a parsed `MfSvgDoc` into flat vertex & subpath buffers |
| `uint32_t mf_svg_triangulate(const MfSvgPoint *verts, uint32_t vert_count, uint32_t *out_indices, uint32_t max_indices)` | `svg.triangulate` | Ear-clipping triangulator for arbitrary simple concave polygons (CW or CCW); returns triangle index count (multiple of 3) |
| `MfSvgStrokeResult mf_svg_tessellate_stroke(const MfSvgPoint *verts, uint32_t vert_count, bool closed, float stroke_width, uint32_t join_style, uint32_t cap_style, float miter_limit, float aa_feather, MfSvgStrokeVertex *out_verts, uint32_t max_verts, uint32_t *out_indices, uint32_t max_indices)` | `svg.tessellateStroke` | Antialiased stroke tessellator with miter/bevel/round joins, butt/round/square caps, miter-limit clamping, and edge-AA feather |
| `const char *mf_svg_builtin_icon(uint32_t icon_id)` | `svg.builtinIcon` | Return NUL-terminated 24×24 SVG path string for built-in `MfIconId`, or `NULL` if out of range |

---

## 1a. Native GPU Drawing Canvas (`include/mf_canvas.h` / `src/canvas.zig`)

Zero-per-frame-heap infinite-zoom (`0.05×..64×`) vector drawing canvas with 9 tools, 8-layer stack, non-destructive O(1) undo/redo, 4-wide ARM64 NEON AABB frustum culling, Catmull-Rom variable-width AA ribbons, exact 32-byte `MfVecVertex` GPU mesh output, guaranteed single-click dot stamping, and zero-alloc `<svg>` export.

### Constants, Enums & Types
- Capacity & zoom constants: `MF_CANVAS_MAX_LAYERS` (`8`), `MF_CANVAS_MAX_STROKES` (`1024`), `MF_CANVAS_MAX_POINTS` (`65536`), `MF_CANVAS_MAX_UNDO` (`256`), `MF_CANVAS_ACTIVE_MAX_POINTS` (`4096`), `MF_CANVAS_LAYER_NAME_MAX` (`32`), `MF_CANVAS_MIN_ZOOM` (`0.05f`), `MF_CANVAS_MAX_ZOOM` (`64.0f`).
- `MfCanvasTool` (Zig: `canvas.Tool`, `MF_CANVAS_TOOL_COUNT = 9`):
  - `MF_CANVAS_TOOL_PEN` (`0`), `MF_CANVAS_TOOL_MARKER` (`1`), `MF_CANVAS_TOOL_GLOW_BRUSH` (`2`), `MF_CANVAS_TOOL_LINE` (`3`), `MF_CANVAS_TOOL_RECT` (`4`), `MF_CANVAS_TOOL_ELLIPSE` (`5`), `MF_CANVAS_TOOL_ARROW` (`6`), `MF_CANVAS_TOOL_ERASER` (`7`), `MF_CANVAS_TOOL_PAN` (`8`), `MF_CANVAS_TOOL_COUNT` (`9`).
- Types:
  - `MfCanvasVert` (Zig: `canvas.CanvasVert`, exact 32-byte ABI match with `MfVecVertex`): `float pos[2]`, `float edge_aa`, `float _pad`, `float color[4]`.
  - `MfCanvasCamera` (Zig: `canvas.Camera`): `pan_x`, `pan_y`, `zoom` (`[0.05 .. 64.0]`).
  - `MfCanvasBrush` (Zig: `canvas.Brush`): `tool` (`MfCanvasTool`), `color[4]` (straight RGBA `[0..1]`), `size`, `opacity`, `smoothing` (`[0..1]`), `pressure_sensitivity` (`[0..1]`), `filled` (`RECT` / `ELLIPSE`), `layer_idx` (`[0..7]`), `_pad[2]`.
  - `MfCanvasPoint` (Zig: `canvas.Point`): `x`, `y`, `width`, `pressure`.
  - `MfCanvasLayer` (Zig: `canvas.Layer`): `name[MF_CANVAS_LAYER_NAME_MAX]`, `opacity`, `visible`, `locked`, `_pad[2]`.
  - `MfCanvasStroke` (Zig: `canvas.Stroke`): `point_offset`, `point_count`, `tool`, `color[4]`, `size`, `opacity`, `min_x`, `min_y`, `max_x`, `max_y`, `hidden_by_op`, `layer_idx`, `filled`, `visible`, `_pad`.
  - `MfCanvasUndoOp` (Zig: `canvas.UndoOp`): `stroke_idx`, `group_id`, `op_id`, `watermark`, `kind`, `layer_mask`, `_pad[2]`.
  - `MfCanvas` (Zig: `canvas.Canvas`): `revision`, `magic`, `generation`, `camera`, `layer_count`, `active_layer`, `stroke_count`, `point_count`, `undo_cursor`, `undo_len`, `next_op_id`, `next_group_id`, `active_point_count`, `active_brush`, `stab_x`, `stab_y`, `last_raw_x`, `last_raw_y`, `smooth_pressure`, `has_active`, `active_erasing`, `heap_owned`, `_pad0`, `layers[MF_CANVAS_MAX_LAYERS]`, `strokes[MF_CANVAS_MAX_STROKES]`, SoA NEON AABBs (`aabb_min_x`, `aabb_min_y`, `aabb_max_x`, `aabb_max_y` `[MF_CANVAS_MAX_STROKES]`), `undo_ops[MF_CANVAS_MAX_UNDO]`, `active_points[MF_CANVAS_ACTIVE_MAX_POINTS]`, `points[MF_CANVAS_MAX_POINTS]`.

### Lifecycle, Camera & Brush Presets
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `MfCanvas *mf_canvas_create(void)` | `canvas.create` | Allocate and initialize a generation-stamped `MfCanvas` via `page_allocator` |
| `void mf_canvas_destroy(MfCanvas *canvas)` | `canvas.destroy` | Invalidate magic/generation and release heap-owned `MfCanvas` (safe on `NULL` or double-destroy) |
| `void mf_canvas_init(MfCanvas *canvas)` | `canvas.init` | Initialize a caller-owned `MfCanvas` in place (3 default layers: Background, Vector Ink, Annotations) |
| `size_t mf_canvas_struct_size(void)` | `@sizeOf(canvas.Canvas)` | Return exact byte size of `MfCanvas` for ABI validation |
| `bool mf_canvas_screen_to_world(const MfCanvas *canvas, float screen_x, float screen_y, float vp_x, float vp_y, float vp_w, float vp_h, float *out_world_x, float *out_world_y)` | `canvas.screenToWorld` | Map logical screen coordinates inside viewport `(vp_x, vp_y, vp_w, vp_h)` to infinite world coordinates |
| `bool mf_canvas_world_to_screen(const MfCanvas *canvas, float world_x, float world_y, float vp_x, float vp_y, float vp_w, float vp_h, float *out_screen_x, float *out_screen_y)` | `canvas.worldToScreen` | Map world coordinates to logical screen coordinates inside viewport |
| `void mf_canvas_zoom_at(MfCanvas *canvas, float screen_x, float screen_y, float vp_x, float vp_y, float vp_w, float vp_h, float zoom_factor)` | `canvas.zoomAt` | Anchor-preserving zoom-to-cursor clamped to `[MF_CANVAS_MIN_ZOOM, MF_CANVAS_MAX_ZOOM]` |
| `void mf_canvas_pan_by(MfCanvas *canvas, float screen_dx, float screen_dy)` | `canvas.panBy` | Pan camera by logical screen delta `(screen_dx, screen_dy)` scaled by current zoom |
| `void mf_canvas_reset_view(MfCanvas *canvas)` | `canvas.resetView` | Reset camera to `(pan_x = 0, pan_y = 0, zoom = 1.0)` |
| `MfCanvasCamera mf_canvas_get_camera(const MfCanvas *canvas)` | `canvas.Canvas.camera` | Read current `MfCanvasCamera` (default identity camera if invalid) |
| `void mf_canvas_set_camera(MfCanvas *canvas, MfCanvasCamera cam)` | `canvas.Canvas.camera` | Set camera with finite/zoom clamping and revision bump |
| `MfCanvasBrush mf_canvas_default_brush(uint32_t tool)` | `canvas.defaultBrush` | Return tuned default `MfCanvasBrush` preset for any `MfCanvasTool` |

### Drawing Input, Eraser, 8-Layer Stack & O(1) Undo/Redo
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `bool mf_canvas_stroke_begin(MfCanvas *canvas, float world_x, float world_y, float pressure, MfCanvasBrush brush)` | `canvas.strokeBegin` | Begin a stroke or erase session at `(world_x, world_y)` with Force Touch pressure (respects locked layers) |
| `bool mf_canvas_stroke_point(MfCanvas *canvas, float world_x, float world_y, float pressure, bool constrain_shift)` | `canvas.strokePoint` | Append stabilized freehand point (velocity pressure fallback if `<= 0`) or update constrained shape endpoint (`constrain_shift`) |
| `bool mf_canvas_stroke_end(MfCanvas *canvas)` | `canvas.strokeEnd` | Commit active stroke into storage + SoA AABBs + undo ring (commits single-click dots cleanly, never drops zero-drag clicks) |
| `uint32_t mf_canvas_erase_at(MfCanvas *canvas, float world_x, float world_y, float radius)` | `canvas.eraseAt` | Non-destructively erase visible strokes on unlocked layers intersecting circle `(world_x, world_y, radius)`; returns erased count |
| `bool mf_canvas_layer_set(MfCanvas *canvas, uint32_t idx, const char *name, bool visible, bool locked, float opacity)` | `canvas.layerSet` | Update layer `idx` (`0..7`) name (optional), visibility, lock state, and opacity |
| `bool mf_canvas_layer_get(const MfCanvas *canvas, uint32_t idx, MfCanvasLayer *out_layer)` | `canvas.Canvas.layers` | Copy `MfCanvasLayer` descriptor for `idx` into `out_layer` |
| `bool mf_canvas_layer_clear(MfCanvas *canvas, uint32_t idx)` | `canvas.layerClear` | Undoably hide all visible strokes on unlocked layer `idx` |
| `uint32_t mf_canvas_layer_count(const MfCanvas *canvas)` | `canvas.Canvas.layer_count` | Number of active layers (`<= MF_CANVAS_MAX_LAYERS`) |
| `bool mf_canvas_set_active_layer(MfCanvas *canvas, uint32_t idx)` | `canvas.Canvas.active_layer` | Select active target layer `idx` (`0..7`) |
| `uint32_t mf_canvas_get_active_layer(const MfCanvas *canvas)` | `canvas.Canvas.active_layer` | Query current active layer index |
| `bool mf_canvas_undo(MfCanvas *canvas)` | `canvas.undo` | O(1) non-destructive undo of the latest stroke, erase group, or clear batch |
| `bool mf_canvas_redo(MfCanvas *canvas)` | `canvas.redo` | O(1) non-destructive redo of the next undone operation group |
| `bool mf_canvas_can_undo(const MfCanvas *canvas)` | `canvas.Canvas.undo_cursor` | Query whether at least one undo operation is available |
| `bool mf_canvas_can_redo(const MfCanvas *canvas)` | `canvas.Canvas.undo_len` | Query whether at least one redo operation is available |
| `void mf_canvas_clear(MfCanvas *canvas)` | `canvas.clearCanvas` | Undoably clear all visible strokes on unlocked layers |

### Inspection, NEON Frustum-Culled GPU Tessellation, SVG Export & Demo Seed
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `uint32_t mf_canvas_stroke_count(const MfCanvas *canvas)` | `canvas.visibleStrokeCount` | Count of currently visible committed strokes |
| `uint32_t mf_canvas_point_count(const MfCanvas *canvas)` | `canvas.Canvas.point_count` | Total committed stroke points stored (`<= MF_CANVAS_MAX_POINTS`) |
| `bool mf_canvas_has_active_stroke(const MfCanvas *canvas)` | `canvas.Canvas.has_active` | Query whether an uncommitted live stroke is in progress |
| `uint64_t mf_canvas_revision(const MfCanvas *canvas)` | `canvas.Canvas.revision` | Monotonic mutation revision counter for dirty/caching checks |
| `bool mf_canvas_tessellate_visible(const MfCanvas *canvas, float vp_x, float vp_y, float vp_w, float vp_h, MfCanvasVert *out_verts, uint32_t max_verts, uint32_t *out_indices, uint32_t max_indices, uint32_t *out_vert_count, uint32_t *out_index_count, uint32_t *out_culled_strokes)` | `canvas.tessellateVisible` | 4-wide NEON SoA AABB frustum cull + Catmull-Rom/shape/disc tessellation into 32-byte `MfCanvasVert` (`== MfVecVertex`) buffers |
| `bool mf_canvas_export_svg(const MfCanvas *canvas, char *out_buf, size_t cap, size_t *out_len)` | `canvas.exportSvg` | Zero-alloc vector `<svg>` serializer writing NUL-terminated SVG into caller-owned `out_buf` |
| `void mf_canvas_seed_demo(MfCanvas *canvas)` | `canvas.seedDemo` | Populate canvas with a rich multi-layer demo scene (glow strokes, shapes, arrows, single-click starlight dots) |

---

## 2. Charts, Radix-2 Real FFT & Interactive DAG Node-Graph (`include/mf_charts.h` / `src/charts.zig`)

Zero-allocation, NaN/Inf/NULL-guarded data visualization kernels, in-place Radix-2 Real FFT, and bounded interactive cycle-guarded DAG Node-Graph.

### Constants, Enums & Types
- Capacity constants: `MF_CHART_MAX_TICKS` (`32`), `MF_GRAPH_MAX_NODES` (`128`), `MF_GRAPH_MAX_PORTS` (`256`), `MF_GRAPH_MAX_EDGES` (`256`)
- `MfPortDir` (Zig: `charts.PortDir`): `MF_PORT_INPUT` (`0`), `MF_PORT_OUTPUT` (`1`)
- Chart types:
  - `MfChartPoint` (Zig: `charts.ChartPoint`): `x`, `y`
  - `MfNiceTicks` (Zig: `charts.NiceTicks`): `nice_min`, `nice_max`, `step`, `tick_count`, `ticks[MF_CHART_MAX_TICKS]`, `valid`
  - `MfDonutSlice` (Zig: `charts.DonutSlice`): `start_angle`, `end_angle`, `mid_angle`, `fraction`, `label_x`, `label_y`, `source_index`
  - `MfOhlcBar` (Zig: `charts.OhlcBar`): `open`, `high`, `low`, `close`, `volume`
  - `MfOhlcBounds` (Zig: `charts.OhlcBounds`): `min_price`, `max_price`, `max_volume`, `bullish_count`, `bearish_count`, `valid`
  - `MfChartHit` (Zig: `charts.ChartHit`): `index` (`-1` if no hit), `distance`, `point_x`, `point_y`
- Node-Graph types:
  - `MfGraphNode` (Zig: `charts.GraphNode`): `id`, `x`, `y`, `w`, `h`, `user_tag`, `alive`, `selected`
  - `MfGraphPort` (Zig: `charts.GraphPort`): `id`, `node_id`, `dir` (`MfPortDir`), `type_id` (`0` = wildcard, `> 0` = strict match), `local_x`, `local_y`, `alive`
  - `MfGraphEdge` (Zig: `charts.GraphEdge`): `id`, `from_port`, `to_port`, `alive`
  - `MfNodeGraph` (Zig: `charts.NodeGraph`): `nodes[128]`, `ports[256]`, `edges[256]`, `node_count`, `port_count`, `edge_count`

### Chart & FFT Functions
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `uint32_t mf_chart_lttb(const float *in_x, const float *in_y, uint32_t in_count, uint32_t target_count, MfChartPoint *out_points)` | `charts.lttb` | Largest-Triangle-Three-Buckets $O(N)$ downsampling (`in_x` nullable → implicit `0, 1, 2, ...`); returns points written |
| `MfNiceTicks mf_chart_nice_ticks(float min_val, float max_val, uint32_t desired_ticks)` | `charts.niceTicks` | Wilkinson/Heckbert nice axis ticks for any finite `[min_val, max_val]` range |
| `uint32_t mf_fft_real_magnitude(const float *samples, uint32_t n, bool apply_hann_window, float *out_linear, float *out_db)` | `charts.fftRealMagnitude` | Zero-alloc in-place Radix-2 Real FFT (`n` power-of-2 in `64..1024`); writes `n/2 + 1` bins to nullable `out_linear`/`out_db`, returns bin count or `0` |
| `uint32_t mf_chart_donut_slices(const float *values, uint32_t count, float start_angle_rad, float pad_angle_rad, float cx, float cy, float label_radius, MfDonutSlice *out_slices, uint32_t max_slices)` | `charts.donutSlices` | Pie/Donut slice angular layout and label anchor computation; returns slice count written |
| `MfOhlcBounds mf_chart_ohlc_bounds(const MfOhlcBar *bars, uint32_t count)` | `charts.ohlcBounds` | OHLC candlestick price/volume bounds and bullish/bearish tally |
| `MfChartHit mf_chart_hit_series(const MfChartPoint *points, uint32_t count, float query_x, float query_y, float max_dist)` | `charts.hitSeries` | Nearest-point hit test across a plotted series within `max_dist` |

### Node-Graph Functions
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `void mf_graph_init(MfNodeGraph *g)` | `charts.graphInit` | Zero-initialize a bounded `MfNodeGraph` |
| `int32_t mf_graph_add_node(MfNodeGraph *g, float x, float y, float w, float h, uint32_t user_tag)` | `charts.graphAddNode` | Add node; returns node ID (`0..127`) or `-1` if full/invalid |
| `bool mf_graph_remove_node(MfNodeGraph *g, uint32_t node_id)` | `charts.graphRemoveNode` | Remove node along with its attached ports and incident edges |
| `int32_t mf_graph_add_port(MfNodeGraph *g, uint32_t node_id, uint32_t dir, uint32_t type_id, float local_x, float local_y)` | `charts.graphAddPort` | Attach typed input/output port relative to node origin; returns port ID or `-1` |
| `int32_t mf_graph_connect(MfNodeGraph *g, uint32_t from_port, uint32_t to_port)` | `charts.graphConnect` | Cycle-checked and type-checked directed edge (`OUTPUT -> INPUT`); returns edge ID or `-1` |
| `bool mf_graph_disconnect(MfNodeGraph *g, uint32_t edge_id)` | `charts.graphDisconnect` | Remove edge `edge_id` |
| `uint32_t mf_graph_topo_sort(const MfNodeGraph *g, uint32_t *out_node_ids, uint32_t max_out)` | `charts.graphTopoSort` | Zero-alloc Kahn topological sort; writes live node IDs into `out_node_ids` and returns count |
| `uint32_t mf_graph_sample_wire(float x0, float y0, float x1, float y1, float curvature, MfChartPoint *out_points, uint32_t sample_count)` | `charts.graphSampleWire` | Sample smooth cubic Bezier wire from `(x0, y0)` to `(x1, y1)`; returns sample count written |
| `int32_t mf_graph_hit_port(const MfNodeGraph *g, float px, float py, float radius)` | `charts.graphHitPort` | Hit-test world-space ports within `radius`; returns port ID or `-1` |
| `int32_t mf_graph_hit_node(const MfNodeGraph *g, float px, float py)` | `charts.graphHitNode` | Hit-test nodes (topmost / highest ID wins); returns node ID or `-1` |

---

## 3. Universal Any-Style Design Tokens & Safety Auditor (`include/mf_style.h` / `src/style.zig`)

Zero-allocation aesthetic token system (6 distinct presets + Oklab morphing + scoped stack) paired with the global lock-free atomic crash-proof safety & resource leak auditor.

### Constants, Enums & Types
- `MF_STYLE_STACK_MAX_DEPTH` (`16`)
- `MfStylePresetId` (Zig: `style.StylePresetId`): `MF_STYLE_LIQUID_GLASS` (`0`), `MF_STYLE_NEOBRUTALIST` (`1`), `MF_STYLE_CYBERPUNK_HUD` (`2`), `MF_STYLE_SWISS_MINIMAL` (`3`), `MF_STYLE_TACTILE_HARDWARE` (`4`), `MF_STYLE_HIGH_CONTRAST_AAA` (`5`), `MF_STYLE_PRESET_COUNT` (`6`)
- `MfMaterialStyle` (Zig: `style.MaterialStyle`): `MF_MATERIAL_FLAT` (`0`), `MF_MATERIAL_GLASS` (`1`), `MF_MATERIAL_BACKDROP_BLUR` (`2`), `MF_MATERIAL_BEVEL` (`3`), `MF_MATERIAL_ALUMINUM` (`4`)
- `MfSafetyFaultKind` (Zig: `style.SafetyFaultKind`): `MF_FAULT_NULL_GUARD` (`0`), `MF_FAULT_BOUNDS_GUARD` (`1`), `MF_FAULT_NAN_GUARD` (`2`), `MF_FAULT_UNBALANCED_SCOPE` (`3`), `MF_FAULT_STALE_HANDLE` (`4`)
- `MfThemeSpec` (Zig: `style.ThemeSpec`):
  - Semantic sRGB RGBA (`MfColor4`): `bg`, `surface`, `elevated`, `overlay`, `text_primary`, `text_secondary`, `text_muted`, `accent`, `accent2`, `success`, `warning`, `danger`, `border`, `shadow`
  - Geometry & elevation: `border_width`, `shadow_offset_x`, `shadow_offset_y`, `shadow_blur`
  - Corner radii: `radius_sm`, `radius_md`, `radius_lg`, `radius_pill`
  - Spacing scale: `space_xs`, `space_sm`, `space_md`, `space_lg`, `space_xl`
  - Surface & accessibility: `backdrop_blur`, `font_scale`, `contrast_ratio`, `material_style` (`MfMaterialStyle`), `preset_id` (`MfStylePresetId`), `hard_shadow`
- `MfStyleStack` (Zig: `style.StyleStack`): `items[MF_STYLE_STACK_MAX_DEPTH]`, `depth`, `overflow_count`, `underflow_count`
- `MfSafetyStats` (Zig: `style.SafetyStats`): `live_resources`, `peak_resources`, `unbalanced_scopes`, `null_guard_hits`, `bounds_guard_hits`, `nan_guard_hits`, `stale_handle_rejects`, `total_faults`

### Functions
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `MfThemeSpec mf_style_preset(uint32_t preset_id)` | `style.stylePreset` | Return built-in aesthetic preset (`MF_STYLE_LIQUID_GLASS` fallback if out of range) |
| `MfThemeSpec mf_style_lerp(const MfThemeSpec *a, const MfThemeSpec *b, float t)` | `style.styleLerp` | Perceptual Oklab color & smooth scalar interpolation between two themes |
| `float mf_style_contrast_ratio(MfColor4 fg, MfColor4 bg)` | `style.contrastRatio` | WCAG 2.1 relative luminance contrast ratio `[1.0, 21.0]` between two sRGB colors |
| `void mf_style_stack_init(MfStyleStack *stack, const MfThemeSpec *base_theme)` | `style.stackInit` | Initialize scoped style stack with optional base theme |
| `bool mf_style_stack_push(MfStyleStack *stack, const MfThemeSpec *theme)` | `style.stackPush` | Push theme override onto stack (`false` on overflow, increments `overflow_count`) |
| `bool mf_style_stack_pop(MfStyleStack *stack)` | `style.stackPop` | Pop top theme (`false` on underflow, increments `underflow_count`) |
| `MfThemeSpec mf_style_stack_current(const MfStyleStack *stack)` | `style.stackCurrent` | Read current active theme at top of stack |
| `uint32_t mf_style_stack_depth(const MfStyleStack *stack)` | `style.StyleStack.depth` | Current depth of the style stack |
| `void mf_safety_record_fault(uint32_t fault_kind)` | `style.safetyRecordFault` | Atomically increment fault counter for `MfSafetyFaultKind` and `total_faults` |
| `void mf_safety_track_resource(int64_t delta)` | `style.safetyTrackResource` | Atomically adjust `live_resources` (clamped at 0) and update `peak_resources` |
| `MfSafetyStats mf_safety_get_stats(void)` | `style.safetyGetStats` | Snapshot all global lock-free safety and leak counters |
| `void mf_safety_reset(void)` | `style.safetyReset` | Reset all global safety and leak counters to zero |

---

## 4. Production Multi-Bus Pro Audio DSP (`include/mf_audio.h` / `src/audio.zig`, `src/audio_codec.zig`, `src/mf_audio_mac.c`)

Lock-free 48kHz stereo CoreAudio engine with 32 polyphonic voices, 4 Karplus-Strong plucked strings, 2-Op FM, 3-Osc detuned supersaw pad, zero-alloc WAV 8/16/24/32/f32 codec + Hermite resampler, leak-proof generational SampleBank (Dekker RT guard), 4-bus mixing console with peak/RMS metering, Studio FX Rack (3-Band RBJ EQ, Ping-Pong Delay, Freeverb Reverb, Soft-Knee Compressor), and lock-free SPSC PCM streaming ring.

### Constants, Enums & Types
- Constants: `MF_AUDIO_SCOPE_LEN` (`256`), `MF_AUDIO_MAX_SAMPLES` (`32`), `MF_AUDIO_SAMPLE_POOL_FRAMES` (`48000 * 16`), `MF_AUDIO_STREAM_RING_FRAMES` (`32768`), `MF_AUDIO_BUS_COUNT` (`4`)
- `MfSfxPreset` (Zig: `audio.SfxPreset`): `MF_SFX_TACTILE`, `MF_SFX_CLICKY`, `MF_SFX_LINEAR`, `MF_SFX_UI_TICK`, `MF_SFX_TOGGLE_ON`, `MF_SFX_TOGGLE_OFF`, `MF_SFX_ERROR_THUD`, `MF_SFX_SUCCESS_CHIME`, `MF_SFX_SWOOSH`
- `MfWaveKind` (Zig: `audio.WaveKind`): `MF_WAVE_SINE`, `MF_WAVE_TRIANGLE`, `MF_WAVE_SAW`, `MF_WAVE_SQUARE`
- `MfAudioBus` (Zig: `audio.AudioBus`): `MF_AUDIO_BUS_MASTER` (`0`), `MF_AUDIO_BUS_MUSIC` (`1`), `MF_AUDIO_BUS_SFX` (`2`), `MF_AUDIO_BUS_VOICE` (`3`)
- `MfSampleHandle` (Zig: `audio.SampleHandle`): `uint32_t index; uint32_t gen;` (invalid handle is `{ 0, 0 }`)

### Lifecycle & Global Controls
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `bool mf_audio_init(void)` | — (macOS CoreAudio) | Start 48kHz CoreAudio `AudioUnit` with 256-frame low-latency hint (safe no-op if headless) |
| `void mf_audio_shutdown(void)` | — (macOS CoreAudio) | Stop and dispose `AudioUnit` |
| `float mf_audio_get_latency_ms(void)` | — | Query lock-free CoreAudio hardware + buffer slice latency in milliseconds |
| `void mf_audio_set_master_gain(float gain_0_to_1)` | — | Set atomic master output gain |
| `void mf_audio_set_muted(bool muted)` / `bool mf_audio_is_muted(void)` | — | Atomic mute toggle & query |

### Procedural SFX, MIDI Synth & Expressive Musical Instruments
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `void mf_audio_play(MfSfxPreset preset, float pitch_scale, float stereo_pan)` | `audio.play` | Trigger 1 of 9 procedural tactile/UI presets (`MF_AUDIO_BUS_SFX`, `pan` in `[-1, +1]`) |
| `void mf_audio_play_tone(float freq_start, float freq_end, float duration_sec, float gain, float stereo_pan, float delay_sec)` | — | Trigger custom swept sinusoidal tone |
| `float mf_audio_midi_to_hz(int midi_note)` | `audio.midiToHz` | Convert MIDI note `0..127` (`A4 = 69 -> 440.0 Hz`, safely clamped) |
| `void mf_audio_play_note(int midi_note, MfWaveKind wave, float attack_sec, float decay_sec, float sustain_level, float release_sec, float hold_sec, float gain, float stereo_pan, float cutoff_hz)` | `audio.playNote` | Trigger polyphonic PolyBLEP ADSR synth note with optional 2-pole Butterworth SVF lowpass (`cutoff_hz <= 0` bypasses; `MF_AUDIO_BUS_MUSIC`) |
| `void mf_audio_play_pluck(float midi_note, float damping, float brightness, float pan, float gain)` | `audio.playPluck` | Karplus-Strong physical plucked string (acoustic guitar / harp, up to 4 simultaneous strings, `MF_AUDIO_BUS_MUSIC`) |
| `void mf_audio_play_fm(float midi_note, float mod_ratio, float mod_index, float decay_s, float pan, float gain)` | `audio.playFm` | 2-Operator FM synthesizer (Rhodes electric piano, DX7 bells, synth bass, `MF_AUDIO_BUS_MUSIC`) |
| `void mf_audio_play_pad(float midi_note, float detune_cents, float cutoff_hz, float attack_s, float release_s, float pan, float gain)` | `audio.playPad` | 3-Oscillator detuned stereo supersaw pad with dual-channel Cytomic SVF lowpass (`MF_AUDIO_BUS_MUSIC`) |

### Generational SampleBank, WAV Codec & Demo Loop
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `MfSampleHandle mf_audio_sample_load_wav(const uint8_t *wav_bytes, size_t wav_len)` | `audio.sampleLoadWav` | Decode 8/16/24/32-bit PCM or 32-bit float WAV (mono/stereo) + 4-pt Hermite resample to 48kHz into SampleBank |
| `MfSampleHandle mf_audio_sample_load_pcm(const float *interleaved, uint32_t frames, uint32_t channels, uint32_t sample_rate)` | `audio.sampleLoadPcm` | Load raw interleaved f32 PCM into SampleBank with automatic Hermite resampling to 48kHz |
| `void mf_audio_sample_release(MfSampleHandle h)` | `audio.sampleRelease` | Dekker-guarded release invalidating handle immediately and safely reclaiming pool extent once RT readers drain |
| `bool mf_audio_sample_is_valid(MfSampleHandle h)` | `audio.sampleIsValid` | Lock-free check whether generational sample handle is currently live |
| `void mf_audio_sample_play(MfSampleHandle h, MfAudioBus bus, float gain, float pan, float rate, bool loop)` | `audio.samplePlay` | Play SampleBank asset on `bus` with 4-pt Hermite pitch/rate scaling and optional seamless looping |
| `bool mf_audio_sample_info(MfSampleHandle h, uint32_t *out_frames, uint32_t *out_channels)` | `audio.sampleInfo` | Query 48kHz frame count and channel count of a live sample handle |
| `bool mf_audio_generate_demo_wav(uint8_t *out_buf, size_t cap, size_t *out_len)` | `audio.codec.generateDemoWav` | Generate rich stereo 48kHz 16-bit drum + Cmaj9 loop WAV in memory (pass `out_buf == NULL` to query required size) |

*Native Zig WAV Codec (`audio.codec` / `src/audio_codec.zig`)*: `parseWavHeader`, `decodeWav`, `resampledFrameCount48k`, `resampleTo48k`, `decodeWavToPlanar48k`, `resampleInterleavedToPlanar48k`, `encodeWav16`, `generateDemoWav`.

### 4-Bus Mixing Console, Studio FX Rack, Streaming Ring & Scope
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `void mf_audio_bus_set(MfAudioBus bus, float gain, float pan, bool mute)` | `audio.setBus` | Lock-free bus mix control (`gain` clamped `[0, 2]`, `pan` clamped `[-1, +1]`) |
| `void mf_audio_bus_meter(MfAudioBus bus, float *out_peak_l, float *out_peak_r, float *out_rms_l, float *out_rms_r)` | `audio.getBusMeter` | Lock-free live stereo peak and RMS metering for any bus (any pointer nullable) |
| `void mf_audio_set_eq(float low_db, float mid_db, float high_db)` | `audio.setEq` | 3-Band RBJ Stereo EQ (120Hz low-shelf, 1kHz peaking, 6kHz high-shelf; clamped `[-12, +12]` dB; 0 CPU when flat) |
| `void mf_audio_set_delay(float delay_ms, float feedback, float wet)` | `audio.setDelay` | Stereo Ping-Pong Delay (`delay_ms` `[1, 500]`, `feedback` `[0, 0.85]`, `wet` `[0, 1]`; 0 CPU when `wet == 0`) |
| `void mf_audio_set_reverb(float room_size, float damping, float wet)` | `audio.setReverb` | Freeverb/Schroeder Stereo Reverb (4 damped combs + 2 allpass diffusers/ch; 0 CPU when `wet <= 0.0001`) |
| `void mf_audio_set_compressor(float threshold_db, float ratio, float attack_ms, float release_ms, float makeup_db)` | `audio.setCompressor` | Soft-Knee Dynamics Compressor / Limiter (linked envelope follower + `fastTanh` ceiling) |
| `uint32_t mf_audio_stream_push(const float *interleaved_stereo, uint32_t frames)` | `audio.streamPush` | Push interleaved stereo f32 frames into 32,768-frame lock-free SPSC stream ring; returns frames accepted |
| `uint32_t mf_audio_stream_queued_frames(void)` | `audio.streamQueuedFrames` | Query stereo frames currently buffered in the stream ring |
| `void mf_audio_stream_clear(void)` | `audio.streamClear` | Flush queued PCM stream ring frames |
| `void mf_audio_stream_set_bus(MfAudioBus bus)` | `audio.streamSetBus` | Route PCM stream ring output to `MF_AUDIO_BUS_MUSIC` (default) or `MF_AUDIO_BUS_VOICE` |
| `uint32_t mf_audio_read_scope(float *out_samples, uint32_t max_n, float *out_peak_l, float *out_peak_r)` | `audio.readScope` | Lock-free chronological mono waveform (`<= 256`) + stereo VU peaks (safe at 120Hz) |
| `uint32_t mf_audio_read_scope_stereo(float *out_l, float *out_r, uint32_t max_n, float *out_peak_l, float *out_peak_r)` | `audio.readScopeStereo` | Lock-free chronological stereo L/R waveform + stereo VU peaks |
| `void mf_audio_render_offline(float *out_l, float *out_r, uint32_t frames)` | `audio.renderOffline` | Deterministic headless DSP render for tests & offline synthesis |
| `void mf_audio_reset_voices(void)` | — | Silence active voices, plucks, and reset DSP state |

---

## 5. Zero-Allocation 2-Pass CSS Flexbox (`include/mf_flexbox.h` / `src/flexbox.zig`)

Strictly bounded, zero-malloc flat 2-pass CSS Flexbox constraint layout engine with intrinsic measurement callbacks, Retina pixel snapping, and deepest-node hit testing.

### Constants & Enums
- `MF_FLEX_MAX_NODES` (`2048`), `MF_FLEX_INVALID` (`0xFFFFFFFFu`), `MF_FLEX_AUTO` (`-1.0f`)
- `MfFlexDirection` (Zig: `flexbox.Direction`): `MF_FLEX_ROW` (`0`), `MF_FLEX_COLUMN` (`1`), `MF_FLEX_ROW_REVERSE` (`2`), `MF_FLEX_COLUMN_REVERSE` (`3`)
- `MfFlexWrap` (Zig: `flexbox.Wrap`): `MF_FLEX_NO_WRAP` (`0`), `MF_FLEX_WRAP` (`1`)
- `MfFlexJustify` (Zig: `flexbox.Justify`): `MF_FLEX_JUSTIFY_START` (`0`), `MF_FLEX_JUSTIFY_CENTER` (`1`), `MF_FLEX_JUSTIFY_END` (`2`), `MF_FLEX_JUSTIFY_SPACE_BETWEEN` (`3`), `MF_FLEX_JUSTIFY_SPACE_AROUND` (`4`), `MF_FLEX_JUSTIFY_SPACE_EVENLY` (`5`)
- `MfFlexAlign` (Zig: `flexbox.Align`): `MF_FLEX_ALIGN_STRETCH` (`0`), `MF_FLEX_ALIGN_START` (`1`), `MF_FLEX_ALIGN_CENTER` (`2`), `MF_FLEX_ALIGN_END` (`3`), `MF_FLEX_ALIGN_AUTO` (`4`)

### Types & Callbacks
- `typedef void (*MfFlexMeasureFn)(uint32_t node_id, float avail_w, float avail_h, void *ctx, float *out_w, float *out_h);` (`avail_w` / `avail_h < 0.0f` means unconstrained along that axis)
- `MfFlexStyle` (Zig: `flexbox.FlexStyle`): `direction`, `wrap`, `justify_content`, `align_items`, `align_self`, `width`, `height`, `min_w`, `min_h`, `max_w`, `max_h`, `flex_grow`, `flex_shrink`, `flex_basis`, `padding[4]` (`[top, right, bottom, left]`), `margin[4]`, `row_gap`, `col_gap`, `aspect_ratio`, `measure_fn`, `measure_ctx`, `user_id`
- `MfFlexTree` (Zig: `flexbox.FlexTree`): flat 2,048-node tree containing `styles`, `rects`, `intrinsic_w`/`intrinsic_h`, intrusive `u16` tree links, zero-alloc pass scratch arrays, `node_count`, `solve_epoch`, `last_visited_count`, and `backing_scale`

### Functions
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `MfFlexStyle mf_flex_style_default(void)` | `FlexStyle.default` | CSS-default style (`auto` width/height/basis, `flex_shrink=1`, `align_items=STRETCH`, `align_self=AUTO`) |
| `void mf_flex_init(MfFlexTree *tree)` | `FlexTree.init` | Zero-initialize a `MfFlexTree` |
| `void mf_flex_reset(MfFlexTree *tree)` | `FlexTree.reset` | $O(1)$ reset for a new layout pass (zero heap allocations) |
| `void mf_flex_set_backing_scale(MfFlexTree *tree, float backing_scale)` | `FlexTree.setBackingScale` | Configure default Retina pixel-snapping scale (`0` disables, `2.0` = 2x Retina) |
| `uint32_t mf_flex_add_node(MfFlexTree *tree, uint32_t parent_id, const MfFlexStyle *style)` | `FlexTree.addNode` | Add node under `parent_id` (`MF_FLEX_INVALID` for root/detached); returns `node_id` or `MF_FLEX_INVALID` |
| `bool mf_flex_set_style(MfFlexTree *tree, uint32_t node_id, const MfFlexStyle *style)` | `FlexTree.setStyle` | Update an existing node's style (`false` if out of range) |
| `bool mf_flex_append_child(MfFlexTree *tree, uint32_t parent_id, uint32_t child_id)` | `FlexTree.appendChild` | Attach detached `child_id` as last child of `parent_id` (cycle-guarded) |
| `void mf_flex_solve(MfFlexTree *tree, uint32_t root_id, float avail_w, float avail_h)` | `FlexTree.solve` | Run 2-pass Flexbox constraint solver rooted at `root_id` within `(avail_w, avail_h)` |
| `void mf_flex_solve_ex(MfFlexTree *tree, uint32_t root_id, float origin_x, float origin_y, float avail_w, float avail_h, float backing_scale)` | `FlexTree.solveEx` | Extended 2-pass solver with explicit root origin and per-solve Retina `backing_scale` override |
| `MfRect mf_flex_get_rect(const MfFlexTree *tree, uint32_t node_id)` | `FlexTree.getRect` | Query computed absolute rect for `node_id` (zero rect if invalid) |
| `uint32_t mf_flex_node_count(const MfFlexTree *tree)` | `FlexTree.node_count` | Number of allocated nodes in the tree |
| `uint32_t mf_flex_hit_test(const MfFlexTree *tree, uint32_t root_id, float x, float y)` | `FlexTree.hitTest` | Deepest-node hit test in last solved tree (`MF_FLEX_INVALID` on miss) |

---

## 6. Reactive Signal DAG & Chord Keymap (`include/mf_reactive.h` / `src/reactive.zig`)

### Part 1: Zero-Allocation Reactive Signal Graph (`MfSignalStore`)
- Constants & Types: `MF_SIGNAL_MAX` (`256`), `MF_SIGNAL_MAX_OBSERVERS` (`64`), `MF_SIGNAL_BYTES_CAP` (`64`), `MF_SIGNAL_BITSET_WORDS` (`4`), `MF_OBSERVER_INVALID` (`0xFFFFFFFFu`), `MF_SIGNAL_INVALID` (`{ 0xFFFFu, 0u }`), `MfSignalId`, `MfSignalKind` (`MF_SIG_NONE`..`MF_SIG_BYTES`), `MfSignalValue`, `MfSignalComputeFn`, `MfSignalObserverFn`, `MfSignalWakeFn`, `MfSignalObserver`, `MfSignalStore`.

| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `void mf_signal_store_init(MfSignalStore *store)` | `SignalStore.init` | Zero-initialize 256-slot reactive signal store |
| `void mf_signal_set_wake_cb(MfSignalStore *store, MfSignalWakeFn wake_cb, void *ctx)` | `SignalStore.setWakeCb` | Register immediate wake callback fired on mutation (0% idle event loops) |
| `MfSignalId mf_signal_create(MfSignalStore *store, MfSignalValue initial)` | `SignalStore.create` | Create signal with generic `MfSignalValue` |
| `MfSignalId mf_signal_create_{i64,u64,f32,f64,bool,bytes}(...)` | `SignalStore.create` | Typed constructors (`int64_t`, `uint64_t`, `float`, `double`, `bool`, up to 64B blob) |
| `MfSignalId mf_signal_create_computed(MfSignalStore *store, MfSignalComputeFn compute_fn, void *ctx)` | `SignalStore.createComputed` | Create derived signal evaluated topologically during `flush` |
| `bool mf_signal_destroy(MfSignalStore *store, MfSignalId id)` | `SignalStore.destroy` | Destroy signal, bump generation, clear dependency edges & observers |
| `bool mf_signal_is_valid(const MfSignalStore *store, MfSignalId id)` | `SignalStore.isValid` | Check whether generational handle is live |
| `bool mf_signal_set(MfSignalStore *store, MfSignalId id, MfSignalValue value)` / `mf_signal_set_{i64,u64,f32,f64,bool,bytes}` | `SignalStore.set` | Equality-checked setters (returns `true` if mutated & invokes `wake_cb`) |
| `bool mf_signal_get(const MfSignalStore *store, MfSignalId id, MfSignalValue *out_value)` / `mf_signal_get_{i64,u64,f32,f64,bool,bytes}` | `SignalStore.get` | Generic and typed getters with fallback |
| `uint64_t mf_signal_version(...)`, `bool mf_signal_is_dirty(...)`, `bool mf_signal_has_dirty(...)`, `uint64_t mf_signal_dirty_generation(...)`, `bool mf_signal_mark_dirty(...)` | `SignalStore.*` | Version tracking, dirty queries, and explicit invalidation |
| `bool mf_signal_add_dep(MfSignalStore *store, MfSignalId derived_id, MfSignalId source_id)` / `mf_signal_remove_dep` | `SignalStore.addDep` / `.removeDep` | Register/remove cycle-guarded DAG edge `source_id -> derived_id` |
| `uint32_t mf_signal_subscribe(...)` / `bool mf_signal_unsubscribe(...)` | `SignalStore.subscribe` / `.unsubscribe` | Manage up to 64 signal observers |
| `uint32_t mf_signal_flush(MfSignalStore *store)` | `SignalStore.flush` | Evaluate dirty derived signals topologically & fire observers; returns flushed count |

### Part 2: Context-Scoped Hierarchical Chord Keymap (`MfKeymap`)
- Constants & Types: `MF_KEYMAP_MAX_BINDINGS` (`256`), `MF_KEYMAP_CONTEXT_MAX` (`32`), `MF_KEYMAP_LABEL_MAX` (`64`), `MF_KEYMAP_DEFAULT_TIMEOUT_MS` (`1200u`), modifiers `MF_MOD_NONE` / `SHIFT` / `CTRL` / `ALT` / `CMD`, named keycodes `MF_KEY_NONE` .. `MF_KEY_F12`, `MfKeyStroke`, `MfKeyBinding`, `MfKeymapDispatchResult` (`MF_KEYMAP_NO_MATCH`, `MF_KEYMAP_MATCHED`, `MF_KEYMAP_PENDING_CHORD`), `MfKeymap`.

| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `void mf_keymap_init(MfKeymap *km)` / `void mf_keymap_set_timeout(MfKeymap *km, uint64_t timeout_ms)` | `Keymap.init` / `.setTimeout` | Initialize keymap and configure chord timeout (default 1200ms) |
| `bool mf_keymap_bind(...)` / `mf_keymap_bind_single(...)` / `mf_keymap_bind_chord(...)` | `Keymap.bind` | Register single-stroke or 2-stroke chord binding under dot-separated `context` |
| `uint32_t mf_keymap_unbind(MfKeymap *km, uint32_t action_id)` | `Keymap.unbind` | Remove all bindings matching `action_id`; returns count removed |
| `void mf_keymap_cancel_pending(MfKeymap *km)` / `bool mf_keymap_is_pending(const MfKeymap *km, uint64_t now_ms)` | `Keymap.cancelPending` / `.isPending` | Abort or query pending chord prefix |
| `MfKeymapDispatchResult mf_keymap_dispatch(MfKeymap *km, const char *active_context, MfKeyStroke stroke, uint64_t now_ms, uint32_t *out_action_id)` | `Keymap.dispatch` | Match stroke with timeout & context specificity (`specific > parent > "global"`) |
| `const MfKeyBinding *mf_keymap_find_binding(const MfKeymap *km, uint32_t action_id, const char *active_context)` | `Keymap.findBinding` | Lookup highest-specificity binding for `action_id` |
| `size_t mf_keymap_format_stroke(...)` / `size_t mf_keymap_format_chord(...)` | `reactive.formatStroke` / `.formatChord` | Format stroke or 2-stroke chord in macOS HIG UTF-8 order (`⌃ ⌥ ⇧ ⌘`) |

---

## 7. Gap-Buffer Text Engine & Syntax Highlighter (`include/mf_text_buffer.h` / `src/text_buffer.zig`)

Bounded 4 MiB Gap Buffer (`MF_TEXTBUF_DEFAULT_CAPACITY`), incremental + 16-byte NEON line-start index, grapheme-cluster-safe editing, 512-op / 64 KiB coalescing Undo/Redo ring, bracket matching, 128 diagnostic spans (`MF_TEXTBUF_MAX_DIAGNOSTICS`), and zero-alloc 5-language syntax highlighter (`MF_LANG_PLAIN`, `MF_LANG_ZIG`, `MF_LANG_C_OBJC`, `MF_LANG_JSON`, `MF_LANG_MARKDOWN`).

- **Lifecycle & Access**: `mf_textbuf_create`, `mf_textbuf_destroy`, `mf_textbuf_clear`, `mf_textbuf_set_text`, `mf_textbuf_len`, `mf_textbuf_capacity`, `mf_textbuf_copy_all`, `mf_textbuf_copy_range`, `mf_textbuf_state` (`MfTextBufferState`).
- **Incremental Line Index**: `mf_textbuf_line_count`, `mf_textbuf_line_range`, `mf_textbuf_byte_to_line_col`, `mf_textbuf_line_col_to_byte`, `mf_textbuf_copy_line`.
- **Editing, Selection, Navigation & Undo**: `mf_textbuf_cursor_byte`, `mf_textbuf_anchor_byte`, `mf_textbuf_preferred_col`, `mf_textbuf_has_selection`, `mf_textbuf_selection_range`, `mf_textbuf_set_cursor`, `mf_textbuf_insert`, `mf_textbuf_backspace`, `mf_textbuf_delete_forward`, `mf_textbuf_delete_selection`, `mf_textbuf_copy_selection`, `mf_textbuf_navigate` (`MfNavAction`), `mf_textbuf_undo`, `mf_textbuf_redo`, `mf_textbuf_can_undo`, `mf_textbuf_can_redo`, `mf_textbuf_break_undo_group`.
- **Brackets, Search & Diagnostics**: `mf_textbuf_match_bracket` (`MfBracketMatch`), `mf_textbuf_find`, `mf_textbuf_set_diagnostics`, `mf_textbuf_get_diagnostics`, `mf_textbuf_diagnostic_count`, `mf_textbuf_clear_diagnostics` (`MfDiagnostic`, `MfDiagSeverity`).
- **Zero-Alloc Syntax Highlighter**: `uint32_t mf_syntax_tokenize_line(MfSyntaxLang lang, const char *line_utf8, size_t line_len, bool in_block_comment, MfSyntaxToken *out_tokens, uint32_t max_tokens, bool *out_block_comment)` (`MfTokenKind`).

---

## 8. ARM64 NEON SIMD (`include/mf_simd.h` / `src/simd.zig`)

Zero-allocation, finite-safe (NaN/Inf guarded) 4-wide and 16-wide ARM64 NEON primitives (`MfColor4 { float r, g, b, a; }`).

| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `MfColor4 mf_color_srgb_to_linear(MfColor4 srgb)` / `mf_color_linear_to_srgb(MfColor4 lin)` | `simd.srgbToLinear` / `.linearToSrgb` | IEC 61966-2-1 sRGB ↔ linear RGBA |
| `MfColor4 mf_color_oklab_lerp(MfColor4 a, MfColor4 b, float t)` | `simd.oklabLerp` | Perceptually uniform Oklab interpolation between two sRGB colors |
| `void mf_simd_alpha_blend_batch(const MfColor4 *src, MfColor4 *dst, size_t count, bool premultiply_src)` | `simd.alphaBlendBatch` | 4-wide NEON Porter-Duff `SrcOver` batch alpha blend |
| `void mf_simd_premultiply_batch(MfColor4 *colors, size_t count)` | `simd.premultiplyBatch` | 4-wide NEON in-place RGB premultiplication |
| `size_t mf_simd_cull_rects(const MfRect *rects, size_t count, MfRect clip, uint8_t *out_visible)` | `simd.cullRects` | 4-wide NEON frustum/clip-rect culling; returns visible count |
| `int32_t mf_simd_hit_test_first(const MfRect *rects, size_t count, float px, float py)` | `simd.hitTestFirst` | 4-wide AABB hit test (topmost wins); returns index or `-1` |
| `bool mf_simd_minmax_f32(const float *data, size_t count, float *out_min, float *out_max)` | `simd.minmaxF32` | 4/8-wide NEON finite min/max reduction |
| `void mf_simd_ema_smooth(const float *input, float *output, size_t count, float alpha)` | `simd.emaSmooth` | Exponential moving average smoothing pass |
| `float mf_simd_dot4(const float a[4], const float b[4])` / `float mf_simd_dot_f32(const float *a, const float *b, size_t count)` | `simd.dot4` / `.dotF32` | 4-wide & arbitrary-length NEON dot product |
| `void mf_simd_lerp_batch(const float *a, const float *b, float *out, size_t count, float t)` | `simd.lerpBatch` | 4-wide NEON batch linear interpolation |
| `bool mf_simd_is_ascii(const uint8_t *ptr, size_t len)` | `simd.isAscii` | 16-byte `@Vector(16, u8)` NEON ASCII fast validation |

---

## 9. Telemetry, Memory Allocators, Concurrency, Animation & Layout

- **Telemetry (`include/mf_telemetry.h` / `src/telemetry.zig`)**: `mf_time_now_ns`, `MfFrameProfiler` (`mf_profiler_init`, `reset`, `begin_frame`, `end_frame`, `record_frame_ms`, `begin_span`, `end_span`, `stats`, `last_span_count`, `last_span`), and atomic `MfMemBudget` (`mf_mem_budget_init`, `track_alloc`, `track_free`, `record_bounds_fail`, `stats`).
- **Memory & Comptime Kit (`include/mf_memory.h` / `src/memory.zig`, `src/comptime_kit.zig`)**:
  - `MfFrameArena`: `mf_frame_arena_init`, `destroy`, `swap`, `alloc`, `mark`, `rewind`, `used`, `peak`.
  - Guard-Canaried `MfSlabPool`: `mf_slab_pool_create`, `destroy`, `alloc`, `get`, `free`, `verify`, `stats` (`MfSlabHandle`, `MfSlabStats`; Zig: `SlabPool(T, cap)`, `FixedPool(T, cap)`).
  - `MfStringInterner`: `mf_intern_create`, `destroy`, `str`, `get`, `count`, `reset`.
  - Comptime Kit: `mf_ease_fast`, `mf_spring_batch_step`, Zig `comptime_kit.contrastRatio` / `hexToRgba`.
- **Concurrency (`include/mf_concurrent.h` / `src/concurrent.zig`)**: `MfEventRing` (`mf_event_ring_create/destroy/push/pop/len`), Vyukov `MfMpscQueue` (`mf_mpsc_create/destroy/push/pop/len/capacity`), `MfJobPool` (`mf_jobpool_create/destroy/submit/wait_idle/worker_count`, `mf_job_pool_parallel_for`), and Zig `concurrent.TripleBuffer(T)`.
- **Animation & Scroll Physics (`include/mf_anim.h` / `src/anim.zig`)**: Presets (`mf_spring_snappy/smooth/bouncy/gentle/stiff`), `mf_spring_critical_step`, `mf_spring_step`, `mf_spring2d_step`, `mf_smooth_damp`, `mf_spring_settled`, `mf_spring2d_settled`, `MfScrollPhysics`, `MfScrollView` (`init`, `set_bounds`, `set_snap`, `wheel`, `drag_begin/move/end`, `scroll_to`, `step`, `is_active`), `mf_ease`, `mf_cubic_bezier`, `mf_catmull_rom`, `mf_stagger_progress`, `MfTimeline`, `MfShake`, `MfRipplePool`, `MfParticlePool`.
- **Rect Layout & Virtualization (`include/mf_layout.h` / `src/layout.zig`)**: `mf_rect_inset/pad/split_top/split_bottom/split_left/split_right/center/snap_pixel/fit_aspect/intersects/intersection`, `mf_layout_hstack/vstack/grid_cell/virtual_range/split_pane`, Zig `layout.UndoStack(T, cap)`.
- **UTF-8, Math, Accessibility & Platform (`mf_utf8.h`, `mf_math.h`, `mf_a11y.h`, `mf_platform.h`)**:
  - UTF-8/BiDi: `mf_cp_is_arabic/arabic_mark/rtl/combining/emoji`, `mf_utf8_analyze`, `mf_utf8_is_ascii`, `mf_utf8_prev_cluster`, `mf_utf8_next_cluster`, `mf_utf8_truncate_clusters`, `mf_utf8_bidi_isolate`.
  - Adaptive Math: `mf_arena_*`, `mf_kalman_*`, `mf_beta_*`, `mf_wls_fit`, `mf_ring_*`, `mf_utf8_to_utf32`, `mf_utf32_to_utf8`, `mf_fnv1a`.
  - Accessibility: `mf_a11y_*` (256-node tree), `mf_a11y_query_os_prefs`, `mf_a11y_announce`.
  - macOS Platform: `mf_clipboard_set/get`, `mf_haptic_perform`, `mf_cursor_set`, `mf_os_is_dark_mode`, `mf_file_write_atomic`, `mf_dialog_open_file/save_file`.

---

## 10. Metal GPU Context (`include/mf_metal.h` / `src/mf_metal.m`)

### Material Modes (`MfMaterialMode`)
| ID | Enum | Description |
|---|---|---|
| `0` | `MF_MAT_FLAT` | Crisp flat rounded rect with optional antialiased border |
| `1` | `MF_MAT_GRADIENT_V` | Vertical top-to-bottom linear gradient (`fill` → `secondary`) |
| `2` | `MF_MAT_GRADIENT_H` | Horizontal left-to-right linear gradient |
| `3` | `MF_MAT_BEVEL_KEY` | Sculpted concave bevel + top specular rim |
| `4` | `MF_MAT_ALUMINUM` | Anodized unibody aluminum sheen |
| `5` | `MF_MAT_GLASS` (alias `MF_SDF_FROSTED_GLASS`) | Frosted glass highlight + inner luminous rim |
| `6` | `MF_MAT_HALO_PULSE` | Breathing exponential spotlight halo |
| `7` | `MF_MAT_SHADOW` | Analytic soft Gaussian-like elevation drop shadow |
| `8` | `MF_MAT_RADIAL_RING` | GPU SDF circular progress arc (`extra.x` = progress `0..1`, `extra.y` = ring width) |
| `9` | `MF_MAT_SHIMMER` | Animated diagonal specular shimmer bar |
| `10` | `MF_MAT_AURORA` / `MF_SDF_AURORA` | 4-corner iridescent aurora mesh gradient + IGN micro-dither (`extra.x` = phase) |
| `11` | `MF_MAT_SPECTRUM_RING` / `MF_SDF_SPECTRUM_RING` | Concentric radial harmonic/sonar ring (`extra` = energy, phase, thickness, harmonics) |
| `12` | `MF_MAT_BLUEPRINT_GRID` / `MF_SDF_BLUEPRINT_GRID` | Analytic pixel-crisp CAD dot/crosshair/grid (`extra` = spacing, scrollX, scrollY, style) |
| `13` | `MF_MAT_BACKDROP_BLUR` / `MF_SDF_BACKDROP_BLUR` | Real-time half-res Dual-Kawase GPU backdrop blur (`extra.x` = blurStrength, `extra.y` = satBoost; 0.00ms when unused) |
| `14` | `MF_MAT_SQUIGGLE` / `MF_SDF_SQUIGGLE` | Analytical sine-wave diagnostic underline (`extra` = wavelength, amplitude, thickness, phase) |

### Types, Telemetry & Helpers
- `MF_MAX_CLIP_STACK` (`16`), `MF_MAX_POINTER_SAMPLES` (`64`), `MfFontKind` (`MF_FONT_SANS`, `MF_FONT_MONO`, `MF_FONT_ROUNDED`, `MF_FONT_ARABIC`), `MfTextAlign` (`MF_ALIGN_LEFT`, `MF_ALIGN_CENTER`, `MF_ALIGN_RIGHT`), `MfRectStyle`, `mf_rgba(hex, a)`, `mf_no_clip()`.
- **Coalesced Sub-Frame Force Touch Pointer Sample**:
  - `MfPointerSample` (`float x, y, pressure; uint8_t kind; /* 0=move, 1=down, 2=drag, 3=up */ uint8_t _pad[3];`).
- **v4.0 2D Vector Mesh Vertex**:
  - `MfVecVertex` (`simd_float2 pos; float edgeAA; float _pad; simd_float4 color;` — 32-byte aligned, ABI-identical to `MfCanvasVert`)
  - `static inline MfVecVertex mf_vec_vertex(simd_float2 pos, simd_float4 color, float edgeAA);`
- `MFMetalStats`:
  - Timing & geometry: `lastGpuMs`, `lastCpuEncodeMs`, `sdfCount`, `overlaySdfCount`, `lineCount`, `particleCount`, `textQuadCount`, `drawCalls`, `culledCount`
  - CoreText BGRA8 LRU cache: `textCacheHits`, `textCacheMisses`, `textCacheEvictions`, `textCacheUsed`, `textCacheCap`
  - Frame arena: `frameArenaUsed`, `frameArenaPeak`
  - 2048×2048 R8 Glyph Atlas: `atlasGlyphCount`, `atlasOccupancy`, `atlasHits`, `atlasMisses`, `atlasGlyphInstances`, `atlasDrawCalls`
  - **v4.0 2D Vector Mesh & Safety**: `vecVertices`, `vecTriangles`, `vecDrawCalls`, `unbalancedClipPops`
- C helper: `MFMetalStats mf_metal_get_stats(MFMetalContext *ctx);`
- Protocols & View:
  - `@protocol MFMetalSceneDelegate`: required `metalContext:updateAndDrawWithDt:time:`, plus optional `mouseDownAt:`, `mouseDownAt:pressure:`, `mouseDraggedAt:`, `mouseDraggedAt:pressure:`, `mouseUpAt:`, `mouseMovedAt:`, `scrollDeltaY:at:`, `keyDownWithEvent:`.
  - `@interface MFMetalView : MTKView` (`metalContext`, `a11yTree`; implements `acceptsFirstMouse:` → `YES` for immediate click-through on inactive windows).

### `MFMetalContext` Methods
- **Lifecycle & Coalesced Pointer Input**:
  - `- (instancetype)initWithView:(MFMetalView *)view;`, `- (void)wake;`
  - Properties: `delegate`, `view`, `device`, `viewportWidth`, `viewportHeight`, `backingScale`, `lastFrameMs`, `smoothedFps`, `clearColor`, `mousePos`, `mouseDown`, `lastPointerPressure`, `stats` (`MFMetalStats`).
  - `- (uint32_t)pointerSamples:(const MfPointerSample **)outSamples;` *(returns sub-frame pointer samples queued since previous frame, up to `MF_MAX_POINTER_SAMPLES`)*
- **Hardware Scissor & Rounded-Corner SDF Clipping Stack**:
  - `- (void)pushClipRect:(simd_float4)rect;` / `- (void)popClipRect;`
  - `- (void)pushRoundedClipRect:(simd_float4)rect radius:(float)radius;` / `- (void)popRoundedClipRect;`
  - `- (simd_float4)currentClipRect;` / `- (float)currentClipRadius;`
- **SDF, Dual-Kawase Backdrop Blur, Lines & Particle Primitives**:
  - `- (void)drawRect:(simd_float4)rect style:(MfRectStyle)style clip:(simd_float4)clip overlay:(BOOL)overlay;`
  - `- (void)drawRoundedRect:(simd_float4)rect fill:(simd_float4)fill border:(simd_float4)border radius:(float)rad borderWidth:(float)bw clip:(simd_float4)clip overlay:(BOOL)overlay;`
  - `- (void)drawElevatedCard:(simd_float4)rect fill:(simd_float4)fill border:(simd_float4)border radius:(float)rad elevation:(float)elev dark:(BOOL)dark clip:(simd_float4)clip overlay:(BOOL)overlay;`
  - `- (void)drawRadialRing:(simd_float4)rect progress:(float)progress01 ringWidth:(float)rw trackColor:(simd_float4)track fillColor:(simd_float4)fill clip:(simd_float4)clip overlay:(BOOL)overlay;`
  - `- (void)drawBackdropBlurRect:(simd_float4)rect radius:(float)radius tint:(simd_float4)tint blurStrength:(float)blurStrength;`
  - `- (void)drawLineFrom:(simd_float2)p0 to:(simd_float2)p1 color:(simd_float4)color thickness:(float)thick dashed:(float)dashPeriod flowSpeed:(float)flowSpeed overlay:(BOOL)overlay;`
  - `- (void)drawQuadBezierP0:(simd_float2)p0 p1:(simd_float2)p1 p2:(simd_float2)p2 color:(simd_float4)color thickness:(float)thick segments:(int)segs dashed:(float)dashPeriod flowSpeed:(float)flowSpeed overlay:(BOOL)overlay;`
  - `- (void)drawRipplePool:(const MfRipplePool *)pool overlay:(BOOL)overlay;`
  - `- (void)drawParticlePool:(const MfParticlePool *)pool overlay:(BOOL)overlay;`
- **v4.0 Single-Draw-Call 2D Vector Triangle Mesh Pipeline**:
  - `- (void)drawTriangles:(const MfVecVertex *)verts vertexCount:(uint32_t)vcount indices:(const uint32_t *)indices indexCount:(uint32_t)icount;`
  - `- (void)drawOverlayTriangles:(const MfVecVertex *)verts vertexCount:(uint32_t)vcount indices:(const uint32_t *)indices indexCount:(uint32_t)icount;`
  - `- (void)drawConvexPolygon:(const simd_float2 *)pts count:(uint32_t)count color:(simd_float4)color;`
  - `- (void)drawSmoothPolyline:(const simd_float2 *)pts count:(uint32_t)count thickness:(float)thickness color:(simd_float4)color closed:(BOOL)closed;`
- **Hybrid Instanced Glyph Atlas + Retina CoreText LRU Text Engine**:
  - `- (float)measureTextWidth:(const char *)utf8 font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold;`
  - `- (void)drawText:(const char *)utf8 x:(float)x y:(float)y align:(MfTextAlign)align font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold color:(simd_float4)color alpha:(float)alpha clip:(simd_float4)clip overlay:(BOOL)overlay;`
  - `- (void)drawTextClipped:(const char *)utf8 x:(float)x y:(float)y maxWidth:(float)maxW font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold color:(simd_float4)color alpha:(float)alpha overlay:(BOOL)overlay;`
- **Visual Regression Testing**:
  - `- (BOOL)renderSnapshotToPng:(NSString *)pngPath width:(int)ptW height:(int)ptH dt:(float)dt time:(double)nowSec;`

---

## 11. Immediate-Mode Native UI Kit (`include/mf_ui.h` / `src/mf_ui.m`)

### Constants, Structs & C Helpers
- Capacity constants: `MF_UI_MAX_WIDGET_STATES` (`512`), `MF_UI_WIDGET_HASH_SIZE` (`1024`), `MF_UI_MAX_SCROLL_STATES` (`32`), `MF_UI_MAX_TOASTS` (`4`).
- Theme, color & fuzzy match: `MfTheme`, `mf_theme_light(accent_hex)`, `mf_theme_dark(accent_hex)`, `mf_ui_color_mix(a, b, t)`, `mf_ui_fuzzy_match(query, candidate)`, `MfButtonVariant` (`MF_BTN_PRIMARY`, `MF_BTN_SECONDARY`, `MF_BTN_GHOST`, `MF_BTN_DANGER`, `MF_BTN_PILL`).
- Widget state types: `MfWidgetAnimState`, `MfToast`, `MfTextInputState`, `MfScrollAreaInfo`, `MfVirtualListInfo`, `MfVirtualRowResult`, `mf_virtual_list_row_rect`, `MfCommandItem`, `MfCommandPaletteState`, `MfKeymapMatch`, `MfCodeEditorConfig`, `MfCodeEditorResult`, `mf_code_editor_config_default`, `MfFlexTextMeasureCtx`, `mf_ui_flex_measure_text`.
- **v4.0 Any-Style, Chart, Node-Graph & Drawing Canvas Types**:
  - `MfBoxStyle` (`fill`, `secondary`, `border`, `shadow_color`, `border_width`, `radius`, `shadow_offset_x`, `shadow_offset_y`, `shadow_blur`, `backdrop_blur`, `material`, `hard_shadow`, `gradient_v`, `gradient_h`)
  - `MfBoxStyle mf_box_style_from_theme(const MfThemeSpec *spec);`
  - `MfLineChartSeries` (`name`, `values`, `count`, `color`, `fill_area`)
  - `typedef MfOhlcBar MfOhlcCandle;`
  - `MfDonutItem` (`label`, `value`, `color`)
  - `MfNodeGraphResult` (`selected_node`, `hovered_node`, `edge_created`, `cycle_rejected`)
  - `MfCanvasWidgetResult` (`hovered`, `drawing`, `stroke_committed`, `visible_verts`, `visible_tris`, `culled_strokes`, `cursor_world_x`, `cursor_world_y`)

### `MFUICtx` Properties, Lifecycle & Input Routing
- Properties: `gfx`, `theme`, `overlayMode`, `soundEnabled`, `hapticsEnabled`, `reducedMotion`, `highContrast`, `fontScale`, `needsAnimation` (readonly), `a11yTree` (readonly), `flexTree` (readonly), `scrollDeltaX` (readonly), `scrollDeltaY` (readonly).
- `- (instancetype)initWithMetalContext:(MFMetalContext *)gfx;`
- `- (void)beginFrameWithDt:(float)dt;` / `- (void)endFrame;` *(automatically unwinds any unclosed scroll, overlay, drawer, modal, command palette, or style scopes, and clears per-frame coalesced pointer samples)*
- `- (void)syncOsAccessibilityPrefs;` / `- (void)announce:(const char *)utf8;`
- `- (void)onMouseDownAt:(NSPoint)pt;` / `- (void)onMouseDownAt:(NSPoint)pt pressure:(float)pressure;`
- `- (void)onMouseDraggedAt:(NSPoint)pt;` / `- (void)onMouseDraggedAt:(NSPoint)pt pressure:(float)pressure;`
- `- (void)onMouseUpAt:(NSPoint)pt;` / `- (void)onMouseMovedAt:(NSPoint)pt;`
- `- (void)onScrollDeltaY:(CGFloat)deltaY at:(NSPoint)pt;` / `- (void)onScrollDeltaX:(CGFloat)deltaX deltaY:(CGFloat)deltaY at:(NSPoint)pt;`
- `- (void)onKeyDown:(NSEvent *)event;`
- `- (uint32_t)pointerSamples:(const MfPointerSample **)outSamples;` *(per-frame coalesced sub-frame pointer samples, cleared at `endFrame`)*

### v4.0 Any-Style Design Tokens, Safety Auditor, GPU SVG & Charts / FFT / Node-Graph
- **Universal Any-Style Design Token & Scoped Styling API**:
  - `- (void)applyStylePreset:(MfStylePresetId)preset;`
  - `- (void)applyThemeSpec:(MfThemeSpec)spec;`
  - `- (void)pushStyle:(MfThemeSpec)spec;`
  - `- (void)popStyle;`
  - `- (MfThemeSpec)currentStyle;`
  - `- (void)styledBox:(simd_float4)rect spec:(const MfBoxStyle *)box;`
- **Crash-Proof Safety & Resource Leak Auditor Badge**:
  - `- (void)safetyBadge:(simd_float4)rect;`
- **Zero-Alloc GPU Vector & SVG Widgets (Scratch Tessellation → `drawTriangles:`)**:
  - `- (void)svgIcon:(MfIconId)icon rect:(simd_float4)rect color:(simd_float4)color strokeWidth:(float)strokeW;`
  - `- (void)svgPath:(const char *)pathD viewBox:(simd_float4)vb rect:(simd_float4)rect fill:(simd_float4)fill stroke:(simd_float4)stroke strokeWidth:(float)strokeW;`
  - `- (void)svgDoc:(const MfSvgDoc *)doc rect:(simd_float4)rect;`
- **High-Performance Data Visualization, Live Audio FFT & Interactive DAG Node-Graph**:
  - `- (void)lineChart:(const char *)wid rect:(simd_float4)rect title:(const char *)title series:(const MfLineChartSeries *)series seriesCount:(int)seriesCount;`
  - `- (void)candlestickChart:(const char *)wid rect:(simd_float4)rect title:(const char *)title candles:(const MfOhlcCandle *)candles count:(uint32_t)count;`
  - `- (void)donutChart:(const char *)wid rect:(simd_float4)rect title:(const char *)title items:(const MfDonutItem *)items count:(int)count innerRatio:(float)innerRatio;`
  - `- (void)spectrumAnalyzer:(const char *)wid rect:(simd_float4)rect title:(const char *)title colorLow:(simd_float4)colorLow colorHigh:(simd_float4)colorHigh;`
  - `- (MfNodeGraphResult)nodeGraph:(const char *)wid rect:(simd_float4)rect graph:(MfNodeGraph *)graph;`
- **Interactive Native GPU Drawing Canvas (Infinite Zoom, Coalesced Input, 1-Draw-Call AA Mesh)**:
  - `- (MfCanvasWidgetResult)drawingCanvas:(const char *)wid rect:(simd_float4)rect canvas:(MfCanvas *)canvas brush:(const MfCanvasBrush *)brush showGrid:(BOOL)showGrid;`

### Core Controls, Data Display, Code Editor, Flexbox, Virtualization & Overlays
- **Interactive Controls**: `button:rect:variant:`, `toggle:id:rect:value:`, `slider:id:rect:value:min:max:format:`, `segmentedControl:rect:labels:count:selected:`, `accordionHeader:id:rect:expanded:animProgress:`, `dropdownButton:id:rect:items:selectedIndex:inView:`, `textInput:id:rect:state:`.
- **Data Display & Telemetry**: `badge:x:y:colorHex:`, `progressBar:progress:shimmer:color:`, `radialProgress:progress:label:color:`, `sparkline:values:count:color:fillArea:`, `barChart:values:labels:count:color:`, `oscilloscope:title:color:`, `perfHud:profiler:stats:`.
- **Native 120Hz GPU Code Editor**:
  - `- (MfCodeEditorResult)codeEditor:(const char *)wid rect:(simd_float4)rect buffer:(MfTextBuffer *)buffer config:(const MfCodeEditorConfig *)config scroll:(MfScrollView *)scroll;`
  - `- (MfCodeEditorResult)codeEditor:(const char *)wid rect:(simd_float4)rect buffer:(MfTextBuffer *)buffer lang:(MfSyntaxLang)lang scroll:(MfScrollView *)scroll focused:(BOOL *)focused;`
- **Declarative 2-Pass Flexbox**: `flexReset`, `flexAddNode:parent:`, `flexSolveRoot:width:height:`, `flexSolveRoot:origin:width:height:`, `flexRectForNode:`.
- **Chord Keymap Dispatch**: `dispatchKeymap:context:outAction:`, `chordIndicator:`, `chordIndicator:at:`.
- **ScrollArea & O(1) VirtualList**: `beginScrollArea:rect:contentSize:state:`, `beginScrollArea:rect:cornerRadius:contentSize:state:`, `endScrollArea`, `beginVirtualList:rect:rowHeight:totalCount:overscan:state:`, `virtualListRow:index:selected:label:`, `endVirtualList`.
- **SplitPane, Command Palette & Overlays**: `splitDivider:outer:ratio:minA:minB:thickness:horizontal:`, `beginCommandPalette:open:state:items:count:outExecutedIndex:` / `endCommandPalette`, `card:title:elevation:`, `beginDrawer:open:width:fromRight:` / `endDrawer`, `beginModal:open:size:title:outRect:` / `endModal`, `pushToast:accentHex:duration:` / `drawToasts`, `setTooltip:forRect:` / `drawActiveTooltip`.
