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
const NO_POOL: u16 = 0xFFFF;
const MAX_CLASSES_PER_NODE: usize = 8;
const MAX_EVENTS_TOTAL: usize = 256;
const MAX_AREAS_PER_DOM: usize = 64;
const TEXT_BUF_CAP: usize = 512;
const SMALL_TEXT_CAP: usize = 64;
const SHORT_STR_CAP: usize = 48;
const PLACEHOLDER_CAP: usize = 64;
const ATTR_KEY_CAP: usize = 24;
const ATTR_VAL_CAP: usize = 64;

// Compact deterministic slab capacities (Slab 0 lives inline inside `Dom`;
// overflow slabs allocate lazily at most once and are reused across `clear()`).
const INLINE_SLAB_SHIFT = 3;
const INLINE_SLAB_SIZE: usize = 1 << INLINE_SLAB_SHIFT; // 8 inline styles (~32.5 KB)
const MAX_INLINE_SLABS: usize = MAX_DOM_NODES / INLINE_SLAB_SIZE; // 64 * 8 = 512

const SMALL_TEXT_SLAB_SHIFT = 7;
const SMALL_TEXT_SLAB_SIZE: usize = 1 << SMALL_TEXT_SLAB_SHIFT; // 128 * 64B = 8 KB
const MAX_SMALL_TEXT_SLABS: usize = MAX_DOM_NODES / SMALL_TEXT_SLAB_SIZE; // 4 * 128 = 512

const LARGE_TEXT_SLAB_SHIFT = 4;
const LARGE_TEXT_SLAB_SIZE: usize = 1 << LARGE_TEXT_SLAB_SHIFT; // 16 * 512B = 8 KB
const MAX_LARGE_TEXT_SLABS: usize = MAX_DOM_NODES / LARGE_TEXT_SLAB_SIZE; // 32 * 16 = 512
const LARGE_TEXT_BIT: u16 = 0x8000;
const TEXT_SLOT_MASK: u16 = 0x7FFF;

const ID_SLAB_SHIFT = 7;
const ID_SLAB_SIZE: usize = 1 << ID_SLAB_SHIFT; // 128 * 48B = 6 KB
const MAX_ID_SLABS: usize = MAX_DOM_NODES / ID_SLAB_SIZE; // 4 * 128 = 512

const PH_SLAB_SHIFT = 5;
const PH_SLAB_SIZE: usize = 1 << PH_SLAB_SHIFT; // 32 * 64B = 2 KB
const MAX_PH_SLABS: usize = MAX_DOM_NODES / PH_SLAB_SIZE; // 16 * 32 = 512

const ATTR_SLAB_SHIFT = 7;
const ATTR_SLAB_SIZE: usize = 1 << ATTR_SLAB_SHIFT; // 128 * 92B = 11.5 KB
const MAX_ATTR_SLABS: usize = 8; // 8 * 128 = 1024 total attributes
const MAX_ATTR_POOL: usize = ATTR_SLAB_SIZE * MAX_ATTR_SLABS;

const EMPTY_CSTR: [1:0]u8 = .{0};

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

comptime {
    if (@sizeOf(DomEvent) != 44) @compileError("DomEvent ABI size mismatch with include/mf_dom.h");
}

pub const DomEventFn = ?*const fn (?*Dom, ?*DomEvent, ?*anyopaque) callconv(.c) void;
pub const DomImageResolverFn = ?*const fn ([*]const u8, usize, *f32, *f32, ?*anyopaque) callconv(.c) u32;
pub const DomMeasureHookFn = ?*const fn (*grid.CssTree, u32, u32, ?*anyopaque) callconv(.c) void;

const InlineStyleSlot = struct {
    style: T.CssStyle = T.styleDefault(),
    sub_mask: u128 = 0,
    used: bool = false,
};

const AttrPoolEntry = struct {
    key: [ATTR_KEY_CAP]u8 = @splat(0),
    val: [ATTR_VAL_CAP]u8 = @splat(0),
    next: u16 = NO_POOL,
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

/// Compact cache-friendly DOM node (~152 bytes vs 5,520 bytes previously — 36x smaller!).
/// Text, inline styles, IDs, placeholders, and attributes live in deterministic zero-GC pools.
pub const DomNode = struct {
    class_hashes: [MAX_CLASSES_PER_NODE]u64 = @splat(0),
    id_hash: u64 = 0,
    user_key: u64 = 0,

    value_f32: f32 = 0.0,
    range_min: f32 = 0.0,
    range_max: f32 = 1.0,
    range_step: f32 = 0.0,
    scroll_x: f32 = 0.0,
    scroll_y: f32 = 0.0,
    image_id: u32 = 0,
    image_w: f32 = 0.0,
    image_h: f32 = 0.0,

    parent: u16 = NO_NODE,
    first_child: u16 = NO_NODE,
    last_child: u16 = NO_NODE,
    prev_sibling: u16 = NO_NODE,
    next_sibling: u16 = NO_NODE,
    css_node_id: u16 = NO_NODE,

    inline_style_idx: u16 = NO_POOL,
    text_slot: u16 = NO_POOL,
    text_len: u16 = 0,
    id_slot: u16 = NO_POOL,
    placeholder_slot: u16 = NO_POOL,
    attr_head: u16 = NO_POOL,

    tag: u8 = @intFromEnum(DomTag.div),
    class_count: u8 = 0,
    used: bool = false,
    checked: bool = false,
    disabled: bool = false,

    inline fn tagEnum(self: *const DomNode) DomTag {
        return T.enumFromU32(DomTag, self.tag, .div);
    }
};

pub const Dom = struct {
    nodes: [MAX_DOM_NODES]DomNode = @splat(.{}),
    node_count: u32 = 0,
    live_node_count: u32 = 0,
    root_id: u32 = DOM_INVALID,
    next_user_key: u64 = 1,

    // Deterministic zero-GC slabbed pools (Slab 0 inline; overflow slabs lazy & reused on clear)
    inline_styles_inline: [INLINE_SLAB_SIZE]InlineStyleSlot = @splat(.{}),
    inline_styles_overflow: [MAX_INLINE_SLABS - 1]?*[INLINE_SLAB_SIZE]InlineStyleSlot = @splat(null),

    small_text_inline: [SMALL_TEXT_SLAB_SIZE][SMALL_TEXT_CAP]u8 = @splat(@splat(0)),
    small_text_overflow: [MAX_SMALL_TEXT_SLABS - 1]?*[SMALL_TEXT_SLAB_SIZE][SMALL_TEXT_CAP]u8 = @splat(null),
    small_text_used: [MAX_DOM_NODES]u8 = @splat(0),

    large_text_inline: [LARGE_TEXT_SLAB_SIZE][TEXT_BUF_CAP]u8 = @splat(@splat(0)),
    large_text_overflow: [MAX_LARGE_TEXT_SLABS - 1]?*[LARGE_TEXT_SLAB_SIZE][TEXT_BUF_CAP]u8 = @splat(null),
    large_text_used: [MAX_DOM_NODES]u8 = @splat(0),

    id_inline: [ID_SLAB_SIZE][SHORT_STR_CAP]u8 = @splat(@splat(0)),
    id_overflow: [MAX_ID_SLABS - 1]?*[ID_SLAB_SIZE][SHORT_STR_CAP]u8 = @splat(null),
    id_used: [MAX_DOM_NODES]u8 = @splat(0),

    ph_inline: [PH_SLAB_SIZE][PLACEHOLDER_CAP]u8 = @splat(@splat(0)),
    ph_overflow: [MAX_PH_SLABS - 1]?*[PH_SLAB_SIZE][PLACEHOLDER_CAP]u8 = @splat(null),
    ph_used: [MAX_DOM_NODES]u8 = @splat(0),

    attr_inline: [ATTR_SLAB_SIZE]AttrPoolEntry = @splat(.{}),
    attr_overflow: [MAX_ATTR_SLABS - 1]?*[ATTR_SLAB_SIZE]AttrPoolEntry = @splat(null),

    listeners: [MAX_EVENTS_TOTAL]EventListener = @splat(.{}),
    areas: [MAX_AREAS_PER_DOM]DomGridAreaRec = @splat(.{}),
    area_count: u32 = 0,

    css_to_dom: [T.MAX_NODES]u16 = @splat(NO_NODE),

    sheet: T.CssStyleSheet = undefined,
    kf_map: parser.KfNameMap = .{},
    animator: ?*T.CssAnimator = null, // Lazily allocated only if animations/transitions are used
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
        self.inline_styles_overflow = @splat(null);
        self.small_text_overflow = @splat(null);
        self.large_text_overflow = @splat(null);
        self.id_overflow = @splat(null);
        self.ph_overflow = @splat(null);
        self.attr_overflow = @splat(null);
        self.animator = null;
        self.img_resolver = null;
        self.img_resolver_ctx = null;
        self.measure_hook = null;
        self.measure_hook_ctx = null;
        self.env = T.envDefault(1280.0, 800.0);
        self.css_tree.init();
        self.resetStateKeepSlabs();
    }

    pub fn deinit(self: *Dom) void {
        if (self.animator) |an| {
            c_alloc.destroy(an);
            self.animator = null;
        }
        self.css_tree.deinit();
        for (&self.inline_styles_overflow) |*s| {
            if (s.*) |p| { c_alloc.destroy(p); s.* = null; }
        }
        for (&self.small_text_overflow) |*s| {
            if (s.*) |p| { c_alloc.destroy(p); s.* = null; }
        }
        for (&self.large_text_overflow) |*s| {
            if (s.*) |p| { c_alloc.destroy(p); s.* = null; }
        }
        for (&self.id_overflow) |*s| {
            if (s.*) |p| { c_alloc.destroy(p); s.* = null; }
        }
        for (&self.ph_overflow) |*s| {
            if (s.*) |p| { c_alloc.destroy(p); s.* = null; }
        }
        for (&self.attr_overflow) |*s| {
            if (s.*) |p| { c_alloc.destroy(p); s.* = null; }
        }
    }

    fn resetStateKeepSlabs(self: *Dom) void {
        self.node_count = 0;
        self.live_node_count = 0;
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

        for (0..MAX_DOM_NODES) |i| self.nodes[i] = .{};
        for (&self.inline_styles_inline) |*sl| sl.used = false;
        for (self.inline_styles_overflow) |slab_opt| {
            if (slab_opt) |slab| {
                for (slab) |*sl| sl.used = false;
            }
        }
        self.small_text_used = @splat(0);
        self.large_text_used = @splat(0);
        self.id_used = @splat(0);
        self.ph_used = @splat(0);
        for (&self.attr_inline) |*a| { a.used = false; a.next = NO_POOL; }
        for (self.attr_overflow) |slab_opt| {
            if (slab_opt) |slab| {
                for (slab) |*a| { a.used = false; a.next = NO_POOL; }
            }
        }
        for (0..MAX_EVENTS_TOTAL) |i| self.listeners[i] = .{};
        for (0..T.MAX_NODES) |i| self.css_to_dom[i] = NO_NODE;

        anim.sheetInit(&self.sheet);
        self.kf_map = .{};
        if (self.animator) |an| anim.animatorInit(an);
        self.css_tree.reset();
    }

    pub fn clear(self: *Dom) void {
        self.resetStateKeepSlabs();
    }

    pub fn memoryBytes(self: *const Dom) usize {
        var total: usize = @sizeOf(Dom) + self.css_tree.extraMemoryBytes();
        if (self.animator != null) total += @sizeOf(T.CssAnimator);
        for (self.inline_styles_overflow) |s| if (s != null) { total += @sizeOf([INLINE_SLAB_SIZE]InlineStyleSlot); };
        for (self.small_text_overflow) |s| if (s != null) { total += @sizeOf([SMALL_TEXT_SLAB_SIZE][SMALL_TEXT_CAP]u8); };
        for (self.large_text_overflow) |s| if (s != null) { total += @sizeOf([LARGE_TEXT_SLAB_SIZE][TEXT_BUF_CAP]u8); };
        for (self.id_overflow) |s| if (s != null) { total += @sizeOf([ID_SLAB_SIZE][SHORT_STR_CAP]u8); };
        for (self.ph_overflow) |s| if (s != null) { total += @sizeOf([PH_SLAB_SIZE][PLACEHOLDER_CAP]u8); };
        for (self.attr_overflow) |s| if (s != null) { total += @sizeOf([ATTR_SLAB_SIZE]AttrPoolEntry); };
        return total;
    }

    pub fn ensureAnimator(self: *Dom) ?*T.CssAnimator {
        if (self.animator) |an| return an;
        const an = c_alloc.create(T.CssAnimator) catch return null;
        anim.animatorInit(an);
        an.reduced_motion = self.env.reduced_motion;
        self.animator = an;
        return an;
    }

    // ---------------------------------------------------------------------
    // Internal Slabbed Pool Accessors
    // ---------------------------------------------------------------------
    fn inlineStyleSlotPtr(self: *const Dom, idx: u16) ?*const InlineStyleSlot {
        if (idx >= MAX_DOM_NODES) return null;
        const slab_idx = idx >> INLINE_SLAB_SHIFT;
        const slot_off = idx & (INLINE_SLAB_SIZE - 1);
        if (slab_idx == 0) return &self.inline_styles_inline[slot_off];
        if (self.inline_styles_overflow[slab_idx - 1]) |slab| return &slab[slot_off];
        return null;
    }

    fn inlineStyleSlotMut(self: *Dom, idx: u16) ?*InlineStyleSlot {
        if (idx >= MAX_DOM_NODES) return null;
        const slab_idx = idx >> INLINE_SLAB_SHIFT;
        const slot_off = idx & (INLINE_SLAB_SIZE - 1);
        if (slab_idx == 0) return &self.inline_styles_inline[slot_off];
        if (self.inline_styles_overflow[slab_idx - 1] == null) {
            const slab = c_alloc.create([INLINE_SLAB_SIZE]InlineStyleSlot) catch return null;
            slab.* = @splat(.{});
            self.inline_styles_overflow[slab_idx - 1] = slab;
        }
        return &self.inline_styles_overflow[slab_idx - 1].?[slot_off];
    }

    fn allocInlineStyleSlot(self: *Dom) u16 {
        // Scan slab 0 + already-allocated slabs first, then allocate next slab lazily
        for (0..INLINE_SLAB_SIZE) |i| {
            if (!self.inline_styles_inline[i].used) {
                self.inline_styles_inline[i] = .{ .style = T.styleDefault(), .sub_mask = 0, .used = true };
                return @intCast(i);
            }
        }
        for (1..MAX_INLINE_SLABS) |s| {
            if (self.inline_styles_overflow[s - 1]) |slab| {
                for (0..INLINE_SLAB_SIZE) |slot_off| {
                    if (!slab[slot_off].used) {
                        slab[slot_off] = .{ .style = T.styleDefault(), .sub_mask = 0, .used = true };
                        return @intCast((s << INLINE_SLAB_SHIFT) | slot_off);
                    }
                }
            }
        }
        for (1..MAX_INLINE_SLABS) |s| {
            if (self.inline_styles_overflow[s - 1] == null) {
                const slab = c_alloc.create([INLINE_SLAB_SIZE]InlineStyleSlot) catch return NO_POOL;
                slab.* = @splat(.{});
                slab[0] = .{ .style = T.styleDefault(), .sub_mask = 0, .used = true };
                self.inline_styles_overflow[s - 1] = slab;
                return @intCast(s << INLINE_SLAB_SHIFT);
            }
        }
        return NO_POOL;
    }

    fn freeInlineStyleSlot(self: *Dom, idx: u16) void {
        if (idx >= MAX_DOM_NODES) return;
        const slab_idx = idx >> INLINE_SLAB_SHIFT;
        const slot_off = idx & (INLINE_SLAB_SIZE - 1);
        if (slab_idx == 0) {
            self.inline_styles_inline[slot_off].used = false;
        } else if (self.inline_styles_overflow[slab_idx - 1]) |slab| {
            slab[slot_off].used = false;
        }
    }

    fn smallTextBufMut(self: *Dom, idx: u16) ?*[SMALL_TEXT_CAP]u8 {
        if (idx >= MAX_DOM_NODES) return null;
        const slab_idx = idx >> SMALL_TEXT_SLAB_SHIFT;
        const slot_off = idx & (SMALL_TEXT_SLAB_SIZE - 1);
        if (slab_idx == 0) return &self.small_text_inline[slot_off];
        if (self.small_text_overflow[slab_idx - 1] == null) {
            const slab = c_alloc.create([SMALL_TEXT_SLAB_SIZE][SMALL_TEXT_CAP]u8) catch return null;
            self.small_text_overflow[slab_idx - 1] = slab;
        }
        return &self.small_text_overflow[slab_idx - 1].?[slot_off];
    }

    fn smallTextBufConst(self: *const Dom, idx: u16) ?*const [SMALL_TEXT_CAP]u8 {
        if (idx >= MAX_DOM_NODES) return null;
        const slab_idx = idx >> SMALL_TEXT_SLAB_SHIFT;
        const slot_off = idx & (SMALL_TEXT_SLAB_SIZE - 1);
        if (slab_idx == 0) return &self.small_text_inline[slot_off];
        if (self.small_text_overflow[slab_idx - 1]) |slab| return &slab[slot_off];
        return null;
    }

    fn largeTextBufMut(self: *Dom, idx: u16) ?*[TEXT_BUF_CAP]u8 {
        if (idx >= MAX_DOM_NODES) return null;
        const slab_idx = idx >> LARGE_TEXT_SLAB_SHIFT;
        const slot_off = idx & (LARGE_TEXT_SLAB_SIZE - 1);
        if (slab_idx == 0) return &self.large_text_inline[slot_off];
        if (self.large_text_overflow[slab_idx - 1] == null) {
            const slab = c_alloc.create([LARGE_TEXT_SLAB_SIZE][TEXT_BUF_CAP]u8) catch return null;
            self.large_text_overflow[slab_idx - 1] = slab;
        }
        return &self.large_text_overflow[slab_idx - 1].?[slot_off];
    }

    fn largeTextBufConst(self: *const Dom, idx: u16) ?*const [TEXT_BUF_CAP]u8 {
        if (idx >= MAX_DOM_NODES) return null;
        const slab_idx = idx >> LARGE_TEXT_SLAB_SHIFT;
        const slot_off = idx & (LARGE_TEXT_SLAB_SIZE - 1);
        if (slab_idx == 0) return &self.large_text_inline[slot_off];
        if (self.large_text_overflow[slab_idx - 1]) |slab| return &slab[slot_off];
        return null;
    }

    fn freeTextSlot(self: *Dom, slot: u16) void {
        if (slot == NO_POOL) return;
        const idx = slot & TEXT_SLOT_MASK;
        if (idx >= MAX_DOM_NODES) return;
        if ((slot & LARGE_TEXT_BIT) != 0) {
            self.large_text_used[idx] = 0;
        } else {
            self.small_text_used[idx] = 0;
        }
    }

    fn allocSmallTextSlot(self: *Dom) u16 {
        for (0..MAX_DOM_NODES) |i| {
            if (self.small_text_used[i] == 0) {
                if (self.smallTextBufMut(@intCast(i)) == null) return NO_POOL;
                self.small_text_used[i] = 1;
                return @intCast(i);
            }
        }
        return NO_POOL;
    }

    fn allocLargeTextSlot(self: *Dom) u16 {
        for (0..MAX_DOM_NODES) |i| {
            if (self.large_text_used[i] == 0) {
                if (self.largeTextBufMut(@intCast(i)) == null) return NO_POOL;
                self.large_text_used[i] = 1;
                return @as(u16, @intCast(i)) | LARGE_TEXT_BIT;
            }
        }
        return NO_POOL;
    }

    pub fn nodeTextSlice(self: *const Dom, id: u32) []const u8 {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return "";
        const node = &self.nodes[id];
        if (node.text_slot == NO_POOL or node.text_len == 0) return "";
        const idx = node.text_slot & TEXT_SLOT_MASK;
        if ((node.text_slot & LARGE_TEXT_BIT) != 0) {
            const buf = self.largeTextBufConst(idx) orelse return "";
            const n = @min(@as(usize, node.text_len), TEXT_BUF_CAP - 1);
            return buf[0..n];
        } else {
            const buf = self.smallTextBufConst(idx) orelse return "";
            const n = @min(@as(usize, node.text_len), SMALL_TEXT_CAP - 1);
            return buf[0..n];
        }
    }

    pub fn nodeTextCStr(self: *const Dom, id: u32) [*:0]const u8 {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return &EMPTY_CSTR;
        const node = &self.nodes[id];
        if (node.text_slot == NO_POOL or node.text_len == 0) return &EMPTY_CSTR;
        const idx = node.text_slot & TEXT_SLOT_MASK;
        if ((node.text_slot & LARGE_TEXT_BIT) != 0) {
            const buf = self.largeTextBufConst(idx) orelse return &EMPTY_CSTR;
            return @ptrCast(&buf[0]);
        } else {
            const buf = self.smallTextBufConst(idx) orelse return &EMPTY_CSTR;
            return @ptrCast(&buf[0]);
        }
    }

    fn idBufMut(self: *Dom, idx: u16) ?*[SHORT_STR_CAP]u8 {
        if (idx >= MAX_DOM_NODES) return null;
        const slab_idx = idx >> ID_SLAB_SHIFT;
        const slot_off = idx & (ID_SLAB_SIZE - 1);
        if (slab_idx == 0) return &self.id_inline[slot_off];
        if (self.id_overflow[slab_idx - 1] == null) {
            const slab = c_alloc.create([ID_SLAB_SIZE][SHORT_STR_CAP]u8) catch return null;
            self.id_overflow[slab_idx - 1] = slab;
        }
        return &self.id_overflow[slab_idx - 1].?[slot_off];
    }

    fn idBufConst(self: *const Dom, idx: u16) ?*const [SHORT_STR_CAP]u8 {
        if (idx >= MAX_DOM_NODES) return null;
        const slab_idx = idx >> ID_SLAB_SHIFT;
        const slot_off = idx & (ID_SLAB_SIZE - 1);
        if (slab_idx == 0) return &self.id_inline[slot_off];
        if (self.id_overflow[slab_idx - 1]) |slab| return &slab[slot_off];
        return null;
    }

    fn phBufMut(self: *Dom, idx: u16) ?*[PLACEHOLDER_CAP]u8 {
        if (idx >= MAX_DOM_NODES) return null;
        const slab_idx = idx >> PH_SLAB_SHIFT;
        const slot_off = idx & (PH_SLAB_SIZE - 1);
        if (slab_idx == 0) return &self.ph_inline[slot_off];
        if (self.ph_overflow[slab_idx - 1] == null) {
            const slab = c_alloc.create([PH_SLAB_SIZE][PLACEHOLDER_CAP]u8) catch return null;
            self.ph_overflow[slab_idx - 1] = slab;
        }
        return &self.ph_overflow[slab_idx - 1].?[slot_off];
    }

    fn phBufConst(self: *const Dom, idx: u16) ?*const [PLACEHOLDER_CAP]u8 {
        if (idx >= MAX_DOM_NODES) return null;
        const slab_idx = idx >> PH_SLAB_SHIFT;
        const slot_off = idx & (PH_SLAB_SIZE - 1);
        if (slab_idx == 0) return &self.ph_inline[slot_off];
        if (self.ph_overflow[slab_idx - 1]) |slab| return &slab[slot_off];
        return null;
    }

    fn nodePlaceholderSlice(self: *const Dom, id: u32) []const u8 {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return "";
        const slot = self.nodes[id].placeholder_slot;
        if (slot == NO_POOL) return "";
        const buf = self.phBufConst(slot) orelse return "";
        return std.mem.sliceTo(buf, 0);
    }

    fn attrEntryConst(self: *const Dom, idx: u16) ?*const AttrPoolEntry {
        if (idx >= MAX_ATTR_POOL) return null;
        const slab_idx = idx >> ATTR_SLAB_SHIFT;
        const slot_off = idx & (ATTR_SLAB_SIZE - 1);
        if (slab_idx == 0) return &self.attr_inline[slot_off];
        if (self.attr_overflow[slab_idx - 1]) |slab| return &slab[slot_off];
        return null;
    }

    fn attrEntryMut(self: *Dom, idx: u16) ?*AttrPoolEntry {
        if (idx >= MAX_ATTR_POOL) return null;
        const slab_idx = idx >> ATTR_SLAB_SHIFT;
        const slot_off = idx & (ATTR_SLAB_SIZE - 1);
        if (slab_idx == 0) return &self.attr_inline[slot_off];
        if (self.attr_overflow[slab_idx - 1]) |slab| return &slab[slot_off];
        return null;
    }

    fn allocAttrEntry(self: *Dom) u16 {
        for (0..ATTR_SLAB_SIZE) |i| {
            if (!self.attr_inline[i].used) {
                self.attr_inline[i] = .{ .used = true };
                return @intCast(i);
            }
        }
        for (1..MAX_ATTR_SLABS) |s| {
            if (self.attr_overflow[s - 1]) |slab| {
                for (0..ATTR_SLAB_SIZE) |slot_off| {
                    if (!slab[slot_off].used) {
                        slab[slot_off] = .{ .used = true };
                        return @intCast((s << ATTR_SLAB_SHIFT) | slot_off);
                    }
                }
            }
        }
        for (1..MAX_ATTR_SLABS) |s| {
            if (self.attr_overflow[s - 1] == null) {
                const slab = c_alloc.create([ATTR_SLAB_SIZE]AttrPoolEntry) catch return NO_POOL;
                slab.* = @splat(.{});
                slab[0] = .{ .used = true };
                self.attr_overflow[s - 1] = slab;
                return @intCast(s << ATTR_SLAB_SHIFT);
            }
        }
        return NO_POOL;
    }

    fn freeNodeAttrs(self: *Dom, node_id: u32) void {
        var cur = self.nodes[node_id].attr_head;
        self.nodes[node_id].attr_head = NO_POOL;
        var guard: usize = 0;
        while (cur != NO_POOL and guard < MAX_ATTR_POOL) : (guard += 1) {
            const entry = self.attrEntryMut(cur) orelse break;
            const nxt = entry.next;
            entry.used = false;
            entry.next = NO_POOL;
            cur = nxt;
        }
    }

    // ---------------------------------------------------------------------
    // DOM Tree Operations
    // ---------------------------------------------------------------------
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
            .tag = @intCast(@intFromEnum(tag)),
            .user_key = self.next_user_key,
        };
        self.next_user_key += 1;
        self.live_node_count += 1;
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
        // Reject ancestor cycle (`child_id` cannot contain `parent_id`)
        if (self.isAncestorOf(child_id, parent_id)) return false;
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
        if (parent_id == child_id) return false;
        if (!self.nodes[parent_id].used or !self.nodes[child_id].used or !self.nodes[ref_id].used) return false;
        if (self.isAncestorOf(child_id, parent_id)) return false;
        if (child_id == ref_id) return true; // No-op (prevents self-referential sibling loop!)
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
        var ch = self.nodes[node_id].first_child;
        while (ch != NO_NODE) {
            const nxt = self.nodes[ch].next_sibling;
            _ = self.removeNode(ch);
            ch = nxt;
        }
        const n16: u16 = @intCast(node_id);
        for (0..MAX_EVENTS_TOTAL) |i| {
            if (self.listeners[i].used and self.listeners[i].node_id == n16) {
                self.listeners[i].used = false;
            }
        }
        // Compact any grid area records registered on this removed node
        var ai: u32 = 0;
        while (ai < self.area_count) {
            if (self.areas[ai].node_id == n16) {
                self.area_count -= 1;
                if (ai < self.area_count) self.areas[ai] = self.areas[self.area_count];
            } else {
                ai += 1;
            }
        }
        const old_cid = self.nodes[node_id].css_node_id;
        if (old_cid != NO_NODE and old_cid < T.MAX_NODES and self.css_to_dom[old_cid] == n16) {
            self.css_to_dom[old_cid] = NO_NODE;
        }
        if (self.hovered_id == node_id) self.hovered_id = DOM_INVALID;
        if (self.active_id == node_id) self.active_id = DOM_INVALID;
        if (self.focused_id == node_id) self.focused_id = DOM_INVALID;
        if (self.dragging_slider_id == node_id) self.dragging_slider_id = DOM_INVALID;
        if (self.root_id == node_id) self.root_id = DOM_INVALID;

        // Release all pooled resources belonging to this node
        self.freeInlineStyleSlot(self.nodes[node_id].inline_style_idx);
        self.freeTextSlot(self.nodes[node_id].text_slot);
        if (self.nodes[node_id].id_slot != NO_POOL and self.nodes[node_id].id_slot < MAX_DOM_NODES) {
            self.id_used[self.nodes[node_id].id_slot] = 0;
        }
        if (self.nodes[node_id].placeholder_slot != NO_POOL and self.nodes[node_id].placeholder_slot < MAX_DOM_NODES) {
            self.ph_used[self.nodes[node_id].placeholder_slot] = 0;
        }
        self.freeNodeAttrs(node_id);

        self.nodes[node_id] = .{};
        if (self.live_node_count > 0) self.live_node_count -= 1;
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
        return switch (self.nodes[id].tagEnum()) {
            .button, .a, .input, .textarea, .checkbox, .switch_el, .slider => true,
            else => false,
        };
    }

    fn isNodeHiddenInLayout(self: *const Dom, id: u32) bool {
        if (!self.has_layout or id >= MAX_DOM_NODES or !self.nodes[id].used) return false;
        const cid = self.nodes[id].css_node_id;
        if (cid == NO_NODE or cid >= self.css_tree.node_count) return false;
        return self.css_tree.computedAt(cid).display == @intFromEnum(T.Display.none);
    }

    /// Built-in User-Agent Default Stylesheet for every semantic HTML element.
    fn uaDefaultStyle(tag: DomTag, dark: bool) T.CssStyle {
        var s = T.styleDefault();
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
        const n = clampUtf8Len(str, SHORT_STR_CAP - 1);
        if (n == 0) {
            if (self.nodes[id].id_slot != NO_POOL and self.nodes[id].id_slot < MAX_DOM_NODES) {
                self.id_used[self.nodes[id].id_slot] = 0;
            }
            self.nodes[id].id_slot = NO_POOL;
            self.nodes[id].id_hash = 0;
            self.dirty = true;
            return true;
        }
        var slot = self.nodes[id].id_slot;
        if (slot == NO_POOL) {
            for (0..MAX_DOM_NODES) |i| {
                if (self.id_used[i] == 0) {
                    slot = @intCast(i);
                    self.id_used[i] = 1;
                    break;
                }
            }
            if (slot == NO_POOL) return false;
            self.nodes[id].id_slot = slot;
        }
        const buf = self.idBufMut(slot) orelse return false;
        buf.* = @splat(0);
        @memcpy(buf[0..n], str[0..n]);
        var hash_buf: [SHORT_STR_CAP + 1]u8 = undefined;
        hash_buf[0] = '#';
        @memcpy(hash_buf[1 .. 1 + n], str[0..n]);
        self.nodes[id].id_hash = T.hashStr(hash_buf[0 .. 1 + n]);
        self.dirty = true;
        return true;
    }

    pub fn getIdCStr(self: *const Dom, id: u32) ?[*:0]const u8 {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return null;
        const slot = self.nodes[id].id_slot;
        if (slot == NO_POOL) return &EMPTY_CSTR;
        const buf = self.idBufConst(slot) orelse return &EMPTY_CSTR;
        return @ptrCast(&buf[0]);
    }

    fn classHash(cls: []const u8) u64 {
        if (cls.len == 0) return 0;
        var buf: [SHORT_STR_CAP + 1]u8 = undefined;
        if (cls[0] == '.') {
            const n = @min(cls.len, SHORT_STR_CAP + 1);
            return T.hashStr(cls[0..n]);
        }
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

    pub fn setAttr(self: *Dom, id: u32, key_in: []const u8, val: []const u8) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used or key_in.len == 0) return false;
        const kn = @min(key_in.len, ATTR_KEY_CAP - 1);
        const key = key_in[0..kn];
        const vn = clampUtf8Len(val, ATTR_VAL_CAP - 1);

        var cur = self.nodes[id].attr_head;
        var guard: usize = 0;
        while (cur != NO_POOL and guard < MAX_ATTR_POOL) : (guard += 1) {
            const e = self.attrEntryMut(cur) orelse break;
            if (e.used) {
                const kslice = std.mem.sliceTo(&e.key, 0);
                if (std.mem.eql(u8, kslice, key)) {
                    e.val = @splat(0);
                    @memcpy(e.val[0..vn], val[0..vn]);
                    return true;
                }
            }
            cur = e.next;
        }

        const slot = self.allocAttrEntry();
        if (slot == NO_POOL) return false;
        const e = self.attrEntryMut(slot) orelse return false;
        e.key = @splat(0);
        e.val = @splat(0);
        @memcpy(e.key[0..kn], key);
        @memcpy(e.val[0..vn], val[0..vn]);
        e.next = self.nodes[id].attr_head;
        e.used = true;
        self.nodes[id].attr_head = slot;
        return true;
    }

    pub fn getAttr(self: *const Dom, id: u32, key_in: []const u8) ?[*:0]const u8 {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used or key_in.len == 0) return null;
        const kn = @min(key_in.len, ATTR_KEY_CAP - 1);
        const key = key_in[0..kn];
        var cur = self.nodes[id].attr_head;
        var guard: usize = 0;
        while (cur != NO_POOL and guard < MAX_ATTR_POOL) : (guard += 1) {
            const e = self.attrEntryConst(cur) orelse break;
            if (e.used) {
                const kslice = std.mem.sliceTo(&e.key, 0);
                if (std.mem.eql(u8, kslice, key)) return @ptrCast(&e.val[0]);
            }
            cur = e.next;
        }
        return null;
    }

    pub fn removeAttr(self: *Dom, id: u32, key_in: []const u8) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used or key_in.len == 0) return false;
        const kn = @min(key_in.len, ATTR_KEY_CAP - 1);
        const key = key_in[0..kn];
        var prev: u16 = NO_POOL;
        var cur = self.nodes[id].attr_head;
        var guard: usize = 0;
        while (cur != NO_POOL and guard < MAX_ATTR_POOL) : (guard += 1) {
            const e = self.attrEntryMut(cur) orelse break;
            const nxt = e.next;
            if (e.used and std.mem.eql(u8, std.mem.sliceTo(&e.key, 0), key)) {
                if (prev == NO_POOL) {
                    self.nodes[id].attr_head = nxt;
                } else if (self.attrEntryMut(prev)) |pe| {
                    pe.next = nxt;
                }
                e.used = false;
                e.next = NO_POOL;
                return true;
            }
            prev = cur;
            cur = nxt;
        }
        return false;
    }

    pub fn setText(self: *Dom, id: u32, txt: []const u8) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return false;
        const n = clampUtf8Len(txt, TEXT_BUF_CAP - 1);
        if (n == 0) {
            self.freeTextSlot(self.nodes[id].text_slot);
            self.nodes[id].text_slot = NO_POOL;
            self.nodes[id].text_len = 0;
            self.dirty = true;
            return true;
        }

        const need_large = n >= SMALL_TEXT_CAP;
        var slot = self.nodes[id].text_slot;
        const has_large = (slot != NO_POOL and (slot & LARGE_TEXT_BIT) != 0);
        if (slot == NO_POOL or has_large != need_large) {
            const next_slot = if (need_large) self.allocLargeTextSlot() else self.allocSmallTextSlot();
            if (next_slot == NO_POOL) return false;
            self.freeTextSlot(slot);
            slot = next_slot;
            self.nodes[id].text_slot = slot;
        }

        const idx = slot & TEXT_SLOT_MASK;
        if (need_large) {
            const buf = self.largeTextBufMut(idx) orelse return false;
            @memcpy(buf[0..n], txt[0..n]);
            buf[n] = 0;
        } else {
            const buf = self.smallTextBufMut(idx) orelse return false;
            @memcpy(buf[0..n], txt[0..n]);
            buf[n] = 0;
        }
        self.nodes[id].text_len = @intCast(n);
        self.dirty = true;
        return true;
    }

    fn appendText(self: *Dom, id: u32, extra: []const u8) bool {
        if (extra.len == 0) return true;
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return false;
        const cur = self.nodeTextSlice(id);
        var tmp: [TEXT_BUF_CAP]u8 = undefined;
        const base_n = @min(cur.len, TEXT_BUF_CAP - 1);
        @memcpy(tmp[0..base_n], cur[0..base_n]);
        const avail = (TEXT_BUF_CAP - 1) - base_n;
        const add = clampUtf8Len(extra, avail);
        if (add == 0) return true;
        @memcpy(tmp[base_n .. base_n + add], extra[0..add]);
        return self.setText(id, tmp[0 .. base_n + add]);
    }

    pub fn setPlaceholder(self: *Dom, id: u32, ph: []const u8) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return false;
        const n = clampUtf8Len(ph, PLACEHOLDER_CAP - 1);
        if (n == 0) {
            if (self.nodes[id].placeholder_slot != NO_POOL and self.nodes[id].placeholder_slot < MAX_DOM_NODES) {
                self.ph_used[self.nodes[id].placeholder_slot] = 0;
            }
            self.nodes[id].placeholder_slot = NO_POOL;
            self.dirty = true;
            return true;
        }
        var slot = self.nodes[id].placeholder_slot;
        if (slot == NO_POOL) {
            for (0..MAX_DOM_NODES) |i| {
                if (self.ph_used[i] == 0) {
                    slot = @intCast(i);
                    self.ph_used[i] = 1;
                    break;
                }
            }
            if (slot == NO_POOL) return false;
            self.nodes[id].placeholder_slot = slot;
        }
        const buf = self.phBufMut(slot) orelse return false;
        @memcpy(buf[0..n], ph[0..n]);
        buf[n] = 0;
        self.dirty = true;
        return true;
    }

    pub fn getPlaceholderCStr(self: *const Dom, id: u32) ?[*:0]const u8 {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return null;
        const slot = self.nodes[id].placeholder_slot;
        if (slot == NO_POOL) return &EMPTY_CSTR;
        const buf = self.phBufConst(slot) orelse return &EMPTY_CSTR;
        return @ptrCast(&buf[0]);
    }

    pub fn setInlineCss(self: *Dom, id: u32, css: []const u8) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return false;
        var slot_idx = self.nodes[id].inline_style_idx;
        if (slot_idx == NO_POOL) {
            slot_idx = self.allocInlineStyleSlot();
            if (slot_idx == NO_POOL) return false;
            self.nodes[id].inline_style_idx = slot_idx;
        }
        const slot = self.inlineStyleSlotMut(slot_idx) orelse return false;
        parser.parseDeclarationsWithSubMask(css, &slot.style, &self.sheet, &self.kf_map, &slot.sub_mask);
        self.dirty = true;
        return true;
    }

    pub fn setInlineStyle(self: *Dom, id: u32, st: *const T.CssStyle) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return false;
        var slot_idx = self.nodes[id].inline_style_idx;
        if (slot_idx == NO_POOL) {
            slot_idx = self.allocInlineStyleSlot();
            if (slot_idx == NO_POOL) return false;
            self.nodes[id].inline_style_idx = slot_idx;
        }
        const slot = self.inlineStyleSlotMut(slot_idx) orelse return false;
        slot.style = st.*;
        var sm = T.explicitMaskToSubMask(st.explicit_mask);
        if (st.typo.tabular_nums) sm |= T.subBit(.tabular_nums);
        if (st.typo.vertical_align != 0) sm |= T.subBit(.vertical_align);
        if (!st.typo.optimal_wrapping) sm |= T.subBit(.optimal_wrapping);
        slot.sub_mask = sm;
        self.dirty = true;
        return true;
    }

    pub fn getInlineStyle(self: *const Dom, id: u32) ?*const T.CssStyle {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return null;
        const slot_idx = self.nodes[id].inline_style_idx;
        if (slot_idx == NO_POOL) return null;
        const slot = self.inlineStyleSlotPtr(slot_idx) orelse return null;
        return &slot.style;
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
        while (cur != NO_NODE and guard < MAX_DOM_NODES) : (guard += 1) {
            if (cur == anc) return true;
            cur = self.nodes[cur].parent;
        }
        return false;
    }

    // =====================================================================
    // Query Selectors (#id, .class, tag, compound `tag.a.b`, comma lists)
    // =====================================================================
    fn matchesSinglePart(self: *const Dom, id: u32, part: []const u8) bool {
        if (part.len == 0) return false;
        if (std.mem.eql(u8, part, "*")) return true;
        if (part[0] == '#') {
            const n = @min(part.len - 1, SHORT_STR_CAP - 1);
            var buf: [SHORT_STR_CAP + 1]u8 = undefined;
            buf[0] = '#';
            @memcpy(buf[1 .. 1 + n], part[1 .. 1 + n]);
            return self.nodes[id].id_hash != 0 and self.nodes[id].id_hash == T.hashStr(buf[0 .. 1 + n]);
        }
        if (part[0] == '.') {
            return self.hasClass(id, part);
        }
        return eqIgnoreCase(tagName(self.nodes[id].tagEnum()), part);
    }

    fn matchesCompoundSelector(self: *const Dom, id: u32, sel_in: []const u8) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return false;
        const sel = trimWs(sel_in);
        if (sel.len == 0) return false;
        if (std.mem.eql(u8, sel, "*")) return true;
        var start: usize = 0;
        for (1..sel.len) |i| {
            if (sel[i] == '.' or sel[i] == '#') {
                if (!self.matchesSinglePart(id, sel[start..i])) return false;
                start = i;
            }
        }
        return self.matchesSinglePart(id, sel[start..]);
    }

    fn matchesSelectorList(self: *const Dom, id: u32, sel_list: []const u8) bool {
        var p: usize = 0;
        while (p < sel_list.len) {
            const comma = std.mem.indexOfScalarPos(u8, sel_list, p, ',') orelse sel_list.len;
            const part = trimWs(sel_list[p..comma]);
            p = if (comma < sel_list.len) comma + 1 else sel_list.len;
            if (part.len > 0 and self.matchesCompoundSelector(id, part)) return true;
        }
        return false;
    }

    fn queryWalk(self: *const Dom, cur: u32, sel: []const u8, out: []u32, count: *u32) void {
        if (cur == DOM_INVALID or cur >= MAX_DOM_NODES or !self.nodes[cur].used or count.* >= out.len) return;
        if (self.matchesSelectorList(cur, sel)) {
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
        const tag = node.tagEnum();
        var st = uaDefaultStyle(tag, self.env.dark_mode);
        const sf = self.stateFlags(id);

        if (tag == .checkbox and node.checked) {
            st.bg_color = T.colorOklch(0.60, 0.20, 258.0, 1.0);
        } else if (tag == .switch_el and node.checked) {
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
        sels[sc] = T.hashStr(tagName(tag));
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
        if (node.inline_style_idx != NO_POOL) {
            if (self.inlineStyleSlotPtr(node.inline_style_idx)) |islot| {
                T.styleMergeSubMask(&st, &islot.style, islot.sub_mask);
            }
        }
        if (node.image_id != 0) {
            st.content_image_id = node.image_id;
            st.content_image_w = node.image_w;
            st.content_image_h = node.image_h;
        }
        // Only tag `user_id` on animated nodes so identical static nodes deduplicate in CssTree's interning pool!
        st.user_id = if (st.transition_count > 0 or st.animation.keyframes_id != 0) node.user_key else 0;
        return st;
    }

    fn syncSubtree(
        self: *Dom,
        dom_id: u32,
        css_parent: u32,
        dt: f32,
        any_anim: *bool,
        prev_boxes: ?*const [MAX_DOM_NODES]T.Rect,
        prev_has_box: ?*const [MAX_DOM_NODES]bool,
    ) void {
        if (dom_id >= MAX_DOM_NODES or !self.nodes[dom_id].used) return;
        const node = &self.nodes[dom_id];
        const tag = node.tagEnum();
        var st = self.resolveNodeStyle(dom_id);

        // Step retargetable transitions & @keyframes using snapshotted pre-reset border_box
        if (st.transition_count > 0 or st.animation.keyframes_id != 0) {
            const prev_box = if (prev_boxes != null and prev_has_box != null and prev_has_box.?[dom_id])
                prev_boxes.?[dom_id]
            else
                T.Rect{ .x = 0, .y = 0, .w = self.env.viewport_w, .h = self.env.viewport_h };
            if (self.ensureAnimator()) |an| {
                var live: T.CssStyle = st;
                if (anim.animatorUpdateNode(an, node.user_key, &st, prev_box, self.env, dt, &live)) {
                    any_anim.* = true;
                }
                st = live;
            }
        }

        // Apply placeholder dim BEFORE interning into CssTree (never mutate interned styles!)
        const txt = self.nodeTextSlice(dom_id);
        const ph = if (txt.len == 0 and (tag == .input or tag == .textarea)) self.nodePlaceholderSlice(dom_id) else "";
        if (ph.len > 0) {
            st.typo.color.srgb.a *= 0.45;
        }

        const cid = self.css_tree.addNode(css_parent, &st);
        if (cid == T.INVALID) return;
        node.css_node_id = @intCast(cid);
        self.css_to_dom[cid] = @intCast(dom_id);

        // Attach grid areas registered on this DOM node
        const dom16: u16 = @intCast(dom_id);
        for (0..self.area_count) |ai| {
            if (self.areas[ai].node_id == dom16) {
                const ar = self.areas[ai];
                _ = self.css_tree.addGridArea(cid, ar.name_hash, ar.cs, ar.ce, ar.rs, ar.re);
            }
        }

        if (node.scroll_x != 0.0 or node.scroll_y != 0.0) {
            self.css_tree.setScroll(cid, node.scroll_x, node.scroll_y);
        }

        if (txt.len > 0) {
            self.css_tree.text_ptrs[cid] = txt.ptr;
            self.css_tree.text_lens[cid] = @intCast(txt.len);
            if (self.measure_hook) |mh| mh(&self.css_tree, cid, dom_id, self.measure_hook_ctx);
        } else if (ph.len > 0) {
            self.css_tree.text_ptrs[cid] = ph.ptr;
            self.css_tree.text_lens[cid] = @intCast(ph.len);
            if (self.measure_hook) |mh| mh(&self.css_tree, cid, dom_id, self.measure_hook_ctx);
        }

        var ch = node.first_child;
        while (ch != NO_NODE) : (ch = self.nodes[ch].next_sibling) {
            self.syncSubtree(ch, cid, dt, any_anim, prev_boxes, prev_has_box);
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

        if (!self.dirty and !self.had_active_anim and !rect_changed) {
            return false;
        }

        self.env.viewport_w = w;
        self.env.viewport_h = h;
        self.last_origin_x = ox;
        self.last_origin_y = oy;
        self.last_layout_w = w;
        self.last_layout_h = h;

        // Snapshot previous border_box BEFORE css_tree.reset() so animated transforms have exact box geometry
        var prev_boxes: [MAX_DOM_NODES]T.Rect = undefined;
        var prev_has_box: [MAX_DOM_NODES]bool = @splat(false);
        const capture_prev = self.has_layout and (self.animator != null);
        if (capture_prev) {
            const nc = @min(@as(usize, self.node_count), MAX_DOM_NODES);
            for (0..nc) |di| {
                if (self.nodes[di].used) {
                    const cid = self.nodes[di].css_node_id;
                    if (cid != NO_NODE and cid < self.css_tree.node_count) {
                        prev_boxes[di] = self.css_tree.layoutAt(cid).border_box;
                        prev_has_box[di] = true;
                    }
                }
            }
        }

        self.css_tree.reset();
        self.css_tree.env = self.env;
        @memset(&self.css_to_dom, NO_NODE);

        var any_anim = false;
        self.syncSubtree(
            self.root_id,
            T.INVALID,
            dt,
            &any_anim,
            if (capture_prev) &prev_boxes else null,
            if (capture_prev) &prev_has_box else null,
        );
        if (self.animator) |an| {
            if (anim.animatorEndFrame(an)) any_anim = true;
        }

        const root_cid = self.nodes[self.root_id].css_node_id;
        if (root_cid != NO_NODE) {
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
                if (!self.nodes[node_id].used) break;
            }
        }
    }

    fn dispatchBubbling(self: *Dom, target_id: u32, evt: *DomEvent) void {
        if (target_id == DOM_INVALID or target_id >= MAX_DOM_NODES or !self.nodes[target_id].used) return;
        evt.target_id = target_id;
        var cur: u32 = target_id;
        var guard: usize = 0;
        while (cur != DOM_INVALID and cur < MAX_DOM_NODES and self.nodes[cur].used and guard < 64) : (guard += 1) {
            const p = self.nodes[cur].parent;
            self.fireSingle(cur, evt);
            if (evt.stop_propagation) break;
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
        if (next_f != DOM_INVALID and self.nodes[next_f].used) {
            var fe = DomEvent{ .kind = @intFromEnum(EventKind.focus), .target_id = next_f };
            self.fireSingle(next_f, &fe);
        }
        self.dirty = true;
    }

    fn updateSliderFromX(self: *Dom, id: u32, x: f32) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return false;
        const node = &self.nodes[id];
        if (node.css_node_id == NO_NODE or node.css_node_id >= self.css_tree.node_count) return false;
        const box = self.css_tree.layoutAt(node.css_node_id).border_box;
        if (box.w <= 1.0) return false;
        const t = T.clamp01((x - box.x) / box.w);
        const span = @max(1e-5, node.range_max - node.range_min);
        var val = node.range_min + t * span;
        if (node.range_step > 1e-5) {
            val = node.range_min + @round((val - node.range_min) / node.range_step) * node.range_step;
            val = @max(node.range_min, @min(node.range_max, val));
        }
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
            sels[sc] = T.hashStr(tagName(node.tagEnum()));
            sc += 1;
            for (0..node.class_count) |ci| {
                sels[sc] = node.class_hashes[ci];
                sc += 1;
            }
            if (node.id_hash != 0) {
                sels[sc] = node.id_hash;
                sc += 1;
            }
            const rc = @min(@as(usize, self.sheet.rule_count), T.MAX_RULES);
            for (0..rc) |ri| {
                const r = &self.sheet.rule_headers[ri];
                if ((r.state_mask & hover_bit) == 0) continue;
                if (anim.sheetHeaderMatchesSelectors(r, sels[0..sc])) return true;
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

        var f_cand = hit;
        var guard: usize = 0;
        while (f_cand != DOM_INVALID and f_cand < MAX_DOM_NODES and self.nodes[f_cand].used and
            !self.isFocusable(f_cand) and guard < MAX_DOM_NODES) : (guard += 1)
        {
            const p = self.nodes[f_cand].parent;
            f_cand = if (p == NO_NODE) DOM_INVALID else p;
        }
        if (guard >= MAX_DOM_NODES) f_cand = DOM_INVALID;
        self.focusNode(f_cand);

        if (hit != DOM_INVALID and hit < MAX_DOM_NODES and self.nodes[hit].used and !self.nodes[hit].disabled) {
            var ev = DomEvent{ .kind = @intFromEnum(EventKind.mouse_down), .x = x, .y = y };
            self.dispatchBubbling(hit, &ev);
            if (!ev.prevent_default and self.nodes[hit].used and self.nodes[hit].tagEnum() == .slider) {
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
        if (hit != DOM_INVALID and hit < MAX_DOM_NODES and self.nodes[hit].used) {
            var ue = DomEvent{ .kind = @intFromEnum(EventKind.mouse_up), .x = x, .y = y };
            self.dispatchBubbling(hit, &ue);
        }

        if (prev_active != DOM_INVALID and prev_active < MAX_DOM_NODES and self.nodes[prev_active].used and
            hit != DOM_INVALID and hit < MAX_DOM_NODES and self.nodes[hit].used and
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
                if (!ce.prevent_default and self.nodes[click_target].used) {
                    const ctag = self.nodes[click_target].tagEnum();
                    if (ctag == .checkbox or ctag == .switch_el) {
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
        }
        self.dirty = true;
        return true;
    }

    pub fn dispatchScroll(self: *Dom, x: f32, y: f32, dx_in: f32, dy_in: f32) bool {
        const dx = T.finiteOr(dx_in, 0.0);
        const dy = T.finiteOr(dy_in, 0.0);
        if (@abs(dx) <= 1e-4 and @abs(dy) <= 1e-4) return false;
        const hit = self.hitTest(x, y);
        var cur = if (hit != DOM_INVALID) hit else self.root_id;
        var guard: usize = 0;
        while (cur != DOM_INVALID and cur < MAX_DOM_NODES and self.nodes[cur].used and guard < 64) : (guard += 1) {
            const node = &self.nodes[cur];
            const cid = node.css_node_id;
            if (cid != NO_NODE and cid < self.css_tree.node_count) {
                const cs = self.css_tree.computedAt(cid);
                const can_y = (cs.overflow_y == @intFromEnum(T.Overflow.scroll) or cs.overflow_y == @intFromEnum(T.Overflow.auto) or node.tagEnum() == .scroll);
                const can_x = (cs.overflow_x == @intFromEnum(T.Overflow.scroll) or cs.overflow_x == @intFromEnum(T.Overflow.auto));
                if (can_y or can_x) {
                    const cbox = self.css_tree.layoutAt(cid).content_box;
                    var cw: f32 = 0;
                    var ch: f32 = 0;
                    self.css_tree.getContentSize(cid, &cw, &ch);
                    const max_sx = @max(0.0, cw - cbox.w);
                    const max_sy = @max(0.0, ch - cbox.h);
                    const next_sx = if (can_x) @max(0.0, @min(max_sx, node.scroll_x - dx)) else node.scroll_x;
                    const next_sy = if (can_y) @max(0.0, @min(max_sy, node.scroll_y - dy)) else node.scroll_y;
                    // Only consume when scroll position actually moves (enables scroll chaining & avoids no-op dirty!)
                    if (@abs(next_sx - node.scroll_x) > 0.01 or @abs(next_sy - node.scroll_y) > 0.01) {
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

    fn collectFocusablePreOrder(self: *const Dom, cur: u32, list: *[MAX_DOM_NODES]u32, n: *usize) void {
        if (cur == DOM_INVALID or cur >= MAX_DOM_NODES or !self.nodes[cur].used or n.* >= MAX_DOM_NODES) return;
        if (self.isNodeHiddenInLayout(cur)) return;
        if (self.isFocusable(cur)) {
            list[n.*] = cur;
            n.* += 1;
        }
        var ch = self.nodes[cur].first_child;
        while (ch != NO_NODE and n.* < MAX_DOM_NODES) : (ch = self.nodes[ch].next_sibling) {
            self.collectFocusablePreOrder(ch, list, n);
        }
    }

    fn cycleFocus(self: *Dom, reverse: bool) void {
        var list: [MAX_DOM_NODES]u32 = undefined;
        var n: usize = 0;
        if (self.root_id != DOM_INVALID) {
            self.collectFocusablePreOrder(self.root_id, &list, &n);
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

    fn isInsertableUtf8(s: []const u8) bool {
        if (s.len == 0) return false;
        const b0 = s[0];
        if (b0 < 0x20 or b0 == 0x7F) return false;
        // Filter macOS NSEvent Private Use Area function/arrow keys (U+F700..U+F8FF -> EF 9C..A3 xx)
        if (s.len >= 3 and b0 == 0xEF and s[1] >= 0x9C and s[1] <= 0xA3) return false;
        return true;
    }

    fn isControlOrNavKey(key_code: u32) bool {
        return key_code == 8 or key_code == 9 or key_code == 13 or key_code == 27 or
            key_code == 123 or key_code == 124 or key_code == 125 or key_code == 126;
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
        if (ke.prevent_default or !self.nodes[fid].used) return true;

        const tag = self.nodes[fid].tagEnum();
        if (tag == .input or tag == .textarea) {
            if (key_code == 8) { // Backspace (UTF-8 grapheme cluster aware!)
                const cur = self.nodeTextSlice(fid);
                if (cur.len > 0) {
                    const prev = utf8.prevCluster(cur, cur.len);
                    var tmp: [TEXT_BUF_CAP]u8 = undefined;
                    @memcpy(tmp[0..prev], cur[0..prev]);
                    _ = self.setText(fid, tmp[0..prev]);
                    var ie = DomEvent{ .kind = @intFromEnum(EventKind.input) };
                    self.dispatchBubbling(fid, &ie);
                    self.dirty = true;
                }
                return true;
            } else if (key_code == 13) {
                if (tag == .textarea) {
                    if (self.nodes[fid].text_len + 1 < TEXT_BUF_CAP) {
                        _ = self.appendText(fid, "\n");
                        var ie = DomEvent{ .kind = @intFromEnum(EventKind.input) };
                        self.dispatchBubbling(fid, &ie);
                        self.dirty = true;
                    }
                } else {
                    var ce = DomEvent{ .kind = @intFromEnum(EventKind.change) };
                    self.dispatchBubbling(fid, &ce);
                }
                return true;
            } else if (!isControlOrNavKey(key_code) and isInsertableUtf8(utf8_chars)) {
                const before_len = self.nodes[fid].text_len;
                if (self.appendText(fid, utf8_chars) and self.nodes[fid].text_len != before_len) {
                    var ie = DomEvent{ .kind = @intFromEnum(EventKind.input) };
                    self.dispatchBubbling(fid, &ie);
                    self.dirty = true;
                }
                return true;
            }
        } else if (tag == .slider and (key_code == 123 or key_code == 124 or key_code == 125 or key_code == 126)) {
            const node = &self.nodes[fid];
            const span = @max(1e-5, node.range_max - node.range_min);
            const base_step = if (node.range_step > 1e-5) node.range_step else span * 0.05;
            const delta = if (shift) base_step * 2.0 else base_step;
            const dir: f32 = if (key_code == 124 or key_code == 126) 1.0 else -1.0;
            const next_v = @max(node.range_min, @min(node.range_max, node.value_f32 + dir * delta));
            if (@abs(next_v - node.value_f32) > 1e-5) {
                node.value_f32 = next_v;
                var ie = DomEvent{ .kind = @intFromEnum(EventKind.input), .value_f32 = next_v };
                self.dispatchBubbling(fid, &ie);
                if (self.nodes[fid].used) {
                    var ce = DomEvent{ .kind = @intFromEnum(EventKind.change), .value_f32 = next_v };
                    self.dispatchBubbling(fid, &ce);
                }
                self.dirty = true;
            }
            return true;
        } else if (key_code == 13 or key_code == 32) {
            var ce = DomEvent{ .kind = @intFromEnum(EventKind.click), .checked = self.nodes[fid].checked };
            self.dispatchBubbling(fid, &ce);
            if (!ce.prevent_default and self.nodes[fid].used) {
                const ctag = self.nodes[fid].tagEnum();
                if (ctag == .checkbox or ctag == .switch_el) {
                    self.nodes[fid].checked = !self.nodes[fid].checked;
                    var chg = DomEvent{ .kind = @intFromEnum(EventKind.change), .checked = self.nodes[fid].checked };
                    self.dispatchBubbling(fid, &chg);
                }
            }
            self.dirty = true;
            return true;
        }
        return false;
    }

    // =====================================================================
    // Zero-GC Declarative HTML/UI Markup Parser (`mf_dom_mount_html`)
    // =====================================================================
    fn decodeNumericEntity(raw: []const u8, out_cp: *u21) ?usize {
        if (raw.len < 4 or raw[0] != '&' or raw[1] != '#') return null;
        var i: usize = 2;
        var base: u32 = 10;
        if (i < raw.len and (raw[i] == 'x' or raw[i] == 'X')) {
            base = 16;
            i += 1;
        }
        const digits_start = i;
        var acc: u32 = 0;
        while (i < raw.len and raw[i] != ';' and i - digits_start < 8) : (i += 1) {
            const c = raw[i];
            const d: u32 = if (c >= '0' and c <= '9')
                c - '0'
            else if (base == 16 and c >= 'a' and c <= 'f')
                10 + (c - 'a')
            else if (base == 16 and c >= 'A' and c <= 'F')
                10 + (c - 'A')
            else
                return null;
            acc = acc * base + d;
            if (acc > 0x10FFFF) return null;
        }
        if (i == digits_start or i >= raw.len or raw[i] != ';') return null;
        if (acc == 0 or (acc >= 0xD800 and acc <= 0xDFFF)) return null;
        out_cp.* = @intCast(acc);
        return i + 1;
    }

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
                } else if (std.mem.startsWith(u8, raw[i..], "&apos;")) {
                    out[w] = '\'';
                    w += 1;
                    i += 6;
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
                } else {
                    var cp: u21 = 0;
                    if (decodeNumericEntity(raw[i..], &cp)) |consumed| {
                        var enc: [4]u8 = undefined;
                        if (std.unicode.utf8Encode(cp, &enc)) |elen| {
                            @memcpy(out[w .. w + elen], enc[0..elen]);
                            w += elen;
                            i += consumed;
                            continue;
                        } else |_| {}
                    }
                }
            }
            out[w] = raw[i];
            w += 1;
            i += 1;
        }
        w = clampUtf8Len(out[0..w], w);
        if (!preserve_ws and w > 0 and out[w - 1] == ' ') w -= 1;
        return w;
    }

    pub fn loadCss(self: *Dom, css: []const u8) u32 {
        self.dirty = true;
        const an_opt: ?*T.CssAnimator = if (indexOfIgnoreCasePos(css, 0, "@keyframes") != null)
            self.ensureAnimator()
        else
            self.animator;
        return parser.parseStylesheet(css, &self.sheet, an_opt, &self.kf_map);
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
                // DOCTYPE / XML declaration <!...> / <?...>
                if (p + 1 < html.len and (html[p + 1] == '!' or html[p + 1] == '?')) {
                    const gt = std.mem.indexOfScalarPos(u8, html, p + 2, '>') orelse html.len;
                    p = @min(html.len, gt + 1);
                    continue;
                }
                // Closing tag </tag>
                if (p + 1 < html.len and html[p + 1] == '/') {
                    const gt = std.mem.indexOfScalarPos(u8, html, p + 2, '>') orelse html.len;
                    const close_name = trimWs(html[p + 2 .. gt]);
                    p = @min(html.len, gt + 1);
                    const min_d: usize = if (parent_in != DOM_INVALID) 1 else 0;
                    if (depth > min_d and close_name.len > 0) {
                        const close_tag = parseTagName(close_name);
                        var d = depth;
                        while (d > min_d) : (d -= 1) {
                            if (self.nodes[stack[d - 1]].tagEnum() == close_tag) {
                                depth = d - 1;
                                break;
                            }
                        }
                    }
                    continue;
                }

                // Opening tag <tag attr="val" ...>
                const tag_start = p + 1;
                var i = tag_start;
                while (i < html.len and !isWs(html[i]) and html[i] != '>' and html[i] != '/') i += 1;
                const tname = html[tag_start..i];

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

                if (eqIgnoreCase(tname, "style")) {
                    const close_st = indexOfIgnoreCasePos(html, p, "</style>") orelse html.len;
                    _ = self.loadCss(html[p..close_st]);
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
                        var pbuf: [PLACEHOLDER_CAP]u8 = undefined;
                        const pn = decodeHtmlText(val, true, &pbuf);
                        _ = self.setPlaceholder(nid, pbuf[0..pn]);
                    } else if (eqIgnoreCase(key, "value")) {
                        if (tag == .slider or tag == .progress) {
                            const parsed = std.fmt.parseFloat(f32, trimWs(val)) catch 0.0;
                            self.nodes[nid].value_f32 = T.finiteOr(parsed, 0.0);
                        } else {
                            var vbuf: [TEXT_BUF_CAP]u8 = undefined;
                            const vn = decodeHtmlText(val, true, &vbuf);
                            _ = self.setText(nid, vbuf[0..vn]);
                        }
                    } else if (eqIgnoreCase(key, "min")) {
                        const parsed = std.fmt.parseFloat(f32, trimWs(val)) catch 0.0;
                        self.nodes[nid].range_min = T.finiteOr(parsed, 0.0);
                    } else if (eqIgnoreCase(key, "max")) {
                        const parsed = std.fmt.parseFloat(f32, trimWs(val)) catch 1.0;
                        self.nodes[nid].range_max = T.finiteOr(parsed, 1.0);
                    } else if (eqIgnoreCase(key, "step")) {
                        const parsed = std.fmt.parseFloat(f32, trimWs(val)) catch 0.0;
                        self.nodes[nid].range_step = @max(0.0, T.finiteOr(parsed, 0.0));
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

                // Ensure range_max > range_min after parsing min/max in any attribute order
                if (tag == .slider or tag == .progress) {
                    if (self.nodes[nid].range_max <= self.nodes[nid].range_min + 1e-4) {
                        self.nodes[nid].range_max = self.nodes[nid].range_min + 1.0;
                    }
                }

                if (!self_closing and depth < stack.len) {
                    stack[depth] = nid;
                    depth += 1;
                }
            } else {
                const next_lt = std.mem.indexOfScalarPos(u8, html, p, '<') orelse html.len;
                const raw = html[p..next_lt];
                p = next_lt;
                if (depth > 0) {
                    const cur = stack[depth - 1];
                    const cur_tag = self.nodes[cur].tagEnum();
                    const preserve = (cur_tag == .pre or cur_tag == .textarea);
                    var decoded: [TEXT_BUF_CAP]u8 = undefined;
                    const dn = decodeHtmlText(raw, preserve, &decoded);
                    if (dn > 0) {
                        if (!preserve and self.nodes[cur].text_len > 0 and raw.len > 0 and isWs(raw[0])) {
                            const existing = self.nodeTextSlice(cur);
                            if (existing.len > 0 and existing[existing.len - 1] != ' ') {
                                _ = self.appendText(cur, " ");
                            }
                        }
                        _ = self.appendText(cur, decoded[0..dn]);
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

fn indexOfIgnoreCasePos(haystack: []const u8, start: usize, needle: []const u8) ?usize {
    if (needle.len == 0 or start >= haystack.len or needle.len > haystack.len - start) return null;
    var i = start;
    while (i + needle.len <= haystack.len) : (i += 1) {
        if (eqIgnoreCase(haystack[i .. i + needle.len], needle)) return i;
    }
    return null;
}

fn clampUtf8Len(s: []const u8, max_bytes: usize) usize {
    if (s.len <= max_bytes) return s.len;
    var n = max_bytes;
    while (n > 0 and (s[n] & 0xC0) == 0x80) n -= 1;
    return n;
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
    d.deinit();
    c_alloc.destroy(d);
}
export fn mf_dom_clear(d_opt: ?*Dom) void {
    if (d_opt) |d| d.clear();
}
export fn mf_dom_load_css(d_opt: ?*Dom, css_ptr: ?[*]const u8, len: usize) u32 {
    const d = d_opt orelse return 0;
    const p = css_ptr orelse return 0;
    return d.loadCss(p[0..len]);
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
export fn mf_dom_live_node_count(d_opt: ?*const Dom) u32 {
    const d = d_opt orelse return 0;
    return d.live_node_count;
}
export fn mf_dom_memory_bytes(d_opt: ?*const Dom) usize {
    const d = d_opt orelse return @sizeOf(Dom);
    return d.memoryBytes();
}
export fn mf_dom_get_tag(d_opt: ?*const Dom, id: u32) u32 {
    const d = d_opt orelse return 0;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return 0;
    return d.nodes[id].tag;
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
    return d.getIdCStr(id);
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
export fn mf_dom_remove_attr(d_opt: ?*Dom, id: u32, k: ?[*:0]const u8) bool {
    const d = d_opt orelse return false;
    return d.removeAttr(id, cstrSlice(k));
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
    return d.nodeTextCStr(id);
}
export fn mf_dom_set_inline_css(d_opt: ?*Dom, id: u32, css_ptr: ?[*]const u8, len: usize) bool {
    const d = d_opt orelse return false;
    const p = css_ptr orelse return false;
    return d.setInlineCss(id, p[0..len]);
}
export fn mf_dom_set_style(d_opt: ?*Dom, id: u32, st_opt: ?*const T.CssStyle) bool {
    const d = d_opt orelse return false;
    const st = st_opt orelse return false;
    return d.setInlineStyle(id, st);
}
export fn mf_dom_get_inline_style(d_opt: ?*const Dom, id: u32) ?*const T.CssStyle {
    const d = d_opt orelse return null;
    return d.getInlineStyle(id);
}
export fn mf_dom_get_computed_style(d_opt: ?*const Dom, id: u32) ?*const T.CssStyle {
    const d = d_opt orelse return null;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return null;
    const cid = d.nodes[id].css_node_id;
    if (cid == NO_NODE or cid >= d.css_tree.node_count) return null;
    return d.css_tree.computedAt(cid);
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
    return d.setPlaceholder(id, cstrSlice(ph));
}
export fn mf_dom_get_placeholder(d_opt: ?*const Dom, id: u32) ?[*:0]const u8 {
    const d = d_opt orelse return null;
    return d.getPlaceholderCStr(id);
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
    const raw = if (s[0] == '#') s[1..] else s;
    const n = @min(raw.len, SHORT_STR_CAP - 1);
    if (n == 0) return DOM_INVALID;
    buf[0] = '#';
    @memcpy(buf[1 .. 1 + n], raw[0..n]);
    var out: [1]u32 = undefined;
    return if (d.querySelectorAll(buf[0 .. 1 + n], &out) > 0) out[0] else DOM_INVALID;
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
            (@abs(d.env.font_size - env.font_size) > 1e-4) or
            (@abs(d.env.scroll_x - env.scroll_x) > 1e-4) or
            (@abs(d.env.scroll_y - env.scroll_y) > 1e-4) or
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
    if (cid == NO_NODE or cid >= d.css_tree.node_count) return .{};
    return d.css_tree.layoutAt(cid).*;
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
    return d.ensureAnimator();
}
export fn mf_dom_get_stylesheet(d_opt: ?*Dom) ?*T.CssStyleSheet {
    const d = d_opt orelse return null;
    return &d.sheet;
}
export fn mf_dom_css_node_for_dom(d_opt: ?*const Dom, id: u32) u32 {
    const d = d_opt orelse return T.INVALID;
    if (id >= MAX_DOM_NODES or !d.nodes[id].used) return T.INVALID;
    const cid = d.nodes[id].css_node_id;
    return if (cid == NO_NODE) T.INVALID else cid;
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
    // Verify dramatic memory utilization reduction (DomNode <= 160 B, Dom <= 1 MB)
    try std.testing.expect(@sizeOf(DomNode) <= 160);
    try std.testing.expect(@sizeOf(Dom) <= 1024 * 1024);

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
        \\    <input id="name" placeholder="Type &apos;name&apos;" />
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
    try std.testing.expectApproxEqAbs(b0.y, b1.y, 1.0);
    try std.testing.expect(b2.y >= b0.y + b0.h);

    // 3. Click event bubbling + switch toggle + keyboard text input + macOS PUA key filter
    g_click_count = 0;
    const main_id = mf_dom_get_by_id(dom, "main");
    const btn_id = mf_dom_get_by_id(dom, "go");
    const sw_id = mf_dom_get_by_id(dom, "sw");
    const inp_id = mf_dom_get_by_id(dom, "name");
    try std.testing.expect(dom.on(main_id, .click, &onTestClick, null));

    const btn_box = mf_dom_get_layout(dom, btn_id).border_box;
    _ = dom.dispatchMouseDown(btn_box.x + 10, btn_box.y + 10);
    _ = dom.dispatchMouseUp(btn_box.x + 10, btn_box.y + 10);
    try std.testing.expectEqual(@as(u32, 1), g_click_count);

    const sw_box = mf_dom_get_layout(dom, sw_id).border_box;
    try std.testing.expect(dom.nodes[sw_id].checked == true);
    _ = dom.dispatchMouseDown(sw_box.x + 10, sw_box.y + 10);
    _ = dom.dispatchMouseUp(sw_box.x + 10, sw_box.y + 10);
    try std.testing.expect(dom.nodes[sw_id].checked == false);

    dom.focusNode(inp_id);
    try std.testing.expectEqualStrings("Type 'name'", dom.nodePlaceholderSlice(inp_id));
    _ = dom.dispatchKey(0, "Hi!", false);
    // macOS NSEvent Left-Arrow UTF-8 (U+F702 = EF 9C 82) must NOT insert tofu!
    _ = dom.dispatchKey(123, "\xEF\x9C\x82", false);
    _ = dom.dispatchKey(8, "", false); // Backspace
    try std.testing.expectEqualStrings("Hi", dom.nodeTextSlice(inp_id));

    // 4. Ancestor cycle protection
    try std.testing.expect(!dom.appendChild(btn_id, main_id));
    try std.testing.expect(!dom.appendChild(main_id, root));
}
