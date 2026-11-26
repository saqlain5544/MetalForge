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
#include "mf_concurrent.h"
#include "mf_flexbox.h"
#include "mf_layout.h"
#include "mf_memory.h"
#include "mf_reactive.h"
#include "mf_simd.h"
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

#endif /* STUDIO_HELPERS_H */
