#include "mf_memory.h"
#include "mf_concurrent.h"
#include <math.h>
#include <stdatomic.h>
#include <stdio.h>

static int g_pass = 0;
#define CHECK(cond, msg) do { if (!(cond)) { fprintf(stderr, "FAIL: %s (%s:%d)\n", msg, __FILE__, __LINE__); return 1; } g_pass++; } while (0)

static atomic_int g_jobs_done = 0;
static void job_inc(void *ctx) {
    (void)ctx;
    atomic_fetch_add(&g_jobs_done, 1);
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
    mf_jobpool_destroy(pool);

    printf("test_memory_concurrent: %d checks PASSED\n", g_pass);
    return 0;
}
