#include "mf_simd.h"
#include "mf_oklch.h"
#include "mf_geom.h"
#include "mf_telemetry.h"
#include "mf_memory.h"
#include "mf_concurrent.h"
#include "mf_utf8.h"
#include "mf_flexbox.h"
#include "mf_reactive.h"
#include "mf_text_buffer.h"
#include "mf_svg.h"
#include "mf_charts.h"
#include "mf_audio.h"
#include "mf_canvas.h"
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static volatile uint64_t g_sink_u64 = 0;
static volatile float    g_sink_f32 = 0.0f;

static MfFlexTree    g_bench_flex;
static MfSignalStore g_bench_signals;
static MfKeymap      g_bench_keymap;
static MfBvh2D       g_bench_bvh;
static MfXpbdWorld   g_bench_xpbd;

typedef struct {
    MfSignalId a;
    MfSignalId b;
    MfSignalId c;
    uint64_t   obs_sum;
} BenchDagCtx;

static MfSignalValue bench_dag_b(const MfSignalStore *store, MfSignalId self_id, void *raw) {
    (void)self_id;
    BenchDagCtx *ctx = (BenchDagCtx *)raw;
    int64_t v = mf_signal_get_i64(store, ctx->a, 0) * 3 + 1;
    MfSignalValue out;
    memset(&out, 0, sizeof(out));
    out.kind = MF_SIG_I64;
    out.byte_len = 8;
    out.data.i64_val = v;
    return out;
}

static MfSignalValue bench_dag_c(const MfSignalStore *store, MfSignalId self_id, void *raw) {
    (void)self_id;
    BenchDagCtx *ctx = (BenchDagCtx *)raw;
    int64_t v = mf_signal_get_i64(store, ctx->a, 0) + 7;
    MfSignalValue out;
    memset(&out, 0, sizeof(out));
    out.kind = MF_SIG_I64;
    out.byte_len = 8;
    out.data.i64_val = v;
    return out;
}

static MfSignalValue bench_dag_d(const MfSignalStore *store, MfSignalId self_id, void *raw) {
    (void)self_id;
    BenchDagCtx *ctx = (BenchDagCtx *)raw;
    int64_t v = mf_signal_get_i64(store, ctx->b, 0) + mf_signal_get_i64(store, ctx->c, 0);
    MfSignalValue out;
    memset(&out, 0, sizeof(out));
    out.kind = MF_SIG_I64;
    out.byte_len = 8;
    out.data.i64_val = v;
    return out;
}

static void bench_dag_obs(MfSignalStore *store, MfSignalId id, const MfSignalValue *val, void *raw) {
    (void)store;
    (void)id;
    BenchDagCtx *ctx = (BenchDagCtx *)raw;
    ctx->obs_sum += (uint64_t)val->data.i64_val;
}

typedef struct {
    MfMpscQueue *q;
    uint64_t count;
} MpscBenchArg;

static void *mpsc_bench_producer(void *arg) {
    MpscBenchArg *a = (MpscBenchArg *)arg;
    for (uint64_t i = 0; i < a->count; ) {
        MfMpscMsg m = { .kind = 1, .flags = 0, .tag = i, .payload = NULL };
        if (mf_mpsc_push(a->q, m)) i++;
    }
    return NULL;
}

typedef struct {
    const float *in;
    float *out;
} ParallelWorkCtx;

static void heavy_range_work(size_t start, size_t end, void *ctx) {
    ParallelWorkCtx *w = (ParallelWorkCtx *)ctx;
    for (size_t i = start; i < end; i++) {
        float x = w->in[i];
        /* Deterministic compute workload (8 iterations of trig/sqrt mix) */
        for (int k = 0; k < 8; k++) {
            x = sinf(x * 1.13f + 0.37f) + cosf(x * 0.71f - 0.19f);
        }
        w->out[i] = x;
    }
}

int main(void) {
    printf("=== MetalForge v5.0 Core, OKLCH, ARM64 ASM, Radix/BVH/XPBD, Vector, Chart & Pro Audio Microbenchmarks (ReleaseFast, ARM64 NEON) ===\n");

    /* 1. NEON Rect Culling (16,384 rects x 2,000 iters = 32.7M rects) */
    {
        const size_t N = 16384;
        const int ITERS = 2000;
        MfRect *rects = (MfRect *)malloc(N * sizeof(MfRect));
        uint8_t *vis = (uint8_t *)malloc(N);
        for (size_t i = 0; i < N; i++) {
            rects[i] = (MfRect){ (float)((i * 37) % 2000) - 200.0f, (float)((i * 53) % 1400) - 200.0f, 64.0f, 32.0f };
        }
        MfRect clip = { 0.0f, 0.0f, 1440.0f, 900.0f };
        uint64_t t0 = mf_time_now_ns();
        uint64_t total_vis = 0;
        for (int it = 0; it < ITERS; it++) {
            total_vis += mf_simd_cull_rects(rects, N, clip, vis);
        }
        uint64_t dt = mf_time_now_ns() - t0;
        g_sink_u64 += total_vis;
        double secs = (double)dt / 1e9;
        double mrects_s = ((double)N * ITERS / 1e6) / secs;
        printf("[1] NEON cull_rects      : %8.1f M rects/s  (%.2f ns/rect)\n",
               mrects_s, (double)dt / ((double)N * ITERS));
        free(rects);
        free(vis);
    }

    /* 2. NEON MinMax f32 (65,536 floats x 2,000 iters = 524 MB scanned) */
    {
        const size_t N = 65536;
        const int ITERS = 2000;
        float *data = (float *)malloc(N * sizeof(float));
        for (size_t i = 0; i < N; i++) data[i] = sinf((float)i * 0.01f) * 1000.0f;
        uint64_t t0 = mf_time_now_ns();
        float acc = 0.0f;
        for (int it = 0; it < ITERS; it++) {
            float mn, mx;
            mf_simd_minmax_f32(data, N, &mn, &mx);
            acc += mx - mn;
        }
        uint64_t dt = mf_time_now_ns() - t0;
        g_sink_f32 += acc;
        double secs = (double)dt / 1e9;
        double gbs = ((double)N * sizeof(float) * ITERS / 1e9) / secs;
        printf("[2] NEON minmax_f32      : %8.2f GB/s       (%.1f M f32/s)\n",
               gbs, ((double)N * ITERS / 1e6) / secs);
        free(data);
    }

    /* 3. Oklab Perceptual Color Lerp (2,000,000 evals) */
    {
        const int N = 2000000;
        MfColor4 c0 = { 0.95f, 0.18f, 0.25f, 1.0f };
        MfColor4 c1 = { 0.05f, 0.65f, 0.98f, 1.0f };
        uint64_t t0 = mf_time_now_ns();
        float sum = 0.0f;
        for (int i = 0; i < N; i++) {
            float t = (float)(i & 1023) * (1.0f / 1023.0f);
            MfColor4 m = mf_color_oklab_lerp(c0, c1, t);
            sum += m.r + m.g + m.b;
        }
        uint64_t dt = mf_time_now_ns() - t0;
        g_sink_f32 += sum;
        double secs = (double)dt / 1e9;
        printf("[3] Oklab color_lerp     : %8.2f M ops/s    (%.2f ns/op)\n",
               ((double)N / 1e6) / secs, (double)dt / (double)N);
    }

    /* 4. 16-byte NEON ASCII scan & UTF-8 analyze (64 KB x 4,000 iters = 262 MB) */
    {
        const size_t N = 65536;
        const int ITERS = 4000;
        char *buf = (char *)malloc(N + 1);
        for (size_t i = 0; i < N; i++) buf[i] = (char)(' ' + (i % 95));
        buf[N] = '\0';

        uint64_t t0 = mf_time_now_ns();
        uint64_t ok = 0;
        for (int it = 0; it < ITERS; it++) {
            ok += mf_simd_is_ascii((const uint8_t *)buf, N) ? 1u : 0u;
        }
        uint64_t dt_ascii = mf_time_now_ns() - t0;

        uint64_t t1 = mf_time_now_ns();
        uint64_t cps = 0;
        for (int it = 0; it < ITERS; it++) {
            MfScriptInfo info = mf_utf8_analyze(buf, N);
            cps += info.codepoint_count;
        }
        uint64_t dt_analyze = mf_time_now_ns() - t1;
        g_sink_u64 += ok + cps;

        double gbs_ascii = ((double)N * ITERS / 1e9) / ((double)dt_ascii / 1e9);
        double gbs_analyze = ((double)N * ITERS / 1e9) / ((double)dt_analyze / 1e9);
        printf("[4] NEON is_ascii        : %8.2f GB/s\n", gbs_ascii);
        printf("[4b] NEON utf8_analyze   : %8.2f GB/s\n", gbs_analyze);
        free(buf);
    }

    /* 5. SlabPool O(1) alloc/free pairs (2,000,000 pairs) */
    {
        const int N = 2000000;
        MfSlabPool *pool = mf_slab_pool_create(48, 256);
        uint64_t t0 = mf_time_now_ns();
        uint64_t acc = 0;
        for (int i = 0; i < N; i++) {
            void *p = NULL;
            MfSlabHandle h = mf_slab_pool_alloc(pool, &p);
            acc += h.index;
            mf_slab_pool_free(pool, h);
        }
        uint64_t dt = mf_time_now_ns() - t0;
        g_sink_u64 += acc;
        double secs = (double)dt / 1e9;
        printf("[5] SlabPool alloc+free  : %8.2f M pairs/s  (%.2f ns/pair)\n",
               ((double)N / 1e6) / secs, (double)dt / (double)N);
        mf_slab_pool_destroy(pool);
    }

    /* 6. StringInterner O(1) FNV-1a lookup (4,000,000 lookups over 512 interned strings) */
    {
        const int DICT = 512;
        const int LOOKUPS = 4000000;
        MfStringInterner *si = mf_intern_create(32768, 1024);
        char keys[512][32];
        size_t klens[512];
        for (int i = 0; i < DICT; i++) {
            int n = snprintf(keys[i], sizeof(keys[i]), "widget.node_%04d.label", i);
            klens[i] = (size_t)n;
            mf_intern_str(si, keys[i], klens[i]);
        }
        uint64_t t0 = mf_time_now_ns();
        uint64_t sum = 0;
        for (int i = 0; i < LOOKUPS; i++) {
            int idx = i & (DICT - 1);
            sum += mf_intern_str(si, keys[idx], klens[idx]);
        }
        uint64_t dt = mf_time_now_ns() - t0;
        g_sink_u64 += sum;
        double secs = (double)dt / 1e9;
        printf("[6] StringInterner lookup: %8.2f M ops/s    (%.2f ns/lookup)\n",
               ((double)LOOKUPS / 1e6) / secs, (double)dt / (double)LOOKUPS);
        mf_intern_destroy(si);
    }

    /* 7. MpscQueue 4-Producer Concurrent Throughput (400,000 messages) */
    {
        MfMpscQueue *mq = mf_mpsc_create();
        const uint64_t per_prod = 100000;
        const uint64_t total = per_prod * 4;
        pthread_t th[4];
        MpscBenchArg args[4];

        uint64_t t0 = mf_time_now_ns();
        for (int t = 0; t < 4; t++) {
            args[t] = (MpscBenchArg){ .q = mq, .count = per_prod };
            pthread_create(&th[t], NULL, mpsc_bench_producer, &args[t]);
        }
        uint64_t got = 0, acc = 0;
        while (got < total) {
            MfMpscMsg m;
            if (mf_mpsc_pop(mq, &m)) { acc += m.tag; got++; }
        }
        for (int t = 0; t < 4; t++) pthread_join(th[t], NULL);
        uint64_t dt = mf_time_now_ns() - t0;
        g_sink_u64 += acc;
        double secs = (double)dt / 1e9;
        printf("[7] MpscQueue (4P/1C)    : %8.2f M msgs/s   (%.1f ns/msg)\n",
               ((double)total / 1e6) / secs, (double)dt / (double)total);
        mf_mpsc_destroy(mq);
    }

    /* 8. JobPool parallel_for Speedup (1-thread vs 4 workers + main = 5 threads) */
    {
        const size_t N = 262144;
        float *in = (float *)malloc(N * sizeof(float));
        float *out_seq = (float *)malloc(N * sizeof(float));
        float *out_par = (float *)malloc(N * sizeof(float));
        for (size_t i = 0; i < N; i++) in[i] = (float)i * 0.001f;

        ParallelWorkCtx w_seq = { in, out_seq };
        ParallelWorkCtx w_par = { in, out_par };

        /* Warmup */
        heavy_range_work(0, 1024, &w_seq);

        uint64_t t0 = mf_time_now_ns();
        heavy_range_work(0, N, &w_seq);
        uint64_t dt_seq = mf_time_now_ns() - t0;

        MfJobPool *pool = mf_jobpool_create(4);
        /* Warmup workers */
        mf_job_pool_parallel_for(pool, 4096, 512, heavy_range_work, &w_par);

        uint64_t t1 = mf_time_now_ns();
        mf_job_pool_parallel_for(pool, N, 2048, heavy_range_work, &w_par);
        uint64_t dt_par = mf_time_now_ns() - t1;

        g_sink_f32 += out_seq[N - 1] + out_par[N - 1];
        double ms_seq = (double)dt_seq / 1e6;
        double ms_par = (double)dt_par / 1e6;
        printf("[8] parallel_for (4W+1M) : %.2f ms -> %.2f ms (%.2fx speedup)\n",
               ms_seq, ms_par, ms_seq / ms_par);

        mf_jobpool_destroy(pool);
        free(in);
        free(out_seq);
        free(out_par);
    }

    /* 9. 2-Pass Flexbox Constraint Layout Engine (1,021 nodes x 5,000 solves) */
    {
        mf_flex_init(&g_bench_flex);
        mf_flex_set_backing_scale(&g_bench_flex, 2.0f);
        MfFlexStyle root_s = mf_flex_style_default();
        root_s.direction = MF_FLEX_COLUMN;
        root_s.padding[0] = root_s.padding[1] = root_s.padding[2] = root_s.padding[3] = 8.0f;
        root_s.row_gap = 4.0f;
        uint32_t root = mf_flex_add_node(&g_bench_flex, MF_FLEX_INVALID, &root_s);

        uint32_t sample_leaf = MF_FLEX_INVALID;
        for (int i = 0; i < 20; i++) {
            MfFlexStyle sec_s = mf_flex_style_default();
            sec_s.direction = MF_FLEX_ROW;
            sec_s.flex_grow = 1.0f;
            sec_s.col_gap = 4.0f;
            uint32_t sec = mf_flex_add_node(&g_bench_flex, root, &sec_s);
            for (int j = 0; j < 10; j++) {
                MfFlexStyle card_s = mf_flex_style_default();
                card_s.direction = MF_FLEX_COLUMN;
                card_s.flex_grow = 1.0f;
                card_s.padding[0] = card_s.padding[1] = card_s.padding[2] = card_s.padding[3] = 2.0f;
                card_s.row_gap = 2.0f;
                uint32_t card = mf_flex_add_node(&g_bench_flex, sec, &card_s);
                for (int k = 0; k < 4; k++) {
                    MfFlexStyle leaf_s = mf_flex_style_default();
                    leaf_s.flex_grow = (float)(k + 1);
                    leaf_s.min_h = 4.0f;
                    sample_leaf = mf_flex_add_node(&g_bench_flex, card, &leaf_s);
                }
            }
        }

        /* Warmup */
        for (int w = 0; w < 64; w++) mf_flex_solve(&g_bench_flex, root, 1600.0f, 1200.0f);

        const int ITERS = 5000;
        uint64_t t0 = mf_time_now_ns();
        float acc = 0.0f;
        for (int it = 0; it < ITERS; it++) {
            mf_flex_solve(&g_bench_flex, root, 1600.0f, 1200.0f);
            MfRect r = mf_flex_get_rect(&g_bench_flex, sample_leaf);
            acc += r.x + r.w;
        }
        uint64_t dt = mf_time_now_ns() - t0;
        g_sink_f32 += acc;
        double us_per_solve = ((double)dt / (double)ITERS) / 1000.0;
        double solves_per_sec = (double)ITERS / ((double)dt / 1e9);
        printf("[9] Flexbox (1,021 nodes): %8.2f us/solve   (%.0f solves/s)\n",
               us_per_solve, solves_per_sec);
    }

    /* 10. Gap-Buffer Mid-File Edits (10,000-line doc, 100,000 localized edits) */
    {
        MfTextBuffer *tb = mf_textbuf_create(MF_TEXTBUF_DEFAULT_CAPACITY);
        const char *line = "pub fn renderFrame(dt: f32, idx: u32) void { const v = @as(f32, 1.5) * dt; // 120Hz }\n";
        const size_t line_len = strlen(line);
        for (uint32_t i = 0; i < 10000; i++) {
            (void)mf_textbuf_insert(tb, line, line_len);
        }

        size_t mid = mf_textbuf_line_col_to_byte(tb, 5000, 12);
        mf_textbuf_set_cursor(tb, mid, false);

        /* Warmup gap move + local edits */
        for (int w = 0; w < 16; w++) {
            char c = (char)('a' + (w % 26));
            (void)mf_textbuf_insert(tb, &c, 1);
            (void)mf_textbuf_backspace(tb);
        }

        const int ROUNDS = 2000;
        const int BURST = 25; /* 25 inserts + 25 backspaces = 50 edits/round -> 100,000 edits */
        const int TOTAL_EDITS = ROUNDS * BURST * 2;
        uint64_t t0 = mf_time_now_ns();
        uint64_t ok_cnt = 0;
        for (int r = 0; r < ROUNDS; r++) {
            for (int b = 0; b < BURST; b++) {
                char c = (char)('a' + ((r + b) % 26));
                ok_cnt += mf_textbuf_insert(tb, &c, 1) ? 1u : 0u;
            }
            for (int b = 0; b < BURST; b++) {
                ok_cnt += mf_textbuf_backspace(tb) ? 1u : 0u;
            }
        }
        uint64_t dt = mf_time_now_ns() - t0;
        g_sink_u64 += ok_cnt + mf_textbuf_len(tb);
        double ns_per_edit = (double)dt / (double)TOTAL_EDITS;
        double m_edits_s = ((double)TOTAL_EDITS / 1e6) / ((double)dt / 1e9);
        printf("[10] GapBuffer mid-edits : %8.2f ns/edit    (%.2f M edits/s, 10k-line doc)\n",
               ns_per_edit, m_edits_s);
        mf_textbuf_destroy(tb);
    }

    /* 11. Zero-Alloc Single-Pass Syntax Highlighter (10,000 lines Zig x 50 passes) */
    {
        static const char *zig_samples[8] = {
            "pub const Flexbox = @import(\"flexbox.zig\"); // 2-pass zero-alloc constraint solver",
            "export fn mf_flex_solve(tree: ?*MfFlexTree, root: u32, w: f32, h: f32) void {",
            "    const self = tree orelse return;",
            "    if (root >= self.node_count or @isnan(w)) return;",
            "    var total_grow: f32 = 0.0; // accumulate flex_grow weights across line",
            "    for (0..child_count) |idx| { total_grow += @max(0.0, styles[idx].flex_grow); }",
            "    const snapped: f32 = @round(cursor_x * scale) / scale; /* 2x Retina snap */",
            "    return @addWithOverflow(hash_acc, 0x9E3779B9)[0] ^ 0b1010_0101;",
        };
        const uint32_t NLINES = 10000;
        const int PASSES = 50;
        size_t lens[8];
        for (int i = 0; i < 8; i++) lens[i] = strlen(zig_samples[i]);

        MfSyntaxToken toks[64];
        bool bc = false;

        /* Warmup */
        for (uint32_t i = 0; i < 256; i++) {
            uint32_t k = i & 7u;
            (void)mf_syntax_tokenize_line(MF_LANG_ZIG, zig_samples[k], lens[k], bc, toks, 64, &bc);
        }

        uint64_t t0 = mf_time_now_ns();
        uint64_t total_toks = 0;
        for (int p = 0; p < PASSES; p++) {
            bc = false;
            for (uint32_t i = 0; i < NLINES; i++) {
                uint32_t k = i & 7u;
                total_toks += mf_syntax_tokenize_line(MF_LANG_ZIG, zig_samples[k], lens[k], bc, toks, 64, &bc);
            }
        }
        uint64_t dt = mf_time_now_ns() - t0;
        g_sink_u64 += total_toks;
        double total_lines = (double)NLINES * (double)PASSES;
        double secs = (double)dt / 1e9;
        double us_per_line = ((double)dt / total_lines) / 1000.0;
        double m_toks_s = ((double)total_toks / 1e6) / secs;
        printf("[11] Syntax (10k ln Zig) : %8.3f us/line    (%.2f M tokens/s, %.2f ms/10k lines)\n",
               us_per_line, m_toks_s, us_per_line * 10.0);
    }

    /* 12. Reactive Signal DAG Flush & Context-Scoped Keymap Chord Dispatch */
    {
        /* 12a. Reactive Diamond DAG Flush (A -> B,C -> D + observer, 500,000 flushes) */
        mf_signal_store_init(&g_bench_signals);
        BenchDagCtx dctx;
        memset(&dctx, 0, sizeof(dctx));
        dctx.a = mf_signal_create_i64(&g_bench_signals, 1);
        dctx.b = mf_signal_create_computed(&g_bench_signals, bench_dag_b, &dctx);
        dctx.c = mf_signal_create_computed(&g_bench_signals, bench_dag_c, &dctx);
        MfSignalId sd = mf_signal_create_computed(&g_bench_signals, bench_dag_d, &dctx);
        (void)mf_signal_add_dep(&g_bench_signals, dctx.b, dctx.a);
        (void)mf_signal_add_dep(&g_bench_signals, dctx.c, dctx.a);
        (void)mf_signal_add_dep(&g_bench_signals, sd, dctx.b);
        (void)mf_signal_add_dep(&g_bench_signals, sd, dctx.c);
        (void)mf_signal_subscribe(&g_bench_signals, sd, bench_dag_obs, &dctx);

        for (int w = 0; w < 64; w++) {
            (void)mf_signal_set_i64(&g_bench_signals, dctx.a, (int64_t)(w + 2));
            (void)mf_signal_flush(&g_bench_signals);
        }

        const int DAG_ITERS = 500000;
        uint64_t t0 = mf_time_now_ns();
        uint64_t flushed_total = 0;
        for (int i = 0; i < DAG_ITERS; i++) {
            (void)mf_signal_set_i64(&g_bench_signals, dctx.a, (int64_t)(i + 100));
            flushed_total += mf_signal_flush(&g_bench_signals);
        }
        uint64_t dt_dag = mf_time_now_ns() - t0;
        g_sink_u64 += flushed_total + dctx.obs_sum;
        double dag_ns = (double)dt_dag / (double)DAG_ITERS;
        double dag_mops = ((double)DAG_ITERS / 1e6) / ((double)dt_dag / 1e9);
        printf("[12] Reactive DAG flush  : %8.2f M ops/s    (%.1f ns/op)\n", dag_mops, dag_ns);

        /* 12b. Context-Scoped Keymap Chord Dispatch (32 bindings, 1,000,000 stroke dispatches) */
        mf_keymap_init(&g_bench_keymap);
        for (uint32_t i = 0; i < 24; i++) {
            MfKeyStroke s = { .keycode = (uint16_t)('A' + (i % 26)), .modifiers = MF_MOD_CMD | MF_MOD_ALT };
            (void)mf_keymap_bind_single(&g_bench_keymap, "global", s, 100u + i, "Global Action");
        }
        MfKeyStroke cmd_k = { .keycode = 'K', .modifiers = MF_MOD_CMD };
        MfKeyStroke cmd_s = { .keycode = 'S', .modifiers = MF_MOD_CMD };
        MfKeyStroke cmd_c = { .keycode = 'C', .modifiers = MF_MOD_CMD };
        (void)mf_keymap_bind_chord(&g_bench_keymap, "global", cmd_k, cmd_s, 1001u, "Save All");
        (void)mf_keymap_bind_chord(&g_bench_keymap, "editor", cmd_k, cmd_c, 1002u, "Toggle Comment");

        uint32_t act = 0;
        for (int w = 0; w < 64; w++) {
            (void)mf_keymap_dispatch(&g_bench_keymap, "editor.code", cmd_k, 1000u, &act);
            (void)mf_keymap_dispatch(&g_bench_keymap, "editor.code", cmd_c, 1050u, &act);
        }

        const int CHORD_PAIRS = 500000; /* 1,000,000 stroke dispatches */
        const int TOTAL_DISPATCHES = CHORD_PAIRS * 2;
        uint64_t t1 = mf_time_now_ns();
        uint64_t act_sum = 0;
        uint64_t ts = 10000u;
        for (int i = 0; i < CHORD_PAIRS; i++) {
            (void)mf_keymap_dispatch(&g_bench_keymap, "editor.code", cmd_k, ts, &act);
            (void)mf_keymap_dispatch(&g_bench_keymap, "editor.code", cmd_c, ts + 50u, &act);
            act_sum += act;
            ts += 100u;
        }
        uint64_t dt_km = mf_time_now_ns() - t1;
        g_sink_u64 += act_sum;
        double km_ns = (double)dt_km / (double)TOTAL_DISPATCHES;
        double km_mops = ((double)TOTAL_DISPATCHES / 1e6) / ((double)dt_km / 1e9);
        printf("[12b] Keymap chord disp  : %8.2f M ops/s    (%.1f ns/op)\n", km_mops, km_ns);
    }

    /* 13. LTTB Downsample (1,000,000 -> 1,000 pts) */
    {
        const uint32_t N = 1000000;
        const uint32_t TARGET = 1000;
        const int ITERS = 40;
        float *in_y = (float *)malloc((size_t)N * sizeof(float));
        MfChartPoint out_pts[1000];
        for (uint32_t i = 0; i < N; i++) {
            float t = (float)i * 0.001f;
            in_y[i] = sinf(t) + 0.35f * cosf(t * 7.3f) + 0.15f * sinf(t * 31.7f);
        }

        /* Warmup */
        for (int w = 0; w < 3; w++) {
            (void)mf_chart_lttb(NULL, in_y, N, TARGET, out_pts);
        }

        uint64_t t0 = mf_time_now_ns();
        uint64_t total_out = 0;
        float acc = 0.0f;
        for (int it = 0; it < ITERS; it++) {
            uint32_t n_out = mf_chart_lttb(NULL, in_y, N, TARGET, out_pts);
            total_out += n_out;
            acc += out_pts[0].y + out_pts[TARGET / 2].y + out_pts[TARGET - 1].y;
        }
        uint64_t dt = mf_time_now_ns() - t0;
        g_sink_u64 += total_out;
        g_sink_f32 += acc;
        double secs = (double)dt / 1e9;
        double ms_per_call = ((double)dt / (double)ITERS) / 1e6;
        double mpts_s = ((double)N * (double)ITERS / 1e6) / secs;
        printf("[13] LTTB (1M -> 1,000)  : %8.2f ms         (%.1f M pts/s)\n",
               ms_per_call, mpts_s);
        free(in_y);
    }

    /* 14. 1024-pt Radix-2 Real FFT + Hann Window */
    {
        const uint32_t N = 1024;
        const int ITERS = 50000;
        float samples[1024];
        float mag_lin[513];
        float mag_db[513];
        for (uint32_t i = 0; i < N; i++) {
            float phase = (float)i * (2.0f * 3.14159265f / (float)N);
            samples[i] = 0.6f * sinf(phase * 16.0f) + 0.3f * cosf(phase * 93.0f) + 0.1f * sinf(phase * 251.0f);
        }

        /* Warmup */
        for (int w = 0; w < 64; w++) {
            (void)mf_fft_real_magnitude(samples, N, true, mag_lin, mag_db);
        }

        uint64_t t0 = mf_time_now_ns();
        uint64_t bin_sum = 0;
        float acc = 0.0f;
        for (int it = 0; it < ITERS; it++) {
            bin_sum += mf_fft_real_magnitude(samples, N, true, mag_lin, mag_db);
            acc += mag_lin[16] + mag_db[93];
        }
        uint64_t dt = mf_time_now_ns() - t0;
        g_sink_u64 += bin_sum;
        g_sink_f32 += acc;
        double secs = (double)dt / 1e9;
        double us_per_fft = ((double)dt / (double)ITERS) / 1000.0;
        double ffts_s = (double)ITERS / secs;
        printf("[14] 1024-pt Real FFT    : %8.2f us/FFT     (%.0f FFTs/s, +Hann)\n",
               us_per_fft, ffts_s);
    }

    /* 15. SVG Path Parse + Ear-Clipping Triangulate + AA Stroke (all 32 icons) */
    {
        const char *icons[MF_ICON_COUNT];
        size_t icon_lens[MF_ICON_COUNT];
        for (uint32_t id = 0; id < MF_ICON_COUNT; id++) {
            icons[id] = mf_svg_builtin_icon(id);
            icon_lens[id] = icons[id] ? strlen(icons[id]) : 0;
        }

        MfSvgPoint verts[512];
        MfSvgSubpath sps[16];
        uint32_t tri_idx[1024];
        MfSvgStrokeVertex sv[2048];
        uint32_t si[4096];

        /* Warmup */
        for (int w = 0; w < 4; w++) {
            for (uint32_t id = 0; id < MF_ICON_COUNT; id++) {
                MfSvgPathResult pr = mf_svg_parse_path(icons[id], icon_lens[id], 0.25f, verts, 512, sps, 16);
                for (uint32_t s = 0; s < pr.subpath_count; s++) {
                    if (sps[s].vertex_count >= 3) {
                        (void)mf_svg_triangulate(verts + sps[s].vertex_offset, sps[s].vertex_count, tri_idx, 1024);
                    }
                    if (sps[s].vertex_count >= 2) {
                        (void)mf_svg_tessellate_stroke(
                            verts + sps[s].vertex_offset, sps[s].vertex_count, sps[s].closed,
                            1.75f, MF_SVG_JOIN_MITER, MF_SVG_CAP_ROUND, 4.0f, 1.0f,
                            sv, 2048, si, 4096);
                    }
                }
            }
        }

        const int PASSES = 400;
        const int TOTAL_ICONS = PASSES * MF_ICON_COUNT;
        uint64_t t0 = mf_time_now_ns();
        uint64_t geom_sum = 0;
        float acc = 0.0f;
        for (int p = 0; p < PASSES; p++) {
            for (uint32_t id = 0; id < MF_ICON_COUNT; id++) {
                MfSvgPathResult pr = mf_svg_parse_path(icons[id], icon_lens[id], 0.25f, verts, 512, sps, 16);
                geom_sum += pr.vertex_count;
                for (uint32_t s = 0; s < pr.subpath_count; s++) {
                    if (sps[s].vertex_count >= 3) {
                        geom_sum += mf_svg_triangulate(
                            verts + sps[s].vertex_offset, sps[s].vertex_count, tri_idx, 1024);
                    }
                    if (sps[s].vertex_count >= 2) {
                        MfSvgStrokeResult sr = mf_svg_tessellate_stroke(
                            verts + sps[s].vertex_offset, sps[s].vertex_count, sps[s].closed,
                            1.75f, MF_SVG_JOIN_MITER, MF_SVG_CAP_ROUND, 4.0f, 1.0f,
                            sv, 2048, si, 4096);
                        geom_sum += sr.index_count;
                        if (sr.vertex_count > 0) acc += sv[0].x;
                    }
                }
            }
        }
        uint64_t dt = mf_time_now_ns() - t0;
        g_sink_u64 += geom_sum;
        g_sink_f32 += acc;
        double secs = (double)dt / 1e9;
        double us_per_icon = ((double)dt / (double)TOTAL_ICONS) / 1000.0;
        double icons_s = (double)TOTAL_ICONS / secs;
        printf("[15] SVG Parse+Tri+Stroke: %8.2f us/icon    (%.0f icons/s, 32-icon pack)\n",
               us_per_icon, icons_s);
    }

    /* 16. Pro Audio DSP (Karplus-Strong Pluck + 2-Op FM + 3-Band EQ + Freeverb + Compressor) */
    {
        const uint32_t BLOCK_FRAMES = 256;
        const int BLOCKS = 4000;
        float buf_l[256];
        float buf_r[256];

        mf_audio_reset_voices();
        mf_audio_bus_set(MF_AUDIO_BUS_MASTER, 1.0f, 0.0f, false);
        mf_audio_bus_set(MF_AUDIO_BUS_MUSIC,  1.0f, 0.0f, false);
        mf_audio_bus_set(MF_AUDIO_BUS_SFX,    1.0f, 0.0f, false);
        mf_audio_bus_set(MF_AUDIO_BUS_VOICE,  1.0f, 0.0f, false);
        mf_audio_set_master_gain(0.9f);
        mf_audio_set_muted(false);
        mf_audio_set_eq(3.5f, -1.5f, 4.0f);
        mf_audio_set_delay(0.0f, 0.0f, 0.0f);
        mf_audio_set_reverb(0.78f, 0.35f, 0.35f);
        mf_audio_set_compressor(-14.0f, 4.0f, 3.0f, 60.0f, 2.0f);

        /* Warmup DSP buffers & reverb combs */
        mf_audio_play_pluck(60.0f, 0.25f, 0.7f, -0.2f, 0.55f);
        mf_audio_play_fm(67.0f, 2.0f, 3.2f, 0.8f, 0.2f, 0.45f);
        for (int w = 0; w < 16; w++) {
            mf_audio_render_offline(buf_l, buf_r, BLOCK_FRAMES);
        }

        uint64_t t0 = mf_time_now_ns();
        float acc = 0.0f;
        for (int b = 0; b < BLOCKS; b++) {
            if ((b & 63) == 0) {
                float note = 57.0f + (float)((b >> 6) % 12);
                mf_audio_play_pluck(note, 0.25f, 0.7f, -0.25f, 0.50f);
                mf_audio_play_fm(note + 7.0f, 2.0f, 3.2f, 0.5f, 0.25f, 0.40f);
            }
            mf_audio_render_offline(buf_l, buf_r, BLOCK_FRAMES);
            acc += buf_l[0] + buf_r[BLOCK_FRAMES - 1];
        }
        uint64_t dt = mf_time_now_ns() - t0;
        g_sink_f32 += acc;
        double us_per_block = ((double)dt / (double)BLOCKS) / 1000.0;
        double rt_block_us = ((double)BLOCK_FRAMES / 48000.0) * 1e6; /* 5333.33 us @ 48kHz */
        double x_realtime = rt_block_us / us_per_block;
        printf("[16] Pro Audio DSP (256f): %8.2f us/block   (%.0fx real-time @ 48kHz)\n",
               us_per_block, x_realtime);

        mf_audio_reset_voices();
    }

    /* 17. Canvas 500-stroke tessellation (NEON AABB cull + Catmull-Rom variable-width ribbons) */
    {
        MfCanvas *c = mf_canvas_create();
        MfCanvasVert *verts = (MfCanvasVert *)malloc(262144u * sizeof(MfCanvasVert));
        uint32_t *indices = (uint32_t *)malloc(524288u * sizeof(uint32_t));
        if (c && verts && indices) {
            MfCanvasBrush pen = mf_canvas_default_brush(MF_CANVAS_TOOL_PEN);
            pen.size = 4.5f;
            pen.smoothing = 0.25f;
            pen.pressure_sensitivity = 0.85f;
            for (int s = 0; s < 500; s++) {
                float bx, by;
                if (s < 380) {
                    bx = -540.0f + (float)(s % 20) * 54.0f;
                    by = -340.0f + (float)(s / 20) * 36.0f;
                } else {
                    /* Offscreen strokes to exercise 4-wide NEON AABB frustum culling */
                    int k = s - 380;
                    bx = 2400.0f + (float)(k % 12) * 45.0f;
                    by = 1800.0f + (float)(k / 12) * 45.0f;
                }
                (void)mf_canvas_stroke_begin(c, bx, by, 0.35f, pen);
                for (int p = 1; p < 12; p++) {
                    float fp = (float)p;
                    (void)mf_canvas_stroke_point(
                        c,
                        bx + fp * 3.0f,
                        by + sinf(fp * 0.65f + (float)s * 0.1f) * 9.0f,
                        0.25f + 0.70f * sinf(fp * 0.26f),
                        false);
                }
                (void)mf_canvas_stroke_end(c);
            }

            uint32_t vc = 0u, ic = 0u, culled = 0u;
            /* Warmup */
            for (int w = 0; w < 8; w++) {
                (void)mf_canvas_tessellate_visible(c, 0.0f, 0.0f, 1280.0f, 800.0f,
                                                   verts, 262144u, indices, 524288u,
                                                   &vc, &ic, &culled);
            }

            const int ITERS = 200;
            uint64_t t0 = mf_time_now_ns();
            uint64_t total_tris = 0u;
            float acc = 0.0f;
            for (int it = 0; it < ITERS; it++) {
                (void)mf_canvas_tessellate_visible(c, 0.0f, 0.0f, 1280.0f, 800.0f,
                                                   verts, 262144u, indices, 524288u,
                                                   &vc, &ic, &culled);
                total_tris += (uint64_t)(ic / 3u);
                if (vc > 0u) acc += verts[0].pos[0] + verts[vc - 1u].pos[1];
            }
            uint64_t dt = mf_time_now_ns() - t0;
            g_sink_u64 += total_tris + culled;
            g_sink_f32 += acc;
            double ms_per_frame = ((double)dt / (double)ITERS) / 1e6;
            double fps_cap = 1000.0 / ms_per_frame;
            printf("[17] Canvas 500-stroke   : %8.3f ms/frame   (%.0f fps, %u verts, %u tris, %u culled)\n",
                   ms_per_frame, fps_cap, vc, ic / 3u, culled);
        }
        free(verts);
        free(indices);
        mf_canvas_destroy(c);
    }

    /* 18. OKLCH Halley-Newton Gamut Clip + sRGB Conversion (2,000,000 evals) */
    {
        const int N = 2000000;
        /* Warmup */
        float warm = 0.0f;
        for (int w = 0; w < 1024; w++) {
            MfOklch c = { 0.65f, 0.38f, (float)(w % 360), 1.0f };
            MfColor4 rgb = mf_oklch_to_srgb(c);
            warm += rgb.r + rgb.g + rgb.b;
        }
        g_sink_f32 += warm;

        uint64_t t0 = mf_time_now_ns();
        float acc = 0.0f;
        for (int i = 0; i < N; i++) {
            float l = 0.25f + (float)((i >> 9) & 63) * (0.60f / 63.0f);
            float h = (float)(i & 511) * (360.0f / 512.0f);
            MfOklch lch = { l, 0.38f, h, 1.0f };
            MfColor4 rgb = mf_oklch_to_srgb(lch);
            acc += rgb.r + rgb.g + rgb.b;
        }
        uint64_t dt = mf_time_now_ns() - t0;
        g_sink_f32 += acc;
        double secs = (double)dt / 1e9;
        double mops = ((double)N / 1e6) / secs;
        double ns_op = (double)dt / (double)N;
        printf("[18] OKLCH Halley+sRGB   : %8.2f M ops/s    (%.2f ns/op)\n", mops, ns_op);
    }

    /* 19. Hand-Tuned ARM64 NEON ASM Kernels vs Zig Reference (64K elements) */
#if defined(__aarch64__) || defined(_M_ARM64)
    {
        const size_t N = 65536;
        const int ASCII_ITERS = 8000;
        const int FLOAT_ITERS = 4000;

        uint8_t *ascii_buf = (uint8_t *)malloc(N);
        float *fa = (float *)malloc(N * sizeof(float));
        float *fb = (float *)malloc(N * sizeof(float));
        for (size_t i = 0; i < N; i++) {
            ascii_buf[i] = (uint8_t)(' ' + (i % 95));
            fa[i] = sinf((float)i * 0.013f) * 500.0f;
            fb[i] = cosf((float)i * 0.017f) * 250.0f;
        }

        /* 19a. is_ascii (64 KB) */
        uint64_t ok = 0;
        for (int w = 0; w < 64; w++) {
            ok += mf_simd_is_ascii(ascii_buf, N) ? 1u : 0u;
            ok += mf_asm_is_ascii(ascii_buf, N) ? 1u : 0u;
        }
        uint64_t t0 = mf_time_now_ns();
        for (int it = 0; it < ASCII_ITERS; it++) {
            ok += mf_simd_is_ascii(ascii_buf, N) ? 1u : 0u;
        }
        uint64_t dt_zig_asc = mf_time_now_ns() - t0;

        uint64_t t1 = mf_time_now_ns();
        for (int it = 0; it < ASCII_ITERS; it++) {
            ok += mf_asm_is_ascii(ascii_buf, N) ? 1u : 0u;
        }
        uint64_t dt_asm_asc = mf_time_now_ns() - t1;
        g_sink_u64 += ok;
        double gbs_zig_asc = ((double)N * ASCII_ITERS) / (double)dt_zig_asc;
        double gbs_asm_asc = ((double)N * ASCII_ITERS) / (double)dt_asm_asc;

        /* 19b. minmax_f32 (64K floats = 256 KB) */
        float acc_mm = 0.0f;
        for (int w = 0; w < 32; w++) {
            float mn, mx;
            if (mf_simd_minmax_f32(fa, N, &mn, &mx)) acc_mm += mx - mn;
            if (mf_asm_minmax_f32(fa, N, &mn, &mx)) acc_mm += mx - mn;
        }
        uint64_t t2 = mf_time_now_ns();
        for (int it = 0; it < FLOAT_ITERS; it++) {
            float mn, mx;
            if (mf_simd_minmax_f32(fa, N, &mn, &mx)) acc_mm += mx - mn;
        }
        uint64_t dt_zig_mm = mf_time_now_ns() - t2;

        uint64_t t3 = mf_time_now_ns();
        for (int it = 0; it < FLOAT_ITERS; it++) {
            float mn, mx;
            if (mf_asm_minmax_f32(fa, N, &mn, &mx)) acc_mm += mx - mn;
        }
        uint64_t dt_asm_mm = mf_time_now_ns() - t3;
        g_sink_f32 += acc_mm;
        double gbs_zig_mm = ((double)N * sizeof(float) * FLOAT_ITERS) / (double)dt_zig_mm;
        double gbs_asm_mm = ((double)N * sizeof(float) * FLOAT_ITERS) / (double)dt_asm_mm;

        /* 19c. dot_f32 (64K x 2 floats = 512 KB) */
        float acc_dot = 0.0f;
        for (int w = 0; w < 32; w++) {
            acc_dot += mf_simd_dot_f32(fa, fb, N);
            acc_dot += mf_asm_dot_f32(fa, fb, N);
        }
        uint64_t t4 = mf_time_now_ns();
        for (int it = 0; it < FLOAT_ITERS; it++) {
            acc_dot += mf_simd_dot_f32(fa, fb, N);
        }
        uint64_t dt_zig_dot = mf_time_now_ns() - t4;

        uint64_t t5 = mf_time_now_ns();
        for (int it = 0; it < FLOAT_ITERS; it++) {
            acc_dot += mf_asm_dot_f32(fa, fb, N);
        }
        uint64_t dt_asm_dot = mf_time_now_ns() - t5;
        g_sink_f32 += acc_dot;
        double gbs_zig_dot = ((double)N * 2.0 * sizeof(float) * FLOAT_ITERS) / (double)dt_zig_dot;
        double gbs_asm_dot = ((double)N * 2.0 * sizeof(float) * FLOAT_ITERS) / (double)dt_asm_dot;

        printf("[19] ARM64 ASM (64K)     : is_ascii %6.2f GB/s (%.2fx vs Zig %.2f) | minmax %6.2f GB/s (%.2fx vs %.2f) | dot %6.2f GB/s (%.2fx vs %.2f)\n",
               gbs_asm_asc, gbs_asm_asc / gbs_zig_asc, gbs_zig_asc,
               gbs_asm_mm,  gbs_asm_mm  / gbs_zig_mm,  gbs_zig_mm,
               gbs_asm_dot, gbs_asm_dot / gbs_zig_dot, gbs_zig_dot);

        free(ascii_buf);
        free(fa);
        free(fb);
    }
#endif

    /* 20. O(N) 4-Pass 8-Bit LSD Radix Sort (100,000 u32 key/payload pairs) */
    {
        const size_t N = 100000;
        const int ITERS = 60;
        uint32_t *seed_k = (uint32_t *)malloc(N * sizeof(uint32_t));
        uint32_t *seed_p = (uint32_t *)malloc(N * sizeof(uint32_t));
        uint32_t *keys   = (uint32_t *)malloc(N * sizeof(uint32_t));
        uint32_t *pays   = (uint32_t *)malloc(N * sizeof(uint32_t));
        uint32_t *sk     = (uint32_t *)malloc(N * sizeof(uint32_t));
        uint32_t *sp     = (uint32_t *)malloc(N * sizeof(uint32_t));

        uint32_t rng = 0xDEADBEEFu;
        for (size_t i = 0; i < N; i++) {
            rng ^= rng << 13;
            rng ^= rng >> 17;
            rng ^= rng << 5;
            seed_k[i] = rng;
            seed_p[i] = (uint32_t)i;
        }

        /* Warmup */
        for (int w = 0; w < 4; w++) {
            memcpy(keys, seed_k, N * sizeof(uint32_t));
            memcpy(pays, seed_p, N * sizeof(uint32_t));
            mf_radix_sort_u32_pairs(keys, pays, N, sk, sp);
        }

        uint64_t dt_total = 0;
        uint64_t acc = 0;
        for (int it = 0; it < ITERS; it++) {
            memcpy(keys, seed_k, N * sizeof(uint32_t));
            memcpy(pays, seed_p, N * sizeof(uint32_t));
            uint64_t t0 = mf_time_now_ns();
            mf_radix_sort_u32_pairs(keys, pays, N, sk, sp);
            dt_total += mf_time_now_ns() - t0;
            acc += keys[0] + keys[N / 2] + pays[N - 1];
        }
        g_sink_u64 += acc;
        double ms_per_sort = ((double)dt_total / (double)ITERS) / 1e6;
        double mpairs_s = ((double)N * (double)ITERS / 1e6) / ((double)dt_total / 1e9);
        printf("[20] LSD Radix (100k pr) : %8.3f ms/sort    (%.1f M pairs/s)\n",
               ms_per_sort, mpairs_s);

        free(seed_k);
        free(seed_p);
        free(keys);
        free(pays);
        free(sk);
        free(sp);
    }

    /* 21. 2D BVH (1,000 items): build / rect query / slab raycast */
    {
        const uint32_t N = 1000;
        MfRect items[1000];
        uint32_t rng = 0xCAFEBABEu;
        for (uint32_t i = 0; i < N; i++) {
            rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5;
            float x = (float)(rng & 0xFFFFu) * (960.0f / 65535.0f);
            rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5;
            float y = (float)(rng & 0xFFFFu) * (960.0f / 65535.0f);
            items[i] = (MfRect){ x, y, 24.0f + (float)(i & 15u), 18.0f + (float)((i >> 4) & 15u) };
        }

        /* Warmup */
        for (int w = 0; w < 16; w++) {
            mf_bvh_build(&g_bench_bvh, items, NULL, N);
        }

        const int BUILD_ITERS = 1000;
        uint64_t t0 = mf_time_now_ns();
        uint64_t nsum = 0;
        for (int it = 0; it < BUILD_ITERS; it++) {
            mf_bvh_build(&g_bench_bvh, items, NULL, N);
            nsum += g_bench_bvh.node_count;
        }
        uint64_t dt_build = mf_time_now_ns() - t0;

        uint32_t hits[64];
        const int QUERY_ITERS = 50000;
        uint64_t t1 = mf_time_now_ns();
        uint64_t qhits = 0;
        for (int it = 0; it < QUERY_ITERS; it++) {
            float qx = (float)((it * 37) % 900);
            float qy = (float)((it * 53) % 900);
            MfRect q = { qx, qy, 80.0f, 80.0f };
            qhits += mf_bvh_query_rect(&g_bench_bvh, q, hits, 64);
        }
        uint64_t dt_query = mf_time_now_ns() - t1;

        const int RAY_ITERS = 50000;
        uint64_t t2 = mf_time_now_ns();
        uint64_t rhits = 0;
        float rt_acc = 0.0f;
        for (int it = 0; it < RAY_ITERS; it++) {
            float angle = (float)(it & 1023) * (6.2831853f / 1024.0f);
            float ox = (float)((it * 19) % 1000);
            float oy = (float)((it * 29) % 1000);
            uint32_t hid = 0;
            float ht = 0.0f;
            if (mf_bvh_raycast(&g_bench_bvh, ox, oy, cosf(angle), sinf(angle), 1500.0f, &hid, &ht)) {
                rhits += 1u + hid;
                rt_acc += ht;
            }
        }
        uint64_t dt_ray = mf_time_now_ns() - t2;

        g_sink_u64 += nsum + qhits + rhits;
        g_sink_f32 += rt_acc;
        double us_build = ((double)dt_build / (double)BUILD_ITERS) / 1000.0;
        double us_query = ((double)dt_query / (double)QUERY_ITERS) / 1000.0;
        double us_ray   = ((double)dt_ray   / (double)RAY_ITERS)   / 1000.0;
        printf("[21] 2D BVH (1,000 itm)  : %6.2f us build   | %5.3f us query | %5.3f us raycast\n",
               us_build, us_query, us_ray);
    }

    /* 22. XPBD 2D Elastic Physics (16-link chain x 8 substeps) */
    {
        mf_xpbd_init(&g_bench_xpbd, 0.0f, 980.0f, 0.995f);
        mf_xpbd_set_bounds(&g_bench_xpbd, (MfRect){ 0.0f, 0.0f, 800.0f, 600.0f }, 0.4f);
        for (uint32_t i = 0; i <= 16; i++) {
            float mass = (i == 0) ? 0.0f : 1.0f;
            (void)mf_xpbd_add_particle(&g_bench_xpbd, 400.0f + (float)i * 20.0f, 100.0f, mass, 6.0f);
        }
        mf_xpbd_pin(&g_bench_xpbd, 0, true, 400.0f, 100.0f);
        for (uint32_t i = 0; i < 16; i++) {
            (void)mf_xpbd_add_distance_constraint(&g_bench_xpbd, i, i + 1u, 20.0f, 1e-4f);
        }
        mf_xpbd_impulse(&g_bench_xpbd, 16, 120.0f, -60.0f);

        /* Warmup */
        for (int w = 0; w < 64; w++) {
            mf_xpbd_step(&g_bench_xpbd, 1.0f / 120.0f, 8u);
        }

        const int ITERS = 20000;
        uint64_t t0 = mf_time_now_ns();
        float acc = 0.0f;
        for (int it = 0; it < ITERS; it++) {
            if ((it & 255) == 0) {
                mf_xpbd_impulse(&g_bench_xpbd, 16, 40.0f, -20.0f);
            }
            mf_xpbd_step(&g_bench_xpbd, 1.0f / 120.0f, 8u);
            acc += g_bench_xpbd.particles[16].x + g_bench_xpbd.particles[16].y;
        }
        uint64_t dt = mf_time_now_ns() - t0;
        g_sink_f32 += acc;
        double us_step = ((double)dt / (double)ITERS) / 1000.0;
        double steps_s = (double)ITERS / ((double)dt / 1e9);
        printf("[22] XPBD (16-link x 8s) : %8.2f us/step    (%.0f steps/s)\n",
               us_step, steps_s);
    }

    /* 23. Expanded 28-Kernel ARM64 NEON ASM Suite Showcase (Part 1: v1 kernels) */
#if defined(__aarch64__) || defined(_M_ARM64)
    {
        const size_t N = 16384; /* 64 KB per f32 array (L1/L2 hot) */
        float *a = (float *)malloc(N * sizeof(float));
        float *b = (float *)malloc(N * sizeof(float));
        float *c = (float *)malloc(N * sizeof(float));
        float *d = (float *)malloc(N * sizeof(float));
        uint8_t *txt = (uint8_t *)malloc(65536);
        uint32_t *nl_out = (uint32_t *)malloc(4096 * sizeof(uint32_t));
        uint8_t *zbuf = (uint8_t *)malloc(65536);
        if (a && b && c && d && txt && nl_out && zbuf) {
            for (size_t i = 0; i < N; i++) {
                a[i] = sinf((float)i * 0.011f);
                b[i] = cosf((float)i * 0.017f);
                c[i] = sinf((float)i * 0.003f);
                d[i] = cosf((float)i * 0.005f);
            }
            for (size_t i = 0; i < 65536; i++) {
                txt[i] = ((i & 63u) == 63u) ? (uint8_t)'\n' : (uint8_t)('a' + (i % 26u));
            }
            memset(zbuf, 0x5A, 65536);
            float mat[16] = {
                1.0f, 0.1f, 0.0f, 0.0f,
                -0.1f, 1.0f, 0.2f, 0.0f,
                0.0f, -0.2f, 1.0f, 0.0f,
                12.0f, -8.0f, 4.0f, 1.0f
            };

            /* 23a. audio_mix_add_f32 (dst += src * gain: 2 read + 1 write = 3 * 64 KB) */
            const int MIX_ITERS = 8000;
            for (int w = 0; w < 32; w++) mf_asm_audio_mix_add_f32(a, b, N, 0.0001f);
            uint64_t t0 = mf_time_now_ns();
            for (int it = 0; it < MIX_ITERS; it++) {
                mf_asm_audio_mix_add_f32(a, b, N, 0.0001f);
            }
            uint64_t dt_mix = mf_time_now_ns() - t0;
            g_sink_f32 += a[0] + a[N - 1];
            double gbs_mix = ((double)N * 3.0 * sizeof(float) * MIX_ITERS) / (double)dt_mix;

            /* 23b. fft_butterfly_f32 (half_len=512: 2048 f32 R + 1024 f32 W + 1024 tw R = 6*512*4 = 12 KB) */
            const size_t HALF = 512;
            const int FFT_ITERS = 100000;
            for (int w = 0; w < 64; w++) mf_asm_fft_butterfly_f32(a, b, c, d, HALF);
            uint64_t t1 = mf_time_now_ns();
            for (int it = 0; it < FFT_ITERS; it++) {
                mf_asm_fft_butterfly_f32(a, b, c, d, HALF);
            }
            uint64_t dt_fft = mf_time_now_ns() - t1;
            g_sink_f32 += a[0] + b[HALF];
            double gbs_fft = ((double)HALF * 10.0 * sizeof(float) * FFT_ITERS) / (double)dt_fft;

            /* 23c. lerp_f32 (out = a + (b - a) * t: 3 * 64 KB) */
            const int LERP_ITERS = 8000;
            for (int w = 0; w < 32; w++) mf_asm_lerp_f32(a, b, c, N, 0.37f);
            uint64_t t2 = mf_time_now_ns();
            for (int it = 0; it < LERP_ITERS; it++) {
                mf_asm_lerp_f32(a, b, c, N, 0.37f);
            }
            uint64_t dt_lerp = mf_time_now_ns() - t2;
            g_sink_f32 += c[0] + c[N - 1];
            double gbs_lerp = ((double)N * 3.0 * sizeof(float) * LERP_ITERS) / (double)dt_lerp;

            /* 23d. find_newlines (64 KB text, 1024 newlines) */
            const int NL_ITERS = 8000;
            size_t nl_acc = 0;
            for (int w = 0; w < 32; w++) nl_acc += mf_asm_find_newlines(txt, 65536, 0, nl_out, 4096);
            uint64_t t3 = mf_time_now_ns();
            for (int it = 0; it < NL_ITERS; it++) {
                nl_acc += mf_asm_find_newlines(txt, 65536, 0, nl_out, 4096);
            }
            uint64_t dt_nl = mf_time_now_ns() - t3;
            g_sink_u64 += nl_acc + nl_out[0];
            double gbs_nl = (65536.0 * NL_ITERS) / (double)dt_nl;

            /* 23e. mem_zero_128 (64 KB buffer) */
            const int ZERO_ITERS = 12000;
            for (int w = 0; w < 32; w++) mf_asm_mem_zero_128(zbuf, 65536);
            uint64_t t4 = mf_time_now_ns();
            for (int it = 0; it < ZERO_ITERS; it++) {
                mf_asm_mem_zero_128(zbuf, 65536);
            }
            uint64_t dt_zero = mf_time_now_ns() - t4;
            g_sink_u64 += zbuf[0] + zbuf[65535];
            double gbs_zero = (65536.0 * ZERO_ITERS) / (double)dt_zero;

            /* 23f. mat4_mul_vec4_batch (4096 vec4 = 64 KB R + 64 KB W = 128 KB) */
            const size_t VEC_N = N / 4;
            const int MAT_ITERS = 8000;
            for (int w = 0; w < 32; w++) mf_asm_mat4_mul_vec4_batch(mat, a, c, VEC_N);
            uint64_t t5 = mf_time_now_ns();
            for (int it = 0; it < MAT_ITERS; it++) {
                mf_asm_mat4_mul_vec4_batch(mat, a, c, VEC_N);
            }
            uint64_t dt_mat = mf_time_now_ns() - t5;
            g_sink_f32 += c[0] + c[N - 1];
            double gbs_mat = ((double)VEC_N * 8.0 * sizeof(float) * MAT_ITERS) / (double)dt_mat;

            printf("[23] ARM64 ASM 28-Kernel : mix_add %5.1f GB/s | fft_bfly %5.1f GB/s | lerp %5.1f GB/s | newlines %4.1f GB/s | zero128 %5.1f GB/s | mat4x4v %5.1f GB/s\n",
                   gbs_mix, gbs_fft, gbs_lerp, gbs_nl, gbs_zero, gbs_mat);

            /* 24. Stage 5 ARM64 NEON v2 Kernels (9 new kernels) */
            for (size_t i = 0; i < N; i++) {
                a[i] = (float)(i & 1023u) * (1.0f / 1023.0f); /* [0, 1] for sRGB */
                b[i] = ((float)(i & 1023u) * (6.0f / 1023.0f)) - 3.0f; /* [-3, 3] for tanh */
                c[i] = (float)i;
                d[i] = sinf((float)i * 0.013f);
            }

            /* 24a. utf8_count_cp (64 KB ASCII + multi-byte mix) */
            const int UTF8_ITERS = 8000;
            size_t cp_acc = 0;
            for (int w = 0; w < 32; w++) cp_acc += mf_asm_utf8_count_cp(txt, 65536);
            uint64_t u0 = mf_time_now_ns();
            for (int it = 0; it < UTF8_ITERS; it++) {
                cp_acc += mf_asm_utf8_count_cp(txt, 65536);
            }
            uint64_t dt_utf8 = mf_time_now_ns() - u0;
            g_sink_u64 += cp_acc;
            double gbs_utf8 = (65536.0 * UTF8_ITERS) / (double)dt_utf8;

            /* 24b. mul_f32 (dst = a * b: 2R + 1W = 3 * 64 KB) */
            const int MUL_ITERS = 8000;
            for (int w = 0; w < 32; w++) mf_asm_mul_f32(c, a, b, N);
            uint64_t u1 = mf_time_now_ns();
            for (int it = 0; it < MUL_ITERS; it++) {
                mf_asm_mul_f32(c, a, b, N);
            }
            uint64_t dt_mul = mf_time_now_ns() - u1;
            g_sink_f32 += c[0] + c[N - 1];
            double gbs_mul = ((double)N * 3.0 * sizeof(float) * MUL_ITERS) / (double)dt_mul;

            /* 24c. stereo_gain_pan_f32 (out_l += in*gl, out_r += in*gr: 5 * 64 KB) */
            const int PAN_ITERS = 8000;
            for (int w = 0; w < 32; w++) mf_asm_stereo_gain_pan_f32(c, d, a, N, 0.0001f, 0.0002f);
            uint64_t u2 = mf_time_now_ns();
            for (int it = 0; it < PAN_ITERS; it++) {
                mf_asm_stereo_gain_pan_f32(c, d, a, N, 0.0001f, 0.0002f);
            }
            uint64_t dt_pan = mf_time_now_ns() - u2;
            g_sink_f32 += c[0] + d[N - 1];
            double gbs_pan = ((double)N * 5.0 * sizeof(float) * PAN_ITERS) / (double)dt_pan;

            /* 24d. tanh_approx_f32 (1R + 1W = 2 * 64 KB) */
            const int TANH_ITERS = 8000;
            for (int w = 0; w < 32; w++) mf_asm_tanh_approx_f32(c, b, N);
            uint64_t u3 = mf_time_now_ns();
            for (int it = 0; it < TANH_ITERS; it++) {
                mf_asm_tanh_approx_f32(c, b, N);
            }
            uint64_t dt_tanh = mf_time_now_ns() - u3;
            g_sink_f32 += c[0] + c[N - 1];
            double gbs_tanh = ((double)N * 2.0 * sizeof(float) * TANH_ITERS) / (double)dt_tanh;

            /* 24e. srgb_to_linear_f32 (1R + 1W = 2 * 64 KB) */
            const int SRGB_ITERS = 8000;
            for (int w = 0; w < 32; w++) mf_asm_srgb_to_linear_f32(c, a, N);
            uint64_t u4 = mf_time_now_ns();
            for (int it = 0; it < SRGB_ITERS; it++) {
                mf_asm_srgb_to_linear_f32(c, a, N);
            }
            uint64_t dt_srgb = mf_time_now_ns() - u4;
            g_sink_f32 += c[0] + c[N - 1];
            double gbs_srgb = ((double)N * 2.0 * sizeof(float) * SRGB_ITERS) / (double)dt_srgb;

            /* 24f. lttb_bucket_f32 (16,384 pts bucket scan) */
            for (size_t i = 0; i < N; i++) c[i] = (float)i;
            const int LTTB_ITERS = 8000;
            size_t lttb_acc = 0;
            for (int w = 0; w < 32; w++) lttb_acc += mf_asm_lttb_bucket_f32(c, d, N, -1.0f, 0.0f, (float)N, 0.5f);
            uint64_t u5 = mf_time_now_ns();
            for (int it = 0; it < LTTB_ITERS; it++) {
                lttb_acc += mf_asm_lttb_bucket_f32(c, d, N, -1.0f, 0.0f, (float)N, 0.5f);
            }
            uint64_t dt_lttb = mf_time_now_ns() - u5;
            g_sink_u64 += lttb_acc;
            double mpts_lttb = ((double)N * LTTB_ITERS / 1e6) / ((double)dt_lttb / 1e9);

            /* 24g. bvh_aabb_test4_f32 & bvh_ray_slab4_f32 (4-wide NEON) */
            const float mnx[4] = { 0.0f, 10.0f, 20.0f, -5.0f };
            const float mny[4] = { 0.0f, 10.0f, 20.0f, -5.0f };
            const float mxx[4] = { 5.0f, 15.0f, 25.0f, 1.0f };
            const float mxy[4] = { 5.0f, 15.0f, 25.0f, 1.0f };
            float tnear4[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
            const int BVH4_ITERS = 2000000;
            uint32_t aabb_acc = 0, ray_acc = 0;
            for (int w = 0; w < 1024; w++) {
                aabb_acc += mf_asm_bvh_aabb_test4_f32(mnx, mny, mxx, mxy, -1.0f, -1.0f, 12.0f, 12.0f);
                ray_acc  += mf_asm_bvh_ray_slab4_f32(mnx, mny, mxx, mxy, -2.0f, 2.0f, 1.0f, 100.0f, 50.0f, tnear4);
            }
            uint64_t u6 = mf_time_now_ns();
            for (int it = 0; it < BVH4_ITERS; it++) {
                float off = (float)(it & 7) * 0.1f;
                aabb_acc += mf_asm_bvh_aabb_test4_f32(mnx, mny, mxx, mxy, -1.0f + off, -1.0f, 12.0f, 12.0f);
            }
            uint64_t dt_aabb4 = mf_time_now_ns() - u6;
            uint64_t u7 = mf_time_now_ns();
            for (int it = 0; it < BVH4_ITERS; it++) {
                float off = (float)(it & 7) * 0.1f;
                ray_acc += mf_asm_bvh_ray_slab4_f32(mnx, mny, mxx, mxy, -2.0f + off, 2.0f, 1.0f, 100.0f, 50.0f, tnear4);
            }
            uint64_t dt_ray4 = mf_time_now_ns() - u7;
            g_sink_u64 += aabb_acc + ray_acc;
            g_sink_f32 += tnear4[0];
            double ns_aabb4 = (double)dt_aabb4 / (double)BVH4_ITERS;
            double ns_ray4  = (double)dt_ray4  / (double)BVH4_ITERS;

            /* 24h. cull_rects_aos (16,384 AoS rects) */
            MfRect *aos_rects = (MfRect *)malloc(N * sizeof(MfRect));
            uint8_t *aos_vis = (uint8_t *)malloc(N);
            double mrects_aos = 0.0;
            if (aos_rects && aos_vis) {
                for (size_t i = 0; i < N; i++) {
                    aos_rects[i] = (MfRect){ (float)((i * 37) % 2000) - 200.0f, (float)((i * 53) % 1400) - 200.0f, 64.0f, 32.0f };
                }
                const int AOS_ITERS = 2000;
                size_t vis_acc = 0;
                for (int w = 0; w < 16; w++) {
                    vis_acc += mf_asm_cull_rects_aos((const float *)aos_rects, N, 0.0f, 0.0f, 1440.0f, 900.0f, aos_vis);
                }
                uint64_t u8 = mf_time_now_ns();
                for (int it = 0; it < AOS_ITERS; it++) {
                    vis_acc += mf_asm_cull_rects_aos((const float *)aos_rects, N, 0.0f, 0.0f, 1440.0f, 900.0f, aos_vis);
                }
                uint64_t dt_aos = mf_time_now_ns() - u8;
                g_sink_u64 += vis_acc + aos_vis[0];
                mrects_aos = ((double)N * AOS_ITERS / 1e6) / ((double)dt_aos / 1e9);
            }
            free(aos_rects);
            free(aos_vis);

            printf("[24] ARM64 ASM v2 (9 new): utf8_cp %5.1f GB/s | mul %5.1f GB/s | pan %5.1f GB/s | tanh %4.1f GB/s | srgb %4.1f GB/s | lttb %.0f M/s | aos %.0f M/s | aabb4 %.2fns | ray4 %.2fns\n",
                   gbs_utf8, gbs_mul, gbs_pan, gbs_tanh, gbs_srgb, mpts_lttb, mrects_aos, ns_aabb4, ns_ray4);
        }
        free(a);
        free(b);
        free(c);
        free(d);
        free(txt);
        free(nl_out);
        free(zbuf);
    }
#endif

    return (g_sink_u64 == 0 && g_sink_f32 == 123456.0f) ? 1 : 0;
}
