#ifndef MF_FLEXBOX_H
#define MF_FLEXBOX_H

#include "mf_layout.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * MetalForge Zero-Allocation 2-Pass CSS Flexbox Constraint Layout Engine
 * ========================================================================= */

#define MF_FLEX_MAX_NODES 2048
#define MF_FLEX_INVALID   0xFFFFFFFFu
#define MF_FLEX_AUTO      (-1.0f)

typedef enum {
    MF_FLEX_ROW = 0,
    MF_FLEX_COLUMN = 1,
    MF_FLEX_ROW_REVERSE = 2,
    MF_FLEX_COLUMN_REVERSE = 3
} MfFlexDirection;

typedef enum {
    MF_FLEX_NO_WRAP = 0,
    MF_FLEX_WRAP = 1
} MfFlexWrap;

typedef enum {
    MF_FLEX_JUSTIFY_START = 0,
    MF_FLEX_JUSTIFY_CENTER = 1,
    MF_FLEX_JUSTIFY_END = 2,
    MF_FLEX_JUSTIFY_SPACE_BETWEEN = 3,
    MF_FLEX_JUSTIFY_SPACE_AROUND = 4,
    MF_FLEX_JUSTIFY_SPACE_EVENLY = 5
} MfFlexJustify;

typedef enum {
    MF_FLEX_ALIGN_STRETCH = 0,
    MF_FLEX_ALIGN_START = 1,
    MF_FLEX_ALIGN_CENTER = 2,
    MF_FLEX_ALIGN_END = 3,
    MF_FLEX_ALIGN_AUTO = 4
} MfFlexAlign;

/* Intrinsic content measurement callback for text, icons, or custom leaf widgets.
 * avail_w / avail_h may be < 0.0f when unconstrained along that axis. */
typedef void (*MfFlexMeasureFn)(uint32_t node_id,
                                float avail_w,
                                float avail_h,
                                void *ctx,
                                float *out_w,
                                float *out_h);

typedef struct {
    MfFlexDirection direction;
    MfFlexWrap      wrap;
    MfFlexJustify   justify_content;
    MfFlexAlign     align_items;
    MfFlexAlign     align_self;

    float width;          /* < 0 or NaN => auto */
    float height;         /* < 0 or NaN => auto */
    float min_w;          /* >= 0 */
    float min_h;          /* >= 0 */
    float max_w;          /* < 0 or NaN => unbounded */
    float max_h;          /* < 0 or NaN => unbounded */

    float flex_grow;      /* >= 0, default 0 */
    float flex_shrink;    /* >= 0, default 1 */
    float flex_basis;     /* < 0 or NaN => auto */

    float padding[4];     /* [top, right, bottom, left] */
    float margin[4];      /* [top, right, bottom, left] */

    float row_gap;        /* Gap between rows (>= 0) */
    float col_gap;        /* Gap between columns (>= 0) */
    float aspect_ratio;   /* width / height if > 0, else ignored */

    MfFlexMeasureFn measure_fn;
    void           *measure_ctx;
    uint64_t        user_id;
} MfFlexStyle;

/* Strictly bounded, zero-malloc flat Flexbox tree (stack / static / arena friendly). */
typedef struct {
    MfFlexStyle styles[MF_FLEX_MAX_NODES];
    MfRect      rects[MF_FLEX_MAX_NODES];

    float intrinsic_w[MF_FLEX_MAX_NODES];
    float intrinsic_h[MF_FLEX_MAX_NODES];

    uint32_t visited_epoch[MF_FLEX_MAX_NODES];

    uint16_t parent[MF_FLEX_MAX_NODES];
    uint16_t first_child[MF_FLEX_MAX_NODES];
    uint16_t last_child[MF_FLEX_MAX_NODES];
    uint16_t next_sibling[MF_FLEX_MAX_NODES];
    uint16_t child_count[MF_FLEX_MAX_NODES];

    /* Internal zero-alloc pass scratch buffers */
    uint16_t order[MF_FLEX_MAX_NODES];
    uint16_t scratch_children[MF_FLEX_MAX_NODES];
    uint16_t scratch_line_start[MF_FLEX_MAX_NODES];
    uint16_t scratch_line_len[MF_FLEX_MAX_NODES];
    float    scratch_line_cross[MF_FLEX_MAX_NODES];
    float    scratch_basis[MF_FLEX_MAX_NODES];
    float    scratch_main[MF_FLEX_MAX_NODES];
    float    scratch_cross[MF_FLEX_MAX_NODES];
    float    scratch_min[MF_FLEX_MAX_NODES];
    float    scratch_max[MF_FLEX_MAX_NODES];
    uint8_t  scratch_frozen[MF_FLEX_MAX_NODES];

    uint32_t node_count;
    uint32_t solve_epoch;
    uint32_t last_visited_count;
    float    backing_scale; /* > 0 enables Retina physical-pixel snapping */
} MfFlexTree;

/* Returns CSS-default MfFlexStyle (auto width/height/basis, flex_shrink=1, align_items=STRETCH, align_self=AUTO). */
MfFlexStyle mf_flex_style_default(void);

/* Initialize or O(1)-reset a tree for a new layout pass (zero heap allocations). */
void mf_flex_init(MfFlexTree *tree);
void mf_flex_reset(MfFlexTree *tree);

/* Configure default Retina backing scale (0 = disable snapping, 2.0 = 2x Retina). */
void mf_flex_set_backing_scale(MfFlexTree *tree, float backing_scale);

/* Add a node under parent_id (use MF_FLEX_INVALID for root / detached node).
 * Returns the new node_id, or MF_FLEX_INVALID if capacity exceeded or parent invalid. */
uint32_t mf_flex_add_node(MfFlexTree *tree, uint32_t parent_id, const MfFlexStyle *style);

/* Update an existing node's style. Returns false if node_id is out of range. */
bool mf_flex_set_style(MfFlexTree *tree, uint32_t node_id, const MfFlexStyle *style);

/* Attach an existing detached node as the last child of parent_id (cycle-guarded). */
bool mf_flex_append_child(MfFlexTree *tree, uint32_t parent_id, uint32_t child_id);

/* Run the 2-pass Flexbox constraint solver rooted at root_id within (avail_w, avail_h). */
void mf_flex_solve(MfFlexTree *tree, uint32_t root_id, float avail_w, float avail_h);

/* Extended solver allowing explicit root origin and per-solve Retina backing_scale override. */
void mf_flex_solve_ex(MfFlexTree *tree,
                      uint32_t root_id,
                      float origin_x,
                      float origin_y,
                      float avail_w,
                      float avail_h,
                      float backing_scale);

/* Query final computed absolute rect for node_id (returns zero rect if invalid). */
MfRect mf_flex_get_rect(const MfFlexTree *tree, uint32_t node_id);

/* Current number of allocated nodes in the tree. */
uint32_t mf_flex_node_count(const MfFlexTree *tree);

/* Deepest-node hit test in the last solved tree starting at root_id (returns MF_FLEX_INVALID if missed). */
uint32_t mf_flex_hit_test(const MfFlexTree *tree, uint32_t root_id, float x, float y);

#ifdef __cplusplus
}
#endif

#endif /* MF_FLEXBOX_H */
