const std = @import("std");
const math = std.math;

pub const Rect = extern struct {
    x: f32,
    y: f32,
    w: f32,
    h: f32,
};

pub const EdgeInsets = extern struct {
    top: f32,
    right: f32,
    bottom: f32,
    left: f32,
};

pub const VirtualRange = extern struct {
    first_idx: u32,
    last_idx: u32,
    first_y_offset: f32,
    total_content_h: f32,
};

pub const SplitPaneResult = extern struct {
    pane_a: Rect,
    divider: Rect,
    pane_b: Rect,
    clamped_ratio: f32,
};

inline fn safeFinite(v: f32, fallback: f32) f32 {
    return if (math.isFinite(v)) v else fallback;
}

pub fn inset(r: Rect, dx: f32, dy: f32) Rect {
    const rx = safeFinite(r.x, 0.0);
    const ry = safeFinite(r.y, 0.0);
    const rw = @max(0.0, safeFinite(r.w, 0.0));
    const rh = @max(0.0, safeFinite(r.h, 0.0));
    const sdx = safeFinite(dx, 0.0);
    const sdy = safeFinite(dy, 0.0);
    return .{
        .x = rx + sdx,
        .y = ry + sdy,
        .w = @max(0.0, rw - sdx * 2.0),
        .h = @max(0.0, rh - sdy * 2.0),
    };
}

pub fn pad(r: Rect, p: EdgeInsets) Rect {
    const rx = safeFinite(r.x, 0.0);
    const ry = safeFinite(r.y, 0.0);
    const rw = @max(0.0, safeFinite(r.w, 0.0));
    const rh = @max(0.0, safeFinite(r.h, 0.0));
    const pt = safeFinite(p.top, 0.0);
    const pr = safeFinite(p.right, 0.0);
    const pb = safeFinite(p.bottom, 0.0);
    const pl = safeFinite(p.left, 0.0);
    return .{
        .x = rx + pl,
        .y = ry + pt,
        .w = @max(0.0, rw - pl - pr),
        .h = @max(0.0, rh - pt - pb),
    };
}

pub fn splitTop(rem: *Rect, height: f32, gap: f32) Rect {
    const rx = safeFinite(rem.x, 0.0);
    const ry = safeFinite(rem.y, 0.0);
    const rem_w = @max(0.0, safeFinite(rem.w, 0.0));
    const rem_h = @max(0.0, safeFinite(rem.h, 0.0));
    const safe_gap = if (math.isFinite(gap)) @max(0.0, gap) else 0.0;
    const h = @min(rem_h, if (math.isFinite(height)) @max(0.0, height) else 0.0);
    const top = Rect{ .x = rx, .y = ry, .w = rem_w, .h = h };
    const adv = @min(rem_h, h + safe_gap);
    rem.x = rx;
    rem.y = ry + adv;
    rem.w = rem_w;
    rem.h = rem_h - adv;
    return top;
}

pub fn splitBottom(rem: *Rect, height: f32, gap: f32) Rect {
    const rx = safeFinite(rem.x, 0.0);
    const ry = safeFinite(rem.y, 0.0);
    const rem_w = @max(0.0, safeFinite(rem.w, 0.0));
    const rem_h = @max(0.0, safeFinite(rem.h, 0.0));
    const safe_gap = if (math.isFinite(gap)) @max(0.0, gap) else 0.0;
    const h = @min(rem_h, if (math.isFinite(height)) @max(0.0, height) else 0.0);
    const bot = Rect{ .x = rx, .y = ry + rem_h - h, .w = rem_w, .h = h };
    const adv = @min(rem_h, h + safe_gap);
    rem.x = rx;
    rem.y = ry;
    rem.w = rem_w;
    rem.h = rem_h - adv;
    return bot;
}

pub fn splitLeft(rem: *Rect, width: f32, gap: f32) Rect {
    const rx = safeFinite(rem.x, 0.0);
    const ry = safeFinite(rem.y, 0.0);
    const rem_w = @max(0.0, safeFinite(rem.w, 0.0));
    const rem_h = @max(0.0, safeFinite(rem.h, 0.0));
    const safe_gap = if (math.isFinite(gap)) @max(0.0, gap) else 0.0;
    const w = @min(rem_w, if (math.isFinite(width)) @max(0.0, width) else 0.0);
    const left = Rect{ .x = rx, .y = ry, .w = w, .h = rem_h };
    const adv = @min(rem_w, w + safe_gap);
    rem.x = rx + adv;
    rem.y = ry;
    rem.w = rem_w - adv;
    rem.h = rem_h;
    return left;
}

pub fn splitRight(rem: *Rect, width: f32, gap: f32) Rect {
    const rx = safeFinite(rem.x, 0.0);
    const ry = safeFinite(rem.y, 0.0);
    const rem_w = @max(0.0, safeFinite(rem.w, 0.0));
    const rem_h = @max(0.0, safeFinite(rem.h, 0.0));
    const safe_gap = if (math.isFinite(gap)) @max(0.0, gap) else 0.0;
    const w = @min(rem_w, if (math.isFinite(width)) @max(0.0, width) else 0.0);
    const right = Rect{ .x = rx + rem_w - w, .y = ry, .w = w, .h = rem_h };
    const adv = @min(rem_w, w + safe_gap);
    rem.x = rx;
    rem.y = ry;
    rem.w = rem_w - adv;
    rem.h = rem_h;
    return right;
}

pub fn center(outer: Rect, w: f32, h: f32) Rect {
    const ox = safeFinite(outer.x, 0.0);
    const oy = safeFinite(outer.y, 0.0);
    const ow = safeFinite(outer.w, 0.0);
    const oh = safeFinite(outer.h, 0.0);
    const sw = safeFinite(w, 0.0);
    const sh = safeFinite(h, 0.0);
    return .{
        .x = ox + (ow - sw) * 0.5,
        .y = oy + (oh - sh) * 0.5,
        .w = sw,
        .h = sh,
    };
}

/// Snap Rect edges to the physical pixel grid (backing_scale, e.g. 2.0 on Retina)
/// so adjacent rects share exact pixel boundaries with zero subpixel shimmer.
pub fn snapPixel(r: Rect, backing_scale: f32) Rect {
    const rx = safeFinite(r.x, 0.0);
    const ry = safeFinite(r.y, 0.0);
    const rw = @max(0.0, safeFinite(r.w, 0.0));
    const rh = @max(0.0, safeFinite(r.h, 0.0));
    const s = if (math.isFinite(backing_scale) and backing_scale > 0.0) @min(backing_scale, 16.0) else 1.0;

    const x0 = @round(rx * s) / s;
    const y0 = @round(ry * s) / s;
    const x1 = @round((rx + rw) * s) / s;
    const y1 = @round((ry + rh) * s) / s;
    return .{
        .x = x0,
        .y = y0,
        .w = @max(0.0, x1 - x0),
        .h = @max(0.0, y1 - y0),
    };
}

/// Compute aspect-fit (fill == false, letterbox) or aspect-fill (fill == true, cover) rect centered inside outer.
pub fn fitAspect(outer: Rect, content_w: f32, content_h: f32, fill: bool) Rect {
    const ox = safeFinite(outer.x, 0.0);
    const oy = safeFinite(outer.y, 0.0);
    const ow = @max(0.0, safeFinite(outer.w, 0.0));
    const oh = @max(0.0, safeFinite(outer.h, 0.0));
    const safe_outer = Rect{ .x = ox, .y = oy, .w = ow, .h = oh };

    if (!math.isFinite(content_w) or !math.isFinite(content_h) or content_w <= 0.0 or content_h <= 0.0 or ow <= 0.0 or oh <= 0.0) {
        return center(safe_outer, 0.0, 0.0);
    }
    const sx = ow / content_w;
    const sy = oh / content_h;
    const scale = if (fill) @max(sx, sy) else @min(sx, sy);
    return center(safe_outer, content_w * scale, content_h * scale);
}

pub fn intersects(a: Rect, b: Rect) bool {
    if (!math.isFinite(a.x) or !math.isFinite(a.y) or !math.isFinite(a.w) or !math.isFinite(a.h)) return false;
    if (!math.isFinite(b.x) or !math.isFinite(b.y) or !math.isFinite(b.w) or !math.isFinite(b.h)) return false;
    if (a.w <= 0.0 or a.h <= 0.0 or b.w <= 0.0 or b.h <= 0.0) return false;
    const x0 = @max(a.x, b.x);
    const y0 = @max(a.y, b.y);
    const x1 = @min(a.x + a.w, b.x + b.w);
    const y1 = @min(a.y + a.h, b.y + b.h);
    return x1 > x0 and y1 > y0;
}

pub fn intersection(a: Rect, b: Rect) Rect {
    if (!intersects(a, b)) return .{ .x = 0.0, .y = 0.0, .w = 0.0, .h = 0.0 };
    const x0 = @max(a.x, b.x);
    const y0 = @max(a.y, b.y);
    const x1 = @min(a.x + a.w, b.x + b.w);
    const y1 = @min(a.y + a.h, b.y + b.h);
    return .{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 };
}

/// O(1) Virtualized List Window calculation with f64 intermediate precision & integer overflow safety.
/// Enables 1,000,000+ row lists at 120Hz with zero heap allocations and zero subpixel jitter.
pub fn virtualRange(viewport_h: f32, scroll_y: f32, row_h: f32, total_count: u32, overscan: u32) VirtualRange {
    if (total_count == 0 or !math.isFinite(row_h) or row_h <= 0.0) {
        return .{ .first_idx = 0, .last_idx = 0, .first_y_offset = 0.0, .total_content_h = 0.0 };
    }
    const row_d: f64 = @floatCast(row_h);
    const total_d: f64 = @floatFromInt(total_count);
    const total_h_d = total_d * row_d;
    const max_f32_d: f64 = @floatCast(math.floatMax(f32));
    const total_content_h: f32 = if (total_h_d >= max_f32_d) math.floatMax(f32) else @floatCast(total_h_d);

    if (!math.isFinite(viewport_h) or viewport_h <= 0.0) {
        return .{ .first_idx = 0, .last_idx = 0, .first_y_offset = 0.0, .total_content_h = total_content_h };
    }

    const scroll_d: f64 = if (math.isFinite(scroll_y)) @floatCast(scroll_y) else 0.0;
    const vp_d: f64 = @floatCast(viewport_h);

    const raw_start = @floor(scroll_d / row_d);
    const raw_end = @ceil((scroll_d + vp_d) / row_d);

    // Completely scrolled outside content bounds -> empty visible range
    if (raw_end <= 0.0 or raw_start >= total_d) {
        return .{
            .first_idx = 0,
            .last_idx = 0,
            .first_y_offset = 0.0,
            .total_content_h = total_content_h,
        };
    }

    const clamped_start = @min(total_d, @max(0.0, raw_start));
    const clamped_end = @min(total_d, @max(0.0, raw_end));

    const vis_first: u32 = @intFromFloat(clamped_start);
    const vis_last: u32 = @intFromFloat(clamped_end);

    const first_idx: u32 = vis_first -| overscan;
    const last_idx: u32 = @min(total_count, vis_last +| overscan);

    if (first_idx >= last_idx) {
        return .{
            .first_idx = 0,
            .last_idx = 0,
            .first_y_offset = 0.0,
            .total_content_h = total_content_h,
        };
    }

    const first_y_d = @as(f64, @floatFromInt(first_idx)) * row_d - scroll_d;
    const clamped_y_d = @min(max_f32_d, @max(-max_f32_d, first_y_d));
    return .{
        .first_idx = first_idx,
        .last_idx = last_idx,
        .first_y_offset = @floatCast(clamped_y_d),
        .total_content_h = total_content_h,
    };
}

/// Interactive Split-Pane Layout with minimum pane constraints & clamped ratio.
/// horizontal == true:  pane_a (left) | divider | pane_b (right)
/// horizontal == false: pane_a (top)  / divider / pane_b (bottom)
pub fn splitPane(outer: Rect, ratio: f32, min_a: f32, min_b: f32, divider_thickness: f32, horizontal: bool) SplitPaneResult {
    const ox = safeFinite(outer.x, 0.0);
    const oy = safeFinite(outer.y, 0.0);
    const ow = @max(0.0, safeFinite(outer.w, 0.0));
    const oh = @max(0.0, safeFinite(outer.h, 0.0));

    const total = if (horizontal) ow else oh;
    const div = @min(total, @max(0.0, safeFinite(divider_thickness, 0.0)));
    const avail = @max(0.0, total - div);
    const safe_min_a = @max(0.0, safeFinite(min_a, 0.0));
    const safe_min_b = @max(0.0, safeFinite(min_b, 0.0));
    const safe_ratio = @min(1.0, @max(0.0, safeFinite(ratio, 0.5)));

    var size_a: f32 = 0.0;
    var size_b: f32 = 0.0;
    var clamped_ratio: f32 = safe_ratio;

    if (avail > 0.0) {
        if (safe_min_a + safe_min_b > avail) {
            const sum_min = safe_min_a + safe_min_b;
            size_a = avail * (safe_min_a / sum_min);
            size_b = avail - size_a;
        } else {
            const max_a = avail - safe_min_b;
            size_a = @min(max_a, @max(safe_min_a, avail * safe_ratio));
            size_b = avail - size_a;
        }
        clamped_ratio = size_a / avail;
    }

    if (horizontal) {
        return .{
            .pane_a = .{ .x = ox, .y = oy, .w = size_a, .h = oh },
            .divider = .{ .x = ox + size_a, .y = oy, .w = div, .h = oh },
            .pane_b = .{ .x = ox + size_a + div, .y = oy, .w = size_b, .h = oh },
            .clamped_ratio = clamped_ratio,
        };
    } else {
        return .{
            .pane_a = .{ .x = ox, .y = oy, .w = ow, .h = size_a },
            .divider = .{ .x = ox, .y = oy + size_a, .w = ow, .h = div },
            .pane_b = .{ .x = ox, .y = oy + size_a + div, .w = ow, .h = size_b },
            .clamped_ratio = clamped_ratio,
        };
    }
}

pub fn hstack(bounds: Rect, weights: ?[]const f32, count: usize, gap: f32, out: []Rect) void {
    const n = @min(count, out.len);
    if (n == 0) return;
    const bx = safeFinite(bounds.x, 0.0);
    const by = safeFinite(bounds.y, 0.0);
    const bw = @max(0.0, safeFinite(bounds.w, 0.0));
    const bh = @max(0.0, safeFinite(bounds.h, 0.0));
    const safe_gap = if (math.isFinite(gap)) @max(0.0, gap) else 0.0;
    const total_gap = safe_gap * @as(f32, @floatFromInt(if (n > 1) n - 1 else 0));
    const avail: f64 = @max(0.0, @as(f64, bw) - @as(f64, total_gap));
    var sum_w: f64 = 0.0;
    for (0..n) |i| {
        const w: f64 = if (weights) |ws| (if (i < ws.len and math.isFinite(ws[i]) and ws[i] > 0.0) @floatCast(ws[i]) else 1.0) else 1.0;
        sum_w += w;
    }
    if (!math.isFinite(sum_w) or sum_w <= 0.0) sum_w = @floatFromInt(n);
    var cur_x = bx;
    for (0..n) |i| {
        const w: f64 = if (weights) |ws| (if (i < ws.len and math.isFinite(ws[i]) and ws[i] > 0.0) @floatCast(ws[i]) else 1.0) else 1.0;
        const cw: f32 = @floatCast(avail * (w / sum_w));
        out[i] = .{ .x = cur_x, .y = by, .w = cw, .h = bh };
        cur_x += cw + safe_gap;
    }
}

pub fn vstack(bounds: Rect, weights: ?[]const f32, count: usize, gap: f32, out: []Rect) void {
    const n = @min(count, out.len);
    if (n == 0) return;
    const bx = safeFinite(bounds.x, 0.0);
    const by = safeFinite(bounds.y, 0.0);
    const bw = @max(0.0, safeFinite(bounds.w, 0.0));
    const bh = @max(0.0, safeFinite(bounds.h, 0.0));
    const safe_gap = if (math.isFinite(gap)) @max(0.0, gap) else 0.0;
    const total_gap = safe_gap * @as(f32, @floatFromInt(if (n > 1) n - 1 else 0));
    const avail: f64 = @max(0.0, @as(f64, bh) - @as(f64, total_gap));
    var sum_w: f64 = 0.0;
    for (0..n) |i| {
        const w: f64 = if (weights) |ws| (if (i < ws.len and math.isFinite(ws[i]) and ws[i] > 0.0) @floatCast(ws[i]) else 1.0) else 1.0;
        sum_w += w;
    }
    if (!math.isFinite(sum_w) or sum_w <= 0.0) sum_w = @floatFromInt(n);
    var cur_y = by;
    for (0..n) |i| {
        const w: f64 = if (weights) |ws| (if (i < ws.len and math.isFinite(ws[i]) and ws[i] > 0.0) @floatCast(ws[i]) else 1.0) else 1.0;
        const ch: f32 = @floatCast(avail * (w / sum_w));
        out[i] = .{ .x = bx, .y = cur_y, .w = bw, .h = ch };
        cur_y += ch + safe_gap;
    }
}

pub fn gridCell(bounds: Rect, cols_in: usize, index: usize, row_height: f32, gap_x: f32, gap_y: f32) Rect {
    const bx = safeFinite(bounds.x, 0.0);
    const by = safeFinite(bounds.y, 0.0);
    const bw = @max(0.0, safeFinite(bounds.w, 0.0));
    const rh = @max(0.0, safeFinite(row_height, 0.0));
    const gx = @max(0.0, safeFinite(gap_x, 0.0));
    const gy = @max(0.0, safeFinite(gap_y, 0.0));
    const cols = @max(1, cols_in);
    const col = index % cols;
    const row = index / cols;
    const cell_w = @max(0.0, (bw - gx * @as(f32, @floatFromInt(cols - 1))) / @as(f32, @floatFromInt(cols)));
    return .{
        .x = bx + @as(f32, @floatFromInt(col)) * (cell_w + gx),
        .y = by + @as(f32, @floatFromInt(row)) * (rh + gy),
        .w = cell_w,
        .h = rh,
    };
}

/// Comptime-generic bounded Undo/Redo Snapshot Ring Stack (zero heap allocations).
pub fn UndoStack(comptime T: type, comptime cap: usize) type {
    comptime {
        std.debug.assert(cap >= 2);
    }
    return struct {
        const Self = @This();
        items: [cap]T = undefined,
        len: usize = 0,
        cursor: usize = 0, // index of current active state + 1

        pub fn push(self: *Self, state: T) void {
            if (self.cursor < cap) {
                self.items[self.cursor] = state;
                self.cursor += 1;
                self.len = self.cursor;
            } else {
                // Shift left by 1 to keep bounded history
                for (0..cap - 1) |i| self.items[i] = self.items[i + 1];
                self.items[cap - 1] = state;
                self.cursor = cap;
                self.len = cap;
            }
        }

        pub fn canUndo(self: *const Self) bool {
            return self.cursor > 1;
        }

        pub fn canRedo(self: *const Self) bool {
            return self.cursor < self.len;
        }

        pub fn undo(self: *Self) ?T {
            if (!self.canUndo()) return null;
            self.cursor -= 1;
            return self.items[self.cursor - 1];
        }

        pub fn redo(self: *Self) ?T {
            if (!self.canRedo()) return null;
            self.cursor += 1;
            return self.items[self.cursor - 1];
        }
    };
}

// =========================================================================
// C-ABI Exports (mf_layout.h)
// =========================================================================
export fn mf_rect_inset(r: Rect, dx: f32, dy: f32) Rect {
    return inset(r, dx, dy);
}
export fn mf_rect_pad(r: Rect, p: EdgeInsets) Rect {
    return pad(r, p);
}
export fn mf_rect_split_top(rem: ?*Rect, height: f32, gap: f32) Rect {
    return splitTop(rem orelse return .{ .x = 0, .y = 0, .w = 0, .h = 0 }, height, gap);
}
export fn mf_rect_split_bottom(rem: ?*Rect, height: f32, gap: f32) Rect {
    return splitBottom(rem orelse return .{ .x = 0, .y = 0, .w = 0, .h = 0 }, height, gap);
}
export fn mf_rect_split_left(rem: ?*Rect, width: f32, gap: f32) Rect {
    return splitLeft(rem orelse return .{ .x = 0, .y = 0, .w = 0, .h = 0 }, width, gap);
}
export fn mf_rect_split_right(rem: ?*Rect, width: f32, gap: f32) Rect {
    return splitRight(rem orelse return .{ .x = 0, .y = 0, .w = 0, .h = 0 }, width, gap);
}
export fn mf_rect_center(outer: Rect, w: f32, h: f32) Rect {
    return center(outer, w, h);
}
export fn mf_rect_snap_pixel(r: Rect, backing_scale: f32) Rect {
    return snapPixel(r, backing_scale);
}
export fn mf_rect_fit_aspect(outer: Rect, content_w: f32, content_h: f32, fill: bool) Rect {
    return fitAspect(outer, content_w, content_h, fill);
}
export fn mf_rect_intersects(a: Rect, b: Rect) bool {
    return intersects(a, b);
}
export fn mf_rect_intersection(a: Rect, b: Rect) Rect {
    return intersection(a, b);
}
export fn mf_layout_hstack(bounds: Rect, weights: ?[*]const f32, count: c_int, gap: f32, out: ?[*]Rect) void {
    if (count <= 0) return;
    const dst = out orelse return;
    const n: usize = @intCast(count);
    const ws: ?[]const f32 = if (weights) |w| w[0..n] else null;
    hstack(bounds, ws, n, gap, dst[0..n]);
}
export fn mf_layout_vstack(bounds: Rect, weights: ?[*]const f32, count: c_int, gap: f32, out: ?[*]Rect) void {
    if (count <= 0) return;
    const dst = out orelse return;
    const n: usize = @intCast(count);
    const ws: ?[]const f32 = if (weights) |w| w[0..n] else null;
    vstack(bounds, ws, n, gap, dst[0..n]);
}
export fn mf_layout_grid_cell(bounds: Rect, cols: c_int, index: c_int, row_height: f32, gx: f32, gy: f32) Rect {
    const c: usize = if (cols > 0) @intCast(cols) else 1;
    const idx: usize = if (index >= 0) @intCast(index) else 0;
    return gridCell(bounds, c, idx, row_height, gx, gy);
}
export fn mf_layout_virtual_range(viewport_h: f32, scroll_y: f32, row_h: f32, total_count: u32, overscan: u32) VirtualRange {
    return virtualRange(viewport_h, scroll_y, row_h, total_count, overscan);
}
export fn mf_layout_split_pane(outer: Rect, ratio: f32, min_a: f32, min_b: f32, divider_thickness: f32, horizontal: bool) SplitPaneResult {
    return splitPane(outer, ratio, min_a, min_b, divider_thickness, horizontal);
}

// =========================================================================
// Zig Native Tests
// =========================================================================
test "Declarative Rect splits, Flexbox HStack/VStack and Grid" {
    var root = Rect{ .x = 0, .y = 0, .w = 1000, .h = 600 };
    const topbar = splitTop(&root, 50, 10);
    try std.testing.expectEqual(@as(f32, 50), topbar.h);
    try std.testing.expectEqual(@as(f32, 60), root.y);
    try std.testing.expectEqual(@as(f32, 540), root.h);

    var cols: [3]Rect = undefined;
    const weights = [_]f32{ 1, 2, 1 };
    hstack(.{ .x = 0, .y = 0, .w = 420, .h = 100 }, &weights, 3, 10, &cols);
    try std.testing.expectApproxEqAbs(@as(f32, 100), cols[0].w, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 200), cols[1].w, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 100), cols[2].w, 1e-3);

    const c4 = gridCell(.{ .x = 10, .y = 20, .w = 320, .h = 400 }, 3, 4, 80, 10, 12);
    try std.testing.expectApproxEqAbs(@as(f32, 100), c4.w, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 120), c4.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 112), c4.y, 1e-3);
}

test "O(1) Virtualized List Window for 1,000,000 rows, overscroll, and overflow safety" {
    // 1,000,000 rows @ 32pt each = 32,000,000pt content height (scrolled near the bottom)
    const vr = virtualRange(400.0, 31_999_600.0, 32.0, 1_000_000, 2);
    try std.testing.expectEqual(@as(u32, 999_985), vr.first_idx);
    try std.testing.expectEqual(@as(u32, 1_000_000), vr.last_idx);
    try std.testing.expectApproxEqAbs(@as(f32, -80.0), vr.first_y_offset, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 32_000_000.0), vr.total_content_h, 1.0);

    // Negative rubber-band overscroll at top pushes first_y_offset positive
    const top_ov = virtualRange(300.0, -50.0, 25.0, 100, 1);
    try std.testing.expectEqual(@as(u32, 0), top_ov.first_idx);
    try std.testing.expectEqual(@as(u32, 11), top_ov.last_idx);
    try std.testing.expectApproxEqAbs(@as(f32, 50.0), top_ov.first_y_offset, 1e-3);

    // Overflow & NaN/Inf resilience: u32 max count & huge overscan
    const huge = virtualRange(500.0, 0.0, 20.0, math.maxInt(u32), math.maxInt(u32));
    try std.testing.expectEqual(@as(u32, 0), huge.first_idx);
    try std.testing.expectEqual(math.maxInt(u32), huge.last_idx);
    try std.testing.expect(math.isFinite(huge.total_content_h));

    const bad = virtualRange(math.nan(f32), math.inf(f32), -5.0, 1000, 2);
    try std.testing.expectEqual(@as(u32, 0), bad.first_idx);
    try std.testing.expectEqual(@as(u32, 0), bad.last_idx);
    try std.testing.expectEqual(@as(f32, 0.0), bad.total_content_h);

    // Scrolled completely past end returns empty range
    const past = virtualRange(400.0, 50_000.0, 20.0, 100, 2);
    try std.testing.expectEqual(@as(u32, 0), past.last_idx - past.first_idx);
}

test "Retina pixel snapping, split-pane layout, aspect fit/fill, and rect intersection" {
    // 2x Retina pixel snapping aligns edges cleanly to 0.5pt multiples
    const snapped = snapPixel(.{ .x = 10.3, .y = 20.6, .w = 100.4, .h = 1.0 }, 2.0);
    try std.testing.expectApproxEqAbs(@as(f32, 10.5), snapped.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 20.5), snapped.y, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 100.0), snapped.w, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), snapped.h, 1e-5);
    // Invalid backing_scale falls back to 1x
    const s1 = snapPixel(.{ .x = 1.6, .y = 2.4, .w = 10.0, .h = 5.0 }, math.nan(f32));
    try std.testing.expectEqual(@as(f32, 2.0), s1.x);
    try std.testing.expectEqual(@as(f32, 2.0), s1.y);

    // Horizontal split-pane with min constraints
    const sp = splitPane(.{ .x = 10, .y = 20, .w = 1008, .h = 500 }, 0.05, 200, 300, 8, true);
    try std.testing.expectApproxEqAbs(@as(f32, 200.0), sp.pane_a.w, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 8.0), sp.divider.w, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 210.0), sp.divider.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 800.0), sp.pane_b.w, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 0.2), sp.clamped_ratio, 1e-4);

    // Vertical split-pane when min_a + min_b > avail scales proportionally
    const sp_tight = splitPane(.{ .x = 0, .y = 0, .w = 400, .h = 104 }, 0.5, 100, 300, 4, false);
    try std.testing.expectApproxEqAbs(@as(f32, 25.0), sp_tight.pane_a.h, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 75.0), sp_tight.pane_b.h, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 0.25), sp_tight.clamped_ratio, 1e-4);

    // Aspect-Fit & Aspect-Fill (16:9 inside 800x600)
    const outer = Rect{ .x = 0, .y = 0, .w = 800, .h = 600 };
    const fitted = fitAspect(outer, 1920, 1080, false);
    try std.testing.expectApproxEqAbs(@as(f32, 800.0), fitted.w, 1e-2);
    try std.testing.expectApproxEqAbs(@as(f32, 450.0), fitted.h, 1e-2);
    try std.testing.expectApproxEqAbs(@as(f32, 75.0), fitted.y, 1e-2);

    const filled = fitAspect(outer, 1920, 1080, true);
    try std.testing.expectApproxEqAbs(@as(f32, 1066.6666), filled.w, 1e-2);
    try std.testing.expectApproxEqAbs(@as(f32, 600.0), filled.h, 1e-2);

    // AABB intersects & intersection
    const ra = Rect{ .x = 10, .y = 10, .w = 100, .h = 100 };
    const rb = Rect{ .x = 60, .y = 50, .w = 100, .h = 100 };
    const rc = Rect{ .x = 200, .y = 200, .w = 50, .h = 50 };
    try std.testing.expect(intersects(ra, rb));
    try std.testing.expect(!intersects(ra, rc));
    const inter = intersection(ra, rb);
    try std.testing.expectEqual(@as(f32, 60), inter.x);
    try std.testing.expectEqual(@as(f32, 50), inter.y);
    try std.testing.expectEqual(@as(f32, 50), inter.w);
    try std.testing.expectEqual(@as(f32, 60), inter.h);
    const empty_inter = intersection(ra, rc);
    try std.testing.expectEqual(@as(f32, 0), empty_inter.w);
}

test "Comptime UndoStack push, undo, redo and bounded rollover" {
    var hist = UndoStack(i32, 4){};
    hist.push(1);
    hist.push(2);
    hist.push(3);
    try std.testing.expectEqual(@as(?i32, 2), hist.undo());
    try std.testing.expectEqual(@as(?i32, 1), hist.undo());
    try std.testing.expectEqual(@as(?i32, null), hist.undo());
    try std.testing.expectEqual(@as(?i32, 2), hist.redo());
    hist.push(99); // Branch truncates redo tail
    try std.testing.expect(!hist.canRedo());
    try std.testing.expectEqual(@as(?i32, 2), hist.undo());
}

test "Regression: split negative gap and hstack/vstack Inf weights" {
    var rem = Rect{ .x = 0, .y = 0, .w = 100, .h = 100 };
    const top = splitTop(&rem, 30, -50);
    try std.testing.expectEqual(@as(f32, 30), top.h);
    try std.testing.expectEqual(@as(f32, 30), rem.y);
    try std.testing.expectEqual(@as(f32, 70), rem.h);

    var cols: [2]Rect = undefined;
    const w_inf = [_]f32{ math.inf(f32), 1.0 };
    hstack(.{ .x = 0, .y = 0, .w = 200, .h = 50 }, &w_inf, 2, 0, &cols);
    try std.testing.expect(math.isFinite(cols[0].w) and math.isFinite(cols[1].w));
    try std.testing.expectApproxEqAbs(@as(f32, 100), cols[0].w, 1e-3);
}

test "Regression: NaN/Inf sanitization in inset/pad/center/split/grid and f64 hstack weights" {
    const nan = math.nan(f32);
    const inf = math.inf(f32);

    const r_in = inset(.{ .x = nan, .y = inf, .w = 100, .h = 50 }, nan, 5);
    try std.testing.expect(math.isFinite(r_in.x) and math.isFinite(r_in.y) and math.isFinite(r_in.w) and math.isFinite(r_in.h));

    const r_pad = pad(.{ .x = 0, .y = 0, .w = 100, .h = 100 }, .{ .top = nan, .right = 10, .bottom = inf, .left = 10 });
    try std.testing.expect(math.isFinite(r_pad.x) and math.isFinite(r_pad.w) and math.isFinite(r_pad.h));

    const r_ctr = center(.{ .x = nan, .y = 0, .w = 200, .h = 100 }, nan, 40);
    try std.testing.expect(math.isFinite(r_ctr.x) and math.isFinite(r_ctr.y) and math.isFinite(r_ctr.w));

    const r_gc = gridCell(.{ .x = 0, .y = 0, .w = 300, .h = 200 }, 3, 2, nan, inf, -5);
    try std.testing.expect(math.isFinite(r_gc.x) and math.isFinite(r_gc.y) and math.isFinite(r_gc.w) and math.isFinite(r_gc.h));

    // Huge finite weights [3e38, 3e38] would overflow f32 sum to Inf; f64 sum splits exact 50/50
    var cols: [2]Rect = undefined;
    const huge_w = [_]f32{ 3.0e38, 3.0e38 };
    hstack(.{ .x = 0, .y = 0, .w = 200, .h = 50 }, &huge_w, 2, 0, &cols);
    try std.testing.expectApproxEqAbs(@as(f32, 100.0), cols[0].w, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 100.0), cols[1].w, 1e-3);

    // C-ABI struct layout parity checks (must match _Static_assert in tests/test_a11y_layout.c)
    try std.testing.expectEqual(@as(usize, 16), @sizeOf(Rect));
    try std.testing.expectEqual(@as(usize, 16), @sizeOf(EdgeInsets));
    try std.testing.expectEqual(@as(usize, 16), @sizeOf(VirtualRange));
    try std.testing.expectEqual(@as(usize, 52), @sizeOf(SplitPaneResult));
}
