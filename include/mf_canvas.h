#ifndef MF_CANVAS_H
#define MF_CANVAS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * MetalForge Native Drawing Canvas Engine (src/canvas.zig)
 * Zero-per-frame-heap, infinite Retina zoom, 8-layer stack, O(1) undo/redo,
 * NEON 4-wide AABB frustum culling, Catmull-Rom variable-width AA ribbons,
 * exact 32-byte MfVecVertex GPU mesh output & zero-alloc SVG export.
 * ========================================================================= */

#define MF_CANVAS_MAX_LAYERS        8
#define MF_CANVAS_MAX_STROKES       1024
#define MF_CANVAS_MAX_POINTS        65536
#define MF_CANVAS_MAX_UNDO          256
#define MF_CANVAS_ACTIVE_MAX_POINTS 4096
#define MF_CANVAS_LAYER_NAME_MAX    32

#define MF_CANVAS_MIN_ZOOM          0.05f
#define MF_CANVAS_MAX_ZOOM          64.0f

/* Exact 32-byte ABI match with MfVecVertex (include/mf_metal.h & mf_shaders.metal) */
typedef struct {
    float pos[2];   /* Screen logical points (top-left origin) */
    float edge_aa;  /* Analytical edge coverage [0..1] (0 = feather edge, 1 = solid interior) */
    float _pad;     /* Explicit padding for 32-byte C/MSL stride */
    float color[4]; /* Straight RGBA color in [0..1] */
} MfCanvasVert;

typedef enum {
    MF_CANVAS_TOOL_PEN        = 0,
    MF_CANVAS_TOOL_MARKER     = 1,
    MF_CANVAS_TOOL_GLOW_BRUSH = 2,
    MF_CANVAS_TOOL_LINE       = 3,
    MF_CANVAS_TOOL_RECT       = 4,
    MF_CANVAS_TOOL_ELLIPSE    = 5,
    MF_CANVAS_TOOL_ARROW      = 6,
    MF_CANVAS_TOOL_ERASER     = 7,
    MF_CANVAS_TOOL_PAN        = 8,
    MF_CANVAS_TOOL_COUNT      = 9
} MfCanvasTool;

typedef struct {
    float pan_x; /* World X at viewport center */
    float pan_y; /* World Y at viewport center */
    float zoom;  /* Logical pixels per world unit [0.05 .. 64.0] */
} MfCanvasCamera;

typedef struct {
    uint32_t tool;                 /* MfCanvasTool */
    float    color[4];             /* Straight RGBA [0..1] */
    float    size;                 /* Base stroke width in world points */
    float    opacity;              /* Opacity multiplier [0..1] */
    float    smoothing;            /* Exponential input stabilizer [0..1] */
    float    pressure_sensitivity; /* Variable width response [0..1] */
    bool     filled;               /* Filled interior for RECT / ELLIPSE */
    uint8_t  layer_idx;            /* Target layer index [0..7] */
    uint8_t  _pad[2];
} MfCanvasBrush;

typedef struct {
    float x;
    float y;
    float width;
    float pressure;
} MfCanvasPoint;

typedef struct {
    char    name[MF_CANVAS_LAYER_NAME_MAX];
    float   opacity;
    bool    visible;
    bool    locked;
    uint8_t _pad[2];
} MfCanvasLayer;

typedef struct {
    uint32_t point_offset;
    uint32_t point_count;
    uint32_t tool;
    float    color[4];
    float    size;
    float    opacity;
    float    min_x;
    float    min_y;
    float    max_x;
    float    max_y;
    uint32_t hidden_by_op;
    uint8_t  layer_idx;
    bool     filled;
    bool     visible;
    uint8_t  _pad;
} MfCanvasStroke;

typedef struct {
    uint32_t stroke_idx;
    uint32_t group_id;
    uint32_t op_id;
    uint32_t watermark;
    uint8_t  kind;
    uint8_t  layer_mask;
    uint8_t  _pad[2];
} MfCanvasUndoOp;

typedef struct {
    uint64_t       revision;
    uint32_t       magic;
    uint32_t       generation;
    MfCanvasCamera camera;
    uint32_t       layer_count;
    uint32_t       active_layer;
    uint32_t       stroke_count;
    uint32_t       point_count;
    uint32_t       undo_cursor;
    uint32_t       undo_len;
    uint32_t       next_op_id;
    uint32_t       next_group_id;
    uint32_t       active_point_count;
    MfCanvasBrush  active_brush;
    float          stab_x;
    float          stab_y;
    float          last_raw_x;
    float          last_raw_y;
    float          smooth_pressure;
    bool           has_active;
    bool           active_erasing;
    bool           heap_owned;
    uint8_t        _pad0;
    MfCanvasLayer  layers[MF_CANVAS_MAX_LAYERS];
    MfCanvasStroke strokes[MF_CANVAS_MAX_STROKES];
    /* Structure-of-Arrays world AABBs for 4-wide NEON frustum culling */
    float          aabb_min_x[MF_CANVAS_MAX_STROKES];
    float          aabb_min_y[MF_CANVAS_MAX_STROKES];
    float          aabb_max_x[MF_CANVAS_MAX_STROKES];
    float          aabb_max_y[MF_CANVAS_MAX_STROKES];
    MfCanvasUndoOp undo_ops[MF_CANVAS_MAX_UNDO];
    MfCanvasPoint  active_points[MF_CANVAS_ACTIVE_MAX_POINTS];
    MfCanvasPoint  points[MF_CANVAS_MAX_POINTS];
} MfCanvas;

/* Lifecycle: heap (page allocator w/ generational safety) OR caller-owned in-place */
MfCanvas *mf_canvas_create(void);
void      mf_canvas_destroy(MfCanvas *canvas);
void      mf_canvas_init(MfCanvas *canvas);
size_t    mf_canvas_struct_size(void);

/* Infinite Camera & Coordinate Mapping */
bool mf_canvas_screen_to_world(
    const MfCanvas *canvas,
    float screen_x, float screen_y,
    float vp_x, float vp_y, float vp_w, float vp_h,
    float *out_world_x, float *out_world_y);

bool mf_canvas_world_to_screen(
    const MfCanvas *canvas,
    float world_x, float world_y,
    float vp_x, float vp_y, float vp_w, float vp_h,
    float *out_screen_x, float *out_screen_y);

void mf_canvas_zoom_at(
    MfCanvas *canvas,
    float screen_x, float screen_y,
    float vp_x, float vp_y, float vp_w, float vp_h,
    float zoom_factor);

void           mf_canvas_pan_by(MfCanvas *canvas, float screen_dx, float screen_dy);
void           mf_canvas_reset_view(MfCanvas *canvas);
MfCanvasCamera mf_canvas_get_camera(const MfCanvas *canvas);
void           mf_canvas_set_camera(MfCanvas *canvas, MfCanvasCamera cam);

/* Default Brush Presets */
MfCanvasBrush mf_canvas_default_brush(uint32_t tool);

/* Drawing Input & Eraser (never drops single-click dots!) */
bool     mf_canvas_stroke_begin(MfCanvas *canvas, float world_x, float world_y, float pressure, MfCanvasBrush brush);
bool     mf_canvas_stroke_point(MfCanvas *canvas, float world_x, float world_y, float pressure, bool constrain_shift);
bool     mf_canvas_stroke_end(MfCanvas *canvas);
uint32_t mf_canvas_erase_at(MfCanvas *canvas, float world_x, float world_y, float radius);

/* 8-Layer Stack */
bool     mf_canvas_layer_set(MfCanvas *canvas, uint32_t idx, const char *name, bool visible, bool locked, float opacity);
bool     mf_canvas_layer_get(const MfCanvas *canvas, uint32_t idx, MfCanvasLayer *out_layer);
bool     mf_canvas_layer_clear(MfCanvas *canvas, uint32_t idx);
uint32_t mf_canvas_layer_count(const MfCanvas *canvas);
bool     mf_canvas_set_active_layer(MfCanvas *canvas, uint32_t idx);
uint32_t mf_canvas_get_active_layer(const MfCanvas *canvas);

/* Non-Destructive O(1) Undo / Redo & Clear */
bool mf_canvas_undo(MfCanvas *canvas);
bool mf_canvas_redo(MfCanvas *canvas);
bool mf_canvas_can_undo(const MfCanvas *canvas);
bool mf_canvas_can_redo(const MfCanvas *canvas);
void mf_canvas_clear(MfCanvas *canvas);

/* Inspection / Telemetry */
uint32_t mf_canvas_stroke_count(const MfCanvas *canvas);
uint32_t mf_canvas_point_count(const MfCanvas *canvas);
bool     mf_canvas_has_active_stroke(const MfCanvas *canvas);
uint64_t mf_canvas_revision(const MfCanvas *canvas);

/* NEON 4-Wide AABB Frustum Culling & Direct Single-Draw-Call GPU Mesh Tessellation */
bool mf_canvas_tessellate_visible(
    const MfCanvas *canvas,
    float vp_x, float vp_y, float vp_w, float vp_h,
    MfCanvasVert *out_verts, uint32_t max_verts,
    uint32_t *out_indices, uint32_t max_indices,
    uint32_t *out_vert_count,
    uint32_t *out_index_count,
    uint32_t *out_culled_strokes);

/* Zero-Alloc Vector SVG Export & Rich Multi-Layer Demo Seed */
bool mf_canvas_export_svg(const MfCanvas *canvas, char *out_buf, size_t cap, size_t *out_len);
void mf_canvas_seed_demo(MfCanvas *canvas);

#ifdef __cplusplus
}
#endif

#endif /* MF_CANVAS_H */
