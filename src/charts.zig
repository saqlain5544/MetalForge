const std = @import("std");
const builtin = @import("builtin");
const math = std.math;

const use_arm64_asm = builtin.cpu.arch == .aarch64 and builtin.os.tag == .macos;

const arm64_asm = struct {
    extern "c" fn mf_asm_fft_butterfly_f32(
        re: ?[*]f32,
        im: ?[*]f32,
        wr: ?[*]const f32,
        wi: ?[*]const f32,
        half_len: usize,
    ) void;
};

pub const MAX_TICKS: usize = 32;
pub const MAX_FFT_SIZE: usize = 1024;
pub const MIN_FFT_SIZE: usize = 64;

pub const GRAPH_MAX_NODES: usize = 128;
pub const GRAPH_MAX_PORTS: usize = 256;
pub const GRAPH_MAX_EDGES: usize = 256;

pub const ChartPoint = extern struct {
    x: f32 = 0.0,
    y: f32 = 0.0,
};

pub const NiceTicks = extern struct {
    nice_min: f32 = 0.0,
    nice_max: f32 = 1.0,
    step: f32 = 1.0,
    tick_count: u32 = 0,
    ticks: [MAX_TICKS]f32 = @splat(0.0),
    valid: bool = false,
};

pub const DonutSlice = extern struct {
    start_angle: f32 = 0.0,
    end_angle: f32 = 0.0,
    mid_angle: f32 = 0.0,
    fraction: f32 = 0.0,
    label_x: f32 = 0.0,
    label_y: f32 = 0.0,
    source_index: u32 = 0,
};

pub const OhlcBar = extern struct {
    open: f32 = 0.0,
    high: f32 = 0.0,
    low: f32 = 0.0,
    close: f32 = 0.0,
    volume: f32 = 0.0,
};

pub const OhlcBounds = extern struct {
    min_price: f32 = 0.0,
    max_price: f32 = 0.0,
    max_volume: f32 = 0.0,
    bullish_count: u32 = 0,
    bearish_count: u32 = 0,
    valid: bool = false,
};

pub const ChartHit = extern struct {
    index: i32 = -1,
    distance: f32 = 0.0,
    point_x: f32 = 0.0,
    point_y: f32 = 0.0,
};

// =========================================================================
// 1. LTTB Downsampling (O(N), Zero Malloc, NaN-Safe, <3ms for 1M points)
// =========================================================================
pub fn lttb(
    in_x_opt: ?[*]const f32,
    in_y: [*]const f32,
    in_count: u32,
    target_count: u32,
    out_points: [*]ChartPoint,
) u32 {
    if (in_count == 0 or target_count == 0) return 0;

    if (in_count <= target_count) {
        var written: u32 = 0;
        var i: u32 = 0;
        while (i < in_count) : (i += 1) {
            const x = if (in_x_opt) |xp| xp[i] else @as(f32, @floatFromInt(i));
            const y = in_y[i];
            if (math.isFinite(x) and math.isFinite(y)) {
                out_points[written] = .{ .x = x, .y = y };
                written += 1;
            }
        }
        return written;
    }

    // Locate first and last finite points
    var first_idx: u32 = 0;
    var found_first = false;
    while (first_idx < in_count) : (first_idx += 1) {
        const x = if (in_x_opt) |xp| xp[first_idx] else @as(f32, @floatFromInt(first_idx));
        if (math.isFinite(x) and math.isFinite(in_y[first_idx])) {
            found_first = true;
            break;
        }
    }
    if (!found_first) return 0;

    const first_x = if (in_x_opt) |xp| xp[first_idx] else @as(f32, @floatFromInt(first_idx));
    out_points[0] = .{ .x = first_x, .y = in_y[first_idx] };
    if (target_count == 1) return 1;

    var last_idx: u32 = in_count - 1;
    while (last_idx > first_idx) : (last_idx -= 1) {
        const x = if (in_x_opt) |xp| xp[last_idx] else @as(f32, @floatFromInt(last_idx));
        if (math.isFinite(x) and math.isFinite(in_y[last_idx])) break;
    }
    if (last_idx == first_idx) return 1;

    const last_x = if (in_x_opt) |xp| xp[last_idx] else @as(f32, @floatFromInt(last_idx));
    if (target_count == 2) {
        out_points[1] = .{ .x = last_x, .y = in_y[last_idx] };
        return 2;
    }

    const span = last_idx - first_idx;
    if (span + 1 <= target_count) {
        var written: u32 = 0;
        var i: u32 = first_idx;
        while (i <= last_idx) : (i += 1) {
            const x = if (in_x_opt) |xp| xp[i] else @as(f32, @floatFromInt(i));
            const y = in_y[i];
            if (math.isFinite(x) and math.isFinite(y)) {
                out_points[written] = .{ .x = x, .y = y };
                written += 1;
            }
        }
        return written;
    }

    const Vec2d = @Vector(2, f64);
    const every: f64 = @as(f64, @floatFromInt(span - 1)) / @as(f64, @floatFromInt(target_count - 2));
    var a_x: f64 = first_x;
    var a_y: f64 = in_y[first_idx];
    var out_idx: u32 = 1;

    if (in_x_opt) |xp| {
        const base64: u64 = @as(u64, first_idx) + 1;
        const last64: u64 = last_idx;
        var bucket: u32 = 0;
        while (bucket < target_count - 2) : (bucket += 1) {
            const b_f = @as(f64, @floatFromInt(bucket));
            const range_offs: u32 = @intCast(@min(base64 + @as(u64, @intFromFloat(@floor(b_f * every))), last64));
            var range_to: u32 = @intCast(@min(base64 + @as(u64, @intFromFloat(@floor((b_f + 1.0) * every))), last64));
            if (range_to <= range_offs) range_to = @min(range_offs + 1, last_idx);

            var avg_start = range_to;
            var avg_end: u32 = @intCast(@min(base64 + @as(u64, @intFromFloat(@floor((b_f + 2.0) * every))), last64 + 1));
            if (avg_start >= avg_end) {
                avg_start = last_idx;
                avg_end = last_idx + 1;
            }

            // Fast finite-sum pass in 2-wide f64 SIMD; falls back to scalar NaN-filter only if non-finite detected
            var sum_x_v: Vec2d = .{ 0.0, 0.0 };
            var sum_y_v: Vec2d = .{ 0.0, 0.0 };
            var j: u32 = avg_start;
            while (j + 2 <= avg_end) : (j += 2) {
                sum_x_v += Vec2d{ xp[j], xp[j + 1] };
                sum_y_v += Vec2d{ in_y[j], in_y[j + 1] };
            }
            var avg_x = sum_x_v[0] + sum_x_v[1];
            var avg_y = sum_y_v[0] + sum_y_v[1];
            while (j < avg_end) : (j += 1) {
                avg_x += xp[j];
                avg_y += in_y[j];
            }
            if (math.isFinite(avg_x) and math.isFinite(avg_y)) {
                const inv = 1.0 / @as(f64, @floatFromInt(avg_end - avg_start));
                avg_x *= inv;
                avg_y *= inv;
            } else {
                avg_x = 0.0;
                avg_y = 0.0;
                var avg_cnt: u32 = 0;
                j = avg_start;
                while (j < avg_end) : (j += 1) {
                    const vx = xp[j];
                    const vy = in_y[j];
                    if (math.isFinite(vx) and math.isFinite(vy)) {
                        avg_x += vx;
                        avg_y += vy;
                        avg_cnt += 1;
                    }
                }
                if (avg_cnt > 0) {
                    const inv = 1.0 / @as(f64, @floatFromInt(avg_cnt));
                    avg_x *= inv;
                    avg_y *= inv;
                } else {
                    avg_x = last_x;
                    avg_y = in_y[last_idx];
                }
            }

            const dx_ac = a_x - avg_x;
            const dy_ac = avg_y - a_y;
            const c_const = -(dx_ac * a_y + a_x * dy_ac);
            const dx_v: Vec2d = @splat(dx_ac);
            const dy_v: Vec2d = @splat(dy_ac);
            const cc_v: Vec2d = @splat(c_const);

            var max_area: f64 = -1.0;
            var best_x: f32 = @floatCast(a_x);
            var best_y: f32 = @floatCast(a_y);
            var found = false;

            var k: u32 = range_offs;
            while (k + 4 <= range_to) : (k += 4) {
                const px01 = Vec2d{ xp[k], xp[k + 1] };
                const py01 = Vec2d{ in_y[k], in_y[k + 1] };
                const px23 = Vec2d{ xp[k + 2], xp[k + 3] };
                const py23 = Vec2d{ in_y[k + 2], in_y[k + 3] };
                const a01 = @abs(dx_v * py01 + dy_v * px01 + cc_v);
                const a23 = @abs(dx_v * py23 + dy_v * px23 + cc_v);
                const m = @max(a01, a23);
                if (@max(m[0], m[1]) > max_area) {
                    inline for (0..4) |lane| {
                        const px = xp[k + lane];
                        const py = in_y[k + lane];
                        const area = if (lane < 2) a01[lane] else a23[lane - 2];
                        if (area > max_area and math.isFinite(px) and math.isFinite(py)) {
                            max_area = area;
                            best_x = px;
                            best_y = py;
                            found = true;
                        }
                    }
                }
            }
            while (k < range_to) : (k += 1) {
                const px = xp[k];
                const py = in_y[k];
                const area = @abs(dx_ac * @as(f64, py) + dy_ac * @as(f64, px) + c_const);
                if (area > max_area and math.isFinite(px) and math.isFinite(py)) {
                    max_area = area;
                    best_x = px;
                    best_y = py;
                    found = true;
                }
            }
            if (found) {
                out_points[out_idx] = .{ .x = best_x, .y = best_y };
                out_idx += 1;
                a_x = best_x;
                a_y = best_y;
            }
        }
    } else {
        // Fast specialized branch for implicit X = 0, 1, 2, ... (4-wide NEON + O(1) arithmetic avg_x!)
        const base64: u64 = @as(u64, first_idx) + 1;
        const last64: u64 = last_idx;
        var bucket: u32 = 0;
        while (bucket < target_count - 2) : (bucket += 1) {
            const b_f = @as(f64, @floatFromInt(bucket));
            const range_offs: u32 = @intCast(@min(base64 + @as(u64, @intFromFloat(@floor(b_f * every))), last64));
            var range_to: u32 = @intCast(@min(base64 + @as(u64, @intFromFloat(@floor((b_f + 1.0) * every))), last64));
            if (range_to <= range_offs) range_to = @min(range_offs + 1, last_idx);

            var avg_start = range_to;
            var avg_end: u32 = @intCast(@min(base64 + @as(u64, @intFromFloat(@floor((b_f + 2.0) * every))), last64 + 1));
            if (avg_start >= avg_end) {
                avg_start = last_idx;
                avg_end = last_idx + 1;
            }

            // 8-point unrolled f32 SIMD sum of in_y; if finite, avg_x is exact O(1) midpoint!
            const Vec4 = @Vector(4, f32);
            var sy0: Vec4 = @splat(0.0);
            var sy1: Vec4 = @splat(0.0);
            var j: u32 = avg_start;
            while (j + 8 <= avg_end) : (j += 8) {
                sy0 += @as(Vec4, in_y[j..][0..4].*);
                sy1 += @as(Vec4, in_y[j + 4 ..][0..4].*);
            }
            const sy_tot = sy0 + sy1;
            var avg_y: f64 = @as(f64, sy_tot[0]) + @as(f64, sy_tot[1]) + @as(f64, sy_tot[2]) + @as(f64, sy_tot[3]);
            while (j < avg_end) : (j += 1) {
                avg_y += in_y[j];
            }
            var avg_x: f64 = undefined;
            if (math.isFinite(avg_y)) {
                const cnt = avg_end - avg_start;
                avg_x = 0.5 * @as(f64, @floatFromInt(@as(u64, avg_start) + @as(u64, avg_end - 1)));
                avg_y /= @as(f64, @floatFromInt(cnt));
            } else {
                avg_x = 0.0;
                avg_y = 0.0;
                var avg_cnt: u32 = 0;
                j = avg_start;
                while (j < avg_end) : (j += 1) {
                    const vy = in_y[j];
                    if (math.isFinite(vy)) {
                        avg_x += @as(f64, @floatFromInt(j));
                        avg_y += vy;
                        avg_cnt += 1;
                    }
                }
                if (avg_cnt > 0) {
                    const inv = 1.0 / @as(f64, @floatFromInt(avg_cnt));
                    avg_x *= inv;
                    avg_y *= inv;
                } else {
                    avg_x = last_x;
                    avg_y = in_y[last_idx];
                }
            }

            const dx_ac = a_x - avg_x;
            const dy_ac = avg_y - a_y;
            const c_const = -(dx_ac * a_y + a_x * dy_ac);
            // Shift origin to range_offs in f64 so f32 SIMD inner loop has zero catastrophic cancellation!
            const c_shifted: f32 = @floatCast(c_const + @as(f64, @floatFromInt(range_offs)) * dy_ac);
            const dx_f: f32 = @floatCast(dx_ac);
            const dy_f: f32 = @floatCast(dy_ac);
            const dx_v: Vec4 = @splat(dx_f);
            const step8_v: Vec4 = @splat(8.0 * dy_f);

            var max_area: f32 = -1.0;
            var best_k: u32 = range_offs;
            var best_y: f32 = @floatCast(a_y);
            var found = false;

            var k: u32 = range_offs;
            var ramp03 = Vec4{
                c_shifted,
                c_shifted + dy_f,
                c_shifted + 2.0 * dy_f,
                c_shifted + 3.0 * dy_f,
            };
            var ramp47 = Vec4{
                c_shifted + 4.0 * dy_f,
                c_shifted + 5.0 * dy_f,
                c_shifted + 6.0 * dy_f,
                c_shifted + 7.0 * dy_f,
            };
            while (k + 8 <= range_to) : (k += 8) {
                const py03: Vec4 = in_y[k..][0..4].*;
                const py47: Vec4 = in_y[k + 4 ..][0..4].*;
                const a03 = @abs(dx_v * py03 + ramp03);
                const a47 = @abs(dx_v * py47 + ramp47);
                const m4 = @max(a03, a47);
                if (@reduce(.Max, m4) > max_area) {
                    inline for (0..8) |lane| {
                        const py = in_y[k + lane];
                        const area = if (lane < 4) a03[lane] else a47[lane - 4];
                        if (area > max_area and math.isFinite(py)) {
                            max_area = area;
                            best_k = k + @as(u32, @intCast(lane));
                            best_y = py;
                            found = true;
                        }
                    }
                }
                ramp03 += step8_v;
                ramp47 += step8_v;
            }
            while (k < range_to) : (k += 1) {
                const py = in_y[k];
                const area: f32 = @floatCast(@abs(dx_ac * @as(f64, py) + @as(f64, @floatFromInt(k)) * dy_ac + c_const));
                if (area > max_area and math.isFinite(py)) {
                    max_area = area;
                    best_k = k;
                    best_y = py;
                    found = true;
                }
            }
            if (found) {
                const best_x: f32 = @floatFromInt(best_k);
                out_points[out_idx] = .{ .x = best_x, .y = best_y };
                out_idx += 1;
                a_x = best_x;
                a_y = best_y;
            }
        }
    }

    out_points[out_idx] = .{ .x = last_x, .y = in_y[last_idx] };
    return out_idx + 1;
}

// =========================================================================
// 2. Wilkinson / Heckbert Nice Axis Ticks
// =========================================================================
fn niceNum(range: f64, round: bool) f64 {
    if (range <= 0.0 or !math.isFinite(range)) return 1.0;
    const exp = @floor(@log10(range));
    const pow10 = math.pow(f64, 10.0, exp);
    const frac = range / pow10;
    const nice_frac: f64 = if (round) blk: {
        if (frac < 1.5) break :blk 1.0;
        if (frac < 2.25) break :blk 2.0;
        if (frac < 3.5) break :blk 2.5;
        if (frac < 7.5) break :blk 5.0;
        break :blk 10.0;
    } else blk: {
        if (frac <= 1.0) break :blk 1.0;
        if (frac <= 2.0) break :blk 2.0;
        if (frac <= 5.0) break :blk 5.0;
        break :blk 10.0;
    };
    return nice_frac * pow10;
}

pub fn niceTicks(min_in: f32, max_in: f32, desired_in: u32) NiceTicks {
    if (!math.isFinite(min_in) or !math.isFinite(max_in)) return .{};

    var lo: f64 = @min(min_in, max_in);
    var hi: f64 = @max(min_in, max_in);
    const desired: u32 = @max(2, @min(MAX_TICKS, desired_in));

    if (@abs(hi - lo) < 1e-12) {
        if (@abs(lo) < 1e-12) {
            lo = 0.0;
            hi = 1.0;
        } else {
            const pad = @max(@abs(lo) * 0.1, 1e-6);
            lo -= pad;
            hi += pad;
        }
    }

    const nice_range = niceNum(hi - lo, false);
    var step = niceNum(nice_range / @as(f64, @floatFromInt(desired - 1)), true);
    if (!math.isFinite(step) or step <= 0.0) return .{};

    var nice_min = @floor(lo / step) * step;
    var nice_max = @ceil(hi / step) * step;

    // Ensure tick count fits in MAX_TICKS (guard against overflow near f64 limits)
    while (((nice_max - nice_min) / step) + 1.5 > @as(f64, MAX_TICKS)) {
        const next_step = step * 2.0;
        if (!math.isFinite(next_step)) return .{};
        step = next_step;
        nice_min = @floor(lo / step) * step;
        nice_max = @ceil(hi / step) * step;
    }

    const f32_max: f64 = math.floatMax(f32);
    if (!math.isFinite(nice_min) or !math.isFinite(nice_max) or
        step > f32_max or @abs(nice_min) > f32_max or @abs(nice_max) > f32_max)
    {
        return .{};
    }

    var res = NiceTicks{
        .nice_min = @floatCast(nice_min),
        .nice_max = @floatCast(nice_max),
        .step = @floatCast(step),
        .valid = true,
    };

    const eps = step * 1e-5;
    var count: u32 = 0;
    var v = nice_min;
    while (v <= nice_max + eps and count < MAX_TICKS) : (v += step) {
        const snapped = if (@abs(v) < eps) 0.0 else v;
        const clamped = @max(-f32_max, @min(f32_max, snapped));
        res.ticks[count] = @floatCast(clamped);
        count += 1;
    }
    res.tick_count = count;
    if (count > 0) {
        res.nice_min = res.ticks[0];
        res.nice_max = res.ticks[count - 1];
    } else {
        res.valid = false;
    }
    return res;
}

// =========================================================================
// 3. Zero-Alloc In-Place N/2-Complex Real FFT (64..1024) with Contiguous SIMD Twiddles
// =========================================================================
const TWIDDLE_HALF = MAX_FFT_SIZE / 2;
const MAX_HALF_FFT = MAX_FFT_SIZE / 2; // 512

const FFT_COS: [TWIDDLE_HALF]f32 align(16) = blk: {
    @setEvalBranchQuota(20000);
    var tab: [TWIDDLE_HALF]f32 = undefined;
    for (0..TWIDDLE_HALF) |k| {
        const ang = -2.0 * math.pi * (@as(f64, @floatFromInt(k)) / @as(f64, MAX_FFT_SIZE));
        tab[k] = @floatCast(@cos(ang));
    }
    break :blk tab;
};

const FFT_SIN: [TWIDDLE_HALF]f32 align(16) = blk: {
    @setEvalBranchQuota(20000);
    var tab: [TWIDDLE_HALF]f32 = undefined;
    for (0..TWIDDLE_HALF) |k| {
        const ang = -2.0 * math.pi * (@as(f64, @floatFromInt(k)) / @as(f64, MAX_FFT_SIZE));
        tab[k] = @floatCast(@sin(ang));
    }
    break :blk tab;
};

const FFT_STAGE_COS: [MAX_HALF_FFT]f32 align(16) = blk: {
    @setEvalBranchQuota(20000);
    var tab: [MAX_HALF_FFT]f32 = @splat(1.0);
    var hl: usize = 1;
    while (hl < MAX_HALF_FFT) : (hl <<= 1) {
        const fl = hl << 1;
        for (0..hl) |k| {
            const ang = -2.0 * math.pi * (@as(f64, @floatFromInt(k)) / @as(f64, @floatFromInt(fl)));
            tab[hl + k] = @floatCast(@cos(ang));
        }
    }
    break :blk tab;
};

const FFT_STAGE_SIN: [MAX_HALF_FFT]f32 align(16) = blk: {
    @setEvalBranchQuota(20000);
    var tab: [MAX_HALF_FFT]f32 = @splat(0.0);
    var hl: usize = 1;
    while (hl < MAX_HALF_FFT) : (hl <<= 1) {
        const fl = hl << 1;
        for (0..hl) |k| {
            const ang = -2.0 * math.pi * (@as(f64, @floatFromInt(k)) / @as(f64, @floatFromInt(fl)));
            tab[hl + k] = @floatCast(@sin(ang));
        }
    }
    break :blk tab;
};

const FFT_BITREV9: [MAX_HALF_FFT]u16 = blk: {
    @setEvalBranchQuota(20000);
    var tab: [MAX_HALF_FFT]u16 = undefined;
    for (0..MAX_HALF_FFT) |i| {
        const x: u9 = @intCast(i);
        tab[i] = @bitReverse(x);
    }
    break :blk tab;
};

const FFT_HANN1024: [MAX_FFT_SIZE]f32 align(16) = blk: {
    @setEvalBranchQuota(20000);
    var tab: [MAX_FFT_SIZE]f32 = undefined;
    for (0..MAX_FFT_SIZE) |i| {
        const ang = 2.0 * math.pi * (@as(f64, @floatFromInt(i)) / @as(f64, MAX_FFT_SIZE));
        tab[i] = @floatCast(0.5 * (1.0 - @cos(ang)));
    }
    break :blk tab;
};

pub fn fftRealMagnitude(
    samples: []const f32,
    apply_hann_window: bool,
    out_linear: ?[]f32,
    out_db: ?[]f32,
) u32 {
    const n = samples.len;
    if (n < MIN_FFT_SIZE or n > MAX_FFT_SIZE or !math.isPowerOfTwo(n)) return 0;

    // Pack N real samples into M = N/2 complex samples z[k] = x[2k] + i*x[2k+1] in bit-reversed order!
    const m = n >> 1;
    const log2_m: u4 = @intCast(@ctz(m));
    const rev_shift: u4 = 9 - log2_m;
    const hann_stride = MAX_FFT_SIZE / n;

    var re: [MAX_HALF_FFT]f32 align(16) = undefined;
    var im: [MAX_HALF_FFT]f32 align(16) = undefined;

    const Vec4 = @Vector(4, f32);
    const zero4: Vec4 = @splat(0.0);

    if (apply_hann_window) {
        if (hann_stride == 1) {
            // Vectorized 4-wide NEON Hann window apply + branchless finite sanitize for 1024-pt FFT
            var k: usize = 0;
            while (k < m) : (k += 2) {
                const s_idx = k << 1;
                const sv: Vec4 = samples[s_idx..][0..4].*;
                const hv: Vec4 = FFT_HANN1024[s_idx..][0..4].*;
                const diff = sv - sv;
                const clean = @select(f32, diff == zero4, sv, zero4);
                const w = clean * hv;
                const j0: usize = FFT_BITREV9[k];
                const j1: usize = FFT_BITREV9[k + 1];
                re[j0] = w[0];
                im[j0] = w[1];
                re[j1] = w[2];
                im[j1] = w[3];
            }
        } else {
            for (0..m) |k| {
                const s_idx = k << 1;
                const r0 = samples[s_idx];
                const r1 = samples[s_idx + 1];
                const c0 = if (math.isFinite(r0)) r0 else 0.0;
                const c1 = if (math.isFinite(r1)) r1 else 0.0;
                const j: usize = FFT_BITREV9[k] >> rev_shift;
                re[j] = c0 * FFT_HANN1024[s_idx * hann_stride];
                im[j] = c1 * FFT_HANN1024[(s_idx + 1) * hann_stride];
            }
        }
    } else {
        var k: usize = 0;
        while (k < m) : (k += 2) {
            const s_idx = k << 1;
            const sv: Vec4 = samples[s_idx..][0..4].*;
            const diff = sv - sv;
            const clean = @select(f32, diff == zero4, sv, zero4);
            const j0: usize = FFT_BITREV9[k] >> rev_shift;
            const j1: usize = FFT_BITREV9[k + 1] >> rev_shift;
            re[j0] = clean[0];
            im[j0] = clean[1];
            re[j1] = clean[2];
            im[j1] = clean[3];
        }
    }

    // Specialized Stage 1 (half_len == 1, twiddle == (1, 0))
    {
        var s: usize = 0;
        while (s < m) : (s += 2) {
            const ar = re[s];
            const ai = im[s];
            const br = re[s + 1];
            const bi = im[s + 1];
            re[s] = ar + br;
            im[s] = ai + bi;
            re[s + 1] = ar - br;
            im[s + 1] = ai - bi;
        }
    }

    // Specialized Stage 2 (half_len == 2, twiddles == (1, 0) and (0, -1), zero multiplies!)
    {
        var s: usize = 0;
        while (s < m) : (s += 4) {
            const r0 = re[s];
            const im0 = im[s];
            const r2 = re[s + 2];
            const im2 = im[s + 2];
            re[s] = r0 + r2;
            im[s] = im0 + im2;
            re[s + 2] = r0 - r2;
            im[s + 2] = im0 - im2;

            const r1 = re[s + 1];
            const im1 = im[s + 1];
            const r3 = re[s + 3];
            const im3 = im[s + 3];
            re[s + 1] = r1 + im3;
            im[s + 1] = im1 - r3;
            re[s + 3] = r1 - im3;
            im[s + 3] = im1 + r3;
        }
    }

    // Remaining Cooley-Tukey DIT stages (half_len >= 4) using inline 4-wide NEON at half_len == 4
    // and 8-wide dual-pipe ARM64 NEON ASM (`mf_asm_fft_butterfly_f32`) for half_len >= 8!
    var half_len: usize = 4;
    while (half_len < m) : (half_len <<= 1) {
        const full_len = half_len << 1;
        var start: usize = 0;
        if (use_arm64_asm and half_len >= 8) {
            const wr_ptr: [*]const f32 = FFT_STAGE_COS[half_len..].ptr;
            const wi_ptr: [*]const f32 = FFT_STAGE_SIN[half_len..].ptr;
            while (start < m) : (start += full_len) {
                arm64_asm.mf_asm_fft_butterfly_f32(
                    re[start..].ptr,
                    im[start..].ptr,
                    wr_ptr,
                    wi_ptr,
                    half_len,
                );
            }
        } else {
            while (start < m) : (start += full_len) {
                var k: usize = 0;
                while (k < half_len) : (k += 4) {
                    const tw_off = half_len + k;
                    const wr: Vec4 = FFT_STAGE_COS[tw_off..][0..4].*;
                    const wi: Vec4 = FFT_STAGE_SIN[tw_off..][0..4].*;
                    const u = start + k;
                    const v = u + half_len;
                    const ur: Vec4 = re[u..][0..4].*;
                    const ui: Vec4 = im[u..][0..4].*;
                    const vr: Vec4 = re[v..][0..4].*;
                    const vi: Vec4 = im[v..][0..4].*;
                    const tr = wr * vr - wi * vi;
                    const ti = wr * vi + wi * vr;
                    re[u..][0..4].* = ur + tr;
                    im[u..][0..4].* = ui + ti;
                    re[v..][0..4].* = ur - tr;
                    im[v..][0..4].* = ui - ti;
                }
            }
        }
    }

    // Unpack N/2+1 real-FFT magnitudes (in f64 for overflow safety on extreme-amplitude inputs)
    const bins = m + 1;
    const win_gain: f64 = if (apply_hann_window) 0.5 else 1.0;
    const dc_scale: f64 = 1.0 / (@as(f64, @floatFromInt(n)) * win_gain);
    const ac_scale: f64 = 2.0 * dc_scale;
    const f32_max: f64 = math.floatMax(f32);
    const tw_step = MAX_FFT_SIZE / n;

    var mag: [MAX_HALF_FFT + 1]f32 = undefined;
    {
        const m0 = @abs(@as(f64, re[0]) + @as(f64, im[0])) * dc_scale;
        const mm = @abs(@as(f64, re[0]) - @as(f64, im[0])) * dc_scale;
        mag[0] = if (math.isFinite(m0)) @floatCast(@min(m0, f32_max)) else @floatCast(f32_max);
        mag[m] = if (math.isFinite(mm)) @floatCast(@min(mm, f32_max)) else @floatCast(f32_max);
    }
    const half_m = m >> 1;
    {
        const hr: f64 = re[half_m];
        const hi: f64 = im[half_m];
        const mh = @sqrt(hr * hr + hi * hi) * ac_scale;
        mag[half_m] = if (math.isFinite(mh)) @floatCast(@min(mh, f32_max)) else @floatCast(f32_max);
    }

    var k: usize = 1;
    var tw_idx: usize = tw_step;
    if (tw_step == 1) {
        // Vectorized 4-wide NEON real-FFT magnitude unpack (falls back to f64 only on extreme overflow)
        const half_v: Vec4 = @splat(0.5);
        const neg_half_v: Vec4 = @splat(-0.5);
        const ac_v: Vec4 = @splat(@floatCast(ac_scale));
        const rev_mask = @Vector(4, i32){ 3, 2, 1, 0 };
        while (k + 4 <= half_m) : ({
            k += 4;
            tw_idx += 4;
        }) {
            const zkr: Vec4 = re[k..][0..4].*;
            const zki: Vec4 = im[k..][0..4].*;
            const mk_lo = m - (k + 3);
            const zmr = @shuffle(f32, @as(Vec4, re[mk_lo..][0..4].*), undefined, rev_mask);
            const zmi = @shuffle(f32, @as(Vec4, im[mk_lo..][0..4].*), undefined, rev_mask);

            const er = half_v * (zkr + zmr);
            const ei = half_v * (zki - zmi);
            const or_ = half_v * (zki + zmi);
            const oi = neg_half_v * (zkr - zmr);

            const wr: Vec4 = FFT_COS[tw_idx..][0..4].*;
            const wi: Vec4 = FFT_SIN[tw_idx..][0..4].*;
            const tr = wr * or_ - wi * oi;
            const ti = wr * oi + wi * or_;

            const xkr = er + tr;
            const xki = ei + ti;
            const xmr = er - tr;
            const xmi = ti - ei;

            const mk_sq = xkr * xkr + xki * xki;
            const mmk_sq = xmr * xmr + xmi * xmi;
            const mk_v = @sqrt(mk_sq) * ac_v;
            const mmk_v = @sqrt(mmk_sq) * ac_v;
            const check = (mk_v - mk_v) + (mmk_v - mmk_v);
            if (@reduce(.And, check == zero4)) {
                mag[k..][0..4].* = mk_v;
                mag[mk_lo..][0..4].* = @shuffle(f32, mmk_v, undefined, rev_mask);
            } else {
                for (0..4) |lane| {
                    const kl = k + lane;
                    const mkl = m - kl;
                    const zkr_d: f64 = re[kl];
                    const zki_d: f64 = im[kl];
                    const zmr_d: f64 = re[mkl];
                    const zmi_d: f64 = im[mkl];
                    const er_d = 0.5 * (zkr_d + zmr_d);
                    const ei_d = 0.5 * (zki_d - zmi_d);
                    const or_d = 0.5 * (zki_d + zmi_d);
                    const oi_d = -0.5 * (zkr_d - zmr_d);
                    const wr_d: f64 = FFT_COS[tw_idx + lane];
                    const wi_d: f64 = FFT_SIN[tw_idx + lane];
                    const tr_d = wr_d * or_d - wi_d * oi_d;
                    const ti_d = wr_d * oi_d + wi_d * or_d;
                    const xkr_d = er_d + tr_d;
                    const xki_d = ei_d + ti_d;
                    const xmr_d = er_d - tr_d;
                    const xmi_d = ti_d - ei_d;
                    const mv1 = @sqrt(xkr_d * xkr_d + xki_d * xki_d) * ac_scale;
                    const mv2 = @sqrt(xmr_d * xmr_d + xmi_d * xmi_d) * ac_scale;
                    mag[kl] = if (math.isFinite(mv1)) @floatCast(@min(mv1, f32_max)) else @floatCast(f32_max);
                    mag[mkl] = if (math.isFinite(mv2)) @floatCast(@min(mv2, f32_max)) else @floatCast(f32_max);
                }
            }
        }
    }
    while (k < half_m) : ({
        k += 1;
        tw_idx += tw_step;
    }) {
        const mk = m - k;
        const zkr: f64 = re[k];
        const zki: f64 = im[k];
        const zmr: f64 = re[mk];
        const zmi: f64 = im[mk];

        const er = 0.5 * (zkr + zmr);
        const ei = 0.5 * (zki - zmi);
        const or_ = 0.5 * (zki + zmi);
        const oi = -0.5 * (zkr - zmr);

        const wr: f64 = FFT_COS[tw_idx];
        const wi: f64 = FFT_SIN[tw_idx];
        const tr = wr * or_ - wi * oi;
        const ti = wr * oi + wi * or_;

        const xkr = er + tr;
        const xki = ei + ti;
        const xmr = er - tr;
        const xmi = ti - ei;

        const mk_v = @sqrt(xkr * xkr + xki * xki) * ac_scale;
        const mmk_v = @sqrt(xmr * xmr + xmi * xmi) * ac_scale;
        mag[k] = if (math.isFinite(mk_v)) @floatCast(@min(mk_v, f32_max)) else @floatCast(f32_max);
        mag[mk] = if (math.isFinite(mmk_v)) @floatCast(@min(mmk_v, f32_max)) else @floatCast(f32_max);
    }

    if (out_linear) |ol| {
        const copy_n = @min(bins, ol.len);
        @memcpy(ol[0..copy_n], mag[0..copy_n]);
    }
    if (out_db) |od| {
        const copy_n = @min(bins, od.len);
        const log2_to_db: f32 = 20.0 / math.log2(10.0);
        const log2_to_db_v: Vec4 = @splat(log2_to_db);
        const min_mag_v: Vec4 = @splat(1e-6);
        const db_lo_v: Vec4 = @splat(-120.0);
        const db_hi_v: Vec4 = @splat(20.0);
        const Vec4u = @Vector(4, u32);
        const Vec4i = @Vector(4, i32);
        const one_v: Vec4 = @splat(1.0);
        const c1: Vec4 = @splat(1.44254494);
        const c2: Vec4 = @splat(-0.71814526);
        const c3: Vec4 = @splat(0.45754920);
        const c4: Vec4 = @splat(-0.18194888);

        var idx: usize = 0;
        while (idx + 4 <= copy_n) : (idx += 4) {
            const clamped = @max(@as(Vec4, mag[idx..][0..4].*), min_mag_v);
            const bits: Vec4u = @bitCast(clamped);
            const exp_i: Vec4i = @as(Vec4i, @intCast((bits >> @as(Vec4u, @splat(23))) & @as(Vec4u, @splat(0xFF)))) - @as(Vec4i, @splat(127));
            const m_bits = (bits & @as(Vec4u, @splat(0x007FFFFF))) | @as(Vec4u, @splat(0x3F800000));
            const mf: Vec4 = @bitCast(m_bits);
            const f = mf - one_v;
            const log2_v = @as(Vec4, @floatFromInt(exp_i)) + f * (c1 + f * (c2 + f * (c3 + f * c4)));
            const db = log2_to_db_v * log2_v;
            od[idx..][0..4].* = @max(db_lo_v, @min(db_hi_v, db));
        }
        while (idx < copy_n) : (idx += 1) {
            const clamped = @max(mag[idx], 1e-6);
            const db = log2_to_db * @log2(clamped);
            od[idx] = @max(-120.0, @min(20.0, db));
        }
    }

    return @intCast(bins);
}

// =========================================================================
// 4. Pie / Donut Slice Geometry, OHLC Bounds & Series Hit Testing
// =========================================================================
pub fn donutSlices(
    values: []const f32,
    start_angle_rad: f32,
    pad_angle_rad: f32,
    cx: f32,
    cy: f32,
    label_radius: f32,
    out_slices: []DonutSlice,
) u32 {
    if (values.len == 0 or out_slices.len == 0) return 0;

    var total: f64 = 0.0;
    var positive_count: u32 = 0;
    for (values) |v| {
        if (math.isFinite(v) and v > 0.0) {
            total += v;
            positive_count += 1;
        }
    }
    if (total <= 0.0 or positive_count == 0) return 0;

    const start_ang: f64 = if (math.isFinite(start_angle_rad)) start_angle_rad else -math.pi * 0.5;
    const pad_req: f64 = if (math.isFinite(pad_angle_rad) and pad_angle_rad > 0.0) pad_angle_rad else 0.0;
    const pad = if (positive_count > 1) @min(pad_req, (math.pi / @as(f64, @floatFromInt(positive_count)))) else 0.0;
    const safe_cx: f32 = if (math.isFinite(cx)) cx else 0.0;
    const safe_cy: f32 = if (math.isFinite(cy)) cy else 0.0;
    const safe_r: f32 = if (math.isFinite(label_radius) and label_radius >= 0.0) label_radius else 0.0;

    var cur_ang = start_ang;
    var written: u32 = 0;
    for (values, 0..) |v, idx| {
        if (!math.isFinite(v) or v <= 0.0) continue;
        if (written >= out_slices.len) break;

        const frac = @as(f64, v) / total;
        const sweep = frac * (2.0 * math.pi);
        const half_pad = @min(pad * 0.5, sweep * 0.25);
        const a0 = cur_ang + half_pad;
        const a1 = cur_ang + sweep - half_pad;
        const mid = (a0 + a1) * 0.5;
        cur_ang += sweep;

        out_slices[written] = .{
            .start_angle = @floatCast(a0),
            .end_angle = @floatCast(a1),
            .mid_angle = @floatCast(mid),
            .fraction = @floatCast(frac),
            .label_x = safe_cx + @as(f32, @floatCast(@cos(mid))) * safe_r,
            .label_y = safe_cy + @as(f32, @floatCast(@sin(mid))) * safe_r,
            .source_index = @intCast(idx),
        };
        written += 1;
    }

    return written;
}

pub fn ohlcBounds(bars: []const OhlcBar) OhlcBounds {
    if (bars.len == 0) return .{};

    var lo: f32 = math.inf(f32);
    var hi: f32 = -math.inf(f32);
    var max_vol: f32 = 0.0;
    var bull: u32 = 0;
    var bear: u32 = 0;
    var any = false;

    for (bars) |b| {
        const vals = [_]f32{ b.open, b.high, b.low, b.close };
        var bar_ok = false;
        for (vals) |v| {
            if (math.isFinite(v)) {
                if (v < lo) lo = v;
                if (v > hi) hi = v;
                bar_ok = true;
                any = true;
            }
        }
        if (math.isFinite(b.volume) and b.volume > max_vol) {
            max_vol = b.volume;
        }
        if (bar_ok and math.isFinite(b.open) and math.isFinite(b.close)) {
            if (b.close >= b.open) bull += 1 else bear += 1;
        }
    }

    if (!any or !math.isFinite(lo) or !math.isFinite(hi)) return .{};
    return .{
        .min_price = lo,
        .max_price = hi,
        .max_volume = max_vol,
        .bullish_count = bull,
        .bearish_count = bear,
        .valid = true,
    };
}

pub fn hitSeries(points: []const ChartPoint, qx: f32, qy: f32, max_dist: f32) ChartHit {
    if (points.len == 0 or !math.isFinite(qx) or !math.isFinite(qy)) return .{};

    const use_limit = math.isFinite(max_dist) and max_dist >= 0.0;
    const max_d64: f64 = if (use_limit) @as(f64, max_dist) else math.inf(f64);
    var best_d2: f64 = if (use_limit) max_d64 * max_d64 else math.inf(f64);
    var best_idx: i32 = -1;
    var best_pt = ChartPoint{};

    for (points, 0..) |p, idx| {
        if (!math.isFinite(p.x) or !math.isFinite(p.y)) continue;
        const dx: f64 = @as(f64, p.x) - @as(f64, qx);
        const dy: f64 = @as(f64, p.y) - @as(f64, qy);
        const d2 = dx * dx + dy * dy;
        if (d2 <= best_d2) {
            best_d2 = d2;
            best_idx = @intCast(idx);
            best_pt = p;
        }
    }

    if (best_idx < 0) return .{};
    const dist64 = @sqrt(best_d2);
    return .{
        .index = best_idx,
        .distance = if (dist64 <= math.floatMax(f32)) @floatCast(dist64) else math.floatMax(f32),
        .point_x = best_pt.x,
        .point_y = best_pt.y,
    };
}

// =========================================================================
// 5. Bounded Interactive Node-Graph (128 nodes, 256 ports, 256 edges, Zero Heap)
// =========================================================================
pub const PortDir = enum(u8) {
    input = 0,
    output = 1,
};

pub const GraphNode = extern struct {
    id: u16 = 0,
    alive: bool = false,
    selected: bool = false,
    x: f32 = 0.0,
    y: f32 = 0.0,
    w: f32 = 0.0,
    h: f32 = 0.0,
    user_tag: u32 = 0,
};

pub const GraphPort = extern struct {
    id: u16 = 0,
    node_id: u16 = 0,
    dir: u8 = 0,
    alive: bool = false,
    _pad: [2]u8 = .{ 0, 0 },
    type_id: u32 = 0,
    local_x: f32 = 0.0,
    local_y: f32 = 0.0,
};

pub const GraphEdge = extern struct {
    id: u16 = 0,
    from_port: u16 = 0,
    to_port: u16 = 0,
    alive: bool = false,
    _pad: u8 = 0,
};

comptime {
    if (@sizeOf(GraphNode) != 24) @compileError("GraphNode must be tightly packed 24 bytes");
    if (@sizeOf(GraphPort) != 20) @compileError("GraphPort must be tightly packed 20 bytes");
    if (@sizeOf(GraphEdge) != 8) @compileError("GraphEdge must be tightly packed 8 bytes");
    if (@sizeOf(NodeGraph) != 10252) @compileError("NodeGraph size mismatch");
}

pub const NodeGraph = extern struct {
    nodes: [GRAPH_MAX_NODES]GraphNode = @splat(.{}),
    ports: [GRAPH_MAX_PORTS]GraphPort = @splat(.{}),
    edges: [GRAPH_MAX_EDGES]GraphEdge = @splat(.{}),
    node_count: u32 = 0,
    port_count: u32 = 0,
    edge_count: u32 = 0,
};

pub fn graphInit(g: *NodeGraph) void {
    g.* = .{};
}

pub fn graphAddNode(g: *NodeGraph, x: f32, y: f32, w: f32, h: f32, user_tag: u32) i32 {
    if (!math.isFinite(x) or !math.isFinite(y) or !math.isFinite(w) or !math.isFinite(h)) return -1;
    if (w <= 0.0 or h <= 0.0 or !math.isFinite(x + w) or !math.isFinite(y + h)) return -1;
    for (0..GRAPH_MAX_NODES) |i| {
        if (!g.nodes[i].alive) {
            g.nodes[i] = .{
                .id = @intCast(i),
                .alive = true,
                .selected = false,
                .x = x,
                .y = y,
                .w = w,
                .h = h,
                .user_tag = user_tag,
            };
            g.node_count += 1;
            return @intCast(i);
        }
    }
    return -1;
}

pub fn graphRemoveNode(g: *NodeGraph, node_id: u32) bool {
    if (node_id >= GRAPH_MAX_NODES or !g.nodes[node_id].alive) return false;
    g.nodes[node_id].alive = false;
    g.nodes[node_id].selected = false;
    if (g.node_count > 0) g.node_count -= 1;

    // Remove ports owned by node and any edges touching those ports
    for (0..GRAPH_MAX_PORTS) |pi| {
        if (g.ports[pi].alive and g.ports[pi].node_id == node_id) {
            const pid: u16 = @intCast(pi);
            for (0..GRAPH_MAX_EDGES) |ei| {
                if (g.edges[ei].alive and (g.edges[ei].from_port == pid or g.edges[ei].to_port == pid)) {
                    g.edges[ei].alive = false;
                    if (g.edge_count > 0) g.edge_count -= 1;
                }
            }
            g.ports[pi].alive = false;
            if (g.port_count > 0) g.port_count -= 1;
        }
    }
    return true;
}

pub fn graphAddPort(g: *NodeGraph, node_id: u32, dir: u32, type_id: u32, local_x: f32, local_y: f32) i32 {
    if (node_id >= GRAPH_MAX_NODES or !g.nodes[node_id].alive) return -1;
    if (dir != @intFromEnum(PortDir.input) and dir != @intFromEnum(PortDir.output)) return -1;
    if (!math.isFinite(local_x) or !math.isFinite(local_y)) return -1;
    for (0..GRAPH_MAX_PORTS) |i| {
        if (!g.ports[i].alive) {
            g.ports[i] = .{
                .id = @intCast(i),
                .node_id = @intCast(node_id),
                .dir = @intCast(dir),
                .alive = true,
                .type_id = type_id,
                .local_x = local_x,
                .local_y = local_y,
            };
            g.port_count += 1;
            return @intCast(i);
        }
    }
    return -1;
}

fn canReachNode(g: *const NodeGraph, start_node: u32, target_node: u32) bool {
    if (start_node >= GRAPH_MAX_NODES) return false;
    if (start_node == target_node) return true;
    var visited: [GRAPH_MAX_NODES]bool = @splat(false);
    var stack: [GRAPH_MAX_NODES]u16 = undefined;
    var top: usize = 0;

    visited[start_node] = true;
    stack[top] = @intCast(start_node);
    top += 1;

    while (top > 0) {
        top -= 1;
        const cur = stack[top];
        for (g.edges) |e| {
            if (!e.alive or e.from_port >= GRAPH_MAX_PORTS or e.to_port >= GRAPH_MAX_PORTS) continue;
            const fp = g.ports[e.from_port];
            const tp = g.ports[e.to_port];
            if (!fp.alive or !tp.alive) continue;
            if (fp.node_id == cur) {
                const nxt = tp.node_id;
                if (nxt == target_node) return true;
                if (nxt < GRAPH_MAX_NODES and !visited[nxt]) {
                    visited[nxt] = true;
                    stack[top] = nxt;
                    top += 1;
                }
            }
        }
    }
    return false;
}

pub fn graphConnect(g: *NodeGraph, from_port: u32, to_port: u32) i32 {
    if (from_port >= GRAPH_MAX_PORTS or to_port >= GRAPH_MAX_PORTS) return -1;
    const fp = g.ports[from_port];
    const tp = g.ports[to_port];
    if (!fp.alive or !tp.alive) return -1;
    if (fp.dir != @intFromEnum(PortDir.output) or tp.dir != @intFromEnum(PortDir.input)) return -1;
    if (fp.node_id >= GRAPH_MAX_NODES or tp.node_id >= GRAPH_MAX_NODES) return -1;
    if (!g.nodes[fp.node_id].alive or !g.nodes[tp.node_id].alive) return -1;
    // Reject self-loop
    if (fp.node_id == tp.node_id) return -1;
    // Type compatibility (0 = wildcard)
    if (fp.type_id != 0 and tp.type_id != 0 and fp.type_id != tp.type_id) return -1;

    // Reject duplicate edge
    for (g.edges) |e| {
        if (e.alive and e.from_port == from_port and e.to_port == to_port) return -1;
    }

    // Cycle check: if `to_node` can already reach `from_node`, adding `from -> to` creates a cycle!
    if (canReachNode(g, tp.node_id, fp.node_id)) return -1;

    for (0..GRAPH_MAX_EDGES) |i| {
        if (!g.edges[i].alive) {
            g.edges[i] = .{
                .id = @intCast(i),
                .from_port = @intCast(from_port),
                .to_port = @intCast(to_port),
                .alive = true,
            };
            g.edge_count += 1;
            return @intCast(i);
        }
    }
    return -1;
}

pub fn graphDisconnect(g: *NodeGraph, edge_id: u32) bool {
    if (edge_id >= GRAPH_MAX_EDGES or !g.edges[edge_id].alive) return false;
    g.edges[edge_id].alive = false;
    if (g.edge_count > 0) g.edge_count -= 1;
    return true;
}

/// Zero-alloc Kahn's topological sort of all live nodes.
pub fn graphTopoSort(g: *const NodeGraph, out_node_ids: []u32) u32 {
    if (out_node_ids.len == 0) return 0;

    var in_deg: [GRAPH_MAX_NODES]u16 = @splat(0);
    for (g.edges) |e| {
        if (!e.alive or e.from_port >= GRAPH_MAX_PORTS or e.to_port >= GRAPH_MAX_PORTS) continue;
        const fp = g.ports[e.from_port];
        const tp = g.ports[e.to_port];
        if (!fp.alive or !tp.alive) continue;
        if (fp.node_id < GRAPH_MAX_NODES and tp.node_id < GRAPH_MAX_NODES and
            g.nodes[fp.node_id].alive and g.nodes[tp.node_id].alive)
        {
            in_deg[tp.node_id] += 1;
        }
    }

    var queue: [GRAPH_MAX_NODES]u16 = undefined;
    var q_head: usize = 0;
    var q_tail: usize = 0;
    for (0..GRAPH_MAX_NODES) |i| {
        if (g.nodes[i].alive and in_deg[i] == 0) {
            queue[q_tail] = @intCast(i);
            q_tail += 1;
        }
    }

    var out_count: u32 = 0;
    while (q_head < q_tail) {
        const cur = queue[q_head];
        q_head += 1;
        if (out_count < out_node_ids.len) {
            out_node_ids[out_count] = cur;
            out_count += 1;
        }
        for (g.edges) |e| {
            if (!e.alive or e.from_port >= GRAPH_MAX_PORTS or e.to_port >= GRAPH_MAX_PORTS) continue;
            const fp = g.ports[e.from_port];
            const tp = g.ports[e.to_port];
            if (!fp.alive or !tp.alive) continue;
            if (fp.node_id == cur and tp.node_id < GRAPH_MAX_NODES and g.nodes[tp.node_id].alive) {
                if (in_deg[tp.node_id] > 0) {
                    in_deg[tp.node_id] -= 1;
                    if (in_deg[tp.node_id] == 0 and q_tail < GRAPH_MAX_NODES) {
                        queue[q_tail] = tp.node_id;
                        q_tail += 1;
                    }
                }
            }
        }
    }
    return out_count;
}

/// Samples a smooth horizontal-tangent cubic Bezier node-graph wire.
pub fn graphSampleWire(
    x0: f32,
    y0: f32,
    x1: f32,
    y1: f32,
    curvature_in: f32,
    out_points: []ChartPoint,
) u32 {
    if (out_points.len == 0) return 0;
    if (!math.isFinite(x0) or !math.isFinite(y0) or !math.isFinite(x1) or !math.isFinite(y1)) return 0;

    if (out_points.len == 1) {
        out_points[0] = .{ .x = x0, .y = y0 };
        return 1;
    }

    const curv = if (math.isFinite(curvature_in) and curvature_in >= 0.0) @min(curvature_in, 2.0) else 0.5;
    const handle = @max(@abs(x1 - x0) * curv, 32.0 * curv);
    const cx0 = x0 + handle;
    const cy0 = y0;
    const cx1 = x1 - handle;
    const cy1 = y1;

    const n = out_points.len;
    const denom = @as(f32, @floatFromInt(n - 1));
    for (0..n) |i| {
        const t = @as(f32, @floatFromInt(i)) / denom;
        const u = 1.0 - t;
        const uu = u * u;
        const tt = t * t;
        const b0 = uu * u;
        const b1 = 3.0 * uu * t;
        const b2 = 3.0 * u * tt;
        const b3 = tt * t;
        out_points[i] = .{
            .x = b0 * x0 + b1 * cx0 + b2 * cx1 + b3 * x1,
            .y = b0 * y0 + b1 * cy0 + b2 * cy1 + b3 * y1,
        };
    }
    return @intCast(n);
}

pub fn graphHitPort(g: *const NodeGraph, px: f32, py: f32, radius: f32) i32 {
    if (!math.isFinite(px) or !math.isFinite(py) or !math.isFinite(radius) or radius <= 0.0) return -1;
    const r64: f64 = radius;
    var best_d2: f64 = r64 * r64;
    var best_id: i32 = -1;

    for (0..GRAPH_MAX_PORTS) |i| {
        const p = g.ports[i];
        if (!p.alive or p.node_id >= GRAPH_MAX_NODES) continue;
        const node = g.nodes[p.node_id];
        if (!node.alive) continue;
        const wx: f64 = @as(f64, node.x) + @as(f64, p.local_x);
        const wy: f64 = @as(f64, node.y) + @as(f64, p.local_y);
        const dx = wx - @as(f64, px);
        const dy = wy - @as(f64, py);
        const d2 = dx * dx + dy * dy;
        if (d2 <= best_d2) {
            best_d2 = d2;
            best_id = @intCast(i);
        }
    }
    return best_id;
}

pub fn graphHitNode(g: *const NodeGraph, px: f32, py: f32) i32 {
    if (!math.isFinite(px) or !math.isFinite(py)) return -1;
    var i: usize = GRAPH_MAX_NODES;
    while (i > 0) {
        i -= 1;
        const n = g.nodes[i];
        if (!n.alive) continue;
        if (px >= n.x and px <= n.x + n.w and py >= n.y and py <= n.y + n.h) {
            return @intCast(i);
        }
    }
    return -1;
}

// =========================================================================
// C-ABI Exports (mf_charts.h)
// =========================================================================
export fn mf_chart_lttb(
    in_x: ?[*]const f32,
    in_y: ?[*]const f32,
    in_count: u32,
    target_count: u32,
    out_points: ?[*]ChartPoint,
) u32 {
    const yp = in_y orelse return 0;
    const op = out_points orelse return 0;
    return lttb(in_x, yp, in_count, target_count, op);
}

export fn mf_chart_nice_ticks(min_val: f32, max_val: f32, desired_ticks: u32) NiceTicks {
    return niceTicks(min_val, max_val, desired_ticks);
}

export fn mf_fft_real_magnitude(
    samples: ?[*]const f32,
    n: u32,
    apply_hann_window: bool,
    out_linear: ?[*]f32,
    out_db: ?[*]f32,
) u32 {
    const sp = samples orelse return 0;
    if (n < MIN_FFT_SIZE or n > MAX_FFT_SIZE or !math.isPowerOfTwo(n)) return 0;
    const bins: usize = (n / 2) + 1;
    const lin_slice: ?[]f32 = if (out_linear) |p| p[0..bins] else null;
    const db_slice: ?[]f32 = if (out_db) |p| p[0..bins] else null;
    return fftRealMagnitude(sp[0..n], apply_hann_window, lin_slice, db_slice);
}

export fn mf_chart_donut_slices(
    values: ?[*]const f32,
    count: u32,
    start_angle_rad: f32,
    pad_angle_rad: f32,
    cx: f32,
    cy: f32,
    label_radius: f32,
    out_slices: ?[*]DonutSlice,
    max_slices: u32,
) u32 {
    const vp = values orelse return 0;
    const op = out_slices orelse return 0;
    if (count == 0 or max_slices == 0) return 0;
    return donutSlices(vp[0..count], start_angle_rad, pad_angle_rad, cx, cy, label_radius, op[0..max_slices]);
}

export fn mf_chart_ohlc_bounds(bars: ?[*]const OhlcBar, count: u32) OhlcBounds {
    const bp = bars orelse return .{};
    if (count == 0) return .{};
    return ohlcBounds(bp[0..count]);
}

export fn mf_chart_hit_series(
    points: ?[*]const ChartPoint,
    count: u32,
    query_x: f32,
    query_y: f32,
    max_dist: f32,
) ChartHit {
    const pp = points orelse return .{};
    if (count == 0) return .{};
    return hitSeries(pp[0..count], query_x, query_y, max_dist);
}

export fn mf_graph_init(g: ?*NodeGraph) void {
    if (g) |gp| graphInit(gp);
}

export fn mf_graph_add_node(g: ?*NodeGraph, x: f32, y: f32, w: f32, h: f32, user_tag: u32) i32 {
    const gp = g orelse return -1;
    return graphAddNode(gp, x, y, w, h, user_tag);
}

export fn mf_graph_remove_node(g: ?*NodeGraph, node_id: u32) bool {
    const gp = g orelse return false;
    return graphRemoveNode(gp, node_id);
}

export fn mf_graph_add_port(g: ?*NodeGraph, node_id: u32, dir: u32, type_id: u32, local_x: f32, local_y: f32) i32 {
    const gp = g orelse return -1;
    return graphAddPort(gp, node_id, dir, type_id, local_x, local_y);
}

export fn mf_graph_connect(g: ?*NodeGraph, from_port: u32, to_port: u32) i32 {
    const gp = g orelse return -1;
    return graphConnect(gp, from_port, to_port);
}

export fn mf_graph_disconnect(g: ?*NodeGraph, edge_id: u32) bool {
    const gp = g orelse return false;
    return graphDisconnect(gp, edge_id);
}

export fn mf_graph_topo_sort(g: ?*const NodeGraph, out_node_ids: ?[*]u32, max_out: u32) u32 {
    const gp = g orelse return 0;
    const op = out_node_ids orelse return 0;
    if (max_out == 0) return 0;
    return graphTopoSort(gp, op[0..max_out]);
}

export fn mf_graph_sample_wire(
    x0: f32,
    y0: f32,
    x1: f32,
    y1: f32,
    curvature: f32,
    out_points: ?[*]ChartPoint,
    sample_count: u32,
) u32 {
    const op = out_points orelse return 0;
    if (sample_count == 0) return 0;
    return graphSampleWire(x0, y0, x1, y1, curvature, op[0..sample_count]);
}

export fn mf_graph_hit_port(g: ?*const NodeGraph, px: f32, py: f32, radius: f32) i32 {
    const gp = g orelse return -1;
    return graphHitPort(gp, px, py, radius);
}

export fn mf_graph_hit_node(g: ?*const NodeGraph, px: f32, py: f32) i32 {
    const gp = g orelse return -1;
    return graphHitNode(gp, px, py);
}

export fn mf_graph_struct_size() usize {
    return @sizeOf(NodeGraph);
}

// =========================================================================
// Zig Native Unit Tests
// =========================================================================
test "LTTB decimates 1,000,000 points cleanly, preserves peaks & guards NaNs" {
    const n: usize = 1_000_000;
    const ys = try std.testing.allocator.alloc(f32, n);
    defer std.testing.allocator.free(ys);

    for (0..n) |i| {
        ys[i] = @sin(@as(f32, @floatFromInt(i)) * 0.001) * 10.0;
    }
    // Inject a massive spike and NaNs
    ys[500_000] = 500.0;
    ys[123_456] = math.nan(f32);
    ys[777_777] = math.inf(f32);

    var out: [512]ChartPoint = undefined;
    const written = lttb(null, ys.ptr, @intCast(n), 512, &out);
    try std.testing.expectEqual(@as(u32, 512), written);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), out[0].x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, @floatFromInt(n - 1)), out[511].x, 1e-1);

    var peak_preserved = false;
    for (out[0..written]) |pt| {
        try std.testing.expect(math.isFinite(pt.x) and math.isFinite(pt.y));
        if (pt.y > 499.0) peak_preserved = true;
    }
    try std.testing.expect(peak_preserved);
}

test "Wilkinson/Heckbert niceTicks handles arbitrary, equal, reversed & non-finite ranges" {
    const t1 = niceTicks(3.2, 97.8, 6);
    try std.testing.expect(t1.valid);
    try std.testing.expect(t1.nice_min <= 3.2 and t1.nice_max >= 97.8);
    try std.testing.expect(t1.tick_count >= 4 and t1.tick_count <= 10);

    const eq = niceTicks(42.0, 42.0, 5);
    try std.testing.expect(eq.valid and eq.nice_max > eq.nice_min);

    const rev = niceTicks(100.0, -50.0, 5);
    try std.testing.expect(rev.valid and rev.nice_min <= -50.0 and rev.nice_max >= 100.0);

    const bad = niceTicks(math.nan(f32), 10.0, 5);
    try std.testing.expect(!bad.valid);
}

test "Zero-alloc Radix-2 Real FFT accurately detects pure sine wave peaks (64..1024)" {
    inline for (.{ 64, 128, 256, 512, 1024 }) |N| {
        var samples: [N]f32 = undefined;
        const target_bin: usize = 7;
        for (0..N) |i| {
            const phase = 2.0 * math.pi * @as(f32, @floatFromInt(target_bin * i)) / @as(f32, @floatFromInt(N));
            samples[i] = @sin(phase);
        }
        var lin: [N / 2 + 1]f32 = undefined;
        var db: [N / 2 + 1]f32 = undefined;

        const bins = fftRealMagnitude(&samples, true, &lin, &db);
        try std.testing.expectEqual(@as(u32, N / 2 + 1), bins);

        var max_bin: usize = 0;
        var max_val: f32 = -1.0;
        for (0..bins) |k| {
            try std.testing.expect(math.isFinite(lin[k]) and math.isFinite(db[k]));
            if (lin[k] > max_val) {
                max_val = lin[k];
                max_bin = k;
            }
        }
        try std.testing.expectEqual(target_bin, max_bin);
        try std.testing.expectApproxEqAbs(@as(f32, 1.0), max_val, 0.03);
        try std.testing.expectApproxEqAbs(@as(f32, 0.0), db[target_bin], 0.3);
        // Noise floor well below peak
        try std.testing.expect(db[0] < -40.0);
    }

    // Invalid non-power-of-two size safely returns 0
    var bad_buf: [100]f32 = @splat(0.0);
    try std.testing.expectEqual(@as(u32, 0), fftRealMagnitude(&bad_buf, false, null, null));
}

test "Donut slices, OHLC bounds & nearest-point series hit test" {
    const vals = [_]f32{ 25.0, -5.0, math.nan(f32), 50.0, 25.0 };
    var slices: [8]DonutSlice = undefined;
    const sc = donutSlices(&vals, 0.0, 0.02, 100.0, 100.0, 50.0, &slices);
    try std.testing.expectEqual(@as(u32, 3), sc);
    try std.testing.expectApproxEqAbs(@as(f32, 0.25), slices[0].fraction, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.50), slices[1].fraction, 1e-4);
    try std.testing.expectEqual(@as(u32, 3), slices[1].source_index);

    const bars = [_]OhlcBar{
        .{ .open = 100, .high = 110, .low = 95, .close = 108, .volume = 1200 },
        .{ .open = 108, .high = 112, .low = 101, .close = 102, .volume = 2500 },
        .{ .open = math.nan(f32), .high = 120, .low = 90, .close = 115, .volume = 900 },
    };
    const ob = ohlcBounds(&bars);
    try std.testing.expect(ob.valid);
    try std.testing.expectApproxEqAbs(@as(f32, 90.0), ob.min_price, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 120.0), ob.max_price, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 2500.0), ob.max_volume, 1e-4);
    try std.testing.expectEqual(@as(u32, 1), ob.bullish_count);
    try std.testing.expectEqual(@as(u32, 1), ob.bearish_count);

    const pts = [_]ChartPoint{
        .{ .x = 0, .y = 0 },
        .{ .x = 10, .y = 10 },
        .{ .x = 20, .y = 5 },
    };
    const hit = hitSeries(&pts, 11.0, 9.0, 5.0);
    try std.testing.expectEqual(@as(i32, 1), hit.index);
    try std.testing.expect(hit.distance < 2.0);
    try std.testing.expectEqual(@as(i32, -1), hitSeries(&pts, 100.0, 100.0, 5.0).index);
}

test "NodeGraph cycle rejection, typed ports, Kahn topo sort, wire sampling & hit testing" {
    var g: NodeGraph = undefined;
    graphInit(&g);

    const n0 = graphAddNode(&g, 0, 0, 120, 60, 10);
    const n1 = graphAddNode(&g, 200, 0, 120, 60, 20);
    const n2 = graphAddNode(&g, 400, 0, 120, 60, 30);
    try std.testing.expect(n0 == 0 and n1 == 1 and n2 == 2);

    const p0_out = graphAddPort(&g, 0, @intFromEnum(PortDir.output), 1, 120, 30);
    const p1_in = graphAddPort(&g, 1, @intFromEnum(PortDir.input), 1, 0, 30);
    const p1_out = graphAddPort(&g, 1, @intFromEnum(PortDir.output), 1, 120, 30);
    const p2_in = graphAddPort(&g, 2, @intFromEnum(PortDir.input), 1, 0, 30);
    const p2_out = graphAddPort(&g, 2, @intFromEnum(PortDir.output), 1, 120, 30);
    const p0_in = graphAddPort(&g, 0, @intFromEnum(PortDir.input), 1, 0, 30);
    const p2_wrong_type = graphAddPort(&g, 2, @intFromEnum(PortDir.input), 99, 0, 45);

    // Valid chain: 0 -> 1 -> 2
    try std.testing.expect(graphConnect(&g, @intCast(p0_out), @intCast(p1_in)) >= 0);
    try std.testing.expect(graphConnect(&g, @intCast(p1_out), @intCast(p2_in)) >= 0);

    // Type mismatch rejected
    try std.testing.expectEqual(@as(i32, -1), graphConnect(&g, @intCast(p0_out), @intCast(p2_wrong_type)));
    // Duplicate rejected
    try std.testing.expectEqual(@as(i32, -1), graphConnect(&g, @intCast(p0_out), @intCast(p1_in)));
    // Cycle 2 -> 0 rejected!
    try std.testing.expectEqual(@as(i32, -1), graphConnect(&g, @intCast(p2_out), @intCast(p0_in)));
    // Self-loop rejected
    try std.testing.expectEqual(@as(i32, -1), graphConnect(&g, @intCast(p0_out), @intCast(p0_in)));

    // Kahn topo sort returns strict [0, 1, 2]
    var order: [16]u32 = undefined;
    const sorted = graphTopoSort(&g, &order);
    try std.testing.expectEqual(@as(u32, 3), sorted);
    try std.testing.expectEqual(@as(u32, 0), order[0]);
    try std.testing.expectEqual(@as(u32, 1), order[1]);
    try std.testing.expectEqual(@as(u32, 2), order[2]);

    // Hit testing
    try std.testing.expectEqual(@as(i32, 1), graphHitNode(&g, 250, 30));
    try std.testing.expectEqual(p0_out, graphHitPort(&g, 118, 31, 8.0));

    // Cubic Bezier wire sampling
    var wire: [17]ChartPoint = undefined;
    const wn = graphSampleWire(120, 30, 200, 30, 0.5, &wire);
    try std.testing.expectEqual(@as(u32, 17), wn);
    try std.testing.expectApproxEqAbs(@as(f32, 120.0), wire[0].x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 200.0), wire[16].x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 160.0), wire[8].x, 1e-3);
}

test "Regression: niceTicks small/extreme, FFT large-scale, hitSeries exact & NodeGraph OOB safety" {
    // 1. Small constant range uses relative padding (not +/- 1.0)
    const small_eq = niceTicks(0.05, 0.05, 5);
    try std.testing.expect(small_eq.valid);
    try std.testing.expect(small_eq.nice_min <= 0.05 and small_eq.nice_max >= 0.05);
    try std.testing.expect((small_eq.nice_max - small_eq.nice_min) < 0.1);

    // 2. Extreme FLT_MAX range never emits non-finite ticks
    const extreme = niceTicks(-math.floatMax(f32), math.floatMax(f32), 5);
    if (extreme.valid) {
        try std.testing.expect(math.isFinite(extreme.nice_min) and math.isFinite(extreme.nice_max) and math.isFinite(extreme.step));
        for (0..extreme.tick_count) |k| {
            try std.testing.expect(math.isFinite(extreme.ticks[k]));
        }
    }

    // 3. Large-amplitude FFT stays finite & accurate (f64 magnitude avoids f32 squaring overflow)
    var big_sig: [64]f32 = undefined;
    for (0..64) |i| {
        const phase = 2.0 * math.pi * 4.0 * @as(f32, @floatFromInt(i)) / 64.0;
        big_sig[i] = 1e20 * @sin(phase);
    }
    var lin: [33]f32 = undefined;
    var db: [33]f32 = undefined;
    try std.testing.expectEqual(@as(u32, 33), fftRealMagnitude(&big_sig, false, &lin, &db));
    try std.testing.expect(math.isFinite(lin[4]) and lin[4] > 0.9e20 and lin[4] < 1.1e20);

    // 4. hitSeries max_dist == 0.0 exact hit & huge coordinates
    const pts = [_]ChartPoint{ .{ .x = 1e20, .y = 1e20 }, .{ .x = 5.0, .y = 5.0 } };
    try std.testing.expectEqual(@as(i32, 1), hitSeries(&pts, 5.0, 5.0, 0.0).index);
    try std.testing.expectEqual(@as(i32, -1), hitSeries(&pts, 5.1, 5.0, 0.0).index);
    const far_hit = hitSeries(&pts, 1e20, 1e20, 10.0);
    try std.testing.expectEqual(@as(i32, 0), far_hit.index);
    try std.testing.expect(math.isFinite(far_hit.distance));

    // 5. NodeGraph: removeNode clears selected, addNode rejects x+w overflow, corrupt edges never panic
    var g: NodeGraph = undefined;
    graphInit(&g);
    try std.testing.expectEqual(@as(i32, -1), graphAddNode(&g, math.floatMax(f32), 0, math.floatMax(f32), 10, 0));
    const n0 = graphAddNode(&g, 0, 0, 50, 50, 1);
    try std.testing.expectEqual(@as(i32, 0), n0);
    g.nodes[0].selected = true;
    try std.testing.expect(graphRemoveNode(&g, 0));
    try std.testing.expect(!g.nodes[0].selected);

    // Corrupt OOB edge indices safely ignored by graphTopoSort
    _ = graphAddNode(&g, 0, 0, 50, 50, 1);
    g.edges[0] = .{ .id = 0, .from_port = 999, .to_port = 999, .alive = true };
    var order: [4]u32 = undefined;
    try std.testing.expectEqual(@as(u32, 1), graphTopoSort(&g, &order));
}
