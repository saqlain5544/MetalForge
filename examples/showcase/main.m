#import <Cocoa/Cocoa.h>
#import "metalforge.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

@interface ShowcaseApp : NSObject <NSApplicationDelegate, MFMetalSceneDelegate>
@property (strong, nonatomic) NSWindow *window;
@property (strong, nonatomic) MFMetalView *view;
@property (strong, nonatomic) MFMetalContext *gfx;
@property (strong, nonatomic) MFUICtx *ui;
@end

@implementation ShowcaseApp {
    BOOL _dark;
    BOOL _sound;
    BOOL _shimmer;
    BOOL _accordionOpen;
    BOOL _drawerOpen;
    BOOL _modalOpen;
    int  _tab;
    int  _accentIdx;
    float _progress;
    float _springOmega;
    float _springZeta;
    MfSpring1D _demoSpring;
    float _demoTarget;
    MfShake _cardShake;
    MfRipplePool _ripples;
    MfParticlePool _particles;
    MfTextInputState _searchInput;
    float _sparkVals[16];
    float _barVals[6];
}

static const uint32_t kAccents[4] = { 0x0284C7, 0x10B981, 0x8B5CF6, 0xF59E0B };

- (void)initState {
    _dark = NO;
    _sound = YES;
    _shimmer = YES;
    _accordionOpen = YES;
    _drawerOpen = NO;
    _modalOpen = NO;
    _tab = 0;
    _accentIdx = 0;
    _progress = 0.72f;
    _springOmega = 24.0f;
    _springZeta = 0.65f;
    _demoSpring = (MfSpring1D){ 0.2f, 0.0f };
    _demoTarget = 0.8f;
    memset(&_cardShake, 0, sizeof(_cardShake));
    mf_ripples_init(&_ripples);
    mf_particles_init(&_particles, 2026);
    memset(&_searchInput, 0, sizeof(_searchInput));
    snprintf(_searchInput.text, sizeof(_searchInput.text), "MetalForge Zig · إتقان النصوص المشكّلة 🚀");
    _searchInput.length = (int)strlen(_searchInput.text);
    _searchInput.cursor = _searchInput.length;

    float sv[16] = { 42, 48, 45, 53, 58, 54, 62, 68, 65, 74, 79, 77, 85, 88, 92, 96 };
    memcpy(_sparkVals, sv, sizeof(sv));
    float bv[6] = { 64, 82, 51, 93, 76, 88 };
    memcpy(_barVals, bv, sizeof(bv));
}

- (BOOL)metalContext:(MFMetalContext *)ctx updateAndDrawWithDt:(float)dt time:(double)nowSec {
    (void)nowSec;
    _ui.theme = _dark ? mf_theme_dark(kAccents[_accentIdx]) : mf_theme_light(kAccents[_accentIdx]);
    _ui.soundEnabled = _sound;

    [_ui beginFrameWithDt:dt];

    BOOL anim = NO;
    float prevSpring = _demoSpring.x;
    mf_spring_step(&_demoSpring, _demoTarget, (MfSpringConfig){ _springOmega, _springZeta }, dt);
    if (fabsf(_demoSpring.x - prevSpring) > 0.0005f || fabsf(_demoSpring.v) > 0.01f) anim = YES;
    if (mf_shake_step(&_cardShake, dt)) anim = YES;
    if (mf_ripples_step(&_ripples, dt)) anim = YES;
    if (mf_particles_step(&_particles, dt)) anim = YES;

    float w = ctx.viewportWidth;
    float pad = 20.0f;

    /* 1. Top Bar */
    [ctx drawRoundedRect:simd_make_float4(0, 0, w, 52.0f) fill:_ui.theme.surface_elevated
                  border:_ui.theme.border radius:0.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    if ([_ui button:"☰ Drawer" rect:simd_make_float4(pad, 12.0f, 88.0f, 28.0f) variant:MF_BTN_SECONDARY]) {
        _drawerOpen = !_drawerOpen;
    }
    [ctx drawText:"MetalForge" x:(pad + 102.0f) y:26.0f align:MF_ALIGN_LEFT
             font:MF_FONT_ROUNDED size:15.5f bold:YES color:_ui.theme.text_primary alpha:1.0f
             clip:mf_no_clip() overlay:NO];
    [_ui badge:"Zig + Metal v1.0" x:(pad + 196.0f) y:16.0f colorHex:kAccents[_accentIdx]];

    const char *tabs[3] = { "Controls", "Animations", "Charts" };
    [_ui segmentedControl:"top_tabs" rect:simd_make_float4(w * 0.5f - 125.0f, 10.0f, 250.0f, 32.0f)
                   labels:tabs count:3 selected:&_tab];

    if ([_ui button:(_dark ? "☀ Light" : "☾ Dark") rect:simd_make_float4(w - pad - 84.0f, 12.0f, 84.0f, 28.0f)
            variant:MF_BTN_SECONDARY]) {
        _dark = !_dark;
        [_ui pushToast:(_dark ? "Switched to Dark Theme" : "Switched to Light Theme")
             accentHex:kAccents[_accentIdx] duration:2.4f];
    }

    char hud[64];
    snprintf(hud, sizeof(hud), "%.2f ms · %.0f FPS", ctx.lastFrameMs, ctx.smoothedFps);
    [ctx drawText:hud x:(w - pad - 98.0f) y:26.0f align:MF_ALIGN_RIGHT
             font:MF_FONT_MONO size:11.0f bold:NO color:_ui.theme.text_muted alpha:1.0f
             clip:mf_no_clip() overlay:NO];

    /* 2. Main 2-Column Showcase Grid */
    float colW = (w - pad * 3.0f) * 0.5f;
    float y0 = 68.0f;

    /* Left Card: Interactive Controls + Native Dropdown + Text Input */
    simd_float4 leftCard = simd_make_float4(pad + _cardShake.offset_x, y0 + _cardShake.offset_y, colW, 320.0f);
    [_ui card:leftCard title:"Native GPU Controls & Widgets" elevation:10.0f];
    float lx = leftCard.x + 16.0f, lw = colW - 32.0f, ly = leftCard.y + 44.0f;

    NSArray<NSString *> *accNames = @[
        @"Ocean Sky · صف الارتكاز",
        @"Emerald · إتقان النصوص المشكّلة",
        @"Violet · 日本語 & Emoji ✨",
        @"Amber · العربية باللمس"
    ];
    if ([_ui dropdownButton:[accNames[_accentIdx] UTF8String] id:"accent_dd"
                       rect:simd_make_float4(lx, ly, lw * 0.52f, 30.0f)
                      items:accNames selectedIndex:&_accentIdx inView:ctx.view]) {
        [_ui pushToast:"Updated Accent Palette" accentHex:kAccents[_accentIdx] duration:2.2f];
    }
    if ([_ui button:"Confetti Burst ✨" rect:simd_make_float4(lx + lw * 0.55f, ly, lw * 0.45f, 30.0f)
            variant:MF_BTN_PRIMARY]) {
        mf_particles_confetti(&_particles, lx + lw * 0.77f, ly + 15.0f, 48);
        mf_ripples_spawn(&_ripples, lx + lw * 0.77f, ly + 15.0f, 80.0f, 0.5f, 0.1f, 0.7f, 1.0f, 0.9f);
        if (_sound) mf_audio_play(MF_SFX_SUCCESS_CHIME, 1.0f, 0.0f);
        [_ui pushToast:"GPU Particle Burst Triggered!" accentHex:0x10B981 duration:2.5f];
    }
    ly += 42.0f;

    [_ui textInput:"Type here (spring caret)..." id:"search_box"
              rect:simd_make_float4(lx, ly, lw, 32.0f) state:&_searchInput];
    ly += 44.0f;

    [_ui toggle:"Procedural CoreAudio SFX" id:"tog_sfx" rect:simd_make_float4(lx, ly, lw, 28.0f) value:&_sound];
    ly += 34.0f;
    [_ui toggle:"GPU Specular Shimmer" id:"tog_shim" rect:simd_make_float4(lx, ly, lw, 28.0f) value:&_shimmer];
    ly += 38.0f;

    float progPct = _progress * 100.0f;
    if ([_ui slider:"Progress & Radial Ring" id:"sl_prog" rect:simd_make_float4(lx, ly, lw, 36.0f)
              value:&progPct min:0.0f max:100.0f format:"%.0f%%"]) {
        _progress = progPct / 100.0f;
    }
    ly += 46.0f;

    if ([_ui button:"Micro-Shake Card" rect:simd_make_float4(lx, ly, lw * 0.48f, 30.0f) variant:MF_BTN_DANGER]) {
        mf_shake_trigger(&_cardShake, 0.85f, 28.0f, 3.8f);
        if (_sound) mf_audio_play(MF_SFX_ERROR_THUD, 1.0f, 0.0f);
    }
    [_ui setTooltip:"Triggers trauma-based sinusoidal camera shake"
            forRect:simd_make_float4(lx, ly, lw * 0.48f, 30.0f)];

    if ([_ui button:"Open Modal Sheet" rect:simd_make_float4(lx + lw * 0.52f, ly, lw * 0.48f, 30.0f) variant:MF_BTN_PILL]) {
        _modalOpen = YES;
    }

    /* Right Card: Spring Playground + GPU Radial Ring + Shimmer Progress + Bezier Arc */
    simd_float4 rightCard = simd_make_float4(pad * 2.0f + colW, y0, colW, 320.0f);
    [_ui card:rightCard title:"120Hz Analytical Spring & GPU Materials" elevation:10.0f];
    float rx = rightCard.x + 16.0f, rw = colW - 32.0f, ry = rightCard.y + 44.0f;

    /* Radial Rings + Shimmer Bar */
    [_ui radialProgress:simd_make_float4(rx, ry, 84.0f, 84.0f) progress:_progress label:"Mastery" color:_ui.theme.accent];
    [_ui radialProgress:simd_make_float4(rx + 100.0f, ry, 84.0f, 84.0f) progress:0.94f label:"Flow" color:_ui.theme.success];

    /* Sculpted Bevel & Frosted Glass Preview Swatches */
    MfRectStyle bevelSt = { .fill = _ui.theme.pill, .secondary = _ui.theme.surface, .border = _ui.theme.border,
                            .radius = 10.0f, .border_width = 1.0f, .softness = 0.8f, .mode = MF_MAT_BEVEL_KEY, .extra = simd_make_float4(0) };
    [ctx drawRect:simd_make_float4(rx + 202.0f, ry + 6.0f, rw - 202.0f, 34.0f) style:bevelSt clip:mf_no_clip() overlay:NO];
    [ctx drawText:"Sculpted Keycap Bevel" x:(rx + 202.0f + (rw - 202.0f) * 0.5f) y:(ry + 23.0f)
            align:MF_ALIGN_CENTER font:MF_FONT_SANS size:11.5f bold:YES color:_ui.theme.text_primary alpha:1.0f
             clip:mf_no_clip() overlay:NO];

    [_ui progressBar:simd_make_float4(rx + 202.0f, ry + 54.0f, rw - 202.0f, 14.0f)
            progress:_progress shimmer:_shimmer color:_ui.theme.accent];
    ry += 98.0f;

    /* Interactive Spring Track + Flowing Bezier Arc */
    [_ui slider:"Spring Omega (rad/s)" id:"sl_om" rect:simd_make_float4(rx, ry, rw * 0.48f, 34.0f)
          value:&_springOmega min:8.0f max:48.0f format:"%.0f"];
    [_ui slider:"Damping Zeta" id:"sl_zt" rect:simd_make_float4(rx + rw * 0.52f, ry, rw * 0.48f, 34.0f)
          value:&_springZeta min:0.25f max:1.60f format:"%.2f"];
    ry += 48.0f;

    /* Spring rail & puck */
    simd_float4 railR = simd_make_float4(rx, ry + 16.0f, rw - 92.0f, 8.0f);
    [ctx drawRoundedRect:railR fill:_ui.theme.pill border:_ui.theme.border radius:4.0f borderWidth:0.5f
                    clip:mf_no_clip() overlay:NO];
    float clampedSpring = fmaxf(0.0f, fminf(1.0f, _demoSpring.x));
    float puckX = railR.x + clampedSpring * (railR.z - 22.0f);
    /* Glowing halo + flowing Bezier arc from target to puck */
    float tgtX = railR.x + _demoTarget * (railR.z - 22.0f) + 11.0f;
    [ctx drawQuadBezierP0:simd_make_float2(puckX + 11.0f, ry + 20.0f)
                       p1:simd_make_float2((puckX + 11.0f + tgtX) * 0.5f, ry - 14.0f)
                       p2:simd_make_float2(tgtX, ry + 20.0f)
                    color:_ui.theme.accent thickness:2.2f segments:18 dashed:8.0f flowSpeed:32.0f overlay:NO];
    [ctx drawElevatedCard:simd_make_float4(puckX, ry + 9.0f, 22.0f, 22.0f) fill:_ui.theme.accent
                   border:mf_rgba(0xFFFFFF, 1.0f) radius:11.0f elevation:6.0f dark:_dark
                     clip:mf_no_clip() overlay:NO];
    if ([_ui button:"Bounce" rect:simd_make_float4(rx + rw - 80.0f, ry + 5.0f, 80.0f, 28.0f) variant:MF_BTN_SECONDARY]) {
        _demoTarget = (_demoTarget > 0.5f) ? 0.12f : 0.88f;
        mf_ripples_spawn(&_ripples, puckX + 11.0f, ry + 20.0f, 44.0f, 0.42f, 0.01f, 0.52f, 0.78f, 0.8f);
    }
    ry += 52.0f;

    /* Accordion Disclosure */
    float accP = 0.0f;
    [_ui accordionHeader:"GPU Pipeline Telemetry & Accordion" id:"acc_gpu"
                    rect:simd_make_float4(rx, ry, rw, 30.0f) expanded:&_accordionOpen animProgress:&accP];
    if (accP > 0.05f) {
        [ctx drawText:"Zig 0.17 SIMD Springs · Full UTF-8 Arabic RTL · 4 Metal Pipelines"
                    x:(rx + 8.0f) y:(ry + 44.0f) align:MF_ALIGN_LEFT font:MF_FONT_MONO size:10.5f bold:NO
                color:_ui.theme.text_muted alpha:accP clip:mf_no_clip() overlay:NO];
    }

    /* 3. Bottom Row: Sparkline Area Chart + Gradient Bar Chart */
    float y1 = y0 + 336.0f;
    float chartH = fmaxf(140.0f, ctx.viewportHeight - y1 - pad);
    simd_float4 sparkCard = simd_make_float4(pad, y1, colW, chartH);
    [_ui card:sparkCard title:"GPU Antialiased Sparkline & Area Gradient" elevation:8.0f];
    [_ui sparkline:simd_make_float4(sparkCard.x + 18.0f, sparkCard.y + 42.0f, colW - 36.0f, chartH - 58.0f)
            values:_sparkVals count:16 color:_ui.theme.accent fillArea:YES];

    simd_float4 barCard = simd_make_float4(pad * 2.0f + colW, y1, colW, chartH);
    [_ui card:barCard title:"Interactive Gradient Bar Chart" elevation:8.0f];
    const char *bl[6] = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" };
    [_ui barChart:simd_make_float4(barCard.x + 18.0f, barCard.y + 42.0f, colW - 36.0f, chartH - 54.0f)
           values:_barVals labels:bl count:6 color:_ui.theme.success];

    /* 4. Ripples & GPU Particles */
    [ctx drawRipplePool:&_ripples overlay:YES];
    [ctx drawParticlePool:&_particles overlay:YES];

    /* 5. Slide-Over Drawer (with Live Accessibility Controls!) */
    float dx = [_ui beginDrawer:"main_drawer" open:&_drawerOpen width:280.0f fromRight:NO];
    if (dx > -9000.0f) {
        [ctx drawText:"MetalForge Drawer" x:(dx + 18.0f) y:28.0f align:MF_ALIGN_LEFT
                 font:MF_FONT_ROUNDED size:15.0f bold:YES color:_ui.theme.text_primary alpha:1.0f
                 clip:mf_no_clip() overlay:YES];
        BOOL rm = _ui.reducedMotion;
        if ([_ui toggle:"Reduced Motion" id:"a11y_rm" rect:simd_make_float4(dx + 18.0f, 58.0f, 244.0f, 28.0f) value:&rm]) {
            _ui.reducedMotion = rm;
            [_ui announce:(rm ? "Reduced motion enabled" : "Reduced motion disabled")];
        }
        BOOL hc = _ui.highContrast;
        if ([_ui toggle:"High Contrast" id:"a11y_hc" rect:simd_make_float4(dx + 18.0f, 94.0f, 244.0f, 28.0f) value:&hc]) {
            _ui.highContrast = hc;
            [_ui announce:(hc ? "High contrast enabled" : "High contrast disabled")];
        }
        BOOL hap = _ui.hapticsEnabled;
        if ([_ui toggle:"Trackpad Haptics" id:"a11y_hap" rect:simd_make_float4(dx + 18.0f, 130.0f, 244.0f, 28.0f) value:&hap]) {
            _ui.hapticsEnabled = hap;
        }
        if ([_ui button:"Trigger Success Toast" rect:simd_make_float4(dx + 18.0f, 174.0f, 244.0f, 32.0f) variant:MF_BTN_PRIMARY]) {
            [_ui pushToast:"Saved to GPU pipeline!" accentHex:0x10B981 duration:2.5f];
            [_ui announce:"Saved to GPU pipeline"];
        }
        if ([_ui button:"Close Drawer" rect:simd_make_float4(dx + 18.0f, 218.0f, 244.0f, 30.0f) variant:MF_BTN_SECONDARY]) {
            _drawerOpen = NO;
        }
        [_ui endDrawer];
    }

    /* 6. Spring-Scaled Modal Dialog */
    simd_float4 mr;
    if ([_ui beginModal:"demo_modal" open:&_modalOpen size:simd_make_float2(380.0f, 170.0f)
                  title:"MetalForge Modal Dialog" outRect:&mr]) {
        [ctx drawText:"Zero WebView · Zero Electron · 120Hz Pure Metal." x:(mr.x + 20.0f) y:(mr.y + 66.0f)
                align:MF_ALIGN_LEFT font:MF_FONT_SANS size:12.5f bold:NO color:_ui.theme.text_muted alpha:1.0f
                 clip:mf_no_clip() overlay:YES];
        if ([_ui button:"Awesome!" rect:simd_make_float4(mr.x + mr.z - 108.0f, mr.y + mr.w - 46.0f, 88.0f, 30.0f)
                variant:MF_BTN_PRIMARY]) {
            _modalOpen = NO;
        }
        [_ui endModal];
    }

    [_ui endFrame];
    return anim || _ui.needsAnimation;
}

- (void)metalContext:(MFMetalContext *)ctx mouseDownAt:(NSPoint)pt    { (void)ctx; [_ui onMouseDownAt:pt]; }
- (void)metalContext:(MFMetalContext *)ctx mouseDraggedAt:(NSPoint)pt { (void)ctx; [_ui onMouseDraggedAt:pt]; }
- (void)metalContext:(MFMetalContext *)ctx mouseUpAt:(NSPoint)pt      { (void)ctx; [_ui onMouseUpAt:pt]; }
- (void)metalContext:(MFMetalContext *)ctx mouseMovedAt:(NSPoint)pt   { (void)ctx; [_ui onMouseMovedAt:pt]; }
- (void)metalContext:(MFMetalContext *)ctx scrollWithEvent:(NSEvent *)event at:(NSPoint)pt {
    (void)ctx;
    [_ui onScrollEvent:event at:pt];
    [self.gfx wake];
}
- (void)metalContext:(MFMetalContext *)ctx magnify:(CGFloat)magnification at:(NSPoint)pt {
    (void)ctx;
    [_ui onMagnify:magnification at:pt];
    [self.gfx wake];
}
- (void)metalContext:(MFMetalContext *)ctx keyDownWithEvent:(NSEvent *)e { (void)ctx; [_ui onKeyDown:e]; }

- (void)applicationDidFinishLaunching:(NSNotification *)n {
    (void)n;
    [self initState];
    mf_audio_init();

    NSRect frame = NSMakeRect(0, 0, 1080, 620);
    self.window = [[NSWindow alloc] initWithContentRect:frame
                                              styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                         NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable)
                                                backing:NSBackingStoreBuffered defer:NO];
    self.window.title = @"MetalForge — Native macOS Metal UI & Animation Showcase";
    [self.window center];

    self.view = [[MFMetalView alloc] initWithFrame:frame device:MTLCreateSystemDefaultDevice()];
    self.view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.window.contentView = self.view;

    self.gfx = [[MFMetalContext alloc] initWithView:self.view];
    self.gfx.delegate = self;
    self.ui = [[MFUICtx alloc] initWithMetalContext:self.gfx];

    [self.window makeKeyAndOrderFront:nil];
    [self.window makeFirstResponder:self.view];
    [NSApp activate];
}

- (void)applicationWillTerminate:(NSNotification *)n {
    (void)n;
    mf_audio_shutdown();
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return YES;
}

- (int)runVerifyShotsInDir:(NSString *)dir {
    [self initState];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    self.view = [[MFMetalView alloc] initWithFrame:NSMakeRect(0, 0, 1080, 620) device:MTLCreateSystemDefaultDevice()];
    self.gfx = [[MFMetalContext alloc] initWithView:self.view];
    self.gfx.delegate = self;
    self.ui = [[MFUICtx alloc] initWithMetalContext:self.gfx];

    mf_particles_confetti(&_particles, 440.0f, 150.0f, 42);
    mf_ripples_spawn(&_ripples, 440.0f, 150.0f, 68.0f, 0.5f, 0.01f, 0.52f, 0.78f, 0.9f);
    [_ui pushToast:"MetalForge GPU Snapshot Ready" accentHex:0x10B981 duration:3.0f];
    for (int i = 0; i < 12; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:(double)i * 0.016];

    BOOL ok1 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"showcase_light.png"]
                                       width:1080 height:620 dt:(1.0f / 60.0f) time:0.5];

    _dark = YES;
    _drawerOpen = YES;
    _accentIdx = 2;
    _ui.highContrast = YES;
    mf_a11y_focus_next(_ui.a11yTree);
    for (int i = 0; i < 30; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:0.6 + (double)i * 0.016];
    BOOL ok2 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"showcase_dark_drawer.png"]
                                       width:1080 height:620 dt:(1.0f / 60.0f) time:1.1];

    printf("METALFORGE_VERIFY: light=%d dark_drawer=%d\n", ok1 ? 1 : 0, ok2 ? 1 : 0);
    return (ok1 && ok2) ? 0 : 1;
}

@end

int main(int argc, const char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        ShowcaseApp *app = [[ShowcaseApp alloc] init];
        if (argc >= 3 && strcmp(argv[1], "--verify-shots") == 0) {
            return [app runVerifyShotsInDir:[NSString stringWithUTF8String:argv[2]]];
        }
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        [NSApp setDelegate:app];
        [NSApp run];
    }
    return 0;
}
