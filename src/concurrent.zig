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

/// Bounded lock-free Vyukov-style sequence-stamped Multi-Producer / Single-Consumer Ring.
/// Cache-line padded (`align(64)`) on producer cursor, consumer cursor, and every slot cell
/// to eliminate false sharing across Apple Silicon cores.
pub fn MpscQueue(comptime T: type, comptime cap_pow2: usize) type {
    comptime {
        std.debug.assert(cap_pow2 >= 2 and std.math.isPowerOfTwo(cap_pow2));
    }
    const mask: usize = cap_pow2 - 1;
    return struct {
        const Self = @This();

        const Cell = struct {
            seq: usize align(64) = 0,
            data: T = undefined,
        };

        enqueue_pos: usize align(64) = 0,
        dequeue_pos: usize align(64) = 0,
        cells: [cap_pow2]Cell align(64) = undefined,

        pub fn init() Self {
            var self = Self{};
            for (0..cap_pow2) |i| {
                self.cells[i] = .{ .seq = i, .data = undefined };
            }
            return self;
        }

        pub fn push(self: *Self, value: T) bool {
            var pos = @atomicLoad(usize, &self.enqueue_pos, .monotonic);
            while (true) {
                const cell = &self.cells[pos & mask];
                const seq = @atomicLoad(usize, &cell.seq, .acquire);
                const diff: isize = @bitCast(seq -% pos);
                if (diff == 0) {
                    if (@cmpxchgWeak(usize, &self.enqueue_pos, pos, pos +% 1, .monotonic, .monotonic)) |actual| {
                        pos = actual;
                    } else {
                        cell.data = value;
                        @atomicStore(usize, &cell.seq, pos +% 1, .release);
                        return true;
                    }
                } else if (diff < 0) {
                    return false;
                } else {
                    pos = @atomicLoad(usize, &self.enqueue_pos, .monotonic);
                }
            }
        }

        pub fn pop(self: *Self) ?T {
            const pos = @atomicLoad(usize, &self.dequeue_pos, .monotonic);
            const cell = &self.cells[pos & mask];
            const seq = @atomicLoad(usize, &cell.seq, .acquire);
            const diff: isize = @bitCast(seq -% (pos +% 1));
            if (diff != 0) return null;
            const val = cell.data;
            @atomicStore(usize, &cell.seq, pos +% cap_pow2, .release);
            @atomicStore(usize, &self.dequeue_pos, pos +% 1, .release);
            return val;
        }

        pub fn len(self: *const Self) usize {
            const deq = @atomicLoad(usize, &self.dequeue_pos, .acquire);
            const enq = @atomicLoad(usize, &self.enqueue_pos, .acquire);
            const diff: isize = @bitCast(enq -% deq);
            if (diff <= 0) return 0;
            return @min(@as(usize, @intCast(diff)), cap_pow2);
        }

        pub fn capacity() usize {
            return cap_pow2;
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
pub const ParallelRangeFn = *const fn (usize, usize, ?*anyopaque) callconv(.c) void;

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

    /// Zero-allocation stack-synchronized parallel range dispatch across worker threads
    /// with inline main-thread participation so single/small ranges have near-zero overhead.
    pub fn parallelFor(self: *JobPool, count: usize, chunk_size_in: usize, func: ParallelRangeFn, ctx: ?*anyopaque) void {
        if (count == 0) return;
        const workers: usize = @intCast(self.worker_count);
        const chunk: usize = if (chunk_size_in > 0)
            chunk_size_in
        else
            @max(@as(usize, 1), count / @max((workers + 1) * 4, 1));

        // Inline fast path for single-chunk ranges or shutdown state
        if (count <= chunk or workers == 0 or @atomicLoad(u32, &self.shutdown, .acquire) != 0) {
            func(0, count, ctx);
            return;
        }

        const num_chunks = (count + chunk - 1) / chunk;
        const State = struct {
            next_idx: usize align(64) = 0,
            active_workers: u32 align(64) = 0,
            total: usize,
            chunk_sz: usize,
            cb: ParallelRangeFn,
            user_ctx: ?*anyopaque,

            fn drain(st: *@This()) void {
                while (true) {
                    const start = @atomicRmw(usize, &st.next_idx, .Add, st.chunk_sz, .monotonic);
                    if (start >= st.total) break;
                    const end = @min(start + st.chunk_sz, st.total);
                    st.cb(start, end, st.user_ctx);
                }
            }

            fn workerEntry(raw: ?*anyopaque) callconv(.c) void {
                const st: *@This() = @ptrCast(@alignCast(raw.?));
                st.drain();
                _ = @atomicRmw(u32, &st.active_workers, .Sub, 1, .acq_rel);
            }
        };

        var state = State{
            .total = count,
            .chunk_sz = chunk,
            .cb = func,
            .user_ctx = ctx,
        };

        // Main thread participates too, so submit at most min(workers, num_chunks - 1) tasks
        const to_submit = @min(workers, num_chunks - 1);
        for (0..to_submit) |_| {
            _ = @atomicRmw(u32, &state.active_workers, .Add, 1, .acq_rel);
            if (!self.submit(State.workerEntry, &state)) {
                _ = @atomicRmw(u32, &state.active_workers, .Sub, 1, .acq_rel);
                break;
            }
        }

        // Main thread immediately participates in stealing chunks
        state.drain();

        // Wait until all spawned workers have finished touching stack-resident `state`
        var spins: u32 = 0;
        while (@atomicLoad(u32, &state.active_workers, .acquire) > 0) {
            spins += 1;
            if (spins < 64) {
                std.atomic.spinLoopHint();
            } else {
                std.Thread.yield() catch {};
                spins = 0;
            }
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

export fn mf_job_pool_parallel_for(p: ?*JobPool, count: usize, chunk_size: usize, f: ?ParallelRangeFn, ctx: ?*anyopaque) void {
    const func = f orelse return;
    if (count == 0) return;
    if (p) |pool| {
        pool.parallelFor(count, chunk_size, func, ctx);
    } else {
        func(0, count, ctx);
    }
}

pub const MpscMsg = extern struct {
    kind: u32 = 0,
    flags: u32 = 0,
    tag: u64 = 0,
    payload: ?*anyopaque = null,
};

const MpscQueueImpl = MpscQueue(MpscMsg, 1024);

export fn mf_mpsc_create() ?*MpscQueueImpl {
    const q = std.heap.page_allocator.create(MpscQueueImpl) catch return null;
    q.* = MpscQueueImpl.init();
    return q;
}

export fn mf_mpsc_destroy(q: ?*MpscQueueImpl) void {
    if (q) |p| std.heap.page_allocator.destroy(p);
}

export fn mf_mpsc_push(q: ?*MpscQueueImpl, msg: MpscMsg) bool {
    return (q orelse return false).push(msg);
}

export fn mf_mpsc_pop(q: ?*MpscQueueImpl, out: ?*MpscMsg) bool {
    const dst = out orelse return false;
    if ((q orelse return false).pop()) |msg| {
        dst.* = msg;
        return true;
    }
    return false;
}

export fn mf_mpsc_len(q: ?*const MpscQueueImpl) usize {
    return if (q) |p| p.len() else 0;
}

export fn mf_mpsc_capacity(q: ?*const MpscQueueImpl) usize {
    _ = q;
    return MpscQueueImpl.capacity();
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

test "Vyukov lock-free MpscQueue 4-producer 80,000-message concurrent stress test" {
    var q = MpscQueue(u64, 256).init();
    const per_producer: u64 = 20_000;
    const num_producers: usize = 4;
    var threads: [num_producers]std.Thread = undefined;

    for (0..num_producers) |tid| {
        threads[tid] = try std.Thread.spawn(.{}, struct {
            fn run(queue: *MpscQueue(u64, 256), base: u64) void {
                var i: u64 = 1;
                while (i <= per_producer) {
                    if (queue.push(base + i)) i += 1 else std.Thread.yield() catch {};
                }
            }
        }.run, .{ &q, @as(u64, @intCast(tid)) * per_producer });
    }

    const total = per_producer * num_producers;
    var received: u64 = 0;
    var sum: u128 = 0;
    while (received < total) {
        if (q.pop()) |v| {
            sum += v;
            received += 1;
        } else {
            std.Thread.yield() catch {};
        }
    }
    for (threads) |t| t.join();
    const expected_sum: u128 = @as(u128, total) * @as(u128, total + 1) / 2;
    try std.testing.expectEqual(expected_sum, sum);
    try std.testing.expectEqual(@as(usize, 0), q.len());

    // Bounded full-queue backpressure test
    var small = MpscQueue(u32, 4).init();
    try std.testing.expect(small.push(10));
    try std.testing.expect(small.push(20));
    try std.testing.expect(small.push(30));
    try std.testing.expect(small.push(40));
    try std.testing.expect(!small.push(50)); // Full!
    try std.testing.expectEqual(@as(usize, 4), small.len());
    try std.testing.expectEqual(@as(u32, 10), small.pop().?);
    try std.testing.expect(small.push(50));
}

test "JobPool parallelFor covers exact ranges across small inline & large multi-threaded workloads" {
    const pool = JobPool.create(4).?;
    defer pool.destroy();

    const N: usize = 4097;
    var out: [N]u32 = @splat(0);

    const fillFn = struct {
        fn run(start: usize, end: usize, ctx: ?*anyopaque) callconv(.c) void {
            const arr: [*]u32 = @ptrCast(@alignCast(ctx.?));
            for (start..end) |i| {
                arr[i] = @as(u32, @intCast(i * 3 + 7));
            }
        }
    }.run;

    // Large range with odd chunk size
    pool.parallelFor(N, 64, fillFn, &out);
    for (0..N) |i| {
        try std.testing.expectEqual(@as(u32, @intCast(i * 3 + 7)), out[i]);
    }

    // Small inline range & zero count
    var tiny = [_]u32{ 0, 0, 0 };
    pool.parallelFor(3, 16, fillFn, &tiny);
    try std.testing.expectEqualSlices(u32, &[_]u32{ 7, 10, 13 }, &tiny);
    pool.parallelFor(0, 16, fillFn, &tiny);

    // Null pool C-ABI fallback executes inline cleanly
    var fallback = [_]u32{ 0, 0, 0, 0 };
    mf_job_pool_parallel_for(null, 4, 2, fillFn, &fallback);
    try std.testing.expectEqualSlices(u32, &[_]u32{ 7, 10, 13, 16 }, &fallback);
}
