#ifndef MF_MEMORY_H
#define MF_MEMORY_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * Double-Buffered Ping-Pong Frame Arena (Zero Per-Frame Heap Allocations)
 * Implemented in Zig 0.17 with 64-byte Apple Silicon cache-line alignment.
 * ========================================================================= */
typedef struct {
    uint8_t *buf[2];
    size_t capacity_per_frame;
    size_t offset[2];
    uint32_t active_idx;
    size_t peak_bytes;
    uint64_t total_swaps;
} MfFrameArena;

bool   mf_frame_arena_init(MfFrameArena *fa, size_t bytes_per_frame);
void   mf_frame_arena_destroy(MfFrameArena *fa);
/* Swaps active ping-pong buffer and resets the newly active frame buffer in O(1). */
void   mf_frame_arena_swap(MfFrameArena *fa);
void  *mf_frame_arena_alloc(MfFrameArena *fa, size_t size, size_t align);
size_t mf_frame_arena_mark(const MfFrameArena *fa);
void   mf_frame_arena_rewind(MfFrameArena *fa, size_t mark);
size_t mf_frame_arena_used(const MfFrameArena *fa);
size_t mf_frame_arena_peak(const MfFrameArena *fa);

/* Comptime-baked O(1) easing LUT & 4-wide SIMD NEON spring batch stepper */
float mf_ease_fast(int ease_kind, float t);
void  mf_spring_batch_step(float *x, float *v, const float *targets, size_t count, float omega, float dt);

#ifdef __cplusplus
}
#endif

#endif /* MF_MEMORY_H */
