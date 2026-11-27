#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "mf_css.h"
#include "mf_telemetry.h"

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

static double now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

static bool parse_cstr(const char *s, MfCssColor *out) {
    return mf_css_color_parse(s, strlen(s), out);
}

static float mono_advance(const char *utf8, size_t len, void *ctx) {
    (void)utf8;
    float cw = ctx ? *(float *)ctx : 8.0f;
    return (float)len * cw;
}

/* =========================================================================
 * 1. Unified Color System (OKLCH / Oklab / sRGB / HSL / Hex / color-mix / APCA)
 * ========================================================================= */
static void test_colors(void) {
    MfCssColor c = mf_css_color_transparent();
    CHECK(parse_cstr("#f0a", &c));
    CHECK_NEAR(c.srgb.r, 1.0f, 1e-3f);
    CHECK_NEAR(c.srgb.g, 0.0f, 1e-3f);
    CHECK_NEAR(c.srgb.b, 170.0f / 255.0f, 1e-3f);
    CHECK_NEAR(c.srgb.a, 1.0f, 1e-3f);

    CHECK(parse_cstr("#11223380", &c));
    CHECK_NEAR(c.srgb.r, 0x11 / 255.0f, 1e-3f);
    CHECK_NEAR(c.srgb.g, 0x22 / 255.0f, 1e-3f);
    CHECK_NEAR(c.srgb.b, 0x33 / 255.0f, 1e-3f);
    CHECK_NEAR(c.srgb.a, 0x80 / 255.0f, 1e-3f);

    CHECK(parse_cstr("rgba(255, 128, 0, 0.5)", &c));
    CHECK_NEAR(c.srgb.r, 1.0f, 1e-3f);
    CHECK_NEAR(c.srgb.g, 128.0f / 255.0f, 1e-3f);
    CHECK_NEAR(c.srgb.b, 0.0f, 1e-3f);
    CHECK_NEAR(c.srgb.a, 0.5f, 1e-3f);

    CHECK(parse_cstr("oklch(0.65 0.22 250deg / 80%)", &c));
    CHECK_NEAR(c.oklch.l, 0.65f, 1e-3f);
    CHECK_NEAR(c.oklch.c, 0.22f, 1e-2f);
    CHECK_NEAR(c.oklch.h, 250.0f, 1e-1f);
    CHECK_NEAR(c.srgb.a, 0.8f, 1e-3f);
    CHECK(c.srgb.r >= 0.0f && c.srgb.r <= 1.0f && c.srgb.g >= 0.0f && c.srgb.g <= 1.0f && c.srgb.b >= 0.0f && c.srgb.b <= 1.0f);

    CHECK(parse_cstr("hsl(120deg 100% 50%)", &c));
    CHECK_NEAR(c.srgb.r, 0.0f, 1e-2f);
    CHECK_NEAR(c.srgb.g, 1.0f, 1e-2f);
    CHECK_NEAR(c.srgb.b, 0.0f, 1e-2f);

    CHECK(parse_cstr("rebeccapurple", &c));
    CHECK_NEAR(c.srgb.r, 0x66 / 255.0f, 1e-3f);
    CHECK_NEAR(c.srgb.g, 0x33 / 255.0f, 1e-3f);
    CHECK_NEAR(c.srgb.b, 0x99 / 255.0f, 1e-3f);

    CHECK(parse_cstr("currentColor", &c));
    CHECK((c.flags & 2u) != 0u);

    /* CSS Color 5 color-mix in OKLCH vs sRGB */
    MfCssColor a = mf_css_color_oklch(0.70f, 0.15f, 30.0f, 1.0f);
    MfCssColor b = mf_css_color_oklch(0.70f, 0.15f, 250.0f, 1.0f);
    MfCssColor m_short = mf_css_color_mix(a, b, 0.5f, MF_CSS_COLOR_OKLCH, MF_HUE_SHORTEST);
    MfCssColor m_long  = mf_css_color_mix(a, b, 0.5f, MF_CSS_COLOR_OKLCH, MF_HUE_LONGEST);
    CHECK_NEAR(m_short.oklch.l, 0.70f, 0.02f);
    CHECK_NEAR(m_long.oklch.l,  0.70f, 0.02f);
    CHECK(fabsf(m_short.oklch.h - m_long.oklch.h) > 90.0f);

    /* WCAG 2.1 + APCA contrast + auto-contrast solver */
    MfCssColor white = mf_css_color_hex(0xFFFFFF, 1.0f);
    MfCssColor black = mf_css_color_hex(0x000000, 1.0f);
    CHECK(mf_css_color_contrast_wcag(black, white) > 20.5f);
    CHECK(fabsf(mf_css_color_contrast_apca(black, white)) > 95.0f);

    MfCssColor lowFg = mf_css_color_hex(0xCCCCCC, 1.0f);
    MfCssColor fixed = mf_css_color_ensure_contrast(lowFg, white, 4.5f);
    CHECK(mf_css_color_contrast_wcag(fixed, white) >= 4.45f);
}

/* =========================================================================
 * 2. Lengths, Calc, Min, Max, Clamp & Object-Fit + Filter Matrix
 * ========================================================================= */
static void test_lengths_images_filters(void) {
    MfCssEnv env = mf_css_env_default(1000.0f, 500.0f);
    env.font_size = 20.0f;
    CHECK_NEAR(mf_css_resolve_length(mf_css_px(42.0f), 200.0f, &env, 0.0f), 42.0f, 1e-4f);
    CHECK_NEAR(mf_css_resolve_length(mf_css_pct(25.0f), 400.0f, &env, 0.0f), 100.0f, 1e-4f);
    CHECK_NEAR(mf_css_resolve_length(mf_css_vw(10.0f), 0.0f, &env, 0.0f), 100.0f, 1e-4f);
    CHECK_NEAR(mf_css_resolve_length(mf_css_vh(20.0f), 0.0f, &env, 0.0f), 100.0f, 1e-4f);
    CHECK_NEAR(mf_css_resolve_length(mf_css_em(2.0f), 0.0f, &env, 0.0f), 40.0f, 1e-4f);
    CHECK_NEAR(mf_css_resolve_length(mf_css_rem(2.0f), 0.0f, &env, 0.0f), 32.0f, 1e-4f);
    CHECK_NEAR(mf_css_resolve_length(mf_css_calc_px_pct(-20.0f, 50.0f), 400.0f, &env, 0.0f), 180.0f, 1e-4f);
    CHECK_NEAR(mf_css_resolve_length(mf_css_clamp_px_vw(12.0f, 2.0f, 24.0f), 0.0f, &env, 0.0f), 20.0f, 1e-4f);

    /* Object-fit cover vs contain */
    MfRect box = { 10.0f, 20.0f, 200.0f, 100.0f };
    MfCssImagePlacement pl_con = mf_css_compute_object_fit(box, 100.0f, 100.0f, MF_CSS_OBJ_FIT_CONTAIN, 0.5f, 0.5f);
    CHECK_NEAR(pl_con.dest_rect.w, 100.0f, 1e-3f);
    CHECK_NEAR(pl_con.dest_rect.h, 100.0f, 1e-3f);
    CHECK_NEAR(pl_con.dest_rect.x, 60.0f, 1e-3f);

    MfCssImagePlacement pl_cov = mf_css_compute_object_fit(box, 100.0f, 100.0f, MF_CSS_OBJ_FIT_COVER, 0.5f, 0.5f);
    CHECK_NEAR(pl_cov.dest_rect.w, 200.0f, 1e-3f);
    CHECK_NEAR(pl_cov.uv_x0, 0.0f, 1e-3f);
    CHECK_NEAR(pl_cov.uv_x1, 1.0f, 1e-3f);
    CHECK_NEAR(pl_cov.uv_y0, 0.25f, 1e-3f);
    CHECK_NEAR(pl_cov.uv_y1, 0.75f, 1e-3f);

    /* Composed 4x4 CSS filter color matrix */
    MfCssFilter flt = mf_css_filter_identity();
    MfCssColorMatrix idm = mf_css_filter_to_color_matrix(&flt);
    CHECK(idm.is_identity);

    flt.grayscale = 1.0f;
    flt.invert = 1.0f;
    MfCssColorMatrix cm = mf_css_filter_to_color_matrix(&flt);
    CHECK(!cm.is_identity);
    float r = cm.m[0] + cm.m[1] + cm.m[2] + cm.bias[0];
    float g = cm.m[4] + cm.m[5] + cm.m[6] + cm.bias[1];
    float b = cm.m[8] + cm.m[9] + cm.m[10] + cm.bias[2];
    CHECK_NEAR(r, 0.0f, 1e-3f);
    CHECK_NEAR(g, 0.0f, 1e-3f);
    CHECK_NEAR(b, 0.0f, 1e-3f);
}

/* =========================================================================
 * 3. CSS Grid Level 1/2 (Tracks, Water-Filling, Auto-Fit, Dense, Areas, Subgrid)
 * ========================================================================= */
static void test_css_grid(void) {
    MfCssTree *tree = mf_css_tree_create();
    CHECK(tree != NULL);

    /* 3A. Explicit grid + fr water-filling + named areas + subgrid */
    MfCssStyle rootS = mf_css_style_default();
    mf_css_set_display(&rootS, MF_CSS_DISPLAY_GRID);
    mf_css_set_size(&rootS, mf_css_px(960.0f), mf_css_px(600.0f));
    mf_css_set_padding_all(&rootS, mf_css_px(16.0f));
    mf_css_set_gap(&rootS, mf_css_px(12.0f), mf_css_px(12.0f));
    MfCssTrackSize cols[4] = {
        mf_css_track_px(200.0f),
        mf_css_track_minmax(mf_css_px(100.0f), mf_css_px(180.0f)),
        mf_css_track_fr(1.0f),
        mf_css_track_fr(2.0f)
    };
    MfCssTrackSize rows[3] = {
        mf_css_track_px(64.0f),
        mf_css_track_fr(1.0f),
        mf_css_track_px(48.0f)
    };
    mf_css_set_grid_cols(&rootS, cols, 4);
    mf_css_set_grid_rows(&rootS, rows, 3);

    uint32_t root = mf_css_tree_add_node(tree, MF_CSS_INVALID, &rootS);
    CHECK(mf_css_tree_add_grid_area(tree, root, "header", 1, 5, 1, 2));
    CHECK(mf_css_tree_add_grid_area(tree, root, "sidebar", 1, 2, 2, 3));
    CHECK(mf_css_tree_add_grid_area(tree, root, "main", 2, 5, 2, 3));
    CHECK(mf_css_tree_add_grid_area(tree, root, "footer", 1, 5, 3, 4));

    MfCssStyle headerS = mf_css_style_default();
    mf_css_set_grid_area(&headerS, "header");
    uint32_t header = mf_css_tree_add_node(tree, root, &headerS);

    MfCssStyle sideS = mf_css_style_default();
    mf_css_set_grid_area(&sideS, "sidebar");
    uint32_t sidebar = mf_css_tree_add_node(tree, root, &sideS);

    MfCssStyle mainS = mf_css_style_default();
    mf_css_set_display(&mainS, MF_CSS_DISPLAY_GRID);
    mf_css_set_grid_area(&mainS, "main");
    mainS.grid_cols.repeat_mode = MF_CSS_REPEAT_SUBGRID;
    mainS.explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_GRID_TEMPLATE_COLS);
    uint32_t mainGrid = mf_css_tree_add_node(tree, root, &mainS);

    MfCssStyle subCell = mf_css_style_default();
    uint32_t sc0 = mf_css_tree_add_node(tree, mainGrid, &subCell);
    uint32_t sc1 = mf_css_tree_add_node(tree, mainGrid, &subCell);
    uint32_t sc2 = mf_css_tree_add_node(tree, mainGrid, &subCell);

    MfCssStyle footS = mf_css_style_default();
    mf_css_set_grid_area(&footS, "footer");
    uint32_t footer = mf_css_tree_add_node(tree, root, &footS);

    mf_css_tree_solve(tree, root, 0.0f, 0.0f, 960.0f, 600.0f);

    MfCssLayoutResult lHead = mf_css_tree_get_layout(tree, header);
    MfCssLayoutResult lSide = mf_css_tree_get_layout(tree, sidebar);
    MfCssLayoutResult lMain = mf_css_tree_get_layout(tree, mainGrid);
    MfCssLayoutResult lFoot = mf_css_tree_get_layout(tree, footer);
    MfCssLayoutResult lS0   = mf_css_tree_get_layout(tree, sc0);
    MfCssLayoutResult lS1   = mf_css_tree_get_layout(tree, sc1);
    MfCssLayoutResult lS2   = mf_css_tree_get_layout(tree, sc2);

    CHECK_NEAR(lHead.border_box.w, 928.0f, 0.6f);
    CHECK_NEAR(lHead.border_box.h, 64.0f, 0.6f);
    CHECK_NEAR(lSide.border_box.w, 200.0f, 0.6f);
    CHECK_NEAR(lFoot.border_box.h, 48.0f, 0.6f);
    CHECK_NEAR(lFoot.border_box.y + lFoot.border_box.h, 600.0f - 16.0f, 0.6f);
    CHECK_NEAR(lMain.border_box.x, lSide.border_box.x + lSide.border_box.w + 12.0f, 0.6f);

    CHECK_NEAR(lS0.border_box.w, 180.0f, 1.0f);
    CHECK_NEAR(lS2.border_box.w / lS1.border_box.w, 2.0f, 0.03f);
    CHECK_NEAR(lS2.border_box.x + lS2.border_box.w, lMain.border_box.x + lMain.border_box.w, 1.0f);

    /* 3B. Dense auto-placement packing */
    mf_css_tree_reset(tree);
    MfCssStyle denseRoot = mf_css_style_default();
    mf_css_set_display(&denseRoot, MF_CSS_DISPLAY_GRID);
    mf_css_set_size(&denseRoot, mf_css_px(400.0f), mf_css_px(300.0f));
    mf_css_set_grid_cols_repeat(&denseRoot, MF_CSS_REPEAT_COUNT, 4, mf_css_track_fr(1.0f));
    denseRoot.grid_auto_rows = mf_css_track_px(50.0f);
    denseRoot.grid_auto_flow = MF_CSS_FLOW_ROW_DENSE;
    denseRoot.explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_GRID_AUTO_TRACKS) | MF_CSS_BIT(MF_CSS_PROP_GRID_AUTO_FLOW);
    uint32_t dr = mf_css_tree_add_node(tree, MF_CSS_INVALID, &denseRoot);

    MfCssStyle iA = mf_css_style_default(); mf_css_set_grid_span(&iA, 1, 1);
    MfCssStyle iB = mf_css_style_default(); mf_css_set_grid_span(&iB, 4, 1);
    MfCssStyle iC = mf_css_style_default(); mf_css_set_grid_span(&iC, 1, 1);
    uint32_t nA = mf_css_tree_add_node(tree, dr, &iA);
    uint32_t nB = mf_css_tree_add_node(tree, dr, &iB);
    uint32_t nC = mf_css_tree_add_node(tree, dr, &iC);

    mf_css_tree_solve(tree, dr, 0, 0, 400.0f, 300.0f);
    MfCssLayoutResult lA = mf_css_tree_get_layout(tree, nA);
    MfCssLayoutResult lB = mf_css_tree_get_layout(tree, nB);
    MfCssLayoutResult lC = mf_css_tree_get_layout(tree, nC);
    CHECK(lA.grid_row_start == 0 && lA.grid_col_start == 0);
    CHECK(lB.grid_row_start == 1 && lB.grid_col_start == 0 && lB.grid_col_end == 4);
    CHECK(lC.grid_row_start == 0 && lC.grid_col_start == 1);

    /* 3C. repeat(auto-fit) collapses empty tracks */
    mf_css_tree_reset(tree);
    MfCssStyle afRoot = mf_css_style_default();
    mf_css_set_display(&afRoot, MF_CSS_DISPLAY_GRID);
    mf_css_set_size(&afRoot, mf_css_px(600.0f), mf_css_px(100.0f));
    mf_css_set_grid_cols_repeat(&afRoot, MF_CSS_REPEAT_AUTO_FIT, 0, mf_css_track_minmax(mf_css_px(120.0f), mf_css_fr(1.0f)));
    uint32_t afr = mf_css_tree_add_node(tree, MF_CSS_INVALID, &afRoot);
    MfCssStyle itS = mf_css_style_default();
    uint32_t it0 = mf_css_tree_add_node(tree, afr, &itS);
    uint32_t it1 = mf_css_tree_add_node(tree, afr, &itS);
    mf_css_tree_solve(tree, afr, 0, 0, 600.0f, 100.0f);
    CHECK_NEAR(mf_css_tree_get_layout(tree, it0).border_box.w, 300.0f, 1.0f);
    CHECK_NEAR(mf_css_tree_get_layout(tree, it1).border_box.w, 300.0f, 1.0f);

    /* 3D. Cumulative Retina snapping: 12 equal columns across 1000px have zero 1px seams */
    mf_css_tree_reset(tree);
    MfCssStyle snapRoot = mf_css_style_default();
    mf_css_set_display(&snapRoot, MF_CSS_DISPLAY_GRID);
    mf_css_set_size(&snapRoot, mf_css_px(1000.0f), mf_css_px(100.0f));
    mf_css_set_grid_cols_repeat(&snapRoot, MF_CSS_REPEAT_COUNT, 12, mf_css_track_fr(1.0f));
    uint32_t sr = mf_css_tree_add_node(tree, MF_CSS_INVALID, &snapRoot);
    uint32_t cols12[12];
    for (int i = 0; i < 12; i++) cols12[i] = mf_css_tree_add_node(tree, sr, &itS);
    mf_css_tree_solve(tree, sr, 0, 0, 1000.0f, 100.0f);
    for (int i = 0; i < 11; i++) {
        MfCssLayoutResult cur = mf_css_tree_get_layout(tree, cols12[i]);
        MfCssLayoutResult nxt = mf_css_tree_get_layout(tree, cols12[i + 1]);
        CHECK_NEAR(cur.border_box.x + cur.border_box.w, nxt.border_box.x, 1e-4f);
    }
    MfCssLayoutResult lastCol = mf_css_tree_get_layout(tree, cols12[11]);
    CHECK_NEAR(lastCol.border_box.x + lastCol.border_box.w, 1000.0f, 0.5f);

    mf_css_tree_destroy(tree);
}

/* =========================================================================
 * 4. Positioning (relative, absolute, fixed, sticky), Stacking Contexts & 3D Hit-Test
 * ========================================================================= */
static void test_positioning_transforms_hittest(void) {
    MfCssTree *tree = mf_css_tree_create();

    MfCssStyle rootS = mf_css_style_default();
    mf_css_set_size(&rootS, mf_css_px(800.0f), mf_css_px(600.0f));
    mf_css_set_position(&rootS, MF_CSS_POS_RELATIVE);
    uint32_t root = mf_css_tree_add_node(tree, MF_CSS_INVALID, &rootS);

    MfCssStyle relS = mf_css_style_default();
    mf_css_set_position(&relS, MF_CSS_POS_RELATIVE);
    mf_css_set_size(&relS, mf_css_px(100.0f), mf_css_px(50.0f));
    mf_css_set_inset(&relS, mf_css_px(15.0f), mf_css_auto(), mf_css_auto(), mf_css_px(25.0f));
    uint32_t relN = mf_css_tree_add_node(tree, root, &relS);

    MfCssStyle absS = mf_css_style_default();
    mf_css_set_position(&absS, MF_CSS_POS_ABSOLUTE);
    mf_css_set_inset(&absS, mf_css_px(20.0f), mf_css_px(20.0f), mf_css_px(20.0f), mf_css_px(20.0f));
    absS.z_index = 10; absS.has_z_index = true;
    absS.pointer_events = MF_CSS_PE_NONE;
    absS.explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_Z_INDEX) | MF_CSS_BIT(MF_CSS_PROP_POINTER_EVENTS);
    uint32_t absN = mf_css_tree_add_node(tree, root, &absS);

    MfCssStyle cardS = mf_css_style_default();
    mf_css_set_position(&cardS, MF_CSS_POS_ABSOLUTE);
    mf_css_set_inset(&cardS, mf_css_px(200.0f), mf_css_auto(), mf_css_auto(), mf_css_px(300.0f));
    mf_css_set_size(&cardS, mf_css_px(200.0f), mf_css_px(120.0f));
    mf_css_set_radius_all(&cardS, mf_css_px(24.0f));
    cardS.z_index = 5; cardS.has_z_index = true;
    cardS.explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_Z_INDEX);
    mf_css_add_transform(&cardS, mf_css_perspective_op(600.0f));
    mf_css_add_transform(&cardS, mf_css_rotate_y(25.0f));
    mf_css_add_transform(&cardS, mf_css_rotate(15.0f));
    uint32_t cardN = mf_css_tree_add_node(tree, root, &cardS);

    mf_css_tree_solve(tree, root, 0.0f, 0.0f, 800.0f, 600.0f);

    MfCssLayoutResult lRel = mf_css_tree_get_layout(tree, relN);
    CHECK_NEAR(lRel.border_box.x, 25.0f, 0.5f);
    CHECK_NEAR(lRel.border_box.y, 15.0f, 0.5f);

    MfCssLayoutResult lAbs = mf_css_tree_get_layout(tree, absN);
    CHECK_NEAR(lAbs.border_box.x, 20.0f, 0.5f);
    CHECK_NEAR(lAbs.border_box.w, 760.0f, 0.5f);
    CHECK_NEAR(lAbs.border_box.h, 560.0f, 0.5f);

    const MfCssPaintItem *paint = NULL;
    uint32_t pCount = mf_css_tree_paint_order(tree, &paint);
    int idxCard = -1, idxAbs = -1;
    for (uint32_t i = 0; i < pCount; i++) {
        if (paint[i].node_id == cardN) idxCard = (int)i;
        if (paint[i].node_id == absN)  idxAbs  = (int)i;
    }
    CHECK(idxCard >= 0 && idxAbs > idxCard);

    MfCssLayoutResult lCard = mf_css_tree_get_layout(tree, cardN);
    float sx = 0, sy = 0;
    CHECK(mf_css_mat4_project_point(lCard.world_matrix, 400.0f, 260.0f, &sx, &sy));
    CHECK(mf_css_tree_hit_test(tree, sx, sy) == cardN);

    float cx = 0, cy = 0;
    CHECK(mf_css_mat4_project_point(lCard.world_matrix, 301.0f, 201.0f, &cx, &cy));
    CHECK(mf_css_tree_hit_test(tree, cx, cy) == root);

    MfCssMat4 id = mf_css_mat4_identity();
    MfCssMat4 mid = mf_css_mat4_lerp(id, lCard.world_matrix, 0.5f);
    MfCssDecomposedTransform dec = mf_css_mat4_decompose(mid);
    CHECK(dec.valid);
    MfCssMat4 rec = mf_css_mat4_recompose(&dec);
    /* Homogeneous projective equivalence: M and (M / M[15]) are identical in P^3 */
    float midInvW = 1.0f / mid.m[15];
    float recInvW = 1.0f / rec.m[15];
    for (int i = 0; i < 16; i++) {
        CHECK_NEAR(mid.m[i] * midInvW, rec.m[i] * recInvW, 1e-3f);
    }

    mf_css_tree_destroy(tree);
}

/* =========================================================================
 * 5. Typography (Knuth-Plass DP, Justify, Line-Clamp Ellipsis, Text-Transform)
 * ========================================================================= */
static void test_typography(void) {
    char buf[128];
    size_t n = mf_css_transform_text("hello world-css", 15, MF_CSS_TEXT_TRANSFORM_UPPERCASE, buf, sizeof(buf));
    CHECK(n == 15 && strcmp(buf, "HELLO WORLD-CSS") == 0);
    n = mf_css_transform_text("hello world", 11, MF_CSS_TEXT_TRANSFORM_CAPITALIZE, buf, sizeof(buf));
    CHECK(n == 11 && strcmp(buf, "Hello World") == 0);

    const char *para = "Alpha beta gamma delta epsilon zeta eta theta iota kappa lambda";
    float cw = 8.0f;
    MfCssStyle st = mf_css_style_default();
    st.typo.optimal_wrapping = true;
    st.typo.text_align = MF_CSS_TEXT_ALIGN_JUSTIFY;
    MfCssLineBreakResult kp = mf_css_break_lines(para, strlen(para), 160.0f, &st.typo, mono_advance, &cw);
    CHECK(kp.line_count >= 3);
    CHECK(kp.lines[0].extra_word_spacing > 0.0f);
    CHECK(kp.lines[kp.line_count - 1].extra_word_spacing == 0.0f);

    st.typo.line_clamp = 2;
    st.typo.text_overflow = MF_CSS_TEXT_OVERFLOW_ELLIPSIS;
    MfCssLineBreakResult cl = mf_css_break_lines(para, strlen(para), 160.0f, &st.typo, mono_advance, &cw);
    CHECK(cl.line_count == 2);
    CHECK(cl.lines[1].truncated_ellipsis);
}

/* =========================================================================
 * 6. Cascade Stylesheet, Custom Properties (--var), Media Queries & Animations
 * ========================================================================= */
static void test_cascade_and_animations(void) {
    MfCssStyleSheet *sheet = (MfCssStyleSheet *)calloc(1, sizeof(MfCssStyleSheet));
    CHECK(sheet != NULL);
    mf_css_sheet_init(sheet);

    MfCssColor accent = mf_css_color_oklch(0.62f, 0.20f, 255.0f, 1.0f);
    CHECK(mf_css_sheet_set_var_color(sheet, "--accent", accent));
    MfCssColor got;
    CHECK(mf_css_sheet_get_var_color(sheet, "--accent", &got));
    CHECK_NEAR(got.oklch.h, 255.0f, 1e-1f);

    MfCssRule rBase; memset(&rBase, 0, sizeof(rBase));
    rBase.selector_hash = mf_css_hash_str(".btn");
    rBase.specificity = 0x000100;
    rBase.media_dark = -1; rBase.media_reduced_motion = -1;
    rBase.style = mf_css_style_default();
    mf_css_set_bg_color(&rBase.style, mf_css_color_hex(0x222222, 1.0f));
    CHECK(mf_css_sheet_add_rule(sheet, &rBase));

    MfCssRule rHover; memset(&rHover, 0, sizeof(rHover));
    rHover.selector_hash = mf_css_hash_str(".btn");
    rHover.state_mask = MF_CSS_STATE_HOVER;
    rHover.specificity = 0x000200;
    rHover.media_dark = -1; rHover.media_reduced_motion = -1;
    rHover.style = mf_css_style_default();
    mf_css_set_bg_color(&rHover.style, accent);
    CHECK(mf_css_sheet_add_rule(sheet, &rHover));

    uint64_t sels[1] = { mf_css_hash_str(".btn") };
    MfCssEnv env = mf_css_env_default(1280.0f, 800.0f);
    env.dark_mode = true;
    MfCssStyle def = mf_css_style_default();
    MfCssStyle resIdle  = mf_css_sheet_resolve(sheet, &def, sels, 1, MF_CSS_STATE_NONE, &env);
    MfCssStyle resHover = mf_css_sheet_resolve(sheet, &def, sels, 1, MF_CSS_STATE_HOVER, &env);
    CHECK_NEAR(resIdle.bg_color.srgb.r, 0x22 / 255.0f, 1e-3f);
    CHECK_NEAR(resHover.bg_color.oklch.h, 255.0f, 1.0f);

    MfCssAnimator *anim = mf_css_animator_create();
    CHECK(anim != NULL);
    MfRect box = { 0, 0, 120, 40 };

    mf_css_add_transition(&resIdle, MF_CSS_ANIM_PROP_ALL, 0.25f, 0.0f, mf_css_timing_spring(24.0f, 0.85f));
    mf_css_add_transition(&resHover, MF_CSS_ANIM_PROP_ALL, 0.25f, 0.0f, mf_css_timing_spring(24.0f, 0.85f));

    MfCssStyle live;
    mf_css_animator_update_node(anim, 777, &resIdle, box, &env, 1.0f / 60.0f, &live);
    bool active = mf_css_animator_update_node(anim, 777, &resHover, box, &env, 1.0f / 60.0f, &live);
    CHECK(active);
    for (int f = 0; f < 180; f++) {
        active = mf_css_animator_update_node(anim, 777, &resHover, box, &env, 1.0f / 60.0f, &live);
    }
    CHECK(!active);
    CHECK_NEAR(live.bg_color.srgb.r, resHover.bg_color.srgb.r, 0.02f);

    MfCssKeyframe kfs[2];
    kfs[0].offset = 0.0f; kfs[0].style = mf_css_style_default(); mf_css_set_opacity(&kfs[0].style, 0.2f); kfs[0].timing = mf_css_timing_linear();
    kfs[1].offset = 1.0f; kfs[1].style = mf_css_style_default(); mf_css_set_opacity(&kfs[1].style, 1.0f); kfs[1].timing = mf_css_timing_linear();
    uint32_t kfId = mf_css_animator_register_keyframes(anim, kfs, 2);
    CHECK(kfId != 0);

    MfCssStyle pulse = mf_css_style_default();
    pulse.animation.keyframes_id = kfId;
    pulse.animation.duration = 1.0f;
    pulse.animation.iteration_count = 0.0f;
    pulse.animation.direction = MF_CSS_ANIM_DIR_ALTERNATE;
    pulse.animation.timing = mf_css_timing_linear();
    for (int s = 0; s < 5; s++) {
        CHECK(mf_css_animator_update_node(anim, 888, &pulse, box, &env, 0.1f, &live));
    }
    CHECK_NEAR(live.opacity, 0.6f, 0.05f);

    mf_css_animator_set_reduced_motion(anim, true);
    bool rmActive = mf_css_animator_update_node(anim, 777, &resIdle, box, &env, 1.0f / 60.0f, &live);
    CHECK(!rmActive);
    CHECK_NEAR(live.bg_color.srgb.r, resIdle.bg_color.srgb.r, 0.01f);

    mf_css_animator_destroy(anim);
    free(sheet);
}

/* =========================================================================
 * 7. Safety Fuzzing & Performance Microbenchmarks
 * ========================================================================= */
static void test_safety_and_benchmarks(void) {
    CHECK(mf_css_tree_hit_test(NULL, NAN, INFINITY) == MF_CSS_INVALID);
    MfCssColor nanCol = mf_css_color_oklch(NAN, INFINITY, -NAN, NAN);
    CHECK(isfinite(nanCol.srgb.r) && isfinite(nanCol.srgb.g) && isfinite(nanCol.srgb.b) && isfinite(nanCol.srgb.a));

    MfCssTree *tree = mf_css_tree_create();
    MfCssStyle rootS = mf_css_style_default();
    mf_css_set_display(&rootS, MF_CSS_DISPLAY_GRID);
    mf_css_set_size(&rootS, mf_css_px(1440.0f), mf_css_px(900.0f));
    mf_css_set_grid_cols_repeat(&rootS, MF_CSS_REPEAT_COUNT, 12, mf_css_track_fr(1.0f));
    mf_css_set_gap(&rootS, mf_css_px(8.0f), mf_css_px(8.0f));
    rootS.grid_auto_rows = mf_css_track_px(32.0f);
    rootS.explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_GRID_AUTO_TRACKS);
    uint32_t root = mf_css_tree_add_node(tree, MF_CSS_INVALID, &rootS);
    MfCssStyle cell = mf_css_style_default();
    for (int i = 0; i < 511; i++) mf_css_tree_add_node(tree, root, &cell);

    double t0 = now_us();
    for (int it = 0; it < 200; it++) mf_css_tree_solve(tree, root, 0, 0, 1440.0f, 900.0f);
    double grid_us = (now_us() - t0) / 200.0;

    MfCssTransform xf; memset(&xf, 0, sizeof(xf));
    xf.origin_x = mf_css_pct(50.0f); xf.origin_y = mf_css_pct(50.0f);
    xf.ops[0] = mf_css_perspective_op(800.0f);
    xf.ops[1] = mf_css_rotate_y(35.0f);
    xf.ops[2] = mf_css_scale(1.15f, 1.15f);
    xf.op_count = 3;
    MfCssEnv env = mf_css_env_default(1440.0f, 900.0f);
    MfCssMat4 mA = mf_css_mat4_identity();
    MfCssMat4 mB = mf_css_transform_to_mat4(&xf, (MfRect){ 100, 100, 200, 150 }, &env);
    volatile float sink = 0.0f;
    t0 = now_us();
    for (int i = 0; i < 10000; i++) {
        MfCssMat4 r = mf_css_mat4_lerp(mA, mB, 0.37f);
        sink += r.m[0];
    }
    double slerp_us = (now_us() - t0) / 10000.0;
    (void)sink;

    printf("  [bench] 512-node CSS Grid solve: %.1f us/frame | 3D Mat4 Decompose+SLERP: %.2f us/op\n",
           grid_us, slerp_us);
    CHECK(grid_us < 5000.0);

    mf_css_tree_destroy(tree);

    MfMemBudgetStats ms = mf_mem_budget_stats(NULL);
    CHECK(ms.live_objects == 0);
    CHECK(ms.current_bytes == 0);
}

/* =========================================================================
 * 8. Memory Footprint, Style Interning, Parser & Grid/Text/Anim Regressions
 * ========================================================================= */
static void test_memory_and_regressions(void) {
    /* 8A. Compact struct sizes & memory introspection */
    CHECK(sizeof(MfCssStyle) == 4040);
    CHECK(sizeof(MfCssRuleHeader) == 72);
    CHECK(sizeof(MfCssStyleSheet) == 79376);
    CHECK(sizeof(MfCssStyleSheet) <= 96u * 1024u);
    CHECK(mf_css_sheet_memory_bytes(NULL) == 79376);
    CHECK(sizeof(MfCssAnimator) == 231856);
    CHECK(mf_css_animator_memory_bytes(NULL) == 231856);
    size_t base_tree_bytes = mf_css_tree_memory_bytes(NULL);
    CHECK(base_tree_bytes < 512u * 1024u);

    MfCssTree *tree = mf_css_tree_create();
    CHECK(tree != NULL);
    MfCssStyle gRoot = mf_css_style_default();
    mf_css_set_display(&gRoot, MF_CSS_DISPLAY_GRID);
    mf_css_set_size(&gRoot, mf_css_px(1200.0f), mf_css_px(800.0f));
    mf_css_set_grid_cols_repeat(&gRoot, MF_CSS_REPEAT_COUNT, 8, mf_css_track_fr(1.0f));
    uint32_t gr = mf_css_tree_add_node(tree, MF_CSS_INVALID, &gRoot);
    MfCssStyle cellS = mf_css_style_default();
    mf_css_set_bg_color(&cellS, mf_css_color_hex(0x1E293B, 1.0f));
    uint32_t c0 = mf_css_tree_add_node(tree, gr, &cellS);
    uint32_t c1 = mf_css_tree_add_node(tree, gr, &cellS);
    for (int i = 2; i < 511; i++) mf_css_tree_add_node(tree, gr, &cellS);
    mf_css_tree_solve(tree, gr, 0.0f, 0.0f, 1200.0f, 800.0f);

    /* 512 nodes deduplicate to <= 4 unique interned styles and stay < 512 KB total! */
    uint32_t uniq = mf_css_tree_unique_style_count(tree);
    size_t live_tree_bytes = mf_css_tree_memory_bytes(tree);
    CHECK(uniq <= 4);
    CHECK(live_tree_bytes < 512u * 1024u);

    /* Copy-on-write safety: mutating c0 style does not mutate c1 */
    MfCssStyle redCell = cellS;
    mf_css_set_bg_color(&redCell, mf_css_color_hex(0xFF0000, 1.0f));
    CHECK(mf_css_tree_set_style(tree, c0, &redCell));
    CHECK_NEAR(mf_css_tree_get_style(tree, c0)->bg_color.srgb.r, 1.0f, 1e-3f);
    CHECK_NEAR(mf_css_tree_get_style(tree, c1)->bg_color.srgb.r, 0x1E / 255.0f, 1e-3f);

    /* Overflow style slab test (>32 unique styles) & clean reuse across reset */
    mf_css_tree_reset(tree);
    uint32_t ovRoot = mf_css_tree_add_node(tree, MF_CSS_INVALID, &gRoot);
    for (int i = 0; i < 48; i++) {
        MfCssStyle s = mf_css_style_default();
        mf_css_set_opacity(&s, 0.1f + 0.015f * (float)i);
        uint32_t id = mf_css_tree_add_node(tree, ovRoot, &s);
        CHECK(id != MF_CSS_INVALID);
    }
    CHECK(mf_css_tree_unique_style_count(tree) >= 48);
    mf_css_tree_solve(tree, ovRoot, 0, 0, 1200.0f, 800.0f);
    CHECK_NEAR(mf_css_tree_get_computed_style(tree, 40)->opacity, 0.1f + 0.015f * 39.0f, 1e-3f);

    /* 8B. Color parser edge cases (scientific notation, grad, CSS4 none, trailing garbage) */
    MfCssColor col;
    CHECK(mf_css_color_parse_cstr("rgb(1e2 50 0)", &col));
    CHECK_NEAR(col.srgb.r, 100.0f / 255.0f, 1e-2f);
    CHECK(mf_css_color_parse_cstr("hsl(200grad 100% 50%)", &col));
    CHECK_NEAR(col.srgb.r, 0.0f, 0.02f);
    CHECK_NEAR(col.srgb.g, 1.0f, 0.02f);
    CHECK_NEAR(col.srgb.b, 1.0f, 0.02f);
    CHECK(mf_css_color_parse_cstr("oklch(0.6 none 200deg)", &col));
    CHECK_NEAR(col.oklch.c, 0.0f, 1e-3f);
    CHECK(!mf_css_color_parse_cstr("rgb(10 20 30 junk)", &col));

    /* 8C. Parser & sparse stylesheet regressions (non-clobber shorthands, calc, animation, ::before) */
    MfCssStyleSheet *sh = (MfCssStyleSheet *)calloc(1, sizeof(MfCssStyleSheet));
    MfCssAnimator *an = mf_css_animator_create();
    mf_css_sheet_init(sh);
    const char *css =
        "@charset \"utf-8\";\n"
        ":root { --p1: 10px; --p2: 20px; }\n"
        "@keyframes fade { from { opacity: 0.0; } to { opacity: 1.0; } }\n"
        ".box {\n"
        "  padding: var(--p1) var(--p2);\n"
        "  min-width: 80px; min-height: 30px;\n"
        "  width: calc(50% - 2 * 10px);\n"
        "  max-width: min(500px, 320px);\n"
        "  height: clamp(20px, 80px, 60px);\n"
        "  overflow: hidden;\n"
        "  border: 2px solid #ffffff ! important;\n"
        "  grid-column: 1 / 3;\n"
        "  font-variant-numeric: tabular-nums;\n"
        "  vertical-align: middle;\n"
        "  filter: blur(4px) drop-shadow(2px 3px 6px #000000);\n"
        "  box-shadow: 0 4px -8px #000000;\n"
        "  transition: opacity 0.2s linear;\n"
        "  animation: fade 1.0s 3 linear forwards;\n"
        "}\n"
        ".box:hover {\n"
        "  padding-right: 36px;\n"
        "  min-height: 44px;\n"
        "  overflow-y: scroll;\n"
        "  border-left: 4px solid #ff0000;\n"
        "  grid-row: 2;\n"
        "}\n"
        "button.tab.active { opacity: 0.77; }\n"
        ".box::before { background: #ff0000; }\n"
        ".box .child { background: #00ff00; }\n"
        "@media (prefers-reduced-motion: no-preference) { .motion-ok { opacity: 0.88; } }\n";

    uint32_t added = mf_css_parse_stylesheet_cstr(css, sh, an);
    CHECK(added == 5); /* .box, .box:hover, button.tab.active, .box .child, .motion-ok (::before rejected!) */

    MfCssEnv env = mf_css_env_default(1280.0f, 800.0f);
    MfCssStyle def = mf_css_style_default();
    uint64_t boxSel[1] = { mf_css_hash_str(".box") };
    MfCssStyle bIdle = mf_css_sheet_resolve(sh, &def, boxSel, 1, MF_CSS_STATE_NONE, &env);
    MfCssStyle bHov  = mf_css_sheet_resolve(sh, &def, boxSel, 1, MF_CSS_STATE_HOVER, &env);

    /* Balanced var() parsing: padding: var(--p1) var(--p2) -> 10px 20px */
    CHECK_NEAR(bIdle.padding[0].value, 10.0f, 1e-3f);
    CHECK_NEAR(bIdle.padding[1].value, 20.0f, 1e-3f);
    /* Shorthand non-clobber on :hover */
    CHECK_NEAR(bHov.padding[0].value, 10.0f, 1e-3f);
    CHECK_NEAR(bHov.padding[1].value, 36.0f, 1e-3f);
    CHECK_NEAR(bHov.min_width.value, 80.0f, 1e-3f);
    CHECK_NEAR(bHov.min_height.value, 44.0f, 1e-3f);
    CHECK(bHov.overflow_x == MF_CSS_OVERFLOW_HIDDEN && bHov.overflow_y == MF_CSS_OVERFLOW_SCROLL);
    CHECK_NEAR(bHov.border_width[0], 2.0f, 1e-3f);
    CHECK_NEAR(bHov.border_width[3], 4.0f, 1e-3f);
    CHECK_NEAR(bHov.border_color[3].srgb.r, 1.0f, 1e-3f);
    CHECK_NEAR(bHov.border_color[0].srgb.g, 1.0f, 1e-3f);
    CHECK(bHov.grid_place.col_start == 1 && bHov.grid_place.col_end == 3 && bHov.grid_place.row_start == 2);
    /* calc/min/clamp folding */
    CHECK(bIdle.width.unit == MF_CSS_UNIT_CALC_PX_PCT);
    CHECK_NEAR(bIdle.width.value, -20.0f, 1e-3f);
    CHECK_NEAR(bIdle.width.secondary, 50.0f, 1e-3f);
    CHECK_NEAR(bIdle.max_width.value, 320.0f, 1e-3f);
    CHECK_NEAR(bIdle.height.value, 60.0f, 1e-3f);
    /* tabular-nums, vertical-align, filter drop-shadow, non-negative box-shadow blur */
    CHECK(bIdle.typo.tabular_nums);
    CHECK(bIdle.typo.vertical_align == MF_CSS_VALIGN_MIDDLE);
    CHECK_NEAR(bIdle.filter.blur_px, 4.0f, 1e-3f);
    CHECK_NEAR(bIdle.filter.drop_shadow_blur, 6.0f, 1e-3f);
    CHECK(bIdle.shadow_count == 1 && bIdle.shadows[0].blur_radius >= 0.0f);
    /* animation: fade 1.0s 3 linear forwards -> duration=1, delay=0, iteration_count=3 */
    CHECK(bIdle.animation.keyframes_id != 0);
    CHECK_NEAR(bIdle.animation.duration, 1.0f, 1e-3f);
    CHECK_NEAR(bIdle.animation.delay, 0.0f, 1e-3f);
    CHECK_NEAR(bIdle.animation.iteration_count, 3.0f, 1e-3f);
    /* ::before did not pollute .box bg_color */
    CHECK(bIdle.bg_color.srgb.a < 0.01f);

    /* 3-part compound selector button.tab.active */
    uint64_t compMatch[3] = { mf_css_hash_str("button"), mf_css_hash_str(".tab"), mf_css_hash_str(".active") };
    uint64_t compMiss[2]  = { mf_css_hash_str("button"), mf_css_hash_str(".tab") };
    CHECK_NEAR(mf_css_sheet_resolve(sh, &def, compMatch, 3, 0, &env).opacity, 0.77f, 1e-3f);
    CHECK_NEAR(mf_css_sheet_resolve(sh, &def, compMiss, 2, 0, &env).opacity, 1.0f, 1e-3f);

    /* prefers-reduced-motion: no-preference */
    uint64_t motSel[1] = { mf_css_hash_str(".motion-ok") };
    CHECK_NEAR(mf_css_sheet_resolve(sh, &def, motSel, 1, 0, &env).opacity, 0.88f, 1e-3f);
    env.reduced_motion = true;
    CHECK_NEAR(mf_css_sheet_resolve(sh, &def, motSel, 1, 0, &env).opacity, 1.0f, 1e-3f);
    env.reduced_motion = false;

    /* Property-filtered transition: opacity animates, bg_color snaps immediately */
    MfCssStyle tA = mf_css_style_default();
    mf_css_set_opacity(&tA, 0.2f);
    mf_css_set_bg_color(&tA, mf_css_color_hex(0x000000, 1.0f));
    mf_css_add_transition(&tA, MF_CSS_ANIM_PROP_OPACITY, 0.4f, 0.0f, mf_css_timing_linear());
    MfCssStyle tB = tA;
    mf_css_set_opacity(&tB, 1.0f);
    mf_css_set_bg_color(&tB, mf_css_color_hex(0xFFFFFF, 1.0f));
    MfCssStyle live;
    MfRect abox = { 0, 0, 100, 40 };
    mf_css_animator_update_node(an, 4242, &tA, abox, &env, 0.016f, &live);
    CHECK(mf_css_animator_update_node(an, 4242, &tB, abox, &env, 0.1f, &live));
    CHECK(mf_css_animator_update_node(an, 4242, &tB, abox, &env, 0.1f, &live));
    CHECK_NEAR(live.opacity, 0.6f, 0.05f);
    CHECK_NEAR(live.bg_color.srgb.r, 1.0f, 1e-3f); /* bg_color was NOT filtered -> snapped immediately! */
    CHECK(!mf_css_animator_is_reduced_motion(an));
    mf_css_animator_set_reduced_motion(an, true);
    CHECK(mf_css_animator_is_reduced_motion(an));

    /* styleInherit: white-space inherits even when child has UA overflow_wrap=1 */
    MfCssStyle parS = mf_css_style_default();
    parS.typo.white_space = MF_CSS_WS_NOWRAP;
    parS.explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_WHITE_SPACE);
    MfCssStyle chS = mf_css_style_default();
    chS.typo.overflow_wrap = MF_CSS_WRAP_BREAK_WORD;
    mf_css_style_inherit(&chS, &parS);
    CHECK(chS.typo.white_space == MF_CSS_WS_NOWRAP);
    CHECK(chS.typo.overflow_wrap == MF_CSS_WRAP_BREAK_WORD);

    /* 8D. Grid & Positioning regressions: auto-fit gap collapse, fr<1, reversed lines, sticky, display:none, asymmetric radius */
    mf_css_tree_reset(tree);
    MfCssStyle afGap = mf_css_style_default();
    mf_css_set_display(&afGap, MF_CSS_DISPLAY_GRID);
    mf_css_set_size(&afGap, mf_css_px(600.0f), mf_css_px(100.0f));
    mf_css_set_gap(&afGap, mf_css_px(0.0f), mf_css_px(20.0f));
    mf_css_set_grid_cols_repeat(&afGap, MF_CSS_REPEAT_AUTO_FIT, 0, mf_css_track_minmax(mf_css_px(120.0f), mf_css_fr(1.0f)));
    uint32_t afgRoot = mf_css_tree_add_node(tree, MF_CSS_INVALID, &afGap);
    MfCssStyle defItem = mf_css_style_default();
    uint32_t afg0 = mf_css_tree_add_node(tree, afgRoot, &defItem);
    uint32_t afg1 = mf_css_tree_add_node(tree, afgRoot, &defItem);
    mf_css_tree_solve(tree, afgRoot, 0, 0, 600.0f, 100.0f);
    CHECK_NEAR(mf_css_tree_get_layout(tree, afg0).border_box.w, 290.0f, 1.0f);
    CHECK_NEAR(mf_css_tree_get_layout(tree, afg1).border_box.w, 290.0f, 1.0f);

    /* W3C §11.7.1: sum(fr) < 1 does NOT stretch to fill 100% */
    mf_css_tree_reset(tree);
    MfCssStyle subFr = mf_css_style_default();
    mf_css_set_display(&subFr, MF_CSS_DISPLAY_GRID);
    mf_css_set_size(&subFr, mf_css_px(400.0f), mf_css_px(80.0f));
    MfCssTrackSize frCols[2] = { mf_css_track_fr(0.25f), mf_css_track_fr(0.25f) };
    mf_css_set_grid_cols(&subFr, frCols, 2);
    uint32_t sfrRoot = mf_css_tree_add_node(tree, MF_CSS_INVALID, &subFr);
    uint32_t sfr0 = mf_css_tree_add_node(tree, sfrRoot, &defItem);
    uint32_t sfr1 = mf_css_tree_add_node(tree, sfrRoot, &defItem);
    mf_css_tree_solve(tree, sfrRoot, 0, 0, 400.0f, 80.0f);
    CHECK_NEAR(mf_css_tree_get_layout(tree, sfr0).border_box.w, 100.0f, 1.0f);
    CHECK_NEAR(mf_css_tree_get_layout(tree, sfr1).border_box.w, 100.0f, 1.0f);

    /* Reversed grid lines (4 / 2) + display:none hiding descendant + sticky in scrolled container + asymmetric radius hit-test */
    mf_css_tree_reset(tree);
    MfCssStyle rRootS = mf_css_style_default();
    mf_css_set_display(&rRootS, MF_CSS_DISPLAY_GRID);
    mf_css_set_size(&rRootS, mf_css_px(400.0f), mf_css_px(200.0f));
    mf_css_set_grid_cols_repeat(&rRootS, MF_CSS_REPEAT_COUNT, 4, mf_css_track_px(100.0f));
    uint32_t rr = mf_css_tree_add_node(tree, MF_CSS_INVALID, &rRootS);
    MfCssStyle revItem = mf_css_style_default();
    mf_css_parse_declarations_cstr("grid-column: 4 / 2; height: 40px;", &revItem, NULL);
    uint32_t revN = mf_css_tree_add_node(tree, rr, &revItem);

    MfCssStyle hideS = mf_css_style_default();
    mf_css_set_display(&hideS, MF_CSS_DISPLAY_NONE);
    uint32_t hideParent = mf_css_tree_add_node(tree, rr, &hideS);
    MfCssStyle hideChildS = mf_css_style_default();
    mf_css_set_size(&hideChildS, mf_css_px(100.0f), mf_css_px(50.0f));
    uint32_t hideChild = mf_css_tree_add_node(tree, hideParent, &hideChildS);
    mf_css_tree_solve(tree, rr, 0, 0, 400.0f, 200.0f);
    MfCssLayoutResult lRev = mf_css_tree_get_layout(tree, revN);
    CHECK(lRev.grid_col_start == 1 && lRev.grid_col_end == 3);
    CHECK_NEAR(lRev.border_box.w, 200.0f, 0.5f);
    CHECK(!mf_css_tree_get_layout(tree, hideChild).visible);

    /* Sticky inside scrolled container */
    mf_css_tree_reset(tree);
    MfCssStyle scRootS = mf_css_style_default();
    mf_css_set_size(&scRootS, mf_css_px(300.0f), mf_css_px(200.0f));
    mf_css_set_overflow(&scRootS, MF_CSS_OVERFLOW_HIDDEN, MF_CSS_OVERFLOW_SCROLL);
    uint32_t scr = mf_css_tree_add_node(tree, MF_CSS_INVALID, &scRootS);
    MfCssStyle stS = mf_css_style_default();
    mf_css_set_position(&stS, MF_CSS_POS_STICKY);
    mf_css_set_size(&stS, mf_css_px(300.0f), mf_css_px(30.0f));
    mf_css_set_inset(&stS, mf_css_px(10.0f), mf_css_auto(), mf_css_auto(), mf_css_auto());
    uint32_t stk = mf_css_tree_add_node(tree, scr, &stS);
    MfCssStyle tallS = mf_css_style_default();
    mf_css_set_size(&tallS, mf_css_px(300.0f), mf_css_px(500.0f));
    mf_css_tree_add_node(tree, scr, &tallS);
    mf_css_tree_set_scroll(tree, scr, 0.0f, 120.0f);
    mf_css_tree_solve(tree, scr, 0, 0, 300.0f, 200.0f);
    CHECK_NEAR(mf_css_tree_get_layout(tree, stk).border_box.y, 10.0f, 1.0f);

    /* Asymmetric border-radius hit-test (40px TL, 0px TR/BR/BL) */
    mf_css_tree_reset(tree);
    MfCssStyle arRoot = mf_css_style_default();
    mf_css_set_size(&arRoot, mf_css_px(200.0f), mf_css_px(200.0f));
    uint32_t arr = mf_css_tree_add_node(tree, MF_CSS_INVALID, &arRoot);
    MfCssStyle arBox = mf_css_style_default();
    mf_css_set_size(&arBox, mf_css_px(100.0f), mf_css_px(100.0f));
    mf_css_set_radius(&arBox, mf_css_px(40.0f), mf_css_px(0.0f), mf_css_px(0.0f), mf_css_px(0.0f));
    uint32_t arb = mf_css_tree_add_node(tree, arr, &arBox);
    mf_css_tree_solve(tree, arr, 0, 0, 200.0f, 200.0f);
    CHECK(mf_css_tree_hit_test(tree, 2.0f, 2.0f) == arr);  /* TL corner clipped outside 40px radius */
    CHECK(mf_css_tree_hit_test(tree, 98.0f, 2.0f) == arb); /* TR corner is sharp 0px -> hits arBox! */

    /* 8E. Typography regressions: pre-wrap newlines & indentation, pre line-clamp ellipsis, UTF-8 boundary */
    float cw = 8.0f;
    MfCssStyle preS = mf_css_style_default();
    preS.typo.white_space = MF_CSS_WS_PRE_WRAP;
    MfCssLineBreakResult pw = mf_css_break_lines_cstr("  indented\nline2", 1e9f, &preS.typo, mono_advance, &cw);
    CHECK(pw.line_count == 2);
    CHECK(pw.lines[0].start_byte == 0 && pw.lines[0].len_bytes == 10); /* leading 2 spaces preserved! */

    preS.typo.white_space = MF_CSS_WS_PRE;
    preS.typo.line_clamp = 1;
    preS.typo.text_overflow = MF_CSS_TEXT_OVERFLOW_ELLIPSIS;
    MfCssLineBreakResult prc = mf_css_break_lines_cstr("first\nsecond", 200.0f, &preS.typo, mono_advance, &cw);
    CHECK(prc.line_count == 1 && prc.lines[0].truncated_ellipsis);

    /* UTF-8 truncation boundary: "aé" (bytes: 61 C3 A9) into cap=3 (max 2 content bytes) must not split C3 A9 */
    char ubuf[3];
    size_t un = mf_css_transform_text("a\xC3\xA9", 3, MF_CSS_TEXT_TRANSFORM_UPPERCASE, ubuf, sizeof(ubuf));
    CHECK(un == 1 && ubuf[0] == 'A' && ubuf[1] == '\0');

    mf_css_animator_destroy(an);
    free(sh);
    mf_css_tree_destroy(tree);
}

/* =========================================================================
 * 9. Extended CSS Selectors: Combinators, Structural Pseudos, :not() & [attr]
 * ========================================================================= */
static void test_extended_css_selectors(void) {
    MfCssStyleSheet *sh = (MfCssStyleSheet *)calloc(1, sizeof(MfCssStyleSheet));
    CHECK(sh != NULL);
    mf_css_sheet_init(sh);

    const char *css =
        /* Combinators & multi-level */
        ".card > h3 { opacity: 0.91; }\n"
        ".sidebar .nav-tab.active { opacity: 0.82; }\n"
        "nav > button:hover { opacity: 0.73; }\n"
        /* Structural pseudo-classes */
        "li:first-child { opacity: 0.11; }\n"
        "li:last-child { opacity: 0.22; }\n"
        "li:nth-child(odd) { opacity: 0.33; }\n"
        "li:nth-child(even) { opacity: 0.44; }\n"
        "li:nth-child(3) { opacity: 0.55; }\n"
        "div:empty { opacity: 0.66; }\n"
        /* :not() and attribute selectors (work directly in mf_css_sheet_resolve too!) */
        "button:not(.muted) { opacity: 0.85; }\n"
        "button:not([disabled]) { padding-left: 14px; }\n"
        "*:not(span) { padding-right: 12px; }\n"
        "mf-modal[open] { opacity: 0.95; }\n"
        "div[data-x=\"y\"] { padding-top: 22px; }\n"
        /* Unsupported pseudo-elements and sibling combinators are cleanly skipped */
        ".card::after { opacity: 0.10; }\n"
        "h1 + p { opacity: 0.10; }\n"
        "h1 ~ p { opacity: 0.10; }\n";

    uint32_t added = mf_css_parse_stylesheet_cstr(css, sh, NULL);
    CHECK(added == 14);
    CHECK(sh->rule_count == 14);

    /* Standalone mf_css_sheet_resolve: ignores combinator/structural rules, applies :not() & [attr] */
    MfCssEnv env = mf_css_env_default(1280.0f, 800.0f);
    MfCssStyle def = mf_css_style_default();

    /* button without .muted or [disabled] matches button:not(.muted), button:not([disabled]), *:not(span) */
    uint64_t btnPlain[1] = { mf_css_hash_str("button") };
    MfCssStyle rPlain = mf_css_sheet_resolve(sh, &def, btnPlain, 1, MF_CSS_STATE_NONE, &env);
    CHECK_NEAR(rPlain.opacity, 0.85f, 1e-3f);
    CHECK_NEAR(rPlain.padding[3].value, 14.0f, 1e-3f);
    CHECK_NEAR(rPlain.padding[1].value, 12.0f, 1e-3f);

    /* button.muted[disabled] is excluded by :not(.muted) and :not([disabled]) */
    uint64_t btnMutedDis[3] = { mf_css_hash_str("button"), mf_css_hash_str(".muted"), mf_css_hash_str("[disabled]") };
    MfCssStyle rMuted = mf_css_sheet_resolve(sh, &def, btnMutedDis, 3, MF_CSS_STATE_DISABLED, &env);
    CHECK_NEAR(rMuted.opacity, 1.0f, 1e-3f);
    CHECK_NEAR(rMuted.padding[3].value, 0.0f, 1e-3f);

    /* span is excluded by *:not(span) */
    uint64_t spanSel[1] = { mf_css_hash_str("span") };
    MfCssStyle rSpan = mf_css_sheet_resolve(sh, &def, spanSel, 1, MF_CSS_STATE_NONE, &env);
    CHECK_NEAR(rSpan.padding[1].value, 0.0f, 1e-3f);

    /* mf-modal[open] and div[data-x="y"] */
    uint64_t modalOpen[2] = { mf_css_hash_str("mf-modal"), mf_css_hash_str("[open]") };
    MfCssStyle rModal = mf_css_sheet_resolve(sh, &def, modalOpen, 2, MF_CSS_STATE_NONE, &env);
    CHECK_NEAR(rModal.opacity, 0.95f, 1e-3f);

    uint64_t divAttr[2] = { mf_css_hash_str("div"), mf_css_hash_str("[data-x=y]") };
    MfCssStyle rAttr = mf_css_sheet_resolve(sh, &def, divAttr, 2, MF_CSS_STATE_NONE, &env);
    CHECK_NEAR(rAttr.padding[0].value, 22.0f, 1e-3f);

    /* Combinator rule `.card > h3` does NOT falsely match bare `h3` without DOM context */
    uint64_t h3Sel[1] = { mf_css_hash_str("h3") };
    MfCssStyle rH3 = mf_css_sheet_resolve(sh, &def, h3Sel, 1, MF_CSS_STATE_NONE, &env);
    CHECK_NEAR(rH3.opacity, 1.0f, 1e-3f);

    free(sh);

    MfMemBudgetStats ms = mf_mem_budget_stats(NULL);
    CHECK(ms.live_objects == 0 && ms.current_bytes == 0);
}

int main(void) {
    printf("[test_css] Running comprehensive General CSS Styling & Grid Layout C-ABI suite...\n");
    test_colors();
    test_lengths_images_filters();
    test_css_grid();
    test_positioning_transforms_hittest();
    test_typography();
    test_cascade_and_animations();
    test_safety_and_benchmarks();
    test_memory_and_regressions();
    test_extended_css_selectors();

    printf("[test_css] Passed %d checks, %d failed.\n", g_pass, g_fail);
    return (g_fail == 0) ? 0 : 1;
}
