#ifndef MF_CSS_H
#define MF_CSS_H

#include "mf_anim.h"
#include "mf_layout.h"
#include "mf_oklch.h"
#include "mf_simd.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * MetalForge General CSS Styling, Grid Layout, Typography, Transform,
 * Cascade, Animation & GPU Effects Engine (mf_css).
 *
 * Architecture:
 *   - Layout: Full CSS Grid Level 1/2 (explicit/implicit tracks, repeat,
 *     auto-fill/auto-fit, minmax, fit-content, fr water-filling, subgrid,
 *     named areas, bitset dense auto-placement, alignment, cumulative Retina
 *     physical-pixel snapping) + full CSS Positioning (static/relative/
 *     absolute/fixed/sticky) & Stacking Context paint order.
 *   - Colors: Unified OKLCH, Oklab, sRGB RGBA, linear-sRGB, HSL & Hex with
 *     exact Halley-Newton gamut clipping, CSS Color 5 color-mix(), APCA/WCAG
 *     contrast solver, and zero-alloc CSS color string parser.
 *   - Typography: Full CSS font/text model + Knuth-Plass optimal DP line
 *     breaking + greedy wrapping, line-clamp/ellipsis, text-transform & shadows.
 *   - Transforms: Full 2D/3D projective 4x4 SIMD matrix pipeline, W3C CSS
 *     Transforms Level 2 matrix decomposition with Quaternion SLERP, and
 *     exact inverse projective hit-testing.
 *   - Backgrounds, Borders, Shadows, Images & Filters: Multi-stop Oklab/OKLCH
 *     linear/radial/conic gradients, independent 4-corner radii + Apple G2
 *     superellipse squircles, per-side borders, analytical Gaussian erf()
 *     outer/inset box-shadows, object-fit/background-image UV solver, and
 *     composed 4x4 CSS Filter color matrices + Dual-Kawase backdrop blur.
 *   - Cascade & Animation: Compact sparse-bytecode stylesheet + custom
 *     properties (--var) + state pseudo-classes + media queries + pooled
 *     retargetable spring/cubic-bezier transitions & @keyframes.
 * ========================================================================= */

#if defined(__cplusplus) && __cplusplus >= 201103L
#  define MF_CSS_STATIC_ASSERT(cond, msg) static_assert((cond), msg)
#elif defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L
#  define MF_CSS_STATIC_ASSERT(cond, msg) _Static_assert((cond), msg)
#else
#  define MF_CSS_STATIC_ASSERT_CAT_(a, b) a##b
#  define MF_CSS_STATIC_ASSERT_CAT(a, b)  MF_CSS_STATIC_ASSERT_CAT_(a, b)
#  define MF_CSS_STATIC_ASSERT(cond, msg) typedef char MF_CSS_STATIC_ASSERT_CAT(mf_css_sa_, __LINE__)[(cond) ? 1 : -1]
#endif

#define MF_CSS_MAX_NODES             1024
#define MF_CSS_INVALID               0xFFFFFFFFu
#define MF_CSS_MAX_TEMPLATE_TRACKS   16
#define MF_CSS_MAX_RESOLVED_TRACKS   64
#define MF_CSS_MAX_GRADIENT_STOPS    8
#define MF_CSS_MAX_SHADOWS           4
#define MF_CSS_MAX_TRANSFORM_OPS     8
#define MF_CSS_MAX_TRANSITIONS       4
#define MF_CSS_MAX_KEYFRAMES         8
#define MF_CSS_MAX_GRID_AREAS        16
#define MF_CSS_MAX_CUSTOM_PROPS      64
#define MF_CSS_MAX_RULES             128
#define MF_CSS_MAX_ANIM_SLOTS        256
#define MF_CSS_MAX_KEYFRAME_DEFS     32
#define MF_CSS_MAX_LINES             128
#define MF_CSS_SHEET_PAYLOAD_CAP     65536
#define MF_CSS_MAX_ANIM_SNAPS        192
#define MF_CSS_MAX_ANIM_XFORMS       64
#define MF_CSS_MAX_ANIM_GRADS        48
#define MF_CSS_MAX_ANIM_SHADOWS      48
#define MF_CSS_ANIM_NO_SLOT          0xFFFFu

static inline size_t mf_css_cstr_len_(const char *s) {
    size_t n = 0;
    if (s) { while (s[n]) n++; }
    return n;
}

/* =========================================================================
 * 1. Property Bitmask (Cascade Merge & Inheritance Control)
 * ========================================================================= */
typedef enum {
    MF_CSS_PROP_DISPLAY             = 0,
    MF_CSS_PROP_POSITION            = 1,
    MF_CSS_PROP_BOX_SIZING          = 2,
    MF_CSS_PROP_WIDTH               = 3,
    MF_CSS_PROP_HEIGHT              = 4,
    MF_CSS_PROP_MIN_SIZE            = 5,
    MF_CSS_PROP_MAX_SIZE            = 6,
    MF_CSS_PROP_ASPECT_RATIO        = 7,
    MF_CSS_PROP_MARGIN              = 8,
    MF_CSS_PROP_PADDING             = 9,
    MF_CSS_PROP_INSET               = 10,
    MF_CSS_PROP_Z_INDEX             = 11,
    MF_CSS_PROP_OVERFLOW            = 12,
    MF_CSS_PROP_VISIBILITY          = 13,
    MF_CSS_PROP_POINTER_EVENTS      = 14,
    MF_CSS_PROP_CURSOR              = 15,
    MF_CSS_PROP_GRID_TEMPLATE_COLS  = 16,
    MF_CSS_PROP_GRID_TEMPLATE_ROWS  = 17,
    MF_CSS_PROP_GRID_AUTO_TRACKS    = 18,
    MF_CSS_PROP_GRID_AUTO_FLOW      = 19,
    MF_CSS_PROP_GAP                 = 20,
    MF_CSS_PROP_GRID_PLACEMENT      = 21,
    MF_CSS_PROP_ALIGN_CONTAINER     = 22,
    MF_CSS_PROP_ALIGN_SELF          = 23,
    MF_CSS_PROP_ORDER               = 24,
    MF_CSS_PROP_BG_COLOR            = 25,
    MF_CSS_PROP_BG_GRADIENT         = 26,
    MF_CSS_PROP_BG_IMAGE            = 27,
    MF_CSS_PROP_BORDER_WIDTH        = 28,
    MF_CSS_PROP_BORDER_COLOR        = 29,
    MF_CSS_PROP_BORDER_STYLE        = 30,
    MF_CSS_PROP_BORDER_RADIUS       = 31,
    MF_CSS_PROP_CORNER_SQUIRCLE     = 32,
    MF_CSS_PROP_OUTLINE             = 33,
    MF_CSS_PROP_BOX_SHADOW          = 34,
    MF_CSS_PROP_OPACITY             = 35,
    MF_CSS_PROP_BLEND_MODE          = 36,
    MF_CSS_PROP_FILTER              = 37,
    MF_CSS_PROP_BACKDROP_FILTER     = 38,
    MF_CSS_PROP_CLIP_PATH           = 39,
    MF_CSS_PROP_TRANSFORM           = 40,
    MF_CSS_PROP_TRANSFORM_ORIGIN    = 41,
    MF_CSS_PROP_PERSPECTIVE         = 42,
    MF_CSS_PROP_COLOR               = 43,
    MF_CSS_PROP_FONT_FAMILY         = 44,
    MF_CSS_PROP_FONT_SIZE           = 45,
    MF_CSS_PROP_FONT_WEIGHT         = 46,
    MF_CSS_PROP_FONT_STYLE          = 47,
    MF_CSS_PROP_LINE_HEIGHT         = 48,
    MF_CSS_PROP_LETTER_SPACING      = 49,
    MF_CSS_PROP_WORD_SPACING        = 50,
    MF_CSS_PROP_TEXT_ALIGN          = 51,
    MF_CSS_PROP_TEXT_DECORATION     = 52,
    MF_CSS_PROP_TEXT_TRANSFORM      = 53,
    MF_CSS_PROP_WHITE_SPACE         = 54,
    MF_CSS_PROP_TEXT_OVERFLOW       = 55,
    MF_CSS_PROP_TEXT_SHADOW         = 56,
    MF_CSS_PROP_DIRECTION           = 57,
    MF_CSS_PROP_OBJECT_FIT          = 58,
    MF_CSS_PROP_IMAGE_RENDERING     = 59,
    MF_CSS_PROP_TRANSITIONS         = 60,
    MF_CSS_PROP_ANIMATION           = 61,
    MF_CSS_PROP_ISOLATION           = 62,
    MF_CSS_PROP_CONTENT_IMAGE       = 63
} MfCssPropBit;

#define MF_CSS_BIT(prop) (1ULL << (uint64_t)(prop))

/* =========================================================================
 * 2. Unified Color System (OKLCH, Oklab, sRGB RGBA, HSL, Hex & Parser)
 * ========================================================================= */
typedef enum {
    MF_CSS_COLOR_SRGB        = 0,
    MF_CSS_COLOR_LINEAR_SRGB = 1,
    MF_CSS_COLOR_OKLCH       = 2,
    MF_CSS_COLOR_OKLAB       = 3,
    MF_CSS_COLOR_HSL         = 4,
    MF_CSS_COLOR_CURRENT     = 5,
    MF_CSS_COLOR_TRANSPARENT = 6
} MfCssColorSpace;

typedef struct {
    MfColor4 srgb;  /* Gamut-clipped straight sRGB RGBA [0..1] (ready for GPU) */
    MfOklch  oklch; /* Exact perceptual OKLCH representation (L, C, H deg, alpha) */
    uint32_t space; /* MfCssColorSpace */
    uint32_t flags; /* Bit 0: valid/specified, Bit 1: is_current_color */
} MfCssColor;

MfCssColor mf_css_color_transparent(void);
MfCssColor mf_css_color_current(void);
MfCssColor mf_css_color_rgb(float r, float g, float b);
MfCssColor mf_css_color_rgba(float r, float g, float b, float a);
MfCssColor mf_css_color_rgba8(uint8_t r, uint8_t g, uint8_t b, uint8_t a);
MfCssColor mf_css_color_hex(uint32_t rgb_hex, float alpha);
MfCssColor mf_css_color_hex_rgba(uint32_t rgba_hex);
MfCssColor mf_css_color_oklch(float l, float c, float h_deg, float alpha);
MfCssColor mf_css_color_oklab(float l, float a, float b, float alpha);
MfCssColor mf_css_color_hsl(float h_deg, float s_01, float l_01, float alpha);

/* CSS Color 5 color-mix(in <space> [<hue_interp>], a, b, t) */
MfCssColor mf_css_color_mix(MfCssColor a, MfCssColor b, float t,
                            MfCssColorSpace interp_space, MfHueInterp hue_mode);

/* Zero-alloc CSS color string parser: #rgb, #rgba, #rrggbb, #rrggbbaa,
 * rgb(), rgba(), hsl(), hsla(), oklch(), oklab(), transparent, currentColor,
 * and standard CSS named colors. Returns true on valid parse. */
bool       mf_css_color_parse(const char *str, size_t len, MfCssColor *out_color);
static inline bool mf_css_color_parse_cstr(const char *cstr, MfCssColor *out_color) {
    return mf_css_color_parse(cstr ? cstr : "", mf_css_cstr_len_(cstr), out_color);
}
float      mf_css_color_contrast_wcag(MfCssColor fg, MfCssColor bg);
float      mf_css_color_contrast_apca(MfCssColor text, MfCssColor bg);
MfCssColor mf_css_color_ensure_contrast(MfCssColor fg, MfCssColor bg, float min_wcag_ratio);

/* =========================================================================
 * 3. Lengths, Percentages, Viewport/Font Units & Calc/Min/Max/Clamp
 * ========================================================================= */
typedef enum {
    MF_CSS_UNIT_AUTO        = 0,
    MF_CSS_UNIT_PX          = 1,
    MF_CSS_UNIT_PERCENT     = 2,
    MF_CSS_UNIT_VW          = 3,
    MF_CSS_UNIT_VH          = 4,
    MF_CSS_UNIT_VMIN        = 5,
    MF_CSS_UNIT_VMAX        = 6,
    MF_CSS_UNIT_EM          = 7,
    MF_CSS_UNIT_REM         = 8,
    MF_CSS_UNIT_CH          = 9,
    MF_CSS_UNIT_FR          = 10,
    MF_CSS_UNIT_MIN_CONTENT = 11,
    MF_CSS_UNIT_MAX_CONTENT = 12,
    MF_CSS_UNIT_FIT_CONTENT = 13, /* value = max px limit */
    MF_CSS_UNIT_CALC_PX_PCT = 14, /* value (px) + secondary (% of basis) */
    MF_CSS_UNIT_MIN_PX_PCT  = 15, /* min(value px, secondary %) */
    MF_CSS_UNIT_MAX_PX_PCT  = 16, /* max(value px, secondary %) */
    MF_CSS_UNIT_CLAMP_PX_VW = 17, /* clamp(value px, secondary vw, tertiary px) */
    MF_CSS_UNIT_CLAMP_PX_PCT= 18, /* clamp(value px, secondary %, tertiary px) */
    MF_CSS_UNIT_NONE        = 19  /* e.g. max-width: none */
} MfCssUnit;

typedef struct {
    uint32_t unit;      /* MfCssUnit */
    float    value;     /* Primary numeric operand */
    float    secondary; /* Second operand for calc/min/max/clamp */
    float    tertiary;  /* Third operand for clamp() */
} MfCssLength;

typedef struct {
    float viewport_w;
    float viewport_h;
    float root_font_size;    /* Default 16.0f */
    float font_size;         /* Element/parent font-size in px */
    float backing_scale;     /* 2.0f on Retina, 0 to disable snapping */
    float scroll_x;          /* Active scroll container X for sticky */
    float scroll_y;          /* Active scroll container Y for sticky */
    bool  dark_mode;         /* prefers-color-scheme: dark */
    bool  reduced_motion;    /* prefers-reduced-motion: reduce */
    bool  high_contrast;     /* prefers-contrast: more */
} MfCssEnv;

MfCssEnv mf_css_env_default(float viewport_w, float viewport_h);

static inline MfCssLength mf_css_auto(void) { return (MfCssLength){ MF_CSS_UNIT_AUTO, 0.0f, 0.0f, 0.0f }; }
static inline MfCssLength mf_css_none(void) { return (MfCssLength){ MF_CSS_UNIT_NONE, 0.0f, 0.0f, 0.0f }; }
static inline MfCssLength mf_css_px(float v) { return (MfCssLength){ MF_CSS_UNIT_PX, v, 0.0f, 0.0f }; }
static inline MfCssLength mf_css_pct(float v) { return (MfCssLength){ MF_CSS_UNIT_PERCENT, v, 0.0f, 0.0f }; }
static inline MfCssLength mf_css_vw(float v) { return (MfCssLength){ MF_CSS_UNIT_VW, v, 0.0f, 0.0f }; }
static inline MfCssLength mf_css_vh(float v) { return (MfCssLength){ MF_CSS_UNIT_VH, v, 0.0f, 0.0f }; }
static inline MfCssLength mf_css_vmin(float v) { return (MfCssLength){ MF_CSS_UNIT_VMIN, v, 0.0f, 0.0f }; }
static inline MfCssLength mf_css_vmax(float v) { return (MfCssLength){ MF_CSS_UNIT_VMAX, v, 0.0f, 0.0f }; }
static inline MfCssLength mf_css_em(float v) { return (MfCssLength){ MF_CSS_UNIT_EM, v, 0.0f, 0.0f }; }
static inline MfCssLength mf_css_rem(float v) { return (MfCssLength){ MF_CSS_UNIT_REM, v, 0.0f, 0.0f }; }
static inline MfCssLength mf_css_ch(float v) { return (MfCssLength){ MF_CSS_UNIT_CH, v, 0.0f, 0.0f }; }
static inline MfCssLength mf_css_fr(float v) { return (MfCssLength){ MF_CSS_UNIT_FR, v, 0.0f, 0.0f }; }
static inline MfCssLength mf_css_min_content(void) { return (MfCssLength){ MF_CSS_UNIT_MIN_CONTENT, 0.0f, 0.0f, 0.0f }; }
static inline MfCssLength mf_css_max_content(void) { return (MfCssLength){ MF_CSS_UNIT_MAX_CONTENT, 0.0f, 0.0f, 0.0f }; }
static inline MfCssLength mf_css_fit_content(float limit_px) { return (MfCssLength){ MF_CSS_UNIT_FIT_CONTENT, limit_px, 0.0f, 0.0f }; }
static inline MfCssLength mf_css_calc_px_pct(float px, float pct) { return (MfCssLength){ MF_CSS_UNIT_CALC_PX_PCT, px, pct, 0.0f }; }
static inline MfCssLength mf_css_min_px_pct(float px, float pct) { return (MfCssLength){ MF_CSS_UNIT_MIN_PX_PCT, px, pct, 0.0f }; }
static inline MfCssLength mf_css_max_px_pct(float px, float pct) { return (MfCssLength){ MF_CSS_UNIT_MAX_PX_PCT, px, pct, 0.0f }; }
static inline MfCssLength mf_css_clamp_px_vw(float min_px, float pref_vw, float max_px) { return (MfCssLength){ MF_CSS_UNIT_CLAMP_PX_VW, min_px, pref_vw, max_px }; }
static inline MfCssLength mf_css_clamp_px_pct(float min_px, float pref_pct, float max_px) { return (MfCssLength){ MF_CSS_UNIT_CLAMP_PX_PCT, min_px, pref_pct, max_px }; }

/* Resolve any MfCssLength to px given percentage basis and environment.
 * Returns fallback for AUTO / NONE / intrinsic keywords. */
float mf_css_resolve_length(MfCssLength len, float pct_basis, const MfCssEnv *env, float fallback);

/* =========================================================================
 * 4. CSS Grid Layout, Box Model & Positioning Enums/Structs
 * ========================================================================= */
typedef enum {
    MF_CSS_DISPLAY_GRID         = 0,
    MF_CSS_DISPLAY_BLOCK        = 1,
    MF_CSS_DISPLAY_INLINE_BLOCK = 2,
    MF_CSS_DISPLAY_NONE         = 3,
    MF_CSS_DISPLAY_CONTENTS     = 4
} MfCssDisplay;

typedef enum {
    MF_CSS_POS_STATIC   = 0,
    MF_CSS_POS_RELATIVE = 1,
    MF_CSS_POS_ABSOLUTE = 2,
    MF_CSS_POS_FIXED    = 3,
    MF_CSS_POS_STICKY   = 4
} MfCssPosition;

typedef enum {
    MF_CSS_BOX_BORDER_BOX  = 0,
    MF_CSS_BOX_CONTENT_BOX = 1
} MfCssBoxSizing;

typedef enum {
    MF_CSS_OVERFLOW_VISIBLE = 0,
    MF_CSS_OVERFLOW_HIDDEN  = 1,
    MF_CSS_OVERFLOW_CLIP    = 2,
    MF_CSS_OVERFLOW_SCROLL  = 3,
    MF_CSS_OVERFLOW_AUTO    = 4
} MfCssOverflow;

typedef enum {
    MF_CSS_VIS_VISIBLE  = 0,
    MF_CSS_VIS_HIDDEN   = 1,
    MF_CSS_VIS_COLLAPSE = 2
} MfCssVisibility;

typedef enum {
    MF_CSS_PE_AUTO = 0,
    MF_CSS_PE_NONE = 1
} MfCssPointerEvents;

typedef enum {
    MF_CSS_CURSOR_AUTO        = 0,
    MF_CSS_CURSOR_DEFAULT     = 1,
    MF_CSS_CURSOR_POINTER     = 2,
    MF_CSS_CURSOR_TEXT        = 3,
    MF_CSS_CURSOR_GRAB        = 4,
    MF_CSS_CURSOR_GRABBING    = 5,
    MF_CSS_CURSOR_EW_RESIZE   = 6,
    MF_CSS_CURSOR_NS_RESIZE   = 7,
    MF_CSS_CURSOR_NOT_ALLOWED = 8,
    MF_CSS_CURSOR_CROSSHAIR   = 9
} MfCssCursor;

typedef enum {
    MF_CSS_ISOLATION_AUTO    = 0,
    MF_CSS_ISOLATION_ISOLATE = 1
} MfCssIsolation;

typedef enum {
    MF_CSS_ALIGN_STRETCH       = 0,
    MF_CSS_ALIGN_START         = 1,
    MF_CSS_ALIGN_CENTER        = 2,
    MF_CSS_ALIGN_END           = 3,
    MF_CSS_ALIGN_SPACE_BETWEEN = 4,
    MF_CSS_ALIGN_SPACE_AROUND  = 5,
    MF_CSS_ALIGN_SPACE_EVENLY  = 6,
    MF_CSS_ALIGN_BASELINE      = 7,
    MF_CSS_ALIGN_AUTO          = 8
} MfCssAlign;

typedef enum {
    MF_CSS_FLOW_ROW          = 0,
    MF_CSS_FLOW_COLUMN       = 1,
    MF_CSS_FLOW_ROW_DENSE    = 2,
    MF_CSS_FLOW_COLUMN_DENSE = 3
} MfCssAutoFlow;

typedef enum {
    MF_CSS_TRACK_FIXED       = 0, /* min_len holds exact px / % */
    MF_CSS_TRACK_FR          = 1, /* max_len.value holds fr weight (min defaults to auto) */
    MF_CSS_TRACK_AUTO        = 2,
    MF_CSS_TRACK_MIN_CONTENT = 3,
    MF_CSS_TRACK_MAX_CONTENT = 4,
    MF_CSS_TRACK_MINMAX      = 5, /* minmax(min_len, max_len) */
    MF_CSS_TRACK_FIT_CONTENT = 6  /* fit-content(max_len) */
} MfCssTrackKind;

typedef struct {
    uint32_t    kind;    /* MfCssTrackKind */
    MfCssLength min_len; /* Lower bound for FIXED / MINMAX */
    MfCssLength max_len; /* Upper bound for FR / MINMAX / FIT_CONTENT */
} MfCssTrackSize;

typedef enum {
    MF_CSS_REPEAT_NONE      = 0,
    MF_CSS_REPEAT_COUNT     = 1, /* repeat(repeat_count, repeat_track) */
    MF_CSS_REPEAT_AUTO_FILL = 2, /* repeat(auto-fill, repeat_track) */
    MF_CSS_REPEAT_AUTO_FIT  = 3, /* repeat(auto-fit, repeat_track) */
    MF_CSS_REPEAT_SUBGRID   = 4  /* subgrid: inherit parent grid tracks */
} MfCssRepeatMode;

typedef struct {
    MfCssTrackSize tracks[MF_CSS_MAX_TEMPLATE_TRACKS];
    uint32_t       count;        /* Explicit tracks in `tracks` */
    uint32_t       repeat_mode;  /* MfCssRepeatMode */
    uint32_t       repeat_count; /* For MF_CSS_REPEAT_COUNT */
    MfCssTrackSize repeat_track; /* Track repeated when repeat_mode != NONE/SUBGRID */
} MfCssGridTemplate;

typedef struct {
    int16_t  col_start; /* 0=auto, >0=1-based line, <0=end-relative line */
    int16_t  col_end;   /* 0=auto, >0=1-based line, <0=end-relative line */
    int16_t  row_start;
    int16_t  row_end;
    uint16_t col_span;  /* >0 => span N columns (ignored if both start & end set) */
    uint16_t row_span;  /* >0 => span N rows */
    uint64_t area_hash; /* Non-zero => look up named area in parent grid */
} MfCssGridPlacement;

typedef struct {
    uint64_t name_hash;
    uint16_t col_start; /* 1-based inclusive */
    uint16_t col_end;   /* 1-based exclusive */
    uint16_t row_start; /* 1-based inclusive */
    uint16_t row_end;   /* 1-based exclusive */
} MfCssGridArea;

static inline MfCssTrackSize mf_css_track_px(float px) {
    return (MfCssTrackSize){ MF_CSS_TRACK_FIXED, mf_css_px(px), mf_css_px(px) };
}
static inline MfCssTrackSize mf_css_track_pct(float pct) {
    return (MfCssTrackSize){ MF_CSS_TRACK_FIXED, mf_css_pct(pct), mf_css_pct(pct) };
}
static inline MfCssTrackSize mf_css_track_fr(float fr) {
    return (MfCssTrackSize){ MF_CSS_TRACK_FR, mf_css_auto(), mf_css_fr(fr) };
}
static inline MfCssTrackSize mf_css_track_auto(void) {
    return (MfCssTrackSize){ MF_CSS_TRACK_AUTO, mf_css_auto(), mf_css_auto() };
}
static inline MfCssTrackSize mf_css_track_min_content(void) {
    return (MfCssTrackSize){ MF_CSS_TRACK_MIN_CONTENT, mf_css_min_content(), mf_css_min_content() };
}
static inline MfCssTrackSize mf_css_track_max_content(void) {
    return (MfCssTrackSize){ MF_CSS_TRACK_MAX_CONTENT, mf_css_max_content(), mf_css_max_content() };
}
static inline MfCssTrackSize mf_css_track_minmax(MfCssLength min_l, MfCssLength max_l) {
    return (MfCssTrackSize){ MF_CSS_TRACK_MINMAX, min_l, max_l };
}
static inline MfCssTrackSize mf_css_track_fit_content(MfCssLength limit) {
    return (MfCssTrackSize){ MF_CSS_TRACK_FIT_CONTENT, mf_css_auto(), limit };
}

/* =========================================================================
 * 5. Backgrounds, Multi-Stop Gradients, Images, Borders, Shadows & Effects
 * ========================================================================= */
typedef enum {
    MF_CSS_GRAD_NONE   = 0,
    MF_CSS_GRAD_LINEAR = 1,
    MF_CSS_GRAD_RADIAL = 2,
    MF_CSS_GRAD_CONIC  = 3
} MfCssGradientType;

typedef struct {
    MfCssColor color;
    float      position; /* Normalized [0..1] (<0 => auto-distribute) */
} MfCssGradientStop;

typedef struct {
    uint32_t          type;         /* MfCssGradientType */
    float             angle_deg;    /* CSS angle: 0=to top, 90=to right, 180=to bottom */
    float             center_x;     /* Normalized [0..1], default 0.5 */
    float             center_y;     /* Normalized [0..1], default 0.5 */
    float             radius_x;     /* Radial X radius factor (<=0 => farthest-corner) */
    float             radius_y;     /* Radial Y radius factor (<=0 => circle/auto) */
    uint32_t          interp_space; /* MfCssColorSpace (default OKLAB) */
    uint32_t          hue_interp;   /* MfHueInterp (for OKLCH) */
    uint32_t          stop_count;
    bool              repeating;
    MfCssGradientStop stops[MF_CSS_MAX_GRADIENT_STOPS];
} MfCssGradient;

typedef enum {
    MF_CSS_BG_SIZE_AUTO    = 0,
    MF_CSS_BG_SIZE_COVER   = 1,
    MF_CSS_BG_SIZE_CONTAIN = 2,
    MF_CSS_BG_SIZE_EXPLICIT = 3
} MfCssBgSizeMode;

typedef enum {
    MF_CSS_BG_REPEAT_NO_REPEAT = 0,
    MF_CSS_BG_REPEAT_BOTH      = 1,
    MF_CSS_BG_REPEAT_X         = 2,
    MF_CSS_BG_REPEAT_Y         = 3
} MfCssBgRepeat;

typedef enum {
    MF_CSS_BG_BOX_BORDER  = 0,
    MF_CSS_BG_BOX_PADDING = 1,
    MF_CSS_BG_BOX_CONTENT = 2
} MfCssBgBox;

typedef struct {
    uint32_t    image_id;    /* 0 = none; opaque GPU texture handle */
    float       intrinsic_w; /* Source image natural width in px */
    float       intrinsic_h; /* Source image natural height in px */
    uint32_t    size_mode;   /* MfCssBgSizeMode */
    uint32_t    repeat;      /* MfCssBgRepeat */
    uint32_t    clip;        /* MfCssBgBox */
    uint32_t    origin;      /* MfCssBgBox */
    MfCssLength pos_x;       /* Default 50% */
    MfCssLength pos_y;       /* Default 50% */
    MfCssLength size_w;      /* Used when size_mode == EXPLICIT */
    MfCssLength size_h;
} MfCssBgImage;

typedef enum {
    MF_CSS_OBJ_FIT_FILL       = 0,
    MF_CSS_OBJ_FIT_CONTAIN    = 1,
    MF_CSS_OBJ_FIT_COVER      = 2,
    MF_CSS_OBJ_FIT_NONE       = 3,
    MF_CSS_OBJ_FIT_SCALE_DOWN = 4
} MfCssObjectFit;

typedef enum {
    MF_CSS_IMG_RENDER_AUTO      = 0,
    MF_CSS_IMG_RENDER_PIXELATED = 1,
    MF_CSS_IMG_RENDER_CRISP     = 2
} MfCssImageRendering;

typedef struct {
    MfRect dest_rect; /* Target quad rect in element space */
    float  uv_x0, uv_y0, uv_x1, uv_y1;
} MfCssImagePlacement;

MfCssImagePlacement mf_css_compute_object_fit(MfRect box, float img_w, float img_h,
                                              MfCssObjectFit fit,
                                              float pos_x_01, float pos_y_01);

typedef enum {
    MF_CSS_BORDER_NONE   = 0,
    MF_CSS_BORDER_SOLID  = 1,
    MF_CSS_BORDER_DASHED = 2,
    MF_CSS_BORDER_DOTTED = 3,
    MF_CSS_BORDER_DOUBLE = 4
} MfCssBorderStyle;

typedef struct {
    float      width;
    float      offset;
    uint32_t   style; /* MfCssBorderStyle */
    MfCssColor color;
} MfCssOutline;

typedef struct {
    float      offset_x;
    float      offset_y;
    float      blur_radius;
    float      spread_radius;
    MfCssColor color;
    bool       inset;
} MfCssBoxShadow;

typedef enum {
    MF_CSS_BLEND_NORMAL       = 0,
    MF_CSS_BLEND_MULTIPLY     = 1,
    MF_CSS_BLEND_SCREEN       = 2,
    MF_CSS_BLEND_OVERLAY      = 3,
    MF_CSS_BLEND_DARKEN       = 4,
    MF_CSS_BLEND_LIGHTEN      = 5,
    MF_CSS_BLEND_PLUS_LIGHTER = 6
} MfCssBlendMode;

typedef struct {
    float      blur_px;        /* >= 0, default 0 */
    float      brightness;     /* >= 0, default 1.0 */
    float      contrast;       /* >= 0, default 1.0 */
    float      saturate;       /* >= 0, default 1.0 */
    float      grayscale;      /* [0..1], default 0.0 */
    float      sepia;          /* [0..1], default 0.0 */
    float      invert;         /* [0..1], default 0.0 */
    float      hue_rotate_deg; /* degrees, default 0.0 */
    float      drop_shadow_x;
    float      drop_shadow_y;
    float      drop_shadow_blur;
    MfCssColor drop_shadow_color;
} MfCssFilter;

typedef struct {
    float blur_px;    /* Dual-Kawase GPU backdrop blur radius in px */
    float saturate;   /* Default 1.0 (e.g. 1.35 for Apple vibrancy) */
    float brightness; /* Default 1.0 */
} MfCssBackdropFilter;

typedef enum {
    MF_CSS_CLIP_NONE    = 0,
    MF_CSS_CLIP_INSET   = 1, /* params: top, right, bottom, left; radius = extra */
    MF_CSS_CLIP_CIRCLE  = 2, /* params: cx(0..1), cy(0..1), r_px (<=0 => closest-side), 0 */
    MF_CSS_CLIP_ELLIPSE = 3  /* params: cx(0..1), cy(0..1), rx_px, ry_px */
} MfCssClipKind;

typedef struct {
    uint32_t kind;      /* MfCssClipKind */
    float    params[4];
    float    radius;
} MfCssClipPath;

/* Composes CSS Filter Effects Level 1 color ops into a single 4x4 RGBA color
 * matrix + 4-component additive bias (row-major, ready for 1 GPU multiply). */
typedef struct {
    float m[16];
    float bias[4];
    bool  is_identity;
} MfCssColorMatrix;

MfCssFilter      mf_css_filter_identity(void);
MfCssColorMatrix mf_css_filter_to_color_matrix(const MfCssFilter *filter);

/* =========================================================================
 * 6. Typography & Knuth-Plass Optimal DP Line-Breaking Engine
 * ========================================================================= */
typedef enum {
    MF_CSS_FONT_SANS    = 0,
    MF_CSS_FONT_MONO    = 1,
    MF_CSS_FONT_ROUNDED = 2,
    MF_CSS_FONT_SERIF   = 3,
    MF_CSS_FONT_ARABIC  = 4
} MfCssFontGeneric;

typedef enum {
    MF_CSS_FONT_STYLE_NORMAL  = 0,
    MF_CSS_FONT_STYLE_ITALIC  = 1,
    MF_CSS_FONT_STYLE_OBLIQUE = 2
} MfCssFontStyle;

typedef enum {
    MF_CSS_TEXT_ALIGN_START   = 0,
    MF_CSS_TEXT_ALIGN_LEFT    = 1,
    MF_CSS_TEXT_ALIGN_CENTER  = 2,
    MF_CSS_TEXT_ALIGN_RIGHT   = 3,
    MF_CSS_TEXT_ALIGN_END     = 4,
    MF_CSS_TEXT_ALIGN_JUSTIFY = 5
} MfCssTextAlign;

typedef enum {
    MF_CSS_VALIGN_BASELINE = 0,
    MF_CSS_VALIGN_TOP      = 1,
    MF_CSS_VALIGN_MIDDLE   = 2,
    MF_CSS_VALIGN_BOTTOM   = 3
} MfCssVerticalAlign;

typedef enum {
    MF_CSS_TEXT_DEC_NONE         = 0,
    MF_CSS_TEXT_DEC_UNDERLINE    = 1 << 0,
    MF_CSS_TEXT_DEC_OVERLINE     = 1 << 1,
    MF_CSS_TEXT_DEC_LINE_THROUGH = 1 << 2
} MfCssTextDecorationLine;

typedef enum {
    MF_CSS_TEXT_DEC_SOLID  = 0,
    MF_CSS_TEXT_DEC_DASHED = 1,
    MF_CSS_TEXT_DEC_DOTTED = 2,
    MF_CSS_TEXT_DEC_WAVY   = 3,
    MF_CSS_TEXT_DEC_DOUBLE = 4
} MfCssTextDecorationStyle;

typedef enum {
    MF_CSS_TEXT_TRANSFORM_NONE       = 0,
    MF_CSS_TEXT_TRANSFORM_UPPERCASE  = 1,
    MF_CSS_TEXT_TRANSFORM_LOWERCASE  = 2,
    MF_CSS_TEXT_TRANSFORM_CAPITALIZE = 3
} MfCssTextTransform;

typedef enum {
    MF_CSS_WS_NORMAL   = 0,
    MF_CSS_WS_NOWRAP   = 1,
    MF_CSS_WS_PRE      = 2,
    MF_CSS_WS_PRE_WRAP = 3,
    MF_CSS_WS_PRE_LINE = 4
} MfCssWhiteSpace;

typedef enum {
    MF_CSS_WRAP_NORMAL     = 0,
    MF_CSS_WRAP_BREAK_WORD = 1,
    MF_CSS_WRAP_BREAK_ALL  = 2
} MfCssOverflowWrap;

typedef enum {
    MF_CSS_TEXT_OVERFLOW_CLIP     = 0,
    MF_CSS_TEXT_OVERFLOW_ELLIPSIS = 1
} MfCssTextOverflow;

typedef enum {
    MF_CSS_DIR_LTR = 0,
    MF_CSS_DIR_RTL = 1
} MfCssDirection;

typedef struct {
    float      offset_x;
    float      offset_y;
    float      blur_radius;
    MfCssColor color;
} MfCssTextShadow;

typedef struct {
    MfCssColor      color;
    uint32_t        font_generic;            /* MfCssFontGeneric */
    char            font_family[32];         /* Optional custom family name */
    MfCssLength     font_size;               /* Default 14px */
    float           font_weight;             /* 100..900, default 400 */
    uint32_t        font_style;              /* MfCssFontStyle */
    float           line_height;             /* >0 unitless multiplier if line_height_px==0, default 1.45 */
    float           line_height_px;          /* >0 explicit px line-height override */
    float           letter_spacing;          /* px */
    float           word_spacing;            /* px */
    uint32_t        text_align;              /* MfCssTextAlign */
    uint32_t        vertical_align;          /* MfCssVerticalAlign */
    uint32_t        text_decoration_line;    /* Bitmask of MfCssTextDecorationLine */
    uint32_t        text_decoration_style;   /* MfCssTextDecorationStyle */
    MfCssColor      text_decoration_color;
    float           text_decoration_thickness;
    uint32_t        text_transform;          /* MfCssTextTransform */
    uint32_t        white_space;             /* MfCssWhiteSpace */
    uint32_t        overflow_wrap;           /* MfCssOverflowWrap */
    uint32_t        text_overflow;           /* MfCssTextOverflow */
    uint32_t        line_clamp;              /* 0 = unlimited */
    uint32_t        direction;               /* MfCssDirection */
    bool            tabular_nums;
    bool            optimal_wrapping;        /* true => Knuth-Plass DP line breaking */
    MfCssTextShadow text_shadow;
} MfCssTypography;

/* Text run width measurement callback used by the Knuth-Plass & greedy breakers */
typedef float (*MfCssTextAdvanceFn)(const char *utf8, size_t len, void *ctx);

typedef struct {
    uint32_t start_byte;
    uint32_t len_bytes;
    float    width;
    float    extra_word_spacing; /* >0 for JUSTIFY lines */
    bool     truncated_ellipsis;
} MfCssTextLine;

typedef struct {
    MfCssTextLine lines[MF_CSS_MAX_LINES];
    uint32_t      line_count;
    float         max_line_width;
    float         total_height;
    float         total_demerits; /* Knuth-Plass objective cost */
} MfCssLineBreakResult;

/* Knuth-Plass optimal dynamic programming paragraph breaker (falls back to
 * fast greedy for nowrap / pre / single-line). Zero heap allocations. */
MfCssLineBreakResult mf_css_break_lines(const char *utf8,
                                        size_t len,
                                        float max_width,
                                        const MfCssTypography *typo,
                                        MfCssTextAdvanceFn advance_fn,
                                        void *advance_ctx);
static inline MfCssLineBreakResult mf_css_break_lines_cstr(const char *utf8_cstr,
                                                           float max_width,
                                                           const MfCssTypography *typo,
                                                           MfCssTextAdvanceFn advance_fn,
                                                           void *advance_ctx) {
    return mf_css_break_lines(utf8_cstr ? utf8_cstr : "", mf_css_cstr_len_(utf8_cstr),
                              max_width, typo, advance_fn, advance_ctx);
}

/* Apply CSS text-transform (UPPERCASE / LOWERCASE / CAPITALIZE) into out_buf */
size_t mf_css_transform_text(const char *utf8, size_t len,
                             MfCssTextTransform mode,
                             char *out_buf, size_t out_cap);

/* =========================================================================
 * 7. 2D/3D Projective Transforms, Matrix Decomposition & Quaternion SLERP
 * ========================================================================= */
typedef enum {
    MF_CSS_XFORM_NONE        = 0,
    MF_CSS_XFORM_TRANSLATE   = 1, /* x(len), y(len), z(px) */
    MF_CSS_XFORM_SCALE       = 2, /* a=sx, b=sy, c=sz */
    MF_CSS_XFORM_ROTATE_Z    = 3, /* a=angle_deg */
    MF_CSS_XFORM_ROTATE_X    = 4, /* a=angle_deg */
    MF_CSS_XFORM_ROTATE_Y    = 5, /* a=angle_deg */
    MF_CSS_XFORM_ROTATE_3D   = 6, /* a=ax, b=ay, c=az, d=angle_deg */
    MF_CSS_XFORM_SKEW        = 7, /* a=ax_deg, b=ay_deg */
    MF_CSS_XFORM_PERSPECTIVE = 8  /* a=distance_px */
} MfCssTransformOpKind;

typedef struct {
    uint32_t    kind; /* MfCssTransformOpKind */
    MfCssLength x;    /* Used by TRANSLATE (supports % of element width) */
    MfCssLength y;    /* Used by TRANSLATE (supports % of element height) */
    float       a, b, c, d;
} MfCssTransformOp;

typedef struct {
    MfCssTransformOp ops[MF_CSS_MAX_TRANSFORM_OPS];
    uint32_t         op_count;
    MfCssLength      origin_x;        /* Default 50% */
    MfCssLength      origin_y;        /* Default 50% */
    float            origin_z;        /* Default 0px */
    float            perspective;     /* Container perspective distance (>0) */
    MfCssLength      perspective_ox;  /* Default 50% */
    MfCssLength      perspective_oy;  /* Default 50% */
    bool             preserve_3d;
    bool             backface_hidden;
    bool             has_raw_matrix;
    float            raw_matrix[16];  /* Column-major 4x4 override */
} MfCssTransform;

/* Column-major 4x4 homogeneous matrix (matches Metal float4x4 layout 1:1!) */
typedef struct {
    float m[16];
} MfCssMat4;

/* W3C CSS Transforms Level 2 exact 4x4 decomposition */
typedef struct {
    float translate[3];
    float scale[3];
    float skew[3];        /* xy, xz, yz shear factors */
    float perspective[4];
    float quat[4];        /* Unit quaternion (x, y, z, w) for SLERP */
    bool  valid;
} MfCssDecomposedTransform;

MfCssMat4 mf_css_mat4_identity(void);
MfCssMat4 mf_css_mat4_mul(MfCssMat4 a, MfCssMat4 b);
bool      mf_css_mat4_invert(MfCssMat4 m, MfCssMat4 *out_inv);
MfCssMat4 mf_css_transform_to_mat4(const MfCssTransform *xf,
                                   MfRect border_box,
                                   const MfCssEnv *env);
MfCssDecomposedTransform mf_css_mat4_decompose(MfCssMat4 m);
MfCssMat4 mf_css_mat4_recompose(const MfCssDecomposedTransform *d);
/* Exact W3C CSS Transforms Level 2 interpolation using Quaternion SLERP */
MfCssMat4 mf_css_mat4_lerp(MfCssMat4 a, MfCssMat4 b, float t);
/* Project a 2D point through 4x4 projective matrix; returns false if w <= 0 */
bool      mf_css_mat4_project_point(MfCssMat4 m, float x, float y, float *out_x, float *out_y);
/* Unproject screen-space pointer (sx, sy) into element-local plane z=0 via inverse matrix */
bool      mf_css_mat4_unproject_point(MfCssMat4 inv_m, float sx, float sy, float *out_x, float *out_y);

static inline MfCssTransformOp mf_css_translate(MfCssLength x, MfCssLength y) {
    return (MfCssTransformOp){ MF_CSS_XFORM_TRANSLATE, x, y, 0.0f, 0.0f, 0.0f, 0.0f };
}
static inline MfCssTransformOp mf_css_translate3d(MfCssLength x, MfCssLength y, float z_px) {
    return (MfCssTransformOp){ MF_CSS_XFORM_TRANSLATE, x, y, z_px, 0.0f, 0.0f, 0.0f };
}
static inline MfCssTransformOp mf_css_scale(float sx, float sy) {
    return (MfCssTransformOp){ MF_CSS_XFORM_SCALE, mf_css_px(0), mf_css_px(0), sx, sy, 1.0f, 0.0f };
}
static inline MfCssTransformOp mf_css_rotate(float deg) {
    return (MfCssTransformOp){ MF_CSS_XFORM_ROTATE_Z, mf_css_px(0), mf_css_px(0), deg, 0.0f, 0.0f, 0.0f };
}
static inline MfCssTransformOp mf_css_rotate_x(float deg) {
    return (MfCssTransformOp){ MF_CSS_XFORM_ROTATE_X, mf_css_px(0), mf_css_px(0), deg, 0.0f, 0.0f, 0.0f };
}
static inline MfCssTransformOp mf_css_rotate_y(float deg) {
    return (MfCssTransformOp){ MF_CSS_XFORM_ROTATE_Y, mf_css_px(0), mf_css_px(0), deg, 0.0f, 0.0f, 0.0f };
}
static inline MfCssTransformOp mf_css_skew(float ax_deg, float ay_deg) {
    return (MfCssTransformOp){ MF_CSS_XFORM_SKEW, mf_css_px(0), mf_css_px(0), ax_deg, ay_deg, 0.0f, 0.0f };
}
static inline MfCssTransformOp mf_css_perspective_op(float d_px) {
    return (MfCssTransformOp){ MF_CSS_XFORM_PERSPECTIVE, mf_css_px(0), mf_css_px(0), d_px, 0.0f, 0.0f, 0.0f };
}

/* =========================================================================
 * 8. Animation Engine Wiring (Transitions, Springs & @keyframes)
 * ========================================================================= */
typedef enum {
    MF_CSS_EASE_LINEAR       = 0,
    MF_CSS_EASE_DEFAULT      = 1, /* cubic-bezier(0.25, 0.1, 0.25, 1.0) */
    MF_CSS_EASE_IN           = 2, /* cubic-bezier(0.42, 0.0, 1.0, 1.0) */
    MF_CSS_EASE_OUT          = 3, /* cubic-bezier(0.0, 0.0, 0.58, 1.0) */
    MF_CSS_EASE_IN_OUT       = 4, /* cubic-bezier(0.42, 0.0, 0.58, 1.0) */
    MF_CSS_EASE_CUBIC_BEZIER = 5, /* custom (p0, p1, p2, p3) */
    MF_CSS_EASE_STEPS        = 6, /* p0 = step_count, p1 = jump_start(1)/end(0) */
    MF_CSS_EASE_SPRING       = 7  /* Analytical anim.zig spring: p0=omega, p1=zeta */
} MfCssTimingKind;

typedef struct {
    uint32_t kind; /* MfCssTimingKind */
    float    p0, p1, p2, p3;
} MfCssTimingFn;

typedef enum {
    MF_CSS_ANIM_PROP_ALL           = 0,
    MF_CSS_ANIM_PROP_OPACITY       = 1,
    MF_CSS_ANIM_PROP_BG_COLOR      = 2,
    MF_CSS_ANIM_PROP_COLOR         = 3,
    MF_CSS_ANIM_PROP_BORDER_COLOR  = 4,
    MF_CSS_ANIM_PROP_BORDER_RADIUS = 5,
    MF_CSS_ANIM_PROP_TRANSFORM     = 6,
    MF_CSS_ANIM_PROP_SHADOW        = 7,
    MF_CSS_ANIM_PROP_FILTER        = 8,
    MF_CSS_ANIM_PROP_GEOMETRY      = 9 /* width/height/padding/gap/font-size */
} MfCssAnimProperty;

typedef struct {
    uint32_t      property; /* MfCssAnimProperty */
    float         duration; /* seconds (ignored for spring unless >0 cap) */
    float         delay;    /* seconds */
    MfCssTimingFn timing;
} MfCssTransition;

typedef enum {
    MF_CSS_ANIM_DIR_NORMAL            = 0,
    MF_CSS_ANIM_DIR_REVERSE           = 1,
    MF_CSS_ANIM_DIR_ALTERNATE         = 2,
    MF_CSS_ANIM_DIR_ALTERNATE_REVERSE = 3
} MfCssAnimDirection;

typedef enum {
    MF_CSS_ANIM_FILL_NONE      = 0,
    MF_CSS_ANIM_FILL_FORWARDS  = 1,
    MF_CSS_ANIM_FILL_BACKWARDS = 2,
    MF_CSS_ANIM_FILL_BOTH      = 3
} MfCssAnimFillMode;

typedef struct {
    uint32_t      keyframes_id;    /* 0 = none */
    float         duration;        /* seconds */
    float         delay;           /* seconds */
    float         iteration_count; /* <= 0 => infinite */
    uint32_t      direction;       /* MfCssAnimDirection */
    uint32_t      fill_mode;       /* MfCssAnimFillMode */
    MfCssTimingFn timing;
    bool          paused;
} MfCssAnimationSpec;

static inline MfCssTimingFn mf_css_timing_linear(void) { return (MfCssTimingFn){ MF_CSS_EASE_LINEAR, 0, 0, 0, 0 }; }
static inline MfCssTimingFn mf_css_timing_ease(void) { return (MfCssTimingFn){ MF_CSS_EASE_DEFAULT, 0.25f, 0.1f, 0.25f, 1.0f }; }
static inline MfCssTimingFn mf_css_timing_ease_out(void) { return (MfCssTimingFn){ MF_CSS_EASE_OUT, 0.0f, 0.0f, 0.58f, 1.0f }; }
static inline MfCssTimingFn mf_css_timing_ease_in_out(void) { return (MfCssTimingFn){ MF_CSS_EASE_IN_OUT, 0.42f, 0.0f, 0.58f, 1.0f }; }
static inline MfCssTimingFn mf_css_timing_bezier(float x1, float y1, float x2, float y2) {
    return (MfCssTimingFn){ MF_CSS_EASE_CUBIC_BEZIER, x1, y1, x2, y2 };
}
static inline MfCssTimingFn mf_css_timing_steps(int n, bool jump_start) {
    return (MfCssTimingFn){ MF_CSS_EASE_STEPS, (float)n, jump_start ? 1.0f : 0.0f, 0.0f, 0.0f };
}
static inline MfCssTimingFn mf_css_timing_spring(float omega, float zeta) {
    return (MfCssTimingFn){ MF_CSS_EASE_SPRING, omega, zeta, 0.0f, 0.0f };
}

/* =========================================================================
 * 9. Complete MfCssStyle Descriptor
 * ========================================================================= */
/* Intrinsic content measurement callback for text, images, or custom leaf nodes.
 * avail_w / avail_h may be < 0.0f when unconstrained along that axis. */
typedef void (*MfCssMeasureFn)(uint32_t node_id,
                               float avail_w,
                               float avail_h,
                               void *ctx,
                               float *out_min_w,
                               float *out_max_w,
                               float *out_h);

typedef struct {
    uint64_t explicit_mask; /* Bits set for explicitly specified property groups */
    uint64_t inherit_mask;  /* Bits forcing explicit CSS `inherit` from parent */

    /* Layout & Box Model */
    uint32_t display;        /* MfCssDisplay (default BLOCK) */
    uint32_t position;       /* MfCssPosition (default STATIC) */
    uint32_t box_sizing;     /* MfCssBoxSizing (default BORDER_BOX) */
    uint32_t overflow_x;     /* MfCssOverflow */
    uint32_t overflow_y;     /* MfCssOverflow */
    uint32_t visibility;     /* MfCssVisibility */
    uint32_t pointer_events; /* MfCssPointerEvents */
    uint32_t cursor;         /* MfCssCursor */
    uint32_t isolation;      /* MfCssIsolation */
    int32_t  z_index;
    bool     has_z_index;    /* true => creates stacking context on positioned/grid items */
    int32_t  order;          /* CSS Grid item `order` */

    MfCssLength width;
    MfCssLength height;
    MfCssLength min_width;
    MfCssLength min_height;
    MfCssLength max_width;
    MfCssLength max_height;
    float       aspect_ratio; /* width / height if > 0, else ignored */

    MfCssLength margin[4];   /* [top, right, bottom, left] */
    MfCssLength padding[4];  /* [top, right, bottom, left] */
    MfCssLength inset[4];    /* [top, right, bottom, left] for positioning */

    /* CSS Grid Container & Item Properties */
    MfCssGridTemplate  grid_cols;
    MfCssGridTemplate  grid_rows;
    MfCssTrackSize     grid_auto_cols;
    MfCssTrackSize     grid_auto_rows;
    uint32_t           grid_auto_flow;  /* MfCssAutoFlow */
    MfCssLength        row_gap;
    MfCssLength        col_gap;
    uint32_t           justify_items;   /* MfCssAlign */
    uint32_t           align_items;     /* MfCssAlign */
    uint32_t           justify_content; /* MfCssAlign */
    uint32_t           align_content;   /* MfCssAlign */
    uint32_t           justify_self;    /* MfCssAlign (default AUTO) */
    uint32_t           align_self;      /* MfCssAlign (default AUTO) */
    MfCssGridPlacement grid_place;

    /* Backgrounds & Replaced Image */
    MfCssColor     bg_color;
    MfCssGradient  bg_gradient;
    MfCssBgImage   bg_image;
    uint32_t       content_image_id; /* Non-zero => replaced <img> element */
    float          content_image_w;
    float          content_image_h;
    uint32_t       object_fit;       /* MfCssObjectFit */
    MfCssLength    object_pos_x;     /* Default 50% */
    MfCssLength    object_pos_y;     /* Default 50% */
    uint32_t       image_rendering;  /* MfCssImageRendering */

    /* Borders, Corners, Outlines & Shadows */
    float          border_width[4];  /* [top, right, bottom, left] in px */
    MfCssColor     border_color[4];
    uint32_t       border_style[4];  /* MfCssBorderStyle */
    MfCssLength    border_radius[4]; /* [TL, TR, BR, BL] px or % */
    float          corner_squircle;  /* 2.0 = standard CSS circle, 4.0..5.0 = Apple G2 squircle */
    MfCssOutline   outline;
    MfCssBoxShadow shadows[MF_CSS_MAX_SHADOWS];
    uint32_t       shadow_count;

    /* Visual Compositing, Filters, Clip & Transforms */
    float               opacity; /* [0..1], default 1.0 */
    uint32_t            blend_mode; /* MfCssBlendMode */
    MfCssFilter         filter;
    MfCssBackdropFilter backdrop_filter;
    MfCssClipPath       clip_path;
    MfCssTransform      transform;

    /* Typography */
    MfCssTypography typo;

    /* Animation Engine Wiring */
    MfCssTransition    transitions[MF_CSS_MAX_TRANSITIONS];
    uint32_t           transition_count;
    MfCssAnimationSpec animation;

    /* Measurement callback & application payload */
    MfCssMeasureFn measure_fn;
    void          *measure_ctx;
    uint64_t       user_id;
} MfCssStyle;

/* Returns W3C-accurate CSS default style (block, border-box, auto dims, opacity 1, etc.) */
MfCssStyle mf_css_style_default(void);

/* Merges properties whose explicit_mask bits are set in `override_style` into `dst`. */
void mf_css_style_merge(MfCssStyle *dst, const MfCssStyle *override_style);

/* Resolves inherited properties (typography, color, visibility, cursor, pointer-events)
 * from `parent` into `child` where child did not explicitly override them. */
void mf_css_style_inherit(MfCssStyle *child, const MfCssStyle *parent);

/* Interpolates two styles at t in [0..1] (OKLCH/Oklab colors, Quaternion SLERP transforms). */
MfCssStyle mf_css_style_lerp(const MfCssStyle *a, const MfCssStyle *b,
                             float t, MfRect border_box, const MfCssEnv *env);

/* =========================================================================
 * 10. Cascade Stylesheet, Custom Properties (--var), State & Media Queries
 * ========================================================================= */
typedef enum {
    MF_CSS_STATE_NONE          = 0,
    MF_CSS_STATE_HOVER         = 1 << 0,
    MF_CSS_STATE_ACTIVE        = 1 << 1,
    MF_CSS_STATE_FOCUS         = 1 << 2,
    MF_CSS_STATE_FOCUS_VISIBLE = 1 << 3,
    MF_CSS_STATE_DISABLED      = 1 << 4,
    MF_CSS_STATE_CHECKED       = 1 << 5
} MfCssStateFlags;

typedef struct {
    uint64_t selector_hash;  /* Primary tag/class/id hash (0 = universal `*`) */
    uint64_t selector_hash2; /* Optional secondary compound hash (e.g. `.tab.active` or `button.cta`) */
    uint32_t state_mask;     /* Required MfCssStateFlags */
    uint32_t specificity;    /* (id << 16) | (class_pseudo << 8) | tag */
    float    media_min_w;    /* <= 0 => no min-width constraint */
    float    media_max_w;    /* <= 0 => no max-width constraint */
    int8_t   media_dark;     /* -1 = any, 0 = light only, 1 = dark only */
    int8_t   media_reduced_motion; /* -1 = any, 0 = no-pref, 1 = reduce */
    MfCssStyle style;
} MfCssRule;

typedef struct {
    uint64_t    name_hash;
    MfCssColor  color_val;
    MfCssLength length_val;
    float       scalar_val;
    uint8_t     kind; /* 0=empty, 1=color, 2=length, 3=scalar */
} MfCssCustomProp;

/* Compact sparse rule header (72 B); extended combinator bytecode + declared
 * property values are packed into `payload`. */
typedef struct {
    uint64_t selector_hash;
    uint64_t selector_hash2;
    uint64_t selector_hash3;
    uint64_t not_hash;
    uint64_t inherit_mask;
    uint32_t state_mask;
    uint32_t specificity;
    float    media_min_w;
    float    media_max_w;
    uint32_t payload_offset;
    uint16_t payload_len;
    uint8_t  pseudo_flags;
    uint8_t  ext_sel_len;
    int16_t  nth_a;
    int16_t  nth_b;
    int8_t   media_dark;
    int8_t   media_reduced_motion;
    uint8_t  not_state_mask;
    uint8_t  _pad;
} MfCssRuleHeader;

/* Self-contained, zero-GC sparse stylesheet (~77.5 KB, strictly <= 96 KB). */
typedef struct {
    MfCssRuleHeader rule_headers[MF_CSS_MAX_RULES];
    MfCssCustomProp vars[MF_CSS_MAX_CUSTOM_PROPS];
    uint32_t        rule_count;
    uint32_t        var_count;
    uint32_t        payload_used;
    uint32_t        _pad;
    uint8_t         payload[MF_CSS_SHEET_PAYLOAD_CAP];
} MfCssStyleSheet;

uint64_t mf_css_hash_str(const char *s);
void     mf_css_sheet_init(MfCssStyleSheet *sheet);
bool     mf_css_sheet_add_rule(MfCssStyleSheet *sheet, const MfCssRule *rule);
bool     mf_css_sheet_set_var_color(MfCssStyleSheet *sheet, const char *name, MfCssColor val);
bool     mf_css_sheet_set_var_length(MfCssStyleSheet *sheet, const char *name, MfCssLength val);
bool     mf_css_sheet_set_var_scalar(MfCssStyleSheet *sheet, const char *name, float val);
bool     mf_css_sheet_get_var_color(const MfCssStyleSheet *sheet, const char *name, MfCssColor *out_val);
bool     mf_css_sheet_get_var_length(const MfCssStyleSheet *sheet, const char *name, MfCssLength *out_val);
bool     mf_css_sheet_get_var_scalar(const MfCssStyleSheet *sheet, const char *name, float *out_val);
size_t   mf_css_sheet_memory_bytes(const MfCssStyleSheet *sheet);

/* Resolves matching rules from `sheet` sorted by (specificity, source order)
 * onto `base_style`, filtered by `selector_hashes`, `state_flags`, and `env`. */
MfCssStyle mf_css_sheet_resolve(const MfCssStyleSheet *sheet,
                                const MfCssStyle *base_style,
                                const uint64_t *selector_hashes,
                                uint32_t selector_count,
                                uint32_t state_flags,
                                const MfCssEnv *env);

/* =========================================================================
 * 11. Persistent Keyframe & Retargetable Spring/Bezier Animator Pool
 * ========================================================================= */
typedef struct {
    float         offset; /* [0..1] */
    MfCssStyle    style;
    MfCssTimingFn timing;
} MfCssKeyframe;

typedef struct {
    MfCssBoxShadow shadows[MF_CSS_MAX_SHADOWS];
    uint32_t       count;
} MfCssShadowList;

/* Compact animatable style snapshot (~728 B vs 4,040 B full MfCssStyle). */
typedef struct {
    uint64_t            explicit_mask;
    float               opacity;
    float               corner_squircle;
    float               font_weight;
    float               letter_spacing;
    float               word_spacing;
    MfCssColor          bg_color;
    MfCssColor          typo_color;
    MfCssLength         font_size;
    MfCssLength         width;
    MfCssLength         height;
    MfCssLength         row_gap;
    MfCssLength         col_gap;
    MfCssLength         padding[4];
    MfCssLength         margin[4];
    MfCssLength         inset[4];
    MfCssLength         border_radius[4];
    float               border_width[4];
    MfCssColor          border_color[4];
    MfCssFilter         filter;
    MfCssBackdropFilter backdrop_filter;
    uint16_t            xform_idx;
    uint16_t            grad_idx;
    uint16_t            shadow_idx;
    uint8_t             display;
    uint8_t             visibility;
} MfCssAnimSnap;

typedef struct {
    uint32_t      id;
    float         frame_offsets[MF_CSS_MAX_KEYFRAMES];
    MfCssTimingFn frame_timings[MF_CSS_MAX_KEYFRAMES];
    uint16_t      frame_snaps[MF_CSS_MAX_KEYFRAMES];
    uint8_t       frame_count;
    bool          used;
    uint8_t       _pad[2];
} MfCssKeyframes;

typedef struct {
    uint64_t      node_key;
    float         trans_elapsed;
    float         trans_duration;
    float         trans_delay;
    float         last_eased;
    MfCssTimingFn trans_timing;
    MfSpring1D    spring_t;
    float         anim_elapsed;
    uint32_t      anim_kf_id;
    uint32_t      last_seen_frame;
    uint16_t      target_snap;
    uint16_t      from_snap;
    uint8_t       trans_prop;
    bool          trans_active;
    bool          used;
    uint8_t       _pad;
} MfCssAnimSlot;

/* Compact pooled animator (~232 KB vs 4.16 MB previously — 18x smaller). */
typedef struct {
    bool            reduced_motion; /* Offset 0: safe for direct reads by MFCssRenderer */
    bool            any_active;
    uint8_t         _pad0[2];
    uint32_t        next_kf_id;
    uint32_t        frame_counter;
    uint32_t        _pad1;
    MfCssAnimSlot   slots[MF_CSS_MAX_ANIM_SLOTS];
    MfCssKeyframes  keyframe_defs[MF_CSS_MAX_KEYFRAME_DEFS];
    MfCssAnimSnap   snaps[MF_CSS_MAX_ANIM_SNAPS];
    MfCssTransform  xforms[MF_CSS_MAX_ANIM_XFORMS];
    MfCssGradient   grads[MF_CSS_MAX_ANIM_GRADS];
    MfCssShadowList shadow_lists[MF_CSS_MAX_ANIM_SHADOWS];
    uint8_t         snap_flags[MF_CSS_MAX_ANIM_SNAPS];
    uint8_t         xform_used[MF_CSS_MAX_ANIM_XFORMS];
    uint8_t         grad_used[MF_CSS_MAX_ANIM_GRADS];
    uint8_t         shadow_used[MF_CSS_MAX_ANIM_SHADOWS];
} MfCssAnimator;

MfCssAnimator *mf_css_animator_create(void);
void           mf_css_animator_destroy(MfCssAnimator *anim);
void           mf_css_animator_init(MfCssAnimator *anim);
void           mf_css_animator_set_reduced_motion(MfCssAnimator *anim, bool reduced_motion);
bool           mf_css_animator_is_reduced_motion(const MfCssAnimator *anim);
size_t         mf_css_animator_memory_bytes(const MfCssAnimator *anim);

/* Registers a @keyframes definition; returns non-zero keyframes_id. */
uint32_t mf_css_animator_register_keyframes(MfCssAnimator *anim,
                                            const MfCssKeyframe *frames,
                                            uint32_t frame_count);

/* Evaluates a CSS timing function (cubic-bezier/steps/linear) at t in [0..1]. */
float mf_css_eval_timing(MfCssTimingFn fn, float t);

/* Submits desired target style for persistent `node_key`, steps active
 * transition & @keyframes by `dt`, and writes the live interpolated style.
 * Returns true if this node is still animating. */
bool mf_css_animator_update_node(MfCssAnimator *anim,
                                 uint64_t node_key,
                                 const MfCssStyle *target_style,
                                 MfRect border_box,
                                 const MfCssEnv *env,
                                 float dt,
                                 MfCssStyle *out_animated);

/* Advances global frame counter & returns whether any slot animated this frame. */
bool mf_css_animator_end_frame(MfCssAnimator *anim);

/* Zero-GC CSS text parser: parses semicolon-separated CSS declarations into `style`
 * (resolving var(--x) against optional `sheet`), and full CSS stylesheets (rules,
 * :root custom properties, @media, and @keyframes into optional `animator`). */
void     mf_css_parse_declarations(const char *css, size_t len,
                                   MfCssStyle *style,
                                   const MfCssStyleSheet *sheet);
static inline void mf_css_parse_declarations_cstr(const char *css,
                                                  MfCssStyle *style,
                                                  const MfCssStyleSheet *sheet) {
    mf_css_parse_declarations(css ? css : "", mf_css_cstr_len_(css), style, sheet);
}
uint32_t mf_css_parse_stylesheet(const char *css, size_t len,
                                 MfCssStyleSheet *sheet,
                                 MfCssAnimator *animator);
static inline uint32_t mf_css_parse_stylesheet_cstr(const char *css,
                                                    MfCssStyleSheet *sheet,
                                                    MfCssAnimator *animator) {
    return mf_css_parse_stylesheet(css ? css : "", mf_css_cstr_len_(css), sheet, animator);
}

/* =========================================================================
 * 12. Flat Zero-Allocation CSS Grid + Positioning + Transform Tree
 * ========================================================================= */
typedef struct {
    MfRect    border_box;    /* Final border-box in root layout coordinates */
    MfRect    padding_box;   /* Inset by border_width */
    MfRect    content_box;   /* Inset by border_width + padding */
    MfRect    visual_aabb;   /* Screen-space AABB after full 4x4 transform */
    MfCssMat4 world_matrix;  /* Accumulated 4x4 transform matrix (column-major) */
    MfCssMat4 inv_matrix;    /* Precomputed inverse for projective hit-testing */
    float     resolved_radius[4]; /* Corner radii [TL, TR, BR, BL] after CSS overlap scaling */
    float     resolved_font_size;
    float     resolved_opacity;   /* Effective accumulated opacity */
    uint16_t  grid_col_start;
    uint16_t  grid_col_end;
    uint16_t  grid_row_start;
    uint16_t  grid_row_end;
    bool      visible;       /* false if display:none or visibility:hidden */
    bool      has_inv_matrix;
} MfCssLayoutResult;

typedef struct {
    uint32_t node_id;
    int32_t  z_index;
    uint32_t tree_order;
    uint16_t clip_depth;
} MfCssPaintItem;

/* Opaque/heap-friendly flat tree with content-addressed style interning */
typedef struct MfCssTree MfCssTree;

MfCssTree *mf_css_tree_create(void);
void       mf_css_tree_destroy(MfCssTree *tree);
void       mf_css_tree_reset(MfCssTree *tree);

/* Configure viewport/theme/Retina environment for the next solve. */
void mf_css_tree_set_env(MfCssTree *tree, MfCssEnv env);

/* Add a node under `parent_id` (MF_CSS_INVALID for root). */
uint32_t mf_css_tree_add_node(MfCssTree *tree, uint32_t parent_id, const MfCssStyle *style);

/* Attach optional UTF-8 text payload (pointer must remain valid during solve/render). */
void mf_css_tree_set_text(MfCssTree *tree, uint32_t node_id, const char *utf8, size_t len);
static inline void mf_css_tree_set_text_cstr(MfCssTree *tree, uint32_t node_id, const char *utf8_cstr) {
    mf_css_tree_set_text(tree, node_id, utf8_cstr, mf_css_cstr_len_(utf8_cstr));
}
const char *mf_css_tree_get_text(const MfCssTree *tree, uint32_t node_id, size_t *out_len);

/* Set scroll offset on overflow:scroll/auto containers & query solved scrollable content size. */
void mf_css_tree_set_scroll(MfCssTree *tree, uint32_t node_id, float scroll_x, float scroll_y);
void mf_css_tree_get_content_size(const MfCssTree *tree, uint32_t node_id, float *out_w, float *out_h);

/* Register named grid areas on a grid container node (e.g. "header", col 1..4, row 1..2). */
bool mf_css_tree_add_grid_area(MfCssTree *tree, uint32_t container_id,
                               const char *area_name,
                               uint16_t col_start, uint16_t col_end,
                               uint16_t row_start, uint16_t row_end);

/* Update a node's style in place (e.g. after running MfCssAnimator). */
bool mf_css_tree_set_style(MfCssTree *tree, uint32_t node_id, const MfCssStyle *style);
const MfCssStyle *mf_css_tree_get_style(const MfCssTree *tree, uint32_t node_id);
const MfCssStyle *mf_css_tree_get_computed_style(const MfCssTree *tree, uint32_t node_id);

/* Tree topology & memory introspection accessors (used by GPU renderer & tests). */
uint32_t mf_css_tree_node_count(const MfCssTree *tree);
uint32_t mf_css_tree_unique_style_count(const MfCssTree *tree);
size_t   mf_css_tree_memory_bytes(const MfCssTree *tree);
uint32_t mf_css_tree_parent(const MfCssTree *tree, uint32_t node_id);
uint32_t mf_css_tree_first_child(const MfCssTree *tree, uint32_t node_id);
uint32_t mf_css_tree_next_sibling(const MfCssTree *tree, uint32_t node_id);

/* Run full CSS inheritance + 2-pass CSS Grid + Positioning + Transform + Stacking-Context solve. */
void mf_css_tree_solve(MfCssTree *tree, uint32_t root_id, float origin_x, float origin_y,
                       float avail_w, float avail_h);

/* Query solved geometry, transform matrices, and resolved radii for any node. */
MfCssLayoutResult mf_css_tree_get_layout(const MfCssTree *tree, uint32_t node_id);

/* Query CSS Stacking-Context sorted paint order (back-to-front). */
uint32_t mf_css_tree_paint_order(const MfCssTree *tree, const MfCssPaintItem **out_items);

/* Projective inverse-transformed hit-test in reverse stacking order (topmost wins,
 * respects pointer-events:none, visibility:hidden, overflow clip, and 3D transforms!). */
uint32_t mf_css_tree_hit_test(const MfCssTree *tree, float screen_x, float screen_y);

/* =========================================================================
 * 13. Ergonomic Inline Style Builder Helpers (Sets Value + explicit_mask!)
 * ========================================================================= */
static inline void mf_css_set_display(MfCssStyle *s, MfCssDisplay d) {
    s->display = (uint32_t)d; s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_DISPLAY);
}
static inline void mf_css_set_position(MfCssStyle *s, MfCssPosition p) {
    s->position = (uint32_t)p; s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_POSITION);
}
static inline void mf_css_set_size(MfCssStyle *s, MfCssLength w, MfCssLength h) {
    s->width = w; s->height = h;
    s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_WIDTH) | MF_CSS_BIT(MF_CSS_PROP_HEIGHT);
}
static inline void mf_css_set_padding_all(MfCssStyle *s, MfCssLength v) {
    s->padding[0] = s->padding[1] = s->padding[2] = s->padding[3] = v;
    s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_PADDING);
}
static inline void mf_css_set_padding(MfCssStyle *s, MfCssLength t, MfCssLength r, MfCssLength b, MfCssLength l) {
    s->padding[0] = t; s->padding[1] = r; s->padding[2] = b; s->padding[3] = l;
    s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_PADDING);
}
static inline void mf_css_set_margin_all(MfCssStyle *s, MfCssLength v) {
    s->margin[0] = s->margin[1] = s->margin[2] = s->margin[3] = v;
    s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_MARGIN);
}
static inline void mf_css_set_margin(MfCssStyle *s, MfCssLength t, MfCssLength r, MfCssLength b, MfCssLength l) {
    s->margin[0] = t; s->margin[1] = r; s->margin[2] = b; s->margin[3] = l;
    s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_MARGIN);
}
static inline void mf_css_set_inset(MfCssStyle *s, MfCssLength t, MfCssLength r, MfCssLength b, MfCssLength l) {
    s->inset[0] = t; s->inset[1] = r; s->inset[2] = b; s->inset[3] = l;
    s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_INSET);
}
static inline void mf_css_set_gap(MfCssStyle *s, MfCssLength row_gap, MfCssLength col_gap) {
    s->row_gap = row_gap; s->col_gap = col_gap;
    s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_GAP);
}
static inline void mf_css_set_overflow(MfCssStyle *s, MfCssOverflow ox, MfCssOverflow oy) {
    s->overflow_x = (uint32_t)ox; s->overflow_y = (uint32_t)oy;
    s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_OVERFLOW);
}
static inline void mf_css_set_z_index(MfCssStyle *s, int32_t z) {
    s->z_index = z; s->has_z_index = true;
    s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_Z_INDEX);
}
static inline void mf_css_set_bg_color(MfCssStyle *s, MfCssColor col) {
    s->bg_color = col; s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_BG_COLOR);
}
static inline void mf_css_set_color(MfCssStyle *s, MfCssColor col) {
    s->typo.color = col; s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_COLOR);
}
static inline void mf_css_set_font_size(MfCssStyle *s, MfCssLength sz) {
    s->typo.font_size = sz; s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_FONT_SIZE);
}
static inline void mf_css_set_border_all(MfCssStyle *s, float width, MfCssBorderStyle st, MfCssColor col) {
    for (int i = 0; i < 4; i++) {
        s->border_width[i] = width;
        s->border_style[i] = (uint32_t)st;
        s->border_color[i] = col;
    }
    s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_BORDER_WIDTH) |
                        MF_CSS_BIT(MF_CSS_PROP_BORDER_STYLE) |
                        MF_CSS_BIT(MF_CSS_PROP_BORDER_COLOR);
}
static inline void mf_css_set_radius_all(MfCssStyle *s, MfCssLength r) {
    s->border_radius[0] = s->border_radius[1] = s->border_radius[2] = s->border_radius[3] = r;
    s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_BORDER_RADIUS);
}
static inline void mf_css_set_radius(MfCssStyle *s, MfCssLength tl, MfCssLength tr, MfCssLength br, MfCssLength bl) {
    s->border_radius[0] = tl; s->border_radius[1] = tr; s->border_radius[2] = br; s->border_radius[3] = bl;
    s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_BORDER_RADIUS);
}
static inline void mf_css_add_shadow(MfCssStyle *s, float ox, float oy, float blur, float spread, MfCssColor col, bool inset) {
    if (s->shadow_count < MF_CSS_MAX_SHADOWS) {
        s->shadows[s->shadow_count++] = (MfCssBoxShadow){ ox, oy, blur, spread, col, inset };
        s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_BOX_SHADOW);
    }
}
static inline void mf_css_add_transform(MfCssStyle *s, MfCssTransformOp op) {
    if (s->transform.op_count < MF_CSS_MAX_TRANSFORM_OPS) {
        s->transform.ops[s->transform.op_count++] = op;
        s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_TRANSFORM);
    }
}
static inline void mf_css_add_transition(MfCssStyle *s, MfCssAnimProperty prop, float dur, float delay, MfCssTimingFn fn) {
    if (s->transition_count < MF_CSS_MAX_TRANSITIONS) {
        s->transitions[s->transition_count++] = (MfCssTransition){ (uint32_t)prop, dur, delay, fn };
        s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_TRANSITIONS);
    }
}
static inline void mf_css_set_opacity(MfCssStyle *s, float a) {
    s->opacity = a; s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_OPACITY);
}
static inline void mf_css_set_grid_cols_repeat(MfCssStyle *s, MfCssRepeatMode mode, uint32_t count, MfCssTrackSize track) {
    s->grid_cols.count = 0;
    s->grid_cols.repeat_mode = (uint32_t)mode;
    s->grid_cols.repeat_count = count;
    s->grid_cols.repeat_track = track;
    s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_GRID_TEMPLATE_COLS);
}
static inline void mf_css_set_grid_rows_repeat(MfCssStyle *s, MfCssRepeatMode mode, uint32_t count, MfCssTrackSize track) {
    s->grid_rows.count = 0;
    s->grid_rows.repeat_mode = (uint32_t)mode;
    s->grid_rows.repeat_count = count;
    s->grid_rows.repeat_track = track;
    s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_GRID_TEMPLATE_ROWS);
}
static inline void mf_css_set_grid_cols(MfCssStyle *s, const MfCssTrackSize *tracks, uint32_t count) {
    uint32_t n = count > MF_CSS_MAX_TEMPLATE_TRACKS ? MF_CSS_MAX_TEMPLATE_TRACKS : count;
    s->grid_cols.repeat_mode = MF_CSS_REPEAT_NONE;
    s->grid_cols.count = n;
    for (uint32_t i = 0; i < n; i++) s->grid_cols.tracks[i] = tracks[i];
    s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_GRID_TEMPLATE_COLS);
}
static inline void mf_css_set_grid_rows(MfCssStyle *s, const MfCssTrackSize *tracks, uint32_t count) {
    uint32_t n = count > MF_CSS_MAX_TEMPLATE_TRACKS ? MF_CSS_MAX_TEMPLATE_TRACKS : count;
    s->grid_rows.repeat_mode = MF_CSS_REPEAT_NONE;
    s->grid_rows.count = n;
    for (uint32_t i = 0; i < n; i++) s->grid_rows.tracks[i] = tracks[i];
    s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_GRID_TEMPLATE_ROWS);
}
static inline void mf_css_set_grid_place(MfCssStyle *s, int16_t cs, int16_t ce, int16_t rs, int16_t re) {
    s->grid_place.col_start = cs; s->grid_place.col_end = ce;
    s->grid_place.row_start = rs; s->grid_place.row_end = re;
    s->grid_place.col_span = 0; s->grid_place.row_span = 0;
    s->grid_place.area_hash = 0;
    s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_GRID_PLACEMENT);
}
static inline void mf_css_set_grid_span(MfCssStyle *s, uint16_t col_span, uint16_t row_span) {
    s->grid_place.col_span = col_span; s->grid_place.row_span = row_span;
    s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_GRID_PLACEMENT);
}
static inline void mf_css_set_grid_area(MfCssStyle *s, const char *area_name) {
    s->grid_place.area_hash = area_name ? mf_css_hash_str(area_name) : 0ULL;
    s->explicit_mask |= MF_CSS_BIT(MF_CSS_PROP_GRID_PLACEMENT);
}

/* =========================================================================
 * 14. Compile-Time C/Zig ABI Parity Guards
 * ========================================================================= */
MF_CSS_STATIC_ASSERT(sizeof(MfCssColor) == 40, "MfCssColor ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssLength) == 16, "MfCssLength ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssEnv) == 32, "MfCssEnv ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssTrackSize) == 36, "MfCssTrackSize ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssGridTemplate) == 624, "MfCssGridTemplate ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssGridPlacement) == 24, "MfCssGridPlacement ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssGridArea) == 16, "MfCssGridArea ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssGradient) == 392, "MfCssGradient ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssBgImage) == 92, "MfCssBgImage ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssTypography) == 256, "MfCssTypography ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssTransform) == 560, "MfCssTransform ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssStyle) == 4040, "MfCssStyle ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssRule) == 4080, "MfCssRule ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssRuleHeader) == 72, "MfCssRuleHeader ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssCustomProp) == 72, "MfCssCustomProp ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssStyleSheet) == 79376, "MfCssStyleSheet ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssKeyframe) == 4072, "MfCssKeyframe ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssShadowList) == 244, "MfCssShadowList ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssAnimSnap) == 728, "MfCssAnimSnap ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssKeyframes) == 216, "MfCssKeyframes ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssAnimSlot) == 72, "MfCssAnimSlot ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssAnimator) == 231856, "MfCssAnimator ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssLayoutResult) == 228, "MfCssLayoutResult ABI mismatch");
MF_CSS_STATIC_ASSERT(sizeof(MfCssLineBreakResult) == 2576, "MfCssLineBreakResult ABI mismatch");
MF_CSS_STATIC_ASSERT(offsetof(MfCssAnimator, reduced_motion) == 0, "MfCssAnimator.reduced_motion must stay at offset 0");

#ifdef __cplusplus
}
#endif

#endif /* MF_CSS_H */
