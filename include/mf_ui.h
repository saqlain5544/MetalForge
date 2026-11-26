#ifndef MF_UI_H
#define MF_UI_H

#import "mf_metal.h"
#include "mf_anim.h"
#include "mf_a11y.h"
#include "mf_platform.h"

/* =========================================================================
 * MetalForge Immediate-Mode Native UI Theme & Widget Toolkit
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

typedef enum {
    MF_BTN_PRIMARY = 0,
    MF_BTN_SECONDARY,
    MF_BTN_GHOST,
    MF_BTN_DANGER,
    MF_BTN_PILL
} MfButtonVariant;

/* Animated state persisted across frames for springs, sliders, toggles, toasts */
#define MF_UI_MAX_WIDGET_STATES 128
#define MF_UI_MAX_TOASTS 4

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

/* Containers & Overlays */
- (void)card:(simd_float4)rect title:(const char *)title elevation:(float)elev;
- (void)setTooltip:(const char *)text forRect:(simd_float4)rect;
- (void)pushToast:(const char *)message accentHex:(uint32_t)hex duration:(float)sec;
- (void)drawToasts;
- (void)drawActiveTooltip;

/* Slide-Over Drawer & Modal Dialog Helpers (automatically spring-animated!) */
- (float)beginDrawer:(const char *)wid open:(BOOL *)open width:(float)width fromRight:(BOOL)fromRight;
- (void)endDrawer;
- (BOOL)beginModal:(const char *)wid open:(BOOL *)open size:(simd_float2)size title:(const char *)title
          outRect:(simd_float4 *)outRect;
- (void)endModal;

@end

#endif /* MF_UI_H */
