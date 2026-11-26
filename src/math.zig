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
        if (size == 0) return null;
        const al = if (align_in == 0) @as(usize, 8) else align_in;
        const cur = @intFromPtr(ptr) + self.offset;
        const aligned_addr = std.mem.alignForward(usize, cur, al);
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
        if (!self.initialized) {
            self.mean = z;
            self.@"var" = self.r_measure;
            self.observations = 1;
            self.initialized = true;
            return true;
        }
        const pred_var = self.@"var" + self.q_process;
        const innov_std = @sqrt(pred_var + self.r_measure);
        const innov = z - self.mean;
        if (self.observations >= 4 and @abs(innov) > self.gate_sigma * innov_std) {
            self.outliers += 1;
            return false;
        }
        const gain = pred_var / (pred_var + self.r_measure);
        self.mean += gain * innov;
        self.@"var" = @max(1e-4, (1.0 - gain) * pred_var);
        self.observations += 1;
        return true;
    }
};

pub const BetaBinomial = extern struct {
    alpha: f32 = 1.0,
    beta: f32 = 1.0,
    hits: u32 = 0,
    misses: u32 = 0,

    pub fn observe(self: *BetaBinomial, success: bool) void {
        if (success) {
            self.alpha += 1.0;
            self.hits += 1;
        } else {
            self.beta += 1.0;
            self.misses += 1;
        }
    }

    pub fn mean(self: BetaBinomial) f32 {
        const s = self.alpha + self.beta;
        return if (s > 0.0) self.alpha / s else 0.5;
    }

    pub fn variance(self: BetaBinomial) f32 {
        const s = self.alpha + self.beta;
        if (s <= 0.0) return 0.25;
        return (self.alpha * self.beta) / (s * s * (s + 1.0));
    }

    pub fn lowerBound(self: BetaBinomial, z_score: f32) f32 {
        const lb = self.mean() - z_score * @sqrt(self.variance());
        return @min(1.0, @max(0.0, lb));
    }

    pub fn infoGainBits(self: BetaBinomial) f32 {
        const p = self.mean();
        const h: f32 = if (p <= 1e-6 or p >= 1.0 - 1e-6)
            0.0
        else
            -(p * @log2(p) + (1.0 - p) * @log2(1.0 - p));
        const unc = 1.0 / @sqrt(1.0 + 0.12 * (self.alpha + self.beta));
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
    var sw: f64 = 0;
    var sx: f64 = 0;
    var sy: f64 = 0;
    var sxx: f64 = 0;
    var sxy: f64 = 0;

    for (0..n) |i| {
        const wi: f64 = if (w) |ws| (if (i < ws.len and ws[i] > 0) @as(f64, ws[i]) else 1.0) else 1.0;
        const xi: f64 = x[i];
        const yi: f64 = y[i];
        sw += wi;
        sx += wi * xi;
        sy += wi * yi;
        sxx += wi * xi * xi;
        sxy += wi * xi * yi;
    }
    const denom = sw * sxx - sx * sx;
    if (@abs(denom) < 1e-9 or sw <= 0.0) return .{};

    const slope = (sw * sxy - sx * sy) / denom;
    const intercept = (sy - slope * sx) / sw;
    const ymean = sy / sw;

    var ss_tot: f64 = 0;
    var ss_res: f64 = 0;
    for (0..n) |i| {
        const wi: f64 = if (w) |ws| (if (i < ws.len and ws[i] > 0) @as(f64, ws[i]) else 1.0) else 1.0;
        const pred = intercept + slope * @as(f64, x[i]);
        const err = @as(f64, y[i]) - pred;
        const dev = @as(f64, y[i]) - ymean;
        ss_res += wi * err * err;
        ss_tot += wi * dev * dev;
    }
    const r2 = if (ss_tot > 1e-9) 1.0 - ss_res / ss_tot else 1.0;
    return .{
        .intercept = @floatCast(intercept),
        .slope = @floatCast(slope),
        .r_squared = @floatCast(@min(1.0, @max(0.0, r2))),
        .valid = true,
    };
}

/// Comptime-parameterized bounded Ring Buffer for Zig consumers.
pub fn GenericRingBuf(comptime T: type, comptime cap: usize) type {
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
        .q_process = if (q > 0) q else 12.0,
        .r_measure = if (r > 0) r else 900.0,
        .gate_sigma = if (gate > 0) gate else 3.0,
    };
}
export fn mf_kalman_update(k: ?*Kalman1D, z: f32) bool {
    return (k orelse return false).update(z);
}
export fn mf_kalman_stddev(k: ?*const Kalman1D) f32 {
    const p = k orelse return 0.0;
    return if (p.initialized) @sqrt(@max(0.0, p.@"var")) else 0.0;
}

export fn mf_beta_init(b: ?*BetaBinomial, pa: f32, pb: f32) void {
    const p = b orelse return;
    p.* = .{ .alpha = if (pa > 0) pa else 1.0, .beta = if (pb > 0) pb else 1.0 };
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
    p.data[@intCast(p.head)] = v;
    p.head = @mod(p.head + 1, p.capacity);
    if (p.count < p.capacity) p.count += 1;
    if (!p.ewma_init) {
        p.ewma = v;
        p.ewma_init = true;
    } else {
        p.ewma = p.ewma_alpha * v + (1.0 - p.ewma_alpha) * p.ewma;
    }
}

export fn mf_ring_mean(rb: ?*const RingBuf) f32 {
    const p = rb orelse return 0.0;
    if (p.count <= 0) return 0.0;
    var sum: f64 = 0;
    for (0..@intCast(p.count)) |i| sum += p.data[i];
    return @floatCast(sum / @as(f64, @floatFromInt(p.count)));
}

export fn mf_ring_stddev(rb: ?*const RingBuf) f32 {
    const p = rb orelse return 0.0;
    if (p.count < 2) return 0.0;
    const m: f64 = mf_ring_mean(p);
    var acc: f64 = 0;
    for (0..@intCast(p.count)) |i| {
        const d = @as(f64, p.data[i]) - m;
        acc += d * d;
    }
    return @floatCast(@sqrt(acc / @as(f64, @floatFromInt(p.count))));
}

export fn mf_ring_cv(rb: ?*const RingBuf) f32 {
    const m = mf_ring_mean(rb);
    if (@abs(m) < 1e-5) return 0.0;
    return mf_ring_stddev(rb) / @abs(m);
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
    const ptr: [*]const u8 = @ptrCast(data orelse return seed);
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
