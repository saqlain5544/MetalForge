const std = @import("std");
const builtin = @import("builtin");
const math = std.math;

// Zero-duplication C-ABI bridge architecture:
// In non-test builds (`zig build-obj` / `src/root.zig`), `dom_tools.zig` avoids
// `@import`-ing sibling modules that declare `export fn`s so `dom_tools.o` emits
// ONLY `mf_dom_*` symbols and links cleanly alongside `libmetalforge_zig.a` with
// ZERO duplicate symbols and shared `g_default_mem_budget` / audio singletons.
// In `zig test` builds (`builtin.is_test`), every mirrored `extern struct` is
// compile-time verified (`@sizeOf` + `@offsetOf`) against the authoritative Zig
// definitions in `css_types.zig`, `geom_physics.zig`, `anim.zig`, `canvas.zig`,
// `charts.zig`, `svg.zig`, `reactive.zig`, and `telemetry.zig`.

const c_alloc = std.heap.c_allocator;

pub const DOM_INVALID: u32 = 0xFFFFFFFF;
pub const MAX_DOM_NODES: usize = 512;
const CANVAS_MAGIC: u32 = 0x4D46_4356; // "MFCV"
const CANVAS_TOOL_MAX: u32 = 8; // MF_CANVAS_TOOL_PAN
const AUDIO_SCOPE_LEN: usize = 256;
const DEFAULT_EDITOR_CAPACITY: usize = 65536;

const CSS_DISPLAY_NONE: u32 = 3;
const CSS_VISIBILITY_VISIBLE: u32 = 0;

// =========================================================================
// C-ABI Mirrors (Compile-Time Verified Against Sibling Modules in `test`)
// =========================================================================

pub const Dom = opaque {};
pub const TextBuffer = opaque {};
pub const MemBudget = opaque {};
pub const SvgDoc = opaque {};

pub const Rect = extern struct {
    x: f32 = 0.0,
    y: f32 = 0.0,
    w: f32 = 0.0,
    h: f32 = 0.0,
};

pub const CssMat4 = extern struct {
    m: [16]f32 = .{
        1, 0, 0, 0,
        0, 1, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1,
    },
};

pub const CssLayoutResult = extern struct {
    border_box: Rect = .{},
    padding_box: Rect = .{},
    content_box: Rect = .{},
    visual_aabb: Rect = .{},
    world_matrix: CssMat4 = .{},
    inv_matrix: CssMat4 = .{},
    resolved_radius: [4]f32 = .{ 0, 0, 0, 0 },
    resolved_font_size: f32 = 14.0,
    resolved_opacity: f32 = 1.0,
    grid_col_start: u16 = 0,
    grid_col_end: u16 = 0,
    grid_row_start: u16 = 0,
    grid_row_end: u16 = 0,
    visible: bool = true,
    has_inv_matrix: bool = true,
};

/// Prefix-only pointer view of `MfCssStyle` (`display` & `visibility`).
pub const CssStyleView = extern struct {
    explicit_mask: u64 = 0,
    inherit_mask: u64 = 0,
    display: u32 = 1,
    position: u32 = 0,
    box_sizing: u32 = 0,
    overflow_x: u32 = 0,
    overflow_y: u32 = 0,
    visibility: u32 = 0,
};

pub const BVH_MAX_ITEMS: usize = 1024;
pub const BVH_MAX_NODES: usize = 2048;

pub const BvhNode = extern struct {
    min_x: f32 = 0.0,
    min_y: f32 = 0.0,
    max_x: f32 = 0.0,
    max_y: f32 = 0.0,
    right_or_first: u32 = 0,
    count: u32 = 0,
};

pub const BvhItem = extern struct {
    min_x: f32 = 0.0,
    min_y: f32 = 0.0,
    max_x: f32 = 0.0,
    max_y: f32 = 0.0,
    id: u32 = 0,
};

pub const Bvh2D = extern struct {
    nodes: [BVH_MAX_NODES]BvhNode = undefined,
    items: [BVH_MAX_ITEMS]BvhItem = undefined,
    node_count: u32 = 0,
    item_count: u32 = 0,
};

pub const XPBD_MAX_BODIES: usize = 128;
pub const XPBD_MAX_CONSTRAINTS: usize = 256;

pub const XpbdParticle = extern struct {
    x: f32 = 0.0,
    y: f32 = 0.0,
    prev_x: f32 = 0.0,
    prev_y: f32 = 0.0,
    vx: f32 = 0.0,
    vy: f32 = 0.0,
    inv_mass: f32 = 1.0,
    radius: f32 = 0.0,
    pinned: bool = false,
};

pub const XpbdDistConstraint = extern struct {
    a: u32 = 0,
    b: u32 = 0,
    rest_len: f32 = 0.0,
    compliance: f32 = 0.0,
    lambda: f32 = 0.0,
};

pub const XpbdWorld = extern struct {
    particles: [XPBD_MAX_BODIES]XpbdParticle = undefined,
    constraints: [XPBD_MAX_CONSTRAINTS]XpbdDistConstraint = undefined,
    particle_count: u32 = 0,
    constraint_count: u32 = 0,
    gravity_x: f32 = 0.0,
    gravity_y: f32 = 980.0,
    damping: f32 = 0.25,
    bounds: Rect = .{},
    restitution: f32 = 0.35,
    has_bounds: bool = false,
};

pub const MAX_PARTICLES: usize = 256;
pub const Particle = extern struct {
    x: f32 = 0,
    y: f32 = 0,
    vx: f32 = 0,
    vy: f32 = 0,
    size: f32 = 0,
    age: f32 = 0,
    lifetime: f32 = 0,
    r: f32 = 0,
    g: f32 = 0,
    b: f32 = 0,
    a: f32 = 0,
    drag: f32 = 0,
    gravity: f32 = 0,
    active: bool = false,
};

pub const ParticlePool = extern struct {
    items: [MAX_PARTICLES]Particle = @splat(.{}),
    cursor: c_int = 0,
    rng_state: u32 = 0xC0FFEE42,
};

pub const MAX_RIPPLES: usize = 16;
pub const Ripple = extern struct {
    x: f32 = 0,
    y: f32 = 0,
    radius: f32 = 0,
    max_radius: f32 = 0,
    age: f32 = 0,
    duration: f32 = 0,
    r: f32 = 0,
    g: f32 = 0,
    b: f32 = 0,
    a: f32 = 0,
    active: bool = false,
};

pub const RipplePool = extern struct {
    items: [MAX_RIPPLES]Ripple = @splat(.{}),
    cursor: c_int = 0,
};

pub const Shake = extern struct {
    trauma: f32 = 0,
    decay_rate: f32 = 4.2,
    freq_hz: f32 = 26.0,
    phase: f32 = 0,
    offset_x: f32 = 0,
    offset_y: f32 = 0,
};

pub const CanvasCamera = extern struct {
    pan_x: f32 = 0.0,
    pan_y: f32 = 0.0,
    zoom: f32 = 1.0,
};

pub const CanvasBrush = extern struct {
    tool: u32 = 0,
    color: [4]f32 = .{ 0.95, 0.97, 1.0, 1.0 },
    size: f32 = 4.0,
    opacity: f32 = 1.0,
    smoothing: f32 = 0.45,
    pressure_sensitivity: f32 = 0.75,
    filled: bool = false,
    layer_idx: u8 = 0,
    _pad: [2]u8 = .{ 0, 0 },
};

/// Prefix-only pointer view of `MfCanvas` (allocated via `mf_canvas_create`).
pub const CanvasView = extern struct {
    revision: u64 = 1,
    magic: u32 = CANVAS_MAGIC,
    generation: u32 = 0,
    camera: CanvasCamera = .{},
    layer_count: u32 = 3,
    active_layer: u32 = 0,
    stroke_count: u32 = 0,
    point_count: u32 = 0,
    undo_cursor: u32 = 0,
    undo_len: u32 = 0,
    next_op_id: u32 = 1,
    next_group_id: u32 = 1,
    active_eraser_group: u32 = 0,
    active_point_count: u32 = 0,
    active_brush: CanvasBrush = .{},
};

pub const GRAPH_MAX_NODES: usize = 128;
pub const GRAPH_MAX_PORTS: usize = 256;
pub const GRAPH_MAX_EDGES: usize = 256;

pub const GraphNode = extern struct {
    id: u16 = 0,
    alive: bool = false,
    selected: bool = false,
    x: f32 = 0,
    y: f32 = 0,
    w: f32 = 0,
    h: f32 = 0,
    user_tag: u32 = 0,
};

pub const GraphPort = extern struct {
    id: u16 = 0,
    node_id: u16 = 0,
    dir: u8 = 0,
    alive: bool = false,
    _pad: [2]u8 = .{ 0, 0 },
    type_id: u32 = 0,
    local_x: f32 = 0,
    local_y: f32 = 0,
};

pub const GraphEdge = extern struct {
    id: u16 = 0,
    from_port: u16 = 0,
    to_port: u16 = 0,
    alive: bool = false,
    _pad: u8 = 0,
};

pub const NodeGraph = extern struct {
    nodes: [GRAPH_MAX_NODES]GraphNode = @splat(.{}),
    ports: [GRAPH_MAX_PORTS]GraphPort = @splat(.{}),
    edges: [GRAPH_MAX_EDGES]GraphEdge = @splat(.{}),
    node_count: u32 = 0,
    port_count: u32 = 0,
    edge_count: u32 = 0,
};

pub const ChartPoint = extern struct {
    x: f32 = 0.0,
    y: f32 = 0.0,
};

pub const NiceTicks = extern struct {
    nice_min: f32 = 0.0,
    nice_max: f32 = 0.0,
    step: f32 = 0.0,
    tick_count: u32 = 0,
    ticks: [32]f32 = @splat(0.0),
    valid: bool = false,
};

pub const ChartHit = extern struct {
    index: i32 = -1,
    distance: f32 = 0.0,
    point_x: f32 = 0.0,
    point_y: f32 = 0.0,
};

pub const SyntaxToken = extern struct {
    start_byte: u32 = 0,
    len_bytes: u32 = 0,
    kind: u32 = 0,
};

pub const SvgPoint = extern struct {
    x: f32 = 0.0,
    y: f32 = 0.0,
};

pub const SvgSubpath = extern struct {
    vertex_offset: u32 = 0,
    vertex_count: u32 = 0,
    closed: bool = false,
};

pub const SvgPathResult = extern struct {
    vertex_count: u32 = 0,
    subpath_count: u32 = 0,
    min_x: f32 = 0.0,
    min_y: f32 = 0.0,
    max_x: f32 = 0.0,
    max_y: f32 = 0.0,
    truncated: bool = false,
    valid: bool = false,
};

pub const SvgStrokeVertex = extern struct {
    x: f32 = 0.0,
    y: f32 = 0.0,
    aa: f32 = 1.0,
    dist: f32 = 0.0,
};

pub const SvgStrokeResult = extern struct {
    vertex_count: u32 = 0,
    index_count: u32 = 0,
    truncated: bool = false,
};

pub const SIGNAL_MAX: usize = 256;
pub const SIGNAL_MAX_OBSERVERS: usize = 64;
pub const SIGNAL_BYTES_CAP: usize = 64;
pub const SIGNAL_BITSET_WORDS: usize = 4;

pub const SignalId = extern struct {
    index: u16 = 0xFFFF,
    gen: u16 = 0,
};

pub const SignalData = extern union {
    i64_val: i64,
    u64_val: u64,
    f32_val: f32,
    f64_val: f64,
    bool_val: bool,
    bytes: [SIGNAL_BYTES_CAP]u8,
};

pub const SignalValue = extern struct {
    kind: c_int = 0,
    byte_len: u32 = 0,
    data: SignalData = .{ .bytes = @splat(0) },
};

pub const SignalObserver = extern struct {
    target: SignalId = .{},
    handle: u32 = 0xFFFFFFFF,
    callback: ?*const anyopaque = null,
    ctx: ?*anyopaque = null,
    active: bool = false,
};

pub const SignalStore = extern struct {
    values: [SIGNAL_MAX]SignalValue = @splat(.{}),
    versions: [SIGNAL_MAX]u64 = @splat(0),
    compute_fns: [SIGNAL_MAX]?*const anyopaque = @splat(null),
    compute_ctxs: [SIGNAL_MAX]?*anyopaque = @splat(null),
    dependents: [SIGNAL_MAX][SIGNAL_BITSET_WORDS]u64 = @splat(@splat(0)),
    dirty_bits: [SIGNAL_BITSET_WORDS]u64 = @splat(0),
    gens: [SIGNAL_MAX]u16 = @splat(1),
    alive: [SIGNAL_MAX]u8 = @splat(0),
    observers: [SIGNAL_MAX_OBSERVERS]SignalObserver = @splat(.{}),
    dirty_generation: u64 = 0,
    wake_cb: ?*const anyopaque = null,
    wake_ctx: ?*anyopaque = null,
    live_count: u32 = 0,
    observer_count: u32 = 0,
    next_observer_handle: u32 = 1,
};

// =========================================================================
// External C-ABI Bindings to Existing MetalForge Subsystems
// =========================================================================

extern fn mf_dom_root(dom: ?*const Dom) callconv(.c) u32;
extern fn mf_dom_first_child(dom: ?*const Dom, id: u32) callconv(.c) u32;
extern fn mf_dom_next_sibling(dom: ?*const Dom, id: u32) callconv(.c) u32;
extern fn mf_dom_get_layout(dom: ?*const Dom, id: u32) callconv(.c) CssLayoutResult;
extern fn mf_dom_get_computed_style(dom: ?*const Dom, id: u32) callconv(.c) ?*const CssStyleView;
extern fn mf_dom_set_inline_css(dom: ?*Dom, id: u32, css: ?[*]const u8, len: usize) callconv(.c) bool;

extern fn mf_mem_budget_track_alloc(b: ?*MemBudget, bytes: usize) callconv(.c) bool;
extern fn mf_mem_budget_track_free(b: ?*MemBudget, bytes: usize) callconv(.c) bool;

extern fn mf_bvh_build(bvh: ?*Bvh2D, item_bounds: ?[*]const Rect, item_ids: ?[*]const u32, count: u32) callconv(.c) void;
extern fn mf_xpbd_init(world: ?*XpbdWorld, gravity_x: f32, gravity_y: f32, damping: f32) callconv(.c) void;
extern fn mf_xpbd_add_particle(world: ?*XpbdWorld, x: f32, y: f32, mass: f32, radius: f32) callconv(.c) i32;
extern fn mf_xpbd_add_distance_constraint(world: ?*XpbdWorld, a: u32, b: u32, rest_len: f32, compliance: f32) callconv(.c) i32;
extern fn mf_xpbd_set_bounds(world: ?*XpbdWorld, bounds: Rect, restitution: f32) callconv(.c) void;
extern fn mf_xpbd_pin(world: ?*XpbdWorld, idx: u32, pinned: bool, x: f32, y: f32) callconv(.c) void;
extern fn mf_xpbd_impulse(world: ?*XpbdWorld, idx: u32, ix: f32, iy: f32) callconv(.c) void;
extern fn mf_xpbd_step(world: ?*XpbdWorld, dt: f32, substeps: u32) callconv(.c) void;

extern fn mf_particles_init(pool: ?*ParticlePool, seed: u32) callconv(.c) void;
extern fn mf_particles_burst(pool: ?*ParticlePool, x: f32, y: f32, count: c_int, smin: f32, smax: f32, sz: f32, life: f32, grav: f32, r: f32, g: f32, b: f32) callconv(.c) void;
extern fn mf_particles_confetti(pool: ?*ParticlePool, x: f32, y: f32, count: c_int) callconv(.c) void;
extern fn mf_particles_step(pool: ?*ParticlePool, dt: f32) callconv(.c) bool;
extern fn mf_ripples_init(pool: ?*RipplePool) callconv(.c) void;
extern fn mf_ripples_spawn(pool: ?*RipplePool, x: f32, y: f32, max_r: f32, dur: f32, r: f32, g: f32, b: f32, a: f32) callconv(.c) void;
extern fn mf_ripples_step(pool: ?*RipplePool, dt: f32) callconv(.c) bool;
extern fn mf_shake_trigger(sh: ?*Shake, amount: f32, freq_hz: f32, decay_rate: f32) callconv(.c) void;
extern fn mf_shake_step(sh: ?*Shake, dt: f32) callconv(.c) bool;

extern fn mf_canvas_create() callconv(.c) ?*CanvasView;
extern fn mf_canvas_destroy(canvas: ?*CanvasView) callconv(.c) void;
extern fn mf_canvas_struct_size() callconv(.c) usize;
extern fn mf_canvas_stroke_begin(canvas: ?*CanvasView, wx: f32, wy: f32, pressure: f32, brush: CanvasBrush) callconv(.c) bool;
extern fn mf_canvas_undo(canvas: ?*CanvasView) callconv(.c) bool;
extern fn mf_canvas_redo(canvas: ?*CanvasView) callconv(.c) bool;
extern fn mf_canvas_export_svg(canvas: ?*const CanvasView, out_buf: ?[*]u8, cap: usize, out_len: ?*usize) callconv(.c) bool;

extern fn mf_graph_init(g: ?*NodeGraph) callconv(.c) void;
extern fn mf_graph_add_node(g: ?*NodeGraph, x: f32, y: f32, w: f32, h: f32, user_tag: u32) callconv(.c) i32;
extern fn mf_graph_remove_node(g: ?*NodeGraph, node_id: u32) callconv(.c) bool;
extern fn mf_graph_add_port(g: ?*NodeGraph, node_id: u32, dir: u32, type_id: u32, local_x: f32, local_y: f32) callconv(.c) i32;
extern fn mf_graph_connect(g: ?*NodeGraph, from_port: u32, to_port: u32) callconv(.c) i32;
extern fn mf_graph_disconnect(g: ?*NodeGraph, edge_id: u32) callconv(.c) bool;
extern fn mf_chart_lttb(in_x: ?[*]const f32, in_y: ?[*]const f32, in_count: u32, target_count: u32, out_points: ?[*]ChartPoint) callconv(.c) u32;
extern fn mf_fft_real_magnitude(samples: ?[*]const f32, n: u32, apply_hann_window: bool, out_linear: ?[*]f32, out_db: ?[*]f32) callconv(.c) u32;
extern fn mf_chart_nice_ticks(min_val: f32, max_val: f32, desired_ticks: u32) callconv(.c) NiceTicks;
extern fn mf_chart_hit_series(points: ?[*]const ChartPoint, count: u32, qx: f32, qy: f32, max_dist: f32) callconv(.c) ChartHit;

extern fn mf_textbuf_create(capacity_bytes: usize) callconv(.c) ?*TextBuffer;
extern fn mf_textbuf_destroy(buf: ?*TextBuffer) callconv(.c) void;
extern fn mf_textbuf_struct_size() callconv(.c) usize;
extern fn mf_textbuf_capacity(buf: ?*const TextBuffer) callconv(.c) usize;
extern fn mf_textbuf_len(buf: ?*const TextBuffer) callconv(.c) usize;
extern fn mf_textbuf_set_text(buf: ?*TextBuffer, utf8: ?[*]const u8, len: usize) callconv(.c) bool;
extern fn mf_textbuf_copy_all(buf: ?*const TextBuffer, out_buf: ?[*]u8, out_cap: usize) callconv(.c) usize;
extern fn mf_textbuf_set_cursor(buf: ?*TextBuffer, byte_offset: usize, extend_selection: bool) callconv(.c) void;
extern fn mf_textbuf_insert(buf: ?*TextBuffer, utf8: ?[*]const u8, len: usize) callconv(.c) bool;
extern fn mf_textbuf_delete_selection(buf: ?*TextBuffer) callconv(.c) bool;
extern fn mf_textbuf_undo(buf: ?*TextBuffer) callconv(.c) bool;
extern fn mf_textbuf_redo(buf: ?*TextBuffer) callconv(.c) bool;
extern fn mf_textbuf_find(buf: ?*const TextBuffer, needle: ?[*]const u8, needle_len: usize, start_byte: usize, case_sensitive: bool, out_match_byte: ?*usize) callconv(.c) bool;
extern fn mf_syntax_tokenize_line(lang: c_int, line_utf8: ?[*]const u8, line_len: usize, in_block_comment: bool, out_tokens: ?[*]SyntaxToken, max_tokens: u32, out_block_comment: ?*bool) callconv(.c) u32;

extern fn mf_svg_doc_struct_size() callconv(.c) usize;
extern fn mf_svg_parse_doc(xml: ?[*]const u8, xml_len: usize, out_doc: ?*SvgDoc) callconv(.c) bool;
extern fn mf_svg_parse_path(d: ?[*]const u8, d_len: usize, tolerance: f32, out_verts: ?[*]SvgPoint, max_verts: u32, out_subpaths: ?[*]SvgSubpath, max_subpaths: u32) callconv(.c) SvgPathResult;
extern fn mf_svg_tessellate_stroke(verts: ?[*]const SvgPoint, vert_count: u32, closed: bool, stroke_width: f32, join_style: u32, cap_style: u32, miter_limit: f32, aa_feather: f32, out_verts: ?[*]SvgStrokeVertex, max_verts: u32, out_indices: ?[*]u32, max_indices: u32) callconv(.c) SvgStrokeResult;

extern fn mf_signal_store_init(store: ?*SignalStore) callconv(.c) void;
extern fn mf_signal_create_f32(store: ?*SignalStore, initial: f32) callconv(.c) SignalId;
extern fn mf_signal_set_f32(store: ?*SignalStore, id: SignalId, v: f32) callconv(.c) bool;
extern fn mf_signal_get_f32(store: ?*const SignalStore, id: SignalId, fallback: f32) callconv(.c) f32;
extern fn mf_signal_flush(store: ?*SignalStore) callconv(.c) u32;

extern fn mf_audio_read_scope(out_samples: ?[*]f32, max_n: u32, out_peak_l: ?*f32, out_peak_r: ?*f32) callconv(.c) u32;

// =========================================================================
// Internal Safety & Budget-Tracked Heap Helpers (Zero Leaks)
// =========================================================================

fn budgetCreate(comptime Elem: type) ?*Elem {
    const sz = @sizeOf(Elem);
    if (!mf_mem_budget_track_alloc(null, sz)) return null;
    const ptr = c_alloc.create(Elem) catch {
        _ = mf_mem_budget_track_free(null, sz);
        return null;
    };
    return ptr;
}

fn budgetDestroy(comptime Elem: type, ptr_opt: ?*Elem) void {
    const ptr = ptr_opt orelse return;
    c_alloc.destroy(ptr);
    _ = mf_mem_budget_track_free(null, @sizeOf(Elem));
}

inline fn finiteOr(v: f32, fallback: f32) f32 {
    return if (math.isFinite(v)) v else fallback;
}

inline fn clampF32(v: f32, lo: f32, hi: f32) f32 {
    if (!math.isFinite(v)) return lo;
    return @max(lo, @min(hi, v));
}

inline fn normalizeZero(v: f32) f32 {
    return if (@abs(v) < 1e-4) 0.0 else v;
}

inline fn isValidPositiveRect(r: Rect) bool {
    return math.isFinite(r.x) and math.isFinite(r.y) and
        math.isFinite(r.w) and math.isFinite(r.h) and
        r.w > 0.0 and r.h > 0.0 and
        math.isFinite(r.x + r.w) and math.isFinite(r.y + r.h);
}

inline fn isValidCanvas(c: *const CanvasView) bool {
    return c.magic == CANVAS_MAGIC and c.generation != 0;
}

fn applyNodeTranslate(dom: *Dom, node_id: u32, tx_in: f32, ty_in: f32) bool {
    if (node_id == DOM_INVALID or node_id >= MAX_DOM_NODES) return false;
    if (!math.isFinite(tx_in) or !math.isFinite(ty_in)) return false;
    const tx = normalizeZero(tx_in);
    const ty = normalizeZero(ty_in);
    var css_buf: [96]u8 = undefined;
    const css = std.fmt.bufPrint(&css_buf, "transform: translate({d:.2}px, {d:.2}px);", .{ tx, ty }) catch return false;
    return mf_dom_set_inline_css(dom, node_id, css.ptr, css.len);
}

fn buildBvhFromDomImpl(dom_opt: ?*const Dom, bvh_opt: ?*Bvh2D, use_visual_aabb: bool) u32 {
    const bvh = bvh_opt orelse return 0;
    bvh.node_count = 0;
    bvh.item_count = 0;
    const dom = dom_opt orelse return 0;

    const root = mf_dom_root(dom);
    if (root == DOM_INVALID or root >= MAX_DOM_NODES) return 0;

    var stack: [MAX_DOM_NODES]u32 = undefined;
    var visited: [MAX_DOM_NODES]bool = @splat(false);
    var rects: [MAX_DOM_NODES]Rect = undefined;
    var ids: [MAX_DOM_NODES]u32 = undefined;

    var sp: usize = 0;
    var count: u32 = 0;

    stack[sp] = root;
    sp += 1;
    visited[root] = true;

    while (sp > 0) {
        sp -= 1;
        const nid = stack[sp];

        const st_opt = mf_dom_get_computed_style(dom, nid);
        if (st_opt) |st| {
            if (st.display == CSS_DISPLAY_NONE) continue;
        }

        const lr = mf_dom_get_layout(dom, nid);
        const vis_style = if (st_opt) |st| (st.visibility == CSS_VISIBILITY_VISIBLE) else true;
        if (lr.visible and vis_style) {
            const box = if (use_visual_aabb) lr.visual_aabb else lr.border_box;
            if (isValidPositiveRect(box) and count < MAX_DOM_NODES) {
                rects[count] = box;
                ids[count] = nid;
                count += 1;
            }
        }

        var child = mf_dom_first_child(dom, nid);
        var guard: usize = 0;
        while (child != DOM_INVALID and child < MAX_DOM_NODES and guard < MAX_DOM_NODES) : (guard += 1) {
            if (!visited[child] and sp < MAX_DOM_NODES) {
                visited[child] = true;
                stack[sp] = child;
                sp += 1;
            }
            child = mf_dom_next_sibling(dom, child);
        }
    }

    if (count == 0) return 0;
    mf_bvh_build(bvh, &rects, &ids, count);
    return bvh.item_count;
}

// =========================================================================
// 1. DOM Spatial Index (2D BVH Built Directly From Live DOM Nodes)
// =========================================================================

export fn mf_dom_bvh_create() ?*Bvh2D {
    const bvh = budgetCreate(Bvh2D) orelse return null;
    bvh.node_count = 0;
    bvh.item_count = 0;
    return bvh;
}

export fn mf_dom_bvh_destroy(bvh: ?*Bvh2D) void {
    budgetDestroy(Bvh2D, bvh);
}

export fn mf_dom_bvh_dtor(ptr: ?*anyopaque) void {
    const p = ptr orelse return;
    mf_dom_bvh_destroy(@ptrCast(@alignCast(p)));
}

export fn mf_dom_bvh_build_from_dom(dom: ?*const Dom, bvh: ?*Bvh2D) u32 {
    return buildBvhFromDomImpl(dom, bvh, false);
}

export fn mf_dom_bvh_build_from_dom_visual(dom: ?*const Dom, bvh: ?*Bvh2D) u32 {
    return buildBvhFromDomImpl(dom, bvh, true);
}

// =========================================================================
// 2. DOM Physics & Effects Bridges (XPBD, Particles, Ripples, Shake)
// =========================================================================

export fn mf_dom_xpbd_create(gravity_x: f32, gravity_y: f32, damping: f32) ?*XpbdWorld {
    const world = budgetCreate(XpbdWorld) orelse return null;
    mf_xpbd_init(world, gravity_x, gravity_y, damping);
    return world;
}

export fn mf_dom_xpbd_destroy(world: ?*XpbdWorld) void {
    budgetDestroy(XpbdWorld, world);
}

export fn mf_dom_xpbd_dtor(ptr: ?*anyopaque) void {
    const p = ptr orelse return;
    mf_dom_xpbd_destroy(@ptrCast(@alignCast(p)));
}

export fn mf_dom_xpbd_reset_chain(
    world_opt: ?*XpbdWorld,
    start_x: f32,
    start_y: f32,
    spacing: f32,
    count_in: u32,
    mass: f32,
    radius: f32,
    compliance: f32,
    pin_first: bool,
) u32 {
    const world = world_opt orelse return 0;
    const saved_gx = world.gravity_x;
    const saved_gy = world.gravity_y;
    const saved_damp = world.damping;
    const saved_bounds = world.bounds;
    const saved_rest = world.restitution;
    const saved_has_bounds = world.has_bounds;

    mf_xpbd_init(world, saved_gx, saved_gy, saved_damp);
    if (saved_has_bounds) {
        mf_xpbd_set_bounds(world, saved_bounds, saved_rest);
    }

    const n: u32 = @min(count_in, @as(u32, XPBD_MAX_BODIES));
    if (n == 0) return 0;

    const sx = finiteOr(start_x, 0.0);
    const sy = finiteOr(start_y, 0.0);
    const sp = if (math.isFinite(spacing) and spacing > 0.0) spacing else 24.0;
    const m = if (math.isFinite(mass) and mass > 0.0) mass else 1.0;
    const rad = if (math.isFinite(radius) and radius >= 0.0) radius else 8.0;
    const comp = if (math.isFinite(compliance) and compliance >= 0.0) compliance else 0.0001;

    var i: u32 = 0;
    while (i < n) : (i += 1) {
        const px = sx + @as(f32, @floatFromInt(i)) * sp;
        const py = sy;
        const idx = mf_xpbd_add_particle(world, px, py, m, rad);
        if (idx < 0) break;
        if (i > 0) {
            _ = mf_xpbd_add_distance_constraint(world, i - 1, i, sp, comp);
        }
    }

    if (pin_first and world.particle_count > 0) {
        mf_xpbd_pin(world, 0, true, sx, sy);
    }
    return world.particle_count;
}

export fn mf_dom_xpbd_impulse(world: ?*XpbdWorld, idx: u32, ix: f32, iy: f32) void {
    mf_xpbd_impulse(world, idx, ix, iy);
}

export fn mf_dom_xpbd_step(world: ?*XpbdWorld, dt: f32, substeps: u32) void {
    mf_xpbd_step(world, dt, substeps);
}

export fn mf_dom_xpbd_sync_nodes(
    dom_opt: ?*Dom,
    world_opt: ?*const XpbdWorld,
    node_ids_opt: ?[*]const u32,
    count: u32,
    origin_x: f32,
    origin_y: f32,
) u32 {
    const dom = dom_opt orelse return 0;
    const world = world_opt orelse return 0;
    const node_ids = node_ids_opt orelse return 0;
    const p_count = @min(world.particle_count, @as(u32, XPBD_MAX_BODIES));
    const n = @min(count, p_count);
    if (n == 0) return 0;

    const ox = finiteOr(origin_x, 0.0);
    const oy = finiteOr(origin_y, 0.0);

    var updated: u32 = 0;
    var i: u32 = 0;
    while (i < n) : (i += 1) {
        const p = world.particles[i];
        if (!math.isFinite(p.x) or !math.isFinite(p.y)) continue;
        if (applyNodeTranslate(dom, node_ids[i], ox + p.x, oy + p.y)) {
            updated += 1;
        }
    }
    return updated;
}

export fn mf_dom_particles_create(seed: u32) ?*ParticlePool {
    const pool = budgetCreate(ParticlePool) orelse return null;
    mf_particles_init(pool, seed);
    return pool;
}

export fn mf_dom_particles_destroy(pool: ?*ParticlePool) void {
    budgetDestroy(ParticlePool, pool);
}

export fn mf_dom_particles_dtor(ptr: ?*anyopaque) void {
    const p = ptr orelse return;
    mf_dom_particles_destroy(@ptrCast(@alignCast(p)));
}

export fn mf_dom_particles_burst(
    pool: ?*ParticlePool,
    x: f32,
    y: f32,
    count: c_int,
    speed_min: f32,
    speed_max: f32,
    size_px: f32,
    lifetime: f32,
    gravity: f32,
    r: f32,
    g: f32,
    b: f32,
) void {
    mf_particles_burst(pool, x, y, count, speed_min, speed_max, size_px, lifetime, gravity, r, g, b);
}

export fn mf_dom_particles_confetti(pool: ?*ParticlePool, x: f32, y: f32, count: c_int) void {
    mf_particles_confetti(pool, x, y, count);
}

export fn mf_dom_particles_step(pool: ?*ParticlePool, dt: f32) bool {
    return mf_particles_step(pool, dt);
}

export fn mf_dom_particles_active_count(pool_opt: ?*const ParticlePool) u32 {
    const pool = pool_opt orelse return 0;
    var n: u32 = 0;
    for (pool.items) |it| {
        if (it.active) n += 1;
    }
    return n;
}

export fn mf_dom_ripples_create() ?*RipplePool {
    const pool = budgetCreate(RipplePool) orelse return null;
    mf_ripples_init(pool);
    return pool;
}

export fn mf_dom_ripples_destroy(pool: ?*RipplePool) void {
    budgetDestroy(RipplePool, pool);
}

export fn mf_dom_ripples_dtor(ptr: ?*anyopaque) void {
    const p = ptr orelse return;
    mf_dom_ripples_destroy(@ptrCast(@alignCast(p)));
}

export fn mf_dom_ripples_spawn(
    pool: ?*RipplePool,
    x: f32,
    y: f32,
    max_radius: f32,
    duration: f32,
    r: f32,
    g: f32,
    b: f32,
    a: f32,
) void {
    mf_ripples_spawn(pool, x, y, max_radius, duration, r, g, b, a);
}

export fn mf_dom_ripples_step(pool: ?*RipplePool, dt: f32) bool {
    return mf_ripples_step(pool, dt);
}

export fn mf_dom_ripples_active_count(pool_opt: ?*const RipplePool) u32 {
    const pool = pool_opt orelse return 0;
    var n: u32 = 0;
    for (pool.items) |it| {
        if (it.active) n += 1;
    }
    return n;
}

export fn mf_dom_shake_trigger(sh: ?*Shake, amount: f32, freq_hz: f32, decay_rate: f32) void {
    mf_shake_trigger(sh, amount, freq_hz, decay_rate);
}

export fn mf_dom_shake_step(sh: ?*Shake, dt: f32) bool {
    return mf_shake_step(sh, dt);
}

export fn mf_dom_shake_apply_node(dom_opt: ?*Dom, node_id: u32, sh_opt: ?*Shake, dt: f32) bool {
    const sh = sh_opt orelse return false;
    const active = mf_shake_step(sh, dt);
    if (dom_opt) |dom| {
        const ox = if (active) finiteOr(sh.offset_x, 0.0) else 0.0;
        const oy = if (active) finiteOr(sh.offset_y, 0.0) else 0.0;
        _ = applyNodeTranslate(dom, node_id, ox, oy);
    }
    return active;
}

// =========================================================================
// 3. DOM Tool Lifecycle & Factories (Canvas, Graph, Editor, SVG, Charts, Signals)
// =========================================================================

// --- 3a. GPU Drawing Canvas ---

export fn mf_dom_canvas_create() ?*CanvasView {
    const sz = mf_canvas_struct_size();
    if (!mf_mem_budget_track_alloc(null, sz)) return null;
    const c = mf_canvas_create() orelse {
        _ = mf_mem_budget_track_free(null, sz);
        return null;
    };
    return c;
}

export fn mf_dom_canvas_destroy(canvas_opt: ?*CanvasView) void {
    const c = canvas_opt orelse return;
    if (!isValidCanvas(c)) return;
    const sz = mf_canvas_struct_size();
    mf_canvas_destroy(c);
    _ = mf_mem_budget_track_free(null, sz);
}

export fn mf_dom_canvas_dtor(ptr: ?*anyopaque) void {
    const p = ptr orelse return;
    mf_dom_canvas_destroy(@ptrCast(@alignCast(p)));
}

export fn mf_dom_canvas_set_tool(canvas_opt: ?*CanvasView, tool: u32) bool {
    const c = canvas_opt orelse return false;
    if (!isValidCanvas(c)) return false;
    if (tool > CANVAS_TOOL_MAX) return false;
    c.active_brush.tool = tool;
    c.revision += 1;
    return true;
}

export fn mf_dom_canvas_set_color(canvas_opt: ?*CanvasView, r: f32, g: f32, b: f32, a: f32) bool {
    const c = canvas_opt orelse return false;
    if (!isValidCanvas(c)) return false;
    c.active_brush.color[0] = clampF32(finiteOr(r, 0.0), 0.0, 1.0);
    c.active_brush.color[1] = clampF32(finiteOr(g, 0.0), 0.0, 1.0);
    c.active_brush.color[2] = clampF32(finiteOr(b, 0.0), 0.0, 1.0);
    c.active_brush.color[3] = clampF32(finiteOr(a, 1.0), 0.0, 1.0);
    c.revision += 1;
    return true;
}

export fn mf_dom_canvas_set_brush_size(canvas_opt: ?*CanvasView, size: f32) bool {
    const c = canvas_opt orelse return false;
    if (!isValidCanvas(c)) return false;
    c.active_brush.size = clampF32(finiteOr(size, 4.0), 0.25, 256.0);
    c.revision += 1;
    return true;
}

export fn mf_dom_canvas_stroke_begin(canvas_opt: ?*CanvasView, world_x: f32, world_y: f32, pressure: f32) bool {
    const c = canvas_opt orelse return false;
    if (!isValidCanvas(c)) return false;
    return mf_canvas_stroke_begin(c, world_x, world_y, pressure, c.active_brush);
}

export fn mf_dom_canvas_undo(canvas: ?*CanvasView) bool {
    return mf_canvas_undo(canvas);
}

export fn mf_dom_canvas_redo(canvas: ?*CanvasView) bool {
    return mf_canvas_redo(canvas);
}

export fn mf_dom_canvas_export_svg(canvas: ?*const CanvasView, out_buf: ?[*]u8, cap: usize, out_len: ?*usize) bool {
    return mf_canvas_export_svg(canvas, out_buf, cap, out_len);
}

// --- 3b. Interactive Node-Graph ---

export fn mf_dom_graph_create() ?*NodeGraph {
    const g = budgetCreate(NodeGraph) orelse return null;
    mf_graph_init(g);
    return g;
}

export fn mf_dom_graph_destroy(g: ?*NodeGraph) void {
    budgetDestroy(NodeGraph, g);
}

export fn mf_dom_graph_dtor(ptr: ?*anyopaque) void {
    const p = ptr orelse return;
    mf_dom_graph_destroy(@ptrCast(@alignCast(p)));
}

export fn mf_dom_graph_add_node(g: ?*NodeGraph, x: f32, y: f32, w: f32, h: f32, user_tag: u32) i32 {
    return mf_graph_add_node(g, x, y, w, h, user_tag);
}

export fn mf_dom_graph_add_port(g: ?*NodeGraph, node_id: u32, dir: u32, type_id: u32, local_x: f32, local_y: f32) i32 {
    return mf_graph_add_port(g, node_id, dir, type_id, local_x, local_y);
}

export fn mf_dom_graph_add_edge(g: ?*NodeGraph, from_port: u32, to_port: u32) i32 {
    return mf_graph_connect(g, from_port, to_port);
}

export fn mf_dom_graph_remove_edge(g: ?*NodeGraph, edge_id: u32) bool {
    return mf_graph_disconnect(g, edge_id);
}

export fn mf_dom_graph_remove_node(g: ?*NodeGraph, node_id: u32) bool {
    return mf_graph_remove_node(g, node_id);
}

// --- 3c. Gap-Buffer Code Editor & Syntax Highlighter ---

export fn mf_dom_editor_create(capacity_bytes: usize) ?*TextBuffer {
    const eff_cap: usize = if (capacity_bytes == 0) DEFAULT_EDITOR_CAPACITY else capacity_bytes;
    const tracked = mf_textbuf_struct_size() +| eff_cap;
    if (!mf_mem_budget_track_alloc(null, tracked)) return null;
    const tb = mf_textbuf_create(eff_cap) orelse {
        _ = mf_mem_budget_track_free(null, tracked);
        return null;
    };
    return tb;
}

export fn mf_dom_editor_destroy(buf_opt: ?*TextBuffer) void {
    const b = buf_opt orelse return;
    const tracked = mf_textbuf_struct_size() +| mf_textbuf_capacity(b);
    mf_textbuf_destroy(b);
    _ = mf_mem_budget_track_free(null, tracked);
}

export fn mf_dom_editor_dtor(ptr: ?*anyopaque) void {
    const p = ptr orelse return;
    mf_dom_editor_destroy(@ptrCast(@alignCast(p)));
}

export fn mf_dom_editor_set_text(buf: ?*TextBuffer, utf8: ?[*]const u8, len: usize) bool {
    return mf_textbuf_set_text(buf, utf8, len);
}

export fn mf_dom_editor_get_text(buf: ?*const TextBuffer, out_buf: ?[*]u8, out_cap: usize) usize {
    return mf_textbuf_copy_all(buf, out_buf, out_cap);
}

export fn mf_dom_editor_insert(buf: ?*TextBuffer, utf8: ?[*]const u8, len: usize) bool {
    return mf_textbuf_insert(buf, utf8, len);
}

export fn mf_dom_editor_delete_range(buf_opt: ?*TextBuffer, start_byte: usize, len_bytes: usize) bool {
    const b = buf_opt orelse return false;
    if (len_bytes == 0) return true;
    const total = mf_textbuf_len(b);
    if (start_byte >= total) return false;
    const end_byte = @min(total, start_byte +| len_bytes);
    if (end_byte <= start_byte) return false;
    mf_textbuf_set_cursor(b, start_byte, false);
    mf_textbuf_set_cursor(b, end_byte, true);
    return mf_textbuf_delete_selection(b);
}

export fn mf_dom_editor_undo(buf: ?*TextBuffer) bool {
    return mf_textbuf_undo(buf);
}

export fn mf_dom_editor_redo(buf: ?*TextBuffer) bool {
    return mf_textbuf_redo(buf);
}

export fn mf_dom_editor_tokenize_line(
    lang: c_int,
    line_utf8: ?[*]const u8,
    line_len: usize,
    in_block_comment: bool,
    out_tokens: ?[*]SyntaxToken,
    max_tokens: u32,
    out_block_comment: ?*bool,
) u32 {
    return mf_syntax_tokenize_line(lang, line_utf8, line_len, in_block_comment, out_tokens, max_tokens, out_block_comment);
}

export fn mf_dom_editor_find(
    buf: ?*const TextBuffer,
    needle: ?[*]const u8,
    needle_len: usize,
    start_byte: usize,
    case_sensitive: bool,
    out_match_byte: ?*usize,
) bool {
    return mf_textbuf_find(buf, needle, needle_len, start_byte, case_sensitive, out_match_byte);
}

// --- 3d. SVG Document, Path, Icon Lookup & Stroke Tessellation ---

export fn mf_dom_svg_doc_create() ?*SvgDoc {
    const sz = mf_svg_doc_struct_size();
    if (sz == 0) return null;
    if (!mf_mem_budget_track_alloc(null, sz)) return null;
    const mem = c_alloc.alignedAlloc(u8, .fromByteUnits(8), sz) catch {
        _ = mf_mem_budget_track_free(null, sz);
        return null;
    };
    @memset(mem, 0);
    return @ptrCast(mem.ptr);
}

export fn mf_dom_svg_doc_destroy(doc_opt: ?*SvgDoc) void {
    const doc = doc_opt orelse return;
    const sz = mf_svg_doc_struct_size();
    const raw: [*]align(8) u8 = @ptrCast(@alignCast(doc));
    c_alloc.free(raw[0..sz]);
    _ = mf_mem_budget_track_free(null, sz);
}

export fn mf_dom_svg_doc_dtor(ptr: ?*anyopaque) void {
    const p = ptr orelse return;
    mf_dom_svg_doc_destroy(@ptrCast(@alignCast(p)));
}

export fn mf_dom_svg_parse_doc(xml: ?[*]const u8, xml_len: usize, out_doc: ?*SvgDoc) bool {
    return mf_svg_parse_doc(xml, xml_len, out_doc);
}

export fn mf_dom_svg_parse_path(
    d: ?[*]const u8,
    d_len: usize,
    tolerance: f32,
    out_verts: ?[*]SvgPoint,
    max_verts: u32,
    out_subpaths: ?[*]SvgSubpath,
    max_subpaths: u32,
) SvgPathResult {
    return mf_svg_parse_path(d, d_len, tolerance, out_verts, max_verts, out_subpaths, max_subpaths);
}

fn eqIconName(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |ca, cb| {
        const na = if (ca >= 'A' and ca <= 'Z') ca + 32 else if (ca == '_') @as(u8, '-') else ca;
        const nb = if (cb >= 'A' and cb <= 'Z') cb + 32 else if (cb == '_') @as(u8, '-') else cb;
        if (na != nb) return false;
    }
    return true;
}

const ICON_NAMES = [32][]const u8{
    "play",
    "pause",
    "stop",
    "search",
    "settings",
    "folder",
    "file",
    "terminal",
    "code",
    "chart",
    "waveform",
    "volume",
    "mute",
    "lock",
    "check",
    "alert",
    "close",
    "plus",
    "minus",
    "chevron-right",
    "chevron-down",
    "star",
    "heart",
    "bolt",
    "layers",
    "sliders",
    "download",
    "upload",
    "sun",
    "moon",
    "graph",
    "sparkles",
};

export fn mf_dom_svg_icon_id(name_opt: ?[*:0]const u8) i32 {
    const name_z = name_opt orelse return -1;
    const raw = std.mem.span(name_z);
    if (raw.len == 0) return -1;
    for (ICON_NAMES, 0..) |icon_name, idx| {
        if (eqIconName(raw, icon_name)) return @intCast(idx);
    }
    return -1;
}

export fn mf_dom_svg_tessellate(
    verts: ?[*]const SvgPoint,
    vert_count: u32,
    closed: bool,
    stroke_width: f32,
    join_style: u32,
    cap_style: u32,
    miter_limit: f32,
    aa_feather: f32,
    out_verts: ?[*]SvgStrokeVertex,
    max_verts: u32,
    out_indices: ?[*]u32,
    max_indices: u32,
) SvgStrokeResult {
    return mf_svg_tessellate_stroke(
        verts,
        vert_count,
        closed,
        stroke_width,
        join_style,
        cap_style,
        miter_limit,
        aa_feather,
        out_verts,
        max_verts,
        out_indices,
        max_indices,
    );
}

// --- 3e. Charts & Radix-2 Real FFT ---

export fn mf_dom_chart_lttb(
    in_x: ?[*]const f32,
    in_y: ?[*]const f32,
    in_count: u32,
    target_count: u32,
    out_points: ?[*]ChartPoint,
) u32 {
    return mf_chart_lttb(in_x, in_y, in_count, target_count, out_points);
}

export fn mf_dom_chart_fft(
    samples: ?[*]const f32,
    n: u32,
    apply_hann_window: bool,
    out_linear: ?[*]f32,
    out_db: ?[*]f32,
) u32 {
    return mf_fft_real_magnitude(samples, n, apply_hann_window, out_linear, out_db);
}

export fn mf_dom_chart_nice_ticks(min_val: f32, max_val: f32, desired_ticks: u32) NiceTicks {
    return mf_chart_nice_ticks(min_val, max_val, desired_ticks);
}

export fn mf_dom_chart_hit_series(
    points: ?[*]const ChartPoint,
    count: u32,
    query_x: f32,
    query_y: f32,
    max_dist: f32,
) ChartHit {
    return mf_chart_hit_series(points, count, query_x, query_y, max_dist);
}

// --- 3f. Reactive Signal Store ---

export fn mf_dom_signal_store_create() ?*SignalStore {
    const store = budgetCreate(SignalStore) orelse return null;
    mf_signal_store_init(store);
    return store;
}

export fn mf_dom_signal_store_destroy(store: ?*SignalStore) void {
    budgetDestroy(SignalStore, store);
}

export fn mf_dom_signal_store_dtor(ptr: ?*anyopaque) void {
    const p = ptr orelse return;
    mf_dom_signal_store_destroy(@ptrCast(@alignCast(p)));
}

export fn mf_dom_signal_create_f32(store: ?*SignalStore, initial: f32) SignalId {
    return mf_signal_create_f32(store, initial);
}

export fn mf_dom_signal_set_f32(store: ?*SignalStore, id: SignalId, v: f32) bool {
    return mf_signal_set_f32(store, id, v);
}

export fn mf_dom_signal_get_f32(store: ?*const SignalStore, id: SignalId, fallback: f32) f32 {
    return mf_signal_get_f32(store, id, fallback);
}

export fn mf_dom_signal_flush(store: ?*SignalStore) u32 {
    return mf_signal_flush(store);
}

// --- 3g. Live Audio Scope -> FFT Spectrum Bridge ---

/// Reads the live lock-free audio oscilloscope ring and computes a Hann-windowed
/// Radix-2 Real FFT spectrum (`fft_size` must be 64, 128, or 256; 0 defaults to 256).
/// Returns bin count (`fft_size / 2 + 1`), or 0 on invalid size.
export fn mf_dom_audio_get_spectrum(out_linear: ?[*]f32, out_db: ?[*]f32, fft_size_in: u32) u32 {
    const n: u32 = if (fft_size_in == 0) @as(u32, AUDIO_SCOPE_LEN) else fft_size_in;
    if (n != 64 and n != 128 and n != 256) return 0;

    var scope: [AUDIO_SCOPE_LEN]f32 = @splat(0.0);
    _ = mf_audio_read_scope(&scope, n, null, null);
    return mf_fft_real_magnitude(&scope, n, true, out_linear, out_db);
}

// =========================================================================
// Compile-Time ABI Parity Proofs & Zig Native Unit Tests (Test-Only Imports)
// =========================================================================

comptime {
    if (builtin.is_test) {
        const css_t = @import("css_types.zig");
        const gp = @import("geom_physics.zig");
        const an = @import("anim.zig");
        const cv = @import("canvas.zig");
        const ch = @import("charts.zig");
        const tb = @import("text_buffer.zig");
        const sv = @import("svg.zig");
        const rx = @import("reactive.zig");
        const tl = @import("telemetry.zig");
        const au = @import("audio.zig");
        const dm = @import("dom.zig");

        _ = dm;
        _ = tb;
        _ = tl;
        _ = au;

        // Exact struct ABI parity locks
        if (@sizeOf(Rect) != @sizeOf(css_t.Rect)) @compileError("Rect ABI mismatch");
        if (@sizeOf(CssLayoutResult) != @sizeOf(css_t.CssLayoutResult)) @compileError("CssLayoutResult ABI mismatch");
        if (@offsetOf(CssLayoutResult, "border_box") != @offsetOf(css_t.CssLayoutResult, "border_box")) @compileError("CssLayoutResult.border_box offset mismatch");
        if (@offsetOf(CssLayoutResult, "visual_aabb") != @offsetOf(css_t.CssLayoutResult, "visual_aabb")) @compileError("CssLayoutResult.visual_aabb offset mismatch");
        if (@offsetOf(CssLayoutResult, "visible") != @offsetOf(css_t.CssLayoutResult, "visible")) @compileError("CssLayoutResult.visible offset mismatch");
        if (@offsetOf(CssStyleView, "display") != @offsetOf(css_t.CssStyle, "display")) @compileError("CssStyle.display offset mismatch");
        if (@offsetOf(CssStyleView, "visibility") != @offsetOf(css_t.CssStyle, "visibility")) @compileError("CssStyle.visibility offset mismatch");

        if (@sizeOf(Bvh2D) != @sizeOf(gp.Bvh2D)) @compileError("Bvh2D ABI mismatch");
        if (@sizeOf(XpbdWorld) != @sizeOf(gp.XpbdWorld)) @compileError("XpbdWorld ABI mismatch");
        if (@offsetOf(XpbdWorld, "particle_count") != @offsetOf(gp.XpbdWorld, "particle_count")) @compileError("XpbdWorld.particle_count mismatch");
        if (@offsetOf(XpbdWorld, "has_bounds") != @offsetOf(gp.XpbdWorld, "has_bounds")) @compileError("XpbdWorld.has_bounds mismatch");

        if (@sizeOf(ParticlePool) != @sizeOf(an.ParticlePool)) @compileError("ParticlePool ABI mismatch");
        if (@sizeOf(RipplePool) != @sizeOf(an.RipplePool)) @compileError("RipplePool ABI mismatch");
        if (@sizeOf(Shake) != @sizeOf(an.Shake)) @compileError("Shake ABI mismatch");

        if (@sizeOf(CanvasBrush) != @sizeOf(cv.Brush)) @compileError("CanvasBrush ABI mismatch");
        if (@offsetOf(CanvasView, "magic") != @offsetOf(cv.Canvas, "magic")) @compileError("Canvas.magic offset mismatch");
        if (@offsetOf(CanvasView, "generation") != @offsetOf(cv.Canvas, "generation")) @compileError("Canvas.generation offset mismatch");
        if (@offsetOf(CanvasView, "active_brush") != @offsetOf(cv.Canvas, "active_brush")) @compileError("Canvas.active_brush offset mismatch");

        if (@sizeOf(NodeGraph) != @sizeOf(ch.NodeGraph)) @compileError("NodeGraph ABI mismatch");
        if (@sizeOf(ChartPoint) != @sizeOf(ch.ChartPoint)) @compileError("ChartPoint ABI mismatch");
        if (@sizeOf(NiceTicks) != @sizeOf(ch.NiceTicks)) @compileError("NiceTicks ABI mismatch");
        if (@sizeOf(ChartHit) != @sizeOf(ch.ChartHit)) @compileError("ChartHit ABI mismatch");

        if (@sizeOf(SvgPathResult) != @sizeOf(sv.PathResult)) @compileError("SvgPathResult ABI mismatch");
        if (@sizeOf(SvgStrokeVertex) != @sizeOf(sv.StrokeVertex)) @compileError("SvgStrokeVertex ABI mismatch");
        if (@sizeOf(SvgStrokeResult) != @sizeOf(sv.StrokeResult)) @compileError("SvgStrokeResult ABI mismatch");
        if (ICON_NAMES.len != sv.ICON_COUNT) @compileError("ICON_NAMES count mismatch");

        if (@sizeOf(SignalId) != @sizeOf(rx.SignalId)) @compileError("SignalId ABI mismatch");
        if (@sizeOf(SignalStore) != @sizeOf(rx.SignalStore)) @compileError("SignalStore ABI mismatch");
    }
}

test "dom_tools: BVH built from live DOM nodes, XPBD sync, effects, tools & zero-leak budget" {
    const tl = @import("telemetry.zig");
    const sv = @import("svg.zig");

    const create_dom_fn = @extern(*const fn () callconv(.c) ?*Dom, .{ .name = "mf_dom_create" });
    const destroy_dom_fn = @extern(*const fn (?*Dom) callconv(.c) void, .{ .name = "mf_dom_destroy" });
    const mount_fn = @extern(*const fn (?*Dom, u32, [*]const u8, usize) callconv(.c) u32, .{ .name = "mf_dom_mount_html" });
    const layout_fn = @extern(*const fn (?*Dom, f32, f32, f32) callconv(.c) bool, .{ .name = "mf_dom_update_and_layout" });
    const by_id_fn = @extern(*const fn (?*const Dom, [*:0]const u8) callconv(.c) u32, .{ .name = "mf_dom_get_by_id" });
    const bvh_query_fn = @extern(*const fn (?*const Bvh2D, Rect, ?[*]u32, u32) callconv(.c) u32, .{ .name = "mf_bvh_query_rect" });
    const budget_stats_fn = @extern(*const fn (?*const MemBudget) callconv(.c) tl.MemBudgetStats, .{ .name = "mf_mem_budget_stats" });
    const audio_reset_fn = @extern(*const fn () callconv(.c) void, .{ .name = "mf_audio_reset_voices" });
    const audio_tone_fn = @extern(*const fn (f32, f32, f32, f32, f32, f32) callconv(.c) void, .{ .name = "mf_audio_play_tone" });
    const audio_render_fn = @extern(*const fn (?[*]f32, ?[*]f32, u32) callconv(.c) void, .{ .name = "mf_audio_render_offline" });

    // 1. Live DOM + BVH spatial index + rect query
    const dom_ptr = create_dom_fn();
    try std.testing.expect(dom_ptr != null);
    defer destroy_dom_fn(dom_ptr);

    const html =
        \\<div id="root" style="display: grid; grid-template-columns: 120px 120px; gap: 20px; padding: 10px;">
        \\  <button id="b0" style="height: 40px;">A</button>
        \\  <button id="b1" style="height: 40px;">B</button>
        \\  <div id="hidden" style="display: none; width: 100px; height: 40px;">Hidden</div>
        \\</div>
    ;
    try std.testing.expect(mount_fn(dom_ptr, DOM_INVALID, html.ptr, html.len) != DOM_INVALID);
    _ = layout_fn(dom_ptr, 400.0, 300.0, 1.0 / 60.0);

    const b0 = by_id_fn(dom_ptr, "b0");
    const b1 = by_id_fn(dom_ptr, "b1");
    const hidden = by_id_fn(dom_ptr, "hidden");
    try std.testing.expect(b0 != DOM_INVALID and b1 != DOM_INVALID and hidden != DOM_INVALID);

    const bvh = mf_dom_bvh_create() orelse return error.OutOfMemory;
    defer mf_dom_bvh_destroy(bvh);

    const indexed = mf_dom_bvh_build_from_dom(dom_ptr, bvh);
    try std.testing.expectEqual(@as(u32, 3), indexed);

    var hits: [8]u32 = undefined;
    const hit_n = bvh_query_fn(bvh, .{ .x = 160.0, .y = 15.0, .w = 20.0, .h = 20.0 }, &hits, 8);
    var found_b1 = false;
    for (hits[0..hit_n]) |hid| {
        try std.testing.expect(hid != hidden);
        if (hid == b1) found_b1 = true;
    }
    try std.testing.expect(found_b1);

    // 2. XPBD chain + sync to DOM nodes
    const xpbd = mf_dom_xpbd_create(0.0, 980.0, 0.2) orelse return error.OutOfMemory;
    defer mf_dom_xpbd_destroy(xpbd);
    try std.testing.expectEqual(@as(u32, 2), mf_dom_xpbd_reset_chain(xpbd, 10.0, 10.0, 30.0, 2, 1.0, 6.0, 0.0001, true));
    mf_dom_xpbd_impulse(xpbd, 1, 50.0, 120.0);
    mf_dom_xpbd_step(xpbd, 1.0 / 60.0, 4);
    const sync_nodes = [_]u32{ b0, b1 };
    try std.testing.expectEqual(@as(u32, 2), mf_dom_xpbd_sync_nodes(dom_ptr, xpbd, &sync_nodes, 2, 5.0, 5.0));

    // 3. Particles, Ripples & Shake
    const particles = mf_dom_particles_create(42) orelse return error.OutOfMemory;
    defer mf_dom_particles_destroy(particles);
    mf_dom_particles_confetti(particles, 100.0, 100.0, 16);
    try std.testing.expectEqual(@as(u32, 16), mf_dom_particles_active_count(particles));
    try std.testing.expect(mf_dom_particles_step(particles, 1.0 / 60.0));

    const ripples = mf_dom_ripples_create() orelse return error.OutOfMemory;
    defer mf_dom_ripples_destroy(ripples);
    mf_dom_ripples_spawn(ripples, 50.0, 50.0, 80.0, 0.4, 0.2, 0.6, 1.0, 0.9);
    try std.testing.expectEqual(@as(u32, 1), mf_dom_ripples_active_count(ripples));
    try std.testing.expect(mf_dom_ripples_step(ripples, 0.016));

    var sh = Shake{};
    mf_dom_shake_trigger(&sh, 0.8, 28.0, 4.0);
    try std.testing.expect(mf_dom_shake_apply_node(dom_ptr, b0, &sh, 0.016));

    // 4. Canvas, Graph, Editor, SVG, SignalStore
    const cv_ptr = mf_dom_canvas_create() orelse return error.OutOfMemory;
    defer mf_dom_canvas_destroy(cv_ptr);
    try std.testing.expect(mf_dom_canvas_set_tool(cv_ptr, 1));
    try std.testing.expect(mf_dom_canvas_set_color(cv_ptr, 0.2, 0.8, 0.9, 1.0));
    try std.testing.expect(mf_dom_canvas_stroke_begin(cv_ptr, 10.0, 20.0, 0.8));

    const gr = mf_dom_graph_create() orelse return error.OutOfMemory;
    defer mf_dom_graph_destroy(gr);
    const gn0 = mf_dom_graph_add_node(gr, 0, 0, 100, 50, 1);
    const gn1 = mf_dom_graph_add_node(gr, 200, 0, 100, 50, 2);
    const gp0 = mf_dom_graph_add_port(gr, @intCast(gn0), 1, 1, 100, 25);
    const gp1 = mf_dom_graph_add_port(gr, @intCast(gn1), 0, 1, 0, 25);
    const ge = mf_dom_graph_add_edge(gr, @intCast(gp0), @intCast(gp1));
    try std.testing.expect(ge >= 0);
    try std.testing.expect(mf_dom_graph_remove_edge(gr, @intCast(ge)));
    try std.testing.expect(mf_dom_graph_remove_node(gr, @intCast(gn1)));

    const ed = mf_dom_editor_create(4096) orelse return error.OutOfMemory;
    defer mf_dom_editor_destroy(ed);
    const sample = "hello metalforge world";
    try std.testing.expect(mf_dom_editor_set_text(ed, sample.ptr, sample.len));
    try std.testing.expect(mf_dom_editor_delete_range(ed, 6, 11));
    var out_txt: [64]u8 = undefined;
    const ntxt = mf_dom_editor_get_text(ed, &out_txt, out_txt.len);
    try std.testing.expectEqualStrings("hello world", out_txt[0..ntxt]);
    try std.testing.expect(mf_dom_editor_undo(ed));
    const ntxt2 = mf_dom_editor_get_text(ed, &out_txt, out_txt.len);
    try std.testing.expectEqualStrings(sample, out_txt[0..ntxt2]);

    try std.testing.expectEqual(@as(i32, 31), mf_dom_svg_icon_id("sparkles"));
    try std.testing.expectEqual(@as(i32, 19), mf_dom_svg_icon_id("CHEVRON_RIGHT"));
    try std.testing.expectEqual(@as(i32, -1), mf_dom_svg_icon_id("nonexistent"));

    const sdoc = mf_dom_svg_doc_create() orelse return error.OutOfMemory;
    defer mf_dom_svg_doc_destroy(sdoc);
    const xml = "<svg viewBox=\"0 0 24 24\"><circle cx=\"12\" cy=\"12\" r=\"10\" fill=\"#fff\"/></svg>";
    try std.testing.expect(mf_dom_svg_parse_doc(xml.ptr, xml.len, sdoc));
    const sdoc_real: *const sv.SvgDoc = @ptrCast(@alignCast(sdoc));
    try std.testing.expectEqual(@as(u32, 1), sdoc_real.shape_count);

    const sigs = mf_dom_signal_store_create() orelse return error.OutOfMemory;
    defer mf_dom_signal_store_destroy(sigs);
    const sf = mf_dom_signal_create_f32(sigs, 1.5);
    try std.testing.expect(mf_dom_signal_set_f32(sigs, sf, 3.25));
    try std.testing.expectApproxEqAbs(@as(f32, 3.25), mf_dom_signal_get_f32(sigs, sf, 0.0), 1e-5);
    _ = mf_dom_signal_flush(sigs);

    // 5. Audio scope -> spectrum bridge
    var al: [512]f32 = undefined;
    var ar: [512]f32 = undefined;
    audio_reset_fn();
    audio_tone_fn(1000.0, 1000.0, 0.05, 0.4, 0.0, 0.0);
    audio_render_fn(&al, &ar, 512);
    var lin: [129]f32 = undefined;
    var db: [129]f32 = undefined;
    try std.testing.expectEqual(@as(u32, 129), mf_dom_audio_get_spectrum(&lin, &db, 256));
    try std.testing.expectEqual(@as(u32, 0), mf_dom_audio_get_spectrum(&lin, &db, 100));

    // Null & NaN safety checks
    mf_dom_bvh_destroy(null);
    mf_dom_xpbd_destroy(null);
    mf_dom_particles_destroy(null);
    mf_dom_ripples_destroy(null);
    mf_dom_canvas_destroy(null);
    mf_dom_graph_destroy(null);
    mf_dom_editor_destroy(null);
    mf_dom_svg_doc_destroy(null);
    mf_dom_signal_store_destroy(null);
    try std.testing.expectEqual(@as(u32, 0), mf_dom_bvh_build_from_dom(null, null));
    try std.testing.expectEqual(@as(u32, 0), mf_dom_xpbd_sync_nodes(null, null, null, 0, math.nan(f32), math.inf(f32)));

    // 6. Strict zero-leak budget audit across all 9 heap factories
    {
        const b_pre = budget_stats_fn(null);
        const t1 = mf_dom_bvh_create().?;
        const t2 = mf_dom_xpbd_create(0, 980, 0.2).?;
        const t3 = mf_dom_particles_create(1).?;
        const t4 = mf_dom_ripples_create().?;
        const t5 = mf_dom_canvas_create().?;
        const t6 = mf_dom_graph_create().?;
        const t7 = mf_dom_editor_create(2048).?;
        const t8 = mf_dom_svg_doc_create().?;
        const t9 = mf_dom_signal_store_create().?;
        const b_mid = budget_stats_fn(null);
        try std.testing.expectEqual(b_pre.live_objects + 9, b_mid.live_objects);
        try std.testing.expect(b_mid.current_bytes > b_pre.current_bytes);

        mf_dom_bvh_dtor(t1);
        mf_dom_xpbd_dtor(t2);
        mf_dom_particles_dtor(t3);
        mf_dom_ripples_dtor(t4);
        mf_dom_canvas_dtor(t5);
        mf_dom_graph_dtor(t6);
        mf_dom_editor_dtor(t7);
        mf_dom_svg_doc_dtor(t8);
        mf_dom_signal_store_dtor(t9);
        const b_post = budget_stats_fn(null);
        try std.testing.expectEqual(b_pre.live_objects, b_post.live_objects);
        try std.testing.expectEqual(b_pre.current_bytes, b_post.current_bytes);
    }
}
