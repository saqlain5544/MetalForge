#include "mf_flexbox.h"
#include "mf_reactive.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static int g_pass = 0;
#define CHECK(cond, msg) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL: %s (%s:%d)\n", msg, __FILE__, __LINE__); \
        return 1; \
    } \
    g_pass++; \
} while (0)

#define APPROX(a, b, eps) (fabsf((a) - (b)) <= (eps))

static uint64_t now_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec;
}

/* =========================================================================
 * Measure Callback for Intrinsic Text Wrapping Test
 * ========================================================================= */
typedef struct {
    float chars;
    int   calls;
} TextMeasureCtx;

static void measure_wrapped_text(uint32_t node_id,
                                 float avail_w,
                                 float avail_h,
                                 void *raw_ctx,
                                 float *out_w,
                                 float *out_h) {
    (void)node_id;
    (void)avail_h;
    TextMeasureCtx *ctx = (TextMeasureCtx *)raw_ctx;
    ctx->calls++;
    float single_w = ctx->chars * 10.0f;
    if (avail_w > 0.0f && single_w > avail_w) {
        float lines = ceilf(single_w / avail_w);
        *out_w = avail_w;
        *out_h = lines * 20.0f;
    } else {
        *out_w = single_w;
        *out_h = 20.0f;
    }
}

/* =========================================================================
 * Reactive Diamond Graph Test Context
 * ========================================================================= */
typedef struct {
    MfSignalId a;
    MfSignalId b;
    MfSignalId c;
    int b_evals;
    int c_evals;
    int d_evals;
    int obs_count;
    int64_t last_val;
    int wake_count;
    uint64_t last_wake_gen;
} ReactiveTestCtx;

static MfSignalValue compute_b(const MfSignalStore *store, MfSignalId self_id, void *raw) {
    (void)self_id;
    ReactiveTestCtx *ctx = (ReactiveTestCtx *)raw;
    ctx->b_evals++;
    int64_t av = mf_signal_get_i64(store, ctx->a, 0);
    MfSignalValue v;
    memset(&v, 0, sizeof(v));
    v.kind = MF_SIG_I64;
    v.byte_len = 8;
    v.data.i64_val = av * 3;
    return v;
}

static MfSignalValue compute_c(const MfSignalStore *store, MfSignalId self_id, void *raw) {
    (void)self_id;
    ReactiveTestCtx *ctx = (ReactiveTestCtx *)raw;
    ctx->c_evals++;
    int64_t av = mf_signal_get_i64(store, ctx->a, 0);
    MfSignalValue v;
    memset(&v, 0, sizeof(v));
    v.kind = MF_SIG_I64;
    v.byte_len = 8;
    v.data.i64_val = av + 7;
    return v;
}

static MfSignalValue compute_d(const MfSignalStore *store, MfSignalId self_id, void *raw) {
    (void)self_id;
    ReactiveTestCtx *ctx = (ReactiveTestCtx *)raw;
    ctx->d_evals++;
    int64_t bv = mf_signal_get_i64(store, ctx->b, 0);
    int64_t cv = mf_signal_get_i64(store, ctx->c, 0);
    MfSignalValue v;
    memset(&v, 0, sizeof(v));
    v.kind = MF_SIG_I64;
    v.byte_len = 8;
    v.data.i64_val = bv + cv;
    return v;
}

static void on_d_observer(MfSignalStore *store,
                          MfSignalId sig_id,
                          const MfSignalValue *val,
                          void *raw) {
    (void)store;
    (void)sig_id;
    ReactiveTestCtx *ctx = (ReactiveTestCtx *)raw;
    ctx->obs_count++;
    ctx->last_val = val->data.i64_val;
}

static void on_store_wake(uint64_t gen, void *raw) {
    ReactiveTestCtx *ctx = (ReactiveTestCtx *)raw;
    ctx->wake_count++;
    ctx->last_wake_gen = gen;
}

static MfFlexTree g_tree;
static MfSignalStore g_signals;
static MfKeymap g_keymap;

int main(void) {
    /* ---------------------------------------------------------------------
     * 1. Flexbox: Grow, Shrink, Min/Max Clamping, Padding, Margin, Gap
     * --------------------------------------------------------------------- */
    mf_flex_init(&g_tree);
    MfFlexStyle root_s = mf_flex_style_default();
    root_s.direction = MF_FLEX_ROW;
    root_s.width = 1000.0f;
    root_s.height = 400.0f;
    root_s.padding[0] = 20.0f;
    root_s.padding[1] = 20.0f;
    root_s.padding[2] = 20.0f;
    root_s.padding[3] = 20.0f;
    root_s.col_gap = 10.0f;
    root_s.align_items = MF_FLEX_ALIGN_STRETCH;

    uint32_t root = mf_flex_add_node(&g_tree, MF_FLEX_INVALID, &root_s);
    CHECK(root == 0u, "root node created at id 0");

    MfFlexStyle s0 = mf_flex_style_default();
    s0.width = 200.0f;
    uint32_t c0 = mf_flex_add_node(&g_tree, root, &s0);

    MfFlexStyle s1 = mf_flex_style_default();
    s1.flex_grow = 1.0f;
    s1.max_w = 200.0f;
    uint32_t c1 = mf_flex_add_node(&g_tree, root, &s1);

    MfFlexStyle s2 = mf_flex_style_default();
    s2.flex_grow = 2.0f;
    uint32_t c2 = mf_flex_add_node(&g_tree, root, &s2);

    mf_flex_solve(&g_tree, root, 1000.0f, 400.0f);
    MfRect r0 = mf_flex_get_rect(&g_tree, c0);
    MfRect r1 = mf_flex_get_rect(&g_tree, c1);
    MfRect r2 = mf_flex_get_rect(&g_tree, c2);

    CHECK(APPROX(r0.x, 20.0f, 1e-3f) && APPROX(r0.w, 200.0f, 1e-3f) && APPROX(r0.h, 360.0f, 1e-3f), "c0 fixed + stretch");
    CHECK(APPROX(r1.x, 230.0f, 1e-3f) && APPROX(r1.w, 200.0f, 1e-3f), "c1 clamped at max_w=200");
    CHECK(APPROX(r2.x, 440.0f, 1e-3f) && APPROX(r2.w, 540.0f, 1e-3f), "c2 absorbs remaining 540px");

    /* Shrink + min_w floor */
    mf_flex_reset(&g_tree);
    MfFlexStyle sh_root_s = mf_flex_style_default();
    sh_root_s.direction = MF_FLEX_ROW;
    sh_root_s.width = 300.0f;
    sh_root_s.height = 80.0f;
    uint32_t sh_root = mf_flex_add_node(&g_tree, MF_FLEX_INVALID, &sh_root_s);

    MfFlexStyle sh_a_s = mf_flex_style_default();
    sh_a_s.flex_basis = 200.0f;
    sh_a_s.flex_shrink = 1.0f;
    sh_a_s.min_w = 180.0f;
    uint32_t sh_a = mf_flex_add_node(&g_tree, sh_root, &sh_a_s);

    MfFlexStyle sh_b_s = mf_flex_style_default();
    sh_b_s.flex_basis = 200.0f;
    sh_b_s.flex_shrink = 1.0f;
    uint32_t sh_b = mf_flex_add_node(&g_tree, sh_root, &sh_b_s);

    mf_flex_solve(&g_tree, sh_root, 300.0f, 80.0f);
    CHECK(APPROX(mf_flex_get_rect(&g_tree, sh_a).w, 180.0f, 1e-3f), "shrink respects min_w floor");
    CHECK(APPROX(mf_flex_get_rect(&g_tree, sh_b).w, 120.0f, 1e-3f), "shrink redistributes overflow");

    /* ---------------------------------------------------------------------
     * 2. Flexbox: WRAP, SPACE_AROUND, align_self, MeasureFn, Aspect Ratio, Retina Snap
     * --------------------------------------------------------------------- */
    mf_flex_reset(&g_tree);
    MfFlexStyle wr_s = mf_flex_style_default();
    wr_s.direction = MF_FLEX_ROW;
    wr_s.wrap = MF_FLEX_WRAP;
    wr_s.width = 250.0f;
    wr_s.height = 300.0f;
    wr_s.col_gap = 10.0f;
    wr_s.row_gap = 15.0f;
    wr_s.align_items = MF_FLEX_ALIGN_START;
    uint32_t wr = mf_flex_add_node(&g_tree, MF_FLEX_INVALID, &wr_s);

    MfFlexStyle wa = mf_flex_style_default(); wa.width = 100.0f; wa.height = 40.0f;
    MfFlexStyle wb = mf_flex_style_default(); wb.width = 100.0f; wb.height = 60.0f;
    MfFlexStyle wc = mf_flex_style_default(); wc.width = 100.0f; wc.height = 30.0f; wc.align_self = MF_FLEX_ALIGN_END;
    MfFlexStyle wd = mf_flex_style_default(); wd.width = 100.0f; wd.height = 50.0f;
    uint32_t na = mf_flex_add_node(&g_tree, wr, &wa);
    uint32_t nb = mf_flex_add_node(&g_tree, wr, &wb);
    uint32_t nc = mf_flex_add_node(&g_tree, wr, &wc);
    uint32_t nd = mf_flex_add_node(&g_tree, wr, &wd);
    mf_flex_solve(&g_tree, wr, 250.0f, 300.0f);

    CHECK(APPROX(mf_flex_get_rect(&g_tree, na).x, 0.0f, 1e-3f), "wrap line 1 item 0");
    CHECK(APPROX(mf_flex_get_rect(&g_tree, nb).x, 110.0f, 1e-3f), "wrap line 1 item 1");
    CHECK(APPROX(mf_flex_get_rect(&g_tree, nc).y, 95.0f, 1e-3f), "wrap line 2 align_self END");
    CHECK(APPROX(mf_flex_get_rect(&g_tree, nd).y, 75.0f, 1e-3f), "wrap line 2 row_gap exact");

    /* Intrinsic text measure + aspect ratio + Retina 2x snap */
    mf_flex_reset(&g_tree);
    TextMeasureCtx tm = { .chars = 40.0f, .calls = 0 };
    MfFlexStyle col_s = mf_flex_style_default();
    col_s.direction = MF_FLEX_COLUMN;
    col_s.width = 240.0f;
    col_s.padding[3] = 20.0f;
    col_s.padding[1] = 20.0f; /* inner width = 200px -> 400px text wraps to 2 lines (40px) */
    col_s.align_items = MF_FLEX_ALIGN_STRETCH;
    uint32_t col = mf_flex_add_node(&g_tree, MF_FLEX_INVALID, &col_s);

    MfFlexStyle txt_s = mf_flex_style_default();
    txt_s.measure_fn = measure_wrapped_text;
    txt_s.measure_ctx = &tm;
    uint32_t txt = mf_flex_add_node(&g_tree, col, &txt_s);

    MfFlexStyle ar_s = mf_flex_style_default();
    ar_s.width = 160.0f;
    ar_s.aspect_ratio = 16.0f / 9.0f;
    uint32_t ar = mf_flex_add_node(&g_tree, col, &ar_s);

    mf_flex_solve_ex(&g_tree, col, 0.3f, 0.7f, 240.0f, MF_FLEX_AUTO, 2.0f);
    MfRect tr = mf_flex_get_rect(&g_tree, txt);
    MfRect arr = mf_flex_get_rect(&g_tree, ar);
    CHECK(tm.calls > 0 && APPROX(tr.w, 200.0f, 1e-2f) && APPROX(tr.h, 40.0f, 1e-2f), "intrinsic text wrap in padded column");
    CHECK(APPROX(arr.w, 160.0f, 1e-2f) && APPROX(arr.h, 90.0f, 1e-2f), "aspect ratio 16:9 exact");
    CHECK(APPROX(tr.x, 20.5f, 1e-4f) && APPROX(tr.y, 0.5f, 1e-4f), "2x Retina edge snapping");

    /* Cycle & NaN/Inf resilience */
    mf_flex_reset(&g_tree);
    MfFlexStyle bad_s = mf_flex_style_default();
    bad_s.width = NAN;
    bad_s.height = INFINITY;
    bad_s.col_gap = -50.0f;
    bad_s.padding[0] = NAN;
    uint32_t b0 = mf_flex_add_node(&g_tree, MF_FLEX_INVALID, &bad_s);
    uint32_t b1 = mf_flex_add_node(&g_tree, b0, &bad_s);
    CHECK(!mf_flex_append_child(&g_tree, b1, b0), "cycle rejected");
    CHECK(mf_flex_add_node(&g_tree, 9999u, &bad_s) == MF_FLEX_INVALID, "invalid parent rejected");
    mf_flex_solve(&g_tree, b0, NAN, INFINITY);
    MfRect br1 = mf_flex_get_rect(&g_tree, b1);
    CHECK(isfinite(br1.x) && isfinite(br1.y) && isfinite(br1.w) && isfinite(br1.h), "NaN/Inf safe output");

    /* ---------------------------------------------------------------------
     * 3. Flexbox 1,000-Node Benchmark (<50 us target in ReleaseFast)
     * --------------------------------------------------------------------- */
    mf_flex_reset(&g_tree);
    MfFlexStyle b_root_s = mf_flex_style_default();
    b_root_s.direction = MF_FLEX_COLUMN;
    b_root_s.width = 1600.0f;
    b_root_s.height = 1200.0f;
    b_root_s.padding[0] = b_root_s.padding[1] = b_root_s.padding[2] = b_root_s.padding[3] = 8.0f;
    b_root_s.row_gap = 4.0f;
    uint32_t b_root = mf_flex_add_node(&g_tree, MF_FLEX_INVALID, &b_root_s);

    uint32_t sample_leaf = MF_FLEX_INVALID;
    for (int i = 0; i < 20; i++) {
        MfFlexStyle sec_s = mf_flex_style_default();
        sec_s.direction = MF_FLEX_ROW;
        sec_s.flex_grow = 1.0f;
        sec_s.col_gap = 4.0f;
        uint32_t sec = mf_flex_add_node(&g_tree, b_root, &sec_s);
        for (int j = 0; j < 10; j++) {
            MfFlexStyle card_s = mf_flex_style_default();
            card_s.direction = MF_FLEX_COLUMN;
            card_s.flex_grow = 1.0f;
            card_s.padding[0] = card_s.padding[1] = card_s.padding[2] = card_s.padding[3] = 2.0f;
            card_s.row_gap = 2.0f;
            uint32_t card = mf_flex_add_node(&g_tree, sec, &card_s);
            for (int k = 0; k < 4; k++) {
                MfFlexStyle leaf_s = mf_flex_style_default();
                leaf_s.flex_grow = (float)(k + 1);
                leaf_s.min_h = 4.0f;
                sample_leaf = mf_flex_add_node(&g_tree, card, &leaf_s);
            }
        }
    }
    CHECK(mf_flex_node_count(&g_tree) == 1021u, "1021-node benchmark tree built");

    for (int w = 0; w < 10; w++) {
        mf_flex_solve(&g_tree, b_root, 1600.0f, 1200.0f); /* warmup */
    }
    const int iters = 200;
    uint64_t t0 = now_ns();
    for (int i = 0; i < iters; i++) {
        mf_flex_solve(&g_tree, b_root, 1600.0f, 1200.0f);
    }
    double avg_us = (double)(now_ns() - t0) / (double)iters / 1000.0;
    MfRect slr = mf_flex_get_rect(&g_tree, sample_leaf);
    CHECK(slr.w > 100.0f && slr.h > 4.0f, "1021-node leaf rect valid");
    CHECK(mf_flex_hit_test(&g_tree, b_root, slr.x + slr.w * 0.5f, slr.y + slr.h * 0.5f) == sample_leaf, "1021-node hit test exact");
    CHECK(avg_us < 200.0, "1021-node flex solve latency < 200 us");

    /* ---------------------------------------------------------------------
     * 4. Reactive Signals: Diamond DAG, Cycle Guard, Typed Values, Wake CB
     * --------------------------------------------------------------------- */
    mf_signal_store_init(&g_signals);
    ReactiveTestCtx rctx;
    memset(&rctx, 0, sizeof(rctx));
    mf_signal_set_wake_cb(&g_signals, on_store_wake, &rctx);

    MfSignalId sa = mf_signal_create_i64(&g_signals, 4);
    rctx.a = sa;
    MfSignalId sb = mf_signal_create_computed(&g_signals, compute_b, &rctx);
    rctx.b = sb;
    MfSignalId sc = mf_signal_create_computed(&g_signals, compute_c, &rctx);
    rctx.c = sc;
    MfSignalId sd = mf_signal_create_computed(&g_signals, compute_d, &rctx);

    CHECK(mf_signal_add_dep(&g_signals, sb, sa), "dep A -> B");
    CHECK(mf_signal_add_dep(&g_signals, sc, sa), "dep A -> C");
    CHECK(mf_signal_add_dep(&g_signals, sd, sb), "dep B -> D");
    CHECK(mf_signal_add_dep(&g_signals, sd, sc), "dep C -> D");
    CHECK(!mf_signal_add_dep(&g_signals, sa, sd), "cycle D -> A rejected");
    CHECK(!mf_signal_add_dep(&g_signals, sa, sa), "self cycle rejected");

    /* Initial: A=4, B=12, C=11, D=23 */
    CHECK(mf_signal_get_i64(&g_signals, sd, -1) == 23, "initial diamond value D=23");

    uint32_t obs = mf_signal_subscribe(&g_signals, sd, on_d_observer, &rctx);
    CHECK(obs != MF_OBSERVER_INVALID, "subscribed observer to D");

    rctx.b_evals = rctx.c_evals = rctx.d_evals = rctx.wake_count = 0;

    /* Same-value write does not wake or dirty */
    CHECK(!mf_signal_set_i64(&g_signals, sa, 4), "idempotent set returns false");
    CHECK(rctx.wake_count == 0 && !mf_signal_has_dirty(&g_signals), "0% CPU idle on unchanged write");

    /* Mutate A=10 -> B=30, C=17, D=47 */
    CHECK(mf_signal_set_i64(&g_signals, sa, 10), "mutate A=10");
    CHECK(rctx.wake_count == 1 && mf_signal_dirty_generation(&g_signals) == rctx.last_wake_gen, "wake_cb fired once");
    CHECK(mf_signal_is_dirty(&g_signals, sd), "dirty propagated to D");

    uint32_t flushed = mf_signal_flush(&g_signals);
    CHECK(flushed == 1u, "observer flushed once");
    CHECK(rctx.b_evals == 1 && rctx.c_evals == 1 && rctx.d_evals == 1, "glitch-free diamond eval (1 each)");
    CHECK(rctx.obs_count == 1 && rctx.last_val == 47, "observer saw final D=47");
    CHECK(mf_signal_version(&g_signals, sd) == 2u, "D version incremented");

    /* Bytes, f32, u64, bool signals + generational ABA check */
    const char *msg = "MetalForge v3";
    MfSignalId sbytes = mf_signal_create_bytes(&g_signals, msg, strlen(msg));
    char out_bytes[64] = {0};
    size_t blen = mf_signal_get_bytes(&g_signals, sbytes, out_bytes, sizeof(out_bytes) - 1);
    CHECK(blen == strlen(msg) && strcmp(out_bytes, msg) == 0, "bytes signal exact");

    MfSignalId sf = mf_signal_create_f32(&g_signals, 1.5f);
    MfSignalId su = mf_signal_create_u64(&g_signals, 9001ull);
    MfSignalId sbool = mf_signal_create_bool(&g_signals, true);
    CHECK(APPROX(mf_signal_get_f32(&g_signals, sf, 0.0f), 1.5f, 1e-5f), "f32 signal");
    CHECK(mf_signal_get_u64(&g_signals, su, 0) == 9001ull, "u64 signal");
    CHECK(mf_signal_get_bool(&g_signals, sbool, false) == true, "bool signal");

    CHECK(mf_signal_destroy(&g_signals, sf), "destroy f32 signal");
    CHECK(!mf_signal_is_valid(&g_signals, sf), "destroyed handle invalid");
    MfSignalId sf2 = mf_signal_create_f32(&g_signals, 9.25f);
    CHECK(sf2.index == sf.index && sf2.gen != sf.gen, "generational slot reuse bumps gen");
    CHECK(!mf_signal_set_f32(&g_signals, sf, 0.0f), "stale handle mutation rejected");

    /* ---------------------------------------------------------------------
     * 5. Context-Scoped Chord Keymap: Chords, Timeouts, Scope Precedence, Format
     * --------------------------------------------------------------------- */
    mf_keymap_init(&g_keymap);
    MfKeyStroke cmd_k = { .keycode = 'K', .modifiers = MF_MOD_CMD };
    MfKeyStroke cmd_s = { .keycode = 'S', .modifiers = MF_MOD_CMD };
    MfKeyStroke cmd_c = { .keycode = 'C', .modifiers = MF_MOD_CMD };
    MfKeyStroke ctrl_shift_p = { .keycode = 'p', .modifiers = MF_MOD_CTRL | MF_MOD_SHIFT };

    CHECK(mf_keymap_bind_chord(&g_keymap, "global", cmd_k, cmd_s, 1001u, "Save All"), "bind global chord");
    CHECK(mf_keymap_bind_single(&g_keymap, "palette", cmd_k, 1002u, "Palette Quick Action"), "bind palette single");
    CHECK(mf_keymap_bind_chord(&g_keymap, "editor", cmd_k, cmd_c, 1003u, "Toggle Comment"), "bind editor chord");
    CHECK(mf_keymap_bind_single(&g_keymap, "global", ctrl_shift_p, 1004u, "Command Palette"), "bind ctrl+shift+p");

    uint32_t act = 0;
    CHECK(mf_keymap_dispatch(&g_keymap, "global", cmd_k, 1000, &act) == MF_KEYMAP_PENDING_CHORD, "global ⌘K pending");
    CHECK(mf_keymap_is_pending(&g_keymap, 1500), "pending active within timeout");
    CHECK(mf_keymap_dispatch(&g_keymap, "global", cmd_s, 1500, &act) == MF_KEYMAP_MATCHED && act == 1001u, "global ⌘K ⌘S matched");

    /* Timeout test (>1200ms) */
    CHECK(mf_keymap_dispatch(&g_keymap, "global", cmd_k, 2000, &act) == MF_KEYMAP_PENDING_CHORD, "pending started");
    CHECK(!mf_keymap_is_pending(&g_keymap, 3500), "pending expired after 1500ms");
    CHECK(mf_keymap_dispatch(&g_keymap, "global", cmd_s, 3500, &act) == MF_KEYMAP_NO_MATCH, "expired chord does not match");

    /* Specific context overrides global chord */
    CHECK(mf_keymap_dispatch(&g_keymap, "palette", cmd_k, 4000, &act) == MF_KEYMAP_MATCHED && act == 1002u, "palette overrides global");

    /* Hierarchical dot-context ("editor.code" inherits "editor") */
    CHECK(mf_keymap_dispatch(&g_keymap, "editor.code", cmd_k, 5000, &act) == MF_KEYMAP_PENDING_CHORD, "editor.code chord prefix");
    CHECK(mf_keymap_dispatch(&g_keymap, "editor.code", cmd_c, 5100, &act) == MF_KEYMAP_MATCHED && act == 1003u, "editor.code inherits editor chord");

    /* Lookup + Formatter */
    const MfKeyBinding *kb = mf_keymap_find_binding(&g_keymap, 1001u, "editor");
    CHECK(kb != NULL && strcmp(kb->label, "Save All") == 0, "find_binding lookup");

    char fmt[64];
    size_t flen = mf_keymap_format_chord(cmd_k, cmd_s, true, fmt, sizeof(fmt));
    CHECK(flen > 0 && strcmp(fmt, "⌘K ⌘S") == 0, "format chord -> ⌘K ⌘S");

    size_t flen2 = mf_keymap_format_stroke(ctrl_shift_p, fmt, sizeof(fmt));
    CHECK(flen2 > 0 && strcmp(fmt, "⌃⇧P") == 0, "format stroke -> ⌃⇧P");

    /* ---------------------------------------------------------------------
     * 6. C-ABI Struct Parity, New Helpers & Regression Guards
     * --------------------------------------------------------------------- */
    _Static_assert(sizeof(MfFlexStyle) == 128, "MfFlexStyle ABI size");
    _Static_assert(sizeof(MfSignalId) == 4, "MfSignalId ABI size");
    _Static_assert(sizeof(MfSignalValue) == 72, "MfSignalValue ABI size");
    _Static_assert(sizeof(MfSignalObserver) == 32, "MfSignalObserver ABI size");
    _Static_assert(sizeof(MfKeyStroke) == 4, "MfKeyStroke ABI size");
    _Static_assert(sizeof(MfKeyBinding) == 112, "MfKeyBinding ABI size");

    /* Flexbox §9.7 shrink clamping to 0 redistributes deficit to siblings without overflow */
    mf_flex_reset(&g_tree);
    MfFlexStyle sr_s = mf_flex_style_default();
    sr_s.direction = MF_FLEX_ROW;
    sr_s.width = 80.0f;
    sr_s.height = 40.0f;
    uint32_t sr = mf_flex_add_node(&g_tree, MF_FLEX_INVALID, &sr_s);
    MfFlexStyle fa_s = mf_flex_style_default();
    fa_s.flex_basis = 100.0f;
    fa_s.flex_shrink = 10.0f;
    fa_s.min_w = 0.0f;
    uint32_t fa_n = mf_flex_add_node(&g_tree, sr, &fa_s);
    MfFlexStyle fb_s = mf_flex_style_default();
    fb_s.flex_basis = 100.0f;
    fb_s.flex_shrink = 1.0f;
    fb_s.min_w = 0.0f;
    uint32_t fb_n = mf_flex_add_node(&g_tree, sr, &fb_s);
    mf_flex_solve(&g_tree, sr, 80.0f, 40.0f);
    CHECK(APPROX(mf_flex_get_rect(&g_tree, fa_n).w, 0.0f, 1e-3f) &&
          APPROX(mf_flex_get_rect(&g_tree, fb_n).w, 80.0f, 1e-3f),
          "Flexbox §9.7 shrink redistribution prevents container overflow");

    /* Inline signal & keystroke helpers */
    CHECK(mf_signal_id_is_valid(sa) && !mf_signal_id_is_valid(MF_SIGNAL_INVALID), "mf_signal_id_is_valid helper");
    CHECK(mf_signal_id_eql(sa, sa) && !mf_signal_id_eql(sa, sb), "mf_signal_id_eql helper");
    MfKeyStroke ks_h = mf_keystroke('K', MF_MOD_CMD);
    CHECK(ks_h.keycode == 'K' && ks_h.modifiers == MF_MOD_CMD, "mf_keystroke helper");

    /* Invalid C SignalKind enum value sanitizes to MF_SIG_NONE without UB */
    MfSignalValue raw_bad;
    memset(&raw_bad, 0, sizeof(raw_bad));
    raw_bad.kind = (MfSignalKind)999;
    MfSignalId sbad = mf_signal_create(&g_signals, raw_bad);
    MfSignalValue got_bad;
    CHECK(mf_signal_get(&g_signals, sbad, &got_bad) && got_bad.kind == MF_SIG_NONE,
          "invalid SignalKind sanitized safely");

    /* Small-buffer format_chord never emits trailing space or split UTF-8 */
    char tiny_fmt[6];
    size_t tlen = mf_keymap_format_chord(cmd_k, cmd_s, true, tiny_fmt, sizeof(tiny_fmt));
    CHECK(tlen < sizeof(tiny_fmt) && tiny_fmt[tlen] == '\0' && strcmp(tiny_fmt, "⌘K") == 0,
          "format_chord small buffer truncates cleanly without trailing space or split UTF-8");

    printf("test_flex_reactive: %d checks PASSED (1021-node flex solve: %.2f us/solve)\n", g_pass, avg_us);
    return 0;
}
