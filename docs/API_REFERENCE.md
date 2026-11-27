# MetalForge v6.0.0 API Reference

Include the umbrella header `#include <metalforge.h>` (which includes all 25 C headers — including the Unified DOM API in `mf_dom.h` + `mf_dom_tools.h` + pure-C11 app runner `mf_dom_app.h` — or `#import <metalforge.h>` in Objective-C to also include `mf_metal.h`, `mf_ui.h`, `mf_css_metal.h`, and `mf_dom_metal.h`, for 30 installed headers total), or import the native Zig module `const mf = @import("metalforge");`. Every public symbol below has 100% parity with `include/*.h` and `src/*.zig`. For practical tutorials and cookbooks built purely with `mf_dom_*`, `<mf-*>`, `mf_dom_app_run`, and `MFDomHost`, see [DOM API Developer Guide](DOM_API_GUIDE.md).

---

## 0. Production Version & Binary ABI Contract (`include/mf_version.h` / `src/memory.zig`)

Compile-time version macros and runtime-exported binary ABI contract for verifying header-vs-library compatibility (`libmetalforge.a` / `pkg-config`).

### Constants & Macros
- `MF_VERSION_MAJOR` (`6`), `MF_VERSION_MINOR` (`0`), `MF_VERSION_PATCH` (`0`)
- `MF_VERSION_STRING` (`"6.0.0"`), `MF_ABI_VERSION` (`60000u`)
- Umbrella aliases in `include/metalforge.h`: `METALFORGE_VERSION_MAJOR`, `METALFORGE_VERSION_MINOR`, `METALFORGE_VERSION_PATCH`
- Zig constants (`src/memory.zig`): `memory.VERSION_MAJOR`, `memory.VERSION_MINOR`, `memory.VERSION_PATCH`, `memory.VERSION_STRING`, `memory.ABI_VERSION`

### Functions
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `const char *mf_version_string(void)` | `memory.VERSION_STRING` | Return NUL-terminated runtime library semantic version string (`"6.0.0"`) |
| `uint32_t mf_abi_version(void)` | `memory.ABI_VERSION` | Return runtime library ABI integer (`60000u`) |
| `static inline bool mf_abi_is_compatible(void)` | — (C inline) | Return `true` iff `mf_abi_version() == MF_ABI_VERSION` |

---

## 1. Perceptual OKLCH Color Engine (`include/mf_oklch.h` / `src/oklch.zig`)

Zero-heap, NaN/Inf/NULL-proof Björn Ottosson OKLCH color conversions, Halley-Newton constant-`L`/`H` sRGB gamut clipping, APCA-W3 (0.0.98G-4g) & WCAG 2.1 contrast solvers, 11-step perceptual tonal ramps, and harmonious UI palette generation.

### Enums & Types
- `MfOklch` (Zig: `oklch.Oklch`): `float l` (perceptual lightness `[0.0, 1.0]`), `float c` (chroma `>= 0.0`), `float h` (hue angle in degrees `[0.0, 360.0)`), `float a` (alpha `[0.0, 1.0]`).
- `MfHueInterp` (Zig: `oklch.HueInterp`): `MF_HUE_SHORTEST` (`0`), `MF_HUE_LONGEST` (`1`), `MF_HUE_INCREASING` (`2`), `MF_HUE_DECREASING` (`3`).
- `MfOklchPalette` (Zig: `oklch.OklchPalette`) — 15 semantic `MfColor4` tokens: `bg`, `surface`, `elevated`, `overlay`, `border`, `ink_primary`, `ink_secondary`, `ink_muted`, `accent`, `accent_hover`, `accent_secondary`, `accent_tertiary`, `success`, `warning`, `danger`.

### Functions
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `MfOklch mf_oklch_gamut_clip(MfOklch oklch)` | `oklch.gamutClip` | Analytic + Halley-Newton sRGB gamut intersection strictly preserving lightness `L` and hue `H` while clamping chroma `C` onto the exact sRGB boundary |
| `MfColor4 mf_oklch_to_linear_srgb(MfOklch oklch)` | `oklch.oklchToLinearSrgb` | Convert OKLCH to gamut-clipped linear sRGB `MfColor4` |
| `MfColor4 mf_oklch_to_srgb(MfOklch oklch)` | `oklch.oklchToSrgb` | Convert OKLCH to gamut-clipped gamma-encoded sRGB `MfColor4` |
| `MfOklch mf_srgb_to_oklch(MfColor4 srgb)` | `oklch.srgbToOklch` | Exact Björn Ottosson sRGB → OKLCH conversion |
| `MfOklch mf_oklch_lerp(MfOklch a, MfOklch b, float t, MfHueInterp mode)` | `oklch.oklchLerp` | Perceptual OKLCH hue interpolation with powerless achromatic hue handling |
| `MfColor4 mf_color_oklch_lerp(MfColor4 a, MfColor4 b, float t)` | `oklch.colorLerp` | Convenience sRGB → OKLCH shortest-arc lerp → gamut-clipped sRGB |
| `float mf_oklch_contrast_wcag(MfColor4 fg, MfColor4 bg)` | `oklch.contrastWcag` | Exact WCAG 2.1 relative luminance contrast ratio in `[1.0, 21.0]` |
| `static inline bool mf_oklch_meets_aa(MfColor4 fg, MfColor4 bg)` | — (C inline) | Return `true` iff WCAG 2.1 contrast ratio `>= 4.5f` (AA normal text) |
| `static inline bool mf_oklch_meets_aaa(MfColor4 fg, MfColor4 bg)` | — (C inline) | Return `true` iff WCAG 2.1 contrast ratio `>= 7.0f` (AAA normal text) |
| `float mf_oklch_contrast_apca(MfColor4 text, MfColor4 bg)` | `oklch.contrastApca` | Exact APCA-W3 (`0.0.98G-4g`) perceptual contrast `Lc` in `[-108, +106]` (`+` dark-on-light, `-` light-on-dark) |
| `MfOklch mf_oklch_ensure_contrast(MfOklch fg, MfColor4 bg, float min_wcag_ratio)` | `oklch.ensureContrast` | Binary-search lightness `L` along the OKLCH axis to guarantee WCAG contrast `>= min_wcag_ratio` against `bg` while preserving hue & chroma |
| `void mf_oklch_tonal_ramp(float hue_deg, float chroma, MfColor4 out_11[11])` | `oklch.tonalRamp` | Generate perceptually uniform 11-step tonal ramp (`50, 100..900, 950`) from lightest (`[0]`) to darkest (`[10]`); safe on `NULL` |
| `MfOklchPalette mf_oklch_palette_from_seed(float hue_deg, float chroma, bool dark)` | `oklch.paletteFromSeed` | Generate a complete WCAG AA/AAA-verified 15-token harmonious UI palette from a single OKLCH seed hue & chroma for dark or light mode |

---

## 2. Computational Geometry, 2D BVH, One-Euro Filter & XPBD Physics (`include/mf_geom.h` / `src/geom_physics.zig`)

Strictly zero per-frame heap allocations, bounded memory, NaN/Inf/NULL-proof computational geometry, flat spatial indexing, adaptive pointer filtering, and 2D elastic physics.

### Constants & Types
- Capacity constants: `MF_BVH_MAX_ITEMS` (`1024`), `MF_BVH_MAX_NODES` (`2048`), `MF_XPBD_MAX_BODIES` (`128`), `MF_XPBD_MAX_CONSTRAINTS` (`256`)
- Geometry: `MfVec2` (Zig: `geom_physics.Vec2`): `float x; float y;`
- Flat 2D BVH:
  - `MfBvhNode` (Zig: `geom_physics.BvhNode`, 24 bytes): `min_x`, `min_y`, `max_x`, `max_y`, `right_or_first`, `count` (`count > 0` ⇒ leaf covering `items[right_or_first .. right_or_first + count)`; `count == 0` ⇒ internal node with left child `this_idx + 1` and right child `right_or_first`)
  - `MfBvhItem` (Zig: `geom_physics.BvhItem`): `min_x`, `min_y`, `max_x`, `max_y`, `id`
  - `MfBvh2D` (Zig: `geom_physics.Bvh2D`): `nodes[MF_BVH_MAX_NODES]`, `items[MF_BVH_MAX_ITEMS]`, `node_count`, `item_count`
- Adaptive Filter:
  - `MfOneEuroFilter` (Zig: `geom_physics.OneEuroFilter`): `min_cutoff`, `beta`, `d_cutoff`, `x_prev`, `dx_prev`, `initialized`
- XPBD 2D Physics:
  - `MfXpbdParticle` (Zig: `geom_physics.XpbdParticle`): `x`, `y`, `prev_x`, `prev_y`, `vx`, `vy`, `inv_mass`, `radius`, `pinned`
  - `MfXpbdDistConstraint` (Zig: `geom_physics.XpbdDistConstraint`): `a`, `b`, `rest_len`, `compliance`, `lambda`
  - `MfXpbdWorld` (Zig: `geom_physics.XpbdWorld`): `particles[MF_XPBD_MAX_BODIES]`, `constraints[MF_XPBD_MAX_CONSTRAINTS]`, `particle_count`, `constraint_count`, `gravity_x`, `gravity_y`, `damping`, `bounds` (`MfRect`), `restitution`, `has_bounds`

### Robust 2D Computational Geometry & Analytic SDFs
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `double mf_geom_orient2d(double ax, double ay, double bx, double by, double cx, double cy)` | `geom_physics.orient2d` | Exact-sign Shewchuk adaptive `f64` orientation predicate (`>0` CCW, `<0` CW, `0` collinear/non-finite) |
| `bool mf_geom_point_in_poly(float px, float py, const MfVec2 *pts, uint32_t count)` | `geom_physics.pointInPoly` | Exact non-zero winding-number point-in-polygon test (inclusive of boundary edges) |
| `uint32_t mf_geom_convex_hull(const MfVec2 *in_pts, uint32_t count, MfVec2 *out_hull, uint32_t max_out)` | `geom_physics.convexHull` | Andrew's Monotone Chain $O(N \log N)$ strictly convex CCW hull (zero heap, supports in-place aliasing `in_pts == out_hull`); returns vertices written |
| `uint32_t mf_geom_simplify_rdp(const MfVec2 *in_pts, uint32_t count, float epsilon, MfVec2 *out_pts, uint32_t max_out)` | `geom_physics.simplifyRdp` | Iterative stack-based Ramer-Douglas-Peucker simplification (zero recursion, zero heap, in-place safe); returns vertices written |
| `float mf_sdf_rounded_box(float px, float py, float half_w, float half_h, float radius)` | `geom_physics.sdfRoundedBox` | Exact analytic 2D rounded-box signed distance field |
| `float mf_sdf_segment(float px, float py, float ax, float ay, float bx, float by)` | `geom_physics.sdfSegment` | Exact analytic 2D line-segment distance field |
| `float mf_sdf_smin(float a, float b, float k)` | `geom_physics.sdfSmin` | Inigo Quilez polynomial smooth-minimum SDF blending |

### Flat 2D BVH, One-Euro Filter & XPBD Solver
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `void mf_bvh_build(MfBvh2D *bvh, const MfRect *item_bounds, const uint32_t *item_ids, uint32_t count)` | `Bvh2D.build` | Build balanced median-split 2D BVH in-place with zero heap allocations (`item_ids == NULL` assigns `0..count-1`) |
| `uint32_t mf_bvh_query_rect(const MfBvh2D *bvh, MfRect query_rect, uint32_t *out_ids, uint32_t max_out)` | `Bvh2D.queryRect` | $O(\log N)$ spatial rect intersection query; returns hit count written to `out_ids` |
| `bool mf_bvh_raycast(const MfBvh2D *bvh, float ox, float oy, float dx, float dy, float max_t, uint32_t *out_hit_id, float *out_t)` | `Bvh2D.raycast` | $O(\log N)$ front-to-back slab raycast in `[0, max_t]`; writes nearest `out_hit_id` and `out_t` on hit |
| `void mf_one_euro_init(MfOneEuroFilter *f, float min_cutoff, float beta, float d_cutoff)` | `OneEuroFilter.init` | Initialize Casiez et al. (2012) One-Euro adaptive low-pass filter |
| `float mf_one_euro_step(MfOneEuroFilter *f, float x, float dt)` | `OneEuroFilter.step` | Filter input sample `x` over timestep `dt` with velocity-adaptive cutoff |
| `void mf_xpbd_init(MfXpbdWorld *world, float gravity_x, float gravity_y, float damping)` | `XpbdWorld.init` | Initialize bounded 2D XPBD physics world |
| `int32_t mf_xpbd_add_particle(MfXpbdWorld *world, float x, float y, float mass, float radius)` | `XpbdWorld.addParticle` | Add particle (`mass <= 0` ⇒ static/infinite mass); returns particle index or `-1` |
| `int32_t mf_xpbd_add_distance_constraint(MfXpbdWorld *world, uint32_t a, uint32_t b, float rest_len, float compliance)` | `XpbdWorld.addDistanceConstraint` | Connect particles `a` and `b` with compliant distance constraint; returns constraint index or `-1` |
| `void mf_xpbd_set_bounds(MfXpbdWorld *world, MfRect bounds, float restitution)` | `XpbdWorld.setBounds` | Configure AABB containment bounds and bounce restitution |
| `void mf_xpbd_pin(MfXpbdWorld *world, uint32_t idx, bool pinned, float x, float y)` | `XpbdWorld.pin` | Pin or unpin particle `idx` at `(x, y)` |
| `void mf_xpbd_impulse(MfXpbdWorld *world, uint32_t idx, float ix, float iy)` | `XpbdWorld.impulse` | Apply linear impulse `(ix, iy)` to unpinned particle `idx` |
| `void mf_xpbd_step(MfXpbdWorld *world, float dt, uint32_t substeps)` | `XpbdWorld.step` | Advance XPBD simulation by `dt` using `substeps` constraint solver iterations |

---

## 3. Zero-Alloc SVG Vector Engine (`include/mf_svg.h` / `src/svg.zig`)

Full SVG path `d` parser, bounded XML `<svg>` document loader, adaptive Bezier/arc flattener, concave ear-clipping triangulator, antialiased stroke tessellator, and 32 built-in 24×24 UI icons. Zero heap allocations; crash-proof against malformed/fuzz/NaN/NULL input.

### Constants, Enums & Types
- Capacity constants: `MF_SVG_MAX_SHAPES` (`64`), `MF_SVG_PATH_BUF_CAP` (`8192`)
- `MfSvgShapeKind` (Zig: `svg.ShapeKind`): `MF_SVG_SHAPE_PATH` (`0`), `MF_SVG_SHAPE_RECT` (`1`), `MF_SVG_SHAPE_CIRCLE` (`2`), `MF_SVG_SHAPE_ELLIPSE` (`3`), `MF_SVG_SHAPE_LINE` (`4`), `MF_SVG_SHAPE_POLYLINE` (`5`), `MF_SVG_SHAPE_POLYGON` (`6`)
- `MfSvgLineJoin` (Zig: `svg.LineJoin`): `MF_SVG_JOIN_MITER` (`0`), `MF_SVG_JOIN_BEVEL` (`1`), `MF_SVG_JOIN_ROUND` (`2`)
- `MfSvgLineCap` (Zig: `svg.LineCap`): `MF_SVG_CAP_BUTT` (`0`), `MF_SVG_CAP_ROUND` (`1`), `MF_SVG_CAP_SQUARE` (`2`)
- `MfIconId` (Zig: `svg.IconId`, `MF_ICON_COUNT = 32`):
  - `MF_ICON_PLAY` (`0`), `MF_ICON_PAUSE` (`1`), `MF_ICON_STOP` (`2`), `MF_ICON_SEARCH` (`3`), `MF_ICON_SETTINGS` (`4`), `MF_ICON_FOLDER` (`5`), `MF_ICON_FILE` (`6`), `MF_ICON_TERMINAL` (`7`), `MF_ICON_CODE` (`8`), `MF_ICON_CHART` (`9`), `MF_ICON_WAVEFORM` (`10`), `MF_ICON_VOLUME` (`11`), `MF_ICON_MUTE` (`12`), `MF_ICON_LOCK` (`13`), `MF_ICON_CHECK` (`14`), `MF_ICON_ALERT` (`15`), `MF_ICON_CLOSE` (`16`), `MF_ICON_PLUS` (`17`), `MF_ICON_MINUS` (`18`), `MF_ICON_CHEVRON_RIGHT` (`19`), `MF_ICON_CHEVRON_DOWN` (`20`), `MF_ICON_STAR` (`21`), `MF_ICON_HEART` (`22`), `MF_ICON_BOLT` (`23`), `MF_ICON_LAYERS` (`24`), `MF_ICON_SLIDERS` (`25`), `MF_ICON_DOWNLOAD` (`26`), `MF_ICON_UPLOAD` (`27`), `MF_ICON_SUN` (`28`), `MF_ICON_MOON` (`29`), `MF_ICON_GRAPH` (`30`), `MF_ICON_SPARKLES` (`31`)
- Types: `MfSvgPoint`, `MfSvgSubpath`, `MfSvgPathResult`, `MfSvgShape` (compacted 72 B), `MfSvgDoc` (compacted 12,836 B), `MfSvgStrokeVertex`, `MfSvgStrokeResult`.

### Functions
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `MfSvgPathResult mf_svg_parse_path(const char *d, size_t d_len, float tolerance, MfSvgPoint *out_verts, uint32_t max_verts, MfSvgSubpath *out_subpaths, uint32_t max_subpaths)` | `svg.parsePath` | Parse SVG path `d` (`M/m, L/l, H/h, V/v, C/c, S/s, Q/q, T/t, A/a, Z/z`) with adaptive Bezier/arc flattening into caller-owned flat buffers |
| `bool mf_svg_parse_doc(const char *xml, size_t xml_len, MfSvgDoc *out_doc)` | `svg.parseDoc` | Parse mini-SVG XML document (`<svg>`, `<g>` style/opacity inheritance, `<path>`, `<rect>`, `<circle>`, `<ellipse>`, `<line>`, `<polyline>`, `<polygon>`) into caller-owned bounded `MfSvgDoc` |
| `MfSvgPathResult mf_svg_shape_flatten(const MfSvgDoc *doc, uint32_t shape_idx, float tolerance, MfSvgPoint *out_verts, uint32_t max_verts, MfSvgSubpath *out_subpaths, uint32_t max_subpaths)` | `svg.shapeFlatten` | Flatten shape `shape_idx` inside a parsed `MfSvgDoc` into flat vertex & subpath buffers |
| `uint32_t mf_svg_triangulate(const MfSvgPoint *verts, uint32_t vert_count, uint32_t *out_indices, uint32_t max_indices)` | `svg.triangulate` | Ear-clipping triangulator for arbitrary simple concave polygons (CW or CCW, with CCW-only fallback); returns triangle index count (multiple of 3) |
| `MfSvgStrokeResult mf_svg_tessellate_stroke(const MfSvgPoint *verts, uint32_t vert_count, bool closed, float stroke_width, uint32_t join_style, uint32_t cap_style, float miter_limit, float aa_feather, MfSvgStrokeVertex *out_verts, uint32_t max_verts, uint32_t *out_indices, uint32_t max_indices)` | `svg.tessellateStroke` | Antialiased stroke tessellator with miter/bevel/round joins, butt/round/square caps, miter-limit clamping, and edge-AA feather |
| `const char *mf_svg_builtin_icon(uint32_t icon_id)` | `svg.builtinIcon` | Return NUL-terminated 24×24 SVG path string for built-in `MfIconId`, or `NULL` if out of range |
| `size_t mf_svg_doc_struct_size(void)` | `svg.docStructSize` | Return exact Zig `@sizeOf(SvgDoc)` (`12,836` B) for C-ABI layout verification |
| `static inline MfSvgPoint mf_svg_point(float x, float y)` | — (C inline) | Construct an `MfSvgPoint` value |
| `static inline bool mf_svg_shape_is_visible(const MfSvgShape *shape)` | — (C inline) | Return `true` iff `shape` has positive opacity and visible fill or stroke |

---

## 3a. Native GPU Drawing Canvas (`include/mf_canvas.h` / `src/canvas.zig`)

Zero-per-frame-heap infinite-zoom (`0.05×..64×`) vector drawing canvas with 9 tools, 8-layer stack, non-destructive O(1) undo/redo, 4-wide ARM64 NEON AABB frustum culling, Catmull-Rom variable-width AA ribbons, exact 32-byte `MfVecVertex` GPU mesh output, guaranteed single-click dot stamping, and zero-alloc `<svg>` export.

### Constants, Enums & Types
- Capacity & zoom constants: `MF_CANVAS_MAX_LAYERS` (`8`), `MF_CANVAS_MAX_STROKES` (`1024`), `MF_CANVAS_MAX_POINTS` (`65536`), `MF_CANVAS_MAX_UNDO` (`256`), `MF_CANVAS_ACTIVE_MAX_POINTS` (`4096`), `MF_CANVAS_LAYER_NAME_MAX` (`32`), `MF_CANVAS_MIN_ZOOM` (`0.05f`), `MF_CANVAS_MAX_ZOOM` (`64.0f`).
- `MfCanvasTool` (Zig: `canvas.Tool`, `MF_CANVAS_TOOL_COUNT = 9`): `MF_CANVAS_TOOL_PEN` (`0`), `MF_CANVAS_TOOL_MARKER` (`1`), `MF_CANVAS_TOOL_GLOW_BRUSH` (`2`), `MF_CANVAS_TOOL_LINE` (`3`), `MF_CANVAS_TOOL_RECT` (`4`), `MF_CANVAS_TOOL_ELLIPSE` (`5`), `MF_CANVAS_TOOL_ARROW` (`6`), `MF_CANVAS_TOOL_ERASER` (`7`), `MF_CANVAS_TOOL_PAN` (`8`).
- Types: `MfCanvasVert` (32-byte ABI match with `MfVecVertex`), `MfCanvasCamera`, `MfCanvasBrush`, `MfCanvasPoint` (compacted 12 B), `MfCanvasLayer`, `MfCanvasStroke` (compacted 40 B reusing SoA AABBs), `MfCanvasUndoOp` (compacted 16 B), `MfCanvas` (compacted `897,480` B, verified via `mf_canvas_struct_size()`).

### Lifecycle, Camera, Input, Layers, Undo & GPU Tessellation
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `MfCanvas *mf_canvas_create(void)` / `void mf_canvas_destroy(MfCanvas *canvas)` / `void mf_canvas_init(MfCanvas *canvas)` / `size_t mf_canvas_struct_size(void)` | `canvas.create` / `.destroy` / `.init` | Allocate, initialize in-place, inspect size, and generation-safely destroy `MfCanvas` |
| `bool mf_canvas_screen_to_world(...)` / `bool mf_canvas_world_to_screen(...)` | `canvas.screenToWorld` / `.worldToScreen` | Transform between logical screen coordinates and infinite world space |
| `void mf_canvas_zoom_at(...)` / `mf_canvas_pan_by(...)` / `mf_canvas_reset_view(...)` / `mf_canvas_get_camera(...)` / `mf_canvas_set_camera(...)` | `canvas.zoomAt` / `.panBy` / `.resetView` | Anchor-preserving zoom-to-cursor, pan, and camera state access |
| `MfCanvasBrush mf_canvas_default_brush(uint32_t tool)` | `canvas.defaultBrush` | Return tuned default `MfCanvasBrush` preset for any `MfCanvasTool` |
| `bool mf_canvas_stroke_begin(...)` / `mf_canvas_stroke_point(...)` / `mf_canvas_stroke_end(...)` / `uint32_t mf_canvas_erase_at(...)` | `canvas.strokeBegin` / `.strokePoint` / `.strokeEnd` / `.eraseAt` | Stabilized Force Touch stroke capture, single-click dot commits, and non-destructive erasing |
| `bool mf_canvas_layer_set(...)` / `mf_canvas_layer_get(...)` / `mf_canvas_layer_clear(...)` / `mf_canvas_layer_count(...)` / `mf_canvas_set_active_layer(...)` / `mf_canvas_get_active_layer(...)` | `canvas.layerSet` / `.layerClear` | 8-layer visibility, lock, opacity, clear, and selection management |
| `bool mf_canvas_undo(...)` / `mf_canvas_redo(...)` / `mf_canvas_can_undo(...)` / `mf_canvas_can_redo(...)` / `void mf_canvas_clear(...)` | `canvas.undo` / `.redo` / `.clearCanvas` | O(1) non-destructive grouped undo/redo ring |
| `uint32_t mf_canvas_stroke_count(...)` / `mf_canvas_point_count(...)` / `bool mf_canvas_has_active_stroke(...)` / `uint64_t mf_canvas_revision(...)` | `canvas.visibleStrokeCount` | Live inspection & revision counters |
| `bool mf_canvas_tessellate_visible(const MfCanvas *canvas, float vp_x, float vp_y, float vp_w, float vp_h, MfCanvasVert *out_verts, uint32_t max_verts, uint32_t *out_indices, uint32_t max_indices, uint32_t *out_vert_count, uint32_t *out_index_count, uint32_t *out_culled_strokes)` | `canvas.tessellateVisible` | 4-wide NEON SoA AABB frustum cull + streaming `RibbonStreamer` Catmull-Rom/shape/disc tessellation (eliminates 48 KiB stack `spine_buf` and 4096-point stroke truncation) into 32-byte `MfCanvasVert` (`== MfVecVertex`) buffers |
| `bool mf_canvas_export_svg(const MfCanvas *canvas, char *out_buf, size_t cap, size_t *out_len)` / `void mf_canvas_seed_demo(MfCanvas *canvas)` | `canvas.exportSvg` / `.seedDemo` | Zero-alloc `<svg>` export (pass `out_buf == NULL` with `out_len != NULL` for exact dry-run size query) and multi-layer demo scene seeding |
| `static inline MfCanvasCamera mf_canvas_camera_default(void)` / `mf_canvas_layer_is_editable(const MfCanvasLayer *layer)` / `mf_canvas_brush_with_color(MfCanvasBrush brush, float r, float g, float b, float a)` | — (C inline) | Default `{0, 0, 1}` camera, layer visible+unlocked predicate, and brush color override helper |

---

## 4. Charts, Radix-2 Real FFT & Interactive DAG Node-Graph (`include/mf_charts.h` / `src/charts.zig`)

Zero-allocation, NaN/Inf/NULL-guarded data visualization kernels, in-place Radix-2 Real FFT, and bounded interactive cycle-guarded DAG Node-Graph.

### Constants, Enums & Types
- Capacity constants: `MF_CHART_MAX_TICKS` (`32`), `MF_GRAPH_MAX_NODES` (`128`), `MF_GRAPH_MAX_PORTS` (`256`), `MF_GRAPH_MAX_EDGES` (`256`)
- `MfPortDir`: `MF_PORT_INPUT` (`0`), `MF_PORT_OUTPUT` (`1`)
- Types: `MfChartPoint`, `MfNiceTicks`, `MfDonutSlice`, `MfOhlcBar`, `MfOhlcBounds`, `MfChartHit`, `MfGraphNode` (compacted 24 B), `MfGraphPort` (compacted 20 B), `MfGraphEdge` (compacted 8 B), `MfNodeGraph` (compacted `10,252` B).

### Functions
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `uint32_t mf_chart_lttb(const float *in_x, const float *in_y, uint32_t in_count, uint32_t target_count, MfChartPoint *out_points)` | `charts.lttb` | Largest-Triangle-Three-Buckets $O(N)$ downsampling (`in_x` nullable → implicit `0, 1, 2, ...`) |
| `MfNiceTicks mf_chart_nice_ticks(float min_val, float max_val, uint32_t desired_ticks)` | `charts.niceTicks` | Wilkinson/Heckbert nice axis ticks for any finite `[min_val, max_val]` range |
| `uint32_t mf_fft_real_magnitude(const float *samples, uint32_t n, bool apply_hann_window, float *out_linear, float *out_db)` | `charts.fftRealMagnitude` | Zero-alloc in-place Radix-2 Real FFT (`n` power-of-2 in `64..1024`, Stage-1 real specialization + `f64` magnitude); writes `n/2 + 1` bins |
| `uint32_t mf_chart_donut_slices(const float *values, uint32_t count, float start_angle_rad, float pad_angle_rad, float cx, float cy, float label_radius, MfDonutSlice *out_slices, uint32_t max_slices)` | `charts.donutSlices` | Pie/Donut slice angular layout and label anchor computation |
| `MfOhlcBounds mf_chart_ohlc_bounds(const MfOhlcBar *bars, uint32_t count)` | `charts.ohlcBounds` | OHLC candlestick price/volume bounds and bullish/bearish tally |
| `static inline bool mf_ohlc_is_bullish(const MfOhlcBar *bar)` | — (C inline) | Return `true` iff `bar != NULL && bar->close >= bar->open` |
| `MfChartHit mf_chart_hit_series(const MfChartPoint *points, uint32_t count, float query_x, float query_y, float max_dist)` | `charts.hitSeries` | Nearest-point hit test across a plotted series within `max_dist` (`f64` distance, exact `max_dist == 0` hit support) |
| `void mf_graph_init(MfNodeGraph *g)` / `int32_t mf_graph_add_node(...)` / `bool mf_graph_remove_node(...)` / `int32_t mf_graph_add_port(...)` | `charts.graphInit` / `.graphAddNode` / `.graphRemoveNode` / `.graphAddPort` | Bounded 128-node, 256-port DAG graph mutations |
| `int32_t mf_graph_connect(MfNodeGraph *g, uint32_t from_port, uint32_t to_port)` / `bool mf_graph_disconnect(MfNodeGraph *g, uint32_t edge_id)` | `charts.graphConnect` / `.graphDisconnect` | Cycle-checked and type-checked directed edge management (`OUTPUT -> INPUT`) |
| `uint32_t mf_graph_topo_sort(...)` / `uint32_t mf_graph_sample_wire(...)` / `int32_t mf_graph_hit_port(...)` / `int32_t mf_graph_hit_node(...)` | `charts.graphTopoSort` / `.graphSampleWire` / `.graphHitPort` / `.graphHitNode` | Zero-alloc Kahn topological sort, cubic Bezier wire sampling, and world-space hit testing |
| `size_t mf_graph_struct_size(void)` | `charts.graphStructSize` | Return exact Zig `@sizeOf(NodeGraph)` (`10,252` B) for C-ABI layout verification |
| `static inline bool mf_graph_port_world_pos(const MfNodeGraph *g, uint32_t port_id, float *out_x, float *out_y)` | — (C inline) | Compute world-space `(x, y)` coordinates of a live graph port |

---

## 5. Universal Any-Style OKLCH Design Tokens & Safety Auditor (`include/mf_style.h` / `src/style.zig`)

Zero-allocation aesthetic token system (6 built-in presets + OKLCH seed re-skinning + perceptual OKLCH theme morphing + 16-level scoped stack) paired with the global lock-free atomic crash-proof safety & resource leak auditor with optional fault telemetry callback.

### Constants, Enums & Types
- `MF_STYLE_STACK_MAX_DEPTH` (`16`)
- `MfStylePresetId` (Zig: `style.StylePresetId`): `MF_STYLE_LIQUID_GLASS` (`0`), `MF_STYLE_NEOBRUTALIST` (`1`), `MF_STYLE_CYBERPUNK_HUD` (`2`), `MF_STYLE_SWISS_MINIMAL` (`3`), `MF_STYLE_TACTILE_HARDWARE` (`4`), `MF_STYLE_HIGH_CONTRAST_AAA` (`5`), `MF_STYLE_PRESET_COUNT` (`6`)
- `MfMaterialStyle` (Zig: `style.MaterialStyle`): `MF_MATERIAL_FLAT` (`0`), `MF_MATERIAL_GLASS` (`1`), `MF_MATERIAL_BACKDROP_BLUR` (`2`), `MF_MATERIAL_BEVEL` (`3`), `MF_MATERIAL_ALUMINUM` (`4`)
- `MfSafetyFaultKind` (Zig: `style.SafetyFaultKind`): `MF_FAULT_NULL_GUARD` (`0`), `MF_FAULT_BOUNDS_GUARD` (`1`), `MF_FAULT_NAN_GUARD` (`2`), `MF_FAULT_UNBALANCED_SCOPE` (`3`), `MF_FAULT_STALE_HANDLE` (`4`)
- `typedef void (*MfFaultCallback)(uint32_t fault_kind, void *user_data);` (Zig: `style.FaultCallback`) — lock-free optional telemetry/logging callback invoked on every `MF_FAULT_*` event
- `MfThemeSpec` (Zig: `style.ThemeSpec`): semantic `MfColor4` palette (`bg`, `surface`, `elevated`, `overlay`, `text_primary`, `text_secondary`, `text_muted`, `accent`, `accent2`, `success`, `warning`, `danger`, `border`, `shadow`), border/elevation geometry (`border_width`, `shadow_offset_x`, `shadow_offset_y`, `shadow_blur`), corner radii (`radius_sm`, `radius_md`, `radius_lg`, `radius_pill`), spacing (`space_xs`, `space_sm`, `space_md`, `space_lg`, `space_xl`), and surface/accessibility metrics (`backdrop_blur`, `font_scale`, `contrast_ratio`, `material_style`, `preset_id`, `hard_shadow`)
- `MfStyleStack` (Zig: `style.StyleStack`): `items[MF_STYLE_STACK_MAX_DEPTH]`, `depth`, `overflow_count`, `underflow_count`
- `MfSafetyStats` (Zig: `style.SafetyStats`): `live_resources`, `peak_resources`, `unbalanced_scopes`, `null_guard_hits`, `bounds_guard_hits`, `nan_guard_hits`, `stale_handle_rejects`, `total_faults`

### Functions
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `MfThemeSpec mf_style_preset(uint32_t preset_id)` | `style.stylePreset` | Return built-in aesthetic preset (`MF_STYLE_LIQUID_GLASS` fallback if out of range) |
| `MfThemeSpec mf_style_from_oklch_seed(float hue_deg, float chroma, bool dark, MfStylePresetId base_structure)` | `style.styleFromOklchSeed` | Re-skin any structural aesthetic preset with a harmonious, WCAG-verified OKLCH palette generated from any seed hue (degrees) & chroma |
| `MfThemeSpec mf_style_lerp(const MfThemeSpec *a, const MfThemeSpec *b, float t)` | `style.styleLerp` | Perceptual OKLCH color & smooth scalar interpolation between any two themes |
| `float mf_style_contrast_ratio(MfColor4 fg, MfColor4 bg)` | `style.contrastRatio` | WCAG 2.1 relative luminance contrast ratio `[1.0, 21.0]` between two sRGB colors |
| `void mf_style_stack_init(MfStyleStack *stack, const MfThemeSpec *base_theme)` | `style.stackInit` | Initialize scoped style stack with optional base theme |
| `bool mf_style_stack_push(MfStyleStack *stack, const MfThemeSpec *theme)` | `style.stackPush` | Push theme override onto stack (`false` on overflow, increments `overflow_count`) |
| `bool mf_style_stack_pop(MfStyleStack *stack)` | `style.stackPop` | Pop top theme (`false` on underflow, increments `underflow_count`) |
| `MfThemeSpec mf_style_stack_current(const MfStyleStack *stack)` | `style.stackCurrent` | Read current active theme at top of stack |
| `uint32_t mf_style_stack_depth(const MfStyleStack *stack)` | `style.StyleStack.depth` | Current depth of the style stack |
| `void mf_safety_record_fault(uint32_t fault_kind)` | `style.safetyRecordFault` | Atomically increment fault counter for `MfSafetyFaultKind` & `total_faults`, and invoke registered `MfFaultCallback` if non-NULL |
| `void mf_safety_track_resource(int64_t delta)` | `style.safetyTrackResource` | Atomically adjust `live_resources` (clamped at 0) and update `peak_resources` |
| `MfSafetyStats mf_safety_get_stats(void)` | `style.safetyGetStats` | Snapshot all global lock-free safety and leak counters |
| `void mf_safety_reset(void)` | `style.safetyReset` | Reset all global safety and leak counters to zero |
| `void mf_safety_set_fault_callback(MfFaultCallback callback, void *user_data)` | `style.safetySetFaultCallback` | Atomically register (or pass `NULL` to unregister) lock-free fault telemetry callback |

---

## 6. Production Multi-Bus Pro Audio DSP (`include/mf_audio.h` / `src/audio.zig`, `src/audio_codec.zig`, `src/mf_audio_mac.c`)

Lock-free 48kHz stereo CoreAudio engine with 32 polyphonic voices, 4 Karplus-Strong plucked strings, 2-Op FM, 3-Osc detuned supersaw pad, zero-alloc WAV 8/16/24/32/f32 codec + Hermite resampler, leak-proof generational SampleBank (Dekker RT guard), 4-bus mixing console with peak/RMS metering, Studio FX Rack (3-Band RBJ EQ, Ping-Pong Delay, Freeverb Reverb, Soft-Knee Compressor), and lock-free SPSC PCM streaming ring.

- **Constants & Enums**: `MF_AUDIO_SCOPE_LEN` (`256`), `MF_AUDIO_MAX_SAMPLES` (`32`), `MF_AUDIO_SAMPLE_POOL_FRAMES` (`48000 * 16`), `MF_AUDIO_STREAM_RING_FRAMES` (`32768`), `MF_AUDIO_BUS_COUNT` (`4`), `MfSfxPreset` (`MF_SFX_TACTILE`..`MF_SFX_SWOOSH`), `MfWaveKind` (`MF_WAVE_SINE`..`MF_WAVE_SQUARE`), `MfAudioBus` (`MF_AUDIO_BUS_MASTER`..`MF_AUDIO_BUS_VOICE`), `MfSampleHandle { uint32_t index; uint32_t gen; }`.
- **Lifecycle & Global Controls**: `mf_audio_init`, `mf_audio_shutdown`, `mf_audio_get_latency_ms`, `mf_audio_set_master_gain`, `mf_audio_set_muted`, `mf_audio_is_muted`, `mf_audio_reset_voices`.
- **SFX, MIDI & Instruments**: `mf_audio_play`, `mf_audio_play_tone`, `mf_audio_midi_to_hz`, `mf_audio_play_note`, `mf_audio_play_pluck`, `mf_audio_play_fm`, `mf_audio_play_pad`.
- **Generational SampleBank & WAV Codec**: `mf_audio_sample_load_wav`, `mf_audio_sample_load_pcm`, `mf_audio_sample_release`, `mf_audio_sample_is_valid`, `mf_audio_sample_play`, `mf_audio_sample_info`, `mf_audio_sample_pool_free_frames` (remaining free planar sample-pool frames), `mf_audio_generate_demo_wav`, inline helpers `mf_audio_sample_invalid()` & `mf_audio_sample_handle_is_null(h)` (Zig `audio.codec`: `parseWavHeader`, `decodeWav`, `resampledFrameCount48k`, `resampleTo48k`, `decodeWavToPlanar48k`, `resampleInterleavedToPlanar48k`, `encodeWav16`, `generateDemoWav`).
- **4-Bus Mixer, FX Rack, Dekker-Guarded Stream Ring & Scope**: `mf_audio_bus_set`, `mf_audio_bus_meter`, `mf_audio_set_eq`, `mf_audio_set_delay`, `mf_audio_set_reverb`, `mf_audio_set_compressor`, `mf_audio_stream_push`, `mf_audio_stream_queued_frames`, `mf_audio_stream_clear`, `mf_audio_stream_set_bus`, `mf_audio_read_scope`, `mf_audio_read_scope_stereo`, `mf_audio_render_offline`.

---

## 7. Zero-Allocation 2-Pass CSS Flexbox (`include/mf_flexbox.h` / `src/flexbox.zig`)

- **Constants & Enums**: `MF_FLEX_MAX_NODES` (`2048`), `MF_FLEX_INVALID` (`0xFFFFFFFFu`), `MF_FLEX_AUTO` (`-1.0f`), `MfFlexDirection`, `MfFlexWrap`, `MfFlexJustify`, `MfFlexAlign`.
- **Types**: `MfFlexMeasureFn`, `MfFlexStyle`, `MfFlexTree`.
- **Functions**: `mf_flex_style_default`, `mf_flex_init`, `mf_flex_reset`, `mf_flex_set_backing_scale`, `mf_flex_add_node`, `mf_flex_set_style`, `mf_flex_append_child`, `mf_flex_solve`, `mf_flex_solve_ex`, `mf_flex_get_rect`, `mf_flex_node_count`, `mf_flex_hit_test`.

---

## 8. Reactive Signal DAG & Chord Keymap (`include/mf_reactive.h` / `src/reactive.zig`)

- **Reactive Signal Store (`MfSignalStore`)**: `MF_SIGNAL_MAX` (`256`), `MF_SIGNAL_MAX_OBSERVERS` (`64`), `MF_SIGNAL_BYTES_CAP` (`64`), inline helpers `mf_signal_id_is_valid(id)` & `mf_signal_id_eql(a, b)`, `mf_signal_store_init`, `mf_signal_set_wake_cb`, `mf_signal_create` / `mf_signal_create_{i64,u64,f32,f64,bool,bytes,computed}`, `mf_signal_destroy`, `mf_signal_is_valid`, `mf_signal_set` / `mf_signal_set_{i64,u64,f32,f64,bool,bytes}`, `mf_signal_get` / `mf_signal_get_{i64,u64,f32,f64,bool,bytes}`, `mf_signal_version`, `mf_signal_is_dirty`, `mf_signal_has_dirty`, `mf_signal_dirty_generation`, `mf_signal_mark_dirty`, `mf_signal_add_dep`, `mf_signal_remove_dep`, `mf_signal_subscribe`, `mf_signal_unsubscribe`, `mf_signal_flush`.
- **Hierarchical Chord Keymap (`MfKeymap`)**: `MF_KEYMAP_MAX_BINDINGS` (`256`), `MF_KEYMAP_DEFAULT_TIMEOUT_MS` (`1200u`), inline constructor `mf_keystroke(keycode, modifiers)`, `mf_keymap_init`, `mf_keymap_set_timeout`, `mf_keymap_bind` / `mf_keymap_bind_single` / `mf_keymap_bind_chord`, `mf_keymap_unbind`, `mf_keymap_cancel_pending`, `mf_keymap_is_pending`, `mf_keymap_dispatch`, `mf_keymap_find_binding`, `mf_keymap_format_stroke`, `mf_keymap_format_chord`.

---

## 9. Gap-Buffer Text Engine & Syntax Highlighter (`include/mf_text_buffer.h` / `src/text_buffer.zig`)

- **Lifecycle, Sizing & Access**: `mf_textbuf_create` (compacted `98,440` B `TextBuffer` + grow-on-demand `line_starts` starting at 16 KiB instead of 2 MiB), `mf_textbuf_destroy`, `mf_textbuf_clear`, `mf_textbuf_set_text`, `mf_textbuf_len`, `mf_textbuf_capacity`, `mf_textbuf_struct_size` (exact Zig `@sizeOf(TextBuffer)`), inline helpers `mf_textbuf_is_empty(buf)` & `mf_textbuf_remaining_capacity(buf)`, `mf_textbuf_copy_all`, `mf_textbuf_copy_range`, `mf_textbuf_state`.
- **Line Index, Editing, Selection & Undo**: `mf_textbuf_line_count`, `mf_textbuf_line_range`, `mf_textbuf_byte_to_line_col`, `mf_textbuf_line_col_to_byte`, `mf_textbuf_copy_line`, `mf_textbuf_cursor_byte`, `mf_textbuf_anchor_byte`, `mf_textbuf_preferred_col`, `mf_textbuf_has_selection`, `mf_textbuf_selection_range`, `mf_textbuf_set_cursor`, `mf_textbuf_insert`, `mf_textbuf_backspace`, `mf_textbuf_delete_forward`, `mf_textbuf_delete_selection`, `mf_textbuf_copy_selection`, `mf_textbuf_navigate`, `mf_textbuf_undo`, `mf_textbuf_redo`, `mf_textbuf_can_undo`, `mf_textbuf_can_redo`, `mf_textbuf_break_undo_group`.
- **Brackets, Search, Diagnostics & 5-Language Highlighter**: `mf_textbuf_match_bracket` (compacted 12 B `MfBracketMatch`), `mf_textbuf_find`, `mf_textbuf_set_diagnostics`, `mf_textbuf_get_diagnostics`, `mf_textbuf_diagnostic_count`, `mf_textbuf_clear_diagnostics`, `mf_syntax_tokenize_line` (`MF_LANG_PLAIN`, `MF_LANG_ZIG`, `MF_LANG_C_OBJC`, `MF_LANG_JSON`, `MF_LANG_MARKDOWN`).

---

## 10. ARM64 NEON SIMD & Hand-Tuned Mach-O Assembly Kernels (`include/mf_simd.h` / `src/simd.zig` + `src/arm64_asm.S`)

Zero-allocation, finite-safe (NaN/Inf guarded) 4-wide and 16-wide ARM64 NEON primitives (`MfColor4 { float r, g, b, a; }`) paired with **28 hand-tuned pure-leaf Mach-O `arm64` assembly kernels**. On macOS `aarch64`, `src/simd.zig` dispatches `minmaxF32`, `dotF32`, `isAscii`, `lerpBatch`, `premultiplyBatch`, `alphaBlendBatch`, `cullRectsAabbSoa`, `cullRects` (`mf_asm_cull_rects_aos`), `utf8CountCodepoints`, `bvhAabbTest4`, `bvhRaySlab4`, `lttbBucketMaxIdx`, `mulF32`, `stereoGainPanF32`, `tanhApproxF32`, and `srgbToLinearBatchF32` directly to `mf_asm_*`, while hot paths in `src/audio.zig`, `src/charts.zig`, `src/concurrent.zig`, `src/text_buffer.zig`, and `src/mf_css_metal.m` invoke the specialized kernels directly (portable Zig/C fallbacks remain intact for non-ARM64 targets).

### Zig NEON Primitives (`src/simd.zig`)
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `MfColor4 mf_color_srgb_to_linear(MfColor4 srgb)` / `mf_color_linear_to_srgb(MfColor4 lin)` | `simd.srgbToLinear` / `.linearToSrgb` | Fast SIMD IEC 61966-2-1 sRGB ↔ linear RGBA (degree-9 Chebyshev poly + Estrin log2/exp2) |
| `MfColor4 mf_color_oklab_lerp(MfColor4 a, MfColor4 b, float t)` | `simd.oklabLerp` | Perceptually uniform Oklab interpolation between two sRGB colors (~35 ns/op, 28.3 M ops/s) |
| `void mf_simd_alpha_blend_batch(const MfColor4 *src, MfColor4 *dst, size_t count, bool premultiply_src)` | `simd.alphaBlendBatch` | 4-wide NEON Porter-Duff `SrcOver` batch alpha blend (dispatches to `mf_asm_alpha_blend_rgba_f32` on arm64) |
| `void mf_simd_premultiply_batch(MfColor4 *colors, size_t count)` | `simd.premultiplyBatch` | 4-wide NEON in-place RGB premultiplication (dispatches to `mf_asm_premultiply_rgba_f32` on arm64) |
| `size_t mf_simd_cull_rects(const MfRect *rects, size_t count, MfRect clip, uint8_t *out_visible)` | `simd.cullRects` | 8/4-rect NEON `ld4` AoS frustum/clip-rect culling (dispatches to `mf_asm_cull_rects_aos` on arm64); returns visible count |
| `int32_t mf_simd_hit_test_first(const MfRect *rects, size_t count, float px, float py)` | `simd.hitTestFirst` | 4-wide AABB hit test (topmost wins); returns index or `-1` |
| `bool mf_simd_minmax_f32(const float *data, size_t count, float *out_min, float *out_max)` | `simd.minmaxF32` | 16-wide NEON finite min/max reduction (dispatches to `mf_asm_minmax_f32` on arm64) |
| `void mf_simd_ema_smooth(const float *input, float *output, size_t count, float alpha)` | `simd.emaSmooth` | 4-wide prefix-scan exponential moving average smoothing pass |
| `float mf_simd_dot4(const float a[4], const float b[4])` / `float mf_simd_dot_f32(const float *a, const float *b, size_t count)` | `simd.dot4` / `.dotF32` | 4-wide & arbitrary-length NEON dot product (`dotF32` dispatches to `mf_asm_dot_f32` on arm64) |
| `void mf_simd_lerp_batch(const float *a, const float *b, float *out, size_t count, float t)` | `simd.lerpBatch` | 16-wide NEON FMA batch linear interpolation (dispatches to `mf_asm_lerp_f32` on arm64) |
| `bool mf_simd_is_ascii(const uint8_t *ptr, size_t len)` | `simd.isAscii` | 128-byte/iter NEON ASCII fast validation (dispatches to `mf_asm_is_ascii` on arm64) |
| `size_t mf_simd_cull_rects_aabb(const float *xs, const float *ys, const float *ws, const float *hs, size_t count, float cx, float cy, float cw, float ch, uint8_t *out_vis)` | `simd.cullRectsAabbSoa` | 8-wide NEON SoA AABB frustum culling (dispatches to `mf_asm_cull_rects_aabb` on arm64) |
| `void mf_simd_spring_step4_crit(float x4[4], float v4[4], const float target4[4], float omega, float dt, float exp_neg_wdt)` | `simd.springStep4Crit` | 4-wide NEON critically-damped analytical spring step (Zig portable reference) |

### Hand-Tuned Apple Silicon ARM64 NEON Assembly Kernels (`src/arm64_asm.S`, `#if defined(__aarch64__) || defined(_M_ARM64)`)
All 28 kernels are pure-leaf Darwin Mach-O `arm64` routines (`.align 4`, caller-saved `x0`–`x15`, `v0`–`v7`, `v16`–`v31` only; zero stack frames; never touching `x18`–`x28` or `d8`–`d15`):

| # | C-ABI Signature (verbatim `include/mf_simd.h`) | Mach-O ASM Symbol | Purpose & Measured Throughput |
|---|---|---|---|
| 1 | `bool mf_asm_minmax_f32(const float *data, size_t count, float *out_min, float *out_max)` | `_mf_asm_minmax_f32` | 4× unrolled 16-float/iter finite-only NaN/±Inf-skipping min/max (`facge`+`orn`+`fminnm`/`fmaxnm`) — **69.9 GB/s** |
| 2 | `float mf_asm_dot_f32(const float *a, const float *b, size_t count)` | `_mf_asm_dot_f32` | 8-accumulator 32-float/iter NEON FMA dot product (`fmla v.4s` + `faddp` horizontal reduction) — **144.9 GB/s** (@ 64K) |
| 3 | `bool mf_asm_is_ascii(const uint8_t *ptr, size_t len)` | `_mf_asm_is_ascii` | 128-byte/iter NEON ASCII validator (`ldp` ×4 + OR-tree + single `umaxv`/branch per 128B) — **205.6–214.0 GB/s** |
| 4 | `size_t mf_asm_cull_rects_aabb(const float *xs, const float *ys, const float *ws, const float *hs, size_t count, float cx, float cy, float cw, float ch, uint8_t *out_vis)` | `_mf_asm_cull_rects_aabb` | 8-wide unrolled NEON SoA AABB frustum culling (`uadalp` + `uzp1`/`xtn` 8B store); `out_vis` nullable; returns visible count — **71.2 GB/s** |
| 4b | `size_t mf_asm_cull_rects_aos(const float *rects_xywh, size_t count, float cx, float cy, float cw, float ch, uint8_t *out_vis)` | `_mf_asm_cull_rects_aos` | 8-rect/4-rect `ld4` NEON AoS `MfRect {x,y,w,h}` frustum culling; writes 1/0 to `out_vis` (nullable; wired into `src/simd.zig`) — **2,584–2,916 M rects/s** |
| 5 | `void mf_asm_spring_step4_crit(float x4[4], float v4[4], const float target4[4], float omega, float dt, float exp_neg_wdt)` | `_mf_asm_spring_step4_crit` | Branchless 4-wide NEON critically-damped analytical spring step (~12 NEON instructions) |
| 6 | `void mf_asm_lerp_f32(const float *a, const float *b, float *out, size_t count, float t)` | `_mf_asm_lerp_f32` | 16-float/iter FMA linear interpolation `out[i] = a[i] + (b[i] - a[i]) * t` (in-place safe) — **278.4 GB/s** |
| 7 | `void mf_asm_premultiply_rgba_f32(float *rgba, size_t count)` | `_mf_asm_premultiply_rgba_f32` | 4-color/iter NEON RGBA premultiply in-place (sanitizes NaN/Inf, clamps `[0,1]`, preserves alpha) — **77.4 GB/s** |
| 8 | `void mf_asm_alpha_blend_rgba_f32(const float *src, float *dst, size_t count, bool premultiply_src)` | `_mf_asm_alpha_blend_rgba_f32` | 4-color/iter NEON Porter-Duff `SrcOver` alpha blend (`out = src_eff + dst * (1 - sa)`, in-place safe) — **58.4 GB/s** |
| 9 | `void mf_asm_mat4_mul(const float a[16], const float b[16], float out[16])` | `_mf_asm_mat4_mul` | Pure-register NEON 4×4 column-major matrix multiply (alias-safe for `out==a` / `out==b`) — **7.4 ns/op** |
| 10 | `void mf_asm_mat4_mul_vec4_batch(const float mat[16], const float *in4, float *out4, size_t count)` | `_mf_asm_mat4_mul_vec4_batch` | 4-vec4/iter NEON column-major `mat4 * vec4` batch transform (alias-safe) — **135.1 GB/s** |
| 11 | `void mf_asm_audio_mix_add_f32(float *dst, const float *src, size_t count, float gain)` | `_mf_asm_audio_mix_add_f32` | 16-float/iter NEON audio bus mix-add: `dst[i] += src[i] * gain` (in-place safe; wired into `src/audio.zig`) — **278.0 GB/s** |
| 12 | `void mf_asm_audio_peak_rms_f32(const float *l, const float *r, size_t count, float *out_peak_l, float *out_peak_r, float *out_sumsq_l, float *out_sumsq_r)` | `_mf_asm_audio_peak_rms_f32` | Single-pass 16-float/iter stereo peak (`fabs`+`fmaxnm`) + sum-of-squares (`fmla`) metering (nullable `r`/outs; wired into `src/audio.zig`) — **72.4 GB/s** |
| 13 | `void mf_asm_fft_butterfly_f32(float *re, float *im, const float *wr, const float *wi, size_t half_len)` | `_mf_asm_fft_butterfly_f32` | 8/4-wide NEON Radix-2 complex butterfly inner loop (`a=[0..half_len)`, `b=[half_len..2*half_len)`; wired into `src/charts.zig` for `half_len >= 8`) — **248.2 GB/s** |
| 14 | `uint32_t mf_asm_scan_exclusive_u32(const uint32_t *in, uint32_t *out, size_t count)` | `_mf_asm_scan_exclusive_u32` | 8-u32/iter NEON Hillis-Steele exclusive prefix sum returning total wrapping sum (in-place safe; wired into `src/concurrent.zig`) — **64.6 GB/s** |
| 15 | `void mf_asm_radix_hist4_u32(const uint32_t *keys, size_t count, uint32_t hist[1024])` | `_mf_asm_radix_hist4_u32` | Single-pass 4-way unrolled 4×256-bucket LSD radix histogram builder (zeroes `hist[1024]` first; wired into `src/concurrent.zig`) — **7.1 GB/s** |
| 16 | `uint64_t mf_asm_fnv1a_u64(const uint8_t *ptr, size_t len, uint64_t seed)` | `_mf_asm_fnv1a_u64` | 4× unrolled ARM64 integer FNV-1a 64-bit hash (prime `0x100000001b3` kept in register) — **1.09 GB/s** |
| 17 | `size_t mf_asm_find_newlines(const uint8_t *ptr, size_t len, uint32_t base_offset, uint32_t *out_offsets, size_t max_out)` | `_mf_asm_find_newlines` | 64-byte/iter NEON newline scanner; writes `base_offset+i` up to `max_out` (nullable), returns total count (wired into `src/text_buffer.zig`) — **61.2 GB/s** |
| 18 | `bool mf_asm_ascii_advance_f32(const uint8_t *utf8, size_t len, const float lut[128], float letter_spacing, float word_spacing, float *out_adv)` | `_mf_asm_ascii_advance_f32` | 4× unrolled printable ASCII (`0x20..0x7E` + `'\t'`) check + LUT advance sum for text measurement (wired into `src/mf_css_metal.m`) — **4.06 GB/s** |
| 19 | `void mf_asm_mem_zero_128(void *ptr, size_t bytes)` | `_mf_asm_mem_zero_128` | 128-byte/iter `stp q0,q0` cache-line zeroing with 64/16/8/4/1-byte tails (wired into `src/mf_css_metal.m` `_bakeScratch`) — **123.8 GB/s** |
| 20 | `size_t mf_asm_utf8_count_cp(const uint8_t *src, size_t len)` | `_mf_asm_utf8_count_cp` | 64-byte/iter NEON ASCII fast-skip + non-continuation byte count (`(b & 0xC0) != 0x80`) — **174.4 GB/s** |
| 21 | `uint32_t mf_asm_bvh_aabb_test4_f32(const float *min_x4, const float *min_y4, const float *max_x4, const float *max_y4, float qmin_x, float qmin_y, float qmax_x, float qmax_y)` | `_mf_asm_bvh_aabb_test4_f32` | 4-wide NEON BVH AABB-vs-rect inclusive overlap returning 4-bit mask (bits 0..3) — **1.26 ns/call** |
| 22 | `uint32_t mf_asm_bvh_ray_slab4_f32(const float *min_x4, const float *min_y4, const float *max_x4, const float *max_y4, float ox, float oy, float inv_dx, float inv_dy, float t_max, float *out_tnear4)` | `_mf_asm_bvh_ray_slab4_f32` | 4-wide NEON BVH Kay-Kajiya ray-slab test returning 4-bit hit mask & writing 4 `t_near` values — **1.86 ns/call** |
| 23 | `size_t mf_asm_lttb_bucket_f32(const float *xs, const float *ys, size_t n, float ax, float ay, float avg_x, float avg_y)` | `_mf_asm_lttb_bucket_f32` | 4-wide NEON LTTB bucket max-triangle-area index finder (deterministic lowest-index tie-break) — **4,484 M pts/s** |
| 24 | `void mf_asm_mul_f32(float *dst, const float *a, const float *b, size_t n)` | `_mf_asm_mul_f32` | 4× unrolled (16 f32/iter) NEON elementwise multiply `dst[i] = a[i] * b[i]` (in-place safe) — **273.0 GB/s** |
| 25 | `void mf_asm_stereo_gain_pan_f32(float *out_l, float *out_r, const float *in_mono, size_t n, float gain_l, float gain_r)` | `_mf_asm_stereo_gain_pan_f32` | 4× unrolled (16 f32/iter) NEON mono-to-stereo FMA pan mix (`out_l += in*gl; out_r += in*gr`; wired into `src/audio.zig`) — **160.9 GB/s** |
| 26 | `void mf_asm_tanh_approx_f32(float *dst, const float *src, size_t n)` | `_mf_asm_tanh_approx_f32` | 8/4-wide NEON Padé [3/2] `tanh` approximation clamped to `[-3, 3]` (returns `±1` outside `[-3, 3]`) — **75.3 GB/s** |
| 27 | `void mf_asm_srgb_to_linear_f32(float *dst, const float *src, size_t n)` | `_mf_asm_srgb_to_linear_f32` | 8/4-wide NEON sRGB→linear transfer curve (linear toe + degree-5 minimax poly, max err `< 2.2e-5`) — **38.7 GB/s** |

---

## 11. 128-Byte Cache-Line Memory Engine (`include/mf_memory.h` / `src/memory.zig`, `src/comptime_kit.zig`)

Aligned to Apple Silicon's 128-byte L2 cache line (`MF_APPLE_CACHELINE = 128u`).

### Double-Buffered `MfFrameArena`, Guard-Canaried `MfSlabPool`, `MfStringInterner` & Comptime Kit
- **`MfFrameArena`** (coalesced single-mmap double buffer): `mf_frame_arena_init`, `mf_frame_arena_destroy`, `mf_frame_arena_swap`, `mf_frame_arena_alloc`, `mf_frame_arena_mark`, `mf_frame_arena_rewind`, `mf_frame_arena_used`, `mf_frame_arena_peak`, inline `mf_frame_arena_remaining(fa)`.
- **Guard-Canaried `MfSlabPool`** (coalesced single-mmap, 64B slots): `MF_SLAB_INVALID_INDEX` (`0xFFFFFFFFu`), `MfSlabHandle`, `mf_slab_handle_is_valid`, `MfSlabStats`, `mf_slab_pool_create`, `mf_slab_pool_destroy`, `mf_slab_pool_alloc`, `mf_slab_pool_get`, `mf_slab_pool_free`, `mf_slab_pool_verify`, `mf_slab_pool_stats` (Zig: `memory.SlabPool(T, cap)`, `memory.FixedPool(T, cap)`).
- **`MfStringInterner`** (coalesced single-mmap): `MF_INTERN_INVALID` (`0xFFFFFFFFu`), `mf_intern_create`, `mf_intern_destroy`, `mf_intern_str`, inline `mf_intern_cstr(si, cstr)`, `mf_intern_get`, `mf_intern_count`, `mf_intern_reset`.
- **Comptime Kit**: `mf_ease_fast`, `mf_spring_batch_step`, Zig `comptime_kit.contrastRatio` / `hexToRgba`.

### Segregated 6-Class Fixed-Arena `MfSmallBlockPool` (Zero System `malloc`)
- Constants & Types:
  - `MF_APPLE_CACHELINE` (`128u`), `MF_SB_NUM_CLASSES` (`6u`, size classes `32, 64, 128, 256, 512, 1024` bytes; Zig: `memory.SB_SIZE_CLASSES`)
  - `MfSmallBlockPool` (opaque C struct; Zig: `memory.SmallBlockPool`)
  - `MfSmallBlockStats` (Zig: `memory.SmallBlockStats`): `blocks_per_class`, `total_capacity_blocks`, `live_blocks`, `peak_blocks`, `live_bytes` (exact sum of requested bytes still live; `0` == no leak), `peak_bytes`, `live_class_bytes`, `total_allocs`, `total_frees`, `rejected_frees`, `canary_failures`, `class_live[MF_SB_NUM_CLASSES]`.

| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `MfSmallBlockPool *mf_sballoc_create(uint32_t blocks_per_class)` | `SmallBlockPool.create` | Allocate a 6-class fixed-arena pool with `blocks_per_class` 128B-isolated slots per size class |
| `void mf_sballoc_destroy(MfSmallBlockPool *pool)` | `SmallBlockPool.destroy` | Release pool arena cleanly (safe on `NULL`) |
| `void *mf_sballoc_alloc(MfSmallBlockPool *pool, size_t size)` | `SmallBlockPool.alloc` | O(1) intrusive freelist allocation for `1..1024` bytes (returns `NULL` if `size == 0`, `> 1024`, or class exhausted) |
| `bool mf_sballoc_free(MfSmallBlockPool *pool, void *ptr)` | `SmallBlockPool.free` | O(1) validated free with canary check, double-free/foreign-pointer rejection, and `0xDE` poison-on-free in Debug/ReleaseSafe |
| `bool mf_sballoc_verify(const MfSmallBlockPool *pool)` | `SmallBlockPool.verifyIntegrity` | Walk all live slots and verify head/tail guard canaries (`true` iff intact) |
| `MfSmallBlockStats mf_sballoc_stats(const MfSmallBlockPool *pool)` | `SmallBlockPool.stats` | Snapshot live-block, byte-leak, per-class, and canary-failure telemetry |

---

## 12. 128-Byte Lock-Free Concurrency, Work-Stealing, O(N) Radix Sort & Scans (`include/mf_concurrent.h` / `src/concurrent.zig`)

### Wait-Free SPSC Ring, Persistent JobPool & Vyukov MPSC Queue
- **`MfEventRing`** (128B-aligned SPSC): `MfEvent`, `mf_event_ring_create`, `mf_event_ring_destroy`, `mf_event_ring_push`, `mf_event_ring_pop`, `mf_event_ring_len` (Zig: `concurrent.SpscRing(T, cap_pow2)`, `concurrent.TripleBuffer(T)`).
- **`MfJobPool`**: `MfJobFn`, `MfParallelRangeFn`, `mf_jobpool_create`, `mf_jobpool_destroy`, `mf_jobpool_submit`, `mf_jobpool_wait_idle`, `mf_jobpool_worker_count`, `mf_job_pool_parallel_for`.
- **`MfMpscQueue`** (128B-aligned Vyukov MPSC): `MfMpscMsg`, `mf_mpsc_create`, `mf_mpsc_destroy`, `mf_mpsc_push`, `mf_mpsc_pop`, `mf_mpsc_len`, `mf_mpsc_capacity`.

### Chase-Lev Work-Stealing Deque, O(N) LSD Radix Sort & NEON Exclusive Prefix Scans
- Types: `MfWorkStealingDeque` (opaque C struct; Zig generic `concurrent.WorkStealingDeque(T, cap_pow2)` with `pushBottom`, `popBottom`, `stealOnce`, `steal`, `len`, `capacity`).

| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `MfWorkStealingDeque *mf_wsdeque_create(void)` | `WorkStealingDeque` | Create 128-byte cache-line-aligned Chase-Lev bounded lock-free work-stealing deque |
| `void mf_wsdeque_destroy(MfWorkStealingDeque *dq)` | `WorkStealingDeque` | Destroy deque (safe on `NULL`) |
| `bool mf_wsdeque_push(MfWorkStealingDeque *dq, uint64_t item)` | `WorkStealingDeque.pushBottom` | Owner-only LIFO push at bottom (`false` if full) |
| `bool mf_wsdeque_pop(MfWorkStealingDeque *dq, uint64_t *out_item)` | `WorkStealingDeque.popBottom` | Owner-only LIFO pop from bottom (`false` if empty or lost race to stealer) |
| `bool mf_wsdeque_steal(MfWorkStealingDeque *dq, uint64_t *out_item)` | `WorkStealingDeque.steal` | Thread-safe multi-stealer FIFO steal from top (`false` if empty) |
| `size_t mf_wsdeque_len(const MfWorkStealingDeque *dq)` | `WorkStealingDeque.len` | Approximate number of items currently queued |
| `size_t mf_wsdeque_capacity(const MfWorkStealingDeque *dq)` | `WorkStealingDeque.capacity` | Fixed power-of-2 capacity of the deque |
| `void mf_radix_sort_u32_pairs(uint32_t *keys, uint32_t *payloads, size_t count, uint32_t *scratch_keys, uint32_t *scratch_payloads)` | `concurrent.radixSortU32Pairs` | Zero-alloc 4-pass 8-bit skip-constant-byte O(N) stable LSD radix sort (`payloads`/`scratch_payloads` may be `NULL` for keys-only sort) |
| `float mf_scan_exclusive_f32(const float *input, float *output, size_t count)` | `concurrent.scanExclusiveF32` | Zero-alloc in-place-safe NEON exclusive prefix sum over `float`; returns total sum |
| `uint32_t mf_scan_exclusive_u32(const uint32_t *input, uint32_t *output, size_t count)` | `concurrent.scanExclusiveU32` | Zero-alloc in-place-safe NEON exclusive prefix sum over `uint32_t`; returns total sum |

---

## 13. Telemetry, Animation, Layout, UTF-8, Math, Accessibility & Platform

- **Telemetry (`include/mf_telemetry.h` / `src/telemetry.zig`)**: `mf_time_now_ns`, `MfFrameProfiler` (`mf_profiler_init`, `reset`, `begin_frame`, `end_frame`, `record_frame_ms`, `begin_span`, `end_span`, `stats`, `last_span_count`, `last_span`), and atomic `MfMemBudget` (`mf_mem_budget_init`, `track_alloc`, `track_free`, `record_bounds_fail`, `stats`, inline `mf_mem_budget_has_leaks(b)`).
- **Animation & Scroll Physics (`include/mf_anim.h` / `src/anim.zig`)**: Constructors & presets (`mf_spring1d_make`, `mf_spring2d_make`, `mf_spring_snappy/smooth/bouncy/gentle/stiff`), `mf_spring_critical_step`, `mf_spring_step`, `mf_spring2d_step`, `mf_smooth_damp`, `mf_spring_settled`, `mf_spring2d_settled`, `MfScrollPhysics`, `MfScrollView` (incl. inline `mf_scroll_view_max_x`, `mf_scroll_view_max_y`), `mf_ease`, `mf_cubic_bezier`, `mf_catmull_rom`, `mf_stagger_progress`, `MfTimeline`, `MfShake`, `MfRipplePool`, `MfParticlePool`.
- **Rect Layout & Virtualization (`include/mf_layout.h` / `src/layout.zig`)**: `mf_rect_inset/pad/split_top/split_bottom/split_left/split_right/center/snap_pixel/fit_aspect/intersects/intersection`, inline helpers `mf_rect_is_empty`, `mf_rect_contains`, `mf_rect_union`, `mf_layout_hstack/vstack/grid_cell/virtual_range/split_pane`, Zig `layout.UndoStack(T, cap)`.
- **UTF-8, Math, Accessibility & Platform (`mf_utf8.h`, `mf_math.h`, `mf_a11y.h`, `mf_platform.h`)**:
  - UTF-8/BiDi: `mf_cp_is_arabic/arabic_mark/rtl/combining/emoji`, `mf_utf8_analyze`, `mf_utf8_is_ascii`, `mf_utf8_prev_cluster`, `mf_utf8_next_cluster`, `mf_utf8_truncate_clusters`, `mf_utf8_bidi_isolate`.
  - Adaptive Math: `mf_arena_*` (incl. inline `mf_arena_used`, `mf_arena_remaining`), `mf_kalman_*`, `mf_beta_*`, `mf_wls_fit`, `mf_ring_*` (incl. inline `mf_ring_reset`), `mf_utf8_to_utf32`, `mf_utf32_to_utf8`, `mf_fnv1a`.
  - Accessibility: `mf_a11y_*` (256-node tree, incl. inline `mf_a11y_get_node`, `mf_a11y_is_focused`), `mf_a11y_query_os_prefs`, `mf_a11y_announce`.
  - macOS Platform: `mf_clipboard_set/get`, `mf_haptic_perform`, `mf_cursor_set`, `mf_os_is_dark_mode`, `mf_file_write_atomic`, `mf_dialog_open_file/save_file`.

---

## 14. Metal GPU Context (`include/mf_metal.h` / `src/mf_metal.m`, `src/mf_shaders.metal`)

### Material Modes (`MfMaterialMode`)
| ID | Enum | Description |
|---|---|---|
| `0` | `MF_MAT_FLAT` | Crisp flat rounded rect with optional antialiased border |
| `1` | `MF_MAT_GRADIENT_V` / `MF_MAT_GRAD_V` | Vertical top-to-bottom perceptual Oklab gradient (`fill` → `secondary`) + IGN micro-dither |
| `2` | `MF_MAT_GRADIENT_H` / `MF_MAT_GRAD_H` | Horizontal left-to-right perceptual Oklab gradient + IGN micro-dither |
| `3` | `MF_MAT_BEVEL_KEY` | Sculpted concave bevel + top specular rim |
| `4` | `MF_MAT_ALUMINUM` | Anodized unibody aluminum sheen |
| `5` | `MF_MAT_GLASS` | Frosted glass highlight + inner luminous rim |
| `6` | `MF_MAT_HALO_PULSE` | Breathing exponential spotlight halo |
| `7` | `MF_MAT_SHADOW` | Analytic soft Gaussian-like elevation drop shadow |
| `8` | `MF_MAT_RADIAL_RING` | GPU SDF circular progress arc (`extra.x` = progress `0..1`, `extra.y` = ring width) |
| `9` | `MF_MAT_SHIMMER` | Animated diagonal specular shimmer bar |
| `10` | `MF_MAT_AURORA` / `MF_SDF_AURORA` | 4-corner iridescent perceptual Oklab aurora mesh gradient + IGN micro-dither (`extra.x` = phase) |
| `11` | `MF_MAT_SPECTRUM_RING` / `MF_SDF_SPECTRUM_RING` | Concentric radial harmonic/sonar ring (`extra` = energy, phase, thickness, harmonics) |
| `12` | `MF_MAT_BLUEPRINT_GRID` / `MF_SDF_BLUEPRINT_GRID` | Analytic pixel-crisp CAD dot/crosshair/grid (`extra` = spacing, scrollX, scrollY, style) |
| `13` | `MF_MAT_BACKDROP_BLUR` / `MF_SDF_BACKDROP_BLUR` | Real-time half-res Dual-Kawase GPU backdrop blur (`extra.x` = blurStrength, `extra.y` = satBoost; 0.00ms when unused) |
| `14` | `MF_MAT_SQUIGGLE` / `MF_SDF_SQUIGGLE` | Analytical sine-wave diagnostic underline (`extra` = wavelength, amplitude, thickness, phase) |
| `15` | `MF_MAT_OKLCH_WHEEL` / `MF_SDF_OKLCH_WHEEL` | Analytical GPU OKLCH perceptual color wheel / hue-chroma disc (`extra` = `L`, `maxC`, `hueDeg`, `style`: `0`=full disc, `1`=hue ring + swatch, `2`=annular hue ring) + selection reticle & IGN dither |

### Types, Telemetry & Helpers
- `MF_MAX_CLIP_STACK` (`16`), `MF_MAX_POINTER_SAMPLES` (`64`), `MfFontKind` (`MF_FONT_SANS`, `MF_FONT_MONO`, `MF_FONT_ROUNDED`, `MF_FONT_ARABIC`), `MfTextAlign` (`MF_ALIGN_LEFT`, `MF_ALIGN_CENTER`, `MF_ALIGN_RIGHT`), `MfRectStyle`, `mf_rgba(hex, a)`, `mf_no_clip()`.
- `MfPointerSample` (`float x, y, pressure; uint8_t kind; /* 0=move, 1=down, 2=drag, 3=up */ uint8_t _pad[3];`).
- `MfVecVertex` (`simd_float2 pos; float edgeAA; float _pad; simd_float4 color;` — 32-byte aligned, ABI-identical to `MfCanvasVert`) + `mf_vec_vertex(pos, color, edgeAA)`.
- `MFMetalStats`: GPU/CPU timing, primitive/draw/cull counts, CoreText LRU cache metrics, frame arena bytes, 2048×2048 R8 Glyph Atlas metrics, 2D Vector Mesh counts (`vecVertices`, `vecTriangles`, `vecDrawCalls`), and `unbalancedClipPops`; C helper `MFMetalStats mf_metal_get_stats(MFMetalContext *ctx);`.
- `@protocol MFMetalSceneDelegate` (`metalContext:updateAndDrawWithDt:time:`, optional `mouseDownAt:`, `mouseDownAt:pressure:`, `mouseDraggedAt:`, `mouseDraggedAt:pressure:`, `mouseUpAt:`, `mouseMovedAt:`, `scrollDeltaY:at:`, `keyDownWithEvent:`) and `@interface MFMetalView : MTKView` (`metalContext`, `MfA11yTree *a11yTree`, `acceptsFirstMouse:` → `YES`).

### `MFMetalContext` Methods & Memory Controls
- **Lifecycle, Coalesced Pointer Input & GPU/VRAM Introspection**: `initWithView:`, `wake`, `clearMouseDown`, `pointerSamples:`, properties (`delegate`, `view`, `device`, `viewportWidth`, `viewportHeight`, `backingScale`, `lastFrameMs`, `smoothedFps`, `clearColor`, `mousePos`, `mouseDown`, `lastPointerPressure`, `stats`), plus lazy memory & cache-management API:
  - `@property (nonatomic, readonly) size_t textCacheBytes;` — current CoreText BGRA8 texture cache VRAM usage in bytes
  - `@property (nonatomic, assign) size_t textCacheMaxBytes;` — LRU eviction cap for CoreText texture cache (default 16 MB)
  - `@property (nonatomic, readonly) size_t gpuBufferBytes;` — live bytes allocated across lazy grow-on-demand triple-buffered MTLBuffers (0 B at init)
  - `@property (nonatomic, readonly) BOOL hasBlurTargets;` — whether lazy Dual-Kawase blur render targets are currently resident
  - `- (void)purgeTextCache;` — evict all cached CoreText textures immediately
  - `- (void)releaseUnusedTargets;` — release lazy Dual-Kawase blur textures immediately (also auto-released after 120 idle frames)
- **Hardware Scissor & Rounded-Corner SDF Clipping Stack**: `pushClipRect:`, `popClipRect`, `pushRoundedClipRect:radius:`, `popRoundedClipRect`, `currentClipRect`, `currentClipRadius`.
- **SDF, OKLCH Wheel, Dual-Kawase Blur, Lines & Particle Primitives**:
  - `- (void)drawRect:(simd_float4)rect style:(MfRectStyle)style clip:(simd_float4)clip overlay:(BOOL)overlay;`
  - `- (void)drawRoundedRect:(simd_float4)rect fill:(simd_float4)fill border:(simd_float4)border radius:(float)rad borderWidth:(float)bw clip:(simd_float4)clip overlay:(BOOL)overlay;`
  - `- (void)drawElevatedCard:(simd_float4)rect fill:(simd_float4)fill border:(simd_float4)border radius:(float)rad elevation:(float)elev dark:(BOOL)dark clip:(simd_float4)clip overlay:(BOOL)overlay;`
  - `- (void)drawRadialRing:(simd_float4)rect progress:(float)progress01 ringWidth:(float)rw trackColor:(simd_float4)track fillColor:(simd_float4)fill clip:(simd_float4)clip overlay:(BOOL)overlay;`
  - `- (void)drawOklchWheel:(simd_float4)rect lightness:(float)L maxChroma:(float)maxC selectedHue:(float)hueDeg style:(float)wheelStyle clip:(simd_float4)clip overlay:(BOOL)overlay;`
  - `- (void)drawBackdropBlurRect:(simd_float4)rect radius:(float)radius tint:(simd_float4)tint blurStrength:(float)blurStrength;`
  - `- (void)drawLineFrom:(simd_float2)p0 to:(simd_float2)p1 color:(simd_float4)color thickness:(float)thick dashed:(float)dashPeriod flowSpeed:(float)flowSpeed overlay:(BOOL)overlay;`
  - `- (void)drawQuadBezierP0:(simd_float2)p0 p1:(simd_float2)p1 p2:(simd_float2)p2 color:(simd_float4)color thickness:(float)thick segments:(int)segs dashed:(float)dashPeriod flowSpeed:(float)flowSpeed overlay:(BOOL)overlay;`
  - `- (void)drawRipplePool:(const MfRipplePool *)pool overlay:(BOOL)overlay;`
  - `- (void)drawParticlePool:(const MfParticlePool *)pool overlay:(BOOL)overlay;`
- **Single-Draw-Call 2D Vector Triangle Mesh Pipeline**: `drawTriangles:vertexCount:indices:indexCount:`, `drawOverlayTriangles:vertexCount:indices:indexCount:`, `drawConvexPolygon:count:color:`, `drawSmoothPolyline:count:thickness:color:closed:`.
- **Hybrid Instanced Glyph Atlas + Retina CoreText LRU Text Engine**: `measureTextWidth:font:size:bold:`, `drawText:x:y:align:font:size:bold:color:alpha:clip:overlay:`, `drawTextClipped:x:y:maxWidth:font:size:bold:color:alpha:overlay:`.
- **GPU Image Texture Cache (`RGBA8` / `CGImage` / `NSImage` / File)**: `createImageFromRGBA8:width:height:`, `createImageFromCGImage:`, `createImageFromNSImage:`, `loadImageFromFile:`, `releaseImage:`, `imageSizeForId:outWidth:outHeight:`, `textureForImageId:`.
- **Ordered General CSS GPU Pipeline Submission**: `submitCssBox:blendMode:overlay:`, `submitCssImage:texture:blendMode:overlay:`, `submitCssImage:imageId:blendMode:overlay:`, `submitCssBackdrop:blurPx:overlay:`.
- **Visual Regression Testing**: `renderSnapshotToPng:width:height:dt:time:`.

---

## 15. Immediate-Mode Native UI Kit (`include/mf_ui.h` / `src/mf_ui.m`)

- **Constants, Structs & C Helpers**: `MF_UI_MAX_WIDGET_STATES` (`512`), `MF_UI_WIDGET_HASH_SIZE` (`1024`), `MF_UI_MAX_SCROLL_STATES` (`32`), `MF_UI_MAX_TOASTS` (`4`), `MfTheme`, `mf_theme_light`, `mf_theme_dark`, `mf_ui_color_mix`, `mf_ui_fuzzy_match`, `MfButtonVariant`, `MfWidgetAnimState`, `MfToast`, `MfTextInputState`, `MfScrollAreaInfo`, `MfVirtualListInfo`, `MfVirtualRowResult`, `mf_virtual_list_row_rect`, `MfCommandItem`, `MfCommandPaletteState`, `MfKeymapMatch`, `MfCodeEditorConfig`, `MfCodeEditorResult`, `mf_code_editor_config_default`, `MfFlexTextMeasureCtx`, `mf_ui_flex_measure_text`, `MfBoxStyle`, `mf_box_style_from_theme`, `MfLineChartSeries`, `MfOhlcCandle`, `MfDonutItem`, `MfNodeGraphResult`, `MfCanvasWidgetResult`.
- **Lifecycle, Input Routing & Lazy Scratch Memory**: `initWithMetalContext:`, `beginFrameWithDt:`, `endFrame`, `syncOsAccessibilityPrefs`, `announce:`, `scratchMemoryBytes` (readonly live bytes of lazy canvas/vector/chart/FFT/code-editor scratch buffers, 0 B upfront), `releaseScratchBuffers` (frees lazy scratch buffers on demand), `onMouseDownAt:` / `onMouseDownAt:pressure:`, `onMouseDraggedAt:` / `onMouseDraggedAt:pressure:`, `onMouseUpAt:`, `onMouseMovedAt:`, `onScrollEvent:at:`, `onScrollDeltaY:at:` / `onScrollDeltaX:deltaY:at:`, `onKeyDown:`, `pointerSamples:`.
- **Any-Style Design Tokens & Safety Badge**: `applyStylePreset:`, `applyThemeSpec:`, `pushStyle:`, `popStyle`, `currentStyle`, `styledBox:spec:`, `safetyBadge:`.
- **SVG, Charts, FFT, Node-Graph & Drawing Canvas**: `svgIcon:rect:color:strokeWidth:`, `svgPath:viewBox:rect:fill:stroke:strokeWidth:`, `svgDoc:rect:`, `lineChart:rect:title:series:seriesCount:`, `candlestickChart:rect:title:candles:count:`, `donutChart:rect:title:items:count:innerRatio:`, `spectrumAnalyzer:rect:title:colorLow:colorHigh:`, `nodeGraph:rect:graph:`, `drawingCanvas:rect:canvas:brush:showGrid:`.
- **Core Controls, Code Editor, Flexbox, Virtualization & Overlays**: `button:rect:variant:`, `toggle:id:rect:value:`, `slider:id:rect:value:min:max:format:`, `segmentedControl:rect:labels:count:selected:`, `accordionHeader:id:rect:expanded:animProgress:`, `dropdownButton:id:rect:items:selectedIndex:inView:`, `textInput:id:rect:state:`, `badge:x:y:colorHex:`, `progressBar:progress:shimmer:color:`, `radialProgress:progress:label:color:`, `sparkline:values:count:color:fillArea:`, `barChart:values:labels:count:color:`, `oscilloscope:title:color:`, `perfHud:profiler:stats:`, `codeEditor:rect:buffer:config:scroll:`, `codeEditor:rect:buffer:lang:scroll:focused:`, `flexReset`, `flexAddNode:parent:`, `flexSolveRoot:width:height:`, `flexSolveRoot:origin:width:height:`, `flexRectForNode:`, `dispatchKeymap:context:outAction:`, `chordIndicator:` / `chordIndicator:at:`, `beginScrollArea:...` / `endScrollArea`, `beginVirtualList:...` / `virtualListRow:...` / `endVirtualList`, `splitDivider:...`, `beginCommandPalette:...` / `endCommandPalette`, `card:title:elevation:`, `beginDrawer:...` / `endDrawer`, `beginModal:...` / `endModal`, `pushToast:accentHex:duration:` / `drawToasts`, `setTooltip:forRect:` / `drawActiveTooltip`.

---

## 16. General CSS Styling, Cascade, Grid Level 2, Typography & Animation Engine (`include/mf_css.h` / `src/css*.zig`)

Zero-GC, strictly bounded CSS engine covering Colors (OKLCH/Oklab/RGBA/Hex), Typography & Knuth-Plass line breaking, CSS Grid Level 2, Positioning, 3D Projective Transforms, Filters, Backdrop Blur, Cascade & Web-Parity Selectors (multi-level `A B` descendant & `A > B` direct-child combinators, `:first-child`, `:last-child`, `:nth-child(odd|even|N|An+B)`, `:empty`, `:not(...)`, `[attr]` & `[attr="val"]` attribute selectors), Custom Properties (`var(--token)`), `@media`, `@keyframes`, and Spring/Cubic-Bezier transitions. Compile-time `MF_CSS_STATIC_ASSERT` guards lock C/Zig ABI parity across 24 structs (including `offsetof(MfCssAnimator, reduced_motion) == 0`).

### Core Constants & Structs
- `MF_CSS_MAX_NODES` (`1024`), `MF_CSS_MAX_TEMPLATE_TRACKS` (`16`), `MF_CSS_MAX_RESOLVED_TRACKS` (`64`), `MF_CSS_MAX_GRADIENT_STOPS` (`8`), `MF_CSS_MAX_SHADOWS` (`4`), `MF_CSS_MAX_TRANSFORM_OPS` (`8`), `MF_CSS_MAX_TRANSITIONS` (`4`), `MF_CSS_MAX_KEYFRAMES` (`8`), `MF_CSS_MAX_GRID_AREAS` (`16`), `MF_CSS_MAX_CUSTOM_PROPS` (`64`), `MF_CSS_MAX_RULES` (`128`), `MF_CSS_MAX_ANIM_SLOTS` (`256`), `MF_CSS_MAX_KEYFRAME_DEFS` (`32`), `MF_CSS_MAX_LINES` (`128`), `MF_CSS_SHEET_PAYLOAD_CAP` (`65536`), `MF_CSS_MAX_ANIM_SNAPS` (`192`), `MF_CSS_MAX_ANIM_XFORMS` (`64`), `MF_CSS_MAX_ANIM_GRADS` (`48`), `MF_CSS_MAX_ANIM_SHADOWS` (`48`), `MF_CSS_ANIM_NO_SLOT` (`0xFFFFu`).
- Key types: `MfCssEnv` (32 B), `MfCssColor` (40 B), `MfCssLength` (16 B), `MfCssTrackSize` (36 B), `MfCssGridTemplate` (624 B), `MfCssTypography` (256 B), `MfCssGradient` (392 B), `MfCssBgImage` (92 B), `MfCssTransform` (560 B), `MfCssStyle` (4,040 B), `MfCssRule` (4,080 B), `MfCssRuleHeader` (72 B, with `not_hash`, `pseudo_flags`, `ext_sel_len`, `nth_a`, `nth_b`, `not_state_mask`), `MfCssStyleSheet` (79,376 B / 77.5 KiB sparse-bytecode + combinator arena), `MfCssAnimSnap` (728 B), `MfCssShadowList` (244 B), `MfCssKeyframes` (216 B), `MfCssAnimSlot` (72 B), `MfCssAnimator` (231,856 B pooled animator), `MfCssTree` (opaque, 346,800 B with refcounted COW style interning), `MfCssLayoutResult` (228 B), `MfCssPaintItem`, `MfCssLineBreakResult` (2,576 B).

### Functions
| C-ABI Group | Key Functions | Purpose |
|---|---|---|
| **Colors & Lengths** | `mf_css_color_hex`, `mf_css_color_rgba`, `mf_css_color_oklch`, `mf_css_color_oklab`, `mf_css_color_parse`, `mf_css_color_parse_cstr`, `mf_css_color_mix`, `mf_css_length_resolve`, `mf_css_env_default` | Perceptual OKLCH/Oklab/sRGB/Hex color parsing (CSS4 `none`, `grad`, scientific notation), Halley gamut-safe blending, and responsive unit resolution (`px`/`%`/`em`/`rem`/`vw`/`vh`/`fr`/`calc`/`min`/`max`/`clamp`) |
| **Style & Cascade** | `mf_css_style_default`, `mf_css_style_inherit`, `mf_css_style_merge`, `mf_css_style_lerp`, `mf_css_sheet_init`, `mf_css_sheet_add_rule`, `mf_css_sheet_set_var_{color,length,scalar}`, `mf_css_sheet_get_var_{color,length,scalar}`, `mf_css_sheet_memory_bytes`, `mf_css_sheet_resolve`, `mf_css_parse_stylesheet`, `mf_css_parse_stylesheet_cstr`, `mf_css_parse_declarations`, `mf_css_parse_declarations_cstr` | Zero-GC sparse-bytecode stylesheet & inline CSS parsing with fine-grained `SubProp` cascade masks (no shorthand clobbering), multi-level `A B` / `A > B` combinator & structural/attribute/`:not(...)` specificity resolution, `:root` custom properties, nested `@media`, and `@keyframes` registration |
| **Style Setter Helpers** | `mf_css_set_size`, `mf_css_set_padding_all`, `mf_css_set_padding`, `mf_css_set_margin_all`, `mf_css_set_margin`, `mf_css_set_inset`, `mf_css_set_gap`, `mf_css_set_overflow`, `mf_css_set_z_index`, `mf_css_set_bg_color`, `mf_css_set_color`, `mf_css_set_font_size`, `mf_css_set_border_all`, `mf_css_set_radius_all`, `mf_css_set_radius`, `mf_css_set_grid_area` | Ergonomic inline C setters that update both style fields and `explicit_mask` |
| **3D Transforms & Filters** | `mf_css_mat4_identity`, `mf_css_mat4_mul`, `mf_css_mat4_invert`, `mf_css_mat4_eval_transforms`, `mf_css_mat4_project_point`, `mf_css_mat4_decompose`, `mf_css_mat4_slerp`, `mf_css_filter_compose_matrix` | 4×4 projective transform evaluation, Thomas decomposition + quaternion SLERP (`0.11–0.13 µs/op`), inverse hit-testing, and composed 4×4 GPU filter matrices |
| **Knuth-Plass Typography** | `mf_css_break_lines`, `mf_css_break_lines_cstr`, `mf_css_transform_text` | Optimal DP line breaking, `pre`/`pre-wrap`/`pre-line` preservation, automatic word & UTF-8 grapheme mid-word breaking, justification glue, ellipsis truncation, and `-webkit-line-clamp` |
| **Animation Engine** | `mf_css_animator_create/destroy/init`, `mf_css_animator_set_reduced_motion`, `mf_css_animator_is_reduced_motion`, `mf_css_animator_memory_bytes`, `mf_css_animator_register_keyframes`, `mf_css_eval_timing`, `mf_css_animator_update_node`, `mf_css_animator_end_frame` | Pooled 232 KB animator with analytical springs, cubic-bezier, stepped easings, property-filtered transitions, C1 retargeting, `@keyframes`, and automatic 0% idle detection |
| **Grid Level 2 & Tree** | `mf_css_tree_create/destroy/reset`, `mf_css_tree_set_env`, `mf_css_tree_add_node`, `mf_css_tree_set_style`, `mf_css_tree_get_style`, `mf_css_tree_get_computed_style`, `mf_css_tree_set_text`, `mf_css_tree_set_text_cstr`, `mf_css_tree_get_text`, `mf_css_tree_set_measure_fn`, `mf_css_tree_solve`, `mf_css_tree_solve_at`, `mf_css_tree_get_layout`, `mf_css_tree_paint_order`, `mf_css_tree_hit_test`, `mf_css_tree_node_count`, `mf_css_tree_unique_style_count`, `mf_css_tree_memory_bytes` | Content-addressed COW style-interned CSS Grid L2 tree (`346,800` B) + positioning + stacking-context paint order + projective 3D hit-testing |

---

## 17. Zero-GC HTML/CSS DOM & W3C Event Runtime (`include/mf_dom.h` / `src/dom.zig`, `src/css_parser.zig`)

Declarative HTML5-style DOM tree backed by a compact pooled SoA Zig arena (`MF_DOM_MAX_NODES = 512`, `MF_DOM_MAX_ATTACHMENTS = 32`, `MF_DOM_MAX_SIGNAL_BINDINGS = 64`; `591,536` B / `577.7 KiB` base `Dom`, `152` B `DomNode`, lazy `CssAnimator`, tiered 64 B / 512 B NUL-terminated slabs) exposing **115 `mf_dom_*` functions** and **61 element tags** (43 standard HTML tags `0..42` + 18 `<mf-*>` native tool & overlay tags `43..60`). Compile-time `MF_CSS_STATIC_ASSERT(sizeof(MfDomEvent) == 44)` locks event ABI parity.

### Constants, Tags, Events & Keys
- **Constants**: `MF_DOM_INVALID` (`0xFFFFFFFFu`), `MF_DOM_MAX_NODES` (`512`), `MF_DOM_MAX_ATTACHMENTS` (`32`), `MF_DOM_MAX_SIGNAL_BINDINGS` (`64`).
- **`MfDomTag` (`0..42` HTML Elements)**:
  - Structure & Layout (`0..9`): `MF_TAG_DIV`, `SECTION`, `HEADER`, `FOOTER`, `MAIN`, `NAV`, `ASIDE`, `ARTICLE`, `SPAN`, `SCROLL`.
  - Typography (`10..24`): `MF_TAG_H1`..`H6`, `P`, `LABEL`, `STRONG`, `EM`, `CODE`, `PRE`, `BLOCKQUOTE`, `SMALL`, `HR`.
  - Interactive Controls (`25..33`): `MF_TAG_BUTTON`, `A`, `INPUT`, `TEXTAREA`, `CHECKBOX`, `SWITCH`, `SLIDER`, `PROGRESS`, `BADGE`.
  - Lists, Tables & Media (`34..42`): `MF_TAG_UL`, `OL`, `LI`, `TABLE`, `TR`, `TH`, `TD`, `IMG`, `CANVAS`.
- **`MfDomTag` (`43..60` MetalForge `<mf-*>` Native Tool & Overlay Elements — 18 Tags)**:
  - `MF_TAG_MF_SVG` (`43`, `<mf-svg>`), `MF_TAG_MF_CANVAS` (`44`, `<mf-canvas>`), `MF_TAG_MF_CHART` (`45`, `<mf-chart>`), `MF_TAG_MF_SPECTRUM` (`46`, `<mf-spectrum>`), `MF_TAG_MF_OSCILLOSCOPE` (`47`, `<mf-oscilloscope>`), `MF_TAG_MF_NODE_GRAPH` (`48`, `<mf-node-graph>`), `MF_TAG_MF_CODE_EDITOR` (`49`, `<mf-code-editor>`), `MF_TAG_MF_COLOR_WHEEL` (`50`, `<mf-color-wheel>`), `MF_TAG_MF_XPBD` (`51`, `<mf-xpbd>`), `MF_TAG_MF_PARTICLES` (`52`, `<mf-particles>`), `MF_TAG_MF_SPLIT_PANE` (`53`, `<mf-split-pane>`), `MF_TAG_MF_VIRTUAL_LIST` (`54`, `<mf-virtual-list>`), `MF_TAG_MF_PERF_HUD` (`55`, `<mf-perf-hud>`), `MF_TAG_MF_SAFETY_BADGE` (`56`, `<mf-safety-badge>`), `MF_TAG_MF_MODAL` (`57`, `<mf-modal>`), `MF_TAG_MF_DRAWER` (`58`, `<mf-drawer>`), `MF_TAG_MF_TOAST` (`59`, `<mf-toast>`), `MF_TAG_MF_PALETTE` (`60`, `<mf-palette>`).
- **`MfDomEventKind` (`0..11`)**: `MF_EVT_CLICK`, `MF_EVT_MOUSE_DOWN`, `MF_EVT_MOUSE_UP`, `MF_EVT_MOUSE_ENTER`, `MF_EVT_MOUSE_LEAVE`, `MF_EVT_HOVER`, `MF_EVT_FOCUS`, `MF_EVT_BLUR`, `MF_EVT_INPUT`, `MF_EVT_CHANGE`, `MF_EVT_KEY_DOWN`, `MF_EVT_SCROLL`.
- **`MfDomKeyCode`**: `MF_DOM_KEY_NONE` (`0`), `MF_DOM_KEY_BACKSPACE` (`8`), `MF_DOM_KEY_TAB` (`9`), `MF_DOM_KEY_ENTER` (`13`), `MF_DOM_KEY_ESCAPE` (`27`), `MF_DOM_KEY_SPACE` (`32`), `MF_DOM_KEY_LEFT` (`123`), `MF_DOM_KEY_RIGHT` (`124`), `MF_DOM_KEY_DOWN` (`125`), `MF_DOM_KEY_UP` (`126`).
- **Types & Callbacks**: `MfDom` (opaque), `MfDomEvent` (`44` B), `MfDomEventFn`, `MfDomImageResolverFn`, `MfDomMeasureHookFn`, `MfDomNodeDataDtorFn` (`void (*)(void *ptr)`).

### Core & Unified DOM Functions (`115` Total)
| Group | C-ABI Functions | Purpose |
|---|---|---|
| **1. Lifecycle, CSS & HTML (`9`)** | `mf_dom_create`, `mf_dom_destroy`, `mf_dom_clear`, `mf_dom_load_css`, `mf_dom_load_css_cstr`, `mf_dom_set_image_resolver`, `mf_dom_set_measure_hook`, `mf_dom_mount_html`, `mf_dom_mount_html_cstr` | Pooled SoA arena lifecycle, stylesheet loading (`@media`/`@keyframes`/combinators/structural/attr selectors), hooks, and declarative HTML mounting (incl. `<style>`, `<!DOCTYPE>`, entities, `<mf-*>`) |
| **2. Tree, Styles, Controls, Scroll & Queries (`57`)** | `mf_dom_create_element`, `append_child`, `insert_before`, `remove_node`, `clear_children`, `set_inner_html`, `set_inner_html_cstr`, `clone_node`, `root`, `node_count`, `live_node_count`, `memory_bytes`, `get_tag`, `parent`, `first_child`, `next_sibling`, `set_id`, `get_id`, `add_class`, `remove_class`, `toggle_class`, `has_class`, `set_attr`, `get_attr`, `remove_attr`, `set_text`, `set_text_cstr`, `get_text`, `set_inline_css`, `set_inline_css_cstr`, `set_style`, `get_inline_style`, `get_computed_style`, `set_image`, `add_grid_area`, `set_value_str`, `set_value_cstr`, `get_value_str`, `set_placeholder`, `get_placeholder`, `set_value_f32`, `get_value_f32`, `set_range`, `get_range`, `set_checked`, `is_checked`, `set_disabled`, `is_disabled`, `set_scroll`, `get_scroll`, `scroll_into_view`, `get_state_flags`, `get_by_id`, `query_selector`, `query_selector_all`, `matches`, `closest` | Zero-GC dynamic DOM mutation, `innerHTML` replacement, shallow/deep template cloning, style inspection, interactive controls, `scroll_into_view`, O(1) ID lookup, and full combinator/structural/attribute/`:not(...)` selector queries (`query_selector*`, `matches`, `closest`) |
| **3. W3C Events, Focus & Dispatch (`12`)** | `mf_dom_on`, `mf_dom_off`, `mf_dom_emit`, `mf_dom_focus`, `mf_dom_focused_node`, `mf_dom_hovered_node`, `mf_dom_dispatch_mouse_move`, `mf_dom_dispatch_mouse_down`, `mf_dom_dispatch_mouse_up`, `mf_dom_dispatch_scroll`, `mf_dom_dispatch_key`, `mf_dom_dispatch_key_cstr` | W3C bubbling callbacks (`MfDomEventFn`), synthetic event emission (`mf_dom_emit`), keyboard focus management, scroll chaining, and macOS PUA key filtering |
| **4. Layout & Subsystems (`10`)** | `mf_dom_set_env`, `mf_dom_update_and_layout`, `mf_dom_update_and_layout_in_rect`, `mf_dom_get_layout`, `mf_dom_hit_test`, `mf_dom_get_css_tree`, `mf_dom_get_animator`, `mf_dom_get_stylesheet`, `mf_dom_css_node_for_dom`, `mf_dom_dom_node_for_css` | Full cascade + lazy animation + CSS Grid L2 solve (viewport or embedded sub-rect), projective hit-testing, and CSS engine accessors |
| **5. Node Attachments (`3`)** | `mf_dom_set_node_data`, `mf_dom_get_node_data`, `mf_dom_get_node_data_kind` | Compact 32-slot zero-leak attachment registry (`MF_DOM_MAX_ATTACHMENTS = 32`); invokes `dtor(ptr)` automatically on overwrite, detach (`NULL`), `remove_node`, `clear_children`, `clear`, and `destroy` |
| **6. Layout Builders (`7`)** | `mf_dom_set_grid_layout`, `mf_dom_set_stack_layout`, `mf_dom_set_grid_item`, `mf_dom_set_position`, `mf_dom_set_size`, `mf_dom_set_spacing`, `mf_dom_set_visibility` | Programmatic CSS Grid, vertical/horizontal stack, grid line placement, `NAN`-auto positioning/spacing, CSS size strings, and visibility/opacity builders |
| **7. Animation, Springs & Keyframes (`7`)** | `mf_dom_set_transition`, `mf_dom_spring_transition`, `mf_dom_register_keyframes`, `mf_dom_play_animation`, `mf_dom_stop_animation`, `mf_dom_set_transform`, `mf_dom_set_reduced_motion` | Property-filtered CSS transitions, C1 analytical springs, named `@keyframes` registration & playback, 3D transforms, and reduced-motion toggle |
| **8. CSS Vars & OKLCH Themes (`4`)** | `mf_dom_set_var`, `mf_dom_apply_theme_spec`, `mf_dom_apply_theme_preset`, `mf_dom_apply_oklch_seed` | `:root` custom properties, Any-Style preset/spec injection (`--mf-{bg,surface,surface-alt,accent,text,text-muted,border,success,warning,danger,radius-sm,radius-md,radius-lg,border-width}`), and OKLCH seed + 11-step `--mf-tone-50..950` ramp |
| **9. Reactive Signals & A11y (`6`)** | `mf_dom_bind_signal_text`, `mf_dom_bind_signal_value`, `mf_dom_bind_signal_checked`, `mf_dom_unbind_signals`, `mf_dom_sync_signals`, `mf_dom_sync_a11y` | 64-slot dirty-only reactive signal-to-DOM bindings (`text` with prefix/suffix, `value_f32`, `checked`) and full visible-tree macOS VoiceOver `MfA11yTree` sync (`id = dom_node_id + 1`) |

---

## 17a. Unified DOM Subsystems & Native Tools (`include/mf_dom_tools.h` / `src/dom_tools.zig`)

Exposes **287 unique `mf_dom_*` APIs** (**76** Zig C-ABI exports + **211** zero-overhead C `static inline` facades, **0** symbol collisions with `mf_dom.h` and `mf_dom_app.h` = **423** total `mf_dom_*` APIs) so complete native apps can be authored purely under the `mf_dom_*` namespace. All 9 heap-backed tool factories track allocations in `mf_mem_budget`; `mf_dom_platform_*` and `mf_dom_audio_{init,shutdown}` are `static inline` so pure-C binaries link cleanly against `libmetalforge_zig.a` without Cocoa/AudioToolbox unless called.

### Tool Attachment Kinds & Type-Safe Destructors
- **`MfDomToolKind` (`0..9`)**: `MF_DOM_TOOL_KIND_NONE` (`0`), `CANVAS` (`1`), `GRAPH` (`2`), `EDITOR` (`3`), `SVG` (`4`), `XPBD` (`5`), `PARTICLES` (`6`), `RIPPLES` (`7`), `SIGNALS` (`8`), `BVH` (`9`).
- **UB-Free `MfDomNodeDataDtorFn` Destructors (`9`)**: `mf_dom_bvh_dtor`, `mf_dom_xpbd_dtor`, `mf_dom_particles_dtor`, `mf_dom_ripples_dtor`, `mf_dom_canvas_dtor`, `mf_dom_graph_dtor`, `mf_dom_editor_dtor`, `mf_dom_svg_doc_dtor`, `mf_dom_signal_store_dtor`.

### Complete Unified Tool API Catalog (`287` Unique `mf_dom_*` Functions)
| Domain | Count | Functions (`mf_dom_*`) |
|---|---:|---|
| **0. Attachment Destructors** | 9 | `bvh_dtor`, `xpbd_dtor`, `particles_dtor`, `ripples_dtor`, `canvas_dtor`, `graph_dtor`, `editor_dtor`, `svg_doc_dtor`, `signal_store_dtor` |
| **1. Spatial 2D BVH** | 8 | `bvh_create`, `bvh_destroy`, `bvh_build_from_dom` (border_box, skips hidden/display:none), `bvh_build_from_dom_visual` (transformed visual_aabb), `bvh_build`, `bvh_query_rect`, `bvh_raycast`, `bvh_item_count` |
| **2. Physics & Motion Effects** | 24 | **XPBD (`10`)**: `xpbd_{create,destroy,reset_chain,impulse,step,sync_nodes,add_particle,add_constraint,set_bounds,pin}` (`sync_nodes` applies non-clobbering inline `transform: translate`) · **Particles (`6`)**: `particles_{create,destroy,burst,confetti,step,active_count}` · **Ripples (`5`)**: `ripples_{create,destroy,spawn,step,active_count}` · **Shake (`3`)**: `shake_{trigger,step,apply_node}` |
| **3a. GPU Drawing Canvas** | 18 | `canvas_{create,destroy,set_tool,set_color,set_brush_size,stroke_begin,stroke_point,stroke_end,undo,redo,export_svg,clear,seed_demo,stroke_count,zoom_at,pan_by,reset_view,tessellate_visible}` |
| **3b. DAG Node-Graph** | 11 | `graph_{create,destroy,add_node,add_port,add_edge,remove_edge,remove_node,topo_sort,sample_wire,hit_node,hit_port}` |
| **3c. Gap-Buffer Code Editor** | 17 | `editor_{create,destroy,set_text,set_text_cstr,get_text,insert,insert_cstr,delete_range,undo,redo,tokenize_line,find,len,line_count,set_cursor,navigate,state}` |
| **3d. Vector SVG** | 10 | `svg_doc_create`, `svg_doc_destroy`, `svg_parse_doc`, `svg_parse_doc_cstr`, `svg_parse_path`, `svg_icon_id` (case-insensitive `-`/`_` normalized lookup for all 32 icons), `svg_tessellate`, `svg_builtin_icon`, `svg_triangulate`, `svg_shape_flatten` |
| **3e. Charts, LTTB & FFT** | 6 | `chart_lttb`, `chart_fft`, `chart_nice_ticks`, `chart_hit_series`, `chart_donut_slices`, `chart_ohlc_bounds` |
| **3f. Reactive Signal Store** | 21 | `signal_store_create`, `signal_store_destroy`, `signal_create_f32`, `signal_set_f32`, `signal_get_f32`, `signal_flush`, `signal_store_create_f32`, `signal_store_set_f32`, `signal_store_get_f32`, `signal_store_flush`, `signal_create_i64`, `signal_set_i64`, `signal_get_i64`, `signal_create_bool`, `signal_set_bool`, `signal_get_bool`, `signal_create_computed`, `signal_add_dep`, `signal_subscribe`, `signal_unsubscribe`, `signal_destroy` |
| **4. Pro Audio DSP & Spectrum** | 27 | `audio_get_spectrum` (live scope → Hann Radix-2 FFT), `audio_init`, `audio_shutdown`, `audio_play_tone`, `audio_play_pluck`, `audio_play_fm`, `audio_play_pad`, `audio_play_sfx`, `audio_play_note`, `audio_set_eq`, `audio_set_reverb`, `audio_set_delay`, `audio_set_compressor`, `audio_set_bus_gain`, `audio_bus_meter`, `audio_set_master_gain`, `audio_set_muted`, `audio_is_muted`, `audio_load_wav`, `audio_play_sample`, `audio_stop_sample`, `audio_sample_is_valid`, `audio_get_scope`, `audio_sample_pool_free_frames`, `audio_generate_demo_wav`, `audio_render_offline`, `audio_reset_voices` |
| **5. OKLCH & Style Specs** | 15 | `oklch_to_srgb`, `oklch_to_linear_srgb`, `oklch_from_srgb`, `oklch_gamut_clip`, `oklch_mix`, `oklch_lerp`, `oklch_contrast_apca`, `oklch_contrast_wcag`, `oklch_ensure_contrast`, `oklch_tonal_ramp`, `oklch_palette_from_seed`, `style_preset_spec`, `style_from_oklch_seed`, `style_lerp`, `style_contrast_ratio` |
| **6. Chord Keymaps** | 9 | `keymap_init`, `keymap_bind_single`, `keymap_bind_chord`, `keymap_dispatch`, `keymap_set_timeout`, `keymap_unbind`, `keymap_cancel_pending`, `keymap_is_pending`, `keymap_format_chord` |
| **7. Virtual List & Split-Pane** | 3 | `vlist_visible_range`, `vlist_row_rect` (overflow-safe `f64` math), `layout_split_pane` |
| **8. Profiler & Safety** | 16 | `time_now_ns`, `profiler_init`, `profiler_reset`, `profiler_begin_frame`, `profiler_end_frame`, `profiler_record_frame_ms`, `profiler_begin_span`, `profiler_end_span`, `profiler_stats`, `profiler_last_span_count`, `profiler_last_span`, `safety_stats`, `safety_reset`, `safety_set_fault_callback`, `safety_record_fault`, `safety_track_resource` |
| **9. 128B Memory Engine** | 29 | `mem_budget_{init,track_alloc,track_free,stats,has_leaks}`, `mem_frame_arena_{init,destroy,alloc,flip,used}`, `mem_slab_pool_{create,destroy,alloc,get,free,verify,stats}`, `mem_sballoc_{init,create,destroy,alloc,free,verify,stats}`, `mem_intern_{create,destroy,cstr,get,count}` |
| **10. Lock-Free Concurrency** | 20 | `conc_radix_sort_u32_pairs`, `conc_scan_exclusive_{f32,u32}`, `conc_job_pool_{create,destroy,submit,wait_idle,parallel_for}`, `conc_mpsc_{create,destroy,push,pop,len}`, `conc_wsdeque_{init,create,destroy,push,pop,steal,len}` |
| **11. ARM64 NEON SIMD** | 7 | `simd_is_ascii`, `simd_dot_f32`, `simd_minmax_f32`, `simd_cull_rects`, `simd_color_lerp`, `simd_alpha_blend_batch`, `simd_hit_test_first` |
| **12. Geometry & One-Euro** | 9 | `geom_orient2d`, `geom_point_in_poly`, `geom_convex_hull`, `geom_simplify_rdp`, `geom_sdf_rounded_box`, `geom_sdf_segment`, `geom_sdf_smin`, `geom_one_euro_init`, `geom_one_euro_filter` |
| **13. Statistical Math** | 10 | `math_kalman_{init,update,stddev}`, `math_wls_fit`, `math_fnv1a`, `math_ring_{init,push,pop,mean,stddev}` (`ring_pop` compacts wrap-around live elements) |
| **14. UTF-8 BiDi & Clusters** | 7 | `utf8_analyze`, `utf8_codepoint_count`, `utf8_next_cluster`, `utf8_prev_cluster`, `utf8_is_ascii`, `utf8_truncate_clusters`, `utf8_bidi_isolate` |
| **15. macOS Platform (Inline)** | 8 | `platform_clipboard_{get,set}`, `platform_haptic`, `platform_cursor`, `platform_os_is_dark_mode`, `platform_file_write_atomic`, `platform_dialog_{open_file,save_file}` |
| **16. Version & ABI** | 3 | `version_string`, `abi_version`, `abi_is_compatible` |

---

## 17b. Pure-C11 Native macOS DOM Application Runtime (`include/mf_dom_app.h` / `src/mf_dom_app.m`)

100% pure-C11, C++17, and Objective-C ARC clean application runner (**21 `mf_dom_app_*` APIs**) that wraps `NSApplication`, `NSWindow`, `MFMetalView`, `MFMetalContext`, and `MFDomHost` with 0% idle sleep, KVO Dark/Light tracking, optional CoreAudio DSP lifecycle, VoiceOver `MfA11yTree` sync, reactive signal sync, owned GPU image lifecycle, chord keymaps, and offscreen Retina PNG snapshot rendering.

### Types & Callbacks
- `typedef struct MfDomApp MfDomApp;`
- `typedef void (*MfDomAppMountFn)(MfDomApp *app, MfDom *dom, void *userdata);`
- `typedef void (*MfDomAppFrameFn)(MfDomApp *app, MfDom *dom, float dt, double time_sec, void *userdata);`
- `typedef void (*MfDomAppShutdownFn)(MfDomApp *app, MfDom *dom, void *userdata);`
- `typedef void (*MfDomAppKeyActionFn)(MfDomApp *app, uint32_t action_id, void *userdata);`
- `MfDomAppConfig`: `title`, `width`, `height`, `min_width`, `min_height`, `enable_audio`, `follow_system_theme`, `initial_dark_mode`, `enable_a11y`, `auto_sync_signals`, `on_mount`, `on_frame`, `on_shutdown`, `userdata`.

### Functions (`21` Total — Verbatim Signatures)
| C-ABI Signature | Purpose |
|---|---|
| `static inline MfDomAppConfig mf_dom_app_config_default(const char *title, float w, float h)` | Initialize `MfDomAppConfig` with sensible macOS defaults (`1140×760` fallback, audio/theme/a11y/signals enabled) |
| `int mf_dom_app_run(const MfDomAppConfig *cfg)` | Launch interactive 120Hz native macOS Metal window, invoke `on_mount`, run event loop with 0% idle sleep, and invoke `on_shutdown` on exit |
| `bool mf_dom_app_render_snapshot(const MfDomAppConfig *cfg, const char *png_path, int warmup_frames, float dt)` | Headless offscreen 2× Retina PNG renderer (`on_mount` → `warmup_frames` at `dt` → PNG → `on_shutdown`, zero leaks) |
| `MfDom *mf_dom_app_dom(MfDomApp *app)` | Access the underlying live `MfDom *` document |
| `void mf_dom_app_wake(MfDomApp *app)` | Wake the Metal render loop immediately from idle sleep |
| `void mf_dom_app_quit(MfDomApp *app)` | Terminate the application cleanly |
| `void mf_dom_app_set_title(MfDomApp *app, const char *title)` | Update the native macOS window title |
| `void mf_dom_app_set_dark_mode(MfDomApp *app, bool dark)` | Override dark/light mode (`@media (prefers-color-scheme)` + UA chrome) |
| `bool mf_dom_app_is_dark_mode(const MfDomApp *app)` | Query active dark/light mode state |
| `void mf_dom_app_toast(MfDomApp *app, const char *message, uint32_t accent_hex, float duration_sec)` | Push a transient GPU toast notification |
| `float mf_dom_app_last_layout_us(const MfDomApp *app)` | Return last DOM layout solve time in microseconds |
| `float mf_dom_app_fps(const MfDomApp *app)` | Return smoothed Metal FPS |
| `const MfA11yTree *mf_dom_app_a11y_tree(const MfDomApp *app)` | Read-only access to the live VoiceOver `MfA11yTree` (`NULL` if `!enable_a11y`) |
| `uint32_t mf_dom_app_load_image_file(MfDomApp *app, const char *name, const char *path)` | Load GPU texture from file and register under logical `<img src="name">` (owned & auto-released) |
| `uint32_t mf_dom_app_create_image_rgba8(MfDomApp *app, const char *name, const uint8_t *rgba, uint32_t w, uint32_t h)` | Upload RGBA8 pixels as a GPU texture registered under `name` (owned & auto-released) |
| `void mf_dom_app_unregister_image(MfDomApp *app, const char *name)` | Unregister and release a named GPU texture immediately |
| `bool mf_dom_app_attach_keymap(MfDomApp *app, MfKeymap *keymap, const char *context_name, void (*on_action)(MfDomApp *app, uint32_t action_id, void *ud), void *ud)` | Attach a caller-owned `MfKeymap` for chord dispatch (`keymap == NULL` detaches) |
| `bool mf_dom_app_set_chart_sparkline(MfDomApp *app, uint32_t node_id, const float *values, uint32_t count, MfColor4 color, bool fill_area)` | Pure-C bridge to bind sparkline data onto a `<mf-chart>` node |
| `bool mf_dom_app_set_chart_donut(MfDomApp *app, uint32_t node_id, const char *const *labels, const float *values, const MfColor4 *colors, uint32_t count, float inner_ratio)` | Pure-C bridge to bind donut chart segments onto a `<mf-chart>` node |
| `bool mf_dom_app_spawn_particles(MfDomApp *app, uint32_t node_id, float x, float y, bool confetti)` | Pure-C bridge to trigger particle or confetti bursts inside a `<mf-particles>` node |
| `bool mf_dom_app_spawn_ripple(MfDomApp *app, uint32_t node_id, float x, float y)` | Pure-C bridge to trigger a tactile ripple ring inside a `<mf-particles>` node |

---

## 18. Metal GPU CSS Renderer & Embedded DOM Host (`include/mf_css_metal.h`, `include/mf_dom_metal.h`)

- **`MFCssRenderer`** (`include/mf_css_metal.h` / `src/mf_css_metal.m`):
  - Properties: `metalContext` (weak), `textCacheBytes` (readonly live VRAM bytes), `textCacheCount` (readonly cached entries), `textCacheMaxBytes` (assign, LRU VRAM cap, default 16 MB).
  - Methods: `initWithMetalContext:`, `setText:forNode:inTree:`, `attachMeasureFnToNode:inTree:`, `setImage:forNode:inTree:`, `measureText:length:typography:`, `renderTree:root:origin:size:animator:dt:`, `drawSolvedTree:`, `hitTestTree:at:`, `purgeTextCache`.
- **`MFDomHost <MFMetalSceneDelegate>`** (`include/mf_dom_metal.h` / `src/mf_dom_metal.m` — includes `mf_dom_tools.h`, renders all 18 `<mf-*>` native elements natively on Metal with 16-slot `MfScrollPhysics` momentum scroll, automatic `mf_cursor_set` cursor adaptation, interactive `<mf-code-editor>`/`<mf-canvas>`/`<mf-node-graph>`/`<mf-palette>`, and Escape/backdrop close on `<mf-modal>` & `<mf-drawer>`):
  - **Types**:
    - `typedef struct { const char *name; const float *values; uint32_t count; simd_float4 color; bool fill_area; } MfDomChartSeries;`
    - `typedef struct { const char *label; float value; simd_float4 color; } MfDomDonutItem;`
    - `typedef void (^MFDomVirtualListRowBlock)(MFMetalContext *ctx, uint32_t rowIndex, simd_float4 rowRect, BOOL hovered, BOOL selected);`
  - **Properties**: `metalContext`, `cssRenderer`, `dom`, `darkMode`, `lastRenderRect`, `lastLayoutUs`, `activeCursor` (`MfCssCursor`).
  - **Document, Assets & Cache Control**: `initWithMetalContext:`, `registerImageId:forName:`, `unregisterImageForName:`, `resetDocument`, `purgeCaches`, `loadCSS:`, `mountHTML:`.
  - **Standalone & Embedded Render**: `updateAndRenderWithDt:time:`, `updateAndRenderInRect:dark:dt:time:` (auto hardware scissor clip + live Dark/Light `@media` sync + momentum scroll physics stepping).
  - **Themes, Signals, Accessibility & Toasts**:
    - `- (BOOL)applyThemePreset:(MfStylePresetId)preset;`
    - `- (BOOL)applyOklchSeedHue:(float)hueDeg chroma:(float)chroma dark:(BOOL)dark basePreset:(MfStylePresetId)basePreset;`
    - `- (uint32_t)syncSignals;`
    - `- (uint32_t)syncAccessibilityToTree:(MfA11yTree *)tree;`
    - `- (void)pushToast:(NSString *)message accentHex:(uint32_t)accentHex duration:(float)durationSec;`
  - **Native `<mf-*>` Tool Attachment (Non-Owning Borrows — pass `NULL` to detach)**:
    - `- (BOOL)attachCanvas:(MfCanvas *)canvas forNodeId:(uint32_t)nodeId;`
    - `- (BOOL)attachCodeEditor:(MfTextBuffer *)buffer lang:(MfSyntaxLang)lang forNodeId:(uint32_t)nodeId;`
    - `- (BOOL)attachNodeGraph:(MfNodeGraph *)graph forNodeId:(uint32_t)nodeId;`
    - `- (BOOL)attachXpbd:(MfXpbdWorld *)world forNodeId:(uint32_t)nodeId;`
    - `- (BOOL)attachParticles:(MfParticlePool *)particles ripples:(MfRipplePool *)ripples forNodeId:(uint32_t)nodeId;`
  - **Charts, Virtual List, Spotlight Palette & Particle/Ripple Helpers (DOM-Owned via `mf_dom_set_node_data` + dtors)**:
    - `- (BOOL)setChartLineSeries:(const MfDomChartSeries *)series count:(uint32_t)count forNodeId:(uint32_t)nodeId;`
    - `- (BOOL)setChartDonut:(const MfDomDonutItem *)items count:(uint32_t)count innerRatio:(float)innerRatio forNodeId:(uint32_t)nodeId;`
    - `- (BOOL)setChartSparkline:(const float *)values count:(uint32_t)count color:(simd_float4)color fillArea:(BOOL)fillArea forNodeId:(uint32_t)nodeId;`
    - `- (BOOL)setChartCandles:(const MfOhlcBar *)candles count:(uint32_t)count forNodeId:(uint32_t)nodeId;`
    - `- (BOOL)setChartBars:(const float *)values labels:(const char *const *)labels count:(uint32_t)count color:(simd_float4)color forNodeId:(uint32_t)nodeId;`
    - `- (BOOL)setVirtualListRenderer:(MFDomVirtualListRowBlock)renderer forNodeId:(uint32_t)nodeId;`
    - `- (BOOL)setPaletteItems:(const MfCommandItem *)items count:(uint32_t)count onExecute:(void (^)(int index))block forNodeId:(uint32_t)nodeId;`
    - `- (BOOL)spawnParticlesAt:(simd_float2)pos forNodeId:(uint32_t)nodeId confetti:(BOOL)confetti;`
    - `- (BOOL)spawnRippleAt:(simd_float2)pos forNodeId:(uint32_t)nodeId;`
  - **Bounded Input, Force Touch & Pinch Forwarders**:
    - `handleMouseMovedAt:`, `handleMouseDownAt:`, `handleMouseDraggedAt:`, `handleMouseUpAt:`, `handleScrollEvent:at:`, `handleScrollDeltaX:deltaY:precise:phase:momentumPhase:at:`, `handleMagnify:at:`, `handleKeyDownEvent:`, `hasFocusedTextInput`.
    - `- (BOOL)handleMouseDownAt:(NSPoint)pt pressure:(float)pressure;`
    - `- (BOOL)handleMouseDraggedAt:(NSPoint)pt pressure:(float)pressure;`
    - `- (BOOL)handleMagnify:(CGFloat)magnification at:(NSPoint)pt;`
