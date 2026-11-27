#include "mf_math.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

static int g_pass = 0;
#define CHECK(cond, msg) do { if (!(cond)) { fprintf(stderr, "FAIL: %s (%s:%d)\n", msg, __FILE__, __LINE__); return 1; } g_pass++; } while (0)

int main(void) {
    /* 1. Arena allocator */
    MfArena a;
    CHECK(mf_arena_init(&a, 256), "arena init");
    void *p1 = mf_arena_alloc(&a, 13, 16);
    void *p2 = mf_arena_alloc(&a, 32, 32);
    CHECK(p1 != NULL && p2 != NULL, "arena allocs succeed");
    CHECK(((uintptr_t)p2 % 32) == 0, "arena respects 32-byte alignment");
    CHECK(mf_arena_alloc(&a, 512, 8) == NULL, "arena rejects overflow cleanly");
    mf_arena_reset(&a);
    CHECK(mf_arena_alloc(&a, 240, 8) != NULL, "arena reusable after reset");
    mf_arena_destroy(&a);

    /* 2. Kalman 1D + 3-sigma outlier rejection */
    MfKalman1D k;
    mf_kalman_init(&k, 10.0f, 400.0f, 3.0f);
    for (int i = 0; i < 20; i++) {
        CHECK(mf_kalman_update(&k, 150.0f + (float)(i % 3 - 1) * 5.0f), "inlier accepted");
    }
    CHECK(fabsf(k.mean - 150.0f) < 5.0f, "Kalman converges to true mean");
    CHECK(!mf_kalman_update(&k, 900.0f), "extreme pause outlier rejected by 3-sigma gate");
    CHECK(k.outliers == 1, "outlier counter incremented");
    CHECK(fabsf(k.mean - 150.0f) < 5.0f, "Kalman mean protected from outlier");

    /* 3. Bayesian Beta-Binomial */
    MfBetaBinomial b;
    mf_beta_init(&b, 1.0f, 1.0f);
    float ig_initial = mf_beta_info_gain_bits(&b);
    for (int i = 0; i < 25; i++) mf_beta_observe(&b, true);
    CHECK(mf_beta_mean(&b) > 0.92f, "Beta posterior rises on hits");
    CHECK(mf_beta_lower_bound(&b, 1.645f) < mf_beta_mean(&b), "Lower bound < mean");
    CHECK(mf_beta_info_gain_bits(&b) < ig_initial, "Info gain drops as key is mastered");

    /* 4. WLS linear regression exact recovery: y = 60 + 85*x */
    float xs[5] = { 0.0f, 1.0f, 2.0f, 3.0f, 4.0f };
    float ys[5] = { 60.0f, 145.0f, 230.0f, 315.0f, 400.0f };
    float ws[5] = { 1.0f, 2.0f, 3.0f, 2.0f, 1.0f };
    MfLinearFit fit = mf_wls_fit(xs, ys, ws, 5);
    CHECK(fit.valid, "WLS fit valid");
    CHECK(fabsf(fit.intercept - 60.0f) < 1e-3f, "WLS intercept exact");
    CHECK(fabsf(fit.slope - 85.0f) < 1e-3f, "WLS slope exact");
    CHECK(fabsf(fit.r_squared - 1.0f) < 1e-4f, "WLS R^2 == 1.0");

    /* 5. Ring buffer wraparound & CV */
    MfRingBuf rb;
    mf_ring_init(&rb, 4, 0.5f);
    for (int i = 0; i < 10; i++) mf_ring_push(&rb, 100.0f);
    CHECK(rb.count == 4, "ring count bounded at capacity");
    CHECK(fabsf(mf_ring_mean(&rb) - 100.0f) < 1e-4f, "ring mean exact");
    CHECK(mf_ring_cv(&rb) < 1e-4f, "constant signal has zero CV");

    /* 6. UTF-8 / UTF-32 roundtrip (ASCII + Arabic + Emoji) */
    const char *sample = "Hi كتابة 🚀";
    uint32_t cps[32];
    int n = mf_utf8_to_utf32(sample, cps, 32);
    CHECK(n == 10, "decoded exact codepoint count");
    char rebuilt[64];
    size_t pos = 0;
    for (int i = 0; i < n; i++) {
        char u8[5];
        int l = mf_utf32_to_utf8(cps[i], u8);
        memcpy(rebuilt + pos, u8, (size_t)l);
        pos += (size_t)l;
    }
    rebuilt[pos] = '\0';
    CHECK(strcmp(rebuilt, sample) == 0, "UTF-8 -> UTF-32 -> UTF-8 exact roundtrip");

    /* 7. FNV-1a determinism */
    CHECK(mf_fnv1a("MetalForge", 10, 0) == mf_fnv1a("MetalForge", 10, 0), "FNV-1a deterministic");
    CHECK(mf_fnv1a("MetalForge", 10, 0) != mf_fnv1a("MetalForgF", 10, 0), "FNV-1a avalanche");

    /* 8. C-ABI struct parity, new inline helpers & numerical regression guards */
    _Static_assert(sizeof(MfArena) == 24, "MfArena ABI size");
    _Static_assert(sizeof(MfKalman1D) == 32, "MfKalman1D ABI size");
    _Static_assert(sizeof(MfBetaBinomial) == 16, "MfBetaBinomial ABI size");
    _Static_assert(sizeof(MfLinearFit) == 16, "MfLinearFit ABI size");
    _Static_assert(sizeof(MfRingBuf) == 280, "MfRingBuf ABI size");

    MfArena a2;
    CHECK(mf_arena_init(&a2, 128), "arena2 init");
    CHECK(mf_arena_used(&a2) == 0 && mf_arena_remaining(&a2) == 128, "arena used/remaining helpers at init");
    CHECK(mf_arena_alloc(&a2, 32, 16) != NULL, "arena2 alloc 32");
    CHECK(mf_arena_used(&a2) == 32 && mf_arena_remaining(&a2) == 96, "arena used/remaining helpers after alloc");
    CHECK(mf_arena_used(NULL) == 0 && mf_arena_remaining(NULL) == 0, "arena helpers NULL safe");
    mf_arena_destroy(&a2);

    /* Centered WLS regression at 1e7 x-offset (catastrophic cancellation guard) */
    float bx[5] = { 1.0e7f, 1.0e7f + 1.0f, 1.0e7f + 2.0f, 1.0e7f + 3.0f, 1.0e7f + 4.0f };
    float by[5] = { 10.0f, 13.0f, 16.0f, 19.0f, 22.0f };
    MfLinearFit bfit = mf_wls_fit(bx, by, NULL, 5);
    CHECK(bfit.valid && fabsf(bfit.slope - 3.0f) < 1e-3f && fabsf(bfit.r_squared - 1.0f) < 1e-4f,
          "WLS centered 2-pass exact at 1e7 offset");

    /* BetaBinomial negative beta & huge-count variance overflow guard */
    MfBetaBinomial bneg = { .alpha = 2.0f, .beta = -1.0f, .hits = 0, .misses = 0 };
    CHECK(fabsf(mf_beta_mean(&bneg) - 0.5f) < 1e-6f, "Beta mean guards negative beta");
    MfBetaBinomial bhuge = { .alpha = 1.0e20f, .beta = 1.0e20f, .hits = 0, .misses = 0 };
    CHECK(isfinite(mf_beta_lower_bound(&bhuge, 1.96f)), "Beta variance/lower_bound guards huge counts");

    /* RingBuf reset helper */
    mf_ring_reset(&rb);
    CHECK(rb.count == 0 && rb.head == 0 && rb.ewma == 0.0f, "mf_ring_reset clears state");
    mf_ring_reset(NULL);

    printf("test_math: %d checks PASSED\n", g_pass);
    return 0;
}
