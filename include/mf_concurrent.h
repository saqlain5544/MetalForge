#ifndef MF_CONCURRENT_H
#define MF_CONCURRENT_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * 1. Wait-Free Cache-Line-Padded SPSC Event Ring (128-byte Apple Silicon aligned atomics)
 *    Safe between 120Hz Metal Render Thread, CoreAudio Thread, and I/O Thread.
 * ========================================================================= */
typedef struct {
    uint32_t kind;
    uint32_t arg_u32;
    float    arg_f32;
    double   timestamp_sec;
} MfEvent;

typedef struct MfEventRing MfEventRing;

MfEventRing *mf_event_ring_create(void);
void         mf_event_ring_destroy(MfEventRing *ring);
bool         mf_event_ring_push(MfEventRing *ring, MfEvent ev);
bool         mf_event_ring_pop(MfEventRing *ring, MfEvent *out);
size_t       mf_event_ring_len(const MfEventRing *ring);

/* =========================================================================
 * 2. Fixed-Thread Persistent Worker JobPool (Zero Per-Task Thread Spawning)
 *    Offloads analytics, persistence, and asset baking off the 120Hz UI thread.
 * ========================================================================= */
typedef void (*MfJobFn)(void *ctx);
typedef void (*MfParallelRangeFn)(size_t start, size_t end, void *ctx);
typedef struct MfJobPool MfJobPool;

MfJobPool *mf_jobpool_create(uint32_t num_workers);
void       mf_jobpool_destroy(MfJobPool *pool);
bool       mf_jobpool_submit(MfJobPool *pool, MfJobFn fn, void *ctx);
void       mf_jobpool_wait_idle(MfJobPool *pool);
uint32_t   mf_jobpool_worker_count(const MfJobPool *pool);
/* Zero-allocation stack-synchronized parallel range dispatch with inline main-thread participation. */
void       mf_job_pool_parallel_for(MfJobPool *pool, size_t count, size_t chunk_size,
                                    MfParallelRangeFn fn, void *ctx);

/* =========================================================================
 * 3. Bounded Lock-Free Vyukov MPSC Queue (Cache-Line Padded Multi-Producer)
 * ========================================================================= */
typedef struct {
    uint32_t kind;
    uint32_t flags;
    uint64_t tag;
    void    *payload;
} MfMpscMsg;

typedef struct MfMpscQueue MfMpscQueue;

MfMpscQueue *mf_mpsc_create(void);
void         mf_mpsc_destroy(MfMpscQueue *q);
bool         mf_mpsc_push(MfMpscQueue *q, MfMpscMsg msg);
bool         mf_mpsc_pop(MfMpscQueue *q, MfMpscMsg *out);
size_t       mf_mpsc_len(const MfMpscQueue *q);
size_t       mf_mpsc_capacity(const MfMpscQueue *q);

/* =========================================================================
 * 4. Chase-Lev Bounded Lock-Free Work-Stealing Deque (128-byte aligned)
 *    Owner pushes/pops LIFO at bottom; stealers steal FIFO from top.
 * ========================================================================= */
typedef struct MfWorkStealingDeque MfWorkStealingDeque;

MfWorkStealingDeque *mf_wsdeque_create(void);
void                 mf_wsdeque_destroy(MfWorkStealingDeque *dq);
bool                 mf_wsdeque_push(MfWorkStealingDeque *dq, uint64_t item);
bool                 mf_wsdeque_pop(MfWorkStealingDeque *dq, uint64_t *out_item);
bool                 mf_wsdeque_steal(MfWorkStealingDeque *dq, uint64_t *out_item);
size_t               mf_wsdeque_len(const MfWorkStealingDeque *dq);
size_t               mf_wsdeque_capacity(const MfWorkStealingDeque *dq);

/* =========================================================================
 * 5. Zero-Alloc 4-Pass 8-Bit LSD Radix Sort (Skip-Constant-Byte Optimized)
 *    O(N) stable sort for Z-ordered GPU draw items / particles; zero heap allocs.
 *    `payloads` / `scratch_payloads` may be NULL for keys-only sorting.
 * ========================================================================= */
void mf_radix_sort_u32_pairs(uint32_t *keys, uint32_t *payloads, size_t count,
                             uint32_t *scratch_keys, uint32_t *scratch_payloads);

/* =========================================================================
 * 6. Zero-Alloc NEON Exclusive Prefix Sum / Scan (In-Place Safe)
 *    Writes exclusive prefix sums to `output` and returns total sum.
 * ========================================================================= */
float    mf_scan_exclusive_f32(const float *input, float *output, size_t count);
uint32_t mf_scan_exclusive_u32(const uint32_t *input, uint32_t *output, size_t count);

#ifdef __cplusplus
}
#endif

#endif /* MF_CONCURRENT_H */
