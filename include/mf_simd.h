#ifndef MF_SIMD_H
#define MF_SIMD_H

#include "mf_layout.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * ARM64 NEON SIMD Color, Geometry, Signal & Text Primitives (src/simd.zig)
 * Zero heap allocations, finite-safe (NaN/Inf guarded), 4-wide / 16-wide NEON.
 * ========================================================================= */
typedef struct {
    float r, g, b, a;
} MfColor4;

/* Perceptually uniform Oklab & sRGB color operations */
MfColor4 mf_color_srgb_to_linear(MfColor4 srgb);
MfColor4 mf_color_linear_to_srgb(MfColor4 lin);
MfColor4 mf_color_oklab_lerp(MfColor4 a, MfColor4 b, float t);

/* 4-wide NEON batch premultiply & Porter-Duff SrcOver alpha blend */
void mf_simd_alpha_blend_batch(const MfColor4 *src, MfColor4 *dst, size_t count, bool premultiply_src);
void mf_simd_premultiply_batch(MfColor4 *colors, size_t count);

/* 4-wide NEON spatial / geometry batch ops */
/* Tests N rects against `clip`; writes 1/0 into `out_visible` (nullable) and returns visible count. */
size_t  mf_simd_cull_rects(const MfRect *rects, size_t count, MfRect clip, uint8_t *out_visible);
/* 4-wide AABB hit test (back-to-front / topmost wins); returns matching index or -1. */
int32_t mf_simd_hit_test_first(const MfRect *rects, size_t count, float px, float py);

/* 4/8-wide NEON signal & numeric ops */
bool  mf_simd_minmax_f32(const float *data, size_t count, float *out_min, float *out_max);
void  mf_simd_ema_smooth(const float *input, float *output, size_t count, float alpha);
float mf_simd_dot4(const float a[4], const float b[4]);
float mf_simd_dot_f32(const float *a, const float *b, size_t count);
void  mf_simd_lerp_batch(const float *a, const float *b, float *out, size_t count, float t);

/* 16-byte NEON ASCII fast check */
bool mf_simd_is_ascii(const uint8_t *ptr, size_t len);

#ifdef __cplusplus
}
#endif

#endif /* MF_SIMD_H */
