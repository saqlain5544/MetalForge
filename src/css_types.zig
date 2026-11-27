const std = @import("std");
const math = std.math;
pub const oklch = @import("oklch.zig");
pub const layout = @import("layout.zig");
pub const anim = @import("anim.zig");

pub const Color4 = oklch.Color4;
pub const Oklch = oklch.Oklch;
pub const HueInterp = oklch.HueInterp;
pub const Rect = layout.Rect;
pub const Spring1D = anim.Spring1D;
pub const ZERO_RECT = Rect{ .x = 0.0, .y = 0.0, .w = 0.0, .h = 0.0 };

pub inline fn enumFromU32(comptime E: type, v: u32, fallback: E) E {
    return std.enums.fromInt(E, v) orelse fallback;
}

pub const Vec4 = @Vector(4, f32);

pub const MAX_NODES: usize = 1024;
pub const INVALID: u32 = 0xFFFFFFFF;
pub const MAX_TEMPLATE_TRACKS: usize = 16;
pub const MAX_RESOLVED_TRACKS: usize = 64;
pub const MAX_GRADIENT_STOPS: usize = 8;
pub const MAX_SHADOWS: usize = 4;
pub const MAX_TRANSFORM_OPS: usize = 8;
pub const MAX_TRANSITIONS: usize = 4;
pub const MAX_KEYFRAMES: usize = 8;
pub const MAX_GRID_AREAS: usize = 16;
pub const MAX_CUSTOM_PROPS: usize = 64;
pub const MAX_RULES: usize = 128;
pub const MAX_ANIM_SLOTS: usize = 256;
pub const MAX_KEYFRAME_DEFS: usize = 32;
pub const MAX_LINES: usize = 128;
pub const SHEET_PAYLOAD_CAP: usize = 65536;
pub const MAX_ANIM_SNAPS: usize = 192;
pub const MAX_ANIM_XFORMS: usize = 64;
pub const MAX_ANIM_GRADS: usize = 48;
pub const MAX_ANIM_SHADOWS: usize = 48;
pub const ANIM_NO_SLOT: u16 = 0xFFFF;

// =========================================================================
// Property Bitmask Constants
// =========================================================================
pub const PropBit = enum(u6) {
    display = 0,
    position = 1,
    box_sizing = 2,
    width = 3,
    height = 4,
    min_size = 5,
    max_size = 6,
    aspect_ratio = 7,
    margin = 8,
    padding = 9,
    inset = 10,
    z_index = 11,
    overflow = 12,
    visibility = 13,
    pointer_events = 14,
    cursor = 15,
    grid_template_cols = 16,
    grid_template_rows = 17,
    grid_auto_tracks = 18,
    grid_auto_flow = 19,
    gap = 20,
    grid_placement = 21,
    align_container = 22,
    align_self = 23,
    order = 24,
    bg_color = 25,
    bg_gradient = 26,
    bg_image = 27,
    border_width = 28,
    border_color = 29,
    border_style = 30,
    border_radius = 31,
    corner_squircle = 32,
    outline = 33,
    box_shadow = 34,
    opacity = 35,
    blend_mode = 36,
    filter = 37,
    backdrop_filter = 38,
    clip_path = 39,
    transform = 40,
    transform_origin = 41,
    perspective = 42,
    color = 43,
    font_family = 44,
    font_size = 45,
    font_weight = 46,
    font_style = 47,
    line_height = 48,
    letter_spacing = 49,
    word_spacing = 50,
    text_align = 51,
    text_decoration = 52,
    text_transform = 53,
    white_space = 54,
    text_overflow = 55,
    text_shadow = 56,
    direction = 57,
    object_fit = 58,
    image_rendering = 59,
    transitions = 60,
    animation = 61,
    isolation = 62,
    content_image = 63,
};

pub inline fn propBit(p: PropBit) u64 {
    return @as(u64, 1) << @intFromEnum(p);
}

// =========================================================================
// Fine-Grained Sub-Property Bitmask (Zero Shorthand-Clobber Cascade)
// =========================================================================
pub const SubProp = enum(u7) {
    display = 0,
    position = 1,
    box_sizing = 2,
    width = 3,
    height = 4,
    min_width = 5,
    min_height = 6,
    max_width = 7,
    max_height = 8,
    aspect_ratio = 9,
    margin_top = 10,
    margin_right = 11,
    margin_bottom = 12,
    margin_left = 13,
    padding_top = 14,
    padding_right = 15,
    padding_bottom = 16,
    padding_left = 17,
    inset_top = 18,
    inset_right = 19,
    inset_bottom = 20,
    inset_left = 21,
    z_index = 22,
    overflow_x = 23,
    overflow_y = 24,
    visibility = 25,
    pointer_events = 26,
    cursor = 27,
    isolation = 28,
    grid_template_cols = 29,
    grid_template_rows = 30,
    grid_auto_cols = 31,
    grid_auto_rows = 32,
    grid_auto_flow = 33,
    row_gap = 34,
    col_gap = 35,
    grid_col_place = 36,
    grid_row_place = 37,
    grid_area = 38,
    justify_items = 39,
    align_items = 40,
    justify_content = 41,
    align_content = 42,
    justify_self = 43,
    align_self = 44,
    order = 45,
    bg_color = 46,
    bg_gradient = 47,
    bg_image = 48,
    content_image = 49,
    object_fit = 50,
    image_rendering = 51,
    border_w0 = 52,
    border_w1 = 53,
    border_w2 = 54,
    border_w3 = 55,
    border_c0 = 56,
    border_c1 = 57,
    border_c2 = 58,
    border_c3 = 59,
    border_s0 = 60,
    border_s1 = 61,
    border_s2 = 62,
    border_s3 = 63,
    border_r0 = 64,
    border_r1 = 65,
    border_r2 = 66,
    border_r3 = 67,
    corner_squircle = 68,
    outline_main = 69,
    outline_offset = 70,
    box_shadow = 71,
    opacity = 72,
    blend_mode = 73,
    filter = 74,
    backdrop_filter = 75,
    clip_path = 76,
    transform = 77,
    transform_origin = 78,
    perspective = 79,
    color = 80,
    font_family = 81,
    font_size = 82,
    font_weight = 83,
    font_style = 84,
    line_height = 85,
    letter_spacing = 86,
    word_spacing = 87,
    text_align = 88,
    vertical_align = 89,
    text_decoration = 90,
    text_transform = 91,
    white_space = 92,
    overflow_wrap = 93,
    text_overflow = 94,
    line_clamp = 95,
    text_shadow = 96,
    direction = 97,
    tabular_nums = 98,
    optimal_wrapping = 99,
    transitions = 100,
    animation = 101,
    measure_cb = 102,
};

pub inline fn subBit(p: SubProp) u128 {
    return @as(u128, 1) << @intFromEnum(p);
}

pub fn explicitMaskToSubMask(m: u64) u128 {
    var sm: u128 = 0;
    if ((m & propBit(.display)) != 0) sm |= subBit(.display);
    if ((m & propBit(.position)) != 0) sm |= subBit(.position);
    if ((m & propBit(.box_sizing)) != 0) sm |= subBit(.box_sizing);
    if ((m & propBit(.width)) != 0) sm |= subBit(.width);
    if ((m & propBit(.height)) != 0) sm |= subBit(.height);
    if ((m & propBit(.min_size)) != 0) sm |= subBit(.min_width) | subBit(.min_height);
    if ((m & propBit(.max_size)) != 0) sm |= subBit(.max_width) | subBit(.max_height);
    if ((m & propBit(.aspect_ratio)) != 0) sm |= subBit(.aspect_ratio);
    if ((m & propBit(.margin)) != 0) sm |= subBit(.margin_top) | subBit(.margin_right) | subBit(.margin_bottom) | subBit(.margin_left);
    if ((m & propBit(.padding)) != 0) sm |= subBit(.padding_top) | subBit(.padding_right) | subBit(.padding_bottom) | subBit(.padding_left);
    if ((m & propBit(.inset)) != 0) sm |= subBit(.inset_top) | subBit(.inset_right) | subBit(.inset_bottom) | subBit(.inset_left);
    if ((m & propBit(.z_index)) != 0) sm |= subBit(.z_index);
    if ((m & propBit(.overflow)) != 0) sm |= subBit(.overflow_x) | subBit(.overflow_y);
    if ((m & propBit(.visibility)) != 0) sm |= subBit(.visibility);
    if ((m & propBit(.pointer_events)) != 0) sm |= subBit(.pointer_events);
    if ((m & propBit(.cursor)) != 0) sm |= subBit(.cursor);
    if ((m & propBit(.isolation)) != 0) sm |= subBit(.isolation);
    if ((m & propBit(.grid_template_cols)) != 0) sm |= subBit(.grid_template_cols);
    if ((m & propBit(.grid_template_rows)) != 0) sm |= subBit(.grid_template_rows);
    if ((m & propBit(.grid_auto_tracks)) != 0) sm |= subBit(.grid_auto_cols) | subBit(.grid_auto_rows);
    if ((m & propBit(.grid_auto_flow)) != 0) sm |= subBit(.grid_auto_flow);
    if ((m & propBit(.gap)) != 0) sm |= subBit(.row_gap) | subBit(.col_gap);
    if ((m & propBit(.grid_placement)) != 0) sm |= subBit(.grid_col_place) | subBit(.grid_row_place) | subBit(.grid_area);
    if ((m & propBit(.align_container)) != 0) sm |= subBit(.justify_items) | subBit(.align_items) | subBit(.justify_content) | subBit(.align_content);
    if ((m & propBit(.align_self)) != 0) sm |= subBit(.justify_self) | subBit(.align_self);
    if ((m & propBit(.order)) != 0) sm |= subBit(.order);
    if ((m & propBit(.bg_color)) != 0) sm |= subBit(.bg_color);
    if ((m & propBit(.bg_gradient)) != 0) sm |= subBit(.bg_gradient);
    if ((m & propBit(.bg_image)) != 0) sm |= subBit(.bg_image);
    if ((m & propBit(.content_image)) != 0) sm |= subBit(.content_image);
    if ((m & propBit(.object_fit)) != 0) sm |= subBit(.object_fit);
    if ((m & propBit(.image_rendering)) != 0) sm |= subBit(.image_rendering);
    if ((m & propBit(.border_width)) != 0) sm |= subBit(.border_w0) | subBit(.border_w1) | subBit(.border_w2) | subBit(.border_w3);
    if ((m & propBit(.border_color)) != 0) sm |= subBit(.border_c0) | subBit(.border_c1) | subBit(.border_c2) | subBit(.border_c3);
    if ((m & propBit(.border_style)) != 0) sm |= subBit(.border_s0) | subBit(.border_s1) | subBit(.border_s2) | subBit(.border_s3);
    if ((m & propBit(.border_radius)) != 0) sm |= subBit(.border_r0) | subBit(.border_r1) | subBit(.border_r2) | subBit(.border_r3);
    if ((m & propBit(.corner_squircle)) != 0) sm |= subBit(.corner_squircle);
    if ((m & propBit(.outline)) != 0) sm |= subBit(.outline_main) | subBit(.outline_offset);
    if ((m & propBit(.box_shadow)) != 0) sm |= subBit(.box_shadow);
    if ((m & propBit(.opacity)) != 0) sm |= subBit(.opacity);
    if ((m & propBit(.blend_mode)) != 0) sm |= subBit(.blend_mode);
    if ((m & propBit(.filter)) != 0) sm |= subBit(.filter);
    if ((m & propBit(.backdrop_filter)) != 0) sm |= subBit(.backdrop_filter);
    if ((m & propBit(.clip_path)) != 0) sm |= subBit(.clip_path);
    if ((m & propBit(.transform)) != 0) sm |= subBit(.transform);
    if ((m & propBit(.transform_origin)) != 0) sm |= subBit(.transform_origin);
    if ((m & propBit(.perspective)) != 0) sm |= subBit(.perspective);
    if ((m & propBit(.color)) != 0) sm |= subBit(.color);
    if ((m & propBit(.font_family)) != 0) sm |= subBit(.font_family);
    if ((m & propBit(.font_size)) != 0) sm |= subBit(.font_size);
    if ((m & propBit(.font_weight)) != 0) sm |= subBit(.font_weight);
    if ((m & propBit(.font_style)) != 0) sm |= subBit(.font_style);
    if ((m & propBit(.line_height)) != 0) sm |= subBit(.line_height);
    if ((m & propBit(.letter_spacing)) != 0) sm |= subBit(.letter_spacing);
    if ((m & propBit(.word_spacing)) != 0) sm |= subBit(.word_spacing);
    if ((m & propBit(.text_align)) != 0) sm |= subBit(.text_align);
    if ((m & propBit(.text_decoration)) != 0) sm |= subBit(.text_decoration);
    if ((m & propBit(.text_transform)) != 0) sm |= subBit(.text_transform);
    if ((m & propBit(.white_space)) != 0) sm |= subBit(.white_space) | subBit(.overflow_wrap);
    if ((m & propBit(.text_overflow)) != 0) sm |= subBit(.text_overflow) | subBit(.line_clamp);
    if ((m & propBit(.text_shadow)) != 0) sm |= subBit(.text_shadow);
    if ((m & propBit(.direction)) != 0) sm |= subBit(.direction);
    if ((m & propBit(.transitions)) != 0) sm |= subBit(.transitions);
    if ((m & propBit(.animation)) != 0) sm |= subBit(.animation);
    return sm;
}

// =========================================================================
// C-ABI Matching Enums
// =========================================================================
pub const ColorSpace = enum(u32) {
    srgb = 0,
    linear_srgb = 1,
    oklch = 2,
    oklab = 3,
    hsl = 4,
    current = 5,
    transparent = 6,
};

pub const Unit = enum(u32) {
    auto = 0,
    px = 1,
    percent = 2,
    vw = 3,
    vh = 4,
    vmin = 5,
    vmax = 6,
    em = 7,
    rem = 8,
    ch = 9,
    fr = 10,
    min_content = 11,
    max_content = 12,
    fit_content = 13,
    calc_px_pct = 14,
    min_px_pct = 15,
    max_px_pct = 16,
    clamp_px_vw = 17,
    clamp_px_pct = 18,
    none = 19,
};

pub const Display = enum(u32) {
    grid = 0,
    block = 1,
    inline_block = 2,
    none = 3,
    contents = 4,
};

pub const Position = enum(u32) {
    static = 0,
    relative = 1,
    absolute = 2,
    fixed = 3,
    sticky = 4,
};

pub const BoxSizing = enum(u32) {
    border_box = 0,
    content_box = 1,
};

pub const Overflow = enum(u32) {
    visible = 0,
    hidden = 1,
    clip = 2,
    scroll = 3,
    auto = 4,
};

pub const Visibility = enum(u32) {
    visible = 0,
    hidden = 1,
    collapse = 2,
};

pub const PointerEvents = enum(u32) {
    auto = 0,
    none = 1,
};

pub const Cursor = enum(u32) {
    auto = 0,
    default = 1,
    pointer = 2,
    text = 3,
    grab = 4,
    grabbing = 5,
    ew_resize = 6,
    ns_resize = 7,
    not_allowed = 8,
    crosshair = 9,
};

pub const Isolation = enum(u32) {
    auto = 0,
    isolate = 1,
};

pub const BorderStyle = enum(u32) {
    none = 0,
    solid = 1,
    dashed = 2,
    dotted = 3,
    double = 4,
};

pub const GradientType = enum(u32) {
    none = 0,
    linear = 1,
    radial = 2,
    conic = 3,
};

pub const StateFlags = enum(u32) {
    none = 0,
    hover = 1 << 0,
    active = 1 << 1,
    focus = 1 << 2,
    focus_visible = 1 << 3,
    disabled = 1 << 4,
    checked = 1 << 5,
};

pub const PseudoFlags = struct {
    pub const first_child: u8 = 1 << 0;
    pub const last_child: u8 = 1 << 1;
    pub const empty: u8 = 1 << 2;
    pub const nth_child: u8 = 1 << 3;
    pub const ancestor_hover: u8 = 1 << 4;
    pub const has_combinator: u8 = 1 << 5;
    pub const structural_mask: u8 = first_child | last_child | empty | nth_child;
};

pub const Combinator = enum(u8) {
    subject_extra = 0,
    descendant = 1,
    child = 2,
};

pub const ExtSelFlags = struct {
    pub const hash_count_mask: u8 = 0x07;
    pub const has_not_hash: u8 = 1 << 3;
    pub const has_state: u8 = 1 << 4;
    pub const has_structural: u8 = 1 << 5;
};

pub const StructuralInfo = struct {
    is_first: bool = false,
    is_last: bool = false,
    is_empty: bool = false,
    child_index: i32 = 0,
};

pub fn hashStr(s: []const u8) u64 {
    var h: u64 = 14695981039346656037;
    for (s) |b| {
        h ^= b;
        h *%= 1099511628211;
    }
    return h;
}

pub fn hashAttrPresence(key: []const u8) u64 {
    if (key.len == 0) return 0;
    var h: u64 = 14695981039346656037;
    h ^= '[';
    h *%= 1099511628211;
    for (key) |b| {
        const lb: u8 = if (b >= 'A' and b <= 'Z') b + 32 else b;
        h ^= lb;
        h *%= 1099511628211;
    }
    h ^= ']';
    h *%= 1099511628211;
    return h;
}

pub fn hashAttrEquals(key: []const u8, val: []const u8) u64 {
    if (key.len == 0) return 0;
    var h: u64 = 14695981039346656037;
    h ^= '[';
    h *%= 1099511628211;
    for (key) |b| {
        const lb: u8 = if (b >= 'A' and b <= 'Z') b + 32 else b;
        h ^= lb;
        h *%= 1099511628211;
    }
    h ^= '=';
    h *%= 1099511628211;
    for (val) |b| {
        h ^= b;
        h *%= 1099511628211;
    }
    h ^= ']';
    h *%= 1099511628211;
    return h;
}

pub const Align = enum(u32) {
    stretch = 0,
    start = 1,
    center = 2,
    end = 3,
    space_between = 4,
    space_around = 5,
    space_evenly = 6,
    baseline = 7,
    auto = 8,
};

pub const AutoFlow = enum(u32) {
    row = 0,
    column = 1,
    row_dense = 2,
    column_dense = 3,
};

pub const TrackKind = enum(u32) {
    fixed = 0,
    fr = 1,
    auto = 2,
    min_content = 3,
    max_content = 4,
    minmax = 5,
    fit_content = 6,
};

pub const RepeatMode = enum(u32) {
    none = 0,
    count = 1,
    auto_fill = 2,
    auto_fit = 3,
    subgrid = 4,
};

pub const ObjectFit = enum(u32) {
    fill = 0,
    contain = 1,
    cover = 2,
    none = 3,
    scale_down = 4,
};

pub const TransformOpKind = enum(u32) {
    none = 0,
    translate = 1,
    scale = 2,
    rotate_z = 3,
    rotate_x = 4,
    rotate_y = 5,
    rotate_3d = 6,
    skew = 7,
    perspective = 8,
};

pub const TimingKind = enum(u32) {
    linear = 0,
    ease_default = 1,
    ease_in = 2,
    ease_out = 3,
    ease_in_out = 4,
    cubic_bezier = 5,
    steps = 6,
    spring = 7,
};

pub const AnimDirection = enum(u32) {
    normal = 0,
    reverse = 1,
    alternate = 2,
    alternate_reverse = 3,
};

pub const AnimFillMode = enum(u32) {
    none = 0,
    forwards = 1,
    backwards = 2,
    both = 3,
};

// =========================================================================
// C-ABI Exact Extern Structs (1:1 with include/mf_css.h)
// =========================================================================
pub const CssColor = extern struct {
    srgb: Color4 = .{ .r = 0.0, .g = 0.0, .b = 0.0, .a = 0.0 },
    oklch: Oklch = .{ .l = 0.0, .c = 0.0, .h = 0.0, .a = 0.0 },
    space: u32 = @intFromEnum(ColorSpace.transparent),
    flags: u32 = 0,
};

pub const CssLength = extern struct {
    unit: u32 = @intFromEnum(Unit.auto),
    value: f32 = 0.0,
    secondary: f32 = 0.0,
    tertiary: f32 = 0.0,
};

pub const CssEnv = extern struct {
    viewport_w: f32 = 1280.0,
    viewport_h: f32 = 800.0,
    root_font_size: f32 = 16.0,
    font_size: f32 = 14.0,
    backing_scale: f32 = 2.0,
    scroll_x: f32 = 0.0,
    scroll_y: f32 = 0.0,
    dark_mode: bool = false,
    reduced_motion: bool = false,
    high_contrast: bool = false,
};

pub const CssTrackSize = extern struct {
    kind: u32 = @intFromEnum(TrackKind.auto),
    min_len: CssLength = .{},
    max_len: CssLength = .{},
};

pub const CssGridTemplate = extern struct {
    tracks: [MAX_TEMPLATE_TRACKS]CssTrackSize = @splat(.{}),
    count: u32 = 0,
    repeat_mode: u32 = @intFromEnum(RepeatMode.none),
    repeat_count: u32 = 0,
    repeat_track: CssTrackSize = .{},
};

pub const CssGridPlacement = extern struct {
    col_start: i16 = 0,
    col_end: i16 = 0,
    row_start: i16 = 0,
    row_end: i16 = 0,
    col_span: u16 = 0,
    row_span: u16 = 0,
    area_hash: u64 = 0,
};

pub const CssGridArea = extern struct {
    name_hash: u64 = 0,
    col_start: u16 = 1,
    col_end: u16 = 2,
    row_start: u16 = 1,
    row_end: u16 = 2,
};

pub const CssGradientStop = extern struct {
    color: CssColor = .{},
    position: f32 = -1.0,
};

pub const CssGradient = extern struct {
    type: u32 = 0,
    angle_deg: f32 = 180.0,
    center_x: f32 = 0.5,
    center_y: f32 = 0.5,
    radius_x: f32 = 0.0,
    radius_y: f32 = 0.0,
    interp_space: u32 = @intFromEnum(ColorSpace.oklab),
    hue_interp: u32 = @intFromEnum(HueInterp.shortest),
    stop_count: u32 = 0,
    repeating: bool = false,
    stops: [MAX_GRADIENT_STOPS]CssGradientStop = @splat(.{}),
};

pub const CssBgImage = extern struct {
    image_id: u32 = 0,
    intrinsic_w: f32 = 0.0,
    intrinsic_h: f32 = 0.0,
    size_mode: u32 = 0,
    repeat: u32 = 0,
    clip: u32 = 0,
    origin: u32 = 1,
    pos_x: CssLength = .{ .unit = @intFromEnum(Unit.percent), .value = 50.0 },
    pos_y: CssLength = .{ .unit = @intFromEnum(Unit.percent), .value = 50.0 },
    size_w: CssLength = .{},
    size_h: CssLength = .{},
};

pub const CssImagePlacement = extern struct {
    dest_rect: Rect = ZERO_RECT,
    uv_x0: f32 = 0.0,
    uv_y0: f32 = 0.0,
    uv_x1: f32 = 1.0,
    uv_y1: f32 = 1.0,
};

pub const CssOutline = extern struct {
    width: f32 = 0.0,
    offset: f32 = 0.0,
    style: u32 = 0,
    color: CssColor = .{},
};

pub const CssBoxShadow = extern struct {
    offset_x: f32 = 0.0,
    offset_y: f32 = 0.0,
    blur_radius: f32 = 0.0,
    spread_radius: f32 = 0.0,
    color: CssColor = .{},
    inset: bool = false,
};

pub const CssFilter = extern struct {
    blur_px: f32 = 0.0,
    brightness: f32 = 1.0,
    contrast: f32 = 1.0,
    saturate: f32 = 1.0,
    grayscale: f32 = 0.0,
    sepia: f32 = 0.0,
    invert: f32 = 0.0,
    hue_rotate_deg: f32 = 0.0,
    drop_shadow_x: f32 = 0.0,
    drop_shadow_y: f32 = 0.0,
    drop_shadow_blur: f32 = 0.0,
    drop_shadow_color: CssColor = .{},
};

pub const CssBackdropFilter = extern struct {
    blur_px: f32 = 0.0,
    saturate: f32 = 1.0,
    brightness: f32 = 1.0,
};

pub const CssClipPath = extern struct {
    kind: u32 = 0,
    params: [4]f32 = .{ 0.0, 0.0, 0.0, 0.0 },
    radius: f32 = 0.0,
};

pub const CssColorMatrix = extern struct {
    m: [16]f32 = .{
        1, 0, 0, 0,
        0, 1, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1,
    },
    bias: [4]f32 = .{ 0, 0, 0, 0 },
    is_identity: bool = true,
};

pub const CssTextShadow = extern struct {
    offset_x: f32 = 0.0,
    offset_y: f32 = 0.0,
    blur_radius: f32 = 0.0,
    color: CssColor = .{},
};

pub const CssTypography = extern struct {
    color: CssColor = .{},
    font_generic: u32 = 0,
    font_family: [32]u8 = @splat(0),
    font_size: CssLength = .{ .unit = @intFromEnum(Unit.px), .value = 14.0 },
    font_weight: f32 = 400.0,
    font_style: u32 = 0,
    line_height: f32 = 1.45,
    line_height_px: f32 = 0.0,
    letter_spacing: f32 = 0.0,
    word_spacing: f32 = 0.0,
    text_align: u32 = 0,
    vertical_align: u32 = 0,
    text_decoration_line: u32 = 0,
    text_decoration_style: u32 = 0,
    text_decoration_color: CssColor = .{},
    text_decoration_thickness: f32 = 1.25,
    text_transform: u32 = 0,
    white_space: u32 = 0,
    overflow_wrap: u32 = 0,
    text_overflow: u32 = 0,
    line_clamp: u32 = 0,
    direction: u32 = 0,
    tabular_nums: bool = false,
    optimal_wrapping: bool = true,
    text_shadow: CssTextShadow = .{},
};

pub const CssTextLine = extern struct {
    start_byte: u32 = 0,
    len_bytes: u32 = 0,
    width: f32 = 0.0,
    extra_word_spacing: f32 = 0.0,
    truncated_ellipsis: bool = false,
};

pub const CssLineBreakResult = extern struct {
    lines: [MAX_LINES]CssTextLine = @splat(.{}),
    line_count: u32 = 0,
    max_line_width: f32 = 0.0,
    total_height: f32 = 0.0,
    total_demerits: f32 = 0.0,
};

pub const CssTransformOp = extern struct {
    kind: u32 = 0,
    x: CssLength = .{ .unit = @intFromEnum(Unit.px), .value = 0.0 },
    y: CssLength = .{ .unit = @intFromEnum(Unit.px), .value = 0.0 },
    a: f32 = 0.0,
    b: f32 = 0.0,
    c: f32 = 0.0,
    d: f32 = 0.0,
};

pub const CssTransform = extern struct {
    ops: [MAX_TRANSFORM_OPS]CssTransformOp = @splat(.{}),
    op_count: u32 = 0,
    origin_x: CssLength = .{ .unit = @intFromEnum(Unit.percent), .value = 50.0 },
    origin_y: CssLength = .{ .unit = @intFromEnum(Unit.percent), .value = 50.0 },
    origin_z: f32 = 0.0,
    perspective: f32 = 0.0,
    perspective_ox: CssLength = .{ .unit = @intFromEnum(Unit.percent), .value = 50.0 },
    perspective_oy: CssLength = .{ .unit = @intFromEnum(Unit.percent), .value = 50.0 },
    preserve_3d: bool = false,
    backface_hidden: bool = false,
    has_raw_matrix: bool = false,
    raw_matrix: [16]f32 = .{
        1, 0, 0, 0,
        0, 1, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1,
    },
};

pub const CssMat4 = extern struct {
    m: [16]f32 = .{
        1, 0, 0, 0,
        0, 1, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1,
    },
};

pub const CssDecomposedTransform = extern struct {
    translate: [3]f32 = .{ 0, 0, 0 },
    scale: [3]f32 = .{ 1, 1, 1 },
    skew: [3]f32 = .{ 0, 0, 0 },
    perspective: [4]f32 = .{ 0, 0, 0, 1 },
    quat: [4]f32 = .{ 0, 0, 0, 1 },
    valid: bool = true,
};

pub const CssTimingFn = extern struct {
    kind: u32 = @intFromEnum(TimingKind.ease_default),
    p0: f32 = 0.25,
    p1: f32 = 0.1,
    p2: f32 = 0.25,
    p3: f32 = 1.0,
};

pub const CssTransition = extern struct {
    property: u32 = 0,
    duration: f32 = 0.25,
    delay: f32 = 0.0,
    timing: CssTimingFn = .{},
};

pub const CssAnimationSpec = extern struct {
    keyframes_id: u32 = 0,
    duration: f32 = 0.0,
    delay: f32 = 0.0,
    iteration_count: f32 = 1.0,
    direction: u32 = 0,
    fill_mode: u32 = 0,
    timing: CssTimingFn = .{},
    paused: bool = false,
};

pub const CssMeasureFn = ?*const fn (
    node_id: u32,
    avail_w: f32,
    avail_h: f32,
    ctx: ?*anyopaque,
    out_min_w: ?*f32,
    out_max_w: ?*f32,
    out_h: ?*f32,
) callconv(.c) void;

pub const CssTextAdvanceFn = ?*const fn (
    utf8: ?[*]const u8,
    len: usize,
    ctx: ?*anyopaque,
) callconv(.c) f32;

pub const CssStyle = extern struct {
    explicit_mask: u64 = 0,
    inherit_mask: u64 = 0,

    display: u32 = @intFromEnum(Display.block),
    position: u32 = @intFromEnum(Position.static),
    box_sizing: u32 = @intFromEnum(BoxSizing.border_box),
    overflow_x: u32 = @intFromEnum(Overflow.visible),
    overflow_y: u32 = @intFromEnum(Overflow.visible),
    visibility: u32 = @intFromEnum(Visibility.visible),
    pointer_events: u32 = 0,
    cursor: u32 = 0,
    isolation: u32 = 0,
    z_index: i32 = 0,
    has_z_index: bool = false,
    order: i32 = 0,

    width: CssLength = .{},
    height: CssLength = .{},
    min_width: CssLength = .{ .unit = @intFromEnum(Unit.px), .value = 0.0 },
    min_height: CssLength = .{ .unit = @intFromEnum(Unit.px), .value = 0.0 },
    max_width: CssLength = .{ .unit = @intFromEnum(Unit.none) },
    max_height: CssLength = .{ .unit = @intFromEnum(Unit.none) },
    aspect_ratio: f32 = 0.0,

    margin: [4]CssLength = @splat(.{ .unit = @intFromEnum(Unit.px), .value = 0.0 }),
    padding: [4]CssLength = @splat(.{ .unit = @intFromEnum(Unit.px), .value = 0.0 }),
    inset: [4]CssLength = @splat(.{}),

    grid_cols: CssGridTemplate = .{},
    grid_rows: CssGridTemplate = .{},
    grid_auto_cols: CssTrackSize = .{},
    grid_auto_rows: CssTrackSize = .{},
    grid_auto_flow: u32 = @intFromEnum(AutoFlow.row),
    row_gap: CssLength = .{ .unit = @intFromEnum(Unit.px), .value = 0.0 },
    col_gap: CssLength = .{ .unit = @intFromEnum(Unit.px), .value = 0.0 },
    justify_items: u32 = @intFromEnum(Align.stretch),
    align_items: u32 = @intFromEnum(Align.stretch),
    justify_content: u32 = @intFromEnum(Align.start),
    align_content: u32 = @intFromEnum(Align.start),
    justify_self: u32 = @intFromEnum(Align.auto),
    align_self: u32 = @intFromEnum(Align.auto),
    grid_place: CssGridPlacement = .{},

    bg_color: CssColor = .{},
    bg_gradient: CssGradient = .{},
    bg_image: CssBgImage = .{},
    content_image_id: u32 = 0,
    content_image_w: f32 = 0.0,
    content_image_h: f32 = 0.0,
    object_fit: u32 = @intFromEnum(ObjectFit.fill),
    object_pos_x: CssLength = .{ .unit = @intFromEnum(Unit.percent), .value = 50.0 },
    object_pos_y: CssLength = .{ .unit = @intFromEnum(Unit.percent), .value = 50.0 },
    image_rendering: u32 = 0,

    border_width: [4]f32 = .{ 0, 0, 0, 0 },
    border_color: [4]CssColor = @splat(.{}),
    border_style: [4]u32 = .{ 0, 0, 0, 0 },
    border_radius: [4]CssLength = @splat(.{ .unit = @intFromEnum(Unit.px), .value = 0.0 }),
    corner_squircle: f32 = 2.0,
    outline: CssOutline = .{},
    shadows: [MAX_SHADOWS]CssBoxShadow = @splat(.{}),
    shadow_count: u32 = 0,

    opacity: f32 = 1.0,
    blend_mode: u32 = 0,
    filter: CssFilter = .{},
    backdrop_filter: CssBackdropFilter = .{},
    clip_path: CssClipPath = .{},
    transform: CssTransform = .{},

    typo: CssTypography = .{},

    transitions: [MAX_TRANSITIONS]CssTransition = @splat(.{}),
    transition_count: u32 = 0,
    animation: CssAnimationSpec = .{},

    measure_fn: CssMeasureFn = null,
    measure_ctx: ?*anyopaque = null,
    user_id: u64 = 0,
};

pub const CssRule = extern struct {
    selector_hash: u64 = 0,
    selector_hash2: u64 = 0,
    state_mask: u32 = 0,
    specificity: u32 = 0,
    media_min_w: f32 = 0.0,
    media_max_w: f32 = 0.0,
    media_dark: i8 = -1,
    media_reduced_motion: i8 = -1,
    style: CssStyle = .{},
};

pub const CssCustomProp = extern struct {
    name_hash: u64 = 0,
    color_val: CssColor = .{},
    length_val: CssLength = .{},
    scalar_val: f32 = 0.0,
    kind: u8 = 0,
};

pub const CssRuleHeader = extern struct {
    selector_hash: u64 = 0,
    selector_hash2: u64 = 0,
    selector_hash3: u64 = 0,
    not_hash: u64 = 0,
    inherit_mask: u64 = 0,
    state_mask: u32 = 0,
    specificity: u32 = 0,
    media_min_w: f32 = 0.0,
    media_max_w: f32 = 0.0,
    payload_offset: u32 = 0,
    payload_len: u16 = 0,
    pseudo_flags: u8 = 0,
    ext_sel_len: u8 = 0,
    nth_a: i16 = 0,
    nth_b: i16 = 0,
    media_dark: i8 = -1,
    media_reduced_motion: i8 = -1,
    not_state_mask: u8 = 0,
    _pad: u8 = 0,
};

pub const CssStyleSheet = extern struct {
    rule_headers: [MAX_RULES]CssRuleHeader = @splat(.{}),
    vars: [MAX_CUSTOM_PROPS]CssCustomProp = @splat(.{}),
    rule_count: u32 = 0,
    var_count: u32 = 0,
    payload_used: u32 = 0,
    _pad: u32 = 0,
    payload: [SHEET_PAYLOAD_CAP]u8 = @splat(0),
};

pub const CssKeyframe = extern struct {
    offset: f32 = 0.0,
    style: CssStyle = .{},
    timing: CssTimingFn = .{},
};

pub const CssShadowList = extern struct {
    shadows: [MAX_SHADOWS]CssBoxShadow = @splat(.{}),
    count: u32 = 0,
};

pub const CssAnimSnap = extern struct {
    explicit_mask: u64 = 0,
    opacity: f32 = 1.0,
    corner_squircle: f32 = 2.0,
    font_weight: f32 = 400.0,
    letter_spacing: f32 = 0.0,
    word_spacing: f32 = 0.0,
    bg_color: CssColor = .{},
    typo_color: CssColor = .{},
    font_size: CssLength = .{ .unit = @intFromEnum(Unit.px), .value = 14.0 },
    width: CssLength = .{},
    height: CssLength = .{},
    row_gap: CssLength = .{ .unit = @intFromEnum(Unit.px), .value = 0.0 },
    col_gap: CssLength = .{ .unit = @intFromEnum(Unit.px), .value = 0.0 },
    padding: [4]CssLength = @splat(.{ .unit = @intFromEnum(Unit.px), .value = 0.0 }),
    margin: [4]CssLength = @splat(.{ .unit = @intFromEnum(Unit.px), .value = 0.0 }),
    inset: [4]CssLength = @splat(.{}),
    border_radius: [4]CssLength = @splat(.{ .unit = @intFromEnum(Unit.px), .value = 0.0 }),
    border_width: [4]f32 = .{ 0, 0, 0, 0 },
    border_color: [4]CssColor = @splat(.{}),
    filter: CssFilter = .{},
    backdrop_filter: CssBackdropFilter = .{},
    xform_idx: u16 = ANIM_NO_SLOT,
    grad_idx: u16 = ANIM_NO_SLOT,
    shadow_idx: u16 = ANIM_NO_SLOT,
    display: u8 = @intFromEnum(Display.block),
    visibility: u8 = @intFromEnum(Visibility.visible),
};

pub const CssKeyframes = extern struct {
    id: u32 = 0,
    frame_offsets: [MAX_KEYFRAMES]f32 = @splat(0.0),
    frame_timings: [MAX_KEYFRAMES]CssTimingFn = @splat(.{}),
    frame_snaps: [MAX_KEYFRAMES]u16 = @splat(ANIM_NO_SLOT),
    frame_count: u8 = 0,
    used: bool = false,
    _pad: [2]u8 = .{ 0, 0 },
};

pub const CssAnimSlot = extern struct {
    node_key: u64 = 0,
    trans_elapsed: f32 = 0.0,
    trans_duration: f32 = 0.0,
    trans_delay: f32 = 0.0,
    last_eased: f32 = 1.0,
    trans_timing: CssTimingFn = .{},
    spring_t: Spring1D = .{},
    anim_elapsed: f32 = 0.0,
    anim_kf_id: u32 = 0,
    last_seen_frame: u32 = 0,
    target_snap: u16 = ANIM_NO_SLOT,
    from_snap: u16 = ANIM_NO_SLOT,
    trans_prop: u8 = 0,
    trans_active: bool = false,
    used: bool = false,
    _pad: u8 = 0,
};

pub const CssAnimator = extern struct {
    reduced_motion: bool = false,
    any_active: bool = false,
    _pad0: [2]u8 = .{ 0, 0 },
    next_kf_id: u32 = 1,
    frame_counter: u32 = 0,
    _pad1: u32 = 0,
    slots: [MAX_ANIM_SLOTS]CssAnimSlot = @splat(.{}),
    keyframe_defs: [MAX_KEYFRAME_DEFS]CssKeyframes = @splat(.{}),
    snaps: [MAX_ANIM_SNAPS]CssAnimSnap = @splat(.{}),
    xforms: [MAX_ANIM_XFORMS]CssTransform = @splat(.{}),
    grads: [MAX_ANIM_GRADS]CssGradient = @splat(.{}),
    shadow_lists: [MAX_ANIM_SHADOWS]CssShadowList = @splat(.{}),
    snap_flags: [MAX_ANIM_SNAPS]u8 = @splat(0),
    xform_used: [MAX_ANIM_XFORMS]u8 = @splat(0),
    grad_used: [MAX_ANIM_GRADS]u8 = @splat(0),
    shadow_used: [MAX_ANIM_SHADOWS]u8 = @splat(0),
};

pub const CssLayoutResult = extern struct {
    border_box: Rect = ZERO_RECT,
    padding_box: Rect = ZERO_RECT,
    content_box: Rect = ZERO_RECT,
    visual_aabb: Rect = ZERO_RECT,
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

pub const CssPaintItem = extern struct {
    node_id: u32 = INVALID,
    z_index: i32 = 0,
    tree_order: u32 = 0,
    clip_depth: u16 = 0,
};

comptime {
    // Compile-time C/Zig ABI parity locks (must match MF_CSS_STATIC_ASSERT in include/mf_css.h)
    if (@sizeOf(CssColor) != 40) @compileError("CssColor ABI size mismatch");
    if (@sizeOf(CssLength) != 16) @compileError("CssLength ABI size mismatch");
    if (@sizeOf(CssEnv) != 32) @compileError("CssEnv ABI size mismatch");
    if (@sizeOf(CssTrackSize) != 36) @compileError("CssTrackSize ABI size mismatch");
    if (@sizeOf(CssGridTemplate) != 624) @compileError("CssGridTemplate ABI size mismatch");
    if (@sizeOf(CssGridPlacement) != 24) @compileError("CssGridPlacement ABI size mismatch");
    if (@sizeOf(CssGridArea) != 16) @compileError("CssGridArea ABI size mismatch");
    if (@sizeOf(CssGradient) != 392) @compileError("CssGradient ABI size mismatch");
    if (@sizeOf(CssBgImage) != 92) @compileError("CssBgImage ABI size mismatch");
    if (@sizeOf(CssTypography) != 256) @compileError("CssTypography ABI size mismatch");
    if (@sizeOf(CssTransform) != 560) @compileError("CssTransform ABI size mismatch");
    if (@sizeOf(CssStyle) != 4040) @compileError("CssStyle ABI size mismatch");
    if (@sizeOf(CssRule) != 4080) @compileError("CssRule ABI size mismatch");
    if (@sizeOf(CssRuleHeader) != 72) @compileError("CssRuleHeader ABI size mismatch");
    if (@sizeOf(CssCustomProp) != 72) @compileError("CssCustomProp ABI size mismatch");
    if (@sizeOf(CssStyleSheet) != 79376) @compileError("CssStyleSheet ABI size mismatch");
    if (@sizeOf(CssKeyframe) != 4072) @compileError("CssKeyframe ABI size mismatch");
    if (@sizeOf(CssShadowList) != 244) @compileError("CssShadowList ABI size mismatch");
    if (@sizeOf(CssAnimSnap) != 728) @compileError("CssAnimSnap ABI size mismatch");
    if (@sizeOf(CssKeyframes) != 216) @compileError("CssKeyframes ABI size mismatch");
    if (@sizeOf(CssAnimSlot) != 72) @compileError("CssAnimSlot ABI size mismatch");
    if (@sizeOf(CssAnimator) != 231856) @compileError("CssAnimator ABI size mismatch");
    if (@offsetOf(CssAnimator, "reduced_motion") != 0) @compileError("CssAnimator.reduced_motion must be at offset 0");
    if (@sizeOf(CssLayoutResult) != 228) @compileError("CssLayoutResult ABI size mismatch");
    if (@sizeOf(CssLineBreakResult) != 2576) @compileError("CssLineBreakResult ABI size mismatch");
}

// =========================================================================
// Safe Math & Hashing Helpers
// =========================================================================
pub inline fn clamp01(x: f32) f32 {
    if (!math.isFinite(x)) return 0.0;
    return @min(1.0, @max(0.0, x));
}

pub inline fn finiteOr(x: f32, fallback: f32) f32 {
    return if (math.isFinite(x)) x else fallback;
}

pub inline fn lerpf(a: f32, b: f32, t: f32) f32 {
    return a + (b - a) * t;
}

pub fn fnv1a64(bytes: []const u8) u64 {
    var h: u64 = 0xcbf29ce484222325;
    for (bytes) |b| {
        h ^= @as(u64, b);
        h *%= 0x100000001b3;
    }
    return h;
}

pub fn hashCStr(s_opt: ?[*:0]const u8) u64 {
    const s = s_opt orelse return 0;
    return fnv1a64(std.mem.span(s));
}

pub fn envDefault(vw: f32, vh: f32) CssEnv {
    return .{
        .viewport_w = if (math.isFinite(vw) and vw > 0.0) vw else 1280.0,
        .viewport_h = if (math.isFinite(vh) and vh > 0.0) vh else 800.0,
        .root_font_size = 16.0,
        .font_size = 14.0,
        .backing_scale = 2.0,
        .scroll_x = 0.0,
        .scroll_y = 0.0,
        .dark_mode = false,
        .reduced_motion = false,
        .high_contrast = false,
    };
}

// =========================================================================
// 1. Unified Color Engine (OKLCH, Oklab, sRGB, HSL, Hex, Parser, Mix)
// =========================================================================
pub fn colorTransparent() CssColor {
    return .{
        .srgb = .{ .r = 0, .g = 0, .b = 0, .a = 0 },
        .oklch = .{ .l = 0, .c = 0, .h = 0, .a = 0 },
        .space = @intFromEnum(ColorSpace.transparent),
        .flags = 1,
    };
}

pub fn colorCurrent() CssColor {
    return .{
        .srgb = .{ .r = 0, .g = 0, .b = 0, .a = 1 },
        .oklch = .{ .l = 0, .c = 0, .h = 0, .a = 1 },
        .space = @intFromEnum(ColorSpace.current),
        .flags = 3,
    };
}

pub fn colorRgba(r: f32, g: f32, b: f32, a: f32) CssColor {
    const srgb = Color4{ .r = clamp01(r), .g = clamp01(g), .b = clamp01(b), .a = clamp01(a) };
    return .{
        .srgb = srgb,
        .oklch = oklch.srgbToOklch(srgb),
        .space = @intFromEnum(ColorSpace.srgb),
        .flags = 1,
    };
}

pub fn colorRgb(r: f32, g: f32, b: f32) CssColor {
    return colorRgba(r, g, b, 1.0);
}

pub fn colorRgba8(r: u8, g: u8, b: u8, a: u8) CssColor {
    return colorRgba(
        @as(f32, @floatFromInt(r)) / 255.0,
        @as(f32, @floatFromInt(g)) / 255.0,
        @as(f32, @floatFromInt(b)) / 255.0,
        @as(f32, @floatFromInt(a)) / 255.0,
    );
}

pub fn colorHex(rgb_hex: u32, alpha: f32) CssColor {
    const r: u8 = @intCast((rgb_hex >> 16) & 0xFF);
    const g: u8 = @intCast((rgb_hex >> 8) & 0xFF);
    const b: u8 = @intCast(rgb_hex & 0xFF);
    return colorRgba(
        @as(f32, @floatFromInt(r)) / 255.0,
        @as(f32, @floatFromInt(g)) / 255.0,
        @as(f32, @floatFromInt(b)) / 255.0,
        clamp01(alpha),
    );
}

pub fn colorHexRgba(rgba_hex: u32) CssColor {
    return colorRgba8(
        @intCast((rgba_hex >> 24) & 0xFF),
        @intCast((rgba_hex >> 16) & 0xFF),
        @intCast((rgba_hex >> 8) & 0xFF),
        @intCast(rgba_hex & 0xFF),
    );
}

pub fn colorOklch(l: f32, c: f32, h_deg: f32, alpha: f32) CssColor {
    const raw = Oklch{
        .l = clamp01(l),
        .c = if (math.isFinite(c) and c > 0.0) c else 0.0,
        .h = oklch.wrapHueDeg(h_deg),
        .a = clamp01(alpha),
    };
    const clipped = oklch.gamutClip(raw);
    return .{
        .srgb = oklch.oklchToSrgb(clipped),
        .oklch = raw,
        .space = @intFromEnum(ColorSpace.oklch),
        .flags = 1,
    };
}

pub fn colorOklab(l: f32, a_ch: f32, b_ch: f32, alpha: f32) CssColor {
    const fa = finiteOr(a_ch, 0.0);
    const fb = finiteOr(b_ch, 0.0);
    const c = @sqrt(fa * fa + fb * fb);
    const h = if (c > 1e-6) oklch.wrapHueDeg(math.atan2(fb, fa) * (180.0 / math.pi)) else 0.0;
    var out = colorOklch(l, c, h, alpha);
    out.space = @intFromEnum(ColorSpace.oklab);
    return out;
}

pub fn colorHsl(h_deg: f32, s_in: f32, l_in: f32, alpha: f32) CssColor {
    const h = oklch.wrapHueDeg(h_deg);
    const s = clamp01(s_in);
    const l = clamp01(l_in);
    const c = (1.0 - @abs(2.0 * l - 1.0)) * s;
    const h_prime = h / 60.0;
    const x = c * (1.0 - @abs(@rem(h_prime, 2.0) - 1.0));
    var r1: f32 = 0.0;
    var g1: f32 = 0.0;
    var b1: f32 = 0.0;
    if (h_prime < 1.0) {
        r1 = c;
        g1 = x;
    } else if (h_prime < 2.0) {
        r1 = x;
        g1 = c;
    } else if (h_prime < 3.0) {
        g1 = c;
        b1 = x;
    } else if (h_prime < 4.0) {
        g1 = x;
        b1 = c;
    } else if (h_prime < 5.0) {
        r1 = x;
        b1 = c;
    } else {
        r1 = c;
        b1 = x;
    }
    const m = l - c * 0.5;
    var out = colorRgba(r1 + m, g1 + m, b1 + m, alpha);
    out.space = @intFromEnum(ColorSpace.hsl);
    return out;
}

inline fn srgbToLin(c: f32) f32 {
    const x = clamp01(c);
    return if (x <= 0.04045) x / 12.92 else math.pow(f32, (x + 0.055) / 1.055, 2.4);
}

inline fn linToSrgb(c: f32) f32 {
    const x = clamp01(c);
    return if (x <= 0.0031308) x * 12.92 else 1.055 * math.pow(f32, x, 1.0 / 2.4) - 0.055;
}

pub fn colorMix(a: CssColor, b: CssColor, t_in: f32, space_raw: u32, hue_raw: u32) CssColor {
    const t = clamp01(t_in);
    const space = enumFromU32(ColorSpace, space_raw, .oklab);
    const hue_mode = enumFromU32(HueInterp, hue_raw, .shortest);
    return switch (space) {
        .oklch => blk: {
            const mixed = oklch.oklchLerp(a.oklch, b.oklch, t, hue_mode);
            break :blk colorOklch(mixed.l, mixed.c, mixed.h, mixed.a);
        },
        .oklab => blk: {
            const ah = @as(f32, a.oklch.h) * (math.pi / 180.0);
            const bh = @as(f32, b.oklch.h) * (math.pi / 180.0);
            const l = lerpf(a.oklch.l, b.oklch.l, t);
            const ca = lerpf(a.oklch.c * @cos(ah), b.oklch.c * @cos(bh), t);
            const cb = lerpf(a.oklch.c * @sin(ah), b.oklch.c * @sin(bh), t);
            const al = lerpf(a.srgb.a, b.srgb.a, t);
            break :blk colorOklab(l, ca, cb, al);
        },
        .linear_srgb => blk: {
            const r = linToSrgb(lerpf(srgbToLin(a.srgb.r), srgbToLin(b.srgb.r), t));
            const g = linToSrgb(lerpf(srgbToLin(a.srgb.g), srgbToLin(b.srgb.g), t));
            const bl = linToSrgb(lerpf(srgbToLin(a.srgb.b), srgbToLin(b.srgb.b), t));
            const al = lerpf(a.srgb.a, b.srgb.a, t);
            var out = colorRgba(r, g, bl, al);
            out.space = @intFromEnum(ColorSpace.linear_srgb);
            break :blk out;
        },
        else => colorRgba(
            lerpf(a.srgb.r, b.srgb.r, t),
            lerpf(a.srgb.g, b.srgb.g, t),
            lerpf(a.srgb.b, b.srgb.b, t),
            lerpf(a.srgb.a, b.srgb.a, t),
        ),
    };
}

// Zero-Allocation CSS Color String Parser
fn hexNib(c: u8) ?u8 {
    if (c >= '0' and c <= '9') return c - '0';
    if (c >= 'a' and c <= 'f') return c - 'a' + 10;
    if (c >= 'A' and c <= 'F') return c - 'A' + 10;
    return null;
}

fn asciiLowerEq(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |ca, cb| {
        const la = if (ca >= 'A' and ca <= 'Z') ca + 32 else ca;
        const lb = if (cb >= 'A' and cb <= 'Z') cb + 32 else cb;
        if (la != lb) return false;
    }
    return true;
}

fn trimWs(s: []const u8) []const u8 {
    var start: usize = 0;
    var end: usize = s.len;
    while (start < end and (s[start] == ' ' or s[start] == '\t' or s[start] == '\r' or s[start] == '\n')) start += 1;
    while (end > start and (s[end - 1] == ' ' or s[end - 1] == '\t' or s[end - 1] == '\r' or s[end - 1] == '\n')) end -= 1;
    return s[start..end];
}

const ParsedNum = struct {
    val: f32,
    is_pct: bool,
    is_rad: bool,
    is_turn: bool,
    is_grad: bool,
    next: usize,
};

fn parseCssNum(s: []const u8, idx_in: usize) ?ParsedNum {
    var i = idx_in;
    while (i < s.len and (s[i] == ' ' or s[i] == '\t' or s[i] == ',' or s[i] == '/')) i += 1;
    if (i >= s.len) return null;
    if (i + 4 <= s.len and asciiLowerEq(s[i .. i + 4], "none") and
        (i + 4 == s.len or s[i + 4] == ' ' or s[i + 4] == '\t' or s[i + 4] == ',' or s[i + 4] == '/'))
    {
        return .{ .val = 0.0, .is_pct = false, .is_rad = false, .is_turn = false, .is_grad = false, .next = i + 4 };
    }
    const start = i;
    if (s[i] == '+' or s[i] == '-') i += 1;
    var has_digit = false;
    while (i < s.len and s[i] >= '0' and s[i] <= '9') {
        has_digit = true;
        i += 1;
    }
    if (i < s.len and s[i] == '.') {
        i += 1;
        while (i < s.len and s[i] >= '0' and s[i] <= '9') {
            has_digit = true;
            i += 1;
        }
    }
    if (!has_digit) return null;
    if (i < s.len and (s[i] == 'e' or s[i] == 'E')) {
        const exp_start = i;
        i += 1;
        if (i < s.len and (s[i] == '+' or s[i] == '-')) i += 1;
        var ed: usize = 0;
        while (i < s.len and s[i] >= '0' and s[i] <= '9') {
            ed += 1;
            i += 1;
        }
        if (ed == 0) i = exp_start;
    }
    const num_str = s[start..i];
    const val = std.fmt.parseFloat(f32, num_str) catch return null;
    var is_pct = false;
    var is_rad = false;
    var is_turn = false;
    var is_grad = false;
    if (i < s.len and s[i] == '%') {
        is_pct = true;
        i += 1;
    } else if (i + 3 <= s.len and asciiLowerEq(s[i .. i + 3], "deg")) {
        i += 3;
    } else if (i + 3 <= s.len and asciiLowerEq(s[i .. i + 3], "rad")) {
        is_rad = true;
        i += 3;
    } else if (i + 4 <= s.len and asciiLowerEq(s[i .. i + 4], "turn")) {
        is_turn = true;
        i += 4;
    } else if (i + 4 <= s.len and asciiLowerEq(s[i .. i + 4], "grad")) {
        is_grad = true;
        i += 4;
    }
    return .{ .val = val, .is_pct = is_pct, .is_rad = is_rad, .is_turn = is_turn, .is_grad = is_grad, .next = i };
}

fn parseAngleDeg(n: ParsedNum) f32 {
    if (n.is_rad) return n.val * (180.0 / math.pi);
    if (n.is_turn) return n.val * 360.0;
    if (n.is_grad) return n.val * 0.9;
    return n.val;
}

pub fn colorParse(raw: []const u8) ?CssColor {
    const s = trimWs(raw);
    if (s.len == 0) return null;

    if (s[0] == '#') {
        const hex = s[1..];
        if (hex.len == 3 or hex.len == 4) {
            const r = hexNib(hex[0]) orelse return null;
            const g = hexNib(hex[1]) orelse return null;
            const b = hexNib(hex[2]) orelse return null;
            const a: u8 = if (hex.len == 4) (hexNib(hex[3]) orelse return null) else 0xF;
            return colorRgba8(r * 17, g * 17, b * 17, a * 17);
        } else if (hex.len == 6 or hex.len == 8) {
            const r = ((hexNib(hex[0]) orelse return null) << 4) | (hexNib(hex[1]) orelse return null);
            const g = ((hexNib(hex[2]) orelse return null) << 4) | (hexNib(hex[3]) orelse return null);
            const b = ((hexNib(hex[4]) orelse return null) << 4) | (hexNib(hex[5]) orelse return null);
            const a: u8 = if (hex.len == 8)
                (((hexNib(hex[6]) orelse return null) << 4) | (hexNib(hex[7]) orelse return null))
            else
                255;
            return colorRgba8(r, g, b, a);
        }
        return null;
    }

    if (asciiLowerEq(s, "transparent")) return colorTransparent();
    if (asciiLowerEq(s, "currentcolor")) return colorCurrent();

    // Named CSS colors (standard palette)
    const Named = struct { name: []const u8, hex: u32 };
    const named_table = [_]Named{
        .{ .name = "black", .hex = 0x000000 },
        .{ .name = "white", .hex = 0xFFFFFF },
        .{ .name = "red", .hex = 0xFF0000 },
        .{ .name = "green", .hex = 0x008000 },
        .{ .name = "blue", .hex = 0x0000FF },
        .{ .name = "yellow", .hex = 0xFFFF00 },
        .{ .name = "cyan", .hex = 0x00FFFF },
        .{ .name = "aqua", .hex = 0x00FFFF },
        .{ .name = "magenta", .hex = 0xFF00FF },
        .{ .name = "fuchsia", .hex = 0xFF00FF },
        .{ .name = "gray", .hex = 0x808080 },
        .{ .name = "grey", .hex = 0x808080 },
        .{ .name = "silver", .hex = 0xC0C0C0 },
        .{ .name = "orange", .hex = 0xFFA500 },
        .{ .name = "purple", .hex = 0x800080 },
        .{ .name = "indigo", .hex = 0x4B0082 },
        .{ .name = "violet", .hex = 0xEE82EE },
        .{ .name = "pink", .hex = 0xFFC0CB },
        .{ .name = "coral", .hex = 0xFF7F50 },
        .{ .name = "crimson", .hex = 0xDC143C },
        .{ .name = "gold", .hex = 0xFFD700 },
        .{ .name = "navy", .hex = 0x000080 },
        .{ .name = "teal", .hex = 0x008080 },
        .{ .name = "lime", .hex = 0x00FF00 },
        .{ .name = "rebeccapurple", .hex = 0x663399 },
        .{ .name = "slategray", .hex = 0x708090 },
        .{ .name = "cornflowerblue", .hex = 0x6495ED },
    };
    for (named_table) |item| {
        if (asciiLowerEq(s, item.name)) return colorHex(item.hex, 1.0);
    }

    // Functional notation: fn(args...)
    const open = std.mem.indexOfScalar(u8, s, '(') orelse return null;
    if (s[s.len - 1] != ')') return null;
    const fname = trimWs(s[0..open]);
    const args = s[open + 1 .. s.len - 1];

    const n0 = parseCssNum(args, 0) orelse return null;
    const n1 = parseCssNum(args, n0.next) orelse return null;
    const n2 = parseCssNum(args, n1.next) orelse return null;
    const n3 = parseCssNum(args, n2.next);
    const tail_pos = if (n3) |a| a.next else n2.next;
    if (trimWs(args[tail_pos..]).len != 0) return null;
    const alpha: f32 = if (n3) |a| (if (a.is_pct) a.val * 0.01 else a.val) else 1.0;

    if (asciiLowerEq(fname, "rgb") or asciiLowerEq(fname, "rgba")) {
        const r = if (n0.is_pct) n0.val * 0.01 else n0.val / 255.0;
        const g = if (n1.is_pct) n1.val * 0.01 else n1.val / 255.0;
        const b = if (n2.is_pct) n2.val * 0.01 else n2.val / 255.0;
        return colorRgba(r, g, b, alpha);
    }
    if (asciiLowerEq(fname, "hsl") or asciiLowerEq(fname, "hsla")) {
        const h = parseAngleDeg(n0);
        const sat = if (n1.is_pct) n1.val * 0.01 else n1.val;
        const lit = if (n2.is_pct) n2.val * 0.01 else n2.val;
        return colorHsl(h, sat, lit, alpha);
    }
    if (asciiLowerEq(fname, "oklch")) {
        const l = if (n0.is_pct) n0.val * 0.01 else n0.val;
        const c = if (n1.is_pct) n1.val * 0.004 else n1.val; // CSS Color 4: 100% chroma = 0.4
        const h = parseAngleDeg(n2);
        return colorOklch(l, c, h, alpha);
    }
    if (asciiLowerEq(fname, "oklab")) {
        const l = if (n0.is_pct) n0.val * 0.01 else n0.val;
        const a_v = if (n1.is_pct) n1.val * 0.004 else n1.val;
        const b_v = if (n2.is_pct) n2.val * 0.004 else n2.val;
        return colorOklab(l, a_v, b_v, alpha);
    }
    return null;
}

// =========================================================================
// 2. Length, Percentage, Calc & Clamp Resolution
// =========================================================================
pub fn resolveLength(len: CssLength, pct_basis: f32, env: CssEnv, fallback: f32) f32 {
    const u = enumFromU32(Unit, len.unit, .auto);
    const basis = if (math.isFinite(pct_basis) and pct_basis >= 0.0) pct_basis else 0.0;
    const vw = if (math.isFinite(env.viewport_w) and env.viewport_w > 0.0) env.viewport_w else 1280.0;
    const vh = if (math.isFinite(env.viewport_h) and env.viewport_h > 0.0) env.viewport_h else 800.0;
    const rfs = if (math.isFinite(env.root_font_size) and env.root_font_size > 0.0) env.root_font_size else 16.0;
    const efs = if (math.isFinite(env.font_size) and env.font_size > 0.0) env.font_size else rfs;
    const v0 = finiteOr(len.value, 0.0);
    const v1 = finiteOr(len.secondary, 0.0);
    const v2 = finiteOr(len.tertiary, 0.0);

    return switch (u) {
        .px => v0,
        .percent => basis * (v0 * 0.01),
        .vw => vw * (v0 * 0.01),
        .vh => vh * (v0 * 0.01),
        .vmin => @min(vw, vh) * (v0 * 0.01),
        .vmax => @max(vw, vh) * (v0 * 0.01),
        .em => efs * v0,
        .rem => rfs * v0,
        .ch => efs * 0.6 * v0,
        .calc_px_pct => v0 + basis * (v1 * 0.01),
        .min_px_pct => @min(v0, basis * (v1 * 0.01)),
        .max_px_pct => @max(v0, basis * (v1 * 0.01)),
        .clamp_px_vw => @max(v0, @min(vw * (v1 * 0.01), v2)),
        .clamp_px_pct => @max(v0, @min(basis * (v1 * 0.01), v2)),
        .fit_content => v0,
        .auto, .none, .fr, .min_content, .max_content => fallback,
    };
}

pub inline fn isDefiniteLength(len: CssLength) bool {
    const u = enumFromU32(Unit, len.unit, .auto);
    return switch (u) {
        .auto, .none, .fr, .min_content, .max_content, .fit_content => false,
        else => true,
    };
}

// =========================================================================
// 3. Replaced Image Object-Fit Geometry Solver
// =========================================================================
pub fn computeObjectFit(box: Rect, img_w: f32, img_h: f32, fit_raw: u32, pos_x_in: f32, pos_y_in: f32) CssImagePlacement {
    var out = CssImagePlacement{ .dest_rect = box };
    if (!math.isFinite(box.w) or !math.isFinite(box.h) or box.w <= 0.0 or box.h <= 0.0) return out;
    if (!math.isFinite(img_w) or !math.isFinite(img_h) or img_w <= 0.0 or img_h <= 0.0) return out;

    const px = clamp01(pos_x_in);
    const py = clamp01(pos_y_in);
    const fit = enumFromU32(ObjectFit, fit_raw, .fill);

    switch (fit) {
        .fill => return out,
        .contain => {
            const scale = @min(box.w / img_w, box.h / img_h);
            const dw = img_w * scale;
            const dh = img_h * scale;
            out.dest_rect = .{
                .x = box.x + (box.w - dw) * px,
                .y = box.y + (box.h - dh) * py,
                .w = dw,
                .h = dh,
            };
            return out;
        },
        .cover => {
            const scale = @max(box.w / img_w, box.h / img_h);
            const scaled_w = img_w * scale;
            const scaled_h = img_h * scale;
            const u_span = box.w / @max(scaled_w, 1e-5);
            const v_span = box.h / @max(scaled_h, 1e-5);
            out.uv_x0 = (1.0 - u_span) * px;
            out.uv_y0 = (1.0 - v_span) * py;
            out.uv_x1 = out.uv_x0 + u_span;
            out.uv_y1 = out.uv_y0 + v_span;
            return out;
        },
        .none => {
            if (img_w <= box.w and img_h <= box.h) {
                out.dest_rect = .{
                    .x = box.x + (box.w - img_w) * px,
                    .y = box.y + (box.h - img_h) * py,
                    .w = img_w,
                    .h = img_h,
                };
            } else {
                const dw = @min(box.w, img_w);
                const dh = @min(box.h, img_h);
                out.dest_rect = .{
                    .x = box.x + (box.w - dw) * px,
                    .y = box.y + (box.h - dh) * py,
                    .w = dw,
                    .h = dh,
                };
                const u_span = dw / img_w;
                const v_span = dh / img_h;
                out.uv_x0 = (1.0 - u_span) * px;
                out.uv_y0 = (1.0 - v_span) * py;
                out.uv_x1 = out.uv_x0 + u_span;
                out.uv_y1 = out.uv_y0 + v_span;
            }
            return out;
        },
        .scale_down => {
            if (img_w <= box.w and img_h <= box.h) {
                return computeObjectFit(box, img_w, img_h, @intFromEnum(ObjectFit.none), px, py);
            }
            return computeObjectFit(box, img_w, img_h, @intFromEnum(ObjectFit.contain), px, py);
        },
    }
}

// =========================================================================
// 4. CSS Filter Effects Level 1 -> Composed 4x4 GPU Color Matrix
// =========================================================================
pub fn filterIdentity() CssFilter {
    return .{};
}

fn colorMatMul(a: CssColorMatrix, b: CssColorMatrix) CssColorMatrix {
    // Applies `a` AFTER `b`: out = A * (B * c + b_bias) + a_bias
    var out = CssColorMatrix{ .is_identity = false };
    for (0..4) |r| {
        for (0..4) |c| {
            var sum: f32 = 0.0;
            for (0..4) |k| sum += a.m[r * 4 + k] * b.m[k * 4 + c];
            out.m[r * 4 + c] = sum;
        }
        var bsum: f32 = a.bias[r];
        for (0..4) |k| bsum += a.m[r * 4 + k] * b.bias[k];
        out.bias[r] = bsum;
    }
    return out;
}

pub fn filterToColorMatrix(f_in: *const CssFilter) CssColorMatrix {
    var acc = CssColorMatrix{};
    var dirty = false;

    const gray = clamp01(f_in.grayscale);
    if (gray > 1e-4) {
        const inv = 1.0 - gray;
        const m = CssColorMatrix{
            .m = .{
                0.2126 + 0.7874 * inv, 0.7152 - 0.7152 * inv, 0.0722 - 0.0722 * inv, 0,
                0.2126 - 0.2126 * inv, 0.7152 + 0.2848 * inv, 0.0722 - 0.0722 * inv, 0,
                0.2126 - 0.2126 * inv, 0.7152 - 0.7152 * inv, 0.0722 + 0.9278 * inv, 0,
                0,                     0,                     0,                     1,
            },
            .is_identity = false,
        };
        acc = colorMatMul(m, acc);
        dirty = true;
    }

    const sep = clamp01(f_in.sepia);
    if (sep > 1e-4) {
        const inv = 1.0 - sep;
        const m = CssColorMatrix{
            .m = .{
                0.393 + 0.607 * inv, 0.769 - 0.769 * inv, 0.189 - 0.189 * inv, 0,
                0.349 - 0.349 * inv, 0.686 + 0.314 * inv, 0.168 - 0.168 * inv, 0,
                0.272 - 0.272 * inv, 0.534 - 0.534 * inv, 0.131 + 0.869 * inv, 0,
                0,                   0,                   0,                   1,
            },
            .is_identity = false,
        };
        acc = colorMatMul(m, acc);
        dirty = true;
    }

    const sat = @max(0.0, finiteOr(f_in.saturate, 1.0));
    if (@abs(sat - 1.0) > 1e-4) {
        const m = CssColorMatrix{
            .m = .{
                0.213 + 0.787 * sat, 0.715 - 0.715 * sat, 0.072 - 0.072 * sat, 0,
                0.213 - 0.213 * sat, 0.715 + 0.285 * sat, 0.072 - 0.072 * sat, 0,
                0.213 - 0.213 * sat, 0.715 - 0.715 * sat, 0.072 + 0.928 * sat, 0,
                0,                   0,                   0,                   1,
            },
            .is_identity = false,
        };
        acc = colorMatMul(m, acc);
        dirty = true;
    }

    const hue_deg = finiteOr(f_in.hue_rotate_deg, 0.0);
    if (@abs(hue_deg) > 1e-4) {
        const rad = hue_deg * (math.pi / 180.0);
        const c = @cos(rad);
        const s = @sin(rad);
        const m = CssColorMatrix{
            .m = .{
                0.213 + c * 0.787 - s * 0.213, 0.715 - c * 0.715 - s * 0.715, 0.072 - c * 0.072 + s * 0.928, 0,
                0.213 - c * 0.213 + s * 0.143, 0.715 + c * 0.285 + s * 0.140, 0.072 - c * 0.072 - s * 0.283, 0,
                0.213 - c * 0.213 - s * 0.787, 0.715 - c * 0.715 + s * 0.715, 0.072 + c * 0.928 + s * 0.072, 0,
                0,                             0,                             0,                             1,
            },
            .is_identity = false,
        };
        acc = colorMatMul(m, acc);
        dirty = true;
    }

    const inv_amt = clamp01(f_in.invert);
    if (inv_amt > 1e-4) {
        const s = 1.0 - 2.0 * inv_amt;
        const m = CssColorMatrix{
            .m = .{
                s, 0, 0, 0,
                0, s, 0, 0,
                0, 0, s, 0,
                0, 0, 0, 1,
            },
            .bias = .{ inv_amt, inv_amt, inv_amt, 0.0 },
            .is_identity = false,
        };
        acc = colorMatMul(m, acc);
        dirty = true;
    }

    const con = @max(0.0, finiteOr(f_in.contrast, 1.0));
    if (@abs(con - 1.0) > 1e-4) {
        const b = 0.5 * (1.0 - con);
        const m = CssColorMatrix{
            .m = .{
                con, 0,   0,   0,
                0,   con, 0,   0,
                0,   0,   con, 0,
                0,   0,   0,   1,
            },
            .bias = .{ b, b, b, 0.0 },
            .is_identity = false,
        };
        acc = colorMatMul(m, acc);
        dirty = true;
    }

    const bri = @max(0.0, finiteOr(f_in.brightness, 1.0));
    if (@abs(bri - 1.0) > 1e-4) {
        const m = CssColorMatrix{
            .m = .{
                bri, 0,   0,   0,
                0,   bri, 0,   0,
                0,   0,   bri, 0,
                0,   0,   0,   1,
            },
            .is_identity = false,
        };
        acc = colorMatMul(m, acc);
        dirty = true;
    }

    acc.is_identity = !dirty;
    return acc;
}

// =========================================================================
// 5. SIMD 4x4 Homogeneous Matrix Algebra, CSS Level 2 Decompose & SLERP
//    Storage: Column-Major (m[col * 4 + row]), matching Metal float4x4 1:1.
// =========================================================================
pub inline fn mat4Identity() CssMat4 {
    return .{};
}

inline fn mat4Col(m: CssMat4, col: usize) Vec4 {
    const i = col * 4;
    return .{ m.m[i], m.m[i + 1], m.m[i + 2], m.m[i + 3] };
}

pub fn mat4Mul(a: CssMat4, b: CssMat4) CssMat4 {
    const a0 = mat4Col(a, 0);
    const a1 = mat4Col(a, 1);
    const a2 = mat4Col(a, 2);
    const a3 = mat4Col(a, 3);
    var out: CssMat4 = undefined;
    inline for (0..4) |c| {
        const bi = c * 4;
        const r = a0 * @as(Vec4, @splat(b.m[bi])) +
            a1 * @as(Vec4, @splat(b.m[bi + 1])) +
            a2 * @as(Vec4, @splat(b.m[bi + 2])) +
            a3 * @as(Vec4, @splat(b.m[bi + 3]));
        out.m[bi] = r[0];
        out.m[bi + 1] = r[1];
        out.m[bi + 2] = r[2];
        out.m[bi + 3] = r[3];
    }
    return out;
}

pub fn mat4Translate(tx: f32, ty: f32, tz: f32) CssMat4 {
    var m = mat4Identity();
    m.m[12] = finiteOr(tx, 0.0);
    m.m[13] = finiteOr(ty, 0.0);
    m.m[14] = finiteOr(tz, 0.0);
    return m;
}

pub fn mat4Scale(sx: f32, sy: f32, sz: f32) CssMat4 {
    var m = mat4Identity();
    m.m[0] = finiteOr(sx, 1.0);
    m.m[5] = finiteOr(sy, 1.0);
    m.m[10] = finiteOr(sz, 1.0);
    return m;
}

pub fn mat4RotateAxis(ax_in: f32, ay_in: f32, az_in: f32, deg: f32) CssMat4 {
    const ax0 = finiteOr(ax_in, 0.0);
    const ay0 = finiteOr(ay_in, 0.0);
    const az0 = finiteOr(az_in, 1.0);
    const len = @sqrt(ax0 * ax0 + ay0 * ay0 + az0 * az0);
    if (len <= 1e-7) return mat4Identity();
    const x = ax0 / len;
    const y = ay0 / len;
    const z = az0 / len;
    const rad = finiteOr(deg, 0.0) * (math.pi / 180.0);
    const c = @cos(rad);
    const s = @sin(rad);
    const t = 1.0 - c;
    return .{ .m = .{
        t * x * x + c,     t * x * y + s * z, t * x * z - s * y, 0,
        t * x * y - s * z, t * y * y + c,     t * y * z + s * x, 0,
        t * x * z + s * y, t * y * z - s * x, t * z * z + c,     0,
        0,                 0,                 0,                 1,
    } };
}

pub fn mat4Skew(ax_deg: f32, ay_deg: f32) CssMat4 {
    var m = mat4Identity();
    const rx = @max(-1.55, @min(1.55, finiteOr(ax_deg, 0.0) * (math.pi / 180.0)));
    const ry = @max(-1.55, @min(1.55, finiteOr(ay_deg, 0.0) * (math.pi / 180.0)));
    m.m[4] = @tan(rx); // row 0, col 1
    m.m[1] = @tan(ry); // row 1, col 0
    return m;
}

pub fn mat4Perspective(d_px: f32) CssMat4 {
    var m = mat4Identity();
    if (math.isFinite(d_px) and d_px > 1.0) {
        m.m[11] = -1.0 / d_px; // row 3, col 2
    }
    return m;
}

pub fn transformToMat4(xf: *const CssTransform, border_box: Rect, env: CssEnv) CssMat4 {
    if (xf.op_count == 0 and !xf.has_raw_matrix) return mat4Identity();

    const ox = border_box.x + resolveLength(xf.origin_x, border_box.w, env, border_box.w * 0.5);
    const oy = border_box.y + resolveLength(xf.origin_y, border_box.h, env, border_box.h * 0.5);
    const oz = finiteOr(xf.origin_z, 0.0);

    var local = mat4Identity();
    if (xf.has_raw_matrix) {
        local.m = xf.raw_matrix;
    } else {
        const count: usize = @min(xf.op_count, MAX_TRANSFORM_OPS);
        for (0..count) |i| {
            const op = xf.ops[i];
            const kind = enumFromU32(TransformOpKind, op.kind, .none);
            const step: CssMat4 = switch (kind) {
                .none => mat4Identity(),
                .translate => mat4Translate(
                    resolveLength(op.x, border_box.w, env, 0.0),
                    resolveLength(op.y, border_box.h, env, 0.0),
                    finiteOr(op.a, 0.0),
                ),
                .scale => mat4Scale(
                    finiteOr(op.a, 1.0),
                    finiteOr(op.b, 1.0),
                    if (op.c == 0.0) 1.0 else finiteOr(op.c, 1.0),
                ),
                .rotate_z => mat4RotateAxis(0.0, 0.0, 1.0, op.a),
                .rotate_x => mat4RotateAxis(1.0, 0.0, 0.0, op.a),
                .rotate_y => mat4RotateAxis(0.0, 1.0, 0.0, op.a),
                .rotate_3d => mat4RotateAxis(op.a, op.b, op.c, op.d),
                .skew => mat4Skew(op.a, op.b),
                .perspective => mat4Perspective(op.a),
            };
            local = mat4Mul(local, step);
        }
    }

    return mat4Mul(mat4Mul(mat4Translate(ox, oy, oz), local), mat4Translate(-ox, -oy, -oz));
}

pub fn mat4Invert(mat: CssMat4) ?CssMat4 {
    const m = mat.m;
    var inv: [16]f32 = undefined;

    inv[0] = m[5] * m[10] * m[15] - m[5] * m[11] * m[14] - m[9] * m[6] * m[15] + m[9] * m[7] * m[14] + m[13] * m[6] * m[11] - m[13] * m[7] * m[10];
    inv[4] = -m[4] * m[10] * m[15] + m[4] * m[11] * m[14] + m[8] * m[6] * m[15] - m[8] * m[7] * m[14] - m[12] * m[6] * m[11] + m[12] * m[7] * m[10];
    inv[8] = m[4] * m[9] * m[15] - m[4] * m[11] * m[13] - m[8] * m[5] * m[15] + m[8] * m[7] * m[13] + m[12] * m[5] * m[11] - m[12] * m[7] * m[9];
    inv[12] = -m[4] * m[9] * m[14] + m[4] * m[10] * m[13] + m[8] * m[5] * m[14] - m[8] * m[6] * m[13] - m[12] * m[5] * m[10] + m[12] * m[6] * m[9];

    inv[1] = -m[1] * m[10] * m[15] + m[1] * m[11] * m[14] + m[9] * m[2] * m[15] - m[9] * m[3] * m[14] - m[13] * m[2] * m[11] + m[13] * m[3] * m[10];
    inv[5] = m[0] * m[10] * m[15] - m[0] * m[11] * m[14] - m[8] * m[2] * m[15] + m[8] * m[3] * m[14] + m[12] * m[2] * m[11] - m[12] * m[3] * m[10];
    inv[9] = -m[0] * m[9] * m[15] + m[0] * m[11] * m[13] + m[8] * m[1] * m[15] - m[8] * m[3] * m[13] - m[12] * m[1] * m[11] + m[12] * m[3] * m[9];
    inv[13] = m[0] * m[9] * m[14] - m[0] * m[10] * m[13] - m[8] * m[1] * m[14] + m[8] * m[2] * m[13] + m[12] * m[1] * m[10] - m[12] * m[2] * m[9];

    inv[2] = m[1] * m[6] * m[15] - m[1] * m[7] * m[14] - m[5] * m[2] * m[15] + m[5] * m[3] * m[14] + m[13] * m[2] * m[7] - m[13] * m[3] * m[6];
    inv[6] = -m[0] * m[6] * m[15] + m[0] * m[7] * m[14] + m[4] * m[2] * m[15] - m[4] * m[3] * m[14] - m[12] * m[2] * m[7] + m[12] * m[3] * m[6];
    inv[10] = m[0] * m[5] * m[15] - m[0] * m[7] * m[13] - m[4] * m[1] * m[15] + m[4] * m[3] * m[13] + m[12] * m[1] * m[7] - m[12] * m[3] * m[5];
    inv[14] = -m[0] * m[5] * m[14] + m[0] * m[6] * m[13] + m[4] * m[1] * m[14] - m[4] * m[2] * m[13] - m[12] * m[1] * m[6] + m[12] * m[2] * m[5];

    inv[3] = -m[1] * m[6] * m[11] + m[1] * m[7] * m[10] + m[5] * m[2] * m[11] - m[5] * m[3] * m[10] - m[9] * m[2] * m[7] + m[9] * m[3] * m[6];
    inv[7] = m[0] * m[6] * m[11] - m[0] * m[7] * m[10] - m[4] * m[2] * m[11] + m[4] * m[3] * m[10] + m[8] * m[2] * m[7] - m[8] * m[3] * m[6];
    inv[11] = -m[0] * m[5] * m[11] + m[0] * m[7] * m[9] + m[4] * m[1] * m[11] - m[4] * m[3] * m[9] - m[8] * m[1] * m[7] + m[8] * m[3] * m[5];
    inv[15] = m[0] * m[5] * m[10] - m[0] * m[6] * m[9] - m[4] * m[1] * m[10] + m[4] * m[2] * m[9] + m[8] * m[1] * m[6] - m[8] * m[2] * m[5];

    const det = m[0] * inv[0] + m[1] * inv[4] + m[2] * inv[8] + m[3] * inv[12];
    if (!math.isFinite(det) or @abs(det) < 1e-10) return null;
    const inv_det = 1.0 / det;
    for (0..16) |i| inv[i] *= inv_det;
    return .{ .m = inv };
}

pub fn mat4ProjectPoint(mat: CssMat4, x: f32, y: f32) ?[2]f32 {
    const m = mat.m;
    const ox = m[0] * x + m[4] * y + m[12];
    const oy = m[1] * x + m[5] * y + m[13];
    const ow = m[3] * x + m[7] * y + m[15];
    if (!math.isFinite(ow) or ow <= 1e-5) return null;
    return .{ ox / ow, oy / ow };
}

/// Exact ray-plane intersection unprojection from screen (sx, sy) onto element local z = 0 plane.
pub fn mat4UnprojectPoint(inv_mat: CssMat4, sx: f32, sy: f32) ?[2]f32 {
    const m = inv_mat.m;
    // Solve local_z = m[2]*sx + m[6]*sy + m[10]*sz + m[14] == 0 for sz
    const denom_z = m[10];
    const sz: f32 = if (@abs(denom_z) > 1e-7) -(m[2] * sx + m[6] * sy + m[14]) / denom_z else 0.0;
    const lx = m[0] * sx + m[4] * sy + m[8] * sz + m[12];
    const ly = m[1] * sx + m[5] * sy + m[9] * sz + m[13];
    const lw = m[3] * sx + m[7] * sy + m[11] * sz + m[15];
    if (!math.isFinite(lw) or @abs(lw) < 1e-6) return null;
    return .{ lx / lw, ly / lw };
}

fn vec3Len(v: [3]f32) f32 {
    return @sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);
}

fn vec3Dot(a: [3]f32, b: [3]f32) f32 {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

fn vec3Cross(a: [3]f32, b: [3]f32) [3]f32 {
    return .{
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    };
}

/// Exact W3C CSS Transforms Level 2 4x4 Matrix Decomposition (Gram-Schmidt + Shepperd Quaternion).
pub fn mat4Decompose(mat_in: CssMat4) CssDecomposedTransform {
    var out = CssDecomposedTransform{ .valid = false };
    if (!math.isFinite(mat_in.m[15]) or @abs(mat_in.m[15]) < 1e-8) return out;

    var m = mat_in.m;
    const inv_w = 1.0 / m[15];
    for (0..16) |i| m[i] *= inv_w;

    // Perspective vector
    var pmat = m;
    pmat[3] = 0;
    pmat[7] = 0;
    pmat[11] = 0;
    pmat[15] = 1;
    if (@abs(m[3]) > 1e-7 or @abs(m[7]) > 1e-7 or @abs(m[11]) > 1e-7) {
        const rhs = [4]f32{ m[3], m[7], m[11], m[15] };
        const inv_p = mat4Invert(.{ .m = pmat }) orelse return out;
        // Multiply rhs by transpose(inv_p)
        for (0..4) |c| {
            out.perspective[c] = inv_p.m[c * 4 + 0] * rhs[0] +
                inv_p.m[c * 4 + 1] * rhs[1] +
                inv_p.m[c * 4 + 2] * rhs[2] +
                inv_p.m[c * 4 + 3] * rhs[3];
        }
    } else {
        out.perspective = .{ 0, 0, 0, 1 };
    }

    // Translation (column 3)
    out.translate = .{ m[12], m[13], m[14] };

    // Upper-left 3x3 columns
    var c0 = [3]f32{ m[0], m[1], m[2] };
    var c1 = [3]f32{ m[4], m[5], m[6] };
    var c2 = [3]f32{ m[8], m[9], m[10] };

    const sx = vec3Len(c0);
    if (sx < 1e-7) return out;
    c0 = .{ c0[0] / sx, c0[1] / sx, c0[2] / sx };

    var skew_xy = vec3Dot(c0, c1);
    c1 = .{ c1[0] - c0[0] * skew_xy, c1[1] - c0[1] * skew_xy, c1[2] - c0[2] * skew_xy };
    const sy = vec3Len(c1);
    if (sy < 1e-7) return out;
    c1 = .{ c1[0] / sy, c1[1] / sy, c1[2] / sy };
    skew_xy /= sy;

    var skew_xz = vec3Dot(c0, c2);
    c2 = .{ c2[0] - c0[0] * skew_xz, c2[1] - c0[1] * skew_xz, c2[2] - c0[2] * skew_xz };
    var skew_yz = vec3Dot(c1, c2);
    c2 = .{ c2[0] - c1[0] * skew_yz, c2[1] - c1[1] * skew_yz, c2[2] - c1[2] * skew_yz };
    const sz = vec3Len(c2);
    if (sz < 1e-7) return out;
    c2 = .{ c2[0] / sz, c2[1] / sz, c2[2] / sz };
    skew_xz /= sz;
    skew_yz /= sz;

    out.scale = .{ sx, sy, sz };
    out.skew = .{ skew_xy, skew_xz, skew_yz };

    // Handle coordinate reflection (det < 0)
    if (vec3Dot(c0, vec3Cross(c1, c2)) < 0.0) {
        out.scale = .{ -sx, -sy, -sz };
        c0 = .{ -c0[0], -c0[1], -c0[2] };
        c1 = .{ -c1[0], -c1[1], -c1[2] };
        c2 = .{ -c2[0], -c2[1], -c2[2] };
    }

    // Shepperd's method: numerically stable rotation matrix -> unit quaternion
    // R(row, col) = c_col[row]
    const r00 = c0[0];
    const r10 = c0[1];
    const r20 = c0[2];
    const r01 = c1[0];
    const r11 = c1[1];
    const r21 = c1[2];
    const r02 = c2[0];
    const r12 = c2[1];
    const r22 = c2[2];
    const trace = r00 + r11 + r22;
    var qx: f32 = 0;
    var qy: f32 = 0;
    var qz: f32 = 0;
    var qw: f32 = 1;
    if (trace > 0.0) {
        const s = @sqrt(trace + 1.0) * 2.0;
        qw = 0.25 * s;
        qx = (r21 - r12) / s;
        qy = (r02 - r20) / s;
        qz = (r10 - r01) / s;
    } else if (r00 > r11 and r00 > r22) {
        const s = @sqrt(1.0 + r00 - r11 - r22) * 2.0;
        qw = (r21 - r12) / s;
        qx = 0.25 * s;
        qy = (r01 + r10) / s;
        qz = (r02 + r20) / s;
    } else if (r11 > r22) {
        const s = @sqrt(1.0 + r11 - r00 - r22) * 2.0;
        qw = (r02 - r20) / s;
        qx = (r01 + r10) / s;
        qy = 0.25 * s;
        qz = (r12 + r21) / s;
    } else {
        const s = @sqrt(1.0 + r22 - r00 - r11) * 2.0;
        qw = (r10 - r01) / s;
        qx = (r02 + r20) / s;
        qy = (r12 + r21) / s;
        qz = 0.25 * s;
    }
    const qlen = @sqrt(qx * qx + qy * qy + qz * qz + qw * qw);
    if (qlen > 1e-7) {
        out.quat = .{ qx / qlen, qy / qlen, qz / qlen, qw / qlen };
    } else {
        out.quat = .{ 0, 0, 0, 1 };
    }
    out.valid = true;
    return out;
}

pub fn mat4Recompose(d: *const CssDecomposedTransform) CssMat4 {
    var m = mat4Identity();
    // 1. Perspective
    m.m[3] = d.perspective[0];
    m.m[7] = d.perspective[1];
    m.m[11] = d.perspective[2];
    m.m[15] = d.perspective[3];

    // 2. Translation
    m = mat4Mul(m, mat4Translate(d.translate[0], d.translate[1], d.translate[2]));

    // 3. Rotation from unit quaternion
    const x = d.quat[0];
    const y = d.quat[1];
    const z = d.quat[2];
    const w = d.quat[3];
    const rot = CssMat4{ .m = .{
        1 - 2 * (y * y + z * z), 2 * (x * y + z * w),     2 * (x * z - y * w),     0,
        2 * (x * y - z * w),     1 - 2 * (x * x + z * z), 2 * (y * z + x * w),     0,
        2 * (x * z + y * w),     2 * (y * z - x * w),     1 - 2 * (x * x + y * y), 0,
        0,                       0,                       0,                       1,
    } };
    m = mat4Mul(m, rot);

    // 4. Skew (yz, xz, xy in reverse decomposition order)
    if (@abs(d.skew[2]) > 1e-7) {
        var sk = mat4Identity();
        sk.m[9] = d.skew[2];
        m = mat4Mul(m, sk);
    }
    if (@abs(d.skew[1]) > 1e-7) {
        var sk = mat4Identity();
        sk.m[8] = d.skew[1];
        m = mat4Mul(m, sk);
    }
    if (@abs(d.skew[0]) > 1e-7) {
        var sk = mat4Identity();
        sk.m[4] = d.skew[0];
        m = mat4Mul(m, sk);
    }

    // 5. Scale
    return mat4Mul(m, mat4Scale(d.scale[0], d.scale[1], d.scale[2]));
}

fn quatSlerp(qa: [4]f32, qb_in: [4]f32, t: f32) [4]f32 {
    var qb = qb_in;
    var dot = qa[0] * qb[0] + qa[1] * qb[1] + qa[2] * qb[2] + qa[3] * qb[3];
    if (dot < 0.0) {
        dot = -dot;
        qb = .{ -qb[0], -qb[1], -qb[2], -qb[3] };
    }
    if (dot > 0.9995) {
        var r = [4]f32{
            lerpf(qa[0], qb[0], t),
            lerpf(qa[1], qb[1], t),
            lerpf(qa[2], qb[2], t),
            lerpf(qa[3], qb[3], t),
        };
        const l = @sqrt(r[0] * r[0] + r[1] * r[1] + r[2] * r[2] + r[3] * r[3]);
        if (l > 1e-7) {
            r[0] /= l;
            r[1] /= l;
            r[2] /= l;
            r[3] /= l;
        }
        return r;
    }
    const theta = math.acos(@min(1.0, @max(-1.0, dot)));
    const sin_t = @sin(theta);
    const w0 = @sin((1.0 - t) * theta) / sin_t;
    const w1 = @sin(t * theta) / sin_t;
    return .{
        qa[0] * w0 + qb[0] * w1,
        qa[1] * w0 + qb[1] * w1,
        qa[2] * w0 + qb[2] * w1,
        qa[3] * w0 + qb[3] * w1,
    };
}

pub fn mat4Lerp(a: CssMat4, b: CssMat4, t_in: f32) CssMat4 {
    const t = clamp01(t_in);
    if (t <= 0.0) return a;
    if (t >= 1.0) return b;
    const da = mat4Decompose(a);
    const db = mat4Decompose(b);
    if (!da.valid or !db.valid) {
        return if (t < 0.5) a else b;
    }
    var dm = CssDecomposedTransform{ .valid = true };
    for (0..3) |i| {
        dm.translate[i] = lerpf(da.translate[i], db.translate[i], t);
        dm.scale[i] = lerpf(da.scale[i], db.scale[i], t);
        dm.skew[i] = lerpf(da.skew[i], db.skew[i], t);
    }
    for (0..4) |i| {
        dm.perspective[i] = lerpf(da.perspective[i], db.perspective[i], t);
    }
    dm.quat = quatSlerp(da.quat, db.quat, t);
    return mat4Recompose(&dm);
}

// =========================================================================
// 6. Style Default, Cascade Merge, Inheritance & Style Interpolation
// =========================================================================
pub fn styleDefault() CssStyle {
    var s = std.mem.zeroes(CssStyle);
    s.display = @intFromEnum(Display.block);
    s.position = @intFromEnum(Position.static);
    s.box_sizing = @intFromEnum(BoxSizing.border_box);
    s.overflow_x = @intFromEnum(Overflow.visible);
    s.overflow_y = @intFromEnum(Overflow.visible);
    s.visibility = @intFromEnum(Visibility.visible);
    s.min_width = .{ .unit = @intFromEnum(Unit.px), .value = 0.0 };
    s.min_height = .{ .unit = @intFromEnum(Unit.px), .value = 0.0 };
    s.max_width = .{ .unit = @intFromEnum(Unit.none) };
    s.max_height = .{ .unit = @intFromEnum(Unit.none) };
    for (0..4) |i| {
        s.margin[i] = .{ .unit = @intFromEnum(Unit.px), .value = 0.0 };
        s.padding[i] = .{ .unit = @intFromEnum(Unit.px), .value = 0.0 };
        s.border_radius[i] = .{ .unit = @intFromEnum(Unit.px), .value = 0.0 };
    }
    for (0..MAX_TEMPLATE_TRACKS) |i| {
        s.grid_cols.tracks[i].kind = @intFromEnum(TrackKind.auto);
        s.grid_rows.tracks[i].kind = @intFromEnum(TrackKind.auto);
    }
    s.grid_cols.repeat_track.kind = @intFromEnum(TrackKind.auto);
    s.grid_rows.repeat_track.kind = @intFromEnum(TrackKind.auto);
    s.grid_auto_cols.kind = @intFromEnum(TrackKind.auto);
    s.grid_auto_rows.kind = @intFromEnum(TrackKind.auto);
    s.row_gap = .{ .unit = @intFromEnum(Unit.px), .value = 0.0 };
    s.col_gap = .{ .unit = @intFromEnum(Unit.px), .value = 0.0 };
    s.justify_items = @intFromEnum(Align.stretch);
    s.align_items = @intFromEnum(Align.stretch);
    s.justify_content = @intFromEnum(Align.start);
    s.align_content = @intFromEnum(Align.start);
    s.justify_self = @intFromEnum(Align.auto);
    s.align_self = @intFromEnum(Align.auto);
    s.bg_color = colorTransparent();
    s.bg_gradient.angle_deg = 180.0;
    s.bg_gradient.center_x = 0.5;
    s.bg_gradient.center_y = 0.5;
    s.bg_gradient.interp_space = @intFromEnum(ColorSpace.oklab);
    for (0..MAX_GRADIENT_STOPS) |i| {
        s.bg_gradient.stops[i].color.space = @intFromEnum(ColorSpace.transparent);
        s.bg_gradient.stops[i].position = -1.0;
    }
    s.bg_image.origin = 1;
    s.bg_image.pos_x = .{ .unit = @intFromEnum(Unit.percent), .value = 50.0 };
    s.bg_image.pos_y = .{ .unit = @intFromEnum(Unit.percent), .value = 50.0 };
    s.object_pos_x = .{ .unit = @intFromEnum(Unit.percent), .value = 50.0 };
    s.object_pos_y = .{ .unit = @intFromEnum(Unit.percent), .value = 50.0 };
    for (0..4) |i| s.border_color[i].space = @intFromEnum(ColorSpace.transparent);
    s.corner_squircle = 2.0;
    s.outline.color.space = @intFromEnum(ColorSpace.transparent);
    for (0..MAX_SHADOWS) |i| s.shadows[i].color.space = @intFromEnum(ColorSpace.transparent);
    s.opacity = 1.0;
    s.filter.brightness = 1.0;
    s.filter.contrast = 1.0;
    s.filter.saturate = 1.0;
    s.filter.drop_shadow_color.space = @intFromEnum(ColorSpace.transparent);
    s.backdrop_filter.saturate = 1.0;
    s.backdrop_filter.brightness = 1.0;
    for (0..MAX_TRANSFORM_OPS) |i| {
        s.transform.ops[i].x = .{ .unit = @intFromEnum(Unit.px), .value = 0.0 };
        s.transform.ops[i].y = .{ .unit = @intFromEnum(Unit.px), .value = 0.0 };
    }
    s.transform.origin_x = .{ .unit = @intFromEnum(Unit.percent), .value = 50.0 };
    s.transform.origin_y = .{ .unit = @intFromEnum(Unit.percent), .value = 50.0 };
    s.transform.perspective_ox = .{ .unit = @intFromEnum(Unit.percent), .value = 50.0 };
    s.transform.perspective_oy = .{ .unit = @intFromEnum(Unit.percent), .value = 50.0 };
    s.transform.raw_matrix = .{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 };
    s.typo.color = colorHex(0x0F172A, 1.0);
    s.typo.color.flags = 0; // Unspecified default: inherits unless explicitly assigned or masked
    s.typo.font_size = .{ .unit = @intFromEnum(Unit.px), .value = 14.0 };
    s.typo.font_weight = 400.0;
    s.typo.line_height = 1.45;
    s.typo.text_decoration_color.space = @intFromEnum(ColorSpace.transparent);
    s.typo.text_decoration_thickness = 1.25;
    s.typo.optimal_wrapping = true;
    s.typo.text_shadow.color.space = @intFromEnum(ColorSpace.transparent);
    for (0..MAX_TRANSITIONS) |i| {
        s.transitions[i].duration = 0.25;
        s.transitions[i].timing = .{ .kind = @intFromEnum(TimingKind.ease_default), .p0 = 0.25, .p1 = 0.1, .p2 = 0.25, .p3 = 1.0 };
    }
    s.animation.iteration_count = 1.0;
    s.animation.timing = .{ .kind = @intFromEnum(TimingKind.ease_default), .p0 = 0.25, .p1 = 0.1, .p2 = 0.25, .p3 = 1.0 };
    return s;
}

pub fn styleMergeSubMask(dst: *CssStyle, ov: *const CssStyle, sm: u128) void {
    if (sm == 0 and ov.inherit_mask == 0) return;

    if ((sm & subBit(.display)) != 0) { dst.display = ov.display; dst.explicit_mask |= propBit(.display); }
    if ((sm & subBit(.position)) != 0) { dst.position = ov.position; dst.explicit_mask |= propBit(.position); }
    if ((sm & subBit(.box_sizing)) != 0) { dst.box_sizing = ov.box_sizing; dst.explicit_mask |= propBit(.box_sizing); }
    if ((sm & subBit(.width)) != 0) { dst.width = ov.width; dst.explicit_mask |= propBit(.width); }
    if ((sm & subBit(.height)) != 0) { dst.height = ov.height; dst.explicit_mask |= propBit(.height); }
    if ((sm & subBit(.min_width)) != 0) { dst.min_width = ov.min_width; dst.explicit_mask |= propBit(.min_size); }
    if ((sm & subBit(.min_height)) != 0) { dst.min_height = ov.min_height; dst.explicit_mask |= propBit(.min_size); }
    if ((sm & subBit(.max_width)) != 0) { dst.max_width = ov.max_width; dst.explicit_mask |= propBit(.max_size); }
    if ((sm & subBit(.max_height)) != 0) { dst.max_height = ov.max_height; dst.explicit_mask |= propBit(.max_size); }
    if ((sm & subBit(.aspect_ratio)) != 0) { dst.aspect_ratio = ov.aspect_ratio; dst.explicit_mask |= propBit(.aspect_ratio); }
    if ((sm & subBit(.margin_top)) != 0) { dst.margin[0] = ov.margin[0]; dst.explicit_mask |= propBit(.margin); }
    if ((sm & subBit(.margin_right)) != 0) { dst.margin[1] = ov.margin[1]; dst.explicit_mask |= propBit(.margin); }
    if ((sm & subBit(.margin_bottom)) != 0) { dst.margin[2] = ov.margin[2]; dst.explicit_mask |= propBit(.margin); }
    if ((sm & subBit(.margin_left)) != 0) { dst.margin[3] = ov.margin[3]; dst.explicit_mask |= propBit(.margin); }
    if ((sm & subBit(.padding_top)) != 0) { dst.padding[0] = ov.padding[0]; dst.explicit_mask |= propBit(.padding); }
    if ((sm & subBit(.padding_right)) != 0) { dst.padding[1] = ov.padding[1]; dst.explicit_mask |= propBit(.padding); }
    if ((sm & subBit(.padding_bottom)) != 0) { dst.padding[2] = ov.padding[2]; dst.explicit_mask |= propBit(.padding); }
    if ((sm & subBit(.padding_left)) != 0) { dst.padding[3] = ov.padding[3]; dst.explicit_mask |= propBit(.padding); }
    if ((sm & subBit(.inset_top)) != 0) { dst.inset[0] = ov.inset[0]; dst.explicit_mask |= propBit(.inset); }
    if ((sm & subBit(.inset_right)) != 0) { dst.inset[1] = ov.inset[1]; dst.explicit_mask |= propBit(.inset); }
    if ((sm & subBit(.inset_bottom)) != 0) { dst.inset[2] = ov.inset[2]; dst.explicit_mask |= propBit(.inset); }
    if ((sm & subBit(.inset_left)) != 0) { dst.inset[3] = ov.inset[3]; dst.explicit_mask |= propBit(.inset); }
    if ((sm & subBit(.z_index)) != 0) {
        dst.z_index = ov.z_index;
        dst.has_z_index = ov.has_z_index;
        dst.explicit_mask |= propBit(.z_index);
    }
    if ((sm & subBit(.overflow_x)) != 0) { dst.overflow_x = ov.overflow_x; dst.explicit_mask |= propBit(.overflow); }
    if ((sm & subBit(.overflow_y)) != 0) { dst.overflow_y = ov.overflow_y; dst.explicit_mask |= propBit(.overflow); }
    if ((sm & subBit(.visibility)) != 0) { dst.visibility = ov.visibility; dst.explicit_mask |= propBit(.visibility); }
    if ((sm & subBit(.pointer_events)) != 0) { dst.pointer_events = ov.pointer_events; dst.explicit_mask |= propBit(.pointer_events); }
    if ((sm & subBit(.cursor)) != 0) { dst.cursor = ov.cursor; dst.explicit_mask |= propBit(.cursor); }
    if ((sm & subBit(.isolation)) != 0) { dst.isolation = ov.isolation; dst.explicit_mask |= propBit(.isolation); }
    if ((sm & subBit(.grid_template_cols)) != 0) { dst.grid_cols = ov.grid_cols; dst.explicit_mask |= propBit(.grid_template_cols); }
    if ((sm & subBit(.grid_template_rows)) != 0) { dst.grid_rows = ov.grid_rows; dst.explicit_mask |= propBit(.grid_template_rows); }
    if ((sm & subBit(.grid_auto_cols)) != 0) { dst.grid_auto_cols = ov.grid_auto_cols; dst.explicit_mask |= propBit(.grid_auto_tracks); }
    if ((sm & subBit(.grid_auto_rows)) != 0) { dst.grid_auto_rows = ov.grid_auto_rows; dst.explicit_mask |= propBit(.grid_auto_tracks); }
    if ((sm & subBit(.grid_auto_flow)) != 0) { dst.grid_auto_flow = ov.grid_auto_flow; dst.explicit_mask |= propBit(.grid_auto_flow); }
    if ((sm & subBit(.row_gap)) != 0) { dst.row_gap = ov.row_gap; dst.explicit_mask |= propBit(.gap); }
    if ((sm & subBit(.col_gap)) != 0) { dst.col_gap = ov.col_gap; dst.explicit_mask |= propBit(.gap); }
    if ((sm & subBit(.grid_col_place)) != 0) {
        dst.grid_place.col_start = ov.grid_place.col_start;
        dst.grid_place.col_end = ov.grid_place.col_end;
        dst.grid_place.col_span = ov.grid_place.col_span;
        dst.explicit_mask |= propBit(.grid_placement);
    }
    if ((sm & subBit(.grid_row_place)) != 0) {
        dst.grid_place.row_start = ov.grid_place.row_start;
        dst.grid_place.row_end = ov.grid_place.row_end;
        dst.grid_place.row_span = ov.grid_place.row_span;
        dst.explicit_mask |= propBit(.grid_placement);
    }
    if ((sm & subBit(.grid_area)) != 0) {
        dst.grid_place.area_hash = ov.grid_place.area_hash;
        dst.explicit_mask |= propBit(.grid_placement);
    }
    if ((sm & subBit(.justify_items)) != 0) { dst.justify_items = ov.justify_items; dst.explicit_mask |= propBit(.align_container); }
    if ((sm & subBit(.align_items)) != 0) { dst.align_items = ov.align_items; dst.explicit_mask |= propBit(.align_container); }
    if ((sm & subBit(.justify_content)) != 0) { dst.justify_content = ov.justify_content; dst.explicit_mask |= propBit(.align_container); }
    if ((sm & subBit(.align_content)) != 0) { dst.align_content = ov.align_content; dst.explicit_mask |= propBit(.align_container); }
    if ((sm & subBit(.justify_self)) != 0) { dst.justify_self = ov.justify_self; dst.explicit_mask |= propBit(.align_self); }
    if ((sm & subBit(.align_self)) != 0) { dst.align_self = ov.align_self; dst.explicit_mask |= propBit(.align_self); }
    if ((sm & subBit(.order)) != 0) { dst.order = ov.order; dst.explicit_mask |= propBit(.order); }
    if ((sm & subBit(.bg_color)) != 0) { dst.bg_color = ov.bg_color; dst.explicit_mask |= propBit(.bg_color); }
    if ((sm & subBit(.bg_gradient)) != 0) { dst.bg_gradient = ov.bg_gradient; dst.explicit_mask |= propBit(.bg_gradient); }
    if ((sm & subBit(.bg_image)) != 0) { dst.bg_image = ov.bg_image; dst.explicit_mask |= propBit(.bg_image); }
    if ((sm & subBit(.content_image)) != 0) {
        dst.content_image_id = ov.content_image_id;
        dst.content_image_w = ov.content_image_w;
        dst.content_image_h = ov.content_image_h;
        dst.explicit_mask |= propBit(.content_image);
    }
    if ((sm & subBit(.object_fit)) != 0) {
        dst.object_fit = ov.object_fit;
        dst.object_pos_x = ov.object_pos_x;
        dst.object_pos_y = ov.object_pos_y;
        dst.explicit_mask |= propBit(.object_fit);
    }
    if ((sm & subBit(.image_rendering)) != 0) { dst.image_rendering = ov.image_rendering; dst.explicit_mask |= propBit(.image_rendering); }
    if ((sm & subBit(.border_w0)) != 0) { dst.border_width[0] = ov.border_width[0]; dst.explicit_mask |= propBit(.border_width); }
    if ((sm & subBit(.border_w1)) != 0) { dst.border_width[1] = ov.border_width[1]; dst.explicit_mask |= propBit(.border_width); }
    if ((sm & subBit(.border_w2)) != 0) { dst.border_width[2] = ov.border_width[2]; dst.explicit_mask |= propBit(.border_width); }
    if ((sm & subBit(.border_w3)) != 0) { dst.border_width[3] = ov.border_width[3]; dst.explicit_mask |= propBit(.border_width); }
    if ((sm & subBit(.border_c0)) != 0) { dst.border_color[0] = ov.border_color[0]; dst.explicit_mask |= propBit(.border_color); }
    if ((sm & subBit(.border_c1)) != 0) { dst.border_color[1] = ov.border_color[1]; dst.explicit_mask |= propBit(.border_color); }
    if ((sm & subBit(.border_c2)) != 0) { dst.border_color[2] = ov.border_color[2]; dst.explicit_mask |= propBit(.border_color); }
    if ((sm & subBit(.border_c3)) != 0) { dst.border_color[3] = ov.border_color[3]; dst.explicit_mask |= propBit(.border_color); }
    if ((sm & subBit(.border_s0)) != 0) { dst.border_style[0] = ov.border_style[0]; dst.explicit_mask |= propBit(.border_style); }
    if ((sm & subBit(.border_s1)) != 0) { dst.border_style[1] = ov.border_style[1]; dst.explicit_mask |= propBit(.border_style); }
    if ((sm & subBit(.border_s2)) != 0) { dst.border_style[2] = ov.border_style[2]; dst.explicit_mask |= propBit(.border_style); }
    if ((sm & subBit(.border_s3)) != 0) { dst.border_style[3] = ov.border_style[3]; dst.explicit_mask |= propBit(.border_style); }
    if ((sm & subBit(.border_r0)) != 0) { dst.border_radius[0] = ov.border_radius[0]; dst.explicit_mask |= propBit(.border_radius); }
    if ((sm & subBit(.border_r1)) != 0) { dst.border_radius[1] = ov.border_radius[1]; dst.explicit_mask |= propBit(.border_radius); }
    if ((sm & subBit(.border_r2)) != 0) { dst.border_radius[2] = ov.border_radius[2]; dst.explicit_mask |= propBit(.border_radius); }
    if ((sm & subBit(.border_r3)) != 0) { dst.border_radius[3] = ov.border_radius[3]; dst.explicit_mask |= propBit(.border_radius); }
    if ((sm & subBit(.corner_squircle)) != 0) { dst.corner_squircle = ov.corner_squircle; dst.explicit_mask |= propBit(.corner_squircle); }
    if ((sm & subBit(.outline_main)) != 0) {
        dst.outline.width = ov.outline.width;
        dst.outline.style = ov.outline.style;
        dst.outline.color = ov.outline.color;
        dst.explicit_mask |= propBit(.outline);
    }
    if ((sm & subBit(.outline_offset)) != 0) {
        dst.outline.offset = ov.outline.offset;
        dst.explicit_mask |= propBit(.outline);
    }
    if ((sm & subBit(.box_shadow)) != 0) {
        dst.shadows = ov.shadows;
        dst.shadow_count = ov.shadow_count;
        dst.explicit_mask |= propBit(.box_shadow);
    }
    if ((sm & subBit(.opacity)) != 0) { dst.opacity = ov.opacity; dst.explicit_mask |= propBit(.opacity); }
    if ((sm & subBit(.blend_mode)) != 0) { dst.blend_mode = ov.blend_mode; dst.explicit_mask |= propBit(.blend_mode); }
    if ((sm & subBit(.filter)) != 0) { dst.filter = ov.filter; dst.explicit_mask |= propBit(.filter); }
    if ((sm & subBit(.backdrop_filter)) != 0) { dst.backdrop_filter = ov.backdrop_filter; dst.explicit_mask |= propBit(.backdrop_filter); }
    if ((sm & subBit(.clip_path)) != 0) { dst.clip_path = ov.clip_path; dst.explicit_mask |= propBit(.clip_path); }
    if ((sm & subBit(.transform)) != 0) {
        dst.transform.ops = ov.transform.ops;
        dst.transform.op_count = ov.transform.op_count;
        dst.transform.has_raw_matrix = ov.transform.has_raw_matrix;
        dst.transform.raw_matrix = ov.transform.raw_matrix;
        dst.explicit_mask |= propBit(.transform);
    }
    if ((sm & subBit(.transform_origin)) != 0) {
        dst.transform.origin_x = ov.transform.origin_x;
        dst.transform.origin_y = ov.transform.origin_y;
        dst.transform.origin_z = ov.transform.origin_z;
        dst.explicit_mask |= propBit(.transform_origin);
    }
    if ((sm & subBit(.perspective)) != 0) {
        dst.transform.perspective = ov.transform.perspective;
        dst.transform.perspective_ox = ov.transform.perspective_ox;
        dst.transform.perspective_oy = ov.transform.perspective_oy;
        dst.transform.preserve_3d = ov.transform.preserve_3d;
        dst.transform.backface_hidden = ov.transform.backface_hidden;
        dst.explicit_mask |= propBit(.perspective);
    }
    if ((sm & subBit(.color)) != 0) { dst.typo.color = ov.typo.color; dst.explicit_mask |= propBit(.color); }
    if ((sm & subBit(.font_family)) != 0) {
        dst.typo.font_generic = ov.typo.font_generic;
        dst.typo.font_family = ov.typo.font_family;
        dst.explicit_mask |= propBit(.font_family);
    }
    if ((sm & subBit(.font_size)) != 0) { dst.typo.font_size = ov.typo.font_size; dst.explicit_mask |= propBit(.font_size); }
    if ((sm & subBit(.font_weight)) != 0) { dst.typo.font_weight = ov.typo.font_weight; dst.explicit_mask |= propBit(.font_weight); }
    if ((sm & subBit(.font_style)) != 0) { dst.typo.font_style = ov.typo.font_style; dst.explicit_mask |= propBit(.font_style); }
    if ((sm & subBit(.line_height)) != 0) {
        dst.typo.line_height = ov.typo.line_height;
        dst.typo.line_height_px = ov.typo.line_height_px;
        dst.explicit_mask |= propBit(.line_height);
    }
    if ((sm & subBit(.letter_spacing)) != 0) { dst.typo.letter_spacing = ov.typo.letter_spacing; dst.explicit_mask |= propBit(.letter_spacing); }
    if ((sm & subBit(.word_spacing)) != 0) { dst.typo.word_spacing = ov.typo.word_spacing; dst.explicit_mask |= propBit(.word_spacing); }
    if ((sm & subBit(.text_align)) != 0) { dst.typo.text_align = ov.typo.text_align; dst.explicit_mask |= propBit(.text_align); }
    if ((sm & subBit(.vertical_align)) != 0) dst.typo.vertical_align = ov.typo.vertical_align;
    if ((sm & subBit(.text_decoration)) != 0) {
        dst.typo.text_decoration_line = ov.typo.text_decoration_line;
        dst.typo.text_decoration_style = ov.typo.text_decoration_style;
        dst.typo.text_decoration_color = ov.typo.text_decoration_color;
        dst.typo.text_decoration_thickness = ov.typo.text_decoration_thickness;
        dst.explicit_mask |= propBit(.text_decoration);
    }
    if ((sm & subBit(.text_transform)) != 0) { dst.typo.text_transform = ov.typo.text_transform; dst.explicit_mask |= propBit(.text_transform); }
    if ((sm & subBit(.white_space)) != 0) { dst.typo.white_space = ov.typo.white_space; dst.explicit_mask |= propBit(.white_space); }
    if ((sm & subBit(.overflow_wrap)) != 0) { dst.typo.overflow_wrap = ov.typo.overflow_wrap; dst.explicit_mask |= propBit(.white_space); }
    if ((sm & subBit(.text_overflow)) != 0) { dst.typo.text_overflow = ov.typo.text_overflow; dst.explicit_mask |= propBit(.text_overflow); }
    if ((sm & subBit(.line_clamp)) != 0) { dst.typo.line_clamp = ov.typo.line_clamp; dst.explicit_mask |= propBit(.text_overflow); }
    if ((sm & subBit(.text_shadow)) != 0) { dst.typo.text_shadow = ov.typo.text_shadow; dst.explicit_mask |= propBit(.text_shadow); }
    if ((sm & subBit(.direction)) != 0) { dst.typo.direction = ov.typo.direction; dst.explicit_mask |= propBit(.direction); }
    if ((sm & subBit(.tabular_nums)) != 0) dst.typo.tabular_nums = ov.typo.tabular_nums;
    if ((sm & subBit(.optimal_wrapping)) != 0) dst.typo.optimal_wrapping = ov.typo.optimal_wrapping;
    if ((sm & subBit(.transitions)) != 0) {
        dst.transitions = ov.transitions;
        dst.transition_count = ov.transition_count;
        dst.explicit_mask |= propBit(.transitions);
    }
    if ((sm & subBit(.animation)) != 0) { dst.animation = ov.animation; dst.explicit_mask |= propBit(.animation); }
    if ((sm & subBit(.measure_cb)) != 0) {
        dst.measure_fn = ov.measure_fn;
        dst.measure_ctx = ov.measure_ctx;
    }

    dst.inherit_mask = (dst.inherit_mask & ~ov.explicit_mask) | ov.inherit_mask;
}

pub fn styleMerge(dst: *CssStyle, ov: *const CssStyle) void {
    const m = ov.explicit_mask;
    if (m == 0 and ov.inherit_mask == 0) return;
    const sm = explicitMaskToSubMask(m);
    styleMergeSubMask(dst, ov, sm);
    if (ov.typo.tabular_nums) dst.typo.tabular_nums = true;
    if (ov.typo.vertical_align != 0) dst.typo.vertical_align = ov.typo.vertical_align;
    if (!ov.typo.optimal_wrapping) dst.typo.optimal_wrapping = false;
    dst.explicit_mask |= m;
    dst.inherit_mask = (dst.inherit_mask & ~m) | ov.inherit_mask;
}

pub fn styleInherit(child: *CssStyle, parent: *const CssStyle) void {
    const em = child.explicit_mask;
    const im = child.inherit_mask;
    if ((im & propBit(.color)) != 0 or ((em & propBit(.color)) == 0 and (child.typo.color.flags & 1) == 0)) {
        child.typo.color = parent.typo.color;
    }
    if ((im & propBit(.font_family)) != 0 or ((em & propBit(.font_family)) == 0 and child.typo.font_generic == 0 and child.typo.font_family[0] == 0)) {
        child.typo.font_generic = parent.typo.font_generic;
        child.typo.font_family = parent.typo.font_family;
    }
    if ((im & propBit(.font_size)) != 0 or ((em & propBit(.font_size)) == 0 and child.typo.font_size.unit == @intFromEnum(Unit.px) and child.typo.font_size.value == 14.0)) {
        child.typo.font_size = parent.typo.font_size;
    }
    if ((im & propBit(.font_weight)) != 0 or ((em & propBit(.font_weight)) == 0 and child.typo.font_weight == 400.0)) {
        child.typo.font_weight = parent.typo.font_weight;
    }
    if ((im & propBit(.font_style)) != 0 or ((em & propBit(.font_style)) == 0 and child.typo.font_style == 0)) {
        child.typo.font_style = parent.typo.font_style;
    }
    if ((im & propBit(.line_height)) != 0 or ((em & propBit(.line_height)) == 0 and child.typo.line_height == 1.45 and child.typo.line_height_px == 0.0)) {
        child.typo.line_height = parent.typo.line_height;
        child.typo.line_height_px = parent.typo.line_height_px;
    }
    if ((im & propBit(.letter_spacing)) != 0 or ((em & propBit(.letter_spacing)) == 0 and child.typo.letter_spacing == 0.0)) {
        child.typo.letter_spacing = parent.typo.letter_spacing;
    }
    if ((im & propBit(.word_spacing)) != 0 or ((em & propBit(.word_spacing)) == 0 and child.typo.word_spacing == 0.0)) {
        child.typo.word_spacing = parent.typo.word_spacing;
    }
    if ((im & propBit(.text_align)) != 0 or ((em & propBit(.text_align)) == 0 and child.typo.text_align == 0)) {
        child.typo.text_align = parent.typo.text_align;
    }
    if ((im & propBit(.text_transform)) != 0 or ((em & propBit(.text_transform)) == 0 and child.typo.text_transform == 0)) {
        child.typo.text_transform = parent.typo.text_transform;
    }
    if ((im & propBit(.white_space)) != 0) {
        child.typo.white_space = parent.typo.white_space;
        child.typo.overflow_wrap = parent.typo.overflow_wrap;
    } else if ((em & propBit(.white_space)) == 0) {
        if (child.typo.white_space == 0) child.typo.white_space = parent.typo.white_space;
        if (child.typo.overflow_wrap == 0) child.typo.overflow_wrap = parent.typo.overflow_wrap;
    }
    if ((im & propBit(.text_shadow)) != 0 or ((em & propBit(.text_shadow)) == 0 and (child.typo.text_shadow.color.flags & 1) == 0)) {
        child.typo.text_shadow = parent.typo.text_shadow;
    }
    if ((im & propBit(.direction)) != 0 or ((em & propBit(.direction)) == 0 and child.typo.direction == 0)) {
        child.typo.direction = parent.typo.direction;
    }
    if ((im & propBit(.visibility)) != 0 or ((em & propBit(.visibility)) == 0 and child.visibility == 0)) {
        child.visibility = parent.visibility;
    }
    if ((im & propBit(.pointer_events)) != 0 or ((em & propBit(.pointer_events)) == 0 and child.pointer_events == 0)) {
        child.pointer_events = parent.pointer_events;
    }
    if ((im & propBit(.cursor)) != 0 or ((em & propBit(.cursor)) == 0 and child.cursor == 0)) {
        child.cursor = parent.cursor;
    }

    // Resolve CSS `currentColor` on border/outline/decoration colors
    for (0..4) |i| {
        if (child.border_color[i].space == @intFromEnum(ColorSpace.current)) {
            child.border_color[i] = child.typo.color;
        }
    }
    if (child.outline.color.space == @intFromEnum(ColorSpace.current)) {
        child.outline.color = child.typo.color;
    }
    if (child.typo.text_decoration_color.space == @intFromEnum(ColorSpace.current) or
        child.typo.text_decoration_color.flags == 0)
    {
        child.typo.text_decoration_color = child.typo.color;
    }
}

fn lerpLen(a: CssLength, b: CssLength, t: f32) CssLength {
    if (a.unit == b.unit) {
        return .{
            .unit = a.unit,
            .value = lerpf(a.value, b.value, t),
            .secondary = lerpf(a.secondary, b.secondary, t),
            .tertiary = lerpf(a.tertiary, b.tertiary, t),
        };
    }
    return if (t < 0.5) a else b;
}

pub fn styleLerp(a: *const CssStyle, b: *const CssStyle, t_in: f32, border_box: Rect, env: CssEnv) CssStyle {
    const t = clamp01(t_in);
    if (t <= 0.0) return a.*;
    if (t >= 1.0) return b.*;

    var out = if (t < 0.5) a.* else b.*;
    out.opacity = lerpf(a.opacity, b.opacity, t);
    out.bg_color = colorMix(a.bg_color, b.bg_color, t, @intFromEnum(ColorSpace.oklab), @intFromEnum(HueInterp.shortest));
    out.typo.color = colorMix(a.typo.color, b.typo.color, t, @intFromEnum(ColorSpace.oklab), @intFromEnum(HueInterp.shortest));
    out.typo.font_size = lerpLen(a.typo.font_size, b.typo.font_size, t);
    out.typo.font_weight = lerpf(a.typo.font_weight, b.typo.font_weight, t);
    out.typo.letter_spacing = lerpf(a.typo.letter_spacing, b.typo.letter_spacing, t);
    out.typo.word_spacing = lerpf(a.typo.word_spacing, b.typo.word_spacing, t);
    out.corner_squircle = lerpf(a.corner_squircle, b.corner_squircle, t);

    out.width = lerpLen(a.width, b.width, t);
    out.height = lerpLen(a.height, b.height, t);
    out.row_gap = lerpLen(a.row_gap, b.row_gap, t);
    out.col_gap = lerpLen(a.col_gap, b.col_gap, t);
    for (0..4) |i| {
        out.padding[i] = lerpLen(a.padding[i], b.padding[i], t);
        out.margin[i] = lerpLen(a.margin[i], b.margin[i], t);
        out.inset[i] = lerpLen(a.inset[i], b.inset[i], t);
        out.border_width[i] = lerpf(a.border_width[i], b.border_width[i], t);
        out.border_color[i] = colorMix(a.border_color[i], b.border_color[i], t, @intFromEnum(ColorSpace.oklab), @intFromEnum(HueInterp.shortest));
        out.border_radius[i] = lerpLen(a.border_radius[i], b.border_radius[i], t);
    }

    // Shadows (pad shorter list with transparent zero shadows)
    const sc = @max(a.shadow_count, b.shadow_count);
    out.shadow_count = @min(sc, MAX_SHADOWS);
    for (0..out.shadow_count) |i| {
        const sa = if (i < a.shadow_count) a.shadows[i] else CssBoxShadow{ .color = colorTransparent(), .inset = if (i < b.shadow_count) b.shadows[i].inset else false };
        const sb = if (i < b.shadow_count) b.shadows[i] else CssBoxShadow{ .color = colorTransparent(), .inset = sa.inset };
        out.shadows[i] = .{
            .offset_x = lerpf(sa.offset_x, sb.offset_x, t),
            .offset_y = lerpf(sa.offset_y, sb.offset_y, t),
            .blur_radius = @max(0.0, lerpf(sa.blur_radius, sb.blur_radius, t)),
            .spread_radius = lerpf(sa.spread_radius, sb.spread_radius, t),
            .color = colorMix(sa.color, sb.color, t, @intFromEnum(ColorSpace.oklab), @intFromEnum(HueInterp.shortest)),
            .inset = if (t < 0.5) sa.inset else sb.inset,
        };
    }

    // Filters & Backdrop Filter
    out.filter.blur_px = @max(0.0, lerpf(a.filter.blur_px, b.filter.blur_px, t));
    out.filter.brightness = @max(0.0, lerpf(a.filter.brightness, b.filter.brightness, t));
    out.filter.contrast = @max(0.0, lerpf(a.filter.contrast, b.filter.contrast, t));
    out.filter.saturate = @max(0.0, lerpf(a.filter.saturate, b.filter.saturate, t));
    out.filter.grayscale = clamp01(lerpf(a.filter.grayscale, b.filter.grayscale, t));
    out.filter.sepia = clamp01(lerpf(a.filter.sepia, b.filter.sepia, t));
    out.filter.invert = clamp01(lerpf(a.filter.invert, b.filter.invert, t));
    out.filter.hue_rotate_deg = lerpf(a.filter.hue_rotate_deg, b.filter.hue_rotate_deg, t);

    out.backdrop_filter.blur_px = @max(0.0, lerpf(a.backdrop_filter.blur_px, b.backdrop_filter.blur_px, t));
    out.backdrop_filter.saturate = @max(0.0, lerpf(a.backdrop_filter.saturate, b.backdrop_filter.saturate, t));
    out.backdrop_filter.brightness = @max(0.0, lerpf(a.backdrop_filter.brightness, b.backdrop_filter.brightness, t));

    // Multi-stop gradient interpolation when matching type & stop count
    if (a.bg_gradient.type != 0 and a.bg_gradient.type == b.bg_gradient.type and a.bg_gradient.stop_count == b.bg_gradient.stop_count) {
        out.bg_gradient.angle_deg = lerpf(a.bg_gradient.angle_deg, b.bg_gradient.angle_deg, t);
        out.bg_gradient.center_x = lerpf(a.bg_gradient.center_x, b.bg_gradient.center_x, t);
        out.bg_gradient.center_y = lerpf(a.bg_gradient.center_y, b.bg_gradient.center_y, t);
        const n: usize = @min(a.bg_gradient.stop_count, MAX_GRADIENT_STOPS);
        for (0..n) |i| {
            out.bg_gradient.stops[i].color = colorMix(
                a.bg_gradient.stops[i].color,
                b.bg_gradient.stops[i].color,
                t,
                @intFromEnum(ColorSpace.oklab),
                @intFromEnum(HueInterp.shortest),
            );
            out.bg_gradient.stops[i].position = lerpf(a.bg_gradient.stops[i].position, b.bg_gradient.stops[i].position, t);
        }
    }

    // 2D/3D Transform Interpolation via W3C Matrix Decomposition + Quaternion SLERP
    const has_a = a.transform.op_count > 0 or a.transform.has_raw_matrix;
    const has_b = b.transform.op_count > 0 or b.transform.has_raw_matrix;
    if (has_a or has_b) {
        const box = if (border_box.w > 0.0 and border_box.h > 0.0) border_box else Rect{ .x = 0, .y = 0, .w = 100, .h = 100 };
        const ma = transformToMat4(&a.transform, box, env);
        const mb = transformToMat4(&b.transform, box, env);
        const mm = mat4Lerp(ma, mb, t);
        out.transform.op_count = 0;
        out.transform.has_raw_matrix = true;
        // Convert world-anchored matrix back to origin-relative local matrix for consistent re-application
        const ox = box.x + resolveLength(out.transform.origin_x, box.w, env, box.w * 0.5);
        const oy = box.y + resolveLength(out.transform.origin_y, box.h, env, box.h * 0.5);
        const oz = finiteOr(out.transform.origin_z, 0.0);
        const local_m = mat4Mul(mat4Mul(mat4Translate(-ox, -oy, -oz), mm), mat4Translate(ox, oy, oz));
        out.transform.raw_matrix = local_m.m;
    }

    return out;
}

// =========================================================================
// Unit Tests
// =========================================================================
test "CSS Color parser, OKLCH mix, and WCAG/APCA contrast" {
    const c_hex3 = colorParse("#0af").?;
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), c_hex3.srgb.r, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 170.0 / 255.0), c_hex3.srgb.g, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), c_hex3.srgb.b, 1e-3);

    const c_hex8 = colorParse("#11223380").?;
    try std.testing.expectApproxEqAbs(@as(f32, 128.0 / 255.0), c_hex8.srgb.a, 1e-3);

    const c_oklch = colorParse("oklch(70% 0.15 240deg / 80%)").?;
    try std.testing.expectApproxEqAbs(@as(f32, 0.70), c_oklch.oklch.l, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 0.15), c_oklch.oklch.c, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 240.0), c_oklch.oklch.h, 1e-2);
    try std.testing.expectApproxEqAbs(@as(f32, 0.80), c_oklch.srgb.a, 1e-3);

    const c_hsl = colorParse("hsl(120deg, 100%, 50%)").?;
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), c_hsl.srgb.r, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), c_hsl.srgb.g, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), c_hsl.srgb.b, 1e-3);

    const c_mix = colorMix(colorOklch(0.65, 0.2, 30.0, 1.0), colorOklch(0.65, 0.2, 150.0, 1.0), 0.5, @intFromEnum(ColorSpace.oklch), @intFromEnum(HueInterp.shortest));
    try std.testing.expectApproxEqAbs(@as(f32, 90.0), c_mix.oklch.h, 1.0);
}

test "CSS 3D Transform Decomposition, Quaternion SLERP & Exact 3D Unprojection" {
    const env = envDefault(1280, 800);
    const box = Rect{ .x = 100, .y = 100, .w = 200, .h = 100 };
    var xf = CssTransform{};
    xf.ops[0] = .{ .kind = @intFromEnum(TransformOpKind.perspective), .a = 600.0 };
    xf.ops[1] = .{ .kind = @intFromEnum(TransformOpKind.rotate_y), .a = 35.0 };
    xf.ops[2] = .{ .kind = @intFromEnum(TransformOpKind.rotate_z), .a = 15.0 };
    xf.op_count = 3;

    const m = transformToMat4(&xf, box, env);
    const inv = mat4Invert(m).?;
    const proj = mat4ProjectPoint(m, 140.0, 125.0).?;
    const unproj = mat4UnprojectPoint(inv, proj[0], proj[1]).?;
    try std.testing.expectApproxEqAbs(@as(f32, 140.0), unproj[0], 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 125.0), unproj[1], 1e-3);

    // 180-degree rotation SLERP must maintain unit scale (no linear matrix collapse to 0!)
    const r0 = mat4RotateAxis(0, 0, 1, 0.0);
    const r180 = mat4RotateAxis(0, 0, 1, 180.0);
    const rmid = mat4Lerp(r0, r180, 0.5);
    const pt = mat4ProjectPoint(rmid, 10.0, 0.0).?;
    try std.testing.expectApproxEqAbs(@as(f32, 10.0), @sqrt(pt[0] * pt[0] + pt[1] * pt[1]), 1e-3);
}
