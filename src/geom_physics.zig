const std = @import("std");
const math = std.math;
const layout = @import("layout.zig");

pub const Rect = layout.Rect;

pub const Vec2 = extern struct {
    x: f32 = 0.0,
    y: f32 = 0.0,
};

// =========================================================================
// 1. Exact-Sign Adaptive f64 Orientation Predicate (Shewchuk 1997)
// =========================================================================

const SplitPair = struct {
    hi: f64,
    lo: f64,
};

inline fn twoSum(a: f64, b: f64) SplitPair {
    const x = a + b;
    const bvirt = x - a;
    const avirt = x - bvirt;
    const bround = b - bvirt;
    const around = a - avirt;
    return .{ .hi = x, .lo = around + bround };
}

inline fn twoDiff(a: f64, b: f64) SplitPair {
    const x = a - b;
    const bvirt = a - x;
    const avirt = x + bvirt;
    const bround = bvirt - b;
    const around = a - avirt;
    return .{ .hi = x, .lo = around + bround };
}

inline fn twoProduct(a: f64, b: f64) SplitPair {
    const p = a * b;
    const err = @mulAdd(f64, a, b, -p);
    return .{ .hi = p, .lo = err };
}

inline fn twoTwoDiff(a1: f64, a0: f64, b1: f64, b0: f64) [4]f64 {
    // Exact Shewchuk Two_Two_Diff(a1, a0, b1, b0) -> non-overlapping 4-term expansion [x0, x1, x2, x3]
    const d0 = twoDiff(a0, b0);
    const d1 = twoSum(a1, d0.hi);
    const d2 = twoDiff(d1.lo, b1);
    const d3 = twoSum(d1.hi, d2.hi);
    return .{ d0.lo, d2.lo, d3.lo, d3.hi };
}

fn fastExpansionSumZeroElim(e: []const f64, f: []const f64, h: []f64) usize {
    if (e.len == 0) {
        var n: usize = 0;
        for (f) |v| {
            if (v != 0.0) {
                h[n] = v;
                n += 1;
            }
        }
        return n;
    }
    if (f.len == 0) {
        var n: usize = 0;
        for (e) |v| {
            if (v != 0.0) {
                h[n] = v;
                n += 1;
            }
        }
        return n;
    }

    var ei: usize = 0;
    var fi: usize = 0;
    var enow = e[0];
    var fnow = f[0];
    var q: f64 = 0.0;

    if ((fnow > enow) == (fnow > -enow)) {
        q = enow;
        ei += 1;
        if (ei < e.len) enow = e[ei];
    } else {
        q = fnow;
        fi += 1;
        if (fi < f.len) fnow = f[fi];
    }

    var h_idx: usize = 0;
    if (ei < e.len and fi < f.len) {
        var hh: f64 = 0.0;
        if ((fnow > enow) == (fnow > -enow)) {
            const s = twoSum(enow, q);
            q = s.hi;
            hh = s.lo;
            ei += 1;
            if (ei < e.len) enow = e[ei];
        } else {
            const s = twoSum(fnow, q);
            q = s.hi;
            hh = s.lo;
            fi += 1;
            if (fi < f.len) fnow = f[fi];
        }
        if (hh != 0.0) {
            h[h_idx] = hh;
            h_idx += 1;
        }
        while (ei < e.len and fi < f.len) {
            if ((fnow > enow) == (fnow > -enow)) {
                const s = twoSum(q, enow);
                q = s.hi;
                hh = s.lo;
                ei += 1;
                if (ei < e.len) enow = e[ei];
            } else {
                const s = twoSum(q, fnow);
                q = s.hi;
                hh = s.lo;
                fi += 1;
                if (fi < f.len) fnow = f[fi];
            }
            if (hh != 0.0) {
                h[h_idx] = hh;
                h_idx += 1;
            }
        }
    }

    while (ei < e.len) {
        const s = twoSum(q, enow);
        q = s.hi;
        if (s.lo != 0.0) {
            h[h_idx] = s.lo;
            h_idx += 1;
        }
        ei += 1;
        if (ei < e.len) enow = e[ei];
    }
    while (fi < f.len) {
        const s = twoSum(q, fnow);
        q = s.hi;
        if (s.lo != 0.0) {
            h[h_idx] = s.lo;
            h_idx += 1;
        }
        fi += 1;
        if (fi < f.len) fnow = f[fi];
    }
    if (q != 0.0 or h_idx == 0) {
        h[h_idx] = q;
        h_idx += 1;
    }
    return h_idx;
}

/// Exact-sign 2D orientation predicate (Shewchuk fast filter + exact expansion fallback).
/// Returns > 0 if (a,b,c) is CCW, < 0 if CW, 0 if collinear or any coordinate is non-finite.
pub fn orient2d(ax: f64, ay: f64, bx: f64, by: f64, cx: f64, cy: f64) f64 {
    if (!math.isFinite(ax) or !math.isFinite(ay) or
        !math.isFinite(bx) or !math.isFinite(by) or
        !math.isFinite(cx) or !math.isFinite(cy))
    {
        return 0.0;
    }

    const detleft = (ax - cx) * (by - cy);
    const detright = (ay - cy) * (bx - cx);
    const det = detleft - detright;

    if (math.isFinite(detleft) and math.isFinite(detright) and math.isFinite(det)) {
        var detsum: f64 = 0.0;
        if (detleft > 0.0) {
            if (detright <= 0.0) return det;
            detsum = detleft + detright;
        } else if (detleft < 0.0) {
            if (detright >= 0.0) return det;
            detsum = -detleft - detright;
        } else {
            return det;
        }
        // Shewchuk ccwerrboundA = (3 + 16*eps) * eps, eps = 2^-53
        const errbound: f64 = 3.3306690738754716e-16 * detsum;
        if (det >= errbound or -det >= errbound) {
            return det;
        }
    }

    // Exact fallback via Shewchuk expansion arithmetic:
    // det = (ax*by - ay*bx) + (bx*cy - by*cx) + (cx*ay - cy*ax)
    // Scale down by power of 2 if extreme magnitudes could overflow f64 products.
    const max_coord = @max(@max(@abs(ax), @abs(ay)), @max(@max(@abs(bx), @abs(by)), @max(@abs(cx), @abs(cy))));
    var sax = ax;
    var say = ay;
    var sbx = bx;
    var sby = by;
    var scx = cx;
    var scy = cy;
    if (max_coord > 1.0e150) {
        const scale: f64 = 0x1.0p-520;
        sax *= scale;
        say *= scale;
        sbx *= scale;
        sby *= scale;
        scx *= scale;
        scy *= scale;
    } else if (max_coord > 0.0 and max_coord < 1.0e-150) {
        const scale: f64 = 0x1.0p+520;
        sax *= scale;
        say *= scale;
        sbx *= scale;
        sby *= scale;
        scx *= scale;
        scy *= scale;
    }

    const axby = twoProduct(sax, sby);
    const bxay = twoProduct(sbx, say);
    const ab = twoTwoDiff(axby.hi, axby.lo, bxay.hi, bxay.lo);

    const bxcy = twoProduct(sbx, scy);
    const cxby = twoProduct(scx, sby);
    const bc = twoTwoDiff(bxcy.hi, bxcy.lo, cxby.hi, cxby.lo);

    const cxay = twoProduct(scx, say);
    const axcy = twoProduct(sax, scy);
    const ca = twoTwoDiff(cxay.hi, cxay.lo, axcy.hi, axcy.lo);

    var ab_bc: [8]f64 = undefined;
    const ab_bc_len = fastExpansionSumZeroElim(&ab, &bc, &ab_bc);
    var total: [12]f64 = undefined;
    const total_len = fastExpansionSumZeroElim(ab_bc[0..ab_bc_len], &ca, &total);
    if (total_len == 0) return 0.0;
    const exact_val = total[total_len - 1];
    return if (math.isFinite(exact_val)) exact_val else 0.0;
}

inline fn pointOnSegment(px: f64, py: f64, ax: f64, ay: f64, bx: f64, by: f64) bool {
    if (orient2d(ax, ay, bx, by, px, py) != 0.0) return false;
    return px >= @min(ax, bx) and px <= @max(ax, bx) and
        py >= @min(ay, by) and py <= @max(ay, by);
}

/// Exact non-zero winding-number point-in-polygon test (inclusive of boundary edges).
pub fn pointInPoly(px: f32, py: f32, pts: []const Vec2) bool {
    if (pts.len < 3 or !math.isFinite(px) or !math.isFinite(py)) return false;
    const pxd: f64 = px;
    const pyd: f64 = py;
    var wn: i32 = 0;

    for (0..pts.len) |i| {
        const a = pts[i];
        const b = pts[if (i + 1 < pts.len) i + 1 else 0];
        if (!math.isFinite(a.x) or !math.isFinite(a.y) or !math.isFinite(b.x) or !math.isFinite(b.y)) {
            return false;
        }
        const ax: f64 = a.x;
        const ay: f64 = a.y;
        const bx: f64 = b.x;
        const by: f64 = b.y;

        if (pointOnSegment(pxd, pyd, ax, ay, bx, by)) return true;

        if (ay <= pyd) {
            if (by > pyd) {
                if (orient2d(ax, ay, bx, by, pxd, pyd) > 0.0) {
                    wn += 1;
                }
            }
        } else {
            if (by <= pyd) {
                if (orient2d(ax, ay, bx, by, pxd, pyd) < 0.0) {
                    wn -= 1;
                }
            }
        }
    }
    return wn != 0;
}

// =========================================================================
// 2. Andrew's Monotone Chain Convex Hull (O(N log N), Zero Heap)
// =========================================================================

inline fn vec2Less(a: Vec2, b: Vec2) bool {
    if (a.x != b.x) return a.x < b.x;
    return a.y < b.y;
}

fn siftDownVec2(buf: []Vec2, start_in: usize, end: usize) void {
    var root = start_in;
    while (true) {
        const left = root * 2 + 1;
        if (left >= end) break;
        var swap_idx = root;
        if (vec2Less(buf[swap_idx], buf[left])) {
            swap_idx = left;
        }
        const right = left + 1;
        if (right < end and vec2Less(buf[swap_idx], buf[right])) {
            swap_idx = right;
        }
        if (swap_idx == root) break;
        const tmp = buf[root];
        buf[root] = buf[swap_idx];
        buf[swap_idx] = tmp;
        root = swap_idx;
    }
}

fn heapSortVec2(buf: []Vec2) void {
    const n = buf.len;
    if (n <= 1) return;
    var i: usize = n / 2;
    while (i > 0) {
        i -= 1;
        siftDownVec2(buf, i, n);
    }
    var end: usize = n;
    while (end > 1) {
        end -= 1;
        const tmp = buf[0];
        buf[0] = buf[end];
        buf[end] = tmp;
        siftDownVec2(buf, 0, end);
    }
}

fn monotoneChainSorted(sorted: []const Vec2, out_buf: []Vec2) usize {
    if (sorted.len == 0) return 0;
    if (sorted.len == 1) {
        out_buf[0] = sorted[0];
        return 1;
    }
    var k: usize = 0;

    // Lower hull
    for (sorted) |p| {
        while (k >= 2) {
            const o = orient2d(out_buf[k - 2].x, out_buf[k - 2].y, out_buf[k - 1].x, out_buf[k - 1].y, p.x, p.y);
            if (o <= 0.0) {
                k -= 1;
            } else {
                break;
            }
        }
        out_buf[k] = p;
        k += 1;
    }

    // Upper hull
    const lower_k = k + 1;
    var i: usize = sorted.len - 1;
    while (i > 0) {
        i -= 1;
        const p = sorted[i];
        while (k >= lower_k) {
            const o = orient2d(out_buf[k - 2].x, out_buf[k - 2].y, out_buf[k - 1].x, out_buf[k - 1].y, p.x, p.y);
            if (o <= 0.0) {
                k -= 1;
            } else {
                break;
            }
        }
        out_buf[k] = p;
        k += 1;
    }

    return if (k > 1) k - 1 else k;
}

const HULL_SMALL_CAP: usize = 256;
const HULL_STACK_CAP: usize = 4096;

fn convexHullSmall(in_pts: []const Vec2, out_hull: []Vec2) usize {
    var work: [HULL_SMALL_CAP]Vec2 = undefined;
    var hull_tmp: [HULL_SMALL_CAP + 1]Vec2 = undefined;

    var wlen: usize = 0;
    for (in_pts) |p| {
        if (math.isFinite(p.x) and math.isFinite(p.y)) {
            work[wlen] = p;
            wlen += 1;
        }
    }
    if (wlen == 0) return 0;

    heapSortVec2(work[0..wlen]);

    var uniq: usize = 1;
    for (1..wlen) |j| {
        if (work[j].x != work[uniq - 1].x or work[j].y != work[uniq - 1].y) {
            work[uniq] = work[j];
            uniq += 1;
        }
    }

    const hull_len = monotoneChainSorted(work[0..uniq], hull_tmp[0..]);
    const to_write = @min(hull_len, out_hull.len);
    for (0..to_write) |i| {
        out_hull[i] = hull_tmp[i];
    }
    return to_write;
}

noinline fn convexHullLarge(in_pts: []const Vec2, out_hull: []Vec2) usize {
    var work: [HULL_STACK_CAP]Vec2 = undefined;
    var hull_tmp: [HULL_STACK_CAP + 1]Vec2 = undefined;

    var cur_hull_len: usize = 0;
    var idx: usize = 0;

    while (idx < in_pts.len) {
        // Seed work buffer with current accumulated hull (when chunking > HULL_STACK_CAP)
        var wlen: usize = 0;
        for (0..cur_hull_len) |j| {
            work[wlen] = hull_tmp[j];
            wlen += 1;
        }
        while (idx < in_pts.len and wlen < HULL_STACK_CAP) {
            const p = in_pts[idx];
            idx += 1;
            if (math.isFinite(p.x) and math.isFinite(p.y)) {
                work[wlen] = p;
                wlen += 1;
            }
        }
        if (wlen == 0) break;

        heapSortVec2(work[0..wlen]);

        // Deduplicate exact points
        var uniq: usize = 1;
        for (1..wlen) |j| {
            if (work[j].x != work[uniq - 1].x or work[j].y != work[uniq - 1].y) {
                work[uniq] = work[j];
                uniq += 1;
            }
        }

        cur_hull_len = monotoneChainSorted(work[0..uniq], hull_tmp[0..]);
        if (cur_hull_len >= HULL_STACK_CAP and idx < in_pts.len) {
            // Saturated stack hull capacity on degenerate >4096-vertex convex circle
            break;
        }
    }

    const to_write = @min(cur_hull_len, out_hull.len);
    for (0..to_write) |i| {
        out_hull[i] = hull_tmp[i];
    }
    return to_write;
}

/// Andrew's Monotone Chain O(N log N) convex hull, strictly zero heap allocations.
/// Uses a compact 4KB stack frame for <= 256 points (-93.7% stack) and chunks > 4096 points.
/// Supports in-place aliasing (in_pts and out_hull may overlap).
pub fn convexHull(in_pts: []const Vec2, out_hull: []Vec2) usize {
    if (in_pts.len == 0 or out_hull.len == 0) return 0;
    if (in_pts.len <= HULL_SMALL_CAP) {
        return convexHullSmall(in_pts, out_hull);
    }
    return convexHullLarge(in_pts, out_hull);
}

// =========================================================================
// 3. Iterative Stack-Based Ramer-Douglas-Peucker Simplification (Zero Heap)
// =========================================================================

inline fn pointToSegmentDistSq(px: f64, py: f64, ax: f64, ay: f64, bx: f64, by: f64) f64 {
    const abx = bx - ax;
    const aby = by - ay;
    const apx = px - ax;
    const apy = py - ay;
    const len_sq = abx * abx + aby * aby;
    if (len_sq <= 1e-24) {
        return apx * apx + apy * apy;
    }
    var t = (apx * abx + apy * aby) / len_sq;
    if (t < 0.0) t = 0.0 else if (t > 1.0) t = 1.0;
    const cx = ax + abx * t;
    const cy = ay + aby * t;
    const dx = px - cx;
    const dy = py - cy;
    return dx * dx + dy * dy;
}

const RdpRange = struct {
    start: usize,
    end: usize,
};

const RDP_BITSET_WORDS: usize = 256; // 16,384 points in 2 KB stack bitset
const RDP_BITSET_MAX: usize = RDP_BITSET_WORDS * 64;

inline fn bitsetSet(bits: *[RDP_BITSET_WORDS]u64, idx: usize) void {
    bits[idx >> 6] |= (@as(u64, 1) << @intCast(idx & 63));
}

inline fn bitsetGet(bits: *const [RDP_BITSET_WORDS]u64, idx: usize) bool {
    return (bits[idx >> 6] & (@as(u64, 1) << @intCast(idx & 63))) != 0;
}

/// Iterative stack-based Ramer-Douglas-Peucker simplification (zero recursion, zero heap).
/// Uses smaller-subrange-first push order so stack depth never exceeds ceil(log2(N)) <= 64.
pub fn simplifyRdp(in_pts: []const Vec2, epsilon: f32, out_pts: []Vec2) usize {
    if (in_pts.len == 0 or out_pts.len == 0) return 0;

    // Validate epsilon safely
    const eps_f64: f64 = if (math.isFinite(epsilon) and epsilon > 0.0) @floatCast(epsilon) else 0.0;
    const eps_sq: f64 = eps_f64 * eps_f64;

    // Handle single point or 2 points quickly
    if (in_pts.len == 1) {
        if (!math.isFinite(in_pts[0].x) or !math.isFinite(in_pts[0].y)) return 0;
        out_pts[0] = in_pts[0];
        return 1;
    }

    // Fast path for up to 16,384 points: O(log N) bounded stack + 2KB stack bitset.
    if (in_pts.len <= RDP_BITSET_MAX) {
        var keep: [RDP_BITSET_WORDS]u64 = @splat(0);
        var stack: [64]RdpRange = undefined;
        var sp: usize = 0;

        // Find first and last finite endpoints
        var first_valid: ?usize = null;
        var last_valid: usize = 0;
        for (0..in_pts.len) |i| {
            if (math.isFinite(in_pts[i].x) and math.isFinite(in_pts[i].y)) {
                if (first_valid == null) first_valid = i;
                last_valid = i;
            }
        }
        const first = first_valid orelse return 0;
        bitsetSet(&keep, first);
        bitsetSet(&keep, last_valid);

        if (last_valid > first + 1) {
            stack[sp] = .{ .start = first, .end = last_valid };
            sp += 1;
        }

        while (sp > 0) {
            sp -= 1;
            const seg = stack[sp];
            if (seg.end <= seg.start + 1) continue;

            const a = in_pts[seg.start];
            const b = in_pts[seg.end];
            const ax: f64 = a.x;
            const ay: f64 = a.y;
            const bx: f64 = b.x;
            const by: f64 = b.y;

            var max_d2: f64 = -1.0;
            var max_i: usize = seg.start;
            var i: usize = seg.start + 1;
            while (i < seg.end) : (i += 1) {
                const p = in_pts[i];
                if (!math.isFinite(p.x) or !math.isFinite(p.y)) continue;
                const d2 = pointToSegmentDistSq(p.x, p.y, ax, ay, bx, by);
                if (d2 > max_d2) {
                    max_d2 = d2;
                    max_i = i;
                }
            }

            if (max_d2 > eps_sq and max_i > seg.start and max_i < seg.end) {
                bitsetSet(&keep, max_i);
                const left_len = max_i - seg.start;
                const right_len = seg.end - max_i;
                // Push larger sub-range first so smaller is processed next -> max depth <= log2(N)
                if (left_len >= right_len) {
                    if (left_len > 1 and sp < stack.len) {
                        stack[sp] = .{ .start = seg.start, .end = max_i };
                        sp += 1;
                    }
                    if (right_len > 1 and sp < stack.len) {
                        stack[sp] = .{ .start = max_i, .end = seg.end };
                        sp += 1;
                    }
                } else {
                    if (right_len > 1 and sp < stack.len) {
                        stack[sp] = .{ .start = max_i, .end = seg.end };
                        sp += 1;
                    }
                    if (left_len > 1 and sp < stack.len) {
                        stack[sp] = .{ .start = seg.start, .end = max_i };
                        sp += 1;
                    }
                }
            }
        }

        // Write kept points in strictly ascending index order (safe even if in_pts == out_pts)
        var out_n: usize = 0;
        for (0..in_pts.len) |i| {
            if (bitsetGet(&keep, i)) {
                if (out_n >= out_pts.len) break;
                out_pts[out_n] = in_pts[i];
                out_n += 1;
            }
        }
        return out_n;
    }

    // Streaming window fallback for huge polylines (> 16,384 points), still strictly zero heap
    var out_n: usize = 0;
    var offset: usize = 0;
    while (offset < in_pts.len and out_n < out_pts.len) {
        const remaining = in_pts.len - offset;
        const chunk_len = @min(remaining, RDP_BITSET_MAX);
        const p0 = in_pts[offset];
        const overlaps_prev = out_n > 0 and
            math.isFinite(p0.x) and math.isFinite(p0.y) and
            out_pts[out_n - 1].x == p0.x and out_pts[out_n - 1].y == p0.y;
        const start_write = if (overlaps_prev) out_n - 1 else out_n;
        const written = simplifyRdp(in_pts[offset .. offset + chunk_len], epsilon, out_pts[start_write..]);
        if (written > 0) {
            out_n = start_write + written;
        }
        if (offset + chunk_len >= in_pts.len) break;
        offset += chunk_len - 1;
    }
    return out_n;
}

// =========================================================================
// 4. Analytic 2D SDFs & IQ Polynomial Smooth-Min Boolean Blending
// =========================================================================

pub fn sdfRoundedBox(px: f32, py: f32, half_w: f32, half_h: f32, radius: f32) f32 {
    if (!math.isFinite(px) or !math.isFinite(py) or
        !math.isFinite(half_w) or !math.isFinite(half_h) or !math.isFinite(radius))
    {
        return 0.0;
    }
    const bw = @max(0.0, half_w);
    const bh = @max(0.0, half_h);
    const r = @min(@max(0.0, radius), @min(bw, bh));
    const qx = @abs(px) - bw + r;
    const qy = @abs(py) - bh + r;
    const ox = @max(qx, 0.0);
    const oy = @max(qy, 0.0);
    const outside = @sqrt(ox * ox + oy * oy);
    const inside = @min(@max(qx, qy), 0.0);
    return outside + inside - r;
}

pub fn sdfSegment(px: f32, py: f32, ax: f32, ay: f32, bx: f32, by: f32) f32 {
    if (!math.isFinite(px) or !math.isFinite(py) or
        !math.isFinite(ax) or !math.isFinite(ay) or
        !math.isFinite(bx) or !math.isFinite(by))
    {
        return 0.0;
    }
    const pax = px - ax;
    const pay = py - ay;
    const bax = bx - ax;
    const bay = by - ay;
    const denom = bax * bax + bay * bay;
    const h: f32 = if (denom > 1e-12)
        @min(1.0, @max(0.0, (pax * bax + pay * bay) / denom))
    else
        0.0;
    const dx = pax - bax * h;
    const dy = pay - bay * h;
    return @sqrt(dx * dx + dy * dy);
}

/// Inigo Quilez quadratic polynomial smooth minimum (C1 continuous, symmetric).
pub fn sdfSmin(a: f32, b: f32, k: f32) f32 {
    if (!math.isFinite(a) or !math.isFinite(b)) return 0.0;
    if (!math.isFinite(k) or k <= 1e-6) return @min(a, b);
    const h = @max(k - @abs(a - b), 0.0) / k;
    return @min(a, b) - h * h * k * 0.25;
}

// =========================================================================
// 5. Flat Cache-Friendly Zero-Alloc 2D BVH (Up to 1024 Items)
// =========================================================================

pub const BVH_MAX_ITEMS: usize = 1024;
pub const BVH_MAX_NODES: usize = 2048;
const BVH_LEAF_SIZE: u32 = 4;

pub const BvhNode = extern struct {
    min_x: f32 = 0.0,
    min_y: f32 = 0.0,
    max_x: f32 = 0.0,
    max_y: f32 = 0.0,
    right_or_first: u32 = 0,
    count: u32 = 0,
};

pub const BvhItem = extern struct {
    min_x: f32 = 0.0,
    min_y: f32 = 0.0,
    max_x: f32 = 0.0,
    max_y: f32 = 0.0,
    id: u32 = 0,
};

pub const Bvh2D = extern struct {
    nodes: [BVH_MAX_NODES]BvhNode = undefined,
    items: [BVH_MAX_ITEMS]BvhItem = undefined,
    node_count: u32 = 0,
    item_count: u32 = 0,

    const NodeBounds = struct {
        min_x: f32,
        min_y: f32,
        max_x: f32,
        max_y: f32,
        cmin_x: f32,
        cmax_x: f32,
        cmin_y: f32,
        cmax_y: f32,
    };

    inline fn computeSliceBounds(items: []const BvhItem, start: u32, end: u32) NodeBounds {
        const it0 = items[start];
        var min_x = it0.min_x;
        var min_y = it0.min_y;
        var max_x = it0.max_x;
        var max_y = it0.max_y;
        var cmin_x = min_x + max_x;
        var cmax_x = cmin_x;
        var cmin_y = min_y + max_y;
        var cmax_y = cmin_y;
        var i: u32 = start + 1;
        while (i < end) : (i += 1) {
            const it = items[i];
            min_x = @min(min_x, it.min_x);
            min_y = @min(min_y, it.min_y);
            max_x = @max(max_x, it.max_x);
            max_y = @max(max_y, it.max_y);
            const cx2 = it.min_x + it.max_x;
            const cy2 = it.min_y + it.max_y;
            cmin_x = @min(cmin_x, cx2);
            cmax_x = @max(cmax_x, cx2);
            cmin_y = @min(cmin_y, cy2);
            cmax_y = @max(cmax_y, cy2);
        }
        return .{
            .min_x = min_x,
            .min_y = min_y,
            .max_x = max_x,
            .max_y = max_y,
            .cmin_x = cmin_x,
            .cmax_x = cmax_x,
            .cmin_y = cmin_y,
            .cmax_y = cmax_y,
        };
    }

    /// Single-pass spatial midpoint partition that simultaneously computes tight
    /// left and right child AABBs and centroid bounds (zero extra scan passes!).
    fn partitionMidpoint(
        comptime axis: u1,
        items: []BvhItem,
        start: u32,
        end: u32,
        pivot: f32,
    ) struct { mid: u32, left_b: NodeBounds, right_b: NodeBounds } {
        const inf = math.inf(f32);
        var l_min_x: f32 = inf;
        var l_min_y: f32 = inf;
        var l_max_x: f32 = -inf;
        var l_max_y: f32 = -inf;
        var l_cmin_x: f32 = inf;
        var l_cmax_x: f32 = -inf;
        var l_cmin_y: f32 = inf;
        var l_cmax_y: f32 = -inf;

        var r_min_x: f32 = inf;
        var r_min_y: f32 = inf;
        var r_max_x: f32 = -inf;
        var r_max_y: f32 = -inf;
        var r_cmin_x: f32 = inf;
        var r_cmax_x: f32 = -inf;
        var r_cmin_y: f32 = inf;
        var r_cmax_y: f32 = -inf;

        var i: u32 = start;
        var j: u32 = end;
        while (i < j) {
            const it = items[i];
            const c_val = if (axis == 0) (it.min_x + it.max_x) else (it.min_y + it.max_y);
            if (c_val < pivot) {
                l_min_x = @min(l_min_x, it.min_x);
                l_min_y = @min(l_min_y, it.min_y);
                l_max_x = @max(l_max_x, it.max_x);
                l_max_y = @max(l_max_y, it.max_y);
                const cx2 = it.min_x + it.max_x;
                const cy2 = it.min_y + it.max_y;
                l_cmin_x = @min(l_cmin_x, cx2);
                l_cmax_x = @max(l_cmax_x, cx2);
                l_cmin_y = @min(l_cmin_y, cy2);
                l_cmax_y = @max(l_cmax_y, cy2);
                i += 1;
            } else {
                j -= 1;
                items[i] = items[j];
                items[j] = it;
                r_min_x = @min(r_min_x, it.min_x);
                r_min_y = @min(r_min_y, it.min_y);
                r_max_x = @max(r_max_x, it.max_x);
                r_max_y = @max(r_max_y, it.max_y);
                const cx2 = it.min_x + it.max_x;
                const cy2 = it.min_y + it.max_y;
                r_cmin_x = @min(r_cmin_x, cx2);
                r_cmax_x = @max(r_cmax_x, cx2);
                r_cmin_y = @min(r_cmin_y, cy2);
                r_cmax_y = @max(r_cmax_y, cy2);
            }
        }
        return .{
            .mid = i,
            .left_b = .{
                .min_x = l_min_x,
                .min_y = l_min_y,
                .max_x = l_max_x,
                .max_y = l_max_y,
                .cmin_x = l_cmin_x,
                .cmax_x = l_cmax_x,
                .cmin_y = l_cmin_y,
                .cmax_y = l_cmax_y,
            },
            .right_b = .{
                .min_x = r_min_x,
                .min_y = r_min_y,
                .max_x = r_max_x,
                .max_y = r_max_y,
                .cmin_x = r_cmin_x,
                .cmax_x = r_cmax_x,
                .cmin_y = r_cmin_y,
                .cmax_y = r_cmax_y,
            },
        };
    }

    fn buildNode(self: *Bvh2D, start: u32, count: u32, b: NodeBounds, depth: u32) u32 {
        const node_idx = self.node_count;
        self.node_count += 1;

        if (count <= BVH_LEAF_SIZE or self.node_count + 2 > BVH_MAX_NODES) {
            self.nodes[node_idx] = .{
                .min_x = b.min_x,
                .min_y = b.min_y,
                .max_x = b.max_x,
                .max_y = b.max_y,
                .right_or_first = start,
                .count = count,
            };
            return node_idx;
        }

        const c_ext_x = b.cmax_x - b.cmin_x;
        const c_ext_y = b.cmax_y - b.cmin_y;
        const axis: u1 = if (c_ext_x != c_ext_y)
            (if (c_ext_x > c_ext_y) 0 else 1)
        else
            (if ((b.max_x - b.min_x) >= (b.max_y - b.min_y)) 0 else 1);

        const end = start + count;
        var mid: u32 = undefined;
        var left_b: NodeBounds = undefined;
        var right_b: NodeBounds = undefined;

        const c_ext = if (axis == 0) c_ext_x else c_ext_y;
        if (c_ext > 0.0 and depth < 24) {
            const pivot = if (axis == 0) 0.5 * (b.cmin_x + b.cmax_x) else 0.5 * (b.cmin_y + b.cmax_y);
            const part = if (axis == 0)
                partitionMidpoint(0, self.items[0..self.item_count], start, end, pivot)
            else
                partitionMidpoint(1, self.items[0..self.item_count], start, end, pivot);
            if (part.mid > start and part.mid < end) {
                mid = part.mid;
                left_b = part.left_b;
                right_b = part.right_b;
            } else {
                mid = start + (count >> 1);
                left_b = computeSliceBounds(self.items[0..self.item_count], start, mid);
                right_b = computeSliceBounds(self.items[0..self.item_count], mid, end);
            }
        } else {
            mid = start + (count >> 1);
            left_b = computeSliceBounds(self.items[0..self.item_count], start, mid);
            right_b = computeSliceBounds(self.items[0..self.item_count], mid, end);
        }

        const left_count = mid - start;
        // Preorder layout: left child is guaranteed to be node_idx + 1
        _ = self.buildNode(start, left_count, left_b, depth + 1);
        const right_idx = self.buildNode(mid, count - left_count, right_b, depth + 1);

        self.nodes[node_idx] = .{
            .min_x = b.min_x,
            .min_y = b.min_y,
            .max_x = b.max_x,
            .max_y = b.max_y,
            .right_or_first = right_idx,
            .count = 0,
        };
        return node_idx;
    }

    pub fn build(self: *Bvh2D, item_bounds: []const Rect, item_ids: ?[]const u32) void {
        self.node_count = 0;
        self.item_count = 0;
        if (item_bounds.len == 0) return;

        const inf = math.inf(f32);
        var min_x: f32 = inf;
        var min_y: f32 = inf;
        var max_x_all: f32 = -inf;
        var max_y_all: f32 = -inf;
        var cmin_x: f32 = inf;
        var cmax_x: f32 = -inf;
        var cmin_y: f32 = inf;
        var cmax_y: f32 = -inf;

        var n: u32 = 0;
        for (item_bounds, 0..) |r, idx| {
            if (n >= BVH_MAX_ITEMS) break;
            if (!math.isFinite(r.x) or !math.isFinite(r.y) or !math.isFinite(r.w) or !math.isFinite(r.h)) {
                continue;
            }
            if (r.w < 0.0 or r.h < 0.0) continue;
            const max_x = r.x + r.w;
            const max_y = r.y + r.h;
            if (!math.isFinite(max_x) or !math.isFinite(max_y)) continue;
            const id: u32 = if (item_ids) |ids| (if (idx < ids.len) ids[idx] else @intCast(idx)) else @intCast(idx);
            self.items[n] = .{
                .min_x = r.x,
                .min_y = r.y,
                .max_x = max_x,
                .max_y = max_y,
                .id = id,
            };
            min_x = @min(min_x, r.x);
            min_y = @min(min_y, r.y);
            max_x_all = @max(max_x_all, max_x);
            max_y_all = @max(max_y_all, max_y);
            const cx2 = r.x + max_x;
            const cy2 = r.y + max_y;
            cmin_x = @min(cmin_x, cx2);
            cmax_x = @max(cmax_x, cx2);
            cmin_y = @min(cmin_y, cy2);
            cmax_y = @max(cmax_y, cy2);
            n += 1;
        }
        self.item_count = n;
        if (n == 0) return;
        _ = self.buildNode(0, n, .{
            .min_x = min_x,
            .min_y = min_y,
            .max_x = max_x_all,
            .max_y = max_y_all,
            .cmin_x = cmin_x,
            .cmax_x = cmax_x,
            .cmin_y = cmin_y,
            .cmax_y = cmax_y,
        }, 0);
    }

    inline fn aabbOverlap(ax0: f32, ay0: f32, ax1: f32, ay1: f32, bx0: f32, by0: f32, bx1: f32, by1: f32) bool {
        // Branchless bitwise AND avoids 3 intermediate branch mispredictions per node/item test
        return (ax0 <= bx1) & (ax1 >= bx0) & (ay0 <= by1) & (ay1 >= by0);
    }

    pub fn queryRect(self: *const Bvh2D, query_rect: Rect, out_ids: []u32) usize {
        const nc = @min(self.node_count, @as(u32, BVH_MAX_NODES));
        const ic = @min(self.item_count, @as(u32, BVH_MAX_ITEMS));
        if (nc == 0 or ic == 0 or out_ids.len == 0) return 0;
        if (!math.isFinite(query_rect.x) or !math.isFinite(query_rect.y) or
            !math.isFinite(query_rect.w) or !math.isFinite(query_rect.h))
        {
            return 0;
        }
        if (query_rect.w < 0.0 or query_rect.h < 0.0) return 0;

        const qx0 = query_rect.x;
        const qy0 = query_rect.y;
        const qx1 = query_rect.x + query_rect.w;
        const qy1 = query_rect.y + query_rect.h;

        const root = self.nodes[0];
        if (!aabbOverlap(root.min_x, root.min_y, root.max_x, root.max_y, qx0, qy0, qx1, qy1)) {
            return 0;
        }

        var stack: [64]u32 = undefined;
        var sp: usize = 0;
        var cur_idx: u32 = 0;
        var hit_n: usize = 0;

        while (true) {
            const node = self.nodes[cur_idx];
            if (node.count > 0) {
                const start = node.right_or_first;
                if (start < ic) {
                    const end = @min(start +| node.count, ic);
                    var i = start;
                    while (i < end) : (i += 1) {
                        const it = self.items[i];
                        if (aabbOverlap(it.min_x, it.min_y, it.max_x, it.max_y, qx0, qy0, qx1, qy1)) {
                            if (hit_n >= out_ids.len) return hit_n;
                            out_ids[hit_n] = it.id;
                            hit_n += 1;
                        }
                    }
                }
                if (sp == 0) break;
                sp -= 1;
                cur_idx = stack[sp];
            } else {
                const left_idx = cur_idx + 1;
                const right_idx = node.right_or_first;
                const hit_l = left_idx < nc and blk: {
                    const ln = self.nodes[left_idx];
                    break :blk aabbOverlap(ln.min_x, ln.min_y, ln.max_x, ln.max_y, qx0, qy0, qx1, qy1);
                };
                const hit_r = right_idx < nc and blk: {
                    const rn = self.nodes[right_idx];
                    break :blk aabbOverlap(rn.min_x, rn.min_y, rn.max_x, rn.max_y, qx0, qy0, qx1, qy1);
                };
                if (hit_l) {
                    if (hit_r and sp < stack.len) {
                        stack[sp] = right_idx;
                        sp += 1;
                    }
                    cur_idx = left_idx;
                } else if (hit_r) {
                    cur_idx = right_idx;
                } else {
                    if (sp == 0) break;
                    sp -= 1;
                    cur_idx = stack[sp];
                }
            }
        }
        return hit_n;
    }

    inline fn rayAabbSlabFast(
        min_x: f32,
        min_y: f32,
        max_x: f32,
        max_y: f32,
        inv_d: @Vector(4, f32),
        neg_o_inv_d: @Vector(4, f32),
        best_t: f32,
    ) ?f32 {
        const box = @Vector(4, f32){ min_x, min_y, max_x, max_y };
        const t = @mulAdd(@Vector(4, f32), box, inv_d, neg_o_inv_d);
        const tmin = @max(@as(f32, 0.0), @max(@min(t[0], t[2]), @min(t[1], t[3])));
        const tmax = @min(best_t, @min(@max(t[0], t[2]), @max(t[1], t[3])));
        return if (tmin <= tmax) tmin else null;
    }

    inline fn rayAabbSlab(
        min_x: f32,
        min_y: f32,
        max_x: f32,
        max_y: f32,
        ox: f32,
        oy: f32,
        dx: f32,
        dy: f32,
        inv_dx: f32,
        inv_dy: f32,
        best_t: f32,
    ) ?f32 {
        var tmin: f32 = 0.0;
        var tmax: f32 = best_t;

        if (dx == 0.0 or !math.isFinite(inv_dx)) {
            if (ox < min_x or ox > max_x) return null;
        } else {
            const tx0 = (min_x - ox) * inv_dx;
            const tx1 = (max_x - ox) * inv_dx;
            tmin = @max(tmin, @min(tx0, tx1));
            tmax = @min(tmax, @max(tx0, tx1));
        }

        if (dy == 0.0 or !math.isFinite(inv_dy)) {
            if (oy < min_y or oy > max_y) return null;
        } else {
            const ty0 = (min_y - oy) * inv_dy;
            const ty1 = (max_y - oy) * inv_dy;
            tmin = @max(tmin, @min(ty0, ty1));
            tmax = @min(tmax, @max(ty0, ty1));
        }

        if (tmin <= tmax) return tmin;
        return null;
    }

    pub const RayHit = struct {
        id: u32,
        t: f32,
    };

    pub fn raycast(self: *const Bvh2D, ox: f32, oy: f32, dx: f32, dy: f32, max_t: f32) ?RayHit {
        const nc = @min(self.node_count, @as(u32, BVH_MAX_NODES));
        const ic = @min(self.item_count, @as(u32, BVH_MAX_ITEMS));
        if (nc == 0 or ic == 0) return null;
        if (!math.isFinite(ox) or !math.isFinite(oy) or
            !math.isFinite(dx) or !math.isFinite(dy) or !math.isFinite(max_t))
        {
            return null;
        }
        if (max_t < 0.0 or (dx == 0.0 and dy == 0.0)) return null;

        const inv_dx: f32 = if (dx != 0.0) 1.0 / dx else 0.0;
        const inv_dy: f32 = if (dy != 0.0) 1.0 / dy else 0.0;
        const dx_ok = dx != 0.0 and math.isFinite(inv_dx);
        const dy_ok = dy != 0.0 and math.isFinite(inv_dy);
        if (!dx_ok and !dy_ok) return null;

        const StackEntry = struct { idx: u32, t: f32 };
        var stack: [64]StackEntry = undefined;
        var sp: usize = 0;

        var best_t = max_t;
        var best_id: u32 = 0;
        var found = false;

        if (dx_ok and dy_ok) {
            const inv_d = @Vector(4, f32){ inv_dx, inv_dy, inv_dx, inv_dy };
            const neg_o_inv_d = @Vector(4, f32){ -ox * inv_dx, -oy * inv_dy, -ox * inv_dx, -oy * inv_dy };

            const root = self.nodes[0];
            if (rayAabbSlabFast(root.min_x, root.min_y, root.max_x, root.max_y, inv_d, neg_o_inv_d, max_t) == null) {
                return null;
            }

            var cur_idx: u32 = 0;
            while (true) {
                const node = self.nodes[cur_idx];
                if (node.count > 0) {
                    const start = node.right_or_first;
                    if (start < ic) {
                        const end = @min(start +| node.count, ic);
                        var i = start;
                        while (i < end) : (i += 1) {
                            const it = self.items[i];
                            if (rayAabbSlabFast(it.min_x, it.min_y, it.max_x, it.max_y, inv_d, neg_o_inv_d, best_t)) |hit_t| {
                                if (!found or hit_t < best_t or (hit_t == best_t and it.id < best_id)) {
                                    found = true;
                                    best_t = hit_t;
                                    best_id = it.id;
                                }
                            }
                        }
                    }
                    // Pop next unpruned node from stack
                    while (true) {
                        if (sp == 0) {
                            if (!found) return null;
                            return .{ .id = best_id, .t = best_t };
                        }
                        sp -= 1;
                        const e = stack[sp];
                        if (e.t <= best_t) {
                            cur_idx = e.idx;
                            break;
                        }
                    }
                } else {
                    const left_idx = cur_idx + 1;
                    const right_idx = node.right_or_first;
                    const lt: ?f32 = if (left_idx < nc) blk: {
                        const ln = self.nodes[left_idx];
                        break :blk rayAabbSlabFast(ln.min_x, ln.min_y, ln.max_x, ln.max_y, inv_d, neg_o_inv_d, best_t);
                    } else null;
                    const rt: ?f32 = if (right_idx < nc) blk: {
                        const rn = self.nodes[right_idx];
                        break :blk rayAabbSlabFast(rn.min_x, rn.min_y, rn.max_x, rn.max_y, inv_d, neg_o_inv_d, best_t);
                    } else null;

                    if (lt != null and rt != null) {
                        if (lt.? <= rt.?) {
                            if (sp < stack.len) {
                                stack[sp] = .{ .idx = right_idx, .t = rt.? };
                                sp += 1;
                            }
                            cur_idx = left_idx;
                        } else {
                            if (sp < stack.len) {
                                stack[sp] = .{ .idx = left_idx, .t = lt.? };
                                sp += 1;
                            }
                            cur_idx = right_idx;
                        }
                    } else if (lt != null) {
                        cur_idx = left_idx;
                    } else if (rt != null) {
                        cur_idx = right_idx;
                    } else {
                        while (true) {
                            if (sp == 0) {
                                if (!found) return null;
                                return .{ .id = best_id, .t = best_t };
                            }
                            sp -= 1;
                            const e = stack[sp];
                            if (e.t <= best_t) {
                                cur_idx = e.idx;
                                break;
                            }
                        }
                    }
                }
            }
        }

        // Axis-aligned / subnormal direction fallback path
        const root = self.nodes[0];
        if (rayAabbSlab(root.min_x, root.min_y, root.max_x, root.max_y, ox, oy, dx, dy, inv_dx, inv_dy, max_t) == null) {
            return null;
        }
        stack[sp] = .{ .idx = 0, .t = 0.0 };
        sp += 1;

        while (sp > 0) {
            sp -= 1;
            const entry = stack[sp];
            if (entry.t > best_t or entry.idx >= nc) continue;
            const node = self.nodes[entry.idx];

            if (node.count > 0) {
                const start = node.right_or_first;
                if (start >= ic) continue;
                const end = @min(start +| node.count, ic);
                var i = start;
                while (i < end) : (i += 1) {
                    const it = self.items[i];
                    if (rayAabbSlab(it.min_x, it.min_y, it.max_x, it.max_y, ox, oy, dx, dy, inv_dx, inv_dy, best_t)) |hit_t| {
                        if (!found or hit_t < best_t or (hit_t == best_t and it.id < best_id)) {
                            found = true;
                            best_t = hit_t;
                            best_id = it.id;
                        }
                    }
                }
            } else {
                const left_idx = entry.idx + 1;
                const right_idx = node.right_or_first;
                const lt: ?f32 = if (left_idx < nc) blk: {
                    const ln = self.nodes[left_idx];
                    break :blk rayAabbSlab(ln.min_x, ln.min_y, ln.max_x, ln.max_y, ox, oy, dx, dy, inv_dx, inv_dy, best_t);
                } else null;
                const rt: ?f32 = if (right_idx < nc) blk: {
                    const rn = self.nodes[right_idx];
                    break :blk rayAabbSlab(rn.min_x, rn.min_y, rn.max_x, rn.max_y, ox, oy, dx, dy, inv_dx, inv_dy, best_t);
                } else null;

                if (lt != null and rt != null) {
                    if (lt.? <= rt.?) {
                        if (sp + 2 <= stack.len) {
                            stack[sp] = .{ .idx = right_idx, .t = rt.? };
                            stack[sp + 1] = .{ .idx = left_idx, .t = lt.? };
                            sp += 2;
                        }
                    } else {
                        if (sp + 2 <= stack.len) {
                            stack[sp] = .{ .idx = left_idx, .t = lt.? };
                            stack[sp + 1] = .{ .idx = right_idx, .t = rt.? };
                            sp += 2;
                        }
                    }
                } else if (lt != null) {
                    if (sp < stack.len) {
                        stack[sp] = .{ .idx = left_idx, .t = lt.? };
                        sp += 1;
                    }
                } else if (rt != null) {
                    if (sp < stack.len) {
                        stack[sp] = .{ .idx = right_idx, .t = rt.? };
                        sp += 1;
                    }
                }
            }
        }

        if (!found) return null;
        return .{ .id = best_id, .t = best_t };
    }
};

// =========================================================================
// 6. One-Euro Adaptive Low-Pass Pointer Filter (Casiez et al. 2012)
// =========================================================================

pub const OneEuroFilter = extern struct {
    min_cutoff: f32 = 1.0,
    beta: f32 = 0.0,
    d_cutoff: f32 = 1.0,
    x_prev: f32 = 0.0,
    dx_prev: f32 = 0.0,
    initialized: bool = false,

    inline fn smoothingFactor(dt: f64, cutoff: f64) f64 {
        const r = 2.0 * math.pi * cutoff * dt;
        return r / (r + 1.0);
    }

    pub fn init(min_cutoff: f32, beta: f32, d_cutoff: f32) OneEuroFilter {
        return .{
            .min_cutoff = if (math.isFinite(min_cutoff) and min_cutoff > 0.0) min_cutoff else 1.0,
            .beta = if (math.isFinite(beta) and beta >= 0.0) beta else 0.0,
            .d_cutoff = if (math.isFinite(d_cutoff) and d_cutoff > 0.0) d_cutoff else 1.0,
            .x_prev = 0.0,
            .dx_prev = 0.0,
            .initialized = false,
        };
    }

    pub fn step(self: *OneEuroFilter, x: f32, dt: f32) f32 {
        if (!math.isFinite(x)) {
            return if (self.initialized and math.isFinite(self.x_prev)) self.x_prev else 0.0;
        }
        if (!self.initialized or !math.isFinite(self.x_prev)) {
            self.x_prev = x;
            self.dx_prev = 0.0;
            self.initialized = true;
            return x;
        }
        if (!math.isFinite(dt) or dt <= 1e-6) {
            return self.x_prev;
        }

        const dt_d: f64 = dt;
        const x_d: f64 = x;
        const x_prev_d: f64 = self.x_prev;
        const dx_prev_d: f64 = if (math.isFinite(self.dx_prev)) self.dx_prev else 0.0;

        const min_c: f64 = if (math.isFinite(self.min_cutoff) and self.min_cutoff > 0.0) self.min_cutoff else 1.0;
        const beta_d: f64 = if (math.isFinite(self.beta) and self.beta >= 0.0) self.beta else 0.0;
        const d_c: f64 = if (math.isFinite(self.d_cutoff) and self.d_cutoff > 0.0) self.d_cutoff else 1.0;

        const dx = (x_d - x_prev_d) / dt_d;
        const a_d = smoothingFactor(dt_d, d_c);
        const dx_hat = a_d * dx + (1.0 - a_d) * dx_prev_d;

        const cutoff = min_c + beta_d * @abs(dx_hat);
        const a = smoothingFactor(dt_d, cutoff);
        const x_hat = a * x_d + (1.0 - a) * x_prev_d;

        if (!math.isFinite(x_hat) or !math.isFinite(dx_hat)) {
            return self.x_prev;
        }
        const max_f32_d: f64 = @floatCast(math.floatMax(f32));
        const x_f32: f32 = @floatCast(@min(max_f32_d, @max(-max_f32_d, x_hat)));
        const dx_f32: f32 = @floatCast(@min(max_f32_d, @max(-max_f32_d, dx_hat)));
        if (!math.isFinite(x_f32) or !math.isFinite(dx_f32)) {
            return self.x_prev;
        }
        self.x_prev = x_f32;
        self.dx_prev = dx_f32;
        return self.x_prev;
    }
};

// =========================================================================
// 7. XPBD (Extended Position-Based Dynamics) 2D Elastic Physics Solver
// =========================================================================

pub const XPBD_MAX_BODIES: usize = 128;
pub const XPBD_MAX_CONSTRAINTS: usize = 256;

pub const XpbdParticle = extern struct {
    x: f32 = 0.0,
    y: f32 = 0.0,
    prev_x: f32 = 0.0,
    prev_y: f32 = 0.0,
    vx: f32 = 0.0,
    vy: f32 = 0.0,
    inv_mass: f32 = 1.0,
    radius: f32 = 0.0,
    pinned: bool = false,
};

pub const XpbdDistConstraint = extern struct {
    a: u32 = 0,
    b: u32 = 0,
    rest_len: f32 = 0.0,
    compliance: f32 = 0.0,
    lambda: f32 = 0.0,
};

pub const XpbdWorld = extern struct {
    particles: [XPBD_MAX_BODIES]XpbdParticle = undefined,
    constraints: [XPBD_MAX_CONSTRAINTS]XpbdDistConstraint = undefined,
    particle_count: u32 = 0,
    constraint_count: u32 = 0,
    gravity_x: f32 = 0.0,
    gravity_y: f32 = 980.0,
    damping: f32 = 0.25,
    bounds: Rect = .{ .x = 0.0, .y = 0.0, .w = 0.0, .h = 0.0 },
    restitution: f32 = 0.35,
    has_bounds: bool = false,

    pub fn init(self: *XpbdWorld, gravity_x: f32, gravity_y: f32, damping: f32) void {
        self.particle_count = 0;
        self.constraint_count = 0;
        self.gravity_x = if (math.isFinite(gravity_x)) gravity_x else 0.0;
        self.gravity_y = if (math.isFinite(gravity_y)) gravity_y else 0.0;
        self.damping = if (math.isFinite(damping) and damping >= 0.0) @min(damping, 100.0) else 0.0;
        self.bounds = .{ .x = 0.0, .y = 0.0, .w = 0.0, .h = 0.0 };
        self.restitution = 0.35;
        self.has_bounds = false;
    }

    pub fn addParticle(self: *XpbdWorld, x: f32, y: f32, mass: f32, radius: f32) i32 {
        if (self.particle_count >= XPBD_MAX_BODIES) return -1;
        if (!math.isFinite(x) or !math.isFinite(y)) return -1;
        const raw_inv: f32 = if (math.isFinite(mass) and mass > 0.0) (1.0 / mass) else 0.0;
        const is_static = !(math.isFinite(raw_inv) and raw_inv > 0.0);
        const inv_m: f32 = if (is_static) 0.0 else raw_inv;
        const safe_r: f32 = if (math.isFinite(radius) and radius >= 0.0) radius else 0.0;

        const idx = self.particle_count;
        self.particles[idx] = .{
            .x = x,
            .y = y,
            .prev_x = x,
            .prev_y = y,
            .vx = 0.0,
            .vy = 0.0,
            .inv_mass = inv_m,
            .radius = safe_r,
            .pinned = is_static,
        };
        self.particle_count += 1;
        return @intCast(idx);
    }

    pub fn addDistanceConstraint(self: *XpbdWorld, a: u32, b: u32, rest_len: f32, compliance: f32) i32 {
        if (self.constraint_count >= XPBD_MAX_CONSTRAINTS) return -1;
        if (a >= self.particle_count or b >= self.particle_count or a == b) return -1;

        var rl = rest_len;
        if (!math.isFinite(rl) or rl < 0.0) {
            const dx = self.particles[b].x - self.particles[a].x;
            const dy = self.particles[b].y - self.particles[a].y;
            rl = @sqrt(dx * dx + dy * dy);
        }
        const safe_comp: f32 = if (math.isFinite(compliance) and compliance >= 0.0) compliance else 0.0;

        const idx = self.constraint_count;
        self.constraints[idx] = .{
            .a = a,
            .b = b,
            .rest_len = rl,
            .compliance = safe_comp,
            .lambda = 0.0,
        };
        self.constraint_count += 1;
        return @intCast(idx);
    }

    pub fn setBounds(self: *XpbdWorld, bounds: Rect, restitution: f32) void {
        if (math.isFinite(bounds.x) and math.isFinite(bounds.y) and
            math.isFinite(bounds.w) and math.isFinite(bounds.h) and
            bounds.w > 0.0 and bounds.h > 0.0)
        {
            self.bounds = bounds;
            self.restitution = if (math.isFinite(restitution)) @min(1.0, @max(0.0, restitution)) else 0.35;
            self.has_bounds = true;
        } else {
            self.has_bounds = false;
        }
    }

    pub fn pin(self: *XpbdWorld, idx: u32, pinned: bool, x: f32, y: f32) void {
        if (idx >= self.particle_count) return;
        const p = &self.particles[idx];
        p.pinned = pinned;
        if (pinned) {
            p.vx = 0.0;
            p.vy = 0.0;
            if (math.isFinite(x) and math.isFinite(y)) {
                p.x = x;
                p.y = y;
                p.prev_x = x;
                p.prev_y = y;
            }
        }
    }

    pub fn impulse(self: *XpbdWorld, idx: u32, ix: f32, iy: f32) void {
        if (idx >= self.particle_count) return;
        if (!math.isFinite(ix) or !math.isFinite(iy)) return;
        const p = &self.particles[idx];
        if (p.pinned or p.inv_mass <= 0.0) return;
        p.vx += ix * p.inv_mass;
        p.vy += iy * p.inv_mass;
    }

    pub fn step(self: *XpbdWorld, dt_in: f32, substeps_in: u32) void {
        if (!math.isFinite(dt_in) or dt_in <= 0.0) return;
        const p_count = @min(self.particle_count, @as(u32, XPBD_MAX_BODIES));
        const c_count = @min(self.constraint_count, @as(u32, XPBD_MAX_CONSTRAINTS));
        if (p_count == 0) return;

        const dt = @min(dt_in, 0.1); // Cap frame spike at 100ms
        const substeps: u32 = @min(@max(substeps_in, 1), 32);
        const sub_dt: f32 = dt / @as(f32, @floatFromInt(substeps));
        if (sub_dt < 1e-6) return;
        const inv_sub_dt: f32 = 1.0 / sub_dt;
        const inv_sub_dt2: f32 = inv_sub_dt * inv_sub_dt;
        if (!math.isFinite(inv_sub_dt) or !math.isFinite(inv_sub_dt2)) return;

        const gx: f32 = if (math.isFinite(self.gravity_x)) self.gravity_x else 0.0;
        const gy: f32 = if (math.isFinite(self.gravity_y)) self.gravity_y else 0.0;
        const gx_dt: f32 = gx * sub_dt;
        const gy_dt: f32 = gy * sub_dt;
        const damp_coeff: f32 = if (math.isFinite(self.damping) and self.damping >= 0.0) @min(self.damping, 100.0) else 0.0;
        const damp_scale: f32 = 1.0 / (1.0 + damp_coeff * sub_dt);
        const restit: f32 = if (math.isFinite(self.restitution)) @min(1.0, @max(0.0, self.restitution)) else 0.0;
        const g_thresh_x = 2.0 * @abs(gx) * sub_dt + 1e-3;
        const g_thresh_y = 2.0 * @abs(gy) * sub_dt + 1e-3;
        const active_bounds = self.has_bounds and self.bounds.w > 0.0 and self.bounds.h > 0.0;
        const bx = self.bounds.x;
        const by = self.bounds.y;
        const bx1 = bx + self.bounds.w;
        const by1 = by + self.bounds.h;
        const bmid_x = bx + self.bounds.w * 0.5;
        const bmid_y = by + self.bounds.h * 0.5;

        // Precompute sanitized inverse masses and constraint parameters ONCE across all substeps
        var w_arr: [XPBD_MAX_BODIES]f32 = undefined;
        {
            var i: u32 = 0;
            while (i < p_count) : (i += 1) {
                const p = &self.particles[i];
                if (!math.isFinite(p.x) or !math.isFinite(p.y)) {
                    p.x = if (math.isFinite(p.prev_x)) p.prev_x else 0.0;
                    p.y = if (math.isFinite(p.prev_y)) p.prev_y else 0.0;
                    p.vx = 0.0;
                    p.vy = 0.0;
                }
                if (!math.isFinite(p.vx)) p.vx = 0.0;
                if (!math.isFinite(p.vy)) p.vy = 0.0;
                w_arr[i] = if (p.pinned or !math.isFinite(p.inv_mass) or p.inv_mass <= 0.0) 0.0 else p.inv_mass;
            }
        }

        const PreConstraint = struct {
            a: u32,
            b: u32,
            w1: f32,
            w2: f32,
            rl: f32,
            denom: f32,
            src_idx: u32,
        };
        var pre_c: [XPBD_MAX_CONSTRAINTS]PreConstraint = undefined;
        var valid_c: u32 = 0;
        {
            var ci: u32 = 0;
            while (ci < c_count) : (ci += 1) {
                const c = &self.constraints[ci];
                c.lambda = 0.0;
                if (c.a >= p_count or c.b >= p_count or c.a == c.b) continue;
                const w1 = w_arr[c.a];
                const w2 = w_arr[c.b];
                const w_sum = w1 + w2;
                if (w_sum <= 0.0 or !math.isFinite(w_sum)) continue;
                const rl = if (math.isFinite(c.rest_len) and c.rest_len >= 0.0) c.rest_len else 0.0;
                const comp = if (math.isFinite(c.compliance) and c.compliance >= 0.0) c.compliance else 0.0;
                const alpha_tilde: f32 = if (comp > 0.0) comp * inv_sub_dt2 else 0.0;
                const denom = w_sum + alpha_tilde;
                if (denom <= 1e-12 or !math.isFinite(denom)) continue;
                pre_c[valid_c] = .{
                    .a = c.a,
                    .b = c.b,
                    .w1 = w1,
                    .w2 = w2,
                    .rl = rl,
                    .denom = denom,
                    .src_idx = ci,
                };
                valid_c += 1;
            }
        }

        var s: u32 = 0;
        while (s < substeps) : (s += 1) {
            // 1. Semi-implicit Euler position prediction
            var i: u32 = 0;
            while (i < p_count) : (i += 1) {
                const p = &self.particles[i];
                p.prev_x = p.x;
                p.prev_y = p.y;
                if (w_arr[i] == 0.0) {
                    p.vx = 0.0;
                    p.vy = 0.0;
                    continue;
                }
                const vx = (p.vx + gx_dt) * damp_scale;
                const vy = (p.vy + gy_dt) * damp_scale;
                p.vx = vx;
                p.vy = vy;
                p.x += vx * sub_dt;
                p.y += vy * sub_dt;
            }

            // 2. XPBD distance constraint projection (single fused fdiv per constraint!)
            var ci: u32 = 0;
            while (ci < valid_c) : (ci += 1) {
                const pc = pre_c[ci];
                const pa = &self.particles[pc.a];
                const pb = &self.particles[pc.b];

                const dx = pb.x - pa.x;
                const dy = pb.y - pa.y;
                const dist = @sqrt(dx * dx + dy * dy);
                if (dist < 1e-7) continue;

                const C = dist - pc.rl;
                const d_denom = pc.denom * dist;
                const corr = -C / d_denom;
                if (s + 1 == substeps) {
                    self.constraints[pc.src_idx].lambda = corr * dist;
                }

                const cx = dx * corr;
                const cy = dy * corr;
                if (pc.w1 > 0.0) {
                    pa.x -= pc.w1 * cx;
                    pa.y -= pc.w1 * cy;
                }
                if (pc.w2 > 0.0) {
                    pb.x += pc.w2 * cx;
                    pb.y += pc.w2 * cy;
                }
            }

            // 3. World boundary collision & velocity update
            if (active_bounds) {
                i = 0;
                while (i < p_count) : (i += 1) {
                    if (w_arr[i] == 0.0) continue;
                    const p = &self.particles[i];
                    const pre_vx = (p.x - p.prev_x) * inv_sub_dt;
                    const pre_vy = (p.y - p.prev_y) * inv_sub_dt;

                    const r = @max(0.0, p.radius);
                    var min_x = bx + r;
                    var max_x = bx1 - r;
                    if (min_x > max_x) {
                        min_x = bmid_x;
                        max_x = bmid_x;
                    }
                    var min_y = by + r;
                    var max_y = by1 - r;
                    if (min_y > max_y) {
                        min_y = bmid_y;
                        max_y = bmid_y;
                    }

                    var hit_x = false;
                    var hit_y = false;
                    if (p.x < min_x) {
                        p.x = min_x;
                        if (pre_vx < 0.0) hit_x = true;
                    } else if (p.x > max_x) {
                        p.x = max_x;
                        if (pre_vx > 0.0) hit_x = true;
                    }

                    if (p.y < min_y) {
                        p.y = min_y;
                        if (pre_vy < 0.0) hit_y = true;
                    } else if (p.y > max_y) {
                        p.y = max_y;
                        if (pre_vy > 0.0) hit_y = true;
                    }

                    p.vx = if (hit_x)
                        (if (@abs(pre_vx) > g_thresh_x) (-pre_vx * restit) else 0.0)
                    else
                        (p.x - p.prev_x) * inv_sub_dt;
                    p.vy = if (hit_y)
                        (if (@abs(pre_vy) > g_thresh_y) (-pre_vy * restit) else 0.0)
                    else
                        (p.y - p.prev_y) * inv_sub_dt;
                }
            } else {
                i = 0;
                while (i < p_count) : (i += 1) {
                    if (w_arr[i] == 0.0) continue;
                    const p = &self.particles[i];
                    p.vx = (p.x - p.prev_x) * inv_sub_dt;
                    p.vy = (p.y - p.prev_y) * inv_sub_dt;
                }
            }
        }
    }
};

// =========================================================================
// C-ABI Exports (mf_geom.h)
// =========================================================================

export fn mf_geom_orient2d(ax: f64, ay: f64, bx: f64, by: f64, cx: f64, cy: f64) f64 {
    return orient2d(ax, ay, bx, by, cx, cy);
}

export fn mf_geom_point_in_poly(px: f32, py: f32, pts: ?[*]const Vec2, count: u32) bool {
    const p = pts orelse return false;
    if (count < 3) return false;
    return pointInPoly(px, py, p[0..count]);
}

export fn mf_geom_convex_hull(in_pts: ?[*]const Vec2, count: u32, out_hull: ?[*]Vec2, max_out: u32) u32 {
    const inp = in_pts orelse return 0;
    const outp = out_hull orelse return 0;
    if (count == 0 or max_out == 0) return 0;
    return @intCast(convexHull(inp[0..count], outp[0..max_out]));
}

export fn mf_geom_simplify_rdp(in_pts: ?[*]const Vec2, count: u32, epsilon: f32, out_pts: ?[*]Vec2, max_out: u32) u32 {
    const inp = in_pts orelse return 0;
    const outp = out_pts orelse return 0;
    if (count == 0 or max_out == 0) return 0;
    return @intCast(simplifyRdp(inp[0..count], epsilon, outp[0..max_out]));
}

export fn mf_sdf_rounded_box(px: f32, py: f32, half_w: f32, half_h: f32, radius: f32) f32 {
    return sdfRoundedBox(px, py, half_w, half_h, radius);
}

export fn mf_sdf_segment(px: f32, py: f32, ax: f32, ay: f32, bx: f32, by: f32) f32 {
    return sdfSegment(px, py, ax, ay, bx, by);
}

export fn mf_sdf_smin(a: f32, b: f32, k: f32) f32 {
    return sdfSmin(a, b, k);
}

export fn mf_bvh_build(bvh: ?*Bvh2D, item_bounds: ?[*]const Rect, item_ids: ?[*]const u32, count: u32) void {
    const b = bvh orelse return;
    const bounds = item_bounds orelse {
        b.node_count = 0;
        b.item_count = 0;
        return;
    };
    if (count == 0) {
        b.node_count = 0;
        b.item_count = 0;
        return;
    }
    const ids_slice: ?[]const u32 = if (item_ids) |ids| ids[0..count] else null;
    b.build(bounds[0..count], ids_slice);
}

export fn mf_bvh_query_rect(bvh: ?*const Bvh2D, query_rect: Rect, out_ids: ?[*]u32, max_out: u32) u32 {
    const b = bvh orelse return 0;
    const out = out_ids orelse return 0;
    if (max_out == 0) return 0;
    return @intCast(b.queryRect(query_rect, out[0..max_out]));
}

export fn mf_bvh_raycast(
    bvh: ?*const Bvh2D,
    ox: f32,
    oy: f32,
    dx: f32,
    dy: f32,
    max_t: f32,
    out_hit_id: ?*u32,
    out_t: ?*f32,
) bool {
    const b = bvh orelse return false;
    if (b.raycast(ox, oy, dx, dy, max_t)) |hit| {
        if (out_hit_id) |pid| pid.* = hit.id;
        if (out_t) |pt| pt.* = hit.t;
        return true;
    }
    return false;
}

export fn mf_one_euro_init(f: ?*OneEuroFilter, min_cutoff: f32, beta: f32, d_cutoff: f32) void {
    const p = f orelse return;
    p.* = OneEuroFilter.init(min_cutoff, beta, d_cutoff);
}

export fn mf_one_euro_step(f: ?*OneEuroFilter, x: f32, dt: f32) f32 {
    const p = f orelse return 0.0;
    return p.step(x, dt);
}

export fn mf_xpbd_init(world: ?*XpbdWorld, gravity_x: f32, gravity_y: f32, damping: f32) void {
    const w = world orelse return;
    w.init(gravity_x, gravity_y, damping);
}

export fn mf_xpbd_add_particle(world: ?*XpbdWorld, x: f32, y: f32, mass: f32, radius: f32) i32 {
    const w = world orelse return -1;
    return w.addParticle(x, y, mass, radius);
}

export fn mf_xpbd_add_distance_constraint(world: ?*XpbdWorld, a: u32, b: u32, rest_len: f32, compliance: f32) i32 {
    const w = world orelse return -1;
    return w.addDistanceConstraint(a, b, rest_len, compliance);
}

export fn mf_xpbd_set_bounds(world: ?*XpbdWorld, bounds: Rect, restitution: f32) void {
    const w = world orelse return;
    w.setBounds(bounds, restitution);
}

export fn mf_xpbd_pin(world: ?*XpbdWorld, idx: u32, pinned: bool, x: f32, y: f32) void {
    const w = world orelse return;
    w.pin(idx, pinned, x, y);
}

export fn mf_xpbd_impulse(world: ?*XpbdWorld, idx: u32, ix: f32, iy: f32) void {
    const w = world orelse return;
    w.impulse(idx, ix, iy);
}

export fn mf_xpbd_step(world: ?*XpbdWorld, dt: f32, substeps: u32) void {
    const w = world orelse return;
    w.step(dt, substeps);
}

// =========================================================================
// Comprehensive Zig Unit Tests
// =========================================================================

test "orient2d exact sign on standard and catastrophic cancellation cases" {
    try std.testing.expect(orient2d(0, 0, 1, 0, 0, 1) > 0.0);
    try std.testing.expect(orient2d(0, 0, 0, 1, 1, 0) < 0.0);
    try std.testing.expectEqual(@as(f64, 0.0), orient2d(0, 0, 5, 5, 10, 10));

    // Nearly collinear catastrophic cancellation case where naive f64 fails:
    // a = (0, 0), b = (2^50, 2^50), c = (2^50 + 1, 2^50) -> c is strictly below/right of a->b => CW (< 0)
    // Wait: det = bx*cy - by*cx = 2^50 * 2^50 - 2^50 * (2^50 + 1) = -2^50 < 0
    const big: f64 = 1125899906842624.0; // 2^50
    try std.testing.expect(orient2d(0.0, 0.0, big, big, big + 1.0, big) < 0.0);
    try std.testing.expect(orient2d(0.0, 0.0, big, big, big, big + 1.0) > 0.0);

    // Classic Shewchuk subtle perturbation around (1e-12, 1e-12) and (1, 1)
    const eps: f64 = math.floatEps(f64);
    try std.testing.expect(orient2d(0.0, 0.0, 1.0, 1.0, 1.0 + eps, 1.0 + 2.0 * eps) > 0.0);
    try std.testing.expect(orient2d(0.0, 0.0, 1.0, 1.0, 1.0 + 2.0 * eps, 1.0 + eps) < 0.0);
    try std.testing.expectEqual(@as(f64, 0.0), orient2d(0.0, 0.0, 1.0, 1.0, 1.0 + eps, 1.0 + eps));

    // NaN / Inf safety
    try std.testing.expectEqual(@as(f64, 0.0), orient2d(math.nan(f64), 0, 1, 0, 0, 1));
    try std.testing.expectEqual(@as(f64, 0.0), orient2d(0, 0, math.inf(f64), 0, 0, 1));
}

test "pointInPoly concave L-shape, boundary, and CW/CCW" {
    const l_poly = [_]Vec2{
        .{ .x = 0, .y = 0 },
        .{ .x = 10, .y = 0 },
        .{ .x = 10, .y = 4 },
        .{ .x = 4, .y = 4 },
        .{ .x = 4, .y = 10 },
        .{ .x = 0, .y = 10 },
    };
    try std.testing.expect(pointInPoly(2.0, 2.0, &l_poly));
    try std.testing.expect(pointInPoly(8.0, 2.0, &l_poly));
    try std.testing.expect(pointInPoly(2.0, 8.0, &l_poly));
    try std.testing.expect(!pointInPoly(7.0, 7.0, &l_poly)); // concave notch
    try std.testing.expect(!pointInPoly(-1.0, 2.0, &l_poly));
    try std.testing.expect(pointInPoly(0.0, 5.0, &l_poly)); // on edge
    try std.testing.expect(pointInPoly(4.0, 4.0, &l_poly)); // on reflex vertex
    try std.testing.expect(!pointInPoly(math.nan(f32), 2.0, &l_poly));
}

test "convexHull Andrew Monotone Chain correctness, CCW, and interior exclusion" {
    var pts: [64]Vec2 = undefined;
    // 4 outer corners + 60 deterministic interior + edge collinear points
    pts[0] = .{ .x = 0, .y = 0 };
    pts[1] = .{ .x = 100, .y = 0 };
    pts[2] = .{ .x = 100, .y = 100 };
    pts[3] = .{ .x = 0, .y = 100 };
    var prng = std.Random.DefaultPrng.init(0x5eed1234);
    const rng = prng.random();
    for (4..60) |i| {
        pts[i] = .{
            .x = 5.0 + rng.float(f32) * 90.0,
            .y = 5.0 + rng.float(f32) * 90.0,
        };
    }
    // Collinear edge points & duplicates
    pts[60] = .{ .x = 50, .y = 0 };
    pts[61] = .{ .x = 100, .y = 50 };
    pts[62] = .{ .x = 0, .y = 0 };
    pts[63] = .{ .x = math.nan(f32), .y = 10.0 };

    var hull: [64]Vec2 = undefined;
    const n = convexHull(&pts, &hull);
    try std.testing.expectEqual(@as(usize, 4), n);
    // Verify strictly CCW
    for (0..n) |i| {
        const a = hull[i];
        const b = hull[(i + 1) % n];
        const c = hull[(i + 2) % n];
        try std.testing.expect(orient2d(a.x, a.y, b.x, b.y, c.x, c.y) > 0.0);
    }
    // Verify in-place aliasing works identically
    const n_inplace = convexHull(&pts, &pts);
    try std.testing.expectEqual(@as(usize, 4), n_inplace);
}

test "simplifyRdp simplification ratio and strict epsilon error bound" {
    var wave: [500]Vec2 = undefined;
    for (0..wave.len) |i| {
        const t = @as(f32, @floatFromInt(i)) / 499.0;
        wave[i] = .{
            .x = t * 400.0,
            .y = @sin(t * 2.0 * math.pi) * 40.0 + @sin(t * 60.0) * 0.35,
        };
    }
    const eps: f32 = 1.5;
    var out: [500]Vec2 = undefined;
    const out_n = simplifyRdp(&wave, eps, &out);

    // Must achieve strong compression while keeping endpoints
    try std.testing.expect(out_n >= 4 and out_n < 80);
    try std.testing.expectEqual(wave[0].x, out[0].x);
    try std.testing.expectEqual(wave[wave.len - 1].x, out[out_n - 1].x);

    // Verify EVERY original point lies within <= eps of the simplified polyline
    for (wave) |p| {
        var best_d2: f64 = math.inf(f64);
        for (0..out_n - 1) |j| {
            const d2 = pointToSegmentDistSq(p.x, p.y, out[j].x, out[j].y, out[j + 1].x, out[j + 1].y);
            if (d2 < best_d2) best_d2 = d2;
        }
        try std.testing.expect(@sqrt(best_d2) <= @as(f64, eps) + 1e-4);
    }
}

test "analytic SDFs and IQ polynomial smin" {
    // Rounded box center is negative, boundary is 0, outside is positive
    try std.testing.expectApproxEqAbs(@as(f32, -10.0), sdfRoundedBox(0, 0, 20, 10, 4), 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), sdfRoundedBox(20, 0, 20, 10, 4), 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 5.0), sdfRoundedBox(25, 0, 20, 10, 4), 1e-4);

    // Segment SDF
    try std.testing.expectApproxEqAbs(@as(f32, 3.0), sdfSegment(5, 3, 0, 0, 10, 0), 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 5.0), sdfSegment(-3, 4, 0, 0, 10, 0), 1e-4);

    // Smooth-min: symmetric, <= min(a,b), blends smoothly when |a-b| < k
    const s = sdfSmin(1.0, 1.0, 4.0);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), s, 1e-5);
    try std.testing.expectApproxEqAbs(sdfSmin(2.0, 3.0, 4.0), sdfSmin(3.0, 2.0, 4.0), 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), sdfSmin(1.0, 10.0, 4.0), 1e-6);
}

test "BVH 2D 1000-item exact parity vs brute-force rect query and raycast" {
    var prng = std.Random.DefaultPrng.init(0xC0FFEE42);
    const rng = prng.random();

    const N: usize = 1000;
    var rects: [N]Rect = undefined;
    var ids: [N]u32 = undefined;
    for (0..N) |i| {
        rects[i] = .{
            .x = rng.float(f32) * 2000.0 - 1000.0,
            .y = rng.float(f32) * 2000.0 - 1000.0,
            .w = 5.0 + rng.float(f32) * 45.0,
            .h = 5.0 + rng.float(f32) * 45.0,
        };
        ids[i] = @intCast(i + 100);
    }

    var bvh: Bvh2D = .{};
    bvh.build(&rects, &ids);
    try std.testing.expectEqual(@as(u32, N), bvh.item_count);
    try std.testing.expect(bvh.node_count > 0 and bvh.node_count <= BVH_MAX_NODES);

    // 64 random rect queries vs brute force
    var bvh_hits: [N]u32 = undefined;
    var bf_hits: [N]u32 = undefined;
    for (0..64) |_| {
        const q = Rect{
            .x = rng.float(f32) * 1800.0 - 900.0,
            .y = rng.float(f32) * 1800.0 - 900.0,
            .w = 20.0 + rng.float(f32) * 350.0,
            .h = 20.0 + rng.float(f32) * 350.0,
        };
        const bvh_n = bvh.queryRect(q, &bvh_hits);

        var bf_n: usize = 0;
        for (rects, 0..) |r, i| {
            if (r.x <= q.x + q.w and r.x + r.w >= q.x and r.y <= q.y + q.h and r.y + r.h >= q.y) {
                bf_hits[bf_n] = ids[i];
                bf_n += 1;
            }
        }
        try std.testing.expectEqual(bf_n, bvh_n);

        // Sort both hit lists and verify exact set equality
        std.mem.sort(u32, bvh_hits[0..bvh_n], {}, std.sort.asc(u32));
        std.mem.sort(u32, bf_hits[0..bf_n], {}, std.sort.asc(u32));
        try std.testing.expectEqualSlices(u32, bf_hits[0..bf_n], bvh_hits[0..bvh_n]);
    }

    // 100 random rays (including axis-aligned dx=0 and dy=0) vs brute force
    for (0..100) |ri| {
        const ox = rng.float(f32) * 2200.0 - 1100.0;
        const oy = rng.float(f32) * 2200.0 - 1100.0;
        var dx: f32 = undefined;
        var dy: f32 = undefined;
        if (ri == 0) {
            dx = 0.0;
            dy = 1.0;
        } else if (ri == 1) {
            dx = 1.0;
            dy = 0.0;
        } else {
            const ang = rng.float(f32) * 2.0 * math.pi;
            dx = @cos(ang);
            dy = @sin(ang);
        }
        const max_t: f32 = 2500.0;
        const bvh_res = bvh.raycast(ox, oy, dx, dy, max_t);

        const inv_dx: f32 = if (dx != 0.0) 1.0 / dx else 0.0;
        const inv_dy: f32 = if (dy != 0.0) 1.0 / dy else 0.0;
        var bf_found = false;
        var bf_t: f32 = max_t;
        var bf_id: u32 = 0;
        for (rects, 0..) |r, i| {
            if (Bvh2D.rayAabbSlab(r.x, r.y, r.x + r.w, r.y + r.h, ox, oy, dx, dy, inv_dx, inv_dy, bf_t)) |t| {
                if (!bf_found or t < bf_t or (t == bf_t and ids[i] < bf_id)) {
                    bf_found = true;
                    bf_t = t;
                    bf_id = ids[i];
                }
            }
        }

        try std.testing.expectEqual(bf_found, bvh_res != null);
        if (bf_found) {
            try std.testing.expectEqual(bf_id, bvh_res.?.id);
            try std.testing.expectApproxEqAbs(bf_t, bvh_res.?.t, 1e-4);
        }
    }
}

test "OneEuroFilter suppresses slow jitter and tracks fast motion with low lag" {
    var f = OneEuroFilter.init(1.0, 0.05, 1.0);
    const dt: f32 = 1.0 / 120.0;

    // 1. Slow jitter suppression around 100.0
    var max_dev: f32 = 0.0;
    for (0..240) |i| {
        const noise: f32 = if ((i & 1) == 0) 2.0 else -2.0;
        const y = f.step(100.0 + noise, dt);
        if (i >= 120) {
            max_dev = @max(max_dev, @abs(y - 100.0));
        }
    }
    try std.testing.expect(max_dev < 0.35); // Massive jitter attenuation

    // 2. Fast ramp tracks closely with low lag
    var target: f32 = 100.0;
    var y_fast: f32 = 100.0;
    for (0..60) |_| {
        target += 25.0; // 3000 px/sec fast stroke
        y_fast = f.step(target, dt);
    }
    try std.testing.expect(@abs(target - y_fast) < 12.0);

    // 3. NaN / zero-dt resilience
    const prev = y_fast;
    try std.testing.expectEqual(prev, f.step(math.nan(f32), dt));
    try std.testing.expectEqual(prev, f.step(999.0, 0.0));
    try std.testing.expectEqual(prev, f.step(999.0, -0.01));
}

test "XPBD chain stability over 1000 steps with NaN/Inf guards and bounds" {
    var world: XpbdWorld = .{};
    world.init(0.0, 980.0, 0.35);
    world.setBounds(.{ .x = 0.0, .y = 0.0, .w = 800.0, .h = 600.0 }, 0.4);

    // Create a 12-link hanging elastic rope pinned at (400, 40)
    const links: u32 = 12;
    const seg_len: f32 = 24.0;
    for (0..links) |i| {
        const idx = world.addParticle(400.0 + @as(f32, @floatFromInt(i)) * seg_len, 40.0, if (i == 0) 0.0 else 1.0, 6.0);
        try std.testing.expectEqual(@as(i32, @intCast(i)), idx);
        if (i > 0) {
            const c = world.addDistanceConstraint(@intCast(i - 1), @intCast(i), seg_len, 1e-5);
            try std.testing.expect(c >= 0);
        }
    }

    // Apply sideways impulse and run 1000 frames at 120Hz (8 substeps)
    world.impulse(links - 1, 1200.0, -300.0);
    // Inject non-finite calls to verify guards
    world.impulse(links - 1, math.nan(f32), math.inf(f32));
    world.step(math.nan(f32), 4);
    world.step(-1.0, 4);

    for (0..1000) |_| {
        world.step(1.0 / 120.0, 8);
    }

    // Verify anchor stayed pinned, all particles finite & inside bounds, and link lengths preserved
    try std.testing.expectApproxEqAbs(@as(f32, 400.0), world.particles[0].x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 40.0), world.particles[0].y, 1e-5);
    for (0..links) |i| {
        const p = world.particles[i];
        try std.testing.expect(math.isFinite(p.x) and math.isFinite(p.y));
        try std.testing.expect(math.isFinite(p.vx) and math.isFinite(p.vy));
        try std.testing.expect(p.x >= 0.0 and p.x <= 800.0);
        try std.testing.expect(p.y >= 0.0 and p.y <= 600.0);
        if (i > 0) {
            const prev = world.particles[i - 1];
            const dist = @sqrt((p.x - prev.x) * (p.x - prev.x) + (p.y - prev.y) * (p.y - prev.y));
            try std.testing.expect(@abs(dist - seg_len) < 2.0);
        }
    }
    // Chain should hang downwards below anchor
    try std.testing.expect(world.particles[links - 1].y > 250.0);
}

test "Regression: orient2d 1e300 scale, convexHull large path, BVH equal centroids & subnormal ray, XPBD subnormal mass" {
    // Extreme 1e300 coordinates must not overflow f64 products with 2^-520 scaling
    try std.testing.expect(orient2d(0.0, 0.0, 1.0e300, 0.0, 0.0, 1.0e300) > 0.0);
    try std.testing.expect(orient2d(0.0, 0.0, 0.0, 1.0e300, 1.0e300, 0.0) < 0.0);

    // convexHull large path (> 256 points) matches exact outer square
    var big_pts: [400]Vec2 = undefined;
    big_pts[0] = .{ .x = -10, .y = -10 };
    big_pts[1] = .{ .x = 10, .y = -10 };
    big_pts[2] = .{ .x = 10, .y = 10 };
    big_pts[3] = .{ .x = -10, .y = 10 };
    for (4..400) |i| {
        const f: f32 = @floatFromInt(i);
        big_pts[i] = .{ .x = @sin(f) * 5.0, .y = @cos(f * 1.3) * 5.0 };
    }
    var hull_out: [400]Vec2 = undefined;
    try std.testing.expectEqual(@as(usize, 4), convexHull(&big_pts, &hull_out));

    // BVH with 256 identical-centroid rects builds cleanly (O(N)) and returns all hits
    var same_rects: [256]Rect = undefined;
    for (0..256) |i| {
        const s: f32 = @as(f32, @floatFromInt((i % 8) + 1)) * 2.0;
        same_rects[i] = .{ .x = 50.0 - s * 0.5, .y = 50.0 - s * 0.5, .w = s, .h = s };
    }
    var bvh: Bvh2D = .{};
    bvh.build(&same_rects, null);
    var hits: [256]u32 = undefined;
    try std.testing.expectEqual(@as(usize, 256), bvh.queryRect(.{ .x = 49.5, .y = 49.5, .w = 1.0, .h = 1.0 }, &hits));

    // Subnormal ray direction dx=1e-40 starting right on AABB left edge x=0 must hit (no 0*Inf=NaN miss)
    const box = [_]Rect{.{ .x = 0.0, .y = 10.0, .w = 20.0, .h = 20.0 }};
    bvh.build(&box, null);
    const sub_hit = bvh.raycast(0.0, 0.0, 1.0e-40, 1.0, 100.0);
    try std.testing.expect(sub_hit != null);
    try std.testing.expectApproxEqAbs(@as(f32, 10.0), sub_hit.?.t, 1e-4);

    // Corrupted BVH node_count/item_count never panics
    bvh.node_count = 99999;
    bvh.item_count = 99999;
    _ = bvh.queryRect(.{ .x = 0, .y = 0, .w = 10, .h = 10 }, &hits);

    // OneEuroFilter huge jump clamps f32 derivative safely (no Inf in dx_prev)
    var euro = OneEuroFilter.init(1.0, 0.05, 1.0);
    _ = euro.step(-1.0e37, 0.016);
    const out_e = euro.step(1.0e37, 1.0e-5);
    try std.testing.expect(math.isFinite(out_e) and math.isFinite(euro.dx_prev));

    // XPBD subnormal mass (1e-40 -> 1/mass=+Inf) treated safely as static; tiny dt rigid constraint stays finite
    var world: XpbdWorld = .{};
    world.init(0.0, 980.0, 0.2);
    const p0 = world.addParticle(0.0, 0.0, 1.0e-40, 2.0);
    const p1 = world.addParticle(10.0, 0.0, 1.0, 2.0);
    try std.testing.expect(p0 == 0 and p1 == 1);
    try std.testing.expectEqual(@as(f32, 0.0), world.particles[0].inv_mass);
    try std.testing.expect(world.particles[0].pinned);
    _ = world.addDistanceConstraint(0, 1, 10.0, 0.0);
    world.step(1.0e-8, 32);
    world.step(1.0 / 120.0, 4);
    try std.testing.expect(math.isFinite(world.particles[1].x) and math.isFinite(world.particles[1].y));

    // C-ABI struct layout parity checks (must match _Static_assert in tests/test_geom_physics.c)
    try std.testing.expectEqual(@as(usize, 8), @sizeOf(Vec2));
    try std.testing.expectEqual(@as(usize, 24), @sizeOf(BvhNode));
    try std.testing.expectEqual(@as(usize, 20), @sizeOf(BvhItem));
    try std.testing.expectEqual(@as(usize, 69640), @sizeOf(Bvh2D));
    try std.testing.expectEqual(@as(usize, 24), @sizeOf(OneEuroFilter));
    try std.testing.expectEqual(@as(usize, 36), @sizeOf(XpbdParticle));
    try std.testing.expectEqual(@as(usize, 20), @sizeOf(XpbdDistConstraint));
    try std.testing.expectEqual(@as(usize, 9772), @sizeOf(XpbdWorld));
}
