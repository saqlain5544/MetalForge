#include "mf_a11y.h"
#include "mf_layout.h"
#include "mf_platform.h"
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static int g_pass = 0;
#define CHECK(cond, msg) do { if (!(cond)) { fprintf(stderr, "FAIL: %s (%s:%d)\n", msg, __FILE__, __LINE__); return 1; } g_pass++; } while (0)

int main(void) {
    /* 1. Accessibility Tree & Keyboard Traversal C-ABI */
    MfA11yTree tree;
    mf_a11y_init(&tree);
    MfA11yNode n1 = { .id = 101, .role = MF_A11Y_BUTTON, .x = 10, .y = 10, .w = 90, .h = 30, .focusable = true };
    snprintf(n1.label, sizeof(n1.label), "Save");
    MfA11yNode n2 = { .id = 102, .role = MF_A11Y_SLIDER, .x = 10, .y = 50, .w = 200, .h = 30, .focusable = true, .numeric_value = 0.5f, .min_value = 0, .max_value = 1 };
    snprintf(n2.label, sizeof(n2.label), "Volume");
    CHECK(mf_a11y_push_node(&tree, &n1) == 0, "push node 1");
    CHECK(mf_a11y_push_node(&tree, &n2) == 1, "push node 2");
    CHECK(mf_a11y_focus_next(&tree) == 101, "focus first");
    CHECK(mf_a11y_focus_next(&tree) == 102, "focus second");
    mf_a11y_step_focused(&tree, 1);
    CHECK(mf_a11y_consume_step(&tree, 102) == 1, "consume arrow step");
    CHECK(mf_a11y_consume_step(&tree, 102) == 0, "step consumed once");
    CHECK(mf_a11y_hit_test(&tree, 50, 60) == 1, "hit test slider");

    /* 2. Declarative Layout C-ABI */
    MfRect root = { 0, 0, 1000, 600 };
    MfRect hdr = mf_rect_split_top(&root, 48, 12);
    CHECK(fabsf(hdr.h - 48.0f) < 1e-3f && fabsf(root.y - 60.0f) < 1e-3f, "rect split top");
    MfRect cols[2];
    float weights[2] = { 1.0f, 3.0f };
    mf_layout_hstack((MfRect){ 0, 0, 410, 100 }, weights, 2, 10, cols);
    CHECK(fabsf(cols[0].w - 100.0f) < 1e-3f && fabsf(cols[1].w - 300.0f) < 1e-3f, "hstack flex weights");

    /* 3. O(1) Virtualized List Window (1,000,000 rows) */
    MfVirtualRange vr = mf_layout_virtual_range(400.0f, 31999600.0f, 32.0f, 1000000u, 2u);
    CHECK(vr.first_idx == 999985u && vr.last_idx == 1000000u, "1M-row virtual window bounds exact");
    CHECK(fabsf(vr.first_y_offset - (-80.0f)) < 1e-3f, "1M-row virtual window offset exact");
    CHECK(fabsf(vr.total_content_h - 32000000.0f) < 1.0f, "1M-row total height exact");

    MfVirtualRange vbad = mf_layout_virtual_range(NAN, INFINITY, -1.0f, 100u, 2u);
    CHECK(vbad.first_idx == 0u && vbad.last_idx == 0u && vbad.total_content_h == 0.0f, "virtual range NaN safe");

    /* 4. Retina Pixel Snapping, Split-Pane, Aspect Fit/Fill, Intersection */
    MfRect snap = mf_rect_snap_pixel((MfRect){ 10.3f, 20.6f, 100.4f, 1.0f }, 2.0f);
    CHECK(fabsf(snap.x - 10.5f) < 1e-4f && fabsf(snap.y - 20.5f) < 1e-4f && fabsf(snap.w - 100.0f) < 1e-4f, "2x Retina edge snap");

    MfSplitPaneResult sp = mf_layout_split_pane((MfRect){ 0, 0, 1008, 500 }, 0.05f, 200.0f, 300.0f, 8.0f, true);
    CHECK(fabsf(sp.pane_a.w - 200.0f) < 1e-3f && fabsf(sp.divider.w - 8.0f) < 1e-3f && fabsf(sp.pane_b.w - 800.0f) < 1e-3f, "split pane clamps min_a");
    CHECK(fabsf(sp.clamped_ratio - 0.2f) < 1e-4f, "split pane clamped_ratio exact");

    MfRect fitted = mf_rect_fit_aspect((MfRect){ 0, 0, 800, 600 }, 1920.0f, 1080.0f, false);
    CHECK(fabsf(fitted.w - 800.0f) < 1e-2f && fabsf(fitted.h - 450.0f) < 1e-2f, "aspect fit letterbox");
    MfRect filled = mf_rect_fit_aspect((MfRect){ 0, 0, 800, 600 }, 1920.0f, 1080.0f, true);
    CHECK(filled.w > 1066.0f && fabsf(filled.h - 600.0f) < 1e-2f, "aspect fill cover");

    MfRect ra = { 10, 10, 100, 100 };
    MfRect rb = { 60, 50, 100, 100 };
    MfRect rc = { 300, 300, 20, 20 };
    CHECK(mf_rect_intersects(ra, rb) && !mf_rect_intersects(ra, rc), "rect intersects");
    MfRect inter = mf_rect_intersection(ra, rb);
    CHECK(fabsf(inter.x - 60.0f) < 1e-4f && fabsf(inter.y - 50.0f) < 1e-4f && fabsf(inter.w - 50.0f) < 1e-4f && fabsf(inter.h - 60.0f) < 1e-4f, "rect intersection exact");

    /* 5. macOS OS Prefs & Crash-Safe Atomic File Write */
    MfA11yPrefs prefs = mf_a11y_query_os_prefs();
    CHECK(prefs.font_scale >= 0.5f, "os a11y prefs queried cleanly");
    const char *tmpPath = "/tmp/mf_atomic_test.bin";
    const char *payload = "MetalForge v1.2 UTF-8 إتقان 🚀";
    CHECK(mf_file_write_atomic(tmpPath, payload, strlen(payload)), "atomic file write");
    FILE *f = fopen(tmpPath, "rb");
    CHECK(f != NULL, "atomic file readable");
    char rbuf[64] = {0};
    size_t rn = fread(rbuf, 1, sizeof(rbuf) - 1, f);
    fclose(f);
    unlink(tmpPath);
    CHECK(rn == strlen(payload) && strcmp(rbuf, payload) == 0, "atomic file content exact");

    /* 6. C-ABI struct parity, new inline helpers & regression guards */
    _Static_assert(sizeof(MfRect) == 16, "MfRect ABI size");
    _Static_assert(sizeof(MfEdgeInsets) == 16, "MfEdgeInsets ABI size");
    _Static_assert(sizeof(MfVirtualRange) == 16, "MfVirtualRange ABI size");
    _Static_assert(sizeof(MfSplitPaneResult) == 52, "MfSplitPaneResult ABI size");

    /* a11y helpers, NUL-termination, step accumulation & focus-change reset */
    const MfA11yNode *got_n = mf_a11y_get_node(&tree, 1);
    CHECK(got_n != NULL && got_n->id == 102 && mf_a11y_is_focused(&tree, 102) && !mf_a11y_is_focused(&tree, 101),
          "mf_a11y_get_node & mf_a11y_is_focused helpers");
    CHECK(mf_a11y_get_node(&tree, -1) == NULL && mf_a11y_get_node(&tree, 999) == NULL, "mf_a11y_get_node bounds");

    mf_a11y_step_focused(&tree, 1);
    mf_a11y_step_focused(&tree, 2);
    CHECK(mf_a11y_consume_step(&tree, 102) == 3, "a11y accumulates rapid steps");
    mf_a11y_step_focused(&tree, 4);
    mf_a11y_set_focus(&tree, 101, true);
    CHECK(mf_a11y_consume_step(&tree, 101) == 0, "a11y clears stale step on focus change");

    MfA11yNode unterminated = { .id = 103, .role = MF_A11Y_BUTTON, .x = 0, .y = 0, .w = 10, .h = 10, .focusable = true };
    memset(unterminated.label, 'X', sizeof(unterminated.label));
    int32_t uidx = mf_a11y_push_node(&tree, &unterminated);
    CHECK(uidx == 2 && tree.nodes[uidx].label[127] == '\0', "a11y guarantees NUL termination");

    /* Layout inline helpers & huge-weight f64 hstack */
    CHECK(mf_rect_is_empty((MfRect){ 0, 0, 0, 10 }) && !mf_rect_is_empty(ra), "mf_rect_is_empty helper");
    CHECK(mf_rect_contains(ra, 10, 10) && mf_rect_contains(ra, 50, 50) && !mf_rect_contains(ra, 110, 50),
          "mf_rect_contains helper");
    MfRect uni = mf_rect_union(ra, rb);
    CHECK(fabsf(uni.x - 10.0f) < 1e-4f && fabsf(uni.y - 10.0f) < 1e-4f &&
          fabsf(uni.w - 150.0f) < 1e-4f && fabsf(uni.h - 140.0f) < 1e-4f, "mf_rect_union helper");
    MfRect huge_cols[2];
    float huge_w[2] = { 3.0e38f, 3.0e38f };
    mf_layout_hstack((MfRect){ 0, 0, 200, 50 }, huge_w, 2, 0, huge_cols);
    CHECK(fabsf(huge_cols[0].w - 100.0f) < 1e-3f && fabsf(huge_cols[1].w - 100.0f) < 1e-3f,
          "hstack f64 weights avoid f32 Inf overflow");

    printf("test_a11y_layout: %d checks PASSED\n", g_pass);
    return 0;
}
