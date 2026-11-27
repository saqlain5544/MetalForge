const std = @import("std");
const math = std.math;
const T = @import("css_types.zig");
const anim = @import("css_anim.zig");

// =========================================================================
// Zero-GC, Zero-Allocation CSS Stylesheet & Inline Declaration Parser
//
// Parses full CSS stylesheets (`:root` custom properties, `@media`,
// `@keyframes`, tag/class/id/compound selectors + `:hover/:active/:focus/
// :focus-visible/:disabled/:checked`) and inline `style="..."` declarations
// directly into `CssStyle` / compact sparse `CssStyleSheet`.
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

fn indexOfIgnoreCase(haystack: []const u8, needle: []const u8) ?usize {
    if (needle.len == 0 or needle.len > haystack.len) return null;
    var i: usize = 0;
    while (i + needle.len <= haystack.len) : (i += 1) {
        if (eqIgnoreCase(haystack[i .. i + needle.len], needle)) return i;
    }
    return null;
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
            if (i + 1 < s.len) i += 1 else return s.len;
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

/// True iff `s` begins with `prefix` (ending in `(`) and its matching `)` is the final byte of `s`.
fn isWholeFnCall(s: []const u8, prefix: []const u8) bool {
    if (s.len <= prefix.len or s[s.len - 1] != ')') return false;
    if (!startsWithIgnoreCase(s, prefix)) return false;
    return findMatchingClose(s, prefix.len - 1, '(', ')') == s.len - 1;
}

/// Split string at top-level delimiter (ignoring delimiters inside `(...)`, `[...]`, or quotes).
pub fn nextTopLevelSplit(s: []const u8, start: usize, delim: u8) usize {
    var p = start;
    var paren: usize = 0;
    var bracket: usize = 0;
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
        if (c == '/' and p + 1 < s.len and s[p + 1] == '*') {
            p += 2;
            while (p + 1 < s.len and !(s[p] == '*' and s[p + 1] == '/')) p += 1;
            if (p + 1 < s.len) p += 1 else return s.len;
            continue;
        }
        if (c == '(') {
            paren += 1;
        } else if (c == ')') {
            if (paren > 0) paren -= 1;
        } else if (c == '[') {
            bracket += 1;
        } else if (c == ']') {
            if (bracket > 0) bracket -= 1;
        } else if (paren == 0 and bracket == 0 and c == delim) {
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
    const v = std.fmt.parseFloat(f32, s) catch return null;
    return if (math.isFinite(v)) v else null;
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
    if (!math.isFinite(v)) return null;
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

/// Strictly parses CSS time values (`s` or `ms`). Does NOT consume unitless numbers
/// (like `animation-iteration-count: 3`) as seconds!
fn parseTimeSec(s_in: []const u8) ?f32 {
    var unit: []const u8 = "";
    const v = parseFloatPrefix(s_in, &unit) orelse return null;
    if (eqIgnoreCase(unit, "ms")) return v * 0.001;
    if (eqIgnoreCase(unit, "s")) return v;
    return null;
}

fn stripImportant(s_in: []const u8) []const u8 {
    const s = trimWs(s_in);
    if (s.len >= 10 and eqIgnoreCase(s[s.len - 9 ..], "important")) {
        const before = trimWs(s[0 .. s.len - 9]);
        if (before.len > 0 and before[before.len - 1] == '!') {
            return trimWs(before[0 .. before.len - 1]);
        }
    }
    return s;
}

fn resolveVarName(token: []const u8) ?[]const u8 {
    const s = trimWs(token);
    if (!isWholeFnCall(s, "var(")) return null;
    const inner = trimWs(s[4 .. s.len - 1]);
    const comma = nextTopLevelSplit(inner, 0, ',');
    return trimWs(inner[0..comma]);
}

fn resolveColor(s_in: []const u8, sheet: ?*const T.CssStyleSheet) ?T.CssColor {
    const s = trimWs(s_in);
    if (s.len == 0) return null;
    if (resolveVarName(s)) |vname| {
        if (sheet) |sh| {
            const h = T.hashStr(vname);
            const vc: usize = @min(sh.var_count, T.MAX_CUSTOM_PROPS);
            for (0..vc) |i| {
                if (sh.vars[i].name_hash == h and sh.vars[i].kind == 1) return sh.vars[i].color_val;
            }
        }
        const inner = s[4 .. s.len - 1];
        const ci = nextTopLevelSplit(inner, 0, ',');
        if (ci < inner.len) {
            return resolveColor(inner[ci + 1 ..], sheet);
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
            const vc: usize = @min(sh.var_count, T.MAX_CUSTOM_PROPS);
            for (0..vc) |i| {
                if (sh.vars[i].name_hash == h) {
                    if (sh.vars[i].kind == 2) return sh.vars[i].length_val;
                    if (sh.vars[i].kind == 3) return .{ .unit = @intFromEnum(T.Unit.px), .value = sh.vars[i].scalar_val };
                }
            }
        }
        const inner = s[4 .. s.len - 1];
        const ci = nextTopLevelSplit(inner, 0, ',');
        if (ci < inner.len) {
            return parseLength(inner[ci + 1 ..], sheet);
        }
        return null;
    }

    if (eqIgnoreCase(s, "auto")) return .{ .unit = @intFromEnum(T.Unit.auto) };
    if (eqIgnoreCase(s, "none")) return .{ .unit = @intFromEnum(T.Unit.none) };
    if (eqIgnoreCase(s, "min-content")) return .{ .unit = @intFromEnum(T.Unit.min_content) };
    if (eqIgnoreCase(s, "max-content")) return .{ .unit = @intFromEnum(T.Unit.max_content) };

    if (isWholeFnCall(s, "fit-content(")) {
        const inner = parseLength(s[12 .. s.len - 1], sheet) orelse return null;
        return .{ .unit = @intFromEnum(T.Unit.fit_content), .value = inner.value };
    }
    if (isWholeFnCall(s, "calc(")) {
        const inner = trimWs(s[5 .. s.len - 1]);
        var px_acc: f32 = 0.0;
        var pct_acc: f32 = 0.0;
        var toks: [12][]const u8 = undefined;
        const n = splitSpaceTokens(inner, &toks);
        var sign: f32 = 1.0;
        var any_term = false;
        var i: usize = 0;
        while (i < n) : (i += 1) {
            if (std.mem.eql(u8, toks[i], "+")) {
                sign = 1.0;
            } else if (std.mem.eql(u8, toks[i], "-")) {
                sign = -1.0;
            } else if (std.mem.eql(u8, toks[i], "*") and i + 1 < n and any_term) {
                if (parseFloat(toks[i + 1])) |mul| {
                    px_acc *= mul;
                    pct_acc *= mul;
                }
                i += 1;
            } else if (std.mem.eql(u8, toks[i], "/") and i + 1 < n and any_term) {
                if (parseFloat(toks[i + 1])) |div| {
                    if (@abs(div) > 1e-6) {
                        px_acc /= div;
                        pct_acc /= div;
                    }
                }
                i += 1;
            } else if (parseLength(toks[i], sheet)) |l| {
                var t_is_scalar = (parseFloat(toks[i]) != null);
                var t_px: f32 = 0.0;
                var t_pct: f32 = 0.0;
                if (l.unit == @intFromEnum(T.Unit.percent)) {
                    t_pct = l.value;
                } else if (l.unit == @intFromEnum(T.Unit.calc_px_pct)) {
                    t_px = l.value;
                    t_pct = l.secondary;
                } else {
                    t_px = l.value;
                }
                // Check immediate `*` or `/` binding to this term (supports both `length * scalar` and `scalar * length`)
                while (i + 2 < n and (std.mem.eql(u8, toks[i + 1], "*") or std.mem.eql(u8, toks[i + 1], "/"))) {
                    const is_mul = std.mem.eql(u8, toks[i + 1], "*");
                    if (parseFloat(toks[i + 2])) |rhs| {
                        if (is_mul) {
                            t_px *= rhs;
                            t_pct *= rhs;
                        } else if (@abs(rhs) > 1e-6) {
                            t_px /= rhs;
                            t_pct /= rhs;
                        }
                        i += 2;
                    } else if (is_mul and t_is_scalar) {
                        const rl = parseLength(toks[i + 2], sheet) orelse break;
                        const s_val = t_px;
                        if (rl.unit == @intFromEnum(T.Unit.percent)) {
                            t_px = 0.0;
                            t_pct = s_val * rl.value;
                        } else if (rl.unit == @intFromEnum(T.Unit.calc_px_pct)) {
                            t_px = s_val * rl.value;
                            t_pct = s_val * rl.secondary;
                        } else {
                            t_px = s_val * rl.value;
                            t_pct = 0.0;
                        }
                        t_is_scalar = false;
                        i += 2;
                    } else {
                        break;
                    }
                }
                px_acc += sign * t_px;
                pct_acc += sign * t_pct;
                sign = 1.0;
                any_term = true;
            }
        }
        if (!any_term) return null;
        return .{ .unit = @intFromEnum(T.Unit.calc_px_pct), .value = px_acc, .secondary = pct_acc };
    }
    if (isWholeFnCall(s, "clamp(")) {
        const inner = s[6 .. s.len - 1];
        const c1 = nextTopLevelSplit(inner, 0, ',');
        if (c1 >= inner.len) return null;
        const c2 = nextTopLevelSplit(inner, c1 + 1, ',');
        if (c2 >= inner.len) return null;
        const l0 = parseLength(inner[0..c1], sheet) orelse return null;
        const l1 = parseLength(inner[c1 + 1 .. c2], sheet) orelse return null;
        const l2 = parseLength(inner[c2 + 1 ..], sheet) orelse return null;
        if (l0.unit == @intFromEnum(T.Unit.px) and l1.unit == @intFromEnum(T.Unit.px) and l2.unit == @intFromEnum(T.Unit.px)) {
            return .{ .unit = @intFromEnum(T.Unit.px), .value = @max(l0.value, @min(l1.value, l2.value)) };
        }
        const u: u32 = if (l1.unit == @intFromEnum(T.Unit.vw))
            @intFromEnum(T.Unit.clamp_px_vw)
        else
            @intFromEnum(T.Unit.clamp_px_pct);
        return .{ .unit = u, .value = l0.value, .secondary = l1.value, .tertiary = l2.value };
    }
    if (isWholeFnCall(s, "min(") or isWholeFnCall(s, "max(")) {
        const is_min = startsWithIgnoreCase(s, "min(");
        const inner = s[4 .. s.len - 1];
        const c1 = nextTopLevelSplit(inner, 0, ',');
        if (c1 >= inner.len) return null;
        const l0 = parseLength(inner[0..c1], sheet) orelse return null;
        const l1 = parseLength(inner[c1 + 1 ..], sheet) orelse return null;
        if (l0.unit == l1.unit and (l0.unit == @intFromEnum(T.Unit.px) or l0.unit == @intFromEnum(T.Unit.percent) or
            l0.unit == @intFromEnum(T.Unit.vw) or l0.unit == @intFromEnum(T.Unit.vh) or
            l0.unit == @intFromEnum(T.Unit.em) or l0.unit == @intFromEnum(T.Unit.rem)))
        {
            return .{ .unit = l0.unit, .value = if (is_min) @min(l0.value, l1.value) else @max(l0.value, l1.value) };
        }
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
    if (isWholeFnCall(tok, "minmax(")) {
        const inner = tok[7 .. tok.len - 1];
        const comma = nextTopLevelSplit(inner, 0, ',');
        if (comma >= inner.len) return null;
        const mn = parseLength(inner[0..comma], sheet) orelse return null;
        const mx = parseLength(inner[comma + 1 ..], sheet) orelse return null;
        return .{ .kind = @intFromEnum(T.TrackKind.minmax), .min_len = mn, .max_len = mx };
    }
    if (isWholeFnCall(tok, "fit-content(")) {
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
    if (n == 1 and isWholeFnCall(toks[0], "repeat(")) {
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
        if (isWholeFnCall(tk, "repeat(")) {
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

fn parseOriginLength(tok: []const u8, is_y: bool, sheet: ?*const T.CssStyleSheet) ?T.CssLength {
    if (eqIgnoreCase(tok, "center")) return .{ .unit = @intFromEnum(T.Unit.percent), .value = 50.0 };
    if (!is_y and eqIgnoreCase(tok, "left")) return .{ .unit = @intFromEnum(T.Unit.percent), .value = 0.0 };
    if (!is_y and eqIgnoreCase(tok, "right")) return .{ .unit = @intFromEnum(T.Unit.percent), .value = 100.0 };
    if (is_y and eqIgnoreCase(tok, "top")) return .{ .unit = @intFromEnum(T.Unit.percent), .value = 0.0 };
    if (is_y and eqIgnoreCase(tok, "bottom")) return .{ .unit = @intFromEnum(T.Unit.percent), .value = 100.0 };
    return parseLength(tok, sheet);
}

fn parseGradient(val_in: []const u8, sheet: ?*const T.CssStyleSheet) ?T.CssGradient {
    const val = trimWs(val_in);
    var g = T.CssGradient{};
    var inner: []const u8 = "";

    if (isWholeFnCall(val, "repeating-linear-gradient(")) {
        g.type = @intFromEnum(T.GradientType.linear);
        g.repeating = true;
        inner = val[26 .. val.len - 1];
    } else if (isWholeFnCall(val, "linear-gradient(")) {
        g.type = @intFromEnum(T.GradientType.linear);
        inner = val[16 .. val.len - 1];
    } else if (isWholeFnCall(val, "repeating-radial-gradient(")) {
        g.type = @intFromEnum(T.GradientType.radial);
        g.repeating = true;
        inner = val[26 .. val.len - 1];
    } else if (isWholeFnCall(val, "radial-gradient(")) {
        g.type = @intFromEnum(T.GradientType.radial);
        inner = val[16 .. val.len - 1];
    } else if (isWholeFnCall(val, "repeating-conic-gradient(")) {
        g.type = @intFromEnum(T.GradientType.conic);
        g.repeating = true;
        inner = val[25 .. val.len - 1];
    } else if (isWholeFnCall(val, "conic-gradient(")) {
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
            if (indexOfIgnoreCase(part, "in ")) |in_idx| {
                const space_part = trimWs(part[in_idx + 3 ..]);
                if (indexOfIgnoreCase(space_part, "srgb") != null) {
                    g.interp_space = @intFromEnum(T.ColorSpace.srgb);
                } else if (indexOfIgnoreCase(space_part, "oklch") != null) {
                    g.interp_space = @intFromEnum(T.ColorSpace.oklch);
                } else {
                    g.interp_space = @intFromEnum(T.ColorSpace.oklab);
                }
                is_header = true;
            }
            if (g.type == @intFromEnum(T.GradientType.linear)) {
                const dir_slice = if (indexOfIgnoreCase(part, " in ")) |ii| trimWs(part[0..ii]) else part;
                if (parseAngleDeg(dir_slice)) |deg| {
                    g.angle_deg = deg;
                    is_header = true;
                } else if (startsWithIgnoreCase(dir_slice, "to ")) {
                    const dir = trimWs(dir_slice[3..]);
                    if (eqIgnoreCase(dir, "top")) g.angle_deg = 0.0 else if (eqIgnoreCase(dir, "right")) g.angle_deg = 90.0 else if (eqIgnoreCase(dir, "bottom")) g.angle_deg = 180.0 else if (eqIgnoreCase(dir, "left")) g.angle_deg = 270.0 else if (eqIgnoreCase(dir, "bottom right") or eqIgnoreCase(dir, "right bottom")) g.angle_deg = 135.0 else if (eqIgnoreCase(dir, "bottom left") or eqIgnoreCase(dir, "left bottom")) g.angle_deg = 225.0 else if (eqIgnoreCase(dir, "top right") or eqIgnoreCase(dir, "right top")) g.angle_deg = 45.0 else if (eqIgnoreCase(dir, "top left") or eqIgnoreCase(dir, "left top")) g.angle_deg = 315.0;
                    is_header = true;
                }
            }
            if (g.type == @intFromEnum(T.GradientType.radial) and
                (startsWithIgnoreCase(part, "circle") or startsWithIgnoreCase(part, "ellipse") or startsWithIgnoreCase(part, "at ")))
            {
                if (indexOfIgnoreCase(part, "at ")) |at_idx| {
                    var atoks: [2][]const u8 = undefined;
                    const an = splitSpaceTokens(part[at_idx + 3 ..], &atoks);
                    if (an >= 1) if (parseOriginLength(atoks[0], false, sheet)) |lx| {
                        g.center_x = if (lx.unit == @intFromEnum(T.Unit.percent)) lx.value * 0.01 else 0.5;
                    };
                    if (an >= 2) if (parseOriginLength(atoks[1], true, sheet)) |ly| {
                        g.center_y = if (ly.unit == @intFromEnum(T.Unit.percent)) ly.value * 0.01 else 0.5;
                    };
                }
                is_header = true;
            }
            if (g.type == @intFromEnum(T.GradientType.conic) and
                (startsWithIgnoreCase(part, "from ") or startsWithIgnoreCase(part, "at ")))
            {
                if (startsWithIgnoreCase(part, "from ")) {
                    var ftoks: [6][]const u8 = undefined;
                    const fn_cnt = splitSpaceTokens(part[5..], &ftoks);
                    if (fn_cnt >= 1) if (parseAngleDeg(ftoks[0])) |deg| {
                        g.angle_deg = deg;
                    };
                }
                if (indexOfIgnoreCase(part, "at ")) |at_idx| {
                    var atoks: [2][]const u8 = undefined;
                    const an = splitSpaceTokens(part[at_idx + 3 ..], &atoks);
                    if (an >= 1) if (parseOriginLength(atoks[0], false, sheet)) |lx| {
                        g.center_x = if (lx.unit == @intFromEnum(T.Unit.percent)) lx.value * 0.01 else 0.5;
                    };
                    if (an >= 2) if (parseOriginLength(atoks[1], true, sheet)) |ly| {
                        g.center_y = if (ly.unit == @intFromEnum(T.Unit.percent)) ly.value * 0.01 else 0.5;
                    };
                }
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
    if (isWholeFnCall(tok, "spring(")) {
        const inner = tok[7 .. tok.len - 1];
        const c = nextTopLevelSplit(inner, 0, ',');
        const omega = parseFloat(inner[0..c]) orelse 26.0;
        const zeta = if (c < inner.len) (parseFloat(inner[c + 1 ..]) orelse 0.9) else 0.9;
        return .{ .kind = @intFromEnum(T.TimingKind.spring), .p0 = omega, .p1 = zeta };
    }
    if (isWholeFnCall(tok, "cubic-bezier(")) {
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
    if (isWholeFnCall(tok, "steps(")) {
        const inner = tok[6 .. tok.len - 1];
        const c = nextTopLevelSplit(inner, 0, ',');
        const n = parseFloat(inner[0..c]) orelse 4.0;
        const start_f: f32 = if (c < inner.len and indexOfIgnoreCase(inner[c + 1 ..], "start") != null) 1.0 else 0.0;
        return .{ .kind = @intFromEnum(T.TimingKind.steps), .p0 = n, .p1 = start_f };
    }
    return null;
}

fn parseTransitionProp(tok: []const u8) ?u32 {
    if (eqIgnoreCase(tok, "all")) return 0;
    if (eqIgnoreCase(tok, "opacity")) return 1;
    if (eqIgnoreCase(tok, "background") or eqIgnoreCase(tok, "background-color")) return 2;
    if (eqIgnoreCase(tok, "color")) return 3;
    if (eqIgnoreCase(tok, "border") or eqIgnoreCase(tok, "border-color") or eqIgnoreCase(tok, "border-width")) return 4;
    if (eqIgnoreCase(tok, "border-radius")) return 5;
    if (eqIgnoreCase(tok, "transform")) return 6;
    if (eqIgnoreCase(tok, "box-shadow")) return 7;
    if (eqIgnoreCase(tok, "filter") or eqIgnoreCase(tok, "backdrop-filter")) return 8;
    if (eqIgnoreCase(tok, "width") or eqIgnoreCase(tok, "height") or eqIgnoreCase(tok, "padding") or
        eqIgnoreCase(tok, "margin") or eqIgnoreCase(tok, "gap") or eqIgnoreCase(tok, "font-size")) return 9;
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

fn clampI16(v: f32) i16 {
    const r = @round(v);
    if (r < -1024.0) return -1024;
    if (r > 1024.0) return 1024;
    return @intFromFloat(r);
}

fn clampSpanU16(v: f32) u16 {
    const r = @max(1.0, @min(64.0, @round(v)));
    return @intFromFloat(r);
}

fn parseGridLineSpec(val_in: []const u8, out_start: *i16, out_end: *i16, out_span: *u16) void {
    const val = trimWs(val_in);
    out_start.* = 0;
    out_end.* = 0;
    out_span.* = 0;
    if (val.len == 0 or eqIgnoreCase(val, "auto")) return;
    if (std.mem.indexOfScalar(u8, val, '/')) |slash| {
        const lhs = trimWs(val[0..slash]);
        const rhs = trimWs(val[slash + 1 ..]);
        if (startsWithIgnoreCase(lhs, "span ")) {
            if (parseFloat(lhs[5..])) |sp| out_span.* = clampSpanU16(sp);
        } else if (parseFloat(lhs)) |s| {
            out_start.* = clampI16(s);
        }
        if (startsWithIgnoreCase(rhs, "span ")) {
            if (parseFloat(rhs[5..])) |sp| out_span.* = clampSpanU16(sp);
        } else if (parseFloat(rhs)) |e| {
            out_end.* = clampI16(e);
        }
    } else if (startsWithIgnoreCase(val, "span ")) {
        if (parseFloat(val[5..])) |sp| out_span.* = clampSpanU16(sp);
    } else if (parseFloat(val)) |s| {
        out_start.* = clampI16(s);
    }
}

inline fn markSub(out_sub: ?*u128, sp: T.SubProp) void {
    if (out_sub) |sm| sm.* |= T.subBit(sp);
}

inline fn markSubBits(out_sub: ?*u128, bits: u128) void {
    if (out_sub) |sm| sm.* |= bits;
}

fn applyInheritKeyword(prop: []const u8, s: *T.CssStyle) bool {
    if (eqIgnoreCase(prop, "color")) { s.inherit_mask |= T.propBit(.color); return true; }
    if (eqIgnoreCase(prop, "font-family")) { s.inherit_mask |= T.propBit(.font_family); return true; }
    if (eqIgnoreCase(prop, "font-size")) { s.inherit_mask |= T.propBit(.font_size); return true; }
    if (eqIgnoreCase(prop, "font-weight")) { s.inherit_mask |= T.propBit(.font_weight); return true; }
    if (eqIgnoreCase(prop, "font-style")) { s.inherit_mask |= T.propBit(.font_style); return true; }
    if (eqIgnoreCase(prop, "line-height")) { s.inherit_mask |= T.propBit(.line_height); return true; }
    if (eqIgnoreCase(prop, "letter-spacing")) { s.inherit_mask |= T.propBit(.letter_spacing); return true; }
    if (eqIgnoreCase(prop, "word-spacing")) { s.inherit_mask |= T.propBit(.word_spacing); return true; }
    if (eqIgnoreCase(prop, "text-align")) { s.inherit_mask |= T.propBit(.text_align); return true; }
    if (eqIgnoreCase(prop, "text-transform")) { s.inherit_mask |= T.propBit(.text_transform); return true; }
    if (eqIgnoreCase(prop, "white-space")) { s.inherit_mask |= T.propBit(.white_space); return true; }
    if (eqIgnoreCase(prop, "text-shadow")) { s.inherit_mask |= T.propBit(.text_shadow); return true; }
    if (eqIgnoreCase(prop, "direction")) { s.inherit_mask |= T.propBit(.direction); return true; }
    if (eqIgnoreCase(prop, "visibility")) { s.inherit_mask |= T.propBit(.visibility); return true; }
    if (eqIgnoreCase(prop, "pointer-events")) { s.inherit_mask |= T.propBit(.pointer_events); return true; }
    if (eqIgnoreCase(prop, "cursor")) { s.inherit_mask |= T.propBit(.cursor); return true; }
    return false;
}

fn applyDeclaration(
    prop_in: []const u8,
    val_in: []const u8,
    s: *T.CssStyle,
    sheet: ?*const T.CssStyleSheet,
    kf_map: ?*const KfNameMap,
    out_sub: ?*u128,
) void {
    const prop = trimWs(prop_in);
    const val = stripImportant(val_in);
    if (prop.len == 0 or val.len == 0) return;

    if (eqIgnoreCase(val, "inherit") and applyInheritKeyword(prop, s)) return;

    // Layout & Box Model
    if (eqIgnoreCase(prop, "display")) {
        if (eqIgnoreCase(val, "grid")) s.display = @intFromEnum(T.Display.grid) else if (eqIgnoreCase(val, "block") or eqIgnoreCase(val, "flex")) s.display = @intFromEnum(T.Display.block) else if (eqIgnoreCase(val, "inline-block") or eqIgnoreCase(val, "inline")) s.display = @intFromEnum(T.Display.inline_block) else if (eqIgnoreCase(val, "none")) s.display = @intFromEnum(T.Display.none) else if (eqIgnoreCase(val, "contents")) s.display = @intFromEnum(T.Display.contents) else return;
        s.explicit_mask |= T.propBit(.display);
        markSub(out_sub, .display);
    } else if (eqIgnoreCase(prop, "position")) {
        if (eqIgnoreCase(val, "static")) s.position = @intFromEnum(T.Position.static) else if (eqIgnoreCase(val, "relative")) s.position = @intFromEnum(T.Position.relative) else if (eqIgnoreCase(val, "absolute")) s.position = @intFromEnum(T.Position.absolute) else if (eqIgnoreCase(val, "fixed")) s.position = @intFromEnum(T.Position.fixed) else if (eqIgnoreCase(val, "sticky")) s.position = @intFromEnum(T.Position.sticky) else return;
        s.explicit_mask |= T.propBit(.position);
        markSub(out_sub, .position);
    } else if (eqIgnoreCase(prop, "box-sizing")) {
        s.box_sizing = if (eqIgnoreCase(val, "content-box")) @intFromEnum(T.BoxSizing.content_box) else @intFromEnum(T.BoxSizing.border_box);
        s.explicit_mask |= T.propBit(.box_sizing);
        markSub(out_sub, .box_sizing);
    } else if (eqIgnoreCase(prop, "width")) {
        if (parseLength(val, sheet)) |l| {
            s.width = l;
            s.explicit_mask |= T.propBit(.width);
            markSub(out_sub, .width);
        }
    } else if (eqIgnoreCase(prop, "height")) {
        if (parseLength(val, sheet)) |l| {
            s.height = l;
            s.explicit_mask |= T.propBit(.height);
            markSub(out_sub, .height);
        }
    } else if (eqIgnoreCase(prop, "min-width")) {
        if (parseLength(val, sheet)) |l| {
            s.min_width = l;
            s.explicit_mask |= T.propBit(.min_size);
            markSub(out_sub, .min_width);
        }
    } else if (eqIgnoreCase(prop, "min-height")) {
        if (parseLength(val, sheet)) |l| {
            s.min_height = l;
            s.explicit_mask |= T.propBit(.min_size);
            markSub(out_sub, .min_height);
        }
    } else if (eqIgnoreCase(prop, "max-width")) {
        if (parseLength(val, sheet)) |l| {
            s.max_width = l;
            s.explicit_mask |= T.propBit(.max_size);
            markSub(out_sub, .max_width);
        }
    } else if (eqIgnoreCase(prop, "max-height")) {
        if (parseLength(val, sheet)) |l| {
            s.max_height = l;
            s.explicit_mask |= T.propBit(.max_size);
            markSub(out_sub, .max_height);
        }
    } else if (eqIgnoreCase(prop, "aspect-ratio")) {
        if (eqIgnoreCase(val, "auto")) {
            s.aspect_ratio = 0.0;
        } else if (std.mem.indexOfScalar(u8, val, '/')) |sl| {
            const a = parseFloat(val[0..sl]) orelse 0.0;
            const b = parseFloat(val[sl + 1 ..]) orelse 1.0;
            if (b > 1e-4) s.aspect_ratio = @max(0.0, a / b);
        } else if (parseFloat(val)) |v| {
            s.aspect_ratio = @max(0.0, v);
        } else return;
        s.explicit_mask |= T.propBit(.aspect_ratio);
        markSub(out_sub, .aspect_ratio);
    } else if (eqIgnoreCase(prop, "padding")) {
        if (parseFourLengths(val, sheet)) |ls| {
            s.padding = ls;
            s.explicit_mask |= T.propBit(.padding);
            markSubBits(out_sub, T.subBit(.padding_top) | T.subBit(.padding_right) | T.subBit(.padding_bottom) | T.subBit(.padding_left));
        }
    } else if (eqIgnoreCase(prop, "padding-top")) {
        if (parseLength(val, sheet)) |l| {
            s.padding[0] = l;
            s.explicit_mask |= T.propBit(.padding);
            markSub(out_sub, .padding_top);
        }
    } else if (eqIgnoreCase(prop, "padding-right")) {
        if (parseLength(val, sheet)) |l| {
            s.padding[1] = l;
            s.explicit_mask |= T.propBit(.padding);
            markSub(out_sub, .padding_right);
        }
    } else if (eqIgnoreCase(prop, "padding-bottom")) {
        if (parseLength(val, sheet)) |l| {
            s.padding[2] = l;
            s.explicit_mask |= T.propBit(.padding);
            markSub(out_sub, .padding_bottom);
        }
    } else if (eqIgnoreCase(prop, "padding-left")) {
        if (parseLength(val, sheet)) |l| {
            s.padding[3] = l;
            s.explicit_mask |= T.propBit(.padding);
            markSub(out_sub, .padding_left);
        }
    } else if (eqIgnoreCase(prop, "margin")) {
        if (parseFourLengths(val, sheet)) |ls| {
            s.margin = ls;
            s.explicit_mask |= T.propBit(.margin);
            markSubBits(out_sub, T.subBit(.margin_top) | T.subBit(.margin_right) | T.subBit(.margin_bottom) | T.subBit(.margin_left));
        }
    } else if (eqIgnoreCase(prop, "margin-top")) {
        if (parseLength(val, sheet)) |l| {
            s.margin[0] = l;
            s.explicit_mask |= T.propBit(.margin);
            markSub(out_sub, .margin_top);
        }
    } else if (eqIgnoreCase(prop, "margin-right")) {
        if (parseLength(val, sheet)) |l| {
            s.margin[1] = l;
            s.explicit_mask |= T.propBit(.margin);
            markSub(out_sub, .margin_right);
        }
    } else if (eqIgnoreCase(prop, "margin-bottom")) {
        if (parseLength(val, sheet)) |l| {
            s.margin[2] = l;
            s.explicit_mask |= T.propBit(.margin);
            markSub(out_sub, .margin_bottom);
        }
    } else if (eqIgnoreCase(prop, "margin-left")) {
        if (parseLength(val, sheet)) |l| {
            s.margin[3] = l;
            s.explicit_mask |= T.propBit(.margin);
            markSub(out_sub, .margin_left);
        }
    } else if (eqIgnoreCase(prop, "inset")) {
        if (parseFourLengths(val, sheet)) |ls| {
            s.inset = ls;
            s.explicit_mask |= T.propBit(.inset);
            markSubBits(out_sub, T.subBit(.inset_top) | T.subBit(.inset_right) | T.subBit(.inset_bottom) | T.subBit(.inset_left));
        }
    } else if (eqIgnoreCase(prop, "top")) {
        if (parseLength(val, sheet)) |l| {
            s.inset[0] = l;
            s.explicit_mask |= T.propBit(.inset);
            markSub(out_sub, .inset_top);
        }
    } else if (eqIgnoreCase(prop, "right")) {
        if (parseLength(val, sheet)) |l| {
            s.inset[1] = l;
            s.explicit_mask |= T.propBit(.inset);
            markSub(out_sub, .inset_right);
        }
    } else if (eqIgnoreCase(prop, "bottom")) {
        if (parseLength(val, sheet)) |l| {
            s.inset[2] = l;
            s.explicit_mask |= T.propBit(.inset);
            markSub(out_sub, .inset_bottom);
        }
    } else if (eqIgnoreCase(prop, "left")) {
        if (parseLength(val, sheet)) |l| {
            s.inset[3] = l;
            s.explicit_mask |= T.propBit(.inset);
            markSub(out_sub, .inset_left);
        }
    } else if (eqIgnoreCase(prop, "z-index")) {
        if (eqIgnoreCase(val, "auto")) {
            s.z_index = 0;
            s.has_z_index = false;
            s.explicit_mask |= T.propBit(.z_index);
            markSub(out_sub, .z_index);
        } else if (parseFloat(val)) |z| {
            s.z_index = @intFromFloat(@max(-1e7, @min(1e7, @round(z))));
            s.has_z_index = true;
            s.explicit_mask |= T.propBit(.z_index);
            markSub(out_sub, .z_index);
        }
    } else if (eqIgnoreCase(prop, "order")) {
        if (parseFloat(val)) |o| {
            s.order = @intFromFloat(@max(-1e6, @min(1e6, @round(o))));
            s.explicit_mask |= T.propBit(.order);
            markSub(out_sub, .order);
        }
    } else if (eqIgnoreCase(prop, "overflow")) {
        var toks: [2][]const u8 = undefined;
        const n = splitSpaceTokens(val, &toks);
        if (n >= 1) if (parseOverflow(toks[0])) |ov| {
            s.overflow_x = ov;
            s.overflow_y = ov;
            s.explicit_mask |= T.propBit(.overflow);
            markSubBits(out_sub, T.subBit(.overflow_x) | T.subBit(.overflow_y));
        };
        if (n >= 2) if (parseOverflow(toks[1])) |ov| {
            s.overflow_y = ov;
            markSub(out_sub, .overflow_y);
        };
    } else if (eqIgnoreCase(prop, "overflow-x")) {
        if (parseOverflow(val)) |ov| {
            s.overflow_x = ov;
            s.explicit_mask |= T.propBit(.overflow);
            markSub(out_sub, .overflow_x);
        }
    } else if (eqIgnoreCase(prop, "overflow-y")) {
        if (parseOverflow(val)) |ov| {
            s.overflow_y = ov;
            s.explicit_mask |= T.propBit(.overflow);
            markSub(out_sub, .overflow_y);
        }
    } else if (eqIgnoreCase(prop, "visibility")) {
        if (eqIgnoreCase(val, "hidden")) s.visibility = @intFromEnum(T.Visibility.hidden) else if (eqIgnoreCase(val, "collapse")) s.visibility = @intFromEnum(T.Visibility.collapse) else s.visibility = @intFromEnum(T.Visibility.visible);
        s.explicit_mask |= T.propBit(.visibility);
        markSub(out_sub, .visibility);
    } else if (eqIgnoreCase(prop, "pointer-events")) {
        s.pointer_events = if (eqIgnoreCase(val, "none")) @intFromEnum(T.PointerEvents.none) else @intFromEnum(T.PointerEvents.auto);
        s.explicit_mask |= T.propBit(.pointer_events);
        markSub(out_sub, .pointer_events);
    } else if (eqIgnoreCase(prop, "cursor")) {
        if (eqIgnoreCase(val, "pointer")) s.cursor = @intFromEnum(T.Cursor.pointer) else if (eqIgnoreCase(val, "default")) s.cursor = @intFromEnum(T.Cursor.default) else if (eqIgnoreCase(val, "text")) s.cursor = @intFromEnum(T.Cursor.text) else if (eqIgnoreCase(val, "grab")) s.cursor = @intFromEnum(T.Cursor.grab) else if (eqIgnoreCase(val, "grabbing")) s.cursor = @intFromEnum(T.Cursor.grabbing) else if (eqIgnoreCase(val, "ew-resize")) s.cursor = @intFromEnum(T.Cursor.ew_resize) else if (eqIgnoreCase(val, "ns-resize")) s.cursor = @intFromEnum(T.Cursor.ns_resize) else if (eqIgnoreCase(val, "not-allowed")) s.cursor = @intFromEnum(T.Cursor.not_allowed) else if (eqIgnoreCase(val, "crosshair")) s.cursor = @intFromEnum(T.Cursor.crosshair) else s.cursor = @intFromEnum(T.Cursor.auto);
        s.explicit_mask |= T.propBit(.cursor);
        markSub(out_sub, .cursor);
    } else if (eqIgnoreCase(prop, "isolation")) {
        s.isolation = if (eqIgnoreCase(val, "isolate")) @intFromEnum(T.Isolation.isolate) else @intFromEnum(T.Isolation.auto);
        s.explicit_mask |= T.propBit(.isolation);
        markSub(out_sub, .isolation);
    }
    // CSS Grid
    else if (eqIgnoreCase(prop, "grid-template-columns")) {
        s.grid_cols = parseGridTemplate(val, sheet);
        s.explicit_mask |= T.propBit(.grid_template_cols);
        markSub(out_sub, .grid_template_cols);
    } else if (eqIgnoreCase(prop, "grid-template-rows")) {
        s.grid_rows = parseGridTemplate(val, sheet);
        s.explicit_mask |= T.propBit(.grid_template_rows);
        markSub(out_sub, .grid_template_rows);
    } else if (eqIgnoreCase(prop, "grid-auto-columns")) {
        if (parseTrackSize(val, sheet)) |tr| {
            s.grid_auto_cols = tr;
            s.explicit_mask |= T.propBit(.grid_auto_tracks);
            markSub(out_sub, .grid_auto_cols);
        }
    } else if (eqIgnoreCase(prop, "grid-auto-rows")) {
        if (parseTrackSize(val, sheet)) |tr| {
            s.grid_auto_rows = tr;
            s.explicit_mask |= T.propBit(.grid_auto_tracks);
            markSub(out_sub, .grid_auto_rows);
        }
    } else if (eqIgnoreCase(prop, "grid-auto-flow")) {
        const has_col = indexOfIgnoreCase(val, "column") != null;
        const has_dense = indexOfIgnoreCase(val, "dense") != null;
        s.grid_auto_flow = if (has_col and has_dense)
            @intFromEnum(T.AutoFlow.column_dense)
        else if (has_col)
            @intFromEnum(T.AutoFlow.column)
        else if (has_dense)
            @intFromEnum(T.AutoFlow.row_dense)
        else
            @intFromEnum(T.AutoFlow.row);
        s.explicit_mask |= T.propBit(.grid_auto_flow);
        markSub(out_sub, .grid_auto_flow);
    } else if (eqIgnoreCase(prop, "gap") or eqIgnoreCase(prop, "grid-gap")) {
        var toks: [2][]const u8 = undefined;
        const n = splitSpaceTokens(val, &toks);
        if (n >= 1) if (parseLength(toks[0], sheet)) |rg| {
            s.row_gap = rg;
            s.col_gap = rg;
            s.explicit_mask |= T.propBit(.gap);
            markSubBits(out_sub, T.subBit(.row_gap) | T.subBit(.col_gap));
        };
        if (n >= 2) if (parseLength(toks[1], sheet)) |cg| {
            s.col_gap = cg;
            markSub(out_sub, .col_gap);
        };
    } else if (eqIgnoreCase(prop, "row-gap")) {
        if (parseLength(val, sheet)) |l| {
            s.row_gap = l;
            s.explicit_mask |= T.propBit(.gap);
            markSub(out_sub, .row_gap);
        }
    } else if (eqIgnoreCase(prop, "column-gap")) {
        if (parseLength(val, sheet)) |l| {
            s.col_gap = l;
            s.explicit_mask |= T.propBit(.gap);
            markSub(out_sub, .col_gap);
        }
    } else if (eqIgnoreCase(prop, "grid-column")) {
        parseGridLineSpec(val, &s.grid_place.col_start, &s.grid_place.col_end, &s.grid_place.col_span);
        s.explicit_mask |= T.propBit(.grid_placement);
        markSub(out_sub, .grid_col_place);
    } else if (eqIgnoreCase(prop, "grid-row")) {
        parseGridLineSpec(val, &s.grid_place.row_start, &s.grid_place.row_end, &s.grid_place.row_span);
        s.explicit_mask |= T.propBit(.grid_placement);
        markSub(out_sub, .grid_row_place);
    } else if (eqIgnoreCase(prop, "grid-area")) {
        s.grid_place.area_hash = T.hashStr(val);
        s.explicit_mask |= T.propBit(.grid_placement);
        markSub(out_sub, .grid_area);
    } else if (eqIgnoreCase(prop, "justify-items")) {
        if (parseAlign(val)) |a| {
            s.justify_items = a;
            s.explicit_mask |= T.propBit(.align_container);
            markSub(out_sub, .justify_items);
        }
    } else if (eqIgnoreCase(prop, "align-items")) {
        if (parseAlign(val)) |a| {
            s.align_items = a;
            s.explicit_mask |= T.propBit(.align_container);
            markSub(out_sub, .align_items);
        }
    } else if (eqIgnoreCase(prop, "place-items")) {
        var toks: [2][]const u8 = undefined;
        const n = splitSpaceTokens(val, &toks);
        if (n >= 1) if (parseAlign(toks[0])) |a| {
            s.align_items = a;
            s.justify_items = a;
            s.explicit_mask |= T.propBit(.align_container);
            markSubBits(out_sub, T.subBit(.align_items) | T.subBit(.justify_items));
        };
        if (n >= 2) if (parseAlign(toks[1])) |a| {
            s.justify_items = a;
            markSub(out_sub, .justify_items);
        };
    } else if (eqIgnoreCase(prop, "justify-content")) {
        if (parseAlign(val)) |a| {
            s.justify_content = a;
            s.explicit_mask |= T.propBit(.align_container);
            markSub(out_sub, .justify_content);
        }
    } else if (eqIgnoreCase(prop, "align-content")) {
        if (parseAlign(val)) |a| {
            s.align_content = a;
            s.explicit_mask |= T.propBit(.align_container);
            markSub(out_sub, .align_content);
        }
    } else if (eqIgnoreCase(prop, "place-content")) {
        var toks: [2][]const u8 = undefined;
        const n = splitSpaceTokens(val, &toks);
        if (n >= 1) if (parseAlign(toks[0])) |a| {
            s.align_content = a;
            s.justify_content = a;
            s.explicit_mask |= T.propBit(.align_container);
            markSubBits(out_sub, T.subBit(.align_content) | T.subBit(.justify_content));
        };
        if (n >= 2) if (parseAlign(toks[1])) |a| {
            s.justify_content = a;
            markSub(out_sub, .justify_content);
        };
    } else if (eqIgnoreCase(prop, "justify-self")) {
        if (parseAlign(val)) |a| {
            s.justify_self = a;
            s.explicit_mask |= T.propBit(.align_self);
            markSub(out_sub, .justify_self);
        }
    } else if (eqIgnoreCase(prop, "align-self")) {
        if (parseAlign(val)) |a| {
            s.align_self = a;
            s.explicit_mask |= T.propBit(.align_self);
            markSub(out_sub, .align_self);
        }
    } else if (eqIgnoreCase(prop, "place-self")) {
        var toks: [2][]const u8 = undefined;
        const n = splitSpaceTokens(val, &toks);
        if (n >= 1) if (parseAlign(toks[0])) |a| {
            s.align_self = a;
            s.justify_self = a;
            s.explicit_mask |= T.propBit(.align_self);
            markSubBits(out_sub, T.subBit(.align_self) | T.subBit(.justify_self));
        };
        if (n >= 2) if (parseAlign(toks[1])) |a| {
            s.justify_self = a;
            markSub(out_sub, .justify_self);
        };
    }
    // Backgrounds, Borders, Corners, Shadows & Effects
    else if (eqIgnoreCase(prop, "background-color")) {
        if (resolveColor(val, sheet)) |col| {
            s.bg_color = col;
            s.explicit_mask |= T.propBit(.bg_color);
            markSub(out_sub, .bg_color);
        }
    } else if (eqIgnoreCase(prop, "background") or eqIgnoreCase(prop, "background-image")) {
        if (eqIgnoreCase(val, "none")) {
            s.bg_gradient.type = @intFromEnum(T.GradientType.none);
            s.bg_gradient.stop_count = 0;
            s.explicit_mask |= T.propBit(.bg_gradient);
            markSub(out_sub, .bg_gradient);
            if (eqIgnoreCase(prop, "background")) {
                s.bg_color = T.colorTransparent();
                s.explicit_mask |= T.propBit(.bg_color);
                markSub(out_sub, .bg_color);
            }
        } else if (parseGradient(val, sheet)) |grad| {
            s.bg_gradient = grad;
            s.explicit_mask |= T.propBit(.bg_gradient);
            markSub(out_sub, .bg_gradient);
        } else if (resolveColor(val, sheet)) |col| {
            s.bg_color = col;
            s.bg_gradient.type = @intFromEnum(T.GradientType.none);
            s.bg_gradient.stop_count = 0;
            s.explicit_mask |= T.propBit(.bg_color) | T.propBit(.bg_gradient);
            markSubBits(out_sub, T.subBit(.bg_color) | T.subBit(.bg_gradient));
        }
    } else if (eqIgnoreCase(prop, "background-size")) {
        if (eqIgnoreCase(val, "cover")) s.bg_image.size_mode = 1 else if (eqIgnoreCase(val, "contain")) s.bg_image.size_mode = 2 else s.bg_image.size_mode = 0;
        s.explicit_mask |= T.propBit(.bg_image);
        markSub(out_sub, .bg_image);
    } else if (eqIgnoreCase(prop, "object-fit")) {
        if (eqIgnoreCase(val, "contain")) s.object_fit = @intFromEnum(T.ObjectFit.contain) else if (eqIgnoreCase(val, "cover")) s.object_fit = @intFromEnum(T.ObjectFit.cover) else if (eqIgnoreCase(val, "none")) s.object_fit = @intFromEnum(T.ObjectFit.none) else if (eqIgnoreCase(val, "scale-down")) s.object_fit = @intFromEnum(T.ObjectFit.scale_down) else s.object_fit = @intFromEnum(T.ObjectFit.fill);
        s.explicit_mask |= T.propBit(.object_fit);
        markSub(out_sub, .object_fit);
    } else if (eqIgnoreCase(prop, "image-rendering")) {
        s.image_rendering = if (eqIgnoreCase(val, "pixelated")) 1 else if (eqIgnoreCase(val, "crisp-edges")) 2 else 0;
        s.explicit_mask |= T.propBit(.image_rendering);
        markSub(out_sub, .image_rendering);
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
        markSubBits(out_sub,
            T.subBit(.border_w0) | T.subBit(.border_w1) | T.subBit(.border_w2) | T.subBit(.border_w3) |
            T.subBit(.border_s0) | T.subBit(.border_s1) | T.subBit(.border_s2) | T.subBit(.border_s3) |
            T.subBit(.border_c0) | T.subBit(.border_c1) | T.subBit(.border_c2) | T.subBit(.border_c3),
        );
    } else if (eqIgnoreCase(prop, "border-top") or eqIgnoreCase(prop, "border-right") or eqIgnoreCase(prop, "border-bottom") or eqIgnoreCase(prop, "border-left")) {
        const side: usize = if (eqIgnoreCase(prop, "border-top")) 0 else if (eqIgnoreCase(prop, "border-right")) 1 else if (eqIgnoreCase(prop, "border-bottom")) 2 else 3;
        parseBorderShorthand(val, sheet, &s.border_width[side], &s.border_style[side], &s.border_color[side]);
        s.explicit_mask |= T.propBit(.border_width) | T.propBit(.border_style) | T.propBit(.border_color);
        const w_ops = [4]T.SubProp{ .border_w0, .border_w1, .border_w2, .border_w3 };
        const s_ops = [4]T.SubProp{ .border_s0, .border_s1, .border_s2, .border_s3 };
        const c_ops = [4]T.SubProp{ .border_c0, .border_c1, .border_c2, .border_c3 };
        markSub(out_sub, w_ops[side]);
        markSub(out_sub, s_ops[side]);
        markSub(out_sub, c_ops[side]);
    } else if (eqIgnoreCase(prop, "border-width")) {
        if (parseFourLengths(val, sheet)) |ls| {
            for (0..4) |i| s.border_width[i] = @max(0.0, ls[i].value);
            s.explicit_mask |= T.propBit(.border_width);
            markSubBits(out_sub, T.subBit(.border_w0) | T.subBit(.border_w1) | T.subBit(.border_w2) | T.subBit(.border_w3));
        }
    } else if (eqIgnoreCase(prop, "border-top-width") or eqIgnoreCase(prop, "border-right-width") or eqIgnoreCase(prop, "border-bottom-width") or eqIgnoreCase(prop, "border-left-width")) {
        if (parseLength(val, sheet)) |l| {
            const side: usize = if (eqIgnoreCase(prop, "border-top-width")) 0 else if (eqIgnoreCase(prop, "border-right-width")) 1 else if (eqIgnoreCase(prop, "border-bottom-width")) 2 else 3;
            s.border_width[side] = @max(0.0, l.value);
            s.explicit_mask |= T.propBit(.border_width);
            const w_ops = [4]T.SubProp{ .border_w0, .border_w1, .border_w2, .border_w3 };
            markSub(out_sub, w_ops[side]);
        }
    } else if (eqIgnoreCase(prop, "border-color")) {
        var toks: [4][]const u8 = undefined;
        const n = splitSpaceTokens(val, &toks);
        if (n >= 1) {
            var cols: [4]T.CssColor = undefined;
            var ok = true;
            for (0..n) |i| {
                cols[i] = resolveColor(toks[i], sheet) orelse {
                    ok = false;
                    break;
                };
            }
            if (ok) {
                s.border_color = switch (n) {
                    1 => .{ cols[0], cols[0], cols[0], cols[0] },
                    2 => .{ cols[0], cols[1], cols[0], cols[1] },
                    3 => .{ cols[0], cols[1], cols[2], cols[1] },
                    else => .{ cols[0], cols[1], cols[2], cols[3] },
                };
                s.explicit_mask |= T.propBit(.border_color);
                markSubBits(out_sub, T.subBit(.border_c0) | T.subBit(.border_c1) | T.subBit(.border_c2) | T.subBit(.border_c3));
            }
        }
    } else if (eqIgnoreCase(prop, "border-top-color") or eqIgnoreCase(prop, "border-right-color") or eqIgnoreCase(prop, "border-bottom-color") or eqIgnoreCase(prop, "border-left-color")) {
        if (resolveColor(val, sheet)) |col| {
            const side: usize = if (eqIgnoreCase(prop, "border-top-color")) 0 else if (eqIgnoreCase(prop, "border-right-color")) 1 else if (eqIgnoreCase(prop, "border-bottom-color")) 2 else 3;
            s.border_color[side] = col;
            s.explicit_mask |= T.propBit(.border_color);
            const c_ops = [4]T.SubProp{ .border_c0, .border_c1, .border_c2, .border_c3 };
            markSub(out_sub, c_ops[side]);
        }
    } else if (eqIgnoreCase(prop, "border-style")) {
        var toks: [4][]const u8 = undefined;
        const n = splitSpaceTokens(val, &toks);
        if (n >= 1) {
            var sts: [4]u32 = undefined;
            var ok = true;
            for (0..n) |i| {
                sts[i] = parseBorderStyle(toks[i]) orelse {
                    ok = false;
                    break;
                };
            }
            if (ok) {
                s.border_style = switch (n) {
                    1 => .{ sts[0], sts[0], sts[0], sts[0] },
                    2 => .{ sts[0], sts[1], sts[0], sts[1] },
                    3 => .{ sts[0], sts[1], sts[2], sts[1] },
                    else => .{ sts[0], sts[1], sts[2], sts[3] },
                };
                s.explicit_mask |= T.propBit(.border_style);
                markSubBits(out_sub, T.subBit(.border_s0) | T.subBit(.border_s1) | T.subBit(.border_s2) | T.subBit(.border_s3));
            }
        }
    } else if (eqIgnoreCase(prop, "border-radius")) {
        if (parseFourLengths(val, sheet)) |ls| {
            s.border_radius = ls;
            s.explicit_mask |= T.propBit(.border_radius);
            markSubBits(out_sub, T.subBit(.border_r0) | T.subBit(.border_r1) | T.subBit(.border_r2) | T.subBit(.border_r3));
        }
    } else if (eqIgnoreCase(prop, "border-top-left-radius") or eqIgnoreCase(prop, "border-top-right-radius") or eqIgnoreCase(prop, "border-bottom-right-radius") or eqIgnoreCase(prop, "border-bottom-left-radius")) {
        if (parseLength(val, sheet)) |l| {
            const idx: usize = if (eqIgnoreCase(prop, "border-top-left-radius")) 0 else if (eqIgnoreCase(prop, "border-top-right-radius")) 1 else if (eqIgnoreCase(prop, "border-bottom-right-radius")) 2 else 3;
            s.border_radius[idx] = l;
            s.explicit_mask |= T.propBit(.border_radius);
            const r_ops = [4]T.SubProp{ .border_r0, .border_r1, .border_r2, .border_r3 };
            markSub(out_sub, r_ops[idx]);
        }
    } else if (eqIgnoreCase(prop, "corner-squircle")) {
        if (parseFloat(val)) |n| {
            s.corner_squircle = @max(2.0, @min(6.0, n));
            s.explicit_mask |= T.propBit(.corner_squircle);
            markSub(out_sub, .corner_squircle);
        }
    } else if (eqIgnoreCase(prop, "outline")) {
        parseBorderShorthand(val, sheet, &s.outline.width, &s.outline.style, &s.outline.color);
        s.explicit_mask |= T.propBit(.outline);
        markSub(out_sub, .outline_main);
    } else if (eqIgnoreCase(prop, "outline-offset")) {
        if (parseLength(val, sheet)) |l| {
            s.outline.offset = l.value;
            s.explicit_mask |= T.propBit(.outline);
            markSub(out_sub, .outline_offset);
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
                    sh.blur_radius = @max(0.0, nums[2]);
                    sh.spread_radius = nums[3];
                    s.shadows[s.shadow_count] = sh;
                    s.shadow_count += 1;
                }
            }
        }
        s.explicit_mask |= T.propBit(.box_shadow);
        markSub(out_sub, .box_shadow);
    } else if (eqIgnoreCase(prop, "opacity")) {
        if (parseFloat(val)) |op| {
            s.opacity = T.clamp01(op);
            s.explicit_mask |= T.propBit(.opacity);
            markSub(out_sub, .opacity);
        }
    } else if (eqIgnoreCase(prop, "mix-blend-mode")) {
        if (eqIgnoreCase(val, "multiply")) s.blend_mode = 1 else if (eqIgnoreCase(val, "screen")) s.blend_mode = 2 else if (eqIgnoreCase(val, "overlay")) s.blend_mode = 3 else if (eqIgnoreCase(val, "darken")) s.blend_mode = 4 else if (eqIgnoreCase(val, "lighten")) s.blend_mode = 5 else if (eqIgnoreCase(val, "plus-lighter")) s.blend_mode = 6 else s.blend_mode = 0;
        s.explicit_mask |= T.propBit(.blend_mode);
        markSub(out_sub, .blend_mode);
    } else if (eqIgnoreCase(prop, "backdrop-filter")) {
        s.backdrop_filter = .{};
        if (!eqIgnoreCase(val, "none")) {
            var toks: [6][]const u8 = undefined;
            const n = splitSpaceTokens(val, &toks);
            for (0..n) |i| {
                const tk = toks[i];
                if (isWholeFnCall(tk, "blur(")) {
                    if (parseLength(tk[5 .. tk.len - 1], sheet)) |l| s.backdrop_filter.blur_px = @max(0.0, l.value);
                } else if (isWholeFnCall(tk, "saturate(")) {
                    if (parseLength(tk[9 .. tk.len - 1], sheet)) |l| {
                        s.backdrop_filter.saturate = @max(0.0, if (l.unit == @intFromEnum(T.Unit.percent)) l.value * 0.01 else l.value);
                    }
                } else if (isWholeFnCall(tk, "brightness(")) {
                    if (parseLength(tk[11 .. tk.len - 1], sheet)) |l| {
                        s.backdrop_filter.brightness = @max(0.0, if (l.unit == @intFromEnum(T.Unit.percent)) l.value * 0.01 else l.value);
                    }
                }
            }
        }
        s.explicit_mask |= T.propBit(.backdrop_filter);
        markSub(out_sub, .backdrop_filter);
    } else if (eqIgnoreCase(prop, "filter")) {
        s.filter = T.filterIdentity();
        if (!eqIgnoreCase(val, "none")) {
            var toks: [8][]const u8 = undefined;
            const n = splitSpaceTokens(val, &toks);
            for (0..n) |i| {
                const tk = toks[i];
                const open = std.mem.indexOfScalar(u8, tk, '(') orelse continue;
                if (tk[tk.len - 1] != ')') continue;
                const fn_name = tk[0..open];
                const arg = tk[open + 1 .. tk.len - 1];
                if (eqIgnoreCase(fn_name, "blur")) {
                    if (parseLength(arg, sheet)) |l| s.filter.blur_px = @max(0.0, l.value);
                } else if (eqIgnoreCase(fn_name, "brightness")) {
                    if (parseLength(arg, sheet)) |l| s.filter.brightness = @max(0.0, if (l.unit == @intFromEnum(T.Unit.percent)) l.value * 0.01 else l.value);
                } else if (eqIgnoreCase(fn_name, "contrast")) {
                    if (parseLength(arg, sheet)) |l| s.filter.contrast = @max(0.0, if (l.unit == @intFromEnum(T.Unit.percent)) l.value * 0.01 else l.value);
                } else if (eqIgnoreCase(fn_name, "saturate")) {
                    if (parseLength(arg, sheet)) |l| s.filter.saturate = @max(0.0, if (l.unit == @intFromEnum(T.Unit.percent)) l.value * 0.01 else l.value);
                } else if (eqIgnoreCase(fn_name, "grayscale")) {
                    if (parseLength(arg, sheet)) |l| s.filter.grayscale = T.clamp01(if (l.unit == @intFromEnum(T.Unit.percent)) l.value * 0.01 else l.value);
                } else if (eqIgnoreCase(fn_name, "sepia")) {
                    if (parseLength(arg, sheet)) |l| s.filter.sepia = T.clamp01(if (l.unit == @intFromEnum(T.Unit.percent)) l.value * 0.01 else l.value);
                } else if (eqIgnoreCase(fn_name, "invert")) {
                    if (parseLength(arg, sheet)) |l| s.filter.invert = T.clamp01(if (l.unit == @intFromEnum(T.Unit.percent)) l.value * 0.01 else l.value);
                } else if (eqIgnoreCase(fn_name, "hue-rotate")) {
                    if (parseAngleDeg(arg)) |d| s.filter.hue_rotate_deg = d;
                } else if (eqIgnoreCase(fn_name, "drop-shadow")) {
                    var ds_toks: [6][]const u8 = undefined;
                    const dn = splitSpaceTokens(arg, &ds_toks);
                    var nums = [3]f32{ 0, 0, 0 };
                    var nc: usize = 0;
                    s.filter.drop_shadow_color = T.colorRgba(0, 0, 0, 0.35);
                    for (0..dn) |k| {
                        if (resolveColor(ds_toks[k], sheet)) |col| {
                            s.filter.drop_shadow_color = col;
                        } else if (parseLength(ds_toks[k], sheet)) |l| {
                            if (nc < 3) {
                                nums[nc] = l.value;
                                nc += 1;
                            }
                        }
                    }
                    s.filter.drop_shadow_x = nums[0];
                    s.filter.drop_shadow_y = nums[1];
                    s.filter.drop_shadow_blur = @max(0.0, nums[2]);
                }
            }
        }
        s.explicit_mask |= T.propBit(.filter);
        markSub(out_sub, .filter);
    } else if (eqIgnoreCase(prop, "clip-path")) {
        s.clip_path = .{};
        if (isWholeFnCall(val, "circle(")) {
            s.clip_path.kind = 2;
            s.clip_path.params = .{ 0.5, 0.5, 0.0, 0.0 };
            if (parseLength(val[7 .. val.len - 1], sheet)) |l| s.clip_path.params[2] = l.value;
        } else if (isWholeFnCall(val, "inset(")) {
            s.clip_path.kind = 1;
            if (parseFourLengths(val[6 .. val.len - 1], sheet)) |ls| {
                s.clip_path.params = .{ ls[0].value, ls[1].value, ls[2].value, ls[3].value };
            }
        }
        s.explicit_mask |= T.propBit(.clip_path);
        markSub(out_sub, .clip_path);
    }
    // Transforms
    else if (eqIgnoreCase(prop, "transform")) {
        s.transform.op_count = 0;
        s.transform.has_raw_matrix = false;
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
                } else if (eqIgnoreCase(fn_name, "translate3d")) {
                    const c1 = nextTopLevelSplit(arg, 0, ',');
                    const c2 = if (c1 < arg.len) nextTopLevelSplit(arg, c1 + 1, ',') else arg.len;
                    const lx = parseLength(arg[0..c1], sheet) orelse T.CssLength{};
                    const ly = if (c1 < arg.len) (parseLength(arg[c1 + 1 .. c2], sheet) orelse T.CssLength{}) else T.CssLength{};
                    const lz = if (c2 < arg.len) (parseLength(arg[c2 + 1 ..], sheet) orelse T.CssLength{}).value else 0.0;
                    op = .{ .kind = @intFromEnum(T.TransformOpKind.translate), .x = lx, .y = ly, .a = lz };
                } else if (eqIgnoreCase(fn_name, "translateX")) {
                    const lx = parseLength(arg, sheet) orelse T.CssLength{};
                    op = .{ .kind = @intFromEnum(T.TransformOpKind.translate), .x = lx, .y = .{ .unit = @intFromEnum(T.Unit.px), .value = 0 } };
                } else if (eqIgnoreCase(fn_name, "translateY")) {
                    const ly = parseLength(arg, sheet) orelse T.CssLength{};
                    op = .{ .kind = @intFromEnum(T.TransformOpKind.translate), .x = .{ .unit = @intFromEnum(T.Unit.px), .value = 0 }, .y = ly };
                } else if (eqIgnoreCase(fn_name, "translateZ")) {
                    const lz = (parseLength(arg, sheet) orelse T.CssLength{}).value;
                    op = .{ .kind = @intFromEnum(T.TransformOpKind.translate), .x = .{ .unit = @intFromEnum(T.Unit.px), .value = 0 }, .y = .{ .unit = @intFromEnum(T.Unit.px), .value = 0 }, .a = lz };
                } else if (eqIgnoreCase(fn_name, "scale")) {
                    const c = nextTopLevelSplit(arg, 0, ',');
                    const sx = parseFloat(arg[0..c]) orelse 1.0;
                    const sy = if (c < arg.len) (parseFloat(arg[c + 1 ..]) orelse sx) else sx;
                    op = .{ .kind = @intFromEnum(T.TransformOpKind.scale), .a = sx, .b = sy, .c = 1.0 };
                } else if (eqIgnoreCase(fn_name, "scaleX")) {
                    if (parseFloat(arg)) |sx| op = .{ .kind = @intFromEnum(T.TransformOpKind.scale), .a = sx, .b = 1.0, .c = 1.0 };
                } else if (eqIgnoreCase(fn_name, "scaleY")) {
                    if (parseFloat(arg)) |sy| op = .{ .kind = @intFromEnum(T.TransformOpKind.scale), .a = 1.0, .b = sy, .c = 1.0 };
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
                } else if (eqIgnoreCase(fn_name, "skewX")) {
                    if (parseAngleDeg(arg)) |ax| op = .{ .kind = @intFromEnum(T.TransformOpKind.skew), .a = ax, .b = 0.0 };
                } else if (eqIgnoreCase(fn_name, "skewY")) {
                    if (parseAngleDeg(arg)) |ay| op = .{ .kind = @intFromEnum(T.TransformOpKind.skew), .a = 0.0, .b = ay };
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
        markSub(out_sub, .transform);
    } else if (eqIgnoreCase(prop, "transform-origin")) {
        var toks: [3][]const u8 = undefined;
        const n = splitSpaceTokens(val, &toks);
        if (n >= 1) if (parseOriginLength(toks[0], false, sheet)) |l| {
            s.transform.origin_x = l;
        };
        if (n >= 2) if (parseOriginLength(toks[1], true, sheet)) |l| {
            s.transform.origin_y = l;
        };
        if (n >= 3) if (parseLength(toks[2], sheet)) |l| {
            s.transform.origin_z = l.value;
        };
        s.explicit_mask |= T.propBit(.transform_origin);
        markSub(out_sub, .transform_origin);
    } else if (eqIgnoreCase(prop, "perspective")) {
        if (eqIgnoreCase(val, "none")) {
            s.transform.perspective = 0.0;
            s.explicit_mask |= T.propBit(.perspective);
            markSub(out_sub, .perspective);
        } else if (parseLength(val, sheet)) |l| {
            s.transform.perspective = @max(0.0, l.value);
            s.explicit_mask |= T.propBit(.perspective);
            markSub(out_sub, .perspective);
        }
    }
    // Typography
    else if (eqIgnoreCase(prop, "color")) {
        if (resolveColor(val, sheet)) |col| {
            s.typo.color = col;
            s.explicit_mask |= T.propBit(.color);
            markSub(out_sub, .color);
        }
    } else if (eqIgnoreCase(prop, "font-family")) {
        if (indexOfIgnoreCase(val, "mono") != null) {
            s.typo.font_generic = 1;
        } else if (indexOfIgnoreCase(val, "rounded") != null) {
            s.typo.font_generic = 2;
        } else if (indexOfIgnoreCase(val, "serif") != null and indexOfIgnoreCase(val, "sans") == null) {
            s.typo.font_generic = 3;
        } else {
            s.typo.font_generic = 0;
        }
        const comma = std.mem.indexOfScalar(u8, val, ',') orelse val.len;
        var fam = trimWs(val[0..comma]);
        if (fam.len >= 2 and (fam[0] == '"' or fam[0] == '\'')) fam = fam[1 .. fam.len - 1];
        s.typo.font_family = @splat(0);
        if (!eqIgnoreCase(fam, "sans-serif") and !eqIgnoreCase(fam, "system-ui") and !eqIgnoreCase(fam, "monospace") and !eqIgnoreCase(fam, "serif") and !eqIgnoreCase(fam, "rounded")) {
            const cn = @min(fam.len, 31);
            @memcpy(s.typo.font_family[0..cn], fam[0..cn]);
        }
        s.explicit_mask |= T.propBit(.font_family);
        markSub(out_sub, .font_family);
    } else if (eqIgnoreCase(prop, "font-size")) {
        if (parseLength(val, sheet)) |l| {
            s.typo.font_size = l;
            s.explicit_mask |= T.propBit(.font_size);
            markSub(out_sub, .font_size);
        }
    } else if (eqIgnoreCase(prop, "font-weight")) {
        if (eqIgnoreCase(val, "normal")) s.typo.font_weight = 400.0 else if (eqIgnoreCase(val, "medium")) s.typo.font_weight = 500.0 else if (eqIgnoreCase(val, "semibold")) s.typo.font_weight = 600.0 else if (eqIgnoreCase(val, "bold")) s.typo.font_weight = 700.0 else if (eqIgnoreCase(val, "extrabold") or eqIgnoreCase(val, "heavy")) s.typo.font_weight = 800.0 else if (eqIgnoreCase(val, "black")) s.typo.font_weight = 900.0 else if (eqIgnoreCase(val, "light")) s.typo.font_weight = 300.0 else if (parseFloat(val)) |w| s.typo.font_weight = @max(100.0, @min(900.0, w)) else return;
        s.explicit_mask |= T.propBit(.font_weight);
        markSub(out_sub, .font_weight);
    } else if (eqIgnoreCase(prop, "font-style")) {
        s.typo.font_style = if (eqIgnoreCase(val, "italic")) 1 else if (eqIgnoreCase(val, "oblique")) 2 else 0;
        s.explicit_mask |= T.propBit(.font_style);
        markSub(out_sub, .font_style);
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
            markSub(out_sub, .line_height);
        }
    } else if (eqIgnoreCase(prop, "letter-spacing")) {
        if (parseLength(val, sheet)) |l| {
            s.typo.letter_spacing = l.value;
            s.explicit_mask |= T.propBit(.letter_spacing);
            markSub(out_sub, .letter_spacing);
        }
    } else if (eqIgnoreCase(prop, "word-spacing")) {
        if (parseLength(val, sheet)) |l| {
            s.typo.word_spacing = l.value;
            s.explicit_mask |= T.propBit(.word_spacing);
            markSub(out_sub, .word_spacing);
        }
    } else if (eqIgnoreCase(prop, "text-align")) {
        if (eqIgnoreCase(val, "left")) s.typo.text_align = 1 else if (eqIgnoreCase(val, "center")) s.typo.text_align = 2 else if (eqIgnoreCase(val, "right")) s.typo.text_align = 3 else if (eqIgnoreCase(val, "end")) s.typo.text_align = 4 else if (eqIgnoreCase(val, "justify")) s.typo.text_align = 5 else s.typo.text_align = 0;
        s.explicit_mask |= T.propBit(.text_align);
        markSub(out_sub, .text_align);
    } else if (eqIgnoreCase(prop, "vertical-align")) {
        if (eqIgnoreCase(val, "top")) s.typo.vertical_align = 1 else if (eqIgnoreCase(val, "middle")) s.typo.vertical_align = 2 else if (eqIgnoreCase(val, "bottom")) s.typo.vertical_align = 3 else s.typo.vertical_align = 0;
        markSub(out_sub, .vertical_align);
    } else if (eqIgnoreCase(prop, "text-decoration")) {
        var toks: [4][]const u8 = undefined;
        const n = splitSpaceTokens(val, &toks);
        s.typo.text_decoration_line = 0;
        for (0..n) |i| {
            if (eqIgnoreCase(toks[i], "underline")) s.typo.text_decoration_line |= 1 else if (eqIgnoreCase(toks[i], "overline")) s.typo.text_decoration_line |= 2 else if (eqIgnoreCase(toks[i], "line-through")) s.typo.text_decoration_line |= 4 else if (eqIgnoreCase(toks[i], "solid")) s.typo.text_decoration_style = 0 else if (eqIgnoreCase(toks[i], "dashed")) s.typo.text_decoration_style = 1 else if (eqIgnoreCase(toks[i], "dotted")) s.typo.text_decoration_style = 2 else if (eqIgnoreCase(toks[i], "wavy")) s.typo.text_decoration_style = 3 else if (eqIgnoreCase(toks[i], "double")) s.typo.text_decoration_style = 4 else if (resolveColor(toks[i], sheet)) |col| s.typo.text_decoration_color = col;
        }
        s.explicit_mask |= T.propBit(.text_decoration);
        markSub(out_sub, .text_decoration);
    } else if (eqIgnoreCase(prop, "text-transform")) {
        if (eqIgnoreCase(val, "uppercase")) s.typo.text_transform = 1 else if (eqIgnoreCase(val, "lowercase")) s.typo.text_transform = 2 else if (eqIgnoreCase(val, "capitalize")) s.typo.text_transform = 3 else s.typo.text_transform = 0;
        s.explicit_mask |= T.propBit(.text_transform);
        markSub(out_sub, .text_transform);
    } else if (eqIgnoreCase(prop, "white-space")) {
        if (eqIgnoreCase(val, "nowrap")) s.typo.white_space = 1 else if (eqIgnoreCase(val, "pre")) s.typo.white_space = 2 else if (eqIgnoreCase(val, "pre-wrap")) s.typo.white_space = 3 else if (eqIgnoreCase(val, "pre-line")) s.typo.white_space = 4 else s.typo.white_space = 0;
        s.explicit_mask |= T.propBit(.white_space);
        markSub(out_sub, .white_space);
    } else if (eqIgnoreCase(prop, "overflow-wrap") or eqIgnoreCase(prop, "word-wrap") or eqIgnoreCase(prop, "word-break")) {
        if (eqIgnoreCase(val, "break-word") or eqIgnoreCase(val, "anywhere")) s.typo.overflow_wrap = 1 else if (eqIgnoreCase(val, "break-all")) s.typo.overflow_wrap = 2 else s.typo.overflow_wrap = 0;
        s.explicit_mask |= T.propBit(.white_space);
        markSub(out_sub, .overflow_wrap);
    } else if (eqIgnoreCase(prop, "text-overflow")) {
        s.typo.text_overflow = if (eqIgnoreCase(val, "ellipsis")) 1 else 0;
        s.explicit_mask |= T.propBit(.text_overflow);
        markSub(out_sub, .text_overflow);
    } else if (eqIgnoreCase(prop, "line-clamp") or eqIgnoreCase(prop, "-webkit-line-clamp")) {
        if (parseFloat(val)) |lc| {
            s.typo.line_clamp = @intFromFloat(@max(0.0, @min(1024.0, @round(lc))));
            s.explicit_mask |= T.propBit(.text_overflow);
            markSub(out_sub, .line_clamp);
        }
    } else if (eqIgnoreCase(prop, "direction")) {
        s.typo.direction = if (eqIgnoreCase(val, "rtl")) 1 else 0;
        s.explicit_mask |= T.propBit(.direction);
        markSub(out_sub, .direction);
    } else if (eqIgnoreCase(prop, "font-variant-numeric")) {
        s.typo.tabular_nums = (indexOfIgnoreCase(val, "tabular") != null);
        markSub(out_sub, .tabular_nums);
    } else if (eqIgnoreCase(prop, "text-wrap")) {
        s.typo.optimal_wrapping = !(eqIgnoreCase(val, "nowrap") or eqIgnoreCase(val, "greedy"));
        markSub(out_sub, .optimal_wrapping);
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
            s.typo.text_shadow.blur_radius = @max(0.0, nums[2]);
        }
        s.explicit_mask |= T.propBit(.text_shadow);
        markSub(out_sub, .text_shadow);
    }
    // Animations & Transitions
    else if (eqIgnoreCase(prop, "transition")) {
        s.transition_count = 0;
        if (!eqIgnoreCase(val, "none")) {
            var p: usize = 0;
            while (p < val.len and s.transition_count < T.MAX_TRANSITIONS) {
                const end = nextTopLevelSplit(val, p, ',');
                const part = trimWs(val[p..end]);
                p = if (end < val.len) end + 1 else val.len;
                if (part.len == 0) continue;
                var toks: [6][]const u8 = undefined;
                const n = splitSpaceTokens(part, &toks);
                var tr = T.CssTransition{ .duration = 0.25, .timing = .{ .kind = @intFromEnum(T.TimingKind.ease_default) } };
                var time_idx: usize = 0;
                for (0..n) |i| {
                    if (parseTimingFn(toks[i])) |tf| {
                        tr.timing = tf;
                    } else if (parseTimeSec(toks[i])) |sec| {
                        if (time_idx == 0) tr.duration = @max(0.0, sec) else tr.delay = @max(0.0, sec);
                        time_idx += 1;
                    } else if (parseTransitionProp(toks[i])) |ap| {
                        tr.property = ap;
                    }
                }
                s.transitions[s.transition_count] = tr;
                s.transition_count += 1;
            }
        }
        s.explicit_mask |= T.propBit(.transitions);
        markSub(out_sub, .transitions);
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
                    if (time_idx == 0) s.animation.duration = @max(0.0, sec) else s.animation.delay = @max(0.0, sec);
                    time_idx += 1;
                } else if (eqIgnoreCase(tk, "infinite")) {
                    s.animation.iteration_count = 0.0;
                } else if (eqIgnoreCase(tk, "normal")) {
                    s.animation.direction = 0;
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
                } else if (eqIgnoreCase(tk, "running")) {
                    s.animation.paused = false;
                } else if (parseFloat(tk)) |iters| {
                    s.animation.iteration_count = @max(0.0, iters);
                } else if (kf_map) |km| {
                    const id = km.get(T.hashStr(tk));
                    if (id != 0) s.animation.keyframes_id = id;
                }
            }
        }
        s.explicit_mask |= T.propBit(.animation);
        markSub(out_sub, .animation);
    }
}

/// Parse semicolon-separated CSS declarations into `style`, also recording exact `SubProp` mask.
pub fn parseDeclarationsWithSubMask(
    css: []const u8,
    style: *T.CssStyle,
    sheet: ?*const T.CssStyleSheet,
    kf_map: ?*const KfNameMap,
    out_sub: ?*u128,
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
        applyDeclaration(prop, val, style, sheet, kf_map, out_sub);
    }
}

/// Parse semicolon-separated CSS declarations into `style` (supports `var(--x)` lookup).
pub fn parseDeclarations(
    css: []const u8,
    style: *T.CssStyle,
    sheet: ?*const T.CssStyleSheet,
    kf_map: ?*const KfNameMap,
) void {
    parseDeclarationsWithSubMask(css, style, sheet, kf_map, null);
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

pub const MAX_SEL_SEGMENTS: usize = 8;
pub const MAX_SEGMENT_HASHES: usize = 6;

pub const ParsedSegment = struct {
    hashes: [MAX_SEGMENT_HASHES]u64 = @splat(0),
    hash_count: u8 = 0,
    not_hash: u64 = 0,
    state_mask: u32 = 0,
    not_state_mask: u8 = 0,
    pseudo_flags: u8 = 0,
    nth_a: i16 = 0,
    nth_b: i16 = 0,
    specificity: u32 = 0,
    has_not: bool = false,
};

pub const ParsedComplexSelector = struct {
    segments: [MAX_SEL_SEGMENTS]ParsedSegment = @splat(.{}),
    combinators: [MAX_SEL_SEGMENTS]T.Combinator = @splat(.descendant),
    segment_count: u8 = 0,
    specificity: u32 = 0,
    is_root: bool = false,
    unsupported: bool = false,
};

fn isIdentChar(c: u8) bool {
    return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or
        (c >= '0' and c <= '9') or c == '-' or c == '_';
}

fn hashTagLower(tag: []const u8) u64 {
    var lower_buf: [32]u8 = undefined;
    const n = @min(tag.len, lower_buf.len);
    for (0..n) |i| lower_buf[i] = asciiLower(tag[i]);
    return T.hashStr(lower_buf[0..n]);
}

fn parseAttrInnerHash(inner_in: []const u8) ?u64 {
    const inner = trimWs(inner_in);
    if (inner.len == 0) return null;

    var eq_pos: ?usize = null;
    var in_q: u8 = 0;
    var i: usize = 0;
    while (i < inner.len) : (i += 1) {
        const c = inner[i];
        if (in_q != 0) {
            if (c == '\\' and i + 1 < inner.len) {
                i += 1;
            } else if (c == in_q) {
                in_q = 0;
            }
            continue;
        }
        if (c == '"' or c == '\'') {
            in_q = c;
            continue;
        }
        if (c == '=') {
            eq_pos = i;
            break;
        }
    }
    if (in_q != 0) return null;

    if (eq_pos) |eq| {
        if (eq == 0) return null;
        const prev = inner[eq - 1];
        if (prev == '~' or prev == '|' or prev == '^' or prev == '$' or prev == '*') return null;
        const key = trimWs(inner[0..eq]);
        if (key.len == 0) return null;
        for (key) |kc| {
            if (!isIdentChar(kc)) return null;
        }
        var raw_val = trimWs(inner[eq + 1 ..]);
        if (raw_val.len >= 2 and (raw_val[0] == '"' or raw_val[0] == '\'') and raw_val[raw_val.len - 1] == raw_val[0]) {
            raw_val = raw_val[1 .. raw_val.len - 1];
        } else {
            for (raw_val) |vc| {
                if (vc == '"' or vc == '\'' or isWs(vc)) return null;
            }
        }
        return T.hashAttrEquals(key, raw_val);
    } else {
        for (inner) |kc| {
            if (!isIdentChar(kc)) return null;
        }
        return T.hashAttrPresence(inner);
    }
}

fn parseNthExpr(raw_in: []const u8) ?struct { a: i16, b: i16 } {
    const s = trimWs(raw_in);
    if (s.len == 0) return null;
    if (eqIgnoreCase(s, "odd")) return .{ .a = 2, .b = 1 };
    if (eqIgnoreCase(s, "even")) return .{ .a = 2, .b = 0 };

    var n_idx: ?usize = null;
    for (0..s.len) |i| {
        if (s[i] == 'n' or s[i] == 'N') {
            n_idx = i;
            break;
        }
    }

    if (n_idx) |ni| {
        const lhs = s[0..ni];
        const a: i16 = if (lhs.len == 0 or std.mem.eql(u8, lhs, "+"))
            1
        else if (std.mem.eql(u8, lhs, "-"))
            -1
        else
            std.fmt.parseInt(i16, lhs, 10) catch return null;

        const rhs = trimWs(s[ni + 1 ..]);
        var b: i16 = 0;
        if (rhs.len > 0) {
            const sign: i16 = if (rhs[0] == '+')
                1
            else if (rhs[0] == '-')
                -1
            else
                return null;
            const digits = trimWs(rhs[1..]);
            if (digits.len == 0) return null;
            for (digits) |dc| {
                if (dc < '0' or dc > '9') return null;
            }
            const mag = std.fmt.parseInt(i16, digits, 10) catch return null;
            b = sign * mag;
        }
        return .{ .a = a, .b = b };
    } else {
        const b = std.fmt.parseInt(i16, s, 10) catch return null;
        return .{ .a = 0, .b = b };
    }
}

fn stateFlagFromName(name: []const u8) ?u32 {
    if (eqIgnoreCase(name, "hover")) return @intFromEnum(T.StateFlags.hover);
    if (eqIgnoreCase(name, "active")) return @intFromEnum(T.StateFlags.active);
    if (eqIgnoreCase(name, "focus")) return @intFromEnum(T.StateFlags.focus);
    if (eqIgnoreCase(name, "focus-visible")) return @intFromEnum(T.StateFlags.focus_visible);
    if (eqIgnoreCase(name, "disabled")) return @intFromEnum(T.StateFlags.disabled);
    if (eqIgnoreCase(name, "checked")) return @intFromEnum(T.StateFlags.checked);
    return null;
}

fn parseCompoundSegment(seg_in: []const u8) ?ParsedSegment {
    const seg = trimWs(seg_in);
    if (seg.len == 0) return null;
    var out = ParsedSegment{};
    var pos: usize = 0;

    // Optional leading universal `*` or tag name
    if (seg[0] == '*') {
        pos = 1;
    } else if (seg[0] != '.' and seg[0] != '#' and seg[0] != '[' and seg[0] != ':') {
        var end = pos;
        while (end < seg.len and seg[end] != '.' and seg[end] != '#' and seg[end] != '[' and seg[end] != ':') : (end += 1) {
            if (!isIdentChar(seg[end])) return null;
        }
        if (end == pos) return null;
        out.hashes[out.hash_count] = hashTagLower(seg[pos..end]);
        out.hash_count += 1;
        out.specificity += 1;
        pos = end;
    }

    while (pos < seg.len) {
        const c = seg[pos];
        if (c == '.' or c == '#') {
            const start = pos;
            pos += 1;
            while (pos < seg.len and seg[pos] != '.' and seg[pos] != '#' and seg[pos] != '[' and seg[pos] != ':') : (pos += 1) {
                if (!isIdentChar(seg[pos])) return null;
            }
            if (pos <= start + 1) return null;
            if (out.hash_count >= MAX_SEGMENT_HASHES) return null;
            const tok = seg[start..pos];
            const clamped_len = if (c == '#') @min(tok.len, 48) else @min(tok.len, 49);
            out.hashes[out.hash_count] = T.hashStr(tok[0..clamped_len]);
            out.hash_count += 1;
            out.specificity += if (c == '#') (@as(u32, 1) << 16) else (@as(u32, 1) << 8);
        } else if (c == '[') {
            const close_br = findMatchingClose(seg, pos, '[', ']');
            if (close_br >= seg.len) return null;
            const ah = parseAttrInnerHash(seg[pos + 1 .. close_br]) orelse return null;
            if (out.hash_count >= MAX_SEGMENT_HASHES) return null;
            out.hashes[out.hash_count] = ah;
            out.hash_count += 1;
            out.specificity += (@as(u32, 1) << 8);
            pos = close_br + 1;
        } else if (c == ':') {
            // Pseudo-elements (`::before`, `::after`) are rejected
            if (pos + 1 < seg.len and seg[pos + 1] == ':') return null;
            pos += 1;
            const name_start = pos;
            while (pos < seg.len and seg[pos] != '(' and seg[pos] != ':' and seg[pos] != '.' and seg[pos] != '#' and seg[pos] != '[') : (pos += 1) {}
            const pname = trimWs(seg[name_start..pos]);
            if (pname.len == 0) return null;

            if (pos < seg.len and seg[pos] == '(') {
                const close_p = findMatchingClose(seg, pos, '(', ')');
                if (close_p >= seg.len) return null;
                const arg = trimWs(seg[pos + 1 .. close_p]);
                pos = close_p + 1;

                if (eqIgnoreCase(pname, "nth-child")) {
                    const ab = parseNthExpr(arg) orelse return null;
                    out.pseudo_flags |= T.PseudoFlags.nth_child;
                    out.nth_a = ab.a;
                    out.nth_b = ab.b;
                    out.specificity += (@as(u32, 1) << 8);
                } else if (eqIgnoreCase(pname, "not")) {
                    if (out.has_not or arg.len == 0) return null;
                    out.has_not = true;
                    if (arg[0] == '.' or arg[0] == '#') {
                        if (arg.len < 2) return null;
                        for (arg[1..]) |ac| {
                            if (!isIdentChar(ac)) return null;
                        }
                        out.not_hash = T.hashStr(arg);
                        out.specificity += if (arg[0] == '#') (@as(u32, 1) << 16) else (@as(u32, 1) << 8);
                    } else if (arg[0] == '[' and arg[arg.len - 1] == ']') {
                        out.not_hash = parseAttrInnerHash(arg[1 .. arg.len - 1]) orelse return null;
                        out.specificity += (@as(u32, 1) << 8);
                    } else if (arg[0] == ':') {
                        if (arg.len >= 2 and arg[1] == ':') return null;
                        const sf = stateFlagFromName(arg[1..]) orelse return null;
                        out.not_state_mask |= @intCast(sf);
                        out.specificity += (@as(u32, 1) << 8);
                    } else {
                        for (arg) |ac| {
                            if (!isIdentChar(ac)) return null;
                        }
                        out.not_hash = hashTagLower(arg);
                        out.specificity += 1;
                    }
                } else {
                    return null;
                }
            } else {
                if (stateFlagFromName(pname)) |sf| {
                    out.state_mask |= sf;
                    out.specificity += (@as(u32, 1) << 8);
                } else if (eqIgnoreCase(pname, "first-child")) {
                    out.pseudo_flags |= T.PseudoFlags.first_child;
                    out.specificity += (@as(u32, 1) << 8);
                } else if (eqIgnoreCase(pname, "last-child")) {
                    out.pseudo_flags |= T.PseudoFlags.last_child;
                    out.specificity += (@as(u32, 1) << 8);
                } else if (eqIgnoreCase(pname, "empty")) {
                    out.pseudo_flags |= T.PseudoFlags.empty;
                    out.specificity += (@as(u32, 1) << 8);
                } else {
                    return null;
                }
            }
        } else {
            return null;
        }
    }
    return out;
}

pub fn parseComplexSelector(sel_in: []const u8) ParsedComplexSelector {
    var out = ParsedComplexSelector{};
    const sel = trimWs(sel_in);
    if (sel.len == 0) {
        out.unsupported = true;
        return out;
    }
    if (eqIgnoreCase(sel, ":root")) {
        out.is_root = true;
        return out;
    }

    var p: usize = 0;
    while (p < sel.len) {
        while (p < sel.len and isWs(sel[p])) p += 1;
        if (p >= sel.len) break;

        // Leading or stray combinator check
        if (sel[p] == '>' or sel[p] == '+' or sel[p] == '~') {
            out.unsupported = true;
            return out;
        }

        // Scan compound segment respecting (...), [...], and quotes
        const seg_start = p;
        var paren: usize = 0;
        var bracket: usize = 0;
        var in_q: u8 = 0;
        while (p < sel.len) : (p += 1) {
            const c = sel[p];
            if (in_q != 0) {
                if (c == '\\' and p + 1 < sel.len) {
                    p += 1;
                } else if (c == in_q) {
                    in_q = 0;
                }
                continue;
            }
            if (c == '"' or c == '\'') {
                in_q = c;
                continue;
            }
            if (c == '(') {
                paren += 1;
            } else if (c == ')') {
                if (paren == 0) {
                    out.unsupported = true;
                    return out;
                }
                paren -= 1;
            } else if (c == '[') {
                bracket += 1;
            } else if (c == ']') {
                if (bracket == 0) {
                    out.unsupported = true;
                    return out;
                }
                bracket -= 1;
            } else if (paren == 0 and bracket == 0) {
                if (isWs(c) or c == '>' or c == '+' or c == '~') break;
            }
        }
        if (in_q != 0 or paren != 0 or bracket != 0) {
            out.unsupported = true;
            return out;
        }
        if (out.segment_count >= MAX_SEL_SEGMENTS) {
            out.unsupported = true;
            return out;
        }
        const seg = parseCompoundSegment(sel[seg_start..p]) orelse {
            out.unsupported = true;
            return out;
        };
        out.segments[out.segment_count] = seg;
        out.specificity += seg.specificity;
        out.segment_count += 1;

        // Scan combinator (whitespace, `>`, or reject `+` / `~`)
        var saw_ws = false;
        while (p < sel.len and isWs(sel[p])) {
            saw_ws = true;
            p += 1;
        }
        if (p >= sel.len) break;

        if (sel[p] == '>') {
            out.combinators[out.segment_count - 1] = .child;
            p += 1;
            while (p < sel.len and isWs(sel[p])) p += 1;
            if (p >= sel.len or sel[p] == '>' or sel[p] == '+' or sel[p] == '~') {
                out.unsupported = true;
                return out;
            }
        } else if (sel[p] == '+' or sel[p] == '~') {
            out.unsupported = true;
            return out;
        } else if (saw_ws) {
            out.combinators[out.segment_count - 1] = .descendant;
        } else {
            out.unsupported = true;
            return out;
        }
    }

    if (out.segment_count == 0) {
        out.unsupported = true;
    }
    return out;
}

fn appendExtStep(buf: *[256]u8, pos: *usize, comb: T.Combinator, hashes: []const u64, not_hash: u64, state_mask: u32, not_state_mask: u8, pseudo_flags: u8, nth_a: i16, nth_b: i16) bool {
    const hc: usize = @min(hashes.len, 6);
    var flags: u8 = @intCast(hc);
    if (not_hash != 0) flags |= T.ExtSelFlags.has_not_hash;
    if (state_mask != 0 or not_state_mask != 0) flags |= T.ExtSelFlags.has_state;
    const spf = pseudo_flags & T.PseudoFlags.structural_mask;
    if (spf != 0) flags |= T.ExtSelFlags.has_structural;

    var need: usize = 2 + hc * 8;
    if (not_hash != 0) need += 8;
    if (state_mask != 0 or not_state_mask != 0) need += 2;
    if (spf != 0) need += 5;
    if (pos.* + need > 255) return false;

    buf[pos.*] = @intFromEnum(comb);
    buf[pos.* + 1] = flags;
    pos.* += 2;
    for (0..hc) |i| {
        @memcpy(buf[pos.* .. pos.* + 8], std.mem.asBytes(&hashes[i]));
        pos.* += 8;
    }
    if (not_hash != 0) {
        @memcpy(buf[pos.* .. pos.* + 8], std.mem.asBytes(&not_hash));
        pos.* += 8;
    }
    if (state_mask != 0 or not_state_mask != 0) {
        buf[pos.*] = @intCast(state_mask & 0xFF);
        buf[pos.* + 1] = not_state_mask;
        pos.* += 2;
    }
    if (spf != 0) {
        buf[pos.*] = spf;
        @memcpy(buf[pos.* + 1 .. pos.* + 3], std.mem.asBytes(&nth_a));
        @memcpy(buf[pos.* + 3 .. pos.* + 5], std.mem.asBytes(&nth_b));
        pos.* += 5;
    }
    return true;
}

const MediaCond = struct {
    min_w: f32 = 0.0,
    max_w: f32 = 0.0,
    dark: i8 = -1,
    reduced_motion: i8 = -1,

    fn merge(outer: MediaCond, inner: MediaCond) MediaCond {
        var out = outer;
        if (inner.min_w > 0.0) out.min_w = @max(out.min_w, inner.min_w);
        if (inner.max_w > 0.0) {
            out.max_w = if (out.max_w > 0.0) @min(out.max_w, inner.max_w) else inner.max_w;
        }
        if (inner.dark != -1) out.dark = inner.dark;
        if (inner.reduced_motion != -1) out.reduced_motion = inner.reduced_motion;
        return out;
    }
};

fn parseMediaQuery(cond_str: []const u8) MediaCond {
    var mc = MediaCond{};
    if (indexOfIgnoreCase(cond_str, "prefers-color-scheme")) |idx| {
        const sub = cond_str[idx..];
        const end = std.mem.indexOfScalar(u8, sub, ')') orelse sub.len;
        const clause = sub[0..end];
        if (indexOfIgnoreCase(clause, "dark") != null) mc.dark = 1 else if (indexOfIgnoreCase(clause, "light") != null) mc.dark = 0;
    }
    if (indexOfIgnoreCase(cond_str, "prefers-reduced-motion")) |idx| {
        const sub = cond_str[idx..];
        const end = std.mem.indexOfScalar(u8, sub, ')') orelse sub.len;
        const clause = sub[0..end];
        if (indexOfIgnoreCase(clause, "no-preference") != null) mc.reduced_motion = 0 else if (indexOfIgnoreCase(clause, "reduce") != null) mc.reduced_motion = 1;
    }
    if (indexOfIgnoreCase(cond_str, "min-width")) |idx| {
        if (std.mem.indexOfScalarPos(u8, cond_str, idx, ':')) |col| {
            const close = std.mem.indexOfScalarPos(u8, cond_str, col, ')') orelse cond_str.len;
            if (parseLength(cond_str[col + 1 .. close], null)) |l| mc.min_w = @max(0.0, l.value);
        }
    }
    if (indexOfIgnoreCase(cond_str, "max-width")) |idx| {
        if (std.mem.indexOfScalarPos(u8, cond_str, idx, ':')) |col| {
            const close = std.mem.indexOfScalarPos(u8, cond_str, col, ')') orelse cond_str.len;
            if (parseLength(cond_str[col + 1 .. close], null)) |l| mc.max_w = @max(0.0, l.value);
        }
    }
    return mc;
}

/// Find next top-level `{` or `;` starting at `pos`, skipping comments and strings.
fn scanToBlockOrSemi(s: []const u8, start: usize) struct { pos: usize, ch: u8 } {
    var i = start;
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
            if (i + 1 < s.len) i += 1 else return .{ .pos = s.len, .ch = 0 };
            continue;
        }
        if (c == '{' or c == ';') return .{ .pos = i, .ch = c };
    }
    return .{ .pos = s.len, .ch = 0 };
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

        const scan = scanToBlockOrSemi(css, p);
        if (scan.ch == 0) break;
        if (scan.ch == ';') {
            // Skip statement at-rules such as `@charset "utf-8";` or `@import ...;`
            p = @min(css.len, scan.pos + 1);
            continue;
        }
        const open = scan.pos;
        const close = findMatchingClose(css, open, '{', '}');
        const header = trimWs(css[p..open]);
        const body = if (open + 1 < close) css[open + 1 .. close] else "";
        p = @min(css.len, close + 1);

        if (header.len == 0) continue;

        if (startsWithIgnoreCase(header, "@media")) {
            const sub_mc = MediaCond.merge(media, parseMediaQuery(header[6..]));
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
                    const ks = scanToBlockOrSemi(body, kp);
                    if (ks.ch != '{') break;
                    const ko = ks.pos;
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
                    // Leave frame timing.kind = 0 so `animation:` shorthand timing is respected!
                    frames[fc] = .{ .offset = T.clamp01(off), .style = st, .timing = .{ .kind = 0 } };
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
        var sub_mask: u128 = 0;
        if (media.dark == -1 and media.min_w == 0.0 and media.max_w == 0.0 and media.reduced_motion == -1) {
            parseCustomProps(body, sheet);
        }
        parseDeclarationsWithSubMask(body, &base_style, sheet, kf_map, &sub_mask);

        var sp: usize = 0;
        while (sp < header.len) {
            const se = nextTopLevelSplit(header, sp, ',');
            const sel_str = trimWs(header[sp..se]);
            sp = if (se < header.len) se + 1 else header.len;
            if (sel_str.len == 0) continue;

            const ps = parseComplexSelector(sel_str);
            if (ps.is_root or ps.unsupported or ps.segment_count == 0) continue;
            if (sub_mask == 0 and base_style.inherit_mask == 0) continue;

            const subj = &ps.segments[ps.segment_count - 1];
            var ext_buf: [256]u8 = undefined;
            var ext_pos: usize = 0;
            var pflags: u8 = subj.pseudo_flags;
            var ext_ok = true;

            // Encode overflow subject hashes (>3) as a `.subject_extra` step
            if (subj.hash_count > 3) {
                ext_ok = appendExtStep(
                    &ext_buf,
                    &ext_pos,
                    .subject_extra,
                    subj.hashes[3..subj.hash_count],
                    0,
                    0,
                    0,
                    0,
                    0,
                    0,
                );
            }

            // Encode ancestor combinator chain right-to-left (from immediate ancestor to outermost)
            if (ext_ok and ps.segment_count > 1) {
                pflags |= T.PseudoFlags.has_combinator;
                const hover_bit = @intFromEnum(T.StateFlags.hover);
                var idx: usize = ps.segment_count - 1;
                while (idx > 0) : (idx -= 1) {
                    const anc = &ps.segments[idx - 1];
                    const comb = ps.combinators[idx - 1];
                    if ((anc.state_mask & hover_bit) != 0 or (anc.not_state_mask & @as(u8, @intCast(hover_bit))) != 0) {
                        pflags |= T.PseudoFlags.ancestor_hover;
                    }
                    if (!appendExtStep(
                        &ext_buf,
                        &ext_pos,
                        comb,
                        anc.hashes[0..anc.hash_count],
                        anc.not_hash,
                        anc.state_mask,
                        anc.not_state_mask,
                        anc.pseudo_flags,
                        anc.nth_a,
                        anc.nth_b,
                    )) {
                        ext_ok = false;
                        break;
                    }
                }
            }
            if (!ext_ok) continue;

            const hdr = T.CssRuleHeader{
                .selector_hash = if (subj.hash_count >= 1) subj.hashes[0] else 0,
                .selector_hash2 = if (subj.hash_count >= 2) subj.hashes[1] else 0,
                .selector_hash3 = if (subj.hash_count >= 3) subj.hashes[2] else 0,
                .not_hash = subj.not_hash,
                .inherit_mask = base_style.inherit_mask,
                .state_mask = subj.state_mask,
                .specificity = ps.specificity,
                .media_min_w = media.min_w,
                .media_max_w = media.max_w,
                .pseudo_flags = pflags,
                .ext_sel_len = @intCast(ext_pos),
                .nth_a = subj.nth_a,
                .nth_b = subj.nth_b,
                .media_dark = media.dark,
                .media_reduced_motion = media.reduced_motion,
                .not_state_mask = subj.not_state_mask,
            };
            if (anim.sheetAddRuleWithExtSel(sheet, &hdr, ext_buf[0..ext_pos], &base_style, sub_mask)) added += 1;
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
        \\@charset "utf-8";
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
        \\  font-variant-numeric: tabular-nums;
        \\  transition: all 0.25s spring(24, 0.85);
        \\  animation: pulse 1.2s ease-in-out infinite alternate;
        \\}
        \\.card:hover { transform: scale(1.04) translateY(-2px); padding-right: 24px; }
        \\.card::before { background: #ff0000; }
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
    try std.testing.expectApproxEqAbs(@as(f32, 18.0), hover.padding[0].value, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 24.0), hover.padding[1].value, 1e-3);
    try std.testing.expect(idle.typo.tabular_nums);
    try std.testing.expectApproxEqAbs(@as(f32, 12.0), idle.row_gap.value, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 16.0), idle.col_gap.value, 1e-3);
    try std.testing.expectEqual(@as(u32, 2), idle.bg_gradient.stop_count);
    try std.testing.expectEqual(@as(u32, 1), idle.shadow_count);
    try std.testing.expect(idle.animation.keyframes_id != 0);
    try std.testing.expectEqual(@as(u32, 2), hover.transform.op_count);
    _ = &env;
}

test "CSS parser handles combinators, structural pseudo-classes, :not(), and [attr]" {
    var sheet: T.CssStyleSheet = undefined;
    anim.sheetInit(&sheet);

    const css =
        \\.card > h3 { opacity: 0.9; }
        \\.sidebar .nav-tab.active { opacity: 0.8; }
        \\nav > button:hover { opacity: 0.7; }
        \\ul > li:nth-child(2n + 1) { padding-left: 8px; }
        \\div:empty { padding-top: 12px; }
        \\button:not(.muted) { opacity: 0.85; }
        \\mf-modal[open] { opacity: 0.95; }
        \\div[data-x="y"] { padding-right: 16px; }
        \\h1 + p { opacity: 0.1; }
    ;
    const count = parseStylesheet(css, &sheet, null, null);
    try std.testing.expectEqual(@as(u32, 8), count);
    try std.testing.expect(@sizeOf(T.CssStyleSheet) <= 96 * 1024);

    const ps_nth = parseComplexSelector("ul > li:nth-child(2n + 1)");
    try std.testing.expect(!ps_nth.unsupported);
    try std.testing.expectEqual(@as(u8, 2), ps_nth.segment_count);
    try std.testing.expectEqual(T.Combinator.child, ps_nth.combinators[0]);
    try std.testing.expectEqual(@as(i16, 2), ps_nth.segments[1].nth_a);
    try std.testing.expectEqual(@as(i16, 1), ps_nth.segments[1].nth_b);
}
