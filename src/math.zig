const std = @import("std");
const math = std.math;
const utf8_mod = @import("utf8.zig");

pub const Arena = extern struct {
    base: ?[*]u8 = null,
    capacity: usize = 0,
    offset: usize = 0,

    pub fn init(capacity_bytes: usize) ?Arena {
        if (capacity_bytes == 0) return null;
        const slice = std.heap.page_allocator.alloc(u8, capacity_bytes) catch return null;
        return .{
            .base = slice.ptr,
            .capacity = slice.len,
            .offset = 0,
        };
    }

    pub fn deinit(self: *Arena) void {
        if (self.base) |ptr| {
            std.heap.page_allocator.free(ptr[0..self.capacity]);
        }
        self.* = .{};
    }

    pub fn reset(self: *Arena) void {
        self.offset = 0;
    }

    pub fn allocRaw(self: *Arena, size: usize, align_in: usize) ?*anyopaque {
        const ptr = self.base orelse return null;
        if (size == 0 or self.offset > self.capacity) return null;
        const al = if (align_in == 0) @as(usize, 8) else align_in;
        if (!math.isPowerOfTwo(al)) return null;
        const cur = math.add(usize, @intFromPtr(ptr), self.offset) catch return null;
        const sum = math.add(usize, cur, al - 1) catch return null;
        const aligned_addr = sum & ~(al - 1);
        const aligned = aligned_addr - @intFromPtr(ptr);
        if (aligned > self.capacity or size > self.capacity - aligned) return null;
        self.offset = aligned + size;
        return @ptrCast(ptr + aligned);
    }
};

pub const Kalman1D = extern struct {
    mean: f32 = 0,
    @"var": f32 = 0,
    q_process: f32 = 12.0,
    r_measure: f32 = 900.0,
    gate_sigma: f32 = 3.0,
    observations: u32 = 0,
    outliers: u32 = 0,
    initialized: bool = false,

    pub fn update(self: *Kalman1D, z: f32) bool {
        if (!math.isFinite(z)) return false;
        if (!self.initialized or !math.isFinite(self.mean)) {
            self.mean = z;
            self.@"var" = if (math.isFinite(self.r_measure) and self.r_measure > 0.0) self.r_measure else 900.0;
            self.observations = 1;
            self.initialized = true;
            return true;
        }
        const q = if (math.isFinite(self.q_process) and self.q_process >= 0.0) self.q_process else 0.0;
        const r = if (math.isFinite(self.r_measure) and self.r_measure >= 0.0) self.r_measure else 0.0;
        const cur_var = if (math.isFinite(self.@"var") and self.@"var" >= 0.0) self.@"var" else 0.0;
        const pred_var = cur_var + q;
        const denom = pred_var + r;
        if (!(denom > 0.0) or !math.isFinite(denom)) return false;
        const innov_std = @sqrt(denom);
        const innov = z - self.mean;
        if (!math.isFinite(innov)) return false;
        const gate = if (math.isFinite(self.gate_sigma) and self.gate_sigma > 0.0) self.gate_sigma else 3.0;
        if (self.observations >= 4 and @abs(innov) > gate * innov_std) {
            self.outliers +|= 1;
            return false;
        }
        const gain = pred_var / denom;
        self.mean += gain * innov;
        self.@"var" = @max(1e-4, (1.0 - gain) * pred_var);
        self.observations +|= 1;
        return true;
    }
};

pub const BetaBinomial = extern struct {
    alpha: f32 = 1.0,
    beta: f32 = 1.0,
    hits: u32 = 0,
    misses: u32 = 0,

    pub fn observe(self: *BetaBinomial, success: bool) void {
        if (!math.isFinite(self.alpha) or self.alpha < 0.0) self.alpha = 1.0;
        if (!math.isFinite(self.beta) or self.beta < 0.0) self.beta = 1.0;
        if (success) {
            self.alpha += 1.0;
            self.hits +|= 1;
        } else {
            self.beta += 1.0;
            self.misses +|= 1;
        }
    }

    pub fn mean(self: BetaBinomial) f32 {
        if (!math.isFinite(self.alpha) or !math.isFinite(self.beta) or
            self.alpha < 0.0 or self.beta < 0.0)
        {
            return 0.5;
        }
        const a: f64 = self.alpha;
        const b: f64 = self.beta;
        const s = a + b;
        return if (s > 0.0) @floatCast(a / s) else 0.5;
    }

    pub fn variance(self: BetaBinomial) f32 {
        if (!math.isFinite(self.alpha) or !math.isFinite(self.beta) or
            self.alpha < 0.0 or self.beta < 0.0)
        {
            return 0.25;
        }
        const a: f64 = self.alpha;
        const b: f64 = self.beta;
        const s = a + b;
        if (!(s > 0.0)) return 0.25;
        // Overflow-proof factored f64 formulation: (a/s) * (b/s) / (s + 1)
        return @floatCast((a / s) * (b / s) / (s + 1.0));
    }

    pub fn lowerBound(self: BetaBinomial, z_score: f32) f32 {
        if (!math.isFinite(z_score)) return self.mean();
        const lb = self.mean() - z_score * @sqrt(@max(0.0, self.variance()));
        return @min(1.0, @max(0.0, lb));
    }

    pub fn infoGainBits(self: BetaBinomial) f32 {
        const p = self.mean();
        const h: f32 = if (p <= 1e-6 or p >= 1.0 - 1e-6)
            0.0
        else
            -(p * @log2(p) + (1.0 - p) * @log2(1.0 - p));
        const a = if (math.isFinite(self.alpha) and self.alpha > 0.0) self.alpha else 0.0;
        const b = if (math.isFinite(self.beta) and self.beta > 0.0) self.beta else 0.0;
        const s = a + b;
        const unc: f32 = if (math.isFinite(s)) 1.0 / @sqrt(1.0 + 0.12 * s) else 0.0;
        return (1.0 - p) * 0.65 + h * 0.35 * unc;
    }
};

pub const LinearFit = extern struct {
    intercept: f32 = 0,
    slope: f32 = 0,
    r_squared: f32 = 0,
    valid: bool = false,
};

pub fn wlsFit(x: []const f32, y: []const f32, w: ?[]const f32) LinearFit {
    const n = @min(x.len, y.len);
    if (n < 2) return .{};

    // Pass 1: compute weighted means (centered formulation prevents catastrophic cancellation
    // on large-offset x series such as timestamps).
    var sw: f64 = 0;
    var wx_sum: f64 = 0;
    var wy_sum: f64 = 0;
    for (0..n) |i| {
        if (!math.isFinite(x[i]) or !math.isFinite(y[i])) return .{};
        const wi: f64 = if (w) |ws| (if (i < ws.len and math.isFinite(ws[i]) and ws[i] > 0) @as(f64, ws[i]) else 1.0) else 1.0;
        sw += wi;
        wx_sum += wi * @as(f64, x[i]);
        wy_sum += wi * @as(f64, y[i]);
    }
    if (!math.isFinite(sw) or sw <= 0.0 or !math.isFinite(wx_sum) or !math.isFinite(wy_sum)) return .{};
    const xmean = wx_sum / sw;
    const ymean = wy_sum / sw;

    // Pass 2: centered weighted variance & covariance
    var cxx: f64 = 0;
    var cxy: f64 = 0;
    var cyy: f64 = 0;
    for (0..n) |i| {
        const wi: f64 = if (w) |ws| (if (i < ws.len and math.isFinite(ws[i]) and ws[i] > 0) @as(f64, ws[i]) else 1.0) else 1.0;
        const dx = @as(f64, x[i]) - xmean;
        const dy = @as(f64, y[i]) - ymean;
        cxx += wi * dx * dx;
        cxy += wi * dx * dy;
        cyy += wi * dy * dy;
    }
    if (!math.isFinite(cxx) or cxx <= 1e-12 or !math.isFinite(cxy)) return .{};

    const slope = cxy / cxx;
    const intercept = ymean - slope * xmean;
    const slope_f32: f32 = @floatCast(slope);
    const intercept_f32: f32 = @floatCast(intercept);
    if (!math.isFinite(slope_f32) or !math.isFinite(intercept_f32)) return .{};

    // For WLS with intercept, R^2 = (slope * cxy) / cyy = cxy^2 / (cxx * cyy)
    const r2 = if (math.isFinite(cyy) and cyy > 1e-12) (slope * cxy) / cyy else 1.0;
    const r2_clamped: f64 = if (math.isFinite(r2)) @min(1.0, @max(0.0, r2)) else 0.0;
    return .{
        .intercept = intercept_f32,
        .slope = slope_f32,
        .r_squared = @floatCast(r2_clamped),
        .valid = true,
    };
}

/// Comptime-parameterized bounded Ring Buffer for Zig consumers.
pub fn GenericRingBuf(comptime T: type, comptime cap: usize) type {
    comptime {
        std.debug.assert(cap > 0);
    }
    return struct {
        const Self = @This();
        data: [cap]T = @splat(0),
        count: usize = 0,
        head: usize = 0,

        pub fn push(self: *Self, v: T) void {
            self.data[self.head] = v;
            self.head = (self.head + 1) % cap;
            if (self.count < cap) self.count += 1;
        }
    };
}

pub const RING_MAX = 64;
pub const RingBuf = extern struct {
    data: [RING_MAX]f32 = @splat(0),
    capacity: c_int = RING_MAX,
    count: c_int = 0,
    head: c_int = 0,
    ewma: f32 = 0,
    ewma_alpha: f32 = 0.25,
    ewma_init: bool = false,
};

pub fn fnv1a(bytes: []const u8, seed: u64) u64 {
    var h: u64 = if (seed != 0) seed else 14695981039346656037;
    for (bytes) |b| {
        h ^= b;
        h *%= 1099511628211;
    }
    return h;
}

// =========================================================================
// C-ABI Exports (mf_math.h)
// =========================================================================
export fn mf_arena_init(a: ?*Arena, capacity_bytes: usize) bool {
    const p = a orelse return false;
    if (Arena.init(capacity_bytes)) |ar| {
        p.* = ar;
        return true;
    }
    p.* = .{};
    return false;
}
export fn mf_arena_destroy(a: ?*Arena) void {
    if (a) |p| p.deinit();
}
export fn mf_arena_reset(a: ?*Arena) void {
    if (a) |p| p.reset();
}
export fn mf_arena_alloc(a: ?*Arena, size: usize, align_in: usize) ?*anyopaque {
    return (a orelse return null).allocRaw(size, align_in);
}

export fn mf_kalman_init(k: ?*Kalman1D, q: f32, r: f32, gate: f32) void {
    const p = k orelse return;
    p.* = .{
        .q_process = if (math.isFinite(q) and q > 0) q else 12.0,
        .r_measure = if (math.isFinite(r) and r > 0) r else 900.0,
        .gate_sigma = if (math.isFinite(gate) and gate > 0) gate else 3.0,
    };
}
export fn mf_kalman_update(k: ?*Kalman1D, z: f32) bool {
    return (k orelse return false).update(z);
}
export fn mf_kalman_stddev(k: ?*const Kalman1D) f32 {
    const p = k orelse return 0.0;
    return if (p.initialized and math.isFinite(p.@"var")) @sqrt(@max(0.0, p.@"var")) else 0.0;
}

export fn mf_beta_init(b: ?*BetaBinomial, pa: f32, pb: f32) void {
    const p = b orelse return;
    p.* = .{
        .alpha = if (math.isFinite(pa) and pa > 0) pa else 1.0,
        .beta = if (math.isFinite(pb) and pb > 0) pb else 1.0,
    };
}
export fn mf_beta_observe(b: ?*BetaBinomial, ok: bool) void {
    (b orelse return).observe(ok);
}
export fn mf_beta_mean(b: ?*const BetaBinomial) f32 {
    return if (b) |p| p.mean() else 0.5;
}
export fn mf_beta_variance(b: ?*const BetaBinomial) f32 {
    return if (b) |p| p.variance() else 0.25;
}
export fn mf_beta_lower_bound(b: ?*const BetaBinomial, z: f32) f32 {
    return if (b) |p| p.lowerBound(z) else 0.0;
}
export fn mf_beta_info_gain_bits(b: ?*const BetaBinomial) f32 {
    return if (b) |p| p.infoGainBits() else 0.0;
}

export fn mf_wls_fit(x: ?[*]const f32, y: ?[*]const f32, w: ?[*]const f32, n: c_int) LinearFit {
    if (n < 2) return .{};
    const xp = x orelse return .{};
    const yp = y orelse return .{};
    const nu: usize = @intCast(n);
    const ws: ?[]const f32 = if (w) |wp| wp[0..nu] else null;
    return wlsFit(xp[0..nu], yp[0..nu], ws);
}

export fn mf_ring_init(rb: ?*RingBuf, cap: c_int, alpha: f32) void {
    const p = rb orelse return;
    p.* = .{
        .capacity = @min(RING_MAX, @max(1, cap)),
        .ewma_alpha = if (alpha > 0.0 and alpha <= 1.0) alpha else 0.25,
    };
}

export fn mf_ring_push(rb: ?*RingBuf, v: f32) void {
    const p = rb orelse return;
    if (p.capacity <= 0 or !math.isFinite(v)) return;
    const cap: c_int = @min(RING_MAX, p.capacity);
    const head: c_int = @mod(p.head, cap);
    p.data[@intCast(head)] = v;
    p.head = @mod(head + 1, cap);
    if (p.count < cap) {
        p.count = @max(0, p.count) + 1;
    } else {
        p.count = cap;
    }
    if (!p.ewma_init or !math.isFinite(p.ewma)) {
        p.ewma = v;
        p.ewma_init = true;
    } else {
        const alpha = if (math.isFinite(p.ewma_alpha) and p.ewma_alpha > 0.0 and p.ewma_alpha <= 1.0) p.ewma_alpha else 0.25;
        p.ewma = alpha * v + (1.0 - alpha) * p.ewma;
    }
}

fn ringMeanStd(p: *const RingBuf) struct { mean: f64, stddev: f64, valid_n: usize } {
    if (p.capacity <= 0 or p.count <= 0) return .{ .mean = 0.0, .stddev = 0.0, .valid_n = 0 };
    const cap: c_int = @min(p.capacity, RING_MAX);
    const n: usize = @intCast(@min(p.count, cap));
    var sum: f64 = 0;
    var valid_n: usize = 0;
    for (0..n) |i| {
        const v = p.data[i];
        if (math.isFinite(v)) {
            sum += @as(f64, v);
            valid_n += 1;
        }
    }
    if (valid_n == 0) return .{ .mean = 0.0, .stddev = 0.0, .valid_n = 0 };
    const m = sum / @as(f64, @floatFromInt(valid_n));
    if (valid_n < 2) return .{ .mean = m, .stddev = 0.0, .valid_n = valid_n };
    var acc: f64 = 0;
    for (0..n) |i| {
        const v = p.data[i];
        if (math.isFinite(v)) {
            const d = @as(f64, v) - m;
            acc += d * d;
        }
    }
    return .{ .mean = m, .stddev = @sqrt(acc / @as(f64, @floatFromInt(valid_n))), .valid_n = valid_n };
}

export fn mf_ring_mean(rb: ?*const RingBuf) f32 {
    const p = rb orelse return 0.0;
    if (p.capacity <= 0 or p.count <= 0) return 0.0;
    const cap: c_int = @min(p.capacity, RING_MAX);
    const n: usize = @intCast(@min(p.count, cap));
    var sum: f64 = 0;
    var valid_n: usize = 0;
    for (0..n) |i| {
        const v = p.data[i];
        if (math.isFinite(v)) {
            sum += @as(f64, v);
            valid_n += 1;
        }
    }
    if (valid_n == 0) return 0.0;
    return @floatCast(sum / @as(f64, @floatFromInt(valid_n)));
}

export fn mf_ring_stddev(rb: ?*const RingBuf) f32 {
    const p = rb orelse return 0.0;
    return @floatCast(ringMeanStd(p).stddev);
}

export fn mf_ring_cv(rb: ?*const RingBuf) f32 {
    const p = rb orelse return 0.0;
    const st = ringMeanStd(p);
    if (st.valid_n < 2 or @abs(st.mean) < 1e-5) return 0.0;
    return @floatCast(st.stddev / @abs(st.mean));
}

export fn mf_utf8_to_utf32(utf8: ?[*:0]const u8, out: ?[*]u32, max_cps: c_int) c_int {
    const src = utf8 orelse return 0;
    const dst = out orelse return 0;
    if (max_cps <= 0) return 0;
    const slice = std.mem.span(src);
    var i: usize = 0;
    var n: usize = 0;
    const cap: usize = @intCast(max_cps);
    while (i < slice.len and n < cap) {
        const d = utf8_mod.decodeOne(slice[i..]);
        if (d.len == 0) break;
        dst[n] = d.cp;
        n += 1;
        i += d.len;
    }
    return @intCast(n);
}

export fn mf_utf32_to_utf8(cp: u32, out: ?*[5]u8) c_int {
    const dst = out orelse return 0;
    if (cp > 0x10FFFF) {
        dst[0] = 0;
        return 0;
    }
    const n = std.unicode.utf8Encode(@intCast(cp), dst[0..4]) catch {
        dst[0] = 0;
        return 0;
    };
    dst[n] = 0;
    return @intCast(n);
}

export fn mf_fnv1a(data: ?*const anyopaque, len: usize, seed: u64) u64 {
    const ptr: [*]const u8 = @ptrCast(data orelse return if (seed != 0) seed else 14695981039346656037);
    return fnv1a(ptr[0..len], seed);
}

// =========================================================================
// Zig Native Tests
// =========================================================================
test "Arena 64-byte cache-line alignment and overflow safety" {
    var a = Arena.init(256).?;
    defer a.deinit();
    const p1 = a.allocRaw(13, 16).?;
    const p2 = a.allocRaw(32, 32).?;
    try std.testing.expect(@intFromPtr(p1) % 16 == 0);
    try std.testing.expect(@intFromPtr(p2) % 32 == 0);
    try std.testing.expect(a.allocRaw(512, 8) == null);
    a.reset();
    try std.testing.expect(a.allocRaw(240, 8) != null);
}

test "Kalman 3-sigma outlier gate, Beta-Binomial, WLS and UTF-8/32 roundtrip" {
    var k = Kalman1D{ .q_process = 10.0, .r_measure = 400.0, .gate_sigma = 3.0 };
    for (0..20) |i| {
        const off: f32 = @floatFromInt(@as(i32, @intCast(i % 3)) - 1);
        try std.testing.expect(k.update(150.0 + off * 5.0));
    }
    try std.testing.expectApproxEqAbs(@as(f32, 150.0), k.mean, 5.0);
    try std.testing.expect(!k.update(900.0));
    try std.testing.expectEqual(@as(u32, 1), k.outliers);

    var b = BetaBinomial{};
    const ig0 = b.infoGainBits();
    for (0..25) |_| b.observe(true);
    try std.testing.expect(b.mean() > 0.92);
    try std.testing.expect(b.infoGainBits() < ig0);

    const xs = [_]f32{ 0, 1, 2, 3, 4 };
    const ys = [_]f32{ 60, 145, 230, 315, 400 };
    const ws = [_]f32{ 1, 2, 3, 2, 1 };
    const fit = wlsFit(&xs, &ys, &ws);
    try std.testing.expect(fit.valid);
    try std.testing.expectApproxEqAbs(@as(f32, 60.0), fit.intercept, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 85.0), fit.slope, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), fit.r_squared, 1e-4);

    // UTF-8 -> UTF-32 -> UTF-8 with Arabic + Emoji
    const sample = "Hi كتابة 🚀";
    var cps: [32]u32 = undefined;
    const n: usize = @intCast(mf_utf8_to_utf32(sample, &cps, 32));
    try std.testing.expectEqual(@as(usize, 10), n);
    var out: [64]u8 = undefined;
    var pos: usize = 0;
    for (0..n) |idx| {
        var tmp: [5]u8 = undefined;
        const l: usize = @intCast(mf_utf32_to_utf8(cps[idx], &tmp));
        @memcpy(out[pos .. pos + l], tmp[0..l]);
        pos += l;
    }
    try std.testing.expectEqualStrings(sample, out[0..pos]);
}

test "Regression: Arena alignment, Kalman zero-var, WLS NaN/Inf, RingBuf bounds, FNV-1a null" {
    // Non-power-of-two alignment and overflow must return null, never panic
    var a = Arena.init(128).?;
    defer a.deinit();
    try std.testing.expect(a.allocRaw(16, 3) == null);
    try std.testing.expect(a.allocRaw(16, 12) == null);
    try std.testing.expect(a.allocRaw(16, @as(usize, 1) << 63) == null);

    // Zero-initialized Kalman must not divide by zero or produce NaN
    var kz = Kalman1D{ .q_process = 0, .r_measure = 0, .@"var" = 0, .initialized = true, .mean = 10.0 };
    try std.testing.expect(!kz.update(20.0));
    try std.testing.expect(math.isFinite(kz.mean) and math.isFinite(kz.@"var"));

    // BetaBinomial NaN z_score and Inf init
    var bb: BetaBinomial = undefined;
    mf_beta_init(&bb, math.inf(f32), -5.0);
    try std.testing.expect(math.isFinite(bb.lowerBound(math.nan(f32))));

    // WLS with NaN/Inf inputs must return valid = false
    const x_nan = [_]f32{ 0, math.nan(f32), 2 };
    const y_ok = [_]f32{ 1, 2, 3 };
    try std.testing.expect(!wlsFit(&x_nan, &y_ok, null).valid);
    const x_ok = [_]f32{ 0, 1, 2 };
    const w_inf = [_]f32{ 1, math.inf(f32), 1 };
    const fit_w = wlsFit(&x_ok, &y_ok, &w_inf);
    try std.testing.expect(fit_w.valid and math.isFinite(fit_w.slope) and math.isFinite(fit_w.intercept));

    // RingBuf with out-of-range capacity/count must not OOB
    var rb = RingBuf{ .capacity = 999, .count = 999, .head = -5 };
    mf_ring_push(&rb, 42.0);
    try std.testing.expect(rb.count <= RING_MAX);
    try std.testing.expect(math.isFinite(mf_ring_mean(&rb)));
    try std.testing.expect(math.isFinite(mf_ring_stddev(&rb)));

    // FNV-1a null data with seed=0 matches empty-slice offset basis
    try std.testing.expectEqual(fnv1a(&.{}, 0), mf_fnv1a(null, 0, 0));
}

test "Regression: centered WLS precision at 1e7 offset, BetaBinomial negative beta & large-count variance, RingBuf NaN" {
    // Large x-offset (e.g. timestamps near 1e7) would suffer catastrophic cancellation in 1-pass WLS
    const big_x = [_]f32{ 1.0e7, 1.0e7 + 1.0, 1.0e7 + 2.0, 1.0e7 + 3.0, 1.0e7 + 4.0 };
    const big_y = [_]f32{ 10.0, 13.0, 16.0, 19.0, 22.0 };
    const fit = wlsFit(&big_x, &big_y, null);
    try std.testing.expect(fit.valid);
    try std.testing.expectApproxEqAbs(@as(f32, 3.0), fit.slope, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), fit.r_squared, 1e-4);

    // BetaBinomial with negative beta must not return mean > 1.0
    const bad_bb = BetaBinomial{ .alpha = 2.0, .beta = -1.0 };
    try std.testing.expectEqual(@as(f32, 0.5), bad_bb.mean());
    try std.testing.expect(math.isFinite(bad_bb.variance()));

    // BetaBinomial with huge counts must not overflow f32 s^2*(s+1) to NaN
    const huge_bb = BetaBinomial{ .alpha = 1.0e20, .beta = 1.0e20 };
    const v = huge_bb.variance();
    try std.testing.expect(math.isFinite(v) and v >= 0.0);

    // Corrupted Kalman NaN state recovers cleanly
    var knan = Kalman1D{ .mean = math.nan(f32), .@"var" = 10.0, .q_process = 1.0, .r_measure = 4.0, .initialized = true };
    try std.testing.expect(knan.update(55.0));
    try std.testing.expectApproxEqAbs(@as(f32, 55.0), knan.mean, 1e-4);

    // Corrupted RingBuf with NaN element still produces finite mean/stddev/cv
    var rb = RingBuf{ .capacity = 4, .count = 4, .head = 0, .ewma_alpha = math.nan(f32), .ewma = math.nan(f32) };
    rb.data[0] = 10.0;
    rb.data[1] = math.nan(f32);
    rb.data[2] = 20.0;
    rb.data[3] = 30.0;
    try std.testing.expectApproxEqAbs(@as(f32, 20.0), mf_ring_mean(&rb), 1e-4);
    try std.testing.expect(math.isFinite(mf_ring_stddev(&rb)));
    try std.testing.expect(math.isFinite(mf_ring_cv(&rb)));

    // C-ABI struct layout parity checks (must match _Static_assert in tests/test_math.c)
    try std.testing.expectEqual(@as(usize, 24), @sizeOf(Arena));
    try std.testing.expectEqual(@as(usize, 32), @sizeOf(Kalman1D));
    try std.testing.expectEqual(@as(usize, 16), @sizeOf(BetaBinomial));
    try std.testing.expectEqual(@as(usize, 16), @sizeOf(LinearFit));
    try std.testing.expectEqual(@as(usize, 280), @sizeOf(RingBuf));
}
