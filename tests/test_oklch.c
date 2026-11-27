#include "mf_oklch.h"
#include "mf_style.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

static int g_pass = 0;

#define CHECK(cond, msg) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL: %s (%s:%d)\n", msg, __FILE__, __LINE__); \
        return 1; \
    } \
    g_pass++; \
} while (0)

static double now_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e9 + (double)ts.tv_nsec;
}

typedef struct {
    uint32_t count;
    uint32_t last_kind;
} FaultTestCtx;

static void on_test_fault(uint32_t fault_kind, void *user_data) {
    FaultTestCtx *ctx = (FaultTestCtx *)user_data;
    if (!ctx) return;
    ctx->count++;
    ctx->last_kind = fault_kind;
}

int main(void) {
    /* =====================================================================
     * 1. Exact Björn Ottosson OKLCH <-> sRGB Roundtrip (< 1e-4)
     * ===================================================================== */
    const MfColor4 samples[] = {
        { 0.0f, 0.0f, 0.0f, 1.0f },
        { 1.0f, 1.0f, 1.0f, 1.0f },
        { 0.5f, 0.5f, 0.5f, 0.75f },
        { 1.0f, 0.0f, 0.0f, 1.0f },
        { 0.0f, 1.0f, 0.0f, 1.0f },
        { 0.0f, 0.0f, 1.0f, 1.0f },
        { 1.0f, 1.0f, 0.0f, 1.0f },
        { 0.0f, 1.0f, 1.0f, 0.6f },
        { 1.0f, 0.0f, 1.0f, 0.9f },
        { 0.19f, 0.54f, 0.91f, 0.85f },
        { 0.88f, 0.26f, 0.14f, 1.0f },
        { 0.03f, 0.05f, 0.09f, 1.0f },
    };
    const size_t n_samples = sizeof(samples) / sizeof(samples[0]);
    for (size_t i = 0; i < n_samples; i++) {
        MfOklch lch = mf_srgb_to_oklch(samples[i]);
        CHECK(lch.l >= 0.0f && lch.l <= 1.0f && lch.c >= 0.0f && lch.h >= 0.0f && lch.h < 360.0f,
              "srgb->oklch bounds valid");
        MfColor4 rt = mf_oklch_to_srgb(lch);
        CHECK(fabsf(rt.r - samples[i].r) < 1e-4f &&
              fabsf(rt.g - samples[i].g) < 1e-4f &&
              fabsf(rt.b - samples[i].b) < 1e-4f &&
              fabsf(rt.a - samples[i].a) < 1e-5f,
              "sRGB <-> OKLCH roundtrip < 1e-4");
    }

    /* Achromatic gray c < 1e-6 handling */
    MfOklch gray_lch = mf_srgb_to_oklch((MfColor4){ 0.37f, 0.37f, 0.37f, 1.0f });
    CHECK(gray_lch.c == 0.0f && gray_lch.h == 0.0f, "achromatic gray yields c=0, h=0");

    /* =====================================================================
     * 2. Halley-Newton sRGB Gamut Clipping (strictly preserves L & H)
     * ===================================================================== */
    const float test_ls[] = { 0.08f, 0.25f, 0.50f, 0.72f, 0.92f };
    for (int deg = 0; deg < 360; deg += 10) {
        for (size_t li = 0; li < 5; li++) {
            MfOklch ext = { test_ls[li], 0.50f, (float)deg, 0.9f };
            MfOklch clipped = mf_oklch_gamut_clip(ext);
            CHECK(fabsf(clipped.l - ext.l) < 1e-5f && fabsf(clipped.h - (float)deg) < 1e-4f,
                  "gamut_clip strictly preserves L and H");
            CHECK(clipped.c >= 0.0f && clipped.c <= 0.50f && fabsf(clipped.a - 0.9f) < 1e-5f,
                  "gamut_clip bounds C and preserves alpha");

            MfColor4 lin = mf_oklch_to_linear_srgb(ext);
            MfColor4 srgb = mf_oklch_to_srgb(ext);
            CHECK(lin.r >= 0.0f && lin.r <= 1.0f && lin.g >= 0.0f && lin.g <= 1.0f && lin.b >= 0.0f && lin.b <= 1.0f,
                  "linear sRGB inside [0,1]");
            CHECK(srgb.r >= 0.0f && srgb.r <= 1.0f && srgb.g >= 0.0f && srgb.g <= 1.0f && srgb.b >= 0.0f && srgb.b <= 1.0f,
                  "sRGB inside [0,1]");

            MfOklch back = mf_srgb_to_oklch(srgb);
            if (back.c > 0.01f) {
                float dh = fabsf(back.h - (float)deg);
                if (dh > 180.0f) dh = 360.0f - dh;
                CHECK(dh < 0.25f, "gamut_clip preserves hue with zero shift");
            }
        }
    }

    /* NaN / Inf safety */
    MfOklch bad_lch = { NAN, INFINITY, -INFINITY, NAN };
    MfColor4 safe_c = mf_oklch_to_srgb(bad_lch);
    CHECK(isfinite(safe_c.r) && isfinite(safe_c.g) && isfinite(safe_c.b) && isfinite(safe_c.a),
          "oklch_to_srgb guards NaN/Inf");

    /* =====================================================================
     * 3. Perceptual Hue Interpolation (4 modes + Powerless Achromatic Hue)
     * ===================================================================== */
    MfOklch h350 = { 0.62f, 0.18f, 350.0f, 1.0f };
    MfOklch h20  = { 0.62f, 0.18f,  20.0f, 1.0f };
    CHECK(fabsf(mf_oklch_lerp(h350, h20, 0.5f, MF_HUE_SHORTEST).h   -   5.0f) < 1e-3f, "SHORTEST arc exact");
    CHECK(fabsf(mf_oklch_lerp(h350, h20, 0.5f, MF_HUE_LONGEST).h    - 185.0f) < 1e-3f, "LONGEST arc exact");
    CHECK(fabsf(mf_oklch_lerp(h350, h20, 0.5f, MF_HUE_INCREASING).h -   5.0f) < 1e-3f, "INCREASING arc exact");
    CHECK(fabsf(mf_oklch_lerp(h350, h20, 0.5f, MF_HUE_DECREASING).h - 185.0f) < 1e-3f, "DECREASING arc exact");

    /* Powerless hue: gray -> blue keeps hue=250 throughout */
    MfOklch pgray = { 0.50f, 0.0f,  40.0f, 1.0f };
    MfOklch pblue = { 0.65f, 0.20f, 250.0f, 1.0f };
    MfOklch g2b = mf_oklch_lerp(pgray, pblue, 0.5f, MF_HUE_SHORTEST);
    CHECK(fabsf(g2b.h - 250.0f) < 1e-3f && fabsf(g2b.c - 0.10f) < 1e-4f,
          "powerless achromatic gray->color keeps target hue");

    /* Convenience sRGB OKLCH lerp stays vivid between complementary hues */
    MfColor4 red  = { 1.0f, 0.0f, 0.0f, 1.0f };
    MfColor4 cyan = { 0.0f, 1.0f, 1.0f, 1.0f };
    MfOklch vivid_mid = mf_srgb_to_oklch(mf_color_oklch_lerp(red, cyan, 0.5f));
    CHECK(vivid_mid.c > 0.10f, "mf_color_oklch_lerp stays vivid (no muddy gray)");

    /* =====================================================================
     * 4. Exact WCAG 2.1, APCA-W3 Contrast & ensure_contrast Solver
     * ===================================================================== */
    MfColor4 black = { 0.0f, 0.0f, 0.0f, 1.0f };
    MfColor4 white = { 1.0f, 1.0f, 1.0f, 1.0f };
    CHECK(fabsf(mf_oklch_contrast_wcag(black, white) - 21.0f) < 1e-4f, "WCAG black/white == 21.0");
    CHECK(fabsf(mf_oklch_contrast_wcag(white, white) - 1.0f)  < 1e-4f, "WCAG white/white == 1.0");

    float apca_bow = mf_oklch_contrast_apca(black, white);
    float apca_wob = mf_oklch_contrast_apca(white, black);
    CHECK(apca_bow > 105.5f && apca_bow < 106.5f, "APCA BoW ~ +106.0");
    CHECK(apca_wob < -107.0f && apca_wob > -108.5f, "APCA WoB ~ -107.9");
    CHECK(mf_oklch_contrast_apca(black, black) == 0.0f, "APCA identical == 0.0");

    MfColor4 dark_bg  = { 0.06f, 0.07f, 0.11f, 1.0f };
    MfColor4 light_bg = { 0.96f, 0.96f, 0.98f, 1.0f };
    for (int deg = 0; deg < 360; deg += 15) {
        MfOklch seed = { 0.50f, 0.18f, (float)deg, 1.0f };
        MfOklch d_aa  = mf_oklch_ensure_contrast(seed, dark_bg, 4.5f);
        MfOklch d_aaa = mf_oklch_ensure_contrast(seed, dark_bg, 7.0f);
        MfOklch l_aa  = mf_oklch_ensure_contrast(seed, light_bg, 4.5f);
        MfOklch l_aaa = mf_oklch_ensure_contrast(seed, light_bg, 7.0f);
        CHECK(mf_oklch_contrast_wcag(mf_oklch_to_srgb(d_aa), dark_bg)   >= 4.499f, "ensure_contrast dark AA");
        CHECK(mf_oklch_contrast_wcag(mf_oklch_to_srgb(d_aaa), dark_bg)  >= 6.999f, "ensure_contrast dark AAA");
        CHECK(mf_oklch_contrast_wcag(mf_oklch_to_srgb(l_aa), light_bg)  >= 4.499f, "ensure_contrast light AA");
        CHECK(mf_oklch_contrast_wcag(mf_oklch_to_srgb(l_aaa), light_bg) >= 6.999f, "ensure_contrast light AAA");
    }

    /* =====================================================================
     * 5. 11-Step Tonal Ramp & Complete Harmonious Palette Generator
     * ===================================================================== */
    mf_oklch_tonal_ramp(220.0f, 0.20f, NULL); /* NULL-proof */
    MfColor4 ramp[11];
    mf_oklch_tonal_ramp(240.0f, 0.22f, ramp);
    float prev_l = 1.01f;
    for (int i = 0; i < 11; i++) {
        MfOklch rl = mf_srgb_to_oklch(ramp[i]);
        CHECK(rl.l < prev_l, "tonal ramp lightness strictly monotonic");
        prev_l = rl.l;
    }

    for (int dark = 0; dark <= 1; dark++) {
        MfOklchPalette pal = mf_oklch_palette_from_seed(265.0f, 0.21f, dark != 0);
        CHECK(mf_oklch_contrast_wcag(pal.ink_primary, pal.surface)      >= 6.999f, "palette ink_primary AAA");
        CHECK(mf_oklch_contrast_wcag(pal.ink_secondary, pal.surface)    >= 6.999f, "palette ink_secondary AAA");
        CHECK(mf_oklch_contrast_wcag(pal.ink_muted, pal.surface)        >= 4.499f, "palette ink_muted AA");
        CHECK(mf_oklch_contrast_wcag(pal.accent, pal.surface)           >= 4.499f, "palette accent AA");
        CHECK(mf_oklch_contrast_wcag(pal.accent_hover, pal.surface)     >= 4.499f, "palette accent_hover AA");
        CHECK(mf_oklch_contrast_wcag(pal.accent_secondary, pal.surface) >= 4.499f, "palette accent_secondary AA");
        CHECK(mf_oklch_contrast_wcag(pal.accent_tertiary, pal.surface)  >= 4.499f, "palette accent_tertiary AA");
        CHECK(mf_oklch_contrast_wcag(pal.success, pal.surface)          >= 4.499f, "palette success AA");
        CHECK(mf_oklch_contrast_wcag(pal.warning, pal.surface)          >= 4.499f, "palette warning AA");
        CHECK(mf_oklch_contrast_wcag(pal.danger, pal.surface)           >= 4.499f, "palette danger AA");
    }

    /* =====================================================================
     * 6. OKLCH Seed Theme Re-Skinning & Atomic Fault Callback Hook
     * ===================================================================== */
    for (uint32_t pid = 0; pid < MF_STYLE_PRESET_COUNT; pid++) {
        MfThemeSpec base = mf_style_preset(pid);
        MfThemeSpec reskinned = mf_style_from_oklch_seed(155.0f, 0.19f, true, (MfStylePresetId)pid);
        CHECK(reskinned.preset_id == base.preset_id &&
              reskinned.material_style == base.material_style &&
              reskinned.hard_shadow == base.hard_shadow &&
              fabsf(reskinned.border_width - base.border_width) < 1e-4f &&
              reskinned.contrast_ratio >= 6.999f,
              "mf_style_from_oklch_seed preserves structure & AAA contrast");
    }

    mf_safety_reset();
    FaultTestCtx fctx = { 0, 999 };
    mf_safety_set_fault_callback(on_test_fault, &fctx);
    mf_safety_record_fault(MF_FAULT_NAN_GUARD);
    CHECK(fctx.count == 1 && fctx.last_kind == MF_FAULT_NAN_GUARD, "fault callback fires with exact kind");
    mf_safety_set_fault_callback(NULL, NULL);
    mf_safety_record_fault(MF_FAULT_NULL_GUARD);
    CHECK(fctx.count == 1, "fault callback stops firing after NULL unregister");

    /* C-ABI struct parity, AA/AAA inline helpers & corrupted style stack depth guard */
    _Static_assert(sizeof(MfOklch) == 16, "MfOklch ABI size");
    _Static_assert(sizeof(MfOklchPalette) == 240, "MfOklchPalette ABI size");
    _Static_assert(sizeof(MfThemeSpec) == 300, "MfThemeSpec ABI size");
    _Static_assert(sizeof(MfStyleStack) == 4812, "MfStyleStack ABI size");
    _Static_assert(sizeof(MfSafetyStats) == 64, "MfSafetyStats ABI size");

    CHECK(mf_oklch_meets_aa(black, white) && mf_oklch_meets_aaa(black, white), "black/white meets AA & AAA");
    CHECK(!mf_oklch_meets_aa(white, white) && !mf_oklch_meets_aaa(white, white), "white/white fails AA & AAA");

    MfOklch near_wrap = mf_oklch_lerp((MfOklch){ 0.6f, 0.15f, 359.9999f, 1.0f },
                                      (MfOklch){ 0.6f, 0.15f, 0.0f, 1.0f }, 0.5f, MF_HUE_SHORTEST);
    CHECK(near_wrap.h >= 0.0f && near_wrap.h < 360.0f, "oklch_lerp hue strictly < 360.0f");

    MfStyleStack stk;
    mf_style_stack_init(&stk, NULL);
    stk.depth = MF_STYLE_STACK_MAX_DEPTH + 5;
    CHECK(!mf_style_stack_pop(&stk) && stk.underflow_count == 1, "style_stack_pop guards corrupted depth");

    /* =====================================================================
     * 7. Microbenchmark: OKLCH Gamut-Clipped sRGB Conversion Latency
     * ===================================================================== */
    const int ITERS = 200000;
    volatile float sink = 0.0f;
    double t0 = now_ns();
    for (int i = 0; i < ITERS; i++) {
        MfOklch c = { 0.62f, 0.35f, (float)(i % 360), 1.0f };
        MfColor4 out = mf_oklch_to_srgb(c);
        sink += out.r;
    }
    double ns_per_op = (now_ns() - t0) / (double)ITERS;
    (void)sink;
    printf("  [bench] mf_oklch_to_srgb (out-of-gamut Halley clip): %.1f ns/op\n", ns_per_op);

    printf("test_oklch: %d checks PASSED\n", g_pass);
    return 0;
}
