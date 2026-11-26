#include "mf_audio.h"
#include <math.h>
#include <stdio.h>

static int g_pass = 0;
#define CHECK(cond, msg) do { if (!(cond)) { fprintf(stderr, "FAIL: %s (%s:%d)\n", msg, __FILE__, __LINE__); return 1; } g_pass++; } while (0)

int main(void) {
    float bufL[2048], bufR[2048];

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

    /* 3. Voice-stealing stress test (40 rapid voices > 16 max voices) */
    mf_audio_reset_voices();
    for (int k = 0; k < 40; k++) {
        mf_audio_play(MF_SFX_CLICKY, 0.8f + 0.02f * (float)k, (float)(k % 3 - 1));
    }
    mf_audio_render_offline(bufL, bufR, 2048);
    for (int i = 0; i < 2048; i++) {
        CHECK(isfinite(bufL[i]) && fabsf(bufL[i]) <= 1.0f, "voice stealing stays finite and soft-clipped");
    }

    /* 4. Mute enforces exact silence */
    mf_audio_set_muted(true);
    mf_audio_play(MF_SFX_SUCCESS_CHIME, 1.0f, 0.0f);
    mf_audio_render_offline(bufL, bufR, 512);
    float maxM = 0.0f;
    for (int i = 0; i < 512; i++) if (fabsf(bufL[i]) > maxM) maxM = fabsf(bufL[i]);
    CHECK(maxM == 0.0f, "muted output is exact zero");

    printf("test_audio: %d checks PASSED\n", g_pass);
    return 0;
}
