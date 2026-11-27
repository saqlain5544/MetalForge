#ifndef MF_DOM_TOOLS_H
#define MF_DOM_TOOLS_H

/* =========================================================================
 * MetalForge Unified DOM Subsystems & Tools API (mf_dom_*)
 *
 * Exposes every MetalForge subsystem and interactive tool under one cohesive
 * `mf_dom_*` namespace so complete native apps (spatial indexing, physics,
 * particles/ripples/shake, GPU drawing canvas, node-graphs, gap-buffer code
 * editor, SVG, charts/FFT, reactive signals, real-time audio DSP, perceptual
 * OKLCH colors & themes, chord keymaps, virtual lists, frame profiler,
 * crash-proof safety auditor, memory pools, lock-free concurrency/radix/scan,
 * NEON SIMD, computational geometry, math/stats, UTF-8 BiDi/clusters, and
 * macOS platform integration) can be built purely through `mf_dom_*`.
 *
 * Design guarantees:
 *   - ZERO symbol collisions with `include/mf_dom.h`
 *   - ZERO per-frame heap allocations on hot paths
 *   - All heap-managed tool factories track allocations in `mf_mem_budget`
 *   - NaN/Inf/NULL-proof across every bridge and inline facade
 *   - Pure C11, C++17, and Objective-C `-Wall -Wextra -Werror` clean
 *   - macOS AppKit / CoreAudio wrappers (`mf_dom_platform_*`, `mf_dom_audio_init`
 *     / `mf_dom_audio_shutdown`) are `static inline` so pure-C binaries link
 *     cleanly against `libmetalforge_zig.a` without Cocoa/AudioToolbox unless
 *     those platform functions are called.
 * ========================================================================= */

#include "mf_version.h"
#include "mf_dom.h"
#include "mf_audio.h"
#include "mf_canvas.h"
#include "mf_svg.h"
#include "mf_charts.h"
#include "mf_text_buffer.h"
#include "mf_oklch.h"
#include "mf_style.h"
#include "mf_geom.h"
#include "mf_anim.h"
#include "mf_layout.h"
#include "mf_reactive.h"
#include "mf_telemetry.h"
#include "mf_memory.h"
#include "mf_concurrent.h"
#include "mf_simd.h"
#include "mf_utf8.h"
#include "mf_math.h"
#include "mf_platform.h"

#include <math.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * 0. Tool Attachment Kinds & Type-Safe Destructors (for mf_dom_set_node_data)
 * ========================================================================= */

typedef enum {
    MF_DOM_TOOL_KIND_NONE      = 0,
    MF_DOM_TOOL_KIND_CANVAS    = 1,
    MF_DOM_TOOL_KIND_GRAPH     = 2,
    MF_DOM_TOOL_KIND_EDITOR    = 3,
    MF_DOM_TOOL_KIND_SVG       = 4,
    MF_DOM_TOOL_KIND_XPBD      = 5,
    MF_DOM_TOOL_KIND_PARTICLES = 6,
    MF_DOM_TOOL_KIND_RIPPLES   = 7,
    MF_DOM_TOOL_KIND_SIGNALS   = 8,
    MF_DOM_TOOL_KIND_BVH       = 9
} MfDomToolKind;

/* ISO-C/C++ UB-free `void (*)(void *)` destructors matching `MfDomNodeDataDtorFn`. */
void mf_dom_bvh_dtor(void *ptr);
void mf_dom_xpbd_dtor(void *ptr);
void mf_dom_particles_dtor(void *ptr);
void mf_dom_ripples_dtor(void *ptr);
void mf_dom_canvas_dtor(void *ptr);
void mf_dom_graph_dtor(void *ptr);
void mf_dom_editor_dtor(void *ptr);
void mf_dom_svg_doc_dtor(void *ptr);
void mf_dom_signal_store_dtor(void *ptr);

/* =========================================================================
 * 1. DOM Spatial Index (2D BVH Built Directly From Live Visible DOM Nodes)
 * ========================================================================= */

/* Heap-allocates a zero-leak budget-tracked 2D BVH (or stack-allocate `MfBvh2D`). */
MfBvh2D *mf_dom_bvh_create(void);
void     mf_dom_bvh_destroy(MfBvh2D *bvh);

/* Builds an `MfBvh2D` directly from live visible DOM node `border_box` rects,
 * storing each element's `dom_node_id` as the BVH item ID. Skips `display: none`
 * subtrees and invisible/zero-area nodes. Returns count of DOM nodes indexed. */
uint32_t mf_dom_bvh_build_from_dom(const MfDom *dom, MfBvh2D *bvh);

/* Variant indexing transformed `visual_aabb` bounds (ideal after XPBD/CSS transforms). */
uint32_t mf_dom_bvh_build_from_dom_visual(const MfDom *dom, MfBvh2D *bvh);

static inline void mf_dom_bvh_build(MfBvh2D *bvh, const MfRect *item_bounds,
                                    const uint32_t *item_ids, uint32_t count) {
    mf_bvh_build(bvh, item_bounds, item_ids, count);
}

static inline uint32_t mf_dom_bvh_query_rect(const MfBvh2D *bvh, MfRect query_rect,
                                             uint32_t *out_ids, uint32_t max_out) {
    return mf_bvh_query_rect(bvh, query_rect, out_ids, max_out);
}

static inline bool mf_dom_bvh_raycast(const MfBvh2D *bvh, float ox, float oy,
                                      float dx, float dy, float max_t,
                                      uint32_t *out_hit_id, float *out_t) {
    return mf_bvh_raycast(bvh, ox, oy, dx, dy, max_t, out_hit_id, out_t);
}

static inline uint32_t mf_dom_bvh_item_count(const MfBvh2D *bvh) {
    return bvh ? bvh->item_count : 0u;
}

/* =========================================================================
 * 2. DOM Physics & Effects Bridges (XPBD, Particles, Ripples, Shake)
 * ========================================================================= */

/* Budget-tracked heap XPBD world lifecycle & DOM node synchronization. */
MfXpbdWorld *mf_dom_xpbd_create(float gravity_x, float gravity_y, float damping);
void         mf_dom_xpbd_destroy(MfXpbdWorld *world);

/* Resets the world into a distance-constrained elastic chain of `count` bodies
 * starting at `(start_x, start_y)` separated by `spacing`. Preserves gravity/bounds.
 * Returns particle count created. */
uint32_t mf_dom_xpbd_reset_chain(MfXpbdWorld *world, float start_x, float start_y,
                                 float spacing, uint32_t count, float mass,
                                 float radius, float compliance, bool pin_first);

void mf_dom_xpbd_impulse(MfXpbdWorld *world, uint32_t idx, float ix, float iy);
void mf_dom_xpbd_step(MfXpbdWorld *world, float dt, uint32_t substeps);

/* Applies live XPBD particle positions directly to DOM nodes via inline
 * `transform: translate((origin_x + p.x)px, (origin_y + p.y)px);` without
 * clobbering other inline CSS properties. Returns count of DOM nodes updated. */
uint32_t mf_dom_xpbd_sync_nodes(MfDom *dom, const MfXpbdWorld *world,
                                const uint32_t *node_ids, uint32_t count,
                                float origin_x, float origin_y);

static inline int32_t mf_dom_xpbd_add_particle(MfXpbdWorld *world, float x, float y,
                                               float mass, float radius) {
    return mf_xpbd_add_particle(world, x, y, mass, radius);
}

static inline int32_t mf_dom_xpbd_add_constraint(MfXpbdWorld *world, uint32_t a, uint32_t b,
                                                 float rest_len, float compliance) {
    return mf_xpbd_add_distance_constraint(world, a, b, rest_len, compliance);
}

static inline void mf_dom_xpbd_set_bounds(MfXpbdWorld *world, MfRect bounds, float restitution) {
    mf_xpbd_set_bounds(world, bounds, restitution);
}

static inline void mf_dom_xpbd_pin(MfXpbdWorld *world, uint32_t idx, bool pinned, float x, float y) {
    mf_xpbd_pin(world, idx, pinned, x, y);
}

/* Budget-tracked GPU particle / sparkle / confetti pool */
MfParticlePool *mf_dom_particles_create(uint32_t seed);
void            mf_dom_particles_destroy(MfParticlePool *pool);
void            mf_dom_particles_burst(MfParticlePool *pool, float x, float y, int count,
                                       float speed_min, float speed_max, float size_px,
                                       float lifetime, float gravity,
                                       float r, float g, float b);
void            mf_dom_particles_confetti(MfParticlePool *pool, float x, float y, int count);
bool            mf_dom_particles_step(MfParticlePool *pool, float dt);
uint32_t        mf_dom_particles_active_count(const MfParticlePool *pool);

/* Budget-tracked ripple ring pool */
MfRipplePool *mf_dom_ripples_create(void);
void          mf_dom_ripples_destroy(MfRipplePool *pool);
void          mf_dom_ripples_spawn(MfRipplePool *pool, float x, float y,
                                   float max_radius, float duration,
                                   float r, float g, float b, float a);
bool          mf_dom_ripples_step(MfRipplePool *pool, float dt);
uint32_t      mf_dom_ripples_active_count(const MfRipplePool *pool);

/* Micro-shake / trauma impulse & direct DOM node shake bridge */
void mf_dom_shake_trigger(MfShake *sh, float amount, float freq_hz, float decay_rate);
bool mf_dom_shake_step(MfShake *sh, float dt);
bool mf_dom_shake_apply_node(MfDom *dom, uint32_t node_id, MfShake *sh, float dt);

/* =========================================================================
 * 3. DOM Tool Lifecycle & Factories (for <mf-*> Native Elements)
 * ========================================================================= */

/* --- 3a. GPU Drawing Canvas (<mf-canvas>) --- */
MfCanvas *mf_dom_canvas_create(void);
void      mf_dom_canvas_destroy(MfCanvas *canvas);
bool      mf_dom_canvas_set_tool(MfCanvas *canvas, MfCanvasTool tool);
bool      mf_dom_canvas_set_color(MfCanvas *canvas, float r, float g, float b, float a);
bool      mf_dom_canvas_set_brush_size(MfCanvas *canvas, float size);
bool      mf_dom_canvas_stroke_begin(MfCanvas *canvas, float world_x, float world_y, float pressure);
bool      mf_dom_canvas_undo(MfCanvas *canvas);
bool      mf_dom_canvas_redo(MfCanvas *canvas);
bool      mf_dom_canvas_export_svg(const MfCanvas *canvas, char *out_buf, size_t cap, size_t *out_len);

static inline bool mf_dom_canvas_stroke_point(MfCanvas *canvas, float world_x, float world_y,
                                              float pressure, bool constrain_shift) {
    return mf_canvas_stroke_point(canvas, world_x, world_y, pressure, constrain_shift);
}

static inline bool mf_dom_canvas_stroke_end(MfCanvas *canvas) {
    return mf_canvas_stroke_end(canvas);
}

static inline void mf_dom_canvas_clear(MfCanvas *canvas) {
    mf_canvas_clear(canvas);
}

static inline void mf_dom_canvas_seed_demo(MfCanvas *canvas) {
    mf_canvas_seed_demo(canvas);
}

static inline uint32_t mf_dom_canvas_stroke_count(const MfCanvas *canvas) {
    return mf_canvas_stroke_count(canvas);
}

static inline void mf_dom_canvas_zoom_at(MfCanvas *canvas, float sx, float sy,
                                         float vp_x, float vp_y, float vp_w, float vp_h,
                                         float zoom_factor) {
    mf_canvas_zoom_at(canvas, sx, sy, vp_x, vp_y, vp_w, vp_h, zoom_factor);
}

static inline void mf_dom_canvas_pan_by(MfCanvas *canvas, float dx, float dy) {
    mf_canvas_pan_by(canvas, dx, dy);
}

static inline void mf_dom_canvas_reset_view(MfCanvas *canvas) {
    mf_canvas_reset_view(canvas);
}

static inline bool mf_dom_canvas_tessellate_visible(const MfCanvas *canvas,
                                                    float vp_x, float vp_y, float vp_w, float vp_h,
                                                    MfCanvasVert *out_verts, uint32_t max_verts,
                                                    uint32_t *out_indices, uint32_t max_indices,
                                                    uint32_t *out_vert_count,
                                                    uint32_t *out_index_count,
                                                    uint32_t *out_culled_strokes) {
    return mf_canvas_tessellate_visible(canvas, vp_x, vp_y, vp_w, vp_h,
                                        out_verts, max_verts, out_indices, max_indices,
                                        out_vert_count, out_index_count, out_culled_strokes);
}

/* --- 3b. Interactive Node-Graph (<mf-node-graph>) --- */
MfNodeGraph *mf_dom_graph_create(void);
void         mf_dom_graph_destroy(MfNodeGraph *g);
int32_t      mf_dom_graph_add_node(MfNodeGraph *g, float x, float y, float w, float h, uint32_t user_tag);
int32_t      mf_dom_graph_add_port(MfNodeGraph *g, uint32_t node_id, MfPortDir dir, uint32_t type_id,
                                   float local_x, float local_y);
int32_t      mf_dom_graph_add_edge(MfNodeGraph *g, uint32_t from_port, uint32_t to_port);
bool         mf_dom_graph_remove_edge(MfNodeGraph *g, uint32_t edge_id);
bool         mf_dom_graph_remove_node(MfNodeGraph *g, uint32_t node_id);

static inline uint32_t mf_dom_graph_topo_sort(const MfNodeGraph *g, uint32_t *out_node_ids, uint32_t max_out) {
    return mf_graph_topo_sort(g, out_node_ids, max_out);
}

static inline uint32_t mf_dom_graph_sample_wire(float x0, float y0, float x1, float y1,
                                                float curvature, MfChartPoint *out_points,
                                                uint32_t sample_count) {
    return mf_graph_sample_wire(x0, y0, x1, y1, curvature, out_points, sample_count);
}

static inline int32_t mf_dom_graph_hit_node(const MfNodeGraph *g, float px, float py) {
    return mf_graph_hit_node(g, px, py);
}

static inline int32_t mf_dom_graph_hit_port(const MfNodeGraph *g, float px, float py, float radius) {
    return mf_graph_hit_port(g, px, py, radius);
}

/* --- 3c. Gap-Buffer Code Editor & Syntax Highlighter (<mf-code-editor>) --- */
MfTextBuffer *mf_dom_editor_create(size_t capacity_bytes);
void          mf_dom_editor_destroy(MfTextBuffer *buf);
bool          mf_dom_editor_set_text(MfTextBuffer *buf, const char *utf8, size_t len);
size_t        mf_dom_editor_get_text(const MfTextBuffer *buf, char *out_buf, size_t out_cap);
bool          mf_dom_editor_insert(MfTextBuffer *buf, const char *utf8, size_t len);
bool          mf_dom_editor_delete_range(MfTextBuffer *buf, size_t start_byte, size_t len_bytes);
bool          mf_dom_editor_undo(MfTextBuffer *buf);
bool          mf_dom_editor_redo(MfTextBuffer *buf);
uint32_t      mf_dom_editor_tokenize_line(MfSyntaxLang lang, const char *line_utf8, size_t line_len,
                                          bool in_block_comment, MfSyntaxToken *out_tokens,
                                          uint32_t max_tokens, bool *out_block_comment);
bool          mf_dom_editor_find(const MfTextBuffer *buf, const char *needle, size_t needle_len,
                                 size_t start_byte, bool case_sensitive, size_t *out_match_byte);

static inline bool mf_dom_editor_set_text_cstr(MfTextBuffer *buf, const char *cstr) {
    return mf_dom_editor_set_text(buf, cstr ? cstr : "", mf_css_cstr_len_(cstr));
}

static inline bool mf_dom_editor_insert_cstr(MfTextBuffer *buf, const char *cstr) {
    return mf_dom_editor_insert(buf, cstr ? cstr : "", mf_css_cstr_len_(cstr));
}

static inline size_t mf_dom_editor_len(const MfTextBuffer *buf) {
    return mf_textbuf_len(buf);
}

static inline uint32_t mf_dom_editor_line_count(MfTextBuffer *buf) {
    return mf_textbuf_line_count(buf);
}

static inline void mf_dom_editor_set_cursor(MfTextBuffer *buf, size_t byte_offset, bool extend_selection) {
    mf_textbuf_set_cursor(buf, byte_offset, extend_selection);
}

static inline void mf_dom_editor_navigate(MfTextBuffer *buf, MfNavAction action, bool extend_selection) {
    mf_textbuf_navigate(buf, action, extend_selection);
}

static inline MfTextBufferState mf_dom_editor_state(MfTextBuffer *buf) {
    return mf_textbuf_state(buf);
}

/* --- 3d. SVG Document, Path, Icon Lookup & Tessellator (<mf-svg>) --- */
MfSvgDoc *mf_dom_svg_doc_create(void);
void      mf_dom_svg_doc_destroy(MfSvgDoc *doc);
bool      mf_dom_svg_parse_doc(const char *xml, size_t xml_len, MfSvgDoc *out_doc);

static inline bool mf_dom_svg_parse_doc_cstr(const char *xml, MfSvgDoc *out_doc) {
    return mf_dom_svg_parse_doc(xml ? xml : "", mf_css_cstr_len_(xml), out_doc);
}

MfSvgPathResult mf_dom_svg_parse_path(const char *d, size_t d_len, float tolerance,
                                      MfSvgPoint *out_verts, uint32_t max_verts,
                                      MfSvgSubpath *out_subpaths, uint32_t max_subpaths);

/* Case-insensitive icon name lookup (supports '-' or '_'; returns MfIconId 0..31 or -1). */
int32_t mf_dom_svg_icon_id(const char *name);

MfSvgStrokeResult mf_dom_svg_tessellate(const MfSvgPoint *verts, uint32_t vert_count,
                                        bool closed, float stroke_width,
                                        uint32_t join_style, uint32_t cap_style,
                                        float miter_limit, float aa_feather,
                                        MfSvgStrokeVertex *out_verts, uint32_t max_verts,
                                        uint32_t *out_indices, uint32_t max_indices);

static inline const char *mf_dom_svg_builtin_icon(uint32_t icon_id) {
    return mf_svg_builtin_icon(icon_id);
}

static inline uint32_t mf_dom_svg_triangulate(const MfSvgPoint *verts, uint32_t vert_count,
                                              uint32_t *out_indices, uint32_t max_indices) {
    return mf_svg_triangulate(verts, vert_count, out_indices, max_indices);
}

static inline MfSvgPathResult mf_dom_svg_shape_flatten(const MfSvgDoc *doc, uint32_t shape_idx,
                                                       float tolerance, MfSvgPoint *out_verts,
                                                       uint32_t max_verts,
                                                       MfSvgSubpath *out_subpaths,
                                                       uint32_t max_subpaths) {
    return mf_svg_shape_flatten(doc, shape_idx, tolerance, out_verts, max_verts, out_subpaths, max_subpaths);
}

/* --- 3e. Charts, LTTB Downsampling & Radix-2 Real FFT (<mf-chart>) --- */
uint32_t    mf_dom_chart_lttb(const float *in_x, const float *in_y, uint32_t in_count,
                              uint32_t target_count, MfChartPoint *out_points);
uint32_t    mf_dom_chart_fft(const float *samples, uint32_t n, bool apply_hann_window,
                             float *out_linear, float *out_db);
MfNiceTicks mf_dom_chart_nice_ticks(float min_val, float max_val, uint32_t desired_ticks);
MfChartHit  mf_dom_chart_hit_series(const MfChartPoint *points, uint32_t count,
                                    float query_x, float query_y, float max_dist);

static inline uint32_t mf_dom_chart_donut_slices(const float *values, uint32_t count,
                                                 float start_angle_rad, float pad_angle_rad,
                                                 float cx, float cy, float label_radius,
                                                 MfDonutSlice *out_slices, uint32_t max_slices) {
    return mf_chart_donut_slices(values, count, start_angle_rad, pad_angle_rad,
                                 cx, cy, label_radius, out_slices, max_slices);
}

static inline MfOhlcBounds mf_dom_chart_ohlc_bounds(const MfOhlcBar *bars, uint32_t count) {
    return mf_chart_ohlc_bounds(bars, count);
}

/* --- 3f. Reactive Signal Store (for mf_dom_bind_signal_* / mf_dom_sync_signals) --- */
MfSignalStore *mf_dom_signal_store_create(void);
void           mf_dom_signal_store_destroy(MfSignalStore *store);
MfSignalId     mf_dom_signal_create_f32(MfSignalStore *store, float initial);
bool           mf_dom_signal_set_f32(MfSignalStore *store, MfSignalId id, float v);
float          mf_dom_signal_get_f32(const MfSignalStore *store, MfSignalId id, float fallback);
uint32_t       mf_dom_signal_flush(MfSignalStore *store);

/* Ergonomic `mf_dom_signal_store_*` aliases & typed signal helpers */
static inline MfSignalId mf_dom_signal_store_create_f32(MfSignalStore *store, float initial) {
    return mf_dom_signal_create_f32(store, initial);
}

static inline bool mf_dom_signal_store_set_f32(MfSignalStore *store, MfSignalId id, float v) {
    return mf_dom_signal_set_f32(store, id, v);
}

static inline float mf_dom_signal_store_get_f32(const MfSignalStore *store, MfSignalId id, float fallback) {
    return mf_dom_signal_get_f32(store, id, fallback);
}

static inline uint32_t mf_dom_signal_store_flush(MfSignalStore *store) {
    return mf_dom_signal_flush(store);
}

static inline MfSignalId mf_dom_signal_create_i64(MfSignalStore *store, int64_t initial) {
    return mf_signal_create_i64(store, initial);
}

static inline bool mf_dom_signal_set_i64(MfSignalStore *store, MfSignalId id, int64_t v) {
    return mf_signal_set_i64(store, id, v);
}

static inline int64_t mf_dom_signal_get_i64(const MfSignalStore *store, MfSignalId id, int64_t fallback) {
    return mf_signal_get_i64(store, id, fallback);
}

static inline MfSignalId mf_dom_signal_create_bool(MfSignalStore *store, bool initial) {
    return mf_signal_create_bool(store, initial);
}

static inline bool mf_dom_signal_set_bool(MfSignalStore *store, MfSignalId id, bool v) {
    return mf_signal_set_bool(store, id, v);
}

static inline bool mf_dom_signal_get_bool(const MfSignalStore *store, MfSignalId id, bool fallback) {
    return mf_signal_get_bool(store, id, fallback);
}

static inline MfSignalId mf_dom_signal_create_computed(MfSignalStore *store, MfSignalComputeFn fn, void *ctx) {
    return mf_signal_create_computed(store, fn, ctx);
}

static inline bool mf_dom_signal_add_dep(MfSignalStore *store, MfSignalId derived_id, MfSignalId source_id) {
    return mf_signal_add_dep(store, derived_id, source_id);
}

static inline uint32_t mf_dom_signal_subscribe(MfSignalStore *store, MfSignalId id,
                                               MfSignalObserverFn cb, void *ctx) {
    return mf_signal_subscribe(store, id, cb, ctx);
}

static inline bool mf_dom_signal_unsubscribe(MfSignalStore *store, uint32_t observer_handle) {
    return mf_signal_unsubscribe(store, observer_handle);
}

static inline bool mf_dom_signal_destroy(MfSignalStore *store, MfSignalId id) {
    return mf_signal_destroy(store, id);
}

/* =========================================================================
 * 4. DOM Audio DSP, Instruments, FX Rack, SampleBank & Live Spectrum Facade
 * ========================================================================= */

/* Computes a Hann-windowed Radix-2 Real FFT spectrum directly from the live
 * lock-free audio oscilloscope ring (`fft_size` in {64, 128, 256}; 0 => 256).
 * Returns output bin count (`fft_size / 2 + 1`), or 0 on invalid size. */
uint32_t mf_dom_audio_get_spectrum(float *out_linear, float *out_db, uint32_t fft_size);

/* Note: init/shutdown live in `src/mf_audio_mac.c` (AudioToolbox). Kept inline
 * so pure-C binaries link without CoreAudio unless explicitly calling them. */
static inline bool mf_dom_audio_init(void) {
    return mf_audio_init();
}

static inline void mf_dom_audio_shutdown(void) {
    mf_audio_shutdown();
}

static inline void mf_dom_audio_play_tone(float freq_start, float freq_end, float duration_sec,
                                          float gain, float stereo_pan, float delay_sec) {
    mf_audio_play_tone(freq_start, freq_end, duration_sec, gain, stereo_pan, delay_sec);
}

static inline void mf_dom_audio_play_pluck(float midi_note, float damping, float brightness,
                                           float pan, float gain) {
    mf_audio_play_pluck(midi_note, damping, brightness, pan, gain);
}

static inline void mf_dom_audio_play_fm(float midi_note, float mod_ratio, float mod_index,
                                        float decay_s, float pan, float gain) {
    mf_audio_play_fm(midi_note, mod_ratio, mod_index, decay_s, pan, gain);
}

static inline void mf_dom_audio_play_pad(float midi_note, float detune_cents, float cutoff_hz,
                                         float attack_s, float release_s, float pan, float gain) {
    mf_audio_play_pad(midi_note, detune_cents, cutoff_hz, attack_s, release_s, pan, gain);
}

static inline void mf_dom_audio_play_sfx(MfSfxPreset preset, float pitch_scale, float stereo_pan) {
    mf_audio_play(preset, pitch_scale, stereo_pan);
}

static inline void mf_dom_audio_play_note(int midi_note, MfWaveKind wave,
                                          float attack_sec, float decay_sec,
                                          float sustain_level, float release_sec,
                                          float hold_sec, float gain,
                                          float stereo_pan, float cutoff_hz) {
    mf_audio_play_note(midi_note, wave, attack_sec, decay_sec, sustain_level,
                       release_sec, hold_sec, gain, stereo_pan, cutoff_hz);
}

static inline void mf_dom_audio_set_eq(float low_db, float mid_db, float high_db) {
    mf_audio_set_eq(low_db, mid_db, high_db);
}

static inline void mf_dom_audio_set_reverb(float room_size, float damping, float wet) {
    mf_audio_set_reverb(room_size, damping, wet);
}

static inline void mf_dom_audio_set_delay(float delay_ms, float feedback, float wet) {
    mf_audio_set_delay(delay_ms, feedback, wet);
}

static inline void mf_dom_audio_set_compressor(float threshold_db, float ratio, float attack_ms,
                                               float release_ms, float makeup_db) {
    mf_audio_set_compressor(threshold_db, ratio, attack_ms, release_ms, makeup_db);
}

static inline void mf_dom_audio_set_bus_gain(MfAudioBus bus, float gain, float pan, bool mute) {
    mf_audio_bus_set(bus, gain, pan, mute);
}

static inline void mf_dom_audio_bus_meter(MfAudioBus bus, float *out_peak_l, float *out_peak_r,
                                          float *out_rms_l, float *out_rms_r) {
    mf_audio_bus_meter(bus, out_peak_l, out_peak_r, out_rms_l, out_rms_r);
}

static inline void mf_dom_audio_set_master_gain(float gain_0_to_1) {
    mf_audio_set_master_gain(gain_0_to_1);
}

static inline void mf_dom_audio_set_muted(bool muted) {
    mf_audio_set_muted(muted);
}

static inline bool mf_dom_audio_is_muted(void) {
    return mf_audio_is_muted();
}

static inline MfSampleHandle mf_dom_audio_load_wav(const uint8_t *wav_bytes, size_t wav_len) {
    return mf_audio_sample_load_wav(wav_bytes, wav_len);
}

static inline void mf_dom_audio_play_sample(MfSampleHandle h, MfAudioBus bus, float gain,
                                            float pan, float rate, bool loop) {
    mf_audio_sample_play(h, bus, gain, pan, rate, loop);
}

/* Stops all voices playing sample `h` and reclaims its generational slot. */
static inline void mf_dom_audio_stop_sample(MfSampleHandle h) {
    mf_audio_sample_release(h);
}

static inline bool mf_dom_audio_sample_is_valid(MfSampleHandle h) {
    return mf_audio_sample_is_valid(h);
}

static inline uint32_t mf_dom_audio_get_scope(float *out_samples, uint32_t max_n,
                                              float *out_peak_l, float *out_peak_r) {
    return mf_audio_read_scope(out_samples, max_n, out_peak_l, out_peak_r);
}

static inline uint32_t mf_dom_audio_sample_pool_free_frames(void) {
    return mf_audio_sample_pool_free_frames();
}

static inline bool mf_dom_audio_generate_demo_wav(uint8_t *out_buf, size_t cap, size_t *out_len) {
    return mf_audio_generate_demo_wav(out_buf, cap, out_len);
}

static inline void mf_dom_audio_render_offline(float *out_l, float *out_r, uint32_t frames) {
    mf_audio_render_offline(out_l, out_r, frames);
}

static inline void mf_dom_audio_reset_voices(void) {
    mf_audio_reset_voices();
}

/* =========================================================================
 * 5. Perceptual OKLCH Color & Universal Any-Style Theme Spec Facades
 * ========================================================================= */

static inline MfColor4 mf_dom_oklch_to_srgb(MfOklch oklch) {
    return mf_oklch_to_srgb(oklch);
}

static inline MfColor4 mf_dom_oklch_to_linear_srgb(MfOklch oklch) {
    return mf_oklch_to_linear_srgb(oklch);
}

static inline MfOklch mf_dom_oklch_from_srgb(MfColor4 srgb) {
    return mf_srgb_to_oklch(srgb);
}

static inline MfOklch mf_dom_oklch_gamut_clip(MfOklch oklch) {
    return mf_oklch_gamut_clip(oklch);
}

static inline MfColor4 mf_dom_oklch_mix(MfColor4 a, MfColor4 b, float t) {
    return mf_color_oklch_lerp(a, b, t);
}

static inline MfOklch mf_dom_oklch_lerp(MfOklch a, MfOklch b, float t, MfHueInterp mode) {
    return mf_oklch_lerp(a, b, t, mode);
}

static inline float mf_dom_oklch_contrast_apca(MfColor4 text, MfColor4 bg) {
    return mf_oklch_contrast_apca(text, bg);
}

static inline float mf_dom_oklch_contrast_wcag(MfColor4 fg, MfColor4 bg) {
    return mf_oklch_contrast_wcag(fg, bg);
}

static inline MfOklch mf_dom_oklch_ensure_contrast(MfOklch fg, MfColor4 bg, float min_wcag_ratio) {
    return mf_oklch_ensure_contrast(fg, bg, min_wcag_ratio);
}

static inline void mf_dom_oklch_tonal_ramp(float hue_deg, float chroma, MfColor4 out_11[11]) {
    mf_oklch_tonal_ramp(hue_deg, chroma, out_11);
}

static inline MfOklchPalette mf_dom_oklch_palette_from_seed(float hue_deg, float chroma, bool dark) {
    return mf_oklch_palette_from_seed(hue_deg, chroma, dark);
}

static inline MfThemeSpec mf_dom_style_preset_spec(MfStylePresetId preset_id) {
    return mf_style_preset((uint32_t)preset_id);
}

static inline MfThemeSpec mf_dom_style_from_oklch_seed(float hue_deg, float chroma,
                                                       bool dark, MfStylePresetId base_structure) {
    return mf_style_from_oklch_seed(hue_deg, chroma, dark, base_structure);
}

static inline MfThemeSpec mf_dom_style_lerp(const MfThemeSpec *a, const MfThemeSpec *b, float t) {
    return mf_style_lerp(a, b, t);
}

static inline float mf_dom_style_contrast_ratio(MfColor4 fg, MfColor4 bg) {
    return mf_style_contrast_ratio(fg, bg);
}

/* =========================================================================
 * 6. Context-Scoped Hierarchical Chord Keymap Facade
 * ========================================================================= */

static inline void mf_dom_keymap_init(MfKeymap *km) {
    mf_keymap_init(km);
}

static inline bool mf_dom_keymap_bind_single(MfKeymap *km, const char *context,
                                             MfKeyStroke stroke, uint32_t action_id,
                                             const char *label) {
    return mf_keymap_bind_single(km, context, stroke, action_id, label);
}

static inline bool mf_dom_keymap_bind_chord(MfKeymap *km, const char *context,
                                            MfKeyStroke first, MfKeyStroke second,
                                            uint32_t action_id, const char *label) {
    return mf_keymap_bind_chord(km, context, first, second, action_id, label);
}

static inline MfKeymapDispatchResult mf_dom_keymap_dispatch(MfKeymap *km,
                                                            const char *active_context,
                                                            MfKeyStroke stroke,
                                                            uint64_t now_ms,
                                                            uint32_t *out_action_id) {
    return mf_keymap_dispatch(km, active_context, stroke, now_ms, out_action_id);
}

static inline void mf_dom_keymap_set_timeout(MfKeymap *km, uint64_t timeout_ms) {
    mf_keymap_set_timeout(km, timeout_ms);
}

static inline uint32_t mf_dom_keymap_unbind(MfKeymap *km, uint32_t action_id) {
    return mf_keymap_unbind(km, action_id);
}

static inline void mf_dom_keymap_cancel_pending(MfKeymap *km) {
    mf_keymap_cancel_pending(km);
}

static inline bool mf_dom_keymap_is_pending(const MfKeymap *km, uint64_t now_ms) {
    return mf_keymap_is_pending(km, now_ms);
}

static inline size_t mf_dom_keymap_format_chord(MfKeyStroke first, MfKeyStroke second,
                                                bool has_second, char *out_buf, size_t cap) {
    return mf_keymap_format_chord(first, second, has_second, out_buf, cap);
}

/* =========================================================================
 * 7. Virtual List & Split-Pane Layout Facades
 * ========================================================================= */

static inline MfVirtualRange mf_dom_vlist_visible_range(float viewport_h, float scroll_y,
                                                        float row_h, uint32_t total_count,
                                                        uint32_t overscan) {
    return mf_layout_virtual_range(viewport_h, scroll_y, row_h, total_count, overscan);
}

/* Overflow-safe O(1) row rect inside a virtualized list viewport. */
static inline MfRect mf_dom_vlist_row_rect(MfRect viewport, float scroll_y,
                                           float row_h, uint32_t row_idx) {
    MfRect zero = { 0.0f, 0.0f, 0.0f, 0.0f };
    if (!isfinite(viewport.x) || !isfinite(viewport.y) ||
        !isfinite(viewport.w) || !isfinite(viewport.h) ||
        !isfinite(scroll_y) || !isfinite(row_h) ||
        viewport.w <= 0.0f || row_h <= 0.0f) {
        return zero;
    }
    double y = (double)viewport.y + ((double)row_idx * (double)row_h - (double)scroll_y);
    if (!isfinite(y)) return zero;
    MfRect r = { viewport.x, (float)y, viewport.w, row_h };
    return r;
}

static inline MfSplitPaneResult mf_dom_layout_split_pane(MfRect outer, float ratio,
                                                         float min_a, float min_b,
                                                         float divider_thickness, bool horizontal) {
    return mf_layout_split_pane(outer, ratio, min_a, min_b, divider_thickness, horizontal);
}

/* =========================================================================
 * 8. Frame Profiler & Crash-Proof Safety Auditor Facades
 * ========================================================================= */

static inline uint64_t mf_dom_time_now_ns(void) {
    return mf_time_now_ns();
}

static inline void mf_dom_profiler_init(MfFrameProfiler *p) {
    mf_profiler_init(p);
}

static inline void mf_dom_profiler_reset(MfFrameProfiler *p) {
    mf_profiler_reset(p);
}

static inline void mf_dom_profiler_begin_frame(MfFrameProfiler *p) {
    mf_profiler_begin_frame(p);
}

static inline float mf_dom_profiler_end_frame(MfFrameProfiler *p) {
    return mf_profiler_end_frame(p);
}

static inline void mf_dom_profiler_record_frame_ms(MfFrameProfiler *p, float ms) {
    mf_profiler_record_frame_ms(p, ms);
}

static inline int32_t mf_dom_profiler_begin_span(MfFrameProfiler *p, const char *name) {
    return mf_profiler_begin_span(p, name);
}

static inline float mf_dom_profiler_end_span(MfFrameProfiler *p, int32_t span_idx) {
    return mf_profiler_end_span(p, span_idx);
}

static inline MfProfilerStats mf_dom_profiler_stats(const MfFrameProfiler *p) {
    return mf_profiler_stats(p);
}

static inline uint32_t mf_dom_profiler_last_span_count(const MfFrameProfiler *p) {
    return mf_profiler_last_span_count(p);
}

static inline bool mf_dom_profiler_last_span(const MfFrameProfiler *p, uint32_t idx, MfSpanRecord *out) {
    return mf_profiler_last_span(p, idx, out);
}

static inline MfSafetyStats mf_dom_safety_stats(void) {
    return mf_safety_get_stats();
}

static inline void mf_dom_safety_reset(void) {
    mf_safety_reset();
}

static inline void mf_dom_safety_set_fault_callback(MfFaultCallback cb, void *user_data) {
    mf_safety_set_fault_callback(cb, user_data);
}

static inline void mf_dom_safety_record_fault(MfSafetyFaultKind fault_kind) {
    mf_safety_record_fault((uint32_t)fault_kind);
}

static inline void mf_dom_safety_track_resource(int64_t delta) {
    mf_safety_track_resource(delta);
}

/* =========================================================================
 * 9. Memory Budget, Frame Arena, Slab Pool, SmallBlock & String Interning
 * ========================================================================= */

static inline void mf_dom_mem_budget_init(MfMemBudget *b, uint64_t limit_bytes) {
    mf_mem_budget_init(b, limit_bytes);
}

static inline bool mf_dom_mem_budget_track_alloc(MfMemBudget *b, size_t bytes) {
    return mf_mem_budget_track_alloc(b, bytes);
}

static inline bool mf_dom_mem_budget_track_free(MfMemBudget *b, size_t bytes) {
    return mf_mem_budget_track_free(b, bytes);
}

static inline MfMemBudgetStats mf_dom_mem_budget_stats(const MfMemBudget *b) {
    return mf_mem_budget_stats(b);
}

static inline bool mf_dom_mem_budget_has_leaks(const MfMemBudget *b) {
    return mf_mem_budget_has_leaks(b);
}

static inline bool mf_dom_mem_frame_arena_init(MfFrameArena *fa, size_t bytes_per_frame) {
    return mf_frame_arena_init(fa, bytes_per_frame);
}

static inline void mf_dom_mem_frame_arena_destroy(MfFrameArena *fa) {
    mf_frame_arena_destroy(fa);
}

static inline void *mf_dom_mem_frame_arena_alloc(MfFrameArena *fa, size_t size, size_t align) {
    return mf_frame_arena_alloc(fa, size, align);
}

static inline void mf_dom_mem_frame_arena_flip(MfFrameArena *fa) {
    mf_frame_arena_swap(fa);
}

static inline size_t mf_dom_mem_frame_arena_used(const MfFrameArena *fa) {
    return mf_frame_arena_used(fa);
}

static inline MfSlabPool *mf_dom_mem_slab_pool_create(size_t block_size, uint32_t capacity) {
    return mf_slab_pool_create(block_size, capacity);
}

static inline void mf_dom_mem_slab_pool_destroy(MfSlabPool *pool) {
    mf_slab_pool_destroy(pool);
}

static inline MfSlabHandle mf_dom_mem_slab_pool_alloc(MfSlabPool *pool, void **out_ptr) {
    return mf_slab_pool_alloc(pool, out_ptr);
}

static inline void *mf_dom_mem_slab_pool_get(MfSlabPool *pool, MfSlabHandle handle) {
    return mf_slab_pool_get(pool, handle);
}

static inline bool mf_dom_mem_slab_pool_free(MfSlabPool *pool, MfSlabHandle handle) {
    return mf_slab_pool_free(pool, handle);
}

static inline bool mf_dom_mem_slab_pool_verify(const MfSlabPool *pool) {
    return mf_slab_pool_verify(pool);
}

static inline MfSlabStats mf_dom_mem_slab_pool_stats(const MfSlabPool *pool) {
    return mf_slab_pool_stats(pool);
}

static inline MfSmallBlockPool *mf_dom_mem_sballoc_init(uint32_t blocks_per_class) {
    return mf_sballoc_create(blocks_per_class);
}

static inline MfSmallBlockPool *mf_dom_mem_sballoc_create(uint32_t blocks_per_class) {
    return mf_sballoc_create(blocks_per_class);
}

static inline void mf_dom_mem_sballoc_destroy(MfSmallBlockPool *pool) {
    mf_sballoc_destroy(pool);
}

static inline void *mf_dom_mem_sballoc_alloc(MfSmallBlockPool *pool, size_t size) {
    return mf_sballoc_alloc(pool, size);
}

static inline bool mf_dom_mem_sballoc_free(MfSmallBlockPool *pool, void *ptr) {
    return mf_sballoc_free(pool, ptr);
}

static inline bool mf_dom_mem_sballoc_verify(const MfSmallBlockPool *pool) {
    return mf_sballoc_verify(pool);
}

static inline MfSmallBlockStats mf_dom_mem_sballoc_stats(const MfSmallBlockPool *pool) {
    return mf_sballoc_stats(pool);
}

static inline MfStringInterner *mf_dom_mem_intern_create(size_t arena_bytes, uint32_t max_strings) {
    return mf_intern_create(arena_bytes, max_strings);
}

static inline void mf_dom_mem_intern_destroy(MfStringInterner *si) {
    mf_intern_destroy(si);
}

static inline uint32_t mf_dom_mem_intern_cstr(MfStringInterner *si, const char *cstr) {
    return mf_intern_cstr(si, cstr);
}

static inline const char *mf_dom_mem_intern_get(const MfStringInterner *si, uint32_t id, size_t *out_len) {
    return mf_intern_get(si, id, out_len);
}

static inline uint32_t mf_dom_mem_intern_count(const MfStringInterner *si) {
    return mf_intern_count(si);
}

/* =========================================================================
 * 10. Lock-Free Concurrency, Radix Sort, Exclusive Scan & JobPool Facades
 * ========================================================================= */

static inline void mf_dom_conc_radix_sort_u32_pairs(uint32_t *keys, uint32_t *payloads, size_t count,
                                                    uint32_t *scratch_keys, uint32_t *scratch_payloads) {
    mf_radix_sort_u32_pairs(keys, payloads, count, scratch_keys, scratch_payloads);
}

static inline float mf_dom_conc_scan_exclusive_f32(const float *input, float *output, size_t count) {
    return mf_scan_exclusive_f32(input, output, count);
}

static inline uint32_t mf_dom_conc_scan_exclusive_u32(const uint32_t *input, uint32_t *output, size_t count) {
    return mf_scan_exclusive_u32(input, output, count);
}

static inline MfJobPool *mf_dom_conc_job_pool_create(uint32_t num_workers) {
    return mf_jobpool_create(num_workers);
}

static inline void mf_dom_conc_job_pool_destroy(MfJobPool *pool) {
    mf_jobpool_destroy(pool);
}

static inline bool mf_dom_conc_job_pool_submit(MfJobPool *pool, MfJobFn fn, void *ctx) {
    return mf_jobpool_submit(pool, fn, ctx);
}

static inline void mf_dom_conc_job_pool_wait_idle(MfJobPool *pool) {
    mf_jobpool_wait_idle(pool);
}

static inline void mf_dom_conc_job_pool_parallel_for(MfJobPool *pool, size_t count, size_t chunk_size,
                                                     MfParallelRangeFn fn, void *ctx) {
    mf_job_pool_parallel_for(pool, count, chunk_size, fn, ctx);
}

static inline MfMpscQueue *mf_dom_conc_mpsc_create(void) {
    return mf_mpsc_create();
}

static inline void mf_dom_conc_mpsc_destroy(MfMpscQueue *q) {
    mf_mpsc_destroy(q);
}

static inline bool mf_dom_conc_mpsc_push(MfMpscQueue *q, MfMpscMsg msg) {
    return mf_mpsc_push(q, msg);
}

static inline bool mf_dom_conc_mpsc_pop(MfMpscQueue *q, MfMpscMsg *out) {
    return mf_mpsc_pop(q, out);
}

static inline size_t mf_dom_conc_mpsc_len(const MfMpscQueue *q) {
    return mf_mpsc_len(q);
}

static inline MfWorkStealingDeque *mf_dom_conc_wsdeque_init(void) {
    return mf_wsdeque_create();
}

static inline MfWorkStealingDeque *mf_dom_conc_wsdeque_create(void) {
    return mf_wsdeque_create();
}

static inline void mf_dom_conc_wsdeque_destroy(MfWorkStealingDeque *dq) {
    mf_wsdeque_destroy(dq);
}

static inline bool mf_dom_conc_wsdeque_push(MfWorkStealingDeque *dq, uint64_t item) {
    return mf_wsdeque_push(dq, item);
}

static inline bool mf_dom_conc_wsdeque_pop(MfWorkStealingDeque *dq, uint64_t *out_item) {
    return mf_wsdeque_pop(dq, out_item);
}

static inline bool mf_dom_conc_wsdeque_steal(MfWorkStealingDeque *dq, uint64_t *out_item) {
    return mf_wsdeque_steal(dq, out_item);
}

static inline size_t mf_dom_conc_wsdeque_len(const MfWorkStealingDeque *dq) {
    return mf_wsdeque_len(dq);
}

/* =========================================================================
 * 11. ARM64 NEON SIMD Facade
 * ========================================================================= */

static inline bool mf_dom_simd_is_ascii(const uint8_t *ptr, size_t len) {
    return mf_simd_is_ascii(ptr, len);
}

static inline float mf_dom_simd_dot_f32(const float *a, const float *b, size_t count) {
    return mf_simd_dot_f32(a, b, count);
}

static inline bool mf_dom_simd_minmax_f32(const float *data, size_t count,
                                          float *out_min, float *out_max) {
    return mf_simd_minmax_f32(data, count, out_min, out_max);
}

static inline size_t mf_dom_simd_cull_rects(const MfRect *rects, size_t count,
                                            MfRect clip, uint8_t *out_visible) {
    return mf_simd_cull_rects(rects, count, clip, out_visible);
}

static inline MfColor4 mf_dom_simd_color_lerp(MfColor4 a, MfColor4 b, float t) {
    return mf_color_oklab_lerp(a, b, t);
}

static inline void mf_dom_simd_alpha_blend_batch(const MfColor4 *src, MfColor4 *dst,
                                                 size_t count, bool premultiply_src) {
    mf_simd_alpha_blend_batch(src, dst, count, premultiply_src);
}

static inline int32_t mf_dom_simd_hit_test_first(const MfRect *rects, size_t count,
                                                 float px, float py) {
    return mf_simd_hit_test_first(rects, count, px, py);
}

/* =========================================================================
 * 12. Computational Geometry, Analytic SDFs & One-Euro Pointer Filter Facade
 * ========================================================================= */

static inline double mf_dom_geom_orient2d(double ax, double ay, double bx, double by,
                                          double cx, double cy) {
    return mf_geom_orient2d(ax, ay, bx, by, cx, cy);
}

static inline bool mf_dom_geom_point_in_poly(float px, float py, const MfVec2 *pts, uint32_t count) {
    return mf_geom_point_in_poly(px, py, pts, count);
}

static inline uint32_t mf_dom_geom_convex_hull(const MfVec2 *in_pts, uint32_t count,
                                               MfVec2 *out_hull, uint32_t max_out) {
    return mf_geom_convex_hull(in_pts, count, out_hull, max_out);
}

static inline uint32_t mf_dom_geom_simplify_rdp(const MfVec2 *in_pts, uint32_t count,
                                                float epsilon, MfVec2 *out_pts, uint32_t max_out) {
    return mf_geom_simplify_rdp(in_pts, count, epsilon, out_pts, max_out);
}

static inline float mf_dom_geom_sdf_rounded_box(float px, float py, float half_w,
                                                float half_h, float radius) {
    return mf_sdf_rounded_box(px, py, half_w, half_h, radius);
}

static inline float mf_dom_geom_sdf_segment(float px, float py, float ax, float ay,
                                            float bx, float by) {
    return mf_sdf_segment(px, py, ax, ay, bx, by);
}

static inline float mf_dom_geom_sdf_smin(float a, float b, float k) {
    return mf_sdf_smin(a, b, k);
}

static inline void mf_dom_geom_one_euro_init(MfOneEuroFilter *f, float min_cutoff,
                                             float beta, float d_cutoff) {
    mf_one_euro_init(f, min_cutoff, beta, d_cutoff);
}

static inline float mf_dom_geom_one_euro_filter(MfOneEuroFilter *f, float x, float dt) {
    return mf_one_euro_step(f, x, dt);
}

/* =========================================================================
 * 13. Statistical Math, Kalman Filter, WLS Regression, FNV-1a & Ring Buffer
 * ========================================================================= */

static inline void mf_dom_math_kalman_init(MfKalman1D *k, float q_process,
                                           float r_measure, float gate_sigma) {
    mf_kalman_init(k, q_process, r_measure, gate_sigma);
}

static inline bool mf_dom_math_kalman_update(MfKalman1D *k, float z) {
    return mf_kalman_update(k, z);
}

static inline float mf_dom_math_kalman_stddev(const MfKalman1D *k) {
    return mf_kalman_stddev(k);
}

static inline MfLinearFit mf_dom_math_wls_fit(const float *x, const float *y,
                                              const float *w, int n) {
    return mf_wls_fit(x, y, w, n);
}

static inline uint64_t mf_dom_math_fnv1a(const void *data, size_t len, uint64_t seed) {
    return mf_fnv1a(data, len, seed);
}

static inline void mf_dom_math_ring_init(MfRingBuf *rb, int capacity, float ewma_alpha) {
    mf_ring_init(rb, capacity, ewma_alpha);
}

static inline void mf_dom_math_ring_push(MfRingBuf *rb, float v) {
    mf_ring_push(rb, v);
}

/* Pops the most recently pushed value from `rb` (returns false if empty or NULL).
 * Keeps live samples contiguous in `rb->data[0..rb->count]` after wrap-around so
 * `mf_ring_mean`/`mf_ring_stddev`/`mf_ring_cv` remain exact. */
static inline bool mf_dom_math_ring_pop(MfRingBuf *rb, float *out_val) {
    if (!rb || rb->capacity <= 0 || rb->count <= 0) return false;
    int cap = rb->capacity < MF_RING_MAX ? rb->capacity : MF_RING_MAX;
    int cnt = rb->count < cap ? rb->count : cap;
    int h = rb->head % cap;
    if (h < 0) h += cap;
    int prev = (h + cap - 1) % cap;
    if (out_val) *out_val = rb->data[prev];
    cnt -= 1;
    if (cnt == 0) {
        rb->count = 0;
        rb->head = 0;
        rb->ewma = 0.0f;
        rb->ewma_init = false;
        return true;
    }
    if (prev != cnt) {
        float tmp[MF_RING_MAX];
        int start = (prev - cnt + cap) % cap;
        for (int i = 0; i < cnt; i++) {
            tmp[i] = rb->data[(start + i) % cap];
        }
        for (int i = 0; i < cnt; i++) {
            rb->data[i] = tmp[i];
        }
        rb->head = cnt;
    } else {
        rb->head = prev;
    }
    rb->count = cnt;
    return true;
}

static inline float mf_dom_math_ring_mean(const MfRingBuf *rb) {
    return mf_ring_mean(rb);
}

static inline float mf_dom_math_ring_stddev(const MfRingBuf *rb) {
    return mf_ring_stddev(rb);
}

/* =========================================================================
 * 14. UTF-8 Script Analysis & Grapheme Cluster Navigation Facade
 * ========================================================================= */

static inline MfScriptInfo mf_dom_utf8_analyze(const char *utf8, size_t byte_len) {
    return mf_utf8_analyze(utf8, byte_len);
}

static inline uint32_t mf_dom_utf8_codepoint_count(const char *utf8, size_t byte_len) {
    return mf_utf8_analyze(utf8, byte_len).codepoint_count;
}

static inline size_t mf_dom_utf8_next_cluster(const char *utf8, size_t byte_len, size_t byte_index) {
    return mf_utf8_next_cluster(utf8, byte_len, byte_index);
}

static inline size_t mf_dom_utf8_prev_cluster(const char *utf8, size_t byte_len, size_t byte_index) {
    return mf_utf8_prev_cluster(utf8, byte_len, byte_index);
}

static inline bool mf_dom_utf8_is_ascii(const char *utf8, size_t byte_len) {
    return mf_utf8_is_ascii(utf8, byte_len);
}

static inline size_t mf_dom_utf8_truncate_clusters(const char *utf8, size_t max_clusters,
                                                   char *out, size_t out_cap) {
    return mf_utf8_truncate_clusters(utf8, max_clusters, out, out_cap);
}

static inline size_t mf_dom_utf8_bidi_isolate(const char *utf8, char *out, size_t out_cap) {
    return mf_utf8_bidi_isolate(utf8, out, out_cap);
}

/* =========================================================================
 * 15. Native macOS Platform Facade (AppKit / Cocoa — Zero-Link When Unused)
 * ========================================================================= */

static inline size_t mf_dom_platform_clipboard_get(char *out_buf, size_t cap) {
    return mf_clipboard_get(out_buf, cap);
}

static inline bool mf_dom_platform_clipboard_set(const char *utf8) {
    return mf_clipboard_set(utf8);
}

static inline void mf_dom_platform_haptic(MfHapticKind kind) {
    mf_haptic_perform(kind);
}

static inline void mf_dom_platform_cursor(MfCursorKind kind) {
    mf_cursor_set(kind);
}

static inline bool mf_dom_platform_os_is_dark_mode(void) {
    return mf_os_is_dark_mode();
}

static inline bool mf_dom_platform_file_write_atomic(const char *path, const void *data, size_t len) {
    return mf_file_write_atomic(path, data, len);
}

static inline bool mf_dom_platform_dialog_open_file(const char *title, const char *allowed_ext,
                                                    char *out_path, size_t cap) {
    return mf_dialog_open_file(title, allowed_ext, out_path, cap);
}

static inline bool mf_dom_platform_dialog_save_file(const char *title, const char *default_name,
                                                    char *out_path, size_t cap) {
    return mf_dialog_save_file(title, default_name, out_path, cap);
}

/* =========================================================================
 * 16. Runtime Version & Binary ABI Contract Facade
 * ========================================================================= */

static inline const char *mf_dom_version_string(void) {
    return mf_version_string();
}

static inline uint32_t mf_dom_abi_version(void) {
    return mf_abi_version();
}

static inline bool mf_dom_abi_is_compatible(void) {
    return mf_abi_is_compatible();
}

#ifdef __cplusplus
}
#endif

#endif /* MF_DOM_TOOLS_H */
