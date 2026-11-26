#ifndef MF_UI_H
#define MF_UI_H

#import "mf_metal.h"
#include "mf_anim.h"
#include "mf_a11y.h"
#include "mf_layout.h"
#include "mf_platform.h"
#include "mf_simd.h"
#include "mf_telemetry.h"

#ifndef MF_SDF_FROSTED_GLASS
#define MF_SDF_FROSTED_GLASS MF_MAT_GLASS
#endif

/* =========================================================================
 * MetalForge Immediate-Mode Native UI Theme & Widget Toolkit (v2.0)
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
@property (nonatomic, readonly) float scrollDeltaX;
@property (nonatomic, readonly) float scrollDeltaY;

- (void)syncOsAccessibilityPrefs;
- (void)announce:(const char *)utf8;

- (instancetype)initWithMetalContext:(MFMetalContext *)gfx;

/* Frame lifecycle */
- (void)beginFrameWithDt:(float)dt;
- (void)endFrame;

/* Input routing */
- (void)onMouseDownAt:(NSPoint)pt;
- (void)onMouseDraggedAt:(NSPoint)pt;
- (void)onMouseUpAt:(NSPoint)pt;
- (void)onMouseMovedAt:(NSPoint)pt;
- (void)onScrollDeltaY:(CGFloat)deltaY at:(NSPoint)pt;
- (void)onScrollDeltaX:(CGFloat)deltaX deltaY:(CGFloat)deltaY at:(NSPoint)pt;
- (void)onKeyDown:(NSEvent *)event;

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

/* Hardware-Clipped Scroll Area (MfScrollView inertia + rubber-band + overlay scrollbars) */
- (MfScrollAreaInfo)beginScrollArea:(const char *)wid
                               rect:(simd_float4)viewport
                        contentSize:(simd_float2)contentSize
                              state:(MfScrollView *)state;
- (void)endScrollArea;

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

@end

#endif /* MF_UI_H */
