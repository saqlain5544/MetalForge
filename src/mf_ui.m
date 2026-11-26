#import "mf_ui.h"
#import "mf_math.h"
#import "mf_utf8.h"
#import "mf_audio.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

static inline simd_float4 lerp4(simd_float4 a, simd_float4 b, float t) {
    return a + (b - a) * t;
}

static inline BOOL ptInRect(NSPoint pt, simd_float4 r) {
    return pt.x >= r.x && pt.x <= r.x + r.z && pt.y >= r.y && pt.y <= r.y + r.w;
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

/* Internal delegate helper for native NSMenu dropdowns */
@interface MFDropdownTarget : NSObject
@property (nonatomic, assign) int chosenIndex;
- (void)picked:(NSMenuItem *)item;
@end

@implementation MFDropdownTarget
- (void)picked:(NSMenuItem *)item { _chosenIndex = (int)item.tag; }
@end

@implementation MFUICtx {
    MfWidgetAnimState _states[MF_UI_MAX_WIDGET_STATES];
    MfToast _toasts[MF_UI_MAX_TOASTS];

    float _dt;
    NSPoint _mouse;
    BOOL _mouseDown;
    BOOL _mouseJustPressed;
    BOOL _mouseJustReleased;
    BOOL _dragConsumedRelease;
    uint64_t _activeDragId;
    uint64_t _focusedInputId;
    NSEvent *_lastKeyEvent;

    BOOL _needsAnim;
    BOOL _anyHover;
    BOOL _lastCursorHand;

    char _tooltipText[128];
    simd_float4 _tooltipAnchor;
    BOOL _hasTooltip;

    BOOL _overlayStack[8];
    int  _overlayDepth;
    BOOL _overlayActivePrev;
    BOOL _overlayActiveCur;
    MfTheme _baseTheme;
    MfA11yTree _a11y;
}

- (BOOL)needsAnimation { return _needsAnim; }
- (MfA11yTree *)a11yTree { return &_a11y; }

- (void)setTheme:(MfTheme)theme {
    _baseTheme = theme;
    _theme = theme;
}

- (instancetype)initWithMetalContext:(MFMetalContext *)gfx {
    if ((self = [super init])) {
        _gfx = gfx;
        _baseTheme = mf_theme_light(0x0284C7);
        _theme = _baseTheme;
        _soundEnabled = YES;
        _hapticsEnabled = YES;
        _fontScale = 1.0f;
        mf_a11y_init(&_a11y);
        [self syncOsAccessibilityPrefs];
        gfx.view.a11yTree = &_a11y;
    }
    return self;
}

- (BOOL)hitTestRect:(simd_float4)r {
    if (_overlayActivePrev && !_overlayMode) return NO;
    return ptInRect(_mouse, r);
}

- (BOOL)clickReleased {
    return _mouseJustReleased && !_dragConsumedRelease;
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
    MfA11yNode n;
    memset(&n, 0, sizeof(n));
    n.id = wid;
    n.role = role;
    n.x = r.x; n.y = r.y; n.w = r.z; n.h = r.w;
    if (lbl) snprintf(n.label, sizeof(n.label), "%s", lbl);
    if (vtxt) snprintf(n.value_text, sizeof(n.value_text), "%s", vtxt);
    n.numeric_value = num;
    n.min_value = minV;
    n.max_value = maxV;
    n.focusable = (role != MF_A11Y_STATIC_TEXT && role != MF_A11Y_GROUP && role != MF_A11Y_PROGRESS);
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
    return basePt * sc;
}

- (float)borderW:(float)baseW {
    return _highContrast ? fmaxf(1.5f, baseW * 1.5f) : baseW;
}

- (MfWidgetAnimState *)stateForId:(const char *)str initVal:(float)initVal {
    const char *s = str ? str : "";
    uint64_t h = mf_fnv1a(s, strlen(s), 0);
    int empty = -1;
    for (int i = 0; i < MF_UI_MAX_WIDGET_STATES; i++) {
        if (_states[i].used && _states[i].id == h) return &_states[i];
        if (!_states[i].used && empty < 0) empty = i;
    }
    int slot = empty >= 0 ? empty : 0;
    _states[slot] = (MfWidgetAnimState){ .id = h, .value = initVal, .vel = 0.0f, .hover_t = 0.0f, .press_t = 0.0f, .used = true };
    return &_states[slot];
}

- (void)beginFrameWithDt:(float)dt {
    _dt = dt > 0.0f ? (dt < 0.1f ? dt : 0.1f) : (1.0f / 60.0f);
    _needsAnim = NO;
    _anyHover = NO;
    _hasTooltip = NO;
    _overlayMode = NO;
    _overlayDepth = 0;
    _overlayActivePrev = _overlayActiveCur;
    _overlayActiveCur = NO;
    mf_a11y_begin_frame(&_a11y);
    _a11y.prefs.reduced_motion = _reducedMotion ? true : false;
    _a11y.prefs.high_contrast  = _highContrast ? true : false;
    _a11y.prefs.font_scale     = _fontScale;

    /* Start from base theme each frame so disabling highContrast restores original colors */
    _theme = _baseTheme;
    if (_highContrast) {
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
    [self drawToasts];
    [self drawActiveTooltip];

    if (_gfx.view.window && _anyHover != _lastCursorHand) {
        _lastCursorHand = _anyHover;
        if (_anyHover) [[NSCursor pointingHandCursor] set];
        else [[NSCursor arrowCursor] set];
    }

    _mouseJustPressed = NO;
    _mouseJustReleased = NO;
    _dragConsumedRelease = NO;
    _lastKeyEvent = nil;
}

- (void)onMouseDownAt:(NSPoint)pt {
    _mouse = pt;
    _mouseDown = YES;
    _mouseJustPressed = YES;
    _a11y.keyboard_nav_active = false;
}

- (void)onMouseDraggedAt:(NSPoint)pt {
    _mouse = pt;
}

- (void)onMouseUpAt:(NSPoint)pt {
    _mouse = pt;
    _mouseDown = NO;
    _mouseJustReleased = YES;
    _dragConsumedRelease = (_activeDragId != 0);
    _activeDragId = 0;
}

- (void)onMouseMovedAt:(NSPoint)pt {
    _mouse = pt;
}

- (void)onKeyDown:(NSEvent *)event {
    _lastKeyEvent = event;
    uint16_t kc = event.keyCode;
    NSEventModifierFlags mods = event.modifierFlags;
    if (kc == 48) { /* Tab / Shift+Tab keyboard accessibility traversal */
        _focusedInputId = 0;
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
    BOOL hov = [self hitTestRect:r];
    if (hov) _anyHover = YES;
    BOOL pressed = hov && _mouseDown;
    BOOL kbdAct  = mf_a11y_consume_activation(&_a11y, st->id);
    BOOL clicked = (hov && [self clickReleased]) || kbdAct;

    float prevH = st->hover_t, prevP = st->press_t;
    if (_reducedMotion) {
        st->hover_t = hov ? 1.0f : 0.0f; st->vel = 0.0f;
        st->press_t = pressed ? 1.0f : 0.0f;
    } else {
        mf_spring_critical_step(&st->hover_t, &st->vel, hov ? 1.0f : 0.0f, 26.0f, _dt);
        st->press_t += ((pressed ? 1.0f : 0.0f) - st->press_t) * fminf(1.0f, _dt * 30.0f);
    }
    if (fabsf(st->hover_t - prevH) > 0.002f || fabsf(st->press_t - prevP) > 0.002f) _needsAnim = YES;

    float shrink = _reducedMotion ? 0.0f : (st->press_t * 1.2f);
    simd_float4 dr = simd_make_float4(r.x + shrink, r.y + shrink, r.z - shrink * 2.0f, r.w - shrink * 2.0f);

    simd_float4 fill = _theme.surface;
    simd_float4 sec  = fill;
    simd_float4 bord = _theme.border;
    simd_float4 txt  = _theme.text_primary;
    MfMaterialMode mode = MF_MAT_FLAT;
    float rad = (var == MF_BTN_PILL) ? dr.w * 0.5f : 8.0f;

    if (var == MF_BTN_PRIMARY) {
        simd_float4 hoverAcc = simd_make_float4(fminf(1.0f, _theme.accent.x * 1.12f),
                                                fminf(1.0f, _theme.accent.y * 1.12f),
                                                fminf(1.0f, _theme.accent.z * 1.12f), 1.0f);
        fill = lerp4(_theme.accent, hoverAcc, st->hover_t);
        sec  = simd_make_float4(fill.x * 0.86f, fill.y * 0.86f, fill.z * 0.86f, 1.0f);
        bord = simd_make_float4(1, 1, 1, _highContrast ? 0.45f : 0.14f);
        txt  = mf_rgba(0xFFFFFF, 1.0f);
        mode = MF_MAT_GRADIENT_V;
    } else if (var == MF_BTN_DANGER) {
        fill = lerp4(_theme.danger, mf_rgba(0xDC2626, 1.0f), st->hover_t);
        sec  = fill;
        bord = simd_make_float4(0);
        txt  = mf_rgba(0xFFFFFF, 1.0f);
    } else if (var == MF_BTN_GHOST) {
        fill = simd_make_float4(_theme.pill.x, _theme.pill.y, _theme.pill.z, st->hover_t * 0.9f);
        bord = simd_make_float4(0);
    } else {
        fill = lerp4(_theme.surface, _theme.pill, st->hover_t);
        bord = lerp4(_theme.border, _theme.accent, st->hover_t * 0.65f);
    }

    MfRectStyle rs = { .fill = fill, .secondary = sec, .border = bord,
                       .radius = rad, .border_width = (var == MF_BTN_GHOST ? 0.0f : [self borderW:1.0f]),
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
    BOOL hov = [self hitTestRect:r];
    if (hov) _anyHover = YES;

    BOOL changed = NO;
    if (((hov && [self clickReleased]) || mf_a11y_consume_activation(&_a11y, st->id)) && val) {
        *val = !(*val);
        cur = *val;
        changed = YES;
        if (_soundEnabled) mf_audio_play(cur ? MF_SFX_TOGGLE_ON : MF_SFX_TOGGLE_OFF, 1.0f, 0.0f);
        if (_hapticsEnabled) mf_haptic_perform(MF_HAPTIC_ALIGNMENT);
    }

    float prev = st->value;
    if (_reducedMotion) { st->value = cur ? 1.0f : 0.0f; st->vel = 0.0f; }
    else mf_spring_critical_step(&st->value, &st->vel, cur ? 1.0f : 0.0f, 28.0f, _dt);
    if (fabsf(st->value - prev) > 0.001f || fabsf(st->vel) > 0.01f) _needsAnim = YES;
    float t = fmaxf(0.0f, fminf(1.0f, st->value));

    if (label && *label) {
        [_gfx drawText:label x:r.x y:(r.y + r.w * 0.5f) align:MF_ALIGN_LEFT
                  font:MF_FONT_SANS size:[self scaledFont:12.5f] bold:NO color:_theme.text_primary alpha:1.0f
                  clip:mf_no_clip() overlay:_overlayMode];
    }

    float swW = 42.0f, swH = 24.0f;
    float sx = r.x + r.z - swW;
    float sy = r.y + (r.w - swH) * 0.5f;
    simd_float4 trackCol = lerp4(_theme.pill, _theme.accent, t);
    simd_float4 trackBord = lerp4(_theme.border, _theme.accent, t);
    [_gfx drawRoundedRect:simd_make_float4(sx, sy, swW, swH) fill:trackCol border:trackBord
                   radius:12.0f borderWidth:[self borderW:1.0f] clip:mf_no_clip() overlay:_overlayMode];

    float knobR = 18.0f;
    float kx = sx + 3.0f + t * (swW - knobR - 6.0f);
    float ky = sy + 3.0f;
    [_gfx drawElevatedCard:simd_make_float4(kx, ky, knobR, knobR) fill:mf_rgba(0xFFFFFF, 1.0f)
                    border:simd_make_float4(0, 0, 0, 0.08f) radius:9.0f elevation:3.0f
                      dark:_theme.dark clip:mf_no_clip() overlay:_overlayMode];
    [self drawFocusRingForId:st->id rect:simd_make_float4(sx, sy, swW, swH) radius:12.0f];
    return changed;
}

/* =========================================================================
 * 3. Continuous Spring Slider (Mouse Drag + Arrow Key Step + VoiceOver)
 * ========================================================================= */
- (BOOL)slider:(const char *)label id:(const char *)wid rect:(simd_float4)r
         value:(float *)val min:(float)minV max:(float)maxV format:(const char *)fmt {
    if (!val || maxV <= minV) return NO;
    const char *safeWid = wid ? wid : "";
    uint64_t h = mf_fnv1a(safeWid, strlen(safeWid), 0);
    MfWidgetAnimState *st = [self stateForId:safeWid initVal:(*val - minV) / (maxV - minV)];

    float trackY = r.y + r.w - 11.0f;
    simd_float4 hitRect = simd_make_float4(r.x - 4.0f, trackY - 12.0f, r.z + 8.0f, 24.0f);
    BOOL hov = [self hitTestRect:hitRect];
    if (hov || _activeDragId == h) _anyHover = YES;

    BOOL changed = NO;
    if (hov && _mouseJustPressed) _activeDragId = h;
    if (_activeDragId == h && _mouseDown) {
        float norm = ((float)_mouse.x - r.x) / fmaxf(1.0f, r.z);
        if (norm < 0.0f) norm = 0.0f;
        if (norm > 1.0f) norm = 1.0f;
        float nv = minV + norm * (maxV - minV);
        if (fabsf(nv - *val) > 1e-4f) { *val = nv; changed = YES; }
    }
    int32_t kstep = mf_a11y_consume_step(&_a11y, h);
    if (kstep != 0) {
        float nv = fmaxf(minV, fminf(maxV, *val + (maxV - minV) * 0.05f * (float)kstep));
        if (fabsf(nv - *val) > 1e-4f) {
            *val = nv; changed = YES;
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
    float norm = fmaxf(0.0f, fminf(1.0f, st->value));

    if (label && *label) {
        [_gfx drawText:label x:r.x y:(r.y + 8.0f) align:MF_ALIGN_LEFT
                  font:MF_FONT_SANS size:[self scaledFont:12.0f] bold:NO color:_theme.text_muted alpha:1.0f
                  clip:mf_no_clip() overlay:_overlayMode];
    }
    [_gfx drawText:vbuf x:(r.x + r.z) y:(r.y + 8.0f) align:MF_ALIGN_RIGHT
              font:MF_FONT_MONO size:[self scaledFont:11.5f] bold:YES color:_theme.text_primary alpha:1.0f
              clip:mf_no_clip() overlay:_overlayMode];

    /* Track + Active Fill */
    [_gfx drawRoundedRect:simd_make_float4(r.x, trackY - 3.0f, r.z, 6.0f) fill:_theme.pill border:_theme.border
                   radius:3.0f borderWidth:[self borderW:0.5f] clip:mf_no_clip() overlay:_overlayMode];
    float fillW = fmaxf(6.0f, r.z * norm);
    [_gfx drawRoundedRect:simd_make_float4(r.x, trackY - 3.0f, fillW, 6.0f) fill:_theme.accent border:simd_make_float4(0)
                   radius:3.0f borderWidth:0.0f clip:mf_no_clip() overlay:_overlayMode];

    /* Thumb */
    float thumbD = (_activeDragId == h) ? 18.0f : (hov ? 16.5f : 15.0f);
    float tx = r.x + r.z * norm - thumbD * 0.5f;
    float ty = trackY - thumbD * 0.5f;
    [_gfx drawElevatedCard:simd_make_float4(tx, ty, thumbD, thumbD) fill:mf_rgba(0xFFFFFF, 1.0f)
                    border:_theme.accent radius:(thumbD * 0.5f) elevation:4.0f
                      dark:_theme.dark clip:mf_no_clip() overlay:_overlayMode];
    [self drawFocusRingForId:h rect:simd_make_float4(r.x, trackY - 9.0f, r.z, 18.0f) radius:9.0f];
    return changed;
}

/* =========================================================================
 * 4. Segmented Control (Spring Pill + Arrow Key Step + VoiceOver)
 * ========================================================================= */
- (BOOL)segmentedControl:(const char *)wid rect:(simd_float4)r
                  labels:(const char *const *)labels count:(int)count selected:(int *)selected {
    if (!labels || count <= 0 || !selected) return NO;
    int sel = *selected;
    if (sel < 0) sel = 0;
    if (sel >= count) sel = count - 1;

    MfWidgetAnimState *st = [self stateForId:wid initVal:(float)sel];
    [self registerA11yId:st->id role:MF_A11Y_TAB rect:r label:labels[sel] valueText:labels[sel]
                     num:(float)sel min:0 max:(float)(count - 1) checked:NO selected:YES];
    float segW = (r.z - 6.0f) / (float)count;

    BOOL changed = NO;
    for (int i = 0; i < count; i++) {
        simd_float4 sr = simd_make_float4(r.x + 3.0f + segW * (float)i, r.y + 3.0f, segW, r.w - 6.0f);
        if ([self hitTestRect:sr]) {
            _anyHover = YES;
            if ([self clickReleased] && i != sel) {
                *selected = i; sel = i; changed = YES;
            }
        }
    }
    int32_t kstep = mf_a11y_consume_step(&_a11y, st->id);
    if (kstep != 0) {
        int ns = (sel + kstep + count) % count;
        if (ns != sel) { *selected = ns; sel = ns; changed = YES; }
    }
    if (changed) {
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
        [_gfx drawText:labels[i] x:cx y:(r.y + r.w * 0.5f) align:MF_ALIGN_CENTER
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
    BOOL hov = [self hitTestRect:r];
    if (hov) _anyHover = YES;

    BOOL toggled = NO;
    if (((hov && [self clickReleased]) || mf_a11y_consume_activation(&_a11y, st->id)) && expanded) {
        *expanded = !(*expanded);
        exp = *expanded;
        toggled = YES;
        if (_soundEnabled) mf_audio_play(MF_SFX_UI_TICK, exp ? 1.15f : 0.92f, 0.0f);
    }

    float prev = st->value;
    if (_reducedMotion) { st->value = exp ? 1.0f : 0.0f; st->vel = 0.0f; }
    else mf_spring_critical_step(&st->value, &st->vel, exp ? 1.0f : 0.0f, 24.0f, _dt);
    if (fabsf(st->value - prev) > 0.001f || fabsf(st->vel) > 0.01f) _needsAnim = YES;
    if (outProgress01) *outProgress01 = fmaxf(0.0f, fminf(1.0f, st->value));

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

    if (((hov && [self clickReleased]) || mf_a11y_consume_activation(&_a11y, h)) && view && items.count > 0) {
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
        _mouseDown = NO;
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
        st->text[st->length] = '\0';
    }
    BOOL hov = [self hitTestRect:r];
    if (hov) _anyHover = YES;

    if (_mouseJustPressed && (!_overlayActivePrev || _overlayMode)) {
        if (hov) { _focusedInputId = h; st->blink_t = 0.0f; }
        else if (_focusedInputId == h) { _focusedInputId = 0; }
    }
    if (mf_a11y_consume_activation(&_a11y, h)) {
        _focusedInputId = h; st->blink_t = 0.0f;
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
        } else if (kc == 53 || kc == 36) { /* Escape / Return */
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
                    }
                }
            }
        }
        st->blink_t = 0.0f;
    }

    float fontSz = [self scaledFont:12.5f];
    [_gfx drawRoundedRect:r fill:_theme.surface
                   border:(st->focused ? _theme.accent : (hov ? _theme.text_muted : _theme.border))
                   radius:8.0f borderWidth:[self borderW:(st->focused ? 1.5f : 1.0f)] clip:mf_no_clip() overlay:_overlayMode];

    const char *disp = st->length > 0 ? st->text : (placeholder ? placeholder : "");
    simd_float4 tcol = st->length > 0 ? _theme.text_primary : _theme.text_muted;
    [_gfx drawText:disp x:(r.x + 10.0f) y:(r.y + r.w * 0.5f) align:MF_ALIGN_LEFT
              font:MF_FONT_SANS size:fontSz bold:NO color:tcol alpha:1.0f
              clip:simd_make_float4(r.x + 6.0f, r.y, r.z - 12.0f, r.w) overlay:_overlayMode];

    if (st->focused) {
        st->blink_t += _dt;
        float tw = st->length > 0 ? [_gfx measureTextWidth:st->text font:MF_FONT_SANS size:fontSz bold:NO] : 0.0f;
        if (_reducedMotion) {
            st->caret_x.x = tw; st->caret_x.v = 0.0f;
        } else {
            mf_spring_step(&st->caret_x, tw, mf_spring_stiff(), _dt);
        }
        float blink = (sinf(st->blink_t * 6.0f) > -0.25f) ? 1.0f : 0.15f;
        float cx = fminf(r.x + r.z - 10.0f, r.x + 11.0f + st->caret_x.x);
        [_gfx drawRoundedRect:simd_make_float4(cx, r.y + 6.0f, 2.0f, r.w - 12.0f)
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
    float tw = [_gfx measureTextWidth:label font:MF_FONT_SANS size:10.5f bold:YES];
    float bw = tw + 16.0f, bh = 20.0f;
    simd_float4 base = mf_rgba(hex, 1.0f);
    simd_float4 bg = simd_make_float4(base.x, base.y, base.z, _theme.dark ? 0.22f : 0.14f);
    simd_float4 bd = simd_make_float4(base.x, base.y, base.z, 0.45f);
    [_gfx drawRoundedRect:simd_make_float4(x, y, bw, bh) fill:bg border:bd
                   radius:10.0f borderWidth:1.0f clip:mf_no_clip() overlay:_overlayMode];
    [_gfx drawText:label x:(x + bw * 0.5f) y:(y + bh * 0.5f) align:MF_ALIGN_CENTER
              font:MF_FONT_SANS size:10.5f bold:YES color:base alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];
}

- (void)progressBar:(simd_float4)r progress:(float)p01 shimmer:(BOOL)shimmer color:(simd_float4)col {
    p01 = fmaxf(0.0f, fminf(1.0f, p01));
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
    p01 = fmaxf(0.0f, fminf(1.0f, p01));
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
    float vmin = vals[0], vmax = vals[0];
    for (int i = 1; i < count; i++) {
        if (vals[i] < vmin) vmin = vals[i];
        if (vals[i] > vmax) vmax = vals[i];
    }
    float span = fmaxf(1e-3f, vmax - vmin);
    float stepX = r.z / (float)(count - 1);

    /* Subtle horizontal guide lines */
    for (int g = 0; g < 3; g++) {
        float gy = r.y + r.w * ((float)g / 2.0f);
        [_gfx drawLineFrom:simd_make_float2(r.x, gy) to:simd_make_float2(r.x + r.z, gy)
                     color:simd_make_float4(_theme.border.x, _theme.border.y, _theme.border.z, 0.55f)
                 thickness:1.0f dashed:4.0f flowSpeed:0.0f overlay:_overlayMode];
    }

    simd_float2 prev = simd_make_float2(r.x, r.y + r.w - ((vals[0] - vmin) / span) * r.w);
    for (int i = 1; i < count; i++) {
        float nx = r.x + stepX * (float)i;
        float ny = r.y + r.w - ((vals[i] - vmin) / span) * r.w;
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
    float vmax = 1e-3f;
    for (int i = 0; i < count; i++) if (vals[i] > vmax) vmax = vals[i];
    float chartH = fmaxf(4.0f, labels ? (r.w - 20.0f) : r.w);
    float gap = 8.0f;
    float bw = fmaxf(6.0f, (r.z - gap * (float)(count - 1)) / (float)count);

    for (int i = 0; i < count; i++) {
        float bx = r.x + (float)i * (bw + gap);
        float bh = fmaxf(4.0f, (vals[i] / vmax) * chartH);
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
 * 9. Card, Tooltip, Toast Queue, Slide-Over Drawer & Modal Dialog
 * ========================================================================= */
- (void)card:(simd_float4)r title:(const char *)title elevation:(float)elev {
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
        snprintf(_tooltipText, sizeof(_tooltipText), "%s", text);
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
    snprintf(t->message, sizeof(t->message), "%s", message);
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
    if (_reducedMotion) { st->value = isOpen ? 1.0f : 0.0f; st->vel = 0.0f; }
    else mf_spring_critical_step(&st->value, &st->vel, isOpen ? 1.0f : 0.0f, 24.0f, _dt);
    if (fabsf(st->value - prev) > 0.001f || fabsf(st->vel) > 0.01f) _needsAnim = YES;
    float a = fmaxf(0.0f, fminf(1.0f, st->value));
    if (a < 0.01f) return -9999.0f;

    [self pushOverlayMode];
    float vpW = _gfx.viewportWidth, vpH = _gfx.viewportHeight;
    /* Dimmed backdrop */
    [_gfx drawRoundedRect:simd_make_float4(0, 0, vpW, vpH)
                     fill:simd_make_float4(0.01f, 0.02f, 0.06f, 0.44f * a)
                   border:simd_make_float4(0) radius:0.0f borderWidth:0.0f clip:mf_no_clip() overlay:YES];
    float dx = fromRight ? (vpW - width * a) : ((a - 1.0f) * width);
    simd_float4 dr = simd_make_float4(dx, 0, width, vpH);
    if (isOpen && _mouseJustPressed && !ptInRect(_mouse, dr) && open) {
        *open = NO;
        _mouseJustPressed = NO;
    }
    MfRectStyle ds = { .fill = _theme.surface_elevated, .secondary = _theme.surface,
                       .border = _theme.border, .radius = 0.0f, .border_width = 1.0f,
                       .softness = 0.8f, .mode = MF_MAT_GLASS, .extra = simd_make_float4(0) };
    [_gfx drawRect:dr style:ds clip:mf_no_clip() overlay:YES];
    return dx;
}

- (void)endDrawer {
    [self popOverlayMode];
}

- (BOOL)beginModal:(const char *)wid open:(BOOL *)open size:(simd_float2)sz title:(const char *)title
          outRect:(simd_float4 *)outRect {
    BOOL isOpen = open ? *open : NO;
    MfWidgetAnimState *st = [self stateForId:wid initVal:(isOpen ? 1.0f : 0.0f)];
    float prev = st->value;
    if (_reducedMotion) { st->value = isOpen ? 1.0f : 0.0f; st->vel = 0.0f; }
    else mf_spring_critical_step(&st->value, &st->vel, isOpen ? 1.0f : 0.0f, 28.0f, _dt);
    if (fabsf(st->value - prev) > 0.001f || fabsf(st->vel) > 0.01f) _needsAnim = YES;
    float a = fmaxf(0.0f, fminf(1.0f, st->value));
    if (a < 0.02f) return NO;

    [self pushOverlayMode];
    float vpW = _gfx.viewportWidth, vpH = _gfx.viewportHeight;
    [_gfx drawRoundedRect:simd_make_float4(0, 0, vpW, vpH)
                     fill:simd_make_float4(0.01f, 0.02f, 0.06f, 0.52f * a)
                   border:simd_make_float4(0) radius:0.0f borderWidth:0.0f clip:mf_no_clip() overlay:YES];

    float sc = 0.92f + 0.08f * a;
    float mw = sz.x * sc, mh = sz.y * sc;
    simd_float4 mr = simd_make_float4((vpW - mw) * 0.5f, (vpH - mh) * 0.5f, mw, mh);
    if (isOpen && _mouseJustPressed && !ptInRect(_mouse, mr) && open) {
        *open = NO;
        _mouseJustPressed = NO;
    }
    [_gfx drawElevatedCard:mr fill:_theme.surface_elevated border:_theme.border
                    radius:14.0f elevation:16.0f dark:_theme.dark clip:mf_no_clip() overlay:YES];
    if (title && *title) {
        [_gfx drawText:title x:(mr.x + 20.0f) y:(mr.y + 24.0f) align:MF_ALIGN_LEFT
                  font:MF_FONT_SANS size:15.0f bold:YES color:_theme.text_primary alpha:a
                  clip:mf_no_clip() overlay:YES];
    }
    if (outRect) *outRect = mr;
    return YES;
}

- (void)endModal {
    [self popOverlayMode];
}

@end
