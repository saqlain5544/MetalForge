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
 * On aarch64, hot-path functions dispatch directly to src/arm64_asm.S kernels.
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

/* 4/8/16-wide NEON signal & numeric ops */
bool  mf_simd_minmax_f32(const float *data, size_t count, float *out_min, float *out_max);
void  mf_simd_ema_smooth(const float *input, float *output, size_t count, float alpha);
float mf_simd_dot4(const float a[4], const float b[4]);
float mf_simd_dot_f32(const float *a, const float *b, size_t count);
void  mf_simd_lerp_batch(const float *a, const float *b, float *out, size_t count, float t);

/* 128-byte/iter NEON ASCII fast check */
bool mf_simd_is_ascii(const uint8_t *ptr, size_t len);

/* 8-wide NEON SoA AABB frustum culling & 4-wide critical spring step */
size_t mf_simd_cull_rects_aabb(const float *xs, const float *ys, const float *ws, const float *hs,
                               size_t count, float cx, float cy, float cw, float ch,
                               uint8_t *out_vis);
void   mf_simd_spring_step4_crit(float x4[4], float v4[4], const float target4[4],
                                 float omega, float dt, float exp_neg_wdt);

/* =========================================================================
 * Hand-Tuned Apple Silicon ARM64 NEON Assembly Kernels (src/arm64_asm.S)
 * 19 pure-leaf Darwin Mach-O arm64 kernels, strict AAPCS64 discipline
 * (caller-saved x0-x15, v0-v7, v16-v31 only; never touches x18-x28 or d8-d15).
 * ========================================================================= */
#if defined(__aarch64__) || defined(_M_ARM64)
/* 1. 4x unrolled 16-float/iter finite-only NaN/Inf-skipping min/max (facge+orn+fminnm/fmaxnm). */
bool     mf_asm_minmax_f32(const float *data, size_t count, float *out_min, float *out_max);

/* 2. 8-accumulator 32-float/iter NEON FMA dot product (fmla v.4s + faddp horizontal reduction). */
float    mf_asm_dot_f32(const float *a, const float *b, size_t count);

/* 3. 128-byte/iter NEON ASCII validator (ldp x4 + OR-tree + single umaxv/branch per 128B). */
bool     mf_asm_is_ascii(const uint8_t *ptr, size_t len);

/* 4. 8-wide unrolled NEON SoA AABB frustum culling; writes 1/0 to out_vis (nullable), returns visible count. */
size_t   mf_asm_cull_rects_aabb(const float *xs, const float *ys, const float *ws, const float *hs,
                                size_t count, float cx, float cy, float cw, float ch,
                                uint8_t *out_vis);

/* 5. Branchless 4-wide NEON critically-damped analytical spring step (~12 NEON instructions). */
void     mf_asm_spring_step4_crit(float x4[4], float v4[4], const float target4[4],
                                  float omega, float dt, float exp_neg_wdt);

/* 6. 16-float/iter FMA linear interpolation out[i] = a[i] + (b[i] - a[i]) * t (in-place safe). */
void     mf_asm_lerp_f32(const float *a, const float *b, float *out, size_t count, float t);

/* 7. 4-color/iter NEON RGBA premultiply in-place (sanitizes NaN/Inf, clamps [0,1], preserves alpha). */
void     mf_asm_premultiply_rgba_f32(float *rgba, size_t count);

/* 8. 4-color/iter NEON Porter-Duff SrcOver alpha blend (out = src_eff + dst * (1 - sa), in-place safe). */
void     mf_asm_alpha_blend_rgba_f32(const float *src, float *dst, size_t count, bool premultiply_src);

/* 9. Pure-register NEON 4x4 column-major matrix multiply (alias-safe for out==a / out==b). */
void     mf_asm_mat4_mul(const float a[16], const float b[16], float out[16]);

/* 10. 4-vec4/iter NEON column-major mat4 * vec4 batch transform (alias-safe). */
void     mf_asm_mat4_mul_vec4_batch(const float mat[16], const float *in4, float *out4, size_t count);

/* 11. 16-float/iter NEON audio bus mix-add: dst[i] += src[i] * gain (in-place safe). */
void     mf_asm_audio_mix_add_f32(float *dst, const float *src, size_t count, float gain);

/* 12. Single-pass 16-float/iter stereo peak (fabs+fmaxnm) + sum-of-squares (fmla) metering (nullable r/outs). */
void     mf_asm_audio_peak_rms_f32(const float *l, const float *r, size_t count,
                                   float *out_peak_l, float *out_peak_r,
                                   float *out_sumsq_l, float *out_sumsq_r);

/* 13. 8/4-wide NEON Radix-2 complex butterfly inner loop (a=[0..half_len), b=[half_len..2*half_len)). */
void     mf_asm_fft_butterfly_f32(float *re, float *im, const float *wr, const float *wi, size_t half_len);

/* 14. 8-u32/iter NEON Hillis-Steele exclusive prefix sum returning total wrapping sum (in-place safe). */
uint32_t mf_asm_scan_exclusive_u32(const uint32_t *in, uint32_t *out, size_t count);

/* 15. Single-pass 4-way unrolled 4x256-bucket LSD radix histogram builder (zeroes hist[1024] first). */
void     mf_asm_radix_hist4_u32(const uint32_t *keys, size_t count, uint32_t hist[1024]);

/* 16. 4x unrolled ARM64 integer FNV-1a 64-bit hash (prime 0x100000001b3 kept in register). */
uint64_t mf_asm_fnv1a_u64(const uint8_t *ptr, size_t len, uint64_t seed);

/* 17. 64-byte/iter NEON newline scanner; writes base_offset+i up to max_out (nullable), returns total count. */
size_t   mf_asm_find_newlines(const uint8_t *ptr, size_t len, uint32_t base_offset,
                              uint32_t *out_offsets, size_t max_out);

/* 18. 4x unrolled printable ASCII (0x20..0x7E + '\t') check + LUT advance sum for text measurement. */
bool     mf_asm_ascii_advance_f32(const uint8_t *utf8, size_t len, const float lut[128],
                                  float letter_spacing, float word_spacing, float *out_adv);

/* 19. 128-byte/iter stp q0,q0 cache-line zeroing with 64/16/8/4/1-byte tails. */
void     mf_asm_mem_zero_128(void *ptr, size_t bytes);
#endif

#ifdef __cplusplus
}
#endif

#endif /* MF_SIMD_H */
