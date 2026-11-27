const std = @import("std");
const math = std.math;
const T = @import("css_types.zig");
const grid = @import("css_grid.zig");
const anim = @import("css_anim.zig");
const parser = @import("css_parser.zig");
const utf8 = @import("utf8.zig");

const c_alloc = std.heap.c_allocator;

pub const DOM_INVALID: u32 = 0xFFFFFFFF;
pub const MAX_DOM_NODES: usize = 512;
const NO_NODE: u16 = 0xFFFF;
const MAX_CLASSES_PER_NODE: usize = 8;
const MAX_ATTRS_PER_NODE: usize = 8;
const MAX_EVENTS_TOTAL: usize = 256;
const MAX_AREAS_PER_DOM: usize = 64;
const TEXT_BUF_CAP: usize = 512;
const SHORT_STR_CAP: usize = 48;

pub const DomTag = enum(u32) {
    div = 0,
    section = 1,
    header = 2,
    footer = 3,
    main = 4,
    nav = 5,
    aside = 6,
    article = 7,
    span = 8,
    scroll = 9,

    h1 = 10,
    h2 = 11,
    h3 = 12,
    h4 = 13,
    h5 = 14,
    h6 = 15,
    p = 16,
    label = 17,
    strong = 18,
    em = 19,
    code = 20,
    pre = 21,
    blockquote = 22,
    small = 23,
    hr = 24,

    button = 25,
    a = 26,
    input = 27,
    textarea = 28,
    checkbox = 29,
    switch_el = 30,
    slider = 31,
    progress = 32,
    badge = 33,

    ul = 34,
    ol = 35,
    li = 36,
    table = 37,
    tr = 38,
    th = 39,
    td = 40,

    img = 41,
    canvas = 42,
};

pub const EventKind = enum(u32) {
    click = 0,
    mouse_down = 1,
    mouse_up = 2,
    mouse_enter = 3,
    mouse_leave = 4,
    hover = 5,
    focus = 6,
    blur = 7,
    input = 8,
    change = 9,
    key_down = 10,
    scroll = 11,
};

pub const DomEvent = extern struct {
    kind: u32 = 0,
    target_id: u32 = DOM_INVALID,
    current_target_id: u32 = DOM_INVALID,
    x: f32 = 0.0,
    y: f32 = 0.0,
    delta_x: f32 = 0.0,
    delta_y: f32 = 0.0,
    key_code: u32 = 0,
    shift: bool = false,
    checked: bool = false,
    value_f32: f32 = 0.0,
    stop_propagation: bool = false,
    prevent_default: bool = false,
};

pub const DomEventFn = ?*const fn (?*Dom, ?*DomEvent, ?*anyopaque) callconv(.c) void;
pub const DomImageResolverFn = ?*const fn ([*]const u8, usize, *f32, *f32, ?*anyopaque) callconv(.c) u32;
pub const DomMeasureHookFn = ?*const fn (*grid.CssTree, u32, u32, ?*anyopaque) callconv(.c) void;

const AttrEntry = struct {
    key: [24]u8 = @splat(0),
    val: [64]u8 = @splat(0),
    used: bool = false,
};

const EventListener = struct {
    node_id: u16 = NO_NODE,
    kind: u32 = 0,
    func: DomEventFn = null,
    userdata: ?*anyopaque = null,
    used: bool = false,
};

const DomGridAreaRec = struct {
    node_id: u16 = NO_NODE,
    name_hash: u64 = 0,
    cs: u16 = 1,
    ce: u16 = 2,
    rs: u16 = 1,
    re: u16 = 2,
};

const DomNode = struct {
    used: bool = false,
    tag: DomTag = .div,
    parent: u16 = NO_NODE,
    first_child: u16 = NO_NODE,
    last_child: u16 = NO_NODE,
    prev_sibling: u16 = NO_NODE,
    next_sibling: u16 = NO_NODE,

    id_str: [SHORT_STR_CAP]u8 = @splat(0),
    id_hash: u64 = 0,

    class_hashes: [MAX_CLASSES_PER_NODE]u64 = @splat(0),
    class_count: u8 = 0,

    attrs: [MAX_ATTRS_PER_NODE]AttrEntry = @splat(.{}),

    text: [TEXT_BUF_CAP]u8 = @splat(0),
    text_len: u16 = 0,

    placeholder: [64]u8 = @splat(0),
    value_f32: f32 = 0.0,
    range_min: f32 = 0.0,
    range_max: f32 = 1.0,
    range_step: f32 = 0.0,
    checked: bool = false,
    disabled: bool = false,

    scroll_x: f32 = 0.0,
    scroll_y: f32 = 0.0,

    image_id: u32 = 0,
    image_w: f32 = 0.0,
    image_h: f32 = 0.0,

    has_inline_style: bool = false,
    inline_style: T.CssStyle = .{},

    css_node_id: u32 = T.INVALID,
    user_key: u64 = 0,
};

pub const Dom = struct {
    nodes: [MAX_DOM_NODES]DomNode = @splat(.{}),
    node_count: u32 = 0,
    root_id: u32 = DOM_INVALID,
    next_user_key: u64 = 1,

    listeners: [MAX_EVENTS_TOTAL]EventListener = @splat(.{}),
    areas: [MAX_AREAS_PER_DOM]DomGridAreaRec = @splat(.{}),
    area_count: u32 = 0,

    css_to_dom: [T.MAX_NODES]u16 = @splat(NO_NODE),

    sheet: T.CssStyleSheet = undefined,
    kf_map: parser.KfNameMap = .{},
    animator: T.CssAnimator = undefined,
    css_tree: grid.CssTree = undefined,
    env: T.CssEnv = undefined,

    hovered_id: u32 = DOM_INVALID,
    active_id: u32 = DOM_INVALID,
    focused_id: u32 = DOM_INVALID,
    dragging_slider_id: u32 = DOM_INVALID,
    last_mouse_x: f32 = -1e6,
    last_mouse_y: f32 = -1e6,
    dirty: bool = true,
    has_layout: bool = false,
    had_active_anim: bool = false,
    last_origin_x: f32 = 0.0,
    last_origin_y: f32 = 0.0,
    last_layout_w: f32 = 0.0,
    last_layout_h: f32 = 0.0,

    img_resolver: DomImageResolverFn = null,
    img_resolver_ctx: ?*anyopaque = null,
    measure_hook: DomMeasureHookFn = null,
    measure_hook_ctx: ?*anyopaque = null,

    pub fn init(self: *Dom) void {
        self.node_count = 0;
        self.root_id = DOM_INVALID;
        self.next_user_key = 1;
        self.area_count = 0;
        self.hovered_id = DOM_INVALID;
        self.active_id = DOM_INVALID;
        self.focused_id = DOM_INVALID;
        self.dragging_slider_id = DOM_INVALID;
        self.last_mouse_x = -1e6;
        self.last_mouse_y = -1e6;
        self.dirty = true;
        self.has_layout = false;
        self.had_active_anim = false;
        self.last_origin_x = 0.0;
        self.last_origin_y = 0.0;
        self.last_layout_w = 0.0;
        self.last_layout_h = 0.0;
        self.img_resolver = null;
        self.img_resolver_ctx = null;
        self.measure_hook = null;
        self.measure_hook_ctx = null;
        for (0..MAX_DOM_NODES) |i| self.nodes[i] = .{};
        for (0..MAX_EVENTS_TOTAL) |i| self.listeners[i] = .{};
        for (0..T.MAX_NODES) |i| self.css_to_dom[i] = NO_NODE;
        anim.sheetInit(&self.sheet);
        self.kf_map = .{};
        anim.animatorInit(&self.animator);
        self.css_tree.init();
        self.env = T.envDefault(1280.0, 800.0);
    }

    pub fn clear(self: *Dom) void {
        const ir = self.img_resolver;
        const ic = self.img_resolver_ctx;
        const mh = self.measure_hook;
        const mc = self.measure_hook_ctx;
        const env = self.env;
        self.init();
        self.img_resolver = ir;
        self.img_resolver_ctx = ic;
        self.measure_hook = mh;
        self.measure_hook_ctx = mc;
        self.env = env;
    }

    pub fn createElement(self: *Dom, tag: DomTag) u32 {
        var idx: usize = MAX_DOM_NODES;
        for (0..MAX_DOM_NODES) |i| {
            if (!self.nodes[i].used) {
                idx = i;
                break;
            }
        }
        if (idx >= MAX_DOM_NODES) return DOM_INVALID;
        self.nodes[idx] = .{
            .used = true,
            .tag = tag,
            .inline_style = T.styleDefault(),
            .user_key = self.next_user_key,
        };
        self.next_user_key += 1;
        if (idx + 1 > self.node_count) self.node_count = @intCast(idx + 1);
        if (self.root_id == DOM_INVALID) self.root_id = @intCast(idx);
        self.dirty = true;
        return @intCast(idx);
    }

    fn detachNode(self: *Dom, id: u32) void {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return;
        const p = self.nodes[id].parent;
        if (p == NO_NODE) return;
        const prev = self.nodes[id].prev_sibling;
        const next = self.nodes[id].next_sibling;
        if (prev != NO_NODE) {
            self.nodes[prev].next_sibling = next;
        } else {
            self.nodes[p].first_child = next;
        }
        if (next != NO_NODE) {
            self.nodes[next].prev_sibling = prev;
        } else {
            self.nodes[p].last_child = prev;
        }
        self.nodes[id].parent = NO_NODE;
        self.nodes[id].prev_sibling = NO_NODE;
        self.nodes[id].next_sibling = NO_NODE;
    }

    pub fn appendChild(self: *Dom, parent_id: u32, child_id: u32) bool {
        if (parent_id >= MAX_DOM_NODES or child_id >= MAX_DOM_NODES or parent_id == child_id) return false;
        if (!self.nodes[parent_id].used or !self.nodes[child_id].used) return false;
        self.detachNode(child_id);
        const c16: u16 = @intCast(child_id);
        const p16: u16 = @intCast(parent_id);
        self.nodes[child_id].parent = p16;
        const last = self.nodes[parent_id].last_child;
        if (last == NO_NODE) {
            self.nodes[parent_id].first_child = c16;
            self.nodes[parent_id].last_child = c16;
        } else {
            self.nodes[last].next_sibling = c16;
            self.nodes[child_id].prev_sibling = last;
            self.nodes[parent_id].last_child = c16;
        }
        self.dirty = true;
        return true;
    }

    pub fn insertBefore(self: *Dom, parent_id: u32, child_id: u32, ref_id: u32) bool {
        if (ref_id == DOM_INVALID) return self.appendChild(parent_id, child_id);
        if (parent_id >= MAX_DOM_NODES or child_id >= MAX_DOM_NODES or ref_id >= MAX_DOM_NODES) return false;
        if (!self.nodes[parent_id].used or !self.nodes[child_id].used or !self.nodes[ref_id].used) return false;
        if (self.nodes[ref_id].parent != @as(u16, @intCast(parent_id))) return self.appendChild(parent_id, child_id);
        self.detachNode(child_id);
        const c16: u16 = @intCast(child_id);
        const r16: u16 = @intCast(ref_id);
        const prev = self.nodes[ref_id].prev_sibling;
        self.nodes[child_id].parent = @intCast(parent_id);
        self.nodes[child_id].prev_sibling = prev;
        self.nodes[child_id].next_sibling = r16;
        self.nodes[ref_id].prev_sibling = c16;
        if (prev != NO_NODE) {
            self.nodes[prev].next_sibling = c16;
        } else {
            self.nodes[parent_id].first_child = c16;
        }
        self.dirty = true;
        return true;
    }

    pub fn removeNode(self: *Dom, node_id: u32) bool {
        if (node_id >= MAX_DOM_NODES or !self.nodes[node_id].used) return false;
        self.detachNode(node_id);
        // Recursively mark subtree unused
        var ch = self.nodes[node_id].first_child;
        while (ch != NO_NODE) {
            const nxt = self.nodes[ch].next_sibling;
            _ = self.removeNode(ch);
            ch = nxt;
        }
        for (0..MAX_EVENTS_TOTAL) |i| {
            if (self.listeners[i].used and self.listeners[i].node_id == @as(u16, @intCast(node_id))) {
                self.listeners[i].used = false;
            }
        }
        if (self.hovered_id == node_id) self.hovered_id = DOM_INVALID;
        if (self.active_id == node_id) self.active_id = DOM_INVALID;
        if (self.focused_id == node_id) self.focused_id = DOM_INVALID;
        if (self.root_id == node_id) self.root_id = DOM_INVALID;
        self.nodes[node_id] = .{};
        self.dirty = true;
        return true;
    }

    fn tagName(tag: DomTag) []const u8 {
        return switch (tag) {
            .div => "div",
            .section => "section",
            .header => "header",
            .footer => "footer",
            .main => "main",
            .nav => "nav",
            .aside => "aside",
            .article => "article",
            .span => "span",
            .scroll => "scroll",
            .h1 => "h1",
            .h2 => "h2",
            .h3 => "h3",
            .h4 => "h4",
            .h5 => "h5",
            .h6 => "h6",
            .p => "p",
            .label => "label",
            .strong => "strong",
            .em => "em",
            .code => "code",
            .pre => "pre",
            .blockquote => "blockquote",
            .small => "small",
            .hr => "hr",
            .button => "button",
            .a => "a",
            .input => "input",
            .textarea => "textarea",
            .checkbox => "checkbox",
            .switch_el => "switch",
            .slider => "slider",
            .progress => "progress",
            .badge => "badge",
            .ul => "ul",
            .ol => "ol",
            .li => "li",
            .table => "table",
            .tr => "tr",
            .th => "th",
            .td => "td",
            .img => "img",
            .canvas => "canvas",
        };
    }

    fn parseTagName(name: []const u8) DomTag {
        const Map = struct { s: []const u8, t: DomTag };
        const tbl = [_]Map{
            .{ .s = "div", .t = .div },
            .{ .s = "section", .t = .section },
            .{ .s = "header", .t = .header },
            .{ .s = "footer", .t = .footer },
            .{ .s = "main", .t = .main },
            .{ .s = "nav", .t = .nav },
            .{ .s = "aside", .t = .aside },
            .{ .s = "article", .t = .article },
            .{ .s = "span", .t = .span },
            .{ .s = "scroll", .t = .scroll },
            .{ .s = "h1", .t = .h1 },
            .{ .s = "h2", .t = .h2 },
            .{ .s = "h3", .t = .h3 },
            .{ .s = "h4", .t = .h4 },
            .{ .s = "h5", .t = .h5 },
            .{ .s = "h6", .t = .h6 },
            .{ .s = "p", .t = .p },
            .{ .s = "label", .t = .label },
            .{ .s = "strong", .t = .strong },
            .{ .s = "b", .t = .strong },
            .{ .s = "em", .t = .em },
            .{ .s = "i", .t = .em },
            .{ .s = "code", .t = .code },
            .{ .s = "pre", .t = .pre },
            .{ .s = "blockquote", .t = .blockquote },
            .{ .s = "small", .t = .small },
            .{ .s = "hr", .t = .hr },
            .{ .s = "button", .t = .button },
            .{ .s = "a", .t = .a },
            .{ .s = "input", .t = .input },
            .{ .s = "textarea", .t = .textarea },
            .{ .s = "checkbox", .t = .checkbox },
            .{ .s = "switch", .t = .switch_el },
            .{ .s = "slider", .t = .slider },
            .{ .s = "progress", .t = .progress },
            .{ .s = "badge", .t = .badge },
            .{ .s = "ul", .t = .ul },
            .{ .s = "ol", .t = .ol },
            .{ .s = "li", .t = .li },
            .{ .s = "table", .t = .table },
            .{ .s = "tr", .t = .tr },
            .{ .s = "th", .t = .th },
            .{ .s = "td", .t = .td },
            .{ .s = "img", .t = .img },
            .{ .s = "canvas", .t = .canvas },
        };
        for (tbl) |m| {
            if (eqIgnoreCase(name, m.s)) return m.t;
        }
        return .div;
    }

    fn isFocusable(self: *const Dom, id: u32) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used or self.nodes[id].disabled) return false;
        return switch (self.nodes[id].tag) {
            .button, .a, .input, .textarea, .checkbox, .switch_el, .slider => true,
            else => false,
        };
    }

    /// Built-in User-Agent Default Stylesheet for every semantic HTML element.
    fn uaDefaultStyle(tag: DomTag, dark: bool) T.CssStyle {
        var s = T.styleDefault();
        // Default wrap-safe typography so overflowing words shift to the next line cleanly!
        s.typo.overflow_wrap = 1; // break-word
        const fg = if (dark) T.colorHex(0xF1F5F9, 1.0) else T.colorHex(0x0F172A, 1.0);
        const muted = if (dark) T.colorHex(0x94A3B8, 1.0) else T.colorHex(0x475569, 1.0);
        const surface = if (dark) T.colorOklch(0.24, 0.02, 255.0, 1.0) else T.colorHex(0xFFFFFF, 1.0);
        const border = if (dark) T.colorRgba(1, 1, 1, 0.16) else T.colorRgba(0, 0, 0, 0.14);
        const accent = T.colorOklch(0.60, 0.20, 258.0, 1.0);

        switch (tag) {
            .h1 => {
                s.typo.font_size = .{ .unit = @intFromEnum(T.Unit.px), .value = 30.0 };
                s.typo.font_weight = 700.0;
                s.typo.line_height = 1.2;
                s.margin[2] = .{ .unit = @intFromEnum(T.Unit.px), .value = 8.0 };
            },
            .h2 => {
                s.typo.font_size = .{ .unit = @intFromEnum(T.Unit.px), .value = 22.0 };
                s.typo.font_weight = 700.0;
                s.typo.line_height = 1.25;
                s.margin[2] = .{ .unit = @intFromEnum(T.Unit.px), .value = 6.0 };
            },
            .h3 => {
                s.typo.font_size = .{ .unit = @intFromEnum(T.Unit.px), .value = 18.0 };
                s.typo.font_weight = 600.0;
                s.typo.line_height = 1.3;
                s.margin[2] = .{ .unit = @intFromEnum(T.Unit.px), .value = 4.0 };
            },
            .h4 => {
                s.typo.font_size = .{ .unit = @intFromEnum(T.Unit.px), .value = 15.0 };
                s.typo.font_weight = 600.0;
            },
            .h5 => {
                s.typo.font_size = .{ .unit = @intFromEnum(T.Unit.px), .value = 13.0 };
                s.typo.font_weight = 600.0;
            },
            .h6 => {
                s.typo.font_size = .{ .unit = @intFromEnum(T.Unit.px), .value = 11.5 };
                s.typo.font_weight = 700.0;
                s.typo.text_transform = 1; // uppercase
                s.typo.letter_spacing = 0.8;
                s.typo.color = muted;
            },
            .p => {
                s.typo.line_height = 1.55;
                s.margin[2] = .{ .unit = @intFromEnum(T.Unit.px), .value = 8.0 };
            },
            .small => {
                s.typo.font_size = .{ .unit = @intFromEnum(T.Unit.px), .value = 12.0 };
                s.typo.color = muted;
            },
            .strong => {
                s.display = @intFromEnum(T.Display.inline_block);
                s.typo.font_weight = 700.0;
            },
            .em => {
                s.display = @intFromEnum(T.Display.inline_block);
                s.typo.font_style = 1;
            },
            .span => {
                s.display = @intFromEnum(T.Display.inline_block);
            },
            .code => {
                s.display = @intFromEnum(T.Display.inline_block);
                s.typo.font_generic = 1; // mono
                s.typo.font_size = .{ .unit = @intFromEnum(T.Unit.px), .value = 12.5 };
                s.bg_color = if (dark) T.colorRgba(1, 1, 1, 0.09) else T.colorRgba(0, 0, 0, 0.06);
                s.padding = .{
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 2.0 },
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 6.0 },
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 2.0 },
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 6.0 },
                };
                for (0..4) |i| s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 5.0 };
            },
            .pre => {
                s.typo.font_generic = 1;
                s.typo.white_space = 3; // pre-wrap
                s.typo.font_size = .{ .unit = @intFromEnum(T.Unit.px), .value = 12.5 };
                s.bg_color = if (dark) T.colorOklch(0.17, 0.015, 255, 1.0) else T.colorHex(0xF1F5F9, 1.0);
                for (0..4) |i| {
                    s.padding[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 12.0 };
                    s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 10.0 };
                }
            },
            .blockquote => {
                s.border_width[3] = 3.0;
                s.border_style[3] = @intFromEnum(T.BorderStyle.solid);
                s.border_color[3] = accent;
                s.padding = .{
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 8.0 },
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 12.0 },
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 8.0 },
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 14.0 },
                };
                s.typo.font_style = 1;
            },
            .hr => {
                s.height = .{ .unit = @intFromEnum(T.Unit.px), .value = 1.0 };
                s.bg_color = border;
                s.margin[0] = .{ .unit = @intFromEnum(T.Unit.px), .value = 8.0 };
                s.margin[2] = .{ .unit = @intFromEnum(T.Unit.px), .value = 8.0 };
            },
            .button => {
                s.display = @intFromEnum(T.Display.inline_block);
                s.cursor = @intFromEnum(T.Cursor.pointer);
                s.bg_color = accent;
                s.typo.color = T.colorHex(0xFFFFFF, 1.0);
                s.typo.font_weight = 600.0;
                s.typo.text_align = 2; // center
                s.typo.vertical_align = 2; // middle
                s.corner_squircle = 4.0;
                s.padding = .{
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 9.0 },
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 16.0 },
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 9.0 },
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 16.0 },
                };
                for (0..4) |i| s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 10.0 };
            },
            .a => {
                s.display = @intFromEnum(T.Display.inline_block);
                s.cursor = @intFromEnum(T.Cursor.pointer);
                s.typo.color = accent;
                s.typo.text_decoration_line = 1; // underline
            },
            .input => {
                s.cursor = @intFromEnum(T.Cursor.text);
                s.height = .{ .unit = @intFromEnum(T.Unit.px), .value = 38.0 };
                s.bg_color = surface;
                s.typo.color = fg;
                s.typo.vertical_align = 2;
                s.typo.white_space = 1; // nowrap
                s.overflow_x = @intFromEnum(T.Overflow.hidden);
                s.overflow_y = @intFromEnum(T.Overflow.hidden);
                s.padding = .{
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 8.0 },
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 12.0 },
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 8.0 },
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 12.0 },
                };
                for (0..4) |i| {
                    s.border_width[i] = 1.25;
                    s.border_style[i] = @intFromEnum(T.BorderStyle.solid);
                    s.border_color[i] = border;
                    s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 9.0 };
                }
            },
            .textarea => {
                s.cursor = @intFromEnum(T.Cursor.text);
                s.min_height = .{ .unit = @intFromEnum(T.Unit.px), .value = 84.0 };
                s.bg_color = surface;
                s.typo.color = fg;
                s.typo.white_space = 3; // pre-wrap
                s.overflow_y = @intFromEnum(T.Overflow.auto);
                for (0..4) |i| {
                    s.padding[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 10.0 };
                    s.border_width[i] = 1.25;
                    s.border_style[i] = @intFromEnum(T.BorderStyle.solid);
                    s.border_color[i] = border;
                    s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 10.0 };
                }
            },
            .checkbox => {
                s.display = @intFromEnum(T.Display.inline_block);
                s.cursor = @intFromEnum(T.Cursor.pointer);
                s.width = .{ .unit = @intFromEnum(T.Unit.px), .value = 20.0 };
                s.height = .{ .unit = @intFromEnum(T.Unit.px), .value = 20.0 };
                s.bg_color = surface;
                for (0..4) |i| {
                    s.border_width[i] = 1.5;
                    s.border_style[i] = @intFromEnum(T.BorderStyle.solid);
                    s.border_color[i] = border;
                    s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 6.0 };
                }
            },
            .switch_el => {
                s.display = @intFromEnum(T.Display.inline_block);
                s.cursor = @intFromEnum(T.Cursor.pointer);
                s.width = .{ .unit = @intFromEnum(T.Unit.px), .value = 44.0 };
                s.height = .{ .unit = @intFromEnum(T.Unit.px), .value = 24.0 };
                s.bg_color = if (dark) T.colorRgba(1, 1, 1, 0.2) else T.colorRgba(0, 0, 0, 0.16);
                for (0..4) |i| s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 12.0 };
            },
            .slider => {
                s.cursor = @intFromEnum(T.Cursor.pointer);
                s.height = .{ .unit = @intFromEnum(T.Unit.px), .value = 22.0 };
                s.bg_color = T.colorTransparent();
            },
            .progress => {
                s.height = .{ .unit = @intFromEnum(T.Unit.px), .value = 8.0 };
                s.bg_color = if (dark) T.colorRgba(1, 1, 1, 0.12) else T.colorRgba(0, 0, 0, 0.10);
                for (0..4) |i| s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 4.0 };
            },
            .badge => {
                s.display = @intFromEnum(T.Display.inline_block);
                s.bg_color = T.colorOklch(0.60, 0.18, 258.0, 0.22);
                s.typo.color = T.colorOklch(0.80, 0.14, 258.0, 1.0);
                s.typo.font_size = .{ .unit = @intFromEnum(T.Unit.px), .value = 11.5 };
                s.typo.font_weight = 600.0;
                s.padding = .{
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 3.0 },
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 10.0 },
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 3.0 },
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 10.0 },
                };
                for (0..4) |i| s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 999.0 };
            },
            .scroll => {
                s.overflow_x = @intFromEnum(T.Overflow.hidden);
                s.overflow_y = @intFromEnum(T.Overflow.auto);
                s.min_height = .{ .unit = @intFromEnum(T.Unit.px), .value = 0.0 };
            },
            .ul, .ol => {
                s.padding[3] = .{ .unit = @intFromEnum(T.Unit.px), .value = 18.0 };
                s.display = @intFromEnum(T.Display.grid);
                s.row_gap = .{ .unit = @intFromEnum(T.Unit.px), .value = 4.0 };
            },
            .table => {
                s.display = @intFromEnum(T.Display.grid);
            },
            .img => {
                s.object_fit = @intFromEnum(T.ObjectFit.cover);
            },
            else => {},
        }
        return s;
    }

    // =====================================================================
    // Attributes, Classes, Text & Control Helpers
    // =====================================================================
    pub fn setId(self: *Dom, id: u32, str: []const u8) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return false;
        self.nodes[id].id_str = @splat(0);
        const n = @min(str.len, SHORT_STR_CAP - 1);
        @memcpy(self.nodes[id].id_str[0..n], str[0..n]);
        var hash_buf: [SHORT_STR_CAP + 1]u8 = undefined;
        hash_buf[0] = '#';
        @memcpy(hash_buf[1 .. 1 + n], str[0..n]);
        self.nodes[id].id_hash = if (n > 0) T.hashStr(hash_buf[0 .. 1 + n]) else 0;
        self.dirty = true;
        return true;
    }

    fn classHash(cls: []const u8) u64 {
        if (cls.len == 0) return 0;
        var buf: [SHORT_STR_CAP + 1]u8 = undefined;
        if (cls[0] == '.') return T.hashStr(cls);
        const n = @min(cls.len, SHORT_STR_CAP);
        buf[0] = '.';
        @memcpy(buf[1 .. 1 + n], cls[0..n]);
        return T.hashStr(buf[0 .. 1 + n]);
    }

    pub fn addClass(self: *Dom, id: u32, cls: []const u8) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used or cls.len == 0) return false;
        const h = classHash(cls);
        const node = &self.nodes[id];
        for (0..node.class_count) |i| {
            if (node.class_hashes[i] == h) return true;
        }
        if (node.class_count >= MAX_CLASSES_PER_NODE) return false;
        node.class_hashes[node.class_count] = h;
        node.class_count += 1;
        self.dirty = true;
        return true;
    }

    pub fn removeClass(self: *Dom, id: u32, cls: []const u8) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used or cls.len == 0) return false;
        const h = classHash(cls);
        const node = &self.nodes[id];
        for (0..node.class_count) |i| {
            if (node.class_hashes[i] == h) {
                var j = i;
                while (j + 1 < node.class_count) : (j += 1) {
                    node.class_hashes[j] = node.class_hashes[j + 1];
                }
                node.class_count -= 1;
                self.dirty = true;
                return true;
            }
        }
        return false;
    }

    pub fn hasClass(self: *const Dom, id: u32, cls: []const u8) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used or cls.len == 0) return false;
        const h = classHash(cls);
        const node = &self.nodes[id];
        for (0..node.class_count) |i| {
            if (node.class_hashes[i] == h) return true;
        }
        return false;
    }

    pub fn setAttr(self: *Dom, id: u32, key: []const u8, val: []const u8) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used or key.len == 0) return false;
        const node = &self.nodes[id];
        var free_slot: ?usize = null;
        for (0..MAX_ATTRS_PER_NODE) |i| {
            if (node.attrs[i].used) {
                const kslice = std.mem.sliceTo(&node.attrs[i].key, 0);
                if (std.mem.eql(u8, kslice, key)) {
                    node.attrs[i].val = @splat(0);
                    const vn = @min(val.len, node.attrs[i].val.len - 1);
                    @memcpy(node.attrs[i].val[0..vn], val[0..vn]);
                    return true;
                }
            } else if (free_slot == null) {
                free_slot = i;
            }
        }
        const slot = free_slot orelse return false;
        node.attrs[slot] = .{ .used = true };
        const kn = @min(key.len, node.attrs[slot].key.len - 1);
        const vn = @min(val.len, node.attrs[slot].val.len - 1);
        @memcpy(node.attrs[slot].key[0..kn], key[0..kn]);
        @memcpy(node.attrs[slot].val[0..vn], val[0..vn]);
        return true;
    }

    pub fn getAttr(self: *const Dom, id: u32, key: []const u8) ?[*:0]const u8 {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return null;
        const node = &self.nodes[id];
        for (0..MAX_ATTRS_PER_NODE) |i| {
            if (node.attrs[i].used) {
                const kslice = std.mem.sliceTo(&node.attrs[i].key, 0);
                if (std.mem.eql(u8, kslice, key)) return @ptrCast(&node.attrs[i].val[0]);
            }
        }
        return null;
    }

    pub fn setText(self: *Dom, id: u32, txt: []const u8) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return false;
        const node = &self.nodes[id];
        const n = @min(txt.len, TEXT_BUF_CAP - 1);
        @memcpy(node.text[0..n], txt[0..n]);
        node.text[n] = 0;
        node.text_len = @intCast(n);
        self.dirty = true;
        return true;
    }

    pub fn setInlineCss(self: *Dom, id: u32, css: []const u8) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return false;
        const node = &self.nodes[id];
        if (!node.has_inline_style) {
            node.inline_style = T.styleDefault();
            node.has_inline_style = true;
        }
        parser.parseDeclarations(css, &node.inline_style, &self.sheet, &self.kf_map);
        self.dirty = true;
        return true;
    }

    pub fn stateFlags(self: *const Dom, id: u32) u32 {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return 0;
        var f: u32 = 0;
        if (self.hovered_id == id or self.isAncestorOf(id, self.hovered_id)) f |= @intFromEnum(T.StateFlags.hover);
        if (self.active_id == id) f |= @intFromEnum(T.StateFlags.active);
        if (self.focused_id == id) f |= @intFromEnum(T.StateFlags.focus) | @intFromEnum(T.StateFlags.focus_visible);
        if (self.nodes[id].disabled) f |= @intFromEnum(T.StateFlags.disabled);
        if (self.nodes[id].checked) f |= @intFromEnum(T.StateFlags.checked);
        return f;
    }

    fn isAncestorOf(self: *const Dom, anc: u32, desc: u32) bool {
        if (desc == DOM_INVALID or desc >= MAX_DOM_NODES or !self.nodes[desc].used) return false;
        var cur = self.nodes[desc].parent;
        var guard: usize = 0;
        while (cur != NO_NODE and guard < 64) : (guard += 1) {
            if (cur == anc) return true;
            cur = self.nodes[cur].parent;
        }
        return false;
    }

    // =====================================================================
    // Query Selectors (#id, .class, tag)
    // =====================================================================
    fn matchesSimpleSelector(self: *const Dom, id: u32, sel: []const u8) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used or sel.len == 0) return false;
        if (std.mem.eql(u8, sel, "*")) return true;
        if (sel[0] == '#') {
            return self.nodes[id].id_hash != 0 and self.nodes[id].id_hash == T.hashStr(sel);
        }
        if (sel[0] == '.') {
            return self.hasClass(id, sel);
        }
        return eqIgnoreCase(tagName(self.nodes[id].tag), sel);
    }

    fn queryWalk(self: *const Dom, cur: u32, sel: []const u8, out: []u32, count: *u32) void {
        if (cur == DOM_INVALID or cur >= MAX_DOM_NODES or !self.nodes[cur].used or count.* >= out.len) return;
        if (self.matchesSimpleSelector(cur, sel)) {
            out[count.*] = cur;
            count.* += 1;
            if (count.* >= out.len) return;
        }
        var ch = self.nodes[cur].first_child;
        while (ch != NO_NODE and count.* < out.len) : (ch = self.nodes[ch].next_sibling) {
            self.queryWalk(ch, sel, out, count);
        }
    }

    pub fn querySelectorAll(self: *const Dom, sel_in: []const u8, out: []u32) u32 {
        const sel = trimWs(sel_in);
        if (sel.len == 0 or self.root_id == DOM_INVALID) return 0;
        var count: u32 = 0;
        self.queryWalk(self.root_id, sel, out, &count);
        return count;
    }

    // =====================================================================
    // Cascade Resolution -> Animation -> CssTree Sync & Grid Solve
    // =====================================================================
    fn resolveNodeStyle(self: *const Dom, id: u32) T.CssStyle {
        const node = &self.nodes[id];
        var st = uaDefaultStyle(node.tag, self.env.dark_mode);
        const sf = self.stateFlags(id);

        // Built-in interactive state styling (overridable by CSS stylesheet & inline style)
        if (node.tag == .checkbox and node.checked) {
            st.bg_color = T.colorOklch(0.60, 0.20, 258.0, 1.0);
        } else if (node.tag == .switch_el and node.checked) {
            st.bg_color = T.colorOklch(0.64, 0.19, 148.0, 1.0);
        }
        if ((sf & @intFromEnum(T.StateFlags.focus)) != 0 and self.isFocusable(id)) {
            st.outline = .{
                .width = 2.0,
                .offset = 2.0,
                .style = @intFromEnum(T.BorderStyle.solid),
                .color = T.colorOklch(0.68, 0.18, 255.0, 0.9),
            };
        }
        if (node.disabled) {
            st.opacity = 0.48;
            st.cursor = @intFromEnum(T.Cursor.not_allowed);
        }

        // Gather selector hashes: [tag, .class0..N, #id]
        var sels: [MAX_CLASSES_PER_NODE + 2]u64 = undefined;
        var sc: usize = 0;
        sels[sc] = T.hashStr(tagName(node.tag));
        sc += 1;
        for (0..node.class_count) |i| {
            sels[sc] = node.class_hashes[i];
            sc += 1;
        }
        if (node.id_hash != 0) {
            sels[sc] = node.id_hash;
            sc += 1;
        }

        st = anim.sheetResolve(&self.sheet, &st, sels[0..sc], sf, self.env);
        if (node.has_inline_style) {
            T.styleMerge(&st, &node.inline_style);
        }
        if (node.image_id != 0) {
            st.content_image_id = node.image_id;
            st.content_image_w = node.image_w;
            st.content_image_h = node.image_h;
        }
        st.user_id = node.user_key;
        return st;
    }

    fn syncSubtree(self: *Dom, dom_id: u32, css_parent: u32, dt: f32, any_anim: *bool) void {
        if (dom_id >= MAX_DOM_NODES or !self.nodes[dom_id].used) return;
        const node = &self.nodes[dom_id];
        var st = self.resolveNodeStyle(dom_id);

        // Step retargetable transitions & @keyframes if configured
        if (st.transition_count > 0 or st.animation.keyframes_id != 0) {
            const prev_box = if (node.css_node_id != T.INVALID and node.css_node_id < self.css_tree.node_count)
                self.css_tree.layouts[node.css_node_id].border_box
            else
                T.Rect{ .x = 0, .y = 0, .w = self.env.viewport_w, .h = self.env.viewport_h };
            var live: T.CssStyle = st;
            if (anim.animatorUpdateNode(&self.animator, node.user_key, &st, prev_box, self.env, dt, &live)) {
                any_anim.* = true;
            }
            st = live;
        }

        const cid = self.css_tree.addNode(css_parent, &st);
        if (cid == T.INVALID) return;
        node.css_node_id = cid;
        self.css_to_dom[cid] = @intCast(dom_id);

        // Attach grid areas registered on this DOM node
        for (0..self.area_count) |ai| {
            if (self.areas[ai].node_id == @as(u16, @intCast(dom_id))) {
                const ar = self.areas[ai];
                _ = self.css_tree.addGridArea(cid, ar.name_hash, ar.cs, ar.ce, ar.rs, ar.re);
            }
        }

        // Apply scroll offset
        if (node.scroll_x != 0.0 or node.scroll_y != 0.0) {
            self.css_tree.setScroll(cid, node.scroll_x, node.scroll_y);
        }

        // Attach text (or placeholder for empty <input>/<textarea>)
        if (node.text_len > 0) {
            self.css_tree.text_ptrs[cid] = &node.text;
            self.css_tree.text_lens[cid] = node.text_len;
            if (self.measure_hook) |mh| mh(&self.css_tree, cid, dom_id, self.measure_hook_ctx);
        } else if ((node.tag == .input or node.tag == .textarea) and node.placeholder[0] != 0) {
            const plen = std.mem.sliceTo(&node.placeholder, 0).len;
            self.css_tree.text_ptrs[cid] = &node.placeholder;
            self.css_tree.text_lens[cid] = plen;
            self.css_tree.styles[cid].typo.color.srgb.a *= 0.45;
            if (self.measure_hook) |mh| mh(&self.css_tree, cid, dom_id, self.measure_hook_ctx);
        }

        var ch = node.first_child;
        while (ch != NO_NODE) : (ch = self.nodes[ch].next_sibling) {
            self.syncSubtree(ch, cid, dt, any_anim);
        }
    }

    pub fn updateAndLayoutInRect(self: *Dom, origin_x: f32, origin_y: f32, width: f32, height: f32, dt: f32) bool {
        if (self.root_id == DOM_INVALID) return false;
        const ox = T.finiteOr(origin_x, 0.0);
        const oy = T.finiteOr(origin_y, 0.0);
        const w = @max(1.0, T.finiteOr(width, 1280.0));
        const h = @max(1.0, T.finiteOr(height, 800.0));

        const rect_changed = !self.has_layout or
            @abs(ox - self.last_origin_x) > 1e-4 or
            @abs(oy - self.last_origin_y) > 1e-4 or
            @abs(w - self.last_layout_w) > 1e-4 or
            @abs(h - self.last_layout_h) > 1e-4;

        // Fast path: skip full CSS cascade + Grid solve when nothing changed and no animations run!
        if (!self.dirty and !self.had_active_anim and !rect_changed) {
            return false;
        }

        self.env.viewport_w = w;
        self.env.viewport_h = h;
        self.last_origin_x = ox;
        self.last_origin_y = oy;
        self.last_layout_w = w;
        self.last_layout_h = h;

        self.css_tree.reset();
        self.css_tree.env = self.env;
        for (0..T.MAX_NODES) |i| self.css_to_dom[i] = NO_NODE;

        var any_anim = false;
        self.syncSubtree(self.root_id, T.INVALID, dt, &any_anim);
        if (anim.animatorEndFrame(&self.animator)) any_anim = true;

        const root_cid = self.nodes[self.root_id].css_node_id;
        if (root_cid != T.INVALID) {
            self.css_tree.solve(root_cid, ox, oy, w, h);
        }
        self.dirty = false;
        self.has_layout = true;
        self.had_active_anim = any_anim;
        return any_anim;
    }

    pub fn updateAndLayout(self: *Dom, width: f32, height: f32, dt: f32) bool {
        return self.updateAndLayoutInRect(0.0, 0.0, width, height, dt);
    }

    pub fn hitTest(self: *const Dom, x: f32, y: f32) u32 {
        const cid = self.css_tree.hitTest(x, y);
        if (cid == T.INVALID or cid >= T.MAX_NODES) return DOM_INVALID;
        const d16 = self.css_to_dom[cid];
        return if (d16 == NO_NODE) DOM_INVALID else d16;
    }

    // =====================================================================
    // W3C Event Bubbling, Focus, Controls & Scroll Runtime
    // =====================================================================
    pub fn on(self: *Dom, node_id: u32, kind: EventKind, func: DomEventFn, userdata: ?*anyopaque) bool {
        if (node_id >= MAX_DOM_NODES or !self.nodes[node_id].used or func == null) return false;
        const n16: u16 = @intCast(node_id);
        var free_slot: ?usize = null;
        for (0..MAX_EVENTS_TOTAL) |i| {
            if (self.listeners[i].used and self.listeners[i].node_id == n16 and self.listeners[i].kind == @intFromEnum(kind)) {
                self.listeners[i].func = func;
                self.listeners[i].userdata = userdata;
                return true;
            }
            if (!self.listeners[i].used and free_slot == null) free_slot = i;
        }
        const s = free_slot orelse return false;
        self.listeners[s] = .{ .node_id = n16, .kind = @intFromEnum(kind), .func = func, .userdata = userdata, .used = true };
        return true;
    }

    pub fn off(self: *Dom, node_id: u32, kind: EventKind) void {
        if (node_id >= MAX_DOM_NODES) return;
        const n16: u16 = @intCast(node_id);
        for (0..MAX_EVENTS_TOTAL) |i| {
            if (self.listeners[i].used and self.listeners[i].node_id == n16 and self.listeners[i].kind == @intFromEnum(kind)) {
                self.listeners[i].used = false;
            }
        }
    }

    fn fireSingle(self: *Dom, node_id: u32, evt: *DomEvent) void {
        if (node_id >= MAX_DOM_NODES or !self.nodes[node_id].used) return;
        evt.current_target_id = node_id;
        const n16: u16 = @intCast(node_id);
        for (0..MAX_EVENTS_TOTAL) |i| {
            const l = self.listeners[i];
            if (l.used and l.node_id == n16 and l.kind == evt.kind) {
                if (l.func) |f| f(self, evt, l.userdata);
            }
        }
    }

    fn dispatchBubbling(self: *Dom, target_id: u32, evt: *DomEvent) void {
        if (target_id == DOM_INVALID or target_id >= MAX_DOM_NODES or !self.nodes[target_id].used) return;
        evt.target_id = target_id;
        var cur: u32 = target_id;
        var guard: usize = 0;
        while (cur != DOM_INVALID and cur < MAX_DOM_NODES and self.nodes[cur].used and guard < 64) : (guard += 1) {
            self.fireSingle(cur, evt);
            if (evt.stop_propagation) break;
            const p = self.nodes[cur].parent;
            cur = if (p == NO_NODE) DOM_INVALID else p;
        }
    }

    pub fn focusNode(self: *Dom, id: u32) void {
        const next_f = if (id != DOM_INVALID and self.isFocusable(id)) id else DOM_INVALID;
        if (self.focused_id == next_f) return;
        const prev = self.focused_id;
        self.focused_id = next_f;
        if (prev != DOM_INVALID) {
            var be = DomEvent{ .kind = @intFromEnum(EventKind.blur), .target_id = prev };
            self.fireSingle(prev, &be);
        }
        if (next_f != DOM_INVALID) {
            var fe = DomEvent{ .kind = @intFromEnum(EventKind.focus), .target_id = next_f };
            self.fireSingle(next_f, &fe);
        }
        self.dirty = true;
    }

    fn updateSliderFromX(self: *Dom, id: u32, x: f32) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return false;
        const node = &self.nodes[id];
        if (node.css_node_id == T.INVALID) return false;
        const box = self.css_tree.layouts[node.css_node_id].border_box;
        if (box.w <= 1.0) return false;
        var t = T.clamp01((x - box.x) / box.w);
        const span = @max(1e-5, node.range_max - node.range_min);
        var val = node.range_min + t * span;
        if (node.range_step > 1e-5) {
            val = node.range_min + @round((val - node.range_min) / node.range_step) * node.range_step;
            val = @max(node.range_min, @min(node.range_max, val));
        }
        t = (val - node.range_min) / span;
        if (@abs(val - node.value_f32) > 1e-5) {
            node.value_f32 = val;
            var ev = DomEvent{ .kind = @intFromEnum(EventKind.input), .x = x, .y = self.last_mouse_y, .value_f32 = val };
            self.dispatchBubbling(id, &ev);
            self.dirty = true;
            return true;
        }
        return false;
    }

    fn nodeMatchesHoverRuleOrListener(self: *const Dom, id: u32) bool {
        if (id == DOM_INVALID or id >= MAX_DOM_NODES or !self.nodes[id].used) return false;
        const hover_bit = @intFromEnum(T.StateFlags.hover);
        var cur: u32 = id;
        var guard: usize = 0;
        while (cur != DOM_INVALID and cur < MAX_DOM_NODES and self.nodes[cur].used and guard < 64) : (guard += 1) {
            const c16: u16 = @intCast(cur);
            for (0..MAX_EVENTS_TOTAL) |li| {
                const l = self.listeners[li];
                if (l.used and l.node_id == c16 and
                    (l.kind == @intFromEnum(EventKind.mouse_enter) or
                    l.kind == @intFromEnum(EventKind.mouse_leave) or
                    l.kind == @intFromEnum(EventKind.hover)))
                {
                    return true;
                }
            }
            const node = &self.nodes[cur];
            var sels: [MAX_CLASSES_PER_NODE + 2]u64 = undefined;
            var sc: usize = 0;
            sels[sc] = T.hashStr(tagName(node.tag));
            sc += 1;
            for (0..node.class_count) |ci| {
                sels[sc] = node.class_hashes[ci];
                sc += 1;
            }
            if (node.id_hash != 0) {
                sels[sc] = node.id_hash;
                sc += 1;
            }
            for (0..self.sheet.rule_count) |ri| {
                const r = &self.sheet.rules[ri];
                if ((r.state_mask & hover_bit) == 0) continue;
                var m1 = (r.selector_hash == 0);
                var m2 = (r.selector_hash2 == 0);
                for (sels[0..sc]) |sh| {
                    if (sh == r.selector_hash) m1 = true;
                    if (sh == r.selector_hash2) m2 = true;
                }
                if (m1 and m2) return true;
            }
            const p = node.parent;
            cur = if (p == NO_NODE) DOM_INVALID else p;
        }
        return false;
    }

    pub fn dispatchMouseMove(self: *Dom, x: f32, y: f32) bool {
        self.last_mouse_x = x;
        self.last_mouse_y = y;
        var changed = false;

        if (self.dragging_slider_id != DOM_INVALID) {
            if (self.updateSliderFromX(self.dragging_slider_id, x)) changed = true;
        }

        const hit = self.hitTest(x, y);
        if (hit != self.hovered_id) {
            const old = self.hovered_id;
            self.hovered_id = hit;
            if (old != DOM_INVALID) {
                var le = DomEvent{ .kind = @intFromEnum(EventKind.mouse_leave), .target_id = old, .x = x, .y = y };
                self.fireSingle(old, &le);
            }
            if (hit != DOM_INVALID) {
                var ee = DomEvent{ .kind = @intFromEnum(EventKind.mouse_enter), .target_id = hit, .x = x, .y = y };
                self.fireSingle(hit, &ee);
            }
            if (self.nodeMatchesHoverRuleOrListener(old) or self.nodeMatchesHoverRuleOrListener(hit)) {
                self.dirty = true;
                changed = true;
            }
        }
        if (hit != DOM_INVALID) {
            var he = DomEvent{ .kind = @intFromEnum(EventKind.hover), .x = x, .y = y };
            self.dispatchBubbling(hit, &he);
        }
        return changed;
    }

    pub fn dispatchMouseDown(self: *Dom, x: f32, y: f32) bool {
        self.last_mouse_x = x;
        self.last_mouse_y = y;
        const hit = self.hitTest(x, y);
        self.active_id = hit;

        // Focus nearest focusable ancestor (or clear focus)
        var f_cand = hit;
        while (f_cand != DOM_INVALID and !self.isFocusable(f_cand)) {
            const p = self.nodes[f_cand].parent;
            f_cand = if (p == NO_NODE) DOM_INVALID else p;
        }
        self.focusNode(f_cand);

        if (hit != DOM_INVALID and !self.nodes[hit].disabled) {
            var ev = DomEvent{ .kind = @intFromEnum(EventKind.mouse_down), .x = x, .y = y };
            self.dispatchBubbling(hit, &ev);
            if (!ev.prevent_default and self.nodes[hit].tag == .slider) {
                self.dragging_slider_id = hit;
                _ = self.updateSliderFromX(hit, x);
            }
            self.dirty = true;
            return true;
        }
        return false;
    }

    pub fn dispatchMouseUp(self: *Dom, x: f32, y: f32) bool {
        self.last_mouse_x = x;
        self.last_mouse_y = y;
        const prev_active = self.active_id;
        self.active_id = DOM_INVALID;
        self.dragging_slider_id = DOM_INVALID;

        const hit = self.hitTest(x, y);
        if (hit != DOM_INVALID) {
            var ue = DomEvent{ .kind = @intFromEnum(EventKind.mouse_up), .x = x, .y = y };
            self.dispatchBubbling(hit, &ue);
        }

        if (prev_active != DOM_INVALID and hit != DOM_INVALID and
            (hit == prev_active or self.isAncestorOf(prev_active, hit) or self.isAncestorOf(hit, prev_active)))
        {
            const click_target = if (self.nodes[prev_active].disabled) DOM_INVALID else prev_active;
            if (click_target != DOM_INVALID) {
                var ce = DomEvent{
                    .kind = @intFromEnum(EventKind.click),
                    .x = x,
                    .y = y,
                    .checked = self.nodes[click_target].checked,
                    .value_f32 = self.nodes[click_target].value_f32,
                };
                self.dispatchBubbling(click_target, &ce);
                if (!ce.prevent_default and (self.nodes[click_target].tag == .checkbox or self.nodes[click_target].tag == .switch_el)) {
                    self.nodes[click_target].checked = !self.nodes[click_target].checked;
                    var chg = DomEvent{
                        .kind = @intFromEnum(EventKind.change),
                        .x = x,
                        .y = y,
                        .checked = self.nodes[click_target].checked,
                    };
                    self.dispatchBubbling(click_target, &chg);
                }
            }
        }
        self.dirty = true;
        return true;
    }

    pub fn dispatchScroll(self: *Dom, x: f32, y: f32, dx: f32, dy: f32) bool {
        const hit = self.hitTest(x, y);
        var cur = if (hit != DOM_INVALID) hit else self.root_id;
        var guard: usize = 0;
        while (cur != DOM_INVALID and cur < MAX_DOM_NODES and self.nodes[cur].used and guard < 64) : (guard += 1) {
            const node = &self.nodes[cur];
            const cid = node.css_node_id;
            if (cid != T.INVALID and cid < self.css_tree.node_count) {
                const cs = &self.css_tree.computed[cid];
                const can_y = (cs.overflow_y == @intFromEnum(T.Overflow.scroll) or cs.overflow_y == @intFromEnum(T.Overflow.auto) or node.tag == .scroll);
                const can_x = (cs.overflow_x == @intFromEnum(T.Overflow.scroll) or cs.overflow_x == @intFromEnum(T.Overflow.auto));
                if (can_y or can_x) {
                    const cbox = self.css_tree.layouts[cid].content_box;
                    var cw: f32 = 0;
                    var ch: f32 = 0;
                    self.css_tree.getContentSize(cid, &cw, &ch);
                    const max_sx = @max(0.0, cw - cbox.w);
                    const max_sy = @max(0.0, ch - cbox.h);
                    const next_sx = if (can_x) @max(0.0, @min(max_sx, node.scroll_x - dx)) else node.scroll_x;
                    const next_sy = if (can_y) @max(0.0, @min(max_sy, node.scroll_y - dy)) else node.scroll_y;
                    if (@abs(next_sx - node.scroll_x) > 0.01 or @abs(next_sy - node.scroll_y) > 0.01 or max_sy > 0.5 or max_sx > 0.5) {
                        node.scroll_x = next_sx;
                        node.scroll_y = next_sy;
                        var se = DomEvent{ .kind = @intFromEnum(EventKind.scroll), .x = x, .y = y, .delta_x = dx, .delta_y = dy };
                        self.dispatchBubbling(cur, &se);
                        self.dirty = true;
                        return true;
                    }
                }
            }
            const p = node.parent;
            cur = if (p == NO_NODE) DOM_INVALID else p;
        }
        return false;
    }

    fn cycleFocus(self: *Dom, reverse: bool) void {
        var list: [MAX_DOM_NODES]u32 = undefined;
        var n: usize = 0;
        for (0..self.node_count) |i| {
            if (self.isFocusable(@intCast(i))) {
                list[n] = @intCast(i);
                n += 1;
            }
        }
        if (n == 0) return;
        var cur_idx: ?usize = null;
        for (0..n) |i| {
            if (list[i] == self.focused_id) {
                cur_idx = i;
                break;
            }
        }
        const next_idx: usize = if (cur_idx) |ci|
            (if (reverse) (if (ci == 0) n - 1 else ci - 1) else (ci + 1) % n)
        else
            (if (reverse) n - 1 else 0);
        self.focusNode(list[next_idx]);
    }

    pub fn dispatchKey(self: *Dom, key_code: u32, utf8_chars: []const u8, shift: bool) bool {
        if (key_code == 9) { // TAB
            self.cycleFocus(shift);
            return true;
        }
        const fid = self.focused_id;
        if (fid == DOM_INVALID or fid >= MAX_DOM_NODES or !self.nodes[fid].used) return false;

        var ke = DomEvent{ .kind = @intFromEnum(EventKind.key_down), .key_code = key_code, .shift = shift };
        self.dispatchBubbling(fid, &ke);
        if (ke.prevent_default) return true;

        const node = &self.nodes[fid];
        if (node.tag == .input or node.tag == .textarea) {
            if (key_code == 8) { // Backspace (UTF-8 grapheme cluster aware!)
                if (node.text_len > 0) {
                    const prev = utf8.prevCluster(node.text[0..node.text_len], node.text_len);
                    node.text_len = @intCast(prev);
                    node.text[prev] = 0;
                    var ie = DomEvent{ .kind = @intFromEnum(EventKind.input) };
                    self.dispatchBubbling(fid, &ie);
                    self.dirty = true;
                }
                return true;
            } else if (key_code == 13 and node.tag == .textarea) {
                if (node.text_len + 1 < TEXT_BUF_CAP) {
                    node.text[node.text_len] = '\n';
                    node.text_len += 1;
                    node.text[node.text_len] = 0;
                    var ie = DomEvent{ .kind = @intFromEnum(EventKind.input) };
                    self.dispatchBubbling(fid, &ie);
                    self.dirty = true;
                }
                return true;
            } else if (utf8_chars.len > 0 and utf8_chars[0] >= 0x20) {
                const avail = (TEXT_BUF_CAP - 1) - node.text_len;
                const add = @min(avail, utf8_chars.len);
                if (add > 0) {
                    @memcpy(node.text[node.text_len .. node.text_len + add], utf8_chars[0..add]);
                    node.text_len += @intCast(add);
                    node.text[node.text_len] = 0;
                    var ie = DomEvent{ .kind = @intFromEnum(EventKind.input) };
                    self.dispatchBubbling(fid, &ie);
                    self.dirty = true;
                }
                return true;
            }
        } else if (key_code == 13 or key_code == 32) { // Enter / Space activates button/checkbox/switch
            var ce = DomEvent{ .kind = @intFromEnum(EventKind.click), .checked = node.checked };
            self.dispatchBubbling(fid, &ce);
            if (!ce.prevent_default and (node.tag == .checkbox or node.tag == .switch_el)) {
                node.checked = !node.checked;
                var chg = DomEvent{ .kind = @intFromEnum(EventKind.change), .checked = node.checked };
                self.dispatchBubbling(fid, &chg);
            }
            self.dirty = true;
            return true;
        }
        return false;
    }

    // =====================================================================
    // Zero-GC Declarative HTML/UI Markup Parser (`mf_dom_mount_html`)
    // =====================================================================
    fn decodeHtmlText(raw: []const u8, preserve_ws: bool, out: []u8) usize {
        var w: usize = 0;
        var i: usize = 0;
        var last_was_ws = !preserve_ws;
        while (i < raw.len and w + 4 < out.len) {
            if (!preserve_ws and (raw[i] == ' ' or raw[i] == '\t' or raw[i] == '\n' or raw[i] == '\r')) {
                if (!last_was_ws) {
                    out[w] = ' ';
                    w += 1;
                    last_was_ws = true;
                }
                i += 1;
                continue;
            }
            last_was_ws = false;
            if (raw[i] == '&') {
                if (std.mem.startsWith(u8, raw[i..], "&amp;")) {
                    out[w] = '&';
                    w += 1;
                    i += 5;
                    continue;
                } else if (std.mem.startsWith(u8, raw[i..], "&lt;")) {
                    out[w] = '<';
                    w += 1;
                    i += 4;
                    continue;
                } else if (std.mem.startsWith(u8, raw[i..], "&gt;")) {
                    out[w] = '>';
                    w += 1;
                    i += 4;
                    continue;
                } else if (std.mem.startsWith(u8, raw[i..], "&quot;")) {
                    out[w] = '"';
                    w += 1;
                    i += 6;
                    continue;
                } else if (std.mem.startsWith(u8, raw[i..], "&#39;")) {
                    out[w] = '\'';
                    w += 1;
                    i += 5;
                    continue;
                } else if (std.mem.startsWith(u8, raw[i..], "&nbsp;")) {
                    out[w] = ' ';
                    w += 1;
                    i += 6;
                    continue;
                } else if (std.mem.startsWith(u8, raw[i..], "&mdash;")) {
                    out[w] = 0xE2;
                    out[w + 1] = 0x80;
                    out[w + 2] = 0x94;
                    w += 3;
                    i += 7;
                    continue;
                } else if (std.mem.startsWith(u8, raw[i..], "&ndash;")) {
                    out[w] = 0xE2;
                    out[w + 1] = 0x80;
                    out[w + 2] = 0x93;
                    w += 3;
                    i += 7;
                    continue;
                } else if (std.mem.startsWith(u8, raw[i..], "&ldquo;")) {
                    out[w] = 0xE2;
                    out[w + 1] = 0x80;
                    out[w + 2] = 0x9C;
                    w += 3;
                    i += 7;
                    continue;
                } else if (std.mem.startsWith(u8, raw[i..], "&rdquo;")) {
                    out[w] = 0xE2;
                    out[w + 1] = 0x80;
                    out[w + 2] = 0x9D;
                    w += 3;
                    i += 7;
                    continue;
                } else if (std.mem.startsWith(u8, raw[i..], "&hellip;")) {
                    out[w] = 0xE2;
                    out[w + 1] = 0x80;
                    out[w + 2] = 0xA6;
                    w += 3;
                    i += 8;
                    continue;
                }
            }
            out[w] = raw[i];
            w += 1;
            i += 1;
        }
        if (!preserve_ws and w > 0 and out[w - 1] == ' ') w -= 1;
        return w;
    }

    pub fn mountHtml(self: *Dom, parent_in: u32, html: []const u8) u32 {
        var stack: [64]u32 = undefined;
        var depth: usize = 0;
        var first_root: u32 = DOM_INVALID;
        if (parent_in != DOM_INVALID and parent_in < MAX_DOM_NODES and self.nodes[parent_in].used) {
            stack[0] = parent_in;
            depth = 1;
        }

        var p: usize = 0;
        while (p < html.len) {
            if (html[p] == '<') {
                // HTML comment <!-- ... -->
                if (std.mem.startsWith(u8, html[p..], "<!--")) {
                    const end_c = std.mem.indexOfPos(u8, html, p + 4, "-->") orelse html.len;
                    p = @min(html.len, end_c + 3);
                    continue;
                }
                // Closing tag </tag>
                if (p + 1 < html.len and html[p + 1] == '/') {
                    const gt = std.mem.indexOfScalarPos(u8, html, p + 2, '>') orelse html.len;
                    const close_name = trimWs(html[p + 2 .. gt]);
                    p = @min(html.len, gt + 1);
                    const min_d: usize = if (parent_in != DOM_INVALID) 1 else 0;
                    if (depth > min_d) {
                        // Pop matching tag (or top)
                        const top = stack[depth - 1];
                        if (eqIgnoreCase(tagName(self.nodes[top].tag), close_name) or depth > min_d) {
                            depth -= 1;
                        }
                    }
                    continue;
                }

                // Opening tag <tag attr="val" ...>
                const tag_start = p + 1;
                var i = tag_start;
                while (i < html.len and !isWs(html[i]) and html[i] != '>' and html[i] != '/') i += 1;
                const tname = html[tag_start..i];

                // Scan to closing '>' respecting quoted attribute values
                var in_q: u8 = 0;
                var gt = i;
                while (gt < html.len) : (gt += 1) {
                    const ch = html[gt];
                    if (in_q != 0) {
                        if (ch == in_q) in_q = 0;
                    } else if (ch == '"' or ch == '\'') {
                        in_q = ch;
                    } else if (ch == '>') {
                        break;
                    }
                }
                const self_closing = (gt > i and html[gt - 1] == '/') or
                    eqIgnoreCase(tname, "hr") or eqIgnoreCase(tname, "img") or
                    eqIgnoreCase(tname, "input") or eqIgnoreCase(tname, "checkbox") or
                    eqIgnoreCase(tname, "switch") or eqIgnoreCase(tname, "slider") or
                    eqIgnoreCase(tname, "br");
                const attr_slice = if (gt > i and html[gt - 1] == '/') html[i .. gt - 1] else html[i..gt];
                p = @min(html.len, gt + 1);

                // Embedded <style>...</style> stylesheet!
                if (eqIgnoreCase(tname, "style")) {
                    const close_st = std.mem.indexOfPos(u8, html, p, "</style>") orelse html.len;
                    _ = parser.parseStylesheet(html[p..close_st], &self.sheet, &self.animator, &self.kf_map);
                    p = @min(html.len, close_st + 8);
                    continue;
                }

                const tag = parseTagName(tname);
                const nid = self.createElement(tag);
                if (nid == DOM_INVALID) continue;
                if (depth > 0) {
                    _ = self.appendChild(stack[depth - 1], nid);
                } else if (first_root == DOM_INVALID) {
                    first_root = nid;
                    self.root_id = nid;
                }
                if (first_root == DOM_INVALID) first_root = nid;

                // Parse attributes
                var ap: usize = 0;
                while (ap < attr_slice.len) {
                    while (ap < attr_slice.len and isWs(attr_slice[ap])) ap += 1;
                    if (ap >= attr_slice.len) break;
                    const ks = ap;
                    while (ap < attr_slice.len and !isWs(attr_slice[ap]) and attr_slice[ap] != '=') ap += 1;
                    const key = attr_slice[ks..ap];
                    while (ap < attr_slice.len and isWs(attr_slice[ap])) ap += 1;
                    var val: []const u8 = "";
                    var has_val = false;
                    if (ap < attr_slice.len and attr_slice[ap] == '=') {
                        ap += 1;
                        has_val = true;
                        while (ap < attr_slice.len and isWs(attr_slice[ap])) ap += 1;
                        if (ap < attr_slice.len and (attr_slice[ap] == '"' or attr_slice[ap] == '\'')) {
                            const q = attr_slice[ap];
                            ap += 1;
                            const vs = ap;
                            while (ap < attr_slice.len and attr_slice[ap] != q) ap += 1;
                            val = attr_slice[vs..ap];
                            if (ap < attr_slice.len) ap += 1;
                        } else {
                            const vs = ap;
                            while (ap < attr_slice.len and !isWs(attr_slice[ap])) ap += 1;
                            val = attr_slice[vs..ap];
                        }
                    }

                    if (eqIgnoreCase(key, "id")) {
                        _ = self.setId(nid, val);
                    } else if (eqIgnoreCase(key, "class")) {
                        var cp: usize = 0;
                        while (cp < val.len) {
                            while (cp < val.len and isWs(val[cp])) cp += 1;
                            const cs = cp;
                            while (cp < val.len and !isWs(val[cp])) cp += 1;
                            if (cp > cs) _ = self.addClass(nid, val[cs..cp]);
                        }
                    } else if (eqIgnoreCase(key, "style")) {
                        _ = self.setInlineCss(nid, val);
                    } else if (eqIgnoreCase(key, "placeholder")) {
                        const pn = @min(val.len, self.nodes[nid].placeholder.len - 1);
                        @memcpy(self.nodes[nid].placeholder[0..pn], val[0..pn]);
                        self.nodes[nid].placeholder[pn] = 0;
                    } else if (eqIgnoreCase(key, "value")) {
                        if (tag == .slider or tag == .progress) {
                            self.nodes[nid].value_f32 = std.fmt.parseFloat(f32, val) catch 0.0;
                        } else {
                            _ = self.setText(nid, val);
                        }
                    } else if (eqIgnoreCase(key, "min")) {
                        self.nodes[nid].range_min = std.fmt.parseFloat(f32, val) catch 0.0;
                    } else if (eqIgnoreCase(key, "max")) {
                        self.nodes[nid].range_max = std.fmt.parseFloat(f32, val) catch 1.0;
                    } else if (eqIgnoreCase(key, "step")) {
                        self.nodes[nid].range_step = std.fmt.parseFloat(f32, val) catch 0.0;
                    } else if (eqIgnoreCase(key, "checked")) {
                        self.nodes[nid].checked = !has_val or !eqIgnoreCase(val, "false");
                    } else if (eqIgnoreCase(key, "disabled")) {
                        self.nodes[nid].disabled = !has_val or !eqIgnoreCase(val, "false");
                    } else if (eqIgnoreCase(key, "src") and tag == .img) {
                        if (self.img_resolver) |res_fn| {
                            var iw: f32 = 0;
                            var ih: f32 = 0;
                            const img_id = res_fn(val.ptr, val.len, &iw, &ih, self.img_resolver_ctx);
                            if (img_id != 0) {
                                self.nodes[nid].image_id = img_id;
                                self.nodes[nid].image_w = iw;
                                self.nodes[nid].image_h = ih;
                            }
                        }
                        _ = self.setAttr(nid, key, val);
                    } else {
                        _ = self.setAttr(nid, key, val);
                    }
                }

                if (!self_closing and depth < stack.len) {
                    stack[depth] = nid;
                    depth += 1;
                }
            } else {
                // Text run up to next '<'
                const next_lt = std.mem.indexOfScalarPos(u8, html, p, '<') orelse html.len;
                const raw = html[p..next_lt];
                p = next_lt;
                if (depth > 0) {
                    const cur = stack[depth - 1];
                    const preserve = (self.nodes[cur].tag == .pre or self.nodes[cur].tag == .textarea);
                    var decoded: [TEXT_BUF_CAP]u8 = undefined;
                    const dn = decodeHtmlText(raw, preserve, &decoded);
                    if (dn > 0) {
                        const node = &self.nodes[cur];
                        const avail = (TEXT_BUF_CAP - 1) - node.text_len;
                        const add = @min(avail, dn);
                        if (add > 0) {
                            @memcpy(node.text[node.text_len .. node.text_len + add], decoded[0..add]);
                            node.text_len += @intCast(add);
                            node.text[node.text_len] = 0;
                        }
                    }
                }
            }
        }
        self.dirty = true;
        return first_root;
    }
};

fn isWs(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r';
}

fn trimWs(s: []const u8) []const u8 {
    var a: usize = 0;
    var b: usize = s.len;
    while (a < b and isWs(s[a])) a += 1;
    while (b > a and isWs(s[b - 1])) b -= 1;
    return s[a..b];
}

fn eqIgnoreCase(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |ca, cb| {
        const la = if (ca >= 'A' and ca <= 'Z') ca + 32 else ca;
        const lb = if (cb >= 'A' and cb <= 'Z') cb + 32 else cb;
        if (la != lb) return false;
    }
    return true;
}

fn cstrSlice(ptr: ?[*:0]const u8) []const u8 {
    const p = ptr orelse return "";
    return std.mem.span(p);
}

// =========================================================================
// C-ABI Exports (mf_dom_*)
// =========================================================================
export fn mf_dom_create() ?*Dom {
    const d = c_alloc.create(Dom) catch return null;
    d.init();
    return d;
}
export fn mf_dom_destroy(d_opt: ?*Dom) void {
    const d = d_opt orelse return;
    c_alloc.destroy(d);
}
export fn mf_dom_clear(d_opt: ?*Dom) void {
    if (d_opt) |d| d.clear();
}
export fn mf_dom_load_css(d_opt: ?*Dom, css_ptr: ?[*]const u8, len: usize) u32 {
    const d = d_opt orelse return 0;
    const p = css_ptr orelse return 0;
    d.dirty = true;
    return parser.parseStylesheet(p[0..len], &d.sheet, &d.animator, &d.kf_map);
}
export fn mf_dom_set_image_resolver(d_opt: ?*Dom, fn_ptr: DomImageResolverFn, ctx: ?*anyopaque) void {
    const d = d_opt orelse return;
    d.img_resolver = fn_ptr;
    d.img_resolver_ctx = ctx;
}
export fn mf_dom_set_measure_hook(d_opt: ?*Dom, fn_ptr: DomMeasureHookFn, ctx: ?*anyopaque) void {
    const d = d_opt orelse return;
    d.measure_hook = fn_ptr;
    d.measure_hook_ctx = ctx;
}
export fn mf_dom_mount_html(d_opt: ?*Dom, parent_id: u32, html_ptr: ?[*]const u8, len: usize) u32 {
    const d = d_opt orelse return DOM_INVALID;
    const p = html_ptr orelse return DOM_INVALID;
    return d.mountHtml(parent_id, p[0..len]);
}
export fn mf_dom_create_element(d_opt: ?*Dom, tag_raw: u32) u32 {
    const d = d_opt orelse return DOM_INVALID;
    return d.createElement(T.enumFromU32(DomTag, tag_raw, .div));
}
export fn mf_dom_append_child(d_opt: ?*Dom, parent_id: u32, child_id: u32) bool {
    const d = d_opt orelse return false;
    return d.appendChild(parent_id, child_id);
}
export fn mf_dom_insert_before(d_opt: ?*Dom, parent_id: u32, child_id: u32, ref_id: u32) bool {
    const d = d_opt orelse return false;
    return d.insertBefore(parent_id, child_id, ref_id);
}
export fn mf_dom_remove_node(d_opt: ?*Dom, node_id: u32) bool {
    const d = d_opt orelse return false;
    return d.removeNode(node_id);
}
export fn mf_dom_root(d_opt: ?*const Dom) u32 {
    const d = d_opt orelse return DOM_INVALID;
    return d.root_id;
}
export fn mf_dom_node_count(d_opt: ?*const Dom) u32 {
    const d = d_opt orelse return 0;
    return d.node_count;
}
export fn mf_dom_get_tag(d_opt: ?*const Dom, id: u32) u32 {
    const d = d_opt orelse return 0;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return 0;
    return @intFromEnum(d.nodes[id].tag);
}
export fn mf_dom_parent(d_opt: ?*const Dom, id: u32) u32 {
    const d = d_opt orelse return DOM_INVALID;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return DOM_INVALID;
    const p = d.nodes[id].parent;
    return if (p == NO_NODE) DOM_INVALID else p;
}
export fn mf_dom_first_child(d_opt: ?*const Dom, id: u32) u32 {
    const d = d_opt orelse return DOM_INVALID;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return DOM_INVALID;
    const c = d.nodes[id].first_child;
    return if (c == NO_NODE) DOM_INVALID else c;
}
export fn mf_dom_next_sibling(d_opt: ?*const Dom, id: u32) u32 {
    const d = d_opt orelse return DOM_INVALID;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return DOM_INVALID;
    const s = d.nodes[id].next_sibling;
    return if (s == NO_NODE) DOM_INVALID else s;
}
export fn mf_dom_set_id(d_opt: ?*Dom, id: u32, id_str: ?[*:0]const u8) bool {
    const d = d_opt orelse return false;
    return d.setId(id, cstrSlice(id_str));
}
export fn mf_dom_get_id(d_opt: ?*const Dom, id: u32) ?[*:0]const u8 {
    const d = d_opt orelse return null;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return null;
    return @ptrCast(&d.nodes[id].id_str[0]);
}
export fn mf_dom_add_class(d_opt: ?*Dom, id: u32, cls: ?[*:0]const u8) bool {
    const d = d_opt orelse return false;
    return d.addClass(id, cstrSlice(cls));
}
export fn mf_dom_remove_class(d_opt: ?*Dom, id: u32, cls: ?[*:0]const u8) bool {
    const d = d_opt orelse return false;
    return d.removeClass(id, cstrSlice(cls));
}
export fn mf_dom_toggle_class(d_opt: ?*Dom, id: u32, cls: ?[*:0]const u8) bool {
    const d = d_opt orelse return false;
    const s = cstrSlice(cls);
    if (d.hasClass(id, s)) {
        _ = d.removeClass(id, s);
        return false;
    } else {
        _ = d.addClass(id, s);
        return true;
    }
}
export fn mf_dom_has_class(d_opt: ?*const Dom, id: u32, cls: ?[*:0]const u8) bool {
    const d = d_opt orelse return false;
    return d.hasClass(id, cstrSlice(cls));
}
export fn mf_dom_set_attr(d_opt: ?*Dom, id: u32, k: ?[*:0]const u8, v: ?[*:0]const u8) bool {
    const d = d_opt orelse return false;
    return d.setAttr(id, cstrSlice(k), cstrSlice(v));
}
export fn mf_dom_get_attr(d_opt: ?*const Dom, id: u32, k: ?[*:0]const u8) ?[*:0]const u8 {
    const d = d_opt orelse return null;
    return d.getAttr(id, cstrSlice(k));
}
export fn mf_dom_set_text(d_opt: ?*Dom, id: u32, utf8_ptr: ?[*]const u8, len: usize) bool {
    const d = d_opt orelse return false;
    const s: []const u8 = if (utf8_ptr) |p| p[0..len] else "";
    return d.setText(id, s);
}
export fn mf_dom_get_text(d_opt: ?*const Dom, id: u32, out_len: ?*usize) ?[*:0]const u8 {
    const d = d_opt orelse return null;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) {
        if (out_len) |ol| ol.* = 0;
        return null;
    }
    if (out_len) |ol| ol.* = d.nodes[id].text_len;
    return @ptrCast(&d.nodes[id].text[0]);
}
export fn mf_dom_set_inline_css(d_opt: ?*Dom, id: u32, css_ptr: ?[*]const u8, len: usize) bool {
    const d = d_opt orelse return false;
    const p = css_ptr orelse return false;
    return d.setInlineCss(id, p[0..len]);
}
export fn mf_dom_set_style(d_opt: ?*Dom, id: u32, st_opt: ?*const T.CssStyle) bool {
    const d = d_opt orelse return false;
    const st = st_opt orelse return false;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return false;
    d.nodes[id].inline_style = st.*;
    d.nodes[id].has_inline_style = true;
    d.dirty = true;
    return true;
}
export fn mf_dom_set_image(d_opt: ?*Dom, id: u32, img_id: u32, w: f32, h: f32) bool {
    const d = d_opt orelse return false;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return false;
    d.nodes[id].image_id = img_id;
    d.nodes[id].image_w = w;
    d.nodes[id].image_h = h;
    d.dirty = true;
    return true;
}
export fn mf_dom_add_grid_area(d_opt: ?*Dom, id: u32, name: ?[*:0]const u8, cs: u16, ce: u16, rs: u16, re: u16) bool {
    const d = d_opt orelse return false;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used or d.area_count >= MAX_AREAS_PER_DOM) return false;
    const h = T.hashCStr(name);
    if (h == 0) return false;
    d.areas[d.area_count] = .{ .node_id = @intCast(id), .name_hash = h, .cs = cs, .ce = ce, .rs = rs, .re = re };
    d.area_count += 1;
    d.dirty = true;
    return true;
}
export fn mf_dom_set_value_str(d_opt: ?*Dom, id: u32, utf8_ptr: ?[*]const u8, len: usize) bool {
    return mf_dom_set_text(d_opt, id, utf8_ptr, len);
}
export fn mf_dom_get_value_str(d_opt: ?*const Dom, id: u32, out_len: ?*usize) ?[*:0]const u8 {
    return mf_dom_get_text(d_opt, id, out_len);
}
export fn mf_dom_set_placeholder(d_opt: ?*Dom, id: u32, ph: ?[*:0]const u8) bool {
    const d = d_opt orelse return false;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return false;
    const s = cstrSlice(ph);
    const n = @min(s.len, d.nodes[id].placeholder.len - 1);
    @memcpy(d.nodes[id].placeholder[0..n], s[0..n]);
    d.nodes[id].placeholder[n] = 0;
    d.dirty = true;
    return true;
}
export fn mf_dom_get_placeholder(d_opt: ?*const Dom, id: u32) ?[*:0]const u8 {
    const d = d_opt orelse return null;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return null;
    return @ptrCast(&d.nodes[id].placeholder[0]);
}
export fn mf_dom_set_value_f32(d_opt: ?*Dom, id: u32, val: f32) bool {
    const d = d_opt orelse return false;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return false;
    d.nodes[id].value_f32 = T.finiteOr(val, 0.0);
    d.dirty = true;
    return true;
}
export fn mf_dom_get_value_f32(d_opt: ?*const Dom, id: u32) f32 {
    const d = d_opt orelse return 0.0;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return 0.0;
    return d.nodes[id].value_f32;
}
export fn mf_dom_set_range(d_opt: ?*Dom, id: u32, mn: f32, mx: f32, step: f32) bool {
    const d = d_opt orelse return false;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return false;
    d.nodes[id].range_min = T.finiteOr(mn, 0.0);
    d.nodes[id].range_max = @max(d.nodes[id].range_min + 1e-4, T.finiteOr(mx, 1.0));
    d.nodes[id].range_step = @max(0.0, T.finiteOr(step, 0.0));
    d.dirty = true;
    return true;
}
export fn mf_dom_get_range(d_opt: ?*const Dom, id: u32, out_min: ?*f32, out_max: ?*f32, out_step: ?*f32) bool {
    const d = d_opt orelse return false;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return false;
    if (out_min) |p| p.* = d.nodes[id].range_min;
    if (out_max) |p| p.* = d.nodes[id].range_max;
    if (out_step) |p| p.* = d.nodes[id].range_step;
    return true;
}
export fn mf_dom_set_checked(d_opt: ?*Dom, id: u32, chk: bool) bool {
    const d = d_opt orelse return false;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return false;
    d.nodes[id].checked = chk;
    d.dirty = true;
    return true;
}
export fn mf_dom_is_checked(d_opt: ?*const Dom, id: u32) bool {
    const d = d_opt orelse return false;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return false;
    return d.nodes[id].checked;
}
export fn mf_dom_set_disabled(d_opt: ?*Dom, id: u32, dis: bool) bool {
    const d = d_opt orelse return false;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return false;
    d.nodes[id].disabled = dis;
    d.dirty = true;
    return true;
}
export fn mf_dom_is_disabled(d_opt: ?*const Dom, id: u32) bool {
    const d = d_opt orelse return false;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return false;
    return d.nodes[id].disabled;
}
export fn mf_dom_set_scroll(d_opt: ?*Dom, id: u32, sx: f32, sy: f32) void {
    const d = d_opt orelse return;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return;
    d.nodes[id].scroll_x = @max(0.0, T.finiteOr(sx, 0.0));
    d.nodes[id].scroll_y = @max(0.0, T.finiteOr(sy, 0.0));
    d.dirty = true;
}
export fn mf_dom_get_scroll(d_opt: ?*const Dom, id: u32, out_sx: ?*f32, out_sy: ?*f32) void {
    const d = d_opt orelse return;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return;
    if (out_sx) |p| p.* = d.nodes[id].scroll_x;
    if (out_sy) |p| p.* = d.nodes[id].scroll_y;
}
export fn mf_dom_get_state_flags(d_opt: ?*const Dom, id: u32) u32 {
    const d = d_opt orelse return 0;
    return d.stateFlags(id);
}
export fn mf_dom_get_by_id(d_opt: ?*const Dom, id_str: ?[*:0]const u8) u32 {
    const d = d_opt orelse return DOM_INVALID;
    const s = cstrSlice(id_str);
    if (s.len == 0) return DOM_INVALID;
    var buf: [SHORT_STR_CAP + 2]u8 = undefined;
    var slice: []const u8 = s;
    if (s[0] != '#') {
        const n = @min(s.len, SHORT_STR_CAP);
        buf[0] = '#';
        @memcpy(buf[1 .. 1 + n], s[0..n]);
        slice = buf[0 .. 1 + n];
    }
    var out: [1]u32 = undefined;
    return if (d.querySelectorAll(slice, &out) > 0) out[0] else DOM_INVALID;
}
export fn mf_dom_query_selector(d_opt: ?*const Dom, sel: ?[*:0]const u8) u32 {
    const d = d_opt orelse return DOM_INVALID;
    var out: [1]u32 = undefined;
    return if (d.querySelectorAll(cstrSlice(sel), &out) > 0) out[0] else DOM_INVALID;
}
export fn mf_dom_query_selector_all(d_opt: ?*const Dom, sel: ?[*:0]const u8, out_ptr: ?[*]u32, max_out: u32) u32 {
    const d = d_opt orelse return 0;
    const op = out_ptr orelse return 0;
    return d.querySelectorAll(cstrSlice(sel), op[0..max_out]);
}
export fn mf_dom_on(d_opt: ?*Dom, id: u32, kind_raw: u32, fn_ptr: DomEventFn, ud: ?*anyopaque) bool {
    const d = d_opt orelse return false;
    return d.on(id, T.enumFromU32(EventKind, kind_raw, .click), fn_ptr, ud);
}
export fn mf_dom_off(d_opt: ?*Dom, id: u32, kind_raw: u32) void {
    const d = d_opt orelse return;
    d.off(id, T.enumFromU32(EventKind, kind_raw, .click));
}
export fn mf_dom_focus(d_opt: ?*Dom, id: u32) void {
    if (d_opt) |d| d.focusNode(id);
}
export fn mf_dom_focused_node(d_opt: ?*const Dom) u32 {
    const d = d_opt orelse return DOM_INVALID;
    return d.focused_id;
}
export fn mf_dom_hovered_node(d_opt: ?*const Dom) u32 {
    const d = d_opt orelse return DOM_INVALID;
    return d.hovered_id;
}
export fn mf_dom_dispatch_mouse_move(d_opt: ?*Dom, x: f32, y: f32) bool {
    const d = d_opt orelse return false;
    return d.dispatchMouseMove(x, y);
}
export fn mf_dom_dispatch_mouse_down(d_opt: ?*Dom, x: f32, y: f32) bool {
    const d = d_opt orelse return false;
    return d.dispatchMouseDown(x, y);
}
export fn mf_dom_dispatch_mouse_up(d_opt: ?*Dom, x: f32, y: f32) bool {
    const d = d_opt orelse return false;
    return d.dispatchMouseUp(x, y);
}
export fn mf_dom_dispatch_scroll(d_opt: ?*Dom, x: f32, y: f32, dx: f32, dy: f32) bool {
    const d = d_opt orelse return false;
    return d.dispatchScroll(x, y, dx, dy);
}
export fn mf_dom_dispatch_key(d_opt: ?*Dom, key_code: u32, utf8_ptr: ?[*]const u8, len: usize, shift: bool) bool {
    const d = d_opt orelse return false;
    const s: []const u8 = if (utf8_ptr) |p| p[0..len] else "";
    return d.dispatchKey(key_code, s, shift);
}
export fn mf_dom_set_env(d_opt: ?*Dom, env: T.CssEnv) void {
    if (d_opt) |d| {
        const changed = (@abs(d.env.viewport_w - env.viewport_w) > 1e-4) or
            (@abs(d.env.viewport_h - env.viewport_h) > 1e-4) or
            (@abs(d.env.backing_scale - env.backing_scale) > 1e-4) or
            (@abs(d.env.root_font_size - env.root_font_size) > 1e-4) or
            (d.env.dark_mode != env.dark_mode) or
            (d.env.reduced_motion != env.reduced_motion) or
            (d.env.high_contrast != env.high_contrast);
        d.env = env;
        if (changed) d.dirty = true;
    }
}
export fn mf_dom_update_and_layout(d_opt: ?*Dom, w: f32, h: f32, dt: f32) bool {
    const d = d_opt orelse return false;
    return d.updateAndLayout(w, h, dt);
}
export fn mf_dom_update_and_layout_in_rect(d_opt: ?*Dom, ox: f32, oy: f32, w: f32, h: f32, dt: f32) bool {
    const d = d_opt orelse return false;
    return d.updateAndLayoutInRect(ox, oy, w, h, dt);
}
export fn mf_dom_get_layout(d_opt: ?*const Dom, id: u32) T.CssLayoutResult {
    const d = d_opt orelse return .{};
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return .{};
    const cid = d.nodes[id].css_node_id;
    if (cid == T.INVALID or cid >= d.css_tree.node_count) return .{};
    return d.css_tree.layouts[cid];
}
export fn mf_dom_hit_test(d_opt: ?*const Dom, x: f32, y: f32) u32 {
    const d = d_opt orelse return DOM_INVALID;
    return d.hitTest(x, y);
}
export fn mf_dom_get_css_tree(d_opt: ?*Dom) ?*grid.CssTree {
    const d = d_opt orelse return null;
    return &d.css_tree;
}
export fn mf_dom_get_animator(d_opt: ?*Dom) ?*T.CssAnimator {
    const d = d_opt orelse return null;
    return &d.animator;
}
export fn mf_dom_get_stylesheet(d_opt: ?*Dom) ?*T.CssStyleSheet {
    const d = d_opt orelse return null;
    return &d.sheet;
}
export fn mf_dom_css_node_for_dom(d_opt: ?*const Dom, id: u32) u32 {
    const d = d_opt orelse return T.INVALID;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return T.INVALID;
    return d.nodes[id].css_node_id;
}
export fn mf_dom_dom_node_for_css(d_opt: ?*const Dom, cid: u32) u32 {
    const d = d_opt orelse return DOM_INVALID;
    if (cid >= T.MAX_NODES) return DOM_INVALID;
    const did = d.css_to_dom[cid];
    return if (did == NO_NODE) DOM_INVALID else did;
}

// =========================================================================
// Unit Tests
// =========================================================================
var g_click_count: u32 = 0;
fn onTestClick(_: ?*Dom, _: ?*DomEvent, _: ?*anyopaque) callconv(.c) void {
    g_click_count += 1;
}

test "Retained HTML DOM mounts markup + <style>, auto-wraps overflowing text, and dispatches bubbled clicks" {
    const dom = mf_dom_create() orelse return error.OutOfMemory;
    defer mf_dom_destroy(dom);

    const html =
        \\<style>
        \\  :root { --bg: #0f172a; --card: #1e293b; }
        \\  .app { display: grid; grid-template-columns: 200px 1fr; gap: 16px; padding: 16px; background: var(--bg); }
        \\  .panel { background: var(--card); padding: 12px; border-radius: 12px; }
        \\  .pill { display: inline-block; width: 70px; height: 24px; margin: 4px; }
        \\</style>
        \\<div id="app" class="app">
        \\  <aside class="panel">
        \\    <p id="wrap-p">This long paragraph will automatically wrap onto multiple lines inside a 200px column including Supercalifragilisticexpialidocious!</p>
        \\  </aside>
        \\  <main class="panel" id="main">
        \\    <div id="tags" style="width: 170px;">
        \\      <badge class="pill">One</badge>
        \\      <badge class="pill">Two</badge>
        \\      <badge class="pill">Three</badge>
        \\    </div>
        \\    <button id="go">Launch</button>
        \\    <switch id="sw" checked />
        \\    <input id="name" placeholder="Type name" />
        \\  </main>
        \\</div>
    ;

    const root = dom.mountHtml(DOM_INVALID, html);
    try std.testing.expect(root != DOM_INVALID);
    _ = dom.updateAndLayout(640.0, 480.0, 1.0 / 60.0);

    // 1. Overflowing text in 200px column automatically wrapped onto >= 4 lines!
    const p_id = mf_dom_get_by_id(dom, "wrap-p");
    try std.testing.expect(p_id != DOM_INVALID);
    const p_lr = mf_dom_get_layout(dom, p_id);
    try std.testing.expect(p_lr.border_box.h >= 75.0);

    // 2. Inline-block badges overflow 170px container -> 3rd badge automatically shifted to row 2!
    var badges: [8]u32 = undefined;
    const bn = dom.querySelectorAll(".pill", &badges);
    try std.testing.expectEqual(@as(u32, 3), bn);
    const b0 = mf_dom_get_layout(dom, badges[0]).border_box;
    const b1 = mf_dom_get_layout(dom, badges[1]).border_box;
    const b2 = mf_dom_get_layout(dom, badges[2]).border_box;
    try std.testing.expectApproxEqAbs(b0.y, b1.y, 1.0); // Same row
    try std.testing.expect(b2.y >= b0.y + b0.h); // Shifted cleanly to next line!

    // 3. Click event bubbling + switch toggle + keyboard text input
    g_click_count = 0;
    const main_id = mf_dom_get_by_id(dom, "main");
    const btn_id = mf_dom_get_by_id(dom, "go");
    const sw_id = mf_dom_get_by_id(dom, "sw");
    const inp_id = mf_dom_get_by_id(dom, "name");
    try std.testing.expect(dom.on(main_id, .click, &onTestClick, null));

    const btn_box = mf_dom_get_layout(dom, btn_id).border_box;
    _ = dom.dispatchMouseDown(btn_box.x + 10, btn_box.y + 10);
    _ = dom.dispatchMouseUp(btn_box.x + 10, btn_box.y + 10);
    try std.testing.expectEqual(@as(u32, 1), g_click_count); // Bubbled from button -> main!

    const sw_box = mf_dom_get_layout(dom, sw_id).border_box;
    try std.testing.expect(dom.nodes[sw_id].checked == true);
    _ = dom.dispatchMouseDown(sw_box.x + 10, sw_box.y + 10);
    _ = dom.dispatchMouseUp(sw_box.x + 10, sw_box.y + 10);
    try std.testing.expect(dom.nodes[sw_id].checked == false);

    dom.focusNode(inp_id);
    _ = dom.dispatchKey(0, "Hi!", false);
    _ = dom.dispatchKey(8, "", false); // Backspace
    try std.testing.expectEqualStrings("Hi", dom.nodes[inp_id].text[0..dom.nodes[inp_id].text_len]);
}
