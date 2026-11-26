#ifndef MF_GEOM_H
#define MF_GEOM_H

#include "mf_layout.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * MetalForge v5.0 Advanced Computational Geometry, 2D BVH,
 * One-Euro Adaptive Filter & XPBD 2D Soft-Body/Chain Physics (src/geom_physics.zig)
 *
 * Strictly zero per-frame heap allocations, bounded memory, NaN/Inf/NULL-proof.
 * ========================================================================= */

typedef struct {
    float x;
    float y;
} MfVec2;

/* =========================================================================
 * 1. Robust 2D Computational Geometry & Analytic SDFs (Zero Heap)
 * ========================================================================= */

/* Exact-sign 2D orientation predicate using Shewchuk adaptive f64 arithmetic:
 *   > 0.0 : (a, b, c) is counter-clockwise (c left of a -> b)
 *   < 0.0 : (a, b, c) is clockwise         (c right of a -> b)
 *  == 0.0 : collinear (or any non-finite input) */
double mf_geom_orient2d(double ax, double ay, double bx, double by, double cx, double cy);

/* Exact non-zero winding-number point-in-polygon test (inclusive of boundary edges). */
bool mf_geom_point_in_poly(float px, float py, const MfVec2 *pts, uint32_t count);

/* Andrew's Monotone Chain O(N log N) 2D convex hull (CCW, strictly convex, zero heap).
 * Supports in-place aliasing (in_pts == out_hull). Returns vertices written (<= max_out). */
uint32_t mf_geom_convex_hull(const MfVec2 *in_pts, uint32_t count,
                             MfVec2 *out_hull, uint32_t max_out);

/* Iterative stack-based Ramer-Douglas-Peucker polyline simplification (zero recursion, zero heap).
 * Guarantees every dropped point lies within <= epsilon Euclidean distance of simplified segments.
 * Supports in-place aliasing (in_pts == out_pts). Returns vertices written (<= max_out). */
uint32_t mf_geom_simplify_rdp(const MfVec2 *in_pts, uint32_t count, float epsilon,
                              MfVec2 *out_pts, uint32_t max_out);

/* Analytic 2D Signed Distance Fields & IQ Polynomial Smooth-Min Blending */
float mf_sdf_rounded_box(float px, float py, float half_w, float half_h, float radius);
float mf_sdf_segment(float px, float py, float ax, float ay, float bx, float by);
float mf_sdf_smin(float a, float b, float k);

/* =========================================================================
 * 2. Flat Cache-Friendly Zero-Alloc 2D BVH (Up to 1024 Items)
 * ========================================================================= */
#define MF_BVH_MAX_ITEMS 1024
#define MF_BVH_MAX_NODES 2048

/* 24-byte preorder BVH node:
 *   count > 0  => leaf covering items[right_or_first .. right_or_first + count)
 *   count == 0 => internal node; left child = (this_idx + 1), right child = right_or_first */
typedef struct {
    float    min_x;
    float    min_y;
    float    max_x;
    float    max_y;
    uint32_t right_or_first;
    uint32_t count;
} MfBvhNode;

typedef struct {
    float    min_x;
    float    min_y;
    float    max_x;
    float    max_y;
    uint32_t id;
} MfBvhItem;

typedef struct {
    MfBvhNode nodes[MF_BVH_MAX_NODES];
    MfBvhItem items[MF_BVH_MAX_ITEMS];
    uint32_t  node_count;
    uint32_t  item_count;
} MfBvh2D;

/* Build balanced median-split 2D BVH in-place with zero heap allocations.
 * If item_ids == NULL, sequential indices 0..count-1 are assigned automatically. */
void mf_bvh_build(MfBvh2D *bvh, const MfRect *item_bounds, const uint32_t *item_ids, uint32_t count);

/* O(log N) spatial rect intersection query. Returns hit count written to out_ids (<= max_out). */
uint32_t mf_bvh_query_rect(const MfBvh2D *bvh, MfRect query_rect, uint32_t *out_ids, uint32_t max_out);

/* O(log N) front-to-back slab raycast in [0, max_t].
 * Returns true on hit and writes nearest item id to out_hit_id and ray parameter to out_t. */
bool mf_bvh_raycast(const MfBvh2D *bvh, float ox, float oy, float dx, float dy, float max_t,
                    uint32_t *out_hit_id, float *out_t);

/* =========================================================================
 * 3. One-Euro Adaptive Low-Pass Pointer Filter (Casiez et al. 2012)
 * ========================================================================= */
typedef struct {
    float min_cutoff;  /* Minimum cutoff frequency in Hz (lower = calmer when still, e.g. 1.0f) */
    float beta;        /* Speed responsiveness coefficient (higher = less lag on fast moves) */
    float d_cutoff;    /* Cutoff frequency in Hz for velocity derivative filtering (e.g. 1.0f) */
    float x_prev;      /* Previous filtered value */
    float dx_prev;     /* Previous filtered derivative */
    bool  initialized;
} MfOneEuroFilter;

void  mf_one_euro_init(MfOneEuroFilter *f, float min_cutoff, float beta, float d_cutoff);
float mf_one_euro_step(MfOneEuroFilter *f, float x, float dt);

/* =========================================================================
 * 4. XPBD (Extended Position-Based Dynamics) 2D Elastic Physics Solver
 * ========================================================================= */
#define MF_XPBD_MAX_BODIES      128
#define MF_XPBD_MAX_CONSTRAINTS 256

typedef struct {
    float x;
    float y;
    float prev_x;
    float prev_y;
    float vx;
    float vy;
    float inv_mass;
    float radius;
    bool  pinned;
} MfXpbdParticle;

typedef struct {
    uint32_t a;
    uint32_t b;
    float    rest_len;
    float    compliance;
    float    lambda;
} MfXpbdDistConstraint;

typedef struct {
    MfXpbdParticle       particles[MF_XPBD_MAX_BODIES];
    MfXpbdDistConstraint constraints[MF_XPBD_MAX_CONSTRAINTS];
    uint32_t             particle_count;
    uint32_t             constraint_count;
    float                gravity_x;
    float                gravity_y;
    float                damping;
    MfRect               bounds;
    float                restitution;
    bool                 has_bounds;
} MfXpbdWorld;

void    mf_xpbd_init(MfXpbdWorld *world, float gravity_x, float gravity_y, float damping);
int32_t mf_xpbd_add_particle(MfXpbdWorld *world, float x, float y, float mass, float radius);
int32_t mf_xpbd_add_distance_constraint(MfXpbdWorld *world, uint32_t a, uint32_t b,
                                        float rest_len, float compliance);
void    mf_xpbd_set_bounds(MfXpbdWorld *world, MfRect bounds, float restitution);
void    mf_xpbd_pin(MfXpbdWorld *world, uint32_t idx, bool pinned, float x, float y);
void    mf_xpbd_impulse(MfXpbdWorld *world, uint32_t idx, float ix, float iy);
void    mf_xpbd_step(MfXpbdWorld *world, float dt, uint32_t substeps);

#ifdef __cplusplus
}
#endif

#endif /* MF_GEOM_H */
