#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import "mf_ui.h"
#import "mf_metal.h"
#import "mf_text_buffer.h"
#import "mf_canvas.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

static int g_pass = 0;
#define CHECK(cond, msg) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL: %s (%s:%d)\n", msg, __FILE__, __LINE__); \
        return 1; \
    } \
    g_pass++; \
} while (0)

static MFMetalView *g_view = nil;
static MFMetalContext *g_gfx = nil;

static MFUICtx *make_ui(void) {
    MFUICtx *ui = [[MFUICtx alloc] initWithMetalContext:g_gfx];
    ui.soundEnabled = NO;
    ui.hapticsEnabled = NO;
    return ui;
}

/* =========================================================================
 * 1. Tap-to-Click Opening Overlays (Drawer, Modal, Command Palette)
 * ========================================================================= */
static int test_tap_to_click_overlays(void) {
    for (int rm = 0; rm <= 1; rm++) {
        MFUICtx *ui = make_ui();
        ui.reducedMotion = (rm != 0);

        BOOL drawerOpen = NO;
        BOOL modalOpen = NO;
        BOOL paletteOpen = NO;
        BOOL innerClicked = NO;
        BOOL baseBehindClicked = NO;

        simd_float4 openDrawerBtn = simd_make_float4(20.0f, 20.0f, 120.0f, 32.0f);
        simd_float4 openModalBtn  = simd_make_float4(160.0f, 20.0f, 120.0f, 32.0f);
        simd_float4 openPalBtn    = simd_make_float4(300.0f, 20.0f, 120.0f, 32.0f);
        simd_float4 baseBehindBtn = simd_make_float4(60.0f, 300.0f, 120.0f, 32.0f);

        /* Warmup frame so widget states exist at closed (0.0) */
        [ui beginFrameWithDt:(1.0f / 60.0f)];
        [ui button:"Open Drawer" rect:openDrawerBtn variant:MF_BTN_PRIMARY];
        [ui button:"Open Modal" rect:openModalBtn variant:MF_BTN_PRIMARY];
        [ui button:"Open Palette" rect:openPalBtn variant:MF_BTN_PRIMARY];
        [ui beginDrawer:"test_drawer" open:&drawerOpen width:320.0f fromRight:YES];
        simd_float4 mr;
        [ui beginModal:"test_modal" open:&modalOpen size:simd_make_float2(360.0f, 180.0f) title:"Modal" outRect:&mr];
        MfCommandPaletteState palState;
        memset(&palState, 0, sizeof(palState));
        MfCommandItem cmdItems[2] = {
            { "a", "Action A", "First action", "A" },
            { "b", "Action B", "Second action", "B" }
        };
        int execIdx = -1;
        [ui beginCommandPalette:"test_pal" open:&paletteOpen state:&palState items:cmdItems count:2 outExecutedIndex:&execIdx];
        [ui endFrame];

        /* 1a. Same-frame tap-to-click on "Open Drawer" MUST open drawer and keep it open */
        NSPoint tapPt = NSMakePoint(60.0, 36.0);
        [ui onMouseDownAt:tapPt];
        [ui onMouseUpAt:tapPt];
        [ui beginFrameWithDt:(1.0f / 60.0f)];
        if ([ui button:"Open Drawer" rect:openDrawerBtn variant:MF_BTN_PRIMARY]) {
            drawerOpen = YES;
        }
        float dx = [ui beginDrawer:"test_drawer" open:&drawerOpen width:320.0f fromRight:YES];
        if (dx > -9000.0f) {
            /* Place an inner button at tapPt to verify NO phantom click-through */
            if ([ui button:"Inner" rect:openDrawerBtn variant:MF_BTN_SECONDARY]) {
                innerClicked = YES;
            }
            [ui endDrawer];
        }
        [ui endFrame];
        CHECK(drawerOpen == YES, "tap-to-click opens drawer without self-dismissing");
        CHECK(innerClicked == NO, "opening tap does not phantom-click button inside drawer");

        /* Let drawer settle open for 1 frame so _overlayActivePrev == YES */
        [ui beginFrameWithDt:(1.0f / 60.0f)];
        if ([ui button:"BaseBehind" rect:baseBehindBtn variant:MF_BTN_SECONDARY]) baseBehindClicked = YES;
        dx = [ui beginDrawer:"test_drawer" open:&drawerOpen width:320.0f fromRight:YES];
        if (dx > -9000.0f) [ui endDrawer];
        [ui endFrame];
        CHECK(drawerOpen == YES, "drawer stays open on frame 2");

        /* Tap-to-click on scrim (over baseBehindBtn) MUST close drawer and NOT click baseBehindBtn */
        NSPoint scrimPt = NSMakePoint(100.0, 316.0);
        [ui onMouseDownAt:scrimPt];
        [ui onMouseUpAt:scrimPt];
        [ui beginFrameWithDt:(1.0f / 60.0f)];
        if ([ui button:"BaseBehind" rect:baseBehindBtn variant:MF_BTN_SECONDARY]) baseBehindClicked = YES;
        dx = [ui beginDrawer:"test_drawer" open:&drawerOpen width:320.0f fromRight:YES];
        if (dx > -9000.0f) [ui endDrawer];
        [ui endFrame];
        CHECK(drawerOpen == NO, "scrim tap-to-click dismisses open drawer");
        CHECK(baseBehindClicked == NO, "scrim dismissal does not click through to base layer");

        /* Settle drawer completely closed */
        for (int f = 0; f < 40; f++) {
            [ui beginFrameWithDt:(1.0f / 30.0f)];
            dx = [ui beginDrawer:"test_drawer" open:&drawerOpen width:320.0f fromRight:YES];
            if (dx > -9000.0f) [ui endDrawer];
            [ui endFrame];
        }

        /* 1b. Same-frame tap-to-click on "Open Modal" MUST open modal without self-dismissing */
        NSPoint modalTap = NSMakePoint(200.0, 36.0);
        [ui onMouseDownAt:modalTap];
        [ui onMouseUpAt:modalTap];
        [ui beginFrameWithDt:(1.0f / 60.0f)];
        if ([ui button:"Open Modal" rect:openModalBtn variant:MF_BTN_PRIMARY]) {
            modalOpen = YES;
        }
        if ([ui beginModal:"test_modal" open:&modalOpen size:simd_make_float2(360.0f, 180.0f) title:"Modal" outRect:&mr]) {
            [ui endModal];
        }
        [ui endFrame];
        CHECK(modalOpen == YES, "tap-to-click opens modal without self-dismissing");

        /* Close modal via scrim tap on next frame */
        [ui beginFrameWithDt:(1.0f / 60.0f)];
        if ([ui beginModal:"test_modal" open:&modalOpen size:simd_make_float2(360.0f, 180.0f) title:"Modal" outRect:&mr]) {
            [ui endModal];
        }
        [ui endFrame];
        [ui onMouseDownAt:NSMakePoint(10.0, 10.0)];
        [ui onMouseUpAt:NSMakePoint(10.0, 10.0)];
        [ui beginFrameWithDt:(1.0f / 60.0f)];
        if ([ui beginModal:"test_modal" open:&modalOpen size:simd_make_float2(360.0f, 180.0f) title:"Modal" outRect:&mr]) {
            [ui endModal];
        }
        [ui endFrame];
        CHECK(modalOpen == NO, "scrim tap-to-click dismisses open modal");
        for (int f = 0; f < 40; f++) {
            [ui beginFrameWithDt:(1.0f / 30.0f)];
            if ([ui beginModal:"test_modal" open:&modalOpen size:simd_make_float2(360.0f, 180.0f) title:"Modal" outRect:&mr]) {
                [ui endModal];
            }
            [ui endFrame];
        }

        /* 1c. Same-frame tap-to-click on "Open Palette" MUST open command palette without self-dismissing */
        NSPoint palTap = NSMakePoint(340.0, 36.0);
        [ui onMouseDownAt:palTap];
        [ui onMouseUpAt:palTap];
        [ui beginFrameWithDt:(1.0f / 60.0f)];
        if ([ui button:"Open Palette" rect:openPalBtn variant:MF_BTN_PRIMARY]) {
            paletteOpen = YES;
        }
        if ([ui beginCommandPalette:"test_pal" open:&paletteOpen state:&palState items:cmdItems count:2 outExecutedIndex:&execIdx]) {
            [ui endCommandPalette];
        }
        [ui endFrame];
        CHECK(paletteOpen == YES, "tap-to-click opens command palette without self-dismissing");
        CHECK(execIdx == -1, "opening tap does not phantom-execute a command palette item");
    }
    return 0;
}

/* =========================================================================
 * 2. Small-Target Tap Micro-Drift Tolerance & Drag-Off Cancellation
 * ========================================================================= */
static int test_tap_micro_drift_and_cancel(void) {
    MFUICtx *ui = make_ui();
    ui.reducedMotion = YES;
    simd_float4 swatch = simd_make_float4(100.0f, 100.0f, 22.0f, 22.0f);

    /* Same-frame tap with 3pt finger lift drift past right edge -> still clicks */
    [ui onMouseDownAt:NSMakePoint(121.0, 111.0)];
    [ui onMouseUpAt:NSMakePoint(124.0, 111.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    BOOL hitDrift = [ui button:"S" rect:swatch variant:MF_BTN_SECONDARY];
    BOOL needsFollowUp = ui.needsAnimation;
    [ui endFrame];
    CHECK(hitDrift == YES, "same-frame tap with <= 4pt micro-drift still activates small target");
    CHECK(needsFollowUp == YES, "click sets needsAnimation even in reducedMotion for redraw");

    /* Same-frame drag 12pt off target -> cancels click */
    [ui onMouseDownAt:NSMakePoint(111.0, 111.0)];
    [ui onMouseUpAt:NSMakePoint(133.0, 111.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    BOOL hitFar = [ui button:"S" rect:swatch variant:MF_BTN_SECONDARY];
    [ui endFrame];
    CHECK(hitFar == NO, "same-frame drag > 4pt off target cancels click");

    /* Multi-frame press inside, drag outside, release outside -> cancels click */
    [ui onMouseDownAt:NSMakePoint(111.0, 111.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    CHECK([ui button:"S" rect:swatch variant:MF_BTN_SECONDARY] == NO, "press frame does not click yet");
    [ui endFrame];
    [ui onMouseDraggedAt:NSMakePoint(124.0, 111.0)];
    [ui onMouseUpAt:NSMakePoint(124.0, 111.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    CHECK([ui button:"S" rect:swatch variant:MF_BTN_SECONDARY] == NO, "multi-frame drag off button cancels click");
    [ui endFrame];
    return 0;
}

/* =========================================================================
 * 3. Rapid Release-Before-Press & Drag Release Final Position
 * ========================================================================= */
static int test_rapid_release_and_drag_commit(void) {
    MFUICtx *ui = make_ui();
    simd_float4 btnA = simd_make_float4(20.0f, 20.0f, 100.0f, 32.0f);
    simd_float4 btnB = simd_make_float4(160.0f, 20.0f, 100.0f, 32.0f);

    /* Frame 1: Press A and hold */
    [ui onMouseDownAt:NSMakePoint(50.0, 36.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    CHECK([ui button:"BtnA" rect:btnA variant:MF_BTN_PRIMARY] == NO, "BtnA held");
    CHECK([ui button:"BtnB" rect:btnB variant:MF_BTN_PRIMARY] == NO, "BtnB idle");
    [ui endFrame];

    /* Before Frame 2: Release A and immediately press B in the same frame */
    [ui onMouseUpAt:NSMakePoint(50.0, 36.0)];
    [ui onMouseDownAt:NSMakePoint(200.0, 36.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    BOOL aClicked = [ui button:"BtnA" rect:btnA variant:MF_BTN_PRIMARY];
    BOOL bClicked = [ui button:"BtnB" rect:btnB variant:MF_BTN_PRIMARY];
    [ui endFrame];
    CHECK(aClicked == YES, "BtnA click preserved when BtnB pressed in same frame");
    CHECK(bClicked == NO, "BtnB does not prematurely fire on its press frame");

    /* Before Frame 3: Release B */
    [ui onMouseUpAt:NSMakePoint(200.0, 36.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    BOOL aClicked2 = [ui button:"BtnA" rect:btnA variant:MF_BTN_PRIMARY];
    BOOL bClicked2 = [ui button:"BtnB" rect:btnB variant:MF_BTN_PRIMARY];
    [ui endFrame];
    CHECK(aClicked2 == NO, "BtnA does not double-fire");
    CHECK(bClicked2 == YES, "BtnB completes click cleanly on release");

    /* Slider drag release MUST apply final _mouseUpPos AND not phantom-click BtnB */
    simd_float4 sliderR = simd_make_float4(100.0f, 100.0f, 200.0f, 34.0f);
    float sval = 0.2f;
    [ui onMouseDownAt:NSMakePoint(140.0, 123.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    [ui slider:"Val" id:"sl1" rect:sliderR value:&sval min:0.0f max:1.0f format:"%.2f"];
    [ui endFrame];
    CHECK(fabsf(sval - 0.20f) < 0.02f, "slider starts at pressed point");

    /* Release slider at x=270 (0.85) AND press BtnB in same frame */
    [ui onMouseUpAt:NSMakePoint(270.0, 123.0)];
    [ui onMouseDownAt:NSMakePoint(200.0, 36.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    [ui slider:"Val" id:"sl1" rect:sliderR value:&sval min:0.0f max:1.0f format:"%.2f"];
    BOOL phantomB = [ui button:"BtnB" rect:btnB variant:MF_BTN_PRIMARY];
    [ui endFrame];
    CHECK(fabsf(sval - 0.85f) < 0.02f, "slider release frame commits final _mouseUpPos");
    CHECK(phantomB == NO, "slider drag release does not phantom-click BtnB");

    /* Release BtnB cleanly */
    [ui onMouseUpAt:NSMakePoint(200.0, 36.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    CHECK([ui button:"BtnB" rect:btnB variant:MF_BTN_PRIMARY] == YES, "BtnB clicks cleanly after slider drag");
    [ui endFrame];

    /* SplitDivider drag release commits final _mouseUpPos */
    MfRect outer = { 0.0f, 0.0f, 400.0f, 200.0f };
    float ratio = 0.5f;
    [ui onMouseDownAt:NSMakePoint(200.0, 100.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    [ui splitDivider:"sp1" outer:outer ratio:&ratio minA:50.0f minB:50.0f thickness:6.0f horizontal:YES];
    [ui endFrame];
    [ui onMouseUpAt:NSMakePoint(300.0, 100.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    [ui splitDivider:"sp1" outer:outer ratio:&ratio minA:50.0f minB:50.0f thickness:6.0f horizontal:YES];
    [ui endFrame];
    CHECK(ratio > 0.70f && ratio < 0.80f, "splitDivider commits final _mouseUpPos on release frame");
    return 0;
}

/* =========================================================================
 * 4. CodeEditor Tap-to-Click While Scrolling & Scrollbar Consumption
 * ========================================================================= */
static int test_code_editor_tap_while_scrolling(void) {
    MFUICtx *ui = make_ui();
    MfTextBuffer *buf = mf_textbuf_create(4096);
    CHECK(buf != NULL, "text buffer created");
    for (int i = 0; i < 80; i++) {
        char line[64];
        snprintf(line, sizeof(line), "const int line_%02d = %d;\n", i, i * 10);
        mf_textbuf_insert(buf, line, strlen(line));
    }
    mf_textbuf_set_cursor(buf, 0, false);

    MfScrollView sv;
    mf_scroll_view_init(&sv, 500.0f, 240.0f, 500.0f, 2000.0f);
    simd_float4 edRect = simd_make_float4(20.0f, 20.0f, 500.0f, 240.0f);

    /* Kick scroll momentum so sa.is_scrolling == true */
    mf_scroll_view_wheel(&sv, 0.0f, 20.0f, 0.0f, 450.0f);

    /* Same-frame tap-to-click inside code area on line ~4 while actively scrolling */
    NSPoint codeTap = NSMakePoint(160.0, 110.0);
    [ui onMouseDownAt:codeTap];
    [ui onMouseUpAt:codeTap];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    MfCodeEditorResult res = [ui codeEditor:"ed1" rect:edRect buffer:buf lang:MF_LANG_C_OBJC scroll:&sv focused:NULL];
    [ui endFrame];
    CHECK(res.focused == true, "codeEditor focuses on tap while scrolling");
    CHECK(res.cursor_line > 0u, "codeEditor places caret on tapped line while scrolling");
    CHECK(fabsf(sv.vy) < 0.01f, "tapping inside codeEditor arrests scroll coasting");

    /* Clicking on vertical scrollbar MUST NOT move caret */
    uint32_t prevLine = res.cursor_line;
    NSPoint sbTap = NSMakePoint(edRect.x + edRect.z - 6.0f, edRect.y + 180.0f);
    [ui onMouseDownAt:sbTap];
    [ui onMouseUpAt:sbTap];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    res = [ui codeEditor:"ed1" rect:edRect buffer:buf lang:MF_LANG_C_OBJC scroll:&sv focused:NULL];
    [ui endFrame];
    CHECK(res.cursor_line == prevLine, "clicking scrollbar does not move codeEditor caret");
    CHECK(sv.y > 100.0f, "clicking scrollbar scrolls codeEditor");

    mf_textbuf_destroy(buf);
    return 0;
}

/* =========================================================================
 * 5. Trackpad Scroll Phases, 1:1 Tracking, Overscroll & Momentum Latching
 * ========================================================================= */
static int test_trackpad_scroll_phases_and_latch(void) {
    MFUICtx *ui = make_ui();
    simd_float4 rectA = simd_make_float4(20.0f, 20.0f, 300.0f, 300.0f);
    simd_float4 rectB = simd_make_float4(360.0f, 20.0f, 300.0f, 300.0f);
    MfScrollView svA, svB;
    mf_scroll_view_init(&svA, 300.0f, 300.0f, 300.0f, 2000.0f);
    mf_scroll_view_init(&svB, 300.0f, 300.0f, 300.0f, 2000.0f);

    /* Start momentum on A, then touch trackpad (MayBegin, delta 0) -> MUST arrest momentum */
    mf_scroll_view_wheel(&svA, 0.0f, 10.0f, 0.0f, 900.0f);
    [ui onScrollDeltaX:0.0 deltaY:0.0 precise:YES phase:NSEventPhaseMayBegin momentumPhase:NSEventPhaseNone at:NSMakePoint(100.0, 100.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    [ui beginScrollArea:"areaA" rect:rectA contentSize:simd_make_float2(300.0f, 2000.0f) state:&svA];
    [ui endScrollArea];
    [ui beginScrollArea:"areaB" rect:rectB contentSize:simd_make_float2(300.0f, 2000.0f) state:&svB];
    [ui endScrollArea];
    [ui endFrame];
    CHECK(fabsf(svA.vy) < 0.01f && svA.dragging == true, "MayBegin arrests momentum and enters touch drag");

    /* Exact 1:1 trackpad pan (no 4x runaway, no synthetic velocity) */
    float yBefore = svA.y;
    [ui onScrollDeltaX:0.0 deltaY:-40.0 precise:YES phase:NSEventPhaseChanged momentumPhase:NSEventPhaseNone at:NSMakePoint(100.0, 100.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    [ui beginScrollArea:"areaA" rect:rectA contentSize:simd_make_float2(300.0f, 2000.0f) state:&svA];
    [ui endScrollArea];
    [ui beginScrollArea:"areaB" rect:rectB contentSize:simd_make_float2(300.0f, 2000.0f) state:&svB];
    [ui endScrollArea];
    [ui endFrame];
    CHECK(fabsf((svA.y - yBefore) - 40.0f) < 0.1f, "trackpad drag moves 1:1 (40pt exact, no 4x runaway)");
    CHECK(fabsf(svA.vy) < 0.01f, "trackpad drag adds zero synthetic velocity");

    /* Release fingers (Ended) */
    [ui onScrollDeltaX:0.0 deltaY:0.0 precise:YES phase:NSEventPhaseEnded momentumPhase:NSEventPhaseNone at:NSMakePoint(100.0, 100.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    [ui beginScrollArea:"areaA" rect:rectA contentSize:simd_make_float2(300.0f, 2000.0f) state:&svA];
    [ui endScrollArea];
    [ui beginScrollArea:"areaB" rect:rectB contentSize:simd_make_float2(300.0f, 2000.0f) state:&svB];
    [ui endScrollArea];
    [ui endFrame];
    CHECK(svA.dragging == false, "NSEventPhaseEnded exits drag cleanly");

    /* Momentum arrives AFTER cursor drifts over areaB -> MUST stay latched to areaA */
    float yBeforeMom = svA.y;
    [ui onScrollDeltaX:0.0 deltaY:-25.0 precise:YES phase:NSEventPhaseNone momentumPhase:NSEventPhaseBegan at:NSMakePoint(450.0, 100.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    [ui beginScrollArea:"areaA" rect:rectA contentSize:simd_make_float2(300.0f, 2000.0f) state:&svA];
    [ui endScrollArea];
    [ui beginScrollArea:"areaB" rect:rectB contentSize:simd_make_float2(300.0f, 2000.0f) state:&svB];
    [ui endScrollArea];
    [ui endFrame];
    CHECK(fabsf((svA.y - yBeforeMom) - 25.0f) < 0.1f, "momentum tracks 1:1 on latched originating container A");
    CHECK(fabsf(svB.y) < 0.01f, "cursor drift during momentum does NOT hijack sibling container B");

    /* End momentum */
    [ui onScrollDeltaX:0.0 deltaY:0.0 precise:YES phase:NSEventPhaseNone momentumPhase:NSEventPhaseEnded at:NSMakePoint(450.0, 100.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    [ui beginScrollArea:"areaA" rect:rectA contentSize:simd_make_float2(300.0f, 2000.0f) state:&svA];
    [ui endScrollArea];
    [ui beginScrollArea:"areaB" rect:rectB contentSize:simd_make_float2(300.0f, 2000.0f) state:&svB];
    [ui endScrollArea];
    [ui endFrame];

    /* Overscroll drag past top edge holds during touch and springs back cleanly on release */
    mf_scroll_view_scroll_to(&svA, 0.0f, 0.0f, false);
    [ui onScrollDeltaX:0.0 deltaY:120.0 precise:YES phase:NSEventPhaseBegan momentumPhase:NSEventPhaseNone at:NSMakePoint(100.0, 100.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    [ui beginScrollArea:"areaA" rect:rectA contentSize:simd_make_float2(300.0f, 2000.0f) state:&svA];
    [ui endScrollArea];
    [ui endFrame];
    float overY = svA.y;
    CHECK(overY < -20.0f && overY > -120.0f, "trackpad overscroll rubber-bands cleanly past top");

    /* Idle frame while fingers still touching: position MUST hold steady (no spring jitter) */
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    [ui beginScrollArea:"areaA" rect:rectA contentSize:simd_make_float2(300.0f, 2000.0f) state:&svA];
    [ui endScrollArea];
    [ui endFrame];
    CHECK(fabsf(svA.y - overY) < 0.01f, "overscroll holds steady while trackpad fingers remain down");

    /* Release fingers -> springs back to 0 and sleeps */
    [ui onScrollDeltaX:0.0 deltaY:0.0 precise:YES phase:NSEventPhaseEnded momentumPhase:NSEventPhaseNone at:NSMakePoint(100.0, 100.0)];
    for (int f = 0; f < 120; f++) {
        [ui beginFrameWithDt:(1.0f / 60.0f)];
        [ui beginScrollArea:"areaA" rect:rectA contentSize:simd_make_float2(300.0f, 2000.0f) state:&svA];
        [ui endScrollArea];
        [ui endFrame];
    }
    CHECK(fabsf(svA.y) < 0.5f && !mf_scroll_view_is_active(&svA), "overscroll rebounds to 0 and settles idle");
    return 0;
}

/* =========================================================================
 * 6. Discrete Mouse Wheel Scaling, Instant Reversal & Edge Clamping
 * ========================================================================= */
static int test_discrete_mouse_wheel(void) {
    MFUICtx *ui = make_ui();
    simd_float4 rectV = simd_make_float4(20.0f, 20.0f, 300.0f, 300.0f);
    MfScrollView svV;
    mf_scroll_view_init(&svV, 300.0f, 300.0f, 300.0f, 2000.0f);

    /* At y == 0, scrolling UP (+1 line) must not push negative or jitter */
    [ui onScrollDeltaX:0.0 deltaY:1.0 precise:NO phase:NSEventPhaseNone momentumPhase:NSEventPhaseNone at:NSMakePoint(100.0, 100.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    [ui beginScrollArea:"wheelV" rect:rectV contentSize:simd_make_float2(300.0f, 2000.0f) state:&svV];
    [ui endScrollArea];
    [ui endFrame];
    CHECK(fabsf(svV.y) < 0.01f && !mf_scroll_view_is_active(&svV), "discrete wheel at top edge does not overscroll");

    /* 1 discrete notch DOWN (-1 line) -> ~28pt total travel (not 4pt glacial!) */
    [ui onScrollDeltaX:0.0 deltaY:-1.0 precise:NO phase:NSEventPhaseNone momentumPhase:NSEventPhaseNone at:NSMakePoint(100.0, 100.0)];
    for (int f = 0; f < 180; f++) {
        [ui beginFrameWithDt:(1.0f / 60.0f)];
        [ui beginScrollArea:"wheelV" rect:rectV contentSize:simd_make_float2(300.0f, 2000.0f) state:&svV];
        [ui endScrollArea];
        [ui endFrame];
    }
    CHECK(svV.y > 24.0f && svV.y < 34.0f, "discrete mouse wheel scales 1 notch to ~28pt");
    CHECK(!mf_scroll_view_is_active(&svV), "discrete wheel settles to idle");

    /* Instant direction reversal */
    [ui onScrollDeltaX:0.0 deltaY:-3.0 precise:NO phase:NSEventPhaseNone momentumPhase:NSEventPhaseNone at:NSMakePoint(100.0, 100.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    [ui beginScrollArea:"wheelV" rect:rectV contentSize:simd_make_float2(300.0f, 2000.0f) state:&svV];
    [ui endScrollArea];
    [ui endFrame];
    CHECK(svV.vy > 200.0f, "downward notches build positive velocity");

    [ui onScrollDeltaX:0.0 deltaY:1.0 precise:NO phase:NSEventPhaseNone momentumPhase:NSEventPhaseNone at:NSMakePoint(100.0, 100.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    [ui beginScrollArea:"wheelV" rect:rectV contentSize:simd_make_float2(300.0f, 2000.0f) state:&svV];
    [ui endScrollArea];
    [ui endFrame];
    CHECK(svV.vy < -50.0f, "opposite discrete notch reverses velocity immediately");

    /* Vertical discrete wheel over horizontal-only scroll area scrolls horizontally */
    simd_float4 rectH = simd_make_float4(360.0f, 20.0f, 300.0f, 120.0f);
    MfScrollView svH;
    mf_scroll_view_init(&svH, 300.0f, 120.0f, 1200.0f, 120.0f);
    [ui onScrollDeltaX:0.0 deltaY:-2.0 precise:NO phase:NSEventPhaseNone momentumPhase:NSEventPhaseNone at:NSMakePoint(450.0, 60.0)];
    for (int f = 0; f < 120; f++) {
        [ui beginFrameWithDt:(1.0f / 60.0f)];
        [ui beginScrollArea:"wheelH" rect:rectH contentSize:simd_make_float2(1200.0f, 120.0f) state:&svH];
        [ui endScrollArea];
        [ui endFrame];
    }
    CHECK(svH.x > 40.0f, "vertical discrete wheel scrolls horizontal-only scroll area");
    return 0;
}

/* =========================================================================
 * 7. 100k VirtualList Settle & Multi-List Row ID Isolation
 * ========================================================================= */
static int test_virtual_list_settle_and_isolation(void) {
    MFUICtx *ui = make_ui();
    simd_float4 r1 = simd_make_float4(20.0f, 20.0f, 300.0f, 400.0f);
    simd_float4 r2 = simd_make_float4(360.0f, 20.0f, 300.0f, 400.0f);
    MfScrollView sv1, sv2;
    mf_scroll_view_init(&sv1, 300.0f, 400.0f, 300.0f, 3200000.0f);
    mf_scroll_view_init(&sv2, 300.0f, 400.0f, 300.0f, 3200000.0f);

    /* Animated jump to row 99,950 (y ~= 3,198,400) MUST settle to 0% idle */
    mf_scroll_view_scroll_to(&sv1, 0.0f, 3198400.0f, true);
    for (int f = 0; f < 240; f++) {
        [ui beginFrameWithDt:(1.0f / 60.0f)];
        [ui beginVirtualList:"vl1" rect:r1 rowHeight:32.0f totalCount:100000u overscan:2u state:&sv1];
        [ui endVirtualList];
        [ui endFrame];
    }
    CHECK(!mf_scroll_view_is_active(&sv1), "100k VirtualList settles idle at large offset");

    /* Two side-by-side lists: pressing row 0 of list 1 and releasing on row 0 of list 2 MUST NOT click list 2 */
    int32_t sel1 = -1, sel2 = -1;
    [ui onMouseDownAt:NSMakePoint(60.0, 32.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    MfVirtualListInfo v1 = [ui beginVirtualList:"vlA" rect:r1 rowHeight:32.0f totalCount:100u overscan:1u state:&sv2];
    [ui virtualListRow:&v1 index:0u selected:&sel1 label:"Row0A"];
    [ui endVirtualList];
    MfScrollView sv3;
    mf_scroll_view_init(&sv3, 300.0f, 400.0f, 300.0f, 3200.0f);
    MfVirtualListInfo v2 = [ui beginVirtualList:"vlB" rect:r2 rowHeight:32.0f totalCount:100u overscan:1u state:&sv3];
    [ui virtualListRow:&v2 index:0u selected:&sel2 label:"Row0B"];
    [ui endVirtualList];
    [ui endFrame];

    [ui onMouseUpAt:NSMakePoint(400.0, 32.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    v1 = [ui beginVirtualList:"vlA" rect:r1 rowHeight:32.0f totalCount:100u overscan:1u state:&sv2];
    [ui virtualListRow:&v1 index:0u selected:&sel1 label:"Row0A"];
    [ui endVirtualList];
    v2 = [ui beginVirtualList:"vlB" rect:r2 rowHeight:32.0f totalCount:100u overscan:1u state:&sv3];
    [ui virtualListRow:&v2 index:0u selected:&sel2 label:"Row0B"];
    [ui endVirtualList];
    [ui endFrame];
    CHECK(sel1 == -1 && sel2 == -1, "cross-list drag from row 0 to sibling row 0 does not collide on rowId");
    return 0;
}

/* =========================================================================
 * 8. DrawingCanvas Pinch-Zoom, 2-Finger 2D Pan, Wheel Zoom & Single Tap
 * ========================================================================= */
static int test_drawing_canvas_gestures_and_tap(void) {
    MFUICtx *ui = make_ui();
    MfCanvas *canvas = mf_canvas_create();
    CHECK(canvas != NULL, "canvas created");
    MfCanvasBrush brush = mf_canvas_default_brush(MF_CANVAS_TOOL_PEN);
    simd_float4 cr = simd_make_float4(20.0f, 20.0f, 600.0f, 400.0f);

    /* 8a. Trackpad pinch magnification */
    [ui onMagnify:0.25 at:NSMakePoint(320.0, 220.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    [ui drawingCanvas:"c1" rect:cr canvas:canvas brush:&brush showGrid:YES];
    [ui endFrame];
    MfCanvasCamera cam = mf_canvas_get_camera(canvas);
    CHECK(cam.zoom > 1.25f && cam.zoom < 1.32f, "pinch-to-zoom scales canvas smoothly via exp(magnification)");

    /* 8b. Trackpad 2-finger 2D scroll pans BOTH X & Y simultaneously without changing zoom */
    float zoomBefore = cam.zoom;
    float panXBefore = cam.pan_x;
    float panYBefore = cam.pan_y;
    [ui onScrollDeltaX:30.0 deltaY:-20.0 precise:YES phase:NSEventPhaseChanged momentumPhase:NSEventPhaseNone at:NSMakePoint(320.0, 220.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    [ui drawingCanvas:"c1" rect:cr canvas:canvas brush:&brush showGrid:YES];
    [ui endFrame];
    cam = mf_canvas_get_camera(canvas);
    CHECK(fabsf(cam.zoom - zoomBefore) < 1e-4f, "trackpad 2-finger pan preserves zoom");
    CHECK(fabsf(cam.pan_x - panXBefore) > 10.0f && fabsf(cam.pan_y - panYBefore) > 10.0f,
          "trackpad 2-finger scroll pans both X and Y simultaneously");

    /* End trackpad gesture */
    [ui onScrollDeltaX:0.0 deltaY:0.0 precise:YES phase:NSEventPhaseEnded momentumPhase:NSEventPhaseNone at:NSMakePoint(320.0, 220.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    [ui drawingCanvas:"c1" rect:cr canvas:canvas brush:&brush showGrid:YES];
    [ui endFrame];

    /* 8c. Discrete mouse wheel vertical zoom (bounded ~9.4%, not 6400% explosion) */
    zoomBefore = mf_canvas_get_camera(canvas).zoom;
    [ui onScrollDeltaX:0.0 deltaY:1.0 precise:NO phase:NSEventPhaseNone momentumPhase:NSEventPhaseNone at:NSMakePoint(320.0, 220.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    [ui drawingCanvas:"c1" rect:cr canvas:canvas brush:&brush showGrid:YES];
    [ui endFrame];
    cam = mf_canvas_get_camera(canvas);
    float ratio = cam.zoom / zoomBefore;
    CHECK(ratio > 1.07f && ratio < 1.12f, "discrete mouse wheel notch zooms smoothly (~9.4%)");

    /* 8d. Single-frame tap-to-click commits a single dot stroke */
    [ui onMouseDownAt:NSMakePoint(200.0, 180.0) pressure:1.0f];
    [ui onMouseUpAt:NSMakePoint(200.0, 180.0)];
    [ui beginFrameWithDt:(1.0f / 60.0f)];
    MfCanvasWidgetResult cres = [ui drawingCanvas:"c1" rect:cr canvas:canvas brush:&brush showGrid:YES];
    [ui endFrame];
    CHECK(cres.stroke_committed == true, "same-frame tap-to-click commits dot stroke on canvas");
    CHECK(mf_canvas_stroke_count(canvas) == 1u, "canvas records committed tap stroke");

    mf_canvas_destroy(canvas);
    return 0;
}

int main(void) {
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        if (!dev) {
            fprintf(stderr, "FAIL: no Metal device available\n");
            return 1;
        }
        g_view = [[MFMetalView alloc] initWithFrame:NSMakeRect(0, 0, 1280, 800) device:dev];
        g_gfx = [[MFMetalContext alloc] initWithView:g_view];
        g_view.paused = YES;

        if (test_tap_to_click_overlays() != 0) return 1;
        if (test_tap_micro_drift_and_cancel() != 0) return 1;
        if (test_rapid_release_and_drag_commit() != 0) return 1;
        if (test_code_editor_tap_while_scrolling() != 0) return 1;
        if (test_trackpad_scroll_phases_and_latch() != 0) return 1;
        if (test_discrete_mouse_wheel() != 0) return 1;
        if (test_virtual_list_settle_and_isolation() != 0) return 1;
        if (test_drawing_canvas_gestures_and_tap() != 0) return 1;

        printf("test_ui_input: %d checks PASSED\n", g_pass);
    }
    return 0;
}
