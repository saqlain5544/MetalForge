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

/* =========================================================================
 * 2. O(1) Cache-Line-Aligned Generational SlabPool with Guard Canaries
 *    Poison-on-free (0xDE in Debug/ReleaseSafe) catches UAF/corruption deterministically.
 * ========================================================================= */
#define MF_SLAB_INVALID_INDEX 0xFFFFFFFFu

typedef struct {
    uint32_t index;
    uint32_t gen;
} MfSlabHandle;

typedef struct {
    uint32_t capacity;
    uint32_t live_count;
    uint32_t peak_count;
    uint32_t block_size;
    uint64_t total_allocs;
    uint64_t total_frees;
    uint64_t rejected_frees;
    uint64_t canary_failures;
} MfSlabStats;

typedef struct MfSlabPool MfSlabPool;

static inline bool mf_slab_handle_is_valid(MfSlabHandle h) {
    return h.index != MF_SLAB_INVALID_INDEX && h.gen != 0;
}

MfSlabPool  *mf_slab_pool_create(size_t block_size, uint32_t capacity);
void         mf_slab_pool_destroy(MfSlabPool *pool);
MfSlabHandle mf_slab_pool_alloc(MfSlabPool *pool, void **out_ptr);
void        *mf_slab_pool_get(MfSlabPool *pool, MfSlabHandle handle);
bool         mf_slab_pool_free(MfSlabPool *pool, MfSlabHandle handle);
bool         mf_slab_pool_verify(const MfSlabPool *pool);
MfSlabStats  mf_slab_pool_stats(const MfSlabPool *pool);

/* =========================================================================
 * 3. Strictly Bounded O(1) FNV-1a StringInterner (Zero Heap Fragmentation)
 * ========================================================================= */
#define MF_INTERN_INVALID 0xFFFFFFFFu

typedef struct MfStringInterner MfStringInterner;

MfStringInterner *mf_intern_create(size_t arena_bytes, uint32_t max_strings);
void              mf_intern_destroy(MfStringInterner *si);
uint32_t          mf_intern_str(MfStringInterner *si, const char *str, size_t len);
const char       *mf_intern_get(const MfStringInterner *si, uint32_t id, size_t *out_len);
uint32_t          mf_intern_count(const MfStringInterner *si);
void              mf_intern_reset(MfStringInterner *si);

#ifdef __cplusplus
}
#endif

#endif /* MF_MEMORY_H */
