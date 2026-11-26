#import "mf_metal.h"
#import "mf_math.h"
#import "mf_utf8.h"
#import "mf_memory.h"
#import <QuartzCore/QuartzCore.h>
#import <CoreText/CoreText.h>
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include <string.h>

extern const uint8_t mf_metal_shaders_start[];
extern const uint8_t mf_metal_shaders_end[];
extern NSArray<NSAccessibilityElement *> *mf_a11y_build_elements(NSView *hostView, MfA11yTree *tree);

typedef struct {
    simd_float2 viewport_size;
    float backing_scale;
    float time_sec;
} MfFrameUniforms;

typedef struct {
    simd_float4 rect;
    simd_float4 fill_color;
    simd_float4 secondary_color;
    simd_float4 border_color;
    simd_float4 params;
    simd_float4 extra;
    simd_float4 clip_rect;
} MfSdfInstance;

typedef struct {
    simd_float4 rect;
    simd_float4 uv_rect;
    simd_float4 tint;
    simd_float4 clip_rect;
} MfQuadUniforms;

typedef struct {
    simd_float4 pts;
    simd_float4 color;
    float thickness;
    float dashed;
    float dash_offset;
    float flow_speed;
} MfLineInstance;

typedef struct {
    simd_float4 pos_size;
    simd_float4 color;
} MfParticleInstance;

typedef struct {
    MfQuadUniforms q;
    __strong id<MTLTexture> tex;
} MfQueuedQuad;

typedef struct {
    uint64_t key;
    uint64_t last_frame;
    float pt_w, pt_h;
    __strong id<MTLTexture> tex;
} MfTextCacheEntry;

#define MF_MAX_SDF       2048
#define MF_MAX_OV_SDF     512
#define MF_MAX_LINES     1024
#define MF_MAX_OV_LINES   256
#define MF_MAX_QUADS     1024
#define MF_MAX_OV_QUADS   512
#define MF_MAX_PART_GPU   512
#define MF_TEXT_CACHE_CAP 384
#define MF_MAX_INFLIGHT     3

static inline NSUInteger mf_align256(NSUInteger n) {
    return (n + 255u) & ~(NSUInteger)255u;
}

static inline float mf_clamp01(float v) {
    return v < 0.0f ? 0.0f : (v > 1.0f ? 1.0f : v);
}

@interface MFMetalContext ()
- (void)_handleMouseDown:(NSEvent *)e;
- (void)_handleMouseDragged:(NSEvent *)e;
- (void)_handleMouseUp:(NSEvent *)e;
- (void)_handleMouseMoved:(NSEvent *)e;
- (void)_handleScroll:(NSEvent *)e;
- (void)_handleKeyDown:(NSEvent *)e;
@end

@implementation MFMetalView {
    NSTrackingArea *_tracking;
}

- (BOOL)acceptsFirstResponder { return YES; }

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking) [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc] initWithRect:self.bounds
                                             options:(NSTrackingActiveInKeyWindow | NSTrackingMouseMoved | NSTrackingInVisibleRect)
                                               owner:self userInfo:nil];
    [self addTrackingArea:_tracking];
}

- (void)mouseDown:(NSEvent *)event    { [self.metalContext _handleMouseDown:event]; }
- (void)mouseDragged:(NSEvent *)event { [self.metalContext _handleMouseDragged:event]; }
- (void)mouseUp:(NSEvent *)event      { [self.metalContext _handleMouseUp:event]; }
- (void)mouseMoved:(NSEvent *)event   { [self.metalContext _handleMouseMoved:event]; }
- (void)scrollWheel:(NSEvent *)event  { [self.metalContext _handleScroll:event]; }
- (void)keyDown:(NSEvent *)event      { [self.metalContext _handleKeyDown:event]; }

/* Native macOS VoiceOver / NSAccessibility Bridge */
- (BOOL)isAccessibilityElement { return NO; }
- (NSAccessibilityRole)accessibilityRole { return NSAccessibilityGroupRole; }
- (NSArray *)accessibilityChildren {
    return mf_a11y_build_elements(self, self.a11yTree);
}
- (id)accessibilityHitTest:(NSPoint)screenPoint {
    if (!self.window || !self.a11yTree) return [super accessibilityHitTest:screenPoint];
    NSPoint wp = [self.window convertPointFromScreen:screenPoint];
    NSPoint vp = [self convertPoint:wp fromView:nil];
    float lx = (float)vp.x;
    float ly = (float)(self.bounds.size.height - vp.y);
    int idx = mf_a11y_hit_test(self.a11yTree, lx, ly);
    if (idx >= 0) {
        NSArray *children = [self accessibilityChildren];
        if ((NSUInteger)idx < children.count) return children[(NSUInteger)idx];
    }
    return self;
}

@end

@implementation MFMetalContext {
    id<MTLDevice> _device;
    id<MTLCommandQueue> _queue;
    id<MTLRenderPipelineState> _sdfPipe;
    id<MTLRenderPipelineState> _quadPipe;
    id<MTLRenderPipelineState> _linePipe;
    id<MTLRenderPipelineState> _particlePipe;
    id<MTLBuffer>              _instBuf[MF_MAX_INFLIGHT];
    dispatch_semaphore_t       _inFlightSem;
    NSUInteger                 _bufSlot;
    NSUInteger                 _instBufSize;

    MfSdfInstance      _sdf[MF_MAX_SDF];         int _sdfN;
    MfSdfInstance      _ovSdf[MF_MAX_OV_SDF];    int _ovSdfN;
    MfLineInstance     _lines[MF_MAX_LINES];     int _lineN;
    MfLineInstance     _ovLines[MF_MAX_OV_LINES];int _ovLineN;
    MfQueuedQuad       _quads[MF_MAX_QUADS];     int _quadN;
    MfQueuedQuad       _ovQuads[MF_MAX_OV_QUADS];int _ovQuadN;
    MfParticleInstance _parts[MF_MAX_PART_GPU];  int _partN;
    MfParticleInstance _ovParts[MF_MAX_PART_GPU];int _ovPartN;

    MfTextCacheEntry   _textCache[MF_TEXT_CACHE_CAP];
    uint64_t           _frameId;
    MfFrameArena       _frameArena;

    double _lastSec;
    float  _vpW, _vpH, _scale;
    float  _lastFrameMs;
    float  _smoothedFps;
    NSPoint _mousePos;
    BOOL    _mouseDown;
    BOOL    _needsDraw;
}

- (id<MTLDevice>)device { return _device; }
- (float)viewportWidth  { return _vpW; }
- (float)viewportHeight { return _vpH; }
- (float)backingScale   { return _scale; }
- (float)lastFrameMs    { return _lastFrameMs; }
- (float)smoothedFps    { return _smoothedFps; }
- (NSPoint)mousePos     { return _mousePos; }
- (BOOL)mouseDown       { return _mouseDown; }

- (instancetype)initWithView:(MFMetalView *)view {
    if ((self = [super init])) {
        _view = view;
        _device = view.device ?: MTLCreateSystemDefaultDevice();
        view.device = _device;
        view.metalContext = self;
        view.delegate = self;
        view.colorPixelFormat = MTLPixelFormatBGRA8Unorm;
        view.preferredFramesPerSecond = 120;
        view.enableSetNeedsDisplay = NO;
        view.paused = NO;

        _queue = [_device newCommandQueue];
        _clearColor = mf_rgba(0xF8FAFC, 1.0f);
        _scale = 2.0f;
        _vpW = MAX(1.0f, (float)view.bounds.size.width);
        _vpH = MAX(1.0f, (float)view.bounds.size.height);
        _lastSec = CACurrentMediaTime();
        _smoothedFps = 120.0f;
        _needsDraw = YES;
        mf_frame_arena_init(&_frameArena, 2 * 1024 * 1024); /* 2MB double-buffered ping-pong GPU/text scratch */

        _inFlightSem = dispatch_semaphore_create(MF_MAX_INFLIGHT);
        _bufSlot = 0;
        _instBufSize = mf_align256((NSUInteger)MF_MAX_SDF * sizeof(MfSdfInstance)) +
                       mf_align256((NSUInteger)MF_MAX_OV_SDF * sizeof(MfSdfInstance)) +
                       mf_align256((NSUInteger)MF_MAX_LINES * sizeof(MfLineInstance)) +
                       mf_align256((NSUInteger)MF_MAX_OV_LINES * sizeof(MfLineInstance)) +
                       mf_align256((NSUInteger)MF_MAX_PART_GPU * sizeof(MfParticleInstance)) +
                       mf_align256((NSUInteger)MF_MAX_PART_GPU * sizeof(MfParticleInstance));
        for (int i = 0; i < MF_MAX_INFLIGHT; i++) {
            _instBuf[i] = [_device newBufferWithLength:_instBufSize options:MTLResourceStorageModeShared];
        }

        [self buildPipelines];
    }
    return self;
}

- (void)dealloc {
    if (_inFlightSem) {
        for (int i = 0; i < MF_MAX_INFLIGHT; i++) {
            dispatch_semaphore_wait(_inFlightSem, DISPATCH_TIME_FOREVER);
        }
        for (int i = 0; i < MF_MAX_INFLIGHT; i++) {
            dispatch_semaphore_signal(_inFlightSem);
        }
    }
    mf_frame_arena_destroy(&_frameArena);
}

- (id<MTLRenderPipelineState>)makePipeWithLib:(id<MTLLibrary>)lib
                                           vs:(NSString *)vsName
                                           fs:(NSString *)fsName {
    MTLRenderPipelineDescriptor *d = [[MTLRenderPipelineDescriptor alloc] init];
    d.vertexFunction   = [lib newFunctionWithName:vsName];
    d.fragmentFunction = [lib newFunctionWithName:fsName];
    d.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    d.colorAttachments[0].blendingEnabled = YES;
    d.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
    d.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
    d.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
    d.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    d.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
    d.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    NSError *err = nil;
    id<MTLRenderPipelineState> p = [_device newRenderPipelineStateWithDescriptor:d error:&err];
    if (!p) NSLog(@"MetalForge pipeline error (%@/%@): %@", vsName, fsName, err);
    return p;
}

- (void)buildPipelines {
    size_t srcLen = (size_t)(mf_metal_shaders_end - mf_metal_shaders_start);
    NSString *src = [[NSString alloc] initWithBytes:mf_metal_shaders_start
                                             length:srcLen
                                           encoding:NSUTF8StringEncoding];
    NSError *err = nil;
    id<MTLLibrary> lib = [_device newLibraryWithSource:src options:nil error:&err];
    if (!lib) {
        NSLog(@"MetalForge shader compile error: %@", err);
        return;
    }
    _sdfPipe      = [self makePipeWithLib:lib vs:@"mf_sdf_vs"      fs:@"mf_sdf_fs"];
    _quadPipe     = [self makePipeWithLib:lib vs:@"mf_quad_vs"     fs:@"mf_quad_fs"];
    _linePipe     = [self makePipeWithLib:lib vs:@"mf_line_vs"     fs:@"mf_line_fs"];
    _particlePipe = [self makePipeWithLib:lib vs:@"mf_particle_vs" fs:@"mf_particle_fs"];
}

- (void)wake {
    _needsDraw = YES;
    if (_view.paused) {
        _lastSec = CACurrentMediaTime();
        _view.paused = NO;
    }
}

/* =========================================================================
 * Pointer & Keyboard Forwarding (Cocoa bottom-left -> Top-left logical pts)
 * ========================================================================= */
- (NSPoint)toTopLeft:(NSEvent *)e {
    NSPoint p = [_view convertPoint:e.locationInWindow fromView:nil];
    float h = (float)_view.bounds.size.height;
    return NSMakePoint(p.x, h - p.y);
}

- (void)_handleMouseDown:(NSEvent *)e {
    _mousePos = [self toTopLeft:e];
    _mouseDown = YES;
    if ([_delegate respondsToSelector:@selector(metalContext:mouseDownAt:)])
        [_delegate metalContext:self mouseDownAt:_mousePos];
    [self wake];
}

- (void)_handleMouseDragged:(NSEvent *)e {
    _mousePos = [self toTopLeft:e];
    if ([_delegate respondsToSelector:@selector(metalContext:mouseDraggedAt:)])
        [_delegate metalContext:self mouseDraggedAt:_mousePos];
    [self wake];
}

- (void)_handleMouseUp:(NSEvent *)e {
    _mousePos = [self toTopLeft:e];
    _mouseDown = NO;
    if ([_delegate respondsToSelector:@selector(metalContext:mouseUpAt:)])
        [_delegate metalContext:self mouseUpAt:_mousePos];
    [self wake];
}

- (void)_handleMouseMoved:(NSEvent *)e {
    _mousePos = [self toTopLeft:e];
    if ([_delegate respondsToSelector:@selector(metalContext:mouseMovedAt:)])
        [_delegate metalContext:self mouseMovedAt:_mousePos];
    [self wake];
}

- (void)_handleScroll:(NSEvent *)e {
    _mousePos = [self toTopLeft:e];
    if ([_delegate respondsToSelector:@selector(metalContext:scrollDeltaY:at:)])
        [_delegate metalContext:self scrollDeltaY:e.scrollingDeltaY at:_mousePos];
    [self wake];
}

- (void)_handleKeyDown:(NSEvent *)e {
    if ([_delegate respondsToSelector:@selector(metalContext:keyDownWithEvent:)])
        [_delegate metalContext:self keyDownWithEvent:e];
    [self wake];
}

/* =========================================================================
 * Full UTF-8 Retina CoreText LRU Text Engine (Arabic RTL + Harakat + CJK + Emoji)
 * ========================================================================= */
static NSFont *mf_font_with_cascade(NSFont *base, BOOL bold) {
    if (!base) return nil;
    CGFloat sz = base.pointSize;
    NSArray<NSFontDescriptor *> *cascade = @[
        [NSFontDescriptor fontDescriptorWithName:(bold ? @"GeezaPro-Bold" : @"GeezaPro") size:sz],
        [NSFontDescriptor fontDescriptorWithName:@"PingFangSC-Regular" size:sz],
        [NSFontDescriptor fontDescriptorWithName:@"AppleColorEmoji" size:sz],
        [NSFontDescriptor fontDescriptorWithName:@"AppleSymbols" size:sz]
    ];
    NSFontDescriptor *desc = [base.fontDescriptor fontDescriptorByAddingAttributes:@{
        (__bridge NSString *)kCTFontCascadeListAttribute: cascade
    }];
    NSFont *res = [NSFont fontWithDescriptor:desc size:sz];
    return res ?: base;
}

- (NSFont *)fontForKind:(MfFontKind)fk size:(float)sz bold:(BOOL)bold {
    NSFont *base = nil;
    if (fk == MF_FONT_MONO) {
        base = [NSFont monospacedSystemFontOfSize:sz weight:(bold ? NSFontWeightSemibold : NSFontWeightRegular)];
        if (!base) base = [NSFont systemFontOfSize:sz];
    } else if (fk == MF_FONT_ARABIC) {
        base = [NSFont fontWithName:(bold ? @"GeezaPro-Bold" : @"GeezaPro") size:sz];
        if (!base) base = [NSFont systemFontOfSize:sz];
    } else if (fk == MF_FONT_ROUNDED) {
        base = [NSFont systemFontOfSize:sz weight:(bold ? NSFontWeightSemibold : NSFontWeightMedium)];
        NSFontDescriptor *d = [base.fontDescriptor fontDescriptorWithDesign:NSFontDescriptorSystemDesignRounded];
        if (d) {
            NSFont *rf = [NSFont fontWithDescriptor:d size:sz];
            if (rf) base = rf;
        }
    } else {
        base = [NSFont systemFontOfSize:sz weight:(bold ? NSFontWeightSemibold : NSFontWeightRegular)];
    }
    return mf_font_with_cascade(base, bold);
}

- (float)measureTextWidth:(const char *)utf8 font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold {
    if (!utf8 || !*utf8) return 0.0f;
    NSString *str = [NSString stringWithUTF8String:utf8];
    if (!str) return 0.0f;
    MfScriptInfo si = mf_utf8_analyze(utf8, strlen(utf8));
    NSFont *font = [self fontForKind:(si.rtl_dominant && fk == MF_FONT_SANS ? MF_FONT_ARABIC : fk) size:sz bold:bold];
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.baseWritingDirection = si.rtl_dominant ? NSWritingDirectionRightToLeft : NSWritingDirectionNatural;
    NSAttributedString *as = [[NSAttributedString alloc] initWithString:str attributes:@{
        NSFontAttributeName: font,
        NSParagraphStyleAttributeName: ps
    }];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)as);
    double adv = CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    CFRelease(line);
    return (float)adv;
}

- (MfTextCacheEntry *)getOrBakeText:(const char *)utf8 font:(MfFontKind)fk
                               size:(float)sz bold:(BOOL)bold color:(simd_float4)col {
    if (!utf8 || !*utf8) return NULL;
    size_t len = strlen(utf8);
    uint32_t qsz = (uint32_t)lroundf(fmaxf(1.0f, sz) * 4.0f);
    uint32_t qc = ((uint32_t)lroundf(mf_clamp01(col.x) * 255.0f) << 24) |
                  ((uint32_t)lroundf(mf_clamp01(col.y) * 255.0f) << 16) |
                  ((uint32_t)lroundf(mf_clamp01(col.z) * 255.0f) << 8)  |
                  (uint32_t)lroundf(mf_clamp01(col.w) * 255.0f);
    uint32_t qsc = (uint32_t)lroundf(fmaxf(1.0f, _scale) * 2.0f);
    uint64_t h = mf_fnv1a(utf8, len, 14695981039346656037ULL);
    h = mf_fnv1a(&fk, sizeof(fk), h);
    h = mf_fnv1a(&qsz, sizeof(qsz), h);
    h = mf_fnv1a(&bold, sizeof(bold), h);
    h = mf_fnv1a(&qc, sizeof(qc), h);
    h = mf_fnv1a(&qsc, sizeof(qsc), h);

    int lru = 0;
    int empty = -1;
    uint64_t oldest = UINT64_MAX;
    for (int i = 0; i < MF_TEXT_CACHE_CAP; i++) {
        if (_textCache[i].tex && _textCache[i].key == h) {
            _textCache[i].last_frame = _frameId;
            return &_textCache[i];
        }
        if (!_textCache[i].tex) {
            if (empty < 0) empty = i;
        } else if (_textCache[i].last_frame < oldest) {
            oldest = _textCache[i].last_frame;
            lru = i;
        }
    }
    int slot = (empty >= 0) ? empty : lru;

    NSString *ns = [NSString stringWithUTF8String:utf8];
    if (!ns) return NULL;
    MfScriptInfo si = mf_utf8_analyze(utf8, len);
    MfFontKind effFk = (si.rtl_dominant && fk == MF_FONT_SANS) ? MF_FONT_ARABIC : fk;
    NSFont *font = [self fontForKind:effFk size:sz bold:bold];
    NSColor *nsc = [NSColor colorWithSRGBRed:col.x green:col.y blue:col.z alpha:col.w];
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.baseWritingDirection = si.rtl_dominant ? NSWritingDirectionRightToLeft : NSWritingDirectionNatural;

    NSAttributedString *as = [[NSAttributedString alloc] initWithString:ns attributes:@{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: nsc,
        NSParagraphStyleAttributeName: ps
    }];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)as);
    CGFloat asc = 0, desc = 0, lead = 0;
    double adv = CTLineGetTypographicBounds(line, &asc, &desc, &lead);
    CGRect glyphB = CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds);
    CGFloat maxAsc  = fmax(asc, CGRectGetMaxY(glyphB));
    CGFloat maxDesc = fmax(desc, -CGRectGetMinY(glyphB));
    float padX = 3.0f;
    float padY = (si.has_arabic || si.has_combining_marks) ? 5.0f : 2.5f;
    float ptW = fmaxf(4.0f, ceilf((float)fmax(adv, CGRectGetMaxX(glyphB))) + padX * 2.0f);
    float ptH = fmaxf(4.0f, ceilf((float)(maxAsc + maxDesc + lead)) + padY * 2.0f);
    int pxW = (int)ceilf(ptW * _scale);
    int pxH = (int)ceilf(ptH * _scale);
    if (pxW > 4096) { pxW = 4096; ptW = (float)pxW / _scale; }
    if (pxH > 512)  { pxH = 512;  ptH = (float)pxH / _scale; }

    size_t bpr = (size_t)pxW * 4;
    size_t bytesNeeded = (size_t)pxH * bpr;
    size_t arenaMark = mf_frame_arena_mark(&_frameArena);
    uint8_t *buf = (uint8_t *)mf_frame_arena_alloc(&_frameArena, bytesNeeded, 64);
    BOOL heapFallback = NO;
    if (!buf) {
        buf = (uint8_t *)calloc((size_t)pxH, bpr);
        heapFallback = YES;
    } else {
        memset(buf, 0, bytesNeeded);
    }
    if (!buf) { CFRelease(line); return NULL; }

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef cg = CGBitmapContextCreate(buf, (size_t)pxW, (size_t)pxH, 8, bpr, cs,
                                            (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little));
    if (!cg) {
        CGColorSpaceRelease(cs);
        CFRelease(line);
        if (heapFallback) free(buf);
        else mf_frame_arena_rewind(&_frameArena, arenaMark);
        return NULL;
    }
    CGContextScaleCTM(cg, _scale, _scale);
    CGContextSetShouldSmoothFonts(cg, true);
    CGContextSetAllowsFontSmoothing(cg, true);
    CGContextSetTextPosition(cg, padX, maxDesc + padY);
    CTLineDraw(line, cg);
    CGContextRelease(cg);
    CGColorSpaceRelease(cs);
    CFRelease(line);

    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                  width:(NSUInteger)pxW
                                                                                 height:(NSUInteger)pxH
                                                                              mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead;
    id<MTLTexture> tex = [_device newTextureWithDescriptor:td];
    if (tex) {
        [tex replaceRegion:MTLRegionMake2D(0, 0, (NSUInteger)pxW, (NSUInteger)pxH)
               mipmapLevel:0 withBytes:buf bytesPerRow:bpr];
    }
    if (heapFallback) free(buf);
    else mf_frame_arena_rewind(&_frameArena, arenaMark);
    if (!tex) return NULL;

    MfTextCacheEntry *e = &_textCache[slot];
    e->key = h;
    e->last_frame = _frameId;
    e->pt_w = ptW;
    e->pt_h = ptH;
    e->tex = tex;
    return e;
}

/* =========================================================================
 * GPU Primitive Queueing API
 * ========================================================================= */
- (void)drawRect:(simd_float4)rect style:(MfRectStyle)st clip:(simd_float4)clip overlay:(BOOL)ov {
    MfSdfInstance inst = {
        rect, st.fill, st.secondary, st.border,
        simd_make_float4(st.radius, st.border_width, st.softness > 0.0f ? st.softness : 0.8f, (float)st.mode),
        st.extra, clip
    };
    if (ov) { if (_ovSdfN < MF_MAX_OV_SDF) _ovSdf[_ovSdfN++] = inst; }
    else    { if (_sdfN < MF_MAX_SDF)      _sdf[_sdfN++]     = inst; }
}

- (void)drawRoundedRect:(simd_float4)rect fill:(simd_float4)fill border:(simd_float4)border
                 radius:(float)rad borderWidth:(float)bw clip:(simd_float4)clip overlay:(BOOL)ov {
    MfRectStyle st = {
        .fill = fill, .secondary = fill, .border = border,
        .radius = rad, .border_width = bw, .softness = 0.85f,
        .mode = MF_MAT_FLAT, .extra = simd_make_float4(0)
    };
    [self drawRect:rect style:st clip:clip overlay:ov];
}

- (void)drawElevatedCard:(simd_float4)rect fill:(simd_float4)fill border:(simd_float4)border
                  radius:(float)rad elevation:(float)elev dark:(BOOL)dark clip:(simd_float4)clip overlay:(BOOL)ov {
    if (elev > 0.5f) {
        MfRectStyle sh = {
            .fill = simd_make_float4(0.02f, 0.04f, 0.09f, dark ? 0.42f : 0.14f),
            .secondary = simd_make_float4(0),
            .border = simd_make_float4(0),
            .radius = rad, .border_width = 0.0f, .softness = 1.0f,
            .mode = MF_MAT_SHADOW,
            .extra = simd_make_float4(elev, 0, 0, 0)
        };
        simd_float4 shRect = simd_make_float4(rect.x, rect.y + elev * 0.35f, rect.z, rect.w);
        [self drawRect:shRect style:sh clip:clip overlay:ov];
    }
    [self drawRoundedRect:rect fill:fill border:border radius:rad borderWidth:1.0f clip:clip overlay:ov];
}

- (void)drawRadialRing:(simd_float4)rect progress:(float)p01 ringWidth:(float)rw
            trackColor:(simd_float4)track fillColor:(simd_float4)fill clip:(simd_float4)clip overlay:(BOOL)ov {
    MfRectStyle st = {
        .fill = fill, .secondary = track, .border = simd_make_float4(0),
        .radius = 0.0f, .border_width = 0.0f, .softness = 0.8f,
        .mode = MF_MAT_RADIAL_RING,
        .extra = simd_make_float4(p01, rw, 0, 0)
    };
    [self drawRect:rect style:st clip:clip overlay:ov];
}

- (void)drawLineFrom:(simd_float2)p0 to:(simd_float2)p1 color:(simd_float4)color
           thickness:(float)thick dashed:(float)dashPeriod flowSpeed:(float)flowSpeed overlay:(BOOL)ov {
    MfLineInstance ln = { simd_make_float4(p0.x, p0.y, p1.x, p1.y), color, thick, dashPeriod, 0.0f, flowSpeed };
    if (ov) { if (_ovLineN < MF_MAX_OV_LINES) _ovLines[_ovLineN++] = ln; }
    else    { if (_lineN < MF_MAX_LINES)      _lines[_lineN++]     = ln; }
}

- (void)drawQuadBezierP0:(simd_float2)p0 p1:(simd_float2)p1 p2:(simd_float2)p2
                   color:(simd_float4)color thickness:(float)thick segments:(int)segs
                  dashed:(float)dashPeriod flowSpeed:(float)flowSpeed overlay:(BOOL)ov {
    if (segs < 4) segs = 4;
    if (segs > 64) segs = 64;
    simd_float2 prev = p0;
    float accum = 0.0f;
    for (int i = 1; i <= segs; i++) {
        float t = (float)i / (float)segs;
        float mt = 1.0f - t;
        simd_float2 pt = mt * mt * p0 + 2.0f * mt * t * p1 + t * t * p2;
        MfLineInstance ln = { simd_make_float4(prev.x, prev.y, pt.x, pt.y), color, thick, dashPeriod, accum, flowSpeed };
        if (ov) { if (_ovLineN < MF_MAX_OV_LINES) _ovLines[_ovLineN++] = ln; }
        else    { if (_lineN < MF_MAX_LINES)      _lines[_lineN++]     = ln; }
        accum += simd_length(pt - prev);
        prev = pt;
    }
}

- (void)drawRipplePool:(const MfRipplePool *)pool overlay:(BOOL)ov {
    if (!pool) return;
    for (int i = 0; i < MF_MAX_RIPPLES; i++) {
        const MfRipple *rp = &pool->items[i];
        if (!rp->active) continue;
        float t = rp->age / fmaxf(rp->duration, 0.01f);
        float alpha = rp->a * (1.0f - t) * (1.0f - t);
        MfParticleInstance inst = {
            simd_make_float4(rp->x, rp->y, rp->radius, 2.2f),
            simd_make_float4(rp->r, rp->g, rp->b, alpha)
        };
        if (ov) { if (_ovPartN < MF_MAX_PART_GPU) _ovParts[_ovPartN++] = inst; }
        else    { if (_partN < MF_MAX_PART_GPU)   _parts[_partN++]     = inst; }
    }
}

- (void)drawParticlePool:(const MfParticlePool *)pool overlay:(BOOL)ov {
    if (!pool) return;
    for (int i = 0; i < MF_MAX_PARTICLES; i++) {
        const MfParticle *p = &pool->items[i];
        if (!p->active) continue;
        MfParticleInstance inst = {
            simd_make_float4(p->x, p->y, p->size, 0.0f),
            simd_make_float4(p->r, p->g, p->b, p->a)
        };
        if (ov) { if (_ovPartN < MF_MAX_PART_GPU) _ovParts[_ovPartN++] = inst; }
        else    { if (_partN < MF_MAX_PART_GPU)   _parts[_partN++]     = inst; }
    }
}

- (void)drawText:(const char *)utf8 x:(float)x y:(float)y align:(MfTextAlign)align
            font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold color:(simd_float4)color
           alpha:(float)alpha clip:(simd_float4)clip overlay:(BOOL)ov {
    MfTextCacheEntry *e = [self getOrBakeText:utf8 font:fk size:sz bold:bold color:color];
    if (!e || !e->tex) return;
    float dx = x;
    if (align == MF_ALIGN_CENTER) dx = x - e->pt_w * 0.5f;
    else if (align == MF_ALIGN_RIGHT) dx = x - e->pt_w;
    float dy = y - e->pt_h * 0.5f;
    MfQuadUniforms q = {
        simd_make_float4(dx, dy, e->pt_w, e->pt_h),
        simd_make_float4(0, 0, 1, 1),
        simd_make_float4(1, 1, 1, alpha),
        clip
    };
    if (ov) { if (_ovQuadN < MF_MAX_OV_QUADS) _ovQuads[_ovQuadN++] = (MfQueuedQuad){ q, e->tex }; }
    else    { if (_quadN < MF_MAX_QUADS)      _quads[_quadN++]     = (MfQueuedQuad){ q, e->tex }; }
}

- (void)drawTextClipped:(const char *)utf8 x:(float)x y:(float)y maxWidth:(float)maxW
                   font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold color:(simd_float4)color
                  alpha:(float)alpha overlay:(BOOL)ov {
    if (!utf8 || !*utf8 || maxW <= 0.0f) return;
    char buf[264];
    size_t srcLen = strlen(utf8);
    size_t copyLen = srcLen < (sizeof(buf) - 1) ? srcLen : (sizeof(buf) - 1);
    if (copyLen < srcLen) {
        /* Back up to a valid UTF-8 codepoint boundary */
        while (copyLen > 0 && ((unsigned char)utf8[copyLen] & 0xC0) == 0x80) copyLen--;
    }
    memcpy(buf, utf8, copyLen);
    buf[copyLen] = '\0';
    if ([self measureTextWidth:buf font:fk size:sz bold:bold] > maxW) {
        size_t len = copyLen;
        while (len > 0) {
            len = mf_utf8_prev_cluster(buf, len, len);
            buf[len] = '\0';
            char tmp[268];
            snprintf(tmp, sizeof(tmp), "%s…", buf);
            if ([self measureTextWidth:tmp font:fk size:sz bold:bold] <= maxW || len == 0) {
                snprintf(buf, sizeof(buf), "%s", tmp);
                break;
            }
        }
    }
    [self drawText:buf x:x y:y align:MF_ALIGN_LEFT font:fk size:sz bold:bold color:color alpha:alpha clip:mf_no_clip() overlay:ov];
}

- (void)clearQueuedQuads {
    for (int i = 0; i < _quadN; i++) _quads[i].tex = nil;
    for (int i = 0; i < _ovQuadN; i++) _ovQuads[i].tex = nil;
    _quadN = _ovQuadN = 0;
}

/* =========================================================================
 * Render Pass Encoding (Base Layer -> Overlay Layer)
 * Uses triple-buffered shared MTLBuffer for instances (avoids Metal's 4KB setVertexBytes limit)
 * ========================================================================= */
- (void)encodeLayerWithEnc:(id<MTLRenderCommandEncoder>)enc
                  uniforms:(const MfFrameUniforms *)fu
                   instBuf:(id<MTLBuffer>)instBuf
                 bufOffset:(NSUInteger *)bufOffset
                       sdf:(const MfSdfInstance *)sdf sdfN:(int)sdfN
                     lines:(const MfLineInstance *)lines lineN:(int)lineN
                     parts:(const MfParticleInstance *)parts partN:(int)partN
                     quads:(const MfQueuedQuad *)quads quadN:(int)quadN {
    uint8_t *dst = (uint8_t *)instBuf.contents;
    if (sdfN > 0 && _sdfPipe && dst) {
        NSUInteger bytes = (NSUInteger)sdfN * sizeof(MfSdfInstance);
        NSUInteger off = *bufOffset;
        if (off + bytes <= _instBufSize) {
            memcpy(dst + off, sdf, bytes);
            [enc setRenderPipelineState:_sdfPipe];
            [enc setVertexBytes:fu length:sizeof(*fu) atIndex:0];
            [enc setVertexBuffer:instBuf offset:off atIndex:1];
            [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6 instanceCount:(NSUInteger)sdfN];
            *bufOffset = off + mf_align256(bytes);
        }
    }
    if (lineN > 0 && _linePipe && dst) {
        NSUInteger bytes = (NSUInteger)lineN * sizeof(MfLineInstance);
        NSUInteger off = *bufOffset;
        if (off + bytes <= _instBufSize) {
            memcpy(dst + off, lines, bytes);
            [enc setRenderPipelineState:_linePipe];
            [enc setVertexBytes:fu length:sizeof(*fu) atIndex:0];
            [enc setVertexBuffer:instBuf offset:off atIndex:1];
            [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6 instanceCount:(NSUInteger)lineN];
            *bufOffset = off + mf_align256(bytes);
        }
    }
    if (partN > 0 && _particlePipe && dst) {
        NSUInteger bytes = (NSUInteger)partN * sizeof(MfParticleInstance);
        NSUInteger off = *bufOffset;
        if (off + bytes <= _instBufSize) {
            memcpy(dst + off, parts, bytes);
            [enc setRenderPipelineState:_particlePipe];
            [enc setVertexBytes:fu length:sizeof(*fu) atIndex:0];
            [enc setVertexBuffer:instBuf offset:off atIndex:1];
            [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6 instanceCount:(NSUInteger)partN];
            *bufOffset = off + mf_align256(bytes);
        }
    }
    if (quadN > 0 && _quadPipe) {
        [enc setRenderPipelineState:_quadPipe];
        [enc setVertexBytes:fu length:sizeof(*fu) atIndex:0];
        for (int i = 0; i < quadN; i++) {
            if (!quads[i].tex) continue;
            [enc setVertexBytes:&quads[i].q length:sizeof(MfQuadUniforms) atIndex:1];
            [enc setFragmentTexture:quads[i].tex atIndex:0];
            [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
        }
    }
}

- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size {
    (void)size;
    _vpW = MAX(1.0f, (float)view.bounds.size.width);
    _vpH = MAX(1.0f, (float)view.bounds.size.height);
    _scale = (float)(view.window.backingScaleFactor > 0.0 ? view.window.backingScaleFactor : 2.0);
    [self wake];
}

- (void)drawInMTKView:(MTKView *)view {
    double now = CACurrentMediaTime();
    float dt = (float)(now - _lastSec);
    _lastSec = now;
    if (dt < 0.0f || dt > 0.1f) dt = 1.0f / 60.0f;

    _vpW = MAX(1.0f, (float)view.bounds.size.width);
    _vpH = MAX(1.0f, (float)view.bounds.size.height);
    _scale = (float)(view.window.backingScaleFactor > 0.0 ? view.window.backingScaleFactor : 2.0);
    _frameId++;
    mf_frame_arena_swap(&_frameArena);

    [self clearQueuedQuads];
    _sdfN = _ovSdfN = _lineN = _ovLineN = _partN = _ovPartN = 0;
    _needsDraw = NO;

    double cpuStart = CACurrentMediaTime();
    BOOL keepGoing = NO;
    if (_delegate) {
        keepGoing = [_delegate metalContext:self updateAndDrawWithDt:dt time:now];
    }

    MTLRenderPassDescriptor *rpd = view.currentRenderPassDescriptor;
    id<CAMetalDrawable> drawable = view.currentDrawable;
    if (!rpd || !drawable) {
        [self clearQueuedQuads];
        return;
    }

    dispatch_semaphore_wait(_inFlightSem, DISPATCH_TIME_FOREVER);
    id<MTLBuffer> instBuf = _instBuf[_bufSlot];
    _bufSlot = (_bufSlot + 1) % MF_MAX_INFLIGHT;
    NSUInteger bufOffset = 0;

    rpd.colorAttachments[0].clearColor = MTLClearColorMake(_clearColor.x, _clearColor.y, _clearColor.z, _clearColor.w);
    id<MTLCommandBuffer> cb = [_queue commandBuffer];
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];

    MfFrameUniforms fu = { simd_make_float2(_vpW, _vpH), _scale, (float)fmod(now, 3600.0) };
    [self encodeLayerWithEnc:enc uniforms:&fu instBuf:instBuf bufOffset:&bufOffset sdf:_sdf sdfN:_sdfN lines:_lines lineN:_lineN parts:_parts partN:_partN quads:_quads quadN:_quadN];
    [self encodeLayerWithEnc:enc uniforms:&fu instBuf:instBuf bufOffset:&bufOffset sdf:_ovSdf sdfN:_ovSdfN lines:_ovLines lineN:_ovLineN parts:_ovParts partN:_ovPartN quads:_ovQuads quadN:_ovQuadN];

    [enc endEncoding];
    [self clearQueuedQuads];

    dispatch_semaphore_t sem = _inFlightSem;
    [cb addCompletedHandler:^(id<MTLCommandBuffer> _Nonnull unused) {
        (void)unused;
        dispatch_semaphore_signal(sem);
    }];
    [cb presentDrawable:drawable];
    [cb commit];

    _lastFrameMs = (float)((CACurrentMediaTime() - cpuStart) * 1000.0);
    if (dt > 0.0005f) _smoothedFps = _smoothedFps * 0.90f + (1.0f / dt) * 0.10f;

    if (!keepGoing && !_needsDraw) {
        view.paused = YES; /* 0% GPU/CPU when completely static */
    }
}

/* =========================================================================
 * Offscreen Retina PNG Snapshot Helper (Headless Visual Regression Testing)
 * ========================================================================= */
- (BOOL)renderSnapshotToPng:(NSString *)pngPath width:(int)ptW height:(int)ptH dt:(float)dt time:(double)nowSec {
    if (!pngPath || ptW <= 0 || ptH <= 0) return NO;
    float savedW = _vpW, savedH = _vpH, savedScale = _scale;
    _vpW = (float)ptW;
    _vpH = (float)ptH;
    _scale = 2.0f;
    _frameId++;
    mf_frame_arena_swap(&_frameArena);

    int pxW = ptW * 2, pxH = ptH * 2;
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                  width:(NSUInteger)pxW
                                                                                 height:(NSUInteger)pxH
                                                                              mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    td.storageMode = MTLStorageModeShared;
    id<MTLTexture> rt = [_device newTextureWithDescriptor:td];
    if (!rt) { _vpW = savedW; _vpH = savedH; _scale = savedScale; return NO; }

    [self clearQueuedQuads];
    _sdfN = _ovSdfN = _lineN = _ovLineN = _partN = _ovPartN = 0;
    if (_delegate) [_delegate metalContext:self updateAndDrawWithDt:dt time:nowSec];

    dispatch_semaphore_wait(_inFlightSem, DISPATCH_TIME_FOREVER);
    id<MTLBuffer> instBuf = _instBuf[_bufSlot];
    _bufSlot = (_bufSlot + 1) % MF_MAX_INFLIGHT;
    NSUInteger bufOffset = 0;

    MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
    rpd.colorAttachments[0].texture = rt;
    rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
    rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
    rpd.colorAttachments[0].clearColor = MTLClearColorMake(_clearColor.x, _clearColor.y, _clearColor.z, _clearColor.w);

    id<MTLCommandBuffer> cb = [_queue commandBuffer];
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
    MfFrameUniforms fu = { simd_make_float2(_vpW, _vpH), _scale, (float)fmod(nowSec, 3600.0) };
    [self encodeLayerWithEnc:enc uniforms:&fu instBuf:instBuf bufOffset:&bufOffset sdf:_sdf sdfN:_sdfN lines:_lines lineN:_lineN parts:_parts partN:_partN quads:_quads quadN:_quadN];
    [self encodeLayerWithEnc:enc uniforms:&fu instBuf:instBuf bufOffset:&bufOffset sdf:_ovSdf sdfN:_ovSdfN lines:_ovLines lineN:_ovLineN parts:_ovParts partN:_ovPartN quads:_ovQuads quadN:_ovQuadN];
    [enc endEncoding];
    [self clearQueuedQuads];

    dispatch_semaphore_t sem = _inFlightSem;
    [cb addCompletedHandler:^(id<MTLCommandBuffer> _Nonnull unused) {
        (void)unused;
        dispatch_semaphore_signal(sem);
    }];
    [cb commit];
    [cb waitUntilCompleted];

    size_t bpr = (size_t)pxW * 4;
    uint8_t *raw = (uint8_t *)malloc((size_t)pxH * bpr);
    if (!raw) { _vpW = savedW; _vpH = savedH; _scale = savedScale; return NO; }
    [rt getBytes:raw bytesPerRow:bpr fromRegion:MTLRegionMake2D(0, 0, (NSUInteger)pxW, (NSUInteger)pxH) mipmapLevel:0];

    BOOL ok = NO;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef cg = CGBitmapContextCreate(raw, (size_t)pxW, (size_t)pxH, 8, bpr, cs,
                                            (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little));
    if (cg) {
        CGImageRef img = CGBitmapContextCreateImage(cg);
        if (img) {
            NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:img];
            NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
            if (png) ok = [png writeToFile:pngPath atomically:YES];
            CGImageRelease(img);
        }
        CGContextRelease(cg);
    }
    CGColorSpaceRelease(cs);
    free(raw);

    _vpW = savedW; _vpH = savedH; _scale = savedScale;
    return ok;
}

@end
