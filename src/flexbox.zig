const std = @import("std");
const builtin = @import("builtin");
const math = std.math;
const layout = @import("layout.zig");
const telemetry = @import("telemetry.zig");

pub const Rect = layout.Rect;

pub const MAX_NODES: usize = 2048;
pub const INVALID_NODE: u32 = math.maxInt(u32);
pub const AUTO: f32 = -1.0;

const NONE_U16: u16 = math.maxInt(u16);

pub const Direction = enum(c_int) {
    row = 0,
    column = 1,
    row_reverse = 2,
    column_reverse = 3,
};

pub const Wrap = enum(c_int) {
    no_wrap = 0,
    wrap = 1,
};

pub const Justify = enum(c_int) {
    start = 0,
    center = 1,
    end = 2,
    space_between = 3,
    space_around = 4,
    space_evenly = 5,
};

pub const Align = enum(c_int) {
    stretch = 0,
    start = 1,
    center = 2,
    end = 3,
    auto = 4,
};

pub const MeasureFn = *const fn (
    node_id: u32,
    avail_w: f32,
    avail_h: f32,
    ctx: ?*anyopaque,
    out_w: *f32,
    out_h: *f32,
) callconv(.c) void;

pub const FlexStyle = extern struct {
    direction: Direction = .row,
    wrap: Wrap = .no_wrap,
    justify_content: Justify = .start,
    align_items: Align = .stretch,
    align_self: Align = .auto,

    width: f32 = AUTO,
    height: f32 = AUTO,
    min_w: f32 = 0.0,
    min_h: f32 = 0.0,
    max_w: f32 = AUTO,
    max_h: f32 = AUTO,

    flex_grow: f32 = 0.0,
    flex_shrink: f32 = 1.0,
    flex_basis: f32 = AUTO,

    padding: [4]f32 = .{ 0.0, 0.0, 0.0, 0.0 }, // top, right, bottom, left
    margin: [4]f32 = .{ 0.0, 0.0, 0.0, 0.0 }, // top, right, bottom, left

    row_gap: f32 = 0.0,
    col_gap: f32 = 0.0,
    aspect_ratio: f32 = 0.0,

    measure_fn: ?MeasureFn = null,
    measure_ctx: ?*anyopaque = null,
    user_id: u64 = 0,

    pub fn default() FlexStyle {
        return .{};
    }
};

inline fn safeFinite(v: f32, fallback: f32) f32 {
    return if (math.isFinite(v)) v else fallback;
}

inline fn safeNonNeg(v: f32) f32 {
    return if (math.isFinite(v) and v > 0.0) v else 0.0;
}

inline fn safeDim(v: f32) ?f32 {
    return if (math.isFinite(v) and v >= 0.0) v else null;
}

inline fn safeRatio(v: f32) ?f32 {
    return if (math.isFinite(v) and v > 0.0) v else null;
}

inline fn safeMargin(v: f32) f32 {
    return if (math.isFinite(v)) v else 0.0;
}

inline fn clampMinMax(val: f32, min_v: f32, max_v: ?f32) f32 {
    var r = @max(safeFinite(val, 0.0), min_v);
    if (max_v) |mx| {
        const eff_max = @max(mx, min_v); // CSS: min beats max when min > max
        if (r > eff_max) r = eff_max;
    }
    return @max(0.0, r);
}

inline fn sanitizeDirection(d: Direction) Direction {
    return switch (@intFromEnum(d)) {
        0 => .row,
        1 => .column,
        2 => .row_reverse,
        3 => .column_reverse,
        else => .row,
    };
}

inline fn sanitizeWrap(w: Wrap) Wrap {
    return switch (@intFromEnum(w)) {
        1 => .wrap,
        else => .no_wrap,
    };
}

inline fn sanitizeJustify(j: Justify) Justify {
    return switch (@intFromEnum(j)) {
        0 => .start,
        1 => .center,
        2 => .end,
        3 => .space_between,
        4 => .space_around,
        5 => .space_evenly,
        else => .start,
    };
}

inline fn sanitizeAlign(a: Align, fallback: Align) Align {
    return switch (@intFromEnum(a)) {
        0 => .stretch,
        1 => .start,
        2 => .center,
        3 => .end,
        4 => fallback,
        else => fallback,
    };
}

/// Strictly bounded, zero-allocation 2-pass CSS Flexbox Constraint Layout Engine.
pub const FlexTree = extern struct {
    styles: [MAX_NODES]FlexStyle = undefined,
    rects: [MAX_NODES]Rect = undefined,

    intrinsic_w: [MAX_NODES]f32 = undefined,
    intrinsic_h: [MAX_NODES]f32 = undefined,

    visited_epoch: [MAX_NODES]u32 = @splat(0),

    parent: [MAX_NODES]u16 = undefined,
    first_child: [MAX_NODES]u16 = undefined,
    last_child: [MAX_NODES]u16 = undefined,
    next_sibling: [MAX_NODES]u16 = undefined,
    child_count: [MAX_NODES]u16 = undefined,

    order: [MAX_NODES]u16 = undefined,
    scratch_children: [MAX_NODES]u16 = undefined,
    scratch_line_start: [MAX_NODES]u16 = undefined,
    scratch_line_len: [MAX_NODES]u16 = undefined,
    scratch_line_cross: [MAX_NODES]f32 = undefined,
    scratch_basis: [MAX_NODES]f32 = undefined,
    scratch_main: [MAX_NODES]f32 = undefined,
    scratch_cross: [MAX_NODES]f32 = undefined,
    scratch_min: [MAX_NODES]f32 = undefined,
    scratch_max: [MAX_NODES]f32 = undefined,
    scratch_frozen: [MAX_NODES]u8 = undefined,

    node_count: u32 = 0,
    solve_epoch: u32 = 0,
    last_visited_count: u32 = 0,
    backing_scale: f32 = 0.0,

    pub fn init(self: *FlexTree) void {
        self.node_count = 0;
        self.solve_epoch = 0;
        self.last_visited_count = 0;
        self.backing_scale = 0.0;
        @memset(&self.visited_epoch, 0);
    }

    /// O(1) frame reset — touches only counters, zero per-node clears needed.
    pub fn reset(self: *FlexTree) void {
        self.node_count = 0;
        self.last_visited_count = 0;
    }

    pub fn setBackingScale(self: *FlexTree, scale: f32) void {
        self.backing_scale = if (math.isFinite(scale) and scale > 0.0) @min(scale, 16.0) else 0.0;
    }

    pub fn addNode(self: *FlexTree, parent_id: u32, style: FlexStyle) u32 {
        if (self.node_count >= MAX_NODES) return INVALID_NODE;
        if (parent_id != INVALID_NODE and parent_id >= self.node_count) return INVALID_NODE;

        const idx_u32 = self.node_count;
        const idx: usize = @intCast(idx_u32);
        const idx_u16: u16 = @intCast(idx_u32);
        self.node_count += 1;

        self.styles[idx] = style;
        self.rects[idx] = .{ .x = 0.0, .y = 0.0, .w = 0.0, .h = 0.0 };
        self.intrinsic_w[idx] = 0.0;
        self.intrinsic_h[idx] = 0.0;
        self.visited_epoch[idx] = 0;
        self.parent[idx] = NONE_U16;
        self.first_child[idx] = NONE_U16;
        self.last_child[idx] = NONE_U16;
        self.next_sibling[idx] = NONE_U16;
        self.child_count[idx] = 0;

        if (parent_id != INVALID_NODE) {
            const p: usize = @intCast(parent_id);
            self.parent[idx] = @intCast(parent_id);
            if (self.first_child[p] == NONE_U16) {
                self.first_child[p] = idx_u16;
                self.last_child[p] = idx_u16;
            } else {
                const prev_last: usize = self.last_child[p];
                self.next_sibling[prev_last] = idx_u16;
                self.last_child[p] = idx_u16;
            }
            self.child_count[p] += 1;
        }

        return idx_u32;
    }

    pub fn setStyle(self: *FlexTree, node_id: u32, style: FlexStyle) bool {
        const count = @min(self.node_count, @as(u32, MAX_NODES));
        if (node_id >= count) return false;
        self.styles[node_id] = style;
        return true;
    }

    /// Attaches a detached node as the last child of `parent_id` with cycle protection.
    pub fn appendChild(self: *FlexTree, parent_id: u32, child_id: u32) bool {
        const count = @min(self.node_count, @as(u32, MAX_NODES));
        if (parent_id >= count or child_id >= count) return false;
        if (parent_id == child_id) return false;
        // Reject if child already has a parent (prevents DAG / double-link corruption)
        if (self.parent[child_id] != NONE_U16) return false;

        // Walk ancestors of parent_id to guarantee no cycle
        var cur: u16 = @intCast(parent_id);
        var hops: usize = 0;
        while (cur != NONE_U16 and cur < count and hops < MAX_NODES) : (hops += 1) {
            if (cur == @as(u16, @intCast(child_id))) return false;
            cur = self.parent[cur];
        }

        const p: usize = @intCast(parent_id);
        const c_u16: u16 = @intCast(child_id);
        self.parent[child_id] = @intCast(parent_id);
        self.next_sibling[child_id] = NONE_U16;
        if (self.first_child[p] == NONE_U16 or self.last_child[p] >= count) {
            self.first_child[p] = c_u16;
            self.last_child[p] = c_u16;
        } else {
            const prev_last: usize = self.last_child[p];
            self.next_sibling[prev_last] = c_u16;
            self.last_child[p] = c_u16;
        }
        self.child_count[p] += 1;
        return true;
    }

    pub fn getRect(self: *const FlexTree, node_id: u32) Rect {
        if (node_id >= self.node_count or node_id >= MAX_NODES) {
            return .{ .x = 0.0, .y = 0.0, .w = 0.0, .h = 0.0 };
        }
        return self.rects[node_id];
    }

    pub fn solve(self: *FlexTree, root_id: u32, avail_w: f32, avail_h: f32) void {
        self.solveEx(root_id, 0.0, 0.0, avail_w, avail_h, self.backing_scale);
    }

    pub fn solveEx(
        self: *FlexTree,
        root_id: u32,
        origin_x: f32,
        origin_y: f32,
        avail_w: f32,
        avail_h: f32,
        backing_scale: f32,
    ) void {
        const count = @min(self.node_count, @as(u32, MAX_NODES));
        if (root_id >= count) {
            self.last_visited_count = 0;
            return;
        }

        const safe_ox = safeFinite(origin_x, 0.0);
        const safe_oy = safeFinite(origin_y, 0.0);
        const root_avail_w = safeDim(avail_w);
        const root_avail_h = safeDim(avail_h);

        // Advance solve epoch (O(1) cycle/visited marker)
        self.solve_epoch +%= 1;
        if (self.solve_epoch == 0) {
            @memset(self.visited_epoch[0..count], 0);
            self.solve_epoch = 1;
        }
        const epoch = self.solve_epoch;

        // =====================================================================
        // Pass 0: Iterative BFS Topological Ordering (100% cycle & stack safe)
        // =====================================================================
        var order_len: usize = 0;
        var q_head: usize = 0;

        self.visited_epoch[root_id] = epoch;
        self.order[order_len] = @intCast(root_id);
        order_len += 1;

        while (q_head < order_len) : (q_head += 1) {
            const u: usize = self.order[q_head];
            self.rects[u] = .{ .x = 0.0, .y = 0.0, .w = 0.0, .h = 0.0 };

            var child = self.first_child[u];
            var steps: usize = 0;
            while (child != NONE_U16 and steps < count) : (steps += 1) {
                const c: usize = child;
                if (c >= count) break;
                if (self.visited_epoch[c] != epoch and order_len < MAX_NODES) {
                    self.visited_epoch[c] = epoch;
                    self.order[order_len] = child;
                    order_len += 1;
                }
                child = self.next_sibling[c];
            }
        }
        self.last_visited_count = @intCast(order_len);

        // =====================================================================
        // Pass 1: Bottom-Up Intrinsic Sizing & Wrap Estimation
        // =====================================================================
        var rev_idx: usize = order_len;
        while (rev_idx > 0) {
            rev_idx -= 1;
            const u: usize = self.order[rev_idx];
            self.computeIntrinsic(u, root_avail_w, root_avail_h, epoch, count);
        }

        // =====================================================================
        // Pass 2: Top-Down Constraint Distribution & Positioning
        // =====================================================================
        const rstyle = &self.styles[root_id];
        const rm_top = safeMargin(rstyle.margin[0]);
        const rm_right = safeMargin(rstyle.margin[1]);
        const rm_bottom = safeMargin(rstyle.margin[2]);
        const rm_left = safeMargin(rstyle.margin[3]);
        const r_min_w = safeNonNeg(rstyle.min_w);
        const r_min_h = safeNonNeg(rstyle.min_h);
        const r_max_w = safeDim(rstyle.max_w);
        const r_max_h = safeDim(rstyle.max_h);
        const r_ar = safeRatio(rstyle.aspect_ratio);

        const r_sw = safeDim(rstyle.width);
        const r_sh = safeDim(rstyle.height);

        var root_w: f32 = if (r_sw) |w|
            w
        else if (root_avail_w) |aw|
            @max(0.0, aw - rm_left - rm_right)
        else
            self.intrinsic_w[root_id];

        var root_h: f32 = if (r_sh) |h|
            h
        else if (root_avail_h) |ah|
            @max(0.0, ah - rm_top - rm_bottom)
        else
            self.intrinsic_h[root_id];

        if (r_ar) |ar| {
            if (r_sw != null and r_sh == null and root_avail_h == null) {
                root_h = root_w / ar;
            } else if (r_sh != null and r_sw == null and root_avail_w == null) {
                root_w = root_h * ar;
            }
        }

        root_w = clampMinMax(root_w, r_min_w, r_max_w);
        root_h = clampMinMax(root_h, r_min_h, r_max_h);

        self.rects[root_id] = .{
            .x = safe_ox + rm_left,
            .y = safe_oy + rm_top,
            .w = root_w,
            .h = root_h,
        };

        for (0..order_len) |i| {
            const u: usize = self.order[i];
            if (self.first_child[u] != NONE_U16) {
                self.layoutChildren(u, epoch, count);
            }
        }

        // Optional Retina physical-pixel snapping pass
        if (math.isFinite(backing_scale) and backing_scale > 0.0) {
            const s = @min(backing_scale, 16.0);
            for (0..order_len) |i| {
                const u: usize = self.order[i];
                self.rects[u] = layout.snapPixel(self.rects[u], s);
            }
        }
    }

    fn computeIntrinsic(
        self: *FlexTree,
        u: usize,
        root_avail_w: ?f32,
        root_avail_h: ?f32,
        epoch: u32,
        count: u32,
    ) void {
        const s = &self.styles[u];
        const pad_top = safeNonNeg(s.padding[0]);
        const pad_right = safeNonNeg(s.padding[1]);
        const pad_bottom = safeNonNeg(s.padding[2]);
        const pad_left = safeNonNeg(s.padding[3]);
        const pad_h = pad_left + pad_right;
        const pad_v = pad_top + pad_bottom;

        const sw = safeDim(s.width);
        const sh = safeDim(s.height);
        const min_w = safeNonNeg(s.min_w);
        const min_h = safeNonNeg(s.min_h);
        const max_w = safeDim(s.max_w);
        const max_h = safeDim(s.max_h);
        const ar = safeRatio(s.aspect_ratio);

        var cw: f32 = 0.0;
        var ch: f32 = 0.0;

        if (self.first_child[u] == NONE_U16) {
            // Leaf node
            if (s.measure_fn) |mfn| {
                if (sw == null or sh == null) {
                    const hint_w: f32 = if (sw) |w| @max(0.0, w - pad_h) else if (max_w) |mw| @max(0.0, mw - pad_h) else if (root_avail_w) |aw| @max(0.0, aw - pad_h) else AUTO;
                    const hint_h: f32 = if (sh) |h| @max(0.0, h - pad_v) else if (max_h) |mh| @max(0.0, mh - pad_v) else if (root_avail_h) |ah| @max(0.0, ah - pad_v) else AUTO;
                    var out_w: f32 = 0.0;
                    var out_h: f32 = 0.0;
                    mfn(@intCast(u), hint_w, hint_h, s.measure_ctx, &out_w, &out_h);
                    cw = sw orelse (safeNonNeg(out_w) + pad_h);
                    ch = sh orelse (safeNonNeg(out_h) + pad_v);
                } else {
                    cw = sw.?;
                    ch = sh.?;
                }
            } else {
                cw = sw orelse pad_h;
                ch = sh orelse pad_v;
            }
        } else {
            // Container node: aggregate children along main & cross axes
            const dir = sanitizeDirection(s.direction);
            const is_row = (dir == .row or dir == .row_reverse);
            const wrap_mode = sanitizeWrap(s.wrap);
            const main_gap = safeNonNeg(if (is_row) s.col_gap else s.row_gap);
            const cross_gap = safeNonNeg(if (is_row) s.row_gap else s.col_gap);

            const main_limit: ?f32 = if (wrap_mode == .wrap) blk: {
                const raw_lim = if (is_row) (sw orelse max_w) else (sh orelse max_h);
                if (raw_lim) |lim| {
                    break :blk @max(0.0, lim - (if (is_row) pad_h else pad_v));
                }
                break :blk null;
            } else null;

            var max_line_main: f32 = 0.0;
            var total_cross: f32 = 0.0;
            var cur_line_main: f32 = 0.0;
            var cur_line_cross: f32 = 0.0;
            var cur_line_items: u32 = 0;
            var line_count: u32 = 0;

            var child = self.first_child[u];
            var steps: usize = 0;
            while (child != NONE_U16 and steps < count) : (steps += 1) {
                const c: usize = child;
                if (c >= count) break;
                if (self.visited_epoch[c] == epoch and self.parent[c] == @as(u16, @intCast(u))) {
                    const cs = &self.styles[c];
                    const cm_main = if (is_row)
                        safeMargin(cs.margin[3]) + safeMargin(cs.margin[1])
                    else
                        safeMargin(cs.margin[0]) + safeMargin(cs.margin[2]);
                    const cm_cross = if (is_row)
                        safeMargin(cs.margin[0]) + safeMargin(cs.margin[2])
                    else
                        safeMargin(cs.margin[3]) + safeMargin(cs.margin[1]);

                    const c_min_m = safeNonNeg(if (is_row) cs.min_w else cs.min_h);
                    const c_max_m = safeDim(if (is_row) cs.max_w else cs.max_h);
                    const c_basis = safeDim(cs.flex_basis);
                    const c_main_inner = if (c_basis) |b|
                        clampMinMax(b, c_min_m, c_max_m)
                    else
                        (if (is_row) self.intrinsic_w[c] else self.intrinsic_h[c]);
                    const c_cross_inner = if (is_row) self.intrinsic_h[c] else self.intrinsic_w[c];

                    const c_main = @max(0.0, c_main_inner + cm_main);
                    const c_cross = @max(0.0, c_cross_inner + cm_cross);

                    if (main_limit) |lim| {
                        const add_gap = if (cur_line_items > 0) main_gap else 0.0;
                        if (cur_line_items > 0 and cur_line_main + add_gap + c_main > lim + 1e-4) {
                            if (cur_line_main > max_line_main) max_line_main = cur_line_main;
                            if (line_count > 0) total_cross += cross_gap;
                            total_cross += cur_line_cross;
                            line_count += 1;
                            cur_line_main = c_main;
                            cur_line_cross = c_cross;
                            cur_line_items = 1;
                        } else {
                            cur_line_main += add_gap + c_main;
                            if (c_cross > cur_line_cross) cur_line_cross = c_cross;
                            cur_line_items += 1;
                        }
                    } else {
                        if (cur_line_items > 0) cur_line_main += main_gap;
                        cur_line_main += c_main;
                        if (c_cross > cur_line_cross) cur_line_cross = c_cross;
                        cur_line_items += 1;
                    }
                }
                child = self.next_sibling[c];
            }

            if (cur_line_items > 0) {
                if (cur_line_main > max_line_main) max_line_main = cur_line_main;
                if (line_count > 0) total_cross += cross_gap;
                total_cross += cur_line_cross;
            }

            const auto_w = (if (is_row) max_line_main else total_cross) + pad_h;
            const auto_h = (if (is_row) total_cross else max_line_main) + pad_v;
            cw = sw orelse auto_w;
            ch = sh orelse auto_h;
        }

        // Aspect ratio resolution
        if (ar) |ratio| {
            if (sw != null and sh == null) {
                ch = cw / ratio;
            } else if (sh != null and sw == null) {
                cw = ch * ratio;
            }
        }

        self.intrinsic_w[u] = clampMinMax(cw, min_w, max_w);
        self.intrinsic_h[u] = clampMinMax(ch, min_h, max_h);
    }

    fn layoutChildren(self: *FlexTree, u: usize, epoch: u32, count: u32) void {
        const ps = &self.styles[u];
        const prect = self.rects[u];

        const pad_top = safeNonNeg(ps.padding[0]);
        const pad_right = safeNonNeg(ps.padding[1]);
        const pad_bottom = safeNonNeg(ps.padding[2]);
        const pad_left = safeNonNeg(ps.padding[3]);

        const inner_x = prect.x + pad_left;
        const inner_y = prect.y + pad_top;
        const inner_w = @max(0.0, prect.w - pad_left - pad_right);
        const inner_h = @max(0.0, prect.h - pad_top - pad_bottom);

        const dir = sanitizeDirection(ps.direction);
        const is_row = (dir == .row or dir == .row_reverse);
        const is_rev = (dir == .row_reverse or dir == .column_reverse);
        const wrap_mode = sanitizeWrap(ps.wrap);
        const justify = sanitizeJustify(ps.justify_content);
        const align_items = sanitizeAlign(ps.align_items, .stretch);

        const inner_main = if (is_row) inner_w else inner_h;
        const inner_cross = if (is_row) inner_h else inner_w;
        const main_gap = safeNonNeg(if (is_row) ps.col_gap else ps.row_gap);
        const cross_gap = safeNonNeg(if (is_row) ps.row_gap else ps.col_gap);

        // Gather direct children in contiguous scratch buffer
        var n: usize = 0;
        var child = self.first_child[u];
        var steps: usize = 0;
        while (child != NONE_U16 and steps < count and n < MAX_NODES) : (steps += 1) {
            const c: usize = child;
            if (c >= count) break;
            if (self.visited_epoch[c] == epoch and self.parent[c] == @as(u16, @intCast(u))) {
                self.scratch_children[n] = child;
                n += 1;
            }
            child = self.next_sibling[c];
        }
        if (n == 0) return;

        // Compute flex base size, min/max, and hypothetical main size per child
        for (0..n) |k| {
            const c: usize = self.scratch_children[k];
            const cs = &self.styles[c];
            const c_min = safeNonNeg(if (is_row) cs.min_w else cs.min_h);
            const c_max_opt = safeDim(if (is_row) cs.max_w else cs.max_h);
            const c_max = if (c_max_opt) |mx| @max(mx, c_min) else math.inf(f32);

            const basis: f32 = blk: {
                if (safeDim(cs.flex_basis)) |fb| break :blk fb;
                if (safeDim(if (is_row) cs.width else cs.height)) |d| break :blk d;
                if (safeRatio(cs.aspect_ratio)) |ratio| {
                    if (safeDim(if (is_row) cs.height else cs.width)) |cross_d| {
                        break :blk if (is_row) cross_d * ratio else cross_d / ratio;
                    }
                }
                if (!is_row and self.first_child[c] == NONE_U16 and cs.measure_fn != null) {
                    const mfn = cs.measure_fn.?;
                    const c_pad_h = safeNonNeg(cs.padding[3]) + safeNonNeg(cs.padding[1]);
                    const c_pad_v = safeNonNeg(cs.padding[0]) + safeNonNeg(cs.padding[2]);
                    const c_mw_hint = if (safeDim(cs.width)) |cw_ex|
                        @max(0.0, cw_ex - c_pad_h)
                    else
                        @max(0.0, inner_w - safeMargin(cs.margin[3]) - safeMargin(cs.margin[1]) - c_pad_h);
                    var mw: f32 = 0.0;
                    var mh: f32 = 0.0;
                    mfn(@intCast(c), c_mw_hint, inner_h, cs.measure_ctx, &mw, &mh);
                    break :blk safeNonNeg(mh) + c_pad_v;
                }
                break :blk if (is_row) self.intrinsic_w[c] else self.intrinsic_h[c];
            };

            self.scratch_basis[k] = basis;
            self.scratch_min[k] = c_min;
            self.scratch_max[k] = c_max;
            self.scratch_main[k] = clampMinMax(basis, c_min, c_max_opt);
        }

        // Partition into flex lines
        var line_count: usize = 0;
        if (wrap_mode == .no_wrap) {
            self.scratch_line_start[0] = 0;
            self.scratch_line_len[0] = @intCast(n);
            line_count = 1;
        } else {
            var line_start: usize = 0;
            var line_used: f32 = 0.0;
            var line_items: usize = 0;

            for (0..n) |k| {
                const c: usize = self.scratch_children[k];
                const cs = &self.styles[c];
                const cm = if (is_row)
                    safeMargin(cs.margin[3]) + safeMargin(cs.margin[1])
                else
                    safeMargin(cs.margin[0]) + safeMargin(cs.margin[2]);
                const outer_m = self.scratch_main[k] + cm;
                const add_gap = if (line_items > 0) main_gap else 0.0;

                if (line_items > 0 and line_used + add_gap + outer_m > inner_main + 1e-4) {
                    self.scratch_line_start[line_count] = @intCast(line_start);
                    self.scratch_line_len[line_count] = @intCast(line_items);
                    line_count += 1;
                    line_start = k;
                    line_used = outer_m;
                    line_items = 1;
                } else {
                    line_used += add_gap + outer_m;
                    line_items += 1;
                }
            }
            if (line_items > 0) {
                self.scratch_line_start[line_count] = @intCast(line_start);
                self.scratch_line_len[line_count] = @intCast(line_items);
                line_count += 1;
            }
        }

        // Resolve flexible main sizes & cross sizes for each line
        for (0..line_count) |li| {
            const start: usize = self.scratch_line_start[li];
            const len: usize = self.scratch_line_len[li];
            const end: usize = start + len;

            const line_gap_total = if (len > 1) main_gap * @as(f32, @floatFromInt(len - 1)) else 0.0;
            var sum_hypo_outer: f32 = line_gap_total;
            var sum_margins: f32 = 0.0;

            for (start..end) |k| {
                const c: usize = self.scratch_children[k];
                const cs = &self.styles[c];
                const cm = if (is_row)
                    safeMargin(cs.margin[3]) + safeMargin(cs.margin[1])
                else
                    safeMargin(cs.margin[0]) + safeMargin(cs.margin[2]);
                sum_margins += cm;
                sum_hypo_outer += self.scratch_main[k] + cm;
            }

            const growing = (inner_main - sum_hypo_outer) >= 0.0;

            // Exact CSS Flexbox §9.7 iterative freezing solver
            var unfrozen_count: usize = 0;
            var fixed_sum: f32 = line_gap_total + sum_margins;
            var init_basis_sum: f32 = 0.0;

            for (start..end) |k| {
                const c: usize = self.scratch_children[k];
                const cs = &self.styles[c];
                const flex_factor = safeNonNeg(if (growing) cs.flex_grow else cs.flex_shrink);
                const basis = self.scratch_basis[k];
                const hypo = self.scratch_main[k];

                const must_freeze = (flex_factor <= 0.0) or
                    (growing and basis > hypo) or
                    (!growing and basis < hypo);

                if (must_freeze) {
                    self.scratch_frozen[k] = 1;
                    self.scratch_main[k] = hypo;
                    fixed_sum += hypo;
                } else {
                    self.scratch_frozen[k] = 0;
                    self.scratch_main[k] = basis;
                    init_basis_sum += basis;
                    unfrozen_count += 1;
                }
            }

            const init_free = inner_main - fixed_sum - init_basis_sum;

            var iter: usize = 0;
            while (unfrozen_count > 0 and iter < len) : (iter += 1) {
                var sum_flex_raw: f32 = 0.0;
                var sum_scaled_shrink: f32 = 0.0;
                var unfrozen_basis_sum: f32 = 0.0;

                for (start..end) |k| {
                    if (self.scratch_frozen[k] != 0) continue;
                    const c: usize = self.scratch_children[k];
                    const cs = &self.styles[c];
                    const ff = safeNonNeg(if (growing) cs.flex_grow else cs.flex_shrink);
                    sum_flex_raw += ff;
                    sum_scaled_shrink += ff * @max(self.scratch_basis[k], 0.0);
                    unfrozen_basis_sum += self.scratch_basis[k];
                }

                var rem_free = inner_main - fixed_sum - unfrozen_basis_sum;
                if (sum_flex_raw < 1.0) {
                    const scaled_init = init_free * sum_flex_raw;
                    if (growing and scaled_init < rem_free) {
                        rem_free = @max(0.0, scaled_init);
                    } else if (!growing and scaled_init > rem_free) {
                        rem_free = @min(0.0, scaled_init);
                    }
                }

                // scratch_frozen states: 0 = unfrozen, 1 = frozen, 2 = min-violated, 3 = max-violated
                var total_violation: f32 = 0.0;

                if (growing and rem_free > 0.0 and sum_flex_raw > 0.0) {
                    for (start..end) |k| {
                        if (self.scratch_frozen[k] != 0) continue;
                        const c: usize = self.scratch_children[k];
                        const grow = safeNonNeg(self.styles[c].flex_grow);
                        const target = self.scratch_basis[k] + rem_free * (grow / sum_flex_raw);
                        const clamped = @min(@max(target, self.scratch_min[k]), self.scratch_max[k]);
                        const viol = clamped - target;
                        total_violation += viol;
                        self.scratch_main[k] = clamped;
                        if (viol > 0.0) {
                            self.scratch_frozen[k] = 2;
                        } else if (viol < 0.0) {
                            self.scratch_frozen[k] = 3;
                        }
                    }
                } else if (!growing and rem_free < 0.0) {
                    const use_scaled = sum_scaled_shrink > 0.0;
                    const denom = if (use_scaled) sum_scaled_shrink else sum_flex_raw;
                    if (denom > 0.0) {
                        for (start..end) |k| {
                            if (self.scratch_frozen[k] != 0) continue;
                            const c: usize = self.scratch_children[k];
                            const shrink = safeNonNeg(self.styles[c].flex_shrink);
                            const weight = if (use_scaled) shrink * @max(self.scratch_basis[k], 0.0) else shrink;
                            // CSS Flexbox §9.7: do NOT pre-clamp target to 0 before recording
                            // min-violation so any negative deficit is redistributed to siblings.
                            const target = self.scratch_basis[k] + rem_free * (weight / denom);
                            const clamped = @min(@max(target, self.scratch_min[k]), self.scratch_max[k]);
                            const viol = clamped - target;
                            total_violation += viol;
                            self.scratch_main[k] = clamped;
                            if (viol > 0.0) {
                                self.scratch_frozen[k] = 2;
                            } else if (viol < 0.0) {
                                self.scratch_frozen[k] = 3;
                            }
                        }
                    }
                } else {
                    for (start..end) |k| {
                        if (self.scratch_frozen[k] != 0) continue;
                        const clamped = @min(@max(self.scratch_basis[k], self.scratch_min[k]), self.scratch_max[k]);
                        self.scratch_main[k] = clamped;
                    }
                    break;
                }

                if (@abs(total_violation) <= 1e-4) {
                    break;
                }

                const freeze_tag: u8 = if (total_violation > 0.0) 2 else 3;
                var newly_frozen: usize = 0;
                for (start..end) |k| {
                    const st = self.scratch_frozen[k];
                    if (st == 1) continue;
                    if (st == freeze_tag) {
                        self.scratch_frozen[k] = 1;
                        fixed_sum += self.scratch_main[k];
                        unfrozen_count -= 1;
                        newly_frozen += 1;
                    } else {
                        self.scratch_frozen[k] = 0;
                    }
                }
                if (newly_frozen == 0) break;
            }

            // Compute each item's cross size & line cross size
            var max_line_cross: f32 = 0.0;
            for (start..end) |k| {
                const c: usize = self.scratch_children[k];
                const cs = &self.styles[c];
                const c_min_cross = safeNonNeg(if (is_row) cs.min_h else cs.min_w);
                const c_max_cross = safeDim(if (is_row) cs.max_h else cs.max_w);
                const c_explicit_cross = safeDim(if (is_row) cs.height else cs.width);
                const c_ar = safeRatio(cs.aspect_ratio);

                var item_cross: f32 = undefined;
                if (c_explicit_cross) |ec| {
                    item_cross = ec;
                } else if (c_ar) |ratio| {
                    item_cross = if (is_row) self.scratch_main[k] / ratio else self.scratch_main[k] * ratio;
                } else if (self.first_child[c] == NONE_U16 and cs.measure_fn != null) {
                    const mfn = cs.measure_fn.?;
                    const c_pad_h = safeNonNeg(cs.padding[3]) + safeNonNeg(cs.padding[1]);
                    const c_pad_v = safeNonNeg(cs.padding[0]) + safeNonNeg(cs.padding[2]);
                    var mw: f32 = 0.0;
                    var mh: f32 = 0.0;
                    if (is_row) {
                        mfn(@intCast(c), @max(0.0, self.scratch_main[k] - c_pad_h), inner_h, cs.measure_ctx, &mw, &mh);
                        item_cross = safeNonNeg(mh) + c_pad_v;
                    } else {
                        mfn(@intCast(c), inner_w, @max(0.0, self.scratch_main[k] - c_pad_v), cs.measure_ctx, &mw, &mh);
                        item_cross = safeNonNeg(mw) + c_pad_h;
                    }
                } else {
                    item_cross = if (is_row) self.intrinsic_h[c] else self.intrinsic_w[c];
                }

                item_cross = clampMinMax(item_cross, c_min_cross, c_max_cross);
                self.scratch_cross[k] = item_cross;

                const cm_cross = if (is_row)
                    safeMargin(cs.margin[0]) + safeMargin(cs.margin[2])
                else
                    safeMargin(cs.margin[3]) + safeMargin(cs.margin[1]);
                const outer_cross = @max(0.0, item_cross + cm_cross);
                if (outer_cross > max_line_cross) max_line_cross = outer_cross;
            }

            self.scratch_line_cross[li] = max_line_cross;
        }

        // Single-line container gives the line the full container inner_cross (CSS §9.4)
        if (line_count == 1) {
            self.scratch_line_cross[0] = inner_cross;
        }

        // Position every item across all lines
        var cross_cursor: f32 = 0.0;
        for (0..line_count) |li| {
            const start: usize = self.scratch_line_start[li];
            const len: usize = self.scratch_line_len[li];
            const end: usize = start + len;
            const line_cross = self.scratch_line_cross[li];

            const line_gap_total = if (len > 1) main_gap * @as(f32, @floatFromInt(len - 1)) else 0.0;
            var used_main: f32 = line_gap_total;
            for (start..end) |k| {
                const c: usize = self.scratch_children[k];
                const cs = &self.styles[c];
                const cm = if (is_row)
                    safeMargin(cs.margin[3]) + safeMargin(cs.margin[1])
                else
                    safeMargin(cs.margin[0]) + safeMargin(cs.margin[2]);
                used_main += self.scratch_main[k] + cm;
            }
            const free_main = inner_main - used_main;

            var lead: f32 = 0.0;
            var extra_between: f32 = 0.0;
            switch (justify) {
                .start => {
                    lead = 0.0;
                    extra_between = 0.0;
                },
                .end => {
                    lead = free_main;
                    extra_between = 0.0;
                },
                .center => {
                    lead = free_main * 0.5;
                    extra_between = 0.0;
                },
                .space_between => {
                    if (len > 1 and free_main > 0.0) {
                        lead = 0.0;
                        extra_between = free_main / @as(f32, @floatFromInt(len - 1));
                    } else {
                        lead = 0.0;
                        extra_between = 0.0;
                    }
                },
                .space_around => {
                    if (len > 0 and free_main > 0.0) {
                        const step = free_main / @as(f32, @floatFromInt(len));
                        lead = step * 0.5;
                        extra_between = step;
                    } else {
                        lead = free_main * 0.5;
                        extra_between = 0.0;
                    }
                },
                .space_evenly => {
                    if (len > 0 and free_main > 0.0) {
                        const step = free_main / @as(f32, @floatFromInt(len + 1));
                        lead = step;
                        extra_between = step;
                    } else {
                        lead = free_main * 0.5;
                        extra_between = 0.0;
                    }
                },
            }

            var main_cursor: f32 = lead;
            for (start..end) |k| {
                const c: usize = self.scratch_children[k];
                const cs = &self.styles[c];

                const m_top = safeMargin(cs.margin[0]);
                const m_right = safeMargin(cs.margin[1]);
                const m_bottom = safeMargin(cs.margin[2]);
                const m_left = safeMargin(cs.margin[3]);

                const m_main_start = if (is_row) (if (is_rev) m_right else m_left) else (if (is_rev) m_bottom else m_top);
                const m_main_end = if (is_row) (if (is_rev) m_left else m_right) else (if (is_rev) m_top else m_bottom);
                const m_cross_start = if (is_row) m_top else m_left;
                const m_cross_end = if (is_row) m_bottom else m_right;

                const item_main = self.scratch_main[k];
                var item_cross = self.scratch_cross[k];

                // Cross-axis alignment & stretch
                const eff_align = sanitizeAlign(cs.align_self, align_items);
                const explicit_cross = safeDim(if (is_row) cs.height else cs.width);
                const c_ar = safeRatio(cs.aspect_ratio);

                var cross_off: f32 = m_cross_start;
                if (eff_align == .stretch and explicit_cross == null and c_ar == null) {
                    const c_min_cross = safeNonNeg(if (is_row) cs.min_h else cs.min_w);
                    const c_max_cross = safeDim(if (is_row) cs.max_h else cs.max_w);
                    item_cross = clampMinMax(@max(0.0, line_cross - m_cross_start - m_cross_end), c_min_cross, c_max_cross);
                    cross_off = m_cross_start;
                } else {
                    const rem_cross = line_cross - item_cross - m_cross_start - m_cross_end;
                    switch (eff_align) {
                        .start, .stretch, .auto => cross_off = m_cross_start,
                        .center => cross_off = m_cross_start + rem_cross * 0.5,
                        .end => cross_off = line_cross - m_cross_end - item_cross,
                    }
                }

                const main_pos = if (!is_rev)
                    main_cursor + m_main_start
                else
                    inner_main - main_cursor - m_main_start - item_main;

                if (is_row) {
                    self.rects[c] = .{
                        .x = inner_x + main_pos,
                        .y = inner_y + cross_cursor + cross_off,
                        .w = item_main,
                        .h = item_cross,
                    };
                } else {
                    self.rects[c] = .{
                        .x = inner_x + cross_cursor + cross_off,
                        .y = inner_y + main_pos,
                        .w = item_cross,
                        .h = item_main,
                    };
                }

                main_cursor += m_main_start + item_main + m_main_end + main_gap + extra_between;
            }

            cross_cursor += line_cross + cross_gap;
        }
    }

    /// Deepest-node hit test (last painted child wins on overlap).
    pub fn hitTest(self: *const FlexTree, root_id: u32, x: f32, y: f32) u32 {
        if (!math.isFinite(x) or !math.isFinite(y)) return INVALID_NODE;
        const count = @min(self.node_count, @as(u32, MAX_NODES));
        if (root_id >= count or self.last_visited_count == 0) return INVALID_NODE;

        const n_vis = @min(@as(usize, self.last_visited_count), MAX_NODES);
        // Check that root matches last solved tree
        if (self.order[0] != @as(u16, @intCast(root_id))) return INVALID_NODE;

        // Reverse topological order finds the deepest (and last-sibling) node containing (x, y)
        var i: usize = n_vis;
        while (i > 0) {
            i -= 1;
            const u: usize = self.order[i];
            if (u >= count) continue;
            const r = self.rects[u];
            if (r.w > 0.0 and r.h > 0.0 and x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h) {
                return @intCast(u);
            }
        }
        return INVALID_NODE;
    }
};

// =========================================================================
// C-ABI Exports (mf_flexbox.h)
// =========================================================================
export fn mf_flex_style_default() FlexStyle {
    return FlexStyle.default();
}

export fn mf_flex_init(tree: ?*FlexTree) void {
    if (tree) |t| t.init();
}

export fn mf_flex_reset(tree: ?*FlexTree) void {
    if (tree) |t| t.reset();
}

export fn mf_flex_set_backing_scale(tree: ?*FlexTree, backing_scale: f32) void {
    if (tree) |t| t.setBackingScale(backing_scale);
}

export fn mf_flex_add_node(tree: ?*FlexTree, parent_id: u32, style: ?*const FlexStyle) u32 {
    const t = tree orelse return INVALID_NODE;
    const s = if (style) |sp| sp.* else FlexStyle.default();
    return t.addNode(parent_id, s);
}

export fn mf_flex_set_style(tree: ?*FlexTree, node_id: u32, style: ?*const FlexStyle) bool {
    const t = tree orelse return false;
    const sp = style orelse return false;
    return t.setStyle(node_id, sp.*);
}

export fn mf_flex_append_child(tree: ?*FlexTree, parent_id: u32, child_id: u32) bool {
    const t = tree orelse return false;
    return t.appendChild(parent_id, child_id);
}

export fn mf_flex_solve(tree: ?*FlexTree, root_id: u32, avail_w: f32, avail_h: f32) void {
    if (tree) |t| t.solve(root_id, avail_w, avail_h);
}

export fn mf_flex_solve_ex(
    tree: ?*FlexTree,
    root_id: u32,
    origin_x: f32,
    origin_y: f32,
    avail_w: f32,
    avail_h: f32,
    backing_scale: f32,
) void {
    if (tree) |t| t.solveEx(root_id, origin_x, origin_y, avail_w, avail_h, backing_scale);
}

export fn mf_flex_get_rect(tree: ?*const FlexTree, node_id: u32) Rect {
    const t = tree orelse return .{ .x = 0.0, .y = 0.0, .w = 0.0, .h = 0.0 };
    return t.getRect(node_id);
}

export fn mf_flex_node_count(tree: ?*const FlexTree) u32 {
    const t = tree orelse return 0;
    return t.node_count;
}

export fn mf_flex_hit_test(tree: ?*const FlexTree, root_id: u32, x: f32, y: f32) u32 {
    const t = tree orelse return INVALID_NODE;
    return t.hitTest(root_id, x, y);
}

// =========================================================================
// Monotonic Nanosecond Timer (for Zig benchmark test)
// =========================================================================
fn nowNs() u64 {
    return telemetry.nowNs();
}

// =========================================================================
// Zig Native Tests
// =========================================================================
test "Flexbox ROW/COLUMN, flex_grow, flex_shrink, min/max clamping, padding & gap" {
    var tree: FlexTree = undefined;
    tree.init();

    // Root row: 1000x400, padding 20 all around -> inner 960x360, col_gap 10
    const root = tree.addNode(INVALID_NODE, .{
        .direction = .row,
        .width = 1000,
        .height = 400,
        .padding = .{ 20, 20, 20, 20 },
        .col_gap = 10,
        .align_items = .stretch,
    });
    // 3 children -> 2 gaps = 20 -> 940 available for children
    // Child 0: fixed width 200, grow 0
    const c0 = tree.addNode(root, .{ .width = 200, .flex_grow = 0 });
    // Child 1: grow 1, max_w 200 (would get 740/3 = 246.67, clamped to 200!)
    const c1 = tree.addNode(root, .{ .flex_grow = 1, .max_w = 200 });
    // Child 2: grow 2 -> gets remaining 740 - 200 = 540!
    const c2 = tree.addNode(root, .{ .flex_grow = 2 });

    tree.solve(root, 1000, 400);

    const r0 = tree.getRect(c0);
    const r1 = tree.getRect(c1);
    const r2 = tree.getRect(c2);

    try std.testing.expectApproxEqAbs(@as(f32, 20.0), r0.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 200.0), r0.w, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 360.0), r0.h, 1e-3);

    try std.testing.expectApproxEqAbs(@as(f32, 230.0), r1.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 200.0), r1.w, 1e-3);

    try std.testing.expectApproxEqAbs(@as(f32, 440.0), r2.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 540.0), r2.w, 1e-3);

    // Test flex_shrink with min_w floor
    tree.reset();
    const sroot = tree.addNode(INVALID_NODE, .{ .direction = .row, .width = 300, .height = 100 });
    // Two 200px items in 300px container -> need to shrink by 100px
    // s0 has min_w=180 (can only shrink by 20), s1 absorbs remaining 80 -> 120px!
    const s0 = tree.addNode(sroot, .{ .flex_basis = 200, .flex_shrink = 1, .min_w = 180 });
    const s1 = tree.addNode(sroot, .{ .flex_basis = 200, .flex_shrink = 1 });
    tree.solve(sroot, 300, 100);

    try std.testing.expectApproxEqAbs(@as(f32, 180.0), tree.getRect(s0).w, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 120.0), tree.getRect(s1).w, 1e-3);
}

test "Flexbox WRAP, justify_content modes, align_self, ROW_REVERSE & COLUMN_REVERSE" {
    var tree: FlexTree = undefined;
    tree.init();

    // 250px wide container with WRAP, col_gap=10, row_gap=15 -> 2x 100px items per row (210 <= 250), 3rd wraps
    const root = tree.addNode(INVALID_NODE, .{
        .direction = .row,
        .wrap = .wrap,
        .width = 250,
        .height = 300,
        .col_gap = 10,
        .row_gap = 15,
        .align_items = .start,
    });
    const a = tree.addNode(root, .{ .width = 100, .height = 40 });
    const b = tree.addNode(root, .{ .width = 100, .height = 60 });
    const c = tree.addNode(root, .{ .width = 100, .height = 30, .align_self = .end });
    const d = tree.addNode(root, .{ .width = 100, .height = 50 });

    tree.solve(root, 250, 300);

    // Line 1: a (0,0), b (110,0), line_cross = 60
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), tree.getRect(a).x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), tree.getRect(a).y, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 110.0), tree.getRect(b).x, 1e-3);
    // Line 2 starts at y = 60 + 15 = 75, line_cross = 50; c has align_self=end -> y = 75 + (50 - 30) = 95
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), tree.getRect(c).x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 95.0), tree.getRect(c).y, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 110.0), tree.getRect(d).x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 75.0), tree.getRect(d).y, 1e-3);

    // SPACE_BETWEEN & ROW_REVERSE
    tree.reset();
    const rroot = tree.addNode(INVALID_NODE, .{
        .direction = .row_reverse,
        .justify_content = .space_between,
        .align_items = .center,
        .width = 400,
        .height = 100,
    });
    const x0 = tree.addNode(rroot, .{ .width = 50, .height = 20 });
    const x1 = tree.addNode(rroot, .{ .width = 50, .height = 40 });
    const x2 = tree.addNode(rroot, .{ .width = 50, .height = 20 });
    tree.solve(rroot, 400, 100);
    // In row_reverse, x0 is on the right (350), x1 in middle (175), x2 on left (0)
    try std.testing.expectApproxEqAbs(@as(f32, 350.0), tree.getRect(x0).x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 175.0), tree.getRect(x1).x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), tree.getRect(x2).x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 30.0), tree.getRect(x1).y, 1e-3);

    // SPACE_EVENLY
    tree.reset();
    const eroot = tree.addNode(INVALID_NODE, .{
        .direction = .column_reverse,
        .justify_content = .space_evenly,
        .width = 100,
        .height = 190,
    });
    const e0 = tree.addNode(eroot, .{ .width = 50, .height = 50 });
    const e1 = tree.addNode(eroot, .{ .width = 50, .height = 50 });
    tree.solve(eroot, 100, 190);
    // free = 90, 3 slots -> 30 each. column_reverse: e0 at 190 - 30 - 50 = 110, e1 at 30
    try std.testing.expectApproxEqAbs(@as(f32, 110.0), tree.getRect(e0).y, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 30.0), tree.getRect(e1).y, 1e-3);
}

fn mockTextMeasure(_: u32, avail_w: f32, _: f32, ctx: ?*anyopaque, out_w: *f32, out_h: *f32) callconv(.c) void {
    const char_count: f32 = if (ctx) |p| @as(*const f32, @ptrCast(@alignCast(p))).* else 20.0;
    const total_w = char_count * 10.0;
    if (avail_w > 0.0 and total_w > avail_w) {
        const lines = @ceil(total_w / avail_w);
        out_w.* = avail_w;
        out_h.* = lines * 20.0;
    } else {
        out_w.* = total_w;
        out_h.* = 20.0;
    }
}

test "Flexbox intrinsic measure callback, aspect ratio, Retina snapping, cycle & NaN safety" {
    var tree: FlexTree = undefined;
    tree.init();

    var chars: f32 = 40.0; // 400px single-line, wraps to 2 lines (40px tall) at 200px width
    const root = tree.addNode(INVALID_NODE, .{
        .direction = .column,
        .width = 200,
        .height = AUTO,
        .align_items = .stretch,
    });
    const txt = tree.addNode(root, .{
        .measure_fn = mockTextMeasure,
        .measure_ctx = &chars,
    });
    const thumb = tree.addNode(root, .{
        .width = 160,
        .aspect_ratio = 16.0 / 9.0,
    });

    tree.solveEx(root, 0.3, 0.7, 200, AUTO, 2.0);

    const tr = tree.getRect(txt);
    const thr = tree.getRect(thumb);
    try std.testing.expectApproxEqAbs(@as(f32, 200.0), tr.w, 1e-2);
    try std.testing.expectApproxEqAbs(@as(f32, 40.0), tr.h, 1e-2);
    try std.testing.expectApproxEqAbs(@as(f32, 160.0), thr.w, 1e-2);
    try std.testing.expectApproxEqAbs(@as(f32, 90.0), thr.h, 1e-2);
    // Retina 2x snapping keeps x/y on 0.5pt grid
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), tr.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), tr.y, 1e-4);

    // Cycle & NaN safety
    tree.reset();
    const n0 = tree.addNode(INVALID_NODE, .{
        .width = math.nan(f32),
        .height = math.inf(f32),
        .col_gap = math.nan(f32),
        .padding = .{ math.nan(f32), -10.0, math.inf(f32), 5.0 },
    });
    const n1 = tree.addNode(n0, .{ .flex_grow = math.inf(f32), .flex_shrink = math.nan(f32) });
    // Attempting to make n0 a child of n1 must be rejected
    try std.testing.expect(!tree.appendChild(n1, n0));
    try std.testing.expect(!tree.appendChild(n0, n0));
    // Invalid parent rejected
    try std.testing.expectEqual(INVALID_NODE, tree.addNode(9999, .{}));

    tree.solve(n0, math.nan(f32), math.inf(f32));
    const nr0 = tree.getRect(n0);
    const nr1 = tree.getRect(n1);
    try std.testing.expect(math.isFinite(nr0.x) and math.isFinite(nr0.y) and math.isFinite(nr0.w) and math.isFinite(nr0.h));
    try std.testing.expect(math.isFinite(nr1.x) and math.isFinite(nr1.y) and math.isFinite(nr1.w) and math.isFinite(nr1.h));
}

test "Flexbox 1,000-node tree correctness & performance benchmark" {
    var tree: FlexTree = undefined;
    tree.init();

    // Build a realistic 1,001-node UI hierarchy:
    // 1 root column -> 20 row sections -> 10 cards per section -> 4 leaf widgets per card = 1 + 20 + 200 + 800 = 1021 nodes
    const root = tree.addNode(INVALID_NODE, .{
        .direction = .column,
        .width = 1600,
        .height = 1200,
        .padding = .{ 12, 12, 12, 12 },
        .row_gap = 4,
    });
    var last_leaf: u32 = INVALID_NODE;
    for (0..20) |_| {
        const sec = tree.addNode(root, .{
            .direction = .row,
            .flex_grow = 1,
            .col_gap = 4,
        });
        for (0..10) |_| {
            const card = tree.addNode(sec, .{
                .direction = .column,
                .flex_grow = 1,
                .padding = .{ 2, 2, 2, 2 },
                .row_gap = 2,
            });
            for (0..4) |j| {
                last_leaf = tree.addNode(card, .{
                    .flex_grow = @as(f32, @floatFromInt(j + 1)),
                    .min_h = 4,
                });
            }
        }
    }
    try std.testing.expectEqual(@as(u32, 1021), tree.node_count);

    // Warmup + measure 50 iterations
    tree.solve(root, 1600, 1200);
    const iters: u64 = 50;
    const t0 = nowNs();
    for (0..iters) |_| {
        tree.solve(root, 1600, 1200);
    }
    const elapsed_ns = nowNs() - t0;
    const avg_us = @as(f64, @floatFromInt(elapsed_ns)) / @as(f64, @floatFromInt(iters)) / 1000.0;

    // Verify leaf rect is valid, inside root bounds, and hit-testable
    const lr = tree.getRect(last_leaf);
    try std.testing.expect(lr.w > 100.0 and lr.h > 4.0);
    try std.testing.expect(lr.x + lr.w <= 1600.0 - 11.9);
    try std.testing.expect(lr.y + lr.h <= 1200.0 - 11.9);
    try std.testing.expectEqual(last_leaf, tree.hitTest(root, lr.x + lr.w * 0.5, lr.y + lr.h * 0.5));

    // In ReleaseFast expect well under 50 us; in Debug allow generous headroom
    if (builtin.mode == .fast) {
        try std.testing.expect(avg_us < 50.0);
    }
}

test "Regression: CSS Flexbox §9.7 shrink clamping to 0 redistributes deficit to siblings without overflow" {
    var tree: FlexTree = undefined;
    tree.init();

    // Container 80px wide, two 100px items: A shrinks 10x faster than B.
    // On iter 0: A targets 100 - 120*(1000/1100) = -9.09 -> clamps to 0 (+9.09 min violation), freezes at 0.
    // On iter 1: B absorbs full remaining deficit -> B = 80px (sum = 80px, ZERO container overflow!).
    const root = tree.addNode(INVALID_NODE, .{ .direction = .row, .width = 80, .height = 40 });
    const a = tree.addNode(root, .{ .flex_basis = 100, .flex_shrink = 10, .min_w = 0 });
    const b = tree.addNode(root, .{ .flex_basis = 100, .flex_shrink = 1, .min_w = 0 });

    tree.solve(root, 80, 40);
    const ra = tree.getRect(a);
    const rb = tree.getRect(b);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), ra.w, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 80.0), rb.w, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), rb.x, 1e-3);

    // C-ABI struct layout parity check (must match _Static_assert in tests/test_flex_reactive.c)
    try std.testing.expectEqual(@as(usize, 128), @sizeOf(FlexStyle));
}
