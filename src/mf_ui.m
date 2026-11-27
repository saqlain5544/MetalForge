#import "mf_ui.h"
#import "mf_math.h"
#import "mf_utf8.h"
#import "mf_audio.h"
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>
#include <ctype.h>
#include <math.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MF_UI_WIDGET_HASH_MASK    (MF_UI_WIDGET_HASH_SIZE - 1u)
#define MF_UI_HASH_EMPTY          ((int16_t)-1)
#define MF_CMD_MAX_MATCHES        128
#define MF_UI_MAX_CODE_EDITORS    8
#define MF_UI_CODE_LINE_CAP       2048
#define MF_UI_CODE_CLIP_CAP       4096
#define MF_UI_SVG_MAX_PTS         1024
#define MF_UI_SVG_MAX_SUBPATHS    64
#define MF_UI_SVG_MAX_STROKE_VTX  4096
#define MF_UI_SVG_MAX_INDICES     12288
#define MF_UI_VEC_MAX_VERTS       4096
#define MF_UI_CANVAS_MAX_VERTS    32768u
#define MF_UI_CANVAS_MAX_INDICES  65536u
#define MF_UI_CHART_MAX_PTS       512
#define MF_UI_FFT_MAX_N           512
#define MF_UI_FFT_MAX_BINS        (MF_UI_FFT_MAX_N / 2 + 1)
#define MF_UI_SPECTRUM_BANDS      64
#define MF_UI_MAX_SPECTRUMS       4

_Static_assert(sizeof(MfCanvasVert) == sizeof(MfVecVertex),
               "MfCanvasVert must match 32-byte MfVecVertex for zero-copy GPU submission");
_Static_assert(offsetof(MfCanvasVert, pos) == offsetof(MfVecVertex, pos),
               "MfCanvasVert.pos offset must match MfVecVertex.pos");
_Static_assert(offsetof(MfCanvasVert, edge_aa) == offsetof(MfVecVertex, edgeAA),
               "MfCanvasVert.edge_aa offset must match MfVecVertex.edgeAA");
_Static_assert(offsetof(MfCanvasVert, color) == offsetof(MfVecVertex, color),
               "MfCanvasVert.color offset must match MfVecVertex.color");

static inline float mf_ui_clamp01(float v) {
    return v < 0.0f ? 0.0f : (v > 1.0f ? 1.0f : v);
}

static inline void mf_ui_copy_str(char *dst, size_t cap, const char *src) {
    if (!dst || cap == 0) return;
    if (!src || !*src) {
        dst[0] = '\0';
        return;
    }
    size_t len = strnlen(src, cap - 1u);
    memcpy(dst, src, len);
    dst[len] = '\0';
}

static inline simd_float4 mf_c4_to_f4(MfColor4 c) {
    return simd_make_float4(c.r, c.g, c.b, c.a);
}

static inline MfColor4 mf_f4_to_c4(simd_float4 c) {
    return (MfColor4){ c.x, c.y, c.z, c.w };
}

static inline BOOL mf_ui_is_finite_f4(simd_float4 v) {
    return isfinite(v.x) && isfinite(v.y) && isfinite(v.z) && isfinite(v.w);
}

static BOOL mf_ui_guard_rect(simd_float4 r) {
    if (!mf_ui_is_finite_f4(r)) {
        mf_safety_record_fault(MF_FAULT_NAN_GUARD);
        return NO;
    }
    if (r.z <= 0.0f || r.w <= 0.0f) {
        mf_safety_record_fault(MF_FAULT_BOUNDS_GUARD);
        return NO;
    }
    return YES;
}

static simd_float4 mf_ui_pick_readable_ink(simd_float4 bg) {
    MfColor4 white = { 1.0f, 1.0f, 1.0f, 1.0f };
    MfColor4 ink   = { 0.05f, 0.06f, 0.08f, 1.0f };
    MfColor4 bgc   = mf_f4_to_c4(bg);
    float cw = mf_style_contrast_ratio(white, bgc);
    float cb = mf_style_contrast_ratio(ink, bgc);
    return (cw >= cb) ? simd_make_float4(1.0f, 1.0f, 1.0f, 1.0f)
                      : simd_make_float4(0.05f, 0.06f, 0.08f, 1.0f);
}

static MfTheme mf_ui_theme_from_spec(const MfThemeSpec *spec) {
    simd_float4 bg = mf_c4_to_f4(spec->bg);
    simd_float4 surf = mf_c4_to_f4(spec->surface);
    simd_float4 elev = mf_c4_to_f4(spec->elevated);
    simd_float4 acc = mf_c4_to_f4(spec->accent);
    float lum = 0.2126f * bg.x + 0.7152f * bg.y + 0.0722f * bg.z;
    bool isDark = (lum < 0.45f);
    return (MfTheme){
        .dark             = isDark,
        .bg               = bg,
        .surface          = surf,
        .surface_elevated = elev,
        .pill             = elev,
        .border           = mf_c4_to_f4(spec->border),
        .text_primary     = mf_c4_to_f4(spec->text_primary),
        .text_muted       = mf_c4_to_f4(spec->text_muted),
        .accent           = acc,
        .accent_soft      = simd_make_float4(acc.x, acc.y, acc.z, isDark ? 0.22f : 0.14f),
        .success          = mf_c4_to_f4(spec->success),
        .warning          = mf_c4_to_f4(spec->warning),
        .danger           = mf_c4_to_f4(spec->danger)
    };
}

MfBoxStyle mf_box_style_from_theme(const MfThemeSpec *spec) {
    MfBoxStyle out;
    if (!spec) {
        mf_safety_record_fault(MF_FAULT_NULL_GUARD);
        MfThemeSpec fallback = mf_style_preset(MF_STYLE_LIQUID_GLASS);
        spec = &fallback;
    }
    out.fill            = mf_c4_to_f4(spec->surface);
    out.secondary       = mf_c4_to_f4(spec->elevated);
    out.border          = mf_c4_to_f4(spec->border);
    out.shadow_color    = mf_c4_to_f4(spec->shadow);
    out.border_width    = spec->border_width;
    out.radius          = spec->radius_md;
    out.shadow_offset_x = spec->shadow_offset_x;
    out.shadow_offset_y = spec->shadow_offset_y;
    out.shadow_blur     = spec->shadow_blur;
    out.backdrop_blur   = spec->backdrop_blur;
    out.material        = (MfMaterialStyle)spec->material_style;
    out.hard_shadow     = spec->hard_shadow;
    out.gradient_v      = false;
    out.gradient_h      = false;
    return out;
}

typedef struct {
    uint64_t id;
    float    bandVal[MF_UI_SPECTRUM_BANDS];
    float    bandPeak[MF_UI_SPECTRUM_BANDS];
    uint32_t last_frame;
    bool     used;
} MfSpectrumSlot;

simd_float4 mf_ui_color_mix(simd_float4 a, simd_float4 b, float t) {
    if (t <= 0.0001f) return a;
    if (t >= 0.9999f) return b;
    MfColor4 ca = { a.x, a.y, a.z, a.w };
    MfColor4 cb = { b.x, b.y, b.z, b.w };
    MfColor4 res = mf_color_oklab_lerp(ca, cb, t);
    return simd_make_float4(res.r, res.g, res.b, res.a);
}

static inline BOOL ptInRect(NSPoint pt, simd_float4 r) {
    return pt.x >= r.x && pt.x <= r.x + r.z && pt.y >= r.y && pt.y <= r.y + r.w;
}

static inline simd_float4 mf_ui_rect_intersect(simd_float4 a, simd_float4 b) {
    float x0 = fmaxf(a.x, b.x);
    float y0 = fmaxf(a.y, b.y);
    float x1 = fminf(a.x + a.z, b.x + b.z);
    float y1 = fminf(a.y + a.w, b.y + b.w);
    if (x1 <= x0 || y1 <= y0) return simd_make_float4(x0, y0, 0.0f, 0.0f);
    return simd_make_float4(x0, y0, x1 - x0, y1 - y0);
}

static inline uint32_t mf_ui_hash_bucket(uint64_t key) {
    key ^= key >> 33;
    key *= 0xff51afd7ed558ccdULL;
    key ^= key >> 33;
    return (uint32_t)(key & (uint64_t)MF_UI_WIDGET_HASH_MASK);
}

static inline bool mf_ui_is_word_sep(unsigned char c) {
    return (c == ' ' || c == '-' || c == '_' || c == '/' || c == '.' || c == ':');
}

/* Case-insensitive substring/subsequence matcher (zero heap allocations) */
int mf_ui_fuzzy_match(const char *query, const char *candidate) {
    if (!query || !*query) return 1;
    if (!candidate || !*candidate) return 0;

    /* Skip leading whitespace in query */
    while (*query == ' ' || *query == '\t') query++;
    if (!*query) return 1;

    size_t qlen = strlen(query);
    size_t clen = strlen(candidate);
    if (qlen > clen) return 0;

    /* 1. Fast check for exact case-insensitive substring (highest relevance) */
    for (size_t i = 0; i + qlen <= clen; i++) {
        size_t j = 0;
        while (j < qlen &&
               tolower((unsigned char)query[j]) == tolower((unsigned char)candidate[i + j])) {
            j++;
        }
        if (j == qlen) {
            int score = 600;
            if (i == 0) score += 400; /* Exact prefix */
            else if (mf_ui_is_word_sep((unsigned char)candidate[i - 1])) score += 160;
            int posPenalty = (int)(i < 120 ? i : 120);
            score -= posPenalty;
            if (qlen == clen) score += 200; /* Exact full match */
            return score > 1 ? score : 2;
        }
    }

    /* 2. Ordered case-insensitive subsequence match with word-boundary & streak bonuses */
    size_t qi = 0;
    int score = 10;
    int streak = 0;
    for (size_t ci = 0; ci < clen && qi < qlen; ci++) {
        unsigned char qc = (unsigned char)tolower((unsigned char)query[qi]);
        unsigned char cc = (unsigned char)tolower((unsigned char)candidate[ci]);
        if (qc == cc) {
            qi++;
            streak++;
            score += 10 + streak * 6;
            if (ci == 0) {
                score += 24;
            } else {
                unsigned char prev = (unsigned char)candidate[ci - 1];
                if (mf_ui_is_word_sep(prev)) score += 20;
                else if (islower(prev) && isupper((unsigned char)candidate[ci])) score += 16;
            }
            if (ci < 24) score += (int)(24 - ci);
        } else {
            streak = 0;
        }
    }
    return (qi == qlen) ? score : 0;
}

MfTheme mf_theme_light(uint32_t accent_hex) {
    simd_float4 acc = mf_rgba(accent_hex, 1.0f);
    return (MfTheme){
        .dark             = false,
        .bg               = mf_rgba(0xF8FAFC, 1.0f),
        .surface          = mf_rgba(0xFFFFFF, 1.0f),
        .surface_elevated = mf_rgba(0xFFFFFF, 0.96f),
        .pill             = mf_rgba(0xF1F5F9, 1.0f),
        .border           = mf_rgba(0xE2E8F0, 1.0f),
        .text_primary     = mf_rgba(0x0F172A, 1.0f),
        .text_muted       = mf_rgba(0x64748B, 1.0f),
        .accent           = acc,
        .accent_soft      = simd_make_float4(acc.x, acc.y, acc.z, 0.14f),
        .success          = mf_rgba(0x10B981, 1.0f),
        .warning          = mf_rgba(0xF59E0B, 1.0f),
        .danger           = mf_rgba(0xEF4444, 1.0f)
    };
}

MfTheme mf_theme_dark(uint32_t accent_hex) {
    simd_float4 acc = mf_rgba(accent_hex, 1.0f);
    return (MfTheme){
        .dark             = true,
        .bg               = mf_rgba(0x090E1A, 1.0f),
        .surface          = mf_rgba(0x0F172A, 1.0f),
        .surface_elevated = mf_rgba(0x162036, 0.96f),
        .pill             = mf_rgba(0x1E293B, 1.0f),
        .border           = mf_rgba(0x283548, 1.0f),
        .text_primary     = mf_rgba(0xF1F5F9, 1.0f),
        .text_muted       = mf_rgba(0x94A3B8, 1.0f),
        .accent           = acc,
        .accent_soft      = simd_make_float4(acc.x, acc.y, acc.z, 0.20f),
        .success          = mf_rgba(0x34D399, 1.0f),
        .warning          = mf_rgba(0xFBBF24, 1.0f),
        .danger           = mf_rgba(0xF87171, 1.0f)
    };
}

typedef struct {
    uint64_t     id;
    MfScrollView sv;
    uint32_t     last_frame;
    bool         used;
} MfInternalScrollSlot;

typedef struct {
    uint64_t   id;
    MfSpring1D caret_x;
    MfSpring1D caret_y;
    float      blink_t;
    size_t     last_cursor_byte;
    float      max_seen_line_w;
    uint32_t   last_frame;
    bool       caret_inited;
    bool       used;
} MfCodeEditorSlot;

typedef struct {
    simd_float4 viewport;
    simd_float4 clipViewport;
    float       scrollX;
    float       scrollY;
    float       maxScrollX;
    float       maxScrollY;
    float       contentW;
    float       contentH;
    float       barAlpha;
    float       barHoverV;
    float       barHoverH;
    bool        draggingV;
    bool        draggingH;
    bool        usesRoundedClip;
} MfActiveScrollFrame;

void mf_ui_flex_measure_text(uint32_t node_id,
                             float avail_w,
                             float avail_h,
                             void *ctx,
                             float *out_w,
                             float *out_h) {
    (void)node_id;
    (void)avail_h;
    if (!out_w || !out_h) return;
    const MfFlexTextMeasureCtx *m = (const MfFlexTextMeasureCtx *)ctx;
    if (!m || !m->text || !*m->text) {
        *out_w = m ? (m->pad_x * 2.0f) : 0.0f;
        *out_h = m ? (m->pad_y * 2.0f) : 0.0f;
        return;
    }
    float sz = m->size > 1.0f ? m->size : 13.0f;
    float tw = 0.0f;
    if (m->gfx) {
        tw = [m->gfx measureTextWidth:m->text font:m->font size:sz bold:(m->bold ? YES : NO)];
    } else {
        tw = (float)strlen(m->text) * sz * 0.58f;
    }
    float lineH = ceilf(sz * 1.38f);
    float padX2 = fmaxf(0.0f, m->pad_x) * 2.0f;
    float padY2 = fmaxf(0.0f, m->pad_y) * 2.0f;
    float totalW = tw + padX2;
    if (avail_w > 0.0f && totalW > avail_w) {
        float innerAvail = fmaxf(sz, avail_w - padX2);
        float lines = ceilf(tw / innerAvail);
        if (lines < 1.0f) lines = 1.0f;
        *out_w = avail_w;
        *out_h = lines * lineH + padY2;
    } else {
        *out_w = ceilf(totalW);
        *out_h = lineH + padY2;
    }
}

/* Internal delegate helper for native NSMenu dropdowns */
@interface MFDropdownTarget : NSObject
@property (nonatomic, assign) int chosenIndex;
- (void)picked:(NSMenuItem *)item;
@end

@implementation MFDropdownTarget
- (void)picked:(NSMenuItem *)item { _chosenIndex = (int)item.tag; }
@end

typedef struct {
    MfDiagnostic diags[MF_TEXTBUF_MAX_DIAGNOSTICS];
    char         lineBuf[MF_UI_CODE_LINE_CAP];
    char         clipBuf[MF_UI_CODE_CLIP_CAP];
} MfUiCodeScratch;

typedef struct {
    MfSvgPoint        svgPts[MF_UI_SVG_MAX_PTS];
    MfSvgSubpath      svgSubpaths[MF_UI_SVG_MAX_SUBPATHS];
    MfSvgStrokeVertex svgStrokeVerts[MF_UI_SVG_MAX_STROKE_VTX];
    uint32_t          svgIndices[MF_UI_SVG_MAX_INDICES];
    MfVecVertex       vecVerts[MF_UI_VEC_MAX_VERTS];
    MfChartPoint      chartPts[MF_UI_CHART_MAX_PTS];
    simd_float2       chartScreenPts[MF_UI_CHART_MAX_PTS];
    float             fftSamples[MF_UI_FFT_MAX_N];
    float             fftMagLin[MF_UI_FFT_MAX_BINS];
    float             fftMagDb[MF_UI_FFT_MAX_BINS];
} MfUiVectorScratch;

@implementation MFUICtx {
    /* O(1) FNV-1a Open-Addressing Hash-Indexed Widget State Table (512 slots / 1024 buckets) */
    MfWidgetAnimState    _states[MF_UI_MAX_WIDGET_STATES];
    uint32_t             _stateLastFrame[MF_UI_MAX_WIDGET_STATES];
    int16_t              _stateHash[MF_UI_WIDGET_HASH_SIZE];
    int                  _stateCount;
    uint32_t             _uiFrameCounter;

    /* Internal scroll-view & code-editor pools (lazy scratch buffers allocated on first use) */
    MfInternalScrollSlot _scrollPool[MF_UI_MAX_SCROLL_STATES];
    MfCodeEditorSlot     _codePool[MF_UI_MAX_CODE_EDITORS];
    MfUiCodeScratch     *_codeScratch;
    MfActiveScrollFrame  _scrollStack[MF_MAX_CLIP_STACK];
    int                  _scrollDepth;
    int                  _scrollOverflow;
    float                _scrollThumbGrabOffset;

    /* Lazily allocated reusable 2-pass CSS Flexbox tree (0 B upfront until first flex call) */
    MfFlexTree *_flexTree;

    MfToast _toasts[MF_UI_MAX_TOASTS];

    float _dt;
    NSPoint _mouse;
    NSPoint _mouseDownPos;
    NSPoint _mouseUpPos;
    NSPoint _releaseDownPos;
    BOOL _mouseDown;
    BOOL _mouseJustPressed;
    BOOL _mouseJustReleased;
    BOOL _hadPressThisFrame;
    BOOL _hadReleaseThisFrame;
    BOOL _hasMouseDownPos;
    BOOL _releaseHasDownPos;
    BOOL _releaseHappenedBeforeNewPress;
    BOOL _dragConsumedRelease;
    BOOL _pressConsumed;
    BOOL _releaseConsumed;
    uint64_t _activeDragId;
    uint64_t _releasedDragId;
    uint64_t _pressedWidgetId;
    uint64_t _releasePressedWidgetId;
    uint64_t _focusedInputId;
    uint64_t _focusedCodeEditorId;
    NSEvent *_lastKeyEvent;
    MfPointerSample _pointerSamples[MF_MAX_POINTER_SAMPLES];
    uint32_t        _pointerSampleCount;

    float        _scrollDeltaX;
    float        _scrollDeltaY;
    NSPoint      _scrollPos;
    BOOL         _hasScrollEvent;
    BOOL         _scrollHasRichEvent;
    BOOL         _scrollIsPrecise;
    BOOL         _scrollGestureTouching;
    BOOL         _scrollGestureInMomentum;
    BOOL         _scrollGestureBegan;
    BOOL         _scrollGestureEnded;
    BOOL         _scrollMomentumEnded;
    double       _scrollLastEventTime;
    uint64_t     _activeScrollGestureWid;
    BOOL         _activeScrollSeenFrame;

    float        _magnifyDelta;
    NSPoint      _magnifyPos;
    BOOL         _hasMagnifyEvent;

    BOOL _needsAnim;
    BOOL _anyHover;
    MfCursorKind _desiredCursor;
    MfCursorKind _lastCursor;

    char _tooltipText[128];
    simd_float4 _tooltipAnchor;
    BOOL _hasTooltip;

    BOOL _overlayStack[8];
    int  _overlayDepth;
    BOOL _overlayActivePrev;
    BOOL _overlayActiveCur;
    int  _drawerDepth;
    int  _modalDepth;
    int  _cmdPaletteDepth;

    MfTheme _baseTheme;
    MfA11yTree _a11y;

    /* MetalForge v4.0 Any-Style Design Token Engine & Scoped Style Stack */
    MfStyleStack _styleStack;
    MfThemeSpec  _styleSpec;
    BOOL         _hasStyleSpec;
    BOOL         _styleHasSpecStack[MF_STYLE_STACK_MAX_DEPTH];
    MfTheme      _preStyleLegacyTheme;
    uint32_t     _frameBaseStyleDepth;
    BOOL         _frameBaseHasStyleSpec;

    /* Lazily allocated bounded SVG, Vector Mesh, Chart & FFT Scratch Buffers (0 B until first use) */
    MfUiVectorScratch *_vecScratch;
    MfSpectrumSlot     _spectrumPool[MF_UI_MAX_SPECTRUMS];

    /* Interactive Node-Graph drag & Bezier wire creation state */
    uint64_t _graphDragWid;
    int32_t  _graphDragNodeId;
    float    _graphDragOffX;
    float    _graphDragOffY;
    uint64_t _graphWireWid;
    int32_t  _graphWireFromPort;
    float    _graphCycleFlashT;
    float    _graphPhase;

    /* Native GPU Drawing Canvas scratch pool (lazily allocated on first canvas tessellation, freed in dealloc) */
    MfCanvasVert *_canvasVerts;
    uint32_t     *_canvasIndices;
    uint64_t      _canvasActiveWid;
    uint8_t       _canvasDragMode; /* 0=none, 1=draw, 2=erase, 3=pan */
    NSPoint       _canvasLastPanPt;
    NSPoint       _canvasLastSamplePt;
    float         _canvasLastPressure;
}

- (MfFlexTree *)_ensureFlexTree {
    if (!_flexTree) {
        _flexTree = (MfFlexTree *)calloc(1, sizeof(MfFlexTree));
        if (_flexTree) {
            mf_flex_init(_flexTree);
            mf_flex_set_backing_scale(_flexTree, _gfx ? _gfx.backingScale : 2.0f);
        }
    }
    return _flexTree;
}

- (BOOL)needsAnimation { return _needsAnim; }
- (MfA11yTree *)a11yTree { return &_a11y; }
- (MfFlexTree *)flexTree { return [self _ensureFlexTree]; }
- (float)scrollDeltaX { return _scrollDeltaX; }
- (float)scrollDeltaY { return _scrollDeltaY; }

- (size_t)scratchMemoryBytes {
    size_t total = 0;
    if (_codeScratch) total += sizeof(MfUiCodeScratch);
    if (_vecScratch)  total += sizeof(MfUiVectorScratch);
    if (_canvasVerts && _canvasIndices) {
        total += (size_t)MF_UI_CANVAS_MAX_VERTS * sizeof(MfCanvasVert) +
                 (size_t)MF_UI_CANVAS_MAX_INDICES * sizeof(uint32_t);
    }
    return total;
}

- (void)releaseScratchBuffers {
    free(_codeScratch);
    _codeScratch = NULL;
    free(_vecScratch);
    _vecScratch = NULL;
    free(_canvasVerts);
    _canvasVerts = NULL;
    free(_canvasIndices);
    _canvasIndices = NULL;
}

- (MfUiCodeScratch *)_ensureCodeScratch {
    if (!_codeScratch) {
        _codeScratch = (MfUiCodeScratch *)calloc(1, sizeof(MfUiCodeScratch));
    }
    return _codeScratch;
}

- (MfUiVectorScratch *)_ensureVecScratch {
    if (!_vecScratch) {
        _vecScratch = (MfUiVectorScratch *)calloc(1, sizeof(MfUiVectorScratch));
    }
    return _vecScratch;
}

- (BOOL)_ensureCanvasScratch {
    if (_canvasVerts && _canvasIndices) return YES;
    MfCanvasVert *v = (MfCanvasVert *)malloc((size_t)MF_UI_CANVAS_MAX_VERTS * sizeof(MfCanvasVert));
    uint32_t     *idx = (uint32_t *)malloc((size_t)MF_UI_CANVAS_MAX_INDICES * sizeof(uint32_t));
    if (!v || !idx) {
        free(v);
        free(idx);
        return NO;
    }
    _canvasVerts = v;
    _canvasIndices = idx;
    return YES;
}

- (void)setTheme:(MfTheme)theme {
    _baseTheme = theme;
    _theme = theme;
    _hasStyleSpec = NO;
}

- (instancetype)initWithMetalContext:(MFMetalContext *)gfx {
    if ((self = [super init])) {
        _gfx = gfx;
        _baseTheme = mf_theme_light(0x0284C7);
        _theme = _baseTheme;
        _preStyleLegacyTheme = _baseTheme;
        _styleSpec = mf_style_preset(MF_STYLE_LIQUID_GLASS);
        mf_style_stack_init(&_styleStack, &_styleSpec);
        _hasStyleSpec = NO;
        _styleHasSpecStack[0] = NO;
        _frameBaseStyleDepth = 1u;
        _frameBaseHasStyleSpec = NO;
        _graphDragNodeId = -1;
        _graphWireFromPort = -1;
        _soundEnabled = YES;
        _hapticsEnabled = YES;
        _fontScale = 1.0f;
        _stateCount = 0;
        _uiFrameCounter = 0;
        _scrollDepth = 0;
        _scrollOverflow = 0;
        _drawerDepth = 0;
        _modalDepth = 0;
        _cmdPaletteDepth = 0;
        _desiredCursor = MF_CURSOR_ARROW;
        _lastCursor = MF_CURSOR_ARROW;
        for (uint32_t i = 0; i < MF_UI_WIDGET_HASH_SIZE; i++) {
            _stateHash[i] = MF_UI_HASH_EMPTY;
        }
        _flexTree = NULL;
        mf_a11y_init(&_a11y);
        [self syncOsAccessibilityPrefs];
        gfx.view.a11yTree = &_a11y;
        _codeScratch = NULL;
        _vecScratch = NULL;
        _canvasVerts = NULL;
        _canvasIndices = NULL;
        _canvasActiveWid = 0;
        _canvasDragMode = 0;
        _canvasLastPressure = 1.0f;
    }
    return self;
}

- (void)dealloc {
    MFMetalContext *gfx = _gfx;
    if (gfx && gfx.view.a11yTree == &_a11y) {
        gfx.view.a11yTree = NULL;
    }
    free(_flexTree);
    _flexTree = NULL;
    [self releaseScratchBuffers];
}

- (BOOL)hitTestPoint:(NSPoint)pt rect:(simd_float4)r {
    if (_overlayActivePrev && !_overlayMode) return NO;
    if (_scrollDepth > 0) {
        simd_float4 clip = _scrollStack[_scrollDepth - 1].clipViewport;
        if (!ptInRect(pt, clip)) return NO;
    }
    return ptInRect(pt, r);
}

- (BOOL)hitTestRect:(simd_float4)r {
    return [self hitTestPoint:_mouse rect:r];
}

- (BOOL)isTapThisFrame {
    return (!_releaseHappenedBeforeNewPress) &&
           ((_hadPressThisFrame && _hadReleaseThisFrame) || (_mouseJustPressed && _mouseJustReleased));
}

- (void)trackPressForId:(uint64_t)wid rect:(simd_float4)r {
    if (_mouseJustPressed && !_pressConsumed && [self hitTestPoint:_mouseDownPos rect:r]) {
        _pressedWidgetId = wid;
    }
}

- (BOOL)clickReleased {
    return _mouseJustReleased && !_releaseConsumed && !_dragConsumedRelease;
}

- (BOOL)clickReleasedForId:(uint64_t)wid rect:(simd_float4)r {
    if (!_mouseJustReleased || _releaseConsumed || _dragConsumedRelease) return NO;

    uint64_t relPressedId = _releaseHappenedBeforeNewPress ? _releasePressedWidgetId : _pressedWidgetId;
    NSPoint  relDownPos   = _releaseHasDownPos ? _releaseDownPos : _mouseDownPos;
    BOOL     hasDown      = _releaseHasDownPos || _hasMouseDownPos;

    BOOL upInside   = [self hitTestPoint:_mouseUpPos rect:r];
    BOOL downInside = hasDown && [self hitTestPoint:relDownPos rect:r];

    /* Tolerate tiny <= 4pt finger lift micro-drift on same-frame trackpad tap-to-click */
    BOOL tapDriftHit = NO;
    if (!upInside && [self isTapThisFrame] && downInside) {
        double ddx = _mouseUpPos.x - relDownPos.x;
        double ddy = _mouseUpPos.y - relDownPos.y;
        if (ddx * ddx + ddy * ddy <= 16.0) {
            tapDriftHit = YES;
        }
    }
    if (!upInside && !tapDriftHit) return NO;

    BOOL matched = NO;
    if (relPressedId == wid) {
        matched = YES;
    } else if (relPressedId == 0) {
        matched = (!hasDown || downInside);
    }
    if (!matched) return NO;

    _releaseConsumed = YES;
    if (!_releaseHappenedBeforeNewPress) {
        _pressConsumed = YES;
    }
    _needsAnim = YES; /* Ensure follow-up frame reflects state mutations across earlier widgets */
    return YES;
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

- (void)pushOverlayMode {
    if (_overlayDepth < 8) {
        _overlayStack[_overlayDepth++] = _overlayMode;
    }
    _overlayMode = YES;
    _overlayActiveCur = YES;
}

- (void)popOverlayMode {
    if (_overlayDepth > 0) {
        _overlayMode = _overlayStack[--_overlayDepth];
    } else {
        _overlayMode = NO;
    }
}

- (void)syncOsAccessibilityPrefs {
    MfA11yPrefs p = mf_a11y_query_os_prefs();
    _reducedMotion = p.reduced_motion ? YES : NO;
    _highContrast  = p.high_contrast ? YES : NO;
    _a11y.prefs = p;
}

- (void)announce:(const char *)utf8 {
    mf_a11y_announce(utf8);
}

- (void)registerA11yId:(uint64_t)wid role:(MfA11yRole)role rect:(simd_float4)r
                 label:(const char *)lbl valueText:(const char *)vtxt
                   num:(float)num min:(float)minV max:(float)maxV
               checked:(BOOL)chk selected:(BOOL)sel {
    if (_a11y.count >= MF_A11Y_MAX_NODES) return;
    MfA11yNode n;
    n.id = wid;
    n.role = role;
    n.x = r.x; n.y = r.y; n.w = r.z; n.h = r.w;
    mf_ui_copy_str(n.label, sizeof(n.label), lbl);
    mf_ui_copy_str(n.value_text, sizeof(n.value_text), vtxt);
    n.help_text[0] = '\0';
    n.numeric_value = num;
    n.min_value = minV;
    n.max_value = maxV;
    n.focusable = (role != MF_A11Y_STATIC_TEXT && role != MF_A11Y_GROUP && role != MF_A11Y_PROGRESS);
    n.disabled = false;
    n.checked = chk ? true : false;
    n.selected = sel ? true : false;
    mf_a11y_push_node(&_a11y, &n);
}

- (void)drawFocusRingForId:(uint64_t)wid rect:(simd_float4)r radius:(float)rad {
    if (!_a11y.keyboard_nav_active || _a11y.focused_id != wid) return;
    float pad = _highContrast ? 3.5f : 2.5f;
    float bw  = _highContrast ? 2.8f : 2.0f;
    simd_float4 fr = simd_make_float4(r.x - pad, r.y - pad, r.z + pad * 2.0f, r.w + pad * 2.0f);
    simd_float4 ringCol = _highContrast
        ? (_theme.dark ? mf_rgba(0xFACC15, 1.0f) : mf_rgba(0x0369A1, 1.0f))
        : simd_make_float4(_theme.accent.x, _theme.accent.y, _theme.accent.z, 0.92f);
    [_gfx drawRoundedRect:fr fill:simd_make_float4(0) border:ringCol
                   radius:(rad + pad) borderWidth:bw clip:mf_no_clip() overlay:_overlayMode];
}

- (float)scaledFont:(float)basePt {
    float sc = _fontScale > 0.5f ? fminf(_fontScale, 1.6f) : 1.0f;
    if (_hasStyleSpec && isfinite(_styleSpec.font_scale) && _styleSpec.font_scale > 0.5f) {
        sc *= fminf(1.5f, _styleSpec.font_scale);
    }
    return basePt * sc;
}

- (float)borderW:(float)baseW {
    return _highContrast ? fmaxf(1.5f, baseW * 1.5f) : baseW;
}

/* =========================================================================
 * O(1) FNV-1a Open-Addressing Hash Table (512 slots / 1024 buckets, 0 malloc)
 * Uses tombstone-free Knuth Algorithm R backward-shift deletion on LRU eviction.
 * ========================================================================= */
- (void)_stateHashDelete:(uint64_t)key slot:(int16_t)slot {
    uint32_t pos = mf_ui_hash_bucket(key);
    for (uint32_t probe = 0; probe < MF_UI_WIDGET_HASH_SIZE; probe++) {
        int16_t cur = _stateHash[pos];
        if (cur == MF_UI_HASH_EMPTY) return;
        if (cur == slot) break;
        pos = (pos + 1u) & MF_UI_WIDGET_HASH_MASK;
    }
    if (_stateHash[pos] != slot) return;

    uint32_t hole = pos;
    uint32_t curPos = (hole + 1u) & MF_UI_WIDGET_HASH_MASK;
    while (_stateHash[curPos] != MF_UI_HASH_EMPTY) {
        int16_t curSlot = _stateHash[curPos];
        uint32_t ideal = mf_ui_hash_bucket(_states[curSlot].id);
        uint32_t distCur  = (curPos - ideal) & MF_UI_WIDGET_HASH_MASK;
        uint32_t distHole = (hole   - ideal) & MF_UI_WIDGET_HASH_MASK;
        if (distHole < distCur) {
            _stateHash[hole] = curSlot;
            hole = curPos;
        }
        curPos = (curPos + 1u) & MF_UI_WIDGET_HASH_MASK;
    }
    _stateHash[hole] = MF_UI_HASH_EMPTY;
}

- (void)_stateHashInsert:(uint64_t)key slot:(int16_t)slot {
    uint32_t pos = mf_ui_hash_bucket(key);
    while (_stateHash[pos] != MF_UI_HASH_EMPTY) {
        pos = (pos + 1u) & MF_UI_WIDGET_HASH_MASK;
    }
    _stateHash[pos] = slot;
}

- (MfWidgetAnimState *)stateForHash:(uint64_t)h initVal:(float)initVal {
    /* O(1) open-addressing lookup */
    uint32_t pos = mf_ui_hash_bucket(h);
    while (_stateHash[pos] != MF_UI_HASH_EMPTY) {
        int16_t slot = _stateHash[pos];
        if (_states[slot].used && _states[slot].id == h) {
            _stateLastFrame[slot] = _uiFrameCounter;
            return &_states[slot];
        }
        pos = (pos + 1u) & MF_UI_WIDGET_HASH_MASK;
    }

    int slot = -1;
    if (_stateCount < MF_UI_MAX_WIDGET_STATES) {
        slot = _stateCount++;
        _stateHash[pos] = (int16_t)slot;
    } else {
        /* Graceful LRU fallback when all 512 widget slots are occupied */
        int victim = 0;
        uint32_t oldest = _stateLastFrame[0];
        for (int i = 1; i < MF_UI_MAX_WIDGET_STATES; i++) {
            if (_stateLastFrame[i] < oldest) {
                oldest = _stateLastFrame[i];
                victim = i;
            }
        }
        [self _stateHashDelete:_states[victim].id slot:(int16_t)victim];
        slot = victim;
        [self _stateHashInsert:h slot:(int16_t)slot];
    }

    _states[slot] = (MfWidgetAnimState){
        .id = h, .value = initVal, .vel = 0.0f,
        .hover_t = 0.0f, .press_t = 0.0f, .used = true
    };
    _stateLastFrame[slot] = _uiFrameCounter;
    return &_states[slot];
}

- (MfWidgetAnimState *)stateForId:(const char *)str initVal:(float)initVal {
    const char *s = str ? str : "";
    uint64_t h = mf_fnv1a(s, strlen(s), 0);
    return [self stateForHash:h initVal:initVal];
}

- (MfScrollView *)_internalScrollViewForHash:(uint64_t)h
                                   viewportW:(float)vw
                                   viewportH:(float)vh
                                    contentW:(float)cw
                                    contentH:(float)ch {
    int empty = -1;
    int oldestIdx = 0;
    uint32_t oldestFrame = UINT32_MAX;
    for (int i = 0; i < MF_UI_MAX_SCROLL_STATES; i++) {
        if (_scrollPool[i].used && _scrollPool[i].id == h) {
            _scrollPool[i].last_frame = _uiFrameCounter;
            return &_scrollPool[i].sv;
        }
        if (!_scrollPool[i].used && empty < 0) empty = i;
        if (_scrollPool[i].used && _scrollPool[i].last_frame < oldestFrame) {
            oldestFrame = _scrollPool[i].last_frame;
            oldestIdx = i;
        }
    }
    int slot = empty >= 0 ? empty : oldestIdx;
    _scrollPool[slot].id = h;
    _scrollPool[slot].used = true;
    _scrollPool[slot].last_frame = _uiFrameCounter;
    mf_scroll_view_init(&_scrollPool[slot].sv, vw, vh, cw, ch);
    return &_scrollPool[slot].sv;
}

- (void)beginFrameWithDt:(float)dt {
    _uiFrameCounter++;
    _dt = dt > 0.0f ? (dt < 0.1f ? dt : 0.1f) : (1.0f / 60.0f);
    _needsAnim = NO;
    _anyHover = NO;
    _desiredCursor = MF_CURSOR_ARROW;
    _hasTooltip = NO;
    _overlayMode = NO;
    _overlayDepth = 0;
    _scrollDepth = 0;
    _scrollOverflow = 0;
    _drawerDepth = 0;
    _modalDepth = 0;
    _cmdPaletteDepth = 0;
    _overlayActivePrev = _overlayActiveCur;
    _overlayActiveCur = NO;
    _activeScrollSeenFrame = NO;
    if (_scrollGestureTouching && _scrollLastEventTime > 0.0 &&
        (CACurrentMediaTime() - _scrollLastEventTime) > 0.35) {
        /* Safety valve if macOS dropped NSEventPhaseEnded (e.g., Space switch / app switch) */
        _scrollGestureTouching = NO;
        _scrollGestureEnded = YES;
    }
    _frameBaseStyleDepth = mf_style_stack_depth(&_styleStack);
    if (_frameBaseStyleDepth == 0u) {
        mf_style_stack_init(&_styleStack, &_styleSpec);
        _frameBaseStyleDepth = 1u;
    }
    _frameBaseHasStyleSpec = _hasStyleSpec;
    _graphPhase += _dt;
    if (_graphCycleFlashT > 0.0f) {
        _graphCycleFlashT = fmaxf(0.0f, _graphCycleFlashT - _dt);
        if (_graphCycleFlashT > 0.0f) _needsAnim = YES;
    }
    mf_a11y_begin_frame(&_a11y);
    _a11y.prefs.reduced_motion = _reducedMotion ? true : false;
    _a11y.prefs.high_contrast  = _highContrast ? true : false;
    _a11y.prefs.font_scale     = _fontScale;

    /* Start from active theme spec or legacy base theme each frame */
    if (_hasStyleSpec) {
        _theme = mf_ui_theme_from_spec(&_styleSpec);
    } else {
        _theme = _baseTheme;
    }
    if (_highContrast && (!_hasStyleSpec || _styleSpec.preset_id != MF_STYLE_HIGH_CONTRAST_AAA)) {
        _theme.border = _theme.dark ? mf_rgba(0x64748B, 1.0f) : mf_rgba(0x334155, 1.0f);
        _theme.text_muted = _theme.dark ? mf_rgba(0xCBD5E1, 1.0f) : mf_rgba(0x334155, 1.0f);
    }
    _gfx.clearColor = _theme.bg;

    /* Advance toasts */
    for (int i = 0; i < MF_UI_MAX_TOASTS; i++) {
        MfToast *t = &_toasts[i];
        if (!t->active) continue;
        t->age += _dt;
        float targetSlide = (t->age < t->duration - 0.25f) ? 1.0f : 0.0f;
        if (_reducedMotion) {
            t->slide.x = targetSlide; t->slide.v = 0.0f;
        } else {
            mf_spring_step(&t->slide, targetSlide, mf_spring_snappy(), _dt);
        }
        if (t->age >= t->duration) {
            t->active = false;
        } else {
            _needsAnim = YES;
        }
    }
}

- (void)endFrame {
    /* Crash-proof end-of-frame unwinding of all unbalanced scopes */
    while (_scrollOverflow > 0) {
        _scrollOverflow--;
        mf_safety_record_fault(MF_FAULT_UNBALANCED_SCOPE);
    }
    while (_scrollDepth > 0) {
        MfActiveScrollFrame f = _scrollStack[--_scrollDepth];
        if (f.usesRoundedClip) [_gfx popRoundedClipRect];
        else [_gfx popClipRect];
        mf_safety_record_fault(MF_FAULT_UNBALANCED_SCOPE);
    }
    while (_cmdPaletteDepth > 0) {
        _cmdPaletteDepth--;
        [self popOverlayMode];
        mf_safety_record_fault(MF_FAULT_UNBALANCED_SCOPE);
    }
    while (_modalDepth > 0) {
        _modalDepth--;
        [self popOverlayMode];
        mf_safety_record_fault(MF_FAULT_UNBALANCED_SCOPE);
    }
    while (_drawerDepth > 0) {
        _drawerDepth--;
        [self popOverlayMode];
        mf_safety_record_fault(MF_FAULT_UNBALANCED_SCOPE);
    }
    while (_overlayDepth > 0) {
        [self popOverlayMode];
        mf_safety_record_fault(MF_FAULT_UNBALANCED_SCOPE);
    }
    uint32_t curStyleDepth = mf_style_stack_depth(&_styleStack);
    if (curStyleDepth > _frameBaseStyleDepth) {
        while (mf_style_stack_depth(&_styleStack) > _frameBaseStyleDepth) {
            mf_style_stack_pop(&_styleStack);
            mf_safety_record_fault(MF_FAULT_UNBALANCED_SCOPE);
        }
        _styleSpec = mf_style_stack_current(&_styleStack);
        _hasStyleSpec = _frameBaseHasStyleSpec;
        if (_hasStyleSpec) {
            _theme = mf_ui_theme_from_spec(&_styleSpec);
        } else {
            _theme = _baseTheme;
        }
    }

    [self drawToasts];
    [self drawActiveTooltip];

    MfCursorKind want = _desiredCursor;
    if (want == MF_CURSOR_ARROW && _anyHover) {
        want = MF_CURSOR_POINTING_HAND;
    }
    if (_gfx.view.window && want != _lastCursor) {
        _lastCursor = want;
        mf_cursor_set(want);
    }

    _mouseJustPressed = NO;
    _mouseJustReleased = NO;
    _hadPressThisFrame = NO;
    _hadReleaseThisFrame = NO;
    _releaseHappenedBeforeNewPress = NO;
    _dragConsumedRelease = NO;
    _pressConsumed = NO;
    _releaseConsumed = NO;
    _releasedDragId = 0;
    _releasePressedWidgetId = 0;
    _releaseHasDownPos = NO;
    if (!_mouseDown) {
        _activeDragId = 0;
        _pressedWidgetId = 0;
        _hasMouseDownPos = NO;
    }
    _pointerSampleCount = 0;
    _scrollDeltaX = 0.0f;
    _scrollDeltaY = 0.0f;
    _hasScrollEvent = NO;
    BOOL clearScrollLatch = _scrollMomentumEnded || !_activeScrollSeenFrame ||
        (!_scrollGestureTouching && !_scrollGestureInMomentum && !_scrollGestureEnded &&
         _scrollLastEventTime > 0.0 && (CACurrentMediaTime() - _scrollLastEventTime) > 0.15);
    _scrollGestureBegan = NO;
    _scrollGestureEnded = NO;
    _scrollMomentumEnded = NO;
    if (clearScrollLatch) {
        _activeScrollGestureWid = 0;
    }
    _magnifyDelta = 0.0f;
    _hasMagnifyEvent = NO;
    _lastKeyEvent = nil;
}

- (void)onMouseDownAt:(NSPoint)pt {
    float p = (_gfx && _gfx.lastPointerPressure > 0.0f) ? _gfx.lastPointerPressure : 1.0f;
    [self onMouseDownAt:pt pressure:p];
}

- (void)onMouseDownAt:(NSPoint)pt pressure:(float)pressure {
    _mouse = pt;
    if (_mouseJustReleased) {
        /* Preserve pending release snapshot when a new press arrives in the same frame */
        _releaseHappenedBeforeNewPress = YES;
    } else {
        _dragConsumedRelease = NO;
        _releasedDragId = 0;
    }
    _mouseDownPos = pt;
    _hasMouseDownPos = YES;
    _mouseDown = YES;
    _mouseJustPressed = YES;
    _hadPressThisFrame = YES;
    _activeDragId = 0;
    _pressedWidgetId = 0;
    _a11y.keyboard_nav_active = false;
    float p = (isfinite(pressure) && pressure > 0.0f) ? pressure : 1.0f;
    [self _recordPointerSampleX:(float)pt.x y:(float)pt.y pressure:p kind:1];
}

- (void)onMouseDraggedAt:(NSPoint)pt {
    float p = (_gfx && _gfx.lastPointerPressure > 0.0f) ? _gfx.lastPointerPressure : 1.0f;
    [self onMouseDraggedAt:pt pressure:p];
}

- (void)onMouseDraggedAt:(NSPoint)pt pressure:(float)pressure {
    _mouse = pt;
    float p = (isfinite(pressure) && pressure > 0.0f) ? pressure : 1.0f;
    [self _recordPointerSampleX:(float)pt.x y:(float)pt.y pressure:p kind:2];
}

- (void)onMouseUpAt:(NSPoint)pt {
    _mouse = pt;
    _mouseUpPos = pt;
    _releaseDownPos = _mouseDownPos;
    _releaseHasDownPos = _hasMouseDownPos;
    _releasePressedWidgetId = _pressedWidgetId;
    _releaseHappenedBeforeNewPress = NO;
    _releasedDragId = _activeDragId;
    _dragConsumedRelease = (_activeDragId != 0);
    _activeDragId = 0;
    _mouseDown = NO;
    _mouseJustReleased = YES;
    _hadReleaseThisFrame = YES;
    float p = (_gfx && _gfx.lastPointerPressure > 0.0f) ? _gfx.lastPointerPressure : 0.0f;
    [self _recordPointerSampleX:(float)pt.x y:(float)pt.y pressure:p kind:3];
}

- (void)onMouseMovedAt:(NSPoint)pt {
    _mouse = pt;
    [self _recordPointerSampleX:(float)pt.x y:(float)pt.y pressure:0.0f kind:0];
}

- (void)onScrollDeltaY:(CGFloat)deltaY at:(NSPoint)pt {
    [self onScrollDeltaX:0.0 deltaY:deltaY at:pt];
}

- (void)onScrollDeltaX:(CGFloat)deltaX deltaY:(CGFloat)deltaY at:(NSPoint)pt {
    _mouse = pt;
    _scrollPos = pt;
    float dx = isfinite((float)deltaX) ? (float)deltaX : 0.0f;
    float dy = isfinite((float)deltaY) ? (float)deltaY : 0.0f;
    _scrollDeltaX += dx;
    _scrollDeltaY += dy;
    _hasScrollEvent = YES;
    _scrollHasRichEvent = NO;
    _scrollIsPrecise = NO;
    _scrollGestureTouching = NO;
    _scrollGestureInMomentum = NO;
    _scrollGestureBegan = NO;
    _scrollGestureEnded = NO;
    _scrollMomentumEnded = NO;
    _activeScrollGestureWid = 0;
    _scrollLastEventTime = CACurrentMediaTime();
}

- (void)onScrollDeltaX:(CGFloat)deltaX
                deltaY:(CGFloat)deltaY
               precise:(BOOL)precise
                 phase:(NSEventPhase)phase
         momentumPhase:(NSEventPhase)momentumPhase
                    at:(NSPoint)pt {
    _mouse = pt;
    _scrollPos = pt;
    _hasScrollEvent = YES;
    _scrollHasRichEvent = YES;
    _scrollLastEventTime = CACurrentMediaTime();

    float dx = isfinite((float)deltaX) ? (float)deltaX : 0.0f;
    float dy = isfinite((float)deltaY) ? (float)deltaY : 0.0f;

    if (phase == NSEventPhaseMayBegin || phase == NSEventPhaseBegan) {
        /* Fingers touched trackpad: arrest any prior momentum & re-latch under cursor */
        _scrollDeltaX = 0.0f;
        _scrollDeltaY = 0.0f;
        _scrollIsPrecise = YES;
        _scrollGestureTouching = YES;
        _scrollGestureInMomentum = NO;
        _scrollGestureBegan = YES;
        _scrollGestureEnded = NO;
        _scrollMomentumEnded = NO;
        _activeScrollGestureWid = 0;
    } else if (phase == NSEventPhaseChanged || phase == NSEventPhaseStationary) {
        _scrollIsPrecise = YES;
        _scrollGestureTouching = YES;
        _scrollGestureInMomentum = NO;
    } else if (phase == NSEventPhaseEnded || phase == NSEventPhaseCancelled) {
        _scrollIsPrecise = YES;
        _scrollGestureTouching = NO;
        _scrollGestureEnded = YES;
    } else if (momentumPhase == NSEventPhaseBegan || momentumPhase == NSEventPhaseChanged) {
        _scrollIsPrecise = YES;
        _scrollGestureTouching = NO;
        _scrollGestureInMomentum = YES;
    } else if (momentumPhase == NSEventPhaseEnded || momentumPhase == NSEventPhaseCancelled) {
        _scrollIsPrecise = YES;
        _scrollGestureTouching = NO;
        _scrollGestureInMomentum = NO;
        _scrollMomentumEnded = YES;
    } else {
        /* Discrete notched mouse wheel OR phaseless smooth-scroll mouse */
        _scrollIsPrecise = precise;
        _scrollGestureTouching = NO;
        _scrollGestureInMomentum = NO;
        _scrollGestureBegan = NO;
        _scrollGestureEnded = NO;
        _scrollMomentumEnded = NO;
        _activeScrollGestureWid = 0;
    }

    _scrollDeltaX += dx;
    _scrollDeltaY += dy;
}

- (void)onScrollEvent:(NSEvent *)event at:(NSPoint)pt {
    if (!event) return;
    BOOL precise = event.hasPreciseScrollingDeltas ? YES : NO;
    CGFloat dx = event.scrollingDeltaX;
    CGFloat dy = event.scrollingDeltaY;
    /* Fallback for mouse drivers that don't auto-swap Shift+wheel into scrollingDeltaX */
    if (!precise && (event.modifierFlags & NSEventModifierFlagShift) && dx == 0.0 && dy != 0.0) {
        dx = dy;
        dy = 0.0;
    }
    [self onScrollDeltaX:dx
                  deltaY:dy
                 precise:precise
                   phase:event.phase
           momentumPhase:event.momentumPhase
                      at:pt];
}

- (void)onMagnify:(CGFloat)magnification at:(NSPoint)pt {
    _mouse = pt;
    _magnifyPos = pt;
    float m = isfinite((float)magnification) ? (float)magnification : 0.0f;
    _magnifyDelta += m;
    _hasMagnifyEvent = YES;
}

- (void)onKeyDown:(NSEvent *)event {
    if (!event) return;
    _lastKeyEvent = event;
    uint16_t kc = event.keyCode;
    NSEventModifierFlags mods = event.modifierFlags;
    if (kc == 48) { /* Tab / Shift+Tab keyboard accessibility traversal (unless Code Editor owns focus) */
        if (_focusedInputId != 0 && _focusedInputId == _focusedCodeEditorId) {
            _needsAnim = YES;
            return;
        }
        _focusedInputId = 0;
        _focusedCodeEditorId = 0;
        uint64_t nid = (mods & NSEventModifierFlagShift) ? mf_a11y_focus_prev(&_a11y) : mf_a11y_focus_next(&_a11y);
        int idx = mf_a11y_find_by_id(&_a11y, nid);
        if (idx >= 0 && _a11y.prefs.voiceover_enabled) mf_a11y_announce(_a11y.nodes[idx].label);
        _needsAnim = YES;
        return;
    }
    if (_focusedInputId == 0) {
        if (kc == 49 || kc == 36) { /* Space / Return activates focused widget */
            mf_a11y_trigger_focused(&_a11y);
            _needsAnim = YES;
        } else if (kc == 123) { /* Left Arrow */
            mf_a11y_step_focused(&_a11y, -1);
            _needsAnim = YES;
        } else if (kc == 124) { /* Right Arrow */
            mf_a11y_step_focused(&_a11y, 1);
            _needsAnim = YES;
        } else if (kc == 53) { /* Escape clears focus ring */
            mf_a11y_clear_focus(&_a11y);
            _needsAnim = YES;
        }
    }
}

/* =========================================================================
 * 1. Button (Primary, Secondary, Ghost, Danger, Pill) with Spring Hover/Press
 * ========================================================================= */
- (BOOL)button:(const char *)label rect:(simd_float4)r variant:(MfButtonVariant)var {
    MfWidgetAnimState *st = [self stateForId:label initVal:0.0f];
    [self registerA11yId:st->id role:MF_A11Y_BUTTON rect:r label:label valueText:NULL
                     num:0 min:0 max:0 checked:NO selected:NO];
    [self trackPressForId:st->id rect:r];
    BOOL hov = [self hitTestRect:r];
    if (hov) _anyHover = YES;
    BOOL pressed = hov && _mouseDown && (_pressedWidgetId == st->id);
    BOOL kbdAct  = mf_a11y_consume_activation(&_a11y, st->id);
    BOOL clicked = [self clickReleasedForId:st->id rect:r] || kbdAct;

    float prevH = st->hover_t, prevP = st->press_t;
    if (_reducedMotion) {
        st->hover_t = hov ? 1.0f : 0.0f; st->vel = 0.0f;
        st->press_t = pressed ? 1.0f : 0.0f;
    } else {
        mf_spring_critical_step(&st->hover_t, &st->vel, hov ? 1.0f : 0.0f, 26.0f, _dt);
        st->press_t += ((pressed ? 1.0f : 0.0f) - st->press_t) * fminf(1.0f, _dt * 30.0f);
        if (clicked && [self isTapThisFrame]) {
            st->press_t = fmaxf(st->press_t, 0.72f);
            _needsAnim = YES;
        }
    }
    if (kbdAct) _needsAnim = YES;
    if (fabsf(st->hover_t - prevH) > 0.002f || fabsf(st->press_t - prevP) > 0.002f) _needsAnim = YES;

    float shrink = _reducedMotion ? 0.0f : (st->press_t * 1.2f);
    simd_float4 dr = simd_make_float4(r.x + shrink, r.y + shrink, r.z - shrink * 2.0f, r.w - shrink * 2.0f);

    simd_float4 fill = _theme.surface;
    simd_float4 sec  = fill;
    simd_float4 bord = _theme.border;
    simd_float4 txt  = _theme.text_primary;
    MfMaterialMode mode = MF_MAT_FLAT;
    float rad = (var == MF_BTN_PILL) ? dr.w * 0.5f : (_hasStyleSpec ? fminf(dr.w * 0.5f, _styleSpec.radius_md) : 8.0f);
    float bw  = (var == MF_BTN_GHOST ? 0.0f : [self borderW:(_hasStyleSpec ? _styleSpec.border_width : 1.0f)]);

    if (var == MF_BTN_PRIMARY) {
        simd_float4 hoverAcc = simd_make_float4(fminf(1.0f, _theme.accent.x * 1.12f),
                                                fminf(1.0f, _theme.accent.y * 1.12f),
                                                fminf(1.0f, _theme.accent.z * 1.12f), 1.0f);
        fill = mf_ui_color_mix(_theme.accent, hoverAcc, st->hover_t);
        sec  = simd_make_float4(fill.x * 0.86f, fill.y * 0.86f, fill.z * 0.86f, 1.0f);
        bord = _hasStyleSpec ? mf_c4_to_f4(_styleSpec.border) : simd_make_float4(1, 1, 1, _highContrast ? 0.45f : 0.14f);
        txt  = _hasStyleSpec ? mf_ui_pick_readable_ink(fill) : mf_rgba(0xFFFFFF, 1.0f);
        if (_hasStyleSpec && (_styleSpec.material_style == MF_MATERIAL_BEVEL || _styleSpec.material_style == MF_MATERIAL_ALUMINUM)) {
            mode = MF_MAT_BEVEL_KEY;
        } else if (_hasStyleSpec && _styleSpec.hard_shadow) {
            mode = MF_MAT_FLAT;
        } else {
            mode = MF_MAT_GRADIENT_V;
        }
    } else if (var == MF_BTN_DANGER) {
        fill = mf_ui_color_mix(_theme.danger, mf_rgba(0xDC2626, 1.0f), st->hover_t);
        sec  = fill;
        bord = _hasStyleSpec && _styleSpec.hard_shadow ? mf_c4_to_f4(_styleSpec.border) : simd_make_float4(0);
        txt  = _hasStyleSpec ? mf_ui_pick_readable_ink(fill) : mf_rgba(0xFFFFFF, 1.0f);
    } else if (var == MF_BTN_GHOST) {
        fill = simd_make_float4(_theme.pill.x, _theme.pill.y, _theme.pill.z, st->hover_t * 0.9f);
        bord = simd_make_float4(0);
    } else {
        fill = mf_ui_color_mix(_theme.surface, _theme.pill, st->hover_t);
        bord = mf_ui_color_mix(_theme.border, _theme.accent, st->hover_t * 0.65f);
        if (_hasStyleSpec) {
            if (_styleSpec.material_style == MF_MATERIAL_BEVEL || _styleSpec.material_style == MF_MATERIAL_ALUMINUM) {
                mode = MF_MAT_BEVEL_KEY;
            } else if (_styleSpec.material_style == MF_MATERIAL_GLASS || _styleSpec.material_style == MF_MATERIAL_BACKDROP_BLUR) {
                mode = MF_MAT_GLASS;
            }
        }
    }

    if (_hasStyleSpec && _styleSpec.hard_shadow && var != MF_BTN_GHOST && _styleSpec.shadow.a > 0.001f) {
        float pressFade = 1.0f - st->press_t * 0.7f;
        float ox = fmaxf(2.0f, _styleSpec.shadow_offset_x * 0.75f) * pressFade;
        float oy = fmaxf(2.0f, _styleSpec.shadow_offset_y * 0.75f) * pressFade;
        [_gfx drawRoundedRect:simd_make_float4(dr.x + ox, dr.y + oy, dr.z, dr.w)
                         fill:mf_c4_to_f4(_styleSpec.shadow) border:simd_make_float4(0)
                       radius:rad borderWidth:0.0f clip:mf_no_clip() overlay:_overlayMode];
    }

    MfRectStyle rs = { .fill = fill, .secondary = sec, .border = bord,
                       .radius = rad, .border_width = bw,
                       .softness = 0.85f, .mode = mode, .extra = simd_make_float4(0) };
    [_gfx drawRect:dr style:rs clip:mf_no_clip() overlay:_overlayMode];
    [_gfx drawText:label x:(dr.x + dr.z * 0.5f) y:(dr.y + dr.w * 0.5f) align:MF_ALIGN_CENTER
              font:MF_FONT_SANS size:[self scaledFont:12.5f] bold:YES color:txt alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];
    [self drawFocusRingForId:st->id rect:dr radius:rad];

    if (clicked) {
        if (_soundEnabled) mf_audio_play(MF_SFX_UI_TICK, 1.0f, 0.0f);
        if (_hapticsEnabled) mf_haptic_perform(MF_HAPTIC_GENERIC);
    }
    return clicked;
}

/* =========================================================================
 * 2. macOS-Style Spring Toggle Switch (VoiceOver + Keyboard Accessible)
 * ========================================================================= */
- (BOOL)toggle:(const char *)label id:(const char *)wid rect:(simd_float4)r value:(BOOL *)val {
    BOOL cur = val ? *val : NO;
    MfWidgetAnimState *st = [self stateForId:wid initVal:(cur ? 1.0f : 0.0f)];
    [self registerA11yId:st->id role:MF_A11Y_TOGGLE rect:r label:label valueText:(cur ? "On" : "Off")
                     num:(cur ? 1.0f : 0.0f) min:0 max:1 checked:cur selected:NO];
    [self trackPressForId:st->id rect:r];
    BOOL hov = [self hitTestRect:r];
    if (hov) _anyHover = YES;

    BOOL changed = NO;
    if (([self clickReleasedForId:st->id rect:r] || mf_a11y_consume_activation(&_a11y, st->id)) && val) {
        *val = !(*val);
        cur = *val;
        changed = YES;
        _needsAnim = YES;
        if (_soundEnabled) mf_audio_play(cur ? MF_SFX_TOGGLE_ON : MF_SFX_TOGGLE_OFF, 1.0f, 0.0f);
        if (_hapticsEnabled) mf_haptic_perform(MF_HAPTIC_ALIGNMENT);
    }

    float prev = st->value;
    if (_reducedMotion) { st->value = cur ? 1.0f : 0.0f; st->vel = 0.0f; }
    else mf_spring_critical_step(&st->value, &st->vel, cur ? 1.0f : 0.0f, 28.0f, _dt);
    if (fabsf(st->value - prev) > 0.001f || fabsf(st->vel) > 0.01f) _needsAnim = YES;
    float t = mf_ui_clamp01(st->value);

    if (label && *label) {
        [_gfx drawText:label x:r.x y:(r.y + r.w * 0.5f) align:MF_ALIGN_LEFT
                  font:MF_FONT_SANS size:[self scaledFont:12.5f] bold:NO color:_theme.text_primary alpha:1.0f
                  clip:mf_no_clip() overlay:_overlayMode];
    }

    float swW = 42.0f, swH = 24.0f;
    float sx = r.x + r.z - swW;
    float sy = r.y + (r.w - swH) * 0.5f;
    simd_float4 trackCol = mf_ui_color_mix(_theme.pill, _theme.accent, t);
    simd_float4 trackBord = _hasStyleSpec ? mf_c4_to_f4(_styleSpec.border) : mf_ui_color_mix(_theme.border, _theme.accent, t);
    float trackRad = _hasStyleSpec ? ((_styleSpec.hard_shadow || _styleSpec.radius_md <= 4.0f) ? fminf(4.0f, _styleSpec.radius_sm) : 12.0f) : 12.0f;
    float trackBw  = [self borderW:(_hasStyleSpec ? _styleSpec.border_width : 1.0f)];

    if (_hasStyleSpec && _styleSpec.hard_shadow && _styleSpec.shadow.a > 0.001f) {
        [_gfx drawRoundedRect:simd_make_float4(sx + 2.0f, sy + 2.0f, swW, swH)
                         fill:mf_c4_to_f4(_styleSpec.shadow) border:simd_make_float4(0)
                       radius:trackRad borderWidth:0.0f clip:mf_no_clip() overlay:_overlayMode];
    }
    [_gfx drawRoundedRect:simd_make_float4(sx, sy, swW, swH) fill:trackCol border:trackBord
                   radius:trackRad borderWidth:trackBw clip:mf_no_clip() overlay:_overlayMode];

    float knobR = 18.0f;
    float kx = sx + 3.0f + t * (swW - knobR - 6.0f);
    float ky = sy + 3.0f;
    if (_hasStyleSpec) {
        float knobRad = (_styleSpec.hard_shadow || _styleSpec.radius_md <= 4.0f) ? fminf(3.0f, _styleSpec.radius_sm) : 9.0f;
        simd_float4 knobFill = (_styleSpec.preset_id == MF_STYLE_HIGH_CONTRAST_AAA)
            ? (t > 0.5f ? mf_rgba(0x000000, 1.0f) : mf_rgba(0xFFFFFF, 1.0f))
            : mf_rgba(0xFFFFFF, 1.0f);
        MfMaterialMode kmode = (_styleSpec.material_style == MF_MATERIAL_BEVEL || _styleSpec.material_style == MF_MATERIAL_ALUMINUM)
            ? MF_MAT_BEVEL_KEY : MF_MAT_FLAT;
        MfRectStyle ks = {
            .fill = knobFill, .secondary = knobFill,
            .border = _styleSpec.hard_shadow ? mf_c4_to_f4(_styleSpec.border) : simd_make_float4(0, 0, 0, 0.14f),
            .radius = knobRad, .border_width = _styleSpec.hard_shadow ? fminf(2.0f, _styleSpec.border_width) : 0.75f,
            .softness = 0.8f, .mode = kmode, .extra = simd_make_float4(0)
        };
        [_gfx drawRect:simd_make_float4(kx, ky, knobR, knobR) style:ks clip:mf_no_clip() overlay:_overlayMode];
    } else {
        [_gfx drawElevatedCard:simd_make_float4(kx, ky, knobR, knobR) fill:mf_rgba(0xFFFFFF, 1.0f)
                        border:simd_make_float4(0, 0, 0, 0.08f) radius:9.0f elevation:3.0f
                          dark:_theme.dark clip:mf_no_clip() overlay:_overlayMode];
    }
    [self drawFocusRingForId:st->id rect:simd_make_float4(sx, sy, swW, swH) radius:trackRad];
    return changed;
}

/* =========================================================================
 * 3. Continuous Spring Slider (Mouse Drag + Arrow Key Step + VoiceOver)
 * ========================================================================= */
- (BOOL)slider:(const char *)label id:(const char *)wid rect:(simd_float4)r
         value:(float *)val min:(float)minV max:(float)maxV format:(const char *)fmt {
    if (!val) return NO;
    if (!isfinite(minV) || !isfinite(maxV) || !mf_ui_is_finite_f4(r)) {
        mf_safety_record_fault(MF_FAULT_NAN_GUARD);
        return NO;
    }
    if (maxV <= minV || r.z <= 0.0f || r.w <= 0.0f) return NO;
    if (!isfinite(*val)) *val = minV;
    const char *safeWid = wid ? wid : "";
    uint64_t h = mf_fnv1a(safeWid, strlen(safeWid), 0);
    MfWidgetAnimState *st = [self stateForHash:h initVal:(*val - minV) / (maxV - minV)];

    float trackY = r.y + r.w - 11.0f;
    simd_float4 hitRect = simd_make_float4(r.x - 4.0f, trackY - 12.0f, r.z + 8.0f, 24.0f);
    BOOL hov = [self hitTestRect:hitRect];
    BOOL pressHov = _mouseJustPressed && !_pressConsumed && [self hitTestPoint:_mouseDownPos rect:hitRect];
    BOOL sliderActive = (_activeDragId == h && _mouseDown);
    BOOL sliderReleased = (_releasedDragId == h && _mouseJustReleased && !_releaseConsumed);
    BOOL changed = NO;
    if (pressHov) {
        NSPoint samplePt = _mouseDown ? _mouse : (_mouseJustReleased ? _mouseUpPos : _mouseDownPos);
        float norm = mf_ui_clamp01(((float)samplePt.x - r.x) / fmaxf(1.0f, r.z));
        float nv = minV + norm * (maxV - minV);
        if (fabsf(nv - *val) > 1e-4f) { *val = nv; changed = YES; }
        _pressConsumed = YES;
        if (_mouseDown) {
            _activeDragId = h;
            sliderActive = YES;
        } else {
            _dragConsumedRelease = YES;
            _releaseConsumed = YES;
        }
        _needsAnim = YES;
    } else if (sliderActive) {
        float norm = mf_ui_clamp01(((float)_mouse.x - r.x) / fmaxf(1.0f, r.z));
        float nv = minV + norm * (maxV - minV);
        if (fabsf(nv - *val) > 1e-4f) { *val = nv; changed = YES; }
        _needsAnim = YES;
    } else if (sliderReleased) {
        float norm = mf_ui_clamp01(((float)_mouseUpPos.x - r.x) / fmaxf(1.0f, r.z));
        float nv = minV + norm * (maxV - minV);
        if (fabsf(nv - *val) > 1e-4f) { *val = nv; changed = YES; }
        _releaseConsumed = YES;
        _needsAnim = YES;
    }
    if (hov || sliderActive) _anyHover = YES;
    int32_t kstep = mf_a11y_consume_step(&_a11y, h);
    if (kstep != 0) {
        float nv = fmaxf(minV, fminf(maxV, *val + (maxV - minV) * 0.05f * (float)kstep));
        if (fabsf(nv - *val) > 1e-4f) {
            *val = nv; changed = YES;
            _needsAnim = YES;
            if (_hapticsEnabled) mf_haptic_perform(MF_HAPTIC_LEVEL_CHANGE);
        }
    }

    char vbuf[32];
    snprintf(vbuf, sizeof(vbuf), fmt ? fmt : "%.2f", *val);
    [self registerA11yId:h role:MF_A11Y_SLIDER rect:r label:label valueText:vbuf
                     num:*val min:minV max:maxV checked:NO selected:NO];

    float targetNorm = (*val - minV) / (maxV - minV);
    float prev = st->value;
    if (_reducedMotion) { st->value = targetNorm; st->vel = 0.0f; }
    else mf_spring_critical_step(&st->value, &st->vel, targetNorm, 36.0f, _dt);
    if (fabsf(st->value - prev) > 0.0005f || fabsf(st->vel) > 0.01f) _needsAnim = YES;
    float norm = mf_ui_clamp01(st->value);

    if (label && *label) {
        [_gfx drawText:label x:r.x y:(r.y + 8.0f) align:MF_ALIGN_LEFT
                  font:MF_FONT_SANS size:[self scaledFont:12.0f] bold:NO color:_theme.text_muted alpha:1.0f
                  clip:mf_no_clip() overlay:_overlayMode];
    }
    [_gfx drawText:vbuf x:(r.x + r.z) y:(r.y + 8.0f) align:MF_ALIGN_RIGHT
              font:MF_FONT_MONO size:[self scaledFont:11.5f] bold:YES color:_theme.text_primary alpha:1.0f
              clip:mf_no_clip() overlay:_overlayMode];

    /* Track + Active Fill */
    float trackH = (_hasStyleSpec && _styleSpec.hard_shadow) ? 8.0f : 6.0f;
    float trackRad = (_hasStyleSpec && (_styleSpec.hard_shadow || _styleSpec.radius_md <= 4.0f)) ? fminf(2.0f, _styleSpec.radius_sm) : (trackH * 0.5f);
    float trackBw = [self borderW:(_hasStyleSpec ? fminf(2.0f, _styleSpec.border_width) : 0.5f)];
    [_gfx drawRoundedRect:simd_make_float4(r.x, trackY - trackH * 0.5f, r.z, trackH) fill:_theme.pill border:_theme.border
                   radius:trackRad borderWidth:trackBw clip:mf_no_clip() overlay:_overlayMode];
    float fillW = fmaxf(trackH, r.z * norm);
    [_gfx drawRoundedRect:simd_make_float4(r.x, trackY - trackH * 0.5f, fillW, trackH) fill:_theme.accent border:simd_make_float4(0)
                   radius:trackRad borderWidth:0.0f clip:mf_no_clip() overlay:_overlayMode];

    /* Thumb */
    float thumbD = sliderActive ? 18.0f : (hov ? 16.5f : 15.0f);
    float tx = r.x + r.z * norm - thumbD * 0.5f;
    float ty = trackY - thumbD * 0.5f;
    if (_hasStyleSpec) {
        float thumbRad = (_styleSpec.hard_shadow || _styleSpec.radius_md <= 4.0f) ? fminf(3.0f, _styleSpec.radius_sm) : (thumbD * 0.5f);
        if (_styleSpec.hard_shadow && _styleSpec.shadow.a > 0.001f) {
            [_gfx drawRoundedRect:simd_make_float4(tx + 2.0f, ty + 2.0f, thumbD, thumbD)
                             fill:mf_c4_to_f4(_styleSpec.shadow) border:simd_make_float4(0)
                           radius:thumbRad borderWidth:0.0f clip:mf_no_clip() overlay:_overlayMode];
        }
        MfMaterialMode tmode = (_styleSpec.material_style == MF_MATERIAL_BEVEL || _styleSpec.material_style == MF_MATERIAL_ALUMINUM)
            ? MF_MAT_BEVEL_KEY : MF_MAT_FLAT;
        simd_float4 tfill = (_styleSpec.preset_id == MF_STYLE_TACTILE_HARDWARE) ? mf_c4_to_f4(_styleSpec.elevated) : mf_rgba(0xFFFFFF, 1.0f);
        simd_float4 tbord = _styleSpec.hard_shadow ? mf_c4_to_f4(_styleSpec.border) : _theme.accent;
        MfRectStyle ts = {
            .fill = tfill, .secondary = tfill, .border = tbord,
            .radius = thumbRad, .border_width = [self borderW:fmaxf(1.25f, _styleSpec.border_width)],
            .softness = 0.8f, .mode = tmode, .extra = simd_make_float4(0)
        };
        [_gfx drawRect:simd_make_float4(tx, ty, thumbD, thumbD) style:ts clip:mf_no_clip() overlay:_overlayMode];
    } else {
        [_gfx drawElevatedCard:simd_make_float4(tx, ty, thumbD, thumbD) fill:mf_rgba(0xFFFFFF, 1.0f)
                        border:_theme.accent radius:(thumbD * 0.5f) elevation:4.0f
                          dark:_theme.dark clip:mf_no_clip() overlay:_overlayMode];
    }
    [self drawFocusRingForId:h rect:simd_make_float4(r.x, trackY - 9.0f, r.z, 18.0f) radius:9.0f];
    return changed;
}

/* =========================================================================
 * 4. Segmented Control (Spring Pill + Arrow Key Step + VoiceOver)
 * ========================================================================= */
- (BOOL)segmentedControl:(const char *)wid rect:(simd_float4)r
                  labels:(const char *const *)labels count:(int)count selected:(int *)selected {
    if (!labels || count <= 0 || !selected) return NO;
    if (!mf_ui_is_finite_f4(r)) {
        mf_safety_record_fault(MF_FAULT_NAN_GUARD);
        return NO;
    }
    if (r.z <= 0.0f || r.w <= 0.0f) return NO;
    int sel = *selected;
    if (sel < 0) sel = 0;
    if (sel >= count) sel = count - 1;

    const char *selLabel = labels[sel] ? labels[sel] : "";
    MfWidgetAnimState *st = [self stateForId:wid initVal:(float)sel];
    [self registerA11yId:st->id role:MF_A11Y_TAB rect:r label:selLabel valueText:selLabel
                     num:(float)sel min:0 max:(float)(count - 1) checked:NO selected:YES];
    float segW = fmaxf(1.0f, (r.z - 6.0f) / (float)count);

    BOOL changed = NO;
    for (int i = 0; i < count; i++) {
        simd_float4 sr = simd_make_float4(r.x + 3.0f + segW * (float)i, r.y + 3.0f, segW, fmaxf(1.0f, r.w - 6.0f));
        uint64_t segId = st->id ^ ((uint64_t)(i + 1) * 0x9E3779B97F4A7C15ULL);
        [self trackPressForId:segId rect:sr];
        if ([self hitTestRect:sr]) {
            _anyHover = YES;
        }
        if ([self clickReleasedForId:segId rect:sr] && i != sel) {
            *selected = i; sel = i; changed = YES;
        }
    }
    int32_t kstep = mf_a11y_consume_step(&_a11y, st->id);
    if (kstep != 0) {
        int ns = ((sel + kstep) % count + count) % count;
        if (ns != sel) { *selected = ns; sel = ns; changed = YES; }
    }
    if (changed) {
        _needsAnim = YES;
        if (_soundEnabled) mf_audio_play(MF_SFX_UI_TICK, 1.08f, 0.0f);
        if (_hapticsEnabled) mf_haptic_perform(MF_HAPTIC_ALIGNMENT);
    }

    float prev = st->value;
    if (_reducedMotion) { st->value = (float)sel; st->vel = 0.0f; }
    else mf_spring_critical_step(&st->value, &st->vel, (float)sel, 32.0f, _dt);
    if (fabsf(st->value - prev) > 0.001f || fabsf(st->vel) > 0.01f) _needsAnim = YES;

    [_gfx drawRoundedRect:r fill:_theme.pill border:_theme.border radius:9.0f borderWidth:[self borderW:1.0f]
                     clip:mf_no_clip() overlay:_overlayMode];

    simd_float4 pillR = simd_make_float4(r.x + 3.0f + st->value * segW, r.y + 3.0f, segW, r.w - 6.0f);
    [_gfx drawElevatedCard:pillR fill:_theme.accent border:simd_make_float4(0)
                    radius:6.5f elevation:3.0f dark:_theme.dark clip:mf_no_clip() overlay:_overlayMode];

    for (int i = 0; i < count; i++) {
        float cx = r.x + 3.0f + segW * ((float)i + 0.5f);
        BOOL active = (i == sel);
        [_gfx drawText:(labels[i] ? labels[i] : "") x:cx y:(r.y + r.w * 0.5f) align:MF_ALIGN_CENTER
                  font:MF_FONT_SANS size:[self scaledFont:12.0f] bold:YES
                 color:(active ? mf_rgba(0xFFFFFF, 1.0f) : _theme.text_muted) alpha:1.0f
                  clip:mf_no_clip() overlay:_overlayMode];
    }
    [self drawFocusRingForId:st->id rect:r radius:9.0f];
    return changed;
}

/* =========================================================================
 * 5. Collapsible Accordion Header with Smooth Spring Expansion
 * ========================================================================= */
- (BOOL)accordionHeader:(const char *)title id:(const char *)wid rect:(simd_float4)r
               expanded:(BOOL *)expanded animProgress:(float *)outProgress01 {
    BOOL exp = expanded ? *expanded : NO;
    MfWidgetAnimState *st = [self stateForId:wid initVal:(exp ? 1.0f : 0.0f)];
    [self registerA11yId:st->id role:MF_A11Y_BUTTON rect:r label:title valueText:(exp ? "Expanded" : "Collapsed")
                     num:(exp ? 1.0f : 0.0f) min:0 max:1 checked:exp selected:NO];
    [self trackPressForId:st->id rect:r];
    BOOL hov = [self hitTestRect:r];
    if (hov) _anyHover = YES;

    BOOL toggled = NO;
    if (([self clickReleasedForId:st->id rect:r] || mf_a11y_consume_activation(&_a11y, st->id)) && expanded) {
        *expanded = !(*expanded);
        exp = *expanded;
        toggled = YES;
        _needsAnim = YES;
        if (_soundEnabled) mf_audio_play(MF_SFX_UI_TICK, exp ? 1.15f : 0.92f, 0.0f);
    }

    float prev = st->value;
    if (_reducedMotion) { st->value = exp ? 1.0f : 0.0f; st->vel = 0.0f; }
    else mf_spring_critical_step(&st->value, &st->vel, exp ? 1.0f : 0.0f, 24.0f, _dt);
    if (fabsf(st->value - prev) > 0.001f || fabsf(st->vel) > 0.01f) _needsAnim = YES;
    if (outProgress01) *outProgress01 = mf_ui_clamp01(st->value);

    [_gfx drawRoundedRect:r fill:(hov ? _theme.pill : _theme.surface) border:_theme.border
                   radius:8.0f borderWidth:[self borderW:1.0f] clip:mf_no_clip() overlay:_overlayMode];
    [_gfx drawText:title x:(r.x + 12.0f) y:(r.y + r.w * 0.5f) align:MF_ALIGN_LEFT
              font:MF_FONT_SANS size:[self scaledFont:12.5f] bold:YES color:_theme.text_primary alpha:1.0f
              clip:mf_no_clip() overlay:_overlayMode];
    [_gfx drawText:(exp ? "▾" : "▸") x:(r.x + r.z - 14.0f) y:(r.y + r.w * 0.5f) align:MF_ALIGN_CENTER
              font:MF_FONT_SANS size:15.0f bold:NO color:_theme.text_muted alpha:1.0f
              clip:mf_no_clip() overlay:_overlayMode];
    [self drawFocusRingForId:st->id rect:r radius:8.0f];
    return toggled;
}

/* =========================================================================
 * 6. Native macOS NSMenu Dropdown Bridge (Dark/Light Appearance Synced)
 * ========================================================================= */
- (BOOL)dropdownButton:(const char *)label id:(const char *)wid rect:(simd_float4)r
                 items:(NSArray<NSString *> *)items selectedIndex:(int *)selectedIdx inView:(NSView *)view {
    const char *safeWid = wid ? wid : "";
    uint64_t h = mf_fnv1a(safeWid, strlen(safeWid), 0);
    [self registerA11yId:h role:MF_A11Y_POPUP_BUTTON rect:r label:label valueText:label
                     num:0 min:0 max:0 checked:NO selected:NO];
    [self trackPressForId:h rect:r];
    BOOL hov = [self hitTestRect:r];
    if (hov) _anyHover = YES;

    [_gfx drawRoundedRect:r fill:(hov ? _theme.pill : _theme.surface)
                   border:(hov ? _theme.accent : _theme.border)
                   radius:7.5f borderWidth:[self borderW:1.0f] clip:mf_no_clip() overlay:_overlayMode];
    [_gfx drawTextClipped:label x:(r.x + 10.0f) y:(r.y + r.w * 0.5f) maxWidth:(r.z - 28.0f)
                     font:MF_FONT_SANS size:[self scaledFont:12.0f] bold:YES color:_theme.text_primary alpha:1.0f overlay:_overlayMode];
    [_gfx drawText:"▾" x:(r.x + r.z - 13.0f) y:(r.y + r.w * 0.5f - 0.5f) align:MF_ALIGN_CENTER
              font:MF_FONT_SANS size:15.5f bold:NO color:_theme.text_muted alpha:1.0f
              clip:mf_no_clip() overlay:_overlayMode];
    [self drawFocusRingForId:h rect:r radius:7.5f];

    if (([self clickReleasedForId:h rect:r] || mf_a11y_consume_activation(&_a11y, h)) && view && items.count > 0) {
        MFDropdownTarget *tgt = [[MFDropdownTarget alloc] init];
        tgt.chosenIndex = -1;
        NSMenu *menu = [[NSMenu alloc] init];
        menu.minimumWidth = MAX(r.z, 180.0);
        menu.appearance = _theme.dark
            ? [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]
            : [NSAppearance appearanceNamed:NSAppearanceNameAqua];
        int cur = selectedIdx ? *selectedIdx : -1;
        for (NSUInteger i = 0; i < items.count; i++) {
            const char *u8 = [items[i] UTF8String];
            char iso[512];
            NSString *safeTitle = items[i];
            if (u8 && mf_utf8_bidi_isolate(u8, iso, sizeof(iso)) > 0) {
                NSString *nsIso = [NSString stringWithUTF8String:iso];
                if (nsIso) safeTitle = nsIso;
            }
            NSMenuItem *it = [[NSMenuItem alloc] initWithTitle:safeTitle action:@selector(picked:) keyEquivalent:@""];
            it.target = tgt;
            it.tag = (NSInteger)i;
            if ((int)i == cur) it.state = NSControlStateValueOn;
            [menu addItem:it];
        }
        NSPoint anchor = NSMakePoint(r.x, _gfx.viewportHeight - (r.y + r.w + 2.0f));
        [menu popUpMenuPositioningItem:nil atLocation:anchor inView:view];
        [_gfx clearMouseDown];
        _mouseDown = NO;
        _mouseJustPressed = NO;
        _mouseJustReleased = NO;
        _hadPressThisFrame = NO;
        _hadReleaseThisFrame = NO;
        _releaseHappenedBeforeNewPress = NO;
        _dragConsumedRelease = NO;
        _pressConsumed = YES;
        _releaseConsumed = YES;
        _activeDragId = 0;
        _releasedDragId = 0;
        _pressedWidgetId = 0;
        _releasePressedWidgetId = 0;
        _hasMouseDownPos = NO;
        _releaseHasDownPos = NO;
        if (view.window) {
            NSPoint loc = [view convertPoint:view.window.mouseLocationOutsideOfEventStream fromView:nil];
            _mouse = NSMakePoint(loc.x, view.bounds.size.height - loc.y);
        }
        _needsAnim = YES;
        if (tgt.chosenIndex >= 0 && selectedIdx && tgt.chosenIndex != *selectedIdx) {
            *selectedIdx = tgt.chosenIndex;
            if (_soundEnabled) mf_audio_play(MF_SFX_UI_TICK, 1.12f, 0.0f);
            return YES;
        }
    }
    return NO;
}

/* =========================================================================
 * 7. Single-Line Text Input with Spring Caret
 * ========================================================================= */
- (BOOL)textInput:(const char *)placeholder id:(const char *)wid rect:(simd_float4)r state:(MfTextInputState *)st {
    if (!st) return NO;
    const char *safeWid = wid ? wid : "";
    uint64_t h = mf_fnv1a(safeWid, strlen(safeWid), 0);
    if (st->length < 0) st->length = 0;
    if ((size_t)st->length >= sizeof(st->text)) {
        st->length = (int)sizeof(st->text) - 1;
    }
    st->text[st->length] = '\0';
    size_t actualLen = strnlen(st->text, (size_t)st->length);
    if ((int)actualLen < st->length) st->length = (int)actualLen;
    BOOL hov = [self hitTestRect:r];
    if (hov) {
        _anyHover = YES;
        if (_desiredCursor == MF_CURSOR_ARROW) _desiredCursor = MF_CURSOR_IBEAM;
    }

    if (_mouseJustPressed && (!_overlayActivePrev || _overlayMode)) {
        BOOL pressHov = !_pressConsumed && [self hitTestPoint:_mouseDownPos rect:r];
        if (pressHov) {
            _focusedInputId = h;
            _focusedCodeEditorId = 0;
            st->blink_t = 0.0f;
            _pressConsumed = YES;
            if (!_mouseDown && !_releaseHappenedBeforeNewPress) {
                _releaseConsumed = YES;
                _dragConsumedRelease = YES;
            }
            _needsAnim = YES;
        } else if (_focusedInputId == h) {
            _focusedInputId = 0;
            _needsAnim = YES;
        }
    }
    if (mf_a11y_consume_activation(&_a11y, h)) {
        _focusedInputId = h;
        _focusedCodeEditorId = 0;
        st->blink_t = 0.0f;
        _needsAnim = YES;
    }
    st->focused = (_focusedInputId == h);

    [self registerA11yId:h role:MF_A11Y_TEXT_FIELD rect:r label:(placeholder ?: "Text Field")
               valueText:(st->length > 0 ? st->text : "") num:0 min:0 max:0 checked:NO selected:st->focused];

    BOOL changed = NO;
    if (st->focused && _lastKeyEvent) {
        uint16_t kc = _lastKeyEvent.keyCode;
        NSEventModifierFlags mods = _lastKeyEvent.modifierFlags;
        BOOL cmd  = ((mods & NSEventModifierFlagCommand) != 0);
        BOOL ctrl = ((mods & NSEventModifierFlagControl) != 0);
        NSString *charsIgnore = [_lastKeyEvent.charactersIgnoringModifiers lowercaseString];
        BOOL handled = YES;
        if (cmd && [charsIgnore isEqualToString:@"c"]) {
            mf_clipboard_set(st->text);
        } else if (cmd && [charsIgnore isEqualToString:@"x"]) {
            mf_clipboard_set(st->text);
            st->text[0] = '\0'; st->length = 0; st->cursor = 0; changed = YES;
        } else if (cmd && [charsIgnore isEqualToString:@"v"]) {
            char clip[256];
            size_t clen = mf_clipboard_get(clip, sizeof(clip));
            if (clen > 0 && (size_t)st->length < sizeof(st->text) - 1) {
                for (size_t ci = 0; ci < clen; ci++) {
                    if (clip[ci] == '\r' || clip[ci] == '\n') clip[ci] = ' ';
                }
                size_t space = sizeof(st->text) - 1 - (size_t)st->length;
                size_t copy = clen;
                if (copy > space) {
                    copy = space;
                    while (copy > 0 && ((unsigned char)clip[copy] & 0xC0) == 0x80) copy--;
                }
                if (copy > 0) {
                    memcpy(st->text + st->length, clip, copy);
                    st->length += (int)copy;
                    st->text[st->length] = '\0';
                    st->cursor = st->length;
                    changed = YES;
                }
            }
        } else if (cmd && [charsIgnore isEqualToString:@"a"]) {
            st->text[0] = '\0'; st->length = 0; st->cursor = 0; changed = YES;
        } else if (kc == 51) { /* Backspace — Zig grapheme/Harakat cluster-safe! */
            if (st->length > 0) {
                st->length = (int)mf_utf8_prev_cluster(st->text, (size_t)st->length, (size_t)st->length);
                st->text[st->length] = '\0';
                st->cursor = st->length;
                changed = YES;
                if (_soundEnabled) mf_audio_play(MF_SFX_LINEAR, 0.9f, 0.0f);
            }
        } else if (kc == 53 || kc == 36 || kc == 76) { /* Escape / Return / Keypad Enter */
            st->focused = false; _focusedInputId = 0;
        } else if (!cmd && !ctrl) {
            NSString *chars = _lastKeyEvent.characters;
            if (chars.length > 0) {
                unichar ch0 = [chars characterAtIndex:0];
                BOOL isFnKey = (ch0 >= 0xF700 && ch0 <= 0xF8FF) || ch0 == 0x7F;
                if (!isFnKey) {
                    const char *u8 = [chars UTF8String];
                    if (u8 && (unsigned char)u8[0] >= 0x20) {
                        size_t addLen = strlen(u8);
                        if ((size_t)st->length + addLen <= sizeof(st->text) - 1) {
                            memcpy(st->text + st->length, u8, addLen + 1);
                            st->length += (int)addLen;
                            st->cursor = st->length;
                            changed = YES;
                            if (_soundEnabled) mf_audio_play(MF_SFX_TACTILE, 1.0f, 0.0f);
                        }
                    } else {
                        handled = NO;
                    }
                } else {
                    handled = NO;
                }
            } else {
                handled = NO;
            }
        } else {
            handled = NO;
        }
        if (handled) {
            st->blink_t = 0.0f;
            _lastKeyEvent = nil;
            _needsAnim = YES;
        }
    }

    float fontSz = [self scaledFont:12.5f];
    [_gfx drawRoundedRect:r fill:_theme.surface
                   border:(st->focused ? _theme.accent : (hov ? _theme.text_muted : _theme.border))
                   radius:8.0f borderWidth:[self borderW:(st->focused ? 1.5f : 1.0f)] clip:mf_no_clip() overlay:_overlayMode];

    float tw = st->length > 0 ? [_gfx measureTextWidth:st->text font:MF_FONT_SANS size:fontSz bold:NO] : 0.0f;
    float innerW = fmaxf(8.0f, r.z - 22.0f);
    float textOffX = (st->focused && tw > innerW) ? (tw - innerW) : 0.0f;

    const char *disp = st->length > 0 ? st->text : (placeholder ? placeholder : "");
    simd_float4 tcol = st->length > 0 ? _theme.text_primary : _theme.text_muted;
    [_gfx drawText:disp x:(r.x + 10.0f - textOffX) y:(r.y + r.w * 0.5f) align:MF_ALIGN_LEFT
              font:MF_FONT_SANS size:fontSz bold:NO color:tcol alpha:1.0f
              clip:simd_make_float4(r.x + 6.0f, r.y, fmaxf(1.0f, r.z - 12.0f), r.w) overlay:_overlayMode];

    if (st->focused) {
        st->blink_t += _dt;
        if (_reducedMotion) {
            st->caret_x.x = tw; st->caret_x.v = 0.0f;
        } else {
            mf_spring_step(&st->caret_x, tw, mf_spring_stiff(), _dt);
        }
        float blink = (sinf(st->blink_t * 6.0f) > -0.25f) ? 1.0f : 0.15f;
        float cx = fmaxf(r.x + 10.0f, fminf(r.x + r.z - 10.0f, r.x + 11.0f + st->caret_x.x - textOffX));
        [_gfx drawRoundedRect:simd_make_float4(cx, r.y + 6.0f, 2.0f, fmaxf(4.0f, r.w - 12.0f))
                         fill:simd_make_float4(_theme.accent.x, _theme.accent.y, _theme.accent.z, blink)
                       border:simd_make_float4(0) radius:1.0f borderWidth:0.0f
                         clip:mf_no_clip() overlay:_overlayMode];
        _needsAnim = YES;
    }
    [self drawFocusRingForId:h rect:r radius:8.0f];
    return changed;
}

/* =========================================================================
 * 8. Badges, Progress Bars, GPU Radial Rings, Sparklines & Bar Charts
 * ========================================================================= */
- (void)badge:(const char *)label x:(float)x y:(float)y colorHex:(uint32_t)hex {
    float fontSz = _hasStyleSpec ? [self scaledFont:10.5f] : 10.5f;
    float tw = [_gfx measureTextWidth:label font:MF_FONT_SANS size:fontSz bold:YES];
    float bw = tw + 16.0f, bh = _hasStyleSpec ? fmaxf(20.0f, fontSz + 10.0f) : 20.0f;
    simd_float4 base = mf_rgba(hex, 1.0f);
    if (_hasStyleSpec) {
        float rad = (_styleSpec.hard_shadow || _styleSpec.radius_md <= 4.0f) ? _styleSpec.radius_sm : (bh * 0.5f);
        float borderW = fminf(2.0f, _styleSpec.border_width);
        simd_float4 bg = _styleSpec.hard_shadow
            ? base
            : simd_make_float4(base.x, base.y, base.z, _theme.dark ? 0.22f : 0.14f);
        simd_float4 bd = _styleSpec.hard_shadow
            ? mf_c4_to_f4(_styleSpec.border)
            : (_styleSpec.preset_id == MF_STYLE_HIGH_CONTRAST_AAA
                ? base
                : simd_make_float4(base.x, base.y, base.z, 0.55f));
        simd_float4 tc = _styleSpec.hard_shadow ? mf_ui_pick_readable_ink(bg) : base;
        if (_styleSpec.hard_shadow && _styleSpec.shadow.a > 0.001f) {
            [_gfx drawRoundedRect:simd_make_float4(x + 2.0f, y + 2.0f, bw, bh)
                             fill:mf_c4_to_f4(_styleSpec.shadow) border:simd_make_float4(0)
                           radius:rad borderWidth:0.0f clip:mf_no_clip() overlay:_overlayMode];
        }
        [_gfx drawRoundedRect:simd_make_float4(x, y, bw, bh) fill:bg border:bd
                       radius:rad borderWidth:borderW clip:mf_no_clip() overlay:_overlayMode];
        [_gfx drawText:label x:(x + bw * 0.5f) y:(y + bh * 0.5f) align:MF_ALIGN_CENTER
                  font:MF_FONT_SANS size:fontSz bold:YES color:tc alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];
        return;
    }
    simd_float4 bg = simd_make_float4(base.x, base.y, base.z, _theme.dark ? 0.22f : 0.14f);
    simd_float4 bd = simd_make_float4(base.x, base.y, base.z, 0.45f);
    [_gfx drawRoundedRect:simd_make_float4(x, y, bw, bh) fill:bg border:bd
                   radius:10.0f borderWidth:1.0f clip:mf_no_clip() overlay:_overlayMode];
    [_gfx drawText:label x:(x + bw * 0.5f) y:(y + bh * 0.5f) align:MF_ALIGN_CENTER
              font:MF_FONT_SANS size:10.5f bold:YES color:base alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];
}

- (void)progressBar:(simd_float4)r progress:(float)p01 shimmer:(BOOL)shimmer color:(simd_float4)col {
    p01 = mf_ui_clamp01(p01);
    BOOL effShimmer = shimmer && !_reducedMotion;
    float rad = r.w * 0.5f;
    [_gfx drawRoundedRect:r fill:_theme.pill border:_theme.border radius:rad borderWidth:[self borderW:0.5f]
                     clip:mf_no_clip() overlay:_overlayMode];
    if (p01 > 0.005f) {
        simd_float4 fr = simd_make_float4(r.x, r.y, fmaxf(r.w, r.z * p01), r.w);
        MfRectStyle st = {
            .fill = col, .secondary = col, .border = simd_make_float4(0),
            .radius = rad, .border_width = 0.0f, .softness = 0.8f,
            .mode = effShimmer ? MF_MAT_SHIMMER : MF_MAT_FLAT, .extra = simd_make_float4(0)
        };
        [_gfx drawRect:fr style:st clip:r overlay:_overlayMode];
        if (effShimmer) _needsAnim = YES;
    }
}

- (void)radialProgress:(simd_float4)r progress:(float)p01 label:(const char *)label color:(simd_float4)col {
    p01 = mf_ui_clamp01(p01);
    float rw = fmaxf(5.0f, fminf(r.z, r.w) * 0.11f);
    [_gfx drawRadialRing:r progress:p01 ringWidth:rw trackColor:_theme.pill fillColor:col
                    clip:mf_no_clip() overlay:_overlayMode];
    char pct[16];
    snprintf(pct, sizeof(pct), "%d%%", (int)lroundf(p01 * 100.0f));
    [_gfx drawText:pct x:(r.x + r.z * 0.5f) y:(r.y + r.w * 0.5f - (label ? 6.0f : 0.0f))
             align:MF_ALIGN_CENTER font:MF_FONT_MONO size:15.0f bold:YES color:_theme.text_primary
             alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];
    if (label && *label) {
        [_gfx drawText:label x:(r.x + r.z * 0.5f) y:(r.y + r.w * 0.5f + 11.0f)
                 align:MF_ALIGN_CENTER font:MF_FONT_SANS size:10.0f bold:NO color:_theme.text_muted
                 alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];
    }
}

- (void)sparkline:(simd_float4)r values:(const float *)vals count:(int)count
            color:(simd_float4)col fillArea:(BOOL)fillArea {
    if (!vals || count < 2) return;
    if (!mf_ui_guard_rect(r)) return;
    float vmin = INFINITY, vmax = -INFINITY;
    for (int i = 0; i < count; i++) {
        if (!isfinite(vals[i])) continue;
        if (vals[i] < vmin) vmin = vals[i];
        if (vals[i] > vmax) vmax = vals[i];
    }
    if (!isfinite(vmin) || !isfinite(vmax)) return;
    float span = fmaxf(1e-3f, vmax - vmin);
    float stepX = r.z / (float)(count - 1);

    /* Subtle horizontal guide lines */
    for (int g = 0; g < 3; g++) {
        float gy = r.y + r.w * ((float)g / 2.0f);
        [_gfx drawLineFrom:simd_make_float2(r.x, gy) to:simd_make_float2(r.x + r.z, gy)
                     color:simd_make_float4(_theme.border.x, _theme.border.y, _theme.border.z, 0.55f)
                 thickness:1.0f dashed:4.0f flowSpeed:0.0f overlay:_overlayMode];
    }

    float v0 = isfinite(vals[0]) ? vals[0] : vmin;
    simd_float2 prev = simd_make_float2(r.x, r.y + r.w - ((v0 - vmin) / span) * r.w);
    for (int i = 1; i < count; i++) {
        float vi = isfinite(vals[i]) ? vals[i] : vmin;
        float nx = r.x + stepX * (float)i;
        float ny = r.y + r.w - ((vi - vmin) / span) * r.w;
        simd_float2 cur = simd_make_float2(nx, ny);
        if (fillArea) {
            float barH = (r.y + r.w) - (prev.y + cur.y) * 0.5f;
            MfRectStyle gs = {
                .fill = simd_make_float4(col.x, col.y, col.z, 0.16f),
                .secondary = simd_make_float4(col.x, col.y, col.z, 0.01f),
                .border = simd_make_float4(0), .radius = 0.0f, .border_width = 0.0f,
                .softness = 0.5f, .mode = MF_MAT_GRADIENT_V, .extra = simd_make_float4(0)
            };
            [_gfx drawRect:simd_make_float4(prev.x, (prev.y + cur.y) * 0.5f, stepX + 0.5f, fmaxf(1.0f, barH))
                     style:gs clip:r overlay:_overlayMode];
        }
        [_gfx drawLineFrom:prev to:cur color:col thickness:2.2f dashed:0.0f flowSpeed:0.0f overlay:_overlayMode];
        prev = cur;
    }
    /* Highlight last data point */
    [_gfx drawRoundedRect:simd_make_float4(prev.x - 4.0f, prev.y - 4.0f, 8.0f, 8.0f)
                     fill:col border:mf_rgba(0xFFFFFF, 1.0f) radius:4.0f borderWidth:1.5f
                     clip:mf_no_clip() overlay:_overlayMode];
}

- (void)barChart:(simd_float4)r values:(const float *)vals labels:(const char *const *)labels
           count:(int)count color:(simd_float4)col {
    if (!vals || count <= 0) return;
    if (!mf_ui_guard_rect(r)) return;
    float vmax = 1e-3f;
    for (int i = 0; i < count; i++) {
        if (isfinite(vals[i]) && vals[i] > vmax) vmax = vals[i];
    }
    float chartH = fmaxf(4.0f, labels ? (r.w - 20.0f) : r.w);
    float gap = 8.0f;
    float bw = fmaxf(6.0f, (r.z - gap * (float)(count - 1)) / (float)count);

    for (int i = 0; i < count; i++) {
        float vi = (isfinite(vals[i]) && vals[i] > 0.0f) ? vals[i] : 0.0f;
        float bx = r.x + (float)i * (bw + gap);
        float bh = fmaxf(4.0f, (vi / vmax) * chartH);
        float by = r.y + chartH - bh;
        simd_float4 barR = simd_make_float4(bx, by, bw, bh);
        BOOL hov = [self hitTestRect:barR];
        simd_float4 topC = hov ? mf_rgba(0x38BDF8, 1.0f) : col;
        simd_float4 botC = simd_make_float4(topC.x * 0.72f, topC.y * 0.72f, topC.z * 0.72f, 0.85f);
        MfRectStyle bs = { .fill = topC, .secondary = botC, .border = simd_make_float4(0),
                           .radius = 5.0f, .border_width = 0.0f, .softness = 0.8f,
                           .mode = MF_MAT_GRADIENT_V, .extra = simd_make_float4(0) };
        [_gfx drawRect:barR style:bs clip:mf_no_clip() overlay:_overlayMode];
        if (labels && labels[i]) {
            [_gfx drawText:labels[i] x:(bx + bw * 0.5f) y:(r.y + r.w - 8.0f) align:MF_ALIGN_CENTER
                      font:MF_FONT_MONO size:10.0f bold:NO color:_theme.text_muted alpha:1.0f
                      clip:mf_no_clip() overlay:_overlayMode];
        }
    }
}

/* =========================================================================
 * 9. Live Audio Oscilloscope & Stereo L/R Peak VU Meter (Zero Allocations)
 * ========================================================================= */
- (void)oscilloscope:(simd_float4)r title:(const char *)title color:(simd_float4)col {
    if (r.z < 48.0f || r.w < 48.0f) return;

    float waveL[MF_AUDIO_SCOPE_LEN];
    float waveR[MF_AUDIO_SCOPE_LEN];
    float peakL = 0.0f, peakR = 0.0f;
    uint32_t sampleN = mf_audio_read_scope_stereo(waveL, waveR, MF_AUDIO_SCOPE_LEN, &peakL, &peakR);
    peakL = mf_ui_clamp01(peakL);
    peakR = mf_ui_clamp01(peakR);

    /* Per-widget smoothed VU peak & hold state via O(1) hash table */
    uint64_t baseH = title
        ? mf_fnv1a(title, strlen(title), 0x5C09E111ULL)
        : mf_fnv1a(&r, sizeof(r), 0x5C09E111ULL);
    MfWidgetAnimState *vuL = [self stateForHash:(baseH ^ 0xA11ULL) initVal:0.0f];
    MfWidgetAnimState *vuR = [self stateForHash:(baseH ^ 0xB22ULL) initVal:0.0f];

    if (_reducedMotion) {
        vuL->value = peakL; vuL->hover_t = peakL;
        vuR->value = peakR; vuR->hover_t = peakR;
    } else {
        float decay = expf(-_dt * 11.0f);
        float holdDecay = _dt * 0.45f;
        vuL->value = (peakL > vuL->value) ? peakL : (vuL->value * decay);
        vuR->value = (peakR > vuR->value) ? peakR : (vuR->value * decay);
        vuL->hover_t = (peakL > vuL->hover_t) ? peakL : fmaxf(vuL->value, vuL->hover_t - holdDecay);
        vuR->hover_t = (peakR > vuR->hover_t) ? peakR : fmaxf(vuR->value, vuR->hover_t - holdDecay);
        if (vuL->value < 0.002f) vuL->value = 0.0f;
        if (vuR->value < 0.002f) vuR->value = 0.0f;
        if (vuL->hover_t < 0.002f) vuL->hover_t = 0.0f;
        if (vuR->hover_t < 0.002f) vuR->hover_t = 0.0f;
    }

    float maxPeak = fmaxf(peakL, peakR);
    float maxSmooth = fmaxf(vuL->value, vuR->value);
    if (maxPeak > 0.002f || maxSmooth > 0.002f || fmaxf(vuL->hover_t, vuR->hover_t) > 0.002f) {
        _needsAnim = YES;
    }

    /* Elevated card frame */
    [_gfx drawElevatedCard:r fill:_theme.surface border:_theme.border radius:12.0f
                 elevation:8.0f dark:_theme.dark clip:mf_no_clip() overlay:_overlayMode];

    float headerH = (title && *title) ? 26.0f : 8.0f;
    float pad = 12.0f;
    if (title && *title) {
        [_gfx drawText:title x:(r.x + pad) y:(r.y + 18.0f) align:MF_ALIGN_LEFT
                  font:MF_FONT_SANS size:[self scaledFont:12.5f] bold:YES color:_theme.text_primary
                 alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];
        char dbBuf[32];
        if (maxSmooth > 0.001f) {
            float db = 20.0f * log10f(maxSmooth);
            snprintf(dbBuf, sizeof(dbBuf), "%+.1f dB", db);
        } else {
            snprintf(dbBuf, sizeof(dbBuf), "-∞ dB");
        }
        [_gfx drawText:dbBuf x:(r.x + r.z - pad) y:(r.y + 18.0f) align:MF_ALIGN_RIGHT
                  font:MF_FONT_MONO size:[self scaledFont:10.5f] bold:YES
                 color:(maxSmooth > 0.88f ? _theme.danger : _theme.text_muted)
                 alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];
    }

    float innerX = r.x + pad;
    float innerY = r.y + headerH + 6.0f;
    float innerW = fmaxf(20.0f, r.z - pad * 2.0f);
    float innerH = fmaxf(20.0f, r.w - headerH - pad - 6.0f);

    float vuZoneW = fminf(46.0f, fmaxf(32.0f, innerW * 0.14f));
    float gap = 10.0f;
    float scopeW = fmaxf(20.0f, innerW - vuZoneW - gap);
    simd_float4 scopeRect = simd_make_float4(innerX, innerY, scopeW, innerH);

    /* Recessed dark-tinted scope well */
    simd_float4 wellFill = _theme.dark ? mf_rgba(0x060B14, 0.92f) : mf_rgba(0x0F172A, 0.94f);
    simd_float4 wellBord = _highContrast ? _theme.border : simd_make_float4(_theme.border.x, _theme.border.y, _theme.border.z, 0.55f);
    [_gfx drawRoundedRect:scopeRect fill:wellFill border:wellBord radius:8.0f
              borderWidth:[self borderW:1.0f] clip:mf_no_clip() overlay:_overlayMode];

    [_gfx pushClipRect:scopeRect];

    /* Grid hairlines (center 0.0, +/- 0.5) */
    float midY = scopeRect.y + scopeRect.w * 0.5f;
    float ampScale = scopeRect.w * 0.42f;
    [_gfx drawLineFrom:simd_make_float2(scopeRect.x + 4.0f, midY)
                    to:simd_make_float2(scopeRect.x + scopeRect.z - 4.0f, midY)
                 color:simd_make_float4(1.0f, 1.0f, 1.0f, 0.14f)
             thickness:1.0f dashed:4.0f flowSpeed:0.0f overlay:_overlayMode];
    for (int sgn = -1; sgn <= 1; sgn += 2) {
        float gy = midY + (float)sgn * ampScale * 0.5f;
        [_gfx drawLineFrom:simd_make_float2(scopeRect.x + 4.0f, gy)
                        to:simd_make_float2(scopeRect.x + scopeRect.z - 4.0f, gy)
                     color:simd_make_float4(1.0f, 1.0f, 1.0f, 0.06f)
                 thickness:1.0f dashed:6.0f flowSpeed:0.0f overlay:_overlayMode];
    }

    /* Waveform trace (stride-sampled up to 96 segments for ultra-low draw/vertex cost) */
    if (sampleN >= 2) {
        uint32_t segs = sampleN > 96u ? 96u : (sampleN - 1u);
        float stepX = (scopeRect.z - 8.0f) / (float)segs;
        float x0 = scopeRect.x + 4.0f;

        simd_float4 rightCol = mf_ui_color_mix(col, _theme.success, 0.42f);
        rightCol.w = 0.42f;
        simd_float4 glowCol = simd_make_float4(col.x, col.y, col.z, 0.16f);

        float sL0 = fmaxf(-1.0f, fminf(1.0f, waveL[0]));
        float sR0 = fmaxf(-1.0f, fminf(1.0f, waveR[0]));
        simd_float2 prevL = simd_make_float2(x0, midY - sL0 * ampScale);
        simd_float2 prevR = simd_make_float2(x0, midY - sR0 * ampScale);

        for (uint32_t i = 1; i <= segs; i++) {
            uint32_t idx = (uint32_t)(((uint64_t)i * (uint64_t)(sampleN - 1u)) / (uint64_t)segs);
            float sL = fmaxf(-1.0f, fminf(1.0f, waveL[idx]));
            float sR = fmaxf(-1.0f, fminf(1.0f, waveR[idx]));
            float nx = x0 + stepX * (float)i;
            simd_float2 curL = simd_make_float2(nx, midY - sL * ampScale);
            simd_float2 curR = simd_make_float2(nx, midY - sR * ampScale);

            if (maxPeak > 0.002f) {
                [_gfx drawLineFrom:prevR to:curR color:rightCol thickness:1.3f
                            dashed:0.0f flowSpeed:0.0f overlay:_overlayMode];
                if (!_reducedMotion) {
                    [_gfx drawLineFrom:prevL to:curL color:glowCol thickness:4.2f
                                dashed:0.0f flowSpeed:0.0f overlay:_overlayMode];
                }
            }
            [_gfx drawLineFrom:prevL to:curL color:col thickness:1.9f
                        dashed:0.0f flowSpeed:0.0f overlay:_overlayMode];
            prevL = curL;
            prevR = curR;
        }
    }
    [_gfx popClipRect];

    /* Stereo L/R Peak VU Bar Meter */
    float vuX = scopeRect.x + scopeRect.z + gap;
    float labelH = 14.0f;
    float barH = fmaxf(12.0f, innerH - labelH);
    float barGap = 6.0f;
    float barW = fmaxf(8.0f, (vuZoneW - barGap) * 0.5f);
    float peaks[2] = { vuL->value, vuR->value };
    float holds[2] = { vuL->hover_t, vuR->hover_t };
    const char *chLabels[2] = { "L", "R" };

    for (int ch = 0; ch < 2; ch++) {
        float bx = vuX + (float)ch * (barW + barGap);
        simd_float4 trackR = simd_make_float4(bx, innerY, barW, barH);
        [_gfx drawRoundedRect:trackR fill:wellFill border:wellBord radius:4.0f
                  borderWidth:[self borderW:0.75f] clip:mf_no_clip() overlay:_overlayMode];

        float lvl = mf_ui_clamp01(peaks[ch]);
        if (lvl > 0.005f) {
            float fh = fmaxf(3.0f, (barH - 4.0f) * lvl);
            float fy = innerY + barH - 2.0f - fh;
            simd_float4 topCol;
            if (lvl < 0.65f) {
                topCol = mf_ui_color_mix(_theme.success, _theme.warning, lvl / 0.65f);
            } else {
                topCol = mf_ui_color_mix(_theme.warning, _theme.danger, (lvl - 0.65f) / 0.35f);
            }
            MfRectStyle vs = {
                .fill = topCol, .secondary = _theme.success, .border = simd_make_float4(0),
                .radius = 2.5f, .border_width = 0.0f, .softness = 0.7f,
                .mode = MF_MAT_GRADIENT_V, .extra = simd_make_float4(0)
            };
            [_gfx drawRect:simd_make_float4(bx + 2.0f, fy, barW - 4.0f, fh)
                     style:vs clip:trackR overlay:_overlayMode];
        }
        /* Peak hold tick */
        float hld = mf_ui_clamp01(holds[ch]);
        if (hld > 0.02f) {
            float hy = innerY + barH - 2.0f - (barH - 4.0f) * hld;
            simd_float4 hcol = (hld > 0.88f) ? _theme.danger : mf_rgba(0xF8FAFC, 0.92f);
            [_gfx drawRoundedRect:simd_make_float4(bx + 2.0f, hy, barW - 4.0f, 2.0f)
                             fill:hcol border:simd_make_float4(0) radius:1.0f borderWidth:0.0f
                             clip:mf_no_clip() overlay:_overlayMode];
        }
        [_gfx drawText:chLabels[ch] x:(bx + barW * 0.5f) y:(innerY + barH + 8.0f)
                 align:MF_ALIGN_CENTER font:MF_FONT_MONO size:9.5f bold:YES color:_theme.text_muted
                 alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];
    }

    char a11yVal[48];
    snprintf(a11yVal, sizeof(a11yVal), "Left %d%% Right %d%%",
             (int)lroundf(vuL->value * 100.0f), (int)lroundf(vuR->value * 100.0f));
    [self registerA11yId:baseH role:MF_A11Y_PROGRESS rect:r label:(title ?: "Audio Oscilloscope")
               valueText:a11yVal num:maxSmooth min:0.0f max:1.0f checked:NO selected:NO];
}

/* =========================================================================
 * 10. Live Frame & GPU Profiler HUD (Frosted Glass Telemetry Overlay)
 * ========================================================================= */
static void mf_ui_format_bytes(size_t bytes, char *out, size_t cap) {
    if (bytes >= 1024u * 1024u) {
        snprintf(out, cap, "%.2f MB", (double)bytes / (1024.0 * 1024.0));
    } else if (bytes >= 1024u) {
        snprintf(out, cap, "%.1f KB", (double)bytes / 1024.0);
    } else {
        snprintf(out, cap, "%zu B", bytes);
    }
}

- (void)perfHud:(simd_float4)r profiler:(const MfFrameProfiler *)profiler stats:(MFMetalStats)st {
    if (r.z < 120.0f || r.w < 56.0f) return;

    MfProfilerStats ps;
    memset(&ps, 0, sizeof(ps));
    if (profiler && profiler->count > 0) {
        ps = mf_profiler_stats(profiler);
    } else {
        ps.fps = _gfx ? _gfx.smoothedFps : 0.0f;
        ps.avg_ms = _gfx ? _gfx.lastFrameMs : 0.0f;
        ps.p50_ms = ps.avg_ms;
        ps.p95_ms = ps.avg_ms;
        ps.p99_ms = ps.avg_ms;
    }

    /* Dual-Kawase backdrop blur submits on overlay layer, so keep HUD content on overlay too */
    BOOL useBlur = !_highContrast;
    BOOL hudOv = useBlur ? YES : _overlayMode;

    /* Soft elevation shadow */
    MfRectStyle sh = {
        .fill = simd_make_float4(0.01f, 0.02f, 0.06f, _theme.dark ? 0.50f : 0.22f),
        .secondary = simd_make_float4(0), .border = simd_make_float4(0),
        .radius = 12.0f, .border_width = 0.0f, .softness = 1.0f,
        .mode = MF_MAT_SHADOW, .extra = simd_make_float4(14.0f, 0, 0, 0)
    };
    [_gfx drawRect:simd_make_float4(r.x, r.y + 4.0f, r.z, r.w) style:sh clip:mf_no_clip() overlay:hudOv];

    /* Real-time Dual-Kawase GPU Backdrop Blur (opaque high-contrast fallback when highContrast == YES) */
    if (useBlur) {
        simd_float4 blurTint = _theme.dark ? mf_rgba(0x09101E, 0.64f) : mf_rgba(0xFFFFFF, 0.72f);
        [_gfx drawBackdropBlurRect:r radius:12.0f tint:blurTint blurStrength:1.9f];
        if (!_theme.dark) {
            [_gfx drawRoundedRect:r fill:simd_make_float4(0)
                           border:simd_make_float4(0.06f, 0.09f, 0.16f, 0.14f)
                           radius:12.0f borderWidth:1.0f clip:mf_no_clip() overlay:YES];
        }
    } else {
        [_gfx drawRoundedRect:r fill:_theme.surface border:_theme.border
                       radius:12.0f borderWidth:[self borderW:1.5f] clip:mf_no_clip() overlay:hudOv];
    }

    [_gfx pushRoundedClipRect:r radius:12.0f];

    float pad = 12.0f;
    float xL = r.x + pad;
    float xR = r.x + r.z - pad;
    float y  = r.y + 15.0f;

    /* FPS health color */
    simd_float4 fpsCol = (ps.fps >= 95.0f || ps.avg_ms <= 9.0f) ? _theme.success
                       : ((ps.fps >= 55.0f || ps.avg_ms <= 17.0f) ? _theme.warning : _theme.danger);

    /* Header: status LED + label + live FPS */
    [_gfx drawRoundedRect:simd_make_float4(xL, y - 4.0f, 7.0f, 7.0f)
                     fill:fpsCol border:simd_make_float4(0) radius:3.5f borderWidth:0.0f
                     clip:mf_no_clip() overlay:hudOv];
    [_gfx drawText:"METALFORGE PROFILER" x:(xL + 12.0f) y:y align:MF_ALIGN_LEFT
              font:MF_FONT_MONO size:[self scaledFont:10.0f] bold:YES color:_theme.text_muted
             alpha:1.0f clip:mf_no_clip() overlay:hudOv];

    char fpsBuf[32];
    snprintf(fpsBuf, sizeof(fpsBuf), "%.0f FPS", ps.fps);
    [_gfx drawText:fpsBuf x:xR y:y align:MF_ALIGN_RIGHT
              font:MF_FONT_MONO size:[self scaledFont:12.5f] bold:YES color:fpsCol
             alpha:1.0f clip:mf_no_clip() overlay:hudOv];
    y += 17.0f;

    /* Row 2: CPU Encode ms + Apple Silicon GPU ms + 120Hz budget bar */
    char cpuGpuBuf[80];
    snprintf(cpuGpuBuf, sizeof(cpuGpuBuf), "CPU Enc %.2fms · GPU %.2fms",
             st.lastCpuEncodeMs, st.lastGpuMs);
    [_gfx drawText:cpuGpuBuf x:xL y:y align:MF_ALIGN_LEFT
              font:MF_FONT_MONO size:[self scaledFont:10.5f] bold:YES color:_theme.text_primary
             alpha:1.0f clip:mf_no_clip() overlay:hudOv];
    y += 10.5f;

    /* 8.33ms (120Hz) stacked budget bar */
    float barW = fmaxf(20.0f, r.z - pad * 2.0f);
    float budgetMs = 8.333f;
    float cpuFrac = mf_ui_clamp01(st.lastCpuEncodeMs / budgetMs);
    float gpuFrac = mf_ui_clamp01(st.lastGpuMs / budgetMs);
    if (cpuFrac + gpuFrac > 1.0f) gpuFrac = fmaxf(0.0f, 1.0f - cpuFrac);

    [_gfx drawRoundedRect:simd_make_float4(xL, y, barW, 5.0f) fill:_theme.pill border:simd_make_float4(0)
                   radius:2.5f borderWidth:0.0f clip:mf_no_clip() overlay:hudOv];
    if (cpuFrac > 0.005f) {
        [_gfx drawRoundedRect:simd_make_float4(xL, y, fmaxf(3.0f, barW * cpuFrac), 5.0f)
                         fill:_theme.accent border:simd_make_float4(0) radius:2.5f borderWidth:0.0f
                         clip:mf_no_clip() overlay:hudOv];
    }
    if (gpuFrac > 0.005f) {
        float gx = xL + barW * cpuFrac;
        [_gfx drawRoundedRect:simd_make_float4(gx, y, fmaxf(3.0f, barW * gpuFrac), 5.0f)
                         fill:_theme.success border:simd_make_float4(0) radius:2.5f borderWidth:0.0f
                         clip:mf_no_clip() overlay:hudOv];
    }
    y += 14.0f;

    /* Row 3: Frame-time percentiles P50 / P95 / P99 */
    if (y + 10.0f <= r.y + r.w) {
        char pctBuf[96];
        snprintf(pctBuf, sizeof(pctBuf), "P50 %.2f · P95 %.2f · P99 %.2f ms",
                 ps.p50_ms, ps.p95_ms, ps.p99_ms);
        [_gfx drawText:pctBuf x:xL y:y align:MF_ALIGN_LEFT
                  font:MF_FONT_MONO size:[self scaledFont:10.0f] bold:NO color:_theme.text_muted
                 alpha:1.0f clip:mf_no_clip() overlay:hudOv];
        y += 14.0f;
    }

    /* Row 4: Draw calls (total + instanced Glyph Atlas), culled primitives & SDF count */
    if (y + 10.0f <= r.y + r.w) {
        char pipeBuf[96];
        uint32_t totalSdf = st.sdfCount + st.overlaySdfCount;
        snprintf(pipeBuf, sizeof(pipeBuf), "Draws %u (Atlas %u) · Cull %u · SDF %u",
                 st.drawCalls, st.atlasDrawCalls, st.culledCount, totalSdf);
        [_gfx drawText:pipeBuf x:xL y:y align:MF_ALIGN_LEFT
                  font:MF_FONT_MONO size:[self scaledFont:9.8f] bold:NO color:_theme.text_primary
                 alpha:1.0f clip:mf_no_clip() overlay:hudOv];
        y += 14.0f;
    }

    /* Row 5: v3 Glyph Atlas occupancy & glyph count + FrameArena peak */
    if (y + 10.0f <= r.y + r.w) {
        char arenaBuf[24];
        mf_ui_format_bytes(st.frameArenaPeak, arenaBuf, sizeof(arenaBuf));
        char atlasBuf[96];
        snprintf(atlasBuf, sizeof(atlasBuf), "Atlas %u gl (%.1f%%) · Arena %s",
                 st.atlasGlyphCount, st.atlasOccupancy * 100.0f, arenaBuf);
        [_gfx drawText:atlasBuf x:xL y:y align:MF_ALIGN_LEFT
                  font:MF_FONT_MONO size:[self scaledFont:9.8f] bold:NO color:_theme.accent
                 alpha:1.0f clip:mf_no_clip() overlay:hudOv];
        y += 14.0f;
    }

    /* Row 6: CoreText fallback cache + instanced glyph count */
    if (y + 10.0f <= r.y + r.w) {
        uint64_t lookups = st.textCacheHits + st.textCacheMisses;
        float hitPct = (lookups > 0) ? (100.0f * (float)st.textCacheHits / (float)lookups) : 100.0f;
        char cacheBuf[96];
        snprintf(cacheBuf, sizeof(cacheBuf), "Text %.1f%% (%u/%u) · %u inst",
                 hitPct, st.textCacheUsed, st.textCacheCap, st.atlasGlyphInstances);
        [_gfx drawText:cacheBuf x:xL y:y align:MF_ALIGN_LEFT
                  font:MF_FONT_MONO size:[self scaledFont:9.8f] bold:NO color:_theme.text_muted
                 alpha:1.0f clip:mf_no_clip() overlay:hudOv];
        y += 13.0f;
    }

    /* Optional compact frame-time history sparkline when HUD has sufficient height */
    float remH = (r.y + r.w - 8.0f) - y;
    if (remH >= 22.0f && profiler && profiler->count >= 2) {
        float hist[48];
        uint32_t take = profiler->count < 48u ? profiler->count : 48u;
        uint32_t start = (profiler->head + MF_PROFILER_HISTORY - take) % MF_PROFILER_HISTORY;
        float vmax = 8.333f;
        for (uint32_t i = 0; i < take; i++) {
            float v = profiler->frame_times_ms[(start + i) % MF_PROFILER_HISTORY];
            if (!isfinite(v) || v < 0.0f) v = 0.0f;
            hist[i] = v;
            if (v > vmax) vmax = v;
        }
        float gx = xL, gy = y + 2.0f, gw = barW, gh = remH - 2.0f;
        /* 8.33ms 120Hz reference hairline */
        float refY = gy + gh - (8.333f / vmax) * gh;
        [_gfx drawLineFrom:simd_make_float2(gx, refY) to:simd_make_float2(gx + gw, refY)
                     color:simd_make_float4(_theme.warning.x, _theme.warning.y, _theme.warning.z, 0.45f)
                 thickness:1.0f dashed:3.0f flowSpeed:0.0f overlay:hudOv];

        float stepX = gw / (float)(take - 1u);
        simd_float2 prev = simd_make_float2(gx, gy + gh - (hist[0] / vmax) * gh);
        for (uint32_t i = 1; i < take; i++) {
            simd_float2 cur = simd_make_float2(gx + stepX * (float)i, gy + gh - (hist[i] / vmax) * gh);
            [_gfx drawLineFrom:prev to:cur color:_theme.accent thickness:1.6f
                        dashed:0.0f flowSpeed:0.0f overlay:hudOv];
            prev = cur;
        }
    }

    [_gfx popRoundedClipRect];

    char a11ySummary[128];
    snprintf(a11ySummary, sizeof(a11ySummary), "%.0f FPS, GPU %.2f ms, %u draws, %u atlas glyphs",
             ps.fps, st.lastGpuMs, st.drawCalls, st.atlasGlyphCount);
    uint64_t hudId = mf_fnv1a(&r, sizeof(r), 0x9EF40D11ULL);
    [self registerA11yId:hudId role:MF_A11Y_STATIC_TEXT rect:r label:"Performance Profiler HUD"
               valueText:a11ySummary num:ps.fps min:0.0f max:240.0f checked:NO selected:NO];
}

/* =========================================================================
 * 11. Hardware-Clipped Scroll Area (MfScrollView + Metal Scissor + SDF Rounded Clip)
 * ========================================================================= */
static void mf_ui_apply_momentum_axis(float *pos, float *vel, bool *has_target,
                                      float max_pos, float dim, float move, bool reduced_motion) {
    if (max_pos <= 0.5f || fabsf(move) <= 1e-6f) return;
    *has_target = false;
    if (reduced_motion) {
        *pos = fmaxf(0.0f, fminf(max_pos, *pos + move));
        *vel = 0.0f;
        return;
    }
    float p = *pos;
    float maxBounce = fminf(48.0f, fmaxf(12.0f, dim * 0.14f));
    if (p >= 0.0f && p <= max_pos) {
        /* In-bounds: track macOS native momentum 1:1 with zero double-momentum */
        *vel = 0.0f;
        float next = p + move;
        if (next < 0.0f) {
            float excess = -next;
            *pos = -mf_rubber_band(excess, fmaxf(dim * 0.30f, 1.0f), 0.35f);
            if (*pos < -maxBounce) *pos = -maxBounce;
        } else if (next > max_pos) {
            float excess = next - max_pos;
            *pos = max_pos + mf_rubber_band(excess, fmaxf(dim * 0.30f, 1.0f), 0.35f);
            if (*pos > max_pos + maxBounce) *pos = max_pos + maxBounce;
        } else {
            *pos = next;
        }
    } else if (p < 0.0f) {
        /* Already overscrolled past top/left: cushion further push, let spring rebound freely */
        if (move < 0.0f) {
            float over = -p;
            float remain = fmaxf(0.0f, 1.0f - over / maxBounce);
            *pos = fmaxf(-maxBounce, p + move * remain * remain * 0.35f);
        } else {
            *pos = fminf(max_pos, p + move);
            if (*pos >= 0.0f) *vel = 0.0f;
        }
    } else {
        /* Already overscrolled past bottom/right */
        if (move > 0.0f) {
            float over = p - max_pos;
            float remain = fmaxf(0.0f, 1.0f - over / maxBounce);
            *pos = fminf(max_pos + maxBounce, p + move * remain * remain * 0.35f);
        } else {
            *pos = fmaxf(0.0f, p + move);
            if (*pos <= max_pos) *vel = 0.0f;
        }
    }
}

- (MfScrollAreaInfo)beginScrollArea:(const char *)wid
                               rect:(simd_float4)viewport
                        contentSize:(simd_float2)contentSize
                              state:(MfScrollView *)state {
    return [self beginScrollArea:wid rect:viewport cornerRadius:0.0f contentSize:contentSize state:state];
}

- (MfScrollAreaInfo)beginScrollArea:(const char *)wid
                               rect:(simd_float4)viewport
                       cornerRadius:(float)radius
                        contentSize:(simd_float2)contentSize
                              state:(MfScrollView *)state {
    const char *safeWid = wid ? wid : "scroll_area";
    uint64_t h = mf_fnv1a(safeWid, strlen(safeWid), 0x5C8011ULL);
    MfWidgetAnimState *st = [self stateForHash:h initVal:0.0f];

    float vw = fmaxf(1.0f, viewport.z);
    float vh = fmaxf(1.0f, viewport.w);
    float cw = fmaxf(vw, contentSize.x);
    float ch = fmaxf(vh, contentSize.y);

    MfScrollView *sv = state;
    if (sv) {
        if (sv->decel_rate <= 0.0f && sv->rubber_omega <= 0.0f) {
            mf_scroll_view_init(sv, vw, vh, cw, ch);
        } else {
            mf_scroll_view_set_bounds(sv, vw, vh, cw, ch);
        }
    } else {
        sv = [self _internalScrollViewForHash:h viewportW:vw viewportH:vh contentW:cw contentH:ch];
        mf_scroll_view_set_bounds(sv, vw, vh, cw, ch);
    }

    float maxX = fmaxf(0.0f, sv->content_w - sv->viewport_w);
    float maxY = fmaxf(0.0f, sv->content_h - sv->viewport_h);

    BOOL overlayBlocked = (_overlayActivePrev && !_overlayMode);
    BOOL hov = [self hitTestRect:viewport];

    /* Vertical & horizontal overlay scrollbar geometry & thumb dragging */
    uint64_t dragVId = h ^ 0x5C8011BA5ULL;
    uint64_t dragHId = h ^ 0x5C8011BA6ULL;
    BOOL draggingV = (_activeDragId == dragVId && _mouseDown);
    BOOL draggingH = (_activeDragId == dragHId && _mouseDown);
    BOOL releasedV = (_releasedDragId == dragVId && _mouseJustReleased && !_releaseConsumed);
    BOOL releasedH = (_releasedDragId == dragHId && _mouseJustReleased && !_releaseConsumed);

    simd_float4 sbHitV = simd_make_float4(viewport.x + vw - 16.0f, viewport.y, 16.0f, vh);
    simd_float4 sbHitH = simd_make_float4(viewport.x, viewport.y + vh - 16.0f, vw - (maxY > 0.5f ? 16.0f : 0.0f), 16.0f);
    BOOL hovBarV = (maxY > 0.5f) && hov && ptInRect(_mouse, sbHitV);
    BOOL hovBarH = (maxX > 0.5f) && hov && ptInRect(_mouse, sbHitH);
    BOOL pressBarV = (maxY > 0.5f) && _mouseJustPressed && !_pressConsumed &&
                     [self hitTestPoint:_mouseDownPos rect:viewport] && ptInRect(_mouseDownPos, sbHitV);
    BOOL pressBarH = (maxX > 0.5f) && _mouseJustPressed && !_pressConsumed && !pressBarV &&
                     [self hitTestPoint:_mouseDownPos rect:viewport] && ptInRect(_mouseDownPos, sbHitH);

    if (maxY > 0.5f) {
        float trackY = viewport.y + 4.0f;
        float trackH = fmaxf(12.0f, vh - 8.0f - (maxX > 0.5f ? 10.0f : 0.0f));
        float thumbH = fminf(trackH, fmaxf(28.0f, trackH * (vh / fmaxf(vh, sv->content_h))));
        float availV = fmaxf(1.0f, trackH - thumbH);
        float thumbY = trackY + mf_ui_clamp01(sv->y / maxY) * availV;

        BOOL applyV = draggingV || releasedV;
        if (pressBarV) {
            if ((float)_mouseDownPos.y >= thumbY && (float)_mouseDownPos.y <= thumbY + thumbH) {
                _scrollThumbGrabOffset = (float)_mouseDownPos.y - thumbY;
            } else {
                _scrollThumbGrabOffset = thumbH * 0.5f;
            }
            applyV = YES;
            _pressConsumed = YES; /* Prevent click-through to content under scrollbar */
            if (_mouseDown) {
                _activeDragId = dragVId;
                draggingV = YES;
            } else {
                _dragConsumedRelease = YES;
                _releaseConsumed = YES;
            }
        } else if (releasedV) {
            _releaseConsumed = YES;
        }
        if (applyV) {
            NSPoint samplePt = (pressBarV || draggingV)
                ? (_mouseDown ? _mouse : (_mouseJustReleased ? _mouseUpPos : _mouseDownPos))
                : _mouseUpPos;
            float norm = mf_ui_clamp01(((float)samplePt.y - _scrollThumbGrabOffset - trackY) / availV);
            sv->y = norm * maxY;
            sv->vy = 0.0f;
            sv->has_target_y = false;
            sv->dragging = false;
            sv->active = (fabsf(sv->vx) > 1.0f || sv->has_target_x || sv->x < 0.0f || sv->x > maxX);
            _needsAnim = YES;
        }
    }

    if (maxX > 0.5f) {
        float trackX = viewport.x + 4.0f;
        float trackW = fmaxf(12.0f, vw - 8.0f - (maxY > 0.5f ? 10.0f : 0.0f));
        float thumbW = fminf(trackW, fmaxf(28.0f, trackW * (vw / fmaxf(vw, sv->content_w))));
        float availH = fmaxf(1.0f, trackW - thumbW);
        float thumbX = trackX + mf_ui_clamp01(sv->x / maxX) * availH;

        BOOL applyH = draggingH || releasedH;
        if (pressBarH) {
            if ((float)_mouseDownPos.x >= thumbX && (float)_mouseDownPos.x <= thumbX + thumbW) {
                _scrollThumbGrabOffset = (float)_mouseDownPos.x - thumbX;
            } else {
                _scrollThumbGrabOffset = thumbW * 0.5f;
            }
            applyH = YES;
            _pressConsumed = YES;
            if (_mouseDown) {
                _activeDragId = dragHId;
                draggingH = YES;
            } else {
                _dragConsumedRelease = YES;
                _releaseConsumed = YES;
            }
        } else if (releasedH) {
            _releaseConsumed = YES;
        }
        if (applyH) {
            NSPoint samplePt = (pressBarH || draggingH)
                ? (_mouseDown ? _mouse : (_mouseJustReleased ? _mouseUpPos : _mouseDownPos))
                : _mouseUpPos;
            float norm = mf_ui_clamp01(((float)samplePt.x - _scrollThumbGrabOffset - trackX) / availH);
            sv->x = norm * maxX;
            sv->vx = 0.0f;
            sv->has_target_x = false;
            sv->dragging = false;
            sv->active = (fabsf(sv->vy) > 1.0f || sv->has_target_y || sv->y < 0.0f || sv->y > maxY);
            _needsAnim = YES;
        }
    }

    if (hovBarV || hovBarH || draggingV || draggingH) {
        _anyHover = YES;
    }

    if (!overlayBlocked && _activeScrollGestureWid == h) {
        _activeScrollSeenFrame = YES;
    }

    /* Native macOS trackpad phase + momentum latching, and calibrated discrete wheel routing */
    BOOL scrollable = (maxX > 0.5f || maxY > 0.5f);
    BOOL scrollTargetMatch = !overlayBlocked && scrollable && _hasScrollEvent &&
                             ((_activeScrollGestureWid == h) ||
                              (_activeScrollGestureWid == 0 && [self hitTestPoint:_scrollPos rect:viewport]));
    if (scrollTargetMatch) {
        if (_scrollHasRichEvent) {
            if (_scrollGestureTouching || (_scrollGestureEnded && !_scrollGestureInMomentum)) {
                _activeScrollGestureWid = h;
                _activeScrollSeenFrame = YES;
                float moveX = (maxX > 0.5f) ? (-_scrollDeltaX) : 0.0f;
                float moveY = (maxY > 0.5f) ? (-_scrollDeltaY) : 0.0f;
                if (_reducedMotion) {
                    sv->x = fmaxf(0.0f, fminf(maxX, sv->x + moveX));
                    sv->y = fmaxf(0.0f, fminf(maxY, sv->y + moveY));
                    sv->vx = 0.0f; sv->vy = 0.0f;
                    sv->has_target_x = false; sv->has_target_y = false;
                    sv->dragging = false; sv->active = false;
                } else {
                    if (_scrollGestureBegan || !sv->dragging) {
                        mf_scroll_view_drag_begin(sv);
                    }
                    if (moveX != 0.0f || moveY != 0.0f) {
                        /* Pass dt = 0.0f so drag_move keeps vx/vy == 0; macOS supplies native momentumPhase */
                        mf_scroll_view_drag_move(sv, moveX, moveY, 0.0f);
                        st->press_t = 1.15f;
                    }
                    if (_scrollGestureEnded || !_scrollGestureTouching) {
                        mf_scroll_view_drag_end(sv, 0.0f, 0.0f);
                    }
                }
                _scrollDeltaX = 0.0f;
                _scrollDeltaY = 0.0f;
                _hasScrollEvent = NO;
                _needsAnim = YES;
            } else if (_scrollGestureInMomentum || _scrollMomentumEnded) {
                _activeScrollGestureWid = h;
                _activeScrollSeenFrame = YES;
                if (sv->dragging) {
                    mf_scroll_view_drag_end(sv, 0.0f, 0.0f);
                }
                float moveX = (maxX > 0.5f) ? (-_scrollDeltaX) : 0.0f;
                float moveY = (maxY > 0.5f) ? (-_scrollDeltaY) : 0.0f;
                if (moveX != 0.0f || moveY != 0.0f) {
                    mf_ui_apply_momentum_axis(&sv->x, &sv->vx, &sv->has_target_x, maxX, vw, moveX, _reducedMotion ? true : false);
                    mf_ui_apply_momentum_axis(&sv->y, &sv->vy, &sv->has_target_y, maxY, vh, moveY, _reducedMotion ? true : false);
                    if (!_reducedMotion && (sv->x < 0.0f || sv->x > maxX || sv->y < 0.0f || sv->y > maxY)) {
                        sv->active = true;
                    }
                    st->press_t = 1.15f;
                    _needsAnim = YES;
                }
                _scrollDeltaX = 0.0f;
                _scrollDeltaY = 0.0f;
                _hasScrollEvent = NO;
            } else if (!_scrollIsPrecise) {
                /* Discrete notched mouse wheel: scale line deltas (~28pt/notch), wall-clamped at edges */
                float rawDx = _scrollDeltaX;
                float rawDy = _scrollDeltaY;
                BOOL reroutedYtoX = (maxY <= 0.5f && maxX > 0.5f && rawDx == 0.0f && rawDy != 0.0f);
                if (reroutedYtoX) {
                    rawDx = rawDy;
                    rawDy = 0.0f;
                }
                float stepX = (maxX > 0.5f) ? (-rawDx) : 0.0f;
                float stepY = (maxY > 0.5f) ? (-rawDy) : 0.0f;
                if ((sv->x <= 0.0f && stepX < 0.0f) || (sv->x >= maxX && stepX > 0.0f)) stepX = 0.0f;
                if ((sv->y <= 0.0f && stepY < 0.0f) || (sv->y >= maxY && stepY > 0.0f)) stepY = 0.0f;
                if (stepX != 0.0f || stepY != 0.0f) {
                    if (_reducedMotion) {
                        sv->x = fmaxf(0.0f, fminf(maxX, sv->x + stepX * 28.0f));
                        sv->y = fmaxf(0.0f, fminf(maxY, sv->y + stepY * 28.0f));
                        sv->vx = 0.0f; sv->vy = 0.0f; sv->active = false;
                    } else {
                        mf_scroll_view_wheel(sv, stepX * 7.0f, stepY * 7.0f, stepX * 110.0f, stepY * 110.0f);
                    }
                    st->press_t = 1.15f;
                    _needsAnim = YES;
                }
                if (stepX != 0.0f) {
                    if (reroutedYtoX) _scrollDeltaY = 0.0f;
                    else _scrollDeltaX = 0.0f;
                }
                if (stepY != 0.0f) _scrollDeltaY = 0.0f;
                if (_scrollDeltaX == 0.0f && _scrollDeltaY == 0.0f) _hasScrollEvent = NO;
            } else {
                /* Phaseless smooth/precise scroll device: 1:1 direct delta without double momentum */
                float moveX = (maxX > 0.5f) ? (-_scrollDeltaX) : 0.0f;
                float moveY = (maxY > 0.5f) ? (-_scrollDeltaY) : 0.0f;
                if (moveX != 0.0f || moveY != 0.0f) {
                    sv->x = fmaxf(0.0f, fminf(maxX, sv->x + moveX));
                    sv->y = fmaxf(0.0f, fminf(maxY, sv->y + moveY));
                    sv->vx = 0.0f; sv->vy = 0.0f;
                    sv->has_target_x = false; sv->has_target_y = false;
                    sv->active = false;
                    if (moveX != 0.0f) _scrollDeltaX = 0.0f;
                    if (moveY != 0.0f) _scrollDeltaY = 0.0f;
                    if (_scrollDeltaX == 0.0f && _scrollDeltaY == 0.0f) _hasScrollEvent = NO;
                    st->press_t = 1.15f;
                    _needsAnim = YES;
                }
            }
        } else {
            /* Legacy API fallback (onScrollDeltaX:deltaY:at: without phase/precision info) */
            float moveX = (maxX > 0.5f) ? (-_scrollDeltaX) : 0.0f;
            float moveY = (maxY > 0.5f) ? (-_scrollDeltaY) : 0.0f;
            if ((sv->x <= 0.0f && moveX < 0.0f) || (sv->x >= maxX && moveX > 0.0f)) moveX = 0.0f;
            if ((sv->y <= 0.0f && moveY < 0.0f) || (sv->y >= maxY && moveY > 0.0f)) moveY = 0.0f;
            if (moveX != 0.0f || moveY != 0.0f) {
                if (_reducedMotion) {
                    sv->x = fmaxf(0.0f, fminf(maxX, sv->x + moveX));
                    sv->y = fmaxf(0.0f, fminf(maxY, sv->y + moveY));
                    sv->vx = 0.0f; sv->vy = 0.0f; sv->active = false;
                } else {
                    mf_scroll_view_wheel(sv, moveX, moveY, moveX * 4.0f, moveY * 4.0f);
                }
                if (moveX != 0.0f) _scrollDeltaX = 0.0f;
                if (moveY != 0.0f) _scrollDeltaY = 0.0f;
                if (_scrollDeltaX == 0.0f && _scrollDeltaY == 0.0f) _hasScrollEvent = NO;
                st->press_t = 1.15f;
                _needsAnim = YES;
            }
        }
    }

    /* Safety cleanup: release stale touch drag if fingers lifted without an event reaching us or overlay opened */
    if (sv->dragging && (overlayBlocked || !_scrollGestureTouching || _activeScrollGestureWid != h)) {
        mf_scroll_view_drag_end(sv, 0.0f, 0.0f);
        _needsAnim = YES;
    }

    /* Step momentum & rubber-band bounce physics */
    BOOL physActive = false;
    if (_reducedMotion) {
        sv->x = fmaxf(0.0f, fminf(maxX, sv->x));
        sv->y = fmaxf(0.0f, fminf(maxY, sv->y));
        sv->vx = 0.0f; sv->vy = 0.0f; sv->active = false;
    } else {
        physActive = mf_scroll_view_step(sv, _dt) ? YES : NO;
        if (physActive) {
            _needsAnim = YES;
            st->press_t = fmaxf(st->press_t, 0.85f);
        }
    }

    /* Auto-fading macOS-style overlay scrollbar animation */
    if (hovBarV || hovBarH || draggingV || draggingH) {
        st->press_t = 1.0f;
    } else if (st->press_t > 0.0f) {
        st->press_t = fmaxf(0.0f, st->press_t - _dt);
        if (st->press_t > 0.0f) _needsAnim = YES;
    }

    float baseAlpha = (_highContrast && (maxY > 0.5f || maxX > 0.5f)) ? 0.45f : 0.0f;
    float targetAlpha = (st->press_t > 0.0f || physActive || draggingV || draggingH) ? 1.0f : baseAlpha;
    float prevAlpha = st->value;
    if (_reducedMotion) {
        st->value = targetAlpha; st->vel = 0.0f;
    } else {
        mf_spring_critical_step(&st->value, &st->vel, targetAlpha, 16.0f, _dt);
    }
    if (fabsf(st->value - prevAlpha) > 0.002f || fabsf(st->vel) > 0.01f) _needsAnim = YES;

    float targetBarHov = (hovBarV || hovBarH || draggingV || draggingH) ? 1.0f : 0.0f;
    float prevBarHov = st->hover_t;
    st->hover_t += (targetBarHov - st->hover_t) * fminf(1.0f, _dt * 22.0f);
    if (fabsf(st->hover_t - prevBarHov) > 0.002f) _needsAnim = YES;

    /* Push Metal hardware scissor (+ optional SDF rounded-corner clip) & track active scroll frame */
    simd_float4 effClip = viewport;
    if (_scrollDepth > 0) {
        effClip = mf_ui_rect_intersect(_scrollStack[_scrollDepth - 1].clipViewport, viewport);
    }
    bool useRounded = (radius > 0.01f);
    if (_scrollDepth < MF_MAX_CLIP_STACK) {
        if (useRounded) {
            [_gfx pushRoundedClipRect:viewport radius:radius];
        } else {
            [_gfx pushClipRect:viewport];
        }
        _scrollStack[_scrollDepth++] = (MfActiveScrollFrame){
            .viewport        = viewport,
            .clipViewport    = effClip,
            .scrollX         = sv->x,
            .scrollY         = sv->y,
            .maxScrollX      = maxX,
            .maxScrollY      = maxY,
            .contentW        = sv->content_w,
            .contentH        = sv->content_h,
            .barAlpha        = mf_ui_clamp01(st->value),
            .barHoverV       = (hovBarV || draggingV) ? st->hover_t : 0.0f,
            .barHoverH       = (hovBarH || draggingH) ? st->hover_t : 0.0f,
            .draggingV       = draggingV ? true : false,
            .draggingH       = draggingH ? true : false,
            .usesRoundedClip = useRounded
        };
    } else {
        _scrollOverflow++;
        mf_safety_record_fault(MF_FAULT_BOUNDS_GUARD);
    }

    MfScrollAreaInfo info;
    info.viewport     = (MfRect){ viewport.x, viewport.y, vw, vh };
    info.content_rect = (MfRect){ viewport.x - sv->x, viewport.y - sv->y, sv->content_w, sv->content_h };
    info.scroll_x     = sv->x;
    info.scroll_y     = sv->y;
    info.max_scroll_x = maxX;
    info.max_scroll_y = maxY;
    info.is_hovered   = hov ? true : false;
    info.is_scrolling = (physActive || sv->dragging || _activeScrollGestureWid == h || draggingV || draggingH) ? true : false;
    return info;
}

- (void)endScrollArea {
    if (_scrollOverflow > 0) {
        _scrollOverflow--;
        return;
    }
    if (_scrollDepth <= 0) {
        mf_safety_record_fault(MF_FAULT_UNBALANCED_SCOPE);
        return;
    }
    MfActiveScrollFrame f = _scrollStack[--_scrollDepth];

    /* Draw macOS-style overlay scrollbars inside the hardware clip rect (on top of scrolled content) */
    if (f.barAlpha > 0.01f) {
        simd_float4 baseThumb = _theme.dark
            ? simd_make_float4(0.82f, 0.87f, 0.95f, 0.36f)
            : simd_make_float4(0.08f, 0.12f, 0.22f, 0.32f);
        simd_float4 activeThumb = _theme.dark
            ? mf_ui_color_mix(mf_rgba(0xCBD5E1, 0.72f), _theme.accent, 0.35f)
            : mf_ui_color_mix(mf_rgba(0x334155, 0.68f), _theme.accent, 0.35f);

        if (f.maxScrollY > 0.5f) {
            float hovT = f.draggingV ? 1.0f : f.barHoverV;
            float thick = 5.5f + hovT * 2.5f;
            float trackY = f.viewport.y + 4.0f;
            float trackH = fmaxf(12.0f, f.viewport.w - 8.0f - (f.maxScrollX > 0.5f ? 10.0f : 0.0f));
            float baseThumbH = fminf(trackH, fmaxf(28.0f, trackH * (f.viewport.w / fmaxf(f.viewport.w, f.contentH))));

            /* Subtle macOS rubber-band thumb compression during overscroll */
            float over = 0.0f;
            if (f.scrollY < 0.0f) over = -f.scrollY;
            else if (f.scrollY > f.maxScrollY) over = f.scrollY - f.maxScrollY;
            float thumbH = fmaxf(16.0f, baseThumbH - over * 0.28f);
            float normY = mf_ui_clamp01(f.scrollY / f.maxScrollY);
            float thumbY = trackY + normY * fmaxf(0.0f, trackH - thumbH);
            float thumbX = f.viewport.x + f.viewport.z - thick - 3.5f;

            if (hovT > 0.05f) {
                simd_float4 trackBg = _theme.dark
                    ? simd_make_float4(1, 1, 1, 0.06f * hovT * f.barAlpha)
                    : simd_make_float4(0, 0, 0, 0.05f * hovT * f.barAlpha);
                [_gfx drawRoundedRect:simd_make_float4(thumbX - 1.5f, trackY - 1.0f, thick + 3.0f, trackH + 2.0f)
                                 fill:trackBg border:simd_make_float4(0)
                               radius:(thick * 0.5f + 1.5f) borderWidth:0.0f
                                 clip:mf_no_clip() overlay:_overlayMode];
            }

            simd_float4 col = mf_ui_color_mix(baseThumb, activeThumb, hovT);
            col.w *= f.barAlpha;
            simd_float4 bord = _highContrast
                ? simd_make_float4(_theme.text_primary.x, _theme.text_primary.y, _theme.text_primary.z, 0.65f * f.barAlpha)
                : simd_make_float4(0);
            [_gfx drawRoundedRect:simd_make_float4(thumbX, thumbY, thick, thumbH)
                             fill:col border:bord radius:(thick * 0.5f)
                      borderWidth:(_highContrast ? 1.0f : 0.0f)
                             clip:mf_no_clip() overlay:_overlayMode];
        }

        if (f.maxScrollX > 0.5f) {
            float hovT = f.draggingH ? 1.0f : f.barHoverH;
            float thick = 5.5f + hovT * 2.5f;
            float trackX = f.viewport.x + 4.0f;
            float trackW = fmaxf(12.0f, f.viewport.z - 8.0f - (f.maxScrollY > 0.5f ? 10.0f : 0.0f));
            float baseThumbW = fminf(trackW, fmaxf(28.0f, trackW * (f.viewport.z / fmaxf(f.viewport.z, f.contentW))));

            float over = 0.0f;
            if (f.scrollX < 0.0f) over = -f.scrollX;
            else if (f.scrollX > f.maxScrollX) over = f.scrollX - f.maxScrollX;
            float thumbW = fmaxf(16.0f, baseThumbW - over * 0.28f);
            float normX = mf_ui_clamp01(f.scrollX / f.maxScrollX);
            float thumbX = trackX + normX * fmaxf(0.0f, trackW - thumbW);
            float thumbY = f.viewport.y + f.viewport.w - thick - 3.5f;

            simd_float4 col = mf_ui_color_mix(baseThumb, activeThumb, hovT);
            col.w *= f.barAlpha;
            [_gfx drawRoundedRect:simd_make_float4(thumbX, thumbY, thumbW, thick)
                             fill:col border:simd_make_float4(0) radius:(thick * 0.5f)
                      borderWidth:0.0f clip:mf_no_clip() overlay:_overlayMode];
        }
    }

    if (f.usesRoundedClip) [_gfx popRoundedClipRect];
    else [_gfx popClipRect];
}

/* =========================================================================
 * 12. O(1) Virtualized List Widget (100,000+ rows in O(visible_rows))
 * ========================================================================= */
- (MfVirtualListInfo)beginVirtualList:(const char *)wid
                                 rect:(simd_float4)viewport
                            rowHeight:(float)rowHeight
                           totalCount:(uint32_t)totalCount
                             overscan:(uint32_t)overscan
                                state:(MfScrollView *)state {
    float effRowH = fmaxf(1.0f, rowHeight);
    /* Pre-query total_content_h safely via Zig f64-guarded mf_layout_virtual_range */
    MfVirtualRange preRange = mf_layout_virtual_range(viewport.w, 0.0f, effRowH, totalCount, overscan);
    MfScrollAreaInfo scroll = [self beginScrollArea:wid
                                               rect:viewport
                                        contentSize:simd_make_float2(viewport.z, preRange.total_content_h)
                                              state:state];
    MfVirtualRange visRange = mf_layout_virtual_range(viewport.w, scroll.scroll_y, effRowH, totalCount, overscan);

    MfVirtualListInfo info;
    info.range       = visRange;
    info.scroll      = scroll;
    info.viewport    = scroll.viewport;
    info.row_height  = effRowH;
    info.total_count = totalCount;
    return info;
}

- (MfVirtualRowResult)virtualListRow:(const MfVirtualListInfo *)list
                               index:(uint32_t)rowIndex
                            selected:(int32_t *)selectedIndex
                               label:(const char *)a11yLabel {
    MfVirtualRowResult res;
    memset(&res, 0, sizeof(res));
    if (!list) return res;

    simd_float4 rr = mf_virtual_list_row_rect(list, rowIndex);
    res.rect = rr;
    uint64_t listSeed = 0x7187A115ULL;
    listSeed = mf_fnv1a(&list->viewport.x, sizeof(list->viewport.x), listSeed);
    listSeed = mf_fnv1a(&list->viewport.y, sizeof(list->viewport.y), listSeed);
    uint64_t rowId = mf_fnv1a(&rowIndex, sizeof(rowIndex), listSeed);
    [self trackPressForId:rowId rect:rr];
    BOOL hov = [self hitTestRect:rr];
    if (hov) _anyHover = YES;

    BOOL isSel = (selectedIndex != NULL && *selectedIndex == (int32_t)rowIndex);
    BOOL clicked = [self clickReleasedForId:rowId rect:rr];
    if (clicked && selectedIndex) {
        *selectedIndex = (int32_t)rowIndex;
        isSel = YES;
        if (_soundEnabled) mf_audio_play(MF_SFX_UI_TICK, 1.04f, 0.0f);
        if (_hapticsEnabled) mf_haptic_perform(MF_HAPTIC_ALIGNMENT);
    }

    /* Alternating zebra + perceptual Oklab hover/selection highlight */
    simd_float4 fill = simd_make_float4(0);
    simd_float4 bord = simd_make_float4(0);
    if (isSel) {
        fill = simd_make_float4(_theme.accent.x, _theme.accent.y, _theme.accent.z, _theme.dark ? 0.24f : 0.14f);
        bord = simd_make_float4(_theme.accent.x, _theme.accent.y, _theme.accent.z, _highContrast ? 0.85f : 0.40f);
    } else if (hov) {
        fill = mf_ui_color_mix(_theme.surface, _theme.pill, 0.85f);
    } else if ((rowIndex & 1u) != 0u) {
        fill = _theme.dark ? simd_make_float4(1, 1, 1, 0.025f) : simd_make_float4(0, 0, 0, 0.02f);
    }

    if (fill.w > 0.001f || bord.w > 0.001f) {
        simd_float4 insetR = simd_make_float4(rr.x + 4.0f, rr.y + 1.0f, fmaxf(2.0f, rr.z - 14.0f), fmaxf(2.0f, rr.w - 2.0f));
        [_gfx drawRoundedRect:insetR fill:fill border:bord radius:6.0f
                  borderWidth:(isSel ? [self borderW:1.0f] : 0.0f) clip:mf_no_clip() overlay:_overlayMode];
    }

    if (a11yLabel && *a11yLabel) {
        /* Only register rows intersecting viewport so A11y tree stays compact */
        if (rr.y + rr.w >= list->viewport.y && rr.y <= list->viewport.y + list->viewport.h) {
            [self registerA11yId:rowId role:MF_A11Y_BUTTON rect:rr label:a11yLabel
                       valueText:(isSel ? "Selected" : NULL) num:(float)rowIndex
                             min:0.0f max:(float)list->total_count checked:NO selected:isSel];
        }
    }

    res.hovered  = hov ? true : false;
    res.selected = isSel ? true : false;
    res.clicked  = clicked ? true : false;
    return res;
}

- (void)endVirtualList {
    [self endScrollArea];
}

/* =========================================================================
 * 13. Interactive Split-Pane Divider (mf_layout_split_pane + Resize Cursor)
 * ========================================================================= */
- (MfSplitPaneResult)splitDivider:(const char *)wid
                            outer:(MfRect)outer
                            ratio:(float *)ratio
                             minA:(float)minA
                             minB:(float)minB
                        thickness:(float)dividerThickness
                       horizontal:(BOOL)horizontal {
    const char *safeWid = wid ? wid : "split_divider";
    uint64_t h = mf_fnv1a(safeWid, strlen(safeWid), 0x59117D17ULL);
    float curRatio = ratio ? *ratio : 0.5f;
    float effThick = dividerThickness > 0.0f ? dividerThickness : 6.0f;

    MfSplitPaneResult res = mf_layout_split_pane(outer, curRatio, minA, minB, effThick, horizontal ? true : false);
    MfWidgetAnimState *st = [self stateForHash:h initVal:res.clamped_ratio];

    /* Generous 12pt hit zone centered on divider hairline */
    simd_float4 hitRect;
    if (horizontal) {
        float hw = fmaxf(res.divider.w, 12.0f);
        float cx = res.divider.x + res.divider.w * 0.5f;
        hitRect = simd_make_float4(cx - hw * 0.5f, res.divider.y, hw, res.divider.h);
    } else {
        float hh = fmaxf(res.divider.h, 12.0f);
        float cy = res.divider.y + res.divider.h * 0.5f;
        hitRect = simd_make_float4(res.divider.x, cy - hh * 0.5f, res.divider.w, hh);
    }

    BOOL hov = [self hitTestRect:hitRect];
    BOOL pressHov = _mouseJustPressed && !_pressConsumed && [self hitTestPoint:_mouseDownPos rect:hitRect];
    BOOL dragging = (_activeDragId == h && _mouseDown);
    BOOL released = (_releasedDragId == h && _mouseJustReleased && !_releaseConsumed);
    BOOL applyNow = dragging || released;
    if (pressHov) {
        applyNow = YES;
        _pressConsumed = YES;
        if (_mouseDown) {
            _activeDragId = h;
            dragging = YES;
        } else {
            _dragConsumedRelease = YES;
            _releaseConsumed = YES;
        }
        if (_hapticsEnabled) mf_haptic_perform(MF_HAPTIC_ALIGNMENT);
    } else if (released) {
        _releaseConsumed = YES;
    }
    if (applyNow && ratio) {
        NSPoint samplePt = (pressHov || dragging)
            ? (_mouseDown ? _mouse : (_mouseJustReleased ? _mouseUpPos : _mouseDownPos))
            : _mouseUpPos;
        float total = horizontal ? outer.w : outer.h;
        float avail = fmaxf(1.0f, total - effThick);
        float pos = horizontal
            ? ((float)samplePt.x - outer.x - effThick * 0.5f)
            : ((float)samplePt.y - outer.y - effThick * 0.5f);
        float newRatio = mf_ui_clamp01(pos / avail);
        res = mf_layout_split_pane(outer, newRatio, minA, minB, effThick, horizontal ? true : false);
        *ratio = res.clamped_ratio;
        _needsAnim = YES;
    }

    int32_t kstep = mf_a11y_consume_step(&_a11y, h);
    if (kstep != 0 && ratio) {
        float newRatio = mf_ui_clamp01(res.clamped_ratio + 0.05f * (float)kstep);
        res = mf_layout_split_pane(outer, newRatio, minA, minB, effThick, horizontal ? true : false);
        *ratio = res.clamped_ratio;
        if (_hapticsEnabled) mf_haptic_perform(MF_HAPTIC_LEVEL_CHANGE);
        _needsAnim = YES;
    } else if (ratio) {
        *ratio = res.clamped_ratio;
    }

    if (hov || dragging) {
        _desiredCursor = horizontal ? MF_CURSOR_RESIZE_LR : MF_CURSOR_RESIZE_UD;
    }

    /* Spring-animated hover/active highlight */
    float prevH = st->hover_t;
    float targetH = (hov || dragging) ? 1.0f : 0.0f;
    if (_reducedMotion) {
        st->hover_t = targetH; st->vel = 0.0f;
    } else {
        mf_spring_critical_step(&st->hover_t, &st->vel, targetH, 28.0f, _dt);
    }
    if (fabsf(st->hover_t - prevH) > 0.002f || fabsf(st->vel) > 0.01f) _needsAnim = YES;
    float ht = mf_ui_clamp01(st->hover_t);

    /* Crisp hairline + centered grab pill */
    simd_float4 lineCol = mf_ui_color_mix(_theme.border, _theme.accent, dragging ? 1.0f : (ht * 0.85f));
    float lineW = (_highContrast ? 1.5f : 1.0f) + ht * 1.0f;
    if (horizontal) {
        float cx = res.divider.x + res.divider.w * 0.5f;
        [_gfx drawRoundedRect:simd_make_float4(cx - lineW * 0.5f, res.divider.y, lineW, res.divider.h)
                         fill:lineCol border:simd_make_float4(0) radius:0.5f borderWidth:0.0f
                         clip:mf_no_clip() overlay:_overlayMode];
        float pillH = fminf(34.0f, res.divider.h * 0.35f);
        float pillW = 3.0f + ht * 1.5f;
        simd_float4 pillCol = mf_ui_color_mix(_theme.text_muted, _theme.accent, dragging ? 1.0f : ht);
        pillCol.w = 0.35f + ht * 0.65f;
        [_gfx drawRoundedRect:simd_make_float4(cx - pillW * 0.5f, res.divider.y + (res.divider.h - pillH) * 0.5f, pillW, pillH)
                         fill:pillCol border:simd_make_float4(0) radius:(pillW * 0.5f) borderWidth:0.0f
                         clip:mf_no_clip() overlay:_overlayMode];
    } else {
        float cy = res.divider.y + res.divider.h * 0.5f;
        [_gfx drawRoundedRect:simd_make_float4(res.divider.x, cy - lineW * 0.5f, res.divider.w, lineW)
                         fill:lineCol border:simd_make_float4(0) radius:0.5f borderWidth:0.0f
                         clip:mf_no_clip() overlay:_overlayMode];
        float pillW = fminf(34.0f, res.divider.w * 0.35f);
        float pillH = 3.0f + ht * 1.5f;
        simd_float4 pillCol = mf_ui_color_mix(_theme.text_muted, _theme.accent, dragging ? 1.0f : ht);
        pillCol.w = 0.35f + ht * 0.65f;
        [_gfx drawRoundedRect:simd_make_float4(res.divider.x + (res.divider.w - pillW) * 0.5f, cy - pillH * 0.5f, pillW, pillH)
                         fill:pillCol border:simd_make_float4(0) radius:(pillH * 0.5f) borderWidth:0.0f
                         clip:mf_no_clip() overlay:_overlayMode];
    }

    char pct[16];
    snprintf(pct, sizeof(pct), "%.0f%%", res.clamped_ratio * 100.0f);
    [self registerA11yId:h role:MF_A11Y_SLIDER rect:hitRect label:safeWid valueText:pct
                     num:(res.clamped_ratio * 100.0f) min:0.0f max:100.0f checked:NO selected:dragging];
    [self drawFocusRingForId:h rect:hitRect radius:4.0f];
    return res;
}

/* =========================================================================
 * 14. Spotlight-Style Command Palette (Spring Frosted Glass + Fuzzy Search)
 * ========================================================================= */
- (BOOL)beginCommandPalette:(const char *)wid
                       open:(BOOL *)open
                      state:(MfCommandPaletteState *)state
                      items:(const MfCommandItem *)items
                      count:(int)count
           outExecutedIndex:(int *)outExecutedIndex {
    if (outExecutedIndex) *outExecutedIndex = -1;
    BOOL isOpen = open ? *open : NO;
    const char *safeWid = wid ? wid : "command_palette";
    char searchWid[96];
    snprintf(searchWid, sizeof(searchWid), "%s#search", safeWid);
    uint64_t searchHash = mf_fnv1a(searchWid, strlen(searchWid), 0);

    MfWidgetAnimState *st = [self stateForId:safeWid initVal:(isOpen ? 1.0f : 0.0f)];
    float prev = st->value;
    BOOL wasVisible = (prev >= 0.02f);
    if (_reducedMotion) {
        st->value = isOpen ? 1.0f : 0.0f; st->vel = 0.0f;
    } else {
        mf_spring_critical_step(&st->value, &st->vel, isOpen ? 1.0f : 0.0f, 30.0f, _dt);
    }
    if (fabsf(st->value - prev) > 0.001f || fabsf(st->vel) > 0.01f) _needsAnim = YES;
    float a = mf_ui_clamp01(st->value);

    if (state) {
        if (isOpen && !state->was_open) {
            state->was_open = true;
            state->selected_index = 0;
            state->scroll.y = 0.0f;
            state->scroll.vy = 0.0f;
            _focusedInputId = searchHash;
            state->query.focused = true;
            state->query.blink_t = 0.0f;
            if (_a11y.prefs.voiceover_enabled) mf_a11y_announce("Command Palette opened");
            _needsAnim = YES;
        } else if (!isOpen && state->was_open) {
            state->was_open = false;
            if (_focusedInputId == searchHash) _focusedInputId = 0;
            state->query.focused = false;
        }
    }

    if (a < 0.02f) return NO;

    [self pushOverlayMode];
    _cmdPaletteDepth++;
    float vpW = _gfx.viewportWidth, vpH = _gfx.viewportHeight;

    /* Dimmed modal scrim */
    [_gfx drawRoundedRect:simd_make_float4(0, 0, vpW, vpH)
                     fill:simd_make_float4(0.01f, 0.02f, 0.06f, 0.48f * a)
                   border:simd_make_float4(0) radius:0.0f borderWidth:0.0f
                     clip:mf_no_clip() overlay:YES];

    /* Filter items into zero-allocation stack array sorted by fuzzy score */
    int matchIdx[MF_CMD_MAX_MATCHES];
    int matchScore[MF_CMD_MAX_MATCHES];
    int matchCount = 0;
    const char *qstr = (state && state->query.length > 0) ? state->query.text : "";

    if (items && count > 0) {
        for (int i = 0; i < count; i++) {
            int sc = mf_ui_fuzzy_match(qstr, items[i].title);
            if (items[i].subtitle && *items[i].subtitle) {
                int subSc = mf_ui_fuzzy_match(qstr, items[i].subtitle);
                if (subSc > 0) {
                    int weighted = subSc / 2;
                    if (weighted > sc) sc = weighted;
                    else if (sc > 0) sc += 10;
                }
            }
            if (sc <= 0) continue;

            /* Insertion sort into bounded top-K array */
            int pos = matchCount;
            if (matchCount < MF_CMD_MAX_MATCHES) {
                matchCount++;
            } else if (sc <= matchScore[MF_CMD_MAX_MATCHES - 1]) {
                continue;
            } else {
                pos = MF_CMD_MAX_MATCHES - 1;
            }
            while (pos > 0 && matchScore[pos - 1] < sc) {
                matchScore[pos] = matchScore[pos - 1];
                matchIdx[pos]   = matchIdx[pos - 1];
                pos--;
            }
            matchScore[pos] = sc;
            matchIdx[pos]   = i;
        }
    }

    int selIdx = state ? state->selected_index : 0;
    if (matchCount <= 0) selIdx = 0;
    else {
        if (selIdx < 0) selIdx = 0;
        if (selIdx >= matchCount) selIdx = matchCount - 1;
    }

    float rowH = 40.0f;
    float headerH = 54.0f;
    float footerH = 28.0f;
    int visRows = matchCount > 0 ? (matchCount < 7 ? matchCount : 7) : 1;
    float listH = (float)visRows * rowH + 8.0f;
    float baseW = fminf(560.0f, fmaxf(300.0f, vpW - 40.0f));
    float baseH = fminf(headerH + listH + footerH, fmaxf(160.0f, vpH - 80.0f));
    float sc = _reducedMotion ? 1.0f : (0.93f + 0.07f * a);
    float pw = baseW * sc;
    float ph = baseH * sc;
    float px = (vpW - pw) * 0.5f;
    float py = fmaxf(28.0f, fminf(vpH * 0.16f, (vpH - ph) * 0.5f));
    simd_float4 pr = simd_make_float4(px, py, pw, ph);

    /* Scrim click dismissal (ignore opening-frame tap-to-click) */
    if (isOpen && wasVisible && _mouseJustPressed && !_pressConsumed && !_releaseConsumed &&
        !ptInRect(_mouseDownPos, pr) && open) {
        *open = NO;
        _pressConsumed = YES;
        _releaseConsumed = YES;
        _dragConsumedRelease = YES;
        if (_focusedInputId == searchHash) _focusedInputId = 0;
        _needsAnim = YES;
    }

    /* Compute scrollable list geometry & sync state->scroll bounds BEFORE keyboard scroll_to */
    float effListH = fmaxf(rowH, pr.w - headerH - footerH);
    simd_float4 listRect = simd_make_float4(pr.x + 4.0f, pr.y + headerH + 2.0f, pr.z - 8.0f, effListH - 4.0f);
    float contentH = (float)(matchCount > 0 ? matchCount : 1) * rowH + 4.0f;
    if (state) {
        if (state->scroll.viewport_w <= 0.0f || state->scroll.viewport_h <= 0.0f) {
            mf_scroll_view_init(&state->scroll, listRect.z, listRect.w, listRect.z, contentH);
        } else {
            mf_scroll_view_set_bounds(&state->scroll, listRect.z, listRect.w, listRect.z, contentH);
        }
    }

    /* Keyboard navigation (Up/Down/Return/Esc) intercepted before textInput */
    if (isOpen && _lastKeyEvent && state) {
        uint16_t kc = _lastKeyEvent.keyCode;
        if (kc == 53) { /* Escape */
            if (open) *open = NO;
            if (_focusedInputId == searchHash) _focusedInputId = 0;
            _lastKeyEvent = nil;
            _needsAnim = YES;
        } else if (kc == 126) { /* Up Arrow */
            if (matchCount > 0) {
                selIdx = (selIdx - 1 + matchCount) % matchCount;
                state->selected_index = selIdx;
                float targetY = (float)selIdx * rowH;
                if (targetY < state->scroll.y) {
                    mf_scroll_view_scroll_to(&state->scroll, 0.0f, targetY, !_reducedMotion);
                } else if (targetY + rowH > state->scroll.y + listRect.w) {
                    mf_scroll_view_scroll_to(&state->scroll, 0.0f, targetY + rowH - listRect.w, !_reducedMotion);
                }
                if (_soundEnabled) mf_audio_play(MF_SFX_UI_TICK, 1.06f, 0.0f);
                if (_a11y.prefs.voiceover_enabled && items[matchIdx[selIdx]].title) {
                    mf_a11y_announce(items[matchIdx[selIdx]].title);
                }
            }
            _lastKeyEvent = nil;
            _needsAnim = YES;
        } else if (kc == 125) { /* Down Arrow */
            if (matchCount > 0) {
                selIdx = (selIdx + 1) % matchCount;
                state->selected_index = selIdx;
                float targetY = (float)selIdx * rowH;
                if (targetY + rowH > state->scroll.y + listRect.w) {
                    mf_scroll_view_scroll_to(&state->scroll, 0.0f, targetY + rowH - listRect.w, !_reducedMotion);
                } else if (targetY < state->scroll.y) {
                    mf_scroll_view_scroll_to(&state->scroll, 0.0f, targetY, !_reducedMotion);
                }
                if (_soundEnabled) mf_audio_play(MF_SFX_UI_TICK, 0.96f, 0.0f);
                if (_a11y.prefs.voiceover_enabled && items[matchIdx[selIdx]].title) {
                    mf_a11y_announce(items[matchIdx[selIdx]].title);
                }
            }
            _lastKeyEvent = nil;
            _needsAnim = YES;
        } else if (kc == 36 || kc == 76) { /* Return / Keypad Enter */
            if (matchCount > 0) {
                if (outExecutedIndex) *outExecutedIndex = matchIdx[selIdx];
                if (open) *open = NO;
                if (_focusedInputId == searchHash) _focusedInputId = 0;
                if (_soundEnabled) mf_audio_play(MF_SFX_SUCCESS_CHIME, 1.0f, 0.0f);
                if (_hapticsEnabled) mf_haptic_perform(MF_HAPTIC_GENERIC);
            }
            _lastKeyEvent = nil;
            _needsAnim = YES;
        }
    }
    if (state) state->selected_index = selIdx;

    /* VoiceOver dialog registration */
    [self registerA11yId:st->id role:MF_A11Y_DIALOG rect:pr label:"Command Palette"
               valueText:(state && state->query.length > 0 ? state->query.text : NULL)
                     num:(float)matchCount min:0.0f max:(float)count checked:NO selected:YES];

    /* Soft shadow + Real-Time Dual-Kawase GPU Backdrop Blur shell (opaque fallback for highContrast) */
    MfRectStyle sh = {
        .fill = simd_make_float4(0.01f, 0.02f, 0.06f, (_theme.dark ? 0.58f : 0.24f) * a),
        .secondary = simd_make_float4(0), .border = simd_make_float4(0),
        .radius = 14.0f, .border_width = 0.0f, .softness = 1.0f,
        .mode = MF_MAT_SHADOW, .extra = simd_make_float4(22.0f, 0, 0, 0)
    };
    [_gfx drawRect:simd_make_float4(pr.x, pr.y + 8.0f, pr.z, pr.w) style:sh clip:mf_no_clip() overlay:YES];

    if (!_highContrast) {
        simd_float4 blurTint = _theme.dark ? mf_rgba(0x0B1222, 0.64f) : mf_rgba(0xF8FAFC, 0.72f);
        [_gfx drawBackdropBlurRect:pr radius:14.0f tint:blurTint blurStrength:2.1f];
        if (!_theme.dark) {
            [_gfx drawRoundedRect:pr fill:simd_make_float4(0)
                           border:simd_make_float4(0.06f, 0.09f, 0.16f, 0.14f * a)
                           radius:14.0f borderWidth:1.0f clip:mf_no_clip() overlay:YES];
        }
    } else {
        simd_float4 hcBg = simd_make_float4(_theme.surface.x, _theme.surface.y, _theme.surface.z, a);
        [_gfx drawRoundedRect:pr fill:hcBg border:_theme.accent
                       radius:14.0f borderWidth:[self borderW:1.5f] clip:mf_no_clip() overlay:YES];
    }

    /* Integrated search input row */
    [_gfx drawText:"⌘" x:(pr.x + 22.0f) y:(pr.y + headerH * 0.5f) align:MF_ALIGN_CENTER
              font:MF_FONT_SANS size:16.0f bold:YES color:_theme.accent alpha:a
              clip:mf_no_clip() overlay:YES];
    if (state) {
        if (isOpen) _focusedInputId = searchHash;
        simd_float4 inputR = simd_make_float4(pr.x + 38.0f, pr.y + 11.0f, pr.z - 52.0f, 32.0f);
        if ([self textInput:"Search commands..." id:searchWid rect:inputR state:&state->query]) {
            state->selected_index = 0;
            selIdx = 0;
            mf_scroll_view_scroll_to(&state->scroll, 0.0f, 0.0f, false);
        }
        if (isOpen) {
            _focusedInputId = searchHash;
            state->query.focused = true;
        }
    }

    /* Header separator */
    [_gfx drawRoundedRect:simd_make_float4(pr.x + 1.0f, pr.y + headerH, pr.z - 2.0f, 1.0f)
                     fill:_theme.border border:simd_make_float4(0) radius:0.0f borderWidth:0.0f
                     clip:mf_no_clip() overlay:YES];

    /* Hardware-clipped scrollable command results */
    char scrollWid[96];
    snprintf(scrollWid, sizeof(scrollWid), "%s#list", safeWid);

    MfScrollAreaInfo sa = [self beginScrollArea:scrollWid
                                           rect:listRect
                                    contentSize:simd_make_float2(listRect.z, contentH)
                                          state:(state ? &state->scroll : NULL)];

    if (matchCount == 0) {
        [_gfx drawText:"No matching commands" x:(listRect.x + listRect.z * 0.5f)
                     y:(listRect.y + listRect.w * 0.5f) align:MF_ALIGN_CENTER
                  font:MF_FONT_SANS size:[self scaledFont:12.5f] bold:NO color:_theme.text_muted
                 alpha:a clip:mf_no_clip() overlay:YES];
    } else {
        MfVirtualRange vr = mf_layout_virtual_range(listRect.w, sa.scroll_y, rowH, (uint32_t)matchCount, 1);
        for (uint32_t r = vr.first_idx; r < vr.last_idx; r++) {
            int origIdx = matchIdx[r];
            const MfCommandItem *it = &items[origIdx];
            float ry = listRect.y + vr.first_y_offset + (float)(r - vr.first_idx) * rowH + 2.0f;
            simd_float4 rowR = simd_make_float4(listRect.x + 6.0f, ry, listRect.z - 16.0f, rowH - 4.0f);

            uint64_t rowA11yId = mf_fnv1a(&origIdx, sizeof(origIdx), st->id ^ 0xC0AADULL);
            [self trackPressForId:rowA11yId rect:rowR];
            BOOL hov = [self hitTestRect:rowR];
            if (hov) _anyHover = YES;
            BOOL isSel = ((int)r == selIdx);
            if ([self clickReleasedForId:rowA11yId rect:rowR]) {
                if (outExecutedIndex) *outExecutedIndex = origIdx;
                if (open) *open = NO;
                if (_focusedInputId == searchHash) _focusedInputId = 0;
                if (_soundEnabled) mf_audio_play(MF_SFX_SUCCESS_CHIME, 1.0f, 0.0f);
                if (_hapticsEnabled) mf_haptic_perform(MF_HAPTIC_GENERIC);
            }

            if (isSel || hov) {
                simd_float4 rowFill = isSel
                    ? simd_make_float4(_theme.accent.x, _theme.accent.y, _theme.accent.z, (_theme.dark ? 0.26f : 0.15f) * a)
                    : mf_ui_color_mix(_theme.surface, _theme.pill, 0.85f);
                simd_float4 rowBord = isSel
                    ? simd_make_float4(_theme.accent.x, _theme.accent.y, _theme.accent.z, (_highContrast ? 0.9f : 0.45f) * a)
                    : simd_make_float4(0);
                [_gfx drawRoundedRect:rowR fill:rowFill border:rowBord radius:8.0f
                          borderWidth:(isSel ? [self borderW:1.0f] : 0.0f) clip:mf_no_clip() overlay:YES];
                if (isSel) {
                    [_gfx drawRoundedRect:simd_make_float4(rowR.x + 3.0f, rowR.y + 6.0f, 3.0f, rowR.w - 12.0f)
                                     fill:_theme.accent border:simd_make_float4(0) radius:1.5f borderWidth:0.0f
                                     clip:mf_no_clip() overlay:YES];
                }
            }

            float rightPad = 12.0f;
            if (it->shortcut && *it->shortcut) {
                float sw = [_gfx measureTextWidth:it->shortcut font:MF_FONT_MONO size:10.5f bold:YES] + 14.0f;
                float sx = rowR.x + rowR.z - sw - 8.0f;
                float sy = rowR.y + (rowR.w - 20.0f) * 0.5f;
                [_gfx drawRoundedRect:simd_make_float4(sx, sy, sw, 20.0f)
                                 fill:_theme.pill border:_theme.border radius:5.0f borderWidth:0.75f
                                 clip:mf_no_clip() overlay:YES];
                [_gfx drawText:it->shortcut x:(sx + sw * 0.5f) y:(sy + 10.0f) align:MF_ALIGN_CENTER
                          font:MF_FONT_MONO size:10.5f bold:YES color:_theme.text_muted alpha:a
                          clip:mf_no_clip() overlay:YES];
                rightPad = sw + 18.0f;
            }

            float textMaxW = fmaxf(40.0f, rowR.z - rightPad - 18.0f);
            BOOL hasSub = (it->subtitle && *it->subtitle);
            float titleY = hasSub ? (rowR.y + rowR.w * 0.34f) : (rowR.y + rowR.w * 0.5f);
            [_gfx drawTextClipped:(it->title ?: "") x:(rowR.x + 14.0f) y:titleY maxWidth:textMaxW
                             font:MF_FONT_SANS size:[self scaledFont:12.5f] bold:YES
                            color:_theme.text_primary alpha:a overlay:YES];
            if (hasSub) {
                [_gfx drawTextClipped:it->subtitle x:(rowR.x + 14.0f) y:(rowR.y + rowR.w * 0.72f) maxWidth:textMaxW
                                 font:MF_FONT_SANS size:[self scaledFont:10.5f] bold:NO
                                color:_theme.text_muted alpha:a overlay:YES];
            }

            [self registerA11yId:rowA11yId role:MF_A11Y_BUTTON rect:rowR label:(it->title ?: "Command")
                       valueText:it->shortcut num:(float)r min:0.0f max:(float)matchCount
                         checked:NO selected:isSel];
        }
    }
    [self endScrollArea];

    /* Footer hint bar */
    float fy = pr.y + pr.w - footerH;
    [_gfx drawRoundedRect:simd_make_float4(pr.x + 1.0f, fy, pr.z - 2.0f, 1.0f)
                     fill:_theme.border border:simd_make_float4(0) radius:0.0f borderWidth:0.0f
                     clip:mf_no_clip() overlay:YES];
    [_gfx drawText:"↑↓ Navigate · ↵ Run · Esc Close" x:(pr.x + 14.0f) y:(fy + footerH * 0.5f)
             align:MF_ALIGN_LEFT font:MF_FONT_MONO size:10.0f bold:NO color:_theme.text_muted
             alpha:a clip:mf_no_clip() overlay:YES];
    char cntBuf[32];
    snprintf(cntBuf, sizeof(cntBuf), "%d / %d", matchCount, count > 0 ? count : 0);
    [_gfx drawText:cntBuf x:(pr.x + pr.z - 14.0f) y:(fy + footerH * 0.5f)
             align:MF_ALIGN_RIGHT font:MF_FONT_MONO size:10.0f bold:YES color:_theme.text_muted
             alpha:a clip:mf_no_clip() overlay:YES];

    return YES;
}

- (void)endCommandPalette {
    if (_cmdPaletteDepth > 0) {
        _cmdPaletteDepth--;
        [self popOverlayMode];
    } else {
        mf_safety_record_fault(MF_FAULT_UNBALANCED_SCOPE);
    }
}

/* =========================================================================
 * 15. Card, Tooltip, Toast Queue, Slide-Over Drawer & Modal Dialog
 * ========================================================================= */
- (void)card:(simd_float4)r title:(const char *)title elevation:(float)elev {
    if (_hasStyleSpec) {
        if (!mf_ui_guard_rect(r)) return;
        MfBoxStyle box = mf_box_style_from_theme(&_styleSpec);
        if (elev <= 0.0f) {
            box.shadow_color.w = 0.0f;
            box.shadow_blur = 0.0f;
        } else if (!box.hard_shadow && box.shadow_blur > 0.0f) {
            box.shadow_blur = fmaxf(4.0f, box.shadow_blur * fminf(1.5f, elev / 10.0f));
        }
        /* Keep base-layer card children un-occluded: use MF_MATERIAL_GLASS on base layer, Dual-Kawase on overlay */
        if (box.material == MF_MATERIAL_BACKDROP_BLUR && !_overlayMode) {
            box.material = MF_MATERIAL_GLASS;
        }
        [self styledBox:r spec:&box];
        /* Subtle Cyberpunk HUD top accent bar */
        if (_styleSpec.preset_id == MF_STYLE_CYBERPUNK_HUD) {
            float barW = fminf(r.z * 0.36f, 96.0f);
            [_gfx drawRoundedRect:simd_make_float4(r.x + 1.5f, r.y + 1.0f, barW, 2.5f)
                             fill:mf_c4_to_f4(_styleSpec.accent) border:simd_make_float4(0)
                           radius:1.0f borderWidth:0.0f clip:mf_no_clip() overlay:_overlayMode];
        }
        if (title && *title) {
            [_gfx drawText:title x:(r.x + 16.0f) y:(r.y + 20.0f) align:MF_ALIGN_LEFT
                      font:(_styleSpec.preset_id == MF_STYLE_CYBERPUNK_HUD || _styleSpec.preset_id == MF_STYLE_TACTILE_HARDWARE ? MF_FONT_MONO : MF_FONT_SANS)
                      size:[self scaledFont:13.0f] bold:YES color:_theme.text_primary alpha:1.0f
                      clip:mf_no_clip() overlay:_overlayMode];
        }
        return;
    }
    [_gfx drawElevatedCard:r fill:_theme.surface border:_theme.border radius:12.0f
                 elevation:elev dark:_theme.dark clip:mf_no_clip() overlay:_overlayMode];
    if (title && *title) {
        [_gfx drawText:title x:(r.x + 16.0f) y:(r.y + 20.0f) align:MF_ALIGN_LEFT
                  font:MF_FONT_SANS size:13.0f bold:YES color:_theme.text_primary alpha:1.0f
                  clip:mf_no_clip() overlay:_overlayMode];
    }
}

- (void)setTooltip:(const char *)text forRect:(simd_float4)r {
    if (!text || !*text) return;
    if ([self hitTestRect:r]) {
        mf_ui_copy_str(_tooltipText, sizeof(_tooltipText), text);
        _tooltipAnchor = r;
        _hasTooltip = YES;
    }
}

- (void)drawActiveTooltip {
    if (!_hasTooltip) return;
    float tw = [_gfx measureTextWidth:_tooltipText font:MF_FONT_SANS size:11.0f bold:NO] + 20.0f;
    float th = 26.0f;
    float tx = fmaxf(8.0f, fminf(_gfx.viewportWidth - tw - 8.0f, _tooltipAnchor.x + _tooltipAnchor.z * 0.5f - tw * 0.5f));
    float ty = _tooltipAnchor.y - th - 6.0f;
    if (ty < 8.0f) ty = _tooltipAnchor.y + _tooltipAnchor.w + 6.0f;
    [_gfx drawElevatedCard:simd_make_float4(tx, ty, tw, th)
                      fill:(_theme.dark ? mf_rgba(0x1E293B, 0.96f) : mf_rgba(0x0F172A, 0.94f))
                    border:simd_make_float4(1, 1, 1, 0.12f) radius:7.0f elevation:6.0f
                      dark:YES clip:mf_no_clip() overlay:YES];
    [_gfx drawText:_tooltipText x:(tx + tw * 0.5f) y:(ty + th * 0.5f) align:MF_ALIGN_CENTER
              font:MF_FONT_SANS size:11.0f bold:NO color:mf_rgba(0xF8FAFC, 1.0f) alpha:1.0f
              clip:mf_no_clip() overlay:YES];
}

- (void)pushToast:(const char *)message accentHex:(uint32_t)hex duration:(float)sec {
    if (!message || !*message) return;
    int slot = -1;
    float maxAge = -1.0f;
    int oldestSlot = 0;
    for (int i = 0; i < MF_UI_MAX_TOASTS; i++) {
        if (!_toasts[i].active) { slot = i; break; }
        if (_toasts[i].age > maxAge) { maxAge = _toasts[i].age; oldestSlot = i; }
    }
    if (slot < 0) slot = oldestSlot;
    MfToast *t = &_toasts[slot];
    mf_ui_copy_str(t->message, sizeof(t->message), message);
    t->accent_hex = hex ? hex : 0x0284C7;
    t->age = 0.0f;
    t->duration = sec > 0.5f ? sec : 2.8f;
    t->slide = (MfSpring1D){ 0.0f, 0.0f };
    t->active = true;
    _needsAnim = YES;
}

- (void)drawToasts {
    float baseY = _gfx.viewportHeight - 54.0f;
    for (int i = 0; i < MF_UI_MAX_TOASTS; i++) {
        MfToast *t = &_toasts[i];
        if (!t->active) continue;
        float tw = fmaxf(200.0f, [_gfx measureTextWidth:t->message font:MF_FONT_SANS size:12.0f bold:YES] + 36.0f);
        float th = 38.0f;
        float tx = _gfx.viewportWidth - 20.0f - tw * t->slide.x;
        simd_float4 tr = simd_make_float4(tx, baseY, tw, th);
        simd_float4 acc = mf_rgba(t->accent_hex, 1.0f);
        [_gfx drawElevatedCard:tr fill:_theme.surface_elevated border:_theme.border
                        radius:9.0f elevation:8.0f dark:_theme.dark clip:mf_no_clip() overlay:YES];
        /* Left accent stripe */
        [_gfx drawRoundedRect:simd_make_float4(tx + 5.0f, baseY + 6.0f, 3.5f, th - 12.0f)
                         fill:acc border:simd_make_float4(0) radius:2.0f borderWidth:0.0f
                         clip:mf_no_clip() overlay:YES];
        [_gfx drawText:t->message x:(tx + 18.0f) y:(baseY + th * 0.5f - 1.0f) align:MF_ALIGN_LEFT
                  font:MF_FONT_SANS size:12.0f bold:YES color:_theme.text_primary alpha:1.0f
                  clip:mf_no_clip() overlay:YES];
        /* Bottom lifetime bar */
        float rem = fmaxf(0.0f, 1.0f - t->age / t->duration);
        [_gfx drawRoundedRect:simd_make_float4(tx + 8.0f, baseY + th - 4.0f, (tw - 16.0f) * rem, 2.0f)
                         fill:acc border:simd_make_float4(0) radius:1.0f borderWidth:0.0f
                         clip:mf_no_clip() overlay:YES];
        baseY -= (th + 10.0f);
    }
}

- (float)beginDrawer:(const char *)wid open:(BOOL *)open width:(float)width fromRight:(BOOL)fromRight {
    BOOL isOpen = open ? *open : NO;
    MfWidgetAnimState *st = [self stateForId:wid initVal:(isOpen ? 1.0f : 0.0f)];
    float prev = st->value;
    BOOL wasVisible = (prev >= 0.01f);
    if (_reducedMotion) { st->value = isOpen ? 1.0f : 0.0f; st->vel = 0.0f; }
    else mf_spring_critical_step(&st->value, &st->vel, isOpen ? 1.0f : 0.0f, 24.0f, _dt);
    if (fabsf(st->value - prev) > 0.001f || fabsf(st->vel) > 0.01f) _needsAnim = YES;
    float a = mf_ui_clamp01(st->value);
    if (a < 0.01f) return -9999.0f;

    [self pushOverlayMode];
    _drawerDepth++;
    float vpW = _gfx.viewportWidth, vpH = _gfx.viewportHeight;
    /* Dimmed backdrop */
    [_gfx drawRoundedRect:simd_make_float4(0, 0, vpW, vpH)
                     fill:simd_make_float4(0.01f, 0.02f, 0.06f, 0.44f * a)
                   border:simd_make_float4(0) radius:0.0f borderWidth:0.0f clip:mf_no_clip() overlay:YES];
    float dx = fromRight ? (vpW - width * a) : ((a - 1.0f) * width);
    simd_float4 dr = simd_make_float4(dx, 0, width, vpH);
    if (isOpen && wasVisible && _mouseJustPressed && !_pressConsumed && !_releaseConsumed &&
        !ptInRect(_mouseDownPos, dr) && open) {
        *open = NO;
        _pressConsumed = YES;
        _releaseConsumed = YES;
        _dragConsumedRelease = YES;
        _needsAnim = YES;
    }
    if (!_highContrast) {
        simd_float4 blurTint = _theme.dark ? mf_rgba(0x0B1324, 0.68f) : mf_rgba(0xF8FAFC, 0.76f);
        [_gfx drawBackdropBlurRect:dr radius:0.0f tint:blurTint blurStrength:2.2f];
        float edgeX = fromRight ? dr.x : (dr.x + dr.z - 1.0f);
        [_gfx drawRoundedRect:simd_make_float4(edgeX, 0.0f, 1.0f, vpH)
                         fill:_theme.border border:simd_make_float4(0)
                       radius:0.0f borderWidth:0.0f clip:mf_no_clip() overlay:YES];
    } else {
        [_gfx drawRoundedRect:dr fill:_theme.surface border:_theme.border
                       radius:0.0f borderWidth:[self borderW:1.5f] clip:mf_no_clip() overlay:YES];
    }
    return dx;
}

- (void)endDrawer {
    if (_drawerDepth > 0) {
        _drawerDepth--;
        [self popOverlayMode];
    } else {
        mf_safety_record_fault(MF_FAULT_UNBALANCED_SCOPE);
    }
}

- (BOOL)beginModal:(const char *)wid open:(BOOL *)open size:(simd_float2)sz title:(const char *)title
          outRect:(simd_float4 *)outRect {
    BOOL isOpen = open ? *open : NO;
    MfWidgetAnimState *st = [self stateForId:wid initVal:(isOpen ? 1.0f : 0.0f)];
    float prev = st->value;
    BOOL wasVisible = (prev >= 0.02f);
    if (_reducedMotion) { st->value = isOpen ? 1.0f : 0.0f; st->vel = 0.0f; }
    else mf_spring_critical_step(&st->value, &st->vel, isOpen ? 1.0f : 0.0f, 28.0f, _dt);
    if (fabsf(st->value - prev) > 0.001f || fabsf(st->vel) > 0.01f) _needsAnim = YES;
    float a = mf_ui_clamp01(st->value);
    if (a < 0.02f) return NO;

    [self pushOverlayMode];
    _modalDepth++;
    float vpW = _gfx.viewportWidth, vpH = _gfx.viewportHeight;
    [_gfx drawRoundedRect:simd_make_float4(0, 0, vpW, vpH)
                     fill:simd_make_float4(0.01f, 0.02f, 0.06f, 0.52f * a)
                   border:simd_make_float4(0) radius:0.0f borderWidth:0.0f clip:mf_no_clip() overlay:YES];

    float sc = 0.92f + 0.08f * a;
    float mw = sz.x * sc, mh = sz.y * sc;
    simd_float4 mr = simd_make_float4((vpW - mw) * 0.5f, (vpH - mh) * 0.5f, mw, mh);
    if (isOpen && wasVisible && _mouseJustPressed && !_pressConsumed && !_releaseConsumed &&
        !ptInRect(_mouseDownPos, mr) && open) {
        *open = NO;
        _pressConsumed = YES;
        _releaseConsumed = YES;
        _dragConsumedRelease = YES;
        _needsAnim = YES;
    }
    if (!_highContrast) {
        MfRectStyle sh = {
            .fill = simd_make_float4(0.01f, 0.02f, 0.06f, (_theme.dark ? 0.56f : 0.24f) * a),
            .secondary = simd_make_float4(0), .border = simd_make_float4(0),
            .radius = 14.0f, .border_width = 0.0f, .softness = 1.0f,
            .mode = MF_MAT_SHADOW, .extra = simd_make_float4(18.0f, 0, 0, 0)
        };
        [_gfx drawRect:simd_make_float4(mr.x, mr.y + 6.0f, mr.z, mr.w) style:sh clip:mf_no_clip() overlay:YES];
        simd_float4 blurTint = _theme.dark ? mf_rgba(0x0E172A, 0.66f) : mf_rgba(0xFFFFFF, 0.74f);
        [_gfx drawBackdropBlurRect:mr radius:14.0f tint:blurTint blurStrength:2.0f];
        if (!_theme.dark) {
            [_gfx drawRoundedRect:mr fill:simd_make_float4(0)
                           border:simd_make_float4(0.06f, 0.09f, 0.16f, 0.14f * a)
                           radius:14.0f borderWidth:1.0f clip:mf_no_clip() overlay:YES];
        }
    } else {
        [_gfx drawElevatedCard:mr fill:_theme.surface border:_theme.accent
                        radius:14.0f elevation:16.0f dark:_theme.dark clip:mf_no_clip() overlay:YES];
    }
    if (title && *title) {
        [_gfx drawText:title x:(mr.x + 20.0f) y:(mr.y + 24.0f) align:MF_ALIGN_LEFT
                  font:MF_FONT_SANS size:15.0f bold:YES color:_theme.text_primary alpha:a
                  clip:mf_no_clip() overlay:YES];
    }
    if (outRect) *outRect = mr;
    return YES;
}

- (void)endModal {
    if (_modalDepth > 0) {
        _modalDepth--;
        [self popOverlayMode];
    } else {
        mf_safety_record_fault(MF_FAULT_UNBALANCED_SCOPE);
    }
}

/* =========================================================================
 * 16. Declarative 2-Pass Zero-Alloc Flexbox Integration (MfFlexTree)
 * ========================================================================= */
- (void)flexReset {
    MfFlexTree *ft = [self _ensureFlexTree];
    if (!ft) return;
    mf_flex_reset(ft);
    mf_flex_set_backing_scale(ft, _gfx ? _gfx.backingScale : 2.0f);
}

- (uint32_t)flexAddNode:(const MfFlexStyle *)style parent:(uint32_t)parentId {
    MfFlexTree *ft = [self _ensureFlexTree];
    return ft ? mf_flex_add_node(ft, parentId, style) : MF_FLEX_INVALID;
}

- (void)flexSolveRoot:(uint32_t)rootId width:(float)width height:(float)height {
    MfFlexTree *ft = [self _ensureFlexTree];
    if (!ft) return;
    float scale = _gfx ? _gfx.backingScale : 2.0f;
    mf_flex_solve_ex(ft, rootId, 0.0f, 0.0f, width, height, scale);
}

- (void)flexSolveRoot:(uint32_t)rootId origin:(simd_float2)origin width:(float)width height:(float)height {
    MfFlexTree *ft = [self _ensureFlexTree];
    if (!ft) return;
    float scale = _gfx ? _gfx.backingScale : 2.0f;
    mf_flex_solve_ex(ft, rootId, origin.x, origin.y, width, height, scale);
}

- (simd_float4)flexRectForNode:(uint32_t)nodeId {
    if (!_flexTree) return simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f);
    MfRect r = mf_flex_get_rect(_flexTree, nodeId);
    return simd_make_float4(r.x, r.y, r.w, r.h);
}

/* =========================================================================
 * 17. Context-Scoped Chord Keymap Helper & Pending Chord Indicator Pill
 * ========================================================================= */
static MfKeyStroke mf_ui_keystroke_from_event(NSEvent *event) {
    MfKeyStroke ks = { .keycode = MF_KEY_NONE, .modifiers = MF_MOD_NONE };
    if (!event) return ks;

    NSEventModifierFlags mods = event.modifierFlags;
    if (mods & NSEventModifierFlagShift)   ks.modifiers |= MF_MOD_SHIFT;
    if (mods & NSEventModifierFlagControl) ks.modifiers |= MF_MOD_CTRL;
    if (mods & NSEventModifierFlagOption)  ks.modifiers |= MF_MOD_ALT;
    if (mods & NSEventModifierFlagCommand) ks.modifiers |= MF_MOD_CMD;

    uint16_t kc = event.keyCode;
    switch (kc) {
        case 36:  case 76: ks.keycode = MF_KEY_ENTER;     return ks;
        case 53:           ks.keycode = MF_KEY_ESCAPE;    return ks;
        case 48:           ks.keycode = MF_KEY_TAB;       return ks;
        case 51:           ks.keycode = MF_KEY_BACKSPACE; return ks;
        case 117:          ks.keycode = MF_KEY_DELETE;    return ks;
        case 49:           ks.keycode = MF_KEY_SPACE;     return ks;
        case 126:          ks.keycode = MF_KEY_UP;        return ks;
        case 125:          ks.keycode = MF_KEY_DOWN;      return ks;
        case 123:          ks.keycode = MF_KEY_LEFT;      return ks;
        case 124:          ks.keycode = MF_KEY_RIGHT;     return ks;
        case 115:          ks.keycode = MF_KEY_HOME;      return ks;
        case 119:          ks.keycode = MF_KEY_END;       return ks;
        case 116:          ks.keycode = MF_KEY_PAGE_UP;   return ks;
        case 121:          ks.keycode = MF_KEY_PAGE_DOWN; return ks;
        case 122:          ks.keycode = MF_KEY_F1;        return ks;
        case 120:          ks.keycode = MF_KEY_F2;        return ks;
        case 99:           ks.keycode = MF_KEY_F3;        return ks;
        case 118:          ks.keycode = MF_KEY_F4;        return ks;
        case 96:           ks.keycode = MF_KEY_F5;        return ks;
        case 97:           ks.keycode = MF_KEY_F6;        return ks;
        case 98:           ks.keycode = MF_KEY_F7;        return ks;
        case 100:          ks.keycode = MF_KEY_F8;        return ks;
        case 101:          ks.keycode = MF_KEY_F9;        return ks;
        case 109:          ks.keycode = MF_KEY_F10;       return ks;
        case 103:          ks.keycode = MF_KEY_F11;       return ks;
        case 111:          ks.keycode = MF_KEY_F12;       return ks;
        default: break;
    }

    NSString *chars = event.charactersIgnoringModifiers;
    if (chars.length > 0) {
        unichar ch = [chars characterAtIndex:0];
        if (ch >= 'a' && ch <= 'z') ch = (unichar)(ch - 'a' + 'A');
        if (ch >= 0x20 && ch <= 0x7E) {
            ks.keycode = (uint16_t)ch;
        }
    }
    return ks;
}

- (MfKeymapMatch)dispatchKeymap:(MfKeymap *)keymap
                        context:(const char *)context
                      outAction:(uint32_t *)outAction {
    if (outAction) *outAction = 0;
    if (!keymap || !_lastKeyEvent) return MF_KEYMAP_NO_MATCH;

    MfKeyStroke stroke = mf_ui_keystroke_from_event(_lastKeyEvent);
    if (stroke.keycode == MF_KEY_NONE) return MF_KEYMAP_NO_MATCH;

    uint64_t nowMs = (uint64_t)(CACurrentMediaTime() * 1000.0);
    uint32_t action = 0;
    MfKeymapMatch res = mf_keymap_dispatch(keymap, context ? context : "global", stroke, nowMs, &action);
    if (res == MF_KEYMAP_MATCHED) {
        if (outAction) *outAction = action;
        _lastKeyEvent = nil;
        _needsAnim = YES;
    } else if (res == MF_KEYMAP_PENDING_CHORD) {
        _lastKeyEvent = nil;
        _needsAnim = YES;
    }
    return res;
}

- (void)chordIndicator:(const MfKeymap *)keymap {
    if (!keymap || !_gfx) return;
    float cx = _gfx.viewportWidth * 0.5f;
    float by = _gfx.viewportHeight - 46.0f;
    [self chordIndicator:keymap at:simd_make_float2(cx, by)];
}

- (void)chordIndicator:(const MfKeymap *)keymap at:(simd_float2)origin {
    if (!keymap || !_gfx) return;
    uint64_t nowMs = (uint64_t)(CACurrentMediaTime() * 1000.0);
    if (!mf_keymap_is_pending(keymap, nowMs)) return;

    _needsAnim = YES;

    char strokeBuf[32];
    size_t slen = mf_keymap_format_stroke(keymap->pending_stroke, strokeBuf, sizeof(strokeBuf));
    if (slen == 0) snprintf(strokeBuf, sizeof(strokeBuf), "…");

    char badgeText[48];
    snprintf(badgeText, sizeof(badgeText), "%s …", strokeBuf);
    const char *hintText = "chord pending";

    float badgeW = [_gfx measureTextWidth:badgeText font:MF_FONT_MONO size:[self scaledFont:12.0f] bold:YES] + 16.0f;
    float hintW  = [_gfx measureTextWidth:hintText  font:MF_FONT_SANS size:[self scaledFont:11.0f] bold:NO];
    float pillW  = badgeW + hintW + 34.0f;
    float pillH  = 32.0f;
    float px     = fmaxf(12.0f, fminf(_gfx.viewportWidth - pillW - 12.0f, origin.x - pillW * 0.5f));
    float py     = fmaxf(12.0f, fminf(_gfx.viewportHeight - pillH - 12.0f, origin.y));
    simd_float4 pr = simd_make_float4(px, py, pillW, pillH);

    /* Soft shadow + Dual-Kawase backdrop blur pill */
    MfRectStyle sh = {
        .fill = simd_make_float4(0.01f, 0.02f, 0.06f, _theme.dark ? 0.48f : 0.20f),
        .secondary = simd_make_float4(0), .border = simd_make_float4(0),
        .radius = pillH * 0.5f, .border_width = 0.0f, .softness = 1.0f,
        .mode = MF_MAT_SHADOW, .extra = simd_make_float4(10.0f, 0, 0, 0)
    };
    [_gfx drawRect:simd_make_float4(px, py + 3.0f, pillW, pillH) style:sh clip:mf_no_clip() overlay:YES];

    if (!_highContrast) {
        simd_float4 tint = _theme.dark ? mf_rgba(0x0B1222, 0.68f) : mf_rgba(0xFFFFFF, 0.78f);
        [_gfx drawBackdropBlurRect:pr radius:(pillH * 0.5f) tint:tint blurStrength:1.8f];
        [_gfx drawRoundedRect:pr fill:simd_make_float4(0)
                       border:simd_make_float4(_theme.accent.x, _theme.accent.y, _theme.accent.z, 0.55f)
                       radius:(pillH * 0.5f) borderWidth:1.0f clip:mf_no_clip() overlay:YES];
    } else {
        [_gfx drawRoundedRect:pr fill:_theme.surface border:_theme.accent
                       radius:(pillH * 0.5f) borderWidth:[self borderW:1.5f] clip:mf_no_clip() overlay:YES];
    }

    /* Key badge chip inside pill */
    simd_float4 chipR = simd_make_float4(px + 6.0f, py + 5.0f, badgeW, pillH - 10.0f);
    [_gfx drawRoundedRect:chipR
                     fill:simd_make_float4(_theme.accent.x, _theme.accent.y, _theme.accent.z, _theme.dark ? 0.26f : 0.16f)
                   border:simd_make_float4(_theme.accent.x, _theme.accent.y, _theme.accent.z, 0.55f)
                   radius:((pillH - 10.0f) * 0.5f) borderWidth:0.8f clip:mf_no_clip() overlay:YES];
    [_gfx drawText:badgeText x:(chipR.x + chipR.z * 0.5f) y:(chipR.y + chipR.w * 0.5f)
             align:MF_ALIGN_CENTER font:MF_FONT_MONO size:[self scaledFont:12.0f] bold:YES
             color:_theme.accent alpha:1.0f clip:mf_no_clip() overlay:YES];
    [_gfx drawText:hintText x:(chipR.x + chipR.z + 9.0f) y:(py + pillH * 0.5f)
             align:MF_ALIGN_LEFT font:MF_FONT_SANS size:[self scaledFont:11.0f] bold:NO
             color:_theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:YES];

    /* Timeout countdown hairline along bottom edge */
    uint64_t timeout = keymap->chord_timeout_ms > 0 ? keymap->chord_timeout_ms : MF_KEYMAP_DEFAULT_TIMEOUT_MS;
    uint64_t elapsed = (nowMs >= keymap->pending_since_ms) ? (nowMs - keymap->pending_since_ms) : 0;
    float rem = mf_ui_clamp01(1.0f - (float)elapsed / (float)timeout);
    float barW = (pillW - 28.0f) * rem;
    if (barW > 2.0f) {
        [_gfx drawRoundedRect:simd_make_float4(px + 14.0f, py + pillH - 3.0f, barW, 2.0f)
                         fill:_theme.accent border:simd_make_float4(0)
                       radius:1.0f borderWidth:0.0f clip:mf_no_clip() overlay:YES];
    }
}

/* =========================================================================
 * 18. Native 120Hz GPU Code Editor Widget (MfTextBuffer + Syntax + Squiggles)
 * ========================================================================= */
static simd_float4 mf_code_token_color(MfTokenKind kind, BOOL dark, BOOL highContrast, BOOL *outBold) {
    if (outBold) *outBold = NO;
    if (dark) {
        switch (kind) {
            case MF_TOK_KEYWORD:     if (outBold) *outBold = YES; return mf_rgba(0xC084FC, 1.0f);
            case MF_TOK_TYPE:        return mf_rgba(0x38BDF8, 1.0f);
            case MF_TOK_STRING:      return mf_rgba(0x4ADE80, 1.0f);
            case MF_TOK_NUMBER:      return mf_rgba(0xFB923C, 1.0f);
            case MF_TOK_COMMENT:     return mf_rgba(highContrast ? 0x94A3B8 : 0x64748B, 1.0f);
            case MF_TOK_PREPROC:     return mf_rgba(0xF472B6, 1.0f);
            case MF_TOK_FUNCTION:    return mf_rgba(0x60A5FA, 1.0f);
            case MF_TOK_OPERATOR:    return mf_rgba(0x94A3B8, 1.0f);
            case MF_TOK_PUNCTUATION: return mf_rgba(0x94A3B8, 1.0f);
            case MF_TOK_HEADING:     if (outBold) *outBold = YES; return mf_rgba(0x38BDF8, 1.0f);
            case MF_TOK_EMPHASIS:    if (outBold) *outBold = YES; return mf_rgba(0xFBBF24, 1.0f);
            case MF_TOK_PLAIN:
            default:                 return mf_rgba(0xE2E8F0, 1.0f);
        }
    } else {
        switch (kind) {
            case MF_TOK_KEYWORD:     if (outBold) *outBold = YES; return mf_rgba(0x7C3AED, 1.0f);
            case MF_TOK_TYPE:        return mf_rgba(0x0284C7, 1.0f);
            case MF_TOK_STRING:      return mf_rgba(0x15803D, 1.0f);
            case MF_TOK_NUMBER:      return mf_rgba(0xC2410C, 1.0f);
            case MF_TOK_COMMENT:     return mf_rgba(highContrast ? 0x475569 : 0x64748B, 1.0f);
            case MF_TOK_PREPROC:     return mf_rgba(0xBE185D, 1.0f);
            case MF_TOK_FUNCTION:    return mf_rgba(0x1D4ED8, 1.0f);
            case MF_TOK_OPERATOR:    return mf_rgba(0x475569, 1.0f);
            case MF_TOK_PUNCTUATION: return mf_rgba(0x64748B, 1.0f);
            case MF_TOK_HEADING:     if (outBold) *outBold = YES; return mf_rgba(0x0369A1, 1.0f);
            case MF_TOK_EMPHASIS:    if (outBold) *outBold = YES; return mf_rgba(0xB45309, 1.0f);
            case MF_TOK_PLAIN:
            default:                 return mf_rgba(0x1E293B, 1.0f);
        }
    }
}

static void mf_code_advance_x(MFMetalContext *gfx,
                              const char *line,
                              size_t lineLen,
                              size_t *ioByte,
                              size_t targetByte,
                              float fontSize,
                              float charW,
                              uint8_t tabSize,
                              uint32_t *ioVisualCol,
                              float *ioX) {
    if (targetByte > lineLen) targetByte = lineLen;
    size_t i = *ioByte;
    uint32_t vcol = *ioVisualCol;
    float x = *ioX;
    if (targetByte < i) {
        i = 0;
        vcol = 0;
        x = 0.0f;
    }
    while (i < targetByte) {
        unsigned char c = (unsigned char)line[i];
        if (c == '\t') {
            uint32_t step = (uint32_t)tabSize - (vcol % (uint32_t)tabSize);
            vcol += step;
            x += (float)step * charW;
            i++;
        } else if (c == '\r') {
            i++;
        } else if (c < 0x80u) {
            vcol++;
            x += charW;
            i++;
        } else {
            size_t next = mf_utf8_next_cluster(line, lineLen, i);
            if (next <= i) next = i + 1;
            if (next > targetByte) next = targetByte;
            size_t clen = next - i;
            if (gfx && clen < 64) {
                char tmp[64];
                memcpy(tmp, line + i, clen);
                tmp[clen] = '\0';
                x += [gfx measureTextWidth:tmp font:MF_FONT_MONO size:fontSize bold:NO];
            } else {
                x += charW;
            }
            vcol++;
            i = next;
        }
    }
    *ioByte = i;
    *ioVisualCol = vcol;
    *ioX = x;
}

static float mf_code_byte_to_x(MFMetalContext *gfx,
                               const char *line,
                               size_t lineLen,
                               size_t targetByte,
                               float fontSize,
                               float charW,
                               uint8_t tabSize,
                               uint32_t *outVisualCol) {
    size_t curByte = 0;
    uint32_t vcol = 0;
    float x = 0.0f;
    mf_code_advance_x(gfx, line, lineLen, &curByte, targetByte, fontSize, charW, tabSize, &vcol, &x);
    if (outVisualCol) *outVisualCol = vcol;
    return x;
}

static float mf_code_col_to_x(MFMetalContext *gfx,
                              const char *line,
                              size_t lineLen,
                              uint32_t targetCol,
                              float fontSize,
                              float charW,
                              uint8_t tabSize) {
    uint32_t col = 0;
    size_t i = 0;
    while (i < lineLen && col < targetCol) {
        unsigned char c = (unsigned char)line[i];
        if (c < 0x80u) {
            i++;
        } else {
            size_t next = mf_utf8_next_cluster(line, lineLen, i);
            i = (next > i) ? next : (i + 1);
        }
        col++;
    }
    float x = mf_code_byte_to_x(gfx, line, lineLen, i, fontSize, charW, tabSize, NULL);
    if (col < targetCol) {
        x += (float)(targetCol - col) * charW;
    }
    return x;
}

static size_t mf_code_x_to_byte(MFMetalContext *gfx,
                                const char *line,
                                size_t lineLen,
                                float relX,
                                float fontSize,
                                float charW,
                                uint8_t tabSize) {
    if (relX <= 0.0f || lineLen == 0) return 0;
    uint32_t vcol = 0;
    float x = 0.0f;
    size_t i = 0;
    while (i < lineLen) {
        unsigned char c = (unsigned char)line[i];
        size_t next = i + 1;
        float adv = charW;
        if (c == '\t') {
            uint32_t step = (uint32_t)tabSize - (vcol % (uint32_t)tabSize);
            adv = (float)step * charW;
            vcol += step;
        } else if (c == '\r') {
            adv = 0.0f;
        } else if (c >= 0x80u) {
            next = mf_utf8_next_cluster(line, lineLen, i);
            if (next <= i) next = i + 1;
            size_t clen = next - i;
            if (gfx && clen < 64) {
                char tmp[64];
                memcpy(tmp, line + i, clen);
                tmp[clen] = '\0';
                adv = [gfx measureTextWidth:tmp font:MF_FONT_MONO size:fontSize bold:NO];
            }
            vcol++;
        } else {
            vcol++;
        }
        if (relX < x + adv * 0.5f) {
            return i;
        }
        x += adv;
        i = next;
    }
    return lineLen;
}

static uint32_t mf_code_line_cluster_count(const char *line, size_t lineLen) {
    uint32_t count = 0;
    size_t i = 0;
    while (i < lineLen) {
        unsigned char c = (unsigned char)line[i];
        if (c < 0x80u) {
            i++;
        } else {
            size_t next = mf_utf8_next_cluster(line, lineLen, i);
            i = (next > i) ? next : (i + 1);
        }
        count++;
    }
    return count;
}

static void mf_code_draw_token_span(MFMetalContext *gfx,
                                    const char *tokPtr,
                                    size_t tokLen,
                                    float startX,
                                    float rowMidY,
                                    float fontSize,
                                    float charW,
                                    uint8_t tabSize,
                                    uint32_t startVCol,
                                    BOOL bold,
                                    simd_float4 color,
                                    simd_float4 clip,
                                    BOOL overlay) {
    if (!gfx || !tokPtr || tokLen == 0) return;

    char chunk[512];
    size_t outN = 0;
    float penX = startX;
    uint32_t vcol = startVCol;
    float chunkStartX = startX;

    for (size_t i = 0; i < tokLen; ) {
        unsigned char c = (unsigned char)tokPtr[i];
        if (c == '\r') {
            i++;
            continue;
        }
        if (c == '\t') {
            uint32_t step = (uint32_t)tabSize - (vcol % (uint32_t)tabSize);
            if (outN + step >= sizeof(chunk) - 1) {
                chunk[outN] = '\0';
                [gfx drawText:chunk x:chunkStartX y:rowMidY align:MF_ALIGN_LEFT
                         font:MF_FONT_MONO size:fontSize bold:bold color:color
                        alpha:1.0f clip:clip overlay:overlay];
                outN = 0;
                chunkStartX = penX;
            }
            for (uint32_t s = 0; s < step && outN < sizeof(chunk) - 1; s++) {
                chunk[outN++] = ' ';
            }
            vcol += step;
            penX += (float)step * charW;
            i++;
        } else if (c < 0x20u || c == 0x7Fu) {
            if (outN + 1 >= sizeof(chunk) - 1) {
                chunk[outN] = '\0';
                [gfx drawText:chunk x:chunkStartX y:rowMidY align:MF_ALIGN_LEFT
                         font:MF_FONT_MONO size:fontSize bold:bold color:color
                        alpha:1.0f clip:clip overlay:overlay];
                outN = 0;
                chunkStartX = penX;
            }
            chunk[outN++] = ' ';
            vcol++;
            penX += charW;
            i++;
        } else if (c < 0x80u) {
            if (outN + 1 >= sizeof(chunk) - 1) {
                chunk[outN] = '\0';
                [gfx drawText:chunk x:chunkStartX y:rowMidY align:MF_ALIGN_LEFT
                         font:MF_FONT_MONO size:fontSize bold:bold color:color
                        alpha:1.0f clip:clip overlay:overlay];
                outN = 0;
                chunkStartX = penX;
            }
            chunk[outN++] = (char)c;
            vcol++;
            penX += charW;
            i++;
        } else {
            size_t next = mf_utf8_next_cluster(tokPtr, tokLen, i);
            if (next <= i) next = i + 1;
            size_t clen = next - i;
            if (outN + clen >= sizeof(chunk) - 1) {
                chunk[outN] = '\0';
                [gfx drawText:chunk x:chunkStartX y:rowMidY align:MF_ALIGN_LEFT
                         font:MF_FONT_MONO size:fontSize bold:bold color:color
                        alpha:1.0f clip:clip overlay:overlay];
                outN = 0;
                chunkStartX = penX;
            }
            if (clen < sizeof(chunk) - 1) {
                memcpy(chunk + outN, tokPtr + i, clen);
                outN += clen;
                char tmp[64];
                if (clen < sizeof(tmp)) {
                    memcpy(tmp, tokPtr + i, clen);
                    tmp[clen] = '\0';
                    penX += [gfx measureTextWidth:tmp font:MF_FONT_MONO size:fontSize bold:bold];
                } else {
                    penX += charW;
                }
            }
            vcol++;
            i = next;
        }
    }

    if (outN > 0) {
        chunk[outN] = '\0';
        [gfx drawText:chunk x:chunkStartX y:rowMidY align:MF_ALIGN_LEFT
                 font:MF_FONT_MONO size:fontSize bold:bold color:color
                alpha:1.0f clip:clip overlay:overlay];
    }
}

- (MfCodeEditorSlot *)_codeEditorSlotForHash:(uint64_t)h {
    int empty = -1;
    int oldestIdx = 0;
    uint32_t oldestFrame = UINT32_MAX;
    for (int i = 0; i < MF_UI_MAX_CODE_EDITORS; i++) {
        if (_codePool[i].used && _codePool[i].id == h) {
            _codePool[i].last_frame = _uiFrameCounter;
            return &_codePool[i];
        }
        if (!_codePool[i].used && empty < 0) empty = i;
        if (_codePool[i].used && _codePool[i].last_frame < oldestFrame) {
            oldestFrame = _codePool[i].last_frame;
            oldestIdx = i;
        }
    }
    int slot = empty >= 0 ? empty : oldestIdx;
    memset(&_codePool[slot], 0, sizeof(_codePool[slot]));
    _codePool[slot].id = h;
    _codePool[slot].last_frame = _uiFrameCounter;
    _codePool[slot].used = true;
    return &_codePool[slot];
}

- (MfCodeEditorResult)_codeEditorImpl:(const char *)wid
                                 rect:(simd_float4)r
                               buffer:(MfTextBuffer *)buffer
                               config:(MfCodeEditorConfig)cfg
                               scroll:(MfScrollView *)scroll
                              focused:(BOOL *)focusedPtr {
    MfCodeEditorResult res;
    memset(&res, 0, sizeof(res));
    res.hovered_diag_idx = -1;
    if (!buffer || r.z < 40.0f || r.w < 32.0f) return res;
    MfUiCodeScratch *cs = [self _ensureCodeScratch];
    if (!cs) return res;

    const char *safeWid = wid ? wid : "code_editor";
    uint64_t h = mf_fnv1a(safeWid, strlen(safeWid), 0xC0DEED17ULL);
    MfCodeEditorSlot *ed = [self _codeEditorSlotForHash:h];

    float fontSize = [self scaledFont:(cfg.font_size > 1.0f ? cfg.font_size : 13.0f)];
    float lineH = (cfg.line_height > 1.0f) ? [self scaledFont:cfg.line_height] : ceilf(fontSize * 1.55f);
    if (lineH < fontSize + 4.0f) lineH = ceilf(fontSize + 4.0f);
    float cornerRad = (cfg.corner_radius > 0.0f) ? cfg.corner_radius : 10.0f;
    uint8_t tabSize = cfg.tab_size;
    if (tabSize == 0) tabSize = 4;
    if (tabSize < 2) tabSize = 2;
    if (tabSize > 8) tabSize = 8;

    float charW = [_gfx measureTextWidth:"M" font:MF_FONT_MONO size:fontSize bold:NO];
    if (charW < 4.0f) charW = fontSize * 0.6f;

    /* Programmatic focus request if caller passed *focused == YES and nothing else is focused */
    if (focusedPtr && *focusedPtr && _focusedInputId == 0 && !_mouseJustPressed) {
        _focusedInputId = h;
        _focusedCodeEditorId = h;
    }

    uint32_t lineCount = mf_textbuf_line_count(buffer);
    if (lineCount == 0) lineCount = 1;

    uint32_t digits = 3;
    for (uint32_t tmp = lineCount; tmp >= 1000u; tmp /= 10u) digits++;
    float gutterW = cfg.show_gutter ? floorf(16.0f + (float)digits * charW + 14.0f) : 0.0f;
    float textPadX = 12.0f;
    float textPadY = 8.0f;

    simd_float4 innerRect = simd_make_float4(r.x + 1.0f, r.y + 1.0f, fmaxf(1.0f, r.z - 2.0f), fmaxf(1.0f, r.w - 2.0f));
    float innerRad = fmaxf(0.0f, cornerRad - 1.0f);
    simd_float4 codeRect = simd_make_float4(innerRect.x + gutterW, innerRect.y,
                                            fmaxf(1.0f, innerRect.z - gutterW), innerRect.w);
    float codeOriginX = codeRect.x + textPadX;

    BOOL hovOuter = [self hitTestRect:r];
    BOOL hovCode  = [self hitTestRect:codeRect];
    res.hovered = hovOuter ? true : false;
    if (hovCode) {
        _anyHover = YES;
        if (_desiredCursor == MF_CURSOR_ARROW) _desiredCursor = MF_CURSOR_IBEAM;
    }

    /* Handle focus activation & blur */
    if (_mouseJustPressed && (!_overlayActivePrev || _overlayMode)) {
        BOOL pressOuter = !_pressConsumed && [self hitTestPoint:_mouseDownPos rect:r];
        if (pressOuter) {
            _focusedInputId = h;
            _focusedCodeEditorId = h;
            ed->blink_t = 0.0f;
            _needsAnim = YES;
        } else if (_focusedInputId == h) {
            _focusedInputId = 0;
            if (_focusedCodeEditorId == h) _focusedCodeEditorId = 0;
            _needsAnim = YES;
        }
    }
    if (mf_a11y_consume_activation(&_a11y, h)) {
        _focusedInputId = h;
        _focusedCodeEditorId = h;
        ed->blink_t = 0.0f;
        _needsAnim = YES;
    }
    BOOL isFocused = (_focusedInputId == h);
    if (isFocused) _focusedCodeEditorId = h;

    /* Prepare ScrollArea bounds (O(1) height + high-water visible width) */
    float totalH = (float)lineCount * lineH + textPadY * 2.0f;
    float estContentW = fmaxf(innerRect.z, gutterW + textPadX * 2.0f + ed->max_seen_line_w + 48.0f);

    /* Outer card shell + focus border */
    simd_float4 editorBg = _theme.dark ? mf_rgba(0x0B1120, 1.0f) : mf_rgba(0xFAFBFD, 1.0f);
    simd_float4 gutterBg = _theme.dark ? mf_rgba(0x080D19, 1.0f) : mf_rgba(0xF1F5F9, 1.0f);
    simd_float4 cardBord = isFocused ? _theme.accent : (hovOuter ? _theme.text_muted : _theme.border);
    [_gfx drawRoundedRect:r fill:editorBg border:cardBord
                   radius:cornerRad borderWidth:[self borderW:(isFocused ? 1.5f : 1.0f)]
                     clip:mf_no_clip() overlay:_overlayMode];

    char scrollWid[96];
    snprintf(scrollWid, sizeof(scrollWid), "%s#scroll", safeWid);
    MfScrollAreaInfo sa = [self beginScrollArea:scrollWid
                                           rect:innerRect
                                   cornerRadius:innerRad
                                    contentSize:simd_make_float2(estContentW, totalH)
                                          state:scroll];
    MfScrollView *activeSv = scroll;
    if (!activeSv) {
        uint64_t sh = mf_fnv1a(scrollWid, strlen(scrollWid), 0x5C8011ULL);
        activeSv = [self _internalScrollViewForHash:sh viewportW:innerRect.z viewportH:innerRect.w
                                           contentW:estContentW contentH:totalH];
    }

    /* Pointer click-to-place cursor, shift-click & drag-to-select (works even while scroll coasting) */
    BOOL clickInCode = _mouseJustPressed && !_pressConsumed && [self hitTestPoint:_mouseDownPos rect:codeRect];
    if (clickInCode) {
        /* Arrest any coasting momentum when tapping to place caret */
        if (activeSv) {
            activeSv->vx = 0.0f;
            activeSv->vy = 0.0f;
            activeSv->has_target_x = false;
            activeSv->has_target_y = false;
            if (activeSv->x >= 0.0f && activeSv->x <= sa.max_scroll_x &&
                activeSv->y >= 0.0f && activeSv->y <= sa.max_scroll_y) {
                activeSv->active = false;
            }
        }
        BOOL shiftHeld = (([NSEvent modifierFlags] & NSEventModifierFlagShift) != 0);
        float docY = (float)_mouseDownPos.y - (innerRect.y + textPadY) + sa.scroll_y;
        int32_t clickLine = (int32_t)floorf(docY / lineH);
        if (clickLine < 0) clickLine = 0;
        if ((uint32_t)clickLine >= lineCount) clickLine = (int32_t)(lineCount - 1u);

        size_t lStart = 0, lLen = 0;
        if (mf_textbuf_line_range(buffer, (uint32_t)clickLine, &lStart, &lLen)) {
            size_t copied = mf_textbuf_copy_line(buffer, (uint32_t)clickLine, cs->lineBuf, sizeof(cs->lineBuf));
            float relX = (float)_mouseDownPos.x - codeOriginX + sa.scroll_x;
            size_t relByte = mf_code_x_to_byte(_gfx, cs->lineBuf, copied, relX, fontSize, charW, tabSize);
            mf_textbuf_set_cursor(buffer, lStart + relByte, shiftHeld ? true : false);
            mf_textbuf_break_undo_group(buffer);
            _pressConsumed = YES;
            if (_mouseDown) {
                _activeDragId = h;
            } else {
                if (_mouseJustReleased &&
                    (fabs(_mouseUpPos.x - _mouseDownPos.x) > 3.0 || fabs(_mouseUpPos.y - _mouseDownPos.y) > 3.0)) {
                    float dragY = (float)_mouseUpPos.y - (innerRect.y + textPadY) + sa.scroll_y;
                    int32_t dragLine = (int32_t)floorf(dragY / lineH);
                    if (dragLine < 0) dragLine = 0;
                    if ((uint32_t)dragLine >= lineCount) dragLine = (int32_t)(lineCount - 1u);
                    size_t dlStart = 0, dlLen = 0;
                    if (mf_textbuf_line_range(buffer, (uint32_t)dragLine, &dlStart, &dlLen)) {
                        size_t dcopied = mf_textbuf_copy_line(buffer, (uint32_t)dragLine, cs->lineBuf, sizeof(cs->lineBuf));
                        float drelX = (float)_mouseUpPos.x - codeOriginX + sa.scroll_x;
                        size_t drelByte = mf_code_x_to_byte(_gfx, cs->lineBuf, dcopied, drelX, fontSize, charW, tabSize);
                        mf_textbuf_set_cursor(buffer, dlStart + drelByte, true);
                    }
                }
                _dragConsumedRelease = YES;
                _releaseConsumed = YES;
            }
            ed->blink_t = 0.0f;
            _needsAnim = YES;
        }
    } else if ((_activeDragId == h && _mouseDown) ||
               (_releasedDragId == h && _mouseJustReleased && !_releaseConsumed)) {
        BOOL isReleaseFrame = !(_activeDragId == h && _mouseDown);
        NSPoint dragPt = isReleaseFrame ? _mouseUpPos : _mouse;
        float docY = (float)dragPt.y - (innerRect.y + textPadY) + sa.scroll_y;
        int32_t dragLine = (int32_t)floorf(docY / lineH);
        if (dragLine < 0) dragLine = 0;
        if ((uint32_t)dragLine >= lineCount) dragLine = (int32_t)(lineCount - 1u);

        size_t lStart = 0, lLen = 0;
        if (mf_textbuf_line_range(buffer, (uint32_t)dragLine, &lStart, &lLen)) {
            size_t copied = mf_textbuf_copy_line(buffer, (uint32_t)dragLine, cs->lineBuf, sizeof(cs->lineBuf));
            float relX = (float)dragPt.x - codeOriginX + sa.scroll_x;
            size_t relByte = mf_code_x_to_byte(_gfx, cs->lineBuf, copied, relX, fontSize, charW, tabSize);
            mf_textbuf_set_cursor(buffer, lStart + relByte, true);
            if (isReleaseFrame) _releaseConsumed = YES;
            ed->blink_t = 0.0f;
            _needsAnim = YES;
        }
    }

    /* Full keyboard editing & navigation when focused */
    BOOL changed = NO;
    BOOL cursorMovedByKey = NO;
    if (isFocused && _lastKeyEvent) {
        uint16_t kc = _lastKeyEvent.keyCode;
        NSEventModifierFlags mods = _lastKeyEvent.modifierFlags;
        BOOL cmd   = ((mods & NSEventModifierFlagCommand) != 0);
        BOOL shift = ((mods & NSEventModifierFlagShift)   != 0);
        BOOL opt   = ((mods & NSEventModifierFlagOption)  != 0);
        BOOL ctrl  = ((mods & NSEventModifierFlagControl) != 0);
        NSString *charsIgnore = [_lastKeyEvent.charactersIgnoringModifiers lowercaseString];
        BOOL handled = YES;

        if (cmd && [charsIgnore isEqualToString:@"a"]) {
            mf_textbuf_navigate(buffer, MF_NAV_SELECT_ALL, false);
        } else if (cmd && [charsIgnore isEqualToString:@"c"]) {
            if (mf_textbuf_has_selection(buffer)) {
                size_t clen = mf_textbuf_copy_selection(buffer, cs->clipBuf, sizeof(cs->clipBuf));
                if (clen > 0) mf_clipboard_set(cs->clipBuf);
            } else {
                MfTextBufferState stCur = mf_textbuf_state(buffer);
                size_t clen = mf_textbuf_copy_line(buffer, stCur.cursor_line, cs->clipBuf, sizeof(cs->clipBuf));
                if (clen > 0) mf_clipboard_set(cs->clipBuf);
            }
        } else if (cmd && [charsIgnore isEqualToString:@"x"]) {
            if (!cfg.read_only && mf_textbuf_has_selection(buffer)) {
                size_t clen = mf_textbuf_copy_selection(buffer, cs->clipBuf, sizeof(cs->clipBuf));
                if (clen > 0) mf_clipboard_set(cs->clipBuf);
                if (mf_textbuf_delete_selection(buffer)) {
                    changed = YES;
                    cursorMovedByKey = YES;
                }
            }
        } else if (cmd && [charsIgnore isEqualToString:@"v"]) {
            if (!cfg.read_only) {
                size_t clen = mf_clipboard_get(cs->clipBuf, sizeof(cs->clipBuf));
                if (clen > 0) {
                    mf_textbuf_break_undo_group(buffer);
                    if (mf_textbuf_insert(buffer, cs->clipBuf, clen)) {
                        changed = YES;
                        cursorMovedByKey = YES;
                    }
                    mf_textbuf_break_undo_group(buffer);
                }
            }
        } else if (cmd && [charsIgnore isEqualToString:@"z"]) {
            if (!cfg.read_only) {
                bool ok = shift ? mf_textbuf_redo(buffer) : mf_textbuf_undo(buffer);
                if (ok) {
                    changed = YES;
                    cursorMovedByKey = YES;
                }
            }
        } else if (kc == 123) { /* Left */
            MfNavAction act = cmd ? MF_NAV_LINE_START : (opt ? MF_NAV_WORD_LEFT : MF_NAV_LEFT);
            mf_textbuf_navigate(buffer, act, shift ? true : false);
            cursorMovedByKey = YES;
        } else if (kc == 124) { /* Right */
            MfNavAction act = cmd ? MF_NAV_LINE_END : (opt ? MF_NAV_WORD_RIGHT : MF_NAV_RIGHT);
            mf_textbuf_navigate(buffer, act, shift ? true : false);
            cursorMovedByKey = YES;
        } else if (kc == 126) { /* Up */
            mf_textbuf_navigate(buffer, cmd ? MF_NAV_DOC_START : MF_NAV_UP, shift ? true : false);
            cursorMovedByKey = YES;
        } else if (kc == 125) { /* Down */
            mf_textbuf_navigate(buffer, cmd ? MF_NAV_DOC_END : MF_NAV_DOWN, shift ? true : false);
            cursorMovedByKey = YES;
        } else if (kc == 115) { /* Home */
            mf_textbuf_navigate(buffer, cmd ? MF_NAV_DOC_START : MF_NAV_LINE_START, shift ? true : false);
            cursorMovedByKey = YES;
        } else if (kc == 119) { /* End */
            mf_textbuf_navigate(buffer, cmd ? MF_NAV_DOC_END : MF_NAV_LINE_END, shift ? true : false);
            cursorMovedByKey = YES;
        } else if (kc == 116 || kc == 121) { /* PageUp / PageDown */
            uint32_t pageLines = (uint32_t)fmaxf(1.0f, floorf(innerRect.w / lineH) - 1.0f);
            MfTextBufferState stCur = mf_textbuf_state(buffer);
            uint32_t newLine = (kc == 116)
                ? (stCur.cursor_line > pageLines ? (stCur.cursor_line - pageLines) : 0u)
                : (stCur.cursor_line + pageLines < stCur.line_count ? (stCur.cursor_line + pageLines) : (stCur.line_count > 0 ? stCur.line_count - 1u : 0u));
            size_t newByte = mf_textbuf_line_col_to_byte(buffer, newLine, stCur.preferred_col);
            mf_textbuf_set_cursor(buffer, newByte, shift ? true : false);
            cursorMovedByKey = YES;
        } else if (kc == 51) { /* Backspace */
            if (!cfg.read_only && mf_textbuf_backspace(buffer)) {
                changed = YES;
                cursorMovedByKey = YES;
                if (_soundEnabled) mf_audio_play(MF_SFX_LINEAR, 0.92f, 0.0f);
            }
        } else if (kc == 117) { /* Forward Delete */
            if (!cfg.read_only && mf_textbuf_delete_forward(buffer)) {
                changed = YES;
                cursorMovedByKey = YES;
            }
        } else if (kc == 36 || kc == 76) { /* Return / Keypad Enter */
            if (!cfg.read_only) {
                char nlBuf[72];
                size_t nlLen = 0;
                nlBuf[nlLen++] = '\n';
                if (cfg.auto_indent) {
                    MfTextBufferState stCur = mf_textbuf_state(buffer);
                    size_t copied = mf_textbuf_copy_line(buffer, stCur.cursor_line, cs->lineBuf, sizeof(cs->lineBuf));
                    size_t lStart = 0, lLen = 0;
                    size_t maxScan = copied;
                    if (mf_textbuf_line_range(buffer, stCur.cursor_line, &lStart, &lLen) && stCur.cursor_byte >= lStart) {
                        size_t curInLine = stCur.cursor_byte - lStart;
                        if (curInLine < maxScan) maxScan = curInLine;
                    }
                    for (size_t ii = 0; ii < maxScan && nlLen < 64; ii++) {
                        if (cs->lineBuf[ii] == ' ' || cs->lineBuf[ii] == '\t') {
                            nlBuf[nlLen++] = cs->lineBuf[ii];
                        } else {
                            break;
                        }
                    }
                }
                mf_textbuf_break_undo_group(buffer);
                if (mf_textbuf_insert(buffer, nlBuf, nlLen)) {
                    changed = YES;
                    cursorMovedByKey = YES;
                    if (_soundEnabled) mf_audio_play(MF_SFX_TACTILE, 0.96f, 0.0f);
                }
                mf_textbuf_break_undo_group(buffer);
            }
        } else if (kc == 48) { /* Tab */
            if (!cfg.read_only && !cmd && !ctrl) {
                const char spaces[9] = "        ";
                mf_textbuf_break_undo_group(buffer);
                if (mf_textbuf_insert(buffer, spaces, (size_t)tabSize)) {
                    changed = YES;
                    cursorMovedByKey = YES;
                }
                mf_textbuf_break_undo_group(buffer);
            }
        } else if (kc == 53) { /* Escape */
            if (mf_textbuf_has_selection(buffer)) {
                mf_textbuf_set_cursor(buffer, mf_textbuf_cursor_byte(buffer), false);
            } else {
                isFocused = NO;
                _focusedInputId = 0;
                if (_focusedCodeEditorId == h) _focusedCodeEditorId = 0;
            }
        } else if (!cmd && !ctrl && !cfg.read_only) {
            NSString *chars = _lastKeyEvent.characters;
            if (chars.length > 0) {
                unichar ch0 = [chars characterAtIndex:0];
                BOOL isFnKey = (ch0 >= 0xF700 && ch0 <= 0xF8FF) || ch0 == 0x7F;
                if (!isFnKey) {
                    const char *u8 = [chars UTF8String];
                    if (u8 && (unsigned char)u8[0] >= 0x20u) {
                        if (mf_textbuf_insert(buffer, u8, strlen(u8))) {
                            changed = YES;
                            cursorMovedByKey = YES;
                            if (_soundEnabled) mf_audio_play(MF_SFX_TACTILE, 1.0f, 0.0f);
                        }
                    } else {
                        handled = NO;
                    }
                } else {
                    handled = NO;
                }
            } else {
                handled = NO;
            }
        } else {
            handled = NO;
        }

        if (handled) {
            ed->blink_t = 0.0f;
            _lastKeyEvent = nil;
            _needsAnim = YES;
        }
    }

    /* Refresh document state after any edits */
    MfTextBufferState stBuf = mf_textbuf_state(buffer);
    lineCount = stBuf.line_count > 0 ? stBuf.line_count : 1u;

    /* Auto-scroll caret into view after keyboard move/edit (supports both explicit and internal scroll) */
    if (cursorMovedByKey && activeSv) {
        float caretTopY = textPadY + (float)stBuf.cursor_line * lineH;
        float caretBotY = caretTopY + lineH;
        float targetSY = activeSv->y;
        if (caretTopY < activeSv->y + 4.0f) {
            targetSY = fmaxf(0.0f, caretTopY - textPadY);
        } else if (caretBotY > activeSv->y + innerRect.w - 4.0f) {
            targetSY = fmaxf(0.0f, caretBotY - innerRect.w + textPadY);
        }
        size_t curLineLen = mf_textbuf_copy_line(buffer, stBuf.cursor_line, cs->lineBuf, sizeof(cs->lineBuf));
        size_t curLStart = 0, curLLen = 0;
        size_t curByteInLine = 0;
        if (mf_textbuf_line_range(buffer, stBuf.cursor_line, &curLStart, &curLLen) && stBuf.cursor_byte >= curLStart) {
            curByteInLine = stBuf.cursor_byte - curLStart;
            if (curByteInLine > curLineLen) curByteInLine = curLineLen;
        }
        float caretDocX = mf_code_byte_to_x(_gfx, cs->lineBuf, curLineLen, curByteInLine, fontSize, charW, tabSize, NULL);
        float targetSX = activeSv->x;
        float visCodeW = fmaxf(20.0f, codeRect.z - textPadX * 2.0f);
        if (caretDocX < activeSv->x + 12.0f) {
            targetSX = fmaxf(0.0f, caretDocX - 24.0f);
        } else if (caretDocX > activeSv->x + visCodeW - 12.0f) {
            targetSX = fmaxf(0.0f, caretDocX - visCodeW + 32.0f);
        }
        if (fabsf(targetSY - activeSv->y) > 0.5f || fabsf(targetSX - activeSv->x) > 0.5f) {
            mf_scroll_view_scroll_to(activeSv, targetSX, targetSY, !_reducedMotion);
            _needsAnim = YES;
        }
    }

    /* O(1) visible-line windowing via mf_layout_virtual_range */
    MfVirtualRange vr = mf_layout_virtual_range(innerRect.w, sa.scroll_y - textPadY, lineH, lineCount, 2u);
    uint32_t visFirst = vr.first_idx;
    uint32_t visLast  = vr.last_idx;
    if (visFirst > lineCount) visFirst = lineCount;
    if (visLast  > lineCount) visLast  = lineCount;

    /* Query selection, bracket match & diagnostics once per frame */
    size_t selStartByte = 0, selEndByte = 0;
    bool hasSel = mf_textbuf_selection_range(buffer, &selStartByte, &selEndByte);
    uint32_t selStartLine = 0, selStartCol = 0, selEndLine = 0, selEndCol = 0;
    if (hasSel) {
        mf_textbuf_byte_to_line_col(buffer, selStartByte, &selStartLine, &selStartCol);
        mf_textbuf_byte_to_line_col(buffer, selEndByte, &selEndLine, &selEndCol);
    }

    MfBracketMatch bmatch = mf_textbuf_match_bracket(buffer, stBuf.cursor_byte);
    uint32_t bOpenLine = 0, bOpenCol = 0, bCloseLine = 0, bCloseCol = 0;
    if (bmatch.found) {
        mf_textbuf_byte_to_line_col(buffer, (size_t)bmatch.open_byte, &bOpenLine, &bOpenCol);
        mf_textbuf_byte_to_line_col(buffer, (size_t)bmatch.close_byte, &bCloseLine, &bCloseCol);
    }

    uint32_t diagCount = mf_textbuf_get_diagnostics(buffer, cs->diags, MF_TEXTBUF_MAX_DIAGNOSTICS);

    /* Cross-line block comment / fenced code block pre-scan (bounded O(1) lookback for C/ObjC & Markdown) */
    bool inBlockComment = false;
    if ((cfg.lang == MF_LANG_C_OBJC || cfg.lang == MF_LANG_MARKDOWN) && visFirst > 0) {
        uint32_t scanStart = (visFirst > 128u) ? (visFirst - 128u) : 0u;
        MfSyntaxToken dummyToks[64];
        for (uint32_t sl = scanStart; sl < visFirst; sl++) {
            size_t slLen = mf_textbuf_copy_line(buffer, sl, cs->lineBuf, sizeof(cs->lineBuf));
            bool nextBlk = inBlockComment;
            mf_syntax_tokenize_line(cfg.lang, cs->lineBuf, slLen, inBlockComment, dummyToks, 64u, &nextBlk);
            inBlockComment = nextBlk;
        }
    }

    /* Gutter background + crisp vertical divider */
    if (cfg.show_gutter && gutterW > 1.0f) {
        [_gfx drawRoundedRect:simd_make_float4(innerRect.x, innerRect.y, gutterW, innerRect.w)
                         fill:gutterBg border:simd_make_float4(0)
                       radius:0.0f borderWidth:0.0f clip:mf_no_clip() overlay:_overlayMode];
        [_gfx drawRoundedRect:simd_make_float4(innerRect.x + gutterW - 1.0f, innerRect.y, 1.0f, innerRect.w)
                         fill:simd_make_float4(_theme.border.x, _theme.border.y, _theme.border.z, _theme.dark ? 0.85f : 0.90f)
                       border:simd_make_float4(0)
                       radius:0.0f borderWidth:0.0f clip:mf_no_clip() overlay:_overlayMode];
    }

    /* Render ONLY visible lines [visFirst, visLast) */
    MfSyntaxToken tokens[256];
    float maxVisLineW = 0.0f;
    float codeClipRight = codeRect.x + codeRect.z;

    for (uint32_t ln = visFirst; ln < visLast; ln++) {
        float rowY = innerRect.y + textPadY + (float)ln * lineH - sa.scroll_y;
        float rowMidY = rowY + lineH * 0.5f;
        BOOL isActiveLine = (ln == stBuf.cursor_line);

        size_t lineLen = mf_textbuf_copy_line(buffer, ln, cs->lineBuf, sizeof(cs->lineBuf));
        uint32_t endVCol = 0;
        float linePxW = mf_code_byte_to_x(_gfx, cs->lineBuf, lineLen, lineLen, fontSize, charW, tabSize, &endVCol);
        if (linePxW > maxVisLineW) maxVisLineW = linePxW;

        /* Active line highlight across code + subtle gutter highlight */
        if (isActiveLine) {
            simd_float4 actBg = _theme.dark
                ? simd_make_float4(1.0f, 1.0f, 1.0f, 0.048f)
                : simd_make_float4(0.06f, 0.12f, 0.24f, 0.045f);
            [_gfx drawRoundedRect:simd_make_float4(codeRect.x, rowY, codeRect.z, lineH)
                             fill:actBg border:simd_make_float4(0)
                           radius:0.0f borderWidth:0.0f clip:codeRect overlay:_overlayMode];
            if (cfg.show_gutter) {
                simd_float4 gAct = _theme.dark
                    ? simd_make_float4(1.0f, 1.0f, 1.0f, 0.035f)
                    : simd_make_float4(0.06f, 0.12f, 0.24f, 0.04f);
                [_gfx drawRoundedRect:simd_make_float4(innerRect.x, rowY, gutterW - 1.0f, lineH)
                                 fill:gAct border:simd_make_float4(0)
                               radius:0.0f borderWidth:0.0f clip:mf_no_clip() overlay:_overlayMode];
            }
        }

        /* Multi-line selection highlight rectangle */
        if (hasSel && ln >= selStartLine && ln <= selEndLine) {
            uint32_t sCol = (ln == selStartLine) ? selStartCol : 0u;
            uint32_t eCol = (ln == selEndLine) ? selEndCol : (mf_code_line_cluster_count(cs->lineBuf, lineLen) + 1u);
            if (eCol > sCol) {
                float sx0 = codeOriginX - sa.scroll_x + mf_code_col_to_x(_gfx, cs->lineBuf, lineLen, sCol, fontSize, charW, tabSize);
                float sx1 = codeOriginX - sa.scroll_x + mf_code_col_to_x(_gfx, cs->lineBuf, lineLen, eCol, fontSize, charW, tabSize);
                float sw = fmaxf(charW * 0.6f, sx1 - sx0);
                simd_float4 selFill = simd_make_float4(_theme.accent.x, _theme.accent.y, _theme.accent.z,
                                                       _theme.dark ? 0.30f : 0.22f);
                [_gfx drawRoundedRect:simd_make_float4(sx0, rowY + 1.0f, sw, lineH - 2.0f)
                                 fill:selFill border:simd_make_float4(0)
                               radius:3.0f borderWidth:0.0f clip:codeRect overlay:_overlayMode];
            }
        }

        /* Matching bracket highlights */
        if (bmatch.found) {
            for (int bSide = 0; bSide < 2; bSide++) {
                uint32_t bl = (bSide == 0) ? bOpenLine : bCloseLine;
                uint32_t bc = (bSide == 0) ? bOpenCol  : bCloseCol;
                if (bl == ln) {
                    float bx0 = codeOriginX - sa.scroll_x + mf_code_col_to_x(_gfx, cs->lineBuf, lineLen, bc, fontSize, charW, tabSize);
                    float bx1 = codeOriginX - sa.scroll_x + mf_code_col_to_x(_gfx, cs->lineBuf, lineLen, bc + 1u, fontSize, charW, tabSize);
                    float bw = fmaxf(charW, bx1 - bx0);
                    simd_float4 brFill = simd_make_float4(_theme.accent.x, _theme.accent.y, _theme.accent.z,
                                                          _theme.dark ? 0.24f : 0.16f);
                    simd_float4 brBord = simd_make_float4(_theme.accent.x, _theme.accent.y, _theme.accent.z, 0.72f);
                    [_gfx drawRoundedRect:simd_make_float4(bx0 - 0.5f, rowY + 1.5f, bw + 1.0f, lineH - 3.0f)
                                     fill:brFill border:brBord
                                   radius:3.0f borderWidth:1.0f clip:codeRect overlay:_overlayMode];
                }
            }
        }

        /* Syntax-highlighted token rendering via Single-Draw-Call Glyph Atlas (O(N) incremental X scan) */
        bool nextBlockComment = inBlockComment;
        uint32_t tokCount = mf_syntax_tokenize_line(cfg.lang, cs->lineBuf, lineLen,
                                                    inBlockComment, tokens, 256u, &nextBlockComment);
        inBlockComment = nextBlockComment;

        size_t scanByte = 0;
        uint32_t scanVCol = 0;
        float scanX = 0.0f;
        for (uint32_t ti = 0; ti < tokCount; ti++) {
            const MfSyntaxToken *tk = &tokens[ti];
            if (tk->len_bytes == 0 || tk->start_byte >= lineLen) continue;
            size_t tLen = tk->len_bytes;
            if (tk->start_byte + tLen > lineLen) tLen = lineLen - tk->start_byte;

            mf_code_advance_x(_gfx, cs->lineBuf, lineLen, &scanByte, tk->start_byte,
                              fontSize, charW, tabSize, &scanVCol, &scanX);
            float tx = codeOriginX - sa.scroll_x + scanX;
            if (tx > codeClipRight + 8.0f) break;

            float approxEndX = tx + (float)tLen * charW * (float)tabSize;
            if (approxEndX < codeRect.x - 16.0f) continue;

            BOOL tokBold = NO;
            simd_float4 tokCol = mf_code_token_color((MfTokenKind)tk->kind, _theme.dark ? YES : NO, _highContrast, &tokBold);
            mf_code_draw_token_span(_gfx, cs->lineBuf + tk->start_byte, tLen,
                                    tx, rowMidY, fontSize, charW, tabSize, scanVCol,
                                    tokBold, tokCol, codeRect, _overlayMode);
        }

        /* Wavy GPU Diagnostic Squiggles (MF_MAT_SQUIGGLE) + Gutter Marker + Hover Tooltip */
        int lineMaxSeverity = -1;
        for (uint32_t di = 0; di < diagCount; di++) {
            const MfDiagnostic *dg = &cs->diags[di];
            if (dg->line != ln) continue;
            if ((int)dg->severity > lineMaxSeverity) lineMaxSeverity = (int)dg->severity;

            uint32_t sCol = dg->start_col;
            uint32_t eCol = (dg->end_col > dg->start_col) ? dg->end_col : (dg->start_col + 1u);
            float sx0 = codeOriginX - sa.scroll_x + mf_code_col_to_x(_gfx, cs->lineBuf, lineLen, sCol, fontSize, charW, tabSize);
            float sx1 = codeOriginX - sa.scroll_x + mf_code_col_to_x(_gfx, cs->lineBuf, lineLen, eCol, fontSize, charW, tabSize);
            float sqW = fmaxf(charW, sx1 - sx0);

            simd_float4 sqCol = _theme.danger;
            const char *sevPrefix = "Error";
            if (dg->severity == MF_DIAG_WARNING) {
                sqCol = _theme.warning;
                sevPrefix = "Warning";
            } else if (dg->severity == MF_DIAG_INFO) {
                sqCol = _theme.dark ? mf_rgba(0x38BDF8, 1.0f) : mf_rgba(0x0284C7, 1.0f);
                sevPrefix = "Info";
            }

            MfRectStyle sqStyle = {
                .fill = sqCol,
                .secondary = simd_make_float4(0),
                .border = simd_make_float4(0),
                .radius = 0.0f,
                .border_width = 0.0f,
                .softness = 0.8f,
                .mode = MF_MAT_SQUIGGLE,
                .extra = simd_make_float4(6.0f, 1.35f, 1.25f, 0.0f)
            };
            float sqY = rowY + lineH - 4.5f;
            [_gfx drawRect:simd_make_float4(sx0, sqY, sqW, 5.0f)
                     style:sqStyle clip:codeRect overlay:_overlayMode];

            simd_float4 diagHit = mf_ui_rect_intersect(simd_make_float4(sx0, rowY, sqW, lineH), codeRect);
            if (diagHit.z > 0.5f && diagHit.w > 0.5f && [self hitTestRect:diagHit]) {
                res.hovered_diag_idx = (int32_t)di;
                char tipBuf[160];
                if (dg->msg[0] != '\0') {
                    snprintf(tipBuf, sizeof(tipBuf), "%s: %s", sevPrefix, dg->msg);
                } else {
                    snprintf(tipBuf, sizeof(tipBuf), "%s on line %u", sevPrefix, ln + 1u);
                }
                [self setTooltip:tipBuf forRect:diagHit];
            }
        }

        /* Crisp right-aligned gutter line number + optional diagnostic indicator dot */
        if (cfg.show_gutter && gutterW > 1.0f) {
            if (lineMaxSeverity >= 0) {
                simd_float4 dotCol = (lineMaxSeverity == (int)MF_DIAG_ERROR) ? _theme.danger
                                   : ((lineMaxSeverity == (int)MF_DIAG_WARNING) ? _theme.warning
                                      : (_theme.dark ? mf_rgba(0x38BDF8, 1.0f) : mf_rgba(0x0284C7, 1.0f)));
                [_gfx drawRoundedRect:simd_make_float4(innerRect.x + 6.0f, rowMidY - 3.0f, 6.0f, 6.0f)
                                 fill:dotCol border:simd_make_float4(0)
                               radius:3.0f borderWidth:0.0f clip:mf_no_clip() overlay:_overlayMode];
            }
            char numBuf[16];
            snprintf(numBuf, sizeof(numBuf), "%u", ln + 1u);
            simd_float4 numCol = isActiveLine ? _theme.text_primary : _theme.text_muted;
            [_gfx drawText:numBuf x:(innerRect.x + gutterW - 10.0f) y:rowMidY align:MF_ALIGN_RIGHT
                      font:MF_FONT_MONO size:(fontSize * 0.88f) bold:isActiveLine
                     color:numCol alpha:(isActiveLine ? 1.0f : 0.78f)
                      clip:mf_no_clip() overlay:_overlayMode];
        }
    }

    if (maxVisLineW > ed->max_seen_line_w) ed->max_seen_line_w = maxVisLineW;

    /* Document-space spring-animated caret (rigid lockstep on scroll, silky spring on typing/nav) */
    if (isFocused) {
        size_t curLineLen = mf_textbuf_copy_line(buffer, stBuf.cursor_line, cs->lineBuf, sizeof(cs->lineBuf));
        size_t curLStart = 0, curLLen = 0;
        size_t curByteInLine = 0;
        if (mf_textbuf_line_range(buffer, stBuf.cursor_line, &curLStart, &curLLen) && stBuf.cursor_byte >= curLStart) {
            curByteInLine = stBuf.cursor_byte - curLStart;
            if (curByteInLine > curLineLen) curByteInLine = curLineLen;
        }
        float targetDocX = mf_code_byte_to_x(_gfx, cs->lineBuf, curLineLen, curByteInLine, fontSize, charW, tabSize, NULL);
        float targetDocY = (float)stBuf.cursor_line * lineH;

        if (!ed->caret_inited || _reducedMotion) {
            ed->caret_x = (MfSpring1D){ targetDocX, 0.0f };
            ed->caret_y = (MfSpring1D){ targetDocY, 0.0f };
            ed->caret_inited = true;
        } else {
            mf_spring_step(&ed->caret_x, targetDocX, mf_spring_stiff(), _dt);
            mf_spring_step(&ed->caret_y, targetDocY, mf_spring_stiff(), _dt);
        }
        if (stBuf.cursor_byte != ed->last_cursor_byte) {
            ed->last_cursor_byte = stBuf.cursor_byte;
            ed->blink_t = 0.0f;
        }
        ed->blink_t += _dt;
        float blink = (sinf(ed->blink_t * 6.0f) > -0.25f) ? 1.0f : 0.16f;
        float cx = codeOriginX - sa.scroll_x + ed->caret_x.x;
        float cy = innerRect.y + textPadY - sa.scroll_y + ed->caret_y.x + 2.0f;
        [_gfx drawRoundedRect:simd_make_float4(cx, cy, 2.0f, fmaxf(6.0f, lineH - 4.0f))
                         fill:simd_make_float4(_theme.accent.x, _theme.accent.y, _theme.accent.z, blink)
                       border:simd_make_float4(0)
                       radius:1.0f borderWidth:0.0f clip:codeRect overlay:_overlayMode];
        _needsAnim = YES;
    }

    [self endScrollArea];
    [self drawFocusRingForId:h rect:r radius:cornerRad];

    /* VoiceOver A11y registration */
    char a11yVal[80];
    snprintf(a11yVal, sizeof(a11yVal), "Line %u, Column %u of %u lines",
             stBuf.cursor_line + 1u, stBuf.cursor_col + 1u, lineCount);
    [self registerA11yId:h role:MF_A11Y_TEXT_FIELD rect:r label:"Code Editor"
               valueText:a11yVal num:(float)(stBuf.cursor_line + 1u)
                     min:1.0f max:(float)lineCount checked:NO selected:isFocused];

    res.changed       = changed ? true : false;
    res.focused       = isFocused ? true : false;
    res.cursor_line   = stBuf.cursor_line;
    res.cursor_col    = stBuf.cursor_col;
    res.line_count    = lineCount;
    res.visible_first = visFirst;
    res.visible_last  = visLast;
    res.has_selection = hasSel;
    if (focusedPtr) *focusedPtr = isFocused;
    return res;
}

- (MfCodeEditorResult)codeEditor:(const char *)wid
                            rect:(simd_float4)rect
                          buffer:(MfTextBuffer *)buffer
                          config:(const MfCodeEditorConfig *)config
                          scroll:(MfScrollView *)scroll {
    MfCodeEditorConfig cfg = config ? *config : mf_code_editor_config_default(MF_LANG_PLAIN);
    return [self _codeEditorImpl:wid rect:rect buffer:buffer config:cfg scroll:scroll focused:NULL];
}

- (MfCodeEditorResult)codeEditor:(const char *)wid
                            rect:(simd_float4)rect
                          buffer:(MfTextBuffer *)buffer
                            lang:(MfSyntaxLang)lang
                          scroll:(MfScrollView *)scroll
                         focused:(BOOL *)focused {
    MfCodeEditorConfig cfg = mf_code_editor_config_default(lang);
    return [self _codeEditorImpl:wid rect:rect buffer:buffer config:cfg scroll:scroll focused:focused];
}

/* =========================================================================
 * 19. Universal Any-Style Design Token Engine & Live Safety Auditor Badge
 * ========================================================================= */
- (void)_syncThemeFromActiveStyle {
    if (_hasStyleSpec) {
        _theme = mf_ui_theme_from_spec(&_styleSpec);
        if (_highContrast && _styleSpec.preset_id != MF_STYLE_HIGH_CONTRAST_AAA) {
            _theme.border = _theme.dark ? mf_rgba(0x64748B, 1.0f) : mf_rgba(0x334155, 1.0f);
            _theme.text_muted = _theme.dark ? mf_rgba(0xCBD5E1, 1.0f) : mf_rgba(0x334155, 1.0f);
        }
    } else {
        _theme = _baseTheme;
    }
}

- (void)applyStylePreset:(MfStylePresetId)preset {
    MfThemeSpec spec = mf_style_preset((uint32_t)preset);
    [self applyThemeSpec:spec];
}

- (void)applyThemeSpec:(MfThemeSpec)spec {
    _styleSpec = spec;
    mf_style_stack_init(&_styleStack, &_styleSpec);
    _hasStyleSpec = YES;
    _styleHasSpecStack[0] = YES;
    _frameBaseStyleDepth = 1u;
    _frameBaseHasStyleSpec = YES;
    _baseTheme = mf_ui_theme_from_spec(&_styleSpec);
    [self _syncThemeFromActiveStyle];
    if (_gfx) _gfx.clearColor = _theme.bg;
}

- (void)pushStyle:(MfThemeSpec)spec {
    uint32_t prevDepth = mf_style_stack_depth(&_styleStack);
    if (prevDepth == 0u) {
        mf_style_stack_init(&_styleStack, &_styleSpec);
        prevDepth = 1u;
    }
    if (prevDepth >= MF_STYLE_STACK_MAX_DEPTH) {
        mf_safety_record_fault(MF_FAULT_BOUNDS_GUARD);
        return;
    }
    if (!_hasStyleSpec && prevDepth == 1u) {
        _preStyleLegacyTheme = _baseTheme;
        _styleHasSpecStack[0] = NO;
    }
    if (!mf_style_stack_push(&_styleStack, &spec)) {
        mf_safety_record_fault(MF_FAULT_BOUNDS_GUARD);
        return;
    }
    _styleHasSpecStack[prevDepth] = YES;
    _styleSpec = mf_style_stack_current(&_styleStack);
    _hasStyleSpec = YES;
    [self _syncThemeFromActiveStyle];
}

- (void)popStyle {
    uint32_t depth = mf_style_stack_depth(&_styleStack);
    if (depth <= 1u || !mf_style_stack_pop(&_styleStack)) {
        mf_safety_record_fault(MF_FAULT_UNBALANCED_SCOPE);
        return;
    }
    uint32_t newDepth = mf_style_stack_depth(&_styleStack);
    _styleSpec = mf_style_stack_current(&_styleStack);
    _hasStyleSpec = (newDepth > 0u) ? _styleHasSpecStack[newDepth - 1u] : NO;
    if (!_hasStyleSpec) {
        _baseTheme = _preStyleLegacyTheme;
    }
    [self _syncThemeFromActiveStyle];
}

- (MfThemeSpec)currentStyle {
    if (_hasStyleSpec) return _styleSpec;
    return mf_style_preset(MF_STYLE_LIQUID_GLASS);
}

- (void)styledBox:(simd_float4)r spec:(const MfBoxStyle *)box {
    if (!box) {
        mf_safety_record_fault(MF_FAULT_NULL_GUARD);
        return;
    }
    if (!mf_ui_guard_rect(r)) return;
    if (!mf_ui_is_finite_f4(box->fill) || !mf_ui_is_finite_f4(box->border) ||
        !mf_ui_is_finite_f4(box->shadow_color) || !mf_ui_is_finite_f4(box->secondary)) {
        mf_safety_record_fault(MF_FAULT_NAN_GUARD);
        return;
    }

    float rad = isfinite(box->radius) ? fmaxf(0.0f, fminf(box->radius, fminf(r.z, r.w) * 0.5f)) : 0.0f;
    float bw  = isfinite(box->border_width) ? fmaxf(0.0f, box->border_width) : 0.0f;
    float ox  = isfinite(box->shadow_offset_x) ? box->shadow_offset_x : 0.0f;
    float oy  = isfinite(box->shadow_offset_y) ? box->shadow_offset_y : 0.0f;
    float sb  = isfinite(box->shadow_blur) ? fmaxf(0.0f, box->shadow_blur) : 0.0f;

    /* Elevation shadow: hard Neobrutalist crisp offset OR soft analytic Gaussian drop shadow */
    if (box->shadow_color.w > 0.001f) {
        simd_float4 shRect = simd_make_float4(r.x + ox, r.y + oy, r.z, r.w);
        if (box->hard_shadow) {
            [_gfx drawRoundedRect:shRect fill:box->shadow_color border:simd_make_float4(0)
                           radius:rad borderWidth:0.0f clip:mf_no_clip() overlay:_overlayMode];
        } else if (sb > 0.01f) {
            MfRectStyle sh = {
                .fill = box->shadow_color, .secondary = simd_make_float4(0),
                .border = simd_make_float4(0), .radius = rad, .border_width = 0.0f,
                .softness = 1.0f, .mode = MF_MAT_SHADOW,
                .extra = simd_make_float4(sb, 0.0f, 0.0f, 0.0f)
            };
            [_gfx drawRect:shRect style:sh clip:mf_no_clip() overlay:_overlayMode];
        }
    }

    /* Surface fill + material mode */
    if (box->material == MF_MATERIAL_BACKDROP_BLUR && !_highContrast) {
        float blurIn = isfinite(box->backdrop_blur) ? box->backdrop_blur : 1.8f;
        float blurStr = (blurIn > 4.0f)
            ? (0.5f + fminf(3.5f, blurIn * 0.1f))
            : fmaxf(0.5f, fminf(4.0f, blurIn > 0.0f ? blurIn : 1.8f));
        MfRectStyle bs = {
            .fill = box->fill,
            .secondary = box->fill,
            .border = box->border,
            .radius = rad,
            .border_width = bw,
            .softness = 0.85f,
            .mode = MF_MAT_BACKDROP_BLUR,
            .extra = simd_make_float4(blurStr, 1.28f, 0.0f, 0.0f)
        };
        [_gfx drawRect:r style:bs clip:mf_no_clip() overlay:_overlayMode];
        return;
    }

    MfMaterialMode mode = MF_MAT_FLAT;
    simd_float4 sec = (box->secondary.w > 0.001f) ? box->secondary : box->fill;
    switch (box->material) {
        case MF_MATERIAL_GLASS:
        case MF_MATERIAL_BACKDROP_BLUR:
            mode = _highContrast ? MF_MAT_FLAT : MF_MAT_GLASS;
            break;
        case MF_MATERIAL_BEVEL:
            mode = MF_MAT_BEVEL_KEY;
            break;
        case MF_MATERIAL_ALUMINUM:
            mode = MF_MAT_ALUMINUM;
            break;
        case MF_MATERIAL_FLAT:
        default:
            if (box->gradient_v) mode = MF_MAT_GRADIENT_V;
            else if (box->gradient_h) mode = MF_MAT_GRADIENT_H;
            else mode = MF_MAT_FLAT;
            break;
    }

    MfRectStyle rs = {
        .fill = box->fill,
        .secondary = sec,
        .border = box->border,
        .radius = rad,
        .border_width = bw,
        .softness = 0.85f,
        .mode = mode,
        .extra = simd_make_float4(0)
    };
    [_gfx drawRect:r style:rs clip:mf_no_clip() overlay:_overlayMode];
}

- (void)safetyBadge:(simd_float4)r {
    if (!mf_ui_guard_rect(r)) return;
    MfSafetyStats ss = mf_safety_get_stats();
    MFMetalStats ms = _gfx ? _gfx.stats : (MFMetalStats){0};
    uint64_t unbal = ss.unbalanced_scopes + ms.unbalancedClipPops;
    BOOL healthy = (ss.live_resources == 0 && ss.total_faults == 0 && unbal == 0);

    simd_float4 accentCol = healthy
        ? _theme.success
        : ((ss.live_resources > 0) ? _theme.danger : _theme.warning);

    float rad = _hasStyleSpec
        ? ((_styleSpec.hard_shadow || _styleSpec.radius_md <= 4.0f) ? _styleSpec.radius_sm : fminf(r.w * 0.5f, _styleSpec.radius_md))
        : (r.w * 0.5f);

    if (_hasStyleSpec) {
        MfBoxStyle bx = mf_box_style_from_theme(&_styleSpec);
        bx.fill = _styleSpec.hard_shadow ? mf_c4_to_f4(_styleSpec.surface)
            : simd_make_float4(accentCol.x, accentCol.y, accentCol.z, _theme.dark ? 0.16f : 0.12f);
        bx.border = _styleSpec.hard_shadow ? mf_c4_to_f4(_styleSpec.border)
            : simd_make_float4(accentCol.x, accentCol.y, accentCol.z, 0.55f);
        bx.radius = rad;
        bx.material = MF_MATERIAL_FLAT;
        if (bx.hard_shadow) {
            bx.shadow_offset_x = 2.0f;
            bx.shadow_offset_y = 2.0f;
        } else {
            bx.shadow_color.w = 0.0f;
        }
        [self styledBox:r spec:&bx];
    } else {
        [_gfx drawRoundedRect:r
                         fill:simd_make_float4(accentCol.x, accentCol.y, accentCol.z, _theme.dark ? 0.16f : 0.12f)
                       border:simd_make_float4(accentCol.x, accentCol.y, accentCol.z, 0.50f)
                       radius:rad borderWidth:[self borderW:1.0f]
                         clip:mf_no_clip() overlay:_overlayMode];
    }

    float dotD = 7.0f;
    float dotX = r.x + 10.0f;
    float dotY = r.y + (r.w - dotD) * 0.5f;
    [_gfx drawRoundedRect:simd_make_float4(dotX, dotY, dotD, dotD)
                     fill:accentCol border:simd_make_float4(0)
                   radius:(dotD * 0.5f) borderWidth:0.0f
                     clip:mf_no_clip() overlay:_overlayMode];

    char msg[96];
    snprintf(msg, sizeof(msg), "%llu leaks · %llu faults · %llu unbalanced",
             (unsigned long long)ss.live_resources,
             (unsigned long long)ss.total_faults,
             (unsigned long long)unbal);
    simd_float4 textCol = (_hasStyleSpec && _styleSpec.hard_shadow) ? _theme.text_primary
                        : (_theme.dark ? accentCol : _theme.text_primary);
    [_gfx drawTextClipped:msg x:(dotX + dotD + 7.0f) y:(r.y + r.w * 0.5f)
                 maxWidth:fmaxf(12.0f, r.z - (dotD + 24.0f))
                     font:MF_FONT_MONO size:[self scaledFont:10.5f] bold:YES
                    color:textCol alpha:1.0f overlay:_overlayMode];
}

/* =========================================================================
 * 20. Zero-Alloc GPU Vector & SVG Widgets (Scratch Tessellation -> Metal)
 * ========================================================================= */
- (void)_submitVecVerts:(uint32_t)vCount indices:(uint32_t)iCount {
    if (!_gfx || !_vecScratch || vCount == 0u || iCount < 3u) return;
    if (_overlayMode) {
        [_gfx drawOverlayTriangles:_vecScratch->vecVerts vertexCount:vCount indices:_vecScratch->svgIndices indexCount:iCount];
    } else {
        [_gfx drawTriangles:_vecScratch->vecVerts vertexCount:vCount indices:_vecScratch->svgIndices indexCount:iCount];
    }
}

- (void)_drawPolylinePoints:(const simd_float2 *)pts count:(uint32_t)count
                  thickness:(float)thick color:(simd_float4)col closed:(BOOL)closed {
    if (!_gfx || !pts || count < 2u || col.w <= 0.001f || thick <= 0.0f) return;
    if (!_overlayMode) {
        [_gfx drawSmoothPolyline:pts count:count thickness:thick color:col closed:closed];
        return;
    }
    MfUiVectorScratch *vs = [self _ensureVecScratch];
    if (!vs) return;
    uint32_t n = count < MF_UI_SVG_MAX_PTS ? count : MF_UI_SVG_MAX_PTS;
    for (uint32_t i = 0; i < n; i++) {
        vs->svgPts[i] = (MfSvgPoint){ pts[i].x, pts[i].y };
    }
    MfSvgStrokeResult sr = mf_svg_tessellate_stroke(
        vs->svgPts, n, closed ? true : false, thick,
        MF_SVG_JOIN_ROUND, MF_SVG_CAP_ROUND, 4.0f, 0.75f,
        vs->svgStrokeVerts, MF_UI_SVG_MAX_STROKE_VTX,
        vs->svgIndices, MF_UI_SVG_MAX_INDICES);
    if (sr.vertex_count == 0u || sr.index_count < 3u) return;
    uint32_t vc = sr.vertex_count < MF_UI_VEC_MAX_VERTS ? sr.vertex_count : MF_UI_VEC_MAX_VERTS;
    for (uint32_t i = 0; i < vc; i++) {
        vs->vecVerts[i] = mf_vec_vertex(simd_make_float2(vs->svgStrokeVerts[i].x, vs->svgStrokeVerts[i].y),
                                        col, vs->svgStrokeVerts[i].aa);
    }
    [_gfx drawOverlayTriangles:vs->vecVerts vertexCount:vc indices:vs->svgIndices indexCount:sr.index_count];
}

- (void)_renderSvgSubpaths:(const MfSvgPathResult *)pr
                   viewBox:(simd_float4)vb
                      rect:(simd_float4)r
                      fill:(simd_float4)fill
                    stroke:(simd_float4)stroke
               strokeWidth:(float)strokeW
               scaleStroke:(BOOL)scaleStroke
          autoStrokeOpen:(BOOL)autoStrokeOpen {
    MfUiVectorScratch *vs = _vecScratch;
    if (!vs || !pr || !pr->valid || pr->vertex_count == 0u || pr->subpath_count == 0u) return;

    float vbX = vb.x, vbY = vb.y, vbW = vb.z, vbH = vb.w;
    if (vbW <= 0.0f || vbH <= 0.0f) {
        vbX = pr->min_x;
        vbY = pr->min_y;
        vbW = fmaxf(1.0f, pr->max_x - pr->min_x);
        vbH = fmaxf(1.0f, pr->max_y - pr->min_y);
    }

    float scale = fminf(r.z / vbW, r.w / vbH);
    if (!isfinite(scale) || scale <= 0.0f) return;
    float ox = r.x + (r.z - vbW * scale) * 0.5f - vbX * scale;
    float oy = r.y + (r.w - vbH * scale) * 0.5f - vbY * scale;

    uint32_t totalV = pr->vertex_count < MF_UI_SVG_MAX_PTS ? pr->vertex_count : MF_UI_SVG_MAX_PTS;
    for (uint32_t i = 0; i < totalV; i++) {
        vs->svgPts[i].x = ox + vs->svgPts[i].x * scale;
        vs->svgPts[i].y = oy + vs->svgPts[i].y * scale;
    }

    float effStrokeW = scaleStroke ? (strokeW * scale) : strokeW;
    uint32_t spCount = pr->subpath_count < MF_UI_SVG_MAX_SUBPATHS ? pr->subpath_count : MF_UI_SVG_MAX_SUBPATHS;

    for (uint32_t s = 0; s < spCount; s++) {
        MfSvgSubpath sp = vs->svgSubpaths[s];
        if (sp.vertex_offset >= totalV || sp.vertex_count == 0u) continue;
        uint32_t scnt = sp.vertex_count;
        if (sp.vertex_offset + scnt > totalV) scnt = totalV - sp.vertex_offset;
        const MfSvgPoint *spts = vs->svgPts + sp.vertex_offset;

        /* 1. Fill closed subpaths via ear-clipping triangulation */
        if (fill.w > 0.001f && sp.closed && scnt >= 3u) {
            uint32_t triIdxN = mf_svg_triangulate(spts, scnt, vs->svgIndices, MF_UI_SVG_MAX_INDICES);
            if (triIdxN >= 3u) {
                uint32_t vc = scnt < MF_UI_VEC_MAX_VERTS ? scnt : MF_UI_VEC_MAX_VERTS;
                for (uint32_t i = 0; i < vc; i++) {
                    vs->vecVerts[i] = mf_vec_vertex(simd_make_float2(spts[i].x, spts[i].y), fill, 1.0f);
                }
                [self _submitVecVerts:vc indices:triIdxN];
            }
            /* Subtle analytical AA edge fringe for opaque fills when no explicit stroke covers the edge */
            if (fill.w >= 0.99f && (stroke.w <= 0.001f || effStrokeW <= 0.0f)) {
                MfSvgStrokeResult fr = mf_svg_tessellate_stroke(
                    spts, scnt, true, 0.45f,
                    MF_SVG_JOIN_ROUND, MF_SVG_CAP_ROUND, 4.0f, 0.7f,
                    vs->svgStrokeVerts, MF_UI_SVG_MAX_STROKE_VTX,
                    vs->svgIndices, MF_UI_SVG_MAX_INDICES);
                if (fr.vertex_count > 0u && fr.index_count >= 3u) {
                    uint32_t vc = fr.vertex_count < MF_UI_VEC_MAX_VERTS ? fr.vertex_count : MF_UI_VEC_MAX_VERTS;
                    for (uint32_t i = 0; i < vc; i++) {
                        vs->vecVerts[i] = mf_vec_vertex(simd_make_float2(vs->svgStrokeVerts[i].x, vs->svgStrokeVerts[i].y),
                                                        fill, vs->svgStrokeVerts[i].aa);
                    }
                    [self _submitVecVerts:vc indices:fr.index_count];
                }
            }
        }

        /* 2. Antialiased stroke pass (explicit stroke, or automatic stroke for open subpaths in filled icon mode) */
        simd_float4 stCol = stroke;
        float stW = effStrokeW;
        if (autoStrokeOpen && !sp.closed && (stCol.w <= 0.001f || stW <= 0.0f) && fill.w > 0.001f) {
            stCol = fill;
            stW = fmaxf(1.4f, fminf(r.z, r.w) * 0.085f);
        }
        if (stCol.w > 0.001f && stW > 0.0f && scnt >= 2u) {
            MfSvgStrokeResult sr = mf_svg_tessellate_stroke(
                spts, scnt, sp.closed, stW,
                MF_SVG_JOIN_ROUND, MF_SVG_CAP_ROUND, 4.0f, 0.75f,
                vs->svgStrokeVerts, MF_UI_SVG_MAX_STROKE_VTX,
                vs->svgIndices, MF_UI_SVG_MAX_INDICES);
            if (sr.vertex_count > 0u && sr.index_count >= 3u) {
                uint32_t vc = sr.vertex_count < MF_UI_VEC_MAX_VERTS ? sr.vertex_count : MF_UI_VEC_MAX_VERTS;
                for (uint32_t i = 0; i < vc; i++) {
                    vs->vecVerts[i] = mf_vec_vertex(simd_make_float2(vs->svgStrokeVerts[i].x, vs->svgStrokeVerts[i].y),
                                                    stCol, vs->svgStrokeVerts[i].aa);
                }
                [self _submitVecVerts:vc indices:sr.index_count];
            }
        }
    }
}

- (void)svgIcon:(MfIconId)icon rect:(simd_float4)r color:(simd_float4)color strokeWidth:(float)strokeW {
    if (!mf_ui_guard_rect(r)) return;
    if (!mf_ui_is_finite_f4(color) || !isfinite(strokeW)) {
        mf_safety_record_fault(MF_FAULT_NAN_GUARD);
        return;
    }
    const char *pathD = mf_svg_builtin_icon((uint32_t)icon);
    if (!pathD) {
        mf_safety_record_fault(MF_FAULT_BOUNDS_GUARD);
        return;
    }
    MfUiVectorScratch *vs = [self _ensureVecScratch];
    if (!vs) return;
    float scale = fminf(r.z, r.w) / 24.0f;
    float tol = fmaxf(0.05f, 0.30f / fmaxf(0.15f, scale));
    MfSvgPathResult pr = mf_svg_parse_path(pathD, strlen(pathD), tol,
                                           vs->svgPts, MF_UI_SVG_MAX_PTS,
                                           vs->svgSubpaths, MF_UI_SVG_MAX_SUBPATHS);
    simd_float4 vb = simd_make_float4(0.0f, 0.0f, 24.0f, 24.0f);
    if (strokeW > 0.0f) {
        [self _renderSvgSubpaths:&pr viewBox:vb rect:r
                            fill:simd_make_float4(0) stroke:color strokeWidth:strokeW
                     scaleStroke:NO autoStrokeOpen:NO];
    } else {
        [self _renderSvgSubpaths:&pr viewBox:vb rect:r
                            fill:color stroke:simd_make_float4(0) strokeWidth:0.0f
                     scaleStroke:NO autoStrokeOpen:YES];
    }
}

- (void)svgPath:(const char *)pathD viewBox:(simd_float4)vb rect:(simd_float4)r
           fill:(simd_float4)fill stroke:(simd_float4)stroke strokeWidth:(float)strokeW {
    if (!pathD) {
        mf_safety_record_fault(MF_FAULT_NULL_GUARD);
        return;
    }
    if (!mf_ui_guard_rect(r)) return;
    if (!mf_ui_is_finite_f4(vb) || !mf_ui_is_finite_f4(fill) ||
        !mf_ui_is_finite_f4(stroke) || !isfinite(strokeW)) {
        mf_safety_record_fault(MF_FAULT_NAN_GUARD);
        return;
    }
    MfUiVectorScratch *vs = [self _ensureVecScratch];
    if (!vs) return;
    float vbScale = (vb.z > 0.0f && vb.w > 0.0f) ? fminf(r.z / vb.z, r.w / vb.w) : 1.0f;
    float tol = fmaxf(0.05f, 0.35f / fmaxf(0.15f, vbScale));
    MfSvgPathResult pr = mf_svg_parse_path(pathD, strlen(pathD), tol,
                                           vs->svgPts, MF_UI_SVG_MAX_PTS,
                                           vs->svgSubpaths, MF_UI_SVG_MAX_SUBPATHS);
    [self _renderSvgSubpaths:&pr viewBox:vb rect:r
                        fill:fill stroke:stroke strokeWidth:fmaxf(0.0f, strokeW)
                 scaleStroke:NO autoStrokeOpen:NO];
}

- (void)svgDoc:(const MfSvgDoc *)doc rect:(simd_float4)r {
    if (!doc) {
        mf_safety_record_fault(MF_FAULT_NULL_GUARD);
        return;
    }
    if (!mf_ui_guard_rect(r)) return;
    MfUiVectorScratch *vs = [self _ensureVecScratch];
    if (!vs) return;

    simd_float4 vb;
    if (doc->has_viewbox && doc->viewbox_w > 0.0f && doc->viewbox_h > 0.0f) {
        vb = simd_make_float4(doc->viewbox_x, doc->viewbox_y, doc->viewbox_w, doc->viewbox_h);
    } else if (doc->width > 0.0f && doc->height > 0.0f) {
        vb = simd_make_float4(0.0f, 0.0f, doc->width, doc->height);
    } else {
        vb = simd_make_float4(0.0f, 0.0f, 100.0f, 100.0f);
    }

    float scale = fminf(r.z / vb.z, r.w / vb.w);
    float tol = fmaxf(0.05f, 0.35f / fmaxf(0.15f, scale));
    uint32_t nShapes = doc->shape_count < MF_SVG_MAX_SHAPES ? doc->shape_count : MF_SVG_MAX_SHAPES;

    for (uint32_t i = 0; i < nShapes; i++) {
        const MfSvgShape *sh = &doc->shapes[i];
        float op = isfinite(sh->opacity) ? mf_ui_clamp01(sh->opacity) : 1.0f;
        if (op <= 0.001f) continue;

        simd_float4 fill = sh->has_fill ? mf_c4_to_f4(sh->fill) : simd_make_float4(0);
        simd_float4 stroke = sh->has_stroke ? mf_c4_to_f4(sh->stroke) : simd_make_float4(0);
        fill.w *= op;
        stroke.w *= op;
        if (fill.w <= 0.001f && stroke.w <= 0.001f) continue;

        MfSvgPathResult pr = mf_svg_shape_flatten(doc, i, tol,
                                                  vs->svgPts, MF_UI_SVG_MAX_PTS,
                                                  vs->svgSubpaths, MF_UI_SVG_MAX_SUBPATHS);
        [self _renderSvgSubpaths:&pr viewBox:vb rect:r
                            fill:fill stroke:stroke strokeWidth:fmaxf(0.0f, sh->stroke_width)
                     scaleStroke:YES autoStrokeOpen:NO];
    }
}

/* =========================================================================
 * 21. Data Visualization, Live Audio FFT Spectrum & Interactive Node-Graph
 * ========================================================================= */
static void mf_ui_format_num(float v, char *buf, size_t cap) {
    if (!isfinite(v)) {
        snprintf(buf, cap, "0");
        return;
    }
    float av = fabsf(v);
    if (av >= 1000000.0f) {
        snprintf(buf, cap, "%.1fM", v / 1000000.0f);
    } else if (av >= 1000.0f) {
        snprintf(buf, cap, "%.1fk", v / 1000.0f);
    } else if (av >= 100.0f || fabsf(v - roundf(v)) < 0.01f) {
        snprintf(buf, cap, "%.0f", v);
    } else if (av >= 10.0f) {
        snprintf(buf, cap, "%.1f", v);
    } else {
        snprintf(buf, cap, "%.2f", v);
    }
}

/* 21a. Multi-Series LTTB Line / Area Chart */
- (void)lineChart:(const char *)wid rect:(simd_float4)r title:(const char *)title
           series:(const MfLineChartSeries *)series seriesCount:(int)seriesCount {
    (void)wid;
    if (!mf_ui_guard_rect(r)) return;
    if (!series) {
        mf_safety_record_fault(MF_FAULT_NULL_GUARD);
        return;
    }
    if (seriesCount <= 0) {
        mf_safety_record_fault(MF_FAULT_BOUNDS_GUARD);
        return;
    }

    [self card:r title:title elevation:8.0f];

    /* Right-aligned compact legend pills in header */
    float pad = 14.0f;
    float headerH = (title && *title) ? 34.0f : 24.0f;
    float legX = r.x + r.z - pad;
    float legY = r.y + 18.0f;
    float titleRight = r.x + pad + ((title && *title)
        ? [_gfx measureTextWidth:title font:MF_FONT_SANS size:[self scaledFont:13.0f] bold:YES] + 16.0f
        : 0.0f);
    for (int s = seriesCount - 1; s >= 0; s--) {
        const char *sname = series[s].name;
        if (!sname || !*sname) continue;
        float tw = [_gfx measureTextWidth:sname font:MF_FONT_MONO size:10.0f bold:YES];
        float pillW = tw + 20.0f;
        if (legX - pillW < titleRight) break;
        legX -= pillW;
        simd_float4 sc = mf_ui_is_finite_f4(series[s].color) ? series[s].color : _theme.accent;
        [_gfx drawRoundedRect:simd_make_float4(legX, legY - 8.5f, pillW, 17.0f)
                         fill:simd_make_float4(sc.x, sc.y, sc.z, _theme.dark ? 0.16f : 0.11f)
                       border:simd_make_float4(sc.x, sc.y, sc.z, 0.45f)
                       radius:8.5f borderWidth:0.8f clip:mf_no_clip() overlay:_overlayMode];
        [_gfx drawRoundedRect:simd_make_float4(legX + 5.0f, legY - 3.0f, 6.0f, 6.0f)
                         fill:sc border:simd_make_float4(0) radius:3.0f borderWidth:0.0f
                         clip:mf_no_clip() overlay:_overlayMode];
        [_gfx drawText:sname x:(legX + 14.0f) y:legY align:MF_ALIGN_LEFT
                  font:MF_FONT_MONO size:10.0f bold:YES color:_theme.text_primary
                 alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];
        legX -= 6.0f;
    }

    float yAxisW = 44.0f;
    float plotX = r.x + pad + yAxisW;
    float plotY = r.y + headerH + 4.0f;
    float plotW = fmaxf(20.0f, r.z - pad * 2.0f - yAxisW);
    float plotH = fmaxf(20.0f, r.w - headerH - pad - 12.0f);
    simd_float4 plotR = simd_make_float4(plotX, plotY, plotW, plotH);

    /* Find finite global Y bounds & max series length */
    float yMin = INFINITY, yMax = -INFINITY;
    uint32_t maxCount = 0u;
    for (int s = 0; s < seriesCount; s++) {
        if (!series[s].values || series[s].count == 0u) continue;
        if (series[s].count > maxCount) maxCount = series[s].count;
        for (uint32_t i = 0; i < series[s].count; i++) {
            float v = series[s].values[i];
            if (isfinite(v)) {
                if (v < yMin) yMin = v;
                if (v > yMax) yMax = v;
            }
        }
    }
    if (!isfinite(yMin) || !isfinite(yMax) || maxCount < 2u) {
        [_gfx drawText:"No series data" x:(plotX + plotW * 0.5f) y:(plotY + plotH * 0.5f)
                 align:MF_ALIGN_CENTER font:MF_FONT_SANS size:12.0f bold:NO color:_theme.text_muted
                 alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];
        return;
    }

    MfNiceTicks ticks = mf_chart_nice_ticks(yMin, yMax, 5u);
    float lo = ticks.valid ? ticks.nice_min : yMin;
    float hi = ticks.valid ? ticks.nice_max : yMax;
    float ySpan = fmaxf(1e-5f, hi - lo);

    /* Horizontal gridlines + Y-axis labels */
    uint32_t tCnt = ticks.valid ? ticks.tick_count : 0u;
    for (uint32_t ti = 0; ti < tCnt; ti++) {
        float tv = ticks.ticks[ti];
        float normY = (tv - lo) / ySpan;
        if (normY < -0.02f || normY > 1.02f) continue;
        float gy = plotY + plotH - normY * plotH;
        [_gfx drawLineFrom:simd_make_float2(plotX, gy) to:simd_make_float2(plotX + plotW, gy)
                     color:simd_make_float4(_theme.border.x, _theme.border.y, _theme.border.z, _theme.dark ? 0.55f : 0.70f)
                 thickness:1.0f dashed:3.0f flowSpeed:0.0f overlay:_overlayMode];
        char tbuf[24];
        mf_ui_format_num(tv, tbuf, sizeof(tbuf));
        [_gfx drawText:tbuf x:(plotX - 7.0f) y:gy align:MF_ALIGN_RIGHT
                  font:MF_FONT_MONO size:9.5f bold:NO color:_theme.text_muted
                 alpha:0.92f clip:mf_no_clip() overlay:_overlayMode];
    }

    /* Plot series with LTTB downsampling + GPU area fill + smooth polyline */
    MfUiVectorScratch *vs = [self _ensureVecScratch];
    if (!vs) return;
    [_gfx pushClipRect:simd_make_float4(plotX - 2.0f, plotY - 4.0f, plotW + 4.0f, plotH + 8.0f)];

    uint32_t targetPts = (uint32_t)fminf((float)MF_UI_CHART_MAX_PTS, fmaxf(32.0f, plotW * 0.70f));
    BOOL plotHovered = [self hitTestRect:plotR];
    float bestHitDist = 36.0f;
    float bestHitX = 0.0f, bestHitY = 0.0f, bestHitVal = 0.0f;
    int bestHitSeries = -1;
    simd_float4 bestHitColor = _theme.accent;

    for (int s = 0; s < seriesCount; s++) {
        if (!series[s].values || series[s].count < 2u) continue;
        simd_float4 col = mf_ui_is_finite_f4(series[s].color) ? series[s].color : _theme.accent;
        uint32_t n = mf_chart_lttb(NULL, series[s].values, series[s].count, targetPts, vs->chartPts);
        if (n < 2u) continue;
        if (n > MF_UI_CHART_MAX_PTS) n = MF_UI_CHART_MAX_PTS;

        float xDenom = fmaxf(1.0f, (float)(series[s].count - 1u));
        for (uint32_t i = 0; i < n; i++) {
            float sx = plotX + (vs->chartPts[i].x / xDenom) * plotW;
            float sy = plotY + plotH - ((vs->chartPts[i].y - lo) / ySpan) * plotH;
            vs->chartScreenPts[i] = simd_make_float2(sx, sy);
        }

        /* Translucent vertical-gradient GPU area triangle strip */
        if (series[s].fill_area && n * 2u <= MF_UI_VEC_MAX_VERTS && (n - 1u) * 6u <= MF_UI_SVG_MAX_INDICES) {
            simd_float4 topC = simd_make_float4(col.x, col.y, col.z, _theme.dark ? 0.24f : 0.18f);
            simd_float4 botC = simd_make_float4(col.x, col.y, col.z, 0.01f);
            float baseY = plotY + plotH;
            for (uint32_t i = 0; i < n; i++) {
                vs->vecVerts[i * 2u]      = mf_vec_vertex(vs->chartScreenPts[i], topC, 1.0f);
                vs->vecVerts[i * 2u + 1u] = mf_vec_vertex(simd_make_float2(vs->chartScreenPts[i].x, baseY), botC, 1.0f);
            }
            uint32_t idxN = 0u;
            for (uint32_t i = 0; i + 1u < n; i++) {
                uint32_t a = i * 2u, b = a + 1u, c = a + 2u, d = a + 3u;
                vs->svgIndices[idxN++] = a; vs->svgIndices[idxN++] = b; vs->svgIndices[idxN++] = c;
                vs->svgIndices[idxN++] = c; vs->svgIndices[idxN++] = b; vs->svgIndices[idxN++] = d;
            }
            [self _submitVecVerts:(n * 2u) indices:idxN];
        }

        [self _drawPolylinePoints:vs->chartScreenPts count:n thickness:2.2f color:col closed:NO];

        /* Interactive hover hit detection via mf_chart_hit_series (only built when hovered) */
        if (plotHovered) {
            MfChartPoint hitPts[MF_UI_CHART_MAX_PTS];
            for (uint32_t i = 0; i < n; i++) {
                hitPts[i] = (MfChartPoint){ vs->chartScreenPts[i].x, vs->chartScreenPts[i].y };
            }
            MfChartHit hit = mf_chart_hit_series(hitPts, n, (float)_mouse.x, (float)_mouse.y, bestHitDist);
            if (hit.index >= 0 && (uint32_t)hit.index < n && hit.distance < bestHitDist) {
                bestHitDist = hit.distance;
                bestHitX = hit.point_x;
                bestHitY = hit.point_y;
                bestHitVal = vs->chartPts[hit.index].y;
                bestHitSeries = s;
                bestHitColor = col;
            }
        }
    }

    /* Interactive crosshair + active dot + tooltip */
    if (plotHovered && bestHitSeries >= 0) {
        [_gfx drawLineFrom:simd_make_float2(bestHitX, plotY) to:simd_make_float2(bestHitX, plotY + plotH)
                     color:simd_make_float4(_theme.text_muted.x, _theme.text_muted.y, _theme.text_muted.z, 0.75f)
                 thickness:1.0f dashed:3.0f flowSpeed:0.0f overlay:_overlayMode];
        [_gfx drawRoundedRect:simd_make_float4(bestHitX - 4.5f, bestHitY - 4.5f, 9.0f, 9.0f)
                         fill:bestHitColor border:mf_rgba(0xFFFFFF, 1.0f)
                       radius:4.5f borderWidth:1.6f clip:mf_no_clip() overlay:_overlayMode];
        char vbuf[24], tip[96];
        mf_ui_format_num(bestHitVal, vbuf, sizeof(vbuf));
        const char *sn = series[bestHitSeries].name ? series[bestHitSeries].name : "Series";
        snprintf(tip, sizeof(tip), "%s: %s", sn, vbuf);
        [self setTooltip:tip forRect:simd_make_float4(bestHitX - 10.0f, bestHitY - 10.0f, 20.0f, 20.0f)];
    }

    [_gfx popClipRect];
}

/* 21b. OHLC Financial Candlestick Chart (+ Volume Histogram & Crosshair) */
- (void)candlestickChart:(const char *)wid rect:(simd_float4)r title:(const char *)title
                 candles:(const MfOhlcCandle *)candles count:(uint32_t)count {
    (void)wid;
    if (!mf_ui_guard_rect(r)) return;
    if (!candles) {
        mf_safety_record_fault(MF_FAULT_NULL_GUARD);
        return;
    }
    if (count == 0u) {
        mf_safety_record_fault(MF_FAULT_BOUNDS_GUARD);
        return;
    }

    [self card:r title:title elevation:8.0f];

    MfOhlcBounds b = mf_chart_ohlc_bounds(candles, count);
    float pad = 14.0f;
    float headerH = (title && *title) ? 34.0f : 22.0f;

    if (!b.valid) {
        [_gfx drawText:"No OHLC data" x:(r.x + r.z * 0.5f) y:(r.y + r.w * 0.5f)
                 align:MF_ALIGN_CENTER font:MF_FONT_SANS size:12.0f bold:NO color:_theme.text_muted
                 alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];
        return;
    }

    /* Header bullish/bearish tally */
    char tally[48];
    snprintf(tally, sizeof(tally), "▲ %u  ▼ %u", b.bullish_count, b.bearish_count);
    [_gfx drawText:tally x:(r.x + r.z - pad) y:(r.y + 19.0f) align:MF_ALIGN_RIGHT
              font:MF_FONT_MONO size:10.5f bold:YES color:_theme.text_muted
             alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];

    float yAxisW = 48.0f;
    float plotX = r.x + pad + yAxisW;
    float plotY = r.y + headerH + 4.0f;
    float plotW = fmaxf(20.0f, r.z - pad * 2.0f - yAxisW);
    float plotH = fmaxf(28.0f, r.w - headerH - pad - 10.0f);
    BOOL hasVol = (b.max_volume > 0.0f && plotH >= 64.0f);
    float volH = hasVol ? (plotH * 0.20f) : 0.0f;
    float priceH = hasVol ? (plotH - volH - 6.0f) : plotH;

    MfNiceTicks ticks = mf_chart_nice_ticks(b.min_price, b.max_price, 5u);
    float lo = ticks.valid ? ticks.nice_min : b.min_price;
    float hi = ticks.valid ? ticks.nice_max : b.max_price;
    float pSpan = fmaxf(1e-5f, hi - lo);

    uint32_t tCnt = ticks.valid ? ticks.tick_count : 0u;
    for (uint32_t ti = 0; ti < tCnt; ti++) {
        float tv = ticks.ticks[ti];
        float normY = (tv - lo) / pSpan;
        if (normY < -0.02f || normY > 1.02f) continue;
        float gy = plotY + priceH - normY * priceH;
        [_gfx drawLineFrom:simd_make_float2(plotX, gy) to:simd_make_float2(plotX + plotW, gy)
                     color:simd_make_float4(_theme.border.x, _theme.border.y, _theme.border.z, _theme.dark ? 0.50f : 0.65f)
                 thickness:1.0f dashed:3.0f flowSpeed:0.0f overlay:_overlayMode];
        char pbuf[24];
        mf_ui_format_num(tv, pbuf, sizeof(pbuf));
        [_gfx drawText:pbuf x:(plotX - 7.0f) y:gy align:MF_ALIGN_RIGHT
                  font:MF_FONT_MONO size:9.5f bold:NO color:_theme.text_muted
                 alpha:0.92f clip:mf_no_clip() overlay:_overlayMode];
    }

    simd_float4 plotR = simd_make_float4(plotX, plotY, plotW, plotH);
    [_gfx pushClipRect:plotR];

    float slotW = plotW / (float)count;
    float bodyW = fmaxf(2.0f, fminf(18.0f, slotW * 0.66f));
    BOOL plotHov = [self hitTestRect:plotR];
    int32_t hovIdx = -1;
    if (plotHov) {
        int32_t idx = (int32_t)floorf(((float)_mouse.x - plotX) / fmaxf(1e-3f, slotW));
        if (idx >= 0 && (uint32_t)idx < count) hovIdx = idx;
    }

    for (uint32_t i = 0; i < count; i++) {
        const MfOhlcCandle *c = &candles[i];
        if (!isfinite(c->open) || !isfinite(c->high) || !isfinite(c->low) || !isfinite(c->close)) continue;
        BOOL bull = (c->close >= c->open);
        simd_float4 col = bull ? _theme.success : _theme.danger;
        float cx = plotX + ((float)i + 0.5f) * slotW;

        if ((int32_t)i == hovIdx) {
            [_gfx drawRoundedRect:simd_make_float4(plotX + (float)i * slotW, plotY, slotW, plotH)
                             fill:simd_make_float4(_theme.accent.x, _theme.accent.y, _theme.accent.z, 0.10f)
                           border:simd_make_float4(0) radius:0.0f borderWidth:0.0f
                             clip:mf_no_clip() overlay:_overlayMode];
        }

        float yHigh  = plotY + priceH - ((c->high - lo) / pSpan) * priceH;
        float yLow   = plotY + priceH - ((c->low - lo) / pSpan) * priceH;
        float yOpen  = plotY + priceH - ((c->open - lo) / pSpan) * priceH;
        float yClose = plotY + priceH - ((c->close - lo) / pSpan) * priceH;

        /* High-to-low wick */
        [_gfx drawLineFrom:simd_make_float2(cx, yHigh) to:simd_make_float2(cx, yLow)
                     color:col thickness:1.35f dashed:0.0f flowSpeed:0.0f overlay:_overlayMode];

        /* Open-to-close candle body */
        float topY = fminf(yOpen, yClose);
        float bh = fmaxf(2.0f, fabsf(yClose - yOpen));
        [_gfx drawRoundedRect:simd_make_float4(cx - bodyW * 0.5f, topY, bodyW, bh)
                         fill:col border:simd_make_float4(0)
                       radius:fminf(2.0f, bodyW * 0.25f) borderWidth:0.0f
                         clip:mf_no_clip() overlay:_overlayMode];

        /* Optional bottom volume histogram bar */
        if (hasVol && isfinite(c->volume) && c->volume > 0.0f) {
            float vh = fmaxf(1.5f, (c->volume / b.max_volume) * volH);
            float vy = plotY + plotH - vh;
            [_gfx drawRoundedRect:simd_make_float4(cx - bodyW * 0.45f, vy, bodyW * 0.9f, vh)
                             fill:simd_make_float4(col.x, col.y, col.z, 0.30f)
                           border:simd_make_float4(0) radius:1.0f borderWidth:0.0f
                             clip:mf_no_clip() overlay:_overlayMode];
        }
    }

    if (hovIdx >= 0 && (uint32_t)hovIdx < count) {
        const MfOhlcCandle *c = &candles[hovIdx];
        if (isfinite(c->open) && isfinite(c->close)) {
            float cx = plotX + ((float)hovIdx + 0.5f) * slotW;
            float cy = plotY + priceH - ((c->close - lo) / pSpan) * priceH;
            [_gfx drawLineFrom:simd_make_float2(cx, plotY) to:simd_make_float2(cx, plotY + plotH)
                         color:simd_make_float4(_theme.text_muted.x, _theme.text_muted.y, _theme.text_muted.z, 0.70f)
                     thickness:1.0f dashed:3.0f flowSpeed:0.0f overlay:_overlayMode];
            [_gfx drawLineFrom:simd_make_float2(plotX, cy) to:simd_make_float2(plotX + plotW, cy)
                         color:simd_make_float4(_theme.text_muted.x, _theme.text_muted.y, _theme.text_muted.z, 0.55f)
                     thickness:1.0f dashed:3.0f flowSpeed:0.0f overlay:_overlayMode];
            char tip[112];
            snprintf(tip, sizeof(tip), "O %.2f  H %.2f  L %.2f  C %.2f", c->open, c->high, c->low, c->close);
            [self setTooltip:tip forRect:simd_make_float4(cx - 12.0f, cy - 12.0f, 24.0f, 24.0f)];
        }
    }

    [_gfx popClipRect];
}

/* 21c. GPU Vector Donut / Pie Chart (Analytical Edge-AA Ring Mesh + Center KPI + Legend) */
- (void)donutChart:(const char *)wid rect:(simd_float4)r title:(const char *)title
             items:(const MfDonutItem *)items count:(int)count innerRatio:(float)innerRatio {
    (void)wid;
    if (!mf_ui_guard_rect(r)) return;
    if (!items) {
        mf_safety_record_fault(MF_FAULT_NULL_GUARD);
        return;
    }
    if (count <= 0) {
        mf_safety_record_fault(MF_FAULT_BOUNDS_GUARD);
        return;
    }
    if (!isfinite(innerRatio)) {
        mf_safety_record_fault(MF_FAULT_NAN_GUARD);
        return;
    }

    [self card:r title:title elevation:8.0f];

    int n = count < 64 ? count : 64;
    float vals[64];
    float total = 0.0f;
    for (int i = 0; i < n; i++) {
        float v = (isfinite(items[i].value) && items[i].value > 0.0f) ? items[i].value : 0.0f;
        vals[i] = v;
        total += v;
    }

    float pad = 14.0f;
    float headerH = (title && *title) ? 32.0f : 14.0f;
    float innerX = r.x + pad;
    float innerY = r.y + headerH;
    float innerW = fmaxf(24.0f, r.z - pad * 2.0f);
    float innerH = fmaxf(24.0f, r.w - headerH - pad);

    if (total <= 1e-6f) {
        [_gfx drawText:"No slice data" x:(innerX + innerW * 0.5f) y:(innerY + innerH * 0.5f)
                 align:MF_ALIGN_CENTER font:MF_FONT_SANS size:12.0f bold:NO color:_theme.text_muted
                 alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];
        return;
    }

    BOOL sideLegend = (innerW >= innerH * 1.32f);
    float donutZoneW = sideLegend ? (innerW * 0.54f) : innerW;
    float donutZoneH = sideLegend ? innerH : (innerH * 0.66f);
    float cx = innerX + donutZoneW * 0.5f;
    float cy = innerY + donutZoneH * 0.5f;
    float outerR = fmaxf(14.0f, fminf(donutZoneW, donutZoneH) * 0.45f);
    float ir = fmaxf(0.0f, fminf(0.86f, innerRatio));
    float innerR = outerR * ir;

    MfDonutSlice slices[64];
    uint32_t sliceN = mf_chart_donut_slices(vals, (uint32_t)n, -(float)M_PI_2, 0.024f,
                                            cx, cy, (outerR + innerR) * 0.5f, slices, 64u);

    /* Hover slice detection via polar coordinates */
    int hoveredSlice = -1;
    if ([self hitTestRect:r]) {
        float dx = (float)_mouse.x - cx;
        float dy = (float)_mouse.y - cy;
        float dist = sqrtf(dx * dx + dy * dy);
        if (dist >= fmaxf(0.0f, innerR - 4.0f) && dist <= outerR + 8.0f) {
            float ang = atan2f(dy, dx);
            while (ang < -(float)M_PI_2) ang += 2.0f * (float)M_PI;
            while (ang >= 1.5f * (float)M_PI) ang -= 2.0f * (float)M_PI;
            for (uint32_t s = 0; s < sliceN; s++) {
                if (ang >= slices[s].start_angle && ang <= slices[s].end_angle) {
                    hoveredSlice = (int)s;
                    _anyHover = YES;
                    break;
                }
            }
        }
    }

    /* Tessellate all donut slices into single GPU vector mesh with analytical outer/inner AA feather */
    MfUiVectorScratch *vs = [self _ensureVecScratch];
    if (!vs) return;
    uint32_t vtxN = 0u;
    uint32_t idxN = 0u;
    const float feather = 0.85f;

    for (uint32_t s = 0; s < sliceN; s++) {
        uint32_t srcIdx = slices[s].source_index;
        if (srcIdx >= (uint32_t)n) continue;
        float a0 = slices[s].start_angle;
        float a1 = slices[s].end_angle;
        float span = a1 - a0;
        if (span <= 1e-4f) continue;

        BOOL isHov = ((int)s == hoveredSlice);
        float rOut = outerR + (isHov ? 4.5f : 0.0f);
        float rIn  = innerR;
        simd_float4 col = mf_ui_is_finite_f4(items[srcIdx].color) ? items[srcIdx].color : _theme.accent;
        if (hoveredSlice >= 0 && !isHov) {
            col.w *= 0.72f;
        }

        uint32_t segs = (uint32_t)fmaxf(6.0f, ceilf(span * rOut / 5.0f));
        if (segs > 48u) segs = 48u;

        if (rIn >= 2.0f) {
            /* 4-ring AA strip per station: innerAA(0), innerSolid(1), outerSolid(1), outerAA(0) */
            uint32_t needV = (segs + 1u) * 4u;
            uint32_t needI = segs * 18u;
            if (vtxN + needV > MF_UI_VEC_MAX_VERTS || idxN + needI > MF_UI_SVG_MAX_INDICES) break;
            uint32_t base = vtxN;
            float r0 = fmaxf(0.0f, rIn - feather);
            float r1 = rIn;
            float r2 = rOut;
            float r3 = rOut + feather;
            for (uint32_t k = 0; k <= segs; k++) {
                float ang = a0 + span * ((float)k / (float)segs);
                float ca = cosf(ang), sa = sinf(ang);
                vs->vecVerts[vtxN++] = mf_vec_vertex(simd_make_float2(cx + ca * r0, cy + sa * r0), col, 0.0f);
                vs->vecVerts[vtxN++] = mf_vec_vertex(simd_make_float2(cx + ca * r1, cy + sa * r1), col, 1.0f);
                vs->vecVerts[vtxN++] = mf_vec_vertex(simd_make_float2(cx + ca * r2, cy + sa * r2), col, 1.0f);
                vs->vecVerts[vtxN++] = mf_vec_vertex(simd_make_float2(cx + ca * r3, cy + sa * r3), col, 0.0f);
            }
            for (uint32_t k = 0; k < segs; k++) {
                uint32_t c0 = base + k * 4u;
                uint32_t c1 = c0 + 4u;
                for (uint32_t band = 0; band < 3u; band++) {
                    vs->svgIndices[idxN++] = c0 + band;
                    vs->svgIndices[idxN++] = c0 + band + 1u;
                    vs->svgIndices[idxN++] = c1 + band;
                    vs->svgIndices[idxN++] = c1 + band;
                    vs->svgIndices[idxN++] = c0 + band + 1u;
                    vs->svgIndices[idxN++] = c1 + band + 1u;
                }
            }
        } else {
            /* Solid pie fan + outer AA feather rim */
            uint32_t needV = 1u + (segs + 1u) * 2u;
            uint32_t needI = segs * 9u;
            if (vtxN + needV > MF_UI_VEC_MAX_VERTS || idxN + needI > MF_UI_SVG_MAX_INDICES) break;
            uint32_t centerIdx = vtxN;
            vs->vecVerts[vtxN++] = mf_vec_vertex(simd_make_float2(cx, cy), col, 1.0f);
            uint32_t rimBase = vtxN;
            for (uint32_t k = 0; k <= segs; k++) {
                float ang = a0 + span * ((float)k / (float)segs);
                float ca = cosf(ang), sa = sinf(ang);
                vs->vecVerts[vtxN++] = mf_vec_vertex(simd_make_float2(cx + ca * rOut, cy + sa * rOut), col, 1.0f);
                vs->vecVerts[vtxN++] = mf_vec_vertex(simd_make_float2(cx + ca * (rOut + feather), cy + sa * (rOut + feather)), col, 0.0f);
            }
            for (uint32_t k = 0; k < segs; k++) {
                uint32_t p0 = rimBase + k * 2u;
                uint32_t p1 = p0 + 2u;
                vs->svgIndices[idxN++] = centerIdx; vs->svgIndices[idxN++] = p0; vs->svgIndices[idxN++] = p1;
                vs->svgIndices[idxN++] = p0; vs->svgIndices[idxN++] = p0 + 1u; vs->svgIndices[idxN++] = p1;
                vs->svgIndices[idxN++] = p1; vs->svgIndices[idxN++] = p0 + 1u; vs->svgIndices[idxN++] = p1 + 1u;
            }
        }
    }
    [self _submitVecVerts:vtxN indices:idxN];

    /* Center KPI readout for Donut mode */
    if (ir >= 0.35f && innerR >= 22.0f) {
        char kpiBig[28], kpiSub[32];
        if (hoveredSlice >= 0 && (uint32_t)hoveredSlice < sliceN) {
            const MfDonutSlice *hs = &slices[hoveredSlice];
            snprintf(kpiBig, sizeof(kpiBig), "%.1f%%", hs->fraction * 100.0f);
            const char *lbl = items[hs->source_index].label ? items[hs->source_index].label : "Slice";
            snprintf(kpiSub, sizeof(kpiSub), "%s", lbl);
        } else {
            mf_ui_format_num(total, kpiBig, sizeof(kpiBig));
            snprintf(kpiSub, sizeof(kpiSub), "TOTAL");
        }
        [_gfx drawText:kpiBig x:cx y:(cy - 5.0f) align:MF_ALIGN_CENTER
                  font:MF_FONT_MONO size:[self scaledFont:14.0f] bold:YES color:_theme.text_primary
                 alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];
        simd_float4 kpiClip = simd_make_float4(cx - innerR + 4.0f, cy - innerR,
                                               fmaxf(12.0f, (innerR - 4.0f) * 2.0f),
                                               fmaxf(12.0f, innerR * 2.0f));
        [_gfx drawText:kpiSub x:cx y:(cy + 10.0f) align:MF_ALIGN_CENTER
                  font:MF_FONT_SANS size:[self scaledFont:9.5f] bold:NO color:_theme.text_muted
                 alpha:0.95f clip:kpiClip overlay:_overlayMode];
    }

    /* Compact Legend */
    if (sideLegend) {
        float lx = innerX + donutZoneW + 8.0f;
        float lw = fmaxf(40.0f, innerW - donutZoneW - 8.0f);
        float rowH = 19.0f;
        uint32_t maxRows = (uint32_t)fmaxf(1.0f, floorf(innerH / rowH));
        uint32_t showN = sliceN < maxRows ? sliceN : maxRows;
        float startY = innerY + fmaxf(0.0f, (innerH - (float)showN * rowH) * 0.5f);
        for (uint32_t s = 0; s < showN; s++) {
            uint32_t srcIdx = slices[s].source_index;
            simd_float4 col = mf_ui_is_finite_f4(items[srcIdx].color) ? items[srcIdx].color : _theme.accent;
            float ry = startY + (float)s * rowH + rowH * 0.5f;
            [_gfx drawRoundedRect:simd_make_float4(lx, ry - 4.0f, 8.0f, 8.0f)
                             fill:col border:simd_make_float4(0) radius:2.5f borderWidth:0.0f
                             clip:mf_no_clip() overlay:_overlayMode];
            char pct[16];
            snprintf(pct, sizeof(pct), "%.0f%%", slices[s].fraction * 100.0f);
            float pctW = [_gfx measureTextWidth:pct font:MF_FONT_MONO size:10.0f bold:YES] + 6.0f;
            [_gfx drawTextClipped:(items[srcIdx].label ?: "") x:(lx + 13.0f) y:ry
                         maxWidth:fmaxf(12.0f, lw - 15.0f - pctW)
                             font:MF_FONT_SANS size:11.0f bold:((int)s == hoveredSlice)
                            color:_theme.text_primary alpha:1.0f overlay:_overlayMode];
            [_gfx drawText:pct x:(lx + lw) y:ry align:MF_ALIGN_RIGHT
                      font:MF_FONT_MONO size:10.0f bold:YES color:_theme.text_muted
                     alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];
        }
    } else {
        float ly = innerY + donutZoneH + 4.0f;
        float remH = fmaxf(16.0f, innerH - donutZoneH - 4.0f);
        int cols = 2;
        float colW = innerW / (float)cols;
        float rowH = 16.0f;
        uint32_t maxItems = (uint32_t)fmaxf(1.0f, floorf(remH / rowH)) * (uint32_t)cols;
        uint32_t showN = sliceN < maxItems ? sliceN : maxItems;
        for (uint32_t s = 0; s < showN; s++) {
            uint32_t srcIdx = slices[s].source_index;
            simd_float4 col = mf_ui_is_finite_f4(items[srcIdx].color) ? items[srcIdx].color : _theme.accent;
            float cx0 = innerX + (float)(s % (uint32_t)cols) * colW;
            float ry  = ly + (float)(s / (uint32_t)cols) * rowH + rowH * 0.5f;
            [_gfx drawRoundedRect:simd_make_float4(cx0, ry - 3.5f, 7.0f, 7.0f)
                             fill:col border:simd_make_float4(0) radius:2.0f borderWidth:0.0f
                             clip:mf_no_clip() overlay:_overlayMode];
            char lbuf[40];
            snprintf(lbuf, sizeof(lbuf), "%s %.0f%%", items[srcIdx].label ? items[srcIdx].label : "", slices[s].fraction * 100.0f);
            [_gfx drawTextClipped:lbuf x:(cx0 + 11.0f) y:ry maxWidth:fmaxf(16.0f, colW - 14.0f)
                             font:MF_FONT_SANS size:10.0f bold:NO color:_theme.text_primary
                            alpha:1.0f overlay:_overlayMode];
        }
    }
}

/* 21d. Real-Time 64-Band Audio FFT Spectrum Analyzer */
- (MfSpectrumSlot *)_spectrumSlotForHash:(uint64_t)h {
    int empty = -1, oldestIdx = 0;
    uint32_t oldestFrame = UINT32_MAX;
    for (int i = 0; i < MF_UI_MAX_SPECTRUMS; i++) {
        if (_spectrumPool[i].used && _spectrumPool[i].id == h) {
            _spectrumPool[i].last_frame = _uiFrameCounter;
            return &_spectrumPool[i];
        }
        if (!_spectrumPool[i].used && empty < 0) empty = i;
        if (_spectrumPool[i].used && _spectrumPool[i].last_frame < oldestFrame) {
            oldestFrame = _spectrumPool[i].last_frame;
            oldestIdx = i;
        }
    }
    int slot = empty >= 0 ? empty : oldestIdx;
    memset(&_spectrumPool[slot], 0, sizeof(_spectrumPool[slot]));
    _spectrumPool[slot].id = h;
    _spectrumPool[slot].last_frame = _uiFrameCounter;
    _spectrumPool[slot].used = true;
    return &_spectrumPool[slot];
}

- (void)spectrumAnalyzer:(const char *)wid rect:(simd_float4)r title:(const char *)title
                colorLow:(simd_float4)colorLow colorHigh:(simd_float4)colorHigh {
    if (!mf_ui_guard_rect(r)) return;
    if (!mf_ui_is_finite_f4(colorLow) || !mf_ui_is_finite_f4(colorHigh)) {
        mf_safety_record_fault(MF_FAULT_NAN_GUARD);
        return;
    }

    const char *safeWid = wid ? wid : (title ? title : "spectrum_analyzer");
    uint64_t h = mf_fnv1a(safeWid, strlen(safeWid), 0x59EC74A1ULL);
    MfSpectrumSlot *slot = [self _spectrumSlotForHash:h];

    /* Read live audio scope (up to 512 samples) + Master bus RMS meter */
    MfUiVectorScratch *vs = [self _ensureVecScratch];
    if (!vs) return;
    memset(vs->fftSamples, 0, sizeof(vs->fftSamples));
    float peakL = 0.0f, peakR = 0.0f;
    uint32_t got = mf_audio_read_scope(vs->fftSamples, MF_UI_FFT_MAX_N, &peakL, &peakR);
    uint32_t fftN = (got >= 512u) ? 512u : 256u;
    uint32_t bins = mf_fft_real_magnitude(vs->fftSamples, fftN, true, vs->fftMagLin, vs->fftMagDb);

    float busPkL = 0.0f, busPkR = 0.0f, busRmsL = 0.0f, busRmsR = 0.0f;
    mf_audio_bus_meter(MF_AUDIO_BUS_MASTER, &busPkL, &busPkR, &busRmsL, &busRmsR);
    float rms = fmaxf(fmaxf(busRmsL, busRmsR), fmaxf(peakL, peakR) * 0.707f);

    [self card:r title:title elevation:8.0f];

    float pad = 12.0f;
    float headerH = (title && *title) ? 30.0f : 12.0f;
    if (title && *title) {
        char rmsBuf[36];
        if (rms > 0.0008f) {
            snprintf(rmsBuf, sizeof(rmsBuf), "%.1f dB RMS", 20.0f * log10f(rms));
        } else {
            snprintf(rmsBuf, sizeof(rmsBuf), "-∞ dB RMS");
        }
        [_gfx drawText:rmsBuf x:(r.x + r.z - pad) y:(r.y + 19.0f) align:MF_ALIGN_RIGHT
                  font:MF_FONT_MONO size:[self scaledFont:10.5f] bold:YES
                 color:(rms > 0.85f ? _theme.danger : _theme.text_muted)
                 alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];
    }

    float axisH = 14.0f;
    simd_float4 wellR = simd_make_float4(r.x + pad, r.y + headerH + 2.0f,
                                         fmaxf(24.0f, r.z - pad * 2.0f),
                                         fmaxf(24.0f, r.w - headerH - pad - axisH - 2.0f));
    simd_float4 wellFill = _theme.dark ? mf_rgba(0x060B14, 0.94f) : mf_rgba(0x0F172A, 0.94f);
    [_gfx drawRoundedRect:wellR fill:wellFill border:_theme.border
                   radius:8.0f borderWidth:[self borderW:1.0f]
                     clip:mf_no_clip() overlay:_overlayMode];

    /* Subtle horizontal dB grid hairlines */
    for (int g = 1; g <= 3; g++) {
        float gy = wellR.y + wellR.w * ((float)g / 4.0f);
        [_gfx drawLineFrom:simd_make_float2(wellR.x + 4.0f, gy) to:simd_make_float2(wellR.x + wellR.z - 4.0f, gy)
                     color:simd_make_float4(1.0f, 1.0f, 1.0f, 0.07f)
                 thickness:1.0f dashed:4.0f flowSpeed:0.0f overlay:_overlayMode];
    }

    int bandCount = (wellR.z >= 260.0f) ? 64 : 48;
    float innerPadX = 6.0f;
    float innerPadY = 6.0f;
    float availW = fmaxf(12.0f, wellR.z - innerPadX * 2.0f);
    float availH = fmaxf(12.0f, wellR.w - innerPadY * 2.0f);
    float gap = (bandCount >= 64) ? 1.5f : 2.0f;
    float barW = fmaxf(2.0f, (availW - gap * (float)(bandCount - 1)) / (float)bandCount);

    float maxEnergy = 0.0f;
    float decay = expf(-_dt * 12.0f);
    float peakFall = _dt * 0.55f;

    [_gfx pushRoundedClipRect:wellR radius:8.0f];
    for (int b = 0; b < bandCount; b++) {
        float lvl = 0.0f;
        if (bins > 2u) {
            float fMin = 1.0f;
            float fMax = (float)(bins - 1u);
            float t0 = (float)b / (float)bandCount;
            float t1 = (float)(b + 1) / (float)bandCount;
            float fb0 = fMin * powf(fMax / fMin, t0);
            float fb1 = fMin * powf(fMax / fMin, t1);
            uint32_t i0 = (uint32_t)floorf(fb0);
            uint32_t i1 = (uint32_t)ceilf(fb1);
            if (i0 < 1u) i0 = 1u;
            if (i1 >= bins) i1 = bins - 1u;
            if (i1 < i0) i1 = i0;
            float maxDb = -120.0f;
            for (uint32_t k = i0; k <= i1; k++) {
                float db = vs->fftMagDb[k];
                if (isfinite(db) && db > maxDb) maxDb = db;
            }
            /* Map [-68 dB, -2 dB] -> [0, 1] */
            lvl = mf_ui_clamp01((maxDb + 68.0f) / 66.0f);
        }

        if (_reducedMotion) {
            slot->bandVal[b] = lvl;
            slot->bandPeak[b] = lvl;
        } else {
            slot->bandVal[b] = (lvl > slot->bandVal[b])
                ? (slot->bandVal[b] + (lvl - slot->bandVal[b]) * 0.65f)
                : (slot->bandVal[b] * decay);
            if (slot->bandVal[b] < 0.002f) slot->bandVal[b] = 0.0f;
            slot->bandPeak[b] = (slot->bandVal[b] > slot->bandPeak[b])
                ? slot->bandVal[b]
                : fmaxf(slot->bandVal[b], slot->bandPeak[b] - peakFall);
            if (slot->bandPeak[b] < 0.002f) slot->bandPeak[b] = 0.0f;
        }

        float cur = slot->bandVal[b];
        float pk  = slot->bandPeak[b];
        if (cur > maxEnergy) maxEnergy = cur;
        if (pk > maxEnergy) maxEnergy = pk;

        float bx = wellR.x + innerPadX + (float)b * (barW + gap);
        float frac = (float)b / fmaxf(1.0f, (float)(bandCount - 1));
        simd_float4 barCol = mf_ui_color_mix(colorLow, colorHigh, frac);

        if (cur > 0.005f) {
            float bh = fmaxf(2.0f, cur * availH);
            float by = wellR.y + wellR.w - innerPadY - bh;
            simd_float4 botCol = simd_make_float4(barCol.x * 0.55f, barCol.y * 0.55f, barCol.z * 0.55f, 0.90f);
            MfRectStyle bs = {
                .fill = barCol, .secondary = botCol, .border = simd_make_float4(0),
                .radius = fminf(2.0f, barW * 0.45f), .border_width = 0.0f,
                .softness = 0.7f, .mode = MF_MAT_GRADIENT_V, .extra = simd_make_float4(0)
            };
            [_gfx drawRect:simd_make_float4(bx, by, barW, bh) style:bs clip:mf_no_clip() overlay:_overlayMode];
        }

        /* Animated peak-hold cap */
        if (pk > 0.015f) {
            float py = wellR.y + wellR.w - innerPadY - pk * availH - 2.0f;
            simd_float4 capCol = mf_ui_color_mix(barCol, mf_rgba(0xFFFFFF, 1.0f), 0.55f);
            [_gfx drawRoundedRect:simd_make_float4(bx, py, barW, 2.0f)
                             fill:capCol border:simd_make_float4(0)
                           radius:1.0f borderWidth:0.0f clip:mf_no_clip() overlay:_overlayMode];
        }
    }
    [_gfx popRoundedClipRect];

    if (maxEnergy > 0.004f) _needsAnim = YES;

    /* Logarithmic frequency axis labels */
    const char *freqLabels[5] = { "60Hz", "250Hz", "1kHz", "4kHz", "16kHz" };
    float freqPos[5] = { 0.02f, 0.24f, 0.48f, 0.72f, 0.96f };
    float labelY = wellR.y + wellR.w + 8.0f;
    for (int i = 0; i < 5; i++) {
        MfTextAlign al = (i == 0) ? MF_ALIGN_LEFT : ((i == 4) ? MF_ALIGN_RIGHT : MF_ALIGN_CENTER);
        [_gfx drawText:freqLabels[i] x:(wellR.x + innerPadX + availW * freqPos[i]) y:labelY
                 align:al font:MF_FONT_MONO size:9.0f bold:NO color:_theme.text_muted
                 alpha:0.85f clip:mf_no_clip() overlay:_overlayMode];
    }
}

/* 21e. Interactive Draggable Node-Graph / Flow Canvas */
static simd_float4 mf_graph_type_color(uint32_t typeId, simd_float4 accent) {
    switch (typeId % 5u) {
        case 1u: return mf_rgba(0x38BDF8, 1.0f); /* Cyan */
        case 2u: return mf_rgba(0x34D399, 1.0f); /* Emerald */
        case 3u: return mf_rgba(0xFBBF24, 1.0f); /* Amber */
        case 4u: return mf_rgba(0xF472B6, 1.0f); /* Magenta */
        case 0u:
        default: return accent;
    }
}

- (MfNodeGraphResult)nodeGraph:(const char *)wid rect:(simd_float4)r graph:(MfNodeGraph *)graph {
    MfNodeGraphResult res = { .selected_node = -1, .hovered_node = -1, .edge_created = false, .cycle_rejected = false };
    if (!mf_ui_guard_rect(r)) return res;
    if (!graph) {
        mf_safety_record_fault(MF_FAULT_NULL_GUARD);
        return res;
    }

    const char *safeWid = wid ? wid : "node_graph";
    uint64_t h = mf_fnv1a(safeWid, strlen(safeWid), 0x90DE68A9ULL);
    uint64_t wireDragId = h ^ 0x918E50C4ULL;
    float rad = _hasStyleSpec ? _styleSpec.radius_md : 12.0f;

    /* Blueprint dot-grid canvas background */
    simd_float4 bgCol = _theme.dark ? mf_rgba(0x090F1E, 1.0f) : mf_rgba(0xF1F5F9, 1.0f);
    simd_float4 dotCol = _theme.dark ? mf_rgba(0x38BDF8, 0.22f) : mf_rgba(0x0F172A, 0.16f);
    MfRectStyle gridStyle = {
        .fill = bgCol,
        .secondary = dotCol,
        .border = _theme.border,
        .radius = rad,
        .border_width = [self borderW:(_hasStyleSpec ? _styleSpec.border_width : 1.0f)],
        .softness = 0.85f,
        .mode = MF_SDF_BLUEPRINT_GRID,
        .extra = simd_make_float4(22.0f, 0.0f, 0.0f, 0.0f)
    };
    [_gfx drawRect:r style:gridStyle clip:mf_no_clip() overlay:_overlayMode];

    [_gfx pushRoundedClipRect:r radius:rad];

    BOOL inCanvas = [self hitTestRect:r];
    float gx = (float)_mouse.x - r.x;
    float gy = (float)_mouse.y - r.y;

    int32_t hovPort = inCanvas ? mf_graph_hit_port(graph, gx, gy, 11.0f) : -1;
    int32_t hovNode = inCanvas ? mf_graph_hit_node(graph, gx, gy) : -1;
    res.hovered_node = hovNode;
    if (hovPort >= 0 || hovNode >= 0) _anyHover = YES;

    /* Interactive wire drag & node drag handling */
    BOOL pressInCanvas = _mouseJustPressed && !_pressConsumed && [self hitTestPoint:_mouseDownPos rect:r];
    if (pressInCanvas) {
        float px = (float)_mouseDownPos.x - r.x;
        float py = (float)_mouseDownPos.y - r.y;
        int32_t pressPort = mf_graph_hit_port(graph, px, py, 11.0f);
        int32_t pressNode = mf_graph_hit_node(graph, px, py);
        if (pressPort >= 0 && (uint32_t)pressPort < MF_GRAPH_MAX_PORTS &&
            graph->ports[pressPort].alive && graph->ports[pressPort].dir == MF_PORT_OUTPUT) {
            _graphWireWid = h;
            _graphWireFromPort = pressPort;
            _pressConsumed = YES;
            if (_mouseDown) {
                _activeDragId = wireDragId;
            } else {
                _dragConsumedRelease = YES;
                _releaseConsumed = YES;
            }
            _needsAnim = YES;
        } else if (pressNode >= 0 && (uint32_t)pressNode < MF_GRAPH_MAX_NODES && graph->nodes[pressNode].alive) {
            for (uint32_t i = 0; i < MF_GRAPH_MAX_NODES; i++) {
                if (graph->nodes[i].alive) graph->nodes[i].selected = ((int32_t)i == pressNode);
            }
            _pressConsumed = YES;
            if (_mouseDown) {
                _graphDragWid = h;
                _graphDragNodeId = pressNode;
                _graphDragOffX = px - graph->nodes[pressNode].x;
                _graphDragOffY = py - graph->nodes[pressNode].y;
                _activeDragId = h;
            } else {
                _dragConsumedRelease = YES;
                _releaseConsumed = YES;
            }
            _needsAnim = YES;
        }
    }

    BOOL nodeDragging = (_graphDragWid == h && _activeDragId == h && _mouseDown);
    BOOL nodeReleased = (_graphDragWid == h && _releasedDragId == h && _mouseJustReleased && !_releaseConsumed);
    if ((nodeDragging || nodeReleased) &&
        _graphDragNodeId >= 0 && (uint32_t)_graphDragNodeId < MF_GRAPH_MAX_NODES &&
        graph->nodes[_graphDragNodeId].alive) {
        NSPoint samplePt = nodeDragging ? _mouse : _mouseUpPos;
        float sgx = (float)samplePt.x - r.x;
        float sgy = (float)samplePt.y - r.y;
        MfGraphNode *dn = &graph->nodes[_graphDragNodeId];
        dn->x = fmaxf(6.0f, fminf(fmaxf(6.0f, r.z - dn->w - 6.0f), sgx - _graphDragOffX));
        dn->y = fmaxf(6.0f, fminf(fmaxf(6.0f, r.w - dn->h - 6.0f), sgy - _graphDragOffY));
        if (nodeReleased) _releaseConsumed = YES;
        _needsAnim = YES;
    }

    if (_graphWireWid == h && _graphWireFromPort >= 0 && _mouseJustReleased && !_releaseConsumed) {
        float rx = (float)_mouseUpPos.x - r.x;
        float ry = (float)_mouseUpPos.y - r.y;
        int32_t targetPort = mf_graph_hit_port(graph, rx, ry, 15.0f);
        if (targetPort >= 0 && targetPort != _graphWireFromPort) {
            int32_t eid = mf_graph_connect(graph, (uint32_t)_graphWireFromPort, (uint32_t)targetPort);
            if (eid >= 0) {
                res.edge_created = true;
                if (_soundEnabled) mf_audio_play(MF_SFX_SUCCESS_CHIME, 1.06f, 0.0f);
                if (_hapticsEnabled) mf_haptic_perform(MF_HAPTIC_ALIGNMENT);
            } else {
                res.cycle_rejected = true;
                _graphCycleFlashT = 1.4f;
                if (_soundEnabled) mf_audio_play(MF_SFX_ERROR_THUD, 1.0f, 0.0f);
            }
            _needsAnim = YES;
        }
        _releaseConsumed = YES;
        _graphWireFromPort = -1;
        _graphWireWid = 0;
    }
    if (!_mouseDown && _graphDragWid == h) {
        _graphDragNodeId = -1;
        _graphDragWid = 0;
    }
    if (!_mouseDown && _graphWireWid == h) {
        _graphWireFromPort = -1;
        _graphWireWid = 0;
    }

    /* 1. Render cubic Bezier edges with subtle animated signal flow pulse */
    MfUiVectorScratch *vs = [self _ensureVecScratch];
    for (uint32_t ei = 0; vs && ei < MF_GRAPH_MAX_EDGES; ei++) {
        const MfGraphEdge *e = &graph->edges[ei];
        if (!e->alive) continue;
        if (e->from_port >= MF_GRAPH_MAX_PORTS || e->to_port >= MF_GRAPH_MAX_PORTS) continue;
        const MfGraphPort *fp = &graph->ports[e->from_port];
        const MfGraphPort *tp = &graph->ports[e->to_port];
        if (!fp->alive || !tp->alive) continue;
        if (fp->node_id >= MF_GRAPH_MAX_NODES || tp->node_id >= MF_GRAPH_MAX_NODES) continue;
        const MfGraphNode *fn = &graph->nodes[fp->node_id];
        const MfGraphNode *tn = &graph->nodes[tp->node_id];
        if (!fn->alive || !tn->alive) continue;

        float x0 = r.x + fn->x + fp->local_x;
        float y0 = r.y + fn->y + fp->local_y;
        float x1 = r.x + tn->x + tp->local_x;
        float y1 = r.y + tn->y + tp->local_y;

        uint32_t wn = mf_graph_sample_wire(x0, y0, x1, y1, 0.48f, vs->chartPts, 28u);
        if (wn < 2u) continue;
        for (uint32_t k = 0; k < wn; k++) {
            vs->chartScreenPts[k] = simd_make_float2(vs->chartPts[k].x, vs->chartPts[k].y);
        }
        simd_float4 wcol = mf_graph_type_color(fp->type_id, _theme.accent);
        /* Soft wire glow + crisp Bezier stroke */
        [self _drawPolylinePoints:vs->chartScreenPts count:wn thickness:5.2f
                            color:simd_make_float4(wcol.x, wcol.y, wcol.z, 0.18f) closed:NO];
        [self _drawPolylinePoints:vs->chartScreenPts count:wn thickness:2.4f
                            color:wcol closed:NO];

        /* Subtle animated flow pulse traveling from output -> input */
        if (!_reducedMotion) {
            float pT = fmodf(_graphPhase * 0.45f + (float)ei * 0.27f, 1.0f);
            float fIdx = pT * (float)(wn - 1u);
            uint32_t idx0 = (uint32_t)fIdx;
            uint32_t idx1 = (idx0 + 1u < wn) ? (idx0 + 1u) : idx0;
            float frac = fIdx - (float)idx0;
            simd_float2 pt = vs->chartScreenPts[idx0] + (vs->chartScreenPts[idx1] - vs->chartScreenPts[idx0]) * frac;
            [_gfx drawRoundedRect:simd_make_float4(pt.x - 3.2f, pt.y - 3.2f, 6.4f, 6.4f)
                             fill:mf_rgba(0xFFFFFF, 0.92f) border:wcol
                           radius:3.2f borderWidth:1.2f clip:mf_no_clip() overlay:_overlayMode];
        }
    }

    /* 2. Active in-progress dragged wire preview */
    if (vs && _graphWireWid == h && _activeDragId == wireDragId && _mouseDown &&
        _graphWireFromPort >= 0 && (uint32_t)_graphWireFromPort < MF_GRAPH_MAX_PORTS) {
        const MfGraphPort *fp = &graph->ports[_graphWireFromPort];
        if (fp->alive && fp->node_id < MF_GRAPH_MAX_NODES && graph->nodes[fp->node_id].alive) {
            const MfGraphNode *fn = &graph->nodes[fp->node_id];
            float x0 = r.x + fn->x + fp->local_x;
            float y0 = r.y + fn->y + fp->local_y;
            uint32_t wn = mf_graph_sample_wire(x0, y0, (float)_mouse.x, (float)_mouse.y, 0.48f, vs->chartPts, 24u);
            if (wn >= 2u) {
                for (uint32_t k = 0; k < wn; k++) {
                    vs->chartScreenPts[k] = simd_make_float2(vs->chartPts[k].x, vs->chartPts[k].y);
                }
                simd_float4 pcol = mf_graph_type_color(fp->type_id, _theme.accent);
                [self _drawPolylinePoints:vs->chartScreenPts count:wn thickness:2.4f
                                    color:simd_make_float4(pcol.x, pcol.y, pcol.z, 0.85f) closed:NO];
            }
        }
    }

    /* 3. Render styled nodes with colored headers & typed ports */
    for (uint32_t ni = 0; ni < MF_GRAPH_MAX_NODES; ni++) {
        const MfGraphNode *nd = &graph->nodes[ni];
        if (!nd->alive) continue;
        if (nd->selected) res.selected_node = (int32_t)ni;

        simd_float4 nr = simd_make_float4(r.x + nd->x, r.y + nd->y, nd->w, nd->h);
        BOOL isHov = ((int32_t)ni == hovNode);
        simd_float4 hdrCol = mf_graph_type_color(nd->user_tag, _theme.accent);
        float nRad = _hasStyleSpec ? fminf(10.0f, _styleSpec.radius_sm + 2.0f) : 9.0f;

        /* Node shadow & body */
        if (_hasStyleSpec && _styleSpec.hard_shadow) {
            [_gfx drawRoundedRect:simd_make_float4(nr.x + 3.0f, nr.y + 3.0f, nr.z, nr.w)
                             fill:mf_c4_to_f4(_styleSpec.shadow) border:simd_make_float4(0)
                           radius:nRad borderWidth:0.0f clip:mf_no_clip() overlay:_overlayMode];
        } else {
            MfRectStyle sh = {
                .fill = simd_make_float4(0.01f, 0.02f, 0.06f, _theme.dark ? 0.45f : 0.18f),
                .secondary = simd_make_float4(0), .border = simd_make_float4(0),
                .radius = nRad, .border_width = 0.0f, .softness = 1.0f,
                .mode = MF_MAT_SHADOW, .extra = simd_make_float4(10.0f, 0, 0, 0)
            };
            [_gfx drawRect:simd_make_float4(nr.x, nr.y + 4.0f, nr.z, nr.w) style:sh clip:mf_no_clip() overlay:_overlayMode];
        }

        simd_float4 nBord = nd->selected ? _theme.accent : (isHov ? hdrCol : _theme.border);
        float nBw = nd->selected ? 2.0f : [self borderW:(_hasStyleSpec ? fminf(2.0f, _styleSpec.border_width) : 1.0f)];
        [_gfx drawRoundedRect:nr fill:_theme.surface border:nBord
                       radius:nRad borderWidth:nBw clip:mf_no_clip() overlay:_overlayMode];

        /* Colored node header band */
        float hdrH = fminf(24.0f, nr.w * 0.42f);
        [_gfx drawRoundedRect:simd_make_float4(nr.x + 1.0f, nr.y + 1.0f, fmaxf(2.0f, nr.z - 2.0f), hdrH)
                         fill:simd_make_float4(hdrCol.x, hdrCol.y, hdrCol.z, _theme.dark ? 0.24f : 0.18f)
                       border:simd_make_float4(0) radius:fmaxf(0.0f, nRad - 1.0f) borderWidth:0.0f
                         clip:mf_no_clip() overlay:_overlayMode];
        [_gfx drawRoundedRect:simd_make_float4(nr.x + 1.0f, nr.y + hdrH, fmaxf(2.0f, nr.z - 2.0f), 1.0f)
                         fill:simd_make_float4(hdrCol.x, hdrCol.y, hdrCol.z, 0.42f)
                       border:simd_make_float4(0) radius:0.0f borderWidth:0.0f
                         clip:mf_no_clip() overlay:_overlayMode];

        char nTitle[32];
        static const char *const kNodeKinds[5] = { "SOURCE", "FILTER", "SYNTH", "MIXER", "OUTPUT" };
        snprintf(nTitle, sizeof(nTitle), "%s #%u", kNodeKinds[nd->user_tag % 5u], ni + 1u);
        [_gfx drawTextClipped:nTitle x:(nr.x + 10.0f) y:(nr.y + hdrH * 0.5f + 0.5f)
                     maxWidth:fmaxf(20.0f, nr.z - 20.0f)
                         font:MF_FONT_MONO size:10.5f bold:YES color:_theme.text_primary
                        alpha:1.0f overlay:_overlayMode];
    }

    /* 4. Render typed input/output port circles on top of node edges */
    for (uint32_t pi = 0; pi < MF_GRAPH_MAX_PORTS; pi++) {
        const MfGraphPort *p = &graph->ports[pi];
        if (!p->alive || p->node_id >= MF_GRAPH_MAX_NODES) continue;
        const MfGraphNode *nd = &graph->nodes[p->node_id];
        if (!nd->alive) continue;

        float px = r.x + nd->x + p->local_x;
        float py = r.y + nd->y + p->local_y;
        BOOL isHovP = ((int32_t)pi == hovPort) || ((int32_t)pi == _graphWireFromPort);
        float pr = isHovP ? 6.5f : 5.2f;
        simd_float4 pcol = mf_graph_type_color(p->type_id, _theme.accent);
        [_gfx drawRoundedRect:simd_make_float4(px - pr, py - pr, pr * 2.0f, pr * 2.0f)
                         fill:pcol border:mf_rgba(0xFFFFFF, isHovP ? 1.0f : 0.85f)
                       radius:pr borderWidth:(isHovP ? 2.0f : 1.4f)
                         clip:mf_no_clip() overlay:_overlayMode];

        /* Subtle port direction label inside node */
        const char *plbl = (p->dir == MF_PORT_INPUT) ? "in" : "out";
        float lx = (p->dir == MF_PORT_INPUT) ? (px + 10.0f) : (px - 10.0f);
        MfTextAlign al = (p->dir == MF_PORT_INPUT) ? MF_ALIGN_LEFT : MF_ALIGN_RIGHT;
        [_gfx drawText:plbl x:lx y:py align:al
                  font:MF_FONT_MONO size:9.0f bold:NO color:_theme.text_muted
                 alpha:0.88f clip:mf_no_clip() overlay:_overlayMode];
    }

    /* Cycle / type rejection feedback pill */
    if (_graphCycleFlashT > 0.01f) {
        float a = mf_ui_clamp01(_graphCycleFlashT);
        simd_float4 br = simd_make_float4(r.x + r.z - 164.0f, r.y + 10.0f, 152.0f, 24.0f);
        [_gfx drawRoundedRect:br
                         fill:simd_make_float4(_theme.danger.x, _theme.danger.y, _theme.danger.z, 0.90f * a)
                       border:mf_rgba(0xFFFFFF, 0.5f * a) radius:12.0f borderWidth:1.0f
                         clip:mf_no_clip() overlay:_overlayMode];
        [_gfx drawText:"Cycle / Type Rejected" x:(br.x + br.z * 0.5f) y:(br.y + br.w * 0.5f)
                 align:MF_ALIGN_CENTER font:MF_FONT_MONO size:10.0f bold:YES
                 color:mf_rgba(0xFFFFFF, 1.0f) alpha:a clip:mf_no_clip() overlay:_overlayMode];
    }

    [_gfx popRoundedClipRect];
    return res;
}

/* =========================================================================
 * 22. Interactive Native GPU Drawing Canvas (Infinite Zoom, Coalesced Input)
 * ========================================================================= */
- (MfCanvasWidgetResult)drawingCanvas:(const char *)wid
                                 rect:(simd_float4)r
                               canvas:(MfCanvas *)canvas
                                brush:(const MfCanvasBrush *)brush
                             showGrid:(BOOL)showGrid {
    MfCanvasWidgetResult res;
    memset(&res, 0, sizeof(res));

    if (!mf_ui_guard_rect(r)) return res;
    if (!canvas) {
        mf_safety_record_fault(MF_FAULT_NULL_GUARD);
        return res;
    }

    const char *safeWid = wid ? wid : "drawing_canvas";
    uint64_t h = mf_fnv1a(safeWid, strlen(safeWid), 0xCA47A510ULL);

    MfCanvasBrush effBrush = brush ? *brush : mf_canvas_default_brush(MF_CANVAS_TOOL_PEN);
    if (effBrush.tool >= MF_CANVAS_TOOL_COUNT) effBrush.tool = MF_CANVAS_TOOL_PEN;
    if (!isfinite(effBrush.size) || effBrush.size < 0.25f) effBrush.size = 4.5f;
    if (effBrush.size > 256.0f) effBrush.size = 256.0f;
    if (!isfinite(effBrush.opacity)) effBrush.opacity = 1.0f;
    effBrush.opacity = mf_ui_clamp01(effBrush.opacity);
    for (int i = 0; i < 4; i++) {
        effBrush.color[i] = isfinite(effBrush.color[i]) ? mf_ui_clamp01(effBrush.color[i]) : 1.0f;
    }

    BOOL overlayBlocked = (_overlayActivePrev && !_overlayMode);
    BOOL hovered = [self hitTestRect:r];
    res.hovered = hovered ? true : false;

    /* If an overlay opened while this canvas was actively drawing, commit cleanly and yield */
    if (overlayBlocked && _canvasActiveWid == h) {
        if (_canvasDragMode == 1 && mf_canvas_has_active_stroke(canvas)) {
            if (mf_canvas_stroke_end(canvas)) {
                res.stroke_committed = true;
            }
        }
        _canvasActiveWid = 0;
        _canvasDragMode = 0;
    }

    NSEventModifierFlags mods = [NSEvent modifierFlags];
    BOOL shiftHeld  = (mods & NSEventModifierFlagShift) != 0;
    BOOL altHeld    = (mods & NSEventModifierFlagOption) != 0;
    BOOL cmdHeld    = (mods & NSEventModifierFlagCommand) != 0;
    BOOL ctrlHeld   = (mods & NSEventModifierFlagControl) != 0;
    BOOL middleDown = ([NSEvent pressedMouseButtons] & (1u << 2)) != 0;
    BOOL spacePan   = (_focusedInputId == 0) &&
                      CGEventSourceKeyState(kCGEventSourceStateCombinedSessionState, (CGKeyCode)49);

    if (!overlayBlocked && _activeScrollGestureWid == h) {
        _activeScrollSeenFrame = YES;
    }

    /* 1a. Trackpad Pinch-to-Zoom (magnifyWithEvent:) */
    if (!overlayBlocked && _hasMagnifyEvent && [self hitTestPoint:_magnifyPos rect:r]) {
        float clampedMag = fmaxf(-0.6f, fminf(0.6f, _magnifyDelta));
        if (fabsf(clampedMag) > 0.0001f) {
            mf_canvas_zoom_at(canvas, (float)_magnifyPos.x, (float)_magnifyPos.y,
                              r.x, r.y, r.z, r.w, expf(clampedMag));
            _needsAnim = YES;
        }
        _magnifyDelta = 0.0f;
        _hasMagnifyEvent = NO;
    }

    /* 1b. Native Trackpad 2D Pan / Cmd-Zoom & Mouse-Wheel Zoom-to-Cursor */
    BOOL scrollTargeted = !overlayBlocked && _hasScrollEvent &&
                          ((_activeScrollGestureWid == h) ||
                           (_activeScrollGestureWid == 0 && [self hitTestPoint:_scrollPos rect:r]));
    if (scrollTargeted) {
        if (_scrollHasRichEvent) {
            if (_scrollGestureTouching || _scrollGestureEnded || _scrollGestureInMomentum || _scrollMomentumEnded) {
                _activeScrollGestureWid = h;
                _activeScrollSeenFrame = YES;
            }
            if (_scrollIsPrecise) {
                /* Trackpad: Cmd/Ctrl + 2-finger scroll zooms smoothly (ignore momentum tail);
                 * plain 2-finger scroll pans 1:1 in both X & Y simultaneously. */
                if (cmdHeld || ctrlHeld) {
                    if (!_scrollGestureInMomentum && !_scrollMomentumEnded && fabsf(_scrollDeltaY) > 0.0001f) {
                        float clampedDy = fmaxf(-40.0f, fminf(40.0f, _scrollDeltaY));
                        mf_canvas_zoom_at(canvas, (float)_scrollPos.x, (float)_scrollPos.y,
                                          r.x, r.y, r.z, r.w, expf(clampedDy * 0.008f));
                        _needsAnim = YES;
                    }
                } else if (fabsf(_scrollDeltaX) > 0.0001f || fabsf(_scrollDeltaY) > 0.0001f) {
                    mf_canvas_pan_by(canvas, _scrollDeltaX, _scrollDeltaY);
                    _needsAnim = YES;
                }
            } else {
                /* Discrete notched mouse wheel: vertical notches zoom, horizontal tilt/Shift+wheel pans */
                if (fabsf(_scrollDeltaY) > 0.0001f) {
                    float clampedDy = fmaxf(-6.0f, fminf(6.0f, _scrollDeltaY));
                    mf_canvas_zoom_at(canvas, (float)_scrollPos.x, (float)_scrollPos.y,
                                      r.x, r.y, r.z, r.w, expf(clampedDy * 0.09f));
                    _needsAnim = YES;
                }
                if (fabsf(_scrollDeltaX) > 0.0001f) {
                    mf_canvas_pan_by(canvas, _scrollDeltaX * 24.0f, 0.0f);
                    _needsAnim = YES;
                }
            }
        } else {
            /* Legacy API fallback without device metadata */
            if (fabsf(_scrollDeltaY) > 0.0001f) {
                float clampedDy = fmaxf(-12.0f, fminf(12.0f, _scrollDeltaY));
                mf_canvas_zoom_at(canvas, (float)_scrollPos.x, (float)_scrollPos.y,
                                  r.x, r.y, r.z, r.w, expf(clampedDy * 0.025f));
                _needsAnim = YES;
            }
            if (fabsf(_scrollDeltaX) > 0.0001f && !cmdHeld) {
                mf_canvas_pan_by(canvas, _scrollDeltaX, 0.0f);
                _needsAnim = YES;
            }
        }
        _scrollDeltaX = 0.0f;
        _scrollDeltaY = 0.0f;
        _hasScrollEvent = NO;
    }

    /* 2. Coalesced Sub-Frame Pointer Input (zero single-click drops, Force Touch pressure) */
    if (!overlayBlocked) {
        BOOL canvasPressBlocked = _pressConsumed;
        const MfPointerSample *samples = NULL;
        uint32_t sampleCount = [self pointerSamples:&samples];

        for (uint32_t si = 0; si < sampleCount; si++) {
            const MfPointerSample s = samples[si];
            if (!isfinite(s.x) || !isfinite(s.y)) continue;

            if (s.kind == 1u) { /* Mouse Down */
                NSPoint downPt = NSMakePoint(s.x, s.y);
                BOOL insideDown = [self hitTestPoint:downPt rect:r];
                if (!canvasPressBlocked && insideDown && (_activeDragId == 0 || _activeDragId == h)) {
                    /* Finalize any stale active stroke before starting fresh */
                    if (_canvasActiveWid == h && _canvasDragMode == 1 && mf_canvas_has_active_stroke(canvas)) {
                        if (mf_canvas_stroke_end(canvas)) res.stroke_committed = true;
                    }
                    BOOL wantPan = (effBrush.tool == MF_CANVAS_TOOL_PAN) || altHeld || middleDown || spacePan;
                    if (wantPan) {
                        _canvasActiveWid = h;
                        _canvasDragMode = 3;
                        _canvasLastPanPt = downPt;
                        _pressConsumed = YES;
                        if (_mouseDown) _activeDragId = h;
                        else { _dragConsumedRelease = YES; _releaseConsumed = YES; }
                        _needsAnim = YES;
                    } else if (effBrush.tool == MF_CANVAS_TOOL_ERASER) {
                        float wx = 0.0f, wy = 0.0f;
                        if (mf_canvas_screen_to_world(canvas, s.x, s.y, r.x, r.y, r.z, r.w, &wx, &wy)) {
                            MfCanvasCamera cam = mf_canvas_get_camera(canvas);
                            float eraseR = fmaxf(effBrush.size * 0.5f, 4.0f / fmaxf(MF_CANVAS_MIN_ZOOM, cam.zoom));
                            uint32_t erased = mf_canvas_erase_at(canvas, wx, wy, eraseR);
                            if (erased > 0u) {
                                _needsAnim = YES;
                                if (_soundEnabled) mf_audio_play(MF_SFX_UI_TICK, 0.86f, 0.0f);
                            }
                        }
                        _canvasActiveWid = h;
                        _canvasDragMode = 2;
                        _canvasLastSamplePt = downPt;
                        _pressConsumed = YES;
                        if (_mouseDown) _activeDragId = h;
                        else { _dragConsumedRelease = YES; _releaseConsumed = YES; }
                    } else {
                        float wx = 0.0f, wy = 0.0f;
                        if (mf_canvas_screen_to_world(canvas, s.x, s.y, r.x, r.y, r.z, r.w, &wx, &wy)) {
                            float p = (isfinite(s.pressure) && s.pressure > 0.0f) ? s.pressure : 1.0f;
                            if (mf_canvas_stroke_begin(canvas, wx, wy, p, effBrush)) {
                                _canvasActiveWid = h;
                                _canvasDragMode = 1;
                                _canvasLastSamplePt = downPt;
                                _canvasLastPressure = p;
                                _pressConsumed = YES;
                                if (_mouseDown) _activeDragId = h;
                                else { _dragConsumedRelease = YES; _releaseConsumed = YES; }
                                _needsAnim = YES;
                            }
                        }
                    }
                } else if (_canvasActiveWid == h) {
                    if (_canvasDragMode == 1 && mf_canvas_has_active_stroke(canvas)) {
                        if (mf_canvas_stroke_end(canvas)) res.stroke_committed = true;
                    }
                    _canvasActiveWid = 0;
                    _canvasDragMode = 0;
                }
            } else if (s.kind == 2u && _canvasActiveWid == h) { /* Mouse Drag */
                if (_canvasDragMode == 3) {
                    float dx = s.x - (float)_canvasLastPanPt.x;
                    float dy = s.y - (float)_canvasLastPanPt.y;
                    if (fabsf(dx) > 0.001f || fabsf(dy) > 0.001f) {
                        mf_canvas_pan_by(canvas, dx, dy);
                        _needsAnim = YES;
                    }
                    _canvasLastPanPt = NSMakePoint(s.x, s.y);
                } else if (_canvasDragMode == 2) {
                    float wx = 0.0f, wy = 0.0f;
                    if (mf_canvas_screen_to_world(canvas, s.x, s.y, r.x, r.y, r.z, r.w, &wx, &wy)) {
                        MfCanvasCamera cam = mf_canvas_get_camera(canvas);
                        float eraseR = fmaxf(effBrush.size * 0.5f, 4.0f / fmaxf(MF_CANVAS_MIN_ZOOM, cam.zoom));
                        if (mf_canvas_erase_at(canvas, wx, wy, eraseR) > 0u) {
                            _needsAnim = YES;
                        }
                    }
                    _canvasLastSamplePt = NSMakePoint(s.x, s.y);
                } else if (_canvasDragMode == 1) {
                    float wx = 0.0f, wy = 0.0f;
                    if (mf_canvas_screen_to_world(canvas, s.x, s.y, r.x, r.y, r.z, r.w, &wx, &wy)) {
                        float p = (isfinite(s.pressure) && s.pressure > 0.0f) ? s.pressure : _canvasLastPressure;
                        if (mf_canvas_stroke_point(canvas, wx, wy, p, shiftHeld)) {
                            _needsAnim = YES;
                        }
                        _canvasLastSamplePt = NSMakePoint(s.x, s.y);
                        _canvasLastPressure = p;
                    }
                }
            } else if (s.kind == 3u && _canvasActiveWid == h) { /* Mouse Up */
                if (_canvasDragMode == 1) {
                    float dx = s.x - (float)_canvasLastSamplePt.x;
                    float dy = s.y - (float)_canvasLastSamplePt.y;
                    if (dx * dx + dy * dy > 0.25f) {
                        float wx = 0.0f, wy = 0.0f;
                        if (mf_canvas_screen_to_world(canvas, s.x, s.y, r.x, r.y, r.z, r.w, &wx, &wy)) {
                            float p = (isfinite(s.pressure) && s.pressure > 0.0f) ? s.pressure : _canvasLastPressure;
                            (void)mf_canvas_stroke_point(canvas, wx, wy, p, shiftHeld);
                        }
                    }
                    if (mf_canvas_has_active_stroke(canvas)) {
                        if (mf_canvas_stroke_end(canvas)) {
                            res.stroke_committed = true;
                            _needsAnim = YES;
                        }
                    }
                } else if (_canvasDragMode == 3) {
                    float dx = s.x - (float)_canvasLastPanPt.x;
                    float dy = s.y - (float)_canvasLastPanPt.y;
                    if (fabsf(dx) > 0.001f || fabsf(dy) > 0.001f) {
                        mf_canvas_pan_by(canvas, dx, dy);
                        _needsAnim = YES;
                    }
                }
                _canvasActiveWid = 0;
                _canvasDragMode = 0;
            }
        }

        /* Guard against mouse-up occurring outside the window without an up sample */
        if (_canvasActiveWid == h && !_mouseDown) {
            if (_canvasDragMode == 1 && mf_canvas_has_active_stroke(canvas)) {
                if (mf_canvas_stroke_end(canvas)) {
                    res.stroke_committed = true;
                    _needsAnim = YES;
                }
            }
            _canvasActiveWid = 0;
            _canvasDragMode = 0;
        }
    }

    BOOL isDrawing = (_canvasActiveWid == h && _canvasDragMode == 1 && mf_canvas_has_active_stroke(canvas));
    BOOL isErasing = (_canvasActiveWid == h && _canvasDragMode == 2);
    BOOL isPanning = (_canvasActiveWid == h && _canvasDragMode == 3);
    res.drawing = isDrawing ? true : false;

    if (isPanning || (hovered && !overlayBlocked && (effBrush.tool == MF_CANVAS_TOOL_PAN || altHeld || spacePan))) {
        _desiredCursor = MF_CURSOR_POINTING_HAND;
    }

    /* Compute cursor world coordinates */
    MfCanvasCamera cam = mf_canvas_get_camera(canvas);
    float zoom = fmaxf(MF_CANVAS_MIN_ZOOM, fminf(MF_CANVAS_MAX_ZOOM, cam.zoom));
    float cursorWX = cam.pan_x;
    float cursorWY = cam.pan_y;
    (void)mf_canvas_screen_to_world(canvas, (float)_mouse.x, (float)_mouse.y,
                                    r.x, r.y, r.z, r.w, &cursorWX, &cursorWY);
    res.cursor_world_x = cursorWX;
    res.cursor_world_y = cursorWY;

    /* 3. Theme-Aware Canvas Surface & Infinite Zoom-Adaptive Blueprint Grid */
    float rad = _hasStyleSpec ? _styleSpec.radius_md : 12.0f;
    float bw  = [self borderW:(_hasStyleSpec ? _styleSpec.border_width : 1.0f)];

    if (_hasStyleSpec && _styleSpec.hard_shadow) {
        [_gfx drawRoundedRect:simd_make_float4(r.x + _styleSpec.shadow_offset_x,
                                               r.y + _styleSpec.shadow_offset_y, r.z, r.w)
                         fill:mf_c4_to_f4(_styleSpec.shadow)
                       border:simd_make_float4(0)
                       radius:rad borderWidth:0.0f
                         clip:mf_no_clip() overlay:_overlayMode];
    }

    simd_float4 bgCol;
    simd_float4 gridCol;
    float gridStyleMode = 0.0f; /* 0 = dot matrix, 1 = crosshairs */
    if (_hasStyleSpec && _styleSpec.preset_id == MF_STYLE_HIGH_CONTRAST_AAA) {
        bgCol = _theme.bg;
        gridCol = simd_make_float4(_theme.border.x, _theme.border.y, _theme.border.z, 0.42f);
    } else if (_hasStyleSpec && _styleSpec.preset_id == MF_STYLE_CYBERPUNK_HUD) {
        bgCol = mf_rgba(0x060A14, 1.0f);
        gridCol = simd_make_float4(_theme.accent.x, _theme.accent.y, _theme.accent.z, 0.24f);
        gridStyleMode = 1.0f;
    } else if (_theme.dark) {
        bgCol = mf_ui_color_mix(_theme.bg, _theme.surface, 0.42f);
        gridCol = simd_make_float4(_theme.accent.x, _theme.accent.y, _theme.accent.z, 0.22f);
    } else {
        bgCol = mf_ui_color_mix(_theme.surface, _theme.bg, 0.30f);
        gridCol = mf_rgba(0x0F172A, 0.16f);
    }

    if (showGrid) {
        float gridSpacing = 24.0f * zoom;
        while (gridSpacing < 14.0f) gridSpacing *= 2.0f;
        while (gridSpacing > 56.0f) gridSpacing *= 0.5f;
        float majorSp = gridSpacing * 4.0f;
        float offX = fmodf(cam.pan_x * zoom - r.z * 0.5f, majorSp);
        float offY = fmodf(cam.pan_y * zoom - r.w * 0.5f, majorSp);
        if (!isfinite(offX)) offX = 0.0f;
        if (!isfinite(offY)) offY = 0.0f;

        MfRectStyle gridStyle = {
            .fill         = bgCol,
            .secondary    = gridCol,
            .border       = _theme.border,
            .radius       = rad,
            .border_width = bw,
            .softness     = 0.85f,
            .mode         = MF_SDF_BLUEPRINT_GRID,
            .extra        = simd_make_float4(gridSpacing, offX, offY, gridStyleMode)
        };
        [_gfx drawRect:r style:gridStyle clip:mf_no_clip() overlay:_overlayMode];
    } else {
        [_gfx drawRoundedRect:r fill:bgCol border:_theme.border
                       radius:rad borderWidth:bw clip:mf_no_clip() overlay:_overlayMode];
    }

    /* 4. Hardware Rounded Clip + 1-Draw-Call GPU Canvas Mesh Tessellation */
    [_gfx pushRoundedClipRect:r radius:rad];

    if ([self _ensureCanvasScratch]) {
        uint32_t maxV = _overlayMode ? 6144u : 30720u;
        uint32_t maxI = _overlayMode ? 12288u : 61440u;
        uint32_t vCount = 0u, iCount = 0u, culled = 0u;
        if (mf_canvas_tessellate_visible(canvas, r.x, r.y, r.z, r.w,
                                         _canvasVerts, maxV,
                                         _canvasIndices, maxI,
                                         &vCount, &iCount, &culled)) {
            if (vCount > 0u && iCount >= 3u) {
                if (_overlayMode) {
                    [_gfx drawOverlayTriangles:(const MfVecVertex *)_canvasVerts
                                   vertexCount:vCount
                                       indices:_canvasIndices
                                    indexCount:iCount];
                } else {
                    [_gfx drawTriangles:(const MfVecVertex *)_canvasVerts
                            vertexCount:vCount
                                indices:_canvasIndices
                             indexCount:iCount];
                }
            }
            res.visible_verts  = vCount;
            res.visible_tris   = iCount / 3u;
            res.culled_strokes = culled;
        }
    }

    /* 5. Live Brush / Eraser Cursor Ring Preview */
    if ((hovered || isDrawing || isErasing) && !overlayBlocked && !isPanning &&
        effBrush.tool != MF_CANVAS_TOOL_PAN && !altHeld && !spacePan) {
        float maxDiam = fmaxf(12.0f, fminf(r.z, r.w) * 0.85f);
        float diam = fmaxf(5.0f, fminf(maxDiam, effBrush.size * zoom));
        float halfD = diam * 0.5f;
        float mx = (float)_mouse.x;
        float my = (float)_mouse.y;

        if (effBrush.tool == MF_CANVAS_TOOL_ERASER) {
            simd_float4 eFill = simd_make_float4(_theme.danger.x, _theme.danger.y, _theme.danger.z, 0.14f);
            simd_float4 eBord = simd_make_float4(_theme.danger.x, _theme.danger.y, _theme.danger.z, 0.90f);
            [_gfx drawRoundedRect:simd_make_float4(mx - halfD, my - halfD, diam, diam)
                             fill:eFill border:eBord radius:halfD borderWidth:1.5f
                             clip:mf_no_clip() overlay:_overlayMode];
        } else {
            simd_float4 bc = simd_make_float4(effBrush.color[0], effBrush.color[1], effBrush.color[2], 1.0f);
            simd_float4 contrastRing = _theme.dark ? mf_rgba(0x000000, 0.45f) : mf_rgba(0xFFFFFF, 0.65f);
            [_gfx drawRoundedRect:simd_make_float4(mx - halfD - 1.0f, my - halfD - 1.0f, diam + 2.0f, diam + 2.0f)
                             fill:simd_make_float4(0) border:contrastRing
                           radius:(halfD + 1.0f) borderWidth:1.0f
                             clip:mf_no_clip() overlay:_overlayMode];
            [_gfx drawRoundedRect:simd_make_float4(mx - halfD, my - halfD, diam, diam)
                             fill:simd_make_float4(bc.x, bc.y, bc.z, 0.10f)
                           border:simd_make_float4(bc.x, bc.y, bc.z, 0.88f)
                           radius:halfD borderWidth:1.35f
                             clip:mf_no_clip() overlay:_overlayMode];
            if (diam >= 14.0f) {
                [_gfx drawRoundedRect:simd_make_float4(mx - 1.5f, my - 1.5f, 3.0f, 3.0f)
                                 fill:bc border:simd_make_float4(0)
                               radius:1.5f borderWidth:0.0f
                                 clip:mf_no_clip() overlay:_overlayMode];
            }
        }
    }

    /* 6. Subtle Zoom & World Coordinates HUD Pill (bottom-right) */
    if (r.z >= 180.0f && r.w >= 72.0f) {
        char hudBuf[64];
        snprintf(hudBuf, sizeof(hudBuf), "%.0f%%  ·  %.0f, %.0f",
                 zoom * 100.0f, cursorWX, cursorWY);
        float pillW = [_gfx measureTextWidth:hudBuf font:MF_FONT_MONO size:10.0f bold:YES] + 18.0f;
        float pillH = 20.0f;
        simd_float4 pillR = simd_make_float4(r.x + r.z - pillW - 10.0f,
                                             r.y + r.w - pillH - 10.0f,
                                             pillW, pillH);
        simd_float4 pillFill = simd_make_float4(_theme.surface_elevated.x,
                                                _theme.surface_elevated.y,
                                                _theme.surface_elevated.z, 0.88f);
        [_gfx drawRoundedRect:pillR fill:pillFill border:_theme.border
                       radius:6.0f borderWidth:[self borderW:0.85f]
                         clip:mf_no_clip() overlay:_overlayMode];
        [_gfx drawText:hudBuf x:(pillR.x + pillR.z * 0.5f) y:(pillR.y + pillR.w * 0.5f)
                 align:MF_ALIGN_CENTER font:MF_FONT_MONO size:10.0f bold:YES
                 color:_theme.text_muted alpha:0.95f
                  clip:mf_no_clip() overlay:_overlayMode];
    }

    [_gfx popRoundedClipRect];

    /* 7. VoiceOver Accessibility Registration */
    char a11yVal[64];
    snprintf(a11yVal, sizeof(a11yVal), "%u strokes, %.0f%% zoom",
             mf_canvas_stroke_count(canvas), zoom * 100.0f);
    [self registerA11yId:h role:MF_A11Y_GROUP rect:r label:safeWid valueText:a11yVal
                     num:(float)mf_canvas_stroke_count(canvas) min:0.0f max:(float)MF_CANVAS_MAX_STROKES
                 checked:NO selected:(isDrawing ? YES : NO)];

    return res;
}

@end
