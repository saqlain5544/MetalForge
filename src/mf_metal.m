#import "mf_metal.h"
#import "mf_math.h"
#import "mf_utf8.h"
#import "mf_memory.h"
#import <QuartzCore/QuartzCore.h>
#import <CoreText/CoreText.h>
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include <stdatomic.h>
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
    simd_float4 hw_clip;
    uint8_t has_hw_clip;
    __strong id<MTLTexture> tex;
} MfQueuedQuad;

typedef struct {
    uint16_t start;
    uint16_t count;
    uint8_t  has_clip;
    simd_float4 clip;
} MfClipBatch;

typedef struct {
    uint64_t key;
    uint64_t last_frame;
    float pt_w, pt_h;
    __strong id<MTLTexture> tex;
    int16_t prev;
    int16_t next;
    uint8_t occupied;
} MfTextCacheEntry;

#define MF_MAX_SDF          2048
#define MF_MAX_OV_SDF        512
#define MF_MAX_LINES        1024
#define MF_MAX_OV_LINES      256
#define MF_MAX_QUADS        1024
#define MF_MAX_OV_QUADS      512
#define MF_MAX_PART_GPU      512
#define MF_MAX_CLIP_BATCHES  512
#define MF_TEXT_CACHE_CAP    384
#define MF_TEXT_HASH_SIZE   1024
#define MF_TEXT_HASH_MASK   (MF_TEXT_HASH_SIZE - 1u)
#define MF_TEXT_IDX_NONE    ((int16_t)-1)
#define MF_MAX_INFLIGHT        3

static inline NSUInteger mf_align256(NSUInteger n) {
    return (n + 255u) & ~(NSUInteger)255u;
}

static inline float mf_clamp01(float v) {
    return v < 0.0f ? 0.0f : (v > 1.0f ? 1.0f : v);
}

static inline uint32_t mf_text_hash_bucket(uint64_t key) {
    /* SplitMix64 avalanche finalizer for uniform power-of-2 bucket distribution */
    key ^= key >> 33;
    key *= 0xff51afd7ed558ccdULL;
    key ^= key >> 33;
    return (uint32_t)(key & (uint64_t)MF_TEXT_HASH_MASK);
}

static inline BOOL mf_float4_eq(simd_float4 a, simd_float4 b) {
    return (a.x == b.x && a.y == b.y && a.z == b.z && a.w == b.w);
}

static inline simd_float4 mf_rect_intersect(simd_float4 a, simd_float4 b) {
    float x0 = fmaxf(a.x, b.x);
    float y0 = fmaxf(a.y, b.y);
    float x1 = fminf(a.x + a.z, b.x + b.z);
    float y1 = fminf(a.y + a.w, b.y + b.w);
    if (x1 <= x0 || y1 <= y0) {
        return simd_make_float4(x0, y0, 0.0f, 0.0f);
    }
    return simd_make_float4(x0, y0, x1 - x0, y1 - y0);
}

static inline BOOL mf_aabb_outside_clip(float minX, float minY, float maxX, float maxY, simd_float4 c) {
    if (c.z <= 0.0f || c.w <= 0.0f) return YES;
    return (maxX <= c.x || minX >= (c.x + c.z) || maxY <= c.y || minY >= (c.y + c.w));
}

static inline BOOL mf_clip_batch_append(MfClipBatch *batches, int *batchN, int maxBatches,
                                        uint16_t idx, uint8_t hasClip, simd_float4 clip) {
    int n = *batchN;
    if (n > 0) {
        MfClipBatch *last = &batches[n - 1];
        if (last->has_clip == hasClip &&
            (!hasClip || mf_float4_eq(last->clip, clip)) &&
            (uint32_t)last->start + (uint32_t)last->count == (uint32_t)idx) {
            last->count++;
            return YES;
        }
    }
    if (n >= maxBatches) return NO;
    batches[n].start = idx;
    batches[n].count = 1;
    batches[n].has_clip = hasClip;
    batches[n].clip = clip;
    *batchN = n + 1;
    return YES;
}

static inline BOOL mf_scissor_eq(MTLScissorRect a, MTLScissorRect b) {
    return (a.x == b.x && a.y == b.y && a.width == b.width && a.height == b.height);
}

static inline MTLScissorRect mf_scissor_from_logical(simd_float4 clip,
                                                     float vpW, float vpH,
                                                     NSUInteger rtW, NSUInteger rtH,
                                                     BOOL *outEmpty) {
    if (rtW == 0 || rtH == 0 || vpW <= 0.0f || vpH <= 0.0f ||
        clip.z <= 0.0f || clip.w <= 0.0f) {
        if (outEmpty) *outEmpty = YES;
        return (MTLScissorRect){ 0, 0, 0, 0 };
    }
    double sx = (double)rtW / (double)vpW;
    double sy = (double)rtH / (double)vpH;
    double fx0 = floor((double)clip.x * sx);
    double fy0 = floor((double)clip.y * sy);
    double fx1 = ceil(((double)clip.x + (double)clip.z) * sx);
    double fy1 = ceil(((double)clip.y + (double)clip.w) * sy);

    if (fx0 < 0.0) fx0 = 0.0;
    if (fy0 < 0.0) fy0 = 0.0;
    if (fx1 > (double)rtW) fx1 = (double)rtW;
    if (fy1 > (double)rtH) fy1 = (double)rtH;

    if (fx1 <= fx0 || fy1 <= fy0) {
        if (outEmpty) *outEmpty = YES;
        return (MTLScissorRect){ 0, 0, 0, 0 };
    }
    NSUInteger x = (NSUInteger)fx0;
    NSUInteger y = (NSUInteger)fy0;
    NSUInteger w = (NSUInteger)(fx1 - fx0);
    NSUInteger h = (NSUInteger)(fy1 - fy0);
    if (x >= rtW || y >= rtH || w == 0 || h == 0) {
        if (outEmpty) *outEmpty = YES;
        return (MTLScissorRect){ 0, 0, 0, 0 };
    }
    if (x + w > rtW) w = rtW - x;
    if (y + h > rtH) h = rtH - y;
    if (outEmpty) *outEmpty = NO;
    return (MTLScissorRect){ x, y, w, h };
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

    /* Zero-malloc Hardware Scissor Clip Batch Descriptors */
    MfClipBatch        _sdfBatches[MF_MAX_CLIP_BATCHES];    int _sdfBatchN;
    MfClipBatch        _ovSdfBatches[MF_MAX_CLIP_BATCHES];  int _ovSdfBatchN;
    MfClipBatch        _lineBatches[MF_MAX_CLIP_BATCHES];   int _lineBatchN;
    MfClipBatch        _ovLineBatches[MF_MAX_CLIP_BATCHES]; int _ovLineBatchN;
    MfClipBatch        _partBatches[MF_MAX_CLIP_BATCHES];   int _partBatchN;
    MfClipBatch        _ovPartBatches[MF_MAX_CLIP_BATCHES]; int _ovPartBatchN;

    /* Nested Hardware Scissor Clipping Stack (logical top-left points) */
    simd_float4        _clipStack[MF_MAX_CLIP_STACK];
    int                _clipDepth;

    /* O(1) Open-Addressing Hash Table + Intrusive Doubly-Linked LRU Text Cache */
    MfTextCacheEntry   _textCache[MF_TEXT_CACHE_CAP];
    int16_t            _textHash[MF_TEXT_HASH_SIZE];
    int16_t            _textLruHead;
    int16_t            _textLruTail;
    int16_t            _textFreeHead;
    uint32_t           _textCacheCount;
    _Atomic uint64_t   _textCacheHits;
    _Atomic uint64_t   _textCacheMisses;
    _Atomic uint64_t   _textCacheEvictions;

    uint64_t           _frameId;
    MfFrameArena       _frameArena;

    /* Real Apple Silicon GPU & Pipeline Telemetry */
    _Atomic uint32_t   _lastGpuMsBits;
    uint32_t           _curCulledCount;
    MFMetalStats       _lastStats;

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

- (MFMetalStats)stats {
    MFMetalStats st = _lastStats;
    uint32_t gpuBits = atomic_load_explicit(&_lastGpuMsBits, memory_order_relaxed);
    float gpuMs = 0.0f;
    memcpy(&gpuMs, &gpuBits, sizeof(gpuMs));
    st.lastGpuMs          = gpuMs;
    st.textCacheHits      = atomic_load_explicit(&_textCacheHits, memory_order_relaxed);
    st.textCacheMisses    = atomic_load_explicit(&_textCacheMisses, memory_order_relaxed);
    st.textCacheEvictions = atomic_load_explicit(&_textCacheEvictions, memory_order_relaxed);
    st.textCacheUsed      = _textCacheCount;
    st.textCacheCap       = MF_TEXT_CACHE_CAP;
    st.frameArenaUsed     = mf_frame_arena_used(&_frameArena);
    st.frameArenaPeak     = mf_frame_arena_peak(&_frameArena);
    return st;
}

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

        /* Initialize O(1) CoreText open-addressing hash index & intrusive LRU / free list */
        for (uint32_t i = 0; i < MF_TEXT_HASH_SIZE; i++) {
            _textHash[i] = MF_TEXT_IDX_NONE;
        }
        for (int i = 0; i < MF_TEXT_CACHE_CAP; i++) {
            _textCache[i].key = 0;
            _textCache[i].last_frame = 0;
            _textCache[i].pt_w = 0.0f;
            _textCache[i].pt_h = 0.0f;
            _textCache[i].prev = MF_TEXT_IDX_NONE;
            _textCache[i].next = (i + 1 < MF_TEXT_CACHE_CAP) ? (int16_t)(i + 1) : MF_TEXT_IDX_NONE;
            _textCache[i].occupied = 0;
        }
        _textLruHead = MF_TEXT_IDX_NONE;
        _textLruTail = MF_TEXT_IDX_NONE;
        _textFreeHead = 0;
        _textCacheCount = 0;
        atomic_init(&_textCacheHits, 0);
        atomic_init(&_textCacheMisses, 0);
        atomic_init(&_textCacheEvictions, 0);
        atomic_init(&_lastGpuMsBits, 0);
        memset(&_lastStats, 0, sizeof(_lastStats));
        _lastStats.textCacheCap = MF_TEXT_CACHE_CAP;
        _clipDepth = 0;
        _curCulledCount = 0;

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
 * Hardware Metal Scissor Clipping Stack (Zero Heap Allocations)
 * ========================================================================= */
- (void)pushClipRect:(simd_float4)rect {
    simd_float4 parent = (_clipDepth > 0)
        ? _clipStack[_clipDepth <= MF_MAX_CLIP_STACK ? (_clipDepth - 1) : (MF_MAX_CLIP_STACK - 1)]
        : simd_make_float4(0.0f, 0.0f, _vpW, _vpH);
    simd_float4 clipped = mf_rect_intersect(parent, rect);
    if (_clipDepth < MF_MAX_CLIP_STACK) {
        _clipStack[_clipDepth] = clipped;
    }
    _clipDepth++;
}

- (void)popClipRect {
    if (_clipDepth > 0) _clipDepth--;
}

- (simd_float4)currentClipRect {
    if (_clipDepth > 0) {
        return _clipStack[_clipDepth <= MF_MAX_CLIP_STACK ? (_clipDepth - 1) : (MF_MAX_CLIP_STACK - 1)];
    }
    return simd_make_float4(0.0f, 0.0f, _vpW, _vpH);
}

/* =========================================================================
 * O(1) CoreText Hash Table + Intrusive Doubly-Linked LRU Helpers
 * ========================================================================= */
- (int16_t)_textHashFind:(uint64_t)key {
    uint32_t pos = mf_text_hash_bucket(key);
    while (_textHash[pos] != MF_TEXT_IDX_NONE) {
        int16_t slot = _textHash[pos];
        if (_textCache[slot].occupied && _textCache[slot].key == key) {
            return slot;
        }
        pos = (pos + 1u) & MF_TEXT_HASH_MASK;
    }
    return MF_TEXT_IDX_NONE;
}

- (void)_textHashInsert:(uint64_t)key slot:(int16_t)slot {
    uint32_t pos = mf_text_hash_bucket(key);
    while (_textHash[pos] != MF_TEXT_IDX_NONE) {
        pos = (pos + 1u) & MF_TEXT_HASH_MASK;
    }
    _textHash[pos] = slot;
}

- (void)_textHashDelete:(uint64_t)key slot:(int16_t)slot {
    /* Tombstone-free in-place backward-shift deletion (Knuth Algorithm R) */
    uint32_t pos = mf_text_hash_bucket(key);
    while (_textHash[pos] != MF_TEXT_IDX_NONE) {
        if (_textHash[pos] == slot) break;
        pos = (pos + 1u) & MF_TEXT_HASH_MASK;
    }
    if (_textHash[pos] != slot) return;

    uint32_t hole = pos;
    uint32_t cur = (hole + 1u) & MF_TEXT_HASH_MASK;
    while (_textHash[cur] != MF_TEXT_IDX_NONE) {
        int16_t curSlot = _textHash[cur];
        uint32_t ideal = mf_text_hash_bucket(_textCache[curSlot].key);
        uint32_t distCur  = (cur  - ideal) & MF_TEXT_HASH_MASK;
        uint32_t distHole = (hole - ideal) & MF_TEXT_HASH_MASK;
        if (distHole < distCur) {
            _textHash[hole] = curSlot;
            hole = cur;
        }
        cur = (cur + 1u) & MF_TEXT_HASH_MASK;
    }
    _textHash[hole] = MF_TEXT_IDX_NONE;
}

- (void)_textLruRemove:(int16_t)slot {
    int16_t p = _textCache[slot].prev;
    int16_t n = _textCache[slot].next;
    if (p != MF_TEXT_IDX_NONE) _textCache[p].next = n;
    else _textLruHead = n;
    if (n != MF_TEXT_IDX_NONE) _textCache[n].prev = p;
    else _textLruTail = p;
    _textCache[slot].prev = MF_TEXT_IDX_NONE;
    _textCache[slot].next = MF_TEXT_IDX_NONE;
}

- (void)_textLruPushFront:(int16_t)slot {
    _textCache[slot].prev = MF_TEXT_IDX_NONE;
    _textCache[slot].next = _textLruHead;
    if (_textLruHead != MF_TEXT_IDX_NONE) _textCache[_textLruHead].prev = slot;
    else _textLruTail = slot;
    _textLruHead = slot;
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

    int16_t hitSlot = [self _textHashFind:h];
    if (hitSlot != MF_TEXT_IDX_NONE) {
        atomic_fetch_add_explicit(&_textCacheHits, 1, memory_order_relaxed);
        _textCache[hitSlot].last_frame = _frameId;
        if (hitSlot != _textLruHead) {
            [self _textLruRemove:hitSlot];
            [self _textLruPushFront:hitSlot];
        }
        return &_textCache[hitSlot];
    }
    atomic_fetch_add_explicit(&_textCacheMisses, 1, memory_order_relaxed);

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

    int16_t slot = MF_TEXT_IDX_NONE;
    if (_textFreeHead != MF_TEXT_IDX_NONE) {
        slot = _textFreeHead;
        _textFreeHead = _textCache[slot].next;
        _textCacheCount++;
    } else {
        /* O(1) LRU tail eviction + tombstone-free backward-shift hash removal */
        slot = _textLruTail;
        [self _textLruRemove:slot];
        [self _textHashDelete:_textCache[slot].key slot:slot];
        _textCache[slot].tex = nil;
        atomic_fetch_add_explicit(&_textCacheEvictions, 1, memory_order_relaxed);
    }

    MfTextCacheEntry *e = &_textCache[slot];
    e->key = h;
    e->last_frame = _frameId;
    e->pt_w = ptW;
    e->pt_h = ptH;
    e->tex = tex;
    e->prev = MF_TEXT_IDX_NONE;
    e->next = MF_TEXT_IDX_NONE;
    e->occupied = 1;
    [self _textHashInsert:h slot:slot];
    [self _textLruPushFront:slot];
    return e;
}

/* =========================================================================
 * GPU Primitive Queueing API (with CPU Frustum/Clip Culling + Scissor Batches)
 * ========================================================================= */
- (void)drawRect:(simd_float4)rect style:(MfRectStyle)st clip:(simd_float4)clip overlay:(BOOL)ov {
    simd_float4 cullRect = [self currentClipRect];
    if (clip.z > 0.0f && clip.w > 0.0f) {
        cullRect = mf_rect_intersect(cullRect, clip);
    }
    float softness = st.softness > 0.0f ? st.softness : 0.8f;
    float pad = fmaxf(2.5f, softness * 2.5f + 3.0f);
    if (st.mode == MF_MAT_SHADOW)     pad = fmaxf(pad, st.extra.x * 2.2f + 8.0f);
    if (st.mode == MF_MAT_HALO_PULSE) pad = fmaxf(pad, 14.0f);
    if (mf_aabb_outside_clip(rect.x - pad, rect.y - pad,
                             rect.x + rect.z + pad, rect.y + rect.w + pad, cullRect)) {
        _curCulledCount++;
        return;
    }

    uint8_t hasClip = (_clipDepth > 0) ? 1 : 0;
    simd_float4 hwClip = hasClip ? [self currentClipRect] : simd_make_float4(0, 0, 0, 0);
    MfSdfInstance inst = {
        rect, st.fill, st.secondary, st.border,
        simd_make_float4(st.radius, st.border_width, softness, (float)st.mode),
        st.extra, clip
    };
    if (ov) {
        if (_ovSdfN < MF_MAX_OV_SDF &&
            mf_clip_batch_append(_ovSdfBatches, &_ovSdfBatchN, MF_MAX_CLIP_BATCHES, (uint16_t)_ovSdfN, hasClip, hwClip)) {
            _ovSdf[_ovSdfN++] = inst;
        }
    } else {
        if (_sdfN < MF_MAX_SDF &&
            mf_clip_batch_append(_sdfBatches, &_sdfBatchN, MF_MAX_CLIP_BATCHES, (uint16_t)_sdfN, hasClip, hwClip)) {
            _sdf[_sdfN++] = inst;
        }
    }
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
    simd_float4 cullRect = [self currentClipRect];
    float pad = thick * 0.5f + 1.6f;
    if (mf_aabb_outside_clip(fminf(p0.x, p1.x) - pad, fminf(p0.y, p1.y) - pad,
                             fmaxf(p0.x, p1.x) + pad, fmaxf(p0.y, p1.y) + pad, cullRect)) {
        _curCulledCount++;
        return;
    }

    uint8_t hasClip = (_clipDepth > 0) ? 1 : 0;
    simd_float4 hwClip = hasClip ? cullRect : simd_make_float4(0, 0, 0, 0);
    MfLineInstance ln = { simd_make_float4(p0.x, p0.y, p1.x, p1.y), color, thick, dashPeriod, 0.0f, flowSpeed };
    if (ov) {
        if (_ovLineN < MF_MAX_OV_LINES &&
            mf_clip_batch_append(_ovLineBatches, &_ovLineBatchN, MF_MAX_CLIP_BATCHES, (uint16_t)_ovLineN, hasClip, hwClip)) {
            _ovLines[_ovLineN++] = ln;
        }
    } else {
        if (_lineN < MF_MAX_LINES &&
            mf_clip_batch_append(_lineBatches, &_lineBatchN, MF_MAX_CLIP_BATCHES, (uint16_t)_lineN, hasClip, hwClip)) {
            _lines[_lineN++] = ln;
        }
    }
}

- (void)drawQuadBezierP0:(simd_float2)p0 p1:(simd_float2)p1 p2:(simd_float2)p2
                   color:(simd_float4)color thickness:(float)thick segments:(int)segs
                  dashed:(float)dashPeriod flowSpeed:(float)flowSpeed overlay:(BOOL)ov {
    if (segs < 4) segs = 4;
    if (segs > 64) segs = 64;
    simd_float4 cullRect = [self currentClipRect];
    float pad = thick * 0.5f + 1.6f;
    /* Quick convex-hull AABB reject before tessellating segments */
    float hullMinX = fminf(p0.x, fminf(p1.x, p2.x)) - pad;
    float hullMaxX = fmaxf(p0.x, fmaxf(p1.x, p2.x)) + pad;
    float hullMinY = fminf(p0.y, fminf(p1.y, p2.y)) - pad;
    float hullMaxY = fmaxf(p0.y, fmaxf(p1.y, p2.y)) + pad;
    if (mf_aabb_outside_clip(hullMinX, hullMinY, hullMaxX, hullMaxY, cullRect)) {
        _curCulledCount += (uint32_t)segs;
        return;
    }

    uint8_t hasClip = (_clipDepth > 0) ? 1 : 0;
    simd_float4 hwClip = hasClip ? cullRect : simd_make_float4(0, 0, 0, 0);
    simd_float2 prev = p0;
    float accum = 0.0f;
    for (int i = 1; i <= segs; i++) {
        float t = (float)i / (float)segs;
        float mt = 1.0f - t;
        simd_float2 pt = mt * mt * p0 + 2.0f * mt * t * p1 + t * t * p2;
        if (mf_aabb_outside_clip(fminf(prev.x, pt.x) - pad, fminf(prev.y, pt.y) - pad,
                                 fmaxf(prev.x, pt.x) + pad, fmaxf(prev.y, pt.y) + pad, cullRect)) {
            _curCulledCount++;
        } else {
            MfLineInstance ln = { simd_make_float4(prev.x, prev.y, pt.x, pt.y), color, thick, dashPeriod, accum, flowSpeed };
            if (ov) {
                if (_ovLineN < MF_MAX_OV_LINES &&
                    mf_clip_batch_append(_ovLineBatches, &_ovLineBatchN, MF_MAX_CLIP_BATCHES, (uint16_t)_ovLineN, hasClip, hwClip)) {
                    _ovLines[_ovLineN++] = ln;
                }
            } else {
                if (_lineN < MF_MAX_LINES &&
                    mf_clip_batch_append(_lineBatches, &_lineBatchN, MF_MAX_CLIP_BATCHES, (uint16_t)_lineN, hasClip, hwClip)) {
                    _lines[_lineN++] = ln;
                }
            }
        }
        accum += simd_length(pt - prev);
        prev = pt;
    }
}

- (void)drawRipplePool:(const MfRipplePool *)pool overlay:(BOOL)ov {
    if (!pool) return;
    simd_float4 cullRect = [self currentClipRect];
    uint8_t hasClip = (_clipDepth > 0) ? 1 : 0;
    simd_float4 hwClip = hasClip ? cullRect : simd_make_float4(0, 0, 0, 0);
    for (int i = 0; i < MF_MAX_RIPPLES; i++) {
        const MfRipple *rp = &pool->items[i];
        if (!rp->active) continue;
        float r = fmaxf(1.0f, rp->radius);
        float pad = fmaxf(r * 1.25f + 1.0f, r + 2.2f * 0.5f + 2.0f);
        if (mf_aabb_outside_clip(rp->x - pad, rp->y - pad, rp->x + pad, rp->y + pad, cullRect)) {
            _curCulledCount++;
            continue;
        }
        float t = rp->age / fmaxf(rp->duration, 0.01f);
        float alpha = rp->a * (1.0f - t) * (1.0f - t);
        MfParticleInstance inst = {
            simd_make_float4(rp->x, rp->y, rp->radius, 2.2f),
            simd_make_float4(rp->r, rp->g, rp->b, alpha)
        };
        if (ov) {
            if (_ovPartN < MF_MAX_PART_GPU &&
                mf_clip_batch_append(_ovPartBatches, &_ovPartBatchN, MF_MAX_CLIP_BATCHES, (uint16_t)_ovPartN, hasClip, hwClip)) {
                _ovParts[_ovPartN++] = inst;
            }
        } else {
            if (_partN < MF_MAX_PART_GPU &&
                mf_clip_batch_append(_partBatches, &_partBatchN, MF_MAX_CLIP_BATCHES, (uint16_t)_partN, hasClip, hwClip)) {
                _parts[_partN++] = inst;
            }
        }
    }
}

- (void)drawParticlePool:(const MfParticlePool *)pool overlay:(BOOL)ov {
    if (!pool) return;
    simd_float4 cullRect = [self currentClipRect];
    uint8_t hasClip = (_clipDepth > 0) ? 1 : 0;
    simd_float4 hwClip = hasClip ? cullRect : simd_make_float4(0, 0, 0, 0);
    for (int i = 0; i < MF_MAX_PARTICLES; i++) {
        const MfParticle *p = &pool->items[i];
        if (!p->active) continue;
        float r = fmaxf(1.0f, p->size);
        float pad = fmaxf(r * 1.25f + 1.0f, r + 2.0f);
        if (mf_aabb_outside_clip(p->x - pad, p->y - pad, p->x + pad, p->y + pad, cullRect)) {
            _curCulledCount++;
            continue;
        }
        MfParticleInstance inst = {
            simd_make_float4(p->x, p->y, p->size, 0.0f),
            simd_make_float4(p->r, p->g, p->b, p->a)
        };
        if (ov) {
            if (_ovPartN < MF_MAX_PART_GPU &&
                mf_clip_batch_append(_ovPartBatches, &_ovPartBatchN, MF_MAX_CLIP_BATCHES, (uint16_t)_ovPartN, hasClip, hwClip)) {
                _ovParts[_ovPartN++] = inst;
            }
        } else {
            if (_partN < MF_MAX_PART_GPU &&
                mf_clip_batch_append(_partBatches, &_partBatchN, MF_MAX_CLIP_BATCHES, (uint16_t)_partN, hasClip, hwClip)) {
                _parts[_partN++] = inst;
            }
        }
    }
}

- (void)drawText:(const char *)utf8 x:(float)x y:(float)y align:(MfTextAlign)align
            font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold color:(simd_float4)color
           alpha:(float)alpha clip:(simd_float4)clip overlay:(BOOL)ov {
    if (!utf8 || !*utf8) return;
    simd_float4 cullRect = [self currentClipRect];
    if (fabsf(clip.z) > 0.5f && clip.w > 0.0f) {
        simd_float4 explicitClip = simd_make_float4(clip.x, clip.y, fabsf(clip.z), clip.w);
        cullRect = mf_rect_intersect(cullRect, explicitClip);
    }
    if (cullRect.z <= 0.0f || cullRect.w <= 0.0f) {
        _curCulledCount++;
        return;
    }
    /* Conservative Y-band pre-cull avoids baking CoreText textures for offscreen scroll rows */
    float yMargin = fmaxf(sz * 3.0f + 16.0f, 32.0f);
    if (y + yMargin <= cullRect.y || y - yMargin >= (cullRect.y + cullRect.w)) {
        _curCulledCount++;
        return;
    }

    MfTextCacheEntry *e = [self getOrBakeText:utf8 font:fk size:sz bold:bold color:color];
    if (!e || !e->tex) return;
    float dx = x;
    if (align == MF_ALIGN_CENTER) dx = x - e->pt_w * 0.5f;
    else if (align == MF_ALIGN_RIGHT) dx = x - e->pt_w;
    float dy = y - e->pt_h * 0.5f;
    if (mf_aabb_outside_clip(dx, dy, dx + e->pt_w, dy + e->pt_h, cullRect)) {
        _curCulledCount++;
        return;
    }

    uint8_t hasClip = (_clipDepth > 0) ? 1 : 0;
    simd_float4 hwClip = hasClip ? [self currentClipRect] : simd_make_float4(0, 0, 0, 0);
    MfQuadUniforms q = {
        simd_make_float4(dx, dy, e->pt_w, e->pt_h),
        simd_make_float4(0, 0, 1, 1),
        simd_make_float4(1, 1, 1, alpha),
        clip
    };
    if (ov) {
        if (_ovQuadN < MF_MAX_OV_QUADS) {
            _ovQuads[_ovQuadN++] = (MfQueuedQuad){ q, hwClip, hasClip, e->tex };
        }
    } else {
        if (_quadN < MF_MAX_QUADS) {
            _quads[_quadN++] = (MfQueuedQuad){ q, hwClip, hasClip, e->tex };
        }
    }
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

- (void)resetFrameQueues {
    [self clearQueuedQuads];
    _sdfN = _ovSdfN = _lineN = _ovLineN = _partN = _ovPartN = 0;
    _sdfBatchN = _ovSdfBatchN = _lineBatchN = _ovLineBatchN = _partBatchN = _ovPartBatchN = 0;
    _clipDepth = 0;
    _curCulledCount = 0;
}

/* =========================================================================
 * Render Pass Encoding (Base Layer -> Overlay Layer)
 * Uses triple-buffered shared MTLBuffer for instances + hardware scissor batches
 * ========================================================================= */
- (void)encodeInstancedBatchesWithEnc:(id<MTLRenderCommandEncoder>)enc
                              batches:(const MfClipBatch *)batches
                               batchN:(int)batchN
                          fullScissor:(MTLScissorRect)fullScissor
                           curScissor:(MTLScissorRect *)curScissor
                                  rtW:(NSUInteger)rtW
                                  rtH:(NSUInteger)rtH
                            drawCalls:(uint32_t *)drawCalls {
    for (int i = 0; i < batchN; i++) {
        const MfClipBatch *b = &batches[i];
        if (b->count == 0) continue;
        MTLScissorRect target = fullScissor;
        if (b->has_clip) {
            BOOL empty = NO;
            target = mf_scissor_from_logical(b->clip, _vpW, _vpH, rtW, rtH, &empty);
            if (empty) continue;
        }
        if (!mf_scissor_eq(*curScissor, target)) {
            [enc setScissorRect:target];
            *curScissor = target;
        }
        [enc drawPrimitives:MTLPrimitiveTypeTriangle
                vertexStart:0
                vertexCount:6
              instanceCount:(NSUInteger)b->count
               baseInstance:(NSUInteger)b->start];
        (*drawCalls)++;
    }
}

- (void)encodeLayerWithEnc:(id<MTLRenderCommandEncoder>)enc
                  uniforms:(const MfFrameUniforms *)fu
                   instBuf:(id<MTLBuffer>)instBuf
                 bufOffset:(NSUInteger *)bufOffset
                       rtW:(NSUInteger)rtW
                       rtH:(NSUInteger)rtH
               fullScissor:(MTLScissorRect)fullScissor
                curScissor:(MTLScissorRect *)curScissor
                 drawCalls:(uint32_t *)drawCalls
                       sdf:(const MfSdfInstance *)sdf sdfN:(int)sdfN
                sdfBatches:(const MfClipBatch *)sdfB sdfBatchN:(int)sdfBN
                     lines:(const MfLineInstance *)lines lineN:(int)lineN
               lineBatches:(const MfClipBatch *)lineB lineBatchN:(int)lineBN
                     parts:(const MfParticleInstance *)parts partN:(int)partN
               partBatches:(const MfClipBatch *)partB partBatchN:(int)partBN
                     quads:(const MfQueuedQuad *)quads quadN:(int)quadN {
    uint8_t *dst = (uint8_t *)instBuf.contents;
    if (sdfN > 0 && sdfBN > 0 && _sdfPipe && dst) {
        NSUInteger bytes = (NSUInteger)sdfN * sizeof(MfSdfInstance);
        NSUInteger off = *bufOffset;
        if (off + bytes <= _instBufSize) {
            memcpy(dst + off, sdf, bytes);
            [enc setRenderPipelineState:_sdfPipe];
            [enc setVertexBytes:fu length:sizeof(*fu) atIndex:0];
            [enc setVertexBuffer:instBuf offset:off atIndex:1];
            [self encodeInstancedBatchesWithEnc:enc batches:sdfB batchN:sdfBN
                                    fullScissor:fullScissor curScissor:curScissor
                                            rtW:rtW rtH:rtH drawCalls:drawCalls];
            *bufOffset = off + mf_align256(bytes);
        }
    }
    if (lineN > 0 && lineBN > 0 && _linePipe && dst) {
        NSUInteger bytes = (NSUInteger)lineN * sizeof(MfLineInstance);
        NSUInteger off = *bufOffset;
        if (off + bytes <= _instBufSize) {
            memcpy(dst + off, lines, bytes);
            [enc setRenderPipelineState:_linePipe];
            [enc setVertexBytes:fu length:sizeof(*fu) atIndex:0];
            [enc setVertexBuffer:instBuf offset:off atIndex:1];
            [self encodeInstancedBatchesWithEnc:enc batches:lineB batchN:lineBN
                                    fullScissor:fullScissor curScissor:curScissor
                                            rtW:rtW rtH:rtH drawCalls:drawCalls];
            *bufOffset = off + mf_align256(bytes);
        }
    }
    if (partN > 0 && partBN > 0 && _particlePipe && dst) {
        NSUInteger bytes = (NSUInteger)partN * sizeof(MfParticleInstance);
        NSUInteger off = *bufOffset;
        if (off + bytes <= _instBufSize) {
            memcpy(dst + off, parts, bytes);
            [enc setRenderPipelineState:_particlePipe];
            [enc setVertexBytes:fu length:sizeof(*fu) atIndex:0];
            [enc setVertexBuffer:instBuf offset:off atIndex:1];
            [self encodeInstancedBatchesWithEnc:enc batches:partB batchN:partBN
                                    fullScissor:fullScissor curScissor:curScissor
                                            rtW:rtW rtH:rtH drawCalls:drawCalls];
            *bufOffset = off + mf_align256(bytes);
        }
    }
    if (quadN > 0 && _quadPipe) {
        [enc setRenderPipelineState:_quadPipe];
        [enc setVertexBytes:fu length:sizeof(*fu) atIndex:0];
        for (int i = 0; i < quadN; i++) {
            if (!quads[i].tex) continue;
            MTLScissorRect target = fullScissor;
            if (quads[i].has_hw_clip) {
                BOOL empty = NO;
                target = mf_scissor_from_logical(quads[i].hw_clip, _vpW, _vpH, rtW, rtH, &empty);
                if (empty) continue;
            }
            if (!mf_scissor_eq(*curScissor, target)) {
                [enc setScissorRect:target];
                *curScissor = target;
            }
            [enc setVertexBytes:&quads[i].q length:sizeof(MfQuadUniforms) atIndex:1];
            [enc setFragmentTexture:quads[i].tex atIndex:0];
            [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
            (*drawCalls)++;
        }
    }
}

- (void)snapshotFrameStatsWithEncodeMs:(float)encodeMs drawCalls:(uint32_t)drawCalls {
    _lastStats.lastCpuEncodeMs = encodeMs;
    _lastStats.sdfCount        = (uint32_t)_sdfN;
    _lastStats.overlaySdfCount = (uint32_t)_ovSdfN;
    _lastStats.lineCount       = (uint32_t)(_lineN + _ovLineN);
    _lastStats.particleCount   = (uint32_t)(_partN + _ovPartN);
    _lastStats.textQuadCount   = (uint32_t)(_quadN + _ovQuadN);
    _lastStats.drawCalls       = drawCalls;
    _lastStats.culledCount     = _curCulledCount;
    _lastStats.textCacheUsed   = _textCacheCount;
    _lastStats.textCacheCap    = MF_TEXT_CACHE_CAP;
    _lastStats.frameArenaUsed  = mf_frame_arena_used(&_frameArena);
    _lastStats.frameArenaPeak  = mf_frame_arena_peak(&_frameArena);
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

    [self resetFrameQueues];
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

    id<MTLTexture> colorTex = rpd.colorAttachments[0].texture;
    NSUInteger rtW = colorTex ? colorTex.width  : (NSUInteger)MAX(1.0f, roundf(_vpW * _scale));
    NSUInteger rtH = colorTex ? colorTex.height : (NSUInteger)MAX(1.0f, roundf(_vpH * _scale));
    MTLScissorRect fullScissor = { 0, 0, rtW, rtH };
    MTLScissorRect curScissor = fullScissor;
    uint32_t drawCalls = 0;

    dispatch_semaphore_wait(_inFlightSem, DISPATCH_TIME_FOREVER);
    double encodeStart = CACurrentMediaTime();
    id<MTLBuffer> instBuf = _instBuf[_bufSlot];
    _bufSlot = (_bufSlot + 1) % MF_MAX_INFLIGHT;
    NSUInteger bufOffset = 0;

    rpd.colorAttachments[0].clearColor = MTLClearColorMake(_clearColor.x, _clearColor.y, _clearColor.z, _clearColor.w);
    id<MTLCommandBuffer> cb = [_queue commandBuffer];
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];

    MfFrameUniforms fu = { simd_make_float2(_vpW, _vpH), _scale, (float)fmod(now, 3600.0) };
    [self encodeLayerWithEnc:enc uniforms:&fu instBuf:instBuf bufOffset:&bufOffset
                         rtW:rtW rtH:rtH fullScissor:fullScissor curScissor:&curScissor drawCalls:&drawCalls
                         sdf:_sdf sdfN:_sdfN sdfBatches:_sdfBatches sdfBatchN:_sdfBatchN
                       lines:_lines lineN:_lineN lineBatches:_lineBatches lineBatchN:_lineBatchN
                       parts:_parts partN:_partN partBatches:_partBatches partBatchN:_partBatchN
                       quads:_quads quadN:_quadN];
    [self encodeLayerWithEnc:enc uniforms:&fu instBuf:instBuf bufOffset:&bufOffset
                         rtW:rtW rtH:rtH fullScissor:fullScissor curScissor:&curScissor drawCalls:&drawCalls
                         sdf:_ovSdf sdfN:_ovSdfN sdfBatches:_ovSdfBatches sdfBatchN:_ovSdfBatchN
                       lines:_ovLines lineN:_ovLineN lineBatches:_ovLineBatches lineBatchN:_ovLineBatchN
                       parts:_ovParts partN:_ovPartN partBatches:_ovPartBatches partBatchN:_ovPartBatchN
                       quads:_ovQuads quadN:_ovQuadN];

    [enc endEncoding];
    float encodeMs = (float)((CACurrentMediaTime() - encodeStart) * 1000.0);
    [self snapshotFrameStatsWithEncodeMs:encodeMs drawCalls:drawCalls];
    [self clearQueuedQuads];

    dispatch_semaphore_t sem = _inFlightSem;
    _Atomic uint32_t *gpuMsBitsPtr = &_lastGpuMsBits;
    [cb addCompletedHandler:^(id<MTLCommandBuffer> _Nonnull completed) {
        double gpuStart = completed.GPUStartTime;
        double gpuEnd = completed.GPUEndTime;
        if (gpuEnd > gpuStart && gpuStart > 0.0) {
            float ms = (float)((gpuEnd - gpuStart) * 1000.0);
            uint32_t bits = 0;
            memcpy(&bits, &ms, sizeof(bits));
            atomic_store_explicit(gpuMsBitsPtr, bits, memory_order_relaxed);
        }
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
    int savedClipDepth = _clipDepth;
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
    if (!rt) { _vpW = savedW; _vpH = savedH; _scale = savedScale; _clipDepth = savedClipDepth; return NO; }

    [self resetFrameQueues];
    if (_delegate) [_delegate metalContext:self updateAndDrawWithDt:dt time:nowSec];

    NSUInteger rtW = rt.width;
    NSUInteger rtH = rt.height;
    MTLScissorRect fullScissor = { 0, 0, rtW, rtH };
    MTLScissorRect curScissor = fullScissor;
    uint32_t drawCalls = 0;

    dispatch_semaphore_wait(_inFlightSem, DISPATCH_TIME_FOREVER);
    double encodeStart = CACurrentMediaTime();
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
    [self encodeLayerWithEnc:enc uniforms:&fu instBuf:instBuf bufOffset:&bufOffset
                         rtW:rtW rtH:rtH fullScissor:fullScissor curScissor:&curScissor drawCalls:&drawCalls
                         sdf:_sdf sdfN:_sdfN sdfBatches:_sdfBatches sdfBatchN:_sdfBatchN
                       lines:_lines lineN:_lineN lineBatches:_lineBatches lineBatchN:_lineBatchN
                       parts:_parts partN:_partN partBatches:_partBatches partBatchN:_partBatchN
                       quads:_quads quadN:_quadN];
    [self encodeLayerWithEnc:enc uniforms:&fu instBuf:instBuf bufOffset:&bufOffset
                         rtW:rtW rtH:rtH fullScissor:fullScissor curScissor:&curScissor drawCalls:&drawCalls
                         sdf:_ovSdf sdfN:_ovSdfN sdfBatches:_ovSdfBatches sdfBatchN:_ovSdfBatchN
                       lines:_ovLines lineN:_ovLineN lineBatches:_ovLineBatches lineBatchN:_ovLineBatchN
                       parts:_ovParts partN:_ovPartN partBatches:_ovPartBatches partBatchN:_ovPartBatchN
                       quads:_ovQuads quadN:_ovQuadN];
    [enc endEncoding];
    float encodeMs = (float)((CACurrentMediaTime() - encodeStart) * 1000.0);
    [self snapshotFrameStatsWithEncodeMs:encodeMs drawCalls:drawCalls];
    [self clearQueuedQuads];

    dispatch_semaphore_t sem = _inFlightSem;
    _Atomic uint32_t *gpuMsBitsPtr = &_lastGpuMsBits;
    [cb addCompletedHandler:^(id<MTLCommandBuffer> _Nonnull completed) {
        double gpuStart = completed.GPUStartTime;
        double gpuEnd = completed.GPUEndTime;
        if (gpuEnd > gpuStart && gpuStart > 0.0) {
            float ms = (float)((gpuEnd - gpuStart) * 1000.0);
            uint32_t bits = 0;
            memcpy(&bits, &ms, sizeof(bits));
            atomic_store_explicit(gpuMsBitsPtr, bits, memory_order_relaxed);
        }
        dispatch_semaphore_signal(sem);
    }];
    [cb commit];
    [cb waitUntilCompleted];

    size_t bpr = (size_t)pxW * 4;
    uint8_t *raw = (uint8_t *)malloc((size_t)pxH * bpr);
    if (!raw) { _vpW = savedW; _vpH = savedH; _scale = savedScale; _clipDepth = savedClipDepth; return NO; }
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

    _vpW = savedW; _vpH = savedH; _scale = savedScale; _clipDepth = savedClipDepth;
    return ok;
}

@end

MFMetalStats mf_metal_get_stats(MFMetalContext *ctx) {
    if (!ctx) {
        MFMetalStats zero;
        memset(&zero, 0, sizeof(zero));
        return zero;
    }
    return [ctx stats];
}
