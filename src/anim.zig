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

    const dx = s.x - target;
    const v0 = s.v;
    if (z < 1.0) {
        if (z * w * dt > 40.0) {
            s.x = target;
            s.v = 0.0;
            return;
        }
        const wd = w * @sqrt(1.0 - z * z);
        const decay = @exp(-z * w * dt);
        const a_coeff = dx;
        const b_coeff = (v0 + z * w * dx) / wd;
        const c = @cos(wd * dt);
        const sn = @sin(wd * dt);
        s.x = target + decay * (a_coeff * c + b_coeff * sn);
        s.v = decay * ((b_coeff * wd - z * w * a_coeff) * c - (a_coeff * wd + z * w * b_coeff) * sn);
    } else {
        const z_clamped = @min(z, 1e6);
        const sq = @sqrt(z_clamped * z_clamped - 1.0);
        const z_plus_sq = z_clamped + sq;
        const r1 = -w / z_plus_sq;
        const r2 = -w * z_plus_sq;
        if (-r1 * dt > 40.0) {
            s.x = target;
            s.v = 0.0;
            return;
        }
        const c2 = (v0 - r1 * dx) / (r2 - r1);
        const c1 = dx - c2;
        const e1 = @exp(r1 * dt);
        const e2 = @exp(@max(r2 * dt, -80.0));
        s.x = target + c1 * e1 + c2 * e2;
        s.v = c1 * r1 * e1 + c2 * r2 * e2;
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

pub fn cubicBezier(x1: f32, y1: f32, x2: f32, y2: f32, t_in: f32) f32 {
    const t = clampf(t_in, 0.0, 1.0);
    if (t <= 0.0 or t >= 1.0) return t;
    const ax = 3.0 * x1 - 3.0 * x2 + 1.0;
    const bx = 3.0 * x2 - 6.0 * x1;
    const cx = 3.0 * x1;
    var u = t;
    for (0..6) |_| {
        const x = ((ax * u + bx) * u + cx) * u - t;
        const dx = (3.0 * ax * u + 2.0 * bx) * u + cx;
        if (@abs(dx) < 1e-5) break;
        u = clampf(u - x / dx, 0.0, 1.0);
    }
    const ay = 3.0 * y1 - 3.0 * y2 + 1.0;
    const by = 3.0 * y2 - 6.0 * y1;
    const cy = 3.0 * y1;
    return ((ay * u + by) * u + cy) * u;
}

pub fn catmullRom(p0: f32, p1: f32, p2: f32, p3: f32, t_in: f32) f32 {
    const t = clampf(t_in, 0.0, 1.0);
    const t2 = t * t;
    const t3 = t2 * t;
    return 0.5 * ((2.0 * p1) +
        (-p0 + p2) * t +
        (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 +
        (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3);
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
    p.* = .{
        .pos = min_pos,
        .vel = 0.0,
        .min_pos = min_pos,
        .max_pos = @max(min_pos, max_pos),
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
    if (!math.isFinite(p.pos)) p.pos = p.min_pos;
    if (!math.isFinite(p.vel)) p.vel = 0.0;
    const dt = @min(dt_in, 0.1);
    if (p.pos < p.min_pos) {
        springCriticalStep(&p.pos, &p.vel, p.min_pos, p.rubber_omega, dt);
        if (@abs(p.pos - p.min_pos) < 0.25 and @abs(p.vel) < 1.0) {
            p.pos = p.min_pos;
            p.vel = 0.0;
            return false;
        }
        return true;
    }
    if (p.pos > p.max_pos) {
        springCriticalStep(&p.pos, &p.vel, p.max_pos, p.rubber_omega, dt);
        if (@abs(p.pos - p.max_pos) < 0.25 and @abs(p.vel) < 1.0) {
            p.pos = p.max_pos;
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
    if (p.pos < p.min_pos or p.pos > p.max_pos) p.vel *= 0.45;
    return @abs(p.vel) >= 1.0 or p.pos < p.min_pos or p.pos > p.max_pos;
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
    tl.slots[slot] = .{
        .id = id,
        .from = from,
        .to = to,
        .value = from,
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
        tw.elapsed += dt;
        const t_eff = tw.elapsed - tw.delay;
        if (t_eff <= 0.0) {
            tw.value = tw.from;
            any = true;
            continue;
        }
        const dur = @max(tw.duration, 0.001);
        var norm = t_eff / dur;
        if (norm >= 1.0) {
            if (tw.loop) {
                const cycles_f = @floor(norm);
                tw.elapsed = @mod(t_eff, dur) + tw.delay;
                if (tw.ping_pong and @mod(cycles_f, 2.0) >= 1.0) std.mem.swap(f32, &tw.from, &tw.to);
                norm = @mod(norm, 1.0);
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
        p.offset_x = 0;
        p.offset_y = 0;
        return false;
    }
    if (!math.isFinite(dt) or dt <= 0.0) return true;
    p.phase += dt * p.freq_hz * 2.0 * math.pi;
    p.trauma = @max(0.0, p.trauma - p.decay_rate * dt);
    const mag = p.trauma * p.trauma;
    p.offset_x = @sin(p.phase) * mag * 7.5;
    p.offset_y = @cos(p.phase * 1.37) * mag * 2.2;
    return p.trauma > 0.001;
}

export fn mf_ripples_init(pool: ?*RipplePool) void {
    if (pool) |p| p.* = .{};
}

export fn mf_ripples_spawn(pool: ?*RipplePool, x: f32, y: f32, max_r: f32, dur: f32, r: f32, g: f32, b: f32, a: f32) void {
    const p = pool orelse return;
    const idx: usize = @intCast(@mod(p.cursor, MAX_RIPPLES));
    p.cursor = @mod(p.cursor + 1, MAX_RIPPLES);
    p.items[idx] = .{
        .x = x,
        .y = y,
        .radius = 2.0,
        .max_radius = if (math.isFinite(max_r) and max_r > 4.0) max_r else 48.0,
        .age = 0.0,
        .duration = if (math.isFinite(dur) and dur > 0.05) dur else 0.42,
        .r = r,
        .g = g,
        .b = b,
        .a = a,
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
        if (rp.age >= rp.duration) {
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
    const safe_life = if (math.isFinite(life) and life > 0.01) life else 0.5;
    for (0..count) |_| {
        const idx: usize = @intCast(@mod(p.cursor, MAX_PARTICLES));
        p.cursor = @mod(p.cursor + 1, MAX_PARTICLES);
        const ang = rand01(&p.rng_state) * 2.0 * math.pi;
        const spd = smin + (smax - smin) * rand01(&p.rng_state);
        const lt = safe_life * (0.65 + 0.7 * rand01(&p.rng_state));
        p.items[idx] = .{
            .x = x,
            .y = y,
            .vx = @cos(ang) * spd,
            .vy = @sin(ang) * spd - grav * 0.14,
            .size = sz * (0.65 + 0.7 * rand01(&p.rng_state)),
            .age = 0.0,
            .lifetime = lt,
            .r = r,
            .g = g,
            .b = b,
            .a = 1.0,
            .drag = 2.2,
            .gravity = grav,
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

export fn mf_particles_step(pool: ?*ParticlePool, dt_in: f32) bool {
    const p = pool orelse return false;
    if (!math.isFinite(dt_in) or dt_in <= 0.0) return false;
    const dt = @min(dt_in, 0.05);
    var any = false;
    for (&p.items) |*pt| {
        if (!pt.active) continue;
        pt.age += dt;
        if (pt.age >= pt.lifetime) {
            pt.active = false;
            continue;
        }
        const d = @exp(-pt.drag * dt);
        pt.vx *= d;
        pt.vy = pt.vy * d + pt.gravity * dt;
        pt.x += pt.vx * dt;
        pt.y += pt.vy * dt;
        const norm = pt.age / pt.lifetime;
        pt.a = 1.0 - norm * norm;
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

test "Easings, Bezier, Catmull-Rom, Timeline, Scroll & Pools" {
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

    var pp = ParticlePool{};
    mf_particles_init(&pp, 7);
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
