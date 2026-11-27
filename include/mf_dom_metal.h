#ifndef MF_DOM_METAL_H
#define MF_DOM_METAL_H

#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import "mf_metal.h"
#import "mf_css_metal.h"
#include "mf_dom.h"

/* =========================================================================
 * MetalForge Zero-GC HTML/CSS DOM Metal GPU Host (`MFDomHost`)
 *
 * Works BOTH as a standalone top-level `MFMetalSceneDelegate` AND embedded
 * cleanly inside any sub-rectangle of a larger MetalForge application!
 *   - Automatic CoreText + Knuth-Plass text wrapping & container reflow
 *   - Automatic <img src="..."> GPU texture resolution
 *   - Full CSS Grid, Positioning, 3D Transforms, OKLCH Gradients, Gaussian
 *     Shadows, Squircles & Dual-Kawase Backdrop Blur via MFCssRenderer
 *   - Native GPU chrome for interactive HTML elements (<checkbox>, <switch>,
 *     <slider>, <progress>, focused <input>/<textarea> caret, <scroll> thumb)
 *   - Direct W3C pointer, scroll & keyboard event dispatch into pure Zig/C!
 * ========================================================================= */
@interface MFDomHost : NSObject <MFMetalSceneDelegate>

@property (nonatomic, readonly, weak) MFMetalContext *metalContext;
@property (nonatomic, readonly, strong) MFCssRenderer *cssRenderer;
@property (nonatomic, readonly) MfDom *dom;
@property (nonatomic, assign) BOOL darkMode;
@property (nonatomic, readonly) simd_float4 lastRenderRect;
@property (nonatomic, readonly) float lastLayoutUs;

- (instancetype)initWithMetalContext:(MFMetalContext *)ctx;

/* Register a GPU imageId (from MFMetalContext) under a logical name so HTML
 * `<img src="name" />` resolves directly with zero extra copies. */
- (void)registerImageId:(uint32_t)imageId forName:(NSString *)name;

/* Reset the DOM tree, stylesheet, and listeners cleanly before mounting a new view. */
- (void)resetDocument;

/* Convenience wrappers to load CSS and mount declarative HTML directly. */
- (uint32_t)loadCSS:(NSString *)css;
- (uint32_t)mountHTML:(NSString *)html;

/* Standalone full-viewport update & render (called by MFMetalSceneDelegate). */
- (BOOL)updateAndRenderWithDt:(float)dt time:(double)nowSec;

/* Embedded sub-rect update & render (with automatic hardware scissor clipping & Dark/Light sync). */
- (BOOL)updateAndRenderInRect:(simd_float4)rect dark:(BOOL)dark dt:(float)dt time:(double)nowSec;

/* Embedded-mode input forwarders (automatically bounded to `lastRenderRect`). */
- (BOOL)handleMouseMovedAt:(NSPoint)pt;
- (BOOL)handleMouseDownAt:(NSPoint)pt;
- (BOOL)handleMouseDraggedAt:(NSPoint)pt;
- (BOOL)handleMouseUpAt:(NSPoint)pt;
- (BOOL)handleScrollEvent:(NSEvent *)event at:(NSPoint)pt;
- (BOOL)handleKeyDownEvent:(NSEvent *)event;
- (BOOL)hasFocusedTextInput;

@end

#endif /* MF_DOM_METAL_H */
