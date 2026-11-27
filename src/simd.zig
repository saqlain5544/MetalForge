const std = @import("std");
const builtin = @import("builtin");
const math = std.math;
const oklch = @import("oklch.zig");

const use_arm64_asm = builtin.cpu.arch == .aarch64 and builtin.os.tag == .macos;

const arm64_asm = struct {
    extern "c" fn mf_asm_minmax_f32(data: ?[*]const f32, count: usize, out_min: ?*f32, out_max: ?*f32) bool;
    extern "c" fn mf_asm_dot_f32(a: ?[*]const f32, b: ?[*]const f32, count: usize) f32;
    extern "c" fn mf_asm_is_ascii(ptr: ?[*]const u8, len: usize) bool;
    extern "c" fn mf_asm_lerp_f32(a: ?[*]const f32, b: ?[*]const f32, out: ?[*]f32, count: usize, t: f32) void;
    extern "c" fn mf_asm_premultiply_rgba_f32(rgba: ?[*]f32, count: usize) void;
    extern "c" fn mf_asm_alpha_blend_rgba_f32(src: ?[*]const f32, dst: ?[*]f32, count: usize, premultiply_src: bool) void;
    extern "c" fn mf_asm_cull_rects_aabb(
        xs: ?[*]const f32,
        ys: ?[*]const f32,
        ws: ?[*]const f32,
        hs: ?[*]const f32,
        count: usize,
        cx: f32,
        cy: f32,
        cw: f32,
        ch: f32,
        out_vis: ?[*]u8,
    ) usize;
    extern "c" fn mf_asm_cull_rects_aos(
        rects_xywh: ?[*]const f32,
        count: usize,
        cx: f32,
        cy: f32,
        cw: f32,
        ch: f32,
        out_vis: ?[*]u8,
    ) usize;
    extern "c" fn mf_asm_utf8_count_cp(src: ?[*]const u8, len: usize) usize;
    extern "c" fn mf_asm_bvh_aabb_test4_f32(
        min_x4: ?[*]const f32,
        min_y4: ?[*]const f32,
        max_x4: ?[*]const f32,
        max_y4: ?[*]const f32,
        qmin_x: f32,
        qmin_y: f32,
        qmax_x: f32,
        qmax_y: f32,
    ) u32;
    extern "c" fn mf_asm_bvh_ray_slab4_f32(
        min_x4: ?[*]const f32,
        min_y4: ?[*]const f32,
        max_x4: ?[*]const f32,
        max_y4: ?[*]const f32,
        ox: f32,
        oy: f32,
        inv_dx: f32,
        inv_dy: f32,
        t_max: f32,
        out_tnear4: ?[*]f32,
    ) u32;
    extern "c" fn mf_asm_lttb_bucket_f32(
        xs: ?[*]const f32,
        ys: ?[*]const f32,
        n: usize,
        ax: f32,
        ay: f32,
        avg_x: f32,
        avg_y: f32,
    ) usize;
    extern "c" fn mf_asm_mul_f32(dst: ?[*]f32, a: ?[*]const f32, b: ?[*]const f32, n: usize) void;
    extern "c" fn mf_asm_stereo_gain_pan_f32(
        out_l: ?[*]f32,
        out_r: ?[*]f32,
        in_mono: ?[*]const f32,
        n: usize,
        gain_l: f32,
        gain_r: f32,
    ) void;
    extern "c" fn mf_asm_tanh_approx_f32(dst: ?[*]f32, src: ?[*]const f32, n: usize) void;
    extern "c" fn mf_asm_srgb_to_linear_f32(dst: ?[*]f32, src: ?[*]const f32, n: usize) void;
};

pub const Vec4 = @Vector(4, f32);
pub const Vec16 = @Vector(16, u8);

pub const Color4 = extern struct {
    r: f32 = 0.0,
    g: f32 = 0.0,
    b: f32 = 0.0,
    a: f32 = 1.0,

    pub inline fn toVec(self: Color4) Vec4 {
        return .{ self.r, self.g, self.b, self.a };
    }

    pub inline fn fromVec(v: Vec4) Color4 {
        return .{ .r = v[0], .g = v[1], .b = v[2], .a = v[3] };
    }
};

pub const Rect = extern struct {
    x: f32 = 0.0,
    y: f32 = 0.0,
    w: f32 = 0.0,
    h: f32 = 0.0,
};

inline fn sanitizeUnit(x: f32) f32 {
    if (!math.isFinite(x)) return 0.0;
    return @min(1.0, @max(0.0, x));
}

inline fn sanitizeFiniteVec4(v: Vec4) Vec4 {
    const max_f: Vec4 = @splat(math.floatMax(f32));
    const zero: Vec4 = @splat(0.0);
    const finite = @abs(v) <= max_f;
    return @select(f32, finite, v, zero);
}

inline fn clampUnitVec4(v: Vec4) Vec4 {
    const clean = sanitizeFiniteVec4(v);
    const zero: Vec4 = @splat(0.0);
    const one: Vec4 = @splat(1.0);
    return @min(one, @max(zero, clean));
}

inline fn srgbChanToLinear(c: f32) f32 {
    const x = sanitizeUnit(c);
    return if (x <= 0.04045) x / 12.92 else math.pow(f32, (x + 0.055) / 1.055, 2.4);
}

inline fn linearChanToSrgb(c: f32) f32 {
    const x = sanitizeUnit(c);
    return if (x <= 0.0031308) x * 12.92 else 1.055 * math.pow(f32, x, 1.0 / 2.4) - 0.055;
}

/// Converts IEC 61966-2-1 sRGB RGBA to linear-light RGBA (alpha preserved and clamped to [0, 1]).
pub fn srgbToLinear(c: Color4) Color4 {
    const lin = oklch.srgbToLinearVec4(.{ c.r, c.g, c.b, 0.0 });
    return .{
        .r = lin[0],
        .g = lin[1],
        .b = lin[2],
        .a = sanitizeUnit(c.a),
    };
}

/// Converts linear-light RGBA to IEC 61966-2-1 sRGB RGBA (alpha preserved and clamped to [0, 1]).
pub fn linearToSrgb(c: Color4) Color4 {
    const srgb = oklch.linearToSrgbVec4(.{ c.r, c.g, c.b, 0.0 });
    return .{
        .r = srgb[0],
        .g = srgb[1],
        .b = srgb[2],
        .a = sanitizeUnit(c.a),
    };
}

/// Converts linear RGB + alpha to Björn Ottosson's Oklab (L, a, b, alpha) using 4-wide NEON SIMD.
inline fn linearToOklabVec(lin: Color4) Vec4 {
    const col_r = Vec4{ 0.4122214708, 0.2119034982, 0.0883024619, 0.0 };
    const col_g = Vec4{ 0.5363325363, 0.6806995451, 0.2817188376, 0.0 };
    const col_b = Vec4{ 0.0514459929, 0.1073969566, 0.6299787005, 0.0 };
    const lms = @max(
        @as(Vec4, @splat(0.0)),
        col_r * @as(Vec4, @splat(lin.r)) +
            col_g * @as(Vec4, @splat(lin.g)) +
            col_b * @as(Vec4, @splat(lin.b)),
    );

    const lms_ = oklch.fastCbrtVec4(lms);

    const col_l = Vec4{ 0.2104542553, 1.9779984951, 0.0259040371, 0.0 };
    const col_m = Vec4{ 0.7936177850, -2.4285922050, 0.7827717662, 0.0 };
    const col_s = Vec4{ -0.0040720468, 0.4505937099, -0.8086757660, 0.0 };
    const lab = col_l * @as(Vec4, @splat(lms_[0])) +
        col_m * @as(Vec4, @splat(lms_[1])) +
        col_s * @as(Vec4, @splat(lms_[2]));

    return .{ lab[0], lab[1], lab[2], lin.a };
}

/// Converts Oklab (L, a, b, alpha) back to linear RGB + alpha using 4-wide NEON SIMD.
inline fn oklabVecToLinear(lab: Vec4) Color4 {
    const col_L: Vec4 = @splat(lab[0]);
    const col_a = Vec4{ 0.3963377774, -0.1055613458, -0.0894841775, 0.0 };
    const col_b = Vec4{ 0.2158037573, -0.0638541728, -1.2914855480, 0.0 };
    const lms_ = col_L + col_a * @as(Vec4, @splat(lab[1])) + col_b * @as(Vec4, @splat(lab[2]));
    const lms = lms_ * lms_ * lms_;

    const col_l = Vec4{ 4.0767416621, -1.2684380046, -0.0041960863, 0.0 };
    const col_m = Vec4{ -3.3077115913, 2.6097574011, -0.7034186147, 0.0 };
    const col_s = Vec4{ 0.2309699292, -0.3413193965, 1.7076147010, 0.0 };
    const rgb = clampUnitVec4(
        col_l * @as(Vec4, @splat(lms[0])) +
            col_m * @as(Vec4, @splat(lms[1])) +
            col_s * @as(Vec4, @splat(lms[2])),
    );

    return .{
        .r = rgb[0],
        .g = rgb[1],
        .b = rgb[2],
        .a = sanitizeUnit(lab[3]),
    };
}

/// Perceptually uniform Oklab interpolation between two sRGB RGBA colors (no muddy midtones).
pub fn oklabLerp(a_srgb: Color4, b_srgb: Color4, t_in: f32) Color4 {
    const t = sanitizeUnit(t_in);
    const lab_a = linearToOklabVec(srgbToLinear(a_srgb));
    const lab_b = linearToOklabVec(srgbToLinear(b_srgb));
    const tv: Vec4 = @splat(t);
    const lab_mix = lab_a + (lab_b - lab_a) * tv;
    return linearToSrgb(oklabVecToLinear(lab_mix));
}

/// 4-wide NEON batch Porter-Duff SrcOver alpha blend (`dst[i] = src_premul + dst[i] * (1 - src.a)`).
/// Processes 4 pixels per loop iteration to saturate Apple Silicon's 4x 128-bit NEON FP pipes.
pub fn alphaBlendBatch(src: []const Color4, dst: []Color4, premultiply_src: bool) void {
    const n = @min(src.len, dst.len);
    if (n == 0) return;

    if (comptime use_arm64_asm) {
        arm64_asm.mf_asm_alpha_blend_rgba_f32(
            @ptrCast(src.ptr),
            @ptrCast(dst.ptr),
            n,
            premultiply_src,
        );
        return;
    }

    const one: Vec4 = @splat(1.0);
    var i: usize = 0;

    if (premultiply_src) {
        while (i + 4 <= n) : (i += 4) {
            inline for (0..4) |k| {
                const sv = clampUnitVec4(src[i + k].toVec());
                const dv = clampUnitVec4(dst[i + k].toVec());
                const a = sv[3];
                const sa: Vec4 = @splat(a);
                const s_eff = sv * Vec4{ a, a, a, 1.0 };
                dst[i + k] = Color4.fromVec(clampUnitVec4(@mulAdd(Vec4, dv, one - sa, s_eff)));
            }
        }
        while (i < n) : (i += 1) {
            const sv = clampUnitVec4(src[i].toVec());
            const dv = clampUnitVec4(dst[i].toVec());
            const a = sv[3];
            const sa: Vec4 = @splat(a);
            const s_eff = sv * Vec4{ a, a, a, 1.0 };
            dst[i] = Color4.fromVec(clampUnitVec4(@mulAdd(Vec4, dv, one - sa, s_eff)));
        }
    } else {
        while (i + 4 <= n) : (i += 4) {
            inline for (0..4) |k| {
                const sv = clampUnitVec4(src[i + k].toVec());
                const dv = clampUnitVec4(dst[i + k].toVec());
                const sa: Vec4 = @splat(sv[3]);
                dst[i + k] = Color4.fromVec(clampUnitVec4(@mulAdd(Vec4, dv, one - sa, sv)));
            }
        }
        while (i < n) : (i += 1) {
            const sv = clampUnitVec4(src[i].toVec());
            const dv = clampUnitVec4(dst[i].toVec());
            const sa: Vec4 = @splat(sv[3]);
            dst[i] = Color4.fromVec(clampUnitVec4(@mulAdd(Vec4, dv, one - sa, sv)));
        }
    }
}

/// 4-wide NEON batch premultiplication (`rgb *= a`) in-place.
pub fn premultiplyBatch(colors: []Color4) void {
    if (colors.len == 0) return;

    if (comptime use_arm64_asm) {
        arm64_asm.mf_asm_premultiply_rgba_f32(@ptrCast(colors.ptr), colors.len);
        return;
    }

    var i: usize = 0;
    while (i + 4 <= colors.len) : (i += 4) {
        inline for (0..4) |k| {
            const v = clampUnitVec4(colors[i + k].toVec());
            const a = v[3];
            colors[i + k] = Color4.fromVec(v * Vec4{ a, a, a, 1.0 });
        }
    }
    while (i < colors.len) : (i += 1) {
        const v = clampUnitVec4(colors[i].toVec());
        const a = v[3];
        colors[i] = Color4.fromVec(v * Vec4{ a, a, a, 1.0 });
    }
}

/// Tests `rects` against `clip` 4-at-a-time using `@Vector(4, f32)` NEON lanes.
/// Writes `1` (visible) or `0` (culled) to `out_visible` (if provided) and returns visible count.
pub fn cullRects(rects: []const Rect, clip: Rect, out_visible: ?[]u8) usize {
    const n = rects.len;
    if (n == 0) return 0;

    if (comptime use_arm64_asm) {
        if (out_visible == null or out_visible.?.len >= n) {
            const vis_ptr: ?[*]u8 = if (out_visible) |v| v.ptr else null;
            return arm64_asm.mf_asm_cull_rects_aos(
                @ptrCast(rects.ptr),
                n,
                clip.x,
                clip.y,
                clip.w,
                clip.h,
                vis_ptr,
            );
        }
    }

    if (!math.isFinite(clip.x) or !math.isFinite(clip.y) or
        !math.isFinite(clip.w) or !math.isFinite(clip.h) or
        clip.w <= 0.0 or clip.h <= 0.0)
    {
        if (out_visible) |vis| {
            const m = @min(vis.len, n);
            @memset(vis[0..m], 0);
        }
        return 0;
    }

    const cx0: Vec4 = @splat(clip.x);
    const cy0: Vec4 = @splat(clip.y);
    const cx1: Vec4 = @splat(clip.x + clip.w);
    const cy1: Vec4 = @splat(clip.y + clip.h);
    const zero: Vec4 = @splat(0.0);

    var visible_total: usize = 0;
    var i: usize = 0;
    while (i + 4 <= n) : (i += 4) {
        const r0 = rects[i];
        const r1 = rects[i + 1];
        const r2 = rects[i + 2];
        const r3 = rects[i + 3];

        const vx: Vec4 = .{ r0.x, r1.x, r2.x, r3.x };
        const vy: Vec4 = .{ r0.y, r1.y, r2.y, r3.y };
        const vw: Vec4 = .{ r0.w, r1.w, r2.w, r3.w };
        const vh: Vec4 = .{ r0.h, r1.h, r2.h, r3.h };
        const vx2 = vx + vw;
        const vy2 = vy + vh;

        const m_pos = (vw > zero) & (vh > zero);
        const m_x = (vx2 > cx0) & (vx < cx1);
        const m_y = (vy2 > cy0) & (vy < cy1);
        const mask = m_pos & m_x & m_y;

        const ones: @Vector(4, u8) = @select(u8, mask, @as(@Vector(4, u8), @splat(1)), @as(@Vector(4, u8), @splat(0)));
        if (out_visible) |vis| {
            if (i + 4 <= vis.len) {
                vis[i..][0..4].* = ones;
            } else {
                inline for (0..4) |k| {
                    if (i + k < vis.len) vis[i + k] = ones[k];
                }
            }
        }
        visible_total += @as(usize, @reduce(.Add, ones));
    }

    const clip_x2 = clip.x + clip.w;
    const clip_y2 = clip.y + clip.h;
    while (i < n) : (i += 1) {
        const r = rects[i];
        const ok = r.w > 0.0 and r.h > 0.0 and
            (r.x + r.w) > clip.x and r.x < clip_x2 and
            (r.y + r.h) > clip.y and r.y < clip_y2;
        if (out_visible) |vis| {
            if (i < vis.len) vis[i] = if (ok) 1 else 0;
        }
        if (ok) visible_total += 1;
    }

    return visible_total;
}

/// 4-wide NEON AABB hit test scanning back-to-front (topmost widget wins).
/// Returns the highest matching index in `0..rects.len-1`, or `-1` if no hit.
pub fn hitTestFirst(rects: []const Rect, px: f32, py: f32) i32 {
    if (rects.len == 0 or !math.isFinite(px) or !math.isFinite(py)) return -1;

    const vpx: Vec4 = @splat(px);
    const vpy: Vec4 = @splat(py);
    const zero: Vec4 = @splat(0.0);

    var i: usize = rects.len;
    while (i >= 4) {
        i -= 4;
        const r0 = rects[i];
        const r1 = rects[i + 1];
        const r2 = rects[i + 2];
        const r3 = rects[i + 3];

        const vx: Vec4 = .{ r0.x, r1.x, r2.x, r3.x };
        const vy: Vec4 = .{ r0.y, r1.y, r2.y, r3.y };
        const vw: Vec4 = .{ r0.w, r1.w, r2.w, r3.w };
        const vh: Vec4 = .{ r0.h, r1.h, r2.h, r3.h };

        const hit = (vw > zero) & (vh > zero) &
            (vpx >= vx) & (vpx <= vx + vw) &
            (vpy >= vy) & (vpy <= vy + vh);

        const bits: u4 = @bitCast(hit);
        if (bits != 0) {
            // Return highest set bit (topmost rect in [i..i+4))
            const lane: usize = 3 - @as(usize, @clz(bits));
            return @intCast(i + lane);
        }
    }

    while (i > 0) {
        i -= 1;
        const r = rects[i];
        if (r.w > 0.0 and r.h > 0.0 and
            px >= r.x and px <= r.x + r.w and
            py >= r.y and py <= r.y + r.h)
        {
            return @intCast(i);
        }
    }
    return -1;
}

/// 16-wide unrolled NEON (4x `@Vector(4, f32)`) finite min/max scan for instant chart/sparkline scaling.
/// Skips NaN/Inf lanes branchlessly; returns `null` if no finite samples exist.
pub fn minmaxF32(data: []const f32) ?struct { min: f32, max: f32 } {
    if (data.len == 0) return null;

    if (comptime use_arm64_asm) {
        var mn: f32 = undefined;
        var mx: f32 = undefined;
        if (!arm64_asm.mf_asm_minmax_f32(data.ptr, data.len, &mn, &mx)) return null;
        return .{ .min = mn, .max = mx };
    }

    const pos_inf: Vec4 = @splat(math.inf(f32));
    const neg_inf: Vec4 = @splat(-math.inf(f32));
    const max_f: Vec4 = @splat(math.floatMax(f32));

    var vmin0 = pos_inf;
    var vmax0 = neg_inf;
    var vmin1 = pos_inf;
    var vmax1 = neg_inf;
    var vmin2 = pos_inf;
    var vmax2 = neg_inf;
    var vmin3 = pos_inf;
    var vmax3 = neg_inf;

    var i: usize = 0;
    while (i + 16 <= data.len) : (i += 16) {
        const v0: Vec4 = data[i..][0..4].*;
        const v1: Vec4 = data[i + 4 ..][0..4].*;
        const v2: Vec4 = data[i + 8 ..][0..4].*;
        const v3: Vec4 = data[i + 12 ..][0..4].*;
        const fin0 = @abs(v0) <= max_f;
        const fin1 = @abs(v1) <= max_f;
        const fin2 = @abs(v2) <= max_f;
        const fin3 = @abs(v3) <= max_f;
        vmin0 = @min(vmin0, @select(f32, fin0, v0, pos_inf));
        vmax0 = @max(vmax0, @select(f32, fin0, v0, neg_inf));
        vmin1 = @min(vmin1, @select(f32, fin1, v1, pos_inf));
        vmax1 = @max(vmax1, @select(f32, fin1, v1, neg_inf));
        vmin2 = @min(vmin2, @select(f32, fin2, v2, pos_inf));
        vmax2 = @max(vmax2, @select(f32, fin2, v2, neg_inf));
        vmin3 = @min(vmin3, @select(f32, fin3, v3, pos_inf));
        vmax3 = @max(vmax3, @select(f32, fin3, v3, neg_inf));
    }
    while (i + 4 <= data.len) : (i += 4) {
        const v0: Vec4 = data[i..][0..4].*;
        const fin0 = @abs(v0) <= max_f;
        vmin0 = @min(vmin0, @select(f32, fin0, v0, pos_inf));
        vmax0 = @max(vmax0, @select(f32, fin0, v0, neg_inf));
    }

    var lo = @reduce(.Min, @min(@min(vmin0, vmin1), @min(vmin2, vmin3)));
    var hi = @reduce(.Max, @max(@max(vmax0, vmax1), @max(vmax2, vmax3)));

    while (i < data.len) : (i += 1) {
        const v = data[i];
        if (math.isFinite(v)) {
            if (v < lo) lo = v;
            if (v > hi) hi = v;
        }
    }

    if (!math.isFinite(lo) or !math.isFinite(hi)) return null;
    return .{ .min = lo, .max = hi };
}

/// Vectorized 4-wide prefix-scan Exponential Moving Average (EMA) smoother.
/// Computes `out[0] = in[0]`, `out[i] = (1 - alpha) * out[i-1] + alpha * in[i]`.
pub fn emaSmooth(input: []const f32, output: []f32, alpha_in: f32) void {
    const n = @min(input.len, output.len);
    if (n == 0) return;

    const alpha = sanitizeUnit(alpha_in);
    const beta = 1.0 - alpha;
    const first = if (math.isFinite(input[0])) input[0] else 0.0;
    output[0] = first;
    if (n == 1) return;

    const av: Vec4 = @splat(alpha);
    const b1 = beta;
    const b2 = beta * beta;
    const b3 = b2 * beta;
    const b4 = b2 * b2;
    const bv1: Vec4 = @splat(b1);
    const bv2: Vec4 = @splat(b2);
    const decay: Vec4 = .{ b1, b2, b3, b4 };
    const zero: Vec4 = @splat(0.0);

    var prev = first;
    var i: usize = 1;
    while (i + 4 <= n) : (i += 4) {
        const raw: Vec4 = input[i..][0..4].*;
        const x = sanitizeFiniteVec4(raw) * av;
        // 4-lane parallel prefix recurrence:
        // s1 = [x0, x1 + b*x0, x2 + b*x1, x3 + b*x2]
        const x_shift1 = @shuffle(f32, x, zero, @Vector(4, i32){ -1, 0, 1, 2 });
        const s1 = x + bv1 * x_shift1;
        // s2 = [s1[0], s1[1], s1[2] + b^2*s1[0], s1[3] + b^2*s1[1]]
        const s1_shift2 = @shuffle(f32, s1, zero, @Vector(4, i32){ -1, -1, 0, 1 });
        const s2 = s1 + bv2 * s1_shift2;

        const y = s2 + decay * @as(Vec4, @splat(prev));
        output[i..][0..4].* = y;
        prev = y[3];
    }

    while (i < n) : (i += 1) {
        const x = if (math.isFinite(input[i])) input[i] else 0.0;
        prev = beta * prev + alpha * x;
        output[i] = prev;
    }
}

/// 4-lane NEON dot product.
pub fn dot4(a: *const [4]f32, b: *const [4]f32) f32 {
    const va: Vec4 = a.*;
    const vb: Vec4 = b.*;
    return @reduce(.Add, va * vb);
}

/// Arbitrarily sized 16-wide 4-accumulator FMA NEON dot product.
pub fn dotF32(a: []const f32, b: []const f32) f32 {
    const n = @min(a.len, b.len);
    if (n == 0) return 0.0;

    if (comptime use_arm64_asm) {
        return arm64_asm.mf_asm_dot_f32(a.ptr, b.ptr, n);
    }

    var acc0: Vec4 = @splat(0.0);
    var acc1: Vec4 = @splat(0.0);
    var acc2: Vec4 = @splat(0.0);
    var acc3: Vec4 = @splat(0.0);
    var i: usize = 0;
    while (i + 16 <= n) : (i += 16) {
        acc0 = @mulAdd(Vec4, a[i..][0..4].*, b[i..][0..4].*, acc0);
        acc1 = @mulAdd(Vec4, a[i + 4 ..][0..4].*, b[i + 4 ..][0..4].*, acc1);
        acc2 = @mulAdd(Vec4, a[i + 8 ..][0..4].*, b[i + 8 ..][0..4].*, acc2);
        acc3 = @mulAdd(Vec4, a[i + 12 ..][0..4].*, b[i + 12 ..][0..4].*, acc3);
    }
    while (i + 4 <= n) : (i += 4) {
        acc0 = @mulAdd(Vec4, a[i..][0..4].*, b[i..][0..4].*, acc0);
    }
    var sum = @reduce(.Add, (acc0 + acc1) + (acc2 + acc3));
    while (i < n) : (i += 1) {
        sum = @mulAdd(f32, a[i], b[i], sum);
    }
    return sum;
}

/// 8-wide unrolled FMA NEON batch linear interpolation: `out[i] = a[i] + (b[i] - a[i]) * t`.
pub fn lerpBatch(a: []const f32, b: []const f32, out: []f32, t_in: f32) void {
    const n = @min(a.len, @min(b.len, out.len));
    if (n == 0) return;

    if (comptime use_arm64_asm) {
        arm64_asm.mf_asm_lerp_f32(a.ptr, b.ptr, out.ptr, n, t_in);
        return;
    }

    const t = if (math.isFinite(t_in)) t_in else 0.0;
    const tv: Vec4 = @splat(t);

    var i: usize = 0;
    while (i + 8 <= n) : (i += 8) {
        const a0: Vec4 = a[i..][0..4].*;
        const b0: Vec4 = b[i..][0..4].*;
        const a1: Vec4 = a[i + 4 ..][0..4].*;
        const b1: Vec4 = b[i + 4 ..][0..4].*;
        out[i..][0..4].* = @mulAdd(Vec4, b0 - a0, tv, a0);
        out[i + 4 ..][0..4].* = @mulAdd(Vec4, b1 - a1, tv, a1);
    }
    while (i + 4 <= n) : (i += 4) {
        const a0: Vec4 = a[i..][0..4].*;
        const b0: Vec4 = b[i..][0..4].*;
        out[i..][0..4].* = @mulAdd(Vec4, b0 - a0, tv, a0);
    }
    while (i < n) : (i += 1) {
        out[i] = @mulAdd(f32, b[i] - a[i], t, a[i]);
    }
}

/// 16-byte `@Vector(16, u8)` ARM64 NEON ASCII fast check (32-byte unrolled with early exit).
pub fn isAscii(bytes: []const u8) bool {
    if (bytes.len == 0) return true;

    if (comptime use_arm64_asm) {
        return arm64_asm.mf_asm_is_ascii(bytes.ptr, bytes.len);
    }

    var i: usize = 0;
    while (i + 32 <= bytes.len) : (i += 32) {
        const v0: Vec16 = bytes[i..][0..16].*;
        const v1: Vec16 = bytes[i + 16 ..][0..16].*;
        if (@reduce(.Or, v0 | v1) >= 0x80) return false;
    }
    while (i + 16 <= bytes.len) : (i += 16) {
        const v: Vec16 = bytes[i..][0..16].*;
        if (@reduce(.Or, v) >= 0x80) return false;
    }
    while (i < bytes.len) : (i += 1) {
        if (bytes[i] >= 0x80) return false;
    }
    return true;
}

/// 4-wide NEON SoA AABB frustum culling matching `_mf_asm_cull_rects_aabb`.
/// Writes `1` (visible) or `0` (culled) into `out_vis` (if provided) and returns visible count.
pub fn cullRectsAabbSoa(
    xs: []const f32,
    ys: []const f32,
    ws: []const f32,
    hs: []const f32,
    cx: f32,
    cy: f32,
    cw: f32,
    ch: f32,
    out_vis: ?[]u8,
) usize {
    const n = @min(@min(xs.len, ys.len), @min(ws.len, hs.len));
    if (n == 0) return 0;

    if (comptime use_arm64_asm) {
        if (out_vis == null or out_vis.?.len >= n) {
            const vis_ptr: ?[*]u8 = if (out_vis) |v| v.ptr else null;
            return arm64_asm.mf_asm_cull_rects_aabb(xs.ptr, ys.ptr, ws.ptr, hs.ptr, n, cx, cy, cw, ch, vis_ptr);
        }
    }

    if (!math.isFinite(cx) or !math.isFinite(cy) or
        !math.isFinite(cw) or !math.isFinite(ch) or
        cw <= 0.0 or ch <= 0.0)
    {
        if (out_vis) |vis| {
            const m = @min(vis.len, n);
            @memset(vis[0..m], 0);
        }
        return 0;
    }

    const cx0: Vec4 = @splat(cx);
    const cy0: Vec4 = @splat(cy);
    const cx1: Vec4 = @splat(cx + cw);
    const cy1: Vec4 = @splat(cy + ch);
    const zero: Vec4 = @splat(0.0);

    var visible_total: usize = 0;
    var i: usize = 0;
    while (i + 4 <= n) : (i += 4) {
        const vx: Vec4 = xs[i..][0..4].*;
        const vy: Vec4 = ys[i..][0..4].*;
        const vw: Vec4 = ws[i..][0..4].*;
        const vh: Vec4 = hs[i..][0..4].*;
        const vx2 = vx + vw;
        const vy2 = vy + vh;

        const mask = (vw > zero) & (vh > zero) &
            (vx2 > cx0) & (vx < cx1) &
            (vy2 > cy0) & (vy < cy1);
        const ones: @Vector(4, u8) = @select(u8, mask, @as(@Vector(4, u8), @splat(1)), @as(@Vector(4, u8), @splat(0)));
        if (out_vis) |vis| {
            if (i + 4 <= vis.len) {
                vis[i..][0..4].* = ones;
            } else {
                inline for (0..4) |k| {
                    if (i + k < vis.len) vis[i + k] = ones[k];
                }
            }
        }
        visible_total += @as(usize, @reduce(.Add, ones));
    }

    const clip_x2 = cx + cw;
    const clip_y2 = cy + ch;
    while (i < n) : (i += 1) {
        const ok = ws[i] > 0.0 and hs[i] > 0.0 and
            (xs[i] + ws[i]) > cx and xs[i] < clip_x2 and
            (ys[i] + hs[i]) > cy and ys[i] < clip_y2;
        if (out_vis) |vis| {
            if (i < vis.len) vis[i] = if (ok) 1 else 0;
        }
        if (ok) visible_total += 1;
    }

    return visible_total;
}

/// Branchless 4-wide NEON critically-damped analytical spring step matching `_mf_asm_spring_step4_crit`.
pub fn springStep4Crit(x4: *[4]f32, v4: *[4]f32, target4: *const [4]f32, omega: f32, dt: f32, exp_neg_wdt: f32) void {
    const pos: Vec4 = x4.*;
    const vel: Vec4 = v4.*;
    const tgt: Vec4 = target4.*;
    const wv: Vec4 = @splat(omega);
    const dtv: Vec4 = @splat(dt);
    const ev: Vec4 = @splat(exp_neg_wdt);
    const dx = pos - tgt;
    const c2 = vel + wv * dx;
    x4.* = tgt + (dx + c2 * dtv) * ev;
    v4.* = (vel - c2 * (wv * dtv)) * ev;
}

/// 64-byte unrolled NEON UTF-8 codepoint counter (`(b & 0xC0) != 0x80`).
pub fn utf8CountCodepoints(bytes: []const u8) usize {
    if (bytes.len == 0) return 0;
    if (comptime use_arm64_asm) {
        return arm64_asm.mf_asm_utf8_count_cp(bytes.ptr, bytes.len);
    }
    var count: usize = 0;
    for (bytes) |b| {
        if ((b & 0xC0) != 0x80) count += 1;
    }
    return count;
}

/// 4-wide NEON BVH AABB-vs-rect inclusive overlap returning 4-bit mask (bits 0..3).
pub fn bvhAabbTest4(
    min_x4: *const [4]f32,
    min_y4: *const [4]f32,
    max_x4: *const [4]f32,
    max_y4: *const [4]f32,
    qmin_x: f32,
    qmin_y: f32,
    qmax_x: f32,
    qmax_y: f32,
) u32 {
    if (comptime use_arm64_asm) {
        return arm64_asm.mf_asm_bvh_aabb_test4_f32(
            min_x4,
            min_y4,
            max_x4,
            max_y4,
            qmin_x,
            qmin_y,
            qmax_x,
            qmax_y,
        );
    }
    var mask: u32 = 0;
    for (0..4) |i| {
        if (max_x4[i] >= qmin_x and min_x4[i] <= qmax_x and
            max_y4[i] >= qmin_y and min_y4[i] <= qmax_y)
        {
            mask |= (@as(u32, 1) << @intCast(i));
        }
    }
    return mask;
}

/// 4-wide NEON BVH Kay-Kajiya ray-slab test returning 4-bit hit mask and optional 4 t_near values.
pub fn bvhRaySlab4(
    min_x4: *const [4]f32,
    min_y4: *const [4]f32,
    max_x4: *const [4]f32,
    max_y4: *const [4]f32,
    ox: f32,
    oy: f32,
    inv_dx: f32,
    inv_dy: f32,
    t_max: f32,
    out_tnear4: ?*[4]f32,
) u32 {
    if (comptime use_arm64_asm) {
        const out_ptr: ?[*]f32 = if (out_tnear4) |p| p else null;
        return arm64_asm.mf_asm_bvh_ray_slab4_f32(
            min_x4,
            min_y4,
            max_x4,
            max_y4,
            ox,
            oy,
            inv_dx,
            inv_dy,
            t_max,
            out_ptr,
        );
    }
    var mask: u32 = 0;
    for (0..4) |i| {
        const tx1 = (min_x4[i] - ox) * inv_dx;
        const tx2 = (max_x4[i] - ox) * inv_dx;
        const tmin_x = @min(tx1, tx2);
        const tmax_x = @max(tx1, tx2);
        const ty1 = (min_y4[i] - oy) * inv_dy;
        const ty2 = (max_y4[i] - oy) * inv_dy;
        const tmin_y = @min(ty1, ty2);
        const tmax_y = @max(ty1, ty2);
        const t_enter = @max(@max(tmin_x, tmin_y), 0.0);
        const t_exit = @min(@min(tmax_x, tmax_y), t_max);
        if (out_tnear4) |p| p[i] = t_enter;
        if (t_exit >= t_enter) mask |= (@as(u32, 1) << @intCast(i));
    }
    return mask;
}

/// 4-wide NEON LTTB bucket max-triangle-area index finder.
pub fn lttbBucketMaxIdx(xs: []const f32, ys: []const f32, ax: f32, ay: f32, avg_x: f32, avg_y: f32) usize {
    const n = @min(xs.len, ys.len);
    if (n <= 1) return 0;
    if (comptime use_arm64_asm) {
        return arm64_asm.mf_asm_lttb_bucket_f32(xs.ptr, ys.ptr, n, ax, ay, avg_x, avg_y);
    }
    const dx = ax - avg_x;
    const dy = avg_y - ay;
    var best_area: f32 = -1.0;
    var best_idx: usize = 0;
    for (0..n) |i| {
        const area = @abs(dx * (ys[i] - ay) - (ax - xs[i]) * dy);
        if (area > best_area) {
            best_area = area;
            best_idx = i;
        }
    }
    return best_idx;
}

/// 16-float/iter NEON elementwise multiply `dst[i] = a[i] * b[i]`.
pub fn mulF32(dst: []f32, a: []const f32, b: []const f32) void {
    const n = @min(dst.len, @min(a.len, b.len));
    if (n == 0) return;
    if (comptime use_arm64_asm) {
        arm64_asm.mf_asm_mul_f32(dst.ptr, a.ptr, b.ptr, n);
        return;
    }
    for (0..n) |i| dst[i] = a[i] * b[i];
}

/// 16-float/iter NEON mono-to-stereo FMA pan mix (`out_l += in*gl; out_r += in*gr`).
pub fn stereoGainPanF32(out_l: []f32, out_r: []f32, in_mono: []const f32, gain_l: f32, gain_r: f32) void {
    const n = @min(@min(out_l.len, out_r.len), in_mono.len);
    if (n == 0) return;
    if (comptime use_arm64_asm) {
        arm64_asm.mf_asm_stereo_gain_pan_f32(out_l.ptr, out_r.ptr, in_mono.ptr, n, gain_l, gain_r);
        return;
    }
    for (0..n) |i| {
        out_l[i] = @mulAdd(f32, in_mono[i], gain_l, out_l[i]);
        out_r[i] = @mulAdd(f32, in_mono[i], gain_r, out_r[i]);
    }
}

/// 8/4-wide NEON Pade [3/2] tanh approximation clamped to [-3, 3].
pub fn tanhApproxF32(dst: []f32, src: []const f32) void {
    const n = @min(dst.len, src.len);
    if (n == 0) return;
    if (comptime use_arm64_asm) {
        arm64_asm.mf_asm_tanh_approx_f32(dst.ptr, src.ptr, n);
        return;
    }
    for (0..n) |i| {
        const x = src[i];
        if (math.isNan(x)) {
            dst[i] = x;
        } else {
            const xc = @min(@as(f32, 3.0), @max(@as(f32, -3.0), x));
            const x2 = xc * xc;
            dst[i] = xc * (27.0 + x2) / (27.0 + 9.0 * x2);
        }
    }
}

/// 8/4-wide NEON sRGB->linear transfer curve (linear toe + degree-5 minimax polynomial).
pub fn srgbToLinearBatchF32(dst: []f32, src: []const f32) void {
    const n = @min(dst.len, src.len);
    if (n == 0) return;
    if (comptime use_arm64_asm) {
        arm64_asm.mf_asm_srgb_to_linear_f32(dst.ptr, src.ptr, n);
        return;
    }
    for (0..n) |i| {
        dst[i] = srgbChanToLinear(src[i]);
    }
}

// =========================================================================
// C-ABI Exports (mf_simd.h)
// =========================================================================
export fn mf_color_srgb_to_linear(srgb: Color4) Color4 {
    return srgbToLinear(srgb);
}

export fn mf_color_linear_to_srgb(lin: Color4) Color4 {
    return linearToSrgb(lin);
}

export fn mf_color_oklab_lerp(a: Color4, b: Color4, t: f32) Color4 {
    return oklabLerp(a, b, t);
}

export fn mf_simd_alpha_blend_batch(src: ?[*]const Color4, dst: ?[*]Color4, count: usize, premultiply_src: bool) void {
    const sp = src orelse return;
    const dp = dst orelse return;
    alphaBlendBatch(sp[0..count], dp[0..count], premultiply_src);
}

export fn mf_simd_premultiply_batch(colors: ?[*]Color4, count: usize) void {
    const cp = colors orelse return;
    premultiplyBatch(cp[0..count]);
}

export fn mf_simd_cull_rects(rects: ?[*]const Rect, count: usize, clip: Rect, out_visible: ?[*]u8) usize {
    const rp = rects orelse return 0;
    const vis_slice: ?[]u8 = if (out_visible) |vp| vp[0..count] else null;
    return cullRects(rp[0..count], clip, vis_slice);
}

export fn mf_simd_hit_test_first(rects: ?[*]const Rect, count: usize, px: f32, py: f32) i32 {
    const rp = rects orelse return -1;
    return hitTestFirst(rp[0..count], px, py);
}

export fn mf_simd_minmax_f32(data: ?[*]const f32, count: usize, out_min: ?*f32, out_max: ?*f32) bool {
    const dp = data orelse return false;
    const res = minmaxF32(dp[0..count]) orelse return false;
    if (out_min) |mn| mn.* = res.min;
    if (out_max) |mx| mx.* = res.max;
    return true;
}

export fn mf_simd_ema_smooth(input: ?[*]const f32, output: ?[*]f32, count: usize, alpha: f32) void {
    const ip = input orelse return;
    const op = output orelse return;
    emaSmooth(ip[0..count], op[0..count], alpha);
}

export fn mf_simd_dot4(a: ?*const [4]f32, b: ?*const [4]f32) f32 {
    const ap = a orelse return 0.0;
    const bp = b orelse return 0.0;
    return dot4(ap, bp);
}

export fn mf_simd_dot_f32(a: ?[*]const f32, b: ?[*]const f32, count: usize) f32 {
    const ap = a orelse return 0.0;
    const bp = b orelse return 0.0;
    return dotF32(ap[0..count], bp[0..count]);
}

export fn mf_simd_lerp_batch(a: ?[*]const f32, b: ?[*]const f32, out: ?[*]f32, count: usize, t: f32) void {
    const ap = a orelse return;
    const bp = b orelse return;
    const op = out orelse return;
    lerpBatch(ap[0..count], bp[0..count], op[0..count], t);
}

export fn mf_simd_is_ascii(ptr: ?[*]const u8, len: usize) bool {
    if (len == 0) return true;
    const p = ptr orelse return true;
    return isAscii(p[0..len]);
}

export fn mf_simd_cull_rects_aabb(
    xs: ?[*]const f32,
    ys: ?[*]const f32,
    ws: ?[*]const f32,
    hs: ?[*]const f32,
    count: usize,
    cx: f32,
    cy: f32,
    cw: f32,
    ch: f32,
    out_vis: ?[*]u8,
) usize {
    if (count == 0) return 0;
    const xp = xs orelse {
        if (out_vis) |vp| @memset(vp[0..count], 0);
        return 0;
    };
    const yp = ys orelse {
        if (out_vis) |vp| @memset(vp[0..count], 0);
        return 0;
    };
    const wp = ws orelse {
        if (out_vis) |vp| @memset(vp[0..count], 0);
        return 0;
    };
    const hp = hs orelse {
        if (out_vis) |vp| @memset(vp[0..count], 0);
        return 0;
    };
    const vis_slice: ?[]u8 = if (out_vis) |vp| vp[0..count] else null;
    return cullRectsAabbSoa(xp[0..count], yp[0..count], wp[0..count], hp[0..count], cx, cy, cw, ch, vis_slice);
}

export fn mf_simd_spring_step4_crit(
    x4: ?*[4]f32,
    v4: ?*[4]f32,
    target4: ?*const [4]f32,
    omega: f32,
    dt: f32,
    exp_neg_wdt: f32,
) void {
    const xp = x4 orelse return;
    const vp = v4 orelse return;
    const tp = target4 orelse return;
    springStep4Crit(xp, vp, tp, omega, dt, exp_neg_wdt);
}

// =========================================================================
// Zig Native Unit Tests
// =========================================================================
test "Oklab and sRGB round-trip accuracy and perceptual interpolation" {
    const red = Color4{ .r = 1.0, .g = 0.0, .b = 0.0, .a = 1.0 };
    const blue = Color4{ .r = 0.0, .g = 0.25, .b = 1.0, .a = 0.5 };
    const sample = Color4{ .r = 0.72, .g = 0.31, .b = 0.89, .a = 0.8 };

    const rt = linearToSrgb(srgbToLinear(sample));
    try std.testing.expectApproxEqAbs(sample.r, rt.r, 1e-5);
    try std.testing.expectApproxEqAbs(sample.g, rt.g, 1e-5);
    try std.testing.expectApproxEqAbs(sample.b, rt.b, 1e-5);
    try std.testing.expectApproxEqAbs(sample.a, rt.a, 1e-5);

    const end0 = oklabLerp(red, blue, 0.0);
    const end1 = oklabLerp(red, blue, 1.0);
    try std.testing.expectApproxEqAbs(red.r, end0.r, 1e-3);
    try std.testing.expectApproxEqAbs(blue.b, end1.b, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), end1.a, 1e-5);

    const mid = oklabLerp(red, blue, 0.5);
    try std.testing.expect(mid.r > 0.3 and mid.b > 0.3);
    try std.testing.expectApproxEqAbs(@as(f32, 0.75), mid.a, 1e-5);

    // NaN / Inf safety
    const bad = Color4{ .r = math.nan(f32), .g = math.inf(f32), .b = -math.inf(f32), .a = math.nan(f32) };
    const safe = oklabLerp(bad, blue, math.nan(f32));
    try std.testing.expect(math.isFinite(safe.r) and math.isFinite(safe.g) and math.isFinite(safe.b) and math.isFinite(safe.a));
}

test "4-wide NEON alphaBlendBatch matches exact Porter-Duff SrcOver" {
    var src: [11]Color4 = undefined;
    var dst: [11]Color4 = undefined;
    for (0..11) |i| {
        src[i] = .{ .r = 0.8, .g = 0.2, .b = 0.4, .a = 0.5 };
        dst[i] = .{ .r = 0.2, .g = 0.6, .b = 0.8, .a = 1.0 };
    }
    alphaBlendBatch(&src, &dst, true);
    for (dst) |c| {
        // out = src*0.5 + dst*0.5
        try std.testing.expectApproxEqAbs(@as(f32, 0.5), c.r, 1e-5);
        try std.testing.expectApproxEqAbs(@as(f32, 0.4), c.g, 1e-5);
        try std.testing.expectApproxEqAbs(@as(f32, 0.6), c.b, 1e-5);
        try std.testing.expectApproxEqAbs(@as(f32, 1.0), c.a, 1e-5);
    }
}

test "NEON cullRects and hitTestFirst across SIMD + scalar tails" {
    const clip = Rect{ .x = 10, .y = 10, .w = 100, .h = 100 };
    const rects = [_]Rect{
        .{ .x = 0, .y = 0, .w = 5, .h = 5 }, // outside left-top
        .{ .x = 5, .y = 5, .w = 10, .h = 10 }, // overlaps corner
        .{ .x = 20, .y = 20, .w = 30, .h = 30 }, // inside
        .{ .x = 110, .y = 20, .w = 10, .h = 10 }, // touching right edge (outside)
        .{ .x = 25, .y = 25, .w = 30, .h = 30 }, // inside & overlaps #2 (topmost!)
        .{ .x = 50, .y = 50, .w = 0, .h = 10 }, // zero-width (culled)
        .{ .x = 95, .y = 95, .w = 30, .h = 30 }, // overlaps bottom-right
    };
    var vis: [rects.len]u8 = undefined;
    const count = cullRects(&rects, clip, &vis);
    try std.testing.expectEqual(@as(usize, 4), count);
    try std.testing.expectEqualSlices(u8, &[_]u8{ 0, 1, 1, 0, 1, 0, 1 }, &vis);

    // Hit test at (30, 30) overlaps both index 2 and index 4 -> topmost (4) wins
    try std.testing.expectEqual(@as(i32, 4), hitTestFirst(&rects, 30, 30));
    try std.testing.expectEqual(@as(i32, 2), hitTestFirst(&rects, 22, 22));
    try std.testing.expectEqual(@as(i32, 6), hitTestFirst(&rects, 100, 100));
    try std.testing.expectEqual(@as(i32, -1), hitTestFirst(&rects, 500, 500));
    try std.testing.expectEqual(@as(i32, -1), hitTestFirst(&rects, math.nan(f32), 30));
}

test "NEON minmaxF32, emaSmooth, dot4 and lerpBatch edge cases" {
    const samples = [_]f32{ math.nan(f32), -4.5, 2.0, math.inf(f32), 99.25, 0.0, -12.75, 42.0, -math.inf(f32), 7.5, 3.0 };
    const mm = minmaxF32(&samples).?;
    try std.testing.expectApproxEqAbs(@as(f32, -12.75), mm.min, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 99.25), mm.max, 1e-6);

    const all_nan = [_]f32{ math.nan(f32), math.inf(f32), -math.inf(f32) };
    try std.testing.expect(minmaxF32(&all_nan) == null);
    try std.testing.expect(minmaxF32(&[_]f32{}) == null);

    // Compare NEON EMA against scalar recurrence across 37 samples
    var inp: [37]f32 = undefined;
    var out_simd: [37]f32 = undefined;
    var out_scal: [37]f32 = undefined;
    for (0..37) |i| inp[i] = @sin(@as(f32, @floatFromInt(i)) * 0.35) * 10.0;
    const alpha: f32 = 0.25;
    emaSmooth(&inp, &out_simd, alpha);
    out_scal[0] = inp[0];
    for (1..37) |i| out_scal[i] = (1.0 - alpha) * out_scal[i - 1] + alpha * inp[i];
    for (0..37) |i| {
        try std.testing.expectApproxEqAbs(out_scal[i], out_simd[i], 1e-4);
    }

    const va = [4]f32{ 1, 2, 3, 4 };
    const vb = [4]f32{ 5, 6, 7, 8 };
    try std.testing.expectApproxEqAbs(@as(f32, 70.0), dot4(&va, &vb), 1e-5);

    var la = [_]f32{ 0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100 };
    var lb = [_]f32{ 10, 20, 30, 40, 50, 60, 70, 80, 90, 100, 110 };
    var lo: [11]f32 = undefined;
    lerpBatch(&la, &lb, &lo, 0.5);
    for (0..11) |i| {
        try std.testing.expectApproxEqAbs(la[i] + 5.0, lo[i], 1e-5);
    }
}

test "16-byte NEON isAscii handles unaligned, empty, and every byte offset" {
    try std.testing.expect(isAscii(""));
    const ascii = "MetalForge ARM64 NEON SIMD fast path 0123456789 !@#$%^&*()_+[]{}";
    try std.testing.expect(isAscii(ascii));
    // Unaligned slices
    for (0..16) |off| {
        try std.testing.expect(isAscii(ascii[off..]));
    }
    // Single non-ASCII byte at every position from 0..64
    var buf: [65]u8 = @splat('A');
    for (0..65) |pos| {
        buf[pos] = 0x80;
        try std.testing.expect(!isAscii(&buf));
        buf[pos] = 'A';
    }
    try std.testing.expect(isAscii(&buf));
}

test "NEON cullRectsAabbSoa and springStep4Crit parity with AoS and scalar" {
    const xs = [_]f32{ 0, 5, 20, 110, 25, 50, 95 };
    const ys = [_]f32{ 0, 5, 20, 20, 25, 50, 95 };
    const ws = [_]f32{ 5, 10, 30, 10, 30, 0, 30 };
    const hs = [_]f32{ 5, 10, 30, 10, 30, 10, 30 };
    var vis: [7]u8 = undefined;
    const count = cullRectsAabbSoa(&xs, &ys, &ws, &hs, 10, 10, 100, 100, &vis);
    try std.testing.expectEqual(@as(usize, 4), count);
    try std.testing.expectEqualSlices(u8, &[_]u8{ 0, 1, 1, 0, 1, 0, 1 }, &vis);

    var x4 = [4]f32{ 0.0, 2.0, -5.0, 10.0 };
    var v4 = [4]f32{ 0.0, 1.0, -2.0, 0.5 };
    const t4 = [4]f32{ 1.0, 1.0, 1.0, 1.0 };
    const omega: f32 = 36.0;
    const dt: f32 = 1.0 / 120.0;
    const e = @exp(-omega * dt);
    for (0..120) |_| {
        springStep4Crit(&x4, &v4, &t4, omega, dt, e);
    }
    for (x4) |x| {
        try std.testing.expectApproxEqAbs(@as(f32, 1.0), x, 1e-3);
    }
}

test "Stage 5a ARM64 NEON v2 kernels via Zig wrappers" {
    // 1. utf8CountCodepoints
    const utf8_mix = "MetalForge 🚀 بِالْعَمَلِ 0123456789 ASCII fast-skip test padding 01234567890123456789!";
    var ref_cp: usize = 0;
    for (utf8_mix) |b| {
        if ((b & 0xC0) != 0x80) ref_cp += 1;
    }
    try std.testing.expectEqual(ref_cp, utf8CountCodepoints(utf8_mix));

    // 2. bvhAabbTest4 & bvhRaySlab4
    const mnx = [4]f32{ 0, 10, 20, -5 };
    const mny = [4]f32{ 0, 10, 20, -5 };
    const mxx = [4]f32{ 5, 15, 25, 1 };
    const mxy = [4]f32{ 5, 15, 25, 1 };
    try std.testing.expectEqual(@as(u32, 0b1001), bvhAabbTest4(&mnx, &mny, &mxx, &mxy, -1, -1, 2, 2));

    var tnear: [4]f32 = undefined;
    const hit_mask = bvhRaySlab4(&mnx, &mny, &mxx, &mxy, -2, 2, 1.0, 1e6, 50.0, &tnear);
    try std.testing.expectEqual(@as(u32, 0b0001), hit_mask);
    try std.testing.expectApproxEqAbs(@as(f32, 2.0), tnear[0], 1e-4);

    // 3. lttbBucketMaxIdx
    const lxs = [_]f32{ 1, 2, 3, 4, 5, 6, 7 };
    const lys = [_]f32{ 0, 1, 0, 9, 0, 2, 0 };
    try std.testing.expectEqual(@as(usize, 3), lttbBucketMaxIdx(&lxs, &lys, 0, 0, 8, 0));

    // 4. mulF32 & stereoGainPanF32
    var mdst: [19]f32 = undefined;
    var ma: [19]f32 = undefined;
    var mb: [19]f32 = undefined;
    var out_l: [19]f32 = @splat(1.0);
    var out_r: [19]f32 = @splat(2.0);
    for (0..19) |i| {
        ma[i] = @as(f32, @floatFromInt(i)) + 0.5;
        mb[i] = 2.0;
    }
    mulF32(&mdst, &ma, &mb);
    stereoGainPanF32(&out_l, &out_r, &ma, 0.25, 0.75);
    for (0..19) |i| {
        try std.testing.expectApproxEqAbs(ma[i] * 2.0, mdst[i], 1e-5);
        try std.testing.expectApproxEqAbs(1.0 + ma[i] * 0.25, out_l[i], 1e-5);
        try std.testing.expectApproxEqAbs(2.0 + ma[i] * 0.75, out_r[i], 1e-5);
    }

    // 5. tanhApproxF32
    const tin = [_]f32{ -10.0, -3.0, -1.0, 0.0, 1.0, 3.0, 10.0 };
    var tout: [7]f32 = undefined;
    tanhApproxF32(&tout, &tin);
    try std.testing.expectApproxEqAbs(@as(f32, -1.0), tout[0], 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, -1.0), tout[1], 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), tout[3], 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), tout[5], 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), tout[6], 1e-6);

    // 6. srgbToLinearBatchF32
    var sin_buf: [65]f32 = undefined;
    var sout_buf: [65]f32 = undefined;
    for (0..65) |i| sin_buf[i] = @as(f32, @floatFromInt(i)) / 64.0;
    srgbToLinearBatchF32(&sout_buf, &sin_buf);
    for (0..65) |i| {
        const ref = srgbChanToLinear(sin_buf[i]);
        try std.testing.expectApproxEqAbs(ref, sout_buf[i], 1e-4);
    }
}
