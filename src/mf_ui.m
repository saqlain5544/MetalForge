#import "mf_ui.h"
#import "mf_math.h"
#import "mf_utf8.h"
#import "mf_audio.h"
#include <ctype.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

#define MF_UI_WIDGET_HASH_MASK (MF_UI_WIDGET_HASH_SIZE - 1u)
#define MF_UI_HASH_EMPTY       ((int16_t)-1)
#define MF_CMD_MAX_MATCHES     128

static inline float mf_ui_clamp01(float v) {
    return v < 0.0f ? 0.0f : (v > 1.0f ? 1.0f : v);
}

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
} MfActiveScrollFrame;

/* Internal delegate helper for native NSMenu dropdowns */
@interface MFDropdownTarget : NSObject
@property (nonatomic, assign) int chosenIndex;
- (void)picked:(NSMenuItem *)item;
@end

@implementation MFDropdownTarget
- (void)picked:(NSMenuItem *)item { _chosenIndex = (int)item.tag; }
@end

@implementation MFUICtx {
    /* O(1) FNV-1a Open-Addressing Hash-Indexed Widget State Table (512 slots / 1024 buckets) */
    MfWidgetAnimState    _states[MF_UI_MAX_WIDGET_STATES];
    uint32_t             _stateLastFrame[MF_UI_MAX_WIDGET_STATES];
    int16_t              _stateHash[MF_UI_WIDGET_HASH_SIZE];
    int                  _stateCount;
    uint32_t             _uiFrameCounter;

    /* Internal scroll-view pool for callers passing state:NULL */
    MfInternalScrollSlot _scrollPool[MF_UI_MAX_SCROLL_STATES];
    MfActiveScrollFrame  _scrollStack[MF_MAX_CLIP_STACK];
    int                  _scrollDepth;
    float                _scrollThumbGrabOffset;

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

    float _scrollDeltaX;
    float _scrollDeltaY;
    BOOL  _hasScrollEvent;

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
    MfTheme _baseTheme;
    MfA11yTree _a11y;
}

- (BOOL)needsAnimation { return _needsAnim; }
- (MfA11yTree *)a11yTree { return &_a11y; }
- (float)scrollDeltaX { return _scrollDeltaX; }
- (float)scrollDeltaY { return _scrollDeltaY; }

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
        _stateCount = 0;
        _uiFrameCounter = 0;
        _scrollDepth = 0;
        _desiredCursor = MF_CURSOR_ARROW;
        _lastCursor = MF_CURSOR_ARROW;
        for (uint32_t i = 0; i < MF_UI_WIDGET_HASH_SIZE; i++) {
            _stateHash[i] = MF_UI_HASH_EMPTY;
        }
        mf_a11y_init(&_a11y);
        [self syncOsAccessibilityPrefs];
        gfx.view.a11yTree = &_a11y;
    }
    return self;
}

- (BOOL)hitTestRect:(simd_float4)r {
    if (_overlayActivePrev && !_overlayMode) return NO;
    if (_scrollDepth > 0) {
        simd_float4 clip = _scrollStack[_scrollDepth - 1].clipViewport;
        if (!ptInRect(_mouse, clip)) return NO;
    }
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
    /* Safety unwind if caller forgot endScrollArea */
    while (_scrollDepth > 0) {
        _scrollDepth--;
        [_gfx popClipRect];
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
    _dragConsumedRelease = NO;
    _scrollDeltaX = 0.0f;
    _scrollDeltaY = 0.0f;
    _hasScrollEvent = NO;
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

- (void)onScrollDeltaY:(CGFloat)deltaY at:(NSPoint)pt {
    [self onScrollDeltaX:0.0 deltaY:deltaY at:pt];
}

- (void)onScrollDeltaX:(CGFloat)deltaX deltaY:(CGFloat)deltaY at:(NSPoint)pt {
    _mouse = pt;
    _scrollDeltaX += (float)deltaX;
    _scrollDeltaY += (float)deltaY;
    _hasScrollEvent = YES;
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
        fill = mf_ui_color_mix(_theme.accent, hoverAcc, st->hover_t);
        sec  = simd_make_float4(fill.x * 0.86f, fill.y * 0.86f, fill.z * 0.86f, 1.0f);
        bord = simd_make_float4(1, 1, 1, _highContrast ? 0.45f : 0.14f);
        txt  = mf_rgba(0xFFFFFF, 1.0f);
        mode = MF_MAT_GRADIENT_V;
    } else if (var == MF_BTN_DANGER) {
        fill = mf_ui_color_mix(_theme.danger, mf_rgba(0xDC2626, 1.0f), st->hover_t);
        sec  = fill;
        bord = simd_make_float4(0);
        txt  = mf_rgba(0xFFFFFF, 1.0f);
    } else if (var == MF_BTN_GHOST) {
        fill = simd_make_float4(_theme.pill.x, _theme.pill.y, _theme.pill.z, st->hover_t * 0.9f);
        bord = simd_make_float4(0);
    } else {
        fill = mf_ui_color_mix(_theme.surface, _theme.pill, st->hover_t);
        bord = mf_ui_color_mix(_theme.border, _theme.accent, st->hover_t * 0.65f);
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
    simd_float4 trackBord = mf_ui_color_mix(_theme.border, _theme.accent, t);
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
    MfWidgetAnimState *st = [self stateForHash:h initVal:(*val - minV) / (maxV - minV)];

    float trackY = r.y + r.w - 11.0f;
    simd_float4 hitRect = simd_make_float4(r.x - 4.0f, trackY - 12.0f, r.z + 8.0f, 24.0f);
    BOOL hov = [self hitTestRect:hitRect];
    if (hov || _activeDragId == h) _anyHover = YES;

    BOOL changed = NO;
    if (hov && _mouseJustPressed) _activeDragId = h;
    if (_activeDragId == h && _mouseDown) {
        float norm = mf_ui_clamp01(((float)_mouse.x - r.x) / fmaxf(1.0f, r.z));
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
    if (hov) {
        _anyHover = YES;
        if (_desiredCursor == MF_CURSOR_ARROW) _desiredCursor = MF_CURSOR_IBEAM;
    }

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

    /* Soft elevation shadow + Frosted Glass panel */
    MfRectStyle sh = {
        .fill = simd_make_float4(0.01f, 0.02f, 0.06f, _theme.dark ? 0.48f : 0.20f),
        .secondary = simd_make_float4(0), .border = simd_make_float4(0),
        .radius = 12.0f, .border_width = 0.0f, .softness = 1.0f,
        .mode = MF_MAT_SHADOW, .extra = simd_make_float4(12.0f, 0, 0, 0)
    };
    [_gfx drawRect:simd_make_float4(r.x, r.y + 4.0f, r.z, r.w) style:sh clip:mf_no_clip() overlay:_overlayMode];

    simd_float4 glassFill = _theme.dark
        ? mf_rgba(0x0B1220, _highContrast ? 0.96f : 0.86f)
        : mf_rgba(0xFFFFFF, _highContrast ? 0.98f : 0.88f);
    simd_float4 glassBord = _highContrast
        ? _theme.border
        : (_theme.dark ? simd_make_float4(1, 1, 1, 0.14f) : simd_make_float4(0.06f, 0.09f, 0.16f, 0.12f));
    MfRectStyle gs = {
        .fill = glassFill, .secondary = glassFill, .border = glassBord,
        .radius = 12.0f, .border_width = [self borderW:1.0f], .softness = 0.85f,
        .mode = MF_SDF_FROSTED_GLASS, .extra = simd_make_float4(0)
    };
    [_gfx drawRect:r style:gs clip:mf_no_clip() overlay:_overlayMode];

    [_gfx pushClipRect:r];

    float pad = 12.0f;
    float xL = r.x + pad;
    float xR = r.x + r.z - pad;
    float y  = r.y + 16.0f;

    /* FPS health color */
    simd_float4 fpsCol = (ps.fps >= 95.0f || ps.avg_ms <= 9.0f) ? _theme.success
                       : ((ps.fps >= 55.0f || ps.avg_ms <= 17.0f) ? _theme.warning : _theme.danger);

    /* Header: status LED + label + live FPS */
    [_gfx drawRoundedRect:simd_make_float4(xL, y - 4.0f, 7.0f, 7.0f)
                     fill:fpsCol border:simd_make_float4(0) radius:3.5f borderWidth:0.0f
                     clip:mf_no_clip() overlay:_overlayMode];
    [_gfx drawText:"METALFORGE PROFILER" x:(xL + 12.0f) y:y align:MF_ALIGN_LEFT
              font:MF_FONT_MONO size:[self scaledFont:10.0f] bold:YES color:_theme.text_muted
             alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];

    char fpsBuf[32];
    snprintf(fpsBuf, sizeof(fpsBuf), "%.0f FPS", ps.fps);
    [_gfx drawText:fpsBuf x:xR y:y align:MF_ALIGN_RIGHT
              font:MF_FONT_MONO size:[self scaledFont:12.5f] bold:YES color:fpsCol
             alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];
    y += 18.0f;

    /* Row 2: CPU Encode ms + Apple Silicon GPU ms + 120Hz budget bar */
    char cpuGpuBuf[80];
    snprintf(cpuGpuBuf, sizeof(cpuGpuBuf), "CPU Enc %.2fms · GPU %.2fms",
             st.lastCpuEncodeMs, st.lastGpuMs);
    [_gfx drawText:cpuGpuBuf x:xL y:y align:MF_ALIGN_LEFT
              font:MF_FONT_MONO size:[self scaledFont:10.5f] bold:YES color:_theme.text_primary
             alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];
    y += 11.0f;

    /* 8.33ms (120Hz) stacked budget bar */
    float barW = fmaxf(20.0f, r.z - pad * 2.0f);
    float budgetMs = 8.333f;
    float cpuFrac = mf_ui_clamp01(st.lastCpuEncodeMs / budgetMs);
    float gpuFrac = mf_ui_clamp01(st.lastGpuMs / budgetMs);
    if (cpuFrac + gpuFrac > 1.0f) gpuFrac = fmaxf(0.0f, 1.0f - cpuFrac);

    [_gfx drawRoundedRect:simd_make_float4(xL, y, barW, 5.0f) fill:_theme.pill border:simd_make_float4(0)
                   radius:2.5f borderWidth:0.0f clip:mf_no_clip() overlay:_overlayMode];
    if (cpuFrac > 0.005f) {
        [_gfx drawRoundedRect:simd_make_float4(xL, y, fmaxf(3.0f, barW * cpuFrac), 5.0f)
                         fill:_theme.accent border:simd_make_float4(0) radius:2.5f borderWidth:0.0f
                         clip:mf_no_clip() overlay:_overlayMode];
    }
    if (gpuFrac > 0.005f) {
        float gx = xL + barW * cpuFrac;
        [_gfx drawRoundedRect:simd_make_float4(gx, y, fmaxf(3.0f, barW * gpuFrac), 5.0f)
                         fill:_theme.success border:simd_make_float4(0) radius:2.5f borderWidth:0.0f
                         clip:mf_no_clip() overlay:_overlayMode];
    }
    y += 15.0f;

    /* Row 3: Frame-time percentiles P50 / P95 / P99 */
    if (y + 10.0f <= r.y + r.w) {
        char pctBuf[96];
        snprintf(pctBuf, sizeof(pctBuf), "P50 %.2f · P95 %.2f · P99 %.2f ms",
                 ps.p50_ms, ps.p95_ms, ps.p99_ms);
        [_gfx drawText:pctBuf x:xL y:y align:MF_ALIGN_LEFT
                  font:MF_FONT_MONO size:[self scaledFont:10.0f] bold:NO color:_theme.text_muted
                 alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];
        y += 15.0f;
    }

    /* Row 4: Draw calls, culled primitives & SDF count */
    if (y + 10.0f <= r.y + r.w) {
        char pipeBuf[96];
        uint32_t totalSdf = st.sdfCount + st.overlaySdfCount;
        snprintf(pipeBuf, sizeof(pipeBuf), "Draws %u · Culled %u · SDF %u",
                 st.drawCalls, st.culledCount, totalSdf);
        [_gfx drawText:pipeBuf x:xL y:y align:MF_ALIGN_LEFT
                  font:MF_FONT_MONO size:[self scaledFont:10.0f] bold:NO color:_theme.text_primary
                 alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];
        y += 15.0f;
    }

    /* Row 5: CoreText Cache Hit % & FrameArena Peak */
    if (y + 10.0f <= r.y + r.w) {
        uint64_t lookups = st.textCacheHits + st.textCacheMisses;
        float hitPct = (lookups > 0) ? (100.0f * (float)st.textCacheHits / (float)lookups) : 100.0f;
        char arenaBuf[24];
        mf_ui_format_bytes(st.frameArenaPeak, arenaBuf, sizeof(arenaBuf));
        char cacheBuf[96];
        snprintf(cacheBuf, sizeof(cacheBuf), "Text %.1f%% (%u/%u) · Arena %s",
                 hitPct, st.textCacheUsed, st.textCacheCap, arenaBuf);
        [_gfx drawText:cacheBuf x:xL y:y align:MF_ALIGN_LEFT
                  font:MF_FONT_MONO size:[self scaledFont:10.0f] bold:NO color:_theme.text_muted
                 alpha:1.0f clip:mf_no_clip() overlay:_overlayMode];
        y += 14.0f;
    }

    /* Optional compact frame-time history sparkline when HUD has sufficient height */
    float remH = (r.y + r.w - 8.0f) - y;
    if (remH >= 24.0f && profiler && profiler->count >= 2) {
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
                 thickness:1.0f dashed:3.0f flowSpeed:0.0f overlay:_overlayMode];

        float stepX = gw / (float)(take - 1u);
        simd_float2 prev = simd_make_float2(gx, gy + gh - (hist[0] / vmax) * gh);
        for (uint32_t i = 1; i < take; i++) {
            simd_float2 cur = simd_make_float2(gx + stepX * (float)i, gy + gh - (hist[i] / vmax) * gh);
            [_gfx drawLineFrom:prev to:cur color:_theme.accent thickness:1.6f
                        dashed:0.0f flowSpeed:0.0f overlay:_overlayMode];
            prev = cur;
        }
    }

    [_gfx popClipRect];

    char a11ySummary[96];
    snprintf(a11ySummary, sizeof(a11ySummary), "%.0f FPS, GPU %.2f ms, CPU encode %.2f ms",
             ps.fps, st.lastGpuMs, st.lastCpuEncodeMs);
    uint64_t hudId = mf_fnv1a(&r, sizeof(r), 0x9EF40D11ULL);
    [self registerA11yId:hudId role:MF_A11Y_STATIC_TEXT rect:r label:"Performance Profiler HUD"
               valueText:a11ySummary num:ps.fps min:0.0f max:240.0f checked:NO selected:NO];
}

/* =========================================================================
 * 11. Hardware-Clipped Scroll Area (MfScrollView + Metal Scissor + Scrollbars)
 * ========================================================================= */
- (MfScrollAreaInfo)beginScrollArea:(const char *)wid
                               rect:(simd_float4)viewport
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

    BOOL hov = [self hitTestRect:viewport];

    /* Vertical overlay scrollbar geometry & thumb dragging */
    uint64_t dragVId = h ^ 0x5C8011BA5ULL;
    uint64_t dragHId = h ^ 0x5C8011BA6ULL;
    BOOL draggingV = (_activeDragId == dragVId && _mouseDown);
    BOOL draggingH = (_activeDragId == dragHId && _mouseDown);

    simd_float4 sbHitV = simd_make_float4(viewport.x + vw - 16.0f, viewport.y, 16.0f, vh);
    simd_float4 sbHitH = simd_make_float4(viewport.x, viewport.y + vh - 16.0f, vw - (maxY > 0.5f ? 16.0f : 0.0f), 16.0f);
    BOOL hovBarV = (maxY > 0.5f) && hov && ptInRect(_mouse, sbHitV);
    BOOL hovBarH = (maxX > 0.5f) && hov && ptInRect(_mouse, sbHitH);

    if (maxY > 0.5f) {
        float trackY = viewport.y + 4.0f;
        float trackH = fmaxf(12.0f, vh - 8.0f - (maxX > 0.5f ? 10.0f : 0.0f));
        float thumbH = fminf(trackH, fmaxf(28.0f, trackH * (vh / fmaxf(vh, sv->content_h))));
        float availV = fmaxf(1.0f, trackH - thumbH);
        float thumbY = trackY + mf_ui_clamp01(sv->y / maxY) * availV;

        if (hovBarV && _mouseJustPressed) {
            _activeDragId = dragVId;
            draggingV = YES;
            if ((float)_mouse.y >= thumbY && (float)_mouse.y <= thumbY + thumbH) {
                _scrollThumbGrabOffset = (float)_mouse.y - thumbY;
            } else {
                _scrollThumbGrabOffset = thumbH * 0.5f;
            }
            _mouseJustPressed = NO; /* Prevent click-through to content under scrollbar */
        }
        if (draggingV) {
            float norm = mf_ui_clamp01(((float)_mouse.y - _scrollThumbGrabOffset - trackY) / availV);
            sv->y = norm * maxY;
            sv->vy = 0.0f;
            sv->has_target_y = false;
            sv->active = false;
            _needsAnim = YES;
        }
    }

    if (maxX > 0.5f) {
        float trackX = viewport.x + 4.0f;
        float trackW = fmaxf(12.0f, vw - 8.0f - (maxY > 0.5f ? 10.0f : 0.0f));
        float thumbW = fminf(trackW, fmaxf(28.0f, trackW * (vw / fmaxf(vw, sv->content_w))));
        float availH = fmaxf(1.0f, trackW - thumbW);
        float thumbX = trackX + mf_ui_clamp01(sv->x / maxX) * availH;

        if (hovBarH && _mouseJustPressed) {
            _activeDragId = dragHId;
            draggingH = YES;
            if ((float)_mouse.x >= thumbX && (float)_mouse.x <= thumbX + thumbW) {
                _scrollThumbGrabOffset = (float)_mouse.x - thumbX;
            } else {
                _scrollThumbGrabOffset = thumbW * 0.5f;
            }
            _mouseJustPressed = NO;
        }
        if (draggingH) {
            float norm = mf_ui_clamp01(((float)_mouse.x - _scrollThumbGrabOffset - trackX) / availH);
            sv->x = norm * maxX;
            sv->vx = 0.0f;
            sv->has_target_x = false;
            sv->active = false;
            _needsAnim = YES;
        }
    }

    if (hovBarV || hovBarH || draggingV || draggingH) {
        _anyHover = YES;
    }

    /* Consume wheel/trackpad scroll deltas when hovered (respecting overlays via hitTestRect) */
    if (hov && _hasScrollEvent && (_scrollDeltaX != 0.0f || _scrollDeltaY != 0.0f)) {
        float dx = (maxX > 0.5f) ? (-_scrollDeltaX * 1.35f) : 0.0f;
        float dy = (maxY > 0.5f) ? (-_scrollDeltaY * 1.35f) : 0.0f;
        if (dx != 0.0f || dy != 0.0f) {
            float vx = (_reducedMotion || maxX <= 0.5f) ? 0.0f : (-_scrollDeltaX * 14.0f);
            float vy = (_reducedMotion || maxY <= 0.5f) ? 0.0f : (-_scrollDeltaY * 14.0f);
            mf_scroll_view_wheel(sv, dx, dy, vx, vy);
            if (_reducedMotion) {
                sv->x = fmaxf(0.0f, fminf(maxX, sv->x));
                sv->y = fmaxf(0.0f, fminf(maxY, sv->y));
                sv->vx = 0.0f; sv->vy = 0.0f; sv->active = false;
            }
            _scrollDeltaX = 0.0f;
            _scrollDeltaY = 0.0f;
            _hasScrollEvent = NO;
            st->press_t = 1.15f; /* Auto-fade hold timer */
            _needsAnim = YES;
        }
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

    /* Push Metal hardware scissor clip & track active scroll frame */
    simd_float4 effClip = viewport;
    if (_scrollDepth > 0) {
        effClip = mf_ui_rect_intersect(_scrollStack[_scrollDepth - 1].clipViewport, viewport);
    }
    [_gfx pushClipRect:viewport];
    if (_scrollDepth < MF_MAX_CLIP_STACK) {
        _scrollStack[_scrollDepth++] = (MfActiveScrollFrame){
            .viewport     = viewport,
            .clipViewport = effClip,
            .scrollX      = sv->x,
            .scrollY      = sv->y,
            .maxScrollX   = maxX,
            .maxScrollY   = maxY,
            .contentW     = sv->content_w,
            .contentH     = sv->content_h,
            .barAlpha     = mf_ui_clamp01(st->value),
            .barHoverV    = (hovBarV || draggingV) ? st->hover_t : 0.0f,
            .barHoverH    = (hovBarH || draggingH) ? st->hover_t : 0.0f,
            .draggingV    = draggingV ? true : false,
            .draggingH    = draggingH ? true : false
        };
    }

    MfScrollAreaInfo info;
    info.viewport     = (MfRect){ viewport.x, viewport.y, vw, vh };
    info.content_rect = (MfRect){ viewport.x - sv->x, viewport.y - sv->y, sv->content_w, sv->content_h };
    info.scroll_x     = sv->x;
    info.scroll_y     = sv->y;
    info.max_scroll_x = maxX;
    info.max_scroll_y = maxY;
    info.is_hovered   = hov ? true : false;
    info.is_scrolling = (physActive || draggingV || draggingH) ? true : false;
    return info;
}

- (void)endScrollArea {
    if (_scrollDepth <= 0) return;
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

    [_gfx popClipRect];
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
    BOOL hov = [self hitTestRect:rr];
    if (hov) _anyHover = YES;

    BOOL isSel = (selectedIndex != NULL && *selectedIndex == (int32_t)rowIndex);
    BOOL clicked = (hov && [self clickReleased]);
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
            uint64_t rowId = mf_fnv1a(&rowIndex, sizeof(rowIndex), 0x7187A115ULL);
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
    BOOL dragging = (_activeDragId == h && _mouseDown);
    if (hov && _mouseJustPressed) {
        _activeDragId = h;
        dragging = YES;
        if (_hapticsEnabled) mf_haptic_perform(MF_HAPTIC_ALIGNMENT);
    }
    if (dragging && ratio) {
        float total = horizontal ? outer.w : outer.h;
        float avail = fmaxf(1.0f, total - effThick);
        float pos = horizontal
            ? ((float)_mouse.x - outer.x - effThick * 0.5f)
            : ((float)_mouse.y - outer.y - effThick * 0.5f);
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

    /* Scrim click dismissal */
    if (isOpen && _mouseJustPressed && !ptInRect(_mouse, pr) && open) {
        *open = NO;
        _mouseJustPressed = NO;
        if (_focusedInputId == searchHash) _focusedInputId = 0;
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
                } else if (targetY + rowH > state->scroll.y + listH - 8.0f) {
                    mf_scroll_view_scroll_to(&state->scroll, 0.0f, targetY + rowH - (listH - 8.0f), !_reducedMotion);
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
                if (targetY + rowH > state->scroll.y + listH - 8.0f) {
                    mf_scroll_view_scroll_to(&state->scroll, 0.0f, targetY + rowH - (listH - 8.0f), !_reducedMotion);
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

    /* Soft shadow + Frosted Glass shell */
    MfRectStyle sh = {
        .fill = simd_make_float4(0.01f, 0.02f, 0.06f, (_theme.dark ? 0.58f : 0.24f) * a),
        .secondary = simd_make_float4(0), .border = simd_make_float4(0),
        .radius = 14.0f, .border_width = 0.0f, .softness = 1.0f,
        .mode = MF_MAT_SHADOW, .extra = simd_make_float4(22.0f, 0, 0, 0)
    };
    [_gfx drawRect:simd_make_float4(pr.x, pr.y + 8.0f, pr.z, pr.w) style:sh clip:mf_no_clip() overlay:YES];

    simd_float4 glassBg = _theme.dark
        ? mf_rgba(0x0F172A, (_highContrast ? 0.98f : 0.92f) * a)
        : mf_rgba(0xFFFFFF, (_highContrast ? 0.99f : 0.94f) * a);
    simd_float4 glassBd = _highContrast
        ? _theme.accent
        : (_theme.dark ? simd_make_float4(1, 1, 1, 0.16f * a) : simd_make_float4(0.06f, 0.09f, 0.16f, 0.14f * a));
    MfRectStyle gs = {
        .fill = glassBg, .secondary = glassBg, .border = glassBd,
        .radius = 14.0f, .border_width = [self borderW:1.0f], .softness = 0.85f,
        .mode = MF_SDF_FROSTED_GLASS, .extra = simd_make_float4(0)
    };
    [_gfx drawRect:pr style:gs clip:mf_no_clip() overlay:YES];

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
    float effListH = fmaxf(rowH, pr.w - headerH - footerH);
    simd_float4 listRect = simd_make_float4(pr.x + 4.0f, pr.y + headerH + 2.0f, pr.z - 8.0f, effListH - 4.0f);
    char scrollWid[96];
    snprintf(scrollWid, sizeof(scrollWid), "%s#list", safeWid);

    float contentH = (float)(matchCount > 0 ? matchCount : 1) * rowH + 4.0f;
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

            BOOL hov = [self hitTestRect:rowR];
            if (hov) _anyHover = YES;
            BOOL isSel = ((int)r == selIdx);
            if (hov && [self clickReleased]) {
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

            uint64_t rowA11yId = mf_fnv1a(&origIdx, sizeof(origIdx), st->id ^ 0xC0AADULL);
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
    [self popOverlayMode];
}

/* =========================================================================
 * 15. Card, Tooltip, Toast Queue, Slide-Over Drawer & Modal Dialog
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
    float a = mf_ui_clamp01(st->value);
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
    float a = mf_ui_clamp01(st->value);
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
