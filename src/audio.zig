const std = @import("std");
const math = std.math;

pub const SAMPLE_RATE: f32 = 48000.0;
pub const MAX_VOICES = 16;
pub const NOISE_LEN = 2048;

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

const Voice = struct {
    active: u32 = 0,
    mode: u8 = 0,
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
    x1: f32 = 0,
    x2: f32 = 0,
    y1: f32 = 0,
    y2: f32 = 0,
    f_start: f32 = 220,
    f_end: f32 = 110,
    body_gain: f32 = 0,
    phase: f32 = 0,
    body_len: i32 = 0,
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

var g_voices: [MAX_VOICES]Voice = @splat(.{});
var g_muted: u32 = 0;
var g_master_gain: f32 = 0.85;
var g_steal_cursor: usize = 0;
var g_rng: u32 = 0x9E3779B9;

fn nextRand() u32 {
    var x = g_rng;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    g_rng = x;
    return x;
}

fn setupBandpass(v: *Voice, freq_in: f32, q_in: f32) void {
    const freq = @min(14000.0, @max(60.0, freq_in));
    const q = @max(0.35, q_in);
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

fn setPan(v: *Voice, pan_in: f32) void {
    const pan = @min(1.0, @max(-1.0, pan_in));
    const ang = (pan + 1.0) * 0.25 * math.pi;
    v.gain_l = @cos(ang);
    v.gain_r = @sin(ang);
}

fn allocVoice() *Voice {
    for (&g_voices) |*v| {
        if (@atomicLoad(u32, &v.active, .monotonic) == 0) return v;
    }
    const idx = g_steal_cursor % MAX_VOICES;
    g_steal_cursor +%= 1;
    @atomicStore(u32, &g_voices[idx].active, 0, .release);
    return &g_voices[idx];
}

pub fn renderOffline(out_l: []f32, out_r: ?[]f32) void {
    @memset(out_l, 0.0);
    if (out_r) |r| @memset(r, 0.0);
    if (@atomicLoad(u32, &g_muted, .monotonic) != 0) return;

    const frames = out_l.len;
    for (&g_voices) |*v| {
        if (@atomicLoad(u32, &v.active, .acquire) == 0) continue;
        for (0..frames) |i| {
            if (v.delay_samples > 0) {
                v.delay_samples -= 1;
                continue;
            }
            if (v.pos >= v.total_samples) {
                @atomicStore(u32, &v.active, 0, .release);
                break;
            }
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
                        v.y1 = y0;
                        s += y0 * v.noise_gain;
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
                else => {
                    const t = pf / @as(f32, @floatFromInt(v.total_samples));
                    const env = @sin(t * math.pi);
                    const idx = (@as(usize, @intCast(p)) + v.noise_offset) & (NOISE_LEN - 1);
                    const x0 = NOISE_TABLE[idx] * env;
                    const y0 = v.b0 * x0 + v.b1 * v.x1 + v.b2 * v.x2 - v.a1 * v.y1 - v.a2 * v.y2;
                    v.x2 = v.x1;
                    v.x1 = x0;
                    v.y2 = v.y1;
                    v.y1 = y0;
                    s += y0 * v.noise_gain;
                },
            }

            s *= g_master_gain;
            out_l[i] += s * v.gain_l;
            if (out_r) |r| r[i] += s * v.gain_r;
            v.pos += 1;
        }
    }

    for (0..frames) |i| {
        out_l[i] = math.tanh(out_l[i]);
        if (out_r) |r| r[i] = math.tanh(r[i]);
    }
}

// =========================================================================
// C-ABI Exports (mf_audio.h DSP core — CoreAudio host lives in mf_audio_mac.c)
// =========================================================================
export fn mf_audio_set_master_gain(g: f32) void {
    g_master_gain = @min(1.0, @max(0.0, g));
}
export fn mf_audio_set_muted(muted: bool) void {
    @atomicStore(u32, &g_muted, if (muted) 1 else 0, .monotonic);
}
export fn mf_audio_is_muted() bool {
    return @atomicLoad(u32, &g_muted, .monotonic) != 0;
}
export fn mf_audio_reset_voices() void {
    for (&g_voices) |*v| @atomicStore(u32, &v.active, 0, .release);
}

export fn mf_audio_play_tone(f_start: f32, f_end: f32, dur: f32, gain: f32, pan: f32, delay: f32) void {
    if (mf_audio_is_muted()) return;
    const v = allocVoice();
    v.mode = 2;
    v.delay_samples = if (delay > 0.0) @intFromFloat(SAMPLE_RATE * delay) else 0;
    v.pos = 0;
    v.total_samples = @intFromFloat(SAMPLE_RATE * @max(0.01, dur));
    v.f_start = @max(30.0, f_start);
    v.f_end = if (f_end > 30.0) f_end else v.f_start;
    v.body_gain = gain;
    v.phase = 0.0;
    setPan(v, pan);
    @atomicStore(u32, &v.active, 1, .release);
}

export fn mf_audio_play(preset: SfxPreset, pitch_in: f32, pan: f32) void {
    if (mf_audio_is_muted()) return;
    const pitch = @min(2.5, @max(0.4, pitch_in));
    if (preset == .success_chime) {
        const notes = [_]f32{ 523.25, 659.25, 783.99 };
        for (notes, 0..) |n, idx| {
            const p: f32 = (@as(f32, @floatFromInt(idx)) - 1.0) * 0.25;
            mf_audio_play_tone(n * pitch, n * pitch, 0.24, 0.14, p, @as(f32, @floatFromInt(idx)) * 0.07);
        }
        return;
    }
    const v = allocVoice();
    v.delay_samples = 0;
    v.pos = 0;
    v.phase = 0.0;
    v.noise_offset = nextRand() & (NOISE_LEN - 1);
    setPan(v, pan);

    switch (preset) {
        .tactile => {
            v.mode = 0;
            v.total_samples = @intFromFloat(SAMPLE_RATE * 0.052);
            v.body_len = @intFromFloat(SAMPLE_RATE * 0.044);
            v.noise_decay = 1.0 / (SAMPLE_RATE * 0.0085);
            setupBandpass(v, 1560.0 * pitch, 1.4);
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
            setupBandpass(v, 3200.0 * pitch, 2.5);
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
            setupBandpass(v, 1020.0 * pitch, 1.0);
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
            setupBandpass(v, 2400.0 * pitch, 2.2);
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
            setupBandpass(v, 950.0 * pitch, 1.2);
            v.noise_gain = 0.16;
        },
        .success_chime => unreachable,
    }
    @atomicStore(u32, &v.active, 1, .release);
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

    for (std.enums.values(SfxPreset)) |preset| {
        mf_audio_reset_voices();
        mf_audio_set_muted(false);
        mf_audio_set_master_gain(0.85);
        mf_audio_play(preset, 1.0, 0.0);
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
    for (0..40) |k| mf_audio_play(.clicky, 0.8 + 0.02 * @as(f32, @floatFromInt(k)), 0.0);
    renderOffline(&buf_l, &buf_r);
    for (buf_l) |s| try std.testing.expect(math.isFinite(s) and @abs(s) <= 1.0);

    // Mute silence
    mf_audio_set_muted(true);
    mf_audio_play(.success_chime, 1.0, 0.0);
    renderOffline(buf_l[0..512], buf_r[0..512]);
    for (buf_l[0..512]) |s| try std.testing.expectEqual(@as(f32, 0.0), s);
}
