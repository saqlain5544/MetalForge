#ifndef MF_METAL_H
#define MF_METAL_H

#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import <MetalKit/MetalKit.h>
#import <simd/simd.h>
#include "mf_anim.h"
#include "mf_a11y.h"

/* =========================================================================
 * MetalForge GPU Material Modes for SDF Rectangles
 * ========================================================================= */
typedef enum {
    MF_MAT_FLAT = 0,          /* Crisp flat rounded rect with optional border */
    MF_MAT_GRADIENT_V = 1,    /* Vertical top-to-bottom linear gradient (fill -> secondary) */
    MF_MAT_GRADIENT_H = 2,    /* Horizontal left-to-right linear gradient */
    MF_MAT_BEVEL_KEY = 3,     /* Sculpted concave bevel + top specular rim */
    MF_MAT_ALUMINUM = 4,      /* Anodized unibody aluminum sheen */
    MF_MAT_GLASS = 5,         /* Frosted glass highlight + inner luminous rim */
    MF_MAT_HALO_PULSE = 6,    /* Breathing exponential spotlight halo */
    MF_MAT_SHADOW = 7,        /* Smooth analytic Gaussian-like elevation drop shadow */
    MF_MAT_RADIAL_RING = 8,   /* GPU SDF Circular Progress Arc (extra.x = progress 0..1, extra.y = ring_width) */
    MF_MAT_SHIMMER = 9        /* Animated specular diagonal shimmer bar (loading / progress highlight) */
} MfMaterialMode;

typedef enum {
    MF_FONT_SANS = 0,
    MF_FONT_MONO = 1,
    MF_FONT_ROUNDED = 2,
    MF_FONT_ARABIC = 3
} MfFontKind;

typedef enum {
    MF_ALIGN_LEFT = 0,
    MF_ALIGN_CENTER = 1,
    MF_ALIGN_RIGHT = 2
} MfTextAlign;

typedef struct {
    simd_float4 fill;
    simd_float4 secondary; /* Gradient end color OR accent color */
    simd_float4 border;
    float radius;
    float border_width;
    float softness;
    MfMaterialMode mode;
    simd_float4 extra;     /* Mode-specific params (e.g. ring progress/thickness, shadow spread) */
} MfRectStyle;

static inline simd_float4 mf_rgba(uint32_t hex, float a) {
    return simd_make_float4(((hex >> 16) & 0xFF) / 255.0f,
                            ((hex >> 8) & 0xFF) / 255.0f,
                            (hex & 0xFF) / 255.0f, a);
}

static inline simd_float4 mf_no_clip(void) {
    return simd_make_float4(0, 0, 0, 0);
}

@class MFMetalContext;

@protocol MFMetalSceneDelegate <NSObject>
/* Called at up to 120Hz. Return YES to keep rendering next frame; return NO to sleep at 0% GPU. */
- (BOOL)metalContext:(MFMetalContext *)ctx updateAndDrawWithDt:(float)dt time:(double)nowSec;
@optional
- (void)metalContext:(MFMetalContext *)ctx mouseDownAt:(NSPoint)pt;
- (void)metalContext:(MFMetalContext *)ctx mouseDraggedAt:(NSPoint)pt;
- (void)metalContext:(MFMetalContext *)ctx mouseUpAt:(NSPoint)pt;
- (void)metalContext:(MFMetalContext *)ctx mouseMovedAt:(NSPoint)pt;
- (void)metalContext:(MFMetalContext *)ctx scrollDeltaY:(CGFloat)deltaY at:(NSPoint)pt;
- (void)metalContext:(MFMetalContext *)ctx keyDownWithEvent:(NSEvent *)event;
@end

/* Interactive MTKView subclass forwarding pointer, scroll, keyboard & VoiceOver accessibility */
@interface MFMetalView : MTKView
@property (nonatomic, weak) MFMetalContext *metalContext;
@property (nonatomic, assign) MfA11yTree *a11yTree;
@end

@interface MFMetalContext : NSObject <MTKViewDelegate>

@property (nonatomic, weak) id<MFMetalSceneDelegate> delegate;
@property (nonatomic, weak) MFMetalView *view;
@property (nonatomic, readonly) id<MTLDevice> device;
@property (nonatomic, readonly) float viewportWidth;
@property (nonatomic, readonly) float viewportHeight;
@property (nonatomic, readonly) float backingScale;
@property (nonatomic, readonly) float lastFrameMs;
@property (nonatomic, readonly) float smoothedFps;
@property (nonatomic, assign) simd_float4 clearColor;
@property (nonatomic, readonly) NSPoint mousePos; /* Top-left origin logical points */
@property (nonatomic, readonly) BOOL mouseDown;

- (instancetype)initWithView:(MFMetalView *)view;
- (void)wake;

/* GPU Primitive Drawing (Overlay=YES renders on top of base layer for Drawers, Modals & Tooltips) */
- (void)drawRect:(simd_float4)rect style:(MfRectStyle)style clip:(simd_float4)clip overlay:(BOOL)overlay;
- (void)drawRoundedRect:(simd_float4)rect fill:(simd_float4)fill border:(simd_float4)border
                 radius:(float)rad borderWidth:(float)bw clip:(simd_float4)clip overlay:(BOOL)overlay;
- (void)drawElevatedCard:(simd_float4)rect fill:(simd_float4)fill border:(simd_float4)border
                  radius:(float)rad elevation:(float)elev dark:(BOOL)dark clip:(simd_float4)clip overlay:(BOOL)overlay;
- (void)drawRadialRing:(simd_float4)rect progress:(float)progress01 ringWidth:(float)rw
            trackColor:(simd_float4)track fillColor:(simd_float4)fill clip:(simd_float4)clip overlay:(BOOL)overlay;

/* Antialiased Lines, Bezier Curves & GPU Particles */
- (void)drawLineFrom:(simd_float2)p0 to:(simd_float2)p1 color:(simd_float4)color
           thickness:(float)thick dashed:(float)dashPeriod flowSpeed:(float)flowSpeed overlay:(BOOL)overlay;
- (void)drawQuadBezierP0:(simd_float2)p0 p1:(simd_float2)p1 p2:(simd_float2)p2
                   color:(simd_float4)color thickness:(float)thick segments:(int)segs
                  dashed:(float)dashPeriod flowSpeed:(float)flowSpeed overlay:(BOOL)overlay;
- (void)drawRipplePool:(const MfRipplePool *)pool overlay:(BOOL)overlay;
- (void)drawParticlePool:(const MfParticlePool *)pool overlay:(BOOL)overlay;

/* Retina CoreText LRU Text Engine */
- (float)measureTextWidth:(const char *)utf8 font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold;
- (void)drawText:(const char *)utf8 x:(float)x y:(float)y align:(MfTextAlign)align
            font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold color:(simd_float4)color
           alpha:(float)alpha clip:(simd_float4)clip overlay:(BOOL)overlay;
- (void)drawTextClipped:(const char *)utf8 x:(float)x y:(float)y maxWidth:(float)maxW
                   font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold color:(simd_float4)color
                  alpha:(float)alpha overlay:(BOOL)overlay;

/* Headless Offscreen GPU Snapshot to Retina PNG (for visual regression tests) */
- (BOOL)renderSnapshotToPng:(NSString *)pngPath width:(int)ptW height:(int)ptH dt:(float)dt time:(double)nowSec;

@end

#endif /* MF_METAL_H */
