const std = @import("std");
const builtin = @import("builtin");
const math = std.math;

pub const PROFILER_HISTORY: usize = 256;
pub const PROFILER_MAX_SPANS: usize = 16;
pub const PROFILER_SPAN_NAME_MAX: usize = 32;

const FRAME_BUDGET_120HZ_MS: f32 = 1000.0 / 120.0; // 8.333333 ms
const FRAME_BUDGET_60HZ_MS: f32 = 1000.0 / 60.0; // 16.666667 ms

/// Packed `(denom << 32) | numer` so concurrent initialization is a single atomic u64
/// (eliminates torn `denom != 0, numer == 0` reads and cuts hot-path atomic loads in half).
var g_timebase_packed: u64 = 0;

/// High-resolution monotonic timestamp in nanoseconds (zero allocations, ~10ns on Apple Silicon).
pub fn nowNs() u64 {
    if (comptime builtin.os.tag == .macos or builtin.os.tag == .ios or builtin.os.tag == .tvos or builtin.os.tag == .watchos) {
        var packed_tb = @atomicLoad(u64, &g_timebase_packed, .acquire);
        if (packed_tb == 0) {
            var info: std.c.mach_timebase_info_data = .{ .numer = 1, .denom = 1 };
            _ = std.c.mach_timebase_info(&info);
            const numer: u32 = if (info.numer == 0) 1 else info.numer;
            const denom: u32 = if (info.denom == 0) 1 else info.denom;
            packed_tb = (@as(u64, denom) << 32) | @as(u64, numer);
            @atomicStore(u64, &g_timebase_packed, packed_tb, .release);
        }
        const numer: u32 = @truncate(packed_tb);
        const denom: u32 = @truncate(packed_tb >> 32);
        const ticks = std.c.mach_absolute_time();
        if (numer == denom) return ticks;
        return @intCast((@as(u128, ticks) * @as(u128, numer)) / @as(u128, denom));
    } else {
        var ts: std.c.timespec = .{ .sec = 0, .nsec = 0 };
        _ = std.c.clock_gettime(std.c.CLOCK.MONOTONIC, &ts);
        const sec: u64 = if (ts.sec > 0) @intCast(ts.sec) else 0;
        const nsec: u64 = if (ts.nsec > 0) @intCast(ts.nsec) else 0;
        return sec * 1_000_000_000 + nsec;
    }
}

pub const SpanRecord = extern struct {
    name: [PROFILER_SPAN_NAME_MAX]u8 = @splat(0),
    start_ns: u64 = 0,
    end_ns: u64 = 0,
    duration_ms: f32 = 0.0,
    active: bool = false,
};

pub const ProfilerStats = extern struct {
    avg_ms: f32 = 0.0,
    min_ms: f32 = 0.0,
    max_ms: f32 = 0.0,
    p50_ms: f32 = 0.0,
    p95_ms: f32 = 0.0,
    p99_ms: f32 = 0.0,
    fps: f32 = 0.0,
    jitter_ms: f32 = 0.0,
    sample_count: u32 = 0,
    total_frames: u64 = 0,
    dropped_120hz: u64 = 0,
    dropped_60hz: u64 = 0,
};

/// Zero-allocation 256-frame ring profiler with up to 16 named phase spans per frame.
pub const FrameProfiler = extern struct {
    frame_times_ms: [PROFILER_HISTORY]f32 = @splat(0.0),
    current_spans: [PROFILER_MAX_SPANS]SpanRecord = @splat(.{}),
    last_spans: [PROFILER_MAX_SPANS]SpanRecord = @splat(.{}),
    frame_start_ns: u64 = 0,
    head: u32 = 0,
    count: u32 = 0,
    total_frames: u64 = 0,
    dropped_120hz: u64 = 0,
    dropped_60hz: u64 = 0,
    current_span_count: u32 = 0,
    last_span_count: u32 = 0,
    in_frame: bool = false,

    pub fn init() FrameProfiler {
        return .{};
    }

    pub fn reset(self: *FrameProfiler) void {
        self.* = .{};
    }

    pub fn beginFrame(self: *FrameProfiler) void {
        self.frame_start_ns = nowNs();
        self.current_span_count = 0;
        self.in_frame = true;
    }

    pub fn recordFrameMs(self: *FrameProfiler, ms_in: f32) void {
        const ms = if (math.isFinite(ms_in) and ms_in >= 0.0) ms_in else 0.0;
        const idx: usize = @intCast(self.head % @as(u32, PROFILER_HISTORY));
        self.frame_times_ms[idx] = ms;
        self.head = (self.head + 1) % @as(u32, PROFILER_HISTORY);
        if (self.count < PROFILER_HISTORY) self.count += 1;
        self.total_frames += 1;
        if (ms > FRAME_BUDGET_120HZ_MS) self.dropped_120hz += 1;
        if (ms > FRAME_BUDGET_60HZ_MS) self.dropped_60hz += 1;
    }

    pub fn endFrame(self: *FrameProfiler) f32 {
        if (!self.in_frame) return 0.0;
        const end_ns = nowNs();
        const dt_ns = if (end_ns >= self.frame_start_ns) end_ns - self.frame_start_ns else 0;
        const ms: f32 = @as(f32, @floatFromInt(dt_ns)) / 1_000_000.0;

        // Auto-close any open spans so telemetry never leaves dangling active spans
        const sc: usize = @min(@as(usize, self.current_span_count), PROFILER_MAX_SPANS);
        for (0..sc) |i| {
            if (self.current_spans[i].active) {
                const s_dt = if (end_ns >= self.current_spans[i].start_ns) end_ns - self.current_spans[i].start_ns else 0;
                self.current_spans[i].end_ns = end_ns;
                self.current_spans[i].duration_ms = @as(f32, @floatFromInt(s_dt)) / 1_000_000.0;
                self.current_spans[i].active = false;
            }
            self.last_spans[i] = self.current_spans[i];
        }
        self.last_span_count = @intCast(sc);
        self.in_frame = false;

        self.recordFrameMs(ms);
        return ms;
    }

    pub fn beginSpan(self: *FrameProfiler, name: []const u8) i32 {
        if (self.current_span_count >= PROFILER_MAX_SPANS) return -1;
        const idx: usize = @intCast(self.current_span_count);
        var rec = SpanRecord{};
        const copy_len = @min(name.len, PROFILER_SPAN_NAME_MAX - 1);
        @memcpy(rec.name[0..copy_len], name[0..copy_len]);
        rec.name[copy_len] = 0;
        rec.start_ns = nowNs();
        rec.active = true;
        self.current_spans[idx] = rec;
        self.current_span_count += 1;
        return @intCast(idx);
    }

    pub fn endSpan(self: *FrameProfiler, span_idx: i32) f32 {
        if (span_idx < 0) return 0.0;
        const idx: usize = @intCast(span_idx);
        if (idx >= self.current_span_count or idx >= PROFILER_MAX_SPANS) return 0.0;
        var rec = &self.current_spans[idx];
        if (!rec.active) return rec.duration_ms;
        const end_ns = nowNs();
        const dt_ns = if (end_ns >= rec.start_ns) end_ns - rec.start_ns else 0;
        rec.end_ns = end_ns;
        rec.duration_ms = @as(f32, @floatFromInt(dt_ns)) / 1_000_000.0;
        rec.active = false;
        return rec.duration_ms;
    }

    /// Computes avg/min/max/P50/P95/P99 ms, FPS, frame-time jitter (stddev), and dropped counts
    /// with zero heap allocations using a bounded stack scratch buffer.
    pub fn stats(self: *const FrameProfiler) ProfilerStats {
        var out = ProfilerStats{
            .total_frames = self.total_frames,
            .dropped_120hz = self.dropped_120hz,
            .dropped_60hz = self.dropped_60hz,
        };
        const n: usize = @min(@as(usize, self.count), PROFILER_HISTORY);
        if (n == 0) return out;

        var scratch: [PROFILER_HISTORY]f32 = undefined;
        var sum: f64 = 0.0;
        var mn: f32 = math.inf(f32);
        var mx: f32 = 0.0;

        for (0..n) |i| {
            const raw = self.frame_times_ms[i];
            const v = if (math.isFinite(raw) and raw >= 0.0) raw else 0.0;
            scratch[i] = v;
            sum += @as(f64, v);
            if (v < mn) mn = v;
            if (v > mx) mx = v;
        }

        const avg_f64 = sum / @as(f64, @floatFromInt(n));
        var var_sum: f64 = 0.0;
        for (0..n) |i| {
            const d = @as(f64, scratch[i]) - avg_f64;
            var_sum += d * d;
        }
        const jitter: f32 = @floatCast(@sqrt(var_sum / @as(f64, @floatFromInt(n))));

        std.mem.sort(f32, scratch[0..n], {}, std.sort.asc(f32));

        out.sample_count = @intCast(n);
        out.avg_ms = @floatCast(avg_f64);
        out.min_ms = mn;
        out.max_ms = mx;
        out.p50_ms = percentileSorted(scratch[0..n], 0.50);
        out.p95_ms = percentileSorted(scratch[0..n], 0.95);
        out.p99_ms = percentileSorted(scratch[0..n], 0.99);
        out.fps = if (out.avg_ms > 1e-6) 1000.0 / out.avg_ms else 0.0;
        out.jitter_ms = jitter;
        return out;
    }

    fn percentileSorted(sorted: []const f32, p: f64) f32 {
        if (sorted.len == 0) return 0.0;
        if (sorted.len == 1) return sorted[0];
        const pos = p * @as(f64, @floatFromInt(sorted.len - 1));
        const lo: usize = @intFromFloat(@floor(pos));
        const hi: usize = @min(lo + 1, sorted.len - 1);
        const frac: f32 = @floatCast(pos - @as(f64, @floatFromInt(lo)));
        return sorted[lo] + (sorted[hi] - sorted[lo]) * frac;
    }
};

// =========================================================================
// Memory-Safety & Budget Telemetry Counters (Lock-Free Atomic Tracking)
// =========================================================================
pub const MemBudgetStats = extern struct {
    current_bytes: u64 = 0,
    peak_bytes: u64 = 0,
    limit_bytes: u64 = 0,
    live_objects: u64 = 0,
    peak_objects: u64 = 0,
    total_allocs: u64 = 0,
    total_frees: u64 = 0,
    failed_bounds_checks: u64 = 0,
};

pub const MemBudget = extern struct {
    current_bytes: u64 = 0,
    peak_bytes: u64 = 0,
    limit_bytes: u64 = 0,
    live_objects: u64 = 0,
    peak_objects: u64 = 0,
    total_allocs: u64 = 0,
    total_frees: u64 = 0,
    failed_bounds_checks: u64 = 0,

    pub fn init(limit_bytes: u64) MemBudget {
        return .{ .limit_bytes = limit_bytes };
    }

    pub fn trackAlloc(self: *MemBudget, bytes: usize) bool {
        const b: u64 = @intCast(bytes);
        const limit = @atomicLoad(u64, &self.limit_bytes, .acquire);
        var cur = @atomicLoad(u64, &self.current_bytes, .acquire);
        while (true) {
            const next = math.add(u64, cur, b) catch {
                _ = @atomicRmw(u64, &self.failed_bounds_checks, .Add, 1, .monotonic);
                return false;
            };
            if (limit > 0 and next > limit) {
                _ = @atomicRmw(u64, &self.failed_bounds_checks, .Add, 1, .monotonic);
                return false;
            }
            if (@cmpxchgWeak(u64, &self.current_bytes, cur, next, .acq_rel, .acquire)) |actual| {
                cur = actual;
            } else {
                updatePeak(&self.peak_bytes, next);
                break;
            }
        }
        const live = @atomicRmw(u64, &self.live_objects, .Add, 1, .acq_rel) + 1;
        updatePeak(&self.peak_objects, live);
        _ = @atomicRmw(u64, &self.total_allocs, .Add, 1, .monotonic);
        return true;
    }

    pub fn trackFree(self: *MemBudget, bytes: usize) bool {
        const b: u64 = @intCast(bytes);
        // Reserve a live object decrement first so a failed free never corrupts current_bytes.
        var live = @atomicLoad(u64, &self.live_objects, .acquire);
        while (live > 0) {
            if (@cmpxchgWeak(u64, &self.live_objects, live, live - 1, .acq_rel, .acquire)) |actual| {
                live = actual;
            } else {
                break;
            }
        } else {
            _ = @atomicRmw(u64, &self.failed_bounds_checks, .Add, 1, .monotonic);
            return false;
        }

        var cur = @atomicLoad(u64, &self.current_bytes, .acquire);
        while (true) {
            if (b > cur) {
                // Roll back live_objects atomically before reporting bounds failure
                _ = @atomicRmw(u64, &self.live_objects, .Add, 1, .acq_rel);
                _ = @atomicRmw(u64, &self.failed_bounds_checks, .Add, 1, .monotonic);
                return false;
            }
            const next = cur - b;
            if (@cmpxchgWeak(u64, &self.current_bytes, cur, next, .acq_rel, .acquire)) |actual| {
                cur = actual;
            } else {
                break;
            }
        }
        _ = @atomicRmw(u64, &self.total_frees, .Add, 1, .monotonic);
        return true;
    }

    pub fn recordBoundsFail(self: *MemBudget) void {
        _ = @atomicRmw(u64, &self.failed_bounds_checks, .Add, 1, .monotonic);
    }

    pub fn stats(self: *const MemBudget) MemBudgetStats {
        return .{
            .current_bytes = @atomicLoad(u64, &self.current_bytes, .acquire),
            .peak_bytes = @atomicLoad(u64, &self.peak_bytes, .acquire),
            .limit_bytes = @atomicLoad(u64, &self.limit_bytes, .acquire),
            .live_objects = @atomicLoad(u64, &self.live_objects, .acquire),
            .peak_objects = @atomicLoad(u64, &self.peak_objects, .acquire),
            .total_allocs = @atomicLoad(u64, &self.total_allocs, .acquire),
            .total_frees = @atomicLoad(u64, &self.total_frees, .acquire),
            .failed_bounds_checks = @atomicLoad(u64, &self.failed_bounds_checks, .acquire),
        };
    }

    fn updatePeak(peak_ptr: *u64, candidate: u64) void {
        var cur = @atomicLoad(u64, peak_ptr, .monotonic);
        while (candidate > cur) {
            if (@cmpxchgWeak(u64, peak_ptr, cur, candidate, .release, .monotonic)) |actual| {
                cur = actual;
            } else break;
        }
    }
};

var g_default_mem_budget: MemBudget = .{};

// =========================================================================
// C-ABI Exports (mf_telemetry.h)
// =========================================================================
export fn mf_time_now_ns() u64 {
    return nowNs();
}

export fn mf_profiler_init(p: ?*FrameProfiler) void {
    if (p) |prof| prof.* = FrameProfiler.init();
}

export fn mf_profiler_reset(p: ?*FrameProfiler) void {
    if (p) |prof| prof.reset();
}

export fn mf_profiler_begin_frame(p: ?*FrameProfiler) void {
    if (p) |prof| prof.beginFrame();
}

export fn mf_profiler_end_frame(p: ?*FrameProfiler) f32 {
    return if (p) |prof| prof.endFrame() else 0.0;
}

export fn mf_profiler_record_frame_ms(p: ?*FrameProfiler, ms: f32) void {
    if (p) |prof| prof.recordFrameMs(ms);
}

export fn mf_profiler_begin_span(p: ?*FrameProfiler, name: ?[*:0]const u8) i32 {
    const prof = p orelse return -1;
    const slice: []const u8 = if (name) |n| std.mem.span(n) else "";
    return prof.beginSpan(slice);
}

export fn mf_profiler_end_span(p: ?*FrameProfiler, span_idx: i32) f32 {
    return if (p) |prof| prof.endSpan(span_idx) else 0.0;
}

export fn mf_profiler_stats(p: ?*const FrameProfiler) ProfilerStats {
    return if (p) |prof| prof.stats() else .{};
}

export fn mf_profiler_last_span_count(p: ?*const FrameProfiler) u32 {
    return if (p) |prof| prof.last_span_count else 0;
}

export fn mf_profiler_last_span(p: ?*const FrameProfiler, idx: u32, out: ?*SpanRecord) bool {
    const prof = p orelse return false;
    const dst = out orelse return false;
    if (idx >= prof.last_span_count or idx >= PROFILER_MAX_SPANS) return false;
    dst.* = prof.last_spans[idx];
    return true;
}

export fn mf_mem_budget_init(b: ?*MemBudget, limit_bytes: u64) void {
    const target = b orelse &g_default_mem_budget;
    target.* = MemBudget.init(limit_bytes);
}

export fn mf_mem_budget_track_alloc(b: ?*MemBudget, bytes: usize) bool {
    const target = b orelse &g_default_mem_budget;
    return target.trackAlloc(bytes);
}

export fn mf_mem_budget_track_free(b: ?*MemBudget, bytes: usize) bool {
    const target = b orelse &g_default_mem_budget;
    return target.trackFree(bytes);
}

export fn mf_mem_budget_record_bounds_fail(b: ?*MemBudget) void {
    const target = b orelse &g_default_mem_budget;
    target.recordBoundsFail();
}

export fn mf_mem_budget_stats(b: ?*const MemBudget) MemBudgetStats {
    const target = b orelse &g_default_mem_budget;
    return target.stats();
}

// =========================================================================
// Zig Native Unit Tests
// =========================================================================
test "FrameProfiler ring percentiles, jitter, dropped counts, and named spans" {
    var prof = FrameProfiler.init();

    // Feed 100 deterministic frames: 1.0ms .. 100.0ms (step 0.25ms => 0.25 .. 25.0ms)
    for (1..101) |i| {
        prof.recordFrameMs(@as(f32, @floatFromInt(i)) * 0.25);
    }
    const st = prof.stats();
    try std.testing.expectEqual(@as(u32, 100), st.sample_count);
    try std.testing.expectEqual(@as(u64, 100), st.total_frames);
    try std.testing.expectApproxEqAbs(@as(f32, 0.25), st.min_ms, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 25.0), st.max_ms, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 12.625), st.avg_ms, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 12.625), st.p50_ms, 1e-2);
    try std.testing.expect(st.p95_ms >= 23.5 and st.p95_ms <= 24.0);
    try std.testing.expect(st.p99_ms >= 24.5 and st.p99_ms <= 25.0);
    try std.testing.expect(st.fps > 78.0 and st.fps < 80.0);
    try std.testing.expect(st.jitter_ms > 7.0);
    // >8.333ms starts at i=34 (8.50ms): 100 - 33 = 67 frames
    try std.testing.expectEqual(@as(u64, 67), st.dropped_120hz);
    // >16.667ms starts at i=67 (16.75ms): 100 - 66 = 34 frames
    try std.testing.expectEqual(@as(u64, 34), st.dropped_60hz);

    // Real wall-clock frame + named spans + auto-close unclosed span
    prof.beginFrame();
    const s0 = prof.beginSpan("layout");
    const s1 = prof.beginSpan("metal_encode");
    try std.testing.expectEqual(@as(i32, 0), s0);
    try std.testing.expectEqual(@as(i32, 1), s1);
    const d0 = prof.endSpan(s0);
    try std.testing.expect(d0 >= 0.0 and math.isFinite(d0));
    const frame_ms = prof.endFrame();
    try std.testing.expect(frame_ms >= 0.0 and math.isFinite(frame_ms));
    try std.testing.expectEqual(@as(u32, 2), prof.last_span_count);
    try std.testing.expect(!prof.last_spans[1].active);
    try std.testing.expect(std.mem.startsWith(u8, &prof.last_spans[0].name, "layout"));

    // Ring wrap-around past 256 samples stays bounded at 256
    for (0..300) |_| prof.recordFrameMs(4.0);
    const st2 = prof.stats();
    try std.testing.expectEqual(@as(u32, PROFILER_HISTORY), st2.sample_count);
    try std.testing.expectApproxEqAbs(@as(f32, 4.0), st2.avg_ms, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 250.0), st2.fps, 1e-2);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), st2.jitter_ms, 1e-4);
}

test "FrameProfiler handles NaN/Inf frame times and span overflow cleanly" {
    var prof = FrameProfiler.init();
    prof.recordFrameMs(math.nan(f32));
    prof.recordFrameMs(-5.0);
    prof.recordFrameMs(math.inf(f32));
    const st = prof.stats();
    try std.testing.expectEqual(@as(u32, 3), st.sample_count);
    try std.testing.expectEqual(@as(f32, 0.0), st.avg_ms);

    prof.beginFrame();
    for (0..PROFILER_MAX_SPANS) |_| {
        try std.testing.expect(prof.beginSpan("phase") >= 0);
    }
    try std.testing.expectEqual(@as(i32, -1), prof.beginSpan("overflow"));
    _ = prof.endFrame();
}

test "MemBudget tracks allocs, frees, peaks, limits, and bounds failures" {
    var mb = MemBudget.init(1024);
    try std.testing.expect(mb.trackAlloc(256));
    try std.testing.expect(mb.trackAlloc(512));
    // Exceeding 1024-byte budget fails cleanly and increments failed_bounds_checks
    try std.testing.expect(!mb.trackAlloc(512));
    try std.testing.expect(mb.trackFree(256));
    // Underflow free (> current 512) fails cleanly
    try std.testing.expect(!mb.trackFree(1024));
    mb.recordBoundsFail();

    const st = mb.stats();
    try std.testing.expectEqual(@as(u64, 512), st.current_bytes);
    try std.testing.expectEqual(@as(u64, 768), st.peak_bytes);
    try std.testing.expectEqual(@as(u64, 1), st.live_objects);
    try std.testing.expectEqual(@as(u64, 2), st.peak_objects);
    try std.testing.expectEqual(@as(u64, 2), st.total_allocs);
    try std.testing.expectEqual(@as(u64, 1), st.total_frees);
    try std.testing.expectEqual(@as(u64, 3), st.failed_bounds_checks);
}

test "Regression: FrameProfiler NaN sample sort guard & MemBudget trackFree rollback" {
    // Corrupted NaN/Inf directly inside frame_times_ms buffer must not cause pdq sort UB
    var prof = FrameProfiler.init();
    prof.frame_times_ms[0] = 8.0;
    prof.frame_times_ms[1] = math.nan(f32);
    prof.frame_times_ms[2] = 12.0;
    prof.frame_times_ms[3] = math.inf(f32);
    prof.count = 4;
    const st = prof.stats();
    try std.testing.expect(math.isFinite(st.p50_ms) and math.isFinite(st.p99_ms) and math.isFinite(st.avg_ms));

    // MemBudget.trackFree rollback preserves live_objects on failed over-free
    var mb = MemBudget.init(1024);
    try std.testing.expect(mb.trackAlloc(128));
    try std.testing.expect(!mb.trackFree(512));
    const mst = mb.stats();
    try std.testing.expectEqual(@as(u64, 128), mst.current_bytes);
    try std.testing.expectEqual(@as(u64, 1), mst.live_objects);
    try std.testing.expect(mb.trackFree(128));
    try std.testing.expectEqual(@as(u64, 0), mb.stats().live_objects);

    // C-ABI struct layout parity checks (must match _Static_assert in tests/test_simd_telemetry.c)
    try std.testing.expectEqual(@as(usize, 56), @sizeOf(SpanRecord));
    try std.testing.expectEqual(@as(usize, 64), @sizeOf(ProfilerStats));
    try std.testing.expectEqual(@as(usize, 64), @sizeOf(MemBudgetStats));
}
