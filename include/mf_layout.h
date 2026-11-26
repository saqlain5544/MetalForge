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

/* Pure Zig zero-allocation declarative Rect & Flexbox helpers */
MfRect mf_rect_inset(MfRect r, float dx, float dy);
MfRect mf_rect_pad(MfRect r, MfEdgeInsets pad);
MfRect mf_rect_split_top(MfRect *rem, float height, float gap);
MfRect mf_rect_split_bottom(MfRect *rem, float height, float gap);
MfRect mf_rect_split_left(MfRect *rem, float width, float gap);
MfRect mf_rect_split_right(MfRect *rem, float width, float gap);
MfRect mf_rect_center(MfRect outer, float w, float h);

/* Flexbox horizontal / vertical weighted distribution (writes `count` rects into `out`) */
void mf_layout_hstack(MfRect bounds, const float *weights, int count, float gap, MfRect *out);
void mf_layout_vstack(MfRect bounds, const float *weights, int count, float gap, MfRect *out);

/* Responsive N-column grid cell computation */
MfRect mf_layout_grid_cell(MfRect bounds, int cols, int index, float row_height, float gap_x, float gap_y);

#ifdef __cplusplus
}
#endif

#endif /* MF_LAYOUT_H */
