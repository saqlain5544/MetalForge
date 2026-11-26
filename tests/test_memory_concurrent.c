#include "mf_memory.h"
#include "mf_concurrent.h"
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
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

    printf("test_memory_concurrent: %d checks PASSED\n", g_pass);
    return 0;
}
