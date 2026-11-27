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
    MF_MAT_GRADIENT_V = 1,    /* Vertical top-to-bottom perceptual Oklab gradient (fill -> secondary) + IGN dither */
    MF_MAT_GRAD_V = 1,
    MF_MAT_GRADIENT_H = 2,    /* Horizontal left-to-right perceptual Oklab gradient + IGN dither */
    MF_MAT_GRAD_H = 2,
    MF_MAT_BEVEL_KEY = 3,     /* Sculpted concave bevel + top specular rim */
    MF_MAT_ALUMINUM = 4,      /* Anodized unibody aluminum sheen */
    MF_MAT_GLASS = 5,         /* Frosted glass highlight + inner luminous rim */
    MF_MAT_HALO_PULSE = 6,    /* Breathing exponential spotlight halo */
    MF_MAT_SHADOW = 7,        /* Smooth analytic Gaussian-like elevation drop shadow */
    MF_MAT_RADIAL_RING = 8,   /* GPU SDF Circular Progress Arc (extra.x = progress 0..1, extra.y = ring_width) */
    MF_MAT_SHIMMER = 9,       /* Animated specular diagonal shimmer bar (loading / progress highlight) */
    MF_MAT_AURORA = 10,       /* Smooth 4-corner iridescent aurora gradient + IGN micro-dither (extra.x = phase) */
    MF_SDF_AURORA = 10,
    MF_MAT_SPECTRUM_RING = 11,/* Concentric radial visualizer / sonar ring (extra: energy, phase, thickness, harmonics) */
    MF_SDF_SPECTRUM_RING = 11,
    MF_MAT_BLUEPRINT_GRID = 12,/* Analytic pixel-crisp CAD blueprint dot/crosshair/grid (extra: spacing, scrollX, scrollY, style) */
    MF_SDF_BLUEPRINT_GRID = 12,
    MF_MAT_BACKDROP_BLUR = 13, /* Real-time half-res Dual-Kawase GPU backdrop blur (extra.x = blurStrength, extra.y = satBoost) */
    MF_SDF_BACKDROP_BLUR = 13,
    MF_MAT_SQUIGGLE = 14,      /* Analytical sine-wave diagnostic underline (extra: wavelength, amplitude, thickness, phase) */
    MF_SDF_SQUIGGLE = 14,
    MF_MAT_OKLCH_WHEEL = 15,   /* Analytical GPU OKLCH Perceptual Color Wheel / Hue-Chroma Disc (extra: L, maxC, hueDeg, style) */
    MF_SDF_OKLCH_WHEEL = 15
} MfMaterialMode;

#define MF_MAX_CLIP_STACK 16
#define MF_MAX_POINTER_SAMPLES 64

typedef struct {
    float x, y, pressure;
    uint8_t kind; /* 0=move, 1=down, 2=drag, 3=up */
    uint8_t _pad[3];
} MfPointerSample;

typedef struct {
    float    lastGpuMs;          /* Measured GPU execution time from MTLCommandBuffer GPUEndTime - GPUStartTime */
    float    lastCpuEncodeMs;    /* CPU render-pass command encoding duration in ms */
    uint32_t sdfCount;           /* Base-layer SDF instances submitted */
    uint32_t overlaySdfCount;    /* Overlay-layer SDF instances submitted */
    uint32_t lineCount;          /* Total line instances (base + overlay) */
    uint32_t particleCount;      /* Total particle/ripple instances (base + overlay) */
    uint32_t textQuadCount;      /* Total text quads (base + overlay) */
    uint32_t drawCalls;          /* Metal drawPrimitives calls issued in last render pass */
    uint32_t culledCount;        /* Primitives discarded by CPU frustum/clip-rect culling */
    uint64_t textCacheHits;      /* CoreText O(1) hash cache hits */
    uint64_t textCacheMisses;    /* CoreText O(1) hash cache misses */
    uint64_t textCacheEvictions; /* CoreText O(1) LRU evictions */
    uint32_t textCacheUsed;      /* Occupied slots in CoreText cache */
    uint32_t textCacheCap;       /* Maximum CoreText cache capacity */
    size_t   frameArenaUsed;     /* Current frame arena bytes used */
    size_t   frameArenaPeak;     /* Peak frame arena bytes observed */
    uint32_t atlasGlyphCount;    /* Unique rasterized glyphs currently packed in 2048x2048 R8 atlas */
    float    atlasOccupancy;     /* Glyph atlas area occupancy ratio (0.0 .. 1.0) */
    uint64_t atlasHits;          /* O(1) Glyph Atlas cache hits */
    uint64_t atlasMisses;        /* O(1) Glyph Atlas cache misses (lazy rasterizations) */
    uint32_t atlasGlyphInstances;/* Instanced glyphs submitted in last render pass (base + overlay) */
    uint32_t atlasDrawCalls;     /* Instanced Glyph Atlas drawPrimitives calls in last render pass */
    uint32_t vecVertices;        /* 2D vector mesh vertices submitted in last render pass (base + overlay) */
    uint32_t vecTriangles;       /* 2D vector mesh triangles rendered in last render pass (base + overlay) */
    uint32_t vecDrawCalls;       /* 2D vector mesh drawIndexedPrimitives calls in last render pass */
    uint64_t unbalancedClipPops; /* Cumulative end-of-frame clip stack auto-unwinds / unbalanced pops */
} MFMetalStats;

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

/* 32-byte aligned 2D vector triangle mesh vertex (logical pts, straight RGBA, analytical edgeAA in [0,1]) */
typedef struct {
    simd_float2 pos;       /* Position in logical points (top-left origin) */
    float       edgeAA;    /* Analytical edge coverage in [0, 1] (0 = outer feather edge, 1 = solid interior) */
    float       _pad;      /* Explicit padding for 32-byte C/MSL stride */
    simd_float4 color;     /* Straight RGBA color in [0, 1] */
} MfVecVertex;

/* 576-byte 16-byte-aligned CSS Box/Shadow/Gradient/Border/Backdrop uniform block (matches mf_shaders.metal 1:1) */
typedef struct {
    simd_float4x4 world_matrix;
    simd_float4   rect;
    simd_float4   radii;
    simd_float4   border_widths;
    simd_float4   border_styles;
    simd_float4   border_colors[4];
    simd_float4   bg_color;
    simd_float4   grad_params;
    simd_float4   grad_extra;
    simd_float4   grad_colors[8];
    simd_float4   grad_pos_03;
    simd_float4   grad_pos_47;
    simd_float4   shadow_params;
    simd_float4   shadow_offset;
    simd_float4   clip_params;
    simd_float4   clip_meta;
    simd_float4   rclip_rect;
    simd_float4   rclip_params;
    simd_float4x4 filter_matrix;
    simd_float4   filter_bias;
} MfCssBoxUniforms;

/* 288-byte 16-byte-aligned CSS Image/Text quad uniform block (matches mf_shaders.metal 1:1) */
typedef struct {
    simd_float4x4 world_matrix;
    simd_float4   dest_rect;
    simd_float4   box_rect;
    simd_float4   radii;
    simd_float4   uv_rect;
    simd_float4   params;
    simd_float4   clip_params;
    simd_float4   clip_meta;
    simd_float4   rclip_rect;
    simd_float4   rclip_params;
    simd_float4x4 filter_matrix;
    simd_float4   filter_bias;
} MfCssImageUniforms;

static inline MfVecVertex mf_vec_vertex(simd_float2 pos, simd_float4 color, float edgeAA) {
    MfVecVertex v;
    v.pos = pos;
    v.edgeAA = edgeAA;
    v._pad = 0.0f;
    v.color = color;
    return v;
}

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
- (void)metalContext:(MFMetalContext *)ctx mouseDownAt:(NSPoint)pt pressure:(float)pressure;
- (void)metalContext:(MFMetalContext *)ctx mouseDraggedAt:(NSPoint)pt;
- (void)metalContext:(MFMetalContext *)ctx mouseDraggedAt:(NSPoint)pt pressure:(float)pressure;
- (void)metalContext:(MFMetalContext *)ctx mouseUpAt:(NSPoint)pt;
- (void)metalContext:(MFMetalContext *)ctx mouseMovedAt:(NSPoint)pt;
- (void)metalContext:(MFMetalContext *)ctx scrollDeltaY:(CGFloat)deltaY at:(NSPoint)pt;
- (void)metalContext:(MFMetalContext *)ctx scrollWithEvent:(NSEvent *)event at:(NSPoint)pt;
- (void)metalContext:(MFMetalContext *)ctx magnify:(CGFloat)magnification at:(NSPoint)pt;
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
@property (nonatomic, readonly) float lastPointerPressure;
@property (nonatomic, readonly) MFMetalStats stats;
@property (nonatomic, readonly) size_t textCacheBytes;
@property (nonatomic, assign)   size_t textCacheMaxBytes;
@property (nonatomic, readonly) size_t gpuBufferBytes;
@property (nonatomic, readonly) BOOL hasBlurTargets;

- (instancetype)initWithView:(MFMetalView *)view;
- (void)wake;
- (void)clearMouseDown;
- (void)purgeTextCache;
- (void)releaseUnusedTargets;
- (uint32_t)pointerSamples:(const MfPointerSample **)outSamples;

/* Hardware Metal Scissor & Rounded-Corner SDF Clipping Stack (nested up to MF_MAX_CLIP_STACK, logical points x,y,w,h) */
- (void)pushClipRect:(simd_float4)rect;
- (void)popClipRect;
- (void)pushRoundedClipRect:(simd_float4)rect radius:(float)radius;
- (void)popRoundedClipRect;
- (simd_float4)currentClipRect;
- (float)currentClipRadius;

/* GPU Primitive Drawing (Overlay=YES renders on top of base layer for Drawers, Modals & Tooltips) */
- (void)drawRect:(simd_float4)rect style:(MfRectStyle)style clip:(simd_float4)clip overlay:(BOOL)overlay;
- (void)drawRoundedRect:(simd_float4)rect fill:(simd_float4)fill border:(simd_float4)border
                 radius:(float)rad borderWidth:(float)bw clip:(simd_float4)clip overlay:(BOOL)overlay;
- (void)drawElevatedCard:(simd_float4)rect fill:(simd_float4)fill border:(simd_float4)border
                  radius:(float)rad elevation:(float)elev dark:(BOOL)dark clip:(simd_float4)clip overlay:(BOOL)overlay;
- (void)drawRadialRing:(simd_float4)rect progress:(float)progress01 ringWidth:(float)rw
            trackColor:(simd_float4)track fillColor:(simd_float4)fill clip:(simd_float4)clip overlay:(BOOL)overlay;
- (void)drawOklchWheel:(simd_float4)rect lightness:(float)L maxChroma:(float)maxC
           selectedHue:(float)hueDeg style:(float)wheelStyle
                  clip:(simd_float4)clip overlay:(BOOL)overlay;
- (void)drawBackdropBlurRect:(simd_float4)rect radius:(float)radius
                        tint:(simd_float4)tint blurStrength:(float)blurStrength;

/* Antialiased Lines, Bezier Curves & GPU Particles */
- (void)drawLineFrom:(simd_float2)p0 to:(simd_float2)p1 color:(simd_float4)color
           thickness:(float)thick dashed:(float)dashPeriod flowSpeed:(float)flowSpeed overlay:(BOOL)overlay;
- (void)drawQuadBezierP0:(simd_float2)p0 p1:(simd_float2)p1 p2:(simd_float2)p2
                   color:(simd_float4)color thickness:(float)thick segments:(int)segs
                  dashed:(float)dashPeriod flowSpeed:(float)flowSpeed overlay:(BOOL)overlay;
- (void)drawRipplePool:(const MfRipplePool *)pool overlay:(BOOL)overlay;
- (void)drawParticlePool:(const MfParticlePool *)pool overlay:(BOOL)overlay;

/* Single-Draw-Call 2D Vector Triangle Mesh Pipeline (SVGs, Charts, Polygons & Smooth Polylines) */
- (void)drawTriangles:(const MfVecVertex *)verts vertexCount:(uint32_t)vcount
              indices:(const uint32_t *)indices indexCount:(uint32_t)icount;
- (void)drawOverlayTriangles:(const MfVecVertex *)verts vertexCount:(uint32_t)vcount
                     indices:(const uint32_t *)indices indexCount:(uint32_t)icount;
- (void)drawConvexPolygon:(const simd_float2 *)pts count:(uint32_t)count color:(simd_float4)color;
- (void)drawSmoothPolyline:(const simd_float2 *)pts count:(uint32_t)count
                 thickness:(float)thickness color:(simd_float4)color closed:(BOOL)closed;

/* Retina CoreText LRU Text Engine */
- (float)measureTextWidth:(const char *)utf8 font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold;
- (void)drawText:(const char *)utf8 x:(float)x y:(float)y align:(MfTextAlign)align
            font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold color:(simd_float4)color
           alpha:(float)alpha clip:(simd_float4)clip overlay:(BOOL)overlay;
- (void)drawTextClipped:(const char *)utf8 x:(float)x y:(float)y maxWidth:(float)maxW
                   font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold color:(simd_float4)color
                  alpha:(float)alpha overlay:(BOOL)overlay;

/* GPU Image Texture Cache (RGBA8 / CGImage / NSImage / File -> uint32_t imageId) */
- (uint32_t)createImageFromRGBA8:(const uint8_t *)rgba width:(uint32_t)w height:(uint32_t)h;
- (uint32_t)createImageFromCGImage:(CGImageRef)cgImage;
- (uint32_t)createImageFromNSImage:(NSImage *)image;
- (uint32_t)loadImageFromFile:(NSString *)path;
- (void)releaseImage:(uint32_t)imageId;
- (BOOL)imageSizeForId:(uint32_t)imageId outWidth:(float *)outW outHeight:(float *)outH;
- (id<MTLTexture>)textureForImageId:(uint32_t)imageId;

/* Ordered General CSS GPU Pipeline Submission (Boxes, Shadows, Multi-Stop Gradients, Images, Backdrop Blur) */
- (void)submitCssBox:(const MfCssBoxUniforms *)box blendMode:(uint8_t)blendMode overlay:(BOOL)overlay;
- (void)submitCssImage:(const MfCssImageUniforms *)img texture:(id<MTLTexture>)tex blendMode:(uint8_t)blendMode overlay:(BOOL)overlay;
- (void)submitCssImage:(const MfCssImageUniforms *)img imageId:(uint32_t)imageId blendMode:(uint8_t)blendMode overlay:(BOOL)overlay;
- (void)submitCssBackdrop:(const MfCssBoxUniforms *)box blurPx:(float)blurPx overlay:(BOOL)overlay;

/* Headless Offscreen GPU Snapshot to Retina PNG (for visual regression tests) */
- (BOOL)renderSnapshotToPng:(NSString *)pngPath width:(int)ptW height:(int)ptH dt:(float)dt time:(double)nowSec;

@end

/* C-friendly telemetry helper */
MFMetalStats mf_metal_get_stats(MFMetalContext *ctx);

#endif /* MF_METAL_H */
