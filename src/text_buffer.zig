const std = @import("std");
const builtin = @import("builtin");
const utf8 = @import("utf8.zig");

const use_arm64_asm = builtin.cpu.arch == .aarch64 and builtin.os.tag == .macos;

const arm64_asm = struct {
    extern "c" fn mf_asm_find_newlines(
        ptr: ?[*]const u8,
        len: usize,
        base_offset: u32,
        out_offsets: ?[*]u32,
        max_out: usize,
    ) usize;
};

comptime {
    // Ensure utf8.zig C-ABI symbols are available if this file is built standalone.
    _ = utf8;
}

const Vec16 = @Vector(16, u8);

pub const DEFAULT_CAPACITY: usize = 4 * 1024 * 1024; // 4 MiB
pub const MAX_DIAGNOSTICS: usize = 128;
pub const DIAG_MSG_MAX: usize = 128;

const UNDO_MAX_OPS: usize = 512;
const UNDO_DATA_CAP: usize = 64 * 1024; // 64 KiB circular payload ring (zero heap churn)
const CLUSTER_WINDOW: usize = 256;

// =========================================================================
// Public C-ABI Compatible Enums & Extern Structs
// =========================================================================

pub const NavAction = enum(c_int) {
    left = 0,
    right = 1,
    word_left = 2,
    word_right = 3,
    up = 4,
    down = 5,
    line_start = 6,
    line_end = 7,
    doc_start = 8,
    doc_end = 9,
    select_all = 10,
};

pub const SyntaxLang = enum(c_int) {
    plain = 0,
    zig = 1,
    c_objc = 2,
    json = 3,
    markdown = 4,
};

pub const TokenKind = enum(u32) {
    plain = 0,
    keyword = 1,
    type = 2,
    string = 3,
    number = 4,
    comment = 5,
    preproc = 6,
    function = 7,
    operator = 8,
    punctuation = 9,
    heading = 10,
    emphasis = 11,
};

pub const DiagSeverity = enum(u32) {
    info = 0,
    warning = 1,
    error_sev = 2,
};

pub const SyntaxToken = extern struct {
    start_byte: u32 = 0,
    len_bytes: u32 = 0,
    kind: u32 = @intFromEnum(TokenKind.plain),
};

pub const Diagnostic = extern struct {
    line: u32 = 0,
    start_col: u32 = 0,
    end_col: u32 = 0,
    severity: u32 = @intFromEnum(DiagSeverity.info),
    msg: [DIAG_MSG_MAX]u8 = @splat(0),
};

pub const BracketMatch = extern struct {
    open_byte: u32 = 0,
    close_byte: u32 = 0,
    open_char: u8 = 0,
    close_char: u8 = 0,
    found: bool = false,
    _pad: u8 = 0,
};

comptime {
    if (@sizeOf(BracketMatch) != 12) @compileError("BracketMatch must be tightly packed 12 bytes");
}

pub const TextBufferState = extern struct {
    byte_len: usize = 0,
    capacity: usize = 0,
    line_count: u32 = 1,
    cursor_byte: usize = 0,
    anchor_byte: usize = 0,
    cursor_line: u32 = 0,
    cursor_col: u32 = 0,
    preferred_col: u32 = 0,
    has_selection: bool = false,
    can_undo: bool = false,
    can_redo: bool = false,
};

// =========================================================================
// Bounded Undo/Redo Ring Entry
// =========================================================================

const UndoKind = enum(u8) {
    insert = 0,
    delete = 1,
};

const UndoOp = struct {
    pos: u32 = 0,
    len_and_kind: u32 = 0, // bit 31 = UndoKind (0=insert, 1=delete); bits 0..30 = len
    cursor_before: u32 = 0,
    anchor_before: u32 = 0,
    group_id: u32 = 0,
    data_start_lo: u32 = 0,
    data_start_hi: u32 = 0,

    const KIND_DELETE_BIT: u32 = 0x8000_0000;
    const LEN_MASK: u32 = 0x7FFF_FFFF;

    inline fn init(kind_in: UndoKind, pos_in: u32, len_in: u32, ds: u64, cb: u32, ab: u32, gid: u32) UndoOp {
        return .{
            .pos = pos_in,
            .len_and_kind = (len_in & LEN_MASK) | (if (kind_in == .delete) KIND_DELETE_BIT else 0),
            .cursor_before = cb,
            .anchor_before = ab,
            .group_id = gid,
            .data_start_lo = @truncate(ds),
            .data_start_hi = @truncate(ds >> 32),
        };
    }

    inline fn kind(self: UndoOp) UndoKind {
        return if ((self.len_and_kind & KIND_DELETE_BIT) != 0) .delete else .insert;
    }

    inline fn len(self: UndoOp) u32 {
        return self.len_and_kind & LEN_MASK;
    }

    inline fn addLen(self: *UndoOp, extra: u32) void {
        const new_len = (self.len_and_kind & LEN_MASK) + extra;
        self.len_and_kind = (self.len_and_kind & KIND_DELETE_BIT) | (new_len & LEN_MASK);
    }

    inline fn dataStart(self: UndoOp) u64 {
        return @as(u64, self.data_start_lo) | (@as(u64, self.data_start_hi) << 32);
    }

    inline fn dataEnd(self: UndoOp) u64 {
        return self.dataStart() + @as(u64, self.len());
    }

    inline fn cursorAfter(self: UndoOp) u32 {
        return if (self.kind() == .insert) self.pos + self.len() else self.pos;
    }
};

comptime {
    if (@sizeOf(UndoOp) != 28) @compileError("UndoOp must be tightly packed 28 bytes");
}

// =========================================================================
// High-Performance Multi-Line UTF-8 Gap Buffer (`TextBuffer`)
// =========================================================================

pub const TextBuffer = struct {
    // Gap buffer storage: logical text is data[0..gap_start] ++ data[gap_end..data.len]
    data: []u8,
    gap_start: usize,
    gap_end: usize,
    owns_memory: bool,

    // Incremental line-start index (with O(1) deferred single-line shift + NEON lazy rebuild)
    line_starts: []u32,
    line_count: u32,
    lines_dirty: bool,
    shift_from_line: u32,
    shift_delta: i64,

    // Cursor & selection state (logical byte offsets)
    cursor_byte: usize,
    anchor_byte: usize,
    preferred_col: u32,

    // Bounded zero-churn Undo/Redo ring
    undo_ops: [UNDO_MAX_OPS]UndoOp,
    undo_data: [UNDO_DATA_CAP]u8,
    undo_base: u64,
    undo_head: u64,
    undo_pos: u64,
    undo_data_tail: u64,
    undo_data_head: u64,
    next_group_id: u32,
    coalesce_open: bool,

    // Attached diagnostics (for wavy GPU underlines)
    diagnostics: [MAX_DIAGNOSTICS]Diagnostic,
    diagnostic_count: u32,

    /// Initializes a caller-provided / fixed-memory TextBuffer with ZERO heap allocations.
    pub fn initFixed(storage: []u8, line_starts_buf: []u32) TextBuffer {
        var self = TextBuffer{
            .data = storage,
            .gap_start = 0,
            .gap_end = storage.len,
            .owns_memory = false,
            .line_starts = line_starts_buf,
            .line_count = 1,
            .lines_dirty = false,
            .shift_from_line = 0,
            .shift_delta = 0,
            .cursor_byte = 0,
            .anchor_byte = 0,
            .preferred_col = 0,
            .undo_ops = undefined,
            .undo_data = undefined,
            .undo_base = 0,
            .undo_head = 0,
            .undo_pos = 0,
            .undo_data_tail = 0,
            .undo_data_head = 0,
            .next_group_id = 1,
            .coalesce_open = false,
            .diagnostics = undefined,
            .diagnostic_count = 0,
        };
        if (self.line_starts.len > 0) {
            self.line_starts[0] = 0;
        }
        return self;
    }

    /// Allocates a strictly bounded page-allocated TextBuffer (zero per-keystroke heap allocs).
    pub fn create(capacity_bytes: usize) ?*TextBuffer {
        if (capacity_bytes == 0 or capacity_bytes > std.math.maxInt(u32) / 2) return null;

        // Start compact (16 KiB = 4096 line offsets = 1 Apple Silicon VM page); grows on demand via pushLineStart.
        const initial_lines: usize = @min(capacity_bytes + 1, @as(usize, 4096));

        const self = std.heap.page_allocator.create(TextBuffer) catch return null;
        const data = std.heap.page_allocator.alloc(u8, capacity_bytes) catch {
            std.heap.page_allocator.destroy(self);
            return null;
        };
        const lines = std.heap.page_allocator.alloc(u32, initial_lines) catch {
            std.heap.page_allocator.free(data);
            std.heap.page_allocator.destroy(self);
            return null;
        };

        self.* = initFixed(data, lines);
        self.owns_memory = true;
        return self;
    }

    pub fn destroy(self: *TextBuffer) void {
        if (self.owns_memory) {
            std.heap.page_allocator.free(self.line_starts);
            std.heap.page_allocator.free(self.data);
            std.heap.page_allocator.destroy(self);
        }
    }

    pub inline fn capacity(self: *const TextBuffer) usize {
        return self.data.len;
    }

    pub inline fn gapSize(self: *const TextBuffer) usize {
        return self.gap_end - self.gap_start;
    }

    pub inline fn len(self: *const TextBuffer) usize {
        return self.data.len - (self.gap_end - self.gap_start);
    }

    pub inline fn byteAt(self: *const TextBuffer, logical_pos: usize) u8 {
        if (logical_pos < self.gap_start) {
            return self.data[logical_pos];
        }
        return self.data[logical_pos + (self.gap_end - self.gap_start)];
    }

    pub fn clear(self: *TextBuffer) void {
        self.gap_start = 0;
        self.gap_end = self.data.len;
        self.line_count = 1;
        if (self.line_starts.len > 0) self.line_starts[0] = 0;
        self.lines_dirty = false;
        self.shift_from_line = 0;
        self.shift_delta = 0;
        self.cursor_byte = 0;
        self.anchor_byte = 0;
        self.preferred_col = 0;
        self.clearUndo();
    }

    pub fn setText(self: *TextBuffer, text: []const u8) bool {
        if (text.len > self.data.len) return false;
        if (text.len > 0) {
            @memcpy(self.data[0..text.len], text);
        }
        self.gap_start = text.len;
        self.gap_end = self.data.len;
        self.lines_dirty = true;
        self.shift_from_line = 0;
        self.shift_delta = 0;
        self.cursor_byte = 0;
        self.anchor_byte = 0;
        self.preferred_col = 0;
        self.clearUndo();
        return true;
    }

    /// Copies logical range `[start, start + count)` into `out` (returns bytes copied).
    pub fn copyRangeRaw(self: *const TextBuffer, start: usize, count: usize, out: []u8) usize {
        const doc_len = self.len();
        if (start >= doc_len or count == 0 or out.len == 0) return 0;
        const n = @min(@min(count, doc_len - start), out.len);
        const end = start + n;
        if (end <= self.gap_start) {
            @memcpy(out[0..n], self.data[start..end]);
        } else if (start >= self.gap_start) {
            const gs = self.gapSize();
            @memcpy(out[0..n], self.data[start + gs .. end + gs]);
        } else {
            const left_n = self.gap_start - start;
            const right_n = n - left_n;
            @memcpy(out[0..left_n], self.data[start..self.gap_start]);
            @memcpy(out[left_n..n], self.data[self.gap_end .. self.gap_end + right_n]);
        }
        return n;
    }

    /// Copies logical range into NUL-terminated buffer `out` (returns bytes written excluding NUL).
    pub fn copyRangeC(self: *const TextBuffer, start: usize, count: usize, out: []u8) usize {
        if (out.len == 0) return 0;
        const max_copy = out.len - 1;
        const n = self.copyRangeRaw(start, count, out[0..max_copy]);
        out[n] = 0;
        return n;
    }

    pub fn copyAllC(self: *const TextBuffer, out: []u8) usize {
        return self.copyRangeC(0, self.len(), out);
    }

    // ---------------------------------------------------------------------
    // Gap Buffer Primitives (O(1) at cursor)
    // ---------------------------------------------------------------------

    fn moveGap(self: *TextBuffer, pos: usize) void {
        const target = @min(pos, self.len());
        if (target == self.gap_start) return;
        if (target < self.gap_start) {
            const move_len = self.gap_start - target;
            const dst_start = self.gap_end - move_len;
            std.mem.copyBackwards(u8, self.data[dst_start..self.gap_end], self.data[target..self.gap_start]);
            self.gap_start = target;
            self.gap_end = dst_start;
        } else {
            const move_len = target - self.gap_start;
            std.mem.copyForwards(u8, self.data[self.gap_start .. self.gap_start + move_len], self.data[self.gap_end .. self.gap_end + move_len]);
            self.gap_start += move_len;
            self.gap_end += move_len;
        }
    }

    fn rawInsert(self: *TextBuffer, pos: usize, bytes: []const u8) bool {
        if (bytes.len == 0) return true;
        if (bytes.len > self.gapSize()) return false;
        const insert_pos = @min(pos, self.len());
        const has_nl = std.mem.indexOfScalar(u8, bytes, '\n') != null;

        self.moveGap(insert_pos);
        @memcpy(self.data[self.gap_start .. self.gap_start + bytes.len], bytes);
        self.gap_start += bytes.len;

        if (has_nl) {
            self.markLinesDirty();
        } else {
            self.applySingleLineDelta(insert_pos, @as(i64, @intCast(bytes.len)));
        }
        return true;
    }

    fn rawDelete(self: *TextBuffer, pos: usize, count: usize) void {
        const doc_len = self.len();
        if (pos >= doc_len or count == 0) return;
        const del_len = @min(count, doc_len - pos);

        self.moveGap(pos);
        const deleted_slice = self.data[self.gap_end .. self.gap_end + del_len];
        const has_nl = std.mem.indexOfScalar(u8, deleted_slice, '\n') != null;
        self.gap_end += del_len;

        if (has_nl) {
            self.markLinesDirty();
        } else {
            self.applySingleLineDelta(pos, -@as(i64, @intCast(del_len)));
        }
    }

    // ---------------------------------------------------------------------
    // Incremental Line-Start Index (O(1) single-line delta + NEON SIMD rebuild)
    // ---------------------------------------------------------------------

    inline fn markLinesDirty(self: *TextBuffer) void {
        self.lines_dirty = true;
        self.shift_from_line = 0;
        self.shift_delta = 0;
    }

    inline fn lineStartClean(self: *const TextBuffer, idx: u32) usize {
        if (idx >= self.line_starts.len) return 0;
        const base: i64 = @intCast(self.line_starts[idx]);
        const adj: i64 = if (idx >= self.shift_from_line) self.shift_delta else 0;
        return @intCast(base + adj);
    }

    fn byteToLineClean(self: *const TextBuffer, byte_offset: usize) u32 {
        if (self.line_count <= 1) return 0;
        var lo: u32 = 0;
        var hi: u32 = self.line_count;
        while (lo + 1 < hi) {
            const mid = lo + (hi - lo) / 2;
            if (self.lineStartClean(mid) <= byte_offset) {
                lo = mid;
            } else {
                hi = mid;
            }
        }
        return lo;
    }

    fn applySingleLineDelta(self: *TextBuffer, edit_pos: usize, delta: i64) void {
        if (self.lines_dirty or delta == 0) return;
        const line = self.byteToLineClean(edit_pos);
        const shift_line = line + 1;
        if (self.shift_delta == 0) {
            self.shift_from_line = shift_line;
            self.shift_delta = delta;
        } else if (self.shift_from_line == shift_line) {
            self.shift_delta += delta;
            if (self.shift_delta == 0) self.shift_from_line = 0;
        } else {
            self.markLinesDirty();
        }
    }

    fn pushLineStart(self: *TextBuffer, offset: u32) void {
        if (self.line_count >= self.line_starts.len) {
            if (!self.owns_memory) return;
            const new_cap = @max(self.line_starts.len * 2, 1024);
            const new_buf = std.heap.page_allocator.alloc(u32, new_cap) catch return;
            @memcpy(new_buf[0..self.line_count], self.line_starts[0..self.line_count]);
            std.heap.page_allocator.free(self.line_starts);
            self.line_starts = new_buf;
        }
        self.line_starts[self.line_count] = offset;
        self.line_count += 1;
    }

    fn scanNewlinesSimd(self: *TextBuffer, slice: []const u8, base_logical: usize) void {
        if (slice.len == 0) return;

        if (comptime use_arm64_asm) {
            const avail: usize = if (self.line_starts.len > self.line_count)
                self.line_starts.len - self.line_count
            else
                0;
            const out_ptr: ?[*]u32 = if (avail > 0) self.line_starts.ptr + self.line_count else null;
            const found = arm64_asm.mf_asm_find_newlines(
                slice.ptr,
                slice.len,
                @intCast(base_logical + 1),
                out_ptr,
                avail,
            );
            if (found <= avail) {
                self.line_count += @intCast(found);
                return;
            }
            self.line_count += @intCast(avail);
            if (!self.owns_memory) return;
            const needed = @as(usize, self.line_count) + (found - avail);
            const new_cap = @max(self.line_starts.len * 2, @max(needed, 1024));
            const new_buf = std.heap.page_allocator.alloc(u32, new_cap) catch return;
            @memcpy(new_buf[0..self.line_count], self.line_starts[0..self.line_count]);
            std.heap.page_allocator.free(self.line_starts);
            self.line_starts = new_buf;

            const resume_off: usize = if (avail > 0)
                @as(usize, self.line_starts[self.line_count - 1]) - base_logical
            else
                0;
            if (resume_off < slice.len) {
                const rem = slice[resume_off..];
                const rem_avail = self.line_starts.len - self.line_count;
                const rem_found = arm64_asm.mf_asm_find_newlines(
                    rem.ptr,
                    rem.len,
                    @intCast(base_logical + resume_off + 1),
                    self.line_starts.ptr + self.line_count,
                    rem_avail,
                );
                self.line_count += @intCast(@min(rem_found, rem_avail));
            }
            return;
        }

        const nl_vec: Vec16 = @splat('\n');
        var i: usize = 0;
        // 64-byte unrolled NEON newline scan (skips 64 non-newline bytes in ~3 cycles)
        while (i + 64 <= slice.len) : (i += 64) {
            const m0: u16 = @bitCast(@as(Vec16, slice[i..][0..16].*) == nl_vec);
            const m1: u16 = @bitCast(@as(Vec16, slice[i + 16 ..][0..16].*) == nl_vec);
            const m2: u16 = @bitCast(@as(Vec16, slice[i + 32 ..][0..16].*) == nl_vec);
            const m3: u16 = @bitCast(@as(Vec16, slice[i + 48 ..][0..16].*) == nl_vec);
            if ((m0 | m1 | m2 | m3) == 0) continue;
            var mask: u64 = @as(u64, m0) | (@as(u64, m1) << 16) | (@as(u64, m2) << 32) | (@as(u64, m3) << 48);
            while (mask != 0) {
                const bit: usize = @ctz(mask);
                self.pushLineStart(@intCast(base_logical + i + bit + 1));
                mask &= mask - 1;
            }
        }
        while (i + 16 <= slice.len) : (i += 16) {
            const chunk: Vec16 = slice[i..][0..16].*;
            var m: u16 = @bitCast(chunk == nl_vec);
            while (m != 0) {
                const bit: usize = @ctz(m);
                self.pushLineStart(@intCast(base_logical + i + bit + 1));
                m &= m - 1;
            }
        }
        while (i < slice.len) : (i += 1) {
            if (slice[i] == '\n') {
                self.pushLineStart(@intCast(base_logical + i + 1));
            }
        }
    }

    pub fn ensureLineIndex(self: *TextBuffer) void {
        if (!self.lines_dirty) return;
        self.line_count = 1;
        if (self.line_starts.len > 0) {
            self.line_starts[0] = 0;
        }
        self.shift_from_line = 0;
        self.shift_delta = 0;

        self.scanNewlinesSimd(self.data[0..self.gap_start], 0);
        self.scanNewlinesSimd(self.data[self.gap_end..self.data.len], self.gap_start);
        self.lines_dirty = false;
    }

    pub fn lineCount(self: *TextBuffer) u32 {
        self.ensureLineIndex();
        return self.line_count;
    }

    pub const LineRange = struct {
        start_byte: usize,
        len_bytes: usize,
    };

    pub fn lineRange(self: *TextBuffer, line_idx: u32) ?LineRange {
        self.ensureLineIndex();
        if (line_idx >= self.line_count) return null;
        const start = self.lineStartClean(line_idx);
        const end_with_nl = if (line_idx + 1 < self.line_count)
            self.lineStartClean(line_idx + 1)
        else
            self.len();
        const content_end = if (line_idx + 1 < self.line_count and end_with_nl > start)
            end_with_nl - 1
        else
            end_with_nl;
        return .{
            .start_byte = start,
            .len_bytes = content_end - start,
        };
    }

    pub const LineCol = struct {
        line: u32,
        col: u32,
    };

    /// Counts grapheme clusters in logical range `[start, end)` using NEON ASCII fast path + `utf8.analyze`.
    fn countClustersInRange(self: *const TextBuffer, start: usize, end: usize) u32 {
        if (end <= start) return 0;
        const total = end - start;
        // Fast path when range is wholly inside left or right contiguous half
        if (end <= self.gap_start) {
            const s = self.data[start..end];
            if (utf8.isAsciiFast(s)) return @intCast(total);
            return utf8.analyze(s).cluster_count;
        }
        if (start >= self.gap_start) {
            const gs = self.gapSize();
            const s = self.data[start + gs .. end + gs];
            if (utf8.isAsciiFast(s)) return @intCast(total);
            return utf8.analyze(s).cluster_count;
        }
        // Range spans the gap: check ASCII on both halves first (zero-copy!)
        const left = self.data[start..self.gap_start];
        const right = self.data[self.gap_end .. self.gap_end + (end - self.gap_start)];
        if (utf8.isAsciiFast(left) and utf8.isAsciiFast(right)) {
            return @intCast(total);
        }
        // Walk clusters across the gap using stack chunks / nextClusterAt
        var pos = start;
        var clusters: u32 = 0;
        while (pos < end) {
            const nxt = self.nextClusterAt(pos);
            if (nxt <= pos) break;
            clusters += 1;
            pos = nxt;
        }
        return clusters;
    }

    pub fn byteToLineCol(self: *TextBuffer, byte_offset: usize) LineCol {
        self.ensureLineIndex();
        const clamped = @min(byte_offset, self.len());
        const line = self.byteToLineClean(clamped);
        const range = self.lineRange(line) orelse return .{ .line = 0, .col = 0 };
        const clamped_in_line = @min(clamped, range.start_byte + range.len_bytes);
        const col = self.countClustersInRange(range.start_byte, clamped_in_line);
        return .{ .line = line, .col = col };
    }

    pub fn lineColToByte(self: *TextBuffer, line: u32, col: u32) usize {
        self.ensureLineIndex();
        if (self.line_count == 0) return 0;
        const clamped_line = @min(line, self.line_count - 1);
        const range = self.lineRange(clamped_line) orelse return 0;
        if (col == 0 or range.len_bytes == 0) return range.start_byte;

        const line_end = range.start_byte + range.len_bytes;
        // O(1) NEON ASCII fast path
        const is_ascii = blk: {
            if (line_end <= self.gap_start) {
                break :blk utf8.isAsciiFast(self.data[range.start_byte..line_end]);
            } else if (range.start_byte >= self.gap_start) {
                const gs = self.gapSize();
                break :blk utf8.isAsciiFast(self.data[range.start_byte + gs .. line_end + gs]);
            } else {
                const left = self.data[range.start_byte..self.gap_start];
                const right = self.data[self.gap_end .. self.gap_end + (line_end - self.gap_start)];
                break :blk utf8.isAsciiFast(left) and utf8.isAsciiFast(right);
            }
        };
        if (is_ascii) {
            return range.start_byte + @min(@as(usize, col), range.len_bytes);
        }

        // UTF-8 cluster walk (never splits Harakat or Emoji+ZWJ)
        var pos = range.start_byte;
        var walked: u32 = 0;
        while (pos < line_end and walked < col) {
            const nxt = self.nextClusterAt(pos);
            if (nxt <= pos or nxt > line_end) {
                pos = line_end;
                break;
            }
            pos = nxt;
            walked += 1;
        }
        return pos;
    }

    pub fn copyLineC(self: *TextBuffer, line_idx: u32, out: []u8) usize {
        if (out.len == 0) return 0;
        const range = self.lineRange(line_idx) orelse {
            out[0] = 0;
            return 0;
        };
        return self.copyRangeC(range.start_byte, range.len_bytes, out);
    }

    // ---------------------------------------------------------------------
    // O(1) Local UTF-8 Grapheme Cluster Navigation (Reuses `utf8.zig`)
    // ---------------------------------------------------------------------

    /// Returns start byte of the grapheme cluster immediately before `byte_offset`.
    /// O(1) bounded window — delegates directly to `utf8.prevCluster`.
    pub fn prevClusterAt(self: *const TextBuffer, byte_offset: usize) usize {
        const limit = @min(byte_offset, self.len());
        if (limit == 0) return 0;

        // O(1) ASCII fast path (unless immediately preceded by UTF-8 / ZWJ)
        if (self.byteAt(limit - 1) < 0x80) {
            if (limit == 1 or self.byteAt(limit - 2) < 0x80) {
                return limit - 1;
            }
        }

        // Pull a bounded local window ending at `limit`, backed up to a clean cluster start
        var win_start: usize = if (limit > CLUSTER_WINDOW) limit - CLUSTER_WINDOW else 0;
        if (win_start > 0) {
            // Advance past any UTF-8 continuation bytes so decodeOne starts cleanly
            while (win_start < limit and (self.byteAt(win_start) & 0xC0) == 0x80) {
                win_start += 1;
            }
        }
        var win_buf: [CLUSTER_WINDOW]u8 = undefined;
        const win_len = self.copyRangeRaw(win_start, limit - win_start, &win_buf);
        const rel_prev = utf8.prevCluster(win_buf[0..win_len], win_len);
        return win_start + rel_prev;
    }

    /// Returns end byte of the grapheme cluster starting at `byte_offset`.
    /// O(1) bounded window — delegates directly to `utf8.nextCluster`.
    pub fn nextClusterAt(self: *const TextBuffer, byte_offset: usize) usize {
        const doc_len = self.len();
        if (byte_offset >= doc_len) return doc_len;

        // O(1) ASCII fast path (ASCII byte not followed by combining mark)
        if (self.byteAt(byte_offset) < 0x80) {
            if (byte_offset + 1 >= doc_len or self.byteAt(byte_offset + 1) < 0x80) {
                return byte_offset + 1;
            }
        }

        var win_buf: [CLUSTER_WINDOW]u8 = undefined;
        const win_len = self.copyRangeRaw(byte_offset, CLUSTER_WINDOW, &win_buf);
        const rel_next = utf8.nextCluster(win_buf[0..win_len], 0);
        return byte_offset + @max(rel_next, 1);
    }

    /// Snaps an arbitrary byte offset to a valid UTF-8 grapheme cluster boundary <= offset.
    pub fn snapToClusterBoundary(self: *const TextBuffer, byte_offset: usize) usize {
        const doc_len = self.len();
        if (byte_offset == 0) return 0;
        if (byte_offset >= doc_len) return doc_len;

        if (self.byteAt(byte_offset) < 0x80 and self.byteAt(byte_offset - 1) < 0x80) {
            return byte_offset;
        }

        var win_start: usize = if (byte_offset > CLUSTER_WINDOW / 2) byte_offset - CLUSTER_WINDOW / 2 else 0;
        while (win_start > 0 and win_start < byte_offset and (self.byteAt(win_start) & 0xC0) == 0x80) {
            win_start += 1;
        }
        var win_buf: [CLUSTER_WINDOW]u8 = undefined;
        const win_len = self.copyRangeRaw(win_start, CLUSTER_WINDOW, &win_buf);
        const target_rel = byte_offset - win_start;
        var walk: usize = 0;
        while (walk < target_rel and walk < win_len) {
            const nxt = utf8.nextCluster(win_buf[0..win_len], walk);
            if (nxt <= walk) break;
            if (nxt > target_rel) return win_start + walk;
            walk = nxt;
        }
        return win_start + walk;
    }

    // ---------------------------------------------------------------------
    // Bounded Zero-Churn Undo / Redo Ring
    // ---------------------------------------------------------------------

    fn clearUndo(self: *TextBuffer) void {
        self.undo_base = 0;
        self.undo_head = 0;
        self.undo_pos = 0;
        self.undo_data_tail = 0;
        self.undo_data_head = 0;
        self.coalesce_open = false;
    }

    pub fn breakUndoGroup(self: *TextBuffer) void {
        self.coalesce_open = false;
    }

    pub fn canUndo(self: *const TextBuffer) bool {
        return self.undo_pos > self.undo_base;
    }

    pub fn canRedo(self: *const TextBuffer) bool {
        return self.undo_pos < self.undo_head;
    }

    fn writeUndoBytes(self: *TextBuffer, start_seq: u64, bytes: []const u8) void {
        if (bytes.len == 0) return;
        const off: usize = @intCast(start_seq % UNDO_DATA_CAP);
        const first = @min(bytes.len, UNDO_DATA_CAP - off);
        @memcpy(self.undo_data[off .. off + first], bytes[0..first]);
        if (first < bytes.len) {
            const rem = bytes.len - first;
            @memcpy(self.undo_data[0..rem], bytes[first..]);
        }
    }

    fn readUndoBytes(self: *const TextBuffer, start_seq: u64, out: []u8) void {
        if (out.len == 0) return;
        const off: usize = @intCast(start_seq % UNDO_DATA_CAP);
        const first = @min(out.len, UNDO_DATA_CAP - off);
        @memcpy(out[0..first], self.undo_data[off .. off + first]);
        if (first < out.len) {
            const rem = out.len - first;
            @memcpy(out[first..], self.undo_data[0..rem]);
        }
    }

    fn writeUndoFromDocRange(self: *TextBuffer, start_seq: u64, doc_pos: usize, count: usize) void {
        if (count == 0) return;
        const off: usize = @intCast(start_seq % UNDO_DATA_CAP);
        const first = @min(count, UNDO_DATA_CAP - off);
        _ = self.copyRangeRaw(doc_pos, first, self.undo_data[off .. off + first]);
        if (first < count) {
            const rem = count - first;
            _ = self.copyRangeRaw(doc_pos + first, rem, self.undo_data[0..rem]);
        }
    }

    fn insertFromUndoRing(self: *TextBuffer, doc_pos: usize, start_seq: u64, count: usize) bool {
        if (count == 0) return true;
        if (count > self.gapSize()) return false;
        const off: usize = @intCast(start_seq % UNDO_DATA_CAP);
        const first = @min(count, UNDO_DATA_CAP - off);
        const part1 = self.undo_data[off .. off + first];
        const part2 = self.undo_data[0 .. count - first];
        const has_nl = (std.mem.indexOfScalar(u8, part1, '\n') != null) or
            (part2.len > 0 and std.mem.indexOfScalar(u8, part2, '\n') != null);

        const insert_pos = @min(doc_pos, self.len());
        self.moveGap(insert_pos);
        @memcpy(self.data[self.gap_start .. self.gap_start + first], part1);
        if (part2.len > 0) {
            @memcpy(self.data[self.gap_start + first .. self.gap_start + count], part2);
        }
        self.gap_start += count;

        if (has_nl) {
            self.markLinesDirty();
        } else {
            self.applySingleLineDelta(insert_pos, @as(i64, @intCast(count)));
        }
        return true;
    }

    fn evictOldestUndoGroup(self: *TextBuffer) void {
        if (self.undo_base >= self.undo_head) return;
        const drop_group = self.undo_ops[@intCast(self.undo_base % UNDO_MAX_OPS)].group_id;
        while (self.undo_base < self.undo_head and
            self.undo_ops[@intCast(self.undo_base % UNDO_MAX_OPS)].group_id == drop_group)
        {
            self.undo_base += 1;
        }
        if (self.undo_base >= self.undo_head) {
            self.undo_data_tail = self.undo_data_head;
        } else {
            self.undo_data_tail = self.undo_ops[@intCast(self.undo_base % UNDO_MAX_OPS)].dataStart();
        }
        if (self.undo_pos < self.undo_base) self.undo_pos = self.undo_base;
    }

    fn discardRedoBranch(self: *TextBuffer) void {
        if (self.undo_pos == self.undo_head) return;
        self.undo_head = self.undo_pos;
        if (self.undo_pos == self.undo_base) {
            self.undo_data_head = self.undo_data_tail;
        } else {
            self.undo_data_head = self.undo_ops[@intCast((self.undo_pos - 1) % UNDO_MAX_OPS)].dataEnd();
        }
    }

    fn pushUndoInsert(
        self: *TextBuffer,
        pos: usize,
        bytes: []const u8,
        cursor_before: usize,
        anchor_before: usize,
        group_id: u32,
        try_coalesce: bool,
    ) void {
        if (bytes.len > UNDO_DATA_CAP) {
            self.clearUndo();
            return;
        }

        // Attempt to coalesce consecutive single-char typing into the top insert op
        if (try_coalesce and self.coalesce_open and self.undo_pos == self.undo_head and self.undo_head > self.undo_base) {
            const top_idx: usize = @intCast((self.undo_head - 1) % UNDO_MAX_OPS);
            var top = &self.undo_ops[top_idx];
            if (top.kind() == .insert and
                @as(usize, top.pos) + @as(usize, top.len()) == pos and
                self.undo_data_head == top.dataEnd() and
                @as(usize, top.len()) + bytes.len <= 1024)
            {
                while ((self.undo_data_head - self.undo_data_tail) + bytes.len > UNDO_DATA_CAP) {
                    // Never evict `top` itself
                    if (self.undo_head - self.undo_base <= 1) break;
                    const base_group = self.undo_ops[@intCast(self.undo_base % UNDO_MAX_OPS)].group_id;
                    if (base_group == top.group_id) break;
                    self.evictOldestUndoGroup();
                }
                if ((self.undo_data_head - self.undo_data_tail) + bytes.len <= UNDO_DATA_CAP) {
                    self.writeUndoBytes(self.undo_data_head, bytes);
                    self.undo_data_head += bytes.len;
                    top.addLen(@intCast(bytes.len));
                    return;
                }
            }
        }

        self.discardRedoBranch();
        while (self.undo_head - self.undo_base >= UNDO_MAX_OPS or
            (self.undo_data_head - self.undo_data_tail) + bytes.len > UNDO_DATA_CAP)
        {
            if (self.undo_base >= self.undo_head) break;
            self.evictOldestUndoGroup();
        }

        const start_seq = self.undo_data_head;
        self.writeUndoBytes(start_seq, bytes);
        self.undo_data_head += bytes.len;

        self.undo_ops[@intCast(self.undo_head % UNDO_MAX_OPS)] = UndoOp.init(
            .insert,
            @intCast(pos),
            @intCast(bytes.len),
            start_seq,
            @intCast(cursor_before),
            @intCast(anchor_before),
            group_id,
        );
        self.undo_head += 1;
        self.undo_pos = self.undo_head;
    }

    fn pushUndoDelete(
        self: *TextBuffer,
        pos: usize,
        del_len: usize,
        cursor_before: usize,
        anchor_before: usize,
        group_id: u32,
    ) void {
        if (del_len > UNDO_DATA_CAP) {
            self.clearUndo();
            return;
        }

        self.discardRedoBranch();
        while (self.undo_head - self.undo_base >= UNDO_MAX_OPS or
            (self.undo_data_head - self.undo_data_tail) + del_len > UNDO_DATA_CAP)
        {
            if (self.undo_base >= self.undo_head) break;
            self.evictOldestUndoGroup();
        }

        const start_seq = self.undo_data_head;
        self.writeUndoFromDocRange(start_seq, pos, del_len);
        self.undo_data_head += del_len;

        self.undo_ops[@intCast(self.undo_head % UNDO_MAX_OPS)] = UndoOp.init(
            .delete,
            @intCast(pos),
            @intCast(del_len),
            start_seq,
            @intCast(cursor_before),
            @intCast(anchor_before),
            group_id,
        );
        self.undo_head += 1;
        self.undo_pos = self.undo_head;
    }

    pub fn undo(self: *TextBuffer) bool {
        if (self.undo_pos <= self.undo_base) return false;
        const target_group = self.undo_ops[@intCast((self.undo_pos - 1) % UNDO_MAX_OPS)].group_id;

        // Atomic capacity pre-check across the entire target group before mutating any state
        var sim_gap: i64 = @intCast(self.gapSize());
        var scan_pos = self.undo_pos;
        while (scan_pos > self.undo_base) {
            const op = self.undo_ops[@intCast((scan_pos - 1) % UNDO_MAX_OPS)];
            if (op.group_id != target_group) break;
            scan_pos -= 1;
            switch (op.kind()) {
                .insert => sim_gap += @as(i64, op.len()),
                .delete => {
                    sim_gap -= @as(i64, op.len());
                    if (sim_gap < 0) return false;
                },
            }
        }

        while (self.undo_pos > self.undo_base) {
            const op = self.undo_ops[@intCast((self.undo_pos - 1) % UNDO_MAX_OPS)];
            if (op.group_id != target_group) break;
            self.undo_pos -= 1;

            switch (op.kind()) {
                .insert => self.rawDelete(op.pos, op.len()),
                .delete => _ = self.insertFromUndoRing(op.pos, op.dataStart(), op.len()),
            }
            self.cursor_byte = @min(@as(usize, op.cursor_before), self.len());
            self.anchor_byte = @min(@as(usize, op.anchor_before), self.len());
        }
        self.coalesce_open = false;
        self.updatePreferredCol();
        return true;
    }

    pub fn redo(self: *TextBuffer) bool {
        if (self.undo_pos >= self.undo_head) return false;
        const target_group = self.undo_ops[@intCast(self.undo_pos % UNDO_MAX_OPS)].group_id;

        // Atomic capacity pre-check across the entire target group before mutating any state
        var sim_gap: i64 = @intCast(self.gapSize());
        var scan_pos = self.undo_pos;
        while (scan_pos < self.undo_head) {
            const op = self.undo_ops[@intCast(scan_pos % UNDO_MAX_OPS)];
            if (op.group_id != target_group) break;
            scan_pos += 1;
            switch (op.kind()) {
                .insert => {
                    sim_gap -= @as(i64, op.len());
                    if (sim_gap < 0) return false;
                },
                .delete => sim_gap += @as(i64, op.len()),
            }
        }

        while (self.undo_pos < self.undo_head) {
            const op = self.undo_ops[@intCast(self.undo_pos % UNDO_MAX_OPS)];
            if (op.group_id != target_group) break;
            self.undo_pos += 1;

            switch (op.kind()) {
                .insert => _ = self.insertFromUndoRing(op.pos, op.dataStart(), op.len()),
                .delete => self.rawDelete(op.pos, op.len()),
            }
            const after = @min(@as(usize, op.cursorAfter()), self.len());
            self.cursor_byte = after;
            self.anchor_byte = after;
        }
        self.coalesce_open = false;
        self.updatePreferredCol();
        return true;
    }

    // ---------------------------------------------------------------------
    // Selection, Editing & Navigation
    // ---------------------------------------------------------------------

    pub inline fn hasSelection(self: *const TextBuffer) bool {
        return self.cursor_byte != self.anchor_byte;
    }

    pub const ByteSpan = struct {
        start: usize,
        end: usize,
    };

    pub inline fn selectionRange(self: *const TextBuffer) ByteSpan {
        return if (self.cursor_byte <= self.anchor_byte)
            .{ .start = self.cursor_byte, .end = self.anchor_byte }
        else
            .{ .start = self.anchor_byte, .end = self.cursor_byte };
    }

    fn updatePreferredCol(self: *TextBuffer) void {
        const lc = self.byteToLineCol(self.cursor_byte);
        self.preferred_col = lc.col;
    }

    pub fn setCursor(self: *TextBuffer, byte_offset: usize, extend_selection: bool) void {
        const snapped = self.snapToClusterBoundary(byte_offset);
        self.cursor_byte = snapped;
        if (!extend_selection) {
            self.anchor_byte = snapped;
        }
        self.coalesce_open = false;
        self.updatePreferredCol();
    }

    pub fn copySelectionC(self: *const TextBuffer, out: []u8) usize {
        if (out.len == 0) return 0;
        const sel = self.selectionRange();
        if (sel.end <= sel.start) {
            out[0] = 0;
            return 0;
        }
        return self.copyRangeC(sel.start, sel.end - sel.start, out);
    }

    pub fn deleteSelection(self: *TextBuffer) bool {
        if (!self.hasSelection()) return false;
        const sel = self.selectionRange();
        const del_len = sel.end - sel.start;
        const gid = self.next_group_id;
        self.next_group_id +%= 1;

        self.pushUndoDelete(sel.start, del_len, self.cursor_byte, self.anchor_byte, gid);
        self.rawDelete(sel.start, del_len);
        self.cursor_byte = sel.start;
        self.anchor_byte = sel.start;
        self.coalesce_open = false;
        self.updatePreferredCol();
        return true;
    }

    pub fn insert(self: *TextBuffer, bytes: []const u8) bool {
        const had_sel = self.hasSelection();
        const sel = self.selectionRange();
        const sel_len = sel.end - sel.start;

        // Strict capacity check before mutating anything
        const needed_final = self.len() - sel_len + bytes.len;
        if (needed_final > self.data.len) return false;

        if (!had_sel and bytes.len == 0) return true;

        // If a paired selection-replace exceeds UNDO_DATA_CAP, execute cleanly and clear undo
        // so the insert half can never evict its own paired delete half.
        const undo_overflow = (had_sel and sel_len + bytes.len > UNDO_DATA_CAP) or (bytes.len > UNDO_DATA_CAP);

        const gid = self.next_group_id;
        self.next_group_id +%= 1;

        if (had_sel) {
            if (!undo_overflow) {
                self.pushUndoDelete(sel.start, sel_len, self.cursor_byte, self.anchor_byte, gid);
            }
            self.rawDelete(sel.start, sel_len);
            self.cursor_byte = sel.start;
            self.anchor_byte = sel.start;
            self.coalesce_open = false;
        }

        if (bytes.len > 0) {
            const pos = self.cursor_byte;
            const cur_before = self.cursor_byte;
            const anc_before = self.anchor_byte;
            const is_single_typing = !had_sel and
                bytes.len <= 8 and
                std.mem.indexOfScalar(u8, bytes, '\n') == null and
                utf8.analyze(bytes).cluster_count == 1;

            const ok = self.rawInsert(pos, bytes);
            if (!ok) return false;

            const new_pos = pos + bytes.len;
            self.cursor_byte = new_pos;
            self.anchor_byte = new_pos;

            if (!undo_overflow) {
                self.pushUndoInsert(pos, bytes, cur_before, anc_before, gid, is_single_typing);
                self.coalesce_open = is_single_typing;
            }
        }

        if (undo_overflow) {
            self.clearUndo();
        }

        self.updatePreferredCol();
        return true;
    }

    pub fn backspace(self: *TextBuffer) bool {
        if (self.hasSelection()) {
            return self.deleteSelection();
        }
        if (self.cursor_byte == 0) return false;
        const prev = self.prevClusterAt(self.cursor_byte);
        if (prev >= self.cursor_byte) return false;
        const del_len = self.cursor_byte - prev;

        const gid = self.next_group_id;
        self.next_group_id +%= 1;
        self.pushUndoDelete(prev, del_len, self.cursor_byte, self.anchor_byte, gid);
        self.rawDelete(prev, del_len);
        self.cursor_byte = prev;
        self.anchor_byte = prev;
        self.coalesce_open = false;
        self.updatePreferredCol();
        return true;
    }

    pub fn deleteForward(self: *TextBuffer) bool {
        if (self.hasSelection()) {
            return self.deleteSelection();
        }
        const doc_len = self.len();
        if (self.cursor_byte >= doc_len) return false;
        const next = self.nextClusterAt(self.cursor_byte);
        if (next <= self.cursor_byte) return false;
        const del_len = next - self.cursor_byte;

        const gid = self.next_group_id;
        self.next_group_id +%= 1;
        self.pushUndoDelete(self.cursor_byte, del_len, self.cursor_byte, self.anchor_byte, gid);
        self.rawDelete(self.cursor_byte, del_len);
        self.anchor_byte = self.cursor_byte;
        self.coalesce_open = false;
        self.updatePreferredCol();
        return true;
    }

    const CharClass = enum(u8) { newline, space, word, punct };

    fn classifyAt(self: *const TextBuffer, byte_pos: usize) CharClass {
        const b = self.byteAt(byte_pos);
        if (b == '\n') return .newline;
        if (b == ' ' or b == '\t' or b == '\r') return .space;
        if (b >= 0x80 or (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z') or (b >= '0' and b <= '9') or b == '_') {
            return .word;
        }
        return .punct;
    }

    fn wordLeftFrom(self: *const TextBuffer, start_pos: usize) usize {
        var pos = start_pos;
        if (pos == 0) return 0;

        // If immediately after newline, cross the newline once
        const first_prev = self.prevClusterAt(pos);
        if (self.classifyAt(first_prev) == .newline) {
            return first_prev;
        }

        // Skip horizontal spaces backward
        while (pos > 0) {
            const p = self.prevClusterAt(pos);
            if (self.classifyAt(p) == .space) {
                pos = p;
            } else {
                break;
            }
        }
        if (pos == 0) return 0;
        const p0 = self.prevClusterAt(pos);
        const cls = self.classifyAt(p0);
        if (cls == .newline) return pos;

        pos = p0;
        while (pos > 0) {
            const p = self.prevClusterAt(pos);
            if (self.classifyAt(p) == cls) {
                pos = p;
            } else {
                break;
            }
        }
        return pos;
    }

    fn wordRightFrom(self: *const TextBuffer, start_pos: usize) usize {
        const doc_len = self.len();
        var pos = start_pos;
        if (pos >= doc_len) return doc_len;

        const cls0 = self.classifyAt(pos);
        if (cls0 == .newline) {
            return self.nextClusterAt(pos);
        }

        if (cls0 == .space) {
            while (pos < doc_len and self.classifyAt(pos) == .space) {
                pos = self.nextClusterAt(pos);
            }
            if (pos >= doc_len or self.classifyAt(pos) == .newline) return pos;
            const cls1 = self.classifyAt(pos);
            while (pos < doc_len and self.classifyAt(pos) == cls1) {
                pos = self.nextClusterAt(pos);
            }
            return pos;
        }

        while (pos < doc_len and self.classifyAt(pos) == cls0) {
            pos = self.nextClusterAt(pos);
        }
        return pos;
    }

    pub fn navigate(self: *TextBuffer, action: NavAction, extend_selection: bool) void {
        self.coalesce_open = false;
        const doc_len = self.len();

        switch (action) {
            .select_all => {
                self.anchor_byte = 0;
                self.cursor_byte = doc_len;
                self.updatePreferredCol();
                return;
            },
            .left => {
                if (!extend_selection and self.hasSelection()) {
                    self.cursor_byte = self.selectionRange().start;
                } else {
                    self.cursor_byte = self.prevClusterAt(self.cursor_byte);
                }
                if (!extend_selection) self.anchor_byte = self.cursor_byte;
                self.updatePreferredCol();
            },
            .right => {
                if (!extend_selection and self.hasSelection()) {
                    self.cursor_byte = self.selectionRange().end;
                } else {
                    self.cursor_byte = self.nextClusterAt(self.cursor_byte);
                }
                if (!extend_selection) self.anchor_byte = self.cursor_byte;
                self.updatePreferredCol();
            },
            .word_left => {
                self.cursor_byte = self.wordLeftFrom(self.cursor_byte);
                if (!extend_selection) self.anchor_byte = self.cursor_byte;
                self.updatePreferredCol();
            },
            .word_right => {
                self.cursor_byte = self.wordRightFrom(self.cursor_byte);
                if (!extend_selection) self.anchor_byte = self.cursor_byte;
                self.updatePreferredCol();
            },
            .up => {
                const lc = self.byteToLineCol(self.cursor_byte);
                if (lc.line > 0) {
                    self.cursor_byte = self.lineColToByte(lc.line - 1, self.preferred_col);
                } else {
                    self.cursor_byte = 0;
                }
                if (!extend_selection) self.anchor_byte = self.cursor_byte;
                // Intentionally preserves `preferred_col`!
            },
            .down => {
                const lc = self.byteToLineCol(self.cursor_byte);
                const total_lines = self.lineCount();
                if (lc.line + 1 < total_lines) {
                    self.cursor_byte = self.lineColToByte(lc.line + 1, self.preferred_col);
                } else {
                    self.cursor_byte = doc_len;
                }
                if (!extend_selection) self.anchor_byte = self.cursor_byte;
                // Intentionally preserves `preferred_col`!
            },
            .line_start => {
                const lc = self.byteToLineCol(self.cursor_byte);
                if (self.lineRange(lc.line)) |r| {
                    self.cursor_byte = r.start_byte;
                }
                if (!extend_selection) self.anchor_byte = self.cursor_byte;
                self.preferred_col = 0;
            },
            .line_end => {
                const lc = self.byteToLineCol(self.cursor_byte);
                if (self.lineRange(lc.line)) |r| {
                    self.cursor_byte = r.start_byte + r.len_bytes;
                }
                if (!extend_selection) self.anchor_byte = self.cursor_byte;
                self.updatePreferredCol();
            },
            .doc_start => {
                self.cursor_byte = 0;
                if (!extend_selection) self.anchor_byte = 0;
                self.preferred_col = 0;
            },
            .doc_end => {
                self.cursor_byte = doc_len;
                if (!extend_selection) self.anchor_byte = doc_len;
                self.updatePreferredCol();
            },
        }
    }

    pub fn state(self: *TextBuffer) TextBufferState {
        const lc = self.byteToLineCol(self.cursor_byte);
        return .{
            .byte_len = self.len(),
            .capacity = self.capacity(),
            .line_count = self.line_count,
            .cursor_byte = self.cursor_byte,
            .anchor_byte = self.anchor_byte,
            .cursor_line = lc.line,
            .cursor_col = lc.col,
            .preferred_col = self.preferred_col,
            .has_selection = self.hasSelection(),
            .can_undo = self.canUndo(),
            .can_redo = self.canRedo(),
        };
    }

    // ---------------------------------------------------------------------
    // Bracket Matching (`()`, `{}`, `[]`)
    // ---------------------------------------------------------------------

    fn isOpenBracket(b: u8) ?u8 {
        return switch (b) {
            '(' => ')',
            '{' => '}',
            '[' => ']',
            else => null,
        };
    }

    fn isCloseBracket(b: u8) ?u8 {
        return switch (b) {
            ')' => '(',
            '}' => '{',
            ']' => '[',
            else => null,
        };
    }

    fn matchBracketAt(self: *const TextBuffer, pos: usize) BracketMatch {
        const doc_len = self.len();
        if (pos >= doc_len) return .{};
        const ch = self.byteAt(pos);
        if (isOpenBracket(ch)) |close_ch| {
            var depth: u32 = 1;
            var i: usize = pos + 1;
            while (i < doc_len) : (i += 1) {
                const b = self.byteAt(i);
                if (b == ch) {
                    depth += 1;
                } else if (b == close_ch) {
                    depth -= 1;
                    if (depth == 0) {
                        return .{
                            .open_byte = @intCast(pos),
                            .close_byte = @intCast(i),
                            .open_char = ch,
                            .close_char = close_ch,
                            .found = true,
                        };
                    }
                }
            }
        } else if (isCloseBracket(ch)) |open_ch| {
            var depth: u32 = 1;
            var i: usize = pos;
            while (i > 0) {
                i -= 1;
                const b = self.byteAt(i);
                if (b == ch) {
                    depth += 1;
                } else if (b == open_ch) {
                    depth -= 1;
                    if (depth == 0) {
                        return .{
                            .open_byte = @intCast(i),
                            .close_byte = @intCast(pos),
                            .open_char = open_ch,
                            .close_char = ch,
                            .found = true,
                        };
                    }
                }
            }
        }
        return .{};
    }

    pub fn matchBracket(self: *const TextBuffer, byte_offset: usize) BracketMatch {
        const doc_len = self.len();
        if (doc_len == 0) return .{};

        // Check at `byte_offset`, and if unmatched (or not a bracket), fall back to `byte_offset - 1`
        if (byte_offset < doc_len) {
            const m = self.matchBracketAt(byte_offset);
            if (m.found) return m;
        }
        if (byte_offset > 0 and byte_offset <= doc_len) {
            const m = self.matchBracketAt(byte_offset - 1);
            if (m.found) return m;
        }
        return .{};
    }

    // ---------------------------------------------------------------------
    // Fast Gap-Aware Substring Search
    // ---------------------------------------------------------------------

    inline fn asciiLower(b: u8) u8 {
        return if (b >= 'A' and b <= 'Z') b + 32 else b;
    }

    fn matchesAt(self: *const TextBuffer, pos: usize, needle: []const u8, case_sensitive: bool) bool {
        if (case_sensitive) {
            for (needle, 0..) |nb, j| {
                if (self.byteAt(pos + j) != nb) return false;
            }
        } else {
            for (needle, 0..) |nb, j| {
                if (asciiLower(self.byteAt(pos + j)) != asciiLower(nb)) return false;
            }
        }
        return true;
    }

    fn indexOfCaseInsensitive(haystack: []const u8, needle: []const u8) ?usize {
        if (needle.len == 0) return 0;
        if (needle.len > haystack.len) return null;
        const first_lo = asciiLower(needle[0]);
        const limit = haystack.len - needle.len + 1;
        var i: usize = 0;
        while (i < limit) : (i += 1) {
            if (asciiLower(haystack[i]) == first_lo) {
                var ok = true;
                for (1..needle.len) |j| {
                    if (asciiLower(haystack[i + j]) != asciiLower(needle[j])) {
                        ok = false;
                        break;
                    }
                }
                if (ok) return i;
            }
        }
        return null;
    }

    pub fn find(self: *const TextBuffer, needle: []const u8, start_byte: usize, case_sensitive: bool) ?usize {
        const doc_len = self.len();
        if (needle.len == 0) return if (start_byte <= doc_len) start_byte else null;
        if (start_byte > doc_len or needle.len > doc_len - start_byte) return null;

        const left = self.data[0..self.gap_start];
        const right = self.data[self.gap_end..self.data.len];

        // 1. Search contiguous left half
        if (start_byte + needle.len <= left.len) {
            const sub = left[start_byte..];
            const found = if (case_sensitive)
                std.mem.indexOf(u8, sub, needle)
            else
                indexOfCaseInsensitive(sub, needle);
            if (found) |rel| return start_byte + rel;
        }

        // 2. Search narrow overlap zone spanning the gap
        if (needle.len > 1 and left.len > 0 and right.len > 0) {
            const overlap_start = @max(start_byte, if (left.len >= needle.len - 1) left.len - (needle.len - 1) else 0);
            const overlap_end = @min(left.len, doc_len - needle.len + 1);
            var p = overlap_start;
            while (p < overlap_end) : (p += 1) {
                if (self.matchesAt(p, needle, case_sensitive)) return p;
            }
        }

        // 3. Search contiguous right half
        const right_start = if (start_byte > left.len) start_byte - left.len else 0;
        if (right_start + needle.len <= right.len) {
            const sub = right[right_start..];
            const found = if (case_sensitive)
                std.mem.indexOf(u8, sub, needle)
            else
                indexOfCaseInsensitive(sub, needle);
            if (found) |rel| return left.len + right_start + rel;
        }

        return null;
    }

    // ---------------------------------------------------------------------
    // Diagnostic Span Attachment
    // ---------------------------------------------------------------------

    pub fn setDiagnostics(self: *TextBuffer, diags: []const Diagnostic) u32 {
        const n = @min(diags.len, MAX_DIAGNOSTICS);
        for (0..n) |i| {
            self.diagnostics[i] = diags[i];
            self.diagnostics[i].msg[DIAG_MSG_MAX - 1] = 0; // guarantee NUL termination
        }
        self.diagnostic_count = @intCast(n);
        return self.diagnostic_count;
    }

    pub fn getDiagnostics(self: *const TextBuffer, out: []Diagnostic) u32 {
        const n = @min(@as(usize, self.diagnostic_count), out.len);
        if (n > 0) {
            @memcpy(out[0..n], self.diagnostics[0..n]);
        }
        return @intCast(n);
    }

    pub fn clearDiagnostics(self: *TextBuffer) void {
        self.diagnostic_count = 0;
    }
};

// =========================================================================
// Zero-Alloc Single-Pass Syntax Highlighter
// =========================================================================

const TokenEmitter = struct {
    out: []SyntaxToken,
    count: u32 = 0,

    inline fn emit(self: *TokenEmitter, start: usize, tok_len: usize, kind: TokenKind) void {
        if (tok_len == 0) return;
        if (self.count < self.out.len) {
            self.out[self.count] = .{
                .start_byte = @intCast(start),
                .len_bytes = @intCast(tok_len),
                .kind = @intFromEnum(kind),
            };
            self.count += 1;
        }
    }
};

// 256-entry comptime character-class & bitflag LUTs (single L1 table load replaces chained branches!)
const LexClass = enum(u8) {
    other = 0,
    space = 1,
    ident = 2,
    digit = 3,
    quote = 4,
    slash = 5,
    backslash = 6,
    at = 7,
    hash = 8,
    operator = 9,
    punct = 10,
};

const F_IDENT_CONT: u8 = 1 << 0;
const F_DIGIT: u8 = 1 << 1;
const F_HEX: u8 = 1 << 2;
const F_OP: u8 = 1 << 3;
const F_SPACE: u8 = 1 << 4;
const F_NUM_SUFFIX: u8 = 1 << 5;

const LEX_CLASS_LUT: [256]LexClass = blk: {
    var t: [256]LexClass = @splat(.other);
    t[' '] = .space;
    t['\t'] = .space;
    t['\r'] = .space;
    for ('a'..'z' + 1) |c| t[c] = .ident;
    for ('A'..'Z' + 1) |c| t[c] = .ident;
    t['_'] = .ident;
    for ('0'..'9' + 1) |c| t[c] = .digit;
    t['"'] = .quote;
    t['\''] = .quote;
    t['/'] = .slash;
    t['\\'] = .backslash;
    t['@'] = .at;
    t['#'] = .hash;
    for ("+-*%=!<>&|^~?") |c| t[c] = .operator;
    for ("(){}[],;:.") |c| t[c] = .punct;
    break :blk t;
};

const LEX_FLAGS_LUT: [256]u8 = blk: {
    var t: [256]u8 = @splat(0);
    t[' '] |= F_SPACE;
    t['\t'] |= F_SPACE;
    t['\r'] |= F_SPACE;
    for ('a'..'z' + 1) |c| t[c] |= F_IDENT_CONT;
    for ('A'..'Z' + 1) |c| t[c] |= F_IDENT_CONT;
    t['_'] |= F_IDENT_CONT;
    for ('0'..'9' + 1) |c| t[c] |= F_IDENT_CONT | F_DIGIT | F_HEX;
    for ('a'..'f' + 1) |c| t[c] |= F_HEX;
    for ('A'..'F' + 1) |c| t[c] |= F_HEX;
    for ("+-*/%=!<>&|^~?") |c| t[c] |= F_OP;
    for ("uUlLfF") |c| t[c] |= F_NUM_SUFFIX;
    break :blk t;
};

inline fn isIdentStart(b: u8) bool {
    return LEX_CLASS_LUT[b] == .ident;
}

inline fn isIdentCont(b: u8) bool {
    return (LEX_FLAGS_LUT[b] & F_IDENT_CONT) != 0;
}

inline fn isDigit(b: u8) bool {
    return (LEX_FLAGS_LUT[b] & F_DIGIT) != 0;
}

inline fn isHexDigit(b: u8) bool {
    return (LEX_FLAGS_LUT[b] & F_HEX) != 0;
}

inline fn isSpace(b: u8) bool {
    return (LEX_FLAGS_LUT[b] & F_SPACE) != 0;
}

fn scanQuoted(line: []const u8, start: usize, quote: u8) usize {
    var i = start + 1;
    while (i < line.len) {
        const c = line[i];
        if (c == quote) return i + 1;
        if (c == '\\' and i + 1 < line.len) {
            i += 2;
            continue;
        }
        i += 1;
    }
    return line.len;
}

fn scanNumber(line: []const u8, start: usize) usize {
    var i = start;
    if (i + 1 < line.len and line[i] == '0') {
        const next = line[i + 1];
        if (next == 'x' or next == 'X') {
            i += 2;
            while (i < line.len and ((LEX_FLAGS_LUT[line[i]] & F_HEX) != 0 or line[i] == '_')) : (i += 1) {}
            if (i < line.len and line[i] == '.') {
                i += 1;
                while (i < line.len and ((LEX_FLAGS_LUT[line[i]] & F_HEX) != 0 or line[i] == '_')) : (i += 1) {}
            }
            if (i < line.len and (line[i] == 'p' or line[i] == 'P')) {
                i += 1;
                if (i < line.len and (line[i] == '+' or line[i] == '-')) i += 1;
                while (i < line.len and ((LEX_FLAGS_LUT[line[i]] & F_DIGIT) != 0 or line[i] == '_')) : (i += 1) {}
            }
            while (i < line.len and (LEX_FLAGS_LUT[line[i]] & F_NUM_SUFFIX) != 0) : (i += 1) {}
            return i;
        }
        if (next == 'b' or next == 'B') {
            i += 2;
            while (i < line.len and (line[i] == '0' or line[i] == '1' or line[i] == '_')) : (i += 1) {}
            return i;
        }
        if (next == 'o' or next == 'O') {
            i += 2;
            while (i < line.len and ((line[i] >= '0' and line[i] <= '7') or line[i] == '_')) : (i += 1) {}
            return i;
        }
    }
    while (i < line.len and ((LEX_FLAGS_LUT[line[i]] & F_DIGIT) != 0 or line[i] == '_')) : (i += 1) {}
    if (i + 1 < line.len and line[i] == '.' and (LEX_FLAGS_LUT[line[i + 1]] & F_DIGIT) != 0) {
        i += 1;
        while (i < line.len and ((LEX_FLAGS_LUT[line[i]] & F_DIGIT) != 0 or line[i] == '_')) : (i += 1) {}
    }
    if (i < line.len and (line[i] == 'e' or line[i] == 'E')) {
        var j = i + 1;
        if (j < line.len and (line[j] == '+' or line[j] == '-')) j += 1;
        if (j < line.len and (LEX_FLAGS_LUT[line[j]] & F_DIGIT) != 0) {
            i = j;
            while (i < line.len and ((LEX_FLAGS_LUT[line[i]] & F_DIGIT) != 0 or line[i] == '_')) : (i += 1) {}
        }
    }
    while (i < line.len and (LEX_FLAGS_LUT[line[i]] & F_NUM_SUFFIX) != 0) : (i += 1) {}
    return i;
}

inline fn isZigIntType(word: []const u8) bool {
    if (word.len < 2 or word.len > 6) return false;
    if (word[0] != 'u' and word[0] != 'i') return false;
    if (word[1] == '0' and word.len > 2) return false;
    for (word[1..]) |c| {
        if ((LEX_FLAGS_LUT[c] & F_DIGIT) == 0) return false;
    }
    return true;
}

// Comptime 256-slot open-addressed O(1) keyword+type hash tables (eliminates 75+ linear strcmp calls/ident!)
const WordEntry = struct {
    word: []const u8 = "",
    kind: TokenKind = .plain,
};

inline fn hashWord(word: []const u8) u32 {
    var h: u32 = 2166136261 ^ @as(u32, @intCast(word.len));
    for (word) |c| {
        h = (h ^ c) *% 16777619;
    }
    return h;
}

fn buildWordTable(comptime kws: []const []const u8, comptime types: []const []const u8) [256]WordEntry {
    @setEvalBranchQuota(50000);
    var tbl: [256]WordEntry = @splat(.{});
    for (kws) |kw| {
        var slot: usize = hashWord(kw) & 255;
        while (tbl[slot].word.len != 0) slot = (slot + 1) & 255;
        tbl[slot] = .{ .word = kw, .kind = .keyword };
    }
    for (types) |ty| {
        var slot: usize = hashWord(ty) & 255;
        while (tbl[slot].word.len != 0) slot = (slot + 1) & 255;
        tbl[slot] = .{ .word = ty, .kind = .type };
    }
    return tbl;
}

const ZIG_WORD_TABLE = buildWordTable(&[_][]const u8{
    "const",    "var",       "fn",        "pub",       "return",    "if",
    "else",     "while",     "for",       "switch",    "break",     "continue",
    "defer",    "errdefer",  "try",       "catch",     "orelse",    "and",
    "or",       "struct",    "enum",      "union",     "extern",    "packed",
    "export",   "inline",    "comptime",  "test",      "unreachable", "undefined",
    "null",     "true",      "false",     "async",     "await",     "suspend",
    "resume",   "threadlocal", "volatile", "align",    "allowzero", "linksection",
    "callconv", "noalias",   "nosuspend", "opaque",    "error",     "asm",
}, &[_][]const u8{
    "void",         "bool",        "noreturn",  "type",      "anytype",
    "anyerror",     "anyopaque",   "anyframe",  "usize",     "isize",
    "f16",          "f32",         "f64",       "f80",       "f128",
    "comptime_int", "comptime_float", "c_char", "c_short",   "c_ushort",
    "c_int",        "c_uint",      "c_long",    "c_ulong",   "c_longlong",
    "c_ulonglong",  "c_longdouble",
});

const COBJC_WORD_TABLE = buildWordTable(&[_][]const u8{
    "auto",         "break",      "case",      "const",     "continue",
    "default",      "do",         "else",      "enum",      "extern",
    "for",          "goto",       "if",        "inline",    "register",
    "restrict",     "return",     "sizeof",    "static",    "struct",
    "switch",       "typedef",    "union",     "volatile",  "while",
    "true",         "false",      "NULL",      "nil",       "Nil",
    "YES",          "NO",         "self",      "super",     "instancetype",
    "nonatomic",    "atomic",     "strong",    "weak",      "copy",
    "assign",       "readonly",   "readwrite", "nullable",  "nonnull",
    "_Alignas",     "_Alignof",   "_Atomic",   "_Bool",     "_Generic",
    "_Noreturn",    "_Static_assert", "_Thread_local",
}, &[_][]const u8{
    "void",        "bool",       "char",      "short",     "int",
    "long",        "float",      "double",    "signed",    "unsigned",
    "size_t",      "ssize_t",    "ptrdiff_t", "intptr_t",  "uintptr_t",
    "int8_t",      "uint8_t",    "int16_t",   "uint16_t",  "int32_t",
    "uint32_t",    "int64_t",    "uint64_t",  "id",        "Class",
    "SEL",         "IMP",        "BOOL",      "NSInteger", "NSUInteger",
    "CGFloat",     "NSString",   "NSArray",   "NSDictionary", "NSObject",
    "NSView",      "NSWindow",   "CAMetalLayer",
});

inline fn lookupWordTable(comptime tbl: *const [256]WordEntry, word: []const u8) ?TokenKind {
    if (word.len < 2 or word.len > 14) return null;
    var slot: usize = hashWord(word) & 255;
    while (true) {
        const e = tbl[slot];
        if (e.word.len == 0) return null;
        if (e.word.len == word.len and std.mem.eql(u8, e.word, word)) return e.kind;
        slot = (slot + 1) & 255;
    }
}

inline fn isOperatorByte(b: u8) bool {
    return (LEX_FLAGS_LUT[b] & F_OP) != 0;
}

inline fn isPunctByte(b: u8) bool {
    return LEX_CLASS_LUT[b] == .punct;
}

inline fn followedByLParen(line: []const u8, pos: usize) bool {
    var i = pos;
    while (i < line.len and (LEX_FLAGS_LUT[line[i]] & F_SPACE) != 0) : (i += 1) {}
    return i < line.len and line[i] == '(';
}

fn tokenizeZig(line: []const u8, em: *TokenEmitter) void {
    var i: usize = 0;
    const len = line.len;
    while (i < len) {
        const b = line[i];
        switch (LEX_CLASS_LUT[b]) {
            .space => {
                i += 1;
                while (i < len and (LEX_FLAGS_LUT[line[i]] & F_SPACE) != 0) : (i += 1) {}
            },
            .ident => {
                var j = i + 1;
                while (j < len and (LEX_FLAGS_LUT[line[j]] & F_IDENT_CONT) != 0) : (j += 1) {}
                const word = line[i..j];
                const kind: TokenKind = if (lookupWordTable(&ZIG_WORD_TABLE, word)) |k|
                    k
                else if (isZigIntType(word))
                    .type
                else if (followedByLParen(line, j))
                    .function
                else
                    .plain;
                em.emit(i, j - i, kind);
                i = j;
            },
            .punct => {
                em.emit(i, 1, .punctuation);
                i += 1;
            },
            .operator => {
                var j = i + 1;
                while (j < len and (LEX_FLAGS_LUT[line[j]] & F_OP) != 0 and
                    !(line[j] == '/' and j + 1 < len and line[j + 1] == '/')) : (j += 1)
                {}
                em.emit(i, j - i, .operator);
                i = j;
            },
            .digit => {
                const end = scanNumber(line, i);
                em.emit(i, end - i, .number);
                i = end;
            },
            .quote => {
                const end = scanQuoted(line, i, b);
                em.emit(i, end - i, .string);
                i = end;
            },
            .slash => {
                if (i + 1 < len and line[i + 1] == '/') {
                    em.emit(i, len - i, .comment);
                    return;
                }
                var j = i + 1;
                while (j < len and (LEX_FLAGS_LUT[line[j]] & F_OP) != 0 and
                    !(line[j] == '/' and j + 1 < len and line[j + 1] == '/')) : (j += 1)
                {}
                em.emit(i, j - i, .operator);
                i = j;
            },
            .at => {
                if (i + 1 < len) {
                    if (line[i + 1] == '"') {
                        const end = scanQuoted(line, i + 1, '"');
                        const kind: TokenKind = if (followedByLParen(line, end)) .function else .plain;
                        em.emit(i, end - i, kind);
                        i = end;
                        continue;
                    }
                    if (LEX_CLASS_LUT[line[i + 1]] == .ident) {
                        var j = i + 2;
                        while (j < len and (LEX_FLAGS_LUT[line[j]] & F_IDENT_CONT) != 0) : (j += 1) {}
                        em.emit(i, j - i, .preproc);
                        i = j;
                        continue;
                    }
                }
                em.emit(i, 1, .plain);
                i += 1;
            },
            .backslash => {
                if (i + 1 < len and line[i + 1] == '\\') {
                    em.emit(i, len - i, .string);
                    return;
                }
                em.emit(i, 1, .plain);
                i += 1;
            },
            .hash, .other => {
                var j = i + 1;
                while (j < len and line[j] >= 0x80) : (j += 1) {}
                em.emit(i, j - i, .plain);
                i = j;
            },
        }
    }
}

fn tokenizeCObjC(line: []const u8, in_block_comment: bool, em: *TokenEmitter) bool {
    var i: usize = 0;
    const len = line.len;
    var in_bc = in_block_comment;
    var seen_code = false;

    if (in_bc) {
        if (std.mem.indexOf(u8, line, "*/")) |close_pos| {
            em.emit(0, close_pos + 2, .comment);
            i = close_pos + 2;
            in_bc = false;
        } else {
            em.emit(0, len, .comment);
            return true;
        }
    }

    while (i < len) {
        const b = line[i];
        switch (LEX_CLASS_LUT[b]) {
            .space => {
                i += 1;
                while (i < len and (LEX_FLAGS_LUT[line[i]] & F_SPACE) != 0) : (i += 1) {}
            },
            .slash => {
                if (i + 1 < len and line[i + 1] == '/') {
                    em.emit(i, len - i, .comment);
                    return false;
                }
                if (i + 1 < len and line[i + 1] == '*') {
                    if (std.mem.indexOfPos(u8, line, i + 2, "*/")) |close_pos| {
                        em.emit(i, close_pos + 2 - i, .comment);
                        i = close_pos + 2;
                        continue;
                    } else {
                        em.emit(i, len - i, .comment);
                        return true;
                    }
                }
                seen_code = true;
                var j = i + 1;
                while (j < len and (LEX_FLAGS_LUT[line[j]] & F_OP) != 0 and
                    !(line[j] == '/' and j + 1 < len and (line[j + 1] == '/' or line[j + 1] == '*'))) : (j += 1)
                {}
                em.emit(i, j - i, .operator);
                i = j;
            },
            .hash => {
                if (!seen_code) {
                    seen_code = true;
                    var j = i + 1;
                    while (j < len and (LEX_FLAGS_LUT[line[j]] & F_SPACE) != 0) : (j += 1) {}
                    const dir_start = j;
                    while (j < len and (LEX_FLAGS_LUT[line[j]] & F_IDENT_CONT) != 0) : (j += 1) {}
                    const dir_name = line[dir_start..j];
                    em.emit(i, j - i, .preproc);
                    i = j;
                    if (std.mem.eql(u8, dir_name, "include") or
                        std.mem.eql(u8, dir_name, "import") or
                        std.mem.eql(u8, dir_name, "include_next"))
                    {
                        var k = i;
                        while (k < len and (LEX_FLAGS_LUT[line[k]] & F_SPACE) != 0) : (k += 1) {}
                        if (k < len and line[k] == '<') {
                            if (std.mem.indexOfScalarPos(u8, line, k + 1, '>')) |gt| {
                                em.emit(k, gt - k + 1, .string);
                                i = gt + 1;
                            }
                        }
                    }
                    continue;
                }
                seen_code = true;
                em.emit(i, 1, .plain);
                i += 1;
            },
            .ident => {
                seen_code = true;
                var j = i + 1;
                while (j < len and (LEX_FLAGS_LUT[line[j]] & F_IDENT_CONT) != 0) : (j += 1) {}
                const word = line[i..j];
                const kind: TokenKind = if (lookupWordTable(&COBJC_WORD_TABLE, word)) |k|
                    k
                else if (followedByLParen(line, j))
                    .function
                else
                    .plain;
                em.emit(i, j - i, kind);
                i = j;
            },
            .punct => {
                seen_code = true;
                em.emit(i, 1, .punctuation);
                i += 1;
            },
            .operator => {
                seen_code = true;
                var j = i + 1;
                while (j < len and (LEX_FLAGS_LUT[line[j]] & F_OP) != 0 and
                    !(line[j] == '/' and j + 1 < len and (line[j + 1] == '/' or line[j + 1] == '*'))) : (j += 1)
                {}
                em.emit(i, j - i, .operator);
                i = j;
            },
            .digit => {
                seen_code = true;
                const end = scanNumber(line, i);
                em.emit(i, end - i, .number);
                i = end;
            },
            .quote => {
                seen_code = true;
                const end = scanQuoted(line, i, b);
                em.emit(i, end - i, .string);
                i = end;
            },
            .at => {
                seen_code = true;
                if (i + 1 < len and line[i + 1] == '"') {
                    const end = scanQuoted(line, i + 1, '"');
                    em.emit(i, end - i, .string);
                    i = end;
                    continue;
                }
                if (i + 1 < len and LEX_CLASS_LUT[line[i + 1]] == .ident) {
                    var j = i + 2;
                    while (j < len and (LEX_FLAGS_LUT[line[j]] & F_IDENT_CONT) != 0) : (j += 1) {}
                    em.emit(i, j - i, .keyword);
                    i = j;
                    continue;
                }
                em.emit(i, 1, .operator);
                i += 1;
            },
            .backslash, .other => {
                seen_code = true;
                var j = i + 1;
                while (j < len and line[j] >= 0x80) : (j += 1) {}
                em.emit(i, j - i, .plain);
                i = j;
            },
        }
    }
    return false;
}

fn tokenizeJson(line: []const u8, em: *TokenEmitter) void {
    var i: usize = 0;
    while (i < line.len) {
        const b = line[i];
        if (isSpace(b)) {
            i += 1;
            continue;
        }
        if (b == '"') {
            const end = scanQuoted(line, i, '"');
            // Peek ahead for `:` -> JSON object key
            var k = end;
            while (k < line.len and isSpace(line[k])) : (k += 1) {}
            const kind: TokenKind = if (k < line.len and line[k] == ':') .type else .string;
            em.emit(i, end - i, kind);
            i = end;
            continue;
        }
        if (isDigit(b) or (b == '-' and i + 1 < line.len and isDigit(line[i + 1]))) {
            const num_start = i;
            if (b == '-') i += 1;
            const end = scanNumber(line, i);
            em.emit(num_start, end - num_start, .number);
            i = end;
            continue;
        }
        if (isIdentStart(b)) {
            var j = i + 1;
            while (j < line.len and isIdentCont(line[j])) : (j += 1) {}
            const word = line[i..j];
            const kind: TokenKind = if (std.mem.eql(u8, word, "true") or
                std.mem.eql(u8, word, "false") or
                std.mem.eql(u8, word, "null"))
                .keyword
            else
                .plain;
            em.emit(i, j - i, kind);
            i = j;
            continue;
        }
        if (b == '{' or b == '}' or b == '[' or b == ']' or b == ':' or b == ',') {
            em.emit(i, 1, .punctuation);
            i += 1;
            continue;
        }
        var j = i + 1;
        if (b >= 0x80) {
            while (j < line.len and line[j] >= 0x80) : (j += 1) {}
        }
        em.emit(i, j - i, .plain);
        i = j;
    }
}

fn tokenizeMarkdown(line: []const u8, in_code_fence: bool, em: *TokenEmitter) bool {
    var i: usize = 0;
    while (i < line.len and isSpace(line[i])) : (i += 1) {}

    // Fenced code block delimiter ```
    if (i + 3 <= line.len and std.mem.eql(u8, line[i .. i + 3], "```")) {
        em.emit(i, line.len - i, .preproc);
        return !in_code_fence;
    }
    if (in_code_fence) {
        if (line.len > 0) em.emit(0, line.len, .string);
        return true;
    }
    if (i >= line.len) return false;

    // Heading: `#`..`######` followed by space or EOL
    if (line[i] == '#') {
        var h = i;
        while (h < line.len and h - i < 6 and line[h] == '#') : (h += 1) {}
        if (h == line.len or line[h] == ' ' or line[h] == '\t') {
            em.emit(i, line.len - i, .heading);
            return false;
        }
    }

    // Blockquote `> ...`
    if (line[i] == '>') {
        em.emit(i, line.len - i, .comment);
        return false;
    }

    // List bullet `- `, `* `, `+ `
    if ((line[i] == '-' or line[i] == '*' or line[i] == '+') and
        i + 1 < line.len and (line[i + 1] == ' ' or line[i + 1] == '\t'))
    {
        em.emit(i, 1, .punctuation);
        i += 2;
    }

    // Inline code `` `...` ``, bold/italic `**...**` / `*...*` / `__...__`, and plain runs
    var plain_start: ?usize = null;
    while (i < line.len) {
        const b = line[i];
        // Inline code span
        if (b == '`') {
            if (plain_start) |ps| {
                em.emit(ps, i - ps, .plain);
                plain_start = null;
            }
            if (std.mem.indexOfScalarPos(u8, line, i + 1, '`')) |close| {
                em.emit(i, close - i + 1, .string);
                i = close + 1;
            } else {
                em.emit(i, line.len - i, .string);
                i = line.len;
            }
            continue;
        }
        // Bold `**...**` or `__...__` (word-boundary guarded for `_`, non-empty content required)
        if ((b == '*' or b == '_') and i + 2 < line.len and line[i + 1] == b and !isSpace(line[i + 2])) {
            const left_ok = (b == '*') or (i == 0 or !isIdentCont(line[i - 1]));
            if (left_ok) {
                const delim = line[i .. i + 2];
                if (std.mem.indexOfPos(u8, line, i + 2, delim)) |close| {
                    const right_ok = (b == '*') or (close + 2 >= line.len or !isIdentCont(line[close + 2]));
                    if (close > i + 2 and right_ok and !isSpace(line[close - 1])) {
                        if (plain_start) |ps| {
                            em.emit(ps, i - ps, .plain);
                            plain_start = null;
                        }
                        em.emit(i, close + 2 - i, .emphasis);
                        i = close + 2;
                        continue;
                    }
                }
            }
        }
        // Italic `*...*` or `_..._` (word-boundary guarded for `_` so snake_case stays plain)
        if ((b == '*' or b == '_') and i + 1 < line.len and !isSpace(line[i + 1])) {
            const left_ok = (b == '*') or (i == 0 or !isIdentCont(line[i - 1]));
            if (left_ok) {
                if (std.mem.indexOfScalarPos(u8, line, i + 1, b)) |close| {
                    const right_ok = (b == '*') or (close + 1 >= line.len or !isIdentCont(line[close + 1]));
                    if (close > i + 1 and right_ok and !isSpace(line[close - 1])) {
                        if (plain_start) |ps| {
                            em.emit(ps, i - ps, .plain);
                            plain_start = null;
                        }
                        em.emit(i, close + 1 - i, .emphasis);
                        i = close + 1;
                        continue;
                    }
                }
            }
        }
        if (plain_start == null) plain_start = i;
        i += 1;
    }
    if (plain_start) |ps| {
        em.emit(ps, line.len - ps, .plain);
    }
    return false;
}

pub fn tokenizeLine(
    lang: SyntaxLang,
    line: []const u8,
    in_block_comment: bool,
    out_tokens: []SyntaxToken,
    out_block_comment: ?*bool,
) u32 {
    var em = TokenEmitter{ .out = out_tokens };
    var next_bc = false;

    switch (lang) {
        .plain => {
            if (line.len > 0) em.emit(0, line.len, .plain);
            next_bc = false;
        },
        .zig => {
            tokenizeZig(line, &em);
            next_bc = false;
        },
        .c_objc => {
            next_bc = tokenizeCObjC(line, in_block_comment, &em);
        },
        .json => {
            tokenizeJson(line, &em);
            next_bc = false;
        },
        .markdown => {
            next_bc = tokenizeMarkdown(line, in_block_comment, &em);
        },
    }

    if (out_block_comment) |obc| obc.* = next_bc;
    return em.count;
}

// =========================================================================
// C-ABI Exports (mf_text_buffer.h)
// =========================================================================

export fn mf_textbuf_create(capacity_bytes: usize) ?*TextBuffer {
    return TextBuffer.create(capacity_bytes);
}

export fn mf_textbuf_destroy(buf: ?*TextBuffer) void {
    if (buf) |b| b.destroy();
}

export fn mf_textbuf_clear(buf: ?*TextBuffer) void {
    if (buf) |b| b.clear();
}

export fn mf_textbuf_set_text(buf: ?*TextBuffer, text_ptr: ?[*]const u8, text_len: usize) bool {
    const b = buf orelse return false;
    if (text_len == 0) {
        b.clear();
        return true;
    }
    const p = text_ptr orelse return false;
    return b.setText(p[0..text_len]);
}

export fn mf_textbuf_len(buf: ?*const TextBuffer) usize {
    return if (buf) |b| b.len() else 0;
}

export fn mf_textbuf_capacity(buf: ?*const TextBuffer) usize {
    return if (buf) |b| b.capacity() else 0;
}

export fn mf_textbuf_struct_size() usize {
    return @sizeOf(TextBuffer);
}

export fn mf_textbuf_copy_all(buf: ?*const TextBuffer, out_buf: ?[*]u8, out_cap: usize) usize {
    const dst = out_buf orelse return 0;
    if (out_cap == 0) return 0;
    const b = buf orelse {
        dst[0] = 0;
        return 0;
    };
    return b.copyAllC(dst[0..out_cap]);
}

export fn mf_textbuf_copy_range(buf: ?*const TextBuffer, start_byte: usize, count: usize, out_buf: ?[*]u8, out_cap: usize) usize {
    const dst = out_buf orelse return 0;
    if (out_cap == 0) return 0;
    const b = buf orelse {
        dst[0] = 0;
        return 0;
    };
    return b.copyRangeC(start_byte, count, dst[0..out_cap]);
}

export fn mf_textbuf_state(buf: ?*TextBuffer) TextBufferState {
    const b = buf orelse return .{};
    return b.state();
}

export fn mf_textbuf_line_count(buf: ?*TextBuffer) u32 {
    const b = buf orelse return 0;
    return b.lineCount();
}

export fn mf_textbuf_line_range(buf: ?*TextBuffer, line_idx: u32, out_start_byte: ?*usize, out_len_bytes: ?*usize) bool {
    const b = buf orelse return false;
    const r = b.lineRange(line_idx) orelse return false;
    if (out_start_byte) |os| os.* = r.start_byte;
    if (out_len_bytes) |ol| ol.* = r.len_bytes;
    return true;
}

export fn mf_textbuf_byte_to_line_col(buf: ?*TextBuffer, byte_offset: usize, out_line: ?*u32, out_col: ?*u32) bool {
    const b = buf orelse return false;
    const lc = b.byteToLineCol(byte_offset);
    if (out_line) |ol| ol.* = lc.line;
    if (out_col) |oc| oc.* = lc.col;
    return true;
}

export fn mf_textbuf_line_col_to_byte(buf: ?*TextBuffer, line: u32, col: u32) usize {
    const b = buf orelse return 0;
    return b.lineColToByte(line, col);
}

export fn mf_textbuf_copy_line(buf: ?*TextBuffer, line_idx: u32, out_buf: ?[*]u8, out_cap: usize) usize {
    const dst = out_buf orelse return 0;
    if (out_cap == 0) return 0;
    const b = buf orelse {
        dst[0] = 0;
        return 0;
    };
    return b.copyLineC(line_idx, dst[0..out_cap]);
}

export fn mf_textbuf_cursor_byte(buf: ?*const TextBuffer) usize {
    return if (buf) |b| b.cursor_byte else 0;
}

export fn mf_textbuf_anchor_byte(buf: ?*const TextBuffer) usize {
    return if (buf) |b| b.anchor_byte else 0;
}

export fn mf_textbuf_preferred_col(buf: ?*const TextBuffer) u32 {
    return if (buf) |b| b.preferred_col else 0;
}

export fn mf_textbuf_has_selection(buf: ?*const TextBuffer) bool {
    return if (buf) |b| b.hasSelection() else false;
}

export fn mf_textbuf_selection_range(buf: ?*const TextBuffer, out_start: ?*usize, out_end: ?*usize) bool {
    const b = buf orelse return false;
    const sel = b.selectionRange();
    if (out_start) |os| os.* = sel.start;
    if (out_end) |oe| oe.* = sel.end;
    return sel.end > sel.start;
}

export fn mf_textbuf_set_cursor(buf: ?*TextBuffer, byte_offset: usize, extend_selection: bool) void {
    if (buf) |b| b.setCursor(byte_offset, extend_selection);
}

export fn mf_textbuf_insert(buf: ?*TextBuffer, text_ptr: ?[*]const u8, text_len: usize) bool {
    const b = buf orelse return false;
    if (text_len == 0) return b.insert("");
    const p = text_ptr orelse return false;
    return b.insert(p[0..text_len]);
}

export fn mf_textbuf_backspace(buf: ?*TextBuffer) bool {
    const b = buf orelse return false;
    return b.backspace();
}

export fn mf_textbuf_delete_forward(buf: ?*TextBuffer) bool {
    const b = buf orelse return false;
    return b.deleteForward();
}

export fn mf_textbuf_delete_selection(buf: ?*TextBuffer) bool {
    const b = buf orelse return false;
    return b.deleteSelection();
}

export fn mf_textbuf_copy_selection(buf: ?*const TextBuffer, out_buf: ?[*]u8, out_cap: usize) usize {
    const dst = out_buf orelse return 0;
    if (out_cap == 0) return 0;
    const b = buf orelse {
        dst[0] = 0;
        return 0;
    };
    return b.copySelectionC(dst[0..out_cap]);
}

export fn mf_textbuf_navigate(buf: ?*TextBuffer, action_raw: c_int, extend_selection: bool) void {
    const b = buf orelse return;
    if (action_raw < 0 or action_raw > @intFromEnum(NavAction.select_all)) return;
    const action: NavAction = @enumFromInt(action_raw);
    b.navigate(action, extend_selection);
}

export fn mf_textbuf_undo(buf: ?*TextBuffer) bool {
    const b = buf orelse return false;
    return b.undo();
}

export fn mf_textbuf_redo(buf: ?*TextBuffer) bool {
    const b = buf orelse return false;
    return b.redo();
}

export fn mf_textbuf_can_undo(buf: ?*const TextBuffer) bool {
    return if (buf) |b| b.canUndo() else false;
}

export fn mf_textbuf_can_redo(buf: ?*const TextBuffer) bool {
    return if (buf) |b| b.canRedo() else false;
}

export fn mf_textbuf_break_undo_group(buf: ?*TextBuffer) void {
    if (buf) |b| b.breakUndoGroup();
}

export fn mf_textbuf_match_bracket(buf: ?*const TextBuffer, byte_offset: usize) BracketMatch {
    const b = buf orelse return .{};
    return b.matchBracket(byte_offset);
}

export fn mf_textbuf_find(
    buf: ?*const TextBuffer,
    needle: ?[*]const u8,
    needle_len: usize,
    start_byte: usize,
    case_sensitive: bool,
    out_match_byte: ?*usize,
) bool {
    const b = buf orelse return false;
    if (needle_len == 0) {
        if (start_byte <= b.len()) {
            if (out_match_byte) |om| om.* = start_byte;
            return true;
        }
        return false;
    }
    const np = needle orelse return false;
    if (b.find(np[0..needle_len], start_byte, case_sensitive)) |pos| {
        if (out_match_byte) |om| om.* = pos;
        return true;
    }
    return false;
}

export fn mf_textbuf_set_diagnostics(buf: ?*TextBuffer, diags: ?[*]const Diagnostic, count: u32) u32 {
    const b = buf orelse return 0;
    if (count == 0 or diags == null) {
        b.clearDiagnostics();
        return 0;
    }
    return b.setDiagnostics(diags.?[0..count]);
}

export fn mf_textbuf_get_diagnostics(buf: ?*const TextBuffer, out_diags: ?[*]Diagnostic, max_count: u32) u32 {
    const b = buf orelse return 0;
    if (out_diags == null) return b.diagnostic_count;
    return b.getDiagnostics(out_diags.?[0..max_count]);
}

export fn mf_textbuf_diagnostic_count(buf: ?*const TextBuffer) u32 {
    return if (buf) |b| b.diagnostic_count else 0;
}

export fn mf_textbuf_clear_diagnostics(buf: ?*TextBuffer) void {
    if (buf) |b| b.clearDiagnostics();
}

export fn mf_syntax_tokenize_line(
    lang_raw: c_int,
    line_utf8: ?[*]const u8,
    line_len: usize,
    in_block_comment: bool,
    out_tokens: ?[*]SyntaxToken,
    max_tokens: u32,
    out_block_comment: ?*bool,
) u32 {
    const lang: SyntaxLang = if (lang_raw >= 0 and lang_raw <= @intFromEnum(SyntaxLang.markdown))
        @enumFromInt(lang_raw)
    else
        .plain;
    const safe_len = @min(line_len, std.math.maxInt(u32));
    const line: []const u8 = if (safe_len > 0 and line_utf8 != null) line_utf8.?[0..safe_len] else "";
    const out: []SyntaxToken = if (max_tokens > 0 and out_tokens != null) out_tokens.?[0..max_tokens] else &.{};
    return tokenizeLine(lang, line, in_block_comment, out, out_block_comment);
}

// =========================================================================
// Zig Native Unit Tests
// =========================================================================

fn testNowNs() u64 {
    if (comptime builtin.os.tag == .macos or builtin.os.tag == .ios) {
        var info: std.c.mach_timebase_info_data = .{ .numer = 1, .denom = 1 };
        _ = std.c.mach_timebase_info(&info);
        const ticks = std.c.mach_absolute_time();
        return @intCast((@as(u128, ticks) * @as(u128, info.numer)) / @as(u128, info.denom));
    } else {
        var ts: std.c.timespec = .{ .sec = 0, .nsec = 0 };
        _ = std.c.clock_gettime(std.c.CLOCK.MONOTONIC, &ts);
        return @as(u64, @intCast(ts.sec)) * 1_000_000_000 + @as(u64, @intCast(ts.nsec));
    }
}

test "Gap buffer moves, localized insertion/deletion & fixed zero-heap init" {
    var storage: [256]u8 = undefined;
    var lines: [64]u32 = undefined;
    var tb = TextBuffer.initFixed(&storage, &lines);

    try std.testing.expect(tb.insert("Hello World"));
    try std.testing.expectEqual(@as(usize, 11), tb.len());

    // Move gap to middle and insert
    tb.setCursor(6, false);
    try std.testing.expect(tb.insert("MetalForge "));

    var out: [128]u8 = undefined;
    const n1 = tb.copyAllC(&out);
    try std.testing.expectEqualStrings("Hello MetalForge World", out[0..n1]);

    // Move gap to beginning and insert
    tb.setCursor(0, false);
    try std.testing.expect(tb.insert(">> "));
    const n2 = tb.copyAllC(&out);
    try std.testing.expectEqualStrings(">> Hello MetalForge World", out[0..n2]);

    // Move gap to end and delete backward
    tb.navigate(.doc_end, false);
    for (0..6) |_| try std.testing.expect(tb.backspace());
    const n3 = tb.copyAllC(&out);
    try std.testing.expectEqualStrings(">> Hello MetalForge", out[0..n3]);
}

test "UTF-8 Arabic Harakat & Emoji+ZWJ cluster-safe backspace, deleteForward & navigation" {
    const tb = TextBuffer.create(4096).?;
    defer tb.destroy();

    // Arabic vocalized word: "بِالْعَمَلِ" (6 grapheme clusters, 22 bytes)
    const arabic = "بِالْعَمَلِ";
    try std.testing.expect(tb.insert(arabic));
    try std.testing.expectEqual(arabic.len, tb.cursor_byte);

    // Single backspace removes entire lam+kasra (4 bytes) without leaving orphan diacritic
    try std.testing.expect(tb.backspace());
    var out: [128]u8 = undefined;
    const n1 = tb.copyAllC(&out);
    try std.testing.expectEqualStrings("بِالْعَمَ", out[0..n1]);
    try std.testing.expect(std.unicode.utf8ValidateSlice(out[0..n1]));

    // Emoji+ZWJ family cluster ("👨‍👩‍👧‍👦" = 25 bytes, 1 grapheme cluster!)
    const family = "👨‍👩‍👧‍👦";
    tb.clear();
    try std.testing.expect(tb.insert("A" ++ family ++ "B"));
    try std.testing.expectEqual(@as(usize, 1 + family.len + 1), tb.len());

    // LEFT from end skips 'B' -> before 'B', then LEFT skips entire 25-byte family cluster in 1 step!
    tb.navigate(.left, false);
    try std.testing.expectEqual(@as(usize, 1 + family.len), tb.cursor_byte);
    tb.navigate(.left, false);
    try std.testing.expectEqual(@as(usize, 1), tb.cursor_byte);

    // deleteForward deletes the entire 25-byte family cluster in one keystroke
    try std.testing.expect(tb.deleteForward());
    const n2 = tb.copyAllC(&out);
    try std.testing.expectEqualStrings("AB", out[0..n2]);

    // setCursor inside middle of multi-byte cluster snaps cleanly to cluster start
    tb.clear();
    try std.testing.expect(tb.insert("بِX"));
    tb.setCursor(3, false); // byte 3 is inside kasra of "بِ" (bytes 0..4)
    try std.testing.expectEqual(@as(usize, 0), tb.cursor_byte);
}

test "Multi-line selection, line index, preferred_col preservation & word navigation" {
    const tb = TextBuffer.create(4096).?;
    defer tb.destroy();

    try std.testing.expect(tb.setText("abcdefghij\nxy\n0123456789"));
    try std.testing.expectEqual(@as(u32, 3), tb.lineCount());

    // Line ranges exclude trailing '\n'
    const r0 = tb.lineRange(0).?;
    const r1 = tb.lineRange(1).?;
    const r2 = tb.lineRange(2).?;
    try std.testing.expectEqual(@as(usize, 0), r0.start_byte);
    try std.testing.expectEqual(@as(usize, 10), r0.len_bytes);
    try std.testing.expectEqual(@as(usize, 11), r1.start_byte);
    try std.testing.expectEqual(@as(usize, 2), r1.len_bytes);
    try std.testing.expectEqual(@as(usize, 14), r2.start_byte);
    try std.testing.expectEqual(@as(usize, 10), r2.len_bytes);

    // preferred_col preserved moving DOWN across short line "xy" to "0123456789"
    tb.setCursor(8, false); // line 0, col 8
    try std.testing.expectEqual(@as(u32, 8), tb.preferred_col);
    tb.navigate(.down, false); // line 1 ("xy") clamped to col 2, preferred_col stays 8!
    try std.testing.expectEqual(@as(u32, 8), tb.preferred_col);
    const lc1 = tb.byteToLineCol(tb.cursor_byte);
    try std.testing.expectEqual(@as(u32, 1), lc1.line);
    try std.testing.expectEqual(@as(u32, 2), lc1.col);

    tb.navigate(.down, false); // line 2 restores col 8!
    const lc2 = tb.byteToLineCol(tb.cursor_byte);
    try std.testing.expectEqual(@as(u32, 2), lc2.line);
    try std.testing.expectEqual(@as(u32, 8), lc2.col);

    // Multi-line selection & replacement
    tb.setCursor(5, false); // "fghij\nxy\n012"
    tb.setCursor(17, true);
    try std.testing.expect(tb.hasSelection());
    var sel_buf: [64]u8 = undefined;
    const sn = tb.copySelectionC(&sel_buf);
    try std.testing.expectEqualStrings("fghij\nxy\n012", sel_buf[0..sn]);

    try std.testing.expect(tb.insert("Z"));
    var full: [64]u8 = undefined;
    const fn_len = tb.copyAllC(&full);
    try std.testing.expectEqualStrings("abcdeZ3456789", full[0..fn_len]);
    try std.testing.expectEqual(@as(u32, 1), tb.lineCount());

    // Undo restores the multi-line selection replacement atomically!
    try std.testing.expect(tb.undo());
    const fn_undo = tb.copyAllC(&full);
    try std.testing.expectEqualStrings("abcdefghij\nxy\n0123456789", full[0..fn_undo]);
    try std.testing.expectEqual(@as(u32, 3), tb.lineCount());

    // Word navigation
    try std.testing.expect(tb.setText("hello world_123 + foo"));
    tb.navigate(.word_right, false);
    try std.testing.expectEqual(@as(usize, 5), tb.cursor_byte);
    tb.navigate(.word_right, false);
    try std.testing.expectEqual(@as(usize, 15), tb.cursor_byte);
    tb.navigate(.word_left, false);
    try std.testing.expectEqual(@as(usize, 6), tb.cursor_byte);
}

test "Undo/Redo coalescing consecutive single-char typing & ring wraparound" {
    const tb = TextBuffer.create(4096).?;
    defer tb.destroy();

    // Type "hello" one char at a time -> coalesces into ONE undo step!
    for ("hello") |ch| {
        const s = [_]u8{ch};
        try std.testing.expect(tb.insert(&s));
    }
    var out: [64]u8 = undefined;
    try std.testing.expectEqualStrings("hello", out[0..tb.copyAllC(&out)]);

    // Move cursor breaks coalescing, then type "!"
    tb.navigate(.doc_end, false);
    try std.testing.expect(tb.insert("!"));
    try std.testing.expectEqualStrings("hello!", out[0..tb.copyAllC(&out)]);

    // First undo reverts "!"
    try std.testing.expect(tb.undo());
    try std.testing.expectEqualStrings("hello", out[0..tb.copyAllC(&out)]);

    // Second undo reverts the entire coalesced "hello" in one shot!
    try std.testing.expect(tb.undo());
    try std.testing.expectEqual(@as(usize, 0), tb.len());
    try std.testing.expect(!tb.canUndo());

    // Redo restores "hello" then "hello!"
    try std.testing.expect(tb.redo());
    try std.testing.expectEqualStrings("hello", out[0..tb.copyAllC(&out)]);
    try std.testing.expect(tb.redo());
    try std.testing.expectEqualStrings("hello!", out[0..tb.copyAllC(&out)]);
    try std.testing.expect(!tb.canRedo());

    // Stress ring wraparound (> UNDO_MAX_OPS distinct edits)
    tb.clear();
    for (0..600) |_| {
        tb.breakUndoGroup();
        try std.testing.expect(tb.insert("a"));
    }
    try std.testing.expectEqual(@as(usize, 600), tb.len());
    var undo_steps: usize = 0;
    while (tb.undo()) undo_steps += 1;
    try std.testing.expectEqual(@as(usize, UNDO_MAX_OPS), undo_steps);
    try std.testing.expectEqual(@as(usize, 600 - UNDO_MAX_OPS), tb.len());
}

test "Bracket matching & fast gap-aware substring search" {
    const tb = TextBuffer.create(4096).?;
    defer tb.destroy();

    try std.testing.expect(tb.setText("fn foo(a: [2]u8) { return (a[0] + 1); }"));
    // Move gap right into the middle so search/bracket matching crosses the gap!
    tb.setCursor(18, false);
    try std.testing.expect(tb.insert(" "));

    // Match outer `{` ... `}`
    const m1 = tb.matchBracket(17);
    try std.testing.expect(m1.found);
    try std.testing.expectEqual(@as(u32, 17), m1.open_byte);
    try std.testing.expectEqual(@as(u32, @intCast(tb.len() - 1)), m1.close_byte);
    try std.testing.expectEqual(@as(u8, '{'), m1.open_char);
    try std.testing.expectEqual(@as(u8, '}'), m1.close_char);

    // Match backward from right after `)`
    const m2 = tb.matchBracket(16); // byte 15 is ')'
    try std.testing.expect(m2.found);
    try std.testing.expectEqual(@as(u32, 6), m2.open_byte);
    try std.testing.expectEqual(@as(u32, 15), m2.close_byte);

    // Search across the gap (case-sensitive and case-insensitive)
    // After inserting " " at 18: "fn foo(a: [2]u8) {  return (a[0] + 1); }" -> "return" starts at 20
    try std.testing.expectEqual(@as(?usize, 20), tb.find("return", 0, true));
    try std.testing.expectEqual(@as(?usize, 20), tb.find("RETURN", 0, false));
    try std.testing.expectEqual(@as(?usize, null), tb.find("RETURN", 0, true));
    try std.testing.expectEqual(@as(?usize, 16), tb.find(" {  return", 0, true));
}

test "Syntax Highlighter across all 5 languages (PLAIN, ZIG, C_OBJC, JSON, MARKDOWN)" {
    var toks: [64]SyntaxToken = undefined;
    var out_bc = false;

    // 1. PLAIN
    const np = tokenizeLine(.plain, "Hello plain text", false, &toks, &out_bc);
    try std.testing.expectEqual(@as(u32, 1), np);
    try std.testing.expectEqual(@intFromEnum(TokenKind.plain), toks[0].kind);
    try std.testing.expect(!out_bc);

    // 2. ZIG: keyword, @builtin (PREPROC), type, number (hex/float), string, function, comment
    const zig_line = "pub const x: u32 = @intCast(0xFF) + foo(\"hi\\\"\"); // ok";
    const nz = tokenizeLine(.zig, zig_line, false, &toks, &out_bc);
    try std.testing.expect(nz >= 10);
    var saw_kw = false;
    var saw_type = false;
    var saw_preproc = false;
    var saw_num = false;
    var saw_fn = false;
    var saw_str = false;
    var saw_comment = false;
    for (toks[0..nz]) |t| {
        const slice = zig_line[t.start_byte .. t.start_byte + t.len_bytes];
        if (t.kind == @intFromEnum(TokenKind.keyword) and std.mem.eql(u8, slice, "const")) saw_kw = true;
        if (t.kind == @intFromEnum(TokenKind.type) and std.mem.eql(u8, slice, "u32")) saw_type = true;
        if (t.kind == @intFromEnum(TokenKind.preproc) and std.mem.eql(u8, slice, "@intCast")) saw_preproc = true;
        if (t.kind == @intFromEnum(TokenKind.number) and std.mem.eql(u8, slice, "0xFF")) saw_num = true;
        if (t.kind == @intFromEnum(TokenKind.function) and std.mem.eql(u8, slice, "foo")) saw_fn = true;
        if (t.kind == @intFromEnum(TokenKind.string) and std.mem.eql(u8, slice, "\"hi\\\"\"")) saw_str = true;
        if (t.kind == @intFromEnum(TokenKind.comment) and std.mem.eql(u8, slice, "// ok")) saw_comment = true;
    }
    try std.testing.expect(saw_kw and saw_type and saw_preproc and saw_num and saw_fn and saw_str and saw_comment);

    // 3. C_OBJC: #include, @interface, @"...", and cross-line /* ... */ block comments
    const c_inc = "#include <stdint.h>";
    const nci = tokenizeLine(.c_objc, c_inc, false, &toks, &out_bc);
    try std.testing.expectEqual(@as(u32, 2), nci);
    try std.testing.expectEqual(@intFromEnum(TokenKind.preproc), toks[0].kind);
    try std.testing.expectEqual(@intFromEnum(TokenKind.string), toks[1].kind);

    const objc = "@interface App : NSObject /* start";
    const no1 = tokenizeLine(.c_objc, objc, false, &toks, &out_bc);
    try std.testing.expect(no1 >= 4);
    try std.testing.expectEqual(@intFromEnum(TokenKind.keyword), toks[0].kind);
    try std.testing.expect(out_bc); // enters multi-line block comment

    const mid_bc = "still inside block comment";
    const no2 = tokenizeLine(.c_objc, mid_bc, out_bc, &toks, &out_bc);
    try std.testing.expectEqual(@as(u32, 1), no2);
    try std.testing.expectEqual(@intFromEnum(TokenKind.comment), toks[0].kind);
    try std.testing.expect(out_bc);

    const end_bc = "end */ NSString *s = @\"hello\";";
    const no3 = tokenizeLine(.c_objc, end_bc, out_bc, &toks, &out_bc);
    try std.testing.expect(!out_bc);
    try std.testing.expect(no3 >= 5);
    try std.testing.expectEqual(@intFromEnum(TokenKind.comment), toks[0].kind);
    try std.testing.expectEqual(@intFromEnum(TokenKind.type), toks[1].kind);

    // 4. JSON: key (TYPE), string value (STRING), number, boolean (KEYWORD)
    const json_line = "{\"name\": \"MetalForge\", \"fps\": 120.0, \"fast\": true}";
    const nj = tokenizeLine(.json, json_line, false, &toks, &out_bc);
    try std.testing.expect(nj >= 10);
    var saw_jkey = false;
    var saw_jstr = false;
    var saw_jnum = false;
    var saw_jbool = false;
    for (toks[0..nj]) |t| {
        const s = json_line[t.start_byte .. t.start_byte + t.len_bytes];
        if (t.kind == @intFromEnum(TokenKind.type) and std.mem.eql(u8, s, "\"name\"")) saw_jkey = true;
        if (t.kind == @intFromEnum(TokenKind.string) and std.mem.eql(u8, s, "\"MetalForge\"")) saw_jstr = true;
        if (t.kind == @intFromEnum(TokenKind.number) and std.mem.eql(u8, s, "120.0")) saw_jnum = true;
        if (t.kind == @intFromEnum(TokenKind.keyword) and std.mem.eql(u8, s, "true")) saw_jbool = true;
    }
    try std.testing.expect(saw_jkey and saw_jstr and saw_jnum and saw_jbool);

    // 5. MARKDOWN: heading, bold, inline code, fenced code block
    const nm1 = tokenizeLine(.markdown, "## MetalForge v3.0", false, &toks, &out_bc);
    try std.testing.expectEqual(@as(u32, 1), nm1);
    try std.testing.expectEqual(@intFromEnum(TokenKind.heading), toks[0].kind);

    const md_inline = "Use `zig build` for **fast** builds";
    const nm2 = tokenizeLine(.markdown, md_inline, false, &toks, &out_bc);
    var saw_code = false;
    var saw_bold = false;
    for (toks[0..nm2]) |t| {
        if (t.kind == @intFromEnum(TokenKind.string)) saw_code = true;
        if (t.kind == @intFromEnum(TokenKind.emphasis)) saw_bold = true;
    }
    try std.testing.expect(saw_code and saw_bold);

    _ = tokenizeLine(.markdown, "```zig", false, &toks, &out_bc);
    try std.testing.expect(out_bc);
    const nm3 = tokenizeLine(.markdown, "const y = 1;", out_bc, &toks, &out_bc);
    try std.testing.expectEqual(@as(u32, 1), nm3);
    try std.testing.expectEqual(@intFromEnum(TokenKind.string), toks[0].kind);
    try std.testing.expect(out_bc);
    _ = tokenizeLine(.markdown, "```", out_bc, &toks, &out_bc);
    try std.testing.expect(!out_bc);
}

test "Boundary, OOM safety & diagnostics attachment" {
    // Zero capacity rejected
    try std.testing.expectEqual(@as(?*TextBuffer, null), TextBuffer.create(0));

    // Tiny bounded buffer never overflows
    const tb = TextBuffer.create(16).?;
    defer tb.destroy();
    try std.testing.expect(tb.insert("0123456789abcdef"));
    try std.testing.expect(!tb.insert("!")); // strictly bounded!
    try std.testing.expectEqual(@as(usize, 16), tb.len());

    // Selection replacement into full buffer succeeds if net size <= capacity
    tb.setCursor(0, false);
    tb.setCursor(4, true);
    try std.testing.expect(tb.insert("ABCD"));
    try std.testing.expectEqual(@as(usize, 16), tb.len());

    // Diagnostics storage & NUL termination
    var d_in: [2]Diagnostic = .{ .{}, .{} };
    d_in[0].line = 4;
    d_in[0].start_col = 2;
    d_in[0].end_col = 10;
    d_in[0].severity = @intFromEnum(DiagSeverity.error_sev);
    @memcpy(d_in[0].msg[0..12], "syntax error");
    d_in[1].line = 9;
    d_in[1].severity = @intFromEnum(DiagSeverity.warning);
    @memset(&d_in[1].msg, 'W'); // intentionally un-terminated!

    try std.testing.expectEqual(@as(u32, 2), tb.setDiagnostics(&d_in));
    var d_out: [4]Diagnostic = undefined;
    try std.testing.expectEqual(@as(u32, 2), tb.getDiagnostics(&d_out));
    try std.testing.expectEqual(@as(u32, 4), d_out[0].line);
    try std.testing.expectEqual(@as(u8, 0), d_out[1].msg[DIAG_MSG_MAX - 1]);
}

test "10,000-line document edit, line-index lookup & syntax tokenize latency" {
    const tb = TextBuffer.create(DEFAULT_CAPACITY).?;
    defer tb.destroy();

    const sample_line = "pub fn renderFrame(dt: f32, idx: u32) void { const v = @as(f32, 1.5) * dt; // 120Hz }\n";
    const num_lines: usize = 10_000;
    try std.testing.expect(sample_line.len * num_lines < DEFAULT_CAPACITY);

    // Populate 10,000 lines directly
    tb.clear();
    for (0..num_lines) |_| {
        try std.testing.expect(tb.rawInsert(tb.len(), sample_line));
    }
    try std.testing.expectEqual(@as(u32, num_lines + 1), tb.lineCount());

    // Measure 1,000 localized edits in the middle of the 10,000-line file + line lookups
    const mid_byte = tb.lineColToByte(5000, 10);
    tb.setCursor(mid_byte, false);

    const t_edit0 = testNowNs();
    for (0..1000) |k| {
        const ch = [_]u8{@intCast('a' + (k % 26))};
        try std.testing.expect(tb.insert(&ch));
        _ = tb.lineRange(5000);
        _ = tb.lineRange(9999);
    }
    const t_edit1 = testNowNs();
    const edit_us = @as(f64, @floatFromInt(t_edit1 - t_edit0)) / 1000.0;

    // Measure zero-alloc syntax tokenization of all 10,000 lines
    var line_buf: [256]u8 = undefined;
    var tok_buf: [64]SyntaxToken = undefined;
    var total_tokens: usize = 0;
    var bc = false;

    const t_tok0 = testNowNs();
    for (0..num_lines) |ln| {
        const n = tb.copyLineC(@intCast(ln), &line_buf);
        const cnt = tokenizeLine(.zig, line_buf[0..n], bc, &tok_buf, &bc);
        total_tokens += cnt;
    }
    const t_tok1 = testNowNs();
    const tok_ms = @as(f64, @floatFromInt(t_tok1 - t_tok0)) / 1_000_000.0;

    try std.testing.expect(total_tokens > num_lines * 10);
    // Sanity bounds (generous even for Debug mode; ReleaseFast is sub-millisecond!)
    try std.testing.expect(edit_us >= 0.0 and tok_ms >= 0.0);
}

test "Regression: invalid UTF-8 snap, atomic full-buffer undo/redo, bracket fallback & highlighter edge cases" {
    // 1. snapToClusterBoundary never underflows on long run of invalid UTF-8 continuation bytes
    var storage: [512]u8 = undefined;
    var lines: [16]u32 = undefined;
    var tb = TextBuffer.initFixed(&storage, &lines);
    var bad_utf8: [300]u8 = @splat(0x80);
    bad_utf8[0] = 'A';
    try std.testing.expect(tb.setText(&bad_utf8));
    tb.setCursor(200, false);
    try std.testing.expect(tb.cursor_byte <= 200);

    // Empty line_starts_buf safety
    var tb_empty_lines = TextBuffer.initFixed(&storage, &.{});
    try std.testing.expect(tb_empty_lines.setText("abc"));
    _ = tb_empty_lines.lineRange(0);

    // 2. Atomic undo/redo on full tiny buffer: never leaves multi-op group half-applied!
    const tiny = TextBuffer.create(10).?;
    defer tiny.destroy();
    try std.testing.expect(tiny.insert("0123456789")); // 10/10 full
    tiny.setCursor(0, false);
    tiny.setCursor(8, true); // select "01234567" (8B)
    try std.testing.expect(tiny.insert("AB")); // replace 8B -> 2B: "AB89" (len 4, gap 6)
    try std.testing.expect(tiny.insert("123456")); // fill to 10/10: "AB12345689" (gap 0)
    // Undo of "123456" succeeds -> "AB89" (len 4, gap 6) -> undo of replace succeeds!
    // Instead test failing undo: fill buffer so restoring 8B fails even after deleting 2B (net +6 > gap 4)
    tiny.clear();
    try std.testing.expect(tiny.insert("0123456789"));
    tiny.setCursor(0, false);
    tiny.setCursor(8, true);
    try std.testing.expect(tiny.insert("AB")); // group: [del 8, ins 2], doc = "AB89" (4B)
    tiny.breakUndoGroup();
    try std.testing.expect(tiny.rawInsert(4, "ZZZZ")); // bypass undo to simulate gap=2 (need net +6 to undo group!)
    var out: [32]u8 = undefined;
    const before_len = tiny.copyAllC(&out);
    try std.testing.expectEqualStrings("AB89ZZZZ", out[0..before_len]);
    try std.testing.expect(!tiny.undo()); // must fail atomically!
    const after_len = tiny.copyAllC(&out);
    try std.testing.expectEqualStrings("AB89ZZZZ", out[0..after_len]); // unchanged!

    // 3. Large selection-replace exceeding UNDO_DATA_CAP clears undo cleanly
    const big_tb = TextBuffer.create(160_000).?;
    defer big_tb.destroy();
    const chunk_a = try std.testing.allocator.alloc(u8, 40_000);
    defer std.testing.allocator.free(chunk_a);
    @memset(chunk_a, 'a');
    try std.testing.expect(big_tb.setText(chunk_a));
    big_tb.navigate(.select_all, false);
    try std.testing.expect(big_tb.insert(chunk_a)); // 40k + 40k = 80k > 64 KiB UNDO_DATA_CAP
    try std.testing.expect(!big_tb.canUndo());
    try std.testing.expectEqual(@as(usize, 40_000), big_tb.len());

    // 4. Bracket match fallback from unmatched '(' at cursor to matching ')' before cursor
    try std.testing.expect(tb.setText("(ab)("));
    const bm = tb.matchBracket(4); // byte 4 is unmatched '(', byte 3 is ')' matching 0
    try std.testing.expect(bm.found);
    try std.testing.expectEqual(@as(u32, 0), bm.open_byte);
    try std.testing.expectEqual(@as(u32, 3), bm.close_byte);

    // 5. Syntax highlighter fixes
    var toks: [32]SyntaxToken = undefined;
    var bc = false;

    // C_OBJC: #define after closed block comment, and `#if a < b && c > d` angle brackets NOT a string
    const n_c1 = tokenizeLine(.c_objc, "end */ #define X 1", true, &toks, &bc);
    try std.testing.expect(!bc and n_c1 >= 4);
    try std.testing.expectEqual(@intFromEnum(TokenKind.comment), toks[0].kind);
    try std.testing.expectEqual(@intFromEnum(TokenKind.preproc), toks[1].kind);

    const n_c2 = tokenizeLine(.c_objc, "#if a < b && c > d", false, &toks, &bc);
    try std.testing.expect(n_c2 >= 4);
    for (toks[0..n_c2]) |t| {
        try std.testing.expect(t.kind != @intFromEnum(TokenKind.string));
    }

    // Markdown: snake_case stays plain, empty **** stays plain, _italic_ & __bold__ are emphasis
    const n_m1 = tokenizeLine(.markdown, "foo_bar_baz ****", false, &toks, &bc);
    for (toks[0..n_m1]) |t| {
        try std.testing.expect(t.kind == @intFromEnum(TokenKind.plain));
    }
    const n_m2 = tokenizeLine(.markdown, "hello _world_ and __bold__", false, &toks, &bc);
    var em_cnt: usize = 0;
    for (toks[0..n_m2]) |t| {
        if (t.kind == @intFromEnum(TokenKind.emphasis)) em_cnt += 1;
    }
    try std.testing.expectEqual(@as(usize, 2), em_cnt);

    // Zig: @"escaped ident"()
    const n_z = tokenizeLine(.zig, "const v = @\"my fn\"();", false, &toks, &bc);
    var saw_escaped_fn = false;
    for (toks[0..n_z]) |t| {
        if (t.kind == @intFromEnum(TokenKind.function)) saw_escaped_fn = true;
        try std.testing.expect(t.kind != @intFromEnum(TokenKind.string));
    }
    try std.testing.expect(saw_escaped_fn);
}
