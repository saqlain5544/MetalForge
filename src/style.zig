const std = @import("std");
const math = std.math;
pub const oklch = @import("oklch.zig");

comptime {
    _ = oklch;
}

pub const STACK_MAX_DEPTH: usize = 16;
pub const PRESET_COUNT: usize = 6;

pub const Vec4 = @Vector(4, f32);
pub const Color4 = oklch.Color4;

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

pub const FaultCallback = *const fn (fault_kind: u32, user_data: ?*anyopaque) callconv(.c) void;

// =========================================================================
// Lock-Free Global Safety & Resource Leak Auditor + Atomic Fault Hook
// =========================================================================
var g_live_resources = std.atomic.Value(u64).init(0);
var g_peak_resources = std.atomic.Value(u64).init(0);
var g_unbalanced_scopes = std.atomic.Value(u64).init(0);
var g_null_guard_hits = std.atomic.Value(u64).init(0);
var g_bounds_guard_hits = std.atomic.Value(u64).init(0);
var g_nan_guard_hits = std.atomic.Value(u64).init(0);
var g_stale_handle_rejects = std.atomic.Value(u64).init(0);
var g_total_faults = std.atomic.Value(u64).init(0);

var g_fault_seq = std.atomic.Value(u64).init(0);
var g_fault_write_lock = std.atomic.Value(u32).init(0);
var g_fault_cb = std.atomic.Value(usize).init(0);
var g_fault_user_data = std.atomic.Value(usize).init(0);
threadlocal var g_in_fault_cb: bool = false;

/// Registers (or clears with `null`) a lock-free-read telemetry callback fired on
/// every `MF_FAULT_*` event without crashing. Uses a seqlock so concurrent readers
/// never observe a mismatched `(callback, user_data)` pair.
pub fn safetySetFaultCallback(cb: ?FaultCallback, user_data: ?*anyopaque) void {
    while (g_fault_write_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
        std.atomic.spinLoopHint();
    }
    defer g_fault_write_lock.store(0, .release);

    const seq = g_fault_seq.load(.monotonic);
    g_fault_seq.store(seq +% 1, .release); // odd => update in progress
    g_fault_cb.store(if (cb) |f| @intFromPtr(f) else 0, .release);
    g_fault_user_data.store(if (user_data) |p| @intFromPtr(p) else 0, .release);
    g_fault_seq.store(seq +% 2, .release); // even => consistent snapshot
}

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

    if (g_in_fault_cb) return;

    // Lock-free seqlock snapshot of (cb, user_data) pair
    var cb_addr: usize = 0;
    var ud_addr: usize = 0;
    var attempts: u32 = 0;
    while (attempts < 16) : (attempts += 1) {
        const s1 = g_fault_seq.load(.acquire);
        if ((s1 & 1) != 0) {
            std.atomic.spinLoopHint();
            continue;
        }
        cb_addr = g_fault_cb.load(.acquire);
        ud_addr = g_fault_user_data.load(.acquire);
        const s2 = g_fault_seq.load(.acquire);
        if (s1 == s2) break;
        cb_addr = 0;
    }

    if (cb_addr != 0) {
        const cb: FaultCallback = @ptrFromInt(cb_addr);
        const ud: ?*anyopaque = if (ud_addr != 0) @ptrFromInt(ud_addr) else null;
        g_in_fault_cb = true;
        defer g_in_fault_cb = false;
        cb(fault_kind, ud);
    }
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
// Color Helpers & WCAG 2.1 Contrast (delegated to oklch.zig)
// =========================================================================
inline fn rgbaHex(hex: u32, a: f32) Color4 {
    return .{
        .r = @as(f32, @floatFromInt((hex >> 16) & 0xFF)) / 255.0,
        .g = @as(f32, @floatFromInt((hex >> 8) & 0xFF)) / 255.0,
        .b = @as(f32, @floatFromInt(hex & 0xFF)) / 255.0,
        .a = a,
    };
}

inline fn withAlpha(c: Color4, a: f32) Color4 {
    return .{ .r = c.r, .g = c.g, .b = c.b, .a = a };
}

/// Computes WCAG 2.1 contrast ratio in `[1.0, 21.0]`.
pub fn contrastRatio(fg: Color4, bg: Color4) f32 {
    return oklch.contrastWcag(fg, bg);
}

inline fn lerpF32(a: f32, b: f32, t: f32) f32 {
    const ca = if (math.isFinite(a)) a else 0.0;
    const cb = if (math.isFinite(b)) b else 0.0;
    return ca + (cb - ca) * t;
}

// =========================================================================
// 6 Radically Distinct Built-In Design Presets (OKLCH-Verified Harmony)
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
            .text_muted = rgbaHex(0x7C82B4, 0.92),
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
            .text_muted = rgbaHex(0x96A0B0, 1.0),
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

/// Re-skins any base structural aesthetic (`Liquid Glass`, `Neobrutalist`,
/// `Cyberpunk HUD`, `Swiss Minimal`, `Tactile Hardware`, `WCAG AAA`) with a
/// mathematically harmonious, WCAG-verified OKLCH palette from any seed hue & chroma.
pub fn styleFromOklchSeed(hue_deg: f32, chroma: f32, dark: bool, base_structure: u32) ThemeSpec {
    var h = hue_deg;
    var c = chroma;
    if (!math.isFinite(h) or !math.isFinite(c)) {
        safetyRecordFault(@intFromEnum(SafetyFaultKind.nan_guard));
        if (!math.isFinite(h)) h = 230.0;
        if (!math.isFinite(c)) c = 0.18;
    }

    var base_id = base_structure;
    if (base_id >= PRESET_COUNT) {
        safetyRecordFault(@intFromEnum(SafetyFaultKind.bounds_guard));
        base_id = @intFromEnum(StylePresetId.liquid_glass);
    }

    var spec = stylePreset(base_id);
    const pal = oklch.paletteFromSeed(h, c, dark);

    // Base palette mapping
    spec.bg = pal.bg;
    spec.surface = withAlpha(pal.surface, spec.surface.a);
    spec.elevated = withAlpha(pal.elevated, spec.elevated.a);
    spec.overlay = withAlpha(pal.overlay, spec.overlay.a);
    spec.text_primary = pal.ink_primary;
    spec.text_secondary = withAlpha(pal.ink_secondary, spec.text_secondary.a);
    spec.text_muted = withAlpha(pal.ink_muted, spec.text_muted.a);
    spec.accent = pal.accent;
    spec.accent2 = pal.accent_secondary;
    spec.success = pal.success;
    spec.warning = pal.warning;
    spec.danger = pal.danger;
    spec.border = pal.border;
    spec.shadow = if (dark) rgbaHex(0x020408, 0.45) else rgbaHex(0x0B0E14, 0.10);

    // Preserve each structural aesthetic's signature material & border/shadow identity
    switch (base_id) {
        @intFromEnum(StylePresetId.liquid_glass) => {
            spec.border = if (dark) rgbaHex(0xFFFFFF, 0.20) else withAlpha(pal.ink_primary, 0.14);
            spec.shadow = if (dark) rgbaHex(0x02050D, 0.45) else rgbaHex(0x0C1322, 0.14);
        },
        @intFromEnum(StylePresetId.neobrutalist) => {
            spec.border = pal.ink_primary;
            spec.shadow = pal.ink_primary;
        },
        @intFromEnum(StylePresetId.cyberpunk_hud) => {
            spec.border = withAlpha(pal.accent, 0.68);
            spec.shadow = withAlpha(pal.accent, 0.28);
        },
        @intFromEnum(StylePresetId.swiss_minimal) => {
            spec.shadow = if (dark) rgbaHex(0x000000, 0.35) else rgbaHex(0x000000, 0.06);
        },
        @intFromEnum(StylePresetId.tactile_hardware) => {
            spec.shadow = if (dark) rgbaHex(0x0B0C0E, 0.58) else rgbaHex(0x181B20, 0.18);
        },
        @intFromEnum(StylePresetId.high_contrast_aaa) => {
            // Pure high-contrast ground + strictly >= 7.0:1 WCAG AAA on every foreground token!
            spec.bg = if (dark) rgbaHex(0x000000, 1.0) else rgbaHex(0xFFFFFF, 1.0);
            spec.surface = spec.bg;
            spec.elevated = if (dark) rgbaHex(0x121212, 1.0) else rgbaHex(0xEFEFEF, 1.0);
            spec.text_primary = if (dark) rgbaHex(0xFFFFFF, 1.0) else rgbaHex(0x000000, 1.0);
            spec.text_secondary = oklch.oklchToSrgb(oklch.ensureContrast(oklch.srgbToOklch(pal.ink_secondary), spec.surface, 7.0));
            spec.text_muted = oklch.oklchToSrgb(oklch.ensureContrast(oklch.srgbToOklch(pal.ink_muted), spec.surface, 7.0));
            spec.accent = oklch.oklchToSrgb(oklch.ensureContrast(oklch.srgbToOklch(pal.accent), spec.surface, 7.0));
            spec.accent2 = oklch.oklchToSrgb(oklch.ensureContrast(oklch.srgbToOklch(pal.accent_secondary), spec.surface, 7.0));
            spec.success = oklch.oklchToSrgb(oklch.ensureContrast(oklch.srgbToOklch(pal.success), spec.surface, 7.0));
            spec.warning = oklch.oklchToSrgb(oklch.ensureContrast(oklch.srgbToOklch(pal.warning), spec.surface, 7.0));
            spec.danger = oklch.oklchToSrgb(oklch.ensureContrast(oklch.srgbToOklch(pal.danger), spec.surface, 7.0));
            spec.border = spec.text_primary;
            spec.shadow = rgbaHex(0x000000, 0.0);
        },
        else => {},
    }

    spec.contrast_ratio = contrastRatio(spec.text_primary, spec.surface);
    return spec;
}

/// Perceptually uniform OKLCH interpolation between any two themes for 120Hz aesthetic morphing.
/// Preserves chroma vividness across hue transitions without passing through muddy gray.
pub fn styleLerp(a: *const ThemeSpec, b: *const ThemeSpec, t_in: f32) ThemeSpec {
    var t: f32 = t_in;
    if (!math.isFinite(t)) {
        safetyRecordFault(@intFromEnum(SafetyFaultKind.nan_guard));
        t = 0.0;
    }
    t = @max(0.0, @min(1.0, t));

    var out = ThemeSpec{
        .bg = oklch.colorLerp(a.bg, b.bg, t),
        .surface = oklch.colorLerp(a.surface, b.surface, t),
        .elevated = oklch.colorLerp(a.elevated, b.elevated, t),
        .overlay = oklch.colorLerp(a.overlay, b.overlay, t),
        .text_primary = oklch.colorLerp(a.text_primary, b.text_primary, t),
        .text_secondary = oklch.colorLerp(a.text_secondary, b.text_secondary, t),
        .text_muted = oklch.colorLerp(a.text_muted, b.text_muted, t),
        .accent = oklch.colorLerp(a.accent, b.accent, t),
        .accent2 = oklch.colorLerp(a.accent2, b.accent2, t),
        .success = oklch.colorLerp(a.success, b.success, t),
        .warning = oklch.colorLerp(a.warning, b.warning, t),
        .danger = oklch.colorLerp(a.danger, b.danger, t),
        .border = oklch.colorLerp(a.border, b.border, t),
        .shadow = oklch.colorLerp(a.shadow, b.shadow, t),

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
    if (stack.depth <= 1 or stack.depth > STACK_MAX_DEPTH) {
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

export fn mf_style_from_oklch_seed(hue_deg: f32, chroma: f32, dark: bool, base_structure: u32) ThemeSpec {
    return styleFromOklchSeed(hue_deg, chroma, dark, base_structure);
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

export fn mf_safety_set_fault_callback(callback: ?FaultCallback, user_data: ?*anyopaque) void {
    safetySetFaultCallback(callback, user_data);
}

// =========================================================================
// Zig Native Unit Tests
// =========================================================================
test "All 6 built-in design presets have distinct identities and OKLCH-verified WCAG/APCA contrast" {
    var specs: [PRESET_COUNT]ThemeSpec = undefined;
    for (0..PRESET_COUNT) |i| {
        specs[i] = stylePreset(@intCast(i));
        try std.testing.expectEqual(@as(u32, @intCast(i)), specs[i].preset_id);
        try std.testing.expect(specs[i].contrast_ratio >= 7.0); // Every preset meets WCAG AAA on primary text!
        try std.testing.expect(contrastRatio(specs[i].text_secondary, specs[i].surface) >= 4.5);
        try std.testing.expect(contrastRatio(specs[i].text_muted, specs[i].surface) >= 4.5);
        try std.testing.expect(@abs(oklch.contrastApca(specs[i].text_primary, specs[i].surface)) >= 75.0);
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
    try std.testing.expect(contrastRatio(aaa.success, aaa.surface) >= 7.0);
    try std.testing.expect(contrastRatio(aaa.warning, aaa.surface) >= 7.0);
    try std.testing.expect(contrastRatio(aaa.danger, aaa.surface) >= 7.0);
}

test "OKLCH styleLerp smoothly morphs tokens, preserves vivid chroma, and guards NaN" {
    safetyReset();
    const glass = stylePreset(@intFromEnum(StylePresetId.liquid_glass));
    const brutal = stylePreset(@intFromEnum(StylePresetId.neobrutalist));

    const mid = styleLerp(&glass, &brutal, 0.5);
    try std.testing.expectApproxEqAbs((glass.border_width + brutal.border_width) * 0.5, mid.border_width, 1e-4);
    try std.testing.expectApproxEqAbs((glass.backdrop_blur + brutal.backdrop_blur) * 0.5, mid.backdrop_blur, 1e-4);
    try std.testing.expect(math.isFinite(mid.bg.r) and math.isFinite(mid.accent.r));
    try std.testing.expect(mid.contrast_ratio >= 1.0);

    // OKLCH accent transition between blue (#4DA6FF) and vermilion (#FF4520) stays vivid (no muddy gray!)
    const mid_accent_lch = oklch.srgbToOklch(mid.accent);
    try std.testing.expect(mid_accent_lch.c > 0.10);

    const nan_mix = styleLerp(&glass, &brutal, math.nan(f32));
    try std.testing.expectApproxEqAbs(glass.border_width, nan_mix.border_width, 1e-4);
    try std.testing.expect(safetyGetStats().nan_guard_hits >= 1);
}

test "styleFromOklchSeed re-skins every base structure with harmonious WCAG-verified OKLCH palettes" {
    safetyReset();
    const hues = [_]f32{ 15.0, 140.0, 220.0, 305.0 };
    for (0..PRESET_COUNT) |pid| {
        const base = stylePreset(@intCast(pid));
        for (hues) |h| {
            for ([_]bool{ true, false }) |dark| {
                const seeded = styleFromOklchSeed(h, 0.20, dark, @intCast(pid));
                // Structural aesthetic DNA strictly preserved
                try std.testing.expectEqual(base.preset_id, seeded.preset_id);
                try std.testing.expectEqual(base.material_style, seeded.material_style);
                try std.testing.expectEqual(base.hard_shadow, seeded.hard_shadow);
                try std.testing.expectApproxEqAbs(base.border_width, seeded.border_width, 1e-5);
                try std.testing.expectApproxEqAbs(base.radius_md, seeded.radius_md, 1e-5);
                try std.testing.expectApproxEqAbs(base.backdrop_blur, seeded.backdrop_blur, 1e-5);

                // Guaranteed WCAG contrast
                try std.testing.expect(seeded.contrast_ratio >= 7.0 - 1e-3);
                try std.testing.expect(contrastRatio(seeded.text_secondary, seeded.surface) >= 7.0 - 1e-3);
                try std.testing.expect(contrastRatio(seeded.text_muted, seeded.surface) >= 4.5 - 1e-3);
                try std.testing.expect(contrastRatio(seeded.accent, seeded.surface) >= 4.5 - 1e-3);

                if (pid == @intFromEnum(StylePresetId.high_contrast_aaa)) {
                    try std.testing.expect(contrastRatio(seeded.text_muted, seeded.surface) >= 7.0 - 1e-3);
                    try std.testing.expect(contrastRatio(seeded.accent, seeded.surface) >= 7.0 - 1e-3);
                    try std.testing.expect(contrastRatio(seeded.accent2, seeded.surface) >= 7.0 - 1e-3);
                    try std.testing.expect(contrastRatio(seeded.danger, seeded.surface) >= 7.0 - 1e-3);
                }
            }
        }
    }

    // NaN / out-of-range guards fire faults cleanly
    const bad = styleFromOklchSeed(math.nan(f32), math.inf(f32), true, 999);
    try std.testing.expectEqual(@intFromEnum(StylePresetId.liquid_glass), bad.preset_id);
    try std.testing.expect(math.isFinite(bad.accent.r));
    const st = safetyGetStats();
    try std.testing.expect(st.nan_guard_hits >= 1);
    try std.testing.expect(st.bounds_guard_hits >= 1);
}

test "Atomic fault callback hook fires on MF_FAULT_* events and detaches cleanly" {
    const HookCtx = struct {
        count: u32 = 0,
        last_kind: u32 = 999,
        reentrant_attempted: bool = false,
    };
    const hookFn = struct {
        fn cb(kind: u32, ud: ?*anyopaque) callconv(.c) void {
            const ctx: *HookCtx = @ptrCast(@alignCast(ud orelse return));
            ctx.count += 1;
            ctx.last_kind = kind;
            // Verify re-entrancy guard prevents infinite recursion if callback triggers a fault
            if (!ctx.reentrant_attempted) {
                ctx.reentrant_attempted = true;
                safetyRecordFault(@intFromEnum(SafetyFaultKind.bounds_guard));
            }
        }
    }.cb;

    safetyReset();
    var ctx = HookCtx{};
    safetySetFaultCallback(hookFn, &ctx);
    defer safetySetFaultCallback(null, null);

    safetyRecordFault(@intFromEnum(SafetyFaultKind.nan_guard));
    try std.testing.expectEqual(@as(u32, 1), ctx.count);
    try std.testing.expectEqual(@intFromEnum(SafetyFaultKind.nan_guard), ctx.last_kind);

    safetyRecordFault(@intFromEnum(SafetyFaultKind.stale_handle));
    try std.testing.expectEqual(@as(u32, 2), ctx.count);
    try std.testing.expectEqual(@intFromEnum(SafetyFaultKind.stale_handle), ctx.last_kind);

    // Unregistering stops notifications
    safetySetFaultCallback(null, null);
    safetyRecordFault(@intFromEnum(SafetyFaultKind.null_guard));
    try std.testing.expectEqual(@as(u32, 2), ctx.count);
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

test "Regression: StyleStack corrupted depth guard & seqlock fault callback pair consistency" {
    safetyReset();
    var stack: StyleStack = undefined;
    stackInit(&stack, null);
    stack.depth = STACK_MAX_DEPTH + 10; // Corrupted depth from C caller
    try std.testing.expect(!stackPop(&stack));
    try std.testing.expectEqual(@as(u32, 1), stack.underflow_count);

    // Concurrent callback swap + fault recording must NEVER deliver mismatched (cb, ctx) pair
    const PairCtx = struct {
        magic: u64,
        mismatches: u32 = 0,
    };
    const cbA = struct {
        fn run(_: u32, raw: ?*anyopaque) callconv(.c) void {
            const c: *PairCtx = @ptrCast(@alignCast(raw orelse return));
            if (c.magic != 0xAAAA_1111) _ = @atomicRmw(u32, &c.mismatches, .Add, 1, .monotonic);
        }
    }.run;
    const cbB = struct {
        fn run(_: u32, raw: ?*anyopaque) callconv(.c) void {
            const c: *PairCtx = @ptrCast(@alignCast(raw orelse return));
            if (c.magic != 0xBBBB_2222) _ = @atomicRmw(u32, &c.mismatches, .Add, 1, .monotonic);
        }
    }.run;

    var ctx_a = PairCtx{ .magic = 0xAAAA_1111 };
    var ctx_b = PairCtx{ .magic = 0xBBBB_2222 };
    var stop: u32 = 0;

    safetySetFaultCallback(cbA, &ctx_a);
    defer safetySetFaultCallback(null, null);

    const writer = try std.Thread.spawn(.{}, struct {
        fn run(a: *PairCtx, b: *PairCtx, flag: *u32) void {
            for (0..2000) |i| {
                if ((i & 1) == 0) {
                    safetySetFaultCallback(cbA, a);
                } else {
                    safetySetFaultCallback(cbB, b);
                }
            }
            @atomicStore(u32, flag, 1, .release);
        }
    }.run, .{ &ctx_a, &ctx_b, &stop });

    while (@atomicLoad(u32, &stop, .acquire) == 0) {
        safetyRecordFault(@intFromEnum(SafetyFaultKind.nan_guard));
    }
    writer.join();
    try std.testing.expectEqual(@as(u32, 0), @atomicLoad(u32, &ctx_a.mismatches, .acquire));
    try std.testing.expectEqual(@as(u32, 0), @atomicLoad(u32, &ctx_b.mismatches, .acquire));

    // C-ABI struct layout parity checks (must match _Static_assert in tests/test_oklch.c)
    try std.testing.expectEqual(@as(usize, 16), @sizeOf(oklch.Oklch));
    try std.testing.expectEqual(@as(usize, 240), @sizeOf(oklch.OklchPalette));
    try std.testing.expectEqual(@as(usize, 300), @sizeOf(ThemeSpec));
    try std.testing.expectEqual(@as(usize, 4812), @sizeOf(StyleStack));
    try std.testing.expectEqual(@as(usize, 64), @sizeOf(SafetyStats));
}
