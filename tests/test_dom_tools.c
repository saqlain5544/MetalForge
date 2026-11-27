#include "mf_dom_tools.h"

#include <math.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int g_pass = 0;
static int g_fail = 0;

#define CHECK(cond) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); \
        g_fail++; \
    } else { \
        g_pass++; \
    } \
} while (0)

#define CHECK_NEAR(a, b, eps) CHECK(fabsf((a) - (b)) <= (eps))

/* =========================================================================
 * 1. DOM Spatial Index (2D BVH Built Directly From Live Visible DOM Nodes)
 * ========================================================================= */
static void test_dom_bvh(void) {
    MfDom *dom = mf_dom_create();
    CHECK(dom != NULL);

    const char *html =
        "<div id=\"root\" style=\"display: grid; grid-template-columns: 100px 100px 100px; gap: 20px; padding: 10px;\">"
        "  <button id=\"n0\" style=\"height: 40px;\">First</button>"
        "  <button id=\"n1\" style=\"height: 40px;\">Second</button>"
        "  <button id=\"n2\" style=\"height: 40px;\">Third</button>"
        "  <div id=\"gone\" style=\"display: none; width: 100px; height: 40px;\">"
        "    <span id=\"gone_child\" style=\"width: 40px; height: 20px;\">Hidden</span>"
        "  </div>"
        "</div>";

    uint32_t root = mf_dom_mount_html_cstr(dom, MF_DOM_INVALID, html);
    CHECK(root != MF_DOM_INVALID);
    mf_dom_update_and_layout(dom, 500.0f, 300.0f, 1.0f / 60.0f);

    uint32_t n0 = mf_dom_get_by_id(dom, "n0");
    uint32_t n1 = mf_dom_get_by_id(dom, "n1");
    uint32_t n2 = mf_dom_get_by_id(dom, "n2");
    uint32_t gone = mf_dom_get_by_id(dom, "gone");
    uint32_t gone_child = mf_dom_get_by_id(dom, "gone_child");
    CHECK(n0 != MF_DOM_INVALID && n1 != MF_DOM_INVALID && n2 != MF_DOM_INVALID);

    MfBvh2D *bvh = mf_dom_bvh_create();
    CHECK(bvh != NULL);
    uint32_t indexed = mf_dom_bvh_build_from_dom(dom, bvh);
    /* root + n0 + n1 + n2 = 4 (display:none subtree excluded) */
    CHECK(indexed == 4u);
    CHECK(mf_dom_bvh_item_count(bvh) == 4u);

    /* Rect query targeting n1's border_box */
    MfRect b1 = mf_dom_get_layout(dom, n1).border_box;
    MfRect probe = { b1.x + 10.0f, b1.y + 10.0f, 10.0f, 10.0f };
    uint32_t hits[16];
    uint32_t hit_n = mf_dom_bvh_query_rect(bvh, probe, hits, 16);
    bool saw_n1 = false, saw_gone = false;
    for (uint32_t i = 0; i < hit_n; i++) {
        if (hits[i] == n1) saw_n1 = true;
        if (hits[i] == gone || hits[i] == gone_child) saw_gone = true;
    }
    CHECK(saw_n1);
    CHECK(!saw_gone);

    /* Raycast from left into n0..n2 using custom node bounds so root does not enclose origin */
    MfRect boxes[3] = {
        mf_dom_get_layout(dom, n0).border_box,
        mf_dom_get_layout(dom, n1).border_box,
        mf_dom_get_layout(dom, n2).border_box
    };
    uint32_t box_ids[3] = { n0, n1, n2 };
    mf_dom_bvh_build(bvh, boxes, box_ids, 3);
    uint32_t hit_id = MF_DOM_INVALID;
    float hit_t = -1.0f;
    CHECK(mf_dom_bvh_raycast(bvh, boxes[0].x - 50.0f, boxes[0].y + 15.0f, 1.0f, 0.0f, 500.0f, &hit_id, &hit_t));
    CHECK(hit_id == n0);
    CHECK(hit_t > 0.0f && hit_t < 60.0f);

    /* Visual AABB variant & NULL safety */
    CHECK(mf_dom_bvh_build_from_dom_visual(dom, bvh) == 4u);
    CHECK(mf_dom_bvh_build_from_dom(NULL, bvh) == 0u);
    CHECK(mf_dom_bvh_item_count(bvh) == 0u);
    CHECK(mf_dom_bvh_build_from_dom(dom, NULL) == 0u);

    mf_dom_bvh_destroy(bvh);
    mf_dom_bvh_destroy(NULL);
    mf_dom_destroy(dom);
}

/* =========================================================================
 * 2. DOM Physics & Effects Bridges (XPBD Sync, Particles, Ripples, Shake)
 * ========================================================================= */
static void test_dom_physics_and_effects(void) {
    MfDom *dom = mf_dom_create();
    CHECK(dom != NULL);

    const char *html =
        "<div id=\"stage\" style=\"width: 400px; height: 300px;\">"
        "  <div id=\"p0\" style=\"width: 24px; height: 24px;\"></div>"
        "  <div id=\"p1\" style=\"width: 24px; height: 24px;\"></div>"
        "  <div id=\"p2\" style=\"width: 24px; height: 24px;\"></div>"
        "</div>";
    CHECK(mf_dom_mount_html_cstr(dom, MF_DOM_INVALID, html) != MF_DOM_INVALID);
    mf_dom_update_and_layout(dom, 400.0f, 300.0f, 1.0f / 60.0f);

    uint32_t ids[3] = {
        mf_dom_get_by_id(dom, "p0"),
        mf_dom_get_by_id(dom, "p1"),
        mf_dom_get_by_id(dom, "p2")
    };
    MfRect p2_before = mf_dom_get_layout(dom, ids[2]).visual_aabb;

    MfXpbdWorld *world = mf_dom_xpbd_create(0.0f, 980.0f, 0.15f);
    CHECK(world != NULL);
    MfRect bounds = { 0.0f, 0.0f, 400.0f, 300.0f };
    mf_dom_xpbd_set_bounds(world, bounds, 0.4f);

    uint32_t n = mf_dom_xpbd_reset_chain(world, 20.0f, 20.0f, 32.0f, 3, 1.0f, 8.0f, 0.0001f, true);
    CHECK(n == 3u);
    CHECK(world->particles[0].pinned);
    CHECK(!world->particles[2].pinned);

    mf_dom_xpbd_impulse(world, 2, 80.0f, 120.0f);
    for (int f = 0; f < 10; f++) {
        mf_dom_xpbd_step(world, 1.0f / 60.0f, 4);
    }
    CHECK(world->particles[2].y > 25.0f);

    uint32_t synced = mf_dom_xpbd_sync_nodes(dom, world, ids, 3, 10.0f, 15.0f);
    CHECK(synced == 3u);
    mf_dom_update_and_layout(dom, 400.0f, 300.0f, 1.0f / 60.0f);
    MfRect p2_after = mf_dom_get_layout(dom, ids[2]).visual_aabb;
    /* Width preserved (inline CSS did not clobber width/height) and node translated */
    CHECK_NEAR(p2_after.w, 24.0f, 1.0f);
    CHECK(p2_after.y > p2_before.y + 10.0f);

    /* NaN/NULL guard */
    CHECK(mf_dom_xpbd_sync_nodes(dom, world, ids, 3, NAN, INFINITY) == 3u);
    CHECK(mf_dom_xpbd_sync_nodes(NULL, world, ids, 3, 0.0f, 0.0f) == 0u);
    mf_dom_xpbd_destroy(world);

    /* Particles */
    MfParticlePool *pp = mf_dom_particles_create(12345u);
    CHECK(pp != NULL);
    mf_dom_particles_burst(pp, 100.0f, 100.0f, 12, 40.0f, 140.0f, 5.0f, 0.4f, 200.0f, 0.2f, 0.8f, 1.0f);
    CHECK(mf_dom_particles_active_count(pp) == 12u);
    mf_dom_particles_confetti(pp, 150.0f, 150.0f, 10);
    CHECK(mf_dom_particles_active_count(pp) == 22u);
    CHECK(mf_dom_particles_step(pp, 0.016f));
    for (int i = 0; i < 120; i++) mf_dom_particles_step(pp, 0.05f);
    CHECK(mf_dom_particles_active_count(pp) == 0u);
    mf_dom_particles_destroy(pp);

    /* Ripples */
    MfRipplePool *rp = mf_dom_ripples_create();
    CHECK(rp != NULL);
    mf_dom_ripples_spawn(rp, 80.0f, 60.0f, 64.0f, 0.25f, 0.3f, 0.7f, 1.0f, 0.8f);
    CHECK(mf_dom_ripples_active_count(rp) == 1u);
    CHECK(mf_dom_ripples_step(rp, 0.05f));
    CHECK(!mf_dom_ripples_step(rp, 0.5f));
    CHECK(mf_dom_ripples_active_count(rp) == 0u);
    mf_dom_ripples_destroy(rp);

    /* Shake & DOM shake bridge */
    MfShake sh = {0};
    mf_dom_shake_trigger(&sh, 0.9f, 26.0f, 4.0f);
    CHECK(mf_dom_shake_step(&sh, 0.016f));
    CHECK(mf_dom_shake_apply_node(dom, ids[0], &sh, 0.016f));
    CHECK(!mf_dom_shake_apply_node(dom, ids[0], &sh, 2.0f));
    CHECK_NEAR(sh.offset_x, 0.0f, 1e-5f);

    mf_dom_destroy(dom);
}

/* =========================================================================
 * 3. Tool Factories: Canvas, Node-Graph, Code Editor, SVG, Charts, Signals
 * ========================================================================= */
static MfSignalValue double_f32_compute(const MfSignalStore *store, MfSignalId self_id, void *ctx) {
    (void)self_id;
    MfSignalId src = *(const MfSignalId *)ctx;
    float v = mf_dom_signal_get_f32(store, src, 0.0f);
    MfSignalValue out;
    memset(&out, 0, sizeof(out));
    out.kind = MF_SIG_F32;
    out.byte_len = 4;
    out.data.f32_val = v * 2.0f;
    return out;
}

static int g_sig_observer_calls = 0;
static float g_sig_observer_last = 0.0f;
static void on_sig_changed(MfSignalStore *store, MfSignalId id, const MfSignalValue *val, void *ctx) {
    (void)store;
    (void)id;
    (void)ctx;
    g_sig_observer_calls++;
    if (val && val->kind == MF_SIG_F32) {
        g_sig_observer_last = val->data.f32_val;
    }
}

static void test_dom_tools_factories(void) {
    /* 3a. Canvas */
    MfCanvas *cv = mf_dom_canvas_create();
    CHECK(cv != NULL);
    CHECK(mf_dom_canvas_set_tool(cv, MF_CANVAS_TOOL_GLOW_BRUSH));
    CHECK(cv->active_brush.tool == MF_CANVAS_TOOL_GLOW_BRUSH);
    CHECK(!mf_dom_canvas_set_tool(cv, (MfCanvasTool)999));
    CHECK(mf_dom_canvas_set_color(cv, 0.1f, 0.6f, 1.0f, 0.9f));
    CHECK(mf_dom_canvas_set_brush_size(cv, 8.0f));
    CHECK(mf_dom_canvas_stroke_begin(cv, 10.0f, 10.0f, 0.8f));
    CHECK(mf_dom_canvas_stroke_point(cv, 60.0f, 45.0f, 0.9f, false));
    CHECK(mf_dom_canvas_stroke_end(cv));
    CHECK(mf_dom_canvas_stroke_count(cv) == 1u);
    CHECK(mf_dom_canvas_undo(cv));
    CHECK(mf_dom_canvas_redo(cv));

    char svg_buf[4096];
    size_t svg_len = 0;
    CHECK(mf_dom_canvas_export_svg(cv, svg_buf, sizeof(svg_buf), &svg_len));
    CHECK(svg_len > 20 && strstr(svg_buf, "<svg") != NULL);
    /* NaN resilience */
    CHECK(mf_dom_canvas_set_color(cv, NAN, INFINITY, -5.0f, NAN));
    CHECK(cv->active_brush.color[0] >= 0.0f && cv->active_brush.color[0] <= 1.0f);
    CHECK(cv->active_brush.color[3] >= 0.0f && cv->active_brush.color[3] <= 1.0f);
    mf_dom_canvas_destroy(cv);

    /* 3b. Node-Graph */
    MfNodeGraph *gr = mf_dom_graph_create();
    CHECK(gr != NULL);
    int32_t gn0 = mf_dom_graph_add_node(gr, 0.0f, 0.0f, 120.0f, 60.0f, 1u);
    int32_t gn1 = mf_dom_graph_add_node(gr, 220.0f, 0.0f, 120.0f, 60.0f, 2u);
    CHECK(gn0 >= 0 && gn1 >= 0);
    int32_t p0_out = mf_dom_graph_add_port(gr, (uint32_t)gn0, MF_PORT_OUTPUT, 7u, 120.0f, 30.0f);
    int32_t p1_in  = mf_dom_graph_add_port(gr, (uint32_t)gn1, MF_PORT_INPUT, 7u, 0.0f, 30.0f);
    int32_t p1_out = mf_dom_graph_add_port(gr, (uint32_t)gn1, MF_PORT_OUTPUT, 7u, 120.0f, 30.0f);
    int32_t p0_in  = mf_dom_graph_add_port(gr, (uint32_t)gn0, MF_PORT_INPUT, 7u, 0.0f, 30.0f);
    int32_t edge   = mf_dom_graph_add_edge(gr, (uint32_t)p0_out, (uint32_t)p1_in);
    CHECK(edge >= 0);
    /* Cycle must be rejected */
    CHECK(mf_dom_graph_add_edge(gr, (uint32_t)p1_out, (uint32_t)p0_in) == -1);
    uint32_t order[8];
    CHECK(mf_dom_graph_topo_sort(gr, order, 8) == 2u);
    CHECK(order[0] == (uint32_t)gn0 && order[1] == (uint32_t)gn1);
    CHECK(mf_dom_graph_hit_node(gr, 260.0f, 25.0f) == gn1);
    CHECK(mf_dom_graph_remove_edge(gr, (uint32_t)edge));
    CHECK(mf_dom_graph_remove_node(gr, (uint32_t)gn1));
    mf_dom_graph_destroy(gr);

    /* 3c. Gap-Buffer Code Editor */
    MfTextBuffer *ed = mf_dom_editor_create(4096);
    CHECK(ed != NULL);
    CHECK(mf_dom_editor_set_text_cstr(ed, "const x: f32 = 42.0;\nreturn x;"));
    CHECK(mf_dom_editor_line_count(ed) == 2u);
    size_t match_pos = 0;
    CHECK(mf_dom_editor_find(ed, "42.0", 4, 0, true, &match_pos));
    CHECK(match_pos == 15u);
    CHECK(mf_dom_editor_delete_range(ed, 15, 4));
    CHECK(mf_dom_editor_insert_cstr(ed, "99.5"));
    char txt[128];
    size_t txt_len = mf_dom_editor_get_text(ed, txt, sizeof(txt));
    CHECK(txt_len > 0 && strstr(txt, "99.5") != NULL);
    CHECK(mf_dom_editor_undo(ed));
    CHECK(mf_dom_editor_redo(ed));

    MfSyntaxToken toks[32];
    bool in_bc = false;
    const char *zline = "pub fn main() void { const v: u32 = 7; }";
    uint32_t ntok = mf_dom_editor_tokenize_line(MF_LANG_ZIG, zline, strlen(zline), false, toks, 32, &in_bc);
    CHECK(ntok >= 6u && !in_bc);
    mf_dom_editor_destroy(ed);

    /* 3d. SVG */
    MfSvgDoc *sdoc = mf_dom_svg_doc_create();
    CHECK(sdoc != NULL);
    const char *xml = "<svg viewBox=\"0 0 24 24\"><rect x=\"2\" y=\"2\" width=\"20\" height=\"20\" fill=\"#38bdf8\"/></svg>";
    CHECK(mf_dom_svg_parse_doc_cstr(xml, sdoc));
    CHECK(sdoc->shape_count == 1u);

    CHECK(mf_dom_svg_icon_id("play") == MF_ICON_PLAY);
    CHECK(mf_dom_svg_icon_id("CHEVRON_RIGHT") == MF_ICON_CHEVRON_RIGHT);
    CHECK(mf_dom_svg_icon_id("chevron-down") == MF_ICON_CHEVRON_DOWN);
    CHECK(mf_dom_svg_icon_id("sparkles") == MF_ICON_SPARKLES);
    CHECK(mf_dom_svg_icon_id("unknown-icon") == -1);
    CHECK(mf_dom_svg_icon_id(NULL) == -1);

    const char *star_d = mf_dom_svg_builtin_icon(MF_ICON_STAR);
    CHECK(star_d != NULL);
    MfSvgPoint pverts[256];
    MfSvgSubpath psubs[16];
    MfSvgPathResult pr = mf_dom_svg_parse_path(star_d, strlen(star_d), 0.25f, pverts, 256, psubs, 16);
    CHECK(pr.valid && pr.vertex_count >= 10u);

    MfSvgStrokeVertex sverts[512];
    uint32_t sindices[1024];
    MfSvgStrokeResult sr = mf_dom_svg_tessellate(pverts, pr.vertex_count, true, 2.0f,
                                                 MF_SVG_JOIN_ROUND, MF_SVG_CAP_ROUND,
                                                 4.0f, 1.0f, sverts, 512, sindices, 1024);
    CHECK(sr.vertex_count > 0u && sr.index_count > 0u);
    mf_dom_svg_doc_destroy(sdoc);

    /* 3e. Charts & Radix-2 Real FFT */
    float sig[256];
    for (uint32_t i = 0; i < 256; i++) {
        sig[i] = sinf(2.0f * 3.14159265f * 8.0f * (float)i / 256.0f);
    }
    MfChartPoint down[32];
    CHECK(mf_dom_chart_lttb(NULL, sig, 256, 32, down) == 32u);
    float fft_lin[129], fft_db[129];
    CHECK(mf_dom_chart_fft(sig, 256, true, fft_lin, fft_db) == 129u);
    CHECK(fft_lin[8] > 0.8f);
    MfNiceTicks ticks = mf_dom_chart_nice_ticks(-12.3f, 98.7f, 6);
    CHECK(ticks.valid && ticks.nice_min <= -12.3f && ticks.nice_max >= 98.7f);
    MfChartHit hit = mf_dom_chart_hit_series(down, 32, down[5].x, down[5].y, 2.0f);
    CHECK(hit.index == 5);

    /* 3f. Reactive Signal Store */
    MfSignalStore *store = mf_dom_signal_store_create();
    CHECK(store != NULL);
    g_sig_observer_calls = 0;
    g_sig_observer_last = 0.0f;
    MfSignalId s_base = mf_dom_signal_create_f32(store, 10.0f);
    MfSignalId s_dbl  = mf_dom_signal_create_computed(store, double_f32_compute, &s_base);
    CHECK(mf_dom_signal_add_dep(store, s_dbl, s_base));
    uint32_t obs = mf_dom_signal_subscribe(store, s_dbl, on_sig_changed, NULL);
    CHECK(obs != MF_OBSERVER_INVALID);
    CHECK(mf_dom_signal_set_f32(store, s_base, 25.0f));
    CHECK(mf_dom_signal_flush(store) == 1u);
    CHECK(g_sig_observer_calls == 1 && fabsf(g_sig_observer_last - 50.0f) < 1e-4f);
    CHECK_NEAR(mf_dom_signal_get_f32(store, s_dbl, 0.0f), 50.0f, 1e-4f);
    CHECK(mf_dom_signal_unsubscribe(store, obs));
    /* Verify mf_dom_signal_store_* aliases */
    MfSignalId s_alias = mf_dom_signal_store_create_f32(store, 3.0f);
    CHECK(mf_dom_signal_store_set_f32(store, s_alias, 7.5f));
    CHECK_NEAR(mf_dom_signal_store_get_f32(store, s_alias, 0.0f), 7.5f, 1e-4f);
    (void)mf_dom_signal_store_flush(store);
    mf_dom_signal_store_destroy(store);
}

/* =========================================================================
 * 4. Audio DSP, FX Rack, SampleBank & Live Spectrum Bridge
 * ========================================================================= */
static void test_dom_audio(void) {
    mf_dom_audio_reset_voices();
    mf_dom_audio_set_muted(false);
    mf_dom_audio_set_master_gain(0.85f);
    mf_dom_audio_set_bus_gain(MF_AUDIO_BUS_MASTER, 1.0f, 0.0f, false);
    mf_dom_audio_set_bus_gain(MF_AUDIO_BUS_MUSIC, 1.0f, 0.0f, false);
    mf_dom_audio_set_bus_gain(MF_AUDIO_BUS_SFX, 1.0f, 0.0f, false);
    mf_dom_audio_set_eq(1.5f, 0.0f, 1.0f);
    mf_dom_audio_set_reverb(0.4f, 0.5f, 0.15f);
    mf_dom_audio_set_delay(40.0f, 0.25f, 0.1f);
    mf_dom_audio_set_compressor(-6.0f, 3.0f, 5.0f, 60.0f, 0.0f);

    mf_dom_audio_play_tone(880.0f, 880.0f, 0.05f, 0.4f, 0.0f, 0.0f);
    mf_dom_audio_play_pluck(60.0f, 0.5f, 0.8f, -0.2f, 0.3f);
    mf_dom_audio_play_fm(64.0f, 2.0f, 1.5f, 0.2f, 0.2f, 0.25f);
    mf_dom_audio_play_pad(57.0f, 10.0f, 1800.0f, 0.01f, 0.05f, 0.0f, 0.2f);
    mf_dom_audio_play_sfx(MF_SFX_TACTILE, 1.0f, 0.0f);

    float buf_l[512], buf_r[512];
    mf_dom_audio_render_offline(buf_l, buf_r, 512);
    float peak = 0.0f;
    for (int i = 0; i < 512; i++) {
        CHECK(isfinite(buf_l[i]) && isfinite(buf_r[i]));
        if (fabsf(buf_l[i]) > peak) peak = fabsf(buf_l[i]);
    }
    CHECK(peak > 0.02f);

    float scope[MF_AUDIO_SCOPE_LEN];
    float pl = 0.0f, pr = 0.0f;
    CHECK(mf_dom_audio_get_scope(scope, MF_AUDIO_SCOPE_LEN, &pl, &pr) == MF_AUDIO_SCOPE_LEN);
    CHECK(pl > 0.01f);

    float spec_lin[129], spec_db[129];
    CHECK(mf_dom_audio_get_spectrum(spec_lin, spec_db, 256) == 129u);
    CHECK(mf_dom_audio_get_spectrum(spec_lin, spec_db, 0) == 129u);
    CHECK(mf_dom_audio_get_spectrum(spec_lin, spec_db, 100) == 0u);
    float spec_max = 0.0f;
    for (int i = 0; i < 129; i++) {
        CHECK(isfinite(spec_lin[i]) && isfinite(spec_db[i]));
        if (spec_lin[i] > spec_max) spec_max = spec_lin[i];
    }
    CHECK(spec_max > 0.001f);

    /* SampleBank WAV load / play / stop / pool free frames */
    size_t wav_len = 0;
    (void)mf_dom_audio_generate_demo_wav(NULL, 0, &wav_len);
    CHECK(wav_len > 44);
    uint8_t *wav_buf = (uint8_t *)malloc(wav_len);
    CHECK(wav_buf != NULL);
    CHECK(mf_dom_audio_generate_demo_wav(wav_buf, wav_len, &wav_len));
    uint32_t free_before = mf_dom_audio_sample_pool_free_frames();
    MfSampleHandle sh = mf_dom_audio_load_wav(wav_buf, wav_len);
    CHECK(mf_dom_audio_sample_is_valid(sh));
    CHECK(mf_dom_audio_sample_pool_free_frames() < free_before);
    mf_dom_audio_play_sample(sh, MF_AUDIO_BUS_SFX, 0.5f, 0.0f, 1.0f, false);
    mf_dom_audio_render_offline(buf_l, buf_r, 256);
    mf_dom_audio_stop_sample(sh);
    CHECK(!mf_dom_audio_sample_is_valid(sh));
    free(wav_buf);

    /* Reset audio FX cleanly */
    mf_dom_audio_set_eq(0.0f, 0.0f, 0.0f);
    mf_dom_audio_set_reverb(0.0f, 0.5f, 0.0f);
    mf_dom_audio_set_delay(0.0f, 0.0f, 0.0f);
    mf_dom_audio_set_compressor(0.0f, 1.0f, 5.0f, 80.0f, 0.0f);
    mf_dom_audio_reset_voices();
}

/* =========================================================================
 * 5. OKLCH, Style Specs, Keymap, Virtual List, Profiler & Safety
 * ========================================================================= */
static atomic_uint g_fault_cb_hits = 0;
static void on_test_fault(uint32_t kind, void *ud) {
    (void)kind;
    (void)ud;
    atomic_fetch_add(&g_fault_cb_hits, 1);
}

static void test_dom_color_keymap_vlist_telemetry(void) {
    /* OKLCH & Style */
    MfOklch blue = { 0.62f, 0.20f, 255.0f, 1.0f };
    MfColor4 srgb = mf_dom_oklch_to_srgb(blue);
    MfOklch rt = mf_dom_oklch_from_srgb(srgb);
    CHECK_NEAR(rt.l, blue.l, 0.03f);
    MfColor4 black = { 0.0f, 0.0f, 0.0f, 1.0f };
    MfColor4 white = { 1.0f, 1.0f, 1.0f, 1.0f };
    MfColor4 mid = mf_dom_oklch_mix(black, white, 0.5f);
    CHECK(mid.r > 0.1f && mid.r < 0.9f);
    CHECK(mf_dom_oklch_contrast_wcag(white, black) > 20.0f);
    CHECK(fabsf(mf_dom_oklch_contrast_apca(white, black)) > 90.0f);
    MfOklch dark_fg = { 0.25f, 0.05f, 250.0f, 1.0f };
    MfOklch fixed_fg = mf_dom_oklch_ensure_contrast(dark_fg, black, 4.5f);
    CHECK(mf_dom_oklch_contrast_wcag(mf_dom_oklch_to_srgb(fixed_fg), black) >= 4.45f);
    MfColor4 ramp[11];
    mf_dom_oklch_tonal_ramp(255.0f, 0.16f, ramp);
    CHECK(ramp[0].r > ramp[10].r);
    MfOklchPalette pal = mf_dom_oklch_palette_from_seed(255.0f, 0.18f, true);
    CHECK(mf_dom_oklch_contrast_wcag(pal.ink_primary, pal.bg) >= 4.5f);

    MfThemeSpec s0 = mf_dom_style_preset_spec(MF_STYLE_LIQUID_GLASS);
    MfThemeSpec s1 = mf_dom_style_from_oklch_seed(145.0f, 0.18f, true, MF_STYLE_CYBERPUNK_HUD);
    MfThemeSpec sm = mf_dom_style_lerp(&s0, &s1, 0.5f);
    CHECK(isfinite(sm.radius_md) && sm.radius_md >= 0.0f);

    /* Chord Keymap */
    MfKeymap km;
    mf_dom_keymap_init(&km);
    mf_dom_keymap_set_timeout(&km, 1000u);
    CHECK(mf_dom_keymap_bind_single(&km, "global", mf_keystroke('S', MF_MOD_CMD), 101u, "Save"));
    CHECK(mf_dom_keymap_bind_chord(&km, "editor",
                                   mf_keystroke('K', MF_MOD_CMD),
                                   mf_keystroke('C', MF_MOD_CMD), 202u, "Comment"));
    uint32_t act = 0;
    CHECK(mf_dom_keymap_dispatch(&km, "editor", mf_keystroke('S', MF_MOD_CMD), 100u, &act) == MF_KEYMAP_MATCHED);
    CHECK(act == 101u);
    CHECK(mf_dom_keymap_dispatch(&km, "editor", mf_keystroke('K', MF_MOD_CMD), 200u, &act) == MF_KEYMAP_PENDING_CHORD);
    CHECK(mf_dom_keymap_dispatch(&km, "editor", mf_keystroke('C', MF_MOD_CMD), 500u, &act) == MF_KEYMAP_MATCHED);
    CHECK(act == 202u);

    /* Virtual List & Split Pane */
    MfVirtualRange vr = mf_dom_vlist_visible_range(300.0f, 100000.0f, 25.0f, 1000000u, 2u);
    CHECK(vr.first_idx == 3998u && vr.last_idx == 4014u);
    MfRect vp = { 10.0f, 20.0f, 320.0f, 300.0f };
    MfRect rr = mf_dom_vlist_row_rect(vp, 100000.0f, 25.0f, 4000u);
    CHECK_NEAR(rr.x, 10.0f, 1e-4f);
    CHECK_NEAR(rr.y, 20.0f, 1e-4f);
    CHECK_NEAR(rr.h, 25.0f, 1e-4f);
    MfRect bad_rr = mf_dom_vlist_row_rect(vp, NAN, 25.0f, 0u);
    CHECK_NEAR(bad_rr.w, 0.0f, 1e-5f);
    MfSplitPaneResult sp = mf_dom_layout_split_pane(vp, 0.5f, 40.0f, 40.0f, 6.0f, true);
    CHECK(sp.pane_a.w > 40.0f && sp.pane_b.w > 40.0f);

    /* Profiler */
    MfFrameProfiler prof;
    mf_dom_profiler_init(&prof);
    mf_dom_profiler_begin_frame(&prof);
    int32_t sidx = mf_dom_profiler_begin_span(&prof, "dom_layout");
    CHECK(sidx == 0);
    CHECK(mf_dom_profiler_end_span(&prof, sidx) >= 0.0f);
    CHECK(mf_dom_profiler_end_frame(&prof) >= 0.0f);
    MfProfilerStats pst = mf_dom_profiler_stats(&prof);
    CHECK(pst.total_frames == 1u && mf_dom_profiler_last_span_count(&prof) == 1u);

    /* Safety Auditor */
    mf_dom_safety_reset();
    atomic_store(&g_fault_cb_hits, 0u);
    mf_dom_safety_set_fault_callback(on_test_fault, NULL);
    mf_dom_safety_record_fault(MF_FAULT_NAN_GUARD);
    MfSafetyStats sst = mf_dom_safety_stats();
    CHECK(sst.nan_guard_hits == 1u && atomic_load(&g_fault_cb_hits) == 1u);
    mf_dom_safety_set_fault_callback(NULL, NULL);
    mf_dom_safety_reset();
}

/* =========================================================================
 * 6. Memory Pools, Concurrency, SIMD, Geometry, Math, UTF-8 & Version
 * ========================================================================= */
static void par_fill_fn(size_t start, size_t end, void *ctx) {
    uint32_t *arr = (uint32_t *)ctx;
    for (size_t i = start; i < end; i++) {
        arr[i] = (uint32_t)(i * 3u + 1u);
    }
}

static void test_dom_core_subsystems(void) {
    /* Memory Pools */
    MfFrameArena fa;
    CHECK(mf_dom_mem_frame_arena_init(&fa, 4096));
    void *p = mf_dom_mem_frame_arena_alloc(&fa, 128, 16);
    CHECK(p != NULL && mf_dom_mem_frame_arena_used(&fa) >= 128);
    mf_dom_mem_frame_arena_flip(&fa);
    CHECK(mf_dom_mem_frame_arena_used(&fa) == 0);
    mf_dom_mem_frame_arena_destroy(&fa);

    MfSlabPool *slab = mf_dom_mem_slab_pool_create(64, 16);
    CHECK(slab != NULL);
    void *sptr = NULL;
    MfSlabHandle sh = mf_dom_mem_slab_pool_alloc(slab, &sptr);
    CHECK(mf_slab_handle_is_valid(sh) && sptr != NULL);
    CHECK(mf_dom_mem_slab_pool_verify(slab));
    CHECK(mf_dom_mem_slab_pool_free(slab, sh));
    mf_dom_mem_slab_pool_destroy(slab);

    MfSmallBlockPool *sb = mf_dom_mem_sballoc_init(8);
    CHECK(sb != NULL);
    void *sb_p = mf_dom_mem_sballoc_alloc(sb, 48);
    CHECK(sb_p != NULL && mf_dom_mem_sballoc_verify(sb));
    CHECK(mf_dom_mem_sballoc_free(sb, sb_p));
    mf_dom_mem_sballoc_destroy(sb);

    MfStringInterner *si = mf_dom_mem_intern_create(4096, 64);
    CHECK(si != NULL);
    uint32_t id1 = mf_dom_mem_intern_cstr(si, "metalforge");
    uint32_t id2 = mf_dom_mem_intern_cstr(si, "metalforge");
    CHECK(id1 != MF_INTERN_INVALID && id1 == id2);
    mf_dom_mem_intern_destroy(si);

    /* Concurrency, Radix Sort & Prefix Scan */
    uint32_t keys[4] = { 30, 10, 40, 20 };
    uint32_t pays[4] = { 3, 1, 4, 2 };
    uint32_t sk[4], sp[4];
    mf_dom_conc_radix_sort_u32_pairs(keys, pays, 4, sk, sp);
    CHECK(keys[0] == 10 && keys[3] == 40 && pays[0] == 1 && pays[3] == 4);

    float fin[4] = { 1.0f, 2.0f, 3.0f, 4.0f }, fout[4];
    CHECK_NEAR(mf_dom_conc_scan_exclusive_f32(fin, fout, 4), 10.0f, 1e-4f);
    CHECK_NEAR(fout[3], 6.0f, 1e-4f);
    uint32_t uin[4] = { 2, 5, 7, 1 }, uout[4];
    CHECK(mf_dom_conc_scan_exclusive_u32(uin, uout, 4) == 15u && uout[2] == 7u);

    MfJobPool *jp = mf_dom_conc_job_pool_create(2);
    CHECK(jp != NULL);
    uint32_t par_arr[256] = {0};
    mf_dom_conc_job_pool_parallel_for(jp, 256, 32, par_fill_fn, par_arr);
    CHECK(par_arr[0] == 1u && par_arr[255] == 766u);
    mf_dom_conc_job_pool_destroy(jp);

    MfMpscQueue *mq = mf_dom_conc_mpsc_create();
    CHECK(mq != NULL);
    MfMpscMsg m_in = { 7u, 1u, 99u, NULL }, m_out = {0};
    CHECK(mf_dom_conc_mpsc_push(mq, m_in));
    CHECK(mf_dom_conc_mpsc_pop(mq, &m_out) && m_out.tag == 99u);
    mf_dom_conc_mpsc_destroy(mq);

    MfWorkStealingDeque *dq = mf_dom_conc_wsdeque_init();
    CHECK(dq != NULL);
    CHECK(mf_dom_conc_wsdeque_push(dq, 11u));
    CHECK(mf_dom_conc_wsdeque_push(dq, 22u));
    uint64_t val = 0;
    CHECK(mf_dom_conc_wsdeque_steal(dq, &val) && val == 11u);
    CHECK(mf_dom_conc_wsdeque_pop(dq, &val) && val == 22u);
    mf_dom_conc_wsdeque_destroy(dq);

    /* SIMD */
    CHECK(mf_dom_simd_is_ascii((const uint8_t *)"MetalForge1234567890", 20));
    float va[4] = { 1.0f, 2.0f, 3.0f, 4.0f };
    float vb[4] = { 4.0f, 3.0f, 2.0f, 1.0f };
    CHECK_NEAR(mf_dom_simd_dot_f32(va, vb, 4), 20.0f, 1e-4f);
    float mn = 0.0f, mx = 0.0f;
    CHECK(mf_dom_simd_minmax_f32(va, 4, &mn, &mx) && mn == 1.0f && mx == 4.0f);
    MfRect rects[2] = { { 10.0f, 10.0f, 20.0f, 20.0f }, { 500.0f, 500.0f, 10.0f, 10.0f } };
    MfRect clip = { 0.0f, 0.0f, 100.0f, 100.0f };
    uint8_t vis[2] = {0};
    CHECK(mf_dom_simd_cull_rects(rects, 2, clip, vis) == 1u && vis[0] == 1u && vis[1] == 0u);
    MfColor4 c0 = { 0.0f, 0.0f, 0.0f, 1.0f }, c1 = { 1.0f, 1.0f, 1.0f, 1.0f };
    MfColor4 cl = mf_dom_simd_color_lerp(c0, c1, 0.5f);
    CHECK(cl.r > 0.1f && cl.r < 0.9f);

    /* Geometry & One-Euro Filter */
    CHECK(mf_dom_geom_orient2d(0.0, 0.0, 1.0, 0.0, 0.0, 1.0) > 0.0);
    MfVec2 sq[4] = { {0, 0}, {10, 0}, {10, 10}, {0, 10} };
    CHECK(mf_dom_geom_point_in_poly(5.0f, 5.0f, sq, 4));
    MfVec2 hull[8];
    CHECK(mf_dom_geom_convex_hull(sq, 4, hull, 8) == 4u);
    MfVec2 line[3] = { {0, 0}, {5, 0.05f}, {10, 0} }, simp[3];
    CHECK(mf_dom_geom_simplify_rdp(line, 3, 0.5f, simp, 3) == 2u);
    CHECK(mf_dom_geom_sdf_rounded_box(0.0f, 0.0f, 10.0f, 10.0f, 2.0f) < 0.0f);
    CHECK(mf_dom_geom_sdf_smin(1.0f, 1.0f, 0.5f) < 1.0f);
    MfOneEuroFilter oef;
    mf_dom_geom_one_euro_init(&oef, 1.0f, 0.05f, 1.0f);
    CHECK_NEAR(mf_dom_geom_one_euro_filter(&oef, 10.0f, 0.016f), 10.0f, 1e-4f);
    float f2 = mf_dom_geom_one_euro_filter(&oef, 12.0f, 0.016f);
    CHECK(f2 > 10.0f && f2 < 12.0f);

    /* Math & Ring Buffer */
    MfKalman1D kf;
    mf_dom_math_kalman_init(&kf, 0.1f, 1.0f, 3.0f);
    CHECK(mf_dom_math_kalman_update(&kf, 10.0f));
    CHECK(mf_dom_math_kalman_update(&kf, 10.2f));
    float lx[3] = { 0.0f, 1.0f, 2.0f }, ly[3] = { 2.0f, 5.0f, 8.0f };
    MfLinearFit lf = mf_dom_math_wls_fit(lx, ly, NULL, 3);
    CHECK(lf.valid && fabsf(lf.slope - 3.0f) < 1e-3f && fabsf(lf.intercept - 2.0f) < 1e-3f);
    CHECK(mf_dom_math_fnv1a("abc", 3, 0) == mf_dom_math_fnv1a("abc", 3, 0));

    MfRingBuf rb;
    mf_dom_math_ring_init(&rb, 8, 0.25f);
    mf_dom_math_ring_push(&rb, 10.0f);
    mf_dom_math_ring_push(&rb, 20.0f);
    mf_dom_math_ring_push(&rb, 30.0f);
    float popped = 0.0f;
    CHECK(mf_dom_math_ring_pop(&rb, &popped) && fabsf(popped - 30.0f) < 1e-4f);
    CHECK_NEAR(mf_dom_math_ring_mean(&rb), 15.0f, 1e-4f);
    CHECK(mf_dom_math_ring_pop(&rb, &popped) && fabsf(popped - 20.0f) < 1e-4f);
    CHECK(mf_dom_math_ring_pop(&rb, &popped) && fabsf(popped - 10.0f) < 1e-4f);
    CHECK(!mf_dom_math_ring_pop(&rb, &popped));

    /* Wrap-around regression: cap=4, push 10..50, pop 50 => remaining [20,30,40], mean=30 */
    MfRingBuf rbw;
    mf_dom_math_ring_init(&rbw, 4, 0.25f);
    mf_dom_math_ring_push(&rbw, 10.0f);
    mf_dom_math_ring_push(&rbw, 20.0f);
    mf_dom_math_ring_push(&rbw, 30.0f);
    mf_dom_math_ring_push(&rbw, 40.0f);
    mf_dom_math_ring_push(&rbw, 50.0f);
    CHECK(mf_dom_math_ring_pop(&rbw, &popped) && fabsf(popped - 50.0f) < 1e-4f);
    CHECK_NEAR(mf_dom_math_ring_mean(&rbw), 30.0f, 1e-4f);
    /* Second pop => [20,30], mean=25; push 60 => [20,30,60], mean=36.6667 */
    CHECK(mf_dom_math_ring_pop(&rbw, &popped) && fabsf(popped - 40.0f) < 1e-4f);
    CHECK_NEAR(mf_dom_math_ring_mean(&rbw), 25.0f, 1e-4f);
    mf_dom_math_ring_push(&rbw, 60.0f);
    CHECK_NEAR(mf_dom_math_ring_mean(&rbw), 110.0f / 3.0f, 1e-3f);
    /* Drain completely to verify clean reset */
    CHECK(mf_dom_math_ring_pop(&rbw, &popped) && fabsf(popped - 60.0f) < 1e-4f);
    CHECK(mf_dom_math_ring_pop(&rbw, &popped) && fabsf(popped - 30.0f) < 1e-4f);
    CHECK(mf_dom_math_ring_pop(&rbw, &popped) && fabsf(popped - 20.0f) < 1e-4f);
    CHECK(!mf_dom_math_ring_pop(&rbw, &popped));
    CHECK(rbw.count == 0 && rbw.head == 0 && !rbw.ewma_init);

    /* UTF-8 (Arabic Harakat + Emoji ZWJ) */
    const char *mixed = "Hi \xD8\xA8\xD9\x90 \xF0\x9F\x91\xA8\xE2\x80\x8D\xF0\x9F\x91\xA9";
    size_t mlen = strlen(mixed);
    MfScriptInfo info = mf_dom_utf8_analyze(mixed, mlen);
    CHECK(info.has_arabic && info.has_combining_marks && info.has_emoji);
    CHECK(mf_dom_utf8_codepoint_count(mixed, mlen) == info.codepoint_count);
    size_t next_c = mf_dom_utf8_next_cluster(mixed, mlen, 3);
    CHECK(next_c == 7u); /* Arabic Ba + Kasra (4 bytes) in 1 grapheme cluster */
    CHECK(mf_dom_utf8_prev_cluster(mixed, mlen, next_c) == 3u);

    /* Version & ABI */
    CHECK(mf_dom_version_string() != NULL && strcmp(mf_dom_version_string(), MF_VERSION_STRING) == 0);
    CHECK(mf_dom_abi_version() == MF_ABI_VERSION);
    CHECK(mf_dom_abi_is_compatible());
}

/* =========================================================================
 * 7. Strict 0-Leak Global mf_mem_budget Audit Across ALL Heap Tool Factories
 * ========================================================================= */
static void test_zero_leak_budget_audit(void) {
    mf_dom_mem_budget_init(NULL, 0); /* Reset global budget with unlimited cap */
    MfMemBudgetStats pre = mf_dom_mem_budget_stats(NULL);
    CHECK(pre.live_objects == 0u && pre.current_bytes == 0u);

    MfBvh2D        *bvh  = mf_dom_bvh_create();
    MfXpbdWorld    *xpbd = mf_dom_xpbd_create(0.0f, 980.0f, 0.2f);
    MfParticlePool *pp   = mf_dom_particles_create(7u);
    MfRipplePool   *rp   = mf_dom_ripples_create();
    MfCanvas       *cv   = mf_dom_canvas_create();
    MfNodeGraph    *gr   = mf_dom_graph_create();
    MfTextBuffer   *ed   = mf_dom_editor_create(0); /* default 64 KiB */
    MfSvgDoc       *svg  = mf_dom_svg_doc_create();
    MfSignalStore  *sig  = mf_dom_signal_store_create();

    CHECK(bvh && xpbd && pp && rp && cv && gr && ed && svg && sig);
    MfMemBudgetStats mid = mf_dom_mem_budget_stats(NULL);
    CHECK(mid.live_objects == 9u);
    CHECK(mid.current_bytes > 0u);
    CHECK(mf_dom_mem_budget_has_leaks(NULL));

    /* Destroy every single object via its type-safe `void *` dtor */
    mf_dom_bvh_dtor(bvh);
    mf_dom_xpbd_dtor(xpbd);
    mf_dom_particles_dtor(pp);
    mf_dom_ripples_dtor(rp);
    mf_dom_canvas_dtor(cv);
    mf_dom_graph_dtor(gr);
    mf_dom_editor_dtor(ed);
    mf_dom_svg_doc_dtor(svg);
    mf_dom_signal_store_dtor(sig);

    MfMemBudgetStats post = mf_dom_mem_budget_stats(NULL);
    CHECK(post.live_objects == 0u);
    CHECK(post.current_bytes == 0u);
    CHECK(post.total_allocs == 9u && post.total_frees == 9u);
    CHECK(!mf_dom_mem_budget_has_leaks(NULL));

    /* Tight budget exhaustion cleanly refuses allocation with 0 leaked bytes */
    mf_dom_mem_budget_init(NULL, 64u);
    CHECK(mf_dom_bvh_create() == NULL);
    CHECK(mf_dom_canvas_create() == NULL);
    CHECK(mf_dom_editor_create(4096) == NULL);
    MfMemBudgetStats exhausted = mf_dom_mem_budget_stats(NULL);
    CHECK(exhausted.live_objects == 0u && exhausted.current_bytes == 0u);
    CHECK(exhausted.failed_bounds_checks >= 3u);
    mf_dom_mem_budget_init(NULL, 0);
}

int main(void) {
    test_dom_bvh();
    test_dom_physics_and_effects();
    test_dom_tools_factories();
    test_dom_audio();
    test_dom_color_keymap_vlist_telemetry();
    test_dom_core_subsystems();
    test_zero_leak_budget_audit();

    printf("test_dom_tools: %d passed, %d failed\n", g_pass, g_fail);
    return g_fail == 0 ? 0 : 1;
}
