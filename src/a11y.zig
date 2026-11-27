const std = @import("std");

pub const Role = enum(c_int) {
    button = 0,
    toggle = 1,
    slider = 2,
    tab = 3,
    text_field = 4,
    popup_button = 5,
    progress = 6,
    static_text = 7,
    group = 8,
    dialog = 9,
};

pub const MAX_NODES = 256;

pub const Node = extern struct {
    id: u64 = 0,
    role: Role = .button,
    x: f32 = 0,
    y: f32 = 0,
    w: f32 = 0,
    h: f32 = 0,
    label: [128]u8 = @splat(0),
    value_text: [128]u8 = @splat(0),
    help_text: [128]u8 = @splat(0),
    numeric_value: f32 = 0,
    min_value: f32 = 0,
    max_value: f32 = 1,
    focusable: bool = true,
    disabled: bool = false,
    checked: bool = false,
    selected: bool = false,
};

pub const Prefs = extern struct {
    reduced_motion: bool = false,
    high_contrast: bool = false,
    voiceover_enabled: bool = false,
    font_scale: f32 = 1.0,
};

pub const Tree = extern struct {
    nodes: [MAX_NODES]Node = @splat(.{}),
    count: u32 = 0,
    focused_id: u64 = 0,
    pending_activate_id: u64 = 0,
    pending_step_delta: i32 = 0,
    prefs: Prefs = .{},
    keyboard_nav_active: bool = false,

    pub fn beginFrame(self: *Tree) void {
        self.count = 0;
    }

    pub fn push(self: *Tree, node: Node) i32 {
        if (self.count >= MAX_NODES) return -1;
        const idx = self.count;
        self.nodes[idx] = node;
        // Guarantee C-string NUL termination for VoiceOver/AppKit consumers
        self.nodes[idx].label[self.nodes[idx].label.len - 1] = 0;
        self.nodes[idx].value_text[self.nodes[idx].value_text.len - 1] = 0;
        self.nodes[idx].help_text[self.nodes[idx].help_text.len - 1] = 0;
        self.count += 1;
        return @intCast(idx);
    }

    pub fn findById(self: *const Tree, id: u64) i32 {
        if (id == 0) return -1;
        const n_nodes = @min(self.count, MAX_NODES);
        for (0..n_nodes) |i| {
            if (self.nodes[i].id == id) return @intCast(i);
        }
        return -1;
    }

    pub fn focusNext(self: *Tree) u64 {
        const n_nodes = @min(self.count, MAX_NODES);
        if (n_nodes == 0) return 0;
        self.keyboard_nav_active = true;
        const cur = self.findById(self.focused_id);
        var start: usize = if (cur >= 0) @as(usize, @intCast(cur)) + 1 else 0;
        for (0..n_nodes) |_| {
            const idx = start % n_nodes;
            const n = &self.nodes[idx];
            if (n.id != 0 and n.focusable and !n.disabled) {
                self.focused_id = n.id;
                return n.id;
            }
            start += 1;
        }
        self.focused_id = 0;
        return 0;
    }

    pub fn focusPrev(self: *Tree) u64 {
        const n_nodes = @min(self.count, MAX_NODES);
        if (n_nodes == 0) return 0;
        self.keyboard_nav_active = true;
        const cur = self.findById(self.focused_id);
        var idx: usize = if (cur > 0) @as(usize, @intCast(cur)) - 1 else n_nodes - 1;
        for (0..n_nodes) |_| {
            const n = &self.nodes[idx];
            if (n.id != 0 and n.focusable and !n.disabled) {
                self.focused_id = n.id;
                return n.id;
            }
            idx = if (idx == 0) n_nodes - 1 else idx - 1;
        }
        self.focused_id = 0;
        return 0;
    }

    pub fn hitTest(self: *const Tree, x: f32, y: f32) i32 {
        if (!std.math.isFinite(x) or !std.math.isFinite(y)) return -1;
        var i: usize = @min(self.count, MAX_NODES);
        while (i > 0) {
            i -= 1;
            const n = &self.nodes[i];
            if (std.math.isFinite(n.x) and std.math.isFinite(n.y) and
                std.math.isFinite(n.w) and std.math.isFinite(n.h) and
                n.w > 0 and n.h > 0 and x >= n.x and x <= n.x + n.w and y >= n.y and y <= n.y + n.h)
            {
                return @intCast(i);
            }
        }
        return -1;
    }
};

// =========================================================================
// C-ABI Exports (mf_a11y.h)
// =========================================================================
export fn mf_a11y_init(tree: ?*Tree) void {
    const t = tree orelse return;
    t.* = .{};
}

export fn mf_a11y_begin_frame(tree: ?*Tree) void {
    if (tree) |t| t.beginFrame();
}

export fn mf_a11y_push_node(tree: ?*Tree, node: ?*const Node) c_int {
    const t = tree orelse return -1;
    const n = node orelse return -1;
    return @intCast(t.push(n.*));
}

export fn mf_a11y_focus_next(tree: ?*Tree) u64 {
    return if (tree) |t| t.focusNext() else 0;
}

export fn mf_a11y_focus_prev(tree: ?*Tree) u64 {
    return if (tree) |t| t.focusPrev() else 0;
}

export fn mf_a11y_set_focus(tree: ?*Tree, id: u64, show_ring: bool) void {
    const t = tree orelse return;
    if (t.focused_id != id) {
        t.pending_step_delta = 0;
    }
    t.focused_id = id;
    t.keyboard_nav_active = show_ring;
}

export fn mf_a11y_clear_focus(tree: ?*Tree) void {
    const t = tree orelse return;
    t.focused_id = 0;
    t.pending_step_delta = 0;
    t.keyboard_nav_active = false;
}

export fn mf_a11y_trigger_focused(tree: ?*Tree) void {
    const t = tree orelse return;
    if (t.focused_id != 0) t.pending_activate_id = t.focused_id;
}

export fn mf_a11y_step_focused(tree: ?*Tree, delta: i32) void {
    const t = tree orelse return;
    if (t.focused_id != 0) t.pending_step_delta +|= delta;
}

export fn mf_a11y_consume_activation(tree: ?*Tree, id: u64) bool {
    const t = tree orelse return false;
    if (id != 0 and t.pending_activate_id == id) {
        t.pending_activate_id = 0;
        return true;
    }
    return false;
}

export fn mf_a11y_consume_step(tree: ?*Tree, id: u64) i32 {
    const t = tree orelse return 0;
    if (id != 0 and t.focused_id == id and t.pending_step_delta != 0) {
        const d = t.pending_step_delta;
        t.pending_step_delta = 0;
        return d;
    }
    return 0;
}

export fn mf_a11y_find_by_id(tree: ?*const Tree, id: u64) c_int {
    return if (tree) |t| @intCast(t.findById(id)) else -1;
}

export fn mf_a11y_hit_test(tree: ?*const Tree, x: f32, y: f32) c_int {
    return if (tree) |t| @intCast(t.hitTest(x, y)) else -1;
}

// =========================================================================
// Zig Native Tests
// =========================================================================
test "Accessibility focus traversal wraps, skips disabled/non-focusable, and hit-tests" {
    var tree = Tree{};
    _ = tree.push(.{ .id = 10, .role = .button, .x = 0, .y = 0, .w = 100, .h = 30, .focusable = true });
    _ = tree.push(.{ .id = 20, .role = .static_text, .x = 0, .y = 40, .w = 100, .h = 20, .focusable = false });
    _ = tree.push(.{ .id = 30, .role = .button, .x = 0, .y = 70, .w = 100, .h = 30, .focusable = true, .disabled = true });
    _ = tree.push(.{ .id = 40, .role = .slider, .x = 0, .y = 110, .w = 200, .h = 30, .focusable = true });

    try std.testing.expectEqual(@as(u64, 10), tree.focusNext());
    try std.testing.expectEqual(@as(u64, 40), tree.focusNext()); // Skips static_text(20) and disabled(30)
    try std.testing.expectEqual(@as(u64, 10), tree.focusNext()); // Wraps around cleanly
    try std.testing.expectEqual(@as(u64, 40), tree.focusPrev()); // Shift+Tab wraps backward

    mf_a11y_trigger_focused(&tree);
    try std.testing.expect(mf_a11y_consume_activation(&tree, 40));
    try std.testing.expect(!mf_a11y_consume_activation(&tree, 40)); // Consumed once

    try std.testing.expectEqual(@as(i32, 3), tree.hitTest(50, 120));
    try std.testing.expectEqual(@as(i32, -1), tree.hitTest(500, 500));
}

test "Regression: a11y skips id=0 nodes in focus traversal and zero-area nodes in hitTest" {
    var tree = Tree{};
    _ = tree.push(.{ .id = 0, .role = .button, .x = 0, .y = 0, .w = 0, .h = 0, .focusable = true });
    _ = tree.push(.{ .id = 99, .role = .button, .x = 10, .y = 10, .w = 50, .h = 20, .focusable = true });
    try std.testing.expectEqual(@as(u64, 99), tree.focusNext());
    try std.testing.expectEqual(@as(u64, 99), tree.focusPrev());
    try std.testing.expectEqual(@as(i32, -1), tree.hitTest(0, 0));
    try std.testing.expectEqual(@as(i32, 1), tree.hitTest(20, 20));
}

test "Regression: a11y NUL-termination, NaN hitTest, step accumulation & focus-change reset" {
    var tree = Tree{};
    var raw = Node{ .id = 7, .role = .slider, .x = 10, .y = 10, .w = 100, .h = 20, .focusable = true };
    @memset(&raw.label, 'A');
    @memset(&raw.value_text, 'B');
    @memset(&raw.help_text, 'C');
    const idx = tree.push(raw);
    try std.testing.expectEqual(@as(i32, 0), idx);
    try std.testing.expectEqual(@as(u8, 0), tree.nodes[0].label[127]);
    try std.testing.expectEqual(@as(u8, 0), tree.nodes[0].value_text[127]);
    try std.testing.expectEqual(@as(u8, 0), tree.nodes[0].help_text[127]);

    _ = tree.push(.{ .id = 8, .role = .button, .x = std.math.nan(f32), .y = 0, .w = 50, .h = 50, .focusable = true });
    try std.testing.expectEqual(@as(i32, -1), tree.hitTest(std.math.nan(f32), 15));
    try std.testing.expectEqual(@as(i32, 0), tree.hitTest(50, 15));

    // Rapid steps accumulate instead of overwriting, and focus change clears stale delta
    mf_a11y_set_focus(&tree, 7, true);
    mf_a11y_step_focused(&tree, 1);
    mf_a11y_step_focused(&tree, 2);
    try std.testing.expectEqual(@as(i32, 3), mf_a11y_consume_step(&tree, 7));

    mf_a11y_step_focused(&tree, 5);
    mf_a11y_set_focus(&tree, 8, true);
    try std.testing.expectEqual(@as(i32, 0), mf_a11y_consume_step(&tree, 8));
}
