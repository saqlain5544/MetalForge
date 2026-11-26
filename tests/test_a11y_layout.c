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

    /* 3. macOS OS Prefs & Crash-Safe Atomic File Write */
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

    printf("test_a11y_layout: %d checks PASSED\n", g_pass);
    return 0;
}
