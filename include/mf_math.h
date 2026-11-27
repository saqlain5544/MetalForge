#ifndef MF_MATH_H
#define MF_MATH_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * 1. Fixed-Capacity Bump Arena Allocator (Zero Per-Frame Malloc)
 * ========================================================================= */
typedef struct {
    uint8_t *base;
    size_t capacity;
    size_t offset;
} MfArena;

bool  mf_arena_init(MfArena *a, size_t capacity_bytes);
void  mf_arena_destroy(MfArena *a);
void  mf_arena_reset(MfArena *a);
void *mf_arena_alloc(MfArena *a, size_t size, size_t align);

static inline size_t mf_arena_used(const MfArena *a) {
    if (!a || !a->base) return 0;
    return a->offset <= a->capacity ? a->offset : a->capacity;
}

static inline size_t mf_arena_remaining(const MfArena *a) {
    if (!a || !a->base || a->offset >= a->capacity) return 0;
    return a->capacity - a->offset;
}

/* =========================================================================
 * 2. 1D Scalar Kalman Filter with Adaptive 3-Sigma Outlier Gate
 * ========================================================================= */
typedef struct {
    float mean;
    float var;
    float q_process;       /* Process noise variance per observation */
    float r_measure;       /* Measurement noise variance */
    float gate_sigma;      /* Outlier rejection threshold (e.g. 3.0f) */
    uint32_t observations;
    uint32_t outliers;
    bool initialized;
} MfKalman1D;

void  mf_kalman_init(MfKalman1D *k, float q_process, float r_measure, float gate_sigma);
/* Returns true if accepted, false if gated as outlier */
bool  mf_kalman_update(MfKalman1D *k, float z);
float mf_kalman_stddev(const MfKalman1D *k);

/* =========================================================================
 * 3. Online Bayesian Beta-Binomial Estimator + Information Gain
 * ========================================================================= */
typedef struct {
    float alpha;
    float beta;
    uint32_t hits;
    uint32_t misses;
} MfBetaBinomial;

void  mf_beta_init(MfBetaBinomial *b, float prior_alpha, float prior_beta);
void  mf_beta_observe(MfBetaBinomial *b, bool success);
float mf_beta_mean(const MfBetaBinomial *b);
float mf_beta_variance(const MfBetaBinomial *b);
float mf_beta_lower_bound(const MfBetaBinomial *b, float z_score);
float mf_beta_info_gain_bits(const MfBetaBinomial *b);

/* =========================================================================
 * 4. Weighted Least Squares Linear Regression (y = a + b * x)
 * ========================================================================= */
typedef struct {
    float intercept;
    float slope;
    float r_squared;
    bool valid;
} MfLinearFit;

MfLinearFit mf_wls_fit(const float *x, const float *y, const float *w, int n);

/* =========================================================================
 * 5. Fixed-Capacity Ring Buffer & Rolling Signal Metrics (Mean, CV, EWMA)
 * ========================================================================= */
#define MF_RING_MAX 64

typedef struct {
    float data[MF_RING_MAX];
    int capacity;
    int count;
    int head;
    float ewma;
    float ewma_alpha;
    bool ewma_init;
} MfRingBuf;

void  mf_ring_init(MfRingBuf *rb, int capacity, float ewma_alpha);
void  mf_ring_push(MfRingBuf *rb, float v);
float mf_ring_mean(const MfRingBuf *rb);
float mf_ring_stddev(const MfRingBuf *rb);
float mf_ring_cv(const MfRingBuf *rb);

static inline void mf_ring_reset(MfRingBuf *rb) {
    if (!rb) return;
    rb->count = 0;
    rb->head = 0;
    rb->ewma = 0.0f;
    rb->ewma_init = false;
}

/* =========================================================================
 * 6. UTF-8 / UTF-32 Codec & FNV-1a 64-bit Fast Hashing
 * ========================================================================= */
int      mf_utf8_to_utf32(const char *utf8, uint32_t *out, int max_cps);
int      mf_utf32_to_utf8(uint32_t cp, char out[5]);
uint64_t mf_fnv1a(const void *data, size_t len, uint64_t seed);

#ifdef __cplusplus
}
#endif

#endif /* MF_MATH_H */
