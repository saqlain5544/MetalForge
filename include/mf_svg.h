#ifndef MF_SVG_H
#define MF_SVG_H

#include "mf_simd.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * MetalForge v4.0 Zero-Alloc SVG Vector Engine (src/svg.zig)
 * Full SVG path parser, bounded XML document loader, adaptive Bezier/arc
 * flattener, ear-clipping triangulator, AA stroke tessellator & 32 icons.
 * Zero heap allocations; crash-proof against malformed/fuzz/NaN/NULL input.
 * ========================================================================= */

#define MF_SVG_MAX_SHAPES    64
#define MF_SVG_PATH_BUF_CAP  8192

typedef struct {
    float x;
    float y;
} MfSvgPoint;

typedef struct {
    uint32_t vertex_offset;
    uint32_t vertex_count;
    bool closed;
} MfSvgSubpath;

typedef struct {
    uint32_t vertex_count;
    uint32_t subpath_count;
    float min_x;
    float min_y;
    float max_x;
    float max_y;
    bool truncated;
    bool valid;
} MfSvgPathResult;

typedef enum {
    MF_SVG_SHAPE_PATH     = 0,
    MF_SVG_SHAPE_RECT     = 1,
    MF_SVG_SHAPE_CIRCLE   = 2,
    MF_SVG_SHAPE_ELLIPSE  = 3,
    MF_SVG_SHAPE_LINE     = 4,
    MF_SVG_SHAPE_POLYLINE = 5,
    MF_SVG_SHAPE_POLYGON  = 6
} MfSvgShapeKind;

typedef struct {
    MfColor4 fill;
    MfColor4 stroke;
    float    stroke_width;
    float    opacity;
    /* rect: [x,y,w,h,rx,ry]; circle: [cx,cy,r]; ellipse: [cx,cy,rx,ry]; line: [x1,y1,x2,y2] */
    float    params[6];
    uint16_t data_offset;   /* offset into MfSvgDoc.path_data for path/polyline/polygon */
    uint16_t data_len;
    uint8_t  kind;          /* MfSvgShapeKind */
    bool     has_fill;
    bool     has_stroke;
    uint8_t  _pad;
} MfSvgShape;

typedef struct {
    float      viewbox_x;
    float      viewbox_y;
    float      viewbox_w;
    float      viewbox_h;
    float      width;
    float      height;
    uint32_t   shape_count;
    uint32_t   path_data_len;
    bool       has_viewbox;
    bool       truncated;
    uint8_t    _pad[2];
    MfSvgShape shapes[MF_SVG_MAX_SHAPES];
    char       path_data[MF_SVG_PATH_BUF_CAP];
} MfSvgDoc;

typedef enum {
    MF_SVG_JOIN_MITER = 0,
    MF_SVG_JOIN_BEVEL = 1,
    MF_SVG_JOIN_ROUND = 2
} MfSvgLineJoin;

typedef enum {
    MF_SVG_CAP_BUTT   = 0,
    MF_SVG_CAP_ROUND  = 1,
    MF_SVG_CAP_SQUARE = 2
} MfSvgLineCap;

typedef struct {
    float x;
    float y;
    float aa;    /* 0.0 on outer feather edge, 1.0 on solid interior */
    float dist;  /* cumulative arc-length along stroke */
} MfSvgStrokeVertex;

typedef struct {
    uint32_t vertex_count;
    uint32_t index_count;
    bool truncated;
} MfSvgStrokeResult;

typedef enum {
    MF_ICON_PLAY          = 0,
    MF_ICON_PAUSE         = 1,
    MF_ICON_STOP          = 2,
    MF_ICON_SEARCH        = 3,
    MF_ICON_SETTINGS      = 4,
    MF_ICON_FOLDER        = 5,
    MF_ICON_FILE          = 6,
    MF_ICON_TERMINAL      = 7,
    MF_ICON_CODE          = 8,
    MF_ICON_CHART         = 9,
    MF_ICON_WAVEFORM      = 10,
    MF_ICON_VOLUME        = 11,
    MF_ICON_MUTE          = 12,
    MF_ICON_LOCK          = 13,
    MF_ICON_CHECK         = 14,
    MF_ICON_ALERT         = 15,
    MF_ICON_CLOSE         = 16,
    MF_ICON_PLUS          = 17,
    MF_ICON_MINUS         = 18,
    MF_ICON_CHEVRON_RIGHT = 19,
    MF_ICON_CHEVRON_DOWN  = 20,
    MF_ICON_STAR          = 21,
    MF_ICON_HEART         = 22,
    MF_ICON_BOLT          = 23,
    MF_ICON_LAYERS        = 24,
    MF_ICON_SLIDERS       = 25,
    MF_ICON_DOWNLOAD      = 26,
    MF_ICON_UPLOAD        = 27,
    MF_ICON_SUN           = 28,
    MF_ICON_MOON          = 29,
    MF_ICON_GRAPH         = 30,
    MF_ICON_SPARKLES      = 31,
    MF_ICON_COUNT         = 32
} MfIconId;

/* Parse SVG path `d` attribute (M/m, L/l, H/h, V/v, C/c, S/s, Q/q, T/t, A/a, Z/z)
 * with adaptive Bezier/arc flattening into caller-owned flat buffers. */
MfSvgPathResult mf_svg_parse_path(
    const char *d, size_t d_len,
    float tolerance,
    MfSvgPoint *out_verts, uint32_t max_verts,
    MfSvgSubpath *out_subpaths, uint32_t max_subpaths);

/* Parse mini-SVG XML document (<svg>, <path>, <rect>, <circle>, <ellipse>, <line>,
 * <polyline>, <polygon>) into caller-owned bounded MfSvgDoc. Returns true on success. */
bool mf_svg_parse_doc(const char *xml, size_t xml_len, MfSvgDoc *out_doc);

/* Flatten any shape inside a parsed MfSvgDoc into vertex & subpath buffers. */
MfSvgPathResult mf_svg_shape_flatten(
    const MfSvgDoc *doc, uint32_t shape_idx,
    float tolerance,
    MfSvgPoint *out_verts, uint32_t max_verts,
    MfSvgSubpath *out_subpaths, uint32_t max_subpaths);

/* Ear-clipping triangulator for arbitrary concave polygons (CW or CCW).
 * Writes triangle vertex indices (multiple of 3) into `out_indices` and returns count. */
uint32_t mf_svg_triangulate(
    const MfSvgPoint *verts, uint32_t vert_count,
    uint32_t *out_indices, uint32_t max_indices);

/* Antialiased stroke tessellator with miter/bevel/round joins, butt/round/square caps,
 * miter-limit clamping, and edge-AA attribute (0 outer feather, 1 interior). */
MfSvgStrokeResult mf_svg_tessellate_stroke(
    const MfSvgPoint *verts, uint32_t vert_count,
    bool closed,
    float stroke_width,
    uint32_t join_style,
    uint32_t cap_style,
    float miter_limit,
    float aa_feather,
    MfSvgStrokeVertex *out_verts, uint32_t max_verts,
    uint32_t *out_indices, uint32_t max_indices);

/* Returns null-terminated 24x24 SVG path string for built-in UI icon, or NULL if invalid. */
const char *mf_svg_builtin_icon(uint32_t icon_id);

/* Returns exact sizeof(MfSvgDoc) from Zig side for C-ABI verification. */
size_t mf_svg_doc_struct_size(void);

/* Ergonomic inline C helpers (zero ABI impact) */
static inline MfSvgPoint mf_svg_point(float x, float y) {
    MfSvgPoint p = { x, y };
    return p;
}

static inline bool mf_svg_shape_is_visible(const MfSvgShape *shape) {
    return shape != NULL && shape->opacity > 0.0f &&
           ((shape->has_fill && shape->fill.a > 0.0f) ||
            (shape->has_stroke && shape->stroke.a > 0.0f && shape->stroke_width > 0.0f));
}

#ifdef __cplusplus
}
#endif

#endif /* MF_SVG_H */
