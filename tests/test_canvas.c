#include "mf_canvas.h"
#include <math.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static int g_pass = 0;

#define CHECK(cond, msg) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL: %s (%s:%d)\n", msg, __FILE__, __LINE__); \
        return 1; \
    } \
    g_pass++; \
} while (0)

static double now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1e6;
}

/* Compile-time ABI parity guarantees matching MetalForge's 32-byte MfVecVertex & compact storage structs */
_Static_assert(sizeof(MfCanvasVert) == 32, "MfCanvasVert must be exactly 32 bytes");
_Static_assert(offsetof(MfCanvasVert, pos) == 0, "MfCanvasVert.pos offset must be 0");
_Static_assert(offsetof(MfCanvasVert, edge_aa) == 8, "MfCanvasVert.edge_aa offset must be 8");
_Static_assert(offsetof(MfCanvasVert, _pad) == 12, "MfCanvasVert._pad offset must be 12");
_Static_assert(offsetof(MfCanvasVert, color) == 16, "MfCanvasVert.color offset must be 16");
_Static_assert(sizeof(MfCanvasPoint) == 12, "MfCanvasPoint must be tightly packed 12 bytes");
_Static_assert(sizeof(MfCanvasStroke) == 40, "MfCanvasStroke must be tightly packed 40 bytes");
_Static_assert(sizeof(MfCanvasUndoOp) == 16, "MfCanvasUndoOp must be tightly packed 16 bytes");

int main(void) {
    /* 1. Exact C <-> Zig ABI struct size & lifecycle safety */
    CHECK(sizeof(MfCanvas) == mf_canvas_struct_size(), "C sizeof(MfCanvas) matches Zig @sizeOf(Canvas) exactly");

    MfCanvas *c = mf_canvas_create();
    CHECK(c != NULL, "mf_canvas_create succeeds");
    CHECK(mf_canvas_layer_count(c) == 3, "default canvas starts with 3 layers");
    CHECK(mf_canvas_stroke_count(c) == 0, "default canvas starts empty");
    CHECK(!mf_canvas_can_undo(c) && !mf_canvas_can_redo(c), "empty undo/redo stack");

    /* 2. Single-click dot commits (ZERO stroke_point calls) across all drawing tools */
    const uint32_t draw_tools[7] = {
        MF_CANVAS_TOOL_PEN,
        MF_CANVAS_TOOL_MARKER,
        MF_CANVAS_TOOL_GLOW_BRUSH,
        MF_CANVAS_TOOL_LINE,
        MF_CANVAS_TOOL_RECT,
        MF_CANVAS_TOOL_ELLIPSE,
        MF_CANVAS_TOOL_ARROW
    };
    for (int i = 0; i < 7; i++) {
        MfCanvasBrush b = mf_canvas_default_brush(draw_tools[i]);
        b.size = 10.0f;
        CHECK(mf_canvas_stroke_begin(c, (float)(i * 35 - 105), 0.0f, 0.8f, b), "single-click stroke_begin");
        CHECK(mf_canvas_has_active_stroke(c), "active stroke true during click");
        CHECK(mf_canvas_stroke_end(c), "single-click stroke_end commits dot");
        CHECK(!mf_canvas_has_active_stroke(c), "active stroke false after end");
    }
    CHECK(mf_canvas_stroke_count(c) == 7, "all 7 single-click dots committed");

    MfCanvasVert *verts = (MfCanvasVert *)malloc(262144 * sizeof(MfCanvasVert));
    uint32_t *indices = (uint32_t *)malloc(524288 * sizeof(uint32_t));
    CHECK(verts != NULL && indices != NULL, "alloc mesh test buffers");

    uint32_t vc = 0, ic = 0, culled = 0;
    CHECK(mf_canvas_tessellate_visible(c, 0, 0, 800, 600, verts, 262144, indices, 524288, &vc, &ic, &culled),
          "tessellate single-click dots succeeds");
    CHECK(vc >= 140 && ic >= 200 && (ic % 3 == 0) && culled == 0, "single-click dots tessellate into valid round discs");
    for (uint32_t i = 0; i < ic; i++) {
        CHECK(indices[i] < vc, "dot index in bounds");
    }

    /* 3. Freehand variable-width ribbon, velocity pressure fallback & live active preview */
    mf_canvas_init(c);
    MfCanvasBrush pen = mf_canvas_default_brush(MF_CANVAS_TOOL_PEN);
    pen.size = 12.0f;
    pen.smoothing = 0.5f;
    pen.pressure_sensitivity = 1.0f;
    CHECK(mf_canvas_stroke_begin(c, -120.0f, 0.0f, 0.2f, pen), "freehand begin");
    for (int i = 1; i <= 20; i++) {
        float t = (float)i / 20.0f;
        mf_canvas_stroke_point(c, -120.0f + t * 240.0f, sinf(t * 6.283185f) * 45.0f, 0.2f + 0.8f * sinf(t * 3.14159f), false);
    }
    /* Active stroke previews live BEFORE stroke_end */
    uint32_t live_vc = 0, live_ic = 0;
    CHECK(mf_canvas_tessellate_visible(c, 0, 0, 800, 600, verts, 262144, indices, 524288, &live_vc, &live_ic, &culled),
          "live active stroke tessellates");
    CHECK(live_vc > 50 && live_ic > 90 && (live_ic % 3 == 0), "live stroke emits AA ribbon mesh");
    CHECK(mf_canvas_stroke_end(c), "freehand end");
    CHECK(mf_canvas_stroke_count(c) == 1 && mf_canvas_point_count(c) > 5, "freehand committed");

    /* Glow brush + velocity fallback (pressure = 0.0f) */
    MfCanvasBrush glow = mf_canvas_default_brush(MF_CANVAS_TOOL_GLOW_BRUSH);
    CHECK(mf_canvas_stroke_begin(c, -80.0f, -60.0f, 0.0f, glow), "glow begin with velocity fallback");
    mf_canvas_stroke_point(c, -20.0f, -50.0f, 0.0f, false);
    mf_canvas_stroke_point(c, 60.0f, -40.0f, 0.0f, false);
    CHECK(mf_canvas_stroke_end(c), "glow end");

    /* PAN tool begin is a clean no-op */
    MfCanvasBrush pan_b = mf_canvas_default_brush(MF_CANVAS_TOOL_PAN);
    CHECK(!mf_canvas_stroke_begin(c, 0.0f, 0.0f, 1.0f, pan_b), "PAN tool does not start a stroke");

    /* 4. Shape tools + Shift constrain */
    MfCanvasBrush line_b = mf_canvas_default_brush(MF_CANVAS_TOOL_LINE);
    CHECK(mf_canvas_stroke_begin(c, 0.0f, 0.0f, 1.0f, line_b), "line begin");
    CHECK(mf_canvas_stroke_point(c, 100.0f, 90.0f, 1.0f, true), "line Shift-constrain 45 deg");
    CHECK(mf_canvas_stroke_end(c), "line end");

    MfCanvasBrush rect_b = mf_canvas_default_brush(MF_CANVAS_TOOL_RECT);
    rect_b.filled = true;
    CHECK(mf_canvas_stroke_begin(c, -50.0f, -50.0f, 1.0f, rect_b), "filled rect begin");
    CHECK(mf_canvas_stroke_point(c, 50.0f, 10.0f, 1.0f, true), "rect Shift-constrain square");
    CHECK(mf_canvas_stroke_end(c), "filled rect end");

    MfCanvasBrush ell_b = mf_canvas_default_brush(MF_CANVAS_TOOL_ELLIPSE);
    ell_b.filled = false;
    CHECK(mf_canvas_stroke_begin(c, 40.0f, 40.0f, 1.0f, ell_b), "stroked ellipse begin");
    CHECK(mf_canvas_stroke_point(c, 120.0f, 70.0f, 1.0f, true), "ellipse Shift-constrain circle");
    CHECK(mf_canvas_stroke_end(c), "stroked ellipse end");

    MfCanvasBrush arr_b = mf_canvas_default_brush(MF_CANVAS_TOOL_ARROW);
    CHECK(mf_canvas_stroke_begin(c, -100.0f, 80.0f, 1.0f, arr_b), "arrow begin");
    CHECK(mf_canvas_stroke_point(c, 100.0f, 84.0f, 1.0f, true), "arrow Shift-constrain horizontal");
    CHECK(mf_canvas_stroke_end(c), "arrow end");

    CHECK(mf_canvas_tessellate_visible(c, 0, 0, 800, 600, verts, 262144, indices, 524288, &vc, &ic, &culled),
          "tessellate all shapes succeeds");
    bool saw_aa0 = false, saw_aa1 = false;
    for (uint32_t i = 0; i < vc; i++) {
        CHECK(isfinite(verts[i].pos[0]) && isfinite(verts[i].pos[1]), "tessellated vertex finite");
        if (verts[i].edge_aa == 0.0f) saw_aa0 = true;
        if (verts[i].edge_aa == 1.0f) saw_aa1 = true;
    }
    CHECK(saw_aa0 && saw_aa1, "mesh includes both 0.0 feather & 1.0 interior AA vertices");

    /* 5. Eraser + Undo / Redo + Non-destructive Clear */
    mf_canvas_init(c);
    CHECK(mf_canvas_stroke_begin(c, 0.0f, 0.0f, 1.0f, line_b), "line 1 begin");
    mf_canvas_stroke_point(c, 100.0f, 0.0f, 1.0f, false);
    CHECK(mf_canvas_stroke_end(c), "line 1 end");
    CHECK(mf_canvas_stroke_begin(c, 0.0f, 60.0f, 1.0f, line_b), "line 2 begin");
    mf_canvas_stroke_point(c, 100.0f, 60.0f, 1.0f, false);
    CHECK(mf_canvas_stroke_end(c), "line 2 end");
    CHECK(mf_canvas_stroke_count(c) == 2, "2 lines drawn");

    CHECK(mf_canvas_erase_at(c, 50.0f, 30.0f, 4.0f) == 0, "eraser misses gap");
    CHECK(mf_canvas_erase_at(c, 50.0f, 1.0f, 8.0f) == 1, "eraser hits line 1");
    CHECK(mf_canvas_stroke_count(c) == 1, "1 line remains after erase");
    CHECK(mf_canvas_can_undo(c), "can undo erase");
    CHECK(mf_canvas_undo(c) && mf_canvas_stroke_count(c) == 2, "undo restores erased line");
    CHECK(mf_canvas_can_redo(c) && mf_canvas_redo(c) && mf_canvas_stroke_count(c) == 1, "redo re-erases line");

    mf_canvas_clear(c);
    CHECK(mf_canvas_stroke_count(c) == 0, "clear hides all strokes");
    CHECK(mf_canvas_undo(c) && mf_canvas_stroke_count(c) == 1, "undo clear restores exact pre-clear strokes");
    CHECK(mf_canvas_redo(c) && mf_canvas_stroke_count(c) == 0, "redo clear hides again");

    /* 6. 8-Layer stack: visibility, lock, opacity & layer_clear */
    mf_canvas_init(c);
    for (uint32_t l = 0; l < MF_CANVAS_MAX_LAYERS; l++) {
        char lname[32];
        snprintf(lname, sizeof(lname), "Layer-%u", l);
        CHECK(mf_canvas_layer_set(c, l, lname, true, false, 0.6f), "layer_set succeeds for all 8 layers");
        MfCanvasBrush b = mf_canvas_default_brush(MF_CANVAS_TOOL_PEN);
        b.layer_idx = (uint8_t)l;
        CHECK(mf_canvas_stroke_begin(c, (float)l * 20.0f, 0.0f, 0.9f, b), "draw on layer");
        CHECK(mf_canvas_stroke_end(c), "commit dot on layer");
    }
    CHECK(mf_canvas_layer_count(c) == MF_CANVAS_MAX_LAYERS, "layer_count reaches 8");
    MfCanvasLayer linfo;
    CHECK(mf_canvas_layer_get(c, 7, &linfo) && strcmp(linfo.name, "Layer-7") == 0, "layer_get returns exact metadata");

    /* Lock layer 3 -> reject draw, erase, and layer_clear */
    CHECK(mf_canvas_layer_set(c, 3, NULL, true, true, 1.0f), "lock layer 3");
    MfCanvasBrush b3 = mf_canvas_default_brush(MF_CANVAS_TOOL_PEN);
    b3.layer_idx = 3;
    CHECK(!mf_canvas_stroke_begin(c, 60.0f, 0.0f, 1.0f, b3), "locked layer rejects stroke_begin");
    CHECK(mf_canvas_set_active_layer(c, 3) && mf_canvas_get_active_layer(c) == 3, "set/get active layer");
    CHECK(mf_canvas_erase_at(c, 60.0f, 0.0f, 20.0f) == 0, "locked layer rejects erase_at");
    CHECK(!mf_canvas_layer_clear(c, 3), "locked layer rejects layer_clear");

    /* Hide all layers -> 0 vertices */
    for (uint32_t l = 0; l < MF_CANVAS_MAX_LAYERS; l++) {
        CHECK(mf_canvas_layer_set(c, l, NULL, false, false, 1.0f), "hide layer");
    }
    CHECK(mf_canvas_tessellate_visible(c, 0, 0, 800, 600, verts, 262144, indices, 524288, &vc, &ic, &culled),
          "tessellate hidden layers succeeds");
    CHECK(vc == 0 && ic == 0, "hidden layers emit 0 geometry");

    /* Show layer 0 with opacity 0.35 -> verify emitted alpha & layer_clear undo */
    CHECK(mf_canvas_layer_set(c, 0, NULL, true, false, 0.35f), "show layer 0 at 0.35 opacity");
    CHECK(mf_canvas_tessellate_visible(c, 0, 0, 800, 600, verts, 262144, indices, 524288, &vc, &ic, &culled),
          "tessellate single visible layer");
    CHECK(vc > 0 && fabsf(verts[0].color[3] - 0.35f) < 1e-3f, "layer opacity propagates to vertex alpha");
    CHECK(mf_canvas_layer_clear(c, 0) && mf_canvas_stroke_count(c) == 7, "layer_clear hides layer 0 strokes");
    CHECK(mf_canvas_undo(c) && mf_canvas_stroke_count(c) == 8, "undo restores layer_clear");

    /* 7. Infinite Camera zoom-at-cursor roundtrip, pan & reset */
    mf_canvas_reset_view(c);
    float wx0 = 0.0f, wy0 = 0.0f, sx1 = 0.0f, sy1 = 0.0f;
    const float cursor_x = 612.5f, cursor_y = 247.25f;
    CHECK(mf_canvas_screen_to_world(c, cursor_x, cursor_y, 20.0f, 30.0f, 1000.0f, 700.0f, &wx0, &wy0),
          "screen_to_world succeeds");
    mf_canvas_zoom_at(c, cursor_x, cursor_y, 20.0f, 30.0f, 1000.0f, 700.0f, 4.25f);
    CHECK(mf_canvas_world_to_screen(c, wx0, wy0, 20.0f, 30.0f, 1000.0f, 700.0f, &sx1, &sy1),
          "world_to_screen succeeds after zoom_at");
    CHECK(fabsf(sx1 - cursor_x) < 1e-3f && fabsf(sy1 - cursor_y) < 1e-3f,
          "zoom_at keeps world point locked under cursor");
    mf_canvas_pan_by(c, 85.0f, -42.5f);
    MfCanvasCamera cam = mf_canvas_get_camera(c);
    CHECK(fabsf(cam.zoom - 4.25f) < 1e-4f, "camera zoom matches 4.25");
    mf_canvas_zoom_at(c, cursor_x, cursor_y, 20.0f, 30.0f, 1000.0f, 700.0f, 99999.0f);
    CHECK(fabsf(mf_canvas_get_camera(c).zoom - MF_CANVAS_MAX_ZOOM) < 1e-4f, "max zoom clamped to 64.0");
    mf_canvas_zoom_at(c, cursor_x, cursor_y, 20.0f, 30.0f, 1000.0f, 700.0f, 0.00001f);
    CHECK(fabsf(mf_canvas_get_camera(c).zoom - MF_CANVAS_MIN_ZOOM) < 1e-4f, "min zoom clamped to 0.05");
    mf_canvas_reset_view(c);
    cam = mf_canvas_get_camera(c);
    CHECK(fabsf(cam.zoom - 1.0f) < 1e-5f && fabsf(cam.pan_x) < 1e-5f && fabsf(cam.pan_y) < 1e-5f, "reset_view exact");

    /* 8. NEON AABB frustum culling */
    mf_canvas_init(c);
    for (int i = 0; i < 12; i++) {
        mf_canvas_stroke_begin(c, (float)i * 15.0f - 80.0f, 0.0f, 0.8f, pen);
        mf_canvas_stroke_point(c, (float)i * 15.0f - 70.0f, 20.0f, 0.8f, false);
        mf_canvas_stroke_end(c);
    }
    for (int i = 0; i < 30; i++) {
        mf_canvas_stroke_begin(c, 4000.0f + (float)i * 30.0f, 4000.0f, 0.8f, pen);
        mf_canvas_stroke_point(c, 4010.0f + (float)i * 30.0f, 4020.0f, 0.8f, false);
        mf_canvas_stroke_end(c);
    }
    CHECK(mf_canvas_tessellate_visible(c, 0, 0, 800, 600, verts, 262144, indices, 524288, &vc, &ic, &culled),
          "frustum culling tessellation succeeds");
    CHECK(culled == 30 && vc > 0, "exactly 30 offscreen strokes culled by NEON AABB");

    /* 9. Demo seed + zero-alloc SVG export */
    mf_canvas_seed_demo(c);
    CHECK(mf_canvas_layer_count(c) == 3 && mf_canvas_stroke_count(c) >= 10, "seed_demo populates 3 rich layers");
    char svg[32768];
    size_t svg_len = 0;
    CHECK(mf_canvas_export_svg(c, svg, sizeof(svg), &svg_len), "mf_canvas_export_svg succeeds");
    CHECK(svg_len > 200 && strncmp(svg, "<svg ", 5) == 0 && strstr(svg, "</svg>") != NULL, "valid SVG envelope");
    CHECK(strstr(svg, "data-name=\"Background\"") != NULL &&
          strstr(svg, "data-name=\"Vector Ink\"") != NULL &&
          strstr(svg, "data-name=\"Annotations\"") != NULL, "all 3 demo layers exported in SVG");
    CHECK(strstr(svg, "<path ") != NULL && strstr(svg, "<ellipse ") != NULL &&
          strstr(svg, "<circle ") != NULL && strstr(svg, "<polygon ") != NULL, "SVG contains paths, ellipses, dots & arrows");

    char tiny_svg[24];
    size_t tiny_len = 0;
    CHECK(!mf_canvas_export_svg(c, tiny_svg, sizeof(tiny_svg), &tiny_len), "tiny SVG buffer cleanly reports overflow");
    CHECK(tiny_len < sizeof(tiny_svg) && tiny_svg[tiny_len] == '\0', "overflowed SVG buffer still NUL-terminated");

    /* 9b. Regression: SVG dry-run size query, inline helpers, locked layer non-mutation & atomic eraser drag */
    size_t dry_len = 0;
    CHECK(!mf_canvas_export_svg(c, NULL, 0, &dry_len), "SVG dry-run returns false");
    CHECK(dry_len == svg_len, "SVG dry-run required length matches actual exported length");
    MfCanvasCamera def_cam = mf_canvas_camera_default();
    CHECK(fabsf(def_cam.zoom - 1.0f) < 1e-6f && def_cam.pan_x == 0.0f, "mf_canvas_camera_default helper");
    MfCanvasBrush col_b = mf_canvas_brush_with_color(pen, 0.25f, 0.5f, 0.75f, 0.9f);
    CHECK(fabsf(col_b.color[2] - 0.75f) < 1e-6f, "mf_canvas_brush_with_color helper");

    mf_canvas_init(c);
    CHECK(mf_canvas_layer_set(c, 5, "Locked5", true, true, 1.0f), "lock layer 5");
    CHECK(mf_canvas_layer_get(c, 5, &linfo) && !mf_canvas_layer_is_editable(&linfo), "layer_is_editable false on locked");
    c->layer_count = 3;
    c->active_layer = 0;
    MfCanvasBrush locked_b = mf_canvas_default_brush(MF_CANVAS_TOOL_PEN);
    locked_b.layer_idx = 5;
    CHECK(!mf_canvas_stroke_begin(c, 0, 0, 1.0f, locked_b), "locked layer rejects stroke_begin");
    CHECK(mf_canvas_layer_count(c) == 3 && mf_canvas_get_active_layer(c) == 0, "locked layer did not mutate layer_count/active_layer");

    mf_canvas_init(c);
    CHECK(mf_canvas_stroke_begin(c, 0, 0, 1.0f, line_b) && mf_canvas_stroke_point(c, 100, 0, 1.0f, false) && mf_canvas_stroke_end(c), "line A");
    CHECK(mf_canvas_stroke_begin(c, 0, 50, 1.0f, line_b) && mf_canvas_stroke_point(c, 100, 50, 1.0f, false) && mf_canvas_stroke_end(c), "line B");
    MfCanvasBrush er = mf_canvas_default_brush(MF_CANVAS_TOOL_ERASER);
    er.size = 20.0f;
    CHECK(mf_canvas_stroke_begin(c, 50, 0, 1.0f, er), "eraser drag begin hits A");
    CHECK(mf_canvas_stroke_point(c, 50, 50, 1.0f, false), "eraser drag point hits B");
    CHECK(mf_canvas_stroke_end(c), "eraser drag end");
    CHECK(mf_canvas_stroke_count(c) == 0, "eraser drag erased both lines");
    CHECK(mf_canvas_undo(c) && mf_canvas_stroke_count(c) == 2, "single undo restores entire eraser drag");

    /* 10. NaN / Inf / NULL / capacity-overflow safety */
    MfCanvasBrush bad = mf_canvas_default_brush(999);
    bad.size = NAN;
    bad.opacity = INFINITY;
    bad.color[0] = NAN;
    bad.layer_idx = 200;
    CHECK(!mf_canvas_stroke_begin(c, NAN, 0.0f, 1.0f, bad), "NaN coord rejected");
    CHECK(!mf_canvas_stroke_begin(c, 0.0f, INFINITY, 1.0f, bad), "Inf coord rejected");
    CHECK(!mf_canvas_stroke_begin(NULL, 0.0f, 0.0f, 1.0f, pen), "NULL canvas guarded");
    CHECK(!mf_canvas_tessellate_visible(c, 0, 0, NAN, 600, verts, 100, indices, 100, &vc, &ic, &culled),
          "NaN viewport rejected");

    MfCanvasVert tiny_v[10];
    uint32_t tiny_i[15];
    CHECK(mf_canvas_tessellate_visible(c, 0, 0, 800, 600, tiny_v, 10, tiny_i, 15, &vc, &ic, &culled),
          "tiny mesh buffer truncates safely");
    CHECK(vc <= 10 && ic <= 15 && (ic % 3 == 0), "tiny mesh respects bounds & triangle alignment");
    for (uint32_t i = 0; i < ic; i++) {
        CHECK(tiny_i[i] < vc, "truncated index stays in bounds");
    }

    /* Caller-owned in-place init + generational destroy guard */
    MfCanvas *inplace = (MfCanvas *)malloc(sizeof(MfCanvas));
    CHECK(inplace != NULL, "alloc caller-owned canvas");
    memset(inplace, 0xA5, sizeof(MfCanvas));
    mf_canvas_init(inplace);
    CHECK(mf_canvas_stroke_begin(inplace, 10, 10, 0.8f, pen) && mf_canvas_stroke_end(inplace), "in-place canvas works");
    mf_canvas_destroy(inplace); /* invalidates magic/generation without freeing caller memory */
    CHECK(!mf_canvas_stroke_begin(inplace, 10, 10, 0.8f, pen), "destroyed in-place canvas rejects calls");
    free(inplace);

    /* 11. 500-stroke tessellation performance benchmark */
    mf_canvas_init(c);
    MfCanvasBrush b_pen = mf_canvas_default_brush(MF_CANVAS_TOOL_PEN);
    b_pen.size = 4.0f;
    b_pen.smoothing = 0.2f;
    for (int s = 0; s < 500; s++) {
        float bx = -450.0f + (float)(s % 25) * 36.0f;
        float by = -300.0f + (float)(s / 25) * 30.0f;
        CHECK(mf_canvas_stroke_begin(c, bx, by, 0.4f, b_pen), "bench stroke begin");
        for (int p = 1; p < 12; p++) {
            float fp = (float)p;
            mf_canvas_stroke_point(c, bx + fp * 2.5f, by + sinf(fp * 0.6f) * 8.0f, 0.3f + 0.05f * fp, false);
        }
        CHECK(mf_canvas_stroke_end(c), "bench stroke end");
    }
    CHECK(mf_canvas_stroke_count(c) == 500, "500 benchmark strokes committed");

    double t0 = now_ms();
    const int iters = 30;
    for (int it = 0; it < iters; it++) {
        CHECK(mf_canvas_tessellate_visible(c, 0, 0, 1280, 800, verts, 262144, indices, 524288, &vc, &ic, &culled),
              "bench tessellate");
    }
    double avg_ms = (now_ms() - t0) / (double)iters;
    CHECK(vc > 10000 && ic > 15000 && (ic % 3 == 0), "500-stroke mesh populated");
    printf("  [c-bench] 500-stroke tessellation: %.3f ms/frame (%u verts, %u tris, %u culled)\n",
           avg_ms, vc, ic / 3, culled);

    free(verts);
    free(indices);
    mf_canvas_destroy(c);
    mf_canvas_destroy(NULL);

    printf("test_canvas: %d checks PASSED\n", g_pass);
    return 0;
}
