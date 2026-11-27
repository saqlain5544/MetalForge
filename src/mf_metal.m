#import "mf_metal.h"
#import "mf_math.h"
#import "mf_utf8.h"
#import "mf_simd.h"
#import "mf_memory.h"
#import <QuartzCore/QuartzCore.h>
#import <CoreText/CoreText.h>
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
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
    simd_float2 texel_size;
    float offset;
    float _pad;
} MfKawaseUniforms;

typedef struct {
    simd_float4 rect;
    simd_float4 fill_color;
    simd_float4 secondary_color;
    simd_float4 border_color;
    simd_float4 params;
    simd_float4 extra;
    simd_float4 clip_rect;
    simd_float4 rclip_rect;
    simd_float4 rclip_params;
} MfSdfInstance;

typedef struct {
    simd_float4 rect;
    simd_float4 uv_rect;
    simd_float4 tint;
    simd_float4 clip_rect;
    simd_float4 rclip_rect;
    simd_float4 rclip_params;
} MfQuadUniforms;

typedef struct {
    simd_float4 pos_size;
    simd_float4 uv_rect;
    simd_float4 color;
    simd_float4 clip_rect;
    simd_float4 rclip_rect;
    simd_float4 rclip_params;
} MfGlyphInstance;

typedef struct {
    simd_float4 pts;
    simd_float4 color;
    float thickness;
    float dashed;
    float dash_offset;
    float flow_speed;
    simd_float4 rclip_rect;
    simd_float4 rclip_params;
} MfLineInstance;

typedef struct {
    simd_float4 pos_size;
    simd_float4 color;
    simd_float4 rclip_rect;
    simd_float4 rclip_params;
} MfParticleInstance;

typedef struct {
    simd_float4 rclip_rect;
    simd_float4 rclip_params;
} MfVecClipUniforms;

_Static_assert(sizeof(MfVecVertex) == 32, "MfVecVertex must be 32 bytes for C/MSL ABI");
_Static_assert(sizeof(MfPointerSample) == 16, "MfPointerSample must be 16 bytes");
_Static_assert(sizeof(MfCssBoxUniforms) == 576, "MfCssBoxUniforms must be 576 bytes for C/MSL ABI");
_Static_assert(sizeof(MfCssImageUniforms) == 288, "MfCssImageUniforms must be 288 bytes for C/MSL ABI");

#define MF_MAX_GPU_IMAGES 256
#define MF_MAX_CSS_CMDS   2048

typedef struct {
    __strong id<MTLTexture> tex;
    float    width;
    float    height;
    uint8_t  used;
} MfGpuImageSlot;

typedef enum {
    MF_CSS_CMD_BOX      = 0,
    MF_CSS_CMD_IMAGE    = 1,
    MF_CSS_CMD_BACKDROP = 2
} MfCssCmdKind;

typedef struct {
    uint8_t     kind;
    uint8_t     blend_mode; /* 0=normal, 1=multiply, 2=screen, 3=plus_lighter */
    uint8_t     has_hw_clip;
    uint8_t     _pad;
    uint32_t    data_idx;
    simd_float4 hw_clip;
    __strong id<MTLTexture> tex;
} MfCssDrawCmd;

typedef struct {
    MfQuadUniforms q;
    simd_float4 hw_clip;
    uint8_t has_hw_clip;
    __strong id<MTLTexture> tex;
} MfQueuedQuad;

typedef struct {
    uint32_t start;
    uint32_t count;
    uint8_t  has_clip;
    uint8_t  is_backdrop;
    simd_float4 clip;
    simd_float4 rclip_rect;
    float       rclip_radius;
} MfClipBatch;

typedef struct {
    simd_float4 rect;
    float       radius;
} MfClipStackEntry;

typedef struct {
    uint64_t key;
    uint64_t last_frame;
    float pt_w, pt_h;
    size_t tex_bytes;
    __strong id<MTLTexture> tex;
    int16_t prev;
    int16_t next;
    uint8_t occupied;
} MfTextCacheEntry;

/* =========================================================================
 * 2048x2048 R8Unorm Shelf-Packed Glyph Atlas & Cached CTFont Fast Path
 * ========================================================================= */
#define MF_ATLAS_SIZE            2048
#define MF_ATLAS_GLYPH_CAP       8192
#define MF_ATLAS_HASH_SIZE       16384
#define MF_ATLAS_HASH_MASK       (MF_ATLAS_HASH_SIZE - 1u)
#define MF_ATLAS_MAX_SHELVES     256
#define MF_ATLAS_IDX_NONE        ((int32_t)-1)
#define MF_GLYPH_SCRATCH_W       256
#define MF_GLYPH_SCRATCH_H       256
#define MF_FONT_CACHE_CAP        64
#define MF_MAX_ATLAS_GLYPHS      16384
#define MF_MAX_OV_ATLAS_GLYPHS   4096

typedef struct {
    uint64_t key;
    uint16_t atlas_x;
    uint16_t atlas_y;
    uint16_t atlas_w;
    uint16_t atlas_h;
    float    bearing_x;
    float    bearing_y;
    float    pt_w;
    float    pt_h;
    uint8_t  occupied;
    uint8_t  is_empty;
} MfAtlasGlyph;

typedef struct {
    uint16_t y;
    uint16_t height;
    uint16_t x_cur;
} MfAtlasShelf;

typedef struct {
    uint32_t  key;
    uint64_t  last_use;
    CTFontRef ct_font;
    float     ascent;
    float     descent;
    float     leading;
    CGGlyph   ascii_glyphs[96];
    float     ascii_advances[96];
    uint8_t   occupied;
} MfCachedFont;

#define MF_MAX_SDF          2048
#define MF_MAX_OV_SDF        512
#define MF_MAX_LINES        1024
#define MF_MAX_OV_LINES      256
#define MF_MAX_QUADS        1024
#define MF_MAX_OV_QUADS      512
#define MF_MAX_PART_GPU      512
#define MF_MAX_VEC_VERTS   32768u
#define MF_MAX_VEC_INDICES 65536u
#define MF_MAX_OV_VEC_VERTS 8192u
#define MF_MAX_OV_VEC_INDICES 16384u
#define MF_MAX_CLIP_BATCHES  512
#define MF_TEXT_CACHE_CAP    384
#define MF_TEXT_CACHE_DEFAULT_MAX_BYTES (16u * 1024u * 1024u)
#define MF_TEXT_HASH_SIZE   1024
#define MF_TEXT_HASH_MASK   (MF_TEXT_HASH_SIZE - 1u)
#define MF_TEXT_IDX_NONE    ((int16_t)-1)
#define MF_MAX_INFLIGHT        3
#define MF_BLUR_IDLE_RELEASE_FRAMES 120u
#define MF_CSS_QUEUE_INIT_CAP  64

static inline BOOL mf_is_finite_f2(simd_float2 v) {
    return (isfinite(v.x) && isfinite(v.y)) ? YES : NO;
}

static inline BOOL mf_is_finite_f4(simd_float4 v) {
    return (isfinite(v.x) && isfinite(v.y) && isfinite(v.z) && isfinite(v.w)) ? YES : NO;
}

static inline NSUInteger mf_align256(NSUInteger n) {
    return (n + 255u) & ~(NSUInteger)255u;
}

static inline float mf_clamp01(float v) {
    return v < 0.0f ? 0.0f : (v > 1.0f ? 1.0f : v);
}

static inline uint32_t mf_splitmix_mask(uint64_t key, uint32_t mask) {
    key ^= key >> 33;
    key *= 0xff51afd7ed558ccdULL;
    key ^= key >> 33;
    return (uint32_t)(key & (uint64_t)mask);
}

static inline uint32_t mf_text_hash_bucket(uint64_t key) {
    return mf_splitmix_mask(key, MF_TEXT_HASH_MASK);
}

static inline uint32_t mf_atlas_hash_bucket(uint64_t key) {
    return mf_splitmix_mask(key, MF_ATLAS_HASH_MASK);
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

static inline BOOL mf_clip_batch_append_ex(MfClipBatch *batches, int *batchN, int maxBatches,
                                           uint32_t idx, uint8_t hasClip, uint8_t isBackdrop,
                                           simd_float4 clip) {
    int n = *batchN;
    if (n > 0) {
        MfClipBatch *last = &batches[n - 1];
        if (last->has_clip == hasClip &&
            last->is_backdrop == isBackdrop &&
            (!hasClip || mf_float4_eq(last->clip, clip)) &&
            last->start + last->count == idx) {
            last->count++;
            return YES;
        }
    }
    if (n >= maxBatches) return NO;
    batches[n].start = idx;
    batches[n].count = 1;
    batches[n].has_clip = hasClip;
    batches[n].is_backdrop = isBackdrop;
    batches[n].clip = clip;
    batches[n].rclip_rect = simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f);
    batches[n].rclip_radius = 0.0f;
    *batchN = n + 1;
    return YES;
}

static inline BOOL mf_clip_batch_append(MfClipBatch *batches, int *batchN, int maxBatches,
                                        uint32_t idx, uint8_t hasClip, simd_float4 clip) {
    return mf_clip_batch_append_ex(batches, batchN, maxBatches, idx, hasClip, 0, clip);
}

static inline BOOL mf_vec_batch_append(MfClipBatch *batches, int *batchN, int maxBatches,
                                       uint32_t startIdx, uint32_t indexCount,
                                       uint8_t hasClip, simd_float4 clip,
                                       simd_float4 rclipRect, float rclipRadius) {
    int n = *batchN;
    if (n > 0) {
        MfClipBatch *last = &batches[n - 1];
        BOOL sameRclip = (last->rclip_radius == rclipRadius) &&
                         (rclipRadius <= 0.01f || mf_float4_eq(last->rclip_rect, rclipRect));
        if (last->has_clip == hasClip &&
            (!hasClip || mf_float4_eq(last->clip, clip)) &&
            sameRclip &&
            last->start + last->count == startIdx) {
            last->count += indexCount;
            return YES;
        }
    }
    if (n >= maxBatches) return NO;
    batches[n].start = startIdx;
    batches[n].count = indexCount;
    batches[n].has_clip = hasClip;
    batches[n].is_backdrop = 0;
    batches[n].clip = clip;
    batches[n].rclip_rect = rclipRect;
    batches[n].rclip_radius = rclipRadius;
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
        !mf_is_finite_f4(clip) || clip.z <= 0.0f || clip.w <= 0.0f) {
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

/* Zero-alloc UTF-8 -> BMP UTF-16 decoder. Returns code unit count, or -1 if astral/control/invalid. */
static inline int mf_utf8_to_utf16_bmp(const char *utf8, size_t len, UniChar *out, int maxOut) {
    size_t i = 0;
    int n = 0;
    while (i < len) {
        if (n >= maxOut) return -1;
        unsigned char b0 = (unsigned char)utf8[i];
        if (b0 < 0x80u) {
            if (b0 < 0x20u || b0 == 0x7Fu) return -1;
            out[n++] = (UniChar)b0;
            i += 1;
        } else if ((b0 & 0xE0u) == 0xC0u) {
            if (i + 1 >= len) return -1;
            unsigned char b1 = (unsigned char)utf8[i + 1];
            if ((b1 & 0xC0u) != 0x80u) return -1;
            uint32_t cp = ((uint32_t)(b0 & 0x1Fu) << 6) | (uint32_t)(b1 & 0x3Fu);
            if (cp < 0x80u) return -1;
            out[n++] = (UniChar)cp;
            i += 2;
        } else if ((b0 & 0xF0u) == 0xE0u) {
            if (i + 2 >= len) return -1;
            unsigned char b1 = (unsigned char)utf8[i + 1];
            unsigned char b2 = (unsigned char)utf8[i + 2];
            if ((b1 & 0xC0u) != 0x80u || (b2 & 0xC0u) != 0x80u) return -1;
            uint32_t cp = ((uint32_t)(b0 & 0x0Fu) << 12) |
                          ((uint32_t)(b1 & 0x3Fu) << 6) |
                          (uint32_t)(b2 & 0x3Fu);
            if (cp < 0x800u || (cp >= 0xD800u && cp <= 0xDFFFu)) return -1;
            out[n++] = (UniChar)cp;
            i += 3;
        } else {
            /* 4-byte astral plane (Emoji, rare CJK) -> CoreText BGRA8 path */
            return -1;
        }
    }
    return n;
}

@interface MFMetalContext ()
- (void)_handleMouseDown:(NSEvent *)e;
- (void)_handleMouseDragged:(NSEvent *)e;
- (void)_handleMouseUp:(NSEvent *)e;
- (void)_handleMouseMoved:(NSEvent *)e;
- (void)_handleMouseExited:(NSEvent *)e;
- (void)_handleScroll:(NSEvent *)e;
- (void)_handleMagnify:(NSEvent *)e;
- (void)_handleKeyDown:(NSEvent *)e;
@end

@implementation MFMetalView {
    NSTrackingArea *_tracking;
}

- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { (void)event; return YES; }

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking) [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc] initWithRect:self.bounds
                                             options:(NSTrackingActiveInKeyWindow | NSTrackingMouseMoved |
                                                      NSTrackingMouseEnteredAndExited | NSTrackingInVisibleRect)
                                               owner:self userInfo:nil];
    [self addTrackingArea:_tracking];
}

- (void)mouseDown:(NSEvent *)event {
    if (self.window && self.window.firstResponder != self) {
        [self.window makeFirstResponder:self];
    }
    [self.metalContext _handleMouseDown:event];
}
- (void)mouseDragged:(NSEvent *)event { [self.metalContext _handleMouseDragged:event]; }
- (void)mouseUp:(NSEvent *)event      { [self.metalContext _handleMouseUp:event]; }
- (void)mouseMoved:(NSEvent *)event   { [self.metalContext _handleMouseMoved:event]; }
- (void)mouseExited:(NSEvent *)event  { [self.metalContext _handleMouseExited:event]; }
- (void)scrollWheel:(NSEvent *)event  { [self.metalContext _handleScroll:event]; }
- (void)magnifyWithEvent:(NSEvent *)event { [self.metalContext _handleMagnify:event]; }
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
    float ly = self.isFlipped ? (float)vp.y : (float)(self.bounds.size.height - vp.y);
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
    id<MTLRenderPipelineState> _backdropPipe;
    id<MTLRenderPipelineState> _kawaseDownPipe;
    id<MTLRenderPipelineState> _kawaseUpPipe;
    id<MTLRenderPipelineState> _blitPipe;
    id<MTLRenderPipelineState> _atlasTextPipe;
    id<MTLRenderPipelineState> _quadPipe;
    id<MTLRenderPipelineState> _linePipe;
    id<MTLRenderPipelineState> _particlePipe;
    id<MTLRenderPipelineState> _vecPipe;
    id<MTLRenderPipelineState> _cssBoxPipe[4];
    id<MTLRenderPipelineState> _cssImagePipe[4];
    id<MTLRenderPipelineState> _cssBackdropPipe;
    id<MTLBuffer>              _instBuf[MF_MAX_INFLIGHT];
    id<MTLBuffer>              _vecVtxBuf[MF_MAX_INFLIGHT];
    id<MTLBuffer>              _vecIdxBuf[MF_MAX_INFLIGHT];
    id<MTLBuffer>              _cssBuf[MF_MAX_INFLIGHT];
    NSUInteger                 _instBufCap[MF_MAX_INFLIGHT];
    NSUInteger                 _vecVtxBufCap[MF_MAX_INFLIGHT];
    NSUInteger                 _vecIdxBufCap[MF_MAX_INFLIGHT];
    NSUInteger                 _cssBufCap[MF_MAX_INFLIGHT];
    dispatch_semaphore_t       _inFlightSem;
    NSUInteger                 _bufSlot;
    NSUInteger                 _instBufMaxSize;
    NSUInteger                 _vecVtxBufMaxSize;
    NSUInteger                 _vecIdxBufMaxSize;
    NSUInteger                 _cssBufMaxSize;

    /* Dual-Kawase Offscreen Blur Textures (allocated lazily on first backdrop blur & auto-released when idle) */
    id<MTLTexture>             _sceneTex;
    id<MTLTexture>             _blurHalfTex;
    id<MTLTexture>             _blurQuarterTex;
    NSUInteger                 _blurTexW;
    NSUInteger                 _blurTexH;
    uint32_t                   _blurIdleFrames;
    BOOL                       _hasBackdropBlur;
    BOOL                       _hasBaseBackdropBlur;
    float                      _frameBlurStrength;

    /* 2048x2048 R8Unorm Shelf-Packed Monochrome Glyph Atlas (lazily initialized on first atlas text draw) */
    BOOL                       _atlasInitialized;
    id<MTLTexture>             _atlasTex;
    MfAtlasGlyph              *_atlasGlyphs;
    int32_t                   *_atlasHash;
    MfAtlasShelf               _atlasShelves[MF_ATLAS_MAX_SHELVES];
    int                        _atlasShelfCount;
    uint16_t                   _atlasNextY;
    uint32_t                   _atlasGlyphCount;
    uint64_t                   _atlasUsedPixels;
    BOOL                       _atlasNeedsReset;
    _Atomic uint64_t           _atlasHits;
    _Atomic uint64_t           _atlasMisses;

    /* Zero-Per-Glyph-Alloc Reusable Scratch CGContext (256x256 grayscale) & Cached RGB ColorSpace */
    uint8_t                   *_glyphScratchBuf;
    CGColorSpaceRef            _glyphScratchCS;
    CGContextRef               _glyphScratchCG;
    CGColorSpaceRef            _rgbCS;

    /* Cached CTFontRef Fast-Path Table (zero per-call NSFont/CoreText allocs) */
    MfCachedFont               _fontCache[MF_FONT_CACHE_CAP];
    int                        _fontCacheCount;
    uint64_t                   _fontUseClock;

    /* Cached Render Pass Descriptors & CoreText Scratch (zero per-frame ObjC allocs) */
    MTLRenderPassDescriptor   *_mainRpd;
    MTLRenderPassDescriptor   *_kawaseDown1Rpd;
    MTLRenderPassDescriptor   *_kawaseDown2Rpd;
    MTLRenderPassDescriptor   *_kawaseUpRpd;
    MTLRenderPassDescriptor   *_compositeRpd;
    NSMutableParagraphStyle   *_paraNat;
    NSMutableParagraphStyle   *_paraRtl;
    NSMutableDictionary       *_textAttrs;

    /* Per-Frame Instance Queues (lazily allocated on first draw to keep upfront RAM lean) */
    MfSdfInstance      *_sdf;                    int _sdfN;
    MfSdfInstance      *_ovSdf;                  int _ovSdfN;
    MfLineInstance     *_lines;                  int _lineN;
    MfLineInstance     *_ovLines;                int _ovLineN;
    MfQueuedQuad       *_quads;                  int _quadN;
    MfQueuedQuad       *_ovQuads;                int _ovQuadN;
    MfParticleInstance *_parts;                  int _partN;
    MfParticleInstance *_ovParts;                int _ovPartN;
    MfGlyphInstance    *_glyphs;                 int _glyphN;
    MfGlyphInstance    *_ovGlyphs;               int _ovGlyphN;
    MfVecVertex        *_vecVerts;               uint32_t _vecVtxN;
    uint32_t           *_vecIndices;             uint32_t _vecIdxN;
    MfVecVertex        *_ovVecVerts;             uint32_t _ovVecVtxN;
    uint32_t           *_ovVecIndices;           uint32_t _ovVecIdxN;

    /* Zero-malloc Hardware Scissor Clip Batch Descriptors (lazily allocated with their queues) */
    MfClipBatch        *_sdfBatches;             int _sdfBatchN;
    MfClipBatch        *_ovSdfBatches;           int _ovSdfBatchN;
    MfClipBatch        *_lineBatches;            int _lineBatchN;
    MfClipBatch        *_ovLineBatches;          int _ovLineBatchN;
    MfClipBatch        *_partBatches;            int _partBatchN;
    MfClipBatch        *_ovPartBatches;          int _ovPartBatchN;
    MfClipBatch        *_glyphBatches;           int _glyphBatchN;
    MfClipBatch        *_ovGlyphBatches;         int _ovGlyphBatchN;
    MfClipBatch        *_vecBatches;             int _vecBatchN;
    MfClipBatch        *_ovVecBatches;           int _ovVecBatchN;

    /* Nested Hardware Scissor & Rounded-Corner SDF Clipping Stack */
    MfClipStackEntry   _clipStack[MF_MAX_CLIP_STACK];
    int                _clipDepth;
    _Atomic uint64_t   _unbalancedClipPops;

    /* GPU Image Texture Cache & Ordered General CSS Command Queues (lazily allocated & grown on demand) */
    MfGpuImageSlot     _gpuImages[MF_MAX_GPU_IMAGES];
    MfCssDrawCmd      *_cssCmds;     int _cssCmdN;    int _cssCmdCap;
    MfCssDrawCmd      *_ovCssCmds;   int _ovCssCmdN;  int _ovCssCmdCap;
    MfCssBoxUniforms  *_cssBoxes;    int _cssBoxN;    int _cssBoxCap;
    MfCssBoxUniforms  *_ovCssBoxes;  int _ovCssBoxN;  int _ovCssBoxCap;
    MfCssImageUniforms *_cssImgs;    int _cssImgN;    int _cssImgCap;
    MfCssImageUniforms *_ovCssImgs;  int _ovCssImgN;  int _ovCssImgCap;

    /* O(1) Open-Addressing Hash Table + Intrusive Doubly-Linked LRU Text Cache (Arabic/CJK/Emoji) */
    MfTextCacheEntry   _textCache[MF_TEXT_CACHE_CAP];
    int16_t            _textHash[MF_TEXT_HASH_SIZE];
    int16_t            _textLruHead;
    int16_t            _textLruTail;
    int16_t            _textFreeHead;
    uint32_t           _textCacheCount;
    size_t             _textCacheBytes;
    size_t             _textCacheMaxBytes;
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
    float   _lastPointerPressure;
    MfPointerSample _pointerSamples[MF_MAX_POINTER_SAMPLES];
    uint32_t        _pointerSampleCount;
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
- (float)lastPointerPressure { return _lastPointerPressure; }
- (size_t)textCacheBytes     { return _textCacheBytes; }
- (size_t)textCacheMaxBytes  { return _textCacheMaxBytes; }
- (void)setTextCacheMaxBytes:(size_t)maxBytes {
    _textCacheMaxBytes = maxBytes > 0 ? maxBytes : MF_TEXT_CACHE_DEFAULT_MAX_BYTES;
    while (_textCacheCount > 0 && _textCacheBytes > _textCacheMaxBytes && _textLruTail != MF_TEXT_IDX_NONE) {
        [self _evictTextCacheTail];
    }
}
- (size_t)gpuBufferBytes {
    size_t total = 0;
    for (int i = 0; i < MF_MAX_INFLIGHT; i++) {
        total += (size_t)_instBufCap[i] + (size_t)_vecVtxBufCap[i] +
                 (size_t)_vecIdxBufCap[i] + (size_t)_cssBufCap[i];
    }
    return total;
}
- (BOOL)hasBlurTargets {
    return (_sceneTex != nil || _blurHalfTex != nil || _blurQuarterTex != nil);
}

- (uint32_t)pointerSamples:(const MfPointerSample **)outSamples {
    if (outSamples) *outSamples = (_pointerSampleCount > 0u) ? _pointerSamples : NULL;
    return _pointerSampleCount;
}

- (void)_recordPointerSampleX:(float)x y:(float)y pressure:(float)pressure kind:(uint8_t)kind {
    MfPointerSample s = { x, y, pressure, kind, { 0, 0, 0 } };
    if (_pointerSampleCount < MF_MAX_POINTER_SAMPLES) {
        _pointerSamples[_pointerSampleCount++] = s;
    } else {
        memmove(&_pointerSamples[0], &_pointerSamples[1],
                (MF_MAX_POINTER_SAMPLES - 1u) * sizeof(MfPointerSample));
        _pointerSamples[MF_MAX_POINTER_SAMPLES - 1u] = s;
    }
}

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
    st.atlasGlyphCount    = _atlasGlyphCount;
    st.atlasOccupancy     = (float)_atlasUsedPixels / (float)((uint64_t)MF_ATLAS_SIZE * (uint64_t)MF_ATLAS_SIZE);
    st.atlasHits          = atomic_load_explicit(&_atlasHits, memory_order_relaxed);
    st.atlasMisses        = atomic_load_explicit(&_atlasMisses, memory_order_relaxed);
    st.unbalancedClipPops = atomic_load_explicit(&_unbalancedClipPops, memory_order_relaxed);
    return st;
}

- (void)_resetGlyphAtlasLocked {
    if (_atlasHash) {
        for (uint32_t i = 0; i < MF_ATLAS_HASH_SIZE; i++) {
            _atlasHash[i] = MF_ATLAS_IDX_NONE;
        }
    }
    if (_atlasGlyphs) {
        memset(_atlasGlyphs, 0, (size_t)MF_ATLAS_GLYPH_CAP * sizeof(MfAtlasGlyph));
    }
    _atlasShelfCount = 0;
    _atlasNextY = 1;
    _atlasGlyphCount = 0;
    _atlasUsedPixels = 0;
    _atlasNeedsReset = NO;
}

- (BOOL)_ensureGlyphAtlas {
    if (_atlasInitialized) {
        return (_atlasTex && _atlasGlyphs && _atlasHash && _glyphs && _ovGlyphs &&
                _glyphBatches && _ovGlyphBatches && _glyphScratchCG) ? YES : NO;
    }
    _atlasInitialized = YES;
    if (!_device) return NO;

    _atlasGlyphs    = (MfAtlasGlyph *)calloc(MF_ATLAS_GLYPH_CAP, sizeof(MfAtlasGlyph));
    _atlasHash      = (int32_t *)malloc((size_t)MF_ATLAS_HASH_SIZE * sizeof(int32_t));
    _glyphs         = (MfGlyphInstance *)calloc(MF_MAX_ATLAS_GLYPHS, sizeof(MfGlyphInstance));
    _ovGlyphs       = (MfGlyphInstance *)calloc(MF_MAX_OV_ATLAS_GLYPHS, sizeof(MfGlyphInstance));
    _glyphBatches   = (MfClipBatch *)calloc(MF_MAX_CLIP_BATCHES, sizeof(MfClipBatch));
    _ovGlyphBatches = (MfClipBatch *)calloc(MF_MAX_CLIP_BATCHES, sizeof(MfClipBatch));
    if (!_atlasGlyphs || !_atlasHash || !_glyphs || !_ovGlyphs || !_glyphBatches || !_ovGlyphBatches) return NO;
    [self _resetGlyphAtlasLocked];

    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm
                                                                                  width:MF_ATLAS_SIZE
                                                                                 height:MF_ATLAS_SIZE
                                                                              mipmapped:NO];
    td.storageMode = MTLStorageModeShared;
    td.usage = MTLTextureUsageShaderRead;
    _atlasTex = [_device newTextureWithDescriptor:td];
    if (_atlasTex) {
        /* Clear 2048x2048 R8 atlas in 32-row chunks (64 KB peak instead of 4 MB spike) */
        const NSUInteger kChunkRows = 32;
        uint8_t *zeros = (uint8_t *)calloc(kChunkRows, MF_ATLAS_SIZE);
        if (zeros) {
            for (NSUInteger y = 0; y < MF_ATLAS_SIZE; y += kChunkRows) {
                NSUInteger rows = (y + kChunkRows <= MF_ATLAS_SIZE) ? kChunkRows : (MF_ATLAS_SIZE - y);
                [_atlasTex replaceRegion:MTLRegionMake2D(0, y, MF_ATLAS_SIZE, rows)
                             mipmapLevel:0 withBytes:zeros bytesPerRow:MF_ATLAS_SIZE];
            }
            free(zeros);
        }
    }

    _glyphScratchBuf = (uint8_t *)calloc(MF_GLYPH_SCRATCH_W, MF_GLYPH_SCRATCH_H);
    _glyphScratchCS  = CGColorSpaceCreateDeviceGray();
    if (_glyphScratchBuf && _glyphScratchCS) {
        _glyphScratchCG = CGBitmapContextCreate(_glyphScratchBuf,
                                                MF_GLYPH_SCRATCH_W,
                                                MF_GLYPH_SCRATCH_H,
                                                8,
                                                MF_GLYPH_SCRATCH_W,
                                                _glyphScratchCS,
                                                (CGBitmapInfo)kCGImageAlphaNone);
    }
    return (_atlasTex && _glyphScratchCG) ? YES : NO;
}

- (BOOL)_ensureSdfQueueForOverlay:(BOOL)ov {
    if (ov) {
        if (!_ovSdf)        _ovSdf        = (MfSdfInstance *)calloc(MF_MAX_OV_SDF, sizeof(MfSdfInstance));
        if (!_ovSdfBatches) _ovSdfBatches = (MfClipBatch *)calloc(MF_MAX_CLIP_BATCHES, sizeof(MfClipBatch));
        return (_ovSdf && _ovSdfBatches) ? YES : NO;
    } else {
        if (!_sdf)        _sdf        = (MfSdfInstance *)calloc(MF_MAX_SDF, sizeof(MfSdfInstance));
        if (!_sdfBatches) _sdfBatches = (MfClipBatch *)calloc(MF_MAX_CLIP_BATCHES, sizeof(MfClipBatch));
        return (_sdf && _sdfBatches) ? YES : NO;
    }
}

- (BOOL)_ensureLineQueueForOverlay:(BOOL)ov {
    if (ov) {
        if (!_ovLines)       _ovLines       = (MfLineInstance *)calloc(MF_MAX_OV_LINES, sizeof(MfLineInstance));
        if (!_ovLineBatches) _ovLineBatches = (MfClipBatch *)calloc(MF_MAX_CLIP_BATCHES, sizeof(MfClipBatch));
        return (_ovLines && _ovLineBatches) ? YES : NO;
    } else {
        if (!_lines)       _lines       = (MfLineInstance *)calloc(MF_MAX_LINES, sizeof(MfLineInstance));
        if (!_lineBatches) _lineBatches = (MfClipBatch *)calloc(MF_MAX_CLIP_BATCHES, sizeof(MfClipBatch));
        return (_lines && _lineBatches) ? YES : NO;
    }
}

- (BOOL)_ensureQuadQueueForOverlay:(BOOL)ov {
    if (ov) {
        if (!_ovQuads) _ovQuads = (MfQueuedQuad *)calloc(MF_MAX_OV_QUADS, sizeof(MfQueuedQuad));
        return (_ovQuads != NULL) ? YES : NO;
    } else {
        if (!_quads) _quads = (MfQueuedQuad *)calloc(MF_MAX_QUADS, sizeof(MfQueuedQuad));
        return (_quads != NULL) ? YES : NO;
    }
}

- (BOOL)_ensurePartQueueForOverlay:(BOOL)ov {
    if (ov) {
        if (!_ovParts)       _ovParts       = (MfParticleInstance *)calloc(MF_MAX_PART_GPU, sizeof(MfParticleInstance));
        if (!_ovPartBatches) _ovPartBatches = (MfClipBatch *)calloc(MF_MAX_CLIP_BATCHES, sizeof(MfClipBatch));
        return (_ovParts && _ovPartBatches) ? YES : NO;
    } else {
        if (!_parts)       _parts       = (MfParticleInstance *)calloc(MF_MAX_PART_GPU, sizeof(MfParticleInstance));
        if (!_partBatches) _partBatches = (MfClipBatch *)calloc(MF_MAX_CLIP_BATCHES, sizeof(MfClipBatch));
        return (_parts && _partBatches) ? YES : NO;
    }
}

- (BOOL)_ensureVecQueuesForOverlay:(BOOL)ov {
    if (ov) {
        if (!_ovVecVerts)   _ovVecVerts   = (MfVecVertex *)calloc(MF_MAX_OV_VEC_VERTS, sizeof(MfVecVertex));
        if (!_ovVecIndices) _ovVecIndices = (uint32_t *)calloc(MF_MAX_OV_VEC_INDICES, sizeof(uint32_t));
        if (!_ovVecBatches) _ovVecBatches = (MfClipBatch *)calloc(MF_MAX_CLIP_BATCHES, sizeof(MfClipBatch));
        return (_ovVecVerts && _ovVecIndices && _ovVecBatches) ? YES : NO;
    } else {
        if (!_vecVerts)   _vecVerts   = (MfVecVertex *)calloc(MF_MAX_VEC_VERTS, sizeof(MfVecVertex));
        if (!_vecIndices) _vecIndices = (uint32_t *)calloc(MF_MAX_VEC_INDICES, sizeof(uint32_t));
        if (!_vecBatches) _vecBatches = (MfClipBatch *)calloc(MF_MAX_CLIP_BATCHES, sizeof(MfClipBatch));
        return (_vecVerts && _vecIndices && _vecBatches) ? YES : NO;
    }
}

- (id<MTLBuffer>)_ensureMtlBuffer:(id<MTLBuffer> __strong *)slotBuf
                              cap:(NSUInteger *)slotCap
                          minNeed:(NSUInteger)need
                           maxCap:(NSUInteger)maxCap {
    if (need == 0) return *slotBuf;
    if (need > maxCap || !_device) return nil;
    if (*slotBuf && *slotCap >= need) return *slotBuf;
    NSUInteger newCap = (*slotCap > 0) ? *slotCap : (64u * 1024u);
    while (newCap < need) newCap *= 2u;
    if (newCap > maxCap) newCap = maxCap;
    newCap = mf_align256(newCap);
    id<MTLBuffer> nb = [_device newBufferWithLength:newCap options:MTLResourceStorageModeShared];
    if (!nb) return nil;
    *slotBuf = nb;
    *slotCap = newCap;
    return nb;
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
        _rgbCS = CGColorSpaceCreateDeviceRGB();
        _clearColor = mf_rgba(0xF8FAFC, 1.0f);
        _scale = 2.0f;
        _vpW = MAX(1.0f, (float)view.bounds.size.width);
        _vpH = MAX(1.0f, (float)view.bounds.size.height);
        _lastSec = CACurrentMediaTime();
        _smoothedFps = 120.0f;
        _needsDraw = YES;
        mf_frame_arena_init(&_frameArena, 512 * 1024); /* 512KB per frame (1MB total) ping-pong scratch */

        /* Initialize O(1) CoreText open-addressing hash index & intrusive LRU / free list */
        for (uint32_t i = 0; i < MF_TEXT_HASH_SIZE; i++) {
            _textHash[i] = MF_TEXT_IDX_NONE;
        }
        for (int i = 0; i < MF_TEXT_CACHE_CAP; i++) {
            _textCache[i].key = 0;
            _textCache[i].last_frame = 0;
            _textCache[i].pt_w = 0.0f;
            _textCache[i].pt_h = 0.0f;
            _textCache[i].tex_bytes = 0;
            _textCache[i].prev = MF_TEXT_IDX_NONE;
            _textCache[i].next = (i + 1 < MF_TEXT_CACHE_CAP) ? (int16_t)(i + 1) : MF_TEXT_IDX_NONE;
            _textCache[i].occupied = 0;
        }
        _textLruHead = MF_TEXT_IDX_NONE;
        _textLruTail = MF_TEXT_IDX_NONE;
        _textFreeHead = 0;
        _textCacheCount = 0;
        _textCacheBytes = 0;
        _textCacheMaxBytes = MF_TEXT_CACHE_DEFAULT_MAX_BYTES;
        atomic_init(&_textCacheHits, 0);
        atomic_init(&_textCacheMisses, 0);
        atomic_init(&_textCacheEvictions, 0);
        atomic_init(&_atlasHits, 0);
        atomic_init(&_atlasMisses, 0);
        atomic_init(&_lastGpuMsBits, 0);
        atomic_init(&_unbalancedClipPops, 0);
        memset(&_lastStats, 0, sizeof(_lastStats));
        _lastStats.textCacheCap = MF_TEXT_CACHE_CAP;
        memset(_fontCache, 0, sizeof(_fontCache));
        _fontCacheCount = 0;
        _fontUseClock = 1;
        _clipDepth = 0;
        _curCulledCount = 0;
        _blurTexW = 0;
        _blurTexH = 0;
        _blurIdleFrames = 0;
        _hasBackdropBlur = NO;
        _hasBaseBackdropBlur = NO;
        _frameBlurStrength = 1.5f;
        _atlasInitialized = NO;

        /* Triple-buffered GPU buffers & optional CPU staging pools are allocated lazily / grown on demand */
        _inFlightSem = dispatch_semaphore_create(MF_MAX_INFLIGHT);
        _bufSlot = 0;
        _instBufMaxSize = mf_align256((NSUInteger)MF_MAX_SDF * sizeof(MfSdfInstance)) +
                          mf_align256((NSUInteger)MF_MAX_OV_SDF * sizeof(MfSdfInstance)) +
                          mf_align256((NSUInteger)MF_MAX_LINES * sizeof(MfLineInstance)) +
                          mf_align256((NSUInteger)MF_MAX_OV_LINES * sizeof(MfLineInstance)) +
                          mf_align256((NSUInteger)MF_MAX_PART_GPU * sizeof(MfParticleInstance)) +
                          mf_align256((NSUInteger)MF_MAX_PART_GPU * sizeof(MfParticleInstance)) +
                          mf_align256((NSUInteger)MF_MAX_ATLAS_GLYPHS * sizeof(MfGlyphInstance)) +
                          mf_align256((NSUInteger)MF_MAX_OV_ATLAS_GLYPHS * sizeof(MfGlyphInstance)) +
                          mf_align256((NSUInteger)MF_MAX_QUADS * sizeof(MfQuadUniforms)) +
                          mf_align256((NSUInteger)MF_MAX_OV_QUADS * sizeof(MfQuadUniforms));
        _vecVtxBufMaxSize = mf_align256((NSUInteger)MF_MAX_VEC_VERTS * sizeof(MfVecVertex)) +
                            mf_align256((NSUInteger)MF_MAX_OV_VEC_VERTS * sizeof(MfVecVertex));
        _vecIdxBufMaxSize = mf_align256((NSUInteger)MF_MAX_VEC_INDICES * sizeof(uint32_t)) +
                            mf_align256((NSUInteger)MF_MAX_OV_VEC_INDICES * sizeof(uint32_t));
        _cssBufMaxSize = 2u * mf_align256((NSUInteger)MF_MAX_CSS_CMDS * sizeof(MfCssBoxUniforms)) +
                         2u * mf_align256((NSUInteger)MF_MAX_CSS_CMDS * sizeof(MfCssImageUniforms));

        /* Reusable RenderPassDescriptors (zero per-frame ObjC allocations in encodeFrameToTarget:) */
        _mainRpd = [[MTLRenderPassDescriptor alloc] init];
        _mainRpd.colorAttachments[0].loadAction  = MTLLoadActionClear;
        _mainRpd.colorAttachments[0].storeAction = MTLStoreActionStore;
        _kawaseDown1Rpd = [[MTLRenderPassDescriptor alloc] init];
        _kawaseDown1Rpd.colorAttachments[0].loadAction  = MTLLoadActionDontCare;
        _kawaseDown1Rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
        _kawaseDown2Rpd = [[MTLRenderPassDescriptor alloc] init];
        _kawaseDown2Rpd.colorAttachments[0].loadAction  = MTLLoadActionDontCare;
        _kawaseDown2Rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
        _kawaseUpRpd = [[MTLRenderPassDescriptor alloc] init];
        _kawaseUpRpd.colorAttachments[0].loadAction  = MTLLoadActionDontCare;
        _kawaseUpRpd.colorAttachments[0].storeAction = MTLStoreActionStore;
        _compositeRpd = [[MTLRenderPassDescriptor alloc] init];
        _compositeRpd.colorAttachments[0].loadAction  = MTLLoadActionDontCare;
        _compositeRpd.colorAttachments[0].storeAction = MTLStoreActionStore;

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
    for (int i = 0; i < _fontCacheCount; i++) {
        if (_fontCache[i].ct_font) {
            CFRelease(_fontCache[i].ct_font);
            _fontCache[i].ct_font = NULL;
        }
    }
    if (_glyphScratchCG) { CGContextRelease(_glyphScratchCG); _glyphScratchCG = NULL; }
    if (_glyphScratchCS) { CGColorSpaceRelease(_glyphScratchCS); _glyphScratchCS = NULL; }
    if (_rgbCS)          { CGColorSpaceRelease(_rgbCS); _rgbCS = NULL; }
    free(_glyphScratchBuf); _glyphScratchBuf = NULL;
    free(_atlasGlyphs);     _atlasGlyphs = NULL;
    free(_atlasHash);       _atlasHash = NULL;
    free(_sdf);             _sdf = NULL;
    free(_ovSdf);           _ovSdf = NULL;
    free(_lines);           _lines = NULL;
    free(_ovLines);         _ovLines = NULL;
    if (_quads) {
        for (int i = 0; i < _quadN; i++) _quads[i].tex = nil;
        free(_quads); _quads = NULL;
    }
    if (_ovQuads) {
        for (int i = 0; i < _ovQuadN; i++) _ovQuads[i].tex = nil;
        free(_ovQuads); _ovQuads = NULL;
    }
    free(_parts);           _parts = NULL;
    free(_ovParts);         _ovParts = NULL;
    free(_glyphs);          _glyphs = NULL;
    free(_ovGlyphs);        _ovGlyphs = NULL;
    free(_vecVerts);        _vecVerts = NULL;
    free(_vecIndices);      _vecIndices = NULL;
    free(_ovVecVerts);      _ovVecVerts = NULL;
    free(_ovVecIndices);    _ovVecIndices = NULL;
    free(_sdfBatches);      _sdfBatches = NULL;
    free(_ovSdfBatches);    _ovSdfBatches = NULL;
    free(_lineBatches);     _lineBatches = NULL;
    free(_ovLineBatches);   _ovLineBatches = NULL;
    free(_partBatches);     _partBatches = NULL;
    free(_ovPartBatches);   _ovPartBatches = NULL;
    free(_glyphBatches);    _glyphBatches = NULL;
    free(_ovGlyphBatches);  _ovGlyphBatches = NULL;
    free(_vecBatches);      _vecBatches = NULL;
    free(_ovVecBatches);    _ovVecBatches = NULL;
    for (int i = 0; i < MF_MAX_GPU_IMAGES; i++) {
        _gpuImages[i].tex = nil;
        _gpuImages[i].used = 0;
    }
    if (_cssCmds) {
        for (int i = 0; i < _cssCmdN; i++) _cssCmds[i].tex = nil;
        free(_cssCmds); _cssCmds = NULL;
    }
    if (_ovCssCmds) {
        for (int i = 0; i < _ovCssCmdN; i++) _ovCssCmds[i].tex = nil;
        free(_ovCssCmds); _ovCssCmds = NULL;
    }
    free(_cssBoxes);   _cssBoxes = NULL;
    free(_ovCssBoxes); _ovCssBoxes = NULL;
    free(_cssImgs);    _cssImgs = NULL;
    free(_ovCssImgs);  _ovCssImgs = NULL;
    mf_frame_arena_destroy(&_frameArena);
}

- (id<MTLRenderPipelineState>)makePipeWithLib:(id<MTLLibrary>)lib
                                           vs:(NSString *)vsName
                                           fs:(NSString *)fsName
                                    blendMode:(int)blendMode {
    MTLRenderPipelineDescriptor *d = [[MTLRenderPipelineDescriptor alloc] init];
    d.vertexFunction   = [lib newFunctionWithName:vsName];
    d.fragmentFunction = [lib newFunctionWithName:fsName];
    d.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    if (blendMode < 0) {
        d.colorAttachments[0].blendingEnabled = NO;
    } else {
        d.colorAttachments[0].blendingEnabled = YES;
        d.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
        d.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
        d.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
        d.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        if (blendMode == 1) { /* multiply */
            d.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorDestinationColor;
            d.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        } else if (blendMode == 2) { /* screen */
            d.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
            d.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceColor;
        } else if (blendMode == 3) { /* plus-lighter */
            d.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
            d.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOne;
            d.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOne;
        } else { /* normal premultiplied alpha */
            d.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
            d.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        }
    }
    NSError *err = nil;
    id<MTLRenderPipelineState> p = [_device newRenderPipelineStateWithDescriptor:d error:&err];
    if (!p) NSLog(@"MetalForge pipeline error (%@/%@ mode=%d): %@", vsName, fsName, blendMode, err);
    return p;
}

- (id<MTLRenderPipelineState>)makePipeWithLib:(id<MTLLibrary>)lib
                                           vs:(NSString *)vsName
                                           fs:(NSString *)fsName
                                     blending:(BOOL)blending {
    return [self makePipeWithLib:lib vs:vsName fs:fsName blendMode:(blending ? 0 : -1)];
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
    if (err) {
        NSLog(@"MetalForge shader compile warnings: %@", err);
    }
    _sdfPipe        = [self makePipeWithLib:lib vs:@"mf_sdf_vs"        fs:@"mf_sdf_fs"           blending:YES];
    _backdropPipe   = [self makePipeWithLib:lib vs:@"mf_sdf_vs"        fs:@"mf_backdrop_blur_fs" blending:YES];
    _kawaseDownPipe = [self makePipeWithLib:lib vs:@"mf_fullscreen_vs" fs:@"mf_kawase_down_fs"   blending:NO];
    _kawaseUpPipe   = [self makePipeWithLib:lib vs:@"mf_fullscreen_vs" fs:@"mf_kawase_up_fs"     blending:NO];
    _blitPipe       = [self makePipeWithLib:lib vs:@"mf_fullscreen_vs" fs:@"mf_blit_fs"          blending:NO];
    _atlasTextPipe  = [self makePipeWithLib:lib vs:@"mf_atlas_text_vs" fs:@"mf_atlas_text_fs"    blending:YES];
    _quadPipe       = [self makePipeWithLib:lib vs:@"mf_quad_vs"       fs:@"mf_quad_fs"          blending:YES];
    _linePipe       = [self makePipeWithLib:lib vs:@"mf_line_vs"       fs:@"mf_line_fs"          blending:YES];
    _particlePipe   = [self makePipeWithLib:lib vs:@"mf_particle_vs"   fs:@"mf_particle_fs"      blending:YES];
    _vecPipe        = [self makePipeWithLib:lib vs:@"mf_vec_vs"        fs:@"mf_vec_fs"           blending:YES];
    for (int bm = 0; bm < 4; bm++) {
        _cssBoxPipe[bm]   = [self makePipeWithLib:lib vs:@"mf_css_box_vs"   fs:@"mf_css_box_fs"   blendMode:bm];
        _cssImagePipe[bm] = [self makePipeWithLib:lib vs:@"mf_css_image_vs" fs:@"mf_css_image_fs" blendMode:bm];
    }
    _cssBackdropPipe = [self makePipeWithLib:lib vs:@"mf_css_box_vs" fs:@"mf_css_backdrop_fs" blendMode:0];
}

- (void)wake {
    _needsDraw = YES;
    if (_view.paused) {
        _lastSec = CACurrentMediaTime();
        _view.paused = NO;
    }
}

- (void)clearMouseDown {
    _mouseDown = NO;
    _lastPointerPressure = 0.0f;
}

/* =========================================================================
 * Hardware Metal Scissor & Rounded-Corner SDF Clipping Stack (Zero Heap Allocs)
 * ========================================================================= */
- (void)_pushClipRect:(simd_float4)rect radius:(float)radius {
    if (!mf_is_finite_f4(rect)) {
        rect = simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f);
    }
    if (!isfinite(radius)) {
        radius = 0.0f;
    }
    simd_float4 parent = (_clipDepth > 0)
        ? _clipStack[_clipDepth <= MF_MAX_CLIP_STACK ? (_clipDepth - 1) : (MF_MAX_CLIP_STACK - 1)].rect
        : simd_make_float4(0.0f, 0.0f, _vpW, _vpH);
    simd_float4 clipped = mf_rect_intersect(parent, rect);
    if (_clipDepth < MF_MAX_CLIP_STACK) {
        _clipStack[_clipDepth].rect = clipped;
        _clipStack[_clipDepth].radius = fmaxf(0.0f, radius);
    }
    _clipDepth++;
}

- (void)pushClipRect:(simd_float4)rect {
    [self _pushClipRect:rect radius:0.0f];
}

- (void)popClipRect {
    if (_clipDepth > 0) {
        _clipDepth--;
    } else {
        atomic_fetch_add_explicit(&_unbalancedClipPops, 1, memory_order_relaxed);
    }
}

- (void)_unwindUnbalancedClipStack {
    if (_clipDepth > 0) {
        atomic_fetch_add_explicit(&_unbalancedClipPops, (uint64_t)_clipDepth, memory_order_relaxed);
        _clipDepth = 0;
    }
}

- (void)pushRoundedClipRect:(simd_float4)rect radius:(float)radius {
    [self _pushClipRect:rect radius:radius];
}

- (void)popRoundedClipRect {
    [self popClipRect];
}

- (simd_float4)currentClipRect {
    if (_clipDepth > 0) {
        return _clipStack[_clipDepth <= MF_MAX_CLIP_STACK ? (_clipDepth - 1) : (MF_MAX_CLIP_STACK - 1)].rect;
    }
    return simd_make_float4(0.0f, 0.0f, _vpW, _vpH);
}

- (float)currentClipRadius {
    if (_clipDepth > 0) {
        return _clipStack[_clipDepth <= MF_MAX_CLIP_STACK ? (_clipDepth - 1) : (MF_MAX_CLIP_STACK - 1)].radius;
    }
    return 0.0f;
}

- (void)_activeRoundedClipRect:(simd_float4 *)outRect params:(simd_float4 *)outParams {
    float rad = [self currentClipRadius];
    if (_clipDepth > 0 && rad > 0.01f) {
        *outRect = [self currentClipRect];
        *outParams = simd_make_float4(rad, 0.0f, 0.0f, 0.0f);
    } else {
        *outRect = simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f);
        *outParams = simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f);
    }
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

- (void)_evictTextCacheTail {
    int16_t slot = _textLruTail;
    if (slot == MF_TEXT_IDX_NONE) return;
    [self _textLruRemove:slot];
    [self _textHashDelete:_textCache[slot].key slot:slot];
    if (_textCacheBytes >= _textCache[slot].tex_bytes) {
        _textCacheBytes -= _textCache[slot].tex_bytes;
    } else {
        _textCacheBytes = 0;
    }
    _textCache[slot].tex = nil;
    _textCache[slot].tex_bytes = 0;
    _textCache[slot].occupied = 0;
    _textCache[slot].key = 0;
    _textCache[slot].next = _textFreeHead;
    _textFreeHead = slot;
    if (_textCacheCount > 0) _textCacheCount--;
    atomic_fetch_add_explicit(&_textCacheEvictions, 1, memory_order_relaxed);
}

- (void)purgeTextCache {
    for (uint32_t i = 0; i < MF_TEXT_HASH_SIZE; i++) {
        _textHash[i] = MF_TEXT_IDX_NONE;
    }
    for (int i = 0; i < MF_TEXT_CACHE_CAP; i++) {
        _textCache[i].tex = nil;
        _textCache[i].tex_bytes = 0;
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
    _textCacheBytes = 0;
}

- (void)releaseUnusedTargets {
    _sceneTex = nil;
    _blurHalfTex = nil;
    _blurQuarterTex = nil;
    _blurTexW = 0;
    _blurTexH = 0;
    _blurIdleFrames = 0;
}

/* =========================================================================
 * Pointer & Keyboard Forwarding (Cocoa bottom-left -> Top-left logical pts)
 * ========================================================================= */
- (NSPoint)toTopLeft:(NSEvent *)e {
    if (!_view || !e) return NSZeroPoint;
    NSPoint p = [_view convertPoint:e.locationInWindow fromView:nil];
    float h = (float)_view.bounds.size.height;
    return NSMakePoint(p.x, h - p.y);
}

- (void)_handleMouseDown:(NSEvent *)e {
    _mousePos = [self toTopLeft:e];
    _mouseDown = YES;
    float p = (e.pressure > 0.0f) ? e.pressure : 1.0f;
    _lastPointerPressure = p;
    [self _recordPointerSampleX:(float)_mousePos.x y:(float)_mousePos.y pressure:p kind:1];
    if ([_delegate respondsToSelector:@selector(metalContext:mouseDownAt:pressure:)]) {
        [_delegate metalContext:self mouseDownAt:_mousePos pressure:p];
    } else if ([_delegate respondsToSelector:@selector(metalContext:mouseDownAt:)]) {
        [_delegate metalContext:self mouseDownAt:_mousePos];
    }
    [self wake];
}

- (void)_handleMouseDragged:(NSEvent *)e {
    _mousePos = [self toTopLeft:e];
    float p = (e.pressure > 0.0f) ? e.pressure : 1.0f;
    _lastPointerPressure = p;
    [self _recordPointerSampleX:(float)_mousePos.x y:(float)_mousePos.y pressure:p kind:2];
    if ([_delegate respondsToSelector:@selector(metalContext:mouseDraggedAt:pressure:)]) {
        [_delegate metalContext:self mouseDraggedAt:_mousePos pressure:p];
    } else if ([_delegate respondsToSelector:@selector(metalContext:mouseDraggedAt:)]) {
        [_delegate metalContext:self mouseDraggedAt:_mousePos];
    }
    [self wake];
}

- (void)_handleMouseUp:(NSEvent *)e {
    _mousePos = [self toTopLeft:e];
    _mouseDown = NO;
    float p = (e.pressure > 0.0f) ? e.pressure : 0.0f;
    _lastPointerPressure = p;
    [self _recordPointerSampleX:(float)_mousePos.x y:(float)_mousePos.y pressure:p kind:3];
    if ([_delegate respondsToSelector:@selector(metalContext:mouseUpAt:)])
        [_delegate metalContext:self mouseUpAt:_mousePos];
    [self wake];
}

- (void)_handleMouseMoved:(NSEvent *)e {
    /* Recover cleanly if a mouseUp occurred outside our window or during a modal/AppKit menu loop */
    if (_mouseDown && (([NSEvent pressedMouseButtons] & 1u) == 0)) {
        [self _handleMouseUp:e];
    }
    _mousePos = [self toTopLeft:e];
    float p = (e.pressure > 0.0f) ? e.pressure : 0.0f;
    _lastPointerPressure = p;
    [self _recordPointerSampleX:(float)_mousePos.x y:(float)_mousePos.y pressure:p kind:0];
    if ([_delegate respondsToSelector:@selector(metalContext:mouseMovedAt:)])
        [_delegate metalContext:self mouseMovedAt:_mousePos];
    [self wake];
}

- (void)_handleMouseExited:(NSEvent *)e {
    (void)e;
    if (!_mouseDown) {
        _mousePos = NSMakePoint(-1e6, -1e6);
        _lastPointerPressure = 0.0f;
        if ([_delegate respondsToSelector:@selector(metalContext:mouseMovedAt:)])
            [_delegate metalContext:self mouseMovedAt:_mousePos];
        [self wake];
    }
}

- (void)_handleScroll:(NSEvent *)e {
    _mousePos = [self toTopLeft:e];
    if ([_delegate respondsToSelector:@selector(metalContext:scrollWithEvent:at:)]) {
        [_delegate metalContext:self scrollWithEvent:e at:_mousePos];
    } else if ([_delegate respondsToSelector:@selector(metalContext:scrollDeltaY:at:)]) {
        [_delegate metalContext:self scrollDeltaY:e.scrollingDeltaY at:_mousePos];
    }
    [self wake];
}

- (void)_handleMagnify:(NSEvent *)e {
    _mousePos = [self toTopLeft:e];
    if ([_delegate respondsToSelector:@selector(metalContext:magnify:at:)]) {
        [_delegate metalContext:self magnify:e.magnification at:_mousePos];
    }
    [self wake];
}

- (void)_handleKeyDown:(NSEvent *)e {
    if ([_delegate respondsToSelector:@selector(metalContext:keyDownWithEvent:)])
        [_delegate metalContext:self keyDownWithEvent:e];
    [self wake];
}

/* =========================================================================
 * Cached CTFontRef & Shelf-Packed 2048x2048 R8 Glyph Atlas Engine
 * ========================================================================= */
static NSFont *mf_font_base(MfFontKind fk, float sz, BOOL bold) {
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
    return base;
}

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
    return mf_font_with_cascade(mf_font_base(fk, sz, bold), bold);
}

- (MfCachedFont *)_cachedFontForKind:(MfFontKind)fk size:(float)sz bold:(BOOL)bold {
    uint32_t qsz = (uint32_t)lroundf(fmaxf(1.0f, sz) * 4.0f);
    if (qsz > 4095u) qsz = 4095u;
    uint32_t key = (((uint32_t)fk & 7u) << 24) | ((bold ? 1u : 0u) << 23) | qsz;
    int lruIdx = 0;
    uint64_t oldestUse = UINT64_MAX;
    for (int i = 0; i < _fontCacheCount; i++) {
        if (_fontCache[i].occupied && _fontCache[i].key == key && _fontCache[i].ct_font) {
            _fontCache[i].last_use = ++_fontUseClock;
            return &_fontCache[i];
        }
        if (!_fontCache[i].occupied) {
            lruIdx = i;
            oldestUse = 0;
        } else if (_fontCache[i].last_use < oldestUse) {
            oldestUse = _fontCache[i].last_use;
            lruIdx = i;
        }
    }
    float effSz = (float)qsz * 0.25f;
    NSFont *nsFont = mf_font_base(fk, effSz, bold);
    if (!nsFont) return NULL;
    CTFontRef ctFont = (__bridge CTFontRef)nsFont;
    if (!ctFont) return NULL;

    int slot = (_fontCacheCount < MF_FONT_CACHE_CAP) ? _fontCacheCount++ : lruIdx;
    MfCachedFont *cf = &_fontCache[slot];
    if (cf->occupied && cf->ct_font) {
        CFRelease(cf->ct_font);
        cf->ct_font = NULL;
        cf->occupied = 0;
    }
    CFRetain(ctFont);

    cf->key      = key;
    cf->last_use = ++_fontUseClock;
    cf->ct_font  = ctFont;
    cf->ascent   = (float)CTFontGetAscent(ctFont);
    cf->descent  = (float)CTFontGetDescent(ctFont);
    cf->leading  = (float)CTFontGetLeading(ctFont);
    cf->occupied = 1;

    UniChar asciiChars[95];
    CGGlyph glyphs[95];
    CGSize  advs[95];
    for (int i = 0; i < 95; i++) asciiChars[i] = (UniChar)(32 + i);
    CTFontGetGlyphsForCharacters(ctFont, asciiChars, glyphs, 95);
    CTFontGetAdvancesForGlyphs(ctFont, kCTFontOrientationDefault, glyphs, advs, 95);
    for (int i = 0; i < 95; i++) {
        cf->ascii_glyphs[i]   = glyphs[i];
        cf->ascii_advances[i] = (float)advs[i].width;
    }
    cf->ascii_glyphs[95]   = 0;
    cf->ascii_advances[95] = 0.0f;
    return cf;
}

- (BOOL)_atlasPackWidth:(uint16_t)w height:(uint16_t)h outX:(uint16_t *)outX outY:(uint16_t *)outY {
    uint16_t pw = (uint16_t)(w + 1u); /* 1px gutter prevents bilinear neighbor bleed */
    uint16_t ph = (uint16_t)(h + 1u);
    if (pw >= MF_ATLAS_SIZE || ph >= MF_ATLAS_SIZE) return NO;

    /* Pass 1: Best tight-fit existing shelf */
    int bestShelf = -1;
    uint16_t bestWaste = 0xFFFFu;
    for (int i = 0; i < _atlasShelfCount; i++) {
        MfAtlasShelf *s = &_atlasShelves[i];
        if (s->height >= ph && (uint32_t)s->x_cur + (uint32_t)pw <= (uint32_t)MF_ATLAS_SIZE) {
            uint16_t waste = (uint16_t)(s->height - ph);
            if (waste <= 8u && waste < bestWaste) {
                bestWaste = waste;
                bestShelf = i;
                if (waste == 0u) break;
            }
        }
    }
    if (bestShelf >= 0) {
        MfAtlasShelf *s = &_atlasShelves[bestShelf];
        *outX = s->x_cur;
        *outY = s->y;
        s->x_cur = (uint16_t)(s->x_cur + pw);
        _atlasUsedPixels += (uint64_t)pw * (uint64_t)ph;
        return YES;
    }

    /* Pass 2: Open a new shelf */
    if (_atlasShelfCount < MF_ATLAS_MAX_SHELVES &&
        (uint32_t)_atlasNextY + (uint32_t)ph <= (uint32_t)MF_ATLAS_SIZE) {
        MfAtlasShelf *s = &_atlasShelves[_atlasShelfCount++];
        s->y = _atlasNextY;
        s->height = ph;
        s->x_cur = (uint16_t)(1u + pw);
        _atlasNextY = (uint16_t)(_atlasNextY + ph);
        *outX = 1u;
        *outY = s->y;
        _atlasUsedPixels += (uint64_t)pw * (uint64_t)ph;
        return YES;
    }

    /* Pass 3: Fallback any shelf that fits */
    for (int i = 0; i < _atlasShelfCount; i++) {
        MfAtlasShelf *s = &_atlasShelves[i];
        if (s->height >= ph && (uint32_t)s->x_cur + (uint32_t)pw <= (uint32_t)MF_ATLAS_SIZE) {
            *outX = s->x_cur;
            *outY = s->y;
            s->x_cur = (uint16_t)(s->x_cur + pw);
            _atlasUsedPixels += (uint64_t)pw * (uint64_t)ph;
            return YES;
        }
    }
    return NO;
}

- (const MfAtlasGlyph *)_getOrRasterizeGlyph:(CGGlyph)gid
                                        font:(MfCachedFont *)cf
                                    fontKind:(MfFontKind)fk
                                         qsz:(uint32_t)qsz
                                        bold:(BOOL)bold
                              subpixelBucket:(uint8_t)subBucket {
    if (!_atlasTex || !_atlasGlyphs || !_atlasHash || !_glyphScratchCG || !cf || !cf->ct_font) return NULL;
    uint32_t qsc = (uint32_t)lroundf(fmaxf(1.0f, _scale) * 2.0f);
    if (qsc > 15u) qsc = 15u;

    uint64_t key = ((uint64_t)((uint32_t)fk & 7u) << 35) |
                   ((uint64_t)(bold ? 1u : 0u) << 34) |
                   ((uint64_t)(qsc & 15u) << 30) |
                   ((uint64_t)(qsz & 4095u) << 18) |
                   ((uint64_t)(subBucket & 3u) << 16) |
                   (uint64_t)gid;

    uint32_t pos = mf_atlas_hash_bucket(key);
    while (_atlasHash[pos] != MF_ATLAS_IDX_NONE) {
        int32_t slot = _atlasHash[pos];
        if (_atlasGlyphs[slot].occupied && _atlasGlyphs[slot].key == key) {
            atomic_fetch_add_explicit(&_atlasHits, 1, memory_order_relaxed);
            return &_atlasGlyphs[slot];
        }
        pos = (pos + 1u) & MF_ATLAS_HASH_MASK;
    }

    atomic_fetch_add_explicit(&_atlasMisses, 1, memory_order_relaxed);
    if (_atlasGlyphCount >= MF_ATLAS_GLYPH_CAP) {
        _atlasNeedsReset = YES;
        return NULL;
    }

    CGRect bb = CTFontGetBoundingRectsForGlyphs(cf->ct_font, kCTFontOrientationDefault, &gid, NULL, 1);
    if (bb.size.width <= 0.001 || bb.size.height <= 0.001) {
        /* Whitespace / zero-ink glyph: record in hash table without consuming atlas pixels */
        int32_t slot = (int32_t)_atlasGlyphCount++;
        MfAtlasGlyph *g = &_atlasGlyphs[slot];
        memset(g, 0, sizeof(*g));
        g->key = key;
        g->occupied = 1;
        g->is_empty = 1;
        _atlasHash[pos] = slot;
        return g;
    }

    float scale = fmaxf(1.0f, _scale);
    float subpx = (float)subBucket * 0.25f;
    float minX = floorf((float)bb.origin.x * scale) - 1.0f;
    float maxX = ceilf((float)(bb.origin.x + bb.size.width) * scale + subpx) + 1.0f;
    float minY = floorf((float)bb.origin.y * scale) - 1.0f;
    float maxY = ceilf((float)(bb.origin.y + bb.size.height) * scale) + 1.0f;
    int pxW = (int)(maxX - minX);
    int pxH = (int)(maxY - minY);
    if (pxW <= 0 || pxH <= 0) {
        int32_t slot = (int32_t)_atlasGlyphCount++;
        MfAtlasGlyph *g = &_atlasGlyphs[slot];
        memset(g, 0, sizeof(*g));
        g->key = key;
        g->occupied = 1;
        g->is_empty = 1;
        _atlasHash[pos] = slot;
        return g;
    }
    if (pxW > MF_GLYPH_SCRATCH_W || pxH > MF_GLYPH_SCRATCH_H) {
        return NULL; /* Giant glyph -> fallback to CoreText texture */
    }

    uint16_t ax = 0, ay = 0;
    if (![self _atlasPackWidth:(uint16_t)pxW height:(uint16_t)pxH outX:&ax outY:&ay]) {
        _atlasNeedsReset = YES;
        return NULL;
    }

    /* Zero ONLY the dirty glyph sub-rectangle in reusable scratch buffer (zero heap allocs) */
    for (int row = 0; row < pxH; row++) {
        memset(_glyphScratchBuf + (size_t)row * MF_GLYPH_SCRATCH_W, 0, (size_t)pxW);
    }

    CGContextSaveGState(_glyphScratchCG);
    CGContextSetGrayFillColor(_glyphScratchCG, 1.0, 1.0);
    CGContextSetAllowsAntialiasing(_glyphScratchCG, true);
    CGContextSetShouldAntialias(_glyphScratchCG, true);
    CGContextSetAllowsFontSmoothing(_glyphScratchCG, true);
    CGContextSetShouldSmoothFonts(_glyphScratchCG, true);
    CGContextSetAllowsFontSubpixelPositioning(_glyphScratchCG, true);
    CGContextSetShouldSubpixelPositionFonts(_glyphScratchCG, true);
    CGContextSetAllowsFontSubpixelQuantization(_glyphScratchCG, false);
    CGContextSetShouldSubpixelQuantizeFonts(_glyphScratchCG, false);
    CGContextTranslateCTM(_glyphScratchCG, 0.0, (CGFloat)(MF_GLYPH_SCRATCH_H - pxH));
    CGContextScaleCTM(_glyphScratchCG, (CGFloat)scale, (CGFloat)scale);
    CGPoint drawPos = CGPointMake((CGFloat)((-minX + subpx) / scale), (CGFloat)(-minY / scale));
    CTFontDrawGlyphs(cf->ct_font, &gid, &drawPos, 1, _glyphScratchCG);
    CGContextRestoreGState(_glyphScratchCG);

    [_atlasTex replaceRegion:MTLRegionMake2D(ax, ay, (NSUInteger)pxW, (NSUInteger)pxH)
                 mipmapLevel:0
                   withBytes:_glyphScratchBuf
                 bytesPerRow:MF_GLYPH_SCRATCH_W];

    int32_t slot = (int32_t)_atlasGlyphCount++;
    MfAtlasGlyph *g = &_atlasGlyphs[slot];
    g->key       = key;
    g->atlas_x   = ax;
    g->atlas_y   = ay;
    g->atlas_w   = (uint16_t)pxW;
    g->atlas_h   = (uint16_t)pxH;
    g->bearing_x = minX / scale;
    g->bearing_y = -maxY / scale;
    g->pt_w      = (float)pxW / scale;
    g->pt_h      = (float)pxH / scale;
    g->occupied  = 1;
    g->is_empty  = 0;
    _atlasHash[pos] = slot;
    return g;
}

- (BOOL)_tryDrawAtlasText:(const char *)utf8 len:(size_t)len
                        x:(float)x y:(float)y align:(MfTextAlign)align
                     font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold
                    color:(simd_float4)color alpha:(float)alpha
                     clip:(simd_float4)clip cullRect:(simd_float4)cullRect
                  overlay:(BOOL)ov {
    if (fk == MF_FONT_ARABIC || sz > 72.0f || sz < 4.0f || ![self _ensureGlyphAtlas]) {
        return NO;
    }

    BOOL isAscii = mf_simd_is_ascii((const uint8_t *)utf8, len) ? YES : NO;
    if (isAscii) {
        /* Reject ASCII control characters (tabs/newlines) to CoreText fallback */
        for (size_t i = 0; i < len; i++) {
            unsigned char c = (unsigned char)utf8[i];
            if (c < 0x20u || c == 0x7Fu) return NO;
        }
    } else {
        /* Nanosecond script check: complex scripts go straight to CoreText BGRA8 */
        MfScriptInfo si = mf_utf8_analyze(utf8, len);
        if (si.has_arabic || si.has_rtl || si.has_combining_marks || si.has_emoji) {
            return NO;
        }
        if (len > 512) return NO;
    }

    MfCachedFont *cf = [self _cachedFontForKind:fk size:sz bold:bold];
    if (!cf || !cf->ct_font) return NO;

    uint32_t qsz = (uint32_t)lroundf(fmaxf(1.0f, sz) * 4.0f);
    if (qsz > 4095u) qsz = 4095u;
    float scale = fmaxf(1.0f, _scale);
    float invAtlas = 1.0f / (float)MF_ATLAS_SIZE;
    float lineTop = y - 0.5f * (cf->ascent + cf->descent + cf->leading) - 4.0f;
    float lineBot = y + 0.5f * (cf->ascent + cf->descent + cf->leading) + 4.0f;
    float baselineY = y + 0.5f * (cf->ascent - cf->descent + cf->leading);
    float snappedBaseY = roundf(baselineY * scale) / scale;

    uint8_t hasClip = (_clipDepth > 0) ? 1 : 0;
    simd_float4 hwClip = hasClip ? [self currentClipRect] : simd_make_float4(0, 0, 0, 0);
    simd_float4 rclipRect, rclipParams;
    [self _activeRoundedClipRect:&rclipRect params:&rclipParams];
    simd_float4 rgba = simd_make_float4(color.x, color.y, color.z, color.w * alpha);

    if (isAscii) {
        float totalAdv = 0.0f;
        for (size_t i = 0; i < len; i++) {
            unsigned char c = (unsigned char)utf8[i];
            totalAdv += cf->ascii_advances[c - 32u];
        }
        float startX = x;
        if (align == MF_ALIGN_CENTER) startX = x - totalAdv * 0.5f;
        else if (align == MF_ALIGN_RIGHT) startX = x - totalAdv;

        if (mf_aabb_outside_clip(startX - 2.0f, lineTop, startX + totalAdv + 2.0f, lineBot, cullRect)) {
            _curCulledCount++;
            return YES;
        }

        /* Save queue watermarks so if atlas runs out mid-string we cleanly roll back to CoreText */
        int savedN = ov ? _ovGlyphN : _glyphN;
        int savedBN = ov ? _ovGlyphBatchN : _glyphBatchN;
        uint32_t savedLastCount = (savedBN > 0)
            ? (ov ? _ovGlyphBatches[savedBN - 1].count : _glyphBatches[savedBN - 1].count)
            : 0;

        float penX = startX;
        for (size_t i = 0; i < len; i++) {
            unsigned char c = (unsigned char)utf8[i];
            CGGlyph gid = cf->ascii_glyphs[c - 32u];
            float adv = cf->ascii_advances[c - 32u];
            if (gid == 0) {
                penX += adv;
                continue;
            }
            float penPx = penX * scale;
            float intPx = floorf(penPx);
            uint8_t subBucket = (uint8_t)fmaxf(0.0f, fminf(3.0f, floorf((penPx - intPx) * 4.0f)));
            const MfAtlasGlyph *g = [self _getOrRasterizeGlyph:gid font:cf fontKind:fk qsz:qsz bold:bold subpixelBucket:subBucket];
            if (!g) {
                /* Roll back partial string and let CoreText handle it */
                if (ov) {
                    _ovGlyphN = savedN;
                    _ovGlyphBatchN = savedBN;
                    if (savedBN > 0) _ovGlyphBatches[savedBN - 1].count = savedLastCount;
                } else {
                    _glyphN = savedN;
                    _glyphBatchN = savedBN;
                    if (savedBN > 0) _glyphBatches[savedBN - 1].count = savedLastCount;
                }
                return NO;
            }
            if (!g->is_empty) {
                float gx = (intPx / scale) + g->bearing_x;
                float gy = snappedBaseY + g->bearing_y;
                if (!mf_aabb_outside_clip(gx, gy, gx + g->pt_w, gy + g->pt_h, cullRect)) {
                    MfGlyphInstance inst = {
                        simd_make_float4(gx, gy, g->pt_w, g->pt_h),
                        simd_make_float4((float)g->atlas_x * invAtlas,
                                         (float)g->atlas_y * invAtlas,
                                         (float)(g->atlas_x + g->atlas_w) * invAtlas,
                                         (float)(g->atlas_y + g->atlas_h) * invAtlas),
                        rgba,
                        clip,
                        rclipRect,
                        rclipParams
                    };
                    if (ov) {
                        if (_ovGlyphN < MF_MAX_OV_ATLAS_GLYPHS &&
                            mf_clip_batch_append(_ovGlyphBatches, &_ovGlyphBatchN, MF_MAX_CLIP_BATCHES, (uint32_t)_ovGlyphN, hasClip, hwClip)) {
                            _ovGlyphs[_ovGlyphN++] = inst;
                        }
                    } else {
                        if (_glyphN < MF_MAX_ATLAS_GLYPHS &&
                            mf_clip_batch_append(_glyphBatches, &_glyphBatchN, MF_MAX_CLIP_BATCHES, (uint32_t)_glyphN, hasClip, hwClip)) {
                            _glyphs[_glyphN++] = inst;
                        }
                    }
                } else {
                    _curCulledCount++;
                }
            }
            penX += adv;
        }
        return YES;
    }

    /* Non-ASCII single-run BMP path (Latin-1, punctuation `·`, `…`, `—`, arrows if in primary font) */
    UniChar u16[256];
    int count = mf_utf8_to_utf16_bmp(utf8, len, u16, 256);
    if (count <= 0) return NO;

    CGGlyph glyphs[256];
    if (!CTFontGetGlyphsForCharacters(cf->ct_font, u16, glyphs, (CFIndex)count)) {
        /* At least one character needs cascade fallback (e.g. AppleSymbols / PingFang) -> CoreText BGRA8 */
        return NO;
    }
    CGSize advs[256];
    CTFontGetAdvancesForGlyphs(cf->ct_font, kCTFontOrientationDefault, glyphs, advs, (CFIndex)count);

    float totalAdv = 0.0f;
    for (int i = 0; i < count; i++) totalAdv += (float)advs[i].width;

    float startX = x;
    if (align == MF_ALIGN_CENTER) startX = x - totalAdv * 0.5f;
    else if (align == MF_ALIGN_RIGHT) startX = x - totalAdv;

    if (mf_aabb_outside_clip(startX - 2.0f, lineTop, startX + totalAdv + 2.0f, lineBot, cullRect)) {
        _curCulledCount++;
        return YES;
    }

    int savedN = ov ? _ovGlyphN : _glyphN;
    int savedBN = ov ? _ovGlyphBatchN : _glyphBatchN;
    uint32_t savedLastCount = (savedBN > 0)
        ? (ov ? _ovGlyphBatches[savedBN - 1].count : _glyphBatches[savedBN - 1].count)
        : 0;

    float penX = startX;
    for (int i = 0; i < count; i++) {
        CGGlyph gid = glyphs[i];
        float adv = (float)advs[i].width;
        float penPx = penX * scale;
        float intPx = floorf(penPx);
        uint8_t subBucket = (uint8_t)fmaxf(0.0f, fminf(3.0f, floorf((penPx - intPx) * 4.0f)));
        const MfAtlasGlyph *g = [self _getOrRasterizeGlyph:gid font:cf fontKind:fk qsz:qsz bold:bold subpixelBucket:subBucket];
        if (!g) {
            if (ov) {
                _ovGlyphN = savedN;
                _ovGlyphBatchN = savedBN;
                if (savedBN > 0) _ovGlyphBatches[savedBN - 1].count = savedLastCount;
            } else {
                _glyphN = savedN;
                _glyphBatchN = savedBN;
                if (savedBN > 0) _glyphBatches[savedBN - 1].count = savedLastCount;
            }
            return NO;
        }
        if (!g->is_empty) {
            float gx = (intPx / scale) + g->bearing_x;
            float gy = snappedBaseY + g->bearing_y;
            if (!mf_aabb_outside_clip(gx, gy, gx + g->pt_w, gy + g->pt_h, cullRect)) {
                MfGlyphInstance inst = {
                    simd_make_float4(gx, gy, g->pt_w, g->pt_h),
                    simd_make_float4((float)g->atlas_x * invAtlas,
                                     (float)g->atlas_y * invAtlas,
                                     (float)(g->atlas_x + g->atlas_w) * invAtlas,
                                     (float)(g->atlas_y + g->atlas_h) * invAtlas),
                    rgba,
                    clip,
                    rclipRect,
                    rclipParams
                };
                if (ov) {
                    if (_ovGlyphN < MF_MAX_OV_ATLAS_GLYPHS &&
                        mf_clip_batch_append(_ovGlyphBatches, &_ovGlyphBatchN, MF_MAX_CLIP_BATCHES, (uint32_t)_ovGlyphN, hasClip, hwClip)) {
                        _ovGlyphs[_ovGlyphN++] = inst;
                    }
                } else {
                    if (_glyphN < MF_MAX_ATLAS_GLYPHS &&
                        mf_clip_batch_append(_glyphBatches, &_glyphBatchN, MF_MAX_CLIP_BATCHES, (uint32_t)_glyphN, hasClip, hwClip)) {
                        _glyphs[_glyphN++] = inst;
                    }
                }
            } else {
                _curCulledCount++;
            }
        }
        penX += adv;
    }
    return YES;
}

/* =========================================================================
 * Full UTF-8 Retina CoreText LRU Text Engine (Arabic RTL + Harakat + CJK + Emoji)
 * ========================================================================= */
- (float)measureTextWidth:(const char *)utf8 font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold {
    if (!utf8 || !*utf8 || !isfinite(sz) || sz <= 0.0f) return 0.0f;
    size_t len = strlen(utf8);

    /* Nanosecond zero-alloc ASCII fast path via cached CTFont advances */
    if (fk != MF_FONT_ARABIC && mf_simd_is_ascii((const uint8_t *)utf8, len)) {
        BOOL printable = YES;
        for (size_t i = 0; i < len; i++) {
            unsigned char c = (unsigned char)utf8[i];
            if (c < 0x20u || c == 0x7Fu) { printable = NO; break; }
        }
        if (printable) {
            MfCachedFont *cf = [self _cachedFontForKind:fk size:sz bold:bold];
            if (cf) {
                float total = 0.0f;
                for (size_t i = 0; i < len; i++) {
                    total += cf->ascii_advances[(unsigned char)utf8[i] - 32u];
                }
                return total;
            }
        }
    }

    NSString *str = [NSString stringWithUTF8String:utf8];
    if (!str) return 0.0f;
    MfScriptInfo si = mf_utf8_analyze(utf8, len);
    NSFont *font = [self fontForKind:(si.rtl_dominant && fk == MF_FONT_SANS ? MF_FONT_ARABIC : fk) size:sz bold:bold];
    if (!_paraNat) {
        _paraNat = [[NSMutableParagraphStyle alloc] init];
        _paraNat.baseWritingDirection = NSWritingDirectionNatural;
    }
    if (!_paraRtl) {
        _paraRtl = [[NSMutableParagraphStyle alloc] init];
        _paraRtl.baseWritingDirection = NSWritingDirectionRightToLeft;
    }
    if (!_textAttrs) {
        _textAttrs = [[NSMutableDictionary alloc] initWithCapacity:4];
    }
    _textAttrs[NSFontAttributeName] = font;
    _textAttrs[NSParagraphStyleAttributeName] = si.rtl_dominant ? _paraRtl : _paraNat;
    [_textAttrs removeObjectForKey:NSForegroundColorAttributeName];
    NSAttributedString *as = [[NSAttributedString alloc] initWithString:str attributes:_textAttrs];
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
    if (!_paraNat) {
        _paraNat = [[NSMutableParagraphStyle alloc] init];
        _paraNat.baseWritingDirection = NSWritingDirectionNatural;
    }
    if (!_paraRtl) {
        _paraRtl = [[NSMutableParagraphStyle alloc] init];
        _paraRtl.baseWritingDirection = NSWritingDirectionRightToLeft;
    }
    if (!_textAttrs) {
        _textAttrs = [[NSMutableDictionary alloc] initWithCapacity:4];
    }
    _textAttrs[NSFontAttributeName] = font;
    _textAttrs[NSForegroundColorAttributeName] = nsc;
    _textAttrs[NSParagraphStyleAttributeName] = si.rtl_dominant ? _paraRtl : _paraNat;

    NSAttributedString *as = [[NSAttributedString alloc] initWithString:ns attributes:_textAttrs];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)as);
    CGFloat asc = 0, desc = 0, lead = 0;
    double adv = CTLineGetTypographicBounds(line, &asc, &desc, &lead);
    CGRect glyphB = CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds);
    CGFloat maxAsc  = fmax(asc, CGRectGetMaxY(glyphB));
    CGFloat maxDesc = fmax(desc, -CGRectGetMinY(glyphB));
    float scale = fmaxf(1.0f, _scale);
    float padX = 3.0f;
    float padY = (si.has_arabic || si.has_combining_marks) ? 5.0f : 2.5f;
    float ptW = fmaxf(4.0f, ceilf((float)fmax(adv, CGRectGetMaxX(glyphB))) + padX * 2.0f);
    float ptH = fmaxf(4.0f, ceilf((float)(maxAsc + maxDesc + lead)) + padY * 2.0f);
    int pxW = (int)ceilf(ptW * scale);
    int pxH = (int)ceilf(ptH * scale);
    if (pxW > 4096) { pxW = 4096; ptW = (float)pxW / scale; }
    if (pxH > 512)  { pxH = 512;  ptH = (float)pxH / scale; }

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

    CGColorSpaceRef cs = _rgbCS;
    CGContextRef cg = cs ? CGBitmapContextCreate(buf, (size_t)pxW, (size_t)pxH, 8, bpr, cs,
                                                 (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little))
                         : NULL;
    if (!cg) {
        CFRelease(line);
        if (heapFallback) free(buf);
        else mf_frame_arena_rewind(&_frameArena, arenaMark);
        return NULL;
    }
    CGContextScaleCTM(cg, scale, scale);
    CGContextSetShouldSmoothFonts(cg, true);
    CGContextSetAllowsFontSmoothing(cg, true);
    CGContextSetTextPosition(cg, padX, maxDesc + padY);
    CTLineDraw(line, cg);
    CGContextRelease(cg);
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

    /* Enforce VRAM byte cap before inserting new texture */
    while (_textCacheCount > 0 && (_textCacheBytes + bytesNeeded > _textCacheMaxBytes) &&
           _textLruTail != MF_TEXT_IDX_NONE) {
        [self _evictTextCacheTail];
    }

    int16_t slot = MF_TEXT_IDX_NONE;
    if (_textFreeHead != MF_TEXT_IDX_NONE) {
        slot = _textFreeHead;
        _textFreeHead = _textCache[slot].next;
        _textCacheCount++;
    } else {
        /* O(1) LRU tail eviction + tombstone-free backward-shift hash removal */
        [self _evictTextCacheTail];
        slot = _textFreeHead;
        _textFreeHead = _textCache[slot].next;
        _textCacheCount++;
    }

    MfTextCacheEntry *e = &_textCache[slot];
    e->key = h;
    e->last_frame = _frameId;
    e->pt_w = ptW;
    e->pt_h = ptH;
    e->tex_bytes = bytesNeeded;
    e->tex = tex;
    e->prev = MF_TEXT_IDX_NONE;
    e->next = MF_TEXT_IDX_NONE;
    e->occupied = 1;
    _textCacheBytes += bytesNeeded;
    [self _textHashInsert:h slot:slot];
    [self _textLruPushFront:slot];
    return e;
}

/* =========================================================================
 * GPU Primitive Queueing API (with CPU Frustum/Clip Culling + Scissor Batches)
 * ========================================================================= */
- (void)drawRect:(simd_float4)rect style:(MfRectStyle)st clip:(simd_float4)clip overlay:(BOOL)ov {
    if (!mf_is_finite_f4(rect) || rect.z <= 0.0f || rect.w <= 0.0f) return;
    if (!mf_is_finite_f4(st.fill)) return;
    if (!mf_is_finite_f4(st.secondary)) st.secondary = st.fill;
    if (!mf_is_finite_f4(st.border))    st.border = simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f);
    if (!mf_is_finite_f4(st.extra))     st.extra = simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f);
    if (!mf_is_finite_f4(clip))         clip = mf_no_clip();
    if (!isfinite(st.radius))           st.radius = 0.0f;
    if (!isfinite(st.border_width))     st.border_width = 0.0f;
    if (!isfinite(st.softness))         st.softness = 0.8f;

    simd_float4 cullRect = [self currentClipRect];
    if (clip.z > 0.0f && clip.w > 0.0f) {
        cullRect = mf_rect_intersect(cullRect, clip);
    }
    float softness = st.softness > 0.0f ? st.softness : 0.8f;
    float pad = fmaxf(2.5f, softness * 2.5f + 3.0f);
    if (st.mode == MF_MAT_SHADOW)     pad = fmaxf(pad, st.extra.x * 2.2f + 8.0f);
    if (st.mode == MF_MAT_HALO_PULSE) pad = fmaxf(pad, 14.0f);
    if (st.mode == MF_MAT_SQUIGGLE) {
        float amp = st.extra.y > 0.0f ? st.extra.y : 1.5f;
        float thk = st.extra.z > 0.0f ? st.extra.z : 1.25f;
        pad = fmaxf(pad, amp + thk + 2.0f);
    }
    if (mf_aabb_outside_clip(rect.x - pad, rect.y - pad,
                             rect.x + rect.z + pad, rect.y + rect.w + pad, cullRect)) {
        _curCulledCount++;
        return;
    }

    uint8_t isBackdrop = (st.mode == MF_MAT_BACKDROP_BLUR) ? 1 : 0;
    if (isBackdrop) {
        _hasBackdropBlur = YES;
        if (!ov) _hasBaseBackdropBlur = YES;
        float bs = (st.extra.x > 0.01f) ? st.extra.x : 1.5f;
        if (bs > _frameBlurStrength) _frameBlurStrength = bs;
    }

    uint8_t hasClip = (_clipDepth > 0) ? 1 : 0;
    simd_float4 hwClip = hasClip ? [self currentClipRect] : simd_make_float4(0, 0, 0, 0);
    simd_float4 rclipRect, rclipParams;
    [self _activeRoundedClipRect:&rclipRect params:&rclipParams];

    if (![self _ensureSdfQueueForOverlay:ov]) return;
    MfSdfInstance inst = {
        rect, st.fill, st.secondary, st.border,
        simd_make_float4(st.radius, st.border_width, softness, (float)st.mode),
        st.extra, clip, rclipRect, rclipParams
    };
    if (ov) {
        if (_ovSdfN < MF_MAX_OV_SDF &&
            mf_clip_batch_append_ex(_ovSdfBatches, &_ovSdfBatchN, MF_MAX_CLIP_BATCHES, (uint32_t)_ovSdfN, hasClip, isBackdrop, hwClip)) {
            _ovSdf[_ovSdfN++] = inst;
        }
    } else {
        if (_sdfN < MF_MAX_SDF &&
            mf_clip_batch_append_ex(_sdfBatches, &_sdfBatchN, MF_MAX_CLIP_BATCHES, (uint32_t)_sdfN, hasClip, isBackdrop, hwClip)) {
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
    if (!isfinite(elev)) elev = 0.0f;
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
    if (!isfinite(p01) || !isfinite(rw)) return;
    MfRectStyle st = {
        .fill = fill, .secondary = track, .border = simd_make_float4(0),
        .radius = 0.0f, .border_width = 0.0f, .softness = 0.8f,
        .mode = MF_MAT_RADIAL_RING,
        .extra = simd_make_float4(p01, rw, 0, 0)
    };
    [self drawRect:rect style:st clip:clip overlay:ov];
}

- (void)drawOklchWheel:(simd_float4)rect lightness:(float)L maxChroma:(float)maxC
           selectedHue:(float)hueDeg style:(float)wheelStyle
                  clip:(simd_float4)clip overlay:(BOOL)ov {
    if (!mf_is_finite_f4(rect) || rect.z <= 0.0f || rect.w <= 0.0f) return;
    float safeL = isfinite(L) ? fmaxf(0.05f, fminf(0.98f, L)) : 0.72f;
    float safeC = isfinite(maxC) ? fmaxf(0.01f, fminf(0.40f, maxC)) : 0.22f;
    float safeH = isfinite(hueDeg) ? hueDeg : 0.0f;
    float safeS = isfinite(wheelStyle) ? wheelStyle : 0.0f;
    MfRectStyle st = {
        .fill = simd_make_float4(1.0f, 1.0f, 1.0f, 1.0f),
        .secondary = simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f),
        .border = simd_make_float4(1.0f, 1.0f, 1.0f, 0.28f),
        .radius = 0.0f, .border_width = 1.0f, .softness = 0.85f,
        .mode = MF_MAT_OKLCH_WHEEL,
        .extra = simd_make_float4(safeL, safeC, safeH, safeS)
    };
    [self drawRect:rect style:st clip:clip overlay:ov];
}

- (void)drawBackdropBlurRect:(simd_float4)rect radius:(float)radius
                        tint:(simd_float4)tint blurStrength:(float)blurStrength {
    if (!mf_is_finite_f4(rect) || !mf_is_finite_f4(tint)) return;
    if (!isfinite(radius)) radius = 0.0f;
    if (!isfinite(blurStrength)) blurStrength = 1.8f;
    float effStrength = fmaxf(0.5f, fminf(4.0f, blurStrength > 0.0f ? blurStrength : 1.8f));
    MfRectStyle st = {
        .fill = tint,
        .secondary = tint,
        .border = simd_make_float4(1.0f, 1.0f, 1.0f, 0.24f),
        .radius = radius,
        .border_width = 1.0f,
        .softness = 0.85f,
        .mode = MF_MAT_BACKDROP_BLUR,
        .extra = simd_make_float4(effStrength, 1.28f, 0.0f, 0.0f)
    };
    [self drawRect:rect style:st clip:mf_no_clip() overlay:YES];
}

- (void)drawLineFrom:(simd_float2)p0 to:(simd_float2)p1 color:(simd_float4)color
           thickness:(float)thick dashed:(float)dashPeriod flowSpeed:(float)flowSpeed overlay:(BOOL)ov {
    if (!mf_is_finite_f2(p0) || !mf_is_finite_f2(p1) || !mf_is_finite_f4(color) ||
        !isfinite(thick) || thick <= 0.0f) return;
    if (!isfinite(dashPeriod)) dashPeriod = 0.0f;
    if (!isfinite(flowSpeed))  flowSpeed = 0.0f;
    simd_float4 cullRect = [self currentClipRect];
    float pad = thick * 0.5f + 1.6f;
    if (mf_aabb_outside_clip(fminf(p0.x, p1.x) - pad, fminf(p0.y, p1.y) - pad,
                             fmaxf(p0.x, p1.x) + pad, fmaxf(p0.y, p1.y) + pad, cullRect)) {
        _curCulledCount++;
        return;
    }

    uint8_t hasClip = (_clipDepth > 0) ? 1 : 0;
    simd_float4 hwClip = hasClip ? cullRect : simd_make_float4(0, 0, 0, 0);
    simd_float4 rclipRect, rclipParams;
    [self _activeRoundedClipRect:&rclipRect params:&rclipParams];

    if (![self _ensureLineQueueForOverlay:ov]) return;
    MfLineInstance ln = {
        simd_make_float4(p0.x, p0.y, p1.x, p1.y), color,
        thick, dashPeriod, 0.0f, flowSpeed,
        rclipRect, rclipParams
    };
    if (ov) {
        if (_ovLineN < MF_MAX_OV_LINES &&
            mf_clip_batch_append(_ovLineBatches, &_ovLineBatchN, MF_MAX_CLIP_BATCHES, (uint32_t)_ovLineN, hasClip, hwClip)) {
            _ovLines[_ovLineN++] = ln;
        }
    } else {
        if (_lineN < MF_MAX_LINES &&
            mf_clip_batch_append(_lineBatches, &_lineBatchN, MF_MAX_CLIP_BATCHES, (uint32_t)_lineN, hasClip, hwClip)) {
            _lines[_lineN++] = ln;
        }
    }
}

- (void)drawQuadBezierP0:(simd_float2)p0 p1:(simd_float2)p1 p2:(simd_float2)p2
                   color:(simd_float4)color thickness:(float)thick segments:(int)segs
                  dashed:(float)dashPeriod flowSpeed:(float)flowSpeed overlay:(BOOL)ov {
    if (!mf_is_finite_f2(p0) || !mf_is_finite_f2(p1) || !mf_is_finite_f2(p2) ||
        !mf_is_finite_f4(color) || !isfinite(thick) || thick <= 0.0f) return;
    if (!isfinite(dashPeriod)) dashPeriod = 0.0f;
    if (!isfinite(flowSpeed))  flowSpeed = 0.0f;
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
    if (![self _ensureLineQueueForOverlay:ov]) return;

    uint8_t hasClip = (_clipDepth > 0) ? 1 : 0;
    simd_float4 hwClip = hasClip ? cullRect : simd_make_float4(0, 0, 0, 0);
    simd_float4 rclipRect, rclipParams;
    [self _activeRoundedClipRect:&rclipRect params:&rclipParams];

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
            MfLineInstance ln = {
                simd_make_float4(prev.x, prev.y, pt.x, pt.y), color,
                thick, dashPeriod, accum, flowSpeed,
                rclipRect, rclipParams
            };
            if (ov) {
                if (_ovLineN < MF_MAX_OV_LINES &&
                    mf_clip_batch_append(_ovLineBatches, &_ovLineBatchN, MF_MAX_CLIP_BATCHES, (uint32_t)_ovLineN, hasClip, hwClip)) {
                    _ovLines[_ovLineN++] = ln;
                }
            } else {
                if (_lineN < MF_MAX_LINES &&
                    mf_clip_batch_append(_lineBatches, &_lineBatchN, MF_MAX_CLIP_BATCHES, (uint32_t)_lineN, hasClip, hwClip)) {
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
    simd_float4 rclipRect, rclipParams;
    [self _activeRoundedClipRect:&rclipRect params:&rclipParams];

    BOOL queueReady = NO;
    for (int i = 0; i < MF_MAX_RIPPLES; i++) {
        const MfRipple *rp = &pool->items[i];
        if (!rp->active) continue;
        if (!isfinite(rp->x) || !isfinite(rp->y) || !isfinite(rp->radius) ||
            !isfinite(rp->age) || !isfinite(rp->duration)) continue;
        float r = fmaxf(1.0f, rp->radius);
        float pad = fmaxf(r * 1.25f + 1.0f, r + 2.2f * 0.5f + 2.0f);
        if (mf_aabb_outside_clip(rp->x - pad, rp->y - pad, rp->x + pad, rp->y + pad, cullRect)) {
            _curCulledCount++;
            continue;
        }
        if (!queueReady) {
            if (![self _ensurePartQueueForOverlay:ov]) return;
            queueReady = YES;
        }
        float t = rp->age / fmaxf(rp->duration, 0.01f);
        float alpha = rp->a * (1.0f - t) * (1.0f - t);
        MfParticleInstance inst = {
            simd_make_float4(rp->x, rp->y, rp->radius, 2.2f),
            simd_make_float4(rp->r, rp->g, rp->b, alpha),
            rclipRect, rclipParams
        };
        if (ov) {
            if (_ovPartN < MF_MAX_PART_GPU &&
                mf_clip_batch_append(_ovPartBatches, &_ovPartBatchN, MF_MAX_CLIP_BATCHES, (uint32_t)_ovPartN, hasClip, hwClip)) {
                _ovParts[_ovPartN++] = inst;
            }
        } else {
            if (_partN < MF_MAX_PART_GPU &&
                mf_clip_batch_append(_partBatches, &_partBatchN, MF_MAX_CLIP_BATCHES, (uint32_t)_partN, hasClip, hwClip)) {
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
    simd_float4 rclipRect, rclipParams;
    [self _activeRoundedClipRect:&rclipRect params:&rclipParams];

    BOOL queueReady = NO;
    for (int i = 0; i < MF_MAX_PARTICLES; i++) {
        const MfParticle *p = &pool->items[i];
        if (!p->active) continue;
        if (!isfinite(p->x) || !isfinite(p->y) || !isfinite(p->size)) continue;
        float r = fmaxf(1.0f, p->size);
        float pad = fmaxf(r * 1.25f + 1.0f, r + 2.0f);
        if (mf_aabb_outside_clip(p->x - pad, p->y - pad, p->x + pad, p->y + pad, cullRect)) {
            _curCulledCount++;
            continue;
        }
        if (!queueReady) {
            if (![self _ensurePartQueueForOverlay:ov]) return;
            queueReady = YES;
        }
        MfParticleInstance inst = {
            simd_make_float4(p->x, p->y, p->size, 0.0f),
            simd_make_float4(p->r, p->g, p->b, p->a),
            rclipRect, rclipParams
        };
        if (ov) {
            if (_ovPartN < MF_MAX_PART_GPU &&
                mf_clip_batch_append(_ovPartBatches, &_ovPartBatchN, MF_MAX_CLIP_BATCHES, (uint32_t)_ovPartN, hasClip, hwClip)) {
                _ovParts[_ovPartN++] = inst;
            }
        } else {
            if (_partN < MF_MAX_PART_GPU &&
                mf_clip_batch_append(_partBatches, &_partBatchN, MF_MAX_CLIP_BATCHES, (uint32_t)_partN, hasClip, hwClip)) {
                _parts[_partN++] = inst;
            }
        }
    }
}

/* =========================================================================
 * Single-Draw-Call 2D Vector Triangle Mesh Queueing (Zero Per-Frame Heap)
 * ========================================================================= */
- (void)_drawTriangles:(const MfVecVertex *)verts vertexCount:(uint32_t)vcount
               indices:(const uint32_t *)indices indexCount:(uint32_t)icount
               overlay:(BOOL)ov {
    if (!verts || !indices || vcount == 0u || icount < 3u) return;
    uint32_t triIdxCount = icount - (icount % 3u);
    if (triIdxCount == 0u) return;

    if (![self _ensureVecQueuesForOverlay:ov]) return;
    MfVecVertex *dstVerts = ov ? _ovVecVerts : _vecVerts;
    uint32_t    *dstIdx   = ov ? _ovVecIndices : _vecIndices;
    if (!dstVerts || !dstIdx) return;

    simd_float4 cullRect = [self currentClipRect];
    if (cullRect.z <= 0.0f || cullRect.w <= 0.0f) {
        _curCulledCount++;
        return;
    }

    float minX = INFINITY, minY = INFINITY;
    float maxX = -INFINITY, maxY = -INFINITY;
    BOOL anyFinite = NO;
    BOOL anyNonFinitePos = NO;
    for (uint32_t i = 0; i < vcount; i++) {
        simd_float2 p = verts[i].pos;
        if (mf_is_finite_f2(p)) {
            anyFinite = YES;
            if (p.x < minX) minX = p.x;
            if (p.y < minY) minY = p.y;
            if (p.x > maxX) maxX = p.x;
            if (p.y > maxY) maxY = p.y;
        } else {
            anyNonFinitePos = YES;
        }
    }
    if (!anyFinite) return;

    if (mf_aabb_outside_clip(minX, minY, maxX, maxY, cullRect)) {
        _curCulledCount++;
        return;
    }

    uint32_t vtxCap = ov ? MF_MAX_OV_VEC_VERTS : MF_MAX_VEC_VERTS;
    uint32_t idxCap = ov ? MF_MAX_OV_VEC_INDICES : MF_MAX_VEC_INDICES;
    uint32_t baseVtx = ov ? _ovVecVtxN : _vecVtxN;
    uint32_t baseIdx = ov ? _ovVecIdxN : _vecIdxN;

    if (vcount > vtxCap - baseVtx) return;
    if (baseIdx + 3u > idxCap) return;
    uint32_t maxEmitIdx = idxCap - baseIdx;

    /* Copy and sanitize vertex attributes into bounded CPU staging buffer */
    MfVecVertex *vOut = dstVerts + baseVtx;
    for (uint32_t i = 0; i < vcount; i++) {
        MfVecVertex v = verts[i];
        if (!mf_is_finite_f2(v.pos)) {
            v.pos = simd_make_float2(0.0f, 0.0f);
        }
        if (!mf_is_finite_f4(v.color)) {
            v.color = simd_make_float4(isfinite(v.color.x) ? v.color.x : 0.0f,
                                       isfinite(v.color.y) ? v.color.y : 0.0f,
                                       isfinite(v.color.z) ? v.color.z : 0.0f,
                                       isfinite(v.color.w) ? v.color.w : 0.0f);
        }
        v.edgeAA = isfinite(v.edgeAA) ? mf_clamp01(v.edgeAA) : 1.0f;
        v._pad = 0.0f;
        vOut[i] = v;
    }

    /* Validate & rebase triangle indices: strictly reject out-of-bounds, NaN-referencing, or degenerate tris */
    uint32_t *iOut = dstIdx + baseIdx;
    uint32_t emitted = 0u;
    for (uint32_t i = 0; i < triIdxCount; i += 3u) {
        if (emitted + 3u > maxEmitIdx) break;
        uint32_t i0 = indices[i];
        uint32_t i1 = indices[i + 1u];
        uint32_t i2 = indices[i + 2u];
        if (i0 >= vcount || i1 >= vcount || i2 >= vcount) continue;
        if (i0 == i1 || i1 == i2 || i2 == i0) continue;
        if (anyNonFinitePos) {
            if (!mf_is_finite_f2(verts[i0].pos) ||
                !mf_is_finite_f2(verts[i1].pos) ||
                !mf_is_finite_f2(verts[i2].pos)) {
                continue;
            }
        }
        iOut[emitted]      = baseVtx + i0;
        iOut[emitted + 1u] = baseVtx + i1;
        iOut[emitted + 2u] = baseVtx + i2;
        emitted += 3u;
    }
    if (emitted == 0u) return;

    uint8_t hasClip = (_clipDepth > 0) ? 1 : 0;
    simd_float4 hwClip = hasClip ? cullRect : simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f);
    simd_float4 rclipRect, rclipParams;
    [self _activeRoundedClipRect:&rclipRect params:&rclipParams];

    if (ov) {
        if (mf_vec_batch_append(_ovVecBatches, &_ovVecBatchN, MF_MAX_CLIP_BATCHES,
                                baseIdx, emitted, hasClip, hwClip, rclipRect, rclipParams.x)) {
            _ovVecVtxN = baseVtx + vcount;
            _ovVecIdxN = baseIdx + emitted;
        }
    } else {
        if (mf_vec_batch_append(_vecBatches, &_vecBatchN, MF_MAX_CLIP_BATCHES,
                                baseIdx, emitted, hasClip, hwClip, rclipRect, rclipParams.x)) {
            _vecVtxN = baseVtx + vcount;
            _vecIdxN = baseIdx + emitted;
        }
    }
}

- (void)drawTriangles:(const MfVecVertex *)verts vertexCount:(uint32_t)vcount
              indices:(const uint32_t *)indices indexCount:(uint32_t)icount {
    [self _drawTriangles:verts vertexCount:vcount indices:indices indexCount:icount overlay:NO];
}

- (void)drawOverlayTriangles:(const MfVecVertex *)verts vertexCount:(uint32_t)vcount
                     indices:(const uint32_t *)indices indexCount:(uint32_t)icount {
    [self _drawTriangles:verts vertexCount:vcount indices:indices indexCount:icount overlay:YES];
}

- (void)drawConvexPolygon:(const simd_float2 *)pts count:(uint32_t)count color:(simd_float4)color {
    if (!pts || count < 3u || !mf_is_finite_f4(color) || color.w <= 0.001f) return;
    if (count > MF_MAX_VEC_VERTS / 2u) return;

    simd_float4 cullRect = [self currentClipRect];
    if (cullRect.z <= 0.0f || cullRect.w <= 0.0f) {
        _curCulledCount++;
        return;
    }

    float minX = INFINITY, minY = INFINITY;
    float maxX = -INFINITY, maxY = -INFINITY;
    double area2 = 0.0;
    for (uint32_t i = 0; i < count; i++) {
        simd_float2 p = pts[i];
        if (!mf_is_finite_f2(p)) return;
        if (p.x < minX) minX = p.x;
        if (p.y < minY) minY = p.y;
        if (p.x > maxX) maxX = p.x;
        if (p.y > maxY) maxY = p.y;
        simd_float2 q = pts[(i + 1u) % count];
        area2 += (double)p.x * (double)q.y - (double)q.x * (double)p.y;
    }
    if (fabs(area2) < 1e-4) return;

    float aaWidth = fmaxf(0.6f, 1.35f / fmaxf(1.0f, _scale));
    float pad = aaWidth * 2.5f + 1.0f;
    if (mf_aabb_outside_clip(minX - pad, minY - pad, maxX + pad, maxY + pad, cullRect)) {
        _curCulledCount++;
        return;
    }

    uint32_t vCount = count * 2u;
    uint32_t iCount = (count - 2u) * 3u + count * 6u;
    if (vCount > MF_MAX_VEC_VERTS || iCount > MF_MAX_VEC_INDICES) return;

    MfVecVertex stackVerts[512];
    uint32_t    stackIdx[2304];
    simd_float2 stackNormals[256];
    size_t arenaMark = mf_frame_arena_mark(&_frameArena);
    BOOL usedArena = NO;

    MfVecVertex *verts = stackVerts;
    uint32_t    *idx   = stackIdx;
    simd_float2 *edgeN = stackNormals;
    if (count > 256u) {
        usedArena = YES;
        verts = (MfVecVertex *)mf_frame_arena_alloc(&_frameArena, (size_t)vCount * sizeof(MfVecVertex), 16);
        idx   = (uint32_t *)mf_frame_arena_alloc(&_frameArena, (size_t)iCount * sizeof(uint32_t), 16);
        edgeN = (simd_float2 *)mf_frame_arena_alloc(&_frameArena, (size_t)count * sizeof(simd_float2), 16);
        if (!verts || !idx || !edgeN) {
            mf_frame_arena_rewind(&_frameArena, arenaMark);
            return;
        }
    }

    /* Outward edge normals (top-left origin: area2 > 0 is clockwise -> outward = (dy, -dx)) */
    float orient = (area2 > 0.0) ? 1.0f : -1.0f;
    simd_float2 lastValidN = simd_make_float2(0.0f, -1.0f);
    for (uint32_t i = 0; i < count; i++) {
        simd_float2 e = pts[(i + 1u) % count] - pts[i];
        float len = simd_length(e);
        if (len > 1e-5f) {
            lastValidN = simd_make_float2(e.y * orient / len, -e.x * orient / len);
        }
        edgeN[i] = lastValidN;
    }

    for (uint32_t i = 0; i < count; i++) {
        simd_float2 nPrev = edgeN[(i + count - 1u) % count];
        simd_float2 nCurr = edgeN[i];
        simd_float2 bis = nPrev + nCurr;
        float bisLen = simd_length(bis);
        simd_float2 miter = nCurr;
        if (bisLen > 1e-4f) {
            bis /= bisLen;
            float cosHalf = fmaxf(0.4f, simd_dot(bis, nCurr));
            miter = bis * (1.0f / cosHalf);
        }
        verts[i]         = mf_vec_vertex(pts[i], color, 1.0f);
        verts[count + i] = mf_vec_vertex(pts[i] + miter * aaWidth, color, 0.0f);
    }

    uint32_t ii = 0u;
    /* Interior solid triangle fan */
    for (uint32_t i = 1u; i + 1u < count; i++) {
        idx[ii++] = 0u;
        idx[ii++] = i;
        idx[ii++] = i + 1u;
    }
    /* Exterior smooth analytical edge-AA fringe quads */
    for (uint32_t i = 0; i < count; i++) {
        uint32_t j = (i + 1u) % count;
        idx[ii++] = i;
        idx[ii++] = j;
        idx[ii++] = count + j;
        idx[ii++] = i;
        idx[ii++] = count + j;
        idx[ii++] = count + i;
    }

    [self _drawTriangles:verts vertexCount:vCount indices:idx indexCount:ii overlay:NO];
    if (usedArena) {
        mf_frame_arena_rewind(&_frameArena, arenaMark);
    }
}

static inline void mf_polyline_emit_station(MfVecVertex *verts, uint32_t *vtxN,
                                            simd_float2 center, simd_float2 dir,
                                            float coreHW, float outerHW,
                                            simd_float4 color, float innerAA) {
    uint32_t b = *vtxN;
    verts[b]      = mf_vec_vertex(center - dir * outerHW, color, 0.0f);
    verts[b + 1u] = mf_vec_vertex(center - dir * coreHW,  color, innerAA);
    verts[b + 2u] = mf_vec_vertex(center + dir * coreHW,  color, innerAA);
    verts[b + 3u] = mf_vec_vertex(center + dir * outerHW, color, 0.0f);
    *vtxN = b + 4u;
}

static inline void mf_polyline_connect_stations(uint32_t *idx, uint32_t *idxN,
                                                uint32_t sA, uint32_t sB) {
    uint32_t a = sA * 4u;
    uint32_t b = sB * 4u;
    uint32_t k = *idxN;
    for (uint32_t strip = 0u; strip < 3u; strip++) {
        uint32_t a0 = a + strip;
        uint32_t a1 = a + strip + 1u;
        uint32_t b0 = b + strip;
        uint32_t b1 = b + strip + 1u;
        idx[k++] = a0; idx[k++] = a1; idx[k++] = b1;
        idx[k++] = a0; idx[k++] = b1; idx[k++] = b0;
    }
    *idxN = k;
}

- (void)drawSmoothPolyline:(const simd_float2 *)pts count:(uint32_t)count
                 thickness:(float)thickness color:(simd_float4)color closed:(BOOL)closed {
    if (!pts || count < 2u || !isfinite(thickness) || thickness <= 0.0f ||
        !mf_is_finite_f4(color) || color.w <= 0.001f) {
        return;
    }
    simd_float4 cullRect = [self currentClipRect];
    if (cullRect.z <= 0.0f || cullRect.w <= 0.0f) {
        _curCulledCount++;
        return;
    }

    size_t arenaMark = mf_frame_arena_mark(&_frameArena);
    BOOL usedArena = NO;

    simd_float2 stackClean[256];
    simd_float2 *clean = stackClean;
    if (count > 256u) {
        usedArena = YES;
        clean = (simd_float2 *)mf_frame_arena_alloc(&_frameArena, (size_t)count * sizeof(simd_float2), 16);
        if (!clean) {
            mf_frame_arena_rewind(&_frameArena, arenaMark);
            return;
        }
    }

    float minX = INFINITY, minY = INFINITY;
    float maxX = -INFINITY, maxY = -INFINITY;
    uint32_t cleanN = 0u;
    for (uint32_t i = 0; i < count; i++) {
        simd_float2 p = pts[i];
        if (!mf_is_finite_f2(p)) {
            if (usedArena) mf_frame_arena_rewind(&_frameArena, arenaMark);
            return;
        }
        if (cleanN == 0u || simd_length(p - clean[cleanN - 1u]) > 1e-4f) {
            clean[cleanN++] = p;
            if (p.x < minX) minX = p.x;
            if (p.y < minY) minY = p.y;
            if (p.x > maxX) maxX = p.x;
            if (p.y > maxY) maxY = p.y;
        }
    }
    if (closed && cleanN >= 2u && simd_length(clean[cleanN - 1u] - clean[0]) <= 1e-4f) {
        cleanN--;
    }
    if (cleanN < 2u) {
        if (usedArena) mf_frame_arena_rewind(&_frameArena, arenaMark);
        return;
    }
    if (closed && cleanN < 3u) closed = NO;

    float aa = fmaxf(0.6f, 1.35f / fmaxf(1.0f, _scale));
    simd_float4 effColor = color;
    float effThick = thickness;
    if (effThick < 1.0f) {
        effColor.w *= fmaxf(0.15f, effThick);
        effThick = 1.0f;
    }
    float hw      = effThick * 0.5f;
    float coreHW  = fmaxf(0.0f, hw - aa * 0.35f);
    float outerHW = hw + aa * 0.65f;

    float pad = outerHW * 2.6f + aa + 2.0f;
    if (mf_aabb_outside_clip(minX - pad, minY - pad, maxX + pad, maxY + pad, cullRect)) {
        _curCulledCount++;
        if (usedArena) mf_frame_arena_rewind(&_frameArena, arenaMark);
        return;
    }

    uint32_t maxStations = closed ? (cleanN * 2u) : (cleanN * 2u + 2u);
    uint32_t maxVerts = maxStations * 4u;
    uint32_t maxIdx   = maxStations * 18u;
    if (maxVerts > MF_MAX_VEC_VERTS || maxIdx > MF_MAX_VEC_INDICES) {
        if (usedArena) mf_frame_arena_rewind(&_frameArena, arenaMark);
        return;
    }

    MfVecVertex stackVerts[520];
    uint32_t    stackIdx[2340];
    MfVecVertex *verts = stackVerts;
    uint32_t    *idx   = stackIdx;
    if (maxVerts > 520u || maxIdx > 2340u) {
        usedArena = YES;
        verts = (MfVecVertex *)mf_frame_arena_alloc(&_frameArena, (size_t)maxVerts * sizeof(MfVecVertex), 16);
        idx   = (uint32_t *)mf_frame_arena_alloc(&_frameArena, (size_t)maxIdx * sizeof(uint32_t), 16);
        if (!verts || !idx) {
            mf_frame_arena_rewind(&_frameArena, arenaMark);
            return;
        }
    }

    uint32_t vtxN = 0u;
    uint32_t idxN = 0u;
    uint32_t stationN = 0u;
    const float kMinMiterCos = 0.4f; /* Miter limit = 2.5x before clean bevel fallback */

    if (!closed) {
        simd_float2 d0 = simd_normalize(clean[1] - clean[0]);
        simd_float2 n0 = simd_make_float2(-d0.y, d0.x);
        /* Start AA end-cap feather */
        mf_polyline_emit_station(verts, &vtxN, clean[0] - d0 * aa, n0, coreHW, outerHW, effColor, 0.0f);
        stationN++;
        mf_polyline_emit_station(verts, &vtxN, clean[0], n0, coreHW, outerHW, effColor, 1.0f);
        stationN++;

        for (uint32_t k = 1u; k + 1u < cleanN; k++) {
            simd_float2 dPrev = simd_normalize(clean[k] - clean[k - 1u]);
            simd_float2 dNext = simd_normalize(clean[k + 1u] - clean[k]);
            simd_float2 nPrev = simd_make_float2(-dPrev.y, dPrev.x);
            simd_float2 nNext = simd_make_float2(-dNext.y, dNext.x);
            simd_float2 m = nPrev + nNext;
            float mLen = simd_length(m);
            if (mLen > 1e-4f) {
                m /= mLen;
                float cosHalf = simd_dot(m, nPrev);
                if (cosHalf >= kMinMiterCos) {
                    float scaleM = 1.0f / cosHalf;
                    mf_polyline_emit_station(verts, &vtxN, clean[k], m,
                                             coreHW * scaleM, outerHW * scaleM, effColor, 1.0f);
                    stationN++;
                    continue;
                }
            }
            /* Sharp corner: miter-clamped clean bevel join */
            mf_polyline_emit_station(verts, &vtxN, clean[k], nPrev, coreHW, outerHW, effColor, 1.0f);
            stationN++;
            mf_polyline_emit_station(verts, &vtxN, clean[k], nNext, coreHW, outerHW, effColor, 1.0f);
            stationN++;
        }

        simd_float2 dLast = simd_normalize(clean[cleanN - 1u] - clean[cleanN - 2u]);
        simd_float2 nLast = simd_make_float2(-dLast.y, dLast.x);
        mf_polyline_emit_station(verts, &vtxN, clean[cleanN - 1u], nLast, coreHW, outerHW, effColor, 1.0f);
        stationN++;
        /* End AA end-cap feather */
        mf_polyline_emit_station(verts, &vtxN, clean[cleanN - 1u] + dLast * aa, nLast, coreHW, outerHW, effColor, 0.0f);
        stationN++;

        for (uint32_t s = 0u; s + 1u < stationN; s++) {
            mf_polyline_connect_stations(idx, &idxN, s, s + 1u);
        }
    } else {
        for (uint32_t k = 0u; k < cleanN; k++) {
            uint32_t prevK = (k == 0u) ? (cleanN - 1u) : (k - 1u);
            uint32_t nextK = (k + 1u == cleanN) ? 0u : (k + 1u);
            simd_float2 dPrev = simd_normalize(clean[k] - clean[prevK]);
            simd_float2 dNext = simd_normalize(clean[nextK] - clean[k]);
            simd_float2 nPrev = simd_make_float2(-dPrev.y, dPrev.x);
            simd_float2 nNext = simd_make_float2(-dNext.y, dNext.x);
            simd_float2 m = nPrev + nNext;
            float mLen = simd_length(m);
            if (mLen > 1e-4f) {
                m /= mLen;
                float cosHalf = simd_dot(m, nPrev);
                if (cosHalf >= kMinMiterCos) {
                    float scaleM = 1.0f / cosHalf;
                    mf_polyline_emit_station(verts, &vtxN, clean[k], m,
                                             coreHW * scaleM, outerHW * scaleM, effColor, 1.0f);
                    stationN++;
                    continue;
                }
            }
            mf_polyline_emit_station(verts, &vtxN, clean[k], nPrev, coreHW, outerHW, effColor, 1.0f);
            stationN++;
            mf_polyline_emit_station(verts, &vtxN, clean[k], nNext, coreHW, outerHW, effColor, 1.0f);
            stationN++;
        }

        for (uint32_t s = 0u; s < stationN; s++) {
            mf_polyline_connect_stations(idx, &idxN, s, (s + 1u) % stationN);
        }
    }

    [self _drawTriangles:verts vertexCount:vtxN indices:idx indexCount:idxN overlay:NO];
    if (usedArena) {
        mf_frame_arena_rewind(&_frameArena, arenaMark);
    }
}

- (void)drawText:(const char *)utf8 x:(float)x y:(float)y align:(MfTextAlign)align
            font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold color:(simd_float4)color
           alpha:(float)alpha clip:(simd_float4)clip overlay:(BOOL)ov {
    if (!utf8 || !*utf8 || !isfinite(x) || !isfinite(y) || !isfinite(sz) || sz <= 0.0f ||
        !isfinite(alpha) || !mf_is_finite_f4(color)) return;
    if (!mf_is_finite_f4(clip)) clip = mf_no_clip();
    simd_float4 cullRect = [self currentClipRect];
    if (fabsf(clip.z) > 0.5f && clip.w > 0.0f) {
        simd_float4 explicitClip = simd_make_float4(clip.x, clip.y, fabsf(clip.z), clip.w);
        cullRect = mf_rect_intersect(cullRect, explicitClip);
    }
    if (cullRect.z <= 0.0f || cullRect.w <= 0.0f) {
        _curCulledCount++;
        return;
    }
    /* Conservative Y-band pre-cull avoids shaping/baking offscreen scroll rows */
    float yMargin = fmaxf(sz * 3.0f + 16.0f, 32.0f);
    if (y + yMargin <= cullRect.y || y - yMargin >= (cullRect.y + cullRect.w)) {
        _curCulledCount++;
        return;
    }

    size_t len = strlen(utf8);
    if ([self _tryDrawAtlasText:utf8 len:len x:x y:y align:align font:fk size:sz bold:bold
                          color:color alpha:alpha clip:clip cullRect:cullRect overlay:ov]) {
        return;
    }

    /* Complex script fallback (Arabic Harakat, Hebrew RTL, CJK, Color Emoji + ZWJ) */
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
    simd_float4 rclipRect, rclipParams;
    [self _activeRoundedClipRect:&rclipRect params:&rclipParams];

    if (![self _ensureQuadQueueForOverlay:ov]) return;
    MfQuadUniforms q = {
        simd_make_float4(dx, dy, e->pt_w, e->pt_h),
        simd_make_float4(0, 0, 1, 1),
        simd_make_float4(1, 1, 1, alpha),
        clip,
        rclipRect,
        rclipParams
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
    if (!utf8 || !*utf8 || !isfinite(x) || !isfinite(y) || !isfinite(maxW) || maxW <= 0.0f ||
        !isfinite(sz) || sz <= 0.0f || !isfinite(alpha) || !mf_is_finite_f4(color)) return;
    char buf[264];
    size_t srcLen = strlen(utf8);
    /* Reserve 4 bytes so a 3-byte UTF-8 ellipsis ("…") + NUL always fits without splitting */
    size_t maxCopy = sizeof(buf) - 4;
    size_t copyLen = srcLen < maxCopy ? srcLen : maxCopy;
    if (copyLen < srcLen) {
        /* Back up to a valid UTF-8 codepoint boundary */
        while (copyLen > 0 && ((unsigned char)utf8[copyLen] & 0xC0) == 0x80) copyLen--;
    }
    memcpy(buf, utf8, copyLen);
    buf[copyLen] = '\0';
    if (copyLen < srcLen || [self measureTextWidth:buf font:fk size:sz bold:bold] > maxW) {
        size_t len = copyLen;
        while (len > 0) {
            char tmp[268];
            snprintf(tmp, sizeof(tmp), "%s…", buf);
            if ([self measureTextWidth:tmp font:fk size:sz bold:bold] <= maxW) {
                snprintf(buf, sizeof(buf), "%s", tmp);
                break;
            }
            len = mf_utf8_prev_cluster(buf, len, len);
            buf[len] = '\0';
            if (len == 0) {
                snprintf(buf, sizeof(buf), "…");
                break;
            }
        }
    }
    [self drawText:buf x:x y:y align:MF_ALIGN_LEFT font:fk size:sz bold:bold color:color alpha:alpha clip:mf_no_clip() overlay:ov];
}

/* =========================================================================
 * GPU Image Texture Cache (RGBA8 / CGImage / NSImage / File -> imageId)
 * ========================================================================= */
- (uint32_t)_allocImageSlotWithTex:(id<MTLTexture>)tex width:(uint32_t)w height:(uint32_t)h {
    if (!tex || w == 0 || h == 0) return 0;
    for (uint32_t i = 0; i < MF_MAX_GPU_IMAGES; i++) {
        if (!_gpuImages[i].used) {
            _gpuImages[i].tex = tex;
            _gpuImages[i].width = (float)w;
            _gpuImages[i].height = (float)h;
            _gpuImages[i].used = 1;
            return i + 1u;
        }
    }
    return 0;
}

- (uint32_t)createImageFromRGBA8:(const uint8_t *)rgba width:(uint32_t)w height:(uint32_t)h {
    if (!rgba || w == 0 || h == 0 || w > 8192 || h > 8192 || !_device) return 0;
    size_t count = (size_t)w * (size_t)h;
    uint8_t *bgra = (uint8_t *)malloc(count * 4u);
    if (!bgra) return 0;
    /* Convert straight RGBA8 -> premultiplied BGRA8 for clean bilinear filtering */
    for (size_t i = 0; i < count; i++) {
        uint32_t r = rgba[i * 4u + 0u];
        uint32_t g = rgba[i * 4u + 1u];
        uint32_t b = rgba[i * 4u + 2u];
        uint32_t a = rgba[i * 4u + 3u];
        bgra[i * 4u + 0u] = (uint8_t)((b * a + 127u) / 255u);
        bgra[i * 4u + 1u] = (uint8_t)((g * a + 127u) / 255u);
        bgra[i * 4u + 2u] = (uint8_t)((r * a + 127u) / 255u);
        bgra[i * 4u + 3u] = (uint8_t)a;
    }
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                  width:w
                                                                                 height:h
                                                                              mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead;
    id<MTLTexture> tex = [_device newTextureWithDescriptor:td];
    if (tex) {
        [tex replaceRegion:MTLRegionMake2D(0, 0, w, h)
               mipmapLevel:0
                 withBytes:bgra
               bytesPerRow:(NSUInteger)w * 4u];
    }
    free(bgra);
    return [self _allocImageSlotWithTex:tex width:w height:h];
}

- (uint32_t)createImageFromCGImage:(CGImageRef)cgImage {
    if (!cgImage || !_device) return 0;
    size_t w = CGImageGetWidth(cgImage);
    size_t h = CGImageGetHeight(cgImage);
    if (w == 0 || h == 0 || w > 8192 || h > 8192) return 0;
    size_t bpr = w * 4u;
    uint8_t *buf = (uint8_t *)calloc(h, bpr);
    if (!buf) return 0;
    CGColorSpaceRef cs = _rgbCS;
    CGContextRef cg = cs ? CGBitmapContextCreate(buf, w, h, 8, bpr, cs,
                                                 (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little))
                         : NULL;
    if (!cg) {
        free(buf);
        return 0;
    }
    CGContextDrawImage(cg, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), cgImage);
    CGContextRelease(cg);
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                  width:w
                                                                                 height:h
                                                                              mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead;
    id<MTLTexture> tex = [_device newTextureWithDescriptor:td];
    if (tex) {
        [tex replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0 withBytes:buf bytesPerRow:bpr];
    }
    free(buf);
    return [self _allocImageSlotWithTex:tex width:(uint32_t)w height:(uint32_t)h];
}

- (uint32_t)createImageFromNSImage:(NSImage *)image {
    if (!image) return 0;
    CGRect proposed = CGRectMake(0, 0, image.size.width, image.size.height);
    CGImageRef cg = [image CGImageForProposedRect:&proposed context:nil hints:nil];
    if (!cg) return 0;
    return [self createImageFromCGImage:cg];
}

- (uint32_t)loadImageFromFile:(NSString *)path {
    if (!path || path.length == 0) return 0;
    NSImage *img = [[NSImage alloc] initWithContentsOfFile:path];
    if (!img) return 0;
    return [self createImageFromNSImage:img];
}

- (void)releaseImage:(uint32_t)imageId {
    if (imageId == 0 || imageId > MF_MAX_GPU_IMAGES) return;
    uint32_t idx = imageId - 1u;
    _gpuImages[idx].tex = nil;
    _gpuImages[idx].width = 0.0f;
    _gpuImages[idx].height = 0.0f;
    _gpuImages[idx].used = 0;
}

- (BOOL)imageSizeForId:(uint32_t)imageId outWidth:(float *)outW outHeight:(float *)outH {
    if (imageId == 0 || imageId > MF_MAX_GPU_IMAGES) return NO;
    uint32_t idx = imageId - 1u;
    if (!_gpuImages[idx].used || !_gpuImages[idx].tex) return NO;
    if (outW) *outW = _gpuImages[idx].width;
    if (outH) *outH = _gpuImages[idx].height;
    return YES;
}

- (id<MTLTexture>)textureForImageId:(uint32_t)imageId {
    if (imageId == 0 || imageId > MF_MAX_GPU_IMAGES) return nil;
    uint32_t idx = imageId - 1u;
    return _gpuImages[idx].used ? _gpuImages[idx].tex : nil;
}

/* =========================================================================
 * Ordered General CSS GPU Pipeline Submission (Lazily Grown Per-Queue)
 * ========================================================================= */
- (BOOL)_growCssCmds:(MfCssDrawCmd **)arr cap:(int *)cap count:(int)count {
    if (count < *cap && *arr) return YES;
    if (*cap >= MF_MAX_CSS_CMDS) return NO;
    int newCap = (*cap > 0) ? (*cap * 2) : MF_CSS_QUEUE_INIT_CAP;
    if (newCap > MF_MAX_CSS_CMDS) newCap = MF_MAX_CSS_CMDS;
    /* ARC-safe growth: calloc zeroed block, assign structs (retains tex), nil old slots before free */
    MfCssDrawCmd *nb = (MfCssDrawCmd *)calloc((size_t)newCap, sizeof(MfCssDrawCmd));
    if (!nb) return NO;
    if (*arr) {
        for (int i = 0; i < count; i++) {
            nb[i] = (*arr)[i];
            (*arr)[i].tex = nil;
        }
        free(*arr);
    }
    *arr = nb;
    *cap = newCap;
    return YES;
}

- (BOOL)_growCssBoxes:(MfCssBoxUniforms **)arr cap:(int *)cap count:(int)count {
    if (count < *cap && *arr) return YES;
    if (*cap >= MF_MAX_CSS_CMDS) return NO;
    int newCap = (*cap > 0) ? (*cap * 2) : MF_CSS_QUEUE_INIT_CAP;
    if (newCap > MF_MAX_CSS_CMDS) newCap = MF_MAX_CSS_CMDS;
    MfCssBoxUniforms *nb = (MfCssBoxUniforms *)realloc(*arr, (size_t)newCap * sizeof(MfCssBoxUniforms));
    if (!nb) return NO;
    *arr = nb;
    *cap = newCap;
    return YES;
}

- (BOOL)_growCssImgs:(MfCssImageUniforms **)arr cap:(int *)cap count:(int)count {
    if (count < *cap && *arr) return YES;
    if (*cap >= MF_MAX_CSS_CMDS) return NO;
    int newCap = (*cap > 0) ? (*cap * 2) : MF_CSS_QUEUE_INIT_CAP;
    if (newCap > MF_MAX_CSS_CMDS) newCap = MF_MAX_CSS_CMDS;
    MfCssImageUniforms *nb = (MfCssImageUniforms *)realloc(*arr, (size_t)newCap * sizeof(MfCssImageUniforms));
    if (!nb) return NO;
    *arr = nb;
    *cap = newCap;
    return YES;
}

static inline uint8_t mf_css_blend_slot_inline(uint8_t blendMode) {
    if (blendMode == 1) return 1; /* multiply */
    if (blendMode == 2) return 2; /* screen */
    if (blendMode == 6) return 3; /* plus-lighter */
    return 0;
}

- (void)submitCssBox:(const MfCssBoxUniforms *)box blendMode:(uint8_t)blendMode overlay:(BOOL)overlay {
    if (!box) return;
    uint8_t hasClip = (_clipDepth > 0) ? 1 : 0;
    simd_float4 hwClip = simd_make_float4(0, 0, 0, 0);
    float rclipRad = 0.0f;
    if (hasClip) {
        const MfClipStackEntry *top = &_clipStack[_clipDepth <= MF_MAX_CLIP_STACK ? (_clipDepth - 1) : (MF_MAX_CLIP_STACK - 1)];
        hwClip = top->rect;
        rclipRad = top->radius;
    }

    MfCssBoxUniforms *dst = NULL;
    MfCssDrawCmd *cmd = NULL;
    uint32_t idx = 0;
    if (overlay) {
        if (_ovCssCmdN >= MF_MAX_CSS_CMDS || _ovCssBoxN >= MF_MAX_CSS_CMDS) return;
        if (_ovCssCmdN >= _ovCssCmdCap && ![self _growCssCmds:&_ovCssCmds cap:&_ovCssCmdCap count:_ovCssCmdN]) return;
        if (_ovCssBoxN >= _ovCssBoxCap && ![self _growCssBoxes:&_ovCssBoxes cap:&_ovCssBoxCap count:_ovCssBoxN]) return;
        idx = (uint32_t)_ovCssBoxN++;
        dst = &_ovCssBoxes[idx];
        cmd = &_ovCssCmds[_ovCssCmdN++];
    } else {
        if (_cssCmdN >= MF_MAX_CSS_CMDS || _cssBoxN >= MF_MAX_CSS_CMDS) return;
        if (_cssCmdN >= _cssCmdCap && ![self _growCssCmds:&_cssCmds cap:&_cssCmdCap count:_cssCmdN]) return;
        if (_cssBoxN >= _cssBoxCap && ![self _growCssBoxes:&_cssBoxes cap:&_cssBoxCap count:_cssBoxN]) return;
        idx = (uint32_t)_cssBoxN++;
        dst = &_cssBoxes[idx];
        cmd = &_cssCmds[_cssCmdN++];
    }
    *dst = *box;
    if (rclipRad > 0.01f && dst->rclip_params.x <= 0.01f) {
        dst->rclip_rect = hwClip;
        dst->rclip_params = simd_make_float4(rclipRad, 0.0f, 0.0f, 0.0f);
    }
    cmd->kind = MF_CSS_CMD_BOX;
    cmd->blend_mode = mf_css_blend_slot_inline(blendMode);
    cmd->has_hw_clip = hasClip;
    cmd->data_idx = idx;
    cmd->hw_clip = hwClip;
    cmd->tex = nil;
}

- (void)submitCssImage:(const MfCssImageUniforms *)img texture:(id<MTLTexture>)tex blendMode:(uint8_t)blendMode overlay:(BOOL)overlay {
    if (!img || !tex) return;
    uint8_t hasClip = (_clipDepth > 0) ? 1 : 0;
    simd_float4 hwClip = simd_make_float4(0, 0, 0, 0);
    float rclipRad = 0.0f;
    if (hasClip) {
        const MfClipStackEntry *top = &_clipStack[_clipDepth <= MF_MAX_CLIP_STACK ? (_clipDepth - 1) : (MF_MAX_CLIP_STACK - 1)];
        hwClip = top->rect;
        rclipRad = top->radius;
    }

    MfCssImageUniforms *dst = NULL;
    MfCssDrawCmd *cmd = NULL;
    uint32_t idx = 0;
    if (overlay) {
        if (_ovCssCmdN >= MF_MAX_CSS_CMDS || _ovCssImgN >= MF_MAX_CSS_CMDS) return;
        if (_ovCssCmdN >= _ovCssCmdCap && ![self _growCssCmds:&_ovCssCmds cap:&_ovCssCmdCap count:_ovCssCmdN]) return;
        if (_ovCssImgN >= _ovCssImgCap && ![self _growCssImgs:&_ovCssImgs cap:&_ovCssImgCap count:_ovCssImgN]) return;
        idx = (uint32_t)_ovCssImgN++;
        dst = &_ovCssImgs[idx];
        cmd = &_ovCssCmds[_ovCssCmdN++];
    } else {
        if (_cssCmdN >= MF_MAX_CSS_CMDS || _cssImgN >= MF_MAX_CSS_CMDS) return;
        if (_cssCmdN >= _cssCmdCap && ![self _growCssCmds:&_cssCmds cap:&_cssCmdCap count:_cssCmdN]) return;
        if (_cssImgN >= _cssImgCap && ![self _growCssImgs:&_cssImgs cap:&_cssImgCap count:_cssImgN]) return;
        idx = (uint32_t)_cssImgN++;
        dst = &_cssImgs[idx];
        cmd = &_cssCmds[_cssCmdN++];
    }
    *dst = *img;
    if (rclipRad > 0.01f && dst->rclip_params.x <= 0.01f) {
        dst->rclip_rect = hwClip;
        dst->rclip_params = simd_make_float4(rclipRad, 0.0f, 0.0f, 0.0f);
    }
    cmd->kind = MF_CSS_CMD_IMAGE;
    cmd->blend_mode = mf_css_blend_slot_inline(blendMode);
    cmd->has_hw_clip = hasClip;
    cmd->data_idx = idx;
    cmd->hw_clip = hwClip;
    cmd->tex = tex;
}

- (void)submitCssImage:(const MfCssImageUniforms *)img imageId:(uint32_t)imageId blendMode:(uint8_t)blendMode overlay:(BOOL)overlay {
    id<MTLTexture> tex = [self textureForImageId:imageId];
    if (!tex) return;
    [self submitCssImage:img texture:tex blendMode:blendMode overlay:overlay];
}

- (void)submitCssBackdrop:(const MfCssBoxUniforms *)box blurPx:(float)blurPx overlay:(BOOL)overlay {
    if (!box) return;
    _hasBackdropBlur = YES;
    float safeBlur = isfinite(blurPx) ? blurPx : 10.0f;
    float strength = fmaxf(0.5f, fminf(4.0f, safeBlur * 0.22f));
    if (strength > _frameBlurStrength) _frameBlurStrength = strength;

    uint8_t hasClip = (_clipDepth > 0) ? 1 : 0;
    simd_float4 hwClip = simd_make_float4(0, 0, 0, 0);
    float rclipRad = 0.0f;
    if (hasClip) {
        const MfClipStackEntry *top = &_clipStack[_clipDepth <= MF_MAX_CLIP_STACK ? (_clipDepth - 1) : (MF_MAX_CLIP_STACK - 1)];
        hwClip = top->rect;
        rclipRad = top->radius;
    }

    /* Backdrop commands always render in overlay layer after Dual-Kawase blur */
    (void)overlay;
    if (_ovCssCmdN >= MF_MAX_CSS_CMDS || _ovCssBoxN >= MF_MAX_CSS_CMDS) return;
    if (_ovCssCmdN >= _ovCssCmdCap && ![self _growCssCmds:&_ovCssCmds cap:&_ovCssCmdCap count:_ovCssCmdN]) return;
    if (_ovCssBoxN >= _ovCssBoxCap && ![self _growCssBoxes:&_ovCssBoxes cap:&_ovCssBoxCap count:_ovCssBoxN]) return;
    uint32_t idx = (uint32_t)_ovCssBoxN++;
    MfCssBoxUniforms *dst = &_ovCssBoxes[idx];
    *dst = *box;
    if (rclipRad > 0.01f && dst->rclip_params.x <= 0.01f) {
        dst->rclip_rect = hwClip;
        dst->rclip_params = simd_make_float4(rclipRad, 0.0f, 0.0f, 0.0f);
    }
    MfCssDrawCmd *cmd = &_ovCssCmds[_ovCssCmdN++];
    cmd->kind = MF_CSS_CMD_BACKDROP;
    cmd->blend_mode = 0;
    cmd->has_hw_clip = hasClip;
    cmd->data_idx = idx;
    cmd->hw_clip = hwClip;
    cmd->tex = nil;
}

- (void)clearQueuedQuads {
    if (_quads) {
        for (int i = 0; i < _quadN; i++) _quads[i].tex = nil;
    }
    if (_ovQuads) {
        for (int i = 0; i < _ovQuadN; i++) _ovQuads[i].tex = nil;
    }
    _quadN = _ovQuadN = 0;
    if (_cssCmds) {
        for (int i = 0; i < _cssCmdN; i++) _cssCmds[i].tex = nil;
    }
    if (_ovCssCmds) {
        for (int i = 0; i < _ovCssCmdN; i++) _ovCssCmds[i].tex = nil;
    }
    _cssCmdN = _ovCssCmdN = 0;
    _cssBoxN = _ovCssBoxN = 0;
    _cssImgN = _ovCssImgN = 0;
}

- (void)resetFrameQueues {
    [self clearQueuedQuads];
    _sdfN = _ovSdfN = _lineN = _ovLineN = _partN = _ovPartN = 0;
    _glyphN = _ovGlyphN = 0;
    _vecVtxN = _vecIdxN = _ovVecVtxN = _ovVecIdxN = 0;
    _sdfBatchN = _ovSdfBatchN = _lineBatchN = _ovLineBatchN = _partBatchN = _ovPartBatchN = 0;
    _glyphBatchN = _ovGlyphBatchN = 0;
    _vecBatchN = _ovVecBatchN = 0;
    _clipDepth = 0;
    _curCulledCount = 0;
    _hasBackdropBlur = NO;
    _hasBaseBackdropBlur = NO;
    _frameBlurStrength = 1.5f;
}

/* =========================================================================
 * Dual-Kawase Offscreen Render Target Management (Zero Per-Frame Allocs)
 * ========================================================================= */
- (BOOL)_ensureBlurTargetsForWidth:(NSUInteger)rtW height:(NSUInteger)rtH {
    if (rtW == 0 || rtH == 0) return NO;
    if (_sceneTex && _blurHalfTex && _blurQuarterTex && _blurTexW == rtW && _blurTexH == rtH) {
        return YES;
    }
    NSUInteger halfW = (rtW + 1u) / 2u; if (halfW < 1u) halfW = 1u;
    NSUInteger halfH = (rtH + 1u) / 2u; if (halfH < 1u) halfH = 1u;
    NSUInteger qtrW  = (halfW + 1u) / 2u; if (qtrW < 1u) qtrW = 1u;
    NSUInteger qtrH  = (halfH + 1u) / 2u; if (qtrH < 1u) qtrH = 1u;

    MTLTextureDescriptor *dFull = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                     width:rtW height:rtH mipmapped:NO];
    dFull.storageMode = MTLStorageModePrivate;
    dFull.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;

    MTLTextureDescriptor *dHalf = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                     width:halfW height:halfH mipmapped:NO];
    dHalf.storageMode = MTLStorageModePrivate;
    dHalf.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;

    MTLTextureDescriptor *dQtr = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                    width:qtrW height:qtrH mipmapped:NO];
    dQtr.storageMode = MTLStorageModePrivate;
    dQtr.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;

    _sceneTex       = [_device newTextureWithDescriptor:dFull];
    _blurHalfTex    = [_device newTextureWithDescriptor:dHalf];
    _blurQuarterTex = [_device newTextureWithDescriptor:dQtr];
    if (_sceneTex && _blurHalfTex && _blurQuarterTex) {
        _blurTexW = rtW;
        _blurTexH = rtH;
        _blurIdleFrames = 0;
        return YES;
    }
    _sceneTex = nil;
    _blurHalfTex = nil;
    _blurQuarterTex = nil;
    _blurTexW = _blurTexH = 0;
    return NO;
}

/* =========================================================================
 * Render Command Encoder State-Shadowing Cache (Zero Redundant Metal Calls)
 * ========================================================================= */
typedef struct {
    __unsafe_unretained id<MTLRenderPipelineState> pipeline;
    __unsafe_unretained id<MTLBuffer>              vtxBuf1;
    NSUInteger                                     vtxOff1;
    __unsafe_unretained id<MTLBuffer>              fragBuf0;
    NSUInteger                                     fragOff0;
    __unsafe_unretained id<MTLTexture>             fragTex0;
    MTLScissorRect                                 scissor;
    BOOL                                           fuBound;
    BOOL                                           fragBuf0IsBytes;
    simd_float4                                    lastVecRclipRect;
    float                                          lastVecRclipRad;
    BOOL                                           hasVecRclip;
} MfMetalEncoderState;

static inline void mf_enc_state_init(MfMetalEncoderState *st, MTLScissorRect fullScissor) {
    st->pipeline         = nil;
    st->vtxBuf1          = nil;
    st->vtxOff1          = NSUIntegerMax;
    st->fragBuf0         = nil;
    st->fragOff0         = NSUIntegerMax;
    st->fragTex0         = nil;
    st->scissor          = fullScissor;
    st->fuBound          = NO;
    st->fragBuf0IsBytes  = NO;
    st->lastVecRclipRect = simd_make_float4(0, 0, 0, 0);
    st->lastVecRclipRad  = -1.0f;
    st->hasVecRclip      = NO;
}

static inline void mf_enc_set_pipeline(id<MTLRenderCommandEncoder> enc,
                                       MfMetalEncoderState *st,
                                       id<MTLRenderPipelineState> pipe) {
    if (st->pipeline != pipe) {
        [enc setRenderPipelineState:pipe];
        st->pipeline = pipe;
    }
}

static inline void mf_enc_set_frame_uniforms(id<MTLRenderCommandEncoder> enc,
                                             MfMetalEncoderState *st,
                                             const MfFrameUniforms *fu) {
    if (!st->fuBound) {
        [enc setVertexBytes:fu length:sizeof(*fu) atIndex:0];
        st->fuBound = YES;
    }
}

static inline void mf_enc_set_vtx_buf1(id<MTLRenderCommandEncoder> enc,
                                       MfMetalEncoderState *st,
                                       id<MTLBuffer> buf,
                                       NSUInteger off) {
    if (st->vtxBuf1 == buf) {
        if (st->vtxOff1 != off) {
            [enc setVertexBufferOffset:off atIndex:1];
            st->vtxOff1 = off;
        }
    } else {
        [enc setVertexBuffer:buf offset:off atIndex:1];
        st->vtxBuf1 = buf;
        st->vtxOff1 = off;
    }
}

static inline void mf_enc_set_frag_buf0(id<MTLRenderCommandEncoder> enc,
                                        MfMetalEncoderState *st,
                                        id<MTLBuffer> buf,
                                        NSUInteger off) {
    if (!st->fragBuf0IsBytes && st->fragBuf0 == buf) {
        if (st->fragOff0 != off) {
            [enc setFragmentBufferOffset:off atIndex:0];
            st->fragOff0 = off;
        }
    } else {
        [enc setFragmentBuffer:buf offset:off atIndex:0];
        st->fragBuf0 = buf;
        st->fragOff0 = off;
        st->fragBuf0IsBytes = NO;
    }
}

static inline void mf_enc_set_frag_bytes0(id<MTLRenderCommandEncoder> enc,
                                          MfMetalEncoderState *st,
                                          const void *bytes,
                                          NSUInteger len) {
    [enc setFragmentBytes:bytes length:len atIndex:0];
    st->fragBuf0 = nil;
    st->fragOff0 = NSUIntegerMax;
    st->fragBuf0IsBytes = YES;
}

static inline void mf_enc_set_frag_tex0(id<MTLRenderCommandEncoder> enc,
                                        MfMetalEncoderState *st,
                                        id<MTLTexture> tex) {
    if (st->fragTex0 != tex) {
        [enc setFragmentTexture:tex atIndex:0];
        st->fragTex0 = tex;
    }
}

static inline void mf_enc_set_scissor(id<MTLRenderCommandEncoder> enc,
                                      MfMetalEncoderState *st,
                                      MTLScissorRect target) {
    if (!mf_scissor_eq(st->scissor, target)) {
        [enc setScissorRect:target];
        st->scissor = target;
    }
}

/* =========================================================================
 * Render Pass Encoding (Base Layer -> Optional Dual-Kawase -> Overlay Layer)
 * ========================================================================= */
- (void)encodeInstancedBatchesWithEnc:(id<MTLRenderCommandEncoder>)enc
                                state:(MfMetalEncoderState *)encState
                              batches:(const MfClipBatch *)batches
                               batchN:(int)batchN
                          fullScissor:(MTLScissorRect)fullScissor
                                  rtW:(NSUInteger)rtW
                                  rtH:(NSUInteger)rtH
                            drawCalls:(uint32_t *)drawCalls
                       trackSecondary:(uint32_t *)secondaryCalls {
    for (int i = 0; i < batchN; i++) {
        const MfClipBatch *b = &batches[i];
        if (b->count == 0) continue;
        MTLScissorRect target = fullScissor;
        if (b->has_clip) {
            BOOL empty = NO;
            target = mf_scissor_from_logical(b->clip, _vpW, _vpH, rtW, rtH, &empty);
            if (empty) continue;
        }
        mf_enc_set_scissor(enc, encState, target);
        [enc drawPrimitives:MTLPrimitiveTypeTriangle
                vertexStart:0
                vertexCount:6
              instanceCount:(NSUInteger)b->count
               baseInstance:(NSUInteger)b->start];
        (*drawCalls)++;
        if (secondaryCalls) (*secondaryCalls)++;
    }
}

/* filterMode: 0 = all SDF batches (no backdrop texture), 1 = skip backdrop batches, 2 = ONLY backdrop batches, 3 = all with backdrop switching */
- (void)encodeSdfBatchesWithEnc:(id<MTLRenderCommandEncoder>)enc
                          state:(MfMetalEncoderState *)encState
                       uniforms:(const MfFrameUniforms *)fu
                        instBuf:(id<MTLBuffer>)instBuf
                         offset:(NSUInteger)off
                        batches:(const MfClipBatch *)batches
                         batchN:(int)batchN
                        blurTex:(id<MTLTexture>)blurTex
                     filterMode:(int)filterMode
                    fullScissor:(MTLScissorRect)fullScissor
                            rtW:(NSUInteger)rtW
                            rtH:(NSUInteger)rtH
                      drawCalls:(uint32_t *)drawCalls {
    for (int i = 0; i < batchN; i++) {
        const MfClipBatch *b = &batches[i];
        if (b->count == 0) continue;
        if (filterMode == 1 && b->is_backdrop) continue;
        if (filterMode == 2 && !b->is_backdrop) continue;

        MTLScissorRect target = fullScissor;
        if (b->has_clip) {
            BOOL empty = NO;
            target = mf_scissor_from_logical(b->clip, _vpW, _vpH, rtW, rtH, &empty);
            if (empty) continue;
        }

        if (b->is_backdrop && blurTex && _backdropPipe) {
            mf_enc_set_pipeline(enc, encState, _backdropPipe);
            mf_enc_set_frag_tex0(enc, encState, blurTex);
        } else {
            mf_enc_set_pipeline(enc, encState, _sdfPipe);
        }
        mf_enc_set_frame_uniforms(enc, encState, fu);
        mf_enc_set_vtx_buf1(enc, encState, instBuf, off);
        mf_enc_set_scissor(enc, encState, target);
        [enc drawPrimitives:MTLPrimitiveTypeTriangle
                vertexStart:0
                vertexCount:6
              instanceCount:(NSUInteger)b->count
               baseInstance:(NSUInteger)b->start];
        (*drawCalls)++;
    }
}

- (void)encodeVecBatchesWithEnc:(id<MTLRenderCommandEncoder>)enc
                          state:(MfMetalEncoderState *)encState
                         idxBuf:(id<MTLBuffer>)idxBuf
                         idxOff:(NSUInteger)idxOff
                        batches:(const MfClipBatch *)batches
                         batchN:(int)batchN
                    fullScissor:(MTLScissorRect)fullScissor
                            rtW:(NSUInteger)rtW
                            rtH:(NSUInteger)rtH
                      drawCalls:(uint32_t *)drawCalls
                   vecDrawCalls:(uint32_t *)vecDrawCalls {
    for (int i = 0; i < batchN; i++) {
        const MfClipBatch *b = &batches[i];
        if (b->count < 3u) continue;
        MTLScissorRect target = fullScissor;
        if (b->has_clip) {
            BOOL empty = NO;
            target = mf_scissor_from_logical(b->clip, _vpW, _vpH, rtW, rtH, &empty);
            if (empty) continue;
        }
        mf_enc_set_scissor(enc, encState, target);
        if (!encState->hasVecRclip || !encState->fragBuf0IsBytes ||
            encState->lastVecRclipRad != b->rclip_radius ||
            (b->rclip_radius > 0.01f && !mf_float4_eq(encState->lastVecRclipRect, b->rclip_rect))) {
            MfVecClipUniforms vc = {
                b->rclip_rect,
                simd_make_float4(b->rclip_radius, 0.0f, 0.0f, 0.0f)
            };
            mf_enc_set_frag_bytes0(enc, encState, &vc, sizeof(vc));
            encState->lastVecRclipRect = b->rclip_rect;
            encState->lastVecRclipRad = b->rclip_radius;
            encState->hasVecRclip = YES;
        }
        [enc drawIndexedPrimitives:MTLPrimitiveTypeTriangle
                        indexCount:(NSUInteger)b->count
                         indexType:MTLIndexTypeUInt32
                       indexBuffer:idxBuf
                 indexBufferOffset:idxOff + (NSUInteger)b->start * sizeof(uint32_t)];
        (*drawCalls)++;
        if (vecDrawCalls) (*vecDrawCalls)++;
    }
}

- (void)encodeLayerWithEnc:(id<MTLRenderCommandEncoder>)enc
                     state:(MfMetalEncoderState *)encState
                  uniforms:(const MfFrameUniforms *)fu
                   instBuf:(id<MTLBuffer>)instBuf
                instBufCap:(NSUInteger)instBufCap
                 bufOffset:(NSUInteger *)bufOffset
                 vecVtxBuf:(id<MTLBuffer>)vecVtxBuf
              vecVtxBufCap:(NSUInteger)vecVtxBufCap
              vecVtxOffset:(NSUInteger *)vecVtxOffset
                 vecIdxBuf:(id<MTLBuffer>)vecIdxBuf
              vecIdxBufCap:(NSUInteger)vecIdxBufCap
              vecIdxOffset:(NSUInteger *)vecIdxOffset
                 outSdfOff:(NSUInteger *)outSdfOff
                       rtW:(NSUInteger)rtW
                       rtH:(NSUInteger)rtH
               fullScissor:(MTLScissorRect)fullScissor
                 drawCalls:(uint32_t *)drawCalls
            atlasDrawCalls:(uint32_t *)atlasDrawCalls
              vecDrawCalls:(uint32_t *)vecDrawCalls
                   blurTex:(id<MTLTexture>)blurTex
             sdfFilterMode:(int)sdfFilterMode
                       sdf:(const MfSdfInstance *)sdf sdfN:(int)sdfN
                sdfBatches:(const MfClipBatch *)sdfB sdfBatchN:(int)sdfBN
                  vecVerts:(const MfVecVertex *)vecVerts vecVtxN:(uint32_t)vecVtxN
                vecIndices:(const uint32_t *)vecIndices vecIdxN:(uint32_t)vecIdxN
                vecBatches:(const MfClipBatch *)vecB vecBatchN:(int)vecBN
                     lines:(const MfLineInstance *)lines lineN:(int)lineN
               lineBatches:(const MfClipBatch *)lineB lineBatchN:(int)lineBN
                     parts:(const MfParticleInstance *)parts partN:(int)partN
               partBatches:(const MfClipBatch *)partB partBatchN:(int)partBN
                    glyphs:(const MfGlyphInstance *)glyphs glyphN:(int)glyphN
              glyphBatches:(const MfClipBatch *)glyphB glyphBatchN:(int)glyphBN
                     quads:(const MfQueuedQuad *)quads quadN:(int)quadN {
    uint8_t *dst = instBuf ? (uint8_t *)instBuf.contents : NULL;
    if (outSdfOff) *outSdfOff = 0;

    if (sdfN > 0 && sdfBN > 0 && _sdfPipe && dst && sdf && sdfB) {
        NSUInteger bytes = (NSUInteger)sdfN * sizeof(MfSdfInstance);
        NSUInteger off = *bufOffset;
        if (off + bytes <= instBufCap) {
            memcpy(dst + off, sdf, bytes);
            if (outSdfOff) *outSdfOff = off;
            [self encodeSdfBatchesWithEnc:enc state:encState uniforms:fu instBuf:instBuf offset:off
                                  batches:sdfB batchN:sdfBN blurTex:blurTex filterMode:sdfFilterMode
                              fullScissor:fullScissor rtW:rtW rtH:rtH drawCalls:drawCalls];
            *bufOffset = off + mf_align256(bytes);
        }
    }
    if (vecVtxN > 0u && vecIdxN >= 3u && vecBN > 0 && _vecPipe && vecVtxBuf && vecIdxBuf && vecVerts && vecIndices && vecB) {
        uint8_t *vDst = (uint8_t *)vecVtxBuf.contents;
        uint8_t *iDst = (uint8_t *)vecIdxBuf.contents;
        NSUInteger vBytes = (NSUInteger)vecVtxN * sizeof(MfVecVertex);
        NSUInteger iBytes = (NSUInteger)vecIdxN * sizeof(uint32_t);
        NSUInteger vOff = *vecVtxOffset;
        NSUInteger iOff = *vecIdxOffset;
        if (vDst && iDst && vOff + vBytes <= vecVtxBufCap && iOff + iBytes <= vecIdxBufCap) {
            memcpy(vDst + vOff, vecVerts, vBytes);
            memcpy(iDst + iOff, vecIndices, iBytes);
            mf_enc_set_pipeline(enc, encState, _vecPipe);
            mf_enc_set_frame_uniforms(enc, encState, fu);
            mf_enc_set_vtx_buf1(enc, encState, vecVtxBuf, vOff);
            [self encodeVecBatchesWithEnc:enc state:encState idxBuf:vecIdxBuf idxOff:iOff
                                  batches:vecB batchN:vecBN
                              fullScissor:fullScissor
                                      rtW:rtW rtH:rtH drawCalls:drawCalls vecDrawCalls:vecDrawCalls];
            *vecVtxOffset = vOff + mf_align256(vBytes);
            *vecIdxOffset = iOff + mf_align256(iBytes);
        }
    }
    if (lineN > 0 && lineBN > 0 && _linePipe && dst && lines && lineB) {
        NSUInteger bytes = (NSUInteger)lineN * sizeof(MfLineInstance);
        NSUInteger off = *bufOffset;
        if (off + bytes <= instBufCap) {
            memcpy(dst + off, lines, bytes);
            mf_enc_set_pipeline(enc, encState, _linePipe);
            mf_enc_set_frame_uniforms(enc, encState, fu);
            mf_enc_set_vtx_buf1(enc, encState, instBuf, off);
            [self encodeInstancedBatchesWithEnc:enc state:encState batches:lineB batchN:lineBN
                                    fullScissor:fullScissor
                                            rtW:rtW rtH:rtH drawCalls:drawCalls trackSecondary:NULL];
            *bufOffset = off + mf_align256(bytes);
        }
    }
    if (partN > 0 && partBN > 0 && _particlePipe && dst && parts && partB) {
        NSUInteger bytes = (NSUInteger)partN * sizeof(MfParticleInstance);
        NSUInteger off = *bufOffset;
        if (off + bytes <= instBufCap) {
            memcpy(dst + off, parts, bytes);
            mf_enc_set_pipeline(enc, encState, _particlePipe);
            mf_enc_set_frame_uniforms(enc, encState, fu);
            mf_enc_set_vtx_buf1(enc, encState, instBuf, off);
            [self encodeInstancedBatchesWithEnc:enc state:encState batches:partB batchN:partBN
                                    fullScissor:fullScissor
                                            rtW:rtW rtH:rtH drawCalls:drawCalls trackSecondary:NULL];
            *bufOffset = off + mf_align256(bytes);
        }
    }
    if (glyphN > 0 && glyphBN > 0 && _atlasTextPipe && _atlasTex && dst && glyphs && glyphB) {
        NSUInteger bytes = (NSUInteger)glyphN * sizeof(MfGlyphInstance);
        NSUInteger off = *bufOffset;
        if (off + bytes <= instBufCap) {
            memcpy(dst + off, glyphs, bytes);
            mf_enc_set_pipeline(enc, encState, _atlasTextPipe);
            mf_enc_set_frame_uniforms(enc, encState, fu);
            mf_enc_set_vtx_buf1(enc, encState, instBuf, off);
            mf_enc_set_frag_tex0(enc, encState, _atlasTex);
            [self encodeInstancedBatchesWithEnc:enc state:encState batches:glyphB batchN:glyphBN
                                    fullScissor:fullScissor
                                            rtW:rtW rtH:rtH drawCalls:drawCalls trackSecondary:atlasDrawCalls];
            *bufOffset = off + mf_align256(bytes);
        }
    }
    if (quadN > 0 && _quadPipe && dst && quads) {
        NSUInteger bytes = (NSUInteger)quadN * sizeof(MfQuadUniforms);
        NSUInteger off = *bufOffset;
        if (off + bytes <= instBufCap) {
            MfQuadUniforms *qDst = (MfQuadUniforms *)(dst + off);
            for (int i = 0; i < quadN; i++) {
                qDst[i] = quads[i].q;
            }
            mf_enc_set_pipeline(enc, encState, _quadPipe);
            mf_enc_set_frame_uniforms(enc, encState, fu);
            mf_enc_set_vtx_buf1(enc, encState, instBuf, off);
            for (int i = 0; i < quadN; i++) {
                if (!quads[i].tex) continue;
                MTLScissorRect target = fullScissor;
                if (quads[i].has_hw_clip) {
                    BOOL empty = NO;
                    target = mf_scissor_from_logical(quads[i].hw_clip, _vpW, _vpH, rtW, rtH, &empty);
                    if (empty) continue;
                }
                mf_enc_set_scissor(enc, encState, target);
                mf_enc_set_frag_tex0(enc, encState, quads[i].tex);
                int startIdx = i;
                NSUInteger runLen = 1;
                while (i + 1 < quadN && quads[i + 1].tex == quads[startIdx].tex) {
                    const MfQueuedQuad *nx = &quads[i + 1];
                    if (nx->has_hw_clip != quads[startIdx].has_hw_clip ||
                        (nx->has_hw_clip && !mf_float4_eq(nx->hw_clip, quads[startIdx].hw_clip))) {
                        MTLScissorRect nxTarget = fullScissor;
                        if (nx->has_hw_clip) {
                            BOOL nxEmpty = NO;
                            nxTarget = mf_scissor_from_logical(nx->hw_clip, _vpW, _vpH, rtW, rtH, &nxEmpty);
                            if (nxEmpty) break;
                        }
                        if (!mf_scissor_eq(target, nxTarget)) break;
                    }
                    runLen++;
                    i++;
                }
                [enc drawPrimitives:MTLPrimitiveTypeTriangle
                        vertexStart:0
                        vertexCount:6
                      instanceCount:runLen
                       baseInstance:(NSUInteger)startIdx];
                (*drawCalls)++;
            }
            *bufOffset = off + mf_align256(bytes);
        }
    }
}

- (void)encodeCssQueueWithEnc:(id<MTLRenderCommandEncoder>)enc
                        state:(MfMetalEncoderState *)encState
                     uniforms:(const MfFrameUniforms *)fu
                       cssBuf:(id<MTLBuffer>)cssBuf
                    cssBufCap:(NSUInteger)cssBufCap
                 cssBufOffset:(NSUInteger *)cssBufOffset
                         cmds:(const MfCssDrawCmd *)cmds cmdN:(int)cmdN
                        boxes:(const MfCssBoxUniforms *)boxes boxN:(int)boxN
                         imgs:(const MfCssImageUniforms *)imgs imgN:(int)imgN
                      blurTex:(id<MTLTexture>)blurTex
                  fullScissor:(MTLScissorRect)fullScissor
                          rtW:(NSUInteger)rtW
                          rtH:(NSUInteger)rtH
                    drawCalls:(uint32_t *)drawCalls {
    if (!cmds || cmdN <= 0 || !cssBuf) return;
    uint8_t *dst = (uint8_t *)cssBuf.contents;
    if (!dst) return;

    NSUInteger boxOff = 0;
    BOOL hasBoxes = NO;
    if (boxN > 0 && boxes) {
        NSUInteger bytes = (NSUInteger)boxN * sizeof(MfCssBoxUniforms);
        if (*cssBufOffset + bytes <= cssBufCap) {
            boxOff = *cssBufOffset;
            memcpy(dst + boxOff, boxes, bytes);
            *cssBufOffset = boxOff + mf_align256(bytes);
            hasBoxes = YES;
        }
    }

    NSUInteger imgOff = 0;
    BOOL hasImgs = NO;
    if (imgN > 0 && imgs) {
        NSUInteger bytes = (NSUInteger)imgN * sizeof(MfCssImageUniforms);
        if (*cssBufOffset + bytes <= cssBufCap) {
            imgOff = *cssBufOffset;
            memcpy(dst + imgOff, imgs, bytes);
            *cssBufOffset = imgOff + mf_align256(bytes);
            hasImgs = YES;
        }
    }

    for (int i = 0; i < cmdN; i++) {
        const MfCssDrawCmd *c = &cmds[i];
        MTLScissorRect target = fullScissor;
        if (c->has_hw_clip) {
            BOOL empty = NO;
            target = mf_scissor_from_logical(c->hw_clip, _vpW, _vpH, rtW, rtH, &empty);
            if (empty) continue;
        }

        if (c->kind == MF_CSS_CMD_BOX) {
            id<MTLRenderPipelineState> want = _cssBoxPipe[c->blend_mode & 3u];
            if (!want || !hasBoxes || c->data_idx >= (uint32_t)boxN) continue;
            mf_enc_set_scissor(enc, encState, target);
            mf_enc_set_pipeline(enc, encState, want);
            mf_enc_set_frame_uniforms(enc, encState, fu);
            mf_enc_set_vtx_buf1(enc, encState, cssBuf, boxOff);
            mf_enc_set_frag_buf0(enc, encState, cssBuf, boxOff);
            /* Batch consecutive CSS boxes with matching blend mode, scissor & contiguous indices */
            uint32_t startIdx = c->data_idx;
            NSUInteger runLen = 1;
            while (i + 1 < cmdN) {
                const MfCssDrawCmd *nx = &cmds[i + 1];
                if (nx->kind != MF_CSS_CMD_BOX ||
                    nx->blend_mode != c->blend_mode ||
                    nx->data_idx != startIdx + (uint32_t)runLen ||
                    nx->data_idx >= (uint32_t)boxN) {
                    break;
                }
                if (nx->has_hw_clip != c->has_hw_clip ||
                    (nx->has_hw_clip && !mf_float4_eq(nx->hw_clip, c->hw_clip))) {
                    MTLScissorRect nxTarget = fullScissor;
                    if (nx->has_hw_clip) {
                        BOOL nxEmpty = NO;
                        nxTarget = mf_scissor_from_logical(nx->hw_clip, _vpW, _vpH, rtW, rtH, &nxEmpty);
                        if (nxEmpty) break;
                    }
                    if (!mf_scissor_eq(target, nxTarget)) break;
                }
                runLen++;
                i++;
            }
            [enc drawPrimitives:MTLPrimitiveTypeTriangle
                    vertexStart:0
                    vertexCount:6
                  instanceCount:runLen
                   baseInstance:(NSUInteger)startIdx];
            (*drawCalls)++;
        } else if (c->kind == MF_CSS_CMD_IMAGE) {
            id<MTLRenderPipelineState> want = _cssImagePipe[c->blend_mode & 3u];
            if (!want || !hasImgs || !c->tex || c->data_idx >= (uint32_t)imgN) continue;
            mf_enc_set_scissor(enc, encState, target);
            mf_enc_set_pipeline(enc, encState, want);
            mf_enc_set_frame_uniforms(enc, encState, fu);
            mf_enc_set_vtx_buf1(enc, encState, cssBuf, imgOff);
            mf_enc_set_frag_buf0(enc, encState, cssBuf, imgOff);
            mf_enc_set_frag_tex0(enc, encState, c->tex);
            uint32_t startIdx = c->data_idx;
            NSUInteger runLen = 1;
            while (i + 1 < cmdN) {
                const MfCssDrawCmd *nx = &cmds[i + 1];
                if (nx->kind != MF_CSS_CMD_IMAGE ||
                    nx->blend_mode != c->blend_mode ||
                    nx->tex != c->tex ||
                    nx->data_idx != startIdx + (uint32_t)runLen ||
                    nx->data_idx >= (uint32_t)imgN) {
                    break;
                }
                if (nx->has_hw_clip != c->has_hw_clip ||
                    (nx->has_hw_clip && !mf_float4_eq(nx->hw_clip, c->hw_clip))) {
                    MTLScissorRect nxTarget = fullScissor;
                    if (nx->has_hw_clip) {
                        BOOL nxEmpty = NO;
                        nxTarget = mf_scissor_from_logical(nx->hw_clip, _vpW, _vpH, rtW, rtH, &nxEmpty);
                        if (nxEmpty) break;
                    }
                    if (!mf_scissor_eq(target, nxTarget)) break;
                }
                runLen++;
                i++;
            }
            [enc drawPrimitives:MTLPrimitiveTypeTriangle
                    vertexStart:0
                    vertexCount:6
                  instanceCount:runLen
                   baseInstance:(NSUInteger)startIdx];
            (*drawCalls)++;
        } else if (c->kind == MF_CSS_CMD_BACKDROP) {
            if (!_cssBackdropPipe || !hasBoxes || !blurTex || c->data_idx >= (uint32_t)boxN) continue;
            mf_enc_set_scissor(enc, encState, target);
            mf_enc_set_pipeline(enc, encState, _cssBackdropPipe);
            mf_enc_set_frame_uniforms(enc, encState, fu);
            mf_enc_set_vtx_buf1(enc, encState, cssBuf, boxOff);
            mf_enc_set_frag_buf0(enc, encState, cssBuf, boxOff);
            mf_enc_set_frag_tex0(enc, encState, blurTex);
            uint32_t startIdx = c->data_idx;
            NSUInteger runLen = 1;
            while (i + 1 < cmdN) {
                const MfCssDrawCmd *nx = &cmds[i + 1];
                if (nx->kind != MF_CSS_CMD_BACKDROP ||
                    nx->data_idx != startIdx + (uint32_t)runLen ||
                    nx->data_idx >= (uint32_t)boxN) {
                    break;
                }
                if (nx->has_hw_clip != c->has_hw_clip ||
                    (nx->has_hw_clip && !mf_float4_eq(nx->hw_clip, c->hw_clip))) {
                    MTLScissorRect nxTarget = fullScissor;
                    if (nx->has_hw_clip) {
                        BOOL nxEmpty = NO;
                        nxTarget = mf_scissor_from_logical(nx->hw_clip, _vpW, _vpH, rtW, rtH, &nxEmpty);
                        if (nxEmpty) break;
                    }
                    if (!mf_scissor_eq(target, nxTarget)) break;
                }
                runLen++;
                i++;
            }
            [enc drawPrimitives:MTLPrimitiveTypeTriangle
                    vertexStart:0
                    vertexCount:6
                  instanceCount:runLen
                   baseInstance:(NSUInteger)startIdx];
            (*drawCalls)++;
        }
    }
}

- (void)encodeFrameToTarget:(id<MTLTexture>)targetTex
                 commandBuf:(id<MTLCommandBuffer>)cb
                   uniforms:(const MfFrameUniforms *)fu
                       slot:(NSUInteger)slot
                  drawCalls:(uint32_t *)drawCalls
             atlasDrawCalls:(uint32_t *)atlasDrawCalls
               vecDrawCalls:(uint32_t *)vecDrawCalls {
    NSUInteger rtW = targetTex.width;
    NSUInteger rtH = targetTex.height;
    MTLScissorRect fullScissor = { 0, 0, rtW, rtH };
    NSUInteger bufOffset = 0;
    NSUInteger vecVtxOffset = 0;
    NSUInteger vecIdxOffset = 0;
    NSUInteger cssBufOffset = 0;

    /* Lazily allocate / grow per-slot Metal buffers strictly to active frame demand */
    NSUInteger needInstBytes =
        (_sdfN > 0 ? mf_align256((NSUInteger)_sdfN * sizeof(MfSdfInstance)) : 0) +
        (_ovSdfN > 0 ? mf_align256((NSUInteger)_ovSdfN * sizeof(MfSdfInstance)) : 0) +
        (_lineN > 0 ? mf_align256((NSUInteger)_lineN * sizeof(MfLineInstance)) : 0) +
        (_ovLineN > 0 ? mf_align256((NSUInteger)_ovLineN * sizeof(MfLineInstance)) : 0) +
        (_partN > 0 ? mf_align256((NSUInteger)_partN * sizeof(MfParticleInstance)) : 0) +
        (_ovPartN > 0 ? mf_align256((NSUInteger)_ovPartN * sizeof(MfParticleInstance)) : 0) +
        (_glyphN > 0 ? mf_align256((NSUInteger)_glyphN * sizeof(MfGlyphInstance)) : 0) +
        (_ovGlyphN > 0 ? mf_align256((NSUInteger)_ovGlyphN * sizeof(MfGlyphInstance)) : 0) +
        (_quadN > 0 ? mf_align256((NSUInteger)_quadN * sizeof(MfQuadUniforms)) : 0) +
        (_ovQuadN > 0 ? mf_align256((NSUInteger)_ovQuadN * sizeof(MfQuadUniforms)) : 0);
    NSUInteger needVecVtxBytes =
        (_vecVtxN > 0u ? mf_align256((NSUInteger)_vecVtxN * sizeof(MfVecVertex)) : 0) +
        (_ovVecVtxN > 0u ? mf_align256((NSUInteger)_ovVecVtxN * sizeof(MfVecVertex)) : 0);
    NSUInteger needVecIdxBytes =
        (_vecIdxN > 0u ? mf_align256((NSUInteger)_vecIdxN * sizeof(uint32_t)) : 0) +
        (_ovVecIdxN > 0u ? mf_align256((NSUInteger)_ovVecIdxN * sizeof(uint32_t)) : 0);
    NSUInteger needCssBytes =
        (_cssBoxN > 0 ? mf_align256((NSUInteger)_cssBoxN * sizeof(MfCssBoxUniforms)) : 0) +
        (_ovCssBoxN > 0 ? mf_align256((NSUInteger)_ovCssBoxN * sizeof(MfCssBoxUniforms)) : 0) +
        (_cssImgN > 0 ? mf_align256((NSUInteger)_cssImgN * sizeof(MfCssImageUniforms)) : 0) +
        (_ovCssImgN > 0 ? mf_align256((NSUInteger)_ovCssImgN * sizeof(MfCssImageUniforms)) : 0);

    id<MTLBuffer> instBuf   = [self _ensureMtlBuffer:&_instBuf[slot]   cap:&_instBufCap[slot]   minNeed:needInstBytes   maxCap:_instBufMaxSize];
    id<MTLBuffer> vecVtxBuf = [self _ensureMtlBuffer:&_vecVtxBuf[slot] cap:&_vecVtxBufCap[slot] minNeed:needVecVtxBytes maxCap:_vecVtxBufMaxSize];
    id<MTLBuffer> vecIdxBuf = [self _ensureMtlBuffer:&_vecIdxBuf[slot] cap:&_vecIdxBufCap[slot] minNeed:needVecIdxBytes maxCap:_vecIdxBufMaxSize];
    id<MTLBuffer> cssBuf    = [self _ensureMtlBuffer:&_cssBuf[slot]    cap:&_cssBufCap[slot]    minNeed:needCssBytes    maxCap:_cssBufMaxSize];
    NSUInteger instBufCap   = _instBufCap[slot];
    NSUInteger vecVtxBufCap = _vecVtxBufCap[slot];
    NSUInteger vecIdxBufCap = _vecIdxBufCap[slot];
    NSUInteger cssBufCap    = _cssBufCap[slot];

    BOOL useKawase = _hasBackdropBlur && _kawaseDownPipe && _kawaseUpPipe && _blitPipe && (_backdropPipe || _cssBackdropPipe) &&
                     [self _ensureBlurTargetsForWidth:rtW height:rtH];
    if (useKawase) {
        _blurIdleFrames = 0;
    } else if (_sceneTex || _blurHalfTex || _blurQuarterTex) {
        _blurIdleFrames++;
        if (_blurTexW != rtW || _blurTexH != rtH || _blurIdleFrames >= MF_BLUR_IDLE_RELEASE_FRAMES) {
            [self releaseUnusedTargets];
        }
    }

    if (!useKawase) {
        /* Zero-overhead single-pass render directly into target texture (cached RPD, zero ObjC allocs) */
        _mainRpd.colorAttachments[0].texture = targetTex;
        _mainRpd.colorAttachments[0].clearColor = MTLClearColorMake(_clearColor.x, _clearColor.y, _clearColor.z, _clearColor.w);

        id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:_mainRpd];
        _mainRpd.colorAttachments[0].texture = nil;
        MfMetalEncoderState encState;
        mf_enc_state_init(&encState, fullScissor);
        [self encodeLayerWithEnc:enc state:&encState uniforms:fu
                         instBuf:instBuf instBufCap:instBufCap bufOffset:&bufOffset
                       vecVtxBuf:vecVtxBuf vecVtxBufCap:vecVtxBufCap vecVtxOffset:&vecVtxOffset
                       vecIdxBuf:vecIdxBuf vecIdxBufCap:vecIdxBufCap vecIdxOffset:&vecIdxOffset outSdfOff:NULL
                             rtW:rtW rtH:rtH fullScissor:fullScissor
                       drawCalls:drawCalls atlasDrawCalls:atlasDrawCalls vecDrawCalls:vecDrawCalls
                         blurTex:nil sdfFilterMode:0
                             sdf:_sdf sdfN:_sdfN sdfBatches:_sdfBatches sdfBatchN:_sdfBatchN
                        vecVerts:_vecVerts vecVtxN:_vecVtxN vecIndices:_vecIndices vecIdxN:_vecIdxN vecBatches:_vecBatches vecBatchN:_vecBatchN
                           lines:_lines lineN:_lineN lineBatches:_lineBatches lineBatchN:_lineBatchN
                           parts:_parts partN:_partN partBatches:_partBatches partBatchN:_partBatchN
                          glyphs:_glyphs glyphN:_glyphN glyphBatches:_glyphBatches glyphBatchN:_glyphBatchN
                           quads:_quads quadN:_quadN];
        [self encodeCssQueueWithEnc:enc state:&encState uniforms:fu cssBuf:cssBuf cssBufCap:cssBufCap cssBufOffset:&cssBufOffset
                               cmds:_cssCmds cmdN:_cssCmdN
                              boxes:_cssBoxes boxN:_cssBoxN imgs:_cssImgs imgN:_cssImgN blurTex:nil
                        fullScissor:fullScissor rtW:rtW rtH:rtH drawCalls:drawCalls];
        [self encodeCssQueueWithEnc:enc state:&encState uniforms:fu cssBuf:cssBuf cssBufCap:cssBufCap cssBufOffset:&cssBufOffset
                               cmds:_ovCssCmds cmdN:_ovCssCmdN
                              boxes:_ovCssBoxes boxN:_ovCssBoxN imgs:_ovCssImgs imgN:_ovCssImgN blurTex:nil
                        fullScissor:fullScissor rtW:rtW rtH:rtH drawCalls:drawCalls];
        [self encodeLayerWithEnc:enc state:&encState uniforms:fu
                         instBuf:instBuf instBufCap:instBufCap bufOffset:&bufOffset
                       vecVtxBuf:vecVtxBuf vecVtxBufCap:vecVtxBufCap vecVtxOffset:&vecVtxOffset
                       vecIdxBuf:vecIdxBuf vecIdxBufCap:vecIdxBufCap vecIdxOffset:&vecIdxOffset outSdfOff:NULL
                             rtW:rtW rtH:rtH fullScissor:fullScissor
                       drawCalls:drawCalls atlasDrawCalls:atlasDrawCalls vecDrawCalls:vecDrawCalls
                         blurTex:nil sdfFilterMode:0
                             sdf:_ovSdf sdfN:_ovSdfN sdfBatches:_ovSdfBatches sdfBatchN:_ovSdfBatchN
                        vecVerts:_ovVecVerts vecVtxN:_ovVecVtxN vecIndices:_ovVecIndices vecIdxN:_ovVecIdxN vecBatches:_ovVecBatches vecBatchN:_ovVecBatchN
                           lines:_ovLines lineN:_ovLineN lineBatches:_ovLineBatches lineBatchN:_ovLineBatchN
                           parts:_ovParts partN:_ovPartN partBatches:_ovPartBatches partBatchN:_ovPartBatchN
                          glyphs:_ovGlyphs glyphN:_ovGlyphN glyphBatches:_ovGlyphBatches glyphBatchN:_ovGlyphBatchN
                           quads:_ovQuads quadN:_ovQuadN];
        [enc endEncoding];
        return;
    }

    /* =====================================================================
     * Multi-Pass Real-Time Dual-Kawase Backdrop Blur Pipeline (<0.15ms GPU)
     *   Pass 1: Base Scene (incl. base 2D Vector Meshes & base CSS queue) -> _sceneTex (full-res)
     *   Pass 2: Kawase Downsample 1: _sceneTex -> _blurHalfTex (half-res)
     *   Pass 3: Kawase Downsample 2: _blurHalfTex -> _blurQuarterTex (quarter-res)
     *   Pass 4: Kawase Upsample:     _blurQuarterTex -> _blurHalfTex (half-res)
     *   Pass 5: Blit _sceneTex -> targetTex + Backdrop Blur SDFs + Overlay Layer + Overlay CSS queue
     * ===================================================================== */
    NSUInteger baseSdfOff = 0;
    {
        _mainRpd.colorAttachments[0].texture = _sceneTex;
        _mainRpd.colorAttachments[0].clearColor = MTLClearColorMake(_clearColor.x, _clearColor.y, _clearColor.z, _clearColor.w);

        id<MTLRenderCommandEncoder> enc1 = [cb renderCommandEncoderWithDescriptor:_mainRpd];
        _mainRpd.colorAttachments[0].texture = nil;
        MfMetalEncoderState encState1;
        mf_enc_state_init(&encState1, fullScissor);
        [self encodeLayerWithEnc:enc1 state:&encState1 uniforms:fu
                         instBuf:instBuf instBufCap:instBufCap bufOffset:&bufOffset
                       vecVtxBuf:vecVtxBuf vecVtxBufCap:vecVtxBufCap vecVtxOffset:&vecVtxOffset
                       vecIdxBuf:vecIdxBuf vecIdxBufCap:vecIdxBufCap vecIdxOffset:&vecIdxOffset outSdfOff:&baseSdfOff
                             rtW:rtW rtH:rtH fullScissor:fullScissor
                       drawCalls:drawCalls atlasDrawCalls:atlasDrawCalls vecDrawCalls:vecDrawCalls
                         blurTex:nil sdfFilterMode:1
                             sdf:_sdf sdfN:_sdfN sdfBatches:_sdfBatches sdfBatchN:_sdfBatchN
                        vecVerts:_vecVerts vecVtxN:_vecVtxN vecIndices:_vecIndices vecIdxN:_vecIdxN vecBatches:_vecBatches vecBatchN:_vecBatchN
                           lines:_lines lineN:_lineN lineBatches:_lineBatches lineBatchN:_lineBatchN
                           parts:_parts partN:_partN partBatches:_partBatches partBatchN:_partBatchN
                          glyphs:_glyphs glyphN:_glyphN glyphBatches:_glyphBatches glyphBatchN:_glyphBatchN
                           quads:_quads quadN:_quadN];
        [self encodeCssQueueWithEnc:enc1 state:&encState1 uniforms:fu cssBuf:cssBuf cssBufCap:cssBufCap cssBufOffset:&cssBufOffset
                               cmds:_cssCmds cmdN:_cssCmdN
                              boxes:_cssBoxes boxN:_cssBoxN imgs:_cssImgs imgN:_cssImgN blurTex:nil
                        fullScissor:fullScissor rtW:rtW rtH:rtH drawCalls:drawCalls];
        [enc1 endEncoding];
    }

    float blurOffset = fmaxf(0.5f, fminf(4.0f, _frameBlurStrength));

    /* Pass 2: Full -> Half Downsample */
    {
        _kawaseDown1Rpd.colorAttachments[0].texture = _blurHalfTex;
        id<MTLRenderCommandEncoder> enc2 = [cb renderCommandEncoderWithDescriptor:_kawaseDown1Rpd];
        _kawaseDown1Rpd.colorAttachments[0].texture = nil;
        MfKawaseUniforms ku = {
            simd_make_float2(1.0f / (float)rtW, 1.0f / (float)rtH),
            blurOffset, 0.0f
        };
        [enc2 setRenderPipelineState:_kawaseDownPipe];
        [enc2 setFragmentBytes:&ku length:sizeof(ku) atIndex:0];
        [enc2 setFragmentTexture:_sceneTex atIndex:0];
        [enc2 drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        (*drawCalls)++;
        [enc2 endEncoding];
    }

    /* Pass 3: Half -> Quarter Downsample */
    {
        _kawaseDown2Rpd.colorAttachments[0].texture = _blurQuarterTex;
        id<MTLRenderCommandEncoder> enc3 = [cb renderCommandEncoderWithDescriptor:_kawaseDown2Rpd];
        _kawaseDown2Rpd.colorAttachments[0].texture = nil;
        MfKawaseUniforms ku = {
            simd_make_float2(1.0f / (float)_blurHalfTex.width, 1.0f / (float)_blurHalfTex.height),
            blurOffset, 0.0f
        };
        [enc3 setRenderPipelineState:_kawaseDownPipe];
        [enc3 setFragmentBytes:&ku length:sizeof(ku) atIndex:0];
        [enc3 setFragmentTexture:_blurHalfTex atIndex:0];
        [enc3 drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        (*drawCalls)++;
        [enc3 endEncoding];
    }

    /* Pass 4: Quarter -> Half Tent Upsample */
    {
        _kawaseUpRpd.colorAttachments[0].texture = _blurHalfTex;
        id<MTLRenderCommandEncoder> enc4 = [cb renderCommandEncoderWithDescriptor:_kawaseUpRpd];
        _kawaseUpRpd.colorAttachments[0].texture = nil;
        MfKawaseUniforms ku = {
            simd_make_float2(1.0f / (float)_blurQuarterTex.width, 1.0f / (float)_blurQuarterTex.height),
            blurOffset, 0.0f
        };
        [enc4 setRenderPipelineState:_kawaseUpPipe];
        [enc4 setFragmentBytes:&ku length:sizeof(ku) atIndex:0];
        [enc4 setFragmentTexture:_blurQuarterTex atIndex:0];
        [enc4 drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        (*drawCalls)++;
        [enc4 endEncoding];
    }

    /* Pass 5: Composite Base Scene + Any Base Backdrop Rects + Overlay Layer */
    {
        _compositeRpd.colorAttachments[0].texture = targetTex;
        id<MTLRenderCommandEncoder> enc5 = [cb renderCommandEncoderWithDescriptor:_compositeRpd];
        _compositeRpd.colorAttachments[0].texture = nil;
        MfMetalEncoderState encState5;
        mf_enc_state_init(&encState5, fullScissor);
        mf_enc_set_pipeline(enc5, &encState5, _blitPipe);
        mf_enc_set_frag_tex0(enc5, &encState5, _sceneTex);
        [enc5 drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        (*drawCalls)++;

        if (_hasBaseBackdropBlur && _sdfN > 0 && _sdfBatchN > 0 && instBuf && _sdfBatches) {
            [self encodeSdfBatchesWithEnc:enc5 state:&encState5 uniforms:fu instBuf:instBuf offset:baseSdfOff
                                  batches:_sdfBatches batchN:_sdfBatchN blurTex:_blurHalfTex filterMode:2
                              fullScissor:fullScissor rtW:rtW rtH:rtH drawCalls:drawCalls];
        }
        [self encodeCssQueueWithEnc:enc5 state:&encState5 uniforms:fu cssBuf:cssBuf cssBufCap:cssBufCap cssBufOffset:&cssBufOffset
                               cmds:_ovCssCmds cmdN:_ovCssCmdN
                              boxes:_ovCssBoxes boxN:_ovCssBoxN imgs:_ovCssImgs imgN:_ovCssImgN blurTex:_blurHalfTex
                        fullScissor:fullScissor rtW:rtW rtH:rtH drawCalls:drawCalls];

        [self encodeLayerWithEnc:enc5 state:&encState5 uniforms:fu
                         instBuf:instBuf instBufCap:instBufCap bufOffset:&bufOffset
                       vecVtxBuf:vecVtxBuf vecVtxBufCap:vecVtxBufCap vecVtxOffset:&vecVtxOffset
                       vecIdxBuf:vecIdxBuf vecIdxBufCap:vecIdxBufCap vecIdxOffset:&vecIdxOffset outSdfOff:NULL
                             rtW:rtW rtH:rtH fullScissor:fullScissor
                       drawCalls:drawCalls atlasDrawCalls:atlasDrawCalls vecDrawCalls:vecDrawCalls
                         blurTex:_blurHalfTex sdfFilterMode:3
                             sdf:_ovSdf sdfN:_ovSdfN sdfBatches:_ovSdfBatches sdfBatchN:_ovSdfBatchN
                        vecVerts:_ovVecVerts vecVtxN:_ovVecVtxN vecIndices:_ovVecIndices vecIdxN:_ovVecIdxN vecBatches:_ovVecBatches vecBatchN:_ovVecBatchN
                           lines:_ovLines lineN:_ovLineN lineBatches:_ovLineBatches lineBatchN:_ovLineBatchN
                           parts:_ovParts partN:_ovPartN partBatches:_ovPartBatches partBatchN:_ovPartBatchN
                          glyphs:_ovGlyphs glyphN:_ovGlyphN glyphBatches:_ovGlyphBatches glyphBatchN:_ovGlyphBatchN
                           quads:_ovQuads quadN:_ovQuadN];
        [enc5 endEncoding];
    }
}

- (void)snapshotFrameStatsWithEncodeMs:(float)encodeMs
                             drawCalls:(uint32_t)drawCalls
                        atlasDrawCalls:(uint32_t)atlasDrawCalls
                          vecDrawCalls:(uint32_t)vecDrawCalls {
    _lastStats.lastCpuEncodeMs     = encodeMs;
    _lastStats.sdfCount            = (uint32_t)_sdfN;
    _lastStats.overlaySdfCount     = (uint32_t)_ovSdfN;
    _lastStats.lineCount           = (uint32_t)(_lineN + _ovLineN);
    _lastStats.particleCount       = (uint32_t)(_partN + _ovPartN);
    _lastStats.textQuadCount       = (uint32_t)(_quadN + _ovQuadN);
    _lastStats.drawCalls           = drawCalls;
    _lastStats.culledCount         = _curCulledCount;
    _lastStats.textCacheUsed       = _textCacheCount;
    _lastStats.textCacheCap        = MF_TEXT_CACHE_CAP;
    _lastStats.frameArenaUsed      = mf_frame_arena_used(&_frameArena);
    _lastStats.frameArenaPeak      = mf_frame_arena_peak(&_frameArena);
    _lastStats.atlasGlyphCount     = _atlasGlyphCount;
    _lastStats.atlasOccupancy      = (float)_atlasUsedPixels / (float)((uint64_t)MF_ATLAS_SIZE * (uint64_t)MF_ATLAS_SIZE);
    _lastStats.atlasHits           = atomic_load_explicit(&_atlasHits, memory_order_relaxed);
    _lastStats.atlasMisses         = atomic_load_explicit(&_atlasMisses, memory_order_relaxed);
    _lastStats.atlasGlyphInstances = (uint32_t)(_glyphN + _ovGlyphN);
    _lastStats.atlasDrawCalls      = atlasDrawCalls;
    _lastStats.vecVertices         = _vecVtxN + _ovVecVtxN;
    _lastStats.vecTriangles        = (_vecIdxN + _ovVecIdxN) / 3u;
    _lastStats.vecDrawCalls        = vecDrawCalls;
    _lastStats.unbalancedClipPops  = atomic_load_explicit(&_unbalancedClipPops, memory_order_relaxed);
}

- (void)_maybeResetAtlasAtFrameStart {
    if (!_atlasNeedsReset) return;
    /* Drain all in-flight command buffers before resetting shared atlas texture */
    for (int i = 0; i < MF_MAX_INFLIGHT; i++) {
        dispatch_semaphore_wait(_inFlightSem, DISPATCH_TIME_FOREVER);
    }
    [self _resetGlyphAtlasLocked];
    for (int i = 0; i < MF_MAX_INFLIGHT; i++) {
        dispatch_semaphore_signal(_inFlightSem);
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
    [self _maybeResetAtlasAtFrameStart];

    [self resetFrameQueues];
    _needsDraw = NO;

    double cpuStart = CACurrentMediaTime();
    BOOL keepGoing = NO;
    if (_delegate) {
        keepGoing = [_delegate metalContext:self updateAndDrawWithDt:dt time:now];
    }
    _pointerSampleCount = 0;
    [self _unwindUnbalancedClipStack];

    MTLRenderPassDescriptor *rpd = view.currentRenderPassDescriptor;
    id<CAMetalDrawable> drawable = view.currentDrawable;
    if (!rpd || !drawable || !drawable.texture) {
        [self clearQueuedQuads];
        return;
    }

    uint32_t drawCalls = 0;
    uint32_t atlasDrawCalls = 0;
    uint32_t vecDrawCalls = 0;

    dispatch_semaphore_wait(_inFlightSem, DISPATCH_TIME_FOREVER);
    id<MTLCommandBuffer> cb = [_queue commandBuffer];
    if (!cb) {
        dispatch_semaphore_signal(_inFlightSem);
        [self clearQueuedQuads];
        return;
    }
    double encodeStart = CACurrentMediaTime();
    NSUInteger slot = _bufSlot;
    _bufSlot = (_bufSlot + 1) % MF_MAX_INFLIGHT;

    MfFrameUniforms fu = { simd_make_float2(_vpW, _vpH), _scale, (float)fmod(now, 3600.0) };
    [self encodeFrameToTarget:drawable.texture
                   commandBuf:cb
                     uniforms:&fu
                         slot:slot
                    drawCalls:&drawCalls
               atlasDrawCalls:&atlasDrawCalls
                 vecDrawCalls:&vecDrawCalls];

    float encodeMs = (float)((CACurrentMediaTime() - encodeStart) * 1000.0);
    [self snapshotFrameStatsWithEncodeMs:encodeMs drawCalls:drawCalls atlasDrawCalls:atlasDrawCalls vecDrawCalls:vecDrawCalls];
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
    if (!pngPath || ptW <= 0 || ptH <= 0 || ptW > 8192 || ptH > 8192 || !_device || !_queue) return NO;
    float savedW = _vpW, savedH = _vpH, savedScale = _scale;
    int savedClipDepth = _clipDepth;
    _vpW = (float)ptW;
    _vpH = (float)ptH;
    _scale = 2.0f;
    _frameId++;
    mf_frame_arena_swap(&_frameArena);
    [self _maybeResetAtlasAtFrameStart];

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
    _pointerSampleCount = 0;
    [self _unwindUnbalancedClipStack];

    uint32_t drawCalls = 0;
    uint32_t atlasDrawCalls = 0;
    uint32_t vecDrawCalls = 0;

    dispatch_semaphore_wait(_inFlightSem, DISPATCH_TIME_FOREVER);
    id<MTLCommandBuffer> cb = [_queue commandBuffer];
    if (!cb) {
        dispatch_semaphore_signal(_inFlightSem);
        [self clearQueuedQuads];
        _vpW = savedW; _vpH = savedH; _scale = savedScale; _clipDepth = savedClipDepth;
        return NO;
    }
    double encodeStart = CACurrentMediaTime();
    NSUInteger slot = _bufSlot;
    _bufSlot = (_bufSlot + 1) % MF_MAX_INFLIGHT;

    MfFrameUniforms fu = { simd_make_float2(_vpW, _vpH), _scale, (float)fmod(nowSec, 3600.0) };
    [self encodeFrameToTarget:rt
                   commandBuf:cb
                     uniforms:&fu
                         slot:slot
                    drawCalls:&drawCalls
               atlasDrawCalls:&atlasDrawCalls
                 vecDrawCalls:&vecDrawCalls];

    float encodeMs = (float)((CACurrentMediaTime() - encodeStart) * 1000.0);
    [self snapshotFrameStatsWithEncodeMs:encodeMs drawCalls:drawCalls atlasDrawCalls:atlasDrawCalls vecDrawCalls:vecDrawCalls];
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
    CGColorSpaceRef cs = _rgbCS;
    CGContextRef cg = cs ? CGBitmapContextCreate(raw, (size_t)pxW, (size_t)pxH, 8, bpr, cs,
                                                 (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little))
                         : NULL;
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
