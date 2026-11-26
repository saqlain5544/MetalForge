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

/* Offline DSP render helper (used for headless unit testing & waveform synthesis) */
void mf_audio_render_offline(float *out_l, float *out_r, uint32_t frames);
void mf_audio_reset_voices(void);

#ifdef __cplusplus
}
#endif

#endif /* MF_AUDIO_H */
