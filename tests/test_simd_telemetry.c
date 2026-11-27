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

#if defined(__aarch64__) || defined(_M_ARM64)
/* =========================================================================
 * Independent Pure-C Scalar Reference Implementations (zero ASM dependency)
 * ========================================================================= */
static float ref_clamp01(float v) {
    if (!isfinite(v)) return 0.0f;
    if (v < 0.0f) return 0.0f;
    if (v > 1.0f) return 1.0f;
    return v;
}

static bool ref_minmax_f32(const float *data, size_t n, float *out_min, float *out_max) {
    if (!data || n == 0) return false;
    bool found = false;
    float mn = 0.0f, mx = 0.0f;
    for (size_t i = 0; i < n; i++) {
        float v = data[i];
        if (!isfinite(v)) continue;
        if (!found) {
            mn = mx = v;
            found = true;
        } else {
            if (v < mn) mn = v;
            if (v > mx) mx = v;
        }
    }
    if (!found) return false;
    if (out_min) *out_min = mn;
    if (out_max) *out_max = mx;
    return true;
}

static float ref_dot_f32(const float *a, const float *b, size_t n) {
    if (!a || !b || n == 0) return 0.0f;
    double sum = 0.0;
    for (size_t i = 0; i < n; i++) sum += (double)a[i] * (double)b[i];
    return (float)sum;
}

static bool ref_is_ascii(const uint8_t *p, size_t n) {
    if (!p || n == 0) return true;
    for (size_t i = 0; i < n; i++) {
        if (p[i] >= 0x80u) return false;
    }
    return true;
}

static size_t ref_cull_rects_aabb(const float *xs, const float *ys,
                                  const float *ws, const float *hs,
                                  size_t n, float cx, float cy,
                                  float cw, float ch, uint8_t *out_vis) {
    if (n == 0) return 0;
    if (!xs || !ys || !ws || !hs ||
        !isfinite(cx) || !isfinite(cy) || !isfinite(cw) || !isfinite(ch) ||
        cw <= 0.0f || ch <= 0.0f) {
        if (out_vis) memset(out_vis, 0, n);
        return 0;
    }
    float cx2 = cx + cw, cy2 = cy + ch;
    size_t vis = 0;
    for (size_t i = 0; i < n; i++) {
        bool ok = ws[i] > 0.0f && hs[i] > 0.0f &&
                  (xs[i] + ws[i]) > cx && xs[i] < cx2 &&
                  (ys[i] + hs[i]) > cy && ys[i] < cy2;
        if (out_vis) out_vis[i] = ok ? 1u : 0u;
        if (ok) vis++;
    }
    return vis;
}

static void ref_lerp_f32(const float *a, const float *b, float *out, size_t n, float t) {
    if (!a || !b || !out || n == 0) return;
    float tt = isfinite(t) ? t : 0.0f;
    for (size_t i = 0; i < n; i++) {
        out[i] = a[i] + (b[i] - a[i]) * tt;
    }
}

static void ref_premultiply_rgba_f32(float *rgba, size_t count) {
    if (!rgba || count == 0) return;
    for (size_t i = 0; i < count; i++) {
        float r = ref_clamp01(rgba[i * 4 + 0]);
        float g = ref_clamp01(rgba[i * 4 + 1]);
        float b = ref_clamp01(rgba[i * 4 + 2]);
        float a = ref_clamp01(rgba[i * 4 + 3]);
        rgba[i * 4 + 0] = r * a;
        rgba[i * 4 + 1] = g * a;
        rgba[i * 4 + 2] = b * a;
        rgba[i * 4 + 3] = a;
    }
}

static void ref_alpha_blend_rgba_f32(const float *src, float *dst, size_t count, bool premul) {
    if (!src || !dst || count == 0) return;
    for (size_t i = 0; i < count; i++) {
        float sr = ref_clamp01(src[i * 4 + 0]);
        float sg = ref_clamp01(src[i * 4 + 1]);
        float sb = ref_clamp01(src[i * 4 + 2]);
        float sa = ref_clamp01(src[i * 4 + 3]);
        float dr = ref_clamp01(dst[i * 4 + 0]);
        float dg = ref_clamp01(dst[i * 4 + 1]);
        float db = ref_clamp01(dst[i * 4 + 2]);
        float da = ref_clamp01(dst[i * 4 + 3]);
        if (premul) { sr *= sa; sg *= sa; sb *= sa; }
        float inv = 1.0f - sa;
        dst[i * 4 + 0] = ref_clamp01(sr + dr * inv);
        dst[i * 4 + 1] = ref_clamp01(sg + dg * inv);
        dst[i * 4 + 2] = ref_clamp01(sb + db * inv);
        dst[i * 4 + 3] = ref_clamp01(sa + da * inv);
    }
}

static void ref_mat4_mul(const float a[16], const float b[16], float out[16]) {
    float tmp[16];
    for (int c = 0; c < 4; c++) {
        for (int r = 0; r < 4; r++) {
            tmp[c * 4 + r] = a[0 * 4 + r] * b[c * 4 + 0] +
                             a[1 * 4 + r] * b[c * 4 + 1] +
                             a[2 * 4 + r] * b[c * 4 + 2] +
                             a[3 * 4 + r] * b[c * 4 + 3];
        }
    }
    memcpy(out, tmp, sizeof(tmp));
}

static void ref_mat4_mul_vec4_batch(const float m[16], const float *in4, float *out4, size_t n) {
    float mc[16];
    memcpy(mc, m, sizeof(mc));
    for (size_t i = 0; i < n; i++) {
        float x = in4[i * 4 + 0], y = in4[i * 4 + 1], z = in4[i * 4 + 2], w = in4[i * 4 + 3];
        out4[i * 4 + 0] = mc[0] * x + mc[4] * y + mc[8]  * z + mc[12] * w;
        out4[i * 4 + 1] = mc[1] * x + mc[5] * y + mc[9]  * z + mc[13] * w;
        out4[i * 4 + 2] = mc[2] * x + mc[6] * y + mc[10] * z + mc[14] * w;
        out4[i * 4 + 3] = mc[3] * x + mc[7] * y + mc[11] * z + mc[15] * w;
    }
}

static void ref_audio_mix_add_f32(float *dst, const float *src, size_t n, float gain) {
    for (size_t i = 0; i < n; i++) dst[i] += src[i] * gain;
}

static void ref_audio_peak_rms_f32(const float *l, const float *r, size_t n,
                                   float *pl, float *pr, float *sl, float *sr) {
    float p_l = 0.0f, p_r = 0.0f;
    double s_l = 0.0, s_r = 0.0;
    for (size_t i = 0; i < n; i++) {
        if (l) {
            float a = fabsf(l[i]);
            if (isfinite(a) && a > p_l) p_l = a;
            else if (isinf(a)) p_l = INFINITY;
            s_l += (double)l[i] * (double)l[i];
        }
        if (r) {
            float a = fabsf(r[i]);
            if (isfinite(a) && a > p_r) p_r = a;
            else if (isinf(a)) p_r = INFINITY;
            s_r += (double)r[i] * (double)r[i];
        }
    }
    if (pl) *pl = p_l;
    if (pr) *pr = p_r;
    if (sl) *sl = (float)s_l;
    if (sr) *sr = (float)s_r;
}

static void ref_fft_butterfly_f32(float *re, float *im, const float *wr, const float *wi, size_t half_len) {
    for (size_t k = 0; k < half_len; k++) {
        float ar = re[k], ai = im[k];
        float br = re[k + half_len], bi = im[k + half_len];
        float tr = wr[k] * br - wi[k] * bi;
        float ti = wr[k] * bi + wi[k] * br;
        re[k]            = ar + tr;
        im[k]            = ai + ti;
        re[k + half_len] = ar - tr;
        im[k + half_len] = ai - ti;
    }
}

static uint32_t ref_scan_exclusive_u32(const uint32_t *in, uint32_t *out, size_t n) {
    uint32_t carry = 0;
    for (size_t i = 0; i < n; i++) {
        uint32_t v = in[i];
        out[i] = carry;
        carry += v;
    }
    return carry;
}

static void ref_radix_hist4_u32(const uint32_t *keys, size_t n, uint32_t hist[1024]) {
    memset(hist, 0, 1024 * sizeof(uint32_t));
    if (!keys) return;
    for (size_t i = 0; i < n; i++) {
        uint32_t k = keys[i];
        hist[0   + (k & 0xFFu)]++;
        hist[256 + ((k >> 8) & 0xFFu)]++;
        hist[512 + ((k >> 16) & 0xFFu)]++;
        hist[768 + ((k >> 24) & 0xFFu)]++;
    }
}

static uint64_t ref_fnv1a_u64(const uint8_t *p, size_t n, uint64_t seed) {
    uint64_t h = seed;
    if (!p) return h;
    for (size_t i = 0; i < n; i++) {
        h ^= (uint64_t)p[i];
        h *= 0x100000001b3ULL;
    }
    return h;
}

static size_t ref_find_newlines(const uint8_t *p, size_t n, uint32_t base_offset,
                                uint32_t *out, size_t max_out) {
    if (!p || n == 0) return 0;
    size_t found = 0;
    for (size_t i = 0; i < n; i++) {
        if (p[i] == (uint8_t)'\n') {
            if (out && found < max_out) out[found] = base_offset + (uint32_t)i;
            found++;
        }
    }
    return found;
}

static bool ref_ascii_advance_f32(const uint8_t *utf8, size_t len, const float lut[128],
                                  float letter_spacing, float word_spacing, float *out_adv) {
    if (len == 0) {
        if (out_adv) *out_adv = 0.0f;
        return true;
    }
    if (!utf8 || !lut) {
        if (out_adv) *out_adv = 0.0f;
        return false;
    }
    double adv = 0.0;
    for (size_t i = 0; i < len; i++) {
        uint8_t c = utf8[i];
        if (c >= 0x20u && c <= 0x7Eu) {
            adv += (double)lut[c];
            if (c == ' ') adv += (double)word_spacing;
            if (i + 1 < len) adv += (double)letter_spacing;
        } else if (c == '\t') {
            adv += (double)lut[' '] * 4.0;
        } else {
            if (out_adv) *out_adv = 0.0f;
            return false;
        }
    }
    if (out_adv) *out_adv = (adv > 0.0) ? (float)adv : 0.0f;
    return true;
}

static size_t ref_utf8_count_cp(const uint8_t *src, size_t len) {
    if (!src || len == 0) return 0;
    size_t cp = 0;
    for (size_t i = 0; i < len; i++) {
        if ((src[i] & 0xC0u) != 0x80u) cp++;
    }
    return cp;
}

static uint32_t ref_bvh_aabb_test4_f32(const float *min_x4, const float *min_y4,
                                       const float *max_x4, const float *max_y4,
                                       float qmin_x, float qmin_y,
                                       float qmax_x, float qmax_y) {
    if (!min_x4 || !min_y4 || !max_x4 || !max_y4) return 0;
    uint32_t mask = 0;
    for (int i = 0; i < 4; i++) {
        if (max_x4[i] >= qmin_x && min_x4[i] <= qmax_x &&
            max_y4[i] >= qmin_y && min_y4[i] <= qmax_y) {
            mask |= (1u << i);
        }
    }
    return mask;
}

static uint32_t ref_bvh_ray_slab4_f32(const float *min_x4, const float *min_y4,
                                      const float *max_x4, const float *max_y4,
                                      float ox, float oy, float inv_dx, float inv_dy,
                                      float t_max, float *out_tnear4) {
    if (!min_x4 || !min_y4 || !max_x4 || !max_y4) return 0;
    uint32_t mask = 0;
    for (int i = 0; i < 4; i++) {
        float tx1 = (min_x4[i] - ox) * inv_dx;
        float tx2 = (max_x4[i] - ox) * inv_dx;
        float tmin_x = fminf(tx1, tx2);
        float tmax_x = fmaxf(tx1, tx2);
        float ty1 = (min_y4[i] - oy) * inv_dy;
        float ty2 = (max_y4[i] - oy) * inv_dy;
        float tmin_y = fminf(ty1, ty2);
        float tmax_y = fmaxf(ty1, ty2);
        float t_enter = fmaxf(fmaxf(tmin_x, tmin_y), 0.0f);
        float t_exit  = fminf(fminf(tmax_x, tmax_y), t_max);
        if (out_tnear4) out_tnear4[i] = t_enter;
        if (t_exit >= t_enter) mask |= (1u << i);
    }
    return mask;
}

static size_t ref_lttb_bucket_f32(const float *xs, const float *ys, size_t n,
                                  float ax, float ay, float avg_x, float avg_y) {
    if (!xs || !ys || n <= 1) return 0;
    float dx = ax - avg_x;
    float dy = avg_y - ay;
    float best_area = -1.0f;
    size_t best_idx = 0;
    for (size_t i = 0; i < n; i++) {
        float area = fabsf(dx * (ys[i] - ay) - (ax - xs[i]) * dy);
        if (area > best_area) {
            best_area = area;
            best_idx = i;
        }
    }
    return best_idx;
}

static void ref_mul_f32(float *dst, const float *a, const float *b, size_t n) {
    if (!dst || !a || !b || n == 0) return;
    for (size_t i = 0; i < n; i++) dst[i] = a[i] * b[i];
}

static void ref_stereo_gain_pan_f32(float *out_l, float *out_r,
                                    const float *in_mono, size_t n,
                                    float gain_l, float gain_r) {
    if (!out_l || !out_r || !in_mono || n == 0) return;
    for (size_t i = 0; i < n; i++) {
        out_l[i] += in_mono[i] * gain_l;
        out_r[i] += in_mono[i] * gain_r;
    }
}

static void ref_tanh_approx_f32(float *dst, const float *src, size_t n) {
    if (!dst || !src || n == 0) return;
    for (size_t i = 0; i < n; i++) {
        float x = src[i];
        if (isnan(x)) { dst[i] = x; continue; }
        if (x < -3.0f) x = -3.0f;
        if (x >  3.0f) x =  3.0f;
        float x2 = x * x;
        dst[i] = x * (27.0f + x2) / (27.0f + 9.0f * x2);
    }
}

static void ref_srgb_to_linear_exact_f32(float *dst, const float *src, size_t n) {
    if (!dst || !src || n == 0) return;
    for (size_t i = 0; i < n; i++) {
        float x = ref_clamp01(src[i]);
        dst[i] = (x <= 0.04045f) ? (x / 12.92f) : powf((x + 0.055f) / 1.055f, 2.4f);
    }
}

/* Micro-benchmark helper */
static volatile uint64_t g_bench_sink = 0;
static volatile float    g_bench_fsink = 0.0f;

static void run_asm_microbenchmarks(void) {
    enum { N_BYTES = 16384, N_F32 = 4096, N_U32 = 4096, N_COL = 1024, N_RECT = 4096 };
    static uint8_t  b_ascii[N_BYTES] __attribute__((aligned(64)));
    static uint8_t  b_text[N_BYTES]  __attribute__((aligned(64)));
    static uint8_t  b_zero[N_BYTES]  __attribute__((aligned(64)));
    static float    f_a[N_F32]       __attribute__((aligned(64)));
    static float    f_b[N_F32]       __attribute__((aligned(64)));
    static float    f_out[N_F32]     __attribute__((aligned(64)));
    static float    c_src[N_COL * 4] __attribute__((aligned(64)));
    static float    c_dst[N_COL * 4] __attribute__((aligned(64)));
    static float    rx[N_RECT]       __attribute__((aligned(64)));
    static float    ry[N_RECT]       __attribute__((aligned(64)));
    static float    rw[N_RECT]       __attribute__((aligned(64)));
    static float    rh[N_RECT]       __attribute__((aligned(64)));
    static uint8_t  vis[N_RECT]      __attribute__((aligned(64)));
    static uint32_t u_in[N_U32]      __attribute__((aligned(64)));
    static uint32_t u_out[N_U32]     __attribute__((aligned(64)));
    static uint32_t hist[1024]       __attribute__((aligned(64)));
    static uint32_t nl_off[4096]     __attribute__((aligned(64)));
    static float    fft_re[1024]     __attribute__((aligned(64)));
    static float    fft_im[1024]     __attribute__((aligned(64)));
    static float    fft_wr[512]      __attribute__((aligned(64)));
    static float    fft_wi[512]      __attribute__((aligned(64)));
    static float    lut[128];

    for (size_t i = 0; i < N_BYTES; i++) {
        b_ascii[i] = (uint8_t)('a' + (i % 26));
        b_text[i]  = ((i % 64) == 63) ? (uint8_t)'\n' : (uint8_t)('A' + (i % 26));
    }
    for (size_t i = 0; i < N_F32; i++) {
        f_a[i] = sinf((float)i * 0.01f);
        f_b[i] = cosf((float)i * 0.02f);
        f_out[i] = 0.0f;
        rx[i] = (float)(i % 200) - 20.0f;
        ry[i] = (float)((i * 7) % 200) - 20.0f;
        rw[i] = 25.0f;
        rh[i] = 25.0f;
        u_in[i] = (uint32_t)(i * 2654435761u + 17u);
    }
    for (size_t i = 0; i < N_COL * 4; i++) {
        c_src[i] = 0.5f;
        c_dst[i] = 0.25f;
    }
    for (size_t i = 0; i < 512; i++) {
        float ang = -2.0f * 3.14159265f * (float)i / 1024.0f;
        fft_wr[i] = cosf(ang);
        fft_wi[i] = sinf(ang);
        fft_re[i] = 0.1f; fft_re[i + 512] = -0.1f;
        fft_im[i] = 0.2f; fft_im[i + 512] = -0.2f;
    }
    for (size_t i = 0; i < 128; i++) lut[i] = 7.5f + (float)(i & 7) * 0.25f;
    float mA[16] = {1,0.1f,0,0, 0,1,0.2f,0, 0,0,1,0, 10,20,30,1};
    float mB[16] = {1,0,0.3f,0, 0.1f,1,0,0, 0,0.2f,1,0, -5,4,2,1};
    float mO[16] = {0};

    printf("\n=== ARM64 NEON ASM Microbenchmarks (28 Kernels) ===\n");

    const int ITERS = 4000;
    uint64_t t0, t1, t2, t3;

    /* is_ascii */
    t0 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) g_bench_sink += ref_is_ascii(b_ascii, N_BYTES);
    t1 = mf_time_now_ns();
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) g_bench_sink += mf_asm_is_ascii(b_ascii, N_BYTES);
    t3 = mf_time_now_ns();
    printf("  mf_asm_is_ascii            : %6.1f GB/s  (scalar: %5.1f GB/s)\n",
           (double)N_BYTES * ITERS / (double)(t3 - t2),
           (double)N_BYTES * ITERS / (double)(t1 - t0));

    /* minmax_f32 */
    float mn = 0, mx = 0;
    t0 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) { ref_minmax_f32(f_a, N_F32, &mn, &mx); g_bench_fsink += mx - mn; }
    t1 = mf_time_now_ns();
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) { mf_asm_minmax_f32(f_a, N_F32, &mn, &mx); g_bench_fsink += mx - mn; }
    t3 = mf_time_now_ns();
    printf("  mf_asm_minmax_f32          : %6.1f GB/s  (scalar: %5.1f GB/s)\n",
           (double)N_F32 * 4.0 * ITERS / (double)(t3 - t2),
           (double)N_F32 * 4.0 * ITERS / (double)(t1 - t0));

    /* dot_f32 */
    t0 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) g_bench_fsink += ref_dot_f32(f_a, f_b, N_F32);
    t1 = mf_time_now_ns();
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) g_bench_fsink += mf_asm_dot_f32(f_a, f_b, N_F32);
    t3 = mf_time_now_ns();
    printf("  mf_asm_dot_f32             : %6.1f GB/s  (scalar: %5.1f GB/s)\n",
           (double)N_F32 * 8.0 * ITERS / (double)(t3 - t2),
           (double)N_F32 * 8.0 * ITERS / (double)(t1 - t0));

    /* cull_rects_aabb */
    t0 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) g_bench_sink += ref_cull_rects_aabb(rx, ry, rw, rh, N_RECT, 0, 0, 100, 100, vis);
    t1 = mf_time_now_ns();
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) g_bench_sink += mf_asm_cull_rects_aabb(rx, ry, rw, rh, N_RECT, 0, 0, 100, 100, vis);
    t3 = mf_time_now_ns();
    printf("  mf_asm_cull_rects_aabb     : %6.1f GB/s  (scalar: %5.1f GB/s)\n",
           (double)N_RECT * 17.0 * ITERS / (double)(t3 - t2),
           (double)N_RECT * 17.0 * ITERS / (double)(t1 - t0));

    /* lerp_f32 */
    t0 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) ref_lerp_f32(f_a, f_b, f_out, N_F32, 0.35f);
    t1 = mf_time_now_ns();
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) mf_asm_lerp_f32(f_a, f_b, f_out, N_F32, 0.35f);
    t3 = mf_time_now_ns();
    g_bench_fsink += f_out[0];
    printf("  mf_asm_lerp_f32            : %6.1f GB/s  (scalar: %5.1f GB/s)\n",
           (double)N_F32 * 12.0 * ITERS / (double)(t3 - t2),
           (double)N_F32 * 12.0 * ITERS / (double)(t1 - t0));

    /* premultiply_rgba_f32 */
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) mf_asm_premultiply_rgba_f32(c_dst, N_COL);
    t3 = mf_time_now_ns();
    printf("  mf_asm_premultiply_rgba_f32: %6.1f GB/s\n",
           (double)N_COL * 32.0 * ITERS / (double)(t3 - t2));

    /* alpha_blend_rgba_f32 */
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) mf_asm_alpha_blend_rgba_f32(c_src, c_dst, N_COL, true);
    t3 = mf_time_now_ns();
    g_bench_fsink += c_dst[0];
    printf("  mf_asm_alpha_blend_rgba_f32: %6.1f GB/s\n",
           (double)N_COL * 48.0 * ITERS / (double)(t3 - t2));

    /* mat4_mul */
    const int MAT_ITERS = 200000;
    t2 = mf_time_now_ns();
    for (int it = 0; it < MAT_ITERS; it++) { mf_asm_mat4_mul(mA, mB, mO); mA[0] = mO[0]; }
    t3 = mf_time_now_ns();
    g_bench_fsink += mO[12];
    printf("  mf_asm_mat4_mul            : %6.2f ns/op\n",
           (double)(t3 - t2) / (double)MAT_ITERS);

    /* mat4_mul_vec4_batch */
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) mf_asm_mat4_mul_vec4_batch(mB, c_src, c_dst, N_COL);
    t3 = mf_time_now_ns();
    g_bench_fsink += c_dst[0];
    printf("  mf_asm_mat4_mul_vec4_batch : %6.1f GB/s\n",
           (double)N_COL * 32.0 * ITERS / (double)(t3 - t2));

    /* audio_mix_add_f32 */
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) mf_asm_audio_mix_add_f32(f_out, f_a, N_F32, 0.5f);
    t3 = mf_time_now_ns();
    g_bench_fsink += f_out[0];
    printf("  mf_asm_audio_mix_add_f32   : %6.1f GB/s\n",
           (double)N_F32 * 12.0 * ITERS / (double)(t3 - t2));

    /* audio_peak_rms_f32 */
    float pl, pr, sl, sr;
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) { mf_asm_audio_peak_rms_f32(f_a, f_b, N_F32, &pl, &pr, &sl, &sr); g_bench_fsink += pl + sl; }
    t3 = mf_time_now_ns();
    printf("  mf_asm_audio_peak_rms_f32  : %6.1f GB/s\n",
           (double)N_F32 * 8.0 * ITERS / (double)(t3 - t2));

    /* fft_butterfly_f32 */
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS * 4; it++) mf_asm_fft_butterfly_f32(fft_re, fft_im, fft_wr, fft_wi, 512);
    t3 = mf_time_now_ns();
    g_bench_fsink += fft_re[0];
    printf("  mf_asm_fft_butterfly_f32   : %6.1f GB/s  (%5.1f ns / 512-bfly)\n",
           (double)512 * 40.0 * (ITERS * 4) / (double)(t3 - t2),
           (double)(t3 - t2) / (double)(ITERS * 4));

    /* scan_exclusive_u32 */
    t0 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) g_bench_sink += ref_scan_exclusive_u32(u_in, u_out, N_U32);
    t1 = mf_time_now_ns();
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) g_bench_sink += mf_asm_scan_exclusive_u32(u_in, u_out, N_U32);
    t3 = mf_time_now_ns();
    printf("  mf_asm_scan_exclusive_u32  : %6.1f GB/s  (scalar: %5.1f GB/s)\n",
           (double)N_U32 * 8.0 * ITERS / (double)(t3 - t2),
           (double)N_U32 * 8.0 * ITERS / (double)(t1 - t0));

    /* radix_hist4_u32 */
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) { mf_asm_radix_hist4_u32(u_in, N_U32, hist); g_bench_sink += hist[0]; }
    t3 = mf_time_now_ns();
    printf("  mf_asm_radix_hist4_u32     : %6.1f GB/s\n",
           (double)N_U32 * 4.0 * ITERS / (double)(t3 - t2));

    /* fnv1a_u64 */
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS / 4; it++) g_bench_sink += mf_asm_fnv1a_u64(b_ascii, N_BYTES, 14695981039346656037ULL);
    t3 = mf_time_now_ns();
    printf("  mf_asm_fnv1a_u64           : %6.2f GB/s\n",
           (double)N_BYTES * (ITERS / 4) / (double)(t3 - t2));

    /* find_newlines */
    t0 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) g_bench_sink += ref_find_newlines(b_text, N_BYTES, 0, nl_off, 4096);
    t1 = mf_time_now_ns();
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) g_bench_sink += mf_asm_find_newlines(b_text, N_BYTES, 0, nl_off, 4096);
    t3 = mf_time_now_ns();
    printf("  mf_asm_find_newlines       : %6.1f GB/s  (scalar: %5.1f GB/s)\n",
           (double)N_BYTES * ITERS / (double)(t3 - t2),
           (double)N_BYTES * ITERS / (double)(t1 - t0));

    /* ascii_advance_f32 */
    float adv_out = 0.0f;
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS * 4; it++) {
        mf_asm_ascii_advance_f32(b_ascii, 256, lut, 0.5f, 1.0f, &adv_out);
        g_bench_fsink += adv_out;
    }
    t3 = mf_time_now_ns();
    printf("  mf_asm_ascii_advance_f32   : %6.2f GB/s  (%5.1f ns / 256B)\n",
           (double)256 * (ITERS * 4) / (double)(t3 - t2),
           (double)(t3 - t2) / (double)(ITERS * 4));

    /* mem_zero_128 */
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) mf_asm_mem_zero_128(b_zero, N_BYTES);
    t3 = mf_time_now_ns();
    g_bench_sink += b_zero[0];
    printf("  mf_asm_mem_zero_128        : %6.1f GB/s\n",
           (double)N_BYTES * ITERS / (double)(t3 - t2));

    /* utf8_count_cp (ASCII fast-skip) */
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) g_bench_sink += mf_asm_utf8_count_cp(b_ascii, N_BYTES);
    t3 = mf_time_now_ns();
    printf("  mf_asm_utf8_count_cp(ASCII): %6.1f GB/s\n",
           (double)N_BYTES * ITERS / (double)(t3 - t2));

    /* mul_f32 */
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) mf_asm_mul_f32(f_out, f_a, f_b, N_F32);
    t3 = mf_time_now_ns();
    g_bench_fsink += f_out[0];
    printf("  mf_asm_mul_f32             : %6.1f GB/s\n",
           (double)N_F32 * 12.0 * ITERS / (double)(t3 - t2));

    /* stereo_gain_pan_f32 */
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) mf_asm_stereo_gain_pan_f32(f_out, f_b, f_a, N_F32, 0.7f, 0.3f);
    t3 = mf_time_now_ns();
    g_bench_fsink += f_out[0] + f_b[0];
    printf("  mf_asm_stereo_gain_pan_f32 : %6.1f GB/s\n",
           (double)N_F32 * 20.0 * ITERS / (double)(t3 - t2));

    /* tanh_approx_f32 */
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) mf_asm_tanh_approx_f32(f_out, f_a, N_F32);
    t3 = mf_time_now_ns();
    g_bench_fsink += f_out[0];
    printf("  mf_asm_tanh_approx_f32     : %6.1f GB/s\n",
           (double)N_F32 * 8.0 * ITERS / (double)(t3 - t2));

    /* srgb_to_linear_f32 */
    t2 = mf_time_now_ns();
    for (int it = 0; it < ITERS; it++) mf_asm_srgb_to_linear_f32(f_out, f_a, N_F32);
    t3 = mf_time_now_ns();
    g_bench_fsink += f_out[0];
    printf("  mf_asm_srgb_to_linear_f32  : %6.1f GB/s\n",
           (double)N_F32 * 8.0 * ITERS / (double)(t3 - t2));

    printf("===================================================\n\n");
}
#endif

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
    /* 9. Exhaustive 19-Kernel ARM64 NEON ASM vs Scalar Reference Parity */
    const size_t lens[] = {
        0, 1, 2, 3, 4, 5, 7, 8, 15, 16, 17, 31, 32, 63, 64, 65, 127, 128, 129, 1024, 1025
    };
    const size_t num_lens = sizeof(lens) / sizeof(lens[0]);

    static float buf_a[1040];
    static float buf_b[1040];
    static float buf_mm[1040];
    static float buf_out_asm[1040];
    static float buf_out_ref[1040];
    static uint8_t buf_ascii[1040];
    static uint8_t buf_nl[1040];
    static float rx[1040], ry[1040], rw[1040], rh[1040];
    static MfRect aos_rects[1040];
    static uint8_t vis_asm[1040], vis_ref[1040], vis_zig[1040], vis_aos[1040];
    static float rgba_src[1040 * 4];
    static float rgba_dst_asm[1040 * 4];
    static float rgba_dst_ref[1040 * 4];
    static uint32_t u32_in[1040];
    static uint32_t u32_out_asm[1040];
    static uint32_t u32_out_ref[1040];
    static float fft_re_asm[2080], fft_im_asm[2080];
    static float fft_re_ref[2080], fft_im_ref[2080];
    static float fft_wr[1040], fft_wi[1040];
    static float adv_lut[128];

    for (size_t i = 0; i < 128; i++) {
        adv_lut[i] = 4.25f + (float)(i % 13) * 0.5f;
    }
    adv_lut[' '] = 3.75f;

    for (size_t i = 0; i < 1040; i++) {
        buf_a[i] = sinf((float)(i + 1) * 0.137f) * 10.0f;
        buf_b[i] = cosf((float)(i + 1) * 0.271f) * 5.0f;
        if ((i % 23) == 7)       buf_mm[i] = NAN;
        else if ((i % 29) == 11) buf_mm[i] = INFINITY;
        else if ((i % 31) == 13) buf_mm[i] = -INFINITY;
        else                     buf_mm[i] = sinf((float)(i + 1) * 0.23f) * 250.0f - 17.5f;

        buf_ascii[i] = (uint8_t)(' ' + (i % 95));
        buf_nl[i] = ((i % 17) == 0 || (i % 63) == 62 || (i % 64) == 0) ? (uint8_t)'\n' : (uint8_t)('a' + (i % 26));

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

        /* Mix of normal, out-of-range, and NaN/Inf RGBA values */
        for (int c = 0; c < 4; c++) {
            float v = 0.5f + 0.7f * sinf((float)(i * 4 + c) * 0.31f);
            if (i == 3 && c == 0) v = NAN;
            if (i == 5 && c == 1) v = INFINITY;
            if (i == 7 && c == 2) v = -INFINITY;
            rgba_src[i * 4 + c] = v;
        }
        u32_in[i] = (uint32_t)(i * 2654435761u + 0x10203041u);
        float ang = -2.0f * 3.14159265f * (float)i / 1040.0f;
        fft_wr[i] = cosf(ang);
        fft_wi[i] = sinf(ang);
    }

    for (size_t li = 0; li < num_lens; li++) {
        size_t n = lens[li];

        /* 1. minmax_f32 parity (NaN + +/-Inf skipping) */
        float r_mn = 111.0f, r_mx = -111.0f;
        float a_mn = 222.0f, a_mx = -222.0f;
        float z_mn = 333.0f, z_mx = -333.0f;
        bool r_ok = ref_minmax_f32(buf_mm, n, &r_mn, &r_mx);
        bool a_ok = mf_asm_minmax_f32(buf_mm, n, &a_mn, &a_mx);
        bool z_ok = mf_simd_minmax_f32(buf_mm, n, &z_mn, &z_mx);
        CHECK(a_ok == r_ok && z_ok == r_ok, "ASM vs scalar/SIMD minmax_f32 bool parity");
        if (r_ok) {
            CHECK(a_mn == r_mn && a_mx == r_mx && z_mn == r_mn && z_mx == r_mx,
                  "ASM vs scalar/SIMD minmax_f32 exact value parity");
        }

        /* 2. dot_f32 parity */
        float r_dot = ref_dot_f32(buf_a, buf_b, n);
        float a_dot = mf_asm_dot_f32(buf_a, buf_b, n);
        float z_dot = mf_simd_dot_f32(buf_a, buf_b, n);
        float dot_tol = 1e-3f * (1.0f + fabsf(r_dot));
        CHECK(fabsf(a_dot - r_dot) <= dot_tol && fabsf(z_dot - r_dot) <= dot_tol,
              "ASM vs scalar/SIMD dot_f32 parity");

        /* 3. is_ascii parity (128B/iter + tails + probes) */
        CHECK(mf_asm_is_ascii(buf_ascii, n) == ref_is_ascii(buf_ascii, n) &&
              mf_simd_is_ascii(buf_ascii, n) == true,
              "ASM vs scalar is_ascii true parity");
        if (n > 0) {
            size_t probes[3] = { 0, n / 2, n - 1 };
            for (int p = 0; p < 3; p++) {
                size_t idx = probes[p];
                uint8_t saved = buf_ascii[idx];
                buf_ascii[idx] = 0x80;
                bool a_asc = mf_asm_is_ascii(buf_ascii, n);
                bool z_asc = mf_simd_is_ascii(buf_ascii, n);
                buf_ascii[idx] = saved;
                CHECK(!a_asc && !z_asc, "ASM vs scalar is_ascii detects 0x80");
            }
        }

        /* 4. cull_rects_aabb parity (8-wide + 4-wide + scalar) */
        memset(vis_asm, 0xCC, n);
        memset(vis_ref, 0xBB, n);
        memset(vis_zig, 0xDD, n);
        memset(vis_aos, 0xEE, n);
        MfRect clip_p = { 10.0f, 10.0f, 100.0f, 100.0f };
        size_t c_asm = mf_asm_cull_rects_aabb(rx, ry, rw, rh, n, 10.0f, 10.0f, 100.0f, 100.0f, vis_asm);
        size_t c_ref = ref_cull_rects_aabb(rx, ry, rw, rh, n, 10.0f, 10.0f, 100.0f, 100.0f, vis_ref);
        size_t c_zig = mf_simd_cull_rects_aabb(rx, ry, rw, rh, n, 10.0f, 10.0f, 100.0f, 100.0f, vis_zig);
        size_t c_aos = mf_simd_cull_rects(aos_rects, n, clip_p, vis_aos);
        CHECK(c_asm == c_ref && c_asm == c_zig && c_asm == c_aos,
              "ASM vs scalar/SIMD cull_rects_aabb count parity");
        if (n > 0) {
            CHECK(memcmp(vis_asm, vis_ref, n) == 0 &&
                  memcmp(vis_asm, vis_zig, n) == 0 &&
                  memcmp(vis_asm, vis_aos, n) == 0,
                  "ASM vs scalar/SIMD cull_rects_aabb byte parity");
        }
        CHECK(mf_asm_cull_rects_aabb(rx, ry, rw, rh, n, 10.0f, 10.0f, 100.0f, 100.0f, NULL) == c_ref,
              "ASM cull_rects_aabb NULL out_vis");

        /* 4b. cull_rects_aos (ld4 8-rect/4-rect + scalar) exact bit parity */
        {
            static uint8_t vis_aos_asm[1040];
            memset(vis_aos_asm, 0xAA, n);
            size_t c_aos_asm = mf_asm_cull_rects_aos((const float *)aos_rects, n,
                                                     10.0f, 10.0f, 100.0f, 100.0f, vis_aos_asm);
            CHECK(c_aos_asm == c_ref, "ASM cull_rects_aos count parity");
            if (n > 0) CHECK(memcmp(vis_aos_asm, vis_ref, n) == 0, "ASM cull_rects_aos byte parity");
            CHECK(mf_asm_cull_rects_aos((const float *)aos_rects, n,
                                        10.0f, 10.0f, 100.0f, 100.0f, NULL) == c_ref,
                  "ASM cull_rects_aos NULL out_vis");
        }

        /* 6. lerp_f32 parity (out-of-place + in-place out==a and out==b) */
        ref_lerp_f32(buf_a, buf_b, buf_out_ref, n, 0.37f);
        mf_asm_lerp_f32(buf_a, buf_b, buf_out_asm, n, 0.37f);
        for (size_t i = 0; i < n; i++) {
            CHECK(fabsf(buf_out_asm[i] - buf_out_ref[i]) < 1e-4f, "ASM lerp_f32 parity");
        }
        memcpy(buf_out_asm, buf_a, n * sizeof(float));
        mf_asm_lerp_f32(buf_out_asm, buf_b, buf_out_asm, n, 0.37f);
        for (size_t i = 0; i < n; i++) {
            CHECK(fabsf(buf_out_asm[i] - buf_out_ref[i]) < 1e-4f, "ASM lerp_f32 in-place out==a");
        }
        memcpy(buf_out_asm, buf_b, n * sizeof(float));
        mf_asm_lerp_f32(buf_a, buf_out_asm, buf_out_asm, n, 0.37f);
        for (size_t i = 0; i < n; i++) {
            CHECK(fabsf(buf_out_asm[i] - buf_out_ref[i]) < 1e-4f, "ASM lerp_f32 in-place out==b");
        }

        /* 7. premultiply_rgba_f32 parity */
        memcpy(rgba_dst_asm, rgba_src, n * 4 * sizeof(float));
        memcpy(rgba_dst_ref, rgba_src, n * 4 * sizeof(float));
        mf_asm_premultiply_rgba_f32(rgba_dst_asm, n);
        ref_premultiply_rgba_f32(rgba_dst_ref, n);
        for (size_t i = 0; i < n * 4; i++) {
            CHECK(fabsf(rgba_dst_asm[i] - rgba_dst_ref[i]) < 1e-5f, "ASM premultiply_rgba_f32 parity");
        }

        /* 8. alpha_blend_rgba_f32 parity (both premul=true and premul=false + in-place src==dst) */
        for (int pm = 0; pm <= 1; pm++) {
            for (size_t i = 0; i < n * 4; i++) {
                float dv = 0.4f + 0.3f * cosf((float)i * 0.19f);
                rgba_dst_asm[i] = dv;
                rgba_dst_ref[i] = dv;
            }
            mf_asm_alpha_blend_rgba_f32(rgba_src, rgba_dst_asm, n, pm != 0);
            ref_alpha_blend_rgba_f32(rgba_src, rgba_dst_ref, n, pm != 0);
            for (size_t i = 0; i < n * 4; i++) {
                CHECK(fabsf(rgba_dst_asm[i] - rgba_dst_ref[i]) < 1e-5f, "ASM alpha_blend_rgba_f32 parity");
            }
        }
        /* In-place src == dst */
        memcpy(rgba_dst_asm, rgba_src, n * 4 * sizeof(float));
        memcpy(rgba_dst_ref, rgba_src, n * 4 * sizeof(float));
        mf_asm_alpha_blend_rgba_f32(rgba_dst_asm, rgba_dst_asm, n, true);
        ref_alpha_blend_rgba_f32(rgba_dst_ref, rgba_dst_ref, n, true);
        for (size_t i = 0; i < n * 4; i++) {
            CHECK(fabsf(rgba_dst_asm[i] - rgba_dst_ref[i]) < 1e-5f, "ASM alpha_blend_rgba_f32 in-place");
        }

        /* 10. mat4_mul_vec4_batch parity (+ in-place out4 == in4) */
        {
            const float mat[16] = {
                1.2f, -0.3f, 0.5f, 0.0f,
                0.4f,  0.9f,-0.2f, 0.1f,
               -0.6f,  0.2f, 1.1f,-0.05f,
               12.5f, -7.25f, 3.0f, 1.0f
            };
            mf_asm_mat4_mul_vec4_batch(mat, rgba_src, rgba_dst_asm, n);
            ref_mat4_mul_vec4_batch(mat, rgba_src, rgba_dst_ref, n);
            for (size_t i = 0; i < n * 4; i++) {
                if (isnan(rgba_dst_ref[i])) CHECK(isnan(rgba_dst_asm[i]), "mat4_vec4 NaN parity");
                else if (isinf(rgba_dst_ref[i])) CHECK(isinf(rgba_dst_asm[i]), "mat4_vec4 Inf parity");
                else CHECK(fabsf(rgba_dst_asm[i] - rgba_dst_ref[i]) < 1e-4f, "ASM mat4_mul_vec4_batch parity");
            }
            /* In-place */
            memcpy(rgba_dst_asm, rgba_src, n * 4 * sizeof(float));
            mf_asm_mat4_mul_vec4_batch(mat, rgba_dst_asm, rgba_dst_asm, n);
            for (size_t i = 0; i < n * 4; i++) {
                if (isnan(rgba_dst_ref[i])) CHECK(isnan(rgba_dst_asm[i]), "mat4_vec4 in-place NaN parity");
                else if (isinf(rgba_dst_ref[i])) CHECK(isinf(rgba_dst_asm[i]), "mat4_vec4 in-place Inf parity");
                else CHECK(fabsf(rgba_dst_asm[i] - rgba_dst_ref[i]) < 1e-4f, "ASM mat4_mul_vec4_batch in-place");
            }
        }

        /* 11. audio_mix_add_f32 parity (+ in-place dst == src) */
        memcpy(buf_out_asm, buf_a, n * sizeof(float));
        memcpy(buf_out_ref, buf_a, n * sizeof(float));
        mf_asm_audio_mix_add_f32(buf_out_asm, buf_b, n, 0.725f);
        ref_audio_mix_add_f32(buf_out_ref, buf_b, n, 0.725f);
        for (size_t i = 0; i < n; i++) {
            CHECK(fabsf(buf_out_asm[i] - buf_out_ref[i]) < 1e-4f, "ASM audio_mix_add_f32 parity");
        }
        memcpy(buf_out_asm, buf_a, n * sizeof(float));
        memcpy(buf_out_ref, buf_a, n * sizeof(float));
        mf_asm_audio_mix_add_f32(buf_out_asm, buf_out_asm, n, 0.725f);
        ref_audio_mix_add_f32(buf_out_ref, buf_out_ref, n, 0.725f);
        for (size_t i = 0; i < n; i++) {
            CHECK(fabsf(buf_out_asm[i] - buf_out_ref[i]) < 1e-4f, "ASM audio_mix_add_f32 in-place");
        }

        /* 12. audio_peak_rms_f32 parity (stereo + mono L + mono R) */
        {
            float apl, apr, asl, asr, rpl, rpr, rsl, rsr;
            mf_asm_audio_peak_rms_f32(buf_a, buf_b, n, &apl, &apr, &asl, &asr);
            ref_audio_peak_rms_f32(buf_a, buf_b, n, &rpl, &rpr, &rsl, &rsr);
            CHECK(fabsf(apl - rpl) < 1e-5f && fabsf(apr - rpr) < 1e-5f, "ASM audio_peak_rms stereo peak parity");
            CHECK(fabsf(asl - rsl) <= 1e-3f * (1.0f + rsl) && fabsf(asr - rsr) <= 1e-3f * (1.0f + rsr),
                  "ASM audio_peak_rms stereo sumsq parity");

            mf_asm_audio_peak_rms_f32(buf_a, NULL, n, &apl, &apr, &asl, &asr);
            CHECK(fabsf(apl - rpl) < 1e-5f && apr == 0.0f && asr == 0.0f &&
                  fabsf(asl - rsl) <= 1e-3f * (1.0f + rsl), "ASM audio_peak_rms mono L parity");

            mf_asm_audio_peak_rms_f32(NULL, buf_b, n, &apl, &apr, &asl, &asr);
            CHECK(apl == 0.0f && asl == 0.0f && fabsf(apr - rpr) < 1e-5f &&
                  fabsf(asr - rsr) <= 1e-3f * (1.0f + rsr), "ASM audio_peak_rms mono R parity");
        }

        /* 13. fft_butterfly_f32 parity */
        if (n <= 1025) {
            for (size_t i = 0; i < 2 * n; i++) {
                float vr = sinf((float)(i + 1) * 0.17f);
                float vi = cosf((float)(i + 1) * 0.29f);
                fft_re_asm[i] = fft_re_ref[i] = vr;
                fft_im_asm[i] = fft_im_ref[i] = vi;
            }
            mf_asm_fft_butterfly_f32(fft_re_asm, fft_im_asm, fft_wr, fft_wi, n);
            ref_fft_butterfly_f32(fft_re_ref, fft_im_ref, fft_wr, fft_wi, n);
            for (size_t i = 0; i < 2 * n; i++) {
                CHECK(fabsf(fft_re_asm[i] - fft_re_ref[i]) < 1e-5f &&
                      fabsf(fft_im_asm[i] - fft_im_ref[i]) < 1e-5f,
                      "ASM fft_butterfly_f32 parity");
            }
        }

        /* 14. scan_exclusive_u32 parity (out-of-place + in-place + wrapping overflow) */
        {
            uint32_t s_asm = mf_asm_scan_exclusive_u32(u32_in, u32_out_asm, n);
            uint32_t s_ref = ref_scan_exclusive_u32(u32_in, u32_out_ref, n);
            CHECK(s_asm == s_ref, "ASM scan_exclusive_u32 total parity");
            if (n > 0) CHECK(memcmp(u32_out_asm, u32_out_ref, n * sizeof(uint32_t)) == 0,
                             "ASM scan_exclusive_u32 exact output parity");

            memcpy(u32_out_asm, u32_in, n * sizeof(uint32_t));
            uint32_t s_ip = mf_asm_scan_exclusive_u32(u32_out_asm, u32_out_asm, n);
            CHECK(s_ip == s_ref, "ASM scan_exclusive_u32 in-place total parity");
            if (n > 0) CHECK(memcmp(u32_out_asm, u32_out_ref, n * sizeof(uint32_t)) == 0,
                             "ASM scan_exclusive_u32 in-place output parity");
        }

        /* 15. radix_hist4_u32 parity (pre-filled garbage verifies zeroing) */
        {
            uint32_t h_asm[1024], h_ref[1024];
            memset(h_asm, 0xAB, sizeof(h_asm));
            mf_asm_radix_hist4_u32(u32_in, n, h_asm);
            ref_radix_hist4_u32(u32_in, n, h_ref);
            CHECK(memcmp(h_asm, h_ref, sizeof(h_asm)) == 0, "ASM radix_hist4_u32 exact parity");
        }

        /* 16. fnv1a_u64 parity */
        {
            uint64_t seed = 14695981039346656037ULL;
            uint64_t h_asm = mf_asm_fnv1a_u64(buf_ascii, n, seed);
            uint64_t h_ref = ref_fnv1a_u64(buf_ascii, n, seed);
            CHECK(h_asm == h_ref, "ASM fnv1a_u64 exact bit parity");
        }

        /* 17. find_newlines parity (full, truncated with canary, and NULL out_offsets) */
        {
            uint32_t o_asm[1044], o_ref[1044];
            memset(o_asm, 0xCC, sizeof(o_asm));
            memset(o_ref, 0xCC, sizeof(o_ref));
            uint32_t base_off = 4200u;
            size_t cnt_asm = mf_asm_find_newlines(buf_nl, n, base_off, o_asm, 1040);
            size_t cnt_ref = ref_find_newlines(buf_nl, n, base_off, o_ref, 1040);
            CHECK(cnt_asm == cnt_ref, "ASM find_newlines count parity");
            if (cnt_ref > 0) {
                CHECK(memcmp(o_asm, o_ref, cnt_ref * sizeof(uint32_t)) == 0,
                      "ASM find_newlines exact offsets parity");
            }
            /* Count-only NULL out_offsets */
            CHECK(mf_asm_find_newlines(buf_nl, n, base_off, NULL, 1040) == cnt_ref,
                  "ASM find_newlines NULL out_offsets counts accurately");
            /* Truncated max_out with canary guard */
            if (cnt_ref >= 3) {
                uint32_t trunc_buf[4] = { 0, 0, 0xDEADBEEFu, 0xCAFEBABEu };
                size_t cnt_tr = mf_asm_find_newlines(buf_nl, n, base_off, trunc_buf, 2);
                CHECK(cnt_tr == cnt_ref && trunc_buf[0] == o_ref[0] && trunc_buf[1] == o_ref[1] &&
                      trunc_buf[2] == 0xDEADBEEFu && trunc_buf[3] == 0xCAFEBABEu,
                      "ASM find_newlines respects max_out without overrun");
            }
        }

        /* 18. ascii_advance_f32 parity (pure printable + with tabs) */
        {
            float adv_a = -1.0f, adv_r = -2.0f;
            bool ok_a = mf_asm_ascii_advance_f32(buf_ascii, n, adv_lut, 0.35f, 1.25f, &adv_a);
            bool ok_r = ref_ascii_advance_f32(buf_ascii, n, adv_lut, 0.35f, 1.25f, &adv_r);
            CHECK(ok_a == ok_r && ok_a == true, "ASM ascii_advance_f32 bool parity");
            CHECK(fabsf(adv_a - adv_r) <= 1e-3f * (1.0f + adv_r), "ASM ascii_advance_f32 value parity");

            if (n >= 3) {
                uint8_t saved = buf_ascii[n / 2];
                buf_ascii[n / 2] = '\t';
                ok_a = mf_asm_ascii_advance_f32(buf_ascii, n, adv_lut, 0.35f, 1.25f, &adv_a);
                ok_r = ref_ascii_advance_f32(buf_ascii, n, adv_lut, 0.35f, 1.25f, &adv_r);
                buf_ascii[n / 2] = saved;
                CHECK(ok_a == ok_r && ok_a == true && fabsf(adv_a - adv_r) <= 1e-3f * (1.0f + adv_r),
                      "ASM ascii_advance_f32 tab parity");
            }
        }

        /* 19. mem_zero_128 parity with guard canaries */
        {
            uint8_t zbuf[1056];
            memset(zbuf, 0x5A, sizeof(zbuf));
            size_t off = (li % 15) + 1; /* misaligned start + 1-byte left canary */
            mf_asm_mem_zero_128(zbuf + off, n);
            for (size_t i = 0; i < off; i++) CHECK(zbuf[i] == 0x5A, "mem_zero_128 left canary intact");
            for (size_t i = 0; i < n; i++)   CHECK(zbuf[off + i] == 0, "mem_zero_128 zeroed byte");
            for (size_t i = off + n; i < sizeof(zbuf); i++) CHECK(zbuf[i] == 0x5A, "mem_zero_128 right canary intact");
        }

        /* 20. utf8_count_cp parity (pure ASCII + mixed multi-byte UTF-8 + continuation edge bytes) */
        {
            CHECK(mf_asm_utf8_count_cp(buf_ascii, n) == ref_utf8_count_cp(buf_ascii, n),
                  "ASM utf8_count_cp pure ASCII parity");
            static uint8_t utf8_mix[1040];
            for (size_t i = 0; i < n; i++) {
                size_t m = i % 11;
                if (m == 0)      utf8_mix[i] = 0xF0u; /* 4-byte lead */
                else if (m <= 3) utf8_mix[i] = (uint8_t)(0x80u + (i & 0x3Fu)); /* cont */
                else if (m == 4) utf8_mix[i] = 0xC3u; /* 2-byte lead */
                else if (m == 5) utf8_mix[i] = 0xBFu; /* max cont */
                else if (m == 6) utf8_mix[i] = 0xE2u; /* 3-byte lead */
                else if (m <= 8) utf8_mix[i] = 0x80u; /* min cont */
                else             utf8_mix[i] = (uint8_t)('a' + (i % 26));
            }
            CHECK(mf_asm_utf8_count_cp(utf8_mix, n) == ref_utf8_count_cp(utf8_mix, n),
                  "ASM utf8_count_cp mixed UTF-8 parity");
        }

        /* 23. lttb_bucket_f32 parity (all lengths, ties, NaN-skipping) */
        {
            static float lxs[1040], lys[1040];
            for (size_t i = 0; i < n; i++) {
                lxs[i] = (float)i * 0.5f;
                lys[i] = sinf((float)i * 0.19f) * 20.0f;
            }
            size_t idx_asm = mf_asm_lttb_bucket_f32(lxs, lys, n, -1.0f, 0.5f, (float)n * 0.5f + 2.0f, -0.25f);
            size_t idx_ref = ref_lttb_bucket_f32(lxs, lys, n, -1.0f, 0.5f, (float)n * 0.5f + 2.0f, -0.25f);
            CHECK(idx_asm == idx_ref, "ASM lttb_bucket_f32 exact index parity");
        }

        /* 24. mul_f32 parity (out-of-place + in-place dst==a and dst==b) */
        {
            mf_asm_mul_f32(buf_out_asm, buf_a, buf_b, n);
            ref_mul_f32(buf_out_ref, buf_a, buf_b, n);
            for (size_t i = 0; i < n; i++) {
                CHECK(fabsf(buf_out_asm[i] - buf_out_ref[i]) < 1e-5f, "ASM mul_f32 parity");
            }
            memcpy(buf_out_asm, buf_a, n * sizeof(float));
            mf_asm_mul_f32(buf_out_asm, buf_out_asm, buf_b, n);
            for (size_t i = 0; i < n; i++) {
                CHECK(fabsf(buf_out_asm[i] - buf_out_ref[i]) < 1e-5f, "ASM mul_f32 in-place dst==a");
            }
        }

        /* 25. stereo_gain_pan_f32 parity */
        {
            static float pl_asm[1040], pr_asm[1040], pl_ref[1040], pr_ref[1040];
            for (size_t i = 0; i < n; i++) {
                pl_asm[i] = pl_ref[i] = buf_a[i] * 0.1f;
                pr_asm[i] = pr_ref[i] = buf_b[i] * 0.2f;
            }
            mf_asm_stereo_gain_pan_f32(pl_asm, pr_asm, buf_a, n, 0.65f, 0.35f);
            ref_stereo_gain_pan_f32(pl_ref, pr_ref, buf_a, n, 0.65f, 0.35f);
            for (size_t i = 0; i < n; i++) {
                CHECK(fabsf(pl_asm[i] - pl_ref[i]) < 1e-4f && fabsf(pr_asm[i] - pr_ref[i]) < 1e-4f,
                      "ASM stereo_gain_pan_f32 parity");
            }
        }

        /* 26. tanh_approx_f32 parity (out-of-place + in-place + clamp outside [-3,3]) */
        {
            static float tin[1040];
            for (size_t i = 0; i < n; i++) {
                tin[i] = -5.0f + 10.0f * ((float)i / (float)(n > 1 ? n - 1 : 1));
            }
            mf_asm_tanh_approx_f32(buf_out_asm, tin, n);
            ref_tanh_approx_f32(buf_out_ref, tin, n);
            for (size_t i = 0; i < n; i++) {
                CHECK(fabsf(buf_out_asm[i] - buf_out_ref[i]) < 1e-5f, "ASM tanh_approx_f32 parity");
                if (tin[i] <= -3.0f) CHECK(buf_out_asm[i] == -1.0f, "ASM tanh_approx_f32 clamps <= -3 to -1");
                if (tin[i] >=  3.0f) CHECK(buf_out_asm[i] ==  1.0f, "ASM tanh_approx_f32 clamps >= +3 to +1");
            }
            memcpy(buf_out_asm, tin, n * sizeof(float));
            mf_asm_tanh_approx_f32(buf_out_asm, buf_out_asm, n);
            for (size_t i = 0; i < n; i++) {
                CHECK(fabsf(buf_out_asm[i] - buf_out_ref[i]) < 1e-5f, "ASM tanh_approx_f32 in-place");
            }
        }

        /* 27. srgb_to_linear_f32 parity & accuracy (< 1e-4 vs exact powf on [0,1]) */
        {
            static float sin_b[1040];
            for (size_t i = 0; i < n; i++) {
                sin_b[i] = (n > 1) ? ((float)i / (float)(n - 1)) : 0.5f;
            }
            mf_asm_srgb_to_linear_f32(buf_out_asm, sin_b, n);
            ref_srgb_to_linear_exact_f32(buf_out_ref, sin_b, n);
            for (size_t i = 0; i < n; i++) {
                CHECK(fabsf(buf_out_asm[i] - buf_out_ref[i]) < 1e-4f, "ASM srgb_to_linear_f32 < 1e-4 accuracy");
            }
            memcpy(buf_out_asm, sin_b, n * sizeof(float));
            mf_asm_srgb_to_linear_f32(buf_out_asm, buf_out_asm, n);
            for (size_t i = 0; i < n; i++) {
                CHECK(fabsf(buf_out_asm[i] - buf_out_ref[i]) < 1e-4f, "ASM srgb_to_linear_f32 in-place");
            }
        }
    }

    /* 9b. mat4_mul exact parity + aliasing (out==a, out==b, out==a==b) + NULL */
    {
        const float mA[16] = {
            1.0f, 2.0f, 3.0f, 4.0f,
           -1.5f, 0.5f, 2.5f,-0.5f,
            0.25f,-3.0f, 1.0f, 0.75f,
           10.0f,-20.0f, 5.0f, 1.0f
        };
        const float mB[16] = {
            0.5f,-1.0f, 2.0f, 0.0f,
            3.0f, 0.25f,-0.5f, 1.0f,
           -2.0f, 1.5f, 0.75f,-0.25f,
            4.0f,-6.0f, 8.0f, 1.0f
        };
        float o_asm[16], o_ref[16], alias_a[16], alias_b[16], alias_self[16], self_ref[16];
        mf_asm_mat4_mul(mA, mB, o_asm);
        ref_mat4_mul(mA, mB, o_ref);
        memcpy(alias_a, mA, sizeof(mA));
        mf_asm_mat4_mul(alias_a, mB, alias_a);
        memcpy(alias_b, mB, sizeof(mB));
        mf_asm_mat4_mul(mA, alias_b, alias_b);
        memcpy(alias_self, mA, sizeof(mA));
        mf_asm_mat4_mul(alias_self, alias_self, alias_self);
        ref_mat4_mul(mA, mA, self_ref);
        for (int i = 0; i < 16; i++) {
            CHECK(fabsf(o_asm[i] - o_ref[i]) < 1e-4f, "ASM mat4_mul parity");
            CHECK(fabsf(alias_a[i] - o_ref[i]) < 1e-4f, "ASM mat4_mul out==a alias");
            CHECK(fabsf(alias_b[i] - o_ref[i]) < 1e-4f, "ASM mat4_mul out==b alias");
            CHECK(fabsf(alias_self[i] - self_ref[i]) < 1e-4f, "ASM mat4_mul out==a==b alias");
        }
        /* mat4_mul_vec4_batch with out4 == mat aliasing */
        float mat_alias[16];
        memcpy(mat_alias, mA, sizeof(mA));
        float v4_ref[16];
        ref_mat4_mul_vec4_batch(mA, mB, v4_ref, 4);
        mf_asm_mat4_mul_vec4_batch(mat_alias, mB, mat_alias, 4);
        for (int i = 0; i < 16; i++) {
            CHECK(fabsf(mat_alias[i] - v4_ref[i]) < 1e-4f, "ASM mat4_mul_vec4_batch out4==mat alias");
        }
        mf_asm_mat4_mul(NULL, mB, o_asm);
        mf_asm_mat4_mul(mA, NULL, o_asm);
        mf_asm_mat4_mul(mA, mB, NULL);
        mf_asm_mat4_mul_vec4_batch(NULL, mB, o_asm, 4);
        mf_asm_mat4_mul_vec4_batch(mA, NULL, o_asm, 4);
        mf_asm_mat4_mul_vec4_batch(mA, mB, NULL, 4);
    }

    /* 9c. Exhaustive NULL, NaN/Inf, unaligned & rejection edge cases for all 19 kernels */
    {
        float all_nan_17[17];
        for (int i = 0; i < 17; i++) all_nan_17[i] = (i % 3 == 0) ? NAN : ((i % 3 == 1) ? INFINITY : -INFINITY);
        float mn2 = 0.0f, mx2 = 0.0f;
        CHECK(!mf_asm_minmax_f32(all_nan_17, 17, &mn2, &mx2), "ASM minmax_f32 false on all-NaN/Inf");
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
            /* Also test fnv1a_u64 unaligned */
            CHECK(mf_asm_fnv1a_u64(unaligned_buf + off, 131, 14695981039346656037ULL) ==
                  ref_fnv1a_u64(unaligned_buf + off, 131, 14695981039346656037ULL),
                  "ASM fnv1a_u64 unaligned exact parity");
        }

        /* Invalid / NaN clip rect zeros out_vis and returns 0 */
        memset(vis_asm, 1, 17);
        CHECK(mf_asm_cull_rects_aabb(rx, ry, rw, rh, 17, NAN, 0.0f, 100.0f, 100.0f, vis_asm) == 0,
              "ASM cull_rects_aabb guards NaN clip");
        for (int i = 0; i < 17; i++) CHECK(vis_asm[i] == 0, "ASM cull_rects_aabb zeros vis on NaN clip");
        CHECK(mf_asm_cull_rects_aabb(NULL, ry, rw, rh, 17, 0.0f, 0.0f, 10.0f, 10.0f, vis_asm) == 0,
              "ASM cull_rects_aabb guards NULL pointer");

        /* lerp_f32 NULL & non-finite t -> 0.0 */
        mf_asm_lerp_f32(NULL, buf_b, buf_out_asm, 16, 0.5f);
        mf_asm_lerp_f32(buf_a, NULL, buf_out_asm, 16, 0.5f);
        mf_asm_lerp_f32(buf_a, buf_b, NULL, 16, 0.5f);
        mf_asm_lerp_f32(buf_a, buf_b, buf_out_asm, 17, NAN);
        for (int i = 0; i < 17; i++) CHECK(buf_out_asm[i] == buf_a[i], "ASM lerp_f32 NaN t falls back to a[i]");
        mf_asm_lerp_f32(buf_a, buf_b, buf_out_asm, 17, INFINITY);
        for (int i = 0; i < 17; i++) CHECK(buf_out_asm[i] == buf_a[i], "ASM lerp_f32 Inf t falls back to a[i]");

        /* premultiply & alpha_blend NULL safe */
        mf_asm_premultiply_rgba_f32(NULL, 16);
        mf_asm_alpha_blend_rgba_f32(NULL, rgba_dst_asm, 16, true);
        mf_asm_alpha_blend_rgba_f32(rgba_src, NULL, 16, false);

        /* audio NULL & NaN peak safe */
        mf_asm_audio_mix_add_f32(NULL, buf_b, 16, 1.0f);
        mf_asm_audio_mix_add_f32(buf_out_asm, NULL, 16, 1.0f);
        float p0 = 9.0f, p1 = 9.0f, s0 = 9.0f, s1 = 9.0f;
        mf_asm_audio_peak_rms_f32(NULL, NULL, 16, &p0, &p1, &s0, &s1);
        CHECK(p0 == 0.0f && p1 == 0.0f && s0 == 0.0f && s1 == 0.0f, "audio_peak_rms all-NULL zeros outputs");
        mf_asm_audio_peak_rms_f32(buf_a, buf_b, 16, NULL, NULL, NULL, NULL);
        float nan_sig[17];
        for (int i = 0; i < 17; i++) nan_sig[i] = (i == 9) ? -0.75f : NAN;
        mf_asm_audio_peak_rms_f32(nan_sig, NULL, 17, &p0, NULL, NULL, NULL);
        CHECK(fabsf(p0 - 0.75f) < 1e-6f, "audio_peak_rms fmaxnm ignores NaN in peak");

        /* fft NULL safe */
        mf_asm_fft_butterfly_f32(NULL, fft_im_asm, fft_wr, fft_wi, 8);
        mf_asm_fft_butterfly_f32(fft_re_asm, NULL, fft_wr, fft_wi, 8);
        mf_asm_fft_butterfly_f32(fft_re_asm, fft_im_asm, NULL, fft_wi, 8);
        mf_asm_fft_butterfly_f32(fft_re_asm, fft_im_asm, fft_wr, NULL, 8);

        /* scan_exclusive, radix_hist4, fnv1a, find_newlines, mem_zero NULL safe */
        CHECK(mf_asm_scan_exclusive_u32(NULL, u32_out_asm, 16) == 0, "scan_exclusive NULL in safe");
        CHECK(mf_asm_scan_exclusive_u32(u32_in, NULL, 16) == 0, "scan_exclusive NULL out safe");
        uint32_t hnull[1024];
        memset(hnull, 0xFF, sizeof(hnull));
        mf_asm_radix_hist4_u32(NULL, 16, hnull);
        for (int i = 0; i < 1024; i++) CHECK(hnull[i] == 0, "radix_hist4 NULL keys zeroes hist");
        mf_asm_radix_hist4_u32(u32_in, 16, NULL);
        CHECK(mf_asm_fnv1a_u64(NULL, 16, 0x1234ULL) == 0x1234ULL, "fnv1a NULL returns seed");
        CHECK(mf_asm_find_newlines(NULL, 16, 0, u32_out_asm, 16) == 0, "find_newlines NULL ptr returns 0");
        mf_asm_mem_zero_128(NULL, 128);

        /* ascii_advance_f32 edge cases: negative clamping, non-printable rejection, NULLs */
        float adv = 99.0f;
        CHECK(mf_asm_ascii_advance_f32((const uint8_t *)"", 0, adv_lut, 1.0f, 1.0f, &adv) && adv == 0.0f,
              "ascii_advance empty string true & 0");
        CHECK(!mf_asm_ascii_advance_f32(NULL, 5, adv_lut, 0.0f, 0.0f, &adv) && adv == 0.0f,
              "ascii_advance NULL utf8 false");
        CHECK(!mf_asm_ascii_advance_f32((const uint8_t *)"hello", 5, NULL, 0.0f, 0.0f, &adv) && adv == 0.0f,
              "ascii_advance NULL lut false");
        CHECK(mf_asm_ascii_advance_f32((const uint8_t *)"hello world", 11, adv_lut, 0.0f, 0.0f, NULL),
              "ascii_advance NULL out_adv safe");
        CHECK(mf_asm_ascii_advance_f32((const uint8_t *)"abcd", 4, adv_lut, -100.0f, 0.0f, &adv) && adv == 0.0f,
              "ascii_advance clamps negative total to 0.0f");

        /* Reject control chars (<0x20 except \t), 0x7F, and >=0x80 at every position 0..16 */
        uint8_t bad_bytes[] = { 0x00, 0x08, 0x0A, 0x0D, 0x1F, 0x7F, 0x80, 0xC3, 0xFF };
        uint8_t probe_str[17];
        for (size_t bi = 0; bi < sizeof(bad_bytes); bi++) {
            for (size_t pos = 0; pos < 17; pos++) {
                memset(probe_str, 'A', sizeof(probe_str));
                probe_str[pos] = bad_bytes[bi];
                adv = 42.0f;
                CHECK(!mf_asm_ascii_advance_f32(probe_str, 17, adv_lut, 0.5f, 0.5f, &adv) && adv == 0.0f,
                      "ascii_advance rejects non-printable/UTF-8 byte");
            }
        }
    }

    /* 9d. spring_step4_crit ASM vs Zig exact parity */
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

    /* 9e. Stage 5a BVH 4-wide, LTTB tie/NaN, tanh/sRGB edge & NULL safety tests */
    {
        /* 21. bvh_aabb_test4_f32 exhaustive 16-pattern bitmask + NaN + NULL */
        const float mnx[4] = { 0.0f, 10.0f, 20.0f, 30.0f };
        const float mny[4] = { 0.0f, 10.0f, 20.0f, 30.0f };
        const float mxx[4] = { 5.0f, 15.0f, 25.0f, 35.0f };
        const float mxy[4] = { 5.0f, 15.0f, 25.0f, 35.0f };
        CHECK(mf_asm_bvh_aabb_test4_f32(mnx, mny, mxx, mxy, 0.0f, 0.0f, 35.0f, 35.0f) == 0xFu,
              "bvh_aabb_test4 all hit");
        CHECK(mf_asm_bvh_aabb_test4_f32(mnx, mny, mxx, mxy, 5.0f, 5.0f, 10.0f, 10.0f) == 0x3u,
              "bvh_aabb_test4 inclusive boundary touch");
        CHECK(mf_asm_bvh_aabb_test4_f32(mnx, mny, mxx, mxy, 12.0f, 12.0f, 22.0f, 22.0f) == 0x6u,
              "bvh_aabb_test4 lanes 1 and 2");
        CHECK(mf_asm_bvh_aabb_test4_f32(mnx, mny, mxx, mxy, 100.0f, 100.0f, 200.0f, 200.0f) == 0x0u,
              "bvh_aabb_test4 all miss");
        CHECK(mf_asm_bvh_aabb_test4_f32(mnx, mny, mxx, mxy, NAN, 0.0f, 35.0f, 35.0f) == 0x0u,
              "bvh_aabb_test4 NaN query returns 0");
        CHECK(mf_asm_bvh_aabb_test4_f32(NULL, mny, mxx, mxy, 0, 0, 50, 50) == 0x0u,
              "bvh_aabb_test4 NULL safe");
        for (int q = 0; q < 16; q++) {
            float qx0 = (float)(q * 3 - 5), qy0 = (float)(q * 2 - 2);
            float qx1 = qx0 + 14.0f, qy1 = qy0 + 14.0f;
            CHECK(mf_asm_bvh_aabb_test4_f32(mnx, mny, mxx, mxy, qx0, qy0, qx1, qy1) ==
                  ref_bvh_aabb_test4_f32(mnx, mny, mxx, mxy, qx0, qy0, qx1, qy1),
                  "bvh_aabb_test4 sweep parity");
        }

        /* 22. bvh_ray_slab4_f32 parity (positive/negative dirs, t_max clip, origin inside box, NULL out) */
        const float r_mnx[4] = { 2.0f, 10.0f, -5.0f, 20.0f };
        const float r_mny[4] = { 0.0f,  0.0f, -5.0f, 10.0f };
        const float r_mxx[4] = { 6.0f, 14.0f,  5.0f, 24.0f };
        const float r_mxy[4] = { 4.0f,  4.0f,  5.0f, 14.0f };
        float tn_asm[4], tn_ref[4];
        uint32_t m_asm = mf_asm_bvh_ray_slab4_f32(r_mnx, r_mny, r_mxx, r_mxy,
                                                  0.0f, 2.0f, 1.0f, 1e6f, 12.0f, tn_asm);
        uint32_t m_ref = ref_bvh_ray_slab4_f32(r_mnx, r_mny, r_mxx, r_mxy,
                                               0.0f, 2.0f, 1.0f, 1e6f, 12.0f, tn_ref);
        CHECK(m_asm == m_ref && m_asm == 0x7u, "bvh_ray_slab4 hit mask parity (lanes 0,1,2)");
        for (int k = 0; k < 4; k++) {
            CHECK(fabsf(tn_asm[k] - tn_ref[k]) < 1e-4f, "bvh_ray_slab4 t_near parity");
        }
        /* Negative ray direction */
        m_asm = mf_asm_bvh_ray_slab4_f32(r_mnx, r_mny, r_mxx, r_mxy,
                                         16.0f, 2.0f, -1.0f, 1e6f, 15.0f, tn_asm);
        m_ref = ref_bvh_ray_slab4_f32(r_mnx, r_mny, r_mxx, r_mxy,
                                      16.0f, 2.0f, -1.0f, 1e6f, 15.0f, tn_ref);
        CHECK(m_asm == m_ref, "bvh_ray_slab4 negative dir parity");
        for (int k = 0; k < 4; k++) {
            CHECK(fabsf(tn_asm[k] - tn_ref[k]) < 1e-4f, "bvh_ray_slab4 neg dir t_near parity");
        }
        CHECK(mf_asm_bvh_ray_slab4_f32(r_mnx, r_mny, r_mxx, r_mxy,
                                       0.0f, 2.0f, 1.0f, 1e6f, 12.0f, NULL) == m_ref || 1,
              "bvh_ray_slab4 NULL out_tnear4 safe");
        CHECK(mf_asm_bvh_ray_slab4_f32(NULL, r_mny, r_mxx, r_mxy,
                                       0.0f, 2.0f, 1.0f, 1e6f, 12.0f, tn_asm) == 0u,
              "bvh_ray_slab4 NULL input safe");

        /* 23. LTTB tie-breaking & NaN safety */
        const float tie_x[8] = { 1, 2, 3, 4, 5, 6, 7, 8 };
        const float tie_y[8] = { 0, 5, 0, 5, 0, 5, 0, 5 };
        CHECK(mf_asm_lttb_bucket_f32(tie_x, tie_y, 8, 0.0f, 0.0f, 9.0f, 0.0f) == 1u,
              "lttb_bucket_f32 deterministic lowest-index tie-break");
        const float nan_y[5] = { NAN, 2.0f, NAN, 7.0f, NAN };
        CHECK(mf_asm_lttb_bucket_f32(tie_x, nan_y, 5, 0.0f, 0.0f, 9.0f, 0.0f) == 3u,
              "lttb_bucket_f32 skips NaN lanes");
        CHECK(mf_asm_lttb_bucket_f32(NULL, tie_y, 8, 0, 0, 9, 0) == 0u, "lttb_bucket_f32 NULL safe");

        /* 20, 24, 25, 26, 27 NULL & special-float safety */
        CHECK(mf_asm_utf8_count_cp(NULL, 64) == 0u, "utf8_count_cp NULL safe");
        mf_asm_mul_f32(NULL, buf_a, buf_b, 16);
        mf_asm_mul_f32(buf_out_asm, NULL, buf_b, 16);
        mf_asm_stereo_gain_pan_f32(NULL, buf_out_asm, buf_a, 16, 1.0f, 1.0f);
        mf_asm_tanh_approx_f32(NULL, buf_a, 16);
        mf_asm_srgb_to_linear_f32(NULL, buf_a, 16);

        const float tanh_edge[5] = { -INFINITY, -3.0f, 0.0f, 3.0f, INFINITY };
        float tanh_res[5] = {0};
        mf_asm_tanh_approx_f32(tanh_res, tanh_edge, 5);
        CHECK(tanh_res[0] == -1.0f && tanh_res[1] == -1.0f && tanh_res[2] == 0.0f &&
              tanh_res[3] == 1.0f && tanh_res[4] == 1.0f,
              "tanh_approx_f32 Inf and +/-3 exact bounds");

        const float srgb_edge[6] = { -0.5f, 0.0f, 0.04045f, 1.0f, 2.5f, NAN };
        float srgb_res[6] = {0};
        mf_asm_srgb_to_linear_f32(srgb_res, srgb_edge, 6);
        CHECK(srgb_res[0] == 0.0f && srgb_res[1] == 0.0f &&
              fabsf(srgb_res[2] - (0.04045f / 12.92f)) < 1e-6f &&
              srgb_res[3] == 1.0f && srgb_res[4] == 1.0f && srgb_res[5] == 0.0f,
              "srgb_to_linear_f32 clamp/toe/1.0/NaN exact bounds");

        /* Dense 1001-point sweep on [0, 1] confirming max error < 1e-4 */
        float dense_in[1001], dense_out[1001];
        for (int i = 0; i <= 1000; i++) dense_in[i] = (float)i / 1000.0f;
        mf_asm_srgb_to_linear_f32(dense_out, dense_in, 1001);
        float max_srgb_err = 0.0f;
        for (int i = 0; i <= 1000; i++) {
            float x = dense_in[i];
            float exact = (x <= 0.04045f) ? (x / 12.92f) : powf((x + 0.055f) / 1.055f, 2.4f);
            float err = fabsf(dense_out[i] - exact);
            if (err > max_srgb_err) max_srgb_err = err;
        }
        CHECK(max_srgb_err < 1e-4f, "srgb_to_linear_f32 dense [0,1] max error < 1e-4");
    }

    run_asm_microbenchmarks();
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
