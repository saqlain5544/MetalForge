#ifndef STUDIO_HELPERS_H
#define STUDIO_HELPERS_H

#include <math.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <simd/simd.h>
#include "mf_concurrent.h"
#include "mf_layout.h"
#include "mf_memory.h"
#include "mf_simd.h"

static inline simd_float4 mf_r4(MfRect r) {
    return simd_make_float4(r.x, r.y, r.w, r.h);
}

static inline MfColor4 mf_hex_to_color4(uint32_t hex, float a) {
    return (MfColor4){
        ((hex >> 16) & 0xFF) / 255.0f,
        ((hex >> 8) & 0xFF) / 255.0f,
        (hex & 0xFF) / 255.0f,
        a
    };
}

static inline simd_float4 mf_c4_to_simd(MfColor4 c) {
    return simd_make_float4(c.r, c.g, c.b, c.a);
}

static inline double studio_now_sec(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

/* =========================================================================
 * 1. Guard-Canaried MfSlabPool Slot Tracker (wraps Zig C-ABI MfSlabPool)
 * ========================================================================= */
#define STUDIO_SLAB_TRACK_CAP 16

typedef struct {
    MfSlabPool  *pool;
    MfSlabHandle handles[STUDIO_SLAB_TRACK_CAP];
    bool         occupied[STUDIO_SLAB_TRACK_CAP];
    uint32_t     last_gen[STUDIO_SLAB_TRACK_CAP];
    char         labels[STUDIO_SLAB_TRACK_CAP][20];
    uint32_t     colors[STUDIO_SLAB_TRACK_CAP];
    MfSlabHandle stale_handle;
    bool         has_stale_handle;
    uint32_t     spawn_seq;
} StudioSlabTracker;

static inline void studio_slab_init(StudioSlabTracker *t) {
    memset(t, 0, sizeof(*t));
    t->pool = mf_slab_pool_create(64, STUDIO_SLAB_TRACK_CAP);
    for (int i = 0; i < STUDIO_SLAB_TRACK_CAP; i++) {
        t->handles[i] = (MfSlabHandle){ MF_SLAB_INVALID_INDEX, 0 };
        t->last_gen[i] = 1;
    }
    t->stale_handle = (MfSlabHandle){ MF_SLAB_INVALID_INDEX, 0 };
}

static inline void studio_slab_destroy(StudioSlabTracker *t) {
    if (t->pool) {
        mf_slab_pool_destroy(t->pool);
        t->pool = NULL;
    }
}

static inline bool studio_slab_alloc(StudioSlabTracker *t, const char *label, uint32_t color_hex, MfSlabHandle *out) {
    if (!t->pool) return false;
    void *ptr = NULL;
    MfSlabHandle h = mf_slab_pool_alloc(t->pool, &ptr);
    if (!mf_slab_handle_is_valid(h) || h.index >= STUDIO_SLAB_TRACK_CAP) return false;
    if (ptr) {
        memset(ptr, 0x5A, 64);
        snprintf((char *)ptr, 64, "%s#%u", label ? label : "Blk", ++t->spawn_seq);
    }
    t->handles[h.index] = h;
    t->occupied[h.index] = true;
    t->last_gen[h.index] = h.gen;
    t->colors[h.index] = color_hex;
    snprintf(t->labels[h.index], sizeof(t->labels[h.index]), "%s", label ? label : "Blk");
    if (out) *out = h;
    return true;
}

static inline bool studio_slab_free_first(StudioSlabTracker *t, MfSlabHandle *out_freed) {
    if (!t->pool) return false;
    for (uint32_t i = 0; i < STUDIO_SLAB_TRACK_CAP; i++) {
        if (t->occupied[i]) {
            MfSlabHandle h = t->handles[i];
            if (mf_slab_pool_free(t->pool, h)) {
                t->occupied[i] = false;
                t->last_gen[i] = h.gen + 1;
                t->stale_handle = h;
                t->has_stale_handle = true;
                if (out_freed) *out_freed = h;
                return true;
            }
        }
    }
    return false;
}

/* =========================================================================
 * 2. NEON SIMD Live Micro-Demo & Benchmark State
 * ========================================================================= */
#define STUDIO_SIMD_DEMO_RECTS  48
#define STUDIO_SIMD_BENCH_RECTS 2048
#define STUDIO_SIMD_SIGNAL_LEN  4096

typedef struct {
    MfRect  demo_rects[STUDIO_SIMD_DEMO_RECTS];
    uint8_t demo_visible[STUDIO_SIMD_DEMO_RECTS];
    size_t  demo_vis_count;
    MfRect  clip_norm;        /* Normalized [0..1] viewport rect */
    int     clip_phase;
    int     oklab_pair_idx;
    size_t  bench_vis_count;
    float   cull_us;
    float   minmax_us;
    float   sig_min;
    float   sig_max;
    bool    ascii_pure_ok;
    bool    ascii_utf8_ok;    /* Expected false for Arabic/Emoji UTF-8 */
} StudioSimdState;

static inline void studio_simd_init(StudioSimdState *s) {
    memset(s, 0, sizeof(*s));
    uint32_t rng = 0xA11CE202u;
    for (int i = 0; i < STUDIO_SIMD_DEMO_RECTS; i++) {
        rng = rng * 1664525u + 1013904223u;
        float rx = (float)((rng >> 8) & 0xFFFFu) / 65536.0f;
        rng = rng * 1664525u + 1013904223u;
        float ry = (float)((rng >> 8) & 0xFFFFu) / 65536.0f;
        rng = rng * 1664525u + 1013904223u;
        float rw = 0.055f + 0.065f * ((float)((rng >> 8) & 0xFFFFu) / 65536.0f);
        rng = rng * 1664525u + 1013904223u;
        float rh = 0.10f + 0.11f * ((float)((rng >> 8) & 0xFFFFu) / 65536.0f);
        s->demo_rects[i] = (MfRect){ rx * (1.0f - rw), ry * (1.0f - rh), rw, rh };
    }
    s->clip_norm = (MfRect){ 0.20f, 0.16f, 0.56f, 0.66f };
    s->clip_phase = 0;
    s->oklab_pair_idx = 0;
}

static inline void studio_simd_run(StudioSimdState *s) {
    /* 1. Demo 48-rect spatial cull */
    s->demo_vis_count = mf_simd_cull_rects(s->demo_rects, STUDIO_SIMD_DEMO_RECTS,
                                           s->clip_norm, s->demo_visible);

    /* 2. 2048-rect NEON culling benchmark */
    MfRect bench_rects[STUDIO_SIMD_BENCH_RECTS];
    for (int i = 0; i < STUDIO_SIMD_BENCH_RECTS; i++) {
        bench_rects[i] = s->demo_rects[i % STUDIO_SIMD_DEMO_RECTS];
    }
    double t0 = studio_now_sec();
    size_t vis = 0;
    for (int rep = 0; rep < 8; rep++) {
        vis = mf_simd_cull_rects(bench_rects, STUDIO_SIMD_BENCH_RECTS, s->clip_norm, NULL);
    }
    double t1 = studio_now_sec();
    s->bench_vis_count = vis;
    s->cull_us = (float)(((t1 - t0) / 8.0) * 1e6);

    /* 3. 4096-float NEON minmax benchmark */
    float sig[STUDIO_SIMD_SIGNAL_LEN];
    for (int i = 0; i < STUDIO_SIMD_SIGNAL_LEN; i++) {
        float x = (float)i * 0.017f;
        sig[i] = 48.0f * sinf(x) + 14.5f * cosf(x * 2.7f) + ((i == 1337) ? 31.2f : 0.0f);
    }
    float mn = 0.0f, mx = 0.0f;
    double t2 = studio_now_sec();
    for (int rep = 0; rep < 8; rep++) {
        mf_simd_minmax_f32(sig, STUDIO_SIMD_SIGNAL_LEN, &mn, &mx);
    }
    double t3 = studio_now_sec();
    s->sig_min = mn;
    s->sig_max = mx;
    s->minmax_us = (float)(((t3 - t2) / 8.0) * 1e6);

    /* 4. 16-byte NEON ASCII fast check */
    const char *pure_ascii = "MetalForge v2.0 ARM64 NEON SIMD Fast-Path Verification 0123456789";
    const char *utf8_mixed = "MetalForge v2.0 · إتقان النصوص المشكّلة 🚀";
    s->ascii_pure_ok = mf_simd_is_ascii((const uint8_t *)pure_ascii, strlen(pure_ascii));
    s->ascii_utf8_ok = mf_simd_is_ascii((const uint8_t *)utf8_mixed, strlen(utf8_mixed));
}

/* =========================================================================
 * 3. ParallelFor & Multi-Producer MPSC Queue Benchmark Helpers
 * ========================================================================= */
typedef struct {
    _Atomic uint64_t sum;
    uint32_t         salt;
} StudioParallelForCtx;

static inline void studio_parallel_for_kernel(size_t start, size_t end, void *raw) {
    StudioParallelForCtx *ctx = (StudioParallelForCtx *)raw;
    uint64_t local = 0;
    uint32_t salt = ctx->salt;
    for (size_t i = start; i < end; i++) {
        uint64_t v = (uint64_t)i ^ (uint64_t)salt;
        local += (v * 2654435761ULL) ^ (v >> 7);
    }
    atomic_fetch_add_explicit(&ctx->sum, local, memory_order_relaxed);
}

typedef struct {
    MfMpscQueue     *queue;
    uint32_t         producer_id;
    uint32_t         count;
    _Atomic uint32_t pushed;
} StudioMpscProducerCtx;

static inline void studio_mpsc_producer_job(void *raw) {
    StudioMpscProducerCtx *ctx = (StudioMpscProducerCtx *)raw;
    uint32_t ok = 0;
    for (uint32_t i = 0; i < ctx->count; i++) {
        MfMpscMsg m = {
            .kind    = ctx->producer_id + 1u,
            .flags   = i & 0xFFu,
            .tag     = ((uint64_t)ctx->producer_id << 32) | (uint64_t)i,
            .payload = NULL
        };
        if (mf_mpsc_push(ctx->queue, m)) ok++;
    }
    atomic_fetch_add_explicit(&ctx->pushed, ok, memory_order_relaxed);
}

/* =========================================================================
 * 4. Lock-Free TripleBuffer (mirrors Zig concurrent.TripleBuffer(T))
 * ========================================================================= */
typedef struct {
    uint64_t frame_id;
    float    metric_ms;
    uint32_t events_processed;
} StudioTelemetrySnap;

typedef struct {
    StudioTelemetrySnap slots[3];
    uint32_t            back_idx;
    uint32_t            front_idx;
    _Atomic uint32_t    middle_state; /* bits 0..1 = index, bit 2 = dirty */
    uint64_t            publish_count;
    uint64_t            consume_count;
} StudioTripleBuffer;

static inline void studio_tb_init(StudioTripleBuffer *tb) {
    memset(tb, 0, sizeof(*tb));
    tb->back_idx = 0;
    tb->front_idx = 2;
    atomic_store_explicit(&tb->middle_state, 1u, memory_order_relaxed);
}

static inline void studio_tb_publish(StudioTripleBuffer *tb, StudioTelemetrySnap snap) {
    tb->slots[tb->back_idx] = snap;
    uint32_t next_mid = (tb->back_idx & 3u) | 4u;
    uint32_t prev = atomic_exchange_explicit(&tb->middle_state, next_mid, memory_order_acq_rel);
    tb->back_idx = prev & 3u;
    tb->publish_count++;
}

static inline bool studio_tb_consume(StudioTripleBuffer *tb, StudioTelemetrySnap *out) {
    uint32_t state = atomic_load_explicit(&tb->middle_state, memory_order_acquire);
    if ((state & 4u) == 0u) return false;
    uint32_t prev = atomic_exchange_explicit(&tb->middle_state, tb->front_idx & 3u, memory_order_acq_rel);
    tb->front_idx = prev & 3u;
    tb->consume_count++;
    if (out) *out = tb->slots[tb->front_idx];
    return true;
}

/* =========================================================================
 * 5. Bounded Undo/Redo Stack (mirrors Zig layout.UndoStack(T, cap))
 * ========================================================================= */
#define STUDIO_UNDO_CAP 16

typedef struct {
    int      score;
    int      hue_idx;
    bool     pinned;
    char     note[40];
} StudioDocState;

typedef struct {
    StudioDocState items[STUDIO_UNDO_CAP];
    int            count;
    int            cursor;
} StudioUndoStack;

static inline void studio_undo_init(StudioUndoStack *u, StudioDocState initial) {
    memset(u, 0, sizeof(*u));
    u->items[0] = initial;
    u->count = 1;
    u->cursor = 0;
}

static inline void studio_undo_push(StudioUndoStack *u, StudioDocState next) {
    if (u->cursor + 1 < STUDIO_UNDO_CAP) {
        u->cursor++;
        u->items[u->cursor] = next;
        u->count = u->cursor + 1;
    } else {
        memmove(&u->items[0], &u->items[1], sizeof(StudioDocState) * (STUDIO_UNDO_CAP - 1));
        u->items[STUDIO_UNDO_CAP - 1] = next;
        u->cursor = STUDIO_UNDO_CAP - 1;
        u->count = STUDIO_UNDO_CAP;
    }
}

static inline bool studio_undo_can_undo(const StudioUndoStack *u) { return u->cursor > 0; }
static inline bool studio_undo_can_redo(const StudioUndoStack *u) { return u->cursor + 1 < u->count; }

static inline StudioDocState studio_undo_current(const StudioUndoStack *u) {
    return u->items[u->cursor];
}

static inline bool studio_undo_step_back(StudioUndoStack *u) {
    if (!studio_undo_can_undo(u)) return false;
    u->cursor--;
    return true;
}

static inline bool studio_undo_step_forward(StudioUndoStack *u) {
    if (!studio_undo_can_redo(u)) return false;
    u->cursor++;
    return true;
}

#endif /* STUDIO_HELPERS_H */
