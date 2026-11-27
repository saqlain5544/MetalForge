#import "mf_dom_metal.h"
#include <math.h>
#include <string.h>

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

static inline BOOL mf_dom_pt_in_rect(NSPoint pt, simd_float4 r) {
    return (r.z > 0.0f && r.w > 0.0f &&
            pt.x >= r.x && pt.x <= r.x + r.z &&
            pt.y >= r.y && pt.y <= r.y + r.w);
}

@implementation MFDomHost {
    __weak MFMetalContext *_gfx;
    MFCssRenderer         *_css;
    MfDom                 *_dom;
    NSMutableDictionary<NSString *, NSNumber *> *_namedImages;
    double                 _lastTime;
    BOOL                   _darkMode;
    simd_float4            _lastRenderRect;
    float                  _lastLayoutUs;
    BOOL                   _pointerCaptured;
}

- (MFMetalContext *)metalContext { return _gfx; }
- (MFCssRenderer *)cssRenderer   { return _css; }
- (MfDom *)dom                   { return _dom; }
- (BOOL)darkMode                 { return _darkMode; }
- (void)setDarkMode:(BOOL)d      { _darkMode = d; }
- (simd_float4)lastRenderRect    { return _lastRenderRect; }
- (float)lastLayoutUs            { return _lastLayoutUs; }

- (instancetype)initWithMetalContext:(MFMetalContext *)ctx {
    if ((self = [super init])) {
        _gfx = ctx;
        _css = [[MFCssRenderer alloc] initWithMetalContext:ctx];
        _dom = mf_dom_create();
        _namedImages = [NSMutableDictionary dictionary];
        _lastTime = 0.0;
        _darkMode = YES;
        _lastRenderRect = simd_make_float4(0, 0, 0, 0);
        _pointerCaptured = NO;
        if (_dom) {
            mf_dom_set_measure_hook(_dom, mf_dom_host_measure_hook, (__bridge void *)_css);
            mf_dom_set_image_resolver(_dom, mf_dom_host_image_resolver, (__bridge void *)self);
        }
    }
    return self;
}

- (void)dealloc {
    if (_dom) {
        mf_dom_destroy(_dom);
        _dom = NULL;
    }
}

- (void)resetDocument {
    if (_dom) {
        mf_dom_clear(_dom);
        _pointerCaptured = NO;
        [_gfx wake];
    }
}

- (void)registerImageId:(uint32_t)imageId forName:(NSString *)name {
    if (!name || name.length == 0 || imageId == 0) return;
    _namedImages[name] = @(imageId);
}

- (NSNumber *)_resolveImageForKey:(NSString *)key {
    NSNumber *n = _namedImages[key];
    if (n) return n;
    if (_gfx && [[NSFileManager defaultManager] fileExistsAtPath:key]) {
        uint32_t loaded = [_gfx loadImageFromFile:key];
        if (loaded != 0) {
            _namedImages[key] = @(loaded);
            return @(loaded);
        }
    }
    return nil;
}

- (uint32_t)loadCSS:(NSString *)css {
    if (!_dom || !css) return 0;
    const char *utf8 = css.UTF8String;
    if (!utf8) return 0;
    uint32_t r = mf_dom_load_css(_dom, utf8, strlen(utf8));
    [_gfx wake];
    return r;
}

- (uint32_t)mountHTML:(NSString *)html {
    if (!_dom || !html) return MF_DOM_INVALID;
    const char *utf8 = html.UTF8String;
    if (!utf8) return MF_DOM_INVALID;
    uint32_t r = mf_dom_mount_html(_dom, MF_DOM_INVALID, utf8, strlen(utf8));
    [_gfx wake];
    return r;
}

static inline MfCssBoxUniforms mf_dom_simple_box(MfCssMat4 wm, simd_float4 rect,
                                                 simd_float4 fill, float radius, float opacity) {
    MfCssBoxUniforms b;
    memset(&b, 0, sizeof(b));
    b.world_matrix.columns[0] = simd_make_float4(wm.m[0],  wm.m[1],  wm.m[2],  wm.m[3]);
    b.world_matrix.columns[1] = simd_make_float4(wm.m[4],  wm.m[5],  wm.m[6],  wm.m[7]);
    b.world_matrix.columns[2] = simd_make_float4(wm.m[8],  wm.m[9],  wm.m[10], wm.m[11]);
    b.world_matrix.columns[3] = simd_make_float4(wm.m[12], wm.m[13], wm.m[14], wm.m[15]);
    b.rect = rect;
    b.radii = simd_make_float4(radius, radius, radius, radius);
    b.bg_color = fill;
    b.shadow_params = simd_make_float4(0.0f, 0.0f, 0.0f, 2.0f);
    b.shadow_offset = simd_make_float4(0.0f, 0.0f, opacity, 2.0f);
    b.filter_matrix = matrix_identity_float4x4;
    return b;
}

- (void)_drawInteractiveWidgetsAtTime:(double)nowSec {
    if (!_dom || !_gfx) return;
    MfCssTree *tree = mf_dom_get_css_tree(_dom);
    if (!tree) return;

    const MfCssPaintItem *items = NULL;
    uint32_t paintCount = mf_css_tree_paint_order(tree, &items);
    if (!items || paintCount == 0) return;

    BOOL inOverlay = NO;
    for (uint32_t pi = 0; pi < paintCount; pi++) {
        uint32_t cid = items[pi].node_id;
        MfCssLayoutResult lr = mf_css_tree_get_layout(tree, cid);
        if (!lr.visible || lr.resolved_opacity <= 0.002f) continue;

        const MfCssStyle *st = mf_css_tree_get_computed_style(tree, cid);
        if (st && st->backdrop_filter.blur_px > 0.01f) inOverlay = YES;

        uint32_t did = mf_dom_dom_node_for_css(_dom, cid);
        if (did == MF_DOM_INVALID) continue;

        MfDomTag tag = mf_dom_get_tag(_dom, did);
        MfRect b = lr.border_box;

        if (tag == MF_TAG_SWITCH) {
            BOOL on = mf_dom_is_checked(_dom, did);
            float pad = 3.0f;
            float d = fmaxf(8.0f, b.h - pad * 2.0f);
            float kx = on ? (b.x + b.w - pad - d) : (b.x + pad);
            float ky = b.y + pad;
            MfCssBoxUniforms knob = mf_dom_simple_box(lr.world_matrix,
                                                     simd_make_float4(kx, ky, d, d),
                                                     simd_make_float4(1, 1, 1, 1),
                                                     d * 0.5f, lr.resolved_opacity);
            [_gfx submitCssBox:&knob blendMode:0 overlay:inOverlay];
        } else if (tag == MF_TAG_CHECKBOX && mf_dom_is_checked(_dom, did)) {
            float inset = fmaxf(4.0f, b.w * 0.25f);
            MfCssBoxUniforms chk = mf_dom_simple_box(lr.world_matrix,
                                                     simd_make_float4(b.x + inset, b.y + inset,
                                                                      b.w - inset * 2.0f, b.h - inset * 2.0f),
                                                     simd_make_float4(1, 1, 1, 0.96f),
                                                     3.0f, lr.resolved_opacity);
            [_gfx submitCssBox:&chk blendMode:0 overlay:inOverlay];
        } else if (tag == MF_TAG_SLIDER) {
            float mn = 0.0f, mx = 1.0f, step = 0.0f;
            mf_dom_get_range(_dom, did, &mn, &mx, &step);
            float val = mf_dom_get_value_f32(_dom, did);
            float t = (mx > mn) ? fmaxf(0.0f, fminf(1.0f, (val - mn) / (mx - mn))) : 0.0f;
            float trackH = 5.0f;
            float trackY = b.y + (b.h - trackH) * 0.5f;
            MfCssBoxUniforms track = mf_dom_simple_box(lr.world_matrix,
                                                       simd_make_float4(b.x, trackY, b.w, trackH),
                                                       simd_make_float4(0.55f, 0.62f, 0.72f, 0.28f),
                                                       trackH * 0.5f, lr.resolved_opacity);
            [_gfx submitCssBox:&track blendMode:0 overlay:inOverlay];

            float fillW = fmaxf(trackH, b.w * t);
            MfCssBoxUniforms fill = mf_dom_simple_box(lr.world_matrix,
                                                      simd_make_float4(b.x, trackY, fillW, trackH),
                                                      simd_make_float4(0.32f, 0.55f, 0.98f, 1.0f),
                                                      trackH * 0.5f, lr.resolved_opacity);
            [_gfx submitCssBox:&fill blendMode:0 overlay:inOverlay];

            float thumbD = 16.0f;
            float tx = b.x + (b.w - thumbD) * t;
            float ty = b.y + (b.h - thumbD) * 0.5f;
            MfCssBoxUniforms thumb = mf_dom_simple_box(lr.world_matrix,
                                                       simd_make_float4(tx, ty, thumbD, thumbD),
                                                       simd_make_float4(1, 1, 1, 1),
                                                       thumbD * 0.5f, lr.resolved_opacity);
            thumb.border_widths = simd_make_float4(1.5f, 1.5f, 1.5f, 1.5f);
            thumb.border_styles = simd_make_float4(1, 1, 1, 1);
            for (int k = 0; k < 4; k++) thumb.border_colors[k] = simd_make_float4(0.25f, 0.45f, 0.92f, 0.9f);
            [_gfx submitCssBox:&thumb blendMode:0 overlay:inOverlay];
        } else if (tag == MF_TAG_PROGRESS) {
            float mn = 0.0f, mx = 1.0f, step = 0.0f;
            mf_dom_get_range(_dom, did, &mn, &mx, &step);
            float val = mf_dom_get_value_f32(_dom, did);
            float t = (mx > mn) ? fmaxf(0.0f, fminf(1.0f, (val - mn) / (mx - mn))) : 0.0f;
            if (t > 0.005f) {
                float rad = fmaxf(lr.resolved_radius[0], b.h * 0.5f);
                MfCssBoxUniforms fill = mf_dom_simple_box(lr.world_matrix,
                                                          simd_make_float4(b.x, b.y, b.w * t, b.h),
                                                          simd_make_float4(0.26f, 0.62f, 0.98f, 1.0f),
                                                          rad, lr.resolved_opacity);
                [_gfx submitCssBox:&fill blendMode:0 overlay:inOverlay];
            }
        } else if ((tag == MF_TAG_INPUT || tag == MF_TAG_TEXTAREA) && mf_dom_focused_node(_dom) == did) {
            double phase = fmod(nowSec, 1.0);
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
                                                           simd_make_float4(cx, cy, 1.75f, ch),
                                                           simd_make_float4(0.35f, 0.62f, 1.0f, 0.95f),
                                                           0.8f, lr.resolved_opacity);
                [_gfx submitCssBox:&caret blendMode:0 overlay:inOverlay];
            }
        }

        if (st && (st->overflow_y == MF_CSS_OVERFLOW_SCROLL || st->overflow_y == MF_CSS_OVERFLOW_AUTO || tag == MF_TAG_SCROLL)) {
            float cw = 0.0f, ch = 0.0f;
            mf_css_tree_get_content_size(tree, cid, &cw, &ch);
            if (ch > lr.content_box.h + 2.0f && lr.content_box.h > 20.0f) {
                float sx = 0.0f, sy = 0.0f;
                mf_dom_get_scroll(_dom, did, &sx, &sy);
                float maxSy = fmaxf(1.0f, ch - lr.content_box.h);
                float ratio = fmaxf(0.12f, fminf(1.0f, lr.content_box.h / ch));
                float thumbH = lr.padding_box.h * ratio;
                float thumbY = lr.padding_box.y + (lr.padding_box.h - thumbH) * fminf(1.0f, sy / maxSy);
                MfCssBoxUniforms sb = mf_dom_simple_box(lr.world_matrix,
                                                        simd_make_float4(lr.padding_box.x + lr.padding_box.w - 7.0f,
                                                                         thumbY + 2.0f, 4.5f, fmaxf(16.0f, thumbH - 4.0f)),
                                                        simd_make_float4(0.75f, 0.80f, 0.90f, 0.42f),
                                                        2.25f, lr.resolved_opacity);
                [_gfx submitCssBox:&sb blendMode:0 overlay:inOverlay];
            }
        }
    }
}

- (BOOL)updateAndRenderInRect:(simd_float4)rect dark:(BOOL)dark dt:(float)dt time:(double)nowSec {
    if (!_dom || !_gfx || rect.z <= 1.0f || rect.w <= 1.0f) return NO;
    _lastTime = nowSec;
    _darkMode = dark;
    _lastRenderRect = rect;

    MfCssEnv env = mf_css_env_default(rect.z, rect.w);
    env.backing_scale = _gfx.backingScale > 0.0f ? _gfx.backingScale : 2.0f;
    env.dark_mode = dark ? true : false;
    mf_dom_set_env(_dom, env);

    double layoutT0 = CACurrentMediaTime();
    BOOL anim = mf_dom_update_and_layout_in_rect(_dom, rect.x, rect.y, rect.z, rect.w, dt) ? YES : NO;
    _lastLayoutUs = (float)((CACurrentMediaTime() - layoutT0) * 1e6);

    BOOL needClip = (rect.x > 0.5f || rect.y > 0.5f ||
                     rect.z < _gfx.viewportWidth - 0.5f || rect.w < _gfx.viewportHeight - 0.5f);
    if (needClip) [_gfx pushClipRect:rect];
    [_css drawSolvedTree:mf_dom_get_css_tree(_dom)];
    [self _drawInteractiveWidgetsAtTime:nowSec];
    if (needClip) [_gfx popClipRect];

    uint32_t fid = mf_dom_focused_node(_dom);
    if (fid != MF_DOM_INVALID) {
        MfDomTag ft = mf_dom_get_tag(_dom, fid);
        if (ft == MF_TAG_INPUT || ft == MF_TAG_TEXTAREA) anim = YES;
    }
    return anim;
}

- (BOOL)updateAndRenderWithDt:(float)dt time:(double)nowSec {
    if (!_gfx) return NO;
    return [self updateAndRenderInRect:simd_make_float4(0.0f, 0.0f, _gfx.viewportWidth, _gfx.viewportHeight)
                                  dark:_darkMode dt:dt time:nowSec];
}

/* =========================================================================
 * Embedded & Standalone Input Forwarders
 * ========================================================================= */
- (BOOL)handleMouseMovedAt:(NSPoint)pt {
    if (!_dom) return NO;
    if (!mf_dom_pt_in_rect(pt, _lastRenderRect) && !_pointerCaptured) {
        return mf_dom_dispatch_mouse_move(_dom, -1e6f, -1e6f) ? YES : NO;
    }
    return mf_dom_dispatch_mouse_move(_dom, (float)pt.x, (float)pt.y) ? YES : NO;
}

- (BOOL)handleMouseDownAt:(NSPoint)pt {
    if (!_dom) return NO;
    if (!mf_dom_pt_in_rect(pt, _lastRenderRect)) {
        if (mf_dom_focused_node(_dom) != MF_DOM_INVALID) {
            mf_dom_focus(_dom, MF_DOM_INVALID);
            return YES;
        }
        return NO;
    }
    _pointerCaptured = YES;
    return mf_dom_dispatch_mouse_down(_dom, (float)pt.x, (float)pt.y) ? YES : NO;
}

- (BOOL)handleMouseDraggedAt:(NSPoint)pt {
    if (!_dom || (!_pointerCaptured && !mf_dom_pt_in_rect(pt, _lastRenderRect))) return NO;
    return mf_dom_dispatch_mouse_move(_dom, (float)pt.x, (float)pt.y) ? YES : NO;
}

- (BOOL)handleMouseUpAt:(NSPoint)pt {
    if (!_dom) return NO;
    BOOL wasCap = _pointerCaptured;
    _pointerCaptured = NO;
    if (!wasCap && !mf_dom_pt_in_rect(pt, _lastRenderRect)) return NO;
    return mf_dom_dispatch_mouse_up(_dom, (float)pt.x, (float)pt.y) ? YES : NO;
}

- (BOOL)handleScrollEvent:(NSEvent *)event at:(NSPoint)pt {
    if (!_dom || !event || !mf_dom_pt_in_rect(pt, _lastRenderRect)) return NO;
    float dx = (float)event.scrollingDeltaX;
    float dy = (float)event.scrollingDeltaY;
    if (!event.hasPreciseScrollingDeltas) {
        dx *= 18.0f;
        dy *= 18.0f;
    }
    return mf_dom_dispatch_scroll(_dom, (float)pt.x, (float)pt.y, dx, dy) ? YES : NO;
}

- (BOOL)handleKeyDownEvent:(NSEvent *)event {
    if (!_dom || !event) return NO;
    BOOL shift = (event.modifierFlags & NSEventModifierFlagShift) != 0;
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
    const char *chars = event.characters.UTF8String;
    size_t len = chars ? strlen(chars) : 0;
    return mf_dom_dispatch_key(_dom, code, chars, len, shift) ? YES : NO;
}

- (BOOL)hasFocusedTextInput {
    if (!_dom) return NO;
    uint32_t fid = mf_dom_focused_node(_dom);
    if (fid == MF_DOM_INVALID) return NO;
    MfDomTag t = mf_dom_get_tag(_dom, fid);
    return (t == MF_TAG_INPUT || t == MF_TAG_TEXTAREA) ? YES : NO;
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
- (void)metalContext:(MFMetalContext *)ctx mouseDraggedAt:(NSPoint)pt {
    (void)ctx; if ([self handleMouseDraggedAt:pt]) [_gfx wake];
}
- (void)metalContext:(MFMetalContext *)ctx mouseUpAt:(NSPoint)pt {
    (void)ctx; if ([self handleMouseUpAt:pt]) [_gfx wake];
}
- (void)metalContext:(MFMetalContext *)ctx scrollWithEvent:(NSEvent *)event at:(NSPoint)pt {
    (void)ctx; if ([self handleScrollEvent:event at:pt]) [_gfx wake];
}
- (void)metalContext:(MFMetalContext *)ctx keyDownWithEvent:(NSEvent *)event {
    (void)ctx; if ([self handleKeyDownEvent:event]) [_gfx wake];
}

@end
