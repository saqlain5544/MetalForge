const std = @import("std");
const math = std.math;

pub const SAMPLE_RATE: f32 = 48000.0;
pub const MAX_VOICES = 16;
pub const NOISE_LEN = 2048;
pub const SCOPE_LEN = 256;
pub const DELAY_MAX_FRAMES = 24000; // 500ms @ 48kHz

pub const SfxPreset = enum(c_int) {
    tactile = 0,
    clicky = 1,
    linear = 2,
    ui_tick = 3,
    toggle_on = 4,
    toggle_off = 5,
    error_thud = 6,
    success_chime = 7,
    swoosh = 8,
};

pub const WaveKind = enum(c_int) {
    sine = 0,
    triangle = 1,
    saw = 2,
    square = 3,
};

const Voice = struct {
    active: u32 = 0,
    mode: u8 = 0,
    wave: u8 = 0,
    svf_enabled: bool = false,
    delay_samples: i32 = 0,
    pos: i32 = 0,
    total_samples: i32 = 0,
    gain_l: f32 = 0.707,
    gain_r: f32 = 0.707,
    noise_gain: f32 = 0,
    noise_decay: f32 = 0.002,
    noise_offset: usize = 0,
    b0: f32 = 0,
    b1: f32 = 0,
    b2: f32 = 0,
    a1: f32 = 0,
    a2: f32 = 0,
    a3: f32 = 0,
    x1: f32 = 0,
    x2: f32 = 0,
    y1: f32 = 0,
    y2: f32 = 0,
    f_start: f32 = 220,
    f_end: f32 = 110,
    body_gain: f32 = 0,
    phase: f32 = 0,
    body_len: i32 = 0,
    // ADSR synth parameters (mode == 4)
    atk_samples: i32 = 240,
    dec_samples: i32 = 2400,
    gate_samples: i32 = 9600,
    rel_samples: i32 = 3840,
    sustain_level: f32 = 0.7,
    env_rel_start: f32 = 0.7,
};

/// Comptime-generated deterministic white noise table (zero runtime init cost!).
const NOISE_TABLE: [NOISE_LEN]f32 = blk: {
    @setEvalBranchQuota(20000);
    var tbl: [NOISE_LEN]f32 = undefined;
    var s: u32 = 0x51A7F321;
    for (&tbl) |*slot| {
        s ^= s << 13;
        s ^= s >> 17;
        s ^= s << 5;
        slot.* = (@as(f32, @floatFromInt(s & 0xFFFF)) / 32767.5) - 1.0;
    }
    break :blk tbl;
};

const CMD_CAP = 128;
const AudioCmd = union(enum) {
    reset,
    play: Voice,
};

var g_voices: [MAX_VOICES]Voice = @splat(.{});
var g_muted: u32 = 0;
var g_master_gain_bits: u32 = @bitCast(@as(f32, 0.85));
var g_steal_cursor: usize = 0;
var g_rng: u32 = 0x9E3779B9;

var g_cmd_prod_lock: u32 align(64) = 0;
var g_cmd_head: usize align(64) = 0;
var g_cmd_tail: usize align(64) = 0;
var g_cmd_ring: [CMD_CAP]AudioCmd = undefined;

// Bounded zero-allocation stereo ping-pong delay FX state (owned by render thread)
var g_delay_l: [DELAY_MAX_FRAMES]f32 = @splat(0.0);
var g_delay_r: [DELAY_MAX_FRAMES]f32 = @splat(0.0);
var g_delay_pos: usize = 0;
// Atomic delay controls (lock-free UI -> audio thread)
var g_delay_samples: u32 align(64) = 12000; // 250ms default
var g_delay_feedback_bits: u32 align(64) = 0; // 0.0 default
var g_delay_wet_bits: u32 align(64) = 0; // 0.0 default (zero cost bypass)

// Lock-free real-time oscilloscope & stereo VU meter ring (audio -> 120Hz UI thread)
var g_scope_l: [SCOPE_LEN]u32 = @splat(0);
var g_scope_r: [SCOPE_LEN]u32 = @splat(0);
var g_scope_write_idx: usize align(64) = 0;
var g_peak_l_bits: u32 align(64) = 0;
var g_peak_r_bits: u32 align(64) = 0;

inline fn flushDenormal(x: f32) f32 {
    if (!math.isFinite(x) or @abs(x) < 1.0e-18) return 0.0;
    return x;
}

inline fn clampFinite(x: f32, lo: f32, hi: f32) f32 {
    if (!math.isFinite(x)) return 0.0;
    return @min(hi, @max(lo, x));
}

/// Fast C1-continuous rational soft-clipper approximating tanh(x) in [-1, 1].
/// Exact slope 1 at x=0, saturates smoothly to +/-1 at |x|=3 with zero derivative.
inline fn fastTanh1(x_in: f32) f32 {
    const x = flushDenormal(x_in);
    const c = @min(@as(f32, 3.0), @max(@as(f32, -3.0), x));
    const c2 = c * c;
    return c * (27.0 + c2) / (27.0 + 9.0 * c2);
}

const Vec4 = @Vector(4, f32);

/// 4-wide SIMD rational soft-clipper + NaN/denormal guard.
inline fn fastTanh4(v_in: Vec4) Vec4 {
    const zero: Vec4 = @splat(0.0);
    const eps: Vec4 = @splat(1.0e-18);
    const lo: Vec4 = @splat(-3.0);
    const hi: Vec4 = @splat(3.0);
    const c27: Vec4 = @splat(27.0);
    const c9: Vec4 = @splat(9.0);
    const big: Vec4 = @splat(1.0e30);

    // Replace NaN/Inf/subnormals with 0.0 before clipping
    const is_valid = (v_in == v_in) & (@abs(v_in) < big) & (@abs(v_in) >= eps);
    const clean = @select(f32, is_valid, v_in, zero);
    const c = @min(hi, @max(lo, clean));
    const c2 = c * c;
    return (c * (c27 + c2)) / (c27 + c9 * c2);
}

/// Anti-aliasing PolyBLEP residual for saw & square oscillators.
inline fn polyBlep(t: f32, dt: f32) f32 {
    if (dt <= 0.0 or dt >= 0.5) return 0.0;
    if (t < dt) {
        const u = t / dt;
        return u + u - u * u - 1.0;
    } else if (t > 1.0 - dt) {
        const u = (t - 1.0) / dt;
        return u * u + u + u + 1.0;
    }
    return 0.0;
}

fn nextRand() u32 {
    var x = @atomicRmw(u32, &g_rng, .Add, 0x9E3779B9, .monotonic);
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    return x;
}

fn pushCmd(cmd: AudioCmd) void {
    while (@atomicRmw(u32, &g_cmd_prod_lock, .Xchg, 1, .acquire) != 0) {
        std.atomic.spinLoopHint();
    }
    defer @atomicStore(u32, &g_cmd_prod_lock, 0, .release);

    const h = @atomicLoad(usize, &g_cmd_head, .monotonic);
    const t = @atomicLoad(usize, &g_cmd_tail, .acquire);
    if (h -% t >= CMD_CAP) return;
    g_cmd_ring[h & (CMD_CAP - 1)] = cmd;
    @atomicStore(usize, &g_cmd_head, h +% 1, .release);
}

fn drainCommands() void {
    var t = @atomicLoad(usize, &g_cmd_tail, .monotonic);
    const h = @atomicLoad(usize, &g_cmd_head, .acquire);
    while (t != h) {
        const cmd = g_cmd_ring[t & (CMD_CAP - 1)];
        t +%= 1;
        switch (cmd) {
            .reset => {
                for (&g_voices) |*v| v.active = 0;
                g_steal_cursor = 0;
                @memset(&g_delay_l, 0.0);
                @memset(&g_delay_r, 0.0);
                g_delay_pos = 0;
                for (0..SCOPE_LEN) |k| {
                    @atomicStore(u32, &g_scope_l[k], 0, .monotonic);
                    @atomicStore(u32, &g_scope_r[k], 0, .monotonic);
                }
                @atomicStore(u32, &g_peak_l_bits, 0, .monotonic);
                @atomicStore(u32, &g_peak_r_bits, 0, .monotonic);
            },
            .play => |voice| {
                var target_slot: ?*Voice = null;
                for (&g_voices) |*v| {
                    if (v.active == 0) {
                        target_slot = v;
                        break;
                    }
                }
                const slot = target_slot orelse blk: {
                    const idx = g_steal_cursor % MAX_VOICES;
                    g_steal_cursor +%= 1;
                    break :blk &g_voices[idx];
                };
                slot.* = voice;
                slot.active = 1;
            },
        }
    }
    @atomicStore(usize, &g_cmd_tail, t, .release);
}

fn setupBandpass(v: *Voice, freq_in: f32, q_in: f32) void {
    const freq = if (math.isFinite(freq_in)) @min(14000.0, @max(60.0, freq_in)) else 1000.0;
    const q = if (math.isFinite(q_in)) @max(0.35, q_in) else 1.0;
    const w0 = 2.0 * math.pi * freq / SAMPLE_RATE;
    const alpha = @sin(w0) / (2.0 * q);
    const a0 = 1.0 + alpha;
    v.b0 = alpha / a0;
    v.b1 = 0.0;
    v.b2 = -alpha / a0;
    v.a1 = (-2.0 * @cos(w0)) / a0;
    v.a2 = (1.0 - alpha) / a0;
    v.x1 = 0;
    v.x2 = 0;
    v.y1 = 0;
    v.y2 = 0;
}

/// Cytomic / Andy Simper 2-pole trapezoidal SVF lowpass (unconditionally stable up to Nyquist).
fn setupSvfLowpass(v: *Voice, cutoff_hz: f32) void {
    if (!math.isFinite(cutoff_hz) or cutoff_hz <= 0.0) {
        v.svf_enabled = false;
        return;
    }
    const fc = @min(18000.0, @max(30.0, cutoff_hz));
    const g = @tan(math.pi * fc / SAMPLE_RATE);
    const k: f32 = 1.41421356; // Butterworth Q = 0.7071
    v.a1 = 1.0 / (1.0 + g * (g + k));
    v.a2 = g * v.a1;
    v.a3 = g * v.a2;
    v.y1 = 0.0;
    v.y2 = 0.0;
    v.svf_enabled = true;
}

fn setPan(v: *Voice, pan_in: f32) void {
    const pan = if (math.isFinite(pan_in)) @min(1.0, @max(-1.0, pan_in)) else 0.0;
    const ang = (pan + 1.0) * 0.25 * math.pi;
    v.gain_l = @cos(ang);
    v.gain_r = @sin(ang);
}

pub fn midiToHz(midi_note: i32) f32 {
    const clamped: i32 = @min(127, @max(0, midi_note));
    return 440.0 * @exp2(@as(f32, @floatFromInt(clamped - 69)) / 12.0);
}

pub fn setDelay(delay_ms: f32, feedback: f32, wet: f32) void {
    const safe_ms: f32 = if (math.isFinite(delay_ms) and delay_ms > 0.0)
        @min(500.0, @max(1.0, delay_ms))
    else
        250.0;
    const raw_samples: usize = @intFromFloat(SAMPLE_RATE * safe_ms * 0.001);
    const clamped_samples: u32 = @intCast(@min(DELAY_MAX_FRAMES - 1, @max(1, raw_samples)));
    const safe_fb: f32 = if (math.isFinite(feedback)) @min(0.85, @max(0.0, feedback)) else 0.0;
    const safe_wet: f32 = if (math.isFinite(wet)) @min(1.0, @max(0.0, wet)) else 0.0;

    @atomicStore(u32, &g_delay_samples, clamped_samples, .monotonic);
    @atomicStore(u32, &g_delay_feedback_bits, @bitCast(safe_fb), .monotonic);
    @atomicStore(u32, &g_delay_wet_bits, @bitCast(safe_wet), .monotonic);
}

pub fn readScope(out_samples: ?[]f32, out_peak_l: ?*f32, out_peak_r: ?*f32) u32 {
    if (out_peak_l) |pl| pl.* = @bitCast(@atomicLoad(u32, &g_peak_l_bits, .monotonic));
    if (out_peak_r) |pr| pr.* = @bitCast(@atomicLoad(u32, &g_peak_r_bits, .monotonic));
    const dst = out_samples orelse return 0;
    const n = @min(dst.len, SCOPE_LEN);
    if (n == 0) return 0;

    const w = @atomicLoad(usize, &g_scope_write_idx, .acquire);
    const start = w -% n;
    for (0..n) |i| {
        const idx = (start +% i) & (SCOPE_LEN - 1);
        const l: f32 = @bitCast(@atomicLoad(u32, &g_scope_l[idx], .monotonic));
        const r: f32 = @bitCast(@atomicLoad(u32, &g_scope_r[idx], .monotonic));
        dst[i] = 0.5 * (l + r);
    }
    return @intCast(n);
}

pub fn readScopeStereo(out_l: ?[]f32, out_r: ?[]f32, out_peak_l: ?*f32, out_peak_r: ?*f32) u32 {
    if (out_peak_l) |pl| pl.* = @bitCast(@atomicLoad(u32, &g_peak_l_bits, .monotonic));
    if (out_peak_r) |pr| pr.* = @bitCast(@atomicLoad(u32, &g_peak_r_bits, .monotonic));
    const dst_l = out_l orelse return 0;
    const dst_r = out_r orelse return 0;
    const n = @min(@min(dst_l.len, dst_r.len), SCOPE_LEN);
    if (n == 0) return 0;

    const w = @atomicLoad(usize, &g_scope_write_idx, .acquire);
    const start = w -% n;
    for (0..n) |i| {
        const idx = (start +% i) & (SCOPE_LEN - 1);
        dst_l[i] = @bitCast(@atomicLoad(u32, &g_scope_l[idx], .monotonic));
        dst_r[i] = @bitCast(@atomicLoad(u32, &g_scope_r[idx], .monotonic));
    }
    return @intCast(n);
}

inline fn synthVoiceSample(v: *Voice) f32 {
    var s: f32 = 0.0;
    const p = v.pos;
    const pf: f32 = @floatFromInt(p);

    switch (v.mode) {
        0 => {
            if (p < NOISE_LEN and v.noise_gain > 0.0001) {
                const env = @exp(-pf * v.noise_decay);
                const idx = (@as(usize, @intCast(p)) + v.noise_offset) & (NOISE_LEN - 1);
                const x0 = NOISE_TABLE[idx] * env;
                const y0 = v.b0 * x0 + v.b1 * v.x1 + v.b2 * v.x2 - v.a1 * v.y1 - v.a2 * v.y2;
                v.x2 = v.x1;
                v.x1 = x0;
                v.y2 = v.y1;
                v.y1 = flushDenormal(y0);
                s += v.y1 * v.noise_gain;
            }
            if (p < v.body_len and v.body_gain > 0.0001) {
                const t = pf / @as(f32, @floatFromInt(v.body_len));
                const freq = v.f_start * math.pow(f32, v.f_end / v.f_start, t);
                v.phase += 2.0 * math.pi * freq / SAMPLE_RATE;
                s += @sin(v.phase) * v.body_gain * @exp(-t * 5.0);
            }
        },
        1 => {
            const t = pf / @as(f32, @floatFromInt(v.total_samples));
            const freq = v.f_start * math.pow(f32, v.f_end / v.f_start, t);
            v.phase += freq / SAMPLE_RATE;
            const ph = v.phase - @floor(v.phase);
            const tri = 4.0 * @abs(ph - 0.5) - 1.0;
            s += tri * v.body_gain * @exp(-t * 4.5);
        },
        2 => {
            const t = pf / @as(f32, @floatFromInt(v.total_samples));
            const freq = v.f_start * math.pow(f32, v.f_end / v.f_start, t);
            v.phase += 2.0 * math.pi * freq / SAMPLE_RATE;
            const atk: f32 = if (t < 0.06) t / 0.06 else 1.0;
            const rel = @exp(-t * 4.8);
            s += @sin(v.phase) * v.body_gain * atk * rel;
        },
        4 => {
            // Polyphonic ADSR musical synthesizer voice with PolyBLEP + optional 2-pole SVF lowpass
            const dt_ph = v.f_start / SAMPLE_RATE;
            var ph = v.phase;
            const osc: f32 = switch (v.wave) {
                0 => @sin(ph * 2.0 * math.pi),
                1 => 4.0 * @abs(ph - 0.5) - 1.0,
                2 => (2.0 * ph - 1.0) - polyBlep(ph, dt_ph),
                else => blk: {
                    const sq: f32 = if (ph < 0.5) 1.0 else -1.0;
                    const ph2 = if (ph + 0.5 >= 1.0) ph - 0.5 else ph + 0.5;
                    break :blk sq + polyBlep(ph, dt_ph) - polyBlep(ph2, dt_ph);
                },
            };
            ph += dt_ph;
            if (ph >= 1.0) ph -= @floor(ph);
            v.phase = ph;

            // Compute ADSR envelope
            var env: f32 = 0.0;
            if (p < v.gate_samples) {
                if (p < v.atk_samples) {
                    env = @as(f32, @floatFromInt(p + 1)) / @as(f32, @floatFromInt(v.atk_samples));
                } else if (p < v.atk_samples + v.dec_samples) {
                    const dp: f32 = @floatFromInt(p - v.atk_samples);
                    const dt_dec = dp / @as(f32, @floatFromInt(v.dec_samples));
                    env = 1.0 + (v.sustain_level - 1.0) * dt_dec;
                } else {
                    env = v.sustain_level;
                }
                v.env_rel_start = env;
            } else {
                const rp: f32 = @floatFromInt(p - v.gate_samples);
                const rt = @min(1.0, rp / @as(f32, @floatFromInt(v.rel_samples)));
                const inv = 1.0 - rt;
                env = v.env_rel_start * inv * inv;
            }

            var sig = osc * env * v.body_gain;
            if (v.svf_enabled) {
                const v3 = sig - v.y2;
                const v1 = v.a1 * v.y1 + v.a2 * v3;
                const v2 = v.y2 + v.a2 * v.y1 + v.a3 * v3;
                v.y1 = flushDenormal(2.0 * v1 - v.y1);
                v.y2 = flushDenormal(2.0 * v2 - v.y2);
                sig = v2;
            }
            s = sig;
        },
        else => {
            const t = pf / @as(f32, @floatFromInt(v.total_samples));
            const env = @sin(t * math.pi);
            const idx = (@as(usize, @intCast(p)) + v.noise_offset) & (NOISE_LEN - 1);
            const x0 = NOISE_TABLE[idx] * env;
            const y0 = v.b0 * x0 + v.b1 * v.x1 + v.b2 * v.x2 - v.a1 * v.y1 - v.a2 * v.y2;
            v.x2 = v.x1;
            v.x1 = x0;
            v.y2 = v.y1;
            v.y1 = flushDenormal(y0);
            s += v.y1 * v.noise_gain;
        },
    }
    return s;
}

fn pushScopeTap(out_l: []const f32, out_r: ?[]const f32, frames: usize, peak_l: f32, peak_r: f32) void {
    @atomicStore(u32, &g_peak_l_bits, @bitCast(peak_l), .monotonic);
    @atomicStore(u32, &g_peak_r_bits, @bitCast(peak_r), .monotonic);

    if (frames == 0) return;
    const tail_n = @min(frames, SCOPE_LEN);
    const src_off = frames - tail_n;
    var w = @atomicLoad(usize, &g_scope_write_idx, .monotonic);
    for (0..tail_n) |k| {
        const idx = (w +% k) & (SCOPE_LEN - 1);
        const sl = out_l[src_off + k];
        const sr = if (out_r) |r| r[src_off + k] else sl;
        @atomicStore(u32, &g_scope_l[idx], @bitCast(sl), .monotonic);
        @atomicStore(u32, &g_scope_r[idx], @bitCast(sr), .monotonic);
    }
    w +%= tail_n;
    @atomicStore(usize, &g_scope_write_idx, w, .release);
}

pub fn renderOffline(out_l: []f32, out_r: ?[]f32) void {
    const frames = if (out_r) |r| @min(out_l.len, r.len) else out_l.len;
    @memset(out_l[0..frames], 0.0);
    if (out_r) |r| @memset(r[0..frames], 0.0);
    drainCommands();
    if (frames == 0) return;
    if (@atomicLoad(u32, &g_muted, .monotonic) != 0) {
        pushScopeTap(out_l, out_r, frames, 0.0, 0.0);
        return;
    }

    const master_gain: f32 = @bitCast(@atomicLoad(u32, &g_master_gain_bits, .monotonic));
    const CHUNK = 64;
    var mono_blk: [CHUNK]f32 = undefined;

    // 1. Voice rendering + SIMD-assisted stereo mixdown in cache-hot 64-sample chunks
    for (&g_voices) |*v| {
        if (v.active == 0) continue;
        const gl = v.gain_l * master_gain;
        const gr = v.gain_r * master_gain;
        const gl_v: Vec4 = @splat(gl);
        const gr_v: Vec4 = @splat(gr);

        var offset: usize = 0;
        while (offset < frames and v.active != 0) {
            const blk_n = @min(CHUNK, frames - offset);
            var active_count: usize = 0;
            for (0..blk_n) |k| {
                if (v.delay_samples > 0) {
                    v.delay_samples -= 1;
                    mono_blk[k] = 0.0;
                    active_count = k + 1;
                    continue;
                }
                if (v.pos >= v.total_samples) {
                    v.active = 0;
                    break;
                }
                mono_blk[k] = synthVoiceSample(v);
                v.pos += 1;
                active_count = k + 1;
            }
            if (active_count == 0) break;

            // 4-wide SIMD stereo gain & accumulation
            var k: usize = 0;
            while (k + 4 <= active_count) : (k += 4) {
                const m: Vec4 = mono_blk[k..][0..4].*;
                const l_cur: Vec4 = out_l[offset + k ..][0..4].*;
                out_l[offset + k ..][0..4].* = l_cur + m * gl_v;
                if (out_r) |r| {
                    const r_cur: Vec4 = r[offset + k ..][0..4].*;
                    r[offset + k ..][0..4].* = r_cur + m * gr_v;
                }
            }
            while (k < active_count) : (k += 1) {
                const m = mono_blk[k];
                out_l[offset + k] += m * gl;
                if (out_r) |r| r[offset + k] += m * gr;
            }
            offset += blk_n;
        }
    }

    // 2. Zero-allocation Stereo Ping-Pong Delay FX (zero cost when wet == 0)
    const wet: f32 = @bitCast(@atomicLoad(u32, &g_delay_wet_bits, .monotonic));
    if (wet > 0.0) {
        const fb: f32 = @bitCast(@atomicLoad(u32, &g_delay_feedback_bits, .monotonic));
        const d_samp: usize = @min(DELAY_MAX_FRAMES - 1, @max(1, @as(usize, @atomicLoad(u32, &g_delay_samples, .monotonic))));
        const dry = 1.0 - wet;
        var pos = g_delay_pos;

        if (out_r) |r| {
            for (0..frames) |i| {
                const read_idx = if (pos >= d_samp) pos - d_samp else pos + DELAY_MAX_FRAMES - d_samp;
                const tap_l = flushDenormal(g_delay_l[read_idx]);
                const tap_r = flushDenormal(g_delay_r[read_idx]);
                const in_l = flushDenormal(out_l[i]);
                const in_r = flushDenormal(r[i]);

                // Cross-coupled stereo ping-pong feedback
                g_delay_l[pos] = clampFinite(in_r + tap_r * fb, -4.0, 4.0);
                g_delay_r[pos] = clampFinite(in_l + tap_l * fb, -4.0, 4.0);

                out_l[i] = in_l * dry + tap_l * wet;
                r[i] = in_r * dry + tap_r * wet;

                pos += 1;
                if (pos >= DELAY_MAX_FRAMES) pos = 0;
            }
        } else {
            for (0..frames) |i| {
                const read_idx = if (pos >= d_samp) pos - d_samp else pos + DELAY_MAX_FRAMES - d_samp;
                const tap_l = flushDenormal(g_delay_l[read_idx]);
                const tap_r = flushDenormal(g_delay_r[read_idx]);
                const in_l = flushDenormal(out_l[i]);

                g_delay_l[pos] = clampFinite(in_l + tap_r * fb, -4.0, 4.0);
                g_delay_r[pos] = clampFinite(in_l + tap_l * fb, -4.0, 4.0);

                out_l[i] = in_l * dry + 0.5 * (tap_l + tap_r) * wet;

                pos += 1;
                if (pos >= DELAY_MAX_FRAMES) pos = 0;
            }
        }
        g_delay_pos = pos;
    }

    // 3. SIMD-assisted output soft-clipping, denormal flush, and stereo VU peak metering
    var peak_l_v: Vec4 = @splat(0.0);
    var peak_r_v: Vec4 = @splat(0.0);
    var i: usize = 0;
    if (out_r) |r| {
        while (i + 4 <= frames) : (i += 4) {
            const cl = fastTanh4(out_l[i..][0..4].*);
            const cr = fastTanh4(r[i..][0..4].*);
            out_l[i..][0..4].* = cl;
            r[i..][0..4].* = cr;
            peak_l_v = @max(peak_l_v, @abs(cl));
            peak_r_v = @max(peak_r_v, @abs(cr));
        }
        var peak_l = @reduce(.Max, peak_l_v);
        var peak_r = @reduce(.Max, peak_r_v);
        while (i < frames) : (i += 1) {
            const cl = fastTanh1(out_l[i]);
            const cr = fastTanh1(r[i]);
            out_l[i] = cl;
            r[i] = cr;
            peak_l = @max(peak_l, @abs(cl));
            peak_r = @max(peak_r, @abs(cr));
        }
        pushScopeTap(out_l, out_r, frames, peak_l, peak_r);
    } else {
        while (i + 4 <= frames) : (i += 4) {
            const cl = fastTanh4(out_l[i..][0..4].*);
            out_l[i..][0..4].* = cl;
            peak_l_v = @max(peak_l_v, @abs(cl));
        }
        var peak_l = @reduce(.Max, peak_l_v);
        while (i < frames) : (i += 1) {
            const cl = fastTanh1(out_l[i]);
            out_l[i] = cl;
            peak_l = @max(peak_l, @abs(cl));
        }
        pushScopeTap(out_l, null, frames, peak_l, peak_l);
    }
}

// =========================================================================
// C-ABI Exports (mf_audio.h DSP core — CoreAudio host lives in mf_audio_mac.c)
// =========================================================================
export fn mf_audio_set_master_gain(g: f32) void {
    const clamped: f32 = if (math.isFinite(g)) @min(1.0, @max(0.0, g)) else 0.0;
    @atomicStore(u32, &g_master_gain_bits, @bitCast(clamped), .monotonic);
}
export fn mf_audio_set_muted(muted: bool) void {
    @atomicStore(u32, &g_muted, if (muted) 1 else 0, .monotonic);
}
export fn mf_audio_is_muted() bool {
    return @atomicLoad(u32, &g_muted, .monotonic) != 0;
}
export fn mf_audio_reset_voices() void {
    pushCmd(.reset);
}

export fn mf_audio_set_delay(delay_ms: f32, feedback: f32, wet: f32) void {
    setDelay(delay_ms, feedback, wet);
}

export fn mf_audio_read_scope(out_samples: ?[*]f32, max_n: u32, out_peak_l: ?*f32, out_peak_r: ?*f32) u32 {
    const dst: ?[]f32 = if (out_samples) |p| p[0..max_n] else null;
    return readScope(dst, out_peak_l, out_peak_r);
}

export fn mf_audio_read_scope_stereo(out_l: ?[*]f32, out_r: ?[*]f32, max_n: u32, out_peak_l: ?*f32, out_peak_r: ?*f32) u32 {
    const dl: ?[]f32 = if (out_l) |p| p[0..max_n] else null;
    const dr: ?[]f32 = if (out_r) |p| p[0..max_n] else null;
    return readScopeStereo(dl, dr, out_peak_l, out_peak_r);
}

export fn mf_audio_midi_to_hz(midi_note: c_int) f32 {
    return midiToHz(midi_note);
}

pub fn playNote(
    midi_note: i32,
    wave: WaveKind,
    attack_sec: f32,
    decay_sec: f32,
    sustain_level: f32,
    release_sec: f32,
    hold_sec: f32,
    gain: f32,
    pan: f32,
    cutoff_hz: f32,
) void {
    if (mf_audio_is_muted()) return;
    const freq = midiToHz(midi_note);
    const safe_atk = if (math.isFinite(attack_sec) and attack_sec > 0.0) @min(10.0, @max(0.001, attack_sec)) else 0.005;
    const safe_dec = if (math.isFinite(decay_sec) and decay_sec > 0.0) @min(10.0, @max(0.001, decay_sec)) else 0.05;
    const safe_sus = if (math.isFinite(sustain_level)) @min(1.0, @max(0.0, sustain_level)) else 0.7;
    const safe_rel = if (math.isFinite(release_sec) and release_sec > 0.0) @min(10.0, @max(0.002, release_sec)) else 0.08;
    const safe_hold = if (math.isFinite(hold_sec) and hold_sec > 0.0) @min(30.0, @max(0.005, hold_sec)) else 0.2;
    const safe_gain = if (math.isFinite(gain)) @min(4.0, @max(0.0, gain)) else 0.0;

    const atk_s: i32 = @max(1, @as(i32, @intFromFloat(SAMPLE_RATE * safe_atk)));
    const dec_s: i32 = @max(1, @as(i32, @intFromFloat(SAMPLE_RATE * safe_dec)));
    const gate_s: i32 = @max(1, @as(i32, @intFromFloat(SAMPLE_RATE * safe_hold)));
    const rel_s: i32 = @max(1, @as(i32, @intFromFloat(SAMPLE_RATE * safe_rel)));

    var v = Voice{
        .active = 1,
        .mode = 4,
        .wave = @intCast(@intFromEnum(wave)),
        .delay_samples = 0,
        .pos = 0,
        .total_samples = gate_s + rel_s,
        .f_start = freq,
        .f_end = freq,
        .body_gain = safe_gain,
        .phase = 0.0,
        .atk_samples = atk_s,
        .dec_samples = dec_s,
        .gate_samples = gate_s,
        .rel_samples = rel_s,
        .sustain_level = safe_sus,
        .env_rel_start = safe_sus,
    };
    setPan(&v, pan);
    setupSvfLowpass(&v, cutoff_hz);
    pushCmd(.{ .play = v });
}

export fn mf_audio_play_note(
    midi_note: c_int,
    wave_raw: c_int,
    attack_sec: f32,
    decay_sec: f32,
    sustain_level: f32,
    release_sec: f32,
    hold_sec: f32,
    gain: f32,
    pan: f32,
    cutoff_hz: f32,
) void {
    const wave: WaveKind = if (wave_raw >= 0 and wave_raw <= @intFromEnum(WaveKind.square))
        @enumFromInt(wave_raw)
    else
        .sine;
    playNote(midi_note, wave, attack_sec, decay_sec, sustain_level, release_sec, hold_sec, gain, pan, cutoff_hz);
}

export fn mf_audio_play_tone(f_start: f32, f_end: f32, dur: f32, gain: f32, pan: f32, delay: f32) void {
    if (mf_audio_is_muted()) return;
    const safe_dur = if (math.isFinite(dur)) @min(30.0, @max(0.01, dur)) else 0.1;
    const safe_delay = if (math.isFinite(delay) and delay > 0.0) @min(10.0, delay) else 0.0;
    const safe_fs = if (math.isFinite(f_start)) @min(20000.0, @max(30.0, f_start)) else 440.0;
    const safe_fe = if (math.isFinite(f_end) and f_end > 30.0) @min(20000.0, f_end) else safe_fs;
    const safe_gain = if (math.isFinite(gain)) @min(4.0, @max(0.0, gain)) else 0.0;

    var v = Voice{
        .active = 1,
        .mode = 2,
        .delay_samples = @intFromFloat(SAMPLE_RATE * safe_delay),
        .pos = 0,
        .total_samples = @intFromFloat(SAMPLE_RATE * safe_dur),
        .f_start = safe_fs,
        .f_end = safe_fe,
        .body_gain = safe_gain,
        .phase = 0.0,
    };
    setPan(&v, pan);
    pushCmd(.{ .play = v });
}

pub fn play(preset: SfxPreset, pitch_in: f32, pan: f32) void {
    if (mf_audio_is_muted()) return;
    const pitch = if (math.isFinite(pitch_in)) @min(2.5, @max(0.4, pitch_in)) else 1.0;
    if (preset == .success_chime) {
        const notes = [_]f32{ 523.25, 659.25, 783.99 };
        for (notes, 0..) |n, idx| {
            const p: f32 = (@as(f32, @floatFromInt(idx)) - 1.0) * 0.25;
            mf_audio_play_tone(n * pitch, n * pitch, 0.24, 0.14, p, @as(f32, @floatFromInt(idx)) * 0.07);
        }
        return;
    }
    var v = Voice{
        .active = 1,
        .delay_samples = 0,
        .pos = 0,
        .phase = 0.0,
        .noise_offset = nextRand() & (NOISE_LEN - 1),
    };
    setPan(&v, pan);

    switch (preset) {
        .tactile => {
            v.mode = 0;
            v.total_samples = @intFromFloat(SAMPLE_RATE * 0.052);
            v.body_len = @intFromFloat(SAMPLE_RATE * 0.044);
            v.noise_decay = 1.0 / (SAMPLE_RATE * 0.0085);
            setupBandpass(&v, 1560.0 * pitch, 1.4);
            v.noise_gain = 0.24;
            v.f_start = 210.0 * pitch;
            v.f_end = v.f_start * 0.48;
            v.body_gain = 0.12;
        },
        .clicky => {
            v.mode = 0;
            v.total_samples = @intFromFloat(SAMPLE_RATE * 0.046);
            v.body_len = @intFromFloat(SAMPLE_RATE * 0.036);
            v.noise_decay = 1.0 / (SAMPLE_RATE * 0.0065);
            setupBandpass(&v, 3200.0 * pitch, 2.5);
            v.noise_gain = 0.28;
            v.f_start = 275.0 * pitch;
            v.f_end = v.f_start * 0.48;
            v.body_gain = 0.11;
        },
        .linear => {
            v.mode = 0;
            v.total_samples = @intFromFloat(SAMPLE_RATE * 0.048);
            v.body_len = @intFromFloat(SAMPLE_RATE * 0.040);
            v.noise_decay = 1.0 / (SAMPLE_RATE * 0.009);
            setupBandpass(&v, 1020.0 * pitch, 1.0);
            v.noise_gain = 0.15;
            v.f_start = 170.0 * pitch;
            v.f_end = v.f_start * 0.48;
            v.body_gain = 0.10;
        },
        .ui_tick => {
            v.mode = 0;
            v.total_samples = @intFromFloat(SAMPLE_RATE * 0.022);
            v.body_len = @intFromFloat(SAMPLE_RATE * 0.018);
            v.noise_decay = 1.0 / (SAMPLE_RATE * 0.004);
            setupBandpass(&v, 2400.0 * pitch, 2.2);
            v.noise_gain = 0.12;
            v.f_start = 620.0 * pitch;
            v.f_end = 420.0 * pitch;
            v.body_gain = 0.08;
        },
        .toggle_on => {
            v.mode = 2;
            v.total_samples = @intFromFloat(SAMPLE_RATE * 0.065);
            v.f_start = 420.0 * pitch;
            v.f_end = 680.0 * pitch;
            v.body_gain = 0.12;
        },
        .toggle_off => {
            v.mode = 2;
            v.total_samples = @intFromFloat(SAMPLE_RATE * 0.065);
            v.f_start = 580.0 * pitch;
            v.f_end = 360.0 * pitch;
            v.body_gain = 0.11;
        },
        .error_thud => {
            v.mode = 1;
            v.total_samples = @intFromFloat(SAMPLE_RATE * 0.095);
            v.f_start = 148.0 * pitch;
            v.f_end = 68.0 * pitch;
            v.body_gain = 0.16;
        },
        .swoosh => {
            v.mode = 3;
            v.total_samples = @intFromFloat(SAMPLE_RATE * 0.14);
            setupBandpass(&v, 950.0 * pitch, 1.2);
            v.noise_gain = 0.16;
        },
        .success_chime => unreachable,
    }
    pushCmd(.{ .play = v });
}

export fn mf_audio_play(preset_raw: c_int, pitch_in: f32, pan: f32) void {
    if (preset_raw < 0 or preset_raw > @intFromEnum(SfxPreset.swoosh)) return;
    play(@enumFromInt(preset_raw), pitch_in, pan);
}

export fn mf_audio_render_offline(out_l: ?[*]f32, out_r: ?[*]f32, frames: u32) void {
    const l = out_l orelse return;
    if (frames == 0) return;
    const r: ?[]f32 = if (out_r) |rp| rp[0..frames] else null;
    renderOffline(l[0..frames], r);
}

// =========================================================================
// Zig Native Tests
// =========================================================================
test "All DSP presets, stereo pan, voice stealing and mute" {
    var buf_l: [2048]f32 = undefined;
    var buf_r: [2048]f32 = undefined;
    setDelay(0.0, 0.0, 0.0);

    for (std.enums.values(SfxPreset)) |preset| {
        mf_audio_reset_voices();
        mf_audio_set_muted(false);
        mf_audio_set_master_gain(0.85);
        play(preset, 1.0, 0.0);
        renderOffline(&buf_l, &buf_r);
        var peak: f32 = 0.0;
        for (buf_l, buf_r) |sl, sr| {
            try std.testing.expect(math.isFinite(sl) and math.isFinite(sr));
            try std.testing.expect(@abs(sl) <= 1.0 and @abs(sr) <= 1.0);
            peak = @max(peak, @abs(sl));
        }
        try std.testing.expect(peak > 0.005);
    }

    // Hard-left stereo pan
    mf_audio_reset_voices();
    mf_audio_play_tone(440.0, 440.0, 0.08, 0.3, -1.0, 0.0);
    renderOffline(buf_l[0..1024], buf_r[0..1024]);
    var el: f32 = 0;
    var er: f32 = 0;
    for (buf_l[0..1024], buf_r[0..1024]) |sl, sr| {
        el += sl * sl;
        er += sr * sr;
    }
    try std.testing.expect(el > 0.05 and er < 1e-4);

    // 40-voice saturation stress test
    mf_audio_reset_voices();
    for (0..40) |k| play(.clicky, 0.8 + 0.02 * @as(f32, @floatFromInt(k)), 0.0);
    renderOffline(&buf_l, &buf_r);
    for (buf_l) |s| try std.testing.expect(math.isFinite(s) and @abs(s) <= 1.0);

    // Mute silence
    mf_audio_set_muted(true);
    play(.success_chime, 1.0, 0.0);
    renderOffline(buf_l[0..512], buf_r[0..512]);
    for (buf_l[0..512]) |s| try std.testing.expectEqual(@as(f32, 0.0), s);
    mf_audio_set_muted(false);
}

test "MIDI note frequencies, polyphonic ADSR synth waveforms and SVF lowpass" {
    try std.testing.expectApproxEqAbs(@as(f32, 440.0), midiToHz(69), 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 261.6256), midiToHz(60), 1e-2);
    try std.testing.expectApproxEqAbs(@as(f32, 880.0), midiToHz(81), 1e-2);
    try std.testing.expectApproxEqAbs(@as(f32, 220.0), midiToHz(57), 1e-2);
    // Clamping outside 0..127
    try std.testing.expectEqual(midiToHz(0), midiToHz(-50));
    try std.testing.expectEqual(midiToHz(127), midiToHz(999));

    setDelay(0.0, 0.0, 0.0);
    mf_audio_set_muted(false);
    mf_audio_set_master_gain(0.85);

    var buf_l: [2048]f32 = undefined;
    var buf_r: [2048]f32 = undefined;

    // Test every waveform with ADSR
    for (std.enums.values(WaveKind)) |w| {
        mf_audio_reset_voices();
        playNote(60, w, 0.005, 0.02, 0.6, 0.02, 0.03, 0.35, 0.0, 0.0);
        renderOffline(&buf_l, &buf_r);
        var peak: f32 = 0.0;
        for (buf_l, buf_r) |sl, sr| {
            try std.testing.expect(math.isFinite(sl) and math.isFinite(sr));
            try std.testing.expect(@abs(sl) <= 1.0 and @abs(sr) <= 1.0);
            peak = @max(peak, @abs(sl));
        }
        try std.testing.expect(peak > 0.05);
    }

    // SVF lowpass attenuates high-frequency harmonics on saw wave
    var raw_l: [2048]f32 = undefined;
    var raw_r: [2048]f32 = undefined;
    var lp_l: [2048]f32 = undefined;
    var lp_r: [2048]f32 = undefined;

    mf_audio_reset_voices();
    playNote(84, .saw, 0.002, 0.01, 1.0, 0.01, 0.05, 0.3, 0.0, 0.0); // ~1046 Hz unfiltered
    renderOffline(&raw_l, &raw_r);

    mf_audio_reset_voices();
    playNote(84, .saw, 0.002, 0.01, 1.0, 0.01, 0.05, 0.3, 0.0, 250.0); // 250 Hz lowpass
    renderOffline(&lp_l, &lp_r);

    var e_raw: f32 = 0.0;
    var e_lp: f32 = 0.0;
    for (raw_l, lp_l) |a, b| {
        e_raw += a * a;
        e_lp += b * b;
    }
    try std.testing.expect(e_raw > e_lp * 4.0);

    // Polyphonic C-major triad + NaN resilience
    mf_audio_reset_voices();
    playNote(60, .triangle, 0.005, 0.05, 0.7, 0.05, 0.1, 0.2, -0.5, 2200.0);
    playNote(64, .triangle, 0.005, 0.05, 0.7, 0.05, 0.1, 0.2, 0.0, 2200.0);
    playNote(67, .triangle, 0.005, 0.05, 0.7, 0.05, 0.1, 0.2, 0.5, 2200.0);
    mf_audio_play_note(60, 999, math.nan(f32), math.inf(f32), math.nan(f32), -1.0, math.inf(f32), math.nan(f32), math.nan(f32), math.nan(f32));
    renderOffline(&buf_l, &buf_r);
    for (buf_l, buf_r) |sl, sr| {
        try std.testing.expect(math.isFinite(sl) and math.isFinite(sr));
        try std.testing.expect(@abs(sl) <= 1.0 and @abs(sr) <= 1.0);
    }
    mf_audio_reset_voices();
}

test "Stereo ping-pong delay FX stability, ping-pong bounce, and wet=0 bypass" {
    mf_audio_set_muted(false);
    mf_audio_set_master_gain(1.0);
    mf_audio_reset_voices();

    // 25ms delay = 1200 frames @ 48kHz, high feedback clamped safely (request 5.0 -> 0.85)
    setDelay(25.0, 5.0, 0.6);

    // Short 10ms hard-left tone (480 frames)
    mf_audio_play_tone(660.0, 660.0, 0.01, 0.5, -1.0, 0.0);

    var b1_l: [1200]f32 = undefined;
    var b1_r: [1200]f32 = undefined;
    renderOffline(&b1_l, &b1_r); // t = 0..25ms: dry on L, R near silent

    var b2_l: [1200]f32 = undefined;
    var b2_r: [1200]f32 = undefined;
    renderOffline(&b2_l, &b2_r); // t = 25..50ms: 1st ping-pong echo arrives on R!

    var b3_l: [1200]f32 = undefined;
    var b3_r: [1200]f32 = undefined;
    renderOffline(&b3_l, &b3_r); // t = 50..75ms: 2nd ping-pong echo bounces back to L!

    var e1_l: f32 = 0;
    var e1_r: f32 = 0;
    var e2_l: f32 = 0;
    var e2_r: f32 = 0;
    var e3_l: f32 = 0;
    var e3_r: f32 = 0;
    for (0..1200) |k| {
        e1_l += b1_l[k] * b1_l[k];
        e1_r += b1_r[k] * b1_r[k];
        e2_l += b2_l[k] * b2_l[k];
        e2_r += b2_r[k] * b2_r[k];
        e3_l += b3_l[k] * b3_l[k];
        e3_r += b3_r[k] * b3_r[k];
    }
    try std.testing.expect(e1_l > 0.05 and e1_r < 1e-4);
    try std.testing.expect(e2_r > 0.02 and e2_l < 1e-4);
    try std.testing.expect(e3_l > 0.01 and e3_r < 1e-4);

    // Long decay stability test: after many blocks, energy decays and stays finite
    var tail_l: [2048]f32 = undefined;
    var tail_r: [2048]f32 = undefined;
    for (0..40) |_| {
        renderOffline(&tail_l, &tail_r);
        for (tail_l, tail_r) |sl, sr| {
            try std.testing.expect(math.isFinite(sl) and math.isFinite(sr));
            try std.testing.expect(@abs(sl) <= 1.0 and @abs(sr) <= 1.0);
        }
    }

    // NaN/Inf delay params must not break render
    setDelay(math.nan(f32), math.inf(f32), math.nan(f32));
    renderOffline(&tail_l, &tail_r);
    for (tail_l, tail_r) |sl, sr| try std.testing.expect(math.isFinite(sl) and math.isFinite(sr));

    setDelay(0.0, 0.0, 0.0);
    mf_audio_reset_voices();
}

test "Lock-free oscilloscope ring & stereo VU meter tap" {
    setDelay(0.0, 0.0, 0.0);
    mf_audio_set_muted(false);
    mf_audio_set_master_gain(0.9);
    mf_audio_reset_voices();

    // Render hard-left tone -> peak_l > 0, peak_r ~ 0, scope populated with chronological tail
    mf_audio_play_tone(440.0, 440.0, 0.05, 0.5, -1.0, 0.0);
    var buf_l: [512]f32 = undefined;
    var buf_r: [512]f32 = undefined;
    renderOffline(&buf_l, &buf_r);

    var scope_mono: [SCOPE_LEN]f32 = undefined;
    var pl: f32 = -1.0;
    var pr: f32 = -1.0;
    const n = readScope(&scope_mono, &pl, &pr);
    try std.testing.expectEqual(@as(u32, SCOPE_LEN), n);
    try std.testing.expect(pl > 0.1 and pr < 1e-3);

    // Chronological match against last SCOPE_LEN samples of rendered block
    for (0..SCOPE_LEN) |k| {
        const expected = 0.5 * (buf_l[512 - SCOPE_LEN + k] + buf_r[512 - SCOPE_LEN + k]);
        try std.testing.expectApproxEqAbs(expected, scope_mono[k], 1e-5);
    }

    // Stereo scope read matches exact left & right tails
    var sc_l: [64]f32 = undefined;
    var sc_r: [64]f32 = undefined;
    const ns = readScopeStereo(&sc_l, &sc_r, null, null);
    try std.testing.expectEqual(@as(u32, 64), ns);
    for (0..64) |k| {
        try std.testing.expectApproxEqAbs(buf_l[512 - 64 + k], sc_l[k], 1e-5);
        try std.testing.expectApproxEqAbs(buf_r[512 - 64 + k], sc_r[k], 1e-5);
    }

    // Muted block zeroes VU peaks & scope
    mf_audio_set_muted(true);
    renderOffline(&buf_l, &buf_r);
    _ = readScope(&scope_mono, &pl, &pr);
    try std.testing.expectEqual(@as(f32, 0.0), pl);
    try std.testing.expectEqual(@as(f32, 0.0), pr);
    for (scope_mono) |s| try std.testing.expectEqual(@as(f32, 0.0), s);

    mf_audio_set_muted(false);
    mf_audio_reset_voices();
}

test "Regression: Audio invalid enum, NaN/Inf params, and concurrent play + renderOffline + scope race-free" {
    setDelay(0.0, 0.0, 0.0);
    mf_audio_set_muted(false);
    mf_audio_reset_voices();
    mf_audio_play(-1, 1.0, 0.0);
    mf_audio_play(999, 1.0, 0.0);
    mf_audio_play_tone(math.inf(f32), math.nan(f32), math.inf(f32), math.nan(f32), math.nan(f32), math.inf(f32));

    var buf_l: [512]f32 = undefined;
    var buf_r: [256]f32 = undefined; // Shorter right buffer tests slice length clamping
    renderOffline(&buf_l, &buf_r);
    for (buf_r) |s| try std.testing.expect(math.isFinite(s));

    // Concurrent producer + UI scope reader + audio render thread stress
    var done: u32 = 0;
    const trigger_thread = try std.Thread.spawn(.{}, struct {
        fn run(flag: *u32) void {
            var scope: [128]f32 = undefined;
            var pl: f32 = 0;
            var pr: f32 = 0;
            for (0..400) |k| {
                mf_audio_set_master_gain(0.5 + 0.001 * @as(f32, @floatFromInt(k % 50)));
                play(.clicky, 0.8 + 0.01 * @as(f32, @floatFromInt(k % 20)), 0.0);
                if (k % 8 == 0) playNote(@intCast(48 + (k % 24)), .sine, 0.005, 0.02, 0.5, 0.02, 0.05, 0.15, 0.0, 1800.0);
                _ = readScope(&scope, &pl, &pr);
            }
            @atomicStore(u32, flag, 1, .release);
        }
    }.run, .{&done});

    var l_blk: [256]f32 = undefined;
    var r_blk: [256]f32 = undefined;
    while (@atomicLoad(u32, &done, .acquire) == 0) {
        renderOffline(&l_blk, &r_blk);
        for (l_blk, r_blk) |sl, sr| {
            try std.testing.expect(math.isFinite(sl) and math.isFinite(sr));
        }
    }
    trigger_thread.join();
    mf_audio_reset_voices();
}
