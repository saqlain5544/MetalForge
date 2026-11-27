const std = @import("std");
const math = std.math;

pub const MAX_SHAPES: usize = 64;
pub const PATH_BUF_CAP: usize = 8192;
const MAX_TRIANGULATE_VERTS: usize = 1024;

pub const Color4 = extern struct {
    r: f32 = 0.0,
    g: f32 = 0.0,
    b: f32 = 0.0,
    a: f32 = 1.0,
};

pub const Point = extern struct {
    x: f32 = 0.0,
    y: f32 = 0.0,
};

pub const Subpath = extern struct {
    vertex_offset: u32 = 0,
    vertex_count: u32 = 0,
    closed: bool = false,
};

pub const PathResult = extern struct {
    vertex_count: u32 = 0,
    subpath_count: u32 = 0,
    min_x: f32 = 0.0,
    min_y: f32 = 0.0,
    max_x: f32 = 0.0,
    max_y: f32 = 0.0,
    truncated: bool = false,
    valid: bool = false,
};

pub const ShapeKind = enum(u8) {
    path = 0,
    rect = 1,
    circle = 2,
    ellipse = 3,
    line = 4,
    polyline = 5,
    polygon = 6,
};

pub const Shape = extern struct {
    fill: Color4 = .{ .r = 0, .g = 0, .b = 0, .a = 1 },
    stroke: Color4 = .{ .r = 0, .g = 0, .b = 0, .a = 0 },
    stroke_width: f32 = 1.0,
    opacity: f32 = 1.0,
    params: [6]f32 = @splat(0.0),
    data_offset: u16 = 0,
    data_len: u16 = 0,
    kind: u8 = 0,
    has_fill: bool = true,
    has_stroke: bool = false,
    _pad: u8 = 0,
};

pub const SvgDoc = extern struct {
    viewbox_x: f32 = 0.0,
    viewbox_y: f32 = 0.0,
    viewbox_w: f32 = 0.0,
    viewbox_h: f32 = 0.0,
    width: f32 = 0.0,
    height: f32 = 0.0,
    shape_count: u32 = 0,
    path_data_len: u32 = 0,
    has_viewbox: bool = false,
    truncated: bool = false,
    _pad: [2]u8 = .{ 0, 0 },
    shapes: [MAX_SHAPES]Shape = @splat(.{}),
    path_data: [PATH_BUF_CAP]u8 = @splat(0),
};

comptime {
    if (@sizeOf(Shape) != 72) @compileError("Shape must be tightly packed 72 bytes");
    if (@sizeOf(SvgDoc) != 12836) @compileError("SvgDoc size mismatch");
}

pub const LineJoin = enum(u32) {
    miter = 0,
    bevel = 1,
    round = 2,
};

pub const LineCap = enum(u32) {
    butt = 0,
    round = 1,
    square = 2,
};

pub const StrokeVertex = extern struct {
    x: f32 = 0.0,
    y: f32 = 0.0,
    aa: f32 = 1.0,
    dist: f32 = 0.0,
};

pub const StrokeResult = extern struct {
    vertex_count: u32 = 0,
    index_count: u32 = 0,
    truncated: bool = false,
};

pub const IconId = enum(u32) {
    play = 0,
    pause = 1,
    stop = 2,
    search = 3,
    settings = 4,
    folder = 5,
    file = 6,
    terminal = 7,
    code = 8,
    chart = 9,
    waveform = 10,
    volume = 11,
    mute = 12,
    lock = 13,
    check = 14,
    alert = 15,
    close = 16,
    plus = 17,
    minus = 18,
    chevron_right = 19,
    chevron_down = 20,
    star = 21,
    heart = 22,
    bolt = 23,
    layers = 24,
    sliders = 25,
    download = 26,
    upload = 27,
    sun = 28,
    moon = 29,
    graph = 30,
    sparkles = 31,
};

pub const ICON_COUNT: usize = 32;

// 32 Crisp 24x24 Vector UI Icon Paths (strictly inside [0, 24] x [0, 24])
const BUILTIN_ICONS: [ICON_COUNT][:0]const u8 = .{
    // 0: PLAY
    "M6 4L20 12L6 20Z",
    // 1: PAUSE
    "M6 4H10V20H6ZM14 4H18V20H14Z",
    // 2: STOP
    "M5 5H19V19H5Z",
    // 3: SEARCH
    "M11 4A7 7 0 1 0 11 18A7 7 0 1 0 11 4ZM16.5 16.5L21 21",
    // 4: SETTINGS (gear outer + center ring)
    "M10 2H14L15 5.2L18 4L20 6L18.8 9L22 10V14L18.8 15L20 18L18 20L15 18.8L14 22H10L9 18.8L6 20L4 18L5.2 15L2 14V10L5.2 9L4 6L6 4L9 5.2ZM12 9A3 3 0 1 0 12 15A3 3 0 1 0 12 9Z",
    // 5: FOLDER
    "M2 6C2 4.9 2.9 4 4 4H9L11 6H20C21.1 6 22 6.9 22 8V18C22 19.1 21.1 20 20 20H4C2.9 20 2 19.1 2 18Z",
    // 6: FILE
    "M6 2H14L20 8V20C20 21.1 19.1 22 18 22H6C4.9 22 4 21.1 4 20V4C4 2.9 4.9 2 6 2ZM14 2V8H20",
    // 7: TERMINAL
    "M3 5H21V19H3ZM6 9L10 12L6 15M12 15H17",
    // 8: CODE
    "M8 7L3 12L8 17M16 7L21 12L16 17M14 5L10 19",
    // 9: CHART
    "M3 20H21M6 20V13M11 20V8M16 20V11M20 20V5",
    // 10: WAVEFORM
    "M2 12H5L7 6L10 18L13 4L16 16L18 10L20 12H22",
    // 11: VOLUME
    "M3 9H7L12 4V20L7 15H3ZM15.5 8.5A5 5 0 0 1 15.5 15.5M18 6A8.5 8.5 0 0 1 18 18",
    // 12: MUTE
    "M3 9H7L12 4V20L7 15H3ZM16 9L21 15M21 9L16 15",
    // 13: LOCK
    "M5 11H19V21H5ZM8 11V7A4 4 0 0 1 16 7V11",
    // 14: CHECK
    "M4 12.5L9.5 18L20 6.5",
    // 15: ALERT
    "M12 3L22 20H2ZM12 9V14M12 17H12.01",
    // 16: CLOSE
    "M5 5L19 19M19 5L5 19",
    // 17: PLUS
    "M12 4V20M4 12H20",
    // 18: MINUS
    "M4 12H20",
    // 19: CHEVRON_RIGHT
    "M9 5L16 12L9 19",
    // 20: CHEVRON_DOWN
    "M5 9L12 16L19 9",
    // 21: STAR
    "M12 2L15.09 8.26L22 9.27L17 14.14L18.18 21.02L12 17.77L5.82 21.02L7 14.14L2 9.27L8.91 8.26Z",
    // 22: HEART
    "M12 21C12 21 3 15 3 8.5C3 5.5 5.4 3 8.3 3C10 3 11.4 3.9 12 5.1C12.6 3.9 14 3 15.7 3C18.6 3 21 5.5 21 8.5C21 15 12 21 12 21Z",
    // 23: BOLT
    "M13 2L4 14H11L10 22L20 10H13Z",
    // 24: LAYERS
    "M12 3L22 8.5L12 14L2 8.5ZM2 13L12 18.5L22 13M2 17.5L12 23L22 17.5",
    // 25: SLIDERS
    "M4 6H20M4 12H20M4 18H20M8 4V8M16 10V14M11 16V20",
    // 26: DOWNLOAD
    "M12 3V15M7 10L12 15L17 10M4 19H20",
    // 27: UPLOAD
    "M12 15V3M7 8L12 3L17 8M4 19H20",
    // 28: SUN
    "M12 8A4 4 0 1 0 12 16A4 4 0 1 0 12 8ZM12 2V5M12 19V22M2 12H5M19 12H22M4.9 4.9L7 7M17 17L19.1 19.1M19.1 4.9L17 7M7 17L4.9 19.1",
    // 29: MOON
    "M20 14.5A8.5 8.5 0 1 1 9.5 4A6.5 6.5 0 0 0 20 14.5Z",
    // 30: GRAPH
    "M5 17A2 2 0 1 0 5 21A2 2 0 1 0 5 17ZM19 3A2 2 0 1 0 19 7A2 2 0 1 0 19 3ZM19 17A2 2 0 1 0 19 21A2 2 0 1 0 19 17ZM7 18L17 6M7 19H17",
    // 31: SPARKLES
    "M12 2L14 9L21 11L14 13L12 20L10 13L3 11L10 9ZM19 3L19.8 5.2L22 6L19.8 6.8L19 9L18.2 6.8L16 6L18.2 5.2Z",
};

pub fn builtinIcon(icon_id: u32) ?[:0]const u8 {
    if (icon_id >= ICON_COUNT) return null;
    return BUILTIN_ICONS[icon_id];
}

// =========================================================================
// Internal Numeric & Scanning Helpers (Crash-Proof, Zero Heap)
// =========================================================================
inline fn isFinitePt(p: Point) bool {
    return math.isFinite(p.x) and math.isFinite(p.y);
}

inline fn clampFinite(v: f32, fallback: f32) f32 {
    return if (math.isFinite(v)) v else fallback;
}

inline fn isWs(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == 0x0C;
}

inline fn isAsciiAlpha(c: u8) bool {
    return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z');
}

inline fn isDigit(c: u8) bool {
    return c >= '0' and c <= '9';
}

inline fn toLower(c: u8) u8 {
    return if (c >= 'A' and c <= 'Z') c + 32 else c;
}

fn eqlIgnoreCase(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |ca, cb| {
        if (toLower(ca) != toLower(cb)) return false;
    }
    return true;
}

const Scanner = struct {
    src: []const u8,
    pos: usize = 0,

    fn skipWsComma(self: *Scanner) void {
        while (self.pos < self.src.len) {
            const c = self.src[self.pos];
            if (isWs(c) or c == ',') {
                self.pos += 1;
            } else break;
        }
    }

    fn skipWs(self: *Scanner) void {
        while (self.pos < self.src.len and isWs(self.src[self.pos])) {
            self.pos += 1;
        }
    }

    fn peek(self: *const Scanner) ?u8 {
        if (self.pos >= self.src.len) return null;
        return self.src[self.pos];
    }

    const POW10_NEG = [19]f64{
        1.0,  1e-1,  1e-2,  1e-3,  1e-4,  1e-5,  1e-6,  1e-7,  1e-8,  1e-9,
        1e-10, 1e-11, 1e-12, 1e-13, 1e-14, 1e-15, 1e-16, 1e-17, 1e-18,
    };

    /// Parses SVG floating-point number strictly adhering to tight separators (`M10-5L20.5.5`, `1.2e-3`).
    fn parseNumber(self: *Scanner) ?f32 {
        self.skipWsComma();
        const src = self.src;
        var pos = self.pos;
        if (pos >= src.len) return null;

        const start = pos;
        var neg = false;
        if (src[pos] == '+') {
            pos += 1;
        } else if (src[pos] == '-') {
            neg = true;
            pos += 1;
        }

        // Fast integer mantissa accumulation (avoids FP multiply-add per digit!)
        var mant: u64 = 0;
        var sig_digits: u32 = 0;
        var extra_int_exp: i32 = 0;
        var has_digits = false;
        while (pos < src.len) {
            const d = src[pos] -% '0';
            if (d > 9) break;
            has_digits = true;
            if (sig_digits < 18) {
                mant = mant * 10 + d;
                if (mant != 0) sig_digits += 1;
            } else {
                extra_int_exp += 1;
            }
            pos += 1;
        }

        var frac_digits: i32 = 0;
        if (pos < src.len and src[pos] == '.') {
            pos += 1;
            while (pos < src.len) {
                const d = src[pos] -% '0';
                if (d > 9) break;
                has_digits = true;
                if (sig_digits < 18) {
                    mant = mant * 10 + d;
                    if (mant != 0) sig_digits += 1;
                    frac_digits += 1;
                }
                pos += 1;
            }
        }

        if (!has_digits) {
            self.pos = start;
            return null;
        }

        var total_exp: i32 = extra_int_exp - frac_digits;

        // Optional scientific exponent
        if (pos < src.len and (src[pos] == 'e' or src[pos] == 'E')) {
            const exp_save = pos;
            pos += 1;
            var exp_sign: i32 = 1;
            if (pos < src.len and src[pos] == '+') {
                pos += 1;
            } else if (pos < src.len and src[pos] == '-') {
                exp_sign = -1;
                pos += 1;
            }
            var exp_val: i32 = 0;
            var has_exp_digits = false;
            while (pos < src.len) {
                const d = src[pos] -% '0';
                if (d > 9) break;
                has_exp_digits = true;
                if (exp_val < 1000) exp_val = exp_val * 10 + @as(i32, d);
                pos += 1;
            }
            if (has_exp_digits) {
                total_exp += exp_sign * exp_val;
            } else {
                pos = exp_save;
            }
        }
        self.pos = pos;

        if (mant == 0) return 0.0;
        var val: f64 = @floatFromInt(mant);
        if (total_exp != 0) {
            if (total_exp > 0) {
                if (total_exp > 308) {
                    val = 1e20;
                } else {
                    val *= math.pow(f64, 10.0, @as(f64, @floatFromInt(total_exp)));
                }
            } else {
                const neg_e = -total_exp;
                if (neg_e <= 18) {
                    val *= POW10_NEG[@intCast(neg_e)];
                } else if (neg_e > 308) {
                    val = 0.0;
                } else {
                    val *= math.pow(f64, 10.0, @as(f64, @floatFromInt(total_exp)));
                }
            }
        }
        if (neg) val = -val;
        if (!math.isFinite(val)) return 0.0;
        return @floatCast(@max(-1e20, @min(1e20, val)));
    }

    /// Parses SVG arc single-digit flag ('0' or '1') which may be directly concatenated with next token.
    fn parseArcFlag(self: *Scanner) ?bool {
        self.skipWsComma();
        if (self.pos >= self.src.len) return null;
        const c = self.src[self.pos];
        if (c == '0') {
            self.pos += 1;
            return false;
        }
        if (c == '1') {
            self.pos += 1;
            return true;
        }
        return null;
    }

    fn startsNumber(self: *Scanner) bool {
        const saved = self.pos;
        self.skipWsComma();
        const res = if (self.pos < self.src.len) blk: {
            const c = self.src[self.pos];
            if (isDigit(c)) break :blk true;
            if (c == '.') {
                break :blk (self.pos + 1 < self.src.len and isDigit(self.src[self.pos + 1]));
            }
            if (c == '+' or c == '-') {
                if (self.pos + 1 < self.src.len) {
                    const n = self.src[self.pos + 1];
                    if (isDigit(n)) break :blk true;
                    if (n == '.' and self.pos + 2 < self.src.len and isDigit(self.src[self.pos + 2])) break :blk true;
                }
            }
            break :blk false;
        } else false;
        self.pos = saved;
        return res;
    }
};

// =========================================================================
// Path Builder + Adaptive Bezier & Elliptical Arc Flattening
// =========================================================================
const PathBuilder = struct {
    out_verts: []Point,
    out_subpaths: []Subpath,
    vert_count: u32 = 0,
    subpath_count: u32 = 0,
    in_subpath: bool = false,
    min_x: f32 = math.inf(f32),
    min_y: f32 = math.inf(f32),
    max_x: f32 = -math.inf(f32),
    max_y: f32 = -math.inf(f32),
    truncated: bool = false,
    tol: f32 = 0.25,

    fn beginSubpath(self: *PathBuilder, x: f32, y: f32) void {
        if (!math.isFinite(x) or !math.isFinite(y)) return;
        if (self.subpath_count >= self.out_subpaths.len) {
            self.truncated = true;
            self.in_subpath = false;
            return;
        }
        self.out_subpaths[self.subpath_count] = .{
            .vertex_offset = self.vert_count,
            .vertex_count = 0,
            .closed = false,
        };
        self.subpath_count += 1;
        self.in_subpath = true;
        self.pushPoint(x, y);
    }

    fn closeSubpath(self: *PathBuilder) void {
        if (!self.in_subpath or self.subpath_count == 0) return;
        self.out_subpaths[self.subpath_count - 1].closed = true;
        self.in_subpath = false;
    }

    inline fn ensureSubpath(self: *PathBuilder, x: f32, y: f32) void {
        if (!self.in_subpath) {
            self.beginSubpath(x, y);
        }
    }

    fn pushPoint(self: *PathBuilder, x: f32, y: f32) void {
        if (!math.isFinite(x) or !math.isFinite(y)) return;
        if (!self.in_subpath or self.subpath_count == 0) {
            self.beginSubpath(x, y);
            return;
        }
        const sp = &self.out_subpaths[self.subpath_count - 1];
        // Skip near-duplicate consecutive point
        if (sp.vertex_count > 0 and self.vert_count > 0) {
            const prev = self.out_verts[self.vert_count - 1];
            const dx = x - prev.x;
            const dy = y - prev.y;
            if (dx * dx + dy * dy < 1e-10) return;
        }
        if (self.vert_count >= self.out_verts.len) {
            self.truncated = true;
            return;
        }
        self.out_verts[self.vert_count] = .{ .x = x, .y = y };
        self.vert_count += 1;
        sp.vertex_count += 1;
        if (x < self.min_x) self.min_x = x;
        if (y < self.min_y) self.min_y = y;
        if (x > self.max_x) self.max_x = x;
        if (y > self.max_y) self.max_y = y;
    }

    fn flattenQuad(self: *PathBuilder, p0: Point, p1: Point, p2: Point, depth: u8) void {
        if (self.truncated) return;
        const mx = (p0.x + p2.x) * 0.5;
        const my = (p0.y + p2.y) * 0.5;
        const dx = p1.x - mx;
        const dy = p1.y - my;
        const thresh = self.tol * 2.0;
        if (depth >= 9 or (dx * dx + dy * dy) <= thresh * thresh) {
            self.pushPoint(p2.x, p2.y);
            return;
        }
        const q0 = Point{ .x = (p0.x + p1.x) * 0.5, .y = (p0.y + p1.y) * 0.5 };
        const q1 = Point{ .x = (p1.x + p2.x) * 0.5, .y = (p1.y + p2.y) * 0.5 };
        const mid = Point{ .x = (q0.x + q1.x) * 0.5, .y = (q0.y + q1.y) * 0.5 };
        self.flattenQuad(p0, q0, mid, depth + 1);
        self.flattenQuad(mid, q1, p2, depth + 1);
    }

    fn flattenCubic(self: *PathBuilder, p0: Point, p1: Point, p2: Point, p3: Point, depth: u8) void {
        if (self.truncated) return;
        // Convex-hull deviation test: distance of p1, p2 from 1/3 and 2/3 along chord p0->p3
        const ux = 3.0 * p1.x - 2.0 * p0.x - p3.x;
        const uy = 3.0 * p1.y - 2.0 * p0.y - p3.y;
        const vx = 3.0 * p2.x - p0.x - 2.0 * p3.x;
        const vy = 3.0 * p2.y - p0.y - 2.0 * p3.y;
        const max_d2 = @max(ux * ux + uy * uy, vx * vx + vy * vy);
        const limit = 16.0 * self.tol * self.tol;
        if (depth >= 9 or max_d2 <= limit) {
            self.pushPoint(p3.x, p3.y);
            return;
        }
        const m01 = Point{ .x = (p0.x + p1.x) * 0.5, .y = (p0.y + p1.y) * 0.5 };
        const m12 = Point{ .x = (p1.x + p2.x) * 0.5, .y = (p1.y + p2.y) * 0.5 };
        const m23 = Point{ .x = (p2.x + p3.x) * 0.5, .y = (p2.y + p3.y) * 0.5 };
        const m012 = Point{ .x = (m01.x + m12.x) * 0.5, .y = (m01.y + m12.y) * 0.5 };
        const m123 = Point{ .x = (m12.x + m23.x) * 0.5, .y = (m12.y + m23.y) * 0.5 };
        const mid = Point{ .x = (m012.x + m123.x) * 0.5, .y = (m012.y + m123.y) * 0.5 };
        self.flattenCubic(p0, m01, m012, mid, depth + 1);
        self.flattenCubic(mid, m123, m23, p3, depth + 1);
    }

    /// W3C SVG 1.1 F.6.5 / F.6.6 elliptical arc conversion with adaptive tessellation.
    fn flattenArc(
        self: *PathBuilder,
        x1: f32,
        y1: f32,
        rx_in: f32,
        ry_in: f32,
        x_rot_deg: f32,
        large_arc: bool,
        sweep: bool,
        x2: f32,
        y2: f32,
    ) void {
        if (self.truncated) return;
        if (!math.isFinite(x1) or !math.isFinite(y1) or !math.isFinite(x2) or !math.isFinite(y2)) return;
        const dx_tot = x2 - x1;
        const dy_tot = y2 - y1;
        if (dx_tot * dx_tot + dy_tot * dy_tot < 1e-10) return;

        var rx: f64 = @abs(@as(f64, rx_in));
        var ry: f64 = @abs(@as(f64, ry_in));
        if (!math.isFinite(rx) or !math.isFinite(ry) or rx < 1e-6 or ry < 1e-6) {
            self.pushPoint(x2, y2);
            return;
        }

        const phi: f64 = @as(f64, clampFinite(x_rot_deg, 0.0)) * (math.pi / 180.0);
        const cos_phi = @cos(phi);
        const sin_phi = @sin(phi);

        const dx2 = (@as(f64, x1) - @as(f64, x2)) * 0.5;
        const dy2 = (@as(f64, y1) - @as(f64, y2)) * 0.5;

        const x1p = cos_phi * dx2 + sin_phi * dy2;
        const y1p = -sin_phi * dx2 + cos_phi * dy2;

        // Scale radii up if too small to span endpoints
        const lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry);
        if (lambda > 1.0) {
            const s = @sqrt(lambda);
            rx *= s;
            ry *= s;
        }

        const rx2 = rx * rx;
        const ry2 = ry * ry;
        const x1p2 = x1p * x1p;
        const y1p2 = y1p * y1p;

        const denom = rx2 * y1p2 + ry2 * x1p2;
        if (denom < 1e-18) {
            self.pushPoint(x2, y2);
            return;
        }
        const num = @max(0.0, rx2 * ry2 - denom);
        var coef = @sqrt(num / denom);
        if (large_arc == sweep) coef = -coef;

        const cxp = coef * (rx * y1p / ry);
        const cyp = coef * -(ry * x1p / rx);

        const cx = cos_phi * cxp - sin_phi * cyp + (@as(f64, x1) + @as(f64, x2)) * 0.5;
        const cy = sin_phi * cxp + cos_phi * cyp + (@as(f64, y1) + @as(f64, y2)) * 0.5;

        const ux = (x1p - cxp) / rx;
        const uy = (y1p - cyp) / ry;
        const vx = (-x1p - cxp) / rx;
        const vy = (-y1p - cyp) / ry;

        const theta1 = vectorAngle(1.0, 0.0, ux, uy);
        var dtheta = vectorAngle(ux, uy, vx, vy);
        if (!sweep and dtheta > 0.0) {
            dtheta -= 2.0 * math.pi;
        } else if (sweep and dtheta < 0.0) {
            dtheta += 2.0 * math.pi;
        }

        const max_r = @max(rx, ry);
        const tol_d = @max(0.02, @as(f64, self.tol));
        const ratio = @max(-1.0, @min(1.0, 1.0 - tol_d / @max(max_r, tol_d)));
        const step_ang = @max(0.05, 2.0 * math.acos(ratio));
        const raw_segs = @ceil(@abs(dtheta) / step_ang);
        const segs: u32 = @intFromFloat(@max(2.0, @min(128.0, raw_segs)));

        var i: u32 = 1;
        while (i <= segs) : (i += 1) {
            if (i == segs) {
                self.pushPoint(x2, y2);
                break;
            }
            const t = @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(segs));
            const ang = theta1 + dtheta * t;
            const ca = @cos(ang);
            const sa = @sin(ang);
            const px = cx + cos_phi * rx * ca - sin_phi * ry * sa;
            const py = cy + sin_phi * rx * ca + cos_phi * ry * sa;
            self.pushPoint(@floatCast(px), @floatCast(py));
            if (self.truncated) break;
        }
    }

    fn finish(self: *const PathBuilder) PathResult {
        const has_pts = self.vert_count > 0;
        return .{
            .vertex_count = self.vert_count,
            .subpath_count = self.subpath_count,
            .min_x = if (has_pts and math.isFinite(self.min_x)) self.min_x else 0.0,
            .min_y = if (has_pts and math.isFinite(self.min_y)) self.min_y else 0.0,
            .max_x = if (has_pts and math.isFinite(self.max_x)) self.max_x else 0.0,
            .max_y = if (has_pts and math.isFinite(self.max_y)) self.max_y else 0.0,
            .truncated = self.truncated,
            .valid = has_pts,
        };
    }
};

fn vectorAngle(ux: f64, uy: f64, vx: f64, vy: f64) f64 {
    const dot = ux * vx + uy * vy;
    const len = @sqrt(@max(1e-18, (ux * ux + uy * uy) * (vx * vx + vy * vy)));
    const c = @max(-1.0, @min(1.0, dot / len));
    const ang = math.acos(c);
    return if (ux * vy - uy * vx < 0.0) -ang else ang;
}

/// Full zero-alloc SVG path `d` parser with adaptive flattening.
pub fn parsePath(
    d: []const u8,
    tolerance_in: f32,
    out_verts: []Point,
    out_subpaths: []Subpath,
) PathResult {
    if (d.len == 0 or out_verts.len == 0 or out_subpaths.len == 0) return .{};

    const tol = if (math.isFinite(tolerance_in) and tolerance_in > 1e-4)
        @min(tolerance_in, 100.0)
    else
        0.25;

    var builder = PathBuilder{
        .out_verts = out_verts,
        .out_subpaths = out_subpaths,
        .tol = tol,
    };

    var sc = Scanner{ .src = d };
    var cur_x: f32 = 0.0;
    var cur_y: f32 = 0.0;
    var start_x: f32 = 0.0;
    var start_y: f32 = 0.0;
    var last_ctrl_x: f32 = 0.0;
    var last_ctrl_y: f32 = 0.0;
    var prev_cmd: u8 = 0;
    var cmd: u8 = 0;

    while (sc.pos < sc.src.len) {
        const iter_start = sc.pos;
        sc.skipWsComma();
        if (sc.pos >= sc.src.len) break;

        const ch = sc.src[sc.pos];
        if (isAsciiAlpha(ch)) {
            cmd = ch;
            sc.pos += 1;
        } else if (cmd == 0) {
            // Malformed leading token before any command: advance safely
            sc.pos += 1;
            continue;
        }

        switch (cmd) {
            'M', 'm' => {
                const rel = (cmd == 'm');
                const x = sc.parseNumber() orelse {
                    cmd = 0;
                    if (sc.pos == iter_start) sc.pos += 1;
                    continue;
                };
                const y = sc.parseNumber() orelse {
                    cmd = 0;
                    continue;
                };
                if (rel) {
                    cur_x += x;
                    cur_y += y;
                } else {
                    cur_x = x;
                    cur_y = y;
                }
                start_x = cur_x;
                start_y = cur_y;
                builder.beginSubpath(cur_x, cur_y);
                prev_cmd = cmd;
                // Per SVG spec, subsequent coordinate pairs after M/m are implicit L/l
                cmd = if (rel) 'l' else 'L';
            },
            'L', 'l' => {
                const rel = (cmd == 'l');
                const x = sc.parseNumber() orelse {
                    cmd = 0;
                    if (sc.pos == iter_start) sc.pos += 1;
                    continue;
                };
                const y = sc.parseNumber() orelse {
                    cmd = 0;
                    continue;
                };
                builder.ensureSubpath(cur_x, cur_y);
                if (rel) {
                    cur_x += x;
                    cur_y += y;
                } else {
                    cur_x = x;
                    cur_y = y;
                }
                builder.pushPoint(cur_x, cur_y);
                prev_cmd = cmd;
            },
            'H', 'h' => {
                const rel = (cmd == 'h');
                const x = sc.parseNumber() orelse {
                    cmd = 0;
                    if (sc.pos == iter_start) sc.pos += 1;
                    continue;
                };
                builder.ensureSubpath(cur_x, cur_y);
                cur_x = if (rel) cur_x + x else x;
                builder.pushPoint(cur_x, cur_y);
                prev_cmd = cmd;
            },
            'V', 'v' => {
                const rel = (cmd == 'v');
                const y = sc.parseNumber() orelse {
                    cmd = 0;
                    if (sc.pos == iter_start) sc.pos += 1;
                    continue;
                };
                builder.ensureSubpath(cur_x, cur_y);
                cur_y = if (rel) cur_y + y else y;
                builder.pushPoint(cur_x, cur_y);
                prev_cmd = cmd;
            },
            'C', 'c' => {
                const rel = (cmd == 'c');
                const x1 = sc.parseNumber() orelse {
                    cmd = 0;
                    if (sc.pos == iter_start) sc.pos += 1;
                    continue;
                };
                const y1 = sc.parseNumber() orelse {
                    cmd = 0;
                    continue;
                };
                const x2 = sc.parseNumber() orelse {
                    cmd = 0;
                    continue;
                };
                const y2 = sc.parseNumber() orelse {
                    cmd = 0;
                    continue;
                };
                const x = sc.parseNumber() orelse {
                    cmd = 0;
                    continue;
                };
                const y = sc.parseNumber() orelse {
                    cmd = 0;
                    continue;
                };
                builder.ensureSubpath(cur_x, cur_y);
                const p0 = Point{ .x = cur_x, .y = cur_y };
                const p1 = Point{ .x = if (rel) cur_x + x1 else x1, .y = if (rel) cur_y + y1 else y1 };
                const p2 = Point{ .x = if (rel) cur_x + x2 else x2, .y = if (rel) cur_y + y2 else y2 };
                const p3 = Point{ .x = if (rel) cur_x + x else x, .y = if (rel) cur_y + y else y };
                builder.flattenCubic(p0, p1, p2, p3, 0);
                last_ctrl_x = p2.x;
                last_ctrl_y = p2.y;
                cur_x = p3.x;
                cur_y = p3.y;
                prev_cmd = cmd;
            },
            'S', 's' => {
                const rel = (cmd == 's');
                const x2 = sc.parseNumber() orelse {
                    cmd = 0;
                    if (sc.pos == iter_start) sc.pos += 1;
                    continue;
                };
                const y2 = sc.parseNumber() orelse {
                    cmd = 0;
                    continue;
                };
                const x = sc.parseNumber() orelse {
                    cmd = 0;
                    continue;
                };
                const y = sc.parseNumber() orelse {
                    cmd = 0;
                    continue;
                };
                builder.ensureSubpath(cur_x, cur_y);
                const p0 = Point{ .x = cur_x, .y = cur_y };
                const reflect = (prev_cmd == 'C' or prev_cmd == 'c' or prev_cmd == 'S' or prev_cmd == 's');
                const p1 = if (reflect)
                    Point{ .x = 2.0 * cur_x - last_ctrl_x, .y = 2.0 * cur_y - last_ctrl_y }
                else
                    p0;
                const p2 = Point{ .x = if (rel) cur_x + x2 else x2, .y = if (rel) cur_y + y2 else y2 };
                const p3 = Point{ .x = if (rel) cur_x + x else x, .y = if (rel) cur_y + y else y };
                builder.flattenCubic(p0, p1, p2, p3, 0);
                last_ctrl_x = p2.x;
                last_ctrl_y = p2.y;
                cur_x = p3.x;
                cur_y = p3.y;
                prev_cmd = cmd;
            },
            'Q', 'q' => {
                const rel = (cmd == 'q');
                const x1 = sc.parseNumber() orelse {
                    cmd = 0;
                    if (sc.pos == iter_start) sc.pos += 1;
                    continue;
                };
                const y1 = sc.parseNumber() orelse {
                    cmd = 0;
                    continue;
                };
                const x = sc.parseNumber() orelse {
                    cmd = 0;
                    continue;
                };
                const y = sc.parseNumber() orelse {
                    cmd = 0;
                    continue;
                };
                builder.ensureSubpath(cur_x, cur_y);
                const p0 = Point{ .x = cur_x, .y = cur_y };
                const p1 = Point{ .x = if (rel) cur_x + x1 else x1, .y = if (rel) cur_y + y1 else y1 };
                const p2 = Point{ .x = if (rel) cur_x + x else x, .y = if (rel) cur_y + y else y };
                builder.flattenQuad(p0, p1, p2, 0);
                last_ctrl_x = p1.x;
                last_ctrl_y = p1.y;
                cur_x = p2.x;
                cur_y = p2.y;
                prev_cmd = cmd;
            },
            'T', 't' => {
                const rel = (cmd == 't');
                const x = sc.parseNumber() orelse {
                    cmd = 0;
                    if (sc.pos == iter_start) sc.pos += 1;
                    continue;
                };
                const y = sc.parseNumber() orelse {
                    cmd = 0;
                    continue;
                };
                builder.ensureSubpath(cur_x, cur_y);
                const p0 = Point{ .x = cur_x, .y = cur_y };
                const reflect = (prev_cmd == 'Q' or prev_cmd == 'q' or prev_cmd == 'T' or prev_cmd == 't');
                const p1 = if (reflect)
                    Point{ .x = 2.0 * cur_x - last_ctrl_x, .y = 2.0 * cur_y - last_ctrl_y }
                else
                    p0;
                const p2 = Point{ .x = if (rel) cur_x + x else x, .y = if (rel) cur_y + y else y };
                builder.flattenQuad(p0, p1, p2, 0);
                last_ctrl_x = p1.x;
                last_ctrl_y = p1.y;
                cur_x = p2.x;
                cur_y = p2.y;
                prev_cmd = cmd;
            },
            'A', 'a' => {
                const rel = (cmd == 'a');
                const rx = sc.parseNumber() orelse {
                    cmd = 0;
                    if (sc.pos == iter_start) sc.pos += 1;
                    continue;
                };
                const ry = sc.parseNumber() orelse {
                    cmd = 0;
                    continue;
                };
                const rot = sc.parseNumber() orelse {
                    cmd = 0;
                    continue;
                };
                const large = sc.parseArcFlag() orelse {
                    cmd = 0;
                    continue;
                };
                const sweep = sc.parseArcFlag() orelse {
                    cmd = 0;
                    continue;
                };
                const x = sc.parseNumber() orelse {
                    cmd = 0;
                    continue;
                };
                const y = sc.parseNumber() orelse {
                    cmd = 0;
                    continue;
                };
                builder.ensureSubpath(cur_x, cur_y);
                const ex = if (rel) cur_x + x else x;
                const ey = if (rel) cur_y + y else y;
                builder.flattenArc(cur_x, cur_y, rx, ry, rot, large, sweep, ex, ey);
                cur_x = ex;
                cur_y = ey;
                prev_cmd = cmd;
            },
            'Z', 'z' => {
                builder.closeSubpath();
                cur_x = start_x;
                cur_y = start_y;
                prev_cmd = cmd;
                cmd = 0;
            },
            else => {
                // Unknown command letter: ignore safely
                cmd = 0;
                if (sc.pos == iter_start) sc.pos += 1;
            },
        }

        if (sc.pos == iter_start) sc.pos += 1;
    }

    return builder.finish();
}

// =========================================================================
// Mini-SVG XML Document Loader (Zero Heap, Bounded 64 Shapes)
// =========================================================================
fn hexDigit(c: u8) ?u8 {
    if (c >= '0' and c <= '9') return c - '0';
    if (c >= 'a' and c <= 'f') return c - 'a' + 10;
    if (c >= 'A' and c <= 'F') return c - 'A' + 10;
    return null;
}

const ParsedColor = struct {
    color: Color4 = .{},
    is_none: bool = false,
    valid: bool = false,
};

fn parseSvgColor(raw: []const u8) ParsedColor {
    var s = std.mem.trim(u8, raw, " \t\r\n");
    if (s.len == 0) return .{};
    if (eqlIgnoreCase(s, "none")) return .{ .is_none = true, .valid = true };
    if (eqlIgnoreCase(s, "transparent")) return .{ .color = .{ .r = 0, .g = 0, .b = 0, .a = 0 }, .valid = true };
    if (eqlIgnoreCase(s, "currentcolor")) return .{ .color = .{ .r = 1, .g = 1, .b = 1, .a = 1 }, .valid = true };

    if (s[0] == '#') {
        const hex = s[1..];
        if (hex.len == 3 or hex.len == 4) {
            const r = hexDigit(hex[0]) orelse return .{};
            const g = hexDigit(hex[1]) orelse return .{};
            const b = hexDigit(hex[2]) orelse return .{};
            const a: u8 = if (hex.len == 4) (hexDigit(hex[3]) orelse return .{}) else 15;
            return .{
                .color = .{
                    .r = @as(f32, @floatFromInt(r * 17)) / 255.0,
                    .g = @as(f32, @floatFromInt(g * 17)) / 255.0,
                    .b = @as(f32, @floatFromInt(b * 17)) / 255.0,
                    .a = @as(f32, @floatFromInt(a * 17)) / 255.0,
                },
                .valid = true,
            };
        }
        if (hex.len == 6 or hex.len == 8) {
            const r = ((hexDigit(hex[0]) orelse return .{}) << 4) | (hexDigit(hex[1]) orelse return .{});
            const g = ((hexDigit(hex[2]) orelse return .{}) << 4) | (hexDigit(hex[3]) orelse return .{});
            const b = ((hexDigit(hex[4]) orelse return .{}) << 4) | (hexDigit(hex[5]) orelse return .{});
            const a: u8 = if (hex.len == 8)
                (((hexDigit(hex[6]) orelse return .{}) << 4) | (hexDigit(hex[7]) orelse return .{}))
            else
                255;
            return .{
                .color = .{
                    .r = @as(f32, @floatFromInt(r)) / 255.0,
                    .g = @as(f32, @floatFromInt(g)) / 255.0,
                    .b = @as(f32, @floatFromInt(b)) / 255.0,
                    .a = @as(f32, @floatFromInt(a)) / 255.0,
                },
                .valid = true,
            };
        }
        return .{};
    }

    if (s.len >= 5 and (eqlIgnoreCase(s[0..4], "rgb(") or (s.len >= 6 and eqlIgnoreCase(s[0..5], "rgba(")))) {
        const open_idx = std.mem.indexOfScalar(u8, s, '(') orelse return .{};
        const close_idx = std.mem.lastIndexOfScalar(u8, s, ')') orelse s.len;
        if (close_idx <= open_idx + 1) return .{};
        var sc = Scanner{ .src = s[open_idx + 1 .. close_idx] };
        const rv = sc.parseNumber() orelse return .{};
        var r_norm = rv / 255.0;
        if (sc.pos < sc.src.len and sc.src[sc.pos] == '%') {
            r_norm = rv / 100.0;
            sc.pos += 1;
        }
        const gv = sc.parseNumber() orelse return .{};
        var g_norm = gv / 255.0;
        if (sc.pos < sc.src.len and sc.src[sc.pos] == '%') {
            g_norm = gv / 100.0;
            sc.pos += 1;
        }
        const bv = sc.parseNumber() orelse return .{};
        var b_norm = bv / 255.0;
        if (sc.pos < sc.src.len and sc.src[sc.pos] == '%') {
            b_norm = bv / 100.0;
            sc.pos += 1;
        }
        // Optional '/' before alpha in CSS4 rgb() + optional percentage alpha
        sc.skipWsComma();
        if (sc.pos < sc.src.len and sc.src[sc.pos] == '/') sc.pos += 1;
        var av = sc.parseNumber() orelse 1.0;
        if (sc.pos < sc.src.len and sc.src[sc.pos] == '%') {
            av /= 100.0;
            sc.pos += 1;
        }
        return .{
            .color = .{
                .r = @max(0.0, @min(1.0, r_norm)),
                .g = @max(0.0, @min(1.0, g_norm)),
                .b = @max(0.0, @min(1.0, b_norm)),
                .a = @max(0.0, @min(1.0, av)),
            },
            .valid = true,
        };
    }

    const NamedColor = struct { name: []const u8, r: u8, g: u8, b: u8 };
    const palette = [_]NamedColor{
        .{ .name = "black", .r = 0, .g = 0, .b = 0 },
        .{ .name = "white", .r = 255, .g = 255, .b = 255 },
        .{ .name = "red", .r = 255, .g = 0, .b = 0 },
        .{ .name = "green", .r = 0, .g = 128, .b = 0 },
        .{ .name = "lime", .r = 0, .g = 255, .b = 0 },
        .{ .name = "blue", .r = 0, .g = 0, .b = 255 },
        .{ .name = "yellow", .r = 255, .g = 255, .b = 0 },
        .{ .name = "cyan", .r = 0, .g = 255, .b = 255 },
        .{ .name = "aqua", .r = 0, .g = 255, .b = 255 },
        .{ .name = "magenta", .r = 255, .g = 0, .b = 255 },
        .{ .name = "fuchsia", .r = 255, .g = 0, .b = 255 },
        .{ .name = "orange", .r = 255, .g = 165, .b = 0 },
        .{ .name = "purple", .r = 128, .g = 0, .b = 128 },
        .{ .name = "gray", .r = 128, .g = 128, .b = 128 },
        .{ .name = "grey", .r = 128, .g = 128, .b = 128 },
        .{ .name = "silver", .r = 192, .g = 192, .b = 192 },
        .{ .name = "navy", .r = 0, .g = 0, .b = 128 },
        .{ .name = "teal", .r = 0, .g = 128, .b = 128 },
        .{ .name = "maroon", .r = 128, .g = 0, .b = 0 },
        .{ .name = "olive", .r = 128, .g = 128, .b = 0 },
        .{ .name = "pink", .r = 255, .g = 192, .b = 203 },
        .{ .name = "gold", .r = 255, .g = 215, .b = 0 },
        .{ .name = "coral", .r = 255, .g = 127, .b = 80 },
        .{ .name = "crimson", .r = 220, .g = 20, .b = 60 },
        .{ .name = "indigo", .r = 75, .g = 0, .b = 130 },
        .{ .name = "violet", .r = 238, .g = 130, .b = 238 },
        .{ .name = "tomato", .r = 255, .g = 99, .b = 71 },
        .{ .name = "steelblue", .r = 70, .g = 130, .b = 180 },
        .{ .name = "slategray", .r = 112, .g = 128, .b = 144 },
    };

    for (palette) |nc| {
        if (eqlIgnoreCase(s, nc.name)) {
            return .{
                .color = .{
                    .r = @as(f32, @floatFromInt(nc.r)) / 255.0,
                    .g = @as(f32, @floatFromInt(nc.g)) / 255.0,
                    .b = @as(f32, @floatFromInt(nc.b)) / 255.0,
                    .a = 1.0,
                },
                .valid = true,
            };
        }
    }
    return .{};
}

fn parseFirstFloat(s: []const u8) ?f32 {
    var sc = Scanner{ .src = s };
    return sc.parseNumber();
}

const GroupStyle = struct {
    fill: Color4 = .{ .r = 0, .g = 0, .b = 0, .a = 1 },
    stroke: Color4 = .{ .r = 0, .g = 0, .b = 0, .a = 0 },
    stroke_width: f32 = 1.0,
    opacity: f32 = 1.0,
    fill_opacity: f32 = 1.0,
    stroke_opacity: f32 = 1.0,
    has_fill: bool = true,
    has_stroke: bool = false,
};

const OpacityAccum = struct {
    local_opacity: f32 = 1.0,
    fill_opacity: f32 = 1.0,
    stroke_opacity: f32 = 1.0,
};

fn applyStyleAttr(shape: *Shape, style_str: []const u8, op_acc: *OpacityAccum) void {
    var it = std.mem.splitScalar(u8, style_str, ';');
    while (it.next()) |decl| {
        const colon = std.mem.indexOfScalar(u8, decl, ':') orelse continue;
        const key = std.mem.trim(u8, decl[0..colon], " \t\r\n");
        const val = std.mem.trim(u8, decl[colon + 1 ..], " \t\r\n");
        if (eqlIgnoreCase(key, "fill")) {
            const pc = parseSvgColor(val);
            if (pc.valid) {
                shape.has_fill = !pc.is_none;
                if (!pc.is_none) shape.fill = pc.color;
            }
        } else if (eqlIgnoreCase(key, "stroke")) {
            const pc = parseSvgColor(val);
            if (pc.valid) {
                shape.has_stroke = !pc.is_none;
                if (!pc.is_none) shape.stroke = pc.color;
            }
        } else if (eqlIgnoreCase(key, "stroke-width")) {
            if (parseFirstFloat(val)) |sw| shape.stroke_width = @max(0.0, sw);
        } else if (eqlIgnoreCase(key, "opacity")) {
            if (parseFirstFloat(val)) |op| op_acc.local_opacity = @max(0.0, @min(1.0, op));
        } else if (eqlIgnoreCase(key, "fill-opacity")) {
            if (parseFirstFloat(val)) |op| op_acc.fill_opacity = @max(0.0, @min(1.0, op));
        } else if (eqlIgnoreCase(key, "stroke-opacity")) {
            if (parseFirstFloat(val)) |op| op_acc.stroke_opacity = @max(0.0, @min(1.0, op));
        }
    }
}

fn applyGroupAttrs(gs: *GroupStyle, attrs: []const u8) void {
    var tmp_shape = Shape{
        .fill = gs.fill,
        .stroke = gs.stroke,
        .stroke_width = gs.stroke_width,
        .opacity = gs.opacity,
        .has_fill = gs.has_fill,
        .has_stroke = gs.has_stroke,
    };
    var op_acc = OpacityAccum{
        .local_opacity = 1.0,
        .fill_opacity = gs.fill_opacity,
        .stroke_opacity = gs.stroke_opacity,
    };
    var it = AttrIter{ .src = attrs };
    while (it.next()) |a| {
        if (eqlIgnoreCase(a.name, "fill")) {
            const pc = parseSvgColor(a.value);
            if (pc.valid) {
                tmp_shape.has_fill = !pc.is_none;
                if (!pc.is_none) tmp_shape.fill = pc.color;
            }
        } else if (eqlIgnoreCase(a.name, "stroke")) {
            const pc = parseSvgColor(a.value);
            if (pc.valid) {
                tmp_shape.has_stroke = !pc.is_none;
                if (!pc.is_none) tmp_shape.stroke = pc.color;
            }
        } else if (eqlIgnoreCase(a.name, "stroke-width")) {
            if (parseFirstFloat(a.value)) |sw| tmp_shape.stroke_width = @max(0.0, sw);
        } else if (eqlIgnoreCase(a.name, "opacity")) {
            if (parseFirstFloat(a.value)) |op| op_acc.local_opacity = @max(0.0, @min(1.0, op));
        } else if (eqlIgnoreCase(a.name, "fill-opacity")) {
            if (parseFirstFloat(a.value)) |op| op_acc.fill_opacity = @max(0.0, @min(1.0, op));
        } else if (eqlIgnoreCase(a.name, "stroke-opacity")) {
            if (parseFirstFloat(a.value)) |op| op_acc.stroke_opacity = @max(0.0, @min(1.0, op));
        } else if (eqlIgnoreCase(a.name, "style")) {
            applyStyleAttr(&tmp_shape, a.value, &op_acc);
        }
    }
    gs.fill = tmp_shape.fill;
    gs.stroke = tmp_shape.stroke;
    gs.stroke_width = tmp_shape.stroke_width;
    gs.opacity = @max(0.0, @min(1.0, gs.opacity * op_acc.local_opacity));
    gs.fill_opacity = op_acc.fill_opacity;
    gs.stroke_opacity = op_acc.stroke_opacity;
    gs.has_fill = tmp_shape.has_fill;
    gs.has_stroke = tmp_shape.has_stroke;
}

fn isSelfClosingAttrs(attrs: []const u8) bool {
    var end = attrs.len;
    while (end > 0 and isWs(attrs[end - 1])) : (end -= 1) {}
    return end > 0 and attrs[end - 1] == '/';
}

fn appendDocData(doc: *SvgDoc, data: []const u8) struct { off: u16, len: u16 } {
    if (data.len == 0) return .{ .off = @intCast(doc.path_data_len), .len = 0 };
    const avail = if (doc.path_data_len < PATH_BUF_CAP) PATH_BUF_CAP - doc.path_data_len else 0;
    if (avail <= 1) {
        doc.truncated = true;
        return .{ .off = @intCast(@min(doc.path_data_len, PATH_BUF_CAP)), .len = 0 };
    }
    const copy_len = @min(data.len, avail - 1);
    if (copy_len < data.len) doc.truncated = true;
    const off = doc.path_data_len;
    @memcpy(doc.path_data[off .. off + copy_len], data[0..copy_len]);
    doc.path_data[off + copy_len] = 0;
    doc.path_data_len = @intCast(off + copy_len + 1);
    return .{ .off = @intCast(off), .len = @intCast(copy_len) };
}

pub fn parseDoc(xml: []const u8, out_doc: *SvgDoc) bool {
    out_doc.* = .{};
    if (xml.len == 0) return false;

    var found_svg = false;
    var g_stack: [8]GroupStyle = undefined;
    g_stack[0] = .{};
    var g_depth: usize = 0;
    var g_overflow: usize = 0;

    var i: usize = 0;
    while (i < xml.len) {
        const lt = std.mem.indexOfScalarPos(u8, xml, i, '<') orelse break;
        i = lt + 1;
        if (i >= xml.len) break;

        // Skip comments <!-- ... -->
        if (i + 2 < xml.len and xml[i] == '!' and xml[i + 1] == '-' and xml[i + 2] == '-') {
            const end_c = std.mem.indexOfPos(u8, xml, i + 3, "-->") orelse break;
            i = end_c + 3;
            continue;
        }
        // Skip CDATA sections <![CDATA[ ... ]]>
        if (i + 8 <= xml.len and std.mem.eql(u8, xml[i .. i + 8], "![CDATA[")) {
            const end_cd = std.mem.indexOfPos(u8, xml, i + 8, "]]>") orelse break;
            i = end_cd + 3;
            continue;
        }
        // Handle closing tags </...> (pop <g> style stack on </g>)
        if (xml[i] == '/') {
            const gt = std.mem.indexOfScalarPos(u8, xml, i, '>') orelse break;
            const close_tag = std.mem.trim(u8, xml[i + 1 .. gt], " \t\r\n");
            if (eqlIgnoreCase(close_tag, "g")) {
                if (g_overflow > 0) {
                    g_overflow -= 1;
                } else if (g_depth > 0) {
                    g_depth -= 1;
                }
            }
            i = gt + 1;
            continue;
        }
        // Skip <?xml ...?>, <!DOCTYPE ...>
        if (xml[i] == '?' or xml[i] == '!') {
            const gt = std.mem.indexOfScalarPos(u8, xml, i, '>') orelse break;
            i = gt + 1;
            continue;
        }

        // Read tag name
        const tag_start = i;
        while (i < xml.len and !isWs(xml[i]) and xml[i] != '>' and xml[i] != '/') : (i += 1) {}
        const tag = xml[tag_start..i];

        // Find matching '>' respecting quoted attribute values
        var tag_end = i;
        var in_quote: u8 = 0;
        while (tag_end < xml.len) : (tag_end += 1) {
            const c = xml[tag_end];
            if (in_quote != 0) {
                if (c == in_quote) in_quote = 0;
            } else {
                if (c == '"' or c == '\'') {
                    in_quote = c;
                } else if (c == '>') {
                    break;
                }
            }
        }
        if (tag_end >= xml.len) break;
        const attrs = xml[i..tag_end];
        i = tag_end + 1;

        if (eqlIgnoreCase(tag, "svg")) {
            found_svg = true;
            parseSvgRootAttrs(out_doc, attrs);
            continue;
        }

        if (eqlIgnoreCase(tag, "g")) {
            if (!isSelfClosingAttrs(attrs)) {
                if (g_depth + 1 < g_stack.len) {
                    var child_gs = g_stack[g_depth];
                    applyGroupAttrs(&child_gs, attrs);
                    g_depth += 1;
                    g_stack[g_depth] = child_gs;
                } else {
                    g_overflow += 1;
                }
            }
            continue;
        }

        const kind_opt: ?ShapeKind = if (eqlIgnoreCase(tag, "path"))
            .path
        else if (eqlIgnoreCase(tag, "rect"))
            .rect
        else if (eqlIgnoreCase(tag, "circle"))
            .circle
        else if (eqlIgnoreCase(tag, "ellipse"))
            .ellipse
        else if (eqlIgnoreCase(tag, "line"))
            .line
        else if (eqlIgnoreCase(tag, "polyline"))
            .polyline
        else if (eqlIgnoreCase(tag, "polygon"))
            .polygon
        else
            null;

        if (kind_opt) |kind| {
            if (out_doc.shape_count >= MAX_SHAPES) {
                out_doc.truncated = true;
                continue;
            }
            const cur_g = g_stack[g_depth];
            var shape = Shape{
                .fill = cur_g.fill,
                .stroke = cur_g.stroke,
                .stroke_width = cur_g.stroke_width,
                .opacity = cur_g.opacity,
                .kind = @intFromEnum(kind),
                // Line defaults to no fill unless explicitly specified
                .has_fill = if (kind == .line) false else cur_g.has_fill,
                .has_stroke = cur_g.has_stroke,
            };
            parseShapeAttrs(out_doc, &shape, kind, attrs, cur_g.fill_opacity, cur_g.stroke_opacity);
            out_doc.shapes[out_doc.shape_count] = shape;
            out_doc.shape_count += 1;
        }
    }

    if (!out_doc.has_viewbox and out_doc.width > 0 and out_doc.height > 0) {
        out_doc.viewbox_w = out_doc.width;
        out_doc.viewbox_h = out_doc.height;
    }
    return found_svg or out_doc.shape_count > 0;
}

const AttrIter = struct {
    src: []const u8,
    pos: usize = 0,

    const Attr = struct { name: []const u8, value: []const u8 };

    fn next(self: *AttrIter) ?Attr {
        while (self.pos < self.src.len) {
            while (self.pos < self.src.len and (isWs(self.src[self.pos]) or self.src[self.pos] == '/')) {
                self.pos += 1;
            }
            if (self.pos >= self.src.len) return null;

            const name_start = self.pos;
            while (self.pos < self.src.len and !isWs(self.src[self.pos]) and self.src[self.pos] != '=' and self.src[self.pos] != '/') {
                self.pos += 1;
            }
            const name = self.src[name_start..self.pos];
            while (self.pos < self.src.len and isWs(self.src[self.pos])) self.pos += 1;
            if (self.pos >= self.src.len or self.src[self.pos] != '=') {
                continue;
            }
            self.pos += 1;
            while (self.pos < self.src.len and isWs(self.src[self.pos])) self.pos += 1;
            if (self.pos >= self.src.len) return null;

            const q = self.src[self.pos];
            if (q == '"' or q == '\'') {
                self.pos += 1;
                const val_start = self.pos;
                while (self.pos < self.src.len and self.src[self.pos] != q) self.pos += 1;
                const val = self.src[val_start..self.pos];
                if (self.pos < self.src.len) self.pos += 1;
                return .{ .name = name, .value = val };
            } else {
                const val_start = self.pos;
                while (self.pos < self.src.len and !isWs(self.src[self.pos]) and self.src[self.pos] != '/') self.pos += 1;
                return .{ .name = name, .value = self.src[val_start..self.pos] };
            }
        }
        return null;
    }
};

fn parseSvgRootAttrs(doc: *SvgDoc, attrs: []const u8) void {
    var it = AttrIter{ .src = attrs };
    while (it.next()) |a| {
        if (eqlIgnoreCase(a.name, "viewBox")) {
            var sc = Scanner{ .src = a.value };
            const vx = sc.parseNumber() orelse continue;
            const vy = sc.parseNumber() orelse continue;
            const vw = sc.parseNumber() orelse continue;
            const vh = sc.parseNumber() orelse continue;
            doc.viewbox_x = vx;
            doc.viewbox_y = vy;
            doc.viewbox_w = @max(0.0, vw);
            doc.viewbox_h = @max(0.0, vh);
            doc.has_viewbox = true;
        } else if (eqlIgnoreCase(a.name, "width")) {
            if (parseFirstFloat(a.value)) |w| doc.width = @max(0.0, w);
        } else if (eqlIgnoreCase(a.name, "height")) {
            if (parseFirstFloat(a.value)) |h| doc.height = @max(0.0, h);
        }
    }
}

fn parseShapeAttrs(doc: *SvgDoc, shape: *Shape, kind: ShapeKind, attrs: []const u8, inherited_fill_op: f32, inherited_stroke_op: f32) void {
    var it = AttrIter{ .src = attrs };
    var rx_set = false;
    var ry_set = false;
    var op_acc = OpacityAccum{
        .local_opacity = 1.0,
        .fill_opacity = inherited_fill_op,
        .stroke_opacity = inherited_stroke_op,
    };
    while (it.next()) |a| {
        if (eqlIgnoreCase(a.name, "fill")) {
            const pc = parseSvgColor(a.value);
            if (pc.valid) {
                shape.has_fill = !pc.is_none;
                if (!pc.is_none) shape.fill = pc.color;
            }
        } else if (eqlIgnoreCase(a.name, "stroke")) {
            const pc = parseSvgColor(a.value);
            if (pc.valid) {
                shape.has_stroke = !pc.is_none;
                if (!pc.is_none) shape.stroke = pc.color;
            }
        } else if (eqlIgnoreCase(a.name, "stroke-width")) {
            if (parseFirstFloat(a.value)) |sw| shape.stroke_width = @max(0.0, sw);
        } else if (eqlIgnoreCase(a.name, "opacity")) {
            if (parseFirstFloat(a.value)) |op| op_acc.local_opacity = @max(0.0, @min(1.0, op));
        } else if (eqlIgnoreCase(a.name, "fill-opacity")) {
            if (parseFirstFloat(a.value)) |op| op_acc.fill_opacity = @max(0.0, @min(1.0, op));
        } else if (eqlIgnoreCase(a.name, "stroke-opacity")) {
            if (parseFirstFloat(a.value)) |op| op_acc.stroke_opacity = @max(0.0, @min(1.0, op));
        } else if (eqlIgnoreCase(a.name, "style")) {
            applyStyleAttr(shape, a.value, &op_acc);
        } else if (kind == .path and eqlIgnoreCase(a.name, "d")) {
            const loc = appendDocData(doc, a.value);
            shape.data_offset = loc.off;
            shape.data_len = loc.len;
        } else if ((kind == .polyline or kind == .polygon) and eqlIgnoreCase(a.name, "points")) {
            const loc = appendDocData(doc, a.value);
            shape.data_offset = loc.off;
            shape.data_len = loc.len;
        } else if (kind == .rect) {
            if (eqlIgnoreCase(a.name, "x")) {
                if (parseFirstFloat(a.value)) |v| shape.params[0] = v;
            } else if (eqlIgnoreCase(a.name, "y")) {
                if (parseFirstFloat(a.value)) |v| shape.params[1] = v;
            } else if (eqlIgnoreCase(a.name, "width")) {
                if (parseFirstFloat(a.value)) |v| shape.params[2] = @max(0.0, v);
            } else if (eqlIgnoreCase(a.name, "height")) {
                if (parseFirstFloat(a.value)) |v| shape.params[3] = @max(0.0, v);
            } else if (eqlIgnoreCase(a.name, "rx")) {
                if (parseFirstFloat(a.value)) |v| {
                    shape.params[4] = @max(0.0, v);
                    rx_set = true;
                }
            } else if (eqlIgnoreCase(a.name, "ry")) {
                if (parseFirstFloat(a.value)) |v| {
                    shape.params[5] = @max(0.0, v);
                    ry_set = true;
                }
            }
        } else if (kind == .circle) {
            if (eqlIgnoreCase(a.name, "cx")) {
                if (parseFirstFloat(a.value)) |v| shape.params[0] = v;
            } else if (eqlIgnoreCase(a.name, "cy")) {
                if (parseFirstFloat(a.value)) |v| shape.params[1] = v;
            } else if (eqlIgnoreCase(a.name, "r")) {
                if (parseFirstFloat(a.value)) |v| shape.params[2] = @max(0.0, v);
            }
        } else if (kind == .ellipse) {
            if (eqlIgnoreCase(a.name, "cx")) {
                if (parseFirstFloat(a.value)) |v| shape.params[0] = v;
            } else if (eqlIgnoreCase(a.name, "cy")) {
                if (parseFirstFloat(a.value)) |v| shape.params[1] = v;
            } else if (eqlIgnoreCase(a.name, "rx")) {
                if (parseFirstFloat(a.value)) |v| shape.params[2] = @max(0.0, v);
            } else if (eqlIgnoreCase(a.name, "ry")) {
                if (parseFirstFloat(a.value)) |v| shape.params[3] = @max(0.0, v);
            }
        } else if (kind == .line) {
            if (eqlIgnoreCase(a.name, "x1")) {
                if (parseFirstFloat(a.value)) |v| shape.params[0] = v;
            } else if (eqlIgnoreCase(a.name, "y1")) {
                if (parseFirstFloat(a.value)) |v| shape.params[1] = v;
            } else if (eqlIgnoreCase(a.name, "x2")) {
                if (parseFirstFloat(a.value)) |v| shape.params[2] = v;
            } else if (eqlIgnoreCase(a.name, "y2")) {
                if (parseFirstFloat(a.value)) |v| shape.params[3] = v;
            }
        }
    }
    if (kind == .rect) {
        if (rx_set and !ry_set) shape.params[5] = shape.params[4];
        if (ry_set and !rx_set) shape.params[4] = shape.params[5];
    }
    shape.opacity = @max(0.0, @min(1.0, shape.opacity * op_acc.local_opacity));
    shape.fill.a = @max(0.0, @min(1.0, shape.fill.a * op_acc.fill_opacity));
    shape.stroke.a = @max(0.0, @min(1.0, shape.stroke.a * op_acc.stroke_opacity));
}

/// Flattens any shape from a parsed `SvgDoc` into vertex & subpath buffers.
pub fn shapeFlatten(
    doc: *const SvgDoc,
    shape_idx: u32,
    tolerance_in: f32,
    out_verts: []Point,
    out_subpaths: []Subpath,
) PathResult {
    if (shape_idx >= doc.shape_count or shape_idx >= MAX_SHAPES) return .{};
    if (out_verts.len == 0 or out_subpaths.len == 0) return .{};

    const s = doc.shapes[shape_idx];
    const tol = if (math.isFinite(tolerance_in) and tolerance_in > 1e-4) @min(tolerance_in, 100.0) else 0.25;

    if (s.kind == @intFromEnum(ShapeKind.path)) {
        const off: usize = s.data_offset;
        const len: usize = s.data_len;
        if (off > PATH_BUF_CAP or len > PATH_BUF_CAP - off) return .{};
        return parsePath(doc.path_data[off .. off + len], tol, out_verts, out_subpaths);
    }

    var builder = PathBuilder{
        .out_verts = out_verts,
        .out_subpaths = out_subpaths,
        .tol = tol,
    };

    switch (s.kind) {
        @intFromEnum(ShapeKind.rect) => {
            const x = clampFinite(s.params[0], 0);
            const y = clampFinite(s.params[1], 0);
            const w = @max(0.0, clampFinite(s.params[2], 0));
            const h = @max(0.0, clampFinite(s.params[3], 0));
            if (w <= 0 or h <= 0) return .{};
            const rx = @min(@max(0.0, clampFinite(s.params[4], 0)), w * 0.5);
            const ry = @min(@max(0.0, clampFinite(s.params[5], 0)), h * 0.5);
            if (rx < 1e-4 or ry < 1e-4) {
                builder.beginSubpath(x, y);
                builder.pushPoint(x + w, y);
                builder.pushPoint(x + w, y + h);
                builder.pushPoint(x, y + h);
                builder.closeSubpath();
            } else {
                builder.beginSubpath(x + rx, y);
                builder.pushPoint(x + w - rx, y);
                builder.flattenArc(x + w - rx, y, rx, ry, 0, false, true, x + w, y + ry);
                builder.pushPoint(x + w, y + h - ry);
                builder.flattenArc(x + w, y + h - ry, rx, ry, 0, false, true, x + w - rx, y + h);
                builder.pushPoint(x + rx, y + h);
                builder.flattenArc(x + rx, y + h, rx, ry, 0, false, true, x, y + h - ry);
                builder.pushPoint(x, y + ry);
                builder.flattenArc(x, y + ry, rx, ry, 0, false, true, x + rx, y);
                builder.closeSubpath();
            }
        },
        @intFromEnum(ShapeKind.circle), @intFromEnum(ShapeKind.ellipse) => {
            const cx = clampFinite(s.params[0], 0);
            const cy = clampFinite(s.params[1], 0);
            const rx = @max(0.0, clampFinite(s.params[2], 0));
            const ry = if (s.kind == @intFromEnum(ShapeKind.circle)) rx else @max(0.0, clampFinite(s.params[3], 0));
            if (rx <= 1e-5 or ry <= 1e-5) return .{};
            const max_r: f64 = @max(@as(f64, rx), @as(f64, ry));
            const tol_d: f64 = @max(0.02, @as(f64, tol));
            const cos_val = @max(-1.0, @min(1.0, 1.0 - tol_d / @max(max_r, tol_d)));
            const step_ang = @max(0.06, 2.0 * math.acos(cos_val));
            const segs: u32 = @intFromFloat(@max(8.0, @min(128.0, @ceil((2.0 * math.pi) / step_ang))));
            builder.beginSubpath(cx + rx, cy);
            var k: u32 = 1;
            while (k < segs) : (k += 1) {
                const ang = (2.0 * math.pi) * (@as(f64, @floatFromInt(k)) / @as(f64, @floatFromInt(segs)));
                builder.pushPoint(cx + rx * @as(f32, @floatCast(@cos(ang))), cy + ry * @as(f32, @floatCast(@sin(ang))));
            }
            builder.closeSubpath();
        },
        @intFromEnum(ShapeKind.line) => {
            builder.beginSubpath(clampFinite(s.params[0], 0), clampFinite(s.params[1], 0));
            builder.pushPoint(clampFinite(s.params[2], 0), clampFinite(s.params[3], 0));
        },
        @intFromEnum(ShapeKind.polyline), @intFromEnum(ShapeKind.polygon) => {
            const off: usize = s.data_offset;
            const len: usize = s.data_len;
            if (off > PATH_BUF_CAP or len > PATH_BUF_CAP - off) return .{};
            var sc = Scanner{ .src = doc.path_data[off .. off + len] };
            var first = true;
            while (sc.pos < sc.src.len) {
                const px = sc.parseNumber() orelse break;
                const py = sc.parseNumber() orelse break;
                if (first) {
                    builder.beginSubpath(px, py);
                    first = false;
                } else {
                    builder.pushPoint(px, py);
                }
            }
            if (s.kind == @intFromEnum(ShapeKind.polygon) and !first) {
                builder.closeSubpath();
            }
        },
        else => return .{},
    }

    return builder.finish();
}

// =========================================================================
// Ear-Clipping Polygon Triangulator (Concave, Degenerate & Self-Intersection Safe)
// =========================================================================
inline fn cross2D(a: Point, b: Point, c: Point) f64 {
    return (@as(f64, b.x) - @as(f64, a.x)) * (@as(f64, c.y) - @as(f64, a.y)) -
        (@as(f64, b.y) - @as(f64, a.y)) * (@as(f64, c.x) - @as(f64, a.x));
}

inline fn pointInTriangleCCW(p: Point, a: Point, b: Point, c: Point) bool {
    const c1 = cross2D(a, b, p);
    const c2 = cross2D(b, c, p);
    const c3 = cross2D(c, a, p);
    return c1 >= -1e-9 and c2 >= -1e-9 and c3 >= -1e-9;
}

inline fn ptsNearlyEqual(a: Point, b: Point) bool {
    const dx = a.x - b.x;
    const dy = a.y - b.y;
    return dx * dx + dy * dy < 1e-10;
}

pub fn triangulate(verts: []const Point, out_indices: []u32) u32 {
    if (verts.len < 3 or out_indices.len < 3) return 0;

    // Filter finite & consecutive duplicate vertices into compact u16 stack ring buffer (2 KiB)
    var ring: [MAX_TRIANGULATE_VERTS]u16 = undefined;
    var n: usize = 0;
    const scan_len = @min(verts.len, MAX_TRIANGULATE_VERTS);
    for (0..scan_len) |i| {
        const p = verts[i];
        if (!isFinitePt(p)) continue;
        if (n > 0 and ptsNearlyEqual(verts[ring[n - 1]], p)) continue;
        ring[n] = @intCast(i);
        n += 1;
    }
    while (n >= 2 and ptsNearlyEqual(verts[ring[0]], verts[ring[n - 1]])) {
        n -= 1;
    }
    if (n < 3) return 0;

    // Signed area (shoelace) to normalize working ring to CCW (> 0)
    var area2: f64 = 0.0;
    for (0..n) |i| {
        const a = verts[ring[i]];
        const b = verts[ring[(i + 1) % n]];
        area2 += @as(f64, a.x) * @as(f64, b.y) - @as(f64, b.x) * @as(f64, a.y);
    }
    if (@abs(area2) < 1e-10) return 0;

    if (area2 < 0.0) {
        var lo: usize = 0;
        var hi: usize = n - 1;
        while (lo < hi) {
            const tmp = ring[lo];
            ring[lo] = ring[hi];
            ring[hi] = tmp;
            lo += 1;
            hi -= 1;
        }
    }

    var out_count: u32 = 0;
    var guard: usize = 0;
    const max_iters = n * 4;

    while (n > 3 and guard < max_iters) : (guard += 1) {
        if (out_count + 3 > out_indices.len) break;

        var ear_found = false;
        for (0..n) |i| {
            const prev_i = if (i == 0) n - 1 else i - 1;
            const next_i = if (i + 1 == n) 0 else i + 1;

            const ia = ring[prev_i];
            const ib = ring[i];
            const ic = ring[next_i];
            const a = verts[ia];
            const b = verts[ib];
            const c = verts[ic];

            const cr = cross2D(a, b, c);
            if (cr <= 1e-9) continue; // Reflex or collinear

            // Tight AABB reject before pointInTriangleCCW (skips >90% of vertices in 4 compares!)
            const min_x = @min(a.x, @min(b.x, c.x)) - 1e-4;
            const max_x = @max(a.x, @max(b.x, c.x)) + 1e-4;
            const min_y = @min(a.y, @min(b.y, c.y)) - 1e-4;
            const max_y = @max(a.y, @max(b.y, c.y)) + 1e-4;

            var contains = false;
            for (0..n) |j| {
                if (j == prev_i or j == i or j == next_i) continue;
                const p = verts[ring[j]];
                if (p.x < min_x or p.x > max_x or p.y < min_y or p.y > max_y) continue;
                if (ptsNearlyEqual(p, a) or ptsNearlyEqual(p, b) or ptsNearlyEqual(p, c)) continue;
                if (pointInTriangleCCW(p, a, b, c)) {
                    contains = true;
                    break;
                }
            }
            if (contains) continue;

            // Valid ear found!
            out_indices[out_count] = ia;
            out_indices[out_count + 1] = ib;
            out_indices[out_count + 2] = ic;
            out_count += 3;

            // Remove vertex i from ring
            var k = i;
            while (k + 1 < n) : (k += 1) {
                ring[k] = ring[k + 1];
            }
            n -= 1;
            ear_found = true;
            break;
        }

        if (!ear_found) {
            // Fallback for collinear / degenerate / self-intersecting polygons:
            // First drop any collinear vertex without emitting a triangle; otherwise clip a convex (CCW) ear.
            var min_abs_idx: usize = 0;
            var min_abs_cr: f64 = math.inf(f64);
            var best_pos_idx: ?usize = null;
            var best_pos_cr: f64 = 0.0;
            for (0..n) |i| {
                const prev_i = if (i == 0) n - 1 else i - 1;
                const next_i = if (i + 1 == n) 0 else i + 1;
                const cr = cross2D(verts[ring[prev_i]], verts[ring[i]], verts[ring[next_i]]);
                const acr = @abs(cr);
                if (acr < min_abs_cr) {
                    min_abs_cr = acr;
                    min_abs_idx = i;
                }
                if (cr > 1e-7 and cr > best_pos_cr) {
                    best_pos_cr = cr;
                    best_pos_idx = i;
                }
            }

            var drop_idx: usize = min_abs_idx;
            if (min_abs_cr > 1e-7) {
                if (best_pos_idx) |pos_idx| {
                    drop_idx = pos_idx;
                    if (out_count + 3 <= out_indices.len) {
                        const prev_i = if (pos_idx == 0) n - 1 else pos_idx - 1;
                        const next_i = if (pos_idx + 1 == n) 0 else pos_idx + 1;
                        out_indices[out_count] = ring[prev_i];
                        out_indices[out_count + 1] = ring[pos_idx];
                        out_indices[out_count + 2] = ring[next_i];
                        out_count += 3;
                    }
                }
            }
            var k = drop_idx;
            while (k + 1 < n) : (k += 1) {
                ring[k] = ring[k + 1];
            }
            n -= 1;
        }
    }

    if (n == 3 and out_count + 3 <= out_indices.len) {
        const cr = cross2D(verts[ring[0]], verts[ring[1]], verts[ring[2]]);
        if (cr > 1e-10) {
            out_indices[out_count] = ring[0];
            out_indices[out_count + 1] = ring[1];
            out_indices[out_count + 2] = ring[2];
            out_count += 3;
        }
    }

    return out_count;
}

// =========================================================================
// Antialiased Stroke Tessellator (Miter/Bevel/Round Joins, Butt/Round/Square Caps)
// =========================================================================
const StrokeBuilder = struct {
    out_verts: []StrokeVertex,
    out_indices: []u32,
    vcount: u32 = 0,
    icount: u32 = 0,
    truncated: bool = false,

    fn addVert(self: *StrokeBuilder, x: f32, y: f32, aa: f32, dist: f32) ?u32 {
        if (self.vcount >= self.out_verts.len) {
            self.truncated = true;
            return null;
        }
        const idx = self.vcount;
        self.out_verts[idx] = .{ .x = x, .y = y, .aa = aa, .dist = dist };
        self.vcount += 1;
        return idx;
    }

    fn addTri(self: *StrokeBuilder, a: u32, b: u32, c: u32) void {
        if (self.icount + 3 > self.out_indices.len) {
            self.truncated = true;
            return;
        }
        self.out_indices[self.icount] = a;
        self.out_indices[self.icount + 1] = b;
        self.out_indices[self.icount + 2] = c;
        self.icount += 3;
    }

    fn addQuad(self: *StrokeBuilder, a: u32, b: u32, c: u32, d: u32) void {
        self.addTri(a, b, c);
        self.addTri(a, c, d);
    }

    /// Emits a solid segment quad + optional left/right AA feather bands (`aa = 0` outer, `1` inner).
    fn emitSegment(
        self: *StrokeBuilder,
        p0: Point,
        p1: Point,
        nx: f32,
        ny: f32,
        hw: f32,
        feather: f32,
        d0: f32,
        d1: f32,
    ) void {
        const l0 = self.addVert(p0.x + nx * hw, p0.y + ny * hw, 1.0, d0) orelse return;
        const r0 = self.addVert(p0.x - nx * hw, p0.y - ny * hw, 1.0, d0) orelse return;
        const l1 = self.addVert(p1.x + nx * hw, p1.y + ny * hw, 1.0, d1) orelse return;
        const r1 = self.addVert(p1.x - nx * hw, p1.y - ny * hw, 1.0, d1) orelse return;
        self.addQuad(l0, r0, r1, l1);

        if (feather > 1e-4) {
            const ow = hw + feather;
            const ol0 = self.addVert(p0.x + nx * ow, p0.y + ny * ow, 0.0, d0) orelse return;
            const ol1 = self.addVert(p1.x + nx * ow, p1.y + ny * ow, 0.0, d1) orelse return;
            self.addQuad(ol0, l0, l1, ol1);

            const or0 = self.addVert(p0.x - nx * ow, p0.y - ny * ow, 0.0, d0) orelse return;
            const or1 = self.addVert(p1.x - nx * ow, p1.y - ny * ow, 0.0, d1) orelse return;
            self.addQuad(r0, or0, or1, r1);
        }
    }

    /// Emits an arc fan around center `p` from angle `a0` to `a1` (delta `da`), with optional AA rim.
    fn emitArcFan(
        self: *StrokeBuilder,
        p: Point,
        a0: f32,
        da: f32,
        hw: f32,
        feather: f32,
        dist: f32,
    ) void {
        if (@abs(da) < 1e-4) return;
        const steps: u32 = @intFromFloat(@max(2.0, @min(16.0, @ceil(@abs(da) / 0.35))));
        const center = self.addVert(p.x, p.y, 1.0, dist) orelse return;
        const ow = hw + feather;
        const has_feather = feather > 1e-4;

        // 2D rotation recurrence: 2 trig calls total instead of 2*(steps+1)!
        const step_a = da / @as(f32, @floatFromInt(steps));
        const rot_c = @cos(step_a);
        const rot_s = @sin(step_a);
        var ca = @cos(a0);
        var sa = @sin(a0);

        var prev_in: u32 = 0;
        var prev_out: u32 = 0;
        var i: u32 = 0;
        while (i <= steps) : (i += 1) {
            const vi = self.addVert(p.x + ca * hw, p.y + sa * hw, 1.0, dist) orelse return;
            const vo = if (has_feather)
                (self.addVert(p.x + ca * ow, p.y + sa * ow, 0.0, dist) orelse return)
            else
                vi;
            if (i > 0) {
                self.addTri(center, prev_in, vi);
                if (has_feather) {
                    self.addQuad(prev_in, prev_out, vo, vi);
                }
            }
            prev_in = vi;
            prev_out = vo;
            const nca = ca * rot_c - sa * rot_s;
            const nsa = sa * rot_c + ca * rot_s;
            ca = nca;
            sa = nsa;
        }
    }

    fn emitJoin(
        self: *StrokeBuilder,
        p: Point,
        n0x: f32,
        n0y: f32,
        n1x: f32,
        n1y: f32,
        hw: f32,
        feather: f32,
        join_style: u32,
        miter_limit: f32,
        dist: f32,
    ) void {
        const cross = n0x * n1y - n0y * n1x;
        const dot = @max(-1.0, @min(1.0, n0x * n1x + n0y * n1y));
        if (dot > 0.9999) return; // Nearly straight

        // Determine outer side of the corner
        const sign: f32 = if (cross > 0.0) -1.0 else 1.0;
        const ox0 = n0x * sign;
        const oy0 = n0y * sign;
        const ox1 = n1x * sign;
        const oy1 = n1y * sign;

        if (join_style == @intFromEnum(LineJoin.round)) {
            const a0 = math.atan2(oy0, ox0);
            const a1 = math.atan2(oy1, ox1);
            var da = a1 - a0;
            while (da > math.pi) da -= 2.0 * math.pi;
            while (da < -math.pi) da += 2.0 * math.pi;
            self.emitArcFan(p, a0, da, hw, feather, dist);
            return;
        }

        if (join_style == @intFromEnum(LineJoin.miter)) {
            // Miter bisector length ratio = 1 / cos(theta/2) = sqrt(2 / (1 + dot))
            const half_cos2 = (1.0 + dot) * 0.5;
            if (half_cos2 > 1e-6) {
                const ratio = 1.0 / @sqrt(half_cos2);
                if (ratio <= miter_limit) {
                    const bx = ox0 + ox1;
                    const by = oy0 + oy1;
                    const blen = @sqrt(bx * bx + by * by);
                    if (blen > 1e-5) {
                        const ux = bx / blen;
                        const uy = by / blen;
                        const mlen = hw * ratio;
                        const vc = self.addVert(p.x, p.y, 1.0, dist) orelse return;
                        const v0 = self.addVert(p.x + ox0 * hw, p.y + oy0 * hw, 1.0, dist) orelse return;
                        const vm = self.addVert(p.x + ux * mlen, p.y + uy * mlen, 1.0, dist) orelse return;
                        const v1 = self.addVert(p.x + ox1 * hw, p.y + oy1 * hw, 1.0, dist) orelse return;
                        self.addTri(vc, v0, vm);
                        self.addTri(vc, vm, v1);
                        if (feather > 1e-4) {
                            const ow = hw + feather;
                            const omlen = ow * ratio;
                            const o0 = self.addVert(p.x + ox0 * ow, p.y + oy0 * ow, 0.0, dist) orelse return;
                            const om = self.addVert(p.x + ux * omlen, p.y + uy * omlen, 0.0, dist) orelse return;
                            const o1 = self.addVert(p.x + ox1 * ow, p.y + oy1 * ow, 0.0, dist) orelse return;
                            self.addQuad(v0, o0, om, vm);
                            self.addQuad(vm, om, o1, v1);
                        }
                        return;
                    }
                }
            }
            // Fall through to bevel when miter_limit exceeded
        }

        // Bevel join
        const vc = self.addVert(p.x, p.y, 1.0, dist) orelse return;
        const v0 = self.addVert(p.x + ox0 * hw, p.y + oy0 * hw, 1.0, dist) orelse return;
        const v1 = self.addVert(p.x + ox1 * hw, p.y + oy1 * hw, 1.0, dist) orelse return;
        self.addTri(vc, v0, v1);
        if (feather > 1e-4) {
            const ow = hw + feather;
            const o0 = self.addVert(p.x + ox0 * ow, p.y + oy0 * ow, 0.0, dist) orelse return;
            const o1 = self.addVert(p.x + ox1 * ow, p.y + oy1 * ow, 0.0, dist) orelse return;
            self.addQuad(v0, o0, o1, v1);
        }
    }

    fn emitCap(
        self: *StrokeBuilder,
        p: Point,
        tx: f32, // outward unit direction of cap
        ty: f32,
        nx: f32,
        ny: f32,
        hw: f32,
        feather: f32,
        cap_style: u32,
        dist: f32,
    ) void {
        if (cap_style == @intFromEnum(LineCap.round)) {
            const a0 = math.atan2(ny, nx);
            // Sweep pi radians around outward tangent (tx, ty)
            const cross_check = nx * ty - ny * tx;
            const da: f32 = if (cross_check >= 0.0) math.pi else -math.pi;
            self.emitArcFan(p, a0, da, hw, feather, dist);
            return;
        }

        if (cap_style == @intFromEnum(LineCap.square)) {
            const ext = Point{ .x = p.x + tx * hw, .y = p.y + ty * hw };
            self.emitSegment(p, ext, nx, ny, hw, feather, dist, dist + hw);
            if (feather > 1e-4) {
                const l0 = self.addVert(ext.x + nx * hw, ext.y + ny * hw, 1.0, dist + hw) orelse return;
                const r0 = self.addVert(ext.x - nx * hw, ext.y - ny * hw, 1.0, dist + hw) orelse return;
                const ol = self.addVert(ext.x + nx * (hw + feather) + tx * feather, ext.y + ny * (hw + feather) + ty * feather, 0.0, dist + hw) orelse return;
                const or_ = self.addVert(ext.x - nx * (hw + feather) + tx * feather, ext.y - ny * (hw + feather) + ty * feather, 0.0, dist + hw) orelse return;
                self.addQuad(l0, r0, or_, ol);
            }
            return;
        }

        // Butt cap: optional AA edge feather at tip
        if (feather > 1e-4) {
            const l0 = self.addVert(p.x + nx * hw, p.y + ny * hw, 1.0, dist) orelse return;
            const r0 = self.addVert(p.x - nx * hw, p.y - ny * hw, 1.0, dist) orelse return;
            const ol = self.addVert(p.x + nx * (hw + feather) + tx * feather, p.y + ny * (hw + feather) + ty * feather, 0.0, dist) orelse return;
            const or_ = self.addVert(p.x - nx * (hw + feather) + tx * feather, p.y - ny * (hw + feather) + ty * feather, 0.0, dist) orelse return;
            self.addQuad(l0, r0, or_, ol);
        }
    }
};

pub fn tessellateStroke(
    verts: []const Point,
    closed: bool,
    stroke_width: f32,
    join_style: u32,
    cap_style: u32,
    miter_limit_in: f32,
    aa_feather_in: f32,
    out_verts: []StrokeVertex,
    out_indices: []u32,
) StrokeResult {
    if (verts.len < 2 or out_verts.len == 0 or out_indices.len == 0) return .{};
    if (!math.isFinite(stroke_width) or stroke_width <= 0.0) return .{};

    const hw = stroke_width * 0.5;
    const miter_limit = if (math.isFinite(miter_limit_in) and miter_limit_in >= 1.0)
        @min(miter_limit_in, 64.0)
    else
        4.0;
    const feather = if (math.isFinite(aa_feather_in) and aa_feather_in > 0.0)
        @min(aa_feather_in, 8.0)
    else
        0.0;

    var sb = StrokeBuilder{
        .out_verts = out_verts,
        .out_indices = out_indices,
    };

    // Collect cleaned finite non-duplicate points into stack ring or stream in chunks
    // We iterate directly with tracked prev/first segments so arbitrary lengths work with 0 malloc!
    var has_first_seg = false;
    var first_p0 = Point{};
    var first_tx: f32 = 0.0;
    var first_ty: f32 = 0.0;
    var first_nx: f32 = 0.0;
    var first_ny: f32 = 0.0;

    var has_prev_seg = false;
    var prev_p = Point{};
    var prev_tx: f32 = 0.0;
    var prev_ty: f32 = 0.0;
    var prev_nx: f32 = 0.0;
    var prev_ny: f32 = 0.0;
    var cum_dist: f32 = 0.0;

    var anchor_set = false;
    var anchor_pt = Point{};

    for (verts) |p| {
        if (!isFinitePt(p)) continue;
        if (!anchor_set) {
            anchor_pt = p;
            prev_p = p;
            anchor_set = true;
            continue;
        }
        const dx64: f64 = @as(f64, p.x) - @as(f64, prev_p.x);
        const dy64: f64 = @as(f64, p.y) - @as(f64, prev_p.y);
        const seg_len64 = @sqrt(dx64 * dx64 + dy64 * dy64);
        if (!math.isFinite(seg_len64) or seg_len64 < 1e-5) continue;

        const tx: f32 = @floatCast(dx64 / seg_len64);
        const ty: f32 = @floatCast(dy64 / seg_len64);
        const nx = -ty;
        const ny = tx;
        const seg_len: f32 = if (seg_len64 <= math.floatMax(f32)) @floatCast(seg_len64) else math.floatMax(f32);

        if (!has_first_seg) {
            has_first_seg = true;
            first_p0 = prev_p;
            first_tx = tx;
            first_ty = ty;
            first_nx = nx;
            first_ny = ny;
        } else {
            sb.emitJoin(prev_p, prev_nx, prev_ny, nx, ny, hw, feather, join_style, miter_limit, cum_dist);
        }

        const next_dist = cum_dist + seg_len;
        sb.emitSegment(prev_p, p, nx, ny, hw, feather, cum_dist, next_dist);

        prev_p = p;
        prev_tx = tx;
        prev_ty = ty;
        prev_nx = nx;
        prev_ny = ny;
        cum_dist = next_dist;
        has_prev_seg = true;
        if (sb.truncated) break;
    }

    if (!has_first_seg) return .{};

    if (!sb.truncated) {
        if (closed) {
            const dx64: f64 = @as(f64, anchor_pt.x) - @as(f64, prev_p.x);
            const dy64: f64 = @as(f64, anchor_pt.y) - @as(f64, prev_p.y);
            const seg_len64 = @sqrt(dx64 * dx64 + dy64 * dy64);
            if (math.isFinite(seg_len64) and seg_len64 >= 1e-5) {
                const tx: f32 = @floatCast(dx64 / seg_len64);
                const ty: f32 = @floatCast(dy64 / seg_len64);
                const nx = -ty;
                const ny = tx;
                const seg_len: f32 = if (seg_len64 <= math.floatMax(f32)) @floatCast(seg_len64) else math.floatMax(f32);
                sb.emitJoin(prev_p, prev_nx, prev_ny, nx, ny, hw, feather, join_style, miter_limit, cum_dist);
                const next_dist = cum_dist + seg_len;
                sb.emitSegment(prev_p, anchor_pt, nx, ny, hw, feather, cum_dist, next_dist);
                sb.emitJoin(anchor_pt, nx, ny, first_nx, first_ny, hw, feather, join_style, miter_limit, next_dist);
            } else {
                sb.emitJoin(anchor_pt, prev_nx, prev_ny, first_nx, first_ny, hw, feather, join_style, miter_limit, cum_dist);
            }
        } else {
            // Start cap (outward direction is -first_t)
            sb.emitCap(first_p0, -first_tx, -first_ty, first_nx, first_ny, hw, feather, cap_style, 0.0);
            // End cap (outward direction is +prev_t)
            sb.emitCap(prev_p, prev_tx, prev_ty, prev_nx, prev_ny, hw, feather, cap_style, cum_dist);
        }
    }

    return .{
        .vertex_count = sb.vcount,
        .index_count = sb.icount,
        .truncated = sb.truncated,
    };
}

// =========================================================================
// C-ABI Exports (mf_svg.h)
// =========================================================================
export fn mf_svg_parse_path(
    d: ?[*]const u8,
    d_len: usize,
    tolerance: f32,
    out_verts: ?[*]Point,
    max_verts: u32,
    out_subpaths: ?[*]Subpath,
    max_subpaths: u32,
) PathResult {
    const dp = d orelse return .{};
    const vp = out_verts orelse return .{};
    const sp = out_subpaths orelse return .{};
    if (d_len == 0 or max_verts == 0 or max_subpaths == 0) return .{};
    return parsePath(dp[0..d_len], tolerance, vp[0..max_verts], sp[0..max_subpaths]);
}

export fn mf_svg_parse_doc(xml: ?[*]const u8, xml_len: usize, out_doc: ?*SvgDoc) bool {
    const doc = out_doc orelse return false;
    doc.* = .{};
    const xp = xml orelse return false;
    if (xml_len == 0) return false;
    return parseDoc(xp[0..xml_len], doc);
}

export fn mf_svg_shape_flatten(
    doc: ?*const SvgDoc,
    shape_idx: u32,
    tolerance: f32,
    out_verts: ?[*]Point,
    max_verts: u32,
    out_subpaths: ?[*]Subpath,
    max_subpaths: u32,
) PathResult {
    const d = doc orelse return .{};
    const vp = out_verts orelse return .{};
    const sp = out_subpaths orelse return .{};
    if (max_verts == 0 or max_subpaths == 0) return .{};
    return shapeFlatten(d, shape_idx, tolerance, vp[0..max_verts], sp[0..max_subpaths]);
}

export fn mf_svg_triangulate(
    verts: ?[*]const Point,
    vert_count: u32,
    out_indices: ?[*]u32,
    max_indices: u32,
) u32 {
    const vp = verts orelse return 0;
    const ip = out_indices orelse return 0;
    if (vert_count < 3 or max_indices < 3) return 0;
    return triangulate(vp[0..vert_count], ip[0..max_indices]);
}

export fn mf_svg_tessellate_stroke(
    verts: ?[*]const Point,
    vert_count: u32,
    closed: bool,
    stroke_width: f32,
    join_style: u32,
    cap_style: u32,
    miter_limit: f32,
    aa_feather: f32,
    out_verts: ?[*]StrokeVertex,
    max_verts: u32,
    out_indices: ?[*]u32,
    max_indices: u32,
) StrokeResult {
    const vp = verts orelse return .{};
    const ov = out_verts orelse return .{};
    const oi = out_indices orelse return .{};
    if (vert_count < 2 or max_verts == 0 or max_indices == 0) return .{};
    return tessellateStroke(
        vp[0..vert_count],
        closed,
        stroke_width,
        join_style,
        cap_style,
        miter_limit,
        aa_feather,
        ov[0..max_verts],
        oi[0..max_indices],
    );
}

export fn mf_svg_builtin_icon(icon_id: u32) ?[*:0]const u8 {
    const s = builtinIcon(icon_id) orelse return null;
    return s.ptr;
}

export fn mf_svg_doc_struct_size() usize {
    return @sizeOf(SvgDoc);
}

// =========================================================================
// Zig Native Unit Tests
// =========================================================================
test "SVG path parser handles all commands, tight separators, scientific notation & arc flags" {
    var verts: [512]Point = undefined;
    var sps: [16]Subpath = undefined;

    // Tight signs, implicit repeated L, chained decimals 20.5.5, scientific notation
    const res1 = parsePath("M10-5L20.5.5h5v-2.5e1z", 0.25, &verts, &sps);
    try std.testing.expect(res1.valid);
    try std.testing.expectEqual(@as(u32, 1), res1.subpath_count);
    try std.testing.expect(sps[0].closed);
    try std.testing.expectEqual(@as(u32, 4), res1.vertex_count);
    try std.testing.expectApproxEqAbs(@as(f32, 10.0), verts[0].x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, -5.0), verts[0].y, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 20.5), verts[1].x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), verts[1].y, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 25.5), verts[2].x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, -24.5), verts[3].y, 1e-4);

    // Cubic, smooth cubic, quadratic, smooth quadratic, and tightly-packed elliptical arc flags (`0110`)
    const res2 = parsePath("M0 0 C5 0 10 5 10 10 S15 20 20 20 Q25 20 30 10 T40 0 A5 5 0 0110 10", 0.2, &verts, &sps);
    try std.testing.expect(res2.valid);
    try std.testing.expect(res2.vertex_count > 12);
    try std.testing.expectApproxEqAbs(@as(f32, 10.0), verts[res2.vertex_count - 1].x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 10.0), verts[res2.vertex_count - 1].y, 1e-3);
}

test "SVG path parser is crash-proof against malformed, fuzz & truncated inputs" {
    var verts: [64]Point = undefined;
    var sps: [4]Subpath = undefined;

    const fuzz_cases = [_][]const u8{
        "",
        "   ,,,   ",
        "M",
        "M 10",
        "M NaN Inf L -Inf 1e99999 C 1 2 3",
        "A 0 0 0 2 3 10 10",
        "!!!@@@###$$$%%%^^^&&&***((()))",
        "M0 0 L1e300 1e300 C1e200 -1e200 1e200 1e200 0 0 Z Z Z",
        "m1 1 c1 2 3 4 5 6 s1 2 3 4 q1 2 3 4 t1 2 a5 5 0 01 2 3",
    };

    for (fuzz_cases) |fc| {
        const res = parsePath(fc, 0.25, &verts, &sps);
        for (0..res.vertex_count) |i| {
            try std.testing.expect(isFinitePt(verts[i]));
        }
    }

    // Tiny buffer triggers clean truncation without panic
    var tiny_v: [4]Point = undefined;
    var tiny_s: [1]Subpath = undefined;
    const tr = parsePath("M0 0 C10 0 20 10 20 20 C20 30 10 40 0 40 Z", 0.05, &tiny_v, &tiny_s);
    try std.testing.expect(tr.truncated);
    try std.testing.expect(tr.vertex_count <= 4);
}

test "SVG XML document loader parses all primitives, viewBox & color formats" {
    const svg_xml =
        \\<?xml version="1.0"?>
        \\<!-- test comment -->
        \\<svg viewBox="0 0 100 80" width="100" height="80">
        \\  <rect x="4" y="6" width="40" height="20" rx="4" fill="#ff3300" stroke="navy" stroke-width="2" opacity="0.9"/>
        \\  <circle cx="50" cy="40" r="15" fill="rgb(10, 200, 100)" />
        \\  <ellipse cx="70" cy="20" rx="12" ry="6" fill="none" stroke="#00ff88aa" stroke-width="1.5"/>
        \\  <line x1="0" y1="0" x2="100" y2="80" stroke="crimson" stroke-width="3"/>
        \\  <polyline points="0,10 20,30 40,10" fill="none" stroke="gold"/>
        \\  <polygon points="10,10 30,10 20,30" style="fill: #123456; opacity: 0.5"/>
        \\  <path d="M2 2 L10 10 Z" fill="white"/>
        \\</svg>
    ;
    var doc: SvgDoc = undefined;
    try std.testing.expect(parseDoc(svg_xml, &doc));
    try std.testing.expect(doc.has_viewbox);
    try std.testing.expectApproxEqAbs(@as(f32, 100.0), doc.viewbox_w, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 80.0), doc.viewbox_h, 1e-4);
    try std.testing.expectEqual(@as(u32, 7), doc.shape_count);

    try std.testing.expectEqual(@intFromEnum(ShapeKind.rect), doc.shapes[0].kind);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), doc.shapes[0].fill.r, 1e-2);
    try std.testing.expect(doc.shapes[0].has_stroke);
    try std.testing.expectApproxEqAbs(@as(f32, 4.0), doc.shapes[0].params[4], 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 4.0), doc.shapes[0].params[5], 1e-4); // ry mirrors rx

    try std.testing.expect(!doc.shapes[2].has_fill); // fill="none"
    try std.testing.expect(doc.shapes[2].has_stroke);

    // Flatten every parsed shape cleanly
    var verts: [512]Point = undefined;
    var sps: [8]Subpath = undefined;
    for (0..doc.shape_count) |idx| {
        const fr = shapeFlatten(&doc, @intCast(idx), 0.25, &verts, &sps);
        try std.testing.expect(fr.valid);
        try std.testing.expect(fr.vertex_count >= 2);
    }
}

test "Ear-clipping triangulator handles concave L-shape, star, CW/CCW & degenerate inputs" {
    // Concave L-shape polygon (6 vertices -> 4 triangles = 12 indices, area = 100 - 36 = 64)
    const l_shape = [_]Point{
        .{ .x = 0, .y = 0 },
        .{ .x = 10, .y = 0 },
        .{ .x = 10, .y = 4 },
        .{ .x = 4, .y = 4 },
        .{ .x = 4, .y = 10 },
        .{ .x = 0, .y = 10 },
    };
    var idx: [64]u32 = undefined;
    const count = triangulate(&l_shape, &idx);
    try std.testing.expectEqual(@as(u32, 12), count);

    // Verify sum of triangle areas matches exact polygon area (64.0)
    var tri_area: f64 = 0.0;
    var i: usize = 0;
    while (i < count) : (i += 3) {
        const a = l_shape[idx[i]];
        const b = l_shape[idx[i + 1]];
        const c = l_shape[idx[i + 2]];
        tri_area += @abs(cross2D(a, b, c)) * 0.5;
    }
    try std.testing.expectApproxEqAbs(@as(f64, 64.0), tri_area, 1e-3);

    // Self-intersecting bowtie & collinear degenerate polygons never hang or panic
    const bowtie = [_]Point{
        .{ .x = 0, .y = 0 },
        .{ .x = 10, .y = 10 },
        .{ .x = 10, .y = 0 },
        .{ .x = 0, .y = 10 },
    };
    _ = triangulate(&bowtie, &idx);

    const collinear = [_]Point{
        .{ .x = 0, .y = 0 },
        .{ .x = 5, .y = 0 },
        .{ .x = 10, .y = 0 },
    };
    try std.testing.expectEqual(@as(u32, 0), triangulate(&collinear, &idx));
}

test "Antialiased stroke tessellator produces valid joins, caps & AA edges" {
    const poly = [_]Point{
        .{ .x = 0, .y = 0 },
        .{ .x = 20, .y = 0 },
        .{ .x = 20, .y = 20 },
        .{ .x = 5, .y = 15 },
    };
    var sv: [1024]StrokeVertex = undefined;
    var si: [2048]u32 = undefined;

    inline for (.{ LineJoin.miter, LineJoin.bevel, LineJoin.round }) |j| {
        inline for (.{ LineCap.butt, LineCap.round, LineCap.square }) |c| {
            const res = tessellateStroke(&poly, false, 4.0, @intFromEnum(j), @intFromEnum(c), 4.0, 1.0, &sv, &si);
            try std.testing.expect(!res.truncated);
            try std.testing.expect(res.vertex_count > 8);
            try std.testing.expect(res.index_count >= 12 and (res.index_count % 3 == 0));

            var saw_zero_aa = false;
            var saw_one_aa = false;
            for (0..res.vertex_count) |k| {
                try std.testing.expect(math.isFinite(sv[k].x) and math.isFinite(sv[k].y));
                if (sv[k].aa == 0.0) saw_zero_aa = true;
                if (sv[k].aa == 1.0) saw_one_aa = true;
            }
            try std.testing.expect(saw_zero_aa and saw_one_aa);
            for (0..res.index_count) |k| {
                try std.testing.expect(si[k] < res.vertex_count);
            }
        }
    }
}

test "All 32 built-in 24x24 UI vector icons parse cleanly within [0, 24] bounds" {
    var verts: [512]Point = undefined;
    var sps: [16]Subpath = undefined;

    for (0..ICON_COUNT) |id| {
        const path_str = builtinIcon(@intCast(id)) orelse unreachable;
        const res = parsePath(path_str, 0.25, &verts, &sps);
        try std.testing.expect(res.valid);
        try std.testing.expect(!res.truncated);
        try std.testing.expect(res.vertex_count >= 2);
        try std.testing.expect(res.min_x >= -0.5 and res.max_x <= 24.5);
        try std.testing.expect(res.min_y >= -0.5 and res.max_y <= 24.5);
    }
    try std.testing.expect(builtinIcon(ICON_COUNT) == null);
    try std.testing.expect(builtinIcon(9999) == null);
}

test "Regression: post-Z commands, 0e50, attr order, <g> inheritance, CDATA, CSS4 alpha & CCW fallback" {
    var verts: [256]Point = undefined;
    var sps: [8]Subpath = undefined;

    // 1. Command after Z starts new subpath at (start_x, start_y) without dropping origin
    const post_z = parsePath("M0 0 L10 0 L10 10 Z L20 20", 0.25, &verts, &sps);
    try std.testing.expect(post_z.valid);
    try std.testing.expectEqual(@as(u32, 2), post_z.subpath_count);
    try std.testing.expect(sps[0].closed);
    try std.testing.expect(!sps[1].closed);
    try std.testing.expectEqual(@as(u32, 2), sps[1].vertex_count);
    const sp1 = verts[sps[1].vertex_offset .. sps[1].vertex_offset + sps[1].vertex_count];
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), sp1[0].x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), sp1[0].y, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 20.0), sp1[1].x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 20.0), sp1[1].y, 1e-4);

    // 2. 0e50 must evaluate to 0.0 (not 1e20!)
    const zero_exp = parsePath("M0e50 -0e100 L1e-40 10000000000000000000000000000000000000000e-40", 0.25, &verts, &sps);
    try std.testing.expect(zero_exp.valid and zero_exp.vertex_count == 2);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), verts[0].x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), verts[0].y, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), verts[1].y, 1e-4);

    // 3. fill-opacity before fill, CSS4 % alpha, CDATA skipping, and <g> style inheritance
    const xml =
        \\<svg viewBox="0 0 100 100">
        \\  <![CDATA[<rect x="0" y="0" width="99" height="99"/>]]>
        \\  <g opacity="0.5" stroke="#00ff00" stroke-width="3">
        \\    <g opacity="0.5"/>
        \\    <rect x="0" y="0" width="10" height="10" fill-opacity="0.4" fill="#ff0000"/>
        \\  </g>
        \\  <circle cx="50" cy="50" r="10" fill="rgba(255, 0, 0, 50%)"/>
        \\</svg>
    ;
    var doc: SvgDoc = undefined;
    try std.testing.expect(parseDoc(xml, &doc));
    try std.testing.expectEqual(@as(u32, 2), doc.shape_count); // CDATA rect skipped!
    // Shape 0: inherited <g opacity="0.5"> + stroke, unaffected by self-closing <g/>, fill-opacity before fill
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), doc.shapes[0].opacity, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.4), doc.shapes[0].fill.a, 1e-4);
    try std.testing.expect(doc.shapes[0].has_stroke and doc.shapes[0].stroke.g > 0.99);
    try std.testing.expectApproxEqAbs(@as(f32, 3.0), doc.shapes[0].stroke_width, 1e-4);
    // Shape 1: outside </g> (opacity back to 1.0) and CSS4 50% alpha
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), doc.shapes[1].opacity, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), doc.shapes[1].fill.a, 1e-4);

    // 4. Triangulator with collinear midpoint & degenerate fallback emits strictly positive-area CCW triangles
    const poly_col = [_]Point{
        .{ .x = 0, .y = 0 },
        .{ .x = 5, .y = 0 },
        .{ .x = 10, .y = 0 },
        .{ .x = 10, .y = 10 },
        .{ .x = 0, .y = 10 },
    };
    var idx: [32]u32 = undefined;
    const tn = triangulate(&poly_col, &idx);
    try std.testing.expectEqual(@as(u32, 9), tn);
    var ti: usize = 0;
    var area_sum: f64 = 0.0;
    while (ti < tn) : (ti += 3) {
        const cr = cross2D(poly_col[idx[ti]], poly_col[idx[ti + 1]], poly_col[idx[ti + 2]]);
        try std.testing.expect(cr > 0.0);
        area_sum += cr * 0.5;
    }
    try std.testing.expectApproxEqAbs(@as(f64, 100.0), area_sum, 1e-4);

    // Self-intersecting star/pinch fallback also emits only positive-area CCW triangles
    const pinch = [_]Point{
        .{ .x = 0, .y = 0 },
        .{ .x = 10, .y = 0 },
        .{ .x = 2, .y = 2 },
        .{ .x = 10, .y = 10 },
        .{ .x = 0, .y = 10 },
        .{ .x = 8, .y = 2 },
    };
    const pn = triangulate(&pinch, &idx);
    var pi: usize = 0;
    while (pi < pn) : (pi += 3) {
        try std.testing.expect(cross2D(pinch[idx[pi]], pinch[idx[pi + 1]], pinch[idx[pi + 2]]) > 0.0);
    }

    // 5. Huge finite coordinates in tessellateStroke never overflow dx*dx+dy*dy to +inf/NaN
    const huge = [_]Point{ .{ .x = 0, .y = 0 }, .{ .x = 1e20, .y = 1e20 } };
    var sv: [64]StrokeVertex = undefined;
    var si: [128]u32 = undefined;
    const sr = tessellateStroke(&huge, false, 4.0, @intFromEnum(LineJoin.miter), @intFromEnum(LineCap.butt), 4.0, 1.0, &sv, &si);
    try std.testing.expect(sr.vertex_count >= 4 and sr.index_count >= 6);
    for (0..sr.vertex_count) |k| {
        try std.testing.expect(math.isFinite(sv[k].x) and math.isFinite(sv[k].y));
    }
}
