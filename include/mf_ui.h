#ifndef MF_UI_H
#define MF_UI_H

#import "mf_metal.h"
#include "mf_anim.h"
#include "mf_a11y.h"
#include "mf_layout.h"
#include "mf_flexbox.h"
#include "mf_reactive.h"
#include "mf_text_buffer.h"
#include "mf_platform.h"
#include "mf_simd.h"
#include "mf_telemetry.h"
#include "mf_style.h"
#include "mf_svg.h"
#include "mf_charts.h"
#include "mf_audio.h"
#include "mf_canvas.h"

#ifndef MF_SDF_FROSTED_GLASS
#define MF_SDF_FROSTED_GLASS MF_MAT_GLASS
#endif

/* =========================================================================
 * MetalForge Immediate-Mode Native UI Theme & Widget Toolkit (v3.0)
 * ========================================================================= */
typedef struct {
    bool dark;
    simd_float4 bg;
    simd_float4 surface;
    simd_float4 surface_elevated;
    simd_float4 pill;
    simd_float4 border;
    simd_float4 text_primary;
    simd_float4 text_muted;
    simd_float4 accent;
    simd_float4 accent_soft;
    simd_float4 success;
    simd_float4 warning;
    simd_float4 danger;
} MfTheme;

MfTheme mf_theme_light(uint32_t accent_hex);
MfTheme mf_theme_dark(uint32_t accent_hex);

/* Perceptually uniform Oklab color interpolation (powered by Zig mf_color_oklab_lerp) */
simd_float4 mf_ui_color_mix(simd_float4 a, simd_float4 b, float t);

/* Case-insensitive substring/subsequence matcher for Spotlight command palette (0 = no match, >0 = score) */
int mf_ui_fuzzy_match(const char *query, const char *candidate);

typedef enum {
    MF_BTN_PRIMARY = 0,
    MF_BTN_SECONDARY,
    MF_BTN_GHOST,
    MF_BTN_DANGER,
    MF_BTN_PILL
} MfButtonVariant;

/* O(1) FNV-1a open-addressing widget animation state table (zero heap allocations) */
#define MF_UI_MAX_WIDGET_STATES 512
#define MF_UI_WIDGET_HASH_SIZE  1024
#define MF_UI_MAX_SCROLL_STATES 32
#define MF_UI_MAX_TOASTS        4

typedef struct {
    uint64_t id;
    float value;
    float vel;
    float hover_t;
    float press_t;
    bool used;
} MfWidgetAnimState;

typedef struct {
    char message[128];
    uint32_t accent_hex;
    float age;
    float duration;
    MfSpring1D slide;
    bool active;
} MfToast;

typedef struct {
    char text[256];
    int length;
    int cursor;
    bool focused;
    float blink_t;
    MfSpring1D caret_x;
} MfTextInputState;

/* Hardware-clipped ScrollArea viewport & offset metadata */
typedef struct {
    MfRect viewport;        /* Outer clipped viewport rect (logical points) */
    MfRect content_rect;    /* Positioned content rect inside viewport */
    float  scroll_x;        /* Current horizontal scroll offset */
    float  scroll_y;        /* Current vertical scroll offset */
    float  max_scroll_x;    /* Maximum horizontal scroll offset */
    float  max_scroll_y;    /* Maximum vertical scroll offset */
    bool   is_hovered;      /* Pointer is over viewport (respecting overlays & clip) */
    bool   is_scrolling;    /* Inertia, rubber-band, or scrollbar thumb drag active */
} MfScrollAreaInfo;

/* O(1) Virtualized List frame descriptor (100,000+ rows in O(visible_rows)) */
typedef struct {
    MfVirtualRange   range;         /* Visible [first_idx, last_idx) window */
    MfScrollAreaInfo scroll;        /* Underlying hardware-clipped scroll area */
    MfRect           viewport;      /* Outer viewport rect */
    float            row_height;    /* Uniform row height (logical points) */
    uint32_t         total_count;   /* Total virtual row count */
} MfVirtualListInfo;

typedef struct {
    simd_float4 rect;       /* Screen-space row rect (x, y, w, h) */
    bool        hovered;    /* Pointer hovers row inside visible clipped viewport */
    bool        selected;   /* Row matches selected index */
    bool        clicked;    /* Click released on this row */
} MfVirtualRowResult;

static inline simd_float4 mf_virtual_list_row_rect(const MfVirtualListInfo *list, uint32_t row_idx) {
    if (!list || row_idx < list->range.first_idx) {
        return simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f);
    }
    float y = list->viewport.y + list->range.first_y_offset +
              (float)(row_idx - list->range.first_idx) * list->row_height;
    return simd_make_float4(list->viewport.x, y, list->viewport.w, list->row_height);
}

/* Spotlight-Style Command Palette item & persistent state (zero heap allocations) */
typedef struct {
    const char *id;         /* Unique command id (optional) */
    const char *title;      /* Primary display title */
    const char *subtitle;   /* Optional secondary description/category */
    const char *shortcut;   /* Optional right-aligned shortcut hint (e.g. "⌘K") */
} MfCommandItem;

typedef struct {
    MfTextInputState query;
    int              selected_index;
    MfScrollView     scroll;
    bool             was_open;
} MfCommandPaletteState;

/* Context-Scoped Chord Keymap dispatch result alias */
typedef MfKeymapDispatchResult MfKeymapMatch;

/* Native 120Hz GPU Code Editor configuration & per-frame result (zero per-frame allocs) */
typedef struct {
    MfSyntaxLang lang;          /* Syntax highlighting language (PLAIN, ZIG, C_OBJC, JSON, MARKDOWN) */
    float        font_size;     /* Monospace font size in logical points (<= 0 => 13.0f) */
    float        line_height;   /* Line row height in logical points (<= 0 => font_size * 1.55f) */
    float        corner_radius; /* Card & clip corner radius (<= 0 => 10.0f) */
    uint8_t      tab_size;      /* Spaces inserted per Tab key (0 => 4, clamped 2..8) */
    bool         show_gutter;   /* Render right-aligned line-number gutter + divider */
    bool         read_only;     /* Disable text edits while allowing scroll/selection/copy */
    bool         auto_indent;   /* Preserve leading indentation on Return */
} MfCodeEditorConfig;

typedef struct {
    bool     changed;           /* True if document text was modified this frame */
    bool     focused;           /* True if this code editor currently owns keyboard focus */
    bool     hovered;           /* True if pointer hovers the editor viewport */
    uint32_t cursor_line;       /* 0-based active line index */
    uint32_t cursor_col;        /* 0-based active column (UTF-8 cluster offset) */
    uint32_t line_count;        /* Total lines in document */
    uint32_t visible_first;     /* First visible line rendered */
    uint32_t visible_last;      /* Exclusive last visible line rendered */
    bool     has_selection;     /* True if a text selection is active */
    int32_t  hovered_diag_idx;  /* Hovered diagnostic index, or -1 if none */
} MfCodeEditorResult;

static inline MfCodeEditorConfig mf_code_editor_config_default(MfSyntaxLang lang) {
    return (MfCodeEditorConfig){
        .lang          = lang,
        .font_size     = 13.0f,
        .line_height   = 20.5f,
        .corner_radius = 10.0f,
        .tab_size      = 4,
        .show_gutter   = true,
        .read_only     = false,
        .auto_indent   = true
    };
}

/* Built-in CoreText measurement context for MfFlexTree leaf nodes (zero heap allocs) */
typedef struct {
#if defined(__OBJC__) && __has_feature(objc_arc)
    __unsafe_unretained MFMetalContext *gfx;
#else
    MFMetalContext *gfx;
#endif
    const char *text;
    MfFontKind  font;
    float       size;
    bool        bold;
    float       pad_x;          /* Extra horizontal padding per side (logical points) */
    float       pad_y;          /* Extra vertical padding per side (logical points) */
} MfFlexTextMeasureCtx;

void mf_ui_flex_measure_text(uint32_t node_id,
                             float avail_w,
                             float avail_h,
                             void *ctx,
                             float *out_w,
                             float *out_h);

/* =========================================================================
 * MetalForge v4.0 Any-Style Box, Data Visualization & Node-Graph Types
 * ========================================================================= */
typedef struct {
    simd_float4     fill;
    simd_float4     secondary;        /* Gradient end color or specular tint */
    simd_float4     border;
    simd_float4     shadow_color;
    float           border_width;
    float           radius;
    float           shadow_offset_x;
    float           shadow_offset_y;
    float           shadow_blur;      /* Soft elevation spread when hard_shadow == false */
    float           backdrop_blur;    /* Dual-Kawase strength when material == MF_MATERIAL_BACKDROP_BLUR */
    MfMaterialStyle material;         /* FLAT, GLASS, BACKDROP_BLUR, BEVEL, ALUMINUM */
    bool            hard_shadow;      /* True => crisp Neobrutalist hard offset shadow */
    bool            gradient_v;       /* Vertical gradient (fill -> secondary) when material == FLAT */
    bool            gradient_h;       /* Horizontal gradient (fill -> secondary) when material == FLAT */
} MfBoxStyle;

MfBoxStyle mf_box_style_from_theme(const MfThemeSpec *spec);

typedef struct {
    const char *name;
    const float *values;
    uint32_t count;
    simd_float4 color;
    bool fill_area;
} MfLineChartSeries;

typedef MfOhlcBar MfOhlcCandle;

typedef struct {
    const char *label;
    float value;
    simd_float4 color;
} MfDonutItem;

typedef struct {
    int32_t selected_node;
    int32_t hovered_node;
    bool edge_created;
    bool cycle_rejected;
} MfNodeGraphResult;

typedef struct {
    bool hovered;
    bool drawing;
    bool stroke_committed;
    uint32_t visible_verts;
    uint32_t visible_tris;
    uint32_t culled_strokes;
    float cursor_world_x;
    float cursor_world_y;
} MfCanvasWidgetResult;

@interface MFUICtx : NSObject

@property (nonatomic, weak) MFMetalContext *gfx;
@property (nonatomic, assign) MfTheme theme;
@property (nonatomic, assign) BOOL overlayMode;
@property (nonatomic, assign) BOOL soundEnabled;
@property (nonatomic, assign) BOOL hapticsEnabled;
@property (nonatomic, assign) BOOL reducedMotion;
@property (nonatomic, assign) BOOL highContrast;
@property (nonatomic, assign) float fontScale;
@property (nonatomic, readonly) BOOL needsAnimation;
@property (nonatomic, readonly) MfA11yTree *a11yTree;
@property (nonatomic, readonly) MfFlexTree *flexTree;
@property (nonatomic, readonly) float scrollDeltaX;
@property (nonatomic, readonly) float scrollDeltaY;
@property (nonatomic, readonly) size_t scratchMemoryBytes;

- (void)syncOsAccessibilityPrefs;
- (void)announce:(const char *)utf8;
- (void)releaseScratchBuffers;

- (instancetype)initWithMetalContext:(MFMetalContext *)gfx;

/* Frame lifecycle */
- (void)beginFrameWithDt:(float)dt;
- (void)endFrame;

/* Input routing */
- (void)onMouseDownAt:(NSPoint)pt;
- (void)onMouseDownAt:(NSPoint)pt pressure:(float)pressure;
- (void)onMouseDraggedAt:(NSPoint)pt;
- (void)onMouseDraggedAt:(NSPoint)pt pressure:(float)pressure;
- (void)onMouseUpAt:(NSPoint)pt;
- (void)onMouseMovedAt:(NSPoint)pt;
- (void)onScrollDeltaY:(CGFloat)deltaY at:(NSPoint)pt;
- (void)onScrollDeltaX:(CGFloat)deltaX deltaY:(CGFloat)deltaY at:(NSPoint)pt;
- (void)onScrollDeltaX:(CGFloat)deltaX
                deltaY:(CGFloat)deltaY
               precise:(BOOL)precise
                 phase:(NSEventPhase)phase
         momentumPhase:(NSEventPhase)momentumPhase
                    at:(NSPoint)pt;
- (void)onScrollEvent:(NSEvent *)event at:(NSPoint)pt;
- (void)onMagnify:(CGFloat)magnification at:(NSPoint)pt;
- (void)onKeyDown:(NSEvent *)event;

/* Per-frame coalesced sub-frame pointer samples (cleared at endFrame) */
- (uint32_t)pointerSamples:(const MfPointerSample **)outSamples;

/* Widgets — return YES when triggered / value changed */
- (BOOL)button:(const char *)label rect:(simd_float4)rect variant:(MfButtonVariant)variant;
- (BOOL)toggle:(const char *)label id:(const char *)wid rect:(simd_float4)rect value:(BOOL *)val;
- (BOOL)slider:(const char *)label id:(const char *)wid rect:(simd_float4)rect
         value:(float *)val min:(float)minV max:(float)maxV format:(const char *)fmt;
- (BOOL)segmentedControl:(const char *)wid rect:(simd_float4)rect
                  labels:(const char *const *)labels count:(int)count selected:(int *)selected;
- (BOOL)accordionHeader:(const char *)title id:(const char *)wid rect:(simd_float4)rect
               expanded:(BOOL *)expanded animProgress:(float *)outProgress01;
- (BOOL)dropdownButton:(const char *)label id:(const char *)wid rect:(simd_float4)rect
            items:(NSArray<NSString *> *)items selectedIndex:(int *)selectedIdx inView:(NSView *)view;
- (BOOL)textInput:(const char *)placeholder id:(const char *)wid rect:(simd_float4)rect state:(MfTextInputState *)st;

/* Data Display & Feedback Widgets */
- (void)badge:(const char *)label x:(float)x y:(float)y colorHex:(uint32_t)hex;
- (void)progressBar:(simd_float4)rect progress:(float)p01 shimmer:(BOOL)shimmer color:(simd_float4)col;
- (void)radialProgress:(simd_float4)rect progress:(float)p01 label:(const char *)label color:(simd_float4)col;
- (void)sparkline:(simd_float4)rect values:(const float *)vals count:(int)count
            color:(simd_float4)col fillArea:(BOOL)fillArea;
- (void)barChart:(simd_float4)rect values:(const float *)vals labels:(const char *const *)labels
           count:(int)count color:(simd_float4)col;

/* Real-Time Audio Oscilloscope + Stereo VU Meter & Frame/GPU Profiler HUD */
- (void)oscilloscope:(simd_float4)rect title:(const char *)title color:(simd_float4)color;
- (void)perfHud:(simd_float4)rect profiler:(const MfFrameProfiler *)profiler stats:(MFMetalStats)stats;

/* Containers, ScrollArea, VirtualList, SplitPane & Overlays */
- (void)card:(simd_float4)rect title:(const char *)title elevation:(float)elev;
- (void)setTooltip:(const char *)text forRect:(simd_float4)rect;
- (void)pushToast:(const char *)message accentHex:(uint32_t)hex duration:(float)sec;
- (void)drawToasts;
- (void)drawActiveTooltip;

/* Hardware-Clipped Scroll Area (MfScrollView inertia + rubber-band + overlay scrollbars + SDF rounded clip) */
- (MfScrollAreaInfo)beginScrollArea:(const char *)wid
                               rect:(simd_float4)viewport
                        contentSize:(simd_float2)contentSize
                              state:(MfScrollView *)state;
- (MfScrollAreaInfo)beginScrollArea:(const char *)wid
                               rect:(simd_float4)viewport
                       cornerRadius:(float)radius
                        contentSize:(simd_float2)contentSize
                              state:(MfScrollView *)state;
- (void)endScrollArea;

/* Native 120Hz GPU Code Editor (MfTextBuffer + Syntax Highlighting + Squiggles + Rounded Clip) */
- (MfCodeEditorResult)codeEditor:(const char *)wid
                            rect:(simd_float4)rect
                          buffer:(MfTextBuffer *)buffer
                          config:(const MfCodeEditorConfig *)config
                          scroll:(MfScrollView *)scroll;
- (MfCodeEditorResult)codeEditor:(const char *)wid
                            rect:(simd_float4)rect
                          buffer:(MfTextBuffer *)buffer
                            lang:(MfSyntaxLang)lang
                          scroll:(MfScrollView *)scroll
                         focused:(BOOL *)focused;

/* Declarative 2-Pass Zero-Alloc Flexbox Layout Integration (backed by embedded MfFlexTree) */
- (void)flexReset;
- (uint32_t)flexAddNode:(const MfFlexStyle *)style parent:(uint32_t)parentId;
- (void)flexSolveRoot:(uint32_t)rootId width:(float)width height:(float)height;
- (void)flexSolveRoot:(uint32_t)rootId origin:(simd_float2)origin width:(float)width height:(float)height;
- (simd_float4)flexRectForNode:(uint32_t)nodeId;

/* Context-Scoped Chord Keymap Dispatch & Pending Chord Indicator Pill */
- (MfKeymapMatch)dispatchKeymap:(MfKeymap *)keymap
                        context:(const char *)context
                      outAction:(uint32_t *)outAction;
- (void)chordIndicator:(const MfKeymap *)keymap;
- (void)chordIndicator:(const MfKeymap *)keymap at:(simd_float2)origin;

/* O(1) Virtualized List Widget (100,000+ rows in O(visible_rows), zero heap allocations) */
- (MfVirtualListInfo)beginVirtualList:(const char *)wid
                                 rect:(simd_float4)viewport
                            rowHeight:(float)rowHeight
                           totalCount:(uint32_t)totalCount
                             overscan:(uint32_t)overscan
                                state:(MfScrollView *)state;
- (MfVirtualRowResult)virtualListRow:(const MfVirtualListInfo *)list
                               index:(uint32_t)rowIndex
                            selected:(int32_t *)selectedIndex
                               label:(const char *)a11yLabel;
- (void)endVirtualList;

/* Interactive Split-Pane Divider (mf_layout_split_pane + drag resize + cursor feedback) */
- (MfSplitPaneResult)splitDivider:(const char *)wid
                            outer:(MfRect)outer
                            ratio:(float *)ratio
                             minA:(float)minA
                             minB:(float)minB
                        thickness:(float)dividerThickness
                       horizontal:(BOOL)horizontal;

/* Spotlight-Style Command Palette (spring-scaled frosted glass + fuzzy search + keyboard nav) */
- (BOOL)beginCommandPalette:(const char *)wid
                       open:(BOOL *)open
                      state:(MfCommandPaletteState *)state
                      items:(const MfCommandItem *)items
                      count:(int)count
           outExecutedIndex:(int *)outExecutedIndex;
- (void)endCommandPalette;

/* Slide-Over Drawer & Modal Dialog Helpers (automatically spring-animated!) */
- (float)beginDrawer:(const char *)wid open:(BOOL *)open width:(float)width fromRight:(BOOL)fromRight;
- (void)endDrawer;
- (BOOL)beginModal:(const char *)wid open:(BOOL *)open size:(simd_float2)size title:(const char *)title
          outRect:(simd_float4 *)outRect;
- (void)endModal;

/* =========================================================================
 * MetalForge v4.0 Universal Any-Style Design Token & Scoped Styling API
 * ========================================================================= */
- (void)applyStylePreset:(MfStylePresetId)preset;
- (void)applyThemeSpec:(MfThemeSpec)spec;
- (void)pushStyle:(MfThemeSpec)spec;
- (void)popStyle;
- (MfThemeSpec)currentStyle;
- (void)styledBox:(simd_float4)rect spec:(const MfBoxStyle *)box;

/* Crash-Proof Safety & Resource Leak Auditor Badge */
- (void)safetyBadge:(simd_float4)rect;

/* Zero-Alloc GPU Vector & SVG Widgets (Scratch Tessellation -> drawTriangles:) */
- (void)svgIcon:(MfIconId)icon rect:(simd_float4)rect color:(simd_float4)color strokeWidth:(float)strokeW;
- (void)svgPath:(const char *)pathD viewBox:(simd_float4)vb rect:(simd_float4)rect
           fill:(simd_float4)fill stroke:(simd_float4)stroke strokeWidth:(float)strokeW;
- (void)svgDoc:(const MfSvgDoc *)doc rect:(simd_float4)rect;

/* High-Performance Data Visualization, Live Audio FFT Spectrum & Interactive Node-Graph */
- (void)lineChart:(const char *)wid rect:(simd_float4)rect title:(const char *)title
           series:(const MfLineChartSeries *)series seriesCount:(int)seriesCount;
- (void)candlestickChart:(const char *)wid rect:(simd_float4)rect title:(const char *)title
                 candles:(const MfOhlcCandle *)candles count:(uint32_t)count;
- (void)donutChart:(const char *)wid rect:(simd_float4)rect title:(const char *)title
             items:(const MfDonutItem *)items count:(int)count innerRatio:(float)innerRatio;
- (void)spectrumAnalyzer:(const char *)wid rect:(simd_float4)rect title:(const char *)title
                colorLow:(simd_float4)colorLow colorHigh:(simd_float4)colorHigh;
- (MfNodeGraphResult)nodeGraph:(const char *)wid rect:(simd_float4)rect graph:(MfNodeGraph *)graph;

/* Interactive Native GPU Drawing Canvas (Infinite Zoom, Coalesced Input, 1-Draw-Call AA Mesh) */
- (MfCanvasWidgetResult)drawingCanvas:(const char *)wid
                                 rect:(simd_float4)rect
                               canvas:(MfCanvas *)canvas
                                brush:(const MfCanvasBrush *)brush
                             showGrid:(BOOL)showGrid;

@end

#endif /* MF_UI_H */
