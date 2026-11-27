const std = @import("std");
const math = std.math;

/// sRGB/Linear RGBA color matching `MfColor4` in `mf_simd.h`.
pub const Color4 = extern struct {
    r: f32 = 0.0,
    g: f32 = 0.0,
    b: f32 = 0.0,
    a: f32 = 1.0,
};

/// Björn Ottosson OKLCH perceptual color (`l` in [0,1], `c` >= 0, `h` in [0,360), `a` in [0,1]).
pub const Oklch = extern struct {
    l: f32 = 0.0,
    c: f32 = 0.0,
    h: f32 = 0.0,
    a: f32 = 1.0,
};

/// CSS Color 4 perceptual hue interpolation mode.
pub const HueInterp = enum(u32) {
    shortest = 0,
    longest = 1,
    increasing = 2,
    decreasing = 3,
};

/// Complete harmonious UI color palette generated from a single OKLCH seed.
pub const OklchPalette = extern struct {
    bg: Color4 = .{},
    surface: Color4 = .{},
    elevated: Color4 = .{},
    overlay: Color4 = .{},
    border: Color4 = .{},
    ink_primary: Color4 = .{},
    ink_secondary: Color4 = .{},
    ink_muted: Color4 = .{},
    accent: Color4 = .{},
    accent_hover: Color4 = .{},
    accent_secondary: Color4 = .{},
    accent_tertiary: Color4 = .{},
    success: Color4 = .{},
    warning: Color4 = .{},
    danger: Color4 = .{},
};

const ACHROMATIC_EPS: f64 = 1e-6;
const DEG_TO_RAD: f64 = math.pi / 180.0;
const RAD_TO_DEG: f64 = 180.0 / math.pi;

const Vec4 = @Vector(4, f32);
const Vec4u = @Vector(4, u32);
const Vec4i = @Vector(4, i32);

// =========================================================================
// Fast SIMD Math Primitives (ARM64 NEON @Vector(4, f32), < 1e-6 rel error)
// =========================================================================

/// Fast 4-wide SIMD cube root for non-negative finite f32 values.
/// Uses IEEE-754 bit-hack seed (shift-add 1/3 approximation, zero integer div)
/// followed by 2 Halley iterations (cubic convergence -> ~1 ULP f32 accuracy).
pub inline fn fastCbrtVec4(x_in: Vec4) Vec4 {
    const zero: Vec4 = @splat(0.0);
    const two: Vec4 = @splat(2.0);
    const x = @max(zero, x_in);
    const bits: Vec4u = @bitCast(x);
    // Approximate bits / 3 via shift-add: (1/4 + 1/16) * (1 + 1/16) * (1 + 1/256) = 0.333328
    const q1 = (bits >> @as(Vec4u, @splat(2))) + (bits >> @as(Vec4u, @splat(4)));
    const q2 = q1 + (q1 >> @as(Vec4u, @splat(4)));
    const q3 = q2 + (q2 >> @as(Vec4u, @splat(8)));
    const seed_bits = q3 + @as(Vec4u, @splat(0x2A555555));
    var y: Vec4 = @bitCast(seed_bits);
    // Two Halley steps for f(y) = y^3 - x -> full f32 precision
    inline for (0..2) |_| {
        const y3 = y * y * y;
        y = y * (y3 + two * x) / (two * y3 + x);
    }
    return @select(f32, x > zero, y, zero);
}

/// Fast zero-division inverse cube root x^(-1/3) for positive finite f32.
/// IEEE-754 bit-hack seed + 2 Newton-Raphson iterations (zero fdiv, < 1e-6 rel err).
inline fn fastInvCbrtF32(x: f32) f32 {
    if (x <= 0.0) return 0.0;
    const bits: u32 = @bitCast(x);
    const q1 = (bits >> 2) + (bits >> 4);
    const q2 = q1 + (q1 >> 4);
    const q3 = q2 + (q2 >> 8);
    var y: f32 = @bitCast(@as(u32, 0x54A21D2A) -% q3);
    const third_x = x * (1.0 / 3.0);
    const four_thirds: f32 = 4.0 / 3.0;
    inline for (0..2) |_| {
        y = y * (four_thirds - third_x * y * y * y);
    }
    return y;
}

/// Fast zero-division 4-wide SIMD log2(x) for positive finite f32 (< 5e-7 abs err).
/// Range-reduces mantissa into [sqrt(0.5), sqrt(2)) and evaluates degree-6 polynomial on (m - 1).
inline fn fastLog2Vec4(x: Vec4) Vec4 {
    const bits: Vec4u = @bitCast(x);
    const adj = bits +% @as(Vec4u, @splat(0x3F800000 - 0x3F3504F3));
    const exp_i: Vec4i = @as(Vec4i, @intCast(adj >> @as(Vec4u, @splat(23)))) - @as(Vec4i, @splat(127));
    const exp_f: Vec4 = @floatFromInt(exp_i);
    const m_bits = (adj & @as(Vec4u, @splat(0x007FFFFF))) +% @as(Vec4u, @splat(0x3F3504F3));
    const m: Vec4 = @bitCast(m_bits);
    const u = m - @as(Vec4, @splat(1.0)); // u in [-0.2929, 0.4142]
    // Estrin's scheme for log2(1 + u) on [-0.293, 0.414] (halves FMA dependency chain, zero fdiv!)
    const c1: Vec4 = @splat(1.4426950408889634);
    const c2: Vec4 = @splat(-0.7213475204444817);
    const c3: Vec4 = @splat(0.4808983469629878);
    const c4: Vec4 = @splat(-0.36067376022224085);
    const c5: Vec4 = @splat(0.28853900817779266);
    const c6: Vec4 = @splat(-0.2404491734814939);
    const c7: Vec4 = @splat(0.2060992915555662);
    const c8: Vec4 = @splat(-0.18033688011112042);
    const uu2 = u * u;
    const uu4 = uu2 * uu2;
    const p0 = c1 + u * c2;
    const p1 = c3 + u * c4;
    const p2 = c5 + u * c6;
    const p3 = c7 + u * c8;
    const poly = u * ((p0 + uu2 * p1) + uu4 * (p2 + uu2 * p3));
    return exp_f + poly;
}

/// Fast 4-wide SIMD exp2(x) for x in [-120, 120] (full f32 precision, < 2e-7 rel err).
inline fn fastExp2Vec4(x: Vec4) Vec4 {
    const xi_f = @round(x);
    const f = x - xi_f; // f in [-0.5, 0.5]
    const xi: Vec4i = @intFromFloat(xi_f);
    const scale_bits: Vec4u = @as(Vec4u, @intCast(xi + @as(Vec4i, @splat(127)))) << @as(Vec4u, @splat(23));
    const scale: Vec4 = @bitCast(scale_bits);
    // Degree-6 Taylor polynomial for 2^f on [-0.5, 0.5] via Estrin's scheme (< 5e-8 error)
    const c0: Vec4 = @splat(1.0);
    const c1: Vec4 = @splat(0.6931471805599453);
    const c2: Vec4 = @splat(0.2402265069591007);
    const c3: Vec4 = @splat(0.05550410866482158);
    const c4: Vec4 = @splat(0.009618129107628477);
    const c5: Vec4 = @splat(0.0013333558146428443);
    const c6: Vec4 = @splat(0.00015403530393381608);
    const ff2 = f * f;
    const ff4 = ff2 * ff2;
    const p0 = c0 + f * c1;
    const p1 = c2 + f * c3;
    const p2 = c4 + f * c5;
    const p = (p0 + ff2 * p1) + ff4 * (p2 + ff2 * c6);
    return p * scale;
}

/// Fast 4-wide SIMD linear-light RGB -> IEC 61966-2-1 sRGB transfer curve (< 5e-7 error).
pub inline fn linearToSrgbVec4(lin_in: Vec4) Vec4 {
    const zero: Vec4 = @splat(0.0);
    const one: Vec4 = @splat(1.0);
    const max_f: Vec4 = @splat(math.floatMax(f32));
    const valid = @abs(lin_in) <= max_f;
    const x = @min(one, @max(zero, @select(f32, valid, lin_in, zero)));
    const thresh: Vec4 = @splat(0.0031308);
    const lin_part = x * @as(Vec4, @splat(12.92));
    // Clamp input to pow >= 0.0031308 so log2 never sees 0 or subnormal
    const x_safe = @max(x, thresh);
    const pow_v = fastExp2Vec4(fastLog2Vec4(x_safe) * @as(Vec4, @splat(1.0 / 2.4)));
    const curve_part = @as(Vec4, @splat(1.055)) * pow_v - @as(Vec4, @splat(0.055));
    const res = @select(f32, x <= thresh, lin_part, curve_part);
    return @min(one, @max(zero, res));
}

/// Fast 4-wide SIMD IEC 61966-2-1 sRGB -> linear-light RGB transfer curve (< 3.8e-7 error).
/// Uses exact linear toe + degree-9 Chebyshev minimax polynomial via Estrin's scheme (zero log2/exp2).
pub inline fn srgbToLinearVec4(srgb_in: Vec4) Vec4 {
    const zero: Vec4 = @splat(0.0);
    const one: Vec4 = @splat(1.0);
    const max_f: Vec4 = @splat(math.floatMax(f32));
    const valid = @abs(srgb_in) <= max_f;
    const x = @min(one, @max(zero, @select(f32, valid, srgb_in, zero)));
    const thresh: Vec4 = @splat(0.04045);
    const lin_part = x * @as(Vec4, @splat(1.0 / 12.92));
    // Degree-9 Chebyshev polynomial for ((x + 0.055) / 1.055)^2.4 on [0.04045, 1.0] (max err 3.71e-7)
    const c0: Vec4 = @splat(0.000847171);
    const c1: Vec4 = @splat(0.035643925);
    const c2: Vec4 = @splat(0.479636790);
    const c3: Vec4 = @splat(0.908618086);
    const c4: Vec4 = @splat(-1.069157662);
    const c5: Vec4 = @splat(1.473531120);
    const c6: Vec4 = @splat(-1.554816625);
    const c7: Vec4 = @splat(1.095447227);
    const c8: Vec4 = @splat(-0.451620190);
    const c9: Vec4 = @splat(0.081870238);
    const x2 = x * x;
    const x4 = x2 * x2;
    const x8 = x4 * x4;
    const p0 = c0 + x * c1;
    const p1 = c2 + x * c3;
    const p2 = c4 + x * c5;
    const p3 = c6 + x * c7;
    const p4 = c8 + x * c9;
    const curve_part = ((p0 + x2 * p1) + x4 * (p2 + x2 * p3)) + x8 * p4;
    return @min(one, @max(zero, @select(f32, x <= thresh, lin_part, curve_part)));
}

/// Fast sin & cos of angle in degrees [0, 360) with full f32 precision (< 2e-7 error).
inline fn fastSinCosDegF32(h_deg: f32) struct { s: f32, c: f32 } {
    // Quadrant index q in 0..4, reduced angle r in [-pi/4, pi/4]
    const qf = @floor(h_deg * (1.0 / 90.0) + 0.5);
    const q: u32 = @intFromFloat(qf);
    const r = (h_deg - qf * 90.0) * @as(f32, @floatCast(DEG_TO_RAD));
    const r2 = r * r;
    const s = r * (1.0 + r2 * (-0.16666667 + r2 * (0.0083333338 + r2 * (-0.0001984127 + r2 * 2.7557319e-6))));
    const c = 1.0 + r2 * (-0.5 + r2 * (0.041666668 + r2 * (-0.0013888889 + r2 * 2.4801587e-5)));
    return switch (q & 3) {
        0 => .{ .s = s, .c = c },
        1 => .{ .s = c, .c = -s },
        2 => .{ .s = -s, .c = -c },
        else => .{ .s = -c, .c = s },
    };
}

// =========================================================================
// Finite / Range Sanitization Helpers
// =========================================================================
inline fn sanitizeUnitF32(x: f32) f32 {
    if (!math.isFinite(x)) return 0.0;
    return @min(1.0, @max(0.0, x));
}

inline fn sanitizeUnitF64(x: f64) f64 {
    if (!math.isFinite(x)) return 0.0;
    return @min(1.0, @max(0.0, x));
}

inline fn sanitizeNonNegF64(x: f64) f64 {
    if (!math.isFinite(x) or x <= 0.0) return 0.0;
    return x;
}

/// Wraps any finite angle in degrees into `[0.0, 360.0)`. Returns `0.0` for NaN/Inf.
pub inline fn wrapHueDeg(h_in: f32) f32 {
    if (h_in >= 0.0 and h_in < 360.0) {
        return if (h_in == 0.0) 0.0 else h_in;
    }
    if (!math.isFinite(h_in)) return 0.0;
    var h = @rem(@as(f64, h_in), 360.0);
    if (h < 0.0) h += 360.0;
    if (h >= 360.0 or h == 0.0) return 0.0;
    const out: f32 = @floatCast(h);
    return if (out >= 360.0 or out == 0.0) 0.0 else out;
}

inline fn wrapHueDegF64(h_in: f64) f64 {
    if (h_in >= 0.0 and h_in < 360.0) {
        return if (h_in == 0.0) 0.0 else h_in;
    }
    if (!math.isFinite(h_in)) return 0.0;
    var h = @rem(h_in, 360.0);
    if (h < 0.0) h += 360.0;
    if (h >= 360.0 or h == 0.0) return 0.0;
    return h;
}

/// Converts a wrapped f64 hue in `[0, 360)` to f32, preventing 359.9999999 from rounding up to 360.0f.
inline fn f64HueToF32(h_in: f64) f32 {
    const out: f32 = @floatCast(h_in);
    return if (!math.isFinite(out) or out < 0.0 or out >= 360.0 or out == 0.0) 0.0 else out;
}

inline fn srgbChanToLinearF64(c: f32) f64 {
    const x = sanitizeUnitF64(@as(f64, c));
    return if (x <= 0.04045) x / 12.92 else math.pow(f64, (x + 0.055) / 1.055, 2.4);
}

inline fn linearChanToSrgbF32(c: f64) f32 {
    const x = sanitizeUnitF64(c);
    if (x <= 0.0031308) return @floatCast(x * 12.92);
    if (x >= 1.0 - 1e-12) return 1.0;
    const s = 1.055 * math.pow(f64, x, 1.0 / 2.4) - 0.055;
    return sanitizeUnitF32(@floatCast(s));
}

// =========================================================================
// Exact Björn Ottosson Oklab <-> Linear sRGB Matrix Math (f64 internal)
// =========================================================================
const LinRgb = struct { r: f64, g: f64, b: f64 };

inline fn oklabToLinearRaw(L: f64, a: f64, b: f64) LinRgb {
    const l_ = L + 0.3963377774 * a + 0.2158037573 * b;
    const m_ = L - 0.1055613458 * a - 0.0638541728 * b;
    const s_ = L - 0.0894841775 * a - 1.2914855480 * b;

    const l = l_ * l_ * l_;
    const m = m_ * m_ * m_;
    const s = s_ * s_ * s_;

    return .{
        .r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
        .g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
        .b = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
    };
}

inline fn inSrgbGamut(rgb: LinRgb) bool {
    return rgb.r >= 0.0 and rgb.r <= 1.0 and
        rgb.g >= 0.0 and rgb.g <= 1.0 and
        rgb.b >= 0.0 and rgb.b <= 1.0;
}

/// Computes maximum saturation S = C/L for unit chroma direction (a_, b_) where
/// one linear sRGB channel reaches 0, using Ottosson's polynomial + Halley steps.
fn computeMaxSaturation(a_: f64, b_: f64) f64 {
    var k0: f64 = undefined;
    var k1: f64 = undefined;
    var k2: f64 = undefined;
    var k3: f64 = undefined;
    var k4: f64 = undefined;
    var wl: f64 = undefined;
    var wm: f64 = undefined;
    var ws: f64 = undefined;

    if (-1.88170328 * a_ - 0.80936493 * b_ > 1.0) {
        // Red component hits 0 first
        k0 = 1.19086277;
        k1 = 1.76576728;
        k2 = 0.59662641;
        k3 = 0.75515197;
        k4 = 0.56771245;
        wl = 4.0767416621;
        wm = -3.3077115913;
        ws = 0.2309699292;
    } else if (1.81444104 * a_ - 1.19445276 * b_ > 1.0) {
        // Green component hits 0 first
        k0 = 0.73956515;
        k1 = -0.45954404;
        k2 = 0.08285427;
        k3 = 0.12541070;
        k4 = 0.14503204;
        wl = -1.2684380046;
        wm = 2.6097574011;
        ws = -0.3413193965;
    } else {
        // Blue component hits 0 first
        k0 = 1.35733652;
        k1 = -0.00915799;
        k2 = -1.15130210;
        k3 = -0.50559606;
        k4 = 0.00692167;
        wl = -0.0041960863;
        wm = -0.7034186147;
        ws = 1.7076147010;
    }

    var S = k0 + k1 * a_ + k2 * b_ + k3 * a_ * a_ + k4 * a_ * b_;

    const k_l = 0.3963377774 * a_ + 0.2158037573 * b_;
    const k_m = -0.1055613458 * a_ - 0.0638541728 * b_;
    const k_s = -0.0894841775 * a_ - 1.2914855480 * b_;

    // Two Halley's method iterations achieve full f64 precision
    inline for (0..2) |_| {
        const l_ = 1.0 + S * k_l;
        const m_ = 1.0 + S * k_m;
        const s_ = 1.0 + S * k_s;

        const l = l_ * l_ * l_;
        const m = m_ * m_ * m_;
        const s = s_ * s_ * s_;

        const l_dS = 3.0 * k_l * l_ * l_;
        const m_dS = 3.0 * k_m * m_ * m_;
        const s_dS = 3.0 * k_s * s_ * s_;

        const l_dS2 = 6.0 * k_l * k_l * l_;
        const m_dS2 = 6.0 * k_m * k_m * m_;
        const s_dS2 = 6.0 * k_s * k_s * s_;

        const f = wl * l + wm * m + ws * s;
        const f1 = wl * l_dS + wm * m_dS + ws * s_dS;
        const f2 = wl * l_dS2 + wm * m_dS2 + ws * s_dS2;

        const denom = f1 * f1 - 0.5 * f * f2;
        if (@abs(denom) > 1e-18) {
            S = S - f * f1 / denom;
        }
    }

    return @max(0.0, S);
}

const Cusp = struct { l: f64, c: f64, s: f64 };

fn findCusp(a_: f64, b_: f64) Cusp {
    const S_cusp = computeMaxSaturation(a_, b_);
    const rgb_at_max = oklabToLinearRaw(1.0, S_cusp * a_, S_cusp * b_);
    const max_chan = @max(rgb_at_max.r, @max(rgb_at_max.g, rgb_at_max.b));
    if (max_chan <= 0.0 or !math.isFinite(max_chan)) {
        return .{ .l = 0.5, .c = 0.0, .s = 0.0 };
    }
    const L_cusp = math.cbrt(1.0 / max_chan);
    const C_cusp = L_cusp * S_cusp;
    return .{ .l = L_cusp, .c = C_cusp, .s = S_cusp };
}

const MaxChromaRes = struct { c_max: f64, rgb: LinRgb };

/// Finds exact maximum in-gamut chroma C_max(L, a_, b_) and its linear RGB at constant
/// lightness L using a precomputed gamut cusp (eliminates duplicate trig/cusp/matrix work).
fn findMaxChromaAndRgbWithCusp(L: f64, a_: f64, b_: f64, cusp: Cusp) MaxChromaRes {
    if (L <= 0.0) return .{ .c_max = 0.0, .rgb = .{ .r = 0.0, .g = 0.0, .b = 0.0 } };
    if (L >= 1.0) return .{ .c_max = 0.0, .rgb = .{ .r = 1.0, .g = 1.0, .b = 1.0 } };

    // Lower gamut boundary: min(r,g,b) = 0 is scale-invariant (exact straight ray!)
    if (L <= cusp.l) {
        const c_exact = @max(0.0, L * cusp.s);
        return .{ .c_max = c_exact, .rgb = oklabToLinearRaw(L, c_exact * a_, c_exact * b_) };
    }

    // Upper gamut boundary: max(r,g,b) = 1.0 (curved cubic surface)
    // Start from the linear chord connecting (L_cusp, C_cusp) to (1.0, 0.0)
    const denom_l = 1.0 - cusp.l;
    if (denom_l <= 1e-12) {
        const y = L * L * L;
        return .{ .c_max = 0.0, .rgb = .{ .r = y, .g = y, .b = y } };
    }
    var t = cusp.c * (1.0 - L) / denom_l;

    const k_l = 0.3963377774 * a_ + 0.2158037573 * b_;
    const k_m = -0.1055613458 * a_ - 0.0638541728 * b_;
    const k_s = -0.0894841775 * a_ - 1.2914855480 * b_;

    // 3 Halley steps along constant-L ray (dL = 0, dC = 1)
    inline for (0..3) |_| {
        const l_ = L + t * k_l;
        const m_ = L + t * k_m;
        const s_ = L + t * k_s;

        const l = l_ * l_ * l_;
        const m = m_ * m_ * m_;
        const s = s_ * s_ * s_;

        const ldt = 3.0 * k_l * l_ * l_;
        const mdt = 3.0 * k_m * m_ * m_;
        const sdt = 3.0 * k_s * s_ * s_;

        const ldt2 = 6.0 * k_l * k_l * l_;
        const mdt2 = 6.0 * k_m * k_m * m_;
        const sdt2 = 6.0 * k_s * k_s * s_;

        const r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s - 1.0;
        const r1 = 4.0767416621 * ldt - 3.3077115913 * mdt + 0.2309699292 * sdt;
        const r2 = 4.0767416621 * ldt2 - 3.3077115913 * mdt2 + 0.2309699292 * sdt2;
        const dr = r1 * r1 - 0.5 * r * r2;
        const u_r = if (@abs(dr) > 1e-18) r1 / dr else -1.0;
        const t_r = if (u_r >= 0.0) -r * u_r else math.floatMax(f64);

        const g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s - 1.0;
        const g1 = -1.2684380046 * ldt + 2.6097574011 * mdt - 0.3413193965 * sdt;
        const g2 = -1.2684380046 * ldt2 + 2.6097574011 * mdt2 - 0.3413193965 * sdt2;
        const dg = g1 * g1 - 0.5 * g * g2;
        const u_g = if (@abs(dg) > 1e-18) g1 / dg else -1.0;
        const t_g = if (u_g >= 0.0) -g * u_g else math.floatMax(f64);

        const b = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s - 1.0;
        const b1 = -0.0041960863 * ldt - 0.7034186147 * mdt + 1.7076147010 * sdt;
        const b2 = -0.0041960863 * ldt2 - 0.7034186147 * mdt2 + 1.7076147010 * sdt2;
        const db = b1 * b1 - 0.5 * b * b2;
        const u_b = if (@abs(db) > 1e-18) b1 / db else -1.0;
        const t_b = if (u_b >= 0.0) -b * u_b else math.floatMax(f64);

        const delta = @min(t_r, @min(t_g, t_b));
        if (delta < 1e6 and math.isFinite(delta)) {
            t = @max(0.0, t + delta);
        }
    }

    // Safety fallback guard for extreme cusp-corner numerical edge cases:
    // verify the boundary point is within tolerance, else tighten with bisection.
    const check = oklabToLinearRaw(L, t * a_, t * b_);
    if (!math.isFinite(t) or check.r < -1e-6 or check.g < -1e-6 or check.b < -1e-6 or
        check.r > 1.0 + 1e-6 or check.g > 1.0 + 1e-6 or check.b > 1.0 + 1e-6)
    {
        var lo: f64 = 0.0;
        var hi: f64 = @min(@max(cusp.c, 0.5), 1.0);
        for (0..32) |_| {
            const mid = 0.5 * (lo + hi);
            const rgb = oklabToLinearRaw(L, mid * a_, mid * b_);
            if (inSrgbGamut(rgb)) {
                lo = mid;
            } else {
                hi = mid;
            }
        }
        return .{ .c_max = lo, .rgb = oklabToLinearRaw(L, lo * a_, lo * b_) };
    }

    const c_out = @max(0.0, t);
    return .{ .c_max = c_out, .rgb = check };
}

/// Finds exact maximum in-gamut chroma C_max(L, a_, b_) at constant lightness L
/// and unit hue vector (a_, b_).
inline fn findMaxChromaConstantL(L: f64, a_: f64, b_: f64) f64 {
    if (L <= 0.0 or L >= 1.0) return 0.0;
    return findMaxChromaAndRgbWithCusp(L, a_, b_, findCusp(a_, b_)).c_max;
}

inline fn clipToLinearRawWithHue(L: f64, C: f64, a_: f64, b_: f64, cusp: Cusp) LinRgb {
    if (L <= 0.0) return .{ .r = 0.0, .g = 0.0, .b = 0.0 };
    if (L >= 1.0) return .{ .r = 1.0, .g = 1.0, .b = 1.0 };
    if (C <= 0.0) {
        const y = L * L * L;
        return .{ .r = y, .g = y, .b = y };
    }
    const raw = oklabToLinearRaw(L, C * a_, C * b_);
    if (inSrgbGamut(raw)) return raw;
    const res = findMaxChromaAndRgbWithCusp(L, a_, b_, cusp);
    if (C >= res.c_max) return res.rgb;
    return oklabToLinearRaw(L, C * a_, C * b_);
}

// =========================================================================
// Public OKLCH Core API
// =========================================================================

/// Analytic + Halley-Newton sRGB gamut intersection.
/// Strictly preserves perceptual lightness `L` and hue `H` while clamping
/// chroma `C` onto the exact sRGB boundary (zero shifted hues).
pub fn gamutClip(oklch_in: Oklch) Oklch {
    const L = sanitizeUnitF64(@as(f64, oklch_in.l));
    const C = sanitizeNonNegF64(@as(f64, oklch_in.c));
    const H = wrapHueDeg(oklch_in.h);
    const A = sanitizeUnitF32(oklch_in.a);

    if (L <= 0.0) return .{ .l = 0.0, .c = 0.0, .h = H, .a = A };
    if (L >= 1.0) return .{ .l = 1.0, .c = 0.0, .h = H, .a = A };
    if (C <= 0.0) return .{ .l = @floatCast(L), .c = 0.0, .h = H, .a = A };

    const h_rad = @as(f64, H) * DEG_TO_RAD;
    const a_ = @cos(h_rad);
    const b_ = @sin(h_rad);

    // Fast path: already strictly inside linear sRGB cube [0, 1]^3
    const raw = oklabToLinearRaw(L, C * a_, C * b_);
    if (inSrgbGamut(raw)) {
        return .{ .l = @floatCast(L), .c = @floatCast(C), .h = H, .a = A };
    }

    const c_max = findMaxChromaConstantL(L, a_, b_);
    const c_clamped = @min(C, c_max);
    return .{
        .l = @floatCast(L),
        .c = @floatCast(c_clamped),
        .h = H,
        .a = A,
    };
}

/// Fast SIMD f32 Oklab -> Linear sRGB (4-wide NEON, lane 3 unused).
inline fn oklabToLinearVec4(L: f32, a: f32, b: f32) Vec4 {
    const l_ = L + 0.3963377774 * a + 0.2158037573 * b;
    const m_ = L - 0.1055613458 * a - 0.0638541728 * b;
    const s_ = L - 0.0894841775 * a - 1.2914855480 * b;

    const lms_ = Vec4{ l_, m_, s_, 0.0 };
    const lms = lms_ * lms_ * lms_;

    const col_l = Vec4{ 4.0767416621, -1.2684380046, -0.0041960863, 0.0 };
    const col_m = Vec4{ -3.3077115913, 2.6097574011, -0.7034186147, 0.0 };
    const col_s = Vec4{ 0.2309699292, -0.3413193965, 1.7076147010, 0.0 };

    return col_l * @as(Vec4, @splat(lms[0])) +
        col_m * @as(Vec4, @splat(lms[1])) +
        col_s * @as(Vec4, @splat(lms[2]));
}

inline fn inSrgbGamutVec4(rgb: Vec4) bool {
    return rgb[0] >= -1e-6 and rgb[0] <= 1.0 + 1e-6 and
        rgb[1] >= -1e-6 and rgb[1] <= 1.0 + 1e-6 and
        rgb[2] >= -1e-6 and rgb[2] <= 1.0 + 1e-6;
}

fn computeMaxSaturationF32(a_: f32, b_: f32) f32 {
    var k0: f32 = undefined;
    var k1: f32 = undefined;
    var k2: f32 = undefined;
    var k3: f32 = undefined;
    var k4: f32 = undefined;
    var wl: f32 = undefined;
    var wm: f32 = undefined;
    var ws: f32 = undefined;

    if (-1.88170328 * a_ - 0.80936493 * b_ > 1.0) {
        k0 = 1.19086277;
        k1 = 1.76576728;
        k2 = 0.59662641;
        k3 = 0.75515197;
        k4 = 0.56771245;
        wl = 4.0767416621;
        wm = -3.3077115913;
        ws = 0.2309699292;
    } else if (1.81444104 * a_ - 1.19445276 * b_ > 1.0) {
        k0 = 0.73956515;
        k1 = -0.45954404;
        k2 = 0.08285427;
        k3 = 0.12541070;
        k4 = 0.14503204;
        wl = -1.2684380046;
        wm = 2.6097574011;
        ws = -0.3413193965;
    } else {
        k0 = 1.35733652;
        k1 = -0.00915799;
        k2 = -1.15130210;
        k3 = -0.50559606;
        k4 = 0.00692167;
        wl = -0.0041960863;
        wm = -0.7034186147;
        ws = 1.7076147010;
    }

    var S = k0 + k1 * a_ + k2 * b_ + k3 * a_ * a_ + k4 * a_ * b_;

    const k_lms = Vec4{
        0.3963377774 * a_ + 0.2158037573 * b_,
        -0.1055613458 * a_ - 0.0638541728 * b_,
        -0.0894841775 * a_ - 1.2914855480 * b_,
        0.0,
    };
    const w_lms = Vec4{ wl, wm, ws, 0.0 };
    const one_v: Vec4 = @splat(1.0);
    const three_k = @as(Vec4, @splat(3.0)) * k_lms;
    const six_k2 = @as(Vec4, @splat(6.0)) * k_lms * k_lms;

    // 1 Halley step achieves full f32 precision (cubic convergence from ~1e-3 -> ~1e-9)
    const lms_ = one_v + @as(Vec4, @splat(S)) * k_lms;
    const lms2 = lms_ * lms_;
    const lms = lms2 * lms_;
    const lms_dS = three_k * lms2;
    const lms_dS2 = six_k2 * lms_;

    const f = @reduce(.Add, w_lms * lms);
    const f1 = @reduce(.Add, w_lms * lms_dS);
    const f2 = @reduce(.Add, w_lms * lms_dS2);
    const denom = f1 * f1 - 0.5 * f * f2;
    if (@abs(denom) > 1e-18) {
        S = S - f * f1 / denom;
    }
    return @max(0.0, S);
}

const CuspF32 = struct { l: f32, c: f32, s: f32 };

inline fn findCuspF32(a_: f32, b_: f32) CuspF32 {
    const S_cusp = computeMaxSaturationF32(a_, b_);
    const rgb_at_max = oklabToLinearVec4(1.0, S_cusp * a_, S_cusp * b_);
    const max_chan = @max(rgb_at_max[0], @max(rgb_at_max[1], rgb_at_max[2]));
    if (max_chan <= 0.0 or !math.isFinite(max_chan)) {
        return .{ .l = 0.5, .c = 0.0, .s = 0.0 };
    }
    const L_cusp = fastInvCbrtF32(max_chan);
    const C_cusp = L_cusp * S_cusp;
    return .{ .l = L_cusp, .c = C_cusp, .s = S_cusp };
}

fn findMaxChromaAndRgbF32(L: f32, a_: f32, b_: f32, cusp: CuspF32) struct { c_max: f32, rgb: Vec4 } {
    if (L <= 0.0) return .{ .c_max = 0.0, .rgb = @splat(0.0) };
    if (L >= 1.0) return .{ .c_max = 0.0, .rgb = .{ 1.0, 1.0, 1.0, 0.0 } };

    if (L <= cusp.l) {
        const c_exact = @max(0.0, L * cusp.s);
        return .{ .c_max = c_exact, .rgb = oklabToLinearVec4(L, c_exact * a_, c_exact * b_) };
    }

    const denom_l = 1.0 - cusp.l;
    if (denom_l <= 1e-6) {
        const y = L * L * L;
        return .{ .c_max = 0.0, .rgb = .{ y, y, y, 0.0 } };
    }
    var t = cusp.c * (1.0 - L) / denom_l;

    const k_lms = Vec4{
        0.3963377774 * a_ + 0.2158037573 * b_,
        -0.1055613458 * a_ - 0.0638541728 * b_,
        -0.0894841775 * a_ - 1.2914855480 * b_,
        0.0,
    };
    const col_l = Vec4{ 4.0767416621, -1.2684380046, -0.0041960863, 0.0 };
    const col_m = Vec4{ -3.3077115913, 2.6097574011, -0.7034186147, 0.0 };
    const col_s = Vec4{ 0.2309699292, -0.3413193965, 1.7076147010, 0.0 };
    const L_v: Vec4 = @splat(L);
    const three_k = @as(Vec4, @splat(3.0)) * k_lms;
    const six_k2 = @as(Vec4, @splat(6.0)) * k_lms * k_lms;
    const one_v = Vec4{ 1.0, 1.0, 1.0, 0.0 };
    const half_v: Vec4 = @splat(0.5);
    const zero_v: Vec4 = @splat(0.0);
    const eps_v: Vec4 = @splat(1e-12);
    const big_v: Vec4 = @splat(math.floatMax(f32));

    // 2 SIMD Halley steps solve all 3 RGB channels in parallel (~1e-7 accuracy)
    inline for (0..2) |_| {
        const lms_ = L_v + @as(Vec4, @splat(t)) * k_lms;
        const lms2 = lms_ * lms_;
        const lms = lms2 * lms_;
        const ldt = three_k * lms2;
        const ldt2 = six_k2 * lms_;

        const rgb = col_l * @as(Vec4, @splat(lms[0])) +
            col_m * @as(Vec4, @splat(lms[1])) +
            col_s * @as(Vec4, @splat(lms[2])) - one_v;
        const rgb1 = col_l * @as(Vec4, @splat(ldt[0])) +
            col_m * @as(Vec4, @splat(ldt[1])) +
            col_s * @as(Vec4, @splat(ldt[2]));
        const rgb2 = col_l * @as(Vec4, @splat(ldt2[0])) +
            col_m * @as(Vec4, @splat(ldt2[1])) +
            col_s * @as(Vec4, @splat(ldt2[2]));

        const d = rgb1 * rgb1 - half_v * rgb * rgb2;
        const safe_d = @select(f32, @abs(d) > eps_v, d, one_v);
        const u = rgb1 / safe_d;
        const valid = (@abs(d) > eps_v) & (u >= zero_v);
        const t_step = @select(f32, valid, -rgb * u, big_v);

        const delta = @min(t_step[0], @min(t_step[1], t_step[2]));
        if (delta < 1e6 and math.isFinite(delta)) {
            t = @max(0.0, t + delta);
        }
    }

    const check = oklabToLinearVec4(L, t * a_, t * b_);
    if (!math.isFinite(t) or check[0] < -1e-4 or check[1] < -1e-4 or check[2] < -1e-4 or
        check[0] > 1.0 + 1e-4 or check[1] > 1.0 + 1e-4 or check[2] > 1.0 + 1e-4)
    {
        // Rare cusp-corner fallback: exact f64 solver
        const res64 = findMaxChromaAndRgbWithCusp(@as(f64, L), @as(f64, a_), @as(f64, b_), findCusp(@as(f64, a_), @as(f64, b_)));
        return .{
            .c_max = @floatCast(res64.c_max),
            .rgb = .{ @floatCast(res64.rgb.r), @floatCast(res64.rgb.g), @floatCast(res64.rgb.b), 0.0 },
        };
    }

    return .{ .c_max = @max(0.0, t), .rgb = check };
}

/// Fast SIMD helper returning gamut-clipped linear RGB in Vec4 in a single pass.
inline fn clipToLinearVec4(oklch_in: Oklch) struct { rgb: Vec4, a: f32 } {
    const L = sanitizeUnitF32(oklch_in.l);
    const C: f32 = if (!math.isFinite(oklch_in.c) or oklch_in.c <= 0.0) 0.0 else oklch_in.c;
    const A = sanitizeUnitF32(oklch_in.a);

    if (L <= 0.0) return .{ .rgb = @splat(0.0), .a = A };
    if (L >= 1.0) return .{ .rgb = .{ 1.0, 1.0, 1.0, 0.0 }, .a = A };
    if (C <= 0.0) {
        const y = L * L * L;
        return .{ .rgb = .{ y, y, y, 0.0 }, .a = A };
    }

    const H = wrapHueDeg(oklch_in.h);
    const sc = fastSinCosDegF32(H);
    const a_ = sc.c;
    const b_ = sc.s;

    const raw = oklabToLinearVec4(L, C * a_, C * b_);
    if (inSrgbGamutVec4(raw)) {
        return .{ .rgb = raw, .a = A };
    }

    const res = findMaxChromaAndRgbF32(L, a_, b_, findCuspF32(a_, b_));
    if (C >= res.c_max) {
        return .{ .rgb = res.rgb, .a = A };
    }
    return .{ .rgb = raw, .a = A };
}

/// Converts OKLCH to gamut-clipped linear-light sRGB RGBA in `[0.0, 1.0]`.
pub fn oklchToLinearSrgb(oklch_in: Oklch) Color4 {
    const res = clipToLinearVec4(oklch_in);
    const zero: Vec4 = @splat(0.0);
    const one: Vec4 = @splat(1.0);
    const valid = (res.rgb == res.rgb);
    const c = @min(one, @max(zero, @select(f32, valid, res.rgb, zero)));
    return .{
        .r = c[0],
        .g = c[1],
        .b = c[2],
        .a = res.a,
    };
}

/// Converts OKLCH to gamut-clipped IEC 61966-2-1 sRGB RGBA in `[0.0, 1.0]`.
pub fn oklchToSrgb(oklch_in: Oklch) Color4 {
    const res = clipToLinearVec4(oklch_in);
    const srgb = linearToSrgbVec4(res.rgb);
    return .{
        .r = srgb[0],
        .g = srgb[1],
        .b = srgb[2],
        .a = res.a,
    };
}

/// Exact inverse conversion from sRGB RGBA to OKLCH (achromatic `c < 1e-6` yields `c=0, h=0`).
pub fn srgbToOklch(c: Color4) Oklch {
    const lin = srgbToLinearVec4(.{ c.r, c.g, c.b, 0.0 });
    const r = lin[0];
    const g = lin[1];
    const b = lin[2];

    const col_r = Vec4{ 0.4122214708, 0.2119034982, 0.0883024619, 0.0 };
    const col_g = Vec4{ 0.5363325363, 0.6806995451, 0.2817188376, 0.0 };
    const col_b = Vec4{ 0.0514459929, 0.1073969566, 0.6299787005, 0.0 };
    const lms = @max(@as(Vec4, @splat(0.0)), col_r * @as(Vec4, @splat(r)) + col_g * @as(Vec4, @splat(g)) + col_b * @as(Vec4, @splat(b)));

    const lms_ = fastCbrtVec4(lms);
    const l_ = lms_[0];
    const m_ = lms_[1];
    const s_ = lms_[2];

    const L = sanitizeUnitF32(0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_);
    const a_lab = 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_;
    const b_lab = 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_;

    const C = @sqrt(a_lab * a_lab + b_lab * b_lab);
    const alpha = sanitizeUnitF32(c.a);

    if (C < @as(f32, @floatCast(ACHROMATIC_EPS))) {
        return .{ .l = L, .c = 0.0, .h = 0.0, .a = alpha };
    }

    const H = wrapHueDeg(math.atan2(b_lab, a_lab) * @as(f32, @floatCast(RAD_TO_DEG)));
    return .{
        .l = L,
        .c = C,
        .h = H,
        .a = alpha,
    };
}

// =========================================================================
// Perceptual Hue Interpolation (CSS Color 4 + Powerless Achromatic Hues)
// =========================================================================

pub fn oklchLerp(a: Oklch, b: Oklch, t_in: f32, mode: HueInterp) Oklch {
    const t: f64 = sanitizeUnitF64(@as(f64, t_in));

    const l1 = sanitizeUnitF64(@as(f64, a.l));
    const l2 = sanitizeUnitF64(@as(f64, b.l));
    const c1 = sanitizeNonNegF64(@as(f64, a.c));
    const c2 = sanitizeNonNegF64(@as(f64, b.c));
    const a1 = sanitizeUnitF64(@as(f64, a.a));
    const a2 = sanitizeUnitF64(@as(f64, b.a));

    const h1 = wrapHueDegF64(@as(f64, a.h));
    const h2 = wrapHueDegF64(@as(f64, b.h));

    const a_achromatic = c1 < ACHROMATIC_EPS;
    const b_achromatic = c2 < ACHROMATIC_EPS;

    var h_out: f64 = 0.0;
    if (a_achromatic and b_achromatic) {
        h_out = 0.0;
    } else if (a_achromatic) {
        // Gray -> chromatic: adopt target hue immediately (no rainbow sweep!)
        h_out = h2;
    } else if (b_achromatic) {
        // Chromatic -> gray: hold source hue as chroma fades to 0
        h_out = h1;
    } else {
        var dh = h2 - h1;
        switch (mode) {
            .shortest => {
                if (dh > 180.0) {
                    dh -= 360.0;
                } else if (dh < -180.0) {
                    dh += 360.0;
                }
            },
            .longest => {
                if (dh > 0.0 and dh < 180.0) {
                    dh -= 360.0;
                } else if (dh > -180.0 and dh <= 0.0) {
                    dh += 360.0;
                }
            },
            .increasing => {
                if (dh < 0.0) dh += 360.0;
            },
            .decreasing => {
                if (dh > 0.0) dh -= 360.0;
            },
        }
        h_out = wrapHueDegF64(h1 + dh * t);
    }

    const l_out = sanitizeUnitF64(l1 + (l2 - l1) * t);
    const c_out = @max(0.0, c1 + (c2 - c1) * t);
    const alpha_out = sanitizeUnitF64(a1 + (a2 - a1) * t);

    return .{
        .l = @floatCast(l_out),
        .c = if (c_out < ACHROMATIC_EPS) 0.0 else @floatCast(c_out),
        .h = if (c_out < ACHROMATIC_EPS) 0.0 else f64HueToF32(h_out),
        .a = @floatCast(alpha_out),
    };
}

/// Convenience sRGB -> OKLCH shortest-arc interpolation -> gamut-clipped sRGB.
pub fn colorLerp(a: Color4, b: Color4, t: f32) Color4 {
    const oa = srgbToOklch(a);
    const ob = srgbToOklch(b);
    const mixed = oklchLerp(oa, ob, t, .shortest);
    return oklchToSrgb(mixed);
}

// =========================================================================
// Exact WCAG 2.1 & APCA-W3 (0.0.98G-4g) Contrast Engine + L-Axis Solver
// =========================================================================

pub inline fn relativeLuminance(c: Color4) f64 {
    const r = srgbChanToLinearF64(c.r);
    const g = srgbChanToLinearF64(c.g);
    const b = srgbChanToLinearF64(c.b);
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

/// Exact WCAG 2.1 contrast ratio in `[1.0, 21.0]`.
pub fn contrastWcag(fg: Color4, bg: Color4) f32 {
    const y1 = relativeLuminance(fg);
    const y2 = relativeLuminance(bg);
    const hi = @max(y1, y2);
    const lo = @min(y1, y2);
    const ratio = (hi + 0.05) / (lo + 0.05);
    return @floatCast(@min(21.0, @max(1.0, ratio)));
}

/// Exact APCA-W3 (0.0.98G-4g) Accessible Perceptual Contrast Algorithm.
/// Returns signed Lc in `[-107.88, +106.04]`:
///   - Positive Lc: dark text on light background (BoW)
///   - Negative Lc: light text on dark background (WoB)
pub fn contrastApca(text: Color4, bg: Color4) f32 {
    const main_trc: f64 = 2.4;
    const s_rco: f64 = 0.2126729;
    const s_gco: f64 = 0.7151522;
    const s_bco: f64 = 0.0721750;

    const blk_thrs: f64 = 0.022;
    const blk_clmp: f64 = 1.414;
    const delta_y_min: f64 = 0.0005;

    const norm_bg: f64 = 0.56;
    const norm_txt: f64 = 0.57;
    const rev_txt: f64 = 0.62;
    const rev_bg: f64 = 0.65;

    const scale_bow: f64 = 1.14;
    const scale_wob: f64 = 1.14;
    const lo_clip: f64 = 0.1;
    const lo_bow_offset: f64 = 0.027;
    const lo_wob_offset: f64 = 0.027;

    const tr = sanitizeUnitF64(@as(f64, text.r));
    const tg = sanitizeUnitF64(@as(f64, text.g));
    const tb = sanitizeUnitF64(@as(f64, text.b));

    const br = sanitizeUnitF64(@as(f64, bg.r));
    const bg_g = sanitizeUnitF64(@as(f64, bg.g));
    const bb = sanitizeUnitF64(@as(f64, bg.b));

    var y_txt = s_rco * math.pow(f64, tr, main_trc) +
        s_gco * math.pow(f64, tg, main_trc) +
        s_bco * math.pow(f64, tb, main_trc);

    var y_bg = s_rco * math.pow(f64, br, main_trc) +
        s_gco * math.pow(f64, bg_g, main_trc) +
        s_bco * math.pow(f64, bb, main_trc);

    // Soft black clamp
    if (y_txt < blk_thrs) y_txt += math.pow(f64, blk_thrs - y_txt, blk_clmp);
    if (y_bg < blk_thrs) y_bg += math.pow(f64, blk_thrs - y_bg, blk_clmp);

    if (@abs(y_bg - y_txt) < delta_y_min) return 0.0;

    if (y_bg > y_txt) {
        // Normal polarity: dark text on light background -> positive Lc
        const sapc = (math.pow(f64, y_bg, norm_bg) - math.pow(f64, y_txt, norm_txt)) * scale_bow;
        if (sapc < lo_clip) return 0.0;
        return @floatCast((sapc - lo_bow_offset) * 100.0);
    } else {
        // Reverse polarity: light text on dark background -> negative Lc
        const sapc = (math.pow(f64, y_bg, rev_bg) - math.pow(f64, y_txt, rev_txt)) * scale_wob;
        if (sapc > -lo_clip) return 0.0;
        return @floatCast((sapc + lo_wob_offset) * 100.0);
    }
}

inline fn contrastFromLinearY(y1: f64, y2: f64) f64 {
    const hi = @max(y1, y2);
    const lo = @min(y1, y2);
    return (hi + 0.05) / (lo + 0.05);
}

inline fn linearRgbLuminance(rgb: LinRgb) f64 {
    return 0.2126 * sanitizeUnitF64(rgb.r) +
        0.7152 * sanitizeUnitF64(rgb.g) +
        0.0722 * sanitizeUnitF64(rgb.b);
}

fn searchLighter(fg: Oklch, y_bg: f64, target: f64, a_: f64, b_: f64, cusp: Cusp) Oklch {
    const C: f64 = @as(f64, fg.c);
    var lo: f64 = @as(f64, fg.l);
    var hi: f64 = 1.0;
    for (0..26) |_| {
        const mid = 0.5 * (lo + hi);
        const rgb = clipToLinearRawWithHue(mid, C, a_, b_, cusp);
        if (contrastFromLinearY(linearRgbLuminance(rgb), y_bg) >= target) {
            hi = mid;
        } else {
            lo = mid;
        }
    }
    const res = findMaxChromaAndRgbWithCusp(hi, a_, b_, cusp);
    return .{
        .l = @floatCast(hi),
        .c = @floatCast(@min(C, res.c_max)),
        .h = fg.h,
        .a = fg.a,
    };
}

fn searchDarker(fg: Oklch, y_bg: f64, target: f64, a_: f64, b_: f64, cusp: Cusp) Oklch {
    const C: f64 = @as(f64, fg.c);
    var lo: f64 = 0.0;
    var hi: f64 = @as(f64, fg.l);
    for (0..26) |_| {
        const mid = 0.5 * (lo + hi);
        const rgb = clipToLinearRawWithHue(mid, C, a_, b_, cusp);
        if (contrastFromLinearY(linearRgbLuminance(rgb), y_bg) >= target) {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    const res = findMaxChromaAndRgbWithCusp(lo, a_, b_, cusp);
    return .{
        .l = @floatCast(lo),
        .c = @floatCast(@min(C, res.c_max)),
        .h = fg.h,
        .a = fg.a,
    };
}

/// Binary-searches lightness `L` along the OKLCH axis to guarantee WCAG contrast
/// `>= min_wcag_ratio` against `bg` while preserving hue `H` and chroma `C`.
pub fn ensureContrast(fg_in: Oklch, bg: Color4, min_wcag_ratio: f32) Oklch {
    const fg = gamutClip(fg_in);
    if (!math.isFinite(min_wcag_ratio) or min_wcag_ratio <= 1.0) return fg;
    const target_f64: f64 = @min(21.0, @as(f64, min_wcag_ratio));

    const y_bg = relativeLuminance(bg);
    const h_rad = @as(f64, fg.h) * DEG_TO_RAD;
    const a_ = @cos(h_rad);
    const b_ = @sin(h_rad);
    const cusp = findCusp(a_, b_);

    const init_rgb = clipToLinearRawWithHue(@as(f64, fg.l), @as(f64, fg.c), a_, b_, cusp);
    if (contrastFromLinearY(linearRgbLuminance(init_rgb), y_bg) >= target_f64) return fg;

    const max_light = (1.0 + 0.05) / (y_bg + 0.05);
    const max_dark = (y_bg + 0.05) / 0.05;

    const can_light = max_light >= target_f64;
    const can_dark = max_dark >= target_f64;

    if (can_light and can_dark) {
        const sol_light = searchLighter(fg, y_bg, target_f64, a_, b_, cusp);
        const sol_dark = searchDarker(fg, y_bg, target_f64, a_, b_, cusp);
        const d_light = @abs(sol_light.l - fg.l);
        const d_dark = @abs(sol_dark.l - fg.l);
        return if (d_light <= d_dark) sol_light else sol_dark;
    } else if (can_light) {
        return searchLighter(fg, y_bg, target_f64, a_, b_, cusp);
    } else if (can_dark) {
        return searchDarker(fg, y_bg, target_f64, a_, b_, cusp);
    } else {
        // Target exceeds physical gamut limit against mid-gray bg: return max-contrast endpoint
        return if (max_light >= max_dark)
            .{ .l = 1.0, .c = 0.0, .h = fg.h, .a = fg.a }
        else
            .{ .l = 0.0, .c = 0.0, .h = fg.h, .a = fg.a };
    }
}

// =========================================================================
// Perceptual 11-Step Tonal Ramp & Harmonious UI Palette Generator
// =========================================================================

const RAMP_L = [11]f32{
    0.975, // 50
    0.935, // 100
    0.865, // 200
    0.775, // 300
    0.675, // 400
    0.575, // 500
    0.480, // 600
    0.390, // 700
    0.305, // 800
    0.225, // 900
    0.145, // 950
};

const RAMP_C_SCALE = [11]f32{
    0.16, // 50
    0.32, // 100
    0.54, // 200
    0.76, // 300
    0.94, // 400
    1.00, // 500
    0.96, // 600
    0.86, // 700
    0.72, // 800
    0.55, // 900
    0.36, // 950
};

/// Generates a perceptually uniform 11-step tonal ramp (50..950) with
/// gamut-clipped vivid midtones and strictly monotonic perceptual lightness.
pub fn tonalRamp(hue_deg: f32, chroma_in: f32, out_11: *[11]Color4) void {
    const h = wrapHueDeg(hue_deg);
    const c: f64 = if (!math.isFinite(chroma_in)) 0.15 else @min(0.45, @max(0.0, @as(f64, chroma_in)));
    const h_rad = @as(f64, h) * DEG_TO_RAD;
    const a_ = @cos(h_rad);
    const b_ = @sin(h_rad);
    const cusp = findCusp(a_, b_);

    for (0..11) |i| {
        const rgb = clipToLinearRawWithHue(@as(f64, RAMP_L[i]), c * @as(f64, RAMP_C_SCALE[i]), a_, b_, cusp);
        out_11[i] = .{
            .r = linearChanToSrgbF32(rgb.r),
            .g = linearChanToSrgbF32(rgb.g),
            .b = linearChanToSrgbF32(rgb.b),
            .a = 1.0,
        };
    }
}

/// Ensures an OKLCH token satisfies `min_ratio` against BOTH `surface` and `bg`.
fn ensureDualContrast(fg: Oklch, surface: Color4, bg: Color4, min_ratio: f32) Color4 {
    const step1 = ensureContrast(fg, surface, min_ratio);
    const step2 = ensureContrast(step1, bg, min_ratio);
    // If step2 moved back across surface threshold (rare), re-check against the harder surface
    const c_surf = contrastWcag(oklchToSrgb(step2), surface);
    const c_bg = contrastWcag(oklchToSrgb(step2), bg);
    if (c_surf >= min_ratio and c_bg >= min_ratio) {
        return oklchToSrgb(step2);
    }
    const y_s = relativeLuminance(surface);
    const y_b = relativeLuminance(bg);
    const y_fg = relativeLuminance(oklchToSrgb(step2));
    // Pick the background closer in luminance to fg (the tighter constraint)
    const harder = if (@abs(y_fg - y_s) <= @abs(y_fg - y_b)) surface else bg;
    return oklchToSrgb(ensureContrast(step2, harder, min_ratio));
}

/// Generates a complete harmonious OKLCH UI palette from a seed hue & chroma.
/// Guarantees WCAG AAA (>= 7:1) for primary/secondary ink and WCAG AA (>= 4.5:1)
/// for muted ink, accents, and semantic status colors on both `surface` and `bg`.
pub fn paletteFromSeed(hue_deg: f32, chroma_in: f32, dark: bool) OklchPalette {
    const h = wrapHueDeg(hue_deg);
    const c: f32 = if (!math.isFinite(chroma_in)) 0.18 else @min(0.37, @max(0.0, chroma_in));
    const neutral_c: f32 = @min(c * 0.14, 0.024);

    // Split-complementary harmonious accent triad + canonical semantic status hues
    const h_secondary = wrapHueDeg(h + 150.0);
    const h_tertiary = wrapHueDeg(h + 210.0);
    const h_success: f32 = 148.0;
    const h_warning: f32 = 82.0;
    const h_danger: f32 = 22.0;
    const status_c: f32 = @max(c * 0.85, 0.16);

    const bg = oklchToSrgb(if (dark)
        .{ .l = 0.14, .c = neutral_c, .h = h, .a = 1.0 }
    else
        .{ .l = 0.965, .c = neutral_c * 0.60, .h = h, .a = 1.0 });

    const surface = oklchToSrgb(if (dark)
        .{ .l = 0.19, .c = neutral_c * 1.15, .h = h, .a = 1.0 }
    else
        .{ .l = 0.992, .c = neutral_c * 0.35, .h = h, .a = 1.0 });

    const elevated = oklchToSrgb(if (dark)
        .{ .l = 0.25, .c = neutral_c * 1.25, .h = h, .a = 1.0 }
    else
        .{ .l = 0.935, .c = neutral_c * 0.85, .h = h, .a = 1.0 });

    const overlay = oklchToSrgb(if (dark)
        .{ .l = 0.08, .c = neutral_c * 0.75, .h = h, .a = 0.72 }
    else
        .{ .l = 0.14, .c = neutral_c * 0.50, .h = h, .a = 0.48 });

    const border = oklchToSrgb(if (dark)
        .{ .l = 0.34, .c = neutral_c * 1.40, .h = h, .a = 1.0 }
    else
        .{ .l = 0.84, .c = neutral_c * 1.10, .h = h, .a = 1.0 });

    // WCAG AAA (>= 7.0:1) primary & secondary inks; WCAG AA (>= 4.5:1) muted ink
    const ink_primary = ensureDualContrast(
        if (dark)
            .{ .l = 0.96, .c = neutral_c * 0.40, .h = h, .a = 1.0 }
        else
            .{ .l = 0.17, .c = neutral_c * 0.50, .h = h, .a = 1.0 },
        surface,
        bg,
        7.0,
    );

    const ink_secondary = ensureDualContrast(
        if (dark)
            .{ .l = 0.82, .c = neutral_c * 0.80, .h = h, .a = 1.0 }
        else
            .{ .l = 0.34, .c = neutral_c * 0.70, .h = h, .a = 1.0 },
        surface,
        bg,
        7.0,
    );

    const ink_muted = ensureDualContrast(
        if (dark)
            .{ .l = 0.69, .c = neutral_c * 0.90, .h = h, .a = 1.0 }
        else
            .{ .l = 0.47, .c = neutral_c * 0.80, .h = h, .a = 1.0 },
        surface,
        bg,
        4.5,
    );

    // Accents & semantic status colors — all guaranteed >= 4.5:1 WCAG AA
    const accent_l: f32 = if (dark) 0.72 else 0.50;
    const hover_l: f32 = if (dark) 0.80 else 0.42;

    const accent = ensureDualContrast(
        .{ .l = accent_l, .c = c, .h = h, .a = 1.0 },
        surface,
        bg,
        4.5,
    );
    const accent_hover = ensureDualContrast(
        .{ .l = hover_l, .c = @min(c * 1.08, 0.37), .h = h, .a = 1.0 },
        surface,
        bg,
        4.5,
    );
    const accent_secondary = ensureDualContrast(
        .{ .l = accent_l, .c = c * 0.92, .h = h_secondary, .a = 1.0 },
        surface,
        bg,
        4.5,
    );
    const accent_tertiary = ensureDualContrast(
        .{ .l = accent_l, .c = c * 0.88, .h = h_tertiary, .a = 1.0 },
        surface,
        bg,
        4.5,
    );

    const success = ensureDualContrast(
        .{ .l = if (dark) 0.74 else 0.48, .c = status_c, .h = h_success, .a = 1.0 },
        surface,
        bg,
        4.5,
    );
    const warning = ensureDualContrast(
        .{ .l = if (dark) 0.80 else 0.52, .c = status_c, .h = h_warning, .a = 1.0 },
        surface,
        bg,
        4.5,
    );
    const danger = ensureDualContrast(
        .{ .l = if (dark) 0.68 else 0.50, .c = @max(status_c, 0.18), .h = h_danger, .a = 1.0 },
        surface,
        bg,
        4.5,
    );

    return .{
        .bg = bg,
        .surface = surface,
        .elevated = elevated,
        .overlay = overlay,
        .border = border,
        .ink_primary = ink_primary,
        .ink_secondary = ink_secondary,
        .ink_muted = ink_muted,
        .accent = accent,
        .accent_hover = accent_hover,
        .accent_secondary = accent_secondary,
        .accent_tertiary = accent_tertiary,
        .success = success,
        .warning = warning,
        .danger = danger,
    };
}

// =========================================================================
// C-ABI Exports (mf_oklch.h)
// =========================================================================
export fn mf_oklch_gamut_clip(oklch_in: Oklch) Oklch {
    return gamutClip(oklch_in);
}

export fn mf_oklch_to_linear_srgb(oklch_in: Oklch) Color4 {
    return oklchToLinearSrgb(oklch_in);
}

export fn mf_oklch_to_srgb(oklch_in: Oklch) Color4 {
    return oklchToSrgb(oklch_in);
}

export fn mf_srgb_to_oklch(srgb: Color4) Oklch {
    return srgbToOklch(srgb);
}

export fn mf_oklch_lerp(a: Oklch, b: Oklch, t: f32, mode: u32) Oklch {
    const m: HueInterp = switch (mode) {
        0 => .shortest,
        1 => .longest,
        2 => .increasing,
        3 => .decreasing,
        else => .shortest,
    };
    return oklchLerp(a, b, t, m);
}

export fn mf_color_oklch_lerp(a: Color4, b: Color4, t: f32) Color4 {
    return colorLerp(a, b, t);
}

export fn mf_oklch_contrast_wcag(fg: Color4, bg: Color4) f32 {
    return contrastWcag(fg, bg);
}

export fn mf_oklch_contrast_apca(text: Color4, bg: Color4) f32 {
    return contrastApca(text, bg);
}

export fn mf_oklch_ensure_contrast(fg: Oklch, bg: Color4, min_wcag_ratio: f32) Oklch {
    return ensureContrast(fg, bg, min_wcag_ratio);
}

export fn mf_oklch_tonal_ramp(hue_deg: f32, chroma: f32, out_11: ?*[11]Color4) void {
    const dst = out_11 orelse return;
    tonalRamp(hue_deg, chroma, dst);
}

export fn mf_oklch_palette_from_seed(hue_deg: f32, chroma: f32, dark: bool) OklchPalette {
    return paletteFromSeed(hue_deg, chroma, dark);
}

// =========================================================================
// Zig Native Unit Tests
// =========================================================================
test "sRGB <-> OKLCH roundtrip accuracy < 1e-4 across full cube & achromatic grays" {
    const samples = [_]Color4{
        .{ .r = 0.0, .g = 0.0, .b = 0.0, .a = 1.0 },
        .{ .r = 1.0, .g = 1.0, .b = 1.0, .a = 1.0 },
        .{ .r = 0.5, .g = 0.5, .b = 0.5, .a = 0.75 },
        .{ .r = 1.0, .g = 0.0, .b = 0.0, .a = 1.0 },
        .{ .r = 0.0, .g = 1.0, .b = 0.0, .a = 1.0 },
        .{ .r = 0.0, .g = 0.0, .b = 1.0, .a = 1.0 },
        .{ .r = 1.0, .g = 1.0, .b = 0.0, .a = 0.9 },
        .{ .r = 0.0, .g = 1.0, .b = 1.0, .a = 0.4 },
        .{ .r = 1.0, .g = 0.0, .b = 1.0, .a = 0.8 },
        .{ .r = 0.12, .g = 0.47, .b = 0.89, .a = 0.65 },
        .{ .r = 0.93, .g = 0.31, .b = 0.17, .a = 1.0 },
        .{ .r = 0.02, .g = 0.03, .b = 0.04, .a = 1.0 },
    };

    for (samples) |s| {
        const lch = srgbToOklch(s);
        try std.testing.expect(lch.l >= 0.0 and lch.l <= 1.0);
        try std.testing.expect(lch.c >= 0.0);
        try std.testing.expect(lch.h >= 0.0 and lch.h < 360.0);

        const rt = oklchToSrgb(lch);
        try std.testing.expectApproxEqAbs(s.r, rt.r, 1e-4);
        try std.testing.expectApproxEqAbs(s.g, rt.g, 1e-4);
        try std.testing.expectApproxEqAbs(s.b, rt.b, 1e-4);
        try std.testing.expectApproxEqAbs(s.a, rt.a, 1e-5);
    }

    // Achromatic gray handling (c < 1e-6 -> c == 0, h == 0)
    const gray = srgbToOklch(.{ .r = 0.42, .g = 0.42, .b = 0.42, .a = 1.0 });
    try std.testing.expectEqual(@as(f32, 0.0), gray.c);
    try std.testing.expectEqual(@as(f32, 0.0), gray.h);

    // Exhaustive 6x6x6 sRGB grid roundtrip < 1e-4
    for (0..6) |ri| {
        for (0..6) |gi| {
            for (0..6) |bi| {
                const c = Color4{
                    .r = @as(f32, @floatFromInt(ri)) / 5.0,
                    .g = @as(f32, @floatFromInt(gi)) / 5.0,
                    .b = @as(f32, @floatFromInt(bi)) / 5.0,
                    .a = 1.0,
                };
                const rt = oklchToSrgb(srgbToOklch(c));
                try std.testing.expectApproxEqAbs(c.r, rt.r, 1e-4);
                try std.testing.expectApproxEqAbs(c.g, rt.g, 1e-4);
                try std.testing.expectApproxEqAbs(c.b, rt.b, 1e-4);
            }
        }
    }
}

test "Halley-Newton gamutClip bounds [0,1] and preserves L & H for extreme C=0.5" {
    var deg: usize = 0;
    while (deg < 360) : (deg += 5) {
        const h: f32 = @floatFromInt(deg);
        const l_levels = [_]f32{ 0.05, 0.20, 0.40, 0.55, 0.70, 0.85, 0.96 };
        for (l_levels) |l_val| {
            const extreme = Oklch{ .l = l_val, .c = 0.5, .h = h, .a = 0.8 };
            const clipped = gamutClip(extreme);

            // Strictly preserves L, H, and alpha
            try std.testing.expectApproxEqAbs(l_val, clipped.l, 1e-5);
            try std.testing.expectApproxEqAbs(h, clipped.h, 1e-4);
            try std.testing.expectApproxEqAbs(@as(f32, 0.8), clipped.a, 1e-5);
            try std.testing.expect(clipped.c >= 0.0 and clipped.c <= 0.5);

            // Converted linear and sRGB stay strictly within [0, 1]
            const lin = oklchToLinearSrgb(extreme);
            const srgb = oklchToSrgb(extreme);
            try std.testing.expect(lin.r >= 0.0 and lin.r <= 1.0);
            try std.testing.expect(lin.g >= 0.0 and lin.g <= 1.0);
            try std.testing.expect(lin.b >= 0.0 and lin.b <= 1.0);
            try std.testing.expect(srgb.r >= 0.0 and srgb.r <= 1.0);
            try std.testing.expect(srgb.g >= 0.0 and srgb.g <= 1.0);
            try std.testing.expect(srgb.b >= 0.0 and srgb.b <= 1.0);

            // Verify clipped point lies right on the sRGB gamut boundary and preserves hue!
            const back = srgbToOklch(srgb);
            try std.testing.expectApproxEqAbs(l_val, back.l, 1e-3);
            if (back.c > 0.01) {
                var dh = @abs(back.h - h);
                if (dh > 180.0) dh = 360.0 - dh;
                try std.testing.expect(dh < 0.25); // Zero shifted hues!
            }
        }
    }

    // NaN / Inf safety
    const bad = Oklch{ .l = math.nan(f32), .c = math.inf(f32), .h = -math.inf(f32), .a = math.nan(f32) };
    const safe = oklchToSrgb(bad);
    try std.testing.expect(math.isFinite(safe.r) and math.isFinite(safe.g) and
        math.isFinite(safe.b) and math.isFinite(safe.a));
}

test "OKLCH hue interpolation modes and powerless achromatic hue handling" {
    const a = Oklch{ .l = 0.6, .c = 0.18, .h = 350.0, .a = 1.0 };
    const b = Oklch{ .l = 0.6, .c = 0.18, .h = 20.0, .a = 1.0 };

    // Shortest arc 350 -> 20 crosses 0 -> midpoint 5 deg
    const mid_short = oklchLerp(a, b, 0.5, .shortest);
    try std.testing.expectApproxEqAbs(@as(f32, 5.0), mid_short.h, 1e-3);

    // Longest arc 350 -> 20 goes backwards through 185 deg
    const mid_long = oklchLerp(a, b, 0.5, .longest);
    try std.testing.expectApproxEqAbs(@as(f32, 185.0), mid_long.h, 1e-3);

    // Increasing 350 -> 380 -> midpoint 5 deg
    const mid_inc = oklchLerp(a, b, 0.5, .increasing);
    try std.testing.expectApproxEqAbs(@as(f32, 5.0), mid_inc.h, 1e-3);

    // Decreasing 350 -> 20 -> midpoint 185 deg
    const mid_dec = oklchLerp(a, b, 0.5, .decreasing);
    try std.testing.expectApproxEqAbs(@as(f32, 185.0), mid_dec.h, 1e-3);

    // Powerless hue: gray -> vivid blue (h=260) keeps h=260 throughout (no rainbow swing!)
    const gray = Oklch{ .l = 0.5, .c = 0.0, .h = 30.0, .a = 1.0 };
    const blue = Oklch{ .l = 0.6, .c = 0.2, .h = 260.0, .a = 1.0 };
    const mid_g2b = oklchLerp(gray, blue, 0.5, .shortest);
    try std.testing.expectApproxEqAbs(@as(f32, 260.0), mid_g2b.h, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 0.1), mid_g2b.c, 1e-4);

    // Chromatic -> gray keeps source hue
    const mid_b2g = oklchLerp(blue, gray, 0.5, .shortest);
    try std.testing.expectApproxEqAbs(@as(f32, 260.0), mid_b2g.h, 1e-3);

    // colorLerp stays vivid between red and cyan (unlike muddy Cartesian gray!)
    const red = Color4{ .r = 1.0, .g = 0.0, .b = 0.0, .a = 1.0 };
    const cyan = Color4{ .r = 0.0, .g = 1.0, .b = 1.0, .a = 1.0 };
    const mid_vivid = srgbToOklch(colorLerp(red, cyan, 0.5));
    try std.testing.expect(mid_vivid.c > 0.10);
}

test "Exact WCAG 2.1, APCA-W3 contrast, and ensureContrast convergence across 0..360 deg" {
    const black = Color4{ .r = 0.0, .g = 0.0, .b = 0.0, .a = 1.0 };
    const white = Color4{ .r = 1.0, .g = 1.0, .b = 1.0, .a = 1.0 };

    // WCAG 2.1 exact endpoints
    try std.testing.expectApproxEqAbs(@as(f32, 21.0), contrastWcag(black, white), 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 21.0), contrastWcag(white, black), 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), contrastWcag(white, white), 1e-4);

    // APCA-W3 0.0.98G-4g signed endpoints: BoW ~ +106.0, WoB ~ -107.9
    const apca_bow = contrastApca(black, white);
    const apca_wob = contrastApca(white, black);
    try std.testing.expect(apca_bow > 105.5 and apca_bow < 106.5);
    try std.testing.expect(apca_wob < -107.0 and apca_wob > -108.5);
    try std.testing.expectEqual(@as(f32, 0.0), contrastApca(white, white));

    // ensureContrast convergence across all 360 degrees on both dark & light backgrounds
    const dark_bg = Color4{ .r = 0.07, .g = 0.08, .b = 0.12, .a = 1.0 };
    const light_bg = Color4{ .r = 0.96, .g = 0.96, .b = 0.97, .a = 1.0 };

    var deg: usize = 0;
    while (deg < 360) : (deg += 10) {
        const h: f32 = @floatFromInt(deg);
        const seed = Oklch{ .l = 0.50, .c = 0.18, .h = h, .a = 1.0 };

        const on_dark_aa = ensureContrast(seed, dark_bg, 4.5);
        try std.testing.expect(contrastWcag(oklchToSrgb(on_dark_aa), dark_bg) >= 4.5 - 1e-3);

        const on_dark_aaa = ensureContrast(seed, dark_bg, 7.0);
        try std.testing.expect(contrastWcag(oklchToSrgb(on_dark_aaa), dark_bg) >= 7.0 - 1e-3);

        const on_light_aa = ensureContrast(seed, light_bg, 4.5);
        try std.testing.expect(contrastWcag(oklchToSrgb(on_light_aa), light_bg) >= 4.5 - 1e-3);

        const on_light_aaa = ensureContrast(seed, light_bg, 7.0);
        try std.testing.expect(contrastWcag(oklchToSrgb(on_light_aaa), light_bg) >= 7.0 - 1e-3);
    }
}

test "11-step tonalRamp monotonic lightness and paletteFromSeed WCAG AA/AAA guarantees" {
    var ramp: [11]Color4 = undefined;
    var deg: usize = 0;
    while (deg < 360) : (deg += 30) {
        const h: f32 = @floatFromInt(deg);
        tonalRamp(h, 0.22, &ramp);
        var prev_l: f32 = 1.01;
        for (ramp) |c| {
            const lch = srgbToOklch(c);
            try std.testing.expect(lch.l < prev_l);
            prev_l = lch.l;
        }
        // Vivid midtone (step 500, index 5) has real chroma
        try std.testing.expect(srgbToOklch(ramp[5]).c > 0.08);
    }

    // Complete harmonious palettes in both dark & light across hues
    const test_hues = [_]f32{ 0.0, 45.0, 95.0, 145.0, 210.0, 265.0, 320.0 };
    for (test_hues) |h| {
        for ([_]bool{ true, false }) |dark| {
            const pal = paletteFromSeed(h, 0.20, dark);
            // Primary & secondary ink meet WCAG AAA (>= 7:1) on surface and bg
            try std.testing.expect(contrastWcag(pal.ink_primary, pal.surface) >= 7.0 - 1e-3);
            try std.testing.expect(contrastWcag(pal.ink_primary, pal.bg) >= 7.0 - 1e-3);
            try std.testing.expect(contrastWcag(pal.ink_secondary, pal.surface) >= 7.0 - 1e-3);
            // Muted ink & all accents/statuses meet WCAG AA (>= 4.5:1) on surface and bg
            try std.testing.expect(contrastWcag(pal.ink_muted, pal.surface) >= 4.5 - 1e-3);
            try std.testing.expect(contrastWcag(pal.accent, pal.surface) >= 4.5 - 1e-3);
            try std.testing.expect(contrastWcag(pal.accent_hover, pal.surface) >= 4.5 - 1e-3);
            try std.testing.expect(contrastWcag(pal.accent_secondary, pal.surface) >= 4.5 - 1e-3);
            try std.testing.expect(contrastWcag(pal.accent_tertiary, pal.surface) >= 4.5 - 1e-3);
            try std.testing.expect(contrastWcag(pal.success, pal.surface) >= 4.5 - 1e-3);
            try std.testing.expect(contrastWcag(pal.warning, pal.surface) >= 4.5 - 1e-3);
            try std.testing.expect(contrastWcag(pal.danger, pal.surface) >= 4.5 - 1e-3);
        }
    }
}

test "Regression: OKLCH hue boundary < 360.0f and impossible mid-gray contrast fallback" {
    // f64 hue 359.9999999 must wrap to 0.0f, never 360.0f
    try std.testing.expectEqual(@as(f32, 0.0), f64HueToF32(359.9999999));
    try std.testing.expectEqual(@as(f32, 0.0), wrapHueDeg(-1e-8));
    const near_zero = oklchLerp(
        .{ .l = 0.6, .c = 0.15, .h = 359.9999, .a = 1.0 },
        .{ .l = 0.6, .c = 0.15, .h = 0.0, .a = 1.0 },
        0.5,
        .shortest,
    );
    try std.testing.expect(near_zero.h >= 0.0 and near_zero.h < 360.0);

    // Impossible 21:1 target against mid-gray falls back to white or black cleanly
    const mid_gray = Color4{ .r = 0.5, .g = 0.5, .b = 0.5, .a = 1.0 };
    const max_c = ensureContrast(.{ .l = 0.5, .c = 0.15, .h = 200.0, .a = 1.0 }, mid_gray, 21.0);
    try std.testing.expect(max_c.l == 0.0 or max_c.l == 1.0);
    try std.testing.expectEqual(@as(f32, 0.0), max_c.c);
}
