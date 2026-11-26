#include "mf_audio.h"
#include <math.h>
#include <stdio.h>

static int g_pass = 0;
#define CHECK(cond, msg) do { if (!(cond)) { fprintf(stderr, "FAIL: %s (%s:%d)\n", msg, __FILE__, __LINE__); return 1; } g_pass++; } while (0)

int main(void) {
    float bufL[2048], bufR[2048];
    mf_audio_set_delay(0.0f, 0.0f, 0.0f);

    /* 1. Every preset generates finite, non-zero bounded audio */
    for (int p = MF_SFX_TACTILE; p <= MF_SFX_SWOOSH; p++) {
        mf_audio_reset_voices();
        mf_audio_set_muted(false);
        mf_audio_set_master_gain(0.85f);
        mf_audio_play((MfSfxPreset)p, 1.0f, 0.0f);
        mf_audio_render_offline(bufL, bufR, 2048);

        float peak = 0.0f;
        for (int i = 0; i < 2048; i++) {
            CHECK(isfinite(bufL[i]) && isfinite(bufR[i]), "audio samples finite");
            CHECK(fabsf(bufL[i]) <= 1.0f && fabsf(bufR[i]) <= 1.0f, "limiter keeps samples in [-1, 1]");
            if (fabsf(bufL[i]) > peak) peak = fabsf(bufL[i]);
        }
        CHECK(peak > 0.005f, "preset produces audible signal");
    }

    /* 2. Stereo pan left vs right energy test */
    mf_audio_reset_voices();
    mf_audio_play_tone(440.0f, 440.0f, 0.08f, 0.3f, -1.0f, 0.0f);
    mf_audio_render_offline(bufL, bufR, 1024);
    float eL = 0.0f, eR = 0.0f;
    for (int i = 0; i < 1024; i++) { eL += bufL[i] * bufL[i]; eR += bufR[i] * bufR[i]; }
    CHECK(eL > 0.05f && eR < 1e-4f, "hard-left pan puts energy in left channel");

    /* 3. Lock-free oscilloscope & stereo VU meter tap */
    float scope[MF_AUDIO_SCOPE_LEN];
    float peakL = 0.0f, peakR = 0.0f;
    uint32_t sn = mf_audio_read_scope(scope, MF_AUDIO_SCOPE_LEN, &peakL, &peakR);
    CHECK(sn == MF_AUDIO_SCOPE_LEN, "scope returns full 256-sample ring");
    CHECK(peakL > 0.1f && peakR < 1e-3f, "VU meter reflects hard-left stereo balance");
    for (uint32_t i = 0; i < sn; i++) {
        float expected = 0.5f * (bufL[1024 - sn + i] + bufR[1024 - sn + i]);
        CHECK(fabsf(scope[i] - expected) < 1e-4f, "scope samples match chronological tail");
    }

    float scL[64], scR[64];
    uint32_t sns = mf_audio_read_scope_stereo(scL, scR, 64, NULL, NULL);
    CHECK(sns == 64 && fabsf(scL[63] - bufL[1023]) < 1e-5f, "stereo scope tap matches tail");

    /* 4. MIDI note Hz & polyphonic ADSR synth + 2-pole SVF lowpass */
    CHECK(fabsf(mf_audio_midi_to_hz(69) - 440.0f) < 1e-3f, "MIDI A4 == 440Hz");
    CHECK(fabsf(mf_audio_midi_to_hz(60) - 261.6256f) < 1e-2f, "MIDI C4 == 261.63Hz");
    CHECK(mf_audio_midi_to_hz(-10) == mf_audio_midi_to_hz(0), "MIDI negative clamps to 0");
    CHECK(mf_audio_midi_to_hz(200) == mf_audio_midi_to_hz(127), "MIDI >127 clamps to 127");

    for (int w = MF_WAVE_SINE; w <= MF_WAVE_SQUARE; w++) {
        mf_audio_reset_voices();
        mf_audio_play_note(60, (MfWaveKind)w, 0.005f, 0.02f, 0.6f, 0.02f, 0.04f, 0.35f, 0.0f, 1800.0f);
        mf_audio_render_offline(bufL, bufR, 2048);
        float wp = 0.0f;
        for (int i = 0; i < 2048; i++) {
            CHECK(isfinite(bufL[i]) && fabsf(bufL[i]) <= 1.0f, "synth wave finite and bounded");
            if (fabsf(bufL[i]) > wp) wp = fabsf(bufL[i]);
        }
        CHECK(wp > 0.04f, "synth waveform produces audible output");
    }

    /* 5. Stereo ping-pong delay FX */
    mf_audio_reset_voices();
    mf_audio_set_master_gain(1.0f);
    mf_audio_set_delay(25.0f, 0.99f, 0.6f); /* feedback clamped safely to 0.85 */
    mf_audio_play_tone(660.0f, 660.0f, 0.01f, 0.5f, -1.0f, 0.0f);
    float d1L[1200], d1R[1200], d2L[1200], d2R[1200], d3L[1200], d3R[1200];
    mf_audio_render_offline(d1L, d1R, 1200);
    mf_audio_render_offline(d2L, d2R, 1200);
    mf_audio_render_offline(d3L, d3R, 1200);
    float de1L = 0.0f, de2R = 0.0f, de3L = 0.0f;
    for (int i = 0; i < 1200; i++) {
        CHECK(isfinite(d2R[i]) && isfinite(d3L[i]), "ping-pong delay finite");
        de1L += d1L[i] * d1L[i];
        de2R += d2R[i] * d2R[i];
        de3L += d3L[i] * d3L[i];
    }
    CHECK(de1L > 0.05f && de2R > 0.02f && de3L > 0.01f, "ping-pong bounces L -> R -> L");
    mf_audio_set_delay(0.0f, 0.0f, 0.0f);

    /* 6. Voice-stealing stress test (40 rapid voices > 16 max voices) */
    mf_audio_reset_voices();
    for (int k = 0; k < 40; k++) {
        mf_audio_play(MF_SFX_CLICKY, 0.8f + 0.02f * (float)k, (float)(k % 3 - 1));
    }
    mf_audio_render_offline(bufL, bufR, 2048);
    for (int i = 0; i < 2048; i++) {
        CHECK(isfinite(bufL[i]) && fabsf(bufL[i]) <= 1.0f, "voice stealing stays finite and soft-clipped");
    }

    /* 7. Mute enforces exact silence & zeroes VU meter */
    mf_audio_set_muted(true);
    mf_audio_play(MF_SFX_SUCCESS_CHIME, 1.0f, 0.0f);
    mf_audio_render_offline(bufL, bufR, 512);
    float maxM = 0.0f;
    for (int i = 0; i < 512; i++) if (fabsf(bufL[i]) > maxM) maxM = fabsf(bufL[i]);
    CHECK(maxM == 0.0f, "muted output is exact zero");
    mf_audio_read_scope(NULL, 0, &peakL, &peakR);
    CHECK(peakL == 0.0f && peakR == 0.0f, "muted VU peaks are zero");

    printf("test_audio: %d checks PASSED\n", g_pass);
    return 0;
}
