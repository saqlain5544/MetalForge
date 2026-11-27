const std = @import("std");
const math = std.math;

// =========================================================================
// 1. Zero-Allocation Reactive Signal Graph (SignalStore)
// =========================================================================

pub const SIGNAL_MAX: usize = 256;
pub const SIGNAL_MAX_OBSERVERS: usize = 64;
pub const SIGNAL_BYTES_CAP: usize = 64;
pub const BITSET_WORDS: usize = 4; // 4 * 64 = 256 bits
pub const OBSERVER_INVALID: u32 = math.maxInt(u32);

pub const SignalId = extern struct {
    index: u16 = 0xFFFF,
    gen: u16 = 0,

    pub const INVALID: SignalId = .{ .index = 0xFFFF, .gen = 0 };

    pub fn isValid(self: SignalId) bool {
        return self.index < SIGNAL_MAX and self.gen != 0;
    }

    pub fn eql(a: SignalId, b: SignalId) bool {
        return a.index == b.index and a.gen == b.gen;
    }
};

pub const SignalKind = enum(c_int) {
    none = 0,
    i64_val = 1,
    u64_val = 2,
    f32_val = 3,
    f64_val = 4,
    bool_val = 5,
    bytes = 6,
    _,
};

pub const SignalData = extern union {
    i64_val: i64,
    u64_val: u64,
    f32_val: f32,
    f64_val: f64,
    bool_val: bool,
    bytes: [SIGNAL_BYTES_CAP]u8,
};

pub const SignalValue = extern struct {
    kind: SignalKind = .none,
    byte_len: u32 = 0,
    data: SignalData = .{ .bytes = @splat(0) },

    pub fn fromI64(v: i64) SignalValue {
        var r = SignalValue{ .kind = .i64_val, .byte_len = 8 };
        r.data.i64_val = v;
        return r;
    }

    pub fn fromU64(v: u64) SignalValue {
        var r = SignalValue{ .kind = .u64_val, .byte_len = 8 };
        r.data.u64_val = v;
        return r;
    }

    pub fn fromF32(v: f32) SignalValue {
        var r = SignalValue{ .kind = .f32_val, .byte_len = 4 };
        r.data.f32_val = v;
        return r;
    }

    pub fn fromF64(v: f64) SignalValue {
        var r = SignalValue{ .kind = .f64_val, .byte_len = 8 };
        r.data.f64_val = v;
        return r;
    }

    pub fn fromBool(v: bool) SignalValue {
        var r = SignalValue{ .kind = .bool_val, .byte_len = 1 };
        r.data.bool_val = v;
        return r;
    }

    pub fn fromBytes(slice: []const u8) SignalValue {
        var r = SignalValue{ .kind = .bytes, .byte_len = @intCast(@min(slice.len, SIGNAL_BYTES_CAP)) };
        if (r.byte_len > 0) {
            @memcpy(r.data.bytes[0..r.byte_len], slice[0..r.byte_len]);
        }
        return r;
    }

    pub inline fn sanitizeKind(k: SignalKind) SignalKind {
        return switch (@intFromEnum(k)) {
            0 => .none,
            1 => .i64_val,
            2 => .u64_val,
            3 => .f32_val,
            4 => .f64_val,
            5 => .bool_val,
            6 => .bytes,
            else => .none,
        };
    }

    pub fn sanitize(v: SignalValue) SignalValue {
        var out = v;
        out.kind = sanitizeKind(v.kind);
        if (out.kind == .bytes) {
            out.byte_len = @min(out.byte_len, @as(u32, SIGNAL_BYTES_CAP));
        } else if (out.kind == .none) {
            out.byte_len = 0;
        }
        return out;
    }

    pub fn eql(a: SignalValue, b: SignalValue) bool {
        const ka = sanitizeKind(a.kind);
        const kb = sanitizeKind(b.kind);
        if (ka != kb) return false;
        return switch (ka) {
            .none => true,
            .i64_val => a.data.i64_val == b.data.i64_val,
            .u64_val => a.data.u64_val == b.data.u64_val,
            .f32_val => @as(u32, @bitCast(a.data.f32_val)) == @as(u32, @bitCast(b.data.f32_val)),
            .f64_val => @as(u64, @bitCast(a.data.f64_val)) == @as(u64, @bitCast(b.data.f64_val)),
            .bool_val => a.data.bool_val == b.data.bool_val,
            .bytes => blk: {
                const la: usize = @min(a.byte_len, @as(u32, SIGNAL_BYTES_CAP));
                const lb: usize = @min(b.byte_len, @as(u32, SIGNAL_BYTES_CAP));
                if (la != lb) break :blk false;
                break :blk std.mem.eql(u8, a.data.bytes[0..la], b.data.bytes[0..lb]);
            },
            _ => true,
        };
    }
};

pub const ComputeFn = *const fn (store: *const SignalStore, self_id: SignalId, ctx: ?*anyopaque) callconv(.c) SignalValue;
pub const ObserverFn = *const fn (store: *SignalStore, signal_id: SignalId, value: *const SignalValue, ctx: ?*anyopaque) callconv(.c) void;
pub const WakeFn = *const fn (dirty_generation: u64, ctx: ?*anyopaque) callconv(.c) void;

pub const SignalObserver = extern struct {
    target: SignalId = SignalId.INVALID,
    handle: u32 = OBSERVER_INVALID,
    callback: ?ObserverFn = null,
    ctx: ?*anyopaque = null,
    active: bool = false,
};

inline fn bitSet(words: *[BITSET_WORDS]u64, idx: usize) void {
    words[idx >> 6] |= (@as(u64, 1) << @intCast(idx & 63));
}

inline fn bitClear(words: *[BITSET_WORDS]u64, idx: usize) void {
    words[idx >> 6] &= ~(@as(u64, 1) << @intCast(idx & 63));
}

inline fn bitTest(words: *const [BITSET_WORDS]u64, idx: usize) bool {
    return (words[idx >> 6] & (@as(u64, 1) << @intCast(idx & 63))) != 0;
}

inline fn bitAny(words: *const [BITSET_WORDS]u64) bool {
    return (words[0] | words[1] | words[2] | words[3]) != 0;
}

pub const SignalStore = extern struct {
    values: [SIGNAL_MAX]SignalValue = @splat(.{}),
    versions: [SIGNAL_MAX]u64 = @splat(0),
    compute_fns: [SIGNAL_MAX]?ComputeFn = @splat(null),
    compute_ctxs: [SIGNAL_MAX]?*anyopaque = @splat(null),
    dependents: [SIGNAL_MAX][BITSET_WORDS]u64 = @splat(@splat(0)),
    dirty_bits: [BITSET_WORDS]u64 = @splat(0),
    gens: [SIGNAL_MAX]u16 = @splat(1),
    alive: [SIGNAL_MAX]u8 = @splat(0),

    observers: [SIGNAL_MAX_OBSERVERS]SignalObserver = @splat(.{}),

    dirty_generation: u64 = 0,
    wake_cb: ?WakeFn = null,
    wake_ctx: ?*anyopaque = null,
    live_count: u32 = 0,
    observer_count: u32 = 0,
    next_observer_handle: u32 = 1,

    pub fn init(self: *SignalStore) void {
        self.* = .{};
    }

    pub fn setWakeCb(self: *SignalStore, cb: ?WakeFn, ctx: ?*anyopaque) void {
        self.wake_cb = cb;
        self.wake_ctx = ctx;
    }

    pub fn isValid(self: *const SignalStore, id: SignalId) bool {
        if (!id.isValid()) return false;
        const idx: usize = id.index;
        return self.alive[idx] != 0 and self.gens[idx] == id.gen;
    }

    pub fn create(self: *SignalStore, initial: SignalValue) SignalId {
        const clean = SignalValue.sanitize(initial);
        for (0..SIGNAL_MAX) |i| {
            if (self.alive[i] == 0) {
                if (self.gens[i] == 0) self.gens[i] = 1;
                self.alive[i] = 1;
                self.values[i] = clean;
                self.versions[i] = 1;
                self.compute_fns[i] = null;
                self.compute_ctxs[i] = null;
                self.dependents[i] = @splat(0);
                bitClear(&self.dirty_bits, i);
                self.live_count += 1;
                return .{ .index = @intCast(i), .gen = self.gens[i] };
            }
        }
        return SignalId.INVALID;
    }

    pub fn createComputed(self: *SignalStore, compute_fn: ComputeFn, ctx: ?*anyopaque) SignalId {
        const id = self.create(.{});
        if (!id.isValid()) return SignalId.INVALID;
        const idx: usize = id.index;
        self.compute_fns[idx] = compute_fn;
        self.compute_ctxs[idx] = ctx;
        self.values[idx] = SignalValue.sanitize(compute_fn(self, id, ctx));
        return id;
    }

    pub fn destroy(self: *SignalStore, id: SignalId) bool {
        if (!self.isValid(id)) return false;
        const idx: usize = id.index;
        self.alive[idx] = 0;
        self.gens[idx] +%= 1;
        if (self.gens[idx] == 0) self.gens[idx] = 1;
        self.compute_fns[idx] = null;
        self.compute_ctxs[idx] = null;
        self.dependents[idx] = @splat(0);
        bitClear(&self.dirty_bits, idx);

        // Remove incoming edges from all other signals
        for (0..SIGNAL_MAX) |s| {
            bitClear(&self.dependents[s], idx);
        }

        // Deactivate observers pointing to this handle
        for (0..SIGNAL_MAX_OBSERVERS) |i| {
            if (self.observers[i].active and SignalId.eql(self.observers[i].target, id)) {
                self.observers[i].active = false;
                self.observers[i].callback = null;
                self.observers[i].handle = OBSERVER_INVALID;
                self.observers[i].target = SignalId.INVALID;
                if (self.observer_count > 0) self.observer_count -= 1;
            }
        }

        if (self.live_count > 0) self.live_count -= 1;
        return true;
    }

    /// Propagate dirty bit downstream through the 256-bit adjacency graph (iterative BFS).
    fn propagateDirty(self: *SignalStore, start_idx: usize) void {
        var queue: [SIGNAL_MAX]u16 = undefined;
        var q_head: usize = 0;
        var q_tail: usize = 0;

        bitSet(&self.dirty_bits, start_idx);
        queue[q_tail] = @intCast(start_idx);
        q_tail += 1;

        while (q_head < q_tail) : (q_head += 1) {
            const u: usize = queue[q_head];
            for (0..BITSET_WORDS) |w| {
                var mask = self.dependents[u][w];
                while (mask != 0) {
                    const bit = @ctz(mask);
                    mask &= mask - 1;
                    const v: usize = (w << 6) + @as(usize, bit);
                    if (self.alive[v] != 0 and !bitTest(&self.dirty_bits, v)) {
                        bitSet(&self.dirty_bits, v);
                        if (q_tail < SIGNAL_MAX) {
                            queue[q_tail] = @intCast(v);
                            q_tail += 1;
                        }
                    }
                }
            }
        }

        self.dirty_generation +%= 1;
        if (self.wake_cb) |cb| {
            cb(self.dirty_generation, self.wake_ctx);
        }
    }

    pub fn set(self: *SignalStore, id: SignalId, value: SignalValue) bool {
        if (!self.isValid(id)) return false;
        const clean = SignalValue.sanitize(value);
        const idx: usize = id.index;
        if (SignalValue.eql(self.values[idx], clean)) return false;
        self.values[idx] = clean;
        self.versions[idx] +%= 1;
        self.propagateDirty(idx);
        return true;
    }

    pub fn markDirty(self: *SignalStore, id: SignalId) bool {
        if (!self.isValid(id)) return false;
        const idx: usize = id.index;
        self.versions[idx] +%= 1;
        self.propagateDirty(idx);
        return true;
    }

    pub fn get(self: *const SignalStore, id: SignalId) ?SignalValue {
        if (!self.isValid(id)) return null;
        return self.values[id.index];
    }

    pub fn version(self: *const SignalStore, id: SignalId) u64 {
        if (!self.isValid(id)) return 0;
        return self.versions[id.index];
    }

    pub fn isDirty(self: *const SignalStore, id: SignalId) bool {
        if (!self.isValid(id)) return false;
        return bitTest(&self.dirty_bits, id.index);
    }

    pub fn hasDirty(self: *const SignalStore) bool {
        return bitAny(&self.dirty_bits);
    }

    /// Returns true if `target_idx` is reachable from `start_idx` via `dependents`.
    fn canReach(self: *const SignalStore, start_idx: usize, target_idx: usize) bool {
        if (start_idx == target_idx) return true;
        var visited: [BITSET_WORDS]u64 = @splat(0);
        var queue: [SIGNAL_MAX]u16 = undefined;
        var q_head: usize = 0;
        var q_tail: usize = 0;

        bitSet(&visited, start_idx);
        queue[q_tail] = @intCast(start_idx);
        q_tail += 1;

        while (q_head < q_tail) : (q_head += 1) {
            const u: usize = queue[q_head];
            for (0..BITSET_WORDS) |w| {
                var mask = self.dependents[u][w];
                while (mask != 0) {
                    const bit = @ctz(mask);
                    mask &= mask - 1;
                    const v: usize = (w << 6) + @as(usize, bit);
                    if (v == target_idx) return true;
                    if (self.alive[v] != 0 and !bitTest(&visited, v)) {
                        bitSet(&visited, v);
                        if (q_tail < SIGNAL_MAX) {
                            queue[q_tail] = @intCast(v);
                            q_tail += 1;
                        }
                    }
                }
            }
        }
        return false;
    }

    /// Register dependency `source_id -> derived_id` with cycle detection.
    pub fn addDep(self: *SignalStore, derived_id: SignalId, source_id: SignalId) bool {
        if (!self.isValid(derived_id) or !self.isValid(source_id)) return false;
        const d: usize = derived_id.index;
        const s: usize = source_id.index;
        if (d == s) return false;
        // Cycle guard: adding s -> d creates a cycle iff s is already reachable from d
        if (self.canReach(d, s)) return false;
        bitSet(&self.dependents[s], d);
        // If source is currently dirty, propagate dirty immediately to derived
        if (bitTest(&self.dirty_bits, s)) {
            self.propagateDirty(d);
        }
        return true;
    }

    pub fn removeDep(self: *SignalStore, derived_id: SignalId, source_id: SignalId) bool {
        if (!self.isValid(derived_id) or !self.isValid(source_id)) return false;
        bitClear(&self.dependents[source_id.index], derived_id.index);
        return true;
    }

    pub fn subscribe(self: *SignalStore, id: SignalId, cb: ObserverFn, ctx: ?*anyopaque) u32 {
        if (!self.isValid(id)) return OBSERVER_INVALID;
        for (0..SIGNAL_MAX_OBSERVERS) |i| {
            if (!self.observers[i].active) {
                var h = self.next_observer_handle;
                if (h == 0 or h == OBSERVER_INVALID) h = 1;
                self.next_observer_handle = h +% 1;
                if (self.next_observer_handle == 0 or self.next_observer_handle == OBSERVER_INVALID) {
                    self.next_observer_handle = 1;
                }
                self.observers[i] = .{
                    .target = id,
                    .handle = h,
                    .callback = cb,
                    .ctx = ctx,
                    .active = true,
                };
                self.observer_count += 1;
                return h;
            }
        }
        return OBSERVER_INVALID;
    }

    pub fn unsubscribe(self: *SignalStore, handle: u32) bool {
        if (handle == OBSERVER_INVALID) return false;
        for (0..SIGNAL_MAX_OBSERVERS) |i| {
            if (self.observers[i].active and self.observers[i].handle == handle) {
                self.observers[i].active = false;
                self.observers[i].callback = null;
                self.observers[i].handle = OBSERVER_INVALID;
                if (self.observer_count > 0) self.observer_count -= 1;
                return true;
            }
        }
        return false;
    }

    /// Glitch-free topological flush: recomputes dirty derived signals in DAG order
    /// (so diamond dependencies evaluate exactly once) and dispatches subscribed observers.
    pub fn flush(self: *SignalStore) u32 {
        if (!bitAny(&self.dirty_bits)) return 0;

        // Snapshot dirty set for this flush pass
        const pending_dirty = self.dirty_bits;
        self.dirty_bits = @splat(0);

        // Compute in-degrees restricted to the dirty subgraph (Kahn's topological sort)
        var in_deg: [SIGNAL_MAX]u16 = @splat(0);
        for (0..BITSET_WORDS) |w| {
            var mask = pending_dirty[w];
            while (mask != 0) {
                const bit = @ctz(mask);
                mask &= mask - 1;
                const u: usize = (w << 6) + @as(usize, bit);
                if (self.alive[u] == 0) continue;
                for (0..BITSET_WORDS) |dw| {
                    var dmask = self.dependents[u][dw] & pending_dirty[dw];
                    while (dmask != 0) {
                        const dbit = @ctz(dmask);
                        dmask &= dmask - 1;
                        const v: usize = (dw << 6) + @as(usize, dbit);
                        in_deg[v] += 1;
                    }
                }
            }
        }

        var topo: [SIGNAL_MAX]u16 = undefined;
        var topo_head: usize = 0;
        var topo_tail: usize = 0;

        for (0..BITSET_WORDS) |w| {
            var mask = pending_dirty[w];
            while (mask != 0) {
                const bit = @ctz(mask);
                mask &= mask - 1;
                const u: usize = (w << 6) + @as(usize, bit);
                if (self.alive[u] != 0 and in_deg[u] == 0) {
                    topo[topo_tail] = @intCast(u);
                    topo_tail += 1;
                }
            }
        }

        // Recompute derived signals in strict topological order
        var notified_bits = pending_dirty;
        while (topo_head < topo_tail) : (topo_head += 1) {
            const u: usize = topo[topo_head];
            if (self.alive[u] == 0) continue;

            if (self.compute_fns[u]) |cfn| {
                const self_id = SignalId{ .index = @intCast(u), .gen = self.gens[u] };
                const new_val = SignalValue.sanitize(cfn(self, self_id, self.compute_ctxs[u]));
                if (!SignalValue.eql(self.values[u], new_val)) {
                    self.values[u] = new_val;
                    self.versions[u] +%= 1;
                } else {
                    // Computed value unchanged; still allow observers only if value changed
                    bitClear(&notified_bits, u);
                }
            }

            for (0..BITSET_WORDS) |dw| {
                var dmask = self.dependents[u][dw] & pending_dirty[dw];
                while (dmask != 0) {
                    const dbit = @ctz(dmask);
                    dmask &= dmask - 1;
                    const v: usize = (dw << 6) + @as(usize, dbit);
                    if (in_deg[v] > 0) {
                        in_deg[v] -= 1;
                        if (in_deg[v] == 0 and topo_tail < SIGNAL_MAX) {
                            topo[topo_tail] = @intCast(v);
                            topo_tail += 1;
                        }
                    }
                }
            }
        }

        // Dispatch observers once per dirty subscribed signal
        var dispatched: u32 = 0;
        for (0..SIGNAL_MAX_OBSERVERS) |i| {
            const obs = self.observers[i];
            if (!obs.active) continue;
            const cb = obs.callback orelse continue;
            if (!self.isValid(obs.target)) continue;
            const idx: usize = obs.target.index;
            if (bitTest(&notified_bits, idx)) {
                const val_copy = self.values[idx];
                cb(self, obs.target, &val_copy, obs.ctx);
                dispatched += 1;
            }
        }

        return dispatched;
    }
};

// =========================================================================
// 2. Context-Scoped Hierarchical Chord Keymap (Keymap)
// =========================================================================

pub const KEYMAP_MAX_BINDINGS: usize = 256;
pub const KEYMAP_CONTEXT_MAX: usize = 32;
pub const KEYMAP_LABEL_MAX: usize = 64;
pub const KEYMAP_DEFAULT_TIMEOUT_MS: u64 = 1200;

pub const MOD_NONE: u16 = 0;
pub const MOD_SHIFT: u16 = 1 << 0;
pub const MOD_CTRL: u16 = 1 << 1;
pub const MOD_ALT: u16 = 1 << 2;
pub const MOD_CMD: u16 = 1 << 3;
const MOD_MASK: u16 = MOD_SHIFT | MOD_CTRL | MOD_ALT | MOD_CMD;

pub const KEY_NONE: u16 = 0x0000;
pub const KEY_ENTER: u16 = 0x0100;
pub const KEY_ESCAPE: u16 = 0x0101;
pub const KEY_TAB: u16 = 0x0102;
pub const KEY_BACKSPACE: u16 = 0x0103;
pub const KEY_DELETE: u16 = 0x0104;
pub const KEY_SPACE: u16 = 0x0105;
pub const KEY_UP: u16 = 0x0106;
pub const KEY_DOWN: u16 = 0x0107;
pub const KEY_LEFT: u16 = 0x0108;
pub const KEY_RIGHT: u16 = 0x0109;
pub const KEY_HOME: u16 = 0x010A;
pub const KEY_END: u16 = 0x010B;
pub const KEY_PAGE_UP: u16 = 0x010C;
pub const KEY_PAGE_DOWN: u16 = 0x010D;
pub const KEY_F1: u16 = 0x0110;
pub const KEY_F12: u16 = 0x011B;

pub const KeyStroke = extern struct {
    keycode: u16 = 0,
    modifiers: u16 = 0,

    pub fn normalize(self: KeyStroke) KeyStroke {
        var kc = self.keycode;
        if (kc >= 'a' and kc <= 'z') kc = kc - 'a' + 'A';
        if (kc == ' ') kc = KEY_SPACE;
        return .{
            .keycode = kc,
            .modifiers = self.modifiers & MOD_MASK,
        };
    }

    pub fn eql(a: KeyStroke, b: KeyStroke) bool {
        const na = a.normalize();
        const nb = b.normalize();
        return na.keycode == nb.keycode and na.modifiers == nb.modifiers;
    }
};

pub const KeyBinding = extern struct {
    context: [KEYMAP_CONTEXT_MAX]u8 = @splat(0),
    label: [KEYMAP_LABEL_MAX]u8 = @splat(0),
    first: KeyStroke = .{},
    second: KeyStroke = .{},
    action_id: u32 = 0,
    has_second: bool = false,
};

pub const DispatchResult = enum(c_int) {
    no_match = 0,
    matched = 1,
    pending_chord = 2,
};

fn copyCStr(dst: []u8, src: []const u8) void {
    @memset(dst, 0);
    if (dst.len == 0) return;
    const n = @min(src.len, dst.len - 1);
    if (n > 0) @memcpy(dst[0..n], src[0..n]);
}

fn cStrSlice(buf: []const u8) []const u8 {
    for (buf, 0..) |b, i| {
        if (b == 0) return buf[0..i];
    }
    return buf;
}

/// Scope precedence score:
/// - 0: does not match
/// - 1: global scope ("global" or "")
/// - 2 + prefix_len: hierarchical dot-parent scope (e.g. "editor" matches "editor.insert")
/// - 1000: exact context match (non-global)
fn contextMatchScore(binding_ctx: []const u8, active_ctx: []const u8) u32 {
    const b = if (binding_ctx.len == 0) "global" else binding_ctx;
    const a = if (active_ctx.len == 0) "global" else active_ctx;

    if (std.mem.eql(u8, b, "global")) {
        return 1;
    }
    if (std.mem.eql(u8, b, a)) {
        return 1000;
    }
    // Hierarchical dot-prefix: "editor" matches "editor.insert"
    if (a.len > b.len and std.mem.startsWith(u8, a, b) and a[b.len] == '.') {
        return 2 + @as(u32, @intCast(b.len));
    }
    return 0;
}

pub const Keymap = extern struct {
    bindings: [KEYMAP_MAX_BINDINGS]KeyBinding = @splat(.{}),
    count: u32 = 0,
    chord_timeout_ms: u64 = KEYMAP_DEFAULT_TIMEOUT_MS,
    pending_since_ms: u64 = 0,
    pending_stroke: KeyStroke = .{},
    pending_active: bool = false,

    pub fn init(self: *Keymap) void {
        self.* = .{};
    }

    pub fn setTimeout(self: *Keymap, timeout_ms: u64) void {
        self.chord_timeout_ms = if (timeout_ms == 0) KEYMAP_DEFAULT_TIMEOUT_MS else timeout_ms;
    }

    pub fn bind(
        self: *Keymap,
        context: []const u8,
        first: KeyStroke,
        second: KeyStroke,
        has_second: bool,
        action_id: u32,
        label: []const u8,
    ) bool {
        if (self.count >= KEYMAP_MAX_BINDINGS) return false;
        const norm_first = first.normalize();
        if (norm_first.keycode == KEY_NONE) return false;
        const norm_second = if (has_second) second.normalize() else KeyStroke{};
        if (has_second and norm_second.keycode == KEY_NONE) return false;

        const idx: usize = @intCast(self.count);
        var b = KeyBinding{
            .first = norm_first,
            .second = norm_second,
            .action_id = action_id,
            .has_second = has_second,
        };
        copyCStr(&b.context, if (context.len == 0) "global" else context);
        copyCStr(&b.label, label);
        self.bindings[idx] = b;
        self.count += 1;
        return true;
    }

    pub fn unbind(self: *Keymap, action_id: u32) u32 {
        var removed: u32 = 0;
        var write_idx: usize = 0;
        const n: usize = @min(self.count, @as(u32, KEYMAP_MAX_BINDINGS));
        for (0..n) |i| {
            if (self.bindings[i].action_id == action_id) {
                removed += 1;
            } else {
                if (write_idx != i) self.bindings[write_idx] = self.bindings[i];
                write_idx += 1;
            }
        }
        self.count = @intCast(write_idx);
        return removed;
    }

    pub fn cancelPending(self: *Keymap) void {
        self.pending_active = false;
        self.pending_stroke = .{};
        self.pending_since_ms = 0;
    }

    pub fn isPending(self: *const Keymap, now_ms: u64) bool {
        if (!self.pending_active) return false;
        if (now_ms < self.pending_since_ms) return false;
        return (now_ms - self.pending_since_ms) <= self.chord_timeout_ms;
    }

    pub fn dispatch(
        self: *Keymap,
        active_context: []const u8,
        stroke_in: KeyStroke,
        now_ms: u64,
        out_action_id: ?*u32,
    ) DispatchResult {
        const stroke = stroke_in.normalize();
        if (stroke.keycode == KEY_NONE) return .no_match;

        // Expire stale pending chord
        if (self.pending_active) {
            if (now_ms < self.pending_since_ms or (now_ms - self.pending_since_ms) > self.chord_timeout_ms) {
                self.cancelPending();
            }
        }

        const n: usize = @min(self.count, @as(u32, KEYMAP_MAX_BINDINGS));

        if (self.pending_active) {
            const first_stroke = self.pending_stroke;
            self.cancelPending();

            var best_score: u32 = 0;
            var best_action: u32 = 0;
            for (0..n) |i| {
                const b = &self.bindings[i];
                if (!b.has_second) continue;
                if (!KeyStroke.eql(b.first, first_stroke) or !KeyStroke.eql(b.second, stroke)) continue;
                const score = contextMatchScore(cStrSlice(&b.context), active_context);
                // >= so later-registered bindings at equal precedence override earlier ones
                if (score > 0 and score >= best_score) {
                    best_score = score;
                    best_action = b.action_id;
                }
            }
            if (best_score > 0) {
                if (out_action_id) |out| out.* = best_action;
                return .matched;
            }
            return .no_match;
        }

        // Fresh keystroke: check both single-stroke matches and 2-key chord prefixes
        var best_single_score: u32 = 0;
        var best_single_action: u32 = 0;
        var best_chord_score: u32 = 0;

        for (0..n) |i| {
            const b = &self.bindings[i];
            if (!KeyStroke.eql(b.first, stroke)) continue;
            const score = contextMatchScore(cStrSlice(&b.context), active_context);
            if (score == 0) continue;

            if (b.has_second) {
                if (score >= best_chord_score) {
                    best_chord_score = score;
                }
            } else {
                if (score >= best_single_score) {
                    best_single_score = score;
                    best_single_action = b.action_id;
                }
            }
        }

        // More specific scope wins; at equal scope, chord prefix enters pending state
        if (best_chord_score > 0 and best_chord_score >= best_single_score) {
            self.pending_active = true;
            self.pending_stroke = stroke;
            self.pending_since_ms = now_ms;
            return .pending_chord;
        }
        if (best_single_score > 0) {
            if (out_action_id) |out| out.* = best_single_action;
            return .matched;
        }
        return .no_match;
    }

    pub fn findBinding(self: *const Keymap, action_id: u32, active_context: []const u8) ?*const KeyBinding {
        const n: usize = @min(self.count, @as(u32, KEYMAP_MAX_BINDINGS));
        var best_score: u32 = 0;
        var best_ptr: ?*const KeyBinding = null;
        for (0..n) |i| {
            const b = &self.bindings[i];
            if (b.action_id != action_id) continue;
            const score = contextMatchScore(cStrSlice(&b.context), active_context);
            if (score > 0 and score >= best_score) {
                best_score = score;
                best_ptr = b;
            }
        }
        return best_ptr;
    }
};

/// Atomically appends an entire UTF-8 symbol/token if it fits (plus NUL).
/// Returns false when truncated so callers never emit split/invalid UTF-8 sequences.
fn appendBytes(dst: []u8, pos: *usize, src: []const u8) bool {
    if (dst.len == 0 or pos.* >= dst.len - 1) return false;
    const avail = (dst.len - 1) - pos.*;
    if (src.len > avail) return false;
    if (src.len > 0) {
        @memcpy(dst[pos.* .. pos.* + src.len], src);
        pos.* += src.len;
    }
    return true;
}

pub fn formatStroke(stroke_in: KeyStroke, out: []u8) usize {
    if (out.len == 0) return 0;
    const s = stroke_in.normalize();
    var pos: usize = 0;

    // Apple HIG canonical modifier order: ⌃ ⌥ ⇧ ⌘
    var ok = true;
    if (ok and (s.modifiers & MOD_CTRL) != 0) ok = appendBytes(out, &pos, "⌃");
    if (ok and (s.modifiers & MOD_ALT) != 0) ok = appendBytes(out, &pos, "⌥");
    if (ok and (s.modifiers & MOD_SHIFT) != 0) ok = appendBytes(out, &pos, "⇧");
    if (ok and (s.modifiers & MOD_CMD) != 0) ok = appendBytes(out, &pos, "⌘");

    if (ok) {
        switch (s.keycode) {
            KEY_NONE => {},
            KEY_ENTER => _ = appendBytes(out, &pos, "↩"),
            KEY_ESCAPE => _ = appendBytes(out, &pos, "⎋"),
            KEY_TAB => _ = appendBytes(out, &pos, "⇥"),
            KEY_BACKSPACE => _ = appendBytes(out, &pos, "⌫"),
            KEY_DELETE => _ = appendBytes(out, &pos, "⌦"),
            KEY_SPACE => _ = appendBytes(out, &pos, "Space"),
            KEY_UP => _ = appendBytes(out, &pos, "↑"),
            KEY_DOWN => _ = appendBytes(out, &pos, "↓"),
            KEY_LEFT => _ = appendBytes(out, &pos, "←"),
            KEY_RIGHT => _ = appendBytes(out, &pos, "→"),
            KEY_HOME => _ = appendBytes(out, &pos, "↖"),
            KEY_END => _ = appendBytes(out, &pos, "↘"),
            KEY_PAGE_UP => _ = appendBytes(out, &pos, "⇞"),
            KEY_PAGE_DOWN => _ = appendBytes(out, &pos, "⇟"),
            KEY_F1...KEY_F12 => {
                const fnum: u8 = @intCast((s.keycode - KEY_F1) + 1);
                var tmp: [4]u8 = undefined;
                const rendered = std.fmt.bufPrint(&tmp, "F{d}", .{fnum}) catch "F?";
                _ = appendBytes(out, &pos, rendered);
            },
            else => {
                if (s.keycode >= 0x21 and s.keycode <= 0x7E) {
                    const ch = [_]u8{@intCast(s.keycode)};
                    _ = appendBytes(out, &pos, &ch);
                } else {
                    _ = appendBytes(out, &pos, "?");
                }
            },
        }
    }

    out[pos] = 0;
    return pos;
}

pub fn formatChord(first: KeyStroke, second: KeyStroke, has_second: bool, out: []u8) usize {
    if (out.len == 0) return 0;
    var pos = formatStroke(first, out);
    if (has_second and second.normalize().keycode != KEY_NONE) {
        var sec_buf: [32]u8 = undefined;
        const sec_len = formatStroke(second, &sec_buf);
        if (sec_len > 0 and pos + 1 + sec_len < out.len) {
            out[pos] = ' ';
            pos += 1;
            @memcpy(out[pos .. pos + sec_len], sec_buf[0..sec_len]);
            pos += sec_len;
        }
    }
    out[pos] = 0;
    return pos;
}

// =========================================================================
// C-ABI Exports (mf_reactive.h)
// =========================================================================

fn cSpan(ptr: ?[*:0]const u8) []const u8 {
    return if (ptr) |p| std.mem.span(p) else "";
}

export fn mf_signal_store_init(store: ?*SignalStore) void {
    if (store) |s| s.init();
}

export fn mf_signal_set_wake_cb(store: ?*SignalStore, wake_cb: ?WakeFn, ctx: ?*anyopaque) void {
    if (store) |s| s.setWakeCb(wake_cb, ctx);
}

export fn mf_signal_create(store: ?*SignalStore, initial: SignalValue) SignalId {
    const s = store orelse return SignalId.INVALID;
    return s.create(initial);
}

export fn mf_signal_create_i64(store: ?*SignalStore, initial: i64) SignalId {
    const s = store orelse return SignalId.INVALID;
    return s.create(SignalValue.fromI64(initial));
}

export fn mf_signal_create_u64(store: ?*SignalStore, initial: u64) SignalId {
    const s = store orelse return SignalId.INVALID;
    return s.create(SignalValue.fromU64(initial));
}

export fn mf_signal_create_f32(store: ?*SignalStore, initial: f32) SignalId {
    const s = store orelse return SignalId.INVALID;
    return s.create(SignalValue.fromF32(initial));
}

export fn mf_signal_create_f64(store: ?*SignalStore, initial: f64) SignalId {
    const s = store orelse return SignalId.INVALID;
    return s.create(SignalValue.fromF64(initial));
}

export fn mf_signal_create_bool(store: ?*SignalStore, initial: bool) SignalId {
    const s = store orelse return SignalId.INVALID;
    return s.create(SignalValue.fromBool(initial));
}

export fn mf_signal_create_bytes(store: ?*SignalStore, data: ?[*]const u8, len: usize) SignalId {
    const s = store orelse return SignalId.INVALID;
    const slice: []const u8 = if (data) |p| p[0..@min(len, SIGNAL_BYTES_CAP)] else "";
    return s.create(SignalValue.fromBytes(slice));
}

export fn mf_signal_create_computed(store: ?*SignalStore, compute_fn: ?ComputeFn, ctx: ?*anyopaque) SignalId {
    const s = store orelse return SignalId.INVALID;
    const cfn = compute_fn orelse return SignalId.INVALID;
    return s.createComputed(cfn, ctx);
}

export fn mf_signal_destroy(store: ?*SignalStore, id: SignalId) bool {
    const s = store orelse return false;
    return s.destroy(id);
}

export fn mf_signal_is_valid(store: ?*const SignalStore, id: SignalId) bool {
    const s = store orelse return false;
    return s.isValid(id);
}

export fn mf_signal_set(store: ?*SignalStore, id: SignalId, value: SignalValue) bool {
    const s = store orelse return false;
    return s.set(id, value);
}

export fn mf_signal_set_i64(store: ?*SignalStore, id: SignalId, v: i64) bool {
    const s = store orelse return false;
    return s.set(id, SignalValue.fromI64(v));
}

export fn mf_signal_set_u64(store: ?*SignalStore, id: SignalId, v: u64) bool {
    const s = store orelse return false;
    return s.set(id, SignalValue.fromU64(v));
}

export fn mf_signal_set_f32(store: ?*SignalStore, id: SignalId, v: f32) bool {
    const s = store orelse return false;
    return s.set(id, SignalValue.fromF32(v));
}

export fn mf_signal_set_f64(store: ?*SignalStore, id: SignalId, v: f64) bool {
    const s = store orelse return false;
    return s.set(id, SignalValue.fromF64(v));
}

export fn mf_signal_set_bool(store: ?*SignalStore, id: SignalId, v: bool) bool {
    const s = store orelse return false;
    return s.set(id, SignalValue.fromBool(v));
}

export fn mf_signal_set_bytes(store: ?*SignalStore, id: SignalId, data: ?[*]const u8, len: usize) bool {
    const s = store orelse return false;
    const slice: []const u8 = if (data) |p| p[0..@min(len, SIGNAL_BYTES_CAP)] else "";
    return s.set(id, SignalValue.fromBytes(slice));
}

export fn mf_signal_get(store: ?*const SignalStore, id: SignalId, out_value: ?*SignalValue) bool {
    const s = store orelse return false;
    const v = s.get(id) orelse return false;
    if (out_value) |o| o.* = v;
    return true;
}

export fn mf_signal_get_i64(store: ?*const SignalStore, id: SignalId, fallback: i64) i64 {
    const s = store orelse return fallback;
    const v = s.get(id) orelse return fallback;
    return if (v.kind == .i64_val) v.data.i64_val else fallback;
}

export fn mf_signal_get_u64(store: ?*const SignalStore, id: SignalId, fallback: u64) u64 {
    const s = store orelse return fallback;
    const v = s.get(id) orelse return fallback;
    return if (v.kind == .u64_val) v.data.u64_val else fallback;
}

export fn mf_signal_get_f32(store: ?*const SignalStore, id: SignalId, fallback: f32) f32 {
    const s = store orelse return fallback;
    const v = s.get(id) orelse return fallback;
    return if (v.kind == .f32_val) v.data.f32_val else fallback;
}

export fn mf_signal_get_f64(store: ?*const SignalStore, id: SignalId, fallback: f64) f64 {
    const s = store orelse return fallback;
    const v = s.get(id) orelse return fallback;
    return if (v.kind == .f64_val) v.data.f64_val else fallback;
}

export fn mf_signal_get_bool(store: ?*const SignalStore, id: SignalId, fallback: bool) bool {
    const s = store orelse return fallback;
    const v = s.get(id) orelse return fallback;
    return if (v.kind == .bool_val) v.data.bool_val else fallback;
}

export fn mf_signal_get_bytes(store: ?*const SignalStore, id: SignalId, out_buf: ?[*]u8, cap: usize) usize {
    const s = store orelse return 0;
    const v = s.get(id) orelse return 0;
    if (v.kind != .bytes) return 0;
    const len: usize = @min(v.byte_len, @as(u32, SIGNAL_BYTES_CAP));
    if (out_buf) |dst| {
        const copy_n = @min(len, cap);
        if (copy_n > 0) @memcpy(dst[0..copy_n], v.data.bytes[0..copy_n]);
    }
    return len;
}

export fn mf_signal_version(store: ?*const SignalStore, id: SignalId) u64 {
    const s = store orelse return 0;
    return s.version(id);
}

export fn mf_signal_is_dirty(store: ?*const SignalStore, id: SignalId) bool {
    const s = store orelse return false;
    return s.isDirty(id);
}

export fn mf_signal_has_dirty(store: ?*const SignalStore) bool {
    const s = store orelse return false;
    return s.hasDirty();
}

export fn mf_signal_dirty_generation(store: ?*const SignalStore) u64 {
    const s = store orelse return 0;
    return s.dirty_generation;
}

export fn mf_signal_mark_dirty(store: ?*SignalStore, id: SignalId) bool {
    const s = store orelse return false;
    return s.markDirty(id);
}

export fn mf_signal_add_dep(store: ?*SignalStore, derived_id: SignalId, source_id: SignalId) bool {
    const s = store orelse return false;
    return s.addDep(derived_id, source_id);
}

export fn mf_signal_remove_dep(store: ?*SignalStore, derived_id: SignalId, source_id: SignalId) bool {
    const s = store orelse return false;
    return s.removeDep(derived_id, source_id);
}

export fn mf_signal_subscribe(store: ?*SignalStore, id: SignalId, cb: ?ObserverFn, ctx: ?*anyopaque) u32 {
    const s = store orelse return OBSERVER_INVALID;
    const f = cb orelse return OBSERVER_INVALID;
    return s.subscribe(id, f, ctx);
}

export fn mf_signal_unsubscribe(store: ?*SignalStore, observer_handle: u32) bool {
    const s = store orelse return false;
    return s.unsubscribe(observer_handle);
}

export fn mf_signal_flush(store: ?*SignalStore) u32 {
    const s = store orelse return 0;
    return s.flush();
}

export fn mf_keymap_init(km: ?*Keymap) void {
    if (km) |k| k.init();
}

export fn mf_keymap_set_timeout(km: ?*Keymap, timeout_ms: u64) void {
    if (km) |k| k.setTimeout(timeout_ms);
}

export fn mf_keymap_bind(
    km: ?*Keymap,
    context: ?[*:0]const u8,
    first: KeyStroke,
    second: KeyStroke,
    has_second: bool,
    action_id: u32,
    label: ?[*:0]const u8,
) bool {
    const k = km orelse return false;
    return k.bind(cSpan(context), first, second, has_second, action_id, cSpan(label));
}

export fn mf_keymap_bind_single(
    km: ?*Keymap,
    context: ?[*:0]const u8,
    stroke: KeyStroke,
    action_id: u32,
    label: ?[*:0]const u8,
) bool {
    const k = km orelse return false;
    return k.bind(cSpan(context), stroke, .{}, false, action_id, cSpan(label));
}

export fn mf_keymap_bind_chord(
    km: ?*Keymap,
    context: ?[*:0]const u8,
    first: KeyStroke,
    second: KeyStroke,
    action_id: u32,
    label: ?[*:0]const u8,
) bool {
    const k = km orelse return false;
    return k.bind(cSpan(context), first, second, true, action_id, cSpan(label));
}

export fn mf_keymap_unbind(km: ?*Keymap, action_id: u32) u32 {
    const k = km orelse return 0;
    return k.unbind(action_id);
}

export fn mf_keymap_cancel_pending(km: ?*Keymap) void {
    if (km) |k| k.cancelPending();
}

export fn mf_keymap_is_pending(km: ?*const Keymap, now_ms: u64) bool {
    const k = km orelse return false;
    return k.isPending(now_ms);
}

export fn mf_keymap_dispatch(
    km: ?*Keymap,
    active_context: ?[*:0]const u8,
    stroke: KeyStroke,
    now_ms: u64,
    out_action_id: ?*u32,
) DispatchResult {
    const k = km orelse return .no_match;
    return k.dispatch(cSpan(active_context), stroke, now_ms, out_action_id);
}

export fn mf_keymap_find_binding(
    km: ?*const Keymap,
    action_id: u32,
    active_context: ?[*:0]const u8,
) ?*const KeyBinding {
    const k = km orelse return null;
    return k.findBinding(action_id, cSpan(active_context));
}

export fn mf_keymap_format_stroke(stroke: KeyStroke, out_buf: ?[*]u8, cap: usize) usize {
    const dst = out_buf orelse return 0;
    if (cap == 0) return 0;
    return formatStroke(stroke, dst[0..cap]);
}

export fn mf_keymap_format_chord(
    first: KeyStroke,
    second: KeyStroke,
    has_second: bool,
    out_buf: ?[*]u8,
    cap: usize,
) usize {
    const dst = out_buf orelse return 0;
    if (cap == 0) return 0;
    return formatChord(first, second, has_second, dst[0..cap]);
}

// =========================================================================
// Zig Native Tests
// =========================================================================
const DiamondCtx = struct {
    a: SignalId,
    b: SignalId,
    c: SignalId,
    b_evals: u32 = 0,
    c_evals: u32 = 0,
    d_evals: u32 = 0,
    obs_hits: u32 = 0,
    last_d: i64 = 0,
    wake_count: u32 = 0,
};

fn computeB(store: *const SignalStore, _: SignalId, raw: ?*anyopaque) callconv(.c) SignalValue {
    const ctx: *DiamondCtx = @ptrCast(@alignCast(raw.?));
    ctx.b_evals += 1;
    const av = store.get(ctx.a).?.data.i64_val;
    return SignalValue.fromI64(av * 2);
}

fn computeC(store: *const SignalStore, _: SignalId, raw: ?*anyopaque) callconv(.c) SignalValue {
    const ctx: *DiamondCtx = @ptrCast(@alignCast(raw.?));
    ctx.c_evals += 1;
    const av = store.get(ctx.a).?.data.i64_val;
    return SignalValue.fromI64(av + 10);
}

fn computeD(store: *const SignalStore, _: SignalId, raw: ?*anyopaque) callconv(.c) SignalValue {
    const ctx: *DiamondCtx = @ptrCast(@alignCast(raw.?));
    ctx.d_evals += 1;
    const bv = store.get(ctx.b).?.data.i64_val;
    const cv = store.get(ctx.c).?.data.i64_val;
    return SignalValue.fromI64(bv + cv);
}

fn onDChanged(_: *SignalStore, _: SignalId, val: *const SignalValue, raw: ?*anyopaque) callconv(.c) void {
    const ctx: *DiamondCtx = @ptrCast(@alignCast(raw.?));
    ctx.obs_hits += 1;
    ctx.last_d = val.data.i64_val;
}

fn onWake(_: u64, raw: ?*anyopaque) callconv(.c) void {
    const ctx: *DiamondCtx = @ptrCast(@alignCast(raw.?));
    ctx.wake_count += 1;
}

test "Reactive SignalStore diamond dependency (glitch-free), cycle guard, generational handles & wake_cb" {
    var store: SignalStore = undefined;
    store.init();

    var ctx = DiamondCtx{
        .a = SignalId.INVALID,
        .b = SignalId.INVALID,
        .c = SignalId.INVALID,
    };
    store.setWakeCb(onWake, &ctx);

    const a = store.create(SignalValue.fromI64(5));
    ctx.a = a;
    const b = store.createComputed(computeB, &ctx);
    ctx.b = b;
    const c = store.createComputed(computeC, &ctx);
    ctx.c = c;
    const d = store.createComputed(computeD, &ctx);

    // Wire diamond: A -> B, A -> C, B -> D, C -> D
    try std.testing.expect(store.addDep(b, a));
    try std.testing.expect(store.addDep(c, a));
    try std.testing.expect(store.addDep(d, b));
    try std.testing.expect(store.addDep(d, c));

    // Cycle guards: D -> A and A -> A must be rejected!
    try std.testing.expect(!store.addDep(a, d));
    try std.testing.expect(!store.addDep(a, a));
    try std.testing.expect(!store.addDep(b, d));

    // Initial values: A=5, B=10, C=15, D=25
    try std.testing.expectEqual(@as(i64, 25), store.get(d).?.data.i64_val);

    // Subscribe to D
    const obs_h = store.subscribe(d, onDChanged, &ctx);
    try std.testing.expect(obs_h != OBSERVER_INVALID);

    // Reset eval counters after initial creation
    ctx.b_evals = 0;
    ctx.c_evals = 0;
    ctx.d_evals = 0;
    ctx.wake_count = 0;

    // Writing same value is a 0% CPU no-op (no wake, no dirty)
    try std.testing.expect(!store.set(a, SignalValue.fromI64(5)));
    try std.testing.expectEqual(@as(u32, 0), ctx.wake_count);
    try std.testing.expect(!store.hasDirty());

    // Mutate A to 10 -> B=20, C=20, D=40; each computed evaluates ONCE (glitch-free!)
    try std.testing.expect(store.set(a, SignalValue.fromI64(10)));
    try std.testing.expectEqual(@as(u32, 1), ctx.wake_count);
    try std.testing.expect(store.isDirty(d));

    const dispatched = store.flush();
    try std.testing.expectEqual(@as(u32, 1), dispatched);
    try std.testing.expectEqual(@as(u32, 1), ctx.b_evals);
    try std.testing.expectEqual(@as(u32, 1), ctx.c_evals);
    try std.testing.expectEqual(@as(u32, 1), ctx.d_evals);
    try std.testing.expectEqual(@as(u32, 1), ctx.obs_hits);
    try std.testing.expectEqual(@as(i64, 40), ctx.last_d);
    try std.testing.expect(!store.hasDirty());

    // Generational ABA protection
    try std.testing.expect(store.destroy(d));
    try std.testing.expect(!store.isValid(d));
    const reused = store.create(SignalValue.fromF32(3.5));
    try std.testing.expectEqual(d.index, reused.index);
    try std.testing.expect(d.gen != reused.gen);
    try std.testing.expect(!store.isValid(d));
    try std.testing.expectApproxEqAbs(@as(f32, 3.5), store.get(reused).?.data.f32_val, 1e-5);
}

test "Context-Scoped Chord Keymap: chords, timeouts, scope precedence & formatter" {
    var km: Keymap = undefined;
    km.init();

    const ACT_SAVE_ALL: u32 = 100;
    const ACT_GLOBAL_K: u32 = 101;
    const ACT_PALETTE_K: u32 = 102;
    const ACT_EDITOR_COMMENT: u32 = 103;
    const ACT_INSERT_ESC: u32 = 104;

    const cmd_k = KeyStroke{ .keycode = 'k', .modifiers = MOD_CMD };
    const cmd_s = KeyStroke{ .keycode = 'S', .modifiers = MOD_CMD };
    const cmd_c = KeyStroke{ .keycode = 'C', .modifiers = MOD_CMD };

    try std.testing.expect(km.bind("global", cmd_k, .{}, false, ACT_GLOBAL_K, "Global K"));
    try std.testing.expect(km.bind("global", cmd_k, cmd_s, true, ACT_SAVE_ALL, "Save All"));
    try std.testing.expect(km.bind("palette", cmd_k, .{}, false, ACT_PALETTE_K, "Palette Action"));
    try std.testing.expect(km.bind("editor", cmd_k, cmd_c, true, ACT_EDITOR_COMMENT, "Toggle Comment"));
    try std.testing.expect(km.bind("editor.insert", .{ .keycode = KEY_ESCAPE, .modifiers = MOD_NONE }, .{}, false, ACT_INSERT_ESC, "Exit Insert"));

    // 1. In "global", ⌘K starts chord (chord ties with single at equal scope -> enters pending), then ⌘S completes ACT_SAVE_ALL
    var act: u32 = 0;
    try std.testing.expectEqual(DispatchResult.pending_chord, km.dispatch("global", cmd_k, 1000, &act));
    try std.testing.expect(km.isPending(1500));
    try std.testing.expectEqual(DispatchResult.matched, km.dispatch("global", cmd_s, 1500, &act));
    try std.testing.expectEqual(ACT_SAVE_ALL, act);

    // 2. Chord timeout: after >1200ms, pending chord expires
    try std.testing.expectEqual(DispatchResult.pending_chord, km.dispatch("global", cmd_k, 2000, &act));
    try std.testing.expect(!km.isPending(3500));
    try std.testing.expectEqual(DispatchResult.no_match, km.dispatch("global", cmd_s, 3500, &act));

    // 3. Context precedence: "palette" single ⌘K overrides "global" chord ⌘K ⌘S!
    try std.testing.expectEqual(DispatchResult.matched, km.dispatch("palette", cmd_k, 4000, &act));
    try std.testing.expectEqual(ACT_PALETTE_K, act);

    // 4. Hierarchical dot-context: "editor.insert" inherits "editor" chord ⌘K ⌘C and has its own Esc
    try std.testing.expectEqual(DispatchResult.pending_chord, km.dispatch("editor.insert", cmd_k, 5000, &act));
    try std.testing.expectEqual(DispatchResult.matched, km.dispatch("editor.insert", cmd_c, 5200, &act));
    try std.testing.expectEqual(ACT_EDITOR_COMMENT, act);

    try std.testing.expectEqual(DispatchResult.matched, km.dispatch("editor.insert", .{ .keycode = KEY_ESCAPE, .modifiers = 0 }, 5300, &act));
    try std.testing.expectEqual(ACT_INSERT_ESC, act);

    // 5. Human-readable formatter
    var buf: [64]u8 = undefined;
    const len = formatChord(cmd_k, cmd_s, true, &buf);
    try std.testing.expectEqualStrings("⌘K ⌘S", buf[0..len]);

    const len2 = formatStroke(.{ .keycode = 'p', .modifiers = MOD_CTRL | MOD_SHIFT }, &buf);
    try std.testing.expectEqualStrings("⌃⇧P", buf[0..len2]);
}

test "Regression: invalid SignalKind sanitization, destroy observer handle reset & UTF-8 atomic format truncation" {
    var store: SignalStore = undefined;
    store.init();

    // Out-of-range C-ABI enum value must sanitize to .none without UB
    var bad_val: SignalValue = .{};
    bad_val.kind = @enumFromInt(999);
    const sid = store.create(bad_val);
    try std.testing.expect(store.isValid(sid));
    try std.testing.expectEqual(SignalKind.none, store.get(sid).?.kind);
    try std.testing.expect(!store.set(sid, bad_val)); // equal to .none -> no-op

    // Destroying a signal clears observer handle to OBSERVER_INVALID
    const dummyObs = struct {
        fn cb(_: *SignalStore, _: SignalId, _: *const SignalValue, _: ?*anyopaque) callconv(.c) void {}
    }.cb;
    const h = store.subscribe(sid, dummyObs, null);
    try std.testing.expect(h != OBSERVER_INVALID);
    try std.testing.expect(store.destroy(sid));
    try std.testing.expectEqual(OBSERVER_INVALID, store.observers[0].handle);

    // formatStroke & formatChord must emit valid UTF-8 and no trailing space across ALL small capacities 1..16
    const cmd_k = KeyStroke{ .keycode = 'K', .modifiers = MOD_CMD };
    const cmd_s = KeyStroke{ .keycode = 'S', .modifiers = MOD_CMD };
    var small: [16]u8 = undefined;
    for (1..16) |cap| {
        const n1 = formatStroke(cmd_k, small[0..cap]);
        try std.testing.expect(n1 < cap);
        try std.testing.expectEqual(@as(u8, 0), small[n1]);
        try std.testing.expect(std.unicode.utf8ValidateSlice(small[0..n1]));

        const n2 = formatChord(cmd_k, cmd_s, true, small[0..cap]);
        try std.testing.expect(n2 < cap);
        try std.testing.expectEqual(@as(u8, 0), small[n2]);
        try std.testing.expect(std.unicode.utf8ValidateSlice(small[0..n2]));
        if (n2 > 0) try std.testing.expect(small[n2 - 1] != ' ');
    }

    // C-ABI struct layout parity checks (must match _Static_assert in tests/test_flex_reactive.c)
    try std.testing.expectEqual(@as(usize, 4), @sizeOf(SignalId));
    try std.testing.expectEqual(@as(usize, 72), @sizeOf(SignalValue));
    try std.testing.expectEqual(@as(usize, 32), @sizeOf(SignalObserver));
    try std.testing.expectEqual(@as(usize, 4), @sizeOf(KeyStroke));
    try std.testing.expectEqual(@as(usize, 112), @sizeOf(KeyBinding));
}
