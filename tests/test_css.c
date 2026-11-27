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

int main(void) {
    printf("[test_css] Running comprehensive General CSS Styling & Grid Layout C-ABI suite...\n");
    test_colors();
    test_lengths_images_filters();
    test_css_grid();
    test_positioning_transforms_hittest();
    test_typography();
    test_cascade_and_animations();
    test_safety_and_benchmarks();

    printf("[test_css] Passed %d checks, %d failed.\n", g_pass, g_fail);
    return (g_fail == 0) ? 0 : 1;
}
