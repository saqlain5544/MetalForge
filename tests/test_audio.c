#include "mf_audio.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

static int g_pass = 0;
#define CHECK(cond, msg) do { if (!(cond)) { fprintf(stderr, "FAIL: %s (%s:%d)\n", msg, __FILE__, __LINE__); return 1; } g_pass++; } while (0)

static void reset_all_buses_and_fx(void) {
    mf_audio_bus_set(MF_AUDIO_BUS_MASTER, 1.0f, 0.0f, false);
    mf_audio_bus_set(MF_AUDIO_BUS_MUSIC,  1.0f, 0.0f, false);
    mf_audio_bus_set(MF_AUDIO_BUS_SFX,    1.0f, 0.0f, false);
    mf_audio_bus_set(MF_AUDIO_BUS_VOICE,  1.0f, 0.0f, false);
    mf_audio_set_eq(0.0f, 0.0f, 0.0f);
    mf_audio_set_delay(0.0f, 0.0f, 0.0f);
    mf_audio_set_reverb(0.0f, 0.5f, 0.0f);
    mf_audio_set_compressor(0.0f, 1.0f, 5.0f, 80.0f, 0.0f);
    mf_audio_stream_clear();
    mf_audio_stream_set_bus(MF_AUDIO_BUS_MUSIC);
    mf_audio_set_muted(false);
    mf_audio_set_master_gain(0.85f);
    mf_audio_reset_voices();
}

int main(void) {
    float bufL[2048], bufR[2048];
    reset_all_buses_and_fx();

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

    /* 6. Voice-stealing stress test (40 rapid voices > 32 max voices) */
    mf_audio_reset_voices();
    for (int k = 0; k < 40; k++) {
        mf_audio_play(MF_SFX_CLICKY, 0.8f + 0.02f * (float)k, (float)(k % 3 - 1));
    }
    mf_audio_render_offline(bufL, bufR, 2048);
    for (int i = 0; i < 2048; i++) {
        CHECK(isfinite(bufL[i]) && fabsf(bufL[i]) <= 1.0f, "voice stealing stays finite and soft-clipped");
    }

    /* 7. Demo WAV generator + Generational SampleBank (load, info, play, pitch, release, stale UAF guard) */
    reset_all_buses_and_fx();
    size_t demo_req = 0;
    CHECK(!mf_audio_generate_demo_wav(NULL, 0, &demo_req), "NULL demo wav query returns false");
    CHECK(demo_req > 44, "demo wav reports required byte size");
    uint8_t *demo_wav = (uint8_t *)malloc(demo_req);
    CHECK(demo_wav != NULL, "alloc demo wav buffer");
    size_t demo_written = 0;
    CHECK(mf_audio_generate_demo_wav(demo_wav, demo_req, &demo_written), "demo wav generated");
    CHECK(demo_written == demo_req, "demo wav byte count matches");

    MfSampleHandle sh = mf_audio_sample_load_wav(demo_wav, demo_written);
    CHECK(mf_audio_sample_is_valid(sh), "demo wav loads into generational SampleBank");
    uint32_t s_frames = 0, s_ch = 0;
    CHECK(mf_audio_sample_info(sh, &s_frames, &s_ch), "sample_info succeeds on live handle");
    CHECK(s_frames == 48000 && s_ch == 2, "demo wav is 48000 frames stereo");

    /* Corrupt WAV returns invalid {0, 0} handle */
    uint8_t corrupt_wav[16] = { 'B', 'A', 'D', '!', 0, 0, 0, 0, 'N', 'O', 'P', 'E', 1, 2, 3, 4 };
    MfSampleHandle bad_h = mf_audio_sample_load_wav(corrupt_wav, sizeof(corrupt_wav));
    CHECK(bad_h.index == 0 && bad_h.gen == 0 && !mf_audio_sample_is_valid(bad_h), "corrupt WAV rejected");

    /* Play sample at 1.25x pitch on MUSIC bus with looping */
    mf_audio_sample_play(sh, MF_AUDIO_BUS_MUSIC, 0.9f, 0.0f, 1.25f, true);
    mf_audio_render_offline(bufL, bufR, 2048);
    float spk = 0.0f;
    for (int i = 0; i < 2048; i++) {
        CHECK(isfinite(bufL[i]) && isfinite(bufR[i]), "sample playback finite");
        if (fabsf(bufL[i]) > spk) spk = fabsf(bufL[i]);
    }
    CHECK(spk > 0.1f, "loaded demo WAV sample produces audible audio");

    /* Release sample -> active voice stops & handle becomes stale */
    mf_audio_sample_release(sh);
    CHECK(!mf_audio_sample_is_valid(sh), "released sample handle invalidated");
    mf_audio_render_offline(bufL, bufR, 512);
    float after_rel_pk = 0.0f;
    for (int i = 0; i < 512; i++) if (fabsf(bufL[i]) > after_rel_pk) after_rel_pk = fabsf(bufL[i]);
    CHECK(after_rel_pk == 0.0f, "released sample stops looping voice cleanly");

    /* Reload PCM into same slot -> generation bumps, stale handle cannot release new sample */
    float pcm_test[512 * 2];
    for (int i = 0; i < 512; i++) {
        pcm_test[i * 2]     = 0.6f * sinf((float)i * 0.1f);
        pcm_test[i * 2 + 1] = 0.6f * cosf((float)i * 0.1f);
    }
    MfSampleHandle sh2 = mf_audio_sample_load_pcm(pcm_test, 512, 2, 24000);
    CHECK(mf_audio_sample_is_valid(sh2) && sh2.gen != sh.gen, "PCM load bumps generation");
    mf_audio_sample_release(sh); /* stale release must be no-op */
    CHECK(mf_audio_sample_is_valid(sh2), "stale release does not affect new generation");
    CHECK(mf_audio_sample_info(sh2, &s_frames, &s_ch) && s_frames == 1024 && s_ch == 2,
          "24kHz PCM resampled to 48kHz (512 -> 1024 frames)");
    mf_audio_sample_release(sh2);
    free(demo_wav);

    /* 8. 4-Bus Mixing Console: gain, pan, mute & live peak/RMS metering */
    reset_all_buses_and_fx();
    mf_audio_set_master_gain(1.0f);
    mf_audio_play(MF_SFX_CLICKY, 1.0f, 0.0f);
    mf_audio_play_note(60, MF_WAVE_SINE, 0.002f, 0.01f, 0.9f, 0.02f, 0.08f, 0.5f, 0.0f, 0.0f);
    mf_audio_render_offline(bufL, bufR, 1024);
    float mPL = 0, mPR = 0, mRL = 0, mRR = 0;
    float sPL = 0, sPR = 0, sRL = 0, sRR = 0;
    float vPL = 0;
    mf_audio_bus_meter(MF_AUDIO_BUS_MUSIC, &mPL, &mPR, &mRL, &mRR);
    mf_audio_bus_meter(MF_AUDIO_BUS_SFX,   &sPL, &sPR, &sRL, &sRR);
    mf_audio_bus_meter(MF_AUDIO_BUS_VOICE, &vPL, NULL, NULL, NULL);
    CHECK(mPL > 0.1f && mRL > 0.05f, "MUSIC bus meter reads active note");
    CHECK(sPL > 0.02f && sRL > 0.002f, "SFX bus meter reads active preset");
    CHECK(vPL == 0.0f, "unused VOICE bus meter is zero");

    /* Mute MUSIC bus -> play_note silent */
    mf_audio_reset_voices();
    mf_audio_bus_set(MF_AUDIO_BUS_MUSIC, 1.0f, 0.0f, true);
    mf_audio_play_note(69, MF_WAVE_SINE, 0.002f, 0.01f, 1.0f, 0.01f, 0.05f, 0.6f, 0.0f, 0.0f);
    mf_audio_render_offline(bufL, bufR, 512);
    float muted_bus_pk = 0.0f;
    for (int i = 0; i < 512; i++) if (fabsf(bufL[i]) > muted_bus_pk) muted_bus_pk = fabsf(bufL[i]);
    CHECK(muted_bus_pk == 0.0f, "muting MUSIC bus silences music voices");

    /* 9. Studio FX Rack: 3-Band EQ, Freeverb Reverb, Soft-Knee Compressor */
    reset_all_buses_and_fx();
    mf_audio_set_master_gain(1.0f);
    mf_audio_set_eq(12.0f, 0.0f, -6.0f);
    mf_audio_set_reverb(0.8f, 0.35f, 0.45f);
    mf_audio_set_compressor(-16.0f, 6.0f, 2.0f, 60.0f, 2.0f);
    mf_audio_play_tone(120.0f, 120.0f, 0.02f, 0.8f, 0.0f, 0.0f);
    mf_audio_render_offline(bufL, bufR, 2048);
    mf_audio_render_offline(bufL, bufR, 2048); /* reverb tail */
    float fx_tail_e = 0.0f;
    for (int i = 0; i < 2048; i++) {
        CHECK(isfinite(bufL[i]) && isfinite(bufR[i]), "full FX rack finite");
        CHECK(fabsf(bufL[i]) <= 1.0f && fabsf(bufR[i]) <= 1.0f, "full FX rack bounded in [-1, 1]");
        fx_tail_e += bufL[i] * bufL[i] + bufR[i] * bufR[i];
    }
    CHECK(fx_tail_e > 0.01f, "FX rack reverb produces audible tail");

    /* 10. Expressive Instruments: Karplus-Strong Pluck, 2-Op FM, Detuned Supersaw Pad */
    reset_all_buses_and_fx();
    mf_audio_play_pluck(64.0f, 0.25f, 0.7f, -0.25f, 0.65f);
    mf_audio_render_offline(bufL, bufR, 2048);
    float pk_pluck = 0.0f;
    for (int i = 0; i < 2048; i++) {
        CHECK(isfinite(bufL[i]) && fabsf(bufL[i]) <= 1.0f, "Karplus-Strong pluck finite");
        if (fabsf(bufL[i]) > pk_pluck) pk_pluck = fabsf(bufL[i]);
    }
    CHECK(pk_pluck > 0.05f, "Karplus-Strong pluck produces audible string tone");

    mf_audio_reset_voices();
    mf_audio_play_fm(69.0f, 2.0f, 3.5f, 0.4f, 0.2f, 0.55f);
    mf_audio_render_offline(bufL, bufR, 2048);
    float pk_fm = 0.0f;
    for (int i = 0; i < 2048; i++) {
        CHECK(isfinite(bufL[i]) && fabsf(bufL[i]) <= 1.0f, "2-Op FM finite");
        if (fabsf(bufL[i]) > pk_fm) pk_fm = fabsf(bufL[i]);
    }
    CHECK(pk_fm > 0.1f, "2-Op FM synth produces audible tone");

    mf_audio_reset_voices();
    mf_audio_play_pad(57.0f, 15.0f, 2000.0f, 0.03f, 0.2f, 0.0f, 0.5f);
    mf_audio_render_offline(bufL, bufR, 2048);
    float pk_pad = 0.0f;
    for (int i = 0; i < 2048; i++) {
        CHECK(isfinite(bufL[i]) && isfinite(bufR[i]) && fabsf(bufL[i]) <= 1.0f, "Supersaw pad finite");
        if (fabsf(bufL[i]) > pk_pad) pk_pad = fabsf(bufL[i]);
    }
    CHECK(pk_pad > 0.05f, "Supersaw pad produces audible stereo wash");

    /* 11. Lock-Free Streaming PCM Ring + underrun anti-click fade + clear */
    reset_all_buses_and_fx();
    mf_audio_set_master_gain(1.0f);
    mf_audio_stream_set_bus(MF_AUDIO_BUS_VOICE);
    float stream_in[256 * 2];
    for (int i = 0; i < 256; i++) {
        stream_in[i * 2]     = 0.45f;
        stream_in[i * 2 + 1] = -0.45f;
    }
    uint32_t pushed = mf_audio_stream_push(stream_in, 256);
    CHECK(pushed == 256 && mf_audio_stream_queued_frames() == 256, "stream_push queues 256 frames");
    mf_audio_render_offline(bufL, bufR, 320);
    CHECK(mf_audio_stream_queued_frames() == 0, "stream drained after render");
    CHECK(bufL[256] > 0.3f && bufL[272] > 0.1f && bufL[272] < bufL[256] && bufL[300] == 0.0f,
          "stream underrun applies smooth 32-sample anti-click fade");
    (void)mf_audio_stream_push(stream_in, 128);
    mf_audio_stream_clear();
    CHECK(mf_audio_stream_queued_frames() == 0, "stream_clear resets queued frames to 0");

    /* 12. Headless hardware latency query is finite and >= 0 */
    float lat_ms = mf_audio_get_latency_ms();
    CHECK(isfinite(lat_ms) && lat_ms >= 0.0f, "latency query finite and non-negative");

    /* 13. Mute enforces exact silence & zeroes VU meter */
    mf_audio_set_muted(true);
    mf_audio_play(MF_SFX_SUCCESS_CHIME, 1.0f, 0.0f);
    mf_audio_render_offline(bufL, bufR, 512);
    float maxM = 0.0f;
    for (int i = 0; i < 512; i++) if (fabsf(bufL[i]) > maxM) maxM = fabsf(bufL[i]);
    CHECK(maxM == 0.0f, "muted output is exact zero");
    mf_audio_read_scope(NULL, 0, &peakL, &peakR);
    CHECK(peakL == 0.0f && peakR == 0.0f, "muted VU peaks are zero");

    /* 14. Regression tests: pool free query, helpers, chime pan, mono downmix, f_end==30Hz, FX bypass clear */
    reset_all_buses_and_fx();
    CHECK(mf_audio_sample_handle_is_null(mf_audio_sample_invalid()), "mf_audio_sample_invalid helper is null");
    uint32_t free_before = mf_audio_sample_pool_free_frames();
    CHECK(free_before > 100000, "sample pool reports positive free frames");
    MfSampleHandle sh_p = mf_audio_sample_load_pcm(pcm_test, 512, 2, 48000);
    CHECK(mf_audio_sample_is_valid(sh_p), "load 512-frame PCM succeeds");
    CHECK(mf_audio_sample_pool_free_frames() == free_before - 512, "pool free frames decreases by loaded frames");
    mf_audio_sample_release(sh_p);
    CHECK(mf_audio_sample_pool_free_frames() == free_before, "pool free frames restored after release");

    /* SUCCESS_CHIME honors pan = -1.0 (left-only energy) */
    mf_audio_reset_voices();
    mf_audio_play(MF_SFX_SUCCESS_CHIME, 1.0f, -1.0f);
    mf_audio_render_offline(bufL, bufR, 2048);
    float chL = 0.0f, chR = 0.0f;
    for (int i = 0; i < 2048; i++) { chL += bufL[i] * bufL[i]; chR += bufR[i] * bufR[i]; }
    CHECK(chL > 0.05f && chR < 1e-4f, "SUCCESS_CHIME honors hard-left pan");

    /* Mono offline render (out_r == NULL) downmixes hard-right panned signal */
    mf_audio_reset_voices();
    mf_audio_play_tone(440.0f, 440.0f, 0.05f, 0.5f, 1.0f, 0.0f);
    mf_audio_render_offline(bufL, NULL, 1024);
    float mono_e = 0.0f;
    for (int i = 0; i < 1024; i++) mono_e += bufL[i] * bufL[i];
    CHECK(mono_e > 0.01f, "mono render (out_r == NULL) downmixes right-panned audio");

    /* f_end == 30.0Hz boundary sweeps rather than staying flat at 880Hz */
    mf_audio_reset_voices();
    mf_audio_play_tone(880.0f, 30.0f, 0.04f, 0.4f, 0.0f, 0.0f);
    float sweepL[1920], sweepR[1920], flatL[1920], flatR[1920];
    mf_audio_render_offline(sweepL, sweepR, 1920);
    mf_audio_reset_voices();
    mf_audio_play_tone(880.0f, 0.0f, 0.04f, 0.4f, 0.0f, 0.0f);
    mf_audio_render_offline(flatL, flatR, 1920);
    float diff_e = 0.0f;
    for (int i = 0; i < 1920; i++) {
        float d = sweepL[i] - flatL[i];
        diff_e += d * d;
    }
    CHECK(diff_e > 1.0f, "f_end == 30.0Hz sweeps frequency instead of staying flat");

    /* FX bypass clears stale delay buffer so re-enabling doesn't burst old echo */
    reset_all_buses_and_fx();
    mf_audio_set_master_gain(1.0f);
    mf_audio_set_delay(20.0f, 0.8f, 0.8f);
    mf_audio_play_tone(440.0f, 440.0f, 0.01f, 0.8f, 0.0f, 0.0f);
    mf_audio_render_offline(bufL, bufR, 1024);
    mf_audio_reset_voices();
    mf_audio_set_delay(0.0f, 0.0f, 0.0f); /* bypass -> clears delay buffers on next render */
    mf_audio_render_offline(bufL, bufR, 256);
    mf_audio_set_delay(20.0f, 0.8f, 0.8f); /* re-enable with silence */
    mf_audio_render_offline(bufL, bufR, 1024);
    float ghost_pk = 0.0f;
    for (int i = 0; i < 1024; i++) if (fabsf(bufL[i]) > ghost_pk) ghost_pk = fabsf(bufL[i]);
    CHECK(ghost_pk < 1e-5f, "delay bypass clears stale buffer cleanly");

    printf("test_audio: %d checks PASSED\n", g_pass);
    return 0;
}
