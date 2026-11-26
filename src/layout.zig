const std = @import("std");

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

pub fn inset(r: Rect, dx: f32, dy: f32) Rect {
    return .{
        .x = r.x + dx,
        .y = r.y + dy,
        .w = @max(0.0, r.w - dx * 2.0),
        .h = @max(0.0, r.h - dy * 2.0),
    };
}

pub fn pad(r: Rect, p: EdgeInsets) Rect {
    return .{
        .x = r.x + p.left,
        .y = r.y + p.top,
        .w = @max(0.0, r.w - p.left - p.right),
        .h = @max(0.0, r.h - p.top - p.bottom),
    };
}

pub fn splitTop(rem: *Rect, height: f32, gap: f32) Rect {
    const rem_h = @max(0.0, rem.h);
    const safe_gap = if (std.math.isFinite(gap)) @max(0.0, gap) else 0.0;
    const h = @min(rem_h, if (std.math.isFinite(height)) @max(0.0, height) else 0.0);
    const top = Rect{ .x = rem.x, .y = rem.y, .w = @max(0.0, rem.w), .h = h };
    const adv = @min(rem_h, h + safe_gap);
    rem.y += adv;
    rem.h = rem_h - adv;
    return top;
}

pub fn splitBottom(rem: *Rect, height: f32, gap: f32) Rect {
    const rem_h = @max(0.0, rem.h);
    const safe_gap = if (std.math.isFinite(gap)) @max(0.0, gap) else 0.0;
    const h = @min(rem_h, if (std.math.isFinite(height)) @max(0.0, height) else 0.0);
    const bot = Rect{ .x = rem.x, .y = rem.y + rem_h - h, .w = @max(0.0, rem.w), .h = h };
    const adv = @min(rem_h, h + safe_gap);
    rem.h = rem_h - adv;
    return bot;
}

pub fn splitLeft(rem: *Rect, width: f32, gap: f32) Rect {
    const rem_w = @max(0.0, rem.w);
    const safe_gap = if (std.math.isFinite(gap)) @max(0.0, gap) else 0.0;
    const w = @min(rem_w, if (std.math.isFinite(width)) @max(0.0, width) else 0.0);
    const left = Rect{ .x = rem.x, .y = rem.y, .w = w, .h = @max(0.0, rem.h) };
    const adv = @min(rem_w, w + safe_gap);
    rem.x += adv;
    rem.w = rem_w - adv;
    return left;
}

pub fn splitRight(rem: *Rect, width: f32, gap: f32) Rect {
    const rem_w = @max(0.0, rem.w);
    const safe_gap = if (std.math.isFinite(gap)) @max(0.0, gap) else 0.0;
    const w = @min(rem_w, if (std.math.isFinite(width)) @max(0.0, width) else 0.0);
    const right = Rect{ .x = rem.x + rem_w - w, .y = rem.y, .w = w, .h = @max(0.0, rem.h) };
    const adv = @min(rem_w, w + safe_gap);
    rem.w = rem_w - adv;
    return right;
}

pub fn center(outer: Rect, w: f32, h: f32) Rect {
    return .{
        .x = outer.x + (outer.w - w) * 0.5,
        .y = outer.y + (outer.h - h) * 0.5,
        .w = w,
        .h = h,
    };
}

pub fn hstack(bounds: Rect, weights: ?[]const f32, count: usize, gap: f32, out: []Rect) void {
    const n = @min(count, out.len);
    if (n == 0) return;
    const safe_gap = if (std.math.isFinite(gap)) @max(0.0, gap) else 0.0;
    const total_gap = safe_gap * @as(f32, @floatFromInt(if (n > 1) n - 1 else 0));
    const avail = @max(0.0, bounds.w - total_gap);
    var sum_w: f32 = 0.0;
    for (0..n) |i| {
        const w = if (weights) |ws| (if (i < ws.len and std.math.isFinite(ws[i]) and ws[i] > 0.0) ws[i] else 1.0) else 1.0;
        sum_w += w;
    }
    if (!std.math.isFinite(sum_w) or sum_w <= 0.0) sum_w = @floatFromInt(n);
    var cur_x = bounds.x;
    for (0..n) |i| {
        const w = if (weights) |ws| (if (i < ws.len and std.math.isFinite(ws[i]) and ws[i] > 0.0) ws[i] else 1.0) else 1.0;
        const cw = avail * (w / sum_w);
        out[i] = .{ .x = cur_x, .y = bounds.y, .w = cw, .h = bounds.h };
        cur_x += cw + safe_gap;
    }
}

pub fn vstack(bounds: Rect, weights: ?[]const f32, count: usize, gap: f32, out: []Rect) void {
    const n = @min(count, out.len);
    if (n == 0) return;
    const safe_gap = if (std.math.isFinite(gap)) @max(0.0, gap) else 0.0;
    const total_gap = safe_gap * @as(f32, @floatFromInt(if (n > 1) n - 1 else 0));
    const avail = @max(0.0, bounds.h - total_gap);
    var sum_w: f32 = 0.0;
    for (0..n) |i| {
        const w = if (weights) |ws| (if (i < ws.len and std.math.isFinite(ws[i]) and ws[i] > 0.0) ws[i] else 1.0) else 1.0;
        sum_w += w;
    }
    if (!std.math.isFinite(sum_w) or sum_w <= 0.0) sum_w = @floatFromInt(n);
    var cur_y = bounds.y;
    for (0..n) |i| {
        const w = if (weights) |ws| (if (i < ws.len and std.math.isFinite(ws[i]) and ws[i] > 0.0) ws[i] else 1.0) else 1.0;
        const ch = avail * (w / sum_w);
        out[i] = .{ .x = bounds.x, .y = cur_y, .w = bounds.w, .h = ch };
        cur_y += ch + safe_gap;
    }
}

pub fn gridCell(bounds: Rect, cols_in: usize, index: usize, row_height: f32, gap_x: f32, gap_y: f32) Rect {
    const cols = @max(1, cols_in);
    const col = index % cols;
    const row = index / cols;
    const cell_w = @max(0.0, (bounds.w - gap_x * @as(f32, @floatFromInt(cols - 1))) / @as(f32, @floatFromInt(cols)));
    return .{
        .x = bounds.x + @as(f32, @floatFromInt(col)) * (cell_w + gap_x),
        .y = bounds.y + @as(f32, @floatFromInt(row)) * (row_height + gap_y),
        .w = cell_w,
        .h = row_height,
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
    const w_inf = [_]f32{ std.math.inf(f32), 1.0 };
    hstack(.{ .x = 0, .y = 0, .w = 200, .h = 50 }, &w_inf, 2, 0, &cols);
    try std.testing.expect(std.math.isFinite(cols[0].w) and std.math.isFinite(cols[1].w));
    try std.testing.expectApproxEqAbs(@as(f32, 100), cols[0].w, 1e-3);
}
