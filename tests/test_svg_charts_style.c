#include "mf_svg.h"
#include "mf_charts.h"
#include "mf_style.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static int g_pass = 0;

typedef struct {
    uint32_t count;
    uint32_t last_kind;
} StyleFaultSpy;

static void style_fault_spy_cb(uint32_t fault_kind, void *user_data) {
    StyleFaultSpy *spy = (StyleFaultSpy *)user_data;
    if (!spy) return;
    spy->count++;
    spy->last_kind = fault_kind;
}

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

int main(void) {
    /* =====================================================================
     * 1. Zero-Alloc SVG Parser, XML Doc Loader, Triangulator, Stroke & Icons
     * ===================================================================== */
    _Static_assert(sizeof(MfSvgShape) == 72, "MfSvgShape must be tightly packed 72 bytes");
    _Static_assert(sizeof(MfGraphNode) == 24, "MfGraphNode must be tightly packed 24 bytes");
    _Static_assert(sizeof(MfGraphPort) == 20, "MfGraphPort must be tightly packed 20 bytes");
    _Static_assert(sizeof(MfGraphEdge) == 8, "MfGraphEdge must be tightly packed 8 bytes");
    CHECK(sizeof(MfSvgDoc) == mf_svg_doc_struct_size(), "C sizeof(MfSvgDoc) matches Zig @sizeOf(SvgDoc)");
    CHECK(sizeof(MfNodeGraph) == mf_graph_struct_size(), "C sizeof(MfNodeGraph) matches Zig @sizeOf(NodeGraph)");

    MfSvgPoint verts[512];
    MfSvgSubpath sps[16];

    const char *tight_path = "M10-5L20.5.5h5v-2.5e1C30-20 35-10 40 0S50 10 60 0Q65-10 70 0T80 0A5 5 0 0190 0Z";
    MfSvgPathResult pr = mf_svg_parse_path(tight_path, strlen(tight_path), 0.25f, verts, 512, sps, 16);
    CHECK(pr.valid && !pr.truncated, "mf_svg_parse_path parses all commands + tight separators");
    CHECK(pr.subpath_count == 1 && sps[0].closed, "mf_svg_parse_path single closed subpath");
    CHECK(pr.vertex_count > 12, "mf_svg_parse_path adaptively flattens Beziers & arcs");
    CHECK(fabsf(verts[0].x - 10.0f) < 1e-4f && fabsf(verts[0].y - (-5.0f)) < 1e-4f, "first point exact");
    CHECK(fabsf(verts[1].x - 20.5f) < 1e-4f && fabsf(verts[1].y - 0.5f) < 1e-4f, "20.5.5 split exact");

    /* NULL / malformed / fuzz safety */
    MfSvgPathResult bad_pr = mf_svg_parse_path(NULL, 10, 0.25f, verts, 512, sps, 16);
    CHECK(!bad_pr.valid && bad_pr.vertex_count == 0, "mf_svg_parse_path guards NULL");
    const char *fuzz = "M NaN Inf L ??? @@@ A0 0 0 99 99 1e999 -1e999 C 1 2";
    MfSvgPathResult fuzz_pr = mf_svg_parse_path(fuzz, strlen(fuzz), NAN, verts, 512, sps, 16);
    for (uint32_t i = 0; i < fuzz_pr.vertex_count; i++) {
        CHECK(isfinite(verts[i].x) && isfinite(verts[i].y), "fuzz vertices stay finite");
    }

    /* Mini-SVG XML Document Loader */
    const char *xml =
        "<svg viewBox=\"0 0 24 24\" width=\"24\" height=\"24\">"
        "  <rect x=\"2\" y=\"3\" width=\"20\" height=\"18\" rx=\"3\" fill=\"#2288ff\" stroke=\"white\" stroke-width=\"1.5\" opacity=\"0.8\"/>"
        "  <circle cx=\"12\" cy=\"12\" r=\"5\" fill=\"rgb(255, 85, 0)\"/>"
        "  <ellipse cx=\"12\" cy=\"12\" rx=\"8\" ry=\"4\" fill=\"none\" stroke=\"cyan\"/>"
        "  <line x1=\"0\" y1=\"0\" x2=\"24\" y2=\"24\" stroke=\"#ff0\" stroke-width=\"2\"/>"
        "  <polyline points=\"2,20 8,10 14,16 22,4\" fill=\"none\" stroke=\"lime\"/>"
        "  <polygon points=\"12,2 22,22 2,22\" fill=\"crimson\"/>"
        "  <path d=\"M4 4 L20 20 Z\" fill=\"gold\"/>"
        "</svg>";
    MfSvgDoc doc;
    CHECK(mf_svg_parse_doc(xml, strlen(xml), &doc), "mf_svg_parse_doc succeeds");
    CHECK(doc.has_viewbox && fabsf(doc.viewbox_w - 24.0f) < 1e-4f, "viewBox parsed");
    CHECK(doc.shape_count == 7, "all 7 SVG primitive kinds parsed");
    CHECK(doc.shapes[0].kind == MF_SVG_SHAPE_RECT && doc.shapes[0].has_fill && doc.shapes[0].has_stroke, "rect attributes parsed");
    CHECK(doc.shapes[2].kind == MF_SVG_SHAPE_ELLIPSE && !doc.shapes[2].has_fill && doc.shapes[2].has_stroke, "fill=none respected");
    for (uint32_t si = 0; si < doc.shape_count; si++) {
        MfSvgPathResult fr = mf_svg_shape_flatten(&doc, si, 0.25f, verts, 512, sps, 16);
        CHECK(fr.valid && fr.vertex_count >= 2, "mf_svg_shape_flatten succeeds for every shape");
    }

    /* Concave Polygon Ear-Clipping Triangulator */
    MfSvgPoint concave[6] = {
        { 0.0f, 0.0f }, { 10.0f, 0.0f }, { 10.0f, 4.0f },
        { 4.0f, 4.0f }, { 4.0f, 10.0f }, { 0.0f, 10.0f }
    };
    uint32_t tri_idx[64];
    uint32_t tri_n = mf_svg_triangulate(concave, 6, tri_idx, 64);
    CHECK(tri_n == 12, "concave L-shape yields 4 triangles (12 indices)");
    double area_sum = 0.0;
    for (uint32_t i = 0; i < tri_n; i += 3) {
        MfSvgPoint a = concave[tri_idx[i]];
        MfSvgPoint b = concave[tri_idx[i + 1]];
        MfSvgPoint c = concave[tri_idx[i + 2]];
        area_sum += fabs((double)(b.x - a.x) * (c.y - a.y) - (double)(b.y - a.y) * (c.x - a.x)) * 0.5;
    }
    CHECK(fabs(area_sum - 64.0) < 1e-3, "triangulated concave area exact == 64.0");
    CHECK(mf_svg_triangulate(NULL, 6, tri_idx, 64) == 0, "triangulate guards NULL");

    /* Antialiased Stroke Tessellator */
    MfSvgStrokeVertex sv[1024];
    uint32_t si[2048];
    MfSvgStrokeResult sr = mf_svg_tessellate_stroke(
        concave, 6, true, 3.0f, MF_SVG_JOIN_MITER, MF_SVG_CAP_ROUND, 4.0f, 1.0f, sv, 1024, si, 2048);
    CHECK(!sr.truncated && sr.vertex_count > 16 && sr.index_count >= 36 && (sr.index_count % 3 == 0),
          "AA closed miter stroke produces valid mesh");
    bool has_aa0 = false, has_aa1 = false;
    for (uint32_t i = 0; i < sr.vertex_count; i++) {
        if (sv[i].aa == 0.0f) has_aa0 = true;
        if (sv[i].aa == 1.0f) has_aa1 = true;
    }
    CHECK(has_aa0 && has_aa1, "AA stroke outputs both 0.0 outer feather & 1.0 interior vertices");

    /* All 32 Built-In 24x24 UI Vector Icons */
    for (uint32_t id = 0; id < MF_ICON_COUNT; id++) {
        const char *d = mf_svg_builtin_icon(id);
        CHECK(d != NULL && strlen(d) > 4, "builtin icon path non-NULL");
        MfSvgPathResult ir = mf_svg_parse_path(d, strlen(d), 0.25f, verts, 512, sps, 16);
        CHECK(ir.valid && !ir.truncated && ir.min_x >= -0.5f && ir.max_x <= 24.5f &&
              ir.min_y >= -0.5f && ir.max_y <= 24.5f,
              "builtin icon fits cleanly inside 24x24 viewBox");
    }
    CHECK(mf_svg_builtin_icon(MF_ICON_COUNT) == NULL, "out-of-range icon_id returns NULL");

    /* 1b. SVG regression tests: post-Z command, 0e50, <g> opacity inheritance, attr order, CDATA, helpers */
    const char *post_z_d = "M0 0 L10 0 L10 10 Z L20 20";
    MfSvgPathResult pzr = mf_svg_parse_path(post_z_d, strlen(post_z_d), 0.25f, verts, 512, sps, 16);
    CHECK(pzr.valid && pzr.subpath_count == 2 && sps[1].vertex_count == 2 &&
          fabsf(verts[sps[1].vertex_offset].x) < 1e-4f && fabsf(verts[sps[1].vertex_offset + 1].x - 20.0f) < 1e-4f,
          "post-Z L command preserves subpath origin");
    const char *zexp_d = "M0e50 0 L1 1";
    MfSvgPathResult zer = mf_svg_parse_path(zexp_d, strlen(zexp_d), 0.25f, verts, 512, sps, 16);
    CHECK(zer.valid && fabsf(verts[0].x) < 1e-6f, "0e50 parses to 0.0");

    const char *g_xml =
        "<svg viewBox=\"0 0 50 50\"><![CDATA[<rect x=\"0\" y=\"0\" width=\"5\" height=\"5\"/>]]>"
        "<g opacity=\"0.5\"><rect x=\"1\" y=\"1\" width=\"10\" height=\"10\" fill-opacity=\"0.4\" fill=\"#ff0000\"/></g>"
        "<circle cx=\"20\" cy=\"20\" r=\"5\" fill=\"rgba(0, 255, 0, 50%)\"/></svg>";
    MfSvgDoc gdoc;
    CHECK(mf_svg_parse_doc(g_xml, strlen(g_xml), &gdoc) && gdoc.shape_count == 2, "CDATA skipped & <g> parsed");
    CHECK(fabsf(gdoc.shapes[0].opacity - 0.5f) < 1e-4f && fabsf(gdoc.shapes[0].fill.a - 0.4f) < 1e-4f,
          "<g> opacity & order-independent fill-opacity");
    CHECK(fabsf(gdoc.shapes[1].opacity - 1.0f) < 1e-4f && fabsf(gdoc.shapes[1].fill.a - 0.5f) < 1e-4f,
          "</g> pops opacity & CSS4 % alpha parsed");
    CHECK(mf_svg_shape_is_visible(&gdoc.shapes[0]) && fabsf(mf_svg_point(3.0f, 4.0f).y - 4.0f) < 1e-6f,
          "SVG inline helpers work");

    /* =====================================================================
     * 2. High-Performance Charts, 1M-Point LTTB, Radix-2 Real FFT & NodeGraph
     * ===================================================================== */
    const uint32_t N_BIG = 1000000;
    float *big_y = (float *)malloc((size_t)N_BIG * sizeof(float));
    CHECK(big_y != NULL, "alloc 1M test buffer");
    for (uint32_t i = 0; i < N_BIG; i++) {
        big_y[i] = sinf((float)i * 0.002f) * 20.0f;
    }
    big_y[420000] = 999.0f;
    big_y[100000] = NAN;

    MfChartPoint lttb_out[1000];
    double t0 = now_ms();
    uint32_t lttb_n = mf_chart_lttb(NULL, big_y, N_BIG, 1000, lttb_out);
    double lttb_ms = now_ms() - t0;
    free(big_y);
    CHECK(lttb_n == 1000, "LTTB decimates 1,000,000 -> 1,000 points");
    bool saw_spike = false;
    for (uint32_t i = 0; i < lttb_n; i++) {
        CHECK(isfinite(lttb_out[i].x) && isfinite(lttb_out[i].y), "LTTB points finite");
        if (lttb_out[i].y > 998.0f) saw_spike = true;
    }
    CHECK(saw_spike, "LTTB preserves extreme peak");
    printf("  [bench] LTTB 1,000,000 -> 1,000 pts: %.3f ms\n", lttb_ms);

    /* Wilkinson/Heckbert Nice Axis Ticks */
    MfNiceTicks nt = mf_chart_nice_ticks(-12.3f, 87.6f, 6);
    CHECK(nt.valid && nt.nice_min <= -12.3f && nt.nice_max >= 87.6f && nt.tick_count >= 4, "nice ticks valid");
    CHECK(!mf_chart_nice_ticks(NAN, 10.0f, 5).valid, "nice ticks guards NaN");

    /* Radix-2 Real FFT (1024-point pure 19-bin sine) */
    float fft_in[1024];
    float fft_lin[513], fft_db[513];
    for (int i = 0; i < 1024; i++) {
        fft_in[i] = sinf(2.0f * (float)M_PI * 19.0f * (float)i / 1024.0f);
    }
    double ft0 = now_ms();
    uint32_t bins = mf_fft_real_magnitude(fft_in, 1024, true, fft_lin, fft_db);
    double fft_us = (now_ms() - ft0) * 1000.0;
    CHECK(bins == 513, "1024-pt FFT outputs 513 bins");
    uint32_t peak_bin = 0;
    float peak_mag = -1.0f;
    for (uint32_t k = 0; k < bins; k++) {
        if (fft_lin[k] > peak_mag) {
            peak_mag = fft_lin[k];
            peak_bin = k;
        }
    }
    CHECK(peak_bin == 19 && fabsf(peak_mag - 1.0f) < 0.03f && fabsf(fft_db[19]) < 0.3f,
          "FFT peak bin & normalized dB exact");
    printf("  [bench] 1024-pt Radix-2 Real FFT + Hann: %.2f us\n", fft_us);

    /* Donut, OHLC & Nearest-Point Hit */
    float pie_vals[4] = { 10.0f, 30.0f, 60.0f, -2.0f };
    MfDonutSlice slices[4];
    uint32_t sc = mf_chart_donut_slices(pie_vals, 4, 0.0f, 0.02f, 50.0f, 50.0f, 40.0f, slices, 4);
    CHECK(sc == 3 && fabsf(slices[2].fraction - 0.6f) < 1e-4f, "donut slices exact");

    MfOhlcBar bars[2] = {
        { 10.0f, 15.0f, 9.0f, 14.0f, 500.0f },
        { 14.0f, 16.0f, 11.0f, 12.0f, 800.0f }
    };
    MfOhlcBounds ob = mf_chart_ohlc_bounds(bars, 2);
    CHECK(ob.valid && fabsf(ob.min_price - 9.0f) < 1e-4f && fabsf(ob.max_price - 16.0f) < 1e-4f &&
          ob.bullish_count == 1 && ob.bearish_count == 1, "OHLC bounds exact");

    MfChartPoint series[3] = { { 0, 0 }, { 5, 5 }, { 10, 0 } };
    MfChartHit hit = mf_chart_hit_series(series, 3, 5.5f, 4.5f, 3.0f);
    CHECK(hit.index == 1 && hit.distance < 1.0f, "chart hit series finds nearest point");

    /* Bounded Interactive Node-Graph */
    MfNodeGraph g;
    mf_graph_init(&g);
    int32_t n0 = mf_graph_add_node(&g, 0, 0, 100, 50, 1);
    int32_t n1 = mf_graph_add_node(&g, 150, 0, 100, 50, 2);
    int32_t n2 = mf_graph_add_node(&g, 300, 0, 100, 50, 3);
    CHECK(n0 == 0 && n1 == 1 && n2 == 2, "add 3 graph nodes");
    int32_t p0o = mf_graph_add_port(&g, 0, MF_PORT_OUTPUT, 7, 100, 25);
    int32_t p1i = mf_graph_add_port(&g, 1, MF_PORT_INPUT,  7, 0,   25);
    int32_t p1o = mf_graph_add_port(&g, 1, MF_PORT_OUTPUT, 7, 100, 25);
    int32_t p2i = mf_graph_add_port(&g, 2, MF_PORT_INPUT,  7, 0,   25);
    int32_t p2o = mf_graph_add_port(&g, 2, MF_PORT_OUTPUT, 7, 100, 25);
    int32_t p0i = mf_graph_add_port(&g, 0, MF_PORT_INPUT,  7, 0,   25);
    CHECK(mf_graph_connect(&g, (uint32_t)p0o, (uint32_t)p1i) >= 0, "connect 0->1");
    CHECK(mf_graph_connect(&g, (uint32_t)p1o, (uint32_t)p2i) >= 0, "connect 1->2");
    CHECK(mf_graph_connect(&g, (uint32_t)p2o, (uint32_t)p0i) == -1, "cycle 2->0 rejected");

    uint32_t topo[8];
    uint32_t tn = mf_graph_topo_sort(&g, topo, 8);
    CHECK(tn == 3 && topo[0] == 0 && topo[1] == 1 && topo[2] == 2, "Kahn topo sort exact");
    CHECK(mf_graph_hit_node(&g, 175, 25) == 1, "hit node exact");
    CHECK(mf_graph_hit_port(&g, 99, 26, 6.0f) == p0o, "hit port exact");

    MfChartPoint wire[16];
    CHECK(mf_graph_sample_wire(100, 25, 150, 25, 0.5f, wire, 16) == 16 &&
          fabsf(wire[0].x - 100.0f) < 1e-4f && fabsf(wire[15].x - 150.0f) < 1e-4f,
          "cubic Bezier wire sampling exact");

    /* 2b. Charts & NodeGraph regression tests */
    MfNiceTicks small_nt = mf_chart_nice_ticks(0.05f, 0.05f, 5);
    CHECK(small_nt.valid && (small_nt.nice_max - small_nt.nice_min) < 0.1f, "small constant niceTicks tight range");
    CHECK(mf_chart_hit_series(series, 3, 5.0f, 5.0f, 0.0f).index == 1 &&
          mf_chart_hit_series(series, 3, 5.1f, 5.0f, 0.0f).index == -1, "hit_series max_dist==0 exact match");
    CHECK(mf_ohlc_is_bullish(&bars[0]) && !mf_ohlc_is_bullish(&bars[1]), "mf_ohlc_is_bullish helper");
    float pwx = 0.0f, pwy = 0.0f;
    CHECK(mf_graph_port_world_pos(&g, (uint32_t)p0o, &pwx, &pwy) &&
          fabsf(pwx - 100.0f) < 1e-4f && fabsf(pwy - 25.0f) < 1e-4f, "mf_graph_port_world_pos helper");
    g.edges[100].alive = true;
    g.edges[100].from_port = 999;
    g.edges[100].to_port = 999;
    CHECK(mf_graph_topo_sort(&g, topo, 8) == 3, "topo_sort guards corrupt OOB port indices");

    /* =====================================================================
     * 3. Universal Any-Style Design Tokens, Oklab Morphing & Safety Auditor
     * ===================================================================== */
    mf_safety_reset();
    for (uint32_t pid = 0; pid < MF_STYLE_PRESET_COUNT; pid++) {
        MfThemeSpec th = mf_style_preset(pid);
        CHECK(th.preset_id == pid && th.contrast_ratio >= 4.5f, "preset meets WCAG AA+");
    }
    MfThemeSpec brutal = mf_style_preset(MF_STYLE_NEOBRUTALIST);
    MfThemeSpec glass  = mf_style_preset(MF_STYLE_LIQUID_GLASS);
    MfThemeSpec aaa    = mf_style_preset(MF_STYLE_HIGH_CONTRAST_AAA);
    CHECK(brutal.hard_shadow && fabsf(brutal.border_width - 2.5f) < 1e-4f, "Neo-Brutalist tokens exact");
    CHECK(glass.backdrop_blur >= 20.0f && glass.material_style == MF_MATERIAL_BACKDROP_BLUR, "Liquid Glass tokens exact");
    CHECK(aaa.contrast_ratio >= 20.9f && mf_style_contrast_ratio(aaa.accent, aaa.surface) >= 7.0f,
          "High-Contrast AAA >= 7:1");

    MfThemeSpec morphed = mf_style_lerp(&glass, &brutal, 0.5f);
    CHECK(fabsf(morphed.border_width - 1.75f) < 1e-4f && isfinite(morphed.bg.r), "OKLCH style lerp smooth");
    CHECK(mf_srgb_to_oklch(morphed.accent).c > 0.10f, "OKLCH style lerp stays vivid");

    MfThemeSpec seeded = mf_style_from_oklch_seed(285.0f, 0.20f, true, MF_STYLE_NEOBRUTALIST);
    CHECK(seeded.hard_shadow && fabsf(seeded.border_width - 2.5f) < 1e-4f && seeded.contrast_ratio >= 7.0f,
          "mf_style_from_oklch_seed re-skins Neobrutalist with AAA contrast");

    StyleFaultSpy spy = { 0, 999 };
    mf_safety_set_fault_callback(style_fault_spy_cb, &spy);
    mf_safety_record_fault(MF_FAULT_BOUNDS_GUARD);
    CHECK(spy.count == 1 && spy.last_kind == MF_FAULT_BOUNDS_GUARD, "mf_safety_set_fault_callback fires");
    mf_safety_set_fault_callback(NULL, NULL);

    MfStyleStack stack;
    mf_style_stack_init(&stack, &glass);
    CHECK(mf_style_stack_depth(&stack) == 1, "style stack init depth 1");
    CHECK(!mf_style_stack_pop(&stack), "style stack underflow guarded");
    for (int i = 1; i < MF_STYLE_STACK_MAX_DEPTH; i++) {
        CHECK(mf_style_stack_push(&stack, &brutal), "style stack push within depth 16");
    }
    CHECK(!mf_style_stack_push(&stack, &aaa), "style stack overflow guarded");
    CHECK(stack.overflow_count == 1 && stack.underflow_count == 1, "stack overflow/underflow counted");
    CHECK(mf_style_stack_current(&stack).preset_id == MF_STYLE_NEOBRUTALIST, "style stack top preserved");

    /* Global lock-free safety & leak counters */
    mf_safety_track_resource(12);
    mf_safety_track_resource(-5);
    mf_safety_record_fault(MF_FAULT_NULL_GUARD);
    mf_safety_record_fault(MF_FAULT_NAN_GUARD);
    MfSafetyStats st = mf_safety_get_stats();
    CHECK(st.live_resources == 7 && st.peak_resources == 12, "resource live/peak tracking exact");
    CHECK(st.null_guard_hits >= 1 && st.nan_guard_hits >= 1 &&
          st.unbalanced_scopes >= 2 && st.bounds_guard_hits >= 1,
          "global safety fault counters exact");
    mf_safety_track_resource(-999);
    st = mf_safety_get_stats();
    CHECK(st.live_resources == 0 && st.stale_handle_rejects >= 1, "underflow clamped & flagged as stale handle");

    printf("test_svg_charts_style: %d checks PASSED\n", g_pass);
    return 0;
}
