const std = @import("std");
const math = std.math;

// =========================================================================
// MetalForge Native Drawing Canvas Engine
// Zero-per-frame-heap, infinite Retina zoom, 8-layer stack, non-destructive
// O(1) undo/redo, 4-wide NEON AABB frustum culling, Catmull-Rom variable-width
// AA triangle ribbons, exact 32-byte MfVecVertex ABI & zero-alloc SVG export.
// =========================================================================

pub const MAX_LAYERS: usize = 8;
pub const MAX_STROKES: usize = 1024;
pub const MAX_POINTS: usize = 65536;
pub const MAX_UNDO: usize = 256;
pub const ACTIVE_MAX_POINTS: usize = 4096;
pub const LAYER_NAME_MAX: usize = 32;

pub const MIN_ZOOM: f32 = 0.05;
pub const MAX_ZOOM: f32 = 64.0;

const CANVAS_MAGIC: u32 = 0x4D46_4356; // "MFCV"
const CANVAS_DEAD_MAGIC: u32 = 0xDEAD_C417;

var g_next_generation: std.atomic.Value(u32) = std.atomic.Value(u32).init(1);

// =========================================================================
// Public C-ABI Types (Exact ABI match with include/mf_canvas.h & MfVecVertex)
// =========================================================================

pub const CanvasVert = extern struct {
    pos: [2]f32 = .{ 0.0, 0.0 },
    edge_aa: f32 = 1.0,
    _pad: f32 = 0.0,
    color: [4]f32 = .{ 1.0, 1.0, 1.0, 1.0 },
};

comptime {
    if (@sizeOf(CanvasVert) != 32) @compileError("CanvasVert must be exactly 32 bytes to match MfVecVertex");
    if (@offsetOf(CanvasVert, "pos") != 0) @compileError("CanvasVert.pos offset must be 0");
    if (@offsetOf(CanvasVert, "edge_aa") != 8) @compileError("CanvasVert.edge_aa offset must be 8");
    if (@offsetOf(CanvasVert, "_pad") != 12) @compileError("CanvasVert._pad offset must be 12");
    if (@offsetOf(CanvasVert, "color") != 16) @compileError("CanvasVert.color offset must be 16");
}

pub const Tool = enum(u32) {
    pen = 0,
    marker = 1,
    glow_brush = 2,
    line = 3,
    rect = 4,
    ellipse = 5,
    arrow = 6,
    eraser = 7,
    pan = 8,
};

pub const Camera = extern struct {
    pan_x: f32 = 0.0,
    pan_y: f32 = 0.0,
    zoom: f32 = 1.0,
};

pub const Brush = extern struct {
    tool: u32 = @intFromEnum(Tool.pen),
    color: [4]f32 = .{ 0.95, 0.97, 1.0, 1.0 },
    size: f32 = 4.0,
    opacity: f32 = 1.0,
    smoothing: f32 = 0.45,
    pressure_sensitivity: f32 = 0.75,
    filled: bool = false,
    layer_idx: u8 = 0,
    _pad: [2]u8 = .{ 0, 0 },
};

pub const Point = extern struct {
    x: f32 = 0.0,
    y: f32 = 0.0,
    width: f32 = 4.0,
};

pub const Layer = extern struct {
    name: [LAYER_NAME_MAX]u8 = @splat(0),
    opacity: f32 = 1.0,
    visible: bool = true,
    locked: bool = false,
    _pad: [2]u8 = .{ 0, 0 },
};

pub const Stroke = extern struct {
    point_offset: u32 = 0,
    point_count: u32 = 0,
    color: [4]f32 = .{ 1.0, 1.0, 1.0, 1.0 },
    size: f32 = 4.0,
    opacity: f32 = 1.0,
    hidden_by_op: u32 = 0,
    tool: u8 = @intFromEnum(Tool.pen),
    layer_idx: u8 = 0,
    filled: bool = false,
    visible: bool = false,
};

const UndoKind = enum(u8) {
    add_stroke = 0,
    erase_stroke = 1,
    clear_batch = 2,
};

pub const UndoOp = extern struct {
    group_id: u32 = 0,
    op_id: u32 = 0,
    stroke_idx: u16 = 0,
    watermark: u16 = 0,
    kind: u8 = 0,
    layer_mask: u8 = 0,
    _pad: [2]u8 = .{ 0, 0 },
};

comptime {
    if (@sizeOf(Point) != 12) @compileError("Point must be tightly packed 12 bytes");
    if (@sizeOf(Stroke) != 40) @compileError("Stroke must be tightly packed 40 bytes");
    if (@sizeOf(UndoOp) != 16) @compileError("UndoOp must be tightly packed 16 bytes");
}

pub const Canvas = extern struct {
    revision: u64 = 1,
    magic: u32 = CANVAS_MAGIC,
    generation: u32 = 0,
    camera: Camera = .{},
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
    active_brush: Brush = .{},
    stab_x: f32 = 0.0,
    stab_y: f32 = 0.0,
    last_raw_x: f32 = 0.0,
    last_raw_y: f32 = 0.0,
    smooth_pressure: f32 = 0.5,
    has_active: bool = false,
    active_erasing: bool = false,
    heap_owned: bool = false,
    _pad0: u8 = 0,
    layers: [MAX_LAYERS]Layer = @splat(.{}),
    strokes: [MAX_STROKES]Stroke = @splat(.{}),
    aabb_min_x: [MAX_STROKES]f32 = @splat(0.0),
    aabb_min_y: [MAX_STROKES]f32 = @splat(0.0),
    aabb_max_x: [MAX_STROKES]f32 = @splat(0.0),
    aabb_max_y: [MAX_STROKES]f32 = @splat(0.0),
    undo_ops: [MAX_UNDO]UndoOp = @splat(.{}),
    active_points: [ACTIVE_MAX_POINTS]Point = @splat(.{}),
    points: [MAX_POINTS]Point = @splat(.{}),
};

// =========================================================================
// Internal Safety & Numeric Helpers
// =========================================================================

inline fn isValidCanvas(c: *const Canvas) bool {
    return c.magic == CANVAS_MAGIC and c.generation != 0;
}

inline fn finiteOr(v: f32, fallback: f32) f32 {
    return if (math.isFinite(v)) v else fallback;
}

inline fn clampF32(v: f32, lo: f32, hi: f32) f32 {
    if (!math.isFinite(v)) return lo;
    return @max(lo, @min(hi, v));
}

inline fn lerpF32(a: f32, b: f32, t: f32) f32 {
    return a + (b - a) * t;
}

inline fn isShapeTool(tool: u32) bool {
    return tool == @intFromEnum(Tool.line) or
        tool == @intFromEnum(Tool.rect) or
        tool == @intFromEnum(Tool.ellipse) or
        tool == @intFromEnum(Tool.arrow);
}

inline fn isFreehandTool(tool: u32) bool {
    return tool == @intFromEnum(Tool.pen) or
        tool == @intFromEnum(Tool.marker) or
        tool == @intFromEnum(Tool.glow_brush);
}

fn copyLayerName(dst: *[LAYER_NAME_MAX]u8, src: []const u8) void {
    @memset(dst, 0);
    const n = @min(src.len, LAYER_NAME_MAX - 1);
    @memcpy(dst[0..n], src[0..n]);
}

fn sanitizeBrush(in_brush: Brush) Brush {
    var b = in_brush;
    if (b.tool > @intFromEnum(Tool.pan)) b.tool = @intFromEnum(Tool.pen);
    for (0..4) |i| {
        b.color[i] = clampF32(b.color[i], 0.0, 1.0);
    }
    b.size = clampF32(finiteOr(b.size, 4.0), 0.25, 256.0);
    b.opacity = clampF32(finiteOr(b.opacity, 1.0), 0.0, 1.0);
    b.smoothing = clampF32(finiteOr(b.smoothing, 0.45), 0.0, 0.98);
    b.pressure_sensitivity = clampF32(finiteOr(b.pressure_sensitivity, 0.75), 0.0, 1.0);
    if (b.layer_idx >= MAX_LAYERS) b.layer_idx = MAX_LAYERS - 1;
    b._pad = .{ 0, 0 };
    return b;
}

fn computeStrokeWidth(brush: Brush, pressure: f32) f32 {
    const p = clampF32(pressure, 0.05, 1.0);
    const sens = brush.pressure_sensitivity;
    const scale: f32 = switch (brush.tool) {
        @intFromEnum(Tool.pen) => lerpF32(1.0, 0.30 + 1.15 * p, sens),
        @intFromEnum(Tool.marker) => lerpF32(1.0, 0.85 + 0.25 * p, sens),
        @intFromEnum(Tool.glow_brush) => lerpF32(1.0, 0.50 + 0.90 * p, sens),
        else => 1.0,
    };
    return clampF32(brush.size * scale, 0.5, 512.0);
}

// =========================================================================
// Lifecycle
// =========================================================================

pub fn init(canvas: *Canvas) void {
    const was_heap = canvas.heap_owned and canvas.magic == CANVAS_MAGIC;
    canvas.revision = 1;
    canvas.magic = CANVAS_MAGIC;
    canvas.generation = g_next_generation.fetchAdd(1, .monotonic);
    canvas.camera = .{ .pan_x = 0.0, .pan_y = 0.0, .zoom = 1.0 };
    canvas.layer_count = 3;
    canvas.active_layer = 0;
    canvas.stroke_count = 0;
    canvas.point_count = 0;
    canvas.undo_cursor = 0;
    canvas.undo_len = 0;
    canvas.next_op_id = 1;
    canvas.next_group_id = 1;
    canvas.active_eraser_group = 0;
    canvas.active_point_count = 0;
    canvas.active_brush = defaultBrush(@intFromEnum(Tool.pen));
    canvas.stab_x = 0.0;
    canvas.stab_y = 0.0;
    canvas.last_raw_x = 0.0;
    canvas.last_raw_y = 0.0;
    canvas.smooth_pressure = 0.5;
    canvas.has_active = false;
    canvas.active_erasing = false;
    canvas.heap_owned = was_heap;
    canvas._pad0 = 0;

    const default_names = [MAX_LAYERS][]const u8{
        "Background",
        "Vector Ink",
        "Annotations",
        "Layer 4",
        "Layer 5",
        "Layer 6",
        "Layer 7",
        "Layer 8",
    };
    for (0..MAX_LAYERS) |i| {
        canvas.layers[i] = .{
            .opacity = 1.0,
            .visible = true,
            .locked = false,
        };
        copyLayerName(&canvas.layers[i].name, default_names[i]);
    }
}

pub fn create() ?*Canvas {
    const c = std.heap.page_allocator.create(Canvas) catch return null;
    c.magic = 0;
    c.heap_owned = false;
    init(c);
    c.heap_owned = true;
    return c;
}

pub fn destroy(canvas: ?*Canvas) void {
    const c = canvas orelse return;
    if (!isValidCanvas(c)) return;
    const owned = c.heap_owned;
    c.magic = CANVAS_DEAD_MAGIC;
    c.generation = 0;
    c.heap_owned = false;
    if (owned) {
        std.heap.page_allocator.destroy(c);
    }
}

pub fn defaultBrush(tool: u32) Brush {
    return switch (tool) {
        @intFromEnum(Tool.marker) => .{
            .tool = @intFromEnum(Tool.marker),
            .color = .{ 1.0, 0.78, 0.18, 1.0 },
            .size = 16.0,
            .opacity = 0.48,
            .smoothing = 0.55,
            .pressure_sensitivity = 0.25,
            .filled = false,
            .layer_idx = 0,
        },
        @intFromEnum(Tool.glow_brush) => .{
            .tool = @intFromEnum(Tool.glow_brush),
            .color = .{ 0.28, 0.76, 1.0, 1.0 },
            .size = 18.0,
            .opacity = 0.72,
            .smoothing = 0.60,
            .pressure_sensitivity = 0.55,
            .filled = false,
            .layer_idx = 0,
        },
        @intFromEnum(Tool.line),
        @intFromEnum(Tool.rect),
        @intFromEnum(Tool.ellipse),
        @intFromEnum(Tool.arrow),
        => .{
            .tool = tool,
            .color = .{ 0.40, 0.88, 1.0, 1.0 },
            .size = 3.5,
            .opacity = 1.0,
            .smoothing = 0.0,
            .pressure_sensitivity = 0.0,
            .filled = false,
            .layer_idx = 0,
        },
        @intFromEnum(Tool.eraser) => .{
            .tool = @intFromEnum(Tool.eraser),
            .color = .{ 1.0, 1.0, 1.0, 1.0 },
            .size = 24.0,
            .opacity = 1.0,
            .smoothing = 0.0,
            .pressure_sensitivity = 0.0,
            .filled = false,
            .layer_idx = 0,
        },
        @intFromEnum(Tool.pan) => .{
            .tool = @intFromEnum(Tool.pan),
            .color = .{ 1.0, 1.0, 1.0, 1.0 },
            .size = 4.0,
            .opacity = 1.0,
            .smoothing = 0.0,
            .pressure_sensitivity = 0.0,
            .filled = false,
            .layer_idx = 0,
        },
        else => .{
            .tool = @intFromEnum(Tool.pen),
            .color = .{ 0.94, 0.97, 1.0, 1.0 },
            .size = 4.5,
            .opacity = 1.0,
            .smoothing = 0.45,
            .pressure_sensitivity = 0.75,
            .filled = false,
            .layer_idx = 0,
        },
    };
}

// =========================================================================
// Infinite Camera
// =========================================================================

pub fn screenToWorld(
    canvas: *const Canvas,
    sx: f32,
    sy: f32,
    vp_x: f32,
    vp_y: f32,
    vp_w: f32,
    vp_h: f32,
) ?[2]f32 {
    if (!isValidCanvas(canvas)) return null;
    if (!math.isFinite(sx) or !math.isFinite(sy) or
        !math.isFinite(vp_x) or !math.isFinite(vp_y) or
        !math.isFinite(vp_w) or !math.isFinite(vp_h)) return null;
    const zoom = clampF32(canvas.camera.zoom, MIN_ZOOM, MAX_ZOOM);
    const cx = vp_x + vp_w * 0.5;
    const cy = vp_y + vp_h * 0.5;
    return .{
        canvas.camera.pan_x + (sx - cx) / zoom,
        canvas.camera.pan_y + (sy - cy) / zoom,
    };
}

pub fn worldToScreen(
    canvas: *const Canvas,
    wx: f32,
    wy: f32,
    vp_x: f32,
    vp_y: f32,
    vp_w: f32,
    vp_h: f32,
) ?[2]f32 {
    if (!isValidCanvas(canvas)) return null;
    if (!math.isFinite(wx) or !math.isFinite(wy) or
        !math.isFinite(vp_x) or !math.isFinite(vp_y) or
        !math.isFinite(vp_w) or !math.isFinite(vp_h)) return null;
    const zoom = clampF32(canvas.camera.zoom, MIN_ZOOM, MAX_ZOOM);
    const cx = vp_x + vp_w * 0.5;
    const cy = vp_y + vp_h * 0.5;
    return .{
        cx + (wx - canvas.camera.pan_x) * zoom,
        cy + (wy - canvas.camera.pan_y) * zoom,
    };
}

pub fn zoomAt(
    canvas: *Canvas,
    sx: f32,
    sy: f32,
    vp_x: f32,
    vp_y: f32,
    vp_w: f32,
    vp_h: f32,
    zoom_factor: f32,
) void {
    if (!isValidCanvas(canvas)) return;
    if (!math.isFinite(zoom_factor) or zoom_factor <= 0.0) return;
    const world_before = screenToWorld(canvas, sx, sy, vp_x, vp_y, vp_w, vp_h) orelse return;
    const old_zoom = clampF32(canvas.camera.zoom, MIN_ZOOM, MAX_ZOOM);
    const new_zoom = clampF32(old_zoom * zoom_factor, MIN_ZOOM, MAX_ZOOM);
    const cx = vp_x + vp_w * 0.5;
    const cy = vp_y + vp_h * 0.5;
    canvas.camera.zoom = new_zoom;
    canvas.camera.pan_x = world_before[0] - (sx - cx) / new_zoom;
    canvas.camera.pan_y = world_before[1] - (sy - cy) / new_zoom;
    canvas.revision += 1;
}

pub fn panBy(canvas: *Canvas, screen_dx: f32, screen_dy: f32) void {
    if (!isValidCanvas(canvas)) return;
    if (!math.isFinite(screen_dx) or !math.isFinite(screen_dy)) return;
    const zoom = clampF32(canvas.camera.zoom, MIN_ZOOM, MAX_ZOOM);
    canvas.camera.pan_x -= screen_dx / zoom;
    canvas.camera.pan_y -= screen_dy / zoom;
    canvas.revision += 1;
}

pub fn resetView(canvas: *Canvas) void {
    if (!isValidCanvas(canvas)) return;
    canvas.camera = .{ .pan_x = 0.0, .pan_y = 0.0, .zoom = 1.0 };
    canvas.revision += 1;
}

// =========================================================================
// Undo / Redo Stack Helpers (Non-Destructive, O(1) per stroke/clear)
// =========================================================================

fn pushUndoOp(canvas: *Canvas, op: UndoOp) void {
    // Discard redo tail above undo_cursor
    if (canvas.undo_cursor < canvas.undo_len) {
        // Reclaim top-most undone stroke slots if cleanly at the end of storage
        var idx = canvas.undo_len;
        while (idx > canvas.undo_cursor) {
            idx -= 1;
            const dead = canvas.undo_ops[idx];
            if (dead.kind == @intFromEnum(UndoKind.add_stroke) and
                @as(u32, dead.stroke_idx) + 1 == canvas.stroke_count and
                !canvas.strokes[dead.stroke_idx].visible)
            {
                const s = canvas.strokes[dead.stroke_idx];
                if (s.point_offset + s.point_count == canvas.point_count) {
                    canvas.point_count = s.point_offset;
                }
                canvas.stroke_count -= 1;
            }
        }
        canvas.undo_len = canvas.undo_cursor;
    }

    if (canvas.undo_len >= MAX_UNDO) {
        // Shift left by 1 (bounded 256 * 16B = 4 KiB, rare once full)
        std.mem.copyForwards(UndoOp, canvas.undo_ops[0 .. MAX_UNDO - 1], canvas.undo_ops[1..MAX_UNDO]);
        canvas.undo_len = MAX_UNDO - 1;
        canvas.undo_cursor = canvas.undo_len;
    }

    canvas.undo_ops[canvas.undo_cursor] = op;
    canvas.undo_cursor += 1;
    canvas.undo_len = canvas.undo_cursor;
}

pub fn undo(canvas: *Canvas) bool {
    if (!isValidCanvas(canvas) or canvas.undo_cursor == 0) return false;
    canvas.active_eraser_group = 0;

    const first_op = canvas.undo_ops[canvas.undo_cursor - 1];
    const target_group = first_op.group_id;

    while (canvas.undo_cursor > 0) {
        const op = canvas.undo_ops[canvas.undo_cursor - 1];
        if (op.group_id != target_group) break;
        canvas.undo_cursor -= 1;

        switch (op.kind) {
            @intFromEnum(UndoKind.add_stroke) => {
                if (op.stroke_idx < canvas.stroke_count) {
                    canvas.strokes[op.stroke_idx].visible = false;
                }
            },
            @intFromEnum(UndoKind.erase_stroke) => {
                if (op.stroke_idx < canvas.stroke_count) {
                    canvas.strokes[op.stroke_idx].visible = true;
                    canvas.strokes[op.stroke_idx].hidden_by_op = 0;
                }
            },
            @intFromEnum(UndoKind.clear_batch) => {
                const limit = @min(@as(u32, op.watermark), canvas.stroke_count);
                for (0..limit) |i| {
                    if (canvas.strokes[i].hidden_by_op == op.op_id) {
                        canvas.strokes[i].visible = true;
                        canvas.strokes[i].hidden_by_op = 0;
                    }
                }
            },
            else => {},
        }
    }

    canvas.revision += 1;
    return true;
}

pub fn redo(canvas: *Canvas) bool {
    if (!isValidCanvas(canvas) or canvas.undo_cursor >= canvas.undo_len) return false;
    canvas.active_eraser_group = 0;

    const first_op = canvas.undo_ops[canvas.undo_cursor];
    const target_group = first_op.group_id;

    while (canvas.undo_cursor < canvas.undo_len) {
        const op = canvas.undo_ops[canvas.undo_cursor];
        if (op.group_id != target_group) break;
        canvas.undo_cursor += 1;

        switch (op.kind) {
            @intFromEnum(UndoKind.add_stroke) => {
                if (op.stroke_idx < canvas.stroke_count) {
                    canvas.strokes[op.stroke_idx].visible = true;
                    canvas.strokes[op.stroke_idx].hidden_by_op = 0;
                }
            },
            @intFromEnum(UndoKind.erase_stroke) => {
                if (op.stroke_idx < canvas.stroke_count) {
                    canvas.strokes[op.stroke_idx].visible = false;
                    canvas.strokes[op.stroke_idx].hidden_by_op = op.op_id;
                }
            },
            @intFromEnum(UndoKind.clear_batch) => {
                const limit = @min(@as(u32, op.watermark), canvas.stroke_count);
                for (0..limit) |i| {
                    const s = &canvas.strokes[i];
                    if (s.visible and s.layer_idx < MAX_LAYERS and ((op.layer_mask & (@as(u8, 1) << @intCast(s.layer_idx))) != 0)) {
                        s.visible = false;
                        s.hidden_by_op = op.op_id;
                    }
                }
            },
            else => {},
        }
    }

    canvas.revision += 1;
    return true;
}

pub fn clearCanvas(canvas: *Canvas) void {
    if (!isValidCanvas(canvas)) return;
    canvas.has_active = false;
    canvas.active_erasing = false;
    canvas.active_eraser_group = 0;
    canvas.active_point_count = 0;

    var any_visible = false;
    for (0..canvas.stroke_count) |i| {
        if (canvas.strokes[i].visible) {
            any_visible = true;
            break;
        }
    }
    if (!any_visible) return;

    const op_id = canvas.next_op_id;
    canvas.next_op_id += 1;
    const group_id = canvas.next_group_id;
    canvas.next_group_id += 1;

    for (0..canvas.stroke_count) |i| {
        if (canvas.strokes[i].visible) {
            canvas.strokes[i].visible = false;
            canvas.strokes[i].hidden_by_op = op_id;
        }
    }

    pushUndoOp(canvas, .{
        .stroke_idx = 0,
        .group_id = group_id,
        .op_id = op_id,
        .watermark = @intCast(canvas.stroke_count),
        .kind = @intFromEnum(UndoKind.clear_batch),
        .layer_mask = 0xFF,
    });
    canvas.revision += 1;
}

// =========================================================================
// 8-Layer Stack
// =========================================================================

pub fn layerSet(
    canvas: *Canvas,
    idx: u32,
    name_opt: ?[]const u8,
    visible: bool,
    locked: bool,
    opacity: f32,
) bool {
    if (!isValidCanvas(canvas) or idx >= MAX_LAYERS) return false;
    var layer = &canvas.layers[idx];
    if (name_opt) |n| {
        copyLayerName(&layer.name, n);
    }
    layer.visible = visible;
    layer.locked = locked;
    layer.opacity = clampF32(finiteOr(opacity, 1.0), 0.0, 1.0);
    if (idx + 1 > canvas.layer_count) {
        canvas.layer_count = idx + 1;
    }
    canvas.revision += 1;
    return true;
}

pub fn layerClear(canvas: *Canvas, idx: u32) bool {
    if (!isValidCanvas(canvas) or idx >= MAX_LAYERS) return false;
    if (canvas.layers[idx].locked) return false;

    const mask: u8 = @as(u8, 1) << @intCast(idx);
    var any_hit = false;
    for (0..canvas.stroke_count) |i| {
        if (canvas.strokes[i].visible and canvas.strokes[i].layer_idx == idx) {
            any_hit = true;
            break;
        }
    }
    if (!any_hit) return true;

    const op_id = canvas.next_op_id;
    canvas.next_op_id += 1;
    const group_id = canvas.next_group_id;
    canvas.next_group_id += 1;

    for (0..canvas.stroke_count) |i| {
        if (canvas.strokes[i].visible and canvas.strokes[i].layer_idx == idx) {
            canvas.strokes[i].visible = false;
            canvas.strokes[i].hidden_by_op = op_id;
        }
    }

    pushUndoOp(canvas, .{
        .stroke_idx = 0,
        .group_id = group_id,
        .op_id = op_id,
        .watermark = @intCast(canvas.stroke_count),
        .kind = @intFromEnum(UndoKind.clear_batch),
        .layer_mask = mask,
    });
    canvas.revision += 1;
    return true;
}

// =========================================================================
// Stroke Input & Eraser
// =========================================================================

pub fn strokeBegin(
    canvas: *Canvas,
    world_x: f32,
    world_y: f32,
    pressure_in: f32,
    brush_in: Brush,
) bool {
    if (!isValidCanvas(canvas)) return false;
    if (!math.isFinite(world_x) or !math.isFinite(world_y)) return false;

    const brush = sanitizeBrush(brush_in);
    if (brush.tool == @intFromEnum(Tool.pan)) return false;

    const layer_idx = brush.layer_idx;
    if (canvas.layers[layer_idx].locked) return false;

    if (layer_idx + 1 > canvas.layer_count) {
        canvas.layer_count = layer_idx + 1;
    }
    canvas.active_layer = layer_idx;

    // Commit any lingering active stroke so nothing is dropped (even when switching to eraser)
    if (canvas.has_active) {
        _ = strokeEnd(canvas);
    }

    if (brush.tool == @intFromEnum(Tool.eraser)) {
        canvas.active_brush = brush;
        canvas.active_erasing = true;
        canvas.active_eraser_group = 0;
        canvas.has_active = false;
        _ = eraseAtWithGroup(canvas, world_x, world_y, @max(1.0, brush.size * 0.5), &canvas.active_eraser_group);
        return true;
    }

    const p0: f32 = if (math.isFinite(pressure_in) and pressure_in > 0.0)
        clampF32(pressure_in, 0.05, 1.0)
    else
        0.65;
    const w0 = computeStrokeWidth(brush, p0);

    canvas.active_brush = brush;
    canvas.active_points[0] = .{
        .x = world_x,
        .y = world_y,
        .width = w0,
    };
    canvas.active_point_count = 1;
    canvas.stab_x = world_x;
    canvas.stab_y = world_y;
    canvas.last_raw_x = world_x;
    canvas.last_raw_y = world_y;
    canvas.smooth_pressure = p0;
    canvas.has_active = true;
    canvas.active_erasing = false;
    canvas.active_eraser_group = 0;
    canvas.revision += 1;
    return true;
}

pub fn strokePoint(
    canvas: *Canvas,
    world_x: f32,
    world_y: f32,
    pressure_in: f32,
    constrain_shift: bool,
) bool {
    if (!isValidCanvas(canvas)) return false;
    if (!math.isFinite(world_x) or !math.isFinite(world_y)) return false;

    if (canvas.active_erasing) {
        _ = eraseAtWithGroup(canvas, world_x, world_y, @max(1.0, canvas.active_brush.size * 0.5), &canvas.active_eraser_group);
        return true;
    }

    if (!canvas.has_active or canvas.active_point_count == 0) return false;

    const brush = canvas.active_brush;

    // Shape tools: keep anchor [0] and update live constrained endpoint [1]
    if (isShapeTool(brush.tool)) {
        const p0 = canvas.active_points[0];
        var ex = world_x;
        var ey = world_y;
        const dx = world_x - p0.x;
        const dy = world_y - p0.y;

        if (constrain_shift) {
            if (brush.tool == @intFromEnum(Tool.line) or brush.tool == @intFromEnum(Tool.arrow)) {
                const len = @sqrt(dx * dx + dy * dy);
                if (len > 1e-4) {
                    const ang = math.atan2(dy, dx);
                    const step = math.pi / 4.0;
                    const snapped = @round(ang / step) * step;
                    ex = p0.x + @cos(snapped) * len;
                    ey = p0.y + @sin(snapped) * len;
                }
            } else {
                // RECT or ELLIPSE: square/circle preserving quadrant sign
                const side = @max(@abs(dx), @abs(dy));
                ex = p0.x + (if (dx >= 0.0) side else -side);
                ey = p0.y + (if (dy >= 0.0) side else -side);
            }
        }

        canvas.active_points[1] = .{
            .x = ex,
            .y = ey,
            .width = brush.size,
        };
        canvas.active_point_count = 2;
        canvas.last_raw_x = ex;
        canvas.last_raw_y = ey;
        canvas.revision += 1;
        return true;
    }

    // Freehand tools: distance dedup + exponential stabilizer + velocity pressure fallback
    const raw_dx = world_x - canvas.last_raw_x;
    const raw_dy = world_y - canvas.last_raw_y;
    const raw_dist = @sqrt(raw_dx * raw_dx + raw_dy * raw_dy);

    const zoom_scale = @max(1.0, canvas.camera.zoom);
    const min_step = @max(0.15, (brush.size * 0.12) / zoom_scale);
    if (raw_dist < min_step) return false;

    canvas.last_raw_x = world_x;
    canvas.last_raw_y = world_y;

    // Velocity-derived pressure fallback when caller supplies <= 0 or NaN (e.g. mouse input)
    const target_pressure: f32 = if (math.isFinite(pressure_in) and pressure_in > 0.0)
        clampF32(pressure_in, 0.05, 1.0)
    else blk: {
        // Slower drag -> fuller ink (0.88), fast flick -> slender taper (0.28)
        const speed_norm = clampF32(raw_dist / 36.0, 0.0, 1.0);
        break :blk lerpF32(0.88, 0.28, speed_norm);
    };

    canvas.smooth_pressure = lerpF32(canvas.smooth_pressure, target_pressure, 0.35);

    // Exponential stabilizer
    const alpha = 1.0 - brush.smoothing * 0.82;
    canvas.stab_x = lerpF32(canvas.stab_x, world_x, alpha);
    canvas.stab_y = lerpF32(canvas.stab_y, world_y, alpha);

    // Dedup against previous stabilized point
    const prev = canvas.active_points[canvas.active_point_count - 1];
    const sdx = canvas.stab_x - prev.x;
    const sdy = canvas.stab_y - prev.y;
    if (sdx * sdx + sdy * sdy < min_step * min_step * 0.25) return false;

    if (canvas.active_point_count >= ACTIVE_MAX_POINTS) return false;

    const w = computeStrokeWidth(brush, canvas.smooth_pressure);
    canvas.active_points[canvas.active_point_count] = .{
        .x = canvas.stab_x,
        .y = canvas.stab_y,
        .width = w,
    };
    canvas.active_point_count += 1;
    canvas.revision += 1;
    return true;
}

fn computeStrokeAabb(tool: u32, size: f32, pts: []const Point) [4]f32 {
    if (pts.len == 0) return .{ 0, 0, 0, 0 };
    var min_x = pts[0].x;
    var min_y = pts[0].y;
    var max_x = pts[0].x;
    var max_y = pts[0].y;
    var max_w = @max(size, pts[0].width);

    for (pts[1..]) |p| {
        if (p.x < min_x) min_x = p.x;
        if (p.y < min_y) min_y = p.y;
        if (p.x > max_x) max_x = p.x;
        if (p.y > max_y) max_y = p.y;
        if (p.width > max_w) max_w = p.width;
    }

    var pad = max_w * 0.5 + 2.0;
    if (tool == @intFromEnum(Tool.glow_brush)) {
        pad += max_w * 1.1 + 4.0;
    } else if (tool == @intFromEnum(Tool.arrow)) {
        pad += @max(12.0, size * 3.0);
    }

    return .{ min_x - pad, min_y - pad, max_x + pad, max_y + pad };
}

pub fn strokeEnd(canvas: *Canvas) bool {
    if (!isValidCanvas(canvas)) return false;

    if (canvas.active_erasing) {
        canvas.active_erasing = false;
        canvas.active_eraser_group = 0;
        return true;
    }

    if (!canvas.has_active or canvas.active_point_count == 0) {
        canvas.has_active = false;
        return false;
    }

    // For stabilized freehand strokes with >1 points, pull tail gently to final cursor position
    if (isFreehandTool(canvas.active_brush.tool) and
        canvas.active_point_count >= 2 and
        canvas.active_point_count < ACTIVE_MAX_POINTS)
    {
        const last = canvas.active_points[canvas.active_point_count - 1];
        const dx = canvas.last_raw_x - last.x;
        const dy = canvas.last_raw_y - last.y;
        if (dx * dx + dy * dy > 1.0) {
            canvas.active_points[canvas.active_point_count] = .{
                .x = lerpF32(last.x, canvas.last_raw_x, 0.7),
                .y = lerpF32(last.y, canvas.last_raw_y, 0.7),
                .width = last.width,
            };
            canvas.active_point_count += 1;
        }
    }

    // Reclaim redo-dead top strokes before checking capacity
    if (canvas.undo_cursor < canvas.undo_len) {
        var idx = canvas.undo_len;
        while (idx > canvas.undo_cursor) {
            idx -= 1;
            const dead = canvas.undo_ops[idx];
            if (dead.kind == @intFromEnum(UndoKind.add_stroke) and
                @as(u32, dead.stroke_idx) + 1 == canvas.stroke_count and
                !canvas.strokes[dead.stroke_idx].visible)
            {
                const s = canvas.strokes[dead.stroke_idx];
                if (s.point_offset + s.point_count == canvas.point_count) {
                    canvas.point_count = s.point_offset;
                }
                canvas.stroke_count -= 1;
            }
        }
        canvas.undo_len = canvas.undo_cursor;
    }

    if (canvas.stroke_count >= MAX_STROKES or canvas.point_count >= MAX_POINTS) {
        canvas.has_active = false;
        canvas.active_point_count = 0;
        return false;
    }

    const avail_pts = MAX_POINTS - canvas.point_count;
    const copy_n: u32 = @intCast(@min(@as(usize, canvas.active_point_count), avail_pts));
    if (copy_n == 0) {
        canvas.has_active = false;
        canvas.active_point_count = 0;
        return false;
    }

    // NOTE: Even when copy_n == 1 (ZERO stroke_point calls = single click!),
    // we commit a valid stroke that tessellates as a crisp round dot!
    const pt_offset = canvas.point_count;
    @memcpy(canvas.points[pt_offset .. pt_offset + copy_n], canvas.active_points[0..copy_n]);
    canvas.point_count += copy_n;

    const brush = canvas.active_brush;
    const aabb = computeStrokeAabb(brush.tool, brush.size, canvas.points[pt_offset .. pt_offset + copy_n]);

    const sidx = canvas.stroke_count;
    canvas.strokes[sidx] = .{
        .point_offset = pt_offset,
        .point_count = copy_n,
        .color = brush.color,
        .size = brush.size,
        .opacity = brush.opacity,
        .hidden_by_op = 0,
        .tool = @intCast(brush.tool),
        .layer_idx = brush.layer_idx,
        .filled = brush.filled,
        .visible = true,
    };
    canvas.aabb_min_x[sidx] = aabb[0];
    canvas.aabb_min_y[sidx] = aabb[1];
    canvas.aabb_max_x[sidx] = aabb[2];
    canvas.aabb_max_y[sidx] = aabb[3];
    canvas.stroke_count += 1;

    const op_id = canvas.next_op_id;
    canvas.next_op_id += 1;
    const group_id = canvas.next_group_id;
    canvas.next_group_id += 1;

    pushUndoOp(canvas, .{
        .stroke_idx = @intCast(sidx),
        .group_id = group_id,
        .op_id = op_id,
        .watermark = @intCast(canvas.stroke_count),
        .kind = @intFromEnum(UndoKind.add_stroke),
        .layer_mask = @as(u8, 1) << @intCast(brush.layer_idx),
    });

    canvas.has_active = false;
    canvas.active_point_count = 0;
    canvas.revision += 1;
    return true;
}

fn distSqPointToSegment(px: f32, py: f32, ax: f32, ay: f32, bx: f32, by: f32) f32 {
    const abx = bx - ax;
    const aby = by - ay;
    const ab_len2 = abx * abx + aby * aby;
    if (ab_len2 < 1e-8) {
        const dx = px - ax;
        const dy = py - ay;
        return dx * dx + dy * dy;
    }
    const t = clampF32(((px - ax) * abx + (py - ay) * aby) / ab_len2, 0.0, 1.0);
    const cx = ax + abx * t;
    const cy = ay + aby * t;
    const dx = px - cx;
    const dy = py - cy;
    return dx * dx + dy * dy;
}

fn hitTestStroke(canvas: *const Canvas, stroke_idx: usize, wx: f32, wy: f32, radius: f32) bool {
    const s = &canvas.strokes[stroke_idx];
    // Fast world-space AABB reject using SoA AABB arrays
    if (wx + radius < canvas.aabb_min_x[stroke_idx] or wx - radius > canvas.aabb_max_x[stroke_idx] or
        wy + radius < canvas.aabb_min_y[stroke_idx] or wy - radius > canvas.aabb_max_y[stroke_idx])
    {
        return false;
    }
    if (s.point_count == 0 or s.point_offset + s.point_count > canvas.point_count) return false;
    const pts = canvas.points[s.point_offset .. s.point_offset + s.point_count];

    // Single-click dot hit test
    if (pts.len == 1) {
        const dx = wx - pts[0].x;
        const dy = wy - pts[0].y;
        const r = radius + pts[0].width * 0.5;
        return dx * dx + dy * dy <= r * r;
    }

    if (@as(u32, s.tool) == @intFromEnum(Tool.rect)) {
        const x0 = @min(pts[0].x, pts[1].x);
        const y0 = @min(pts[0].y, pts[1].y);
        const x1 = @max(pts[0].x, pts[1].x);
        const y1 = @max(pts[0].y, pts[1].y);
        if (s.filled) {
            return wx >= x0 - radius and wx <= x1 + radius and wy >= y0 - radius and wy <= y1 + radius;
        }
        const thr = radius + s.size * 0.5;
        const thr2 = thr * thr;
        return distSqPointToSegment(wx, wy, x0, y0, x1, y0) <= thr2 or
            distSqPointToSegment(wx, wy, x1, y0, x1, y1) <= thr2 or
            distSqPointToSegment(wx, wy, x1, y1, x0, y1) <= thr2 or
            distSqPointToSegment(wx, wy, x0, y1, x0, y0) <= thr2;
    }

    if (@as(u32, s.tool) == @intFromEnum(Tool.ellipse)) {
        const cx = (pts[0].x + pts[1].x) * 0.5;
        const cy = (pts[0].y + pts[1].y) * 0.5;
        const rx = @abs(pts[1].x - pts[0].x) * 0.5;
        const ry = @abs(pts[1].y - pts[0].y) * 0.5;
        const pad = radius + (if (s.filled) 0.0 else s.size * 0.5);
        const erx = @max(1.0, rx + pad);
        const ery = @max(1.0, ry + pad);
        const ox = (wx - cx) / erx;
        const oy = (wy - cy) / ery;
        if (ox * ox + oy * oy > 1.0) return false;
        if (s.filled) return true;
        // Check not strictly inside hollow center
        const irx = rx - pad;
        const iry = ry - pad;
        if (irx > 1.0 and iry > 1.0) {
            const ix = (wx - cx) / irx;
            const iy = (wy - cy) / iry;
            if (ix * ix + iy * iy < 1.0) return false;
        }
        return true;
    }

    // Freehand / LINE / ARROW: point-to-segment distance check
    for (0..pts.len - 1) |i| {
        const a = pts[i];
        const b = pts[i + 1];
        const thr = radius + @max(a.width, b.width) * 0.5;
        if (distSqPointToSegment(wx, wy, a.x, a.y, b.x, b.y) <= thr * thr) {
            return true;
        }
    }
    return false;
}

fn eraseAtWithGroup(canvas: *Canvas, world_x: f32, world_y: f32, radius_in: f32, group_id_ptr: *u32) u32 {
    if (!isValidCanvas(canvas)) return 0;
    if (!math.isFinite(world_x) or !math.isFinite(world_y)) return 0;
    const radius = clampF32(finiteOr(radius_in, 8.0), 0.5, 512.0);

    const active = @min(canvas.active_layer, MAX_LAYERS - 1);
    if (canvas.layers[active].locked or !canvas.layers[active].visible) return 0;

    var erased: u32 = 0;

    for (0..canvas.stroke_count) |i| {
        var s = &canvas.strokes[i];
        if (!s.visible or s.layer_idx != active) continue;
        if (!hitTestStroke(canvas, i, world_x, world_y, radius)) continue;

        if (group_id_ptr.* == 0) {
            group_id_ptr.* = canvas.next_group_id;
            canvas.next_group_id += 1;
        }
        const op_id = canvas.next_op_id;
        canvas.next_op_id += 1;

        s.visible = false;
        s.hidden_by_op = op_id;
        pushUndoOp(canvas, .{
            .stroke_idx = @intCast(i),
            .group_id = group_id_ptr.*,
            .op_id = op_id,
            .watermark = @intCast(canvas.stroke_count),
            .kind = @intFromEnum(UndoKind.erase_stroke),
            .layer_mask = @as(u8, 1) << @intCast(active),
        });
        erased += 1;
    }

    if (erased > 0) {
        canvas.revision += 1;
    }
    return erased;
}

pub fn eraseAt(canvas: *Canvas, world_x: f32, world_y: f32, radius_in: f32) u32 {
    var group_id: u32 = 0;
    return eraseAtWithGroup(canvas, world_x, world_y, radius_in, &group_id);
}

// =========================================================================
// Direct GPU Triangle Mesh Tessellator (Zero-Alloc, 4-Wide NEON Culling)
// =========================================================================

const ScreenPt = struct {
    x: f32,
    y: f32,
    hw: f32,
};

const MeshBuilder = struct {
    verts: []CanvasVert,
    indices: []u32,
    vcount: u32 = 0,
    icount: u32 = 0,
    truncated: bool = false,

    inline fn addVert(self: *MeshBuilder, x: f32, y: f32, aa: f32, col: [4]f32) ?u32 {
        if (self.vcount >= self.verts.len) {
            self.truncated = true;
            return null;
        }
        if (!math.isFinite(x) or !math.isFinite(y)) return null;
        const id = self.vcount;
        self.verts[id] = .{
            .pos = .{ x, y },
            .edge_aa = aa,
            ._pad = 0.0,
            .color = col,
        };
        self.vcount += 1;
        return id;
    }

    inline fn addTri(self: *MeshBuilder, a: u32, b: u32, c: u32) void {
        if (self.icount + 3 > self.indices.len) {
            self.truncated = true;
            return;
        }
        self.indices[self.icount] = a;
        self.indices[self.icount + 1] = b;
        self.indices[self.icount + 2] = c;
        self.icount += 3;
    }

    inline fn addQuad(self: *MeshBuilder, a: u32, b: u32, c: u32, d: u32) void {
        if (self.icount + 6 > self.indices.len) {
            self.truncated = true;
            return;
        }
        self.indices[self.icount] = a;
        self.indices[self.icount + 1] = b;
        self.indices[self.icount + 2] = c;
        self.indices[self.icount + 3] = a;
        self.indices[self.icount + 4] = c;
        self.indices[self.icount + 5] = d;
        self.icount += 6;
    }

    const HALF_CAP_STEP_COS = blk: {
        var t: [15]f32 = @splat(1.0);
        for (1..15) |s| t[s] = @cos(math.pi / @as(f32, @floatFromInt(s)));
        break :blk t;
    };
    const HALF_CAP_STEP_SIN = blk: {
        var t: [15]f32 = @splat(0.0);
        for (1..15) |s| t[s] = @sin(math.pi / @as(f32, @floatFromInt(s)));
        break :blk t;
    };

    fn emitDisc(self: *MeshBuilder, cx: f32, cy: f32, r_in: f32, feather: f32, col: [4]f32) void {
        const r = @max(0.5, r_in);
        const segs: u32 = @intFromFloat(clampF32(@ceil(r * 1.4), 12.0, 36.0));
        const center = self.addVert(cx, cy, 1.0, col) orelse return;
        const r_out = r + feather;
        const step_ang: f32 = (2.0 * math.pi) / @as(f32, @floatFromInt(segs));
        const rot_c = @cos(step_ang);
        const rot_s = @sin(step_ang);
        var ca: f32 = 1.0;
        var sa: f32 = 0.0;

        var first_in: u32 = 0;
        var first_out: u32 = 0;
        var prev_in: u32 = 0;
        var prev_out: u32 = 0;

        for (0..segs) |i| {
            const vi = self.addVert(cx + ca * r, cy + sa * r, 1.0, col) orelse return;
            const vo = self.addVert(cx + ca * r_out, cy + sa * r_out, 0.0, col) orelse return;
            if (i == 0) {
                first_in = vi;
                first_out = vo;
            } else {
                self.addTri(center, prev_in, vi);
                self.addQuad(prev_in, prev_out, vo, vi);
            }
            prev_in = vi;
            prev_out = vo;
            const nca = ca * rot_c - sa * rot_s;
            const nsa = sa * rot_c + ca * rot_s;
            ca = nca;
            sa = nsa;
        }
        self.addTri(center, prev_in, first_in);
        self.addQuad(prev_in, prev_out, first_out, first_in);
    }

    fn emitHalfCap(
        self: *MeshBuilder,
        cx: f32,
        cy: f32,
        nx: f32,
        ny: f32,
        tx: f32, // outward cap direction
        ty: f32,
        hw: f32,
        feather: f32,
        col: [4]f32,
    ) void {
        const r = @max(0.4, hw);
        const steps: u32 = @intFromFloat(clampF32(@ceil(r * 0.7), 5.0, 14.0));
        const r_out = r + feather;
        const need_v: usize = 1 + 2 * (@as(usize, steps) + 1);
        const need_i: usize = 9 * @as(usize, steps);

        const cross = nx * ty - ny * tx;
        const rot_c = HALF_CAP_STEP_COS[steps];
        const rot_s = if (cross >= 0.0) HALF_CAP_STEP_SIN[steps] else -HALF_CAP_STEP_SIN[steps];
        var ca = nx;
        var sa = ny;

        // Fast unchecked batch path when buffers have headroom and inputs are finite
        if (self.vcount + need_v <= self.verts.len and self.icount + need_i <= self.indices.len and
            math.isFinite(cx) and math.isFinite(cy) and math.isFinite(r_out) and
            math.isFinite(nx) and math.isFinite(ny))
        {
            const verts = self.verts;
            const indices = self.indices;
            var vc = self.vcount;
            var ic = self.icount;
            const center = vc;
            verts[vc] = .{ .pos = .{ cx, cy }, .edge_aa = 1.0, ._pad = 0.0, .color = col };
            vc += 1;

            var prev_in: u32 = 0;
            var prev_out: u32 = 0;
            for (0..steps + 1) |i| {
                const vx_c = if (i == steps) -nx else ca;
                const vy_c = if (i == steps) -ny else sa;
                const vi = vc;
                const vo = vc + 1;
                verts[vi] = .{ .pos = .{ cx + vx_c * r, cy + vy_c * r }, .edge_aa = 1.0, ._pad = 0.0, .color = col };
                verts[vo] = .{ .pos = .{ cx + vx_c * r_out, cy + vy_c * r_out }, .edge_aa = 0.0, ._pad = 0.0, .color = col };
                vc += 2;
                if (i > 0) {
                    indices[ic] = center;
                    indices[ic + 1] = prev_in;
                    indices[ic + 2] = vi;
                    indices[ic + 3] = prev_in;
                    indices[ic + 4] = prev_out;
                    indices[ic + 5] = vo;
                    indices[ic + 6] = prev_in;
                    indices[ic + 7] = vo;
                    indices[ic + 8] = vi;
                    ic += 9;
                }
                prev_in = vi;
                prev_out = vo;
                const nca = ca * rot_c - sa * rot_s;
                const nsa = sa * rot_c + ca * rot_s;
                ca = nca;
                sa = nsa;
            }
            self.vcount = vc;
            self.icount = ic;
            return;
        }

        const center = self.addVert(cx, cy, 1.0, col) orelse return;
        var prev_in: u32 = 0;
        var prev_out: u32 = 0;
        for (0..steps + 1) |i| {
            const vx_c = if (i == steps) -nx else ca;
            const vy_c = if (i == steps) -ny else sa;
            const vi = self.addVert(cx + vx_c * r, cy + vy_c * r, 1.0, col) orelse return;
            const vo = self.addVert(cx + vx_c * r_out, cy + vy_c * r_out, 0.0, col) orelse return;
            if (i > 0) {
                self.addTri(center, prev_in, vi);
                self.addQuad(prev_in, prev_out, vo, vi);
            }
            prev_in = vi;
            prev_out = vo;
            const nca = ca * rot_c - sa * rot_s;
            const nsa = sa * rot_c + ca * rot_s;
            ca = nca;
            sa = nsa;
        }
    }

    /// Streaming 3-point sliding-window antialiased ribbon builder (O(1) stack, unlimited subdivided points).
    const RibbonStreamer = struct {
        mb: *MeshBuilder,
        feather: f32,
        col: [4]f32,
        p0: ScreenPt = undefined,
        p1: ScreenPt = undefined,
        last_pushed: ScreenPt = undefined,
        has_p0: bool = false,
        has_p1: bool = false,
        has_prev_t: bool = false,
        prev_tx: f32 = 1.0,
        prev_ty: f32 = 0.0,
        prev_ol: u32 = 0,
        prev_il: u32 = 0,
        prev_ir: u32 = 0,
        prev_or: u32 = 0,
        has_prev_ring: bool = false,
        end_tx: f32 = 1.0,
        end_ty: f32 = 0.0,
        end_nx: f32 = 0.0,
        end_ny: f32 = 1.0,

        inline fn emitRing(self: *RibbonStreamer, p: ScreenPt, tx: f32, ty: f32, miter_scale: f32) void {
            const nx = -ty;
            const ny = tx;
            self.end_tx = tx;
            self.end_ty = ty;
            self.end_nx = nx;
            self.end_ny = ny;

            const hw_in = @max(0.35, p.hw) * miter_scale;
            const hw_out = hw_in + self.feather * miter_scale;
            const nx_out = nx * hw_out;
            const ny_out = ny * hw_out;
            const nx_in = nx * hw_in;
            const ny_in = ny * hw_in;

            const mb = self.mb;
            const need_i: usize = if (self.has_prev_ring) 18 else 0;
            if (mb.vcount + 4 <= mb.verts.len and mb.icount + need_i <= mb.indices.len and
                math.isFinite(p.x) and math.isFinite(p.y) and math.isFinite(nx_out) and math.isFinite(ny_out))
            {
                const ol = mb.vcount;
                const il = ol + 1;
                const ir = ol + 2;
                const or_ = ol + 3;
                const col = self.col;
                mb.verts[ol] = .{ .pos = .{ p.x + nx_out, p.y + ny_out }, .edge_aa = 0.0, ._pad = 0.0, .color = col };
                mb.verts[il] = .{ .pos = .{ p.x + nx_in, p.y + ny_in }, .edge_aa = 1.0, ._pad = 0.0, .color = col };
                mb.verts[ir] = .{ .pos = .{ p.x - nx_in, p.y - ny_in }, .edge_aa = 1.0, ._pad = 0.0, .color = col };
                mb.verts[or_] = .{ .pos = .{ p.x - nx_out, p.y - ny_out }, .edge_aa = 0.0, ._pad = 0.0, .color = col };
                mb.vcount = ol + 4;

                if (self.has_prev_ring) {
                    const ic = mb.icount;
                    const idx = mb.indices;
                    const p_ol = self.prev_ol;
                    const p_il = self.prev_il;
                    const p_ir = self.prev_ir;
                    const p_or = self.prev_or;
                    idx[ic] = p_ol;
                    idx[ic + 1] = p_il;
                    idx[ic + 2] = il;
                    idx[ic + 3] = p_ol;
                    idx[ic + 4] = il;
                    idx[ic + 5] = ol;
                    idx[ic + 6] = p_il;
                    idx[ic + 7] = p_ir;
                    idx[ic + 8] = ir;
                    idx[ic + 9] = p_il;
                    idx[ic + 10] = ir;
                    idx[ic + 11] = il;
                    idx[ic + 12] = p_ir;
                    idx[ic + 13] = p_or;
                    idx[ic + 14] = or_;
                    idx[ic + 15] = p_ir;
                    idx[ic + 16] = or_;
                    idx[ic + 17] = ir;
                    mb.icount = ic + 18;
                }
                self.prev_ol = ol;
                self.prev_il = il;
                self.prev_ir = ir;
                self.prev_or = or_;
                self.has_prev_ring = true;
                return;
            }

            const ol = mb.addVert(p.x + nx_out, p.y + ny_out, 0.0, self.col) orelse return;
            const il = mb.addVert(p.x + nx_in, p.y + ny_in, 1.0, self.col) orelse return;
            const ir = mb.addVert(p.x - nx_in, p.y - ny_in, 1.0, self.col) orelse return;
            const or_ = mb.addVert(p.x - nx_out, p.y - ny_out, 0.0, self.col) orelse return;

            if (self.has_prev_ring) {
                mb.addQuad(self.prev_ol, self.prev_il, il, ol);
                mb.addQuad(self.prev_il, self.prev_ir, ir, il);
                mb.addQuad(self.prev_ir, self.prev_or, or_, ir);
            }
            self.prev_ol = ol;
            self.prev_il = il;
            self.prev_ir = ir;
            self.prev_or = or_;
            self.has_prev_ring = true;
        }

        fn push(self: *RibbonStreamer, pt: ScreenPt, force: bool) void {
            if (self.mb.truncated) return;
            if (!self.has_p0) {
                self.p0 = pt;
                self.last_pushed = pt;
                self.has_p0 = true;
                return;
            }
            const dx_last = pt.x - self.last_pushed.x;
            const dy_last = pt.y - self.last_pushed.y;
            const d2_last = dx_last * dx_last + dy_last * dy_last;
            if (!force and d2_last < 0.04) return;
            if (d2_last <= 1e-8) {
                if (self.has_p1) self.p1.hw = pt.hw;
                return;
            }
            self.last_pushed = pt;

            if (!self.has_p1) {
                const dx = pt.x - self.p0.x;
                const dy = pt.y - self.p0.y;
                const d2 = dx * dx + dy * dy;
                if (d2 <= 1e-8) return;
                const inv_d = 1.0 / @sqrt(d2);
                const stx = dx * inv_d;
                const sty = dy * inv_d;
                const snx = -sty;
                const sny = stx;
                self.mb.emitHalfCap(self.p0.x, self.p0.y, snx, sny, -stx, -sty, self.p0.hw, self.feather, self.col);
                if (self.mb.truncated) return;
                self.emitRing(self.p0, stx, sty, 1.0);
                self.p1 = pt;
                self.prev_tx = stx;
                self.prev_ty = sty;
                self.has_prev_t = true;
                self.has_p1 = true;
                return;
            }

            // Emit interior join ring at self.p1 using cached prev tangent + single sqrt for next segment!
            const dx1 = pt.x - self.p1.x;
            const dy1 = pt.y - self.p1.y;
            const l1_sq = dx1 * dx1 + dy1 * dy1;
            const has_l1 = l1_sq > 1e-8;

            var tx = self.end_tx;
            var ty = self.end_ty;
            var miter_scale: f32 = 1.0;
            if (has_l1) {
                const inv_l1 = 1.0 / @sqrt(l1_sq);
                const t1x = dx1 * inv_l1;
                const t1y = dy1 * inv_l1;
                if (self.has_prev_t) {
                    const t0x = self.prev_tx;
                    const t0y = self.prev_ty;
                    const bx = t0x + t1x;
                    const by = t0y + t1y;
                    const bl_sq = bx * bx + by * by;
                    if (bl_sq > 1e-6) {
                        const inv_bl = 1.0 / @sqrt(bl_sq);
                        tx = bx * inv_bl;
                        ty = by * inv_bl;
                        const dot = @min(@as(f32, 1.0), @max(@as(f32, 0.45), t0x * tx + t0y * ty));
                        miter_scale = @min(@as(f32, 1.65), 1.0 / dot);
                    } else {
                        tx = t1x;
                        ty = t1y;
                    }
                } else {
                    tx = t1x;
                    ty = t1y;
                }
                self.prev_tx = t1x;
                self.prev_ty = t1y;
                self.has_prev_t = true;
            } else if (self.has_prev_t) {
                tx = self.prev_tx;
                ty = self.prev_ty;
            }

            self.emitRing(self.p1, tx, ty, miter_scale);
            self.p0 = self.p1;
            self.p1 = pt;
        }

        fn finish(self: *RibbonStreamer) void {
            if (!self.has_p0 or self.mb.truncated) return;
            if (!self.has_p1) {
                self.mb.emitDisc(self.p0.x, self.p0.y, self.p0.hw, self.feather, self.col);
                return;
            }
            const tx = if (self.has_prev_t) self.prev_tx else self.end_tx;
            const ty = if (self.has_prev_t) self.prev_ty else self.end_ty;
            self.emitRing(self.p1, tx, ty, 1.0);
            if (!self.mb.truncated) {
                self.mb.emitHalfCap(self.p1.x, self.p1.y, self.end_nx, self.end_ny, self.end_tx, self.end_ty, self.p1.hw, self.feather, self.col);
            }
        }
    };

    /// Emits a zero-overdraw continuous variable-width antialiased triangle ribbon with round caps.
    fn emitRibbon(self: *MeshBuilder, spine: []const ScreenPt, feather: f32, col: [4]f32) void {
        if (spine.len == 0) return;
        var rs = RibbonStreamer{ .mb = self, .feather = feather, .col = col };
        for (spine, 0..) |pt, i| {
            rs.push(pt, i + 1 == spine.len);
            if (self.truncated) return;
        }
        rs.finish();
    }

    fn emitFilledRect(self: *MeshBuilder, x0: f32, y0: f32, x1: f32, y1: f32, feather: f32, col: [4]f32) void {
        const in0 = self.addVert(x0, y0, 1.0, col) orelse return;
        const in1 = self.addVert(x1, y0, 1.0, col) orelse return;
        const in2 = self.addVert(x1, y1, 1.0, col) orelse return;
        const in3 = self.addVert(x0, y1, 1.0, col) orelse return;
        self.addQuad(in0, in1, in2, in3);

        const o0 = self.addVert(x0 - feather, y0 - feather, 0.0, col) orelse return;
        const o1 = self.addVert(x1 + feather, y0 - feather, 0.0, col) orelse return;
        const o2 = self.addVert(x1 + feather, y1 + feather, 0.0, col) orelse return;
        const o3 = self.addVert(x0 - feather, y1 + feather, 0.0, col) orelse return;
        self.addQuad(o0, o1, in1, in0);
        self.addQuad(o1, o2, in2, in1);
        self.addQuad(o2, o3, in3, in2);
        self.addQuad(o3, o0, in0, in3);
    }

    fn emitStrokedRect(self: *MeshBuilder, x0: f32, y0: f32, x1: f32, y1: f32, hw: f32, feather: f32, col: [4]f32) void {
        const w = x1 - x0;
        const h = y1 - y0;
        if (hw * 2.0 >= @min(w, h)) {
            self.emitFilledRect(x0 - hw, y0 - hw, x1 + hw, y1 + hw, feather, col);
            return;
        }

        const ox0 = x0 - hw;
        const oy0 = y0 - hw;
        const ox1 = x1 + hw;
        const oy1 = y1 + hw;
        const ix0 = x0 + hw;
        const iy0 = y0 + hw;
        const ix1 = x1 - hw;
        const iy1 = y1 - hw;

        // 4 rings: outer_aa(0), outer_solid(1), inner_solid(1), inner_aa(0)
        const oa0 = self.addVert(ox0 - feather, oy0 - feather, 0.0, col) orelse return;
        const oa1 = self.addVert(ox1 + feather, oy0 - feather, 0.0, col) orelse return;
        const oa2 = self.addVert(ox1 + feather, oy1 + feather, 0.0, col) orelse return;
        const oa3 = self.addVert(ox0 - feather, oy1 + feather, 0.0, col) orelse return;

        const os0 = self.addVert(ox0, oy0, 1.0, col) orelse return;
        const os1 = self.addVert(ox1, oy0, 1.0, col) orelse return;
        const os2 = self.addVert(ox1, oy1, 1.0, col) orelse return;
        const os3 = self.addVert(ox0, oy1, 1.0, col) orelse return;

        const is0 = self.addVert(ix0, iy0, 1.0, col) orelse return;
        const is1 = self.addVert(ix1, iy0, 1.0, col) orelse return;
        const is2 = self.addVert(ix1, iy1, 1.0, col) orelse return;
        const is3 = self.addVert(ix0, iy1, 1.0, col) orelse return;

        const f_in = @min(feather, @min(ix1 - ix0, iy1 - iy0) * 0.45);
        const ia0 = self.addVert(ix0 + f_in, iy0 + f_in, 0.0, col) orelse return;
        const ia1 = self.addVert(ix1 - f_in, iy0 + f_in, 0.0, col) orelse return;
        const ia2 = self.addVert(ix1 - f_in, iy1 - f_in, 0.0, col) orelse return;
        const ia3 = self.addVert(ix0 + f_in, iy1 - f_in, 0.0, col) orelse return;

        // Outer feather ring
        self.addQuad(oa0, oa1, os1, os0);
        self.addQuad(oa1, oa2, os2, os1);
        self.addQuad(oa2, oa3, os3, os2);
        self.addQuad(oa3, oa0, os0, os3);

        // Solid stroke frame
        self.addQuad(os0, os1, is1, is0);
        self.addQuad(os1, os2, is2, is1);
        self.addQuad(os2, os3, is3, is2);
        self.addQuad(os3, os0, is0, is3);

        // Inner feather ring
        self.addQuad(is0, is1, ia1, ia0);
        self.addQuad(is1, is2, ia2, ia1);
        self.addQuad(is2, is3, ia3, ia2);
        self.addQuad(is3, is0, ia0, ia3);
    }

    fn emitFilledEllipse(self: *MeshBuilder, cx: f32, cy: f32, rx: f32, ry: f32, feather: f32, col: [4]f32) void {
        const max_r = @max(rx, ry);
        const segs: u32 = @intFromFloat(clampF32(@ceil(max_r * 0.85), 18.0, 72.0));
        const center = self.addVert(cx, cy, 1.0, col) orelse return;
        const two_pi: f32 = 2.0 * math.pi;

        var first_in: u32 = 0;
        var first_out: u32 = 0;
        var prev_in: u32 = 0;
        var prev_out: u32 = 0;

        for (0..segs) |i| {
            const ang = two_pi * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(segs));
            const ca = @cos(ang);
            const sa = @sin(ang);
            const vi = self.addVert(cx + ca * rx, cy + sa * ry, 1.0, col) orelse return;
            const vo = self.addVert(cx + ca * (rx + feather), cy + sa * (ry + feather), 0.0, col) orelse return;
            if (i == 0) {
                first_in = vi;
                first_out = vo;
            } else {
                self.addTri(center, prev_in, vi);
                self.addQuad(prev_in, prev_out, vo, vi);
            }
            prev_in = vi;
            prev_out = vo;
        }
        self.addTri(center, prev_in, first_in);
        self.addQuad(prev_in, prev_out, first_out, first_in);
    }

    fn emitStrokedEllipse(self: *MeshBuilder, cx: f32, cy: f32, rx: f32, ry: f32, hw: f32, feather: f32, col: [4]f32) void {
        if (hw >= @min(rx, ry)) {
            self.emitFilledEllipse(cx, cy, rx + hw, ry + hw, feather, col);
            return;
        }
        const max_r = @max(rx, ry) + hw;
        const segs: u32 = @intFromFloat(clampF32(@ceil(max_r * 0.85), 20.0, 72.0));
        const two_pi: f32 = 2.0 * math.pi;

        const orx = rx + hw;
        const ory = ry + hw;
        const irx = rx - hw;
        const iry = ry - hw;
        const f_in = @min(feather, @min(irx, iry) * 0.45);

        var f_oa: u32 = 0;
        var f_os: u32 = 0;
        var f_is: u32 = 0;
        var f_ia: u32 = 0;
        var p_oa: u32 = 0;
        var p_os: u32 = 0;
        var p_is: u32 = 0;
        var p_ia: u32 = 0;

        for (0..segs) |i| {
            const ang = two_pi * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(segs));
            const ca = @cos(ang);
            const sa = @sin(ang);
            const oa = self.addVert(cx + ca * (orx + feather), cy + sa * (ory + feather), 0.0, col) orelse return;
            const os = self.addVert(cx + ca * orx, cy + sa * ory, 1.0, col) orelse return;
            const is_ = self.addVert(cx + ca * irx, cy + sa * iry, 1.0, col) orelse return;
            const ia = self.addVert(cx + ca * (irx - f_in), cy + sa * (iry - f_in), 0.0, col) orelse return;
            if (i == 0) {
                f_oa = oa;
                f_os = os;
                f_is = is_;
                f_ia = ia;
            } else {
                self.addQuad(p_oa, p_os, os, oa);
                self.addQuad(p_os, p_is, is_, os);
                self.addQuad(p_is, p_ia, ia, is_);
            }
            p_oa = oa;
            p_os = os;
            p_is = is_;
            p_ia = ia;
        }
        self.addQuad(p_oa, p_os, f_os, f_oa);
        self.addQuad(p_os, p_is, f_is, f_os);
        self.addQuad(p_is, p_ia, f_ia, f_is);
    }

    fn emitArrow(self: *MeshBuilder, x0: f32, y0: f32, x1: f32, y1: f32, hw: f32, feather: f32, col: [4]f32) void {
        const dx = x1 - x0;
        const dy = y1 - y0;
        const len = @sqrt(dx * dx + dy * dy);
        if (len < 1.0) {
            self.emitDisc(x0, y0, hw, feather, col);
            return;
        }
        const tx = dx / len;
        const ty = dy / len;
        const nx = -ty;
        const ny = tx;

        const head_len = @min(len * 0.45, @max(10.0, hw * 5.2));
        const head_hw = @max(hw * 2.4, head_len * 0.52);

        const shaft_end_x = x1 - tx * (head_len * 0.72);
        const shaft_end_y = y1 - ty * (head_len * 0.72);
        const shaft_pts = [2]ScreenPt{
            .{ .x = x0, .y = y0, .hw = hw },
            .{ .x = shaft_end_x, .y = shaft_end_y, .hw = hw },
        };
        self.emitRibbon(&shaft_pts, feather, col);

        // Filled arrowhead triangle with AA feather skirt
        const bx = x1 - tx * head_len;
        const by = y1 - ty * head_len;
        const wl_x = bx + nx * head_hw;
        const wl_y = by + ny * head_hw;
        const wr_x = bx - nx * head_hw;
        const wr_y = by - ny * head_hw;

        const v_tip = self.addVert(x1, y1, 1.0, col) orelse return;
        const v_wl = self.addVert(wl_x, wl_y, 1.0, col) orelse return;
        const v_wr = self.addVert(wr_x, wr_y, 1.0, col) orelse return;
        self.addTri(v_tip, v_wl, v_wr);

        // Outer AA edge vertices pushed outward from triangle centroid
        const cx = (x1 + wl_x + wr_x) / 3.0;
        const cy = (y1 + wl_y + wr_y) / 3.0;
        const o_tip = self.addVert(x1 + tx * feather * 1.4, y1 + ty * feather * 1.4, 0.0, col) orelse return;
        const dlx = wl_x - cx;
        const dly = wl_y - cy;
        const dll = @max(1e-4, @sqrt(dlx * dlx + dly * dly));
        const o_wl = self.addVert(wl_x + (dlx / dll) * feather, wl_y + (dly / dll) * feather, 0.0, col) orelse return;
        const drx = wr_x - cx;
        const dry = wr_y - cy;
        const drl = @max(1e-4, @sqrt(drx * drx + dry * dry));
        const o_wr = self.addVert(wr_x + (drx / drl) * feather, wr_y + (dry / drl) * feather, 0.0, col) orelse return;

        self.addQuad(v_tip, v_wl, o_wl, o_tip);
        self.addQuad(v_wl, v_wr, o_wr, o_wl);
        self.addQuad(v_wr, v_tip, o_tip, o_wr);
    }
};

inline fn catmullRom(p0: f32, p1: f32, p2: f32, p3: f32, t: f32) f32 {
    const t2 = t * t;
    const t3 = t2 * t;
    return 0.5 * ((2.0 * p1) +
        (-p0 + p2) * t +
        (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 +
        (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3);
}

fn tessellateStrokeGeometry(
    mb: *MeshBuilder,
    tool: u32,
    color_in: [4]f32,
    stroke_opacity: f32,
    layer_opacity: f32,
    size: f32,
    filled: bool,
    pts: []const Point,
    cam: Camera,
    vp_cx: f32,
    vp_cy: f32,
) void {
    if (pts.len == 0 or mb.truncated) return;

    const eff_alpha = clampF32(color_in[3] * stroke_opacity * layer_opacity, 0.0, 1.0);
    if (eff_alpha <= 0.002) return;
    const col = [4]f32{ color_in[0], color_in[1], color_in[2], eff_alpha };

    const zoom = clampF32(cam.zoom, MIN_ZOOM, MAX_ZOOM);

    // Transform helper
    const p0x = vp_cx + (pts[0].x - cam.pan_x) * zoom;
    const p0y = vp_cy + (pts[0].y - cam.pan_y) * zoom;
    const hw0 = @max(0.5, pts[0].width * 0.5 * zoom);

    const feather: f32 = switch (tool) {
        @intFromEnum(Tool.glow_brush) => @max(3.5, hw0 * 1.35),
        @intFromEnum(Tool.marker) => 1.25,
        else => 1.0,
    };

    // Single-click dot (works for EVERY drawing tool — never drops single clicks!)
    if (pts.len == 1) {
        const dot_r = if (tool == @intFromEnum(Tool.glow_brush)) @max(0.6, hw0 * 0.65) else hw0;
        mb.emitDisc(p0x, p0y, dot_r, feather, col);
        return;
    }

    if (isShapeTool(tool)) {
        const p1x = vp_cx + (pts[1].x - cam.pan_x) * zoom;
        const p1y = vp_cy + (pts[1].y - cam.pan_y) * zoom;
        const hw = @max(0.5, size * 0.5 * zoom);
        const d2 = (p1x - p0x) * (p1x - p0x) + (p1y - p0y) * (p1y - p0y);
        if (d2 < 0.25) {
            mb.emitDisc(p0x, p0y, hw, 1.0, col);
            return;
        }
        switch (tool) {
            @intFromEnum(Tool.line) => {
                const seg = [2]ScreenPt{
                    .{ .x = p0x, .y = p0y, .hw = hw },
                    .{ .x = p1x, .y = p1y, .hw = hw },
                };
                mb.emitRibbon(&seg, 1.0, col);
            },
            @intFromEnum(Tool.rect) => {
                const x0 = @min(p0x, p1x);
                const y0 = @min(p0y, p1y);
                const x1 = @max(p0x, p1x);
                const y1 = @max(p0y, p1y);
                if (filled) {
                    mb.emitFilledRect(x0, y0, x1, y1, 1.0, col);
                } else {
                    mb.emitStrokedRect(x0, y0, x1, y1, hw, 1.0, col);
                }
            },
            @intFromEnum(Tool.ellipse) => {
                const ecx = (p0x + p1x) * 0.5;
                const ecy = (p0y + p1y) * 0.5;
                const rx = @max(0.5, @abs(p1x - p0x) * 0.5);
                const ry = @max(0.5, @abs(p1y - p0y) * 0.5);
                if (filled) {
                    mb.emitFilledEllipse(ecx, ecy, rx, ry, 1.0, col);
                } else {
                    mb.emitStrokedEllipse(ecx, ecy, rx, ry, hw, 1.0, col);
                }
            },
            @intFromEnum(Tool.arrow) => {
                mb.emitArrow(p0x, p0y, p1x, p1y, hw, 1.0, col);
            },
            else => {},
        }
        return;
    }

    // Freehand Catmull-Rom spline smoothing streamed directly to GPU ribbon vertices (0 heap, O(1) stack!)
    const is_glow = (tool == @intFromEnum(Tool.glow_brush));
    const core_mul: f32 = if (is_glow) 0.62 else 1.0;
    const n = pts.len;

    var ribbon_feather: f32 = feather;
    if (is_glow) {
        var hw_sum: f32 = 0.0;
        for (pts) |pt| {
            hw_sum += pt.width * 0.5 * zoom;
        }
        const avg_hw = hw_sum / @as(f32, @floatFromInt(n));
        ribbon_feather = @max(3.5, avg_hw * 1.45);
    }

    const hw_scale = 0.5 * zoom * core_mul;
    var rs = MeshBuilder.RibbonStreamer{
        .mb = mb,
        .feather = ribbon_feather,
        .col = col,
    };
    var hw_b = @max(0.45, pts[0].width * hw_scale);
    rs.push(.{ .x = p0x, .y = p0y, .hw = hw_b }, true);

    // Sliding window of screen-space points (transforms each input point once instead of 4x!)
    var ax = p0x;
    var ay = p0y;
    var bx = p0x;
    var by = p0y;
    var cx_ = vp_cx + (pts[1].x - cam.pan_x) * zoom;
    var cy_ = vp_cy + (pts[1].y - cam.pan_y) * zoom;
    var hw_c = @max(0.45, pts[1].width * hw_scale);
    const inv_sub_tbl = [7]f32{ 1.0, 1.0, 0.5, 1.0 / 3.0, 0.25, 0.2, 1.0 / 6.0 };

    for (0..n - 1) |i| {
        const dx_ = if (i + 2 < n) vp_cx + (pts[i + 2].x - cam.pan_x) * zoom else cx_;
        const dy_ = if (i + 2 < n) vp_cy + (pts[i + 2].y - cam.pan_y) * zoom else cy_;

        const sdx = cx_ - bx;
        const sdy = cy_ - by;
        const seg_len_sq = sdx * sdx + sdy * sdy;
        if (seg_len_sq >= 0.0625 or i + 2 == n) {
            const subs: u32 = if (n >= 3) blk: {
                const seg_len = @sqrt(seg_len_sq);
                break :blk @intFromFloat(@min(@as(f32, 6.0), @max(@as(f32, 1.0), @ceil(seg_len * (1.0 / 7.0)))));
            } else 1;

            if (subs == 1) {
                rs.push(.{ .x = cx_, .y = cy_, .hw = hw_c }, i + 2 == n);
                if (mb.truncated) return;
            } else {
                // Hoist Catmull-Rom polynomial coefficients once per segment & evaluate via Horner!
                const c0x = bx;
                const c1x = 0.5 * (cx_ - ax);
                const c2x = 0.5 * (2.0 * ax - 5.0 * bx + 4.0 * cx_ - dx_);
                const c3x = 0.5 * (-ax + 3.0 * bx - 3.0 * cx_ + dx_);

                const c0y = by;
                const c1y = 0.5 * (cy_ - ay);
                const c2y = 0.5 * (2.0 * ay - 5.0 * by + 4.0 * cy_ - dy_);
                const c3y = 0.5 * (-ay + 3.0 * by - 3.0 * cy_ + dy_);

                const dt = inv_sub_tbl[subs];
                const dhw = hw_c - hw_b;
                var t: f32 = dt;
                for (1..subs) |_| {
                    const sx = ((c3x * t + c2x) * t + c1x) * t + c0x;
                    const sy = ((c3y * t + c2y) * t + c1y) * t + c0y;
                    rs.push(.{ .x = sx, .y = sy, .hw = hw_b + dhw * t }, false);
                    if (mb.truncated) return;
                    t += dt;
                }
                rs.push(.{ .x = cx_, .y = cy_, .hw = hw_c }, i + 2 == n);
                if (mb.truncated) return;
            }
        }

        ax = bx;
        ay = by;
        bx = cx_;
        by = cy_;
        cx_ = dx_;
        cy_ = dy_;
        hw_b = hw_c;
        if (i + 2 < n) {
            hw_c = @max(0.45, pts[i + 2].width * hw_scale);
        }
    }

    rs.finish();
}

pub const TessellateResult = struct {
    vert_count: u32 = 0,
    index_count: u32 = 0,
    culled_strokes: u32 = 0,
    valid: bool = false,
};

pub fn tessellateVisible(
    canvas: *const Canvas,
    vp_x: f32,
    vp_y: f32,
    vp_w: f32,
    vp_h: f32,
    out_verts: []CanvasVert,
    out_indices: []u32,
) TessellateResult {
    if (!isValidCanvas(canvas)) return .{};
    if (!math.isFinite(vp_x) or !math.isFinite(vp_y) or
        !math.isFinite(vp_w) or !math.isFinite(vp_h) or
        vp_w <= 0.0 or vp_h <= 0.0) return .{};

    const cam = canvas.camera;
    const zoom = clampF32(cam.zoom, MIN_ZOOM, MAX_ZOOM);
    const vp_cx = vp_x + vp_w * 0.5;
    const vp_cy = vp_y + vp_h * 0.5;
    const half_world_w = (vp_w * 0.5) / zoom;
    const half_world_h = (vp_h * 0.5) / zoom;
    // Account for screen-space AA feather / arrowhead margin at low zoom
    const margin_world = 4.0 / zoom;

    const vp_min_x = cam.pan_x - half_world_w - margin_world;
    const vp_max_x = cam.pan_x + half_world_w + margin_world;
    const vp_min_y = cam.pan_y - half_world_h - margin_world;
    const vp_max_y = cam.pan_y + half_world_h + margin_world;

    // 4-wide NEON SIMD AABB frustum culling across all stored strokes (no wasted 4 KB zero-fill!)
    var in_frustum: [MAX_STROKES]u8 = undefined;
    const sc: usize = @min(@as(usize, canvas.stroke_count), MAX_STROKES);

    const Vec4f = @Vector(4, f32);
    const v_vp_min_x: Vec4f = @splat(vp_min_x);
    const v_vp_max_x: Vec4f = @splat(vp_max_x);
    const v_vp_min_y: Vec4f = @splat(vp_min_y);
    const v_vp_max_y: Vec4f = @splat(vp_max_y);

    var idx: usize = 0;
    while (idx + 4 <= sc) : (idx += 4) {
        const s_min_x: Vec4f = canvas.aabb_min_x[idx..][0..4].*;
        const s_min_y: Vec4f = canvas.aabb_min_y[idx..][0..4].*;
        const s_max_x: Vec4f = canvas.aabb_max_x[idx..][0..4].*;
        const s_max_y: Vec4f = canvas.aabb_max_y[idx..][0..4].*;

        const ok_x1 = s_max_x >= v_vp_min_x;
        const ok_x2 = s_min_x <= v_vp_max_x;
        const ok_y1 = s_max_y >= v_vp_min_y;
        const ok_y2 = s_min_y <= v_vp_max_y;

        inline for (0..4) |lane| {
            in_frustum[idx + lane] = @intFromBool(ok_x1[lane] and ok_x2[lane] and ok_y1[lane] and ok_y2[lane]);
        }
    }
    while (idx < sc) : (idx += 1) {
        const ok = canvas.aabb_max_x[idx] >= vp_min_x and
            canvas.aabb_min_x[idx] <= vp_max_x and
            canvas.aabb_max_y[idx] >= vp_min_y and
            canvas.aabb_min_y[idx] <= vp_max_y;
        in_frustum[idx] = @intFromBool(ok);
    }

    var mb = MeshBuilder{
        .verts = out_verts,
        .indices = out_indices,
    };

    var culled: u32 = 0;

    // Discover populated layers on first pass to skip empty layers in O(1)
    var populated_layers: u8 = 0;
    for (0..sc) |i| {
        const s = &canvas.strokes[i];
        if (s.visible and s.layer_idx < MAX_LAYERS) {
            populated_layers |= @as(u8, 1) << @intCast(s.layer_idx);
        }
    }

    // Render populated visible layers back-to-front (0 .. MAX_LAYERS-1)
    for (0..MAX_LAYERS) |layer_idx| {
        if ((populated_layers & (@as(u8, 1) << @intCast(layer_idx))) == 0) continue;
        const layer = canvas.layers[layer_idx];
        if (!layer.visible or layer.opacity <= 0.002) continue;

        for (0..sc) |i| {
            const s = &canvas.strokes[i];
            if (!s.visible or s.layer_idx != layer_idx) continue;
            if (in_frustum[i] == 0) {
                culled += 1;
                continue;
            }
            if (s.point_count == 0 or s.point_offset + s.point_count > canvas.point_count) continue;
            const pts = canvas.points[s.point_offset .. s.point_offset + s.point_count];
            tessellateStrokeGeometry(
                &mb,
                @as(u32, s.tool),
                s.color,
                s.opacity,
                layer.opacity,
                s.size,
                s.filled,
                pts,
                cam,
                vp_cx,
                vp_cy,
            );
            if (mb.truncated) break;
        }
        if (mb.truncated) break;
    }

    // Render live in-progress stroke on top!
    if (!mb.truncated and canvas.has_active and canvas.active_point_count > 0) {
        const b = canvas.active_brush;
        const lidx = @min(@as(usize, b.layer_idx), MAX_LAYERS - 1);
        const layer = canvas.layers[lidx];
        if (layer.visible and layer.opacity > 0.002) {
            const pts = canvas.active_points[0..@min(@as(usize, canvas.active_point_count), ACTIVE_MAX_POINTS)];
            tessellateStrokeGeometry(
                &mb,
                b.tool,
                b.color,
                b.opacity,
                layer.opacity,
                b.size,
                b.filled,
                pts,
                cam,
                vp_cx,
                vp_cy,
            );
        }
    }

    return .{
        .vert_count = mb.vcount,
        .index_count = mb.icount,
        .culled_strokes = culled,
        .valid = true,
    };
}

// =========================================================================
// Zero-Alloc Vector SVG Export
// =========================================================================

const SvgWriter = struct {
    buf: []u8,
    pos: usize = 0,
    overflow: bool = false,
    count_only: bool = false,

    fn writeBytes(self: *SvgWriter, s: []const u8) void {
        if (self.count_only) {
            self.pos += s.len;
            return;
        }
        if (self.overflow or self.buf.len == 0) return;
        const max_usable = self.buf.len - 1; // keep 1 byte for NUL terminator
        if (self.pos + s.len > max_usable) {
            self.overflow = true;
            return;
        }
        @memcpy(self.buf[self.pos .. self.pos + s.len], s);
        self.pos += s.len;
    }

    fn writeByte(self: *SvgWriter, b: u8) void {
        self.writeBytes(&.{b});
    }

    fn writeU32(self: *SvgWriter, v_in: u32) void {
        var tmp: [12]u8 = undefined;
        var n: usize = 0;
        var v = v_in;
        if (v == 0) {
            self.writeByte('0');
            return;
        }
        while (v > 0) : (v /= 10) {
            tmp[n] = @as(u8, @intCast(v % 10)) + '0';
            n += 1;
        }
        var i: usize = n;
        while (i > 0) {
            i -= 1;
            self.writeByte(tmp[i]);
        }
    }

    fn writeFloat2(self: *SvgWriter, v_in: f32) void {
        const v = clampF32(finiteOr(v_in, 0.0), -1e6, 1e6);
        const scaled: i64 = @intFromFloat(@round(@as(f64, v) * 100.0));
        if (scaled < 0) self.writeByte('-');
        const abs_s: u64 = @abs(scaled);
        const whole: u32 = @intCast(abs_s / 100);
        const frac: u32 = @intCast(abs_s % 100);
        self.writeU32(whole);
        if (frac != 0) {
            self.writeByte('.');
            self.writeByte(@as(u8, @intCast(frac / 10)) + '0');
            const d2 = frac % 10;
            if (d2 != 0) {
                self.writeByte(@as(u8, @intCast(d2)) + '0');
            }
        }
    }

    fn writeHexColor(self: *SvgWriter, col: [4]f32) void {
        const hex = "0123456789abcdef";
        self.writeByte('#');
        inline for (0..3) |ci| {
            const byte: u8 = @intFromFloat(@round(clampF32(col[ci], 0.0, 1.0) * 255.0));
            self.writeByte(hex[byte >> 4]);
            self.writeByte(hex[byte & 0xF]);
        }
    }

    fn writeAttrEscaped(self: *SvgWriter, raw: []const u8) void {
        for (raw) |ch| {
            if (ch == 0) break;
            switch (ch) {
                '<' => self.writeBytes("&lt;"),
                '>' => self.writeBytes("&gt;"),
                '&' => self.writeBytes("&amp;"),
                '"' => self.writeBytes("&quot;"),
                else => self.writeByte(ch),
            }
        }
    }

    fn finish(self: *SvgWriter) bool {
        if (self.count_only) return false;
        if (self.buf.len > 0) {
            self.buf[@min(self.pos, self.buf.len - 1)] = 0;
        }
        return !self.overflow;
    }
};

fn exportSvgInternal(canvas: *const Canvas, out_buf: []u8, count_only: bool, out_len: ?*usize) bool {
    if (out_len) |ol| ol.* = 0;
    if (!isValidCanvas(canvas) or (!count_only and out_buf.len < 2)) {
        if (!count_only and out_buf.len > 0) out_buf[0] = 0;
        return false;
    }

    // Compute tight viewBox across all visible strokes on visible layers
    var min_x: f32 = math.inf(f32);
    var min_y: f32 = math.inf(f32);
    var max_x: f32 = -math.inf(f32);
    var max_y: f32 = -math.inf(f32);
    var any = false;

    const sc = @min(@as(usize, canvas.stroke_count), MAX_STROKES);
    for (0..sc) |i| {
        const s = &canvas.strokes[i];
        if (!s.visible or s.layer_idx >= MAX_LAYERS) continue;
        if (!canvas.layers[s.layer_idx].visible) continue;
        any = true;
        const s_min_x = canvas.aabb_min_x[i];
        const s_min_y = canvas.aabb_min_y[i];
        const s_max_x = canvas.aabb_max_x[i];
        const s_max_y = canvas.aabb_max_y[i];
        if (s_min_x < min_x) min_x = s_min_x;
        if (s_min_y < min_y) min_y = s_min_y;
        if (s_max_x > max_x) max_x = s_max_x;
        if (s_max_y > max_y) max_y = s_max_y;
    }

    const vb_x: f32 = if (any) min_x - 24.0 else 0.0;
    const vb_y: f32 = if (any) min_y - 24.0 else 0.0;
    const vb_w: f32 = if (any) @max(64.0, (max_x - min_x) + 48.0) else 800.0;
    const vb_h: f32 = if (any) @max(64.0, (max_y - min_y) + 48.0) else 600.0;

    var w = SvgWriter{ .buf = out_buf, .count_only = count_only };
    w.writeBytes("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"");
    w.writeFloat2(vb_x);
    w.writeByte(' ');
    w.writeFloat2(vb_y);
    w.writeByte(' ');
    w.writeFloat2(vb_w);
    w.writeByte(' ');
    w.writeFloat2(vb_h);
    w.writeBytes("\" width=\"");
    w.writeFloat2(vb_w);
    w.writeBytes("\" height=\"");
    w.writeFloat2(vb_h);
    w.writeBytes("\">\n");

    for (0..MAX_LAYERS) |layer_idx| {
        const layer = canvas.layers[layer_idx];
        if (!layer.visible or layer.opacity <= 0.002) continue;

        var layer_has_strokes = false;
        for (0..sc) |i| {
            if (canvas.strokes[i].visible and canvas.strokes[i].layer_idx == layer_idx) {
                layer_has_strokes = true;
                break;
            }
        }
        if (!layer_has_strokes) continue;

        w.writeBytes("  <g id=\"layer-");
        w.writeU32(@intCast(layer_idx));
        w.writeBytes("\" data-name=\"");
        w.writeAttrEscaped(&layer.name);
        w.writeBytes("\" opacity=\"");
        w.writeFloat2(layer.opacity);
        w.writeBytes("\">\n");

        for (0..sc) |i| {
            const s = &canvas.strokes[i];
            if (!s.visible or s.layer_idx != layer_idx) continue;
            if (s.point_count == 0 or s.point_offset + s.point_count > canvas.point_count) continue;
            const pts = canvas.points[s.point_offset .. s.point_offset + s.point_count];
            const op = clampF32(s.color[3] * s.opacity, 0.0, 1.0);

            if (pts.len == 1) {
                w.writeBytes("    <circle cx=\"");
                w.writeFloat2(pts[0].x);
                w.writeBytes("\" cy=\"");
                w.writeFloat2(pts[0].y);
                w.writeBytes("\" r=\"");
                w.writeFloat2(@max(0.5, pts[0].width * 0.5));
                w.writeBytes("\" fill=\"");
                w.writeHexColor(s.color);
                w.writeBytes("\" fill-opacity=\"");
                w.writeFloat2(op);
                w.writeBytes("\"/>\n");
                continue;
            }

            switch (@as(u32, s.tool)) {
                @intFromEnum(Tool.line) => {
                    w.writeBytes("    <line x1=\"");
                    w.writeFloat2(pts[0].x);
                    w.writeBytes("\" y1=\"");
                    w.writeFloat2(pts[0].y);
                    w.writeBytes("\" x2=\"");
                    w.writeFloat2(pts[1].x);
                    w.writeBytes("\" y2=\"");
                    w.writeFloat2(pts[1].y);
                    w.writeBytes("\" stroke=\"");
                    w.writeHexColor(s.color);
                    w.writeBytes("\" stroke-width=\"");
                    w.writeFloat2(s.size);
                    w.writeBytes("\" stroke-opacity=\"");
                    w.writeFloat2(op);
                    w.writeBytes("\" stroke-linecap=\"round\"/>\n");
                },
                @intFromEnum(Tool.rect) => {
                    const rx = @min(pts[0].x, pts[1].x);
                    const ry = @min(pts[0].y, pts[1].y);
                    const rw = @abs(pts[1].x - pts[0].x);
                    const rh = @abs(pts[1].y - pts[0].y);
                    w.writeBytes("    <rect x=\"");
                    w.writeFloat2(rx);
                    w.writeBytes("\" y=\"");
                    w.writeFloat2(ry);
                    w.writeBytes("\" width=\"");
                    w.writeFloat2(rw);
                    w.writeBytes("\" height=\"");
                    w.writeFloat2(rh);
                    if (s.filled) {
                        w.writeBytes("\" fill=\"");
                        w.writeHexColor(s.color);
                        w.writeBytes("\" fill-opacity=\"");
                        w.writeFloat2(op);
                        w.writeBytes("\"/>\n");
                    } else {
                        w.writeBytes("\" fill=\"none\" stroke=\"");
                        w.writeHexColor(s.color);
                        w.writeBytes("\" stroke-width=\"");
                        w.writeFloat2(s.size);
                        w.writeBytes("\" stroke-opacity=\"");
                        w.writeFloat2(op);
                        w.writeBytes("\"/>\n");
                    }
                },
                @intFromEnum(Tool.ellipse) => {
                    const ecx = (pts[0].x + pts[1].x) * 0.5;
                    const ecy = (pts[0].y + pts[1].y) * 0.5;
                    const erx = @abs(pts[1].x - pts[0].x) * 0.5;
                    const ery = @abs(pts[1].y - pts[0].y) * 0.5;
                    w.writeBytes("    <ellipse cx=\"");
                    w.writeFloat2(ecx);
                    w.writeBytes("\" cy=\"");
                    w.writeFloat2(ecy);
                    w.writeBytes("\" rx=\"");
                    w.writeFloat2(erx);
                    w.writeBytes("\" ry=\"");
                    w.writeFloat2(ery);
                    if (s.filled) {
                        w.writeBytes("\" fill=\"");
                        w.writeHexColor(s.color);
                        w.writeBytes("\" fill-opacity=\"");
                        w.writeFloat2(op);
                        w.writeBytes("\"/>\n");
                    } else {
                        w.writeBytes("\" fill=\"none\" stroke=\"");
                        w.writeHexColor(s.color);
                        w.writeBytes("\" stroke-width=\"");
                        w.writeFloat2(s.size);
                        w.writeBytes("\" stroke-opacity=\"");
                        w.writeFloat2(op);
                        w.writeBytes("\"/>\n");
                    }
                },
                @intFromEnum(Tool.arrow) => {
                    const dx = pts[1].x - pts[0].x;
                    const dy = pts[1].y - pts[0].y;
                    const len = @sqrt(dx * dx + dy * dy);
                    var shaft_x2 = pts[1].x;
                    var shaft_y2 = pts[1].y;
                    var tx: f32 = 1.0;
                    var ty: f32 = 0.0;
                    var hl: f32 = 0.0;
                    if (len > 1.0) {
                        tx = dx / len;
                        ty = dy / len;
                        hl = @min(len * 0.45, @max(10.0, s.size * 2.6));
                        // Pull shaft end slightly back inside the arrowhead so round cap doesn't poke past the tip
                        shaft_x2 = pts[1].x - tx * (hl * 0.72);
                        shaft_y2 = pts[1].y - ty * (hl * 0.72);
                    }
                    w.writeBytes("    <line x1=\"");
                    w.writeFloat2(pts[0].x);
                    w.writeBytes("\" y1=\"");
                    w.writeFloat2(pts[0].y);
                    w.writeBytes("\" x2=\"");
                    w.writeFloat2(shaft_x2);
                    w.writeBytes("\" y2=\"");
                    w.writeFloat2(shaft_y2);
                    w.writeBytes("\" stroke=\"");
                    w.writeHexColor(s.color);
                    w.writeBytes("\" stroke-width=\"");
                    w.writeFloat2(s.size);
                    w.writeBytes("\" stroke-opacity=\"");
                    w.writeFloat2(op);
                    w.writeBytes("\" stroke-linecap=\"round\"/>\n");
                    if (len > 1.0) {
                        const nx = -ty;
                        const ny = tx;
                        const hhw = @max(s.size * 1.2, hl * 0.52);
                        const bx = pts[1].x - tx * hl;
                        const by = pts[1].y - ty * hl;
                        w.writeBytes("    <polygon points=\"");
                        w.writeFloat2(pts[1].x);
                        w.writeByte(',');
                        w.writeFloat2(pts[1].y);
                        w.writeByte(' ');
                        w.writeFloat2(bx + nx * hhw);
                        w.writeByte(',');
                        w.writeFloat2(by + ny * hhw);
                        w.writeByte(' ');
                        w.writeFloat2(bx - nx * hhw);
                        w.writeByte(',');
                        w.writeFloat2(by - ny * hhw);
                        w.writeBytes("\" fill=\"");
                        w.writeHexColor(s.color);
                        w.writeBytes("\" fill-opacity=\"");
                        w.writeFloat2(op);
                        w.writeBytes("\"/>\n");
                    }
                },
                else => {
                    // Freehand quadratic-smoothed SVG path
                    w.writeBytes("    <path d=\"M ");
                    w.writeFloat2(pts[0].x);
                    w.writeByte(' ');
                    w.writeFloat2(pts[0].y);
                    if (pts.len == 2) {
                        w.writeBytes(" L ");
                        w.writeFloat2(pts[1].x);
                        w.writeByte(' ');
                        w.writeFloat2(pts[1].y);
                    } else {
                        for (1..pts.len - 1) |k| {
                            const mx = (pts[k].x + pts[k + 1].x) * 0.5;
                            const my = (pts[k].y + pts[k + 1].y) * 0.5;
                            w.writeBytes(" Q ");
                            w.writeFloat2(pts[k].x);
                            w.writeByte(' ');
                            w.writeFloat2(pts[k].y);
                            w.writeByte(' ');
                            w.writeFloat2(mx);
                            w.writeByte(' ');
                            w.writeFloat2(my);
                        }
                        const last = pts[pts.len - 1];
                        w.writeBytes(" L ");
                        w.writeFloat2(last.x);
                        w.writeByte(' ');
                        w.writeFloat2(last.y);
                    }
                    w.writeBytes("\" fill=\"none\" stroke=\"");
                    w.writeHexColor(s.color);
                    w.writeBytes("\" stroke-width=\"");
                    w.writeFloat2(s.size);
                    w.writeBytes("\" stroke-opacity=\"");
                    w.writeFloat2(op);
                    w.writeBytes("\" stroke-linecap=\"round\" stroke-linejoin=\"round\"/>\n");
                },
            }
            if (w.overflow) break;
        }
        w.writeBytes("  </g>\n");
        if (w.overflow) break;
    }

    w.writeBytes("</svg>\n");
    const ok = w.finish();
    if (out_len) |ol| ol.* = w.pos;
    return ok;
}

pub fn exportSvg(canvas: *const Canvas, out_buf: []u8, out_len: ?*usize) bool {
    return exportSvgInternal(canvas, out_buf, false, out_len);
}

pub fn exportSvgSize(canvas: *const Canvas) usize {
    var req: usize = 0;
    _ = exportSvgInternal(canvas, &.{}, true, &req);
    return req;
}

// =========================================================================
// Rich Multi-Layer Demo Seed
// =========================================================================

pub fn seedDemo(canvas: *Canvas) void {
    if (!isValidCanvas(canvas)) return;
    init(canvas);

    _ = layerSet(canvas, 0, "Background", true, false, 0.92);
    _ = layerSet(canvas, 1, "Vector Ink", true, false, 1.0);
    _ = layerSet(canvas, 2, "Annotations", true, false, 1.0);
    canvas.layer_count = 3;

    // --- Layer 0: Background (Architectural frame, luminous orb & glow wave) ---
    var bg_frame = defaultBrush(@intFromEnum(Tool.rect));
    bg_frame.layer_idx = 0;
    bg_frame.color = .{ 0.28, 0.42, 0.68, 0.55 };
    bg_frame.size = 2.0;
    bg_frame.filled = false;
    _ = strokeBegin(canvas, -260.0, -165.0, 1.0, bg_frame);
    _ = strokePoint(canvas, 260.0, 165.0, 1.0, false);
    _ = strokeEnd(canvas);

    var bg_orb = defaultBrush(@intFromEnum(Tool.ellipse));
    bg_orb.layer_idx = 0;
    bg_orb.color = .{ 0.24, 0.36, 0.92, 0.22 };
    bg_orb.filled = true;
    _ = strokeBegin(canvas, -110.0, -110.0, 1.0, bg_orb);
    _ = strokePoint(canvas, 110.0, 110.0, 1.0, true);
    _ = strokeEnd(canvas);

    var glow = defaultBrush(@intFromEnum(Tool.glow_brush));
    glow.layer_idx = 0;
    glow.color = .{ 0.16, 0.72, 1.0, 0.75 };
    glow.size = 20.0;
    glow.opacity = 0.55;
    glow.smoothing = 0.35;
    _ = strokeBegin(canvas, -230.0, 88.0, 0.5, glow);
    var gx: f32 = -210.0;
    while (gx <= 230.0) : (gx += 18.0) {
        const t = (gx + 230.0) / 460.0;
        const gy = 75.0 - @sin(t * math.pi * 2.0) * 44.0;
        const p = 0.45 + 0.5 * @sin(t * math.pi);
        _ = strokePoint(canvas, gx, gy, p, false);
    }
    _ = strokeEnd(canvas);

    // --- Layer 1: Vector Ink (Calligraphic ribbon, highlighter & geometric accents) ---
    var marker = defaultBrush(@intFromEnum(Tool.marker));
    marker.layer_idx = 1;
    marker.color = .{ 1.0, 0.62, 0.18, 1.0 };
    marker.size = 18.0;
    marker.opacity = 0.42;
    marker.smoothing = 0.3;
    _ = strokeBegin(canvas, -185.0, -45.0, 0.8, marker);
    var mx: f32 = -165.0;
    while (mx <= 185.0) : (mx += 20.0) {
        const t = (mx + 185.0) / 370.0;
        const my = -35.0 + @cos(t * math.pi * 1.5) * 32.0;
        _ = strokePoint(canvas, mx, my, 0.85, false);
    }
    _ = strokeEnd(canvas);

    var pen = defaultBrush(@intFromEnum(Tool.pen));
    pen.layer_idx = 1;
    pen.color = .{ 0.38, 0.95, 0.86, 1.0 };
    pen.size = 7.5;
    pen.opacity = 1.0;
    pen.smoothing = 0.25;
    pen.pressure_sensitivity = 0.9;
    _ = strokeBegin(canvas, -210.0, 20.0, 0.25, pen);
    var i: u32 = 1;
    while (i <= 36) : (i += 1) {
        const t = @as(f32, @floatFromInt(i)) / 36.0;
        const px = -210.0 + t * 420.0;
        const py = @sin(t * math.pi * 2.5) * 78.0 - 10.0;
        const press = 0.20 + 0.80 * @sin(t * math.pi);
        _ = strokePoint(canvas, px, py, press, false);
    }
    _ = strokeEnd(canvas);

    // Crisp filled ring accent + single-click starlight dots
    var ring = defaultBrush(@intFromEnum(Tool.ellipse));
    ring.layer_idx = 1;
    ring.color = .{ 0.96, 0.36, 0.62, 0.92 };
    ring.size = 3.5;
    ring.filled = false;
    _ = strokeBegin(canvas, 72.0, -98.0, 1.0, ring);
    _ = strokePoint(canvas, 148.0, -22.0, 1.0, true);
    _ = strokeEnd(canvas);

    var dot_brush = defaultBrush(@intFromEnum(Tool.pen));
    dot_brush.layer_idx = 1;
    dot_brush.color = .{ 1.0, 0.94, 0.55, 1.0 };
    dot_brush.size = 9.0;
    const star_dots = [_][2]f32{
        .{ -195.0, -110.0 },
        .{ -165.0, -125.0 },
        .{ 188.0, -108.0 },
        .{ 205.0, -86.0 },
    };
    for (star_dots) |pt| {
        _ = strokeBegin(canvas, pt[0], pt[1], 0.9, dot_brush);
        _ = strokeEnd(canvas);
    }

    // --- Layer 2: Annotations (Vector callout arrows, precision line & callout box) ---
    var arrow = defaultBrush(@intFromEnum(Tool.arrow));
    arrow.layer_idx = 2;
    arrow.color = .{ 0.98, 0.84, 0.30, 1.0 };
    arrow.size = 3.2;
    _ = strokeBegin(canvas, -210.0, -135.0, 1.0, arrow);
    _ = strokePoint(canvas, -92.0, -56.0, 1.0, false);
    _ = strokeEnd(canvas);

    arrow.color = .{ 0.48, 0.82, 1.0, 1.0 };
    _ = strokeBegin(canvas, 215.0, 128.0, 1.0, arrow);
    _ = strokePoint(canvas, 132.0, 32.0, 1.0, false);
    _ = strokeEnd(canvas);

    var dim_line = defaultBrush(@intFromEnum(Tool.line));
    dim_line.layer_idx = 2;
    dim_line.color = .{ 0.78, 0.86, 0.98, 0.72 };
    dim_line.size = 2.0;
    _ = strokeBegin(canvas, -240.0, 142.0, 1.0, dim_line);
    _ = strokePoint(canvas, 240.0, 142.0, 1.0, true);
    _ = strokeEnd(canvas);

    canvas.active_layer = 1; // Ready to sketch on Vector Ink layer
    canvas.revision += 1;
}

// =========================================================================
// Inspection Helpers
// =========================================================================

pub fn visibleStrokeCount(canvas: *const Canvas) u32 {
    if (!isValidCanvas(canvas)) return 0;
    var n: u32 = 0;
    for (0..canvas.stroke_count) |i| {
        if (canvas.strokes[i].visible) n += 1;
    }
    return n;
}

// =========================================================================
// C-ABI Exports (include/mf_canvas.h)
// =========================================================================

export fn mf_canvas_create() ?*Canvas {
    return create();
}

export fn mf_canvas_destroy(canvas: ?*Canvas) void {
    destroy(canvas);
}

export fn mf_canvas_init(canvas: ?*Canvas) void {
    const c = canvas orelse return;
    init(c);
}

export fn mf_canvas_struct_size() usize {
    return @sizeOf(Canvas);
}

export fn mf_canvas_screen_to_world(
    canvas: ?*const Canvas,
    screen_x: f32,
    screen_y: f32,
    vp_x: f32,
    vp_y: f32,
    vp_w: f32,
    vp_h: f32,
    out_world_x: ?*f32,
    out_world_y: ?*f32,
) bool {
    const c = canvas orelse return false;
    const res = screenToWorld(c, screen_x, screen_y, vp_x, vp_y, vp_w, vp_h) orelse return false;
    if (out_world_x) |ox| ox.* = res[0];
    if (out_world_y) |oy| oy.* = res[1];
    return true;
}

export fn mf_canvas_world_to_screen(
    canvas: ?*const Canvas,
    world_x: f32,
    world_y: f32,
    vp_x: f32,
    vp_y: f32,
    vp_w: f32,
    vp_h: f32,
    out_screen_x: ?*f32,
    out_screen_y: ?*f32,
) bool {
    const c = canvas orelse return false;
    const res = worldToScreen(c, world_x, world_y, vp_x, vp_y, vp_w, vp_h) orelse return false;
    if (out_screen_x) |ox| ox.* = res[0];
    if (out_screen_y) |oy| oy.* = res[1];
    return true;
}

export fn mf_canvas_zoom_at(
    canvas: ?*Canvas,
    screen_x: f32,
    screen_y: f32,
    vp_x: f32,
    vp_y: f32,
    vp_w: f32,
    vp_h: f32,
    zoom_factor: f32,
) void {
    const c = canvas orelse return;
    zoomAt(c, screen_x, screen_y, vp_x, vp_y, vp_w, vp_h, zoom_factor);
}

export fn mf_canvas_pan_by(canvas: ?*Canvas, screen_dx: f32, screen_dy: f32) void {
    const c = canvas orelse return;
    panBy(c, screen_dx, screen_dy);
}

export fn mf_canvas_reset_view(canvas: ?*Canvas) void {
    const c = canvas orelse return;
    resetView(c);
}

export fn mf_canvas_get_camera(canvas: ?*const Canvas) Camera {
    const c = canvas orelse return .{};
    if (!isValidCanvas(c)) return .{};
    return c.camera;
}

export fn mf_canvas_set_camera(canvas: ?*Canvas, cam: Camera) void {
    const c = canvas orelse return;
    if (!isValidCanvas(c)) return;
    c.camera.pan_x = finiteOr(cam.pan_x, c.camera.pan_x);
    c.camera.pan_y = finiteOr(cam.pan_y, c.camera.pan_y);
    c.camera.zoom = clampF32(finiteOr(cam.zoom, 1.0), MIN_ZOOM, MAX_ZOOM);
    c.revision += 1;
}

export fn mf_canvas_default_brush(tool: u32) Brush {
    return defaultBrush(tool);
}

export fn mf_canvas_stroke_begin(
    canvas: ?*Canvas,
    world_x: f32,
    world_y: f32,
    pressure: f32,
    brush: Brush,
) bool {
    const c = canvas orelse return false;
    return strokeBegin(c, world_x, world_y, pressure, brush);
}

export fn mf_canvas_stroke_point(
    canvas: ?*Canvas,
    world_x: f32,
    world_y: f32,
    pressure: f32,
    constrain_shift: bool,
) bool {
    const c = canvas orelse return false;
    return strokePoint(c, world_x, world_y, pressure, constrain_shift);
}

export fn mf_canvas_stroke_end(canvas: ?*Canvas) bool {
    const c = canvas orelse return false;
    return strokeEnd(c);
}

export fn mf_canvas_erase_at(canvas: ?*Canvas, world_x: f32, world_y: f32, radius: f32) u32 {
    const c = canvas orelse return 0;
    return eraseAt(c, world_x, world_y, radius);
}

export fn mf_canvas_layer_set(
    canvas: ?*Canvas,
    idx: u32,
    name: ?[*:0]const u8,
    visible: bool,
    locked: bool,
    opacity: f32,
) bool {
    const c = canvas orelse return false;
    const slice: ?[]const u8 = if (name) |p| std.mem.span(p) else null;
    return layerSet(c, idx, slice, visible, locked, opacity);
}

export fn mf_canvas_layer_get(canvas: ?*const Canvas, idx: u32, out_layer: ?*Layer) bool {
    const c = canvas orelse return false;
    const ol = out_layer orelse return false;
    if (!isValidCanvas(c) or idx >= MAX_LAYERS) return false;
    ol.* = c.layers[idx];
    return true;
}

export fn mf_canvas_layer_clear(canvas: ?*Canvas, idx: u32) bool {
    const c = canvas orelse return false;
    return layerClear(c, idx);
}

export fn mf_canvas_layer_count(canvas: ?*const Canvas) u32 {
    const c = canvas orelse return 0;
    if (!isValidCanvas(c)) return 0;
    return c.layer_count;
}

export fn mf_canvas_set_active_layer(canvas: ?*Canvas, idx: u32) bool {
    const c = canvas orelse return false;
    if (!isValidCanvas(c) or idx >= MAX_LAYERS) return false;
    c.active_layer = idx;
    if (idx + 1 > c.layer_count) c.layer_count = idx + 1;
    c.revision += 1;
    return true;
}

export fn mf_canvas_get_active_layer(canvas: ?*const Canvas) u32 {
    const c = canvas orelse return 0;
    if (!isValidCanvas(c)) return 0;
    return c.active_layer;
}

export fn mf_canvas_undo(canvas: ?*Canvas) bool {
    const c = canvas orelse return false;
    return undo(c);
}

export fn mf_canvas_redo(canvas: ?*Canvas) bool {
    const c = canvas orelse return false;
    return redo(c);
}

export fn mf_canvas_can_undo(canvas: ?*const Canvas) bool {
    const c = canvas orelse return false;
    if (!isValidCanvas(c)) return false;
    return c.undo_cursor > 0;
}

export fn mf_canvas_can_redo(canvas: ?*const Canvas) bool {
    const c = canvas orelse return false;
    if (!isValidCanvas(c)) return false;
    return c.undo_cursor < c.undo_len;
}

export fn mf_canvas_clear(canvas: ?*Canvas) void {
    const c = canvas orelse return;
    clearCanvas(c);
}

export fn mf_canvas_stroke_count(canvas: ?*const Canvas) u32 {
    const c = canvas orelse return 0;
    return visibleStrokeCount(c);
}

export fn mf_canvas_point_count(canvas: ?*const Canvas) u32 {
    const c = canvas orelse return 0;
    if (!isValidCanvas(c)) return 0;
    return c.point_count;
}

export fn mf_canvas_has_active_stroke(canvas: ?*const Canvas) bool {
    const c = canvas orelse return false;
    if (!isValidCanvas(c)) return false;
    return c.has_active;
}

export fn mf_canvas_revision(canvas: ?*const Canvas) u64 {
    const c = canvas orelse return 0;
    if (!isValidCanvas(c)) return 0;
    return c.revision;
}

export fn mf_canvas_tessellate_visible(
    canvas: ?*const Canvas,
    vp_x: f32,
    vp_y: f32,
    vp_w: f32,
    vp_h: f32,
    out_verts: ?[*]CanvasVert,
    max_verts: u32,
    out_indices: ?[*]u32,
    max_indices: u32,
    out_vert_count: ?*u32,
    out_index_count: ?*u32,
    out_culled_strokes: ?*u32,
) bool {
    if (out_vert_count) |ov| ov.* = 0;
    if (out_index_count) |oi| oi.* = 0;
    if (out_culled_strokes) |oc| oc.* = 0;

    const c = canvas orelse return false;
    const vp = out_verts orelse return false;
    const ip = out_indices orelse return false;
    if (max_verts == 0 or max_indices == 0) return false;

    const res = tessellateVisible(c, vp_x, vp_y, vp_w, vp_h, vp[0..max_verts], ip[0..max_indices]);
    if (!res.valid) return false;
    if (out_vert_count) |ov| ov.* = res.vert_count;
    if (out_index_count) |oi| oi.* = res.index_count;
    if (out_culled_strokes) |oc| oc.* = res.culled_strokes;
    return true;
}

export fn mf_canvas_export_svg(
    canvas: ?*const Canvas,
    out_buf: ?[*]u8,
    cap: usize,
    out_len: ?*usize,
) bool {
    if (out_len) |ol| ol.* = 0;
    const c = canvas orelse return false;
    if (out_buf == null) {
        if (out_len) |ol| ol.* = exportSvgSize(c);
        return false;
    }
    const bp = out_buf.?;
    if (cap == 0) return false;
    return exportSvg(c, bp[0..cap], out_len);
}

export fn mf_canvas_seed_demo(canvas: ?*Canvas) void {
    const c = canvas orelse return;
    seedDemo(c);
}

// =========================================================================
// Zig Native Unit Tests & 500-Stroke Tessellation Benchmark
// =========================================================================

test "Single-click dot commit never drops zero-drag clicks across all tools" {
    const c = create() orelse return error.OutOfMemory;
    defer destroy(c);

    const tools = [_]u32{
        @intFromEnum(Tool.pen),
        @intFromEnum(Tool.marker),
        @intFromEnum(Tool.glow_brush),
        @intFromEnum(Tool.line),
        @intFromEnum(Tool.rect),
        @intFromEnum(Tool.ellipse),
        @intFromEnum(Tool.arrow),
    };

    for (tools, 0..) |t, i| {
        var b = defaultBrush(t);
        b.size = 10.0;
        const x = @as(f32, @floatFromInt(i)) * 40.0 - 120.0;
        try std.testing.expect(strokeBegin(c, x, 0.0, 0.8, b));
        // Zero strokePoint calls! Immediately end!
        try std.testing.expect(strokeEnd(c));
    }

    try std.testing.expectEqual(@as(u32, tools.len), visibleStrokeCount(c));

    var verts: [8192]CanvasVert = undefined;
    var indices: [16384]u32 = undefined;
    const tr = tessellateVisible(c, 0, 0, 800, 600, &verts, &indices);
    try std.testing.expect(tr.valid);
    try std.testing.expect(tr.vert_count >= tools.len * 20);
    try std.testing.expect(tr.index_count > 0 and tr.index_count % 3 == 0);
    for (0..tr.index_count) |k| {
        try std.testing.expect(indices[k] < tr.vert_count);
    }
}

test "Freehand smoothing, variable-width ribbons, active stroke preview & glow brush" {
    const c = create() orelse return error.OutOfMemory;
    defer destroy(c);

    var pen = defaultBrush(@intFromEnum(Tool.pen));
    pen.size = 10.0;
    pen.smoothing = 0.6;
    pen.pressure_sensitivity = 1.0;

    try std.testing.expect(strokeBegin(c, -100, 0, 0.15, pen));
    for (1..25) |i| {
        const t = @as(f32, @floatFromInt(i)) / 24.0;
        const x = -100.0 + t * 200.0;
        const y = @sin(t * math.pi * 2.0) * 50.0;
        const p = 0.15 + 0.85 * @sin(t * math.pi);
        _ = strokePoint(c, x, y, p, false);
    }

    // Active stroke renders live BEFORE strokeEnd
    var verts: [16384]CanvasVert = undefined;
    var indices: [32768]u32 = undefined;
    const live = tessellateVisible(c, 0, 0, 800, 600, &verts, &indices);
    try std.testing.expect(live.valid and live.vert_count > 40 and live.index_count > 60);

    try std.testing.expect(strokeEnd(c));
    try std.testing.expectEqual(@as(u32, 1), visibleStrokeCount(c));

    // Verify variable width modulation actually varied across stored points
    const s = c.strokes[0];
    var min_w: f32 = 1e9;
    var max_w: f32 = 0.0;
    for (0..s.point_count) |i| {
        const w = c.points[s.point_offset + i].width;
        if (w < min_w) min_w = w;
        if (w > max_w) max_w = w;
    }
    try std.testing.expect(max_w > min_w * 1.4);

    // Glow brush + velocity fallback (pressure = 0.0)
    const glow = defaultBrush(@intFromEnum(Tool.glow_brush));
    try std.testing.expect(strokeBegin(c, -50, -50, 0.0, glow));
    _ = strokePoint(c, 0, -40, 0.0, false);
    _ = strokePoint(c, 80, -30, 0.0, false);
    try std.testing.expect(strokeEnd(c));

    const fin = tessellateVisible(c, 0, 0, 800, 600, &verts, &indices);
    try std.testing.expect(fin.vert_count > live.vert_count);
    var saw_aa0 = false;
    var saw_aa1 = false;
    for (0..fin.vert_count) |i| {
        try std.testing.expect(math.isFinite(verts[i].pos[0]) and math.isFinite(verts[i].pos[1]));
        if (verts[i].edge_aa == 0.0) saw_aa0 = true;
        if (verts[i].edge_aa == 1.0) saw_aa1 = true;
    }
    try std.testing.expect(saw_aa0 and saw_aa1);
}

test "All shape tools (LINE, RECT, ELLIPSE, ARROW) + Shift constrain" {
    const c = create() orelse return error.OutOfMemory;
    defer destroy(c);

    // LINE with Shift constrain (near 45 deg -> snaps to exact 45 deg)
    const line_b = defaultBrush(@intFromEnum(Tool.line));
    try std.testing.expect(strokeBegin(c, 0, 0, 1.0, line_b));
    try std.testing.expect(strokePoint(c, 100, 82, 1.0, true));
    try std.testing.expect(strokeEnd(c));
    const lp = c.points[c.strokes[0].point_offset + 1];
    try std.testing.expectApproxEqAbs(lp.x, lp.y, 1e-3);

    // RECT filled + Shift constrain -> exact square
    var rect_b = defaultBrush(@intFromEnum(Tool.rect));
    rect_b.filled = true;
    try std.testing.expect(strokeBegin(c, 10, 20, 1.0, rect_b));
    try std.testing.expect(strokePoint(c, 110, 50, 1.0, true));
    try std.testing.expect(strokeEnd(c));
    const rp = c.points[c.strokes[1].point_offset + 1];
    try std.testing.expectApproxEqAbs(@abs(rp.x - 10.0), @abs(rp.y - 20.0), 1e-3);

    // RECT stroked
    rect_b.filled = false;
    try std.testing.expect(strokeBegin(c, -150, -80, 1.0, rect_b));
    try std.testing.expect(strokePoint(c, -40, 20, 1.0, false));
    try std.testing.expect(strokeEnd(c));

    // ELLIPSE filled & stroked with Shift circle constrain
    var ell_b = defaultBrush(@intFromEnum(Tool.ellipse));
    ell_b.filled = true;
    try std.testing.expect(strokeBegin(c, 0, 0, 1.0, ell_b));
    try std.testing.expect(strokePoint(c, -60, 25, 1.0, true));
    try std.testing.expect(strokeEnd(c));
    const ep = c.points[c.strokes[3].point_offset + 1];
    try std.testing.expectApproxEqAbs(@abs(ep.x), @abs(ep.y), 1e-3);

    ell_b.filled = false;
    try std.testing.expect(strokeBegin(c, 50, -90, 1.0, ell_b));
    try std.testing.expect(strokePoint(c, 150, -20, 1.0, false));
    try std.testing.expect(strokeEnd(c));

    // ARROW with Shift constrain
    const arr_b = defaultBrush(@intFromEnum(Tool.arrow));
    try std.testing.expect(strokeBegin(c, -100, 100, 1.0, arr_b));
    try std.testing.expect(strokePoint(c, 90, 105, 1.0, true)); // snaps horizontal
    try std.testing.expect(strokeEnd(c));
    const ap = c.points[c.strokes[5].point_offset + 1];
    try std.testing.expectApproxEqAbs(@as(f32, 100.0), ap.y, 1e-3);

    var verts: [8192]CanvasVert = undefined;
    var indices: [16384]u32 = undefined;
    const tr = tessellateVisible(c, 0, 0, 800, 600, &verts, &indices);
    try std.testing.expect(tr.valid and tr.vert_count > 100 and tr.index_count % 3 == 0);
}

test "Eraser hit-test + non-destructive O(1) undo/redo & clear" {
    const c = create() orelse return error.OutOfMemory;
    defer destroy(c);

    const b = defaultBrush(@intFromEnum(Tool.line));
    try std.testing.expect(strokeBegin(c, 0, 0, 1.0, b));
    try std.testing.expect(strokePoint(c, 100, 0, 1.0, false));
    try std.testing.expect(strokeEnd(c));

    try std.testing.expect(strokeBegin(c, 0, 50, 1.0, b));
    try std.testing.expect(strokePoint(c, 100, 50, 1.0, false));
    try std.testing.expect(strokeEnd(c));

    try std.testing.expectEqual(@as(u32, 2), visibleStrokeCount(c));

    // Miss
    try std.testing.expectEqual(@as(u32, 0), eraseAt(c, 50, 25, 5.0));
    // Hit first line
    try std.testing.expectEqual(@as(u32, 1), eraseAt(c, 50, 2, 8.0));
    try std.testing.expectEqual(@as(u32, 1), visibleStrokeCount(c));

    // Undo erase -> both back!
    try std.testing.expect(undo(c));
    try std.testing.expectEqual(@as(u32, 2), visibleStrokeCount(c));

    // Redo erase -> 1 left
    try std.testing.expect(redo(c));
    try std.testing.expectEqual(@as(u32, 1), visibleStrokeCount(c));

    // Clear all -> 0 left; undo clear -> 1 left (NOT 2, because stroke 0 was erased!)
    clearCanvas(c);
    try std.testing.expectEqual(@as(u32, 0), visibleStrokeCount(c));
    try std.testing.expect(undo(c));
    try std.testing.expectEqual(@as(u32, 1), visibleStrokeCount(c));
    try std.testing.expect(redo(c));
    try std.testing.expectEqual(@as(u32, 0), visibleStrokeCount(c));
}

test "8-layer visibility, lock, opacity & layer clear" {
    const c = create() orelse return error.OutOfMemory;
    defer destroy(c);

    for (0..MAX_LAYERS) |i| {
        try std.testing.expect(layerSet(c, @intCast(i), "TestLayer", true, false, 0.5));
        var b = defaultBrush(@intFromEnum(Tool.pen));
        b.layer_idx = @intCast(i);
        try std.testing.expect(strokeBegin(c, @as(f32, @floatFromInt(i)) * 20.0, 0, 0.8, b));
        try std.testing.expect(strokeEnd(c));
    }
    try std.testing.expectEqual(@as(u32, MAX_LAYERS), c.layer_count);
    try std.testing.expectEqual(@as(u32, MAX_LAYERS), visibleStrokeCount(c));

    // Lock layer 2 -> drawing and erasing rejected
    try std.testing.expect(layerSet(c, 2, null, true, true, 1.0));
    var b2 = defaultBrush(@intFromEnum(Tool.pen));
    b2.layer_idx = 2;
    try std.testing.expect(!strokeBegin(c, 40, 0, 1.0, b2));
    c.active_layer = 2;
    try std.testing.expectEqual(@as(u32, 0), eraseAt(c, 40, 0, 20.0));
    try std.testing.expect(!layerClear(c, 2));

    // Hide all layers -> 0 vertices emitted
    for (0..MAX_LAYERS) |i| {
        try std.testing.expect(layerSet(c, @intCast(i), null, false, false, 1.0));
    }
    var verts: [4096]CanvasVert = undefined;
    var indices: [8192]u32 = undefined;
    const hidden = tessellateVisible(c, 0, 0, 800, 600, &verts, &indices);
    try std.testing.expect(hidden.valid and hidden.vert_count == 0 and hidden.index_count == 0);

    // Show layer 0 with opacity 0.25 -> emitted vertex alpha reflects 0.25
    try std.testing.expect(layerSet(c, 0, null, true, false, 0.25));
    const one = tessellateVisible(c, 0, 0, 800, 600, &verts, &indices);
    try std.testing.expect(one.vert_count > 0);
    try std.testing.expectApproxEqAbs(@as(f32, 0.25), verts[0].color[3], 1e-3);

    // Layer clear is undoable
    try std.testing.expect(layerClear(c, 0));
    try std.testing.expectEqual(@as(u32, MAX_LAYERS - 1), visibleStrokeCount(c));
    try std.testing.expect(undo(c));
    try std.testing.expectEqual(@as(u32, MAX_LAYERS), visibleStrokeCount(c));
}

test "Camera zoom-at-cursor roundtrip & zoom clamping" {
    const c = create() orelse return error.OutOfMemory;
    defer destroy(c);

    const vp_x: f32 = 40.0;
    const vp_y: f32 = 60.0;
    const vp_w: f32 = 1000.0;
    const vp_h: f32 = 700.0;
    const cursor_x: f32 = 735.0;
    const cursor_y: f32 = 285.0;

    const w_before = screenToWorld(c, cursor_x, cursor_y, vp_x, vp_y, vp_w, vp_h).?;
    zoomAt(c, cursor_x, cursor_y, vp_x, vp_y, vp_w, vp_h, 3.5);
    const s_after = worldToScreen(c, w_before[0], w_before[1], vp_x, vp_y, vp_w, vp_h).?;

    try std.testing.expectApproxEqAbs(cursor_x, s_after[0], 1e-3);
    try std.testing.expectApproxEqAbs(cursor_y, s_after[1], 1e-3);

    // Zoom extreme clamps
    zoomAt(c, cursor_x, cursor_y, vp_x, vp_y, vp_w, vp_h, 10000.0);
    try std.testing.expectApproxEqAbs(MAX_ZOOM, c.camera.zoom, 1e-4);
    zoomAt(c, cursor_x, cursor_y, vp_x, vp_y, vp_w, vp_h, 0.00001);
    try std.testing.expectApproxEqAbs(MIN_ZOOM, c.camera.zoom, 1e-4);

    resetView(c);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), c.camera.zoom, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), c.camera.pan_x, 1e-5);
}

test "NEON 4-wide AABB viewport frustum culling" {
    const c = create() orelse return error.OutOfMemory;
    defer destroy(c);

    const b = defaultBrush(@intFromEnum(Tool.pen));
    // 10 strokes inside viewport [-400..400, -300..300]
    for (0..10) |i| {
        const x = @as(f32, @floatFromInt(i)) * 25.0 - 100.0;
        _ = strokeBegin(c, x, 0.0, 0.8, b);
        _ = strokePoint(c, x + 15.0, 20.0, 0.8, false);
        _ = strokeEnd(c);
    }
    // 25 strokes far offscreen
    for (0..25) |i| {
        const x = 5000.0 + @as(f32, @floatFromInt(i)) * 40.0;
        _ = strokeBegin(c, x, 5000.0, 0.8, b);
        _ = strokePoint(c, x + 15.0, 5020.0, 0.8, false);
        _ = strokeEnd(c);
    }

    var verts: [16384]CanvasVert = undefined;
    var indices: [32768]u32 = undefined;
    const tr = tessellateVisible(c, 0, 0, 800, 600, &verts, &indices);
    try std.testing.expect(tr.valid);
    try std.testing.expectEqual(@as(u32, 25), tr.culled_strokes);
    try std.testing.expect(tr.vert_count > 0);
}

test "Zero-alloc SVG export & rich demo seed" {
    const c = create() orelse return error.OutOfMemory;
    defer destroy(c);

    seedDemo(c);
    try std.testing.expectEqual(@as(u32, 3), c.layer_count);
    try std.testing.expect(visibleStrokeCount(c) >= 10);

    var svg_buf: [32768]u8 = undefined;
    var svg_len: usize = 0;
    try std.testing.expect(exportSvg(c, &svg_buf, &svg_len));
    const svg = svg_buf[0..svg_len];
    try std.testing.expect(std.mem.startsWith(u8, svg, "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\""));
    try std.testing.expect(std.mem.endsWith(u8, svg, "</svg>\n"));
    try std.testing.expect(std.mem.indexOf(u8, svg, "data-name=\"Background\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg, "data-name=\"Vector Ink\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg, "data-name=\"Annotations\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg, "<path ") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg, "<ellipse ") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg, "<circle ") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg, "<polygon ") != null);

    // Tiny SVG buffer fails gracefully & stays NUL-terminated
    var tiny: [32]u8 = undefined;
    var tiny_len: usize = 0;
    try std.testing.expect(!exportSvg(c, &tiny, &tiny_len));
    try std.testing.expect(tiny_len < tiny.len and tiny[tiny_len] == 0);
}

test "NaN/Inf/NULL/capacity-overflow & double-destroy safety" {
    const c = create() orelse return error.OutOfMemory;

    const nan = math.nan(f32);
    const inf = math.inf(f32);
    var bad_brush = defaultBrush(999);
    bad_brush.size = nan;
    bad_brush.opacity = inf;
    bad_brush.color = .{ nan, inf, -5.0, 99.0 };
    bad_brush.layer_idx = 250;

    // NaN/Inf coordinates rejected cleanly
    try std.testing.expect(!strokeBegin(c, nan, 0, 1.0, bad_brush));
    try std.testing.expect(!strokeBegin(c, 0, inf, 1.0, bad_brush));
    // Valid coords with sanitized brush succeed
    try std.testing.expect(strokeBegin(c, 10, 20, nan, bad_brush));
    try std.testing.expect(!strokePoint(c, nan, 30, inf, false));
    try std.testing.expect(strokeEnd(c));

    // Tiny output vertex/index buffers truncate safely without panic or invalid indices
    var tiny_v: [12]CanvasVert = undefined;
    var tiny_i: [18]u32 = undefined;
    const tr = tessellateVisible(c, 0, 0, 800, 600, &tiny_v, &tiny_i);
    try std.testing.expect(tr.valid);
    try std.testing.expect(tr.vert_count <= 12);
    try std.testing.expect(tr.index_count <= 18 and tr.index_count % 3 == 0);
    for (0..tr.index_count) |k| {
        try std.testing.expect(tiny_i[k] < tr.vert_count);
    }

    // NULL C-ABI calls never crash
    try std.testing.expect(!mf_canvas_stroke_begin(null, 0, 0, 1, defaultBrush(0)));
    try std.testing.expect(!mf_canvas_stroke_end(null));
    try std.testing.expectEqual(@as(u32, 0), mf_canvas_erase_at(null, 0, 0, 10));
    try std.testing.expect(!mf_canvas_undo(null));
    try std.testing.expect(!mf_canvas_export_svg(null, null, 0, null));
    mf_canvas_destroy(null);

    // Destroy & verify generational rejection (stack-owned canvas tested for use-after-destroy)
    destroy(c);

    const stack_c = std.heap.page_allocator.create(Canvas) catch return error.OutOfMemory;
    defer std.heap.page_allocator.destroy(stack_c);
    stack_c.magic = 0;
    stack_c.heap_owned = false;
    init(stack_c);
    destroy(stack_c); // marks dead without freeing since heap_owned == false
    try std.testing.expect(!strokeBegin(stack_c, 0, 0, 1.0, defaultBrush(0)));
    try std.testing.expectEqual(@as(u32, 0), visibleStrokeCount(stack_c));
}

test "500-stroke tessellation benchmark" {
    const c = create() orelse return error.OutOfMemory;
    defer destroy(c);

    var pen = defaultBrush(@intFromEnum(Tool.pen));
    pen.size = 4.0;
    pen.smoothing = 0.2;

    for (0..500) |s_idx| {
        const row = @as(f32, @floatFromInt(s_idx / 25));
        const col = @as(f32, @floatFromInt(s_idx % 25));
        const bx = -450.0 + col * 36.0;
        const by = -300.0 + row * 30.0;
        try std.testing.expect(strokeBegin(c, bx, by, 0.4, pen));
        for (1..12) |p| {
            const fp = @as(f32, @floatFromInt(p));
            _ = strokePoint(c, bx + fp * 2.5, by + @sin(fp * 0.6) * 8.0, 0.3 + 0.05 * fp, false);
        }
        try std.testing.expect(strokeEnd(c));
    }
    try std.testing.expectEqual(@as(u32, 500), visibleStrokeCount(c));

    const verts = try std.heap.page_allocator.alloc(CanvasVert, 262144);
    defer std.heap.page_allocator.free(verts);
    const indices = try std.heap.page_allocator.alloc(u32, 524288);
    defer std.heap.page_allocator.free(indices);

    var ts_start: std.c.timespec = undefined;
    var ts_end: std.c.timespec = undefined;
    _ = std.c.clock_gettime(std.c.CLOCK.MONOTONIC, &ts_start);

    var last_res: TessellateResult = .{};
    const iters: usize = 20;
    for (0..iters) |_| {
        last_res = tessellateVisible(c, 0, 0, 1280, 800, verts, indices);
    }

    _ = std.c.clock_gettime(std.c.CLOCK.MONOTONIC, &ts_end);
    const ns = (@as(i128, ts_end.sec) - @as(i128, ts_start.sec)) * 1_000_000_000 +
        (@as(i128, ts_end.nsec) - @as(i128, ts_start.nsec));
    const avg_ms = @as(f64, @floatFromInt(ns)) / (@as(f64, @floatFromInt(iters)) * 1_000_000.0);

    try std.testing.expect(last_res.valid);
    try std.testing.expect(last_res.vert_count > 10000);
    try std.testing.expect(last_res.index_count > 15000 and last_res.index_count % 3 == 0);
    std.debug.print("\n  [zig-bench] 500-stroke tessellation: {d:.3} ms/frame ({d} verts, {d} tris, {d} culled)\n", .{
        avg_ms,
        last_res.vert_count,
        last_res.index_count / 3,
        last_res.culled_strokes,
    });
}

test "Regression: locked-layer immutability, atomic eraser drag undo, streaming ribbon >4096 pts & SVG dry-run" {
    const c = create() orelse return error.OutOfMemory;
    defer destroy(c);

    // 1. Compact memory layout verification
    try std.testing.expectEqual(@as(usize, 12), @sizeOf(Point));
    try std.testing.expectEqual(@as(usize, 40), @sizeOf(Stroke));
    try std.testing.expectEqual(@as(usize, 16), @sizeOf(UndoOp));

    // 2. Locked layer rejects strokeBegin BEFORE mutating layer_count or active_layer
    try std.testing.expect(layerSet(c, 5, "Locked5", true, true, 1.0));
    c.layer_count = 3;
    c.active_layer = 1;
    var lb = defaultBrush(@intFromEnum(Tool.pen));
    lb.layer_idx = 5;
    try std.testing.expect(!strokeBegin(c, 0, 0, 1.0, lb));
    try std.testing.expectEqual(@as(u32, 3), c.layer_count);
    try std.testing.expectEqual(@as(u32, 1), c.active_layer);

    // 3. Switching from active stroke directly to eraser commits lingering stroke,
    //    and a multi-point eraser drag undoes atomically in ONE undo step!
    init(c);
    const line_b = defaultBrush(@intFromEnum(Tool.line));
    try std.testing.expect(strokeBegin(c, 0, 0, 1.0, line_b));
    try std.testing.expect(strokePoint(c, 100, 0, 1.0, false));
    try std.testing.expect(strokeEnd(c));
    try std.testing.expect(strokeBegin(c, 0, 60, 1.0, line_b));
    try std.testing.expect(strokePoint(c, 100, 60, 1.0, false));
    try std.testing.expect(strokeEnd(c));
    // Start a third stroke WITHOUT calling strokeEnd, then switch to eraser
    try std.testing.expect(strokeBegin(c, 0, 120, 1.0, line_b));
    try std.testing.expect(strokePoint(c, 100, 120, 1.0, false));
    var er_b = defaultBrush(@intFromEnum(Tool.eraser));
    er_b.size = 20.0;
    try std.testing.expect(strokeBegin(c, 50, 0, 1.0, er_b)); // commits line 3, erases line 1
    try std.testing.expect(strokePoint(c, 50, 60, 1.0, false)); // erases line 2 in same group
    try std.testing.expect(strokeEnd(c));
    try std.testing.expectEqual(@as(u32, 1), visibleStrokeCount(c)); // line 3 survived!
    try std.testing.expect(undo(c)); // restores BOTH line 1 and line 2 in one shot!
    try std.testing.expectEqual(@as(u32, 3), visibleStrokeCount(c));

    // 4. Long freehand stroke (> 4096 subdivided spine points) streams without truncating at 4096
    init(c);
    var pen = defaultBrush(@intFromEnum(Tool.pen));
    pen.smoothing = 0.0;
    try std.testing.expect(strokeBegin(c, 0, 0, 0.8, pen));
    for (1..1200) |k| {
        const fk = @as(f32, @floatFromInt(k));
        _ = strokePoint(c, fk * 18.0, @sin(fk * 0.25) * 40.0, 0.8, false);
    }
    try std.testing.expect(strokeEnd(c));
    const big_v = try std.heap.page_allocator.alloc(CanvasVert, 65536);
    defer std.heap.page_allocator.free(big_v);
    const big_i = try std.heap.page_allocator.alloc(u32, 131072);
    defer std.heap.page_allocator.free(big_i);
    const tr_long = tessellateVisible(c, 0, 0, 40000, 1000, big_v, big_i);
    try std.testing.expect(tr_long.valid);
    // 1199 segments * ~3 subdivisions * 4 verts/ring > 14,000 verts (old 4096 spine cap would stall near ~16,400)
    // Verify last vertex reaches near the tail of the stroke (~21,500 px right of start)
    var max_vx: f32 = -1e9;
    for (0..tr_long.vert_count) |vi| {
        if (big_v[vi].pos[0] > max_vx) max_vx = big_v[vi].pos[0];
    }
    try std.testing.expect(max_vx > 40000.0); // vp_cx=20000 + 21500 = ~41500

    // 5. SVG dry-run size query & arrow shaft pullback
    init(c);
    const arr_b = defaultBrush(@intFromEnum(Tool.arrow));
    try std.testing.expect(strokeBegin(c, 0, 0, 1.0, arr_b));
    try std.testing.expect(strokePoint(c, 100, 0, 1.0, false));
    try std.testing.expect(strokeEnd(c));
    var req_len: usize = 0;
    try std.testing.expect(!mf_canvas_export_svg(c, null, 0, &req_len));
    try std.testing.expect(req_len > 100);
    var svg_buf: [4096]u8 = undefined;
    var actual_len: usize = 0;
    try std.testing.expect(mf_canvas_export_svg(c, &svg_buf, req_len + 1, &actual_len));
    try std.testing.expectEqual(req_len, actual_len);
    const svg_str = svg_buf[0..actual_len];
    // Arrow shaft x2 must NOT be "100" (pulled back inside arrowhead)
    try std.testing.expect(std.mem.indexOf(u8, svg_str, "x2=\"100\"") == null);
    try std.testing.expect(std.mem.indexOf(u8, svg_str, "<polygon points=\"100,0 ") != null);
}
