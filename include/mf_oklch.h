#ifndef MF_OKLCH_H
#define MF_OKLCH_H

#include "mf_simd.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * MetalForge v5.0 Perceptual OKLCH Color Engine, Halley-Newton sRGB Gamut
 * Clipping, APCA/WCAG 2.1 Contrast Solver & Harmonious Palette Generator
 * (src/oklch.zig). Zero heap allocations, NaN/Inf/NULL-proof.
 * ========================================================================= */

typedef struct {
    float l; /* Perceptual lightness [0.0, 1.0] */
    float c; /* Chroma >= 0.0 */
    float h; /* Hue angle in degrees [0.0, 360.0) */
    float a; /* Alpha [0.0, 1.0] */
} MfOklch;

typedef enum {
    MF_HUE_SHORTEST   = 0,
    MF_HUE_LONGEST    = 1,
    MF_HUE_INCREASING = 2,
    MF_HUE_DECREASING = 3
} MfHueInterp;

typedef struct {
    MfColor4 bg;
    MfColor4 surface;
    MfColor4 elevated;
    MfColor4 overlay;
    MfColor4 border;
    MfColor4 ink_primary;
    MfColor4 ink_secondary;
    MfColor4 ink_muted;
    MfColor4 accent;
    MfColor4 accent_hover;
    MfColor4 accent_secondary;
    MfColor4 accent_tertiary;
    MfColor4 success;
    MfColor4 warning;
    MfColor4 danger;
} MfOklchPalette;

/* Analytic + Halley-Newton sRGB gamut intersection: strictly preserves
 * perceptual lightness L and hue H while clamping chroma C onto the exact
 * sRGB gamut boundary (zero shifted hues). */
MfOklch  mf_oklch_gamut_clip(MfOklch oklch);

/* Exact Björn Ottosson OKLCH <-> sRGB conversions (gamut-clipped on output). */
MfColor4 mf_oklch_to_linear_srgb(MfOklch oklch);
MfColor4 mf_oklch_to_srgb(MfOklch oklch);
MfOklch  mf_srgb_to_oklch(MfColor4 srgb);

/* Perceptual OKLCH hue interpolation with powerless achromatic hue handling. */
MfOklch  mf_oklch_lerp(MfOklch a, MfOklch b, float t, MfHueInterp mode);

/* Convenience sRGB -> OKLCH shortest-arc lerp -> gamut-clipped sRGB. */
MfColor4 mf_color_oklch_lerp(MfColor4 a, MfColor4 b, float t);

/* Exact WCAG 2.1 contrast ratio in [1.0, 21.0]. */
float    mf_oklch_contrast_wcag(MfColor4 fg, MfColor4 bg);

static inline bool mf_oklch_meets_aa(MfColor4 fg, MfColor4 bg) {
    return mf_oklch_contrast_wcag(fg, bg) >= 4.5f;
}

static inline bool mf_oklch_meets_aaa(MfColor4 fg, MfColor4 bg) {
    return mf_oklch_contrast_wcag(fg, bg) >= 7.0f;
}

/* Exact APCA-W3 (0.0.98G-4g) perceptual contrast Lc in [-108, +106].
 * Positive = dark text on light bg; Negative = light text on dark bg. */
float    mf_oklch_contrast_apca(MfColor4 text, MfColor4 bg);

/* Binary-searches lightness L along the OKLCH axis to guarantee WCAG contrast
 * >= min_wcag_ratio against bg while preserving hue & chroma. */
MfOklch  mf_oklch_ensure_contrast(MfOklch fg, MfColor4 bg, float min_wcag_ratio);

/* Generates a perceptually uniform 11-step tonal ramp (50, 100..900, 950)
 * from lightest (index 0) to darkest (index 10). Safe on NULL out_11. */
void     mf_oklch_tonal_ramp(float hue_deg, float chroma, MfColor4 out_11[11]);

/* Generates a complete WCAG AA/AAA-verified harmonious UI color palette from
 * a single OKLCH seed hue & chroma for dark or light mode. */
MfOklchPalette mf_oklch_palette_from_seed(float hue_deg, float chroma, bool dark);

#ifdef __cplusplus
}
#endif

#endif /* MF_OKLCH_H */
