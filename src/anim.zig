const std = @import("std");
const math = std.math;

pub const Spring1D = extern struct {
    x: f32 = 0.0,
    v: f32 = 0.0,
};

pub const Spring2D = extern struct {
    x: f32 = 0.0,
    y: f32 = 0.0,
    vx: f32 = 0.0,
    vy: f32 = 0.0,
};

pub const SpringConfig = extern struct {
    omega: f32,
    zeta: f32,

    pub const snappy: SpringConfig = .{ .omega = 32.0, .zeta = 1.0 };
    pub const smooth: SpringConfig = .{ .omega = 20.0, .zeta = 1.0 };
    pub const bouncy: SpringConfig = .{ .omega = 24.0, .zeta = 0.62 };
    pub const gentle: SpringConfig = .{ .omega = 14.0, .zeta = 1.0 };
    pub const stiff: SpringConfig = .{ .omega = 44.0, .zeta = 0.92 };
};

pub const ScrollPhysics = extern struct {
    pos: f32 = 0.0,
    vel: f32 = 0.0,
    min_pos: f32 = 0.0,
    max_pos: f32 = 0.0,
    decel_rate: f32 = 5.2,
    rubber_omega: f32 = 24.0,
};

pub const ScrollView = extern struct {
    x: f32 = 0.0,
    y: f32 = 0.0,
    vx: f32 = 0.0,
    vy: f32 = 0.0,
    content_w: f32 = 0.0,
    content_h: f32 = 0.0,
    viewport_w: f32 = 0.0,
    viewport_h: f32 = 0.0,
    decel_rate: f32 = 5.2,
    rubber_omega: f32 = 24.0,
    target_omega: f32 = 18.0,
    rubber_coeff: f32 = 0.55,
    snap_x: f32 = 0.0,
    snap_y: f32 = 0.0,
    target_x: f32 = 0.0,
    target_y: f32 = 0.0,
    drag_raw_x: f32 = 0.0,
    drag_raw_y: f32 = 0.0,
    has_target_x: bool = false,
    has_target_y: bool = false,
    dragging: bool = false,
    active: bool = false,
};

pub const EaseKind = enum(c_int) {
    linear = 0,
    smoothstep = 1,
    smootherstep = 2,
    in_quad = 3,
    out_quad = 4,
    in_out_quad = 5,
    in_cubic = 6,
    out_cubic = 7,
    in_out_cubic = 8,
    out_expo = 9,
    out_back = 10,
    out_elastic = 11,
};

pub const MAX_TWEENS = 64;
pub const Tween = extern struct {
    id: u32 = 0,
    from: f32 = 0,
    to: f32 = 0,
    value: f32 = 0,
    elapsed: f32 = 0,
    delay: f32 = 0,
    duration: f32 = 0.001,
    ease: EaseKind = .linear,
    active: bool = false,
    loop: bool = false,
    ping_pong: bool = false,
};

pub const Timeline = extern struct {
    slots: [MAX_TWEENS]Tween = @splat(.{}),
    next_id: u32 = 1,
};

pub const Shake = extern struct {
    trauma: f32 = 0,
    decay_rate: f32 = 4.2,
    freq_hz: f32 = 26.0,
    phase: f32 = 0,
    offset_x: f32 = 0,
    offset_y: f32 = 0,
};

pub const MAX_RIPPLES = 16;
pub const Ripple = extern struct {
    x: f32 = 0,
    y: f32 = 0,
    radius: f32 = 0,
    max_radius: f32 = 48,
    age: f32 = 0,
    duration: f32 = 0.42,
    r: f32 = 0,
    g: f32 = 0,
    b: f32 = 0,
    a: f32 = 0,
    active: bool = false,
};

pub const RipplePool = extern struct {
    items: [MAX_RIPPLES]Ripple = @splat(.{}),
    cursor: c_int = 0,
};

pub const MAX_PARTICLES = 256;
pub const Particle = extern struct {
    x: f32 = 0,
    y: f32 = 0,
    vx: f32 = 0,
    vy: f32 = 0,
    size: f32 = 4,
    age: f32 = 0,
    lifetime: f32 = 1,
    r: f32 = 1,
    g: f32 = 1,
    b: f32 = 1,
    a: f32 = 1,
    drag: f32 = 2.2,
    gravity: f32 = 420,
    active: bool = false,
};

pub const ParticlePool = extern struct {
    items: [MAX_PARTICLES]Particle = @splat(.{}),
    cursor: c_int = 0,
    rng_state: u32 = 0xC0FFEE42,
};

inline fn clampf(v: f32, lo: f32, hi: f32) f32 {
    if (!math.isFinite(v)) return lo;
    return @min(hi, @max(lo, v));
}

inline fn safeNonNeg(v: f32) f32 {
    return if (math.isFinite(v) and v > 0.0) v else 0.0;
}

fn xorshift32(state: *u32) u32 {
    var x = state.*;
    if (x == 0) x = 0xA511E9B3;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    state.* = x;
    return x;
}

fn rand01(state: *u32) f32 {
    return @as(f32, @floatFromInt(xorshift32(state) & 0xFFFFFF)) / @as(f32, @floatFromInt(@as(u32, 0x1000000)));
}

/// Exact closed-form critically damped harmonic oscillator (zeta = 1.0, timestep-invariant).
pub fn springCriticalStep(x: *f32, v: *f32, target: f32, omega: f32, dt_in: f32) void {
    if (!math.isFinite(target)) return;
    if (!math.isFinite(x.*)) x.* = target;
    if (!math.isFinite(v.*)) v.* = 0.0;
    if (!math.isFinite(dt_in) or dt_in <= 0.0) return;
    if (!math.isFinite(omega)) {
        if (omega > 0.0) {
            x.* = target;
            v.* = 0.0;
        }
        return;
    }
    const dt = @min(dt_in, 0.12);
    if (omega <= 0.001) {
        x.* = target;
        v.* = 0.0;
        return;
    }
    const wdt = omega * dt;
    if (wdt > 40.0) {
        x.* = target;
        v.* = 0.0;
        return;
    }
    const e = @exp(-wdt);
    const dx = x.* - target;
    const c2 = v.* + omega * dx;
    x.* = target + e * (dx + c2 * dt);
    v.* = e * (v.* - omega * c2 * dt);
}

/// Critically damped smooth chase helper (1-line UI interpolation, no overshoot).
pub fn smoothDamp(current_in: f32, target: f32, velocity: *f32, smooth_time_in: f32, max_speed: f32, dt_in: f32) f32 {
    if (!math.isFinite(target)) return if (math.isFinite(current_in)) current_in else 0.0;
    const current = if (math.isFinite(current_in)) current_in else target;
    if (!math.isFinite(velocity.*)) velocity.* = 0.0;
    if (!math.isFinite(dt_in) or dt_in <= 0.0) return current;
    if (!math.isFinite(smooth_time_in) or smooth_time_in <= 1e-4) {
        velocity.* = 0.0;
        return target;
    }

    const dt = @min(dt_in, 0.12);
    const smooth_time = @max(smooth_time_in, 1e-4);
    const omega = 2.0 / smooth_time;
    const wdt = omega * dt;
    if (wdt > 40.0) {
        velocity.* = 0.0;
        return target;
    }

    var change = current - target;
    if (math.isFinite(max_speed) and max_speed > 0.0) {
        const max_change = max_speed * smooth_time;
        change = @min(max_change, @max(-max_change, change));
    }
    const clamped_target = current - change;

    const e = @exp(-wdt);
    const c2 = velocity.* + omega * change;
    var output = clamped_target + e * (change + c2 * dt);
    var new_vel = e * (velocity.* - omega * c2 * dt);

    // Guarantee zero overshoot past original target
    if ((target - current > 0.0) == (output > target)) {
        output = target;
        new_vel = 0.0;
    }
    velocity.* = new_vel;
    return output;
}

/// General analytical damped harmonic oscillator (under / critical / over damped).
pub fn springStep(s: *Spring1D, target: f32, cfg: SpringConfig, dt_in: f32) void {
    if (!math.isFinite(target)) return;
    if (!math.isFinite(s.x)) s.x = target;
    if (!math.isFinite(s.v)) s.v = 0.0;
    if (!math.isFinite(dt_in) or dt_in <= 0.0) return;
    if (!math.isFinite(cfg.omega) or !math.isFinite(cfg.zeta)) return;
    const dt = @min(dt_in, 0.12);

    const w = cfg.omega;
    const z = @max(cfg.zeta, 0.02);
    if (w <= 0.001) {
        s.x = target;
        s.v = 0.0;
        return;
    }
    if (@abs(z - 1.0) < 1e-4) {
        springCriticalStep(&s.x, &s.v, target, w, dt);
        return;
    }

    const dx: f64 = @as(f64, s.x) - @as(f64, target);
    const v0: f64 = s.v;
    const w64: f64 = w;
    const z64: f64 = z;
    const dt64: f64 = dt;
    if (z < 1.0) {
        if (z64 * w64 * dt64 > 40.0) {
            s.x = target;
            s.v = 0.0;
            return;
        }
        const wd = w64 * @sqrt(1.0 - z64 * z64);
        const decay = @exp(-z64 * w64 * dt64);
        const a_coeff = dx;
        const b_coeff = (v0 + z64 * w64 * dx) / wd;
        const c = @cos(wd * dt64);
        const sn = @sin(wd * dt64);
        const nx: f32 = @floatCast(@as(f64, target) + decay * (a_coeff * c + b_coeff * sn));
        const nv: f32 = @floatCast(decay * ((b_coeff * wd - z64 * w64 * a_coeff) * c - (a_coeff * wd + z64 * w64 * b_coeff) * sn));
        if (math.isFinite(nx) and math.isFinite(nv)) {
            s.x = nx;
            s.v = nv;
        } else {
            s.x = target;
            s.v = 0.0;
        }
    } else {
        const z_clamped: f64 = @min(z64, 1e6);
        const sq = @sqrt(z_clamped * z_clamped - 1.0);
        const z_plus_sq = z_clamped + sq;
        const r1 = -w64 / z_plus_sq;
        const r2 = -w64 * z_plus_sq;
        if (-r1 * dt64 > 40.0 or !math.isFinite(r1) or !math.isFinite(r2) or r2 == r1) {
            s.x = target;
            s.v = 0.0;
            return;
        }
        const c2 = (v0 - r1 * dx) / (r2 - r1);
        const c1 = dx - c2;
        const e1 = @exp(r1 * dt64);
        const e2 = @exp(@max(r2 * dt64, -80.0));
        const nx: f32 = @floatCast(@as(f64, target) + c1 * e1 + c2 * e2);
        const nv: f32 = @floatCast(c1 * r1 * e1 + c2 * r2 * e2);
        if (math.isFinite(nx) and math.isFinite(nv)) {
            s.x = nx;
            s.v = nv;
        } else {
            s.x = target;
            s.v = 0.0;
        }
    }
}

/// SIMD-accelerated 2D analytical spring step using Zig @Vector(2, f32).
pub fn spring2DStep(s: *Spring2D, tx: f32, ty: f32, cfg: SpringConfig, dt_in: f32) void {
    const Vec2 = @Vector(2, f32);
    if (!math.isFinite(tx) or !math.isFinite(ty)) return;
    if (!math.isFinite(s.x)) s.x = tx;
    if (!math.isFinite(s.y)) s.y = ty;
    if (!math.isFinite(s.vx)) s.vx = 0;
    if (!math.isFinite(s.vy)) s.vy = 0;
    if (!math.isFinite(dt_in) or dt_in <= 0.0) return;
    if (!math.isFinite(cfg.omega) or !math.isFinite(cfg.zeta)) return;
    const dt = @min(dt_in, 0.12);

    const w = cfg.omega;
    const z = @max(cfg.zeta, 0.02);
    const pos = Vec2{ s.x, s.y };
    const vel = Vec2{ s.vx, s.vy };
    const tgt = Vec2{ tx, ty };

    if (w <= 0.001) {
        s.x = tx;
        s.y = ty;
        s.vx = 0;
        s.vy = 0;
        return;
    }
    const dx = pos - tgt;
    if (@abs(z - 1.0) < 1e-4) {
        if (w * dt > 40.0) {
            s.x = tx;
            s.y = ty;
            s.vx = 0;
            s.vy = 0;
            return;
        }
        const e: Vec2 = @splat(@exp(-w * dt));
        const wv: Vec2 = @splat(w);
        const dtv: Vec2 = @splat(dt);
        const c2 = vel + wv * dx;
        const npos = tgt + e * (dx + c2 * dtv);
        const nvel = e * (vel - wv * c2 * dtv);
        s.x = npos[0];
        s.y = npos[1];
        s.vx = nvel[0];
        s.vy = nvel[1];
    } else {
        var sx = Spring1D{ .x = s.x, .v = s.vx };
        var sy = Spring1D{ .x = s.y, .v = s.vy };
        springStep(&sx, tx, cfg, dt);
        springStep(&sy, ty, cfg, dt);
        s.x = sx.x;
        s.vx = sx.v;
        s.y = sy.x;
        s.vy = sy.v;
    }
}

pub fn ease(kind: EaseKind, t_in: f32) f32 {
    const t = clampf(t_in, 0.0, 1.0);
    return switch (kind) {
        .linear => t,
        .smoothstep => t * t * (3.0 - 2.0 * t),
        .smootherstep => t * t * t * (t * (t * 6.0 - 15.0) + 10.0),
        .in_quad => t * t,
        .out_quad => 1.0 - (1.0 - t) * (1.0 - t),
        .in_out_quad => if (t < 0.5) 2.0 * t * t else 1.0 - math.pow(f32, -2.0 * t + 2.0, 2.0) * 0.5,
        .in_cubic => t * t * t,
        .out_cubic => blk: {
            const u = 1.0 - t;
            break :blk 1.0 - u * u * u;
        },
        .in_out_cubic => if (t < 0.5) 4.0 * t * t * t else 1.0 - math.pow(f32, -2.0 * t + 2.0, 3.0) * 0.5,
        .out_expo => if (t >= 1.0) 1.0 else 1.0 - @exp2(-10.0 * t),
        .out_back => blk: {
            const c1: f32 = 1.70158;
            const c3: f32 = c1 + 1.0;
            const u = t - 1.0;
            break :blk 1.0 + c3 * u * u * u + c1 * u * u;
        },
        .out_elastic => blk: {
            if (t <= 0.0) break :blk 0.0;
            if (t >= 1.0) break :blk 1.0;
            const c4: f32 = (2.0 * math.pi) / 3.0;
            break :blk @exp2(-10.0 * t) * @sin((t * 10.0 - 0.75) * c4) + 1.0;
        },
    };
}

pub fn cubicBezier(x1_in: f32, y1_in: f32, x2_in: f32, y2_in: f32, t_in: f32) f32 {
    const t = clampf(t_in, 0.0, 1.0);
    if (t <= 0.0 or t >= 1.0) return t;
    if (!math.isFinite(x1_in) or !math.isFinite(y1_in) or !math.isFinite(x2_in) or !math.isFinite(y2_in)) {
        return t;
    }
    const x1: f64 = clampf(x1_in, 0.0, 1.0);
    const x2: f64 = clampf(x2_in, 0.0, 1.0);
    const y1: f64 = y1_in;
    const y2: f64 = y2_in;
    const td: f64 = t;

    const ax = 3.0 * x1 - 3.0 * x2 + 1.0;
    const bx = 3.0 * x2 - 6.0 * x1;
    const cx = 3.0 * x1;

    // Bracketed Newton-Raphson with bisection fallback guarantees < 1e-6 convergence
    // even on steep / zero-slope curves such as cubic-bezier(0, 0, 0, 1) or (1, 0, 0, 1).
    var lo: f64 = 0.0;
    var hi: f64 = 1.0;
    var u: f64 = td;
    for (0..12) |_| {
        const x = ((ax * u + bx) * u + cx) * u - td;
        if (@abs(x) < 1e-6) break;
        if (x < 0.0) lo = u else hi = u;
        const dx = (3.0 * ax * u + 2.0 * bx) * u + cx;
        if (@abs(dx) >= 1e-6) {
            const cand = u - x / dx;
            if (cand > lo and cand < hi) {
                u = cand;
                continue;
            }
        }
        u = 0.5 * (lo + hi);
    }

    const ay = 3.0 * y1 - 3.0 * y2 + 1.0;
    const by = 3.0 * y2 - 6.0 * y1;
    const cy = 3.0 * y1;
    const res: f32 = @floatCast(((ay * u + by) * u + cy) * u);
    return if (math.isFinite(res)) res else t;
}

pub fn catmullRom(p0: f32, p1: f32, p2: f32, p3: f32, t_in: f32) f32 {
    if (!math.isFinite(p0) or !math.isFinite(p1) or !math.isFinite(p2) or !math.isFinite(p3)) return 0.0;
    const t = clampf(t_in, 0.0, 1.0);
    const t2 = t * t;
    const t3 = t2 * t;
    const res = 0.5 * ((2.0 * p1) +
        (-p0 + p2) * t +
        (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 +
        (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3);
    return if (math.isFinite(res)) res else 0.0;
}

pub fn staggerProgress(master_t: f32, index: i32, count: i32, overlap_in: f32) f32 {
    if (count <= 1) return clampf(master_t, 0.0, 1.0);
    const overlap = clampf(overlap_in, 0.0, 0.92);
    const step = (1.0 - overlap) / @as(f32, @floatFromInt(count));
    const width = 1.0 - step * @as(f32, @floatFromInt(count - 1));
    const start = step * @as(f32, @floatFromInt(index));
    return clampf((master_t - start) / @max(width, 0.001), 0.0, 1.0);
}

// =========================================================================
// ScrollView 1D/2D Spring Physics Helpers
// =========================================================================
inline fn scrollViewMaxX(sv: *const ScrollView) f32 {
    return @max(0.0, safeNonNeg(sv.content_w) - safeNonNeg(sv.viewport_w));
}

inline fn scrollViewMaxY(sv: *const ScrollView) f32 {
    return @max(0.0, safeNonNeg(sv.content_h) - safeNonNeg(sv.viewport_h));
}

fn snapDetent(projected: f32, max_pos: f32, snap: f32) f32 {
    const clamped = clampf(projected, 0.0, max_pos);
    if (!math.isFinite(snap) or snap <= 0.0) return clamped;
    return clampf(@round(clamped / snap) * snap, 0.0, max_pos);
}

fn axisPosEps(ref_pos: f32) f32 {
    // At large f32 offsets (e.g. 100k-row VirtualList at 3.2M pt, 1 ULP = 0.25pt),
    // scale settle epsilon above 1 ULP so springs always settle to 0% idle GPU.
    return @max(@as(f32, 0.25), @abs(ref_pos) * 2.5e-7);
}

fn axisVelEps(ref_pos: f32, omega: f32) f32 {
    // A critical spring quantized to 1 f32 ULP at large offsets has a restoring limit-cycle
    // velocity of ~0.5 * omega * ULP. Scale velocity settle threshold cleanly above that floor.
    const ulp = @abs(ref_pos) * 1.1920929e-7;
    return @max(@as(f32, 1.0), ulp * omega * 1.5);
}

fn inverseRubberBand(rubber: f32, dimension: f32, coeff: f32) f32 {
    if (!math.isFinite(rubber) or !math.isFinite(dimension) or dimension <= 1.0) return 0.0;
    const c = if (math.isFinite(coeff) and coeff > 0.0) coeff else 0.55;
    const sign: f32 = if (rubber < 0.0) -1.0 else 1.0;
    const ar = @min(@abs(rubber), dimension * 0.95);
    return sign * (ar * dimension) / (c * (dimension - ar));
}

fn stepScrollAxis(
    pos: *f32,
    vel: *f32,
    target: *f32,
    has_target: *bool,
    max_pos: f32,
    snap: f32,
    decel_rate: f32,
    rubber_omega: f32,
    target_omega: f32,
    dt: f32,
) bool {
    if (!math.isFinite(pos.*)) pos.* = 0.0;
    if (!math.isFinite(vel.*)) vel.* = 0.0;
    const r = if (math.isFinite(decel_rate) and decel_rate > 0.1) decel_rate else 5.2;
    const rw = if (math.isFinite(rubber_omega) and rubber_omega > 0.1) rubber_omega else 24.0;
    const tw = if (math.isFinite(target_omega) and target_omega > 0.1) target_omega else 18.0;

    if (has_target.*) {
        const tgt = clampf(target.*, 0.0, max_pos);
        target.* = tgt;
        const eps = axisPosEps(tgt);
        const veps = axisVelEps(tgt, tw);
        springCriticalStep(pos, vel, tgt, tw, dt);
        if (@abs(pos.* - tgt) <= eps and @abs(vel.*) <= veps) {
            pos.* = tgt;
            vel.* = 0.0;
            has_target.* = false;
            return false;
        }
        return true;
    }

    if (pos.* < 0.0) {
        springCriticalStep(pos, vel, 0.0, rw, dt);
        if (@abs(pos.*) <= 0.25 and @abs(vel.*) < 1.0) {
            pos.* = 0.0;
            vel.* = 0.0;
            return false;
        }
        return true;
    }

    if (pos.* > max_pos) {
        const eps = axisPosEps(max_pos);
        const veps = axisVelEps(max_pos, rw);
        springCriticalStep(pos, vel, max_pos, rw, dt);
        if (@abs(pos.* - max_pos) <= eps and @abs(vel.*) <= veps) {
            pos.* = max_pos;
            vel.* = 0.0;
            return false;
        }
        return true;
    }

    // Engage snap-to-item detent as velocity slows down inside bounds
    if (math.isFinite(snap) and snap > 0.0 and @abs(vel.*) < 120.0) {
        const projected = pos.* + vel.* / r;
        const detent = snapDetent(projected, max_pos, snap);
        const eps = axisPosEps(detent);
        const veps = axisVelEps(detent, tw);
        if (@abs(pos.* - detent) > eps or @abs(vel.*) > veps) {
            target.* = detent;
            has_target.* = true;
            springCriticalStep(pos, vel, detent, tw, dt);
            if (@abs(pos.* - detent) <= eps and @abs(vel.*) <= veps) {
                pos.* = detent;
                vel.* = 0.0;
                has_target.* = false;
                return false;
            }
            return true;
        } else {
            pos.* = detent;
            vel.* = 0.0;
            return false;
        }
    }

    if (@abs(vel.*) < 1.0) {
        vel.* = 0.0;
        return false;
    }

    const decay = @exp(-r * dt);
    pos.* += vel.* * (1.0 - decay) / r;
    vel.* *= decay;
    if (pos.* < 0.0 or pos.* > max_pos) vel.* *= 0.45;
    return @abs(vel.*) >= 1.0 or pos.* < 0.0 or pos.* > max_pos;
}

// =========================================================================
// C-ABI Exports (mf_anim.h)
// =========================================================================
export fn mf_spring_critical_step(x: ?*f32, v: ?*f32, target: f32, omega: f32, dt: f32) void {
    springCriticalStep(x orelse return, v orelse return, target, omega, dt);
}

export fn mf_spring_step(s: ?*Spring1D, target: f32, cfg: SpringConfig, dt: f32) void {
    springStep(s orelse return, target, cfg, dt);
}

export fn mf_spring2d_step(s: ?*Spring2D, tx: f32, ty: f32, cfg: SpringConfig, dt: f32) void {
    spring2DStep(s orelse return, tx, ty, cfg, dt);
}

export fn mf_smooth_damp(current: f32, target: f32, velocity: ?*f32, smooth_time: f32, max_speed: f32, dt: f32) f32 {
    var local_vel: f32 = 0.0;
    const vptr = velocity orelse &local_vel;
    return smoothDamp(current, target, vptr, smooth_time, max_speed, dt);
}

export fn mf_spring_settled(s: ?*const Spring1D, target: f32, eps_x: f32, eps_v: f32) bool {
    const p = s orelse return true;
    return @abs(p.x - target) <= eps_x and @abs(p.v) <= eps_v;
}

export fn mf_spring2d_settled(s: ?*const Spring2D, tx: f32, ty: f32, eps_x: f32, eps_v: f32) bool {
    const p = s orelse return true;
    return @abs(p.x - tx) <= eps_x and @abs(p.y - ty) <= eps_x and
        @abs(p.vx) <= eps_v and @abs(p.vy) <= eps_v;
}

export fn mf_scroll_init(sp: ?*ScrollPhysics, min_pos: f32, max_pos: f32) void {
    const p = sp orelse return;
    const min_p = if (math.isFinite(min_pos)) min_pos else 0.0;
    const max_p = if (math.isFinite(max_pos)) @max(min_p, max_pos) else min_p;
    p.* = .{
        .pos = min_p,
        .vel = 0.0,
        .min_pos = min_p,
        .max_pos = max_p,
        .decel_rate = 5.2,
        .rubber_omega = 24.0,
    };
}

export fn mf_scroll_impulse(sp: ?*ScrollPhysics, delta_pos: f32, velocity_kick: f32) void {
    const p = sp orelse return;
    if (math.isFinite(delta_pos)) p.pos += delta_pos;
    if (math.isFinite(velocity_kick)) p.vel = velocity_kick;
}

export fn mf_rubber_band(offset: f32, dimension: f32, coeff: f32) f32 {
    if (!math.isFinite(offset) or !math.isFinite(dimension) or dimension <= 1.0) return 0.0;
    const sign: f32 = if (offset < 0.0) -1.0 else 1.0;
    const c = if (math.isFinite(coeff) and coeff > 0.0) coeff else 0.55;
    return sign * (1.0 - (1.0 / ((@abs(offset) * c / dimension) + 1.0))) * dimension;
}

export fn mf_scroll_step(sp: ?*ScrollPhysics, dt_in: f32) bool {
    const p = sp orelse return false;
    if (!math.isFinite(dt_in) or dt_in <= 0.0) return false;
    const min_p = if (math.isFinite(p.min_pos)) p.min_pos else 0.0;
    const max_p = if (math.isFinite(p.max_pos)) @max(min_p, p.max_pos) else min_p;
    if (!math.isFinite(p.pos)) p.pos = min_p;
    if (!math.isFinite(p.vel)) p.vel = 0.0;
    const dt = @min(dt_in, 0.1);
    const rw = if (math.isFinite(p.rubber_omega) and p.rubber_omega > 0.1) p.rubber_omega else 24.0;
    if (p.pos < min_p) {
        const eps = axisPosEps(min_p);
        const veps = axisVelEps(min_p, rw);
        springCriticalStep(&p.pos, &p.vel, min_p, rw, dt);
        if (@abs(p.pos - min_p) <= eps and @abs(p.vel) <= veps) {
            p.pos = min_p;
            p.vel = 0.0;
            return false;
        }
        return true;
    }
    if (p.pos > max_p) {
        const eps = axisPosEps(max_p);
        const veps = axisVelEps(max_p, rw);
        springCriticalStep(&p.pos, &p.vel, max_p, rw, dt);
        if (@abs(p.pos - max_p) <= eps and @abs(p.vel) <= veps) {
            p.pos = max_p;
            p.vel = 0.0;
            return false;
        }
        return true;
    }
    if (@abs(p.vel) < 1.0) {
        p.vel = 0.0;
        return false;
    }
    const r = if (math.isFinite(p.decel_rate) and p.decel_rate > 0.1) p.decel_rate else 5.2;
    const decay = @exp(-r * dt);
    p.pos += p.vel * (1.0 - decay) / r;
    p.vel *= decay;
    if (p.pos < min_p or p.pos > max_p) p.vel *= 0.45;
    return @abs(p.vel) >= 1.0 or p.pos < min_p or p.pos > max_p;
}

export fn mf_scroll_view_init(sv: ?*ScrollView, viewport_w: f32, viewport_h: f32, content_w: f32, content_h: f32) void {
    const p = sv orelse return;
    p.* = .{
        .viewport_w = safeNonNeg(viewport_w),
        .viewport_h = safeNonNeg(viewport_h),
        .content_w = safeNonNeg(content_w),
        .content_h = safeNonNeg(content_h),
    };
}

export fn mf_scroll_view_set_bounds(sv: ?*ScrollView, viewport_w: f32, viewport_h: f32, content_w: f32, content_h: f32) void {
    const p = sv orelse return;
    p.viewport_w = safeNonNeg(viewport_w);
    p.viewport_h = safeNonNeg(viewport_h);
    p.content_w = safeNonNeg(content_w);
    p.content_h = safeNonNeg(content_h);
    const mx = scrollViewMaxX(p);
    const my = scrollViewMaxY(p);
    if (p.x < 0.0 or p.x > mx or p.y < 0.0 or p.y > my) {
        p.active = true;
    }
}

export fn mf_scroll_view_set_snap(sv: ?*ScrollView, snap_x: f32, snap_y: f32) void {
    const p = sv orelse return;
    p.snap_x = safeNonNeg(snap_x);
    p.snap_y = safeNonNeg(snap_y);
}

export fn mf_scroll_view_wheel(sv: ?*ScrollView, dx: f32, dy: f32, vel_x: f32, vel_y: f32) void {
    const p = sv orelse return;
    const mx = scrollViewMaxX(p);
    const my = scrollViewMaxY(p);
    var touched = false;

    if (math.isFinite(dx) and dx != 0.0) {
        var eff_dx = dx;
        if ((p.x < 0.0 and dx < 0.0) or (p.x > mx and dx > 0.0)) eff_dx *= 0.35;
        p.x += eff_dx;
        p.has_target_x = false;
        touched = true;
    }
    if (math.isFinite(dy) and dy != 0.0) {
        var eff_dy = dy;
        if ((p.y < 0.0 and dy < 0.0) or (p.y > my and dy > 0.0)) eff_dy *= 0.35;
        p.y += eff_dy;
        p.has_target_y = false;
        touched = true;
    }
    if (math.isFinite(vel_x) and vel_x != 0.0) {
        const base_vx = if ((p.vx > 0.0 and vel_x < 0.0) or (p.vx < 0.0 and vel_x > 0.0)) @as(f32, 0.0) else p.vx;
        p.vx = clampf(base_vx + vel_x, -25000.0, 25000.0);
        p.has_target_x = false;
        touched = true;
    }
    if (math.isFinite(vel_y) and vel_y != 0.0) {
        const base_vy = if ((p.vy > 0.0 and vel_y < 0.0) or (p.vy < 0.0 and vel_y > 0.0)) @as(f32, 0.0) else p.vy;
        p.vy = clampf(base_vy + vel_y, -25000.0, 25000.0);
        p.has_target_y = false;
        touched = true;
    }
    if (touched or p.x < 0.0 or p.x > mx or p.y < 0.0 or p.y > my) {
        p.active = true;
    }
}

export fn mf_scroll_view_drag_begin(sv: ?*ScrollView) void {
    const p = sv orelse return;
    p.dragging = true;
    p.has_target_x = false;
    p.has_target_y = false;
    p.vx = 0.0;
    p.vy = 0.0;
    const mx = scrollViewMaxX(p);
    const my = scrollViewMaxY(p);
    const dim_x = @max(p.viewport_w, 100.0);
    const dim_y = @max(p.viewport_h, 100.0);
    const coeff = if (math.isFinite(p.rubber_coeff) and p.rubber_coeff > 0.0) p.rubber_coeff else 0.55;
    const sx = if (math.isFinite(p.x)) p.x else 0.0;
    const sy = if (math.isFinite(p.y)) p.y else 0.0;
    p.drag_raw_x = if (sx < 0.0)
        inverseRubberBand(sx, dim_x, coeff)
    else if (sx > mx)
        mx + inverseRubberBand(sx - mx, dim_x, coeff)
    else
        sx;
    p.drag_raw_y = if (sy < 0.0)
        inverseRubberBand(sy, dim_y, coeff)
    else if (sy > my)
        my + inverseRubberBand(sy - my, dim_y, coeff)
    else
        sy;
    p.active = true;
}

export fn mf_scroll_view_drag_move(sv: ?*ScrollView, dx: f32, dy: f32, dt: f32) void {
    const p = sv orelse return;
    if (!p.dragging) mf_scroll_view_drag_begin(p);

    const mx = scrollViewMaxX(p);
    const my = scrollViewMaxY(p);
    const sdx = if (math.isFinite(dx)) dx else 0.0;
    const sdy = if (math.isFinite(dy)) dy else 0.0;

    p.drag_raw_x += sdx;
    p.drag_raw_y += sdy;

    const dim_x = @max(p.viewport_w, 100.0);
    const dim_y = @max(p.viewport_h, 100.0);
    const coeff = if (math.isFinite(p.rubber_coeff) and p.rubber_coeff > 0.0) p.rubber_coeff else 0.55;

    if (p.drag_raw_x < 0.0) {
        p.x = mf_rubber_band(p.drag_raw_x, dim_x, coeff);
    } else if (p.drag_raw_x > mx) {
        p.x = mx + mf_rubber_band(p.drag_raw_x - mx, dim_x, coeff);
    } else {
        p.x = p.drag_raw_x;
    }

    if (p.drag_raw_y < 0.0) {
        p.y = mf_rubber_band(p.drag_raw_y, dim_y, coeff);
    } else if (p.drag_raw_y > my) {
        p.y = my + mf_rubber_band(p.drag_raw_y - my, dim_y, coeff);
    } else {
        p.y = p.drag_raw_y;
    }

    if (math.isFinite(dt) and dt > 1e-4) {
        const inst_vx = clampf(sdx / dt, -25000.0, 25000.0);
        const inst_vy = clampf(sdy / dt, -25000.0, 25000.0);
        p.vx = p.vx * 0.6 + inst_vx * 0.4;
        p.vy = p.vy * 0.6 + inst_vy * 0.4;
    }
    p.active = true;
}

export fn mf_scroll_view_drag_end(sv: ?*ScrollView, release_vx: f32, release_vy: f32) void {
    const p = sv orelse return;
    p.dragging = false;
    if (math.isFinite(release_vx)) p.vx = clampf(release_vx, -25000.0, 25000.0);
    if (math.isFinite(release_vy)) p.vy = clampf(release_vy, -25000.0, 25000.0);

    const mx = scrollViewMaxX(p);
    const my = scrollViewMaxY(p);
    const r = if (math.isFinite(p.decel_rate) and p.decel_rate > 0.1) p.decel_rate else 5.2;

    if (p.snap_x > 0.0 and p.x >= 0.0 and p.x <= mx) {
        p.target_x = snapDetent(p.x + p.vx / r, mx, p.snap_x);
        p.has_target_x = true;
    }
    if (p.snap_y > 0.0 and p.y >= 0.0 and p.y <= my) {
        p.target_y = snapDetent(p.y + p.vy / r, my, p.snap_y);
        p.has_target_y = true;
    }
    p.active = true;
}

export fn mf_scroll_view_scroll_to(sv: ?*ScrollView, target_x: f32, target_y: f32, animated: bool) void {
    const p = sv orelse return;
    const mx = scrollViewMaxX(p);
    const my = scrollViewMaxY(p);
    const tx = clampf(target_x, 0.0, mx);
    const ty = clampf(target_y, 0.0, my);
    p.dragging = false;

    if (!animated) {
        p.x = tx;
        p.y = ty;
        p.vx = 0.0;
        p.vy = 0.0;
        p.has_target_x = false;
        p.has_target_y = false;
        p.active = false;
        return;
    }
    p.target_x = tx;
    p.target_y = ty;
    p.has_target_x = true;
    p.has_target_y = true;
    p.active = true;
}

export fn mf_scroll_view_step(sv: ?*ScrollView, dt_in: f32) bool {
    const p = sv orelse return false;
    if (p.dragging) {
        p.active = true;
        return true;
    }
    if (!math.isFinite(dt_in) or dt_in <= 0.0) return p.active;

    const mx = scrollViewMaxX(p);
    const my = scrollViewMaxY(p);
    if (!p.active and p.x >= 0.0 and p.x <= mx and p.y >= 0.0 and p.y <= my and !p.has_target_x and !p.has_target_y and p.vx == 0.0 and p.vy == 0.0) {
        return false;
    }

    const dt = @min(dt_in, 0.1);
    const ax = stepScrollAxis(&p.x, &p.vx, &p.target_x, &p.has_target_x, mx, p.snap_x, p.decel_rate, p.rubber_omega, p.target_omega, dt);
    const ay = stepScrollAxis(&p.y, &p.vy, &p.target_y, &p.has_target_y, my, p.snap_y, p.decel_rate, p.rubber_omega, p.target_omega, dt);
    p.active = ax or ay;
    return p.active;
}

export fn mf_scroll_view_is_active(sv: ?*const ScrollView) bool {
    const p = sv orelse return false;
    return p.active;
}

fn parseEaseKind(raw: c_int) ?EaseKind {
    if (raw < 0 or raw > @intFromEnum(EaseKind.out_elastic)) return null;
    return @enumFromInt(raw);
}

export fn mf_ease(kind_raw: c_int, t: f32) f32 {
    const kind = parseEaseKind(kind_raw) orelse return clampf(t, 0.0, 1.0);
    return ease(kind, t);
}
export fn mf_cubic_bezier(x1: f32, y1: f32, x2: f32, y2: f32, t: f32) f32 {
    return cubicBezier(x1, y1, x2, y2, t);
}
export fn mf_catmull_rom(p0: f32, p1: f32, p2: f32, p3: f32, t: f32) f32 {
    return catmullRom(p0, p1, p2, p3, t);
}
export fn mf_stagger_progress(master_t: f32, index: c_int, count: c_int, overlap: f32) f32 {
    return staggerProgress(master_t, index, count, overlap);
}

export fn mf_timeline_init(tl: ?*Timeline) void {
    const p = tl orelse return;
    p.* = .{};
}

fn timelineAlloc(tl: *Timeline, from: f32, to: f32, duration: f32, delay: f32, ek: EaseKind, loop: bool, ping_pong: bool) u32 {
    var slot: usize = 0;
    for (tl.slots, 0..) |tw, idx| {
        if (!tw.active) {
            slot = idx;
            break;
        }
    }
    var id = tl.next_id;
    tl.next_id +%= 1;
    if (id == 0) {
        id = tl.next_id;
        tl.next_id +%= 1;
    }
    const safe_from = if (math.isFinite(from)) from else 0.0;
    const safe_to = if (math.isFinite(to)) to else safe_from;
    tl.slots[slot] = .{
        .id = id,
        .from = safe_from,
        .to = safe_to,
        .value = safe_from,
        .elapsed = 0.0,
        .delay = if (math.isFinite(delay)) @max(delay, 0.0) else 0.0,
        .duration = if (math.isFinite(duration)) @max(duration, 0.001) else 0.001,
        .ease = ek,
        .active = true,
        .loop = loop,
        .ping_pong = ping_pong,
    };
    return id;
}

export fn mf_timeline_start(tl: ?*Timeline, from: f32, to: f32, duration: f32, delay: f32, ek_raw: c_int) u32 {
    const ek = parseEaseKind(ek_raw) orelse .linear;
    return timelineAlloc(tl orelse return 0, from, to, duration, delay, ek, false, false);
}

export fn mf_timeline_start_loop(tl: ?*Timeline, from: f32, to: f32, duration: f32, ek_raw: c_int, ping_pong: bool) u32 {
    const ek = parseEaseKind(ek_raw) orelse .linear;
    return timelineAlloc(tl orelse return 0, from, to, duration, 0.0, ek, true, ping_pong);
}

export fn mf_timeline_cancel(tl: ?*Timeline, id: u32) void {
    const p = tl orelse return;
    if (id == 0) return;
    for (&p.slots) |*tw| {
        if (tw.active and tw.id == id) {
            tw.active = false;
            return;
        }
    }
}

export fn mf_timeline_value(tl: ?*const Timeline, id: u32, fallback: f32) f32 {
    const p = tl orelse return fallback;
    if (id == 0) return fallback;
    for (p.slots) |tw| {
        if (tw.id == id) return tw.value;
    }
    return fallback;
}

export fn mf_timeline_is_active(tl: ?*const Timeline, id: u32) bool {
    const p = tl orelse return false;
    if (id == 0) return false;
    for (p.slots) |tw| {
        if (tw.active and tw.id == id) return true;
    }
    return false;
}

export fn mf_timeline_tick(tl: ?*Timeline, dt: f32) bool {
    const p = tl orelse return false;
    if (!math.isFinite(dt) or dt <= 0.0) return false;
    var any = false;
    for (&p.slots) |*tw| {
        if (!tw.active) continue;
        const safe_delay = if (math.isFinite(tw.delay) and tw.delay > 0.0) tw.delay else 0.0;
        const dur = if (math.isFinite(tw.duration)) @max(tw.duration, 0.001) else 0.001;
        if (!math.isFinite(tw.elapsed)) tw.elapsed = 0.0;
        tw.elapsed += dt;
        const t_eff = tw.elapsed - safe_delay;
        if (!math.isFinite(t_eff)) {
            if (tw.loop) {
                tw.elapsed = safe_delay;
                tw.value = tw.from;
                any = true;
            } else {
                tw.value = tw.to;
                tw.active = false;
            }
            continue;
        }
        if (t_eff <= 0.0) {
            tw.value = tw.from;
            any = true;
            continue;
        }
        var norm = t_eff / dur;
        if (!math.isFinite(norm) or norm >= 1.0) {
            if (tw.loop) {
                if (!math.isFinite(norm)) {
                    tw.elapsed = safe_delay;
                    norm = 0.0;
                } else {
                    const cycles_f = @floor(norm);
                    const rem = @mod(t_eff, dur);
                    tw.elapsed = rem + safe_delay;
                    if (tw.ping_pong and @mod(cycles_f, 2.0) >= 1.0) std.mem.swap(f32, &tw.from, &tw.to);
                    norm = rem / dur;
                }
                tw.value = tw.from + (tw.to - tw.from) * ease(tw.ease, norm);
                any = true;
            } else {
                tw.value = tw.to;
                tw.active = false;
            }
        } else {
            tw.value = tw.from + (tw.to - tw.from) * ease(tw.ease, norm);
            any = true;
        }
    }
    return any;
}

export fn mf_shake_trigger(sh: ?*Shake, amount: f32, freq_hz: f32, decay_rate: f32) void {
    const p = sh orelse return;
    const base_trauma = if (math.isFinite(p.trauma)) p.trauma else 0.0;
    const add = if (math.isFinite(amount)) amount else 0.0;
    p.trauma = clampf(base_trauma + add, 0.0, 1.0);
    p.freq_hz = if (math.isFinite(freq_hz) and freq_hz > 1.0) freq_hz else 26.0;
    p.decay_rate = if (math.isFinite(decay_rate) and decay_rate > 0.1) decay_rate else 4.2;
}

export fn mf_shake_step(sh: ?*Shake, dt: f32) bool {
    const p = sh orelse return false;
    if (!math.isFinite(p.trauma) or p.trauma <= 0.001) {
        p.trauma = 0;
        p.phase = 0;
        p.offset_x = 0;
        p.offset_y = 0;
        return false;
    }
    if (!math.isFinite(dt) or dt <= 0.0) return true;
    const freq = if (math.isFinite(p.freq_hz) and p.freq_hz > 0.0) p.freq_hz else 26.0;
    const decay = if (math.isFinite(p.decay_rate) and p.decay_rate > 0.0) p.decay_rate else 4.2;
    if (!math.isFinite(p.phase)) p.phase = 0.0;
    p.phase += dt * freq * 2.0 * math.pi;
    p.trauma = @max(0.0, p.trauma - decay * dt);
    if (p.trauma <= 0.001 or !math.isFinite(p.phase)) {
        p.trauma = 0;
        p.phase = 0;
        p.offset_x = 0;
        p.offset_y = 0;
        return false;
    }
    const mag = p.trauma * p.trauma;
    p.offset_x = @sin(p.phase) * mag * 7.5;
    p.offset_y = @cos(p.phase * 1.37) * mag * 2.2;
    return true;
}

export fn mf_ripples_init(pool: ?*RipplePool) void {
    if (pool) |p| p.* = .{};
}

export fn mf_ripples_spawn(pool: ?*RipplePool, x: f32, y: f32, max_r: f32, dur: f32, r: f32, g: f32, b: f32, a: f32) void {
    const p = pool orelse return;
    const idx: usize = @intCast(@mod(p.cursor, MAX_RIPPLES));
    p.cursor = @intCast((idx + 1) % MAX_RIPPLES);
    p.items[idx] = .{
        .x = if (math.isFinite(x)) x else 0.0,
        .y = if (math.isFinite(y)) y else 0.0,
        .radius = 2.0,
        .max_radius = if (math.isFinite(max_r) and max_r > 4.0) max_r else 48.0,
        .age = 0.0,
        .duration = if (math.isFinite(dur) and dur > 0.05) dur else 0.42,
        .r = clampf(r, 0.0, 1.0),
        .g = clampf(g, 0.0, 1.0),
        .b = clampf(b, 0.0, 1.0),
        .a = clampf(a, 0.0, 1.0),
        .active = true,
    };
}

export fn mf_ripples_step(pool: ?*RipplePool, dt: f32) bool {
    const p = pool orelse return false;
    if (!math.isFinite(dt) or dt <= 0.0) return false;
    var any = false;
    for (&p.items) |*rp| {
        if (!rp.active) continue;
        rp.age += dt;
        if (!(rp.age < rp.duration) or !math.isFinite(rp.age) or !math.isFinite(rp.duration) or rp.duration <= 0.0) {
            rp.active = false;
            continue;
        }
        const t = rp.age / rp.duration;
        rp.radius = 2.0 + (rp.max_radius - 2.0) * ease(.out_cubic, t);
        any = true;
    }
    return any;
}

export fn mf_particles_init(pool: ?*ParticlePool, seed: u32) void {
    const p = pool orelse return;
    p.* = .{ .rng_state = if (seed != 0) seed else 0xC0FFEE42 };
}

export fn mf_particles_burst(pool: ?*ParticlePool, x: f32, y: f32, count_in: c_int, smin: f32, smax: f32, sz: f32, life: f32, grav: f32, r: f32, g: f32, b: f32) void {
    const p = pool orelse return;
    if (count_in <= 0) return;
    const count: usize = @min(@as(usize, @intCast(count_in)), MAX_PARTICLES);
    const sx = if (math.isFinite(x)) x else 0.0;
    const sy = if (math.isFinite(y)) y else 0.0;
    const safe_smin = if (math.isFinite(smin)) smin else 0.0;
    const safe_smax = if (math.isFinite(smax)) smax else safe_smin;
    const safe_sz = if (math.isFinite(sz) and sz > 0.0) sz else 4.0;
    const safe_life = if (math.isFinite(life) and life > 0.01) life else 0.5;
    const safe_grav = if (math.isFinite(grav)) grav else 0.0;
    const sr = clampf(r, 0.0, 1.0);
    const sg = clampf(g, 0.0, 1.0);
    const sb = clampf(b, 0.0, 1.0);
    for (0..count) |_| {
        const idx: usize = @intCast(@mod(p.cursor, MAX_PARTICLES));
        p.cursor = @intCast((idx + 1) % MAX_PARTICLES);
        const ang = rand01(&p.rng_state) * 2.0 * math.pi;
        const spd = safe_smin + (safe_smax - safe_smin) * rand01(&p.rng_state);
        const lt = safe_life * (0.65 + 0.7 * rand01(&p.rng_state));
        p.items[idx] = .{
            .x = sx,
            .y = sy,
            .vx = @cos(ang) * spd,
            .vy = @sin(ang) * spd - safe_grav * 0.14,
            .size = safe_sz * (0.65 + 0.7 * rand01(&p.rng_state)),
            .age = 0.0,
            .lifetime = lt,
            .r = sr,
            .g = sg,
            .b = sb,
            .a = 1.0,
            .drag = 2.2,
            .gravity = safe_grav,
            .active = true,
        };
    }
}

export fn mf_particles_confetti(pool: ?*ParticlePool, x: f32, y: f32, count: c_int) void {
    const pal = [_][3]f32{
        .{ 0.01, 0.52, 0.78 },
        .{ 0.06, 0.73, 0.51 },
        .{ 0.96, 0.62, 0.04 },
        .{ 0.93, 0.28, 0.60 },
        .{ 0.55, 0.36, 0.96 },
        .{ 0.22, 0.74, 0.97 },
    };
    const p = pool orelse return;
    if (count <= 0) return;
    const n: usize = @min(@as(usize, @intCast(count)), MAX_PARTICLES);
    for (0..n) |_| {
        const c = xorshift32(&p.rng_state) % pal.len;
        mf_particles_burst(p, x, y, 1, 120.0, 360.0, 6.5, 0.95, 480.0, pal[c][0], pal[c][1], pal[c][2]);
    }
}

/// 4-wide SIMD particle integrator operating on 4 active slots in parallel while
/// preserving 100% C-ABI compatibility of MfParticlePool.items[].
fn stepParticleBatch4(items: *[MAX_PARTICLES]Particle, idxs: [4]usize, dt: f32) bool {
    const Vec4 = @Vector(4, f32);
    const dt_v: Vec4 = @splat(dt);
    const zero_v: Vec4 = @splat(0.0);
    const one_v: Vec4 = @splat(1.0);

    const p0 = &items[idxs[0]];
    const p1 = &items[idxs[1]];
    const p2 = &items[idxs[2]];
    const p3 = &items[idxs[3]];

    const age_v = Vec4{ p0.age, p1.age, p2.age, p3.age } + dt_v;
    const life_v = Vec4{ p0.lifetime, p1.lifetime, p2.lifetime, p3.lifetime };
    const drag_v = @max(zero_v, Vec4{ safeNonNeg(p0.drag), safeNonNeg(p1.drag), safeNonNeg(p2.drag), safeNonNeg(p3.drag) });
    const grav_v = Vec4{
        if (math.isFinite(p0.gravity)) p0.gravity else 0.0,
        if (math.isFinite(p1.gravity)) p1.gravity else 0.0,
        if (math.isFinite(p2.gravity)) p2.gravity else 0.0,
        if (math.isFinite(p3.gravity)) p3.gravity else 0.0,
    };

    const d_v = @exp(-drag_v * dt_v);
    const vx_v = Vec4{ p0.vx, p1.vx, p2.vx, p3.vx } * d_v;
    const vy_v = @mulAdd(Vec4, Vec4{ p0.vy, p1.vy, p2.vy, p3.vy }, d_v, grav_v * dt_v);
    const x_v = @mulAdd(Vec4, vx_v, dt_v, Vec4{ p0.x, p1.x, p2.x, p3.x });
    const y_v = @mulAdd(Vec4, vy_v, dt_v, Vec4{ p0.y, p1.y, p2.y, p3.y });

    const safe_life = @max(life_v, @as(Vec4, @splat(1e-5)));
    const norm_v = age_v / safe_life;
    const a_v = @max(zero_v, one_v - norm_v * norm_v);

    const ptrs = [4]*Particle{ p0, p1, p2, p3 };
    var any = false;
    inline for (0..4) |lane| {
        const pt = ptrs[lane];
        const age_l = age_v[lane];
        const life_l = life_v[lane];
        if (!(age_l < life_l) or !math.isFinite(age_l) or !math.isFinite(life_l)) {
            pt.age = age_l;
            pt.active = false;
        } else {
            pt.age = age_l;
            pt.vx = vx_v[lane];
            pt.vy = vy_v[lane];
            pt.x = x_v[lane];
            pt.y = y_v[lane];
            pt.a = a_v[lane];
            any = true;
        }
    }
    return any;
}

export fn mf_particles_step(pool: ?*ParticlePool, dt_in: f32) bool {
    const p = pool orelse return false;
    if (!math.isFinite(dt_in) or dt_in <= 0.0) return false;
    const dt = @min(dt_in, 0.05);

    var any = false;
    var batch: [4]usize = undefined;
    var bn: usize = 0;

    for (0..MAX_PARTICLES) |idx| {
        if (!p.items[idx].active) continue;
        batch[bn] = idx;
        bn += 1;
        if (bn == 4) {
            if (stepParticleBatch4(&p.items, batch, dt)) any = true;
            bn = 0;
        }
    }

    // Scalar tail for 1..3 remaining active particles
    for (0..bn) |k| {
        const pt = &p.items[batch[k]];
        pt.age += dt;
        if (!(pt.age < pt.lifetime) or !math.isFinite(pt.age) or !math.isFinite(pt.lifetime)) {
            pt.active = false;
            continue;
        }
        const d = @exp(-safeNonNeg(pt.drag) * dt);
        const grav = if (math.isFinite(pt.gravity)) pt.gravity else 0.0;
        pt.vx *= d;
        pt.vy = pt.vy * d + grav * dt;
        pt.x += pt.vx * dt;
        pt.y += pt.vy * dt;
        const norm = pt.age / pt.lifetime;
        pt.a = @max(0.0, 1.0 - norm * norm);
        any = true;
    }
    return any;
}

// =========================================================================
// Zig Native Tests
// =========================================================================
test "Analytical spring timestep invariance (60Hz vs 240Hz) and NaN recovery" {
    const cfgs = [_]SpringConfig{
        .{ .omega = 26.0, .zeta = 1.0 },
        .{ .omega = 24.0, .zeta = 0.55 },
        .{ .omega = 22.0, .zeta = 1.45 },
    };
    for (cfgs) |cfg| {
        var s60 = Spring1D{ .x = 0.0, .v = 15.0 };
        var s240 = Spring1D{ .x = 0.0, .v = 15.0 };
        for (0..15) |_| springStep(&s60, 100.0, cfg, 1.0 / 60.0);
        for (0..60) |_| springStep(&s240, 100.0, cfg, 1.0 / 240.0);
        try std.testing.expectApproxEqAbs(s60.x, s240.x, 1e-3);
        try std.testing.expectApproxEqAbs(s60.v, s240.v, 1e-2);
    }

    // SIMD 2D spring convergence
    var s2 = Spring2D{};
    for (0..120) |_| spring2DStep(&s2, 50.0, -30.0, SpringConfig.snappy, 1.0 / 120.0);
    try std.testing.expectApproxEqAbs(@as(f32, 50.0), s2.x, 1e-2);
    try std.testing.expectApproxEqAbs(@as(f32, -30.0), s2.y, 1e-2);

    // NaN safety
    var bad = Spring1D{ .x = math.nan(f32), .v = math.inf(f32) };
    springStep(&bad, 42.0, SpringConfig.snappy, 1.0 / 120.0);
    try std.testing.expect(math.isFinite(bad.x) and math.isFinite(bad.v));
}

test "SmoothDamp convergence, max_speed cap, no-overshoot, and NaN resilience" {
    var pos: f32 = 0.0;
    var vel: f32 = 0.0;
    for (0..240) |_| {
        pos = smoothDamp(pos, 100.0, &vel, 0.12, 0.0, 1.0 / 120.0);
        try std.testing.expect(pos <= 100.0 + 1e-5); // Never overshoots
    }
    try std.testing.expectApproxEqAbs(@as(f32, 100.0), pos, 1e-2);

    // Max speed clamp limits single-step velocity
    var p_cap: f32 = 0.0;
    var v_cap: f32 = 0.0;
    p_cap = smoothDamp(p_cap, 1000.0, &v_cap, 0.1, 50.0, 0.016);
    try std.testing.expect(v_cap <= 55.0 and p_cap < 2.0);

    // NaN/Inf resilience
    var v_bad: f32 = math.nan(f32);
    const r_bad = smoothDamp(math.nan(f32), 25.0, &v_bad, 0.1, math.inf(f32), 0.016);
    try std.testing.expect(math.isFinite(r_bad) and math.isFinite(v_bad));
}

test "Spring-driven ScrollView 2D wheel, rubber-band drag, scroll_to, snap detent, and 0% idle sleep" {
    var sv = ScrollView{};
    mf_scroll_view_init(&sv, 400.0, 600.0, 1200.0, 3000.0);
    try std.testing.expect(!mf_scroll_view_is_active(&sv));
    try std.testing.expect(!mf_scroll_view_step(&sv, 1.0 / 120.0));

    // Wheel impulse coasts and settles to 0% idle
    mf_scroll_view_wheel(&sv, 0.0, 20.0, 0.0, 1500.0);
    try std.testing.expect(mf_scroll_view_is_active(&sv));
    var steps: usize = 0;
    while (mf_scroll_view_step(&sv, 1.0 / 120.0) and steps < 600) : (steps += 1) {}
    try std.testing.expect(!mf_scroll_view_is_active(&sv));
    try std.testing.expect(sv.y > 200.0 and sv.y <= 2400.0);

    // Drag into negative overscroll applies rubber-band resistance & springs back cleanly
    mf_scroll_view_scroll_to(&sv, 0.0, 0.0, false);
    mf_scroll_view_drag_begin(&sv);
    mf_scroll_view_drag_move(&sv, 0.0, -300.0, 1.0 / 60.0);
    try std.testing.expect(sv.y < 0.0 and sv.y > -300.0); // Rubber-banded!
    mf_scroll_view_drag_end(&sv, 0.0, 0.0);
    steps = 0;
    while (mf_scroll_view_step(&sv, 1.0 / 120.0) and steps < 400) : (steps += 1) {}
    try std.testing.expect(!mf_scroll_view_is_active(&sv));
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), sv.y, 0.5);

    // Animated scroll_to reaches clamped target and settles
    mf_scroll_view_scroll_to(&sv, 5000.0, 1000.0, true); // X clamps to max_x = 800
    steps = 0;
    while (mf_scroll_view_step(&sv, 1.0 / 120.0) and steps < 500) : (steps += 1) {}
    try std.testing.expect(!mf_scroll_view_is_active(&sv));
    try std.testing.expectApproxEqAbs(@as(f32, 800.0), sv.x, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 1000.0), sv.y, 0.5);

    // Snap-to-item detent settles onto exact multiple of 100pt
    mf_scroll_view_set_snap(&sv, 0.0, 100.0);
    mf_scroll_view_drag_begin(&sv);
    mf_scroll_view_drag_move(&sv, 0.0, 140.0, 1.0 / 60.0);
    mf_scroll_view_drag_end(&sv, 0.0, 100.0);
    steps = 0;
    while (mf_scroll_view_step(&sv, 1.0 / 120.0) and steps < 500) : (steps += 1) {}
    try std.testing.expect(!mf_scroll_view_is_active(&sv));
    const rem_mod = @mod(sv.y, 100.0);
    try std.testing.expect(rem_mod < 0.5 or rem_mod > 99.5);
}

test "Easings, Bezier, Catmull-Rom, Timeline, Scroll & SIMD ParticlePool" {
    for (std.enums.values(EaseKind)) |k| {
        try std.testing.expectApproxEqAbs(@as(f32, 0.0), ease(k, 0.0), 1e-4);
        try std.testing.expectApproxEqAbs(@as(f32, 1.0), ease(k, 1.0), 1e-4);
    }
    const mid = cubicBezier(0.25, 0.1, 0.25, 1.0, 0.5);
    try std.testing.expect(mid > 0.70 and mid < 0.88);
    try std.testing.expectApproxEqAbs(@as(f32, 15.0), catmullRom(0, 10, 20, 30, 0.5), 1e-4);

    var tl = Timeline{};
    const id = mf_timeline_start(&tl, 0.0, 100.0, 0.5, 0.1, @intFromEnum(EaseKind.out_cubic));
    try std.testing.expect(mf_timeline_is_active(&tl, id));
    _ = mf_timeline_tick(&tl, 0.05);
    try std.testing.expectEqual(@as(f32, 0.0), mf_timeline_value(&tl, id, -1.0));
    for (0..60) |_| _ = mf_timeline_tick(&tl, 0.01);
    try std.testing.expect(!mf_timeline_is_active(&tl, id));
    try std.testing.expectApproxEqAbs(@as(f32, 100.0), mf_timeline_value(&tl, id, -1.0), 1e-3);

    // SIMD 4-wide particle stepping + scalar tail (e.g. 7 particles = 4 + 3, and 256 full pool)
    var pp = ParticlePool{};
    mf_particles_init(&pp, 7);
    mf_particles_burst(&pp, 100, 200, 7, 50, 100, 5, 0.5, 400, 1, 0.5, 0.2);
    try std.testing.expect(mf_particles_step(&pp, 0.016));
    for (0..7) |i| {
        try std.testing.expect(pp.items[i].active);
        try std.testing.expect(math.isFinite(pp.items[i].x) and math.isFinite(pp.items[i].y));
        try std.testing.expect(pp.items[i].a > 0.0 and pp.items[i].a <= 1.0);
    }

    mf_particles_confetti(&pp, 400, 300, 400);
    try std.testing.expect(mf_particles_step(&pp, 0.016));
    for (0..120) |_| _ = mf_particles_step(&pp, 0.02);
    try std.testing.expect(!mf_particles_step(&pp, 0.02));
}

test "Regression: Springs NaN/Inf/overdamped, invalid C enum, ping-pong multi-period, shake negative dt" {
    // NaN dt / omega / zeta and extreme overdamping must remain finite
    var s1 = Spring1D{ .x = 10.0, .v = 2.0 };
    springStep(&s1, 100.0, .{ .omega = math.nan(f32), .zeta = 1.0 }, 0.016);
    springStep(&s1, 100.0, .{ .omega = 20.0, .zeta = math.inf(f32) }, 0.016);
    springStep(&s1, 100.0, .{ .omega = 20.0, .zeta = 1.0 }, math.nan(f32));
    try std.testing.expect(math.isFinite(s1.x) and math.isFinite(s1.v));

    var s_over = Spring1D{ .x = 0.0, .v = 0.0 };
    springStep(&s_over, 100.0, .{ .omega = 20.0, .zeta = 1e5 }, 0.016);
    try std.testing.expect(math.isFinite(s_over.x) and math.isFinite(s_over.v));

    var s2 = Spring2D{ .x = 0.0, .y = 0.0, .vx = 1.0, .vy = 1.0 };
    spring2DStep(&s2, 50.0, 60.0, .{ .omega = 1e20, .zeta = 1.0 }, 0.016);
    try std.testing.expectEqual(@as(f32, 50.0), s2.x);
    try std.testing.expectEqual(@as(f32, 60.0), s2.y);

    // Invalid C enum values must not panic/UB
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), mf_ease(999, 0.5), 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), mf_ease(-1, 0.5), 1e-5);

    // Ping-pong crossing 2 full periods in one tick stays in forward direction
    var tl = Timeline{};
    const pid = mf_timeline_start_loop(&tl, 0.0, 100.0, 0.1, @intFromEnum(EaseKind.linear), true);
    _ = mf_timeline_tick(&tl, 0.25); // 2.5 periods -> even swaps -> 50% of 0..100 = 50
    try std.testing.expectApproxEqAbs(@as(f32, 50.0), mf_timeline_value(&tl, pid, -1.0), 1e-3);
    // Crossing 1 full period (1.25) -> odd swaps -> 25% of 100..0 = 75
    var tl2 = Timeline{};
    const pid2 = mf_timeline_start_loop(&tl2, 0.0, 100.0, 0.1, @intFromEnum(EaseKind.linear), true);
    _ = mf_timeline_tick(&tl2, 0.125);
    try std.testing.expectApproxEqAbs(@as(f32, 75.0), mf_timeline_value(&tl2, pid2, -1.0), 1e-3);

    // Negative/NaN dt on shake must not increase trauma or produce NaN
    var sh = Shake{};
    mf_shake_trigger(&sh, 0.5, 26.0, 4.0);
    _ = mf_shake_step(&sh, -1.0);
    try std.testing.expect(sh.trauma <= 0.5 + 1e-5);
    _ = mf_shake_step(&sh, math.nan(f32));
    try std.testing.expect(math.isFinite(sh.trauma) and math.isFinite(sh.offset_x));

    // Particle burst with NaN lifetime must still expire cleanly
    var pp = ParticlePool{};
    mf_particles_init(&pp, 1);
    mf_particles_burst(&pp, 0, 0, 4, 10, 20, 4, math.nan(f32), 100, 1, 1, 1);
    for (0..100) |_| _ = mf_particles_step(&pp, 0.02);
    try std.testing.expect(!mf_particles_step(&pp, 0.02));
}

test "Regression: 100k-row ScrollView large-offset ULP settle, zero-pop re-drag, and wheel direction reversal" {
    // 1. At 100,000 rows * 32pt = 3,200,000pt (f32 ULP = 0.25pt), scroll_to & overscroll must settle to 0% idle
    var sv = ScrollView{};
    mf_scroll_view_init(&sv, 480.0, 290.0, 480.0, 100000.0 * 32.0);
    mf_scroll_view_scroll_to(&sv, 0.0, 99990.0 * 32.0, true);
    var steps: usize = 0;
    while (mf_scroll_view_step(&sv, 1.0 / 120.0) and steps < 600) : (steps += 1) {}
    try std.testing.expect(!mf_scroll_view_is_active(&sv));
    try std.testing.expectApproxEqAbs(@as(f32, 99990.0 * 32.0), sv.y, 1.0);

    // Overscroll past bottom of 100k list must rebound and sleep
    sv.y = (100000.0 * 32.0 - 290.0) + 45.0;
    sv.active = true;
    steps = 0;
    while (mf_scroll_view_step(&sv, 1.0 / 120.0) and steps < 600) : (steps += 1) {}
    try std.testing.expect(!mf_scroll_view_is_active(&sv));
    try std.testing.expectApproxEqAbs(@as(f32, 100000.0 * 32.0 - 290.0), sv.y, 1.0);

    // 2. Re-grabbing while already overscrolled must not pop position
    var sv2 = ScrollView{};
    mf_scroll_view_init(&sv2, 400.0, 600.0, 400.0, 2000.0);
    mf_scroll_view_drag_begin(&sv2);
    mf_scroll_view_drag_move(&sv2, 0.0, -200.0, 1.0 / 60.0);
    const over_y = sv2.y;
    try std.testing.expect(over_y < -20.0 and over_y > -200.0);
    mf_scroll_view_drag_end(&sv2, 0.0, 0.0);
    _ = mf_scroll_view_step(&sv2, 1.0 / 120.0);
    const mid_y = sv2.y;
    mf_scroll_view_drag_begin(&sv2);
    mf_scroll_view_drag_move(&sv2, 0.0, 0.0, 1.0 / 120.0);
    try std.testing.expectApproxEqAbs(mid_y, sv2.y, 1e-2);

    // 3. Reversing wheel direction mid-coast immediately reverses velocity
    mf_scroll_view_scroll_to(&sv2, 0.0, 500.0, false);
    mf_scroll_view_wheel(&sv2, 0.0, 10.0, 0.0, 1400.0);
    try std.testing.expect(sv2.vy > 0.0);
    mf_scroll_view_wheel(&sv2, 0.0, -10.0, 0.0, -200.0);
    try std.testing.expect(sv2.vy < 0.0);
}

test "Regression: extreme overdamped spring f64, steep cubicBezier, shake settle zero, huge-dt timeline, negative drag" {
    // Extreme overdamped spring (omega=1e6, zeta=1e6, tiny dt) must stay finite (no 0*-Inf=NaN)
    var s_ext = Spring1D{ .x = 0.0, .v = 10.0 };
    springStep(&s_ext, 100.0, .{ .omega = 1.0e6, .zeta = 1.0e6 }, 1.0e-6);
    try std.testing.expect(math.isFinite(s_ext.x) and math.isFinite(s_ext.v));

    // Steep / zero-slope cubicBezier curves:
    // (0,0,0,1): x(u) = 3(1-u)u^2 + u^3? Wait: P1=(0,0), P2=(0,1):
    // B_x(u) = u^3 => u = cbrt(t), B_y(u) = 3(1-u)u^2 + u^3 = 3u^2 - 2u^3
    for ([_]f32{ 0.01, 0.05, 0.25, 0.5, 0.75, 0.95 }) |t| {
        const u = math.cbrt(@as(f64, t));
        const expected: f32 = @floatCast(3.0 * u * u - 2.0 * u * u * u);
        try std.testing.expectApproxEqAbs(expected, cubicBezier(0.0, 0.0, 0.0, 1.0, t), 1e-4);
    }
    // (1,0,0,1): zero slope at endpoints and steep midpoint -> symmetric around (0.5, 0.5)
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), cubicBezier(1.0, 0.0, 0.0, 1.0, 0.5), 1e-4);
    try std.testing.expect(math.isFinite(cubicBezier(math.nan(f32), 0.0, 1.0, 1.0, 0.5)));

    // Shake settles cleanly to exact 0.0 on the exact tick trauma crosses <= 0.001
    var sh = Shake{};
    mf_shake_trigger(&sh, 0.05, 26.0, 5.0);
    try std.testing.expect(!mf_shake_step(&sh, 0.02));
    try std.testing.expectEqual(@as(f32, 0.0), sh.trauma);
    try std.testing.expectEqual(@as(f32, 0.0), sh.offset_x);
    try std.testing.expectEqual(@as(f32, 0.0), sh.offset_y);

    // Looping ping-pong timeline with huge dt must not NaN via @mod(Inf, 2.0)
    var tl = Timeline{};
    const tid = mf_timeline_start_loop(&tl, 0.0, 100.0, 0.5, @intFromEnum(EaseKind.linear), true);
    _ = mf_timeline_tick(&tl, 1.0e38);
    try std.testing.expect(math.isFinite(mf_timeline_value(&tl, tid, -1.0)));

    // Corrupted NaN duration ripple expires cleanly instead of hanging active forever
    var rp = RipplePool{};
    mf_ripples_spawn(&rp, 10, 10, 50, 0.3, 1, 1, 1, 1);
    rp.items[0].duration = math.nan(f32);
    try std.testing.expect(!mf_ripples_step(&rp, 0.016));

    // Negative/NaN particle drag must not explode via exp(+large)
    var pp = ParticlePool{};
    mf_particles_init(&pp, 42);
    mf_particles_burst(&pp, 0, 0, 5, 10, 20, 4, 1.0, 0, 1, 1, 1);
    pp.items[0].drag = -1000.0;
    pp.items[4].drag = math.nan(f32);
    try std.testing.expect(mf_particles_step(&pp, 0.1));
    for (0..5) |i| {
        try std.testing.expect(math.isFinite(pp.items[i].vx) and math.isFinite(pp.items[i].x));
    }
}
