#ifndef MF_AUDIO_H
#define MF_AUDIO_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    MF_SFX_TACTILE = 0,
    MF_SFX_CLICKY,
    MF_SFX_LINEAR,
    MF_SFX_UI_TICK,
    MF_SFX_TOGGLE_ON,
    MF_SFX_TOGGLE_OFF,
    MF_SFX_ERROR_THUD,
    MF_SFX_SUCCESS_CHIME,
    MF_SFX_SWOOSH
} MfSfxPreset;

typedef enum {
    MF_WAVE_SINE = 0,
    MF_WAVE_TRIANGLE = 1,
    MF_WAVE_SAW = 2,
    MF_WAVE_SQUARE = 3
} MfWaveKind;

typedef enum {
    MF_AUDIO_BUS_MASTER = 0,
    MF_AUDIO_BUS_MUSIC  = 1,
    MF_AUDIO_BUS_SFX    = 2,
    MF_AUDIO_BUS_VOICE  = 3
} MfAudioBus;

typedef struct {
    uint32_t index;
    uint32_t gen;
} MfSampleHandle;

#define MF_AUDIO_SCOPE_LEN          256
#define MF_AUDIO_MAX_SAMPLES        32
#define MF_AUDIO_SAMPLE_POOL_FRAMES (48000 * 16)
#define MF_AUDIO_STREAM_RING_FRAMES 32768
#define MF_AUDIO_BUS_COUNT          4

/* Lifecycle (macOS CoreAudio AudioUnit; safe no-op if audio hardware unavailable) */
bool mf_audio_init(void);
void mf_audio_shutdown(void);
float mf_audio_get_latency_ms(void);
void mf_audio_set_master_gain(float gain_0_to_1);
void mf_audio_set_muted(bool muted);
bool mf_audio_is_muted(void);

/* Procedural zero-latency sound triggers (stereo_pan in [-1.0, +1.0], pitch_scale e.g. 1.0)
 * Routed to MF_AUDIO_BUS_SFX by default. */
void mf_audio_play(MfSfxPreset preset, float pitch_scale, float stereo_pan);
void mf_audio_play_tone(float freq_start, float freq_end, float duration_sec,
                        float gain, float stereo_pan, float delay_sec);

/* Musical polyphonic MIDI note + ADSR synthesizer with optional 2-pole SVF lowpass.
 * Routed to MF_AUDIO_BUS_MUSIC by default.
 * midi_note: 0..127 (A4 = 69 -> 440.0 Hz, clamped safely).
 * cutoff_hz: <= 0 disables lowpass filter (bypass); > 0 sets 2-pole Butterworth SVF cutoff.
 * hold_sec:  gate duration before release stage begins. */
float mf_audio_midi_to_hz(int midi_note);
void mf_audio_play_note(int midi_note, MfWaveKind wave,
                        float attack_sec, float decay_sec, float sustain_level, float release_sec,
                        float hold_sec, float gain, float stereo_pan, float cutoff_hz);

/* Expressive musical instruments (routed to MF_AUDIO_BUS_MUSIC, zero-alloc on RT thread):
 * - Karplus-Strong physical plucked string (acoustic guitar / harp, up to 4 simultaneous strings)
 * - 2-Operator FM synth (Rhodes electric piano, DX7 bells, synth bass)
 * - 3-Oscillator detuned stereo supersaw pad with dual-channel Cytomic SVF lowpass */
void mf_audio_play_pluck(float midi_note, float damping, float brightness,
                         float pan, float gain);
void mf_audio_play_fm(float midi_note, float mod_ratio, float mod_index,
                      float decay_s, float pan, float gain);
void mf_audio_play_pad(float midi_note, float detune_cents, float cutoff_hz,
                       float attack_s, float release_s, float pan, float gain);

/* Leak-proof generational SampleBank (32 slots, bounded static 16s @ 48kHz stereo pool).
 * Supports 8/16/24/32-bit PCM & 32-bit IEEE float WAV (mono/stereo) with automatic
 * 4-point Hermite cubic resampling to 48kHz. Invalid handle is {0, 0}. */
MfSampleHandle mf_audio_sample_load_wav(const uint8_t *wav_bytes, size_t wav_len);
MfSampleHandle mf_audio_sample_load_pcm(const float *interleaved, uint32_t frames,
                                        uint32_t channels, uint32_t sample_rate);
void mf_audio_sample_release(MfSampleHandle h);
bool mf_audio_sample_is_valid(MfSampleHandle h);
void mf_audio_sample_play(MfSampleHandle h, MfAudioBus bus, float gain,
                          float pan, float rate, bool loop);
bool mf_audio_sample_info(MfSampleHandle h, uint32_t *out_frames, uint32_t *out_channels);
uint32_t mf_audio_sample_pool_free_frames(void);

static inline MfSampleHandle mf_audio_sample_invalid(void) {
    MfSampleHandle h = { 0u, 0u };
    return h;
}

static inline bool mf_audio_sample_handle_is_null(MfSampleHandle h) {
    return h.gen == 0u;
}

/* Generates a rich stereo 48kHz 16-bit drum + Cmaj9 chord loop WAV in memory (zero heap alloc).
 * Pass out_buf == NULL to query the exact required byte size via *out_len. */
bool mf_audio_generate_demo_wav(uint8_t *out_buf, size_t cap, size_t *out_len);

/* 4-Bus mixing console (MASTER, MUSIC, SFX, VOICE) with lock-free controls & live metering.
 * gain clamped to [0, 2], pan clamped to [-1, +1]. Any output pointer in meter may be NULL. */
void mf_audio_bus_set(MfAudioBus bus, float gain, float pan, bool mute);
void mf_audio_bus_meter(MfAudioBus bus, float *out_peak_l, float *out_peak_r,
                        float *out_rms_l, float *out_rms_r);

/* Studio Real-Time Effects Rack (zero-alloc, denormal-safe, zero CPU cost when bypassed):
 * - 3-Band RBJ Stereo EQ: 120Hz low-shelf, 1kHz peaking, 6kHz high-shelf (clamped [-12, +12] dB)
 * - Stereo Ping-Pong Delay: 500ms max @ 48kHz (feedback <= 0.85, wet in [0, 1])
 * - Freeverb/Schroeder Stereo Reverb: 4 damped combs + 2 allpass diffusers/ch (zero cost wet <= 0.0001)
 * - Soft-Knee Dynamics Compressor / Limiter: smooth linked envelope follower + fastTanh ceiling */
void mf_audio_set_eq(float low_db, float mid_db, float high_db);
void mf_audio_set_delay(float delay_ms, float feedback, float wet);
void mf_audio_set_reverb(float room_size, float damping, float wet);
void mf_audio_set_compressor(float threshold_db, float ratio, float attack_ms,
                             float release_ms, float makeup_db);

/* Lock-free stereo SPSC streaming PCM ring (32768 stereo frames ~682ms @ 48kHz).
 * Routed to MF_AUDIO_BUS_MUSIC (default) or MF_AUDIO_BUS_VOICE with 32-sample anti-click underrun fade. */
uint32_t mf_audio_stream_push(const float *interleaved_stereo, uint32_t frames);
uint32_t mf_audio_stream_queued_frames(void);
void mf_audio_stream_clear(void);
void mf_audio_stream_set_bus(MfAudioBus bus);

/* Lock-free real-time oscilloscope & stereo VU meter tap (safe at 120Hz on UI thread).
 * Writes up to min(max_n, MF_AUDIO_SCOPE_LEN) chronological mono samples into out_samples
 * and returns the number of samples written. Any output pointer may be NULL. */
uint32_t mf_audio_read_scope(float *out_samples, uint32_t max_n,
                             float *out_peak_l, float *out_peak_r);
uint32_t mf_audio_read_scope_stereo(float *out_l, float *out_r, uint32_t max_n,
                                    float *out_peak_l, float *out_peak_r);

/* Offline DSP render helper (used for headless unit testing & waveform synthesis) */
void mf_audio_render_offline(float *out_l, float *out_r, uint32_t frames);
void mf_audio_reset_voices(void);

#ifdef __cplusplus
}
#endif

#endif /* MF_AUDIO_H */
