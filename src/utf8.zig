const std = @import("std");
const simd = @import("simd.zig");

const Vec16 = @Vector(16, u8);

pub const ScriptInfo = extern struct {
    has_arabic: bool = false,
    has_rtl: bool = false,
    rtl_dominant: bool = false,
    has_combining_marks: bool = false,
    has_emoji: bool = false,
    codepoint_count: u32 = 0,
    cluster_count: u32 = 0,
};

pub fn isArabic(cp: u32) bool {
    return (cp >= 0x0600 and cp <= 0x06FF) or
        (cp >= 0x0750 and cp <= 0x077F) or
        (cp >= 0x08A0 and cp <= 0x08FF) or
        (cp >= 0xFB50 and cp <= 0xFDFF) or
        (cp >= 0xFE70 and cp <= 0xFEFF);
}

pub fn isArabicMark(cp: u32) bool {
    return (cp >= 0x0610 and cp <= 0x061A) or
        (cp >= 0x064B and cp <= 0x065F) or
        cp == 0x0670 or
        (cp >= 0x06D6 and cp <= 0x06ED);
}

pub fn isRtl(cp: u32) bool {
    return isArabic(cp) or
        (cp >= 0x0590 and cp <= 0x05FF) or // Hebrew
        (cp >= 0x0700 and cp <= 0x074F) or // Syriac
        (cp >= 0x0780 and cp <= 0x07BF); // Thaana
}

pub fn isCombining(cp: u32) bool {
    return isArabicMark(cp) or
        (cp >= 0x0300 and cp <= 0x036F) or // Combining Diacritical Marks
        (cp >= 0x0591 and cp <= 0x05BD) or // Hebrew points
        (cp >= 0xFE00 and cp <= 0xFE0F) or // Variation Selectors
        (cp >= 0x1F3FB and cp <= 0x1F3FF) or // Emoji skin tone modifiers
        cp == 0x200D; // Zero-Width Joiner
}

pub fn isEmoji(cp: u32) bool {
    return (cp >= 0x1F300 and cp <= 0x1FAFF) or
        (cp >= 0x2600 and cp <= 0x27BF);
}

fn isLtrStrong(cp: u32) bool {
    return (cp >= 'A' and cp <= 'Z') or
        (cp >= 'a' and cp <= 'z') or
        (cp >= 0x00C0 and cp <= 0x024F) or
        (cp >= 0x0370 and cp <= 0x052F);
}

/// Resilient single-codepoint UTF-8 decoder (never panics on invalid bytes).
pub const Decoded = struct { cp: u32, len: usize };

pub fn decodeOne(bytes: []const u8) Decoded {
    if (bytes.len == 0) return .{ .cp = 0, .len = 0 };
    const seq_len = std.unicode.utf8ByteSequenceLength(bytes[0]) catch return .{ .cp = 0xFFFD, .len = 1 };
    if (seq_len > bytes.len) return .{ .cp = 0xFFFD, .len = 1 };
    const cp = std.unicode.utf8Decode(bytes[0..seq_len]) catch return .{ .cp = 0xFFFD, .len = 1 };
    return .{ .cp = @as(u32, cp), .len = seq_len };
}

/// 16-byte `@Vector(16, u8)` ARM64 NEON ASCII fast check.
pub fn isAsciiFast(bytes: []const u8) bool {
    return simd.isAscii(bytes);
}

/// Fast 64-byte unrolled SIMD ASCII alphabetic counter for deferred LTR strong count.
inline fn countAsciiAlpha(bytes: []const u8) u32 {
    const bit5: Vec16 = @splat(0x20);
    const ch_a: Vec16 = @splat('a');
    const ch_z: Vec16 = @splat('z');
    const ones: Vec16 = @splat(1);
    const zeros: Vec16 = @splat(0);

    var total: u32 = 0;
    var i: usize = 0;
    while (i + 64 <= bytes.len) : (i += 64) {
        var acc: Vec16 = zeros;
        // Accumulate up to 64 * 60 = 3840 bytes (60 * 4 = 240 <= 255) before horizontal reduce
        var blk: usize = 0;
        while (blk < 60 and i + 64 <= bytes.len) : ({
            blk += 1;
            i += 64;
        }) {
            const l0 = @as(Vec16, bytes[i..][0..16].*) | bit5;
            const l1 = @as(Vec16, bytes[i + 16 ..][0..16].*) | bit5;
            const l2 = @as(Vec16, bytes[i + 32 ..][0..16].*) | bit5;
            const l3 = @as(Vec16, bytes[i + 48 ..][0..16].*) | bit5;
            acc += @select(u8, (l0 >= ch_a) & (l0 <= ch_z), ones, zeros);
            acc += @select(u8, (l1 >= ch_a) & (l1 <= ch_z), ones, zeros);
            acc += @select(u8, (l2 >= ch_a) & (l2 <= ch_z), ones, zeros);
            acc += @select(u8, (l3 >= ch_a) & (l3 <= ch_z), ones, zeros);
        }
        // Widen before reduce to prevent u8 overflow during horizontal sum
        const wide: @Vector(16, u16) = acc;
        total +|= @reduce(.Add, wide);
        if (i + 64 > bytes.len) break;
    }
    while (i + 16 <= bytes.len) : (i += 16) {
        const lo = @as(Vec16, bytes[i..][0..16].*) | bit5;
        const m = @select(u8, (lo >= ch_a) & (lo <= ch_z), ones, zeros);
        total +|= @reduce(.Add, m);
    }
    while (i < bytes.len) : (i += 1) {
        const lo = bytes[i] | 0x20;
        if (lo >= 'a' and lo <= 'z') total +|= 1;
    }
    return total;
}

pub fn analyze(bytes: []const u8) ScriptInfo {
    var info = ScriptInfo{};
    var i: usize = 0;

    // 64-byte unrolled NEON pure-ASCII prefix fast-skip:
    // Checks 64 bytes/iter via OR-reduction of high bit; if the entire slice is ASCII,
    // returns immediately without ever computing alpha counts (rtl_strong == 0 -> rtl_dominant == false).
    while (i + 64 <= bytes.len) : (i += 64) {
        const v0: Vec16 = bytes[i..][0..16].*;
        const v1: Vec16 = bytes[i + 16 ..][0..16].*;
        const v2: Vec16 = bytes[i + 32 ..][0..16].*;
        const v3: Vec16 = bytes[i + 48 ..][0..16].*;
        const any_hi = (v0 | v1) | (v2 | v3);
        if ((@reduce(.Or, any_hi) & 0x80) != 0) break;
    }
    while (i + 16 <= bytes.len) : (i += 16) {
        const v: Vec16 = bytes[i..][0..16].*;
        if ((@reduce(.Or, v) & 0x80) != 0) break;
    }
    while (i < bytes.len and bytes[i] < 0x80) : (i += 1) {}

    const ascii_prefix = i;
    const prefix_u32: u32 = @intCast(@min(ascii_prefix, std.math.maxInt(u32)));
    info.codepoint_count = prefix_u32;
    info.cluster_count = prefix_u32;
    if (i == bytes.len) return info;

    var rtl_strong: u32 = 0;
    var ltr_strong: u32 = 0;
    var prev_zwj = false;

    const bit5: Vec16 = @splat(0x20);
    const ch_a: Vec16 = @splat('a');
    const ch_z: Vec16 = @splat('z');
    const ones: Vec16 = @splat(1);
    const zeros: Vec16 = @splat(0);

    while (i < bytes.len) {
        // 64-byte unrolled NEON fast-skip for ASCII spans inside mixed text
        if (i + 64 <= bytes.len) {
            const v0: Vec16 = bytes[i..][0..16].*;
            const v1: Vec16 = bytes[i + 16 ..][0..16].*;
            const v2: Vec16 = bytes[i + 32 ..][0..16].*;
            const v3: Vec16 = bytes[i + 48 ..][0..16].*;
            if ((@reduce(.Or, (v0 | v1) | (v2 | v3)) & 0x80) == 0) {
                const l0 = v0 | bit5;
                const l1 = v1 | bit5;
                const l2 = v2 | bit5;
                const l3 = v3 | bit5;
                const s0 = @select(u8, (l0 >= ch_a) & (l0 <= ch_z), ones, zeros);
                const s1 = @select(u8, (l1 >= ch_a) & (l1 <= ch_z), ones, zeros);
                const s2 = @select(u8, (l2 >= ch_a) & (l2 <= ch_z), ones, zeros);
                const s3 = @select(u8, (l3 >= ch_a) & (l3 <= ch_z), ones, zeros);
                const sum_v = (s0 + s1) + (s2 + s3);
                const alpha_count: u32 = @reduce(.Add, sum_v);
                ltr_strong +|= alpha_count;
                info.codepoint_count +|= 64;
                info.cluster_count +|= if (prev_zwj and info.cluster_count > 0) 63 else 64;
                prev_zwj = false;
                i += 64;
                continue;
            }
        }

        // 16-byte ARM64 NEON fast path for shorter ASCII spans
        if (i + 16 <= bytes.len) {
            const v: Vec16 = bytes[i..][0..16].*;
            if (@reduce(.Or, v) < 0x80) {
                const lower = v | bit5;
                const is_alpha = (lower >= ch_a) & (lower <= ch_z);
                const alpha_count: u32 = @reduce(.Add, @select(u8, is_alpha, ones, zeros));
                ltr_strong +|= alpha_count;
                info.codepoint_count +|= 16;
                info.cluster_count +|= if (prev_zwj and info.cluster_count > 0) 15 else 16;
                prev_zwj = false;
                i += 16;
                continue;
            }
        }

        // Single-byte ASCII fast path for short tails or bytes before non-ASCII
        const b0 = bytes[i];
        if (b0 < 0x80) {
            i += 1;
            info.codepoint_count +|= 1;
            const lo = b0 | 0x20;
            if (lo >= 'a' and lo <= 'z') ltr_strong +|= 1;
            if (!prev_zwj or info.cluster_count == 0) info.cluster_count +|= 1;
            prev_zwj = false;
            continue;
        }

        const d = decodeOne(bytes[i..]);
        if (d.len == 0) break;
        i += d.len;
        info.codepoint_count +|= 1;

        const combining = isCombining(d.cp);
        if (isArabic(d.cp)) info.has_arabic = true;
        if (isRtl(d.cp)) {
            info.has_rtl = true;
            if (!combining) rtl_strong +|= 1;
        } else if (isLtrStrong(d.cp)) {
            ltr_strong +|= 1;
        }
        if (combining) info.has_combining_marks = true;
        if (isEmoji(d.cp)) info.has_emoji = true;

        const is_ext = combining or prev_zwj;
        if (!is_ext or info.cluster_count == 0) {
            info.cluster_count +|= 1;
        }
        prev_zwj = (d.cp == 0x200D);
    }

    // Only count ASCII letters in the initial ASCII prefix if RTL strong characters were found
    if (rtl_strong > 0 and ascii_prefix > 0) {
        ltr_strong +|= countAsciiAlpha(bytes[0..ascii_prefix]);
    }
    info.rtl_dominant = rtl_strong > 0 and rtl_strong >= ltr_strong;
    return info;
}

/// Returns start byte index of the grapheme/Harakat cluster immediately before `byte_index`.
pub fn prevCluster(bytes: []const u8, byte_index: usize) usize {
    const limit = @min(byte_index, bytes.len);
    if (limit == 0) return 0;

    var last_start: usize = 0;
    var cur_start: usize = 0;
    var i: usize = 0;
    var prev_zwj = false;

    while (i < limit) {
        if (bytes[i] < 0x80) {
            if (!prev_zwj) {
                last_start = cur_start;
                cur_start = i;
            }
            prev_zwj = false;
            i += 1;
            continue;
        }
        const d = decodeOne(bytes[i..]);
        if (d.len == 0) break;
        const is_ext = (i > 0) and (isCombining(d.cp) or prev_zwj);
        if (!is_ext) {
            last_start = cur_start;
            cur_start = i;
        }
        prev_zwj = (d.cp == 0x200D);
        i += d.len;
    }
    return if (cur_start < limit) cur_start else last_start;
}

/// Returns end byte index of the grapheme/Harakat cluster starting at `byte_index`.
pub fn nextCluster(bytes: []const u8, byte_index: usize) usize {
    if (byte_index >= bytes.len) return bytes.len;
    var i = byte_index;
    const first = decodeOne(bytes[i..]);
    if (first.len == 0) return bytes.len;
    i += first.len;
    var prev_zwj = (first.cp == 0x200D);

    while (i < bytes.len) {
        const d = decodeOne(bytes[i..]);
        if (d.len == 0) break;
        if (!isCombining(d.cp) and !prev_zwj) break;
        prev_zwj = (d.cp == 0x200D);
        i += d.len;
    }
    return i;
}

pub fn truncateClusters(bytes: []const u8, max_clusters: usize, out: []u8) usize {
    if (out.len == 0) return 0;
    const ellipsis = "\xE2\x80\xA6"; // U+2026 '…'
    var i: usize = 0;
    var clusters: usize = 0;

    while (i < bytes.len and clusters < max_clusters) {
        const next = nextCluster(bytes, i);
        if (next == i) break;
        clusters += 1;
        i = next;
    }

    if (i >= bytes.len and bytes.len < out.len) {
        @memcpy(out[0..bytes.len], bytes);
        out[bytes.len] = 0;
        return bytes.len;
    }

    const avail = if (out.len > ellipsis.len + 1) out.len - ellipsis.len - 1 else 0;
    var cut = @min(i, avail);
    // Ensure cut lies on a cluster boundary
    if (cut < i) {
        var walk: usize = 0;
        while (walk < cut) {
            const nxt = nextCluster(bytes, walk);
            if (nxt <= walk or nxt > cut) break;
            walk = nxt;
        }
        cut = walk;
    }
    @memcpy(out[0..cut], bytes[0..cut]);
    if (cut + ellipsis.len < out.len) {
        @memcpy(out[cut .. cut + ellipsis.len], ellipsis);
        out[cut + ellipsis.len] = 0;
        return cut + ellipsis.len;
    }
    out[cut] = 0;
    return cut;
}

pub fn bidiIsolate(bytes: []const u8, out: []u8) usize {
    if (out.len == 0) return 0;
    const fsi = "\xE2\x81\xA8"; // U+2068 First-Strong Isolate
    const pdi = "\xE2\x81\xA9"; // U+2069 Pop Directional Isolate
    if (out.len < fsi.len + pdi.len + 1) {
        out[0] = 0;
        return 0;
    }
    const max_body = out.len - fsi.len - pdi.len - 1;
    var body_len = @min(bytes.len, max_body);
    if (body_len < bytes.len) {
        var walk: usize = 0;
        while (walk < body_len) {
            const nxt = nextCluster(bytes, walk);
            if (nxt <= walk or nxt > body_len) break;
            walk = nxt;
        }
        body_len = walk;
    }
    @memcpy(out[0..fsi.len], fsi);
    @memcpy(out[fsi.len .. fsi.len + body_len], bytes[0..body_len]);
    @memcpy(out[fsi.len + body_len .. fsi.len + body_len + pdi.len], pdi);
    const total = fsi.len + body_len + pdi.len;
    out[total] = 0;
    return total;
}

// =========================================================================
// C-ABI Exports (mf_utf8.h)
// =========================================================================
export fn mf_cp_is_arabic(cp: u32) bool {
    return isArabic(cp);
}
export fn mf_cp_is_arabic_mark(cp: u32) bool {
    return isArabicMark(cp);
}
export fn mf_cp_is_rtl(cp: u32) bool {
    return isRtl(cp);
}
export fn mf_cp_is_combining(cp: u32) bool {
    return isCombining(cp);
}
export fn mf_cp_is_emoji(cp: u32) bool {
    return isEmoji(cp);
}

export fn mf_utf8_analyze(utf8: ?[*:0]const u8, byte_len: usize) ScriptInfo {
    const ptr = utf8 orelse return .{};
    const len = if (byte_len > 0) byte_len else std.mem.len(ptr);
    return analyze(ptr[0..len]);
}

export fn mf_utf8_is_ascii(utf8: ?[*]const u8, byte_len: usize) bool {
    if (byte_len == 0) return true;
    const ptr = utf8 orelse return true;
    return isAsciiFast(ptr[0..byte_len]);
}

export fn mf_utf8_prev_cluster(utf8: ?[*]const u8, byte_len: usize, byte_index: usize) usize {
    const ptr = utf8 orelse return 0;
    return prevCluster(ptr[0..byte_len], byte_index);
}

export fn mf_utf8_next_cluster(utf8: ?[*]const u8, byte_len: usize, byte_index: usize) usize {
    const ptr = utf8 orelse return 0;
    return nextCluster(ptr[0..byte_len], byte_index);
}

export fn mf_utf8_truncate_clusters(utf8: ?[*:0]const u8, max_clusters: usize, out: ?[*]u8, out_cap: usize) usize {
    const src = utf8 orelse return 0;
    const dst = out orelse return 0;
    if (out_cap == 0) return 0;
    return truncateClusters(std.mem.span(src), max_clusters, dst[0..out_cap]);
}

export fn mf_utf8_bidi_isolate(utf8: ?[*:0]const u8, out: ?[*]u8, out_cap: usize) usize {
    const src = utf8 orelse return 0;
    const dst = out orelse return 0;
    if (out_cap == 0) return 0;
    return bidiIsolate(std.mem.span(src), dst[0..out_cap]);
}

// =========================================================================
// Zig Native Tests
// =========================================================================
test "Arabic Harakat script detection and cluster boundaries" {
    // "بِالْعَمَلِ" (ba+kasra, alif, lam+sukun, ayn+fatha, mim+fatha, lam+kasra) = 10 codepoints, 6 clusters
    const vocalized = "بِالْعَمَلِ";
    const info = analyze(vocalized);
    try std.testing.expect(info.has_arabic);
    try std.testing.expect(info.has_rtl);
    try std.testing.expect(info.rtl_dominant);
    try std.testing.expect(info.has_combining_marks);
    try std.testing.expectEqual(@as(u32, 11), info.codepoint_count);
    try std.testing.expectEqual(@as(u32, 6), info.cluster_count);

    // Stepping back one cluster from end removes lam+kasra together (4 bytes), never leaving orphaned kasra
    const prev = prevCluster(vocalized, vocalized.len);
    try std.testing.expectEqualStrings("بِالْعَمَ", vocalized[0..prev]);

    // Cluster-safe truncation keeps whole Arabic letter+diacritic clusters
    var buf: [64]u8 = undefined;
    const n = truncateClusters(vocalized, 3, &buf);
    try std.testing.expectEqualStrings("بِالْ…", buf[0..n]);
}

test "Mixed Latin + Arabic + Emoji + BiDi isolation" {
    const mixed = "19. إتقان النصوص المشكّلة 🚀";
    const info = analyze(mixed);
    try std.testing.expect(info.has_arabic);
    try std.testing.expect(info.has_emoji);
    try std.testing.expect(info.has_combining_marks);
    try std.testing.expect(info.rtl_dominant);

    var iso: [128]u8 = undefined;
    const n = bidiIsolate("صف الارتكاز", &iso);
    try std.testing.expect(std.mem.startsWith(u8, iso[0..n], "\xE2\x81\xA8"));
    try std.testing.expect(std.mem.endsWith(u8, iso[0..n], "\xE2\x81\xA9"));
}

test "Regression: truncateClusters & bidiIsolate never split UTF-8/clusters on small buffers" {
    const vocalized = "بِالْعَمَلِ"; // 22 bytes, 6 clusters
    // Small output buffer when max_clusters >= cluster_count must still truncate on valid cluster boundary
    var small: [10]u8 = undefined;
    const n1 = truncateClusters(vocalized, 20, &small);
    try std.testing.expect(std.unicode.utf8ValidateSlice(small[0..n1]));
    try std.testing.expect(std.mem.endsWith(u8, small[0..n1], "\xE2\x80\xA6"));

    // bidiIsolate on small buffer must preserve valid UTF-8 and PDI terminator
    var small_iso: [12]u8 = undefined; // FSI(3) + body(<=5) + PDI(3) + NUL(1)
    const n2 = bidiIsolate(vocalized, &small_iso);
    try std.testing.expect(std.unicode.utf8ValidateSlice(small_iso[0..n2]));
    try std.testing.expect(std.mem.startsWith(u8, small_iso[0..n2], "\xE2\x81\xA8"));
    try std.testing.expect(std.mem.endsWith(u8, small_iso[0..n2], "\xE2\x81\xA9"));

    // prevCluster from inside a multi-byte combining mark returns start of the whole cluster
    const ba_kasra = "بِ"; // 4 bytes: ba(2) + kasra(2)
    try std.testing.expectEqual(@as(usize, 0), prevCluster(ba_kasra, 3));
}

fn analyzeScalarRef(bytes: []const u8) ScriptInfo {
    var info = ScriptInfo{};
    var rtl_strong: u32 = 0;
    var ltr_strong: u32 = 0;
    var i: usize = 0;
    var prev_zwj = false;
    while (i < bytes.len) {
        const d = decodeOne(bytes[i..]);
        if (d.len == 0) break;
        i += d.len;
        info.codepoint_count += 1;
        const combining = isCombining(d.cp);
        if (isArabic(d.cp)) info.has_arabic = true;
        if (isRtl(d.cp)) {
            info.has_rtl = true;
            if (!combining) rtl_strong +|= 1;
        } else if (isLtrStrong(d.cp)) {
            ltr_strong +|= 1;
        }
        if (combining) info.has_combining_marks = true;
        if (isEmoji(d.cp)) info.has_emoji = true;
        const is_ext = combining or prev_zwj;
        if (!is_ext or info.cluster_count == 0) info.cluster_count += 1;
        prev_zwj = (d.cp == 0x200D);
    }
    info.rtl_dominant = rtl_strong > 0 and rtl_strong >= ltr_strong;
    return info;
}

test "NEON 16-byte UTF-8 analyze matches scalar reference across ASCII, Arabic, Hebrew, CJK, Emoji+ZWJ & invalid UTF-8" {
    const cases = [_][]const u8{
        "",
        "A",
        "0123456789ABCDEF",
        "MetalForge ARM64 NEON 16-byte ASCII fast path! 1234567890 @#$%^&*()",
        "بِالْعَمَلِ مع MetalForge 120Hz ProMotion Renderer",
        "שָׁלוֹם עוֹלָם Hebrew with Niqqud and English 12345678901234567890",
        "日本語と中文のテキスト 12345678901234567890 ABCDEFGHIJKLMNOPQRSTUVWXYZ",
        "Family: 👨‍👩‍👧‍👦 Coder: 👩🏽‍💻 Sparkle: ✨ ASCII tail 0123456789abcdef",
        "👨\xE2\x80\x8DABCDEFGHIJKLMNOPQRST", // ZWJ immediately followed by 20 ASCII bytes!
        "cafe\xCC\x81 + long ascii padding 0123456789abcdef0123456789abcdef",
        "\xFF\xFE\xC0\xAF invalid UTF-8 followed by 32 ASCII bytes: 0123456789abcdef",
    };

    for (cases) |s| {
        const expected = analyzeScalarRef(s);
        const actual = analyze(s);
        try std.testing.expectEqual(expected, actual);
    }

    // Verify all 128 ASCII byte values across multiple alignments
    var all_ascii: [128]u8 = undefined;
    for (0..128) |b| all_ascii[b] = @intCast(b);
    for (0..17) |off| {
        try std.testing.expect(isAsciiFast(all_ascii[off..]));
        try std.testing.expectEqual(analyzeScalarRef(all_ascii[off..]), analyze(all_ascii[off..]));
    }
    try std.testing.expect(!isAsciiFast("hello 🚀 world"));
}

test "Regression: Hebrew Niqqud combining marks excluded from strong RTL count & prevCluster ASCII fast path" {
    // 1 Hebrew letter (Alef U+05D0) + 4 Hebrew Niqqud combining marks (U+05B0..U+05B3) + 2 Latin letters "AB"
    // Strong RTL = 1, Strong LTR = 2 -> rtl_dominant MUST be false!
    const s = "\xD7\x90\xD6\xB0\xD6\xB1\xD6\xB2\xD6\xB3AB";
    const info = analyze(s);
    try std.testing.expect(info.has_rtl);
    try std.testing.expect(info.has_combining_marks);
    try std.testing.expect(!info.rtl_dominant);
    try std.testing.expectEqual(@as(u32, 3), info.cluster_count);
    try std.testing.expectEqual(analyzeScalarRef(s), info);

    // prevCluster stepping backwards across ASCII + combining + ASCII
    const mixed = "abc\xCC\x81xyz";
    var pos: usize = mixed.len;
    pos = prevCluster(mixed, pos);
    try std.testing.expectEqual(@as(usize, mixed.len - 1), pos); // 'z'
    pos = prevCluster(mixed, pos);
    try std.testing.expectEqual(@as(usize, mixed.len - 2), pos); // 'y'
    pos = prevCluster(mixed, pos);
    try std.testing.expectEqual(@as(usize, mixed.len - 3), pos); // 'x'
    pos = prevCluster(mixed, pos);
    try std.testing.expectEqual(@as(usize, 2), pos); // "c\u0301" cluster

    // C-ABI struct layout parity check (must match _Static_assert in tests/test_simd_telemetry.c)
    try std.testing.expectEqual(@as(usize, 16), @sizeOf(ScriptInfo));
}
