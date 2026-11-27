#ifndef MF_CHARTS_H
#define MF_CHARTS_H

#include "mf_simd.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * MetalForge v4.0 High-Performance Charts, Radix-2 Real FFT & Node-Graph
 * Engine (src/charts.zig). Zero heap allocations, NaN/Inf/NULL guarded.
 * ========================================================================= */

#define MF_CHART_MAX_TICKS  32
#define MF_GRAPH_MAX_NODES  128
#define MF_GRAPH_MAX_PORTS  256
#define MF_GRAPH_MAX_EDGES  256

typedef struct {
    float x;
    float y;
} MfChartPoint;

typedef struct {
    float nice_min;
    float nice_max;
    float step;
    uint32_t tick_count;
    float ticks[MF_CHART_MAX_TICKS];
    bool valid;
} MfNiceTicks;

typedef struct {
    float start_angle;
    float end_angle;
    float mid_angle;
    float fraction;
    float label_x;
    float label_y;
    uint32_t source_index;
} MfDonutSlice;

typedef struct {
    float open;
    float high;
    float low;
    float close;
    float volume;
} MfOhlcBar;

typedef struct {
    float min_price;
    float max_price;
    float max_volume;
    uint32_t bullish_count;
    uint32_t bearish_count;
    bool valid;
} MfOhlcBounds;

typedef struct {
    int32_t index;     /* -1 if no hit */
    float distance;
    float point_x;
    float point_y;
} MfChartHit;

/* Largest-Triangle-Three-Buckets O(N) downsampling.
 * `in_x` is nullable (uses implicit 0, 1, 2, ... when NULL). Returns points written. */
uint32_t mf_chart_lttb(
    const float *in_x,
    const float *in_y,
    uint32_t in_count,
    uint32_t target_count,
    MfChartPoint *out_points);

/* Wilkinson/Heckbert nice axis ticks for any finite [min_val, max_val] range. */
MfNiceTicks mf_chart_nice_ticks(float min_val, float max_val, uint32_t desired_ticks);

/* Zero-alloc in-place Radix-2 Real FFT for power-of-2 sizes 64..1024.
 * Writes n/2 + 1 frequency bins into `out_linear` (nullable) and `out_db` (nullable).
 * Returns number of output bins (n/2 + 1), or 0 on invalid size/NULL samples. */
uint32_t mf_fft_real_magnitude(
    const float *samples,
    uint32_t n,
    bool apply_hann_window,
    float *out_linear,
    float *out_db);

/* Pie / Donut slice angular layout & label anchor computation. Returns slice count written. */
uint32_t mf_chart_donut_slices(
    const float *values,
    uint32_t count,
    float start_angle_rad,
    float pad_angle_rad,
    float cx,
    float cy,
    float label_radius,
    MfDonutSlice *out_slices,
    uint32_t max_slices);

/* OHLC candlestick price/volume bounds & bullish/bearish tally. */
MfOhlcBounds mf_chart_ohlc_bounds(const MfOhlcBar *bars, uint32_t count);

/* Nearest-point hit test across a plotted point series within `max_dist`. */
MfChartHit mf_chart_hit_series(
    const MfChartPoint *points,
    uint32_t count,
    float query_x,
    float query_y,
    float max_dist);

/* =========================================================================
 * Bounded Interactive Node-Graph (128 nodes, 256 typed ports, 256 edges)
 * ========================================================================= */
typedef enum {
    MF_PORT_INPUT  = 0,
    MF_PORT_OUTPUT = 1
} MfPortDir;

typedef struct {
    uint16_t id;
    bool     alive;
    bool     selected;
    float    x, y, w, h;
    uint32_t user_tag;
} MfGraphNode;

typedef struct {
    uint16_t id;
    uint16_t node_id;
    uint8_t  dir;       /* MfPortDir */
    bool     alive;
    uint8_t  _pad[2];
    uint32_t type_id;   /* 0 = wildcard, >0 = strict matching type */
    float    local_x;   /* relative to node (x, y) */
    float    local_y;
} MfGraphPort;

typedef struct {
    uint16_t id;
    uint16_t from_port;
    uint16_t to_port;
    bool     alive;
    uint8_t  _pad;
} MfGraphEdge;

typedef struct {
    MfGraphNode nodes[MF_GRAPH_MAX_NODES];
    MfGraphPort ports[MF_GRAPH_MAX_PORTS];
    MfGraphEdge edges[MF_GRAPH_MAX_EDGES];
    uint32_t node_count;
    uint32_t port_count;
    uint32_t edge_count;
} MfNodeGraph;

void     mf_graph_init(MfNodeGraph *g);
int32_t  mf_graph_add_node(MfNodeGraph *g, float x, float y, float w, float h, uint32_t user_tag);
bool     mf_graph_remove_node(MfNodeGraph *g, uint32_t node_id);
int32_t  mf_graph_add_port(MfNodeGraph *g, uint32_t node_id, uint32_t dir, uint32_t type_id,
                           float local_x, float local_y);
/* Cycle-checked & type-checked directed edge connection (OUTPUT -> INPUT). Returns edge id or -1. */
int32_t  mf_graph_connect(MfNodeGraph *g, uint32_t from_port, uint32_t to_port);
bool     mf_graph_disconnect(MfNodeGraph *g, uint32_t edge_id);
/* Zero-alloc Kahn topological sort. Writes live node IDs into `out_node_ids`, returns count. */
uint32_t mf_graph_topo_sort(const MfNodeGraph *g, uint32_t *out_node_ids, uint32_t max_out);
/* Samples a smooth cubic Bezier wire from (x0,y0) to (x1,y1). Returns sample count written. */
uint32_t mf_graph_sample_wire(float x0, float y0, float x1, float y1, float curvature,
                              MfChartPoint *out_points, uint32_t sample_count);
/* Hit-tests ports within `radius` (world space). Returns port id or -1. */
int32_t  mf_graph_hit_port(const MfNodeGraph *g, float px, float py, float radius);
/* Hit-tests nodes (topmost / highest id wins). Returns node id or -1. */
int32_t  mf_graph_hit_node(const MfNodeGraph *g, float px, float py);
/* Returns exact sizeof(MfNodeGraph) from Zig side for C-ABI verification. */
size_t   mf_graph_struct_size(void);

/* Ergonomic inline C helpers (zero ABI impact) */
static inline bool mf_ohlc_is_bullish(const MfOhlcBar *bar) {
    return bar != NULL && bar->close >= bar->open;
}

static inline bool mf_graph_port_world_pos(const MfNodeGraph *g, uint32_t port_id, float *out_x, float *out_y) {
    if (!g || port_id >= MF_GRAPH_MAX_PORTS) return false;
    const MfGraphPort *p = &g->ports[port_id];
    if (!p->alive || p->node_id >= MF_GRAPH_MAX_NODES) return false;
    const MfGraphNode *n = &g->nodes[p->node_id];
    if (!n->alive) return false;
    if (out_x) *out_x = n->x + p->local_x;
    if (out_y) *out_y = n->y + p->local_y;
    return true;
}

#ifdef __cplusplus
}
#endif

#endif /* MF_CHARTS_H */
