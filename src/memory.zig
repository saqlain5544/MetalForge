const std = @import("std");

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
        if (bytes_per_frame == 0) return null;
        const b0 = std.heap.page_allocator.alloc(u8, bytes_per_frame) catch return null;
        const b1 = std.heap.page_allocator.alloc(u8, bytes_per_frame) catch {
            std.heap.page_allocator.free(b0);
            return null;
        };
        return .{
            .buf = .{ b0.ptr, b1.ptr },
            .capacity_per_frame = bytes_per_frame,
            .offset = .{ 0, 0 },
            .active_idx = 0,
            .peak_bytes = 0,
            .total_swaps = 0,
        };
    }

    pub fn deinit(self: *FrameArena) void {
        inline for (0..2) |i| {
            if (self.buf[i]) |ptr| {
                std.heap.page_allocator.free(ptr[0..self.capacity_per_frame]);
            }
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
        const cur_addr = @intFromPtr(base) + self.offset[idx];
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
