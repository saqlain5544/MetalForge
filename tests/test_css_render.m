#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import <MetalKit/MetalKit.h>
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#import "mf_css_metal.h"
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

@interface MFCssTestScene : NSObject <MFMetalSceneDelegate>
@property (nonatomic, strong) MFCssRenderer *css;
@property (nonatomic, assign) MfCssTree *tree;
@property (nonatomic, assign) MfCssAnimator *animator;
@property (nonatomic, assign) uint32_t rootId;
@property (nonatomic, assign) uint32_t tiltedCardId;
@property (nonatomic, assign) uint32_t imageId;
@property (nonatomic, assign) uint32_t kfId;
@property (nonatomic, assign) BOOL lastAnimating;
@end

@implementation MFCssTestScene

- (void)buildSceneWithGfx:(MFMetalContext *)gfx {
    /* Generate a procedural 128x128 vibrant checkerboard + gradient RGBA8 GPU image */
    const uint32_t W = 128, H = 128;
    uint8_t *rgba = (uint8_t *)malloc((size_t)W * H * 4u);
    for (uint32_t y = 0; y < H; y++) {
        for (uint32_t x = 0; x < W; x++) {
            uint32_t idx = (y * W + x) * 4u;
            BOOL chk = (((x / 16u) + (y / 16u)) & 1u) == 0u;
            float u = (float)x / (float)W;
            float v = (float)y / (float)H;
            rgba[idx + 0] = (uint8_t)(chk ? (40 + u * 210) : (20 + v * 100));
            rgba[idx + 1] = (uint8_t)(chk ? (90 + v * 155) : (180 + u * 70));
            rgba[idx + 2] = (uint8_t)(chk ? (220 - u * 120) : (240 - v * 90));
            rgba[idx + 3] = 255;
        }
    }
    _imageId = [gfx createImageFromRGBA8:rgba width:W height:H];
    free(rgba);

    /* Register a pulsing @keyframes animation */
    MfCssKeyframe kfs[2];
    kfs[0].offset = 0.0f; kfs[0].style = mf_css_style_default(); mf_css_set_opacity(&kfs[0].style, 0.78f); kfs[0].timing = mf_css_timing_ease_in_out();
    kfs[1].offset = 1.0f; kfs[1].style = mf_css_style_default(); mf_css_set_opacity(&kfs[1].style, 1.0f);  kfs[1].timing = mf_css_timing_ease_in_out();
    _kfId = mf_css_animator_register_keyframes(_animator, kfs, 2);

    mf_css_tree_reset(_tree);

    /* Root 12-column CSS Grid dashboard with dark OKLCH radial background */
    MfCssStyle rootS = mf_css_style_default();
    mf_css_set_display(&rootS, MF_CSS_DISPLAY_GRID);
    mf_css_set_size(&rootS, mf_css_pct(100.0f), mf_css_pct(100.0f));
    mf_css_set_padding_all(&rootS, mf_css_px(24.0f));
    mf_css_set_gap(&rootS, mf_css_px(18.0f), mf_css_px(18.0f));
    mf_css_set_grid_cols_repeat(&rootS, MF_CSS_REPEAT_COUNT, 12, mf_css_track_fr(1.0f));
    MfCssTrackSize rows[3] = {
        mf_css_track_px(82.0f),
        mf_css_track_fr(1.0f),
        mf_css_track_px(210.0f)
    };
    mf_css_set_grid_rows(&rootS, rows, 3);
    mf_css_set_bg_color(&rootS, mf_css_color_oklch(0.16f, 0.025f, 260.0f, 1.0f));
    rootS.bg_gradient.type = MF_CSS_GRAD_RADIAL;
    rootS.bg_gradient.center_x = 0.22f; rootS.bg_gradient.center_y = 0.18f;
    rootS.bg_gradient.radius_x = 0.9f;  rootS.bg_gradient.radius_y = 0.9f;
    rootS.bg_gradient.interp_space = MF_CSS_COLOR_OKLAB;
    rootS.bg_gradient.stop_count = 3;
    rootS.bg_gradient.stops[0] = (MfCssGradientStop){ mf_css_color_oklch(0.28f, 0.08f, 275.0f, 1.0f), 0.0f };
    rootS.bg_gradient.stops[1] = (MfCssGradientStop){ mf_css_color_oklch(0.18f, 0.04f, 250.0f, 1.0f), 0.55f };
    rootS.bg_gradient.stops[2] = (MfCssGradientStop){ mf_css_color_oklch(0.13f, 0.02f, 240.0f, 1.0f), 1.0f };
    rootS.explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_BG_GRADIENT);
    _rootId = mf_css_tree_add_node(_tree, MF_CSS_INVALID, &rootS);

    mf_css_tree_add_grid_area(_tree, _rootId, "header", 1, 13, 1, 2);
    mf_css_tree_add_grid_area(_tree, _rootId, "hero",   1, 8,  2, 3);
    mf_css_tree_add_grid_area(_tree, _rootId, "card3d", 8, 13, 2, 3);
    mf_css_tree_add_grid_area(_tree, _rootId, "conic",  1, 5,  3, 4);
    mf_css_tree_add_grid_area(_tree, _rootId, "photo",  5, 9,  3, 4);
    mf_css_tree_add_grid_area(_tree, _rootId, "typo",   9, 13, 3, 4);

    /* 1. Header bar with multi-stop OKLCH linear gradient, Apple G2 squircle & Gaussian drop shadow */
    MfCssStyle hdr = mf_css_style_default();
    mf_css_set_grid_area(&hdr, "header");
    mf_css_set_padding(&hdr, mf_css_px(18.0f), mf_css_px(24.0f), mf_css_px(18.0f), mf_css_px(24.0f));
    mf_css_set_radius_all(&hdr, mf_css_px(20.0f));
    hdr.corner_squircle = 4.2f;
    mf_css_set_border_all(&hdr, 1.25f, MF_CSS_BORDER_SOLID, mf_css_color_rgba(1, 1, 1, 0.16f));
    hdr.bg_gradient.type = MF_CSS_GRAD_LINEAR;
    hdr.bg_gradient.angle_deg = 105.0f;
    hdr.bg_gradient.interp_space = MF_CSS_COLOR_OKLAB;
    hdr.bg_gradient.stop_count = 3;
    hdr.bg_gradient.stops[0] = (MfCssGradientStop){ mf_css_color_oklch(0.58f, 0.21f, 265.0f, 1.0f), 0.0f };
    hdr.bg_gradient.stops[1] = (MfCssGradientStop){ mf_css_color_oklch(0.62f, 0.22f, 315.0f, 1.0f), 0.52f };
    hdr.bg_gradient.stops[2] = (MfCssGradientStop){ mf_css_color_oklch(0.68f, 0.19f, 35.0f,  1.0f), 1.0f };
    mf_css_add_shadow(&hdr, 0.0f, 10.0f, 26.0f, -2.0f, mf_css_color_rgba(0, 0, 0, 0.45f), false);
    hdr.typo.font_size = mf_css_px(24.0f);
    hdr.typo.font_weight = 700.0f;
    hdr.typo.color = mf_css_color_hex(0xFFFFFF, 1.0f);
    hdr.typo.vertical_align = MF_CSS_VALIGN_MIDDLE;
    hdr.typo.text_shadow = (MfCssTextShadow){ 0.0f, 2.0f, 6.0f, mf_css_color_rgba(0, 0, 0, 0.45f) };
    hdr.explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_BG_GRADIENT) | MF_CSS_BIT(MF_CSS_PROP_FONT_SIZE) | MF_CSS_BIT(MF_CSS_PROP_FONT_WEIGHT) | MF_CSS_BIT(MF_CSS_PROP_COLOR);
    uint32_t hdrId = mf_css_tree_add_node(_tree, _rootId, &hdr);
    [_css setText:"MetalForge General CSS Engine — Grid, OKLCH, 3D & GPU Shaders" forNode:hdrId inTree:_tree];

    /* 2. Hero card with Subgrid + inset shadow + per-side dashed/double borders */
    MfCssStyle hero = mf_css_style_default();
    mf_css_set_display(&hero, MF_CSS_DISPLAY_GRID);
    mf_css_set_grid_area(&hero, "hero");
    mf_css_set_padding_all(&hero, mf_css_px(18.0f));
    mf_css_set_gap(&hero, mf_css_px(14.0f), mf_css_px(14.0f));
    mf_css_set_grid_cols_repeat(&hero, MF_CSS_REPEAT_COUNT, 2, mf_css_track_fr(1.0f));
    mf_css_set_grid_rows_repeat(&hero, MF_CSS_REPEAT_COUNT, 2, mf_css_track_fr(1.0f));
    mf_css_set_bg_color(&hero, mf_css_color_oklch(0.22f, 0.03f, 255.0f, 1.0f));
    mf_css_set_radius(&hero, mf_css_px(24.0f), mf_css_px(10.0f), mf_css_px(24.0f), mf_css_px(10.0f));
    hero.border_width[0] = 2.0f; hero.border_style[0] = MF_CSS_BORDER_SOLID;  hero.border_color[0] = mf_css_color_oklch(0.75f, 0.16f, 210.0f, 0.9f);
    hero.border_width[1] = 2.0f; hero.border_style[1] = MF_CSS_BORDER_DASHED; hero.border_color[1] = mf_css_color_oklch(0.75f, 0.16f, 145.0f, 0.9f);
    hero.border_width[2] = 4.0f; hero.border_style[2] = MF_CSS_BORDER_DOUBLE; hero.border_color[2] = mf_css_color_oklch(0.75f, 0.16f, 320.0f, 0.9f);
    hero.border_width[3] = 2.0f; hero.border_style[3] = MF_CSS_BORDER_DOTTED; hero.border_color[3] = mf_css_color_oklch(0.80f, 0.15f, 65.0f,  0.9f);
    mf_css_add_shadow(&hero, 0.0f, 14.0f, 28.0f, -4.0f, mf_css_color_rgba(0, 0, 0, 0.50f), false);
    mf_css_add_shadow(&hero, 0.0f, 4.0f,  14.0f,  0.0f, mf_css_color_rgba(0, 0, 0, 0.45f), true);
    uint32_t heroId = mf_css_tree_add_node(_tree, _rootId, &hero);

    for (int i = 0; i < 4; i++) {
        MfCssStyle tile = mf_css_style_default();
        mf_css_set_padding_all(&tile, mf_css_px(12.0f));
        mf_css_set_radius_all(&tile, mf_css_px(14.0f));
        tile.corner_squircle = 4.0f;
        mf_css_set_bg_color(&tile, mf_css_color_oklch(0.32f + i * 0.04f, 0.12f, 200.0f + i * 42.0f, 0.92f));
        tile.typo.font_size = mf_css_px(14.0f);
        tile.typo.font_weight = 600.0f;
        tile.typo.color = mf_css_color_hex(0xFFFFFF, 1.0f);
        uint32_t tid = mf_css_tree_add_node(_tree, heroId, &tile);
        static const char *labels[4] = {
            "W3C Grid Level 2\nWater-Filling Tracks",
            "OKLCH Perceptual\nGamut-Mapped Color",
            "Evan Wallace erf()\nGaussian Shadows",
            "Analytical Springs\n& @keyframes Pool"
        };
        [_css setText:labels[i] forNode:tid inTree:_tree];
    }

    /* 3. 3D Perspective-Tilted Card with outline + @keyframes pulse */
    MfCssStyle card3d = mf_css_style_default();
    mf_css_set_grid_area(&card3d, "card3d");
    mf_css_set_padding_all(&card3d, mf_css_px(20.0f));
    mf_css_set_radius_all(&card3d, mf_css_px(22.0f));
    card3d.corner_squircle = 4.5f;
    card3d.bg_gradient.type = MF_CSS_GRAD_LINEAR;
    card3d.bg_gradient.angle_deg = 135.0f;
    card3d.bg_gradient.interp_space = MF_CSS_COLOR_OKLAB;
    card3d.bg_gradient.stop_count = 2;
    card3d.bg_gradient.stops[0] = (MfCssGradientStop){ mf_css_color_oklch(0.52f, 0.18f, 185.0f, 1.0f), 0.0f };
    card3d.bg_gradient.stops[1] = (MfCssGradientStop){ mf_css_color_oklch(0.38f, 0.20f, 265.0f, 1.0f), 1.0f };
    card3d.outline = (MfCssOutline){ 2.0f, 4.0f, MF_CSS_BORDER_DASHED, mf_css_color_oklch(0.85f, 0.14f, 175.0f, 0.85f) };
    mf_css_add_shadow(&card3d, 8.0f, 16.0f, 30.0f, -2.0f, mf_css_color_rgba(0, 0, 0, 0.55f), false);
    mf_css_add_transform(&card3d, mf_css_perspective_op(700.0f));
    mf_css_add_transform(&card3d, mf_css_rotate_y(-16.0f));
    mf_css_add_transform(&card3d, mf_css_rotate_x(6.0f));
    card3d.typo.font_size = mf_css_px(16.0f);
    card3d.typo.font_weight = 700.0f;
    card3d.typo.color = mf_css_color_hex(0xFFFFFF, 1.0f);
    card3d.user_id = 1001;
    card3d.animation.keyframes_id = _kfId;
    card3d.animation.duration = 2.0f;
    card3d.animation.iteration_count = 0.0f;
    card3d.animation.direction = MF_CSS_ANIM_DIR_ALTERNATE;
    _tiltedCardId = mf_css_tree_add_node(_tree, _rootId, &card3d);
    [_css setText:"3D Projective Transform\nperspective(700px) rotateY(-16deg)\nExact Inverse Ray Hit-Test" forNode:_tiltedCardId inTree:_tree];

    /* 4. Conic Gradient Rainbow Disc with clip-path: circle() */
    MfCssStyle conic = mf_css_style_default();
    mf_css_set_grid_area(&conic, "conic");
    mf_css_set_radius_all(&conic, mf_css_px(20.0f));
    conic.bg_gradient.type = MF_CSS_GRAD_CONIC;
    conic.bg_gradient.center_x = 0.5f; conic.bg_gradient.center_y = 0.5f;
    conic.bg_gradient.interp_space = MF_CSS_COLOR_OKLAB;
    conic.bg_gradient.stop_count = 5;
    conic.bg_gradient.stops[0] = (MfCssGradientStop){ mf_css_color_oklch(0.72f, 0.22f, 20.0f,  1.0f), 0.0f };
    conic.bg_gradient.stops[1] = (MfCssGradientStop){ mf_css_color_oklch(0.76f, 0.20f, 120.0f, 1.0f), 0.25f };
    conic.bg_gradient.stops[2] = (MfCssGradientStop){ mf_css_color_oklch(0.70f, 0.20f, 220.0f, 1.0f), 0.50f };
    conic.bg_gradient.stops[3] = (MfCssGradientStop){ mf_css_color_oklch(0.68f, 0.22f, 310.0f, 1.0f), 0.75f };
    conic.bg_gradient.stops[4] = (MfCssGradientStop){ mf_css_color_oklch(0.72f, 0.22f, 20.0f,  1.0f), 1.0f };
    conic.clip_path = (MfCssClipPath){ MF_CSS_CLIP_CIRCLE, { 0.5f, 0.5f, 82.0f, 0.0f }, 0.0f };
    mf_css_tree_add_node(_tree, _rootId, &conic);

    /* 5. Replaced <img> with object-fit: cover + CSS filter: hue-rotate(45deg) saturate(1.3) */
    MfCssStyle photo = mf_css_style_default();
    mf_css_set_grid_area(&photo, "photo");
    mf_css_set_radius_all(&photo, mf_css_px(20.0f));
    photo.corner_squircle = 4.0f;
    mf_css_set_border_all(&photo, 2.0f, MF_CSS_BORDER_SOLID, mf_css_color_rgba(1, 1, 1, 0.28f));
    photo.object_fit = MF_CSS_OBJ_FIT_COVER;
    photo.filter.hue_rotate_deg = 45.0f;
    photo.filter.saturate = 1.3f;
    uint32_t photoId = mf_css_tree_add_node(_tree, _rootId, &photo);
    [_css setImage:_imageId forNode:photoId inTree:_tree];

    /* 6. Knuth-Plass Typography Showcase Card (italic, wavy underline, justify, line-clamp) */
    MfCssStyle typo = mf_css_style_default();
    mf_css_set_grid_area(&typo, "typo");
    mf_css_set_padding_all(&typo, mf_css_px(16.0f));
    mf_css_set_radius_all(&typo, mf_css_px(18.0f));
    mf_css_set_bg_color(&typo, mf_css_color_oklch(0.21f, 0.02f, 260.0f, 0.95f));
    mf_css_set_border_all(&typo, 1.0f, MF_CSS_BORDER_SOLID, mf_css_color_rgba(1, 1, 1, 0.14f));
    typo.typo.font_size = mf_css_px(13.5f);
    typo.typo.font_style = MF_CSS_FONT_STYLE_ITALIC;
    typo.typo.color = mf_css_color_hex(0xE2E8F0, 1.0f);
    typo.typo.text_align = MF_CSS_TEXT_ALIGN_JUSTIFY;
    typo.typo.text_decoration_line = MF_CSS_TEXT_DEC_UNDERLINE;
    typo.typo.text_decoration_style = MF_CSS_TEXT_DEC_WAVY;
    typo.typo.text_decoration_color = mf_css_color_oklch(0.75f, 0.20f, 35.0f, 1.0f);
    typo.typo.line_clamp = 6;
    typo.typo.text_overflow = MF_CSS_TEXT_OVERFLOW_ELLIPSIS;
    uint32_t typoId = mf_css_tree_add_node(_tree, _rootId, &typo);
    [_css setText:"Knuth-Plass optimal dynamic programming balances every paragraph line cleanly on Apple Silicon with CoreText shaping, wavy decorations, shadows, and crisp ellipsis truncation." forNode:typoId inTree:_tree];

    /* 7. Absolute Frosted-Glass Floating Pill Overlay overlapping vibrant photo + conic area */
    MfCssStyle glass = mf_css_style_default();
    mf_css_set_position(&glass, MF_CSS_POS_ABSOLUTE);
    mf_css_set_inset(&glass, mf_css_auto(), mf_css_auto(), mf_css_px(38.0f), mf_css_px(380.0f));
    mf_css_set_size(&glass, mf_css_px(340.0f), mf_css_px(56.0f));
    mf_css_set_padding_all(&glass, mf_css_px(14.0f));
    mf_css_set_radius_all(&glass, mf_css_px(28.0f));
    mf_css_set_bg_color(&glass, mf_css_color_rgba(0.10f, 0.14f, 0.24f, 0.28f));
    mf_css_set_border_all(&glass, 1.25f, MF_CSS_BORDER_SOLID, mf_css_color_rgba(1.0f, 1.0f, 1.0f, 0.42f));
    glass.backdrop_filter = (MfCssBackdropFilter){ 14.0f, 1.4f, 1.08f };
    glass.z_index = 50; glass.has_z_index = true;
    glass.typo.font_size = mf_css_px(14.0f);
    glass.typo.font_weight = 600.0f;
    glass.typo.color = mf_css_color_hex(0xFFFFFF, 1.0f);
    glass.typo.text_align = MF_CSS_TEXT_ALIGN_CENTER;
    glass.typo.vertical_align = MF_CSS_VALIGN_MIDDLE;
    glass.typo.text_shadow = (MfCssTextShadow){ 0.0f, 1.0f, 4.0f, mf_css_color_rgba(0, 0, 0, 0.6f) };
    uint32_t glassId = mf_css_tree_add_node(_tree, _rootId, &glass);
    [_css setText:"Dual-Kawase backdrop-filter: blur(14px)" forNode:glassId inTree:_tree];
}

- (BOOL)metalContext:(MFMetalContext *)ctx updateAndDrawWithDt:(float)dt time:(double)nowSec {
    (void)nowSec;
    _lastAnimating = [_css renderTree:_tree
                                 root:_rootId
                               origin:simd_make_float2(0.0f, 0.0f)
                                 size:simd_make_float2(ctx.viewportWidth, ctx.viewportHeight)
                             animator:_animator
                                   dt:dt];
    return _lastAnimating;
}

@end

int main(void) {
    @autoreleasepool {
        printf("[test_css_render] Running headless Metal GPU General CSS Renderer verification...\n");
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        CHECK(dev != nil);
        if (!dev) return 1;

        MFMetalView *view = [[MFMetalView alloc] initWithFrame:NSMakeRect(0, 0, 1100, 720) device:dev];
        MFMetalContext *gfx = [[MFMetalContext alloc] initWithView:view];
        CHECK(gfx != nil);

        MFCssRenderer *css = [[MFCssRenderer alloc] initWithMetalContext:gfx];
        MfCssTree *tree = mf_css_tree_create();
        MfCssAnimator *anim = mf_css_animator_create();

        MFCssTestScene *scene = [[MFCssTestScene alloc] init];
        scene.css = css;
        scene.tree = tree;
        scene.animator = anim;
        [scene buildSceneWithGfx:gfx];
        CHECK(scene.imageId != 0);
        gfx.delegate = scene;

        [[NSFileManager defaultManager] createDirectoryAtPath:@"zig-out/verify_shots"
                                  withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *outPng = @"zig-out/verify_shots/css_engine_showcase.png";
        BOOL ok = [gfx renderSnapshotToPng:outPng width:1100 height:720 dt:(1.0f / 60.0f) time:0.5];
        CHECK(ok);
        CHECK(scene.lastAnimating); /* @keyframes pulse active */

        /* Verify PNG exists, is non-trivial, and has rich non-flat rendered pixels */
        NSData *pngData = [NSData dataWithContentsOfFile:outPng];
        CHECK(pngData != nil && pngData.length > 20000);

        /* Verify GPU draw calls were issued cleanly */
        MFMetalStats st = mf_metal_get_stats(gfx);
        CHECK(st.drawCalls >= 15);
        CHECK(st.unbalancedClipPops == 0);
        printf("  [gpu] Rendered %s (%lu bytes, %u draw calls, %.2f ms CPU encode)\n",
               outPng.UTF8String, (unsigned long)pngData.length, st.drawCalls, st.lastCpuEncodeMs);

        /* Verify projective 3D hit-testing on the rendered tilted card */
        MfCssLayoutResult l3d = mf_css_tree_get_layout(tree, scene.tiltedCardId);
        float px = 0.0f, py = 0.0f;
        float cx = l3d.border_box.x + l3d.border_box.w * 0.5f;
        float cy = l3d.border_box.y + l3d.border_box.h * 0.5f;
        CHECK(mf_css_mat4_project_point(l3d.world_matrix, cx, cy, &px, &py));
        uint32_t hit = [css hitTestTree:tree at:NSMakePoint(px, py)];
        CHECK(hit == scene.tiltedCardId);

        /* Release GPU image and Zig resources; verify zero leaks */
        [gfx releaseImage:scene.imageId];
        CHECK([gfx textureForImageId:scene.imageId] == nil);

        mf_css_animator_destroy(anim);
        mf_css_tree_destroy(tree);
        MfMemBudgetStats ms = mf_mem_budget_stats(NULL);
        CHECK(ms.live_objects == 0);
        CHECK(ms.current_bytes == 0);

        printf("[test_css_render] Passed %d checks, %d failed.\n", g_pass, g_fail);
        return (g_fail == 0) ? 0 : 1;
    }
}
