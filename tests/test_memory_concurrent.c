#include "mf_memory.h"
#include "mf_concurrent.h"
#include "mf_telemetry.h"
#include "mf_version.h"
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int g_pass = 0;
#define CHECK(cond, msg) do { if (!(cond)) { fprintf(stderr, "FAIL: %s (%s:%d)\n", msg, __FILE__, __LINE__); return 1; } g_pass++; } while (0)

static atomic_int g_jobs_done = 0;
static void job_inc(void *ctx) {
    (void)ctx;
    atomic_fetch_add(&g_jobs_done, 1);
}

typedef struct {
    MfMpscQueue *q;
    uint64_t base;
    uint64_t count;
} MpscProducerArg;

static void *mpsc_producer_thread(void *arg) {
    MpscProducerArg *a = (MpscProducerArg *)arg;
    for (uint64_t i = 1; i <= a->count; ) {
        MfMpscMsg msg = { .kind = 7, .flags = 0, .tag = a->base + i, .payload = NULL };
        if (mf_mpsc_push(a->q, msg)) {
            i++;
        } else {
            sched_yield();
        }
    }
    return NULL;
}

static void parallel_fill(size_t start, size_t end, void *ctx) {
    uint32_t *arr = (uint32_t *)ctx;
    for (size_t i = start; i < end; i++) {
        arr[i] = (uint32_t)(i * 5 + 3);
    }
}

typedef struct {
    MfWorkStealingDeque *dq;
    atomic_int *done_pushing;
    atomic_uint_fast64_t *stolen_sum;
    atomic_uint_fast64_t *stolen_cnt;
} WsStealerArg;

static void *ws_stealer_thread(void *arg) {
    WsStealerArg *a = (WsStealerArg *)arg;
    uint64_t lsum = 0, lcnt = 0;
    for (;;) {
        uint64_t val = 0;
        if (mf_wsdeque_steal(a->dq, &val)) {
            lsum += val;
            lcnt++;
        } else if (atomic_load_explicit(a->done_pushing, memory_order_acquire) != 0 &&
                   mf_wsdeque_len(a->dq) == 0) {
            if (mf_wsdeque_steal(a->dq, &val)) {
                lsum += val;
                lcnt++;
            } else {
                break;
            }
        } else {
            sched_yield();
        }
    }
    atomic_fetch_add_explicit(a->stolen_sum, lsum, memory_order_acq_rel);
    atomic_fetch_add_explicit(a->stolen_cnt, lcnt, memory_order_acq_rel);
    return NULL;
}

int main(void) {
    /* 1. Double-buffered FrameArena C-ABI */
    MfFrameArena fa;
    CHECK(mf_frame_arena_init(&fa, 4096), "frame arena init");
    void *p1 = mf_frame_arena_alloc(&fa, 128, 64);
    CHECK(p1 != NULL && ((uintptr_t)p1 % 64) == 0, "64-byte cache-line alignment");
    size_t mk = mf_frame_arena_mark(&fa);
    void *p2 = mf_frame_arena_alloc(&fa, 512, 16);
    CHECK(p2 != NULL && mf_frame_arena_used(&fa) >= mk + 512, "nested scratch alloc");
    mf_frame_arena_rewind(&fa, mk);
    CHECK(mf_frame_arena_used(&fa) == mk, "rewind restores exact mark");
    mf_frame_arena_swap(&fa);
    CHECK(mf_frame_arena_used(&fa) == 0 && mf_frame_arena_peak(&fa) >= 640, "ping-pong swap resets active & tracks peak");
    mf_frame_arena_destroy(&fa);

    /* 2. Comptime easing LUT & 4-wide NEON SIMD batch springs */
    CHECK(fabsf(mf_ease_fast(7, 0.0f) - 0.0f) < 1e-4f, "ease_fast(0) == 0");
    CHECK(fabsf(mf_ease_fast(7, 1.0f) - 1.0f) < 1e-4f, "ease_fast(1) == 1");
    float x[16] = {0}, v[16] = {0}, t[16];
    for (int i = 0; i < 16; i++) t[i] = 1.0f;
    for (int step = 0; step < 120; step++) mf_spring_batch_step(x, v, t, 16, 36.0f, 1.0f / 120.0f);
    CHECK(fabsf(x[15] - 1.0f) < 1e-3f, "SIMD batch spring converges");

    /* 3. Wait-free SPSC EventRing C-ABI */
    MfEventRing *ring = mf_event_ring_create();
    CHECK(ring != NULL, "event ring created");
    for (uint32_t i = 0; i < 100; i++) {
        MfEvent ev = { .kind = 1, .arg_u32 = i, .arg_f32 = (float)i * 0.5f, .timestamp_sec = (double)i };
        CHECK(mf_event_ring_push(ring, ev), "event push");
    }
    CHECK(mf_event_ring_len(ring) == 100, "event ring length exact");
    for (uint32_t i = 0; i < 100; i++) {
        MfEvent out;
        CHECK(mf_event_ring_pop(ring, &out) && out.arg_u32 == i, "event pop FIFO exact");
    }
    mf_event_ring_destroy(ring);

    /* 4. Persistent Worker JobPool C-ABI */
    MfJobPool *pool = mf_jobpool_create(4);
    CHECK(pool != NULL && mf_jobpool_worker_count(pool) == 4, "jobpool spawns 4 workers");
    atomic_store(&g_jobs_done, 0);
    for (int i = 0; i < 128; i++) CHECK(mf_jobpool_submit(pool, job_inc, NULL), "submit job");
    mf_jobpool_wait_idle(pool);
    CHECK(atomic_load(&g_jobs_done) == 128, "all 128 parallel jobs completed");

    /* 5. Zero-allocation stack-synchronized parallel_for on JobPool */
    uint32_t pbuf[2049];
    memset(pbuf, 0, sizeof(pbuf));
    mf_job_pool_parallel_for(pool, 2049, 64, parallel_fill, pbuf);
    for (size_t i = 0; i < 2049; i++) {
        CHECK(pbuf[i] == (uint32_t)(i * 5 + 3), "parallel_for exact element");
    }
    uint32_t tiny[4] = {0};
    mf_job_pool_parallel_for(pool, 4, 32, parallel_fill, tiny);
    CHECK(tiny[0] == 3 && tiny[3] == 18, "parallel_for small inline fast path");
    mf_job_pool_parallel_for(NULL, 4, 2, parallel_fill, tiny);
    CHECK(tiny[2] == 13, "parallel_for NULL pool fallback");
    mf_jobpool_destroy(pool);

    /* 6. Cache-line-aligned Generational SlabPool C-ABI */
    MfSlabPool *slab = mf_slab_pool_create(32, 4);
    CHECK(slab != NULL, "slab pool created");
    void *sp0 = NULL, *sp1 = NULL;
    MfSlabHandle h0 = mf_slab_pool_alloc(slab, &sp0);
    MfSlabHandle h1 = mf_slab_pool_alloc(slab, &sp1);
    MfSlabHandle h2 = mf_slab_pool_alloc(slab, NULL);
    MfSlabHandle h3 = mf_slab_pool_alloc(slab, NULL);
    MfSlabHandle h_full = mf_slab_pool_alloc(slab, NULL);
    CHECK(mf_slab_handle_is_valid(h0) && sp0 != NULL && ((uintptr_t)sp0 % 16) == 0, "slab alloc aligned");
    CHECK(!mf_slab_handle_is_valid(h_full), "full slab returns invalid handle");
    *(uint64_t *)sp0 = 0x1122334455667788ULL;
    CHECK(mf_slab_pool_get(slab, h0) == sp0 && *(uint64_t *)mf_slab_pool_get(slab, h0) == 0x1122334455667788ULL,
          "slab get returns live pointer");
    CHECK(mf_slab_pool_verify(slab), "slab guard canaries intact");
    CHECK(mf_slab_pool_free(slab, h0), "slab free h0");
    CHECK(!mf_slab_pool_free(slab, h0), "slab rejects double-free");
    CHECK(mf_slab_pool_get(slab, h0) == NULL, "slab rejects UAF get");
    void *sp0_new = NULL;
    MfSlabHandle h0_new = mf_slab_pool_alloc(slab, &sp0_new);
    CHECK(h0_new.index == h0.index && h0_new.gen != h0.gen, "slab reuses slot with bumped gen");
    CHECK(mf_slab_pool_get(slab, h0) == NULL && mf_slab_pool_get(slab, h0_new) == sp0_new,
          "stale handle stays invalid after reuse");
    MfSlabStats ss = mf_slab_pool_stats(slab);
    CHECK(ss.capacity == 4 && ss.live_count == 4 && ss.peak_count == 4 && ss.rejected_frees == 1,
          "slab telemetry counters exact");
    CHECK(mf_slab_pool_free(slab, h1) && mf_slab_pool_free(slab, h2) &&
          mf_slab_pool_free(slab, h3) && mf_slab_pool_free(slab, h0_new), "slab frees all remaining");
    mf_slab_pool_destroy(slab);

    /* 7. Bounded FNV-1a StringInterner C-ABI */
    MfStringInterner *si = mf_intern_create(128, 4);
    CHECK(si != NULL, "string interner created");
    uint32_t id1 = mf_intern_str(si, "alpha", 5);
    uint32_t id2 = mf_intern_str(si, "beta", 4);
    uint32_t id1_dup = mf_intern_str(si, "alpha", 5);
    uint32_t id_empty = mf_intern_str(si, "", 0);
    CHECK(id1 != MF_INTERN_INVALID && id1 == id1_dup && id1 != id2, "intern dedup stable IDs");
    CHECK(mf_intern_count(si) == 3, "intern count == 3");
    size_t slen = 0;
    const char *got = mf_intern_get(si, id1, &slen);
    CHECK(got != NULL && slen == 5 && strcmp(got, "alpha") == 0, "intern get exact string");
    const char *got_empty = mf_intern_get(si, id_empty, &slen);
    CHECK(got_empty != NULL && slen == 0 && got_empty[0] == '\0', "intern empty string exact");
    CHECK(mf_intern_str(si, "gamma", 5) != MF_INTERN_INVALID, "4th string succeeds");
    CHECK(mf_intern_str(si, "delta", 5) == MF_INTERN_INVALID, "5th string blocked by max_strings");
    mf_intern_reset(si);
    CHECK(mf_intern_count(si) == 0 && mf_intern_get(si, 0, NULL) == NULL, "intern reset clears table");
    mf_intern_destroy(si);

    /* 8. Bounded Lock-Free Vyukov MPSC Queue C-ABI (4 concurrent producers) */
    MfMpscQueue *mq = mf_mpsc_create();
    CHECK(mq != NULL && mf_mpsc_capacity(mq) == 1024, "mpsc created with capacity 1024");
    const uint64_t per_prod = 10000;
    pthread_t prods[4];
    MpscProducerArg pargs[4];
    for (int t = 0; t < 4; t++) {
        pargs[t] = (MpscProducerArg){ .q = mq, .base = (uint64_t)t * per_prod, .count = per_prod };
        CHECK(pthread_create(&prods[t], NULL, mpsc_producer_thread, &pargs[t]) == 0, "spawn mpsc producer");
    }
    uint64_t total_msgs = per_prod * 4;
    uint64_t got_msgs = 0;
    uint64_t tag_sum = 0;
    while (got_msgs < total_msgs) {
        MfMpscMsg out;
        if (mf_mpsc_pop(mq, &out)) {
            tag_sum += out.tag;
            got_msgs++;
        } else {
            sched_yield();
        }
    }
    for (int t = 0; t < 4; t++) pthread_join(prods[t], NULL);
    uint64_t expected_sum = total_msgs * (total_msgs + 1) / 2;
    CHECK(tag_sum == expected_sum && mf_mpsc_len(mq) == 0, "mpsc 4-producer 40k messages lossless");
    mf_mpsc_destroy(mq);

    /* 9. Segregated 6-Class Fixed-Arena MfSmallBlockPool C-ABI */
    MfSmallBlockPool *sb = mf_sballoc_create(8);
    CHECK(sb != NULL, "sballoc created");
    size_t sb_sizes[6] = { 16, 60, 120, 250, 500, 1000 };
    void *sb_ptrs[6] = {0};
    size_t expect_bytes = 0;
    for (int c = 0; c < 6; c++) {
        sb_ptrs[c] = mf_sballoc_alloc(sb, sb_sizes[c]);
        CHECK(sb_ptrs[c] != NULL && ((uintptr_t)sb_ptrs[c] % 16) == 0, "sballoc 16B aligned");
        memset(sb_ptrs[c], 0x5A, sb_sizes[c]);
        expect_bytes += sb_sizes[c];
    }
    CHECK(mf_sballoc_alloc(sb, 0) == NULL && mf_sballoc_alloc(sb, 1025) == NULL,
          "sballoc rejects size 0 and > 1024");
    MfSmallBlockStats sbs = mf_sballoc_stats(sb);
    CHECK(sbs.live_blocks == 6 && sbs.live_bytes == expect_bytes &&
          sbs.live_class_bytes == (32 + 64 + 128 + 256 + 512 + 1024),
          "sballoc live block & byte telemetry exact");
    CHECK(mf_sballoc_verify(sb), "sballoc guard canaries intact");
    for (int c = 0; c < 6; c++) {
        CHECK(mf_sballoc_free(sb, sb_ptrs[c]), "sballoc free succeeds");
    }
    CHECK(!mf_sballoc_free(sb, sb_ptrs[0]), "sballoc rejects double-free");
    CHECK(!mf_sballoc_free(sb, NULL), "sballoc rejects NULL free");
    sbs = mf_sballoc_stats(sb);
    CHECK(sbs.live_blocks == 0 && sbs.live_bytes == 0 && sbs.live_class_bytes == 0 &&
          sbs.rejected_frees == 2 && sbs.canary_failures == 0,
          "sballoc zero leaks after full free");
    mf_sballoc_destroy(sb);

    /* 10. Chase-Lev Work-Stealing Deque C-ABI (1 owner + 3 concurrent stealers) */
    MfWorkStealingDeque *dq = mf_wsdeque_create();
    CHECK(dq != NULL && mf_wsdeque_capacity(dq) == 1024, "wsdeque created with cap 1024");
    atomic_int ws_done = 0;
    atomic_uint_fast64_t ws_stolen_sum = 0;
    atomic_uint_fast64_t ws_stolen_cnt = 0;
    pthread_t stealers[3];
    WsStealerArg sarg = { .dq = dq, .done_pushing = &ws_done, .stolen_sum = &ws_stolen_sum, .stolen_cnt = &ws_stolen_cnt };
    for (int t = 0; t < 3; t++) {
        CHECK(pthread_create(&stealers[t], NULL, ws_stealer_thread, &sarg) == 0, "spawn ws stealer");
    }
    const uint64_t ws_total = 30000;
    uint64_t own_sum = 0, own_cnt = 0;
    for (uint64_t i = 1; i <= ws_total; ) {
        if (mf_wsdeque_push(dq, i)) {
            i++;
            if ((i % 4) == 0) {
                uint64_t v = 0;
                if (mf_wsdeque_pop(dq, &v)) { own_sum += v; own_cnt++; }
            }
        } else {
            uint64_t v = 0;
            if (mf_wsdeque_pop(dq, &v)) { own_sum += v; own_cnt++; }
        }
    }
    {
        uint64_t v = 0;
        while (mf_wsdeque_pop(dq, &v)) { own_sum += v; own_cnt++; }
    }
    atomic_store_explicit(&ws_done, 1, memory_order_release);
    for (int t = 0; t < 3; t++) pthread_join(stealers[t], NULL);
    {
        uint64_t v = 0;
        while (mf_wsdeque_pop(dq, &v)) { own_sum += v; own_cnt++; }
    }
    uint64_t ws_got_cnt = own_cnt + atomic_load(&ws_stolen_cnt);
    uint64_t ws_got_sum = own_sum + atomic_load(&ws_stolen_sum);
    CHECK(ws_got_cnt == ws_total && ws_got_sum == ws_total * (ws_total + 1) / 2 && mf_wsdeque_len(dq) == 0,
          "wsdeque 30k owner+3-stealer lossless exact sum");
    mf_wsdeque_destroy(dq);

    /* 11. Zero-Alloc 4-Pass LSD Radix Sort (100,000 Z-ordered key/payload pairs) */
    {
        const size_t N = 100000;
        uint32_t *keys = (uint32_t *)malloc(N * sizeof(uint32_t));
        uint32_t *vals = (uint32_t *)malloc(N * sizeof(uint32_t));
        uint32_t *skeys = (uint32_t *)malloc(N * sizeof(uint32_t));
        uint32_t *svals = (uint32_t *)malloc(N * sizeof(uint32_t));
        CHECK(keys && vals && skeys && svals, "radix scratch buffers allocated");

        uint64_t rng = 0x123456789ABCDEF0ULL;
        for (size_t i = 0; i < N; i++) {
            rng = rng * 6364136223846793005ULL + 1442695040888963407ULL;
            keys[i] = (uint32_t)(rng >> 32);
            vals[i] = keys[i] ^ 0x5A5A5A5Au;
        }
        uint64_t t0 = mf_time_now_ns();
        mf_radix_sort_u32_pairs(keys, vals, N, skeys, svals);
        uint64_t t1 = mf_time_now_ns();
        double radix_ms = (double)(t1 - t0) / 1e6;
        for (size_t i = 0; i < N; i++) {
            CHECK(vals[i] == (keys[i] ^ 0x5A5A5A5Au), "radix sort preserved payload association");
            if (i > 0) CHECK(keys[i - 1] <= keys[i], "radix sort monotonic non-decreasing");
        }
        /* Stability check with 16-bit Z keys (triggers skip-constant-byte on upper 2 bytes) */
        uint32_t sk4[6] = { 42, 7, 42, 7, 1, 42 };
        uint32_t sp4[6] = { 100, 200, 300, 400, 500, 600 };
        mf_radix_sort_u32_pairs(sk4, sp4, 6, skeys, svals);
        CHECK(sk4[0] == 1 && sp4[0] == 500 &&
              sk4[1] == 7 && sp4[1] == 200 &&
              sk4[2] == 7 && sp4[2] == 400 &&
              sk4[3] == 42 && sp4[3] == 100 &&
              sk4[4] == 42 && sp4[4] == 300 &&
              sk4[5] == 42 && sp4[5] == 600,
              "radix sort 100% stable + skip-constant-byte exact");
        printf("  [perf] mf_radix_sort_u32_pairs (100k pairs): %.3f ms\n", radix_ms);
        free(keys); free(vals); free(skeys); free(svals);
    }

    /* 12. Zero-Alloc NEON Exclusive Scan (f32 & u32, out-of-place + in-place) */
    {
        uint32_t iu[11] = { 3, 1, 4, 1, 5, 9, 2, 6, 5, 3, 5 };
        uint32_t ou[11] = {0};
        uint32_t exp_u[11] = { 0, 3, 4, 8, 9, 14, 23, 25, 31, 36, 39 };
        CHECK(mf_scan_exclusive_u32(iu, ou, 11) == 44, "scan_exclusive_u32 total == 44");
        CHECK(memcmp(ou, exp_u, sizeof(exp_u)) == 0, "scan_exclusive_u32 exact");
        CHECK(mf_scan_exclusive_u32(iu, iu, 11) == 44 && memcmp(iu, exp_u, sizeof(exp_u)) == 0,
              "scan_exclusive_u32 in-place exact");

        float inf[13], outf[13];
        float acc = 0.0f;
        for (int i = 0; i < 13; i++) inf[i] = (float)(i + 1) * 0.25f;
        float tot_f = mf_scan_exclusive_f32(inf, outf, 13);
        for (int i = 0; i < 13; i++) {
            CHECK(fabsf(outf[i] - acc) < 1e-4f, "scan_exclusive_f32 exact");
            acc += inf[i];
        }
        CHECK(fabsf(tot_f - acc) < 1e-4f, "scan_exclusive_f32 total exact");
        CHECK(fabsf(mf_scan_exclusive_f32(inf, inf, 13) - acc) < 1e-4f &&
              fabsf(inf[12] - outf[12]) < 1e-4f,
              "scan_exclusive_f32 in-place exact");
    }

    /* 13. Version, ABI contract, struct parity, inline helpers & regression guards */
    _Static_assert(sizeof(MfFrameArena) == 64, "MfFrameArena ABI size");
    _Static_assert(sizeof(MfSlabHandle) == 8, "MfSlabHandle ABI size");
    _Static_assert(sizeof(MfSlabStats) == 48, "MfSlabStats ABI size");
    _Static_assert(sizeof(MfSmallBlockStats) == 96, "MfSmallBlockStats ABI size");
    _Static_assert(sizeof(MfEvent) == 24, "MfEvent ABI size");
    _Static_assert(sizeof(MfMpscMsg) == 24, "MfMpscMsg ABI size");

    CHECK(strcmp(mf_version_string(), MF_VERSION_STRING) == 0 && mf_abi_is_compatible(),
          "version & ABI contract match 6.0.0 / 60000");

    /* mf_frame_arena_remaining & mf_intern_cstr inline helpers */
    MfFrameArena fa2;
    CHECK(mf_frame_arena_init(&fa2, 512), "fa2 init");
    CHECK(mf_frame_arena_remaining(&fa2) == 512, "frame arena remaining full at start");
    CHECK(mf_frame_arena_alloc(&fa2, 128, 64) != NULL, "fa2 alloc 128");
    CHECK(mf_frame_arena_remaining(&fa2) == 384 && mf_frame_arena_remaining(NULL) == 0, "frame arena remaining exact");
    mf_frame_arena_destroy(&fa2);

    MfStringInterner *si2 = mf_intern_create(128, 8);
    CHECK(si2 != NULL, "si2 created");
    uint32_t cid1 = mf_intern_cstr(si2, "hello_world");
    uint32_t cid2 = mf_intern_cstr(si2, "hello_world");
    CHECK(cid1 != MF_INTERN_INVALID && cid1 == cid2 && mf_intern_cstr(si2, NULL) == MF_INTERN_INVALID,
          "mf_intern_cstr dedup and NULL safety");
    mf_intern_destroy(si2);

    /* SmallBlockPool overflow guard & radix sort alias guard */
    CHECK(mf_sballoc_create(UINT32_MAX) == NULL, "sballoc rejects UINT32_MAX blocks_per_class overflow");
    uint32_t alias_k[4] = { 9, 2, 7, 1 };
    uint32_t alias_p[4] = { 1, 2, 3, 4 };
    mf_radix_sort_u32_pairs(alias_k, alias_p, 4, alias_k, alias_p);
    CHECK(alias_k[0] == 9 && alias_k[3] == 1, "radix sort guards aliased keys/scratch cleanly");

    printf("test_memory_concurrent: %d checks PASSED\n", g_pass);
    return 0;
}
