#include "mf_simd.h"
#include "mf_telemetry.h"
#include "mf_utf8.h"
#include "mf_version.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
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

    /* 8. Version & ABI contract verification */
    CHECK(MF_VERSION_MAJOR == 6 && MF_VERSION_MINOR == 0 && MF_VERSION_PATCH == 0,
          "MF_VERSION_* macros == 6.0.0");
    CHECK(strcmp(mf_version_string(), MF_VERSION_STRING) == 0, "mf_version_string matches header");
    CHECK(mf_abi_version() == MF_ABI_VERSION && mf_abi_is_compatible(), "mf_abi_version matches header");

#if defined(__aarch64__) || defined(_M_ARM64)
    /* 9. Hand-Tuned ARM64 NEON ASM vs Zig Parity across all tail lengths + NaN handling */
    const size_t lens[] = { 0, 1, 3, 4, 7, 15, 16, 17, 63, 64, 65, 1025 };
    const size_t num_lens = sizeof(lens) / sizeof(lens[0]);

    static float buf_a[1040];
    static float buf_b[1040];
    static float buf_mm[1040];
    static uint8_t buf_ascii[1040];
    static float rx[1040], ry[1040], rw[1040], rh[1040];
    static MfRect aos_rects[1040];
    static uint8_t vis_asm[1040], vis_zig[1040], vis_aos[1040];

    for (size_t i = 0; i < 1040; i++) {
        buf_a[i] = sinf((float)(i + 1) * 0.137f) * 10.0f;
        buf_b[i] = cosf((float)(i + 1) * 0.271f) * 5.0f;
        buf_mm[i] = ((i % 19) == 7) ? NAN : (sinf((float)(i + 1) * 0.23f) * 250.0f - 17.5f);
        buf_ascii[i] = (uint8_t)(' ' + (i % 95));

        /* Deterministic mix of inside, outside, touching, zero-size, and NaN rects */
        if ((i % 29) == 13) {
            rx[i] = NAN; ry[i] = 20.0f; rw[i] = 10.0f; rh[i] = 10.0f;
        } else if ((i % 11) == 5) {
            rx[i] = 30.0f; ry[i] = 30.0f; rw[i] = 0.0f; rh[i] = 15.0f;
        } else {
            rx[i] = (float)((int)(i * 37 % 200) - 40);
            ry[i] = (float)((int)(i * 53 % 200) - 40);
            rw[i] = (float)((i * 13 % 40) + 1);
            rh[i] = (float)((i * 17 % 40) + 1);
        }
        aos_rects[i] = (MfRect){ rx[i], ry[i], rw[i], rh[i] };
    }

    for (size_t li = 0; li < num_lens; li++) {
        size_t n = lens[li];

        /* 9a. minmax_f32 parity (with scattered NaNs) */
        float z_mn = 123.0f, z_mx = -123.0f;
        float a_mn = 456.0f, a_mx = -456.0f;
        bool z_ok = mf_simd_minmax_f32(buf_mm, n, &z_mn, &z_mx);
        bool a_ok = mf_asm_minmax_f32(buf_mm, n, &a_mn, &a_mx);
        CHECK(z_ok == a_ok, "ASM vs Zig minmax_f32 bool parity");
        if (z_ok) {
            CHECK(a_mn == z_mn && a_mx == z_mx, "ASM vs Zig minmax_f32 exact value parity");
        }

        /* 9b. dot_f32 parity */
        float z_dot = mf_simd_dot_f32(buf_a, buf_b, n);
        float a_dot = mf_asm_dot_f32(buf_a, buf_b, n);
        float tol = 1e-3f * (1.0f + fabsf(z_dot));
        CHECK(fabsf(a_dot - z_dot) <= tol, "ASM vs Zig dot_f32 parity");

        /* 9c. is_ascii parity (pure ASCII + injected non-ASCII at start/mid/end) */
        CHECK(mf_asm_is_ascii(buf_ascii, n) == mf_simd_is_ascii(buf_ascii, n),
              "ASM vs Zig is_ascii true parity");
        CHECK(mf_asm_is_ascii(buf_ascii, n) == true, "ASM is_ascii true on pure ASCII");
        if (n > 0) {
            size_t probes[3] = { 0, n / 2, n - 1 };
            for (int p = 0; p < 3; p++) {
                size_t idx = probes[p];
                uint8_t saved = buf_ascii[idx];
                buf_ascii[idx] = 0x80;
                bool z_asc = mf_simd_is_ascii(buf_ascii, n);
                bool a_asc = mf_asm_is_ascii(buf_ascii, n);
                buf_ascii[idx] = saved;
                CHECK(!a_asc && a_asc == z_asc, "ASM vs Zig is_ascii detects 0x80");
            }
        }

        /* 9d. cull_rects_aabb parity (ASM SoA vs Zig SoA vs Zig AoS) */
        memset(vis_asm, 0xCC, n);
        memset(vis_zig, 0xDD, n);
        memset(vis_aos, 0xEE, n);
        MfRect clip_p = { 10.0f, 10.0f, 100.0f, 100.0f };
        size_t c_asm = mf_asm_cull_rects_aabb(rx, ry, rw, rh, n, 10.0f, 10.0f, 100.0f, 100.0f, vis_asm);
        size_t c_zig = mf_simd_cull_rects_aabb(rx, ry, rw, rh, n, 10.0f, 10.0f, 100.0f, 100.0f, vis_zig);
        size_t c_aos = mf_simd_cull_rects(aos_rects, n, clip_p, vis_aos);
        CHECK(c_asm == c_zig && c_asm == c_aos, "ASM vs Zig cull_rects_aabb count parity");
        if (n > 0) {
            CHECK(memcmp(vis_asm, vis_zig, n) == 0 && memcmp(vis_asm, vis_aos, n) == 0,
                  "ASM vs Zig cull_rects_aabb mask byte-for-byte parity");
        }
        CHECK(mf_asm_cull_rects_aabb(rx, ry, rw, rh, n, 10.0f, 10.0f, 100.0f, 100.0f, NULL) == c_asm,
              "ASM cull_rects_aabb accepts NULL out_vis");
    }

    /* NaN & NULL safety edge cases for all 5 ASM kernels */
    {
        float all_nan_17[17];
        for (int i = 0; i < 17; i++) all_nan_17[i] = NAN;
        float mn2 = 0.0f, mx2 = 0.0f;
        CHECK(!mf_asm_minmax_f32(all_nan_17, 17, &mn2, &mx2), "ASM minmax_f32 false on all-NaN");
        all_nan_17[16] = -42.25f;
        CHECK(mf_asm_minmax_f32(all_nan_17, 17, &mn2, &mx2) && mn2 == -42.25f && mx2 == -42.25f,
              "ASM minmax_f32 finds lone finite element in scalar tail");
        CHECK(!mf_asm_minmax_f32(NULL, 16, &mn2, &mx2), "ASM minmax_f32 NULL data safe");
        CHECK(mf_asm_minmax_f32(all_nan_17, 17, NULL, NULL), "ASM minmax_f32 NULL out ptrs safe");

        CHECK(mf_asm_dot_f32(NULL, buf_b, 16) == 0.0f && mf_asm_dot_f32(buf_a, NULL, 16) == 0.0f,
              "ASM dot_f32 NULL safe");
        CHECK(mf_asm_is_ascii(NULL, 16) && mf_asm_is_ascii(buf_ascii, 0), "ASM is_ascii NULL/0 safe");
        /* Unaligned ASCII offsets 0..15 with 0x80 sweep across 131 bytes */
        uint8_t unaligned_buf[148];
        memset(unaligned_buf, 'Z', sizeof(unaligned_buf));
        for (size_t off = 0; off < 16; off++) {
            CHECK(mf_asm_is_ascii(unaligned_buf + off, 131), "ASM is_ascii unaligned true");
            unaligned_buf[off + 130] = 0xFF;
            CHECK(!mf_asm_is_ascii(unaligned_buf + off, 131), "ASM is_ascii unaligned tail detect");
            unaligned_buf[off + 130] = 'Z';
        }

        /* Invalid / NaN clip rect zeros out_vis and returns 0 */
        memset(vis_asm, 1, 17);
        CHECK(mf_asm_cull_rects_aabb(rx, ry, rw, rh, 17, NAN, 0.0f, 100.0f, 100.0f, vis_asm) == 0,
              "ASM cull_rects_aabb guards NaN clip");
        for (int i = 0; i < 17; i++) CHECK(vis_asm[i] == 0, "ASM cull_rects_aabb zeros vis on NaN clip");
        CHECK(mf_asm_cull_rects_aabb(NULL, ry, rw, rh, 17, 0.0f, 0.0f, 10.0f, 10.0f, vis_asm) == 0,
              "ASM cull_rects_aabb guards NULL pointer");
    }

    /* 9e. spring_step4_crit ASM vs Zig exact parity */
    {
        float x_asm[4] = { 0.0f, 2.5f, -7.25f, 14.0f };
        float v_asm[4] = { 0.0f, 1.5f, -3.0f, 0.25f };
        float x_zig[4] = { 0.0f, 2.5f, -7.25f, 14.0f };
        float v_zig[4] = { 0.0f, 1.5f, -3.0f, 0.25f };
        const float tgt[4] = { 1.0f, -1.0f, 5.0f, 0.0f };
        const float omega = 36.0f;
        const float dt = 1.0f / 120.0f;
        const float e = expf(-omega * dt);

        mf_asm_spring_step4_crit(NULL, v_asm, tgt, omega, dt, e); /* NULL safe */
        for (int step = 0; step < 120; step++) {
            mf_asm_spring_step4_crit(x_asm, v_asm, tgt, omega, dt, e);
            mf_simd_spring_step4_crit(x_zig, v_zig, tgt, omega, dt, e);
            for (int k = 0; k < 4; k++) {
                CHECK(fabsf(x_asm[k] - x_zig[k]) < 1e-5f && fabsf(v_asm[k] - v_zig[k]) < 1e-4f,
                      "ASM vs Zig spring_step4_crit exact parity");
            }
        }
        for (int k = 0; k < 4; k++) {
            CHECK(fabsf(x_asm[k] - tgt[k]) < 1e-2f, "ASM spring_step4_crit converges to target");
        }
    }
#endif

    /* 10. C-ABI struct parity, new helpers & regression guards */
    _Static_assert(sizeof(MfColor4) == 16, "MfColor4 ABI size");
    _Static_assert(sizeof(MfScriptInfo) == 16, "MfScriptInfo ABI size");
    _Static_assert(sizeof(MfSpanRecord) == 56, "MfSpanRecord ABI size");
    _Static_assert(sizeof(MfProfilerStats) == 64, "MfProfilerStats ABI size");
    _Static_assert(sizeof(MfMemBudgetStats) == 64, "MfMemBudgetStats ABI size");

    /* Hebrew Niqqud combining marks must NOT count as strong RTL letters */
    const char *heb_niqqud = "\xD7\x90\xD6\xB0\xD6\xB1\xD6\xB2\xD6\xB3""AB";
    MfScriptInfo hi = mf_utf8_analyze(heb_niqqud, strlen(heb_niqqud));
    CHECK(hi.has_rtl && hi.has_combining_marks && !hi.rtl_dominant && hi.cluster_count == 3,
          "Hebrew Niqqud combining marks excluded from strong RTL count");

    /* mf_mem_budget_has_leaks helper & failed free rollback */
    MfMemBudget mb2;
    mf_mem_budget_init(&mb2, 512);
    CHECK(!mf_mem_budget_has_leaks(&mb2), "fresh budget has no leaks");
    CHECK(mf_mem_budget_track_alloc(&mb2, 64), "alloc 64");
    CHECK(mf_mem_budget_has_leaks(&mb2), "active alloc reports leak");
    CHECK(!mf_mem_budget_track_free(&mb2, 256), "over-free fails");
    CHECK(mf_mem_budget_stats(&mb2).live_objects == 1, "over-free rolls back live_objects cleanly");
    CHECK(mf_mem_budget_track_free(&mb2, 64) && !mf_mem_budget_has_leaks(&mb2), "balanced free clears leaks");

    /* Corrupted NaN directly inside profiler frame_times_ms[] safely handled in stats() */
    MfFrameProfiler pbad;
    mf_profiler_init(&pbad);
    pbad.frame_times_ms[0] = 6.0f;
    pbad.frame_times_ms[1] = NAN;
    pbad.frame_times_ms[2] = 10.0f;
    pbad.frame_times_ms[3] = INFINITY;
    pbad.count = 4;
    MfProfilerStats pbst = mf_profiler_stats(&pbad);
    CHECK(isfinite(pbst.p50_ms) && isfinite(pbst.p99_ms) && isfinite(pbst.avg_ms),
          "profiler stats sanitizes corrupted NaN/Inf samples before sort");

    printf("test_simd_telemetry: %d checks PASSED\n", g_pass);
    return 0;
}
