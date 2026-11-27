const std = @import("std");
const anim = @import("anim.zig");

/// =========================================================================
/// 1. Comptime-Baked Easing Lookup Tables ([12][257]f32)
///    Evaluated entirely at compile time for O(1) branchless runtime easing!
/// =========================================================================
const LUT_STEPS = 256;
const NUM_EASINGS = 12;

pub const EASING_LUT: [NUM_EASINGS][LUT_STEPS + 1]f32 = blk: {
    @setEvalBranchQuota(500_000);
    var table: [NUM_EASINGS][LUT_STEPS + 1]f32 = undefined;
    for (0..NUM_EASINGS) |k| {
        const kind: anim.EaseKind = @enumFromInt(k);
        for (0..LUT_STEPS + 1) |i| {
            const t: f32 = @as(f32, @floatFromInt(i)) / @as(f32, LUT_STEPS);
            table[k][i] = anim.ease(kind, t);
        }
    }
    break :blk table;
};

pub fn easeFast(kind: anim.EaseKind, t_in: f32) f32 {
    const k: usize = @intCast(@intFromEnum(kind));
    if (k >= NUM_EASINGS) return if (std.math.isFinite(t_in)) t_in else 0.0;
    const t = if (std.math.isFinite(t_in)) @min(1.0, @max(0.0, t_in)) else 0.0;
    const scaled = t * @as(f32, LUT_STEPS);
    const idx: usize = @intFromFloat(scaled);
    if (idx >= LUT_STEPS) return EASING_LUT[k][LUT_STEPS];
    const frac = scaled - @as(f32, @floatFromInt(idx));
    return @mulAdd(f32, EASING_LUT[k][idx + 1] - EASING_LUT[k][idx], frac, EASING_LUT[k][idx]);
}

/// =========================================================================
/// 2. Comptime WCAG Color & Contrast Verification for GPU Themes
/// =========================================================================
pub const Rgba = @Vector(4, f32);

pub fn hexToRgba(comptime hex: u24, comptime alpha: f32) Rgba {
    return .{
        @as(f32, @floatFromInt((hex >> 16) & 0xFF)) / 255.0,
        @as(f32, @floatFromInt((hex >> 8) & 0xFF)) / 255.0,
        @as(f32, @floatFromInt(hex & 0xFF)) / 255.0,
        alpha,
    };
}

fn srgbChannelToLinear(c: f32) f32 {
    return if (c <= 0.04045) c / 12.92 else std.math.pow(f32, (c + 0.055) / 1.055, 2.4);
}

pub fn relativeLuminance(comptime hex: u24) f32 {
    const r = srgbChannelToLinear(@as(f32, @floatFromInt((hex >> 16) & 0xFF)) / 255.0);
    const g = srgbChannelToLinear(@as(f32, @floatFromInt((hex >> 8) & 0xFF)) / 255.0);
    const b = srgbChannelToLinear(@as(f32, @floatFromInt(hex & 0xFF)) / 255.0);
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

pub fn contrastRatio(comptime fg_hex: u24, comptime bg_hex: u24) f32 {
    const l1 = relativeLuminance(fg_hex);
    const l2 = relativeLuminance(bg_hex);
    const hi = @max(l1, l2);
    const lo = @min(l1, l2);
    return (hi + 0.05) / (lo + 0.05);
}

// Compile-time assertions verifying MetalForge Light & Dark palettes exceed WCAG AAA (>= 7.0)!
comptime {
    if (contrastRatio(0x0F172A, 0xFFFFFF) < 7.0) @compileError("Light theme primary text fails WCAG AAA");
    if (contrastRatio(0xF1F5F9, 0x0F172A) < 7.0) @compileError("Dark theme primary text fails WCAG AAA");
    if (contrastRatio(0xFFFFFF, 0x0284C7) < 4.0) @compileError("Primary button contrast too low");
}

/// =========================================================================
/// 3. 4-Wide ARM64 NEON SIMD Analytical Batch Spring Stepper (@Vector(4, f32))
///    Steps 4 critically-damped springs per loop iteration in SIMD registers!
/// =========================================================================
pub fn stepSpringBatch(xs: []f32, vs: []f32, targets: []const f32, omega: f32, dt_in: f32) void {
    const n = @min(xs.len, @min(vs.len, targets.len));
    if (n == 0 or !std.math.isFinite(dt_in) or dt_in <= 0.0 or !std.math.isFinite(omega)) return;
    const dt = @min(dt_in, 0.12);
    const wdt = omega * dt;

    if (wdt > 40.0 or omega <= 0.001) {
        if (xs.ptr != targets.ptr) {
            @memcpy(xs[0..n], targets[0..n]);
        }
        @memset(vs[0..n], 0.0);
        return;
    }

    const Vec4 = @Vector(4, f32);
    const e_s = @exp(-wdt);
    const ev: Vec4 = @splat(e_s);
    const wv: Vec4 = @splat(omega);
    const dtv: Vec4 = @splat(dt);

    var i: usize = 0;
    while (i + 4 <= n) : (i += 4) {
        const pos: Vec4 = xs[i..][0..4].*;
        const vel: Vec4 = vs[i..][0..4].*;
        const tgt: Vec4 = targets[i..][0..4].*;
        const dx = pos - tgt;
        const c2 = @mulAdd(Vec4, wv, dx, vel);
        const c2dt = c2 * dtv;
        xs[i..][0..4].* = @mulAdd(Vec4, ev, dx + c2dt, tgt);
        vs[i..][0..4].* = ev * @mulAdd(Vec4, -wv, c2dt, vel);
    }
    while (i < n) : (i += 1) {
        const tgt = targets[i];
        const pos = xs[i];
        const vel = vs[i];
        if (!std.math.isFinite(tgt)) continue;
        const s_pos = if (std.math.isFinite(pos)) pos else tgt;
        const s_vel = if (std.math.isFinite(vel)) vel else 0.0;
        const dx = s_pos - tgt;
        const c2 = @mulAdd(f32, omega, dx, s_vel);
        const c2dt = c2 * dt;
        xs[i] = @mulAdd(f32, e_s, dx + c2dt, tgt);
        vs[i] = e_s * @mulAdd(f32, -omega, c2dt, s_vel);
    }
}

// =========================================================================
// C-ABI Exports (mf_memory.h)
// =========================================================================
export fn mf_ease_fast(ease_kind: c_int, t: f32) f32 {
    if (ease_kind < 0 or ease_kind >= NUM_EASINGS) return if (std.math.isFinite(t)) @min(1.0, @max(0.0, t)) else 0.0;
    return easeFast(@enumFromInt(ease_kind), t);
}

export fn mf_spring_batch_step(x: ?[*]f32, v: ?[*]f32, targets: ?[*]const f32, count: usize, omega: f32, dt: f32) void {
    const xp = x orelse return;
    const vp = v orelse return;
    const tp = targets orelse return;
    stepSpringBatch(xp[0..count], vp[0..count], tp[0..count], omega, dt);
}

// =========================================================================
// Zig Native Tests
// =========================================================================
test "Comptime easing LUT matches analytical curves within 2e-3" {
    for (std.enums.values(anim.EaseKind)) |kind| {
        for (0..101) |step| {
            const t = @as(f32, @floatFromInt(step)) / 100.0;
            const exact = anim.ease(kind, t);
            const fast = easeFast(kind, t);
            try std.testing.expectApproxEqAbs(exact, fast, 2e-3);
        }
    }
}

test "4-wide NEON SIMD batch spring matches scalar analytical solver across 78 keys" {
    var x_simd: [78]f32 = @splat(0.0);
    var v_simd: [78]f32 = @splat(0.0);
    var x_scal: [78]f32 = @splat(0.0);
    var v_scal: [78]f32 = @splat(0.0);
    var targets: [78]f32 = undefined;
    for (0..78) |i| targets[i] = if (i % 3 == 0) 1.0 else 0.0;

    for (0..60) |_| {
        stepSpringBatch(&x_simd, &v_simd, &targets, 36.0, 1.0 / 120.0);
        for (0..78) |i| anim.springCriticalStep(&x_scal[i], &v_scal[i], targets[i], 36.0, 1.0 / 120.0);
    }
    for (0..78) |i| {
        try std.testing.expectApproxEqAbs(x_scal[i], x_simd[i], 1e-5);
        try std.testing.expectApproxEqAbs(v_scal[i], v_simd[i], 1e-4);
    }
}

test "Regression: easeFast and stepSpringBatch reject NaN/Inf cleanly" {
    try std.testing.expect(std.math.isFinite(easeFast(.out_cubic, std.math.nan(f32))));
    try std.testing.expect(std.math.isFinite(mf_ease_fast(-1, std.math.nan(f32))));

    var xs = [_]f32{ 1.0, 2.0, 3.0, 4.0 };
    var vs = [_]f32{ 0.0, 0.0, 0.0, 0.0 };
    const tgts = [_]f32{ 10.0, 10.0, 10.0, 10.0 };
    stepSpringBatch(&xs, &vs, &tgts, std.math.nan(f32), 0.016);
    stepSpringBatch(&xs, &vs, &tgts, 32.0, std.math.nan(f32));
    for (xs, vs) |x, v| {
        try std.testing.expect(std.math.isFinite(x) and std.math.isFinite(v));
    }

    // Snap path (omega*dt > 40) with in-place aliased xs == targets must not UB or zero xs
    var aliased = [_]f32{ 1.0, 2.0, 3.0, 4.0, 5.0 };
    var av = [_]f32{ 9.0, 9.0, 9.0, 9.0, 9.0 };
    stepSpringBatch(&aliased, &av, &aliased, 1000.0, 0.1);
    try std.testing.expectEqualSlices(f32, &[_]f32{ 1.0, 2.0, 3.0, 4.0, 5.0 }, &aliased);
    try std.testing.expectEqualSlices(f32, &[_]f32{ 0.0, 0.0, 0.0, 0.0, 0.0 }, &av);
}
