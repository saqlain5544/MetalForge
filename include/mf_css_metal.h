#ifndef MF_CSS_METAL_H
#define MF_CSS_METAL_H

#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import <simd/simd.h>
#import "mf_metal.h"
#include "mf_css.h"

/* =========================================================================
 * MetalForge General CSS GPU Renderer (Objective-C / Metal / CoreText)
 *
 * Bridges the zero-allocation Zig CSS Grid + Positioning + 3D Transform +
 * Knuth-Plass Typography + Spring/Keyframe Animation engine (`mf_css.h`)
 * directly to Apple Silicon Metal GPU pipelines (`MFMetalContext`):
 *   - Independent 4-corner SDF + Apple G2 Superellipse Squircles
 *   - Evan Wallace analytical Gaussian erf() Outer & Inset Box Shadows
 *   - Multi-stop (<=8) Linear / Radial / Conic Oklab & sRGB Gradients + IGN
 *   - Per-side Borders (solid / dashed / dotted / double) & Outlines
 *   - Full 4x4 perspective-correct 2D/3D GPU Transforms & Projective Hit-Test
 *   - Replaced <img> (object-fit, object-position, pixelated) & background-image
 *   - Composed 4x4 GPU CSS Filter color matrix & Dual-Kawase Backdrop Filter
 *   - CoreText + Knuth-Plass DP wrapped Typography (weights 100..900, italic,
 *     tabular-nums, text-transform, text-shadow, wavy/dashed/double decorations,
 *     line-clamp + ellipsis, Arabic RTL + CJK + Color Emoji) with O(1) LRU cache
 * ========================================================================= */
@interface MFCssRenderer : NSObject

@property (nonatomic, readonly, weak) MFMetalContext *metalContext;
@property (nonatomic, readonly) size_t textCacheBytes;
@property (nonatomic, readonly) uint32_t textCacheCount;
@property (nonatomic, assign)   size_t textCacheMaxBytes;

- (instancetype)initWithMetalContext:(MFMetalContext *)ctx;

/* Attach UTF-8 text AND automatic CoreText/Knuth-Plass measure_fn to a node
 * so CSS Grid auto/min-content/max-content tracks size to exact text metrics. */
- (void)setText:(const char *)utf8 forNode:(uint32_t)nodeId inTree:(MfCssTree *)tree;

/* Attach CoreText/Knuth-Plass measure_fn to a node whose text is already set on `tree`. */
- (void)attachMeasureFnToNode:(uint32_t)nodeId inTree:(MfCssTree *)tree;

/* Draw an already-solved MfCssTree without re-running layout or animation. */
- (void)drawSolvedTree:(const MfCssTree *)tree;

/* Attach a loaded GPU image (from MFMetalContext createImage* / loadImageFromFile:)
 * as a replaced <img> node, populating its natural intrinsic dimensions automatically. */
- (void)setImage:(uint32_t)imageId forNode:(uint32_t)nodeId inTree:(MfCssTree *)tree;

/* Measure text run advance using CoreText matching exact MfCssTypography styling. */
- (float)measureText:(const char *)utf8 length:(size_t)len typography:(const MfCssTypography *)typo;

/* Step optional MfCssAnimator, solve CSS Grid + Positioning + 3D Transforms +
 * Stacking Contexts, and submit every visual layer in exact W3C CSS paint order.
 * Returns YES if any transition/@keyframes animation is still active (0% idle sleep when NO). */
- (BOOL)renderTree:(MfCssTree *)tree
              root:(uint32_t)rootId
            origin:(simd_float2)origin
              size:(simd_float2)size
          animator:(MfCssAnimator *)animator
                dt:(float)dt;

/* Projective inverse-transformed hit-test (respects 3D perspective, overflow clip,
 * rounded corners, visibility:hidden, and pointer-events:none). */
- (uint32_t)hitTestTree:(const MfCssTree *)tree at:(NSPoint)pt;

/* Clear cached rendered CSS text textures (e.g. on theme/scale change or memory pressure). */
- (void)purgeTextCache;

@end

#endif /* MF_CSS_METAL_H */
