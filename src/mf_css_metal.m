#import "mf_css_metal.h"
#import "mf_math.h"
#import "mf_simd.h"
#import "mf_utf8.h"
#import <CoreText/CoreText.h>
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define MF_CSS_TEXT_CACHE_SETS            128
#define MF_CSS_TEXT_CACHE_WAYS            4
#define MF_CSS_TEXT_CACHE_CAP             (MF_CSS_TEXT_CACHE_SETS * MF_CSS_TEXT_CACHE_WAYS)
#define MF_CSS_TEXT_CACHE_DEFAULT_BYTES   (16u * 1024u * 1024u)
#define MF_CSS_BAKE_SCRATCH_SOFT_CAP      (512u * 1024u)
#define MF_CSS_FONT_CACHE_SETS            16
#define MF_CSS_FONT_CACHE_WAYS            4
#define MF_CSS_FONT_CACHE_CAP             (MF_CSS_FONT_CACHE_SETS * MF_CSS_FONT_CACHE_WAYS)
#define MF_CSS_MEASURE_CACHE_CAP          512

typedef struct {
    uint64_t key;
    uint64_t last_use;
    float    pt_w;
    float    pt_h;
    float    pad;
    size_t   tex_bytes;
    __strong id<MTLTexture> tex;
    uint8_t  used;
} MfCssTextCacheSlot;

typedef struct {
    uint32_t    gen;
    uint8_t     has_clip;
    float       radius;
    simd_float4 rect;
} MfCssAncClipMemo;

typedef struct {
    uint64_t key;
    uint64_t last_use;
    __strong NSFont *font;
    float    ascent;
    float    descent;
    float    ascii_adv[128];
    uint8_t  used;
} MfCssFontCacheSlot;

typedef struct {
    uint64_t key;
    float    v0;
    float    v1;
    uint8_t  used;
} MfCssMeasureSlot;

typedef struct {
    MfCssTree *tree;
    __unsafe_unretained MFCssRenderer *renderer;
} MfCssMeasureBridge;

typedef struct {
    __unsafe_unretained MFCssRenderer *renderer;
    const MfCssTypography *typo;
    const MfCssFontCacheSlot *font_slot;
} MfCssAdvanceCtx;

/* =========================================================================
 * Color, Matrix & Font Conversion Helpers
 * ========================================================================= */
static inline simd_float4 mf_css_col4(MfCssColor c) {
    return simd_make_float4(c.srgb.r, c.srgb.g, c.srgb.b, c.srgb.a);
}

static inline simd_float4x4 mf_css_mat4_to_simd(MfCssMat4 m) {
    simd_float4x4 out;
    out.columns[0] = simd_make_float4(m.m[0],  m.m[1],  m.m[2],  m.m[3]);
    out.columns[1] = simd_make_float4(m.m[4],  m.m[5],  m.m[6],  m.m[7]);
    out.columns[2] = simd_make_float4(m.m[8],  m.m[9],  m.m[10], m.m[11]);
    out.columns[3] = simd_make_float4(m.m[12], m.m[13], m.m[14], m.m[15]);
    return out;
}

static inline simd_float4x4 mf_css_cmat_to_simd(const MfCssColorMatrix *cm) {
    /* MfCssColorMatrix is row-major; transpose into column-major Metal float4x4 */
    simd_float4x4 out;
    out.columns[0] = simd_make_float4(cm->m[0], cm->m[4], cm->m[8],  cm->m[12]);
    out.columns[1] = simd_make_float4(cm->m[1], cm->m[5], cm->m[9],  cm->m[13]);
    out.columns[2] = simd_make_float4(cm->m[2], cm->m[6], cm->m[10], cm->m[14]);
    out.columns[3] = simd_make_float4(cm->m[3], cm->m[7], cm->m[11], cm->m[15]);
    return out;
}

static NSFontWeight mf_css_ns_weight(float w) {
    if (w <= 150.0f) return NSFontWeightUltraLight;
    if (w <= 250.0f) return NSFontWeightThin;
    if (w <= 350.0f) return NSFontWeightLight;
    if (w <= 450.0f) return NSFontWeightRegular;
    if (w <= 550.0f) return NSFontWeightMedium;
    if (w <= 650.0f) return NSFontWeightSemibold;
    if (w <= 750.0f) return NSFontWeightBold;
    if (w <= 850.0f) return NSFontWeightHeavy;
    return NSFontWeightBlack;
}

static NSFont *mf_css_build_nsfont(const MfCssTypography *typo, float resolvedSize) {
    float sz = fmaxf(4.0f, resolvedSize > 0.0f ? resolvedSize : 14.0f);
    NSFontWeight weight = mf_css_ns_weight(typo ? typo->font_weight : 400.0f);
    NSFont *base = nil;

    if (typo && typo->font_family[0] != '\0') {
        NSString *fam = [NSString stringWithUTF8String:typo->font_family];
        if (fam.length > 0) {
            base = [NSFont fontWithName:fam size:sz];
            if (!base) {
                NSFontDescriptor *d = [NSFontDescriptor fontDescriptorWithFontAttributes:@{
                    NSFontFamilyAttribute: fam,
                    NSFontTraitsAttribute: @{ NSFontWeightTrait: @(weight) }
                }];
                if (d) base = [NSFont fontWithDescriptor:d size:sz];
            }
        }
    }

    if (!base) {
        uint32_t gen = typo ? typo->font_generic : MF_CSS_FONT_SANS;
        if (gen == MF_CSS_FONT_MONO) {
            base = [NSFont monospacedSystemFontOfSize:sz weight:weight];
        } else if (gen == MF_CSS_FONT_ROUNDED) {
            base = [NSFont systemFontOfSize:sz weight:weight];
            NSFontDescriptor *rd = [base.fontDescriptor fontDescriptorWithDesign:NSFontDescriptorSystemDesignRounded];
            if (rd) {
                NSFont *rf = [NSFont fontWithDescriptor:rd size:sz];
                if (rf) base = rf;
            }
        } else if (gen == MF_CSS_FONT_SERIF) {
            base = [NSFont systemFontOfSize:sz weight:weight];
            NSFontDescriptor *sd = [base.fontDescriptor fontDescriptorWithDesign:NSFontDescriptorSystemDesignSerif];
            if (sd) {
                NSFont *sf = [NSFont fontWithDescriptor:sd size:sz];
                if (sf) base = sf;
            }
            if (!base) base = [NSFont fontWithName:@"Georgia" size:sz];
        } else if (gen == MF_CSS_FONT_ARABIC) {
            base = [NSFont fontWithName:(weight >= NSFontWeightSemibold ? @"GeezaPro-Bold" : @"GeezaPro") size:sz];
        } else {
            base = [NSFont systemFontOfSize:sz weight:weight];
        }
    }
    if (!base) base = [NSFont systemFontOfSize:sz weight:weight];

    /* Apply italic / oblique traits and optional tabular numerals */
    if (typo) {
        if (typo->font_style == MF_CSS_FONT_STYLE_ITALIC || typo->font_style == MF_CSS_FONT_STYLE_OBLIQUE) {
            NSFontDescriptor *idDesc = [base.fontDescriptor fontDescriptorWithSymbolicTraits:
                (base.fontDescriptor.symbolicTraits | NSFontDescriptorTraitItalic)];
            NSFont *itFont = idDesc ? [NSFont fontWithDescriptor:idDesc size:sz] : nil;
            if (itFont) {
                base = itFont;
            } else {
                NSAffineTransform *skew = [NSAffineTransform transform];
                NSAffineTransformStruct ts = { 1.0, 0.0, 0.21, 1.0, 0.0, 0.0 };
                [skew setTransformStruct:ts];
                NSFontDescriptor *ob = [base.fontDescriptor fontDescriptorWithMatrix:skew];
                if (ob) {
                    NSFont *of = [NSFont fontWithDescriptor:ob size:sz];
                    if (of) base = of;
                }
            }
        }
        if (typo->tabular_nums) {
            NSFontDescriptor *td = [base.fontDescriptor fontDescriptorByAddingAttributes:@{
                NSFontFeatureSettingsAttribute: @[@{
                    NSFontFeatureTypeIdentifierKey: @(kNumberSpacingType),
                    NSFontFeatureSelectorIdentifierKey: @(kMonospacedNumbersSelector)
                }]
            }];
            if (td) {
                NSFont *tf = [NSFont fontWithDescriptor:td size:sz];
                if (tf) base = tf;
            }
        }
    }

    /* Cascade fallback list for Arabic, CJK, Color Emoji, and Symbols */
    BOOL bold = (typo && typo->font_weight >= 600.0f);
    NSArray<NSFontDescriptor *> *cascade = @[
        [NSFontDescriptor fontDescriptorWithName:(bold ? @"GeezaPro-Bold" : @"GeezaPro") size:sz],
        [NSFontDescriptor fontDescriptorWithName:@"PingFangSC-Regular" size:sz],
        [NSFontDescriptor fontDescriptorWithName:@"AppleColorEmoji" size:sz],
        [NSFontDescriptor fontDescriptorWithName:@"AppleSymbols" size:sz]
    ];
    NSFontDescriptor *cd = [base.fontDescriptor fontDescriptorByAddingAttributes:@{
        (__bridge NSString *)kCTFontCascadeListAttribute: cascade
    }];
    NSFont *finalFont = cd ? [NSFont fontWithDescriptor:cd size:sz] : nil;
    return finalFont ?: base;
}

static inline uint32_t mf_css_weight_bucket(float w) {
    if (w <= 150.0f) return 100u;
    if (w <= 250.0f) return 200u;
    if (w <= 350.0f) return 300u;
    if (w <= 450.0f) return 400u;
    if (w <= 550.0f) return 500u;
    if (w <= 650.0f) return 600u;
    if (w <= 750.0f) return 700u;
    if (w <= 850.0f) return 800u;
    return 900u;
}

static inline uint64_t mf_css_hash_bytes(const void *data, size_t len, uint64_t h) {
    const uint8_t *p = (const uint8_t *)data;
    for (size_t i = 0; i < len; i++) {
        h ^= (uint64_t)p[i];
        h *= 1099511628211ULL;
    }
    return h;
}

static inline uint64_t mf_css_hash_u32(uint32_t v, uint64_t h) {
    h ^= (uint64_t)v;
    h *= 1099511628211ULL;
    return h;
}

static inline uint64_t mf_css_hash_f32(float f, uint64_t h) {
    uint32_t bits = 0;
    memcpy(&bits, &f, sizeof(bits));
    h ^= (uint64_t)bits;
    h *= 1099511628211ULL;
    return h;
}

static inline uint64_t mf_css_hash_c4(MfColor4 c, uint64_t h) {
    h = mf_css_hash_f32(c.r, h);
    h = mf_css_hash_f32(c.g, h);
    h = mf_css_hash_f32(c.b, h);
    return mf_css_hash_f32(c.a, h);
}

static inline uint64_t mf_css_font_cache_key(const MfCssTypography *typo, float sz) {
    uint32_t qFS = (uint32_t)lroundf(fmaxf(4.0f, sz) * 4.0f);
    uint32_t wb  = mf_css_weight_bucket(typo ? typo->font_weight : 400.0f);
    uint32_t gen = typo ? typo->font_generic : MF_CSS_FONT_SANS;
    uint32_t sty = typo ? typo->font_style : 0u;
    uint32_t tab = typo ? (uint32_t)typo->tabular_nums : 0u;
    uint64_t h = 14695981039346656037ULL;
    h = mf_css_hash_u32(qFS, h);
    h = mf_css_hash_u32(wb,  h);
    h = mf_css_hash_u32(gen, h);
    h = mf_css_hash_u32(sty, h);
    h = mf_css_hash_u32(tab, h);
    if (typo && typo->font_family[0] != '\0') {
        h = mf_css_hash_bytes(typo->font_family, strnlen(typo->font_family, sizeof(typo->font_family)), h);
    }
    return h;
}

static inline uint64_t mf_css_measure_base_key(const char *utf8, size_t len, const MfCssTypography *typo) {
    float fs = (typo && typo->font_size.unit == MF_CSS_UNIT_PX && typo->font_size.value > 0.0f)
        ? typo->font_size.value : 14.0f;
    uint64_t h = mf_css_hash_bytes(utf8, len, 14695981039346656037ULL);
    uint64_t fk = mf_css_font_cache_key(typo, fs);
    h ^= fk;
    h *= 1099511628211ULL;
    if (typo) {
        h = mf_css_hash_f32(typo->line_height, h);
        h = mf_css_hash_f32(typo->line_height_px, h);
        h = mf_css_hash_f32(typo->letter_spacing, h);
        h = mf_css_hash_f32(typo->word_spacing, h);
        h = mf_css_hash_u32(typo->white_space, h);
        h = mf_css_hash_u32(typo->overflow_wrap, h);
        h = mf_css_hash_u32(typo->line_clamp, h);
        h = mf_css_hash_u32((uint32_t)typo->optimal_wrapping, h);
    }
    return h;
}

static inline float mf_css_measure_ascii_fast(const char *utf8, size_t len,
                                              const MfCssTypography *typo,
                                              const MfCssFontCacheSlot *fc,
                                              BOOL *outIsAscii) {
    float kern = typo ? typo->letter_spacing : 0.0f;
    float wsp  = typo ? typo->word_spacing   : 0.0f;
#if defined(__aarch64__) || defined(_M_ARM64)
    float adv = 0.0f;
    if (mf_asm_ascii_advance_f32((const uint8_t *)utf8, len, fc->ascii_adv, kern, wsp, &adv)) {
        *outIsAscii = YES;
        return adv;
    }
    *outIsAscii = NO;
    return 0.0f;
#else
    float adv  = 0.0f;
    for (size_t i = 0; i < len; i++) {
        uint8_t c = (uint8_t)utf8[i];
        if (c >= 0x20u && c <= 0x7Eu) {
            adv += fc->ascii_adv[c];
            if (c == ' ') adv += wsp;
            if (i + 1 < len) adv += kern;
        } else if (c == '\t') {
            adv += fc->ascii_adv[' '] * 4.0f;
        } else {
            *outIsAscii = NO;
            return 0.0f;
        }
    }
    *outIsAscii = YES;
    return fmaxf(0.0f, adv);
#endif
}

@interface MFCssRenderer ()
- (MfCssFontCacheSlot *)_cachedFontForTypo:(const MfCssTypography *)typo size:(float)sz;
- (BOOL)_lookupMinMax:(uint64_t)key outMin:(float *)outMin outMax:(float *)outMax;
- (void)_storeMinMax:(uint64_t)key minW:(float)minW maxW:(float)maxW;
- (BOOL)_lookupWrapH:(uint64_t)key outH:(float *)outH;
- (void)_storeWrapH:(uint64_t)key h:(float)h;
@end

static float mf_css_advance_callback(const char *utf8, size_t len, void *ctx) {
    MfCssAdvanceCtx *ac = (MfCssAdvanceCtx *)ctx;
    if (!ac || !ac->renderer || !utf8 || len == 0) return 0.0f;
    if (ac->font_slot) {
        BOOL isAscii = NO;
        float fast = mf_css_measure_ascii_fast(utf8, len, ac->typo, ac->font_slot, &isAscii);
        if (isAscii) return fast;
    }
    return [ac->renderer measureText:utf8 length:len typography:ac->typo];
}

static void mf_css_metal_measure_node(uint32_t node_id,
                                      float avail_w,
                                      float avail_h,
                                      void *ctx,
                                      float *out_min_w,
                                      float *out_max_w,
                                      float *out_h) {
    (void)avail_h;
    MfCssMeasureBridge *bridge = (MfCssMeasureBridge *)ctx;
    if (!bridge || !bridge->tree || !bridge->renderer) return;
    size_t textLen = 0;
    const char *text = mf_css_tree_get_text(bridge->tree, node_id, &textLen);
    if (!text || textLen == 0) {
        if (out_min_w) *out_min_w = 0.0f;
        if (out_max_w) *out_max_w = 0.0f;
        if (out_h)     *out_h     = 0.0f;
        return;
    }
    const MfCssStyle *st = mf_css_tree_get_computed_style(bridge->tree, node_id);
    if (!st) st = mf_css_tree_get_style(bridge->tree, node_id);
    if (!st) return;

    char xformBuf[2048];
    const char *useText = text;
    size_t useLen = textLen;
    if (st->typo.text_transform != MF_CSS_TEXT_TRANSFORM_NONE) {
        useLen = mf_css_transform_text(text, textLen, (MfCssTextTransform)st->typo.text_transform,
                                       xformBuf, sizeof(xformBuf));
        useText = xformBuf;
    }

    MFCssRenderer *r = bridge->renderer;
    uint64_t baseKey = mf_css_measure_base_key(useText, useLen, &st->typo);
    float minW = 0.0f, maxW = 0.0f;
    MfCssFontCacheSlot *fc = NULL;

    if (![r _lookupMinMax:baseKey outMin:&minW outMax:&maxW]) {
        float fs = (st->typo.font_size.unit == MF_CSS_UNIT_PX && st->typo.font_size.value > 0.0f)
            ? st->typo.font_size.value : 14.0f;
        fc = [r _cachedFontForTypo:&st->typo size:fs];
        MfCssAdvanceCtx ac = { r, &st->typo, fc };
        MfCssLineBreakResult maxRes = mf_css_break_lines(useText, useLen, 1e6f, &st->typo, mf_css_advance_callback, &ac);
        MfCssLineBreakResult minRes = mf_css_break_lines(useText, useLen, 1.0f, &st->typo, mf_css_advance_callback, &ac);
        minW = ceilf(minRes.max_line_width);
        maxW = ceilf(maxRes.max_line_width);
        [r _storeMinMax:baseKey minW:minW maxW:maxW];
    }

    float targetW = (avail_w > 0.0f) ? avail_w : maxW;
    uint32_t qTW = (uint32_t)lroundf(fmaxf(1.0f, targetW) * 2.0f);
    uint64_t wrapKey = mf_fnv1a(&qTW, sizeof(qTW), baseKey);
    float totalH = 0.0f;
    if (![r _lookupWrapH:wrapKey outH:&totalH]) {
        if (!fc) {
            float fs = (st->typo.font_size.unit == MF_CSS_UNIT_PX && st->typo.font_size.value > 0.0f)
                ? st->typo.font_size.value : 14.0f;
            fc = [r _cachedFontForTypo:&st->typo size:fs];
        }
        MfCssAdvanceCtx ac = { r, &st->typo, fc };
        MfCssLineBreakResult wrapped = mf_css_break_lines(useText, useLen, targetW, &st->typo, mf_css_advance_callback, &ac);
        totalH = ceilf(wrapped.total_height);
        [r _storeWrapH:wrapKey h:totalH];
    }

    if (out_min_w) *out_min_w = minW;
    if (out_max_w) *out_max_w = maxW;
    if (out_h)     *out_h     = totalH;
}

static inline simd_float4 mf_css_rect_intersect(simd_float4 a, simd_float4 b) {
    float x0 = fmaxf(a.x, b.x);
    float y0 = fmaxf(a.y, b.y);
    float x1 = fminf(a.x + a.z, b.x + b.z);
    float y1 = fminf(a.y + a.w, b.y + b.w);
    if (x1 <= x0 || y1 <= y0) return simd_make_float4(x0, y0, 0.0f, 0.0f);
    return simd_make_float4(x0, y0, x1 - x0, y1 - y0);
}

/* =========================================================================
 * MFCssRenderer Implementation
 * ========================================================================= */
@implementation MFCssRenderer {
    __weak MFMetalContext *_gfx;
    MfCssTextCacheSlot     _textCache[MF_CSS_TEXT_CACHE_CAP];
    MfCssFontCacheSlot     _fontCache[MF_CSS_FONT_CACHE_CAP];
    MfCssMeasureSlot       _minmaxCache[MF_CSS_MEASURE_CACHE_CAP];
    MfCssMeasureSlot       _wrapCache[MF_CSS_MEASURE_CACHE_CAP];
    MfCssAncClipMemo      *_ancClipMemo;
    uint32_t               _ancClipGen;
    CGColorSpaceRef        _colorSpace;
    uint8_t               *_bakeScratch;
    size_t                 _bakeScratchCap;
    size_t                 _textCacheBytes;
    size_t                 _textCacheMaxBytes;
    uint32_t               _textCacheCount;
    uint64_t               _useClock;
    MfCssMeasureBridge     _measureBridge;
    NSMutableParagraphStyle *_paraLtr;
    NSMutableParagraphStyle *_paraRtl;
    NSMutableDictionary     *_bakeAttrs;
    NSMutableDictionary     *_measureAttrs;
}

- (MFMetalContext *)metalContext { return _gfx; }
- (size_t)textCacheBytes         { return _textCacheBytes; }
- (uint32_t)textCacheCount       { return _textCacheCount; }
- (size_t)textCacheMaxBytes      { return _textCacheMaxBytes; }

- (void)_evictOldestTextSlotExcluding:(int)excludeIdx {
    int victim = -1;
    uint64_t oldest = UINT64_MAX;
    for (int i = 0; i < MF_CSS_TEXT_CACHE_CAP; i++) {
        if (i == excludeIdx || !_textCache[i].used) continue;
        if (_textCache[i].last_use < oldest) {
            oldest = _textCache[i].last_use;
            victim = i;
        }
    }
    if (victim < 0) return;
    if (_textCacheBytes >= _textCache[victim].tex_bytes) {
        _textCacheBytes -= _textCache[victim].tex_bytes;
    } else {
        _textCacheBytes = 0;
    }
    _textCache[victim].tex = nil;
    _textCache[victim].tex_bytes = 0;
    _textCache[victim].used = 0;
    _textCache[victim].key = 0;
    if (_textCacheCount > 0) _textCacheCount--;
}

- (void)setTextCacheMaxBytes:(size_t)maxBytes {
    _textCacheMaxBytes = maxBytes > 0 ? maxBytes : MF_CSS_TEXT_CACHE_DEFAULT_BYTES;
    while (_textCacheCount > 0 && _textCacheBytes > _textCacheMaxBytes) {
        [self _evictOldestTextSlotExcluding:-1];
    }
}

- (instancetype)initWithMetalContext:(MFMetalContext *)ctx {
    if ((self = [super init])) {
        _gfx = ctx;
        memset(_textCache, 0, sizeof(_textCache));
        memset(_fontCache, 0, sizeof(_fontCache));
        memset(_minmaxCache, 0, sizeof(_minmaxCache));
        memset(_wrapCache, 0, sizeof(_wrapCache));
        _ancClipMemo = NULL;
        _ancClipGen = 0;
        _colorSpace = CGColorSpaceCreateDeviceRGB();
        _bakeScratch = NULL;
        _bakeScratchCap = 0;
        _textCacheBytes = 0;
        _textCacheMaxBytes = MF_CSS_TEXT_CACHE_DEFAULT_BYTES;
        _textCacheCount = 0;
        _useClock = 1;
        _measureBridge.tree = NULL;
        _measureBridge.renderer = self;
    }
    return self;
}

- (void)dealloc {
    [self purgeTextCache];
    for (int i = 0; i < MF_CSS_FONT_CACHE_CAP; i++) {
        _fontCache[i].font = nil;
        _fontCache[i].used = 0;
    }
    if (_colorSpace) {
        CGColorSpaceRelease(_colorSpace);
        _colorSpace = NULL;
    }
    if (_ancClipMemo) {
        free(_ancClipMemo);
        _ancClipMemo = NULL;
    }
    if (_bakeScratch) {
        free(_bakeScratch);
        _bakeScratch = NULL;
        _bakeScratchCap = 0;
    }
}

- (void)purgeTextCache {
    for (int i = 0; i < MF_CSS_TEXT_CACHE_CAP; i++) {
        _textCache[i].tex = nil;
        _textCache[i].tex_bytes = 0;
        _textCache[i].used = 0;
        _textCache[i].key = 0;
    }
    _textCacheBytes = 0;
    _textCacheCount = 0;
    memset(_minmaxCache, 0, sizeof(_minmaxCache));
    memset(_wrapCache, 0, sizeof(_wrapCache));
    if (_bakeScratch) {
        free(_bakeScratch);
        _bakeScratch = NULL;
        _bakeScratchCap = 0;
    }
}

- (MfCssFontCacheSlot *)_cachedFontForTypo:(const MfCssTypography *)typo size:(float)sz {
    uint64_t fk = mf_css_font_cache_key(typo, sz);
    uint32_t base = (uint32_t)(fk & (MF_CSS_FONT_CACHE_SETS - 1u)) * MF_CSS_FONT_CACHE_WAYS;
    int lruIdx = (int)base;
    uint64_t oldest = UINT64_MAX;
    for (uint32_t w = 0; w < MF_CSS_FONT_CACHE_WAYS; w++) {
        int idx = (int)(base + w);
        if (_fontCache[idx].used && _fontCache[idx].key == fk && _fontCache[idx].font) {
            _fontCache[idx].last_use = ++_useClock;
            return &_fontCache[idx];
        }
        if (!_fontCache[idx].used) {
            lruIdx = idx;
            oldest = 0;
        } else if (_fontCache[idx].last_use < oldest) {
            oldest = _fontCache[idx].last_use;
            lruIdx = idx;
        }
    }

    NSFont *font = mf_css_build_nsfont(typo, sz);
    CTFontRef ctFont = (__bridge CTFontRef)font;
    MfCssFontCacheSlot *slot = &_fontCache[lruIdx];
    slot->key = fk;
    slot->last_use = ++_useClock;
    slot->font = font;
    slot->ascent = (float)CTFontGetAscent(ctFont);
    slot->descent = (float)CTFontGetDescent(ctFont);
    memset(slot->ascii_adv, 0, sizeof(slot->ascii_adv));

    /* Precompute exact CoreText advances for all printable ASCII 0x20..0x7E ONCE per font */
    UniChar chars[96];
    CGGlyph glyphs[96];
    CGSize advs[96];
    for (int i = 0; i < 95; i++) chars[i] = (UniChar)(0x20 + i);
    CTFontGetGlyphsForCharacters(ctFont, chars, glyphs, 95);
    CTFontGetAdvancesForGlyphs(ctFont, kCTFontOrientationHorizontal, glyphs, advs, 95);
    for (int i = 0; i < 95; i++) {
        slot->ascii_adv[0x20 + i] = (float)advs[i].width;
    }
    slot->used = 1;
    return slot;
}

- (BOOL)_lookupMinMax:(uint64_t)key outMin:(float *)outMin outMax:(float *)outMax {
    MfCssMeasureSlot *s = &_minmaxCache[key & (MF_CSS_MEASURE_CACHE_CAP - 1u)];
    if (s->used && s->key == key) {
        if (outMin) *outMin = s->v0;
        if (outMax) *outMax = s->v1;
        return YES;
    }
    return NO;
}

- (void)_storeMinMax:(uint64_t)key minW:(float)minW maxW:(float)maxW {
    MfCssMeasureSlot *s = &_minmaxCache[key & (MF_CSS_MEASURE_CACHE_CAP - 1u)];
    s->key = key;
    s->v0 = minW;
    s->v1 = maxW;
    s->used = 1;
}

- (BOOL)_lookupWrapH:(uint64_t)key outH:(float *)outH {
    MfCssMeasureSlot *s = &_wrapCache[key & (MF_CSS_MEASURE_CACHE_CAP - 1u)];
    if (s->used && s->key == key) {
        if (outH) *outH = s->v0;
        return YES;
    }
    return NO;
}

- (void)_storeWrapH:(uint64_t)key h:(float)h {
    MfCssMeasureSlot *s = &_wrapCache[key & (MF_CSS_MEASURE_CACHE_CAP - 1u)];
    s->key = key;
    s->v0 = h;
    s->v1 = 0.0f;
    s->used = 1;
}

- (void)attachMeasureFnToNode:(uint32_t)nodeId inTree:(MfCssTree *)tree {
    if (!tree || nodeId == MF_CSS_INVALID) return;
    _measureBridge.tree = tree;
    _measureBridge.renderer = self;
    const MfCssStyle *cur = mf_css_tree_get_style(tree, nodeId);
    if (cur) {
        MfCssStyle s = *cur;
        s.measure_fn = mf_css_metal_measure_node;
        s.measure_ctx = &_measureBridge;
        mf_css_tree_set_style(tree, nodeId, &s);
    }
}

- (void)setText:(const char *)utf8 forNode:(uint32_t)nodeId inTree:(MfCssTree *)tree {
    if (!tree || nodeId == MF_CSS_INVALID) return;
    size_t len = utf8 ? strlen(utf8) : 0;
    mf_css_tree_set_text(tree, nodeId, utf8, len);
    [self attachMeasureFnToNode:nodeId inTree:tree];
}

- (void)setImage:(uint32_t)imageId forNode:(uint32_t)nodeId inTree:(MfCssTree *)tree {
    if (!tree || nodeId == MF_CSS_INVALID || !_gfx) return;
    const MfCssStyle *cur = mf_css_tree_get_style(tree, nodeId);
    if (!cur) return;
    MfCssStyle s = *cur;
    s.content_image_id = imageId;
    float iw = 0.0f, ih = 0.0f;
    if ([_gfx imageSizeForId:imageId outWidth:&iw outHeight:&ih]) {
        s.content_image_w = iw;
        s.content_image_h = ih;
    }
    s.explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_CONTENT_IMAGE);
    mf_css_tree_set_style(tree, nodeId, &s);
}

- (float)measureText:(const char *)utf8 length:(size_t)len typography:(const MfCssTypography *)typo {
    if (!utf8 || len == 0) return 0.0f;
    float fs = (typo && typo->font_size.unit == MF_CSS_UNIT_PX && typo->font_size.value > 0.0f)
        ? typo->font_size.value : 14.0f;
    MfCssFontCacheSlot *fc = [self _cachedFontForTypo:typo size:fs];
    if (fc) {
        BOOL isAscii = NO;
        float fast = mf_css_measure_ascii_fast(utf8, len, typo, fc, &isAscii);
        if (isAscii) return fast;
    }

    NSString *str = [[NSString alloc] initWithBytes:utf8 length:len encoding:NSUTF8StringEncoding];
    if (!str) return (float)len * fs * 0.55f;

    NSFont *font = fc ? fc->font : mf_css_build_nsfont(typo, fs);
    if (!font) return (float)len * fs * 0.55f;
    if (!_measureAttrs) {
        _measureAttrs = [[NSMutableDictionary alloc] initWithCapacity:2];
    }
    _measureAttrs[NSFontAttributeName] = font;
    if (typo && fabsf(typo->letter_spacing) > 1e-4f) {
        _measureAttrs[NSKernAttributeName] = @(typo->letter_spacing);
    } else {
        [_measureAttrs removeObjectForKey:NSKernAttributeName];
    }
    NSAttributedString *as = [[NSAttributedString alloc] initWithString:str attributes:_measureAttrs];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)as);
    if (!line) return (float)len * fs * 0.55f;
    double adv = CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    CFRelease(line);

    if (typo && fabsf(typo->word_spacing) > 1e-4f) {
        size_t spaces = 0;
        for (size_t i = 0; i < len; i++) {
            if (utf8[i] == ' ') spaces++;
        }
        adv += (double)spaces * (double)typo->word_spacing;
    }
    return (float)fmax(0.0, adv);
}

/* Draw CSS text-decoration (underline / overline / line-through) in CGContext */
static void mf_css_draw_decoration(CGContextRef cg,
                                   float x0, float x1, float y,
                                   uint32_t decStyle, float thickness,
                                   simd_float4 col) {
    if (x1 <= x0 + 0.5f) return;
    float th = fmaxf(0.75f, thickness);
    CGContextSaveGState(cg);
    CGContextSetRGBStrokeColor(cg, col.x, col.y, col.z, col.w);
    CGContextSetLineWidth(cg, th);
    CGContextSetLineCap(cg, kCGLineCapRound);

    if (decStyle == MF_CSS_TEXT_DEC_DASHED) {
        CGFloat pat[2] = { th * 3.5, th * 2.5 };
        CGContextSetLineDash(cg, 0.0, pat, 2);
        CGContextMoveToPoint(cg, x0, y);
        CGContextAddLineToPoint(cg, x1, y);
        CGContextStrokePath(cg);
    } else if (decStyle == MF_CSS_TEXT_DEC_DOTTED) {
        CGFloat pat[2] = { 0.01, th * 2.4 };
        CGContextSetLineDash(cg, 0.0, pat, 2);
        CGContextMoveToPoint(cg, x0, y);
        CGContextAddLineToPoint(cg, x1, y);
        CGContextStrokePath(cg);
    } else if (decStyle == MF_CSS_TEXT_DEC_DOUBLE) {
        CGContextMoveToPoint(cg, x0, y - th * 0.9f);
        CGContextAddLineToPoint(cg, x1, y - th * 0.9f);
        CGContextMoveToPoint(cg, x0, y + th * 0.9f);
        CGContextAddLineToPoint(cg, x1, y + th * 0.9f);
        CGContextStrokePath(cg);
    } else if (decStyle == MF_CSS_TEXT_DEC_WAVY) {
        float amp = fmaxf(1.05f, th * 0.92f);
        float wl  = fmaxf(5.5f, th * 4.5f);
        CGContextBeginPath(cg);
        BOOL first = YES;
        for (float px = x0; px <= x1; px += 0.75f) {
            float py = y + sinf((px - x0) * (6.2831853f / wl)) * amp;
            if (first) { CGContextMoveToPoint(cg, px, py); first = NO; }
            else       { CGContextAddLineToPoint(cg, px, py); }
        }
        CGContextStrokePath(cg);
    } else {
        CGContextMoveToPoint(cg, x0, y);
        CGContextAddLineToPoint(cg, x1, y);
        CGContextStrokePath(cg);
    }
    CGContextRestoreGState(cg);
}

/* Bake wrapped CSS paragraph into cached Retina BGRA8 texture (O(1) hash lookup on hit) */
- (MfCssTextCacheSlot *)_bakeParagraph:(const char *)utf8
                                length:(size_t)len
                              maxWidth:(float)maxW
                             maxHeight:(float)maxH
                            typography:(const MfCssTypography *)typo
                      resolvedFontSize:(float)resolvedFS {
    if (!utf8 || len == 0 || !typo || !_gfx || !_gfx.device || !_colorSpace) return NULL;
    float scale = fmaxf(1.0f, isfinite(_gfx.backingScale) ? _gfx.backingScale : 2.0f);
    float safeMaxW = (isfinite(maxW) && maxW > 1.0f) ? fminf(maxW, 16384.0f) : 1.0f;
    float safeMaxH = (isfinite(maxH) && maxH > 0.0f) ? fminf(maxH, 16384.0f) : 0.0f;
    float safeFS   = (isfinite(resolvedFS) && resolvedFS > 0.0f) ? fminf(resolvedFS, 512.0f) : 14.0f;

    /* Compute cache hash inline (0 FFI calls, 0 struct copy, bit-packed flags & skip-inactive fields) */
    uint32_t qW  = (uint32_t)lroundf(safeMaxW * 2.0f);
    uint32_t qFS = (uint32_t)lroundf(safeFS * 4.0f);
    uint32_t qSc = (uint32_t)lroundf(scale * 2.0f);
    MfColor4 rgbaC = typo->color.srgb;
    MfColor4 decC  = typo->text_decoration_color.srgb;
    MfColor4 shC   = typo->text_shadow.color.srgb;

    uint64_t h = mf_css_hash_bytes(utf8, len, 14695981039346656037ULL);
    uint32_t packed0 = (qW << 12) ^ (qFS << 3) ^ qSc;
    uint32_t packed1 = (typo->font_generic & 0xFu)
                     | ((typo->font_style & 0x3u) << 4)
                     | ((typo->text_align & 0x7u) << 6)
                     | ((typo->text_decoration_line & 0x7u) << 9)
                     | ((typo->text_decoration_style & 0x7u) << 12)
                     | ((typo->text_transform & 0x7u) << 15)
                     | ((typo->white_space & 0x7u) << 18)
                     | ((typo->overflow_wrap & 0x3u) << 21)
                     | ((typo->text_overflow & 0x3u) << 23)
                     | ((typo->direction & 0x3u) << 25)
                     | ((typo->tabular_nums ? 1u : 0u) << 27)
                     | ((typo->optimal_wrapping ? 1u : 0u) << 28);
    h = mf_css_hash_u32(packed0, h);
    h = mf_css_hash_u32(packed1, h);
    h = mf_css_hash_u32(typo->line_clamp, h);
    h = mf_css_hash_c4(rgbaC, h);
    h = mf_css_hash_f32(typo->font_weight, h);
    h = mf_css_hash_f32(typo->line_height, h);
    if (typo->line_height_px != 0.0f) h = mf_css_hash_f32(typo->line_height_px, h);
    if (typo->letter_spacing != 0.0f) h = mf_css_hash_f32(typo->letter_spacing, h);
    if (typo->word_spacing != 0.0f)   h = mf_css_hash_f32(typo->word_spacing, h);
    if (typo->font_family[0] != '\0') {
        h = mf_css_hash_bytes(typo->font_family, strnlen(typo->font_family, sizeof(typo->font_family)), h);
    }
    if (typo->text_decoration_line != MF_CSS_TEXT_DEC_NONE) {
        h = mf_css_hash_f32(typo->text_decoration_thickness, h);
        h = mf_css_hash_c4(decC, h);
    }
    if (shC.a > 0.004f) {
        h = mf_css_hash_f32(typo->text_shadow.offset_x, h);
        h = mf_css_hash_f32(typo->text_shadow.offset_y, h);
        h = mf_css_hash_f32(typo->text_shadow.blur_radius, h);
        h = mf_css_hash_c4(shC, h);
    }

    uint32_t setBase = (uint32_t)(h & (MF_CSS_TEXT_CACHE_SETS - 1u)) * MF_CSS_TEXT_CACHE_WAYS;
    int lruSlot = (int)setBase;
    uint64_t oldestUse = UINT64_MAX;
    for (uint32_t w = 0; w < MF_CSS_TEXT_CACHE_WAYS; w++) {
        int i = (int)(setBase + w);
        if (_textCache[i].used && _textCache[i].key == h && _textCache[i].tex) {
            _textCache[i].last_use = ++_useClock;
            return &_textCache[i];
        }
        if (!_textCache[i].used) {
            lruSlot = i;
            oldestUse = 0;
        } else if (_textCache[i].last_use < oldestUse) {
            oldestUse = _textCache[i].last_use;
            lruSlot = i;
        }
    }

    MfCssTypography effTypo = *typo;
    effTypo.font_size = mf_css_px(safeFS);

    /* Apply CSS text-transform before Knuth-Plass line breaking */
    char xformBuf[4096];
    const char *useText = utf8;
    size_t useLen = len;
    if (effTypo.text_transform != MF_CSS_TEXT_TRANSFORM_NONE) {
        useLen = mf_css_transform_text(utf8, len, (MfCssTextTransform)effTypo.text_transform,
                                       xformBuf, sizeof(xformBuf));
        useText = xformBuf;
    }

    MfCssFontCacheSlot *fc = [self _cachedFontForTypo:&effTypo size:effTypo.font_size.value];
    MfCssAdvanceCtx ac = { self, &effTypo, fc };
    MfCssLineBreakResult br = mf_css_break_lines(useText, useLen, safeMaxW,
                                                 &effTypo, mf_css_advance_callback, &ac);
    if (br.line_count == 0) return NULL;

    float lineH = (effTypo.line_height_px > 0.0f)
        ? effTypo.line_height_px
        : (effTypo.font_size.value * (effTypo.line_height > 0.0f ? effTypo.line_height : 1.45f));

    float shOffX = isfinite(effTypo.text_shadow.offset_x) ? effTypo.text_shadow.offset_x : 0.0f;
    float shOffY = isfinite(effTypo.text_shadow.offset_y) ? effTypo.text_shadow.offset_y : 0.0f;
    float shBlur = isfinite(effTypo.text_shadow.blur_radius) ? fmaxf(0.0f, effTypo.text_shadow.blur_radius) : 0.0f;
    BOOL hasShadow = (shC.a > 0.004f &&
                      (fabsf(shOffX) > 0.01f || fabsf(shOffY) > 0.01f || shBlur > 0.01f));
    float pad = hasShadow
        ? ceilf(shBlur * 2.0f + fmaxf(fabsf(shOffX), fabsf(shOffY))) + 4.0f
        : 4.0f;

    MfScriptInfo si = mf_utf8_analyze(useText, useLen);
    BOOL isRtl = (effTypo.direction == MF_CSS_DIR_RTL) || si.rtl_dominant;
    uint32_t resolvedAlign = effTypo.text_align;
    if (resolvedAlign == MF_CSS_TEXT_ALIGN_START) resolvedAlign = isRtl ? MF_CSS_TEXT_ALIGN_RIGHT : MF_CSS_TEXT_ALIGN_LEFT;
    if (resolvedAlign == MF_CSS_TEXT_ALIGN_END)   resolvedAlign = isRtl ? MF_CSS_TEXT_ALIGN_LEFT  : MF_CSS_TEXT_ALIGN_RIGHT;

    BOOL hasEllipsis = NO;
    for (uint32_t li = 0; li < br.line_count; li++) {
        if (br.lines[li].truncated_ellipsis) { hasEllipsis = YES; break; }
    }
    float extraW = ((effTypo.font_style != MF_CSS_FONT_STYLE_NORMAL) ? ceilf(effTypo.font_size.value * 0.25f) : 0.0f)
                 + (hasEllipsis ? effTypo.font_size.value : 0.0f);
    /* Tight-fit LTR left-aligned textures to actual text width (5x-20x VRAM savings on short labels in wide containers) */
    BOOL tightLeft = (!isRtl && resolvedAlign == MF_CSS_TEXT_ALIGN_LEFT);
    float contentW = tightLeft
        ? fmaxf(1.0f, br.max_line_width + extraW + 2.0f)
        : fmaxf(safeMaxW, br.max_line_width + extraW);
    float contentH = fmaxf(br.total_height, lineH);
    if (safeMaxH > 0.0f && contentH > safeMaxH + lineH * 2.0f) {
        /* Cap huge overflow textures cleanly */
        contentH = fminf(contentH, fmaxf(safeMaxH + lineH * 2.0f, 2048.0f));
    }

    float ptW = fmaxf(4.0f, ceilf(contentW + pad * 2.0f));
    float ptH = fmaxf(4.0f, ceilf(contentH + pad * 2.0f));
    int pxW = (int)ceilf(ptW * scale);
    int pxH = (int)ceilf(ptH * scale);
    if (pxW > 4096) { pxW = 4096; ptW = (float)pxW / scale; }
    if (pxH > 4096) { pxH = 4096; ptH = (float)pxH / scale; }

    size_t bpr = (size_t)pxW * 4u;
    size_t needBytes = (size_t)pxH * bpr;
    uint8_t *buf = NULL;
    BOOL tempBuf = NO;
    if (needBytes <= MF_CSS_BAKE_SCRATCH_SOFT_CAP) {
        if (needBytes > _bakeScratchCap) {
            uint8_t *nb = (uint8_t *)realloc(_bakeScratch, needBytes);
            if (!nb) return NULL;
            _bakeScratch = nb;
            _bakeScratchCap = needBytes;
        }
        buf = _bakeScratch;
#if defined(__aarch64__) || defined(_M_ARM64)
        mf_asm_mem_zero_128(buf, needBytes);
#else
        memset(buf, 0, needBytes);
#endif
    } else {
        /* Avoid permanently pinning multi-MB scratch RAM for rare oversized text bakes */
        buf = (uint8_t *)calloc(1, needBytes);
        if (!buf) return NULL;
        tempBuf = YES;
    }

    CGColorSpaceRef cs = _colorSpace;
    CGContextRef cg = CGBitmapContextCreate(buf, (size_t)pxW, (size_t)pxH, 8, bpr, cs,
                                            (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little));
    if (!cg) {
        if (tempBuf) free(buf);
        return NULL;
    }

    CGContextScaleCTM(cg, scale, scale);
    CGContextSetAllowsAntialiasing(cg, true);
    CGContextSetShouldAntialias(cg, true);
    CGContextSetAllowsFontSmoothing(cg, true);
    CGContextSetShouldSmoothFonts(cg, true);
    CGContextSetAllowsFontSubpixelPositioning(cg, true);
    CGContextSetShouldSubpixelPositionFonts(cg, true);

    NSFont *font = fc ? fc->font : mf_css_build_nsfont(&effTypo, effTypo.font_size.value);
    if (!font) {
        CGContextRelease(cg);
        if (tempBuf) free(buf);
        return NULL;
    }
    float ascent  = fc ? fc->ascent  : (float)CTFontGetAscent((__bridge CTFontRef)font);
    float descent = fc ? fc->descent : (float)CTFontGetDescent((__bridge CTFontRef)font);
    NSColor *fgColor = [NSColor colorWithSRGBRed:rgbaC.r green:rgbaC.g blue:rgbaC.b alpha:rgbaC.a];

    if (!_paraLtr) {
        _paraLtr = [[NSMutableParagraphStyle alloc] init];
        _paraLtr.baseWritingDirection = NSWritingDirectionLeftToRight;
    }
    if (!_paraRtl) {
        _paraRtl = [[NSMutableParagraphStyle alloc] init];
        _paraRtl.baseWritingDirection = NSWritingDirectionRightToLeft;
    }
    if (!_bakeAttrs) {
        _bakeAttrs = [[NSMutableDictionary alloc] initWithCapacity:4];
    }
    _bakeAttrs[NSFontAttributeName] = font;
    _bakeAttrs[NSForegroundColorAttributeName] = fgColor;
    _bakeAttrs[NSParagraphStyleAttributeName] = isRtl ? _paraRtl : _paraLtr;
    if (fabsf(effTypo.letter_spacing) > 1e-4f) {
        _bakeAttrs[NSKernAttributeName] = @(effTypo.letter_spacing);
    } else {
        [_bakeAttrs removeObjectForKey:NSKernAttributeName];
    }

    CGColorRef cgShadowCol = NULL;
    if (hasShadow) {
        CGFloat comps[4] = { shC.r, shC.g, shC.b, shC.a };
        cgShadowCol = CGColorCreate(cs, comps);
    }

    simd_float4 decCol = (decC.a > 0.004f)
        ? simd_make_float4(decC.r, decC.g, decC.b, decC.a)
        : simd_make_float4(rgbaC.r, rgbaC.g, rgbaC.b, rgbaC.a);

    float cachedSpaceAdv = fc ? (fc->ascii_adv[' '] + effTypo.word_spacing)
                              : [self measureText:" " length:1 typography:&effTypo];

    for (uint32_t li = 0; li < br.line_count; li++) {
        MfCssTextLine ln = br.lines[li];
        if (ln.start_byte > useLen) continue;
        size_t safeLen = ln.len_bytes;
        if (ln.start_byte + safeLen > useLen) safeLen = useLen - ln.start_byte;

        /* Compute horizontal alignment inside safeMaxW */
        float lineW = ln.width;
        float lx = pad;
        if (resolvedAlign == MF_CSS_TEXT_ALIGN_CENTER) {
            lx = pad + fmaxf(0.0f, (safeMaxW - lineW) * 0.5f);
        } else if (resolvedAlign == MF_CSS_TEXT_ALIGN_RIGHT) {
            lx = pad + fmaxf(0.0f, safeMaxW - lineW);
        }

        /* CoreGraphics Y=0 is bottom of canvas; top of line `li` is at top-down y = pad + li * lineH */
        float topDownMid = pad + ((float)li + 0.5f) * lineH;
        float topDownBaseline = topDownMid + 0.5f * (ascent - descent);
        float cgBaselineY = ptH - topDownBaseline;

        CGContextSaveGState(cg);
        if (cgShadowCol) {
            /* CGContext shadow Y-offset is flipped relative to CSS (+Y down) */
            CGContextSetShadowWithColor(cg,
                                        CGSizeMake(shOffX, -shOffY),
                                        shBlur,
                                        cgShadowCol);
        }

        float drawnWidth = lineW;
        if (ln.extra_word_spacing > 0.05f && resolvedAlign == MF_CSS_TEXT_ALIGN_JUSTIFY && !isRtl) {
            /* Zero-NSArray C UTF-8 word scanner with exact Knuth-Plass justification glue */
            const char *lp = useText + ln.start_byte;
            size_t pos = 0;
            float penX = lx;
            while (pos <= safeLen) {
                size_t wordStart = pos;
                while (pos < safeLen && lp[pos] != ' ') pos++;
                size_t wordLen = pos - wordStart;
                BOOL isLast = (pos >= safeLen);
                if (wordLen > 0 || (isLast && ln.truncated_ellipsis)) {
                    NSString *wStr = nil;
                    if (isLast && ln.truncated_ellipsis) {
                        if (wordLen == 0) {
                            wStr = @"…";
                        } else if (wordLen + 3u <= 512u) {
                            char wTmp[516];
                            memcpy(wTmp, lp + wordStart, wordLen);
                            wTmp[wordLen]      = (char)0xE2;
                            wTmp[wordLen + 1u] = (char)0x80;
                            wTmp[wordLen + 2u] = (char)0xA6;
                            wStr = [[NSString alloc] initWithBytes:wTmp
                                                            length:(wordLen + 3u)
                                                          encoding:NSUTF8StringEncoding];
                        } else {
                            NSString *base = [[NSString alloc] initWithBytes:(lp + wordStart)
                                                                      length:wordLen
                                                                    encoding:NSUTF8StringEncoding];
                            wStr = base ? [base stringByAppendingString:@"…"] : @"…";
                        }
                    } else {
                        wStr = [[NSString alloc] initWithBytes:(lp + wordStart)
                                                        length:wordLen
                                                      encoding:NSUTF8StringEncoding];
                    }
                    if (wStr && wStr.length > 0) {
                        NSAttributedString *was = [[NSAttributedString alloc] initWithString:wStr attributes:_bakeAttrs];
                        CTLineRef wLine = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)was);
                        if (wLine) {
                            CGContextSetTextPosition(cg, penX, cgBaselineY);
                            CTLineDraw(wLine, cg);
                            double wAdv = CTLineGetTypographicBounds(wLine, NULL, NULL, NULL);
                            CFRelease(wLine);
                            penX += (float)wAdv;
                        }
                    }
                }
                if (pos < safeLen && lp[pos] == ' ') {
                    penX += cachedSpaceAdv + ln.extra_word_spacing;
                    pos++;
                } else {
                    break;
                }
            }
            drawnWidth = penX - lx;
        } else {
            NSString *lineStr = nil;
            if (ln.truncated_ellipsis && safeLen + 3u <= 1024u) {
                char lTmp[1028];
                memcpy(lTmp, useText + ln.start_byte, safeLen);
                lTmp[safeLen]      = (char)0xE2;
                lTmp[safeLen + 1u] = (char)0x80;
                lTmp[safeLen + 2u] = (char)0xA6;
                lineStr = [[NSString alloc] initWithBytes:lTmp
                                                   length:(safeLen + 3u)
                                                 encoding:NSUTF8StringEncoding];
            } else {
                lineStr = [[NSString alloc] initWithBytes:(useText + ln.start_byte)
                                                   length:safeLen
                                                 encoding:NSUTF8StringEncoding];
                if (lineStr && ln.truncated_ellipsis) {
                    lineStr = [lineStr stringByAppendingString:@"…"];
                }
            }
            if (lineStr) {
                NSAttributedString *las = [[NSAttributedString alloc] initWithString:lineStr attributes:_bakeAttrs];
                CTLineRef ctLine = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)las);
                if (ctLine) {
                    CGContextSetTextPosition(cg, lx, cgBaselineY);
                    CTLineDraw(ctLine, cg);
                    double adv = CTLineGetTypographicBounds(ctLine, NULL, NULL, NULL);
                    CFRelease(ctLine);
                    drawnWidth = (float)adv;
                }
            }
        }
        CGContextRestoreGState(cg);

        /* CSS text-decoration lines (underline / overline / line-through) */
        if (effTypo.text_decoration_line != MF_CSS_TEXT_DEC_NONE) {
            float th = effTypo.text_decoration_thickness > 0.0f
                ? effTypo.text_decoration_thickness
                : fmaxf(1.0f, effTypo.font_size.value * 0.075f);
            if (effTypo.text_decoration_line & MF_CSS_TEXT_DEC_UNDERLINE) {
                float uOff = (effTypo.text_decoration_style == MF_CSS_TEXT_DEC_WAVY)
                    ? (descent * 0.92f + th * 0.65f)
                    : (descent * 0.68f);
                mf_css_draw_decoration(cg, lx, lx + drawnWidth, cgBaselineY - uOff,
                                       effTypo.text_decoration_style, th, decCol);
            }
            if (effTypo.text_decoration_line & MF_CSS_TEXT_DEC_OVERLINE) {
                mf_css_draw_decoration(cg, lx, lx + drawnWidth, cgBaselineY + ascent * 0.98f,
                                       effTypo.text_decoration_style, th, decCol);
            }
            if (effTypo.text_decoration_line & MF_CSS_TEXT_DEC_LINE_THROUGH) {
                mf_css_draw_decoration(cg, lx, lx + drawnWidth, cgBaselineY + ascent * 0.32f,
                                       effTypo.text_decoration_style, th, decCol);
            }
        }
    }

    if (cgShadowCol) CGColorRelease(cgShadowCol);
    CGContextRelease(cg);

    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                  width:(NSUInteger)pxW
                                                                                 height:(NSUInteger)pxH
                                                                              mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead;
    id<MTLTexture> tex = [_gfx.device newTextureWithDescriptor:td];
    if (tex) {
        [tex replaceRegion:MTLRegionMake2D(0, 0, (NSUInteger)pxW, (NSUInteger)pxH)
               mipmapLevel:0 withBytes:buf bytesPerRow:bpr];
    }
    if (tempBuf) free(buf);
    if (!tex) return NULL;

    MfCssTextCacheSlot *slot = &_textCache[lruSlot];
    if (slot->used) {
        if (_textCacheBytes >= slot->tex_bytes) _textCacheBytes -= slot->tex_bytes;
        else _textCacheBytes = 0;
        slot->tex = nil;
        slot->tex_bytes = 0;
        slot->used = 0;
        if (_textCacheCount > 0) _textCacheCount--;
    }

    /* Enforce VRAM byte budget via global LRU eviction */
    while (_textCacheCount > 0 && (_textCacheBytes + needBytes > _textCacheMaxBytes)) {
        [self _evictOldestTextSlotExcluding:lruSlot];
    }

    slot->key = h;
    slot->last_use = ++_useClock;
    slot->pt_w = ptW;
    slot->pt_h = ptH;
    slot->pad = pad;
    slot->tex_bytes = needBytes;
    slot->tex = tex;
    slot->used = 1;
    _textCacheBytes += needBytes;
    _textCacheCount++;
    return slot;
}

static const MfCssColorMatrix kMfCssIdentityColorMatrix = {
    .m = {
        1.0f, 0.0f, 0.0f, 0.0f,
        0.0f, 1.0f, 0.0f, 0.0f,
        0.0f, 0.0f, 1.0f, 0.0f,
        0.0f, 0.0f, 0.0f, 1.0f
    },
    .bias = { 0.0f, 0.0f, 0.0f, 0.0f },
    .is_identity = true
};

/* Populate active header fields of MfCssBoxUniforms without full 576B memset
 * (skips 288B of grad_colors[8], grad_pos, border_colors[4], filter_matrix when unused!) */
static inline void mf_css_fill_box_common(MfCssBoxUniforms *u,
                                          simd_float4x4 worldMat,
                                          const MfCssStyle *st,
                                          const MfCssLayoutResult *lr,
                                          const MfCssColorMatrix *cmat) {
    simd_float4 z4 = simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f);
    u->world_matrix  = worldMat;
    u->rect          = simd_make_float4(lr->border_box.x, lr->border_box.y, lr->border_box.w, lr->border_box.h);
    u->radii         = simd_make_float4(lr->resolved_radius[0], lr->resolved_radius[1],
                                        lr->resolved_radius[2], lr->resolved_radius[3]);
    u->border_widths = z4;
    u->bg_color      = z4;
    u->grad_params   = z4;
    u->shadow_params = simd_make_float4(0.0f, 0.0f, 0.0f, fmaxf(2.0f, st->corner_squircle));
    u->shadow_offset = simd_make_float4(0.0f, 0.0f, lr->resolved_opacity, 2.5f);
    u->clip_params   = simd_make_float4(st->clip_path.params[0], st->clip_path.params[1],
                                        st->clip_path.params[2], st->clip_path.params[3]);
    u->clip_meta     = simd_make_float4((float)st->clip_path.kind, st->clip_path.radius,
                                        st->backdrop_filter.saturate, st->backdrop_filter.brightness);
    u->rclip_rect    = z4;
    u->rclip_params  = z4;
    if (cmat && !cmat->is_identity) {
        u->filter_matrix = mf_css_cmat_to_simd(cmat);
        u->filter_bias   = simd_make_float4(cmat->bias[0], cmat->bias[1], cmat->bias[2], 1.0f);
    } else {
        u->filter_bias   = z4;
    }
}

static inline BOOL mf_css_mat4_is_simple_2d(const float *m) {
    return (fabsf(m[1]) < 1e-4f && fabsf(m[4]) < 1e-4f &&
            fabsf(m[3]) < 1e-4f && fabsf(m[7]) < 1e-4f &&
            fabsf(m[11]) < 1e-4f && fabsf(m[15] - 1.0f) < 1e-4f);
}

static inline BOOL mf_css_filter_is_identity(const MfCssFilter *f) {
    if (!f) return YES;
    if (f->brightness == 1.0f && f->contrast == 1.0f && f->saturate == 1.0f &&
        f->grayscale == 0.0f && f->sepia == 0.0f && f->invert == 0.0f &&
        f->hue_rotate_deg == 0.0f) {
        return YES;
    }
    return (fabsf(f->brightness - 1.0f) < 1e-4f &&
            fabsf(f->contrast - 1.0f) < 1e-4f &&
            fabsf(f->saturate - 1.0f) < 1e-4f &&
            fabsf(f->grayscale) < 1e-4f &&
            fabsf(f->sepia) < 1e-4f &&
            fabsf(f->invert) < 1e-4f &&
            fabsf(f->hue_rotate_deg) < 1e-4f);
}

/* Compute screen-space AABB for a container padding_box (fast-path for 2D transforms) */
static inline simd_float4 mf_css_box_screen_aabb(MfRect pb, MfCssMat4 wm) {
    const float *m = wm.m;
    if (mf_css_mat4_is_simple_2d(m)) {
        float sx0 = m[0] * pb.x + m[12];
        float sy0 = m[5] * pb.y + m[13];
        float sx1 = m[0] * (pb.x + pb.w) + m[12];
        float sy1 = m[5] * (pb.y + pb.h) + m[13];
        float minX = fminf(sx0, sx1), maxX = fmaxf(sx0, sx1);
        float minY = fminf(sy0, sy1), maxY = fmaxf(sy0, sy1);
        return simd_make_float4(minX, minY, fmaxf(0.0f, maxX - minX), fmaxf(0.0f, maxY - minY));
    }
    float cx[4] = { pb.x, pb.x + pb.w, pb.x + pb.w, pb.x };
    float cy[4] = { pb.y, pb.y,        pb.y + pb.h, pb.y + pb.h };
    float minX = 1e30f, minY = 1e30f, maxX = -1e30f, maxY = -1e30f;
    BOOL anyOk = NO;
    for (int k = 0; k < 4; k++) {
        float sx = cx[k], sy = cy[k];
        if (mf_css_mat4_project_point(wm, cx[k], cy[k], &sx, &sy)) {
            anyOk = YES;
            if (sx < minX) minX = sx;
            if (sy < minY) minY = sy;
            if (sx > maxX) maxX = sx;
            if (sy > maxY) maxY = sy;
        }
    }
    if (!anyOk) return simd_make_float4(0, 0, 0, 0);
    return simd_make_float4(minX, minY, fmaxf(0.0f, maxX - minX), fmaxf(0.0f, maxY - minY));
}

/* Memoized O(N)-total per-frame ancestor overflow clip resolver (O(1) on cache hit) */
static BOOL mf_css_resolve_node_clip_memo(const MfCssTree *tree,
                                          uint32_t anc,
                                          MfCssAncClipMemo *memo,
                                          uint32_t gen,
                                          int depth,
                                          simd_float4 *outRect,
                                          float *outRadius) {
    if (anc == MF_CSS_INVALID || anc >= MF_CSS_MAX_NODES || depth > 64) {
        if (outRect) *outRect = simd_make_float4(0, 0, 0, 0);
        if (outRadius) *outRadius = 0.0f;
        return NO;
    }
    if (memo && memo[anc].gen == gen) {
        if (outRect) *outRect = memo[anc].rect;
        if (outRadius) *outRadius = memo[anc].radius;
        return memo[anc].has_clip ? YES : NO;
    }

    simd_float4 parentRect = simd_make_float4(0, 0, 0, 0);
    float parentRad = 0.0f;
    BOOL hasParent = mf_css_resolve_node_clip_memo(tree, mf_css_tree_parent(tree, anc),
                                                   memo, gen, depth + 1, &parentRect, &parentRad);

    BOOL hasClip = hasParent;
    simd_float4 clip = parentRect;
    float rad = parentRad;

    const MfCssStyle *ast = mf_css_tree_get_computed_style(tree, anc);
    if (ast && (ast->overflow_x != MF_CSS_OVERFLOW_VISIBLE ||
                ast->overflow_y != MF_CSS_OVERFLOW_VISIBLE)) {
        MfCssLayoutResult alr = mf_css_tree_get_layout(tree, anc);
        simd_float4 aRect = mf_css_box_screen_aabb(alr.padding_box, alr.world_matrix);
        if (!hasClip) {
            clip = aRect;
            rad = fmaxf(fmaxf(alr.resolved_radius[0], alr.resolved_radius[1]),
                        fmaxf(alr.resolved_radius[2], alr.resolved_radius[3]));
            hasClip = YES;
        } else {
            clip = mf_css_rect_intersect(clip, aRect);
            rad = 0.0f;
        }
    }

    if (memo) {
        memo[anc].gen = gen;
        memo[anc].has_clip = hasClip ? 1 : 0;
        memo[anc].rect = clip;
        memo[anc].radius = rad;
    }
    if (outRect) *outRect = clip;
    if (outRadius) *outRadius = rad;
    return hasClip;
}

static inline BOOL mf_css_compute_ancestor_clip_memo(const MfCssTree *tree,
                                                     uint32_t nodeId,
                                                     MfCssAncClipMemo *memo,
                                                     uint32_t gen,
                                                     simd_float4 *outRect,
                                                     float *outRadius) {
    uint32_t anc = mf_css_tree_parent(tree, nodeId);
    return mf_css_resolve_node_clip_memo(tree, anc, memo, gen, 0, outRect, outRadius);
}

- (BOOL)renderTree:(MfCssTree *)tree
              root:(uint32_t)rootId
            origin:(simd_float2)origin
              size:(simd_float2)size
          animator:(MfCssAnimator *)animator
                dt:(float)dt {
    if (!tree || !_gfx || rootId == MF_CSS_INVALID) return NO;
    _measureBridge.tree = tree;
    _measureBridge.renderer = self;

    MfCssEnv env = mf_css_env_default(_gfx.viewportWidth > 0.0f ? _gfx.viewportWidth : size.x,
                                      _gfx.viewportHeight > 0.0f ? _gfx.viewportHeight : size.y);
    env.backing_scale = _gfx.backingScale > 0.0f ? _gfx.backingScale : 2.0f;
    env.reduced_motion = animator ? animator->reduced_motion : false;
    mf_css_tree_set_env(tree, env);

    /* Optional Animation Engine Wiring: step retargetable springs/bezier transitions & @keyframes */
    BOOL animating = NO;
    if (animator) {
        uint32_t count = mf_css_tree_node_count(tree);
        for (uint32_t nid = 0; nid < count; nid++) {
            const MfCssStyle *st = mf_css_tree_get_style(tree, nid);
            if (!st) continue;
            if (st->user_id != 0 && (st->transition_count > 0 || st->animation.keyframes_id != 0)) {
                MfCssLayoutResult prev = mf_css_tree_get_layout(tree, nid);
                MfRect box = (prev.border_box.w > 0.0f && prev.border_box.h > 0.0f)
                    ? prev.border_box
                    : (MfRect){ origin.x, origin.y, size.x, size.y };
                MfCssStyle live = *st;
                if (mf_css_animator_update_node(animator, st->user_id, st, box, &env, dt, &live)) {
                    animating = YES;
                }
                mf_css_tree_set_style(tree, nid, &live);
            }
        }
        if (mf_css_animator_end_frame(animator)) animating = YES;
    }

    /* Full 2-pass CSS Grid + Positioning + Transform + Stacking-Context Solve */
    mf_css_tree_solve(tree, rootId, origin.x, origin.y, size.x, size.y);
    [self drawSolvedTree:tree];
    return animating;
}

- (void)drawSolvedTree:(const MfCssTree *)tree {
    if (!tree || !_gfx) return;
    MfCssEnv env = mf_css_env_default(_gfx.viewportWidth > 0.0f ? _gfx.viewportWidth : 1280.0f,
                                      _gfx.viewportHeight > 0.0f ? _gfx.viewportHeight : 800.0f);
    env.backing_scale = _gfx.backingScale > 0.0f ? _gfx.backingScale : 2.0f;

    const MfCssPaintItem *items = NULL;
    uint32_t paintCount = mf_css_tree_paint_order(tree, &items);
    if (!items || paintCount == 0) return;

    if (!_ancClipMemo) {
        _ancClipMemo = (MfCssAncClipMemo *)calloc(MF_CSS_MAX_NODES, sizeof(MfCssAncClipMemo));
        _ancClipGen = 0;
    }
    _ancClipGen++;
    if (_ancClipGen == 0) {
        if (_ancClipMemo) memset(_ancClipMemo, 0, MF_CSS_MAX_NODES * sizeof(MfCssAncClipMemo));
        _ancClipGen = 1;
    }
    MfCssAncClipMemo *memo = _ancClipMemo;
    uint32_t memoGen = _ancClipGen;

    BOOL inOverlay = NO;
    BOOL activeClipPushed = NO;
    BOOL activeClipRounded = NO;
    simd_float4 activeClipRect = simd_make_float4(0, 0, 0, 0);
    float activeClipRad = 0.0f;

    for (uint32_t pi = 0; pi < paintCount; pi++) {
        uint32_t nid = items[pi].node_id;
        MfCssLayoutResult lr = mf_css_tree_get_layout(tree, nid);
        if (!lr.visible || lr.resolved_opacity <= 0.002f) continue;

        const MfCssStyle *st = mf_css_tree_get_computed_style(tree, nid);
        if (!st) continue;

        if (st->backdrop_filter.blur_px > 0.01f) {
            inOverlay = YES;
        }

        /* Apply tightest ancestor overflow clip (O(N) memoized) + early cull offscreen scrolled nodes */
        simd_float4 clipRect = simd_make_float4(0, 0, 0, 0);
        float clipRad = 0.0f;
        BOOL hasAncClip = mf_css_compute_ancestor_clip_memo(tree, nid, memo, memoGen, &clipRect, &clipRad);
        if (hasAncClip) {
            if (clipRect.z <= 0.0f || clipRect.w <= 0.0f) continue;
            const float *m = lr.world_matrix.m;
            if (mf_css_mat4_is_simple_2d(m)) {
                float sx0 = m[0] * lr.border_box.x + m[12];
                float sy0 = m[5] * lr.border_box.y + m[13];
                float sx1 = m[0] * (lr.border_box.x + lr.border_box.w) + m[12];
                float sy1 = m[5] * (lr.border_box.y + lr.border_box.h) + m[13];
                float minX = fminf(sx0, sx1), maxX = fmaxf(sx0, sx1);
                float minY = fminf(sy0, sy1), maxY = fmaxf(sy0, sy1);
                float padM = 8.0f + st->outline.width + st->outline.offset;
                for (uint32_t si = 0; si < st->shadow_count; si++) {
                    const MfCssBoxShadow *sh = &st->shadows[si];
                    if (!sh->inset) {
                        float sp = sh->blur_radius * 2.0f + fabsf(sh->spread_radius) +
                                   fmaxf(fabsf(sh->offset_x), fabsf(sh->offset_y));
                        if (sp > padM) padM = sp;
                    }
                }
                if (maxX + padM < clipRect.x || minX - padM > clipRect.x + clipRect.z ||
                    maxY + padM < clipRect.y || minY - padM > clipRect.y + clipRect.w) {
                    continue;
                }
            }
        }

        /* Clip-state shadowing: avoid redundant push/pop on consecutive siblings with identical ancestor clip */
        BOOL wantRounded = hasAncClip && (clipRad > 0.5f);
        BOOL clipChanged = (hasAncClip != activeClipPushed) ||
                           (hasAncClip && (wantRounded != activeClipRounded ||
                                           clipRect.x != activeClipRect.x || clipRect.y != activeClipRect.y ||
                                           clipRect.z != activeClipRect.z || clipRect.w != activeClipRect.w ||
                                           (wantRounded && clipRad != activeClipRad)));
        if (clipChanged) {
            if (activeClipPushed) {
                if (activeClipRounded) [_gfx popRoundedClipRect];
                else                   [_gfx popClipRect];
                activeClipPushed = NO;
            }
            if (hasAncClip) {
                if (wantRounded) [_gfx pushRoundedClipRect:clipRect radius:clipRad];
                else             [_gfx pushClipRect:clipRect];
                activeClipPushed = YES;
                activeClipRounded = wantRounded;
                activeClipRect = clipRect;
                activeClipRad = clipRad;
            }
        }

        simd_float4x4 worldMat = mf_css_mat4_to_simd(lr.world_matrix);
        MfCssColorMatrix cmatBuf;
        const MfCssColorMatrix *cmat = &kMfCssIdentityColorMatrix;
        if (!mf_css_filter_is_identity(&st->filter)) {
            cmatBuf = mf_css_filter_to_color_matrix(&st->filter);
            cmat = &cmatBuf;
        }
        uint8_t blend = (uint8_t)st->blend_mode;

        /* 1. Outer Box Shadows (back-to-front per W3C spec: last shadow painted first) */
        for (int si = (int)st->shadow_count - 1; si >= 0; si--) {
            const MfCssBoxShadow *sh = &st->shadows[si];
            if (sh->inset) continue;
            simd_float4 scol = mf_css_col4(sh->color);
            if (scol.w <= 0.002f) continue;
            MfCssBoxUniforms su;
            mf_css_fill_box_common(&su, worldMat, st, &lr, NULL);
            su.bg_color = scol;
            su.shadow_params = simd_make_float4(1.0f, fmaxf(0.0f, sh->blur_radius), sh->spread_radius,
                                                fmaxf(2.0f, st->corner_squircle));
            float pad = ceilf(fmaxf(0.0f, sh->blur_radius) * 2.5f +
                              fabsf(sh->spread_radius) +
                              fmaxf(fabsf(sh->offset_x), fabsf(sh->offset_y))) + 4.0f;
            su.shadow_offset = simd_make_float4(sh->offset_x, sh->offset_y, lr.resolved_opacity, pad);
            [_gfx submitCssBox:&su blendMode:0 overlay:inOverlay];
        }

        /* Optional CSS filter: drop-shadow(...) */
        if (st->filter.drop_shadow_blur > 0.01f || st->filter.drop_shadow_color.srgb.a > 0.004f) {
            simd_float4 dcol = mf_css_col4(st->filter.drop_shadow_color);
            if (dcol.w > 0.002f) {
                MfCssBoxUniforms du;
                mf_css_fill_box_common(&du, worldMat, st, &lr, NULL);
                du.bg_color = dcol;
                du.shadow_params = simd_make_float4(1.0f, fmaxf(0.0f, st->filter.drop_shadow_blur), 0.0f,
                                                    fmaxf(2.0f, st->corner_squircle));
                float pad = ceilf(st->filter.drop_shadow_blur * 2.5f +
                                  fmaxf(fabsf(st->filter.drop_shadow_x), fabsf(st->filter.drop_shadow_y))) + 4.0f;
                du.shadow_offset = simd_make_float4(st->filter.drop_shadow_x, st->filter.drop_shadow_y,
                                                    lr.resolved_opacity, pad);
                [_gfx submitCssBox:&du blendMode:0 overlay:inOverlay];
            }
        }

        /* 2. Real-time Dual-Kawase Backdrop Filter (frosted glass) */
        if (st->backdrop_filter.blur_px > 0.01f && lr.border_box.w > 0.5f && lr.border_box.h > 0.5f) {
            MfCssBoxUniforms bu;
            mf_css_fill_box_common(&bu, worldMat, st, &lr, NULL);
            [_gfx submitCssBackdrop:&bu blurPx:st->backdrop_filter.blur_px overlay:YES];
        }

        /* 3. Main Box (background-color + multi-stop gradient + per-side borders + squircle + clip-path) */
        simd_float4 bgCol = mf_css_col4(st->bg_color);
        BOOL hasGrad = (st->bg_gradient.type != MF_CSS_GRAD_NONE && st->bg_gradient.stop_count > 0);
        BOOL hasBorder = NO;
        for (int s = 0; s < 4; s++) {
            if (st->border_width[s] > 0.01f && st->border_style[s] != MF_CSS_BORDER_NONE) {
                hasBorder = YES;
                break;
            }
        }
        if ((bgCol.w > 0.002f || hasGrad || hasBorder) && lr.border_box.w > 0.01f && lr.border_box.h > 0.01f) {
            MfCssBoxUniforms bu;
            mf_css_fill_box_common(&bu, worldMat, st, &lr, cmat);
            bu.bg_color = bgCol;
            if (hasBorder) {
                bu.border_widths = simd_make_float4(st->border_width[0], st->border_width[1],
                                                    st->border_width[2], st->border_width[3]);
                bu.border_styles = simd_make_float4((float)st->border_style[0], (float)st->border_style[1],
                                                    (float)st->border_style[2], (float)st->border_style[3]);
                for (int s = 0; s < 4; s++) {
                    bu.border_colors[s] = mf_css_col4(st->border_color[s]);
                }
            }
            if (hasGrad) {
                uint32_t sc = st->bg_gradient.stop_count;
                if (sc > MF_CSS_MAX_GRADIENT_STOPS) sc = MF_CSS_MAX_GRADIENT_STOPS;
                bu.grad_params = simd_make_float4((float)st->bg_gradient.type,
                                                  st->bg_gradient.angle_deg * (float)(M_PI / 180.0),
                                                  st->bg_gradient.center_x,
                                                  st->bg_gradient.center_y);
                float interpPack = (float)st->bg_gradient.interp_space + (st->bg_gradient.repeating ? 16.0f : 0.0f);
                bu.grad_extra = simd_make_float4(st->bg_gradient.radius_x,
                                                 st->bg_gradient.radius_y,
                                                 (float)sc,
                                                 interpPack);
                float posArr[8] = { 0, 1, 1, 1, 1, 1, 1, 1 };
                for (uint32_t k = 0; k < sc; k++) {
                    bu.grad_colors[k] = mf_css_col4(st->bg_gradient.stops[k].color);
                    float sp = st->bg_gradient.stops[k].position;
                    if (sp < 0.0f) {
                        sp = (sc > 1) ? ((float)k / (float)(sc - 1)) : 0.0f;
                    }
                    posArr[k] = sp;
                }
                bu.grad_pos_03 = simd_make_float4(posArr[0], posArr[1], posArr[2], posArr[3]);
                bu.grad_pos_47 = simd_make_float4(posArr[4], posArr[5], posArr[6], posArr[7]);
            }
            [_gfx submitCssBox:&bu blendMode:blend overlay:inOverlay];
        }

        /* 4. CSS background-image */
        if (st->bg_image.image_id != 0) {
            id<MTLTexture> btex = [_gfx textureForImageId:st->bg_image.image_id];
            if (btex) {
                float iw = st->bg_image.intrinsic_w > 0.0f ? st->bg_image.intrinsic_w : (float)btex.width;
                float ih = st->bg_image.intrinsic_h > 0.0f ? st->bg_image.intrinsic_h : (float)btex.height;
                MfRect targetBox = (st->bg_image.clip == 2) ? lr.content_box
                                 : (st->bg_image.clip == 1) ? lr.padding_box
                                 : lr.border_box;
                float px01 = mf_css_resolve_length(st->bg_image.pos_x, 1.0f, &env, 0.5f);
                float py01 = mf_css_resolve_length(st->bg_image.pos_y, 1.0f, &env, 0.5f);
                if (st->bg_image.pos_x.unit == MF_CSS_UNIT_PX && targetBox.w > 0.0f) px01 = st->bg_image.pos_x.value / targetBox.w;
                if (st->bg_image.pos_y.unit == MF_CSS_UNIT_PX && targetBox.h > 0.0f) py01 = st->bg_image.pos_y.value / targetBox.h;

                MfCssImagePlacement pl;
                if (st->bg_image.size_mode == MF_CSS_BG_SIZE_COVER) {
                    pl = mf_css_compute_object_fit(targetBox, iw, ih, MF_CSS_OBJ_FIT_COVER, px01, py01);
                } else if (st->bg_image.size_mode == MF_CSS_BG_SIZE_CONTAIN) {
                    pl = mf_css_compute_object_fit(targetBox, iw, ih, MF_CSS_OBJ_FIT_CONTAIN, px01, py01);
                } else if (st->bg_image.repeat != MF_CSS_BG_REPEAT_NO_REPEAT) {
                    float tw = (st->bg_image.size_mode == MF_CSS_BG_SIZE_EXPLICIT)
                        ? mf_css_resolve_length(st->bg_image.size_w, targetBox.w, &env, iw) : iw;
                    float th = (st->bg_image.size_mode == MF_CSS_BG_SIZE_EXPLICIT)
                        ? mf_css_resolve_length(st->bg_image.size_h, targetBox.h, &env, ih) : ih;
                    pl.dest_rect = targetBox;
                    pl.uv_x0 = 0.0f; pl.uv_y0 = 0.0f;
                    pl.uv_x1 = targetBox.w / fmaxf(1.0f, tw);
                    pl.uv_y1 = targetBox.h / fmaxf(1.0f, th);
                } else {
                    pl = mf_css_compute_object_fit(targetBox, iw, ih, MF_CSS_OBJ_FIT_NONE, px01, py01);
                }

                simd_float4 z4 = simd_make_float4(0, 0, 0, 0);
                MfCssImageUniforms iu;
                iu.world_matrix = worldMat;
                iu.dest_rect    = simd_make_float4(pl.dest_rect.x, pl.dest_rect.y, pl.dest_rect.w, pl.dest_rect.h);
                iu.box_rect     = simd_make_float4(targetBox.x, targetBox.y, targetBox.w, targetBox.h);
                iu.radii        = simd_make_float4(lr.resolved_radius[0], lr.resolved_radius[1],
                                                   lr.resolved_radius[2], lr.resolved_radius[3]);
                iu.uv_rect      = simd_make_float4(pl.uv_x0, pl.uv_y0, pl.uv_x1, pl.uv_y1);
                iu.params       = simd_make_float4(lr.resolved_opacity, fmaxf(2.0f, st->corner_squircle),
                                                   (float)st->bg_image.repeat,
                                                   (st->image_rendering == MF_CSS_IMG_RENDER_PIXELATED) ? 1.0f : 0.0f);
                iu.clip_params  = simd_make_float4(st->clip_path.params[0], st->clip_path.params[1],
                                                   st->clip_path.params[2], st->clip_path.params[3]);
                iu.clip_meta    = simd_make_float4((float)st->clip_path.kind, st->clip_path.radius, 0, 0);
                iu.rclip_rect   = z4;
                iu.rclip_params = z4;
                if (!cmat->is_identity) {
                    iu.filter_matrix = mf_css_cmat_to_simd(cmat);
                    iu.filter_bias   = simd_make_float4(cmat->bias[0], cmat->bias[1], cmat->bias[2], 1.0f);
                } else {
                    iu.filter_bias   = z4;
                }
                [_gfx submitCssImage:&iu texture:btex blendMode:blend overlay:inOverlay];
            }
        }

        /* 5. Replaced <img> Content Image (object-fit, object-position, image-rendering) */
        if (st->content_image_id != 0 && lr.content_box.w > 0.5f && lr.content_box.h > 0.5f) {
            id<MTLTexture> ctex = [_gfx textureForImageId:st->content_image_id];
            if (ctex) {
                float iw = st->content_image_w > 0.0f ? st->content_image_w : (float)ctex.width;
                float ih = st->content_image_h > 0.0f ? st->content_image_h : (float)ctex.height;
                float px01 = (st->object_pos_x.unit == MF_CSS_UNIT_PERCENT)
                    ? (st->object_pos_x.value * 0.01f)
                    : (mf_css_resolve_length(st->object_pos_x, lr.content_box.w, &env, lr.content_box.w * 0.5f) / fmaxf(1.0f, lr.content_box.w));
                float py01 = (st->object_pos_y.unit == MF_CSS_UNIT_PERCENT)
                    ? (st->object_pos_y.value * 0.01f)
                    : (mf_css_resolve_length(st->object_pos_y, lr.content_box.h, &env, lr.content_box.h * 0.5f) / fmaxf(1.0f, lr.content_box.h));
                MfCssImagePlacement pl = mf_css_compute_object_fit(lr.content_box, iw, ih,
                                                                   (MfCssObjectFit)st->object_fit, px01, py01);
                simd_float4 z4 = simd_make_float4(0, 0, 0, 0);
                MfCssImageUniforms iu;
                iu.world_matrix = worldMat;
                iu.dest_rect    = simd_make_float4(pl.dest_rect.x, pl.dest_rect.y, pl.dest_rect.w, pl.dest_rect.h);
                iu.box_rect     = simd_make_float4(lr.content_box.x, lr.content_box.y, lr.content_box.w, lr.content_box.h);
                /* Inset corner radii by border+padding for replaced content box */
                float rTL = fmaxf(0.0f, lr.resolved_radius[0] - fmaxf(st->border_width[0], st->border_width[3]));
                float rTR = fmaxf(0.0f, lr.resolved_radius[1] - fmaxf(st->border_width[0], st->border_width[1]));
                float rBR = fmaxf(0.0f, lr.resolved_radius[2] - fmaxf(st->border_width[2], st->border_width[1]));
                float rBL = fmaxf(0.0f, lr.resolved_radius[3] - fmaxf(st->border_width[2], st->border_width[3]));
                iu.radii        = simd_make_float4(rTL, rTR, rBR, rBL);
                iu.uv_rect      = simd_make_float4(pl.uv_x0, pl.uv_y0, pl.uv_x1, pl.uv_y1);
                iu.params       = simd_make_float4(lr.resolved_opacity, fmaxf(2.0f, st->corner_squircle), 0.0f,
                                                   (st->image_rendering == MF_CSS_IMG_RENDER_PIXELATED) ? 1.0f : 0.0f);
                iu.clip_params  = simd_make_float4(st->clip_path.params[0], st->clip_path.params[1],
                                                   st->clip_path.params[2], st->clip_path.params[3]);
                iu.clip_meta    = simd_make_float4((float)st->clip_path.kind, st->clip_path.radius, 0, 0);
                iu.rclip_rect   = z4;
                iu.rclip_params = z4;
                if (!cmat->is_identity) {
                    iu.filter_matrix = mf_css_cmat_to_simd(cmat);
                    iu.filter_bias   = simd_make_float4(cmat->bias[0], cmat->bias[1], cmat->bias[2], 1.0f);
                } else {
                    iu.filter_bias   = z4;
                }
                [_gfx submitCssImage:&iu texture:ctex blendMode:blend overlay:inOverlay];
            }
        }

        /* 6. Inset Box Shadows (clipped strictly inside the rounded box above background & image) */
        for (int si = (int)st->shadow_count - 1; si >= 0; si--) {
            const MfCssBoxShadow *sh = &st->shadows[si];
            if (!sh->inset) continue;
            simd_float4 scol = mf_css_col4(sh->color);
            if (scol.w <= 0.002f) continue;
            MfCssBoxUniforms su;
            mf_css_fill_box_common(&su, worldMat, st, &lr, NULL);
            su.bg_color = scol;
            su.shadow_params = simd_make_float4(2.0f, fmaxf(0.0f, sh->blur_radius), sh->spread_radius,
                                                fmaxf(2.0f, st->corner_squircle));
            su.shadow_offset = simd_make_float4(sh->offset_x, sh->offset_y, lr.resolved_opacity, 2.0f);
            [_gfx submitCssBox:&su blendMode:0 overlay:inOverlay];
        }

        /* 7. Typography (Knuth-Plass DP wrapped CoreText + text-shadow + decorations + 3D transform!) */
        size_t textLen = 0;
        const char *text = mf_css_tree_get_text(tree, nid, &textLen);
        if (text && textLen > 0 && lr.content_box.w > 1.0f) {
            MfCssTextCacheSlot *ts = [self _bakeParagraph:text
                                                   length:textLen
                                                 maxWidth:lr.content_box.w
                                                maxHeight:lr.content_box.h
                                               typography:&st->typo
                                         resolvedFontSize:lr.resolved_font_size];
            if (ts && ts->tex) {
                float tx = lr.content_box.x - ts->pad;
                float ty = lr.content_box.y - ts->pad;
                float contentH = ts->pt_h - ts->pad * 2.0f;
                if (st->typo.vertical_align == MF_CSS_VALIGN_MIDDLE && lr.content_box.h > contentH) {
                    ty += (lr.content_box.h - contentH) * 0.5f;
                } else if (st->typo.vertical_align == MF_CSS_VALIGN_BOTTOM && lr.content_box.h > contentH) {
                    ty += (lr.content_box.h - contentH);
                }

                BOOL selfClip = (st->overflow_x != MF_CSS_OVERFLOW_VISIBLE ||
                                 st->overflow_y != MF_CSS_OVERFLOW_VISIBLE ||
                                 st->clip_path.kind != MF_CSS_CLIP_NONE);
                simd_float4 z4 = simd_make_float4(0, 0, 0, 0);
                MfCssImageUniforms iu;
                iu.world_matrix = worldMat;
                iu.dest_rect    = simd_make_float4(tx, ty, ts->pt_w, ts->pt_h);
                if (selfClip) {
                    iu.box_rect = simd_make_float4(lr.padding_box.x, lr.padding_box.y,
                                                   lr.padding_box.w, lr.padding_box.h);
                    iu.radii    = simd_make_float4(lr.resolved_radius[0], lr.resolved_radius[1],
                                                   lr.resolved_radius[2], lr.resolved_radius[3]);
                } else {
                    iu.box_rect = iu.dest_rect;
                    iu.radii    = z4;
                }
                iu.uv_rect      = simd_make_float4(0.0f, 0.0f, 1.0f, 1.0f);
                iu.params       = simd_make_float4(lr.resolved_opacity, fmaxf(2.0f, st->corner_squircle), 0.0f, 0.0f);
                iu.clip_params  = simd_make_float4(st->clip_path.params[0], st->clip_path.params[1],
                                                   st->clip_path.params[2], st->clip_path.params[3]);
                iu.clip_meta    = simd_make_float4((float)st->clip_path.kind, st->clip_path.radius, 0, 0);
                iu.rclip_rect   = z4;
                iu.rclip_params = z4;
                if (!cmat->is_identity) {
                    iu.filter_matrix = mf_css_cmat_to_simd(cmat);
                    iu.filter_bias   = simd_make_float4(cmat->bias[0], cmat->bias[1], cmat->bias[2], 1.0f);
                } else {
                    iu.filter_bias   = z4;
                }
                [_gfx submitCssImage:&iu texture:ts->tex blendMode:blend overlay:inOverlay];
            }
        }

        /* 8. CSS Outline (drawn outside border-box with outline-offset) */
        if (st->outline.width > 0.01f && st->outline.style != MF_CSS_BORDER_NONE) {
            simd_float4 ocol = mf_css_col4(st->outline.color);
            if (ocol.w > 0.002f) {
                float exp = st->outline.offset + st->outline.width;
                MfCssBoxUniforms ou;
                mf_css_fill_box_common(&ou, worldMat, st, &lr, NULL);
                ou.rect = simd_make_float4(lr.border_box.x - exp, lr.border_box.y - exp,
                                           lr.border_box.w + exp * 2.0f, lr.border_box.h + exp * 2.0f);
                ou.radii = simd_make_float4(fmaxf(0.0f, lr.resolved_radius[0] + exp),
                                            fmaxf(0.0f, lr.resolved_radius[1] + exp),
                                            fmaxf(0.0f, lr.resolved_radius[2] + exp),
                                            fmaxf(0.0f, lr.resolved_radius[3] + exp));
                ou.bg_color = simd_make_float4(0, 0, 0, 0);
                ou.border_widths = simd_make_float4(st->outline.width, st->outline.width,
                                                    st->outline.width, st->outline.width);
                ou.border_styles = simd_make_float4((float)st->outline.style, (float)st->outline.style,
                                                    (float)st->outline.style, (float)st->outline.style);
                for (int s = 0; s < 4; s++) ou.border_colors[s] = ocol;
                [_gfx submitCssBox:&ou blendMode:0 overlay:inOverlay];
            }
        }
    }

    if (activeClipPushed) {
        if (activeClipRounded) [_gfx popRoundedClipRect];
        else                   [_gfx popClipRect];
    }
}

- (uint32_t)hitTestTree:(const MfCssTree *)tree at:(NSPoint)pt {
    if (!tree) return MF_CSS_INVALID;
    return mf_css_tree_hit_test(tree, (float)pt.x, (float)pt.y);
}

@end
