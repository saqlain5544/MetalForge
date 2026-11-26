#ifndef STUDIO_HELPERS_H
#define STUDIO_HELPERS_H

#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <simd/simd.h>
#include "mf_layout.h"

static inline simd_float4 mf_r4(MfRect r) {
    return simd_make_float4(r.x, r.y, r.w, r.h);
}

/* =========================================================================
 * 1. Generational Handle Pool (mirrors Zig memory.FixedPool(T, cap))
 *    Prevents ABA & use-after-free via 32-bit index + 32-bit generation.
 * ========================================================================= */
#define STUDIO_POOL_CAP 8

typedef struct {
    uint32_t index;
    uint32_t generation;
} StudioPoolHandle;

typedef struct {
    bool     occupied;
    uint32_t generation;
    char     label[24];
    uint32_t color_hex;
} StudioPoolSlot;

typedef struct {
    StudioPoolSlot slots[STUDIO_POOL_CAP];
    uint32_t       alive_count;
    uint32_t       total_allocs;
    uint32_t       aba_rejections;
} StudioFixedPool;

static inline void studio_pool_init(StudioFixedPool *p) {
    memset(p, 0, sizeof(*p));
    for (int i = 0; i < STUDIO_POOL_CAP; i++) {
        p->slots[i].generation = 1;
    }
}

static inline bool studio_pool_alloc(StudioFixedPool *p, const char *label, uint32_t color_hex, StudioPoolHandle *out) {
    for (uint32_t i = 0; i < STUDIO_POOL_CAP; i++) {
        if (!p->slots[i].occupied) {
            p->slots[i].occupied = true;
            p->slots[i].color_hex = color_hex;
            snprintf(p->slots[i].label, sizeof(p->slots[i].label), "%s", label ? label : "Obj");
            p->alive_count++;
            p->total_allocs++;
            if (out) {
                out->index = i;
                out->generation = p->slots[i].generation;
            }
            return true;
        }
    }
    return false;
}

static inline bool studio_pool_get(const StudioFixedPool *p, StudioPoolHandle h) {
    if (h.index >= STUDIO_POOL_CAP) return false;
    const StudioPoolSlot *s = &p->slots[h.index];
    return s->occupied && s->generation == h.generation;
}

static inline bool studio_pool_free(StudioFixedPool *p, StudioPoolHandle h) {
    if (!studio_pool_get(p, h)) {
        p->aba_rejections++;
        return false;
    }
    p->slots[h.index].occupied = false;
    p->slots[h.index].generation++;
    p->alive_count--;
    return true;
}

/* =========================================================================
 * 2. Lock-Free TripleBuffer (mirrors Zig concurrent.TripleBuffer(T))
 *    Wait-free zero-tearing snapshot handoff to the 120Hz render thread.
 * ========================================================================= */
typedef struct {
    uint64_t frame_id;
    float    metric_ms;
    uint32_t events_processed;
} StudioTelemetrySnap;

typedef struct {
    StudioTelemetrySnap slots[3];
    uint32_t            back_idx;
    uint32_t            front_idx;
    _Atomic uint32_t    middle_state; /* bits 0..1 = index, bit 2 = dirty */
    uint64_t            publish_count;
    uint64_t            consume_count;
} StudioTripleBuffer;

static inline void studio_tb_init(StudioTripleBuffer *tb) {
    memset(tb, 0, sizeof(*tb));
    tb->back_idx = 0;
    tb->front_idx = 2;
    atomic_store_explicit(&tb->middle_state, 1u, memory_order_relaxed);
}

static inline void studio_tb_publish(StudioTripleBuffer *tb, StudioTelemetrySnap snap) {
    tb->slots[tb->back_idx] = snap;
    uint32_t next_mid = (tb->back_idx & 3u) | 4u;
    uint32_t prev = atomic_exchange_explicit(&tb->middle_state, next_mid, memory_order_acq_rel);
    tb->back_idx = prev & 3u;
    tb->publish_count++;
}

static inline bool studio_tb_consume(StudioTripleBuffer *tb, StudioTelemetrySnap *out) {
    uint32_t state = atomic_load_explicit(&tb->middle_state, memory_order_acquire);
    if ((state & 4u) == 0u) return false;
    uint32_t prev = atomic_exchange_explicit(&tb->middle_state, tb->front_idx & 3u, memory_order_acq_rel);
    tb->front_idx = prev & 3u;
    tb->consume_count++;
    if (out) *out = tb->slots[tb->front_idx];
    return true;
}

/* =========================================================================
 * 3. Bounded Undo/Redo Stack (mirrors Zig layout.UndoStack(T, cap))
 * ========================================================================= */
#define STUDIO_UNDO_CAP 16

typedef struct {
    int      score;
    int      hue_idx;
    bool     pinned;
    char     note[40];
} StudioDocState;

typedef struct {
    StudioDocState items[STUDIO_UNDO_CAP];
    int            count;
    int            cursor; /* points to current active state index */
} StudioUndoStack;

static inline void studio_undo_init(StudioUndoStack *u, StudioDocState initial) {
    memset(u, 0, sizeof(*u));
    u->items[0] = initial;
    u->count = 1;
    u->cursor = 0;
}

static inline void studio_undo_push(StudioUndoStack *u, StudioDocState next) {
    if (u->cursor + 1 < STUDIO_UNDO_CAP) {
        u->cursor++;
        u->items[u->cursor] = next;
        u->count = u->cursor + 1;
    } else {
        memmove(&u->items[0], &u->items[1], sizeof(StudioDocState) * (STUDIO_UNDO_CAP - 1));
        u->items[STUDIO_UNDO_CAP - 1] = next;
        u->cursor = STUDIO_UNDO_CAP - 1;
        u->count = STUDIO_UNDO_CAP;
    }
}

static inline bool studio_undo_can_undo(const StudioUndoStack *u) { return u->cursor > 0; }
static inline bool studio_undo_can_redo(const StudioUndoStack *u) { return u->cursor + 1 < u->count; }

static inline StudioDocState studio_undo_current(const StudioUndoStack *u) {
    return u->items[u->cursor];
}

static inline bool studio_undo_step_back(StudioUndoStack *u) {
    if (!studio_undo_can_undo(u)) return false;
    u->cursor--;
    return true;
}

static inline bool studio_undo_step_forward(StudioUndoStack *u) {
    if (!studio_undo_can_redo(u)) return false;
    u->cursor++;
    return true;
}

#endif /* STUDIO_HELPERS_H */
