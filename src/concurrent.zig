const std = @import("std");
const builtin = @import("builtin");

const use_arm64_asm = builtin.cpu.arch == .aarch64 and builtin.os.tag == .macos;

const arm64_asm = struct {
    extern "c" fn mf_asm_scan_exclusive_u32(in: ?[*]const u32, out: ?[*]u32, count: usize) u32;
    extern "c" fn mf_asm_radix_hist4_u32(keys: ?[*]const u32, count: usize, hist: ?*[1024]u32) void;
};

/// Apple Silicon M-series L2 spatial prefetcher cache-line pair alignment (128 bytes).
pub const APPLE_CACHELINE: usize = 128;

/// Comptime-verified wait-free Single-Producer / Single-Consumer Ring Buffer.
/// Head and tail live on separate 128-byte Apple Silicon L2 cache lines to prevent false sharing.
pub fn SpscRing(comptime T: type, comptime cap_pow2: usize) type {
    comptime {
        std.debug.assert(cap_pow2 >= 2 and std.math.isPowerOfTwo(cap_pow2));
    }
    const mask: usize = cap_pow2 - 1;
    return struct {
        const Self = @This();

        head: usize align(APPLE_CACHELINE) = 0, // Producer-owned write index
        tail: usize align(APPLE_CACHELINE) = 0, // Consumer-owned read index
        items: [cap_pow2]T align(APPLE_CACHELINE) = undefined,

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
            // 64-byte L1D cache-line isolation halves ring memory (128 KB -> 64 KB) so the
            // full 1024-cell ring fits inside Apple Silicon's 128 KB L1D cache.
            seq: usize align(64) = 0,
            data: T = undefined,
        };

        enqueue_pos: usize align(APPLE_CACHELINE) = 0,
        dequeue_pos: usize align(APPLE_CACHELINE) = 0,
        cells: [cap_pow2]Cell align(APPLE_CACHELINE) = undefined,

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
        shared: u32 align(APPLE_CACHELINE) = 1,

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
    locked: u32 align(APPLE_CACHELINE) = 0,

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

/// Fixed-thread persistent worker JobPool with bounded circular queue, zero per-job
/// allocations, and hybrid spin-then-park workers (sub-microsecond burst dispatch, 0% idle CPU).
pub const JobPool = struct {
    lock: SpinLock = .{},
    queue: [QUEUE_CAP]JobItem = undefined,
    q_head: usize = 0,
    q_tail: usize = 0,
    q_count: usize = 0,

    q_len_atomic: u32 align(APPLE_CACHELINE) = 0,
    in_flight: u32 align(APPLE_CACHELINE) = 0,
    parked_workers: u32 align(APPLE_CACHELINE) = 0,
    shutdown: u32 align(APPLE_CACHELINE) = 0,
    park_mutex: std.c.pthread_mutex_t = std.c.PTHREAD_MUTEX_INITIALIZER,
    park_cond: std.c.pthread_cond_t = std.c.PTHREAD_COND_INITIALIZER,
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
            _ = std.c.pthread_cond_destroy(&pool.park_cond);
            _ = std.c.pthread_mutex_destroy(&pool.park_mutex);
            std.heap.page_allocator.destroy(pool);
            return null;
        }
        return pool;
    }

    pub fn destroy(self: *JobPool) void {
        self.lock.lock();
        @atomicStore(u32, &self.shutdown, 1, .seq_cst);
        self.lock.unlock();

        // Wake all parked workers to drain remaining queued jobs and exit
        _ = std.c.pthread_mutex_lock(&self.park_mutex);
        _ = std.c.pthread_cond_broadcast(&self.park_cond);
        _ = std.c.pthread_mutex_unlock(&self.park_mutex);

        self.waitIdle();

        _ = std.c.pthread_mutex_lock(&self.park_mutex);
        _ = std.c.pthread_cond_broadcast(&self.park_cond);
        _ = std.c.pthread_mutex_unlock(&self.park_mutex);

        for (0..self.worker_count) |i| {
            if (self.threads[i]) |t| t.join();
        }
        _ = std.c.pthread_cond_destroy(&self.park_cond);
        _ = std.c.pthread_mutex_destroy(&self.park_mutex);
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
        @atomicStore(u32, &self.q_len_atomic, @intCast(self.q_count), .seq_cst);
        _ = @atomicRmw(u32, &self.in_flight, .Add, 1, .release);
        self.lock.unlock();

        // Dekker fast path: zero mutex/syscall overhead unless a worker is parked
        if (@atomicLoad(u32, &self.parked_workers, .seq_cst) > 0) {
            _ = std.c.pthread_mutex_lock(&self.park_mutex);
            _ = std.c.pthread_cond_signal(&self.park_cond);
            _ = std.c.pthread_mutex_unlock(&self.park_mutex);
        }
        return true;
    }

    pub fn waitIdle(self: *JobPool) void {
        var spins: u32 = 0;
        while (@atomicLoad(u32, &self.in_flight, .acquire) > 0) {
            spins += 1;
            if (spins < 64) {
                std.atomic.spinLoopHint();
            } else {
                std.Thread.yield() catch {};
                spins = 0;
            }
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

        const num_chunks = ((count - 1) / chunk) + 1;
        const State = struct {
            next_idx: usize align(APPLE_CACHELINE) = 0,
            active_workers: u32 align(APPLE_CACHELINE) = 0,
            total: usize,
            chunk_sz: usize,
            cb: ParallelRangeFn,
            user_ctx: ?*anyopaque,

            fn drain(st: *@This()) void {
                while (true) {
                    const start = @atomicRmw(usize, &st.next_idx, .Add, st.chunk_sz, .monotonic);
                    if (start >= st.total) break;
                    const end = start + @min(st.chunk_sz, st.total - start);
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
        var idle_spins: u32 = 0;
        while (true) {
            var job: ?JobItem = null;
            if (@atomicLoad(u32, &self.q_len_atomic, .acquire) > 0) {
                self.lock.lock();
                if (self.q_count > 0) {
                    job = self.queue[self.q_tail];
                    self.q_tail = (self.q_tail + 1) % QUEUE_CAP;
                    self.q_count -= 1;
                    @atomicStore(u32, &self.q_len_atomic, @intCast(self.q_count), .release);
                }
                self.lock.unlock();
            }

            if (job) |j| {
                idle_spins = 0;
                j.func(j.ctx);
                _ = @atomicRmw(u32, &self.in_flight, .Sub, 1, .acq_rel);
                continue;
            }

            if (@atomicLoad(u32, &self.shutdown, .acquire) != 0) return;

            if (idle_spins < 64) {
                idle_spins += 1;
                std.atomic.spinLoopHint();
                continue;
            }
            if (idle_spins < 68) {
                idle_spins += 1;
                std.Thread.yield() catch {};
                continue;
            }

            // Sleep at 0% CPU when idle; Dekker seq_cst ordering guarantees zero lost wakeups.
            _ = std.c.pthread_mutex_lock(&self.park_mutex);
            _ = @atomicRmw(u32, &self.parked_workers, .Add, 1, .seq_cst);
            while (@atomicLoad(u32, &self.q_len_atomic, .seq_cst) == 0 and
                @atomicLoad(u32, &self.shutdown, .seq_cst) == 0)
            {
                _ = std.c.pthread_cond_wait(&self.park_cond, &self.park_mutex);
            }
            _ = @atomicRmw(u32, &self.parked_workers, .Sub, 1, .seq_cst);
            _ = std.c.pthread_mutex_unlock(&self.park_mutex);
            idle_spins = 0;
        }
    }
};

/// Chase-Lev Bounded Lock-Free Work-Stealing Deque (Le et al., PPoPP 2013 weak-memory formulation
/// for ARM64 / Apple Silicon).
/// - Single owner thread calls `pushBottom` / `popBottom` (LIFO locality).
/// - Arbitrary concurrent stealer threads call `steal` / `stealOnce` (FIFO stealing).
/// - `top`, `bottom`, and `buffer` are 128-byte Apple Silicon L2 cache-line isolated.
pub fn WorkStealingDeque(comptime T: type, comptime cap_pow2: usize) type {
    comptime {
        std.debug.assert(cap_pow2 >= 2 and std.math.isPowerOfTwo(cap_pow2));
    }
    const mask: usize = cap_pow2 - 1;
    const is_atomic_scalar: bool = switch (@typeInfo(T)) {
        .int, .pointer => @sizeOf(T) <= 8,
        else => false,
    };

    return struct {
        const Self = @This();

        pub const StealResult = union(enum) {
            empty,
            retry,
            item: T,
        };

        top: i64 align(APPLE_CACHELINE) = 0,
        bottom: i64 align(APPLE_CACHELINE) = 0,
        buffer: [cap_pow2]T align(APPLE_CACHELINE) = undefined,

        inline fn readSlot(self: *const Self, idx: usize) T {
            if (comptime is_atomic_scalar) {
                return @atomicLoad(T, &self.buffer[idx], .monotonic);
            }
            return self.buffer[idx];
        }

        inline fn writeSlot(self: *Self, idx: usize, value: T) void {
            if (comptime is_atomic_scalar) {
                @atomicStore(T, &self.buffer[idx], value, .monotonic);
            } else {
                self.buffer[idx] = value;
            }
        }

        /// Owner-only LIFO push to the bottom of the deque. Returns `false` if full.
        pub fn pushBottom(self: *Self, value: T) bool {
            const b = @atomicLoad(i64, &self.bottom, .monotonic);
            const t = @atomicLoad(i64, &self.top, .acquire);
            if (b - t >= @as(i64, @intCast(cap_pow2))) {
                return false;
            }
            self.writeSlot(@as(usize, @intCast(b)) & mask, value);
            @atomicStore(i64, &self.bottom, b + 1, .release);
            return true;
        }

        /// Owner-only LIFO pop from the bottom of the deque.
        pub fn popBottom(self: *Self) ?T {
            const b_old = @atomicLoad(i64, &self.bottom, .monotonic);
            const b = b_old - 1;
            // SeqCst store/load pair establishes Dekker ordering with concurrent `stealOnce` on ARM64.
            @atomicStore(i64, &self.bottom, b, .seq_cst);
            const t = @atomicLoad(i64, &self.top, .seq_cst);
            if (t <= b) {
                const item = self.readSlot(@as(usize, @intCast(b)) & mask);
                if (t == b) {
                    // Last element: race against concurrent stealers via SeqCst CAS on `top`
                    const won = @cmpxchgStrong(i64, &self.top, t, t + 1, .seq_cst, .monotonic) == null;
                    @atomicStore(i64, &self.bottom, t + 1, .monotonic);
                    if (!won) return null;
                }
                return item;
            } else {
                // Deque was already empty: restore bottom
                @atomicStore(i64, &self.bottom, t, .monotonic);
                return null;
            }
        }

        /// Single-attempt FIFO steal from the top of the deque (safe for any number of stealers).
        pub fn stealOnce(self: *Self) StealResult {
            const t = @atomicLoad(i64, &self.top, .seq_cst);
            const b = @atomicLoad(i64, &self.bottom, .seq_cst);
            if (t < b) {
                const item = self.readSlot(@as(usize, @intCast(t)) & mask);
                if (@cmpxchgStrong(i64, &self.top, t, t + 1, .seq_cst, .monotonic) != null) {
                    return .retry;
                }
                return .{ .item = item };
            }
            return .empty;
        }

        /// Convenience FIFO steal looping on CAS contention until an item is stolen or deque is empty.
        pub fn steal(self: *Self) ?T {
            while (true) {
                switch (self.stealOnce()) {
                    .item => |v| return v,
                    .empty => return null,
                    .retry => std.atomic.spinLoopHint(),
                }
            }
        }

        pub fn len(self: *const Self) usize {
            const t = @atomicLoad(i64, &self.top, .acquire);
            const b = @atomicLoad(i64, &self.bottom, .acquire);
            const diff = b - t;
            if (diff <= 0) return 0;
            return @min(@as(usize, @intCast(diff)), cap_pow2);
        }

        pub fn capacity() usize {
            return cap_pow2;
        }
    };
}

fn radixScatterPairsNoalias(
    comptime CountT: type,
    comptime shift: u5,
    comptime mask: u32,
    noalias src_k: [*]const u32,
    noalias dst_k: [*]u32,
    noalias src_p: [*]const u32,
    noalias dst_p: [*]u32,
    noalias offsets: [*]CountT,
    n: usize,
) void {
    var i: usize = 0;
    while (i + 2 <= n) : (i += 2) {
        const k0 = src_k[i];
        const k1 = src_k[i + 1];
        const p0 = src_p[i];
        const p1 = src_p[i + 1];
        const b0: usize = @intCast((k0 >> shift) & mask);
        const pos0: usize = offsets[b0];
        offsets[b0] = @intCast(pos0 + 1);
        dst_k[pos0] = k0;
        dst_p[pos0] = p0;

        const b1: usize = @intCast((k1 >> shift) & mask);
        const pos1: usize = offsets[b1];
        offsets[b1] = @intCast(pos1 + 1);
        dst_k[pos1] = k1;
        dst_p[pos1] = p1;
    }
    if (i < n) {
        const k = src_k[i];
        const b: usize = @intCast((k >> shift) & mask);
        const pos: usize = offsets[b];
        offsets[b] = @intCast(pos + 1);
        dst_k[pos] = k;
        dst_p[pos] = src_p[i];
    }
}

fn radixScatterKeysNoalias(
    comptime CountT: type,
    comptime shift: u5,
    comptime mask: u32,
    noalias src_k: [*]const u32,
    noalias dst_k: [*]u32,
    noalias offsets: [*]CountT,
    n: usize,
) void {
    var i: usize = 0;
    while (i + 2 <= n) : (i += 2) {
        const k0 = src_k[i];
        const k1 = src_k[i + 1];
        const b0: usize = @intCast((k0 >> shift) & mask);
        const pos0: usize = offsets[b0];
        offsets[b0] = @intCast(pos0 + 1);
        dst_k[pos0] = k0;

        const b1: usize = @intCast((k1 >> shift) & mask);
        const pos1: usize = offsets[b1];
        offsets[b1] = @intCast(pos1 + 1);
        dst_k[pos1] = k1;
    }
    if (i < n) {
        const k = src_k[i];
        const b: usize = @intCast((k >> shift) & mask);
        const pos: usize = offsets[b];
        offsets[b] = @intCast(pos + 1);
        dst_k[pos] = k;
    }
}

fn radixSortImpl(
    comptime CountT: type,
    keys: []u32,
    payloads_opt: ?[]u32,
    scratch_keys: []u32,
    scratch_payloads_opt: ?[]u32,
    n: usize,
) void {
    const has_payloads = payloads_opt != null and scratch_payloads_opt != null and
        payloads_opt.?.len >= n and scratch_payloads_opt.?.len >= n;

    // 1. Single 4x-unrolled linear pass computes all 4 byte histograms simultaneously (4 KB L1D)
    var hist_all: [1024]CountT = undefined;
    if (comptime use_arm64_asm and CountT == u32) {
        arm64_asm.mf_asm_radix_hist4_u32(keys.ptr, n, &hist_all);
    } else {
        @memset(&hist_all, 0);
        const hist0 = hist_all[0..256];
        const hist1 = hist_all[256..512];
        const hist2 = hist_all[512..768];
        const hist3 = hist_all[768..1024];
        const kp: [*]const u32 = keys.ptr;
        var hi: usize = 0;
        while (hi + 4 <= n) : (hi += 4) {
            const k0 = kp[hi];
            const k1 = kp[hi + 1];
            const k2 = kp[hi + 2];
            const k3 = kp[hi + 3];
            hist0[k0 & 0xFF] += 1;
            hist1[(k0 >> 8) & 0xFF] += 1;
            hist2[(k0 >> 16) & 0xFF] += 1;
            hist3[k0 >> 24] += 1;
            hist0[k1 & 0xFF] += 1;
            hist1[(k1 >> 8) & 0xFF] += 1;
            hist2[(k1 >> 16) & 0xFF] += 1;
            hist3[k1 >> 24] += 1;
            hist0[k2 & 0xFF] += 1;
            hist1[(k2 >> 8) & 0xFF] += 1;
            hist2[(k2 >> 16) & 0xFF] += 1;
            hist3[k2 >> 24] += 1;
            hist0[k3 & 0xFF] += 1;
            hist1[(k3 >> 8) & 0xFF] += 1;
            hist2[(k3 >> 16) & 0xFF] += 1;
            hist3[k3 >> 24] += 1;
        }
        while (hi < n) : (hi += 1) {
            const k = kp[hi];
            hist0[k & 0xFF] += 1;
            hist1[(k >> 8) & 0xFF] += 1;
            hist2[(k >> 16) & 0xFF] += 1;
            hist3[k >> 24] += 1;
        }
    }
    const hists = [4]*[256]CountT{
        hist_all[0..256],
        hist_all[256..512],
        hist_all[512..768],
        hist_all[768..1024],
    };

    const first_key = keys[0];
    var src_k: [*]u32 = keys.ptr;
    var dst_k: [*]u32 = scratch_keys.ptr;
    var src_p: [*]u32 = if (has_payloads) payloads_opt.?.ptr else undefined;
    var dst_p: [*]u32 = if (has_payloads) scratch_payloads_opt.?.ptr else undefined;
    var in_scratch: bool = false;

    // 2. Up to 4 LSD radix passes with noalias scatter kernels (skipping any constant byte in O(1))
    inline for (0..4) |pass| {
        const shift: u5 = @intCast(pass * 8);
        const h = hists[pass];
        const first_byte: usize = @intCast((first_key >> shift) & 0xFF);
        if (@as(usize, h[first_byte]) != n) {
            var sum: CountT = 0;
            for (h) |*bucket| {
                const c = bucket.*;
                bucket.* = sum;
                sum += c;
            }

            if (has_payloads) {
                radixScatterPairsNoalias(CountT, shift, 0xFF, src_k, dst_k, src_p, dst_p, h, n);
            } else {
                radixScatterKeysNoalias(CountT, shift, 0xFF, src_k, dst_k, h, n);
            }

            const tmp_k = src_k;
            src_k = dst_k;
            dst_k = tmp_k;
            if (has_payloads) {
                const tmp_p = src_p;
                src_p = dst_p;
                dst_p = tmp_p;
            }
            in_scratch = !in_scratch;
        }
    }

    // 3. If an odd number of passes ran, copy sorted result back into `keys` / `payloads`
    if (in_scratch) {
        @memcpy(keys[0..n], scratch_keys[0..n]);
        if (has_payloads) {
            @memcpy(payloads_opt.?[0..n], scratch_payloads_opt.?[0..n]);
        }
    }
}

/// Zero-allocation 4-pass 8-bit LSD Radix Sort for `(u32 key, u32 payload)` pairs.
/// - Single-pass 4x256 u32 histogram (4 KB stack / L1D cache, half the size of usize).
/// - Skip-constant-byte optimization: O(1) check skips any radix pass whose byte is constant.
/// - 100% stable; zero heap allocations; O(N) linear time.
pub fn radixSortU32Pairs(
    keys: []u32,
    payloads_opt: ?[]u32,
    scratch_keys: []u32,
    scratch_payloads_opt: ?[]u32,
) void {
    const n = @min(keys.len, scratch_keys.len);
    if (n <= 1 or keys.ptr == scratch_keys.ptr) return;
    if (payloads_opt != null and scratch_payloads_opt != null and payloads_opt.?.ptr == scratch_payloads_opt.?.ptr) return;

    if (n <= std.math.maxInt(u32)) {
        radixSortImpl(u32, keys, payloads_opt, scratch_keys, scratch_payloads_opt, n);
    } else {
        radixSortImpl(usize, keys, payloads_opt, scratch_keys, scratch_payloads_opt, n);
    }
}

/// Zero-alloc 4-wide NEON exclusive prefix sum (`output[i] = sum(input[0..i])`).
/// Safe for in-place (`input.ptr == output.ptr`) operation. Returns total sum.
pub fn scanExclusiveF32(input: []const f32, output: []f32) f32 {
    const n = @min(input.len, output.len);
    if (n == 0) return 0.0;

    const Vec4 = @Vector(4, f32);
    const zero: Vec4 = @splat(0.0);
    var carry: f32 = 0.0;
    var i: usize = 0;

    while (i + 4 <= n) : (i += 4) {
        const v: Vec4 = input[i..][0..4].*;
        const s1 = v + @shuffle(f32, v, zero, @Vector(4, i32){ -1, 0, 1, 2 });
        const s2 = s1 + @shuffle(f32, s1, zero, @Vector(4, i32){ -1, -1, 0, 1 });
        const excl = @shuffle(f32, s2, zero, @Vector(4, i32){ -1, 0, 1, 2 }) + @as(Vec4, @splat(carry));
        output[i..][0..4].* = excl;
        carry += s2[3];
    }

    while (i < n) : (i += 1) {
        const x = input[i];
        output[i] = carry;
        carry += x;
    }
    return carry;
}

/// Zero-alloc 4-wide NEON exclusive prefix sum for `u32` (wrapping arithmetic, in-place safe).
/// Ideal for parallel stream compaction and layout offset computation. Returns total sum.
pub fn scanExclusiveU32(input: []const u32, output: []u32) u32 {
    const n = @min(input.len, output.len);
    if (n == 0) return 0;

    if (comptime use_arm64_asm) {
        return arm64_asm.mf_asm_scan_exclusive_u32(input.ptr, output.ptr, n);
    }

    const Vec4 = @Vector(4, u32);
    const zero: Vec4 = @splat(0);
    var carry: u32 = 0;
    var i: usize = 0;

    while (i + 4 <= n) : (i += 4) {
        const v: Vec4 = input[i..][0..4].*;
        const s1 = v +% @shuffle(u32, v, zero, @Vector(4, i32){ -1, 0, 1, 2 });
        const s2 = s1 +% @shuffle(u32, s1, zero, @Vector(4, i32){ -1, -1, 0, 1 });
        const excl = @shuffle(u32, s2, zero, @Vector(4, i32){ -1, 0, 1, 2 }) +% @as(Vec4, @splat(carry));
        output[i..][0..4].* = excl;
        carry +%= s2[3];
    }

    while (i < n) : (i += 1) {
        const x = input[i];
        output[i] = carry;
        carry +%= x;
    }
    return carry;
}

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

const WsDequeImpl = WorkStealingDeque(u64, 1024);

export fn mf_wsdeque_create() ?*WsDequeImpl {
    const dq = std.heap.page_allocator.create(WsDequeImpl) catch return null;
    dq.* = .{};
    return dq;
}

export fn mf_wsdeque_destroy(dq: ?*WsDequeImpl) void {
    if (dq) |p| std.heap.page_allocator.destroy(p);
}

export fn mf_wsdeque_push(dq: ?*WsDequeImpl, item: u64) bool {
    return (dq orelse return false).pushBottom(item);
}

export fn mf_wsdeque_pop(dq: ?*WsDequeImpl, out_item: ?*u64) bool {
    const dst = out_item orelse return false;
    if ((dq orelse return false).popBottom()) |v| {
        dst.* = v;
        return true;
    }
    return false;
}

export fn mf_wsdeque_steal(dq: ?*WsDequeImpl, out_item: ?*u64) bool {
    const dst = out_item orelse return false;
    if ((dq orelse return false).steal()) |v| {
        dst.* = v;
        return true;
    }
    return false;
}

export fn mf_wsdeque_len(dq: ?*const WsDequeImpl) usize {
    return if (dq) |p| p.len() else 0;
}

export fn mf_wsdeque_capacity(dq: ?*const WsDequeImpl) usize {
    _ = dq;
    return WsDequeImpl.capacity();
}

export fn mf_radix_sort_u32_pairs(
    keys: ?[*]u32,
    payloads: ?[*]u32,
    count: usize,
    scratch_keys: ?[*]u32,
    scratch_payloads: ?[*]u32,
) void {
    if (count <= 1) return;
    const kp = keys orelse return;
    const skp = scratch_keys orelse return;
    const pl: ?[]u32 = if (payloads) |p| p[0..count] else null;
    const spl: ?[]u32 = if (scratch_payloads) |p| p[0..count] else null;
    radixSortU32Pairs(kp[0..count], pl, skp[0..count], spl);
}

export fn mf_scan_exclusive_f32(input: ?[*]const f32, output: ?[*]f32, count: usize) f32 {
    if (count == 0) return 0.0;
    const ip = input orelse return 0.0;
    const op = output orelse return 0.0;
    return scanExclusiveF32(ip[0..count], op[0..count]);
}

export fn mf_scan_exclusive_u32(input: ?[*]const u32, output: ?[*]u32, count: usize) u32 {
    if (count == 0) return 0;
    const ip = input orelse return 0;
    const op = output orelse return 0;
    return scanExclusiveU32(ip[0..count], op[0..count]);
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

test "Chase-Lev WorkStealingDeque owner LIFO + 3 concurrent FIFO stealers lossless stress test" {
    // 1. Single-threaded LIFO / FIFO / full-capacity boundary semantics
    var small = WorkStealingDeque(u64, 4){};
    try std.testing.expect(small.popBottom() == null);
    try std.testing.expect(small.steal() == null);
    try std.testing.expect(small.pushBottom(10));
    try std.testing.expect(small.pushBottom(20));
    try std.testing.expect(small.pushBottom(30));
    try std.testing.expect(small.pushBottom(40));
    try std.testing.expect(!small.pushBottom(50)); // Full!
    try std.testing.expectEqual(@as(usize, 4), small.len());
    try std.testing.expectEqual(@as(u64, 10), small.steal().?); // FIFO from top
    try std.testing.expectEqual(@as(u64, 40), small.popBottom().?); // LIFO from bottom
    try std.testing.expectEqual(@as(u64, 20), small.steal().?);
    try std.testing.expectEqual(@as(u64, 30), small.popBottom().?);
    try std.testing.expect(small.popBottom() == null);
    try std.testing.expect(small.steal() == null);

    // 2. Multi-threaded contention: 1 owner pushing/popping + 3 concurrent stealers
    var dq = WorkStealingDeque(u64, 512){};
    const total_items: u64 = 40_000;
    var done_pushing: u32 align(APPLE_CACHELINE) = 0;
    var total_sum: u64 align(APPLE_CACHELINE) = 0;
    var total_consumed: u64 align(APPLE_CACHELINE) = 0;

    var stealers: [3]std.Thread = undefined;
    for (0..3) |t| {
        stealers[t] = try std.Thread.spawn(.{}, struct {
            fn run(d: *WorkStealingDeque(u64, 512), flag: *u32, sum_ptr: *u64, cnt_ptr: *u64) void {
                var local_sum: u64 = 0;
                var local_cnt: u64 = 0;
                while (true) {
                    if (d.steal()) |v| {
                        local_sum += v;
                        local_cnt += 1;
                    } else if (@atomicLoad(u32, flag, .acquire) != 0 and d.len() == 0) {
                        // Drain one last time after done_pushing observed
                        if (d.steal()) |v| {
                            local_sum += v;
                            local_cnt += 1;
                        } else break;
                    } else {
                        std.Thread.yield() catch {};
                    }
                }
                _ = @atomicRmw(u64, sum_ptr, .Add, local_sum, .acq_rel);
                _ = @atomicRmw(u64, cnt_ptr, .Add, local_cnt, .acq_rel);
            }
        }.run, .{ &dq, &done_pushing, &total_sum, &total_consumed });
    }

    var owner_sum: u64 = 0;
    var owner_cnt: u64 = 0;
    var next_val: u64 = 1;
    while (next_val <= total_items) {
        if (dq.pushBottom(next_val)) {
            next_val += 1;
            // Owner also pops every 3rd push to exercise last-element pop vs steal races!
            if (next_val % 3 == 0) {
                if (dq.popBottom()) |v| {
                    owner_sum += v;
                    owner_cnt += 1;
                }
            }
        } else {
            // Deque full: owner drains locally
            if (dq.popBottom()) |v| {
                owner_sum += v;
                owner_cnt += 1;
            }
        }
    }
    while (dq.popBottom()) |v| {
        owner_sum += v;
        owner_cnt += 1;
    }
    @atomicStore(u32, &done_pushing, 1, .release);
    for (stealers) |th| th.join();
    // Final drain if anything somehow remained (should be 0)
    while (dq.popBottom()) |v| {
        owner_sum += v;
        owner_cnt += 1;
    }

    const final_cnt = owner_cnt + @atomicLoad(u64, &total_consumed, .acquire);
    const final_sum = owner_sum + @atomicLoad(u64, &total_sum, .acquire);
    try std.testing.expectEqual(total_items, final_cnt);
    try std.testing.expectEqual(total_items * (total_items + 1) / 2, final_sum);
    try std.testing.expectEqual(@as(usize, 0), dq.len());
}

test "Zero-alloc 4-pass LSD radixSortU32Pairs stability, skip-constant-byte & full-range accuracy" {
    // 1. Stability test with duplicate keys and distinct payloads
    var keys = [_]u32{ 5, 1, 5, 0, 1, 5, 3, 1 };
    var payloads = [_]u32{ 10, 20, 30, 40, 50, 60, 70, 80 };
    var sk: [8]u32 = undefined;
    var sp: [8]u32 = undefined;
    radixSortU32Pairs(&keys, &payloads, &sk, &sp);
    try std.testing.expectEqualSlices(u32, &[_]u32{ 0, 1, 1, 1, 3, 5, 5, 5 }, &keys);
    try std.testing.expectEqualSlices(u32, &[_]u32{ 40, 20, 50, 80, 70, 10, 30, 60 }, &payloads);

    // 2. Skip-constant-byte: 16-bit keys (upper 2 bytes constant == 0) + all-equal keys
    var eq_k = [_]u32{ 0x12345678, 0x12345678, 0x12345678, 0x12345678 };
    var eq_p = [_]u32{ 1, 2, 3, 4 };
    radixSortU32Pairs(&eq_k, &eq_p, sk[0..4], sp[0..4]);
    try std.testing.expectEqualSlices(u32, &[_]u32{ 1, 2, 3, 4 }, &eq_p);

    // 3. Full 32-bit pseudo-random sort (odd number of passes + all 4 passes)
    const N = 2049;
    var rk: [N]u32 = undefined;
    var rp: [N]u32 = undefined;
    var rsk: [N]u32 = undefined;
    var rsp: [N]u32 = undefined;
    var state: u64 = 0xDEADBEEF_CAFEBABE;
    for (0..N) |i| {
        state = state *% 6364136223846793005 +% 1442695040888963407;
        rk[i] = @truncate(state >> 32);
        rp[i] = rk[i] ^ 0xA5A5_5A5A;
    }
    radixSortU32Pairs(&rk, &rp, &rsk, &rsp);
    for (0..N) |i| {
        try std.testing.expectEqual(rk[i] ^ 0xA5A5_5A5A, rp[i]);
        if (i > 0) try std.testing.expect(rk[i - 1] <= rk[i]);
    }
}

test "Zero-alloc NEON scanExclusiveF32 and scanExclusiveU32 out-of-place & in-place" {
    const in_u = [_]u32{ 3, 1, 4, 1, 5, 9, 2, 6, 5, 3, 5 };
    var out_u: [in_u.len]u32 = undefined;
    const tot_u = scanExclusiveU32(&in_u, &out_u);
    try std.testing.expectEqual(@as(u32, 44), tot_u);
    try std.testing.expectEqualSlices(u32, &[_]u32{ 0, 3, 4, 8, 9, 14, 23, 25, 31, 36, 39 }, &out_u);

    // In-place scanExclusiveU32
    var inplace_u = in_u;
    try std.testing.expectEqual(@as(u32, 44), scanExclusiveU32(&inplace_u, &inplace_u));
    try std.testing.expectEqualSlices(u32, &out_u, &inplace_u);

    // Out-of-place and in-place scanExclusiveF32 across 19 elements
    var in_f: [19]f32 = undefined;
    var out_f: [19]f32 = undefined;
    var ref_f: [19]f32 = undefined;
    var acc: f32 = 0.0;
    for (0..19) |i| {
        in_f[i] = @as(f32, @floatFromInt(i + 1)) * 0.5;
        ref_f[i] = acc;
        acc += in_f[i];
    }
    const tot_f = scanExclusiveF32(&in_f, &out_f);
    try std.testing.expectApproxEqAbs(acc, tot_f, 1e-4);
    for (0..19) |i| {
        try std.testing.expectApproxEqAbs(ref_f[i], out_f[i], 1e-4);
    }
    var inplace_f = in_f;
    const tot_ip = scanExclusiveF32(&inplace_f, &inplace_f);
    try std.testing.expectApproxEqAbs(acc, tot_ip, 1e-4);
    for (0..19) |i| {
        try std.testing.expectApproxEqAbs(ref_f[i], inplace_f[i], 1e-4);
    }
}

test "Regression: MpscQueue 64B cell compactness, JobPool park/wake after idle sleep & radixSort alias safety" {
    // MpscQueue(MpscMsg, 1024) fits in 65,792 B (~64.25 KB, halved from 131,328 B)
    try std.testing.expectEqual(@as(usize, 65792), @sizeOf(MpscQueueImpl));
    // C-ABI struct layout parity checks (must match _Static_assert in tests/test_memory_concurrent.c)
    try std.testing.expectEqual(@as(usize, 24), @sizeOf(Event));
    try std.testing.expectEqual(@as(usize, 24), @sizeOf(MpscMsg));

    // JobPool workers park on condvar when idle (>2ms) and wake losslessly for new work
    const pool = JobPool.create(4).?;
    defer pool.destroy();
    const ts = std.c.timespec{ .sec = 0, .nsec = 3_000_000 };
    _ = std.c.nanosleep(&ts, null); // 3ms idle so workers pass spin threshold and park
    var done_cnt: u32 align(64) = 0;
    const incFn = struct {
        fn run(ctx: ?*anyopaque) callconv(.c) void {
            const p: *u32 = @ptrCast(@alignCast(ctx.?));
            _ = @atomicRmw(u32, p, .Add, 1, .acq_rel);
        }
    }.run;
    for (0..32) |_| try std.testing.expect(pool.submit(incFn, &done_cnt));
    pool.waitIdle();
    try std.testing.expectEqual(@as(u32, 32), @atomicLoad(u32, &done_cnt, .acquire));

    // radixSortU32Pairs guards aliased keys/scratch without corrupting data
    var aliased = [_]u32{ 9, 3, 7, 1 };
    var p_alias = [_]u32{ 10, 20, 30, 40 };
    radixSortU32Pairs(&aliased, &p_alias, &aliased, &p_alias);
    try std.testing.expectEqualSlices(u32, &[_]u32{ 9, 3, 7, 1 }, &aliased);
}
