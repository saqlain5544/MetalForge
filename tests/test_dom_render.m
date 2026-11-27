#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import <MetalKit/MetalKit.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#import "mf_dom_metal.h"
#include "mf_platform.h"
#include "mf_telemetry.h"

static int g_pass = 0;
static int g_fail = 0;

#define CHECK(cond) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); \
        g_fail++; \
    } else { \
        g_pass++; \
    } \
} while (0)

static int g_btn_clicks = 0;
static void on_deploy_click(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)e; (void)ud;
    g_btn_clicks++;
    uint32_t status = mf_dom_get_by_id(dom, "status-badge");
    if (status != MF_DOM_INVALID) {
        mf_dom_set_text(dom, status, "Deployed via Pure C!", 20);
        mf_dom_set_inline_css(dom, status, "background: oklch(0.55 0.18 150deg / 35%); color: oklch(0.88 0.15 150deg);", 77);
    }
}

typedef struct {
    uint32_t count;
    uint32_t last_target;
    uint32_t last_current;
    float    last_x;
    float    last_y;
    float    last_val;
} NativeInputRec;

static void on_native_input(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)dom;
    NativeInputRec *rec = (NativeInputRec *)ud;
    if (!rec || !e) return;
    rec->count++;
    rec->last_target  = e->target_id;
    rec->last_current = e->current_target_id;
    rec->last_x       = e->x;
    rec->last_y       = e->y;
    rec->last_val     = e->value_f32;
}

int main(void) {
    @autoreleasepool {
        printf("[test_dom_render] Running Zero-GC Declarative HTML+CSS Metal GPU App verification...\n");
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        CHECK(dev != nil);
        if (!dev) return 1;

        MFMetalView *view = [[MFMetalView alloc] initWithFrame:NSMakeRect(0, 0, 1140, 760) device:dev];
        MFMetalContext *gfx = [[MFMetalContext alloc] initWithView:view];
        MFDomHost *host = [[MFDomHost alloc] initWithMetalContext:gfx];
        gfx.delegate = host;

        /* Create a vibrant procedural artwork image and register it for <img src="hero-art" /> */
        const uint32_t W = 256, H = 160;
        uint8_t *rgba = (uint8_t *)malloc((size_t)W * H * 4u);
        for (uint32_t y = 0; y < H; y++) {
            for (uint32_t x = 0; x < W; x++) {
                float u = (float)x / (float)W;
                float v = (float)y / (float)H;
                float wave = 0.5f + 0.5f * sinf(u * 14.0f + v * 6.0f);
                uint32_t i = (y * W + x) * 4u;
                rgba[i + 0] = (uint8_t)(45.0f + u * 185.0f);
                rgba[i + 1] = (uint8_t)(60.0f + wave * 165.0f);
                rgba[i + 2] = (uint8_t)(160.0f + (1.0f - v) * 90.0f);
                rgba[i + 3] = 255;
            }
        }
        uint32_t imgId = [gfx createImageFromRGBA8:rgba width:W height:H];
        free(rgba);
        [host registerImageId:imgId forName:@"hero-art"];

        /* Entire state-of-the-art UI written in declarative HTML + CSS, powered by pure C/Zig! */
        NSString *appHtml =
            @"<style>\n"
             "  :root {\n"
             "    --bg: oklch(0.15 0.02 258deg);\n"
             "    --panel: oklch(0.21 0.024 256deg);\n"
             "    --panel2: oklch(0.25 0.028 258deg);\n"
             "    --fg: #f8fafc;\n"
             "    --muted: #94a3b8;\n"
             "    --accent: oklch(0.62 0.21 258deg);\n"
             "  }\n"
             "  .shell { display: grid; grid-template-columns: 300px 1fr; grid-template-rows: 74px 1fr; gap: 18px; padding: 20px; width: 100%; height: 100%; background: var(--bg); color: var(--fg); }\n"
             "  .topbar { grid-column: 1 / 3; display: grid; grid-template-columns: 1fr auto auto; align-items: center; gap: 12px; padding: 14px 22px; border-radius: 18px; corner-squircle: 4.2; background: linear-gradient(105deg, oklch(0.55 0.20 262deg), oklch(0.58 0.21 312deg)); box-shadow: 0 10px 24px -4px rgba(0,0,0,0.45); }\n"
             "  .sidebar { display: grid; grid-template-columns: 1fr; gap: 12px; align-content: start; padding: 18px; border-radius: 18px; corner-squircle: 4.0; background: var(--panel); border: 1px solid rgba(255,255,255,0.12); }\n"
             "  .workspace { display: grid; grid-template-columns: 1fr 1fr; gap: 16px; align-content: start; }\n"
             "  .card { padding: 18px; border-radius: 18px; corner-squircle: 4.0; background: var(--panel); border: 1px solid rgba(255,255,255,0.12); box-shadow: 0 10px 22px -6px rgba(0,0,0,0.4); }\n"
             "  .span2 { grid-column: 1 / 3; }\n"
             "  .row { display: grid; grid-template-columns: 1fr auto; align-items: center; gap: 10px; }\n"
             "  .muted { color: var(--muted); font-size: 13px; }\n"
             "  .chip { display: inline-block; margin: 3px; background: oklch(0.32 0.08 258deg); color: #e2e8f0; padding: 4px 10px; border-radius: 999px; font-size: 12px; font-weight: 600; }\n"
             "  .cta { background: linear-gradient(135deg, oklch(0.62 0.21 255deg), oklch(0.64 0.21 305deg)); padding: 10px 18px; border-radius: 12px; corner-squircle: 4.0; font-weight: 700; transition: all 0.2s spring(24, 0.88); }\n"
             "  .cta:hover { transform: scale(1.03); }\n"
             "  .toast { position: absolute; right: 34px; bottom: 32px; width: 320px; padding: 12px 18px; border-radius: 16px; background: rgba(15, 23, 42, 0.35); border: 1px solid rgba(255,255,255,0.32); backdrop-filter: blur(12px) saturate(1.4); z-index: 40; }\n"
             "</style>\n"
             "<div class='shell'>\n"
             "  <header class='topbar'>\n"
             "    <h2 style='margin: 0;'>MetalForge HTML + CSS Engine (Zero GC)</h2>\n"
             "    <badge id='status-badge' style='background: rgba(255,255,255,0.2); color: #ffffff;'>Ready</badge>\n"
             "    <button id='deploy-btn' class='cta'>Deploy Build</button>\n"
             "  </header>\n"
             "  <aside class='sidebar'>\n"
             "    <h6>Inspector Controls</h6>\n"
             "    <label class='muted'>Workspace Name</label>\n"
             "    <input id='name-input' value='MetalForge Studio' placeholder='Project name' />\n"
             "    <div class='row'><label>GPU VSync 120Hz</label><switch id='vsync-sw' checked /></div>\n"
             "    <div class='row'><label>Knuth-Plass Wrap</label><checkbox id='kp-chk' checked /></div>\n"
             "    <label class='muted'>Animation Spring Omega</label>\n"
             "    <slider id='omega-sl' min='10' max='40' value='28' />\n"
             "    <label class='muted'>Build Pipeline Progress</label>\n"
             "    <progress value='0.78' />\n"
             "    <hr />\n"
             "    <p class='muted'>Pure Zig/C DOM, CSS parser, Grid Level 2 &amp; W3C events &mdash; zero JavaScript and zero garbage collection.</p>\n"
             "  </aside>\n"
             "  <main class='workspace'>\n"
             "    <section class='card'>\n"
             "      <h3>Automatic Typography Wrapping</h3>\n"
             "      <p class='muted'>When text overflows a container, Knuth-Plass DP automatically shifts words onto the next line and expands the grid row to fit. Even unbroken tokens like https://metalforge.dev/engine/zero-gc/typography/autowrap wrap cleanly!</p>\n"
             "    </section>\n"
             "    <section class='card'>\n"
             "      <h3>Inline-Block Tag Flow</h3>\n"
             "      <p class='muted'>Overflowing inline-block elements automatically shift onto new rows:</p>\n"
             "      <div>\n"
             "        <badge class='chip'>Zero-GC</badge>\n"
             "        <badge class='chip'>CSS Grid L2</badge>\n"
             "        <badge class='chip'>OKLCH</badge>\n"
             "        <badge class='chip'>Metal 3</badge>\n"
             "        <badge class='chip'>CoreText</badge>\n"
             "        <badge class='chip'>Knuth-Plass</badge>\n"
             "        <badge class='chip'>Quaternion SLERP</badge>\n"
             "      </div>\n"
             "    </section>\n"
             "    <section class='card span2' style='display: grid; grid-template-columns: 260px 1fr; gap: 18px; align-items: center;'>\n"
             "      <img src='hero-art' style='width: 260px; height: 150px; border-radius: 14px; corner-squircle: 4.0;' />\n"
             "      <div>\n"
             "        <h3>Native Metal Speed, Web Ergonomics</h3>\n"
             "        <pre>mf_dom_mount_html(dom, MF_DOM_INVALID, html, len);\nmf_dom_on(dom, btn, MF_EVT_CLICK, on_click, ctx);</pre>\n"
             "      </div>\n"
             "    </section>\n"
             "  </main>\n"
             "  <div class='toast'>\n"
             "    <strong style='font-size: 13px;'>Dual-Kawase Glass Toast</strong>\n"
             "    <p class='muted' style='margin: 2px 0 0 0;'>Declarative HTML + CSS rendered on Apple Silicon GPU</p>\n"
             "  </div>\n"
             "</div>\n";

        uint32_t root = [host mountHTML:appHtml];
        CHECK(root != MF_DOM_INVALID);

        /* Wire pure C event handler (replacing JavaScript!) */
        uint32_t deployBtn = mf_dom_get_by_id(host.dom, "deploy-btn");
        CHECK(deployBtn != MF_DOM_INVALID);
        mf_dom_on(host.dom, deployBtn, MF_EVT_CLICK, on_deploy_click, NULL);

        /* Focus the text input so we also test live caret rendering */
        uint32_t nameInp = mf_dom_get_by_id(host.dom, "name-input");
        mf_dom_focus(host.dom, nameInp);

        /* Initial layout, then simulate a real pointer click on #deploy-btn! */
        mf_dom_update_and_layout(host.dom, 1140.0f, 760.0f, 1.0f / 60.0f);
        MfRect btnRect = mf_dom_get_layout(host.dom, deployBtn).border_box;
        mf_dom_dispatch_mouse_down(host.dom, btnRect.x + btnRect.w * 0.5f, btnRect.y + btnRect.h * 0.5f);
        mf_dom_dispatch_mouse_up(host.dom, btnRect.x + btnRect.w * 0.5f, btnRect.y + btnRect.h * 0.5f);
        CHECK(g_btn_clicks == 1);

        /* Re-focus input for visual caret snapshot */
        mf_dom_focus(host.dom, nameInp);

        [[NSFileManager defaultManager] createDirectoryAtPath:@"zig-out/verify_shots"
                                  withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *outPng = @"zig-out/verify_shots/dom_html_app.png";
        BOOL ok = [gfx renderSnapshotToPng:outPng width:1140 height:760 dt:(1.0f / 60.0f) time:0.2];
        CHECK(ok);

        NSData *png = [NSData dataWithContentsOfFile:outPng];
        CHECK(png != nil && png.length > 20000);
        MFMetalStats st = mf_metal_get_stats(gfx);
        CHECK(st.drawCalls >= 25);
        CHECK(st.unbalancedClipPops == 0);
        printf("  [gpu] Rendered %s (%lu bytes, %u draw calls, %.2f ms cold CPU encode)\n",
               outPng.UTF8String, (unsigned long)png.length, st.drawCalls, st.lastCpuEncodeMs);

        /* Warm steady-state Metal encode check (buffers & Kawase targets already resident) */
        NSString *warmPng = @"/tmp/mf_test_dom_warm.png";
        CHECK([gfx renderSnapshotToPng:warmPng width:1140 height:760 dt:(1.0f / 60.0f) time:0.22]);
        MFMetalStats stWarm = mf_metal_get_stats(gfx);
        CHECK(stWarm.drawCalls == st.drawCalls);
        CHECK(stWarm.unbalancedClipPops == 0);
        printf("  [gpu] Warm steady-state DOM Metal encode: %.3f ms (%u draw calls)\n",
               stWarm.lastCpuEncodeMs, stWarm.drawCalls);
        [[NSFileManager defaultManager] removeItemAtPath:warmPng error:nil];

        /* Benchmark warm dirty re-layout vs clean-frame skip with real CoreText measure hook */
        double dt0 = CACurrentMediaTime();
        for (int i = 0; i < 60; i++) {
            mf_dom_set_text_cstr(host.dom, deployBtn, (i & 1) ? "Deploy A" : "Deploy B");
            mf_dom_update_and_layout(host.dom, 1140.0f, 760.0f, 1.0f / 60.0f);
        }
        double dirtyUs = (CACurrentMediaTime() - dt0) * 1e6 / 60.0;

        double ct0 = CACurrentMediaTime();
        for (int i = 0; i < 600; i++) {
            mf_dom_update_and_layout(host.dom, 1140.0f, 760.0f, 1.0f / 60.0f);
        }
        double cleanUs = (CACurrentMediaTime() - ct0) * 1e6 / 600.0;
        printf("  [perf] MFDomHost + CoreText layout: warm dirty=%.1f us/frame | clean skip=%.3f us/frame\n",
               dirtyUs, cleanUs);
        CHECK(dirtyUs < 2000.0);
        CHECK(cleanUs < 20.0);

        /* Embedded input forwarding: fast tap-to-click, outside blur, Cmd shortcut filtering & dark toggle */
        simd_float4 fullRect = simd_make_float4(0.0f, 0.0f, 1140.0f, 760.0f);
        [host updateAndRenderInRect:fullRect dark:YES dt:(1.0f / 60.0f) time:0.3];
        size_t cacheAfterDark1 = host.cssRenderer.textCacheBytes;
        CHECK(cacheAfterDark1 > 0);

        /* Steady frame with same dark=YES must NOT purge text cache */
        [host updateAndRenderInRect:fullRect dark:YES dt:(1.0f / 60.0f) time:0.32];
        CHECK(host.cssRenderer.textCacheBytes == cacheAfterDark1);

        /* Toggle dark:NO -> purges stale cache & re-renders cleanly */
        [host updateAndRenderInRect:fullRect dark:NO dt:(1.0f / 60.0f) time:0.34];
        CHECK(host.cssRenderer.textCacheBytes > 0);
        [host updateAndRenderInRect:fullRect dark:YES dt:(1.0f / 60.0f) time:0.36];

        /* Fast tap-to-click on #deploy-btn through MFDomHost forwarders */
        MfRect btnR2 = mf_dom_get_layout(host.dom, deployBtn).border_box;
        NSPoint btnCenter = NSMakePoint(btnR2.x + btnR2.w * 0.5f, btnR2.y + btnR2.h * 0.5f);
        CHECK([host handleMouseDownAt:btnCenter] == YES);
        CHECK([host handleMouseUpAt:btnCenter] == YES);
        CHECK(g_btn_clicks == 2);

        /* Outside click blurs focused <input>; mouse move outside when nothing hovered returns NO */
        mf_dom_focus(host.dom, nameInp);
        CHECK([host hasFocusedTextInput] == YES);
        CHECK([host handleMouseDownAt:NSMakePoint(1500.0, 900.0)] == NO);
        CHECK([host hasFocusedTextInput] == NO);
        CHECK([host handleMouseMovedAt:NSMakePoint(1500.0, 900.0)] == NO);

        /* Keyboard filtering in focused <input>: ignore Cmd+Q & fn keys, accept printable & Cmd+C/V */
        mf_dom_focus(host.dom, nameInp);
        CHECK([host hasFocusedTextInput] == YES);
        mf_dom_set_value_str(host.dom, nameInp, "Hi", 2);

        NSEvent *cmdQ = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                                    modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:0
                                          context:nil characters:@"q" charactersIgnoringModifiers:@"q"
                                        isARepeat:NO keyCode:12];
        [host handleKeyDownEvent:cmdQ];
        size_t vlen = 0;
        const char *vstr = mf_dom_get_value_str(host.dom, nameInp, &vlen);
        CHECK(vlen == 2 && strncmp(vstr, "Hi", 2) == 0); /* Cmd+Q must NOT type 'q' */

        unichar fnCh = 0xF700;
        NSString *fnStr = [NSString stringWithCharacters:&fnCh length:1];
        NSEvent *fnEvt = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                                     modifierFlags:0 timestamp:0 windowNumber:0
                                           context:nil characters:fnStr charactersIgnoringModifiers:fnStr
                                         isARepeat:NO keyCode:126];
        [host handleKeyDownEvent:fnEvt];
        vstr = mf_dom_get_value_str(host.dom, nameInp, &vlen);
        CHECK(vlen == 2 && strncmp(vstr, "Hi", 2) == 0); /* Function key must NOT insert glyph */

        NSEvent *bangEvt = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                                       modifierFlags:0 timestamp:0 windowNumber:0
                                             context:nil characters:@"!" charactersIgnoringModifiers:@"!"
                                           isARepeat:NO keyCode:18];
        CHECK([host handleKeyDownEvent:bangEvt] == YES);
        vstr = mf_dom_get_value_str(host.dom, nameInp, &vlen);
        CHECK(vlen == 3 && strncmp(vstr, "Hi!", 3) == 0);

        NSEvent *cmdC = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                                    modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:0
                                          context:nil characters:@"c" charactersIgnoringModifiers:@"c"
                                        isARepeat:NO keyCode:8];
        NSEvent *cmdV = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                                    modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:0
                                          context:nil characters:@"v" charactersIgnoringModifiers:@"v"
                                        isARepeat:NO keyCode:9];
        CHECK([host handleKeyDownEvent:cmdC] == YES);
        CHECK([host handleKeyDownEvent:cmdV] == YES);
        vstr = mf_dom_get_value_str(host.dom, nameInp, &vlen);
        CHECK(vlen == 6 && strncmp(vstr, "Hi!Hi!", 6) == 0);

        /* Trackpad momentum scroll phases & latching on <scroll> container */
        [host unregisterImageForName:@"hero-art"];
        [host resetDocument];
        CHECK(host.cssRenderer.textCacheBytes == 0);

        NSString *scrollHtml =
            @"<div style='width: 100%; height: 100%; padding: 10px;'>\n"
             "  <scroll id='scroller' style='width: 300px; height: 120px;'>\n"
             "    <div style='height: 600px; background: #1e293b;'>Tall Scrollable Content</div>\n"
             "  </scroll>\n"
             "</div>\n";
        CHECK([host mountHTML:scrollHtml] != MF_DOM_INVALID);
        simd_float4 subRect = simd_make_float4(50.0f, 50.0f, 400.0f, 260.0f);
        [host updateAndRenderInRect:subRect dark:YES dt:(1.0f / 60.0f) time:0.4];
        uint32_t scroller = mf_dom_get_by_id(host.dom, "scroller");
        CHECK(scroller != MF_DOM_INVALID);

        NSPoint insideScroll = NSMakePoint(120.0, 110.0);
        NSPoint outsideHost  = NSMakePoint(10.0, 10.0);
        float sx = 0.0f, sy = 0.0f;

        /* MayBegin / zero-delta phase markers do not move scroll */
        [host handleScrollDeltaX:0.0 deltaY:0.0 precise:YES phase:NSEventPhaseMayBegin momentumPhase:NSEventPhaseNone at:insideScroll];
        mf_dom_get_scroll(host.dom, scroller, &sx, &sy);
        CHECK(fabsf(sy) < 0.01f);

        /* Active trackpad scroll inside <scroll> latches & scrolls down */
        CHECK([host handleScrollDeltaX:0.0 deltaY:-35.0 precise:YES phase:NSEventPhaseBegan momentumPhase:NSEventPhaseNone at:insideScroll] == YES);
        CHECK([host handleScrollDeltaX:0.0 deltaY:-25.0 precise:YES phase:NSEventPhaseChanged momentumPhase:NSEventPhaseNone at:insideScroll] == YES);
        mf_dom_get_scroll(host.dom, scroller, &sx, &sy);
        float syAfterTouch = sy;
        CHECK(syAfterTouch > 40.0f);

        /* Momentum continues scrolling even when cursor drifts outside host rect */
        [host handleScrollDeltaX:0.0 deltaY:0.0 precise:YES phase:NSEventPhaseEnded momentumPhase:NSEventPhaseNone at:outsideHost];
        CHECK([host handleScrollDeltaX:0.0 deltaY:-20.0 precise:YES phase:NSEventPhaseNone momentumPhase:NSEventPhaseChanged at:outsideHost] == YES);
        mf_dom_get_scroll(host.dom, scroller, &sx, &sy);
        CHECK(sy > syAfterTouch + 10.0f);

        /* After momentum ends, external momentum outside host rect MUST be ignored */
        [host handleScrollDeltaX:0.0 deltaY:0.0 precise:YES phase:NSEventPhaseNone momentumPhase:NSEventPhaseEnded at:outsideHost];
        float syEnded = sy;
        CHECK([host handleScrollDeltaX:0.0 deltaY:-40.0 precise:YES phase:NSEventPhaseNone momentumPhase:NSEventPhaseChanged at:outsideHost] == NO);
        mf_dom_get_scroll(host.dom, scroller, &sx, &sy);
        CHECK(fabsf(sy - syEnded) < 0.01f);

        /* Discrete wheel scales cleanly inside <scroll> */
        CHECK([host handleScrollDeltaX:0.0 deltaY:-2.0 precise:NO phase:NSEventPhaseNone momentumPhase:NSEventPhaseNone at:insideScroll] == YES);
        mf_dom_get_scroll(host.dom, scroller, &sx, &sy);
        CHECK(sy > syEnded + 30.0f);

        /* Regression: Cmd+V paste into >= 1536B textarea must NOT wipe existing content,
         * and negative-scale / rotated ancestor overflow clips must not miscull interactive chrome. */
        [host resetDocument];
        NSString *regHtml =
            @"<div style='width: 100%; height: 100%; padding: 20px;'>\n"
             "  <textarea id='big-ta' style='width: 300px; height: 80px;'></textarea>\n"
             "  <div style='overflow: hidden; transform: scaleX(-1) rotate(12deg); width: 220px; height: 80px; padding: 12px; background: #1e293b;'>\n"
             "    <switch id='flip-sw' checked />\n"
             "    <slider id='flip-sl' min='0' max='100' value='50' />\n"
             "  </div>\n"
             "</div>\n";
        CHECK([host mountHTML:regHtml] != MF_DOM_INVALID);
        uint32_t bigTa = mf_dom_get_by_id(host.dom, "big-ta");
        CHECK(bigTa != MF_DOM_INVALID);
        char bigInit[2001];
        memset(bigInit, 'A', 2000);
        bigInit[2000] = '\0';
        mf_dom_set_value_str(host.dom, bigTa, bigInit, 2000);
        size_t maxNodeText = 0;
        mf_dom_get_value_str(host.dom, bigTa, &maxNodeText);
        CHECK(maxNodeText >= 255);
        mf_dom_focus(host.dom, bigTa);
        mf_clipboard_set("XYZ");
        CHECK([host handleKeyDownEvent:cmdV] == YES);
        size_t afterFullLen = 0;
        const char *afterFull = mf_dom_get_value_str(host.dom, bigTa, &afterFullLen);
        CHECK(afterFull != NULL && afterFullLen == maxNodeText && afterFull[0] == 'A');

        /* Near-full textarea paste appends cleanly without wiping prefix */
        size_t nearFullLen = maxNodeText > 10 ? (maxNodeText - 5) : 4;
        mf_dom_set_value_str(host.dom, bigTa, bigInit, nearFullLen);
        CHECK([host handleKeyDownEvent:cmdV] == YES);
        size_t afterNearLen = 0;
        const char *afterNear = mf_dom_get_value_str(host.dom, bigTa, &afterNearLen);
        CHECK(afterNear != NULL && afterNearLen == nearFullLen + 3 &&
              afterNear[0] == 'A' &&
              strncmp(afterNear + nearFullLen, "XYZ", 3) == 0);

        NSString *regPng = @"/tmp/mf_test_dom_reg.png";
        CHECK([gfx renderSnapshotToPng:regPng width:480 height:320 dt:(1.0f / 60.0f) time:0.5]);
        MFMetalStats stReg = mf_metal_get_stats(gfx);
        CHECK(stReg.drawCalls >= 4);
        CHECK(stReg.unbalancedClipPops == 0);
        [[NSFileManager defaultManager] removeItemAtPath:regPng error:nil];

        [host purgeCaches];
        CHECK(host.cssRenderer.textCacheBytes == 0);

        /* =================================================================
         * Unified <mf-*> Native Elements Rendering, Interaction, A11y &
         * Strict Zero-Leak Verification (All 18 MF_TAG_MF_* Elements)
         * ================================================================= */
        [host resetDocument];
        NSString *mfHtml =
            @"<style>\n"
             "  .grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 10px; padding: 12px; width: 100%; height: 100%; background: var(--mf-bg, #0f172a); color: var(--mf-text, #f8fafc); }\n"
             "  .panel { background: var(--mf-surface, #1e293b); border: 1px solid var(--mf-border, rgba(255,255,255,0.14)); border-radius: 10px; padding: 8px; }\n"
             "</style>\n"
             "<div class='grid'>\n"
             "  <div class='panel'>\n"
             "    <mf-svg id='svg-icon' icon='sparkles' style='width: 28px; height: 28px; color: #38bdf8;' />\n"
             "    <mf-svg id='svg-path' path='M4 12 L10 18 L20 6' viewbox='0 0 24 24' stroke-width='2.2' style='width: 28px; height: 28px; color: #34d399;' />\n"
             "    <mf-color-wheel id='cw' lightness='0.72' chroma='0.20' hue='210' wheel-style='0' style='width: 110px; height: 110px;' />\n"
             "  </div>\n"
             "  <div class='panel'>\n"
             "    <mf-canvas id='cv' seed='demo' style='width: 100%; height: 130px;' />\n"
             "  </div>\n"
             "  <div class='panel'>\n"
             "    <mf-chart id='ch-spark' type='sparkline' data='10,40,25,80,65,95' style='height: 62px; min-height: 60px;' />\n"
             "    <mf-chart id='ch-donut' type='donut' data='40,35,25' labels='GPU,Zig,DOM' style='height: 70px; min-height: 64px;' />\n"
             "  </div>\n"
             "  <div class='panel'>\n"
             "    <mf-chart id='ch-line' type='line' title='Attached Line' style='height: 66px; min-height: 60px;' />\n"
             "    <mf-chart id='ch-ohlc' type='candlestick' style='height: 66px; min-height: 60px;' />\n"
             "  </div>\n"
             "  <div class='panel'>\n"
             "    <mf-chart id='ch-bar' type='bar' data='14,32,21,44' labels='A,B,C,D' style='height: 66px; min-height: 60px;' />\n"
             "    <mf-spectrum id='spec' style='height: 66px; min-height: 60px;' />\n"
             "  </div>\n"
             "  <div class='panel'>\n"
             "    <mf-oscilloscope id='osc' style='height: 66px; min-height: 60px;' />\n"
             "    <mf-node-graph id='ng' style='height: 80px; min-height: 76px;' />\n"
             "  </div>\n"
             "  <div class='panel'>\n"
             "    <mf-code-editor id='ed' lang='zig' value='pub fn main() void {\n    return;\n}' style='height: 110px; min-height: 96px;' />\n"
             "  </div>\n"
             "  <div class='panel' style='position: relative;'>\n"
             "    <mf-xpbd id='xp' links='10' style='width: 100%; height: 110px; min-height: 96px;' />\n"
             "    <mf-particles id='pt' style='position: absolute; top: 8px; left: 8px; width: 220px; height: 110px;' />\n"
             "  </div>\n"
             "  <div class='panel'>\n"
             "    <mf-split-pane id='sp' direction='horizontal' ratio='0.5' style='width: 100%; height: 48px; min-height: 44px;'>\n"
             "      <div id='sp-a' style='background: #334155;'>A</div>\n"
             "      <div id='sp-b' style='background: #475569;'>B</div>\n"
             "    </mf-split-pane>\n"
             "    <mf-virtual-list id='vl' row-height='24' item-count='100000' style='width: 100%; height: 64px; min-height: 56px;' />\n"
             "  </div>\n"
             "  <mf-perf-hud id='hud' style='width: 240px; height: 44px;' />\n"
             "  <mf-safety-badge id='sb' style='width: 256px; height: 26px;' />\n"
             "  <span id='sig-lbl'>Init</span>\n"
             "  <mf-modal id='mod' open style='left: 440px; bottom: 20px; width: 220px; height: 56px; min-height: 48px;'>Modal</mf-modal>\n"
             "  <mf-drawer id='drw' style='right: 0px; top: 0px; width: 220px; height: 180px;'>Drawer</mf-drawer>\n"
             "  <mf-toast id='tst' open style='left: 40px; bottom: 20px;'>Toast</mf-toast>\n"
             "  <mf-palette id='pal' style='left: 300px; top: 60px; width: 280px; height: 120px;'>Palette</mf-palette>\n"
             "</div>\n";
        CHECK([host mountHTML:mfHtml] != MF_DOM_INVALID);

        /* Theme presets + OKLCH seed + reactive signal binding + toast overlay */
        CHECK([host applyThemePreset:MF_STYLE_LIQUID_GLASS] == YES);
        CHECK([host applyOklchSeedHue:235.0f chroma:0.20f dark:YES basePreset:MF_STYLE_LIQUID_GLASS] == YES);
        [host pushToast:@"Native <mf-*> tools online" accentHex:0x10B981u duration:2.0f];

        MfSignalStore *sigStore = mf_dom_signal_store_create();
        CHECK(sigStore != NULL);
        MfSignalId sigVal = mf_dom_signal_create_f32(sigStore, 42.0f);
        uint32_t sigLbl = mf_dom_get_by_id(host.dom, "sig-lbl");
        CHECK(mf_dom_bind_signal_text(host.dom, sigLbl, sigStore, sigVal, "FPS=", "") == true);
        CHECK([host syncSignals] == 1u);
        size_t slen = 0;
        const char *stxt = mf_dom_get_text(host.dom, sigLbl, &slen);
        CHECK(stxt != NULL && strncmp(stxt, "FPS=42", 6) == 0);

        /* Attach structured charts & virtual-list block renderer */
        const float lineVals[6] = { 12.0f, 34.0f, 28.0f, 66.0f, 58.0f, 88.0f };
        MfDomChartSeries lser = { .name = "Throughput", .values = lineVals, .count = 6u, .color = mf_rgba(0x38BDF8, 1.0f), .fill_area = true };
        CHECK([host setChartLineSeries:&lser count:1u forNodeId:mf_dom_get_by_id(host.dom, "ch-line")] == YES);

        const MfOhlcBar ohlc[4] = {
            { 100.0f, 108.0f, 97.0f, 105.0f, 1200.0f },
            { 105.0f, 112.0f, 101.0f, 103.0f, 950.0f },
            { 103.0f, 115.0f, 102.0f, 114.0f, 1800.0f },
            { 114.0f, 118.0f, 109.0f, 116.0f, 1400.0f }
        };
        CHECK([host setChartCandles:ohlc count:4u forNodeId:mf_dom_get_by_id(host.dom, "ch-ohlc")] == YES);

        __block uint32_t vlRenderedRows = 0u;
        __block uint32_t vlMaxRowIdx = 0u;
        uint32_t vlId = mf_dom_get_by_id(host.dom, "vl");
        CHECK([host setVirtualListRenderer:^(MFMetalContext *ctx, uint32_t rowIndex, simd_float4 rowRect, BOOL hovered, BOOL selected) {
            (void)hovered; (void)selected;
            vlRenderedRows++;
            if (rowIndex > vlMaxRowIdx) vlMaxRowIdx = rowIndex;
            [ctx drawRoundedRect:rowRect fill:mf_rgba(0x38BDF8, 0.12f) border:simd_make_float4(0)
                          radius:3.0f borderWidth:0.0f clip:mf_no_clip() overlay:YES];
        } forNodeId:vlId] == YES);

        /* Render full 18-tag GPU snapshot */
        NSString *mfPng = @"zig-out/verify_shots/dom_mf_tools.png";
        CHECK([gfx renderSnapshotToPng:mfPng width:1140 height:760 dt:(1.0f / 60.0f) time:0.6]);
        MFMetalStats stMf = mf_metal_get_stats(gfx);
        CHECK(stMf.drawCalls >= 20u);
        CHECK(stMf.vecTriangles > 0u);
        CHECK(stMf.unbalancedClipPops == 0u);
        CHECK(vlRenderedRows > 0u && vlRenderedRows < 20u); /* O(visible) out of 100,000! */

        /* Verify VoiceOver a11y sync covers <mf-*> nodes cleanly */
        MfA11yTree a11yTree;
        mf_a11y_init(&a11yTree);
        uint32_t a11yCount = [host syncAccessibilityToTree:&a11yTree];
        CHECK(a11yCount >= 12u);
        uint32_t cwId = mf_dom_get_by_id(host.dom, "cw");
        uint32_t edId = mf_dom_get_by_id(host.dom, "ed");
        uint32_t modId = mf_dom_get_by_id(host.dom, "mod");
        int cwA11y = mf_a11y_find_by_id(&a11yTree, (uint64_t)cwId + 1u);
        int edA11y = mf_a11y_find_by_id(&a11yTree, (uint64_t)edId + 1u);
        int modA11y = mf_a11y_find_by_id(&a11yTree, (uint64_t)modId + 1u);
        CHECK(cwA11y >= 0 && a11yTree.nodes[cwA11y].role == MF_A11Y_SLIDER);
        CHECK(edA11y >= 0 && a11yTree.nodes[edA11y].role == MF_A11Y_TEXT_FIELD);
        CHECK(modA11y >= 0 && a11yTree.nodes[modA11y].role == MF_A11Y_DIALOG);

        /* Verify overlay close -> re-open -> close lifecycle restores visibility & opacity cleanly */
        mf_dom_remove_attr(host.dom, modId, "open");
        [host updateAndRenderInRect:simd_make_float4(0, 0, 1140, 760) dark:YES dt:(1.0f / 60.0f) time:0.62];
        MfCssLayoutResult modClosedLr = mf_dom_get_layout(host.dom, modId);
        CHECK(modClosedLr.visible == false);
        CHECK(modClosedLr.resolved_opacity <= 0.01f);

        mf_dom_set_attr(host.dom, modId, "open", "true");
        [host updateAndRenderInRect:simd_make_float4(0, 0, 1140, 760) dark:YES dt:(1.0f / 60.0f) time:0.64];
        MfCssLayoutResult modReopenLr = mf_dom_get_layout(host.dom, modId);
        CHECK(modReopenLr.visible == true);
        CHECK(modReopenLr.resolved_opacity >= 0.99f);

        /* Close modal before pointer interaction tests so hit-tests target underlying tools */
        mf_dom_remove_attr(host.dom, modId, "open");
        [host updateAndRenderInRect:simd_make_float4(0, 0, 1140, 760) dark:YES dt:(1.0f / 60.0f) time:0.65];
        CHECK(mf_dom_get_layout(host.dom, modId).visible == false);

        /* 1. Color wheel drag updates hue (`value_f32` + `hue` attr) & emits bubbling MF_EVT_INPUT */
        NativeInputRec cwRec = { 0 };
        NativeInputRec rootRec = { 0 };
        uint32_t mfRootId = mf_dom_root(host.dom);
        CHECK(mf_dom_on(host.dom, cwId, MF_EVT_INPUT, on_native_input, &cwRec));
        CHECK(mf_dom_on(host.dom, mfRootId, MF_EVT_INPUT, on_native_input, &rootRec));
        MfRect cwR = mf_dom_get_layout(host.dom, cwId).content_box;
        NSPoint cwDragPt = NSMakePoint(cwR.x + cwR.w * 0.5f, cwR.y + cwR.h * 0.88f);
        CHECK([host handleMouseDownAt:NSMakePoint(cwR.x + cwR.w * 0.85f, cwR.y + cwR.h * 0.5f)] == YES);
        CHECK([host handleMouseDraggedAt:cwDragPt] == YES);
        CHECK([host handleMouseUpAt:cwDragPt] == YES);
        float newHue = mf_dom_get_value_f32(host.dom, cwId);
        CHECK(newHue > 70.0f && newHue < 110.0f);
        const char *hueAttr = mf_dom_get_attr(host.dom, cwId, "hue");
        CHECK(hueAttr != NULL && fabsf(strtof(hueAttr, NULL) - newHue) < 1.0f);
        CHECK(cwRec.count >= 3u);
        CHECK(cwRec.last_target == cwId && cwRec.last_current == cwId);
        CHECK(fabsf(cwRec.last_val - newHue) < 1e-3f);
        CHECK(fabsf(cwRec.last_x - (float)cwDragPt.x) < 1e-3f && fabsf(cwRec.last_y - (float)cwDragPt.y) < 1e-3f);
        CHECK(rootRec.count >= 3u && rootRec.last_target == cwId && rootRec.last_current == mfRootId);
        mf_dom_off(host.dom, cwId, MF_EVT_INPUT);
        mf_dom_off(host.dom, mfRootId, MF_EVT_INPUT);

        /* 2. Canvas pointer drag adds stroke & scroll wheel zooms */
        uint32_t cvId = mf_dom_get_by_id(host.dom, "cv");
        MfCanvas *cvPtr = (MfCanvas *)mf_dom_get_node_data(host.dom, cvId, MF_DOM_TOOL_KIND_CANVAS);
        CHECK(cvPtr != NULL);
        uint32_t strokesBefore = mf_dom_canvas_stroke_count(cvPtr);
        MfRect cvR = mf_dom_get_layout(host.dom, cvId).padding_box;
        CHECK([host handleMouseDownAt:NSMakePoint(cvR.x + 20.0f, cvR.y + 20.0f) pressure:0.8f] == YES);
        CHECK([host handleMouseDraggedAt:NSMakePoint(cvR.x + 70.0f, cvR.y + 50.0f) pressure:0.9f] == YES);
        CHECK([host handleMouseUpAt:NSMakePoint(cvR.x + 70.0f, cvR.y + 50.0f)] == YES);
        CHECK(mf_dom_canvas_stroke_count(cvPtr) == strokesBefore + 1u);
        float zoomBefore = mf_canvas_get_camera(cvPtr).zoom;
        CHECK([host handleScrollDeltaX:0.0 deltaY:3.0 precise:NO phase:NSEventPhaseNone momentumPhase:NSEventPhaseNone
                                    at:NSMakePoint(cvR.x + 40.0f, cvR.y + 40.0f)] == YES);
        CHECK(mf_canvas_get_camera(cvPtr).zoom > zoomBefore);

        /* 3. XPBD click impulses particles + Particles click & programmatic spawn */
        uint32_t xpId = mf_dom_get_by_id(host.dom, "xp");
        uint32_t ptId = mf_dom_get_by_id(host.dom, "pt");
        MfXpbdWorld *xpW = (MfXpbdWorld *)mf_dom_get_node_data(host.dom, xpId, MF_DOM_TOOL_KIND_XPBD);
        CHECK(xpW != NULL && xpW->particle_count == 10u);
        MfRect xpR = mf_dom_get_layout(host.dom, xpId).padding_box;
        NSPoint xpPt = NSMakePoint(xpR.x + xpR.w * 0.5f, xpR.y + xpR.h * 0.5f);
        CHECK([host handleMouseDownAt:xpPt] == YES);
        CHECK([host handleMouseUpAt:xpPt] == YES);
        CHECK([host spawnParticlesAt:simd_make_float2((float)xpPt.x, (float)xpPt.y) forNodeId:ptId confetti:YES] == YES);
        CHECK([host spawnRippleAt:simd_make_float2((float)xpPt.x, (float)xpPt.y) forNodeId:ptId] == YES);

        /* 4. Split-pane drag adjusts ratio, updates CSS Grid children & emits MF_EVT_INPUT */
        uint32_t spId = mf_dom_get_by_id(host.dom, "sp");
        uint32_t spA  = mf_dom_get_by_id(host.dom, "sp-a");
        NativeInputRec spRec = { 0 };
        CHECK(mf_dom_on(host.dom, spId, MF_EVT_INPUT, on_native_input, &spRec));
        MfRect spR = mf_dom_get_layout(host.dom, spId).content_box;
        float spAWBefore = mf_dom_get_layout(host.dom, spA).border_box.w;
        NSPoint divMid = NSMakePoint(spR.x + spR.w * 0.5f, spR.y + spR.h * 0.5f);
        NSPoint divDst = NSMakePoint(spR.x + spR.w * 0.72f, spR.y + spR.h * 0.5f);
        CHECK([host handleMouseDownAt:divMid] == YES);
        CHECK([host handleMouseDraggedAt:divDst] == YES);
        CHECK([host handleMouseUpAt:divDst] == YES);
        float spRatio = mf_dom_get_value_f32(host.dom, spId);
        CHECK(spRatio > 0.65f && spRatio < 0.80f);
        CHECK(spRec.count >= 3u && spRec.last_target == spId && fabsf(spRec.last_val - spRatio) < 1e-3f);
        mf_dom_off(host.dom, spId, MF_EVT_INPUT);
        [host updateAndRenderInRect:simd_make_float4(0, 0, 1140, 760) dark:YES dt:(1.0f / 60.0f) time:0.70];
        CHECK(mf_dom_get_layout(host.dom, spA).border_box.w > spAWBefore + 10.0f);

        /* 5. Code editor click focus + typing + enter + backspace */
        MfTextBuffer *edBuf = (MfTextBuffer *)mf_dom_get_node_data(host.dom, edId, MF_DOM_TOOL_KIND_EDITOR);
        CHECK(edBuf != NULL && mf_dom_editor_len(edBuf) > 10u);
        MfRect edR = mf_dom_get_layout(host.dom, edId).border_box;
        CHECK([host handleMouseDownAt:NSMakePoint(edR.x + 50.0f, edR.y + 14.0f)] == YES);
        CHECK([host handleMouseUpAt:NSMakePoint(edR.x + 50.0f, edR.y + 14.0f)] == YES);
        CHECK([host hasFocusedTextInput] == YES);
        size_t edLen0 = mf_dom_editor_len(edBuf);
        NSEvent *typeZ = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                                     modifierFlags:0 timestamp:0 windowNumber:0
                                           context:nil characters:@"Z" charactersIgnoringModifiers:@"z"
                                         isARepeat:NO keyCode:6];
        NSEvent *keyEnt = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                                      modifierFlags:0 timestamp:0 windowNumber:0
                                            context:nil characters:@"\r" charactersIgnoringModifiers:@"\r"
                                          isARepeat:NO keyCode:36];
        NSEvent *keyBs = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                                     modifierFlags:0 timestamp:0 windowNumber:0
                                           context:nil characters:@"\x7f" charactersIgnoringModifiers:@"\x7f"
                                         isARepeat:NO keyCode:51];
        CHECK([host handleKeyDownEvent:typeZ] == YES);
        CHECK(mf_dom_editor_len(edBuf) == edLen0 + 1u);
        CHECK([host handleKeyDownEvent:keyEnt] == YES);
        CHECK(mf_dom_editor_len(edBuf) == edLen0 + 2u);
        CHECK([host handleKeyDownEvent:keyBs] == YES);
        CHECK(mf_dom_editor_len(edBuf) == edLen0 + 1u);

        /* 6. Virtual list scroll advances visible range cleanly */
        MfRect vlR = mf_dom_get_layout(host.dom, vlId).padding_box;
        CHECK([host handleScrollDeltaX:0.0 deltaY:-240.0 precise:YES phase:NSEventPhaseBegan momentumPhase:NSEventPhaseNone
                                    at:NSMakePoint(vlR.x + 20.0f, vlR.y + 20.0f)] == YES);
        vlMaxRowIdx = 0u;
        [host updateAndRenderInRect:simd_make_float4(0, 0, 1140, 760) dark:YES dt:(1.0f / 60.0f) time:0.75];
        CHECK(vlMaxRowIdx >= 8u);

        /* 7. Node graph node drag & port-to-port wire creation */
        uint32_t ngId = mf_dom_get_by_id(host.dom, "ng");
        MfNodeGraph *ngPtr = (MfNodeGraph *)mf_dom_get_node_data(host.dom, ngId, MF_DOM_TOOL_KIND_GRAPH);
        CHECK(ngPtr != NULL && ngPtr->node_count >= 3u);
        MfRect ngR = mf_dom_get_layout(host.dom, ngId).padding_box;
        float ngX0 = ngPtr->nodes[0].x;
        NSPoint n0Pt = NSMakePoint(ngR.x + ngPtr->nodes[0].x + 20.0f, ngR.y + ngPtr->nodes[0].y + 12.0f);
        CHECK([host handleMouseDownAt:n0Pt] == YES);
        CHECK([host handleMouseDraggedAt:NSMakePoint(n0Pt.x + 25.0f, n0Pt.y + 8.0f)] == YES);
        CHECK([host handleMouseUpAt:NSMakePoint(n0Pt.x + 25.0f, n0Pt.y + 8.0f)] == YES);
        CHECK(fabsf(ngPtr->nodes[0].x - ngX0) > 10.0f);

        /* Wire creation: connect node 0 output port -> node 2 input port (valid DAG edge!) */
        int32_t extraOut = mf_dom_graph_add_port(ngPtr, 0u, MF_PORT_OUTPUT, 2u, ngPtr->nodes[0].w, 18.0f);
        int32_t extraIn  = mf_dom_graph_add_port(ngPtr, 2u, MF_PORT_INPUT,  2u, 0.0f, 18.0f);
        CHECK(extraOut >= 0 && extraIn >= 0);
        uint32_t edgesBefore = ngPtr->edge_count;
        float ox0 = 0.0f, oy0 = 0.0f, ix1 = 0.0f, iy1 = 0.0f;
        CHECK(mf_graph_port_world_pos(ngPtr, (uint32_t)extraOut, &ox0, &oy0));
        CHECK(mf_graph_port_world_pos(ngPtr, (uint32_t)extraIn, &ix1, &iy1));
        NSPoint pOut = NSMakePoint(ngR.x + ox0, ngR.y + oy0);
        NSPoint pMid = NSMakePoint(ngR.x + (ox0 + ix1) * 0.5f, ngR.y + (oy0 + iy1) * 0.5f);
        NSPoint pIn  = NSMakePoint(ngR.x + ix1, ngR.y + iy1);
        CHECK([host handleMouseDownAt:pOut] == YES);
        CHECK([host handleMouseDraggedAt:pMid] == YES);
        /* Render mid-drag Bezier wire preview to ensure zero unbalanced clips */
        [host updateAndRenderInRect:simd_make_float4(0, 0, 1140, 760) dark:YES dt:(1.0f / 60.0f) time:0.78];
        CHECK([host handleMouseUpAt:pIn] == YES);
        CHECK(ngPtr->edge_count == edgesBefore + 1u);

        /* =================================================================
         * Stage 3 Native Depth: Momentum Scroll Physics, Cursor Adaptation,
         * Code Editor Nav/Undo/Clipboard/Scroll, Canvas Attrs/Pinch/Undo,
         * Spotlight <mf-palette>, and <mf-modal>/<mf-drawer> Dismissal
         * ================================================================= */
        mf_dom_unbind_signals(host.dom, sigLbl);
        mf_dom_signal_store_destroy(sigStore);
        [host resetDocument];

        NSString *v2Html =
            @"<div style='display: grid; grid-template-columns: 320px 1fr; gap: 12px; padding: 14px; width: 100%; height: 100%; background: #0f172a; color: #f8fafc;'>\n"
             "  <div style='display: grid; gap: 8px; align-content: start;'>\n"
             "    <button id='v2-btn' style='height: 32px;'>Action</button>\n"
             "    <button id='v2-dis' disabled style='height: 32px;'>Disabled</button>\n"
             "    <input id='v2-inp' value='abc' style='height: 30px;' />\n"
             "    <mf-color-wheel id='v2-cw' lightness='0.72' chroma='0.20' hue='180' style='width: 72px; height: 72px;' />\n"
             "    <mf-split-pane id='v2-sp' direction='horizontal' ratio='0.5' style='width: 100%; height: 42px;'>\n"
             "      <div style='background: #1e293b;'>L</div>\n"
             "      <div style='background: #334155;'>R</div>\n"
             "    </mf-split-pane>\n"
             "    <scroll id='v2-sc' style='width: 100%; height: 120px; background: #1e293b;'>\n"
             "      <div style='height: 900px;'>Long Momentum Scroll Content</div>\n"
             "    </scroll>\n"
             "    <mf-virtual-list id='v2-vl' row-height='24' item-count='5000' style='width: 100%; height: 110px;' />\n"
             "  </div>\n"
             "  <div style='display: grid; grid-template-rows: 220px 1fr; gap: 10px;'>\n"
             "    <mf-canvas id='v2-cv' tool='rect' color='#ff5500' brush-size='9.5' style='width: 100%; height: 220px;' />\n"
             "    <mf-code-editor id='v2-ed' lang='zig' style='width: 100%; height: 200px;' />\n"
             "  </div>\n"
             "  <mf-modal id='v2-mod' style='position: absolute; left: 360px; top: 200px; width: 320px; height: 140px;'>Modal Body</mf-modal>\n"
             "  <mf-drawer id='v2-drw' style='position: absolute; right: 0px; top: 0px; width: 260px; height: 500px;'>Drawer Body</mf-drawer>\n"
             "  <mf-palette id='v2-pal' style='position: absolute; left: 300px; top: 80px; width: 420px; height: 240px;' />\n"
             "</div>\n";
        CHECK([host mountHTML:v2Html] != MF_DOM_INVALID);

        /* Seed multi-line text in <mf-code-editor> (24 lines for smooth vertical scroll) */
        uint32_t v2Ed = mf_dom_get_by_id(host.dom, "v2-ed");
        CHECK(v2Ed != MF_DOM_INVALID);
        NSMutableString *longCode = [NSMutableString stringWithString:@"alpha beta\nsecond line\nthird line\n"];
        for (int li = 4; li <= 24; li++) {
            [longCode appendFormat:@"const line_%d: u32 = %d;\n", li, li * 10];
        }
        mf_dom_set_text_cstr(host.dom, v2Ed, longCode.UTF8String);

        simd_float4 v2Rect = simd_make_float4(0.0f, 0.0f, 1140.0f, 760.0f);
        [host updateAndRenderInRect:v2Rect dark:YES dt:(1.0f / 60.0f) time:1.0];

        /* A. Automatic macOS Cursor Adaptation + Reset on Leave */
        uint32_t v2Btn = mf_dom_get_by_id(host.dom, "v2-btn");
        uint32_t v2Dis = mf_dom_get_by_id(host.dom, "v2-dis");
        uint32_t v2Inp = mf_dom_get_by_id(host.dom, "v2-inp");
        uint32_t v2Cw  = mf_dom_get_by_id(host.dom, "v2-cw");
        uint32_t v2Sp  = mf_dom_get_by_id(host.dom, "v2-sp");
        uint32_t v2Cv  = mf_dom_get_by_id(host.dom, "v2-cv");
        MfRect rBtn = mf_dom_get_layout(host.dom, v2Btn).border_box;
        MfRect rDis = mf_dom_get_layout(host.dom, v2Dis).border_box;
        MfRect rInp = mf_dom_get_layout(host.dom, v2Inp).border_box;
        MfRect rCw  = mf_dom_get_layout(host.dom, v2Cw).border_box;
        MfRect rSp  = mf_dom_get_layout(host.dom, v2Sp).content_box;
        MfRect rCv  = mf_dom_get_layout(host.dom, v2Cv).padding_box;
        MfRect rEd  = mf_dom_get_layout(host.dom, v2Ed).border_box;

        [host handleMouseMovedAt:NSMakePoint(rBtn.x + rBtn.w * 0.5f, rBtn.y + rBtn.h * 0.5f)];
        CHECK(host.activeCursor == MF_CSS_CURSOR_POINTER);
        [host handleMouseMovedAt:NSMakePoint(rDis.x + rDis.w * 0.5f, rDis.y + rDis.h * 0.5f)];
        CHECK(host.activeCursor == MF_CSS_CURSOR_NOT_ALLOWED);
        [host handleMouseMovedAt:NSMakePoint(rInp.x + rInp.w * 0.5f, rInp.y + rInp.h * 0.5f)];
        CHECK(host.activeCursor == MF_CSS_CURSOR_TEXT);
        [host handleMouseMovedAt:NSMakePoint(rEd.x + rEd.w * 0.5f, rEd.y + rEd.h * 0.5f)];
        CHECK(host.activeCursor == MF_CSS_CURSOR_TEXT);
        [host handleMouseMovedAt:NSMakePoint(rCw.x + rCw.w * 0.5f, rCw.y + rCw.h * 0.5f)];
        CHECK(host.activeCursor == MF_CSS_CURSOR_POINTER);
        [host handleMouseMovedAt:NSMakePoint(rSp.x + rSp.w * 0.5f, rSp.y + rSp.h * 0.5f)];
        CHECK(host.activeCursor == MF_CSS_CURSOR_EW_RESIZE);
        [host handleMouseMovedAt:NSMakePoint(rCv.x + rCv.w * 0.5f, rCv.y + rCv.h * 0.5f)];
        CHECK(host.activeCursor == MF_CSS_CURSOR_CROSSHAIR);
        /* Leaving lastRenderRect resets cursor to default */
        [host handleMouseMovedAt:NSMakePoint(-50.0, -50.0)];
        CHECK(host.activeCursor == MF_CSS_CURSOR_DEFAULT);

        /* B. Native Momentum Scroll Physics (<scroll> + <mf-virtual-list>) -> Settles to 0% Idle */
        uint32_t v2Sc = mf_dom_get_by_id(host.dom, "v2-sc");
        uint32_t v2Vl = mf_dom_get_by_id(host.dom, "v2-vl");
        MfRect rSc = mf_dom_get_layout(host.dom, v2Sc).border_box;
        MfRect rVl = mf_dom_get_layout(host.dom, v2Vl).padding_box;

        /* Ensure clean idle state first */
        mf_dom_focus(host.dom, MF_DOM_INVALID);
        BOOL idleAnim = [host updateAndRenderInRect:v2Rect dark:YES dt:(1.0f / 60.0f) time:1.05];
        CHECK(idleAnim == NO);

        /* Discrete mouse wheel impulse on <scroll> -> immediate step + smooth coast -> 0% idle */
        CHECK([host handleScrollDeltaX:0.0 deltaY:-3.0 precise:NO phase:NSEventPhaseNone
                         momentumPhase:NSEventPhaseNone at:NSMakePoint(rSc.x + 20.0f, rSc.y + 20.0f)] == YES);
        float scY0 = 0.0f, scX0 = 0.0f;
        mf_dom_get_scroll(host.dom, v2Sc, &scX0, &scY0);
        CHECK(scY0 > 40.0f);
        BOOL scAnim1 = [host updateAndRenderInRect:v2Rect dark:YES dt:(1.0f / 60.0f) time:1.07];
        CHECK(scAnim1 == YES);
        float scY1 = 0.0f;
        mf_dom_get_scroll(host.dom, v2Sc, &scX0, &scY1);
        CHECK(scY1 > scY0 + 1.0f); /* momentum coasted further! */
        BOOL scSettled = NO;
        for (int f = 0; f < 180; f++) {
            BOOL a = [host updateAndRenderInRect:v2Rect dark:YES dt:(1.0f / 60.0f) time:(1.09 + (double)f / 60.0)];
            if (!a) { scSettled = YES; break; }
        }
        CHECK(scSettled == YES); /* settled cleanly back to 0% idle! */

        /* Discrete wheel impulse on <mf-virtual-list> + settle to 0% idle */
        CHECK([host handleScrollDeltaX:0.0 deltaY:-4.0 precise:NO phase:NSEventPhaseNone
                         momentumPhase:NSEventPhaseNone at:NSMakePoint(rVl.x + 20.0f, rVl.y + 20.0f)] == YES);
        float vlY0 = 0.0f;
        mf_dom_get_scroll(host.dom, v2Vl, &scX0, &vlY0);
        CHECK(vlY0 > 50.0f);
        CHECK([host updateAndRenderInRect:v2Rect dark:YES dt:(1.0f / 60.0f) time:4.2] == YES);
        float vlY1 = 0.0f;
        mf_dom_get_scroll(host.dom, v2Vl, &scX0, &vlY1);
        CHECK(vlY1 > vlY0 + 1.0f);
        BOOL vlSettled = NO;
        for (int f = 0; f < 180; f++) {
            if (![host updateAndRenderInRect:v2Rect dark:YES dt:(1.0f / 60.0f) time:(4.22 + (double)f / 60.0)]) {
                vlSettled = YES;
                break;
            }
        }
        CHECK(vlSettled == YES);

        /* Trackpad rubber-band overscroll at top of <scroll> springs back to 0 cleanly */
        mf_dom_set_scroll(host.dom, v2Sc, 0.0f, 0.0f);
        [host updateAndRenderInRect:v2Rect dark:YES dt:(1.0f / 60.0f) time:7.5];
        NSPoint scPt = NSMakePoint(rSc.x + 20.0f, rSc.y + 20.0f);
        CHECK([host handleScrollDeltaX:0.0 deltaY:50.0 precise:YES phase:NSEventPhaseBegan
                         momentumPhase:NSEventPhaseNone at:scPt] == YES);
        [host handleScrollDeltaX:0.0 deltaY:0.0 precise:YES phase:NSEventPhaseEnded
                   momentumPhase:NSEventPhaseNone at:scPt];
        CHECK([host updateAndRenderInRect:v2Rect dark:YES dt:(1.0f / 60.0f) time:7.52] == YES);
        BOOL rbSettled = NO;
        for (int f = 0; f < 120; f++) {
            if (![host updateAndRenderInRect:v2Rect dark:YES dt:(1.0f / 60.0f) time:(7.54 + (double)f / 60.0)]) {
                rbSettled = YES;
                break;
            }
        }
        CHECK(rbSettled == YES);

        /* C. <mf-canvas> Attribute Sync + Pinch Magnify + Cmd+Z / Shift+Cmd+Z Undo/Redo */
        MfCanvas *v2CvPtr = (MfCanvas *)mf_dom_get_node_data(host.dom, v2Cv, MF_DOM_TOOL_KIND_CANVAS);
        CHECK(v2CvPtr != NULL);
        CHECK(v2CvPtr->active_brush.tool == MF_CANVAS_TOOL_RECT);
        CHECK(fabsf(v2CvPtr->active_brush.color[0] - 1.0f) < 0.02f);
        CHECK(fabsf(v2CvPtr->active_brush.color[1] - (0x55 / 255.0f)) < 0.02f);
        CHECK(fabsf(v2CvPtr->active_brush.size - 9.5f) < 0.05f);

        /* Dynamic attribute update syncs to brush before stroke */
        mf_dom_set_attr(host.dom, v2Cv, "tool", "pen");
        mf_dom_set_attr(host.dom, v2Cv, "color", "#10b981");
        mf_dom_set_attr(host.dom, v2Cv, "brush-size", "6.0");
        NSPoint cvP0 = NSMakePoint(rCv.x + 30.0f, rCv.y + 30.0f);
        NSPoint cvP1 = NSMakePoint(rCv.x + 120.0f, rCv.y + 90.0f);
        CHECK([host handleMouseDownAt:cvP0 pressure:0.75f] == YES);
        CHECK(v2CvPtr->active_brush.tool == MF_CANVAS_TOOL_PEN);
        CHECK(fabsf(v2CvPtr->active_brush.size - 6.0f) < 0.05f);
        CHECK(mf_dom_focused_node(host.dom) == v2Cv);
        CHECK([host handleMouseDraggedAt:cvP1 pressure:0.85f] == YES);
        CHECK([host handleMouseUpAt:cvP1] == YES);
        CHECK(mf_dom_canvas_stroke_count(v2CvPtr) == 1u);

        /* Pinch-to-zoom via handleMagnify:at: */
        float cvZoom0 = mf_canvas_get_camera(v2CvPtr).zoom;
        CHECK([host handleMagnify:0.25 at:NSMakePoint(rCv.x + 60.0f, rCv.y + 60.0f)] == YES);
        CHECK(mf_canvas_get_camera(v2CvPtr).zoom > cvZoom0 * 1.15f);
        CHECK([host handleMagnify:-0.25 at:NSMakePoint(rCv.x + 60.0f, rCv.y + 60.0f)] == YES);
        CHECK(fabsf(mf_canvas_get_camera(v2CvPtr).zoom - cvZoom0) < 0.05f);

        /* Cmd+Z undo & Shift+Cmd+Z redo when canvas focused */
        NSEvent *cmdZ = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                                    modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:0
                                          context:nil characters:@"z" charactersIgnoringModifiers:@"z"
                                        isARepeat:NO keyCode:6];
        NSEvent *shiftCmdZ = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                                         modifierFlags:(NSEventModifierFlagCommand | NSEventModifierFlagShift)
                                             timestamp:0 windowNumber:0 context:nil
                                            characters:@"Z" charactersIgnoringModifiers:@"z"
                                             isARepeat:NO keyCode:6];
        CHECK([host handleKeyDownEvent:cmdZ] == YES);
        CHECK(mf_canvas_can_redo(v2CvPtr) == true);
        CHECK([host handleKeyDownEvent:shiftCmdZ] == YES);
        CHECK(mf_canvas_can_undo(v2CvPtr) == true);

        /* D. <mf-code-editor> Click Caret, Arrows, Home/End, Undo/Redo, Clipboard & Smooth Scroll */
        MfTextBuffer *v2EdBuf = (MfTextBuffer *)mf_dom_get_node_data(host.dom, v2Ed, MF_DOM_TOOL_KIND_EDITOR);
        CHECK(v2EdBuf != NULL);
        /* Click on line 1 (second line), around col 2 */
        NSPoint edLine1 = NSMakePoint(rEd.x + 42.0f + 14.0f, rEd.y + 8.0f + 18.0f + 8.0f);
        CHECK([host handleMouseDownAt:edLine1] == YES);
        CHECK([host handleMouseUpAt:edLine1] == YES);
        CHECK(mf_dom_focused_node(host.dom) == v2Ed);
        MfTextBufferState edSt = mf_dom_editor_state(v2EdBuf);
        CHECK(edSt.cursor_line == 1u);

        NSEvent *keyUp    = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:126];
        NSEvent *keyDown  = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:125];
        NSEvent *keyLeft  = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:123];
        NSEvent *keyRight = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:124];
        NSEvent *keyHome  = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:115];
        NSEvent *keyEnd   = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:119];

        CHECK([host handleKeyDownEvent:keyUp] == YES);
        CHECK(mf_dom_editor_state(v2EdBuf).cursor_line == 0u);
        CHECK([host handleKeyDownEvent:keyHome] == YES);
        CHECK(mf_dom_editor_state(v2EdBuf).cursor_col == 0u);
        CHECK([host handleKeyDownEvent:keyEnd] == YES);
        CHECK(mf_dom_editor_state(v2EdBuf).cursor_col == 10u); /* "alpha beta" */
        CHECK([host handleKeyDownEvent:keyLeft] == YES);
        CHECK(mf_dom_editor_state(v2EdBuf).cursor_col == 9u);
        CHECK([host handleKeyDownEvent:keyRight] == YES);
        CHECK(mf_dom_editor_state(v2EdBuf).cursor_col == 10u);
        CHECK([host handleKeyDownEvent:keyDown] == YES);
        CHECK(mf_dom_editor_state(v2EdBuf).cursor_line == 1u);

        /* Type + Cmd+Z undo + Shift+Cmd+Z redo */
        size_t edLenBefore = mf_dom_editor_len(v2EdBuf);
        CHECK([host handleKeyDownEvent:typeZ] == YES);
        CHECK(mf_dom_editor_len(v2EdBuf) == edLenBefore + 1u);
        CHECK([host handleKeyDownEvent:cmdZ] == YES);
        CHECK(mf_dom_editor_len(v2EdBuf) == edLenBefore);
        CHECK([host handleKeyDownEvent:shiftCmdZ] == YES);
        CHECK(mf_dom_editor_len(v2EdBuf) == edLenBefore + 1u);

        /* Cmd+A / Cmd+C / Cmd+V clipboard */
        NSEvent *cmdA = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                                    modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:0
                                          context:nil characters:@"a" charactersIgnoringModifiers:@"a"
                                        isARepeat:NO keyCode:0];
        CHECK([host handleKeyDownEvent:cmdA] == YES);
        CHECK(mf_textbuf_has_selection(v2EdBuf) == true);
        CHECK([host handleKeyDownEvent:cmdC] == YES);
        CHECK([host handleKeyDownEvent:keyRight] == YES);
        size_t edLenPrePaste = mf_dom_editor_len(v2EdBuf);
        mf_clipboard_set("// pasted");
        CHECK([host handleKeyDownEvent:cmdV] == YES);
        CHECK(mf_dom_editor_len(v2EdBuf) == edLenPrePaste + 9u);

        /* Cmd+Up jumps back to line 0 (auto-scrolling to top), then smooth vertical scroll down */
        NSEvent *cmdUp = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                                     modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:0
                                           context:nil characters:@"" charactersIgnoringModifiers:@""
                                         isARepeat:NO keyCode:126];
        CHECK([host handleKeyDownEvent:cmdUp] == YES);
        CHECK(mf_dom_editor_state(v2EdBuf).cursor_line == 0u);
        CHECK([host handleScrollDeltaX:0.0 deltaY:-3.0 precise:NO phase:NSEventPhaseNone
                         momentumPhase:NSEventPhaseNone at:NSMakePoint(rEd.x + 60.0f, rEd.y + 40.0f)] == YES);
        float edSy0 = 0.0f;
        mf_dom_get_scroll(host.dom, v2Ed, &scX0, &edSy0);
        CHECK(edSy0 > 30.0f);
        [host updateAndRenderInRect:v2Rect dark:YES dt:(1.0f / 60.0f) time:9.8];
        float edSy1 = 0.0f;
        mf_dom_get_scroll(host.dom, v2Ed, &scX0, &edSy1);
        CHECK(edSy1 > edSy0 + 1.0f);

        /* E. Spotlight <mf-palette> Fuzzy Filter, Up/Down, Enter Execution & Escape Close */
        uint32_t v2Pal = mf_dom_get_by_id(host.dom, "v2-pal");
        CHECK(v2Pal != MF_DOM_INVALID);
        const MfCommandItem palItems[4] = {
            { "build",  "Build Release",     "Compile MetalForge",     "⌘B" },
            { "deploy", "Deploy Production", "Ship zero-GC binary",    "⌘D" },
            { "theme",  "Toggle Dark Theme", "Switch OKLCH palette",   "⌘T" },
            { "debug",  "Deploy Staging",    "Preview build target",   "⇧⌘D" }
        };
        __block int executedIdx = -1;
        CHECK([host setPaletteItems:palItems count:4u onExecute:^(int index) {
            executedIdx = index;
        } forNodeId:v2Pal] == YES);

        mf_dom_set_attr(host.dom, v2Pal, "open", "true");
        [host updateAndRenderInRect:v2Rect dark:YES dt:(1.0f / 60.0f) time:10.0];
        CHECK(mf_dom_get_layout(host.dom, v2Pal).visible == true);

        /* Type "dep" -> matches "Deploy Production" (idx 1) and "Deploy Staging" (idx 3) */
        const char *filterChars = "dep";
        for (int ci = 0; ci < 3; ci++) {
            NSString *ch = [NSString stringWithFormat:@"%c", filterChars[ci]];
            NSEvent *ke = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                                      modifierFlags:0 timestamp:0 windowNumber:0 context:nil
                                         characters:ch charactersIgnoringModifiers:ch
                                          isARepeat:NO keyCode:0];
            CHECK([host handleKeyDownEvent:ke] == YES);
        }
        /* Render open filtered palette to verify GPU rendering & clip balance */
        [host updateAndRenderInRect:v2Rect dark:YES dt:(1.0f / 60.0f) time:10.1];
        /* Press Down to pick 2nd match ("Deploy Staging", idx 3) and Enter to execute */
        CHECK([host handleKeyDownEvent:keyDown] == YES);
        CHECK([host handleKeyDownEvent:keyEnt] == YES);
        CHECK(executedIdx == 3);
        const char *palOpenAfter = mf_dom_get_attr(host.dom, v2Pal, "open");
        CHECK(palOpenAfter != NULL && strcmp(palOpenAfter, "false") == 0);

        /* Re-open palette and close with Escape */
        NSEvent *keyEsc = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                                      modifierFlags:0 timestamp:0 windowNumber:0 context:nil
                                         characters:@"\x1b" charactersIgnoringModifiers:@"\x1b"
                                          isARepeat:NO keyCode:53];
        mf_dom_set_attr(host.dom, v2Pal, "open", "true");
        [host updateAndRenderInRect:v2Rect dark:YES dt:(1.0f / 60.0f) time:10.2];
        CHECK([host handleKeyDownEvent:keyEsc] == YES);
        CHECK(strcmp(mf_dom_get_attr(host.dom, v2Pal, "open"), "false") == 0);

        /* F. <mf-modal> Escape Close & <mf-drawer> Backdrop-Scrim Click Close */
        uint32_t v2Mod = mf_dom_get_by_id(host.dom, "v2-mod");
        uint32_t v2Drw = mf_dom_get_by_id(host.dom, "v2-drw");
        mf_dom_focus(host.dom, MF_DOM_INVALID);
        mf_dom_set_attr(host.dom, v2Mod, "open", "true");
        [host updateAndRenderInRect:v2Rect dark:YES dt:(1.0f / 60.0f) time:10.3];
        CHECK(mf_dom_get_layout(host.dom, v2Mod).visible == true);
        CHECK([host handleKeyDownEvent:keyEsc] == YES);
        CHECK(strcmp(mf_dom_get_attr(host.dom, v2Mod, "open"), "false") == 0);
        [host updateAndRenderInRect:v2Rect dark:YES dt:(1.0f / 60.0f) time:10.35];
        CHECK(mf_dom_get_layout(host.dom, v2Mod).visible == false);

        mf_dom_set_attr(host.dom, v2Drw, "open", "true");
        [host updateAndRenderInRect:v2Rect dark:YES dt:(1.0f / 60.0f) time:10.4];
        CHECK(mf_dom_get_layout(host.dom, v2Drw).visible == true);
        /* Click on dimmed backdrop scrim at left side (x=40, y=40), outside drawer */
        CHECK([host handleMouseDownAt:NSMakePoint(40.0, 40.0)] == YES);
        CHECK(strcmp(mf_dom_get_attr(host.dom, v2Drw, "open"), "false") == 0);
        [host updateAndRenderInRect:v2Rect dark:YES dt:(1.0f / 60.0f) time:10.45];
        CHECK(mf_dom_get_layout(host.dom, v2Drw).visible == false);

        /* Verify zero unbalanced clip pops across all new GPU frames */
        NSString *v2Png = @"/tmp/mf_test_dom_v2.png";
        CHECK([gfx renderSnapshotToPng:v2Png width:1140 height:760 dt:(1.0f / 60.0f) time:10.5]);
        MFMetalStats stV2 = mf_metal_get_stats(gfx);
        CHECK(stV2.unbalancedClipPops == 0u);
        [[NSFileManager defaultManager] removeItemAtPath:v2Png error:nil];

        /* G. Pure HTML/CSS zero-walk fast path + dynamic C-API <mf-modal> insertion invalidation */
        [host resetDocument];
        NSString *pureHtml =
            @"<div id='pure-root' style='display: grid; grid-template-columns: repeat(4, 1fr); gap: 8px; padding: 12px; width: 100%; height: 100%; background: #0f172a;'>"
             "<div style='background: #1e293b; border-radius: 8px; padding: 8px; color: #f8fafc;'>Pure A</div>"
             "<div style='background: #1e293b; border-radius: 8px; padding: 8px; color: #f8fafc;'>Pure B</div>"
             "<div style='background: #1e293b; border-radius: 8px; padding: 8px; color: #f8fafc;'>Pure C</div>"
             "<div style='background: #1e293b; border-radius: 8px; padding: 8px; color: #f8fafc;'>Pure D</div>"
             "</div>";
        CHECK([host mountHTML:pureHtml] != MF_DOM_INVALID);
        for (int f = 0; f < 4; f++) {
            CHECK([host updateAndRenderInRect:v2Rect dark:YES dt:(1.0f / 60.0f) time:11.0 + f * 0.016] == NO);
        }
        /* Dynamically attach a closed <mf-modal> via pure C API -> must invalidate inventory & hide it */
        uint32_t pureRoot = mf_dom_get_by_id(host.dom, "pure-root");
        uint32_t dynMod = mf_dom_create_element(host.dom, MF_TAG_MF_MODAL);
        CHECK(dynMod != MF_DOM_INVALID && mf_dom_append_child(host.dom, pureRoot, dynMod));
        [host updateAndRenderInRect:v2Rect dark:YES dt:(1.0f / 60.0f) time:11.2];
        CHECK(mf_dom_get_layout(host.dom, dynMod).visible == false);
        mf_dom_set_attr(host.dom, dynMod, "open", "true");
        [host updateAndRenderInRect:v2Rect dark:YES dt:(1.0f / 60.0f) time:11.3];
        CHECK(mf_dom_get_layout(host.dom, dynMod).visible == true);

        /* Deterministic zero-leak teardown (triggers palette/editor/canvas/graph dtors!) */
        [host resetDocument];

        [gfx releaseImage:imgId];
        host = nil; /* triggers dealloc -> mf_dom_destroy */

        MfMemBudgetStats ms = mf_mem_budget_stats(NULL);
        CHECK(ms.live_objects == 0);
        CHECK(ms.current_bytes == 0);

        printf("[test_dom_render] Passed %d checks, %d failed.\n", g_pass, g_fail);
        return (g_fail == 0) ? 0 : 1;
    }
}
