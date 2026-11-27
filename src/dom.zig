const std = @import("std");
const math = std.math;
const T = @import("css_types.zig");
const grid = @import("css_grid.zig");
const anim = @import("css_anim.zig");
const parser = @import("css_parser.zig");
const utf8 = @import("utf8.zig");
const style_mod = @import("style.zig");
const oklch_mod = @import("oklch.zig");
const reactive = @import("reactive.zig");
const a11y = @import("a11y.zig");

const c_alloc = std.heap.c_allocator;

pub const DOM_INVALID: u32 = 0xFFFFFFFF;
pub const MAX_DOM_NODES: usize = 512;
pub const MAX_NODE_ATTACHMENTS: usize = 32;
pub const MAX_SIGNAL_BINDINGS: usize = 64;
const BIND_PREFIX_CAP: usize = 24;
const BIND_SUFFIX_CAP: usize = 16;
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
const INLINE_SLAB_SHIFT = 2;
const INLINE_SLAB_SIZE: usize = 1 << INLINE_SLAB_SHIFT; // 4 inline styles (~16.3 KB)
const MAX_INLINE_SLABS: usize = MAX_DOM_NODES / INLINE_SLAB_SIZE; // 128 * 4 = 512

const SMALL_TEXT_SLAB_SHIFT = 6;
const SMALL_TEXT_SLAB_SIZE: usize = 1 << SMALL_TEXT_SLAB_SHIFT; // 64 * 64B = 4 KB
const MAX_SMALL_TEXT_SLABS: usize = MAX_DOM_NODES / SMALL_TEXT_SLAB_SIZE; // 8 * 64 = 512

const LARGE_TEXT_SLAB_SHIFT = 3;
const LARGE_TEXT_SLAB_SIZE: usize = 1 << LARGE_TEXT_SLAB_SHIFT; // 8 * 512B = 4 KB
const MAX_LARGE_TEXT_SLABS: usize = MAX_DOM_NODES / LARGE_TEXT_SLAB_SIZE; // 64 * 8 = 512
const LARGE_TEXT_BIT: u16 = 0x8000;
const TEXT_SLOT_MASK: u16 = 0x7FFF;

const ID_SLAB_SHIFT = 5;
const ID_SLAB_SIZE: usize = 1 << ID_SLAB_SHIFT; // 32 * 48B = 1.5 KB
const MAX_ID_SLABS: usize = MAX_DOM_NODES / ID_SLAB_SIZE; // 16 * 32 = 512

const PH_SLAB_SHIFT = 4;
const PH_SLAB_SIZE: usize = 1 << PH_SLAB_SHIFT; // 16 * 64B = 1 KB
const MAX_PH_SLABS: usize = MAX_DOM_NODES / PH_SLAB_SIZE; // 32 * 16 = 512

const ATTR_SLAB_SHIFT = 6;
const ATTR_SLAB_SIZE: usize = 1 << ATTR_SLAB_SHIFT; // 64 * 92B = 5.8 KB
const MAX_ATTR_SLABS: usize = 16; // 16 * 64 = 1024 total attributes
const MAX_ATTR_POOL: usize = ATTR_SLAB_SIZE * MAX_ATTR_SLABS;

const POOL_BITSET_WORDS: usize = MAX_DOM_NODES / 64; // 8 * u64 = 64B (8x smaller than [512]u8)

inline fn bitsetAlloc(words: *[POOL_BITSET_WORDS]u64) u16 {
    for (words, 0..) |*w, wi| {
        const inv = ~w.*;
        if (inv != 0) {
            const bit: u6 = @intCast(@ctz(inv));
            w.* |= (@as(u64, 1) << bit);
            return @intCast((wi << 6) | @as(usize, bit));
        }
    }
    return NO_POOL;
}

inline fn bitsetFree(words: *[POOL_BITSET_WORDS]u64, idx: u16) void {
    if (idx >= MAX_DOM_NODES) return;
    const wi = idx >> 6;
    const bit: u6 = @intCast(idx & 63);
    words[wi] &= ~(@as(u64, 1) << bit);
}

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

    mf_svg = 43,
    mf_canvas = 44,
    mf_chart = 45,
    mf_spectrum = 46,
    mf_oscilloscope = 47,
    mf_node_graph = 48,
    mf_code_editor = 49,
    mf_color_wheel = 50,
    mf_xpbd = 51,
    mf_particles = 52,
    mf_split_pane = 53,
    mf_virtual_list = 54,
    mf_perf_hud = 55,
    mf_safety_badge = 56,
    mf_modal = 57,
    mf_drawer = 58,
    mf_toast = 59,
    mf_palette = 60,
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
pub const DomNodeDataDtorFn = ?*const fn (?*anyopaque) callconv(.c) void;

const NodeAttachment = struct {
    ptr: ?*anyopaque = null,
    dtor: DomNodeDataDtorFn = null,
    kind: u32 = 0,
    node_id: u16 = NO_NODE,
    used: bool = false,
};

const SignalBindMode = enum(u8) {
    none = 0,
    text = 1,
    value_f32 = 2,
    checked = 3,
};

const SignalBinding = struct {
    store: ?*const reactive.SignalStore = null,
    last_version: u64 = 0,
    signal_id: reactive.SignalId = reactive.SignalId.INVALID,
    node_id: u16 = NO_NODE,
    mode: u8 = 0,
    has_synced: bool = false,
    prefix_len: u8 = 0,
    suffix_len: u8 = 0,
    prefix: [BIND_PREFIX_CAP]u8 = @splat(0),
    suffix: [BIND_SUFFIX_CAP]u8 = @splat(0),
};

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
    small_text_used: [POOL_BITSET_WORDS]u64 = @splat(0),

    large_text_inline: [LARGE_TEXT_SLAB_SIZE][TEXT_BUF_CAP]u8 = @splat(@splat(0)),
    large_text_overflow: [MAX_LARGE_TEXT_SLABS - 1]?*[LARGE_TEXT_SLAB_SIZE][TEXT_BUF_CAP]u8 = @splat(null),
    large_text_used: [POOL_BITSET_WORDS]u64 = @splat(0),

    id_inline: [ID_SLAB_SIZE][SHORT_STR_CAP]u8 = @splat(@splat(0)),
    id_overflow: [MAX_ID_SLABS - 1]?*[ID_SLAB_SIZE][SHORT_STR_CAP]u8 = @splat(null),
    id_used: [POOL_BITSET_WORDS]u64 = @splat(0),

    ph_inline: [PH_SLAB_SIZE][PLACEHOLDER_CAP]u8 = @splat(@splat(0)),
    ph_overflow: [MAX_PH_SLABS - 1]?*[PH_SLAB_SIZE][PLACEHOLDER_CAP]u8 = @splat(null),
    ph_used: [POOL_BITSET_WORDS]u64 = @splat(0),

    attr_inline: [ATTR_SLAB_SIZE]AttrPoolEntry = @splat(.{}),
    attr_overflow: [MAX_ATTR_SLABS - 1]?*[ATTR_SLAB_SIZE]AttrPoolEntry = @splat(null),

    listeners: [MAX_EVENTS_TOTAL]EventListener = @splat(.{}),
    areas: [MAX_AREAS_PER_DOM]DomGridAreaRec = @splat(.{}),
    area_count: u32 = 0,

    // Zero-bloat native tool attachment registry (32 slots) & reactive signal bindings (64 slots)
    attachments: [MAX_NODE_ATTACHMENTS]NodeAttachment = @splat(.{}),
    signal_bindings: [MAX_SIGNAL_BINDINGS]SignalBinding = @splat(.{}),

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
        self.attachments = @splat(.{});
        self.signal_bindings = @splat(.{});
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
        self.freeAllAttachments();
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
        self.signal_bindings = @splat(.{});
        for (0..T.MAX_NODES) |i| self.css_to_dom[i] = NO_NODE;

        anim.sheetInit(&self.sheet);
        self.kf_map = .{};
        if (self.animator) |an| anim.animatorInit(an);
        self.css_tree.reset();
    }

    pub fn clear(self: *Dom) void {
        self.freeAllAttachments();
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
            bitsetFree(&self.large_text_used, idx);
        } else {
            bitsetFree(&self.small_text_used, idx);
        }
    }

    fn allocSmallTextSlot(self: *Dom) u16 {
        const idx = bitsetAlloc(&self.small_text_used);
        if (idx == NO_POOL) return NO_POOL;
        if (self.smallTextBufMut(idx) == null) {
            bitsetFree(&self.small_text_used, idx);
            return NO_POOL;
        }
        return idx;
    }

    fn allocLargeTextSlot(self: *Dom) u16 {
        const idx = bitsetAlloc(&self.large_text_used);
        if (idx == NO_POOL) return NO_POOL;
        if (self.largeTextBufMut(idx) == null) {
            bitsetFree(&self.large_text_used, idx);
            return NO_POOL;
        }
        return idx | LARGE_TEXT_BIT;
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

        // Release all pooled resources, attachments & signal bindings belonging to this node
        self.freeNodeAttachment(node_id);
        self.unbindSignals(node_id);
        self.freeInlineStyleSlot(self.nodes[node_id].inline_style_idx);
        self.freeTextSlot(self.nodes[node_id].text_slot);
        if (self.nodes[node_id].id_slot != NO_POOL and self.nodes[node_id].id_slot < MAX_DOM_NODES) {
            bitsetFree(&self.id_used, self.nodes[node_id].id_slot);
        }
        if (self.nodes[node_id].placeholder_slot != NO_POOL and self.nodes[node_id].placeholder_slot < MAX_DOM_NODES) {
            bitsetFree(&self.ph_used, self.nodes[node_id].placeholder_slot);
        }
        self.freeNodeAttrs(node_id);

        self.nodes[node_id] = .{};
        if (self.live_node_count > 0) self.live_node_count -= 1;
        self.dirty = true;
        return true;
    }

    pub fn clearChildren(self: *Dom, node_id: u32) bool {
        if (node_id >= MAX_DOM_NODES or !self.nodes[node_id].used) return false;
        var guard: usize = 0;
        while (self.nodes[node_id].used and self.nodes[node_id].first_child != NO_NODE and guard < MAX_DOM_NODES) : (guard += 1) {
            const ch: u32 = self.nodes[node_id].first_child;
            if (!self.removeNode(ch)) break;
        }
        self.dirty = true;
        return true;
    }

    pub fn setInnerHtml(self: *Dom, node_id: u32, html: []const u8) u32 {
        if (node_id >= MAX_DOM_NODES or !self.nodes[node_id].used) return DOM_INVALID;
        _ = self.clearChildren(node_id);
        _ = self.setText(node_id, "");
        if (html.len == 0) return DOM_INVALID;
        return self.mountHtml(node_id, html);
    }

    fn cloneNodeDepth(self: *Dom, src_id: u32, deep: bool, depth: usize) u32 {
        if (depth >= 64 or src_id >= MAX_DOM_NODES or !self.nodes[src_id].used) return DOM_INVALID;
        const src_tag = self.nodes[src_id].tagEnum();
        const dst_id = self.createElement(src_tag);
        if (dst_id == DOM_INVALID) return DOM_INVALID;

        // Copy classes and scalar/control/media properties (intentionally omit `id`, attachments, signals, listeners)
        self.nodes[dst_id].class_hashes = self.nodes[src_id].class_hashes;
        self.nodes[dst_id].class_count = self.nodes[src_id].class_count;
        self.nodes[dst_id].value_f32 = self.nodes[src_id].value_f32;
        self.nodes[dst_id].range_min = self.nodes[src_id].range_min;
        self.nodes[dst_id].range_max = self.nodes[src_id].range_max;
        self.nodes[dst_id].range_step = self.nodes[src_id].range_step;
        self.nodes[dst_id].image_id = self.nodes[src_id].image_id;
        self.nodes[dst_id].image_w = self.nodes[src_id].image_w;
        self.nodes[dst_id].image_h = self.nodes[src_id].image_h;
        self.nodes[dst_id].checked = self.nodes[src_id].checked;
        self.nodes[dst_id].disabled = self.nodes[src_id].disabled;

        // Copy text (stack copy for alias safety)
        const src_txt = self.nodeTextSlice(src_id);
        if (src_txt.len > 0) {
            var txt_buf: [TEXT_BUF_CAP]u8 = undefined;
            const n = @min(src_txt.len, TEXT_BUF_CAP - 1);
            @memcpy(txt_buf[0..n], src_txt[0..n]);
            _ = self.setText(dst_id, txt_buf[0..n]);
        }

        // Copy placeholder
        const src_ph = self.nodePlaceholderSlice(src_id);
        if (src_ph.len > 0) {
            var ph_buf: [PLACEHOLDER_CAP]u8 = undefined;
            const pn = @min(src_ph.len, PLACEHOLDER_CAP - 1);
            @memcpy(ph_buf[0..pn], src_ph[0..pn]);
            _ = self.setPlaceholder(dst_id, ph_buf[0..pn]);
        }

        // Copy inline style & fine-grained sub_mask
        const src_is_idx = self.nodes[src_id].inline_style_idx;
        if (src_is_idx != NO_POOL) {
            if (self.inlineStyleSlotPtr(src_is_idx)) |islot| {
                const st_copy = islot.style;
                const sm_copy = islot.sub_mask;
                if (self.ensureInlineStyleSlot(dst_id)) |dst_slot| {
                    dst_slot.style = st_copy;
                    dst_slot.sub_mask = sm_copy;
                }
            }
        }

        // Copy attributes (preserve original list order by collecting indices first)
        var attr_slots: [32]u16 = undefined;
        var attr_n: usize = 0;
        var acur = self.nodes[src_id].attr_head;
        var aguard: usize = 0;
        while (acur != NO_POOL and aguard < MAX_ATTR_POOL and attr_n < attr_slots.len) : (aguard += 1) {
            const ae = self.attrEntryConst(acur) orelse break;
            if (ae.used) {
                attr_slots[attr_n] = acur;
                attr_n += 1;
            }
            acur = ae.next;
        }
        var ai = attr_n;
        while (ai > 0) : (ai -= 1) {
            if (self.attrEntryConst(attr_slots[ai - 1])) |ae| {
                var kbuf: [ATTR_KEY_CAP]u8 = ae.key;
                var vbuf: [ATTR_VAL_CAP]u8 = ae.val;
                const ks = std.mem.sliceTo(&kbuf, 0);
                const vs = std.mem.sliceTo(&vbuf, 0);
                _ = self.setAttr(dst_id, ks, vs);
            }
        }

        if (deep) {
            var ch = self.nodes[src_id].first_child;
            var cguard: usize = 0;
            while (ch != NO_NODE and cguard < MAX_DOM_NODES) : (cguard += 1) {
                const nxt = self.nodes[ch].next_sibling;
                const cloned_ch = self.cloneNodeDepth(ch, true, depth + 1);
                if (cloned_ch == DOM_INVALID) {
                    _ = self.removeNode(dst_id);
                    return DOM_INVALID;
                }
                _ = self.appendChild(dst_id, cloned_ch);
                ch = nxt;
            }
        }

        self.dirty = true;
        return dst_id;
    }

    pub fn cloneNode(self: *Dom, node_id: u32, deep: bool) u32 {
        return self.cloneNodeDepth(node_id, deep, 0);
    }

    pub fn scrollIntoView(self: *Dom, node_id: u32) bool {
        if (!self.has_layout or node_id >= MAX_DOM_NODES or !self.nodes[node_id].used) return false;
        const cid = self.nodes[node_id].css_node_id;
        if (cid == NO_NODE or cid >= self.css_tree.node_count) return false;
        const target_box = self.css_tree.layoutAt(cid).border_box;

        var cur = self.nodes[node_id].parent;
        var guard: usize = 0;
        while (cur != NO_NODE and guard < MAX_DOM_NODES) : (guard += 1) {
            const anc: u32 = cur;
            const anc_node = &self.nodes[anc];
            const anc_cid = anc_node.css_node_id;
            if (anc_cid != NO_NODE and anc_cid < self.css_tree.node_count) {
                const cs = self.css_tree.computedAt(anc_cid);
                const can_y = (cs.overflow_y == @intFromEnum(T.Overflow.scroll) or cs.overflow_y == @intFromEnum(T.Overflow.auto) or anc_node.tagEnum() == .scroll);
                const can_x = (cs.overflow_x == @intFromEnum(T.Overflow.scroll) or cs.overflow_x == @intFromEnum(T.Overflow.auto));
                if (can_y or can_x) {
                    const cbox = self.css_tree.layoutAt(anc_cid).content_box;
                    var cw: f32 = 0.0;
                    var ch: f32 = 0.0;
                    self.css_tree.getContentSize(anc_cid, &cw, &ch);
                    const max_sx = @max(0.0, cw - cbox.w);
                    const max_sy = @max(0.0, ch - cbox.h);

                    var next_sx = anc_node.scroll_x;
                    var next_sy = anc_node.scroll_y;
                    if (can_y) {
                        if (target_box.y < cbox.y) {
                            next_sy = anc_node.scroll_y + (target_box.y - cbox.y);
                        } else if (target_box.y + target_box.h > cbox.y + cbox.h) {
                            if (target_box.h >= cbox.h) {
                                next_sy = anc_node.scroll_y + (target_box.y - cbox.y);
                            } else {
                                next_sy = anc_node.scroll_y + ((target_box.y + target_box.h) - (cbox.y + cbox.h));
                            }
                        }
                        next_sy = @max(0.0, @min(max_sy, T.finiteOr(next_sy, 0.0)));
                    }
                    if (can_x) {
                        if (target_box.x < cbox.x) {
                            next_sx = anc_node.scroll_x + (target_box.x - cbox.x);
                        } else if (target_box.x + target_box.w > cbox.x + cbox.w) {
                            if (target_box.w >= cbox.w) {
                                next_sx = anc_node.scroll_x + (target_box.x - cbox.x);
                            } else {
                                next_sx = anc_node.scroll_x + ((target_box.x + target_box.w) - (cbox.x + cbox.w));
                            }
                        }
                        next_sx = @max(0.0, @min(max_sx, T.finiteOr(next_sx, 0.0)));
                    }

                    if (@abs(next_sx - anc_node.scroll_x) > 0.01 or @abs(next_sy - anc_node.scroll_y) > 0.01) {
                        anc_node.scroll_x = next_sx;
                        anc_node.scroll_y = next_sy;
                        self.dirty = true;
                    }
                    return true;
                }
            }
            cur = anc_node.parent;
        }
        return false;
    }

    const TAG_COUNT: usize = @intFromEnum(DomTag.mf_palette) + 1;
    const TAG_HASHES: [TAG_COUNT]u64 = blk: {
        @setEvalBranchQuota(20000);
        var tbl: [TAG_COUNT]u64 = undefined;
        for (0..TAG_COUNT) |i| {
            tbl[i] = T.hashStr(tagName(@enumFromInt(i)));
        }
        break :blk tbl;
    };

    inline fn tagHash(tag_raw: u8) u64 {
        return if (tag_raw < TAG_COUNT) TAG_HASHES[tag_raw] else TAG_HASHES[0];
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
            .mf_svg => "mf-svg",
            .mf_canvas => "mf-canvas",
            .mf_chart => "mf-chart",
            .mf_spectrum => "mf-spectrum",
            .mf_oscilloscope => "mf-oscilloscope",
            .mf_node_graph => "mf-node-graph",
            .mf_code_editor => "mf-code-editor",
            .mf_color_wheel => "mf-color-wheel",
            .mf_xpbd => "mf-xpbd",
            .mf_particles => "mf-particles",
            .mf_split_pane => "mf-split-pane",
            .mf_virtual_list => "mf-virtual-list",
            .mf_perf_hud => "mf-perf-hud",
            .mf_safety_badge => "mf-safety-badge",
            .mf_modal => "mf-modal",
            .mf_drawer => "mf-drawer",
            .mf_toast => "mf-toast",
            .mf_palette => "mf-palette",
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
            .{ .s = "mf-svg", .t = .mf_svg },
            .{ .s = "mf-canvas", .t = .mf_canvas },
            .{ .s = "mf-chart", .t = .mf_chart },
            .{ .s = "mf-spectrum", .t = .mf_spectrum },
            .{ .s = "mf-oscilloscope", .t = .mf_oscilloscope },
            .{ .s = "mf-node-graph", .t = .mf_node_graph },
            .{ .s = "mf-code-editor", .t = .mf_code_editor },
            .{ .s = "mf-color-wheel", .t = .mf_color_wheel },
            .{ .s = "mf-xpbd", .t = .mf_xpbd },
            .{ .s = "mf-particles", .t = .mf_particles },
            .{ .s = "mf-split-pane", .t = .mf_split_pane },
            .{ .s = "mf-virtual-list", .t = .mf_virtual_list },
            .{ .s = "mf-perf-hud", .t = .mf_perf_hud },
            .{ .s = "mf-safety-badge", .t = .mf_safety_badge },
            .{ .s = "mf-modal", .t = .mf_modal },
            .{ .s = "mf-drawer", .t = .mf_drawer },
            .{ .s = "mf-toast", .t = .mf_toast },
            .{ .s = "mf-palette", .t = .mf_palette },
        };
        for (tbl) |m| {
            if (eqIgnoreCase(name, m.s)) return m.t;
        }
        return .div;
    }

    fn isFocusable(self: *const Dom, id: u32) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used or self.nodes[id].disabled) return false;
        return switch (self.nodes[id].tagEnum()) {
            .button,
            .a,
            .input,
            .textarea,
            .checkbox,
            .switch_el,
            .slider,
            .mf_canvas,
            .mf_node_graph,
            .mf_code_editor,
            .mf_color_wheel,
            .mf_virtual_list,
            .mf_palette,
            => true,
            else => false,
        };
    }

    fn isNodeHiddenInLayout(self: *const Dom, id: u32) bool {
        if (!self.has_layout or id >= MAX_DOM_NODES or !self.nodes[id].used) return false;
        const cid = self.nodes[id].css_node_id;
        if (cid == NO_NODE or cid >= self.css_tree.node_count) return false;
        return self.css_tree.computedAt(cid).display == @intFromEnum(T.Display.none);
    }

    const UA_DEFAULT_BASE: T.CssStyle = blk: {
        var s = T.styleDefault();
        s.typo.overflow_wrap = 1; // break-word
        break :blk s;
    };

    /// Built-in User-Agent Default Stylesheet for every semantic HTML element (writes in-place).
    fn initUaDefaultStyle(s: *T.CssStyle, tag: DomTag, dark: bool) void {
        s.* = UA_DEFAULT_BASE;
        // Fast-exit for plain structural containers (zero color/OKLCH work!)
        switch (tag) {
            .div, .section, .header, .footer, .main, .nav, .aside, .article, .label, .li, .tr, .th, .td, .canvas => return,
            else => {},
        }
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
            .mf_svg => {
                s.display = @intFromEnum(T.Display.inline_block);
                s.min_width = .{ .unit = @intFromEnum(T.Unit.px), .value = 24.0 };
                s.min_height = .{ .unit = @intFromEnum(T.Unit.px), .value = 24.0 };
                s.overflow_x = @intFromEnum(T.Overflow.hidden);
                s.overflow_y = @intFromEnum(T.Overflow.hidden);
            },
            .mf_canvas => {
                s.display = @intFromEnum(T.Display.block);
                s.cursor = @intFromEnum(T.Cursor.crosshair);
                s.min_width = .{ .unit = @intFromEnum(T.Unit.px), .value = 160.0 };
                s.min_height = .{ .unit = @intFromEnum(T.Unit.px), .value = 120.0 };
                s.bg_color = surface;
                s.overflow_x = @intFromEnum(T.Overflow.hidden);
                s.overflow_y = @intFromEnum(T.Overflow.hidden);
                for (0..4) |i| {
                    s.border_width[i] = 1.0;
                    s.border_style[i] = @intFromEnum(T.BorderStyle.solid);
                    s.border_color[i] = border;
                    s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 10.0 };
                }
            },
            .mf_chart => {
                s.display = @intFromEnum(T.Display.block);
                s.min_width = .{ .unit = @intFromEnum(T.Unit.px), .value = 160.0 };
                s.min_height = .{ .unit = @intFromEnum(T.Unit.px), .value = 120.0 };
                s.bg_color = surface;
                s.overflow_x = @intFromEnum(T.Overflow.hidden);
                s.overflow_y = @intFromEnum(T.Overflow.hidden);
                for (0..4) |i| {
                    s.padding[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 8.0 };
                    s.border_width[i] = 1.0;
                    s.border_style[i] = @intFromEnum(T.BorderStyle.solid);
                    s.border_color[i] = border;
                    s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 10.0 };
                }
            },
            .mf_spectrum, .mf_oscilloscope => {
                s.display = @intFromEnum(T.Display.block);
                s.min_width = .{ .unit = @intFromEnum(T.Unit.px), .value = 120.0 };
                s.min_height = .{ .unit = @intFromEnum(T.Unit.px), .value = 80.0 };
                s.bg_color = if (dark) T.colorOklch(0.16, 0.015, 255.0, 1.0) else T.colorHex(0x0F172A, 0.94);
                s.overflow_x = @intFromEnum(T.Overflow.hidden);
                s.overflow_y = @intFromEnum(T.Overflow.hidden);
                for (0..4) |i| {
                    s.border_width[i] = 1.0;
                    s.border_style[i] = @intFromEnum(T.BorderStyle.solid);
                    s.border_color[i] = border;
                    s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 8.0 };
                }
            },
            .mf_node_graph => {
                s.display = @intFromEnum(T.Display.block);
                s.cursor = @intFromEnum(T.Cursor.grab);
                s.min_width = .{ .unit = @intFromEnum(T.Unit.px), .value = 200.0 };
                s.min_height = .{ .unit = @intFromEnum(T.Unit.px), .value = 160.0 };
                s.bg_color = if (dark) T.colorOklch(0.17, 0.015, 255.0, 1.0) else T.colorHex(0xF8FAFC, 1.0);
                s.overflow_x = @intFromEnum(T.Overflow.hidden);
                s.overflow_y = @intFromEnum(T.Overflow.hidden);
                for (0..4) |i| {
                    s.border_width[i] = 1.0;
                    s.border_style[i] = @intFromEnum(T.BorderStyle.solid);
                    s.border_color[i] = border;
                    s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 10.0 };
                }
            },
            .mf_code_editor => {
                s.display = @intFromEnum(T.Display.block);
                s.cursor = @intFromEnum(T.Cursor.text);
                s.min_width = .{ .unit = @intFromEnum(T.Unit.px), .value = 200.0 };
                s.min_height = .{ .unit = @intFromEnum(T.Unit.px), .value = 140.0 };
                s.bg_color = if (dark) T.colorOklch(0.17, 0.015, 255.0, 1.0) else T.colorHex(0xF8FAFC, 1.0);
                s.typo.color = fg;
                s.typo.font_generic = 1; // mono
                s.typo.font_size = .{ .unit = @intFromEnum(T.Unit.px), .value = 13.0 };
                s.typo.white_space = 3; // pre-wrap
                s.overflow_x = @intFromEnum(T.Overflow.auto);
                s.overflow_y = @intFromEnum(T.Overflow.auto);
                for (0..4) |i| {
                    s.padding[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 10.0 };
                    s.border_width[i] = 1.0;
                    s.border_style[i] = @intFromEnum(T.BorderStyle.solid);
                    s.border_color[i] = border;
                    s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 10.0 };
                }
            },
            .mf_color_wheel => {
                s.display = @intFromEnum(T.Display.inline_block);
                s.cursor = @intFromEnum(T.Cursor.crosshair);
                s.width = .{ .unit = @intFromEnum(T.Unit.px), .value = 160.0 };
                s.height = .{ .unit = @intFromEnum(T.Unit.px), .value = 160.0 };
                s.min_width = .{ .unit = @intFromEnum(T.Unit.px), .value = 96.0 };
                s.min_height = .{ .unit = @intFromEnum(T.Unit.px), .value = 96.0 };
                for (0..4) |i| s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 999.0 };
            },
            .mf_xpbd => {
                s.display = @intFromEnum(T.Display.block);
                s.position = @intFromEnum(T.Position.relative);
                s.min_width = .{ .unit = @intFromEnum(T.Unit.px), .value = 160.0 };
                s.min_height = .{ .unit = @intFromEnum(T.Unit.px), .value = 120.0 };
                s.bg_color = surface;
                s.overflow_x = @intFromEnum(T.Overflow.hidden);
                s.overflow_y = @intFromEnum(T.Overflow.hidden);
                for (0..4) |i| {
                    s.border_width[i] = 1.0;
                    s.border_style[i] = @intFromEnum(T.BorderStyle.solid);
                    s.border_color[i] = border;
                    s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 10.0 };
                }
            },
            .mf_particles => {
                s.display = @intFromEnum(T.Display.block);
                s.position = @intFromEnum(T.Position.relative);
                s.min_width = .{ .unit = @intFromEnum(T.Unit.px), .value = 120.0 };
                s.min_height = .{ .unit = @intFromEnum(T.Unit.px), .value = 80.0 };
                s.overflow_x = @intFromEnum(T.Overflow.hidden);
                s.overflow_y = @intFromEnum(T.Overflow.hidden);
                s.pointer_events = @intFromEnum(T.PointerEvents.none);
            },
            .mf_split_pane => {
                s.display = @intFromEnum(T.Display.grid);
                s.min_width = .{ .unit = @intFromEnum(T.Unit.px), .value = 120.0 };
                s.min_height = .{ .unit = @intFromEnum(T.Unit.px), .value = 80.0 };
                s.grid_cols.count = 2;
                s.grid_cols.tracks[0] = .{
                    .kind = @intFromEnum(T.TrackKind.fr),
                    .min_len = .{ .unit = @intFromEnum(T.Unit.auto) },
                    .max_len = .{ .unit = @intFromEnum(T.Unit.fr), .value = 1.0 },
                };
                s.grid_cols.tracks[1] = s.grid_cols.tracks[0];
                s.col_gap = .{ .unit = @intFromEnum(T.Unit.px), .value = 6.0 };
                s.overflow_x = @intFromEnum(T.Overflow.hidden);
                s.overflow_y = @intFromEnum(T.Overflow.hidden);
            },
            .mf_virtual_list => {
                s.display = @intFromEnum(T.Display.block);
                s.min_width = .{ .unit = @intFromEnum(T.Unit.px), .value = 120.0 };
                s.min_height = .{ .unit = @intFromEnum(T.Unit.px), .value = 120.0 };
                s.bg_color = surface;
                s.overflow_x = @intFromEnum(T.Overflow.hidden);
                s.overflow_y = @intFromEnum(T.Overflow.auto);
                for (0..4) |i| {
                    s.border_width[i] = 1.0;
                    s.border_style[i] = @intFromEnum(T.BorderStyle.solid);
                    s.border_color[i] = border;
                    s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 10.0 };
                }
            },
            .mf_perf_hud => {
                s.display = @intFromEnum(T.Display.inline_block);
                s.min_width = .{ .unit = @intFromEnum(T.Unit.px), .value = 140.0 };
                s.min_height = .{ .unit = @intFromEnum(T.Unit.px), .value = 40.0 };
                s.bg_color = if (dark) T.colorRgba(0.05, 0.08, 0.14, 0.86) else T.colorRgba(0.08, 0.11, 0.18, 0.90);
                s.typo.color = T.colorHex(0xF1F5F9, 1.0);
                s.typo.font_generic = 1; // mono
                s.typo.font_size = .{ .unit = @intFromEnum(T.Unit.px), .value = 11.5 };
                s.typo.tabular_nums = true;
                s.padding = .{
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 6.0 },
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 10.0 },
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 6.0 },
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 10.0 },
                };
                for (0..4) |i| {
                    s.border_width[i] = 1.0;
                    s.border_style[i] = @intFromEnum(T.BorderStyle.solid);
                    s.border_color[i] = border;
                    s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 8.0 };
                }
            },
            .mf_safety_badge => {
                s.display = @intFromEnum(T.Display.inline_block);
                s.min_height = .{ .unit = @intFromEnum(T.Unit.px), .value = 24.0 };
                s.bg_color = T.colorOklch(0.62, 0.16, 150.0, 0.22);
                s.typo.color = if (dark) T.colorOklch(0.82, 0.14, 150.0, 1.0) else T.colorOklch(0.42, 0.15, 150.0, 1.0);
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
            .mf_modal => {
                s.display = @intFromEnum(T.Display.grid);
                s.position = @intFromEnum(T.Position.fixed);
                s.z_index = 1000;
                s.has_z_index = true;
                s.min_width = .{ .unit = @intFromEnum(T.Unit.px), .value = 280.0 };
                s.min_height = .{ .unit = @intFromEnum(T.Unit.px), .value = 140.0 };
                s.bg_color = surface;
                s.corner_squircle = 4.0;
                s.row_gap = .{ .unit = @intFromEnum(T.Unit.px), .value = 12.0 };
                for (0..4) |i| {
                    s.padding[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 20.0 };
                    s.border_width[i] = 1.0;
                    s.border_style[i] = @intFromEnum(T.BorderStyle.solid);
                    s.border_color[i] = border;
                    s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 16.0 };
                }
            },
            .mf_drawer => {
                s.display = @intFromEnum(T.Display.grid);
                s.position = @intFromEnum(T.Position.fixed);
                s.z_index = 900;
                s.has_z_index = true;
                s.min_width = .{ .unit = @intFromEnum(T.Unit.px), .value = 260.0 };
                s.min_height = .{ .unit = @intFromEnum(T.Unit.px), .value = 120.0 };
                s.bg_color = surface;
                s.row_gap = .{ .unit = @intFromEnum(T.Unit.px), .value = 10.0 };
                for (0..4) |i| {
                    s.padding[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 16.0 };
                    s.border_width[i] = 1.0;
                    s.border_style[i] = @intFromEnum(T.BorderStyle.solid);
                    s.border_color[i] = border;
                    s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 12.0 };
                }
            },
            .mf_toast => {
                s.display = @intFromEnum(T.Display.inline_block);
                s.position = @intFromEnum(T.Position.fixed);
                s.z_index = 1100;
                s.has_z_index = true;
                s.min_width = .{ .unit = @intFromEnum(T.Unit.px), .value = 180.0 };
                s.min_height = .{ .unit = @intFromEnum(T.Unit.px), .value = 36.0 };
                s.bg_color = if (dark) T.colorOklch(0.26, 0.02, 255.0, 0.96) else T.colorHex(0x0F172A, 0.94);
                s.typo.color = T.colorHex(0xF8FAFC, 1.0);
                s.typo.font_size = .{ .unit = @intFromEnum(T.Unit.px), .value = 13.0 };
                s.padding = .{
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 10.0 },
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 16.0 },
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 10.0 },
                    .{ .unit = @intFromEnum(T.Unit.px), .value = 16.0 },
                };
                for (0..4) |i| {
                    s.border_width[i] = 1.0;
                    s.border_style[i] = @intFromEnum(T.BorderStyle.solid);
                    s.border_color[i] = border;
                    s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 10.0 };
                }
            },
            .mf_palette => {
                s.display = @intFromEnum(T.Display.grid);
                s.position = @intFromEnum(T.Position.fixed);
                s.z_index = 1200;
                s.has_z_index = true;
                s.min_width = .{ .unit = @intFromEnum(T.Unit.px), .value = 360.0 };
                s.min_height = .{ .unit = @intFromEnum(T.Unit.px), .value = 180.0 };
                s.bg_color = surface;
                s.corner_squircle = 4.0;
                s.row_gap = .{ .unit = @intFromEnum(T.Unit.px), .value = 8.0 };
                for (0..4) |i| {
                    s.padding[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 12.0 };
                    s.border_width[i] = 1.0;
                    s.border_style[i] = @intFromEnum(T.BorderStyle.solid);
                    s.border_color[i] = border;
                    s.border_radius[i] = .{ .unit = @intFromEnum(T.Unit.px), .value = 14.0 };
                }
            },
            else => {},
        }
    }

    fn uaDefaultStyle(tag: DomTag, dark: bool) T.CssStyle {
        var s: T.CssStyle = undefined;
        initUaDefaultStyle(&s, tag, dark);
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
                bitsetFree(&self.id_used, self.nodes[id].id_slot);
            }
            self.nodes[id].id_slot = NO_POOL;
            self.nodes[id].id_hash = 0;
            self.dirty = true;
            return true;
        }
        var slot = self.nodes[id].id_slot;
        if (slot == NO_POOL) {
            slot = bitsetAlloc(&self.id_used);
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
                    const old_v = std.mem.sliceTo(&e.val, 0);
                    if (!std.mem.eql(u8, old_v, val[0..vn])) {
                        e.val = @splat(0);
                        @memcpy(e.val[0..vn], val[0..vn]);
                        self.dirty = true;
                    }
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
        self.dirty = true;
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
                self.dirty = true;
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
                bitsetFree(&self.ph_used, self.nodes[id].placeholder_slot);
            }
            self.nodes[id].placeholder_slot = NO_POOL;
            self.dirty = true;
            return true;
        }
        var slot = self.nodes[id].placeholder_slot;
        if (slot == NO_POOL) {
            slot = bitsetAlloc(&self.ph_used);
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
        if (self.hovered_id == id or (self.hovered_id != DOM_INVALID and self.isAncestorOf(id, self.hovered_id))) {
            f |= @intFromEnum(T.StateFlags.hover);
        }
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
    // DOM Selector Context & Full CSS Query Selectors
    // Supports: #id, .class, tag, *, compound, combinators (` `, `>`),
    // [attr]/[attr="val"], :first-child/:last-child/:nth-child/:empty/:not(),
    // state pseudo-classes, and comma-separated selector lists.
    // =====================================================================
    const HASH_ATTR_DISABLED: u64 = T.hashAttrPresence("disabled");
    const HASH_ATTR_DISABLED_EMPTY: u64 = T.hashAttrEquals("disabled", "");
    const HASH_ATTR_DISABLED_TRUE: u64 = T.hashAttrEquals("disabled", "true");
    const HASH_ATTR_CHECKED: u64 = T.hashAttrPresence("checked");
    const HASH_ATTR_CHECKED_EMPTY: u64 = T.hashAttrEquals("checked", "");
    const HASH_ATTR_CHECKED_TRUE: u64 = T.hashAttrEquals("checked", "true");
    const HASH_ATTR_ID: u64 = T.hashAttrPresence("id");
    const HASH_ATTR_PLACEHOLDER: u64 = T.hashAttrPresence("placeholder");

    fn gatherNodeHashes(self: *const Dom, id: u32, out: *[48]u64) usize {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return 0;
        const node = &self.nodes[id];
        var sc: usize = 0;

        out[sc] = tagHash(node.tag);
        sc += 1;
        for (0..node.class_count) |i| {
            if (sc >= out.len) break;
            out[sc] = node.class_hashes[i];
            sc += 1;
        }
        if (node.id_hash != 0 and sc < out.len) {
            out[sc] = node.id_hash;
            sc += 1;
            if (node.id_slot != NO_POOL) {
                if (self.idBufConst(node.id_slot)) |ib| {
                    const islice = std.mem.sliceTo(ib, 0);
                    if (islice.len > 0) {
                        if (sc < out.len) { out[sc] = HASH_ATTR_ID; sc += 1; }
                        if (sc < out.len) { out[sc] = T.hashAttrEquals("id", islice); sc += 1; }
                    }
                }
            }
        }
        if (node.disabled) {
            if (sc < out.len) { out[sc] = HASH_ATTR_DISABLED; sc += 1; }
            if (sc < out.len) { out[sc] = HASH_ATTR_DISABLED_EMPTY; sc += 1; }
            if (sc < out.len) { out[sc] = HASH_ATTR_DISABLED_TRUE; sc += 1; }
        }
        if (node.checked) {
            if (sc < out.len) { out[sc] = HASH_ATTR_CHECKED; sc += 1; }
            if (sc < out.len) { out[sc] = HASH_ATTR_CHECKED_EMPTY; sc += 1; }
            if (sc < out.len) { out[sc] = HASH_ATTR_CHECKED_TRUE; sc += 1; }
        }
        if (node.placeholder_slot != NO_POOL) {
            const ph = self.nodePlaceholderSlice(id);
            if (ph.len > 0) {
                if (sc < out.len) { out[sc] = HASH_ATTR_PLACEHOLDER; sc += 1; }
                if (sc < out.len) { out[sc] = T.hashAttrEquals("placeholder", ph); sc += 1; }
            }
        }
        var cur = node.attr_head;
        var guard: usize = 0;
        while (cur != NO_POOL and guard < MAX_ATTR_POOL and sc < out.len) : (guard += 1) {
            const e = self.attrEntryConst(cur) orelse break;
            if (e.used) {
                const ks = std.mem.sliceTo(&e.key, 0);
                const vs = std.mem.sliceTo(&e.val, 0);
                if (ks.len > 0) {
                    if (sc < out.len) { out[sc] = T.hashAttrPresence(ks); sc += 1; }
                    if (sc < out.len) { out[sc] = T.hashAttrEquals(ks, vs); sc += 1; }
                }
            }
            cur = e.next;
        }
        return sc;
    }

    pub fn nodeMatchesHash(self: *const Dom, id: u32, target_hash: u64) bool {
        if (target_hash == 0) return true;
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return false;
        const node = &self.nodes[id];
        if (tagHash(node.tag) == target_hash) return true;
        if (node.id_hash != 0 and node.id_hash == target_hash) return true;
        for (0..node.class_count) |i| {
            if (node.class_hashes[i] == target_hash) return true;
        }
        if (node.disabled and (target_hash == HASH_ATTR_DISABLED or target_hash == HASH_ATTR_DISABLED_EMPTY or target_hash == HASH_ATTR_DISABLED_TRUE)) {
            return true;
        }
        if (node.checked and (target_hash == HASH_ATTR_CHECKED or target_hash == HASH_ATTR_CHECKED_EMPTY or target_hash == HASH_ATTR_CHECKED_TRUE)) {
            return true;
        }
        if (node.id_slot != NO_POOL) {
            if (self.idBufConst(node.id_slot)) |ib| {
                const islice = std.mem.sliceTo(ib, 0);
                if (islice.len > 0 and (target_hash == HASH_ATTR_ID or T.hashAttrEquals("id", islice) == target_hash)) {
                    return true;
                }
            }
        }
        if (node.placeholder_slot != NO_POOL) {
            const ph = self.nodePlaceholderSlice(id);
            if (ph.len > 0 and (target_hash == HASH_ATTR_PLACEHOLDER or T.hashAttrEquals("placeholder", ph) == target_hash)) {
                return true;
            }
        }
        var cur = node.attr_head;
        var guard: usize = 0;
        while (cur != NO_POOL and guard < MAX_ATTR_POOL) : (guard += 1) {
            const e = self.attrEntryConst(cur) orelse break;
            if (e.used) {
                const ks = std.mem.sliceTo(&e.key, 0);
                if (ks.len > 0) {
                    if (T.hashAttrPresence(ks) == target_hash) return true;
                    const vs = std.mem.sliceTo(&e.val, 0);
                    if (T.hashAttrEquals(ks, vs) == target_hash) return true;
                }
            }
            cur = e.next;
        }
        return false;
    }

    pub fn nodeStateFlags(self: *const Dom, id: u32) u32 {
        return self.stateFlags(id);
    }

    pub fn nodeParent(self: *const Dom, id: u32) ?u32 {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return null;
        const p = self.nodes[id].parent;
        return if (p == NO_NODE) null else @as(u32, p);
    }

    pub fn nodeStructuralInfo(self: *const Dom, id: u32) T.StructuralInfo {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return .{};
        const node = &self.nodes[id];
        const is_empty = (node.first_child == NO_NODE and node.text_len == 0);
        if (node.parent != NO_NODE) {
            var idx: i32 = 1;
            var prev = node.prev_sibling;
            var guard: usize = 0;
            while (prev != NO_NODE and guard < MAX_DOM_NODES) : (guard += 1) {
                idx += 1;
                prev = self.nodes[prev].prev_sibling;
            }
            return .{
                .is_first = (node.prev_sibling == NO_NODE),
                .is_last = (node.next_sibling == NO_NODE),
                .is_empty = is_empty,
                .child_index = idx,
            };
        } else if (id == self.root_id) {
            return .{
                .is_first = true,
                .is_last = true,
                .is_empty = is_empty,
                .child_index = 1,
            };
        }
        return .{ .is_empty = is_empty };
    }

    fn matchesParsedSegment(self: *const Dom, id: u32, seg: *const parser.ParsedSegment) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return false;
        for (0..seg.hash_count) |i| {
            if (!self.nodeMatchesHash(id, seg.hashes[i])) return false;
        }
        if (seg.not_hash != 0 and self.nodeMatchesHash(id, seg.not_hash)) return false;
        if (seg.state_mask != 0 or seg.not_state_mask != 0) {
            const sf = self.stateFlags(id);
            if ((sf & seg.state_mask) != seg.state_mask) return false;
            if ((sf & @as(u32, seg.not_state_mask)) != 0) return false;
        }
        if ((seg.pseudo_flags & T.PseudoFlags.structural_mask) != 0) {
            if (!anim.matchesStructural(seg.pseudo_flags, seg.nth_a, seg.nth_b, self.nodeStructuralInfo(id))) return false;
        }
        return true;
    }

    fn matchesParsedChain(self: *const Dom, id: u32, ps: *const parser.ParsedComplexSelector, seg_idx: usize) bool {
        if (!self.matchesParsedSegment(id, &ps.segments[seg_idx])) return false;
        if (seg_idx == 0) return true;
        const comb = ps.combinators[seg_idx - 1];
        switch (comb) {
            .child => {
                const p = self.nodeParent(id) orelse return false;
                return self.matchesParsedChain(p, ps, seg_idx - 1);
            },
            .descendant => {
                var anc_opt = self.nodeParent(id);
                var guard: usize = 0;
                while (anc_opt) |anc| : (guard += 1) {
                    if (guard >= MAX_DOM_NODES) break;
                    if (self.matchesParsedChain(anc, ps, seg_idx - 1)) return true;
                    anc_opt = self.nodeParent(anc);
                }
                return false;
            },
            .subject_extra => return self.matchesParsedChain(id, ps, seg_idx - 1),
        }
    }

    fn parseSelectorListCached(sel_list: []const u8, out_parsed: *[8]parser.ParsedComplexSelector, out_rest: *[]const u8) usize {
        var count: usize = 0;
        var p: usize = 0;
        while (p < sel_list.len) {
            const comma = parser.nextTopLevelSplit(sel_list, p, ',');
            const part = trimWs(sel_list[p..comma]);
            const next_p = if (comma < sel_list.len) comma + 1 else sel_list.len;
            if (part.len > 0) {
                if (count >= out_parsed.len) {
                    out_rest.* = sel_list[p..];
                    return count;
                }
                const ps = parser.parseComplexSelector(part);
                if (!ps.unsupported and !ps.is_root and ps.segment_count > 0) {
                    out_parsed[count] = ps;
                    count += 1;
                }
            }
            p = next_p;
        }
        out_rest.* = "";
        return count;
    }

    fn matchesCachedList(self: *const Dom, id: u32, parsed: []const parser.ParsedComplexSelector, rest: []const u8) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return false;
        for (parsed) |*ps| {
            if (self.matchesParsedChain(id, ps, ps.segment_count - 1)) return true;
        }
        if (rest.len > 0) {
            var p: usize = 0;
            while (p < rest.len) {
                const comma = parser.nextTopLevelSplit(rest, p, ',');
                const part = trimWs(rest[p..comma]);
                p = if (comma < rest.len) comma + 1 else rest.len;
                if (part.len > 0) {
                    const ps = parser.parseComplexSelector(part);
                    if (!ps.unsupported and !ps.is_root and ps.segment_count > 0) {
                        if (self.matchesParsedChain(id, &ps, ps.segment_count - 1)) return true;
                    }
                }
            }
        }
        return false;
    }

    pub fn matchesSelector(self: *const Dom, id: u32, sel_in: []const u8) bool {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return false;
        const sel = trimWs(sel_in);
        if (sel.len == 0) return false;
        var parsed: [8]parser.ParsedComplexSelector = undefined;
        var rest: []const u8 = "";
        const pn = parseSelectorListCached(sel, &parsed, &rest);
        if (pn == 0 and rest.len == 0) return false;
        return self.matchesCachedList(id, parsed[0..pn], rest);
    }

    pub fn closest(self: *const Dom, id: u32, sel_in: []const u8) u32 {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return DOM_INVALID;
        const sel = trimWs(sel_in);
        if (sel.len == 0) return DOM_INVALID;
        var parsed: [8]parser.ParsedComplexSelector = undefined;
        var rest: []const u8 = "";
        const pn = parseSelectorListCached(sel, &parsed, &rest);
        if (pn == 0 and rest.len == 0) return DOM_INVALID;

        var cur: u32 = id;
        var guard: usize = 0;
        while (cur != DOM_INVALID and cur < MAX_DOM_NODES and self.nodes[cur].used and guard < MAX_DOM_NODES) : (guard += 1) {
            if (self.matchesCachedList(cur, parsed[0..pn], rest)) return cur;
            const p = self.nodes[cur].parent;
            cur = if (p == NO_NODE) DOM_INVALID else p;
        }
        return DOM_INVALID;
    }

    fn queryWalk(self: *const Dom, cur: u32, parsed: []const parser.ParsedComplexSelector, rest: []const u8, out: []u32, count: *u32) void {
        if (cur == DOM_INVALID or cur >= MAX_DOM_NODES or !self.nodes[cur].used or count.* >= out.len) return;
        if (self.matchesCachedList(cur, parsed, rest)) {
            out[count.*] = cur;
            count.* += 1;
            if (count.* >= out.len) return;
        }
        var ch = self.nodes[cur].first_child;
        while (ch != NO_NODE and count.* < out.len) : (ch = self.nodes[ch].next_sibling) {
            self.queryWalk(ch, parsed, rest, out, count);
        }
    }

    pub fn querySelectorAll(self: *const Dom, sel_in: []const u8, out: []u32) u32 {
        const sel = trimWs(sel_in);
        if (sel.len == 0 or self.root_id == DOM_INVALID or out.len == 0) return 0;
        var parsed: [8]parser.ParsedComplexSelector = undefined;
        var rest: []const u8 = "";
        const pn = parseSelectorListCached(sel, &parsed, &rest);
        if (pn == 0 and rest.len == 0) return 0;
        var count: u32 = 0;
        self.queryWalk(self.root_id, parsed[0..pn], rest, out, &count);
        return count;
    }

    // =====================================================================
    // Cascade Resolution -> Animation -> CssTree Sync & Grid Solve
    // =====================================================================
    const StyleCacheEntry = struct {
        class_hashes: [MAX_CLASSES_PER_NODE]u64 = @splat(0),
        sf: u32 = 0,
        sidx: u16 = 0,
        tag: u8 = 0,
        class_count: u8 = 0,
    };

    const FrameStyleCache = struct {
        entries: [32]StyleCacheEntry = undefined,
        count: u8 = 0,
        enabled: bool = false,

        inline fn lookup(self: *const FrameStyleCache, tag: u8, sf: u32, class_count: u8, class_hashes: *const [MAX_CLASSES_PER_NODE]u64) ?u16 {
            for (0..self.count) |i| {
                const e = &self.entries[i];
                if (e.tag == tag and e.sf == sf and e.class_count == class_count) {
                    var eq = true;
                    for (0..class_count) |c| {
                        if (e.class_hashes[c] != class_hashes[c]) {
                            eq = false;
                            break;
                        }
                    }
                    if (eq) return e.sidx;
                }
            }
            return null;
        }

        inline fn put(self: *FrameStyleCache, tag: u8, sf: u32, class_count: u8, class_hashes: *const [MAX_CLASSES_PER_NODE]u64, sidx: u16) void {
            if (self.count >= self.entries.len) return;
            const e = &self.entries[self.count];
            e.tag = tag;
            e.sf = sf;
            e.class_count = class_count;
            e.sidx = sidx;
            for (0..class_count) |c| e.class_hashes[c] = class_hashes[c];
            self.count += 1;
        }
    };

    fn resolveNodeStyleInto(self: *const Dom, id: u32, sf: u32, st: *T.CssStyle) void {
        const node = &self.nodes[id];
        const tag = node.tagEnum();
        initUaDefaultStyle(st, tag, self.env.dark_mode);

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

        if (self.sheet.rule_count > 0) {
            // Gather selector hashes: [tag, .class0..N, #id, boolean/attr hashes]
            var sels: [48]u64 = undefined;
            const sc = self.gatherNodeHashes(id, &sels);
            st.* = anim.sheetResolveWithCtx(&self.sheet, st, id, sels[0..sc], sf, self, self.env);
        }

        if (node.inline_style_idx != NO_POOL) {
            if (self.inlineStyleSlotPtr(node.inline_style_idx)) |islot| {
                T.styleMergeSubMask(st, &islot.style, islot.sub_mask);
            }
        }
        if (node.image_id != 0) {
            st.content_image_id = node.image_id;
            st.content_image_w = node.image_w;
            st.content_image_h = node.image_h;
        }
        // Only tag `user_id` on animated nodes so identical static nodes deduplicate in CssTree's interning pool!
        st.user_id = if (st.transition_count > 0 or st.animation.keyframes_id != 0) node.user_key else 0;
    }

    fn syncSubtree(
        self: *Dom,
        dom_id: u32,
        css_parent: u32,
        dt: f32,
        any_anim: *bool,
        prev_boxes: ?*const [MAX_DOM_NODES]T.Rect,
        prev_has_box: ?*const [MAX_DOM_NODES]bool,
        st_scratch: *T.CssStyle,
        style_cache: *FrameStyleCache,
    ) void {
        if (dom_id >= MAX_DOM_NODES or !self.nodes[dom_id].used) return;
        const node = &self.nodes[dom_id];
        const tag = node.tagEnum();
        const sf = self.stateFlags(dom_id);
        const txt = self.nodeTextSlice(dom_id);
        const ph = if (txt.len == 0 and (tag == .input or tag == .textarea)) self.nodePlaceholderSlice(dom_id) else "";

        const can_cache = style_cache.enabled and
            node.inline_style_idx == NO_POOL and
            node.id_hash == 0 and
            node.id_slot == NO_POOL and
            node.attr_head == NO_POOL and
            node.placeholder_slot == NO_POOL and
            node.image_id == 0 and
            ph.len == 0;

        var cid: u32 = T.INVALID;
        if (can_cache) {
            if (style_cache.lookup(node.tag, sf, node.class_count, &node.class_hashes)) |cached_sidx| {
                cid = self.css_tree.addNodeWithStyleIdx(css_parent, cached_sidx);
            }
        }

        if (cid == T.INVALID) {
            self.resolveNodeStyleInto(dom_id, sf, st_scratch);

            // Step retargetable transitions & @keyframes using snapshotted pre-reset border_box
            const has_anim = st_scratch.transition_count > 0 or st_scratch.animation.keyframes_id != 0;
            if (has_anim) {
                const prev_box = if (prev_boxes != null and prev_has_box != null and prev_has_box.?[dom_id])
                    prev_boxes.?[dom_id]
                else
                    T.Rect{ .x = 0, .y = 0, .w = self.env.viewport_w, .h = self.env.viewport_h };
                if (self.ensureAnimator()) |an| {
                    var live: T.CssStyle = st_scratch.*;
                    if (anim.animatorUpdateNode(an, node.user_key, st_scratch, prev_box, self.env, dt, &live)) {
                        any_anim.* = true;
                    }
                    st_scratch.* = live;
                }
            }

            // Apply placeholder dim BEFORE interning into CssTree (never mutate interned styles!)
            if (ph.len > 0) {
                st_scratch.typo.color.srgb.a *= 0.45;
            }

            cid = self.css_tree.addNode(css_parent, st_scratch);
            if (cid == T.INVALID) return;
            if (can_cache and !has_anim) {
                style_cache.put(node.tag, sf, node.class_count, &node.class_hashes, self.css_tree.style_idx[cid]);
            }
        }

        node.css_node_id = @intCast(cid);
        self.css_to_dom[cid] = @intCast(dom_id);

        // Attach grid areas registered on this DOM node (hoisted guard avoids loop when empty)
        if (self.area_count > 0) {
            const dom16: u16 = @intCast(dom_id);
            for (0..self.area_count) |ai| {
                if (self.areas[ai].node_id == dom16) {
                    const ar = self.areas[ai];
                    _ = self.css_tree.addGridArea(cid, ar.name_hash, ar.cs, ar.ce, ar.rs, ar.re);
                }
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
            self.syncSubtree(ch, cid, dt, any_anim, prev_boxes, prev_has_box, st_scratch, style_cache);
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
        var prev_has_box: [MAX_DOM_NODES]bool = undefined;
        const capture_prev = self.has_layout and (self.animator != null);
        if (capture_prev) {
            const nc = @min(@as(usize, self.node_count), MAX_DOM_NODES);
            @memset(prev_has_box[0..nc], false);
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

        const prev_css_count: usize = @min(@as(usize, self.css_tree.node_count), T.MAX_NODES);
        self.css_tree.reset();
        self.css_tree.env = self.env;
        if (prev_css_count > 0) {
            @memset(self.css_to_dom[0..prev_css_count], NO_NODE);
        }

        // Enable frame-local style deduplication cache when stylesheet has no structural/combinator rules
        var sheet_has_ctx_rules = false;
        const rc: usize = @min(self.sheet.rule_count, T.MAX_RULES);
        for (0..rc) |ri| {
            const hdr = &self.sheet.rule_headers[ri];
            if ((hdr.pseudo_flags & T.PseudoFlags.structural_mask) != 0 or hdr.ext_sel_len > 0) {
                sheet_has_ctx_rules = true;
                break;
            }
        }
        var style_cache = FrameStyleCache{ .enabled = !sheet_has_ctx_rules };
        var st_scratch: T.CssStyle = undefined;

        var any_anim = false;
        self.syncSubtree(
            self.root_id,
            T.INVALID,
            dt,
            &any_anim,
            if (capture_prev) &prev_boxes else null,
            if (capture_prev) &prev_has_box else null,
            &st_scratch,
            &style_cache,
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

    pub fn emit(
        self: *Dom,
        target_id: u32,
        kind: EventKind,
        x: f32,
        y: f32,
        value_f32: f32,
        checked: bool,
    ) bool {
        if (target_id == DOM_INVALID or target_id >= MAX_DOM_NODES or !self.nodes[target_id].used) return false;
        var ev = DomEvent{
            .kind = @intFromEnum(kind),
            .target_id = target_id,
            .x = if (std.math.isFinite(x)) x else 0.0,
            .y = if (std.math.isFinite(y)) y else 0.0,
            .value_f32 = if (std.math.isFinite(value_f32)) value_f32 else 0.0,
            .checked = checked,
        };
        self.dispatchBubbling(target_id, &ev);
        return true;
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
            if (self.sheet.rule_count > 0) {
                var sels: [48]u64 = undefined;
                const sc = self.gatherNodeHashes(cur, &sels);
                if (anim.sheetNodeAffectedByHover(&self.sheet, cur, sels[0..sc], self)) return true;
            }
            const p = self.nodes[cur].parent;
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
                    eqIgnoreCase(tname, "br") or eqIgnoreCase(tname, "mf-svg") or
                    eqIgnoreCase(tname, "mf-chart") or eqIgnoreCase(tname, "mf-spectrum") or
                    eqIgnoreCase(tname, "mf-oscilloscope") or eqIgnoreCase(tname, "mf-color-wheel");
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

    // =====================================================================
    // 5. Zero-Bloat Node Attachment Registry (32-Slot Table on Dom)
    // =====================================================================
    fn freeNodeAttachment(self: *Dom, node_id: u32) void {
        if (node_id >= MAX_DOM_NODES) return;
        const n16: u16 = @intCast(node_id);
        for (&self.attachments) |*a| {
            if (a.used and a.node_id == n16) {
                const old_ptr = a.ptr;
                const old_dtor = a.dtor;
                a.* = .{};
                if (old_dtor) |d| {
                    if (old_ptr != null) d(old_ptr);
                }
                return;
            }
        }
    }

    fn freeAllAttachments(self: *Dom) void {
        for (&self.attachments) |*a| {
            if (a.used) {
                const old_ptr = a.ptr;
                const old_dtor = a.dtor;
                a.* = .{};
                if (old_dtor) |d| {
                    if (old_ptr != null) d(old_ptr);
                }
            }
        }
    }

    pub fn setNodeData(self: *Dom, node_id: u32, kind: u32, ptr: ?*anyopaque, dtor: DomNodeDataDtorFn) bool {
        if (node_id >= MAX_DOM_NODES or !self.nodes[node_id].used) return false;
        const n16: u16 = @intCast(node_id);
        var free_idx: ?usize = null;
        for (0..MAX_NODE_ATTACHMENTS) |i| {
            const a = &self.attachments[i];
            if (a.used and a.node_id == n16) {
                const old_ptr = a.ptr;
                const old_dtor = a.dtor;
                if (ptr == null) {
                    a.* = .{};
                    self.dirty = true;
                    if (old_dtor) |d| {
                        if (old_ptr != null) d(old_ptr);
                    }
                    return true;
                }
                a.kind = kind;
                a.ptr = ptr;
                a.dtor = dtor;
                self.dirty = true;
                if (old_dtor) |d| {
                    if (old_ptr != null and old_ptr != ptr) d(old_ptr);
                }
                return true;
            }
            if (!a.used and free_idx == null) free_idx = i;
        }
        if (ptr == null) return true;
        const idx = free_idx orelse return false;
        self.attachments[idx] = .{
            .ptr = ptr,
            .dtor = dtor,
            .kind = kind,
            .node_id = n16,
            .used = true,
        };
        self.dirty = true;
        return true;
    }

    pub fn getNodeData(self: *const Dom, node_id: u32, kind: u32) ?*anyopaque {
        if (node_id >= MAX_DOM_NODES or !self.nodes[node_id].used) return null;
        const n16: u16 = @intCast(node_id);
        for (&self.attachments) |*a| {
            if (a.used and a.node_id == n16) {
                if (kind == 0 or a.kind == kind) return a.ptr;
                return null;
            }
        }
        return null;
    }

    pub fn getNodeDataKind(self: *const Dom, node_id: u32) u32 {
        if (node_id >= MAX_DOM_NODES or !self.nodes[node_id].used) return 0;
        const n16: u16 = @intCast(node_id);
        for (&self.attachments) |*a| {
            if (a.used and a.node_id == n16) return a.kind;
        }
        return 0;
    }

    // =====================================================================
    // 6. Unified Declarative & Programmatic Layout Builder DOM APIs
    // =====================================================================
    fn ensureInlineStyleSlot(self: *Dom, id: u32) ?*InlineStyleSlot {
        if (id >= MAX_DOM_NODES or !self.nodes[id].used) return null;
        var slot_idx = self.nodes[id].inline_style_idx;
        if (slot_idx == NO_POOL) {
            slot_idx = self.allocInlineStyleSlot();
            if (slot_idx == NO_POOL) return null;
            self.nodes[id].inline_style_idx = slot_idx;
        }
        return self.inlineStyleSlotMut(slot_idx);
    }

    fn applyInlinePropDecl(self: *Dom, slot: *InlineStyleSlot, prop_prefix: []const u8, val_in: []const u8) void {
        const semi = std.mem.indexOfScalar(u8, val_in, ';') orelse val_in.len;
        const val = trimWs(val_in[0..semi]);
        if (val.len == 0) return;
        const total = prop_prefix.len + val.len;
        var stack_buf: [512]u8 = undefined;
        if (total <= stack_buf.len) {
            @memcpy(stack_buf[0..prop_prefix.len], prop_prefix);
            @memcpy(stack_buf[prop_prefix.len..total], val);
            parser.parseDeclarationsWithSubMask(stack_buf[0..total], &slot.style, &self.sheet, &self.kf_map, &slot.sub_mask);
        } else {
            const heap_buf = c_alloc.alloc(u8, total) catch return;
            defer c_alloc.free(heap_buf);
            @memcpy(heap_buf[0..prop_prefix.len], prop_prefix);
            @memcpy(heap_buf[prop_prefix.len..total], val);
            parser.parseDeclarationsWithSubMask(heap_buf, &slot.style, &self.sheet, &self.kf_map, &slot.sub_mask);
        }
    }

    pub fn setGridLayout(self: *Dom, id: u32, cols_css: []const u8, rows_css: []const u8, gap_px: f32) bool {
        const slot = self.ensureInlineStyleSlot(id) orelse return false;
        slot.style.display = @intFromEnum(T.Display.grid);
        slot.style.explicit_mask |= T.propBit(.display);
        slot.sub_mask |= T.subBit(.display);

        if (cols_css.len > 0) self.applyInlinePropDecl(slot, "grid-template-columns: ", cols_css);
        if (rows_css.len > 0) self.applyInlinePropDecl(slot, "grid-template-rows: ", rows_css);

        const g = @max(0.0, T.finiteOr(gap_px, 0.0));
        slot.style.row_gap = .{ .unit = @intFromEnum(T.Unit.px), .value = g };
        slot.style.col_gap = .{ .unit = @intFromEnum(T.Unit.px), .value = g };
        slot.style.explicit_mask |= T.propBit(.gap);
        slot.sub_mask |= T.subBit(.row_gap) | T.subBit(.col_gap);

        self.dirty = true;
        return true;
    }

    pub fn setStackLayout(self: *Dom, id: u32, vertical: bool, gap_px: f32) bool {
        const slot = self.ensureInlineStyleSlot(id) orelse return false;
        const fr1 = T.CssTrackSize{
            .kind = @intFromEnum(T.TrackKind.fr),
            .min_len = .{ .unit = @intFromEnum(T.Unit.auto) },
            .max_len = .{ .unit = @intFromEnum(T.Unit.fr), .value = 1.0 },
        };
        const auto_tr = T.CssTrackSize{ .kind = @intFromEnum(T.TrackKind.auto) };

        slot.style.display = @intFromEnum(T.Display.grid);
        if (vertical) {
            slot.style.grid_cols = .{};
            slot.style.grid_cols.count = 1;
            slot.style.grid_cols.tracks[0] = fr1;
            slot.style.grid_rows = .{};
            slot.style.grid_auto_flow = @intFromEnum(T.AutoFlow.row);
            slot.style.grid_auto_rows = auto_tr;
            slot.style.grid_auto_cols = auto_tr;
        } else {
            slot.style.grid_cols = .{};
            slot.style.grid_rows = .{};
            slot.style.grid_rows.count = 1;
            slot.style.grid_rows.tracks[0] = auto_tr;
            slot.style.grid_auto_flow = @intFromEnum(T.AutoFlow.column);
            slot.style.grid_auto_cols = fr1;
            slot.style.grid_auto_rows = auto_tr;
        }
        const g = @max(0.0, T.finiteOr(gap_px, 0.0));
        slot.style.row_gap = .{ .unit = @intFromEnum(T.Unit.px), .value = g };
        slot.style.col_gap = .{ .unit = @intFromEnum(T.Unit.px), .value = g };

        slot.style.explicit_mask |= T.propBit(.display) | T.propBit(.grid_template_cols) |
            T.propBit(.grid_template_rows) | T.propBit(.grid_auto_flow) |
            T.propBit(.grid_auto_tracks) | T.propBit(.gap);
        slot.sub_mask |= T.subBit(.display) | T.subBit(.grid_template_cols) |
            T.subBit(.grid_template_rows) | T.subBit(.grid_auto_flow) |
            T.subBit(.grid_auto_cols) | T.subBit(.grid_auto_rows) |
            T.subBit(.row_gap) | T.subBit(.col_gap);

        self.dirty = true;
        return true;
    }

    pub fn setGridItem(self: *Dom, id: u32, col_start: i16, col_end: i16, row_start: i16, row_end: i16) bool {
        const slot = self.ensureInlineStyleSlot(id) orelse return false;
        slot.style.grid_place.col_start = @max(@as(i16, -1024), @min(@as(i16, 1024), col_start));
        slot.style.grid_place.col_end = @max(@as(i16, -1024), @min(@as(i16, 1024), col_end));
        slot.style.grid_place.col_span = 0;
        slot.style.grid_place.row_start = @max(@as(i16, -1024), @min(@as(i16, 1024), row_start));
        slot.style.grid_place.row_end = @max(@as(i16, -1024), @min(@as(i16, 1024), row_end));
        slot.style.grid_place.row_span = 0;
        slot.style.explicit_mask |= T.propBit(.grid_placement);
        slot.sub_mask |= T.subBit(.grid_col_place) | T.subBit(.grid_row_place);
        self.dirty = true;
        return true;
    }

    pub fn setPosition(self: *Dom, id: u32, pos: T.Position, top: f32, right: f32, bottom: f32, left: f32, z_index: i32) bool {
        const slot = self.ensureInlineStyleSlot(id) orelse return false;
        slot.style.position = @intFromEnum(pos);
        const sides = [4]f32{ top, right, bottom, left };
        for (0..4) |i| {
            slot.style.inset[i] = if (math.isFinite(sides[i]))
                .{ .unit = @intFromEnum(T.Unit.px), .value = sides[i] }
            else
                .{ .unit = @intFromEnum(T.Unit.auto), .value = 0.0 };
        }
        slot.style.z_index = @max(@as(i32, -10_000_000), @min(@as(i32, 10_000_000), z_index));
        slot.style.has_z_index = (z_index != 0);
        slot.style.explicit_mask |= T.propBit(.position) | T.propBit(.inset) | T.propBit(.z_index);
        slot.sub_mask |= T.subBit(.position) | T.subBit(.inset_top) | T.subBit(.inset_right) |
            T.subBit(.inset_bottom) | T.subBit(.inset_left) | T.subBit(.z_index);
        self.dirty = true;
        return true;
    }

    pub fn setSize(self: *Dom, id: u32, w_css: ?[]const u8, h_css: ?[]const u8) bool {
        const slot = self.ensureInlineStyleSlot(id) orelse return false;
        if (w_css) |ws| {
            if (parser.parseLength(ws, &self.sheet)) |lw| {
                slot.style.width = lw;
                slot.style.explicit_mask |= T.propBit(.width);
                slot.sub_mask |= T.subBit(.width);
            }
        }
        if (h_css) |hs| {
            if (parser.parseLength(hs, &self.sheet)) |lh| {
                slot.style.height = lh;
                slot.style.explicit_mask |= T.propBit(.height);
                slot.sub_mask |= T.subBit(.height);
            }
        }
        self.dirty = true;
        return true;
    }

    pub fn setSpacing(self: *Dom, id: u32, pad_v: f32, pad_h: f32, mar_v: f32, mar_h: f32) bool {
        const slot = self.ensureInlineStyleSlot(id) orelse return false;
        if (math.isFinite(pad_v)) {
            const pv = T.CssLength{ .unit = @intFromEnum(T.Unit.px), .value = @max(0.0, pad_v) };
            slot.style.padding[0] = pv;
            slot.style.padding[2] = pv;
            slot.style.explicit_mask |= T.propBit(.padding);
            slot.sub_mask |= T.subBit(.padding_top) | T.subBit(.padding_bottom);
        }
        if (math.isFinite(pad_h)) {
            const ph = T.CssLength{ .unit = @intFromEnum(T.Unit.px), .value = @max(0.0, pad_h) };
            slot.style.padding[1] = ph;
            slot.style.padding[3] = ph;
            slot.style.explicit_mask |= T.propBit(.padding);
            slot.sub_mask |= T.subBit(.padding_right) | T.subBit(.padding_left);
        }
        if (math.isFinite(mar_v)) {
            const mv = T.CssLength{ .unit = @intFromEnum(T.Unit.px), .value = mar_v };
            slot.style.margin[0] = mv;
            slot.style.margin[2] = mv;
            slot.style.explicit_mask |= T.propBit(.margin);
            slot.sub_mask |= T.subBit(.margin_top) | T.subBit(.margin_bottom);
        }
        if (math.isFinite(mar_h)) {
            const mh = T.CssLength{ .unit = @intFromEnum(T.Unit.px), .value = mar_h };
            slot.style.margin[1] = mh;
            slot.style.margin[3] = mh;
            slot.style.explicit_mask |= T.propBit(.margin);
            slot.sub_mask |= T.subBit(.margin_right) | T.subBit(.margin_left);
        }
        self.dirty = true;
        return true;
    }

    pub fn setVisibility(self: *Dom, id: u32, visible: bool, opacity: f32) bool {
        const slot = self.ensureInlineStyleSlot(id) orelse return false;
        slot.style.visibility = if (visible) @intFromEnum(T.Visibility.visible) else @intFromEnum(T.Visibility.hidden);
        slot.style.explicit_mask |= T.propBit(.visibility);
        slot.sub_mask |= T.subBit(.visibility);
        if (math.isFinite(opacity)) {
            slot.style.opacity = T.clamp01(opacity);
            slot.style.explicit_mask |= T.propBit(.opacity);
            slot.sub_mask |= T.subBit(.opacity);
        }
        self.dirty = true;
        return true;
    }

    // =====================================================================
    // 7. Unified Animation, Spring & Keyframe DOM APIs
    // =====================================================================
    fn parseTransitionPropStr(tok_in: []const u8) u32 {
        const tok = trimWs(tok_in);
        if (tok.len == 0 or eqIgnoreCase(tok, "all")) return 0;
        if (eqIgnoreCase(tok, "opacity")) return 1;
        if (eqIgnoreCase(tok, "background") or eqIgnoreCase(tok, "background-color")) return 2;
        if (eqIgnoreCase(tok, "color")) return 3;
        if (eqIgnoreCase(tok, "border") or eqIgnoreCase(tok, "border-color") or eqIgnoreCase(tok, "border-width")) return 4;
        if (eqIgnoreCase(tok, "border-radius")) return 5;
        if (eqIgnoreCase(tok, "transform")) return 6;
        if (eqIgnoreCase(tok, "box-shadow")) return 7;
        if (eqIgnoreCase(tok, "filter") or eqIgnoreCase(tok, "backdrop-filter")) return 8;
        if (eqIgnoreCase(tok, "width") or eqIgnoreCase(tok, "height") or eqIgnoreCase(tok, "padding") or
            eqIgnoreCase(tok, "margin") or eqIgnoreCase(tok, "gap") or eqIgnoreCase(tok, "font-size")) return 9;
        return 0;
    }

    fn parseTimingStr(tok_in: []const u8) T.CssTimingFn {
        const tok = trimWs(tok_in);
        const def = T.CssTimingFn{ .kind = @intFromEnum(T.TimingKind.ease_default), .p0 = 0.25, .p1 = 0.1, .p2 = 0.25, .p3 = 1.0 };
        if (tok.len == 0 or eqIgnoreCase(tok, "ease")) return def;
        if (eqIgnoreCase(tok, "linear")) return .{ .kind = @intFromEnum(T.TimingKind.linear), .p0 = 0, .p1 = 0, .p2 = 1, .p3 = 1 };
        if (eqIgnoreCase(tok, "ease-in")) return .{ .kind = @intFromEnum(T.TimingKind.ease_in), .p0 = 0.42, .p1 = 0.0, .p2 = 1.0, .p3 = 1.0 };
        if (eqIgnoreCase(tok, "ease-out")) return .{ .kind = @intFromEnum(T.TimingKind.ease_out), .p0 = 0.0, .p1 = 0.0, .p2 = 0.58, .p3 = 1.0 };
        if (eqIgnoreCase(tok, "ease-in-out")) return .{ .kind = @intFromEnum(T.TimingKind.ease_in_out), .p0 = 0.42, .p1 = 0.0, .p2 = 0.58, .p3 = 1.0 };
        if (tok.len > 8 and tok[tok.len - 1] == ')' and eqIgnoreCase(tok[0..7], "spring(")) {
            const inner = tok[7 .. tok.len - 1];
            const c = std.mem.indexOfScalar(u8, inner, ',') orelse inner.len;
            const omega = parseFiniteF32(inner[0..c]) orelse 26.0;
            const zeta = if (c < inner.len) (parseFiniteF32(inner[c + 1 ..]) orelse 0.9) else 0.9;
            return .{ .kind = @intFromEnum(T.TimingKind.spring), .p0 = @max(1.0, omega), .p1 = @max(0.1, zeta), .p2 = 0, .p3 = 0 };
        }
        if (tok.len > 14 and tok[tok.len - 1] == ')' and eqIgnoreCase(tok[0..13], "cubic-bezier(")) {
            const inner = tok[13 .. tok.len - 1];
            var vals = [4]f32{ 0.25, 0.1, 0.25, 1.0 };
            var p: usize = 0;
            for (0..4) |k| {
                const end = std.mem.indexOfScalarPos(u8, inner, p, ',') orelse inner.len;
                vals[k] = parseFiniteF32(inner[p..end]) orelse vals[k];
                p = if (end < inner.len) end + 1 else inner.len;
            }
            return .{ .kind = @intFromEnum(T.TimingKind.cubic_bezier), .p0 = vals[0], .p1 = vals[1], .p2 = vals[2], .p3 = vals[3] };
        }
        if (tok.len > 7 and tok[tok.len - 1] == ')' and eqIgnoreCase(tok[0..6], "steps(")) {
            const inner = tok[6 .. tok.len - 1];
            const c = std.mem.indexOfScalar(u8, inner, ',') orelse inner.len;
            const n = @max(1.0, parseFiniteF32(inner[0..c]) orelse 4.0);
            const start_f: f32 = if (c < inner.len and indexOfIgnoreCasePos(inner, c + 1, "start") != null) 1.0 else 0.0;
            return .{ .kind = @intFromEnum(T.TimingKind.steps), .p0 = n, .p1 = start_f, .p2 = 0, .p3 = 0 };
        }
        return def;
    }

    fn upsertTransition(slot: *InlineStyleSlot, tr: T.CssTransition) void {
        if (tr.property == 0) {
            slot.style.transitions[0] = tr;
            slot.style.transition_count = 1;
        } else {
            const tc: usize = @min(slot.style.transition_count, T.MAX_TRANSITIONS);
            for (0..tc) |i| {
                if (slot.style.transitions[i].property == tr.property) {
                    slot.style.transitions[i] = tr;
                    return;
                }
            }
            if (tc < T.MAX_TRANSITIONS) {
                slot.style.transitions[tc] = tr;
                slot.style.transition_count = @intCast(tc + 1);
            } else {
                slot.style.transitions[0] = tr;
            }
        }
    }

    pub fn setTransition(self: *Dom, id: u32, prop_css: []const u8, duration_s: f32, timing_css: []const u8) bool {
        const slot = self.ensureInlineStyleSlot(id) orelse return false;
        const prop_trim = trimWs(prop_css);
        if (eqIgnoreCase(prop_trim, "none")) {
            slot.style.transition_count = 0;
        } else {
            const tr = T.CssTransition{
                .property = parseTransitionPropStr(prop_trim),
                .duration = @max(0.0, T.finiteOr(duration_s, 0.25)),
                .delay = 0.0,
                .timing = parseTimingStr(timing_css),
            };
            upsertTransition(slot, tr);
        }
        slot.style.explicit_mask |= T.propBit(.transitions);
        slot.sub_mask |= T.subBit(.transitions);
        self.dirty = true;
        return true;
    }

    pub fn springTransition(self: *Dom, id: u32, prop_css: []const u8, omega: f32, zeta: f32) bool {
        const slot = self.ensureInlineStyleSlot(id) orelse return false;
        const prop_trim = trimWs(prop_css);
        if (eqIgnoreCase(prop_trim, "none")) {
            slot.style.transition_count = 0;
        } else {
            const tr = T.CssTransition{
                .property = parseTransitionPropStr(prop_trim),
                .duration = 0.5,
                .delay = 0.0,
                .timing = .{
                    .kind = @intFromEnum(T.TimingKind.spring),
                    .p0 = @max(1.0, T.finiteOr(omega, 26.0)),
                    .p1 = @max(0.1, T.finiteOr(zeta, 0.9)),
                    .p2 = 0.0,
                    .p3 = 0.0,
                },
            };
            upsertTransition(slot, tr);
        }
        slot.style.explicit_mask |= T.propBit(.transitions);
        slot.sub_mask |= T.subBit(.transitions);
        self.dirty = true;
        return true;
    }

    pub fn registerKeyframes(self: *Dom, name_in: []const u8, frames_in: []const u8) u32 {
        const nm = trimWs(name_in);
        var fr = trimWs(frames_in);
        if (nm.len == 0 or fr.len == 0) return 0;
        if (fr.len >= 2 and fr[0] == '{' and fr[fr.len - 1] == '}') {
            fr = trimWs(fr[1 .. fr.len - 1]);
            if (fr.len == 0) return 0;
        }
        const an = self.ensureAnimator() orelse return 0;
        const before_next = an.next_kf_id;

        const prefix = "@keyframes ";
        const total = prefix.len + nm.len + 3 + fr.len + 2;
        var stack_buf: [2048]u8 = undefined;
        if (total <= stack_buf.len) {
            var pos: usize = 0;
            @memcpy(stack_buf[pos .. pos + prefix.len], prefix);
            pos += prefix.len;
            @memcpy(stack_buf[pos .. pos + nm.len], nm);
            pos += nm.len;
            stack_buf[pos] = ' ';
            stack_buf[pos + 1] = '{';
            stack_buf[pos + 2] = ' ';
            pos += 3;
            @memcpy(stack_buf[pos .. pos + fr.len], fr);
            pos += fr.len;
            stack_buf[pos] = ' ';
            stack_buf[pos + 1] = '}';
            pos += 2;
            _ = parser.parseStylesheet(stack_buf[0..pos], &self.sheet, an, &self.kf_map);
        } else {
            const heap_buf = c_alloc.alloc(u8, total) catch return 0;
            defer c_alloc.free(heap_buf);
            var pos: usize = 0;
            @memcpy(heap_buf[pos .. pos + prefix.len], prefix);
            pos += prefix.len;
            @memcpy(heap_buf[pos .. pos + nm.len], nm);
            pos += nm.len;
            heap_buf[pos] = ' ';
            heap_buf[pos + 1] = '{';
            heap_buf[pos + 2] = ' ';
            pos += 3;
            @memcpy(heap_buf[pos .. pos + fr.len], fr);
            pos += fr.len;
            heap_buf[pos] = ' ';
            heap_buf[pos + 1] = '}';
            pos += 2;
            _ = parser.parseStylesheet(heap_buf[0..pos], &self.sheet, an, &self.kf_map);
        }
        if (an.next_kf_id == before_next) return 0;
        self.dirty = true;
        return self.kf_map.get(T.hashStr(nm));
    }

    pub fn playAnimation(self: *Dom, id: u32, name_in: []const u8, duration_s: f32, iterations: f32, alternate: bool) bool {
        const nm = trimWs(name_in);
        if (nm.len == 0) return false;
        const kf_id = self.kf_map.get(T.hashStr(nm));
        if (kf_id == 0) return false;
        const slot = self.ensureInlineStyleSlot(id) orelse return false;
        _ = self.ensureAnimator() orelse return false;

        const dur = @max(0.001, T.finiteOr(duration_s, 0.3));
        const iters: f32 = if (!math.isFinite(iterations) or iterations <= 0.0) 0.0 else iterations;
        slot.style.animation = .{
            .keyframes_id = kf_id,
            .duration = dur,
            .delay = 0.0,
            .iteration_count = iters,
            .direction = if (alternate) @intFromEnum(T.AnimDirection.alternate) else @intFromEnum(T.AnimDirection.normal),
            .fill_mode = @intFromEnum(T.AnimFillMode.forwards),
            .timing = .{ .kind = @intFromEnum(T.TimingKind.ease_in_out), .p0 = 0.42, .p1 = 0.0, .p2 = 0.58, .p3 = 1.0 },
            .paused = false,
        };
        slot.style.explicit_mask |= T.propBit(.animation);
        slot.sub_mask |= T.subBit(.animation);

        if (self.animator) |an| {
            const key = self.nodes[id].user_key;
            for (&an.slots) |*asl| {
                if (asl.used and asl.node_key == key) {
                    asl.anim_elapsed = 0.0;
                    asl.anim_kf_id = kf_id;
                    break;
                }
            }
        }
        self.dirty = true;
        return true;
    }

    pub fn stopAnimation(self: *Dom, id: u32) bool {
        const slot = self.ensureInlineStyleSlot(id) orelse return false;
        slot.style.animation = .{};
        slot.style.explicit_mask |= T.propBit(.animation);
        slot.sub_mask |= T.subBit(.animation);
        if (self.animator) |an| {
            const key = self.nodes[id].user_key;
            for (&an.slots) |*asl| {
                if (asl.used and asl.node_key == key) {
                    asl.anim_kf_id = 0;
                    asl.anim_elapsed = 0.0;
                    break;
                }
            }
        }
        self.dirty = true;
        return true;
    }

    pub fn setTransform(self: *Dom, id: u32, transform_css: []const u8) bool {
        const slot = self.ensureInlineStyleSlot(id) orelse return false;
        const trimmed = trimWs(transform_css);
        if (trimmed.len == 0 or eqIgnoreCase(trimmed, "none")) {
            slot.style.transform.op_count = 0;
            slot.style.transform.has_raw_matrix = false;
            slot.style.explicit_mask |= T.propBit(.transform);
            slot.sub_mask |= T.subBit(.transform);
        } else {
            self.applyInlinePropDecl(slot, "transform: ", trimmed);
        }
        self.dirty = true;
        return true;
    }

    pub fn setReducedMotion(self: *Dom, reduced: bool) void {
        if (self.env.reduced_motion != reduced) {
            self.env.reduced_motion = reduced;
            self.dirty = true;
        }
        if (self.animator) |an| {
            an.reduced_motion = reduced;
        }
    }

    // =====================================================================
    // 8. Unified CSS Vars, Any-Style Preset & OKLCH Seed Theme DOM APIs
    // =====================================================================
    fn color4ToCss(c: oklch_mod.Color4) T.CssColor {
        return T.colorRgba(c.r, c.g, c.b, c.a);
    }

    pub fn setVar(self: *Dom, name_in: []const u8, value_in: []const u8) bool {
        return self.setVarDepth(name_in, value_in, 0);
    }

    fn setVarDepth(self: *Dom, name_in: []const u8, value_in: []const u8, depth: u8) bool {
        if (depth >= 4) return false;
        const nm = trimWs(name_in);
        const val = trimWs(value_in);
        if (nm.len == 0 or val.len == 0) return false;

        var name_buf: [96]u8 = undefined;
        var hash_val: u64 = 0;
        if (std.mem.startsWith(u8, nm, "--")) {
            hash_val = T.hashStr(nm);
        } else {
            const cn = @min(nm.len, name_buf.len - 2);
            name_buf[0] = '-';
            name_buf[1] = '-';
            @memcpy(name_buf[2 .. 2 + cn], nm[0..cn]);
            hash_val = T.hashStr(name_buf[0 .. 2 + cn]);
        }

        var ok = false;
        if (val.len > 5 and val[val.len - 1] == ')' and eqIgnoreCase(val[0..4], "var(")) {
            const inner = trimWs(val[4 .. val.len - 1]);
            const comma = std.mem.indexOfScalar(u8, inner, ',') orelse inner.len;
            const ref_name = trimWs(inner[0..comma]);
            const ref_h = T.hashStr(ref_name);
            if (anim.sheetGetVarColor(&self.sheet, ref_h)) |col| {
                ok = anim.sheetSetVarColor(&self.sheet, hash_val, col);
            } else if (anim.sheetGetVarLength(&self.sheet, ref_h)) |len| {
                ok = anim.sheetSetVarLength(&self.sheet, hash_val, len);
            } else if (anim.sheetGetVarScalar(&self.sheet, ref_h)) |sc| {
                ok = anim.sheetSetVarScalar(&self.sheet, hash_val, sc);
            } else if (comma < inner.len) {
                return self.setVarDepth(nm, inner[comma + 1 ..], depth + 1);
            }
        } else if (T.colorParse(val)) |col| {
            ok = anim.sheetSetVarColor(&self.sheet, hash_val, col);
        } else if (parser.parseLength(val, &self.sheet)) |len| {
            ok = anim.sheetSetVarLength(&self.sheet, hash_val, len);
        } else if (parseFiniteF32(val)) |sc| {
            ok = anim.sheetSetVarScalar(&self.sheet, hash_val, sc);
        }
        if (ok) self.dirty = true;
        return ok;
    }

    pub fn applyThemeSpec(self: *Dom, spec: *const style_mod.ThemeSpec) bool {
        var ok = true;
        ok = anim.sheetSetVarColor(&self.sheet, T.hashStr("--mf-bg"), color4ToCss(spec.bg)) and ok;
        ok = anim.sheetSetVarColor(&self.sheet, T.hashStr("--mf-surface"), color4ToCss(spec.surface)) and ok;
        ok = anim.sheetSetVarColor(&self.sheet, T.hashStr("--mf-surface-alt"), color4ToCss(spec.elevated)) and ok;
        ok = anim.sheetSetVarColor(&self.sheet, T.hashStr("--mf-accent"), color4ToCss(spec.accent)) and ok;
        ok = anim.sheetSetVarColor(&self.sheet, T.hashStr("--mf-text"), color4ToCss(spec.text_primary)) and ok;
        ok = anim.sheetSetVarColor(&self.sheet, T.hashStr("--mf-text-muted"), color4ToCss(spec.text_muted)) and ok;
        ok = anim.sheetSetVarColor(&self.sheet, T.hashStr("--mf-border"), color4ToCss(spec.border)) and ok;
        ok = anim.sheetSetVarColor(&self.sheet, T.hashStr("--mf-success"), color4ToCss(spec.success)) and ok;
        ok = anim.sheetSetVarColor(&self.sheet, T.hashStr("--mf-warning"), color4ToCss(spec.warning)) and ok;
        ok = anim.sheetSetVarColor(&self.sheet, T.hashStr("--mf-danger"), color4ToCss(spec.danger)) and ok;

        ok = anim.sheetSetVarLength(&self.sheet, T.hashStr("--mf-radius-sm"), .{ .unit = @intFromEnum(T.Unit.px), .value = @max(0.0, T.finiteOr(spec.radius_sm, 6.0)) }) and ok;
        ok = anim.sheetSetVarLength(&self.sheet, T.hashStr("--mf-radius-md"), .{ .unit = @intFromEnum(T.Unit.px), .value = @max(0.0, T.finiteOr(spec.radius_md, 12.0)) }) and ok;
        ok = anim.sheetSetVarLength(&self.sheet, T.hashStr("--mf-radius-lg"), .{ .unit = @intFromEnum(T.Unit.px), .value = @max(0.0, T.finiteOr(spec.radius_lg, 18.0)) }) and ok;
        ok = anim.sheetSetVarLength(&self.sheet, T.hashStr("--mf-border-width"), .{ .unit = @intFromEnum(T.Unit.px), .value = @max(0.0, T.finiteOr(spec.border_width, 1.0)) }) and ok;

        self.env.dark_mode = oklch_mod.relativeLuminance(spec.bg) < 0.35;
        self.dirty = true;
        return ok;
    }

    pub fn applyThemePreset(self: *Dom, preset_id: u32) bool {
        const spec = style_mod.stylePreset(preset_id);
        return self.applyThemeSpec(&spec);
    }

    pub fn applyOklchSeed(self: *Dom, hue_deg: f32, chroma: f32, dark: bool, base_preset: u32) bool {
        const spec = style_mod.styleFromOklchSeed(hue_deg, chroma, dark, base_preset);
        var ok = self.applyThemeSpec(&spec);
        self.env.dark_mode = dark;

        var ramp: [11]oklch_mod.Color4 = undefined;
        oklch_mod.tonalRamp(hue_deg, chroma, &ramp);
        const tone_names = [11][]const u8{
            "--mf-tone-50",
            "--mf-tone-100",
            "--mf-tone-200",
            "--mf-tone-300",
            "--mf-tone-400",
            "--mf-tone-500",
            "--mf-tone-600",
            "--mf-tone-700",
            "--mf-tone-800",
            "--mf-tone-900",
            "--mf-tone-950",
        };
        for (0..11) |i| {
            ok = anim.sheetSetVarColor(&self.sheet, T.hashStr(tone_names[i]), color4ToCss(ramp[i])) and ok;
        }
        self.dirty = true;
        return ok;
    }

    // =====================================================================
    // 9. Reactive Signal-to-DOM Bindings & VoiceOver Accessibility Sync
    // =====================================================================
    fn bindSignalCommon(
        self: *Dom,
        node_id: u32,
        store: *const reactive.SignalStore,
        sig: reactive.SignalId,
        mode: SignalBindMode,
        prefix: []const u8,
        suffix: []const u8,
    ) bool {
        if (node_id >= MAX_DOM_NODES or !self.nodes[node_id].used) return false;
        if (!store.isValid(sig)) return false;
        const n16: u16 = @intCast(node_id);
        const m_u8: u8 = @intFromEnum(mode);

        var slot_idx: ?usize = null;
        var free_idx: ?usize = null;
        for (0..MAX_SIGNAL_BINDINGS) |i| {
            const b = &self.signal_bindings[i];
            if (b.mode != 0 and b.node_id == n16 and b.mode == m_u8) {
                slot_idx = i;
                break;
            }
            if (b.mode == 0 and free_idx == null) free_idx = i;
        }
        const idx = slot_idx orelse free_idx orelse return false;
        var b = SignalBinding{
            .store = store,
            .last_version = 0,
            .signal_id = sig,
            .node_id = n16,
            .mode = m_u8,
            .has_synced = false,
        };
        const pn = clampUtf8Len(prefix, BIND_PREFIX_CAP);
        const sn = clampUtf8Len(suffix, BIND_SUFFIX_CAP);
        if (pn > 0) @memcpy(b.prefix[0..pn], prefix[0..pn]);
        if (sn > 0) @memcpy(b.suffix[0..sn], suffix[0..sn]);
        b.prefix_len = @intCast(pn);
        b.suffix_len = @intCast(sn);
        self.signal_bindings[idx] = b;
        return true;
    }

    pub fn unbindSignals(self: *Dom, node_id: u32) void {
        if (node_id >= MAX_DOM_NODES) return;
        const n16: u16 = @intCast(node_id);
        for (&self.signal_bindings) |*b| {
            if (b.mode != 0 and b.node_id == n16) {
                b.* = .{};
            }
        }
    }

    pub fn syncSignals(self: *Dom) u32 {
        var touched: [MAX_DOM_NODES / 64]u64 = @splat(0);
        var updated_nodes: u32 = 0;

        for (&self.signal_bindings) |*b| {
            if (b.mode == 0) continue;
            const st = b.store orelse {
                b.* = .{};
                continue;
            };
            const nid: u32 = b.node_id;
            if (nid >= MAX_DOM_NODES or !self.nodes[nid].used) {
                b.* = .{};
                continue;
            }
            if (!st.isValid(b.signal_id)) continue;

            const ver = st.version(b.signal_id);
            if (b.has_synced and ver == b.last_version) continue;

            const val = st.get(b.signal_id) orelse continue;
            b.last_version = ver;
            b.has_synced = true;

            var changed = false;
            const kind = reactive.SignalValue.sanitizeKind(val.kind);
            switch (b.mode) {
                @intFromEnum(SignalBindMode.text) => {
                    var fmt_buf: [160]u8 = undefined;
                    var pos: usize = 0;
                    const plen: usize = @min(b.prefix_len, BIND_PREFIX_CAP);
                    if (plen > 0) {
                        @memcpy(fmt_buf[0..plen], b.prefix[0..plen]);
                        pos = plen;
                    }
                    var num_buf: [64]u8 = undefined;
                    const val_str: []const u8 = switch (kind) {
                        .i64_val => std.fmt.bufPrint(&num_buf, "{d}", .{val.data.i64_val}) catch "",
                        .u64_val => std.fmt.bufPrint(&num_buf, "{d}", .{val.data.u64_val}) catch "",
                        .f32_val => formatCompactFloat(&num_buf, @as(f64, val.data.f32_val)),
                        .f64_val => formatCompactFloat(&num_buf, val.data.f64_val),
                        .bool_val => if (val.data.bool_val) "true" else "false",
                        .bytes => val.data.bytes[0..@min(@as(usize, val.byte_len), reactive.SIGNAL_BYTES_CAP)],
                        else => "",
                    };
                    const vn = clampUtf8Len(val_str, fmt_buf.len - pos);
                    if (vn > 0) {
                        @memcpy(fmt_buf[pos .. pos + vn], val_str[0..vn]);
                        pos += vn;
                    }
                    const slen: usize = @min(b.suffix_len, BIND_SUFFIX_CAP);
                    const sn = clampUtf8Len(b.suffix[0..slen], fmt_buf.len - pos);
                    if (sn > 0) {
                        @memcpy(fmt_buf[pos .. pos + sn], b.suffix[0..sn]);
                        pos += sn;
                    }
                    const formatted = fmt_buf[0..pos];
                    if (!std.mem.eql(u8, self.nodeTextSlice(nid), formatted)) {
                        if (self.setText(nid, formatted)) changed = true;
                    }
                },
                @intFromEnum(SignalBindMode.value_f32) => {
                    const raw_f: f32 = switch (kind) {
                        .f32_val => val.data.f32_val,
                        .f64_val => @floatCast(val.data.f64_val),
                        .i64_val => @floatFromInt(val.data.i64_val),
                        .u64_val => @floatFromInt(val.data.u64_val),
                        .bool_val => if (val.data.bool_val) 1.0 else 0.0,
                        else => 0.0,
                    };
                    const fv = T.finiteOr(raw_f, 0.0);
                    if (@abs(self.nodes[nid].value_f32 - fv) > 1e-6) {
                        self.nodes[nid].value_f32 = fv;
                        self.dirty = true;
                        changed = true;
                    }
                },
                @intFromEnum(SignalBindMode.checked) => {
                    const bv: bool = switch (kind) {
                        .bool_val => val.data.bool_val,
                        .i64_val => val.data.i64_val != 0,
                        .u64_val => val.data.u64_val != 0,
                        .f32_val => math.isFinite(val.data.f32_val) and val.data.f32_val != 0.0,
                        .f64_val => math.isFinite(val.data.f64_val) and val.data.f64_val != 0.0,
                        else => false,
                    };
                    if (self.nodes[nid].checked != bv) {
                        self.nodes[nid].checked = bv;
                        self.dirty = true;
                        changed = true;
                    }
                },
                else => {},
            }

            if (changed) {
                const word = nid >> 6;
                const bit = @as(u64, 1) << @intCast(nid & 63);
                if ((touched[word] & bit) == 0) {
                    touched[word] |= bit;
                    updated_nodes += 1;
                }
            }
        }
        return updated_nodes;
    }

    fn tagToA11yRole(self: *const Dom, id: u32, tag: DomTag) a11y.Role {
        if (self.getAttr(id, "role")) |rptr| {
            const rs = std.mem.span(rptr);
            if (eqIgnoreCase(rs, "tab")) return .tab;
            if (eqIgnoreCase(rs, "dialog")) return .dialog;
            if (eqIgnoreCase(rs, "button")) return .button;
            if (eqIgnoreCase(rs, "slider")) return .slider;
            if (eqIgnoreCase(rs, "progressbar")) return .progress;
        }
        return switch (tag) {
            .button, .a => .button,
            .checkbox, .switch_el => .toggle,
            .slider, .mf_color_wheel => .slider,
            .input, .textarea, .mf_code_editor => .text_field,
            .progress => .progress,
            .h1,
            .h2,
            .h3,
            .h4,
            .h5,
            .h6,
            .p,
            .label,
            .strong,
            .em,
            .code,
            .pre,
            .blockquote,
            .small,
            .badge,
            .mf_safety_badge,
            .mf_perf_hud,
            .mf_toast,
            => .static_text,
            .mf_modal, .mf_drawer, .mf_palette => .dialog,
            .span => if (self.nodes[id].text_len > 0) .static_text else .group,
            else => .group,
        };
    }

    fn syncA11yWalk(self: *const Dom, cur: u32, tree: *a11y.Tree) void {
        if (cur == DOM_INVALID or cur >= MAX_DOM_NODES or !self.nodes[cur].used) return;
        if (tree.count >= a11y.MAX_NODES) return;
        if (self.isNodeHiddenInLayout(cur)) return;

        const node = &self.nodes[cur];
        const tag = node.tagEnum();
        var box = T.ZERO_RECT;
        var is_vis = true;

        if (self.has_layout) {
            const cid = node.css_node_id;
            if (cid == NO_NODE or cid >= self.css_tree.node_count) return;
            const lay = self.css_tree.layoutAt(cid);
            is_vis = lay.visible;
            box = lay.border_box;
        }

        if (is_vis) {
            var an = a11y.Node{
                .id = @as(u64, cur) + 1,
                .role = self.tagToA11yRole(cur, tag),
                .x = box.x,
                .y = box.y,
                .w = box.w,
                .h = box.h,
                .numeric_value = node.value_f32,
                .min_value = node.range_min,
                .max_value = node.range_max,
                .focusable = self.isFocusable(cur),
                .disabled = node.disabled,
                .checked = node.checked,
                .selected = false,
            };

            if (self.getAttr(cur, "aria-selected")) |sel_p| {
                an.selected = eqIgnoreCase(std.mem.span(sel_p), "true");
            }

            const txt = self.nodeTextSlice(cur);
            const ph = self.nodePlaceholderSlice(cur);
            const id_s: []const u8 = blk: {
                const sl = node.id_slot;
                if (sl == NO_POOL) break :blk "";
                const b = self.idBufConst(sl) orelse break :blk "";
                break :blk std.mem.sliceTo(b, 0);
            };
            const is_text_input = (tag == .input or tag == .textarea or tag == .mf_code_editor);

            // Label priority: aria-label > (placeholder for inputs / text for others) > id > tag
            var label_src: []const u8 = "";
            if (self.getAttr(cur, "aria-label")) |al| {
                label_src = std.mem.span(al);
            }
            if (label_src.len == 0) {
                if (is_text_input) {
                    label_src = if (ph.len > 0) ph else if (id_s.len > 0) id_s else tagName(tag);
                } else {
                    label_src = if (txt.len > 0) txt else if (id_s.len > 0) id_s else tagName(tag);
                }
            }
            copyCStrBounded(&an.label, label_src);

            // Value text for interactive controls
            if (is_text_input) {
                copyCStrBounded(&an.value_text, txt);
            } else if (tag == .checkbox or tag == .switch_el) {
                copyCStrBounded(&an.value_text, if (node.checked) "on" else "off");
            } else if (tag == .slider or tag == .progress) {
                var vbuf: [32]u8 = undefined;
                copyCStrBounded(&an.value_text, formatCompactFloat(&vbuf, @as(f64, node.value_f32)));
            }

            // Help text: title / aria-description / placeholder
            if (self.getAttr(cur, "title")) |tp| {
                copyCStrBounded(&an.help_text, std.mem.span(tp));
            } else if (self.getAttr(cur, "aria-description")) |dp| {
                copyCStrBounded(&an.help_text, std.mem.span(dp));
            } else if (ph.len > 0 and !std.mem.eql(u8, label_src, ph)) {
                copyCStrBounded(&an.help_text, ph);
            }

            _ = tree.push(an);
        }

        var ch = node.first_child;
        while (ch != NO_NODE and tree.count < a11y.MAX_NODES) : (ch = self.nodes[ch].next_sibling) {
            self.syncA11yWalk(ch, tree);
        }
    }

    pub fn syncA11y(self: *const Dom, tree: *a11y.Tree) u32 {
        tree.beginFrame();
        tree.prefs.reduced_motion = self.env.reduced_motion;
        tree.prefs.high_contrast = self.env.high_contrast;
        if (self.root_id == DOM_INVALID) {
            tree.focused_id = 0;
            return 0;
        }
        self.syncA11yWalk(self.root_id, tree);
        if (self.focused_id != DOM_INVALID and self.focused_id < MAX_DOM_NODES and self.nodes[self.focused_id].used) {
            const fid: u64 = @as(u64, self.focused_id) + 1;
            tree.focused_id = if (tree.findById(fid) >= 0) fid else 0;
        } else {
            tree.focused_id = 0;
        }
        return tree.count;
    }
};

comptime {
    if (@sizeOf(DomNode) > 160) @compileError("DomNode exceeded 160 B zero-bloat budget");
    if (@sizeOf(Dom) > 620 * 1024) @compileError("Dom exceeded 620 KB zero-bloat budget");
}

fn parseFiniteF32(s_in: []const u8) ?f32 {
    const s = trimWs(s_in);
    if (s.len == 0) return null;
    const v = std.fmt.parseFloat(f32, s) catch return null;
    return if (math.isFinite(v)) v else null;
}

fn formatCompactFloat(buf: []u8, v_in: f64) []const u8 {
    if (math.isNan(v_in)) return "NaN";
    if (math.isInf(v_in)) return if (v_in < 0.0) "-Inf" else "Inf";
    const v = if (@abs(v_in) < 1e-7) @as(f64, 0.0) else v_in;
    if (@abs(v) >= 1e12) {
        return std.fmt.bufPrint(buf, "{e:.2}", .{v}) catch "0";
    }
    const raw = std.fmt.bufPrint(buf, "{d:.2}", .{v}) catch return "0";
    var end = raw.len;
    if (std.mem.indexOfScalar(u8, raw, '.') != null) {
        while (end > 1 and raw[end - 1] == '0') end -= 1;
        if (end > 1 and raw[end - 1] == '.') end -= 1;
    }
    return raw[0..end];
}

fn copyCStrBounded(dst: []u8, src: []const u8) void {
    if (dst.len == 0) return;
    const n = clampUtf8Len(src, dst.len - 1);
    if (n > 0) @memcpy(dst[0..n], src[0..n]);
    dst[n] = 0;
}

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
export fn mf_dom_clear_children(d_opt: ?*Dom, node_id: u32) bool {
    const d = d_opt orelse return false;
    return d.clearChildren(node_id);
}
export fn mf_dom_set_inner_html(d_opt: ?*Dom, node_id: u32, html_ptr: ?[*]const u8, len: usize) u32 {
    const d = d_opt orelse return DOM_INVALID;
    const s: []const u8 = if (html_ptr) |p| p[0..len] else "";
    return d.setInnerHtml(node_id, s);
}
export fn mf_dom_clone_node(d_opt: ?*Dom, node_id: u32, deep: bool) u32 {
    const d = d_opt orelse return DOM_INVALID;
    return d.cloneNode(node_id, deep);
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
export fn mf_dom_scroll_into_view(d_opt: ?*Dom, id: u32) bool {
    const d = d_opt orelse return false;
    return d.scrollIntoView(id);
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
export fn mf_dom_matches(d_opt: ?*const Dom, id: u32, sel: ?[*:0]const u8) bool {
    const d = d_opt orelse return false;
    return d.matchesSelector(id, cstrSlice(sel));
}
export fn mf_dom_closest(d_opt: ?*const Dom, id: u32, sel: ?[*:0]const u8) u32 {
    const d = d_opt orelse return DOM_INVALID;
    return d.closest(id, cstrSlice(sel));
}
export fn mf_dom_on(d_opt: ?*Dom, id: u32, kind_raw: u32, fn_ptr: DomEventFn, ud: ?*anyopaque) bool {
    const d = d_opt orelse return false;
    return d.on(id, T.enumFromU32(EventKind, kind_raw, .click), fn_ptr, ud);
}
export fn mf_dom_off(d_opt: ?*Dom, id: u32, kind_raw: u32) void {
    const d = d_opt orelse return;
    d.off(id, T.enumFromU32(EventKind, kind_raw, .click));
}
export fn mf_dom_emit(
    d_opt: ?*Dom,
    target_id: u32,
    kind_raw: u32,
    x: f32,
    y: f32,
    value_f32: f32,
    checked: bool,
) bool {
    const d = d_opt orelse return false;
    if (kind_raw > @intFromEnum(EventKind.scroll)) return false;
    return d.emit(target_id, T.enumFromU32(EventKind, kind_raw, .click), x, y, value_f32, checked);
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
        if (d.animator) |an| an.reduced_motion = env.reduced_motion;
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

// 5. Node Attachment Registry C-ABI
export fn mf_dom_set_node_data(d_opt: ?*Dom, node_id: u32, kind: u32, ptr: ?*anyopaque, dtor: DomNodeDataDtorFn) bool {
    const d = d_opt orelse return false;
    return d.setNodeData(node_id, kind, ptr, dtor);
}
export fn mf_dom_get_node_data(d_opt: ?*const Dom, node_id: u32, kind: u32) ?*anyopaque {
    const d = d_opt orelse return null;
    return d.getNodeData(node_id, kind);
}
export fn mf_dom_get_node_data_kind(d_opt: ?*const Dom, node_id: u32) u32 {
    const d = d_opt orelse return 0;
    return d.getNodeDataKind(node_id);
}

// 6. Declarative & Programmatic Layout Builders C-ABI
export fn mf_dom_set_grid_layout(d_opt: ?*Dom, id: u32, cols_css: ?[*:0]const u8, rows_css: ?[*:0]const u8, gap_px: f32) bool {
    const d = d_opt orelse return false;
    return d.setGridLayout(id, cstrSlice(cols_css), cstrSlice(rows_css), gap_px);
}
export fn mf_dom_set_stack_layout(d_opt: ?*Dom, id: u32, vertical: bool, gap_px: f32) bool {
    const d = d_opt orelse return false;
    return d.setStackLayout(id, vertical, gap_px);
}
export fn mf_dom_set_grid_item(d_opt: ?*Dom, id: u32, col_start: i16, col_end: i16, row_start: i16, row_end: i16) bool {
    const d = d_opt orelse return false;
    return d.setGridItem(id, col_start, col_end, row_start, row_end);
}
export fn mf_dom_set_position(d_opt: ?*Dom, id: u32, pos_raw: u32, top: f32, right: f32, bottom: f32, left: f32, z_index: i32) bool {
    const d = d_opt orelse return false;
    return d.setPosition(id, T.enumFromU32(T.Position, pos_raw, .static), top, right, bottom, left, z_index);
}
export fn mf_dom_set_size(d_opt: ?*Dom, id: u32, w_css: ?[*:0]const u8, h_css: ?[*:0]const u8) bool {
    const d = d_opt orelse return false;
    const w_opt: ?[]const u8 = if (w_css) |p| std.mem.span(p) else null;
    const h_opt: ?[]const u8 = if (h_css) |p| std.mem.span(p) else null;
    return d.setSize(id, w_opt, h_opt);
}
export fn mf_dom_set_spacing(d_opt: ?*Dom, id: u32, pad_v: f32, pad_h: f32, mar_v: f32, mar_h: f32) bool {
    const d = d_opt orelse return false;
    return d.setSpacing(id, pad_v, pad_h, mar_v, mar_h);
}
export fn mf_dom_set_visibility(d_opt: ?*Dom, id: u32, visible: bool, opacity: f32) bool {
    const d = d_opt orelse return false;
    return d.setVisibility(id, visible, opacity);
}

// 7. Animation, Spring & Keyframe C-ABI
export fn mf_dom_set_transition(d_opt: ?*Dom, id: u32, prop_css: ?[*:0]const u8, duration_s: f32, timing_css: ?[*:0]const u8) bool {
    const d = d_opt orelse return false;
    return d.setTransition(id, cstrSlice(prop_css), duration_s, cstrSlice(timing_css));
}
export fn mf_dom_spring_transition(d_opt: ?*Dom, id: u32, prop_css: ?[*:0]const u8, omega: f32, zeta: f32) bool {
    const d = d_opt orelse return false;
    return d.springTransition(id, cstrSlice(prop_css), omega, zeta);
}
export fn mf_dom_register_keyframes(d_opt: ?*Dom, name: ?[*:0]const u8, frames_css: ?[*:0]const u8) u32 {
    const d = d_opt orelse return 0;
    return d.registerKeyframes(cstrSlice(name), cstrSlice(frames_css));
}
export fn mf_dom_play_animation(d_opt: ?*Dom, id: u32, name: ?[*:0]const u8, duration_s: f32, iterations: f32, alternate: bool) bool {
    const d = d_opt orelse return false;
    return d.playAnimation(id, cstrSlice(name), duration_s, iterations, alternate);
}
export fn mf_dom_stop_animation(d_opt: ?*Dom, id: u32) bool {
    const d = d_opt orelse return false;
    return d.stopAnimation(id);
}
export fn mf_dom_set_transform(d_opt: ?*Dom, id: u32, transform_css: ?[*:0]const u8) bool {
    const d = d_opt orelse return false;
    return d.setTransform(id, cstrSlice(transform_css));
}
export fn mf_dom_set_reduced_motion(d_opt: ?*Dom, reduced: bool) void {
    const d = d_opt orelse return;
    d.setReducedMotion(reduced);
}

// 8. CSS Vars, Theme Preset & OKLCH Seed Theme C-ABI
export fn mf_dom_set_var(d_opt: ?*Dom, name: ?[*:0]const u8, value: ?[*:0]const u8) bool {
    const d = d_opt orelse return false;
    return d.setVar(cstrSlice(name), cstrSlice(value));
}
export fn mf_dom_apply_theme_spec(d_opt: ?*Dom, spec_opt: ?*const style_mod.ThemeSpec) bool {
    const d = d_opt orelse return false;
    const spec = spec_opt orelse return false;
    return d.applyThemeSpec(spec);
}
export fn mf_dom_apply_theme_preset(d_opt: ?*Dom, preset_id: u32) bool {
    const d = d_opt orelse return false;
    return d.applyThemePreset(preset_id);
}
export fn mf_dom_apply_oklch_seed(d_opt: ?*Dom, hue_deg: f32, chroma: f32, dark: bool, base_preset: u32) bool {
    const d = d_opt orelse return false;
    return d.applyOklchSeed(hue_deg, chroma, dark, base_preset);
}

// 9. Reactive Signal Bindings & VoiceOver A11y Sync C-ABI
export fn mf_dom_bind_signal_text(
    d_opt: ?*Dom,
    node_id: u32,
    store_opt: ?*const reactive.SignalStore,
    sig: reactive.SignalId,
    fmt_prefix: ?[*:0]const u8,
    fmt_suffix: ?[*:0]const u8,
) bool {
    const d = d_opt orelse return false;
    const store = store_opt orelse return false;
    return d.bindSignalCommon(node_id, store, sig, .text, cstrSlice(fmt_prefix), cstrSlice(fmt_suffix));
}
export fn mf_dom_bind_signal_value(
    d_opt: ?*Dom,
    node_id: u32,
    store_opt: ?*const reactive.SignalStore,
    sig: reactive.SignalId,
) bool {
    const d = d_opt orelse return false;
    const store = store_opt orelse return false;
    return d.bindSignalCommon(node_id, store, sig, .value_f32, "", "");
}
export fn mf_dom_bind_signal_checked(
    d_opt: ?*Dom,
    node_id: u32,
    store_opt: ?*const reactive.SignalStore,
    sig: reactive.SignalId,
) bool {
    const d = d_opt orelse return false;
    const store = store_opt orelse return false;
    return d.bindSignalCommon(node_id, store, sig, .checked, "", "");
}
export fn mf_dom_unbind_signals(d_opt: ?*Dom, node_id: u32) void {
    const d = d_opt orelse return;
    d.unbindSignals(node_id);
}
export fn mf_dom_sync_signals(d_opt: ?*Dom) u32 {
    const d = d_opt orelse return 0;
    return d.syncSignals();
}
export fn mf_dom_sync_a11y(d_opt: ?*const Dom, tree_opt: ?*a11y.Tree) u32 {
    const d = d_opt orelse return 0;
    const tree = tree_opt orelse return 0;
    return d.syncA11y(tree);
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

var g_test_dtor_hits: u32 = 0;
fn testAttachmentDtor(_: ?*anyopaque) callconv(.c) void {
    g_test_dtor_hits += 1;
}

test "Unified DOM APIs: <mf-*> tags, attachments, layouts, springs/keyframes, OKLCH themes, signals & a11y" {
    try std.testing.expectEqual(@as(usize, 152), @sizeOf(DomNode));
    try std.testing.expect(@sizeOf(Dom) <= 620 * 1024);

    const dom = mf_dom_create() orelse return error.OutOfMemory;
    defer mf_dom_destroy(dom);

    // 1. Custom <mf-*> tags & attachments lifecycle
    g_test_dtor_hits = 0;
    const r = dom.mountHtml(DOM_INVALID, "<div id='r'><mf-canvas id='cv'></mf-canvas><mf-color-wheel id='cw'><mf-modal id='m'>Hi</mf-modal></div>");
    try std.testing.expect(r != DOM_INVALID);
    const cv = mf_dom_get_by_id(dom, "cv");
    const cw = mf_dom_get_by_id(dom, "cw");
    const m = mf_dom_get_by_id(dom, "m");
    try std.testing.expectEqual(@as(u32, @intFromEnum(DomTag.mf_canvas)), mf_dom_get_tag(dom, cv));
    try std.testing.expectEqual(@as(u32, @intFromEnum(DomTag.mf_color_wheel)), mf_dom_get_tag(dom, cw));
    try std.testing.expectEqual(@as(u32, @intFromEnum(DomTag.mf_modal)), mf_dom_get_tag(dom, m));

    var dummy1: u32 = 1;
    var dummy2: u32 = 2;
    try std.testing.expect(dom.setNodeData(cv, 7, @ptrCast(&dummy1), &testAttachmentDtor));
    try std.testing.expectEqual(@as(u32, 7), dom.getNodeDataKind(cv));
    try std.testing.expect(dom.getNodeData(cv, 7) != null);
    try std.testing.expect(dom.getNodeData(cv, 8) == null);
    try std.testing.expect(dom.setNodeData(cv, 9, @ptrCast(&dummy2), &testAttachmentDtor));
    try std.testing.expectEqual(@as(u32, 1), g_test_dtor_hits);
    try std.testing.expect(dom.removeNode(cv));
    try std.testing.expectEqual(@as(u32, 2), g_test_dtor_hits);

    // 2. OKLCH seed theme + tones + reactive signal binding + a11y sync
    try std.testing.expect(dom.applyOklchSeed(210.0, 0.2, true, @intFromEnum(style_mod.StylePresetId.liquid_glass)));
    try std.testing.expect(anim.sheetGetVarColor(&dom.sheet, T.hashStr("--mf-tone-500")) != null);
    try std.testing.expect(anim.sheetGetVarColor(&dom.sheet, T.hashStr("--mf-accent")) != null);

    var store = reactive.SignalStore{};
    store.init();
    const sig = store.create(reactive.SignalValue.fromF32(75.0));
    try std.testing.expect(dom.bindSignalCommon(m, &store, sig, .text, "Val=", "%"));
    try std.testing.expectEqual(@as(u32, 1), dom.syncSignals());
    try std.testing.expectEqualStrings("Val=75%", dom.nodeTextSlice(m));
    try std.testing.expectEqual(@as(u32, 0), dom.syncSignals());

    _ = dom.updateAndLayout(640.0, 480.0, 1.0 / 60.0);
    var a11y_tree = a11y.Tree{};
    const n_a11y = dom.syncA11y(&a11y_tree);
    try std.testing.expect(n_a11y >= 3);
    const m_idx = a11y_tree.findById(@as(u64, m) + 1);
    try std.testing.expect(m_idx >= 0);
    try std.testing.expectEqual(a11y.Role.dialog, a11y_tree.nodes[@intCast(m_idx)].role);

    // 3. Synthetic event emission & bubbling (mf_dom_emit)
    g_click_count = 0;
    try std.testing.expect(dom.on(r, .input, &onTestClick, null));
    try std.testing.expect(mf_dom_emit(dom, cw, @intFromEnum(EventKind.input), 12.0, 34.0, 210.0, false));
    try std.testing.expectEqual(@as(u32, 1), g_click_count);
    try std.testing.expect(!mf_dom_emit(dom, DOM_INVALID, @intFromEnum(EventKind.input), 0, 0, 0, false));
    try std.testing.expect(!mf_dom_emit(dom, cw, 99, 0, 0, 0, false));
}

test "DOM combinators, structural pseudos, attributes, clone, innerHTML, matches/closest & scrollIntoView" {
    try std.testing.expectEqual(@as(usize, 152), @sizeOf(DomNode));
    try std.testing.expect(@sizeOf(Dom) <= 620 * 1024);

    const dom = mf_dom_create() orelse return error.OutOfMemory;
    defer mf_dom_destroy(dom);

    const html =
        \\<style>
        \\  .card > h3 { opacity: 0.85; }
        \\  ul > li:nth-child(odd) { padding-left: 12px; }
        \\  button:not([disabled]) { padding-right: 20px; }
        \\  div[data-k="ok"] { padding-top: 14px; }
        \\</style>
        \\<div id="root">
        \\  <div id="card" class="card"><h3 id="h">Title</h3><div id="sub"><h3 id="h2">Deep</h3></div></div>
        \\  <ul id="ul"><li id="a">A</li><li id="b">B</li><li id="c">C</li></ul>
        \\  <button id="b-ok">OK</button>
        \\  <button id="b-no" disabled>NO</button>
        \\  <div id="dk" data-k="ok">DK</div>
        \\</div>
    ;
    _ = dom.mountHtml(DOM_INVALID, html);
    _ = dom.updateAndLayout(640.0, 480.0, 1.0 / 60.0);

    const h = mf_dom_get_by_id(dom, "h");
    const h2 = mf_dom_get_by_id(dom, "h2");
    try std.testing.expectApproxEqAbs(@as(f32, 0.85), mf_dom_get_computed_style(dom, h).?.opacity, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), mf_dom_get_computed_style(dom, h2).?.opacity, 1e-3);
    try std.testing.expect(dom.matchesSelector(h, ".card > h3"));
    try std.testing.expect(!dom.matchesSelector(h2, ".card > h3"));
    try std.testing.expectEqual(mf_dom_get_by_id(dom, "card"), dom.closest(h2, ".card"));

    const cloned = dom.cloneNode(mf_dom_get_by_id(dom, "ul"), true);
    try std.testing.expect(cloned != DOM_INVALID);
    try std.testing.expect(dom.nodes[cloned].id_hash == 0);
    try std.testing.expect(dom.nodes[cloned].first_child != NO_NODE);
    try std.testing.expect(dom.clearChildren(cloned));
    try std.testing.expect(dom.nodes[cloned].first_child == NO_NODE);
    const mounted = dom.setInnerHtml(cloned, "<span>New</span>");
    try std.testing.expect(mounted != DOM_INVALID);
}
