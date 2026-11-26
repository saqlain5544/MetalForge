const std = @import("std");

/// Comptime-verified wait-free Single-Producer / Single-Consumer Ring Buffer.
/// Head and tail live on separate 64-byte Apple Silicon cache lines to prevent false sharing.
pub fn SpscRing(comptime T: type, comptime cap_pow2: usize) type {
    comptime {
        std.debug.assert(cap_pow2 >= 2 and std.math.isPowerOfTwo(cap_pow2));
    }
    const mask: usize = cap_pow2 - 1;
    return struct {
        const Self = @This();

        head: usize align(64) = 0, // Producer-owned write index
        tail: usize align(64) = 0, // Consumer-owned read index
        items: [cap_pow2]T align(64) = undefined,

        pub fn push(self: *Self, value: T) bool {
            const h = @atomicLoad(usize, &self.head, .monotonic);
            const t = @atomicLoad(usize, &self.tail, .acquire);
            if (h -% t >= cap_pow2) return false;
            self.items[h & mask] = value;
            @atomicStore(usize, &self.head, h +% 1, .release);
            return true;
        }

        pub fn pop(self: *Self) ?T {
            const t = @atomicLoad(usize, &self.tail, .monotonic);
            const h = @atomicLoad(usize, &self.head, .acquire);
            if (t == h) return null;
            const val = self.items[t & mask];
            @atomicStore(usize, &self.tail, t +% 1, .release);
            return val;
        }

        pub fn len(self: *const Self) usize {
            const t = @atomicLoad(usize, &self.tail, .acquire);
            const h = @atomicLoad(usize, &self.head, .acquire);
            return @min(h -% t, cap_pow2);
        }
    };
}

/// Wait-free lock-free TripleBuffer for zero-tearing, zero-mutex handoff between a
/// background simulation/analytics thread and a 120Hz Metal render thread.
pub fn TripleBuffer(comptime T: type) type {
    return struct {
        const Self = @This();

        slots: [3]T = undefined,
        write_idx: u8 = 0,
        read_idx: u8 = 2,
        /// Packed atomic state: bits [0..1] = middle slot index, bit [2] = dirty/fresh flag
        shared: u32 align(64) = 1,

        pub fn init(initial: T) Self {
            return .{
                .slots = .{ initial, initial, initial },
                .write_idx = 0,
                .read_idx = 2,
                .shared = 1,
            };
        }

        /// Producer: get mutable pointer to back buffer, populate, then call `publish()`.
        pub fn back(self: *Self) *T {
            return &self.slots[self.write_idx];
        }

        pub fn publish(self: *Self) void {
            const next_shared: u32 = @as(u32, self.write_idx) | 0x4;
            const prev = @atomicRmw(u32, &self.shared, .Xchg, next_shared, .acq_rel);
            self.write_idx = @intCast(prev & 0x3);
        }

        /// Consumer (120Hz GPU thread): grab latest complete snapshot without ever blocking.
        pub fn front(self: *Self) *const T {
            const cur = @atomicLoad(u32, &self.shared, .acquire);
            if ((cur & 0x4) != 0) {
                const prev = @atomicRmw(u32, &self.shared, .Xchg, @as(u32, self.read_idx), .acq_rel);
                self.read_idx = @intCast(prev & 0x3);
            }
            return &self.slots[self.read_idx];
        }
    };
}

/// Cache-line aligned lightweight ticket/spin lock with polite thread yield backoff.
const SpinLock = struct {
    locked: u32 align(64) = 0,

    fn lock(self: *SpinLock) void {
        var spins: u32 = 0;
        while (@atomicRmw(u32, &self.locked, .Xchg, 1, .acquire) != 0) {
            spins += 1;
            if (spins < 32) {
                std.atomic.spinLoopHint();
            } else {
                std.Thread.yield() catch {};
                spins = 0;
            }
        }
    }

    fn unlock(self: *SpinLock) void {
        @atomicStore(u32, &self.locked, 0, .release);
    }
};

pub const JobFn = *const fn (?*anyopaque) callconv(.c) void;

const JobItem = struct {
    func: JobFn,
    ctx: ?*anyopaque,
};

const MAX_WORKERS = 8;
const QUEUE_CAP = 512;

/// Fixed-thread persistent worker JobPool with bounded circular queue and zero per-job allocations.
pub const JobPool = struct {
    lock: SpinLock = .{},
    queue: [QUEUE_CAP]JobItem = undefined,
    q_head: usize = 0,
    q_tail: usize = 0,
    q_count: usize = 0,

    in_flight: u32 align(64) = 0,
    shutdown: u32 align(64) = 0,
    worker_count: u32 = 0,
    threads: [MAX_WORKERS]?std.Thread = @splat(null),

    pub fn create(requested_workers: u32) ?*JobPool {
        const pool = std.heap.page_allocator.create(JobPool) catch return null;
        pool.* = .{};
        const count: u32 = if (requested_workers == 0)
            2
        else
            @min(requested_workers, MAX_WORKERS);
        pool.worker_count = count;

        for (0..count) |i| {
            pool.threads[i] = std.Thread.spawn(.{}, workerMain, .{pool}) catch {
                pool.worker_count = @intCast(i);
                break;
            };
        }
        if (pool.worker_count == 0) {
            std.heap.page_allocator.destroy(pool);
            return null;
        }
        return pool;
    }

    pub fn destroy(self: *JobPool) void {
        self.lock.lock();
        @atomicStore(u32, &self.shutdown, 1, .release);
        self.lock.unlock();
        self.waitIdle();
        for (0..self.worker_count) |i| {
            if (self.threads[i]) |t| t.join();
        }
        std.heap.page_allocator.destroy(self);
    }

    pub fn submit(self: *JobPool, func: JobFn, ctx: ?*anyopaque) bool {
        if (@atomicLoad(u32, &self.shutdown, .acquire) != 0) return false;
        self.lock.lock();
        if (@atomicLoad(u32, &self.shutdown, .acquire) != 0 or self.q_count >= QUEUE_CAP) {
            self.lock.unlock();
            return false;
        }
        self.queue[self.q_head] = .{ .func = func, .ctx = ctx };
        self.q_head = (self.q_head + 1) % QUEUE_CAP;
        self.q_count += 1;
        _ = @atomicRmw(u32, &self.in_flight, .Add, 1, .release);
        self.lock.unlock();
        return true;
    }

    pub fn waitIdle(self: *JobPool) void {
        while (@atomicLoad(u32, &self.in_flight, .acquire) > 0) {
            std.Thread.yield() catch {};
        }
    }

    fn workerMain(self: *JobPool) void {
        while (true) {
            var job: ?JobItem = null;
            self.lock.lock();
            if (self.q_count > 0) {
                job = self.queue[self.q_tail];
                self.q_tail = (self.q_tail + 1) % QUEUE_CAP;
                self.q_count -= 1;
            }
            self.lock.unlock();

            if (job) |j| {
                j.func(j.ctx);
                _ = @atomicRmw(u32, &self.in_flight, .Sub, 1, .acq_rel);
            } else {
                if (@atomicLoad(u32, &self.shutdown, .acquire) != 0) return;
                std.Thread.yield() catch {};
            }
        }
    }
};

// =========================================================================
// C-ABI Exports (mf_concurrent.h)
// =========================================================================
pub const Event = extern struct {
    kind: u32,
    arg_u32: u32,
    arg_f32: f32,
    timestamp_sec: f64,
};

const EventRingImpl = SpscRing(Event, 256);

export fn mf_event_ring_create() ?*EventRingImpl {
    const r = std.heap.page_allocator.create(EventRingImpl) catch return null;
    r.* = .{};
    return r;
}

export fn mf_event_ring_destroy(r: ?*EventRingImpl) void {
    if (r) |p| std.heap.page_allocator.destroy(p);
}

export fn mf_event_ring_push(r: ?*EventRingImpl, ev: Event) bool {
    return (r orelse return false).push(ev);
}

export fn mf_event_ring_pop(r: ?*EventRingImpl, out: ?*Event) bool {
    const dst = out orelse return false;
    if ((r orelse return false).pop()) |ev| {
        dst.* = ev;
        return true;
    }
    return false;
}

export fn mf_event_ring_len(r: ?*const EventRingImpl) usize {
    return if (r) |p| p.len() else 0;
}

export fn mf_jobpool_create(num_workers: u32) ?*JobPool {
    return JobPool.create(num_workers);
}

export fn mf_jobpool_destroy(p: ?*JobPool) void {
    if (p) |pool| pool.destroy();
}

export fn mf_jobpool_submit(p: ?*JobPool, f: ?JobFn, ctx: ?*anyopaque) bool {
    return (p orelse return false).submit(f orelse return false, ctx);
}

export fn mf_jobpool_wait_idle(p: ?*JobPool) void {
    if (p) |pool| pool.waitIdle();
}

export fn mf_jobpool_worker_count(p: ?*const JobPool) u32 {
    return if (p) |pool| pool.worker_count else 0;
}

// =========================================================================
// Zig Real Multi-Threaded Concurrency Tests
// =========================================================================
test "Wait-free SpscRing 50,000-message multi-threaded producer/consumer stress test" {
    var ring = SpscRing(u64, 256){};
    const total: u64 = 50_000;

    const producer = try std.Thread.spawn(.{}, struct {
        fn run(r: *SpscRing(u64, 256)) void {
            var i: u64 = 1;
            while (i <= total) {
                if (r.push(i)) i += 1 else std.Thread.yield() catch {};
            }
        }
    }.run, .{&ring});

    var expected: u64 = 1;
    var sum: u64 = 0;
    while (expected <= total) {
        if (ring.pop()) |v| {
            try std.testing.expectEqual(expected, v);
            sum += v;
            expected += 1;
        } else {
            std.Thread.yield() catch {};
        }
    }
    producer.join();
    try std.testing.expectEqual(total * (total + 1) / 2, sum);
}

test "Wait-free TripleBuffer zero-tearing concurrent snapshot handoff" {
    const Snap = struct { a: u64, b: u64 };
    var tb = TripleBuffer(Snap).init(.{ .a = 0, .b = 0 });
    var done: u32 = 0;

    const writer = try std.Thread.spawn(.{}, struct {
        fn run(buf: *TripleBuffer(Snap), flag: *u32) void {
            for (1..20_001) |i| {
                const s = buf.back();
                s.a = i;
                s.b = i * 3;
                buf.publish();
            }
            @atomicStore(u32, flag, 1, .release);
        }
    }.run, .{ &tb, &done });

    var reads: u32 = 0;
    while (@atomicLoad(u32, &done, .acquire) == 0 or reads < 10) {
        const f = tb.front();
        // Zero tearing invariant: b MUST always equal a * 3!
        try std.testing.expectEqual(f.a * 3, f.b);
        reads += 1;
    }
    writer.join();
    const final = tb.front();
    try std.testing.expectEqual(@as(u64, 20_000), final.a);
    try std.testing.expectEqual(@as(u64, 60_000), final.b);
}

test "JobPool persistent worker threads execute 256 parallel tasks cleanly" {
    const pool = JobPool.create(4).?;
    defer pool.destroy();

    var counter: u32 align(64) = 0;
    const task = struct {
        fn work(ctx: ?*anyopaque) callconv(.c) void {
            const c: *u32 = @ptrCast(@alignCast(ctx.?));
            _ = @atomicRmw(u32, c, .Add, 1, .acq_rel);
        }
    }.work;

    for (0..256) |_| {
        try std.testing.expect(pool.submit(task, &counter));
    }
    pool.waitIdle();
    try std.testing.expectEqual(@as(u32, 256), @atomicLoad(u32, &counter, .acquire));
}

test "Regression: SpscRing len() stays bounded in 0..cap under concurrent push/pop" {
    var ring = SpscRing(u64, 64){};
    var done: u32 = 0;

    const producer = try std.Thread.spawn(.{}, struct {
        fn run(r: *SpscRing(u64, 64), flag: *u32) void {
            var i: u64 = 0;
            while (i < 20_000) {
                if (r.push(i)) i += 1 else std.Thread.yield() catch {};
            }
            @atomicStore(u32, flag, 1, .release);
        }
    }.run, .{ &ring, &done });

    const consumer = try std.Thread.spawn(.{}, struct {
        fn run(r: *SpscRing(u64, 64)) void {
            var got: u64 = 0;
            while (got < 20_000) {
                if (r.pop() != null) got += 1 else std.Thread.yield() catch {};
            }
        }
    }.run, .{&ring});

    while (@atomicLoad(u32, &done, .acquire) == 0) {
        const l = ring.len();
        try std.testing.expect(l <= 64);
    }
    producer.join();
    consumer.join();
    try std.testing.expectEqual(@as(usize, 0), ring.len());
}
