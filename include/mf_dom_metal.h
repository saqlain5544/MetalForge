#ifndef MF_DOM_METAL_H
#define MF_DOM_METAL_H

#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import "mf_metal.h"
#import "mf_ui.h"
#import "mf_css_metal.h"
#include "mf_dom.h"
#include "mf_dom_tools.h"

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
 *   - Full native GPU rendering & interaction for all 18 `<mf-*>` elements:
 *     `<mf-svg>`, `<mf-canvas>`, `<mf-chart>`, `<mf-spectrum>`,
 *     `<mf-oscilloscope>`, `<mf-node-graph>`, `<mf-code-editor>`,
 *     `<mf-color-wheel>`, `<mf-xpbd>`, `<mf-particles>`, `<mf-split-pane>`,
 *     `<mf-virtual-list>`, `<mf-perf-hud>`, `<mf-safety-badge>`,
 *     `<mf-modal>`, `<mf-drawer>`, `<mf-toast>`, `<mf-palette>`
 *   - Direct W3C pointer, scroll & keyboard event dispatch into pure Zig/C!
 * ========================================================================= */

typedef struct {
    const char  *name;
    const float *values;
    uint32_t     count;
    simd_float4  color;
    bool         fill_area;
} MfDomChartSeries;

typedef struct {
    const char *label;
    float       value;
    simd_float4 color;
} MfDomDonutItem;

typedef void (^MFDomVirtualListRowBlock)(MFMetalContext *ctx,
                                         uint32_t rowIndex,
                                         simd_float4 rowRect,
                                         BOOL hovered,
                                         BOOL selected);

@interface MFDomHost : NSObject <MFMetalSceneDelegate>

@property (nonatomic, readonly, weak) MFMetalContext *metalContext;
@property (nonatomic, readonly, strong) MFCssRenderer *cssRenderer;
@property (nonatomic, readonly) MfDom *dom;
@property (nonatomic, assign) BOOL darkMode;
@property (nonatomic, readonly) simd_float4 lastRenderRect;
@property (nonatomic, readonly) float lastLayoutUs;
@property (nonatomic, readonly) MfCssCursor activeCursor;

- (instancetype)initWithMetalContext:(MFMetalContext *)ctx;

/* Register / unregister a GPU imageId under a logical name so HTML `<img src="name" />` resolves cleanly. */
- (void)registerImageId:(uint32_t)imageId forName:(NSString *)name;
- (void)unregisterImageForName:(NSString *)name;

/* Reset the DOM tree, stylesheet, listeners, tool attachments, and cached text textures cleanly. */
- (void)resetDocument;

/* Purge cached CSS text textures without clearing the DOM. */
- (void)purgeCaches;

/* Convenience wrappers to load CSS and mount declarative HTML directly. */
- (uint32_t)loadCSS:(NSString *)css;
- (uint32_t)mountHTML:(NSString *)html;

/* Unified Theme, Reactive Signal & VoiceOver Accessibility Bridges */
- (BOOL)applyThemePreset:(MfStylePresetId)preset;
- (BOOL)applyOklchSeedHue:(float)hueDeg
                   chroma:(float)chroma
                     dark:(BOOL)dark
               basePreset:(MfStylePresetId)basePreset;
- (uint32_t)syncSignals;
- (uint32_t)syncAccessibilityToTree:(MfA11yTree *)tree;

/* Transient GPU Toast Overlay Stack (renders inside <mf-toast> or bottom-right overlay). */
- (void)pushToast:(NSString *)message accentHex:(uint32_t)accentHex duration:(float)durationSec;

/* Native `<mf-*>` Tool Attachments (non-owning borrows; pass NULL to detach & revert to lazy auto-creation).
 * Lazily auto-created tools are DOM-owned via `mf_dom_set_node_data` + `mf_dom_*_dtor` with zero leaks. */
- (BOOL)attachCanvas:(MfCanvas *)canvas forNodeId:(uint32_t)nodeId;
- (BOOL)attachCodeEditor:(MfTextBuffer *)buffer lang:(MfSyntaxLang)lang forNodeId:(uint32_t)nodeId;
- (BOOL)attachNodeGraph:(MfNodeGraph *)graph forNodeId:(uint32_t)nodeId;
- (BOOL)attachXpbd:(MfXpbdWorld *)world forNodeId:(uint32_t)nodeId;
- (BOOL)attachParticles:(MfParticlePool *)particles
                ripples:(MfRipplePool *)ripples
              forNodeId:(uint32_t)nodeId;

/* Declarative `<mf-chart>` Data Attachments (deep-copied into DOM-owned node data; freed automatically). */
- (BOOL)setChartLineSeries:(const MfDomChartSeries *)series
                     count:(uint32_t)count
                 forNodeId:(uint32_t)nodeId;
- (BOOL)setChartDonut:(const MfDomDonutItem *)items
                count:(uint32_t)count
           innerRatio:(float)innerRatio
            forNodeId:(uint32_t)nodeId;
- (BOOL)setChartSparkline:(const float *)values
                    count:(uint32_t)count
                    color:(simd_float4)color
                 fillArea:(BOOL)fillArea
                forNodeId:(uint32_t)nodeId;
- (BOOL)setChartCandles:(const MfOhlcBar *)candles
                  count:(uint32_t)count
              forNodeId:(uint32_t)nodeId;
- (BOOL)setChartBars:(const float *)values
              labels:(const char *const *)labels
               count:(uint32_t)count
               color:(simd_float4)color
           forNodeId:(uint32_t)nodeId;

/* Custom Row Renderer Block for `<mf-virtual-list>` (retained on DOM node; released automatically). */
- (BOOL)setVirtualListRenderer:(MFDomVirtualListRowBlock)renderer forNodeId:(uint32_t)nodeId;

/* Spotlight Fuzzy-Search Command Palette Attachment for `<mf-palette>` (ARC-safe; freed automatically). */
- (BOOL)setPaletteItems:(const MfCommandItem *)items
                  count:(uint32_t)count
              onExecute:(void (^)(int index))block
              forNodeId:(uint32_t)nodeId;

/* Programmatic Particle Burst / Confetti & Ripple Ring Spawners for `<mf-particles>`. */
- (BOOL)spawnParticlesAt:(simd_float2)pos forNodeId:(uint32_t)nodeId confetti:(BOOL)confetti;
- (BOOL)spawnRippleAt:(simd_float2)pos forNodeId:(uint32_t)nodeId;

/* Standalone full-viewport update & render (called by MFMetalSceneDelegate). */
- (BOOL)updateAndRenderWithDt:(float)dt time:(double)nowSec;

/* Embedded sub-rect update & render (with automatic hardware scissor clipping & Dark/Light sync). */
- (BOOL)updateAndRenderInRect:(simd_float4)rect dark:(BOOL)dark dt:(float)dt time:(double)nowSec;

/* Embedded-mode input forwarders (automatically bounded to `lastRenderRect`). */
- (BOOL)handleMouseMovedAt:(NSPoint)pt;
- (BOOL)handleMouseDownAt:(NSPoint)pt;
- (BOOL)handleMouseDownAt:(NSPoint)pt pressure:(float)pressure;
- (BOOL)handleMouseDraggedAt:(NSPoint)pt;
- (BOOL)handleMouseDraggedAt:(NSPoint)pt pressure:(float)pressure;
- (BOOL)handleMouseUpAt:(NSPoint)pt;
- (BOOL)handleScrollEvent:(NSEvent *)event at:(NSPoint)pt;
- (BOOL)handleScrollDeltaX:(CGFloat)deltaX
                    deltaY:(CGFloat)deltaY
                   precise:(BOOL)precise
                     phase:(NSEventPhase)phase
             momentumPhase:(NSEventPhase)momentumPhase
                        at:(NSPoint)pt;
- (BOOL)handleMagnify:(CGFloat)magnification at:(NSPoint)pt;
- (BOOL)handleKeyDownEvent:(NSEvent *)event;
- (BOOL)hasFocusedTextInput;

@end

#endif /* MF_DOM_METAL_H */
