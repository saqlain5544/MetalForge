const std = @import("std");
const math = std.math;

pub const TARGET_SAMPLE_RATE: u32 = 48000;
pub const MIN_WAV_SAMPLE_RATE: u32 = 1000;
pub const MAX_WAV_SAMPLE_RATE: u32 = 384000;
pub const DEMO_WAV_FRAMES: u32 = 48000; // 1.0s stereo @ 48kHz (120 BPM, 2 beats)
pub const DEMO_WAV_CHANNELS: u16 = 2;
pub const DEMO_WAV_BYTES: usize = 44 + (@as(usize, DEMO_WAV_FRAMES) * @as(usize, DEMO_WAV_CHANNELS) * 2);

pub const WavFormat = enum(u16) {
    pcm = 1,
    ieee_float = 3,
};

pub const WavError = error{
    InvalidHeader,
    Truncated,
    UnsupportedFormat,
    UnsupportedChannels,
    UnsupportedBitDepth,
    InvalidSampleRate,
    Overflow,
    BufferTooSmall,
    InvalidData,
};

pub const WavInfo = struct {
    format: WavFormat,
    channels: u16,
    sample_rate: u32,
    bits_per_sample: u16,
    block_align: u16,
    num_frames: u32,
    data_offset: usize,
    data_size: usize,
};

pub const DecodedWav = struct {
    frames: u32,
    channels: u16,
    sample_rate: u32,
};

inline fn readU16Le(bytes: []const u8, off: usize) u16 {
    return std.mem.readInt(u16, bytes[off..][0..2], .little);
}

inline fn readU32Le(bytes: []const u8, off: usize) u32 {
    return std.mem.readInt(u32, bytes[off..][0..4], .little);
}

inline fn readI16Le(bytes: []const u8, off: usize) i16 {
    return std.mem.readInt(i16, bytes[off..][0..2], .little);
}

inline fn readI32Le(bytes: []const u8, off: usize) i32 {
    return std.mem.readInt(i32, bytes[off..][0..4], .little);
}

inline fn writeU16Le(bytes: []u8, off: usize, v: u16) void {
    std.mem.writeInt(u16, bytes[off..][0..2], v, .little);
}

inline fn writeU32Le(bytes: []u8, off: usize, v: u32) void {
    std.mem.writeInt(u32, bytes[off..][0..4], v, .little);
}

inline fn writeI16Le(bytes: []u8, off: usize, v: i16) void {
    std.mem.writeInt(i16, bytes[off..][0..2], v, .little);
}

inline fn sanitizeSample(x: f32) f32 {
    if (!math.isFinite(x) or @abs(x) < 1.0e-18) return 0.0;
    return @min(@as(f32, 1.0), @max(@as(f32, -1.0), x));
}

/// 4-point, 3rd-order Hermite (Catmull-Rom) cubic interpolation.
/// Exact at frac=0 (y0) and frac=1 (y1), C1-continuous with minimal high-frequency droop.
pub inline fn hermite4(ym1: f32, y0: f32, y1: f32, y2: f32, frac: f32) f32 {
    const c0 = y0;
    const c1 = 0.5 * (y1 - ym1);
    const c2 = ym1 - 2.5 * y0 + 2.0 * y1 - 0.5 * y2;
    const c3 = 0.5 * (y2 - ym1) + 1.5 * (y0 - y1);
    return ((c3 * frac + c2) * frac + c1) * frac + c0;
}

const KSDATAFORMAT_GUID_TAIL = [14]u8{
    0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71,
};

/// Strictly bounds-checked RIFF/WAVE header parser.
/// Skips arbitrary metadata chunks (LIST, JUNK, fact, INFO, bext, smpl, etc.)
/// and guards against truncated buffers and integer overflows.
pub fn parseWavHeader(bytes: []const u8) WavError!WavInfo {
    if (bytes.len < 12) return error.Truncated;
    if (!std.mem.eql(u8, bytes[0..4], "RIFF") or !std.mem.eql(u8, bytes[8..12], "WAVE")) {
        return error.InvalidHeader;
    }

    const riff_size: u64 = readU32Le(bytes, 4);
    if (riff_size < 4) return error.InvalidHeader;
    const declared_end: u64 = 8 + riff_size;
    if (declared_end > bytes.len) return error.Truncated;
    const riff_end: usize = @intCast(declared_end);

    var found_fmt = false;
    var found_data = false;
    var fmt_kind: WavFormat = .pcm;
    var channels: u16 = 0;
    var sample_rate: u32 = 0;
    var bits_per_sample: u16 = 0;
    var block_align: u16 = 0;
    var data_offset: usize = 0;
    var data_size: usize = 0;

    var off: usize = 12;
    while (off < riff_end) {
        if (riff_end - off < 8) return error.Truncated;
        const id = bytes[off..][0..4];
        const chunk_size_u64: u64 = readU32Le(bytes, off + 4);
        const payload_start_u64: u64 = @as(u64, off) + 8;
        const payload_end_u64: u64 = payload_start_u64 + chunk_size_u64;
        if (payload_end_u64 > riff_end) return error.Truncated;

        const payload_start: usize = @intCast(payload_start_u64);
        const chunk_size: usize = @intCast(chunk_size_u64);

        if (std.mem.eql(u8, id, "fmt ")) {
            if (chunk_size < 16) return error.InvalidHeader;
            var raw_fmt = readU16Le(bytes, payload_start);
            if (raw_fmt == 0xFFFE) {
                // WAVE_FORMAT_EXTENSIBLE: validate full 16-byte KSDATAFORMAT_SUBTYPE GUID
                if (chunk_size < 40) return error.InvalidHeader;
                if (!std.mem.eql(u8, bytes[payload_start + 26 .. payload_start + 40], &KSDATAFORMAT_GUID_TAIL)) {
                    return error.UnsupportedFormat;
                }
                raw_fmt = readU16Le(bytes, payload_start + 24);
            }
            fmt_kind = switch (raw_fmt) {
                1 => .pcm,
                3 => .ieee_float,
                else => return error.UnsupportedFormat,
            };

            channels = readU16Le(bytes, payload_start + 2);
            if (channels != 1 and channels != 2) return error.UnsupportedChannels;

            sample_rate = readU32Le(bytes, payload_start + 4);
            if (sample_rate < MIN_WAV_SAMPLE_RATE or sample_rate > MAX_WAV_SAMPLE_RATE) {
                return error.InvalidSampleRate;
            }

            block_align = readU16Le(bytes, payload_start + 12);
            bits_per_sample = readU16Le(bytes, payload_start + 14);

            const valid_depth = switch (fmt_kind) {
                .pcm => bits_per_sample == 8 or bits_per_sample == 16 or bits_per_sample == 24 or bits_per_sample == 32,
                .ieee_float => bits_per_sample == 32,
            };
            if (!valid_depth) return error.UnsupportedBitDepth;

            const expected_align: u16 = channels * (bits_per_sample / 8);
            if (block_align != expected_align or block_align == 0) return error.InvalidHeader;
            found_fmt = true;
        } else if (std.mem.eql(u8, id, "data")) {
            data_offset = payload_start;
            data_size = chunk_size;
            found_data = true;
        }

        // Advance past chunk payload (with RIFF even-byte word alignment pad)
        const pad: u64 = chunk_size_u64 & 1;
        const next_u64 = payload_end_u64 + pad;
        if (next_u64 > riff_end) {
            off = riff_end;
        } else {
            off = @intCast(next_u64);
        }

        if (found_fmt and found_data) break;
    }

    if (!found_fmt or !found_data) return error.InvalidHeader;
    if (data_size == 0) return error.InvalidData;
    if (data_size % block_align != 0) return error.Truncated;

    const frames_u64 = @as(u64, data_size) / @as(u64, block_align);
    if (frames_u64 == 0 or frames_u64 > math.maxInt(u32)) return error.Overflow;

    return WavInfo{
        .format = fmt_kind,
        .channels = channels,
        .sample_rate = sample_rate,
        .bits_per_sample = bits_per_sample,
        .block_align = block_align,
        .num_frames = @intCast(frames_u64),
        .data_offset = data_offset,
        .data_size = data_size,
    };
}

inline fn readWavSampleUnchecked(bytes: []const u8, info: WavInfo, frame_idx: usize, ch: usize) f32 {
    const bytes_per_sample: usize = info.bits_per_sample / 8;
    const off = info.data_offset + frame_idx * @as(usize, info.block_align) + ch * bytes_per_sample;
    switch (info.format) {
        .pcm => switch (info.bits_per_sample) {
            8 => {
                const u = bytes[off];
                return (@as(f32, @floatFromInt(u)) - 128.0) * (1.0 / 128.0);
            },
            16 => {
                const s = readI16Le(bytes, off);
                return @max(@as(f32, -1.0), @as(f32, @floatFromInt(s)) * (1.0 / 32768.0));
            },
            24 => {
                const b0: u32 = bytes[off];
                const b1: u32 = bytes[off + 1];
                const b2: u32 = bytes[off + 2];
                const raw_u: u32 = (b0 | (b1 << 8) | (b2 << 16)) << 8;
                const raw_i: i32 = @as(i32, @bitCast(raw_u)) >> 8;
                return @max(@as(f32, -1.0), @as(f32, @floatFromInt(raw_i)) * (1.0 / 8388608.0));
            },
            32 => {
                const s = readI32Le(bytes, off);
                const scaled: f64 = @as(f64, @floatFromInt(s)) / 2147483648.0;
                return @floatCast(@min(@as(f64, 1.0), @max(@as(f64, -1.0), scaled)));
            },
            else => return 0.0,
        },
        .ieee_float => {
            const bits = readU32Le(bytes, off);
            return sanitizeSample(@bitCast(bits));
        },
    }
}

/// Bounds-checked random-access sample decoder for a validated WavInfo.
pub inline fn readWavSample(bytes: []const u8, info: WavInfo, frame_idx: usize, ch: usize) f32 {
    if (frame_idx >= info.num_frames or ch >= info.channels) return 0.0;
    const bytes_per_sample: usize = info.bits_per_sample / 8;
    if (bytes_per_sample == 0) return 0.0;
    const frame_off = @as(u64, info.data_offset) + @as(u64, frame_idx) * @as(u64, info.block_align) + @as(u64, ch) * bytes_per_sample;
    if (frame_off + bytes_per_sample > bytes.len) return 0.0;
    return readWavSampleUnchecked(bytes, info, frame_idx, ch);
}

/// Zero-allocation RIFF/WAVE decoder into caller-provided interleaved float32 buffer.
/// Supports PCM 8/16/24/32-bit and IEEE 32-bit float (mono & stereo).
pub fn decodeWav(bytes: []const u8, out_pcm: []f32) WavError!DecodedWav {
    const info = try parseWavHeader(bytes);
    const total_samples_u64 = @as(u64, info.num_frames) * @as(u64, info.channels);
    if (total_samples_u64 > out_pcm.len) return error.BufferTooSmall;

    const ch_count: usize = info.channels;
    for (0..info.num_frames) |f| {
        const base = f * ch_count;
        for (0..ch_count) |c| {
            out_pcm[base + c] = readWavSampleUnchecked(bytes, info, f, c);
        }
    }

    return DecodedWav{
        .frames = info.num_frames,
        .channels = info.channels,
        .sample_rate = info.sample_rate,
    };
}

/// Compute output frame count when resampling `in_frames` from `in_rate` to 48kHz.
pub fn resampledFrameCount48k(in_frames: u32, in_rate: u32) WavError!u32 {
    if (in_frames == 0) return error.InvalidData;
    if (in_rate < MIN_WAV_SAMPLE_RATE or in_rate > MAX_WAV_SAMPLE_RATE) return error.InvalidSampleRate;
    if (in_rate == TARGET_SAMPLE_RATE) return in_frames;

    const num: u64 = @as(u64, in_frames) * @as(u64, TARGET_SAMPLE_RATE) + (@as(u64, in_rate) / 2);
    const out_u64 = @max(@as(u64, 1), num / @as(u64, in_rate));
    if (out_u64 > math.maxInt(u32)) return error.Overflow;
    return @intCast(out_u64);
}

/// Zero-allocation 4-point Hermite cubic resampler to 48kHz (interleaved mono or stereo).
pub fn resampleTo48k(
    in_pcm: []const f32,
    in_frames: u32,
    channels: u16,
    in_rate: u32,
    out_pcm: []f32,
) WavError!u32 {
    if (channels != 1 and channels != 2) return error.UnsupportedChannels;
    if (in_frames == 0) return error.InvalidData;
    const ch_count: usize = channels;
    const in_needed = @as(u64, in_frames) * ch_count;
    if (in_needed > in_pcm.len) return error.Truncated;

    const out_frames = try resampledFrameCount48k(in_frames, in_rate);
    const out_needed = @as(u64, out_frames) * ch_count;
    if (out_needed > out_pcm.len) return error.BufferTooSmall;

    if (in_rate == TARGET_SAMPLE_RATE) {
        const n: usize = @intCast(out_needed);
        for (0..n) |i| {
            out_pcm[i] = sanitizeSample(in_pcm[i]);
        }
        return out_frames;
    }

    const last_in: usize = @as(usize, in_frames) - 1;
    const last_in_f: f64 = @floatFromInt(last_in);
    const step: f64 = @as(f64, @floatFromInt(in_rate)) / @as(f64, @floatFromInt(TARGET_SAMPLE_RATE));

    for (0..out_frames) |of| {
        const src_pos: f64 = @min(last_in_f, @as(f64, @floatFromInt(of)) * step);
        const base_f: f64 = @floor(src_pos);
        const idx0: usize = @min(last_in, @as(usize, @intFromFloat(base_f)));
        const frac: f32 = @floatCast(src_pos - base_f);

        const idx_m1: usize = if (idx0 > 0) idx0 - 1 else 0;
        const idx1: usize = @min(last_in, idx0 + 1);
        const idx2: usize = @min(last_in, idx0 + 2);

        const dst_base = of * ch_count;
        for (0..ch_count) |c| {
            const ym1 = sanitizeSample(in_pcm[idx_m1 * ch_count + c]);
            const y0 = sanitizeSample(in_pcm[idx0 * ch_count + c]);
            const y1 = sanitizeSample(in_pcm[idx1 * ch_count + c]);
            const y2 = sanitizeSample(in_pcm[idx2 * ch_count + c]);
            out_pcm[dst_base + c] = sanitizeSample(hermite4(ym1, y0, y1, y2, frac));
        }
    }
    return out_frames;
}

/// Zero-allocation direct WAV decode + 4-point Hermite resample using a pre-parsed WavInfo.
/// Avoids parsing the RIFF/WAVE header twice when callers pre-query frame count.
pub fn decodeWavInfoToPlanar48k(bytes: []const u8, info: WavInfo, out_l: []f32, out_r: []f32) WavError!DecodedWav {
    if (info.data_offset > bytes.len or info.data_size > bytes.len - info.data_offset) return error.Truncated;
    if (info.channels != 1 and info.channels != 2) return error.UnsupportedChannels;
    if (info.num_frames == 0) return error.InvalidData;
    const out_frames = try resampledFrameCount48k(info.num_frames, info.sample_rate);
    if (out_frames > out_l.len or out_frames > out_r.len) return error.BufferTooSmall;

    if (info.sample_rate == TARGET_SAMPLE_RATE) {
        if (info.channels == 1) {
            for (0..out_frames) |f| {
                const s = readWavSampleUnchecked(bytes, info, f, 0);
                out_l[f] = s;
                out_r[f] = s;
            }
        } else {
            for (0..out_frames) |f| {
                out_l[f] = readWavSampleUnchecked(bytes, info, f, 0);
                out_r[f] = readWavSampleUnchecked(bytes, info, f, 1);
            }
        }
    } else {
        const last_in: usize = @as(usize, info.num_frames) - 1;
        const last_in_f: f64 = @floatFromInt(last_in);
        const step: f64 = @as(f64, @floatFromInt(info.sample_rate)) / @as(f64, @floatFromInt(TARGET_SAMPLE_RATE));

        if (info.channels == 1) {
            for (0..out_frames) |of| {
                const src_pos: f64 = @min(last_in_f, @as(f64, @floatFromInt(of)) * step);
                const base_f: f64 = @floor(src_pos);
                const idx0: usize = @min(last_in, @as(usize, @intFromFloat(base_f)));
                const frac: f32 = @floatCast(src_pos - base_f);
                const idx_m1: usize = if (idx0 > 0) idx0 - 1 else 0;
                const idx1: usize = @min(last_in, idx0 + 1);
                const idx2: usize = @min(last_in, idx0 + 2);

                const s = sanitizeSample(hermite4(
                    readWavSampleUnchecked(bytes, info, idx_m1, 0),
                    readWavSampleUnchecked(bytes, info, idx0, 0),
                    readWavSampleUnchecked(bytes, info, idx1, 0),
                    readWavSampleUnchecked(bytes, info, idx2, 0),
                    frac,
                ));
                out_l[of] = s;
                out_r[of] = s;
            }
        } else {
            for (0..out_frames) |of| {
                const src_pos: f64 = @min(last_in_f, @as(f64, @floatFromInt(of)) * step);
                const base_f: f64 = @floor(src_pos);
                const idx0: usize = @min(last_in, @as(usize, @intFromFloat(base_f)));
                const frac: f32 = @floatCast(src_pos - base_f);
                const idx_m1: usize = if (idx0 > 0) idx0 - 1 else 0;
                const idx1: usize = @min(last_in, idx0 + 1);
                const idx2: usize = @min(last_in, idx0 + 2);

                out_l[of] = sanitizeSample(hermite4(
                    readWavSampleUnchecked(bytes, info, idx_m1, 0),
                    readWavSampleUnchecked(bytes, info, idx0, 0),
                    readWavSampleUnchecked(bytes, info, idx1, 0),
                    readWavSampleUnchecked(bytes, info, idx2, 0),
                    frac,
                ));
                out_r[of] = sanitizeSample(hermite4(
                    readWavSampleUnchecked(bytes, info, idx_m1, 1),
                    readWavSampleUnchecked(bytes, info, idx0, 1),
                    readWavSampleUnchecked(bytes, info, idx1, 1),
                    readWavSampleUnchecked(bytes, info, idx2, 1),
                    frac,
                ));
            }
        }
    }

    return DecodedWav{
        .frames = out_frames,
        .channels = info.channels,
        .sample_rate = TARGET_SAMPLE_RATE,
    };
}

/// Zero-allocation direct WAV decode + 4-point Hermite resample to planar 48kHz buffers.
/// Uses zero scratch memory (decodes on the fly directly from validated RIFF data).
pub fn decodeWavToPlanar48k(bytes: []const u8, out_l: []f32, out_r: []f32) WavError!DecodedWav {
    const info = try parseWavHeader(bytes);
    return decodeWavInfoToPlanar48k(bytes, info, out_l, out_r);
}

/// Zero-allocation direct interleaved PCM -> planar 48kHz resampler.
pub fn resampleInterleavedToPlanar48k(
    in_pcm: []const f32,
    in_frames: u32,
    channels: u16,
    in_rate: u32,
    out_l: []f32,
    out_r: []f32,
) WavError!u32 {
    if (channels != 1 and channels != 2) return error.UnsupportedChannels;
    if (in_frames == 0) return error.InvalidData;
    const ch_count: usize = channels;
    if (@as(u64, in_frames) * ch_count > in_pcm.len) return error.Truncated;

    const out_frames = try resampledFrameCount48k(in_frames, in_rate);
    if (out_frames > out_l.len or out_frames > out_r.len) return error.BufferTooSmall;

    if (in_rate == TARGET_SAMPLE_RATE) {
        if (channels == 1) {
            for (0..out_frames) |f| {
                const s = sanitizeSample(in_pcm[f]);
                out_l[f] = s;
                out_r[f] = s;
            }
        } else {
            for (0..out_frames) |f| {
                out_l[f] = sanitizeSample(in_pcm[f * 2]);
                out_r[f] = sanitizeSample(in_pcm[f * 2 + 1]);
            }
        }
        return out_frames;
    }

    const last_in: usize = @as(usize, in_frames) - 1;
    const last_in_f: f64 = @floatFromInt(last_in);
    const step: f64 = @as(f64, @floatFromInt(in_rate)) / @as(f64, @floatFromInt(TARGET_SAMPLE_RATE));

    if (channels == 1) {
        for (0..out_frames) |of| {
            const src_pos: f64 = @min(last_in_f, @as(f64, @floatFromInt(of)) * step);
            const base_f: f64 = @floor(src_pos);
            const idx0: usize = @min(last_in, @as(usize, @intFromFloat(base_f)));
            const frac: f32 = @floatCast(src_pos - base_f);
            const idx_m1: usize = if (idx0 > 0) idx0 - 1 else 0;
            const idx1: usize = @min(last_in, idx0 + 1);
            const idx2: usize = @min(last_in, idx0 + 2);

            const s = sanitizeSample(hermite4(
                sanitizeSample(in_pcm[idx_m1]),
                sanitizeSample(in_pcm[idx0]),
                sanitizeSample(in_pcm[idx1]),
                sanitizeSample(in_pcm[idx2]),
                frac,
            ));
            out_l[of] = s;
            out_r[of] = s;
        }
    } else {
        for (0..out_frames) |of| {
            const src_pos: f64 = @min(last_in_f, @as(f64, @floatFromInt(of)) * step);
            const base_f: f64 = @floor(src_pos);
            const idx0: usize = @min(last_in, @as(usize, @intFromFloat(base_f)));
            const frac: f32 = @floatCast(src_pos - base_f);
            const idx_m1: usize = if (idx0 > 0) idx0 - 1 else 0;
            const idx1: usize = @min(last_in, idx0 + 1);
            const idx2: usize = @min(last_in, idx0 + 2);

            out_l[of] = sanitizeSample(hermite4(
                sanitizeSample(in_pcm[idx_m1 * 2]),
                sanitizeSample(in_pcm[idx0 * 2]),
                sanitizeSample(in_pcm[idx1 * 2]),
                sanitizeSample(in_pcm[idx2 * 2]),
                frac,
            ));
            out_r[of] = sanitizeSample(hermite4(
                sanitizeSample(in_pcm[idx_m1 * 2 + 1]),
                sanitizeSample(in_pcm[idx0 * 2 + 1]),
                sanitizeSample(in_pcm[idx1 * 2 + 1]),
                sanitizeSample(in_pcm[idx2 * 2 + 1]),
                frac,
            ));
        }
    }
    return out_frames;
}

/// Write canonical 44-byte RIFF/WAVE 16-bit PCM header.
fn writeWav16Header(out_buf: []u8, frames: u32, channels: u16, sample_rate: u32) WavError!usize {
    const data_bytes_u64: u64 = @as(u64, frames) * @as(u64, channels) * 2;
    const total_bytes_u64: u64 = 44 + data_bytes_u64;
    if (total_bytes_u64 > math.maxInt(u32)) return error.Overflow;
    if (total_bytes_u64 > out_buf.len) return error.BufferTooSmall;

    const data_bytes: u32 = @intCast(data_bytes_u64);
    const riff_size: u32 = 36 + data_bytes;
    const block_align: u16 = channels * 2;
    const byte_rate: u32 = sample_rate * @as(u32, block_align);

    @memcpy(out_buf[0..4], "RIFF");
    writeU32Le(out_buf, 4, riff_size);
    @memcpy(out_buf[8..12], "WAVE");
    @memcpy(out_buf[12..16], "fmt ");
    writeU32Le(out_buf, 16, 16); // PCM fmt chunk size
    writeU16Le(out_buf, 20, 1); // PCM format
    writeU16Le(out_buf, 22, channels);
    writeU32Le(out_buf, 24, sample_rate);
    writeU32Le(out_buf, 28, byte_rate);
    writeU16Le(out_buf, 32, block_align);
    writeU16Le(out_buf, 34, 16); // 16-bit
    @memcpy(out_buf[36..40], "data");
    writeU32Le(out_buf, 40, data_bytes);
    return @intCast(total_bytes_u64);
}

inline fn floatToI16(s: f32) i16 {
    const c = sanitizeSample(s);
    const scaled = @round(c * 32767.0);
    return @intFromFloat(@min(@as(f32, 32767.0), @max(@as(f32, -32768.0), scaled)));
}

/// Zero-allocation 16-bit PCM RIFF/WAVE encoder into caller-provided buffer.
pub fn encodeWav16(
    interleaved_pcm: []const f32,
    frames: u32,
    channels: u16,
    sample_rate: u32,
    out_buf: []u8,
) WavError!usize {
    if (channels != 1 and channels != 2) return error.UnsupportedChannels;
    if (sample_rate < MIN_WAV_SAMPLE_RATE or sample_rate > MAX_WAV_SAMPLE_RATE) return error.InvalidSampleRate;
    if (frames == 0) return error.InvalidData;
    const total_samples_u64 = @as(u64, frames) * @as(u64, channels);
    if (total_samples_u64 > interleaved_pcm.len) return error.Truncated;

    const total_bytes = try writeWav16Header(out_buf, frames, channels, sample_rate);
    const total_samples: usize = @intCast(total_samples_u64);
    for (0..total_samples) |i| {
        writeI16Le(out_buf, 44 + i * 2, floatToI16(interleaved_pcm[i]));
    }
    return total_bytes;
}

/// Synthesizes a rich, musical 1.0s stereo 48kHz 16-bit WAV drum + warm Cmaj9 chord loop
/// directly into `out_buf` with zero heap allocation (ideal for zero-asset demos & tests).
pub fn generateDemoWav(out_buf: []u8) WavError!usize {
    const total_bytes = try writeWav16Header(out_buf, DEMO_WAV_FRAMES, DEMO_WAV_CHANNELS, TARGET_SAMPLE_RATE);

    const fs: f32 = @floatFromInt(TARGET_SAMPLE_RATE);
    const two_pi: f32 = 2.0 * math.pi;

    // Cmaj9 voicing (C3, G3, B3, D4, E4) + sub bass C2
    const chord_hz = [_]f32{ 130.81, 196.00, 246.94, 293.66, 329.63 };
    const chord_pan = [_]f32{ -0.25, 0.30, -0.45, 0.45, 0.0 };
    var chord_ph = [_]f32{ 0.0, 0.17, 0.39, 0.61, 0.83 };
    var bass_ph: f32 = 0.0;
    var kick_ph: f32 = 0.0;
    var rng: u32 = 0xC0FFEE17;

    for (0..DEMO_WAV_FRAMES) |i| {
        const t = @as(f32, @floatFromInt(i)) / fs;

        // Deterministic PRNG for snare & hi-hat percussion
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        const noise = (@as(f32, @floatFromInt(rng & 0xFFFF)) / 32767.5) - 1.0;

        // 1. Punchy analog kick on beats 0.0s & 0.5s
        const kick_t = if (t < 0.5) t else t - 0.5;
        if (i == 0 or i == DEMO_WAV_FRAMES / 2) kick_ph = 0.0;
        const kick_freq = 46.0 + 105.0 * @exp(-kick_t * 28.0);
        kick_ph += two_pi * kick_freq / fs;
        const kick_env = @exp(-kick_t * 9.5) * @min(@as(f32, 1.0), kick_t * 500.0);
        const kick = @sin(kick_ph) * kick_env * 0.48;

        // 2. Crisp snare on 0.25s & 0.75s
        var snare: f32 = 0.0;
        if (t >= 0.25) {
            const st = if (t < 0.75) t - 0.25 else t - 0.75;
            if (st < 0.18) {
                const s_env = @exp(-st * 26.0);
                const s_body = @sin(two_pi * 185.0 * st) * @exp(-st * 34.0);
                snare = (noise * 0.55 + s_body * 0.45) * s_env * 0.28;
            }
        }

        // 3. Stereo 16th-note hi-hats
        const hat_period: f32 = 0.125;
        const hat_idx: usize = @intFromFloat(t / hat_period);
        const hat_t = t - @as(f32, @floatFromInt(hat_idx)) * hat_period;
        const hat_accent: f32 = if ((hat_idx & 1) == 0) 0.13 else 0.07;
        const hat = noise * @exp(-hat_t * 65.0) * hat_accent;
        const hat_l = hat * (if ((hat_idx & 1) == 0) @as(f32, 0.85) else @as(f32, 0.45));
        const hat_r = hat * (if ((hat_idx & 1) == 0) @as(f32, 0.45) else @as(f32, 0.85));

        // 4. Warm FM-tinged Cmaj9 electric piano chord with subtle stereo spread
        const chord_env = @min(@as(f32, 1.0), t * 60.0) * @exp(-t * 1.4) * @min(@as(f32, 1.0), (1.0 - t) * 40.0);
        var cl: f32 = 0.0;
        var cr: f32 = 0.0;
        const mod_depth = 0.9 * @exp(-t * 4.5);
        for (0..chord_hz.len) |n| {
            chord_ph[n] += two_pi * chord_hz[n] / fs;
            const mod = @sin(chord_ph[n] * 2.0) * mod_depth;
            const note_sig = @sin(chord_ph[n] + mod) * 0.11 * chord_env;
            const p = chord_pan[n];
            cl += note_sig * (0.5 - 0.35 * p);
            cr += note_sig * (0.5 + 0.35 * p);
        }

        // 5. Warm sub-bass C2 (65.41 Hz)
        bass_ph += two_pi * 65.41 / fs;
        const bass_env = @min(@as(f32, 1.0), t * 50.0) * @exp(-t * 2.0) * @min(@as(f32, 1.0), (1.0 - t) * 40.0);
        const bass = (@sin(bass_ph) + 0.25 * @sin(bass_ph * 2.0)) * 0.18 * bass_env;

        // Soft-clip stereo bus cleanly into [-1, 1]
        const raw_l = kick + snare * 0.95 + hat_l + cl + bass;
        const raw_r = kick + snare * 1.05 + hat_r + cr + bass;
        const out_l = raw_l / (1.0 + 0.35 * @abs(raw_l));
        const out_r = raw_r / (1.0 + 0.35 * @abs(raw_r));

        const base_off = 44 + i * 4;
        writeI16Le(out_buf, base_off, floatToI16(out_l));
        writeI16Le(out_buf, base_off + 2, floatToI16(out_r));
    }

    return total_bytes;
}

// =========================================================================
// Zig Native Unit Tests for audio_codec.zig
// =========================================================================

fn buildTestWav(
    out_buf: []u8,
    format: WavFormat,
    channels: u16,
    sample_rate: u32,
    bits_per_sample: u16,
    samples: []const f32,
    insert_junk_chunk: bool,
) usize {
    const bps: usize = bits_per_sample / 8;
    const data_bytes: u32 = @intCast(samples.len * bps);
    const junk_chunk_total: u32 = if (insert_junk_chunk) 8 + 14 else 0; // "JUNK" + 14 bytes
    const fact_chunk_total: u32 = if (format == .ieee_float) 8 + 4 else 0;
    const riff_size: u32 = 4 + (8 + 16) + junk_chunk_total + fact_chunk_total + (8 + data_bytes);
    const block_align: u16 = channels * @as(u16, @intCast(bps));
    const byte_rate: u32 = sample_rate * @as(u32, block_align);

    var off: usize = 0;
    @memcpy(out_buf[off..][0..4], "RIFF");
    off += 4;
    writeU32Le(out_buf, off, riff_size);
    off += 4;
    @memcpy(out_buf[off..][0..4], "WAVE");
    off += 4;

    if (insert_junk_chunk) {
        @memcpy(out_buf[off..][0..4], "JUNK");
        off += 4;
        writeU32Le(out_buf, off, 14);
        off += 4;
        @memset(out_buf[off..][0..14], 0xAA);
        off += 14;
    }

    @memcpy(out_buf[off..][0..4], "fmt ");
    off += 4;
    writeU32Le(out_buf, off, 16);
    off += 4;
    writeU16Le(out_buf, off, @intFromEnum(format));
    off += 2;
    writeU16Le(out_buf, off, channels);
    off += 2;
    writeU32Le(out_buf, off, sample_rate);
    off += 4;
    writeU32Le(out_buf, off, byte_rate);
    off += 4;
    writeU16Le(out_buf, off, block_align);
    off += 2;
    writeU16Le(out_buf, off, bits_per_sample);
    off += 2;

    if (format == .ieee_float) {
        @memcpy(out_buf[off..][0..4], "fact");
        off += 4;
        writeU32Le(out_buf, off, 4);
        off += 4;
        writeU32Le(out_buf, off, @intCast(samples.len / channels));
        off += 4;
    }

    @memcpy(out_buf[off..][0..4], "data");
    off += 4;
    writeU32Le(out_buf, off, data_bytes);
    off += 4;

    for (samples) |s| {
        const c = sanitizeSample(s);
        switch (format) {
            .pcm => switch (bits_per_sample) {
                8 => {
                    const u: u8 = @intFromFloat(@min(@as(f32, 255.0), @max(@as(f32, 0.0), @round(c * 127.0 + 128.0))));
                    out_buf[off] = u;
                    off += 1;
                },
                16 => {
                    writeI16Le(out_buf, off, floatToI16(c));
                    off += 2;
                },
                24 => {
                    const v: i32 = @intFromFloat(@round(c * 8388607.0));
                    const uv: u32 = @bitCast(v);
                    out_buf[off] = @truncate(uv);
                    out_buf[off + 1] = @truncate(uv >> 8);
                    out_buf[off + 2] = @truncate(uv >> 16);
                    off += 3;
                },
                32 => {
                    const v: i32 = @intFromFloat(@round(@as(f64, c) * 2147483647.0));
                    std.mem.writeInt(i32, out_buf[off..][0..4], v, .little);
                    off += 4;
                },
                else => unreachable,
            },
            .ieee_float => {
                writeU32Le(out_buf, off, @bitCast(c));
                off += 4;
            },
        }
    }
    return off;
}

test "WAV codec roundtrip across 8/16/24/32 PCM and 32-bit IEEE float (mono & stereo) + JUNK/fact skipping" {
    const N = 64;
    var src_mono: [N]f32 = undefined;
    var src_stereo: [N * 2]f32 = undefined;
    for (0..N) |i| {
        const t = @as(f32, @floatFromInt(i)) / 64.0;
        src_mono[i] = 0.75 * @sin(2.0 * math.pi * 3.0 * t);
        src_stereo[i * 2] = 0.8 * @sin(2.0 * math.pi * 2.0 * t);
        src_stereo[i * 2 + 1] = -0.6 * @cos(2.0 * math.pi * 5.0 * t);
    }

    var wav_buf: [4096]u8 = undefined;
    var dec_buf: [N * 2]f32 = undefined;

    const specs = [_]struct { fmt: WavFormat, bits: u16, tol: f32 }{
        .{ .fmt = .pcm, .bits = 8, .tol = 0.02 },
        .{ .fmt = .pcm, .bits = 16, .tol = 1.0e-3 },
        .{ .fmt = .pcm, .bits = 24, .tol = 1.0e-5 },
        .{ .fmt = .pcm, .bits = 32, .tol = 1.0e-6 },
        .{ .fmt = .ieee_float, .bits = 32, .tol = 1.0e-6 },
    };

    for (specs) |sp| {
        // Mono with JUNK chunk
        const mlen = buildTestWav(&wav_buf, sp.fmt, 1, 48000, sp.bits, &src_mono, true);
        const mdec = try decodeWav(wav_buf[0..mlen], &dec_buf);
        try std.testing.expectEqual(@as(u32, N), mdec.frames);
        try std.testing.expectEqual(@as(u16, 1), mdec.channels);
        try std.testing.expectEqual(@as(u32, 48000), mdec.sample_rate);
        for (0..N) |i| {
            try std.testing.expectApproxEqAbs(src_mono[i], dec_buf[i], sp.tol);
        }

        // Stereo with JUNK chunk
        const slen = buildTestWav(&wav_buf, sp.fmt, 2, 44100, sp.bits, &src_stereo, true);
        const sdec = try decodeWav(wav_buf[0..slen], &dec_buf);
        try std.testing.expectEqual(@as(u32, N), sdec.frames);
        try std.testing.expectEqual(@as(u16, 2), sdec.channels);
        try std.testing.expectEqual(@as(u32, 44100), sdec.sample_rate);
        for (0..N * 2) |i| {
            try std.testing.expectApproxEqAbs(src_stereo[i], dec_buf[i], sp.tol);
        }
    }

    // encodeWav16 roundtrip
    const enc_len = try encodeWav16(&src_stereo, N, 2, 48000, &wav_buf);
    try std.testing.expectEqual(@as(usize, 44 + N * 4), enc_len);
    const enc_dec = try decodeWav(wav_buf[0..enc_len], &dec_buf);
    try std.testing.expectEqual(@as(u32, N), enc_dec.frames);
    for (0..N * 2) |i| {
        try std.testing.expectApproxEqAbs(src_stereo[i], dec_buf[i], 1.0e-3);
    }
}

test "WAV codec rejects corrupt, truncated, overflowing, and unsupported headers gracefully" {
    var out: [64]f32 = undefined;

    // Empty & too short
    try std.testing.expectError(error.Truncated, decodeWav(&.{}, &out));
    try std.testing.expectError(error.Truncated, decodeWav("RIFF1234", &out));

    // Bad magic
    try std.testing.expectError(error.InvalidHeader, decodeWav("XXXX\x04\x00\x00\x00WAVE", &out));
    try std.testing.expectError(error.InvalidHeader, decodeWav("RIFF\x04\x00\x00\x00AVI ", &out));

    // Overflowing chunk size (0xFFFFFFFF)
    var malicious: [64]u8 = @splat(0);
    @memcpy(malicious[0..4], "RIFF");
    writeU32Le(&malicious, 4, 56);
    @memcpy(malicious[8..12], "WAVE");
    @memcpy(malicious[12..16], "JUNK");
    writeU32Le(&malicious, 16, 0xFFFFFFFF);
    try std.testing.expectError(error.Truncated, decodeWav(&malicious, &out));

    // Truncated valid WAV
    var good: [256]u8 = undefined;
    const pcm = [_]f32{ 0.1, -0.2, 0.3, -0.4 };
    const glen = try encodeWav16(&pcm, 2, 2, 48000, &good);
    try std.testing.expectError(error.Truncated, decodeWav(good[0 .. glen - 2], &out));

    // Buffer too small
    var tiny: [2]f32 = undefined;
    try std.testing.expectError(error.BufferTooSmall, decodeWav(good[0..glen], &tiny));

    // Unsupported format (ADPCM = 2)
    var bad_fmt = good;
    writeU16Le(&bad_fmt, 20, 2);
    try std.testing.expectError(error.UnsupportedFormat, decodeWav(bad_fmt[0..glen], &out));

    // Unsupported channels (6ch surround)
    var bad_ch = good;
    writeU16Le(&bad_ch, 22, 6);
    try std.testing.expectError(error.UnsupportedChannels, decodeWav(bad_ch[0..glen], &out));
}

test "4-point Hermite cubic resampler to 48kHz preserves sine frequency and phase accuracy" {
    const in_rate: u32 = 24000;
    const in_frames: u32 = 240; // 10ms
    const freq: f32 = 440.0;
    var in_mono: [in_frames]f32 = undefined;
    for (0..in_frames) |i| {
        in_mono[i] = 0.8 * @sin(2.0 * math.pi * freq * (@as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(in_rate))));
    }

    var out_mono: [600]f32 = undefined;
    const out_n = try resampleTo48k(&in_mono, in_frames, 1, in_rate, &out_mono);
    try std.testing.expectEqual(@as(u32, 480), out_n);

    // Interior samples should closely match analytic 48kHz sine wave
    for (8..out_n - 8) |i| {
        const expected = 0.8 * @sin(2.0 * math.pi * freq * (@as(f32, @floatFromInt(i)) / 48000.0));
        try std.testing.expectApproxEqAbs(expected, out_mono[i], 0.01);
    }

    // Downsample from 96kHz -> 48kHz stereo
    var in_96: [192 * 2]f32 = undefined;
    for (0..192) |i| {
        const t = @as(f32, @floatFromInt(i)) / 96000.0;
        in_96[i * 2] = 0.5 * @sin(2.0 * math.pi * 1000.0 * t);
        in_96[i * 2 + 1] = 0.5 * @cos(2.0 * math.pi * 1000.0 * t);
    }
    var out_48: [128 * 2]f32 = undefined;
    const down_n = try resampleTo48k(&in_96, 192, 2, 96000, &out_48);
    try std.testing.expectEqual(@as(u32, 96), down_n);
    for (4..down_n - 4) |i| {
        const t = @as(f32, @floatFromInt(i)) / 48000.0;
        try std.testing.expectApproxEqAbs(0.5 * @sin(2.0 * math.pi * 1000.0 * t), out_48[i * 2], 0.01);
        try std.testing.expectApproxEqAbs(0.5 * @cos(2.0 * math.pi * 1000.0 * t), out_48[i * 2 + 1], 0.01);
    }
}

test "Demo WAV generator produces valid audible stereo 48kHz WAV" {
    const allocator = std.testing.allocator;
    const buf = try allocator.alloc(u8, DEMO_WAV_BYTES);
    defer allocator.free(buf);

    const written = try generateDemoWav(buf);
    try std.testing.expectEqual(DEMO_WAV_BYTES, written);

    const info = try parseWavHeader(buf[0..written]);
    try std.testing.expectEqual(WavFormat.pcm, info.format);
    try std.testing.expectEqual(@as(u16, 2), info.channels);
    try std.testing.expectEqual(@as(u32, 48000), info.sample_rate);
    try std.testing.expectEqual(@as(u16, 16), info.bits_per_sample);
    try std.testing.expectEqual(DEMO_WAV_FRAMES, info.num_frames);

    var peak_l: f32 = 0.0;
    var peak_r: f32 = 0.0;
    for (0..info.num_frames) |f| {
        const sl = readWavSample(buf, info, f, 0);
        const sr = readWavSample(buf, info, f, 1);
        try std.testing.expect(math.isFinite(sl) and math.isFinite(sr));
        peak_l = @max(peak_l, @abs(sl));
        peak_r = @max(peak_r, @abs(sr));
    }
    try std.testing.expect(peak_l > 0.3 and peak_r > 0.3);
}

test "Regression: WAVE_FORMAT_EXTENSIBLE GUID tail validation, resampler tail clamp & readWavSample bounds" {
    // 1. Valid vs bogus WAVE_FORMAT_EXTENSIBLE 16-byte GUID tail
    var wav_ext: [80]u8 = @splat(0);
    @memcpy(wav_ext[0..4], "RIFF");
    writeU32Le(&wav_ext, 4, 64); // 8 + 64 == 72 total bytes
    @memcpy(wav_ext[8..12], "WAVE");
    @memcpy(wav_ext[12..16], "fmt ");
    writeU32Le(&wav_ext, 16, 40); // extensible fmt chunk
    writeU16Le(&wav_ext, 20, 0xFFFE); // WAVE_FORMAT_EXTENSIBLE
    writeU16Le(&wav_ext, 22, 1); // mono
    writeU32Le(&wav_ext, 24, 48000);
    writeU32Le(&wav_ext, 28, 96000);
    writeU16Le(&wav_ext, 32, 2); // block_align
    writeU16Le(&wav_ext, 34, 16); // bits_per_sample
    writeU16Le(&wav_ext, 36, 22); // cbSize
    writeU16Le(&wav_ext, 38, 16); // valid bits
    // SubFormat GUID at offset 44..60: KSDATAFORMAT_SUBTYPE_PCM
    writeU16Le(&wav_ext, 44, 1);
    const pcm_guid_tail = [14]u8{ 0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71 };
    @memcpy(wav_ext[46..60], &pcm_guid_tail);
    @memcpy(wav_ext[60..64], "data");
    writeU32Le(&wav_ext, 64, 4);
    writeI16Le(&wav_ext, 68, 16384);
    writeI16Le(&wav_ext, 70, -16384);

    const ok_info = try parseWavHeader(wav_ext[0..72]);
    try std.testing.expectEqual(WavFormat.pcm, ok_info.format);
    try std.testing.expectEqual(@as(u32, 2), ok_info.num_frames);

    // Corrupt a single byte in the 14-byte GUID tail -> must reject!
    var bad_ext = wav_ext;
    bad_ext[59] ^= 0xFF;
    try std.testing.expectError(error.UnsupportedFormat, parseWavHeader(bad_ext[0..72]));

    // 2. readWavSample bounds guard on out-of-range frame/channel/truncated slice
    try std.testing.expectEqual(@as(f32, 0.0), readWavSample(wav_ext[0..72], ok_info, 999, 0));
    try std.testing.expectEqual(@as(f32, 0.0), readWavSample(wav_ext[0..72], ok_info, 0, 5));
    try std.testing.expectEqual(@as(f32, 0.0), readWavSample(wav_ext[0..69], ok_info, 0, 0));

    // 3. End-of-buffer resample Hermite clamp: upsampling a linear ramp 24kHz -> 48kHz stays bounded by end sample
    const ramp = [_]f32{ 0.0, 0.25, 0.5, 0.75, 1.0 };
    var out_l: [16]f32 = undefined;
    var out_r: [16]f32 = undefined;
    const rn = try resampleInterleavedToPlanar48k(&ramp, 5, 1, 24000, &out_l, &out_r);
    try std.testing.expectEqual(@as(u32, 10), rn);
    // Final resampled sample must equal exact final input (1.0), never overshoot!
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), out_l[rn - 1], 1e-4);
    for (out_l[0..rn]) |s| {
        try std.testing.expect(s >= -0.05 and s <= 1.05);
    }
}
