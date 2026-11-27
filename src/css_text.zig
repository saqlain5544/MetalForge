const std = @import("std");
const math = std.math;
const T = @import("css_types.zig");
const utf8 = @import("utf8.zig");

const MAX_WORDS: usize = 512;

const Word = struct {
    start: u32 = 0,
    end: u32 = 0,
    width: f32 = 0.0,
    space_after: f32 = 0.0,
    hard_break_after: bool = false,
};

inline fn countClusters(text: []const u8) usize {
    if (utf8.isAsciiFast(text)) return text.len;
    var clusters: usize = 0;
    var i: usize = 0;
    while (i < text.len) {
        const nxt = utf8.nextCluster(text, i);
        i = if (nxt > i) nxt else i + 1;
        clusters += 1;
    }
    return clusters;
}

fn measureRun(
    text: []const u8,
    typo: *const T.CssTypography,
    advance_fn: T.CssTextAdvanceFn,
    advance_ctx: ?*anyopaque,
) f32 {
    if (text.len == 0) return 0.0;
    const ls = T.finiteOr(typo.letter_spacing, 0.0);
    const has_ls = @abs(ls) > 1e-4;
    if (advance_fn) |af| {
        const base_w: f32 = @max(0.0, T.finiteOr(af(text.ptr, text.len, advance_ctx), 0.0));
        if (has_ls) {
            const clusters = countClusters(text);
            if (clusters > 1) return @max(0.0, base_w + ls * @as(f32, @floatFromInt(clusters - 1)));
        }
        return base_w;
    } else {
        const fs = @max(6.0, T.finiteOr(typo.font_size.value, 14.0));
        const clusters = countClusters(text);
        const base_w = @as(f32, @floatFromInt(clusters)) * fs * 0.56;
        if (has_ls and clusters > 1) {
            return @max(0.0, base_w + ls * @as(f32, @floatFromInt(clusters - 1)));
        }
        return base_w;
    }
}

/// Clamp `n` down to a valid UTF-8 codepoint boundary so truncation never produces invalid UTF-8.
fn clampUtf8Boundary(src: []const u8, max_bytes: usize) usize {
    var n = @min(src.len, max_bytes);
    if (n < src.len) {
        while (n > 0 and (src[n] & 0xC0) == 0x80) : (n -= 1) {}
    }
    return n;
}

/// Apply CSS text-transform (UPPERCASE / LOWERCASE / CAPITALIZE) into `out_buf`.
/// Safe on multi-byte UTF-8: truncation always snaps to a codepoint boundary.
pub fn transformText(src: []const u8, mode: u32, out_buf: []u8) usize {
    if (out_buf.len == 0) return 0;
    const cap = out_buf.len - 1;
    const n = clampUtf8Boundary(src, cap);
    var prev_sep = true;
    for (0..n) |i| {
        var ch = src[i];
        switch (mode) {
            1 => { // UPPERCASE
                if (ch >= 'a' and ch <= 'z') ch -= 32;
            },
            2 => { // LOWERCASE
                if (ch >= 'A' and ch <= 'Z') ch += 32;
            },
            3 => { // CAPITALIZE
                if (prev_sep and ch >= 'a' and ch <= 'z') {
                    ch -= 32;
                }
                prev_sep = (ch == ' ' or ch == '\t' or ch == '\n' or ch == '\r' or ch == '-');
            },
            else => {},
        }
        out_buf[i] = ch;
    }
    out_buf[n] = 0;
    return n;
}

/// Knuth-Plass Optimal Dynamic Programming Paragraph Line-Breaking Engine.
/// Falls back to fast O(N) greedy for nowrap, pre, or when `optimal_wrapping == false`.
pub fn breakLines(
    text: []const u8,
    max_width_in: f32,
    typo: *const T.CssTypography,
    advance_fn: T.CssTextAdvanceFn,
    advance_ctx: ?*anyopaque,
) T.CssLineBreakResult {
    var res = T.CssLineBreakResult{};
    const fs = @max(6.0, T.finiteOr(typo.font_size.value, 14.0));
    const line_h = if (typo.line_height_px > 0.0 and math.isFinite(typo.line_height_px))
        typo.line_height_px
    else
        fs * (if (typo.line_height > 0.0 and math.isFinite(typo.line_height)) typo.line_height else 1.45);

    if (text.len == 0) {
        res.line_count = 1;
        res.lines[0] = .{ .start_byte = 0, .len_bytes = 0, .width = 0.0 };
        res.total_height = line_h;
        return res;
    }

    const max_w = if (math.isFinite(max_width_in) and max_width_in > 0.0) max_width_in else math.inf(f32);
    const ws = typo.white_space; // 0=normal, 1=nowrap, 2=pre, 3=pre-wrap, 4=pre-line
    const clamp_n: usize = if (typo.line_clamp > 0) @min(typo.line_clamp, T.MAX_LINES) else T.MAX_LINES;
    const want_ellipsis = (typo.text_overflow == 1);

    // Fast path: white-space: nowrap, OR unconstrained normal text without hard newlines
    if (ws == 1 or (ws == 0 and max_w == math.inf(f32) and std.mem.indexOfScalar(u8, text, '\n') == null)) {
        const w = measureRun(text, typo, advance_fn, advance_ctx);
        res.line_count = 1;
        res.lines[0] = .{
            .start_byte = 0,
            .len_bytes = @intCast(text.len),
            .width = w,
            .truncated_ellipsis = want_ellipsis and (w > max_w + 0.5),
        };
        res.max_line_width = w;
        res.total_height = line_h;
        return res;
    }

    // Fast path: white-space: pre (break strictly on '\n')
    if (ws == 2) {
        var pos: usize = 0;
        var clamped = false;
        while (pos <= text.len and res.line_count < clamp_n) {
            const nl = std.mem.indexOfScalarPos(u8, text, pos, '\n') orelse text.len;
            const run = text[pos..nl];
            const w = measureRun(run, typo, advance_fn, advance_ctx);
            const idx = res.line_count;
            res.lines[idx] = .{
                .start_byte = @intCast(pos),
                .len_bytes = @intCast(nl - pos),
                .width = w,
                .truncated_ellipsis = want_ellipsis and (w > max_w + 0.5),
            };
            res.line_count += 1;
            res.max_line_width = @max(res.max_line_width, w);
            if (nl >= text.len) break;
            pos = nl + 1;
            if (res.line_count >= clamp_n) {
                clamped = true;
                break;
            }
        }
        if (clamped and want_ellipsis and res.line_count > 0) {
            res.lines[res.line_count - 1].truncated_ellipsis = true;
        }
        res.total_height = @as(f32, @floatFromInt(res.line_count)) * line_h;
        return res;
    }

    // Tokenize into paragraphs separated by hard newlines ('\n')
    const space_w = @max(1.0, measureRun(" ", typo, advance_fn, advance_ctx) + T.finiteOr(typo.word_spacing, 0.0));
    const preserve_spaces = (ws == 3); // white-space: pre-wrap
    var para_start: usize = 0;
    var truncated_any = false;

    while (para_start <= text.len and res.line_count < clamp_n) {
        const para_end = std.mem.indexOfScalarPos(u8, text, para_start, '\n') orelse text.len;
        const para = text[para_start..para_end];

        // Extract words in this paragraph, automatically splitting oversized words
        // (URLs, long tokens, CJK runs) at UTF-8 grapheme boundaries when they
        // overflow `max_w` so text always shifts cleanly to the next line.
        var words: [MAX_WORDS]Word = undefined;
        var wn: usize = 0;
        var p: usize = 0;
        const allow_char_split = (max_w < math.inf(f32)) and
            (typo.overflow_wrap == 2 or
            (typo.overflow_wrap == 1 and max_w > 2.0) or
            (typo.overflow_wrap == 0 and max_w > fs * 1.5));

        while (p < para.len and wn < MAX_WORDS) {
            const ws_start = p;
            while (p < para.len and (para[p] == ' ' or para[p] == '\t' or para[p] == '\r')) p += 1;
            if (p >= para.len) {
                // Preserve whitespace-only line in pre-wrap
                if (preserve_spaces and p > ws_start and wn == 0) {
                    const ws_slice = para[ws_start..p];
                    words[wn] = .{
                        .start = @intCast(para_start + ws_start),
                        .end = @intCast(para_start + p),
                        .width = measureRun(ws_slice, typo, advance_fn, advance_ctx),
                        .space_after = 0.0,
                    };
                    wn += 1;
                }
                break;
            }
            // In pre-wrap, attach leading indentation spaces to the first word so indentation is preserved
            const wstart = if (preserve_spaces and wn == 0) ws_start else p;
            if (preserve_spaces and wn > 0 and p > ws_start) {
                // Exact preserved inter-word whitespace width (spaces & tabs)
                var gap_w: f32 = 0.0;
                for (para[ws_start..p]) |ch| {
                    if (ch == '\t') gap_w += space_w * 4.0 else if (ch == ' ') gap_w += space_w;
                }
                words[wn - 1].space_after = @max(space_w, gap_w);
            }
            while (p < para.len and para[p] != ' ' and para[p] != '\t' and para[p] != '\r') p += 1;
            const wend = p;
            const word_slice = para[wstart..wend];
            const full_w = measureRun(word_slice, typo, advance_fn, advance_ctx);

            if (typo.overflow_wrap == 2 and max_w < math.inf(f32)) {
                // overflow-wrap / word-break: break-all -> split into grapheme chunks
                var cpos: usize = 0;
                while (cpos < word_slice.len and wn < MAX_WORDS) {
                    const nxt = utf8.nextCluster(word_slice, cpos);
                    const cend = if (nxt > cpos) nxt else cpos + 1;
                    const is_end_of_word = (cend >= word_slice.len);
                    words[wn] = .{
                        .start = @intCast(para_start + wstart + cpos),
                        .end = @intCast(para_start + wstart + cend),
                        .width = measureRun(word_slice[cpos..cend], typo, advance_fn, advance_ctx),
                        .space_after = if (is_end_of_word) space_w else 0.0,
                    };
                    wn += 1;
                    cpos = cend;
                }
            } else if (allow_char_split and full_w > max_w + 0.5) {
                // Single word exceeds container width -> greedily pack max UTF-8 clusters per line
                if (advance_fn == null) {
                    const char_w = fs * 0.56;
                    const ls_val = T.finiteOr(typo.letter_spacing, 0.0);
                    const ls_eff: f32 = if (@abs(ls_val) > 1e-4) ls_val else 0.0;
                    const is_ascii_word = utf8.isAsciiFast(word_slice);
                    var cpos: usize = 0;
                    while (cpos < word_slice.len and wn < MAX_WORDS) {
                        var best_end: usize = if (is_ascii_word) cpos + 1 else blk: {
                            const nxt = utf8.nextCluster(word_slice, cpos);
                            break :blk if (nxt > cpos) nxt else cpos + 1;
                        };
                        var count_c: usize = 1;
                        var best_w: f32 = char_w;
                        var scan = best_end;
                        while (scan < word_slice.len) {
                            const cand_end: usize = if (is_ascii_word) scan + 1 else blk: {
                                const nxt = utf8.nextCluster(word_slice, scan);
                                break :blk if (nxt > scan) nxt else scan + 1;
                            };
                            const next_c = count_c + 1;
                            const cand_w = @max(0.0, @as(f32, @floatFromInt(next_c)) * char_w + ls_eff * @as(f32, @floatFromInt(next_c - 1)));
                            if (cand_w > max_w + 0.5) break;
                            best_end = cand_end;
                            best_w = cand_w;
                            count_c = next_c;
                            scan = cand_end;
                        }
                        const is_end_of_word = (best_end >= word_slice.len);
                        words[wn] = .{
                            .start = @intCast(para_start + wstart + cpos),
                            .end = @intCast(para_start + wstart + best_end),
                            .width = best_w,
                            .space_after = if (is_end_of_word) space_w else 0.0,
                        };
                        wn += 1;
                        cpos = best_end;
                    }
                } else {
                    var cpos: usize = 0;
                    while (cpos < word_slice.len and wn < MAX_WORDS) {
                        var best_end = utf8.nextCluster(word_slice, cpos);
                        if (best_end <= cpos) best_end = cpos + 1;
                        var best_w = measureRun(word_slice[cpos..best_end], typo, advance_fn, advance_ctx);
                        var scan = best_end;
                        while (scan < word_slice.len) {
                            const nxt = utf8.nextCluster(word_slice, scan);
                            const cand_end = if (nxt > scan) nxt else scan + 1;
                            const cand_w = measureRun(word_slice[cpos..cand_end], typo, advance_fn, advance_ctx);
                            if (cand_w > max_w + 0.5) break;
                            best_end = cand_end;
                            best_w = cand_w;
                            scan = cand_end;
                        }
                        const is_end_of_word = (best_end >= word_slice.len);
                        words[wn] = .{
                            .start = @intCast(para_start + wstart + cpos),
                            .end = @intCast(para_start + wstart + best_end),
                            .width = best_w,
                            .space_after = if (is_end_of_word) space_w else 0.0,
                        };
                        wn += 1;
                        cpos = best_end;
                    }
                }
            } else {
                words[wn] = .{
                    .start = @intCast(para_start + wstart),
                    .end = @intCast(para_start + wend),
                    .width = full_w,
                    .space_after = space_w,
                };
                wn += 1;
            }
        }
        if (p < para.len) truncated_any = true;

        if (wn == 0) {
            // Blank line in pre-wrap / pre-line
            if (ws == 3 or ws == 4 or res.line_count == 0) {
                res.lines[res.line_count] = .{ .start_byte = @intCast(para_start), .len_bytes = 0, .width = 0.0 };
                res.line_count += 1;
            }
        } else if (typo.optimal_wrapping and wn > 1 and max_w < math.inf(f32)) {
            // Knuth-Plass Optimal Dynamic Programming Paragraph Line-Breaking
            // Precompute O(N) prefix sum of (word.width + word.space_after) for O(1) span-width queries!
            var pref_ws: [MAX_WORDS + 1]f32 = undefined;
            pref_ws[0] = 0.0;
            for (0..wn) |wi| {
                pref_ws[wi + 1] = pref_ws[wi] + words[wi].width + words[wi].space_after;
            }

            // O(1) single-line fast path: entire paragraph fits within max_w -> 0 demerits, skip DP!
            const total_para_w = pref_ws[wn] - words[wn - 1].space_after;
            if (total_para_w <= max_w) {
                res.lines[res.line_count] = .{
                    .start_byte = words[0].start,
                    .len_bytes = words[wn - 1].end - words[0].start,
                    .width = total_para_w,
                    .extra_word_spacing = 0.0,
                };
                res.line_count += 1;
                res.max_line_width = @max(res.max_line_width, total_para_w);
            } else {
                var dp_cost: [MAX_WORDS + 1]f32 = undefined;
                var dp_prev: [MAX_WORDS + 1]u16 = undefined;
                dp_cost[0] = 0.0;
                dp_prev[0] = 0;
                @memset(dp_cost[1 .. wn + 1], math.inf(f32));

                const inv_max_w: f32 = 1.0 / @max(max_w, 1.0);
                const max_w_15: f32 = max_w * 1.5;

                for (0..wn) |j| {
                    const base_cost = dp_cost[j];
                    if (base_cost == math.inf(f32)) continue;
                    const base_pref = pref_ws[j];
                    var i = j + 1;
                    while (i <= wn) : (i += 1) {
                        // O(1) width query via prefix-sum subtraction
                        const line_w = (pref_ws[i] - base_pref) - words[i - 1].space_after;

                        if (i > j + 1 and (line_w > max_w or line_w > max_w_15)) break;

                        const is_last = (i == wn);
                        var demerit: f32 = 0.0;
                        if (is_last) {
                            // Last line has zero raggedness penalty, plus TeX-style widow penalty if single word
                            demerit = if (i - j == 1 and j > 0) 600.0 else 0.0;
                        } else if (line_w > max_w) {
                            demerit = 1e6; // Single oversized word emergency line
                        } else {
                            const slack = @max(0.0, max_w - line_w);
                            const ratio = slack * inv_max_w;
                            const badness = 100.0 * ratio * ratio * ratio;
                            const term = 1.0 + badness;
                            demerit = term * term;
                        }

                        const cand = base_cost + demerit;
                        if (cand < dp_cost[i]) {
                            dp_cost[i] = cand;
                            dp_prev[i] = @intCast(j);
                        }
                    }
                }
                res.total_demerits += if (math.isFinite(dp_cost[wn])) dp_cost[wn] else 0.0;

                // Reconstruct optimal line spans [start_word, end_word) with O(1) width lookup
                var rev_starts: [MAX_WORDS]u16 = undefined;
                var rev_ends: [MAX_WORDS]u16 = undefined;
                var ln_cnt: usize = 0;
                var cur: usize = wn;
                while (cur > 0 and ln_cnt < MAX_WORDS) {
                    const prev = dp_prev[cur];
                    if (prev >= cur) break;
                    rev_starts[ln_cnt] = prev;
                    rev_ends[ln_cnt] = @intCast(cur);
                    ln_cnt += 1;
                    cur = prev;
                }

                var k = ln_cnt;
                while (k > 0) {
                    k -= 1;
                    if (res.line_count >= clamp_n) {
                        truncated_any = true;
                        break;
                    }
                    const w0 = rev_starts[k];
                    const w1 = rev_ends[k];
                    const lw = @max(0.0, (pref_ws[w1] - pref_ws[w0]) - words[w1 - 1].space_after);
                    const gaps = (w1 - w0) - 1;
                    const is_last_line = (k == 0);
                    const extra_ws: f32 = if (typo.text_align == 5 and !is_last_line and gaps > 0 and lw < max_w)
                        (max_w - lw) / @as(f32, @floatFromInt(gaps))
                    else
                        0.0;
                    res.lines[res.line_count] = .{
                        .start_byte = words[w0].start,
                        .len_bytes = words[w1 - 1].end - words[w0].start,
                        .width = lw,
                        .extra_word_spacing = extra_ws,
                    };
                    res.line_count += 1;
                    res.max_line_width = @max(res.max_line_width, lw);
                }
            }
        } else {
            // Fast greedy line breaker
            var w0: usize = 0;
            while (w0 < wn) {
                if (res.line_count >= clamp_n) {
                    truncated_any = true;
                    break;
                }
                var lw = words[w0].width;
                var w1 = w0 + 1;
                while (w1 < wn) : (w1 += 1) {
                    const next_w = lw + words[w1 - 1].space_after + words[w1].width;
                    if (next_w > max_w) break;
                    lw = next_w;
                }
                const gaps = (w1 - w0) - 1;
                const is_last_line = (w1 == wn);
                const extra_ws: f32 = if (typo.text_align == 5 and !is_last_line and gaps > 0 and lw < max_w and max_w < math.inf(f32))
                    (max_w - lw) / @as(f32, @floatFromInt(gaps))
                else
                    0.0;
                res.lines[res.line_count] = .{
                    .start_byte = words[w0].start,
                    .len_bytes = words[w1 - 1].end - words[w0].start,
                    .width = lw,
                    .extra_word_spacing = extra_ws,
                };
                res.line_count += 1;
                res.max_line_width = @max(res.max_line_width, lw);
                w0 = w1;
            }
        }

        if (para_end >= text.len) break;
        para_start = para_end + 1;
        if (res.line_count >= clamp_n) {
            truncated_any = true;
            break;
        }
    }

    if (truncated_any and want_ellipsis and res.line_count > 0) {
        res.lines[res.line_count - 1].truncated_ellipsis = true;
    }
    res.total_height = @as(f32, @floatFromInt(res.line_count)) * line_h;
    return res;
}

/// Fast single-pass intrinsic text bounds measurement for `CssTree.measureIntrinsic`.
/// Returns `.{ min_w, max_w, wrapped_h }` mathematically equivalent to 3x `breakLines`
/// (`max_w=1.0`, `max_w=1e6`, `max_w=inner_avail_w`) without 6 KB `CssLineBreakResult` zero-fill!
pub fn measureIntrinsicText(
    text: []const u8,
    inner_avail_w: f32,
    typo: *const T.CssTypography,
) [3]f32 {
    const fs = @max(6.0, T.finiteOr(typo.font_size.value, 14.0));
    const line_h = if (typo.line_height_px > 0.0 and math.isFinite(typo.line_height_px))
        typo.line_height_px
    else
        fs * (if (typo.line_height > 0.0 and math.isFinite(typo.line_height)) typo.line_height else 1.45);

    if (text.len == 0) return .{ 0.0, 0.0, line_h };

    const ws = typo.white_space;
    if (ws == 1) {
        // white-space: nowrap
        const w = measureRun(text, typo, null, null);
        return .{ w, w, line_h };
    }

    // Fast single-pass ASCII normal-whitespace path (zero CssLineBreakResult zero-fill!)
    if (ws == 0 and typo.overflow_wrap != 2 and utf8.isAsciiFast(text) and std.mem.indexOfScalar(u8, text, '\n') == null) {
        const char_w = fs * 0.56;
        const ls_raw = T.finiteOr(typo.letter_spacing, 0.0);
        const ls_eff: f32 = if (@abs(ls_raw) > 1e-4) ls_raw else 0.0;
        const space_w = @max(1.0, char_w + T.finiteOr(typo.word_spacing, 0.0));
        const clamp_n: usize = if (typo.line_clamp > 0) @min(typo.line_clamp, T.MAX_LINES) else T.MAX_LINES;

        var word_w: [MAX_WORDS]f32 = undefined;
        var wn: usize = 0;
        var max_word_w: f32 = 0.0;
        var total_w: f32 = 0.0;

        var p: usize = 0;
        while (p < text.len and wn < MAX_WORDS) {
            while (p < text.len and (text[p] == ' ' or text[p] == '\t' or text[p] == '\r')) p += 1;
            if (p >= text.len) break;
            const wstart = p;
            while (p < text.len and text[p] != ' ' and text[p] != '\t' and text[p] != '\r') p += 1;
            const wlen = p - wstart;
            const w = @max(0.0, @as(f32, @floatFromInt(wlen)) * char_w + ls_eff * @as(f32, @floatFromInt(wlen - 1)));
            word_w[wn] = w;
            if (wn > 0) total_w += space_w;
            total_w += w;
            if (w > max_word_w) max_word_w = w;
            wn += 1;
        }
        if (wn == 0) return .{ 0.0, 0.0, line_h };
        if (total_w <= 1e6) {
            const wrap_w = if (inner_avail_w > 0.5) inner_avail_w else total_w;
            if (total_w <= wrap_w) {
                return .{ max_word_w, total_w, line_h };
            }
            // If no single word overflows wrap_w (so no char-split needed), count wrapped lines directly!
            const allow_char_split = (typo.overflow_wrap == 1 and wrap_w > 2.0) or (typo.overflow_wrap == 0 and wrap_w > fs * 1.5);
            if (!allow_char_split or max_word_w <= wrap_w + 0.5) {
                var line_cnt: usize = 0;
                if (typo.optimal_wrapping and wn > 1) {
                    var pref_ws: [MAX_WORDS + 1]f32 = undefined;
                    pref_ws[0] = 0.0;
                    for (0..wn) |wi| {
                        pref_ws[wi + 1] = pref_ws[wi] + word_w[wi] + space_w;
                    }
                    var dp_cost: [MAX_WORDS + 1]f32 = undefined;
                    var dp_prev: [MAX_WORDS + 1]u16 = undefined;
                    dp_cost[0] = 0.0;
                    dp_prev[0] = 0;
                    @memset(dp_cost[1 .. wn + 1], math.inf(f32));
                    const inv_max_w: f32 = 1.0 / @max(wrap_w, 1.0);
                    const max_w_15: f32 = wrap_w * 1.5;

                    for (0..wn) |j| {
                        const base_cost = dp_cost[j];
                        if (base_cost == math.inf(f32)) continue;
                        const base_pref = pref_ws[j];
                        var i = j + 1;
                        while (i <= wn) : (i += 1) {
                            const lw = (pref_ws[i] - base_pref) - space_w;
                            if (i > j + 1 and (lw > wrap_w or lw > max_w_15)) break;
                            var demerit: f32 = 0.0;
                            if (i == wn) {
                                demerit = if (i - j == 1 and j > 0) 600.0 else 0.0;
                            } else if (lw > wrap_w) {
                                demerit = 1e6;
                            } else {
                                const slack = @max(0.0, wrap_w - lw);
                                const ratio = slack * inv_max_w;
                                const badness = 100.0 * ratio * ratio * ratio;
                                const term = 1.0 + badness;
                                demerit = term * term;
                            }
                            const cand = base_cost + demerit;
                            if (cand < dp_cost[i]) {
                                dp_cost[i] = cand;
                                dp_prev[i] = @intCast(j);
                            }
                        }
                    }
                    var cur: usize = wn;
                    while (cur > 0 and line_cnt < MAX_WORDS) {
                        const prev = dp_prev[cur];
                        if (prev >= cur) break;
                        line_cnt += 1;
                        cur = prev;
                    }
                    line_cnt = @min(line_cnt, clamp_n);
                } else {
                    var w0: usize = 0;
                    while (w0 < wn and line_cnt < clamp_n) {
                        var lw = word_w[w0];
                        var w1 = w0 + 1;
                        while (w1 < wn) : (w1 += 1) {
                            const nw = lw + space_w + word_w[w1];
                            if (nw > wrap_w) break;
                            lw = nw;
                        }
                        line_cnt += 1;
                        w0 = w1;
                    }
                }
                return .{ max_word_w, total_w, @as(f32, @floatFromInt(line_cnt)) * line_h };
            }
        }
    }

    // General path (multi-paragraph, pre/pre-wrap, break-all, oversized char-split, or non-ASCII)
    const max_res = breakLines(text, 1e6, typo, null, null);
    const min_res = breakLines(text, 1.0, typo, null, null);
    const h = if (inner_avail_w > 0.5 and inner_avail_w < max_res.max_line_width)
        breakLines(text, inner_avail_w, typo, null, null).total_height
    else
        max_res.total_height;
    return .{ min_res.max_line_width, max_res.max_line_width, h };
}

// =========================================================================
// Unit Tests
// =========================================================================
fn fixedWidthAdvance(_: ?[*]const u8, len: usize, _: ?*anyopaque) callconv(.c) f32 {
    return @as(f32, @floatFromInt(len)) * 10.0;
}

test "Knuth-Plass DP produces strictly more balanced lines than greedy breaking" {
    const txt = "alpha beta gamma delta epsilon";
    var typo_kp = T.CssTypography{};
    typo_kp.optimal_wrapping = true;
    var typo_gr = typo_kp;
    typo_gr.optimal_wrapping = false;

    const r_kp = breakLines(txt, 220.0, &typo_kp, &fixedWidthAdvance, null);
    const r_gr = breakLines(txt, 220.0, &typo_gr, &fixedWidthAdvance, null);
    try std.testing.expectEqual(@as(u32, 2), r_kp.line_count);
    try std.testing.expectEqual(@as(u32, 2), r_gr.line_count);

    const diff_kp = @abs(r_kp.lines[0].width - r_kp.lines[1].width);
    const diff_gr = @abs(r_gr.lines[0].width - r_gr.lines[1].width);
    try std.testing.expect(diff_kp < diff_gr);

    // Text transform check + UTF-8 truncation boundary safety
    var buf: [64]u8 = undefined;
    const n = transformText("hello world-test", 3, &buf);
    try std.testing.expectEqualStrings("Hello World-Test", buf[0..n]);

    // 4-byte emoji truncated at cap=5 (out_buf len 6) must NOT split the emoji mid-sequence!
    var small: [6]u8 = undefined;
    const utf8_str = "Hi\xF0\x9F\x9A\x80"; // "Hi🚀" (2 + 4 = 6 bytes)
    const tn = transformText(utf8_str, 1, &small);
    try std.testing.expectEqual(@as(usize, 2), tn);
    try std.testing.expectEqualStrings("HI", small[0..tn]);

    // pre-wrap preserves newlines even under infinite width & preserves leading indentation!
    var pre_t = T.CssTypography{};
    pre_t.white_space = 3; // pre-wrap
    const pre_res = breakLines("    line1\n  line2", -1.0, &pre_t, &fixedWidthAdvance, null);
    try std.testing.expectEqual(@as(u32, 2), pre_res.line_count);
    try std.testing.expectEqual(@as(u32, 0), pre_res.lines[0].start_byte);
    try std.testing.expectEqual(@as(u32, 9), pre_res.lines[0].len_bytes);
}

test "Oversized single word automatically wraps across lines without horizontal overflow" {
    const long_word = "Supercalifragilisticexpialidocious";
    var typo = T.CssTypography{};
    typo.overflow_wrap = 1; // break-word
    const r = breakLines(long_word, 100.0, &typo, &fixedWidthAdvance, null);
    try std.testing.expectEqual(@as(u32, 4), r.line_count);
    for (0..r.line_count) |i| {
        try std.testing.expect(r.lines[i].width <= 100.5);
    }
}

test "measureIntrinsicText matches 3x breakLines reference across wrapping & whitespace modes" {
    const samples = [_][]const u8{
        "Zero-GC card text wraps cleanly",
        "alpha beta gamma delta epsilon zeta eta theta iota kappa",
        "Supercalifragilisticexpialidocious",
        "line one\nline two\nline three",
        "   indented   text  ",
        "Hi\xF0\x9F\x9A\x80 world",
    };
    const widths = [_]f32{ -1.0, 80.0, 160.0, 400.0 };
    const ws_modes = [_]u32{ 0, 1, 2, 3, 4 };

    for (samples) |txt| {
        for (ws_modes) |wsm| {
            for (widths) |avail| {
                var typo = T.CssTypography{};
                typo.white_space = wsm;
                typo.overflow_wrap = 1;
                typo.optimal_wrapping = true;

                const fast = measureIntrinsicText(txt, avail, &typo);
                const max_r = breakLines(txt, 1e6, &typo, null, null);
                const min_r = breakLines(txt, 1.0, &typo, null, null);
                const ww = if (avail > 0.5) avail else max_r.max_line_width;
                const wrap_r = breakLines(txt, ww, &typo, null, null);

                try std.testing.expectApproxEqAbs(min_r.max_line_width, fast[0], 1e-3);
                try std.testing.expectApproxEqAbs(max_r.max_line_width, fast[1], 1e-3);
                try std.testing.expectApproxEqAbs(wrap_r.total_height, fast[2], 1e-3);
            }
        }
    }
}
