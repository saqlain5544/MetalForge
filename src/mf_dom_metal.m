#import "mf_dom_metal.h"
#include "mf_platform.h"
#include <ctype.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

/* =========================================================================
 * Internal Host Attachment Kinds & Scratch Constants
 * ========================================================================= */
#define MF_DOM_HOST_KIND_PARTICLES_PAIR 0x1001u
#define MF_DOM_HOST_KIND_CHART          0x1002u
#define MF_DOM_HOST_KIND_VLIST          0x1003u
#define MF_DOM_HOST_KIND_PALETTE        0x1004u

#define MF_DOM_SVG_MAX_PTS        2048u
#define MF_DOM_SVG_MAX_SUBPATHS   128u
#define MF_DOM_SVG_MAX_STROKE_VTX 4096u
#define MF_DOM_VEC_MAX_VERTS      6144u
#define MF_DOM_VEC_MAX_INDICES    12288u
#define MF_DOM_CHART_MAX_PTS      256u
#define MF_DOM_CHART_MAX_SERIES   8u
#define MF_DOM_CHART_MAX_DONUT    32u
#define MF_DOM_CHART_MAX_BARS     64u
#define MF_DOM_PALETTE_MAX_ITEMS   256u
#define MF_DOM_PALETTE_MAX_MATCHES 64u
#define MF_DOM_PALETTE_QUERY_CAP   128u
#define MF_DOM_MAX_TOASTS         6
#define MF_DOM_MAX_SPECTRUM_SLOTS 8
#define MF_DOM_MAX_SPLIT_CACHE    16
#define MF_DOM_MAX_SCROLL_CACHE   16
#define MF_DOM_MAX_PRELAYOUT_IDS  64u

#define MF_DOM_INV_PRELAYOUT      (1u << 0)
#define MF_DOM_INV_MF_TOOLS       (1u << 1)
#define MF_DOM_INV_INTERACTIVE    (1u << 2)
#define MF_DOM_INV_SCROLL_CHROME  (1u << 3)
#define MF_DOM_INV_ANY_DRAW       (MF_DOM_INV_MF_TOOLS | MF_DOM_INV_INTERACTIVE | MF_DOM_INV_SCROLL_CHROME)

typedef struct {
    MfSvgPoint        svgPts[MF_DOM_SVG_MAX_PTS];
    MfSvgSubpath      svgSubpaths[MF_DOM_SVG_MAX_SUBPATHS];
    MfSvgStrokeVertex svgStrokeVerts[MF_DOM_SVG_MAX_STROKE_VTX];
    MfVecVertex       vecVerts[MF_DOM_VEC_MAX_VERTS];
    uint32_t          vecIndices[MF_DOM_VEC_MAX_INDICES];
    MfCanvasVert      canvasVerts[4096u];
    uint32_t          canvasIndices[8192u];
    MfChartPoint      chartPts[MF_DOM_CHART_MAX_PTS];
    simd_float2       chartScreenPts[MF_DOM_CHART_MAX_PTS];
    float             fftLin[256u];
    float             fftDb[256u];
    float             scopeSamples[256u];
    char              lineBuf[1024u];
    MfSyntaxToken     tokens[128u];
} MfDomVectorScratch;

typedef struct {
    MfParticlePool *particles;
    MfRipplePool   *ripples;
    BOOL            ownsParticles;
    BOOL            ownsRipples;
    BOOL            seeded;
} MfDomParticlesAttach;

typedef enum {
    MF_DOM_CHART_NONE        = 0,
    MF_DOM_CHART_LINE        = 1,
    MF_DOM_CHART_DONUT       = 2,
    MF_DOM_CHART_SPARKLINE   = 3,
    MF_DOM_CHART_CANDLESTICK = 4,
    MF_DOM_CHART_BAR         = 5
} MfDomChartKind;

typedef struct {
    char       *name;
    float      *values;
    uint32_t    count;
    simd_float4 color;
    bool        fill_area;
} MfDomChartSeriesCopy;

typedef struct {
    char       *label;
    float       value;
    simd_float4 color;
} MfDomDonutItemCopy;

typedef struct {
    MfDomChartKind        kind;
    MfDomChartSeriesCopy *series;
    uint32_t              seriesCount;
    MfDomDonutItemCopy   *donutItems;
    uint32_t              donutCount;
    float                 innerRatio;
    float                *values;
    char                **labels;
    uint32_t              valueCount;
    simd_float4           color;
    BOOL                  fillArea;
    MfOhlcBar            *candles;
    uint32_t              candleCount;
} MfDomChartAttach;

typedef struct {
    void *blockPtr; /* CFBridgingRetain'd MFDomVirtualListRowBlock */
} MfDomVListAttach;

typedef struct {
    char *id;
    char *title;
    char *subtitle;
    char *shortcut;
} MfDomPaletteItemCopy;

typedef struct {
    MfDomPaletteItemCopy *items;
    uint32_t              itemCount;
    void                 *onExecutePtr; /* CFBridgingRetain'd void (^)(int) */
    char                  query[MF_DOM_PALETTE_QUERY_CAP];
    uint32_t              queryLen;
    int                   selectedIndex;
    float                 scrollY;
    BOOL                  wasOpen;
} MfDomPaletteAttach;

typedef struct {
    char       message[160];
    uint32_t   accentHex;
    float      age;
    float      duration;
    MfSpring1D slide;
    BOOL       active;
} MfDomToastSlot;

typedef struct {
    uint32_t nodeId;
    BOOL     used;
    float    bandVal[48];
    float    bandPeak[48];
} MfDomSpectrumSlot;

typedef struct {
    uint32_t nodeId;
    float    ratio;
    BOOL     vertical;
    BOOL     used;
} MfDomSplitSyncSlot;

typedef struct {
    uint32_t        nodeId;
    MfScrollPhysics physX;
    MfScrollPhysics physY;
    float           lastSyncedX;
    float           lastSyncedY;
    BOOL            inTouch;
    BOOL            used;
} MfDomScrollSlot;

/* =========================================================================
 * Deterministic Node Attachment Destructors (Zero Leaks)
 * ========================================================================= */
static void mf_dom_host_particles_dtor(void *ptr) {
    MfDomParticlesAttach *att = (MfDomParticlesAttach *)ptr;
    if (!att) return;
    if (att->ownsParticles && att->particles) {
        mf_dom_particles_destroy(att->particles);
    }
    if (att->ownsRipples && att->ripples) {
        mf_dom_ripples_destroy(att->ripples);
    }
    free(att);
}

static void mf_dom_host_chart_dtor(void *ptr) {
    MfDomChartAttach *att = (MfDomChartAttach *)ptr;
    if (!att) return;
    if (att->series) {
        for (uint32_t i = 0; i < att->seriesCount; i++) {
            free(att->series[i].name);
            free(att->series[i].values);
        }
        free(att->series);
    }
    if (att->donutItems) {
        for (uint32_t i = 0; i < att->donutCount; i++) {
            free(att->donutItems[i].label);
        }
        free(att->donutItems);
    }
    if (att->labels) {
        for (uint32_t i = 0; i < att->valueCount; i++) {
            free(att->labels[i]);
        }
        free(att->labels);
    }
    free(att->values);
    free(att->candles);
    free(att);
}

static void mf_dom_host_vlist_dtor(void *ptr) {
    MfDomVListAttach *att = (MfDomVListAttach *)ptr;
    if (!att) return;
    if (att->blockPtr) {
        CFBridgingRelease(att->blockPtr);
        att->blockPtr = NULL;
    }
    free(att);
}

static void mf_dom_host_palette_dtor(void *ptr) {
    MfDomPaletteAttach *att = (MfDomPaletteAttach *)ptr;
    if (!att) return;
    if (att->items) {
        for (uint32_t i = 0; i < att->itemCount; i++) {
            free(att->items[i].id);
            free(att->items[i].title);
            free(att->items[i].subtitle);
            free(att->items[i].shortcut);
        }
        free(att->items);
    }
    if (att->onExecutePtr) {
        CFBridgingRelease(att->onExecutePtr);
        att->onExecutePtr = NULL;
    }
    free(att);
}

/* Weak fallback matching mf_ui_fuzzy_match when mf_dom_metal.m is linked standalone without mf_ui.m */
static inline bool mf_dom_is_word_sep(unsigned char c) {
    return (c == ' ' || c == '-' || c == '_' || c == '/' || c == '.' || c == ':');
}

__attribute__((weak))
int mf_ui_fuzzy_match(const char *query, const char *candidate) {
    if (!query || !*query) return 1;
    if (!candidate || !*candidate) return 0;
    while (*query == ' ' || *query == '\t') query++;
    if (!*query) return 1;
    size_t qlen = strlen(query);
    size_t clen = strlen(candidate);
    if (qlen > clen) return 0;
    for (size_t i = 0; i + qlen <= clen; i++) {
        size_t j = 0;
        while (j < qlen &&
               tolower((unsigned char)query[j]) == tolower((unsigned char)candidate[i + j])) {
            j++;
        }
        if (j == qlen) {
            int score = 600;
            if (i == 0) score += 400;
            else if (mf_dom_is_word_sep((unsigned char)candidate[i - 1])) score += 160;
            int posPenalty = (int)(i < 120 ? i : 120);
            score -= posPenalty;
            if (qlen == clen) score += 200;
            return score > 1 ? score : 2;
        }
    }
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
                if (mf_dom_is_word_sep(prev)) score += 20;
                else if (islower(prev) && isupper((unsigned char)candidate[ci])) score += 16;
            }
            if (ci < 24) score += (int)(24 - ci);
        } else {
            streak = 0;
        }
    }
    return (qi == qlen) ? score : 0;
}

static BOOL mf_dom_parse_canvas_tool(const char *s, MfCanvasTool *outTool) {
    if (!s || !*s || !outTool) return NO;
    if (strcasecmp(s, "pen") == 0) { *outTool = MF_CANVAS_TOOL_PEN; return YES; }
    if (strcasecmp(s, "marker") == 0) { *outTool = MF_CANVAS_TOOL_MARKER; return YES; }
    if (strcasecmp(s, "glow") == 0 || strcasecmp(s, "glow-brush") == 0 || strcasecmp(s, "glow_brush") == 0) {
        *outTool = MF_CANVAS_TOOL_GLOW_BRUSH; return YES;
    }
    if (strcasecmp(s, "line") == 0) { *outTool = MF_CANVAS_TOOL_LINE; return YES; }
    if (strcasecmp(s, "rect") == 0 || strcasecmp(s, "rectangle") == 0) { *outTool = MF_CANVAS_TOOL_RECT; return YES; }
    if (strcasecmp(s, "ellipse") == 0 || strcasecmp(s, "circle") == 0) { *outTool = MF_CANVAS_TOOL_ELLIPSE; return YES; }
    if (strcasecmp(s, "arrow") == 0) { *outTool = MF_CANVAS_TOOL_ARROW; return YES; }
    if (strcasecmp(s, "eraser") == 0) { *outTool = MF_CANVAS_TOOL_ERASER; return YES; }
    if (strcasecmp(s, "pan") == 0 || strcasecmp(s, "hand") == 0) { *outTool = MF_CANVAS_TOOL_PAN; return YES; }
    return NO;
}

/* =========================================================================
 * Static Helpers (Color, Parsing, Geometry, Formatting)
 * ========================================================================= */
static inline float mf_dom_clampf(float v, float lo, float hi) {
    if (!isfinite(v)) return lo;
    return v < lo ? lo : (v > hi ? hi : v);
}

static inline simd_float4 mf_dom_c4_to_f4(MfColor4 c) {
    return simd_make_float4(c.r, c.g, c.b, c.a);
}

static inline simd_float4 mf_dom_mix_f4(simd_float4 a, simd_float4 b, float t) {
    MfColor4 ca = { a.x, a.y, a.z, a.w };
    MfColor4 cb = { b.x, b.y, b.z, b.w };
    return mf_dom_c4_to_f4(mf_dom_oklch_mix(ca, cb, mf_dom_clampf(t, 0.0f, 1.0f)));
}

static inline simd_float4 mf_dom_css_color_to_f4(MfCssColor c, float opacity) {
    MfColor4 s = c.srgb;
    return simd_make_float4(s.r, s.g, s.b, mf_dom_clampf(s.a * opacity, 0.0f, 1.0f));
}

static inline BOOL mf_dom_is_finite_f4(simd_float4 v) {
    return isfinite(v.x) && isfinite(v.y) && isfinite(v.z) && isfinite(v.w);
}

static float mf_dom_attr_f32(const MfDom *dom, uint32_t did, const char *key, float fallback) {
    const char *s = mf_dom_get_attr(dom, did, key);
    if (!s || !*s) return fallback;
    char *end = NULL;
    float v = strtof(s, &end);
    if (end == s || !isfinite(v)) return fallback;
    return v;
}

static uint32_t mf_dom_attr_u32(const MfDom *dom, uint32_t did, const char *key, uint32_t fallback) {
    const char *s = mf_dom_get_attr(dom, did, key);
    if (!s || !*s) return fallback;
    char *end = NULL;
    unsigned long v = strtoul(s, &end, 10);
    if (end == s) return fallback;
    return (uint32_t)v;
}

static BOOL mf_dom_attr_is_open(const MfDom *dom, uint32_t did) {
    const char *s = mf_dom_get_attr(dom, did, "open");
    if (!s) return NO;
    if (strcasecmp(s, "false") == 0 || strcmp(s, "0") == 0) return NO;
    return YES;
}

static BOOL mf_dom_parse_hex_color(const char *s, simd_float4 *outCol) {
    if (!s || !outCol) return NO;
    while (*s == ' ' || *s == '\t') s++;
    if (*s != '#') return NO;
    s++;
    size_t len = strlen(s);
    while (len > 0 && (s[len - 1] == ' ' || s[len - 1] == '\t')) len--;
    if (len != 6 && len != 8 && len != 3) return NO;
    unsigned int val = 0;
    for (size_t i = 0; i < len; i++) {
        char c = s[i];
        unsigned int d = 0;
        if (c >= '0' && c <= '9') d = (unsigned int)(c - '0');
        else if (c >= 'a' && c <= 'f') d = 10u + (unsigned int)(c - 'a');
        else if (c >= 'A' && c <= 'F') d = 10u + (unsigned int)(c - 'A');
        else return NO;
        val = (val << 4) | d;
    }
    if (len == 3) {
        float r = (float)((val >> 8) & 0xFu) / 15.0f;
        float g = (float)((val >> 4) & 0xFu) / 15.0f;
        float b = (float)(val & 0xFu) / 15.0f;
        *outCol = simd_make_float4(r, g, b, 1.0f);
        return YES;
    } else if (len == 6) {
        *outCol = mf_rgba(val, 1.0f);
        return YES;
    } else {
        float a = (float)(val & 0xFFu) / 255.0f;
        *outCol = mf_rgba(val >> 8, a);
        return YES;
    }
}

static uint32_t mf_dom_parse_csv_floats(const char *s, float *outVals, uint32_t maxVals) {
    if (!s || !outVals || maxVals == 0u) return 0u;
    uint32_t n = 0u;
    const char *p = s;
    while (*p && n < maxVals) {
        while (*p && (*p == ' ' || *p == '\t' || *p == ',' || *p == ';' || *p == '\n' || *p == '\r')) p++;
        if (!*p) break;
        char *end = NULL;
        float v = strtof(p, &end);
        if (end == p) {
            while (*p && *p != ',' && *p != ';' && *p != ' ') p++;
            continue;
        }
        if (isfinite(v)) outVals[n++] = v;
        p = end;
    }
    return n;
}

static uint32_t mf_dom_parse_csv_labels(const char *s, char outLabels[][28], uint32_t maxLabels) {
    if (!s || !outLabels || maxLabels == 0u) return 0u;
    uint32_t n = 0u;
    const char *p = s;
    while (*p && n < maxLabels) {
        while (*p == ' ' || *p == '\t') p++;
        const char *start = p;
        while (*p && *p != ',') p++;
        const char *end = p;
        while (end > start && (end[-1] == ' ' || end[-1] == '\t')) end--;
        size_t len = (size_t)(end - start);
        if (len > 27u) len = 27u;
        memcpy(outLabels[n], start, len);
        outLabels[n][len] = '\0';
        n++;
        if (*p == ',') p++;
    }
    return n;
}

static MfSyntaxLang mf_dom_parse_syntax_lang(const char *s) {
    if (!s || !*s) return MF_LANG_PLAIN;
    if (strcasecmp(s, "zig") == 0) return MF_LANG_ZIG;
    if (strcasecmp(s, "c") == 0 || strcasecmp(s, "objc") == 0 ||
        strcasecmp(s, "metal") == 0 || strcasecmp(s, "msl") == 0 ||
        strcasecmp(s, "cpp") == 0 || strcasecmp(s, "c++") == 0) {
        return MF_LANG_C_OBJC;
    }
    if (strcasecmp(s, "json") == 0) return MF_LANG_JSON;
    if (strcasecmp(s, "md") == 0 || strcasecmp(s, "markdown") == 0) return MF_LANG_MARKDOWN;
    return MF_LANG_PLAIN;
}

static const char *mf_dom_syntax_lang_name(MfSyntaxLang lang) {
    switch (lang) {
        case MF_LANG_ZIG:      return "zig";
        case MF_LANG_C_OBJC:   return "c";
        case MF_LANG_JSON:     return "json";
        case MF_LANG_MARKDOWN: return "md";
        case MF_LANG_PLAIN:
        default:               return "plain";
    }
}

static simd_float4 mf_dom_syntax_token_color(uint32_t kind, BOOL dark, float alpha) {
    simd_float4 c;
    if (dark) {
        switch (kind) {
            case MF_TOK_KEYWORD:     c = mf_rgba(0xC084FC, 1.0f); break;
            case MF_TOK_TYPE:        c = mf_rgba(0x38BDF8, 1.0f); break;
            case MF_TOK_STRING:      c = mf_rgba(0x4ADE80, 1.0f); break;
            case MF_TOK_NUMBER:      c = mf_rgba(0xFBBF24, 1.0f); break;
            case MF_TOK_COMMENT:     c = mf_rgba(0x64748B, 1.0f); break;
            case MF_TOK_PREPROC:     c = mf_rgba(0xF472B6, 1.0f); break;
            case MF_TOK_FUNCTION:    c = mf_rgba(0x60A5FA, 1.0f); break;
            case MF_TOK_OPERATOR:    c = mf_rgba(0x94A3B8, 1.0f); break;
            case MF_TOK_PUNCTUATION: c = mf_rgba(0xCBD5E1, 1.0f); break;
            case MF_TOK_HEADING:     c = mf_rgba(0x38BDF8, 1.0f); break;
            case MF_TOK_EMPHASIS:    c = mf_rgba(0xF472B6, 1.0f); break;
            case MF_TOK_PLAIN:
            default:                 c = mf_rgba(0xE2E8F0, 1.0f); break;
        }
    } else {
        switch (kind) {
            case MF_TOK_KEYWORD:     c = mf_rgba(0x7C3AED, 1.0f); break;
            case MF_TOK_TYPE:        c = mf_rgba(0x0284C7, 1.0f); break;
            case MF_TOK_STRING:      c = mf_rgba(0x15803D, 1.0f); break;
            case MF_TOK_NUMBER:      c = mf_rgba(0xB45309, 1.0f); break;
            case MF_TOK_COMMENT:     c = mf_rgba(0x64748B, 1.0f); break;
            case MF_TOK_PREPROC:     c = mf_rgba(0xBE185D, 1.0f); break;
            case MF_TOK_FUNCTION:    c = mf_rgba(0x1D4ED8, 1.0f); break;
            case MF_TOK_OPERATOR:    c = mf_rgba(0x475569, 1.0f); break;
            case MF_TOK_PUNCTUATION: c = mf_rgba(0x334155, 1.0f); break;
            case MF_TOK_HEADING:     c = mf_rgba(0x0369A1, 1.0f); break;
            case MF_TOK_EMPHASIS:    c = mf_rgba(0xBE185D, 1.0f); break;
            case MF_TOK_PLAIN:
            default:                 c = mf_rgba(0x0F172A, 1.0f); break;
        }
    }
    c.w *= alpha;
    return c;
}

static simd_float4 mf_dom_palette_color(uint32_t idx, BOOL dark) {
    static const float kHues[8] = { 255.0f, 165.0f, 325.0f, 48.0f, 205.0f, 125.0f, 15.0f, 290.0f };
    MfOklch ok = { dark ? 0.72f : 0.56f, 0.19f, kHues[idx % 8u], 1.0f };
    return mf_dom_c4_to_f4(mf_dom_oklch_to_srgb(ok));
}

static void mf_dom_format_num(float v, char *buf, size_t cap) {
    if (!isfinite(v)) { snprintf(buf, cap, "0"); return; }
    float av = fabsf(v);
    if (av >= 1000000.0f) snprintf(buf, cap, "%.1fM", v / 1000000.0f);
    else if (av >= 1000.0f) snprintf(buf, cap, "%.1fk", v / 1000.0f);
    else if (av >= 100.0f || fabsf(v - roundf(v)) < 0.01f) snprintf(buf, cap, "%.0f", v);
    else if (av >= 10.0f) snprintf(buf, cap, "%.1f", v);
    else snprintf(buf, cap, "%.2f", v);
}

static char *mf_dom_strdup(const char *s) {
    if (!s) return NULL;
    size_t len = strlen(s);
    char *copy = (char *)malloc(len + 1u);
    if (copy) memcpy(copy, s, len + 1u);
    return copy;
}

static inline BOOL mf_dom_pt_in_rect(NSPoint pt, simd_float4 r) {
    return (r.z > 0.0f && r.w > 0.0f &&
            pt.x >= r.x && pt.x <= r.x + r.z &&
            pt.y >= r.y && pt.y <= r.y + r.w);
}

static inline BOOL mf_dom_pt_in_mfrect(float x, float y, MfRect r) {
    return (r.w > 0.0f && r.h > 0.0f &&
            x >= r.x && x <= r.x + r.w &&
            y >= r.y && y <= r.y + r.h);
}

static inline simd_float4 mf_dom_r4(MfRect r) {
    return simd_make_float4(r.x, r.y, r.w, r.h);
}

@interface MFDomHost ()
- (NSNumber *)_resolveImageForKey:(NSString *)key;
@end

static void mf_dom_host_measure_hook(MfCssTree *tree, uint32_t css_node_id,
                                     uint32_t dom_node_id, void *ctx) {
    (void)dom_node_id;
    MFCssRenderer *css = (__bridge MFCssRenderer *)ctx;
    if (css && tree) {
        [css attachMeasureFnToNode:css_node_id inTree:tree];
    }
}

static uint32_t mf_dom_host_image_resolver(const char *src, size_t len,
                                           float *out_w, float *out_h,
                                           void *ctx) {
    MFDomHost *host = (__bridge MFDomHost *)ctx;
    if (!host || !src || len == 0) return 0;
    NSString *key = [[NSString alloc] initWithBytes:src length:len encoding:NSUTF8StringEncoding];
    if (!key) return 0;
    NSNumber *num = [host _resolveImageForKey:key];
    uint32_t imgId = num ? num.unsignedIntValue : 0u;
    if (imgId != 0 && host.metalContext) {
        [host.metalContext imageSizeForId:imgId outWidth:out_w outHeight:out_h];
    }
    return imgId;
}

@implementation MFDomHost {
    __weak MFMetalContext *_gfx;
    MFCssRenderer         *_css;
    MfDom                 *_dom;
    NSMutableDictionary<NSString *, NSNumber *> *_namedImages;
    NSMutableSet<NSNumber *> *_ownedImageIds;
    double                 _lastTime;
    BOOL                   _darkMode;
    BOOL                   _hasRenderedOnce;
    BOOL                   _lastDarkMode;
    float                  _lastBackingScale;
    simd_float4            _lastRenderRect;
    float                  _lastLayoutUs;
    BOOL                   _pointerCaptured;
    BOOL                   _scrollGestureActive;
    NSPoint                _scrollGestureOrigin;
    uint32_t               _scrollGestureNodeId;
    NSPoint                _lastMousePt;
    MfCssCursor            _activeCursor;
    BOOL                   _hasAppliedCursor;

    /* Scratch buffer for SVG, Canvas, Charts, FFT & Code Editor (zero per-frame heap) */
    MfDomVectorScratch    *_vecScratch;

    /* Interactive <mf-*> drag capture state */
    uint32_t               _activeColorWheelId;
    uint32_t               _activeCanvasId;
    BOOL                   _activeCanvasPanning;
    NSPoint                _activeCanvasLastPt;
    uint32_t               _activeGraphId;
    int32_t                _activeGraphNode;
    int32_t                _activeGraphWirePort;
    float                  _activeGraphDragOffX;
    float                  _activeGraphDragOffY;
    uint32_t               _activeSplitPaneId;
    uint32_t               _activeEditorId;

    /* Bounded zero-heap state pools */
    MfDomToastSlot         _toasts[MF_DOM_MAX_TOASTS];
    MfDomSpectrumSlot      _spectrumSlots[MF_DOM_MAX_SPECTRUM_SLOTS];
    MfDomSplitSyncSlot     _splitSyncSlots[MF_DOM_MAX_SPLIT_CACHE];
    MfDomScrollSlot        _scrollSlots[MF_DOM_MAX_SCROLL_CACHE];

    /* Cached DOM tag-presence bitmask & compact pre-layout node inventory (zero extra walks on pure HTML/CSS!) */
    uint32_t               _invRootId;
    uint32_t               _invNodeCount;
    uint32_t               _invLiveCount;
    uint32_t               _invPaintCount;
    uint32_t               _invTagMask;
    uint32_t               _preLayoutIds[MF_DOM_MAX_PRELAYOUT_IDS];
    uint32_t               _preLayoutCount;
    BOOL                   _preLayoutOverflow;
    BOOL                   _invValid;
    BOOL                   _drawInvValid;
}

- (MFMetalContext *)metalContext { return _gfx; }
- (MFCssRenderer *)cssRenderer   { return _css; }
- (MfDom *)dom                   { return _dom; }
- (BOOL)darkMode                 { return _darkMode; }
- (void)setDarkMode:(BOOL)d      { _darkMode = d; }
- (simd_float4)lastRenderRect    { return _lastRenderRect; }
- (float)lastLayoutUs            { return _lastLayoutUs; }
- (MfCssCursor)activeCursor      { return _activeCursor; }

- (instancetype)initWithMetalContext:(MFMetalContext *)ctx {
    if ((self = [super init])) {
        _gfx = ctx;
        _css = [[MFCssRenderer alloc] initWithMetalContext:ctx];
        _dom = mf_dom_create();
        _namedImages = [NSMutableDictionary dictionary];
        _ownedImageIds = [NSMutableSet set];
        _lastTime = 0.0;
        _darkMode = YES;
        _hasRenderedOnce = NO;
        _lastDarkMode = YES;
        _lastBackingScale = 0.0f;
        _lastRenderRect = simd_make_float4(0, 0, 0, 0);
        _pointerCaptured = NO;
        _scrollGestureActive = NO;
        _scrollGestureOrigin = NSZeroPoint;
        _scrollGestureNodeId = MF_DOM_INVALID;
        _lastMousePt = NSMakePoint(-1e6, -1e6);
        _activeCursor = MF_CSS_CURSOR_DEFAULT;
        _hasAppliedCursor = NO;
        _vecScratch = NULL;
        _activeColorWheelId = MF_DOM_INVALID;
        _activeCanvasId = MF_DOM_INVALID;
        _activeCanvasPanning = NO;
        _activeGraphId = MF_DOM_INVALID;
        _activeGraphNode = -1;
        _activeGraphWirePort = -1;
        _activeSplitPaneId = MF_DOM_INVALID;
        _activeEditorId = MF_DOM_INVALID;
        memset(_toasts, 0, sizeof(_toasts));
        memset(_spectrumSlots, 0, sizeof(_spectrumSlots));
        memset(_splitSyncSlots, 0, sizeof(_splitSyncSlots));
        memset(_scrollSlots, 0, sizeof(_scrollSlots));
        _invRootId = MF_DOM_INVALID;
        _invNodeCount = 0;
        _invLiveCount = 0;
        _invPaintCount = 0;
        _invTagMask = 0;
        _preLayoutCount = 0;
        _preLayoutOverflow = NO;
        _invValid = NO;
        _drawInvValid = NO;
        if (_dom) {
            mf_dom_set_measure_hook(_dom, mf_dom_host_measure_hook, (__bridge void *)_css);
            mf_dom_set_image_resolver(_dom, mf_dom_host_image_resolver, (__bridge void *)self);
        }
    }
    return self;
}

- (MfDomVectorScratch *)_ensureVecScratch {
    if (!_vecScratch) {
        _vecScratch = (MfDomVectorScratch *)calloc(1, sizeof(MfDomVectorScratch));
    }
    return _vecScratch;
}

- (void)_releaseOwnedImages {
    MFMetalContext *gfx = _gfx;
    if (gfx) {
        for (NSNumber *num in _ownedImageIds) {
            [gfx releaseImage:num.unsignedIntValue];
        }
    }
    [_ownedImageIds removeAllObjects];
}

- (void)dealloc {
    if (_hasAppliedCursor && _activeCursor != MF_CSS_CURSOR_DEFAULT) {
        mf_cursor_set(MF_CURSOR_ARROW);
    }
    if (_dom) {
        mf_dom_set_measure_hook(_dom, NULL, NULL);
        mf_dom_set_image_resolver(_dom, NULL, NULL);
        mf_dom_destroy(_dom);
        _dom = NULL;
    }
    if (_vecScratch) {
        free(_vecScratch);
        _vecScratch = NULL;
    }
    [self _releaseOwnedImages];
    [_namedImages removeAllObjects];
    [_css purgeTextCache];
}

- (void)purgeCaches {
    [_css purgeTextCache];
}

- (void)resetDocument {
    if (_hasAppliedCursor && _activeCursor != MF_CSS_CURSOR_DEFAULT) {
        mf_cursor_set(MF_CURSOR_ARROW);
        _activeCursor = MF_CSS_CURSOR_DEFAULT;
    }
    if (_dom) {
        mf_dom_clear(_dom);
        _pointerCaptured = NO;
        _scrollGestureActive = NO;
        _scrollGestureNodeId = MF_DOM_INVALID;
        _lastLayoutUs = 0.0f;
        _activeColorWheelId = MF_DOM_INVALID;
        _activeCanvasId = MF_DOM_INVALID;
        _activeCanvasPanning = NO;
        _activeGraphId = MF_DOM_INVALID;
        _activeGraphNode = -1;
        _activeGraphWirePort = -1;
        _activeSplitPaneId = MF_DOM_INVALID;
        _activeEditorId = MF_DOM_INVALID;
        memset(_toasts, 0, sizeof(_toasts));
        memset(_spectrumSlots, 0, sizeof(_spectrumSlots));
        memset(_splitSyncSlots, 0, sizeof(_splitSyncSlots));
        memset(_scrollSlots, 0, sizeof(_scrollSlots));
        _invRootId = MF_DOM_INVALID;
        _invNodeCount = 0;
        _invLiveCount = 0;
        _invPaintCount = 0;
        _invTagMask = 0;
        _preLayoutCount = 0;
        _preLayoutOverflow = NO;
        _invValid = NO;
        _drawInvValid = NO;
        [_css purgeTextCache];
        [_gfx wake];
    }
}

- (void)registerImageId:(uint32_t)imageId forName:(NSString *)name {
    if (!name || name.length == 0 || imageId == 0) return;
    NSNumber *prev = _namedImages[name];
    if (prev && [_ownedImageIds containsObject:prev] && prev.unsignedIntValue != imageId) {
        [_gfx releaseImage:prev.unsignedIntValue];
        [_ownedImageIds removeObject:prev];
    }
    _namedImages[name] = @(imageId);
}

- (void)unregisterImageForName:(NSString *)name {
    if (!name || name.length == 0) return;
    NSNumber *prev = _namedImages[name];
    if (!prev) return;
    [_namedImages removeObjectForKey:name];
    if ([_ownedImageIds containsObject:prev]) {
        [_gfx releaseImage:prev.unsignedIntValue];
        [_ownedImageIds removeObject:prev];
    }
}

- (NSNumber *)_resolveImageForKey:(NSString *)key {
    NSNumber *n = _namedImages[key];
    if (n) return n;
    if (_gfx && [[NSFileManager defaultManager] fileExistsAtPath:key]) {
        uint32_t loaded = [_gfx loadImageFromFile:key];
        if (loaded != 0) {
            NSNumber *num = @(loaded);
            _namedImages[key] = num;
            [_ownedImageIds addObject:num];
            return num;
        }
    }
    return nil;
}

- (uint32_t)loadCSS:(NSString *)css {
    if (!_dom || !css) return 0;
    const char *utf8 = css.UTF8String;
    if (!utf8) return 0;
    uint32_t r = mf_dom_load_css(_dom, utf8, strlen(utf8));
    _drawInvValid = NO;
    [_gfx wake];
    return r;
}

- (uint32_t)mountHTML:(NSString *)html {
    if (!_dom || !html) return MF_DOM_INVALID;
    const char *utf8 = html.UTF8String;
    if (!utf8) return MF_DOM_INVALID;
    uint32_t r = mf_dom_mount_html(_dom, MF_DOM_INVALID, utf8, strlen(utf8));
    _invValid = NO;
    _drawInvValid = NO;
    [_gfx wake];
    return r;
}

/* =========================================================================
 * Unified Theme, Reactive Signal, A11y & Toast APIs
 * ========================================================================= */
- (BOOL)applyThemePreset:(MfStylePresetId)preset {
    if (!_dom) return NO;
    BOOL ok = mf_dom_apply_theme_preset(_dom, preset) ? YES : NO;
    if (ok) {
        MfThemeSpec spec = mf_dom_style_preset_spec(preset);
        float lum = 0.2126f * spec.bg.r + 0.7152f * spec.bg.g + 0.0722f * spec.bg.b;
        _darkMode = (lum < 0.35f) ? YES : NO;
        [_gfx wake];
    }
    return ok;
}

- (BOOL)applyOklchSeedHue:(float)hueDeg
                   chroma:(float)chroma
                     dark:(BOOL)dark
               basePreset:(MfStylePresetId)basePreset {
    if (!_dom) return NO;
    BOOL ok = mf_dom_apply_oklch_seed(_dom, hueDeg, chroma, dark ? true : false, basePreset) ? YES : NO;
    if (ok) {
        _darkMode = dark;
        [_gfx wake];
    }
    return ok;
}

- (uint32_t)syncSignals {
    if (!_dom) return 0u;
    uint32_t updated = mf_dom_sync_signals(_dom);
    if (updated > 0u) [_gfx wake];
    return updated;
}

- (uint32_t)syncAccessibilityToTree:(MfA11yTree *)tree {
    if (!_dom || !tree) return 0u;
    return mf_dom_sync_a11y(_dom, tree);
}

- (void)pushToast:(NSString *)message accentHex:(uint32_t)accentHex duration:(float)durationSec {
    if (!message || message.length == 0) return;
    const char *utf8 = message.UTF8String;
    if (!utf8 || !*utf8) return;
    float dur = (isfinite(durationSec) && durationSec > 0.1f) ? durationSec : 2.5f;

    int slot = -1;
    for (int i = 0; i < MF_DOM_MAX_TOASTS; i++) {
        if (!_toasts[i].active) { slot = i; break; }
    }
    if (slot < 0) {
        /* Evict oldest */
        float oldest = -1.0f;
        slot = 0;
        for (int i = 0; i < MF_DOM_MAX_TOASTS; i++) {
            if (_toasts[i].age > oldest) { oldest = _toasts[i].age; slot = i; }
        }
    }
    MfDomToastSlot *t = &_toasts[slot];
    memset(t, 0, sizeof(*t));
    snprintf(t->message, sizeof(t->message), "%s", utf8);
    t->accentHex = accentHex ? accentHex : 0x38BDF8u;
    t->age = 0.0f;
    t->duration = dur;
    t->slide = mf_spring1d_make(0.0f);
    t->active = YES;
    [_gfx wake];
}

/* =========================================================================
 * Native Tool Attachments & Lazy Factories (Zero Leaks via mf_dom_set_node_data)
 * ========================================================================= */
- (BOOL)attachCanvas:(MfCanvas *)canvas forNodeId:(uint32_t)nodeId {
    if (!_dom || nodeId == MF_DOM_INVALID) return NO;
    BOOL ok = mf_dom_set_node_data(_dom, nodeId, MF_DOM_TOOL_KIND_CANVAS, canvas, NULL) ? YES : NO;
    if (ok) [_gfx wake];
    return ok;
}

- (BOOL)attachCodeEditor:(MfTextBuffer *)buffer lang:(MfSyntaxLang)lang forNodeId:(uint32_t)nodeId {
    if (!_dom || nodeId == MF_DOM_INVALID) return NO;
    mf_dom_set_attr(_dom, nodeId, "lang", mf_dom_syntax_lang_name(lang));
    BOOL ok = mf_dom_set_node_data(_dom, nodeId, MF_DOM_TOOL_KIND_EDITOR, buffer, NULL) ? YES : NO;
    if (ok) [_gfx wake];
    return ok;
}

- (BOOL)attachNodeGraph:(MfNodeGraph *)graph forNodeId:(uint32_t)nodeId {
    if (!_dom || nodeId == MF_DOM_INVALID) return NO;
    BOOL ok = mf_dom_set_node_data(_dom, nodeId, MF_DOM_TOOL_KIND_GRAPH, graph, NULL) ? YES : NO;
    if (ok) [_gfx wake];
    return ok;
}

- (BOOL)attachXpbd:(MfXpbdWorld *)world forNodeId:(uint32_t)nodeId {
    if (!_dom || nodeId == MF_DOM_INVALID) return NO;
    BOOL ok = mf_dom_set_node_data(_dom, nodeId, MF_DOM_TOOL_KIND_XPBD, world, NULL) ? YES : NO;
    if (ok) [_gfx wake];
    return ok;
}

- (BOOL)attachParticles:(MfParticlePool *)particles
                ripples:(MfRipplePool *)ripples
              forNodeId:(uint32_t)nodeId {
    if (!_dom || nodeId == MF_DOM_INVALID) return NO;
    if (!particles && !ripples) {
        BOOL ok = mf_dom_set_node_data(_dom, nodeId, MF_DOM_HOST_KIND_PARTICLES_PAIR, NULL, NULL) ? YES : NO;
        if (ok) [_gfx wake];
        return ok;
    }
    MfDomParticlesAttach *att = (MfDomParticlesAttach *)calloc(1, sizeof(MfDomParticlesAttach));
    if (!att) return NO;
    att->particles = particles;
    att->ripples = ripples;
    att->ownsParticles = NO;
    att->ownsRipples = NO;
    att->seeded = YES;
    if (!mf_dom_set_node_data(_dom, nodeId, MF_DOM_HOST_KIND_PARTICLES_PAIR, att, mf_dom_host_particles_dtor)) {
        free(att);
        return NO;
    }
    [_gfx wake];
    return YES;
}

- (BOOL)setChartLineSeries:(const MfDomChartSeries *)series
                     count:(uint32_t)count
                 forNodeId:(uint32_t)nodeId {
    if (!_dom || nodeId == MF_DOM_INVALID) return NO;
    if (!series || count == 0u) {
        return mf_dom_set_node_data(_dom, nodeId, MF_DOM_HOST_KIND_CHART, NULL, NULL) ? YES : NO;
    }
    uint32_t n = count < MF_DOM_CHART_MAX_SERIES ? count : MF_DOM_CHART_MAX_SERIES;
    MfDomChartAttach *att = (MfDomChartAttach *)calloc(1, sizeof(MfDomChartAttach));
    if (!att) return NO;
    att->kind = MF_DOM_CHART_LINE;
    att->series = (MfDomChartSeriesCopy *)calloc(n, sizeof(MfDomChartSeriesCopy));
    if (!att->series) { free(att); return NO; }
    att->seriesCount = n;
    for (uint32_t i = 0; i < n; i++) {
        att->series[i].name = mf_dom_strdup(series[i].name);
        att->series[i].color = mf_dom_is_finite_f4(series[i].color) ? series[i].color : mf_dom_palette_color(i, _darkMode);
        att->series[i].fill_area = series[i].fill_area;
        if (series[i].values && series[i].count > 0u) {
            uint32_t vc = series[i].count;
            att->series[i].values = (float *)malloc((size_t)vc * sizeof(float));
            if (att->series[i].values) {
                memcpy(att->series[i].values, series[i].values, (size_t)vc * sizeof(float));
                att->series[i].count = vc;
            }
        }
    }
    if (!mf_dom_set_node_data(_dom, nodeId, MF_DOM_HOST_KIND_CHART, att, mf_dom_host_chart_dtor)) {
        mf_dom_host_chart_dtor(att);
        return NO;
    }
    [_gfx wake];
    return YES;
}

- (BOOL)setChartDonut:(const MfDomDonutItem *)items
                count:(uint32_t)count
           innerRatio:(float)innerRatio
            forNodeId:(uint32_t)nodeId {
    if (!_dom || nodeId == MF_DOM_INVALID) return NO;
    if (!items || count == 0u) {
        return mf_dom_set_node_data(_dom, nodeId, MF_DOM_HOST_KIND_CHART, NULL, NULL) ? YES : NO;
    }
    uint32_t n = count < MF_DOM_CHART_MAX_DONUT ? count : MF_DOM_CHART_MAX_DONUT;
    MfDomChartAttach *att = (MfDomChartAttach *)calloc(1, sizeof(MfDomChartAttach));
    if (!att) return NO;
    att->kind = MF_DOM_CHART_DONUT;
    att->innerRatio = mf_dom_clampf(innerRatio, 0.0f, 0.86f);
    att->donutItems = (MfDomDonutItemCopy *)calloc(n, sizeof(MfDomDonutItemCopy));
    if (!att->donutItems) { free(att); return NO; }
    att->donutCount = n;
    for (uint32_t i = 0; i < n; i++) {
        att->donutItems[i].label = mf_dom_strdup(items[i].label);
        att->donutItems[i].value = isfinite(items[i].value) ? fmaxf(0.0f, items[i].value) : 0.0f;
        att->donutItems[i].color = mf_dom_is_finite_f4(items[i].color) ? items[i].color : mf_dom_palette_color(i, _darkMode);
    }
    if (!mf_dom_set_node_data(_dom, nodeId, MF_DOM_HOST_KIND_CHART, att, mf_dom_host_chart_dtor)) {
        mf_dom_host_chart_dtor(att);
        return NO;
    }
    [_gfx wake];
    return YES;
}

- (BOOL)setChartSparkline:(const float *)values
                    count:(uint32_t)count
                    color:(simd_float4)color
                 fillArea:(BOOL)fillArea
                forNodeId:(uint32_t)nodeId {
    if (!_dom || nodeId == MF_DOM_INVALID) return NO;
    if (!values || count == 0u) {
        return mf_dom_set_node_data(_dom, nodeId, MF_DOM_HOST_KIND_CHART, NULL, NULL) ? YES : NO;
    }
    MfDomChartAttach *att = (MfDomChartAttach *)calloc(1, sizeof(MfDomChartAttach));
    if (!att) return NO;
    att->kind = MF_DOM_CHART_SPARKLINE;
    att->values = (float *)malloc((size_t)count * sizeof(float));
    if (!att->values) { free(att); return NO; }
    memcpy(att->values, values, (size_t)count * sizeof(float));
    att->valueCount = count;
    att->color = mf_dom_is_finite_f4(color) ? color : mf_dom_palette_color(0, _darkMode);
    att->fillArea = fillArea;
    if (!mf_dom_set_node_data(_dom, nodeId, MF_DOM_HOST_KIND_CHART, att, mf_dom_host_chart_dtor)) {
        mf_dom_host_chart_dtor(att);
        return NO;
    }
    [_gfx wake];
    return YES;
}

- (BOOL)setChartCandles:(const MfOhlcBar *)candles
                  count:(uint32_t)count
              forNodeId:(uint32_t)nodeId {
    if (!_dom || nodeId == MF_DOM_INVALID) return NO;
    if (!candles || count == 0u) {
        return mf_dom_set_node_data(_dom, nodeId, MF_DOM_HOST_KIND_CHART, NULL, NULL) ? YES : NO;
    }
    MfDomChartAttach *att = (MfDomChartAttach *)calloc(1, sizeof(MfDomChartAttach));
    if (!att) return NO;
    att->kind = MF_DOM_CHART_CANDLESTICK;
    att->candles = (MfOhlcBar *)malloc((size_t)count * sizeof(MfOhlcBar));
    if (!att->candles) { free(att); return NO; }
    memcpy(att->candles, candles, (size_t)count * sizeof(MfOhlcBar));
    att->candleCount = count;
    if (!mf_dom_set_node_data(_dom, nodeId, MF_DOM_HOST_KIND_CHART, att, mf_dom_host_chart_dtor)) {
        mf_dom_host_chart_dtor(att);
        return NO;
    }
    [_gfx wake];
    return YES;
}

- (BOOL)setChartBars:(const float *)values
              labels:(const char *const *)labels
               count:(uint32_t)count
               color:(simd_float4)color
           forNodeId:(uint32_t)nodeId {
    if (!_dom || nodeId == MF_DOM_INVALID) return NO;
    if (!values || count == 0u) {
        return mf_dom_set_node_data(_dom, nodeId, MF_DOM_HOST_KIND_CHART, NULL, NULL) ? YES : NO;
    }
    uint32_t n = count < MF_DOM_CHART_MAX_BARS ? count : MF_DOM_CHART_MAX_BARS;
    MfDomChartAttach *att = (MfDomChartAttach *)calloc(1, sizeof(MfDomChartAttach));
    if (!att) return NO;
    att->kind = MF_DOM_CHART_BAR;
    att->values = (float *)malloc((size_t)n * sizeof(float));
    if (!att->values) { free(att); return NO; }
    memcpy(att->values, values, (size_t)n * sizeof(float));
    att->valueCount = n;
    att->color = mf_dom_is_finite_f4(color) ? color : mf_dom_palette_color(0, _darkMode);
    if (labels) {
        att->labels = (char **)calloc(n, sizeof(char *));
        if (att->labels) {
            for (uint32_t i = 0; i < n; i++) {
                att->labels[i] = mf_dom_strdup(labels[i]);
            }
        }
    }
    if (!mf_dom_set_node_data(_dom, nodeId, MF_DOM_HOST_KIND_CHART, att, mf_dom_host_chart_dtor)) {
        mf_dom_host_chart_dtor(att);
        return NO;
    }
    [_gfx wake];
    return YES;
}

- (BOOL)setVirtualListRenderer:(MFDomVirtualListRowBlock)renderer forNodeId:(uint32_t)nodeId {
    if (!_dom || nodeId == MF_DOM_INVALID) return NO;
    if (!renderer) {
        return mf_dom_set_node_data(_dom, nodeId, MF_DOM_HOST_KIND_VLIST, NULL, NULL) ? YES : NO;
    }
    MfDomVListAttach *att = (MfDomVListAttach *)calloc(1, sizeof(MfDomVListAttach));
    if (!att) return NO;
    att->blockPtr = (void *)CFBridgingRetain([renderer copy]);
    if (!mf_dom_set_node_data(_dom, nodeId, MF_DOM_HOST_KIND_VLIST, att, mf_dom_host_vlist_dtor)) {
        mf_dom_host_vlist_dtor(att);
        return NO;
    }
    [_gfx wake];
    return YES;
}

- (BOOL)setPaletteItems:(const MfCommandItem *)items
                  count:(uint32_t)count
              onExecute:(void (^)(int index))block
              forNodeId:(uint32_t)nodeId {
    if (!_dom || nodeId == MF_DOM_INVALID) return NO;
    if (!items || count == 0u) {
        return mf_dom_set_node_data(_dom, nodeId, MF_DOM_HOST_KIND_PALETTE, NULL, NULL) ? YES : NO;
    }
    uint32_t n = count < MF_DOM_PALETTE_MAX_ITEMS ? count : MF_DOM_PALETTE_MAX_ITEMS;
    MfDomPaletteAttach *att = (MfDomPaletteAttach *)calloc(1, sizeof(MfDomPaletteAttach));
    if (!att) return NO;
    att->items = (MfDomPaletteItemCopy *)calloc(n, sizeof(MfDomPaletteItemCopy));
    if (!att->items) {
        free(att);
        return NO;
    }
    att->itemCount = n;
    for (uint32_t i = 0; i < n; i++) {
        att->items[i].id       = mf_dom_strdup(items[i].id);
        att->items[i].title    = mf_dom_strdup(items[i].title ? items[i].title : "");
        att->items[i].subtitle = mf_dom_strdup(items[i].subtitle);
        att->items[i].shortcut = mf_dom_strdup(items[i].shortcut);
    }
    att->onExecutePtr = block ? (void *)CFBridgingRetain([block copy]) : NULL;
    att->wasOpen = mf_dom_attr_is_open(_dom, nodeId);
    if (!mf_dom_set_node_data(_dom, nodeId, MF_DOM_HOST_KIND_PALETTE, att, mf_dom_host_palette_dtor)) {
        mf_dom_host_palette_dtor(att);
        return NO;
    }
    [_gfx wake];
    return YES;
}

- (void)_syncCanvasAttributes:(uint32_t)did canvas:(MfCanvas *)cv {
    if (!_dom || !cv || did == MF_DOM_INVALID) return;
    const char *toolStr = mf_dom_get_attr(_dom, did, "tool");
    MfCanvasTool tool = MF_CANVAS_TOOL_PEN;
    if (toolStr && mf_dom_parse_canvas_tool(toolStr, &tool)) {
        if (cv->active_brush.tool != (uint32_t)tool) {
            mf_dom_canvas_set_tool(cv, tool);
        }
    }
    const char *colStr = mf_dom_get_attr(_dom, did, "color");
    if (colStr && *colStr) {
        simd_float4 c = simd_make_float4(0.22f, 0.74f, 0.97f, 1.0f);
        BOOL parsed = mf_dom_parse_hex_color(colStr, &c);
        if (!parsed) {
            MfCssColor cc;
            if (mf_css_color_parse_cstr(colStr, &cc)) {
                c = simd_make_float4(cc.srgb.r, cc.srgb.g, cc.srgb.b, cc.srgb.a);
                parsed = YES;
            }
        }
        if (parsed) {
            if (fabsf(cv->active_brush.color[0] - c.x) > 1e-4f ||
                fabsf(cv->active_brush.color[1] - c.y) > 1e-4f ||
                fabsf(cv->active_brush.color[2] - c.z) > 1e-4f ||
                fabsf(cv->active_brush.color[3] - c.w) > 1e-4f) {
                mf_dom_canvas_set_color(cv, c.x, c.y, c.z, c.w);
            }
        }
    }
    const char *bszStr = mf_dom_get_attr(_dom, did, "brush-size");
    if (bszStr && *bszStr) {
        float bsz = mf_dom_attr_f32(_dom, did, "brush-size", -1.0f);
        if (bsz > 0.0f && fabsf(cv->active_brush.size - bsz) > 1e-3f) {
            mf_dom_canvas_set_brush_size(cv, bsz);
        }
    }
}

/* Lazy getters for native tools (zero leaks via DOM attachment destructors) */
- (MfCanvas *)_ensureCanvasForNode:(uint32_t)did {
    if (!_dom || did == MF_DOM_INVALID) return NULL;
    MfCanvas *cv = (MfCanvas *)mf_dom_get_node_data(_dom, did, MF_DOM_TOOL_KIND_CANVAS);
    if (cv) {
        [self _syncCanvasAttributes:did canvas:cv];
        return cv;
    }
    if (mf_dom_get_node_data_kind(_dom, did) != MF_DOM_TOOL_KIND_NONE) return NULL;
    cv = mf_dom_canvas_create();
    if (!cv) return NULL;
    const char *seed = mf_dom_get_attr(_dom, did, "seed");
    if (seed && strcasecmp(seed, "demo") == 0) {
        mf_dom_canvas_seed_demo(cv);
    }
    mf_dom_canvas_set_color(cv, 0.22f, 0.74f, 0.97f, 1.0f);
    mf_dom_canvas_set_brush_size(cv, 4.5f);
    [self _syncCanvasAttributes:did canvas:cv];
    if (!mf_dom_set_node_data(_dom, did, MF_DOM_TOOL_KIND_CANVAS, cv, mf_dom_canvas_dtor)) {
        mf_dom_canvas_destroy(cv);
        return NULL;
    }
    return cv;
}

- (MfNodeGraph *)_ensureGraphForNode:(uint32_t)did {
    if (!_dom || did == MF_DOM_INVALID) return NULL;
    MfNodeGraph *g = (MfNodeGraph *)mf_dom_get_node_data(_dom, did, MF_DOM_TOOL_KIND_GRAPH);
    if (g) return g;
    if (mf_dom_get_node_data_kind(_dom, did) != MF_DOM_TOOL_KIND_NONE) return NULL;
    g = mf_dom_graph_create();
    if (!g) return NULL;
    /* Seed clean 3-node interactive DAG pipeline on lazy auto-creation */
    int32_t n0 = mf_dom_graph_add_node(g, 18.0f, 34.0f, 96.0f, 52.0f, 0u);
    int32_t n1 = mf_dom_graph_add_node(g, 148.0f, 22.0f, 98.0f, 56.0f, 1u);
    int32_t n2 = mf_dom_graph_add_node(g, 280.0f, 44.0f, 96.0f, 52.0f, 4u);
    if (n0 >= 0 && n1 >= 0 && n2 >= 0) {
        int32_t p0o = mf_dom_graph_add_port(g, (uint32_t)n0, MF_PORT_OUTPUT, 1u, 96.0f, 34.0f);
        int32_t p1i = mf_dom_graph_add_port(g, (uint32_t)n1, MF_PORT_INPUT,  1u, 0.0f,  34.0f);
        int32_t p1o = mf_dom_graph_add_port(g, (uint32_t)n1, MF_PORT_OUTPUT, 2u, 98.0f, 34.0f);
        int32_t p2i = mf_dom_graph_add_port(g, (uint32_t)n2, MF_PORT_INPUT,  2u, 0.0f,  34.0f);
        if (p0o >= 0 && p1i >= 0) mf_dom_graph_add_edge(g, (uint32_t)p0o, (uint32_t)p1i);
        if (p1o >= 0 && p2i >= 0) mf_dom_graph_add_edge(g, (uint32_t)p1o, (uint32_t)p2i);
    }
    if (!mf_dom_set_node_data(_dom, did, MF_DOM_TOOL_KIND_GRAPH, g, mf_dom_graph_dtor)) {
        mf_dom_graph_destroy(g);
        return NULL;
    }
    return g;
}

- (MfTextBuffer *)_ensureEditorForNode:(uint32_t)did {
    if (!_dom || did == MF_DOM_INVALID) return NULL;
    MfTextBuffer *buf = (MfTextBuffer *)mf_dom_get_node_data(_dom, did, MF_DOM_TOOL_KIND_EDITOR);
    if (buf) return buf;
    if (mf_dom_get_node_data_kind(_dom, did) != MF_DOM_TOOL_KIND_NONE) return NULL;
    buf = mf_dom_editor_create(65536u);
    if (!buf) return NULL;
    size_t tlen = 0;
    const char *txt = mf_dom_get_text(_dom, did, &tlen);
    if (txt && tlen > 0) {
        mf_dom_editor_set_text(buf, txt, tlen);
        /* Clear raw node text so MFCssRenderer does not double-draw plain text behind highlighted code */
        mf_dom_set_text(_dom, did, "", 0);
    } else {
        const char *codeAttr = mf_dom_get_attr(_dom, did, "code");
        if (codeAttr && *codeAttr) {
            mf_dom_editor_set_text_cstr(buf, codeAttr);
        }
    }
    if (!mf_dom_set_node_data(_dom, did, MF_DOM_TOOL_KIND_EDITOR, buf, mf_dom_editor_dtor)) {
        mf_dom_editor_destroy(buf);
        return NULL;
    }
    return buf;
}

- (MfXpbdWorld *)_ensureXpbdForNode:(uint32_t)did box:(MfRect)box {
    if (!_dom || did == MF_DOM_INVALID) return NULL;
    MfXpbdWorld *w = (MfXpbdWorld *)mf_dom_get_node_data(_dom, did, MF_DOM_TOOL_KIND_XPBD);
    if (w) return w;
    if (mf_dom_get_node_data_kind(_dom, did) != MF_DOM_TOOL_KIND_NONE) return NULL;
    w = mf_dom_xpbd_create(0.0f, 920.0f, 0.24f);
    if (!w) return NULL;
    uint32_t links = mf_dom_attr_u32(_dom, did, "links", 12u);
    if (links < 2u) links = 2u;
    if (links > 32u) links = 32u;
    float bw = fmaxf(80.0f, box.w);
    float bh = fmaxf(80.0f, box.h);
    float spacing = fminf(18.0f, fmaxf(7.0f, (bh * 0.68f) / (float)(links - 1u)));
    float startX = bw * 0.45f;
    float startY = fmaxf(14.0f, bh * 0.14f);
    mf_dom_xpbd_set_bounds(w, (MfRect){ 8.0f, 8.0f, fmaxf(20.0f, bw - 16.0f), fmaxf(20.0f, bh - 16.0f) }, 0.45f);
    mf_dom_xpbd_reset_chain(w, startX, startY, spacing, links, 1.0f, 5.0f, 0.00018f, true);
    /* Give a crisp initial elastic curve so frame 1 is visibly alive */
    mf_dom_xpbd_impulse(w, links - 1u, -220.0f, -40.0f);
    if (links > 3u) mf_dom_xpbd_impulse(w, links / 2u, -120.0f, 15.0f);
    if (!mf_dom_set_node_data(_dom, did, MF_DOM_TOOL_KIND_XPBD, w, mf_dom_xpbd_dtor)) {
        mf_dom_xpbd_destroy(w);
        return NULL;
    }
    return w;
}

- (void)_getParticlesForNode:(uint32_t)did
                  autoCreate:(BOOL)autoCreate
                outParticles:(MfParticlePool **)outP
                  outRipples:(MfRipplePool **)outR
                   outAttach:(MfDomParticlesAttach **)outAtt {
    if (outP) *outP = NULL;
    if (outR) *outR = NULL;
    if (outAtt) *outAtt = NULL;
    if (!_dom || did == MF_DOM_INVALID) return;

    uint32_t kind = mf_dom_get_node_data_kind(_dom, did);
    if (kind == MF_DOM_HOST_KIND_PARTICLES_PAIR) {
        MfDomParticlesAttach *att = (MfDomParticlesAttach *)mf_dom_get_node_data(_dom, did, kind);
        if (att) {
            if (outP) *outP = att->particles;
            if (outR) *outR = att->ripples;
            if (outAtt) *outAtt = att;
        }
        return;
    } else if (kind == MF_DOM_TOOL_KIND_PARTICLES) {
        if (outP) *outP = (MfParticlePool *)mf_dom_get_node_data(_dom, did, kind);
        return;
    } else if (kind == MF_DOM_TOOL_KIND_RIPPLES) {
        if (outR) *outR = (MfRipplePool *)mf_dom_get_node_data(_dom, did, kind);
        return;
    } else if (kind != MF_DOM_TOOL_KIND_NONE || !autoCreate) {
        return;
    }

    MfDomParticlesAttach *att = (MfDomParticlesAttach *)calloc(1, sizeof(MfDomParticlesAttach));
    if (!att) return;
    att->particles = mf_dom_particles_create(0xA57F1337u ^ (did * 2654435761u));
    att->ripples = mf_dom_ripples_create();
    att->ownsParticles = (att->particles != NULL);
    att->ownsRipples = (att->ripples != NULL);
    att->seeded = NO;
    if (!mf_dom_set_node_data(_dom, did, MF_DOM_HOST_KIND_PARTICLES_PAIR, att, mf_dom_host_particles_dtor)) {
        mf_dom_host_particles_dtor(att);
        return;
    }
    if (outP) *outP = att->particles;
    if (outR) *outR = att->ripples;
    if (outAtt) *outAtt = att;
}

- (BOOL)spawnParticlesAt:(simd_float2)pos forNodeId:(uint32_t)nodeId confetti:(BOOL)confetti {
    if (!_dom || nodeId == MF_DOM_INVALID || !isfinite(pos.x) || !isfinite(pos.y)) return NO;
    MfParticlePool *p = NULL;
    MfRipplePool *r = NULL;
    [self _getParticlesForNode:nodeId autoCreate:YES outParticles:&p outRipples:&r outAttach:NULL];
    if (!p) return NO;
    if (confetti) {
        mf_dom_particles_confetti(p, pos.x, pos.y, 44);
    } else {
        MfOklch ok = { 0.74f, 0.21f, fmodf((float)(_lastTime * 90.0) + 215.0f, 360.0f), 1.0f };
        MfColor4 c = mf_dom_oklch_to_srgb(ok);
        mf_dom_particles_burst(p, pos.x, pos.y, 32, 32.0f, 125.0f, 4.0f, 0.95f, 140.0f, c.r, c.g, c.b);
    }
    [_gfx wake];
    return YES;
}

- (BOOL)spawnRippleAt:(simd_float2)pos forNodeId:(uint32_t)nodeId {
    if (!_dom || nodeId == MF_DOM_INVALID || !isfinite(pos.x) || !isfinite(pos.y)) return NO;
    MfParticlePool *p = NULL;
    MfRipplePool *r = NULL;
    [self _getParticlesForNode:nodeId autoCreate:YES outParticles:&p outRipples:&r outAttach:NULL];
    if (!r) return NO;
    mf_dom_ripples_spawn(r, pos.x, pos.y, 64.0f, 0.65f, 0.22f, 0.74f, 0.97f, 0.92f);
    [_gfx wake];
    return YES;
}

/* =========================================================================
 * Bounded Per-Node Caches (Spectrum, Split-Pane Sync, Virtual Scroll)
 * ========================================================================= */
- (MfDomSpectrumSlot *)_spectrumSlotForNode:(uint32_t)did {
    int empty = -1;
    for (int i = 0; i < MF_DOM_MAX_SPECTRUM_SLOTS; i++) {
        if (_spectrumSlots[i].used && _spectrumSlots[i].nodeId == did) return &_spectrumSlots[i];
        if (!_spectrumSlots[i].used && empty < 0) empty = i;
    }
    int idx = (empty >= 0) ? empty : (int)(did % MF_DOM_MAX_SPECTRUM_SLOTS);
    memset(&_spectrumSlots[idx], 0, sizeof(MfDomSpectrumSlot));
    _spectrumSlots[idx].nodeId = did;
    _spectrumSlots[idx].used = YES;
    return &_spectrumSlots[idx];
}

- (MfDomSplitSyncSlot *)_splitSyncSlotForNode:(uint32_t)did {
    int empty = -1;
    for (int i = 0; i < MF_DOM_MAX_SPLIT_CACHE; i++) {
        if (_splitSyncSlots[i].used && _splitSyncSlots[i].nodeId == did) return &_splitSyncSlots[i];
        if (!_splitSyncSlots[i].used && empty < 0) empty = i;
    }
    int idx = (empty >= 0) ? empty : (int)(did % MF_DOM_MAX_SPLIT_CACHE);
    _splitSyncSlots[idx].nodeId = did;
    _splitSyncSlots[idx].ratio = -1.0f;
    _splitSyncSlots[idx].vertical = NO;
    _splitSyncSlots[idx].used = YES;
    return &_splitSyncSlots[idx];
}

- (MfDomScrollSlot *)_findScrollSlotForNode:(uint32_t)did {
    for (int i = 0; i < MF_DOM_MAX_SCROLL_CACHE; i++) {
        if (_scrollSlots[i].used && _scrollSlots[i].nodeId == did) return &_scrollSlots[i];
    }
    return NULL;
}

- (MfDomScrollSlot *)_scrollSlotForNode:(uint32_t)did {
    int empty = -1;
    int idleCandidate = -1;
    for (int i = 0; i < MF_DOM_MAX_SCROLL_CACHE; i++) {
        if (_scrollSlots[i].used && _scrollSlots[i].nodeId == did) return &_scrollSlots[i];
        if (!_scrollSlots[i].used && empty < 0) empty = i;
        if (_scrollSlots[i].used && idleCandidate < 0 &&
            !_scrollSlots[i].inTouch &&
            fabsf(_scrollSlots[i].physX.vel) < 1.0f &&
            fabsf(_scrollSlots[i].physY.vel) < 1.0f) {
            idleCandidate = i;
        }
    }
    int idx = (empty >= 0) ? empty : ((idleCandidate >= 0) ? idleCandidate : (int)(did % MF_DOM_MAX_SCROLL_CACHE));
    MfDomScrollSlot *sl = &_scrollSlots[idx];
    memset(sl, 0, sizeof(*sl));
    sl->nodeId = did;
    mf_scroll_init(&sl->physX, 0.0f, 0.0f);
    mf_scroll_init(&sl->physY, 0.0f, 0.0f);
    float sx = 0.0f, sy = 0.0f;
    if (_dom && did != MF_DOM_INVALID) {
        mf_dom_get_scroll(_dom, did, &sx, &sy);
    }
    sl->physX.pos = sx;
    sl->physY.pos = sy;
    sl->lastSyncedX = sx;
    sl->lastSyncedY = sy;
    sl->inTouch = NO;
    sl->used = YES;
    return sl;
}

- (BOOL)_scrollBoundsForNode:(uint32_t)did
                     outMaxX:(float *)outMaxX
                     outMaxY:(float *)outMaxY
                     outCanX:(BOOL *)outCanX
                     outCanY:(BOOL *)outCanY
                      outVpW:(float *)outVpW
                      outVpH:(float *)outVpH {
    if (outMaxX) *outMaxX = 0.0f;
    if (outMaxY) *outMaxY = 0.0f;
    if (outCanX) *outCanX = NO;
    if (outCanY) *outCanY = NO;
    if (outVpW)  *outVpW  = 0.0f;
    if (outVpH)  *outVpH  = 0.0f;
    if (!_dom || did == MF_DOM_INVALID) return NO;

    uint32_t cid = mf_dom_css_node_for_dom(_dom, did);
    if (cid == MF_CSS_INVALID) return NO;

    MfDomTag tag = mf_dom_get_tag(_dom, did);
    MfCssLayoutResult lr = mf_dom_get_layout(_dom, did);
    if (!lr.visible) return NO;

    if (tag == MF_TAG_MF_VIRTUAL_LIST) {
        simd_float4 box = mf_dom_box_screen_aabb(lr.world_matrix, lr.padding_box);
        float rowH = mf_dom_clampf(mf_dom_attr_f32(_dom, did, "row-height", 32.0f), 14.0f, 240.0f);
        uint32_t totalCount = mf_dom_attr_u32(_dom, did, "item-count", 100u);
        double maxD = (double)totalCount * (double)rowH - (double)box.w;
        if (outMaxY) *outMaxY = (maxD > 0.0) ? (float)maxD : 0.0f;
        if (outCanY) *outCanY = YES;
        if (outVpW)  *outVpW  = box.z;
        if (outVpH)  *outVpH  = box.w;
        return YES;
    }
    if (tag == MF_TAG_MF_CODE_EDITOR) {
        MfTextBuffer *buf = (MfTextBuffer *)mf_dom_get_node_data(_dom, did, MF_DOM_TOOL_KIND_EDITOR);
        uint32_t lines = buf ? mf_dom_editor_line_count(buf) : 0u;
        float maxY = fmaxf(0.0f, (float)lines * 18.0f + 16.0f - lr.border_box.h);
        if (outMaxY) *outMaxY = maxY;
        if (outCanY) *outCanY = YES;
        if (outVpW)  *outVpW  = lr.border_box.w;
        if (outVpH)  *outVpH  = lr.border_box.h;
        return YES;
    }

    const MfCssStyle *cs = mf_dom_get_computed_style(_dom, did);
    BOOL canY = (tag == MF_TAG_SCROLL) ||
                (cs && (cs->overflow_y == MF_CSS_OVERFLOW_SCROLL || cs->overflow_y == MF_CSS_OVERFLOW_AUTO));
    BOOL canX = (cs && (cs->overflow_x == MF_CSS_OVERFLOW_SCROLL || cs->overflow_x == MF_CSS_OVERFLOW_AUTO));
    if (!canX && !canY) return NO;

    MfCssTree *tree = mf_dom_get_css_tree(_dom);
    float cw = 0.0f, ch = 0.0f;
    if (tree) mf_css_tree_get_content_size(tree, cid, &cw, &ch);
    if (outCanX) *outCanX = canX;
    if (outCanY) *outCanY = canY;
    if (outMaxX) *outMaxX = canX ? fmaxf(0.0f, cw - lr.content_box.w) : 0.0f;
    if (outMaxY) *outMaxY = canY ? fmaxf(0.0f, ch - lr.content_box.h) : 0.0f;
    if (outVpW)  *outVpW  = lr.content_box.w;
    if (outVpH)  *outVpH  = lr.content_box.h;
    return YES;
}

- (BOOL)_stepScrollPhysicsWithDt:(float)dt {
    if (!_dom) return NO;
    float stepDt = mf_dom_clampf(dt, 0.0f, 0.05f);
    BOOL anyAnim = NO;

    for (int i = 0; i < MF_DOM_MAX_SCROLL_CACHE; i++) {
        MfDomScrollSlot *sl = &_scrollSlots[i];
        if (!sl->used) continue;

        float maxX = 0.0f, maxY = 0.0f, vpW = 0.0f, vpH = 0.0f;
        BOOL canX = NO, canY = NO;
        if (![self _scrollBoundsForNode:sl->nodeId outMaxX:&maxX outMaxY:&maxY
                                outCanX:&canX outCanY:&canY outVpW:&vpW outVpH:&vpH]) {
            if (mf_dom_css_node_for_dom(_dom, sl->nodeId) == MF_CSS_INVALID) {
                sl->used = NO;
            }
            continue;
        }

        /* Respect external programmatic mf_dom_set_scroll() calls without fighting */
        float domX = 0.0f, domY = 0.0f;
        mf_dom_get_scroll(_dom, sl->nodeId, &domX, &domY);
        if (!sl->inTouch) {
            if (canX && fabsf(domX - sl->lastSyncedX) > 0.5f &&
                fabsf(sl->physX.vel) < 1.0f && sl->physX.pos >= 0.0f && sl->physX.pos <= sl->physX.max_pos) {
                sl->physX.pos = domX;
                sl->physX.vel = 0.0f;
                sl->lastSyncedX = domX;
            }
            if (canY && fabsf(domY - sl->lastSyncedY) > 0.5f &&
                fabsf(sl->physY.vel) < 1.0f && sl->physY.pos >= 0.0f && sl->physY.pos <= sl->physY.max_pos) {
                sl->physY.pos = domY;
                sl->physY.vel = 0.0f;
                sl->lastSyncedY = domY;
            }
        }

        sl->physX.min_pos = 0.0f;
        sl->physX.max_pos = maxX;
        sl->physY.min_pos = 0.0f;
        sl->physY.max_pos = maxY;

        if (sl->inTouch) continue;

        BOOL activeX = NO, activeY = NO;
        if (stepDt > 1e-6f) {
            if (canX) activeX = mf_scroll_step(&sl->physX, stepDt) ? YES : NO;
            if (canY) activeY = mf_scroll_step(&sl->physY, stepDt) ? YES : NO;
        } else {
            if (canX && (fabsf(sl->physX.vel) >= 1.0f || sl->physX.pos < 0.0f || sl->physX.pos > maxX)) activeX = YES;
            if (canY && (fabsf(sl->physY.vel) >= 1.0f || sl->physY.pos < 0.0f || sl->physY.pos > maxY)) activeY = YES;
        }

        if (activeX || activeY) anyAnim = YES;

        float clampedX = canX ? mf_dom_clampf(sl->physX.pos, 0.0f, maxX) : domX;
        float clampedY = canY ? mf_dom_clampf(sl->physY.pos, 0.0f, maxY) : domY;
        if (fabsf(clampedX - sl->lastSyncedX) > 0.01f || fabsf(clampedY - sl->lastSyncedY) > 0.01f) {
            mf_dom_set_scroll(_dom, sl->nodeId, clampedX, clampedY);
            sl->lastSyncedX = clampedX;
            sl->lastSyncedY = clampedY;
        }
    }
    return anyAnim;
}

/* =========================================================================
 * Pre-Layout Sync Pass & Tag Presence Inventory (Zero Clean-Frame Overhead)
 *   - Seeds lazy <mf-code-editor> buffers & strips duplicate raw node text
 *   - Syncs <mf-split-pane> direction/ratio CSS Grid tracks on change
 *   - Syncs <mf-modal>/<mf-drawer>/<mf-toast>/<mf-palette> `open` visibility
 *   - Records compact tag bitmask + pre-layout IDs so pure HTML/CSS pages do
 *     ZERO extra tree walk in _preLayoutSyncSubtree & _drawInteractiveWidgets
 * ========================================================================= */
static inline BOOL mf_dom_tag_needs_prelayout(MfDomTag tag) {
    return (tag == MF_TAG_MF_CODE_EDITOR ||
            tag == MF_TAG_MF_CANVAS ||
            tag == MF_TAG_MF_SPLIT_PANE ||
            tag == MF_TAG_MF_MODAL ||
            tag == MF_TAG_MF_DRAWER ||
            tag == MF_TAG_MF_TOAST ||
            tag == MF_TAG_MF_PALETTE);
}

- (void)_preLayoutSyncNode:(uint32_t)cur tag:(MfDomTag)tag {
    if (tag == MF_TAG_MF_CODE_EDITOR) {
        if (mf_dom_get_node_data_kind(_dom, cur) == MF_DOM_TOOL_KIND_NONE) {
            (void)[self _ensureEditorForNode:cur];
        }
    } else if (tag == MF_TAG_MF_CANVAS) {
        MfCanvas *cv = (MfCanvas *)mf_dom_get_node_data(_dom, cur, MF_DOM_TOOL_KIND_CANVAS);
        if (cv) [self _syncCanvasAttributes:cur canvas:cv];
    } else if (tag == MF_TAG_MF_SPLIT_PANE) {
        const char *dirAttr = mf_dom_get_attr(_dom, cur, "direction");
        BOOL vertical = (dirAttr && strcasecmp(dirAttr, "vertical") == 0);
        float ratio = mf_dom_clampf(mf_dom_attr_f32(_dom, cur, "ratio", 0.5f), 0.12f, 0.88f);
        MfDomSplitSyncSlot *sl = [self _splitSyncSlotForNode:cur];
        if (sl->ratio < 0.0f || fabsf(sl->ratio - ratio) > 0.0005f || sl->vertical != vertical) {
            char tpl[48];
            snprintf(tpl, sizeof(tpl), "%.3ffr %.3ffr", ratio, 1.0f - ratio);
            if (vertical) {
                mf_dom_set_grid_layout(_dom, cur, "1fr", tpl, 10.0f);
            } else {
                mf_dom_set_grid_layout(_dom, cur, tpl, "1fr", 10.0f);
            }
            sl->ratio = ratio;
            sl->vertical = vertical;
        }
    } else if (tag == MF_TAG_MF_MODAL || tag == MF_TAG_MF_DRAWER ||
               tag == MF_TAG_MF_TOAST || tag == MF_TAG_MF_PALETTE) {
        BOOL isOpen = mf_dom_attr_is_open(_dom, cur);
        const MfCssStyle *inl = mf_dom_get_inline_style(_dom, cur);
        BOOL currentlyHidden = (inl != NULL && inl->visibility == MF_CSS_VIS_HIDDEN);
        if (!isOpen && !currentlyHidden) {
            mf_dom_set_visibility(_dom, cur, false, 0.0f);
        } else if (isOpen && currentlyHidden) {
            mf_dom_set_visibility(_dom, cur, true, 1.0f);
        }
        if (tag == MF_TAG_MF_PALETTE) {
            MfDomPaletteAttach *att = (MfDomPaletteAttach *)mf_dom_get_node_data(_dom, cur, MF_DOM_HOST_KIND_PALETTE);
            if (att) {
                if (isOpen && !att->wasOpen) {
                    att->query[0] = '\0';
                    att->queryLen = 0;
                    att->selectedIndex = 0;
                    att->scrollY = 0.0f;
                    att->wasOpen = YES;
                    mf_dom_focus(_dom, cur);
                } else if (!isOpen && att->wasOpen) {
                    att->wasOpen = NO;
                    if (mf_dom_focused_node(_dom) == cur) {
                        mf_dom_focus(_dom, MF_DOM_INVALID);
                    }
                }
            }
        }
    }
}

- (void)_preLayoutSyncSubtree:(uint32_t)did {
    if (did == MF_DOM_INVALID) return;
    uint32_t stack[MF_DOM_MAX_NODES];
    uint32_t sp = 0;
    stack[sp++] = did;
    uint32_t visited = 0;

    _invTagMask = 0;
    _preLayoutCount = 0;
    _preLayoutOverflow = NO;

    while (sp > 0 && visited < MF_DOM_MAX_NODES) {
        uint32_t cur = stack[--sp];
        visited++;
        MfDomTag tag = mf_dom_get_tag(_dom, cur);

        if (tag >= MF_TAG_MF_SVG && tag <= MF_TAG_MF_PALETTE) {
            _invTagMask |= MF_DOM_INV_MF_TOOLS;
            if (mf_dom_tag_needs_prelayout(tag)) {
                _invTagMask |= MF_DOM_INV_PRELAYOUT;
                if (_preLayoutCount < MF_DOM_MAX_PRELAYOUT_IDS) {
                    _preLayoutIds[_preLayoutCount++] = cur;
                } else {
                    _preLayoutOverflow = YES;
                }
                [self _preLayoutSyncNode:cur tag:tag];
            }
        } else if (tag == MF_TAG_SWITCH || tag == MF_TAG_CHECKBOX ||
                   tag == MF_TAG_SLIDER || tag == MF_TAG_PROGRESS ||
                   tag == MF_TAG_INPUT  || tag == MF_TAG_TEXTAREA) {
            _invTagMask |= MF_DOM_INV_INTERACTIVE;
        } else if (tag == MF_TAG_SCROLL) {
            _invTagMask |= MF_DOM_INV_SCROLL_CHROME;
        }

        uint32_t ch = mf_dom_first_child(_dom, cur);
        uint32_t guard = 0;
        while (ch != MF_DOM_INVALID && guard++ < MF_DOM_MAX_NODES && sp < MF_DOM_MAX_NODES) {
            stack[sp++] = ch;
            ch = mf_dom_next_sibling(_dom, ch);
        }
    }
}

/* =========================================================================
 * Geometry, Clipping & CSS Box Helpers
 * ========================================================================= */
static inline MfCssBoxUniforms mf_dom_simple_box(MfCssMat4 wm, simd_float4 rect,
                                                 simd_float4 fill, float radius, float opacity) {
    simd_float4 z4 = simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f);
    MfCssBoxUniforms b;
    b.world_matrix.columns[0] = simd_make_float4(wm.m[0],  wm.m[1],  wm.m[2],  wm.m[3]);
    b.world_matrix.columns[1] = simd_make_float4(wm.m[4],  wm.m[5],  wm.m[6],  wm.m[7]);
    b.world_matrix.columns[2] = simd_make_float4(wm.m[8],  wm.m[9],  wm.m[10], wm.m[11]);
    b.world_matrix.columns[3] = simd_make_float4(wm.m[12], wm.m[13], wm.m[14], wm.m[15]);
    b.rect          = rect;
    b.radii         = simd_make_float4(radius, radius, radius, radius);
    b.border_widths = z4;
    b.bg_color      = fill;
    b.grad_params   = z4;
    b.shadow_params = simd_make_float4(0.0f, 0.0f, 0.0f, 2.0f);
    b.shadow_offset = simd_make_float4(0.0f, 0.0f, opacity, 2.0f);
    b.clip_params   = z4;
    b.clip_meta     = z4;
    b.rclip_rect    = z4;
    b.rclip_params  = z4;
    b.filter_bias   = z4;
    return b;
}

static inline MfCssMat4 mf_dom_identity_mat4(void) {
    MfCssMat4 m;
    memset(&m, 0, sizeof(m));
    m.m[0] = 1.0f; m.m[5] = 1.0f; m.m[10] = 1.0f; m.m[15] = 1.0f;
    return m;
}

static inline simd_float4 mf_dom_rect_intersect(simd_float4 a, simd_float4 b) {
    float x0 = fmaxf(a.x, b.x);
    float y0 = fmaxf(a.y, b.y);
    float x1 = fminf(a.x + a.z, b.x + b.z);
    float y1 = fminf(a.y + a.w, b.y + b.w);
    if (x1 <= x0 || y1 <= y0) return simd_make_float4(x0, y0, 0.0f, 0.0f);
    return simd_make_float4(x0, y0, x1 - x0, y1 - y0);
}

static simd_float4 mf_dom_box_screen_aabb(MfCssMat4 wm, MfRect box) {
    const float *m = wm.m;
    if (fabsf(m[1]) < 1e-5f && fabsf(m[2]) < 1e-5f && fabsf(m[3]) < 1e-5f &&
        fabsf(m[4]) < 1e-5f && fabsf(m[6]) < 1e-5f && fabsf(m[7]) < 1e-5f &&
        fabsf(m[15] - 1.0f) < 1e-5f) {
        float x0 = m[0] * box.x + m[12];
        float y0 = m[5] * box.y + m[13];
        float x1 = m[0] * (box.x + box.w) + m[12];
        float y1 = m[5] * (box.y + box.h) + m[13];
        float minX = fminf(x0, x1), maxX = fmaxf(x0, x1);
        float minY = fminf(y0, y1), maxY = fmaxf(y0, y1);
        return simd_make_float4(minX, minY, fmaxf(0.0f, maxX - minX), fmaxf(0.0f, maxY - minY));
    }
    float minX = 1e9f, minY = 1e9f, maxX = -1e9f, maxY = -1e9f;
    BOOL any = NO;
    const float cx[4] = { box.x, box.x + box.w, box.x + box.w, box.x };
    const float cy[4] = { box.y, box.y, box.y + box.h, box.y + box.h };
    for (int i = 0; i < 4; i++) {
        float px = 0.0f, py = 0.0f;
        if (mf_css_mat4_project_point(wm, cx[i], cy[i], &px, &py)) {
            if (px < minX) minX = px;
            if (py < minY) minY = py;
            if (px > maxX) maxX = px;
            if (py > maxY) maxY = py;
            any = YES;
        }
    }
    if (!any) return simd_make_float4(0, 0, 0, 0);
    return simd_make_float4(minX, minY, fmaxf(0.0f, maxX - minX), fmaxf(0.0f, maxY - minY));
}

static BOOL mf_dom_ancestor_clip(const MfCssTree *tree, uint32_t cid, simd_float4 *outRect, float *outRad) {
    BOOL hasClip = NO;
    simd_float4 clip = simd_make_float4(0, 0, 0, 0);
    float rad = 0.0f;
    uint32_t anc = mf_css_tree_parent(tree, cid);
    int guard = 0;
    while (anc != MF_CSS_INVALID && guard++ < 64) {
        const MfCssStyle *ast = mf_css_tree_get_computed_style(tree, anc);
        if (ast && (ast->overflow_x != MF_CSS_OVERFLOW_VISIBLE ||
                    ast->overflow_y != MF_CSS_OVERFLOW_VISIBLE)) {
            MfCssLayoutResult alr = mf_css_tree_get_layout(tree, anc);
            simd_float4 aRect = mf_dom_box_screen_aabb(alr.world_matrix, alr.padding_box);
            if (!hasClip) {
                clip = aRect;
                rad = fmaxf(fmaxf(alr.resolved_radius[0], alr.resolved_radius[1]),
                            fmaxf(alr.resolved_radius[2], alr.resolved_radius[3]));
                hasClip = YES;
            } else {
                clip = mf_dom_rect_intersect(clip, aRect);
                rad = 0.0f;
            }
        }
        anc = mf_css_tree_parent(tree, anc);
    }
    if (outRect) *outRect = clip;
    if (outRad) *outRad = rad;
    return hasClip;
}

static BOOL mf_dom_split_divider_rect(const MfDom *dom, uint32_t did, MfRect *outDiv, BOOL *outVert) {
    MfCssLayoutResult lr = mf_dom_get_layout(dom, did);
    if (!lr.visible || lr.content_box.w <= 4.0f || lr.content_box.h <= 4.0f) return NO;
    const char *dirAttr = mf_dom_get_attr(dom, did, "direction");
    BOOL vert = (dirAttr && strcasecmp(dirAttr, "vertical") == 0);
    if (outVert) *outVert = vert;

    uint32_t c0 = mf_dom_first_child(dom, did);
    uint32_t c1 = (c0 != MF_DOM_INVALID) ? mf_dom_next_sibling(dom, c0) : MF_DOM_INVALID;
    if (c0 != MF_DOM_INVALID && c1 != MF_DOM_INVALID) {
        MfCssLayoutResult l0 = mf_dom_get_layout(dom, c0);
        MfCssLayoutResult l1 = mf_dom_get_layout(dom, c1);
        if (l0.visible && l1.visible) {
            if (!vert) {
                float x0 = l0.border_box.x + l0.border_box.w;
                float x1 = l1.border_box.x;
                float mid = (x0 + x1) * 0.5f;
                float gap = fmaxf(6.0f, x1 - x0);
                if (outDiv) *outDiv = (MfRect){ mid - gap * 0.5f, lr.content_box.y, gap, lr.content_box.h };
                return YES;
            } else {
                float y0 = l0.border_box.y + l0.border_box.h;
                float y1 = l1.border_box.y;
                float mid = (y0 + y1) * 0.5f;
                float gap = fmaxf(6.0f, y1 - y0);
                if (outDiv) *outDiv = (MfRect){ lr.content_box.x, mid - gap * 0.5f, lr.content_box.w, gap };
                return YES;
            }
        }
    }
    float ratio = mf_dom_clampf(mf_dom_attr_f32(dom, did, "ratio", 0.5f), 0.12f, 0.88f);
    if (!vert) {
        float mid = lr.content_box.x + lr.content_box.w * ratio;
        if (outDiv) *outDiv = (MfRect){ mid - 5.0f, lr.content_box.y, 10.0f, lr.content_box.h };
    } else {
        float mid = lr.content_box.y + lr.content_box.h * ratio;
        if (outDiv) *outDiv = (MfRect){ lr.content_box.x, mid - 5.0f, lr.content_box.w, 10.0f };
    }
    return YES;
}

/* =========================================================================
 * Native `<mf-*>` GPU Element Renderers (All 18 Tags)
 *   Rendered in Overlay Layer (above CSS container backgrounds, preserving
 *   strict SDF -> Vector -> Lines -> Particles -> Crisp Text ordering!).
 * ========================================================================= */
- (void)_renderSvgSubpaths:(const MfSvgPathResult *)pr
                   viewBox:(simd_float4)vb
                      rect:(simd_float4)r
                      fill:(simd_float4)fill
                    stroke:(simd_float4)stroke
               strokeWidth:(float)strokeW
               scaleStroke:(BOOL)scaleStroke
            autoStrokeOpen:(BOOL)autoStrokeOpen {
    MfDomVectorScratch *vs = _vecScratch;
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

    uint32_t totalV = pr->vertex_count < MF_DOM_SVG_MAX_PTS ? pr->vertex_count : MF_DOM_SVG_MAX_PTS;
    for (uint32_t i = 0; i < totalV; i++) {
        vs->svgPts[i].x = ox + vs->svgPts[i].x * scale;
        vs->svgPts[i].y = oy + vs->svgPts[i].y * scale;
    }

    float effStrokeW = scaleStroke ? (strokeW * scale) : strokeW;
    uint32_t spCount = pr->subpath_count < MF_DOM_SVG_MAX_SUBPATHS ? pr->subpath_count : MF_DOM_SVG_MAX_SUBPATHS;

    for (uint32_t s = 0; s < spCount; s++) {
        MfSvgSubpath sp = vs->svgSubpaths[s];
        if (sp.vertex_offset >= totalV || sp.vertex_count == 0u) continue;
        uint32_t scnt = sp.vertex_count;
        if (sp.vertex_offset + scnt > totalV) scnt = totalV - sp.vertex_offset;
        const MfSvgPoint *spts = vs->svgPts + sp.vertex_offset;

        if (fill.w > 0.001f && sp.closed && scnt >= 3u) {
            uint32_t triIdxN = mf_dom_svg_triangulate(spts, scnt, vs->vecIndices, MF_DOM_VEC_MAX_INDICES);
            if (triIdxN >= 3u) {
                uint32_t vc = scnt < MF_DOM_VEC_MAX_VERTS ? scnt : MF_DOM_VEC_MAX_VERTS;
                for (uint32_t i = 0; i < vc; i++) {
                    vs->vecVerts[i] = mf_vec_vertex(simd_make_float2(spts[i].x, spts[i].y), fill, 1.0f);
                }
                [_gfx drawOverlayTriangles:vs->vecVerts vertexCount:vc indices:vs->vecIndices indexCount:triIdxN];
            }
            if (fill.w >= 0.98f && (stroke.w <= 0.001f || effStrokeW <= 0.0f) && fmaxf(r.z, r.w) > 30.0f) {
                MfSvgStrokeResult fr = mf_dom_svg_tessellate(
                    spts, scnt, true, 0.45f,
                    MF_SVG_JOIN_BEVEL, MF_SVG_CAP_BUTT, 4.0f, 0.7f,
                    vs->svgStrokeVerts, MF_DOM_SVG_MAX_STROKE_VTX,
                    vs->vecIndices, MF_DOM_VEC_MAX_INDICES);
                if (fr.vertex_count > 0u && fr.index_count >= 3u) {
                    uint32_t vc = fr.vertex_count < MF_DOM_VEC_MAX_VERTS ? fr.vertex_count : MF_DOM_VEC_MAX_VERTS;
                    for (uint32_t i = 0; i < vc; i++) {
                        vs->vecVerts[i] = mf_vec_vertex(simd_make_float2(vs->svgStrokeVerts[i].x, vs->svgStrokeVerts[i].y),
                                                        fill, vs->svgStrokeVerts[i].aa);
                    }
                    [_gfx drawOverlayTriangles:vs->vecVerts vertexCount:vc indices:vs->vecIndices indexCount:fr.index_count];
                }
            }
        }

        simd_float4 stCol = stroke;
        float stW = effStrokeW;
        if (autoStrokeOpen && !sp.closed && (stCol.w <= 0.001f || stW <= 0.0f) && fill.w > 0.001f) {
            stCol = fill;
            stW = fmaxf(1.4f, fminf(r.z, r.w) * 0.085f);
        }
        if (stCol.w > 0.001f && stW > 0.0f && scnt >= 2u) {
            uint32_t joinMode = (fmaxf(r.z, r.w) <= 36.0f) ? MF_SVG_JOIN_BEVEL : MF_SVG_JOIN_ROUND;
            MfSvgStrokeResult sr = mf_dom_svg_tessellate(
                spts, scnt, sp.closed, stW,
                joinMode, MF_SVG_CAP_ROUND, 4.0f, 0.75f,
                vs->svgStrokeVerts, MF_DOM_SVG_MAX_STROKE_VTX,
                vs->vecIndices, MF_DOM_VEC_MAX_INDICES);
            if (sr.vertex_count > 0u && sr.index_count >= 3u) {
                uint32_t vc = sr.vertex_count < MF_DOM_VEC_MAX_VERTS ? sr.vertex_count : MF_DOM_VEC_MAX_VERTS;
                for (uint32_t i = 0; i < vc; i++) {
                    vs->vecVerts[i] = mf_vec_vertex(simd_make_float2(vs->svgStrokeVerts[i].x, vs->svgStrokeVerts[i].y),
                                                    stCol, vs->svgStrokeVerts[i].aa);
                }
                [_gfx drawOverlayTriangles:vs->vecVerts vertexCount:vc indices:vs->vecIndices indexCount:sr.index_count];
            }
        }
    }
}

/* 1. <mf-svg> */
- (void)_drawMfSvg:(uint32_t)did rect:(simd_float4)r style:(const MfCssStyle *)st opacity:(float)op {
    if (r.z < 2.0f || r.w < 2.0f) return;
    MfDomVectorScratch *vs = [self _ensureVecScratch];
    if (!vs) return;

    /* Attached MfSvgDoc takes precedence if explicitly set via mf_dom_set_node_data */
    const MfSvgDoc *doc = (const MfSvgDoc *)mf_dom_get_node_data(_dom, did, MF_DOM_TOOL_KIND_SVG);
    if (doc) {
        simd_float4 vb = (doc->has_viewbox && doc->viewbox_w > 0.0f && doc->viewbox_h > 0.0f)
            ? simd_make_float4(doc->viewbox_x, doc->viewbox_y, doc->viewbox_w, doc->viewbox_h)
            : simd_make_float4(0.0f, 0.0f, doc->width > 0.0f ? doc->width : 100.0f, doc->height > 0.0f ? doc->height : 100.0f);
        float scale = fminf(r.z / vb.z, r.w / vb.w);
        float tol = fmaxf(0.05f, 0.35f / fmaxf(0.15f, scale));
        uint32_t nShapes = doc->shape_count < MF_SVG_MAX_SHAPES ? doc->shape_count : MF_SVG_MAX_SHAPES;
        for (uint32_t i = 0; i < nShapes; i++) {
            const MfSvgShape *sh = &doc->shapes[i];
            float sop = isfinite(sh->opacity) ? mf_dom_clampf(sh->opacity, 0.0f, 1.0f) * op : op;
            if (sop <= 0.001f) continue;
            simd_float4 fill = sh->has_fill ? mf_dom_c4_to_f4(sh->fill) : simd_make_float4(0);
            simd_float4 stroke = sh->has_stroke ? mf_dom_c4_to_f4(sh->stroke) : simd_make_float4(0);
            fill.w *= sop; stroke.w *= sop;
            if (fill.w <= 0.001f && stroke.w <= 0.001f) continue;
            MfSvgPathResult pr = mf_dom_svg_shape_flatten(doc, i, tol,
                                                          vs->svgPts, MF_DOM_SVG_MAX_PTS,
                                                          vs->svgSubpaths, MF_DOM_SVG_MAX_SUBPATHS);
            [self _renderSvgSubpaths:&pr viewBox:vb rect:r
                                fill:fill stroke:stroke strokeWidth:fmaxf(0.0f, sh->stroke_width)
                         scaleStroke:YES autoStrokeOpen:NO];
        }
        return;
    }

    const char *pathD = mf_dom_get_attr(_dom, did, "path");
    if (!pathD || !*pathD) pathD = mf_dom_get_attr(_dom, did, "d");
    BOOL isIcon = NO;
    if (!pathD || !*pathD) {
        const char *iconName = mf_dom_get_attr(_dom, did, "icon");
        if (iconName && *iconName) {
            int32_t iconId = mf_dom_svg_icon_id(iconName);
            if (iconId >= 0) {
                pathD = mf_dom_svg_builtin_icon((uint32_t)iconId);
                isIcon = YES;
            }
        }
    }
    if (!pathD || !*pathD) return;

    simd_float4 vb = isIcon ? simd_make_float4(0.0f, 0.0f, 24.0f, 24.0f) : simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f);
    const char *vbAttr = mf_dom_get_attr(_dom, did, "viewbox");
    if (!vbAttr) vbAttr = mf_dom_get_attr(_dom, did, "viewBox");
    if (vbAttr && *vbAttr) {
        float vals[4] = { 0, 0, 24, 24 };
        if (mf_dom_parse_csv_floats(vbAttr, vals, 4u) == 4u && vals[2] > 0.0f && vals[3] > 0.0f) {
            vb = simd_make_float4(vals[0], vals[1], vals[2], vals[3]);
        }
    }

    simd_float4 baseCol = st ? mf_dom_css_color_to_f4(st->typo.color, op)
                             : (_darkMode ? mf_rgba(0xF8FAFC, op) : mf_rgba(0x0F172A, op));
    if (baseCol.w <= 0.001f) baseCol = _darkMode ? mf_rgba(0xF8FAFC, op) : mf_rgba(0x0F172A, op);

    const char *fillAttr = mf_dom_get_attr(_dom, did, "fill");
    const char *strokeAttr = mf_dom_get_attr(_dom, did, "stroke");
    float strokeW = mf_dom_attr_f32(_dom, did, "stroke-width", 0.0f);

    simd_float4 fillCol = baseCol;
    simd_float4 strokeCol = simd_make_float4(0);
    if (fillAttr) {
        if (strcasecmp(fillAttr, "none") == 0) fillCol = simd_make_float4(0);
        else if (mf_dom_parse_hex_color(fillAttr, &fillCol)) fillCol.w *= op;
    }
    if (strokeAttr && strcasecmp(strokeAttr, "none") != 0) {
        if (mf_dom_parse_hex_color(strokeAttr, &strokeCol)) strokeCol.w *= op;
        else strokeCol = baseCol;
        if (strokeW <= 0.0f) strokeW = 1.8f;
    } else if (strokeW > 0.0f) {
        strokeCol = baseCol;
        if (!fillAttr) fillCol = simd_make_float4(0);
    }

    float scale = (vb.z > 0.0f && vb.w > 0.0f) ? fminf(r.z / vb.z, r.w / vb.w) : 1.0f;
    float baseTol = (fmaxf(r.z, r.w) <= 36.0f) ? 0.55f : 0.30f;
    float tol = fmaxf(0.10f, baseTol / fmaxf(0.20f, scale));
    MfSvgPathResult pr = mf_dom_svg_parse_path(pathD, strlen(pathD), tol,
                                               vs->svgPts, MF_DOM_SVG_MAX_PTS,
                                               vs->svgSubpaths, MF_DOM_SVG_MAX_SUBPATHS);
    [self _renderSvgSubpaths:&pr viewBox:vb rect:r
                        fill:fillCol stroke:strokeCol strokeWidth:strokeW
                 scaleStroke:NO autoStrokeOpen:(strokeW <= 0.0f)];
}

/* 2. <mf-color-wheel> */
- (void)_drawMfColorWheel:(uint32_t)did rect:(simd_float4)r opacity:(float)op {
    float side = fminf(r.z, r.w);
    if (side < 16.0f) return;
    simd_float4 sq = simd_make_float4(r.x + (r.z - side) * 0.5f, r.y + (r.w - side) * 0.5f, side, side);

    float L = mf_dom_clampf(mf_dom_attr_f32(_dom, did, "lightness", 0.72f), 0.25f, 0.92f);
    float C = mf_dom_clampf(mf_dom_attr_f32(_dom, did, "chroma", 0.22f), 0.04f, 0.30f);
    float style = mf_dom_attr_f32(_dom, did, "wheel-style",
                                  mf_dom_attr_f32(_dom, did, "mode",
                                                  mf_dom_attr_f32(_dom, did, "style", 0.0f)));
    float hue = mf_dom_attr_f32(_dom, did, "hue", 255.0f);
    float valF = mf_dom_get_value_f32(_dom, did);
    if (isfinite(valF) && (valF > 0.001f || mf_dom_get_attr(_dom, did, "hue") == NULL)) {
        if (mf_dom_get_attr(_dom, did, "hue") == NULL) hue = valF;
    }
    hue = fmodf(fmodf(hue, 360.0f) + 360.0f, 360.0f);

    [_gfx drawOklchWheel:sq lightness:L maxChroma:C selectedHue:hue style:style
                    clip:mf_no_clip() overlay:YES];

    /* Crisp selection handle ring */
    float cx = sq.x + side * 0.5f;
    float cy = sq.y + side * 0.5f;
    float maxR = side * 0.5f - 2.0f;
    float normR = (style < 0.5f)
        ? mf_dom_clampf((C - 0.04f) / 0.20f, 0.18f, 0.92f)
        : 0.84f;
    float rad = hue * ((float)M_PI / 180.0f);
    float hx = cx + cosf(rad) * (maxR * normR);
    float hy = cy + sinf(rad) * (maxR * normR);
    MfColor4 pickC = mf_dom_oklch_to_srgb((MfOklch){ L, C, hue, 1.0f });
    [_gfx drawRoundedRect:simd_make_float4(hx - 6.5f, hy - 6.5f, 13.0f, 13.0f)
                     fill:simd_make_float4(pickC.r, pickC.g, pickC.b, op)
                   border:mf_rgba(0xFFFFFF, op)
                   radius:6.5f borderWidth:2.2f clip:mf_no_clip() overlay:YES];
}

/* 3. <mf-canvas> */
- (void)_drawMfCanvas:(uint32_t)did rect:(simd_float4)r radius:(float)rad opacity:(float)op {
    if (r.z < 12.0f || r.w < 12.0f) return;
    MfCanvas *cv = [self _ensureCanvasForNode:did];
    if (!cv) return;
    MfDomVectorScratch *vs = [self _ensureVecScratch];
    if (!vs) return;

    const char *gridAttr = mf_dom_get_attr(_dom, did, "grid");
    BOOL showGrid = (!gridAttr || strcasecmp(gridAttr, "false") != 0);

    [_gfx pushRoundedClipRect:r radius:rad];
    if (showGrid) {
        MfCanvasCamera cam = mf_canvas_get_camera(cv);
        float zoom = mf_dom_clampf(cam.zoom, MF_CANVAS_MIN_ZOOM, MF_CANVAS_MAX_ZOOM);
        float sp = 22.0f * zoom;
        while (sp < 14.0f) sp *= 2.0f;
        while (sp > 52.0f) sp *= 0.5f;
        float maj = sp * 4.0f;
        float offX = fmodf(cam.pan_x * zoom - r.z * 0.5f, maj);
        float offY = fmodf(cam.pan_y * zoom - r.w * 0.5f, maj);
        if (!isfinite(offX)) offX = 0.0f;
        if (!isfinite(offY)) offY = 0.0f;
        MfRectStyle gs = {
            .fill = _darkMode ? mf_rgba(0x0B1222, 0.92f * op) : mf_rgba(0xF8FAFC, 0.95f * op),
            .secondary = _darkMode ? mf_rgba(0x38BDF8, 0.20f * op) : mf_rgba(0x0F172A, 0.14f * op),
            .border = simd_make_float4(0),
            .radius = rad, .border_width = 0.0f, .softness = 0.85f,
            .mode = MF_SDF_BLUEPRINT_GRID,
            .extra = simd_make_float4(sp, offX, offY, 0.0f)
        };
        [_gfx drawRect:r style:gs clip:mf_no_clip() overlay:YES];
    }

    uint32_t vCount = 0u, iCount = 0u, culled = 0u;
    if (mf_dom_canvas_tessellate_visible(cv, r.x, r.y, r.z, r.w,
                                         vs->canvasVerts, 4096u,
                                         vs->canvasIndices, 8192u,
                                         &vCount, &iCount, &culled)) {
        if (vCount > 0u && iCount >= 3u) {
            [_gfx drawOverlayTriangles:(const MfVecVertex *)vs->canvasVerts
                           vertexCount:vCount
                               indices:vs->canvasIndices
                            indexCount:iCount];
        }
    }

    MfCanvasCamera cam = mf_canvas_get_camera(cv);
    if (fabsf(cam.zoom - 1.0f) > 0.02f || mf_dom_canvas_stroke_count(cv) > 0u) {
        char hud[48];
        snprintf(hud, sizeof(hud), "%u strokes · %.0f%%",
                 mf_dom_canvas_stroke_count(cv), cam.zoom * 100.0f);
        [_gfx drawText:hud x:(r.x + r.z - 8.0f) y:(r.y + r.w - 11.0f) align:MF_ALIGN_RIGHT
                  font:MF_FONT_MONO size:9.5f bold:YES
                 color:(_darkMode ? mf_rgba(0x94A3B8, op) : mf_rgba(0x475569, op))
                 alpha:0.9f clip:mf_no_clip() overlay:YES];
    }
    [_gfx popRoundedClipRect];
}

/* 4. <mf-chart> */
- (void)_drawChartLine:(simd_float4)plotR
                series:(const MfDomChartSeriesCopy *)series
           seriesCount:(uint32_t)seriesCount
               opacity:(float)op {
    MfDomVectorScratch *vs = [self _ensureVecScratch];
    if (!vs || !series || seriesCount == 0u || plotR.z < 16.0f || plotR.w < 16.0f) return;

    float yMin = INFINITY, yMax = -INFINITY;
    uint32_t maxCount = 0u;
    for (uint32_t s = 0; s < seriesCount; s++) {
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
    if (!isfinite(yMin) || !isfinite(yMax) || maxCount < 2u) return;

    float yAxisW = (plotR.z >= 140.0f) ? 34.0f : 0.0f;
    float px = plotR.x + yAxisW;
    float py = plotR.y + 4.0f;
    float pw = fmaxf(12.0f, plotR.z - yAxisW - 4.0f);
    float ph = fmaxf(12.0f, plotR.w - 8.0f);

    uint32_t wantTicks = (ph >= 90.0f) ? 4u : ((ph >= 48.0f) ? 3u : 2u);
    MfNiceTicks ticks = mf_dom_chart_nice_ticks(yMin, yMax, wantTicks);
    float lo = ticks.valid ? ticks.nice_min : yMin;
    float hi = ticks.valid ? ticks.nice_max : yMax;
    float ySpan = fmaxf(1e-5f, hi - lo);

    simd_float4 gridCol = _darkMode ? simd_make_float4(1, 1, 1, 0.10f * op) : simd_make_float4(0, 0, 0, 0.10f * op);
    simd_float4 lblCol  = _darkMode ? mf_rgba(0x94A3B8, op) : mf_rgba(0x475569, op);

    uint32_t tCnt = ticks.valid ? ticks.tick_count : 0u;
    for (uint32_t ti = 0; ti < tCnt; ti++) {
        float tv = ticks.ticks[ti];
        float normY = (tv - lo) / ySpan;
        if (normY < -0.02f || normY > 1.02f) continue;
        float gy = py + ph - normY * ph;
        [_gfx drawLineFrom:simd_make_float2(px, gy) to:simd_make_float2(px + pw, gy)
                     color:gridCol thickness:1.0f dashed:3.0f flowSpeed:0.0f overlay:YES];
        if (yAxisW > 1.0f) {
            char tbuf[20];
            mf_dom_format_num(tv, tbuf, sizeof(tbuf));
            [_gfx drawText:tbuf x:(px - 5.0f) y:gy align:MF_ALIGN_RIGHT
                      font:MF_FONT_MONO size:9.0f bold:NO color:lblCol
                     alpha:0.9f clip:mf_no_clip() overlay:YES];
        }
    }

    uint32_t targetPts = (uint32_t)fminf((float)MF_DOM_CHART_MAX_PTS, fmaxf(24.0f, pw * 0.7f));
    for (uint32_t s = 0; s < seriesCount; s++) {
        if (!series[s].values || series[s].count < 2u) continue;
        simd_float4 col = series[s].color;
        col.w *= op;
        uint32_t n = mf_dom_chart_lttb(NULL, series[s].values, series[s].count, targetPts, vs->chartPts);
        if (n < 2u) continue;
        if (n > MF_DOM_CHART_MAX_PTS) n = MF_DOM_CHART_MAX_PTS;
        float xDen = fmaxf(1.0f, (float)(series[s].count - 1u));
        for (uint32_t i = 0; i < n; i++) {
            float sx = px + (vs->chartPts[i].x / xDen) * pw;
            float sy = py + ph - ((vs->chartPts[i].y - lo) / ySpan) * ph;
            vs->chartScreenPts[i] = simd_make_float2(sx, sy);
        }

        if (series[s].fill_area && n * 2u <= MF_DOM_VEC_MAX_VERTS && (n - 1u) * 6u <= MF_DOM_VEC_MAX_INDICES) {
            simd_float4 topC = simd_make_float4(col.x, col.y, col.z, (_darkMode ? 0.26f : 0.18f) * op);
            simd_float4 botC = simd_make_float4(col.x, col.y, col.z, 0.01f * op);
            float baseY = py + ph;
            for (uint32_t i = 0; i < n; i++) {
                vs->vecVerts[i * 2u]      = mf_vec_vertex(vs->chartScreenPts[i], topC, 1.0f);
                vs->vecVerts[i * 2u + 1u] = mf_vec_vertex(simd_make_float2(vs->chartScreenPts[i].x, baseY), botC, 1.0f);
            }
            uint32_t idxN = 0u;
            for (uint32_t i = 0; i + 1u < n; i++) {
                uint32_t a = i * 2u, b = a + 1u, c = a + 2u, d = a + 3u;
                vs->vecIndices[idxN++] = a; vs->vecIndices[idxN++] = b; vs->vecIndices[idxN++] = c;
                vs->vecIndices[idxN++] = c; vs->vecIndices[idxN++] = b; vs->vecIndices[idxN++] = d;
            }
            [_gfx drawOverlayTriangles:vs->vecVerts vertexCount:(n * 2u) indices:vs->vecIndices indexCount:idxN];
        }

        for (uint32_t i = 0; i + 1u < n; i++) {
            [_gfx drawLineFrom:vs->chartScreenPts[i] to:vs->chartScreenPts[i + 1u]
                         color:col thickness:2.2f dashed:0.0f flowSpeed:0.0f overlay:YES];
        }
        /* Terminal data marker */
        simd_float2 last = vs->chartScreenPts[n - 1u];
        [_gfx drawRoundedRect:simd_make_float4(last.x - 3.5f, last.y - 3.5f, 7.0f, 7.0f)
                         fill:col border:mf_rgba(0xFFFFFF, op) radius:3.5f borderWidth:1.4f
                         clip:mf_no_clip() overlay:YES];
    }
}

- (void)_drawChartSparkline:(simd_float4)r
                     values:(const float *)vals
                      count:(uint32_t)count
                      color:(simd_float4)col
                   fillArea:(BOOL)fillArea
                    opacity:(float)op {
    MfDomVectorScratch *vs = [self _ensureVecScratch];
    if (!vs || !vals || count < 2u || r.z < 10.0f || r.w < 10.0f) return;

    float vmin = INFINITY, vmax = -INFINITY;
    for (uint32_t i = 0; i < count; i++) {
        if (!isfinite(vals[i])) continue;
        if (vals[i] < vmin) vmin = vals[i];
        if (vals[i] > vmax) vmax = vals[i];
    }
    if (!isfinite(vmin) || !isfinite(vmax)) return;
    float span = fmaxf(1e-3f, vmax - vmin);
    float padY = 4.0f;
    float plotH = fmaxf(6.0f, r.w - padY * 2.0f);
    uint32_t n = mf_dom_chart_lttb(NULL, vals, count, (count < MF_DOM_CHART_MAX_PTS ? count : MF_DOM_CHART_MAX_PTS), vs->chartPts);
    if (n < 2u) return;

    simd_float4 guideCol = _darkMode ? simd_make_float4(1, 1, 1, 0.08f * op) : simd_make_float4(0, 0, 0, 0.08f * op);
    for (int g = 0; g < 3; g++) {
        float gy = r.y + padY + plotH * ((float)g * 0.5f);
        [_gfx drawLineFrom:simd_make_float2(r.x, gy) to:simd_make_float2(r.x + r.z, gy)
                     color:guideCol thickness:1.0f dashed:4.0f flowSpeed:0.0f overlay:YES];
    }

    float xDen = fmaxf(1.0f, (float)(count - 1u));
    for (uint32_t i = 0; i < n; i++) {
        float sx = r.x + (vs->chartPts[i].x / xDen) * r.z;
        float sy = r.y + padY + plotH - ((vs->chartPts[i].y - vmin) / span) * plotH;
        vs->chartScreenPts[i] = simd_make_float2(sx, sy);
    }

    col.w *= op;
    if (fillArea && n * 2u <= MF_DOM_VEC_MAX_VERTS && (n - 1u) * 6u <= MF_DOM_VEC_MAX_INDICES) {
        simd_float4 topC = simd_make_float4(col.x, col.y, col.z, (_darkMode ? 0.28f : 0.20f) * op);
        simd_float4 botC = simd_make_float4(col.x, col.y, col.z, 0.01f * op);
        float baseY = r.y + padY + plotH;
        for (uint32_t i = 0; i < n; i++) {
            vs->vecVerts[i * 2u]      = mf_vec_vertex(vs->chartScreenPts[i], topC, 1.0f);
            vs->vecVerts[i * 2u + 1u] = mf_vec_vertex(simd_make_float2(vs->chartScreenPts[i].x, baseY), botC, 1.0f);
        }
        uint32_t idxN = 0u;
        for (uint32_t i = 0; i + 1u < n; i++) {
            uint32_t a = i * 2u, b = a + 1u, c = a + 2u, d = a + 3u;
            vs->vecIndices[idxN++] = a; vs->vecIndices[idxN++] = b; vs->vecIndices[idxN++] = c;
            vs->vecIndices[idxN++] = c; vs->vecIndices[idxN++] = b; vs->vecIndices[idxN++] = d;
        }
        [_gfx drawOverlayTriangles:vs->vecVerts vertexCount:(n * 2u) indices:vs->vecIndices indexCount:idxN];
    }

    for (uint32_t i = 0; i + 1u < n; i++) {
        [_gfx drawLineFrom:vs->chartScreenPts[i] to:vs->chartScreenPts[i + 1u]
                     color:col thickness:2.3f dashed:0.0f flowSpeed:0.0f overlay:YES];
    }
    simd_float2 last = vs->chartScreenPts[n - 1u];
    [_gfx drawRoundedRect:simd_make_float4(last.x - 4.0f, last.y - 4.0f, 8.0f, 8.0f)
                     fill:col border:mf_rgba(0xFFFFFF, op) radius:4.0f borderWidth:1.5f
                     clip:mf_no_clip() overlay:YES];
}

- (void)_drawChartBars:(simd_float4)r
                values:(const float *)vals
                labels:(char *const *)labels
                 count:(uint32_t)count
                 color:(simd_float4)col
               opacity:(float)op {
    if (!vals || count == 0u || r.z < 12.0f || r.w < 12.0f) return;
    float vmax = 1e-3f;
    for (uint32_t i = 0; i < count; i++) {
        if (isfinite(vals[i]) && vals[i] > vmax) vmax = vals[i];
    }
    BOOL hasLabels = (labels != NULL && r.w >= 44.0f);
    float chartH = fmaxf(8.0f, hasLabels ? (r.w - 18.0f) : r.w);
    float gap = (count > 12u) ? 3.0f : 6.0f;
    float bw = fmaxf(3.0f, (r.z - gap * (float)(count - 1u)) / (float)count);
    simd_float4 lblCol = _darkMode ? mf_rgba(0x94A3B8, op) : mf_rgba(0x475569, op);

    for (uint32_t i = 0; i < count; i++) {
        float vi = (isfinite(vals[i]) && vals[i] > 0.0f) ? vals[i] : 0.0f;
        float bx = r.x + (float)i * (bw + gap);
        float bh = fmaxf(3.0f, (vi / vmax) * chartH);
        float by = r.y + chartH - bh;
        simd_float4 topC = simd_make_float4(col.x, col.y, col.z, col.w * op);
        simd_float4 botC = simd_make_float4(col.x * 0.68f, col.y * 0.68f, col.z * 0.68f, 0.85f * op);
        MfRectStyle bs = {
            .fill = topC, .secondary = botC, .border = simd_make_float4(0),
            .radius = fminf(5.0f, bw * 0.35f), .border_width = 0.0f, .softness = 0.75f,
            .mode = MF_MAT_GRADIENT_V, .extra = simd_make_float4(0)
        };
        [_gfx drawRect:simd_make_float4(bx, by, bw, bh) style:bs clip:mf_no_clip() overlay:YES];
        if (hasLabels && labels[i] && labels[i][0]) {
            [_gfx drawText:labels[i] x:(bx + bw * 0.5f) y:(r.y + r.w - 7.0f) align:MF_ALIGN_CENTER
                      font:MF_FONT_MONO size:9.0f bold:NO color:lblCol
                     alpha:0.9f clip:mf_no_clip() overlay:YES];
        }
    }
}

- (void)_drawChartCandles:(simd_float4)r candles:(const MfOhlcBar *)candles count:(uint32_t)count opacity:(float)op {
    if (!candles || count == 0u || r.z < 16.0f || r.w < 16.0f) return;
    MfOhlcBounds b = mf_dom_chart_ohlc_bounds(candles, count);
    if (!b.valid) return;

    float yAxisW = (r.z >= 140.0f) ? 38.0f : 0.0f;
    float px = r.x + yAxisW;
    float py = r.y + 4.0f;
    float pw = fmaxf(12.0f, r.z - yAxisW - 4.0f);
    float ph = fmaxf(16.0f, r.w - 8.0f);
    BOOL hasVol = (b.max_volume > 0.0f && ph >= 56.0f);
    float volH = hasVol ? (ph * 0.20f) : 0.0f;
    float priceH = hasVol ? (ph - volH - 4.0f) : ph;

    MfNiceTicks ticks = mf_dom_chart_nice_ticks(b.min_price, b.max_price, 4u);
    float lo = ticks.valid ? ticks.nice_min : b.min_price;
    float hi = ticks.valid ? ticks.nice_max : b.max_price;
    float pSpan = fmaxf(1e-5f, hi - lo);
    simd_float4 gridCol = _darkMode ? simd_make_float4(1, 1, 1, 0.10f * op) : simd_make_float4(0, 0, 0, 0.10f * op);
    simd_float4 lblCol  = _darkMode ? mf_rgba(0x94A3B8, op) : mf_rgba(0x475569, op);

    for (uint32_t ti = 0; ti < (ticks.valid ? ticks.tick_count : 0u); ti++) {
        float tv = ticks.ticks[ti];
        float ny = (tv - lo) / pSpan;
        if (ny < -0.02f || ny > 1.02f) continue;
        float gy = py + priceH - ny * priceH;
        [_gfx drawLineFrom:simd_make_float2(px, gy) to:simd_make_float2(px + pw, gy)
                     color:gridCol thickness:1.0f dashed:3.0f flowSpeed:0.0f overlay:YES];
        if (yAxisW > 1.0f) {
            char pbuf[20];
            mf_dom_format_num(tv, pbuf, sizeof(pbuf));
            [_gfx drawText:pbuf x:(px - 5.0f) y:gy align:MF_ALIGN_RIGHT
                      font:MF_FONT_MONO size:9.0f bold:NO color:lblCol
                     alpha:0.9f clip:mf_no_clip() overlay:YES];
        }
    }

    float slotW = pw / (float)count;
    float bodyW = fmaxf(2.0f, fminf(14.0f, slotW * 0.64f));
    simd_float4 bullCol = mf_rgba(0x10B981, op);
    simd_float4 bearCol = mf_rgba(0xF43F5E, op);

    for (uint32_t i = 0; i < count; i++) {
        const MfOhlcBar *c = &candles[i];
        if (!isfinite(c->open) || !isfinite(c->high) || !isfinite(c->low) || !isfinite(c->close)) continue;
        simd_float4 col = (c->close >= c->open) ? bullCol : bearCol;
        float cx = px + ((float)i + 0.5f) * slotW;
        float yH = py + priceH - ((c->high  - lo) / pSpan) * priceH;
        float yL = py + priceH - ((c->low   - lo) / pSpan) * priceH;
        float yO = py + priceH - ((c->open  - lo) / pSpan) * priceH;
        float yC = py + priceH - ((c->close - lo) / pSpan) * priceH;
        [_gfx drawLineFrom:simd_make_float2(cx, yH) to:simd_make_float2(cx, yL)
                     color:col thickness:1.3f dashed:0.0f flowSpeed:0.0f overlay:YES];
        float topY = fminf(yO, yC);
        float bh = fmaxf(2.0f, fabsf(yC - yO));
        [_gfx drawRoundedRect:simd_make_float4(cx - bodyW * 0.5f, topY, bodyW, bh)
                         fill:col border:simd_make_float4(0) radius:fminf(2.0f, bodyW * 0.25f)
                  borderWidth:0.0f clip:mf_no_clip() overlay:YES];
        if (hasVol && isfinite(c->volume) && c->volume > 0.0f) {
            float vh = fmaxf(1.5f, (c->volume / b.max_volume) * volH);
            [_gfx drawRoundedRect:simd_make_float4(cx - bodyW * 0.45f, py + ph - vh, bodyW * 0.9f, vh)
                             fill:simd_make_float4(col.x, col.y, col.z, 0.30f * op)
                           border:simd_make_float4(0) radius:1.0f borderWidth:0.0f
                             clip:mf_no_clip() overlay:YES];
        }
    }
}

- (void)_drawChartDonut:(simd_float4)r
                  items:(const MfDomDonutItemCopy *)items
                  count:(uint32_t)count
             innerRatio:(float)innerRatio
                opacity:(float)op {
    MfDomVectorScratch *vs = [self _ensureVecScratch];
    if (!vs || !items || count == 0u || r.z < 20.0f || r.w < 20.0f) return;

    uint32_t n = count < MF_DOM_CHART_MAX_DONUT ? count : MF_DOM_CHART_MAX_DONUT;
    float vals[MF_DOM_CHART_MAX_DONUT];
    float total = 0.0f;
    for (uint32_t i = 0; i < n; i++) {
        vals[i] = (isfinite(items[i].value) && items[i].value > 0.0f) ? items[i].value : 0.0f;
        total += vals[i];
    }
    if (total <= 1e-6f) return;

    BOOL hasLegend = NO;
    for (uint32_t i = 0; i < n; i++) {
        if (items[i].label && items[i].label[0]) { hasLegend = YES; break; }
    }
    BOOL sideLegend = hasLegend && (r.z >= r.w * 1.25f);
    float donutZoneW = sideLegend ? (r.z * 0.56f) : r.z;
    float donutZoneH = (hasLegend && !sideLegend) ? (r.w * 0.72f) : r.w;
    float cx = r.x + donutZoneW * 0.5f;
    float cy = r.y + donutZoneH * 0.5f;
    float outerR = fmaxf(12.0f, fminf(donutZoneW, donutZoneH) * 0.44f);
    float ir = mf_dom_clampf(innerRatio, 0.0f, 0.86f);
    float innerR = outerR * ir;

    MfDonutSlice slices[MF_DOM_CHART_MAX_DONUT];
    uint32_t sliceN = mf_dom_chart_donut_slices(vals, n, -(float)M_PI_2, 0.028f,
                                                cx, cy, (outerR + innerR) * 0.5f, slices, MF_DOM_CHART_MAX_DONUT);
    uint32_t vtxN = 0u, idxN = 0u;
    const float feather = 0.85f;

    for (uint32_t s = 0; s < sliceN; s++) {
        uint32_t srcIdx = slices[s].source_index;
        if (srcIdx >= n) continue;
        float a0 = slices[s].start_angle, a1 = slices[s].end_angle;
        float span = a1 - a0;
        if (span <= 1e-4f) continue;
        simd_float4 col = items[srcIdx].color;
        col.w *= op;
        uint32_t segs = (uint32_t)fmaxf(6.0f, ceilf(span * outerR / 7.0f));
        if (segs > 24u) segs = 24u;

        if (innerR >= 2.0f) {
            uint32_t needV = (segs + 1u) * 4u;
            uint32_t needI = segs * 18u;
            if (vtxN + needV > MF_DOM_VEC_MAX_VERTS || idxN + needI > MF_DOM_VEC_MAX_INDICES) break;
            uint32_t base = vtxN;
            float r0 = fmaxf(0.0f, innerR - feather);
            float r1 = innerR, r2 = outerR, r3 = outerR + feather;
            for (uint32_t k = 0; k <= segs; k++) {
                float ang = a0 + span * ((float)k / (float)segs);
                float ca = cosf(ang), sa = sinf(ang);
                vs->vecVerts[vtxN++] = mf_vec_vertex(simd_make_float2(cx + ca * r0, cy + sa * r0), col, 0.0f);
                vs->vecVerts[vtxN++] = mf_vec_vertex(simd_make_float2(cx + ca * r1, cy + sa * r1), col, 1.0f);
                vs->vecVerts[vtxN++] = mf_vec_vertex(simd_make_float2(cx + ca * r2, cy + sa * r2), col, 1.0f);
                vs->vecVerts[vtxN++] = mf_vec_vertex(simd_make_float2(cx + ca * r3, cy + sa * r3), col, 0.0f);
            }
            for (uint32_t k = 0; k < segs; k++) {
                uint32_t c0 = base + k * 4u, c1 = c0 + 4u;
                for (uint32_t band = 0; band < 3u; band++) {
                    vs->vecIndices[idxN++] = c0 + band;
                    vs->vecIndices[idxN++] = c0 + band + 1u;
                    vs->vecIndices[idxN++] = c1 + band;
                    vs->vecIndices[idxN++] = c1 + band;
                    vs->vecIndices[idxN++] = c0 + band + 1u;
                    vs->vecIndices[idxN++] = c1 + band + 1u;
                }
            }
        } else {
            uint32_t needV = 1u + (segs + 1u) * 2u;
            uint32_t needI = segs * 9u;
            if (vtxN + needV > MF_DOM_VEC_MAX_VERTS || idxN + needI > MF_DOM_VEC_MAX_INDICES) break;
            uint32_t centerIdx = vtxN;
            vs->vecVerts[vtxN++] = mf_vec_vertex(simd_make_float2(cx, cy), col, 1.0f);
            uint32_t rimBase = vtxN;
            for (uint32_t k = 0; k <= segs; k++) {
                float ang = a0 + span * ((float)k / (float)segs);
                float ca = cosf(ang), sa = sinf(ang);
                vs->vecVerts[vtxN++] = mf_vec_vertex(simd_make_float2(cx + ca * outerR, cy + sa * outerR), col, 1.0f);
                vs->vecVerts[vtxN++] = mf_vec_vertex(simd_make_float2(cx + ca * (outerR + feather), cy + sa * (outerR + feather)), col, 0.0f);
            }
            for (uint32_t k = 0; k < segs; k++) {
                uint32_t p0 = rimBase + k * 2u, p1 = p0 + 2u;
                vs->vecIndices[idxN++] = centerIdx; vs->vecIndices[idxN++] = p0; vs->vecIndices[idxN++] = p1;
                vs->vecIndices[idxN++] = p0; vs->vecIndices[idxN++] = p0 + 1u; vs->vecIndices[idxN++] = p1;
                vs->vecIndices[idxN++] = p1; vs->vecIndices[idxN++] = p0 + 1u; vs->vecIndices[idxN++] = p1 + 1u;
            }
        }
    }
    if (vtxN > 0u && idxN >= 3u) {
        [_gfx drawOverlayTriangles:vs->vecVerts vertexCount:vtxN indices:vs->vecIndices indexCount:idxN];
    }

    simd_float4 fg = _darkMode ? mf_rgba(0xF8FAFC, op) : mf_rgba(0x0F172A, op);
    simd_float4 muted = _darkMode ? mf_rgba(0x94A3B8, op) : mf_rgba(0x475569, op);

    if (ir >= 0.35f && innerR >= 18.0f) {
        char kpi[24];
        mf_dom_format_num(total, kpi, sizeof(kpi));
        [_gfx drawText:kpi x:cx y:(cy - 4.0f) align:MF_ALIGN_CENTER
                  font:MF_FONT_MONO size:12.5f bold:YES color:fg alpha:op clip:mf_no_clip() overlay:YES];
        [_gfx drawText:"TOTAL" x:cx y:(cy + 9.0f) align:MF_ALIGN_CENTER
                  font:MF_FONT_SANS size:8.5f bold:NO color:muted alpha:op clip:mf_no_clip() overlay:YES];
    }

    if (hasLegend && sideLegend) {
        float lx = r.x + donutZoneW + 6.0f;
        float lw = fmaxf(32.0f, r.z - donutZoneW - 6.0f);
        float rowH = 18.0f;
        uint32_t maxRows = (uint32_t)fmaxf(1.0f, floorf(r.w / rowH));
        uint32_t showN = sliceN < maxRows ? sliceN : maxRows;
        float startY = r.y + fmaxf(0.0f, (r.w - (float)showN * rowH) * 0.5f);
        for (uint32_t s = 0; s < showN; s++) {
            uint32_t si = slices[s].source_index;
            simd_float4 c = items[si].color; c.w *= op;
            float ry = startY + (float)s * rowH + rowH * 0.5f;
            [_gfx drawRoundedRect:simd_make_float4(lx, ry - 3.5f, 7.0f, 7.0f)
                             fill:c border:simd_make_float4(0) radius:2.0f borderWidth:0.0f
                             clip:mf_no_clip() overlay:YES];
            char pct[16];
            snprintf(pct, sizeof(pct), "%.0f%%", slices[s].fraction * 100.0f);
            float pctW = [_gfx measureTextWidth:pct font:MF_FONT_MONO size:9.5f bold:YES] + 5.0f;
            [_gfx drawTextClipped:(items[si].label ? items[si].label : "") x:(lx + 11.0f) y:ry
                         maxWidth:fmaxf(10.0f, lw - 12.0f - pctW)
                             font:MF_FONT_SANS size:10.5f bold:NO color:fg alpha:op overlay:YES];
            [_gfx drawText:pct x:(lx + lw) y:ry align:MF_ALIGN_RIGHT
                      font:MF_FONT_MONO size:9.5f bold:YES color:muted alpha:op clip:mf_no_clip() overlay:YES];
        }
    }
}

- (void)_drawMfChart:(uint32_t)did rect:(simd_float4)r style:(const MfCssStyle *)st opacity:(float)op {
    if (r.z < 16.0f || r.w < 16.0f) return;

    const char *title = mf_dom_get_attr(_dom, did, "title");
    float topOff = 0.0f;
    if (title && *title) {
        simd_float4 fg = _darkMode ? mf_rgba(0xF8FAFC, op) : mf_rgba(0x0F172A, op);
        [_gfx drawTextClipped:title x:(r.x + 2.0f) y:(r.y + 9.0f) maxWidth:(r.z - 4.0f)
                         font:MF_FONT_SANS size:11.5f bold:YES color:fg alpha:op overlay:YES];
        topOff = 20.0f;
    }
    simd_float4 plotR = simd_make_float4(r.x, r.y + topOff, r.z, fmaxf(12.0f, r.w - topOff));

    /* 1. Attached structured chart data */
    MfDomChartAttach *att = (MfDomChartAttach *)mf_dom_get_node_data(_dom, did, MF_DOM_HOST_KIND_CHART);
    if (att) {
        switch (att->kind) {
            case MF_DOM_CHART_LINE:
                [self _drawChartLine:plotR series:att->series seriesCount:att->seriesCount opacity:op];
                return;
            case MF_DOM_CHART_DONUT:
                [self _drawChartDonut:plotR items:att->donutItems count:att->donutCount innerRatio:att->innerRatio opacity:op];
                return;
            case MF_DOM_CHART_SPARKLINE:
                [self _drawChartSparkline:plotR values:att->values count:att->valueCount color:att->color fillArea:att->fillArea opacity:op];
                return;
            case MF_DOM_CHART_CANDLESTICK:
                [self _drawChartCandles:plotR candles:att->candles count:att->candleCount opacity:op];
                return;
            case MF_DOM_CHART_BAR:
                [self _drawChartBars:plotR values:att->values labels:att->labels count:att->valueCount color:att->color opacity:op];
                return;
            case MF_DOM_CHART_NONE:
            default:
                break;
        }
    }

    /* 2. Declarative HTML attributes (`type="..." data="10,40,25,80,65,95" labels="..."`) */
    const char *typeStr = mf_dom_get_attr(_dom, did, "type");
    const char *dataStr = mf_dom_get_attr(_dom, did, "data");
    float parsed[128];
    uint32_t cnt = mf_dom_parse_csv_floats(dataStr, parsed, 128u);
    if (cnt == 0u) {
        /* Graceful fallback sample series so bare <mf-chart /> still previews cleanly */
        const float defVals[6] = { 18.0f, 44.0f, 32.0f, 76.0f, 62.0f, 92.0f };
        memcpy(parsed, defVals, sizeof(defVals));
        cnt = 6u;
    }

    simd_float4 col = mf_dom_palette_color(0, _darkMode);
    const char *colAttr = mf_dom_get_attr(_dom, did, "color");
    if (colAttr && mf_dom_parse_hex_color(colAttr, &col)) {
        /* parsed custom hex */
    } else if (st && st->typo.color.srgb.a > 0.01f &&
               (st->explicit_mask & MF_CSS_BIT(MF_CSS_PROP_COLOR))) {
        col = mf_dom_css_color_to_f4(st->typo.color, 1.0f);
    }

    const char *fillAttr = mf_dom_get_attr(_dom, did, "fill");
    BOOL fillArea = (!fillAttr || strcasecmp(fillAttr, "false") != 0);

    if (typeStr && strcasecmp(typeStr, "donut") == 0) {
        char lblBuf[MF_DOM_CHART_MAX_DONUT][28];
        const char *lblAttr = mf_dom_get_attr(_dom, did, "labels");
        uint32_t lblCnt = lblAttr ? mf_dom_parse_csv_labels(lblAttr, lblBuf, MF_DOM_CHART_MAX_DONUT) : 0u;
        uint32_t n = cnt < MF_DOM_CHART_MAX_DONUT ? cnt : MF_DOM_CHART_MAX_DONUT;
        MfDomDonutItemCopy items[MF_DOM_CHART_MAX_DONUT];
        for (uint32_t i = 0; i < n; i++) {
            items[i].label = (i < lblCnt) ? lblBuf[i] : NULL;
            items[i].value = parsed[i];
            items[i].color = mf_dom_palette_color(i, _darkMode);
        }
        float ir = mf_dom_attr_f32(_dom, did, "inner-ratio", 0.58f);
        [self _drawChartDonut:plotR items:items count:n innerRatio:ir opacity:op];
    } else if (typeStr && strcasecmp(typeStr, "sparkline") == 0) {
        [self _drawChartSparkline:plotR values:parsed count:cnt color:col fillArea:fillArea opacity:op];
    } else if (typeStr && strcasecmp(typeStr, "bar") == 0) {
        char lblBuf[MF_DOM_CHART_MAX_BARS][28];
        char *lblPtrs[MF_DOM_CHART_MAX_BARS];
        const char *lblAttr = mf_dom_get_attr(_dom, did, "labels");
        uint32_t lblCnt = lblAttr ? mf_dom_parse_csv_labels(lblAttr, lblBuf, MF_DOM_CHART_MAX_BARS) : 0u;
        uint32_t n = cnt < MF_DOM_CHART_MAX_BARS ? cnt : MF_DOM_CHART_MAX_BARS;
        for (uint32_t i = 0; i < n; i++) lblPtrs[i] = (i < lblCnt) ? lblBuf[i] : NULL;
        [self _drawChartBars:plotR values:parsed labels:(lblCnt > 0u ? lblPtrs : NULL) count:n color:col opacity:op];
    } else if (typeStr && strcasecmp(typeStr, "candlestick") == 0) {
        MfOhlcBar bars[32];
        uint32_t bn = 0u;
        if (cnt >= 8u && (cnt % 4u) == 0u) {
            bn = (cnt / 4u) < 32u ? (cnt / 4u) : 32u;
            for (uint32_t i = 0; i < bn; i++) {
                bars[i].open = parsed[i * 4u + 0u];
                bars[i].high = parsed[i * 4u + 1u];
                bars[i].low  = parsed[i * 4u + 2u];
                bars[i].close = parsed[i * 4u + 3u];
                bars[i].volume = 0.0f;
            }
        } else {
            bn = cnt < 32u ? cnt : 32u;
            for (uint32_t i = 0; i < bn; i++) {
                float prev = (i > 0u) ? parsed[i - 1u] : (parsed[i] * 0.96f);
                float cur = parsed[i];
                float hi = fmaxf(prev, cur) * 1.04f;
                float lo = fminf(prev, cur) * 0.96f;
                bars[i] = (MfOhlcBar){ prev, hi, lo, cur, 0.0f };
            }
        }
        [self _drawChartCandles:plotR candles:bars count:bn opacity:op];
    } else {
        MfDomChartSeriesCopy ser = { .name = NULL, .values = parsed, .count = cnt, .color = col, .fill_area = fillArea ? true : false };
        [self _drawChartLine:plotR series:&ser seriesCount:1u opacity:op];
    }
}

/* 5. <mf-spectrum> */
- (BOOL)_drawMfSpectrum:(uint32_t)did rect:(simd_float4)r dt:(float)dt opacity:(float)op {
    if (r.z < 24.0f || r.w < 20.0f) return NO;
    MfDomVectorScratch *vs = [self _ensureVecScratch];
    if (!vs) return NO;

    uint32_t bins = mf_dom_audio_get_spectrum(vs->fftLin, vs->fftDb, 256u);
    MfDomSpectrumSlot *slot = [self _spectrumSlotForNode:did];

    float axisH = (r.w >= 54.0f) ? 14.0f : 0.0f;
    float padX = 6.0f, padY = 6.0f;
    float availW = fmaxf(12.0f, r.z - padX * 2.0f);
    float availH = fmaxf(10.0f, r.w - padY * 2.0f - axisH);
    int bandCount = (availW >= 220.0f) ? 48 : 32;
    float gap = 2.0f;
    float barW = fmaxf(2.0f, (availW - gap * (float)(bandCount - 1)) / (float)bandCount);

    /* Subtle horizontal dB hairlines submitted via CSS box queue (behind overlay bars) */
    MfCssMat4 idm = mf_dom_identity_mat4();
    for (int g = 1; g <= 3; g++) {
        float gy = r.y + padY + availH * ((float)g * 0.25f);
        MfCssBoxUniforms hl = mf_dom_simple_box(idm, simd_make_float4(r.x + padX, gy, availW, 1.0f),
                                                simd_make_float4(1, 1, 1, 0.07f * op), 0.0f, 1.0f);
        [_gfx submitCssBox:&hl blendMode:0 overlay:NO];
    }

    float maxEnergy = 0.0f;
    float decay = expf(-fmaxf(0.0f, dt) * 12.0f);
    float peakFall = fmaxf(0.0f, dt) * 0.55f;
    simd_float4 colLow  = mf_rgba(0x38BDF8, op);
    simd_float4 colHigh = mf_rgba(0xC084FC, op);

    for (int b = 0; b < bandCount; b++) {
        float lvl = 0.0f;
        if (bins > 2u) {
            float fMin = 1.0f, fMax = (float)(bins - 1u);
            float t0 = (float)b / (float)bandCount;
            float t1 = (float)(b + 1) / (float)bandCount;
            uint32_t i0 = (uint32_t)floorf(fMin * powf(fMax / fMin, t0));
            uint32_t i1 = (uint32_t)ceilf(fMin * powf(fMax / fMin, t1));
            if (i0 < 1u) i0 = 1u;
            if (i1 >= bins) i1 = bins - 1u;
            if (i1 < i0) i1 = i0;
            float maxDb = -120.0f;
            for (uint32_t k = i0; k <= i1; k++) {
                float db = vs->fftDb[k];
                if (isfinite(db) && db > maxDb) maxDb = db;
            }
            lvl = mf_dom_clampf((maxDb + 68.0f) / 66.0f, 0.0f, 1.0f);
        }

        slot->bandVal[b] = (lvl > slot->bandVal[b])
            ? (slot->bandVal[b] + (lvl - slot->bandVal[b]) * 0.65f)
            : (slot->bandVal[b] * decay);
        if (slot->bandVal[b] < 0.002f) slot->bandVal[b] = 0.0f;
        slot->bandPeak[b] = (slot->bandVal[b] > slot->bandPeak[b])
            ? slot->bandVal[b]
            : fmaxf(slot->bandVal[b], slot->bandPeak[b] - peakFall);
        if (slot->bandPeak[b] < 0.002f) slot->bandPeak[b] = 0.0f;

        float cur = slot->bandVal[b];
        float pk = slot->bandPeak[b];
        if (cur > maxEnergy) maxEnergy = cur;
        if (pk > maxEnergy) maxEnergy = pk;

        float bx = r.x + padX + (float)b * (barW + gap);
        float frac = (float)b / fmaxf(1.0f, (float)(bandCount - 1));
        simd_float4 barCol = mf_dom_mix_f4(colLow, colHigh, frac);

        if (cur > 0.005f) {
            float bh = fmaxf(3.0f, cur * availH);
            float by = r.y + padY + availH - bh;
            MfRectStyle bs = {
                .fill = barCol,
                .secondary = simd_make_float4(barCol.x * 0.45f, barCol.y * 0.45f, barCol.z * 0.45f, 0.9f * op),
                .border = simd_make_float4(0),
                .radius = fminf(2.0f, barW * 0.45f), .border_width = 0.0f, .softness = 0.6f,
                .mode = MF_MAT_GRADIENT_V, .extra = simd_make_float4(0)
            };
            [_gfx drawRect:simd_make_float4(bx, by, barW, bh) style:bs clip:mf_no_clip() overlay:YES];
        } else {
            /* Graceful subtle baseline tick when silent */
            [_gfx drawRoundedRect:simd_make_float4(bx, r.y + padY + availH - 2.5f, barW, 2.5f)
                             fill:simd_make_float4(barCol.x, barCol.y, barCol.z, 0.28f * op)
                           border:simd_make_float4(0) radius:1.0f borderWidth:0.0f
                             clip:mf_no_clip() overlay:YES];
        }
        if (pk > 0.015f) {
            float py = r.y + padY + availH - pk * availH - 2.0f;
            [_gfx drawRoundedRect:simd_make_float4(bx, py, barW, 2.0f)
                             fill:mf_rgba(0xF8FAFC, 0.85f * op) border:simd_make_float4(0)
                           radius:1.0f borderWidth:0.0f clip:mf_no_clip() overlay:YES];
        }
    }

    if (axisH > 1.0f) {
        const char *fl[3] = { "60Hz", "1kHz", "16kHz" };
        float fx[3] = { r.x + padX, r.x + padX + availW * 0.5f, r.x + padX + availW };
        MfTextAlign al[3] = { MF_ALIGN_LEFT, MF_ALIGN_CENTER, MF_ALIGN_RIGHT };
        for (int i = 0; i < 3; i++) {
            [_gfx drawText:fl[i] x:fx[i] y:(r.y + r.w - 7.0f) align:al[i]
                      font:MF_FONT_MONO size:8.5f bold:NO color:mf_rgba(0x94A3B8, op)
                     alpha:0.85f clip:mf_no_clip() overlay:YES];
        }
    }
    return (maxEnergy > 0.004f);
}

/* 6. <mf-oscilloscope> */
- (BOOL)_drawMfOscilloscope:(uint32_t)did rect:(simd_float4)r opacity:(float)op {
    (void)did;
    if (r.z < 24.0f || r.w < 20.0f) return NO;
    MfDomVectorScratch *vs = [self _ensureVecScratch];
    if (!vs) return NO;

    float peakL = 0.0f, peakR = 0.0f;
    uint32_t sampleN = mf_dom_audio_get_scope(vs->scopeSamples, 256u, &peakL, &peakR);
    float peak = fmaxf(mf_dom_clampf(peakL, 0.0f, 1.0f), mf_dom_clampf(peakR, 0.0f, 1.0f));

    float midY = r.y + r.w * 0.5f;
    float ampScale = r.w * 0.40f;
    [_gfx drawLineFrom:simd_make_float2(r.x + 6.0f, midY) to:simd_make_float2(r.x + r.z - 6.0f, midY)
                 color:simd_make_float4(1, 1, 1, 0.14f * op) thickness:1.0f dashed:4.0f flowSpeed:0.0f overlay:YES];

    simd_float4 waveCol = mf_rgba(0x34D399, op);
    if (sampleN >= 2u && peak > 0.001f) {
        uint32_t segs = sampleN > 96u ? 96u : (sampleN - 1u);
        float stepX = (r.z - 12.0f) / (float)segs;
        float x0 = r.x + 6.0f;
        simd_float2 prev = simd_make_float2(x0, midY - mf_dom_clampf(vs->scopeSamples[0], -1.0f, 1.0f) * ampScale);
        for (uint32_t i = 1; i <= segs; i++) {
            uint32_t idx = (uint32_t)(((uint64_t)i * (uint64_t)(sampleN - 1u)) / (uint64_t)segs);
            float s = mf_dom_clampf(vs->scopeSamples[idx], -1.0f, 1.0f);
            simd_float2 cur = simd_make_float2(x0 + stepX * (float)i, midY - s * ampScale);
            [_gfx drawLineFrom:prev to:cur color:waveCol thickness:1.9f dashed:0.0f flowSpeed:0.0f overlay:YES];
            prev = cur;
        }
    } else {
        /* Graceful quiet baseline trace */
        [_gfx drawLineFrom:simd_make_float2(r.x + 6.0f, midY) to:simd_make_float2(r.x + r.z - 6.0f, midY)
                     color:simd_make_float4(waveCol.x, waveCol.y, waveCol.z, 0.55f * op)
                 thickness:1.6f dashed:0.0f flowSpeed:0.0f overlay:YES];
    }

    char dbBuf[24];
    if (peak > 0.001f) snprintf(dbBuf, sizeof(dbBuf), "%+.1f dB", 20.0f * log10f(peak));
    else snprintf(dbBuf, sizeof(dbBuf), "-∞ dB");
    [_gfx drawText:dbBuf x:(r.x + r.z - 8.0f) y:(r.y + 11.0f) align:MF_ALIGN_RIGHT
              font:MF_FONT_MONO size:9.5f bold:YES color:mf_rgba(0x94A3B8, op)
             alpha:0.9f clip:mf_no_clip() overlay:YES];
    return (peak > 0.002f);
}

/* 7. <mf-node-graph> */
static simd_float4 mf_dom_graph_type_col(uint32_t tid) {
    switch (tid % 5u) {
        case 1u: return mf_rgba(0x38BDF8, 1.0f);
        case 2u: return mf_rgba(0x34D399, 1.0f);
        case 3u: return mf_rgba(0xFBBF24, 1.0f);
        case 4u: return mf_rgba(0xF472B6, 1.0f);
        default: return mf_rgba(0x818CF8, 1.0f);
    }
}

- (void)_drawMfNodeGraph:(uint32_t)did rect:(simd_float4)r radius:(float)rad opacity:(float)op {
    if (r.z < 30.0f || r.w < 30.0f) return;
    MfNodeGraph *g = [self _ensureGraphForNode:did];
    if (!g) return;

    [_gfx pushRoundedClipRect:r radius:rad];

    /* Blueprint dot-grid background */
    MfRectStyle bg = {
        .fill = _darkMode ? mf_rgba(0x091020, 0.94f * op) : mf_rgba(0xF1F5F9, 0.96f * op),
        .secondary = _darkMode ? mf_rgba(0x38BDF8, 0.20f * op) : mf_rgba(0x0F172A, 0.14f * op),
        .border = simd_make_float4(0),
        .radius = rad, .border_width = 0.0f, .softness = 0.85f,
        .mode = MF_SDF_BLUEPRINT_GRID,
        .extra = simd_make_float4(20.0f, 0.0f, 0.0f, 0.0f)
    };
    [_gfx drawRect:r style:bg clip:mf_no_clip() overlay:YES];

    /* Quadratic Bezier edges */
    for (uint32_t ei = 0; ei < MF_GRAPH_MAX_EDGES; ei++) {
        const MfGraphEdge *e = &g->edges[ei];
        if (!e->alive || e->from_port >= MF_GRAPH_MAX_PORTS || e->to_port >= MF_GRAPH_MAX_PORTS) continue;
        float x0 = 0, y0 = 0, x1 = 0, y1 = 0;
        if (!mf_graph_port_world_pos(g, e->from_port, &x0, &y0) ||
            !mf_graph_port_world_pos(g, e->to_port, &x1, &y1)) continue;
        simd_float2 p0 = simd_make_float2(r.x + x0, r.y + y0);
        simd_float2 p2 = simd_make_float2(r.x + x1, r.y + y1);
        simd_float2 ctrl = simd_make_float2((p0.x + p2.x) * 0.5f, (p0.y + p2.y) * 0.5f - fabsf(p2.x - p0.x) * 0.12f);
        simd_float4 wcol = mf_dom_graph_type_col(g->ports[e->from_port].type_id);
        wcol.w *= op;
        [_gfx drawQuadBezierP0:p0 p1:ctrl p2:p2
                         color:simd_make_float4(wcol.x, wcol.y, wcol.z, 0.20f * op)
                     thickness:5.0f segments:18 dashed:0.0f flowSpeed:0.0f overlay:YES];
        [_gfx drawQuadBezierP0:p0 p1:ctrl p2:p2
                         color:wcol thickness:2.2f segments:18 dashed:0.0f flowSpeed:0.0f overlay:YES];
    }

    /* Active wire drag preview (smooth curved Bezier + compatible port snap highlight) */
    int32_t snapTargetPort = -1;
    if (_activeGraphId == did && _activeGraphWirePort >= 0 && (uint32_t)_activeGraphWirePort < MF_GRAPH_MAX_PORTS) {
        float x0 = 0, y0 = 0;
        if (mf_graph_port_world_pos(g, (uint32_t)_activeGraphWirePort, &x0, &y0)) {
            simd_float2 p0 = simd_make_float2(r.x + x0, r.y + y0);
            simd_float2 p2 = simd_make_float2((float)_lastMousePt.x, (float)_lastMousePt.y);
            int32_t cand = mf_dom_graph_hit_port(g, (float)_lastMousePt.x - r.x, (float)_lastMousePt.y - r.y, 14.0f);
            if (cand >= 0 && cand != _activeGraphWirePort && (uint32_t)cand < MF_GRAPH_MAX_PORTS &&
                g->ports[cand].alive && g->ports[cand].dir != g->ports[_activeGraphWirePort].dir) {
                float tx = 0, ty = 0;
                if (mf_graph_port_world_pos(g, (uint32_t)cand, &tx, &ty)) {
                    p2 = simd_make_float2(r.x + tx, r.y + ty);
                    snapTargetPort = cand;
                }
            }
            float bow = fmaxf(14.0f, fabsf(p2.x - p0.x) * 0.16f);
            simd_float2 ctrl = simd_make_float2((p0.x + p2.x) * 0.5f, (p0.y + p2.y) * 0.5f - bow);
            simd_float4 wcol = mf_dom_graph_type_col(g->ports[_activeGraphWirePort].type_id);
            wcol.w *= op;
            [_gfx drawQuadBezierP0:p0 p1:ctrl p2:p2
                             color:simd_make_float4(wcol.x, wcol.y, wcol.z, 0.24f * op)
                         thickness:5.5f segments:20 dashed:0.0f flowSpeed:0.0f overlay:YES];
            [_gfx drawQuadBezierP0:p0 p1:ctrl p2:p2
                             color:simd_make_float4(wcol.x, wcol.y, wcol.z, (snapTargetPort >= 0 ? 0.98f : 0.88f) * op)
                         thickness:2.4f segments:20 dashed:(snapTargetPort >= 0 ? 0.0f : 5.0f)
                         flowSpeed:0.0f overlay:YES];
        }
    }

    /* Nodes */
    static const char *const kKinds[5] = { "SOURCE", "FILTER", "SYNTH", "MIXER", "OUTPUT" };
    simd_float4 surfCol = _darkMode ? mf_rgba(0x1E293B, 0.96f * op) : mf_rgba(0xFFFFFF, 0.98f * op);
    simd_float4 bordCol = _darkMode ? simd_make_float4(1, 1, 1, 0.16f * op) : simd_make_float4(0, 0, 0, 0.16f * op);
    simd_float4 txtCol  = _darkMode ? mf_rgba(0xF8FAFC, op) : mf_rgba(0x0F172A, op);

    for (uint32_t ni = 0; ni < MF_GRAPH_MAX_NODES; ni++) {
        const MfGraphNode *nd = &g->nodes[ni];
        if (!nd->alive) continue;
        simd_float4 nr = simd_make_float4(r.x + nd->x, r.y + nd->y, nd->w, nd->h);
        simd_float4 hdrCol = mf_dom_graph_type_col(nd->user_tag);
        simd_float4 nb = nd->selected ? simd_make_float4(hdrCol.x, hdrCol.y, hdrCol.z, op) : bordCol;
        [_gfx drawRoundedRect:nr fill:surfCol border:nb radius:8.0f
                  borderWidth:(nd->selected ? 2.0f : 1.0f) clip:mf_no_clip() overlay:YES];
        float hdrH = fminf(20.0f, nr.w * 0.42f);
        [_gfx drawRoundedRect:simd_make_float4(nr.x + 1.0f, nr.y + 1.0f, fmaxf(2.0f, nr.z - 2.0f), hdrH)
                         fill:simd_make_float4(hdrCol.x, hdrCol.y, hdrCol.z, (_darkMode ? 0.28f : 0.18f) * op)
                       border:simd_make_float4(0) radius:7.0f borderWidth:0.0f clip:mf_no_clip() overlay:YES];
        char nTitle[32];
        snprintf(nTitle, sizeof(nTitle), "%s #%u", kKinds[nd->user_tag % 5u], ni + 1u);
        [_gfx drawTextClipped:nTitle x:(nr.x + 8.0f) y:(nr.y + hdrH * 0.5f + 0.5f) maxWidth:fmaxf(16.0f, nr.z - 16.0f)
                         font:MF_FONT_MONO size:9.5f bold:YES color:txtCol alpha:op overlay:YES];
    }

    /* Ports */
    for (uint32_t pi = 0; pi < MF_GRAPH_MAX_PORTS; pi++) {
        const MfGraphPort *p = &g->ports[pi];
        if (!p->alive) continue;
        float px = 0, py = 0;
        if (!mf_graph_port_world_pos(g, pi, &px, &py)) continue;
        simd_float4 pcol = mf_dom_graph_type_col(p->type_id);
        pcol.w *= op;
        BOOL isSnap = ((int32_t)pi == snapTargetPort) || (_activeGraphId == did && (int32_t)pi == _activeGraphWirePort);
        float pr = isSnap ? 6.5f : 5.0f;
        [_gfx drawRoundedRect:simd_make_float4(r.x + px - pr, r.y + py - pr, pr * 2.0f, pr * 2.0f)
                         fill:pcol border:mf_rgba(0xFFFFFF, op) radius:pr borderWidth:(isSnap ? 2.0f : 1.3f)
                         clip:mf_no_clip() overlay:YES];
    }

    [_gfx popRoundedClipRect];
}

/* 8. <mf-code-editor> */
- (BOOL)_drawMfCodeEditor:(uint32_t)did rect:(simd_float4)r radius:(float)rad
                  focused:(BOOL)focused nowSec:(double)nowSec opacity:(float)op {
    if (r.z < 40.0f || r.w < 24.0f) return NO;
    MfTextBuffer *buf = [self _ensureEditorForNode:did];
    if (!buf) return NO;
    MfDomVectorScratch *vs = [self _ensureVecScratch];
    if (!vs) return NO;

    MfSyntaxLang lang = mf_dom_parse_syntax_lang(mf_dom_get_attr(_dom, did, "lang"));
    MfTextBufferState st = mf_dom_editor_state(buf);
    uint32_t lineCount = st.line_count > 0u ? st.line_count : 1u;

    float fontSize = 11.5f;
    float lineH = 18.0f;
    float charW = [_gfx measureTextWidth:"M" font:MF_FONT_MONO size:fontSize bold:NO];
    if (!isfinite(charW) || charW < 4.0f) charW = 7.0f;
    float gutterW = 34.0f;
    float padY = 8.0f;
    float codePadX = 8.0f;

    MfDomScrollSlot *sc = [self _scrollSlotForNode:did];
    float maxScroll = fmaxf(0.0f, (float)lineCount * lineH + padY * 2.0f - r.w);
    sc->physY.min_pos = 0.0f;
    sc->physY.max_pos = maxScroll;
    float drawScrollY = sc->physY.pos;

    [_gfx pushRoundedClipRect:r radius:rad];

    /* Editor gutter + divider */
    simd_float4 edBg = _darkMode ? mf_rgba(0x0D1321, 0.96f * op) : mf_rgba(0xF8FAFC, 0.98f * op);
    simd_float4 gutBg = _darkMode ? mf_rgba(0x111827, 0.96f * op) : mf_rgba(0xEEF2F6, 0.98f * op);
    simd_float4 divCol = _darkMode ? simd_make_float4(1, 1, 1, 0.10f * op) : simd_make_float4(0, 0, 0, 0.10f * op);
    [_gfx drawRoundedRect:r fill:edBg border:(focused ? mf_rgba(0x38BDF8, 0.75f * op) : divCol)
                   radius:rad borderWidth:(focused ? 1.5f : 1.0f) clip:mf_no_clip() overlay:YES];
    [_gfx drawRoundedRect:simd_make_float4(r.x, r.y, gutterW, r.w)
                     fill:gutBg border:simd_make_float4(0) radius:0.0f borderWidth:0.0f clip:mf_no_clip() overlay:YES];
    [_gfx drawRoundedRect:simd_make_float4(r.x + gutterW - 1.0f, r.y, 1.0f, r.w)
                     fill:divCol border:simd_make_float4(0) radius:0.0f borderWidth:0.0f clip:mf_no_clip() overlay:YES];

    MfVirtualRange vr = mf_dom_vlist_visible_range(r.w, fmaxf(0.0f, drawScrollY - padY), lineH, lineCount, 2u);
    uint32_t visFirst = vr.first_idx < lineCount ? vr.first_idx : lineCount;
    uint32_t visLast  = vr.last_idx  < lineCount ? vr.last_idx  : lineCount;

    bool inBlockComment = false;
    if ((lang == MF_LANG_C_OBJC || lang == MF_LANG_MARKDOWN) && visFirst > 0u) {
        uint32_t scanStart = visFirst > 64u ? (visFirst - 64u) : 0u;
        for (uint32_t sl = scanStart; sl < visFirst; sl++) {
            size_t slLen = mf_textbuf_copy_line(buf, sl, vs->lineBuf, sizeof(vs->lineBuf));
            bool nb = inBlockComment;
            mf_dom_editor_tokenize_line(lang, vs->lineBuf, slLen, inBlockComment, vs->tokens, 64u, &nb);
            inBlockComment = nb;
        }
    }

    float codeX = r.x + gutterW + codePadX;
    float codeW = fmaxf(12.0f, r.z - gutterW - codePadX - 6.0f);
    simd_float4 codeClip = simd_make_float4(r.x + gutterW, r.y, r.z - gutterW, r.w);
    simd_float4 lnNumCol = _darkMode ? mf_rgba(0x64748B, op) : mf_rgba(0x94A3B8, op);
    simd_float4 lnActCol = _darkMode ? mf_rgba(0xE2E8F0, op) : mf_rgba(0x0F172A, op);

    size_t selStart = 0u, selEnd = 0u;
    BOOL hasSel = mf_textbuf_selection_range(buf, &selStart, &selEnd) ? YES : NO;

    for (uint32_t ln = visFirst; ln < visLast; ln++) {
        float rowY = r.y + padY + (float)ln * lineH - drawScrollY;
        float rowMidY = rowY + lineH * 0.5f;
        BOOL isAct = (ln == st.cursor_line);
        if (isAct) {
            simd_float4 actBg = _darkMode ? simd_make_float4(1, 1, 1, 0.055f * op) : simd_make_float4(0.05f, 0.12f, 0.25f, 0.05f * op);
            [_gfx drawRoundedRect:simd_make_float4(r.x + gutterW, rowY, r.z - gutterW, lineH)
                             fill:actBg border:simd_make_float4(0) radius:0.0f borderWidth:0.0f
                             clip:mf_no_clip() overlay:YES];
        }

        if (hasSel) {
            size_t ls = 0u, ll = 0u;
            if (mf_textbuf_line_range(buf, ln, &ls, &ll)) {
                size_t le = ls + ll;
                if (selEnd > ls && selStart <= le) {
                    uint32_t sLine = 0u, sCol = 0u, eLine = 0u, eCol = 0u;
                    size_t cStart = selStart > ls ? selStart : ls;
                    size_t cEnd   = selEnd < le ? selEnd : le;
                    mf_textbuf_byte_to_line_col(buf, cStart, &sLine, &sCol);
                    mf_textbuf_byte_to_line_col(buf, cEnd, &eLine, &eCol);
                    float sx0 = codeX + (float)sCol * charW;
                    float sx1 = codeX + (float)eCol * charW + (selEnd > le ? charW * 0.5f : 0.0f);
                    float sw = fmaxf(charW * 0.35f, sx1 - sx0);
                    [_gfx drawRoundedRect:simd_make_float4(sx0, rowY + 1.0f, sw, lineH - 2.0f)
                                     fill:mf_rgba(0x38BDF8, (_darkMode ? 0.28f : 0.22f) * op)
                                   border:simd_make_float4(0) radius:2.0f borderWidth:0.0f
                                     clip:codeClip overlay:YES];
                }
            }
        }

        char numBuf[16];
        snprintf(numBuf, sizeof(numBuf), "%u", ln + 1u);
        [_gfx drawText:numBuf x:(r.x + gutterW - 7.0f) y:rowMidY align:MF_ALIGN_RIGHT
                  font:MF_FONT_MONO size:10.0f bold:isAct color:(isAct ? lnActCol : lnNumCol)
                 alpha:op clip:mf_no_clip() overlay:YES];

        size_t lineLen = mf_textbuf_copy_line(buf, ln, vs->lineBuf, sizeof(vs->lineBuf));
        bool nextBlock = inBlockComment;
        uint32_t tokN = mf_dom_editor_tokenize_line(lang, vs->lineBuf, lineLen, inBlockComment, vs->tokens, 128u, &nextBlock);
        inBlockComment = nextBlock;

        size_t prevByte = 0u;
        uint32_t vcol = 0u;
        for (uint32_t ti = 0; ti < tokN; ti++) {
            MfSyntaxToken tk = vs->tokens[ti];
            if (tk.start_byte >= lineLen || tk.len_bytes == 0u) continue;
            size_t tlen = tk.len_bytes;
            if (tk.start_byte + tlen > lineLen) tlen = lineLen - tk.start_byte;
            /* Advance visual column across whitespace/inter-token gaps accurately */
            while (prevByte < tk.start_byte && prevByte < lineLen) {
                unsigned char gc = (unsigned char)vs->lineBuf[prevByte];
                if (gc == '\t') {
                    vcol += 4u - (vcol % 4u);
                    prevByte++;
                } else if (gc < 0x80u) {
                    vcol++;
                    prevByte++;
                } else {
                    size_t nxt = mf_dom_utf8_next_cluster(vs->lineBuf, lineLen, prevByte);
                    prevByte = (nxt > prevByte) ? nxt : (prevByte + 1u);
                    vcol++;
                }
            }
            float penX = codeX + (float)vcol * charW;
            if (penX > codeX + codeW) break;
            char seg[256];
            size_t cpy = tlen < sizeof(seg) - 1u ? tlen : sizeof(seg) - 1u;
            memcpy(seg, vs->lineBuf + tk.start_byte, cpy);
            seg[cpy] = '\0';
            simd_float4 tcol = mf_dom_syntax_token_color(tk.kind, _darkMode, op);
            BOOL boldTok = (tk.kind == MF_TOK_KEYWORD || tk.kind == MF_TOK_HEADING);
            [_gfx drawText:seg x:penX y:rowMidY align:MF_ALIGN_LEFT
                      font:MF_FONT_MONO size:fontSize bold:boldTok color:tcol
                     alpha:op clip:codeClip overlay:YES];
            size_t tokEnd = tk.start_byte + tlen;
            while (prevByte < tokEnd && prevByte < lineLen) {
                unsigned char tc = (unsigned char)vs->lineBuf[prevByte];
                if (tc == '\t') {
                    vcol += 4u - (vcol % 4u);
                    prevByte++;
                } else if (tc < 0x80u) {
                    vcol++;
                    prevByte++;
                } else {
                    size_t nxt = mf_dom_utf8_next_cluster(vs->lineBuf, lineLen, prevByte);
                    prevByte = (nxt > prevByte) ? nxt : (prevByte + 1u);
                    vcol++;
                }
            }
        }
    }

    /* Live blinking caret when focused */
    if (focused) {
        double phase = fmod(fabs(nowSec), 1.0);
        if (phase < 0.58) {
            float cy = r.y + padY + (float)st.cursor_line * lineH - drawScrollY;
            float cx = codeX + (float)st.cursor_col * charW;
            if (cy + lineH >= r.y && cy <= r.y + r.w) {
                [_gfx drawRoundedRect:simd_make_float4(cx, cy + 2.0f, 1.8f, lineH - 4.0f)
                                 fill:mf_rgba(0x38BDF8, 0.96f * op) border:simd_make_float4(0)
                               radius:0.9f borderWidth:0.0f clip:codeClip overlay:YES];
            }
        }
    }

    /* Overlay scrollbar thumb when scrollable */
    if (maxScroll > 1.0f && r.w > 24.0f) {
        float contentH = (float)lineCount * lineH + padY * 2.0f;
        float ratio = mf_dom_clampf(r.w / fmaxf(1.0f, contentH), 0.10f, 1.0f);
        float over = (drawScrollY < 0.0f) ? -drawScrollY : ((drawScrollY > maxScroll) ? (drawScrollY - maxScroll) : 0.0f);
        float squish = 1.0f / (1.0f + over / fmaxf(40.0f, r.w * 0.5f));
        float thumbH = fmaxf(14.0f, (r.w - 8.0f) * ratio * squish);
        float t = mf_dom_clampf(drawScrollY / maxScroll, 0.0f, 1.0f);
        float ty = r.y + 4.0f + (r.w - 8.0f - thumbH) * t;
        [_gfx drawRoundedRect:simd_make_float4(r.x + r.z - 6.0f, ty, 3.8f, thumbH)
                         fill:mf_rgba(0x94A3B8, 0.42f * op) border:simd_make_float4(0)
                       radius:1.9f borderWidth:0.0f clip:mf_no_clip() overlay:YES];
    }

    /* Language badge pill in top-right */
    const char *langLbl = mf_dom_syntax_lang_name(lang);
    [_gfx drawText:langLbl x:(r.x + r.z - 8.0f) y:(r.y + 11.0f) align:MF_ALIGN_RIGHT
              font:MF_FONT_MONO size:9.0f bold:YES color:lnNumCol alpha:0.85f * op
              clip:mf_no_clip() overlay:YES];

    [_gfx popRoundedClipRect];
    return focused;
}

/* 9. <mf-xpbd> */
- (BOOL)_drawMfXpbd:(uint32_t)did rect:(simd_float4)r radius:(float)rad dt:(float)dt opacity:(float)op {
    if (r.z < 24.0f || r.w < 24.0f) return NO;
    MfRect box = { r.x, r.y, r.z, r.w };
    MfXpbdWorld *w = [self _ensureXpbdForNode:did box:box];
    if (!w) return NO;

    float stepDt = mf_dom_clampf(dt, 0.0f, 1.0f / 30.0f);
    if (stepDt > 1e-5f) {
        mf_dom_xpbd_step(w, stepDt, 6u);
    }

    float sx = 1.0f, sy = 1.0f;
    float ox = r.x, oy = r.y;
    if (w->has_bounds && w->bounds.w > 1.0f && w->bounds.h > 1.0f) {
        sx = (r.z - 16.0f) / w->bounds.w;
        sy = (r.w - 16.0f) / w->bounds.h;
        ox = r.x + 8.0f - w->bounds.x * sx;
        oy = r.y + 8.0f - w->bounds.y * sy;
    }

    [_gfx pushRoundedClipRect:r radius:rad];

    MfRectStyle bg = {
        .fill = _darkMode ? mf_rgba(0x0A1120, 0.94f * op) : mf_rgba(0xF1F5F9, 0.96f * op),
        .secondary = _darkMode ? mf_rgba(0x38BDF8, 0.16f * op) : mf_rgba(0x0F172A, 0.12f * op),
        .border = simd_make_float4(0),
        .radius = rad, .border_width = 0.0f, .softness = 0.85f,
        .mode = MF_SDF_BLUEPRINT_GRID,
        .extra = simd_make_float4(18.0f, 0.0f, 0.0f, 0.0f)
    };
    [_gfx drawRect:r style:bg clip:mf_no_clip() overlay:YES];

    uint32_t pCount = w->particle_count < MF_XPBD_MAX_BODIES ? w->particle_count : MF_XPBD_MAX_BODIES;
    uint32_t cCount = w->constraint_count < MF_XPBD_MAX_CONSTRAINTS ? w->constraint_count : MF_XPBD_MAX_CONSTRAINTS;

    /* Draw distance constraints trimmed cleanly to particle circumferences */
    for (uint32_t ci = 0; ci < cCount; ci++) {
        MfXpbdDistConstraint c = w->constraints[ci];
        if (c.a >= pCount || c.b >= pCount) continue;
        MfXpbdParticle pa = w->particles[c.a];
        MfXpbdParticle pb = w->particles[c.b];
        simd_float2 p0 = simd_make_float2(ox + pa.x * sx, oy + pa.y * sy);
        simd_float2 p1 = simd_make_float2(ox + pb.x * sx, oy + pb.y * sy);
        simd_float2 d = p1 - p0;
        float len = simd_length(d);
        if (len > 10.0f) {
            simd_float2 u = d / len;
            p0 += u * 4.5f;
            p1 -= u * 4.5f;
        }
        float frac = (cCount > 1u) ? ((float)ci / (float)(cCount - 1u)) : 0.0f;
        simd_float4 segCol = mf_dom_mix_f4(mf_rgba(0x38BDF8, op), mf_rgba(0x10B981, op), frac);
        [_gfx drawLineFrom:p0 to:p1 color:segCol thickness:2.6f dashed:0.0f flowSpeed:0.0f overlay:YES];
    }

    float maxSpeed2 = 0.0f;
    for (uint32_t i = 0; i < pCount; i++) {
        MfXpbdParticle p = w->particles[i];
        float sp2 = p.vx * p.vx + p.vy * p.vy;
        if (!p.pinned && sp2 > maxSpeed2) maxSpeed2 = sp2;
        float px = ox + p.x * sx;
        float py = oy + p.y * sy;
        float pr = p.pinned ? 6.0f : 4.5f;
        simd_float4 fill = p.pinned ? mf_rgba(0xF43F5E, op) : mf_rgba(0x34D399, op);
        [_gfx drawRoundedRect:simd_make_float4(px - pr, py - pr, pr * 2.0f, pr * 2.0f)
                         fill:fill border:mf_rgba(0xFFFFFF, 0.92f * op)
                       radius:pr borderWidth:1.2f clip:mf_no_clip() overlay:YES];
    }

    char hud[48];
    snprintf(hud, sizeof(hud), "XPBD · %u bodies · click to impulse", pCount);
    [_gfx drawTextClipped:hud x:(r.x + 8.0f) y:(r.y + r.w - 10.0f) maxWidth:(r.z - 16.0f)
                     font:MF_FONT_MONO size:9.0f bold:NO
                    color:(_darkMode ? mf_rgba(0x94A3B8, op) : mf_rgba(0x475569, op))
                    alpha:0.9f overlay:YES];

    [_gfx popRoundedClipRect];
    return (maxSpeed2 > 16.0f);
}

/* 10. <mf-particles> */
- (BOOL)_drawMfParticles:(uint32_t)did rect:(simd_float4)r radius:(float)rad dt:(float)dt opacity:(float)op {
    (void)op;
    if (r.z < 8.0f || r.w < 8.0f) return NO;
    MfParticlePool *p = NULL;
    MfRipplePool *rip = NULL;
    MfDomParticlesAttach *att = NULL;
    [self _getParticlesForNode:did autoCreate:YES outParticles:&p outRipples:&rip outAttach:&att];

    /* Optional declarative `seed="burst|confetti"` triggers initial particles at center */
    if (att && !att->seeded) {
        att->seeded = YES;
        const char *seed = mf_dom_get_attr(_dom, did, "seed");
        if (seed && *seed) {
            float cx = r.x + r.z * 0.5f;
            float cy = r.y + r.w * 0.5f;
            if (p) {
                if (strcasecmp(seed, "confetti") == 0) {
                    mf_dom_particles_confetti(p, cx, cy, 42);
                } else {
                    mf_dom_particles_burst(p, cx, cy, 34, 28.0f, 110.0f, 4.0f, 1.15f, 60.0f, 0.22f, 0.74f, 0.97f);
                }
            }
            if (rip) {
                mf_dom_ripples_spawn(rip, cx, cy, fminf(r.z, r.w) * 0.42f, 0.85f, 0.22f, 0.74f, 0.97f, 0.90f);
            }
        }
    }

    float stepDt = mf_dom_clampf(dt, 0.0f, 1.0f / 20.0f);
    BOOL anim = NO;
    if (p && stepDt > 0.0f) { if (mf_dom_particles_step(p, stepDt)) anim = YES; }
    if (rip && stepDt > 0.0f) { if (mf_dom_ripples_step(rip, stepDt)) anim = YES; }
    if (p && mf_dom_particles_active_count(p) > 0u) anim = YES;
    if (rip && mf_dom_ripples_active_count(rip) > 0u) anim = YES;

    [_gfx pushRoundedClipRect:r radius:rad];
    if (rip) [_gfx drawRipplePool:rip overlay:YES];
    if (p)   [_gfx drawParticlePool:p overlay:YES];
    [_gfx popRoundedClipRect];
    return anim;
}

/* 11. <mf-split-pane> */
- (void)_drawMfSplitPane:(uint32_t)did opacity:(float)op {
    MfRect divR;
    BOOL vert = NO;
    if (!mf_dom_split_divider_rect(_dom, did, &divR, &vert)) return;
    BOOL active = (_activeSplitPaneId == did);
    BOOL hovered = active || mf_dom_pt_in_mfrect((float)_lastMousePt.x, (float)_lastMousePt.y, divR);

    simd_float4 trackCol = hovered
        ? mf_rgba(0x38BDF8, 0.25f * op)
        : (_darkMode ? simd_make_float4(1, 1, 1, 0.08f * op) : simd_make_float4(0, 0, 0, 0.08f * op));
    simd_float4 gripCol = hovered
        ? mf_rgba(0x38BDF8, 0.95f * op)
        : (_darkMode ? mf_rgba(0x94A3B8, 0.55f * op) : mf_rgba(0x64748B, 0.55f * op));

    if (!vert) {
        float cx = divR.x + divR.w * 0.5f;
        [_gfx drawRoundedRect:simd_make_float4(cx - 1.0f, divR.y + 4.0f, 2.0f, fmaxf(4.0f, divR.h - 8.0f))
                         fill:trackCol border:simd_make_float4(0) radius:1.0f borderWidth:0.0f
                         clip:mf_no_clip() overlay:YES];
        float gh = fminf(34.0f, fmaxf(12.0f, divR.h * 0.35f));
        [_gfx drawRoundedRect:simd_make_float4(cx - 2.2f, divR.y + (divR.h - gh) * 0.5f, 4.4f, gh)
                         fill:gripCol border:simd_make_float4(0) radius:2.2f borderWidth:0.0f
                         clip:mf_no_clip() overlay:YES];
    } else {
        float cy = divR.y + divR.h * 0.5f;
        [_gfx drawRoundedRect:simd_make_float4(divR.x + 4.0f, cy - 1.0f, fmaxf(4.0f, divR.w - 8.0f), 2.0f)
                         fill:trackCol border:simd_make_float4(0) radius:1.0f borderWidth:0.0f
                         clip:mf_no_clip() overlay:YES];
        float gw = fminf(34.0f, fmaxf(12.0f, divR.w * 0.35f));
        [_gfx drawRoundedRect:simd_make_float4(divR.x + (divR.w - gw) * 0.5f, cy - 2.2f, gw, 4.4f)
                         fill:gripCol border:simd_make_float4(0) radius:2.2f borderWidth:0.0f
                         clip:mf_no_clip() overlay:YES];
    }
}

/* 12. <mf-virtual-list> */
- (void)_drawMfVirtualList:(uint32_t)did rect:(simd_float4)r radius:(float)rad opacity:(float)op {
    if (r.z < 20.0f || r.w < 16.0f) return;
    float rowH = mf_dom_clampf(mf_dom_attr_f32(_dom, did, "row-height", 32.0f), 14.0f, 240.0f);
    uint32_t totalCount = mf_dom_attr_u32(_dom, did, "item-count", 100u);
    if (totalCount == 0u) return;

    MfDomScrollSlot *sc = [self _scrollSlotForNode:did];
    double maxScrollD = (double)totalCount * (double)rowH - (double)r.w;
    float maxScroll = (maxScrollD > 0.0) ? (float)maxScrollD : 0.0f;
    sc->physY.min_pos = 0.0f;
    sc->physY.max_pos = maxScroll;
    float drawScrollY = sc->physY.pos;

    int32_t selectedIdx = -1;
    const char *selAttr = mf_dom_get_attr(_dom, did, "selected");
    if (selAttr && *selAttr) selectedIdx = (int32_t)strtol(selAttr, NULL, 10);

    MfDomVListAttach *att = (MfDomVListAttach *)mf_dom_get_node_data(_dom, did, MF_DOM_HOST_KIND_VLIST);
    MFDomVirtualListRowBlock customBlock = (att && att->blockPtr)
        ? (__bridge MFDomVirtualListRowBlock)att->blockPtr : nil;

    MfVirtualRange vr = mf_dom_vlist_visible_range(r.w, mf_dom_clampf(drawScrollY, 0.0f, maxScroll), rowH, totalCount, 2u);
    MfRect vp = { r.x, r.y, r.z, r.w };
    BOOL ptrInVp = mf_dom_pt_in_rect(_lastMousePt, r);

    [_gfx pushRoundedClipRect:r radius:rad];
    for (uint32_t i = vr.first_idx; i < vr.last_idx && i < totalCount; i++) {
        MfRect rr = mf_dom_vlist_row_rect(vp, drawScrollY, rowH, i);
        simd_float4 rr4 = mf_dom_r4(rr);
        BOOL hov = ptrInVp && mf_dom_pt_in_rect(_lastMousePt, rr4);
        BOOL sel = ((int32_t)i == selectedIdx);

        if (customBlock) {
            customBlock(_gfx, i, rr4, hov, sel);
        } else {
            simd_float4 rowBg;
            if (sel) {
                rowBg = mf_rgba(0x38BDF8, (_darkMode ? 0.22f : 0.16f) * op);
            } else if (hov) {
                rowBg = _darkMode ? simd_make_float4(1, 1, 1, 0.06f * op) : simd_make_float4(0, 0, 0, 0.05f * op);
            } else if (i & 1u) {
                rowBg = _darkMode ? simd_make_float4(1, 1, 1, 0.025f * op) : simd_make_float4(0, 0, 0, 0.025f * op);
            } else {
                rowBg = simd_make_float4(0);
            }
            if (rowBg.w > 0.001f) {
                [_gfx drawRoundedRect:simd_make_float4(rr.x + 2.0f, rr.y + 1.0f, fmaxf(2.0f, rr.w - 10.0f), fmaxf(2.0f, rr.h - 2.0f))
                                 fill:rowBg border:simd_make_float4(0) radius:6.0f borderWidth:0.0f
                                 clip:mf_no_clip() overlay:YES];
            }
            char idxBuf[20], labelBuf[48];
            snprintf(idxBuf, sizeof(idxBuf), "#%05u", i);
            snprintf(labelBuf, sizeof(labelBuf), "Virtual Item %u", i + 1u);
            float midY = rr.y + rr.h * 0.5f;
            [_gfx drawText:idxBuf x:(rr.x + 10.0f) y:midY align:MF_ALIGN_LEFT
                      font:MF_FONT_MONO size:10.0f bold:YES
                     color:(sel ? mf_rgba(0x38BDF8, op) : (_darkMode ? mf_rgba(0x94A3B8, op) : mf_rgba(0x64748B, op)))
                     alpha:op clip:mf_no_clip() overlay:YES];
            [_gfx drawTextClipped:labelBuf x:(rr.x + 68.0f) y:midY maxWidth:fmaxf(20.0f, rr.w - 94.0f)
                             font:MF_FONT_SANS size:11.5f bold:sel
                            color:(_darkMode ? mf_rgba(0xF8FAFC, op) : mf_rgba(0x0F172A, op))
                            alpha:op overlay:YES];
        }
    }

    /* Overlay scrollbar thumb with macOS rubber-band squish */
    if (maxScroll > 1.0f && r.w > 24.0f) {
        float ratio = mf_dom_clampf(r.w / (float)((double)totalCount * (double)rowH), 0.08f, 1.0f);
        float over = (drawScrollY < 0.0f) ? -drawScrollY : ((drawScrollY > maxScroll) ? (drawScrollY - maxScroll) : 0.0f);
        float squish = 1.0f / (1.0f + over / fmaxf(40.0f, r.w * 0.5f));
        float thumbH = fmaxf(14.0f, (r.w - 8.0f) * ratio * squish);
        float t = mf_dom_clampf(drawScrollY / maxScroll, 0.0f, 1.0f);
        float ty = r.y + 4.0f + (r.w - 8.0f - thumbH) * t;
        [_gfx drawRoundedRect:simd_make_float4(r.x + r.z - 6.5f, ty, 4.0f, thumbH)
                         fill:mf_rgba(0x94A3B8, 0.45f * op) border:simd_make_float4(0)
                       radius:2.0f borderWidth:0.0f clip:mf_no_clip() overlay:YES];
    }
    [_gfx popRoundedClipRect];
}

/* 13. <mf-perf-hud> */
- (void)_drawMfPerfHud:(simd_float4)r opacity:(float)op {
    if (r.z < 60.0f || r.w < 20.0f) return;
    MFMetalStats st = _gfx.stats;
    float fps = _gfx.smoothedFps > 0.1f ? _gfx.smoothedFps : 60.0f;
    simd_float4 ledCol = (fps >= 55.0f) ? mf_rgba(0x10B981, op)
                       : ((fps >= 30.0f) ? mf_rgba(0xF59E0B, op) : mf_rgba(0xF43F5E, op));

    float dotY = r.y + (r.w >= 40.0f ? 13.0f : r.w * 0.5f);
    [_gfx drawRoundedRect:simd_make_float4(r.x + 8.0f, dotY - 3.5f, 7.0f, 7.0f)
                     fill:ledCol border:simd_make_float4(0) radius:3.5f borderWidth:0.0f
                     clip:mf_no_clip() overlay:YES];

    char line1[96];
    snprintf(line1, sizeof(line1), "%.0f FPS · GPU %.2fms · Layout %.0fus",
             fps, st.lastGpuMs, _lastLayoutUs);
    [_gfx drawTextClipped:line1 x:(r.x + 20.0f) y:dotY maxWidth:fmaxf(20.0f, r.z - 28.0f)
                     font:MF_FONT_MONO size:10.0f bold:YES color:mf_rgba(0xF8FAFC, op)
                    alpha:op overlay:YES];

    if (r.w >= 40.0f) {
        char line2[96];
        double domKb = (double)mf_dom_memory_bytes(_dom) / 1024.0;
        snprintf(line2, sizeof(line2), "%u draws · %.0f KB DOM · %u nodes",
                 st.drawCalls, domKb, mf_dom_live_node_count(_dom));
        [_gfx drawTextClipped:line2 x:(r.x + 20.0f) y:(r.y + 30.0f) maxWidth:fmaxf(20.0f, r.z - 28.0f)
                         font:MF_FONT_MONO size:9.5f bold:NO color:mf_rgba(0x94A3B8, op)
                        alpha:op overlay:YES];
    }
}

/* 14. <mf-safety-badge> */
- (void)_drawMfSafetyBadge:(simd_float4)r opacity:(float)op {
    if (r.z < 36.0f || r.w < 16.0f) return;
    MfSafetyStats ss = mf_dom_safety_stats();
    MFMetalStats ms = _gfx.stats;
    uint64_t unbal = ss.unbalanced_scopes + ms.unbalancedClipPops;
    BOOL healthy = (ss.live_resources == 0 && ss.total_faults == 0 && unbal == 0);
    simd_float4 acc = healthy
        ? mf_rgba(0x10B981, op)
        : ((ss.live_resources > 0) ? mf_rgba(0xF43F5E, op) : mf_rgba(0xF59E0B, op));

    float dotD = 7.0f;
    float dotX = r.x + 9.0f;
    float dotY = r.y + (r.w - dotD) * 0.5f;
    [_gfx drawRoundedRect:simd_make_float4(dotX, dotY, dotD, dotD)
                     fill:acc border:simd_make_float4(0) radius:(dotD * 0.5f) borderWidth:0.0f
                     clip:mf_no_clip() overlay:YES];

    char msg[96];
    snprintf(msg, sizeof(msg), "%llu leaks · %llu faults · %llu unbalanced",
             (unsigned long long)ss.live_resources,
             (unsigned long long)ss.total_faults,
             (unsigned long long)unbal);
    simd_float4 textCol = _darkMode ? mf_rgba(0xA7F3D0, op) : mf_rgba(0x065F46, op);
    if (!healthy) textCol = acc;
    [_gfx drawTextClipped:msg x:(dotX + dotD + 7.0f) y:(r.y + r.w * 0.5f)
                 maxWidth:fmaxf(12.0f, r.z - (dotD + 22.0f))
                     font:MF_FONT_MONO size:10.5f bold:YES color:textCol alpha:op overlay:YES];
}

/* 15..18. <mf-modal>, <mf-drawer>, <mf-toast>, <mf-palette> Overlay Scrim & Chrome */
- (void)_drawOverlayScrimAround:(simd_float4)box opacity:(float)op {
    simd_float4 vp = _lastRenderRect;
    if (vp.z <= 1.0f || vp.w <= 1.0f) return;
    simd_float4 scrim = simd_make_float4(0.02f, 0.04f, 0.09f, (_darkMode ? 0.54f : 0.36f) * op);
    MfCssMat4 idm = mf_dom_identity_mat4();

    float topH = fmaxf(0.0f, box.y - vp.y);
    float botY = box.y + box.w;
    float botH = fmaxf(0.0f, (vp.y + vp.w) - botY);
    float leftW = fmaxf(0.0f, box.x - vp.x);
    float rightX = box.x + box.z;
    float rightW = fmaxf(0.0f, (vp.x + vp.z) - rightX);

    if (topH > 0.5f) {
        MfCssBoxUniforms b = mf_dom_simple_box(idm, simd_make_float4(vp.x, vp.y, vp.z, topH), scrim, 0.0f, 1.0f);
        [_gfx submitCssBox:&b blendMode:0 overlay:NO];
    }
    if (botH > 0.5f) {
        MfCssBoxUniforms b = mf_dom_simple_box(idm, simd_make_float4(vp.x, botY, vp.z, botH), scrim, 0.0f, 1.0f);
        [_gfx submitCssBox:&b blendMode:0 overlay:NO];
    }
    if (leftW > 0.5f && box.w > 0.5f) {
        MfCssBoxUniforms b = mf_dom_simple_box(idm, simd_make_float4(vp.x, box.y, leftW, box.w), scrim, 0.0f, 1.0f);
        [_gfx submitCssBox:&b blendMode:0 overlay:NO];
    }
    if (rightW > 0.5f && box.w > 0.5f) {
        MfCssBoxUniforms b = mf_dom_simple_box(idm, simd_make_float4(rightX, box.y, rightW, box.w), scrim, 0.0f, 1.0f);
        [_gfx submitCssBox:&b blendMode:0 overlay:NO];
    }
}

- (int)_filterPalette:(const MfDomPaletteAttach *)att outIndices:(int *)outIdx maxOut:(int)maxOut {
    if (!att || !att->items || att->itemCount == 0u || !outIdx || maxOut <= 0) return 0;
    int limit = maxOut < (int)MF_DOM_PALETTE_MAX_MATCHES ? maxOut : (int)MF_DOM_PALETTE_MAX_MATCHES;
    int matchScore[MF_DOM_PALETTE_MAX_MATCHES];
    int matchCount = 0;
    const char *qstr = (att->queryLen > 0u) ? att->query : "";

    for (uint32_t i = 0; i < att->itemCount; i++) {
        int sc = mf_ui_fuzzy_match(qstr, att->items[i].title);
        if (att->items[i].subtitle && att->items[i].subtitle[0]) {
            int subSc = mf_ui_fuzzy_match(qstr, att->items[i].subtitle);
            if (subSc > 0) {
                int weighted = subSc / 2;
                if (weighted > sc) sc = weighted;
                else if (sc > 0) sc += 10;
            }
        }
        if (sc <= 0) continue;

        int pos = matchCount;
        if (matchCount < limit) {
            matchCount++;
        } else if (sc <= matchScore[limit - 1]) {
            continue;
        } else {
            pos = limit - 1;
        }
        while (pos > 0 && matchScore[pos - 1] < sc) {
            matchScore[pos] = matchScore[pos - 1];
            outIdx[pos]     = outIdx[pos - 1];
            pos--;
        }
        matchScore[pos] = sc;
        outIdx[pos]     = (int)i;
    }
    return matchCount;
}

- (BOOL)_drawMfPalette:(uint32_t)did rect:(simd_float4)r radius:(float)rad nowSec:(double)nowSec opacity:(float)op {
    if (!mf_dom_attr_is_open(_dom, did) || r.z < 40.0f || r.w < 30.0f) return NO;
    [self _drawOverlayScrimAround:r opacity:op];

    MfDomPaletteAttach *att = (MfDomPaletteAttach *)mf_dom_get_node_data(_dom, did, MF_DOM_HOST_KIND_PALETTE);
    if (!att) {
        [_gfx drawRoundedRect:r fill:simd_make_float4(0)
                       border:mf_rgba(0x38BDF8, 0.40f * op)
                       radius:rad borderWidth:1.25f clip:mf_no_clip() overlay:YES];
        return NO;
    }

    int matchIdx[MF_DOM_PALETTE_MAX_MATCHES];
    int matchCount = [self _filterPalette:att outIndices:matchIdx maxOut:MF_DOM_PALETTE_MAX_MATCHES];
    if (matchCount <= 0) att->selectedIndex = 0;
    else {
        if (att->selectedIndex < 0) att->selectedIndex = 0;
        if (att->selectedIndex >= matchCount) att->selectedIndex = matchCount - 1;
    }

    float headerH = fminf(40.0f, r.w * 0.45f);
    float footerH = (r.w >= 116.0f) ? 22.0f : 0.0f;
    float rowH = 32.0f;
    float listY = r.y + headerH + 2.0f;
    float listH = fmaxf(0.0f, r.w - headerH - footerH - 4.0f);

    float maxScroll = fmaxf(0.0f, (float)matchCount * rowH - listH);
    att->scrollY = mf_dom_clampf(att->scrollY, 0.0f, maxScroll);

    [_gfx pushRoundedClipRect:r radius:rad];

    simd_float4 shellBg = _darkMode ? mf_rgba(0x0F172A, 0.96f * op) : mf_rgba(0xFFFFFF, 0.98f * op);
    simd_float4 divCol  = _darkMode ? simd_make_float4(1, 1, 1, 0.12f * op) : simd_make_float4(0, 0, 0, 0.10f * op);
    simd_float4 fgCol   = _darkMode ? mf_rgba(0xF8FAFC, op) : mf_rgba(0x0F172A, op);
    simd_float4 mutCol  = _darkMode ? mf_rgba(0x94A3B8, op) : mf_rgba(0x64748B, op);
    simd_float4 accCol  = mf_rgba(0x38BDF8, op);

    [_gfx drawRoundedRect:r fill:shellBg border:mf_rgba(0x38BDF8, 0.55f * op)
                   radius:rad borderWidth:1.3f clip:mf_no_clip() overlay:YES];

    /* Top Spotlight search header */
    float hdrMidY = r.y + headerH * 0.5f;
    [_gfx drawText:"⌘" x:(r.x + 14.0f) y:hdrMidY align:MF_ALIGN_LEFT
              font:MF_FONT_SANS size:13.0f bold:YES color:accCol alpha:op clip:mf_no_clip() overlay:YES];

    char cntBuf[24];
    snprintf(cntBuf, sizeof(cntBuf), "%d / %u", matchCount, att->itemCount);
    float cntW = [_gfx measureTextWidth:cntBuf font:MF_FONT_MONO size:9.5f bold:YES] + 14.0f;
    [_gfx drawText:cntBuf x:(r.x + r.z - 12.0f) y:hdrMidY align:MF_ALIGN_RIGHT
              font:MF_FONT_MONO size:9.5f bold:YES color:mutCol alpha:0.9f * op clip:mf_no_clip() overlay:YES];

    float queryX = r.x + 34.0f;
    float queryMaxW = fmaxf(20.0f, r.z - 46.0f - cntW);
    if (att->queryLen > 0u) {
        [_gfx drawTextClipped:att->query x:queryX y:hdrMidY maxWidth:queryMaxW
                         font:MF_FONT_SANS size:12.5f bold:NO color:fgCol alpha:op overlay:YES];
    } else {
        [_gfx drawTextClipped:"Type a command..." x:queryX y:hdrMidY maxWidth:queryMaxW
                         font:MF_FONT_SANS size:12.5f bold:NO color:mutCol alpha:0.75f * op overlay:YES];
    }

    /* Blinking search caret */
    double phase = fmod(fabs(nowSec), 1.0);
    if (phase < 0.58) {
        float adv = (att->queryLen > 0u)
            ? [_gfx measureTextWidth:att->query font:MF_FONT_SANS size:12.5f bold:NO]
            : 0.0f;
        float cx = fminf(queryX + queryMaxW, queryX + adv + 1.0f);
        [_gfx drawRoundedRect:simd_make_float4(cx, hdrMidY - 8.0f, 1.7f, 16.0f)
                         fill:accCol border:simd_make_float4(0) radius:0.85f borderWidth:0.0f
                         clip:mf_no_clip() overlay:YES];
    }

    [_gfx drawRoundedRect:simd_make_float4(r.x, r.y + headerH, r.z, 1.0f)
                     fill:divCol border:simd_make_float4(0) radius:0.0f borderWidth:0.0f
                     clip:mf_no_clip() overlay:YES];

    /* Filtered command rows */
    if (listH >= 16.0f) {
        simd_float4 listClip = simd_make_float4(r.x, listY, r.z, listH);
        [_gfx pushClipRect:listClip];
        if (matchCount == 0) {
            [_gfx drawText:"No matching commands" x:(r.x + r.z * 0.5f) y:(listY + fminf(listH * 0.5f, 22.0f))
                     align:MF_ALIGN_CENTER font:MF_FONT_SANS size:11.5f bold:NO
                     color:mutCol alpha:0.85f * op clip:mf_no_clip() overlay:YES];
        } else {
            BOOL ptrInList = mf_dom_pt_in_rect(_lastMousePt, listClip);
            for (int mi = 0; mi < matchCount; mi++) {
                float ry = listY + (float)mi * rowH - att->scrollY;
                if (ry + rowH < listY || ry > listY + listH) continue;
                simd_float4 rr = simd_make_float4(r.x + 6.0f, ry + 2.0f, fmaxf(4.0f, r.z - 12.0f), rowH - 4.0f);
                BOOL sel = (mi == att->selectedIndex);
                BOOL hov = ptrInList && mf_dom_pt_in_rect(_lastMousePt, rr);
                if (sel) {
                    [_gfx drawRoundedRect:rr fill:mf_rgba(0x38BDF8, (_darkMode ? 0.24f : 0.16f) * op)
                                   border:mf_rgba(0x38BDF8, 0.55f * op) radius:7.0f borderWidth:1.0f
                                     clip:mf_no_clip() overlay:YES];
                } else if (hov) {
                    [_gfx drawRoundedRect:rr
                                     fill:(_darkMode ? simd_make_float4(1, 1, 1, 0.06f * op) : simd_make_float4(0, 0, 0, 0.05f * op))
                                   border:simd_make_float4(0) radius:7.0f borderWidth:0.0f
                                     clip:mf_no_clip() overlay:YES];
                }
                const MfDomPaletteItemCopy *it = &att->items[matchIdx[mi]];
                float scW = 0.0f;
                if (it->shortcut && it->shortcut[0]) {
                    scW = [_gfx measureTextWidth:it->shortcut font:MF_FONT_MONO size:9.5f bold:YES] + 14.0f;
                    simd_float4 pillR = simd_make_float4(rr.x + rr.z - scW - 4.0f, rr.y + (rr.w - 18.0f) * 0.5f, scW, 18.0f);
                    [_gfx drawRoundedRect:pillR
                                     fill:(_darkMode ? simd_make_float4(1, 1, 1, 0.08f * op) : simd_make_float4(0, 0, 0, 0.07f * op))
                                   border:simd_make_float4(0) radius:4.0f borderWidth:0.0f
                                     clip:mf_no_clip() overlay:YES];
                    [_gfx drawText:it->shortcut x:(pillR.x + pillR.z * 0.5f) y:(pillR.y + pillR.w * 0.5f)
                             align:MF_ALIGN_CENTER font:MF_FONT_MONO size:9.5f bold:YES
                             color:(sel ? accCol : mutCol) alpha:op clip:mf_no_clip() overlay:YES];
                }
                float textMaxW = fmaxf(16.0f, rr.z - 20.0f - scW);
                BOOL hasSub = (it->subtitle && it->subtitle[0]);
                float titleY = hasSub ? (rr.y + rr.w * 0.36f) : (rr.y + rr.w * 0.5f);
                [_gfx drawTextClipped:(it->title ? it->title : "") x:(rr.x + 10.0f) y:titleY maxWidth:textMaxW
                                 font:MF_FONT_SANS size:11.5f bold:sel color:fgCol alpha:op overlay:YES];
                if (hasSub) {
                    [_gfx drawTextClipped:it->subtitle x:(rr.x + 10.0f) y:(rr.y + rr.w * 0.72f) maxWidth:textMaxW
                                     font:MF_FONT_SANS size:9.5f bold:NO color:mutCol alpha:0.9f * op overlay:YES];
                }
            }
        }
        [_gfx popClipRect];
    }

    if (footerH > 1.0f) {
        [_gfx drawRoundedRect:simd_make_float4(r.x, r.y + r.w - footerH, r.z, 1.0f)
                         fill:divCol border:simd_make_float4(0) radius:0.0f borderWidth:0.0f
                         clip:mf_no_clip() overlay:YES];
        [_gfx drawTextClipped:"↑↓ Navigate · ↵ Run · Esc Close" x:(r.x + 12.0f) y:(r.y + r.w - footerH * 0.5f)
                     maxWidth:fmaxf(20.0f, r.z - 24.0f) font:MF_FONT_MONO size:9.0f bold:NO
                        color:mutCol alpha:0.85f * op overlay:YES];
    }

    [_gfx popRoundedClipRect];
    return YES;
}

- (BOOL)_stepAndDrawToastsWithDt:(float)dt {
    BOOL anyAnim = NO;
    float stepDt = mf_dom_clampf(dt, 0.0f, 0.05f);
    float stackY = _lastRenderRect.y + _lastRenderRect.w - 18.0f;
    float rightX = _lastRenderRect.x + _lastRenderRect.z - 18.0f;

    for (int i = 0; i < MF_DOM_MAX_TOASTS; i++) {
        MfDomToastSlot *t = &_toasts[i];
        if (!t->active) continue;
        t->age += stepDt;
        if (t->age >= t->duration) {
            t->active = NO;
            continue;
        }
        float fadeOut = (t->duration - t->age < 0.25f) ? mf_dom_clampf((t->duration - t->age) / 0.25f, 0.0f, 1.0f) : 1.0f;
        mf_spring_step(&t->slide, 1.0f, mf_spring_snappy(), stepDt);
        anyAnim = YES;

        float tw = fminf(340.0f, fmaxf(180.0f, [_gfx measureTextWidth:t->message font:MF_FONT_SANS size:12.0f bold:YES] + 38.0f));
        float th = 36.0f;
        float tx = rightX - tw + (1.0f - t->slide.x) * 28.0f;
        float ty = stackY - th;
        simd_float4 tr = simd_make_float4(tx, ty, tw, th);

        simd_float4 fill = _darkMode ? mf_rgba(0x0F172A, 0.94f * fadeOut) : mf_rgba(0x1E293B, 0.94f * fadeOut);
        simd_float4 acc = mf_rgba(t->accentHex, fadeOut);
        [_gfx drawRoundedRect:tr fill:fill border:simd_make_float4(acc.x, acc.y, acc.z, 0.55f * fadeOut)
                       radius:10.0f borderWidth:1.1f clip:mf_no_clip() overlay:YES];
        [_gfx drawRoundedRect:simd_make_float4(tr.x + 8.0f, tr.y + 9.0f, 3.5f, th - 18.0f)
                         fill:acc border:simd_make_float4(0) radius:1.75f borderWidth:0.0f
                         clip:mf_no_clip() overlay:YES];
        [_gfx drawTextClipped:t->message x:(tr.x + 19.0f) y:(tr.y + th * 0.5f) maxWidth:(tw - 28.0f)
                         font:MF_FONT_SANS size:12.0f bold:YES color:mf_rgba(0xF8FAFC, fadeOut)
                        alpha:fadeOut overlay:YES];
        stackY = ty - 8.0f;
    }
    return anyAnim;
}

/* =========================================================================
 * Interactive Standard Widgets + All 18 `<mf-*>` Elements Render Pass
 * ========================================================================= */
- (BOOL)_drawInteractiveWidgetsAtTime:(double)nowSec dt:(float)dt {
    if (!_dom || !_gfx) return NO;
    MfCssTree *tree = mf_dom_get_css_tree(_dom);
    if (!tree) return NO;

    const MfCssPaintItem *items = NULL;
    uint32_t paintCount = mf_css_tree_paint_order(tree, &items);
    if (!items || paintCount == 0) return NO;

    /* Pure HTML/CSS zero-walk fast path: skip entire paint-order scan when no interactive/tool/scroll nodes exist */
    if (_drawInvValid && paintCount == _invPaintCount && (_invTagMask & MF_DOM_INV_ANY_DRAW) == 0u) {
        return NO;
    }

    uint32_t focusedId = mf_dom_focused_node(_dom);
    BOOL inOverlay = NO;
    BOOL anyAnim = NO;
    BOOL foundScrollChrome = NO;

    /* Cache last parent's ancestor clip + shadow active clip stack to avoid redundant walks/pushes */
    uint32_t cachedParentCid = MF_CSS_INVALID;
    BOOL cachedParentValid = NO;
    BOOL cachedParentHasClip = NO;
    simd_float4 cachedParentClipRect = simd_make_float4(0, 0, 0, 0);
    float cachedParentClipRad = 0.0f;

    BOOL activeClipPushed = NO;
    BOOL activeClipRounded = NO;
    simd_float4 activeClipRect = simd_make_float4(0, 0, 0, 0);
    float activeClipRad = 0.0f;

    for (uint32_t pi = 0; pi < paintCount; pi++) {
        uint32_t cid = items[pi].node_id;
        MfCssLayoutResult lr = mf_css_tree_get_layout(tree, cid);
        if (!lr.visible || lr.resolved_opacity <= 0.002f) continue;

        const MfCssStyle *st = mf_css_tree_get_computed_style(tree, cid);
        if (st && st->backdrop_filter.blur_px > 0.01f) inOverlay = YES;

        uint32_t did = mf_dom_dom_node_for_css(_dom, cid);
        if (did == MF_DOM_INVALID) continue;

        MfDomTag tag = mf_dom_get_tag(_dom, did);
        BOOL isMfTool = (tag >= MF_TAG_MF_SVG && tag <= MF_TAG_MF_PALETTE);
        BOOL hasScrollChrome = (st && (st->overflow_y == MF_CSS_OVERFLOW_SCROLL ||
                                       st->overflow_y == MF_CSS_OVERFLOW_AUTO ||
                                       tag == MF_TAG_SCROLL) &&
                                tag != MF_TAG_MF_VIRTUAL_LIST &&
                                tag != MF_TAG_MF_CODE_EDITOR);
        if (hasScrollChrome) foundScrollChrome = YES;
        BOOL isInteractive = (tag == MF_TAG_SWITCH ||
                              tag == MF_TAG_CHECKBOX ||
                              tag == MF_TAG_SLIDER ||
                              tag == MF_TAG_PROGRESS ||
                              ((tag == MF_TAG_INPUT || tag == MF_TAG_TEXTAREA) && focusedId == did));
        if (!isInteractive && !hasScrollChrome && !isMfTool) continue;

        simd_float4 clipRect = simd_make_float4(0, 0, 0, 0);
        float clipRad = 0.0f;
        BOOL hasAncClip = NO;
        uint32_t parentCid = mf_css_tree_parent(tree, cid);
        if (cachedParentValid && parentCid == cachedParentCid) {
            hasAncClip = cachedParentHasClip;
            clipRect = cachedParentClipRect;
            clipRad = cachedParentClipRad;
        } else {
            hasAncClip = mf_dom_ancestor_clip(tree, cid, &clipRect, &clipRad);
            cachedParentCid = parentCid;
            cachedParentValid = YES;
            cachedParentHasClip = hasAncClip;
            cachedParentClipRect = clipRect;
            cachedParentClipRad = clipRad;
        }
        if (hasAncClip) {
            if (clipRect.z <= 0.0f || clipRect.w <= 0.0f) continue;
            simd_float4 wBox = mf_dom_box_screen_aabb(lr.world_matrix, lr.border_box);
            if (wBox.x + wBox.z + 4.0f < clipRect.x || wBox.x - 4.0f > clipRect.x + clipRect.z ||
                wBox.y + wBox.w + 4.0f < clipRect.y || wBox.y - 4.0f > clipRect.y + clipRect.w) {
                continue;
            }
        }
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

        MfRect b = lr.border_box;
        float boxRad = fmaxf(fmaxf(lr.resolved_radius[0], lr.resolved_radius[1]),
                             fmaxf(lr.resolved_radius[2], lr.resolved_radius[3]));
        float op = mf_dom_clampf(lr.resolved_opacity, 0.0f, 1.0f);

        if (tag == MF_TAG_SWITCH && b.w > 4.0f && b.h > 4.0f) {
            BOOL on = mf_dom_is_checked(_dom, did);
            float pad = 3.0f;
            float d = fmaxf(6.0f, fminf(b.h - pad * 2.0f, b.w - pad * 2.0f));
            float kx = on ? (b.x + b.w - pad - d) : (b.x + pad);
            float ky = b.y + (b.h - d) * 0.5f;
            MfCssBoxUniforms knob = mf_dom_simple_box(lr.world_matrix,
                                                     simd_make_float4(kx, ky, d, d),
                                                     simd_make_float4(1, 1, 1, 1),
                                                     d * 0.5f, op);
            [_gfx submitCssBox:&knob blendMode:0 overlay:inOverlay];
        } else if (tag == MF_TAG_CHECKBOX && mf_dom_is_checked(_dom, did) && b.w > 4.0f && b.h > 4.0f) {
            float inset = fminf(fminf(b.w, b.h) * 0.35f, fmaxf(4.0f, b.w * 0.25f));
            MfCssBoxUniforms chk = mf_dom_simple_box(lr.world_matrix,
                                                     simd_make_float4(b.x + inset, b.y + inset,
                                                                      fmaxf(2.0f, b.w - inset * 2.0f),
                                                                      fmaxf(2.0f, b.h - inset * 2.0f)),
                                                     simd_make_float4(1, 1, 1, 0.96f),
                                                     3.0f, op);
            [_gfx submitCssBox:&chk blendMode:0 overlay:inOverlay];
        } else if (tag == MF_TAG_SLIDER && b.w > 4.0f) {
            float mn = 0.0f, mx = 1.0f, step = 0.0f;
            mf_dom_get_range(_dom, did, &mn, &mx, &step);
            float val = mf_dom_get_value_f32(_dom, did);
            float t = (mx > mn && isfinite(val)) ? mf_dom_clampf((val - mn) / (mx - mn), 0.0f, 1.0f) : 0.0f;
            float trackH = 5.0f;
            float trackY = b.y + (b.h - trackH) * 0.5f;
            MfCssBoxUniforms track = mf_dom_simple_box(lr.world_matrix,
                                                       simd_make_float4(b.x, trackY, b.w, trackH),
                                                       simd_make_float4(0.55f, 0.62f, 0.72f, 0.28f),
                                                       trackH * 0.5f, op);
            [_gfx submitCssBox:&track blendMode:0 overlay:inOverlay];

            float fillW = fminf(b.w, fmaxf(trackH, b.w * t));
            MfCssBoxUniforms fill = mf_dom_simple_box(lr.world_matrix,
                                                      simd_make_float4(b.x, trackY, fillW, trackH),
                                                      simd_make_float4(0.32f, 0.55f, 0.98f, 1.0f),
                                                      trackH * 0.5f, op);
            [_gfx submitCssBox:&fill blendMode:0 overlay:inOverlay];

            float thumbD = fminf(16.0f, fmaxf(8.0f, b.w));
            float tx = b.x + fmaxf(0.0f, b.w - thumbD) * t;
            float ty = b.y + (b.h - thumbD) * 0.5f;
            MfCssBoxUniforms thumb = mf_dom_simple_box(lr.world_matrix,
                                                       simd_make_float4(tx, ty, thumbD, thumbD),
                                                       simd_make_float4(1, 1, 1, 1),
                                                       thumbD * 0.5f, op);
            thumb.border_widths = simd_make_float4(1.5f, 1.5f, 1.5f, 1.5f);
            thumb.border_styles = simd_make_float4(1, 1, 1, 1);
            for (int k = 0; k < 4; k++) thumb.border_colors[k] = simd_make_float4(0.25f, 0.45f, 0.92f, 0.9f);
            [_gfx submitCssBox:&thumb blendMode:0 overlay:inOverlay];
        } else if (tag == MF_TAG_PROGRESS && b.w > 1.0f && b.h > 1.0f) {
            float mn = 0.0f, mx = 1.0f, step = 0.0f;
            mf_dom_get_range(_dom, did, &mn, &mx, &step);
            float val = mf_dom_get_value_f32(_dom, did);
            float t = (mx > mn && isfinite(val)) ? mf_dom_clampf((val - mn) / (mx - mn), 0.0f, 1.0f) : 0.0f;
            if (t > 0.005f) {
                float rad = fmaxf(lr.resolved_radius[0], b.h * 0.5f);
                MfCssBoxUniforms fill = mf_dom_simple_box(lr.world_matrix,
                                                          simd_make_float4(b.x, b.y, b.w * t, b.h),
                                                          simd_make_float4(0.26f, 0.62f, 0.98f, 1.0f),
                                                          rad, op);
                [_gfx submitCssBox:&fill blendMode:0 overlay:inOverlay];
            }
        } else if ((tag == MF_TAG_INPUT || tag == MF_TAG_TEXTAREA) && focusedId == did) {
            double phase = fmod(fabs(nowSec), 1.0);
            if (phase < 0.55) {
                size_t tlen = 0;
                const char *txt = mf_dom_get_text(_dom, did, &tlen);
                float adv = (txt && tlen > 0 && st) ? [_css measureText:txt length:tlen typography:&st->typo] : 0.0f;
                float cx = fminf(lr.content_box.x + lr.content_box.w - 2.0f, lr.content_box.x + adv + 1.0f);
                float ch = fminf(lr.content_box.h, lr.resolved_font_size * 1.25f);
                float cy = (tag == MF_TAG_INPUT)
                    ? (lr.content_box.y + (lr.content_box.h - ch) * 0.5f)
                    : lr.content_box.y;
                MfCssBoxUniforms caret = mf_dom_simple_box(lr.world_matrix,
                                                           simd_make_float4(cx, cy, 1.75f, fmaxf(4.0f, ch)),
                                                           simd_make_float4(0.35f, 0.62f, 1.0f, 0.95f),
                                                           0.8f, op);
                [_gfx submitCssBox:&caret blendMode:0 overlay:inOverlay];
            }
        } else if (isMfTool) {
            simd_float4 cRect = mf_dom_box_screen_aabb(lr.world_matrix, lr.content_box);
            simd_float4 bRect = mf_dom_box_screen_aabb(lr.world_matrix, lr.border_box);
            simd_float4 pRect = mf_dom_box_screen_aabb(lr.world_matrix, lr.padding_box);
            switch (tag) {
                case MF_TAG_MF_SVG:
                    [self _drawMfSvg:did rect:cRect style:st opacity:op];
                    break;
                case MF_TAG_MF_COLOR_WHEEL:
                    [self _drawMfColorWheel:did rect:cRect opacity:op];
                    break;
                case MF_TAG_MF_CANVAS:
                    [self _drawMfCanvas:did rect:pRect radius:boxRad opacity:op];
                    break;
                case MF_TAG_MF_CHART:
                    [self _drawMfChart:did rect:cRect style:st opacity:op];
                    break;
                case MF_TAG_MF_SPECTRUM:
                    if ([self _drawMfSpectrum:did rect:pRect dt:dt opacity:op]) anyAnim = YES;
                    break;
                case MF_TAG_MF_OSCILLOSCOPE:
                    if ([self _drawMfOscilloscope:did rect:pRect opacity:op]) anyAnim = YES;
                    break;
                case MF_TAG_MF_NODE_GRAPH:
                    [self _drawMfNodeGraph:did rect:pRect radius:boxRad opacity:op];
                    break;
                case MF_TAG_MF_CODE_EDITOR:
                    if ([self _drawMfCodeEditor:did rect:bRect radius:boxRad
                                        focused:(focusedId == did) nowSec:nowSec opacity:op]) anyAnim = YES;
                    break;
                case MF_TAG_MF_XPBD:
                    if ([self _drawMfXpbd:did rect:pRect radius:boxRad dt:dt opacity:op]) anyAnim = YES;
                    break;
                case MF_TAG_MF_PARTICLES:
                    if ([self _drawMfParticles:did rect:bRect radius:boxRad dt:dt opacity:op]) anyAnim = YES;
                    break;
                case MF_TAG_MF_SPLIT_PANE:
                    [self _drawMfSplitPane:did opacity:op];
                    break;
                case MF_TAG_MF_VIRTUAL_LIST:
                    [self _drawMfVirtualList:did rect:pRect radius:boxRad opacity:op];
                    break;
                case MF_TAG_MF_PERF_HUD:
                    [self _drawMfPerfHud:bRect opacity:op];
                    break;
                case MF_TAG_MF_SAFETY_BADGE:
                    [self _drawMfSafetyBadge:bRect opacity:op];
                    break;
                case MF_TAG_MF_MODAL:
                case MF_TAG_MF_DRAWER:
                    if (mf_dom_attr_is_open(_dom, did)) {
                        [self _drawOverlayScrimAround:bRect opacity:op];
                        /* Crisp highlight rim */
                        [_gfx drawRoundedRect:bRect fill:simd_make_float4(0)
                                       border:mf_rgba(0x38BDF8, 0.40f * op)
                                       radius:boxRad borderWidth:1.25f clip:mf_no_clip() overlay:YES];
                    }
                    break;
                case MF_TAG_MF_PALETTE:
                    if ([self _drawMfPalette:did rect:bRect radius:boxRad nowSec:nowSec opacity:op]) anyAnim = YES;
                    break;
                case MF_TAG_MF_TOAST:
                    if (mf_dom_attr_is_open(_dom, did) && bRect.w > 8.0f) {
                        [_gfx drawRoundedRect:simd_make_float4(bRect.x + 6.0f, bRect.y + 7.0f, 3.5f, fmaxf(4.0f, bRect.w - 14.0f))
                                         fill:mf_rgba(0x10B981, op) border:simd_make_float4(0)
                                       radius:1.75f borderWidth:0.0f clip:mf_no_clip() overlay:YES];
                    }
                    break;
                default:
                    break;
            }
        }

        if (hasScrollChrome) {
            float cw = 0.0f, ch = 0.0f;
            mf_css_tree_get_content_size(tree, cid, &cw, &ch);
            if (ch > lr.content_box.h + 2.0f && lr.content_box.h > 20.0f) {
                float sx = 0.0f, sy = 0.0f;
                mf_dom_get_scroll(_dom, did, &sx, &sy);
                float maxSy = fmaxf(1.0f, ch - lr.content_box.h);
                MfDomScrollSlot *ssl = [self _findScrollSlotForNode:did];
                float physPos = ssl ? ssl->physY.pos : sy;
                float over = (physPos < 0.0f) ? -physPos : ((physPos > maxSy) ? (physPos - maxSy) : 0.0f);
                float squish = 1.0f / (1.0f + over / fmaxf(40.0f, lr.padding_box.h * 0.5f));
                float ratio = mf_dom_clampf(lr.content_box.h / ch, 0.12f, 1.0f);
                float thumbH = fmaxf(16.0f, lr.padding_box.h * ratio * squish);
                float normSy = mf_dom_clampf(physPos / maxSy, 0.0f, 1.0f);
                float thumbY = lr.padding_box.y + (lr.padding_box.h - thumbH) * normSy;
                MfCssBoxUniforms sb = mf_dom_simple_box(lr.world_matrix,
                                                        simd_make_float4(lr.padding_box.x + lr.padding_box.w - 7.0f,
                                                                         thumbY + 2.0f, 4.5f, fmaxf(14.0f, thumbH - 4.0f)),
                                                        simd_make_float4(0.75f, 0.80f, 0.90f, 0.42f),
                                                        2.25f, op);
                [_gfx submitCssBox:&sb blendMode:0 overlay:inOverlay];
            }
        }

    }

    if (activeClipPushed) {
        if (activeClipRounded) [_gfx popRoundedClipRect];
        else                   [_gfx popClipRect];
    }

    if (foundScrollChrome) _invTagMask |= MF_DOM_INV_SCROLL_CHROME;
    _invPaintCount = paintCount;
    _drawInvValid = YES;
    return anyAnim;
}

- (BOOL)updateAndRenderInRect:(simd_float4)rect dark:(BOOL)dark dt:(float)dt time:(double)nowSec {
    if (!_dom || !_gfx || !isfinite(rect.x) || !isfinite(rect.y) ||
        !isfinite(rect.z) || !isfinite(rect.w) || rect.z <= 1.0f || rect.w <= 1.0f) return NO;
    _lastTime = nowSec;
    _darkMode = dark;
    _lastRenderRect = rect;

    float curScale = _gfx.backingScale > 0.0f ? _gfx.backingScale : 2.0f;
    if (_hasRenderedOnce && (_lastDarkMode != dark || fabsf(_lastBackingScale - curScale) > 0.01f)) {
        [_css purgeTextCache];
    }
    _hasRenderedOnce = YES;
    _lastDarkMode = dark;
    _lastBackingScale = curScale;

    /* Sync reactive signal bindings, native scroll physics & lightweight <mf-*> pre-layout state */
    mf_dom_sync_signals(_dom);
    BOOL scrollAnim = [self _stepScrollPhysicsWithDt:dt];
    uint32_t rootId = mf_dom_root(_dom);
    if (rootId != MF_DOM_INVALID) {
        uint32_t nodeCount = mf_dom_node_count(_dom);
        uint32_t liveCount = mf_dom_live_node_count(_dom);
        if (!_invValid || rootId != _invRootId ||
            nodeCount != _invNodeCount || liveCount != _invLiveCount) {
            [self _preLayoutSyncSubtree:rootId];
            _invRootId = rootId;
            _invNodeCount = nodeCount;
            _invLiveCount = liveCount;
            _invValid = YES;
            _drawInvValid = NO;
        } else if (_invTagMask & MF_DOM_INV_PRELAYOUT) {
            if (!_preLayoutOverflow) {
                BOOL needRebuild = NO;
                for (uint32_t i = 0; i < _preLayoutCount; i++) {
                    uint32_t nid = _preLayoutIds[i];
                    MfDomTag tag = mf_dom_get_tag(_dom, nid);
                    if (mf_dom_tag_needs_prelayout(tag)) {
                        [self _preLayoutSyncNode:nid tag:tag];
                    } else {
                        needRebuild = YES;
                        break;
                    }
                }
                if (needRebuild) {
                    [self _preLayoutSyncSubtree:rootId];
                    _drawInvValid = NO;
                }
            } else {
                [self _preLayoutSyncSubtree:rootId];
            }
        }
    } else {
        _invValid = NO;
        _drawInvValid = NO;
    }

    MfCssEnv env = mf_css_env_default(rect.z, rect.w);
    env.backing_scale = curScale;
    env.dark_mode = dark ? true : false;
    mf_dom_set_env(_dom, env);

    double layoutT0 = CACurrentMediaTime();
    BOOL anim = mf_dom_update_and_layout_in_rect(_dom, rect.x, rect.y, rect.z, rect.w, dt) ? YES : NO;
    if (scrollAnim) anim = YES;
    _lastLayoutUs = (float)((CACurrentMediaTime() - layoutT0) * 1e6);

    BOOL needClip = (rect.x > 0.5f || rect.y > 0.5f ||
                     rect.z < _gfx.viewportWidth - 0.5f || rect.w < _gfx.viewportHeight - 0.5f);
    if (needClip) [_gfx pushClipRect:rect];
    [_css drawSolvedTree:mf_dom_get_css_tree(_dom)];
    if ([self _drawInteractiveWidgetsAtTime:nowSec dt:dt]) anim = YES;
    if ([self _stepAndDrawToastsWithDt:dt]) anim = YES;
    if (needClip) [_gfx popClipRect];

    uint32_t fid = mf_dom_focused_node(_dom);
    if (fid != MF_DOM_INVALID) {
        MfDomTag ft = mf_dom_get_tag(_dom, fid);
        if (ft == MF_TAG_INPUT || ft == MF_TAG_TEXTAREA || ft == MF_TAG_MF_CODE_EDITOR) anim = YES;
    }
    return anim;
}

- (BOOL)updateAndRenderWithDt:(float)dt time:(double)nowSec {
    if (!_gfx) return NO;
    return [self updateAndRenderInRect:simd_make_float4(0.0f, 0.0f, _gfx.viewportWidth, _gfx.viewportHeight)
                                  dark:_darkMode dt:dt time:nowSec];
}

/* =========================================================================
 * Interactive `<mf-*>` Pointer, Scroll & Keyboard Helpers
 * ========================================================================= */
- (BOOL)_updateColorWheel:(uint32_t)did atPoint:(NSPoint)pt {
    if (!_dom || did == MF_DOM_INVALID) return NO;
    MfCssLayoutResult lr = mf_dom_get_layout(_dom, did);
    simd_float4 box = mf_dom_box_screen_aabb(lr.world_matrix, lr.content_box);
    float side = fminf(box.z, box.w);
    if (side < 8.0f) return NO;
    float cx = box.x + box.z * 0.5f;
    float cy = box.y + box.w * 0.5f;
    float dx = (float)pt.x - cx;
    float dy = (float)pt.y - cy;
    float angDeg = atan2f(dy, dx) * (180.0f / (float)M_PI);
    if (angDeg < 0.0f) angDeg += 360.0f;
    angDeg = fmodf(angDeg, 360.0f);

    float style = mf_dom_attr_f32(_dom, did, "wheel-style",
                                  mf_dom_attr_f32(_dom, did, "mode",
                                                  mf_dom_attr_f32(_dom, did, "style", 0.0f)));
    if (style < 0.5f) {
        float maxR = fmaxf(1.0f, side * 0.5f - 2.0f);
        float dist = sqrtf(dx * dx + dy * dy);
        float normR = mf_dom_clampf(dist / maxR, 0.0f, 1.0f);
        float chroma = mf_dom_clampf(0.04f + normR * 0.20f, 0.04f, 0.24f);
        char cbuf[24];
        snprintf(cbuf, sizeof(cbuf), "%.3f", chroma);
        mf_dom_set_attr(_dom, did, "chroma", cbuf);
    }

    char hbuf[24];
    snprintf(hbuf, sizeof(hbuf), "%.1f", angDeg);
    mf_dom_set_attr(_dom, did, "hue", hbuf);
    mf_dom_set_value_f32(_dom, did, angDeg);
    mf_dom_emit(_dom, did, MF_EVT_INPUT, (float)pt.x, (float)pt.y, angDeg, false);
    [_gfx wake];
    return YES;
}

- (BOOL)_updateSplitPane:(uint32_t)did atPoint:(NSPoint)pt {
    if (!_dom || did == MF_DOM_INVALID) return NO;
    MfCssLayoutResult lr = mf_dom_get_layout(_dom, did);
    simd_float4 box = mf_dom_box_screen_aabb(lr.world_matrix, lr.content_box);
    const char *dirAttr = mf_dom_get_attr(_dom, did, "direction");
    BOOL vert = (dirAttr && strcasecmp(dirAttr, "vertical") == 0);
    float extent = vert ? box.w : box.z;
    if (extent < 12.0f) return NO;
    float raw = vert ? (((float)pt.y - box.y) / extent) : (((float)pt.x - box.x) / extent);
    float ratio = mf_dom_clampf(raw, 0.12f, 0.88f);

    char rbuf[24], tpl[48];
    snprintf(rbuf, sizeof(rbuf), "%.3f", ratio);
    snprintf(tpl, sizeof(tpl), "%.3ffr %.3ffr", ratio, 1.0f - ratio);
    mf_dom_set_attr(_dom, did, "ratio", rbuf);
    mf_dom_set_value_f32(_dom, did, ratio);
    if (vert) mf_dom_set_grid_layout(_dom, did, "1fr", tpl, 10.0f);
    else      mf_dom_set_grid_layout(_dom, did, tpl, "1fr", 10.0f);

    MfDomSplitSyncSlot *sl = [self _splitSyncSlotForNode:did];
    sl->ratio = ratio;
    sl->vertical = vert;
    mf_dom_emit(_dom, did, MF_EVT_INPUT, (float)pt.x, (float)pt.y, ratio, false);
    [_gfx wake];
    return YES;
}

- (uint32_t)_findSplitPaneDividerAt:(NSPoint)pt outVertical:(BOOL *)outVert {
    MfCssTree *tree = mf_dom_get_css_tree(_dom);
    if (!tree) return MF_DOM_INVALID;
    const MfCssPaintItem *items = NULL;
    uint32_t cnt = mf_css_tree_paint_order(tree, &items);
    for (int32_t pi = (int32_t)cnt - 1; pi >= 0; pi--) {
        uint32_t did = mf_dom_dom_node_for_css(_dom, items[pi].node_id);
        if (did == MF_DOM_INVALID || mf_dom_get_tag(_dom, did) != MF_TAG_MF_SPLIT_PANE) continue;
        MfRect divR;
        BOOL vert = NO;
        if (mf_dom_split_divider_rect(_dom, did, &divR, &vert)) {
            MfRect hitR = vert
                ? (MfRect){ divR.x, divR.y - 4.0f, divR.w, divR.h + 8.0f }
                : (MfRect){ divR.x - 4.0f, divR.y, divR.w + 8.0f, divR.h };
            if (mf_dom_pt_in_mfrect((float)pt.x, (float)pt.y, hitR)) {
                if (outVert) *outVert = vert;
                return did;
            }
        }
    }
    return MF_DOM_INVALID;
}

- (void)_triggerParticlesAtPoint:(NSPoint)pt {
    MfCssTree *tree = mf_dom_get_css_tree(_dom);
    if (!tree) return;
    const MfCssPaintItem *items = NULL;
    uint32_t cnt = mf_css_tree_paint_order(tree, &items);
    for (int32_t pi = (int32_t)cnt - 1; pi >= 0; pi--) {
        uint32_t cid = items[pi].node_id;
        uint32_t did = mf_dom_dom_node_for_css(_dom, cid);
        if (did == MF_DOM_INVALID || mf_dom_get_tag(_dom, did) != MF_TAG_MF_PARTICLES) continue;
        MfCssLayoutResult lr = mf_css_tree_get_layout(tree, cid);
        if (!lr.visible) continue;
        simd_float4 box = mf_dom_box_screen_aabb(lr.world_matrix, lr.border_box);
        if (!mf_dom_pt_in_rect(pt, box)) continue;

        BOOL confetti = (mf_dom_get_attr(_dom, did, "confetti") != NULL);
        simd_float2 pos = simd_make_float2((float)pt.x, (float)pt.y);
        [self spawnParticlesAt:pos forNodeId:did confetti:confetti];
        [self spawnRippleAt:pos forNodeId:did];
        break;
    }
}

/* =========================================================================
 * Native macOS Cursor Adaptation, Overlay & Editor Helpers
 * ========================================================================= */
- (void)_applyCssCursor:(MfCssCursor)cursor {
    if (cursor == MF_CSS_CURSOR_AUTO) cursor = MF_CSS_CURSOR_DEFAULT;
    if (_hasAppliedCursor && _activeCursor == cursor) return;
    _activeCursor = cursor;
    _hasAppliedCursor = YES;
    switch (cursor) {
        case MF_CSS_CURSOR_POINTER:     mf_cursor_set(MF_CURSOR_POINTING_HAND); break;
        case MF_CSS_CURSOR_TEXT:        mf_cursor_set(MF_CURSOR_IBEAM); break;
        case MF_CSS_CURSOR_EW_RESIZE:   mf_cursor_set(MF_CURSOR_RESIZE_LR); break;
        case MF_CSS_CURSOR_NS_RESIZE:   mf_cursor_set(MF_CURSOR_RESIZE_UD); break;
        case MF_CSS_CURSOR_CROSSHAIR:   [[NSCursor crosshairCursor] set]; break;
        case MF_CSS_CURSOR_NOT_ALLOWED: [[NSCursor operationNotAllowedCursor] set]; break;
        case MF_CSS_CURSOR_GRAB:        [[NSCursor openHandCursor] set]; break;
        case MF_CSS_CURSOR_GRABBING:    [[NSCursor closedHandCursor] set]; break;
        case MF_CSS_CURSOR_DEFAULT:
        case MF_CSS_CURSOR_AUTO:
        default:                        mf_cursor_set(MF_CURSOR_ARROW); break;
    }
}

- (MfCssCursor)_resolveCursorAt:(NSPoint)pt {
    if (!_dom) return MF_CSS_CURSOR_DEFAULT;
    if (_activeSplitPaneId != MF_DOM_INVALID) {
        const char *dirAttr = mf_dom_get_attr(_dom, _activeSplitPaneId, "direction");
        BOOL vert = (dirAttr && strcasecmp(dirAttr, "vertical") == 0);
        return vert ? MF_CSS_CURSOR_NS_RESIZE : MF_CSS_CURSOR_EW_RESIZE;
    }
    if (_activeGraphId != MF_DOM_INVALID && _activeGraphNode >= 0) {
        return MF_CSS_CURSOR_GRABBING;
    }
    if (_activeCanvasId != MF_DOM_INVALID && _activeCanvasPanning) {
        return MF_CSS_CURSOR_GRABBING;
    }

    BOOL splitVert = NO;
    if ([self _findSplitPaneDividerAt:pt outVertical:&splitVert] != MF_DOM_INVALID) {
        return splitVert ? MF_CSS_CURSOR_NS_RESIZE : MF_CSS_CURSOR_EW_RESIZE;
    }

    uint32_t cur = mf_dom_hovered_node(_dom);
    if (cur == MF_DOM_INVALID) cur = mf_dom_hit_test(_dom, (float)pt.x, (float)pt.y);

    uint32_t guard = 0u;
    while (cur != MF_DOM_INVALID && guard++ < 64u) {
        if (mf_dom_is_disabled(_dom, cur)) {
            return MF_CSS_CURSOR_NOT_ALLOWED;
        }
        const MfCssStyle *st = mf_dom_get_computed_style(_dom, cur);
        MfDomTag tag = mf_dom_get_tag(_dom, cur);
        BOOL explicitCursor = (st && (st->explicit_mask & MF_CSS_BIT(MF_CSS_PROP_CURSOR)) != 0ULL &&
                               st->cursor != MF_CSS_CURSOR_AUTO);
        if (explicitCursor) {
            return (MfCssCursor)st->cursor;
        }
        if (tag == MF_TAG_MF_COLOR_WHEEL) {
            return MF_CSS_CURSOR_POINTER;
        }
        if (tag == MF_TAG_MF_CANVAS) {
            MfCanvas *cv = (MfCanvas *)mf_dom_get_node_data(_dom, cur, MF_DOM_TOOL_KIND_CANVAS);
            if (cv && cv->active_brush.tool == MF_CANVAS_TOOL_PAN) return MF_CSS_CURSOR_GRAB;
            return MF_CSS_CURSOR_CROSSHAIR;
        }
        if (tag == MF_TAG_MF_NODE_GRAPH) {
            MfNodeGraph *g = (MfNodeGraph *)mf_dom_get_node_data(_dom, cur, MF_DOM_TOOL_KIND_GRAPH);
            if (g) {
                MfCssLayoutResult lr = mf_dom_get_layout(_dom, cur);
                simd_float4 box = mf_dom_box_screen_aabb(lr.world_matrix, lr.padding_box);
                float gx = (float)pt.x - box.x;
                float gy = (float)pt.y - box.y;
                if (mf_dom_graph_hit_port(g, gx, gy, 11.0f) >= 0) return MF_CSS_CURSOR_POINTER;
                if (mf_dom_graph_hit_node(g, gx, gy) >= 0) return MF_CSS_CURSOR_GRAB;
            }
            return MF_CSS_CURSOR_DEFAULT;
        }
        if (st && st->cursor != MF_CSS_CURSOR_AUTO) {
            return (MfCssCursor)st->cursor;
        }
        if (tag == MF_TAG_BUTTON || tag == MF_TAG_A || tag == MF_TAG_SWITCH ||
            tag == MF_TAG_CHECKBOX || tag == MF_TAG_SLIDER) {
            return MF_CSS_CURSOR_POINTER;
        }
        if (tag == MF_TAG_INPUT || tag == MF_TAG_TEXTAREA || tag == MF_TAG_MF_CODE_EDITOR) {
            return MF_CSS_CURSOR_TEXT;
        }
        cur = mf_dom_parent(_dom, cur);
    }
    return MF_CSS_CURSOR_DEFAULT;
}

- (uint32_t)_topmostOpenOverlayMatchingPaletteOnly:(BOOL)paletteOnly {
    if (!_dom) return MF_DOM_INVALID;
    MfCssTree *tree = mf_dom_get_css_tree(_dom);
    if (tree) {
        const MfCssPaintItem *items = NULL;
        uint32_t cnt = mf_css_tree_paint_order(tree, &items);
        for (int32_t pi = (int32_t)cnt - 1; pi >= 0; pi--) {
            uint32_t did = mf_dom_dom_node_for_css(_dom, items[pi].node_id);
            if (did == MF_DOM_INVALID) continue;
            MfDomTag t = mf_dom_get_tag(_dom, did);
            BOOL match = paletteOnly
                ? (t == MF_TAG_MF_PALETTE)
                : (t == MF_TAG_MF_PALETTE || t == MF_TAG_MF_MODAL || t == MF_TAG_MF_DRAWER);
            if (match && mf_dom_attr_is_open(_dom, did)) return did;
        }
    }
    /* Fallback DOM walk in case `open="true"` was toggled before next layout pass */
    uint32_t rootId = mf_dom_root(_dom);
    if (rootId == MF_DOM_INVALID) return MF_DOM_INVALID;
    uint32_t stack[MF_DOM_MAX_NODES];
    uint32_t sp = 0u;
    stack[sp++] = rootId;
    uint32_t found = MF_DOM_INVALID;
    uint32_t visited = 0u;
    while (sp > 0u && visited < MF_DOM_MAX_NODES) {
        uint32_t cur = stack[--sp];
        visited++;
        MfDomTag t = mf_dom_get_tag(_dom, cur);
        BOOL match = paletteOnly
            ? (t == MF_TAG_MF_PALETTE)
            : (t == MF_TAG_MF_PALETTE || t == MF_TAG_MF_MODAL || t == MF_TAG_MF_DRAWER);
        if (match && mf_dom_attr_is_open(_dom, cur)) found = cur;
        uint32_t ch = mf_dom_first_child(_dom, cur);
        uint32_t guard = 0u;
        while (ch != MF_DOM_INVALID && guard++ < MF_DOM_MAX_NODES && sp < MF_DOM_MAX_NODES) {
            stack[sp++] = ch;
            ch = mf_dom_next_sibling(_dom, ch);
        }
    }
    return found;
}

- (void)_closeOverlayNode:(uint32_t)ovId atPoint:(NSPoint)pt {
    if (!_dom || ovId == MF_DOM_INVALID) return;
    mf_dom_set_attr(_dom, ovId, "open", "false");
    mf_dom_set_visibility(_dom, ovId, false, 0.0f);
    if (mf_dom_get_tag(_dom, ovId) == MF_TAG_MF_PALETTE) {
        MfDomPaletteAttach *att = (MfDomPaletteAttach *)mf_dom_get_node_data(_dom, ovId, MF_DOM_HOST_KIND_PALETTE);
        if (att) att->wasOpen = NO;
    }
    if (mf_dom_focused_node(_dom) == ovId) {
        mf_dom_focus(_dom, MF_DOM_INVALID);
    }
    mf_dom_emit(_dom, ovId, MF_EVT_CHANGE, (float)pt.x, (float)pt.y, 0.0f, false);
    [_gfx wake];
}

- (void)_executePalette:(uint32_t)palId attachment:(MfDomPaletteAttach *)att matchIndex:(int)origIdx atPoint:(NSPoint)pt {
    if (!att || origIdx < 0 || (uint32_t)origIdx >= att->itemCount) return;
    /* Retain block locally via ARC BEFORE closing/mutating DOM in case callback calls resetDocument! */
    void (^execBlock)(int) = att->onExecutePtr ? (__bridge void (^)(int))att->onExecutePtr : nil;
    mf_dom_set_attr(_dom, palId, "open", "false");
    mf_dom_set_visibility(_dom, palId, false, 0.0f);
    att->wasOpen = NO;
    if (mf_dom_focused_node(_dom) == palId) {
        mf_dom_focus(_dom, MF_DOM_INVALID);
    }
    mf_dom_emit(_dom, palId, MF_EVT_CHANGE, (float)pt.x, (float)pt.y, (float)origIdx, true);
    if (execBlock) execBlock(origIdx);
    [_gfx wake];
}

- (void)_ensureEditorCaretVisible:(uint32_t)did buffer:(MfTextBuffer *)buf {
    if (!_dom || !buf || did == MF_DOM_INVALID) return;
    MfCssLayoutResult lr = mf_dom_get_layout(_dom, did);
    float viewH = lr.border_box.h;
    if (viewH < 24.0f) return;
    MfTextBufferState st = mf_dom_editor_state(buf);
    float lineH = 18.0f;
    float padY = 8.0f;
    float caretTop = padY + (float)st.cursor_line * lineH;
    float caretBot = caretTop + lineH;
    uint32_t lines = st.line_count > 0u ? st.line_count : 1u;
    float maxScroll = fmaxf(0.0f, (float)lines * lineH + padY * 2.0f - viewH);
    MfDomScrollSlot *sc = [self _scrollSlotForNode:did];
    sc->physY.min_pos = 0.0f;
    sc->physY.max_pos = maxScroll;
    float sy = sc->physY.pos;
    if (caretTop - padY < sy) {
        sy = fmaxf(0.0f, caretTop - padY);
    } else if (caretBot + padY > sy + viewH) {
        sy = fminf(maxScroll, caretBot + padY - viewH);
    }
    if (fabsf(sy - sc->physY.pos) > 0.1f) {
        sc->physY.pos = sy;
        sc->physY.vel = 0.0f;
        sc->lastSyncedY = sy;
        mf_dom_set_scroll(_dom, did, 0.0f, sy);
    }
}

- (void)_setEditorCursorAtPoint:(NSPoint)pt nodeId:(uint32_t)did extendSelection:(BOOL)extendSel {
    MfTextBuffer *buf = [self _ensureEditorForNode:did];
    if (!buf) return;
    MfCssLayoutResult lr = mf_dom_get_layout(_dom, did);
    simd_float4 bRect = mf_dom_box_screen_aabb(lr.world_matrix, lr.border_box);
    MfDomScrollSlot *sc = [self _scrollSlotForNode:did];
    float lineH = 18.0f;
    float charW = [_gfx measureTextWidth:"M" font:MF_FONT_MONO size:11.5f bold:NO];
    if (!isfinite(charW) || charW < 4.0f) charW = 7.0f;
    float relY = (float)pt.y - (bRect.y + 8.0f) + sc->physY.pos;
    float relX = (float)pt.x - (bRect.x + 34.0f + 8.0f);
    uint32_t ln = (relY > 0.0f) ? (uint32_t)(relY / lineH) : 0u;
    uint32_t lineCnt = mf_dom_editor_line_count(buf);
    if (lineCnt > 0u && ln >= lineCnt) ln = lineCnt - 1u;
    uint32_t col = (relX > 0.0f) ? (uint32_t)lroundf(relX / charW) : 0u;
    size_t byteOff = mf_textbuf_line_col_to_byte(buf, ln, col);
    mf_dom_editor_set_cursor(buf, byteOff, extendSel ? true : false);
    if (!extendSel) mf_textbuf_break_undo_group(buf);
}

/* =========================================================================
 * Embedded & Standalone Input Forwarders
 * ========================================================================= */
- (BOOL)handleMouseMovedAt:(NSPoint)pt {
    if (!_dom || !isfinite(pt.x) || !isfinite(pt.y)) return NO;
    _lastMousePt = pt;

    if (!mf_dom_pt_in_rect(pt, _lastRenderRect) && !_pointerCaptured) {
        [self _applyCssCursor:MF_CSS_CURSOR_DEFAULT];
        if (mf_dom_hovered_node(_dom) == MF_DOM_INVALID) return NO;
        return mf_dom_dispatch_mouse_move(_dom, -1e6f, -1e6f) ? YES : NO;
    }

    BOOL moved = mf_dom_dispatch_mouse_move(_dom, (float)pt.x, (float)pt.y) ? YES : NO;
    [self _applyCssCursor:[self _resolveCursorAt:pt]];
    return moved;
}

- (BOOL)handleMouseDownAt:(NSPoint)pt {
    float pressure = (_gfx && _gfx.lastPointerPressure > 0.0f) ? _gfx.lastPointerPressure : 0.5f;
    return [self handleMouseDownAt:pt pressure:pressure];
}

- (BOOL)handleMouseDownAt:(NSPoint)pt pressure:(float)pressure {
    if (!_dom || !isfinite(pt.x) || !isfinite(pt.y)) return NO;
    _lastMousePt = pt;
    float pClamped = mf_dom_clampf(pressure, 0.1f, 1.0f);

    if (!mf_dom_pt_in_rect(pt, _lastRenderRect)) {
        _pointerCaptured = NO;
        _activeColorWheelId = MF_DOM_INVALID;
        _activeCanvasId = MF_DOM_INVALID;
        _activeGraphId = MF_DOM_INVALID;
        _activeSplitPaneId = MF_DOM_INVALID;
        _activeEditorId = MF_DOM_INVALID;
        [self _applyCssCursor:MF_CSS_CURSOR_DEFAULT];
        if (mf_dom_focused_node(_dom) != MF_DOM_INVALID) {
            mf_dom_focus(_dom, MF_DOM_INVALID);
            [_gfx wake];
        }
        return NO;
    }
    _pointerCaptured = YES;

    /* 0. Open <mf-modal>/<mf-drawer>/<mf-palette> scrim dismissal & palette row click */
    uint32_t openOv = [self _topmostOpenOverlayMatchingPaletteOnly:NO];
    if (openOv != MF_DOM_INVALID) {
        MfCssLayoutResult ovLr = mf_dom_get_layout(_dom, openOv);
        simd_float4 ovBox = mf_dom_box_screen_aabb(ovLr.world_matrix, ovLr.border_box);
        if (ovLr.visible && ovBox.z > 1.0f && ovBox.w > 1.0f) {
            if (!mf_dom_pt_in_rect(pt, ovBox)) {
                [self _closeOverlayNode:openOv atPoint:pt];
                return YES;
            }
            if (mf_dom_get_tag(_dom, openOv) == MF_TAG_MF_PALETTE) {
                MfDomPaletteAttach *att = (MfDomPaletteAttach *)mf_dom_get_node_data(_dom, openOv, MF_DOM_HOST_KIND_PALETTE);
                if (att) {
                    mf_dom_focus(_dom, openOv);
                    float headerH = fminf(40.0f, ovBox.w * 0.45f);
                    float footerH = (ovBox.w >= 116.0f) ? 22.0f : 0.0f;
                    float rowH = 32.0f;
                    float listY = ovBox.y + headerH + 2.0f;
                    float listH = fmaxf(0.0f, ovBox.w - headerH - footerH - 4.0f);
                    if (pt.y >= listY && pt.y <= listY + listH) {
                        int matchIdx[MF_DOM_PALETTE_MAX_MATCHES];
                        int matchCount = [self _filterPalette:att outIndices:matchIdx maxOut:MF_DOM_PALETTE_MAX_MATCHES];
                        int row = (int)(((float)pt.y - listY + att->scrollY) / rowH);
                        if (row >= 0 && row < matchCount) {
                            att->selectedIndex = row;
                            [self _executePalette:openOv attachment:att matchIndex:matchIdx[row] atPoint:pt];
                            return YES;
                        }
                    }
                    [_gfx wake];
                    return YES;
                }
            }
        }
    }

    /* 1. Split-pane divider hit takes priority over child content */
    BOOL splitVert = NO;
    uint32_t splitId = [self _findSplitPaneDividerAt:pt outVertical:&splitVert];
    if (splitId != MF_DOM_INVALID) {
        _activeSplitPaneId = splitId;
        [self _applyCssCursor:(splitVert ? MF_CSS_CURSOR_NS_RESIZE : MF_CSS_CURSOR_EW_RESIZE)];
        return [self _updateSplitPane:splitId atPoint:pt];
    }

    /* 2. Particle overlay/stage click spawns burst + ripple even with pointer-events: none */
    [self _triggerParticlesAtPoint:pt];

    /* 3. Hit-test native interactive <mf-*> elements */
    uint32_t hit = mf_dom_hit_test(_dom, (float)pt.x, (float)pt.y);
    BOOL handledNative = NO;

    if (hit != MF_DOM_INVALID) {
        MfDomTag tag = mf_dom_get_tag(_dom, hit);
        MfCssLayoutResult lr = mf_dom_get_layout(_dom, hit);
        simd_float4 box = mf_dom_box_screen_aabb(lr.world_matrix, lr.padding_box);

        if (tag == MF_TAG_MF_COLOR_WHEEL) {
            _activeColorWheelId = hit;
            handledNative = [self _updateColorWheel:hit atPoint:pt];
        } else if (tag == MF_TAG_MF_CANVAS) {
            MfCanvas *cv = [self _ensureCanvasForNode:hit];
            if (cv) {
                mf_dom_focus(_dom, hit);
                _activeCanvasId = hit;
                BOOL altHeld = (([NSEvent modifierFlags] & NSEventModifierFlagOption) != 0);
                _activeCanvasPanning = altHeld || (cv->active_brush.tool == MF_CANVAS_TOOL_PAN);
                _activeCanvasLastPt = pt;
                if (_activeCanvasPanning) {
                    [self _applyCssCursor:MF_CSS_CURSOR_GRABBING];
                } else {
                    float wx = 0.0f, wy = 0.0f;
                    if (mf_canvas_screen_to_world(cv, (float)pt.x, (float)pt.y, box.x, box.y, box.z, box.w, &wx, &wy)) {
                        mf_dom_canvas_stroke_begin(cv, wx, wy, pClamped);
                    }
                }
                handledNative = YES;
                [_gfx wake];
            }
        } else if (tag == MF_TAG_MF_NODE_GRAPH) {
            MfNodeGraph *g = [self _ensureGraphForNode:hit];
            if (g) {
                float gx = (float)pt.x - box.x;
                float gy = (float)pt.y - box.y;
                int32_t portId = mf_dom_graph_hit_port(g, gx, gy, 11.0f);
                int32_t nodeId = mf_dom_graph_hit_node(g, gx, gy);
                if (portId >= 0 && (uint32_t)portId < MF_GRAPH_MAX_PORTS && g->ports[portId].alive) {
                    _activeGraphId = hit;
                    _activeGraphWirePort = portId;
                    _activeGraphNode = -1;
                    handledNative = YES;
                    [_gfx wake];
                } else if (nodeId >= 0 && (uint32_t)nodeId < MF_GRAPH_MAX_NODES && g->nodes[nodeId].alive) {
                    for (uint32_t i = 0; i < MF_GRAPH_MAX_NODES; i++) {
                        if (g->nodes[i].alive) g->nodes[i].selected = ((int32_t)i == nodeId);
                    }
                    _activeGraphId = hit;
                    _activeGraphNode = nodeId;
                    _activeGraphWirePort = -1;
                    _activeGraphDragOffX = gx - g->nodes[nodeId].x;
                    _activeGraphDragOffY = gy - g->nodes[nodeId].y;
                    [self _applyCssCursor:MF_CSS_CURSOR_GRABBING];
                    handledNative = YES;
                    [_gfx wake];
                }
            }
        } else if (tag == MF_TAG_MF_XPBD) {
            MfXpbdWorld *w = [self _ensureXpbdForNode:hit box:(MfRect){ box.x, box.y, box.z, box.w }];
            if (w && w->particle_count > 1u) {
                float lx = (float)pt.x - box.x;
                float ly = (float)pt.y - box.y;
                float sx = 1.0f, sy = 1.0f;
                if (w->has_bounds && w->bounds.w > 1.0f && w->bounds.h > 1.0f) {
                    sx = (box.z - 16.0f) / w->bounds.w;
                    sy = (box.w - 16.0f) / w->bounds.h;
                    lx = w->bounds.x + (lx - 8.0f) / fmaxf(0.01f, sx);
                    ly = w->bounds.y + (ly - 8.0f) / fmaxf(0.01f, sy);
                }
                uint32_t bestIdx = w->particle_count - 1u;
                float bestD2 = 1e18f;
                for (uint32_t i = 0; i < w->particle_count; i++) {
                    if (w->particles[i].pinned) continue;
                    float dx = w->particles[i].x - lx;
                    float dy = w->particles[i].y - ly;
                    float d2 = dx * dx + dy * dy;
                    if (d2 < bestD2) { bestD2 = d2; bestIdx = i; }
                }
                float dirX = (lx < w->particles[bestIdx].x) ? 260.0f : -260.0f;
                mf_dom_xpbd_impulse(w, bestIdx, dirX, -90.0f);
                if (bestIdx > 1u) mf_dom_xpbd_impulse(w, bestIdx - 1u, dirX * 0.6f, -50.0f);
                if (bestIdx + 1u < w->particle_count) mf_dom_xpbd_impulse(w, bestIdx + 1u, dirX * 0.6f, -50.0f);
                handledNative = YES;
                [_gfx wake];
            }
        } else if (tag == MF_TAG_MF_CODE_EDITOR) {
            MfTextBuffer *buf = [self _ensureEditorForNode:hit];
            if (buf) {
                mf_dom_focus(_dom, hit);
                _activeEditorId = hit;
                BOOL shift = (([NSEvent modifierFlags] & NSEventModifierFlagShift) != 0);
                [self _setEditorCursorAtPoint:pt nodeId:hit extendSelection:shift];
                handledNative = YES;
                [_gfx wake];
            }
        } else if (tag == MF_TAG_MF_VIRTUAL_LIST) {
            float rowH = mf_dom_clampf(mf_dom_attr_f32(_dom, hit, "row-height", 32.0f), 14.0f, 240.0f);
            uint32_t totalCount = mf_dom_attr_u32(_dom, hit, "item-count", 100u);
            MfDomScrollSlot *sc = [self _scrollSlotForNode:hit];
            float relY = (float)pt.y - box.y + sc->physY.pos;
            if (relY >= 0.0f && totalCount > 0u) {
                uint32_t rowIdx = (uint32_t)(relY / rowH);
                if (rowIdx < totalCount) {
                    char sbuf[24];
                    snprintf(sbuf, sizeof(sbuf), "%u", rowIdx);
                    mf_dom_set_attr(_dom, hit, "selected", sbuf);
                    mf_dom_set_value_f32(_dom, hit, (float)rowIdx);
                    handledNative = YES;
                    [_gfx wake];
                }
            }
        }
    }

    BOOL domHandled = mf_dom_dispatch_mouse_down(_dom, (float)pt.x, (float)pt.y) ? YES : NO;
    return (handledNative || domHandled);
}

- (BOOL)handleMouseDraggedAt:(NSPoint)pt {
    float pressure = (_gfx && _gfx.lastPointerPressure > 0.0f) ? _gfx.lastPointerPressure : 0.5f;
    return [self handleMouseDraggedAt:pt pressure:pressure];
}

- (BOOL)handleMouseDraggedAt:(NSPoint)pt pressure:(float)pressure {
    if (!_dom || !isfinite(pt.x) || !isfinite(pt.y)) return NO;
    _lastMousePt = pt;
    float pClamped = mf_dom_clampf(pressure, 0.1f, 1.0f);

    if (_activeSplitPaneId != MF_DOM_INVALID) {
        return [self _updateSplitPane:_activeSplitPaneId atPoint:pt];
    }
    if (_activeColorWheelId != MF_DOM_INVALID) {
        BOOL ok = [self _updateColorWheel:_activeColorWheelId atPoint:pt];
        (void)mf_dom_dispatch_mouse_move(_dom, (float)pt.x, (float)pt.y);
        return ok;
    }
    if (_activeEditorId != MF_DOM_INVALID) {
        [self _setEditorCursorAtPoint:pt nodeId:_activeEditorId extendSelection:YES];
        [_gfx wake];
        return YES;
    }
    if (_activeCanvasId != MF_DOM_INVALID) {
        MfCanvas *cv = (MfCanvas *)mf_dom_get_node_data(_dom, _activeCanvasId, MF_DOM_TOOL_KIND_CANVAS);
        if (cv) {
            if (_activeCanvasPanning) {
                float dx = (float)(pt.x - _activeCanvasLastPt.x);
                float dy = (float)(pt.y - _activeCanvasLastPt.y);
                mf_dom_canvas_pan_by(cv, dx, dy);
                _activeCanvasLastPt = pt;
            } else {
                MfCssLayoutResult lr = mf_dom_get_layout(_dom, _activeCanvasId);
                simd_float4 box = mf_dom_box_screen_aabb(lr.world_matrix, lr.padding_box);
                float wx = 0.0f, wy = 0.0f;
                if (mf_canvas_screen_to_world(cv, (float)pt.x, (float)pt.y, box.x, box.y, box.z, box.w, &wx, &wy)) {
                    BOOL shift = (([NSEvent modifierFlags] & NSEventModifierFlagShift) != 0);
                    mf_dom_canvas_stroke_point(cv, wx, wy, pClamped, shift ? true : false);
                }
            }
            [_gfx wake];
            return YES;
        }
    }
    if (_activeGraphId != MF_DOM_INVALID) {
        MfNodeGraph *g = (MfNodeGraph *)mf_dom_get_node_data(_dom, _activeGraphId, MF_DOM_TOOL_KIND_GRAPH);
        if (g) {
            if (_activeGraphNode >= 0 && (uint32_t)_activeGraphNode < MF_GRAPH_MAX_NODES && g->nodes[_activeGraphNode].alive) {
                MfCssLayoutResult lr = mf_dom_get_layout(_dom, _activeGraphId);
                simd_float4 box = mf_dom_box_screen_aabb(lr.world_matrix, lr.padding_box);
                MfGraphNode *nd = &g->nodes[_activeGraphNode];
                float nx = (float)pt.x - box.x - _activeGraphDragOffX;
                float ny = (float)pt.y - box.y - _activeGraphDragOffY;
                nd->x = mf_dom_clampf(nx, 4.0f, fmaxf(4.0f, box.z - nd->w - 4.0f));
                nd->y = mf_dom_clampf(ny, 4.0f, fmaxf(4.0f, box.w - nd->h - 4.0f));
            }
            [_gfx wake];
            return YES;
        }
    }

    if (!_pointerCaptured && !mf_dom_pt_in_rect(pt, _lastRenderRect)) return NO;
    return mf_dom_dispatch_mouse_move(_dom, (float)pt.x, (float)pt.y) ? YES : NO;
}

- (BOOL)handleMouseUpAt:(NSPoint)pt {
    if (!_dom || !isfinite(pt.x) || !isfinite(pt.y)) return NO;
    _lastMousePt = pt;
    BOOL wasCap = _pointerCaptured;
    _pointerCaptured = NO;
    BOOL handledNative = NO;

    if (_activeSplitPaneId != MF_DOM_INVALID) {
        [self _updateSplitPane:_activeSplitPaneId atPoint:pt];
        _activeSplitPaneId = MF_DOM_INVALID;
        handledNative = YES;
    }
    if (_activeColorWheelId != MF_DOM_INVALID) {
        [self _updateColorWheel:_activeColorWheelId atPoint:pt];
        _activeColorWheelId = MF_DOM_INVALID;
        handledNative = YES;
    }
    if (_activeEditorId != MF_DOM_INVALID) {
        _activeEditorId = MF_DOM_INVALID;
        handledNative = YES;
    }
    if (_activeCanvasId != MF_DOM_INVALID) {
        MfCanvas *cv = (MfCanvas *)mf_dom_get_node_data(_dom, _activeCanvasId, MF_DOM_TOOL_KIND_CANVAS);
        if (cv && !_activeCanvasPanning) {
            mf_dom_canvas_stroke_end(cv);
        }
        _activeCanvasId = MF_DOM_INVALID;
        _activeCanvasPanning = NO;
        handledNative = YES;
        [_gfx wake];
    }
    if (_activeGraphId != MF_DOM_INVALID) {
        if (_activeGraphWirePort >= 0 && (uint32_t)_activeGraphWirePort < MF_GRAPH_MAX_PORTS) {
            MfNodeGraph *g = (MfNodeGraph *)mf_dom_get_node_data(_dom, _activeGraphId, MF_DOM_TOOL_KIND_GRAPH);
            if (g && g->ports[_activeGraphWirePort].alive) {
                MfCssLayoutResult lr = mf_dom_get_layout(_dom, _activeGraphId);
                simd_float4 box = mf_dom_box_screen_aabb(lr.world_matrix, lr.padding_box);
                int32_t targetPort = mf_dom_graph_hit_port(g, (float)pt.x - box.x, (float)pt.y - box.y, 14.0f);
                if (targetPort >= 0 && targetPort != _activeGraphWirePort &&
                    (uint32_t)targetPort < MF_GRAPH_MAX_PORTS && g->ports[targetPort].alive) {
                    uint32_t srcPort = (uint32_t)_activeGraphWirePort;
                    uint32_t dstPort = (uint32_t)targetPort;
                    if (g->ports[srcPort].dir == MF_PORT_INPUT && g->ports[dstPort].dir == MF_PORT_OUTPUT) {
                        uint32_t tmp = srcPort; srcPort = dstPort; dstPort = tmp;
                    }
                    int32_t edgeId = mf_dom_graph_add_edge(g, srcPort, dstPort);
                    if (edgeId >= 0) {
                        mf_dom_emit(_dom, _activeGraphId, MF_EVT_CHANGE, (float)pt.x, (float)pt.y, (float)edgeId, true);
                    }
                }
            }
        }
        _activeGraphId = MF_DOM_INVALID;
        _activeGraphNode = -1;
        _activeGraphWirePort = -1;
        handledNative = YES;
        [_gfx wake];
    }

    if (mf_dom_pt_in_rect(pt, _lastRenderRect)) {
        [self _applyCssCursor:[self _resolveCursorAt:pt]];
    } else {
        [self _applyCssCursor:MF_CSS_CURSOR_DEFAULT];
    }

    if (!wasCap && !handledNative && !mf_dom_pt_in_rect(pt, _lastRenderRect)) return NO;
    BOOL domHandled = mf_dom_dispatch_mouse_up(_dom, (float)pt.x, (float)pt.y) ? YES : NO;
    return (handledNative || domHandled);
}

- (BOOL)_applyPhysicsScrollToNode:(uint32_t)targetId
                               dx:(float)dx
                               dy:(float)dy
                       isTrackpad:(BOOL)isTrackpad
                    isTouchActive:(BOOL)isTouchActive
                     isOsMomentum:(BOOL)isOsMomentum
                        allowBounce:(BOOL)allowBounce
                               at:(NSPoint)pt {
    float maxX = 0.0f, maxY = 0.0f, vpW = 0.0f, vpH = 0.0f;
    BOOL canX = NO, canY = NO;
    if (![self _scrollBoundsForNode:targetId outMaxX:&maxX outMaxY:&maxY
                            outCanX:&canX outCanY:&canY outVpW:&vpW outVpH:&vpH]) {
        return NO;
    }

    MfDomScrollSlot *sl = [self _scrollSlotForNode:targetId];
    float domX = 0.0f, domY = 0.0f;
    mf_dom_get_scroll(_dom, targetId, &domX, &domY);
    if (!sl->inTouch) {
        if (canX && fabsf(domX - sl->lastSyncedX) > 0.5f && fabsf(sl->physX.vel) < 1.0f &&
            sl->physX.pos >= 0.0f && sl->physX.pos <= sl->physX.max_pos) {
            sl->physX.pos = domX;
            sl->physX.vel = 0.0f;
            sl->lastSyncedX = domX;
        }
        if (canY && fabsf(domY - sl->lastSyncedY) > 0.5f && fabsf(sl->physY.vel) < 1.0f &&
            sl->physY.pos >= 0.0f && sl->physY.pos <= sl->physY.max_pos) {
            sl->physY.pos = domY;
            sl->physY.vel = 0.0f;
            sl->lastSyncedY = domY;
        }
    }

    sl->physX.min_pos = 0.0f;
    sl->physX.max_pos = maxX;
    sl->physY.min_pos = 0.0f;
    sl->physY.max_pos = maxY;

    float dpx = (canX && maxX > 0.01f) ? -dx : 0.0f;
    float dpy = (canY && maxY > 0.01f) ? -dy : 0.0f;
    if (fabsf(dpx) < 1e-5f && fabsf(dpy) < 1e-5f) return NO;

    /* Check if scrolling inward or able to move before consuming (preserves scroll chaining) */
    BOOL canMoveX = (dpx < 0.0f && sl->physX.pos > 0.01f) || (dpx > 0.0f && sl->physX.pos < maxX - 0.01f);
    BOOL canMoveY = (dpy < 0.0f && sl->physY.pos > 0.01f) || (dpy > 0.0f && sl->physY.pos < maxY - 0.01f);
    if (!canMoveX && !canMoveY && !allowBounce) {
        return NO;
    }

    float prevPosX = sl->physX.pos;
    float prevPosY = sl->physY.pos;

    if (isTrackpad) {
        /* Trackpad: 1:1 native tracking + macOS rubber-band elasticity, zero scroll-fighting */
        sl->physX.vel = 0.0f;
        sl->physY.vel = 0.0f;
        sl->inTouch = isTouchActive;

        if (fabsf(dpx) > 1e-5f) {
            BOOL overX = (sl->physX.pos <= 0.0f && dpx < 0.0f) || (sl->physX.pos >= maxX && dpx > 0.0f);
            float maxOverX = fminf(isOsMomentum ? 48.0f : 96.0f, fmaxf(24.0f, vpW * 0.30f));
            float stepX = overX ? (dpx * (isOsMomentum ? 0.18f : 0.35f)) : dpx;
            sl->physX.pos = mf_dom_clampf(sl->physX.pos + stepX, -maxOverX, maxX + maxOverX);
        }
        if (fabsf(dpy) > 1e-5f) {
            BOOL overY = (sl->physY.pos <= 0.0f && dpy < 0.0f) || (sl->physY.pos >= maxY && dpy > 0.0f);
            float maxOverY = fminf(isOsMomentum ? 48.0f : 96.0f, fmaxf(24.0f, vpH * 0.30f));
            float stepY = overY ? (dpy * (isOsMomentum ? 0.18f : 0.35f)) : dpy;
            sl->physY.pos = mf_dom_clampf(sl->physY.pos + stepY, -maxOverY, maxY + maxOverY);
        }
    } else {
        /* Discrete mouse wheel: immediate tactile delta + smooth exponential momentum impulse */
        sl->inTouch = NO;
        if (fabsf(dpx) > 1e-5f) {
            if ((sl->physX.vel > 0.0f && dpx < 0.0f) || (sl->physX.vel < 0.0f && dpx > 0.0f)) {
                sl->physX.vel = 0.0f;
            }
            float nextVx = mf_dom_clampf(sl->physX.vel + dpx * 5.2f, -2400.0f, 2400.0f);
            mf_scroll_impulse(&sl->physX, dpx, nextVx);
            float maxOverX = fminf(48.0f, fmaxf(16.0f, vpW * 0.18f));
            sl->physX.pos = mf_dom_clampf(sl->physX.pos, -maxOverX, maxX + maxOverX);
        }
        if (fabsf(dpy) > 1e-5f) {
            if ((sl->physY.vel > 0.0f && dpy < 0.0f) || (sl->physY.vel < 0.0f && dpy > 0.0f)) {
                sl->physY.vel = 0.0f;
            }
            float nextVy = mf_dom_clampf(sl->physY.vel + dpy * 5.2f, -2400.0f, 2400.0f);
            mf_scroll_impulse(&sl->physY, dpy, nextVy);
            float maxOverY = fminf(48.0f, fmaxf(16.0f, vpH * 0.18f));
            sl->physY.pos = mf_dom_clampf(sl->physY.pos, -maxOverY, maxY + maxOverY);
        }
    }

    BOOL moved = (fabsf(sl->physX.pos - prevPosX) > 0.01f || fabsf(sl->physY.pos - prevPosY) > 0.01f ||
                  fabsf(sl->physX.vel) >= 1.0f || fabsf(sl->physY.vel) >= 1.0f);
    if (!moved) return NO;

    float clampedX = canX ? mf_dom_clampf(sl->physX.pos, 0.0f, maxX) : domX;
    float clampedY = canY ? mf_dom_clampf(sl->physY.pos, 0.0f, maxY) : domY;
    mf_dom_set_scroll(_dom, targetId, clampedX, clampedY);
    sl->lastSyncedX = clampedX;
    sl->lastSyncedY = clampedY;

    MfDomTag tag = mf_dom_get_tag(_dom, targetId);
    if (tag != MF_TAG_MF_VIRTUAL_LIST && tag != MF_TAG_MF_CODE_EDITOR) {
        mf_dom_emit(_dom, targetId, MF_EVT_SCROLL, (float)pt.x, (float)pt.y, clampedY, false);
    }
    [_gfx wake];
    return YES;
}

- (void)_releaseAllScrollTouches {
    BOOL needWake = NO;
    for (int i = 0; i < MF_DOM_MAX_SCROLL_CACHE; i++) {
        MfDomScrollSlot *sl = &_scrollSlots[i];
        if (!sl->used) continue;
        sl->inTouch = NO;
        if (sl->physX.pos < sl->physX.min_pos || sl->physX.pos > sl->physX.max_pos ||
            sl->physY.pos < sl->physY.min_pos || sl->physY.pos > sl->physY.max_pos) {
            needWake = YES;
        }
    }
    if (needWake) [_gfx wake];
}

- (BOOL)handleScrollDeltaX:(CGFloat)deltaX
                    deltaY:(CGFloat)deltaY
                   precise:(BOOL)precise
                     phase:(NSEventPhase)phase
             momentumPhase:(NSEventPhase)momentumPhase
                        at:(NSPoint)pt {
    if (!_dom || !isfinite(pt.x) || !isfinite(pt.y)) return NO;
    float dx = isfinite((float)deltaX) ? (float)deltaX : 0.0f;
    float dy = isfinite((float)deltaY) ? (float)deltaY : 0.0f;
    BOOL inRect = mf_dom_pt_in_rect(pt, _lastRenderRect);

    BOOL isTrackpad = (precise || phase != NSEventPhaseNone || momentumPhase != NSEventPhaseNone);
    BOOL isTouchActive = (phase == NSEventPhaseBegan || phase == NSEventPhaseChanged || phase == NSEventPhaseStationary);
    BOOL isOsMomentum  = (momentumPhase == NSEventPhaseBegan || momentumPhase == NSEventPhaseChanged);

    NSPoint targetPt = pt;
    if (phase == NSEventPhaseMayBegin || phase == NSEventPhaseBegan) {
        _scrollGestureActive = inRect;
        _scrollGestureOrigin = pt;
        _scrollGestureNodeId = MF_DOM_INVALID;
        if (!inRect) return NO;
    } else if (phase == NSEventPhaseChanged || phase == NSEventPhaseStationary) {
        if (!_scrollGestureActive && !inRect) return NO;
        if (!_scrollGestureActive && inRect) {
            _scrollGestureActive = YES;
            _scrollGestureOrigin = pt;
            _scrollGestureNodeId = MF_DOM_INVALID;
        }
        if (!inRect) targetPt = _scrollGestureOrigin;
    } else if (phase == NSEventPhaseEnded || phase == NSEventPhaseCancelled) {
        [self _releaseAllScrollTouches];
        if (!_scrollGestureActive && !inRect) return NO;
        if (!inRect) targetPt = _scrollGestureOrigin;
        if (phase == NSEventPhaseCancelled) {
            _scrollGestureActive = NO;
            _scrollGestureNodeId = MF_DOM_INVALID;
        }
    } else if (momentumPhase == NSEventPhaseBegan || momentumPhase == NSEventPhaseChanged) {
        if (!_scrollGestureActive) return NO;
        if (!inRect) targetPt = _scrollGestureOrigin;
    } else if (momentumPhase == NSEventPhaseEnded || momentumPhase == NSEventPhaseCancelled) {
        [self _releaseAllScrollTouches];
        _scrollGestureActive = NO;
        _scrollGestureNodeId = MF_DOM_INVALID;
        return NO;
    } else {
        _scrollGestureActive = NO;
        _scrollGestureNodeId = MF_DOM_INVALID;
        if (!inRect) return NO;
        if (!precise) {
            dx *= 18.0f;
            dy *= 18.0f;
        }
    }

    if (fabsf(dx) < 1e-5f && fabsf(dy) < 1e-5f) return NO;

    /* Scroll open <mf-palette> list if pointer is over it */
    uint32_t openPal = [self _topmostOpenOverlayMatchingPaletteOnly:YES];
    if (openPal != MF_DOM_INVALID) {
        MfDomPaletteAttach *att = (MfDomPaletteAttach *)mf_dom_get_node_data(_dom, openPal, MF_DOM_HOST_KIND_PALETTE);
        if (att) {
            MfCssLayoutResult lr = mf_dom_get_layout(_dom, openPal);
            simd_float4 box = mf_dom_box_screen_aabb(lr.world_matrix, lr.border_box);
            if (mf_dom_pt_in_rect(targetPt, box)) {
                int matchIdx[MF_DOM_PALETTE_MAX_MATCHES];
                int matchCount = [self _filterPalette:att outIndices:matchIdx maxOut:MF_DOM_PALETTE_MAX_MATCHES];
                float headerH = fminf(40.0f, box.w * 0.45f);
                float footerH = (box.w >= 116.0f) ? 22.0f : 0.0f;
                float listH = fmaxf(0.0f, box.w - headerH - footerH - 4.0f);
                float maxSc = fmaxf(0.0f, (float)matchCount * 32.0f - listH);
                float nextY = mf_dom_clampf(att->scrollY - dy, 0.0f, maxSc);
                if (fabsf(nextY - att->scrollY) > 0.01f) {
                    att->scrollY = nextY;
                    [_gfx wake];
                    return YES;
                }
                return NO;
            }
        }
    }

    /* Native zoom for <mf-canvas> */
    uint32_t hit = mf_dom_hit_test(_dom, (float)targetPt.x, (float)targetPt.y);
    if (hit != MF_DOM_INVALID && mf_dom_get_tag(_dom, hit) == MF_TAG_MF_CANVAS) {
        MfCanvas *cv = [self _ensureCanvasForNode:hit];
        if (cv) {
            MfCssLayoutResult lr = mf_dom_get_layout(_dom, hit);
            simd_float4 box = mf_dom_box_screen_aabb(lr.world_matrix, lr.padding_box);
            float clampedDy = mf_dom_clampf(dy, -60.0f, 60.0f);
            float zoomFactor = expf(clampedDy * (precise ? 0.008f : 0.006f));
            mf_dom_canvas_zoom_at(cv, (float)targetPt.x, (float)targetPt.y,
                                  box.x, box.y, box.z, box.w, zoomFactor);
            [_gfx wake];
            return YES;
        }
    }

    /* If latched to a scrollable node during an active trackpad gesture, keep routing to it */
    if (_scrollGestureActive && _scrollGestureNodeId != MF_DOM_INVALID) {
        if ([self _applyPhysicsScrollToNode:_scrollGestureNodeId dx:dx dy:dy
                                 isTrackpad:isTrackpad isTouchActive:isTouchActive
                               isOsMomentum:isOsMomentum allowBounce:YES at:targetPt]) {
            return YES;
        }
    }

    /* Walk hit -> root to find scrollable container (supports scroll chaining + outermost rubber-band) */
    uint32_t candidates[64];
    uint32_t candCount = 0u;
    uint32_t cur = (hit != MF_DOM_INVALID) ? hit : mf_dom_root(_dom);
    uint32_t guard = 0u;
    while (cur != MF_DOM_INVALID && guard++ < 64u) {
        float mx = 0.0f, my = 0.0f;
        BOOL cx = NO, cy = NO;
        if ([self _scrollBoundsForNode:cur outMaxX:&mx outMaxY:&my outCanX:&cx outCanY:&cy outVpW:NULL outVpH:NULL]) {
            if ((cx && mx > 0.01f) || (cy && my > 0.01f)) {
                candidates[candCount++] = cur;
            }
        }
        cur = mf_dom_parent(_dom, cur);
    }

    for (uint32_t ci = 0u; ci < candCount; ci++) {
        BOOL isOutermost = (ci + 1u == candCount);
        if ([self _applyPhysicsScrollToNode:candidates[ci] dx:dx dy:dy
                                 isTrackpad:isTrackpad isTouchActive:isTouchActive
                               isOsMomentum:isOsMomentum allowBounce:isOutermost at:targetPt]) {
            if (_scrollGestureActive) _scrollGestureNodeId = candidates[ci];
            return YES;
        }
    }
    return NO;
}

- (BOOL)handleScrollEvent:(NSEvent *)event at:(NSPoint)pt {
    if (!_dom || !event) return NO;
    BOOL precise = event.hasPreciseScrollingDeltas ? YES : NO;
    CGFloat dx = event.scrollingDeltaX;
    CGFloat dy = event.scrollingDeltaY;
    if (!precise && (event.modifierFlags & NSEventModifierFlagShift) && dx == 0.0 && dy != 0.0) {
        dx = dy;
        dy = 0.0;
    }
    return [self handleScrollDeltaX:dx
                             deltaY:dy
                            precise:precise
                              phase:event.phase
                      momentumPhase:event.momentumPhase
                                 at:pt];
}

- (BOOL)handleMagnify:(CGFloat)magnification at:(NSPoint)pt {
    if (!_dom || !isfinite((double)magnification) || !isfinite(pt.x) || !isfinite(pt.y)) return NO;
    if (!mf_dom_pt_in_rect(pt, _lastRenderRect)) return NO;
    float mag = mf_dom_clampf((float)magnification, -0.6f, 0.6f);
    if (fabsf(mag) < 1e-5f) return NO;

    uint32_t cur = mf_dom_hit_test(_dom, (float)pt.x, (float)pt.y);
    uint32_t guard = 0u;
    while (cur != MF_DOM_INVALID && guard++ < 64u) {
        if (mf_dom_get_tag(_dom, cur) == MF_TAG_MF_CANVAS) {
            MfCanvas *cv = [self _ensureCanvasForNode:cur];
            if (!cv) return NO;
            MfCssLayoutResult lr = mf_dom_get_layout(_dom, cur);
            simd_float4 box = mf_dom_box_screen_aabb(lr.world_matrix, lr.padding_box);
            float factor = expf(mag);
            mf_dom_canvas_zoom_at(cv, (float)pt.x, (float)pt.y,
                                  box.x, box.y, box.z, box.w, factor);
            [_gfx wake];
            return YES;
        }
        cur = mf_dom_parent(_dom, cur);
    }
    return NO;
}

- (BOOL)_handlePaletteKeyDown:(NSEvent *)event nodeId:(uint32_t)palId {
    MfDomPaletteAttach *att = (MfDomPaletteAttach *)mf_dom_get_node_data(_dom, palId, MF_DOM_HOST_KIND_PALETTE);
    NSEventModifierFlags mods = event.modifierFlags;
    BOOL cmd  = (mods & NSEventModifierFlagCommand) != 0;
    BOOL ctrl = (mods & NSEventModifierFlagControl) != 0;
    unsigned short kc = event.keyCode;

    if (kc == 53) { /* Escape closes palette */
        [self _closeOverlayNode:palId atPoint:_lastMousePt];
        return YES;
    }
    if (!att) return NO;

    int matchIdx[MF_DOM_PALETTE_MAX_MATCHES];
    int matchCount = [self _filterPalette:att outIndices:matchIdx maxOut:MF_DOM_PALETTE_MAX_MATCHES];
    if (matchCount <= 0) att->selectedIndex = 0;
    else {
        if (att->selectedIndex < 0) att->selectedIndex = 0;
        if (att->selectedIndex >= matchCount) att->selectedIndex = matchCount - 1;
    }

    if (kc == 126) { /* Up Arrow */
        if (matchCount > 0) {
            att->selectedIndex = (att->selectedIndex - 1 + matchCount) % matchCount;
            MfCssLayoutResult lr = mf_dom_get_layout(_dom, palId);
            float headerH = fminf(40.0f, lr.border_box.h * 0.45f);
            float footerH = (lr.border_box.h >= 116.0f) ? 22.0f : 0.0f;
            float listH = fmaxf(32.0f, lr.border_box.h - headerH - footerH - 4.0f);
            float rowY = (float)att->selectedIndex * 32.0f;
            if (rowY < att->scrollY) att->scrollY = rowY;
            else if (rowY + 32.0f > att->scrollY + listH) att->scrollY = rowY + 32.0f - listH;
        }
        [_gfx wake];
        return YES;
    } else if (kc == 125) { /* Down Arrow */
        if (matchCount > 0) {
            att->selectedIndex = (att->selectedIndex + 1) % matchCount;
            MfCssLayoutResult lr = mf_dom_get_layout(_dom, palId);
            float headerH = fminf(40.0f, lr.border_box.h * 0.45f);
            float footerH = (lr.border_box.h >= 116.0f) ? 22.0f : 0.0f;
            float listH = fmaxf(32.0f, lr.border_box.h - headerH - footerH - 4.0f);
            float rowY = (float)att->selectedIndex * 32.0f;
            if (rowY + 32.0f > att->scrollY + listH) att->scrollY = rowY + 32.0f - listH;
            else if (rowY < att->scrollY) att->scrollY = rowY;
        }
        [_gfx wake];
        return YES;
    } else if (kc == 36 || kc == 76) { /* Enter / Return */
        if (matchCount > 0) {
            int origIdx = matchIdx[att->selectedIndex];
            [self _executePalette:palId attachment:att matchIndex:origIdx atPoint:_lastMousePt];
        } else {
            [self _closeOverlayNode:palId atPoint:_lastMousePt];
        }
        return YES;
    } else if (kc == 51) { /* Backspace */
        if (cmd) {
            att->query[0] = '\0';
            att->queryLen = 0u;
        } else if (att->queryLen > 0u) {
            size_t prev = mf_dom_utf8_prev_cluster(att->query, att->queryLen, att->queryLen);
            att->queryLen = (uint32_t)prev;
            att->query[att->queryLen] = '\0';
        }
        att->selectedIndex = 0;
        att->scrollY = 0.0f;
        [_gfx wake];
        return YES;
    }

    if (cmd || ctrl) return NO;

    NSString *nsChars = event.characters;
    if (nsChars.length > 0) {
        unichar ch0 = [nsChars characterAtIndex:0];
        BOOL isFnKey = (ch0 >= 0xF700 && ch0 <= 0xF8FF) || ch0 == 0x7F || ch0 < 0x20;
        if (!isFnKey) {
            const char *u8 = nsChars.UTF8String;
            size_t ulen = u8 ? strlen(u8) : 0u;
            if (ulen > 0u && att->queryLen + ulen < MF_DOM_PALETTE_QUERY_CAP) {
                memcpy(att->query + att->queryLen, u8, ulen);
                att->queryLen += (uint32_t)ulen;
                att->query[att->queryLen] = '\0';
                att->selectedIndex = 0;
                att->scrollY = 0.0f;
                [_gfx wake];
                return YES;
            }
        }
    }
    return NO;
}

- (BOOL)_handleCodeEditorKeyDown:(NSEvent *)event nodeId:(uint32_t)fid {
    MfTextBuffer *buf = [self _ensureEditorForNode:fid];
    if (!buf) return NO;
    NSEventModifierFlags mods = event.modifierFlags;
    BOOL shift = (mods & NSEventModifierFlagShift) != 0;
    BOOL cmd   = (mods & NSEventModifierFlagCommand) != 0;
    BOOL ctrl  = (mods & NSEventModifierFlagControl) != 0;
    BOOL alt   = (mods & NSEventModifierFlagOption) != 0;
    unsigned short kc = event.keyCode;

    if (cmd) {
        if (kc == 123) { /* Cmd+Left => Line start */
            mf_dom_editor_navigate(buf, MF_NAV_LINE_START, shift ? true : false);
            [self _ensureEditorCaretVisible:fid buffer:buf];
            [_gfx wake];
            return YES;
        } else if (kc == 124) { /* Cmd+Right => Line end */
            mf_dom_editor_navigate(buf, MF_NAV_LINE_END, shift ? true : false);
            [self _ensureEditorCaretVisible:fid buffer:buf];
            [_gfx wake];
            return YES;
        } else if (kc == 126 || kc == 115) { /* Cmd+Up / Cmd+Home => Doc start */
            mf_dom_editor_navigate(buf, MF_NAV_DOC_START, shift ? true : false);
            [self _ensureEditorCaretVisible:fid buffer:buf];
            [_gfx wake];
            return YES;
        } else if (kc == 125 || kc == 119) { /* Cmd+Down / Cmd+End => Doc end */
            mf_dom_editor_navigate(buf, MF_NAV_DOC_END, shift ? true : false);
            [self _ensureEditorCaretVisible:fid buffer:buf];
            [_gfx wake];
            return YES;
        }
        NSString *ci = [event.charactersIgnoringModifiers lowercaseString];
        if ([ci isEqualToString:@"z"]) {
            if (shift) mf_dom_editor_redo(buf);
            else       mf_dom_editor_undo(buf);
            [self _ensureEditorCaretVisible:fid buffer:buf];
            [_gfx wake];
            return YES;
        } else if ([ci isEqualToString:@"a"]) {
            mf_dom_editor_navigate(buf, MF_NAV_SELECT_ALL, false);
            [_gfx wake];
            return YES;
        } else if ([ci isEqualToString:@"c"]) {
            char clip[4096];
            size_t n = mf_textbuf_has_selection(buf)
                ? mf_textbuf_copy_selection(buf, clip, sizeof(clip))
                : mf_dom_editor_get_text(buf, clip, sizeof(clip));
            if (n > 0) mf_dom_platform_clipboard_set(clip);
            return YES;
        } else if ([ci isEqualToString:@"x"]) {
            char clip[4096];
            if (mf_textbuf_has_selection(buf)) {
                size_t n = mf_textbuf_copy_selection(buf, clip, sizeof(clip));
                if (n > 0) mf_dom_platform_clipboard_set(clip);
                mf_textbuf_delete_selection(buf);
                [self _ensureEditorCaretVisible:fid buffer:buf];
                [_gfx wake];
            }
            return YES;
        } else if ([ci isEqualToString:@"v"]) {
            char clip[2048];
            size_t n = mf_dom_platform_clipboard_get(clip, sizeof(clip));
            if (n > 0) {
                mf_textbuf_break_undo_group(buf);
                mf_dom_editor_insert(buf, clip, n);
                mf_textbuf_break_undo_group(buf);
                [self _ensureEditorCaretVisible:fid buffer:buf];
                [_gfx wake];
            }
            return YES;
        }
        return NO;
    }
    if (ctrl) return NO;

    if (kc == 51) { /* Backspace */
        mf_textbuf_backspace(buf);
        [self _ensureEditorCaretVisible:fid buffer:buf];
        [_gfx wake];
        return YES;
    } else if (kc == 117) { /* Forward delete */
        mf_textbuf_delete_forward(buf);
        [self _ensureEditorCaretVisible:fid buffer:buf];
        [_gfx wake];
        return YES;
    } else if (kc == 36 || kc == 76) { /* Enter */
        mf_textbuf_break_undo_group(buf);
        mf_dom_editor_insert(buf, "\n", 1u);
        mf_textbuf_break_undo_group(buf);
        [self _ensureEditorCaretVisible:fid buffer:buf];
        [_gfx wake];
        return YES;
    } else if (kc == 48) { /* Tab */
        mf_textbuf_break_undo_group(buf);
        mf_dom_editor_insert(buf, "    ", 4u);
        mf_textbuf_break_undo_group(buf);
        [self _ensureEditorCaretVisible:fid buffer:buf];
        [_gfx wake];
        return YES;
    } else if (kc == 123) { /* Left */
        mf_dom_editor_navigate(buf, alt ? MF_NAV_WORD_LEFT : MF_NAV_LEFT, shift ? true : false);
        mf_textbuf_break_undo_group(buf);
        [self _ensureEditorCaretVisible:fid buffer:buf];
        [_gfx wake];
        return YES;
    } else if (kc == 124) { /* Right */
        mf_dom_editor_navigate(buf, alt ? MF_NAV_WORD_RIGHT : MF_NAV_RIGHT, shift ? true : false);
        mf_textbuf_break_undo_group(buf);
        [self _ensureEditorCaretVisible:fid buffer:buf];
        [_gfx wake];
        return YES;
    } else if (kc == 125) { /* Down */
        mf_dom_editor_navigate(buf, MF_NAV_DOWN, shift ? true : false);
        mf_textbuf_break_undo_group(buf);
        [self _ensureEditorCaretVisible:fid buffer:buf];
        [_gfx wake];
        return YES;
    } else if (kc == 126) { /* Up */
        mf_dom_editor_navigate(buf, MF_NAV_UP, shift ? true : false);
        mf_textbuf_break_undo_group(buf);
        [self _ensureEditorCaretVisible:fid buffer:buf];
        [_gfx wake];
        return YES;
    } else if (kc == 115) { /* Home */
        mf_dom_editor_navigate(buf, MF_NAV_LINE_START, shift ? true : false);
        mf_textbuf_break_undo_group(buf);
        [self _ensureEditorCaretVisible:fid buffer:buf];
        [_gfx wake];
        return YES;
    } else if (kc == 119) { /* End */
        mf_dom_editor_navigate(buf, MF_NAV_LINE_END, shift ? true : false);
        mf_textbuf_break_undo_group(buf);
        [self _ensureEditorCaretVisible:fid buffer:buf];
        [_gfx wake];
        return YES;
    } else if (kc == 53) { /* Escape */
        if (mf_textbuf_has_selection(buf)) {
            mf_dom_editor_set_cursor(buf, mf_textbuf_cursor_byte(buf), false);
            [_gfx wake];
            return YES;
        }
        uint32_t openOv = [self _topmostOpenOverlayMatchingPaletteOnly:NO];
        if (openOv != MF_DOM_INVALID) {
            [self _closeOverlayNode:openOv atPoint:_lastMousePt];
            return YES;
        }
        mf_dom_focus(_dom, MF_DOM_INVALID);
        [_gfx wake];
        return YES;
    }

    NSString *nsChars = event.characters;
    if (nsChars.length > 0) {
        unichar ch0 = [nsChars characterAtIndex:0];
        BOOL isFnKey = (ch0 >= 0xF700 && ch0 <= 0xF8FF) || ch0 == 0x7F || ch0 < 0x20;
        if (!isFnKey) {
            const char *u8 = nsChars.UTF8String;
            if (u8 && *u8) {
                mf_dom_editor_insert(buf, u8, strlen(u8));
                [self _ensureEditorCaretVisible:fid buffer:buf];
                [_gfx wake];
                return YES;
            }
        }
    }
    return NO;
}

- (BOOL)handleKeyDownEvent:(NSEvent *)event {
    if (!_dom || !event) return NO;
    NSEventModifierFlags mods = event.modifierFlags;
    BOOL shift = (mods & NSEventModifierFlagShift) != 0;
    BOOL cmd   = (mods & NSEventModifierFlagCommand) != 0;
    BOOL ctrl  = (mods & NSEventModifierFlagControl) != 0;

    /* 1. Open Spotlight <mf-palette> captures typing, arrows, Enter & Escape */
    uint32_t openPal = [self _topmostOpenOverlayMatchingPaletteOnly:YES];
    if (openPal != MF_DOM_INVALID) {
        if ([self _handlePaletteKeyDown:event nodeId:openPal]) return YES;
    }

    /* 2. Focused native controls (<mf-code-editor>, <mf-canvas>) */
    uint32_t fid = mf_dom_focused_node(_dom);
    if (fid != MF_DOM_INVALID) {
        MfDomTag ft = mf_dom_get_tag(_dom, fid);
        if (ft == MF_TAG_MF_CODE_EDITOR) {
            return [self _handleCodeEditorKeyDown:event nodeId:fid];
        }
        if (ft == MF_TAG_MF_CANVAS && cmd) {
            MfCanvas *cv = (MfCanvas *)mf_dom_get_node_data(_dom, fid, MF_DOM_TOOL_KIND_CANVAS);
            NSString *ci = [event.charactersIgnoringModifiers lowercaseString];
            if (cv && [ci isEqualToString:@"z"]) {
                if (shift) mf_dom_canvas_redo(cv);
                else       mf_dom_canvas_undo(cv);
                [_gfx wake];
                return YES;
            }
        }
    }

    /* 3. Escape closes topmost open <mf-modal> or <mf-drawer> */
    if (!cmd && !ctrl && event.keyCode == 53) {
        uint32_t openOv = [self _topmostOpenOverlayMatchingPaletteOnly:NO];
        if (openOv != MF_DOM_INVALID) {
            [self _closeOverlayNode:openOv atPoint:_lastMousePt];
            return YES;
        }
    }

    if (cmd || ctrl) {
        if (cmd && fid != MF_DOM_INVALID) {
            MfDomTag ft = mf_dom_get_tag(_dom, fid);
            if (ft == MF_TAG_INPUT || ft == MF_TAG_TEXTAREA) {
                NSString *ci = [event.charactersIgnoringModifiers lowercaseString];
                if ([ci isEqualToString:@"c"]) {
                    size_t len = 0;
                    const char *cur = mf_dom_get_value_str(_dom, fid, &len);
                    if (cur) mf_clipboard_set(cur);
                    return YES;
                } else if ([ci isEqualToString:@"x"]) {
                    size_t len = 0;
                    const char *cur = mf_dom_get_value_str(_dom, fid, &len);
                    if (cur && len > 0) {
                        mf_clipboard_set(cur);
                        mf_dom_set_value_str(_dom, fid, "", 0);
                    }
                    return YES;
                } else if ([ci isEqualToString:@"v"]) {
                    char clip[1024];
                    size_t clen = mf_clipboard_get(clip, sizeof(clip));
                    if (clen > 0) {
                        if (ft == MF_TAG_INPUT) {
                            for (size_t i = 0; i < clen; i++) {
                                if (clip[i] == '\r' || clip[i] == '\n') clip[i] = ' ';
                            }
                        }
                        size_t curLen = 0;
                        const char *cur = mf_dom_get_value_str(_dom, fid, &curLen);
                        if (!cur) curLen = 0;
                        const size_t maxCombined = 65535u;
                        if (curLen < maxCombined) {
                            size_t avail = maxCombined - curLen;
                            size_t add = clen < avail ? clen : avail;
                            if (add < clen) {
                                while (add > 0 && ((unsigned char)clip[add] & 0xC0) == 0x80) add--;
                            }
                            if (add > 0) {
                                char stackBuf[1536];
                                size_t totalLen = curLen + add;
                                char *dst = (totalLen < sizeof(stackBuf)) ? stackBuf : (char *)malloc(totalLen + 1u);
                                if (dst) {
                                    if (curLen > 0) memcpy(dst, cur, curLen);
                                    memcpy(dst + curLen, clip, add);
                                    dst[totalLen] = '\0';
                                    mf_dom_set_value_str(_dom, fid, dst, totalLen);
                                    if (dst != stackBuf) free(dst);
                                }
                            }
                        }
                    }
                    return YES;
                }
            }
        }
        return NO;
    }

    uint32_t code = 0;
    switch (event.keyCode) {
        case 36: case 76: code = MF_DOM_KEY_ENTER; break;
        case 48: code = MF_DOM_KEY_TAB; break;
        case 51: code = MF_DOM_KEY_BACKSPACE; break;
        case 53: code = MF_DOM_KEY_ESCAPE; break;
        case 49: code = MF_DOM_KEY_SPACE; break;
        case 123: code = MF_DOM_KEY_LEFT; break;
        case 124: code = MF_DOM_KEY_RIGHT; break;
        case 125: code = MF_DOM_KEY_DOWN; break;
        case 126: code = MF_DOM_KEY_UP; break;
        default: break;
    }
    const char *chars = NULL;
    size_t len = 0;
    if (code == 0 || code == MF_DOM_KEY_SPACE) {
        NSString *nsChars = event.characters;
        if (nsChars.length > 0) {
            unichar ch0 = [nsChars characterAtIndex:0];
            BOOL isFnKey = (ch0 >= 0xF700 && ch0 <= 0xF8FF) || ch0 == 0x7F || ch0 < 0x20;
            if (!isFnKey) {
                chars = nsChars.UTF8String;
                len = chars ? strlen(chars) : 0;
            }
        }
    }
    if (code == 0 && len == 0) return NO;
    return mf_dom_dispatch_key(_dom, code, chars, len, shift) ? YES : NO;
}

- (BOOL)hasFocusedTextInput {
    if (!_dom) return NO;
    if ([self _topmostOpenOverlayMatchingPaletteOnly:YES] != MF_DOM_INVALID) return YES;
    uint32_t fid = mf_dom_focused_node(_dom);
    if (fid == MF_DOM_INVALID) return NO;
    MfDomTag t = mf_dom_get_tag(_dom, fid);
    return (t == MF_TAG_INPUT || t == MF_TAG_TEXTAREA || t == MF_TAG_MF_CODE_EDITOR) ? YES : NO;
}

/* =========================================================================
 * MFMetalSceneDelegate Implementation (Standalone Mode)
 * ========================================================================= */
- (BOOL)metalContext:(MFMetalContext *)ctx updateAndDrawWithDt:(float)dt time:(double)nowSec {
    (void)ctx;
    return [self updateAndRenderWithDt:dt time:nowSec];
}
- (void)metalContext:(MFMetalContext *)ctx mouseMovedAt:(NSPoint)pt {
    (void)ctx; if ([self handleMouseMovedAt:pt]) [_gfx wake];
}
- (void)metalContext:(MFMetalContext *)ctx mouseDownAt:(NSPoint)pt {
    (void)ctx; if ([self handleMouseDownAt:pt]) [_gfx wake];
}
- (void)metalContext:(MFMetalContext *)ctx mouseDownAt:(NSPoint)pt pressure:(float)pressure {
    (void)ctx; if ([self handleMouseDownAt:pt pressure:pressure]) [_gfx wake];
}
- (void)metalContext:(MFMetalContext *)ctx mouseDraggedAt:(NSPoint)pt {
    (void)ctx; if ([self handleMouseDraggedAt:pt]) [_gfx wake];
}
- (void)metalContext:(MFMetalContext *)ctx mouseDraggedAt:(NSPoint)pt pressure:(float)pressure {
    (void)ctx; if ([self handleMouseDraggedAt:pt pressure:pressure]) [_gfx wake];
}
- (void)metalContext:(MFMetalContext *)ctx mouseUpAt:(NSPoint)pt {
    (void)ctx; if ([self handleMouseUpAt:pt]) [_gfx wake];
}
- (void)metalContext:(MFMetalContext *)ctx scrollWithEvent:(NSEvent *)event at:(NSPoint)pt {
    (void)ctx; if ([self handleScrollEvent:event at:pt]) [_gfx wake];
}
- (void)metalContext:(MFMetalContext *)ctx magnify:(CGFloat)magnification at:(NSPoint)pt {
    (void)ctx; if ([self handleMagnify:magnification at:pt]) [_gfx wake];
}
- (void)metalContext:(MFMetalContext *)ctx keyDownWithEvent:(NSEvent *)event {
    (void)ctx; if ([self handleKeyDownEvent:event]) [_gfx wake];
}

@end
