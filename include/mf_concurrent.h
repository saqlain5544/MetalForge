#ifndef MF_CONCURRENT_H
#define MF_CONCURRENT_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * 1. Wait-Free Cache-Line-Padded SPSC Event Ring (64-byte aligned atomics)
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
typedef struct MfJobPool MfJobPool;

MfJobPool *mf_jobpool_create(uint32_t num_workers);
void       mf_jobpool_destroy(MfJobPool *pool);
bool       mf_jobpool_submit(MfJobPool *pool, MfJobFn fn, void *ctx);
void       mf_jobpool_wait_idle(MfJobPool *pool);
uint32_t   mf_jobpool_worker_count(const MfJobPool *pool);

#ifdef __cplusplus
}
#endif

#endif /* MF_CONCURRENT_H */
