const std = @import("std");
const builtin = @import("builtin");
const math = std.math;
pub const codec = @import("audio_codec.zig");

const use_arm64_asm = builtin.cpu.arch == .aarch64 and builtin.os.tag == .macos;

const arm64_asm = struct {
    extern "c" fn mf_asm_audio_mix_add_f32(dst: ?[*]f32, src: ?[*]const f32, count: usize, gain: f32) void;
    extern "c" fn mf_asm_stereo_gain_pan_f32(
        out_l: ?[*]f32,
        out_r: ?[*]f32,
        in_mono: ?[*]const f32,
        n: usize,
        gain_l: f32,
        gain_r: f32,
    ) void;
    extern "c" fn mf_asm_audio_peak_rms_f32(
        l: ?[*]const f32,
        r: ?[*]const f32,
        count: usize,
        out_peak_l: ?*f32,
        out_peak_r: ?*f32,
        out_sumsq_l: ?*f32,
        out_sumsq_r: ?*f32,
    ) void;
};

comptime {
    _ = codec;
}

pub const SAMPLE_RATE: f32 = 48000.0;
pub const MAX_VOICES = 32;
pub const MAX_PLUCKS = 4;
// MIDI 24 (32.703 Hz) @ 48kHz has max delay period 1468 samples; 1536 leaves ample headroom.
pub const PLUCK_MAX_LEN = 1536;
pub const NOISE_LEN = 2048;
pub const SCOPE_LEN = 256;
pub const DELAY_MAX_FRAMES = 24000; // 500ms @ 48kHz

pub const MAX_SAMPLES = 32;
pub const SAMPLE_POOL_FRAMES = 48000 * 16; // 16s stereo @ 48kHz (~5.86 MiB static planar BSS)
pub const STREAM_RING_FRAMES = 32768; // ~682ms stereo @ 48kHz (power of 2)
pub const BUS_COUNT = 4;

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

pub const AudioBus = enum(c_int) {
    master = 0,
    music = 1,
    sfx = 2,
    voice = 3,
};

pub const SampleHandle = extern struct {
    index: u32 = 0,
    gen: u32 = 0,
};

pub const INVALID_SAMPLE = SampleHandle{ .index = 0, .gen = 0 };

// Voice modes:
//   0 = bandpass noise burst + pitch-swept sine body (tactile/clicky/linear/ui_tick)
//   1 = pitch-swept triangle (error_thud)
//   2 = pitch-swept sine tone (toggle_on/off, play_tone, success_chime)
//   3 = arch-enveloped bandpass noise (swoosh)
//   4 = polyphonic ADSR PolyBLEP synth + optional Cytomic SVF lowpass (play_note)
//   5 = 2-operator FM synthesizer (play_fm)
//   6 = 3-oscillator detuned stereo supersaw pad + dual-channel SVF (play_pad)
//   7 = generational SampleBank voice with 4-point Hermite pitch/rate & looping (sample_play)
const SfxPayload = extern struct {
    f_start: f32 = 0,
    f_end: f32 = 0,
    phase: f32 = 0,
    noise_gain: f32 = 0,
    noise_decay: f32 = 0,
    body_len: i32 = 0,
    b0: f32 = 0,
    b2: f32 = 0,
    a1: f32 = 0,
    a2: f32 = 0,
    x1: f32 = 0,
    x2: f32 = 0,
    y1: f32 = 0,
    y2: f32 = 0,
    noise_offset: u16 = 0,
    _pad: u16 = 0,
};

const NotePayload = extern struct {
    dt_ph: f32 = 0,
    phase: f32 = 0,
    atk_samples: i32 = 0,
    dec_samples: i32 = 0,
    gate_samples: i32 = 0,
    rel_samples: i32 = 0,
    sustain_level: f32 = 0,
    env_rel_start: f32 = 0,
    a1: f32 = 0,
    a2: f32 = 0,
    a3: f32 = 0,
    y1: f32 = 0,
    y2: f32 = 0,
    svf_enabled: bool = false,
    _pad: [3]u8 = .{ 0, 0, 0 },
};

const FmPayload = extern struct {
    dt_car: f32 = 0,
    dt_mod: f32 = 0,
    phase: f32 = 0,
    phase2: f32 = 0,
    mod_index: f32 = 0,
    decay_inv: f32 = 0,
    mod_decay_inv: f32 = 0,
};

const PadPayload = extern struct {
    dt_c: f32 = 0,
    dt_lo: f32 = 0,
    dt_hi: f32 = 0,
    phase: f32 = 0,
    phase2: f32 = 0,
    phase3: f32 = 0,
    atk_samples: i32 = 0,
    gate_samples: i32 = 0,
    env_rel_start: f32 = 0,
    a1: f32 = 0,
    a2: f32 = 0,
    a3: f32 = 0,
    y1: f32 = 0,
    y2: f32 = 0,
    y1_r: f32 = 0,
    y2_r: f32 = 0,
};

const SamplePayload = extern struct {
    pos: f64 = 0.0,
    rate_inc: f64 = 0.0,
    pool_offset: u32 = 0,
    frames: u32 = 0,
    gen: u32 = 0,
    index: u16 = 0,
    channels: u8 = 0,
    loop: bool = false,
};

// extern union avoids Debug/ReleaseSafe implicit safety-tag bloat (Voice.mode is the explicit tag).
const VoicePayload = extern union {
    sfx: SfxPayload,
    note: NotePayload,
    fm: FmPayload,
    pad: PadPayload,
    sample: SamplePayload,
};

// Compact 96-byte zero-init Voice across Debug, ReleaseSafe, and ReleaseFast (keeps g_voices in __bss).
const Voice = struct {
    u: VoicePayload = .{ .pad = .{} },
    delay_samples: i32 = 0,
    pos: i32 = 0,
    total_samples: i32 = 0,
    gain_l: f32 = 0.0,
    gain_r: f32 = 0.0,
    body_gain: f32 = 0.0,
    active: u8 = 0,
    mode: u8 = 0,
    wave: u8 = 0, // WaveKind for mode 4; svf_enabled flag (0/1) for mode 6
    bus: u8 = 0,
};

comptime {
    if (@sizeOf(VoicePayload) != 64) @compileError("VoicePayload must be 64 bytes in all build modes");
    if (@sizeOf(Voice) != 96) @compileError("Voice must be 96 bytes in all build modes");
}

const PluckParams = struct {
    freq_hz: f32,
    damping: f32,
    brightness: f32,
    gain_l: f32,
    gain_r: f32,
    noise_offset: u16,
};

// All-zero defaults keep g_plucks (~24 KiB) in zero-fill __bss instead of on-disk __data.
const PluckVoice = struct {
    active: u32 = 0,
    len: u32 = 0,
    idx: u32 = 0,
    pos: u32 = 0,
    max_samples: u32 = 0,
    gain_l: f32 = 0.0,
    gain_r: f32 = 0.0,
    decay_factor: f32 = 0.0,
    bright_w: f32 = 0.0,
    ap_c: f32 = 0.0,
    ap_x1: f32 = 0.0,
    ap_y1: f32 = 0.0,
    energy_env: f32 = 0.0,
    buf: [PLUCK_MAX_LEN]f32 = @splat(0.0),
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

const CMD_CAP = 256;
const AudioCmd = union(enum) {
    reset,
    play: Voice,
    play_pluck: PluckParams,
    release_sample: struct { index: u32, gen: u32 },
};

// =========================================================================
// Voice & Command State
// =========================================================================
var g_voices: [MAX_VOICES]Voice = @splat(.{});
var g_plucks: [MAX_PLUCKS]PluckVoice = @splat(.{});
var g_muted: u32 = 0;
var g_master_gain_bits: u32 = @bitCast(@as(f32, 0.85));
var g_steal_cursor: usize = 0;
var g_pluck_steal_cursor: usize = 0;
var g_rng: u32 = 0x9E3779B9;

var g_cmd_prod_lock: u32 align(64) = 0;
var g_cmd_head: usize align(64) = 0;
var g_cmd_tail: usize align(64) = 0;
var g_cmd_ring: [CMD_CAP]AudioCmd = undefined;

// Reported CoreAudio hardware latency in ms (updated lock-free by mf_audio_mac.c)
var g_hw_latency_ms_bits: u32 align(64) = 0;

// =========================================================================
// 4-Bus Mixing Console State (Lock-Free Atomic Controls + Live Metering)
// =========================================================================
const BusAtomic = struct {
    gain_bits: u32 = @bitCast(@as(f32, 1.0)),
    pan_bits: u32 = 0, // 0.0f
    muted: u32 = 0,
    peak_l_bits: u32 = 0,
    peak_r_bits: u32 = 0,
    rms_l_bits: u32 = 0,
    rms_r_bits: u32 = 0,
};

var g_buses: [BUS_COUNT]BusAtomic align(64) = @splat(.{});

// =========================================================================
// Generational SampleBank (Zero-Leak, Fixed Static Planar Pool, RT Lock-Free)
// =========================================================================
const SampleSlotState = enum(u8) {
    free = 0,
    live = 1,
    pending_release = 2,
};

const SampleSlot = struct {
    state: SampleSlotState = .free,
    gen: u32 = 0,
    pool_offset: u32 = 0,
    frames: u32 = 0,
    channels: u16 = 0,
};

const PoolExtent = struct {
    offset: u32 = 0,
    len: u32 = 0,
};

// Lazily allocated on first control-thread sample load (zero static __bss bloat, 100% RT lock-free!).
var g_sample_pool_l_ptr: ?[*]f32 = null;
var g_sample_pool_r_ptr: ?[*]f32 = null;
var g_sample_lock: u32 align(64) = 0;
var g_sample_slots: [MAX_SAMPLES]SampleSlot = @splat(.{});
var g_sample_live_gen: [MAX_SAMPLES]u32 align(64) = @splat(0);
var g_sample_readers: [MAX_SAMPLES]u32 align(64) = @splat(0);
var g_free_extents: [MAX_SAMPLES + 2]PoolExtent = @splat(.{});
var g_free_extent_count: usize = 0;
var g_pool_initialized: bool = false;

fn ensureSamplePoolStorageLocked() bool {
    if (@atomicLoad(?[*]f32, &g_sample_pool_l_ptr, .monotonic) != null and
        @atomicLoad(?[*]f32, &g_sample_pool_r_ptr, .monotonic) != null)
    {
        return true;
    }
    const l = std.heap.page_allocator.alloc(f32, SAMPLE_POOL_FRAMES) catch return false;
    const r = std.heap.page_allocator.alloc(f32, SAMPLE_POOL_FRAMES) catch {
        std.heap.page_allocator.free(l);
        return false;
    };
    @atomicStore(?[*]f32, &g_sample_pool_l_ptr, l.ptr, .release);
    @atomicStore(?[*]f32, &g_sample_pool_r_ptr, r.ptr, .release);
    return true;
}

// =========================================================================
// Lock-Free Streaming Stereo PCM Ring (32768 stereo frames ~682ms @ 48kHz)
// Dekker RT reader guard eliminates clear-vs-read data races with zero RT locks.
// Lazily allocated on first control-thread streamPush (zero static __bss bloat!).
// =========================================================================
var g_stream_l_ptr: ?[*]f32 = null;
var g_stream_r_ptr: ?[*]f32 = null;
var g_stream_prod_lock: u32 align(64) = 0;
var g_stream_write: usize align(64) = 0;
var g_stream_discard_to: usize = 0;
var g_stream_bus: u32 = @intFromEnum(AudioBus.music);
var g_stream_read: usize align(64) = 0;
var g_stream_rt_reading: u32 = 0;
// RT-only smooth 32-sample anti-click underrun fade state
var g_stream_last_l: f32 = 0.0;
var g_stream_last_r: f32 = 0.0;
var g_stream_fade_rem: u32 = 0;

fn ensureStreamStorageLocked() bool {
    if (@atomicLoad(?[*]f32, &g_stream_l_ptr, .monotonic) != null and
        @atomicLoad(?[*]f32, &g_stream_r_ptr, .monotonic) != null)
    {
        return true;
    }
    const l = std.heap.page_allocator.alloc(f32, STREAM_RING_FRAMES) catch return false;
    const r = std.heap.page_allocator.alloc(f32, STREAM_RING_FRAMES) catch {
        std.heap.page_allocator.free(l);
        return false;
    };
    @atomicStore(?[*]f32, &g_stream_l_ptr, l.ptr, .release);
    @atomicStore(?[*]f32, &g_stream_r_ptr, r.ptr, .release);
    return true;
}

// =========================================================================
// Studio Real-Time Effects Rack State (Zero-Alloc, Denormal-Safe, Cache-Line Grouped)
// =========================================================================

// 1. 3-Band Robert Bristow-Johnson Stereo Biquad EQ (120Hz Low-Shelf, 1kHz Peak, 6kHz High-Shelf)
const BiquadCoeffs = struct {
    b0: f32 = 1.0,
    b1: f32 = 0.0,
    b2: f32 = 0.0,
    a1: f32 = 0.0,
    a2: f32 = 0.0,
};

const BiquadState = struct {
    z1: f32 = 0.0,
    z2: f32 = 0.0,
};

// All UI -> RT FX control atomics grouped into a single 64-byte cache line
const FxControlParams = struct {
    eq_low_db_bits: u32 = 0,
    eq_mid_db_bits: u32 = 0,
    eq_high_db_bits: u32 = 0,
    eq_version: u32 = 0,
    delay_samples: u32 = 12000, // 250ms default
    delay_feedback_bits: u32 = 0, // 0.0 default
    delay_wet_bits: u32 = 0, // 0.0 default (zero cost bypass)
    rev_room_bits: u32 = @bitCast(@as(f32, 0.5)),
    rev_damp_bits: u32 = @bitCast(@as(f32, 0.5)),
    rev_wet_bits: u32 = 0, // 0.0 default (zero cost bypass)
    comp_thresh_bits: u32 = 0, // 0.0 dB
    comp_ratio_bits: u32 = @bitCast(@as(f32, 1.0)), // 1.0 = bypass
    comp_attack_bits: u32 = @bitCast(@as(f32, 5.0)), // 5 ms
    comp_release_bits: u32 = @bitCast(@as(f32, 80.0)), // 80 ms
    comp_makeup_bits: u32 = 0, // 0.0 dB
};
var g_fx_ctrl: FxControlParams align(64) = .{};

// RT-owned EQ state
var g_eq_rt_version: u32 = 0;
var g_eq_active: bool = false;
var g_eq_coeffs: [3]BiquadCoeffs = @splat(.{});
var g_eq_state_l: [3]BiquadState = @splat(.{});
var g_eq_state_r: [3]BiquadState = @splat(.{});

// 2. Bounded zero-allocation stereo ping-pong delay FX state (owned by render thread)
var g_delay_l: [DELAY_MAX_FRAMES]f32 = @splat(0.0);
var g_delay_r: [DELAY_MAX_FRAMES]f32 = @splat(0.0);
var g_delay_pos: usize = 0;
var g_delay_was_active: bool = false;

// 3. Freeverb/Schroeder Algorithmic Stereo Reverb (exact prime lengths packed into flat buffers)
const REVERB_SPREAD = 25;
const COMB_L_LEN = [4]usize{ 1217, 1399, 1559, 1759 };
const COMB_R_LEN = [4]usize{ 1217 + REVERB_SPREAD, 1399 + REVERB_SPREAD, 1559 + REVERB_SPREAD, 1759 + REVERB_SPREAD };
const ALLPASS_L_LEN = [2]usize{ 607, 479 };
const ALLPASS_R_LEN = [2]usize{ 607 + REVERB_SPREAD, 479 + REVERB_SPREAD };

const COMB_L_OFF = [4]usize{ 0, 1217, 1217 + 1399, 1217 + 1399 + 1559 };
const COMB_L_TOTAL: usize = 1217 + 1399 + 1559 + 1759;
const COMB_R_OFF = [4]usize{
    COMB_L_TOTAL,
    COMB_L_TOTAL + 1242,
    COMB_L_TOTAL + 1242 + 1424,
    COMB_L_TOTAL + 1242 + 1424 + 1584,
};
const COMB_TOTAL_LEN: usize = COMB_L_TOTAL + 1242 + 1424 + 1584 + 1784;

const AP_L_OFF = [2]usize{ 0, 607 };
const AP_L_TOTAL: usize = 607 + 479;
const AP_R_OFF = [2]usize{ AP_L_TOTAL, AP_L_TOTAL + 632 };
const AP_TOTAL_LEN: usize = AP_L_TOTAL + 632 + 504;

var g_rev_comb_buf: [COMB_TOTAL_LEN]f32 = @splat(0.0);
var g_rev_comb_idx_l: [4]u16 = @splat(0);
var g_rev_comb_idx_r: [4]u16 = @splat(0);
var g_rev_comb_store_l: [4]f32 = @splat(0.0);
var g_rev_comb_store_r: [4]f32 = @splat(0.0);

var g_rev_ap_buf: [AP_TOTAL_LEN]f32 = @splat(0.0);
var g_rev_ap_idx_l: [2]u16 = @splat(0);
var g_rev_ap_idx_r: [2]u16 = @splat(0);
var g_rev_was_active: bool = false;

// 4. Soft-Knee Dynamics Compressor / Limiter (RT-owned envelope follower)
var g_comp_env: f32 = 0.0;

// Lock-free real-time oscilloscope & stereo VU meter ring (audio -> 120Hz UI thread)
var g_scope_l: [SCOPE_LEN]u32 = @splat(0);
var g_scope_r: [SCOPE_LEN]u32 = @splat(0);
const ScopeMeta = struct {
    write_idx: usize = 0,
    peak_l_bits: u32 = 0,
    peak_r_bits: u32 = 0,
};
var g_scope_meta: ScopeMeta align(64) = .{};

// =========================================================================
// DSP Math Utilities
// =========================================================================
inline fn flushDenormal(x: f32) f32 {
    if (!math.isFinite(x) or @abs(x) < 1.0e-18) return 0.0;
    return x;
}

inline fn clampFinite(x: f32, lo: f32, hi: f32) f32 {
    if (!math.isFinite(x)) return 0.0;
    return @min(hi, @max(lo, x));
}

inline fn stereoBalance(pan_in: f32) struct { l: f32, r: f32 } {
    const p = clampFinite(pan_in, -1.0, 1.0);
    return .{
        .l = @cos(@max(@as(f32, 0.0), p) * (0.5 * math.pi)),
        .r = @cos(@max(@as(f32, 0.0), -p) * (0.5 * math.pi)),
    };
}

/// Fast C1-continuous rational soft-clipper approximating tanh(x) in [-1, 1].
/// Exact slope 1 at x=0, saturates smoothly to +/-1 at |x|=3 with zero derivative.
inline fn fastTanh1(x_in: f32) f32 {
    const x = flushDenormal(x_in);
    const c = @min(@as(f32, 3.0), @max(@as(f32, -3.0), x));
    const c2 = c * c;
    return c * (27.0 + c2) / (27.0 + 9.0 * c2);
}

const Vec2 = @Vector(2, f32);
const Vec4 = @Vector(4, f32);
const Vec4u = @Vector(4, u32);
const Vec4i = @Vector(4, i32);

/// Fast 4-wide SIMD sin(x) for any finite radians (< 2e-6 max error, ~-114 dB SNR).
inline fn fastSinVec4(x_in: Vec4) Vec4 {
    const inv_2pi: Vec4 = @splat(1.0 / (2.0 * math.pi));
    const two_pi: Vec4 = @splat(2.0 * math.pi);
    const pi_v: Vec4 = @splat(math.pi);
    const half_pi: Vec4 = @splat(0.5 * math.pi);
    const neg_half_pi: Vec4 = @splat(-0.5 * math.pi);

    // Range-reduce to [-pi, pi]
    var x = x_in - @round(x_in * inv_2pi) * two_pi;
    // Fold into [-pi/2, pi/2] using sin(pi - x) = sin(x), sin(-pi - x) = sin(x)
    x = @select(f32, x > half_pi, pi_v - x, x);
    x = @select(f32, x < neg_half_pi, -pi_v - x, x);

    const x2 = x * x;
    const c1: Vec4 = @splat(-0.16666667);
    const c2: Vec4 = @splat(0.0083333338);
    const c3: Vec4 = @splat(-0.0001984127);
    const c4: Vec4 = @splat(2.7557319e-6);
    return x * (@as(Vec4, @splat(1.0)) + x2 * (c1 + x2 * (c2 + x2 * (c3 + x2 * c4))));
}

/// Fast 4-wide SIMD log2(x) for positive finite f32 (max error < 0.0005, ~0.003 dB).
inline fn fastLog2Vec4(x: Vec4) Vec4 {
    const bits: Vec4u = @bitCast(x);
    const exp_i: Vec4i = @as(Vec4i, @intCast((bits >> @as(Vec4u, @splat(23))) & @as(Vec4u, @splat(0xFF)))) - @as(Vec4i, @splat(127));
    const m_bits = (bits & @as(Vec4u, @splat(0x007FFFFF))) | @as(Vec4u, @splat(0x3F800000));
    const m: Vec4 = @bitCast(m_bits);
    const f = m - @as(Vec4, @splat(1.0));
    const poly = f * (@as(Vec4, @splat(1.44254494)) + f * (@as(Vec4, @splat(-0.71814526)) + f * (@as(Vec4, @splat(0.45754920)) + f * @as(Vec4, @splat(-0.18194888)))));
    return @as(Vec4, @floatFromInt(exp_i)) + poly;
}

/// Fast 4-wide SIMD exp2(x) clamped to [-120, 120] (max rel error < 0.0002, ~0.002 dB).
inline fn fastExp2Vec4(x_in: Vec4) Vec4 {
    const x = @min(@as(Vec4, @splat(120.0)), @max(@as(Vec4, @splat(-120.0)), x_in));
    const fl = @floor(x);
    const i: Vec4i = @intFromFloat(fl);
    const f = x - fl;
    const p = @as(Vec4, @splat(1.0)) + f * (@as(Vec4, @splat(0.69314718)) + f * (@as(Vec4, @splat(0.24022651)) + f * (@as(Vec4, @splat(0.05550411)) + f * @as(Vec4, @splat(0.00961813)))));
    const scale_bits: Vec4u = @as(Vec4u, @intCast(i + @as(Vec4i, @splat(127)))) << @as(Vec4u, @splat(23));
    const scale: Vec4 = @bitCast(scale_bits);
    return p * scale;
}

/// Fast finite clamp without branchy isFinite for RT DSP inner loops.
inline fn fastClamp4(x: f32) f32 {
    if (x == x) return @min(@as(f32, 4.0), @max(@as(f32, -4.0), x));
    return 0.0;
}

/// Fast IEEE-754 log2(x) for positive finite x (max error < 0.0005, ~0.003 dB).
inline fn fastLog2Pos(x: f32) f32 {
    const bits: u32 = @bitCast(x);
    const exp_i: i32 = @as(i32, @intCast((bits >> 23) & 0xFF)) - 127;
    const m_bits: u32 = (bits & 0x007FFFFF) | 0x3F800000;
    const m: f32 = @bitCast(m_bits);
    const f = m - 1.0;
    // Minimax cubic on [0, 1] for log2(1 + f)
    const poly = f * (1.44254494 + f * (-0.71814526 + f * (0.45754920 + f * -0.18194888)));
    return @as(f32, @floatFromInt(exp_i)) + poly;
}

/// Fast IEEE-754 exp2(x) clamped to [-120, 120] (max rel error < 0.0002, ~0.002 dB).
inline fn fastExp2(x_in: f32) f32 {
    const x = @min(@as(f32, 120.0), @max(@as(f32, -120.0), x_in));
    const fl = @floor(x);
    const i: i32 = @intFromFloat(fl);
    const f = x - fl;
    const p = 1.0 + f * (0.69314718 + f * (0.24022651 + f * (0.05550411 + f * 0.00961813)));
    const scale_bits: u32 = @as(u32, @intCast(i + 127)) << 23;
    const scale: f32 = @bitCast(scale_bits);
    return p * scale;
}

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

fn initPluckVoice(slot: *PluckVoice, p: PluckParams) void {
    const period: f32 = @min(@as(f32, PLUCK_MAX_LEN - 2), @max(@as(f32, 8.0), SAMPLE_RATE / p.freq_hz));
    const n: usize = @intFromFloat(@floor(period));
    const frac: f32 = period - @floor(period);

    slot.active = 1;
    slot.len = @intCast(n);
    slot.idx = 0;
    slot.pos = 0;
    slot.max_samples = @intFromFloat(SAMPLE_RATE * 6.0);
    slot.gain_l = p.gain_l;
    slot.gain_r = p.gain_r;
    slot.decay_factor = @max(@as(f32, 0.965), @min(@as(f32, 0.9992), 0.9990 - p.damping * 0.022));
    slot.bright_w = 0.50 + 0.35 * p.brightness;
    slot.ap_c = (1.0 - frac) / (1.0 + frac);
    slot.ap_x1 = 0.0;
    slot.ap_y1 = 0.0;
    slot.energy_env = 1.0;

    // Brightness-shaped noise excitation + DC removal
    const lp_alpha: f32 = 0.15 + 0.80 * p.brightness;
    var lp_state: f32 = 0.0;
    var dc_sum: f32 = 0.0;
    const base_off: usize = p.noise_offset;
    for (0..n) |i| {
        const raw = NOISE_TABLE[(base_off + i) & (NOISE_LEN - 1)];
        lp_state += lp_alpha * (raw - lp_state);
        slot.buf[i] = lp_state;
        dc_sum += lp_state;
    }
    const dc = dc_sum / @as(f32, @floatFromInt(n));
    for (0..n) |i| {
        slot.buf[i] = flushDenormal(slot.buf[i] - dc);
    }
}

fn clearReverbState() void {
    @memset(&g_rev_comb_buf, 0.0);
    g_rev_comb_idx_l = @splat(0);
    g_rev_comb_idx_r = @splat(0);
    g_rev_comb_store_l = @splat(0.0);
    g_rev_comb_store_r = @splat(0.0);
    @memset(&g_rev_ap_buf, 0.0);
    g_rev_ap_idx_l = @splat(0);
    g_rev_ap_idx_r = @splat(0);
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
                for (&g_plucks) |*pv| pv.active = 0;
                g_steal_cursor = 0;
                g_pluck_steal_cursor = 0;
                @memset(&g_delay_l, 0.0);
                @memset(&g_delay_r, 0.0);
                g_delay_pos = 0;
                g_delay_was_active = false;
                for (0..3) |b| {
                    g_eq_state_l[b] = .{};
                    g_eq_state_r[b] = .{};
                }
                clearReverbState();
                g_rev_was_active = false;
                g_comp_env = 0.0;
                g_stream_last_l = 0.0;
                g_stream_last_r = 0.0;
                g_stream_fade_rem = 0;
                for (0..SCOPE_LEN) |k| {
                    @atomicStore(u32, &g_scope_l[k], 0, .monotonic);
                    @atomicStore(u32, &g_scope_r[k], 0, .monotonic);
                }
                @atomicStore(u32, &g_scope_meta.peak_l_bits, 0, .monotonic);
                @atomicStore(u32, &g_scope_meta.peak_r_bits, 0, .monotonic);
                for (&g_buses) |*bus| {
                    @atomicStore(u32, &bus.peak_l_bits, 0, .monotonic);
                    @atomicStore(u32, &bus.peak_r_bits, 0, .monotonic);
                    @atomicStore(u32, &bus.rms_l_bits, 0, .monotonic);
                    @atomicStore(u32, &bus.rms_r_bits, 0, .monotonic);
                }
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
            .play_pluck => |pp| {
                var target_slot: ?*PluckVoice = null;
                for (&g_plucks) |*pv| {
                    if (pv.active == 0) {
                        target_slot = pv;
                        break;
                    }
                }
                const slot = target_slot orelse blk: {
                    const idx = g_pluck_steal_cursor % MAX_PLUCKS;
                    g_pluck_steal_cursor +%= 1;
                    break :blk &g_plucks[idx];
                };
                initPluckVoice(slot, pp);
            },
            .release_sample => |rel| {
                for (&g_voices) |*v| {
                    if (v.active != 0 and v.mode == 7 and v.u.sample.index == rel.index and v.u.sample.gen == rel.gen) {
                        v.active = 0;
                    }
                }
            },
        }
    }
    @atomicStore(usize, &g_cmd_tail, t, .release);
}

// =========================================================================
// SampleBank Control-Thread Pool Allocator (Zero Heap, Zero Leaks)
// =========================================================================
fn lockSampleBank() void {
    while (@atomicRmw(u32, &g_sample_lock, .Xchg, 1, .acquire) != 0) {
        std.atomic.spinLoopHint();
    }
}

fn unlockSampleBank() void {
    @atomicStore(u32, &g_sample_lock, 0, .release);
}

fn ensurePoolInitLocked() void {
    if (!g_pool_initialized) {
        g_free_extents[0] = .{ .offset = 0, .len = SAMPLE_POOL_FRAMES };
        g_free_extent_count = 1;
        g_pool_initialized = true;
    }
}

fn freeExtentLocked(offset: u32, len: u32) void {
    if (len == 0) return;
    ensurePoolInitLocked();

    // Insert sorted by offset
    var pos: usize = 0;
    while (pos < g_free_extent_count and g_free_extents[pos].offset < offset) : (pos += 1) {}

    if (g_free_extent_count < g_free_extents.len) {
        var j = g_free_extent_count;
        while (j > pos) : (j -= 1) {
            g_free_extents[j] = g_free_extents[j - 1];
        }
        g_free_extents[pos] = .{ .offset = offset, .len = len };
        g_free_extent_count += 1;
    }

    // Coalesce with next extent
    if (pos + 1 < g_free_extent_count) {
        const cur = &g_free_extents[pos];
        const nxt = g_free_extents[pos + 1];
        if (cur.offset + cur.len == nxt.offset) {
            cur.len += nxt.len;
            var k = pos + 1;
            while (k + 1 < g_free_extent_count) : (k += 1) {
                g_free_extents[k] = g_free_extents[k + 1];
            }
            g_free_extent_count -= 1;
        }
    }

    // Coalesce with previous extent
    if (pos > 0) {
        const prev = &g_free_extents[pos - 1];
        const cur = g_free_extents[pos];
        if (prev.offset + prev.len == cur.offset) {
            prev.len += cur.len;
            var k = pos;
            while (k + 1 < g_free_extent_count) : (k += 1) {
                g_free_extents[k] = g_free_extents[k + 1];
            }
            g_free_extent_count -= 1;
        }
    }
}

fn allocExtentLocked(frames: u32) ?u32 {
    if (frames == 0) return null;
    ensurePoolInitLocked();
    for (0..g_free_extent_count) |i| {
        if (g_free_extents[i].len >= frames) {
            const off = g_free_extents[i].offset;
            if (g_free_extents[i].len == frames) {
                var k = i;
                while (k + 1 < g_free_extent_count) : (k += 1) {
                    g_free_extents[k] = g_free_extents[k + 1];
                }
                g_free_extent_count -= 1;
            } else {
                g_free_extents[i].offset += frames;
                g_free_extents[i].len -= frames;
            }
            return off;
        }
    }
    return null;
}

fn reclaimPendingLocked() void {
    for (0..MAX_SAMPLES) |i| {
        if (g_sample_slots[i].state == .pending_release) {
            if (@atomicLoad(u32, &g_sample_readers[i], .seq_cst) == 0) {
                freeExtentLocked(g_sample_slots[i].pool_offset, g_sample_slots[i].frames);
                g_sample_slots[i].pool_offset = 0;
                g_sample_slots[i].frames = 0;
                g_sample_slots[i].channels = 0;
                g_sample_slots[i].state = .free;
            }
        }
    }
}

fn findFreeSlotLocked() ?u32 {
    for (0..MAX_SAMPLES) |i| {
        if (g_sample_slots[i].state == .free) return @intCast(i);
    }
    return null;
}

fn nextGen(old: u32) u32 {
    const n = old +% 1;
    return if (n == 0) 1 else n;
}

pub fn sampleLoadWav(wav_bytes: []const u8) SampleHandle {
    const info = codec.parseWavHeader(wav_bytes) catch return INVALID_SAMPLE;
    const out_frames = codec.resampledFrameCount48k(info.num_frames, info.sample_rate) catch return INVALID_SAMPLE;
    if (out_frames == 0 or out_frames > SAMPLE_POOL_FRAMES) return INVALID_SAMPLE;

    lockSampleBank();
    defer unlockSampleBank();

    reclaimPendingLocked();
    if (!ensureSamplePoolStorageLocked()) return INVALID_SAMPLE;
    const slot_idx = findFreeSlotLocked() orelse return INVALID_SAMPLE;
    const pool_off = allocExtentLocked(out_frames) orelse return INVALID_SAMPLE;

    const dst_l = g_sample_pool_l_ptr.?[pool_off .. pool_off + out_frames];
    const dst_r = g_sample_pool_r_ptr.?[pool_off .. pool_off + out_frames];
    const dec = codec.decodeWavInfoToPlanar48k(wav_bytes, info, dst_l, dst_r) catch {
        freeExtentLocked(pool_off, out_frames);
        return INVALID_SAMPLE;
    };

    const gen = nextGen(g_sample_slots[slot_idx].gen);
    g_sample_slots[slot_idx] = .{
        .state = .live,
        .gen = gen,
        .pool_offset = pool_off,
        .frames = dec.frames,
        .channels = dec.channels,
    };
    @atomicStore(u32, &g_sample_live_gen[slot_idx], gen, .release);
    return .{ .index = slot_idx, .gen = gen };
}

pub fn samplePoolFreeFrames() u32 {
    lockSampleBank();
    defer unlockSampleBank();
    ensurePoolInitLocked();
    reclaimPendingLocked();
    var sum: u32 = 0;
    for (0..g_free_extent_count) |i| {
        sum += g_free_extents[i].len;
    }
    return sum;
}

pub fn sampleLoadPcm(interleaved: []const f32, frames: u32, channels: u32, sample_rate: u32) SampleHandle {
    if (channels != 1 and channels != 2) return INVALID_SAMPLE;
    if (frames == 0) return INVALID_SAMPLE;
    if (@as(u64, frames) * @as(u64, channels) > interleaved.len) return INVALID_SAMPLE;

    const out_frames = codec.resampledFrameCount48k(frames, sample_rate) catch return INVALID_SAMPLE;
    if (out_frames == 0 or out_frames > SAMPLE_POOL_FRAMES) return INVALID_SAMPLE;

    lockSampleBank();
    defer unlockSampleBank();

    reclaimPendingLocked();
    if (!ensureSamplePoolStorageLocked()) return INVALID_SAMPLE;
    const slot_idx = findFreeSlotLocked() orelse return INVALID_SAMPLE;
    const pool_off = allocExtentLocked(out_frames) orelse return INVALID_SAMPLE;

    const dst_l = g_sample_pool_l_ptr.?[pool_off .. pool_off + out_frames];
    const dst_r = g_sample_pool_r_ptr.?[pool_off .. pool_off + out_frames];
    const actual_frames = codec.resampleInterleavedToPlanar48k(
        interleaved,
        frames,
        @intCast(channels),
        sample_rate,
        dst_l,
        dst_r,
    ) catch {
        freeExtentLocked(pool_off, out_frames);
        return INVALID_SAMPLE;
    };

    const gen = nextGen(g_sample_slots[slot_idx].gen);
    g_sample_slots[slot_idx] = .{
        .state = .live,
        .gen = gen,
        .pool_offset = pool_off,
        .frames = actual_frames,
        .channels = @intCast(channels),
    };
    @atomicStore(u32, &g_sample_live_gen[slot_idx], gen, .release);
    return .{ .index = slot_idx, .gen = gen };
}

pub fn sampleIsValid(h: SampleHandle) bool {
    if (h.gen == 0 or h.index >= MAX_SAMPLES) return false;
    return @atomicLoad(u32, &g_sample_live_gen[h.index], .acquire) == h.gen;
}

pub fn sampleRelease(h: SampleHandle) void {
    if (h.gen == 0 or h.index >= MAX_SAMPLES) return;

    lockSampleBank();
    defer unlockSampleBank();

    reclaimPendingLocked();
    var slot = &g_sample_slots[h.index];
    if (slot.state != .live or slot.gen != h.gen) return;

    // Dekker step 1: invalidate handle atomically before checking RT readers
    @atomicStore(u32, &g_sample_live_gen[h.index], 0, .seq_cst);
    // Notify RT thread to stop any voice referencing this handle cleanly
    pushCmd(.{ .release_sample = .{ .index = h.index, .gen = h.gen } });

    // Dekker step 2: if no RT thread is actively reading this slot right now, reclaim immediately
    if (@atomicLoad(u32, &g_sample_readers[h.index], .seq_cst) == 0) {
        freeExtentLocked(slot.pool_offset, slot.frames);
        slot.pool_offset = 0;
        slot.frames = 0;
        slot.channels = 0;
        slot.state = .free;
    } else {
        slot.state = .pending_release;
    }
}

pub fn sampleInfo(h: SampleHandle, out_frames: ?*u32, out_channels: ?*u32) bool {
    if (h.gen == 0 or h.index >= MAX_SAMPLES) return false;
    lockSampleBank();
    defer unlockSampleBank();

    const slot = g_sample_slots[h.index];
    if (slot.state != .live or slot.gen != h.gen) return false;
    if (out_frames) |fp| fp.* = slot.frames;
    if (out_channels) |cp| cp.* = slot.channels;
    return true;
}

pub fn samplePlay(h: SampleHandle, bus: AudioBus, gain: f32, pan: f32, rate: f32, loop: bool) void {
    if (mf_audio_is_muted()) return;
    if (h.gen == 0 or h.index >= MAX_SAMPLES) return;

    var pool_offset: u32 = 0;
    var frames: u32 = 0;
    var channels: u16 = 1;
    {
        lockSampleBank();
        defer unlockSampleBank();
        const slot = g_sample_slots[h.index];
        if (slot.state != .live or slot.gen != h.gen) return;
        pool_offset = slot.pool_offset;
        frames = slot.frames;
        channels = slot.channels;
    }

    const safe_gain = if (math.isFinite(gain)) @min(@as(f32, 4.0), @max(@as(f32, 0.0), gain)) else 0.0;
    const safe_rate = if (math.isFinite(rate) and rate > 0.0) @min(@as(f32, 4.0), @max(@as(f32, 0.25), rate)) else 1.0;

    var v = Voice{
        .u = .{ .sample = .{
            .pos = 0.0,
            .rate_inc = @floatCast(safe_rate),
            .pool_offset = pool_offset,
            .frames = frames,
            .gen = h.gen,
            .index = @intCast(h.index),
            .channels = @intCast(channels),
            .loop = loop,
        } },
        .active = 1,
        .mode = 7,
        .bus = @intCast(@intFromEnum(bus)),
        .body_gain = safe_gain,
    };
    if (channels == 1) {
        setPan(&v, pan);
    } else {
        const bal = stereoBalance(pan);
        v.gain_l = bal.l;
        v.gain_r = bal.r;
    }
    pushCmd(.{ .play = v });
}

// =========================================================================
// 4-Bus Mixing Console API
// =========================================================================
pub fn setBus(bus: AudioBus, gain: f32, pan: f32, mute: bool) void {
    const idx: usize = @intCast(@intFromEnum(bus));
    const safe_gain = if (math.isFinite(gain)) @min(@as(f32, 2.0), @max(@as(f32, 0.0), gain)) else 0.0;
    const safe_pan = if (math.isFinite(pan)) @min(@as(f32, 1.0), @max(@as(f32, -1.0), pan)) else 0.0;
    @atomicStore(u32, &g_buses[idx].gain_bits, @bitCast(safe_gain), .monotonic);
    @atomicStore(u32, &g_buses[idx].pan_bits, @bitCast(safe_pan), .monotonic);
    @atomicStore(u32, &g_buses[idx].muted, if (mute) 1 else 0, .monotonic);
}

pub fn getBusMeter(bus: AudioBus, out_peak_l: ?*f32, out_peak_r: ?*f32, out_rms_l: ?*f32, out_rms_r: ?*f32) void {
    const idx: usize = @intCast(@intFromEnum(bus));
    if (out_peak_l) |p| p.* = @bitCast(@atomicLoad(u32, &g_buses[idx].peak_l_bits, .monotonic));
    if (out_peak_r) |p| p.* = @bitCast(@atomicLoad(u32, &g_buses[idx].peak_r_bits, .monotonic));
    if (out_rms_l) |p| p.* = @bitCast(@atomicLoad(u32, &g_buses[idx].rms_l_bits, .monotonic));
    if (out_rms_r) |p| p.* = @bitCast(@atomicLoad(u32, &g_buses[idx].rms_r_bits, .monotonic));
}

// =========================================================================
// Lock-Free Streaming Stereo PCM Ring API
// =========================================================================
fn lockStreamProducer() void {
    while (@atomicRmw(u32, &g_stream_prod_lock, .Xchg, 1, .acquire) != 0) {
        std.atomic.spinLoopHint();
    }
}

fn unlockStreamProducer() void {
    @atomicStore(u32, &g_stream_prod_lock, 0, .release);
}

pub fn streamPush(interleaved_stereo: []const f32, frames: u32) u32 {
    if (frames == 0) return 0;
    const avail_in_frames: u32 = @intCast(@min(@as(usize, frames), interleaved_stereo.len / 2));
    if (avail_in_frames == 0) return 0;

    lockStreamProducer();
    defer unlockStreamProducer();

    if (!ensureStreamStorageLocked()) return 0;
    const st_l = g_stream_l_ptr.?;
    const st_r = g_stream_r_ptr.?;

    const w = @atomicLoad(usize, &g_stream_write, .monotonic);
    const r = @atomicLoad(usize, &g_stream_read, .acquire);
    const diff: isize = @bitCast(w -% r);
    const used: usize = if (diff <= 0) 0 else @intCast(diff);
    if (used >= STREAM_RING_FRAMES) return 0;

    const free_space = STREAM_RING_FRAMES - used;
    const to_push: usize = @min(@as(usize, avail_in_frames), free_space);
    for (0..to_push) |i| {
        const idx = (w +% i) & (STREAM_RING_FRAMES - 1);
        st_l[idx] = clampFinite(interleaved_stereo[i * 2], -4.0, 4.0);
        st_r[idx] = clampFinite(interleaved_stereo[i * 2 + 1], -4.0, 4.0);
    }
    @atomicStore(usize, &g_stream_write, w +% to_push, .release);
    return @intCast(to_push);
}

pub fn streamQueuedFrames() u32 {
    const r = @atomicLoad(usize, &g_stream_read, .acquire);
    const d = @atomicLoad(usize, &g_stream_discard_to, .acquire);
    const w = @atomicLoad(usize, &g_stream_write, .acquire);
    const dr: isize = @bitCast(w -% r);
    const dd: isize = @bitCast(w -% d);
    const used_r: usize = if (dr <= 0) 0 else @intCast(dr);
    const used_d: usize = if (dd <= 0) 0 else @intCast(dd);
    const eff = @min(used_r, used_d);
    return @intCast(@min(eff, STREAM_RING_FRAMES));
}

pub fn streamClear() void {
    lockStreamProducer();
    defer unlockStreamProducer();

    const w = @atomicLoad(usize, &g_stream_write, .monotonic);
    // Dekker step 1: publish logical discard watermark before checking RT reader
    @atomicStore(usize, &g_stream_discard_to, w, .seq_cst);
    // Dekker step 2: only reclaim read cursor directly if RT thread is not reading
    if (@atomicLoad(u32, &g_stream_rt_reading, .seq_cst) == 0) {
        const r = @atomicLoad(usize, &g_stream_read, .acquire);
        if (r != w) {
            _ = @cmpxchgStrong(usize, &g_stream_read, r, w, .acq_rel, .acquire);
        }
    }
}

pub fn streamSetBus(bus: AudioBus) void {
    const b: u32 = switch (bus) {
        .music, .voice => @intCast(@intFromEnum(bus)),
        else => @intFromEnum(AudioBus.music),
    };
    @atomicStore(u32, &g_stream_bus, b, .monotonic);
}

// =========================================================================
// Studio Effects Parameter Setters (Lock-Free UI -> RT Thread)
// =========================================================================
pub fn setEq(low_db: f32, mid_db: f32, high_db: f32) void {
    const l = clampFinite(low_db, -12.0, 12.0);
    const m = clampFinite(mid_db, -12.0, 12.0);
    const h = clampFinite(high_db, -12.0, 12.0);
    @atomicStore(u32, &g_fx_ctrl.eq_low_db_bits, @bitCast(l), .monotonic);
    @atomicStore(u32, &g_fx_ctrl.eq_mid_db_bits, @bitCast(m), .monotonic);
    @atomicStore(u32, &g_fx_ctrl.eq_high_db_bits, @bitCast(h), .monotonic);
    _ = @atomicRmw(u32, &g_fx_ctrl.eq_version, .Add, 1, .release);
}

pub fn setReverb(room_size: f32, damping: f32, wet: f32) void {
    const r = clampFinite(room_size, 0.0, 1.0);
    const d = clampFinite(damping, 0.0, 1.0);
    const w = clampFinite(wet, 0.0, 1.0);
    @atomicStore(u32, &g_fx_ctrl.rev_room_bits, @bitCast(r), .monotonic);
    @atomicStore(u32, &g_fx_ctrl.rev_damp_bits, @bitCast(d), .monotonic);
    @atomicStore(u32, &g_fx_ctrl.rev_wet_bits, @bitCast(w), .monotonic);
}

pub fn setCompressor(threshold_db: f32, ratio: f32, attack_ms: f32, release_ms: f32, makeup_db: f32) void {
    const th = if (math.isFinite(threshold_db)) @min(@as(f32, 0.0), @max(@as(f32, -60.0), threshold_db)) else 0.0;
    const ra = if (math.isFinite(ratio)) @min(@as(f32, 20.0), @max(@as(f32, 1.0), ratio)) else 1.0;
    const atk = if (math.isFinite(attack_ms) and attack_ms > 0.0) @min(@as(f32, 200.0), @max(@as(f32, 0.1), attack_ms)) else 5.0;
    const rel = if (math.isFinite(release_ms) and release_ms > 0.0) @min(@as(f32, 2000.0), @max(@as(f32, 5.0), release_ms)) else 80.0;
    const mk = if (math.isFinite(makeup_db)) @min(@as(f32, 24.0), @max(@as(f32, -12.0), makeup_db)) else 0.0;
    @atomicStore(u32, &g_fx_ctrl.comp_thresh_bits, @bitCast(th), .monotonic);
    @atomicStore(u32, &g_fx_ctrl.comp_ratio_bits, @bitCast(ra), .monotonic);
    @atomicStore(u32, &g_fx_ctrl.comp_attack_bits, @bitCast(atk), .monotonic);
    @atomicStore(u32, &g_fx_ctrl.comp_release_bits, @bitCast(rel), .monotonic);
    @atomicStore(u32, &g_fx_ctrl.comp_makeup_bits, @bitCast(mk), .monotonic);
}

fn computeLowShelf(freq: f32, db_gain: f32) BiquadCoeffs {
    const a_amp = math.pow(f32, 10.0, db_gain / 40.0);
    const w0 = 2.0 * math.pi * freq / SAMPLE_RATE;
    const cos_w0 = @cos(w0);
    const sin_w0 = @sin(w0);
    const alpha = sin_w0 * 0.70710678; // S = 1.0
    const t = 2.0 * @sqrt(a_amp) * alpha;
    const ap1 = a_amp + 1.0;
    const am1 = a_amp - 1.0;

    const a0 = ap1 + am1 * cos_w0 + t;
    const inv_a0 = 1.0 / a0;
    return .{
        .b0 = a_amp * (ap1 - am1 * cos_w0 + t) * inv_a0,
        .b1 = 2.0 * a_amp * (am1 - ap1 * cos_w0) * inv_a0,
        .b2 = a_amp * (ap1 - am1 * cos_w0 - t) * inv_a0,
        .a1 = -2.0 * (am1 + ap1 * cos_w0) * inv_a0,
        .a2 = (ap1 + am1 * cos_w0 - t) * inv_a0,
    };
}

fn computePeakingEq(freq: f32, q: f32, db_gain: f32) BiquadCoeffs {
    const a_amp = math.pow(f32, 10.0, db_gain / 40.0);
    const w0 = 2.0 * math.pi * freq / SAMPLE_RATE;
    const cos_w0 = @cos(w0);
    const sin_w0 = @sin(w0);
    const alpha = sin_w0 / (2.0 * q);

    const a0 = 1.0 + alpha / a_amp;
    const inv_a0 = 1.0 / a0;
    return .{
        .b0 = (1.0 + alpha * a_amp) * inv_a0,
        .b1 = (-2.0 * cos_w0) * inv_a0,
        .b2 = (1.0 - alpha * a_amp) * inv_a0,
        .a1 = (-2.0 * cos_w0) * inv_a0,
        .a2 = (1.0 - alpha / a_amp) * inv_a0,
    };
}

fn computeHighShelf(freq: f32, db_gain: f32) BiquadCoeffs {
    const a_amp = math.pow(f32, 10.0, db_gain / 40.0);
    const w0 = 2.0 * math.pi * freq / SAMPLE_RATE;
    const cos_w0 = @cos(w0);
    const sin_w0 = @sin(w0);
    const alpha = sin_w0 * 0.70710678; // S = 1.0
    const t = 2.0 * @sqrt(a_amp) * alpha;
    const ap1 = a_amp + 1.0;
    const am1 = a_amp - 1.0;

    const a0 = ap1 - am1 * cos_w0 + t;
    const inv_a0 = 1.0 / a0;
    return .{
        .b0 = a_amp * (ap1 + am1 * cos_w0 + t) * inv_a0,
        .b1 = -2.0 * a_amp * (am1 + ap1 * cos_w0) * inv_a0,
        .b2 = a_amp * (ap1 + am1 * cos_w0 - t) * inv_a0,
        .a1 = 2.0 * (am1 - ap1 * cos_w0) * inv_a0,
        .a2 = (ap1 - am1 * cos_w0 - t) * inv_a0,
    };
}

fn refreshEqIfNeeded() void {
    const ver = @atomicLoad(u32, &g_fx_ctrl.eq_version, .acquire);
    if (ver == g_eq_rt_version) return;
    g_eq_rt_version = ver;

    const low_db: f32 = @bitCast(@atomicLoad(u32, &g_fx_ctrl.eq_low_db_bits, .monotonic));
    const mid_db: f32 = @bitCast(@atomicLoad(u32, &g_fx_ctrl.eq_mid_db_bits, .monotonic));
    const high_db: f32 = @bitCast(@atomicLoad(u32, &g_fx_ctrl.eq_high_db_bits, .monotonic));

    if (@abs(low_db) < 0.01 and @abs(mid_db) < 0.01 and @abs(high_db) < 0.01) {
        if (g_eq_active) {
            for (0..3) |b| {
                g_eq_state_l[b] = .{};
                g_eq_state_r[b] = .{};
            }
        }
        g_eq_active = false;
        return;
    }

    g_eq_coeffs[0] = computeLowShelf(120.0, low_db);
    g_eq_coeffs[1] = computePeakingEq(1000.0, 1.0, mid_db);
    g_eq_coeffs[2] = computeHighShelf(6000.0, high_db);
    g_eq_active = true;
}

inline fn runBiquad(c: BiquadCoeffs, s: *BiquadState, x: f32) f32 {
    const y = c.b0 * x + s.z1;
    s.z1 = flushDenormal(c.b1 * x - c.a1 * y + s.z2);
    s.z2 = flushDenormal(c.b2 * x - c.a2 * y);
    return flushDenormal(y);
}

// =========================================================================
// Filter & Pitch Setup Helpers
// =========================================================================
fn setupBandpass(s: *SfxPayload, freq_in: f32, q_in: f32) void {
    const freq = if (math.isFinite(freq_in)) @min(14000.0, @max(60.0, freq_in)) else 1000.0;
    const q = if (math.isFinite(q_in)) @max(0.35, q_in) else 1.0;
    const w0 = 2.0 * math.pi * freq / SAMPLE_RATE;
    const alpha = @sin(w0) / (2.0 * q);
    const a0 = 1.0 + alpha;
    s.b0 = alpha / a0;
    s.b2 = -alpha / a0;
    s.a1 = (-2.0 * @cos(w0)) / a0;
    s.a2 = (1.0 - alpha) / a0;
    s.x1 = 0;
    s.x2 = 0;
    s.y1 = 0;
    s.y2 = 0;
}

/// Cytomic / Andy Simper 2-pole trapezoidal SVF lowpass (unconditionally stable up to Nyquist).
fn computeSvfCoeffs(cutoff_hz: f32) struct { enabled: bool, a1: f32, a2: f32, a3: f32 } {
    if (!math.isFinite(cutoff_hz) or cutoff_hz <= 0.0) {
        return .{ .enabled = false, .a1 = 0.0, .a2 = 0.0, .a3 = 0.0 };
    }
    const fc = @min(18000.0, @max(30.0, cutoff_hz));
    const g = @tan(math.pi * fc / SAMPLE_RATE);
    const k: f32 = 1.41421356; // Butterworth Q = 0.7071
    const a1 = 1.0 / (1.0 + g * (g + k));
    const a2 = g * a1;
    const a3 = g * a2;
    return .{ .enabled = true, .a1 = a1, .a2 = a2, .a3 = a3 };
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

fn midiFloatToHz(midi_note: f32, lo: f32, hi: f32) f32 {
    const m = if (math.isFinite(midi_note)) @min(hi, @max(lo, midi_note)) else 60.0;
    return 440.0 * @exp2((m - 69.0) / 12.0);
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

    @atomicStore(u32, &g_fx_ctrl.delay_samples, clamped_samples, .monotonic);
    @atomicStore(u32, &g_fx_ctrl.delay_feedback_bits, @bitCast(safe_fb), .monotonic);
    @atomicStore(u32, &g_fx_ctrl.delay_wet_bits, @bitCast(safe_wet), .monotonic);
}

pub fn readScope(out_samples: ?[]f32, out_peak_l: ?*f32, out_peak_r: ?*f32) u32 {
    if (out_peak_l) |pl| pl.* = @bitCast(@atomicLoad(u32, &g_scope_meta.peak_l_bits, .monotonic));
    if (out_peak_r) |pr| pr.* = @bitCast(@atomicLoad(u32, &g_scope_meta.peak_r_bits, .monotonic));
    const dst = out_samples orelse return 0;
    const n = @min(dst.len, SCOPE_LEN);
    if (n == 0) return 0;

    const w = @atomicLoad(usize, &g_scope_meta.write_idx, .acquire);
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
    if (out_peak_l) |pl| pl.* = @bitCast(@atomicLoad(u32, &g_scope_meta.peak_l_bits, .monotonic));
    if (out_peak_r) |pr| pr.* = @bitCast(@atomicLoad(u32, &g_scope_meta.peak_r_bits, .monotonic));
    const dst_l = out_l orelse return 0;
    const dst_r = out_r orelse return 0;
    const n = @min(@min(dst_l.len, dst_r.len), SCOPE_LEN);
    if (n == 0) return 0;

    const w = @atomicLoad(usize, &g_scope_meta.write_idx, .acquire);
    const start = w -% n;
    for (0..n) |i| {
        const idx = (start +% i) & (SCOPE_LEN - 1);
        dst_l[i] = @bitCast(@atomicLoad(u32, &g_scope_l[idx], .monotonic));
        dst_r[i] = @bitCast(@atomicLoad(u32, &g_scope_r[idx], .monotonic));
    }
    return @intCast(n);
}

// =========================================================================
// Voice DSP Synthesis Kernels (RT Thread, Zero-Alloc, Denormal-Safe)
// =========================================================================
inline fn synthVoiceSample(v: *Voice) f32 {
    var s: f32 = 0.0;
    const p = v.pos;
    const pf: f32 = @floatFromInt(p);

    switch (v.mode) {
        0 => {
            const d = &v.u.sfx;
            if (p < NOISE_LEN and d.noise_gain > 0.0001) {
                const env = flushDenormal(@exp(-pf * d.noise_decay));
                const idx = (@as(usize, @intCast(p)) + @as(usize, d.noise_offset)) & (NOISE_LEN - 1);
                const x0 = NOISE_TABLE[idx] * env;
                const y0 = d.b0 * x0 + d.b2 * d.x2 - d.a1 * d.y1 - d.a2 * d.y2;
                d.x2 = d.x1;
                d.x1 = x0;
                d.y2 = d.y1;
                d.y1 = flushDenormal(y0);
                s += d.y1 * d.noise_gain;
            }
            if (p < d.body_len and v.body_gain > 0.0001) {
                const t = pf / @as(f32, @floatFromInt(d.body_len));
                const freq = d.f_start * math.pow(f32, d.f_end / d.f_start, t);
                d.phase += freq / SAMPLE_RATE;
                if (d.phase >= 1.0) d.phase -= @floor(d.phase);
                s += @sin(d.phase * (2.0 * math.pi)) * v.body_gain * flushDenormal(@exp(-t * 5.0));
            }
        },
        1 => {
            const d = &v.u.sfx;
            const t = pf / @as(f32, @floatFromInt(v.total_samples));
            const freq = d.f_start * math.pow(f32, d.f_end / d.f_start, t);
            d.phase += freq / SAMPLE_RATE;
            if (d.phase >= 1.0) d.phase -= @floor(d.phase);
            const tri = 4.0 * @abs(d.phase - 0.5) - 1.0;
            s += tri * v.body_gain * flushDenormal(@exp(-t * 4.5));
        },
        2 => {
            const d = &v.u.sfx;
            const t = pf / @as(f32, @floatFromInt(v.total_samples));
            const freq = if (d.f_start == d.f_end)
                d.f_start
            else
                d.f_start * math.pow(f32, d.f_end / d.f_start, t);
            d.phase += freq / SAMPLE_RATE;
            if (d.phase >= 1.0) d.phase -= @floor(d.phase);
            const atk: f32 = if (t < 0.06) t / 0.06 else 1.0;
            const rel = flushDenormal(@exp(-t * 4.8));
            s += @sin(d.phase * (2.0 * math.pi)) * v.body_gain * atk * rel;
        },
        4 => {
            // Polyphonic ADSR musical synthesizer voice with PolyBLEP + optional 2-pole SVF lowpass
            const d = &v.u.note;
            const dt_ph = d.dt_ph;
            var ph = d.phase;
            const osc: f32 = switch (v.wave) {
                0 => @sin(ph * (2.0 * math.pi)),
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
            d.phase = ph;

            var env: f32 = 0.0;
            if (p < d.gate_samples) {
                if (p < d.atk_samples) {
                    env = @as(f32, @floatFromInt(p + 1)) / @as(f32, @floatFromInt(d.atk_samples));
                } else if (p < d.atk_samples + d.dec_samples) {
                    const dp: f32 = @floatFromInt(p - d.atk_samples);
                    const dt_dec = dp / @as(f32, @floatFromInt(d.dec_samples));
                    env = 1.0 + (d.sustain_level - 1.0) * dt_dec;
                } else {
                    env = d.sustain_level;
                }
                d.env_rel_start = env;
            } else {
                const rp: f32 = @floatFromInt(p - d.gate_samples);
                const rt = @min(1.0, rp / @as(f32, @floatFromInt(d.rel_samples)));
                const inv = 1.0 - rt;
                env = d.env_rel_start * inv * inv;
            }

            var sig = osc * env * v.body_gain;
            if (d.svf_enabled) {
                const v3 = sig - d.y2;
                const v1 = d.a1 * d.y1 + d.a2 * v3;
                const v2 = d.y2 + d.a2 * d.y1 + d.a3 * v3;
                d.y1 = flushDenormal(2.0 * v1 - d.y1);
                d.y2 = flushDenormal(2.0 * v2 - d.y2);
                sig = v2;
            }
            s = sig;
        },
        5 => {
            // 2-Operator FM Synth (Rhodes EP / DX7 bells / punchy FM bass)
            const d = &v.u.fm;
            var cp = d.phase;
            var mp = d.phase2;

            const atk: f32 = if (p < 144) @as(f32, @floatFromInt(p + 1)) / 144.0 else 1.0;
            const car_env = flushDenormal(atk * @exp(-pf * d.decay_inv));
            const mod_env = flushDenormal(@exp(-pf * d.mod_decay_inv));

            // Smooth end-of-voice fade to avoid click
            const rem = v.total_samples - p;
            const tail: f32 = if (rem < 256) @as(f32, @floatFromInt(rem)) / 256.0 else 1.0;

            const mod_sig = @sin(mp * (2.0 * math.pi)) * d.mod_index * mod_env;
            s = @sin(cp * (2.0 * math.pi) + mod_sig) * car_env * tail * v.body_gain;

            cp += d.dt_car;
            if (cp >= 1.0) cp -= @floor(cp);
            mp += d.dt_mod;
            if (mp >= 1.0) mp -= @floor(mp);
            d.phase = cp;
            d.phase2 = mp;
        },
        else => {
            const d = &v.u.sfx;
            const t = pf / @as(f32, @floatFromInt(v.total_samples));
            const env = @sin(t * math.pi);
            const idx = (@as(usize, @intCast(p)) + @as(usize, d.noise_offset)) & (NOISE_LEN - 1);
            const x0 = NOISE_TABLE[idx] * env;
            const y0 = d.b0 * x0 + d.b2 * d.x2 - d.a1 * d.y1 - d.a2 * d.y2;
            d.x2 = d.x1;
            d.x1 = x0;
            d.y2 = d.y1;
            d.y1 = flushDenormal(y0);
            s += d.y1 * d.noise_gain;
        },
    }
    return flushDenormal(s);
}

inline fn synthPadStereoSample(v: *Voice) struct { l: f32, r: f32 } {
    const p = v.pos;
    const d = &v.u.pad;

    const saw_c = (2.0 * d.phase - 1.0) - polyBlep(d.phase, d.dt_c);
    const saw_lo = (2.0 * d.phase2 - 1.0) - polyBlep(d.phase2, d.dt_lo);
    const saw_hi = (2.0 * d.phase3 - 1.0) - polyBlep(d.phase3, d.dt_hi);

    d.phase += d.dt_c;
    if (d.phase >= 1.0) d.phase -= @floor(d.phase);
    d.phase2 += d.dt_lo;
    if (d.phase2 >= 1.0) d.phase2 -= @floor(d.phase2);
    d.phase3 += d.dt_hi;
    if (d.phase3 >= 1.0) d.phase3 -= @floor(d.phase3);

    var env: f32 = 0.0;
    if (p < d.gate_samples) {
        if (p < d.atk_samples) {
            const u = @as(f32, @floatFromInt(p + 1)) / @as(f32, @floatFromInt(d.atk_samples));
            env = u * u * (3.0 - 2.0 * u); // Smoothstep attack
        } else {
            env = 1.0;
        }
        d.env_rel_start = env;
    } else {
        const rel_samples = @max(@as(i32, 1), v.total_samples - d.gate_samples);
        const rp: f32 = @floatFromInt(p - d.gate_samples);
        const rt = @min(@as(f32, 1.0), rp / @as(f32, @floatFromInt(rel_samples)));
        const inv = 1.0 - rt;
        env = d.env_rel_start * inv * inv;
    }

    // Lush stereo spread across the 3 detuned sawtooth oscillators
    const raw_l = (saw_c * 0.40 + saw_lo * 0.45 + saw_hi * 0.15) * env * v.body_gain;
    const raw_r = (saw_c * 0.40 + saw_lo * 0.15 + saw_hi * 0.45) * env * v.body_gain;

    var out_l = raw_l;
    var out_r = raw_r;
    if (v.wave != 0) {
        const v3_l = raw_l - d.y2;
        const v1_l = d.a1 * d.y1 + d.a2 * v3_l;
        const v2_l = d.y2 + d.a2 * d.y1 + d.a3 * v3_l;
        d.y1 = flushDenormal(2.0 * v1_l - d.y1);
        d.y2 = flushDenormal(2.0 * v2_l - d.y2);
        out_l = v2_l;

        const v3_r = raw_r - d.y2_r;
        const v1_r = d.a1 * d.y1_r + d.a2 * v3_r;
        const v2_r = d.y2_r + d.a2 * d.y1_r + d.a3 * v3_r;
        d.y1_r = flushDenormal(2.0 * v1_r - d.y1_r);
        d.y2_r = flushDenormal(2.0 * v2_r - d.y2_r);
        out_r = v2_r;
    }
    return .{ .l = flushDenormal(out_l), .r = flushDenormal(out_r) };
}

fn renderFmVoiceChunk(v: *Voice, dst_l: []f32, dst_r: []f32) void {
    const d = &v.u.fm;
    const n = dst_l.len;
    var k: usize = 0;
    if (v.delay_samples > 0) {
        const skip: usize = @min(n, @as(usize, @intCast(v.delay_samples)));
        v.delay_samples -= @intCast(skip);
        k = skip;
        if (k >= n) return;
    }
    var p = v.pos;
    if (p >= v.total_samples) {
        v.active = 0;
        return;
    }
    const max_steps: usize = @min(n - k, @as(usize, @intCast(v.total_samples - p)));
    const end_k = k + max_steps;

    const two_pi: f32 = 2.0 * math.pi;
    const pf0: f32 = @floatFromInt(p);
    var car_env: f32 = @exp(-pf0 * d.decay_inv);
    var mod_env: f32 = @exp(-pf0 * d.mod_decay_inv);
    const car_mul: f32 = @exp(-d.decay_inv);
    const mod_mul: f32 = @exp(-d.mod_decay_inv);

    var cp = d.phase;
    var mp = d.phase2;
    const dt_car = d.dt_car;
    const dt_mod = d.dt_mod;
    const mod_idx = d.mod_index;
    const gl = v.gain_l * v.body_gain;
    const gr = v.gain_r * v.body_gain;

    const p_end = p + @as(i32, @intCast(max_steps));
    if (p >= 144 and p_end <= v.total_samples - 256) {
        // 4-wide NEON vectorized FM synthesis (4 parallel fastSinVec4 evaluations per iter!)
        const two_pi_v: Vec4 = @splat(two_pi);
        const mod_idx_v: Vec4 = @splat(mod_idx);
        const gl_v: Vec4 = @splat(gl);
        const gr_v: Vec4 = @splat(gr);
        const dt_c4: Vec4 = @splat(dt_car * 4.0);
        const dt_m4: Vec4 = @splat(dt_mod * 4.0);
        const c_m2 = car_mul * car_mul;
        const c_m3 = c_m2 * car_mul;
        const c_m4 = c_m2 * c_m2;
        const m_m2 = mod_mul * mod_mul;
        const m_m3 = m_m2 * mod_mul;
        const m_m4 = m_m2 * m_m2;
        const car_mul4: Vec4 = @splat(c_m4);
        const mod_mul4: Vec4 = @splat(m_m4);

        var cp_v = Vec4{ cp, cp + dt_car, cp + 2.0 * dt_car, cp + 3.0 * dt_car };
        var mp_v = Vec4{ mp, mp + dt_mod, mp + 2.0 * dt_mod, mp + 3.0 * dt_mod };
        var ce_v = Vec4{ car_env, car_env * car_mul, car_env * c_m2, car_env * c_m3 };
        var me_v = Vec4{ mod_env, mod_env * mod_mul, mod_env * m_m2, mod_env * m_m3 };

        while (k + 4 <= end_k) : (k += 4) {
            const mod_sig = fastSinVec4(mp_v * two_pi_v) * mod_idx_v * me_v;
            const sig = fastSinVec4(cp_v * two_pi_v + mod_sig) * ce_v;
            dst_l[k..][0..4].* = @as(Vec4, dst_l[k..][0..4].*) + sig * gl_v;
            dst_r[k..][0..4].* = @as(Vec4, dst_r[k..][0..4].*) + sig * gr_v;

            cp_v += dt_c4;
            mp_v += dt_m4;
            ce_v *= car_mul4;
            me_v *= mod_mul4;
        }
        cp = cp_v[0] - @floor(cp_v[0]);
        mp = mp_v[0] - @floor(mp_v[0]);
        car_env = ce_v[0];
        mod_env = me_v[0];
        while (k < end_k) : (k += 1) {
            const mod_sig = @sin(mp * two_pi) * mod_idx * mod_env;
            const sig = @sin(cp * two_pi + mod_sig) * car_env;
            dst_l[k] += sig * gl;
            dst_r[k] += sig * gr;

            cp += dt_car;
            if (cp >= 1.0) cp -= 1.0;
            mp += dt_mod;
            if (mp >= 1.0) mp -= @floor(mp);
            car_env *= car_mul;
            mod_env *= mod_mul;
        }
        p = p_end;
    } else {
        const inv_144: f32 = 1.0 / 144.0;
        const inv_256: f32 = 1.0 / 256.0;
        while (k < end_k) : (k += 1) {
            const atk: f32 = if (p < 144) @as(f32, @floatFromInt(p + 1)) * inv_144 else 1.0;
            const rem = v.total_samples - p;
            const tail: f32 = if (rem < 256) @as(f32, @floatFromInt(rem)) * inv_256 else 1.0;
            const mod_sig = @sin(mp * two_pi) * mod_idx * mod_env;
            const sig = @sin(cp * two_pi + mod_sig) * (car_env * atk * tail);
            dst_l[k] += sig * gl;
            dst_r[k] += sig * gr;

            cp += dt_car;
            if (cp >= 1.0) cp -= 1.0;
            mp += dt_mod;
            if (mp >= 1.0) mp -= @floor(mp);
            car_env *= car_mul;
            mod_env *= mod_mul;
            p += 1;
        }
    }

    d.phase = cp;
    d.phase2 = mp;
    v.pos = p;
    if (p >= v.total_samples) v.active = 0;
}

fn renderPadVoiceChunk(v: *Voice, dst_l: []f32, dst_r: []f32) void {
    const d = &v.u.pad;
    const n = dst_l.len;
    var k: usize = 0;
    if (v.delay_samples > 0) {
        const skip: usize = @min(n, @as(usize, @intCast(v.delay_samples)));
        v.delay_samples -= @intCast(skip);
        k = skip;
        if (k >= n) return;
    }
    var p = v.pos;
    if (p >= v.total_samples) {
        v.active = 0;
        return;
    }
    const max_steps: usize = @min(n - k, @as(usize, @intCast(v.total_samples - p)));
    const end_k = k + max_steps;

    var ph = d.phase;
    var ph2 = d.phase2;
    var ph3 = d.phase3;
    const dt_c = d.dt_c;
    const dt_lo = d.dt_lo;
    const dt_hi = d.dt_hi;
    const atk_samples = d.atk_samples;
    const gate_samples = d.gate_samples;
    const inv_atk: f32 = 1.0 / @as(f32, @floatFromInt(@max(@as(i32, 1), atk_samples)));
    const inv_rel: f32 = 1.0 / @as(f32, @floatFromInt(@max(@as(i32, 1), v.total_samples - gate_samples)));
    var env_rel_start = d.env_rel_start;
    const bg = v.body_gain;
    const gl = v.gain_l;
    const gr = v.gain_r;
    const use_svf = (v.wave != 0);

    var y1_v: Vec2 = .{ d.y1, d.y1_r };
    var y2_v: Vec2 = .{ d.y2, d.y2_r };
    const a1_v: Vec2 = @splat(d.a1);
    const a2_v: Vec2 = @splat(d.a2);
    const a3_v: Vec2 = @splat(d.a3);
    const two_v: Vec2 = @splat(2.0);

    while (k < end_k) : (k += 1) {
        const saw_c = (2.0 * ph - 1.0) - polyBlep(ph, dt_c);
        const saw_lo = (2.0 * ph2 - 1.0) - polyBlep(ph2, dt_lo);
        const saw_hi = (2.0 * ph3 - 1.0) - polyBlep(ph3, dt_hi);

        ph += dt_c;
        if (ph >= 1.0) ph -= 1.0;
        ph2 += dt_lo;
        if (ph2 >= 1.0) ph2 -= 1.0;
        ph3 += dt_hi;
        if (ph3 >= 1.0) ph3 -= 1.0;

        var env: f32 = 0.0;
        if (p < gate_samples) {
            if (p < atk_samples) {
                const u = @as(f32, @floatFromInt(p + 1)) * inv_atk;
                env = u * u * (3.0 - 2.0 * u);
            } else {
                env = 1.0;
            }
            env_rel_start = env;
        } else {
            const rt = @min(@as(f32, 1.0), @as(f32, @floatFromInt(p - gate_samples)) * inv_rel);
            const inv = 1.0 - rt;
            env = env_rel_start * inv * inv;
        }

        const scale = env * bg;
        const raw: Vec2 = .{
            (saw_c * 0.40 + saw_lo * 0.45 + saw_hi * 0.15) * scale,
            (saw_c * 0.40 + saw_lo * 0.15 + saw_hi * 0.45) * scale,
        };
        var out_v = raw;
        if (use_svf) {
            const v3 = raw - y2_v;
            const v1 = a1_v * y1_v + a2_v * v3;
            const v2 = y2_v + a2_v * y1_v + a3_v * v3;
            y1_v = two_v * v1 - y1_v;
            y2_v = two_v * v2 - y2_v;
            out_v = v2;
        }
        dst_l[k] += out_v[0] * gl;
        dst_r[k] += out_v[1] * gr;
        p += 1;
    }

    d.phase = ph;
    d.phase2 = ph2;
    d.phase3 = ph3;
    d.env_rel_start = env_rel_start;
    if (use_svf) {
        d.y1 = flushDenormal(y1_v[0]);
        d.y2 = flushDenormal(y2_v[0]);
        d.y1_r = flushDenormal(y1_v[1]);
        d.y2_r = flushDenormal(y2_v[1]);
    }
    v.pos = p;
    if (p >= v.total_samples) v.active = 0;
}

fn renderSampleVoiceChunk(v: *Voice, dst_l: []f32, dst_r: []f32) void {
    const sp = &v.u.sample;
    const idx: usize = sp.index;
    if (idx >= MAX_SAMPLES) {
        v.active = 0;
        return;
    }

    // Dekker RT reader guard: guarantees sample pool extent cannot be reclaimed while we read!
    _ = @atomicRmw(u32, &g_sample_readers[idx], .Add, 1, .seq_cst);
    defer _ = @atomicRmw(u32, &g_sample_readers[idx], .Sub, 1, .release);

    if (@atomicLoad(u32, &g_sample_live_gen[idx], .seq_cst) != sp.gen) {
        v.active = 0;
        return;
    }

    const pool_l = @atomicLoad(?[*]f32, &g_sample_pool_l_ptr, .acquire) orelse {
        v.active = 0;
        return;
    };
    const pool_r = @atomicLoad(?[*]f32, &g_sample_pool_r_ptr, .acquire) orelse {
        v.active = 0;
        return;
    };

    const n_frames: usize = sp.frames;
    const off: usize = sp.pool_offset;
    if (n_frames == 0 or off >= SAMPLE_POOL_FRAMES or n_frames > SAMPLE_POOL_FRAMES - off) {
        v.active = 0;
        return;
    }
    const src_l = pool_l[off .. off + n_frames];
    const src_r = pool_r[off .. off + n_frames];
    const n_frames_f: f64 = @floatFromInt(n_frames);
    const gl = v.gain_l * v.body_gain;
    const gr = v.gain_r * v.body_gain;
    const is_stereo = sp.channels >= 2;
    const rate_inc = sp.rate_inc;
    var pos = sp.pos;

    for (0..dst_l.len) |k| {
        if (pos >= n_frames_f) {
            if (sp.loop) {
                pos = @mod(pos, n_frames_f);
            } else {
                v.active = 0;
                break;
            }
        }

        const base_f = @floor(pos);
        const idx0: usize = @min(n_frames - 1, @as(usize, @intFromFloat(base_f)));
        const frac: f32 = @floatCast(pos - base_f);

        var idx_m1: usize = undefined;
        var idx1: usize = undefined;
        var idx2: usize = undefined;
        if (sp.loop) {
            idx_m1 = if (idx0 == 0) n_frames - 1 else idx0 - 1;
            idx1 = if (idx0 + 1 < n_frames) idx0 + 1 else 0;
            idx2 = if (idx1 + 1 < n_frames) idx1 + 1 else 0;
        } else {
            idx_m1 = if (idx0 > 0) idx0 - 1 else 0;
            idx1 = @min(n_frames - 1, idx0 + 1);
            idx2 = @min(n_frames - 1, idx0 + 2);
        }

        const sl = codec.hermite4(src_l[idx_m1], src_l[idx0], src_l[idx1], src_l[idx2], frac);
        if (is_stereo) {
            const sr = codec.hermite4(src_r[idx_m1], src_r[idx0], src_r[idx1], src_r[idx2], frac);
            dst_l[k] += sl * gl;
            dst_r[k] += sr * gr;
        } else {
            dst_l[k] += sl * gl;
            dst_r[k] += sl * gr;
        }

        pos += rate_inc;
    }
    sp.pos = pos;
}

fn renderPluckVoiceChunk(pv: *PluckVoice, dst_l: []f32, dst_r: []f32) void {
    const n: usize = pv.len;
    if (n < 2 or n > PLUCK_MAX_LEN) {
        pv.active = 0;
        return;
    }
    const w0 = pv.bright_w * pv.decay_factor;
    const w1 = (1.0 - pv.bright_w) * pv.decay_factor;
    const ap_c = pv.ap_c;
    const gl = pv.gain_l;
    const gr = pv.gain_r;
    const max_s = pv.max_samples;
    var idx: usize = pv.idx;
    var pos = pv.pos;
    var ap_x1 = pv.ap_x1;
    var ap_y1 = pv.ap_y1;
    var energy = pv.energy_env;
    const buf = &pv.buf;

    for (0..dst_l.len) |k| {
        if (pos >= max_s) {
            pv.active = 0;
            break;
        }
        const idx1: usize = if (idx + 1 < n) idx + 1 else 0;
        const cur = buf[idx];
        const nxt = buf[idx1];

        const avg = cur * w0 + nxt * w1;
        // 1st-order allpass fractional delay tuning filter
        const tuned = fastClamp4(ap_c * (avg - ap_y1) + ap_x1);
        ap_x1 = avg;
        ap_y1 = tuned;
        buf[idx] = tuned;

        idx = idx1;
        pos += 1;

        dst_l[k] += cur * gl;
        dst_r[k] += cur * gr;

        energy = energy * 0.999 + @abs(cur) * 0.001;
        if (pos > 2400 and energy < 1.0e-5) {
            pv.active = 0;
            break;
        }
    }
    pv.idx = @intCast(idx);
    pv.pos = pos;
    pv.ap_x1 = flushDenormal(ap_x1);
    pv.ap_y1 = flushDenormal(ap_y1);
    pv.energy_env = flushDenormal(energy);
}

fn renderStreamChunk(dst_l: []f32, dst_r: []f32) bool {
    const st_l = @atomicLoad(?[*]f32, &g_stream_l_ptr, .acquire) orelse return false;
    const st_r = @atomicLoad(?[*]f32, &g_stream_r_ptr, .acquire) orelse return false;
    const n = dst_l.len;

    // Dekker RT reader guard: prevents streamClear() from freeing slots while we read!
    @atomicStore(u32, &g_stream_rt_reading, 1, .seq_cst);
    defer @atomicStore(u32, &g_stream_rt_reading, 0, .release);

    var r = @atomicLoad(usize, &g_stream_read, .acquire);
    const d = @atomicLoad(usize, &g_stream_discard_to, .seq_cst);
    const w = @atomicLoad(usize, &g_stream_write, .acquire);

    const dr: isize = @bitCast(w -% r);
    const dd: isize = @bitCast(w -% d);
    const used_r: usize = if (dr <= 0) 0 else @intCast(dr);
    const used_d: usize = if (dd <= 0) 0 else @intCast(dd);

    var avail = used_r;
    var was_cleared = false;
    if (used_d < used_r) {
        r = d;
        avail = used_d;
        was_cleared = true;
    }

    const take = @min(n, @min(avail, STREAM_RING_FRAMES));
    var wrote = false;

    // Direct single-pass mix into target bus (zero intermediate stack buffer!)
    if (take > 0) {
        wrote = true;
        for (0..take) |k| {
            const idx = (r +% k) & (STREAM_RING_FRAMES - 1);
            dst_l[k] += st_l[idx];
            dst_r[k] += st_r[idx];
        }
        const last_idx = (r +% (take - 1)) & (STREAM_RING_FRAMES - 1);
        g_stream_last_l = st_l[last_idx];
        g_stream_last_r = st_r[last_idx];
        @atomicStore(usize, &g_stream_read, r +% take, .release);
        g_stream_fade_rem = if (take < n and (@abs(g_stream_last_l) > 1.0e-6 or @abs(g_stream_last_r) > 1.0e-6)) 32 else 0;
    } else {
        if (was_cleared) {
            @atomicStore(usize, &g_stream_read, r, .release);
        }
        if (g_stream_fade_rem == 0 and (@abs(g_stream_last_l) > 1.0e-6 or @abs(g_stream_last_r) > 1.0e-6)) {
            g_stream_fade_rem = 32;
        }
    }

    // Smooth 32-sample anti-click fade on underrun or concurrent streamClear()
    if (take < n and g_stream_fade_rem > 0) {
        wrote = true;
        for (take..n) |k| {
            if (g_stream_fade_rem == 0) {
                g_stream_last_l = 0.0;
                g_stream_last_r = 0.0;
                break;
            }
            const t = @as(f32, @floatFromInt(g_stream_fade_rem)) * (1.0 / 32.0);
            dst_l[k] += g_stream_last_l * t;
            dst_r[k] += g_stream_last_r * t;
            g_stream_fade_rem -= 1;
            if (g_stream_fade_rem == 0) {
                g_stream_last_l = 0.0;
                g_stream_last_r = 0.0;
            }
        }
    }
    return wrote;
}

fn pushScopeTap(out_l: []const f32, out_r: ?[]const f32, frames: usize, peak_l: f32, peak_r: f32) void {
    @atomicStore(u32, &g_scope_meta.peak_l_bits, @bitCast(peak_l), .monotonic);
    @atomicStore(u32, &g_scope_meta.peak_r_bits, @bitCast(peak_r), .monotonic);

    if (frames == 0) return;
    const tail_n = @min(frames, SCOPE_LEN);
    const src_off = frames - tail_n;
    var w = @atomicLoad(usize, &g_scope_meta.write_idx, .monotonic);
    for (0..tail_n) |k| {
        const idx = (w +% k) & (SCOPE_LEN - 1);
        const sl = out_l[src_off + k];
        const sr = if (out_r) |r| r[src_off + k] else sl;
        @atomicStore(u32, &g_scope_l[idx], @bitCast(sl), .monotonic);
        @atomicStore(u32, &g_scope_r[idx], @bitCast(sr), .monotonic);
    }
    w +%= tail_n;
    @atomicStore(usize, &g_scope_meta.write_idx, w, .release);
}

// =========================================================================
// Main Lock-Free Real-Time Audio Render Pipeline (Zero Heap Allocation)
// =========================================================================
pub fn renderOffline(out_l: []f32, out_r: ?[]f32) void {
    const frames = if (out_r) |r| @min(out_l.len, r.len) else out_l.len;
    @memset(out_l[0..frames], 0.0);
    if (out_r) |r| @memset(r[0..frames], 0.0);
    drainCommands();
    if (frames == 0) return;

    if (@atomicLoad(u32, &g_muted, .monotonic) != 0) {
        for (&g_buses) |*b| {
            @atomicStore(u32, &b.peak_l_bits, 0, .monotonic);
            @atomicStore(u32, &b.peak_r_bits, 0, .monotonic);
            @atomicStore(u32, &b.rms_l_bits, 0, .monotonic);
            @atomicStore(u32, &b.rms_r_bits, 0, .monotonic);
        }
        pushScopeTap(out_l, out_r, frames, 0.0, 0.0);
        return;
    }

    refreshEqIfNeeded();

    const master_gain: f32 = @bitCast(@atomicLoad(u32, &g_master_gain_bits, .monotonic));
    const delay_wet: f32 = @bitCast(@atomicLoad(u32, &g_fx_ctrl.delay_wet_bits, .monotonic));
    const delay_fb: f32 = @bitCast(@atomicLoad(u32, &g_fx_ctrl.delay_feedback_bits, .monotonic));
    const delay_samp: usize = @min(DELAY_MAX_FRAMES - 1, @max(1, @as(usize, @atomicLoad(u32, &g_fx_ctrl.delay_samples, .monotonic))));
    if (delay_wet <= 0.0001 and g_delay_was_active) {
        @memset(&g_delay_l, 0.0);
        @memset(&g_delay_r, 0.0);
        g_delay_pos = 0;
        g_delay_was_active = false;
    }

    const rev_wet: f32 = @bitCast(@atomicLoad(u32, &g_fx_ctrl.rev_wet_bits, .monotonic));
    const rev_room: f32 = @bitCast(@atomicLoad(u32, &g_fx_ctrl.rev_room_bits, .monotonic));
    const rev_damp: f32 = @bitCast(@atomicLoad(u32, &g_fx_ctrl.rev_damp_bits, .monotonic));
    const rev_fb: f32 = 0.70 + rev_room * 0.28;
    const rev_damp1: f32 = rev_damp * 0.65;
    const rev_damp2: f32 = 1.0 - rev_damp1;
    if (rev_wet <= 0.0001 and g_rev_was_active) {
        clearReverbState();
        g_rev_was_active = false;
    }

    const comp_thresh: f32 = @bitCast(@atomicLoad(u32, &g_fx_ctrl.comp_thresh_bits, .monotonic));
    const comp_ratio: f32 = @bitCast(@atomicLoad(u32, &g_fx_ctrl.comp_ratio_bits, .monotonic));
    const comp_atk_ms: f32 = @bitCast(@atomicLoad(u32, &g_fx_ctrl.comp_attack_bits, .monotonic));
    const comp_rel_ms: f32 = @bitCast(@atomicLoad(u32, &g_fx_ctrl.comp_release_bits, .monotonic));
    const comp_makeup: f32 = @bitCast(@atomicLoad(u32, &g_fx_ctrl.comp_makeup_bits, .monotonic));
    const comp_enabled = (comp_ratio > 1.001) or (@abs(comp_makeup) >= 0.01);
    if (!comp_enabled) g_comp_env = 0.0;
    const comp_atk_c: f32 = if (comp_enabled) @exp(-1.0 / (comp_atk_ms * 0.001 * SAMPLE_RATE)) else 0.0;
    const comp_rel_c: f32 = if (comp_enabled) @exp(-1.0 / (comp_rel_ms * 0.001 * SAMPLE_RATE)) else 0.0;
    const comp_slope: f32 = (1.0 / comp_ratio) - 1.0;
    const comp_makeup_lin: f32 = if (comp_enabled) math.pow(f32, 10.0, comp_makeup / 20.0) else 1.0;
    const comp_knee_w: f32 = 6.0;
    const comp_half_w: f32 = 3.0;
    const comp_thresh_lin_below: f32 = if (comp_enabled) math.pow(f32, 10.0, (comp_thresh - comp_half_w) / 20.0) else 0.0;

    // Load 4-bus gain/pan/mute controls once per render callback
    var bus_gl: [BUS_COUNT]f32 = undefined;
    var bus_gr: [BUS_COUNT]f32 = undefined;
    var bus_muted: [BUS_COUNT]bool = undefined;
    for (0..BUS_COUNT) |b| {
        const bm = @atomicLoad(u32, &g_buses[b].muted, .monotonic) != 0;
        bus_muted[b] = bm;
        if (bm) {
            bus_gl[b] = 0.0;
            bus_gr[b] = 0.0;
        } else {
            const bg: f32 = @bitCast(@atomicLoad(u32, &g_buses[b].gain_bits, .monotonic));
            const bp: f32 = @bitCast(@atomicLoad(u32, &g_buses[b].pan_bits, .monotonic));
            const bal = stereoBalance(bp);
            bus_gl[b] = bg * bal.l;
            bus_gr[b] = bg * bal.r;
        }
    }

    const stream_bus_raw = @atomicLoad(u32, &g_stream_bus, .monotonic);
    const stream_bus: usize = if (stream_bus_raw == @intFromEnum(AudioBus.voice))
        @intFromEnum(AudioBus.voice)
    else
        @intFromEnum(AudioBus.music);

    // Per-bus metering accumulators across the full render call
    var b_peak_l: [BUS_COUNT]f32 = @splat(0.0);
    var b_peak_r: [BUS_COUNT]f32 = @splat(0.0);
    var b_sum2_l: [BUS_COUNT]f32 = @splat(0.0);
    var b_sum2_r: [BUS_COUNT]f32 = @splat(0.0);

    const CHUNK = 128;
    var bus_l: [BUS_COUNT][CHUNK]f32 = undefined;
    var bus_r: [BUS_COUNT][CHUNK]f32 = undefined;
    var mono_blk: [CHUNK]f32 = undefined;

    const m_gl = if (bus_muted[0]) @as(f32, 0.0) else bus_gl[0] * master_gain;
    const m_gr = if (bus_muted[0]) @as(f32, 0.0) else bus_gr[0] * master_gain;

    var offset: usize = 0;
    while (offset < frames) {
        const blk_n = @min(CHUNK, frames - offset);
        var bus_active_mask: u8 = 0;

        // 1. Render polyphonic voices into their target bus (lazily clearing touched buses!)
        for (&g_voices) |*v| {
            if (v.active == 0) continue;
            const b_idx: usize = @min(BUS_COUNT - 1, @as(usize, v.bus));
            const b_bit: u8 = @as(u8, 1) << @intCast(b_idx);
            if ((bus_active_mask & b_bit) == 0) {
                @memset(bus_l[b_idx][0..blk_n], 0.0);
                @memset(bus_r[b_idx][0..blk_n], 0.0);
                bus_active_mask |= b_bit;
            }

            if (v.mode == 7) {
                renderSampleVoiceChunk(v, bus_l[b_idx][0..blk_n], bus_r[b_idx][0..blk_n]);
                continue;
            }
            if (v.mode == 6) {
                renderPadVoiceChunk(v, bus_l[b_idx][0..blk_n], bus_r[b_idx][0..blk_n]);
                continue;
            }
            if (v.mode == 5) {
                renderFmVoiceChunk(v, bus_l[b_idx][0..blk_n], bus_r[b_idx][0..blk_n]);
                continue;
            }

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
            if (active_count == 0) continue;

            // SIMD stereo gain & bus accumulation (ARM64 NEON ASM 16-wide fused pan FMA on macOS aarch64)
            if (comptime use_arm64_asm) {
                arm64_asm.mf_asm_stereo_gain_pan_f32(&bus_l[b_idx], &bus_r[b_idx], &mono_blk, active_count, v.gain_l, v.gain_r);
            } else {
                const gl_v: Vec4 = @splat(v.gain_l);
                const gr_v: Vec4 = @splat(v.gain_r);
                var k: usize = 0;
                while (k + 4 <= active_count) : (k += 4) {
                    const m: Vec4 = mono_blk[k..][0..4].*;
                    const lc: Vec4 = bus_l[b_idx][k..][0..4].*;
                    const rc: Vec4 = bus_r[b_idx][k..][0..4].*;
                    bus_l[b_idx][k..][0..4].* = lc + m * gl_v;
                    bus_r[b_idx][k..][0..4].* = rc + m * gr_v;
                }
                while (k < active_count) : (k += 1) {
                    const m = mono_blk[k];
                    bus_l[b_idx][k] += m * v.gain_l;
                    bus_r[b_idx][k] += m * v.gain_r;
                }
            }
        }

        // 2. Render Karplus-Strong physical plucked string pool into MUSIC bus
        for (&g_plucks) |*pv| {
            if (pv.active == 0) continue;
            const mb_idx: usize = @intFromEnum(AudioBus.music);
            const mb_bit: u8 = @as(u8, 1) << @intCast(mb_idx);
            if ((bus_active_mask & mb_bit) == 0) {
                @memset(bus_l[mb_idx][0..blk_n], 0.0);
                @memset(bus_r[mb_idx][0..blk_n], 0.0);
                bus_active_mask |= mb_bit;
            }
            renderPluckVoiceChunk(pv, bus_l[mb_idx][0..blk_n], bus_r[mb_idx][0..blk_n]);
        }

        // 3. Render Lock-Free Streaming PCM Ring into MUSIC or VOICE bus
        if (@atomicLoad(?[*]f32, &g_stream_l_ptr, .acquire) != null) {
            const sb_bit: u8 = @as(u8, 1) << @intCast(stream_bus);
            if ((bus_active_mask & sb_bit) == 0) {
                @memset(bus_l[stream_bus][0..blk_n], 0.0);
                @memset(bus_r[stream_bus][0..blk_n], 0.0);
                if (renderStreamChunk(bus_l[stream_bus][0..blk_n], bus_r[stream_bus][0..blk_n])) {
                    bus_active_mask |= sb_bit;
                }
            } else {
                _ = renderStreamChunk(bus_l[stream_bus][0..blk_n], bus_r[stream_bus][0..blk_n]);
            }
        }

        // Ensure MASTER bus is initialized before mixing sub-buses
        if ((bus_active_mask & 1) == 0) {
            @memset(bus_l[0][0..blk_n], 0.0);
            @memset(bus_r[0][0..blk_n], 0.0);
        }

        // 4. Mix active sub-buses (MUSIC, SFX, VOICE) into MASTER + SIMD peak & RMS metering
        for (1..BUS_COUNT) |b| {
            if (bus_muted[b]) continue;
            if ((bus_active_mask & (@as(u8, 1) << @intCast(b))) == 0) continue;
            const gl = bus_gl[b];
            const gr = bus_gr[b];
            if (comptime use_arm64_asm) {
                var blk_pk_l: f32 = 0.0;
                var blk_pk_r: f32 = 0.0;
                var blk_s2_l: f32 = 0.0;
                var blk_s2_r: f32 = 0.0;
                arm64_asm.mf_asm_audio_peak_rms_f32(
                    &bus_l[b],
                    &bus_r[b],
                    blk_n,
                    &blk_pk_l,
                    &blk_pk_r,
                    &blk_s2_l,
                    &blk_s2_r,
                );
                b_peak_l[b] = @max(b_peak_l[b], blk_pk_l * @abs(gl));
                b_peak_r[b] = @max(b_peak_r[b], blk_pk_r * @abs(gr));
                b_sum2_l[b] += blk_s2_l * (gl * gl);
                b_sum2_r[b] += blk_s2_r * (gr * gr);
                arm64_asm.mf_asm_audio_mix_add_f32(&bus_l[0], &bus_l[b], blk_n, gl);
                arm64_asm.mf_asm_audio_mix_add_f32(&bus_r[0], &bus_r[b], blk_n, gr);
            } else {
                const gl_v: Vec4 = @splat(gl);
                const gr_v: Vec4 = @splat(gr);
                var pk_l_v: Vec4 = @splat(b_peak_l[b]);
                var pk_r_v: Vec4 = @splat(b_peak_r[b]);
                var s2_l_v: Vec4 = @splat(0.0);
                var s2_r_v: Vec4 = @splat(0.0);
                var k: usize = 0;
                while (k + 4 <= blk_n) : (k += 4) {
                    const sl: Vec4 = bus_l[b][k..][0..4].* * gl_v;
                    const sr: Vec4 = bus_r[b][k..][0..4].* * gr_v;
                    pk_l_v = @max(pk_l_v, @abs(sl));
                    pk_r_v = @max(pk_r_v, @abs(sr));
                    s2_l_v += sl * sl;
                    s2_r_v += sr * sr;
                    bus_l[0][k..][0..4].* = bus_l[0][k..][0..4].* + sl;
                    bus_r[0][k..][0..4].* = bus_r[0][k..][0..4].* + sr;
                }
                var pk_l = @reduce(.Max, pk_l_v);
                var pk_r = @reduce(.Max, pk_r_v);
                var s2_l = b_sum2_l[b] + @reduce(.Add, s2_l_v);
                var s2_r = b_sum2_r[b] + @reduce(.Add, s2_r_v);
                while (k < blk_n) : (k += 1) {
                    const sl = bus_l[b][k] * gl;
                    const sr = bus_r[b][k] * gr;
                    pk_l = @max(pk_l, @abs(sl));
                    pk_r = @max(pk_r, @abs(sr));
                    s2_l += sl * sl;
                    s2_r += sr * sr;
                    bus_l[0][k] += sl;
                    bus_r[0][k] += sr;
                }
                b_peak_l[b] = pk_l;
                b_peak_r[b] = pk_r;
                b_sum2_l[b] = s2_l;
                b_sum2_r[b] = s2_r;
            }
        }

        // Apply MASTER bus gain/pan/mute * global master_gain (4-wide SIMD)
        {
            const mgl_v: Vec4 = @splat(m_gl);
            const mgr_v: Vec4 = @splat(m_gr);
            var k: usize = 0;
            while (k + 4 <= blk_n) : (k += 4) {
                bus_l[0][k..][0..4].* = bus_l[0][k..][0..4].* * mgl_v;
                bus_r[0][k..][0..4].* = bus_r[0][k..][0..4].* * mgr_v;
            }
            while (k < blk_n) : (k += 1) {
                bus_l[0][k] *= m_gl;
                bus_r[0][k] *= m_gr;
            }
        }

        // 5. Studio FX Stage A: 3-Band RBJ Stereo EQ (Vec2 L+R band-by-band in registers)
        if (g_eq_active) {
            inline for (0..3) |band| {
                const c = g_eq_coeffs[band];
                const b0_v: Vec2 = @splat(c.b0);
                const b1_v: Vec2 = @splat(c.b1);
                const b2_v: Vec2 = @splat(c.b2);
                const a1_v: Vec2 = @splat(c.a1);
                const a2_v: Vec2 = @splat(c.a2);
                var z1_v: Vec2 = .{ g_eq_state_l[band].z1, g_eq_state_r[band].z1 };
                var z2_v: Vec2 = .{ g_eq_state_l[band].z2, g_eq_state_r[band].z2 };
                for (0..blk_n) |k| {
                    const x_v: Vec2 = .{ bus_l[0][k], bus_r[0][k] };
                    const y_v = b0_v * x_v + z1_v;
                    z1_v = b1_v * x_v - a1_v * y_v + z2_v;
                    z2_v = b2_v * x_v - a2_v * y_v;
                    bus_l[0][k] = y_v[0];
                    bus_r[0][k] = y_v[1];
                }
                g_eq_state_l[band].z1 = flushDenormal(z1_v[0]);
                g_eq_state_r[band].z1 = flushDenormal(z1_v[1]);
                g_eq_state_l[band].z2 = flushDenormal(z2_v[0]);
                g_eq_state_r[band].z2 = flushDenormal(z2_v[1]);
            }
        }

        // 6. Studio FX Stage B: Stereo Ping-Pong Delay (zero cost when wet <= 0.0001)
        if (delay_wet > 0.0001) {
            g_delay_was_active = true;
            const dry = 1.0 - delay_wet;
            var pos = g_delay_pos;
            var read_idx = if (pos >= delay_samp) pos - delay_samp else pos + DELAY_MAX_FRAMES - delay_samp;
            if (out_r != null) {
                for (0..blk_n) |k| {
                    const tap_l = g_delay_l[read_idx];
                    const tap_r = g_delay_r[read_idx];
                    const in_l = bus_l[0][k];
                    const in_r = bus_r[0][k];

                    g_delay_l[pos] = fastClamp4(in_r + tap_r * delay_fb);
                    g_delay_r[pos] = fastClamp4(in_l + tap_l * delay_fb);

                    bus_l[0][k] = in_l * dry + tap_l * delay_wet;
                    bus_r[0][k] = in_r * dry + tap_r * delay_wet;

                    pos += 1;
                    if (pos >= DELAY_MAX_FRAMES) pos = 0;
                    read_idx += 1;
                    if (read_idx >= DELAY_MAX_FRAMES) read_idx = 0;
                }
            } else {
                for (0..blk_n) |k| {
                    const tap_l = g_delay_l[read_idx];
                    const tap_r = g_delay_r[read_idx];
                    const in_m = 0.5 * (bus_l[0][k] + bus_r[0][k]);

                    g_delay_l[pos] = fastClamp4(in_m + tap_r * delay_fb);
                    g_delay_r[pos] = fastClamp4(in_m + tap_l * delay_fb);

                    const out_m = in_m * dry + 0.5 * (tap_l + tap_r) * delay_wet;
                    bus_l[0][k] = out_m;
                    bus_r[0][k] = out_m;

                    pos += 1;
                    if (pos >= DELAY_MAX_FRAMES) pos = 0;
                    read_idx += 1;
                    if (read_idx >= DELAY_MAX_FRAMES) read_idx = 0;
                }
            }
            g_delay_pos = pos;
        }

        // 7. Studio FX Stage C: Freeverb/Schroeder Stereo Reverb (4-wide SIMD parallel combs!)
        if (rev_wet > 0.0001) {
            g_rev_was_active = true;
            const dry = 1.0 - rev_wet;
            const damp1_v: Vec4 = @splat(rev_damp1);
            const damp2_v: Vec4 = @splat(rev_damp2);
            const fb_v: Vec4 = @splat(rev_fb);
            const lo4: Vec4 = @splat(-4.0);
            const hi4: Vec4 = @splat(4.0);

            var store_l: Vec4 = g_rev_comb_store_l;
            var store_r: Vec4 = g_rev_comb_store_r;
            var il = [4]usize{ g_rev_comb_idx_l[0], g_rev_comb_idx_l[1], g_rev_comb_idx_l[2], g_rev_comb_idx_l[3] };
            var ir = [4]usize{ g_rev_comb_idx_r[0], g_rev_comb_idx_r[1], g_rev_comb_idx_r[2], g_rev_comb_idx_r[3] };
            var ial = [2]usize{ g_rev_ap_idx_l[0], g_rev_ap_idx_l[1] };
            var iar = [2]usize{ g_rev_ap_idx_r[0], g_rev_ap_idx_r[1] };

            for (0..blk_n) |k| {
                const in_l = bus_l[0][k];
                const in_r = bus_r[0][k];
                const tank_l_v: Vec4 = @splat((in_l * 0.85 + in_r * 0.15) * 0.25);
                const tank_r_v: Vec4 = @splat((in_r * 0.85 + in_l * 0.15) * 0.25);

                const ol_v: Vec4 = .{
                    g_rev_comb_buf[COMB_L_OFF[0] + il[0]],
                    g_rev_comb_buf[COMB_L_OFF[1] + il[1]],
                    g_rev_comb_buf[COMB_L_OFF[2] + il[2]],
                    g_rev_comb_buf[COMB_L_OFF[3] + il[3]],
                };
                store_l = ol_v * damp2_v + store_l * damp1_v;
                const wr_l = @min(hi4, @max(lo4, tank_l_v + store_l * fb_v));
                inline for (0..4) |c| {
                    g_rev_comb_buf[COMB_L_OFF[c] + il[c]] = wr_l[c];
                    il[c] += 1;
                    if (il[c] >= COMB_L_LEN[c]) il[c] = 0;
                }
                var acc_l: f32 = @reduce(.Add, ol_v);

                const or_v: Vec4 = .{
                    g_rev_comb_buf[COMB_R_OFF[0] + ir[0]],
                    g_rev_comb_buf[COMB_R_OFF[1] + ir[1]],
                    g_rev_comb_buf[COMB_R_OFF[2] + ir[2]],
                    g_rev_comb_buf[COMB_R_OFF[3] + ir[3]],
                };
                store_r = or_v * damp2_v + store_r * damp1_v;
                const wr_r = @min(hi4, @max(lo4, tank_r_v + store_r * fb_v));
                inline for (0..4) |c| {
                    g_rev_comb_buf[COMB_R_OFF[c] + ir[c]] = wr_r[c];
                    ir[c] += 1;
                    if (ir[c] >= COMB_R_LEN[c]) ir[c] = 0;
                }
                var acc_r: f32 = @reduce(.Add, or_v);

                // 2 series Schroeder allpass diffusers per channel
                inline for (0..2) |a| {
                    const bufl = g_rev_ap_buf[AP_L_OFF[a] + ial[a]];
                    g_rev_ap_buf[AP_L_OFF[a] + ial[a]] = fastClamp4(acc_l + bufl * 0.5);
                    acc_l = bufl - acc_l;
                    ial[a] += 1;
                    if (ial[a] >= ALLPASS_L_LEN[a]) ial[a] = 0;

                    const bufr = g_rev_ap_buf[AP_R_OFF[a] + iar[a]];
                    g_rev_ap_buf[AP_R_OFF[a] + iar[a]] = fastClamp4(acc_r + bufr * 0.5);
                    acc_r = bufr - acc_r;
                    iar[a] += 1;
                    if (iar[a] >= ALLPASS_R_LEN[a]) iar[a] = 0;
                }

                bus_l[0][k] = in_l * dry + acc_l * rev_wet;
                bus_r[0][k] = in_r * dry + acc_r * rev_wet;
            }
            inline for (0..4) |c| {
                g_rev_comb_store_l[c] = flushDenormal(store_l[c]);
                g_rev_comb_store_r[c] = flushDenormal(store_r[c]);
                g_rev_comb_idx_l[c] = @intCast(il[c]);
                g_rev_comb_idx_r[c] = @intCast(ir[c]);
            }
            inline for (0..2) |a| {
                g_rev_ap_idx_l[a] = @intCast(ial[a]);
                g_rev_ap_idx_r[a] = @intCast(iar[a]);
            }
        }

        // 8. Studio FX Stage D: Soft-Knee Dynamics Compressor / Limiter (4-wide SIMD gain reduction!)
        if (comp_enabled) {
            const log2_to_db: f32 = 20.0 / math.log2(10.0);
            const db_to_log2: f32 = math.log2(10.0) / 20.0;
            const inv_2knee: f32 = 1.0 / (2.0 * comp_knee_w);
            var env_buf: [CHUNK]f32 = undefined;
            var env = g_comp_env;
            for (0..blk_n) |ci| {
                const det = @max(@abs(bus_l[0][ci]), @abs(bus_r[0][ci]));
                const coeff = if (det > env) comp_atk_c else comp_rel_c;
                env = det + coeff * (env - det);
                env_buf[ci] = env;
            }
            g_comp_env = flushDenormal(env);

            const thresh_lin_v: Vec4 = @splat(@max(comp_thresh_lin_below, 1.0e-6));
            const makeup_lin_v: Vec4 = @splat(comp_makeup_lin);
            const log2_db_v: Vec4 = @splat(log2_to_db);
            const db_log2_v: Vec4 = @splat(db_to_log2);
            const thresh_v: Vec4 = @splat(comp_thresh);
            const half_w_v: Vec4 = @splat(comp_half_w);
            const knee_w_v: Vec4 = @splat(comp_knee_w);
            const slope_v: Vec4 = @splat(comp_slope);
            const inv_2k_v: Vec4 = @splat(inv_2knee);
            const makeup_v: Vec4 = @splat(comp_makeup);
            const zero_v: Vec4 = @splat(0.0);
            const two_v: Vec4 = @splat(2.0);
            const lim_hi: Vec4 = @splat(2.5);
            const lim_lo: Vec4 = @splat(-2.5);

            var ci: usize = 0;
            while (ci + 4 <= blk_n) : (ci += 4) {
                const ev: Vec4 = env_buf[ci..][0..4].*;
                var g_v: Vec4 = makeup_lin_v;
                if (@reduce(.Or, ev > thresh_lin_v)) {
                    const ev_safe = @max(ev, thresh_lin_v);
                    const env_db = log2_db_v * fastLog2Vec4(ev_safe);
                    const over = env_db - thresh_v;
                    const t = over + half_w_v;
                    const knee_gr = slope_v * (t * t) * inv_2k_v;
                    const over_gr = @select(f32, over > zero_v, slope_v * over, zero_v);
                    const gr_db = @select(f32, two_v * @abs(over) <= knee_w_v, knee_gr, over_gr);
                    const comp_g = fastExp2Vec4((gr_db + makeup_v) * db_log2_v);
                    g_v = @select(f32, ev > thresh_lin_v, comp_g, makeup_lin_v);
                }
                const cl = @as(Vec4, bus_l[0][ci..][0..4].*) * g_v;
                const cr = @as(Vec4, bus_r[0][ci..][0..4].*) * g_v;
                bus_l[0][ci..][0..4].* = @select(f32, cl == cl, @min(lim_hi, @max(lim_lo, cl)), zero_v);
                bus_r[0][ci..][0..4].* = @select(f32, cr == cr, @min(lim_hi, @max(lim_lo, cr)), zero_v);
            }
            while (ci < blk_n) : (ci += 1) {
                const e = env_buf[ci];
                var gain_lin: f32 = comp_makeup_lin;
                if (e > comp_thresh_lin_below and e > 1.0e-6) {
                    const env_db = log2_to_db * fastLog2Pos(e);
                    const over = env_db - comp_thresh;
                    var gr_db: f32 = 0.0;
                    if (2.0 * @abs(over) <= comp_knee_w) {
                        const t = over + comp_half_w;
                        gr_db = comp_slope * (t * t) * inv_2knee;
                    } else if (over > 0.0) {
                        gr_db = comp_slope * over;
                    }
                    gain_lin = fastExp2((gr_db + comp_makeup) * db_to_log2);
                }
                const cl = bus_l[0][ci] * gain_lin;
                const cr = bus_r[0][ci] * gain_lin;
                bus_l[0][ci] = if (cl == cl) @min(@as(f32, 2.5), @max(@as(f32, -2.5), cl)) else 0.0;
                bus_r[0][ci] = if (cr == cr) @min(@as(f32, 2.5), @max(@as(f32, -2.5), cr)) else 0.0;
            }
        }

        // 9. Single-pass SIMD output soft-clipping, denormal flush, and Master peak/RMS metering
        var k: usize = 0;
        if (out_r) |r| {
            var pk_l_v: Vec4 = @splat(b_peak_l[0]);
            var pk_r_v: Vec4 = @splat(b_peak_r[0]);
            var s2_l_v: Vec4 = @splat(0.0);
            var s2_r_v: Vec4 = @splat(0.0);
            while (k + 4 <= blk_n) : (k += 4) {
                const cl = fastTanh4(bus_l[0][k..][0..4].*);
                const cr = fastTanh4(bus_r[0][k..][0..4].*);
                out_l[offset + k ..][0..4].* = cl;
                r[offset + k ..][0..4].* = cr;
                pk_l_v = @max(pk_l_v, @abs(cl));
                pk_r_v = @max(pk_r_v, @abs(cr));
                s2_l_v += cl * cl;
                s2_r_v += cr * cr;
            }
            b_peak_l[0] = @reduce(.Max, pk_l_v);
            b_peak_r[0] = @reduce(.Max, pk_r_v);
            b_sum2_l[0] += @reduce(.Add, s2_l_v);
            b_sum2_r[0] += @reduce(.Add, s2_r_v);
            while (k < blk_n) : (k += 1) {
                const cl = fastTanh1(bus_l[0][k]);
                const cr = fastTanh1(bus_r[0][k]);
                out_l[offset + k] = cl;
                r[offset + k] = cr;
                b_peak_l[0] = @max(b_peak_l[0], @abs(cl));
                b_peak_r[0] = @max(b_peak_r[0], @abs(cr));
                b_sum2_l[0] += cl * cl;
                b_sum2_r[0] += cr * cr;
            }
        } else {
            const half_v: Vec4 = @splat(0.5);
            var pk_l_v: Vec4 = @splat(b_peak_l[0]);
            var s2_l_v: Vec4 = @splat(0.0);
            while (k + 4 <= blk_n) : (k += 4) {
                const ml: Vec4 = bus_l[0][k..][0..4].*;
                const mr: Vec4 = bus_r[0][k..][0..4].*;
                const cm = fastTanh4((ml + mr) * half_v);
                out_l[offset + k ..][0..4].* = cm;
                pk_l_v = @max(pk_l_v, @abs(cm));
                s2_l_v += cm * cm;
            }
            b_peak_l[0] = @reduce(.Max, pk_l_v);
            b_sum2_l[0] += @reduce(.Add, s2_l_v);
            while (k < blk_n) : (k += 1) {
                const cm = fastTanh1(0.5 * (bus_l[0][k] + bus_r[0][k]));
                out_l[offset + k] = cm;
                b_peak_l[0] = @max(b_peak_l[0], @abs(cm));
                b_sum2_l[0] += cm * cm;
            }
            b_peak_r[0] = b_peak_l[0];
            b_sum2_r[0] = b_sum2_l[0];
        }

        offset += blk_n;
    }

    // Store per-bus peak & RMS atomically
    const inv_frames = 1.0 / @as(f32, @floatFromInt(frames));
    for (0..BUS_COUNT) |b| {
        const rms_l = @sqrt(flushDenormal(b_sum2_l[b] * inv_frames));
        const rms_r = @sqrt(flushDenormal(b_sum2_r[b] * inv_frames));
        @atomicStore(u32, &g_buses[b].peak_l_bits, @bitCast(b_peak_l[b]), .monotonic);
        @atomicStore(u32, &g_buses[b].peak_r_bits, @bitCast(b_peak_r[b]), .monotonic);
        @atomicStore(u32, &g_buses[b].rms_l_bits, @bitCast(rms_l), .monotonic);
        @atomicStore(u32, &g_buses[b].rms_r_bits, @bitCast(rms_r), .monotonic);
    }

    pushScopeTap(out_l, out_r, frames, b_peak_l[0], b_peak_r[0]);
}

// =========================================================================
// Expressive Musical Instruments API (Karplus-Strong, 2-Op FM, Supersaw Pad)
// =========================================================================
pub fn playPluck(midi_note: f32, damping: f32, brightness: f32, pan: f32, gain: f32) void {
    if (mf_audio_is_muted()) return;
    const freq = midiFloatToHz(midi_note, 24.0, 108.0);
    const safe_damp = clampFinite(damping, 0.0, 1.0);
    const safe_bright = clampFinite(brightness, 0.0, 1.0);
    const safe_gain = if (math.isFinite(gain)) @min(@as(f32, 4.0), @max(@as(f32, 0.0), gain)) else 0.0;
    const safe_pan = clampFinite(pan, -1.0, 1.0);
    const ang = (safe_pan + 1.0) * 0.25 * math.pi;

    pushCmd(.{ .play_pluck = .{
        .freq_hz = freq,
        .damping = safe_damp,
        .brightness = safe_bright,
        .gain_l = @cos(ang) * safe_gain,
        .gain_r = @sin(ang) * safe_gain,
        .noise_offset = @intCast(nextRand() & (NOISE_LEN - 1)),
    } });
}

pub fn playFm(midi_note: f32, mod_ratio: f32, mod_index: f32, decay_s: f32, pan: f32, gain: f32) void {
    if (mf_audio_is_muted()) return;
    const freq = midiFloatToHz(midi_note, 12.0, 120.0);
    const safe_ratio = if (math.isFinite(mod_ratio) and mod_ratio > 0.0) @min(@as(f32, 16.0), @max(@as(f32, 0.25), mod_ratio)) else 1.0;
    const safe_index = if (math.isFinite(mod_index)) @min(@as(f32, 12.0), @max(@as(f32, 0.0), mod_index)) else 1.5;
    const safe_decay = if (math.isFinite(decay_s) and decay_s > 0.0) @min(@as(f32, 10.0), @max(@as(f32, 0.02), decay_s)) else 0.5;
    const safe_gain = if (math.isFinite(gain)) @min(@as(f32, 4.0), @max(@as(f32, 0.0), gain)) else 0.0;

    const dur_s = @min(@as(f32, 12.0), safe_decay * 5.0);
    var v = Voice{
        .u = .{ .fm = .{
            .dt_car = freq / SAMPLE_RATE,
            .dt_mod = (freq * safe_ratio) / SAMPLE_RATE,
            .phase = 0.0,
            .phase2 = 0.0,
            .mod_index = safe_index,
            .decay_inv = 1.0 / (SAMPLE_RATE * safe_decay),
            .mod_decay_inv = 1.0 / (SAMPLE_RATE * safe_decay * 0.6),
        } },
        .active = 1,
        .mode = 5,
        .bus = @intFromEnum(AudioBus.music),
        .pos = 0,
        .total_samples = @max(256, @as(i32, @intFromFloat(SAMPLE_RATE * dur_s))),
        .body_gain = safe_gain,
    };
    setPan(&v, pan);
    pushCmd(.{ .play = v });
}

pub fn playPad(midi_note: f32, detune_cents: f32, cutoff_hz: f32, attack_s: f32, release_s: f32, pan: f32, gain: f32) void {
    if (mf_audio_is_muted()) return;
    const freq = midiFloatToHz(midi_note, 12.0, 108.0);
    const safe_detune = if (math.isFinite(detune_cents)) @min(@as(f32, 100.0), @max(@as(f32, 0.0), detune_cents)) else 12.0;
    const safe_cutoff = if (math.isFinite(cutoff_hz) and cutoff_hz > 0.0) @min(@as(f32, 18000.0), @max(@as(f32, 80.0), cutoff_hz)) else 2200.0;
    const safe_atk = if (math.isFinite(attack_s) and attack_s > 0.0) @min(@as(f32, 8.0), @max(@as(f32, 0.005), attack_s)) else 0.15;
    const safe_rel = if (math.isFinite(release_s) and release_s > 0.0) @min(@as(f32, 10.0), @max(@as(f32, 0.01), release_s)) else 0.6;
    const safe_gain = if (math.isFinite(gain)) @min(@as(f32, 4.0), @max(@as(f32, 0.0), gain)) else 0.0;

    const hold_s = @max(@as(f32, 0.25), safe_atk * 1.25);
    const atk_samples: i32 = @max(1, @as(i32, @intFromFloat(SAMPLE_RATE * safe_atk)));
    const gate_samples: i32 = @max(atk_samples, @as(i32, @intFromFloat(SAMPLE_RATE * hold_s)));
    const rel_samples: i32 = @max(1, @as(i32, @intFromFloat(SAMPLE_RATE * safe_rel)));

    const det_mul = @exp2(safe_detune / 1200.0);
    const r1 = nextRand();
    const r2 = nextRand();
    const svf = computeSvfCoeffs(safe_cutoff);
    var v = Voice{
        .u = .{ .pad = .{
            .dt_c = freq / SAMPLE_RATE,
            .dt_lo = (freq / det_mul) / SAMPLE_RATE,
            .dt_hi = (freq * det_mul) / SAMPLE_RATE,
            .phase = 0.0,
            .phase2 = @as(f32, @floatFromInt(r1 & 0xFFFF)) / 65536.0,
            .phase3 = @as(f32, @floatFromInt(r2 & 0xFFFF)) / 65536.0,
            .atk_samples = atk_samples,
            .gate_samples = gate_samples,
            .env_rel_start = 1.0,
            .a1 = svf.a1,
            .a2 = svf.a2,
            .a3 = svf.a3,
        } },
        .active = 1,
        .mode = 6,
        .wave = if (svf.enabled) 1 else 0,
        .bus = @intFromEnum(AudioBus.music),
        .pos = 0,
        .total_samples = gate_samples + rel_samples,
        .body_gain = safe_gain,
    };
    const bal = stereoBalance(pan);
    v.gain_l = bal.l;
    v.gain_r = bal.r;
    pushCmd(.{ .play = v });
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

export fn mf_audio_get_latency_ms() f32 {
    return @bitCast(@atomicLoad(u32, &g_hw_latency_ms_bits, .monotonic));
}

export fn mf_audio_set_hw_latency_ms(ms: f32) void {
    const safe = if (math.isFinite(ms) and ms >= 0.0) @min(@as(f32, 1000.0), ms) else 0.0;
    @atomicStore(u32, &g_hw_latency_ms_bits, @bitCast(safe), .monotonic);
}

export fn mf_audio_set_delay(delay_ms: f32, feedback: f32, wet: f32) void {
    setDelay(delay_ms, feedback, wet);
}

export fn mf_audio_set_eq(low_db: f32, mid_db: f32, high_db: f32) void {
    setEq(low_db, mid_db, high_db);
}

export fn mf_audio_set_reverb(room_size: f32, damping: f32, wet: f32) void {
    setReverb(room_size, damping, wet);
}

export fn mf_audio_set_compressor(threshold_db: f32, ratio: f32, attack_ms: f32, release_ms: f32, makeup_db: f32) void {
    setCompressor(threshold_db, ratio, attack_ms, release_ms, makeup_db);
}

export fn mf_audio_bus_set(bus_raw: c_int, gain: f32, pan: f32, mute: bool) void {
    if (bus_raw < 0 or bus_raw >= BUS_COUNT) return;
    setBus(@enumFromInt(bus_raw), gain, pan, mute);
}

export fn mf_audio_bus_meter(bus_raw: c_int, out_peak_l: ?*f32, out_peak_r: ?*f32, out_rms_l: ?*f32, out_rms_r: ?*f32) void {
    if (bus_raw < 0 or bus_raw >= BUS_COUNT) {
        if (out_peak_l) |p| p.* = 0.0;
        if (out_peak_r) |p| p.* = 0.0;
        if (out_rms_l) |p| p.* = 0.0;
        if (out_rms_r) |p| p.* = 0.0;
        return;
    }
    getBusMeter(@enumFromInt(bus_raw), out_peak_l, out_peak_r, out_rms_l, out_rms_r);
}

export fn mf_audio_sample_load_wav(wav_bytes: ?[*]const u8, wav_len: usize) SampleHandle {
    const ptr = wav_bytes orelse return INVALID_SAMPLE;
    if (wav_len == 0) return INVALID_SAMPLE;
    return sampleLoadWav(ptr[0..wav_len]);
}

export fn mf_audio_sample_load_pcm(interleaved: ?[*]const f32, frames: u32, channels: u32, sample_rate: u32) SampleHandle {
    const ptr = interleaved orelse return INVALID_SAMPLE;
    if (frames == 0 or (channels != 1 and channels != 2)) return INVALID_SAMPLE;
    const total = @as(usize, frames) * @as(usize, channels);
    return sampleLoadPcm(ptr[0..total], frames, channels, sample_rate);
}

export fn mf_audio_sample_release(h: SampleHandle) void {
    sampleRelease(h);
}

export fn mf_audio_sample_is_valid(h: SampleHandle) bool {
    return sampleIsValid(h);
}

export fn mf_audio_sample_play(h: SampleHandle, bus_raw: c_int, gain: f32, pan: f32, rate: f32, loop: bool) void {
    const bus: AudioBus = if (bus_raw >= 0 and bus_raw < BUS_COUNT) @enumFromInt(bus_raw) else .sfx;
    samplePlay(h, bus, gain, pan, rate, loop);
}

export fn mf_audio_sample_info(h: SampleHandle, out_frames: ?*u32, out_channels: ?*u32) bool {
    return sampleInfo(h, out_frames, out_channels);
}

export fn mf_audio_sample_pool_free_frames() u32 {
    return samplePoolFreeFrames();
}

export fn mf_audio_generate_demo_wav(out_buf: ?[*]u8, cap: usize, out_len: ?*usize) bool {
    if (out_len) |lp| lp.* = codec.DEMO_WAV_BYTES;
    const dst = out_buf orelse return false;
    if (cap < codec.DEMO_WAV_BYTES) return false;
    const written = codec.generateDemoWav(dst[0..cap]) catch return false;
    if (out_len) |lp| lp.* = written;
    return true;
}

export fn mf_audio_play_pluck(midi_note: f32, damping: f32, brightness: f32, pan: f32, gain: f32) void {
    playPluck(midi_note, damping, brightness, pan, gain);
}

export fn mf_audio_play_fm(midi_note: f32, mod_ratio: f32, mod_index: f32, decay_s: f32, pan: f32, gain: f32) void {
    playFm(midi_note, mod_ratio, mod_index, decay_s, pan, gain);
}

export fn mf_audio_play_pad(midi_note: f32, detune_cents: f32, cutoff_hz: f32, attack_s: f32, release_s: f32, pan: f32, gain: f32) void {
    playPad(midi_note, detune_cents, cutoff_hz, attack_s, release_s, pan, gain);
}

export fn mf_audio_stream_push(interleaved_stereo: ?[*]const f32, frames: u32) u32 {
    const ptr = interleaved_stereo orelse return 0;
    if (frames == 0) return 0;
    return streamPush(ptr[0 .. @as(usize, frames) * 2], frames);
}

export fn mf_audio_stream_queued_frames() u32 {
    return streamQueuedFrames();
}

export fn mf_audio_stream_clear() void {
    streamClear();
}

export fn mf_audio_stream_set_bus(bus_raw: c_int) void {
    const bus: AudioBus = if (bus_raw == @intFromEnum(AudioBus.voice)) .voice else .music;
    streamSetBus(bus);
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
    const svf = computeSvfCoeffs(cutoff_hz);

    var v = Voice{
        .u = .{ .note = .{
            .dt_ph = freq / SAMPLE_RATE,
            .phase = 0.0,
            .atk_samples = atk_s,
            .dec_samples = dec_s,
            .gate_samples = gate_s,
            .rel_samples = rel_s,
            .sustain_level = safe_sus,
            .env_rel_start = safe_sus,
            .a1 = svf.a1,
            .a2 = svf.a2,
            .a3 = svf.a3,
            .svf_enabled = svf.enabled,
        } },
        .active = 1,
        .mode = 4,
        .wave = @intCast(@intFromEnum(wave)),
        .bus = @intFromEnum(AudioBus.music),
        .delay_samples = 0,
        .pos = 0,
        .total_samples = gate_s + rel_s,
        .body_gain = safe_gain,
    };
    setPan(&v, pan);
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
    const safe_fe = if (math.isFinite(f_end) and f_end > 0.0) @min(20000.0, @max(30.0, f_end)) else safe_fs;
    const safe_gain = if (math.isFinite(gain)) @min(4.0, @max(0.0, gain)) else 0.0;

    var v = Voice{
        .u = .{ .sfx = .{
            .f_start = safe_fs,
            .f_end = safe_fe,
            .phase = 0.0,
        } },
        .active = 1,
        .mode = 2,
        .bus = @intFromEnum(AudioBus.sfx),
        .delay_samples = @intFromFloat(SAMPLE_RATE * safe_delay),
        .pos = 0,
        .total_samples = @intFromFloat(SAMPLE_RATE * safe_dur),
        .body_gain = safe_gain,
    };
    setPan(&v, pan);
    pushCmd(.{ .play = v });
}

pub fn play(preset: SfxPreset, pitch_in: f32, pan: f32) void {
    if (mf_audio_is_muted()) return;
    const pitch = if (math.isFinite(pitch_in)) @min(2.5, @max(0.4, pitch_in)) else 1.0;
    if (preset == .success_chime) {
        const base_pan = clampFinite(pan, -1.0, 1.0);
        const notes = [_]f32{ 523.25, 659.25, 783.99 };
        for (notes, 0..) |n, idx| {
            const p: f32 = clampFinite(base_pan + (@as(f32, @floatFromInt(idx)) - 1.0) * 0.25, -1.0, 1.0);
            mf_audio_play_tone(n * pitch, n * pitch, 0.24, 0.14, p, @as(f32, @floatFromInt(idx)) * 0.07);
        }
        return;
    }
    var v = Voice{
        .u = .{ .sfx = .{
            .noise_offset = @intCast(nextRand() & (NOISE_LEN - 1)),
        } },
        .active = 1,
        .bus = @intFromEnum(AudioBus.sfx),
        .delay_samples = 0,
        .pos = 0,
    };
    setPan(&v, pan);
    const s = &v.u.sfx;

    switch (preset) {
        .tactile => {
            v.mode = 0;
            v.total_samples = @intFromFloat(SAMPLE_RATE * 0.052);
            s.body_len = @intFromFloat(SAMPLE_RATE * 0.044);
            s.noise_decay = 1.0 / (SAMPLE_RATE * 0.0085);
            setupBandpass(s, 1560.0 * pitch, 1.4);
            s.noise_gain = 0.24;
            s.f_start = 210.0 * pitch;
            s.f_end = s.f_start * 0.48;
            v.body_gain = 0.12;
        },
        .clicky => {
            v.mode = 0;
            v.total_samples = @intFromFloat(SAMPLE_RATE * 0.046);
            s.body_len = @intFromFloat(SAMPLE_RATE * 0.036);
            s.noise_decay = 1.0 / (SAMPLE_RATE * 0.0065);
            setupBandpass(s, 3200.0 * pitch, 2.5);
            s.noise_gain = 0.28;
            s.f_start = 275.0 * pitch;
            s.f_end = s.f_start * 0.48;
            v.body_gain = 0.11;
        },
        .linear => {
            v.mode = 0;
            v.total_samples = @intFromFloat(SAMPLE_RATE * 0.048);
            s.body_len = @intFromFloat(SAMPLE_RATE * 0.040);
            s.noise_decay = 1.0 / (SAMPLE_RATE * 0.009);
            setupBandpass(s, 1020.0 * pitch, 1.0);
            s.noise_gain = 0.15;
            s.f_start = 170.0 * pitch;
            s.f_end = s.f_start * 0.48;
            v.body_gain = 0.10;
        },
        .ui_tick => {
            v.mode = 0;
            v.total_samples = @intFromFloat(SAMPLE_RATE * 0.022);
            s.body_len = @intFromFloat(SAMPLE_RATE * 0.018);
            s.noise_decay = 1.0 / (SAMPLE_RATE * 0.004);
            setupBandpass(s, 2400.0 * pitch, 2.2);
            s.noise_gain = 0.12;
            s.f_start = 620.0 * pitch;
            s.f_end = 420.0 * pitch;
            v.body_gain = 0.08;
        },
        .toggle_on => {
            v.mode = 2;
            v.total_samples = @intFromFloat(SAMPLE_RATE * 0.065);
            s.f_start = 420.0 * pitch;
            s.f_end = 680.0 * pitch;
            v.body_gain = 0.12;
        },
        .toggle_off => {
            v.mode = 2;
            v.total_samples = @intFromFloat(SAMPLE_RATE * 0.065);
            s.f_start = 580.0 * pitch;
            s.f_end = 360.0 * pitch;
            v.body_gain = 0.11;
        },
        .error_thud => {
            v.mode = 1;
            v.total_samples = @intFromFloat(SAMPLE_RATE * 0.095);
            s.f_start = 148.0 * pitch;
            s.f_end = 68.0 * pitch;
            v.body_gain = 0.16;
        },
        .swoosh => {
            v.mode = 3;
            v.total_samples = @intFromFloat(SAMPLE_RATE * 0.14);
            setupBandpass(s, 950.0 * pitch, 1.2);
            s.noise_gain = 0.16;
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
// Zig Native Tests (including audio_codec.zig tests via refAllDecls)
// =========================================================================
test {
    std.testing.refAllDecls(codec);
}

fn resetTestDefaults() void {
    setBus(.master, 1.0, 0.0, false);
    setBus(.music, 1.0, 0.0, false);
    setBus(.sfx, 1.0, 0.0, false);
    setBus(.voice, 1.0, 0.0, false);
    setDelay(0.0, 0.0, 0.0);
    setEq(0.0, 0.0, 0.0);
    setReverb(0.0, 0.5, 0.0);
    setCompressor(0.0, 1.0, 5.0, 80.0, 0.0);
    streamClear();
    streamSetBus(.music);
    mf_audio_set_muted(false);
    mf_audio_set_master_gain(0.85);
    mf_audio_reset_voices();
}

test "All DSP presets, stereo pan, voice stealing and mute" {
    var buf_l: [2048]f32 = undefined;
    var buf_r: [2048]f32 = undefined;
    resetTestDefaults();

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

    // 40-voice saturation stress test (> 32 MAX_VOICES)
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
    try std.testing.expectEqual(midiToHz(0), midiToHz(-50));
    try std.testing.expectEqual(midiToHz(127), midiToHz(999));

    resetTestDefaults();

    var buf_l: [2048]f32 = undefined;
    var buf_r: [2048]f32 = undefined;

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

    var raw_l: [2048]f32 = undefined;
    var raw_r: [2048]f32 = undefined;
    var lp_l: [2048]f32 = undefined;
    var lp_r: [2048]f32 = undefined;

    mf_audio_reset_voices();
    playNote(84, .saw, 0.002, 0.01, 1.0, 0.01, 0.05, 0.3, 0.0, 0.0);
    renderOffline(&raw_l, &raw_r);

    mf_audio_reset_voices();
    playNote(84, .saw, 0.002, 0.01, 1.0, 0.01, 0.05, 0.3, 0.0, 250.0);
    renderOffline(&lp_l, &lp_r);

    var e_raw: f32 = 0.0;
    var e_lp: f32 = 0.0;
    for (raw_l, lp_l) |a, b| {
        e_raw += a * a;
        e_lp += b * b;
    }
    try std.testing.expect(e_raw > e_lp * 4.0);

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
    resetTestDefaults();
    mf_audio_set_master_gain(1.0);
    setDelay(25.0, 5.0, 0.6);

    mf_audio_play_tone(660.0, 660.0, 0.01, 0.5, -1.0, 0.0);

    var b1_l: [1200]f32 = undefined;
    var b1_r: [1200]f32 = undefined;
    renderOffline(&b1_l, &b1_r);

    var b2_l: [1200]f32 = undefined;
    var b2_r: [1200]f32 = undefined;
    renderOffline(&b2_l, &b2_r);

    var b3_l: [1200]f32 = undefined;
    var b3_r: [1200]f32 = undefined;
    renderOffline(&b3_l, &b3_r);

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

    var tail_l: [2048]f32 = undefined;
    var tail_r: [2048]f32 = undefined;
    for (0..40) |_| {
        renderOffline(&tail_l, &tail_r);
        for (tail_l, tail_r) |sl, sr| {
            try std.testing.expect(math.isFinite(sl) and math.isFinite(sr));
            try std.testing.expect(@abs(sl) <= 1.0 and @abs(sr) <= 1.0);
        }
    }

    setDelay(math.nan(f32), math.inf(f32), math.nan(f32));
    renderOffline(&tail_l, &tail_r);
    for (tail_l, tail_r) |sl, sr| try std.testing.expect(math.isFinite(sl) and math.isFinite(sr));

    resetTestDefaults();
}

test "Lock-free oscilloscope ring & stereo VU meter tap" {
    resetTestDefaults();
    mf_audio_set_master_gain(0.9);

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

    for (0..SCOPE_LEN) |k| {
        const expected = 0.5 * (buf_l[512 - SCOPE_LEN + k] + buf_r[512 - SCOPE_LEN + k]);
        try std.testing.expectApproxEqAbs(expected, scope_mono[k], 1e-5);
    }

    var sc_l: [64]f32 = undefined;
    var sc_r: [64]f32 = undefined;
    const ns = readScopeStereo(&sc_l, &sc_r, null, null);
    try std.testing.expectEqual(@as(u32, 64), ns);
    for (0..64) |k| {
        try std.testing.expectApproxEqAbs(buf_l[512 - 64 + k], sc_l[k], 1e-5);
        try std.testing.expectApproxEqAbs(buf_r[512 - 64 + k], sc_r[k], 1e-5);
    }

    mf_audio_set_muted(true);
    renderOffline(&buf_l, &buf_r);
    _ = readScope(&scope_mono, &pl, &pr);
    try std.testing.expectEqual(@as(f32, 0.0), pl);
    try std.testing.expectEqual(@as(f32, 0.0), pr);
    for (scope_mono) |s| try std.testing.expectEqual(@as(f32, 0.0), s);

    resetTestDefaults();
}

test "Generational SampleBank: WAV/PCM load, Hermite playback, stale-handle UAF rejection, zero-leak pool reclaim" {
    resetTestDefaults();

    // Generate a 1024-frame 24kHz stereo sine WAV -> should resample to 2048 frames @ 48kHz
    var pcm_24k: [1024 * 2]f32 = undefined;
    for (0..1024) |i| {
        const t = @as(f32, @floatFromInt(i)) / 24000.0;
        pcm_24k[i * 2] = 0.7 * @sin(2.0 * math.pi * 440.0 * t);
        pcm_24k[i * 2 + 1] = 0.4 * @cos(2.0 * math.pi * 880.0 * t);
    }
    var wav_buf: [44 + 1024 * 4]u8 = undefined;
    const wav_len = try codec.encodeWav16(&pcm_24k, 1024, 2, 24000, &wav_buf);

    const h1 = sampleLoadWav(wav_buf[0..wav_len]);
    try std.testing.expect(sampleIsValid(h1));

    var frames: u32 = 0;
    var channels: u32 = 0;
    try std.testing.expect(sampleInfo(h1, &frames, &channels));
    try std.testing.expectEqual(@as(u32, 2048), frames);
    try std.testing.expectEqual(@as(u32, 2), channels);

    // Play at 1.5x pitch rate with looping
    samplePlay(h1, .sfx, 0.8, 0.0, 1.5, true);
    var out_l: [1024]f32 = undefined;
    var out_r: [1024]f32 = undefined;
    renderOffline(&out_l, &out_r);
    var pk: f32 = 0.0;
    for (out_l, out_r) |sl, sr| {
        try std.testing.expect(math.isFinite(sl) and math.isFinite(sr));
        pk = @max(pk, @max(@abs(sl), @abs(sr)));
    }
    try std.testing.expect(pk > 0.2);

    // Release h1 -> active looping voice stops cleanly, h1 becomes stale!
    sampleRelease(h1);
    try std.testing.expect(!sampleIsValid(h1));
    try std.testing.expect(!sampleInfo(h1, &frames, &channels));

    renderOffline(&out_l, &out_r);
    for (out_l, out_r) |sl, sr| {
        try std.testing.expectEqual(@as(f32, 0.0), sl);
        try std.testing.expectEqual(@as(f32, 0.0), sr);
    }

    // Re-allocating reuses slot with bumped generation; stale h1 must NOT release h2!
    const h2 = sampleLoadPcm(&pcm_24k, 1024, 2, 24000);
    try std.testing.expect(sampleIsValid(h2));
    try std.testing.expectEqual(h1.index, h2.index);
    try std.testing.expect(h2.gen != h1.gen);
    sampleRelease(h1); // Stale handle release must be a safe no-op
    try std.testing.expect(sampleIsValid(h2));

    // Playing stale handle h1 produces exact silence
    samplePlay(h1, .sfx, 1.0, 0.0, 1.0, false);
    renderOffline(&out_l, &out_r);
    for (out_l) |sl| try std.testing.expectEqual(@as(f32, 0.0), sl);

    sampleRelease(h2);

    // Zero-leak pool reclaim stress: load & release 80 samples (> 32 slots & > pool size total)
    for (0..80) |_| {
        const h = sampleLoadPcm(&pcm_24k, 1024, 2, 24000);
        try std.testing.expect(sampleIsValid(h));
        sampleRelease(h);
    }
    resetTestDefaults();
}

test "4-Bus mixing console routing, mute, pan, and live peak/RMS metering" {
    resetTestDefaults();
    mf_audio_set_master_gain(1.0);

    // Trigger SFX (routes to SFX bus) and musical note (routes to MUSIC bus)
    play(.clicky, 1.0, 0.0);
    playNote(60, .sine, 0.002, 0.01, 0.9, 0.02, 0.1, 0.5, 0.0, 0.0);

    var out_l: [1024]f32 = undefined;
    var out_r: [1024]f32 = undefined;
    renderOffline(&out_l, &out_r);

    var m_pl: f32 = 0;
    var m_pr: f32 = 0;
    var m_rl: f32 = 0;
    var m_rr: f32 = 0;
    var s_pl: f32 = 0;
    var s_pr: f32 = 0;
    var s_rl: f32 = 0;
    var s_rr: f32 = 0;
    var v_pl: f32 = 0;
    getBusMeter(.music, &m_pl, &m_pr, &m_rl, &m_rr);
    getBusMeter(.sfx, &s_pl, &s_pr, &s_rl, &s_rr);
    getBusMeter(.voice, &v_pl, null, null, null);
    try std.testing.expect(m_pl > 0.1 and m_rl > 0.05);
    try std.testing.expect(s_pl > 0.02 and s_rl > 0.002);
    try std.testing.expectEqual(@as(f32, 0.0), v_pl);

    // Muting MUSIC bus silences playNote while leaving SFX audible
    mf_audio_reset_voices();
    setBus(.music, 1.0, 0.0, true);
    playNote(69, .sine, 0.002, 0.01, 1.0, 0.01, 0.1, 0.6, 0.0, 0.0);
    renderOffline(&out_l, &out_r);
    for (out_l) |s| try std.testing.expectEqual(@as(f32, 0.0), s);

    // Hard-right pan on SFX bus moves center SFX energy to right channel
    setBus(.sfx, 1.0, 1.0, false);
    mf_audio_play_tone(440.0, 440.0, 0.05, 0.4, 0.0, 0.0);
    renderOffline(&out_l, &out_r);
    var e_l: f32 = 0;
    var e_r: f32 = 0;
    for (out_l, out_r) |sl, sr| {
        e_l += sl * sl;
        e_r += sr * sr;
    }
    try std.testing.expect(e_r > 0.05 and e_l < 1e-4);

    resetTestDefaults();
}

test "Studio FX rack: 3-Band EQ, Freeverb stereo reverb, and soft-knee compressor stability" {
    resetTestDefaults();
    mf_audio_set_master_gain(1.0);

    var buf_l: [2048]f32 = undefined;
    var buf_r: [2048]f32 = undefined;

    // 1. 3-Band EQ boosts low-frequency 100Hz tone when low_db = +12 vs -12
    setEq(12.0, 0.0, 0.0);
    mf_audio_play_tone(100.0, 100.0, 0.1, 0.15, 0.0, 0.0);
    renderOffline(&buf_l, &buf_r);
    var e_boost: f32 = 0;
    for (buf_l) |s| {
        try std.testing.expect(math.isFinite(s) and @abs(s) <= 1.0);
        e_boost += s * s;
    }

    mf_audio_reset_voices();
    setEq(-12.0, 0.0, 0.0);
    mf_audio_play_tone(100.0, 100.0, 0.1, 0.15, 0.0, 0.0);
    renderOffline(&buf_l, &buf_r);
    var e_cut: f32 = 0;
    for (buf_l) |s| {
        try std.testing.expect(math.isFinite(s) and @abs(s) <= 1.0);
        e_cut += s * s;
    }
    try std.testing.expect(e_boost > e_cut * 4.0);
    setEq(0.0, 0.0, 0.0);

    // 2. Freeverb stereo reverb produces decaying stereo tail after dry impulse ends
    mf_audio_reset_voices();
    setReverb(0.85, 0.35, 0.5);
    mf_audio_play_tone(523.25, 523.25, 0.02, 0.6, 0.0, 0.0);
    renderOffline(&buf_l, &buf_r); // dry + early tail
    renderOffline(&buf_l, &buf_r); // pure reverb tail (dry finished at 960 frames)
    var rev_energy: f32 = 0;
    var stereo_diff: f32 = 0;
    for (buf_l, buf_r) |sl, sr| {
        try std.testing.expect(math.isFinite(sl) and math.isFinite(sr));
        try std.testing.expect(@abs(sl) <= 1.0 and @abs(sr) <= 1.0);
        rev_energy += sl * sl + sr * sr;
        stereo_diff += @abs(sl - sr);
    }
    try std.testing.expect(rev_energy > 0.005);
    try std.testing.expect(stereo_diff > 0.01); // Stereo spread differentiates L and R

    // NaN/Inf resilience on EQ/Reverb/Compressor
    setEq(math.nan(f32), math.inf(f32), -math.inf(f32));
    setReverb(math.nan(f32), math.inf(f32), 0.4);
    setCompressor(math.nan(f32), math.inf(f32), -1.0, math.nan(f32), math.inf(f32));
    renderOffline(&buf_l, &buf_r);
    for (buf_l, buf_r) |sl, sr| try std.testing.expect(math.isFinite(sl) and math.isFinite(sr));

    // 3. Soft-knee compressor reduces loud signal above threshold cleanly
    resetTestDefaults();
    mf_audio_set_master_gain(1.0);
    mf_audio_play_tone(440.0, 440.0, 0.1, 0.95, 0.0, 0.0);
    renderOffline(&buf_l, &buf_r);
    var pk_uncomp: f32 = 0;
    for (buf_l[1024..2048]) |s| pk_uncomp = @max(pk_uncomp, @abs(s));

    mf_audio_reset_voices();
    setCompressor(-18.0, 8.0, 1.0, 50.0, 0.0);
    mf_audio_play_tone(440.0, 440.0, 0.1, 0.95, 0.0, 0.0);
    renderOffline(&buf_l, &buf_r);
    var pk_comp: f32 = 0;
    for (buf_l[1024..2048]) |s| {
        try std.testing.expect(math.isFinite(s) and @abs(s) <= 1.0);
        pk_comp = @max(pk_comp, @abs(s));
    }
    try std.testing.expect(pk_comp < pk_uncomp * 0.75 and pk_comp > 0.05);

    resetTestDefaults();
}

test "Expressive instruments: Karplus-Strong pluck, 2-Op FM synth, and Detuned Supersaw Pad" {
    resetTestDefaults();
    var buf_l: [4096]f32 = undefined;
    var buf_r: [4096]f32 = undefined;

    // 1. Karplus-Strong Plucked String: audible attack + natural decay + 4-voice polyphony
    playPluck(60.0, 0.25, 0.7, -0.3, 0.6);
    playPluck(64.0, 0.25, 0.6, 0.0, 0.6);
    playPluck(67.0, 0.25, 0.8, 0.3, 0.6);
    playPluck(72.0, 0.35, 0.5, 0.5, 0.6);
    playPluck(76.0, 0.35, 0.5, -0.5, 0.6); // Steals 5th pluck cleanly
    renderOffline(&buf_l, &buf_r);
    var early_e: f32 = 0;
    for (buf_l, buf_r) |sl, sr| {
        try std.testing.expect(math.isFinite(sl) and math.isFinite(sr));
        try std.testing.expect(@abs(sl) <= 1.0 and @abs(sr) <= 1.0);
        early_e += sl * sl + sr * sr;
    }
    try std.testing.expect(early_e > 1.0);
    for (0..25) |_| renderOffline(&buf_l, &buf_r);
    var late_e: f32 = 0;
    for (buf_l, buf_r) |sl, sr| {
        try std.testing.expect(math.isFinite(sl) and math.isFinite(sr));
        late_e += sl * sl + sr * sr;
    }
    try std.testing.expect(late_e < early_e);

    // 2. 2-Operator FM Synth (DX7 bell + Rhodes EP)
    mf_audio_reset_voices();
    playFm(69.0, 3.5, 4.0, 0.3, 0.0, 0.5);
    renderOffline(&buf_l, &buf_r);
    var fm_e1: f32 = 0;
    for (buf_l, buf_r) |sl, sr| {
        try std.testing.expect(math.isFinite(sl) and math.isFinite(sr));
        fm_e1 += sl * sl + sr * sr;
    }
    try std.testing.expect(fm_e1 > 1.0);
    for (0..15) |_| renderOffline(&buf_l, &buf_r);
    var fm_e2: f32 = 0;
    for (buf_l, buf_r) |sl, sr| fm_e2 += sl * sl + sr * sr;
    try std.testing.expect(fm_e2 < fm_e1 * 0.1);

    // 3. Detuned Warm Supersaw Pad (stereo width + SVF lowpass + attack/release)
    mf_audio_reset_voices();
    playPad(57.0, 14.0, 1800.0, 0.04, 0.15, 0.0, 0.45);
    renderOffline(&buf_l, &buf_r);
    var pad_pk: f32 = 0;
    var pad_stereo_diff: f32 = 0;
    for (buf_l, buf_r) |sl, sr| {
        try std.testing.expect(math.isFinite(sl) and math.isFinite(sr));
        try std.testing.expect(@abs(sl) <= 1.0 and @abs(sr) <= 1.0);
        pad_pk = @max(pad_pk, @abs(sl));
        pad_stereo_diff += @abs(sl - sr);
    }
    try std.testing.expect(pad_pk > 0.05);
    try std.testing.expect(pad_stereo_diff > 1.0);

    resetTestDefaults();
}

test "Lock-free streaming PCM ring: push, queued count, clear, bus routing, and 32-sample anti-click underrun fade" {
    resetTestDefaults();
    mf_audio_set_master_gain(1.0);
    streamSetBus(.voice);

    // Push 200 stereo frames of constant 0.5 signal
    var in_stereo: [200 * 2]f32 = undefined;
    for (0..200) |i| {
        in_stereo[i * 2] = 0.5;
        in_stereo[i * 2 + 1] = -0.5;
    }
    const pushed = streamPush(&in_stereo, 200);
    try std.testing.expectEqual(@as(u32, 200), pushed);
    try std.testing.expectEqual(@as(u32, 200), streamQueuedFrames());

    // Render 300 frames -> first 200 are constant +/-0.5 (through fastTanh1), next 32 smoothly fade to 0, remainder exact 0!
    var out_l: [300]f32 = undefined;
    var out_r: [300]f32 = undefined;
    renderOffline(&out_l, &out_r);
    try std.testing.expectEqual(@as(u32, 0), streamQueuedFrames());

    var voice_pk_l: f32 = 0;
    getBusMeter(.voice, &voice_pk_l, null, null, null);
    try std.testing.expect(voice_pk_l > 0.45);

    // Check monotonic anti-click underrun fade across frames 200..232 (no hard step to 0!)
    try std.testing.expect(out_l[200] > 0.35);
    try std.testing.expect(out_l[216] > 0.10 and out_l[216] < out_l[200]);
    try std.testing.expect(out_l[231] > 0.0 and out_l[231] < out_l[216]);
    try std.testing.expectEqual(@as(f32, 0.0), out_l[240]);
    try std.testing.expectEqual(@as(f32, 0.0), out_r[240]);

    // Clear resets queued frames immediately to 0
    _ = streamPush(&in_stereo, 200);
    try std.testing.expectEqual(@as(u32, 200), streamQueuedFrames());
    streamClear();
    try std.testing.expectEqual(@as(u32, 0), streamQueuedFrames());

    resetTestDefaults();
}

test "Regression: Audio invalid enum, NaN/Inf params, and concurrent play + sample + renderOffline + scope race-free" {
    resetTestDefaults();
    mf_audio_play(-1, 1.0, 0.0);
    mf_audio_play(999, 1.0, 0.0);
    mf_audio_play_tone(math.inf(f32), math.nan(f32), math.inf(f32), math.nan(f32), math.nan(f32), math.inf(f32));
    mf_audio_play_pluck(math.nan(f32), math.inf(f32), -math.inf(f32), math.nan(f32), math.inf(f32));
    mf_audio_play_fm(math.nan(f32), math.nan(f32), math.inf(f32), -1.0, math.nan(f32), math.nan(f32));
    mf_audio_play_pad(math.nan(f32), math.inf(f32), -5.0, math.nan(f32), math.inf(f32), math.nan(f32), math.nan(f32));

    var buf_l: [512]f32 = undefined;
    var buf_r: [256]f32 = undefined; // Shorter right buffer tests slice length clamping
    renderOffline(&buf_l, &buf_r);
    for (buf_r) |s| try std.testing.expect(math.isFinite(s));

    // Concurrent producer (SFX + MIDI + Pluck + FM + Sample load/play/release + Stream) + audio render thread stress
    var done: u32 = 0;
    const trigger_thread = try std.Thread.spawn(.{}, struct {
        fn run(flag: *u32) void {
            var scope: [128]f32 = undefined;
            var pl: f32 = 0;
            var pr: f32 = 0;
            var pcm: [64]f32 = undefined;
            for (0..64) |i| pcm[i] = 0.25 * @sin(@as(f32, @floatFromInt(i)) * 0.2);

            for (0..300) |k| {
                mf_audio_set_master_gain(0.5 + 0.001 * @as(f32, @floatFromInt(k % 50)));
                play(.clicky, 0.8 + 0.01 * @as(f32, @floatFromInt(k % 20)), 0.0);
                if (k % 8 == 0) playNote(@intCast(48 + (k % 24)), .sine, 0.005, 0.02, 0.5, 0.02, 0.05, 0.15, 0.0, 1800.0);
                if (k % 15 == 0) playPluck(60.0 + @as(f32, @floatFromInt(k % 12)), 0.3, 0.6, 0.0, 0.2);
                if (k % 20 == 0) {
                    const h = sampleLoadPcm(&pcm, 32, 2, 48000);
                    if (sampleIsValid(h)) {
                        samplePlay(h, .sfx, 0.25, 0.0, 1.0, false);
                        sampleRelease(h);
                    }
                }
                _ = streamPush(&pcm, 32);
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
    resetTestDefaults();
}

test "Regression: compact Voice layout, concurrent streamClear+push+render Dekker safety & mono downmix" {
    resetTestDefaults();

    // 1. Compact memory layout checks
    try std.testing.expect(@sizeOf(Voice) <= 96);
    try std.testing.expectEqual(@as(usize, 1536), PLUCK_MAX_LEN);
    try std.testing.expectEqual(@as(u32, SAMPLE_POOL_FRAMES), samplePoolFreeFrames());

    // 2. Mono offline render downmixes stereo right-panned voice instead of dropping R channel
    mf_audio_set_master_gain(1.0);
    mf_audio_play_tone(440.0, 440.0, 0.05, 0.5, 1.0, 0.0);
    var mono: [1024]f32 = undefined;
    renderOffline(&mono, null);
    var mono_e: f32 = 0.0;
    for (mono) |s| mono_e += s * s;
    try std.testing.expect(mono_e > 0.01);

    // 3. Concurrent streamPush + streamClear + renderOffline Dekker race stress
    resetTestDefaults();
    var done: u32 = 0;
    const prod = try std.Thread.spawn(.{}, struct {
        fn run(flag: *u32) void {
            var pkt: [128]f32 = undefined;
            for (0..64) |i| {
                pkt[i * 2] = 0.35;
                pkt[i * 2 + 1] = -0.35;
            }
            for (0..400) |k| {
                _ = streamPush(&pkt, 64);
                if (k % 17 == 0) streamClear();
                _ = streamQueuedFrames();
            }
            @atomicStore(u32, flag, 1, .release);
        }
    }.run, .{&done});

    var bl: [128]f32 = undefined;
    var br: [128]f32 = undefined;
    while (@atomicLoad(u32, &done, .acquire) == 0) {
        renderOffline(&bl, &br);
        for (bl, br) |sl, sr| {
            try std.testing.expect(math.isFinite(sl) and math.isFinite(sr));
            try std.testing.expect(@abs(sl) <= 1.0 and @abs(sr) <= 1.0);
        }
    }
    prod.join();
    streamClear();
    try std.testing.expectEqual(@as(u32, 0), streamQueuedFrames());
    resetTestDefaults();
}
