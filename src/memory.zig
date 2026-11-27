const std = @import("std");
const builtin = @import("builtin");

const POISON_ON_FREE: bool = builtin.mode == .debug or builtin.mode == .safe;
/// Apple Silicon M-series L2 spatial prefetcher cache-line pair size (128 bytes).
pub const APPLE_CACHELINE: usize = 128;

pub const VERSION_MAJOR: u32 = 6;
pub const VERSION_MINOR: u32 = 0;
pub const VERSION_PATCH: u32 = 0;
pub const VERSION_STRING: [:0]const u8 = "6.0.0";
pub const ABI_VERSION: u32 = 60000;

const SLAB_HEAD_CANARY: u64 = 0x4D46_534C_4142_4844; // "MFSLABHD"
const SLAB_TAIL_CANARY: u64 = 0x4D46_534C_4142_544C; // "MFSLABTL"
const SB_HEAD_CANARY: u64 = 0x4D46_5342_4844_5231; // "MFSBHDR1"
const SB_TAIL_CANARY: u64 = 0x4D46_5342_544C_5231; // "MFSBTLR1"
const FREELIST_XOR_MASK: u32 = 0xDEDE_DEDE;
pub const SLAB_INVALID_INDEX: u32 = std.math.maxInt(u32);
pub const INTERN_INVALID_ID: u32 = std.math.maxInt(u32);
pub const SB_NUM_CLASSES: usize = 6;
pub const SB_SIZE_CLASSES = [SB_NUM_CLASSES]usize{ 32, 64, 128, 256, 512, 1024 };

/// Double-buffered ping-pong Frame Arena with 64-byte Apple Silicon cache-line alignment,
/// nested ScratchGuard mark/rewind, peak watermark telemetry, and full `std.mem.Allocator` support.
pub const FrameArena = extern struct {
    buf: [2]?[*]u8 = .{ null, null },
    capacity_per_frame: usize = 0,
    offset: [2]usize = .{ 0, 0 },
    active_idx: u32 = 0,
    peak_bytes: usize = 0,
    total_swaps: u64 = 0,

    pub fn init(bytes_per_frame: usize) ?FrameArena {
        if (bytes_per_frame == 0 or bytes_per_frame > std.math.maxInt(usize) - APPLE_CACHELINE) return null;
        // Coalesce both ping-pong buffers into a single contiguous page-allocated block
        // (saves a full 16 KB Apple Silicon OS page and 1 mmap/munmap pair on small/medium arenas).
        const stride = std.mem.alignForward(usize, bytes_per_frame, APPLE_CACHELINE);
        const total = std.math.mul(usize, stride, 2) catch return null;
        const mem = std.heap.page_allocator.alloc(u8, total) catch return null;
        return .{
            .buf = .{ mem.ptr, mem.ptr + stride },
            .capacity_per_frame = bytes_per_frame,
            .offset = .{ 0, 0 },
            .active_idx = 0,
            .peak_bytes = 0,
            .total_swaps = 0,
        };
    }

    pub fn deinit(self: *FrameArena) void {
        if (self.buf[0]) |p0| {
            if (self.capacity_per_frame > 0 and self.capacity_per_frame <= std.math.maxInt(usize) - APPLE_CACHELINE) {
                const stride = std.mem.alignForward(usize, self.capacity_per_frame, APPLE_CACHELINE);
                if (self.buf[1]) |p1| {
                    if (@intFromPtr(p1) == @intFromPtr(p0) + stride) {
                        std.heap.page_allocator.free(p0[0 .. stride * 2]);
                        self.* = .{};
                        return;
                    }
                    std.heap.page_allocator.free(p1[0..self.capacity_per_frame]);
                }
            }
            std.heap.page_allocator.free(p0[0..self.capacity_per_frame]);
        } else if (self.buf[1]) |p1| {
            std.heap.page_allocator.free(p1[0..self.capacity_per_frame]);
        }
        self.* = .{};
    }

    /// Swaps ping-pong buffers in O(1) and resets the newly active frame's offset.
    pub fn swapFrames(self: *FrameArena) void {
        self.active_idx = (self.active_idx ^ 1) & 1;
        self.offset[self.active_idx] = 0;
        self.total_swaps += 1;
    }

    pub fn allocRaw(self: *FrameArena, size: usize, align_in: usize) ?[*]u8 {
        const idx = self.active_idx & 1;
        const base = self.buf[idx] orelse return null;
        if (size == 0 or self.offset[idx] > self.capacity_per_frame) return null;
        const al = if (align_in == 0) @as(usize, 8) else align_in;
        if (!std.math.isPowerOfTwo(al)) return null;
        const cur_addr = std.math.add(usize, @intFromPtr(base), self.offset[idx]) catch return null;
        const sum = std.math.add(usize, cur_addr, al - 1) catch return null;
        const aligned_addr = sum & ~(al - 1);
        const rel = aligned_addr - @intFromPtr(base);
        if (rel > self.capacity_per_frame or size > self.capacity_per_frame - rel) return null;
        const new_off = rel + size;
        self.offset[idx] = new_off;
        if (new_off > self.peak_bytes) self.peak_bytes = new_off;
        return base + rel;
    }

    pub fn mark(self: *const FrameArena) usize {
        return self.offset[self.active_idx & 1];
    }

    pub fn rewind(self: *FrameArena, saved_mark: usize) void {
        const idx = self.active_idx & 1;
        if (saved_mark <= self.offset[idx]) {
            self.offset[idx] = saved_mark;
        }
    }

    pub fn used(self: *const FrameArena) usize {
        return self.offset[self.active_idx & 1];
    }

    /// Standard Zig `std.mem.Allocator` interface backed directly by the active frame buffer.
    pub fn allocator(self: *FrameArena) std.mem.Allocator {
        return .{
            .ptr = self,
            .vtable = &vtable,
        };
    }

    const vtable = std.mem.Allocator.VTable{
        .alloc = zigAlloc,
        .resize = zigResize,
        .remap = zigRemap,
        .free = zigFree,
    };

    fn zigAlloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, _: usize) ?[*]u8 {
        const self: *FrameArena = @ptrCast(@alignCast(ctx));
        return self.allocRaw(len, alignment.toByteUnits());
    }

    fn zigResize(_: *anyopaque, memory: []u8, _: std.mem.Alignment, new_len: usize, _: usize) bool {
        return new_len <= memory.len;
    }

    fn zigRemap(_: *anyopaque, _: []u8, _: std.mem.Alignment, _: usize, _: usize) ?[*]u8 {
        return null;
    }

    fn zigFree(_: *anyopaque, _: []u8, _: std.mem.Alignment, _: usize) void {
        // Arena frees in bulk on swapFrames() or rewind()
    }
};

/// Comptime-generic bounded Object Pool with generational handles (prevents use-after-free & ABA bugs).
pub fn FixedPool(comptime T: type, comptime cap: usize) type {
    comptime {
        std.debug.assert(cap > 0 and cap <= 65535);
    }
    return struct {
        const Self = @This();

        pub const Handle = packed struct(u32) {
            index: u16,
            gen: u16,
        };

        const Slot = struct {
            item: T = undefined,
            gen: u16 = 1,
            alive: bool = false,
            next_free: u16 = 0,
        };

        slots: [cap]Slot = undefined,
        free_head: u16 = 0,
        live_count: usize = 0,
        initialized: bool = false,

        pub fn init() Self {
            var self = Self{};
            for (0..cap) |i| {
                self.slots[i] = .{
                    .gen = 1,
                    .alive = false,
                    .next_free = if (i + 1 < cap) @as(u16, @intCast(i + 1)) else 0xFFFF,
                };
            }
            self.free_head = 0;
            self.live_count = 0;
            self.initialized = true;
            return self;
        }

        pub fn acquire(self: *Self, initial: T) ?Handle {
            if (!self.initialized) self.* = init();
            if (self.free_head == 0xFFFF) return null;
            const idx = self.free_head;
            const slot = &self.slots[idx];
            self.free_head = slot.next_free;
            slot.item = initial;
            slot.alive = true;
            self.live_count += 1;
            return .{ .index = idx, .gen = slot.gen };
        }

        pub fn get(self: *Self, h: Handle) ?*T {
            if (!self.initialized or h.index >= cap) return null;
            const slot = &self.slots[h.index];
            if (!slot.alive or slot.gen != h.gen) return null;
            return &slot.item;
        }

        pub fn release(self: *Self, h: Handle) bool {
            if (!self.initialized or h.index >= cap) return false;
            const slot = &self.slots[h.index];
            if (!slot.alive or slot.gen != h.gen) return false;
            slot.alive = false;
            slot.gen +%= 1;
            if (slot.gen == 0) slot.gen = 1;
            slot.next_free = self.free_head;
            self.free_head = h.index;
            self.live_count -= 1;
            return true;
        }
    };
}

/// 64-bit generational slab handle (`index` + non-zero `gen`).
pub const SlabHandle = extern struct {
    index: u32 = SLAB_INVALID_INDEX,
    gen: u32 = 0,

    pub fn isValid(self: SlabHandle) bool {
        return self.index != SLAB_INVALID_INDEX and self.gen != 0;
    }
};

pub const SlabStats = extern struct {
    capacity: u32 = 0,
    live_count: u32 = 0,
    peak_count: u32 = 0,
    block_size: u32 = 0,
    total_allocs: u64 = 0,
    total_frees: u64 = 0,
    rejected_frees: u64 = 0,
    canary_failures: u64 = 0,
};

/// Comptime-generic O(1) cache-line-aligned SlabPool with intrusive freelist,
/// 64-bit generational handles, head/tail guard canaries, poison-on-free (0xDE in Debug/ReleaseSafe),
/// and live/peak telemetry.
pub fn SlabPool(comptime T: type, comptime cap: usize) type {
    comptime {
        std.debug.assert(cap > 0 and cap < SLAB_INVALID_INDEX);
    }
    const payload_size = @max(@sizeOf(T), @sizeOf(u32));
    const payload_align = @max(@alignOf(T), @alignOf(u32));

    return struct {
        const Self = @This();

        const Slot = struct {
            head_canary: u64 align(APPLE_CACHELINE) = SLAB_HEAD_CANARY,
            gen: u32 = 1,
            state: u8 = 0, // 0 = free, 1 = alive
            storage: [payload_size]u8 align(payload_align) = undefined,
            tail_canary: u64 = SLAB_TAIL_CANARY,
        };

        slots: [cap]Slot = undefined,
        free_head: u32 = 0,
        live_count: u32 = 0,
        peak_count: u32 = 0,
        total_allocs: u64 = 0,
        total_frees: u64 = 0,
        rejected_frees: u64 = 0,
        canary_failures: u64 = 0,
        initialized: bool = false,

        pub fn init() Self {
            var self = Self{};
            for (0..cap) |i| {
                self.slots[i] = .{
                    .head_canary = SLAB_HEAD_CANARY,
                    .gen = 1,
                    .state = 0,
                    .tail_canary = SLAB_TAIL_CANARY,
                };
                if (comptime POISON_ON_FREE) {
                    @memset(&self.slots[i].storage, 0xDE);
                }
                const next: u32 = if (i + 1 < cap) @intCast(i + 1) else SLAB_INVALID_INDEX;
                std.mem.writeInt(u32, self.slots[i].storage[0..4], next ^ FREELIST_XOR_MASK, .little);
            }
            self.free_head = 0;
            self.initialized = true;
            return self;
        }

        pub fn alloc(self: *Self, initial: T) ?SlabHandle {
            if (!self.initialized) self.* = init();
            if (self.free_head == SLAB_INVALID_INDEX or self.free_head >= cap) return null;

            const idx = self.free_head;
            const slot = &self.slots[idx];
            if (slot.head_canary != SLAB_HEAD_CANARY or slot.tail_canary != SLAB_TAIL_CANARY) {
                self.canary_failures += 1;
                return null;
            }
            const next = std.mem.readInt(u32, slot.storage[0..4], .little) ^ FREELIST_XOR_MASK;
            self.free_head = next;
            slot.state = 1;
            const ptr: *T = @ptrCast(@alignCast(&slot.storage));
            ptr.* = initial;
            self.live_count += 1;
            if (self.live_count > self.peak_count) self.peak_count = self.live_count;
            self.total_allocs += 1;
            return .{ .index = idx, .gen = slot.gen };
        }

        pub fn get(self: *Self, h: SlabHandle) ?*T {
            if (!self.initialized or h.index >= cap or h.gen == 0) return null;
            const slot = &self.slots[h.index];
            if (slot.head_canary != SLAB_HEAD_CANARY or slot.tail_canary != SLAB_TAIL_CANARY) {
                self.canary_failures += 1;
                return null;
            }
            if (slot.state != 1 or slot.gen != h.gen) return null;
            return @ptrCast(@alignCast(&slot.storage));
        }

        pub fn free(self: *Self, h: SlabHandle) bool {
            if (!self.initialized or h.index >= cap or h.gen == 0) {
                self.rejected_frees += 1;
                return false;
            }
            const slot = &self.slots[h.index];
            if (slot.head_canary != SLAB_HEAD_CANARY or slot.tail_canary != SLAB_TAIL_CANARY) {
                self.canary_failures += 1;
                self.rejected_frees += 1;
                return false;
            }
            if (slot.state != 1 or slot.gen != h.gen) {
                self.rejected_frees += 1;
                return false;
            }
            slot.state = 0;
            slot.gen +%= 1;
            if (slot.gen == 0) slot.gen = 1;
            if (comptime POISON_ON_FREE) {
                @memset(&slot.storage, 0xDE);
            }
            std.mem.writeInt(u32, slot.storage[0..4], self.free_head ^ FREELIST_XOR_MASK, .little);
            self.free_head = h.index;
            self.live_count -= 1;
            self.total_frees += 1;
            return true;
        }

        pub fn verifyIntegrity(self: *const Self) bool {
            if (!self.initialized) return true;
            for (0..cap) |i| {
                if (self.slots[i].head_canary != SLAB_HEAD_CANARY or
                    self.slots[i].tail_canary != SLAB_TAIL_CANARY)
                {
                    return false;
                }
            }
            return true;
        }

        pub fn stats(self: *const Self) SlabStats {
            return .{
                .capacity = @intCast(cap),
                .live_count = self.live_count,
                .peak_count = self.peak_count,
                .block_size = @intCast(@sizeOf(T)),
                .total_allocs = self.total_allocs,
                .total_frees = self.total_frees,
                .rejected_frees = self.rejected_frees,
                .canary_failures = self.canary_failures,
            };
        }
    };
}

/// Runtime-sized fixed-block C-ABI SlabPool with 64-byte cache-line-aligned slots,
/// single-mmap header+buffer coalescing, intrusive freelist, 64-bit generational handles,
/// head/tail canaries, and 0xDE poison-on-free.
pub const CSlabPool = struct {
    const HEADER_BYTES: usize = 16; // head_canary(8) + gen(4) + state(4)
    const TAIL_BYTES: usize = 8; // tail_canary(8)
    const SLOT_ALIGN: usize = 64; // L1D cache-line alignment (16B payload alignment guaranteed)

    slab_buf: []u8,
    backing_bytes: usize,
    slot_stride: usize,
    payload_size: usize,
    user_block_size: u32,
    capacity: u32,
    free_head: u32,
    live_count: u32,
    peak_count: u32,
    total_allocs: u64,
    total_frees: u64,
    rejected_frees: u64,
    canary_failures: u64,

    pub fn create(block_size: usize, capacity: u32) ?*CSlabPool {
        if (block_size == 0 or capacity == 0 or capacity >= SLAB_INVALID_INDEX) return null;
        if (block_size > std.math.maxInt(u32) / 2) return null;

        // Round payload up to multiple of 8 bytes (min 8) so tail_canary is 8-byte aligned
        const aligned_payload = std.mem.alignForward(usize, @max(block_size, 8), 8);
        const raw_slot = std.math.add(usize, HEADER_BYTES + TAIL_BYTES, aligned_payload) catch return null;
        const stride = std.mem.alignForward(usize, raw_slot, SLOT_ALIGN);
        const total_bytes = std.math.mul(usize, stride, capacity) catch return null;

        // Single contiguous page-allocated block for [CSlabPool | slab_buf] (saves 16 KB page)
        const header_off = std.mem.alignForward(usize, @sizeOf(CSlabPool), SLOT_ALIGN);
        const backing_bytes = std.math.add(usize, header_off, total_bytes) catch return null;
        const raw = std.heap.page_allocator.alloc(u8, backing_bytes) catch return null;
        const pool: *CSlabPool = @ptrCast(@alignCast(raw.ptr));
        const buf = raw[header_off .. header_off + total_bytes];

        pool.* = .{
            .slab_buf = buf,
            .backing_bytes = backing_bytes,
            .slot_stride = stride,
            .payload_size = aligned_payload,
            .user_block_size = @intCast(block_size),
            .capacity = capacity,
            .free_head = 0,
            .live_count = 0,
            .peak_count = 0,
            .total_allocs = 0,
            .total_frees = 0,
            .rejected_frees = 0,
            .canary_failures = 0,
        };

        for (0..capacity) |i| {
            const base = pool.slotSlice(i);
            std.mem.writeInt(u64, base[0..8], SLAB_HEAD_CANARY, .little);
            std.mem.writeInt(u32, base[8..12], 1, .little); // gen = 1
            std.mem.writeInt(u32, base[12..16], 0, .little); // state = free
            if (comptime POISON_ON_FREE) {
                @memset(base[HEADER_BYTES .. HEADER_BYTES + aligned_payload], 0xDE);
            }
            const next: u32 = if (i + 1 < capacity) @intCast(i + 1) else SLAB_INVALID_INDEX;
            std.mem.writeInt(u32, base[HEADER_BYTES .. HEADER_BYTES + 4], next ^ FREELIST_XOR_MASK, .little);
            const tail_off = HEADER_BYTES + aligned_payload;
            std.mem.writeInt(u64, base[tail_off..][0..8], SLAB_TAIL_CANARY, .little);
        }

        return pool;
    }

    pub fn destroy(self: *CSlabPool) void {
        const raw: [*]u8 = @ptrCast(self);
        const len = self.backing_bytes;
        std.heap.page_allocator.free(raw[0..len]);
    }

    inline fn slotSlice(self: *const CSlabPool, idx: usize) []u8 {
        const off = idx * self.slot_stride;
        return self.slab_buf[off .. off + self.slot_stride];
    }

    inline fn checkCanaries(self: *const CSlabPool, base: []const u8) bool {
        const head = std.mem.readInt(u64, base[0..8], .little);
        const tail_off = HEADER_BYTES + self.payload_size;
        const tail = std.mem.readInt(u64, base[tail_off..][0..8], .little);
        return head == SLAB_HEAD_CANARY and tail == SLAB_TAIL_CANARY;
    }

    pub fn alloc(self: *CSlabPool, out_ptr: ?*?*anyopaque) SlabHandle {
        if (self.free_head == SLAB_INVALID_INDEX or self.free_head >= self.capacity) {
            if (out_ptr) |op| op.* = null;
            return .{};
        }
        const idx = self.free_head;
        const base = self.slotSlice(idx);
        if (!self.checkCanaries(base)) {
            self.canary_failures += 1;
            if (out_ptr) |op| op.* = null;
            return .{};
        }
        const next = std.mem.readInt(u32, base[HEADER_BYTES .. HEADER_BYTES + 4], .little) ^ FREELIST_XOR_MASK;
        self.free_head = next;
        const gen = std.mem.readInt(u32, base[8..12], .little);
        std.mem.writeInt(u32, base[12..16], 1, .little);
        @memset(base[HEADER_BYTES .. HEADER_BYTES + self.payload_size], 0);

        self.live_count += 1;
        if (self.live_count > self.peak_count) self.peak_count = self.live_count;
        self.total_allocs += 1;

        if (out_ptr) |op| op.* = @ptrCast(base.ptr + HEADER_BYTES);
        return .{ .index = idx, .gen = gen };
    }

    pub fn get(self: *CSlabPool, h: SlabHandle) ?*anyopaque {
        if (h.index >= self.capacity or h.gen == 0) return null;
        const base = self.slotSlice(h.index);
        if (!self.checkCanaries(base)) {
            self.canary_failures += 1;
            return null;
        }
        const gen = std.mem.readInt(u32, base[8..12], .little);
        const state = std.mem.readInt(u32, base[12..16], .little);
        if (state != 1 or gen != h.gen) return null;
        return @ptrCast(base.ptr + HEADER_BYTES);
    }

    pub fn free(self: *CSlabPool, h: SlabHandle) bool {
        if (h.index >= self.capacity or h.gen == 0) {
            self.rejected_frees += 1;
            return false;
        }
        const base = self.slotSlice(h.index);
        if (!self.checkCanaries(base)) {
            self.canary_failures += 1;
            self.rejected_frees += 1;
            return false;
        }
        const gen = std.mem.readInt(u32, base[8..12], .little);
        const state = std.mem.readInt(u32, base[12..16], .little);
        if (state != 1 or gen != h.gen) {
            self.rejected_frees += 1;
            return false;
        }
        var next_gen = gen +% 1;
        if (next_gen == 0) next_gen = 1;
        std.mem.writeInt(u32, base[8..12], next_gen, .little);
        std.mem.writeInt(u32, base[12..16], 0, .little);
        if (comptime POISON_ON_FREE) {
            @memset(base[HEADER_BYTES .. HEADER_BYTES + self.payload_size], 0xDE);
        }
        std.mem.writeInt(u32, base[HEADER_BYTES .. HEADER_BYTES + 4], self.free_head ^ FREELIST_XOR_MASK, .little);
        self.free_head = h.index;
        self.live_count -= 1;
        self.total_frees += 1;
        return true;
    }

    pub fn verifyIntegrity(self: *const CSlabPool) bool {
        for (0..self.capacity) |i| {
            if (!self.checkCanaries(self.slotSlice(i))) return false;
        }
        return true;
    }

    pub fn stats(self: *const CSlabPool) SlabStats {
        return .{
            .capacity = self.capacity,
            .live_count = self.live_count,
            .peak_count = self.peak_count,
            .block_size = self.user_block_size,
            .total_allocs = self.total_allocs,
            .total_frees = self.total_frees,
            .rejected_frees = self.rejected_frees,
            .canary_failures = self.canary_failures,
        };
    }
};

/// Strictly bounded arena + open-addressing 64-bit FNV-1a StringInterner.
/// O(1) deduplication returning stable `u32` IDs with zero heap fragmentation and overflow safety.
pub const StringInterner = struct {
    const Entry = struct {
        offset: u32,
        len: u32,
        hash: u64,
    };

    arena: []u8,
    arena_used: usize,
    entries: []Entry,
    buckets: []u32,
    backing_bytes: usize,
    table_mask: usize,
    max_strings: u32,
    str_count: u32,

    inline fn fnv1a64(bytes: []const u8) u64 {
        var h: u64 = 0xcbf29ce484222325;
        for (bytes) |b| {
            h ^= b;
            h *%= 0x100000001b3;
        }
        return h;
    }

    pub fn create(arena_bytes: usize, max_strings: u32) ?*StringInterner {
        if (arena_bytes == 0 or max_strings == 0 or max_strings >= INTERN_INVALID_ID) return null;
        if (arena_bytes > std.math.maxInt(u32)) return null;

        // Power-of-2 hash table with load factor <= 0.5
        const min_buckets = std.math.mul(usize, max_strings, 2) catch return null;
        const table_cap = std.math.ceilPowerOfTwo(usize, @max(min_buckets, 8)) catch return null;

        // Coalesce [StringInterner | entries | buckets | arena] into ONE contiguous
        // page allocation (saves 3 Apple Silicon 16 KB pages = 48 KB + 3 mmap/munmap calls!).
        const entries_off = std.mem.alignForward(usize, @sizeOf(StringInterner), @alignOf(Entry));
        const entries_bytes = std.math.mul(usize, max_strings, @sizeOf(Entry)) catch return null;
        const after_entries = std.math.add(usize, entries_off, entries_bytes) catch return null;
        const buckets_off = std.mem.alignForward(usize, after_entries, @alignOf(u32));
        const buckets_bytes = std.math.mul(usize, table_cap, @sizeOf(u32)) catch return null;
        const arena_off = std.math.add(usize, buckets_off, buckets_bytes) catch return null;
        const backing_bytes = std.math.add(usize, arena_off, arena_bytes) catch return null;

        const raw = std.heap.page_allocator.alloc(u8, backing_bytes) catch return null;
        const self: *StringInterner = @ptrCast(@alignCast(raw.ptr));
        const entries: []Entry = @as([*]Entry, @ptrCast(@alignCast(raw.ptr + entries_off)))[0..max_strings];
        const buckets: []u32 = @as([*]u32, @ptrCast(@alignCast(raw.ptr + buckets_off)))[0..table_cap];
        const arena: []u8 = raw[arena_off .. arena_off + arena_bytes];
        @memset(buckets, INTERN_INVALID_ID);

        self.* = .{
            .arena = arena,
            .arena_used = 0,
            .entries = entries,
            .buckets = buckets,
            .backing_bytes = backing_bytes,
            .table_mask = table_cap - 1,
            .max_strings = max_strings,
            .str_count = 0,
        };
        return self;
    }

    pub fn destroy(self: *StringInterner) void {
        const raw: [*]u8 = @ptrCast(self);
        const len = self.backing_bytes;
        std.heap.page_allocator.free(raw[0..len]);
    }

    pub fn intern(self: *StringInterner, s: []const u8) u32 {
        const hash = fnv1a64(s);
        var slot: usize = @intCast(hash & self.table_mask);
        var probes: usize = 0;

        while (probes <= self.table_mask) : (probes += 1) {
            const existing_id = self.buckets[slot];
            if (existing_id == INTERN_INVALID_ID) {
                if (self.str_count >= self.max_strings) return INTERN_INVALID_ID;
                const need = std.math.add(usize, s.len, 1) catch return INTERN_INVALID_ID;
                if (need > self.arena.len - self.arena_used) return INTERN_INVALID_ID;

                const off: u32 = @intCast(self.arena_used);
                if (s.len > 0) @memcpy(self.arena[self.arena_used .. self.arena_used + s.len], s);
                self.arena[self.arena_used + s.len] = 0;
                self.arena_used += need;

                const new_id = self.str_count;
                self.entries[new_id] = .{
                    .offset = off,
                    .len = @intCast(s.len),
                    .hash = hash,
                };
                self.buckets[slot] = new_id;
                self.str_count += 1;
                return new_id;
            }
            const e = self.entries[existing_id];
            if (e.hash == hash and e.len == s.len) {
                const stored = self.arena[e.offset .. e.offset + e.len];
                if (std.mem.eql(u8, stored, s)) return existing_id;
            }
            slot = (slot + 1) & self.table_mask;
        }
        return INTERN_INVALID_ID;
    }

    pub fn get(self: *const StringInterner, id: u32) ?[:0]const u8 {
        if (id >= self.str_count) return null;
        const e = self.entries[id];
        return self.arena[e.offset .. e.offset + e.len :0];
    }

    pub fn count(self: *const StringInterner) u32 {
        return self.str_count;
    }

    pub fn reset(self: *StringInterner) void {
        self.arena_used = 0;
        self.str_count = 0;
        @memset(self.buckets, INTERN_INVALID_ID);
    }
};

pub const SmallBlockStats = extern struct {
    blocks_per_class: u32 = 0,
    total_capacity_blocks: u32 = 0,
    live_blocks: u32 = 0,
    peak_blocks: u32 = 0,
    live_bytes: usize = 0,
    peak_bytes: usize = 0,
    live_class_bytes: usize = 0,
    total_allocs: u64 = 0,
    total_frees: u64 = 0,
    rejected_frees: u64 = 0,
    canary_failures: u64 = 0,
    class_live: [SB_NUM_CLASSES]u32 = @splat(0),
};

/// Segregated Size-Class Fixed-Arena Allocator (`MfSmallBlockPool`):
/// - 6 size classes: 32, 64, 128, 256, 512, 1024 bytes.
/// - Zero system `malloc` (single contiguous page-aligned fixed arena).
/// - O(1) intrusive freelist per class, 128-byte Apple Silicon cache-line slot isolation.
/// - Head/tail guard canaries + 0xDE poison-on-free in Debug/ReleaseSafe.
/// - Exact live-block & requested-byte leak telemetry.
pub const SmallBlockPool = struct {
    const HEADER_BYTES: usize = 16; // head_canary(8) + class_idx(2) + req_size(2) + state(4)
    const TAIL_BYTES: usize = 8; // tail_canary(8)
    const CLASS_STRIDES: [SB_NUM_CLASSES]usize = blk: {
        var arr: [SB_NUM_CLASSES]usize = undefined;
        for (0..SB_NUM_CLASSES) |c| {
            arr[c] = std.mem.alignForward(usize, HEADER_BYTES + SB_SIZE_CLASSES[c] + TAIL_BYTES, APPLE_CACHELINE);
        }
        break :blk arr;
    };

    arena: []u8,
    backing_bytes: usize,
    blocks_per_class: u32,
    class_strides: [SB_NUM_CLASSES]usize,
    class_offsets: [SB_NUM_CLASSES]usize,
    class_ends: [SB_NUM_CLASSES]usize,
    free_head: [SB_NUM_CLASSES]u32 align(APPLE_CACHELINE),
    class_live: [SB_NUM_CLASSES]u32,
    live_blocks: u32,
    peak_blocks: u32,
    live_bytes: usize,
    peak_bytes: usize,
    live_class_bytes: usize,
    total_allocs: u64,
    total_frees: u64,
    rejected_frees: u64,
    canary_failures: u64,

    pub inline fn classIndexForSize(size: usize) ?usize {
        if (size == 0 or size > SB_SIZE_CLASSES[SB_NUM_CLASSES - 1]) return null;
        if (size <= SB_SIZE_CLASSES[0]) return 0;
        const bits: usize = @bitSizeOf(usize) - @clz(size - 1);
        return bits - 5; // 33..64 -> 1, 65..128 -> 2, 129..256 -> 3, 257..512 -> 4, 513..1024 -> 5
    }

    pub fn create(blocks_per_class: u32) ?*SmallBlockPool {
        if (blocks_per_class == 0 or blocks_per_class > std.math.maxInt(u32) / SB_NUM_CLASSES) return null;

        var strides: [SB_NUM_CLASSES]usize = CLASS_STRIDES;
        var offsets: [SB_NUM_CLASSES]usize = undefined;
        var ends: [SB_NUM_CLASSES]usize = undefined;
        var total_bytes: usize = 0;

        inline for (0..SB_NUM_CLASSES) |c| {
            const stride = CLASS_STRIDES[c];
            strides[c] = stride;
            offsets[c] = total_bytes;
            const region = std.math.mul(usize, stride, blocks_per_class) catch return null;
            total_bytes = std.math.add(usize, total_bytes, region) catch return null;
            ends[c] = total_bytes;
        }

        // Single contiguous page-allocated block for [SmallBlockPool | arena] (saves 16 KB page)
        const header_off = std.mem.alignForward(usize, @sizeOf(SmallBlockPool), APPLE_CACHELINE);
        const backing_bytes = std.math.add(usize, header_off, total_bytes) catch return null;
        const raw = std.heap.page_allocator.alloc(u8, backing_bytes) catch return null;
        const pool: *SmallBlockPool = @ptrCast(@alignCast(raw.ptr));
        const arena = raw[header_off .. header_off + total_bytes];

        pool.* = .{
            .arena = arena,
            .backing_bytes = backing_bytes,
            .blocks_per_class = blocks_per_class,
            .class_strides = strides,
            .class_offsets = offsets,
            .class_ends = ends,
            .free_head = @splat(0),
            .class_live = @splat(0),
            .live_blocks = 0,
            .peak_blocks = 0,
            .live_bytes = 0,
            .peak_bytes = 0,
            .live_class_bytes = 0,
            .total_allocs = 0,
            .total_frees = 0,
            .rejected_frees = 0,
            .canary_failures = 0,
        };

        inline for (0..SB_NUM_CLASSES) |c| {
            const payload_sz = SB_SIZE_CLASSES[c];
            for (0..blocks_per_class) |i| {
                const base = pool.slotSlice(c, i);
                std.mem.writeInt(u64, base[0..8], SB_HEAD_CANARY, .little);
                std.mem.writeInt(u16, base[8..10], @intCast(c), .little);
                std.mem.writeInt(u16, base[10..12], 0, .little); // req_size = 0
                std.mem.writeInt(u32, base[12..16], 0, .little); // state = free
                if (comptime POISON_ON_FREE) {
                    @memset(base[HEADER_BYTES .. HEADER_BYTES + payload_sz], 0xDE);
                }
                const next: u32 = if (i + 1 < blocks_per_class) @intCast(i + 1) else SLAB_INVALID_INDEX;
                std.mem.writeInt(u32, base[HEADER_BYTES .. HEADER_BYTES + 4], next ^ FREELIST_XOR_MASK, .little);
                const tail_off = HEADER_BYTES + payload_sz;
                std.mem.writeInt(u64, base[tail_off..][0..8], SB_TAIL_CANARY, .little);
            }
        }

        return pool;
    }

    pub fn destroy(self: *SmallBlockPool) void {
        const raw: [*]u8 = @ptrCast(self);
        const len = self.backing_bytes;
        std.heap.page_allocator.free(raw[0..len]);
    }

    inline fn slotSlice(self: *const SmallBlockPool, class_idx: usize, slot_idx: usize) []u8 {
        const off = self.class_offsets[class_idx] + slot_idx * self.class_strides[class_idx];
        return self.arena[off .. off + self.class_strides[class_idx]];
    }

    inline fn checkCanaries(class_idx: usize, base: []const u8) bool {
        const head = std.mem.readInt(u64, base[0..8], .little);
        const tail_off = HEADER_BYTES + SB_SIZE_CLASSES[class_idx];
        const tail = std.mem.readInt(u64, base[tail_off..][0..8], .little);
        return head == SB_HEAD_CANARY and tail == SB_TAIL_CANARY;
    }

    pub fn alloc(self: *SmallBlockPool, size: usize) ?*anyopaque {
        const c = classIndexForSize(size) orelse return null;
        const idx = self.free_head[c];
        if (idx == SLAB_INVALID_INDEX or idx >= self.blocks_per_class) return null;

        const base = self.slotSlice(c, idx);
        if (!checkCanaries(c, base)) {
            self.canary_failures += 1;
            return null;
        }
        const stored_class = std.mem.readInt(u16, base[8..10], .little);
        if (stored_class != c) {
            self.canary_failures += 1;
            return null;
        }

        const next = std.mem.readInt(u32, base[HEADER_BYTES .. HEADER_BYTES + 4], .little) ^ FREELIST_XOR_MASK;
        self.free_head[c] = next;
        std.mem.writeInt(u16, base[10..12], @intCast(size), .little);
        std.mem.writeInt(u32, base[12..16], 1, .little);

        const payload_sz = SB_SIZE_CLASSES[c];
        @memset(base[HEADER_BYTES .. HEADER_BYTES + payload_sz], 0);

        self.class_live[c] += 1;
        self.live_blocks += 1;
        if (self.live_blocks > self.peak_blocks) self.peak_blocks = self.live_blocks;
        self.live_bytes += size;
        if (self.live_bytes > self.peak_bytes) self.peak_bytes = self.live_bytes;
        self.live_class_bytes += payload_sz;
        self.total_allocs += 1;

        return @ptrCast(base.ptr + HEADER_BYTES);
    }

    fn freeInClass(self: *SmallBlockPool, comptime c: usize, in_class: usize) bool {
        if (in_class < HEADER_BYTES) {
            self.rejected_frees += 1;
            return false;
        }
        const slot_offset = in_class - HEADER_BYTES;
        const stride = CLASS_STRIDES[c];
        // Comptime constant stride eliminates runtime udiv on ARM64!
        if (slot_offset % stride != 0) {
            self.rejected_frees += 1;
            return false;
        }
        const slot_idx = slot_offset / stride;
        if (slot_idx >= self.blocks_per_class) {
            self.rejected_frees += 1;
            return false;
        }

        const base = self.slotSlice(c, slot_idx);
        if (!checkCanaries(c, base)) {
            self.canary_failures += 1;
            self.rejected_frees += 1;
            return false;
        }

        const stored_class = std.mem.readInt(u16, base[8..10], .little);
        const req_size = std.mem.readInt(u16, base[10..12], .little);
        const state = std.mem.readInt(u32, base[12..16], .little);
        const payload_sz = SB_SIZE_CLASSES[c];
        if (stored_class != c or state != 1 or req_size == 0 or req_size > payload_sz or
            req_size > self.live_bytes or self.class_live[c] == 0 or self.live_blocks == 0 or
            self.live_class_bytes < payload_sz)
        {
            self.rejected_frees += 1;
            return false;
        }

        std.mem.writeInt(u16, base[10..12], 0, .little);
        std.mem.writeInt(u32, base[12..16], 0, .little);
        if (comptime POISON_ON_FREE) {
            @memset(base[HEADER_BYTES .. HEADER_BYTES + payload_sz], 0xDE);
        }
        std.mem.writeInt(u32, base[HEADER_BYTES .. HEADER_BYTES + 4], self.free_head[c] ^ FREELIST_XOR_MASK, .little);
        self.free_head[c] = @intCast(slot_idx);

        self.class_live[c] -= 1;
        self.live_blocks -= 1;
        self.live_bytes -= req_size;
        self.live_class_bytes -= payload_sz;
        self.total_frees += 1;
        return true;
    }

    pub fn free(self: *SmallBlockPool, ptr_opt: ?*anyopaque) bool {
        const ptr = ptr_opt orelse {
            self.rejected_frees += 1;
            return false;
        };
        const addr = @intFromPtr(ptr);
        const base_addr = @intFromPtr(self.arena.ptr);
        if (addr < base_addr or addr >= base_addr + self.arena.len) {
            self.rejected_frees += 1;
            return false;
        }

        const rel = addr - base_addr;
        inline for (0..SB_NUM_CLASSES) |c| {
            if (rel >= self.class_offsets[c] and rel < self.class_ends[c]) {
                return self.freeInClass(c, rel - self.class_offsets[c]);
            }
        }
        self.rejected_frees += 1;
        return false;
    }

    pub fn verifyIntegrity(self: *const SmallBlockPool) bool {
        inline for (0..SB_NUM_CLASSES) |c| {
            for (0..self.blocks_per_class) |i| {
                const base = self.slotSlice(c, i);
                if (!checkCanaries(c, base)) return false;
                if (std.mem.readInt(u16, base[8..10], .little) != c) return false;
            }
        }
        return true;
    }

    pub fn stats(self: *const SmallBlockPool) SmallBlockStats {
        return .{
            .blocks_per_class = self.blocks_per_class,
            .total_capacity_blocks = self.blocks_per_class * @as(u32, SB_NUM_CLASSES),
            .live_blocks = self.live_blocks,
            .peak_blocks = self.peak_blocks,
            .live_bytes = self.live_bytes,
            .peak_bytes = self.peak_bytes,
            .live_class_bytes = self.live_class_bytes,
            .total_allocs = self.total_allocs,
            .total_frees = self.total_frees,
            .rejected_frees = self.rejected_frees,
            .canary_failures = self.canary_failures,
            .class_live = self.class_live,
        };
    }
};

// =========================================================================
// C-ABI Exports (mf_memory.h)
// =========================================================================
export fn mf_frame_arena_init(fa: ?*FrameArena, bytes_per_frame: usize) bool {
    const p = fa orelse return false;
    if (FrameArena.init(bytes_per_frame)) |init_fa| {
        p.* = init_fa;
        return true;
    }
    p.* = .{};
    return false;
}

export fn mf_frame_arena_destroy(fa: ?*FrameArena) void {
    if (fa) |p| p.deinit();
}

export fn mf_frame_arena_swap(fa: ?*FrameArena) void {
    if (fa) |p| p.swapFrames();
}

export fn mf_frame_arena_alloc(fa: ?*FrameArena, size: usize, align_in: usize) ?*anyopaque {
    const ptr = (fa orelse return null).allocRaw(size, align_in) orelse return null;
    return @ptrCast(ptr);
}

export fn mf_frame_arena_mark(fa: ?*const FrameArena) usize {
    return if (fa) |p| p.mark() else 0;
}

export fn mf_frame_arena_rewind(fa: ?*FrameArena, saved: usize) void {
    if (fa) |p| p.rewind(saved);
}

export fn mf_frame_arena_used(fa: ?*const FrameArena) usize {
    return if (fa) |p| p.used() else 0;
}

export fn mf_frame_arena_peak(fa: ?*const FrameArena) usize {
    return if (fa) |p| p.peak_bytes else 0;
}

export fn mf_slab_pool_create(block_size: usize, capacity: u32) ?*CSlabPool {
    return CSlabPool.create(block_size, capacity);
}

export fn mf_slab_pool_destroy(pool: ?*CSlabPool) void {
    if (pool) |p| p.destroy();
}

export fn mf_slab_pool_alloc(pool: ?*CSlabPool, out_ptr: ?*?*anyopaque) SlabHandle {
    const p = pool orelse {
        if (out_ptr) |op| op.* = null;
        return .{};
    };
    return p.alloc(out_ptr);
}

export fn mf_slab_pool_get(pool: ?*CSlabPool, handle: SlabHandle) ?*anyopaque {
    const p = pool orelse return null;
    return p.get(handle);
}

export fn mf_slab_pool_free(pool: ?*CSlabPool, handle: SlabHandle) bool {
    const p = pool orelse return false;
    return p.free(handle);
}

export fn mf_slab_pool_verify(pool: ?*const CSlabPool) bool {
    const p = pool orelse return false;
    return p.verifyIntegrity();
}

export fn mf_slab_pool_stats(pool: ?*const CSlabPool) SlabStats {
    const p = pool orelse return .{};
    return p.stats();
}

export fn mf_intern_create(arena_bytes: usize, max_strings: u32) ?*StringInterner {
    return StringInterner.create(arena_bytes, max_strings);
}

export fn mf_intern_destroy(si: ?*StringInterner) void {
    if (si) |p| p.destroy();
}

export fn mf_intern_str(si: ?*StringInterner, str: ?[*]const u8, len: usize) u32 {
    const p = si orelse return INTERN_INVALID_ID;
    if (len == 0) return p.intern("");
    const ptr = str orelse return INTERN_INVALID_ID;
    return p.intern(ptr[0..len]);
}

export fn mf_intern_get(si: ?*const StringInterner, id: u32, out_len: ?*usize) ?[*:0]const u8 {
    const p = si orelse {
        if (out_len) |ol| ol.* = 0;
        return null;
    };
    const slice = p.get(id) orelse {
        if (out_len) |ol| ol.* = 0;
        return null;
    };
    if (out_len) |ol| ol.* = slice.len;
    return slice.ptr;
}

export fn mf_intern_count(si: ?*const StringInterner) u32 {
    return if (si) |p| p.count() else 0;
}

export fn mf_intern_reset(si: ?*StringInterner) void {
    if (si) |p| p.reset();
}

export fn mf_sballoc_create(blocks_per_class: u32) ?*SmallBlockPool {
    return SmallBlockPool.create(blocks_per_class);
}

export fn mf_sballoc_destroy(pool: ?*SmallBlockPool) void {
    if (pool) |p| p.destroy();
}

export fn mf_sballoc_alloc(pool: ?*SmallBlockPool, size: usize) ?*anyopaque {
    const p = pool orelse return null;
    return p.alloc(size);
}

export fn mf_sballoc_free(pool: ?*SmallBlockPool, ptr: ?*anyopaque) bool {
    const p = pool orelse return false;
    return p.free(ptr);
}

export fn mf_sballoc_verify(pool: ?*const SmallBlockPool) bool {
    const p = pool orelse return false;
    return p.verifyIntegrity();
}

export fn mf_sballoc_stats(pool: ?*const SmallBlockPool) SmallBlockStats {
    const p = pool orelse return .{};
    return p.stats();
}

// Version & ABI contract exports (include/mf_version.h)
export fn mf_version_string() [*:0]const u8 {
    return VERSION_STRING.ptr;
}

export fn mf_abi_version() u32 {
    return ABI_VERSION;
}

// =========================================================================
// Zig Native Tests
// =========================================================================
test "FrameArena double-buffered ping-pong, std.mem.Allocator & ScratchGuard rewind" {
    var fa = FrameArena.init(4096).?;
    defer fa.deinit();

    const alloc = fa.allocator();
    const s1 = try alloc.alloc(f32, 64);
    @memset(s1, 3.14);
    try std.testing.expect(fa.used() >= 256);

    const saved = fa.mark();
    const tmp = try alloc.alloc(u8, 512);
    tmp[0] = 42;
    try std.testing.expect(fa.used() >= saved + 512);
    fa.rewind(saved);
    try std.testing.expectEqual(saved, fa.used());

    // Ping-pong swap keeps Frame 0 memory untouched while Frame 1 starts at offset 0
    fa.swapFrames();
    try std.testing.expectEqual(@as(usize, 0), fa.used());
    try std.testing.expectApproxEqAbs(@as(f32, 3.14), s1[0], 1e-5);
    try std.testing.expect(fa.peak_bytes >= 256 + 512);
}

test "FixedPool generational handles prevent stale use-after-free" {
    const Widget = struct { id: u32, alpha: f32 };
    var pool = FixedPool(Widget, 4).init();

    const h1 = pool.acquire(.{ .id = 10, .alpha = 1.0 }).?;
    const h2 = pool.acquire(.{ .id = 20, .alpha = 0.5 }).?;
    try std.testing.expectEqual(@as(usize, 2), pool.live_count);
    try std.testing.expectEqual(@as(u32, 10), pool.get(h1).?.id);

    try std.testing.expect(pool.release(h1));
    try std.testing.expect(pool.get(h1) == null);

    // Re-acquiring reuses slot 0 with incremented generation -> old handle h1 remains invalid!
    const h3 = pool.acquire(.{ .id = 30, .alpha = 0.8 }).?;
    try std.testing.expectEqual(h1.index, h3.index);
    try std.testing.expect(h1.gen != h3.gen);
    try std.testing.expect(pool.get(h1) == null);
    try std.testing.expectEqual(@as(u32, 30), pool.get(h3).?.id);
    _ = pool.release(h2);
    _ = pool.release(h3);
    try std.testing.expectEqual(@as(usize, 0), pool.live_count);
}

test "Regression: FrameArena non-pow2 alignment & FixedPool uninitialized get/release safety" {
    var fa = FrameArena.init(256).?;
    defer fa.deinit();
    try std.testing.expect(fa.allocRaw(16, 3) == null);
    try std.testing.expect(fa.allocRaw(16, 6) == null);
    try std.testing.expect(fa.allocRaw(16, @as(usize, 1) << 63) == null);

    // Default-constructed FixedPool before first acquire() must safely return null/false
    var uninit_pool = FixedPool(u32, 8){};
    const fake_handle = FixedPool(u32, 8).Handle{ .index = 0, .gen = 1 };
    try std.testing.expect(uninit_pool.get(fake_handle) == null);
    try std.testing.expect(!uninit_pool.release(fake_handle));
}

test "SlabPool O(1) alloc/free, generational UAF rejection, canary detection & poison-on-free" {
    const Item = struct { a: u64, b: u64 };
    var pool = SlabPool(Item, 4).init();

    const h0 = pool.alloc(.{ .a = 1, .b = 2 }).?;
    const h1 = pool.alloc(.{ .a = 3, .b = 4 }).?;
    const h2 = pool.alloc(.{ .a = 5, .b = 6 }).?;
    const h3 = pool.alloc(.{ .a = 7, .b = 8 }).?;
    try std.testing.expect(pool.alloc(.{ .a = 9, .b = 10 }) == null); // Full pool
    try std.testing.expectEqual(@as(u32, 4), pool.stats().peak_count);

    try std.testing.expect(pool.free(h1));
    // Double-free rejected
    try std.testing.expect(!pool.free(h1));
    try std.testing.expect(pool.get(h1) == null);

    // Poison verification in Debug/ReleaseSafe
    if (comptime POISON_ON_FREE) {
        for (pool.slots[h1.index].storage[4..]) |byte| {
            try std.testing.expectEqual(@as(u8, 0xDE), byte);
        }
    }

    // Reallocating reuses slot with bumped generation; stale handle h1 still rejected
    const h1_new = pool.alloc(.{ .a = 99, .b = 100 }).?;
    try std.testing.expectEqual(h1.index, h1_new.index);
    try std.testing.expect(h1.gen != h1_new.gen);
    try std.testing.expect(pool.get(h1) == null);
    try std.testing.expect(!pool.free(h1));
    try std.testing.expectEqual(@as(u64, 99), pool.get(h1_new).?.a);

    // Canary corruption detection
    try std.testing.expect(pool.verifyIntegrity());
    pool.slots[h0.index].tail_canary ^= 0xFF;
    try std.testing.expect(!pool.verifyIntegrity());
    try std.testing.expect(pool.get(h0) == null);
    try std.testing.expect(!pool.free(h0));
    try std.testing.expect(pool.stats().canary_failures >= 2);
    pool.slots[h0.index].tail_canary = SLAB_TAIL_CANARY;

    try std.testing.expect(pool.free(h0));
    try std.testing.expect(pool.free(h2));
    try std.testing.expect(pool.free(h3));
    try std.testing.expect(pool.free(h1_new));
    try std.testing.expectEqual(@as(u32, 0), pool.stats().live_count);
}

test "CSlabPool C-ABI fixed-block alignment, telemetry, and canary safety" {
    const pool = CSlabPool.create(24, 8).?;
    defer pool.destroy();

    var ptr0: ?*anyopaque = null;
    const h0 = pool.alloc(&ptr0);
    try std.testing.expect(h0.isValid() and ptr0 != null);
    try std.testing.expectEqual(@as(usize, 0), @intFromPtr(ptr0.?) % 16);
    try std.testing.expectEqual(ptr0, pool.get(h0));
    try std.testing.expect(pool.verifyIntegrity());
    try std.testing.expect(pool.free(h0));
    try std.testing.expect(!pool.free(h0)); // Double-free rejected
    try std.testing.expectEqual(@as(u64, 1), pool.stats().rejected_frees);
}

test "StringInterner O(1) dedup, stable IDs, bounded overflow safety, and reset" {
    const si = StringInterner.create(64, 4).?;
    defer si.destroy();

    const id_a = si.intern("metal");
    const id_b = si.intern("forge");
    const id_a2 = si.intern("metal");
    const id_empty = si.intern("");
    try std.testing.expectEqual(id_a, id_a2);
    try std.testing.expect(id_a != id_b);
    try std.testing.expectEqual(@as(u32, 3), si.count());
    try std.testing.expectEqualStrings("metal", si.get(id_a).?);
    try std.testing.expectEqualStrings("forge", si.get(id_b).?);
    try std.testing.expectEqualStrings("", si.get(id_empty).?);
    try std.testing.expect(si.get(99) == null);

    // Arena overflow rejected safely (64 bytes total; "metal\0"(6)+"forge\0"(6)+"\0"(1)=13 used, 51 left)
    const huge = "012345678901234567890123456789012345678901234567890123456789"; // 60 bytes
    try std.testing.expectEqual(INTERN_INVALID_ID, si.intern(huge));

    // Max strings overflow rejected safely
    const id_c = si.intern("zig");
    try std.testing.expect(id_c != INTERN_INVALID_ID);
    try std.testing.expectEqual(INTERN_INVALID_ID, si.intern("overflow"));
    // Existing strings still resolve even when full
    try std.testing.expectEqual(id_b, si.intern("forge"));

    si.reset();
    try std.testing.expectEqual(@as(u32, 0), si.count());
    try std.testing.expect(si.get(0) == null);
    const id_after = si.intern("fresh");
    try std.testing.expectEqual(@as(u32, 0), id_after);
    try std.testing.expectEqualStrings("fresh", si.get(id_after).?);
}

test "SmallBlockPool segregated 6-class O(1) alloc/free, canary detection, poison & leak telemetry" {
    const pool = SmallBlockPool.create(4).?;
    defer pool.destroy();

    // Size-class routing across all 6 classes (32, 64, 128, 256, 512, 1024)
    try std.testing.expect(SmallBlockPool.classIndexForSize(0) == null);
    try std.testing.expectEqual(@as(usize, 0), SmallBlockPool.classIndexForSize(1).?);
    try std.testing.expectEqual(@as(usize, 0), SmallBlockPool.classIndexForSize(32).?);
    try std.testing.expectEqual(@as(usize, 1), SmallBlockPool.classIndexForSize(33).?);
    try std.testing.expectEqual(@as(usize, 1), SmallBlockPool.classIndexForSize(64).?);
    try std.testing.expectEqual(@as(usize, 2), SmallBlockPool.classIndexForSize(128).?);
    try std.testing.expectEqual(@as(usize, 3), SmallBlockPool.classIndexForSize(256).?);
    try std.testing.expectEqual(@as(usize, 4), SmallBlockPool.classIndexForSize(512).?);
    try std.testing.expectEqual(@as(usize, 5), SmallBlockPool.classIndexForSize(1024).?);
    try std.testing.expect(SmallBlockPool.classIndexForSize(1025) == null);

    const sizes = [_]usize{ 17, 48, 100, 200, 400, 900 };
    var ptrs: [6]*anyopaque = undefined;
    for (sizes, 0..) |sz, c| {
        const p = pool.alloc(sz).?;
        try std.testing.expectEqual(@as(usize, 0), @intFromPtr(p) % 16);
        const bytes: [*]u8 = @ptrCast(p);
        @memset(bytes[0..sz], @intCast(c + 1));
        ptrs[c] = p;
    }
    try std.testing.expect(pool.alloc(0) == null);
    try std.testing.expect(pool.alloc(2048) == null);

    const st1 = pool.stats();
    try std.testing.expectEqual(@as(u32, 6), st1.live_blocks);
    try std.testing.expectEqual(@as(usize, 17 + 48 + 100 + 200 + 400 + 900), st1.live_bytes);
    try std.testing.expectEqual(@as(usize, 32 + 64 + 128 + 256 + 512 + 1024), st1.live_class_bytes);
    try std.testing.expect(pool.verifyIntegrity());

    // Exhaust class 0 (already 1 live -> 3 more fit, 5th returns null)
    const e1 = pool.alloc(24).?;
    const e2 = pool.alloc(24).?;
    const e3 = pool.alloc(24).?;
    try std.testing.expect(pool.alloc(24) == null);
    try std.testing.expect(pool.free(e1));
    try std.testing.expect(!pool.free(e1)); // Double-free rejected
    try std.testing.expect(!pool.free(null)); // NULL rejected
    // Interior pointer rejected
    const interior: *anyopaque = @ptrFromInt(@intFromPtr(ptrs[2]) + 7);
    try std.testing.expect(!pool.free(interior));

    // Poison-on-free verification in Debug/ReleaseSafe
    if (comptime POISON_ON_FREE) {
        const pbytes: [*]const u8 = @ptrCast(e1);
        for (pbytes[4..32]) |b| {
            try std.testing.expectEqual(@as(u8, 0xDE), b);
        }
    }

    // Canary corruption detection
    const p0_bytes: [*]u8 = @ptrCast(ptrs[0]);
    const tail_ptr: *u8 = &p0_bytes[32];
    const saved_tail = tail_ptr.*;
    tail_ptr.* ^= 0xFF;
    try std.testing.expect(!pool.verifyIntegrity());
    try std.testing.expect(!pool.free(ptrs[0]));
    try std.testing.expect(pool.stats().canary_failures >= 1);
    tail_ptr.* = saved_tail;
    try std.testing.expect(pool.verifyIntegrity());

    try std.testing.expect(pool.free(e2));
    try std.testing.expect(pool.free(e3));
    for (ptrs) |p| try std.testing.expect(pool.free(p));

    const st_end = pool.stats();
    try std.testing.expectEqual(@as(u32, 0), st_end.live_blocks);
    try std.testing.expectEqual(@as(usize, 0), st_end.live_bytes);
    try std.testing.expectEqual(@as(usize, 0), st_end.live_class_bytes);
    try std.testing.expectEqual(@as(u32, 60000), mf_abi_version());
    try std.testing.expectEqualStrings("6.0.0", std.mem.span(mf_version_string()));
}

test "Regression: VERSION_MAJOR==6, coalesced memory layouts, CSlabPool 64B stride & SmallBlockPool overflow guard" {
    try std.testing.expectEqual(@as(u32, 6), VERSION_MAJOR);

    // FrameArena coalesced backing buffer: buf[1] immediately follows buf[0]
    var fa = FrameArena.init(1024).?;
    defer fa.deinit();
    try std.testing.expectEqual(@intFromPtr(fa.buf[0].?) + fa.capacity_per_frame, @intFromPtr(fa.buf[1].?));
    try std.testing.expect(fa.allocRaw(std.math.maxInt(usize), 16) == null);

    // CSlabPool 64B slot alignment halves RAM for <=32B blocks while preserving 16B payload alignment
    const slab = CSlabPool.create(32, 16).?;
    defer slab.destroy();
    try std.testing.expectEqual(@as(usize, 64), slab.slot_stride);
    var p: ?*anyopaque = null;
    const h = slab.alloc(&p);
    try std.testing.expect(h.isValid() and p != null and (@intFromPtr(p.?) % 16) == 0);
    try std.testing.expect(slab.free(h));

    // SmallBlockPool rejects blocks_per_class overflow without wrapping
    try std.testing.expect(SmallBlockPool.create(std.math.maxInt(u32)) == null);

    // C-ABI struct layout parity checks (must match _Static_assert in tests/test_memory_concurrent.c)
    try std.testing.expectEqual(@as(usize, 64), @sizeOf(FrameArena));
    try std.testing.expectEqual(@as(usize, 8), @sizeOf(SlabHandle));
    try std.testing.expectEqual(@as(usize, 48), @sizeOf(SlabStats));
    try std.testing.expectEqual(@as(usize, 96), @sizeOf(SmallBlockStats));
}
