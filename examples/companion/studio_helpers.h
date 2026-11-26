#ifndef STUDIO_HELPERS_H
#define STUDIO_HELPERS_H

#include <math.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <simd/simd.h>
#include "mf_audio.h"
#include "mf_canvas.h"
#include "mf_charts.h"
#include "mf_concurrent.h"
#include "mf_flexbox.h"
#include "mf_layout.h"
#include "mf_memory.h"
#include "mf_reactive.h"
#include "mf_simd.h"
#include "mf_style.h"
#include "mf_svg.h"
#include "mf_text_buffer.h"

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

/* =========================================================================
 * 6. MetalForge v3.0 — Global Reactive Signal Store (MfSignalStore)
 * ========================================================================= */
typedef struct {
    MfSignalStore store;
    MfSignalId    sig_dark;
    MfSignalId    sig_tab;
    MfSignalId    sig_accent;
    MfSignalId    sig_derived_hash;
    uint32_t      observer_handle;
    uint64_t      observer_hits;
    uint64_t      wake_hits;
} StudioReactiveState;

static inline MfSignalValue studio_reactive_compute_hash(const MfSignalStore *store,
                                                         MfSignalId self_id,
                                                         void *raw_ctx) {
    (void)self_id;
    const StudioReactiveState *rs = (const StudioReactiveState *)raw_ctx;
    bool dark = mf_signal_get_bool(store, rs->sig_dark, false);
    int64_t tab = mf_signal_get_i64(store, rs->sig_tab, 0);
    int64_t acc = mf_signal_get_i64(store, rs->sig_accent, 0);
    uint64_t h = 0xCBF29CE484222325ULL;
    h = (h ^ (uint64_t)(dark ? 1u : 0u)) * 0x100000001B3ULL;
    h = (h ^ (uint64_t)(tab & 0xFF))     * 0x100000001B3ULL;
    h = (h ^ (uint64_t)(acc & 0xFF))     * 0x100000001B3ULL;
    MfSignalValue out;
    memset(&out, 0, sizeof(out));
    out.kind = MF_SIG_U64;
    out.data.u64_val = h;
    return out;
}

static inline void studio_reactive_on_derived(MfSignalStore *store,
                                              MfSignalId signal_id,
                                              const MfSignalValue *value,
                                              void *raw_ctx) {
    (void)store; (void)signal_id; (void)value;
    StudioReactiveState *rs = (StudioReactiveState *)raw_ctx;
    if (rs) rs->observer_hits++;
}

static inline void studio_reactive_on_wake(uint64_t dirty_generation, void *raw_ctx) {
    (void)dirty_generation;
    StudioReactiveState *rs = (StudioReactiveState *)raw_ctx;
    if (rs) rs->wake_hits++;
}

static inline void studio_reactive_init(StudioReactiveState *rs, bool dark, int tab, int accent) {
    memset(rs, 0, sizeof(*rs));
    mf_signal_store_init(&rs->store);
    mf_signal_set_wake_cb(&rs->store, studio_reactive_on_wake, rs);
    rs->sig_dark   = mf_signal_create_bool(&rs->store, dark);
    rs->sig_tab    = mf_signal_create_i64(&rs->store, (int64_t)tab);
    rs->sig_accent = mf_signal_create_i64(&rs->store, (int64_t)accent);
    rs->sig_derived_hash = mf_signal_create_computed(&rs->store, studio_reactive_compute_hash, rs);
    (void)mf_signal_add_dep(&rs->store, rs->sig_derived_hash, rs->sig_dark);
    (void)mf_signal_add_dep(&rs->store, rs->sig_derived_hash, rs->sig_tab);
    (void)mf_signal_add_dep(&rs->store, rs->sig_derived_hash, rs->sig_accent);
    rs->observer_handle = mf_signal_subscribe(&rs->store, rs->sig_derived_hash, studio_reactive_on_derived, rs);
    (void)mf_signal_flush(&rs->store);
}

static inline bool studio_reactive_sync(StudioReactiveState *rs, bool dark, int tab, int accent) {
    bool changed = false;
    if (mf_signal_set_bool(&rs->store, rs->sig_dark, dark))           changed = true;
    if (mf_signal_set_i64(&rs->store, rs->sig_tab, (int64_t)tab))     changed = true;
    if (mf_signal_set_i64(&rs->store, rs->sig_accent, (int64_t)accent)) changed = true;
    if (changed || mf_signal_has_dirty(&rs->store)) {
        (void)mf_signal_flush(&rs->store);
    }
    return changed;
}

/* =========================================================================
 * 7. MetalForge v3.0 — Context-Scoped Chord Keymap Setup (MfKeymap)
 * ========================================================================= */
typedef enum {
    STUDIO_ACT_NONE = 0,
    STUDIO_ACT_TOGGLE_THEME,
    STUDIO_ACT_TOGGLE_HUD,
    STUDIO_ACT_JUMP_IDE,
    STUDIO_ACT_OPEN_PALETTE,
    STUDIO_ACT_TAB_1,
    STUDIO_ACT_TAB_2,
    STUDIO_ACT_TAB_3,
    STUDIO_ACT_TAB_4,
    STUDIO_ACT_TAB_5,
    STUDIO_ACT_TAB_6,
    STUDIO_ACT_TAB_7,
    STUDIO_ACT_TAB_8,
    STUDIO_ACT_CYCLE_STYLE,
    STUDIO_ACT_JUMP_GRAPHS,
    STUDIO_ACT_JUMP_CANVAS,
    STUDIO_ACT_LOAD_10K_ZIG
} StudioKeyAction;

static inline void studio_keymap_setup(MfKeymap *km) {
    mf_keymap_init(km);
    mf_keymap_set_timeout(km, 1400u);

    MfKeyStroke cmdK = { .keycode = 'K', .modifiers = MF_MOD_CMD };
    mf_keymap_bind_chord(km, "global", cmdK, (MfKeyStroke){ 'T', MF_MOD_CMD },
                         STUDIO_ACT_TOGGLE_THEME, "Toggle Light/Dark Theme");
    mf_keymap_bind_chord(km, "global", cmdK, (MfKeyStroke){ 'H', MF_MOD_CMD },
                         STUDIO_ACT_TOGGLE_HUD, "Toggle PerfHUD Overlay");
    mf_keymap_bind_chord(km, "global", cmdK, (MfKeyStroke){ 'E', MF_MOD_CMD },
                         STUDIO_ACT_JUMP_IDE, "Jump to IDE & v3 Tab");
    mf_keymap_bind_chord(km, "global", cmdK, (MfKeyStroke){ 'P', MF_MOD_CMD },
                         STUDIO_ACT_OPEN_PALETTE, "Open Command Palette");
    mf_keymap_bind_chord(km, "global", cmdK, (MfKeyStroke){ 'S', MF_MOD_CMD },
                         STUDIO_ACT_CYCLE_STYLE, "Cycle Any-Style Preset");
    mf_keymap_bind_chord(km, "global", cmdK, (MfKeyStroke){ 'G', MF_MOD_CMD },
                         STUDIO_ACT_JUMP_GRAPHS, "Jump to SVGs & Graphs Tab");
    mf_keymap_bind_chord(km, "global", cmdK, (MfKeyStroke){ 'C', MF_MOD_CMD },
                         STUDIO_ACT_JUMP_CANVAS, "Jump to GPU Drawing Canvas Tab");
    mf_keymap_bind_chord(km, "editor", cmdK, (MfKeyStroke){ 'L', MF_MOD_CMD },
                         STUDIO_ACT_LOAD_10K_ZIG, "Load 10k-Line Zig Stress Buffer");

    mf_keymap_bind_single(km, "global", (MfKeyStroke){ 'P', MF_MOD_CMD | MF_MOD_SHIFT },
                          STUDIO_ACT_TOGGLE_HUD, "Toggle PerfHUD");
    mf_keymap_bind_single(km, "global", (MfKeyStroke){ 'D', MF_MOD_CMD },
                          STUDIO_ACT_TOGGLE_THEME, "Toggle Dark Mode");
    mf_keymap_bind_single(km, "global", (MfKeyStroke){ '1', MF_MOD_CMD }, STUDIO_ACT_TAB_1, "Tab 1");
    mf_keymap_bind_single(km, "global", (MfKeyStroke){ '2', MF_MOD_CMD }, STUDIO_ACT_TAB_2, "Tab 2");
    mf_keymap_bind_single(km, "global", (MfKeyStroke){ '3', MF_MOD_CMD }, STUDIO_ACT_TAB_3, "Tab 3");
    mf_keymap_bind_single(km, "global", (MfKeyStroke){ '4', MF_MOD_CMD }, STUDIO_ACT_TAB_4, "Tab 4");
    mf_keymap_bind_single(km, "global", (MfKeyStroke){ '5', MF_MOD_CMD }, STUDIO_ACT_TAB_5, "Tab 5");
    mf_keymap_bind_single(km, "global", (MfKeyStroke){ '6', MF_MOD_CMD }, STUDIO_ACT_TAB_6, "Tab 6");
    mf_keymap_bind_single(km, "global", (MfKeyStroke){ '7', MF_MOD_CMD }, STUDIO_ACT_TAB_7, "Tab 7");
    mf_keymap_bind_single(km, "global", (MfKeyStroke){ '8', MF_MOD_CMD }, STUDIO_ACT_TAB_8, "Tab 8");
}

/* =========================================================================
 * 8. MetalForge v3.0 — IDE Code Editor Snippets, Diagnostics & 10k Generator
 * ========================================================================= */
static inline void studio_diag_set(MfDiagnostic *d, uint32_t line, uint32_t sCol, uint32_t eCol,
                                   MfDiagSeverity sev, const char *msg) {
    memset(d, 0, sizeof(*d));
    d->line = line;
    d->start_col = sCol;
    d->end_col = eCol;
    d->severity = (uint32_t)sev;
    snprintf(d->msg, sizeof(d->msg), "%s", msg ? msg : "");
}

static inline void studio_load_code_sample(MfTextBuffer *buf, MfSyntaxLang lang) {
    if (!buf) return;
    MfDiagnostic diags[4];
    uint32_t diagCount = 0;

    if (lang == MF_LANG_ZIG) {
        static const char *kZigSample =
            "// MetalForge v3.0 — 120Hz GPU Code Editor & Flex Layout\n"
            "const std = @import(\"std\");\n"
            "const mf = @import(\"metalforge\");\n"
            "\n"
            "pub const RenderStats = struct {\n"
            "    draw_calls: u32 = 4,\n"
            "    atlas_glyphs: u32 = 128,\n"
            "    blur_ms: f32 = 0.14,\n"
            "};\n"
            "\n"
            "pub fn solve(tree: *mf.FlexTree, w: f32, h: f32) void {\n"
            "    var root = mf.flexStyleDefault();\n"
            "    root.direction = .row;\n"
            "    root.justify_content = .space_evenly;\n"
            "    root.col_gap = 12.0;\n"
            "\n"
            "    const root_id = tree.addNode(mf.FLEX_INVALID, root);\n"
            "    const tint = oklab_mix(0x0284C7, 0x10B981, 0.50);\n"
            "    const unused_budget: f32 = 8.33; // 120Hz budget\n"
            "\n"
            "    if (root_id != mf.FLEX_INVALID) {\n"
            "        tree.solve(root_id, w, h);\n"
            "    }\n"
            "    const mode = \"DualKawase\";\n"
            "    const err_val: u32 = undefined_symbol + tint;\n"
            "    _ = .{ mode, err_val };\n"
            "}\n"
            "\n"
            "pub fn formatStatus(buf: []u8, fps: f32) []const u8 {\n"
            "    return std.fmt.bufPrint(buf, \"{d:.0}\", .{fps}) catch \"\";\n"
            "}\n";
        mf_textbuf_set_text(buf, kZigSample, strlen(kZigSample));
        studio_diag_set(&diags[diagCount++], 7, 4, 11, MF_DIAG_INFO,
                        "Half-res 4-pass Dual-Kawase blur (<0.15ms GPU)");
        studio_diag_set(&diags[diagCount++], 18, 10, 23, MF_DIAG_WARNING,
                        "Unused local constant 'unused_budget' (8.33ms budget)");
        studio_diag_set(&diags[diagCount++], 24, 25, 41, MF_DIAG_ERROR,
                        "Use of undeclared identifier 'undefined_symbol'");
        mf_textbuf_set_diagnostics(buf, diags, diagCount);

        /* Select 'oklab_mix' with caret right on '(' so BOTH selection + matching '(' ')' highlight show! */
        size_t selStart = mf_textbuf_line_col_to_byte(buf, 17, 17);
        size_t selEnd   = mf_textbuf_line_col_to_byte(buf, 17, 26);
        mf_textbuf_set_cursor(buf, selStart, false);
        mf_textbuf_set_cursor(buf, selEnd, true);
    } else if (lang == MF_LANG_C_OBJC) {
        static const char *kObjcSample =
            "/* MetalForge v3.0 — Objective-C + Metal 120Hz UI */\n"
            "#import \"metalforge.h\"\n"
            "\n"
            "@interface StudioPane : NSObject\n"
            "@property (nonatomic, assign) float splitRatio;\n"
            "@end\n"
            "\n"
            "@implementation StudioPane\n"
            "- (void)drawOverlay:(MFMetalContext *)ctx rect:(simd_float4)r {\n"
            "    simd_float4 tint = mf_rgba(0x0B1222, 0.64f);\n"
            "    [ctx drawBackdropBlurRect:r radius:14.0f\n"
            "                         tint:tint blurStrength:2.1f];\n"
            "    NSString *title = @\"MetalForge v3.0\";\n"
            "    int unused_tag = 42;\n"
            "    float ms = missing_gpu_metric();\n"
            "    (void)title; (void)ms;\n"
            "}\n"
            "@end\n";
        mf_textbuf_set_text(buf, kObjcSample, strlen(kObjcSample));
        studio_diag_set(&diags[diagCount++], 10, 9, 29, MF_DIAG_INFO,
                        "Triggers 4-pass Dual-Kawase blur pipeline");
        studio_diag_set(&diags[diagCount++], 13, 8, 18, MF_DIAG_WARNING,
                        "Unused variable 'unused_tag' (-Wunused-variable)");
        studio_diag_set(&diags[diagCount++], 14, 15, 33, MF_DIAG_ERROR,
                        "Implicit declaration of function 'missing_gpu_metric'");
        mf_textbuf_set_diagnostics(buf, diags, diagCount);

        size_t pos = mf_textbuf_line_col_to_byte(buf, 9, 31);
        mf_textbuf_set_cursor(buf, pos, false);
    } else if (lang == MF_LANG_JSON) {
        static const char *kJsonSample =
            "{\n"
            "  \"engine\": \"MetalForge\",\n"
            "  \"version\": \"3.0.0\",\n"
            "  \"targetFps\": 120,\n"
            "  \"glyphAtlas\": {\n"
            "    \"sizePx\": 2048,\n"
            "    \"format\": \"R8Unorm\",\n"
            "    \"singleDrawCall\": true\n"
            "  },\n"
            "  \"backdropBlur\": {\n"
            "    \"algorithm\": \"DualKawase\",\n"
            "    \"passes\": 4,\n"
            "    \"deprecatedKey\": null\n"
            "  },\n"
            "  \"chords\": [\n"
            "    \"Cmd+K Cmd+T\",\n"
            "    \"Cmd+K Cmd+H\",\n"
            "    \"Cmd+K Cmd+E\",\n"
            "    \"Cmd+K Cmd+P\"\n"
            "  ]\n"
            "}\n";
        mf_textbuf_set_text(buf, kJsonSample, strlen(kJsonSample));
        studio_diag_set(&diags[diagCount++], 5, 4, 12, MF_DIAG_INFO,
                        "2048x2048 shelf-packed R8Unorm subpixel atlas");
        studio_diag_set(&diags[diagCount++], 12, 4, 19, MF_DIAG_WARNING,
                        "Schema hint: 'deprecatedKey' is unused in v3.0");
        mf_textbuf_set_diagnostics(buf, diags, diagCount);

        size_t pos = mf_textbuf_line_col_to_byte(buf, 4, 16);
        mf_textbuf_set_cursor(buf, pos, false);
    } else {
        static const char *kMdSample =
            "# MetalForge v3.0 — Beyond GPUI\n"
            "\n"
            "> Pure Zig 0.17 + Objective-C + Metal 120Hz native UI.\n"
            "\n"
            "## Core v3.0 Capabilities\n"
            "- **Single-Draw Glyph Atlas** (`2048x2048 R8Unorm`)\n"
            "- **Dual-Kawase Blur** (`drawBackdropBlurRect:`)\n"
            "- **2-Pass Flexbox** (`MfFlexTree`, zero malloc)\n"
            "- **Reactive Signals** (`MfSignalStore` DAG)\n"
            "- **Chord Keymap** (`Cmd+K Cmd+T` / `Cmd+E`)\n"
            "\n"
            "```zig\n"
            "const id = tree.addNode(FLEX_INVALID, style);\n"
            "tree.solve(id, 1280.0, 800.0);\n"
            "```\n";
        mf_textbuf_set_text(buf, kMdSample, strlen(kMdSample));
        studio_diag_set(&diags[diagCount++], 5, 2, 29, MF_DIAG_INFO,
                        "Instanced CoreText glyph batching in 1 draw call");
        mf_textbuf_set_diagnostics(buf, diags, diagCount);

        size_t pos = mf_textbuf_line_col_to_byte(buf, 12, 23);
        mf_textbuf_set_cursor(buf, pos, false);
    }
}

static inline bool studio_populate_10k_zig(MfTextBuffer *buf) {
    if (!buf) return false;
    const size_t cap = 640u * 1024u;
    char *tmp = (char *)malloc(cap);
    if (!tmp) return false;

    size_t off = 0;
    off += (size_t)snprintf(tmp + off, cap - off,
        "// MetalForge v3.0 — 10,000-Line Zig 120Hz Stress Buffer\n"
        "const mf = @import(\"metalforge\");\n"
        "\n");

    for (uint32_t ln = 4; ln <= 10000; ln++) {
        if (off + 96 >= cap) break;
        int mod = (int)(ln % 5u);
        int n = 0;
        if (mod == 0) {
            n = snprintf(tmp + off, cap - off,
                         "pub fn kernel_%05u(x: f32) f32 { return x * %.2f; }\n",
                         ln, 1.0f + (float)(ln % 17u) * 0.05f);
        } else if (mod == 1) {
            n = snprintf(tmp + off, cap - off,
                         "const slot_%05u: u32 = 0x%04X; // O(1) visible-line draw\n",
                         ln, (ln * 2654435761u) & 0xFFFFu);
        } else if (mod == 2) {
            n = snprintf(tmp + off, cap - off,
                         "const col_%05u = mf.oklab(0x0284C7, 0x10B981, 0.%02u);\n",
                         ln, ln % 100u);
        } else if (mod == 3) {
            n = snprintf(tmp + off, cap - off,
                         "// Line %05u: single-draw-call 2048x2048 R8 glyph atlas\n", ln);
        } else {
            n = snprintf(tmp + off, cap - off,
                         "const tag_%05u = \"frame_%05u\"; // zero-alloc gap buffer\n",
                         ln, ln);
        }
        if (n > 0) off += (size_t)n;
    }

    bool ok = mf_textbuf_set_text(buf, tmp, off);
    free(tmp);
    if (ok) {
        MfDiagnostic diags[3];
        studio_diag_set(&diags[0], 4, 7, 19, MF_DIAG_INFO,
                        "10,000 lines loaded · O(visible_lines) GPU render");
        studio_diag_set(&diags[1], 10, 6, 16, MF_DIAG_WARNING,
                        "Stress test warning marker on line 11");
        studio_diag_set(&diags[2], 14, 18, 28, MF_DIAG_ERROR,
                        "Stress test error squiggle on line 15");
        mf_textbuf_set_diagnostics(buf, diags, 3);
        mf_textbuf_set_cursor(buf, mf_textbuf_line_col_to_byte(buf, 4, 19), false);
    }
    return ok;
}

/* =========================================================================
 * 9. MetalForge v4.0 — 100k LTTB Telemetry, 36-Candle OHLC, 5-Node Patch & SVG
 * ========================================================================= */
#define STUDIO_LTTB_COUNT 100000u
#define STUDIO_OHLC_COUNT 36u

static const char *const kStudioGraphNodeNames[5] = {
    "Karplus Pluck", "SVF Filter", "Stereo Reverb", "3-Band EQ", "Master Out"
};

static const char *const kStudioGraphNodeSubs[5] = {
    "Physical String", "2-Pole LPF", "Freeverb 4x2", "RBJ 120/1k/6k", "4-Bus Limiter"
};

static inline void studio_generate_lttb_telemetry(float *raw, float *ma, uint32_t count, uint32_t seed) {
    if (!raw || !ma || count == 0u) return;
    uint32_t rng = seed ? seed : 0x4040C0DEu;
    double winSum = 0.0;
    const uint32_t winN = 1024u;
    float phase = (float)(seed % 37u) * 0.21f;

    for (uint32_t i = 0; i < count; i++) {
        float t = (float)i / (float)count;
        rng = rng * 1664525u + 1013904223u;
        float n01 = (float)((rng >> 8) & 0xFFFFu) / 65536.0f - 0.5f;

        float base = 54.0f
            + 24.0f * sinf(t * 15.0f + phase)
            + 12.5f * cosf(t * 41.0f - phase * 0.7f)
            + 6.5f  * sinf(t * 118.0f + phase * 1.4f);

        /* Periodic telemetry burst transients to showcase LTTB peak preservation */
        float burst = 0.0f;
        uint32_t bmod = i % 16667u;
        if (bmod > 8200u && bmod < 8520u) {
            float u = (float)(bmod - 8200u) / 320.0f;
            burst = 18.0f * sinf(u * 3.1415926f) * (((i / 16667u) & 1u) ? 1.0f : -0.85f);
        }

        float v = base + burst + n01 * 9.5f;
        raw[i] = v;

        winSum += (double)v;
        if (i >= winN) {
            winSum -= (double)raw[i - winN];
            ma[i] = (float)(winSum / (double)winN);
        } else {
            ma[i] = (float)(winSum / (double)(i + 1u));
        }
    }
}

static inline void studio_generate_ohlc(MfOhlcBar *bars, uint32_t count, uint32_t seed) {
    if (!bars || count == 0u) return;
    uint32_t rng = seed ? seed : 0x77A4BEEFu;
    float price = 142.0f;
    for (uint32_t i = 0; i < count; i++) {
        rng = rng * 1664525u + 1013904223u;
        float r1 = (float)((rng >> 8) & 0xFFFFu) / 65536.0f;
        rng = rng * 1664525u + 1013904223u;
        float r2 = (float)((rng >> 8) & 0xFFFFu) / 65536.0f;
        rng = rng * 1664525u + 1013904223u;
        float r3 = (float)((rng >> 8) & 0xFFFFu) / 65536.0f;

        float trend = 1.9f * sinf((float)i * 0.28f + (float)(seed % 11u) * 0.4f) + 0.35f;
        float open = price;
        float delta = trend + (r1 - 0.46f) * 8.4f;
        float close = fmaxf(88.0f, open + delta);
        float hiPad = 1.2f + r2 * 4.8f;
        float loPad = 1.2f + r3 * 4.6f;
        float high = fmaxf(open, close) + hiPad;
        float low  = fmaxf(72.0f, fminf(open, close) - loPad);
        float vol  = 240.0f + fabsf(close - open) * 72.0f + r2 * 220.0f;

        bars[i] = (MfOhlcBar){
            .open = open,
            .high = high,
            .low = low,
            .close = close,
            .volume = vol
        };
        price = close + (r3 - 0.5f) * 0.9f;
    }
}

static inline void studio_setup_audio_node_graph(MfNodeGraph *g) {
    if (!g) return;
    mf_graph_init(g);

    /* 5-node staggered left-to-right Audio/GPU Signal Patch inside ~580x274 canvas.
     * Every edge flows strictly left-to-right so cubic Bezier S-curves are crisp & unobstructed! */
    const float nw = 102.0f;
    const float nh = 78.0f;
    const float xs[5] = { 10.0f, 124.0f, 238.0f, 352.0f, 466.0f };
    const float ys[5] = { 24.0f, 152.0f,  30.0f, 152.0f,  68.0f };

    int32_t nIds[5];
    for (int i = 0; i < 5; i++) {
        nIds[i] = mf_graph_add_node(g, xs[i], ys[i], nw, nh, (uint32_t)i);
    }
    if (nIds[0] >= 0) g->nodes[nIds[0]].selected = true;

    /* Typed colored ports (1=Cyan, 2=Emerald, 3=Amber, 4=Magenta) along clean bottom port row */
    int32_t p0_out = mf_graph_add_port(g, (uint32_t)nIds[0], MF_PORT_OUTPUT, 1u, nw, 62.0f);
    int32_t p1_in  = mf_graph_add_port(g, (uint32_t)nIds[1], MF_PORT_INPUT,  1u, 0.0f, 62.0f);
    int32_t p1_out = mf_graph_add_port(g, (uint32_t)nIds[1], MF_PORT_OUTPUT, 2u, nw, 62.0f);
    int32_t p2_in  = mf_graph_add_port(g, (uint32_t)nIds[2], MF_PORT_INPUT,  2u, 0.0f, 62.0f);
    int32_t p2_out = mf_graph_add_port(g, (uint32_t)nIds[2], MF_PORT_OUTPUT, 3u, nw, 62.0f);
    int32_t p3_in  = mf_graph_add_port(g, (uint32_t)nIds[3], MF_PORT_INPUT,  3u, 0.0f, 62.0f);
    int32_t p3_out = mf_graph_add_port(g, (uint32_t)nIds[3], MF_PORT_OUTPUT, 4u, nw, 62.0f);
    int32_t p4_in  = mf_graph_add_port(g, (uint32_t)nIds[4], MF_PORT_INPUT,  4u, 0.0f, 62.0f);

    if (p0_out >= 0 && p1_in >= 0) (void)mf_graph_connect(g, (uint32_t)p0_out, (uint32_t)p1_in);
    if (p1_out >= 0 && p2_in >= 0) (void)mf_graph_connect(g, (uint32_t)p1_out, (uint32_t)p2_in);
    if (p2_out >= 0 && p3_in >= 0) (void)mf_graph_connect(g, (uint32_t)p2_out, (uint32_t)p3_in);
    if (p3_out >= 0 && p4_in >= 0) (void)mf_graph_connect(g, (uint32_t)p3_out, (uint32_t)p4_in);
}

static inline bool studio_parse_emblem_svg(MfSvgDoc *out_doc) {
    if (!out_doc) return false;
    static const char *kEmblemXml =
        "<svg viewBox=\"0 0 120 120\" width=\"120\" height=\"120\">"
        "  <rect x=\"6\" y=\"6\" width=\"108\" height=\"108\" rx=\"22\" fill=\"#0B1228\" stroke=\"#00F0FF\" stroke-width=\"2.6\"/>"
        "  <circle cx=\"60\" cy=\"60\" r=\"42\" fill=\"#141B3A\" stroke=\"#FF2A85\" stroke-width=\"2.2\" opacity=\"0.95\"/>"
        "  <ellipse cx=\"60\" cy=\"60\" rx=\"46\" ry=\"18\" fill=\"none\" stroke=\"#00F0FF\" stroke-width=\"2.0\" opacity=\"0.85\"/>"
        "  <ellipse cx=\"60\" cy=\"60\" rx=\"18\" ry=\"46\" fill=\"none\" stroke=\"#39FF14\" stroke-width=\"1.8\" opacity=\"0.78\"/>"
        "  <polygon points=\"60,16 96,38 96,82 60,104 24,82 24,38\" fill=\"none\" stroke=\"#FFE600\" stroke-width=\"2.2\"/>"
        "  <path d=\"M64 26 L38 64 L57 64 L52 94 L82 54 L62 54 Z\" fill=\"#00F0FF\" stroke=\"#FFFFFF\" stroke-width=\"1.6\"/>"
        "  <polyline points=\"20,96 34,86 48,94 60,82 72,94 86,86 100,96\" fill=\"none\" stroke=\"#FF2A85\" stroke-width=\"2.4\"/>"
        "  <circle cx=\"60\" cy=\"60\" r=\"5\" fill=\"#FFE600\"/>"
        "</svg>";
    return mf_svg_parse_doc(kEmblemXml, strlen(kEmblemXml), out_doc);
}

#endif /* STUDIO_HELPERS_H */
