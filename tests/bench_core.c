#include "mf_simd.h"
#include "mf_telemetry.h"
#include "mf_memory.h"
#include "mf_concurrent.h"
#include "mf_utf8.h"
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static volatile uint64_t g_sink_u64 = 0;
static volatile float    g_sink_f32 = 0.0f;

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
    printf("=== MetalForge Stage 1A Core Microbenchmarks (ReleaseFast, ARM64 NEON) ===\n");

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

    return (g_sink_u64 == 0 && g_sink_f32 == 123456.0f) ? 1 : 0;
}
