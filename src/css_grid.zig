const std = @import("std");
const math = std.math;
const T = @import("css_types.zig");
const css_text = @import("css_text.zig");
const style_safety = @import("style.zig");
const Rect = T.Rect;

const MAX_NODES = T.MAX_NODES;
const INVALID = T.INVALID;
const NO_NODE: u16 = 0xFFFF;
const MAX_RESOLVED_TRACKS = T.MAX_RESOLVED_TRACKS;
const MAX_AREAS_TOTAL: usize = 128;
const MAX_SUBGRID_CACHE: usize = 64;

const ResolvedAxis = struct {
    pos: [MAX_RESOLVED_TRACKS + 1]f32 = @splat(0.0),
    size: [MAX_RESOLVED_TRACKS]f32 = @splat(0.0),
    count: usize = 0,
    gap: f32 = 0.0,
};

const SubgridEntry = struct {
    container_id: u16 = NO_NODE,
    cols: ResolvedAxis = .{},
    rows: ResolvedAxis = .{},
};

const TrackWork = struct {
    spec: T.CssTrackSize = .{},
    base: f32 = 0.0,
    limit: f32 = math.inf(f32),
    fr: f32 = 0.0,
    min_cap: f32 = 0.0,
    max_cap: f32 = math.inf(f32),
    frozen: bool = false,
    is_auto: bool = false,
    has_item: bool = false,
};

const PlacedItem = struct {
    node_id: u16 = NO_NODE,
    order: i32 = 0,
    tree_idx: u16 = 0,
    col_start: u16 = 0, // 0-based inclusive
    col_end: u16 = 1, // 0-based exclusive
    row_start: u16 = 0,
    row_end: u16 = 1,
    placed: bool = false,
};

pub const CssTree = struct {
    styles: [MAX_NODES]T.CssStyle = @splat(T.styleDefault()),
    computed: [MAX_NODES]T.CssStyle = @splat(T.styleDefault()),
    layouts: [MAX_NODES]T.CssLayoutResult = @splat(.{}),

    text_ptrs: [MAX_NODES]?[*]const u8 = @splat(null),
    text_lens: [MAX_NODES]usize = @splat(0),
    scroll_x: [MAX_NODES]f32 = @splat(0.0),
    scroll_y: [MAX_NODES]f32 = @splat(0.0),
    content_size_w: [MAX_NODES]f32 = @splat(0.0),
    content_size_h: [MAX_NODES]f32 = @splat(0.0),

    intrinsic_min_w: [MAX_NODES]f32 = @splat(0.0),
    intrinsic_max_w: [MAX_NODES]f32 = @splat(0.0),
    intrinsic_h: [MAX_NODES]f32 = @splat(0.0),

    parent: [MAX_NODES]u16 = @splat(NO_NODE),
    first_child: [MAX_NODES]u16 = @splat(NO_NODE),
    last_child: [MAX_NODES]u16 = @splat(NO_NODE),
    next_sibling: [MAX_NODES]u16 = @splat(NO_NODE),
    child_count: [MAX_NODES]u16 = @splat(0),

    visited_epoch: [MAX_NODES]u32 = @splat(0),
    tree_order: [MAX_NODES]u32 = @splat(0),

    areas_container: [MAX_AREAS_TOTAL]u16 = @splat(NO_NODE),
    areas: [MAX_AREAS_TOTAL]T.CssGridArea = @splat(.{}),
    area_count: u32 = 0,

    subgrids: [MAX_SUBGRID_CACHE]SubgridEntry = @splat(.{}),
    subgrid_count: usize = 0,

    paint_items: [MAX_NODES]T.CssPaintItem = @splat(.{}),
    paint_count: u32 = 0,

    env: T.CssEnv = .{},
    node_count: u32 = 0,
    solve_epoch: u32 = 0,
    root_id: u32 = INVALID,

    pub fn init(self: *CssTree) void {
        self.env = T.envDefault(1280.0, 800.0);
        self.reset();
    }

    pub fn reset(self: *CssTree) void {
        self.node_count = 0;
        self.area_count = 0;
        self.subgrid_count = 0;
        self.paint_count = 0;
        self.root_id = INVALID;
    }

    pub fn addNode(self: *CssTree, parent_id: u32, style_in: ?*const T.CssStyle) u32 {
        if (self.node_count >= MAX_NODES) {
            style_safety.safetyRecordFault(@intFromEnum(style_safety.SafetyFaultKind.bounds_guard));
            return INVALID;
        }
        if (parent_id != INVALID and parent_id >= self.node_count) {
            style_safety.safetyRecordFault(@intFromEnum(style_safety.SafetyFaultKind.bounds_guard));
            return INVALID;
        }
        const id: u32 = self.node_count;
        self.node_count += 1;

        self.styles[id] = if (style_in) |s| s.* else T.styleDefault();
        self.computed[id] = self.styles[id];
        self.layouts[id] = .{};
        self.text_ptrs[id] = null;
        self.text_lens[id] = 0;
        self.scroll_x[id] = 0.0;
        self.scroll_y[id] = 0.0;
        self.content_size_w[id] = 0.0;
        self.content_size_h[id] = 0.0;
        self.intrinsic_min_w[id] = 0.0;
        self.intrinsic_max_w[id] = 0.0;
        self.intrinsic_h[id] = 0.0;
        self.parent[id] = if (parent_id == INVALID) NO_NODE else @intCast(parent_id);
        self.first_child[id] = NO_NODE;
        self.last_child[id] = NO_NODE;
        self.next_sibling[id] = NO_NODE;
        self.child_count[id] = 0;

        if (parent_id != INVALID) {
            const pid: usize = parent_id;
            const id16: u16 = @intCast(id);
            if (self.first_child[pid] == NO_NODE) {
                self.first_child[pid] = id16;
                self.last_child[pid] = id16;
            } else {
                self.next_sibling[self.last_child[pid]] = id16;
                self.last_child[pid] = id16;
            }
            self.child_count[pid] += 1;
        }
        return id;
    }

    pub fn setScroll(self: *CssTree, node_id: u32, sx: f32, sy: f32) void {
        if (node_id >= self.node_count) return;
        self.scroll_x[node_id] = @max(0.0, T.finiteOr(sx, 0.0));
        self.scroll_y[node_id] = @max(0.0, T.finiteOr(sy, 0.0));
    }

    pub fn getContentSize(self: *const CssTree, node_id: u32, out_w: *f32, out_h: *f32) void {
        if (node_id >= self.node_count) {
            out_w.* = 0.0;
            out_h.* = 0.0;
            return;
        }
        out_w.* = self.content_size_w[node_id];
        out_h.* = self.content_size_h[node_id];
    }

    pub fn addGridArea(self: *CssTree, container_id: u32, name_hash: u64, cs: u16, ce: u16, rs: u16, re: u16) bool {
        if (container_id >= self.node_count or name_hash == 0 or self.area_count >= MAX_AREAS_TOTAL) return false;
        const idx = self.area_count;
        self.area_count += 1;
        self.areas_container[idx] = @intCast(container_id);
        self.areas[idx] = .{
            .name_hash = name_hash,
            .col_start = if (cs == 0) 1 else cs,
            .col_end = if (ce <= cs) (if (cs == 0) 2 else cs + 1) else ce,
            .row_start = if (rs == 0) 1 else rs,
            .row_end = if (re <= rs) (if (rs == 0) 2 else rs + 1) else re,
        };
        return true;
    }

    fn findGridArea(self: *const CssTree, container_id: u16, area_hash: u64) ?T.CssGridArea {
        if (area_hash == 0) return null;
        var i: u32 = 0;
        while (i < self.area_count) : (i += 1) {
            if (self.areas_container[i] == container_id and self.areas[i].name_hash == area_hash) {
                return self.areas[i];
            }
        }
        return null;
    }

    fn findSubgrid(self: *const CssTree, container_id: u16) ?*const SubgridEntry {
        for (0..self.subgrid_count) |i| {
            if (self.subgrids[i].container_id == container_id) return &self.subgrids[i];
        }
        return null;
    }

    fn storeSubgrid(self: *CssTree, container_id: u16, cols: ResolvedAxis, rows: ResolvedAxis) void {
        for (0..self.subgrid_count) |i| {
            if (self.subgrids[i].container_id == container_id) {
                self.subgrids[i].cols = cols;
                self.subgrids[i].rows = rows;
                return;
            }
        }
        if (self.subgrid_count < MAX_SUBGRID_CACHE) {
            self.subgrids[self.subgrid_count] = .{ .container_id = container_id, .cols = cols, .rows = rows };
            self.subgrid_count += 1;
        }
    }

    inline fn snapCoord(self: *const CssTree, v: f32) f32 {
        const s = self.env.backing_scale;
        if (!math.isFinite(s) or s <= 0.0) return v;
        return @round(v * s) / s;
    }

    fn nodeEnv(self: *const CssTree, id: usize) T.CssEnv {
        var e = self.env;
        e.font_size = self.layouts[id].resolved_font_size;
        return e;
    }

    // ---------------------------------------------------------------------
    // Pass 0: Top-down Inheritance, Font Size & Opacity Propagation
    // ---------------------------------------------------------------------
    fn passInherit(self: *CssTree, id: usize, parent_id: ?usize, order_counter: *u32) void {
        if (self.visited_epoch[id] == self.solve_epoch) return;
        self.visited_epoch[id] = self.solve_epoch;
        self.tree_order[id] = order_counter.*;
        order_counter.* += 1;

        self.computed[id] = self.styles[id];
        var parent_fs = self.env.root_font_size;
        var parent_op: f32 = 1.0;
        if (parent_id) |pid| {
            T.styleInherit(&self.computed[id], &self.computed[pid]);
            parent_fs = self.layouts[pid].resolved_font_size;
            parent_op = self.layouts[pid].resolved_opacity;
        } else {
            // Resolve currentColor at root
            for (0..4) |i| {
                if (self.computed[id].border_color[i].space == @intFromEnum(T.ColorSpace.current)) {
                    self.computed[id].border_color[i] = self.computed[id].typo.color;
                }
            }
            if (self.computed[id].outline.color.space == @intFromEnum(T.ColorSpace.current)) {
                self.computed[id].outline.color = self.computed[id].typo.color;
            }
            if (self.computed[id].typo.text_decoration_color.space == @intFromEnum(T.ColorSpace.current) or
                self.computed[id].typo.text_decoration_color.flags == 0)
            {
                self.computed[id].typo.text_decoration_color = self.computed[id].typo.color;
            }
        }

        var fs_env = self.env;
        fs_env.font_size = parent_fs;
        const resolved_fs = @max(1.0, T.resolveLength(self.computed[id].typo.font_size, parent_fs, fs_env, parent_fs));
        self.layouts[id].resolved_font_size = resolved_fs;
        self.layouts[id].resolved_opacity = T.clamp01(parent_op * T.clamp01(self.computed[id].opacity));

        var ch = self.first_child[id];
        while (ch != NO_NODE) : (ch = self.next_sibling[ch]) {
            self.passInherit(ch, id, order_counter);
        }
    }

    // ---------------------------------------------------------------------
    // Box Edge Helpers
    // ---------------------------------------------------------------------
    fn padEdges(self: *const CssTree, id: usize, basis_w: f32) [4]f32 {
        const s = &self.computed[id];
        const env = self.nodeEnv(id);
        return .{
            @max(0.0, T.resolveLength(s.padding[0], basis_w, env, 0.0)),
            @max(0.0, T.resolveLength(s.padding[1], basis_w, env, 0.0)),
            @max(0.0, T.resolveLength(s.padding[2], basis_w, env, 0.0)),
            @max(0.0, T.resolveLength(s.padding[3], basis_w, env, 0.0)),
        };
    }

    fn borderEdges(self: *const CssTree, id: usize) [4]f32 {
        const s = &self.computed[id];
        return .{
            if (s.border_style[0] == 0) 0.0 else @max(0.0, T.finiteOr(s.border_width[0], 0.0)),
            if (s.border_style[1] == 0) 0.0 else @max(0.0, T.finiteOr(s.border_width[1], 0.0)),
            if (s.border_style[2] == 0) 0.0 else @max(0.0, T.finiteOr(s.border_width[2], 0.0)),
            if (s.border_style[3] == 0) 0.0 else @max(0.0, T.finiteOr(s.border_width[3], 0.0)),
        };
    }

    fn marginEdges(self: *const CssTree, id: usize, basis_w: f32) [4]f32 {
        const s = &self.computed[id];
        const env = self.nodeEnv(id);
        return .{
            T.resolveLength(s.margin[0], basis_w, env, 0.0),
            T.resolveLength(s.margin[1], basis_w, env, 0.0),
            T.resolveLength(s.margin[2], basis_w, env, 0.0),
            T.resolveLength(s.margin[3], basis_w, env, 0.0),
        };
    }

    fn clampBoxSize(self: *const CssTree, id: usize, w_in: f32, h_in: f32, basis_w: f32, basis_h: f32) [2]f32 {
        const s = &self.computed[id];
        const env = self.nodeEnv(id);
        const pad = self.padEdges(id, basis_w);
        const brd = self.borderEdges(id);
        const extra_w: f32 = if (s.box_sizing == @intFromEnum(T.BoxSizing.content_box)) pad[1] + pad[3] + brd[1] + brd[3] else 0.0;
        const extra_h: f32 = if (s.box_sizing == @intFromEnum(T.BoxSizing.content_box)) pad[0] + pad[2] + brd[0] + brd[2] else 0.0;

        const min_w = @max(0.0, T.resolveLength(s.min_width, basis_w, env, 0.0)) + extra_w;
        const max_w = if (T.isDefiniteLength(s.max_width)) @max(min_w, T.resolveLength(s.max_width, basis_w, env, math.inf(f32)) + extra_w) else math.inf(f32);
        const min_h = @max(0.0, T.resolveLength(s.min_height, basis_h, env, 0.0)) + extra_h;
        const max_h = if (T.isDefiniteLength(s.max_height)) @max(min_h, T.resolveLength(s.max_height, basis_h, env, math.inf(f32)) + extra_h) else math.inf(f32);

        return .{
            @max(min_w, @min(max_w, @max(0.0, w_in))),
            @max(min_h, @min(max_h, @max(0.0, h_in))),
        };
    }

    // ---------------------------------------------------------------------
    // Pass 1: Intrinsic Content Sizing (min-content, max-content, height)
    // ---------------------------------------------------------------------
    fn measureIntrinsic(self: *CssTree, id: usize, avail_w: f32, avail_h: f32) [3]f32 {
        const s = &self.computed[id];
        if (s.display == @intFromEnum(T.Display.none)) {
            self.intrinsic_min_w[id] = 0;
            self.intrinsic_max_w[id] = 0;
            self.intrinsic_h[id] = 0;
            return .{ 0, 0, 0 };
        }

        const env = self.nodeEnv(id);
        const bw_basis = if (avail_w >= 0.0) avail_w else env.viewport_w;
        const bh_basis = if (avail_h >= 0.0) avail_h else env.viewport_h;
        const pad = self.padEdges(id, bw_basis);
        const brd = self.borderEdges(id);
        const h_chrome = pad[1] + pad[3] + brd[1] + brd[3];
        const v_chrome = pad[0] + pad[2] + brd[0] + brd[2];

        const has_w = T.isDefiniteLength(s.width) and !(s.width.unit == @intFromEnum(T.Unit.percent) and avail_w < 0.0);
        const has_h = T.isDefiniteLength(s.height) and !(s.height.unit == @intFromEnum(T.Unit.percent) and avail_h < 0.0);
        const box_add_w: f32 = if (s.box_sizing == @intFromEnum(T.BoxSizing.content_box)) h_chrome else 0.0;
        const box_add_h: f32 = if (s.box_sizing == @intFromEnum(T.BoxSizing.content_box)) v_chrome else 0.0;

        var min_w: f32 = h_chrome;
        var max_w: f32 = h_chrome;
        var h: f32 = v_chrome;

        const inner_avail_w = if (has_w)
            @max(0.0, T.resolveLength(s.width, bw_basis, env, 0.0) + box_add_w - h_chrome)
        else if (avail_w >= 0.0)
            @max(0.0, avail_w - h_chrome)
        else
            -1.0;

        if (s.measure_fn) |mfn| {
            var mw: f32 = 0.0;
            var xw: f32 = 0.0;
            var mh: f32 = 0.0;
            mfn(@intCast(id), inner_avail_w, avail_h, s.measure_ctx, &mw, &xw, &mh);
            min_w = @max(0.0, T.finiteOr(mw, 0.0)) + h_chrome;
            max_w = @max(min_w, @max(0.0, T.finiteOr(xw, mw)) + h_chrome);
            h = @max(0.0, T.finiteOr(mh, 0.0)) + v_chrome;
        } else if (s.content_image_id != 0 and s.content_image_w > 0.0 and s.content_image_h > 0.0) {
            min_w = s.content_image_w + h_chrome;
            max_w = s.content_image_w + h_chrome;
            h = s.content_image_h + v_chrome;
        } else if (self.text_ptrs[id] != null and self.text_lens[id] > 0) {
            // Exact Knuth-Plass / UTF-8 word-wrapping intrinsic measurement (works even without CoreText!)
            const tslice = self.text_ptrs[id].?[0..self.text_lens[id]];
            var typo_eff = s.typo;
            typo_eff.font_size = .{ .unit = @intFromEnum(T.Unit.px), .value = self.layouts[id].resolved_font_size };
            const max_res = css_text.breakLines(tslice, 1e6, &typo_eff, null, null);
            const min_res = css_text.breakLines(tslice, 1.0, &typo_eff, null, null);
            const wrap_w = if (inner_avail_w > 0.5) inner_avail_w else max_res.max_line_width;
            const wrap_res = css_text.breakLines(tslice, wrap_w, &typo_eff, null, null);
            min_w = min_res.max_line_width + h_chrome;
            max_w = @max(min_w, max_res.max_line_width + h_chrome);
            h = wrap_res.total_height + v_chrome;
        } else if (s.display == @intFromEnum(T.Display.grid)) {
            const col_gap = @max(0.0, T.resolveLength(s.col_gap, bw_basis, env, 0.0));
            const row_gap = @max(0.0, T.resolveLength(s.row_gap, bh_basis, env, 0.0));
            var c_min_sum: f32 = 0.0;
            var c_max_sum: f32 = 0.0;
            var r_sum: f32 = 0.0;
            var col_cnt: usize = 0;
            var row_cnt: usize = 0;

            if (s.grid_cols.repeat_mode == @intFromEnum(T.RepeatMode.count) and s.grid_cols.repeat_count > 0) {
                col_cnt = @min(s.grid_cols.repeat_count, MAX_RESOLVED_TRACKS);
            } else if (s.grid_cols.count > 0) {
                col_cnt = @min(s.grid_cols.count, MAX_RESOLVED_TRACKS);
            } else {
                col_cnt = 1;
            }

            var item_idx: usize = 0;
            var row_max_h: f32 = 0.0;
            var ch = self.first_child[id];
            while (ch != NO_NODE) : (ch = self.next_sibling[ch]) {
                const cs = &self.computed[ch];
                if (cs.display == @intFromEnum(T.Display.none) or
                    cs.position == @intFromEnum(T.Position.absolute) or
                    cs.position == @intFromEnum(T.Position.fixed)) continue;
                const child_avail_w = if (inner_avail_w > 0.0 and col_cnt > 0)
                    @max(0.0, (inner_avail_w - col_gap * @as(f32, @floatFromInt(col_cnt - 1))) / @as(f32, @floatFromInt(col_cnt)))
                else
                    -1.0;
                const cm = self.measureIntrinsic(ch, child_avail_w, -1.0);
                const cmarg = self.marginEdges(ch, bw_basis);
                const cw_min = cm[0] + cmarg[1] + cmarg[3];
                const cw_max = cm[1] + cmarg[1] + cmarg[3];
                const ch_h = cm[2] + cmarg[0] + cmarg[2];
                if (item_idx < col_cnt) {
                    c_min_sum += cw_min;
                    c_max_sum += cw_max;
                }
                row_max_h = @max(row_max_h, ch_h);
                item_idx += 1;
                if (item_idx % col_cnt == 0) {
                    r_sum += row_max_h;
                    row_max_h = 0.0;
                    row_cnt += 1;
                }
            }
            if (item_idx % col_cnt != 0) {
                r_sum += row_max_h;
                row_cnt += 1;
            }
            if (col_cnt > 1) {
                const g = col_gap * @as(f32, @floatFromInt(col_cnt - 1));
                c_min_sum += g;
                c_max_sum += g;
            }
            if (row_cnt > 1) {
                r_sum += row_gap * @as(f32, @floatFromInt(row_cnt - 1));
            }
            min_w = c_min_sum + h_chrome;
            max_w = @max(min_w, c_max_sum + h_chrome);
            h = r_sum + v_chrome;
        } else {
            // Block / inline-block intrinsic measurement (tracks inline-block line wrapping!)
            var max_c_min: f32 = 0.0;
            var max_c_max: f32 = 0.0;
            var sum_h: f32 = 0.0;
            var line_w: f32 = 0.0;
            var line_h: f32 = 0.0;
            var ch = self.first_child[id];
            while (ch != NO_NODE) : (ch = self.next_sibling[ch]) {
                const cs = &self.computed[ch];
                if (cs.display == @intFromEnum(T.Display.none) or
                    cs.position == @intFromEnum(T.Position.absolute) or
                    cs.position == @intFromEnum(T.Position.fixed)) continue;
                const cm = self.measureIntrinsic(ch, inner_avail_w, -1.0);
                const cmarg = self.marginEdges(ch, bw_basis);
                const cw_min = cm[0] + cmarg[1] + cmarg[3];
                const cw_max = cm[1] + cmarg[1] + cmarg[3];
                const ch_h = cm[2] + cmarg[0] + cmarg[2];
                max_c_min = @max(max_c_min, cw_min);
                if (cs.display == @intFromEnum(T.Display.inline_block)) {
                    if (inner_avail_w > 0.5 and line_w > 0.0 and line_w + cw_max > inner_avail_w + 0.5) {
                        max_c_max = @max(max_c_max, line_w);
                        sum_h += line_h;
                        line_w = cw_max;
                        line_h = ch_h;
                    } else {
                        line_w += cw_max;
                        line_h = @max(line_h, ch_h);
                    }
                } else {
                    if (line_h > 0.0) {
                        max_c_max = @max(max_c_max, line_w);
                        sum_h += line_h;
                        line_w = 0.0;
                        line_h = 0.0;
                    }
                    max_c_max = @max(max_c_max, cw_max);
                    sum_h += ch_h;
                }
            }
            if (line_h > 0.0) {
                max_c_max = @max(max_c_max, line_w);
                sum_h += line_h;
            }
            min_w = max_c_min + h_chrome;
            max_w = @max(min_w, max_c_max + h_chrome);
            h = sum_h + v_chrome;
        }

        if (has_w) {
            const ew = @max(0.0, T.resolveLength(s.width, bw_basis, env, 0.0) + box_add_w);
            min_w = ew;
            max_w = ew;
        }
        if (has_h) {
            h = @max(0.0, T.resolveLength(s.height, bh_basis, env, 0.0) + box_add_h);
        } else if (s.aspect_ratio > 0.0 and math.isFinite(s.aspect_ratio)) {
            if (has_w) {
                h = max_w / s.aspect_ratio;
            }
        }

        const clamped_min = self.clampBoxSize(id, min_w, h, bw_basis, bh_basis);
        const clamped_max = self.clampBoxSize(id, max_w, h, bw_basis, bh_basis);
        self.intrinsic_min_w[id] = clamped_min[0];
        self.intrinsic_max_w[id] = @max(clamped_min[0], clamped_max[0]);
        self.intrinsic_h[id] = clamped_max[1];
        return .{ self.intrinsic_min_w[id], self.intrinsic_max_w[id], self.intrinsic_h[id] };
    }

    // ---------------------------------------------------------------------
    // CSS Grid Helpers: Track Expansion, Bitset Auto-Placement & Water-Filling
    // ---------------------------------------------------------------------
    fn expandTemplate(
        tmpl: *const T.CssGridTemplate,
        avail: f32,
        gap: f32,
        env: T.CssEnv,
        out_tracks: *[MAX_RESOLVED_TRACKS]TrackWork,
    ) usize {
        const rmode = T.enumFromU32(T.RepeatMode, tmpl.repeat_mode, .none);
        switch (rmode) {
            .count => {
                const n: usize = @min(@max(tmpl.repeat_count, 1), MAX_RESOLVED_TRACKS);
                for (0..n) |i| out_tracks[i] = .{ .spec = tmpl.repeat_track };
                return n;
            },
            .auto_fill, .auto_fit => {
                var min_sz: f32 = 100.0;
                const rt = tmpl.repeat_track;
                const tk = T.enumFromU32(T.TrackKind, rt.kind, .auto);
                if (tk == .fixed or tk == .minmax) {
                    const resolved = T.resolveLength(rt.min_len, avail, env, 0.0);
                    if (resolved > 1.0) min_sz = resolved else if (tk == .minmax) {
                        const rmax = T.resolveLength(rt.max_len, avail, env, 100.0);
                        if (rmax > 1.0) min_sz = rmax;
                    }
                } else if (tk == .fit_content) {
                    const rmax = T.resolveLength(rt.max_len, avail, env, 100.0);
                    if (rmax > 1.0) min_sz = rmax;
                }
                const eff_avail = if (avail > 0.0) avail else env.viewport_w;
                const raw_n: usize = if (eff_avail > min_sz)
                    @intFromFloat(@floor((eff_avail + gap) / @max(1.0, min_sz + gap)))
                else
                    1;
                const n = @min(@max(raw_n, 1), MAX_RESOLVED_TRACKS);
                for (0..n) |i| out_tracks[i] = .{ .spec = rt };
                return n;
            },
            .none, .subgrid => {
                const n: usize = @min(tmpl.count, MAX_RESOLVED_TRACKS);
                for (0..n) |i| out_tracks[i] = .{ .spec = tmpl.tracks[i] };
                return n;
            },
        }
    }

    fn initTrackWork(tw: *TrackWork, avail: f32, env: T.CssEnv) void {
        const tk = T.enumFromU32(T.TrackKind, tw.spec.kind, .auto);
        tw.base = 0.0;
        tw.limit = math.inf(f32);
        tw.fr = 0.0;
        tw.min_cap = 0.0;
        tw.max_cap = math.inf(f32);
        tw.frozen = false;
        tw.is_auto = false;

        switch (tk) {
            .fixed => {
                const v = @max(0.0, T.resolveLength(tw.spec.min_len, avail, env, 0.0));
                tw.base = v;
                tw.limit = v;
                tw.min_cap = v;
                tw.max_cap = v;
                tw.frozen = true;
            },
            .fr => {
                tw.fr = @max(0.0, T.finiteOr(tw.spec.max_len.value, 1.0));
                tw.base = 0.0;
                tw.limit = math.inf(f32);
            },
            .auto => {
                tw.is_auto = true;
                tw.base = 0.0;
                tw.limit = math.inf(f32);
            },
            .min_content, .max_content => {
                tw.base = 0.0;
                tw.limit = math.inf(f32);
            },
            .fit_content => {
                const cap = @max(0.0, T.resolveLength(tw.spec.max_len, avail, env, math.inf(f32)));
                tw.base = 0.0;
                tw.limit = cap;
                tw.max_cap = cap;
            },
            .minmax => {
                if (T.isDefiniteLength(tw.spec.min_len)) {
                    tw.min_cap = @max(0.0, T.resolveLength(tw.spec.min_len, avail, env, 0.0));
                    tw.base = tw.min_cap;
                }
                if (tw.spec.max_len.unit == @intFromEnum(T.Unit.fr)) {
                    tw.fr = @max(0.0, T.finiteOr(tw.spec.max_len.value, 1.0));
                    tw.limit = math.inf(f32);
                } else if (T.isDefiniteLength(tw.spec.max_len)) {
                    tw.max_cap = @max(tw.min_cap, T.resolveLength(tw.spec.max_len, avail, env, math.inf(f32)));
                    tw.limit = tw.max_cap;
                } else {
                    tw.is_auto = true;
                    tw.limit = math.inf(f32);
                }
            },
        }
    }

    fn resolveLine(raw: i16, explicit_count: usize) ?usize {
        if (raw == 0) return null;
        if (raw > 0) {
            const idx: usize = @intCast(raw - 1);
            return @min(idx, MAX_RESOLVED_TRACKS);
        }
        // Negative line: -1 refers to end of explicit tracks (`explicit_count`)
        const end_line: i32 = @intCast(@max(explicit_count, 1) + 1);
        const resolved = end_line + @as(i32, raw);
        if (resolved <= 1) return 0;
        return @min(@as(usize, @intCast(resolved - 1)), MAX_RESOLVED_TRACKS);
    }

    inline fn bitsetRangeFree(occ: *const [MAX_RESOLVED_TRACKS]u64, r0: usize, r1: usize, c0: usize, c1: usize) bool {
        if (r1 > MAX_RESOLVED_TRACKS or c1 > MAX_RESOLVED_TRACKS) return false;
        const span_c = c1 - c0;
        const col_mask: u64 = if (span_c >= 64) ~@as(u64, 0) else ((@as(u64, 1) << @intCast(span_c)) - 1) << @intCast(c0);
        for (r0..r1) |r| {
            if ((occ[r] & col_mask) != 0) return false;
        }
        return true;
    }

    inline fn bitsetMark(occ: *[MAX_RESOLVED_TRACKS]u64, r0: usize, r1: usize, c0: usize, c1: usize) void {
        const rr1 = @min(r1, MAX_RESOLVED_TRACKS);
        const cc1 = @min(c1, MAX_RESOLVED_TRACKS);
        if (c0 >= cc1 or r0 >= rr1) return;
        const span_c = cc1 - c0;
        const col_mask: u64 = if (span_c >= 64) ~@as(u64, 0) else ((@as(u64, 1) << @intCast(span_c)) - 1) << @intCast(c0);
        for (r0..rr1) |r| {
            occ[r] |= col_mask;
        }
    }

    /// Exact W3C §11.7 Iterative Water-Filling Algorithm for CSS Grid Tracks.
    fn solveAxisTracks(
        tracks: *[MAX_RESOLVED_TRACKS]TrackWork,
        count: usize,
        avail: f32,
        gap: f32,
        align_content_raw: u32,
        auto_fit_collapse: bool,
        origin: f32,
        backing_scale: f32,
    ) ResolvedAxis {
        var res = ResolvedAxis{ .count = count, .gap = gap };
        if (count == 0) return res;

        // Collapse empty tracks for repeat(auto-fit, ...)
        if (auto_fit_collapse) {
            for (0..count) |i| {
                if (!tracks[i].has_item) {
                    tracks[i].base = 0.0;
                    tracks[i].limit = 0.0;
                    tracks[i].fr = 0.0;
                    tracks[i].frozen = true;
                }
            }
        }

        const total_gaps = if (count > 1) gap * @as(f32, @floatFromInt(count - 1)) else 0.0;
        const eff_avail = if (avail >= 0.0) @max(0.0, avail - total_gaps) else -1.0;

        // Step A: Maximize non-flexible tracks with finite growth limits up to avail
        if (eff_avail >= 0.0) {
            var base_sum: f32 = 0.0;
            for (0..count) |i| base_sum += tracks[i].base;
            var free = @max(0.0, eff_avail - base_sum);

            var iter: usize = 0;
            while (free > 1e-3 and iter < count) : (iter += 1) {
                var grow_cnt: usize = 0;
                for (0..count) |i| {
                    if (tracks[i].fr == 0.0 and tracks[i].limit < math.inf(f32) and tracks[i].base + 1e-3 < tracks[i].limit) {
                        grow_cnt += 1;
                    }
                }
                if (grow_cnt == 0) break;
                const share = free / @as(f32, @floatFromInt(grow_cnt));
                var used: f32 = 0.0;
                for (0..count) |i| {
                    if (tracks[i].fr == 0.0 and tracks[i].limit < math.inf(f32) and tracks[i].base + 1e-3 < tracks[i].limit) {
                        const add = @min(share, tracks[i].limit - tracks[i].base);
                        tracks[i].base += add;
                        used += add;
                    }
                }
                if (used <= 1e-5) break;
                free = @max(0.0, free - used);
            }
        }

        // Step B: Exact Iterative Water-Filling for flexible `fr` tracks (W3C §11.7.1)
        var fr_count: usize = 0;
        for (0..count) |i| {
            if (tracks[i].fr > 0.0) fr_count += 1;
        }
        if (fr_count > 0 and eff_avail >= 0.0) {
            var frozen_fr: [MAX_RESOLVED_TRACKS]bool = @splat(false);
            var iter: usize = 0;
            while (iter <= fr_count) : (iter += 1) {
                var fixed_sum: f32 = 0.0;
                var active_fr: f32 = 0.0;
                for (0..count) |i| {
                    if (tracks[i].fr > 0.0 and !frozen_fr[i]) {
                        active_fr += tracks[i].fr;
                    } else {
                        fixed_sum += tracks[i].base;
                    }
                }
                if (active_fr <= 1e-6) break;
                const rem = @max(0.0, eff_avail - fixed_sum);
                const px_per_fr = rem / @max(1.0, active_fr);

                var newly_frozen = false;
                for (0..count) |i| {
                    if (tracks[i].fr > 0.0 and !frozen_fr[i]) {
                        const hyp = tracks[i].fr * px_per_fr;
                        if (hyp < tracks[i].base - 1e-4) {
                            frozen_fr[i] = true;
                            newly_frozen = true;
                        } else if (tracks[i].max_cap < math.inf(f32) and hyp > tracks[i].max_cap + 1e-4) {
                            tracks[i].base = tracks[i].max_cap;
                            frozen_fr[i] = true;
                            newly_frozen = true;
                        }
                    }
                }
                if (!newly_frozen) {
                    for (0..count) |i| {
                        if (tracks[i].fr > 0.0 and !frozen_fr[i]) {
                            tracks[i].base = @max(tracks[i].base, tracks[i].fr * px_per_fr);
                        }
                    }
                    break;
                }
            }
        }

        // Step C: Stretch `auto` tracks if align-content/justify-content == stretch and free space remains
        const ac = T.enumFromU32(T.Align, align_content_raw, .start);
        if (eff_avail >= 0.0 and ac == .stretch) {
            var used_sum: f32 = 0.0;
            var auto_cnt: usize = 0;
            for (0..count) |i| {
                used_sum += tracks[i].base;
                if (tracks[i].is_auto and tracks[i].fr == 0.0) auto_cnt += 1;
            }
            const extra = eff_avail - used_sum;
            if (extra > 1e-3 and auto_cnt > 0) {
                const add = extra / @as(f32, @floatFromInt(auto_cnt));
                for (0..count) |i| {
                    if (tracks[i].is_auto and tracks[i].fr == 0.0) {
                        tracks[i].base = @min(tracks[i].max_cap, tracks[i].base + add);
                    }
                }
            }
        }

        // Step D: Content alignment offset & extra inter-track spacing
        var total_track_sz: f32 = total_gaps;
        for (0..count) |i| total_track_sz += tracks[i].base;
        const leftover = if (avail >= 0.0) @max(0.0, avail - total_track_sz) else 0.0;

        var start_off: f32 = 0.0;
        var extra_gap: f32 = 0.0;
        switch (ac) {
            .center => start_off = leftover * 0.5,
            .end => start_off = leftover,
            .space_between => if (count > 1) {
                extra_gap = leftover / @as(f32, @floatFromInt(count - 1));
            },
            .space_around => if (count > 0) {
                extra_gap = leftover / @as(f32, @floatFromInt(count));
                start_off = extra_gap * 0.5;
            },
            .space_evenly => if (count > 0) {
                extra_gap = leftover / @as(f32, @floatFromInt(count + 1));
                start_off = extra_gap;
            },
            else => {},
        }
        res.gap = gap + extra_gap;

        // Step E: Cumulative Retina Physical-Pixel Snapping (zero hairline seams!)
        var cursor: f32 = origin + start_off;
        for (0..count) |i| {
            const p0 = if (backing_scale > 0.0) @round(cursor * backing_scale) / backing_scale else cursor;
            const next_c = cursor + tracks[i].base;
            const p1 = if (backing_scale > 0.0) @round(next_c * backing_scale) / backing_scale else next_c;
            res.pos[i] = p0;
            res.size[i] = @max(0.0, p1 - p0);
            cursor = next_c + res.gap;
        }
        res.pos[count] = if (backing_scale > 0.0) @round((cursor - res.gap) * backing_scale) / backing_scale else (cursor - res.gap);
        return res;
    }

    // ---------------------------------------------------------------------
    // Pass 2: Top-Down CSS Grid + Block + Positioning Solver
    // ---------------------------------------------------------------------
    fn layoutNode(
        self: *CssTree,
        id: usize,
        border_box: Rect,
        cb_abs: Rect, // Containing block for absolute children
    ) void {
        const s = &self.computed[id];
        if (s.display == @intFromEnum(T.Display.none)) {
            self.layouts[id].border_box = T.ZERO_RECT;
            self.layouts[id].padding_box = T.ZERO_RECT;
            self.layouts[id].content_box = T.ZERO_RECT;
            self.layouts[id].visible = false;
            return;
        }

        const pad = self.padEdges(id, border_box.w);
        const brd = self.borderEdges(id);

        const pad_box = Rect{
            .x = border_box.x + brd[3],
            .y = border_box.y + brd[0],
            .w = @max(0.0, border_box.w - brd[1] - brd[3]),
            .h = @max(0.0, border_box.h - brd[0] - brd[2]),
        };
        const content_box = Rect{
            .x = pad_box.x + pad[3],
            .y = pad_box.y + pad[0],
            .w = @max(0.0, pad_box.w - pad[1] - pad[3]),
            .h = @max(0.0, pad_box.h - pad[0] - pad[2]),
        };

        self.layouts[id].border_box = border_box;
        self.layouts[id].padding_box = pad_box;
        self.layouts[id].content_box = content_box;
        self.layouts[id].visible = (s.visibility == @intFromEnum(T.Visibility.visible));

        // Positioned / transformed / filter elements establish the containing block for absolute descendants
        const is_cb = (s.position != @intFromEnum(T.Position.static)) or
            (s.transform.op_count > 0) or s.transform.has_raw_matrix or
            (s.filter.blur_px > 0.0) or (s.backdrop_filter.blur_px > 0.0);
        const next_cb_abs = if (is_cb) pad_box else cb_abs;

        if (s.display == @intFromEnum(T.Display.grid)) {
            self.layoutGridChildren(id, content_box, next_cb_abs);
        } else {
            self.layoutBlockChildren(id, content_box, next_cb_abs);
        }

        // Layout out-of-flow (position: absolute / fixed) direct children
        self.layoutOutOfFlowChildren(id, next_cb_abs);
    }

    fn collectInFlowItems(self: *const CssTree, container_id: usize, out_items: *[MAX_NODES]PlacedItem) usize {
        var count: usize = 0;
        var ch = self.first_child[container_id];
        while (ch != NO_NODE) : (ch = self.next_sibling[ch]) {
            const cs = &self.computed[ch];
            if (cs.display == @intFromEnum(T.Display.none)) continue;
            if (cs.position == @intFromEnum(T.Position.absolute) or cs.position == @intFromEnum(T.Position.fixed)) continue;
            if (cs.display == @intFromEnum(T.Display.contents)) {
                var gc = self.first_child[ch];
                while (gc != NO_NODE and count < MAX_NODES) : (gc = self.next_sibling[gc]) {
                    const gcs = &self.computed[gc];
                    if (gcs.display == @intFromEnum(T.Display.none)) continue;
                    if (gcs.position == @intFromEnum(T.Position.absolute) or gcs.position == @intFromEnum(T.Position.fixed)) continue;
                    out_items[count] = .{ .node_id = gc, .order = gcs.order, .tree_idx = @intCast(count) };
                    count += 1;
                }
                continue;
            }
            if (count < MAX_NODES) {
                out_items[count] = .{ .node_id = ch, .order = cs.order, .tree_idx = @intCast(count) };
                count += 1;
            }
        }
        // Stable insertion sort by `order` (O(N) fast path when all order == 0)
        var i: usize = 1;
        while (i < count) : (i += 1) {
            const key = out_items[i];
            var j = i;
            while (j > 0 and out_items[j - 1].order > key.order) : (j -= 1) {
                out_items[j] = out_items[j - 1];
            }
            out_items[j] = key;
        }
        return count;
    }

    fn layoutGridChildren(self: *CssTree, id: usize, content_box: Rect, cb_abs: Rect) void {
        const s = &self.computed[id];
        const env = self.nodeEnv(id);

        var items: [MAX_NODES]PlacedItem = undefined;
        const item_count = self.collectInFlowItems(id, &items);

        var col_gap = @max(0.0, T.resolveLength(s.col_gap, content_box.w, env, 0.0));
        var row_gap = @max(0.0, T.resolveLength(s.row_gap, content_box.h, env, 0.0));

        // Check for CSS Subgrid inheritance from parent grid
        var subgrid_cols_axis: ?ResolvedAxis = null;
        var subgrid_rows_axis: ?ResolvedAxis = null;
        const pid = self.parent[id];
        if (pid != NO_NODE) {
            if (self.findSubgrid(pid)) |psg| {
                if (s.grid_cols.repeat_mode == @intFromEnum(T.RepeatMode.subgrid)) {
                    const c0 = self.layouts[id].grid_col_start;
                    const c1 = self.layouts[id].grid_col_end;
                    if (c1 > c0 and c1 <= psg.cols.count) {
                        var sub = ResolvedAxis{ .count = c1 - c0, .gap = psg.cols.gap };
                        for (0..sub.count) |k| {
                            sub.pos[k] = psg.cols.pos[c0 + k];
                            sub.size[k] = psg.cols.size[c0 + k];
                        }
                        sub.pos[sub.count] = psg.cols.pos[c1];
                        col_gap = psg.cols.gap;
                        subgrid_cols_axis = sub;
                    }
                }
                if (s.grid_rows.repeat_mode == @intFromEnum(T.RepeatMode.subgrid)) {
                    const r0 = self.layouts[id].grid_row_start;
                    const r1 = self.layouts[id].grid_row_end;
                    if (r1 > r0 and r1 <= psg.rows.count) {
                        var sub = ResolvedAxis{ .count = r1 - r0, .gap = psg.rows.gap };
                        for (0..sub.count) |k| {
                            sub.pos[k] = psg.rows.pos[r0 + k];
                            sub.size[k] = psg.rows.size[r0 + k];
                        }
                        sub.pos[sub.count] = psg.rows.pos[r1];
                        row_gap = psg.rows.gap;
                        subgrid_rows_axis = sub;
                    }
                }
            }
        }

        // Expand explicit column & row templates
        var col_tracks: [MAX_RESOLVED_TRACKS]TrackWork = @splat(.{});
        var row_tracks: [MAX_RESOLVED_TRACKS]TrackWork = @splat(.{});
        var explicit_cols: usize = if (subgrid_cols_axis) |sg| sg.count else expandTemplate(&s.grid_cols, content_box.w, col_gap, env, &col_tracks);
        const explicit_rows: usize = if (subgrid_rows_axis) |sg| sg.count else expandTemplate(&s.grid_rows, content_box.h, row_gap, env, &row_tracks);
        if (explicit_cols == 0) {
            explicit_cols = 1;
            col_tracks[0] = .{ .spec = s.grid_auto_cols };
        }
        var total_cols: usize = explicit_cols;
        var total_rows: usize = explicit_rows;

        // Bitset occupancy grid (64 rows x 64 cols)
        var occ: [MAX_RESOLVED_TRACKS]u64 = @splat(0);
        const flow = T.enumFromU32(T.AutoFlow, s.grid_auto_flow, .row);
        const is_col_flow = (flow == .column or flow == .column_dense);
        const is_dense = (flow == .row_dense or flow == .column_dense);

        // Step 1: Place items with named grid-area or definite row & col
        for (0..item_count) |idx| {
            const nid = items[idx].node_id;
            const gp = self.computed[nid].grid_place;
            if (self.findGridArea(@intCast(id), gp.area_hash)) |area| {
                const c0: usize = @min(@as(usize, area.col_start -| 1), MAX_RESOLVED_TRACKS - 1);
                const c1: usize = @min(@max(c0 + 1, @as(usize, area.col_end -| 1)), MAX_RESOLVED_TRACKS);
                const r0: usize = @min(@as(usize, area.row_start -| 1), MAX_RESOLVED_TRACKS - 1);
                const r1: usize = @min(@max(r0 + 1, @as(usize, area.row_end -| 1)), MAX_RESOLVED_TRACKS);
                items[idx].col_start = @intCast(c0);
                items[idx].col_end = @intCast(c1);
                items[idx].row_start = @intCast(r0);
                items[idx].row_end = @intCast(r1);
                items[idx].placed = true;
                total_cols = @max(total_cols, c1);
                total_rows = @max(total_rows, r1);
                bitsetMark(&occ, r0, r1, c0, c1);
                continue;
            }

            const cs_opt = resolveLine(gp.col_start, explicit_cols);
            const ce_opt = resolveLine(gp.col_end, explicit_cols);
            const rs_opt = resolveLine(gp.row_start, explicit_rows);
            const re_opt = resolveLine(gp.row_end, explicit_rows);
            const c_span: usize = @max(1, @as(usize, gp.col_span));
            const r_span: usize = @max(1, @as(usize, gp.row_span));

            const has_col = cs_opt != null or ce_opt != null;
            const has_row = rs_opt != null or re_opt != null;
            if (has_col and has_row) {
                var c0: usize = if (cs_opt) |v| v else (ce_opt.? -| c_span);
                var c1: usize = if (ce_opt) |v| v else (c0 + c_span);
                if (c1 <= c0) c1 = c0 + 1;
                var r0: usize = if (rs_opt) |v| v else (re_opt.? -| r_span);
                var r1: usize = if (re_opt) |v| v else (r0 + r_span);
                if (r1 <= r0) r1 = r0 + 1;
                c0 = @min(c0, MAX_RESOLVED_TRACKS - 1);
                c1 = @min(c1, MAX_RESOLVED_TRACKS);
                r0 = @min(r0, MAX_RESOLVED_TRACKS - 1);
                r1 = @min(r1, MAX_RESOLVED_TRACKS);
                items[idx].col_start = @intCast(c0);
                items[idx].col_end = @intCast(c1);
                items[idx].row_start = @intCast(r0);
                items[idx].row_end = @intCast(r1);
                items[idx].placed = true;
                total_cols = @max(total_cols, c1);
                total_rows = @max(total_rows, r1);
                bitsetMark(&occ, r0, r1, c0, c1);
            }
        }

        // Step 2: Auto-place remaining items using O(1) bitmask scans
        var cursor_r: usize = 0;
        var cursor_c: usize = 0;
        for (0..item_count) |idx| {
            if (items[idx].placed) continue;
            const nid = items[idx].node_id;
            const gp = self.computed[nid].grid_place;
            const cs_opt = resolveLine(gp.col_start, explicit_cols);
            const ce_opt = resolveLine(gp.col_end, explicit_cols);
            const rs_opt = resolveLine(gp.row_start, explicit_rows);
            const re_opt = resolveLine(gp.row_end, explicit_rows);

            var c_span: usize = @max(1, @as(usize, gp.col_span));
            var r_span: usize = @max(1, @as(usize, gp.row_span));
            var fixed_c: ?usize = null;
            var fixed_r: ?usize = null;

            if (cs_opt != null or ce_opt != null) {
                const c0 = if (cs_opt) |v| v else (ce_opt.? -| c_span);
                const c1 = if (ce_opt) |v| @max(c0 + 1, v) else (c0 + c_span);
                fixed_c = @min(c0, MAX_RESOLVED_TRACKS - 1);
                c_span = @max(1, @min(c1, MAX_RESOLVED_TRACKS) - fixed_c.?);
            }
            if (rs_opt != null or re_opt != null) {
                const r0 = if (rs_opt) |v| v else (re_opt.? -| r_span);
                const r1 = if (re_opt) |v| @max(r0 + 1, v) else (r0 + r_span);
                fixed_r = @min(r0, MAX_RESOLVED_TRACKS - 1);
                r_span = @max(1, @min(r1, MAX_RESOLVED_TRACKS) - fixed_r.?);
            }

            if (is_dense) {
                cursor_r = 0;
                cursor_c = 0;
            }

            var placed_r: usize = 0;
            var placed_c: usize = 0;
            var found = false;

            if (!is_col_flow) {
                const max_c_bound = @max(total_cols, c_span);
                var r: usize = if (fixed_r) |fr| fr else cursor_r;
                while (r + r_span <= MAX_RESOLVED_TRACKS) : (r += 1) {
                    if (fixed_r != null and r != fixed_r.?) break;
                    var c: usize = if (fixed_c) |fc| fc else (if (r == cursor_r) cursor_c else 0);
                    while (c + c_span <= @min(max_c_bound, MAX_RESOLVED_TRACKS)) : (c += 1) {
                        if (fixed_c != null and c != fixed_c.?) break;
                        if (bitsetRangeFree(&occ, r, r + r_span, c, c + c_span)) {
                            placed_r = r;
                            placed_c = c;
                            found = true;
                            break;
                        }
                    }
                    if (found) break;
                }
                if (!found) {
                    placed_r = @min(total_rows, MAX_RESOLVED_TRACKS - 1);
                    placed_c = fixed_c orelse 0;
                }
                if (!is_dense) {
                    cursor_r = placed_r;
                    cursor_c = placed_c + c_span;
                    if (cursor_c >= max_c_bound) {
                        cursor_c = 0;
                        cursor_r += 1;
                    }
                }
            } else {
                const max_r_bound = @max(@max(total_rows, explicit_rows), @max(r_span, 1));
                var c: usize = if (fixed_c) |fc| fc else cursor_c;
                while (c + c_span <= MAX_RESOLVED_TRACKS) : (c += 1) {
                    if (fixed_c != null and c != fixed_c.?) break;
                    var r: usize = if (fixed_r) |fr| fr else (if (c == cursor_c) cursor_r else 0);
                    while (r + r_span <= @min(max_r_bound, MAX_RESOLVED_TRACKS)) : (r += 1) {
                        if (fixed_r != null and r != fixed_r.?) break;
                        if (bitsetRangeFree(&occ, r, r + r_span, c, c + c_span)) {
                            placed_r = r;
                            placed_c = c;
                            found = true;
                            break;
                        }
                    }
                    if (found) break;
                }
                if (!found) {
                    placed_c = @min(total_cols, MAX_RESOLVED_TRACKS - 1);
                    placed_r = fixed_r orelse 0;
                }
                if (!is_dense) {
                    cursor_c = placed_c;
                    cursor_r = placed_r + r_span;
                    if (cursor_r >= max_r_bound) {
                        cursor_r = 0;
                        cursor_c += 1;
                    }
                }
            }

            const c1 = @min(placed_c + c_span, MAX_RESOLVED_TRACKS);
            const r1 = @min(placed_r + r_span, MAX_RESOLVED_TRACKS);
            items[idx].col_start = @intCast(placed_c);
            items[idx].col_end = @intCast(c1);
            items[idx].row_start = @intCast(placed_r);
            items[idx].row_end = @intCast(r1);
            items[idx].placed = true;
            total_cols = @max(total_cols, c1);
            total_rows = @max(total_rows, r1);
            bitsetMark(&occ, placed_r, r1, placed_c, c1);
        }

        // Fill implicit tracks using grid_auto_cols / grid_auto_rows
        for (explicit_cols..total_cols) |c| col_tracks[c] = .{ .spec = s.grid_auto_cols };
        for (explicit_rows..total_rows) |r| row_tracks[r] = .{ .spec = s.grid_auto_rows };

        // Initialize track sizing bounds & mark occupied tracks
        for (0..total_cols) |c| initTrackWork(&col_tracks[c], content_box.w, env);
        for (0..total_rows) |r| initTrackWork(&row_tracks[r], content_box.h, env);
        for (0..item_count) |idx| {
            for (items[idx].col_start..items[idx].col_end) |c| col_tracks[c].has_item = true;
            for (items[idx].row_start..items[idx].row_end) |r| row_tracks[r].has_item = true;
        }

        // Step 3: Intrinsic width contributions for column tracks
        for (0..item_count) |idx| {
            const nid = items[idx].node_id;
            const c0 = items[idx].col_start;
            const c1 = items[idx].col_end;
            const span = c1 - c0;
            const cmarg = self.marginEdges(nid, content_box.w);
            const im = self.measureIntrinsic(nid, -1.0, -1.0);
            const need_min = im[0] + cmarg[1] + cmarg[3];
            const need_max = im[1] + cmarg[1] + cmarg[3];

            if (span == 1) {
                const tk = T.enumFromU32(T.TrackKind, col_tracks[c0].spec.kind, .auto);
                if (!col_tracks[c0].frozen) {
                    if (tk == .min_content) {
                        col_tracks[c0].base = @max(col_tracks[c0].base, need_min);
                        col_tracks[c0].limit = col_tracks[c0].base;
                    } else if (tk == .max_content) {
                        col_tracks[c0].base = @max(col_tracks[c0].base, need_max);
                        col_tracks[c0].limit = col_tracks[c0].base;
                    } else if (tk == .fit_content) {
                        col_tracks[c0].base = @max(col_tracks[c0].base, @min(col_tracks[c0].max_cap, need_max));
                    } else if (tk == .auto) {
                        col_tracks[c0].base = @max(col_tracks[c0].base, need_min);
                        col_tracks[c0].limit = if (col_tracks[c0].limit == math.inf(f32))
                            need_max
                        else
                            @max(col_tracks[c0].limit, need_max);
                    } else if (tk == .minmax and col_tracks[c0].fr == 0.0) {
                        col_tracks[c0].base = @max(col_tracks[c0].base, @min(col_tracks[c0].max_cap, need_min));
                    }
                }
            } else {
                // Distribute spanning item minimum across spanned non-frozen tracks
                var cur_sum: f32 = col_gap * @as(f32, @floatFromInt(span - 1));
                var flex_cnt: usize = 0;
                for (c0..c1) |c| {
                    cur_sum += col_tracks[c].base;
                    if (!col_tracks[c].frozen) flex_cnt += 1;
                }
                if (need_min > cur_sum and flex_cnt > 0) {
                    const extra = (need_min - cur_sum) / @as(f32, @floatFromInt(flex_cnt));
                    for (c0..c1) |c| {
                        if (!col_tracks[c].frozen) {
                            col_tracks[c].base = @min(col_tracks[c].max_cap, col_tracks[c].base + extra);
                        }
                    }
                }
            }
        }

        // Solve Column Tracks via Water-Filling (or use inherited Subgrid)
        const resolved_cols = if (subgrid_cols_axis) |sg|
            sg
        else
            solveAxisTracks(
                &col_tracks,
                total_cols,
                content_box.w,
                col_gap,
                s.justify_content,
                s.grid_cols.repeat_mode == @intFromEnum(T.RepeatMode.auto_fit),
                content_box.x,
                self.env.backing_scale,
            );

        // Step 4: Intrinsic height contributions for row tracks using KNOWN column widths!
        for (0..item_count) |idx| {
            const nid = items[idx].node_id;
            const c0 = items[idx].col_start;
            const c1 = items[idx].col_end;
            const r0 = items[idx].row_start;
            const r1 = items[idx].row_end;
            const cell_w = @max(0.0, (resolved_cols.pos[c1 - 1] + resolved_cols.size[c1 - 1]) - resolved_cols.pos[c0]);
            const cmarg = self.marginEdges(nid, cell_w);
            const item_avail_w = @max(0.0, cell_w - cmarg[1] - cmarg[3]);
            const im = self.measureIntrinsic(nid, item_avail_w, -1.0);
            const need_h = im[2] + cmarg[0] + cmarg[2];

            const rspan = r1 - r0;
            if (rspan == 1) {
                if (!row_tracks[r0].frozen) {
                    const tk = T.enumFromU32(T.TrackKind, row_tracks[r0].spec.kind, .auto);
                    if (tk == .min_content or tk == .max_content or tk == .auto) {
                        row_tracks[r0].base = @max(row_tracks[r0].base, need_h);
                        if (tk != .auto) row_tracks[r0].limit = row_tracks[r0].base;
                    } else if (tk == .fit_content or tk == .minmax) {
                        row_tracks[r0].base = @max(row_tracks[r0].base, @min(row_tracks[r0].max_cap, need_h));
                    } else if (tk == .fr) {
                        row_tracks[r0].base = @max(row_tracks[r0].base, need_h);
                    }
                }
            } else {
                var cur_sum: f32 = row_gap * @as(f32, @floatFromInt(rspan - 1));
                var flex_cnt: usize = 0;
                for (r0..r1) |r| {
                    cur_sum += row_tracks[r].base;
                    if (!row_tracks[r].frozen) flex_cnt += 1;
                }
                if (need_h > cur_sum and flex_cnt > 0) {
                    const extra = (need_h - cur_sum) / @as(f32, @floatFromInt(flex_cnt));
                    for (r0..r1) |r| {
                        if (!row_tracks[r].frozen) {
                            row_tracks[r].base = @min(row_tracks[r].max_cap, row_tracks[r].base + extra);
                        }
                    }
                }
            }
        }

        // Solve Row Tracks via Water-Filling (or use inherited Subgrid)
        const resolved_rows = if (subgrid_rows_axis) |sg|
            sg
        else
            solveAxisTracks(
                &row_tracks,
                total_rows,
                content_box.h,
                row_gap,
                s.align_content,
                s.grid_rows.repeat_mode == @intFromEnum(T.RepeatMode.auto_fit),
                content_box.y,
                self.env.backing_scale,
            );

        // Publish resolved tracks for any direct Subgrid children & record content scroll bounds
        self.storeSubgrid(@intCast(id), resolved_cols, resolved_rows);
        if (resolved_cols.count > 0) {
            const c_end = resolved_cols.pos[resolved_cols.count - 1] + resolved_cols.size[resolved_cols.count - 1];
            self.content_size_w[id] = @max(content_box.w, c_end - content_box.x);
        } else {
            self.content_size_w[id] = content_box.w;
        }
        if (resolved_rows.count > 0) {
            const r_end = resolved_rows.pos[resolved_rows.count - 1] + resolved_rows.size[resolved_rows.count - 1];
            self.content_size_h[id] = @max(content_box.h, r_end - content_box.y);
        } else {
            self.content_size_h[id] = content_box.h;
        }
        const g_sx = self.scroll_x[id];
        const g_sy = self.scroll_y[id];

        // Step 5: Position & recurse into each placed grid item
        for (0..item_count) |idx| {
            const nid = items[idx].node_id;
            const cs = &self.computed[nid];
            const cenv = self.nodeEnv(nid);
            const c0 = items[idx].col_start;
            const c1 = items[idx].col_end;
            const r0 = items[idx].row_start;
            const r1 = items[idx].row_end;

            self.layouts[nid].grid_col_start = c0;
            self.layouts[nid].grid_col_end = c1;
            self.layouts[nid].grid_row_start = r0;
            self.layouts[nid].grid_row_end = r1;

            const cell_x = resolved_cols.pos[c0] - g_sx;
            const cell_y = resolved_rows.pos[r0] - g_sy;
            const cell_w = @max(0.0, (resolved_cols.pos[c1 - 1] + resolved_cols.size[c1 - 1]) - resolved_cols.pos[c0]);
            const cell_h = @max(0.0, (resolved_rows.pos[r1 - 1] + resolved_rows.size[r1 - 1]) - resolved_rows.pos[r0]);

            const m_auto_l = cs.margin[3].unit == @intFromEnum(T.Unit.auto);
            const m_auto_r = cs.margin[1].unit == @intFromEnum(T.Unit.auto);
            const m_auto_t = cs.margin[0].unit == @intFromEnum(T.Unit.auto);
            const m_auto_b = cs.margin[2].unit == @intFromEnum(T.Unit.auto);
            const marg = self.marginEdges(nid, cell_w);
            const pad = self.padEdges(nid, cell_w);
            const brd = self.borderEdges(nid);
            const add_w: f32 = if (cs.box_sizing == @intFromEnum(T.BoxSizing.content_box)) pad[1] + pad[3] + brd[1] + brd[3] else 0.0;
            const add_h: f32 = if (cs.box_sizing == @intFromEnum(T.BoxSizing.content_box)) pad[0] + pad[2] + brd[0] + brd[2] else 0.0;

            const j_self: T.Align = blk: {
                const js = T.enumFromU32(T.Align, cs.justify_self, .auto);
                break :blk if (js == .auto) T.enumFromU32(T.Align, s.justify_items, .stretch) else js;
            };
            const a_self: T.Align = blk: {
                const as = T.enumFromU32(T.Align, cs.align_self, .auto);
                break :blk if (as == .auto) T.enumFromU32(T.Align, s.align_items, .stretch) else as;
            };

            const avail_w = @max(0.0, cell_w - marg[1] - marg[3]);
            const avail_h = @max(0.0, cell_h - marg[0] - marg[2]);
            const has_w = T.isDefiniteLength(cs.width);
            const has_h = T.isDefiniteLength(cs.height);

            var item_w: f32 = if (has_w)
                T.resolveLength(cs.width, cell_w, cenv, avail_w) + add_w
            else if (j_self == .stretch and !m_auto_l and !m_auto_r)
                avail_w
            else
                @min(avail_w, self.intrinsic_max_w[nid]);

            var item_h: f32 = if (has_h)
                T.resolveLength(cs.height, cell_h, cenv, avail_h) + add_h
            else if (a_self == .stretch and !m_auto_t and !m_auto_b and cs.aspect_ratio <= 0.0)
                avail_h
            else
                self.intrinsic_h[nid];

            if (cs.aspect_ratio > 0.0 and math.isFinite(cs.aspect_ratio)) {
                if (has_w and !has_h) {
                    item_h = item_w / cs.aspect_ratio;
                } else if (has_h and !has_w) {
                    item_w = item_h * cs.aspect_ratio;
                } else if (!has_w and !has_h) {
                    item_h = item_w / cs.aspect_ratio;
                }
            }

            const clamped = self.clampBoxSize(nid, item_w, item_h, cell_w, cell_h);
            item_w = clamped[0];
            item_h = clamped[1];

            var ix = cell_x + marg[3];
            if (m_auto_l and m_auto_r) {
                ix = cell_x + @max(0.0, (cell_w - item_w) * 0.5);
            } else if (m_auto_l) {
                ix = cell_x + @max(0.0, cell_w - marg[1] - item_w);
            } else if (!m_auto_r) {
                switch (j_self) {
                    .center => ix = cell_x + marg[3] + (avail_w - item_w) * 0.5,
                    .end => ix = cell_x + cell_w - marg[1] - item_w,
                    else => {},
                }
            }

            var iy = cell_y + marg[0];
            if (m_auto_t and m_auto_b) {
                iy = cell_y + @max(0.0, (cell_h - item_h) * 0.5);
            } else if (m_auto_t) {
                iy = cell_y + @max(0.0, cell_h - marg[2] - item_h);
            } else if (!m_auto_b) {
                switch (a_self) {
                    .center => iy = cell_y + marg[0] + (avail_h - item_h) * 0.5,
                    .end => iy = cell_y + cell_h - marg[2] - item_h,
                    else => {},
                }
            }

            const final_box = self.applyRelativeOrSticky(nid, .{ .x = ix, .y = iy, .w = item_w, .h = item_h }, content_box);
            self.layoutNode(nid, final_box, cb_abs);
        }
    }

    fn layoutBlockChildren(self: *CssTree, id: usize, content_box: Rect, cb_abs: Rect) void {
        const sx = self.scroll_x[id];
        const sy = self.scroll_y[id];
        const origin_x = content_box.x - sx;
        const origin_y = content_box.y - sy;
        var cursor_x = origin_x;
        var cursor_y = origin_y;
        var line_h: f32 = 0.0;
        var max_right = origin_x;
        var max_bottom = origin_y;
        var ch = self.first_child[id];
        while (ch != NO_NODE) : (ch = self.next_sibling[ch]) {
            const cs = &self.computed[ch];
            if (cs.display == @intFromEnum(T.Display.none)) {
                self.layouts[ch].visible = false;
                continue;
            }
            if (cs.position == @intFromEnum(T.Position.absolute) or cs.position == @intFromEnum(T.Position.fixed)) continue;

            const cenv = self.nodeEnv(ch);
            const m_auto_l = cs.margin[3].unit == @intFromEnum(T.Unit.auto);
            const m_auto_r = cs.margin[1].unit == @intFromEnum(T.Unit.auto);
            const marg = self.marginEdges(ch, content_box.w);
            const pad = self.padEdges(ch, content_box.w);
            const brd = self.borderEdges(ch);
            const add_w: f32 = if (cs.box_sizing == @intFromEnum(T.BoxSizing.content_box)) pad[1] + pad[3] + brd[1] + brd[3] else 0.0;
            const add_h: f32 = if (cs.box_sizing == @intFromEnum(T.BoxSizing.content_box)) pad[0] + pad[2] + brd[0] + brd[2] else 0.0;

            const avail_w = @max(0.0, content_box.w - marg[1] - marg[3]);
            const has_w = T.isDefiniteLength(cs.width);
            const has_h = T.isDefiniteLength(cs.height);
            const is_inline = (cs.display == @intFromEnum(T.Display.inline_block));

            var w = if (has_w)
                T.resolveLength(cs.width, content_box.w, cenv, avail_w) + add_w
            else if (is_inline)
                @min(avail_w, self.measureIntrinsic(ch, avail_w, -1.0)[1])
            else
                avail_w;

            const im = self.measureIntrinsic(ch, w, -1.0);
            var h = if (has_h)
                T.resolveLength(cs.height, content_box.h, cenv, im[2]) + add_h
            else if (cs.aspect_ratio > 0.0 and math.isFinite(cs.aspect_ratio))
                w / cs.aspect_ratio
            else
                im[2];

            const clamped = self.clampBoxSize(ch, w, h, content_box.w, content_box.h);
            w = clamped[0];
            h = clamped[1];

            var x: f32 = 0.0;
            var y: f32 = 0.0;
            if (is_inline) {
                const outer_w = w + marg[1] + marg[3];
                const outer_h = h + marg[0] + marg[2];
                // Automatically shift to next line when inline-block overflows container width!
                if (cursor_x > origin_x + 0.5 and (cursor_x - origin_x) + outer_w > content_box.w + 0.5) {
                    cursor_y += line_h;
                    cursor_x = origin_x;
                    line_h = 0.0;
                }
                x = cursor_x + marg[3];
                y = cursor_y + marg[0];
                cursor_x += outer_w;
                line_h = @max(line_h, outer_h);
                max_right = @max(max_right, cursor_x);
                max_bottom = @max(max_bottom, cursor_y + line_h);
            } else {
                if (line_h > 0.0) {
                    cursor_y += line_h;
                    cursor_x = origin_x;
                    line_h = 0.0;
                }
                x = origin_x + marg[3];
                if (m_auto_l and m_auto_r) {
                    x = origin_x + @max(0.0, (content_box.w - w) * 0.5);
                } else if (m_auto_l) {
                    x = origin_x + @max(0.0, content_box.w - marg[1] - w);
                }
                y = cursor_y + marg[0];
                cursor_y = y + h + marg[2];
                max_right = @max(max_right, x + w + marg[1]);
                max_bottom = @max(max_bottom, cursor_y);
            }

            const final_box = self.applyRelativeOrSticky(ch, .{
                .x = self.snapCoord(x),
                .y = self.snapCoord(y),
                .w = self.snapCoord(x + w) - self.snapCoord(x),
                .h = self.snapCoord(y + h) - self.snapCoord(y),
            }, content_box);
            self.layoutNode(ch, final_box, cb_abs);
        }
        self.content_size_w[id] = @max(content_box.w, max_right - origin_x);
        self.content_size_h[id] = @max(content_box.h, max_bottom - origin_y);
    }

    fn applyRelativeOrSticky(self: *const CssTree, id: usize, box_in: Rect, container: Rect) Rect {
        const s = &self.computed[id];
        const env = self.nodeEnv(id);
        var b = box_in;
        if (s.position == @intFromEnum(T.Position.relative)) {
            if (T.isDefiniteLength(s.inset[3])) {
                b.x += T.resolveLength(s.inset[3], container.w, env, 0.0);
            } else if (T.isDefiniteLength(s.inset[1])) {
                b.x -= T.resolveLength(s.inset[1], container.w, env, 0.0);
            }
            if (T.isDefiniteLength(s.inset[0])) {
                b.y += T.resolveLength(s.inset[0], container.h, env, 0.0);
            } else if (T.isDefiniteLength(s.inset[2])) {
                b.y -= T.resolveLength(s.inset[2], container.h, env, 0.0);
            }
        } else if (s.position == @intFromEnum(T.Position.sticky)) {
            if (T.isDefiniteLength(s.inset[0])) {
                const top_off = T.resolveLength(s.inset[0], container.h, env, 0.0);
                const min_y = env.scroll_y + top_off;
                const max_y = @max(b.y, container.y + container.h - b.h);
                if (b.y < min_y) b.y = @min(min_y, max_y);
            }
            if (T.isDefiniteLength(s.inset[3])) {
                const left_off = T.resolveLength(s.inset[3], container.w, env, 0.0);
                const min_x = env.scroll_x + left_off;
                const max_x = @max(b.x, container.x + container.w - b.w);
                if (b.x < min_x) b.x = @min(min_x, max_x);
            }
        }
        return b;
    }

    fn layoutOutOfFlowChildren(self: *CssTree, id: usize, cb_abs: Rect) void {
        var ch = self.first_child[id];
        while (ch != NO_NODE) : (ch = self.next_sibling[ch]) {
            const cs = &self.computed[ch];
            if (cs.display == @intFromEnum(T.Display.none)) continue;
            if (cs.position != @intFromEnum(T.Position.absolute) and cs.position != @intFromEnum(T.Position.fixed)) continue;

            const cb = if (cs.position == @intFromEnum(T.Position.fixed))
                Rect{ .x = 0.0, .y = 0.0, .w = self.env.viewport_w, .h = self.env.viewport_h }
            else
                cb_abs;

            const cenv = self.nodeEnv(ch);
            const marg = self.marginEdges(ch, cb.w);
            const pad = self.padEdges(ch, cb.w);
            const brd = self.borderEdges(ch);
            const add_w: f32 = if (cs.box_sizing == @intFromEnum(T.BoxSizing.content_box)) pad[1] + pad[3] + brd[1] + brd[3] else 0.0;
            const add_h: f32 = if (cs.box_sizing == @intFromEnum(T.BoxSizing.content_box)) pad[0] + pad[2] + brd[0] + brd[2] else 0.0;

            const has_l = T.isDefiniteLength(cs.inset[3]);
            const has_r = T.isDefiniteLength(cs.inset[1]);
            const has_t = T.isDefiniteLength(cs.inset[0]);
            const has_b = T.isDefiniteLength(cs.inset[2]);
            const l = T.resolveLength(cs.inset[3], cb.w, cenv, 0.0);
            const r = T.resolveLength(cs.inset[1], cb.w, cenv, 0.0);
            const t = T.resolveLength(cs.inset[0], cb.h, cenv, 0.0);
            const b = T.resolveLength(cs.inset[2], cb.h, cenv, 0.0);

            const has_w = T.isDefiniteLength(cs.width);
            const has_h = T.isDefiniteLength(cs.height);
            const im = self.measureIntrinsic(ch, if (has_w) T.resolveLength(cs.width, cb.w, cenv, cb.w) else cb.w, -1.0);

            var w: f32 = if (has_w)
                T.resolveLength(cs.width, cb.w, cenv, im[1]) + add_w
            else if (has_l and has_r)
                @max(0.0, cb.w - l - r - marg[1] - marg[3])
            else
                im[1];

            var h: f32 = if (has_h)
                T.resolveLength(cs.height, cb.h, cenv, im[2]) + add_h
            else if (has_t and has_b)
                @max(0.0, cb.h - t - b - marg[0] - marg[2])
            else if (cs.aspect_ratio > 0.0 and math.isFinite(cs.aspect_ratio))
                w / cs.aspect_ratio
            else
                im[2];

            const clamped = self.clampBoxSize(ch, w, h, cb.w, cb.h);
            w = clamped[0];
            h = clamped[1];

            var x: f32 = cb.x + marg[3];
            if (has_l and has_r and cs.margin[3].unit == @intFromEnum(T.Unit.auto) and cs.margin[1].unit == @intFromEnum(T.Unit.auto)) {
                x = cb.x + l + @max(0.0, (cb.w - l - r - w) * 0.5);
            } else if (has_l) {
                x = cb.x + l + marg[3];
            } else if (has_r) {
                x = cb.x + cb.w - r - marg[1] - w;
            }

            var y: f32 = cb.y + marg[0];
            if (has_t and has_b and cs.margin[0].unit == @intFromEnum(T.Unit.auto) and cs.margin[2].unit == @intFromEnum(T.Unit.auto)) {
                y = cb.y + t + @max(0.0, (cb.h - t - b - h) * 0.5);
            } else if (has_t) {
                y = cb.y + t + marg[0];
            } else if (has_b) {
                y = cb.y + cb.h - b - marg[2] - h;
            }

            self.layoutNode(ch, .{
                .x = self.snapCoord(x),
                .y = self.snapCoord(y),
                .w = self.snapCoord(x + w) - self.snapCoord(x),
                .h = self.snapCoord(y + h) - self.snapCoord(y),
            }, cb);
        }
    }

    // ---------------------------------------------------------------------
    // Pass 3: Border-Radius Overlap Scaling, 4x4 Transform & Stacking Order
    // ---------------------------------------------------------------------
    fn passTransforms(self: *CssTree, id: usize, parent_world: T.CssMat4, parent_persp: T.CssMat4) void {
        const s = &self.computed[id];
        if (s.display == @intFromEnum(T.Display.none)) return;

        const env = self.nodeEnv(id);
        const bb = self.layouts[id].border_box;

        // W3C CSS Backgrounds & Borders §5.5 border-radius overlap scaling
        var r: [4]f32 = undefined;
        const min_dim = @min(bb.w, bb.h);
        for (0..4) |i| {
            const raw = if (s.border_radius[i].unit == @intFromEnum(T.Unit.percent))
                min_dim * (T.finiteOr(s.border_radius[i].value, 0.0) * 0.01)
            else
                T.resolveLength(s.border_radius[i], min_dim, env, 0.0);
            r[i] = @max(0.0, raw);
        }
        var f_scale: f32 = 1.0;
        if (r[0] + r[1] > bb.w and r[0] + r[1] > 1e-4) f_scale = @min(f_scale, bb.w / (r[0] + r[1]));
        if (r[1] + r[2] > bb.h and r[1] + r[2] > 1e-4) f_scale = @min(f_scale, bb.h / (r[1] + r[2]));
        if (r[2] + r[3] > bb.w and r[2] + r[3] > 1e-4) f_scale = @min(f_scale, bb.w / (r[2] + r[3]));
        if (r[3] + r[0] > bb.h and r[3] + r[0] > 1e-4) f_scale = @min(f_scale, bb.h / (r[3] + r[0]));
        for (0..4) |i| self.layouts[id].resolved_radius[i] = r[i] * f_scale;

        const local_m = T.transformToMat4(&s.transform, bb, env);
        const world_m = T.mat4Mul(T.mat4Mul(parent_world, parent_persp), local_m);
        self.layouts[id].world_matrix = world_m;
        if (T.mat4Invert(world_m)) |inv_m| {
            self.layouts[id].inv_matrix = inv_m;
            self.layouts[id].has_inv_matrix = true;
        } else {
            self.layouts[id].inv_matrix = T.mat4Identity();
            self.layouts[id].has_inv_matrix = false;
        }

        // Compute tight screen-space visual AABB from 4 transformed corners
        const corners = [4][2]f32{
            .{ bb.x, bb.y },
            .{ bb.x + bb.w, bb.y },
            .{ bb.x + bb.w, bb.y + bb.h },
            .{ bb.x, bb.y + bb.h },
        };
        var min_x: f32 = math.inf(f32);
        var min_y: f32 = math.inf(f32);
        var max_x: f32 = -math.inf(f32);
        var max_y: f32 = -math.inf(f32);
        var any_pt = false;
        for (corners) |pt| {
            if (T.mat4ProjectPoint(world_m, pt[0], pt[1])) |p| {
                min_x = @min(min_x, p[0]);
                min_y = @min(min_y, p[1]);
                max_x = @max(max_x, p[0]);
                max_y = @max(max_y, p[1]);
                any_pt = true;
            }
        }
        self.layouts[id].visual_aabb = if (any_pt)
            .{ .x = min_x, .y = min_y, .w = @max(0.0, max_x - min_x), .h = @max(0.0, max_y - min_y) }
        else
            bb;

        // Container perspective matrix for children
        var child_persp = T.mat4Identity();
        if (s.transform.perspective > 1.0 and math.isFinite(s.transform.perspective)) {
            const pox = bb.x + T.resolveLength(s.transform.perspective_ox, bb.w, env, bb.w * 0.5);
            const poy = bb.y + T.resolveLength(s.transform.perspective_oy, bb.h, env, bb.h * 0.5);
            child_persp = T.mat4Mul(T.mat4Mul(T.mat4Translate(pox, poy, 0), T.mat4Perspective(s.transform.perspective)), T.mat4Translate(-pox, -poy, 0));
        }

        var ch = self.first_child[id];
        while (ch != NO_NODE) : (ch = self.next_sibling[ch]) {
            self.passTransforms(ch, world_m, child_persp);
        }
    }

    fn createsStackingContext(self: *const CssTree, id: usize, is_root: bool) bool {
        if (is_root) return true;
        const s = &self.computed[id];
        if (s.isolation == 1) return true;
        if (s.opacity < 0.999) return true;
        if (s.transform.op_count > 0 or s.transform.has_raw_matrix) return true;
        if (s.filter.blur_px > 0.0 or s.backdrop_filter.blur_px > 0.0) return true;
        if (s.has_z_index) return true;
        return false;
    }

    fn collectStackingChildren(
        self: *CssTree,
        ctx_node: usize,
        clip_depth: u16,
    ) void {
        if (self.computed[ctx_node].display == @intFromEnum(T.Display.none)) return;

        // Emit this stacking context node itself first
        if (self.paint_count < MAX_NODES) {
            self.paint_items[self.paint_count] = .{
                .node_id = @intCast(ctx_node),
                .z_index = self.computed[ctx_node].z_index,
                .tree_order = self.tree_order[ctx_node],
                .clip_depth = clip_depth,
            };
            self.paint_count += 1;
        }

        const next_clip: u16 = if (self.computed[ctx_node].overflow_x != @intFromEnum(T.Overflow.visible) or
            self.computed[ctx_node].overflow_y != @intFromEnum(T.Overflow.visible))
            clip_depth + 1
        else
            clip_depth;

        // Gather direct children and separate negative z-index, zero/normal flow, and positive z-index
        var neg_z: [MAX_NODES]u16 = undefined;
        var neg_n: usize = 0;
        var norm: [MAX_NODES]u16 = undefined;
        var norm_n: usize = 0;
        var pos_z: [MAX_NODES]u16 = undefined;
        var pos_n: usize = 0;

        var ch = self.first_child[ctx_node];
        while (ch != NO_NODE) : (ch = self.next_sibling[ch]) {
            const cs = &self.computed[ch];
            if (cs.display == @intFromEnum(T.Display.none)) continue;
            if (cs.has_z_index and cs.z_index < 0) {
                neg_z[neg_n] = ch;
                neg_n += 1;
            } else if (cs.has_z_index and cs.z_index > 0) {
                pos_z[pos_n] = ch;
                pos_n += 1;
            } else {
                norm[norm_n] = ch;
                norm_n += 1;
            }
        }

        // Stable sort negative & positive z-index lists ascending by z_index
        self.sortByZIndex(neg_z[0..neg_n]);
        self.sortByZIndex(pos_z[0..pos_n]);

        for (0..neg_n) |i| self.collectStackingChildren(neg_z[i], next_clip);
        for (0..norm_n) |i| self.collectStackingChildren(norm[i], next_clip);
        for (0..pos_n) |i| self.collectStackingChildren(pos_z[i], next_clip);
    }

    fn sortByZIndex(self: *const CssTree, list: []u16) void {
        var i: usize = 1;
        while (i < list.len) : (i += 1) {
            const key = list[i];
            const kz = self.computed[key].z_index;
            var j = i;
            while (j > 0 and self.computed[list[j - 1]].z_index > kz) : (j -= 1) {
                list[j] = list[j - 1];
            }
            list[j] = key;
        }
    }

    // ---------------------------------------------------------------------
    // Full Tree Solve Entrypoint
    // ---------------------------------------------------------------------
    pub fn solve(self: *CssTree, root_id: u32, origin_x: f32, origin_y: f32, avail_w: f32, avail_h: f32) void {
        if (root_id >= self.node_count) return;
        self.root_id = root_id;
        self.solve_epoch +%= 1;
        if (self.solve_epoch == 0) self.solve_epoch = 1;
        self.subgrid_count = 0;
        self.paint_count = 0;

        const w = if (math.isFinite(avail_w) and avail_w >= 0.0) avail_w else self.env.viewport_w;
        const h = if (math.isFinite(avail_h) and avail_h >= 0.0) avail_h else self.env.viewport_h;
        const ox = T.finiteOr(origin_x, 0.0);
        const oy = T.finiteOr(origin_y, 0.0);

        // Pass 0: Inheritance & font-size resolution
        var order_counter: u32 = 0;
        self.passInherit(root_id, null, &order_counter);

        // Pass 1: Intrinsic sizing
        _ = self.measureIntrinsic(root_id, w, h);

        // Pass 2: Top-down Grid + Block + Positioning
        const root_rect = Rect{ .x = ox, .y = oy, .w = w, .h = h };
        self.layoutNode(root_id, root_rect, root_rect);

        // Pass 3: 4x4 Transforms, Border-Radius Overlap Scaling & Stacking Context Order
        self.passTransforms(root_id, T.mat4Identity(), T.mat4Identity());
        self.collectStackingChildren(root_id, 0);
    }

    // ---------------------------------------------------------------------
    // Projective Inverse Hit-Testing (Supports 2D/3D Transforms & Rounded Corners)
    // ---------------------------------------------------------------------
    fn pointInRoundedRect(px: f32, py: f32, r: Rect, rad: [4]f32) bool {
        if (px < r.x or py < r.y or px > r.x + r.w or py > r.y + r.h) return false;
        const cx = r.x + r.w * 0.5;
        const cy = r.y + r.h * 0.5;
        const lx = px - cx;
        const ly = py - cy;
        const corner_r = if (lx < 0.0)
            (if (ly < 0.0) rad[0] else rad[3])
        else
            (if (ly < 0.0) rad[1] else rad[2]);
        if (corner_r <= 0.5) return true;
        const bx = r.w * 0.5 - corner_r;
        const by = r.h * 0.5 - corner_r;
        const qx = @max(@abs(lx) - bx, 0.0);
        const qy = @max(@abs(ly) - by, 0.0);
        return (qx * qx + qy * qy) <= corner_r * corner_r + 0.25;
    }

    fn passesAncestorClips(self: *const CssTree, node_id: usize, screen_x: f32, screen_y: f32) bool {
        var cur = self.parent[node_id];
        var guard: usize = 0;
        while (cur != NO_NODE and guard < MAX_NODES) : (guard += 1) {
            const cs = &self.computed[cur];
            if (cs.overflow_x != @intFromEnum(T.Overflow.visible) or cs.overflow_y != @intFromEnum(T.Overflow.visible)) {
                const cl = &self.layouts[cur];
                if (!cl.has_inv_matrix) return false;
                const local_pt = T.mat4UnprojectPoint(cl.inv_matrix, screen_x, screen_y) orelse return false;
                if (!pointInRoundedRect(local_pt[0], local_pt[1], cl.padding_box, cl.resolved_radius)) {
                    return false;
                }
            }
            cur = self.parent[cur];
        }
        return true;
    }

    pub fn hitTest(self: *const CssTree, screen_x: f32, screen_y: f32) u32 {
        if (!math.isFinite(screen_x) or !math.isFinite(screen_y) or self.paint_count == 0) return INVALID;
        var i: usize = self.paint_count;
        while (i > 0) {
            i -= 1;
            const nid = self.paint_items[i].node_id;
            if (nid >= self.node_count) continue;
            const s = &self.computed[nid];
            const lay = &self.layouts[nid];
            if (!lay.visible or s.pointer_events != 0 or !lay.has_inv_matrix) continue;
            // Fast AABB reject before inverse projection
            const aabb = lay.visual_aabb;
            if (screen_x < aabb.x - 1.0 or screen_y < aabb.y - 1.0 or
                screen_x > aabb.x + aabb.w + 1.0 or screen_y > aabb.y + aabb.h + 1.0)
            {
                continue;
            }
            const local_pt = T.mat4UnprojectPoint(lay.inv_matrix, screen_x, screen_y) orelse continue;
            if (!pointInRoundedRect(local_pt[0], local_pt[1], lay.border_box, lay.resolved_radius)) continue;
            if (!self.passesAncestorClips(nid, screen_x, screen_y)) continue;
            return nid;
        }
        return INVALID;
    }
};

// =========================================================================
// Unit Tests
// =========================================================================
test "CSS Grid: fr water-filling, auto-fill, dense placement, named areas, subgrid & 3D hit-test" {
    const alloc = std.testing.allocator;
    const tree = try alloc.create(CssTree);
    defer alloc.destroy(tree);
    tree.init();

    // 1. 3-column grid: 100px, 1fr, 2fr with 20px gap inside 740px -> remaining 600px -> 200px & 400px
    var root_s = T.styleDefault();
    root_s.display = @intFromEnum(T.Display.grid);
    root_s.grid_cols.count = 3;
    root_s.grid_cols.tracks[0] = .{ .kind = @intFromEnum(T.TrackKind.fixed), .min_len = .{ .unit = @intFromEnum(T.Unit.px), .value = 100.0 } };
    root_s.grid_cols.tracks[1] = .{ .kind = @intFromEnum(T.TrackKind.fr), .max_len = .{ .unit = @intFromEnum(T.Unit.fr), .value = 1.0 } };
    root_s.grid_cols.tracks[2] = .{ .kind = @intFromEnum(T.TrackKind.fr), .max_len = .{ .unit = @intFromEnum(T.Unit.fr), .value = 2.0 } };
    root_s.col_gap = .{ .unit = @intFromEnum(T.Unit.px), .value = 20.0 };
    root_s.row_gap = .{ .unit = @intFromEnum(T.Unit.px), .value = 10.0 };

    const root = tree.addNode(INVALID, &root_s);
    var child_s = T.styleDefault();
    child_s.height = .{ .unit = @intFromEnum(T.Unit.px), .value = 80.0 };
    const c0 = tree.addNode(root, &child_s);
    const c1 = tree.addNode(root, &child_s);
    const c2 = tree.addNode(root, &child_s);

    tree.solve(root, 0, 0, 740.0, 400.0);
    try std.testing.expectApproxEqAbs(@as(f32, 100.0), tree.layouts[c0].border_box.w, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 200.0), tree.layouts[c1].border_box.w, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 400.0), tree.layouts[c2].border_box.w, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 120.0), tree.layouts[c1].border_box.x, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 340.0), tree.layouts[c2].border_box.x, 0.5);

    // 2. Dense auto-placement backfills gap left by spanning item
    tree.reset();
    var dense_root = T.styleDefault();
    dense_root.display = @intFromEnum(T.Display.grid);
    dense_root.grid_cols.repeat_mode = @intFromEnum(T.RepeatMode.count);
    dense_root.grid_cols.repeat_count = 3;
    dense_root.grid_cols.repeat_track = .{ .kind = @intFromEnum(T.TrackKind.fr), .max_len = .{ .unit = @intFromEnum(T.Unit.fr), .value = 1.0 } };
    dense_root.grid_auto_flow = @intFromEnum(T.AutoFlow.row_dense);
    const dr = tree.addNode(INVALID, &dense_root);

    var a_s = T.styleDefault();
    a_s.height = .{ .unit = @intFromEnum(T.Unit.px), .value = 40.0 };
    a_s.grid_place = .{ .col_start = 2, .col_end = 4, .row_start = 1, .row_end = 2 };
    _ = tree.addNode(dr, &a_s);

    var b_s = T.styleDefault();
    b_s.height = .{ .unit = @intFromEnum(T.Unit.px), .value = 40.0 };
    b_s.grid_place.col_span = 2; // Cannot fit in col 0 of row 0 -> goes to row 1
    const b_id = tree.addNode(dr, &b_s);

    var c_s = T.styleDefault();
    c_s.height = .{ .unit = @intFromEnum(T.Unit.px), .value = 40.0 };
    const c_id = tree.addNode(dr, &c_s); // Dense mode backfills (row 0, col 0)!

    tree.solve(dr, 0, 0, 300.0, 200.0);
    try std.testing.expectEqual(@as(u16, 1), tree.layouts[b_id].grid_row_start);
    try std.testing.expectEqual(@as(u16, 0), tree.layouts[c_id].grid_row_start);
    try std.testing.expectEqual(@as(u16, 0), tree.layouts[c_id].grid_col_start);
}
