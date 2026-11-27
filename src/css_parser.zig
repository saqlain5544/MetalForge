const std = @import("std");
const math = std.math;
const T = @import("css_types.zig");
const anim = @import("css_anim.zig");

// =========================================================================
// Zero-GC, Zero-Allocation CSS Stylesheet & Inline Declaration Parser
//
// Parses full CSS stylesheets (`:root` custom properties, `@media`,
// `@keyframes`, tag/class/id selectors + `:hover/:active/:focus/:disabled/:checked`)
// and inline `style="..."` declarations directly into `CssStyle` / `CssStyleSheet`.
// =========================================================================

pub const KfNameMap = struct {
    hashes: [T.MAX_KEYFRAME_DEFS]u64 = @splat(0),
    ids: [T.MAX_KEYFRAME_DEFS]u32 = @splat(0),
    count: usize = 0,

    pub fn put(self: *KfNameMap, name_hash: u64, id: u32) void {
        for (0..self.count) |i| {
            if (self.hashes[i] == name_hash) {
                self.ids[i] = id;
                return;
            }
        }
        if (self.count < T.MAX_KEYFRAME_DEFS) {
            self.hashes[self.count] = name_hash;
            self.ids[self.count] = id;
            self.count += 1;
        }
    }

    pub fn get(self: *const KfNameMap, name_hash: u64) u32 {
        for (0..self.count) |i| {
            if (self.hashes[i] == name_hash) return self.ids[i];
        }
        return 0;
    }
};

fn isWs(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == 0x0C;
}

fn trimWs(s: []const u8) []const u8 {
    var a: usize = 0;
    var b: usize = s.len;
    while (a < b and isWs(s[a])) a += 1;
    while (b > a and isWs(s[b - 1])) b -= 1;
    return s[a..b];
}

fn asciiLower(c: u8) u8 {
    return if (c >= 'A' and c <= 'Z') c + 32 else c;
}

fn eqIgnoreCase(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |ca, cb| {
        if (asciiLower(ca) != asciiLower(cb)) return false;
    }
    return true;
}

fn startsWithIgnoreCase(s: []const u8, prefix: []const u8) bool {
    if (s.len < prefix.len) return false;
    return eqIgnoreCase(s[0..prefix.len], prefix);
}

fn skipWsAndComments(s: []const u8, pos_in: usize) usize {
    var p = pos_in;
    while (p < s.len) {
        if (isWs(s[p])) {
            p += 1;
        } else if (p + 1 < s.len and s[p] == '/' and s[p + 1] == '*') {
            p += 2;
            while (p + 1 < s.len and !(s[p] == '*' and s[p + 1] == '/')) p += 1;
            p = @min(s.len, p + 2);
        } else {
            break;
        }
    }
    return p;
}

fn findMatchingClose(s: []const u8, open_pos: usize, open_ch: u8, close_ch: u8) usize {
    var depth: usize = 0;
    var i = open_pos;
    var in_str: u8 = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (in_str != 0) {
            if (c == '\\' and i + 1 < s.len) {
                i += 1;
            } else if (c == in_str) {
                in_str = 0;
            }
            continue;
        }
        if (c == '"' or c == '\'') {
            in_str = c;
            continue;
        }
        if (c == '/' and i + 1 < s.len and s[i + 1] == '*') {
            i += 2;
            while (i + 1 < s.len and !(s[i] == '*' and s[i + 1] == '/')) i += 1;
            i += 1;
            continue;
        }
        if (c == open_ch) {
            depth += 1;
        } else if (c == close_ch) {
            if (depth <= 1) return i;
            depth -= 1;
        }
    }
    return s.len;
}

/// Split string at top-level delimiter (ignoring delimiters inside `(...)` or quotes).
fn nextTopLevelSplit(s: []const u8, start: usize, delim: u8) usize {
    var p = start;
    var paren: usize = 0;
    var in_str: u8 = 0;
    while (p < s.len) : (p += 1) {
        const c = s[p];
        if (in_str != 0) {
            if (c == '\\' and p + 1 < s.len) {
                p += 1;
            } else if (c == in_str) {
                in_str = 0;
            }
            continue;
        }
        if (c == '"' or c == '\'') {
            in_str = c;
            continue;
        }
        if (c == '(') {
            paren += 1;
        } else if (c == ')') {
            if (paren > 0) paren -= 1;
        } else if (paren == 0 and c == delim) {
            return p;
        }
    }
    return s.len;
}

/// Tokenize whitespace-separated tokens while preserving balanced `(...)` and quoted strings.
fn splitSpaceTokens(s: []const u8, out: [][]const u8) usize {
    var count: usize = 0;
    var p: usize = 0;
    while (p < s.len and count < out.len) {
        while (p < s.len and isWs(s[p])) p += 1;
        if (p >= s.len) break;
        const start = p;
        var paren: usize = 0;
        var in_str: u8 = 0;
        while (p < s.len) : (p += 1) {
            const c = s[p];
            if (in_str != 0) {
                if (c == '\\' and p + 1 < s.len) {
                    p += 1;
                } else if (c == in_str) {
                    in_str = 0;
                }
                continue;
            }
            if (c == '"' or c == '\'') {
                in_str = c;
                continue;
            }
            if (c == '(') {
                paren += 1;
            } else if (c == ')') {
                if (paren > 0) paren -= 1;
            } else if (paren == 0 and isWs(c)) {
                break;
            }
        }
        out[count] = s[start..p];
        count += 1;
    }
    return count;
}

fn parseFloat(s_in: []const u8) ?f32 {
    const s = trimWs(s_in);
    if (s.len == 0) return null;
    return std.fmt.parseFloat(f32, s) catch null;
}

fn parseFloatPrefix(s_in: []const u8, out_rest: *[]const u8) ?f32 {
    const s = trimWs(s_in);
    if (s.len == 0) return null;
    var i: usize = 0;
    if (s[i] == '+' or s[i] == '-') i += 1;
    var digits: usize = 0;
    while (i < s.len and s[i] >= '0' and s[i] <= '9') : (i += 1) digits += 1;
    if (i < s.len and s[i] == '.') {
        i += 1;
        while (i < s.len and s[i] >= '0' and s[i] <= '9') : (i += 1) digits += 1;
    }
    if (digits == 0) return null;
    if (i < s.len and (s[i] == 'e' or s[i] == 'E')) {
        const exp_start = i;
        i += 1;
        if (i < s.len and (s[i] == '+' or s[i] == '-')) i += 1;
        var ed: usize = 0;
        while (i < s.len and s[i] >= '0' and s[i] <= '9') : (i += 1) ed += 1;
        if (ed == 0) i = exp_start;
    }
    const v = std.fmt.parseFloat(f32, s[0..i]) catch return null;
    out_rest.* = trimWs(s[i..]);
    return v;
}

fn parseAngleDeg(s_in: []const u8) ?f32 {
    var unit: []const u8 = "";
    const v = parseFloatPrefix(s_in, &unit) orelse return null;
    if (unit.len == 0 or eqIgnoreCase(unit, "deg")) return v;
    if (eqIgnoreCase(unit, "rad")) return v * (180.0 / math.pi);
    if (eqIgnoreCase(unit, "turn")) return v * 360.0;
    if (eqIgnoreCase(unit, "grad")) return v * 0.9;
    return null;
}

fn parseTimeSec(s_in: []const u8) ?f32 {
    var unit: []const u8 = "";
    const v = parseFloatPrefix(s_in, &unit) orelse return null;
    if (eqIgnoreCase(unit, "ms")) return v * 0.001;
    if (unit.len == 0 or eqIgnoreCase(unit, "s")) return v;
    return null;
}

fn stripImportant(s_in: []const u8) []const u8 {
    var s = trimWs(s_in);
    if (s.len >= 10) {
        const tail = trimWs(s[s.len - 10 ..]);
        if (eqIgnoreCase(tail, "!important")) {
            return trimWs(s[0 .. s.len - 10]);
        }
    }
    return s;
}

fn resolveVarName(token: []const u8) ?[]const u8 {
    const s = trimWs(token);
    if (!startsWithIgnoreCase(s, "var(") or s[s.len - 1] != ')') return null;
    const inner = trimWs(s[4 .. s.len - 1]);
    const comma = std.mem.indexOfScalar(u8, inner, ',') orelse inner.len;
    return trimWs(inner[0..comma]);
}

fn resolveColor(s_in: []const u8, sheet: ?*const T.CssStyleSheet) ?T.CssColor {
    const s = trimWs(s_in);
    if (s.len == 0) return null;
    if (resolveVarName(s)) |vname| {
        if (sheet) |sh| {
            const h = T.hashStr(vname);
            for (0..sh.var_count) |i| {
                if (sh.vars[i].name_hash == h and sh.vars[i].kind == 1) return sh.vars[i].color_val;
            }
        }
        // Fallback inside var(--x, fallback)
        if (std.mem.indexOfScalar(u8, s, ',')) |ci| {
            return resolveColor(s[ci + 1 .. s.len - 1], sheet);
        }
        return null;
    }
    return T.colorParse(s);
}

pub fn parseLength(s_in: []const u8, sheet: ?*const T.CssStyleSheet) ?T.CssLength {
    const s = trimWs(s_in);
    if (s.len == 0) return null;
    if (resolveVarName(s)) |vname| {
        if (sheet) |sh| {
            const h = T.hashStr(vname);
            for (0..sh.var_count) |i| {
                if (sh.vars[i].name_hash == h) {
                    if (sh.vars[i].kind == 2) return sh.vars[i].length_val;
                    if (sh.vars[i].kind == 3) return .{ .unit = @intFromEnum(T.Unit.px), .value = sh.vars[i].scalar_val };
                }
            }
        }
        if (std.mem.indexOfScalar(u8, s, ',')) |ci| {
            return parseLength(s[ci + 1 .. s.len - 1], sheet);
        }
        return null;
    }

    if (eqIgnoreCase(s, "auto")) return .{ .unit = @intFromEnum(T.Unit.auto) };
    if (eqIgnoreCase(s, "none")) return .{ .unit = @intFromEnum(T.Unit.none) };
    if (eqIgnoreCase(s, "min-content")) return .{ .unit = @intFromEnum(T.Unit.min_content) };
    if (eqIgnoreCase(s, "max-content")) return .{ .unit = @intFromEnum(T.Unit.max_content) };

    if (startsWithIgnoreCase(s, "fit-content(") and s[s.len - 1] == ')') {
        const inner = parseLength(s[12 .. s.len - 1], sheet) orelse return null;
        return .{ .unit = @intFromEnum(T.Unit.fit_content), .value = inner.value };
    }
    if (startsWithIgnoreCase(s, "calc(") and s[s.len - 1] == ')') {
        const inner = trimWs(s[5 .. s.len - 1]);
        var px_acc: f32 = 0.0;
        var pct_acc: f32 = 0.0;
        var toks: [8][]const u8 = undefined;
        const n = splitSpaceTokens(inner, &toks);
        var sign: f32 = 1.0;
        for (0..n) |i| {
            if (std.mem.eql(u8, toks[i], "+")) {
                sign = 1.0;
            } else if (std.mem.eql(u8, toks[i], "-")) {
                sign = -1.0;
            } else if (parseLength(toks[i], sheet)) |l| {
                if (l.unit == @intFromEnum(T.Unit.percent)) {
                    pct_acc += sign * l.value;
                } else {
                    px_acc += sign * l.value;
                }
                sign = 1.0;
            }
        }
        return .{ .unit = @intFromEnum(T.Unit.calc_px_pct), .value = px_acc, .secondary = pct_acc };
    }
    if (startsWithIgnoreCase(s, "clamp(") and s[s.len - 1] == ')') {
        const inner = s[6 .. s.len - 1];
        const c1 = nextTopLevelSplit(inner, 0, ',');
        if (c1 >= inner.len) return null;
        const c2 = nextTopLevelSplit(inner, c1 + 1, ',');
        if (c2 >= inner.len) return null;
        const l0 = parseLength(inner[0..c1], sheet) orelse return null;
        const l1 = parseLength(inner[c1 + 1 .. c2], sheet) orelse return null;
        const l2 = parseLength(inner[c2 + 1 ..], sheet) orelse return null;
        const u: u32 = if (l1.unit == @intFromEnum(T.Unit.vw))
            @intFromEnum(T.Unit.clamp_px_vw)
        else
            @intFromEnum(T.Unit.clamp_px_pct);
        return .{ .unit = u, .value = l0.value, .secondary = l1.value, .tertiary = l2.value };
    }
    if ((startsWithIgnoreCase(s, "min(") or startsWithIgnoreCase(s, "max(")) and s[s.len - 1] == ')') {
        const is_min = startsWithIgnoreCase(s, "min(");
        const inner = s[4 .. s.len - 1];
        const c1 = nextTopLevelSplit(inner, 0, ',');
        if (c1 >= inner.len) return null;
        const l0 = parseLength(inner[0..c1], sheet) orelse return null;
        const l1 = parseLength(inner[c1 + 1 ..], sheet) orelse return null;
        var px_v = l0.value;
        var pct_v = l1.value;
        if (l0.unit == @intFromEnum(T.Unit.percent) and l1.unit != @intFromEnum(T.Unit.percent)) {
            px_v = l1.value;
            pct_v = l0.value;
        }
        return .{
            .unit = if (is_min) @intFromEnum(T.Unit.min_px_pct) else @intFromEnum(T.Unit.max_px_pct),
            .value = px_v,
            .secondary = pct_v,
        };
    }

    var unit: []const u8 = "";
    const val = parseFloatPrefix(s, &unit) orelse return null;
    if (unit.len == 0 or eqIgnoreCase(unit, "px")) return .{ .unit = @intFromEnum(T.Unit.px), .value = val };
    if (std.mem.eql(u8, unit, "%")) return .{ .unit = @intFromEnum(T.Unit.percent), .value = val };
    if (eqIgnoreCase(unit, "vw")) return .{ .unit = @intFromEnum(T.Unit.vw), .value = val };
    if (eqIgnoreCase(unit, "vh")) return .{ .unit = @intFromEnum(T.Unit.vh), .value = val };
    if (eqIgnoreCase(unit, "vmin")) return .{ .unit = @intFromEnum(T.Unit.vmin), .value = val };
    if (eqIgnoreCase(unit, "vmax")) return .{ .unit = @intFromEnum(T.Unit.vmax), .value = val };
    if (eqIgnoreCase(unit, "em")) return .{ .unit = @intFromEnum(T.Unit.em), .value = val };
    if (eqIgnoreCase(unit, "rem")) return .{ .unit = @intFromEnum(T.Unit.rem), .value = val };
    if (eqIgnoreCase(unit, "ch")) return .{ .unit = @intFromEnum(T.Unit.ch), .value = val };
    if (eqIgnoreCase(unit, "fr")) return .{ .unit = @intFromEnum(T.Unit.fr), .value = val };
    return null;
}

fn parseTrackSize(tok_in: []const u8, sheet: ?*const T.CssStyleSheet) ?T.CssTrackSize {
    const tok = trimWs(tok_in);
    if (tok.len == 0) return null;
    if (eqIgnoreCase(tok, "auto")) return .{ .kind = @intFromEnum(T.TrackKind.auto) };
    if (eqIgnoreCase(tok, "min-content")) return .{ .kind = @intFromEnum(T.TrackKind.min_content) };
    if (eqIgnoreCase(tok, "max-content")) return .{ .kind = @intFromEnum(T.TrackKind.max_content) };
    if (startsWithIgnoreCase(tok, "minmax(") and tok[tok.len - 1] == ')') {
        const inner = tok[7 .. tok.len - 1];
        const comma = nextTopLevelSplit(inner, 0, ',');
        if (comma >= inner.len) return null;
        const mn = parseLength(inner[0..comma], sheet) orelse return null;
        const mx = parseLength(inner[comma + 1 ..], sheet) orelse return null;
        return .{ .kind = @intFromEnum(T.TrackKind.minmax), .min_len = mn, .max_len = mx };
    }
    if (startsWithIgnoreCase(tok, "fit-content(") and tok[tok.len - 1] == ')') {
        const lim = parseLength(tok[12 .. tok.len - 1], sheet) orelse return null;
        return .{ .kind = @intFromEnum(T.TrackKind.fit_content), .max_len = lim };
    }
    const l = parseLength(tok, sheet) orelse return null;
    if (l.unit == @intFromEnum(T.Unit.fr)) {
        return .{ .kind = @intFromEnum(T.TrackKind.fr), .min_len = .{ .unit = @intFromEnum(T.Unit.auto) }, .max_len = l };
    }
    return .{ .kind = @intFromEnum(T.TrackKind.fixed), .min_len = l, .max_len = l };
}

fn parseGridTemplate(val_in: []const u8, sheet: ?*const T.CssStyleSheet) T.CssGridTemplate {
    var tmpl = T.CssGridTemplate{};
    const val = trimWs(val_in);
    if (val.len == 0 or eqIgnoreCase(val, "none")) return tmpl;
    if (eqIgnoreCase(val, "subgrid")) {
        tmpl.repeat_mode = @intFromEnum(T.RepeatMode.subgrid);
        return tmpl;
    }

    var toks: [T.MAX_TEMPLATE_TRACKS][]const u8 = undefined;
    const n = splitSpaceTokens(val, &toks);
    if (n == 1 and startsWithIgnoreCase(toks[0], "repeat(") and toks[0][toks[0].len - 1] == ')') {
        const inner = toks[0][7 .. toks[0].len - 1];
        const comma = nextTopLevelSplit(inner, 0, ',');
        if (comma < inner.len) {
            const first = trimWs(inner[0..comma]);
            const track_str = trimWs(inner[comma + 1 ..]);
            if (parseTrackSize(track_str, sheet)) |tr| {
                tmpl.repeat_track = tr;
                if (eqIgnoreCase(first, "auto-fill")) {
                    tmpl.repeat_mode = @intFromEnum(T.RepeatMode.auto_fill);
                } else if (eqIgnoreCase(first, "auto-fit")) {
                    tmpl.repeat_mode = @intFromEnum(T.RepeatMode.auto_fit);
                } else if (parseFloat(first)) |cnt| {
                    tmpl.repeat_mode = @intFromEnum(T.RepeatMode.count);
                    tmpl.repeat_count = @intFromFloat(@max(1.0, @min(64.0, @round(cnt))));
                }
                return tmpl;
            }
        }
    }

    // Expand explicit tracks (including inline repeat(N, track) inside mixed lists like `240px repeat(3, 1fr)`)
    for (0..n) |i| {
        if (tmpl.count >= T.MAX_TEMPLATE_TRACKS) break;
        const tk = toks[i];
        if (startsWithIgnoreCase(tk, "repeat(") and tk[tk.len - 1] == ')') {
            const inner = tk[7 .. tk.len - 1];
            const comma = nextTopLevelSplit(inner, 0, ',');
            if (comma < inner.len) {
                const cnt_f = parseFloat(inner[0..comma]) orelse 1.0;
                const cnt: usize = @intFromFloat(@max(1.0, @min(16.0, @round(cnt_f))));
                if (parseTrackSize(inner[comma + 1 ..], sheet)) |tr| {
                    for (0..cnt) |_| {
                        if (tmpl.count >= T.MAX_TEMPLATE_TRACKS) break;
                        tmpl.tracks[tmpl.count] = tr;
                        tmpl.count += 1;
                    }
                }
            }
        } else if (parseTrackSize(tk, sheet)) |tr| {
            tmpl.tracks[tmpl.count] = tr;
            tmpl.count += 1;
        }
    }
    return tmpl;
}

fn parseAlign(s_in: []const u8) ?u32 {
    const s = trimWs(s_in);
    if (eqIgnoreCase(s, "stretch")) return @intFromEnum(T.Align.stretch);
    if (eqIgnoreCase(s, "start") or eqIgnoreCase(s, "flex-start") or eqIgnoreCase(s, "left")) return @intFromEnum(T.Align.start);
    if (eqIgnoreCase(s, "center")) return @intFromEnum(T.Align.center);
    if (eqIgnoreCase(s, "end") or eqIgnoreCase(s, "flex-end") or eqIgnoreCase(s, "right")) return @intFromEnum(T.Align.end);
    if (eqIgnoreCase(s, "space-between")) return @intFromEnum(T.Align.space_between);
    if (eqIgnoreCase(s, "space-around")) return @intFromEnum(T.Align.space_around);
    if (eqIgnoreCase(s, "space-evenly")) return @intFromEnum(T.Align.space_evenly);
    if (eqIgnoreCase(s, "baseline")) return @intFromEnum(T.Align.baseline);
    if (eqIgnoreCase(s, "auto")) return @intFromEnum(T.Align.auto);
    return null;
}

fn parseBorderStyle(s_in: []const u8) ?u32 {
    const s = trimWs(s_in);
    if (eqIgnoreCase(s, "none") or eqIgnoreCase(s, "hidden")) return @intFromEnum(T.BorderStyle.none);
    if (eqIgnoreCase(s, "solid")) return @intFromEnum(T.BorderStyle.solid);
    if (eqIgnoreCase(s, "dashed")) return @intFromEnum(T.BorderStyle.dashed);
    if (eqIgnoreCase(s, "dotted")) return @intFromEnum(T.BorderStyle.dotted);
    if (eqIgnoreCase(s, "double")) return @intFromEnum(T.BorderStyle.double);
    return null;
}

fn parseOverflow(s_in: []const u8) ?u32 {
    const s = trimWs(s_in);
    if (eqIgnoreCase(s, "visible")) return @intFromEnum(T.Overflow.visible);
    if (eqIgnoreCase(s, "hidden")) return @intFromEnum(T.Overflow.hidden);
    if (eqIgnoreCase(s, "clip")) return @intFromEnum(T.Overflow.clip);
    if (eqIgnoreCase(s, "scroll")) return @intFromEnum(T.Overflow.scroll);
    if (eqIgnoreCase(s, "auto")) return @intFromEnum(T.Overflow.auto);
    return null;
}

fn parseFourLengths(val: []const u8, sheet: ?*const T.CssStyleSheet) ?[4]T.CssLength {
    var toks: [4][]const u8 = undefined;
    const n = splitSpaceTokens(val, &toks);
    if (n == 0) return null;
    var ls: [4]T.CssLength = undefined;
    for (0..n) |i| {
        ls[i] = parseLength(toks[i], sheet) orelse return null;
    }
    return switch (n) {
        1 => .{ ls[0], ls[0], ls[0], ls[0] },
        2 => .{ ls[0], ls[1], ls[0], ls[1] },
        3 => .{ ls[0], ls[1], ls[2], ls[1] },
        else => .{ ls[0], ls[1], ls[2], ls[3] },
    };
}

fn parseGradient(val_in: []const u8, sheet: ?*const T.CssStyleSheet) ?T.CssGradient {
    const val = trimWs(val_in);
    var g = T.CssGradient{};
    var inner: []const u8 = "";

    if (startsWithIgnoreCase(val, "repeating-linear-gradient(") and val[val.len - 1] == ')') {
        g.type = @intFromEnum(T.GradientType.linear);
        g.repeating = true;
        inner = val[26 .. val.len - 1];
    } else if (startsWithIgnoreCase(val, "linear-gradient(") and val[val.len - 1] == ')') {
        g.type = @intFromEnum(T.GradientType.linear);
        inner = val[16 .. val.len - 1];
    } else if (startsWithIgnoreCase(val, "repeating-radial-gradient(") and val[val.len - 1] == ')') {
        g.type = @intFromEnum(T.GradientType.radial);
        g.repeating = true;
        inner = val[26 .. val.len - 1];
    } else if (startsWithIgnoreCase(val, "radial-gradient(") and val[val.len - 1] == ')') {
        g.type = @intFromEnum(T.GradientType.radial);
        inner = val[16 .. val.len - 1];
    } else if (startsWithIgnoreCase(val, "repeating-conic-gradient(") and val[val.len - 1] == ')') {
        g.type = @intFromEnum(T.GradientType.conic);
        g.repeating = true;
        inner = val[25 .. val.len - 1];
    } else if (startsWithIgnoreCase(val, "conic-gradient(") and val[val.len - 1] == ')') {
        g.type = @intFromEnum(T.GradientType.conic);
        inner = val[15 .. val.len - 1];
    } else {
        return null;
    }

    var p: usize = 0;
    var first_arg = true;
    while (p < inner.len and g.stop_count < T.MAX_GRADIENT_STOPS) {
        const end = nextTopLevelSplit(inner, p, ',');
        const part = trimWs(inner[p..end]);
        p = if (end < inner.len) end + 1 else inner.len;
        if (part.len == 0) continue;

        if (first_arg) {
            first_arg = false;
            var is_header = false;
            if (g.type == @intFromEnum(T.GradientType.linear)) {
                if (parseAngleDeg(part)) |deg| {
                    g.angle_deg = deg;
                    is_header = true;
                } else if (startsWithIgnoreCase(part, "to ")) {
                    const dir = trimWs(part[3..]);
                    if (eqIgnoreCase(dir, "top")) g.angle_deg = 0.0 else if (eqIgnoreCase(dir, "right")) g.angle_deg = 90.0 else if (eqIgnoreCase(dir, "bottom")) g.angle_deg = 180.0 else if (eqIgnoreCase(dir, "left")) g.angle_deg = 270.0 else if (eqIgnoreCase(dir, "bottom right") or eqIgnoreCase(dir, "right bottom")) g.angle_deg = 135.0 else if (eqIgnoreCase(dir, "bottom left") or eqIgnoreCase(dir, "left bottom")) g.angle_deg = 225.0 else if (eqIgnoreCase(dir, "top right") or eqIgnoreCase(dir, "right top")) g.angle_deg = 45.0 else if (eqIgnoreCase(dir, "top left") or eqIgnoreCase(dir, "left top")) g.angle_deg = 315.0;
                    is_header = true;
                }
            }
            if (startsWithIgnoreCase(part, "in ")) {
                if (std.mem.indexOf(u8, part, "srgb") != null) g.interp_space = @intFromEnum(T.ColorSpace.srgb) else g.interp_space = @intFromEnum(T.ColorSpace.oklab);
                is_header = true;
            }
            if (g.type == @intFromEnum(T.GradientType.radial) and
                (startsWithIgnoreCase(part, "circle") or startsWithIgnoreCase(part, "ellipse") or startsWithIgnoreCase(part, "at ")))
            {
                if (std.mem.indexOf(u8, part, "at ")) |at_idx| {
                    var atoks: [2][]const u8 = undefined;
                    const an = splitSpaceTokens(part[at_idx + 3 ..], &atoks);
                    if (an >= 1) if (parseLength(atoks[0], sheet)) |lx| {
                        g.center_x = if (lx.unit == @intFromEnum(T.Unit.percent)) lx.value * 0.01 else 0.5;
                    };
                    if (an >= 2) if (parseLength(atoks[1], sheet)) |ly| {
                        g.center_y = if (ly.unit == @intFromEnum(T.Unit.percent)) ly.value * 0.01 else 0.5;
                    };
                }
                is_header = true;
            }
            if (g.type == @intFromEnum(T.GradientType.conic) and startsWithIgnoreCase(part, "from ")) {
                if (parseAngleDeg(part[5..])) |deg| g.angle_deg = deg;
                is_header = true;
            }
            if (is_header) continue;
        }

        // Color stop: `<color> [<percent>]`
        var stoks: [3][]const u8 = undefined;
        const sn = splitSpaceTokens(part, &stoks);
        if (sn >= 1) {
            if (resolveColor(stoks[0], sheet)) |col| {
                var pos_v: f32 = -1.0;
                if (sn >= 2) {
                    if (parseLength(stoks[1], sheet)) |pl| {
                        pos_v = if (pl.unit == @intFromEnum(T.Unit.percent)) pl.value * 0.01 else pl.value;
                    }
                }
                g.stops[g.stop_count] = .{ .color = col, .position = pos_v };
                g.stop_count += 1;
            }
        }
    }
    return if (g.stop_count > 0) g else null;
}

fn parseTimingFn(tok_in: []const u8) ?T.CssTimingFn {
    const tok = trimWs(tok_in);
    if (eqIgnoreCase(tok, "linear")) return .{ .kind = @intFromEnum(T.TimingKind.linear) };
    if (eqIgnoreCase(tok, "ease")) return .{ .kind = @intFromEnum(T.TimingKind.ease_default), .p0 = 0.25, .p1 = 0.1, .p2 = 0.25, .p3 = 1.0 };
    if (eqIgnoreCase(tok, "ease-in")) return .{ .kind = @intFromEnum(T.TimingKind.ease_in), .p0 = 0.42, .p1 = 0.0, .p2 = 1.0, .p3 = 1.0 };
    if (eqIgnoreCase(tok, "ease-out")) return .{ .kind = @intFromEnum(T.TimingKind.ease_out), .p0 = 0.0, .p1 = 0.0, .p2 = 0.58, .p3 = 1.0 };
    if (eqIgnoreCase(tok, "ease-in-out")) return .{ .kind = @intFromEnum(T.TimingKind.ease_in_out), .p0 = 0.42, .p1 = 0.0, .p2 = 0.58, .p3 = 1.0 };
    if (startsWithIgnoreCase(tok, "spring(") and tok[tok.len - 1] == ')') {
        const inner = tok[7 .. tok.len - 1];
        const c = nextTopLevelSplit(inner, 0, ',');
        const omega = parseFloat(inner[0..c]) orelse 26.0;
        const zeta = if (c < inner.len) (parseFloat(inner[c + 1 ..]) orelse 0.9) else 0.9;
        return .{ .kind = @intFromEnum(T.TimingKind.spring), .p0 = omega, .p1 = zeta };
    }
    if (startsWithIgnoreCase(tok, "cubic-bezier(") and tok[tok.len - 1] == ')') {
        const inner = tok[13 .. tok.len - 1];
        var vals = [4]f32{ 0.25, 0.1, 0.25, 1.0 };
        var p: usize = 0;
        for (0..4) |k| {
            const end = nextTopLevelSplit(inner, p, ',');
            vals[k] = parseFloat(inner[p..end]) orelse vals[k];
            p = if (end < inner.len) end + 1 else inner.len;
        }
        return .{ .kind = @intFromEnum(T.TimingKind.cubic_bezier), .p0 = vals[0], .p1 = vals[1], .p2 = vals[2], .p3 = vals[3] };
    }
    if (startsWithIgnoreCase(tok, "steps(") and tok[tok.len - 1] == ')') {
        const inner = tok[6 .. tok.len - 1];
        const c = nextTopLevelSplit(inner, 0, ',');
        const n = parseFloat(inner[0..c]) orelse 4.0;
        const start_f: f32 = if (c < inner.len and std.mem.indexOf(u8, inner[c + 1 ..], "start") != null) 1.0 else 0.0;
        return .{ .kind = @intFromEnum(T.TimingKind.steps), .p0 = n, .p1 = start_f };
    }
    return null;
}

fn parseBorderShorthand(val: []const u8, sheet: ?*const T.CssStyleSheet, out_w: *f32, out_st: *u32, out_col: *T.CssColor) void {
    var toks: [4][]const u8 = undefined;
    const n = splitSpaceTokens(val, &toks);
    out_w.* = 1.0;
    out_st.* = @intFromEnum(T.BorderStyle.solid);
    out_col.* = T.colorCurrent();
    for (0..n) |i| {
        if (parseBorderStyle(toks[i])) |bs| {
            out_st.* = bs;
            if (bs == @intFromEnum(T.BorderStyle.none)) out_w.* = 0.0;
        } else if (resolveColor(toks[i], sheet)) |col| {
            out_col.* = col;
        } else if (parseLength(toks[i], sheet)) |l| {
            out_w.* = @max(0.0, l.value);
        }
    }
}

fn parseGridLineSpec(val_in: []const u8, out_start: *i16, out_end: *i16, out_span: *u16) void {
    const val = trimWs(val_in);
    if (eqIgnoreCase(val, "auto")) {
        out_start.* = 0;
        out_end.* = 0;
        out_span.* = 0;
        return;
    }
    if (std.mem.indexOfScalar(u8, val, '/')) |slash| {
        const lhs = trimWs(val[0..slash]);
        const rhs = trimWs(val[slash + 1 ..]);
        if (parseFloat(lhs)) |s| out_start.* = @intFromFloat(@round(s));
        if (startsWithIgnoreCase(rhs, "span ")) {
            if (parseFloat(rhs[5..])) |sp| out_span.* = @intFromFloat(@max(1.0, @round(sp)));
        } else if (parseFloat(rhs)) |e| {
            out_end.* = @intFromFloat(@round(e));
        }
    } else if (startsWithIgnoreCase(val, "span ")) {
        if (parseFloat(val[5..])) |sp| out_span.* = @intFromFloat(@max(1.0, @round(sp)));
    } else if (parseFloat(val)) |s| {
        out_start.* = @intFromFloat(@round(s));
    }
}

fn applyDeclaration(
    prop_in: []const u8,
    val_in: []const u8,
    s: *T.CssStyle,
    sheet: ?*const T.CssStyleSheet,
    kf_map: ?*const KfNameMap,
) void {
    const prop = trimWs(prop_in);
    const val = stripImportant(val_in);
    if (prop.len == 0 or val.len == 0) return;

    // Layout & Box Model
    if (eqIgnoreCase(prop, "display")) {
        if (eqIgnoreCase(val, "grid")) s.display = @intFromEnum(T.Display.grid) else if (eqIgnoreCase(val, "block") or eqIgnoreCase(val, "flex")) s.display = @intFromEnum(T.Display.block) else if (eqIgnoreCase(val, "inline-block") or eqIgnoreCase(val, "inline")) s.display = @intFromEnum(T.Display.inline_block) else if (eqIgnoreCase(val, "none")) s.display = @intFromEnum(T.Display.none) else if (eqIgnoreCase(val, "contents")) s.display = @intFromEnum(T.Display.contents);
        s.explicit_mask |= T.propBit(.display);
    } else if (eqIgnoreCase(prop, "position")) {
        if (eqIgnoreCase(val, "static")) s.position = @intFromEnum(T.Position.static) else if (eqIgnoreCase(val, "relative")) s.position = @intFromEnum(T.Position.relative) else if (eqIgnoreCase(val, "absolute")) s.position = @intFromEnum(T.Position.absolute) else if (eqIgnoreCase(val, "fixed")) s.position = @intFromEnum(T.Position.fixed) else if (eqIgnoreCase(val, "sticky")) s.position = @intFromEnum(T.Position.sticky);
        s.explicit_mask |= T.propBit(.position);
    } else if (eqIgnoreCase(prop, "box-sizing")) {
        s.box_sizing = if (eqIgnoreCase(val, "content-box")) @intFromEnum(T.BoxSizing.content_box) else @intFromEnum(T.BoxSizing.border_box);
        s.explicit_mask |= T.propBit(.box_sizing);
    } else if (eqIgnoreCase(prop, "width")) {
        if (parseLength(val, sheet)) |l| {
            s.width = l;
            s.explicit_mask |= T.propBit(.width);
        }
    } else if (eqIgnoreCase(prop, "height")) {
        if (parseLength(val, sheet)) |l| {
            s.height = l;
            s.explicit_mask |= T.propBit(.height);
        }
    } else if (eqIgnoreCase(prop, "min-width")) {
        if (parseLength(val, sheet)) |l| {
            s.min_width = l;
            s.explicit_mask |= T.propBit(.min_size);
        }
    } else if (eqIgnoreCase(prop, "min-height")) {
        if (parseLength(val, sheet)) |l| {
            s.min_height = l;
            s.explicit_mask |= T.propBit(.min_size);
        }
    } else if (eqIgnoreCase(prop, "max-width")) {
        if (parseLength(val, sheet)) |l| {
            s.max_width = l;
            s.explicit_mask |= T.propBit(.max_size);
        }
    } else if (eqIgnoreCase(prop, "max-height")) {
        if (parseLength(val, sheet)) |l| {
            s.max_height = l;
            s.explicit_mask |= T.propBit(.max_size);
        }
    } else if (eqIgnoreCase(prop, "aspect-ratio")) {
        if (std.mem.indexOfScalar(u8, val, '/')) |sl| {
            const a = parseFloat(val[0..sl]) orelse 0.0;
            const b = parseFloat(val[sl + 1 ..]) orelse 1.0;
            if (b > 1e-4) s.aspect_ratio = a / b;
        } else if (parseFloat(val)) |v| {
            s.aspect_ratio = v;
        }
        s.explicit_mask |= T.propBit(.aspect_ratio);
    } else if (eqIgnoreCase(prop, "padding")) {
        if (parseFourLengths(val, sheet)) |ls| {
            s.padding = ls;
            s.explicit_mask |= T.propBit(.padding);
        }
    } else if (eqIgnoreCase(prop, "padding-top")) {
        if (parseLength(val, sheet)) |l| {
            s.padding[0] = l;
            s.explicit_mask |= T.propBit(.padding);
        }
    } else if (eqIgnoreCase(prop, "padding-right")) {
        if (parseLength(val, sheet)) |l| {
            s.padding[1] = l;
            s.explicit_mask |= T.propBit(.padding);
        }
    } else if (eqIgnoreCase(prop, "padding-bottom")) {
        if (parseLength(val, sheet)) |l| {
            s.padding[2] = l;
            s.explicit_mask |= T.propBit(.padding);
        }
    } else if (eqIgnoreCase(prop, "padding-left")) {
        if (parseLength(val, sheet)) |l| {
            s.padding[3] = l;
            s.explicit_mask |= T.propBit(.padding);
        }
    } else if (eqIgnoreCase(prop, "margin")) {
        if (parseFourLengths(val, sheet)) |ls| {
            s.margin = ls;
            s.explicit_mask |= T.propBit(.margin);
        }
    } else if (eqIgnoreCase(prop, "margin-top")) {
        if (parseLength(val, sheet)) |l| {
            s.margin[0] = l;
            s.explicit_mask |= T.propBit(.margin);
        }
    } else if (eqIgnoreCase(prop, "margin-right")) {
        if (parseLength(val, sheet)) |l| {
            s.margin[1] = l;
            s.explicit_mask |= T.propBit(.margin);
        }
    } else if (eqIgnoreCase(prop, "margin-bottom")) {
        if (parseLength(val, sheet)) |l| {
            s.margin[2] = l;
            s.explicit_mask |= T.propBit(.margin);
        }
    } else if (eqIgnoreCase(prop, "margin-left")) {
        if (parseLength(val, sheet)) |l| {
            s.margin[3] = l;
            s.explicit_mask |= T.propBit(.margin);
        }
    } else if (eqIgnoreCase(prop, "inset")) {
        if (parseFourLengths(val, sheet)) |ls| {
            s.inset = ls;
            s.explicit_mask |= T.propBit(.inset);
        }
    } else if (eqIgnoreCase(prop, "top")) {
        if (parseLength(val, sheet)) |l| {
            s.inset[0] = l;
            s.explicit_mask |= T.propBit(.inset);
        }
    } else if (eqIgnoreCase(prop, "right")) {
        if (parseLength(val, sheet)) |l| {
            s.inset[1] = l;
            s.explicit_mask |= T.propBit(.inset);
        }
    } else if (eqIgnoreCase(prop, "bottom")) {
        if (parseLength(val, sheet)) |l| {
            s.inset[2] = l;
            s.explicit_mask |= T.propBit(.inset);
        }
    } else if (eqIgnoreCase(prop, "left")) {
        if (parseLength(val, sheet)) |l| {
            s.inset[3] = l;
            s.explicit_mask |= T.propBit(.inset);
        }
    } else if (eqIgnoreCase(prop, "z-index")) {
        if (parseFloat(val)) |z| {
            s.z_index = @intFromFloat(@round(z));
            s.has_z_index = true;
            s.explicit_mask |= T.propBit(.z_index);
        }
    } else if (eqIgnoreCase(prop, "order")) {
        if (parseFloat(val)) |o| {
            s.order = @intFromFloat(@round(o));
            s.explicit_mask |= T.propBit(.order);
        }
    } else if (eqIgnoreCase(prop, "overflow")) {
        var toks: [2][]const u8 = undefined;
        const n = splitSpaceTokens(val, &toks);
        if (n >= 1) if (parseOverflow(toks[0])) |ov| {
            s.overflow_x = ov;
            s.overflow_y = ov;
            s.explicit_mask |= T.propBit(.overflow);
        };
        if (n >= 2) if (parseOverflow(toks[1])) |ov| {
            s.overflow_y = ov;
        };
    } else if (eqIgnoreCase(prop, "overflow-x")) {
        if (parseOverflow(val)) |ov| {
            s.overflow_x = ov;
            s.explicit_mask |= T.propBit(.overflow);
        }
    } else if (eqIgnoreCase(prop, "overflow-y")) {
        if (parseOverflow(val)) |ov| {
            s.overflow_y = ov;
            s.explicit_mask |= T.propBit(.overflow);
        }
    } else if (eqIgnoreCase(prop, "visibility")) {
        if (eqIgnoreCase(val, "hidden")) s.visibility = @intFromEnum(T.Visibility.hidden) else if (eqIgnoreCase(val, "collapse")) s.visibility = @intFromEnum(T.Visibility.collapse) else s.visibility = @intFromEnum(T.Visibility.visible);
        s.explicit_mask |= T.propBit(.visibility);
    } else if (eqIgnoreCase(prop, "pointer-events")) {
        s.pointer_events = if (eqIgnoreCase(val, "none")) @intFromEnum(T.PointerEvents.none) else @intFromEnum(T.PointerEvents.auto);
        s.explicit_mask |= T.propBit(.pointer_events);
    } else if (eqIgnoreCase(prop, "cursor")) {
        if (eqIgnoreCase(val, "pointer")) s.cursor = @intFromEnum(T.Cursor.pointer) else if (eqIgnoreCase(val, "text")) s.cursor = @intFromEnum(T.Cursor.text) else if (eqIgnoreCase(val, "grab")) s.cursor = @intFromEnum(T.Cursor.grab) else if (eqIgnoreCase(val, "not-allowed")) s.cursor = @intFromEnum(T.Cursor.not_allowed) else if (eqIgnoreCase(val, "crosshair")) s.cursor = @intFromEnum(T.Cursor.crosshair) else s.cursor = @intFromEnum(T.Cursor.auto);
        s.explicit_mask |= T.propBit(.cursor);
    } else if (eqIgnoreCase(prop, "isolation")) {
        s.isolation = if (eqIgnoreCase(val, "isolate")) @intFromEnum(T.Isolation.isolate) else @intFromEnum(T.Isolation.auto);
        s.explicit_mask |= T.propBit(.isolation);
    }
    // CSS Grid
    else if (eqIgnoreCase(prop, "grid-template-columns")) {
        s.grid_cols = parseGridTemplate(val, sheet);
        s.explicit_mask |= T.propBit(.grid_template_cols);
    } else if (eqIgnoreCase(prop, "grid-template-rows")) {
        s.grid_rows = parseGridTemplate(val, sheet);
        s.explicit_mask |= T.propBit(.grid_template_rows);
    } else if (eqIgnoreCase(prop, "grid-auto-columns")) {
        if (parseTrackSize(val, sheet)) |tr| {
            s.grid_auto_cols = tr;
            s.explicit_mask |= T.propBit(.grid_auto_tracks);
        }
    } else if (eqIgnoreCase(prop, "grid-auto-rows")) {
        if (parseTrackSize(val, sheet)) |tr| {
            s.grid_auto_rows = tr;
            s.explicit_mask |= T.propBit(.grid_auto_tracks);
        }
    } else if (eqIgnoreCase(prop, "grid-auto-flow")) {
        const has_col = std.mem.indexOf(u8, val, "column") != null;
        const has_dense = std.mem.indexOf(u8, val, "dense") != null;
        s.grid_auto_flow = if (has_col and has_dense)
            @intFromEnum(T.AutoFlow.column_dense)
        else if (has_col)
            @intFromEnum(T.AutoFlow.column)
        else if (has_dense)
            @intFromEnum(T.AutoFlow.row_dense)
        else
            @intFromEnum(T.AutoFlow.row);
        s.explicit_mask |= T.propBit(.grid_auto_flow);
    } else if (eqIgnoreCase(prop, "gap") or eqIgnoreCase(prop, "grid-gap")) {
        var toks: [2][]const u8 = undefined;
        const n = splitSpaceTokens(val, &toks);
        if (n >= 1) if (parseLength(toks[0], sheet)) |rg| {
            s.row_gap = rg;
            s.col_gap = rg;
            s.explicit_mask |= T.propBit(.gap);
        };
        if (n >= 2) if (parseLength(toks[1], sheet)) |cg| {
            s.col_gap = cg;
        };
    } else if (eqIgnoreCase(prop, "row-gap")) {
        if (parseLength(val, sheet)) |l| {
            s.row_gap = l;
            s.explicit_mask |= T.propBit(.gap);
        }
    } else if (eqIgnoreCase(prop, "column-gap")) {
        if (parseLength(val, sheet)) |l| {
            s.col_gap = l;
            s.explicit_mask |= T.propBit(.gap);
        }
    } else if (eqIgnoreCase(prop, "grid-column")) {
        parseGridLineSpec(val, &s.grid_place.col_start, &s.grid_place.col_end, &s.grid_place.col_span);
        s.explicit_mask |= T.propBit(.grid_placement);
    } else if (eqIgnoreCase(prop, "grid-row")) {
        parseGridLineSpec(val, &s.grid_place.row_start, &s.grid_place.row_end, &s.grid_place.row_span);
        s.explicit_mask |= T.propBit(.grid_placement);
    } else if (eqIgnoreCase(prop, "grid-area")) {
        s.grid_place.area_hash = T.hashStr(val);
        s.explicit_mask |= T.propBit(.grid_placement);
    } else if (eqIgnoreCase(prop, "justify-items")) {
        if (parseAlign(val)) |a| {
            s.justify_items = a;
            s.explicit_mask |= T.propBit(.align_container);
        }
    } else if (eqIgnoreCase(prop, "align-items")) {
        if (parseAlign(val)) |a| {
            s.align_items = a;
            s.explicit_mask |= T.propBit(.align_container);
        }
    } else if (eqIgnoreCase(prop, "place-items")) {
        var toks: [2][]const u8 = undefined;
        const n = splitSpaceTokens(val, &toks);
        if (n >= 1) if (parseAlign(toks[0])) |a| {
            s.align_items = a;
            s.justify_items = a;
            s.explicit_mask |= T.propBit(.align_container);
        };
        if (n >= 2) if (parseAlign(toks[1])) |a| {
            s.justify_items = a;
        };
    } else if (eqIgnoreCase(prop, "justify-content")) {
        if (parseAlign(val)) |a| {
            s.justify_content = a;
            s.explicit_mask |= T.propBit(.align_container);
        }
    } else if (eqIgnoreCase(prop, "align-content")) {
        if (parseAlign(val)) |a| {
            s.align_content = a;
            s.explicit_mask |= T.propBit(.align_container);
        }
    } else if (eqIgnoreCase(prop, "place-content")) {
        var toks: [2][]const u8 = undefined;
        const n = splitSpaceTokens(val, &toks);
        if (n >= 1) if (parseAlign(toks[0])) |a| {
            s.align_content = a;
            s.justify_content = a;
            s.explicit_mask |= T.propBit(.align_container);
        };
        if (n >= 2) if (parseAlign(toks[1])) |a| {
            s.justify_content = a;
        };
    } else if (eqIgnoreCase(prop, "justify-self")) {
        if (parseAlign(val)) |a| {
            s.justify_self = a;
            s.explicit_mask |= T.propBit(.align_self);
        }
    } else if (eqIgnoreCase(prop, "align-self")) {
        if (parseAlign(val)) |a| {
            s.align_self = a;
            s.explicit_mask |= T.propBit(.align_self);
        }
    } else if (eqIgnoreCase(prop, "place-self")) {
        var toks: [2][]const u8 = undefined;
        const n = splitSpaceTokens(val, &toks);
        if (n >= 1) if (parseAlign(toks[0])) |a| {
            s.align_self = a;
            s.justify_self = a;
            s.explicit_mask |= T.propBit(.align_self);
        };
        if (n >= 2) if (parseAlign(toks[1])) |a| {
            s.justify_self = a;
        };
    }
    // Backgrounds, Borders, Corners, Shadows & Effects
    else if (eqIgnoreCase(prop, "background-color")) {
        if (resolveColor(val, sheet)) |col| {
            s.bg_color = col;
            s.explicit_mask |= T.propBit(.bg_color);
        }
    } else if (eqIgnoreCase(prop, "background") or eqIgnoreCase(prop, "background-image")) {
        if (parseGradient(val, sheet)) |grad| {
            s.bg_gradient = grad;
            s.explicit_mask |= T.propBit(.bg_gradient);
        } else if (resolveColor(val, sheet)) |col| {
            s.bg_color = col;
            s.bg_gradient.type = @intFromEnum(T.GradientType.none);
            s.explicit_mask |= T.propBit(.bg_color) | T.propBit(.bg_gradient);
        }
    } else if (eqIgnoreCase(prop, "background-size")) {
        if (eqIgnoreCase(val, "cover")) s.bg_image.size_mode = 1 else if (eqIgnoreCase(val, "contain")) s.bg_image.size_mode = 2 else s.bg_image.size_mode = 0;
        s.explicit_mask |= T.propBit(.bg_image);
    } else if (eqIgnoreCase(prop, "object-fit")) {
        if (eqIgnoreCase(val, "contain")) s.object_fit = @intFromEnum(T.ObjectFit.contain) else if (eqIgnoreCase(val, "cover")) s.object_fit = @intFromEnum(T.ObjectFit.cover) else if (eqIgnoreCase(val, "none")) s.object_fit = @intFromEnum(T.ObjectFit.none) else if (eqIgnoreCase(val, "scale-down")) s.object_fit = @intFromEnum(T.ObjectFit.scale_down) else s.object_fit = @intFromEnum(T.ObjectFit.fill);
        s.explicit_mask |= T.propBit(.object_fit);
    } else if (eqIgnoreCase(prop, "image-rendering")) {
        s.image_rendering = if (eqIgnoreCase(val, "pixelated")) 1 else if (eqIgnoreCase(val, "crisp-edges")) 2 else 0;
        s.explicit_mask |= T.propBit(.image_rendering);
    } else if (eqIgnoreCase(prop, "border")) {
        var bw: f32 = 0.0;
        var bs: u32 = 0;
        var bc: T.CssColor = .{};
        parseBorderShorthand(val, sheet, &bw, &bs, &bc);
        for (0..4) |i| {
            s.border_width[i] = bw;
            s.border_style[i] = bs;
            s.border_color[i] = bc;
        }
        s.explicit_mask |= T.propBit(.border_width) | T.propBit(.border_style) | T.propBit(.border_color);
    } else if (eqIgnoreCase(prop, "border-top") or eqIgnoreCase(prop, "border-right") or eqIgnoreCase(prop, "border-bottom") or eqIgnoreCase(prop, "border-left")) {
        const side: usize = if (eqIgnoreCase(prop, "border-top")) 0 else if (eqIgnoreCase(prop, "border-right")) 1 else if (eqIgnoreCase(prop, "border-bottom")) 2 else 3;
        parseBorderShorthand(val, sheet, &s.border_width[side], &s.border_style[side], &s.border_color[side]);
        s.explicit_mask |= T.propBit(.border_width) | T.propBit(.border_style) | T.propBit(.border_color);
    } else if (eqIgnoreCase(prop, "border-width")) {
        if (parseFourLengths(val, sheet)) |ls| {
            for (0..4) |i| s.border_width[i] = @max(0.0, ls[i].value);
            s.explicit_mask |= T.propBit(.border_width);
        }
    } else if (eqIgnoreCase(prop, "border-color")) {
        if (resolveColor(val, sheet)) |col| {
            for (0..4) |i| s.border_color[i] = col;
            s.explicit_mask |= T.propBit(.border_color);
        }
    } else if (eqIgnoreCase(prop, "border-style")) {
        if (parseBorderStyle(val)) |bs| {
            for (0..4) |i| s.border_style[i] = bs;
            s.explicit_mask |= T.propBit(.border_style);
        }
    } else if (eqIgnoreCase(prop, "border-radius")) {
        if (parseFourLengths(val, sheet)) |ls| {
            s.border_radius = ls;
            s.explicit_mask |= T.propBit(.border_radius);
        }
    } else if (eqIgnoreCase(prop, "corner-squircle")) {
        if (parseFloat(val)) |n| {
            s.corner_squircle = @max(2.0, @min(6.0, n));
            s.explicit_mask |= T.propBit(.corner_squircle);
        }
    } else if (eqIgnoreCase(prop, "outline")) {
        parseBorderShorthand(val, sheet, &s.outline.width, &s.outline.style, &s.outline.color);
        s.explicit_mask |= T.propBit(.outline);
    } else if (eqIgnoreCase(prop, "outline-offset")) {
        if (parseLength(val, sheet)) |l| {
            s.outline.offset = l.value;
            s.explicit_mask |= T.propBit(.outline);
        }
    } else if (eqIgnoreCase(prop, "box-shadow")) {
        s.shadow_count = 0;
        if (!eqIgnoreCase(val, "none")) {
            var p: usize = 0;
            while (p < val.len and s.shadow_count < T.MAX_SHADOWS) {
                const end = nextTopLevelSplit(val, p, ',');
                const part = trimWs(val[p..end]);
                p = if (end < val.len) end + 1 else val.len;
                var toks: [8][]const u8 = undefined;
                const n = splitSpaceTokens(part, &toks);
                var sh = T.CssBoxShadow{ .color = T.colorRgba(0, 0, 0, 0.35) };
                var nums: [4]f32 = .{ 0, 0, 0, 0 };
                var num_cnt: usize = 0;
                for (0..n) |i| {
                    if (eqIgnoreCase(toks[i], "inset")) {
                        sh.inset = true;
                    } else if (resolveColor(toks[i], sheet)) |col| {
                        sh.color = col;
                    } else if (parseLength(toks[i], sheet)) |l| {
                        if (num_cnt < 4) {
                            nums[num_cnt] = l.value;
                            num_cnt += 1;
                        }
                    }
                }
                if (num_cnt >= 2) {
                    sh.offset_x = nums[0];
                    sh.offset_y = nums[1];
                    sh.blur_radius = nums[2];
                    sh.spread_radius = nums[3];
                    s.shadows[s.shadow_count] = sh;
                    s.shadow_count += 1;
                }
            }
        }
        s.explicit_mask |= T.propBit(.box_shadow);
    } else if (eqIgnoreCase(prop, "opacity")) {
        if (parseFloat(val)) |op| {
            s.opacity = T.clamp01(op);
            s.explicit_mask |= T.propBit(.opacity);
        }
    } else if (eqIgnoreCase(prop, "mix-blend-mode")) {
        if (eqIgnoreCase(val, "multiply")) s.blend_mode = 1 else if (eqIgnoreCase(val, "screen")) s.blend_mode = 2 else if (eqIgnoreCase(val, "overlay")) s.blend_mode = 3 else if (eqIgnoreCase(val, "darken")) s.blend_mode = 4 else if (eqIgnoreCase(val, "lighten")) s.blend_mode = 5 else if (eqIgnoreCase(val, "plus-lighter")) s.blend_mode = 6 else s.blend_mode = 0;
        s.explicit_mask |= T.propBit(.blend_mode);
    } else if (eqIgnoreCase(prop, "backdrop-filter")) {
        s.backdrop_filter = .{};
        var toks: [6][]const u8 = undefined;
        const n = splitSpaceTokens(val, &toks);
        for (0..n) |i| {
            const tk = toks[i];
            if (startsWithIgnoreCase(tk, "blur(") and tk[tk.len - 1] == ')') {
                if (parseLength(tk[5 .. tk.len - 1], sheet)) |l| s.backdrop_filter.blur_px = @max(0.0, l.value);
            } else if (startsWithIgnoreCase(tk, "saturate(") and tk[tk.len - 1] == ')') {
                if (parseLength(tk[9 .. tk.len - 1], sheet)) |l| {
                    s.backdrop_filter.saturate = if (l.unit == @intFromEnum(T.Unit.percent)) l.value * 0.01 else l.value;
                }
            } else if (startsWithIgnoreCase(tk, "brightness(") and tk[tk.len - 1] == ')') {
                if (parseLength(tk[11 .. tk.len - 1], sheet)) |l| {
                    s.backdrop_filter.brightness = if (l.unit == @intFromEnum(T.Unit.percent)) l.value * 0.01 else l.value;
                }
            }
        }
        s.explicit_mask |= T.propBit(.backdrop_filter);
    } else if (eqIgnoreCase(prop, "filter")) {
        s.filter = T.filterIdentity();
        var toks: [8][]const u8 = undefined;
        const n = splitSpaceTokens(val, &toks);
        for (0..n) |i| {
            const tk = toks[i];
            const open = std.mem.indexOfScalar(u8, tk, '(') orelse continue;
            if (tk[tk.len - 1] != ')') continue;
            const fn_name = tk[0..open];
            const arg = tk[open + 1 .. tk.len - 1];
            if (eqIgnoreCase(fn_name, "brightness")) {
                if (parseLength(arg, sheet)) |l| s.filter.brightness = if (l.unit == @intFromEnum(T.Unit.percent)) l.value * 0.01 else l.value;
            } else if (eqIgnoreCase(fn_name, "contrast")) {
                if (parseLength(arg, sheet)) |l| s.filter.contrast = if (l.unit == @intFromEnum(T.Unit.percent)) l.value * 0.01 else l.value;
            } else if (eqIgnoreCase(fn_name, "saturate")) {
                if (parseLength(arg, sheet)) |l| s.filter.saturate = if (l.unit == @intFromEnum(T.Unit.percent)) l.value * 0.01 else l.value;
            } else if (eqIgnoreCase(fn_name, "grayscale")) {
                if (parseLength(arg, sheet)) |l| s.filter.grayscale = if (l.unit == @intFromEnum(T.Unit.percent)) l.value * 0.01 else l.value;
            } else if (eqIgnoreCase(fn_name, "sepia")) {
                if (parseLength(arg, sheet)) |l| s.filter.sepia = if (l.unit == @intFromEnum(T.Unit.percent)) l.value * 0.01 else l.value;
            } else if (eqIgnoreCase(fn_name, "invert")) {
                if (parseLength(arg, sheet)) |l| s.filter.invert = if (l.unit == @intFromEnum(T.Unit.percent)) l.value * 0.01 else l.value;
            } else if (eqIgnoreCase(fn_name, "hue-rotate")) {
                if (parseAngleDeg(arg)) |d| s.filter.hue_rotate_deg = d;
            }
        }
        s.explicit_mask |= T.propBit(.filter);
    } else if (eqIgnoreCase(prop, "clip-path")) {
        s.clip_path = .{};
        if (startsWithIgnoreCase(val, "circle(") and val[val.len - 1] == ')') {
            s.clip_path.kind = 2;
            s.clip_path.params = .{ 0.5, 0.5, 0.0, 0.0 };
            if (parseLength(val[7 .. val.len - 1], sheet)) |l| s.clip_path.params[2] = l.value;
        } else if (startsWithIgnoreCase(val, "inset(") and val[val.len - 1] == ')') {
            s.clip_path.kind = 1;
            if (parseFourLengths(val[6 .. val.len - 1], sheet)) |ls| {
                s.clip_path.params = .{ ls[0].value, ls[1].value, ls[2].value, ls[3].value };
            }
        }
        s.explicit_mask |= T.propBit(.clip_path);
    }
    // Transforms
    else if (eqIgnoreCase(prop, "transform")) {
        s.transform.op_count = 0;
        if (!eqIgnoreCase(val, "none")) {
            var toks: [T.MAX_TRANSFORM_OPS][]const u8 = undefined;
            const n = splitSpaceTokens(val, &toks);
            for (0..n) |i| {
                if (s.transform.op_count >= T.MAX_TRANSFORM_OPS) break;
                const tk = toks[i];
                const open = std.mem.indexOfScalar(u8, tk, '(') orelse continue;
                if (tk[tk.len - 1] != ')') continue;
                const fn_name = tk[0..open];
                const arg = tk[open + 1 .. tk.len - 1];
                var op: ?T.CssTransformOp = null;
                if (eqIgnoreCase(fn_name, "translate")) {
                    const c = nextTopLevelSplit(arg, 0, ',');
                    const lx = parseLength(arg[0..c], sheet) orelse T.CssLength{};
                    const ly = if (c < arg.len) (parseLength(arg[c + 1 ..], sheet) orelse T.CssLength{}) else T.CssLength{};
                    op = .{ .kind = @intFromEnum(T.TransformOpKind.translate), .x = lx, .y = ly };
                } else if (eqIgnoreCase(fn_name, "translateX")) {
                    const lx = parseLength(arg, sheet) orelse T.CssLength{};
                    op = .{ .kind = @intFromEnum(T.TransformOpKind.translate), .x = lx, .y = .{ .unit = @intFromEnum(T.Unit.px), .value = 0 } };
                } else if (eqIgnoreCase(fn_name, "translateY")) {
                    const ly = parseLength(arg, sheet) orelse T.CssLength{};
                    op = .{ .kind = @intFromEnum(T.TransformOpKind.translate), .x = .{ .unit = @intFromEnum(T.Unit.px), .value = 0 }, .y = ly };
                } else if (eqIgnoreCase(fn_name, "scale")) {
                    const c = nextTopLevelSplit(arg, 0, ',');
                    const sx = parseFloat(arg[0..c]) orelse 1.0;
                    const sy = if (c < arg.len) (parseFloat(arg[c + 1 ..]) orelse sx) else sx;
                    op = .{ .kind = @intFromEnum(T.TransformOpKind.scale), .a = sx, .b = sy, .c = 1.0 };
                } else if (eqIgnoreCase(fn_name, "rotate") or eqIgnoreCase(fn_name, "rotateZ")) {
                    if (parseAngleDeg(arg)) |d| op = .{ .kind = @intFromEnum(T.TransformOpKind.rotate_z), .a = d };
                } else if (eqIgnoreCase(fn_name, "rotateX")) {
                    if (parseAngleDeg(arg)) |d| op = .{ .kind = @intFromEnum(T.TransformOpKind.rotate_x), .a = d };
                } else if (eqIgnoreCase(fn_name, "rotateY")) {
                    if (parseAngleDeg(arg)) |d| op = .{ .kind = @intFromEnum(T.TransformOpKind.rotate_y), .a = d };
                } else if (eqIgnoreCase(fn_name, "skew")) {
                    const c = nextTopLevelSplit(arg, 0, ',');
                    const ax = parseAngleDeg(arg[0..c]) orelse 0.0;
                    const ay = if (c < arg.len) (parseAngleDeg(arg[c + 1 ..]) orelse 0.0) else 0.0;
                    op = .{ .kind = @intFromEnum(T.TransformOpKind.skew), .a = ax, .b = ay };
                } else if (eqIgnoreCase(fn_name, "perspective")) {
                    if (parseLength(arg, sheet)) |l| op = .{ .kind = @intFromEnum(T.TransformOpKind.perspective), .a = l.value };
                }
                if (op) |valid_op| {
                    s.transform.ops[s.transform.op_count] = valid_op;
                    s.transform.op_count += 1;
                }
            }
        }
        s.explicit_mask |= T.propBit(.transform);
    } else if (eqIgnoreCase(prop, "transform-origin")) {
        var toks: [2][]const u8 = undefined;
        const n = splitSpaceTokens(val, &toks);
        if (n >= 1) if (parseLength(toks[0], sheet)) |l| {
            s.transform.origin_x = l;
        };
        if (n >= 2) if (parseLength(toks[1], sheet)) |l| {
            s.transform.origin_y = l;
        };
        s.explicit_mask |= T.propBit(.transform_origin);
    } else if (eqIgnoreCase(prop, "perspective")) {
        if (parseLength(val, sheet)) |l| {
            s.transform.perspective = l.value;
            s.explicit_mask |= T.propBit(.perspective);
        }
    }
    // Typography
    else if (eqIgnoreCase(prop, "color")) {
        if (resolveColor(val, sheet)) |col| {
            s.typo.color = col;
            s.explicit_mask |= T.propBit(.color);
        }
    } else if (eqIgnoreCase(prop, "font-family")) {
        if (std.mem.indexOf(u8, val, "mono") != null or std.mem.indexOf(u8, val, "Mono") != null) {
            s.typo.font_generic = 1;
        } else if (std.mem.indexOf(u8, val, "rounded") != null or std.mem.indexOf(u8, val, "Rounded") != null) {
            s.typo.font_generic = 2;
        } else if (std.mem.indexOf(u8, val, "serif") != null and std.mem.indexOf(u8, val, "sans") == null) {
            s.typo.font_generic = 3;
        } else {
            s.typo.font_generic = 0;
        }
        // Copy first unquoted custom family if not a generic keyword
        const comma = std.mem.indexOfScalar(u8, val, ',') orelse val.len;
        var fam = trimWs(val[0..comma]);
        if (fam.len >= 2 and (fam[0] == '"' or fam[0] == '\'')) fam = fam[1 .. fam.len - 1];
        s.typo.font_family = @splat(0);
        if (!eqIgnoreCase(fam, "sans-serif") and !eqIgnoreCase(fam, "system-ui") and !eqIgnoreCase(fam, "monospace") and !eqIgnoreCase(fam, "serif") and !eqIgnoreCase(fam, "rounded")) {
            const cn = @min(fam.len, 31);
            @memcpy(s.typo.font_family[0..cn], fam[0..cn]);
        }
        s.explicit_mask |= T.propBit(.font_family);
    } else if (eqIgnoreCase(prop, "font-size")) {
        if (parseLength(val, sheet)) |l| {
            s.typo.font_size = l;
            s.explicit_mask |= T.propBit(.font_size);
        }
    } else if (eqIgnoreCase(prop, "font-weight")) {
        if (eqIgnoreCase(val, "normal")) s.typo.font_weight = 400.0 else if (eqIgnoreCase(val, "medium")) s.typo.font_weight = 500.0 else if (eqIgnoreCase(val, "semibold")) s.typo.font_weight = 600.0 else if (eqIgnoreCase(val, "bold")) s.typo.font_weight = 700.0 else if (eqIgnoreCase(val, "extrabold") or eqIgnoreCase(val, "heavy")) s.typo.font_weight = 800.0 else if (eqIgnoreCase(val, "black")) s.typo.font_weight = 900.0 else if (eqIgnoreCase(val, "light")) s.typo.font_weight = 300.0 else if (parseFloat(val)) |w| s.typo.font_weight = @max(100.0, @min(900.0, w));
        s.explicit_mask |= T.propBit(.font_weight);
    } else if (eqIgnoreCase(prop, "font-style")) {
        s.typo.font_style = if (eqIgnoreCase(val, "italic")) 1 else if (eqIgnoreCase(val, "oblique")) 2 else 0;
        s.explicit_mask |= T.propBit(.font_style);
    } else if (eqIgnoreCase(prop, "line-height")) {
        var unit: []const u8 = "";
        if (parseFloatPrefix(val, &unit)) |v| {
            if (eqIgnoreCase(unit, "px")) {
                s.typo.line_height_px = @max(1.0, v);
            } else {
                s.typo.line_height_px = 0.0;
                s.typo.line_height = @max(0.5, v);
            }
            s.explicit_mask |= T.propBit(.line_height);
        }
    } else if (eqIgnoreCase(prop, "letter-spacing")) {
        if (parseLength(val, sheet)) |l| {
            s.typo.letter_spacing = l.value;
            s.explicit_mask |= T.propBit(.letter_spacing);
        }
    } else if (eqIgnoreCase(prop, "word-spacing")) {
        if (parseLength(val, sheet)) |l| {
            s.typo.word_spacing = l.value;
            s.explicit_mask |= T.propBit(.word_spacing);
        }
    } else if (eqIgnoreCase(prop, "text-align")) {
        if (eqIgnoreCase(val, "left")) s.typo.text_align = 1 else if (eqIgnoreCase(val, "center")) s.typo.text_align = 2 else if (eqIgnoreCase(val, "right")) s.typo.text_align = 3 else if (eqIgnoreCase(val, "end")) s.typo.text_align = 4 else if (eqIgnoreCase(val, "justify")) s.typo.text_align = 5 else s.typo.text_align = 0;
        s.explicit_mask |= T.propBit(.text_align);
    } else if (eqIgnoreCase(prop, "vertical-align")) {
        if (eqIgnoreCase(val, "top")) s.typo.vertical_align = 1 else if (eqIgnoreCase(val, "middle")) s.typo.vertical_align = 2 else if (eqIgnoreCase(val, "bottom")) s.typo.vertical_align = 3 else s.typo.vertical_align = 0;
    } else if (eqIgnoreCase(prop, "text-decoration")) {
        var toks: [4][]const u8 = undefined;
        const n = splitSpaceTokens(val, &toks);
        s.typo.text_decoration_line = 0;
        for (0..n) |i| {
            if (eqIgnoreCase(toks[i], "underline")) s.typo.text_decoration_line |= 1 else if (eqIgnoreCase(toks[i], "overline")) s.typo.text_decoration_line |= 2 else if (eqIgnoreCase(toks[i], "line-through")) s.typo.text_decoration_line |= 4 else if (eqIgnoreCase(toks[i], "dashed")) s.typo.text_decoration_style = 1 else if (eqIgnoreCase(toks[i], "dotted")) s.typo.text_decoration_style = 2 else if (eqIgnoreCase(toks[i], "wavy")) s.typo.text_decoration_style = 3 else if (eqIgnoreCase(toks[i], "double")) s.typo.text_decoration_style = 4 else if (resolveColor(toks[i], sheet)) |col| s.typo.text_decoration_color = col;
        }
        s.explicit_mask |= T.propBit(.text_decoration);
    } else if (eqIgnoreCase(prop, "text-transform")) {
        if (eqIgnoreCase(val, "uppercase")) s.typo.text_transform = 1 else if (eqIgnoreCase(val, "lowercase")) s.typo.text_transform = 2 else if (eqIgnoreCase(val, "capitalize")) s.typo.text_transform = 3 else s.typo.text_transform = 0;
        s.explicit_mask |= T.propBit(.text_transform);
    } else if (eqIgnoreCase(prop, "white-space")) {
        if (eqIgnoreCase(val, "nowrap")) s.typo.white_space = 1 else if (eqIgnoreCase(val, "pre")) s.typo.white_space = 2 else if (eqIgnoreCase(val, "pre-wrap")) s.typo.white_space = 3 else if (eqIgnoreCase(val, "pre-line")) s.typo.white_space = 4 else s.typo.white_space = 0;
        s.explicit_mask |= T.propBit(.white_space);
    } else if (eqIgnoreCase(prop, "overflow-wrap") or eqIgnoreCase(prop, "word-wrap") or eqIgnoreCase(prop, "word-break")) {
        if (eqIgnoreCase(val, "break-word") or eqIgnoreCase(val, "anywhere")) s.typo.overflow_wrap = 1 else if (eqIgnoreCase(val, "break-all")) s.typo.overflow_wrap = 2 else s.typo.overflow_wrap = 0;
        s.explicit_mask |= T.propBit(.white_space);
    } else if (eqIgnoreCase(prop, "text-overflow")) {
        s.typo.text_overflow = if (eqIgnoreCase(val, "ellipsis")) 1 else 0;
        s.explicit_mask |= T.propBit(.text_overflow);
    } else if (eqIgnoreCase(prop, "line-clamp") or eqIgnoreCase(prop, "-webkit-line-clamp")) {
        if (parseFloat(val)) |lc| {
            s.typo.line_clamp = @intFromFloat(@max(0.0, @round(lc)));
            s.explicit_mask |= T.propBit(.text_overflow);
        }
    } else if (eqIgnoreCase(prop, "direction")) {
        s.typo.direction = if (eqIgnoreCase(val, "rtl")) 1 else 0;
        s.explicit_mask |= T.propBit(.direction);
    } else if (eqIgnoreCase(prop, "font-variant-numeric")) {
        s.typo.tabular_nums = (std.mem.indexOf(u8, val, "tabular") != null);
    } else if (eqIgnoreCase(prop, "text-wrap")) {
        s.typo.optimal_wrapping = !(eqIgnoreCase(val, "nowrap") or eqIgnoreCase(val, "greedy"));
    } else if (eqIgnoreCase(prop, "text-shadow")) {
        s.typo.text_shadow = .{};
        if (!eqIgnoreCase(val, "none")) {
            var toks: [5][]const u8 = undefined;
            const n = splitSpaceTokens(val, &toks);
            var nums = [3]f32{ 0, 0, 0 };
            var nc: usize = 0;
            s.typo.text_shadow.color = T.colorRgba(0, 0, 0, 0.4);
            for (0..n) |i| {
                if (resolveColor(toks[i], sheet)) |col| {
                    s.typo.text_shadow.color = col;
                } else if (parseLength(toks[i], sheet)) |l| {
                    if (nc < 3) {
                        nums[nc] = l.value;
                        nc += 1;
                    }
                }
            }
            s.typo.text_shadow.offset_x = nums[0];
            s.typo.text_shadow.offset_y = nums[1];
            s.typo.text_shadow.blur_radius = nums[2];
        }
        s.explicit_mask |= T.propBit(.text_shadow);
    }
    // Animations & Transitions
    else if (eqIgnoreCase(prop, "transition")) {
        s.transition_count = 0;
        if (!eqIgnoreCase(val, "none")) {
            var toks: [5][]const u8 = undefined;
            const n = splitSpaceTokens(val, &toks);
            var tr = T.CssTransition{ .duration = 0.25, .timing = .{ .kind = @intFromEnum(T.TimingKind.ease_default) } };
            var time_idx: usize = 0;
            for (0..n) |i| {
                if (parseTimingFn(toks[i])) |tf| {
                    tr.timing = tf;
                } else if (parseTimeSec(toks[i])) |sec| {
                    if (time_idx == 0) tr.duration = sec else tr.delay = sec;
                    time_idx += 1;
                }
            }
            s.transitions[0] = tr;
            s.transition_count = 1;
        }
        s.explicit_mask |= T.propBit(.transitions);
    } else if (eqIgnoreCase(prop, "animation")) {
        s.animation = .{};
        if (!eqIgnoreCase(val, "none")) {
            var toks: [8][]const u8 = undefined;
            const n = splitSpaceTokens(val, &toks);
            var time_idx: usize = 0;
            for (0..n) |i| {
                const tk = toks[i];
                if (parseTimingFn(tk)) |tf| {
                    s.animation.timing = tf;
                } else if (parseTimeSec(tk)) |sec| {
                    if (time_idx == 0) s.animation.duration = sec else s.animation.delay = sec;
                    time_idx += 1;
                } else if (eqIgnoreCase(tk, "infinite")) {
                    s.animation.iteration_count = 0.0;
                } else if (eqIgnoreCase(tk, "reverse")) {
                    s.animation.direction = 1;
                } else if (eqIgnoreCase(tk, "alternate")) {
                    s.animation.direction = 2;
                } else if (eqIgnoreCase(tk, "alternate-reverse")) {
                    s.animation.direction = 3;
                } else if (eqIgnoreCase(tk, "forwards")) {
                    s.animation.fill_mode = 1;
                } else if (eqIgnoreCase(tk, "backwards")) {
                    s.animation.fill_mode = 2;
                } else if (eqIgnoreCase(tk, "both")) {
                    s.animation.fill_mode = 3;
                } else if (eqIgnoreCase(tk, "paused")) {
                    s.animation.paused = true;
                } else if (parseFloat(tk)) |iters| {
                    s.animation.iteration_count = iters;
                } else if (kf_map) |km| {
                    const id = km.get(T.hashStr(tk));
                    if (id != 0) s.animation.keyframes_id = id;
                }
            }
        }
        s.explicit_mask |= T.propBit(.animation);
    }
}

/// Parse semicolon-separated CSS declarations into `style` (supports `var(--x)` lookup).
pub fn parseDeclarations(
    css: []const u8,
    style: *T.CssStyle,
    sheet: ?*const T.CssStyleSheet,
    kf_map: ?*const KfNameMap,
) void {
    var p: usize = 0;
    while (p < css.len) {
        p = skipWsAndComments(css, p);
        if (p >= css.len) break;
        const end = nextTopLevelSplit(css, p, ';');
        const decl = trimWs(css[p..end]);
        p = if (end < css.len) end + 1 else css.len;
        if (decl.len == 0) continue;
        const colon = std.mem.indexOfScalar(u8, decl, ':') orelse continue;
        const prop = trimWs(decl[0..colon]);
        const val = trimWs(decl[colon + 1 ..]);
        applyDeclaration(prop, val, style, sheet, kf_map);
    }
}

fn parseCustomProps(decl_block: []const u8, sheet: *T.CssStyleSheet) void {
    var p: usize = 0;
    while (p < decl_block.len) {
        p = skipWsAndComments(decl_block, p);
        if (p >= decl_block.len) break;
        const end = nextTopLevelSplit(decl_block, p, ';');
        const decl = trimWs(decl_block[p..end]);
        p = if (end < decl_block.len) end + 1 else decl_block.len;
        if (!std.mem.startsWith(u8, decl, "--")) continue;
        const colon = std.mem.indexOfScalar(u8, decl, ':') orelse continue;
        const name = trimWs(decl[0..colon]);
        const val = stripImportant(decl[colon + 1 ..]);
        if (resolveColor(val, sheet)) |col| {
            _ = anim.sheetSetVarColor(sheet, T.hashStr(name), col);
        } else if (parseLength(val, sheet)) |l| {
            _ = anim.sheetSetVarLength(sheet, T.hashStr(name), l);
        } else if (parseFloat(val)) |sc| {
            _ = anim.sheetSetVarScalar(sheet, T.hashStr(name), sc);
        }
    }
}

const ParsedSelector = struct {
    hash: u64 = 0,
    hash2: u64 = 0,
    state_mask: u32 = 0,
    specificity: u32 = 0,
    is_root: bool = false,
};

fn hashBasePart(part: []const u8, spec: *u32) u64 {
    if (part.len == 0 or std.mem.eql(u8, part, "*")) return 0;
    if (part[0] == '#') {
        spec.* += (1 << 16);
        return T.hashStr(part);
    }
    if (part[0] == '.') {
        spec.* += (1 << 8);
        return T.hashStr(part);
    }
    var lower_buf: [32]u8 = undefined;
    const n = @min(part.len, lower_buf.len);
    for (0..n) |i| lower_buf[i] = asciiLower(part[i]);
    spec.* += 1;
    return T.hashStr(lower_buf[0..n]);
}

fn parseSingleSelector(sel_in: []const u8) ParsedSelector {
    var out = ParsedSelector{};
    const sel = trimWs(sel_in);
    if (sel.len == 0) return out;
    if (eqIgnoreCase(sel, ":root")) {
        out.is_root = true;
        return out;
    }

    // Split base selector from pseudo-classes (`:hover:active`, etc.)
    const colon = std.mem.indexOfScalar(u8, sel, ':') orelse sel.len;
    const base = trimWs(sel[0..colon]);
    var pseudo = sel[colon..];
    var pseudo_cnt: u32 = 0;

    while (pseudo.len > 0) {
        if (pseudo[0] == ':') pseudo = pseudo[1..];
        const next_c = std.mem.indexOfScalar(u8, pseudo, ':') orelse pseudo.len;
        const pname = trimWs(pseudo[0..next_c]);
        pseudo = pseudo[next_c..];
        if (eqIgnoreCase(pname, "hover")) {
            out.state_mask |= @intFromEnum(T.StateFlags.hover);
            pseudo_cnt += 1;
        } else if (eqIgnoreCase(pname, "active")) {
            out.state_mask |= @intFromEnum(T.StateFlags.active);
            pseudo_cnt += 1;
        } else if (eqIgnoreCase(pname, "focus")) {
            out.state_mask |= @intFromEnum(T.StateFlags.focus);
            pseudo_cnt += 1;
        } else if (eqIgnoreCase(pname, "focus-visible")) {
            out.state_mask |= @intFromEnum(T.StateFlags.focus_visible);
            pseudo_cnt += 1;
        } else if (eqIgnoreCase(pname, "disabled")) {
            out.state_mask |= @intFromEnum(T.StateFlags.disabled);
            pseudo_cnt += 1;
        } else if (eqIgnoreCase(pname, "checked")) {
            out.state_mask |= @intFromEnum(T.StateFlags.checked);
            pseudo_cnt += 1;
        }
    }

    out.specificity = pseudo_cnt << 8;
    if (base.len == 0 or std.mem.eql(u8, base, "*")) {
        out.hash = 0;
        return out;
    }

    // Support compound selectors like `button.cta`, `.tab.active`, `#hero.dark`
    var split_at: ?usize = null;
    for (1..base.len) |i| {
        if (base[i] == '.' or base[i] == '#') {
            split_at = i;
            break;
        }
    }
    if (split_at) |sp| {
        out.hash = hashBasePart(base[0..sp], &out.specificity);
        out.hash2 = hashBasePart(base[sp..], &out.specificity);
    } else {
        out.hash = hashBasePart(base, &out.specificity);
    }
    return out;
}

const MediaCond = struct {
    min_w: f32 = 0.0,
    max_w: f32 = 0.0,
    dark: i8 = -1,
    reduced_motion: i8 = -1,
};

fn parseMediaQuery(cond_str: []const u8) MediaCond {
    var mc = MediaCond{};
    if (std.mem.indexOf(u8, cond_str, "prefers-color-scheme") != null) {
        if (std.mem.indexOf(u8, cond_str, "dark") != null) mc.dark = 1 else if (std.mem.indexOf(u8, cond_str, "light") != null) mc.dark = 0;
    }
    if (std.mem.indexOf(u8, cond_str, "prefers-reduced-motion") != null) {
        if (std.mem.indexOf(u8, cond_str, "reduce") != null) mc.reduced_motion = 1;
    }
    if (std.mem.indexOf(u8, cond_str, "min-width")) |idx| {
        if (std.mem.indexOfScalarPos(u8, cond_str, idx, ':')) |col| {
            const close = std.mem.indexOfScalarPos(u8, cond_str, col, ')') orelse cond_str.len;
            if (parseLength(cond_str[col + 1 .. close], null)) |l| mc.min_w = l.value;
        }
    }
    if (std.mem.indexOf(u8, cond_str, "max-width")) |idx| {
        if (std.mem.indexOfScalarPos(u8, cond_str, idx, ':')) |col| {
            const close = std.mem.indexOfScalarPos(u8, cond_str, col, ')') orelse cond_str.len;
            if (parseLength(cond_str[col + 1 .. close], null)) |l| mc.max_w = l.value;
        }
    }
    return mc;
}

fn parseRuleBlock(
    css: []const u8,
    sheet: *T.CssStyleSheet,
    animator: ?*T.CssAnimator,
    kf_map: *KfNameMap,
    media: MediaCond,
) u32 {
    var added: u32 = 0;
    var p: usize = 0;
    while (p < css.len) {
        p = skipWsAndComments(css, p);
        if (p >= css.len) break;

        const open = std.mem.indexOfScalarPos(u8, css, p, '{') orelse break;
        const close = findMatchingClose(css, open, '{', '}');
        const header = trimWs(css[p..open]);
        const body = if (open + 1 < close) css[open + 1 .. close] else "";
        p = @min(css.len, close + 1);

        if (header.len == 0) continue;

        if (startsWithIgnoreCase(header, "@media")) {
            const sub_mc = parseMediaQuery(header[6..]);
            added += parseRuleBlock(body, sheet, animator, kf_map, sub_mc);
            continue;
        }

        if (startsWithIgnoreCase(header, "@keyframes")) {
            const kf_name = trimWs(header[10..]);
            if (animator) |an| {
                var frames: [T.MAX_KEYFRAMES]T.CssKeyframe = undefined;
                var fc: usize = 0;
                var kp: usize = 0;
                while (kp < body.len and fc < T.MAX_KEYFRAMES) {
                    kp = skipWsAndComments(body, kp);
                    if (kp >= body.len) break;
                    const ko = std.mem.indexOfScalarPos(u8, body, kp, '{') orelse break;
                    const kc = findMatchingClose(body, ko, '{', '}');
                    const stop_hdr = trimWs(body[kp..ko]);
                    const stop_body = if (ko + 1 < kc) body[ko + 1 .. kc] else "";
                    kp = @min(body.len, kc + 1);

                    var off: f32 = 0.0;
                    if (eqIgnoreCase(stop_hdr, "from")) {
                        off = 0.0;
                    } else if (eqIgnoreCase(stop_hdr, "to")) {
                        off = 1.0;
                    } else if (parseLength(stop_hdr, sheet)) |l| {
                        off = if (l.unit == @intFromEnum(T.Unit.percent)) l.value * 0.01 else l.value;
                    }
                    var st = T.styleDefault();
                    parseDeclarations(stop_body, &st, sheet, kf_map);
                    frames[fc] = .{ .offset = T.clamp01(off), .style = st, .timing = .{ .kind = @intFromEnum(T.TimingKind.ease_default) } };
                    fc += 1;
                }
                if (fc >= 2) {
                    const kf_id = anim.animatorRegisterKeyframes(an, frames[0..fc]);
                    if (kf_id != 0) kf_map.put(T.hashStr(kf_name), kf_id);
                }
            }
            continue;
        }

        // Standard selector list (comma-separated)
        var base_style = T.styleDefault();
        if (media.dark == -1 and media.min_w == 0.0 and media.max_w == 0.0 and media.reduced_motion == -1) {
            parseCustomProps(body, sheet);
        }
        parseDeclarations(body, &base_style, sheet, kf_map);

        var sp: usize = 0;
        while (sp < header.len) {
            const se = nextTopLevelSplit(header, sp, ',');
            const sel_str = trimWs(header[sp..se]);
            sp = if (se < header.len) se + 1 else header.len;
            if (sel_str.len == 0) continue;

            const ps = parseSingleSelector(sel_str);
            if (ps.is_root) continue; // :root vars already parsed above!
            if (base_style.explicit_mask == 0) continue;

            const rule = T.CssRule{
                .selector_hash = ps.hash,
                .selector_hash2 = ps.hash2,
                .state_mask = ps.state_mask,
                .specificity = ps.specificity,
                .media_min_w = media.min_w,
                .media_max_w = media.max_w,
                .media_dark = media.dark,
                .media_reduced_motion = media.reduced_motion,
                .style = base_style,
            };
            if (anim.sheetAddRule(sheet, &rule)) added += 1;
        }
    }
    return added;
}

/// Parse a complete CSS stylesheet into `sheet` (and optional `animator` for `@keyframes`).
pub fn parseStylesheet(
    css: []const u8,
    sheet: *T.CssStyleSheet,
    animator: ?*T.CssAnimator,
    kf_map_opt: ?*KfNameMap,
) u32 {
    var local_map = KfNameMap{};
    const km = kf_map_opt orelse &local_map;
    return parseRuleBlock(css, sheet, animator, km, .{});
}

// =========================================================================
// Unit Tests
// =========================================================================
test "CSS stylesheet parser handles :root vars, @media, @keyframes, Grid, OKLCH & :hover" {
    var sheet: T.CssStyleSheet = undefined;
    anim.sheetInit(&sheet);
    var animator: T.CssAnimator = undefined;
    anim.animatorInit(&animator);
    var kf_map = KfNameMap{};

    const css =
        \\:root { --accent: oklch(0.64 0.21 255deg); --pad: 18px; }
        \\@keyframes pulse { from { opacity: 0.5; } to { opacity: 1.0; } }
        \\.card {
        \\  display: grid;
        \\  grid-template-columns: 200px repeat(2, 1fr);
        \\  gap: 12px 16px;
        \\  padding: var(--pad);
        \\  background: linear-gradient(135deg, var(--accent), #ec4899);
        \\  border: 2px solid rgba(255, 255, 255, 0.25);
        \\  border-radius: 16px;
        \\  corner-squircle: 4.2;
        \\  box-shadow: 0 12px 24px -4px rgba(0, 0, 0, 0.45);
        \\  transition: all 0.25s spring(24, 0.85);
        \\  animation: pulse 1.2s ease-in-out infinite alternate;
        \\}
        \\.card:hover { transform: scale(1.04) translateY(-2px); }
    ;
    const count = parseStylesheet(css, &sheet, &animator, &kf_map);
    try std.testing.expectEqual(@as(u32, 2), count);

    var env = T.envDefault(1280, 800);
    const def = T.styleDefault();
    const sels = [_]u64{T.hashStr(".card")};
    const idle = anim.sheetResolve(&sheet, &def, &sels, 0, env);
    const hover = anim.sheetResolve(&sheet, &def, &sels, @intFromEnum(T.StateFlags.hover), env);

    try std.testing.expectEqual(@intFromEnum(T.Display.grid), idle.display);
    try std.testing.expectEqual(@as(u32, 3), idle.grid_cols.count);
    try std.testing.expectApproxEqAbs(@as(f32, 18.0), idle.padding[0].value, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 12.0), idle.row_gap.value, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 16.0), idle.col_gap.value, 1e-3);
    try std.testing.expectEqual(@as(u32, 2), idle.bg_gradient.stop_count);
    try std.testing.expectEqual(@as(u32, 1), idle.shadow_count);
    try std.testing.expect(idle.animation.keyframes_id != 0);
    try std.testing.expectEqual(@as(u32, 2), hover.transform.op_count);
    _ = &env;
}
