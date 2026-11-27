#ifndef STUDIO_WEBUI_H
#define STUDIO_WEBUI_H

#import <Cocoa/Cocoa.h>
#import "metalforge.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* =========================================================================
 * MetalForge Studio Tab 9 — Complex Zero-GC HTML + CSS Web UI Showcase
 *
 * Demonstrates 4 complete, interactive web-grade interfaces built 100% in
 * declarative HTML + CSS + pure C callbacks (zero JavaScript, zero GC):
 *   View 0: SaaS Analytics Bento Dashboard (CSS Grid, 3D card, Dual-Kawase
 *           glass toast, <scroll> activity feed, <input>/<switch>/<slider>)
 *   View 1: Typography & Automatic Overflow Wrapping Lab (live width slider
 *           demonstrating Knuth-Plass DP wrapping, mid-word URL breaking,
 *           inline-block tag cloud reflow, <textarea>, wavy decorations)
 *   View 2: Pricing & Glassmorphism Design System (monthly/annual toggle,
 *           multi-stop OKLCH gradients, conic wheel, CSS filter matrices)
 *   View 3: Native <mf-*> Tools Showcase (<mf-svg>, live <mf-color-wheel>
 *           OKLCH DOM re-skinning, <mf-chart> sparkline & donut, <mf-xpbd>,
 *           <mf-particles>, <mf-code-editor lang="zig">, <mf-perf-hud>,
 *           and <mf-safety-badge> — all declarative HTML + CSS Grid!)
 * ========================================================================= */

@interface StudioWebUIController : NSObject
@property (nonatomic, readonly, strong) MFDomHost *host;
@property (nonatomic, readonly) int activePreset;
@property (nonatomic, readonly) float lastSolveUs;
@property (nonatomic, readonly) uint32_t eventCount;

- (instancetype)initWithMetalContext:(MFMetalContext *)ctx;
- (void)selectPreset:(int)presetIndex;
- (void)triggerDemoDeploy;
- (void)triggerToolsBurst;
- (void)cleanup;
- (BOOL)drawInRect:(simd_float4)rect dark:(BOOL)dark dt:(float)dt time:(double)nowSec;

- (BOOL)handleMouseMovedAt:(NSPoint)pt;
- (BOOL)handleMouseDownAt:(NSPoint)pt;
- (BOOL)handleMouseDraggedAt:(NSPoint)pt;
- (BOOL)handleMouseUpAt:(NSPoint)pt;
- (BOOL)handleScrollEvent:(NSEvent *)event at:(NSPoint)pt;
- (BOOL)handleKeyDownEvent:(NSEvent *)event;
- (BOOL)hasFocusedTextInput;
@end

static void studio_webui_on_tab0(MfDom *dom, MfDomEvent *e, void *ud);
static void studio_webui_on_tab1(MfDom *dom, MfDomEvent *e, void *ud);
static void studio_webui_on_tab2(MfDom *dom, MfDomEvent *e, void *ud);
static void studio_webui_on_tab3(MfDom *dom, MfDomEvent *e, void *ud);
static void studio_webui_on_deploy(MfDom *dom, MfDomEvent *e, void *ud);
static void studio_webui_on_alloc_slider(MfDom *dom, MfDomEvent *e, void *ud);
static void studio_webui_on_width_slider(MfDom *dom, MfDomEvent *e, void *ud);
static void studio_webui_on_billing_toggle(MfDom *dom, MfDomEvent *e, void *ud);
static void studio_webui_on_filter_slider(MfDom *dom, MfDomEvent *e, void *ud);
static void studio_webui_on_wheel_update(MfDom *dom, MfDomEvent *e, void *ud);
static void studio_webui_on_tools_burst(MfDom *dom, MfDomEvent *e, void *ud);
static void studio_webui_on_any_input(MfDom *dom, MfDomEvent *e, void *ud);

@implementation StudioWebUIController {
    __weak MFMetalContext *_gfx;
    MFDomHost             *_host;
    int                    _preset;
    uint32_t               _artImgId;
    uint32_t               _artImg2Id;
    uint32_t               _deployCount;
    uint32_t               _eventCount;
    float                  _lastSolveUs;
    float                  _wrapBoxWidth;
    BOOL                   _annualBilling;
    float                  _filterHue;
    float                  _toolsHue;
    float                  _toolsChroma;
    BOOL                   _toolsDark;
    BOOL                   _toolsWheelDragging;
    BOOL                   _solveBadgeSynced;
    uint32_t               _lastSolveEventCount;
}

- (MFDomHost *)host         { return _host; }
- (int)activePreset         { return _preset; }
- (float)lastSolveUs        { return _lastSolveUs; }
- (uint32_t)eventCount      { return _eventCount; }

- (instancetype)initWithMetalContext:(MFMetalContext *)ctx {
    if ((self = [super init])) {
        _gfx = ctx;
        _host = [[MFDomHost alloc] initWithMetalContext:ctx];
        _preset = 0;
        _deployCount = 12;
        _eventCount = 0;
        _lastSolveUs = 0.0f;
        _wrapBoxWidth = 310.0f;
        _annualBilling = YES;
        _filterHue = 35.0f;
        _toolsHue = 220.0f;
        _toolsChroma = 0.20f;
        _toolsDark = YES;
        _toolsWheelDragging = NO;
        [self _createArtworkTextures];
        [self selectPreset:0];
    }
    return self;
}

- (void)_createArtworkTextures {
    if (!_gfx) return;
    /* Procedural Aurora Ribbon Artwork (320x180) */
    const uint32_t W = 320, H = 180;
    uint8_t *buf = (uint8_t *)malloc((size_t)W * H * 4u);
    if (buf) {
        for (uint32_t y = 0; y < H; y++) {
            for (uint32_t x = 0; x < W; x++) {
                float u = (float)x / (float)W;
                float v = (float)y / (float)H;
                float w1 = 0.5f + 0.5f * sinf(u * 10.0f + v * 5.0f);
                float w2 = 0.5f + 0.5f * cosf(u * 6.0f - v * 9.0f);
                uint32_t i = (y * W + x) * 4u;
                buf[i + 0] = (uint8_t)fminf(255.0f, 35.0f + u * 165.0f + w2 * 55.0f);
                buf[i + 1] = (uint8_t)fminf(255.0f, 55.0f + w1 * 160.0f);
                buf[i + 2] = (uint8_t)fminf(255.0f, 140.0f + (1.0f - v) * 95.0f + w1 * 20.0f);
                buf[i + 3] = 255;
            }
        }
        _artImgId = [_gfx createImageFromRGBA8:buf width:W height:H];
        [_host registerImageId:_artImgId forName:@"bento-hero"];

        /* Geometric Sunset Mesh Artwork (320x180) */
        for (uint32_t y = 0; y < H; y++) {
            for (uint32_t x = 0; x < W; x++) {
                float u = (float)x / (float)W;
                float v = (float)y / (float)H;
                BOOL tile = (((x / 20u) + (y / 20u)) & 1u) == 0u;
                float glow = expf(-((u - 0.5f)*(u - 0.5f) + (v - 0.45f)*(v - 0.45f)) * 5.0f);
                uint32_t i = (y * W + x) * 4u;
                buf[i + 0] = (uint8_t)fminf(255.0f, (tile ? 215.0f : 155.0f) * (0.65f + 0.35f * glow) + u * 35.0f);
                buf[i + 1] = (uint8_t)fminf(255.0f, (tile ? 85.0f  : 55.0f)  + glow * 135.0f);
                buf[i + 2] = (uint8_t)fminf(255.0f, (tile ? 130.0f : 195.0f) + (1.0f - u) * 45.0f);
                buf[i + 3] = 255;
            }
        }
        _artImg2Id = [_gfx createImageFromRGBA8:buf width:W height:H];
        [_host registerImageId:_artImg2Id forName:@"sunset-mesh"];
        free(buf);
    }
}

- (void)cleanup {
    if (_gfx) {
        if (_artImgId)  { [_gfx releaseImage:_artImgId];  _artImgId = 0; }
        if (_artImg2Id) { [_gfx releaseImage:_artImg2Id]; _artImg2Id = 0; }
    }
    _host = nil;
}

- (NSString *)_sharedCss {
    return
        @"<style>\n"
         "  :root {\n"
         "    --accent: oklch(0.56 0.21 258deg);\n"
         "    --accent2: oklch(0.60 0.21 312deg);\n"
         "  }\n"
         "  .web-shell { display: grid; grid-template-columns: 1fr; grid-template-rows: 58px 1fr; gap: 14px; padding: 14px; width: 100%; height: 100%; background: #f8fafc; color: #0f172a; border-radius: 14px; }\n"
         "  .web-nav { display: grid; grid-template-columns: auto 1fr auto; align-items: center; gap: 10px; padding: 8px 14px; border-radius: 14px; corner-squircle: 4.0; background: #ffffff; border: 1px solid rgba(15,23,42,0.12); box-shadow: 0 6px 18px -6px rgba(0,0,0,0.12); }\n"
         "  .nav-pills { display: grid; grid-template-columns: auto auto auto auto; gap: 4px; justify-content: center; }\n"
         "  .nav-tab { background: transparent; color: #475569; padding: 6px 9px; border-radius: 9px; font-size: 11.5px; font-weight: 600; white-space: nowrap; transition: all 0.2s spring(26, 0.88); }\n"
         "  .nav-tab:hover { background: #f1f5f9; color: #0f172a; }\n"
         "  .nav-tab.active { background: linear-gradient(120deg, var(--accent), var(--accent2)); color: #ffffff; }\n"
         "  .card { background: #ffffff; border: 1px solid rgba(15,23,42,0.12); border-radius: 16px; corner-squircle: 4.0; padding: 16px; box-shadow: 0 8px 20px -8px rgba(0,0,0,0.12); }\n"
         "  .sub-panel { background: #f1f5f9; border-radius: 10px; padding: 10px; }\n"
         "  .kpi-grid { display: grid; grid-template-columns: repeat(4, 1fr); gap: 12px; }\n"
         "  .kpi { background: #ffffff; border: 1px solid rgba(15,23,42,0.12); border-radius: 14px; corner-squircle: 4.0; padding: 12px 14px; }\n"
         "  .kpi-val { font-size: 22px; font-weight: 800; font-variant-numeric: tabular-nums; margin: 2px 0; }\n"
         "  .muted { color: #475569; font-size: 12.5px; }\n"
         "  .row { display: grid; grid-template-columns: 1fr auto; align-items: center; gap: 10px; }\n"
         "  .cta { background: linear-gradient(125deg, oklch(0.60 0.22 256deg), oklch(0.62 0.22 308deg)); color: #ffffff; padding: 8px 16px; border-radius: 10px; corner-squircle: 4.0; font-size: 12.5px; font-weight: 700; white-space: nowrap; transition: all 0.2s spring(26, 0.86); }\n"
         "  .cta:hover { transform: scale(1.04) translateY(-1px); }\n"
         "  .chip { display: inline-block; margin: 3px; padding: 4px 10px; border-radius: 999px; font-size: 11.5px; font-weight: 600; white-space: nowrap; background: oklch(0.60 0.16 258deg / 20%); color: oklch(0.46 0.20 258deg); }\n"
         "  .chip.green { background: oklch(0.62 0.17 152deg / 20%); color: oklch(0.44 0.15 152deg); }\n"
         "  .chip.pink { background: oklch(0.64 0.20 335deg / 20%); color: oklch(0.48 0.19 335deg); }\n"
         "  .chip.amber { background: oklch(0.72 0.16 70deg / 22%); color: oklch(0.48 0.15 65deg); }\n"
         "  .glass-toast { position: absolute; right: 26px; bottom: 24px; width: 300px; padding: 11px 16px; border-radius: 14px; background: rgba(15, 23, 42, 0.42); border: 1px solid rgba(255, 255, 255, 0.30); backdrop-filter: blur(14px) saturate(1.45); color: #ffffff; z-index: 40; }\n"
         "  @media (prefers-color-scheme: dark) {\n"
         "    .web-shell { background: oklch(0.15 0.018 258deg); color: #f8fafc; }\n"
         "    .web-nav { background: oklch(0.21 0.022 258deg); border: 1px solid rgba(255,255,255,0.12); box-shadow: 0 6px 18px -6px rgba(0,0,0,0.4); }\n"
         "    .nav-tab { color: #94a3b8; }\n"
         "    .nav-tab:hover { background: oklch(0.26 0.026 258deg); color: #f8fafc; }\n"
         "    .card { background: oklch(0.21 0.022 258deg); border: 1px solid rgba(255,255,255,0.12); box-shadow: 0 8px 20px -8px rgba(0,0,0,0.45); }\n"
         "    .sub-panel { background: oklch(0.25 0.026 258deg); }\n"
         "    .kpi { background: oklch(0.21 0.022 258deg); border: 1px solid rgba(255,255,255,0.12); }\n"
         "    .muted { color: #94a3b8; }\n"
         "    .chip { color: oklch(0.80 0.14 258deg); }\n"
         "    .chip.green { color: oklch(0.78 0.15 152deg); }\n"
         "    .chip.pink { color: oklch(0.80 0.16 335deg); }\n"
         "    .chip.amber { color: oklch(0.82 0.14 70deg); }\n"
         "  }\n"
         "</style>\n";
}

- (NSString *)_navBarHtml {
    NSString *c0 = (_preset == 0) ? @"nav-tab active" : @"nav-tab";
    NSString *c1 = (_preset == 1) ? @"nav-tab active" : @"nav-tab";
    NSString *c2 = (_preset == 2) ? @"nav-tab active" : @"nav-tab";
    NSString *c3 = (_preset == 3) ? @"nav-tab active" : @"nav-tab";
    return [NSString stringWithFormat:
        @"<header class='web-nav'>\n"
         "  <div style='display: grid; grid-template-columns: auto auto; align-items: center; gap: 7px;'>\n"
         "    <badge style='background: linear-gradient(120deg, oklch(0.60 0.22 256deg), oklch(0.62 0.22 308deg)); color: #fff;'>ZERO-GC</badge>\n"
         "    <strong style='font-size: 13px; white-space: nowrap;'>Web Engine</strong>\n"
         "  </div>\n"
         "  <nav class='nav-pills'>\n"
         "    <button id='tab-bento' class='%@'>1. Bento Grid</button>\n"
         "    <button id='tab-typo' class='%@'>2. Auto-Wrap</button>\n"
         "    <button id='tab-design' class='%@'>3. Shaders</button>\n"
         "    <button id='tab-tools' class='%@'>4. Native &lt;mf-*&gt; Tools</button>\n"
         "  </nav>\n"
         "  <badge id='hud-stat' class='chip green'>0 B GC · Ready</badge>\n"
         "</header>\n", c0, c1, c2, c3];
}

- (void)_mountBentoView {
    NSString *html = [NSString stringWithFormat:
        @"%@"
         "<div class='web-shell'>\n"
         "%@"
         "  <div style='display: grid; grid-template-columns: 1fr; grid-template-rows: auto 1fr; gap: 12px;'>\n"
         "    <section class='kpi-grid'>\n"
         "      <div class='kpi'><h6>Deployments</h6><div id='kpi-deploys' class='kpi-val'>%u</div><small>Pure C click handler</small></div>\n"
         "      <div class='kpi'><h6>GPU Allocation</h6><div id='kpi-alloc' class='kpi-val'>74%%</div><small>Live slider binding</small></div>\n"
         "      <div class='kpi'><h6>Grid Solve</h6><div id='kpi-solve' class='kpi-val'>0.2 ms</div><small>CSS Grid Level 2</small></div>\n"
         "      <div class='kpi'><h6>GC Pauses</h6><div class='kpi-val' style='color: oklch(0.68 0.18 152deg);'>0.0 ms</div><small>Flat SoA Zig Arena</small></div>\n"
         "    </section>\n"
         "    <div style='display: grid; grid-template-columns: 1.45fr 1fr; gap: 14px;'>\n"
         "      <div style='display: grid; grid-template-columns: 1fr; gap: 12px; align-content: start;'>\n"
         "        <section class='card' style='display: grid; grid-template-columns: 230px 1fr; gap: 16px; align-items: center; background: linear-gradient(135deg, oklch(0.27 0.06 265deg), oklch(0.22 0.05 310deg)); color: #f8fafc;'>\n"
         "          <div style='transform: perspective(700px) rotateY(14deg) rotateX(4deg); border-radius: 14px; corner-squircle: 4.4; outline: 1.5px dashed rgba(255,255,255,0.45); outline-offset: 4px;'>\n"
         "            <img src='bento-hero' style='width: 230px; height: 132px; border-radius: 14px; corner-squircle: 4.4;' />\n"
         "          </div>\n"
         "          <div style='display: grid; gap: 8px;'>\n"
         "            <badge style='background: rgba(255,255,255,0.18); color: #fff; justify-self: start;'>3D PROJECTIVE CARD</badge>\n"
         "            <h3 style='margin: 0; color: #fff;'>HTML + CSS Without a Browser</h3>\n"
         "            <p style='margin: 0; font-size: 12.5px; color: #cbd5e1;'>Declarative markup, OKLCH gradients, analytical Gaussian shadows, and interactive controls compiled natively on Apple Silicon.</p>\n"
         "            <div style='display: grid; grid-template-columns: auto auto; gap: 8px; justify-content: start;'>\n"
         "              <button id='btn-deploy' class='cta'>Trigger Pure-C Deploy</button>\n"
         "            </div>\n"
         "          </div>\n"
         "        </section>\n"
         "        <section class='card' style='display: grid; grid-template-columns: 1fr 1fr; gap: 14px;'>\n"
         "          <div style='display: grid; gap: 8px; align-content: start;'>\n"
         "            <h6>Interactive Form Controls</h6>\n"
         "            <input id='inp-service' value='edge-metal-us-west' placeholder='Service cluster' />\n"
         "            <div class='row'><label>Auto-Scale Cluster</label><switch id='sw-scale' checked /></div>\n"
         "            <div class='row'><label>Zero-Copy Shaders</label><checkbox id='chk-zcopy' checked /></div>\n"
         "          </div>\n"
         "          <div style='display: grid; gap: 8px; align-content: start;'>\n"
         "            <h6>Live GPU Budget</h6>\n"
         "            <label class='muted'>Compute Allocation Slider</label>\n"
         "            <slider id='sl-alloc' min='10' max='100' step='2' value='74' />\n"
         "            <progress id='prog-alloc' min='0' max='100' value='74' />\n"
         "            <p id='alloc-note' class='muted' style='margin: 2px 0 0 0;'>Drag slider to update progress &amp; KPI in pure C.</p>\n"
         "          </div>\n"
         "        </section>\n"
         "      </div>\n"
         "      <section class='card' style='display: grid; grid-template-rows: auto 1fr; gap: 10px;'>\n"
         "        <div class='row'><h4 style='margin: 0;'>Scrollable Event Feed</h4><badge id='evt-count' class='chip'>0 events</badge></div>\n"
         "        <scroll id='feed-scroll' style='height: 330px; padding-right: 10px;'>\n"
         "          <div id='feed-list' style='display: grid; gap: 8px;'>\n"
         "            <div class='sub-panel'><strong style='font-size: 12.5px;'>Mounted HTML DOM Tree</strong><p class='muted' style='margin: 2px 0 0 0;'>Zero-GC flat SoA arena initialized with built-in UA stylesheet.</p></div>\n"
         "            <div class='sub-panel'><strong style='font-size: 12.5px;'>CSS Grid Level 2 Active</strong><p class='muted' style='margin: 2px 0 0 0;'>Iterative fr water-filling &amp; Retina physical-pixel snapping verified.</p></div>\n"
         "            <div class='sub-panel'><strong style='font-size: 12.5px;'>Knuth-Plass Line Breaker</strong><p class='muted' style='margin: 2px 0 0 0;'>Automatic word + grapheme overflow wrapping active on every node.</p></div>\n"
         "            <div class='sub-panel'><strong style='font-size: 12.5px;'>Dual-Kawase Backdrop Blur</strong><p class='muted' style='margin: 2px 0 0 0;'>Half/quarter-res tent-filter glass pipeline running under 0.15ms.</p></div>\n"
         "            <div class='sub-panel'><strong style='font-size: 12.5px;'>Click Deploy or Toggle Controls</strong><p class='muted' style='margin: 2px 0 0 0;'>W3C bubbling events update DOM nodes directly from Zig/C!</p></div>\n"
         "          </div>\n"
         "        </scroll>\n"
         "      </section>\n"
         "    </div>\n"
         "  </div>\n"
         "  <div class='glass-toast'>\n"
         "    <strong style='font-size: 12.5px;'>Dual-Kawase Frosted Overlay</strong>\n"
         "    <p style='margin: 2px 0 0 0; font-size: 11.5px; color: #e2e8f0;'>backdrop-filter: blur(14px) saturate(1.45)</p>\n"
         "  </div>\n"
         "</div>\n", [self _sharedCss], [self _navBarHtml], _deployCount];

    [_host mountHTML:html];
    MfDom *d = _host.dom;
    mf_dom_on(d, mf_dom_get_by_id(d, "btn-deploy"), MF_EVT_CLICK, studio_webui_on_deploy, (__bridge void *)self);
    mf_dom_on(d, mf_dom_get_by_id(d, "sl-alloc"),   MF_EVT_INPUT, studio_webui_on_alloc_slider, (__bridge void *)self);
    mf_dom_on(d, mf_dom_get_by_id(d, "sw-scale"),   MF_EVT_CHANGE, studio_webui_on_any_input, (__bridge void *)self);
    mf_dom_on(d, mf_dom_get_by_id(d, "chk-zcopy"),  MF_EVT_CHANGE, studio_webui_on_any_input, (__bridge void *)self);
    mf_dom_on(d, mf_dom_get_by_id(d, "inp-service"),MF_EVT_INPUT, studio_webui_on_any_input, (__bridge void *)self);
}

- (void)_mountTypographyView {
    NSString *html = [NSString stringWithFormat:
        @"%@"
         "<div class='web-shell'>\n"
         "%@"
         "  <div style='display: grid; grid-template-columns: 1.15fr 1fr; gap: 14px; align-items: start;'>\n"
         "    <section class='card' style='display: grid; gap: 12px;'>\n"
         "      <div class='row'>\n"
         "        <h3 style='margin: 0;'>Live Container Auto-Wrapping</h3>\n"
         "        <badge id='wrap-w-lbl' class='chip'>width: %.0fpx</badge>\n"
         "      </div>\n"
         "      <label class='muted'>Drag slider to resize container width &amp; watch text + tags automatically shift onto new lines:</label>\n"
         "      <slider id='sl-wrap-w' min='180' max='460' step='5' value='%.0f' />\n"
         "      <div id='wrap-box' class='sub-panel' style='width: %.0fpx; padding: 14px; border-radius: 12px; border: 1.5px dashed var(--accent);'>\n"
         "        <h4 style='margin: 0 0 6px 0;'>Knuth-Plass Optimal Paragraph</h4>\n"
         "        <p style='margin: 0 0 8px 0; text-align: justify;'>Whenever typography overflows its container width, MetalForge balances every line cleanly via dynamic programming and shifts overflowing words onto the next line while expanding the container height.</p>\n"
         "        <p style='margin: 0 0 10px 0; font-family: monospace; font-size: 12px; color: var(--accent);'>https://metalforge.dev/engine/zero-gc/knuth-plass/supercalifragilistic/autowrap</p>\n"
         "        <div>\n"
         "          <badge class='chip'>Zero-GC</badge>\n"
         "          <badge class='chip green'>CSS Grid L2</badge>\n"
         "          <badge class='chip pink'>OKLCH</badge>\n"
         "          <badge class='chip amber'>CoreText</badge>\n"
         "          <badge class='chip'>Knuth-Plass</badge>\n"
         "          <badge class='chip green'>Grapheme Wrap</badge>\n"
         "          <badge class='chip pink'>Metal 3</badge>\n"
         "        </div>\n"
         "      </div>\n"
         "    </section>\n"
         "    <section class='card' style='display: grid; gap: 10px;'>\n"
         "      <h3 style='margin: 0;'>HTML Typography &amp; Textarea</h3>\n"
         "      <h1 style='margin: 0; font-size: 24px;'>Heading 1 · Display Bold</h1>\n"
         "      <p style='margin: 0; font-style: italic; text-decoration: underline wavy oklch(0.72 0.20 35deg);'>Italic copy with analytical wavy CSS text-decoration underline.</p>\n"
         "      <blockquote>&ldquo;Fast, deterministic UI layout without garbage collection or JavaScript overhead.&rdquo;</blockquote>\n"
         "      <pre>display: grid;\noverflow-wrap: break-word;\ntext-align: justify;</pre>\n"
         "      <label class='muted'>Live Multiline &lt;textarea&gt; (click &amp; type):</label>\n"
         "      <textarea id='ta-live' placeholder='Type here...'>Try clicking and typing! Lines wrap cleanly inside this pure Zig/C textarea.</textarea>\n"
         "    </section>\n"
         "  </div>\n"
         "</div>\n", [self _sharedCss], [self _navBarHtml], _wrapBoxWidth, _wrapBoxWidth, _wrapBoxWidth];

    [_host mountHTML:html];
    MfDom *d = _host.dom;
    mf_dom_on(d, mf_dom_get_by_id(d, "sl-wrap-w"), MF_EVT_INPUT, studio_webui_on_width_slider, (__bridge void *)self);
    mf_dom_on(d, mf_dom_get_by_id(d, "ta-live"),   MF_EVT_INPUT, studio_webui_on_any_input, (__bridge void *)self);
}

- (void)_mountDesignSystemView {
    NSString *p1 = _annualBilling ? @"$19 / mo" : @"$24 / mo";
    NSString *p2 = _annualBilling ? @"$49 / mo" : @"$64 / mo";
    NSString *p3 = _annualBilling ? @"$149 / mo" : @"$189 / mo";
    NSString *swAttr = _annualBilling ? @"checked" : @"";
    NSString *html = [NSString stringWithFormat:
        @"%@"
         "<div class='web-shell'>\n"
         "%@"
         "  <div style='display: grid; grid-template-rows: auto auto 1fr; gap: 14px;'>\n"
         "    <div class='row' style='padding: 0 4px;'>\n"
         "      <div><h3 style='margin: 0;'>Responsive Pricing Grid &amp; GPU Effects</h3><small>Toggle billing switch or drag CSS filter hue slider</small></div>\n"
         "      <div style='display: grid; grid-template-columns: auto auto auto; align-items: center; gap: 10px;'>\n"
         "        <label class='muted'>Annual Billing (Save 25%%)</label>\n"
         "        <switch id='sw-billing' %@ />\n"
         "      </div>\n"
         "    </div>\n"
         "    <section style='display: grid; grid-template-columns: repeat(3, 1fr); gap: 14px;'>\n"
         "      <div class='card' style='display: grid; gap: 8px; align-content: start;'>\n"
         "        <h6>Indie</h6>\n"
         "        <div id='price-1' class='kpi-val'>%@</div>\n"
         "        <p class='muted'>Full Zig/C CSS Grid engine, OKLCH color system &amp; zero-GC DOM.</p>\n"
         "        <button id='plan-1' class='nav-tab' style='border: 1px solid var(--border);'>Choose Indie</button>\n"
         "      </div>\n"
         "      <div class='card' style='display: grid; gap: 8px; align-content: start; background: linear-gradient(140deg, oklch(0.46 0.19 262deg), oklch(0.42 0.21 312deg)); color: #ffffff; outline: 2px solid oklch(0.75 0.16 260deg); outline-offset: 2px; box-shadow: 0 14px 30px -6px rgba(0,0,0,0.45);'>\n"
         "        <div class='row'><h6 style='color: #e0e7ff;'>Studio Pro</h6><badge style='background: rgba(255,255,255,0.22); color: #fff;'>POPULAR</badge></div>\n"
         "        <div id='price-2' class='kpi-val' style='color: #ffffff;'>%@</div>\n"
         "        <p style='margin: 0; font-size: 12.5px; color: #e2e8f0;'>120Hz Metal GPU shaders, Dual-Kawase blur, analytical erf() shadows &amp; 3D transforms.</p>\n"
         "        <button id='plan-2' class='cta' style='background: #ffffff; color: #0f172a;'>Start Pro Trial</button>\n"
         "      </div>\n"
         "      <div class='card' style='display: grid; gap: 8px; align-content: start;'>\n"
         "        <h6>Enterprise</h6>\n"
         "        <div id='price-3' class='kpi-val'>%@</div>\n"
         "        <p class='muted'>Custom GPU pipelines, multi-window studio &amp; deterministic memory budgets.</p>\n"
         "        <button id='plan-3' class='nav-tab' style='border: 1px solid var(--border);'>Contact Sales</button>\n"
         "      </div>\n"
         "    </section>\n"
         "    <section class='card' style='display: grid; grid-template-columns: 150px 1fr 1fr; gap: 16px; align-items: center;'>\n"
         "      <div style='width: 132px; height: 132px; justify-self: center; background: conic-gradient(oklch(0.72 0.22 20deg), oklch(0.76 0.20 120deg), oklch(0.70 0.20 220deg), oklch(0.68 0.22 310deg), oklch(0.72 0.22 20deg)); clip-path: circle(64px);'></div>\n"
         "      <div style='display: grid; gap: 8px;'>\n"
         "        <h4 style='margin: 0;'>Live 4x4 GPU CSS Filter Matrix</h4>\n"
         "        <label id='hue-lbl' class='muted'>filter: hue-rotate(%.0fdeg) saturate(1.25)</label>\n"
         "        <slider id='sl-hue' min='0' max='360' step='5' value='%.0f' />\n"
         "        <p class='muted' style='margin: 0;'>Composed CSS Filter Effects Level 1 color ops execute in a single GPU matrix multiply.</p>\n"
         "      </div>\n"
         "      <img id='img-filtered' src='sunset-mesh' style='width: 100%%; height: 136px; border-radius: 14px; corner-squircle: 4.0; filter: hue-rotate(%.0fdeg) saturate(1.25);' />\n"
         "    </section>\n"
         "  </div>\n"
         "</div>\n", [self _sharedCss], [self _navBarHtml], swAttr, p1, p2, p3, _filterHue, _filterHue, _filterHue];

    [_host mountHTML:html];
    MfDom *d = _host.dom;
    mf_dom_on(d, mf_dom_get_by_id(d, "sw-billing"), MF_EVT_CHANGE, studio_webui_on_billing_toggle, (__bridge void *)self);
    mf_dom_on(d, mf_dom_get_by_id(d, "sl-hue"),     MF_EVT_INPUT,  studio_webui_on_filter_slider, (__bridge void *)self);
    mf_dom_on(d, mf_dom_get_by_id(d, "plan-1"),     MF_EVT_CLICK,  studio_webui_on_any_input, (__bridge void *)self);
    mf_dom_on(d, mf_dom_get_by_id(d, "plan-2"),     MF_EVT_CLICK,  studio_webui_on_any_input, (__bridge void *)self);
    mf_dom_on(d, mf_dom_get_by_id(d, "plan-3"),     MF_EVT_CLICK,  studio_webui_on_any_input, (__bridge void *)self);
}

- (void)_mountToolsView {
    NSString *html = [NSString stringWithFormat:
        @"%@"
         "<style>\n"
         "  .tools-shell { background: var(--mf-bg, oklch(0.15 0.018 258deg)); color: var(--mf-text, #f8fafc); }\n"
         "  .tools-card { background: var(--mf-surface, oklch(0.21 0.022 258deg)); border: 1px solid var(--mf-border, rgba(255,255,255,0.14)); border-radius: 14px; corner-squircle: 4.0; padding: 11px 13px; box-shadow: 0 8px 20px -8px rgba(0,0,0,0.42); overflow: hidden; }\n"
         "  .tools-hdr { display: grid; grid-template-columns: auto 1fr auto; align-items: center; gap: 7px; }\n"
         "  .tools-title { font-size: 12.5px; font-weight: 700; margin: 0; white-space: nowrap; color: var(--mf-text, #f8fafc); }\n"
         "  .tools-accent-pill { background: var(--mf-accent, oklch(0.62 0.21 258deg)); color: #ffffff; padding: 3px 8px; border-radius: 999px; font-size: 10.5px; font-weight: 700; white-space: nowrap; }\n"
         "  .svg-tile { display: grid; place-items: center; padding: 6px; border-radius: 9px; background: var(--mf-surface-alt, oklch(0.25 0.026 258deg)); border: 1px solid var(--mf-border, rgba(255,255,255,0.12)); }\n"
         "  .swatch { height: 20px; border-radius: 6px; border: 1px solid rgba(255,255,255,0.16); }\n"
         "</style>\n"
         "<div class='web-shell tools-shell'>\n"
         "%@"
         "  <div style='display: grid; grid-template-rows: auto 256px 1fr; gap: 10px;'>\n"
         "    <section class='tools-card' style='display: grid; grid-template-columns: auto 1fr auto auto; align-items: center; gap: 10px; padding: 7px 14px;'>\n"
         "      <div style='display: grid; grid-template-columns: repeat(4, auto); gap: 6px; align-items: center;'>\n"
         "        <mf-svg icon='sparkles' style='width: 17px; height: 17px; color: var(--mf-accent, #38bdf8);' />\n"
         "        <mf-svg icon='bolt' style='width: 17px; height: 17px; color: #34d399;' />\n"
         "        <mf-svg icon='chart' stroke-width='1.8' style='width: 17px; height: 17px; color: #c084fc;' />\n"
         "        <mf-svg icon='code' stroke-width='1.8' style='width: 17px; height: 17px; color: #60a5fa;' />\n"
         "      </div>\n"
         "      <div style='display: grid; gap: 1px;'>\n"
         "        <strong style='font-size: 12.5px;'>Declarative &lt;mf-*&gt; Native GPU Elements</strong>\n"
         "        <small style='font-size: 10.5px;'>100%% HTML + CSS Grid · Zero-Leak Attachments</small>\n"
         "      </div>\n"
         "      <mf-safety-badge id='tools-safety' style='width: 254px; height: 26px;' />\n"
         "      <button id='btn-tools-burst' class='cta' style='padding: 6px 12px; font-size: 11.5px; background: var(--mf-accent, #38bdf8);'>Spawn Burst</button>\n"
         "    </section>\n"
         "    <div style='display: grid; grid-template-columns: 1.12fr 1fr 0.96fr; gap: 10px;'>\n"
         "      <section class='tools-card' style='display: grid; grid-template-columns: 1fr; grid-template-rows: auto 1fr; gap: 8px;'>\n"
         "        <div class='tools-hdr'>\n"
         "          <mf-svg icon='sparkles' style='width: 15px; height: 15px; color: var(--mf-accent, #38bdf8);' />\n"
         "          <h4 class='tools-title'>OKLCH Wheel</h4>\n"
         "          <badge id='tools-hue-badge' class='tools-accent-pill'>H %.0f° · C %.2f</badge>\n"
         "        </div>\n"
         "        <div style='display: grid; grid-template-columns: 124px 1fr; gap: 10px; align-items: center;'>\n"
         "          <mf-color-wheel id='tools-wheel' lightness='0.72' chroma='%.2f' hue='%.0f' wheel-style='0' style='width: 120px; height: 120px; justify-self: center;' />\n"
         "          <div style='display: grid; grid-template-columns: 1fr; gap: 7px; align-content: center;'>\n"
         "            <p class='muted' style='margin: 0; font-size: 11px;'>Drag wheel to re-skin all CSS vars live:</p>\n"
         "            <code style='font-size: 10px; justify-self: start;'>apply_oklch_seed()</code>\n"
         "            <div style='display: grid; grid-template-columns: repeat(5, 1fr); gap: 4px;'>\n"
         "              <div class='swatch' style='background: var(--mf-tone-200, #bae6fd);'></div>\n"
         "              <div class='swatch' style='background: var(--mf-tone-400, #38bdf8);'></div>\n"
         "              <div class='swatch' style='background: var(--mf-tone-500, #0ea5e9);'></div>\n"
         "              <div class='swatch' style='background: var(--mf-tone-600, #0284c7);'></div>\n"
         "              <div class='swatch' style='background: var(--mf-tone-800, #075985);'></div>\n"
         "            </div>\n"
         "            <small style='font-size: 10px;'>--mf-tone-200..800</small>\n"
         "          </div>\n"
         "        </div>\n"
         "      </section>\n"
         "      <section class='tools-card' style='display: grid; grid-template-columns: 1fr; grid-template-rows: auto 74px 1fr; gap: 8px;'>\n"
         "        <div class='tools-hdr'>\n"
         "          <mf-svg icon='chart' stroke-width='1.8' style='width: 15px; height: 15px; color: var(--mf-accent, #38bdf8);' />\n"
         "          <h4 class='tools-title'>&lt;mf-chart&gt; GPU</h4>\n"
         "          <badge class='chip'>Sparkline + Donut</badge>\n"
         "        </div>\n"
         "        <mf-chart id='tools-spark' type='sparkline' data='22,38,31,56,48,82,69,95,88,116' color='#38bdf8' style='width: 100%%; height: 74px; min-height: 68px; padding: 6px; background: var(--mf-surface-alt, oklch(0.24 0.022 258deg));' />\n"
         "        <mf-chart id='tools-donut' type='donut' data='42,28,18,12' labels='Metal,Zig,CoreText,DOM' inner-ratio='0.58' style='width: 100%%; height: 112px; min-height: 100px; padding: 6px; background: var(--mf-surface-alt, oklch(0.24 0.022 258deg));' />\n"
         "      </section>\n"
         "      <section class='tools-card' style='display: grid; grid-template-columns: 1fr; grid-template-rows: auto 1fr; gap: 8px;'>\n"
         "        <div class='tools-hdr'>\n"
         "          <mf-svg icon='bolt' style='width: 15px; height: 15px; color: #34d399;' />\n"
         "          <h4 class='tools-title'>XPBD + Particles</h4>\n"
         "          <badge class='chip green'>12 Links</badge>\n"
         "        </div>\n"
         "        <div style='position: relative; width: 100%%; height: 194px; overflow: hidden;'>\n"
         "          <mf-xpbd id='tools-xpbd' links='12' style='width: 100%%; height: 194px;' />\n"
         "          <mf-particles id='tools-particles' seed='confetti' confetti style='position: absolute; top: 0px; left: 0px; width: 100%%; height: 194px;' />\n"
         "        </div>\n"
         "      </section>\n"
         "    </div>\n"
         "    <div style='display: grid; grid-template-columns: 1.38fr 1fr; gap: 10px;'>\n"
         "      <section class='tools-card' style='display: grid; grid-template-columns: 1fr; grid-template-rows: auto 1fr; gap: 8px;'>\n"
         "        <div class='tools-hdr'>\n"
         "          <mf-svg icon='code' stroke-width='1.8' style='width: 15px; height: 15px; color: #c084fc;' />\n"
         "          <h4 class='tools-title'>&lt;mf-code-editor lang=&quot;zig&quot;&gt;</h4>\n"
         "          <badge class='chip pink'>Gap Buffer · Click &amp; Type</badge>\n"
         "        </div>\n"
         "        <mf-code-editor id='tools-editor' lang='zig' style='width: 100%%; height: 168px; min-height: 150px; padding: 0px;' />\n"
         "      </section>\n"
         "      <section class='tools-card' style='display: grid; grid-template-columns: 1fr; grid-template-rows: auto 1fr auto; gap: 8px;'>\n"
         "        <div class='tools-hdr'>\n"
         "          <mf-svg icon='layers' stroke-width='1.8' style='width: 15px; height: 15px; color: var(--mf-accent, #38bdf8);' />\n"
         "          <h4 class='tools-title'>SVG Icons &amp; Perf HUD</h4>\n"
         "          <badge class='chip amber'>32 Icons</badge>\n"
         "        </div>\n"
         "        <div style='display: grid; grid-template-columns: repeat(6, 1fr); gap: 6px; align-content: center;'>\n"
         "          <div class='svg-tile'><mf-svg icon='play' style='width: 20px; height: 20px; color: var(--mf-accent, #38bdf8);' /></div>\n"
         "          <div class='svg-tile'><mf-svg icon='waveform' stroke-width='1.8' style='width: 20px; height: 20px; color: #34d399;' /></div>\n"
         "          <div class='svg-tile'><mf-svg icon='terminal' stroke-width='1.8' style='width: 20px; height: 20px; color: #c084fc;' /></div>\n"
         "          <div class='svg-tile'><mf-svg icon='graph' stroke-width='1.8' style='width: 20px; height: 20px; color: #fbbf24;' /></div>\n"
         "          <div class='svg-tile'><mf-svg icon='sliders' stroke-width='1.8' style='width: 20px; height: 20px; color: #f472b6;' /></div>\n"
         "          <div class='svg-tile'><mf-svg icon='lock' stroke-width='1.8' style='width: 20px; height: 20px; color: #60a5fa;' /></div>\n"
         "          <div class='svg-tile'><mf-svg icon='star' style='width: 20px; height: 20px; color: #fbbf24;' /></div>\n"
         "          <div class='svg-tile'><mf-svg icon='heart' style='width: 20px; height: 20px; color: #fb7185;' /></div>\n"
         "          <div class='svg-tile'><mf-svg icon='sun' stroke-width='1.8' style='width: 20px; height: 20px; color: #fcd34d;' /></div>\n"
         "          <div class='svg-tile'><mf-svg icon='moon' style='width: 20px; height: 20px; color: #a78bfa;' /></div>\n"
         "          <div class='svg-tile'><mf-svg icon='search' stroke-width='1.8' style='width: 20px; height: 20px; color: var(--mf-accent, #38bdf8);' /></div>\n"
         "          <div class='svg-tile'><mf-svg icon='settings' stroke-width='1.8' style='width: 20px; height: 20px; color: #94a3b8;' /></div>\n"
         "        </div>\n"
         "        <mf-perf-hud id='tools-perf' style='width: 100%%; height: 44px;' />\n"
         "      </section>\n"
         "    </div>\n"
         "  </div>\n"
         "</div>\n",
        [self _sharedCss], [self _navBarHtml], _toolsHue, _toolsChroma, _toolsChroma, _toolsHue];

    [_host mountHTML:html];
    [_host applyOklchSeedHue:_toolsHue chroma:_toolsChroma dark:_toolsDark basePreset:MF_STYLE_LIQUID_GLASS];

    MfDom *d = _host.dom;
    uint32_t edId = mf_dom_get_by_id(d, "tools-editor");
    if (edId != MF_DOM_INVALID) {
        const char *zigCode =
            "// Declarative <mf-*> Native Tools + Zero-GC DOM\n"
            "pub fn applyLiveTheme(dom: *MfDom, hue: f32) void {\n"
            "    _ = mf_dom_apply_oklch_seed(dom, hue, 0.20, true, 0);\n"
            "    const synced = mf_dom_sync_signals(dom);\n"
            "    if (synced > 0) @prefetch(dom, .{ .rw = .read });\n"
            "}\n"
            "// Drag the OKLCH wheel or click the XPBD chain!";
        mf_dom_set_text_cstr(d, edId, zigCode);
    }

    uint32_t wheelId = mf_dom_get_by_id(d, "tools-wheel");
    mf_dom_on(d, wheelId, MF_EVT_MOUSE_DOWN, studio_webui_on_wheel_update, (__bridge void *)self);
    mf_dom_on(d, wheelId, MF_EVT_HOVER,      studio_webui_on_wheel_update, (__bridge void *)self);
    mf_dom_on(d, wheelId, MF_EVT_CLICK,      studio_webui_on_wheel_update, (__bridge void *)self);
    mf_dom_on(d, wheelId, MF_EVT_INPUT,      studio_webui_on_wheel_update, (__bridge void *)self);
    mf_dom_on(d, mf_dom_get_by_id(d, "btn-tools-burst"), MF_EVT_CLICK, studio_webui_on_tools_burst, (__bridge void *)self);
}

- (void)selectPreset:(int)presetIndex {
    _preset = (presetIndex >= 0 && presetIndex <= 3) ? presetIndex : 0;
    _solveBadgeSynced = NO;
    _toolsWheelDragging = NO;
    [_host resetDocument];
    if (_preset == 0)      [self _mountBentoView];
    else if (_preset == 1) [self _mountTypographyView];
    else if (_preset == 2) [self _mountDesignSystemView];
    else                   [self _mountToolsView];

    MfDom *d = _host.dom;
    mf_dom_on(d, mf_dom_get_by_id(d, "tab-bento"),  MF_EVT_CLICK, studio_webui_on_tab0, (__bridge void *)self);
    mf_dom_on(d, mf_dom_get_by_id(d, "tab-typo"),   MF_EVT_CLICK, studio_webui_on_tab1, (__bridge void *)self);
    mf_dom_on(d, mf_dom_get_by_id(d, "tab-design"), MF_EVT_CLICK, studio_webui_on_tab2, (__bridge void *)self);
    mf_dom_on(d, mf_dom_get_by_id(d, "tab-tools"),  MF_EVT_CLICK, studio_webui_on_tab3, (__bridge void *)self);
    [_gfx wake];
}

- (void)triggerDemoDeploy {
    if (_preset == 0) [self _handleDeploy];
}

- (void)triggerToolsBurst {
    if (_preset != 3 || !_host) return;
    MfDom *d = _host.dom;
    uint32_t ptId = mf_dom_get_by_id(d, "tools-particles");
    if (ptId != MF_DOM_INVALID) {
        MfRect b = mf_dom_get_layout(d, ptId).border_box;
        if (b.w > 10.0f && b.h > 10.0f) {
            simd_float2 c = simd_make_float2(b.x + b.w * 0.52f, b.y + b.h * 0.48f);
            [_host spawnParticlesAt:c forNodeId:ptId confetti:YES];
            [_host spawnRippleAt:c forNodeId:ptId];
        }
    }
    uint32_t xpId = mf_dom_get_by_id(d, "tools-xpbd");
    if (xpId != MF_DOM_INVALID) {
        MfXpbdWorld *w = (MfXpbdWorld *)mf_dom_get_node_data(d, xpId, MF_DOM_TOOL_KIND_XPBD);
        if (w && w->particle_count > 2u) {
            mf_dom_xpbd_impulse(w, w->particle_count - 1u, -260.0f, -65.0f);
            mf_dom_xpbd_impulse(w, w->particle_count / 2u, -140.0f, 10.0f);
        }
    }
}

- (void)_handleWheelUpdateFromDom:(MfDom *)d isDown:(BOOL)isDown isHover:(BOOL)isHover {
    if (_preset != 3 || !d) return;
    if (isDown) _toolsWheelDragging = YES;
    if (isHover && !_toolsWheelDragging) return;
    uint32_t cw = mf_dom_get_by_id(d, "tools-wheel");
    if (cw == MF_DOM_INVALID) return;
    float hue = mf_dom_get_value_f32(d, cw);
    if (!isfinite(hue)) hue = _toolsHue;
    const char *cAttr = mf_dom_get_attr(d, cw, "chroma");
    float chroma = (cAttr && *cAttr) ? strtof(cAttr, NULL) : _toolsChroma;
    if (!isfinite(chroma) || chroma < 0.04f) chroma = _toolsChroma;
    _toolsHue = hue;
    _toolsChroma = chroma;
    mf_dom_apply_oklch_seed(d, _toolsHue, _toolsChroma, _toolsDark ? true : false, MF_STYLE_LIQUID_GLASS);
    uint32_t badge = mf_dom_get_by_id(d, "tools-hue-badge");
    if (badge != MF_DOM_INVALID) {
        char buf[32];
        snprintf(buf, sizeof(buf), "H %.0f° · C %.2f", _toolsHue, _toolsChroma);
        mf_dom_set_text_cstr(d, badge, buf);
    }
    [self _bumpEventHud:"OKLCH"];
}

- (void)_bumpEventHud:(const char *)label {
    _eventCount++;
    MfDom *d = _host.dom;
    uint32_t hud = mf_dom_get_by_id(d, "hud-stat");
    if (hud != MF_DOM_INVALID) {
        char buf[64];
        snprintf(buf, sizeof(buf), "0 B GC · %s (#%u)", label, _eventCount);
        mf_dom_set_text_cstr(d, hud, buf);
    }
    uint32_t ec = mf_dom_get_by_id(d, "evt-count");
    if (ec != MF_DOM_INVALID) {
        char buf[32];
        snprintf(buf, sizeof(buf), "%u events", _eventCount);
        mf_dom_set_text_cstr(d, ec, buf);
    }
}

- (void)_handleDeploy {
    _deployCount++;
    MfDom *d = _host.dom;
    uint32_t kpi = mf_dom_get_by_id(d, "kpi-deploys");
    if (kpi != MF_DOM_INVALID) {
        char buf[32];
        snprintf(buf, sizeof(buf), "%u", _deployCount);
        mf_dom_set_text_cstr(d, kpi, buf);
    }
    /* Append a live event card at the top of the scrollable feed in pure C! */
    uint32_t feed = mf_dom_get_by_id(d, "feed-list");
    if (feed != MF_DOM_INVALID && mf_dom_node_count(d) < MF_DOM_MAX_NODES - 8) {
        uint32_t row = mf_dom_create_element(d, MF_TAG_DIV);
        mf_dom_set_inline_css_cstr(d, row, "padding: 10px; border-radius: 10px; background: oklch(0.60 0.16 152deg / 18%); border: 1px solid oklch(0.64 0.18 152deg / 40%);");
        uint32_t title = mf_dom_create_element(d, MF_TAG_STRONG);
        char msg[64];
        snprintf(msg, sizeof(msg), "Pure-C Deploy #%u Dispatched", _deployCount);
        mf_dom_set_text_cstr(d, title, msg);
        mf_dom_set_inline_css_cstr(d, title, "font-size: 12.5px;");
        mf_dom_append_child(d, row, title);
        uint32_t first = mf_dom_first_child(d, feed);
        mf_dom_insert_before(d, feed, row, first);
    }
    [self _bumpEventHud:"Deploy"];
}

- (void)_handleAllocSlider:(float)val {
    MfDom *d = _host.dom;
    uint32_t prog = mf_dom_get_by_id(d, "prog-alloc");
    if (prog != MF_DOM_INVALID) mf_dom_set_value_f32(d, prog, val);
    uint32_t kpi = mf_dom_get_by_id(d, "kpi-alloc");
    if (kpi != MF_DOM_INVALID) {
        char buf[32];
        snprintf(buf, sizeof(buf), "%.0f%%", val);
        mf_dom_set_text_cstr(d, kpi, buf);
    }
    [self _bumpEventHud:"Slider"];
}

- (void)_handleWidthSlider:(float)w {
    _wrapBoxWidth = w;
    MfDom *d = _host.dom;
    uint32_t box = mf_dom_get_by_id(d, "wrap-box");
    uint32_t lbl = mf_dom_get_by_id(d, "wrap-w-lbl");
    if (box != MF_DOM_INVALID) {
        char css[64];
        snprintf(css, sizeof(css), "width: %.0fpx;", w);
        mf_dom_set_inline_css_cstr(d, box, css);
    }
    if (lbl != MF_DOM_INVALID) {
        char txt[32];
        snprintf(txt, sizeof(txt), "width: %.0fpx", w);
        mf_dom_set_text_cstr(d, lbl, txt);
    }
    [self _bumpEventHud:"Reflow"];
}

- (void)_handleBillingToggle:(BOOL)annual {
    _annualBilling = annual;
    MfDom *d = _host.dom;
    mf_dom_set_text_cstr(d, mf_dom_get_by_id(d, "price-1"), annual ? "$19 / mo" : "$24 / mo");
    mf_dom_set_text_cstr(d, mf_dom_get_by_id(d, "price-2"), annual ? "$49 / mo" : "$64 / mo");
    mf_dom_set_text_cstr(d, mf_dom_get_by_id(d, "price-3"), annual ? "$149 / mo" : "$189 / mo");
    [self _bumpEventHud:annual ? "Annual" : "Monthly"];
}

- (void)_handleFilterSlider:(float)hue {
    _filterHue = hue;
    MfDom *d = _host.dom;
    uint32_t img = mf_dom_get_by_id(d, "img-filtered");
    uint32_t lbl = mf_dom_get_by_id(d, "hue-lbl");
    char css[80];
    snprintf(css, sizeof(css), "filter: hue-rotate(%.0fdeg) saturate(1.25);", hue);
    if (img != MF_DOM_INVALID) mf_dom_set_inline_css_cstr(d, img, css);
    if (lbl != MF_DOM_INVALID) mf_dom_set_text_cstr(d, lbl, css);
    [self _bumpEventHud:"Filter"];
}

- (BOOL)drawInRect:(simd_float4)rect dark:(BOOL)dark dt:(float)dt time:(double)nowSec {
    if (!_host) return NO;
    if (_preset == 3 && _toolsDark != dark) {
        _toolsDark = dark;
        [_host applyOklchSeedHue:_toolsHue chroma:_toolsChroma dark:dark basePreset:MF_STYLE_LIQUID_GLASS];
    }
    BOOL anim = [_host updateAndRenderInRect:rect dark:dark dt:dt time:nowSec];
    _lastSolveUs = _host.lastLayoutUs;
    if (_preset == 0 && (!_solveBadgeSynced || _lastSolveEventCount != _eventCount)) {
        /* Capture steady-state dirty solve latency (ignore frame-0 cold font init and 0-cost clean skips) */
        if (_lastSolveUs > 15.0f && _lastSolveUs < 15000.0f) {
            _solveBadgeSynced = YES;
            _lastSolveEventCount = _eventCount;
            uint32_t sk = mf_dom_get_by_id(_host.dom, "kpi-solve");
            if (sk != MF_DOM_INVALID) {
                char buf[32];
                if (_lastSolveUs < 1000.0f) {
                    snprintf(buf, sizeof(buf), "%.0f us", _lastSolveUs);
                } else {
                    snprintf(buf, sizeof(buf), "%.2f ms", _lastSolveUs * 0.001f);
                }
                mf_dom_set_text_cstr(_host.dom, sk, buf);
            }
        }
    }
    return anim;
}

- (BOOL)handleMouseMovedAt:(NSPoint)pt               { return [_host handleMouseMovedAt:pt]; }
- (BOOL)handleMouseDownAt:(NSPoint)pt                { return [_host handleMouseDownAt:pt]; }
- (BOOL)handleMouseDraggedAt:(NSPoint)pt             { return [_host handleMouseDraggedAt:pt]; }
- (BOOL)handleMouseUpAt:(NSPoint)pt                  { _toolsWheelDragging = NO; return [_host handleMouseUpAt:pt]; }
- (BOOL)handleScrollEvent:(NSEvent *)e at:(NSPoint)p { return [_host handleScrollEvent:e at:p]; }
- (BOOL)handleKeyDownEvent:(NSEvent *)e              { return [_host handleKeyDownEvent:e]; }
- (BOOL)hasFocusedTextInput                          { return [_host hasFocusedTextInput]; }

@end

static void studio_webui_on_tab0(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)dom; (void)e;
    [(__bridge StudioWebUIController *)ud selectPreset:0];
}
static void studio_webui_on_tab1(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)dom; (void)e;
    [(__bridge StudioWebUIController *)ud selectPreset:1];
}
static void studio_webui_on_tab2(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)dom; (void)e;
    [(__bridge StudioWebUIController *)ud selectPreset:2];
}
static void studio_webui_on_tab3(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)dom; (void)e;
    [(__bridge StudioWebUIController *)ud selectPreset:3];
}
static void studio_webui_on_wheel_update(MfDom *dom, MfDomEvent *e, void *ud) {
    BOOL isDown  = (e && e->kind == MF_EVT_MOUSE_DOWN);
    BOOL isHover = (e && e->kind == MF_EVT_HOVER);
    [(__bridge StudioWebUIController *)ud _handleWheelUpdateFromDom:dom isDown:isDown isHover:isHover];
}
static void studio_webui_on_tools_burst(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)dom; (void)e;
    StudioWebUIController *ctl = (__bridge StudioWebUIController *)ud;
    [ctl triggerToolsBurst];
    [ctl _bumpEventHud:"Burst"];
}
static void studio_webui_on_deploy(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)dom; (void)e;
    [(__bridge StudioWebUIController *)ud _handleDeploy];
}
static void studio_webui_on_alloc_slider(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)dom;
    [(__bridge StudioWebUIController *)ud _handleAllocSlider:e->value_f32];
}
static void studio_webui_on_width_slider(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)dom;
    [(__bridge StudioWebUIController *)ud _handleWidthSlider:e->value_f32];
}
static void studio_webui_on_billing_toggle(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)dom;
    [(__bridge StudioWebUIController *)ud _handleBillingToggle:(e->checked ? YES : NO)];
}
static void studio_webui_on_filter_slider(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)dom;
    [(__bridge StudioWebUIController *)ud _handleFilterSlider:e->value_f32];
}
static void studio_webui_on_any_input(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)dom; (void)e;
    [(__bridge StudioWebUIController *)ud _bumpEventHud:"Event"];
}

#endif /* STUDIO_WEBUI_H */
