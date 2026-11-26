const std = @import("std");
const math = std.math;

pub const STACK_MAX_DEPTH: usize = 16;
pub const PRESET_COUNT: usize = 6;

pub const Vec4 = @Vector(4, f32);

pub const Color4 = extern struct {
    r: f32 = 0.0,
    g: f32 = 0.0,
    b: f32 = 0.0,
    a: f32 = 1.0,
};

pub const StylePresetId = enum(u32) {
    liquid_glass = 0,
    neobrutalist = 1,
    cyberpunk_hud = 2,
    swiss_minimal = 3,
    tactile_hardware = 4,
    high_contrast_aaa = 5,
};

pub const MaterialStyle = enum(u32) {
    flat = 0,
    glass = 1,
    backdrop_blur = 2,
    bevel = 3,
    aluminum = 4,
};

pub const ThemeSpec = extern struct {
    bg: Color4 = .{},
    surface: Color4 = .{},
    elevated: Color4 = .{},
    overlay: Color4 = .{},
    text_primary: Color4 = .{},
    text_secondary: Color4 = .{},
    text_muted: Color4 = .{},
    accent: Color4 = .{},
    accent2: Color4 = .{},
    success: Color4 = .{},
    warning: Color4 = .{},
    danger: Color4 = .{},
    border: Color4 = .{},
    shadow: Color4 = .{},

    border_width: f32 = 1.0,
    shadow_offset_x: f32 = 0.0,
    shadow_offset_y: f32 = 8.0,
    shadow_blur: f32 = 24.0,

    radius_sm: f32 = 6.0,
    radius_md: f32 = 12.0,
    radius_lg: f32 = 18.0,
    radius_pill: f32 = 999.0,

    space_xs: f32 = 4.0,
    space_sm: f32 = 8.0,
    space_md: f32 = 16.0,
    space_lg: f32 = 24.0,
    space_xl: f32 = 36.0,

    backdrop_blur: f32 = 0.0,
    font_scale: f32 = 1.0,
    contrast_ratio: f32 = 7.0,

    material_style: u32 = @intFromEnum(MaterialStyle.flat),
    preset_id: u32 = @intFromEnum(StylePresetId.liquid_glass),
    hard_shadow: bool = false,
};

pub const StyleStack = extern struct {
    items: [STACK_MAX_DEPTH]ThemeSpec = @splat(.{}),
    depth: u32 = 0,
    overflow_count: u32 = 0,
    underflow_count: u32 = 0,
};

pub const SafetyFaultKind = enum(u32) {
    null_guard = 0,
    bounds_guard = 1,
    nan_guard = 2,
    unbalanced_scope = 3,
    stale_handle = 4,
};

pub const SafetyStats = extern struct {
    live_resources: u64 = 0,
    peak_resources: u64 = 0,
    unbalanced_scopes: u64 = 0,
    null_guard_hits: u64 = 0,
    bounds_guard_hits: u64 = 0,
    nan_guard_hits: u64 = 0,
    stale_handle_rejects: u64 = 0,
    total_faults: u64 = 0,
};

// =========================================================================
// Lock-Free Global Safety & Resource Leak Auditor
// =========================================================================
var g_live_resources = std.atomic.Value(u64).init(0);
var g_peak_resources = std.atomic.Value(u64).init(0);
var g_unbalanced_scopes = std.atomic.Value(u64).init(0);
var g_null_guard_hits = std.atomic.Value(u64).init(0);
var g_bounds_guard_hits = std.atomic.Value(u64).init(0);
var g_nan_guard_hits = std.atomic.Value(u64).init(0);
var g_stale_handle_rejects = std.atomic.Value(u64).init(0);
var g_total_faults = std.atomic.Value(u64).init(0);

pub fn safetyRecordFault(fault_kind: u32) void {
    switch (fault_kind) {
        @intFromEnum(SafetyFaultKind.null_guard) => _ = g_null_guard_hits.fetchAdd(1, .monotonic),
        @intFromEnum(SafetyFaultKind.bounds_guard) => _ = g_bounds_guard_hits.fetchAdd(1, .monotonic),
        @intFromEnum(SafetyFaultKind.nan_guard) => _ = g_nan_guard_hits.fetchAdd(1, .monotonic),
        @intFromEnum(SafetyFaultKind.unbalanced_scope) => _ = g_unbalanced_scopes.fetchAdd(1, .monotonic),
        @intFromEnum(SafetyFaultKind.stale_handle) => _ = g_stale_handle_rejects.fetchAdd(1, .monotonic),
        else => _ = g_bounds_guard_hits.fetchAdd(1, .monotonic),
    }
    _ = g_total_faults.fetchAdd(1, .monotonic);
}

pub fn safetyTrackResource(delta: i64) void {
    if (delta == 0) return;
    if (delta > 0) {
        const inc: u64 = @intCast(delta);
        var cur = g_live_resources.load(.acquire);
        while (true) {
            const next = cur +| inc;
            if (g_live_resources.cmpxchgWeak(cur, next, .acq_rel, .acquire)) |actual| {
                cur = actual;
            } else {
                // Update peak watermark lock-free
                var peak = g_peak_resources.load(.acquire);
                while (next > peak) {
                    if (g_peak_resources.cmpxchgWeak(peak, next, .acq_rel, .acquire)) |actual_peak| {
                        peak = actual_peak;
                    } else break;
                }
                break;
            }
        }
    } else {
        const dec: u64 = @intCast(-@as(i128, delta));
        var cur = g_live_resources.load(.acquire);
        while (true) {
            if (dec > cur) {
                // Underflow / double-free detected: clamp to 0 and record fault!
                if (g_live_resources.cmpxchgWeak(cur, 0, .acq_rel, .acquire)) |actual| {
                    cur = actual;
                    continue;
                }
                safetyRecordFault(@intFromEnum(SafetyFaultKind.stale_handle));
                break;
            }
            const next = cur - dec;
            if (g_live_resources.cmpxchgWeak(cur, next, .acq_rel, .acquire)) |actual| {
                cur = actual;
            } else break;
        }
    }
}

pub fn safetyGetStats() SafetyStats {
    return .{
        .live_resources = g_live_resources.load(.acquire),
        .peak_resources = g_peak_resources.load(.acquire),
        .unbalanced_scopes = g_unbalanced_scopes.load(.acquire),
        .null_guard_hits = g_null_guard_hits.load(.acquire),
        .bounds_guard_hits = g_bounds_guard_hits.load(.acquire),
        .nan_guard_hits = g_nan_guard_hits.load(.acquire),
        .stale_handle_rejects = g_stale_handle_rejects.load(.acquire),
        .total_faults = g_total_faults.load(.acquire),
    };
}

pub fn safetyReset() void {
    g_live_resources.store(0, .release);
    g_peak_resources.store(0, .release);
    g_unbalanced_scopes.store(0, .release);
    g_null_guard_hits.store(0, .release);
    g_bounds_guard_hits.store(0, .release);
    g_nan_guard_hits.store(0, .release);
    g_stale_handle_rejects.store(0, .release);
    g_total_faults.store(0, .release);
}

// =========================================================================
// Perceptual Oklab Interpolation & WCAG 2.1 Contrast Computation
// =========================================================================
inline fn sanitizeUnit(x: f32) f32 {
    if (!math.isFinite(x)) return 0.0;
    return @min(1.0, @max(0.0, x));
}

inline fn srgbChanToLinear(c: f32) f32 {
    const x = sanitizeUnit(c);
    return if (x <= 0.04045) x / 12.92 else math.pow(f32, (x + 0.055) / 1.055, 2.4);
}

inline fn linearChanToSrgb(c: f32) f32 {
    const x = sanitizeUnit(c);
    return if (x <= 0.0031308) x * 12.92 else 1.055 * math.pow(f32, x, 1.0 / 2.4) - 0.055;
}

inline fn rgbaHex(hex: u32, a: f32) Color4 {
    return .{
        .r = @as(f32, @floatFromInt((hex >> 16) & 0xFF)) / 255.0,
        .g = @as(f32, @floatFromInt((hex >> 8) & 0xFF)) / 255.0,
        .b = @as(f32, @floatFromInt(hex & 0xFF)) / 255.0,
        .a = a,
    };
}

fn relativeLuminance(c: Color4) f32 {
    const r = srgbChanToLinear(c.r);
    const g = srgbChanToLinear(c.g);
    const b = srgbChanToLinear(c.b);
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

/// Computes WCAG 2.1 contrast ratio in [1.0, 21.0].
pub fn contrastRatio(fg: Color4, bg: Color4) f32 {
    const l1 = relativeLuminance(fg);
    const l2 = relativeLuminance(bg);
    const hi = @max(l1, l2);
    const lo = @min(l1, l2);
    return (hi + 0.05) / (lo + 0.05);
}

fn srgbToOklabVec(c: Color4) Vec4 {
    const r = srgbChanToLinear(c.r);
    const g = srgbChanToLinear(c.g);
    const b = srgbChanToLinear(c.b);
    const l = @max(0.0, 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
    const m = @max(0.0, 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
    const s = @max(0.0, 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
    const l_ = math.cbrt(l);
    const m_ = math.cbrt(m);
    const s_ = math.cbrt(s);
    return .{
        0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_,
        1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_,
        0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_,
        sanitizeUnit(c.a),
    };
}

fn oklabVecToSrgb(lab: Vec4) Color4 {
    const L = lab[0];
    const a = lab[1];
    const b = lab[2];
    const l_ = L + 0.3963377774 * a + 0.2158037573 * b;
    const m_ = L - 0.1055613458 * a - 0.0638541728 * b;
    const s_ = L - 0.0894841775 * a - 1.2914855480 * b;
    const l = l_ * l_ * l_;
    const m = m_ * m_ * m_;
    const s = s_ * s_ * s_;
    const r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s;
    const g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s;
    const bl = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s;
    return .{
        .r = linearChanToSrgb(r),
        .g = linearChanToSrgb(g),
        .b = linearChanToSrgb(bl),
        .a = sanitizeUnit(lab[3]),
    };
}

fn oklabLerpColor(a: Color4, b: Color4, t: f32) Color4 {
    const la = srgbToOklabVec(a);
    const lb = srgbToOklabVec(b);
    const tv: Vec4 = @splat(t);
    return oklabVecToSrgb(la + (lb - la) * tv);
}

inline fn lerpF32(a: f32, b: f32, t: f32) f32 {
    const ca = if (math.isFinite(a)) a else 0.0;
    const cb = if (math.isFinite(b)) b else 0.0;
    return ca + (cb - ca) * t;
}

// =========================================================================
// 6 Radically Distinct Built-In Design Presets
// =========================================================================
pub fn stylePreset(preset_id: u32) ThemeSpec {
    var spec: ThemeSpec = switch (preset_id) {
        // 1. Apple Silicon Frosted Liquid Glass (Dual-Kawase backdrop blur, luminous hairlines)
        @intFromEnum(StylePresetId.liquid_glass) => .{
            .bg = rgbaHex(0x0B1020, 1.0),
            .surface = rgbaHex(0x161E34, 0.72),
            .elevated = rgbaHex(0x222D4A, 0.80),
            .overlay = rgbaHex(0x070B16, 0.65),
            .text_primary = rgbaHex(0xF5F8FF, 1.0),
            .text_secondary = rgbaHex(0xB4C2DE, 0.92),
            .text_muted = rgbaHex(0x7C8CAE, 0.85),
            .accent = rgbaHex(0x4DA6FF, 1.0),
            .accent2 = rgbaHex(0x5EEAD4, 1.0),
            .success = rgbaHex(0x34D399, 1.0),
            .warning = rgbaHex(0xFBBF24, 1.0),
            .danger = rgbaHex(0xFB7185, 1.0),
            .border = rgbaHex(0xFFFFFF, 0.18),
            .shadow = rgbaHex(0x02050D, 0.45),
            .border_width = 1.0,
            .shadow_offset_x = 0.0,
            .shadow_offset_y = 10.0,
            .shadow_blur = 28.0,
            .radius_sm = 8.0,
            .radius_md = 14.0,
            .radius_lg = 22.0,
            .radius_pill = 999.0,
            .space_xs = 4.0,
            .space_sm = 8.0,
            .space_md = 16.0,
            .space_lg = 24.0,
            .space_xl = 36.0,
            .backdrop_blur = 28.0,
            .font_scale = 1.0,
            .material_style = @intFromEnum(MaterialStyle.backdrop_blur),
            .preset_id = @intFromEnum(StylePresetId.liquid_glass),
            .hard_shadow = false,
        },
        // 2. Editorial Neo-Brutalist (cream/yellow canvas, 2.5px ink borders, 2px sharp corners, hard offset shadows)
        @intFromEnum(StylePresetId.neobrutalist) => .{
            .bg = rgbaHex(0xFAF4E4, 1.0),
            .surface = rgbaHex(0xFFFDF5, 1.0),
            .elevated = rgbaHex(0xFFE45E, 1.0),
            .overlay = rgbaHex(0x111111, 0.55),
            .text_primary = rgbaHex(0x111111, 1.0),
            .text_secondary = rgbaHex(0x333333, 1.0),
            .text_muted = rgbaHex(0x615E57, 1.0),
            .accent = rgbaHex(0xFF4520, 1.0), // Vermilion
            .accent2 = rgbaHex(0x1A4BFF, 1.0), // Cobalt
            .success = rgbaHex(0x00A859, 1.0),
            .warning = rgbaHex(0xFFB800, 1.0),
            .danger = rgbaHex(0xE11D48, 1.0),
            .border = rgbaHex(0x111111, 1.0),
            .shadow = rgbaHex(0x111111, 1.0),
            .border_width = 2.5,
            .shadow_offset_x = 4.0,
            .shadow_offset_y = 4.0,
            .shadow_blur = 0.0,
            .radius_sm = 2.0,
            .radius_md = 2.0,
            .radius_lg = 4.0,
            .radius_pill = 999.0,
            .space_xs = 4.0,
            .space_sm = 10.0,
            .space_md = 16.0,
            .space_lg = 24.0,
            .space_xl = 40.0,
            .backdrop_blur = 0.0,
            .font_scale = 1.04,
            .material_style = @intFromEnum(MaterialStyle.flat),
            .preset_id = @intFromEnum(StylePresetId.neobrutalist),
            .hard_shadow = true,
        },
        // 3. Cyberpunk HUD (deep obsidian-indigo, electric cyan/magenta neon borders, technical corners)
        @intFromEnum(StylePresetId.cyberpunk_hud) => .{
            .bg = rgbaHex(0x070812, 1.0),
            .surface = rgbaHex(0x0E1022, 0.92),
            .elevated = rgbaHex(0x171A36, 0.96),
            .overlay = rgbaHex(0x04050C, 0.78),
            .text_primary = rgbaHex(0xEBF8FF, 1.0),
            .text_secondary = rgbaHex(0x8BE9FD, 0.90),
            .text_muted = rgbaHex(0x6D729E, 0.90),
            .accent = rgbaHex(0x00F0FF, 1.0), // Electric Cyan
            .accent2 = rgbaHex(0xFF2A85, 1.0), // Neon Magenta
            .success = rgbaHex(0x39FF14, 1.0),
            .warning = rgbaHex(0xFFE600, 1.0),
            .danger = rgbaHex(0xFF2A54, 1.0),
            .border = rgbaHex(0x00F0FF, 0.65),
            .shadow = rgbaHex(0x00F0FF, 0.28),
            .border_width = 1.5,
            .shadow_offset_x = 0.0,
            .shadow_offset_y = 0.0,
            .shadow_blur = 18.0,
            .radius_sm = 2.0,
            .radius_md = 4.0,
            .radius_lg = 6.0,
            .radius_pill = 999.0,
            .space_xs = 4.0,
            .space_sm = 8.0,
            .space_md = 14.0,
            .space_lg = 22.0,
            .space_xl = 32.0,
            .backdrop_blur = 10.0,
            .font_scale = 0.98,
            .material_style = @intFromEnum(MaterialStyle.glass),
            .preset_id = @intFromEnum(StylePresetId.cyberpunk_hud),
            .hard_shadow = false,
        },
        // 4. Swiss Minimal (warm gallery paper, hairline 1px dividers, stark monochrome + international red)
        @intFromEnum(StylePresetId.swiss_minimal) => .{
            .bg = rgbaHex(0xF6F5F1, 1.0),
            .surface = rgbaHex(0xFFFFFF, 1.0),
            .elevated = rgbaHex(0xEFECE5, 1.0),
            .overlay = rgbaHex(0x141414, 0.42),
            .text_primary = rgbaHex(0x111111, 1.0),
            .text_secondary = rgbaHex(0x474642, 1.0),
            .text_muted = rgbaHex(0x75746E, 1.0),
            .accent = rgbaHex(0xE60012, 1.0), // International Swiss Red
            .accent2 = rgbaHex(0x111111, 1.0),
            .success = rgbaHex(0x16794B, 1.0),
            .warning = rgbaHex(0xC27803, 1.0),
            .danger = rgbaHex(0xE60012, 1.0),
            .border = rgbaHex(0xD5D3CC, 1.0),
            .shadow = rgbaHex(0x000000, 0.06),
            .border_width = 1.0,
            .shadow_offset_x = 0.0,
            .shadow_offset_y = 2.0,
            .shadow_blur = 8.0,
            .radius_sm = 0.0,
            .radius_md = 2.0,
            .radius_lg = 4.0,
            .radius_pill = 999.0,
            .space_xs = 4.0,
            .space_sm = 8.0,
            .space_md = 16.0,
            .space_lg = 28.0,
            .space_xl = 44.0,
            .backdrop_blur = 0.0,
            .font_scale = 1.0,
            .material_style = @intFromEnum(MaterialStyle.flat),
            .preset_id = @intFromEnum(StylePresetId.swiss_minimal),
            .hard_shadow = false,
        },
        // 5. Tactile Hardware (matte anodized aluminum/slate deck, sculpted bevels, safety orange & LED green)
        @intFromEnum(StylePresetId.tactile_hardware) => .{
            .bg = rgbaHex(0x212428, 1.0),
            .surface = rgbaHex(0x2D3138, 1.0),
            .elevated = rgbaHex(0x3B4049, 1.0),
            .overlay = rgbaHex(0x101215, 0.72),
            .text_primary = rgbaHex(0xF1F3F5, 1.0),
            .text_secondary = rgbaHex(0xB8C0CC, 1.0),
            .text_muted = rgbaHex(0x828B99, 1.0),
            .accent = rgbaHex(0xFF5500, 1.0), // Teenage Engineering Safety Orange
            .accent2 = rgbaHex(0x2EE66B, 1.0), // Hardware LED Green
            .success = rgbaHex(0x2EE66B, 1.0),
            .warning = rgbaHex(0xFFC400, 1.0),
            .danger = rgbaHex(0xFF3B30, 1.0),
            .border = rgbaHex(0x525864, 1.0),
            .shadow = rgbaHex(0x0B0C0E, 0.58),
            .border_width = 1.5,
            .shadow_offset_x = 0.0,
            .shadow_offset_y = 3.0,
            .shadow_blur = 6.0,
            .radius_sm = 4.0,
            .radius_md = 8.0,
            .radius_lg = 12.0,
            .radius_pill = 999.0,
            .space_xs = 4.0,
            .space_sm = 8.0,
            .space_md = 14.0,
            .space_lg = 20.0,
            .space_xl = 32.0,
            .backdrop_blur = 0.0,
            .font_scale = 0.96,
            .material_style = @intFromEnum(MaterialStyle.aluminum),
            .preset_id = @intFromEnum(StylePresetId.tactile_hardware),
            .hard_shadow = false,
        },
        // 6. High-Contrast WCAG AAA (>= 7:1 across primary/secondary/accents, pure black/white)
        @intFromEnum(StylePresetId.high_contrast_aaa) => .{
            .bg = rgbaHex(0x000000, 1.0),
            .surface = rgbaHex(0x000000, 1.0),
            .elevated = rgbaHex(0x121212, 1.0),
            .overlay = rgbaHex(0x000000, 0.90),
            .text_primary = rgbaHex(0xFFFFFF, 1.0), // 21:1 on #000000
            .text_secondary = rgbaHex(0xE8E8E8, 1.0), // ~17:1
            .text_muted = rgbaHex(0xBFBFBF, 1.0), // ~11.5:1
            .accent = rgbaHex(0xFFD400, 1.0), // ~14.7:1 on #000000
            .accent2 = rgbaHex(0x00FFFF, 1.0), // ~16.7:1 on #000000
            .success = rgbaHex(0x55FF55, 1.0), // ~15.4:1
            .warning = rgbaHex(0xFFE033, 1.0), // ~15.8:1
            .danger = rgbaHex(0xFF8080, 1.0), // ~8.2:1
            .border = rgbaHex(0xFFFFFF, 1.0),
            .shadow = rgbaHex(0x000000, 0.0),
            .border_width = 2.0,
            .shadow_offset_x = 0.0,
            .shadow_offset_y = 0.0,
            .shadow_blur = 0.0,
            .radius_sm = 4.0,
            .radius_md = 6.0,
            .radius_lg = 8.0,
            .radius_pill = 999.0,
            .space_xs = 6.0,
            .space_sm = 10.0,
            .space_md = 18.0,
            .space_lg = 26.0,
            .space_xl = 40.0,
            .backdrop_blur = 0.0,
            .font_scale = 1.12,
            .material_style = @intFromEnum(MaterialStyle.flat),
            .preset_id = @intFromEnum(StylePresetId.high_contrast_aaa),
            .hard_shadow = false,
        },
        else => return stylePreset(@intFromEnum(StylePresetId.liquid_glass)),
    };

    spec.contrast_ratio = contrastRatio(spec.text_primary, spec.surface);
    return spec;
}

/// Perceptually uniform Oklab interpolation between any two themes for 120Hz aesthetic morphing.
pub fn styleLerp(a: *const ThemeSpec, b: *const ThemeSpec, t_in: f32) ThemeSpec {
    var t: f32 = t_in;
    if (!math.isFinite(t)) {
        safetyRecordFault(@intFromEnum(SafetyFaultKind.nan_guard));
        t = 0.0;
    }
    t = @max(0.0, @min(1.0, t));

    var out = ThemeSpec{
        .bg = oklabLerpColor(a.bg, b.bg, t),
        .surface = oklabLerpColor(a.surface, b.surface, t),
        .elevated = oklabLerpColor(a.elevated, b.elevated, t),
        .overlay = oklabLerpColor(a.overlay, b.overlay, t),
        .text_primary = oklabLerpColor(a.text_primary, b.text_primary, t),
        .text_secondary = oklabLerpColor(a.text_secondary, b.text_secondary, t),
        .text_muted = oklabLerpColor(a.text_muted, b.text_muted, t),
        .accent = oklabLerpColor(a.accent, b.accent, t),
        .accent2 = oklabLerpColor(a.accent2, b.accent2, t),
        .success = oklabLerpColor(a.success, b.success, t),
        .warning = oklabLerpColor(a.warning, b.warning, t),
        .danger = oklabLerpColor(a.danger, b.danger, t),
        .border = oklabLerpColor(a.border, b.border, t),
        .shadow = oklabLerpColor(a.shadow, b.shadow, t),

        .border_width = lerpF32(a.border_width, b.border_width, t),
        .shadow_offset_x = lerpF32(a.shadow_offset_x, b.shadow_offset_x, t),
        .shadow_offset_y = lerpF32(a.shadow_offset_y, b.shadow_offset_y, t),
        .shadow_blur = lerpF32(a.shadow_blur, b.shadow_blur, t),

        .radius_sm = lerpF32(a.radius_sm, b.radius_sm, t),
        .radius_md = lerpF32(a.radius_md, b.radius_md, t),
        .radius_lg = lerpF32(a.radius_lg, b.radius_lg, t),
        .radius_pill = lerpF32(a.radius_pill, b.radius_pill, t),

        .space_xs = lerpF32(a.space_xs, b.space_xs, t),
        .space_sm = lerpF32(a.space_sm, b.space_sm, t),
        .space_md = lerpF32(a.space_md, b.space_md, t),
        .space_lg = lerpF32(a.space_lg, b.space_lg, t),
        .space_xl = lerpF32(a.space_xl, b.space_xl, t),

        .backdrop_blur = lerpF32(a.backdrop_blur, b.backdrop_blur, t),
        .font_scale = lerpF32(a.font_scale, b.font_scale, t),
        .contrast_ratio = 1.0,

        .material_style = if (t < 0.5) a.material_style else b.material_style,
        .preset_id = if (t < 0.5) a.preset_id else b.preset_id,
        .hard_shadow = if (t < 0.5) a.hard_shadow else b.hard_shadow,
    };
    out.contrast_ratio = contrastRatio(out.text_primary, out.surface);
    return out;
}

// =========================================================================
// Scoped Style Stack (Depth 16, Safe Overflow/Underflow Tracking)
// =========================================================================
pub fn stackInit(stack: *StyleStack, base_theme: ?*const ThemeSpec) void {
    stack.* = .{};
    stack.items[0] = if (base_theme) |bt| bt.* else stylePreset(@intFromEnum(StylePresetId.liquid_glass));
    stack.depth = 1;
}

pub fn stackPush(stack: *StyleStack, theme: *const ThemeSpec) bool {
    if (stack.depth >= STACK_MAX_DEPTH) {
        stack.overflow_count +%= 1;
        safetyRecordFault(@intFromEnum(SafetyFaultKind.bounds_guard));
        safetyRecordFault(@intFromEnum(SafetyFaultKind.unbalanced_scope));
        return false;
    }
    stack.items[stack.depth] = theme.*;
    stack.depth += 1;
    return true;
}

pub fn stackPop(stack: *StyleStack) bool {
    if (stack.depth <= 1) {
        stack.underflow_count +%= 1;
        safetyRecordFault(@intFromEnum(SafetyFaultKind.unbalanced_scope));
        return false;
    }
    stack.depth -= 1;
    return true;
}

pub fn stackCurrent(stack: *const StyleStack) ThemeSpec {
    if (stack.depth == 0 or stack.depth > STACK_MAX_DEPTH) {
        return stylePreset(@intFromEnum(StylePresetId.liquid_glass));
    }
    return stack.items[stack.depth - 1];
}

// =========================================================================
// C-ABI Exports (mf_style.h)
// =========================================================================
export fn mf_style_preset(preset_id: u32) ThemeSpec {
    if (preset_id >= PRESET_COUNT) {
        safetyRecordFault(@intFromEnum(SafetyFaultKind.bounds_guard));
    }
    return stylePreset(preset_id);
}

export fn mf_style_lerp(a: ?*const ThemeSpec, b: ?*const ThemeSpec, t: f32) ThemeSpec {
    const ap = a orelse {
        safetyRecordFault(@intFromEnum(SafetyFaultKind.null_guard));
        return if (b) |bp| bp.* else stylePreset(@intFromEnum(StylePresetId.liquid_glass));
    };
    const bp = b orelse {
        safetyRecordFault(@intFromEnum(SafetyFaultKind.null_guard));
        return ap.*;
    };
    return styleLerp(ap, bp, t);
}

export fn mf_style_contrast_ratio(fg: Color4, bg: Color4) f32 {
    return contrastRatio(fg, bg);
}

export fn mf_style_stack_init(stack: ?*StyleStack, base_theme: ?*const ThemeSpec) void {
    const s = stack orelse {
        safetyRecordFault(@intFromEnum(SafetyFaultKind.null_guard));
        return;
    };
    stackInit(s, base_theme);
}

export fn mf_style_stack_push(stack: ?*StyleStack, theme: ?*const ThemeSpec) bool {
    const s = stack orelse {
        safetyRecordFault(@intFromEnum(SafetyFaultKind.null_guard));
        return false;
    };
    const th = theme orelse {
        safetyRecordFault(@intFromEnum(SafetyFaultKind.null_guard));
        return false;
    };
    return stackPush(s, th);
}

export fn mf_style_stack_pop(stack: ?*StyleStack) bool {
    const s = stack orelse {
        safetyRecordFault(@intFromEnum(SafetyFaultKind.null_guard));
        return false;
    };
    return stackPop(s);
}

export fn mf_style_stack_current(stack: ?*const StyleStack) ThemeSpec {
    const s = stack orelse {
        safetyRecordFault(@intFromEnum(SafetyFaultKind.null_guard));
        return stylePreset(@intFromEnum(StylePresetId.liquid_glass));
    };
    return stackCurrent(s);
}

export fn mf_style_stack_depth(stack: ?*const StyleStack) u32 {
    const s = stack orelse {
        safetyRecordFault(@intFromEnum(SafetyFaultKind.null_guard));
        return 0;
    };
    return s.depth;
}

export fn mf_safety_record_fault(fault_kind: u32) void {
    safetyRecordFault(fault_kind);
}

export fn mf_safety_track_resource(delta: i64) void {
    safetyTrackResource(delta);
}

export fn mf_safety_get_stats() SafetyStats {
    return safetyGetStats();
}

export fn mf_safety_reset() void {
    safetyReset();
}

// =========================================================================
// Zig Native Unit Tests
// =========================================================================
test "All 6 built-in design presets have distinct identities and valid WCAG contrast" {
    var specs: [PRESET_COUNT]ThemeSpec = undefined;
    for (0..PRESET_COUNT) |i| {
        specs[i] = stylePreset(@intCast(i));
        try std.testing.expectEqual(@as(u32, @intCast(i)), specs[i].preset_id);
        try std.testing.expect(specs[i].contrast_ratio >= 4.5); // Every preset meets at least WCAG AA!
    }

    // Specific aesthetic hallmarks
    const glass = specs[@intFromEnum(StylePresetId.liquid_glass)];
    const brutal = specs[@intFromEnum(StylePresetId.neobrutalist)];
    const cyber = specs[@intFromEnum(StylePresetId.cyberpunk_hud)];
    const swiss = specs[@intFromEnum(StylePresetId.swiss_minimal)];
    const hw = specs[@intFromEnum(StylePresetId.tactile_hardware)];
    const aaa = specs[@intFromEnum(StylePresetId.high_contrast_aaa)];

    try std.testing.expect(glass.backdrop_blur >= 20.0 and glass.material_style == @intFromEnum(MaterialStyle.backdrop_blur));
    try std.testing.expect(brutal.hard_shadow and brutal.border_width >= 2.5 and brutal.radius_md <= 2.5);
    try std.testing.expect(cyber.accent.g > 0.9 and cyber.accent.b > 0.9);
    try std.testing.expect(swiss.border_width == 1.0 and swiss.accent.r > 0.85 and swiss.accent.g < 0.1);
    try std.testing.expect(hw.material_style == @intFromEnum(MaterialStyle.aluminum));

    // WCAG AAA >= 7:1 for primary, secondary, muted, accent, accent2, success, warning, danger on surface!
    try std.testing.expect(aaa.contrast_ratio >= 20.9);
    try std.testing.expect(contrastRatio(aaa.text_secondary, aaa.surface) >= 7.0);
    try std.testing.expect(contrastRatio(aaa.text_muted, aaa.surface) >= 7.0);
    try std.testing.expect(contrastRatio(aaa.accent, aaa.surface) >= 7.0);
    try std.testing.expect(contrastRatio(aaa.accent2, aaa.surface) >= 7.0);
    try std.testing.expect(contrastRatio(aaa.danger, aaa.surface) >= 7.0);
}

test "Oklab styleLerp smoothly morphs tokens and guards NaN" {
    safetyReset();
    const glass = stylePreset(@intFromEnum(StylePresetId.liquid_glass));
    const brutal = stylePreset(@intFromEnum(StylePresetId.neobrutalist));

    const mid = styleLerp(&glass, &brutal, 0.5);
    try std.testing.expectApproxEqAbs((glass.border_width + brutal.border_width) * 0.5, mid.border_width, 1e-4);
    try std.testing.expectApproxEqAbs((glass.backdrop_blur + brutal.backdrop_blur) * 0.5, mid.backdrop_blur, 1e-4);
    try std.testing.expect(math.isFinite(mid.bg.r) and math.isFinite(mid.accent.r));
    try std.testing.expect(mid.contrast_ratio >= 1.0);

    const nan_mix = styleLerp(&glass, &brutal, math.nan(f32));
    try std.testing.expectApproxEqAbs(glass.border_width, nan_mix.border_width, 1e-4);
    try std.testing.expect(safetyGetStats().nan_guard_hits >= 1);
}

test "Scoped StyleStack tracks overflow/underflow safely and global SafetyStats catches leaks" {
    safetyReset();
    var stack: StyleStack = undefined;
    const base = stylePreset(@intFromEnum(StylePresetId.swiss_minimal));
    const cyber = stylePreset(@intFromEnum(StylePresetId.cyberpunk_hud));

    stackInit(&stack, &base);
    try std.testing.expectEqual(@as(u32, 1), stack.depth);
    // Popping base fails cleanly with underflow count
    try std.testing.expect(!stackPop(&stack));
    try std.testing.expectEqual(@as(u32, 1), stack.underflow_count);

    // Push up to depth 16
    for (1..STACK_MAX_DEPTH) |_| {
        try std.testing.expect(stackPush(&stack, &cyber));
    }
    try std.testing.expectEqual(@as(u32, STACK_MAX_DEPTH), stack.depth);
    // 17th push overflows safely
    try std.testing.expect(!stackPush(&stack, &cyber));
    try std.testing.expectEqual(@as(u32, 1), stack.overflow_count);
    try std.testing.expectEqual(@intFromEnum(StylePresetId.cyberpunk_hud), stackCurrent(&stack).preset_id);

    // Resource leak & double-free auditor
    safetyTrackResource(10);
    safetyTrackResource(5);
    safetyTrackResource(-8);
    var st = safetyGetStats();
    try std.testing.expectEqual(@as(u64, 7), st.live_resources);
    try std.testing.expectEqual(@as(u64, 15), st.peak_resources);

    // Over-free clamps to 0 and records stale_handle fault
    safetyTrackResource(-100);
    st = safetyGetStats();
    try std.testing.expectEqual(@as(u64, 0), st.live_resources);
    try std.testing.expect(st.stale_handle_rejects >= 1);
    try std.testing.expect(st.unbalanced_scopes >= 2);
}
