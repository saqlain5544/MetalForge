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

/* 4-wide NEON SoA AABB frustum culling & 4-wide critical spring step (Zig references) */
size_t mf_simd_cull_rects_aabb(const float *xs, const float *ys, const float *ws, const float *hs,
                               size_t count, float cx, float cy, float cw, float ch,
                               uint8_t *out_vis);
void   mf_simd_spring_step4_crit(float x4[4], float v4[4], const float target4[4],
                                 float omega, float dt, float exp_neg_wdt);

/* =========================================================================
 * Hand-Tuned Apple Silicon ARM64 NEON Assembly Kernels (src/arm64_asm.S)
 * Darwin Mach-O arm64 ABI, strict AAPCS64 callee-saved discipline.
 * ========================================================================= */
#if defined(__aarch64__) || defined(_M_ARM64)
/* 4x unrolled 16-float/iter IEEE 754-2008 NaN-ignoring min/max (fminnm/fmaxnm + fminnmv/fmaxnmv). */
bool   mf_asm_minmax_f32(const float *data, size_t count, float *out_min, float *out_max);

/* 4-accumulator NEON FMA dot product (fmla v.4s + faddp horizontal reduction). */
float  mf_asm_dot_f32(const float *a, const float *b, size_t count);

/* 64-byte/iter NEON ASCII validator (ldp q0,q1 + ldp q2,q3 + orr + umaxv). */
bool   mf_asm_is_ascii(const uint8_t *ptr, size_t len);

/* 4-wide NEON SoA AABB frustum culling; writes 1/0 to out_vis (nullable), returns visible count. */
size_t mf_asm_cull_rects_aabb(const float *xs, const float *ys, const float *ws, const float *hs,
                              size_t count, float cx, float cy, float cw, float ch,
                              uint8_t *out_vis);

/* Branchless 4-wide NEON critically-damped analytical spring step (~12 NEON instructions). */
void   mf_asm_spring_step4_crit(float x4[4], float v4[4], const float target4[4],
                                float omega, float dt, float exp_neg_wdt);
#endif

#ifdef __cplusplus
}
#endif

#endif /* MF_SIMD_H */
