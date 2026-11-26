#ifndef MF_LAYOUT_H
#define MF_LAYOUT_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    float x, y, w, h;
} MfRect;

typedef struct {
    float top, right, bottom, left;
} MfEdgeInsets;

/* O(1) virtualized list visible window (overflow-safe up to millions of rows) */
typedef struct {
    uint32_t first_idx;      /* Inclusive first row index to render */
    uint32_t last_idx;       /* Exclusive last row index to render */
    float first_y_offset;    /* Y coordinate of first_idx relative to viewport top */
    float total_content_h;   /* Total content height (total_count * row_h) */
} MfVirtualRange;

/* Interactive split-pane layout result */
typedef struct {
    MfRect pane_a;
    MfRect divider;
    MfRect pane_b;
    float clamped_ratio;
} MfSplitPaneResult;

/* Pure Zig zero-allocation declarative Rect & Flexbox helpers */
MfRect mf_rect_inset(MfRect r, float dx, float dy);
MfRect mf_rect_pad(MfRect r, MfEdgeInsets pad);
MfRect mf_rect_split_top(MfRect *rem, float height, float gap);
MfRect mf_rect_split_bottom(MfRect *rem, float height, float gap);
MfRect mf_rect_split_left(MfRect *rem, float width, float gap);
MfRect mf_rect_split_right(MfRect *rem, float width, float gap);
MfRect mf_rect_center(MfRect outer, float w, float h);

/* Retina physical-pixel edge snapping (e.g. backing_scale = 2.0f for 2x Retina) */
MfRect mf_rect_snap_pixel(MfRect r, float backing_scale);

/* Aspect-Fit (fill == false) or Aspect-Fill (fill == true) centered inside outer */
MfRect mf_rect_fit_aspect(MfRect outer, float content_w, float content_h, bool fill);

/* Clipping & culling AABB helpers */
bool mf_rect_intersects(MfRect a, MfRect b);
MfRect mf_rect_intersection(MfRect a, MfRect b);

/* Flexbox horizontal / vertical weighted distribution (writes `count` rects into `out`) */
void mf_layout_hstack(MfRect bounds, const float *weights, int count, float gap, MfRect *out);
void mf_layout_vstack(MfRect bounds, const float *weights, int count, float gap, MfRect *out);

/* Responsive N-column grid cell computation */
MfRect mf_layout_grid_cell(MfRect bounds, int cols, int index, float row_height, float gap_x, float gap_y);

/* O(1) Virtualized list window calculation (zero allocation, f64 overflow-safe) */
MfVirtualRange mf_layout_virtual_range(float viewport_h, float scroll_y, float row_h,
                                       uint32_t total_count, uint32_t overscan);

/* Interactive split-pane layout.
 * horizontal == true:  pane_a (left) | divider | pane_b (right)
 * horizontal == false: pane_a (top)  / divider / pane_b (bottom) */
MfSplitPaneResult mf_layout_split_pane(MfRect outer, float ratio,
                                       float min_a, float min_b,
                                       float divider_thickness, bool horizontal);

#ifdef __cplusplus
}
#endif

#endif /* MF_LAYOUT_H */
