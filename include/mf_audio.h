#ifndef MF_AUDIO_H
#define MF_AUDIO_H

#include <stdbool.h>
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

#define MF_AUDIO_SCOPE_LEN 256

/* Lifecycle (macOS CoreAudio AudioUnit; safe no-op if audio hardware unavailable) */
bool mf_audio_init(void);
void mf_audio_shutdown(void);
void mf_audio_set_master_gain(float gain_0_to_1);
void mf_audio_set_muted(bool muted);
bool mf_audio_is_muted(void);

/* Procedural zero-latency sound triggers (stereo_pan in [-1.0, +1.0], pitch_scale e.g. 1.0) */
void mf_audio_play(MfSfxPreset preset, float pitch_scale, float stereo_pan);
void mf_audio_play_tone(float freq_start, float freq_end, float duration_sec,
                        float gain, float stereo_pan, float delay_sec);

/* Musical polyphonic MIDI note + ADSR synthesizer with optional 2-pole SVF lowpass.
 * midi_note: 0..127 (A4 = 69 -> 440.0 Hz, clamped safely).
 * cutoff_hz: <= 0 disables lowpass filter (bypass); > 0 sets 2-pole Butterworth SVF cutoff.
 * hold_sec:  gate duration before release stage begins. */
float mf_audio_midi_to_hz(int midi_note);
void mf_audio_play_note(int midi_note, MfWaveKind wave,
                        float attack_sec, float decay_sec, float sustain_level, float release_sec,
                        float hold_sec, float gain, float stereo_pan, float cutoff_hz);

/* Zero-allocation stereo ping-pong delay FX (500ms max @ 48kHz).
 * delay_ms clamped to [1, 500], feedback clamped to [0, 0.85], wet clamped to [0, 1].
 * Zero CPU cost when wet == 0. */
void mf_audio_set_delay(float delay_ms, float feedback, float wet);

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
