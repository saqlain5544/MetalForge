#import "mf_dom_metal.h"
#include "mf_platform.h"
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
        if (_dom) {
            mf_dom_set_measure_hook(_dom, mf_dom_host_measure_hook, (__bridge void *)_css);
            mf_dom_set_image_resolver(_dom, mf_dom_host_image_resolver, (__bridge void *)self);
        }
    }
    return self;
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
    if (_dom) {
        mf_dom_set_measure_hook(_dom, NULL, NULL);
        mf_dom_set_image_resolver(_dom, NULL, NULL);
        mf_dom_destroy(_dom);
        _dom = NULL;
    }
    [self _releaseOwnedImages];
    [_namedImages removeAllObjects];
    [_css purgeTextCache];
}

- (void)purgeCaches {
    [_css purgeTextCache];
}

- (void)resetDocument {
    if (_dom) {
        mf_dom_clear(_dom);
        _pointerCaptured = NO;
        _scrollGestureActive = NO;
        _lastLayoutUs = 0.0f;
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
    /* Fast path for pure 2D scale+translate (handles negative scales via fminf/fmaxf) */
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

- (void)_drawInteractiveWidgetsAtTime:(double)nowSec {
    if (!_dom || !_gfx) return;
    MfCssTree *tree = mf_dom_get_css_tree(_dom);
    if (!tree) return;

    const MfCssPaintItem *items = NULL;
    uint32_t paintCount = mf_css_tree_paint_order(tree, &items);
    if (!items || paintCount == 0) return;

    uint32_t focusedId = mf_dom_focused_node(_dom);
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
        BOOL hasScrollChrome = (st && (st->overflow_y == MF_CSS_OVERFLOW_SCROLL ||
                                       st->overflow_y == MF_CSS_OVERFLOW_AUTO ||
                                       tag == MF_TAG_SCROLL));
        BOOL isInteractive = (tag == MF_TAG_SWITCH ||
                              tag == MF_TAG_CHECKBOX ||
                              tag == MF_TAG_SLIDER ||
                              tag == MF_TAG_PROGRESS ||
                              ((tag == MF_TAG_INPUT || tag == MF_TAG_TEXTAREA) && focusedId == did));
        if (!isInteractive && !hasScrollChrome) continue;

        simd_float4 clipRect = simd_make_float4(0, 0, 0, 0);
        float clipRad = 0.0f;
        BOOL hasAncClip = mf_dom_ancestor_clip(tree, cid, &clipRect, &clipRad);
        if (hasAncClip) {
            if (clipRect.z <= 0.0f || clipRect.w <= 0.0f) continue;
            simd_float4 wBox = mf_dom_box_screen_aabb(lr.world_matrix, lr.border_box);
            if (wBox.x + wBox.z + 4.0f < clipRect.x || wBox.x - 4.0f > clipRect.x + clipRect.z ||
                wBox.y + wBox.w + 4.0f < clipRect.y || wBox.y - 4.0f > clipRect.y + clipRect.w) {
                continue;
            }
            if (clipRad > 0.5f) [_gfx pushRoundedClipRect:clipRect radius:clipRad];
            else                [_gfx pushClipRect:clipRect];
        }

        MfRect b = lr.border_box;

        if (tag == MF_TAG_SWITCH && b.w > 4.0f && b.h > 4.0f) {
            BOOL on = mf_dom_is_checked(_dom, did);
            float pad = 3.0f;
            float d = fmaxf(6.0f, fminf(b.h - pad * 2.0f, b.w - pad * 2.0f));
            float kx = on ? (b.x + b.w - pad - d) : (b.x + pad);
            float ky = b.y + (b.h - d) * 0.5f;
            MfCssBoxUniforms knob = mf_dom_simple_box(lr.world_matrix,
                                                     simd_make_float4(kx, ky, d, d),
                                                     simd_make_float4(1, 1, 1, 1),
                                                     d * 0.5f, lr.resolved_opacity);
            [_gfx submitCssBox:&knob blendMode:0 overlay:inOverlay];
        } else if (tag == MF_TAG_CHECKBOX && mf_dom_is_checked(_dom, did) && b.w > 4.0f && b.h > 4.0f) {
            float inset = fminf(fminf(b.w, b.h) * 0.35f, fmaxf(4.0f, b.w * 0.25f));
            MfCssBoxUniforms chk = mf_dom_simple_box(lr.world_matrix,
                                                     simd_make_float4(b.x + inset, b.y + inset,
                                                                      fmaxf(2.0f, b.w - inset * 2.0f),
                                                                      fmaxf(2.0f, b.h - inset * 2.0f)),
                                                     simd_make_float4(1, 1, 1, 0.96f),
                                                     3.0f, lr.resolved_opacity);
            [_gfx submitCssBox:&chk blendMode:0 overlay:inOverlay];
        } else if (tag == MF_TAG_SLIDER && b.w > 4.0f) {
            float mn = 0.0f, mx = 1.0f, step = 0.0f;
            mf_dom_get_range(_dom, did, &mn, &mx, &step);
            float val = mf_dom_get_value_f32(_dom, did);
            float t = (mx > mn && isfinite(val)) ? fmaxf(0.0f, fminf(1.0f, (val - mn) / (mx - mn))) : 0.0f;
            float trackH = 5.0f;
            float trackY = b.y + (b.h - trackH) * 0.5f;
            MfCssBoxUniforms track = mf_dom_simple_box(lr.world_matrix,
                                                       simd_make_float4(b.x, trackY, b.w, trackH),
                                                       simd_make_float4(0.55f, 0.62f, 0.72f, 0.28f),
                                                       trackH * 0.5f, lr.resolved_opacity);
            [_gfx submitCssBox:&track blendMode:0 overlay:inOverlay];

            float fillW = fminf(b.w, fmaxf(trackH, b.w * t));
            MfCssBoxUniforms fill = mf_dom_simple_box(lr.world_matrix,
                                                      simd_make_float4(b.x, trackY, fillW, trackH),
                                                      simd_make_float4(0.32f, 0.55f, 0.98f, 1.0f),
                                                      trackH * 0.5f, lr.resolved_opacity);
            [_gfx submitCssBox:&fill blendMode:0 overlay:inOverlay];

            float thumbD = fminf(16.0f, fmaxf(8.0f, b.w));
            float tx = b.x + fmaxf(0.0f, b.w - thumbD) * t;
            float ty = b.y + (b.h - thumbD) * 0.5f;
            MfCssBoxUniforms thumb = mf_dom_simple_box(lr.world_matrix,
                                                       simd_make_float4(tx, ty, thumbD, thumbD),
                                                       simd_make_float4(1, 1, 1, 1),
                                                       thumbD * 0.5f, lr.resolved_opacity);
            thumb.border_widths = simd_make_float4(1.5f, 1.5f, 1.5f, 1.5f);
            thumb.border_styles = simd_make_float4(1, 1, 1, 1);
            for (int k = 0; k < 4; k++) thumb.border_colors[k] = simd_make_float4(0.25f, 0.45f, 0.92f, 0.9f);
            [_gfx submitCssBox:&thumb blendMode:0 overlay:inOverlay];
        } else if (tag == MF_TAG_PROGRESS && b.w > 1.0f && b.h > 1.0f) {
            float mn = 0.0f, mx = 1.0f, step = 0.0f;
            mf_dom_get_range(_dom, did, &mn, &mx, &step);
            float val = mf_dom_get_value_f32(_dom, did);
            float t = (mx > mn && isfinite(val)) ? fmaxf(0.0f, fminf(1.0f, (val - mn) / (mx - mn))) : 0.0f;
            if (t > 0.005f) {
                float rad = fmaxf(lr.resolved_radius[0], b.h * 0.5f);
                MfCssBoxUniforms fill = mf_dom_simple_box(lr.world_matrix,
                                                          simd_make_float4(b.x, b.y, b.w * t, b.h),
                                                          simd_make_float4(0.26f, 0.62f, 0.98f, 1.0f),
                                                          rad, lr.resolved_opacity);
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
                                                           0.8f, lr.resolved_opacity);
                [_gfx submitCssBox:&caret blendMode:0 overlay:inOverlay];
            }
        }

        if (hasScrollChrome) {
            float cw = 0.0f, ch = 0.0f;
            mf_css_tree_get_content_size(tree, cid, &cw, &ch);
            if (ch > lr.content_box.h + 2.0f && lr.content_box.h > 20.0f) {
                float sx = 0.0f, sy = 0.0f;
                mf_dom_get_scroll(_dom, did, &sx, &sy);
                float maxSy = fmaxf(1.0f, ch - lr.content_box.h);
                float ratio = fmaxf(0.12f, fminf(1.0f, lr.content_box.h / ch));
                float thumbH = lr.padding_box.h * ratio;
                float normSy = fmaxf(0.0f, fminf(1.0f, sy / maxSy));
                float thumbY = lr.padding_box.y + (lr.padding_box.h - thumbH) * normSy;
                MfCssBoxUniforms sb = mf_dom_simple_box(lr.world_matrix,
                                                        simd_make_float4(lr.padding_box.x + lr.padding_box.w - 7.0f,
                                                                         thumbY + 2.0f, 4.5f, fmaxf(16.0f, thumbH - 4.0f)),
                                                        simd_make_float4(0.75f, 0.80f, 0.90f, 0.42f),
                                                        2.25f, lr.resolved_opacity);
                [_gfx submitCssBox:&sb blendMode:0 overlay:inOverlay];
            }
        }

        if (hasAncClip) {
            if (clipRad > 0.5f) [_gfx popRoundedClipRect];
            else                [_gfx popClipRect];
        }
    }
}

- (BOOL)updateAndRenderInRect:(simd_float4)rect dark:(BOOL)dark dt:(float)dt time:(double)nowSec {
    if (!_dom || !_gfx || !isfinite(rect.x) || !isfinite(rect.y) ||
        !isfinite(rect.z) || !isfinite(rect.w) || rect.z <= 1.0f || rect.w <= 1.0f) return NO;
    _lastTime = nowSec;
    _darkMode = dark;
    _lastRenderRect = rect;

    float curScale = _gfx.backingScale > 0.0f ? _gfx.backingScale : 2.0f;
    if (_hasRenderedOnce && (_lastDarkMode != dark || fabsf(_lastBackingScale - curScale) > 0.01f)) {
        /* Theme or Retina backing-scale changed: reclaim stale text textures from previous appearance */
        [_css purgeTextCache];
    }
    _hasRenderedOnce = YES;
    _lastDarkMode = dark;
    _lastBackingScale = curScale;

    MfCssEnv env = mf_css_env_default(rect.z, rect.w);
    env.backing_scale = curScale;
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
    if (!_dom || !isfinite(pt.x) || !isfinite(pt.y)) return NO;
    if (!mf_dom_pt_in_rect(pt, _lastRenderRect) && !_pointerCaptured) {
        if (mf_dom_hovered_node(_dom) == MF_DOM_INVALID) return NO;
        return mf_dom_dispatch_mouse_move(_dom, -1e6f, -1e6f) ? YES : NO;
    }
    return mf_dom_dispatch_mouse_move(_dom, (float)pt.x, (float)pt.y) ? YES : NO;
}

- (BOOL)handleMouseDownAt:(NSPoint)pt {
    if (!_dom || !isfinite(pt.x) || !isfinite(pt.y)) return NO;
    if (!mf_dom_pt_in_rect(pt, _lastRenderRect)) {
        _pointerCaptured = NO;
        if (mf_dom_focused_node(_dom) != MF_DOM_INVALID) {
            mf_dom_focus(_dom, MF_DOM_INVALID);
            [_gfx wake];
        }
        /* Return NO so embedded hosts do not swallow clicks targeting outer UI controls */
        return NO;
    }
    _pointerCaptured = YES;
    return mf_dom_dispatch_mouse_down(_dom, (float)pt.x, (float)pt.y) ? YES : NO;
}

- (BOOL)handleMouseDraggedAt:(NSPoint)pt {
    if (!_dom || !isfinite(pt.x) || !isfinite(pt.y)) return NO;
    if (!_pointerCaptured && !mf_dom_pt_in_rect(pt, _lastRenderRect)) return NO;
    return mf_dom_dispatch_mouse_move(_dom, (float)pt.x, (float)pt.y) ? YES : NO;
}

- (BOOL)handleMouseUpAt:(NSPoint)pt {
    if (!_dom || !isfinite(pt.x) || !isfinite(pt.y)) return NO;
    BOOL wasCap = _pointerCaptured;
    _pointerCaptured = NO;
    if (!wasCap && !mf_dom_pt_in_rect(pt, _lastRenderRect)) return NO;
    return mf_dom_dispatch_mouse_up(_dom, (float)pt.x, (float)pt.y) ? YES : NO;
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

    NSPoint targetPt = pt;
    if (phase == NSEventPhaseMayBegin || phase == NSEventPhaseBegan) {
        _scrollGestureActive = inRect;
        _scrollGestureOrigin = pt;
        if (!inRect) return NO;
    } else if (phase == NSEventPhaseChanged || phase == NSEventPhaseStationary) {
        if (!_scrollGestureActive && !inRect) return NO;
        if (!_scrollGestureActive && inRect) {
            _scrollGestureActive = YES;
            _scrollGestureOrigin = pt;
        }
        if (!inRect) targetPt = _scrollGestureOrigin;
    } else if (phase == NSEventPhaseEnded || phase == NSEventPhaseCancelled) {
        if (!_scrollGestureActive && !inRect) return NO;
        if (!inRect) targetPt = _scrollGestureOrigin;
        if (phase == NSEventPhaseCancelled) _scrollGestureActive = NO;
    } else if (momentumPhase == NSEventPhaseBegan || momentumPhase == NSEventPhaseChanged) {
        /* Momentum stays strictly latched to the pane where the trackpad flick started */
        if (!_scrollGestureActive) return NO;
        if (!inRect) targetPt = _scrollGestureOrigin;
    } else if (momentumPhase == NSEventPhaseEnded || momentumPhase == NSEventPhaseCancelled) {
        _scrollGestureActive = NO;
        return NO;
    } else {
        /* Discrete notched mouse wheel or phaseless scroll */
        _scrollGestureActive = NO;
        if (!inRect) return NO;
        if (!precise) {
            dx *= 18.0f;
            dy *= 18.0f;
        }
    }

    if (fabsf(dx) < 1e-5f && fabsf(dy) < 1e-5f) return NO;
    return mf_dom_dispatch_scroll(_dom, (float)targetPt.x, (float)targetPt.y, dx, dy) ? YES : NO;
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

- (BOOL)handleKeyDownEvent:(NSEvent *)event {
    if (!_dom || !event) return NO;
    NSEventModifierFlags mods = event.modifierFlags;
    BOOL shift = (mods & NSEventModifierFlagShift) != 0;
    BOOL cmd   = (mods & NSEventModifierFlagCommand) != 0;
    BOOL ctrl  = (mods & NSEventModifierFlagControl) != 0;

    if (cmd || ctrl) {
        uint32_t fid = mf_dom_focused_node(_dom);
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
        /* Do not type Cmd/Ctrl shortcut letters into focused inputs */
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
