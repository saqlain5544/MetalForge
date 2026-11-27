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
        printf("  [gpu] Rendered %s (%lu bytes, %u draw calls, %.2f ms CPU encode)\n",
               outPng.UTF8String, (unsigned long)png.length, st.drawCalls, st.lastCpuEncodeMs);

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

        [gfx releaseImage:imgId];
        host = nil; /* triggers dealloc -> mf_dom_destroy */

        MfMemBudgetStats ms = mf_mem_budget_stats(NULL);
        CHECK(ms.live_objects == 0);
        CHECK(ms.current_bytes == 0);

        printf("[test_dom_render] Passed %d checks, %d failed.\n", g_pass, g_fail);
        return (g_fail == 0) ? 0 : 1;
    }
}
