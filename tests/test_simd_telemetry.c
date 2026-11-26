#include "mf_simd.h"
#include "mf_telemetry.h"
#include "mf_utf8.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

static int g_pass = 0;
#define CHECK(cond, msg) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL: %s (%s:%d)\n", msg, __FILE__, __LINE__); \
        return 1; \
    } \
    g_pass++; \
} while (0)

int main(void) {
    /* 1. Oklab & sRGB Color Ops */
    MfColor4 srgb = { 0.72f, 0.31f, 0.89f, 0.85f };
    MfColor4 lin = mf_color_srgb_to_linear(srgb);
    MfColor4 rt  = mf_color_linear_to_srgb(lin);
    CHECK(fabsf(rt.r - srgb.r) < 1e-4f && fabsf(rt.g - srgb.g) < 1e-4f &&
          fabsf(rt.b - srgb.b) < 1e-4f && fabsf(rt.a - srgb.a) < 1e-5f,
          "sRGB <-> linear round-trip");

    MfColor4 red  = { 1.0f, 0.0f, 0.0f, 1.0f };
    MfColor4 blue = { 0.0f, 0.25f, 1.0f, 0.5f };
    MfColor4 mid  = mf_color_oklab_lerp(red, blue, 0.5f);
    CHECK(mid.r > 0.3f && mid.b > 0.3f && fabsf(mid.a - 0.75f) < 1e-5f,
          "Oklab lerp smooth perceptual midpoint");

    MfColor4 bad = { NAN, INFINITY, -INFINITY, NAN };
    MfColor4 safe = mf_color_oklab_lerp(bad, blue, NAN);
    CHECK(isfinite(safe.r) && isfinite(safe.g) && isfinite(safe.b) && isfinite(safe.a),
          "Oklab lerp guards NaN/Inf");

    /* 2. 4-wide NEON batch premultiply & alpha blend */
    MfColor4 src[9], dst[9];
    for (int i = 0; i < 9; i++) {
        src[i] = (MfColor4){ 0.8f, 0.2f, 0.4f, 0.5f };
        dst[i] = (MfColor4){ 0.2f, 0.6f, 0.8f, 1.0f };
    }
    mf_simd_alpha_blend_batch(src, dst, 9, true);
    for (int i = 0; i < 9; i++) {
        CHECK(fabsf(dst[i].r - 0.5f) < 1e-5f && fabsf(dst[i].g - 0.4f) < 1e-5f &&
              fabsf(dst[i].b - 0.6f) < 1e-5f && fabsf(dst[i].a - 1.0f) < 1e-5f,
              "NEON SrcOver alpha blend exact");
    }
    mf_simd_premultiply_batch(src, 9);
    CHECK(fabsf(src[8].r - 0.4f) < 1e-5f && fabsf(src[8].a - 0.5f) < 1e-5f,
          "NEON premultiply batch exact");

    /* 3. NEON rect culling & topmost hit testing */
    MfRect clip = { 10.0f, 10.0f, 100.0f, 100.0f };
    MfRect rects[7] = {
        { 0.0f, 0.0f, 5.0f, 5.0f },
        { 5.0f, 5.0f, 10.0f, 10.0f },
        { 20.0f, 20.0f, 30.0f, 30.0f },
        { 110.0f, 20.0f, 10.0f, 10.0f },
        { 25.0f, 25.0f, 30.0f, 30.0f },
        { 50.0f, 50.0f, 0.0f, 10.0f },
        { 95.0f, 95.0f, 30.0f, 30.0f },
    };
    uint8_t vis[7] = {0};
    size_t vis_cnt = mf_simd_cull_rects(rects, 7, clip, vis);
    CHECK(vis_cnt == 4 && vis[0] == 0 && vis[1] == 1 && vis[2] == 1 &&
          vis[3] == 0 && vis[4] == 1 && vis[5] == 0 && vis[6] == 1,
          "NEON cull_rects exact mask and count");
    CHECK(mf_simd_cull_rects(rects, 7, clip, NULL) == 4, "cull_rects accepts NULL out_visible");
    CHECK(mf_simd_hit_test_first(rects, 7, 30.0f, 30.0f) == 4, "hit_test_first returns topmost overlap");
    CHECK(mf_simd_hit_test_first(rects, 7, 22.0f, 22.0f) == 2, "hit_test_first matches lower rect");
    CHECK(mf_simd_hit_test_first(rects, 7, 500.0f, 500.0f) == -1, "hit_test_first miss returns -1");
    CHECK(mf_simd_hit_test_first(rects, 7, NAN, 30.0f) == -1, "hit_test_first guards NaN");

    /* 4. NEON minmax, EMA smooth, dot4, dot_f32, lerp_batch */
    float vals[10] = { NAN, -15.5f, 3.0f, INFINITY, 88.25f, 0.0f, -2.0f, 12.0f, -INFINITY, 7.5f };
    float mn = 0.0f, mx = 0.0f;
    CHECK(mf_simd_minmax_f32(vals, 10, &mn, &mx), "minmax_f32 succeeds with finite subset");
    CHECK(fabsf(mn - (-15.5f)) < 1e-5f && fabsf(mx - 88.25f) < 1e-5f, "minmax_f32 skips NaN/Inf");
    float only_nan[3] = { NAN, INFINITY, -INFINITY };
    CHECK(!mf_simd_minmax_f32(only_nan, 3, &mn, &mx), "minmax_f32 returns false for non-finite slice");

    float inp[17], out_ema[17], ref_ema[17];
    for (int i = 0; i < 17; i++) inp[i] = sinf((float)i * 0.4f) * 5.0f;
    mf_simd_ema_smooth(inp, out_ema, 17, 0.3f);
    ref_ema[0] = inp[0];
    for (int i = 1; i < 17; i++) ref_ema[i] = 0.7f * ref_ema[i - 1] + 0.3f * inp[i];
    for (int i = 0; i < 17; i++) {
        CHECK(fabsf(out_ema[i] - ref_ema[i]) < 1e-4f, "NEON EMA matches scalar recurrence");
    }

    float a4[4] = { 1.0f, 2.0f, 3.0f, 4.0f };
    float b4[4] = { 5.0f, 6.0f, 7.0f, 8.0f };
    CHECK(fabsf(mf_simd_dot4(a4, b4) - 70.0f) < 1e-5f, "dot4 exact");
    CHECK(fabsf(mf_simd_dot_f32(a4, b4, 4) - 70.0f) < 1e-5f, "dot_f32 exact");

    float la[9] = {0,1,2,3,4,5,6,7,8};
    float lb[9] = {10,11,12,13,14,15,16,17,18};
    float lo[9] = {0};
    mf_simd_lerp_batch(la, lb, lo, 9, 0.25f);
    CHECK(fabsf(lo[8] - 10.5f) < 1e-5f, "lerp_batch exact including scalar tail");

    /* 5. NEON 16-byte ASCII & UTF-8 fast path */
    const char *ascii_str = "MetalForge 120Hz Apple Silicon ARM64 NEON SIMD Fast Path!";
    CHECK(mf_simd_is_ascii((const uint8_t *)ascii_str, strlen(ascii_str)), "mf_simd_is_ascii true on ASCII");
    CHECK(mf_utf8_is_ascii(ascii_str, strlen(ascii_str)), "mf_utf8_is_ascii true on ASCII");
    const char *mixed = "MetalForge بِالْعَمَلِ 🚀";
    CHECK(!mf_simd_is_ascii((const uint8_t *)mixed, strlen(mixed)), "mf_simd_is_ascii false on UTF-8");
    MfScriptInfo info = mf_utf8_analyze(mixed, strlen(mixed));
    CHECK(info.has_arabic && info.has_rtl && info.has_combining_marks && info.has_emoji,
          "NEON-accelerated utf8_analyze preserves Arabic/RTL/Combining/Emoji");

    /* 6. Zero-allocation FrameProfiler & Spans */
    uint64_t t0 = mf_time_now_ns();
    MfFrameProfiler prof;
    mf_profiler_init(&prof);
    for (int i = 1; i <= 100; i++) {
        mf_profiler_record_frame_ms(&prof, (float)i * 0.25f);
    }
    MfProfilerStats st = mf_profiler_stats(&prof);
    CHECK(st.sample_count == 100 && st.total_frames == 100, "profiler sample/total counts");
    CHECK(fabsf(st.min_ms - 0.25f) < 1e-4f && fabsf(st.max_ms - 25.0f) < 1e-4f, "profiler min/max");
    CHECK(fabsf(st.p50_ms - 12.625f) < 0.05f && st.p95_ms > 23.0f && st.p99_ms > 24.0f, "profiler percentiles");
    CHECK(st.fps > 78.0f && st.fps < 80.0f && st.jitter_ms > 7.0f, "profiler FPS & jitter");
    CHECK(st.dropped_120hz == 67 && st.dropped_60hz == 34, "profiler 120Hz/60Hz dropped counts");

    mf_profiler_begin_frame(&prof);
    int32_t sp0 = mf_profiler_begin_span(&prof, "sim_step");
    int32_t sp1 = mf_profiler_begin_span(&prof, "gpu_encode");
    CHECK(sp0 == 0 && sp1 == 1, "profiler span indices");
    float sp0_ms = mf_profiler_end_span(&prof, sp0);
    float f_ms = mf_profiler_end_frame(&prof);
    uint64_t t1 = mf_time_now_ns();
    CHECK(t1 >= t0 && sp0_ms >= 0.0f && f_ms >= 0.0f, "monotonic clock & non-negative frame/span ms");
    CHECK(mf_profiler_last_span_count(&prof) == 2, "last_span_count == 2");
    MfSpanRecord rec;
    CHECK(mf_profiler_last_span(&prof, 0, &rec) && strcmp(rec.name, "sim_step") == 0, "span 0 name preserved");
    CHECK(mf_profiler_last_span(&prof, 1, &rec) && !rec.active && strcmp(rec.name, "gpu_encode") == 0,
          "span 1 auto-closed on end_frame");

    /* 7. Memory-Safety & Budget Telemetry */
    MfMemBudget mb;
    mf_mem_budget_init(&mb, 2048);
    CHECK(mf_mem_budget_track_alloc(&mb, 512), "budget alloc 512");
    CHECK(mf_mem_budget_track_alloc(&mb, 1024), "budget alloc 1024");
    CHECK(!mf_mem_budget_track_alloc(&mb, 1024), "budget rejects over-limit alloc");
    CHECK(mf_mem_budget_track_free(&mb, 512), "budget free 512");
    CHECK(!mf_mem_budget_track_free(&mb, 4096), "budget rejects underflow free");
    mf_mem_budget_record_bounds_fail(&mb);
    MfMemBudgetStats mst = mf_mem_budget_stats(&mb);
    CHECK(mst.current_bytes == 1024 && mst.peak_bytes == 1536 &&
          mst.live_objects == 1 && mst.peak_objects == 2 &&
          mst.failed_bounds_checks == 3,
          "memory budget counters exact");

    /* NULL budget operates on process-global default budget safely */
    mf_mem_budget_init(NULL, 0);
    CHECK(mf_mem_budget_track_alloc(NULL, 128), "global budget alloc");
    CHECK(mf_mem_budget_track_free(NULL, 128), "global budget free");
    CHECK(mf_mem_budget_stats(NULL).current_bytes == 0, "global budget balanced");

    printf("test_simd_telemetry: %d checks PASSED\n", g_pass);
    return 0;
}
