#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import <MetalKit/MetalKit.h>
#import <QuartzCore/QuartzCore.h>
#import <simd/simd.h>

#import "mf_dom_app.h"
#import "mf_dom_metal.h"
#include "mf_audio.h"
#include "mf_platform.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* =========================================================================
 * Internal Helpers (Sanitization, Keystroke Mapping, Clear Color)
 * ========================================================================= */

static void *kMfDomAppAppearanceCtx = &kMfDomAppAppearanceCtx;

static inline float mf_dom_app_sanitize_dim(float v, float fallback, float lo, float hi) {
    if (!isfinite(v) || v <= 0.0f) return fallback;
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

static inline simd_float4 mf_dom_app_clear_color(BOOL dark) {
    return dark ? mf_rgba(0x0B1020u, 1.0f) : mf_rgba(0xF8FAFCu, 1.0f);
}

static inline simd_float4 mf_dom_app_color4_to_simd(MfColor4 c) {
    float r = isfinite(c.r) ? c.r : 0.0f;
    float g = isfinite(c.g) ? c.g : 0.0f;
    float b = isfinite(c.b) ? c.b : 0.0f;
    float a = isfinite(c.a) ? c.a : 1.0f;
    return simd_make_float4(r, g, b, a);
}

static MfKeyStroke mf_dom_app_keystroke_from_event(NSEvent *event) {
    MfKeyStroke ks = { .keycode = MF_KEY_NONE, .modifiers = MF_MOD_NONE };
    if (!event) return ks;

    NSEventModifierFlags mods = event.modifierFlags;
    if (mods & NSEventModifierFlagShift)   ks.modifiers |= MF_MOD_SHIFT;
    if (mods & NSEventModifierFlagControl) ks.modifiers |= MF_MOD_CTRL;
    if (mods & NSEventModifierFlagOption)  ks.modifiers |= MF_MOD_ALT;
    if (mods & NSEventModifierFlagCommand) ks.modifiers |= MF_MOD_CMD;

    uint16_t kc = event.keyCode;
    switch (kc) {
        case 36:  case 76: ks.keycode = MF_KEY_ENTER;     return ks;
        case 53:           ks.keycode = MF_KEY_ESCAPE;    return ks;
        case 48:           ks.keycode = MF_KEY_TAB;       return ks;
        case 51:           ks.keycode = MF_KEY_BACKSPACE; return ks;
        case 117:          ks.keycode = MF_KEY_DELETE;    return ks;
        case 49:           ks.keycode = MF_KEY_SPACE;     return ks;
        case 126:          ks.keycode = MF_KEY_UP;        return ks;
        case 125:          ks.keycode = MF_KEY_DOWN;      return ks;
        case 123:          ks.keycode = MF_KEY_LEFT;      return ks;
        case 124:          ks.keycode = MF_KEY_RIGHT;     return ks;
        case 115:          ks.keycode = MF_KEY_HOME;      return ks;
        case 119:          ks.keycode = MF_KEY_END;       return ks;
        case 116:          ks.keycode = MF_KEY_PAGE_UP;   return ks;
        case 121:          ks.keycode = MF_KEY_PAGE_DOWN; return ks;
        case 122:          ks.keycode = MF_KEY_F1;        return ks;
        case 120:          ks.keycode = MF_KEY_F2;        return ks;
        case 99:           ks.keycode = MF_KEY_F3;        return ks;
        case 118:          ks.keycode = MF_KEY_F4;        return ks;
        case 96:           ks.keycode = MF_KEY_F5;        return ks;
        case 97:           ks.keycode = MF_KEY_F6;        return ks;
        case 98:           ks.keycode = MF_KEY_F7;        return ks;
        case 100:          ks.keycode = MF_KEY_F8;        return ks;
        case 101:          ks.keycode = MF_KEY_F9;        return ks;
        case 109:          ks.keycode = MF_KEY_F10;       return ks;
        case 103:          ks.keycode = MF_KEY_F11;       return ks;
        case 111:          ks.keycode = MF_KEY_F12;       return ks;
        default: break;
    }

    NSString *chars = event.charactersIgnoringModifiers;
    if (chars.length > 0) {
        unichar ch = [chars characterAtIndex:0];
        if (ch >= 'a' && ch <= 'z') ch = (unichar)(ch - 'a' + 'A');
        if (ch >= 0x20 && ch <= 0x7E) {
            ks.keycode = (uint16_t)ch;
        }
    }
    return ks;
}

static void mf_dom_app_install_default_menus(NSString *appTitle) {
    if ([NSApp mainMenu] != nil) return;

    NSString *title = (appTitle && appTitle.length > 0) ? appTitle : @"MetalForge App";
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"MainMenu"];

    /* Application menu (Hide / Quit Cmd+Q) */
    NSMenuItem *appItem = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:title];
    [appMenu addItemWithTitle:[NSString stringWithFormat:@"Hide %@", title]
                       action:@selector(hide:)
                keyEquivalent:@"h"];
    NSMenuItem *hideOthers = [appMenu addItemWithTitle:@"Hide Others"
                                                action:@selector(hideOtherApplications:)
                                         keyEquivalent:@"h"];
    hideOthers.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
    [appMenu addItemWithTitle:@"Show All" action:@selector(unhideAllApplications:) keyEquivalent:@""];
    [appMenu addItem:[NSMenuItem separatorItem]];
    [appMenu addItemWithTitle:[NSString stringWithFormat:@"Quit %@", title]
                       action:@selector(terminate:)
                keyEquivalent:@"q"];
    appItem.submenu = appMenu;
    [mainMenu addItem:appItem];

    /* Window menu (Close Cmd+W / Minimize Cmd+M) */
    NSMenuItem *winItem = [[NSMenuItem alloc] initWithTitle:@"Window" action:nil keyEquivalent:@""];
    NSMenu *winMenu = [[NSMenu alloc] initWithTitle:@"Window"];
    [winMenu addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [winMenu addItemWithTitle:@"Close Window" action:@selector(performClose:) keyEquivalent:@"w"];
    winItem.submenu = winMenu;
    [mainMenu addItem:winItem];

    [NSApp setMainMenu:mainMenu];
    [NSApp setWindowsMenu:winMenu];
}

/* =========================================================================
 * Opaque C Handle & Objective-C Application Controller
 * ========================================================================= */

@class MFDomAppController;

struct MfDomApp {
    __unsafe_unretained MFDomAppController *controller;
};

@interface MFDomAppController : NSObject <NSApplicationDelegate, NSWindowDelegate, MFMetalSceneDelegate> {
@public
    MfDomAppConfig _cfg;
    char           _titleBuf[256];
    float          _initW;
    float          _initH;
    float          _minW;
    float          _minH;
    struct MfDomApp _cHandle;

    NSWindow       *_window;
    MFMetalView    *_view;
    MFMetalContext *_gfx;
    MFDomHost      *_host;
    MfA11yTree     *_a11yTree;
    NSMutableDictionary<NSString *, NSNumber *> *_ownedImages;

    BOOL _headless;
    BOOL _audioInitialized;
    BOOL _observingAppearance;
    BOOL _followSystemTheme;
    BOOL _darkMode;
    BOOL _mounted;
    BOOL _shutdownCalled;
    BOOL _initFailed;

    MfKeymap            *_keymap;
    char                 _keymapContext[MF_KEYMAP_CONTEXT_MAX];
    MfDomAppKeyActionFn  _keymapActionFn;
    void                *_keymapActionUd;
}

- (instancetype)initWithConfig:(const MfDomAppConfig *)cfg headless:(BOOL)headless;
- (BOOL)setupPipeline;
- (void)shutdownOnce;
- (void)applyDarkMode:(BOOL)dark overrideFollowSystem:(BOOL)overrideFollow;
- (void)setTitleCString:(const char *)title;
- (uint32_t)registerOwnedImageId:(uint32_t)imgId forName:(NSString *)name;
- (void)unregisterImageByName:(NSString *)name;

@end

@implementation MFDomAppController

- (instancetype)initWithConfig:(const MfDomAppConfig *)cfg headless:(BOOL)headless {
    if ((self = [super init])) {
        _cfg = *cfg;
        const char *t = (cfg->title && cfg->title[0] != '\0') ? cfg->title : "MetalForge App";
        snprintf(_titleBuf, sizeof(_titleBuf), "%s", t);
        _cfg.title = _titleBuf;

        _initW = mf_dom_app_sanitize_dim(cfg->width, 1140.0f, 64.0f, 8192.0f);
        _initH = mf_dom_app_sanitize_dim(cfg->height, 760.0f, 64.0f, 8192.0f);
        _minW  = mf_dom_app_sanitize_dim(cfg->min_width, fminf(_initW, 640.0f), 64.0f, _initW);
        _minH  = mf_dom_app_sanitize_dim(cfg->min_height, fminf(_initH, 420.0f), 64.0f, _initH);

        _cHandle.controller = self;
        _ownedImages = [NSMutableDictionary dictionary];
        _headless = headless;
        _followSystemTheme = cfg->follow_system_theme ? YES : NO;
        _darkMode = cfg->initial_dark_mode ? YES : NO;
        _keymap = NULL;
        _keymapContext[0] = '\0';
        _keymapActionFn = NULL;
        _keymapActionUd = NULL;
    }
    return self;
}

- (void)dealloc {
    [self shutdownOnce];
}

- (void)_syncWindowAppearance {
    if (!_window) return;
    if (_followSystemTheme) {
        _window.appearance = nil;
    } else {
        NSAppearanceName name = _darkMode ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua;
        _window.appearance = [NSAppearance appearanceNamed:name];
    }
}

- (void)applyDarkMode:(BOOL)dark overrideFollowSystem:(BOOL)overrideFollow {
    if (overrideFollow) {
        _followSystemTheme = NO;
    }
    _darkMode = dark;
    if (_host) _host.darkMode = _darkMode;
    if (_gfx)  _gfx.clearColor = mf_dom_app_clear_color(_darkMode);
    [self _syncWindowAppearance];
    if (_gfx) [_gfx wake];
}

- (void)setTitleCString:(const char *)title {
    if (!title) return;
    snprintf(_titleBuf, sizeof(_titleBuf), "%s", title);
    _cfg.title = _titleBuf;
    if (_window) {
        NSString *ns = [NSString stringWithUTF8String:_titleBuf];
        if (ns) _window.title = ns;
    }
}

- (uint32_t)registerOwnedImageId:(uint32_t)imgId forName:(NSString *)name {
    if (imgId == 0u || !name || name.length == 0 || !_host || !_gfx) {
        if (imgId != 0u && _gfx) [_gfx releaseImage:imgId];
        return 0u;
    }
    NSNumber *prev = _ownedImages[name];
    if (prev && prev.unsignedIntValue != imgId) {
        [_host unregisterImageForName:name];
        [_gfx releaseImage:prev.unsignedIntValue];
    }
    _ownedImages[name] = @(imgId);
    [_host registerImageId:imgId forName:name];
    [_gfx wake];
    return imgId;
}

- (void)unregisterImageByName:(NSString *)name {
    if (!name || name.length == 0) return;
    if (_host) [_host unregisterImageForName:name];
    NSNumber *prev = _ownedImages[name];
    if (prev) {
        if (_gfx) [_gfx releaseImage:prev.unsignedIntValue];
        [_ownedImages removeObjectForKey:name];
    }
    if (_gfx) [_gfx wake];
}

- (BOOL)setupPipeline {
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    if (!dev) {
        _initFailed = YES;
        return NO;
    }

    if (_followSystemTheme) {
        if (!_headless || NSApp != nil) {
            _darkMode = mf_os_is_dark_mode() ? YES : NO;
        } else {
            _darkMode = _cfg.initial_dark_mode ? YES : NO;
        }
    } else {
        _darkMode = _cfg.initial_dark_mode ? YES : NO;
    }

    NSRect frame = NSMakeRect(0.0, 0.0, (CGFloat)_initW, (CGFloat)_initH);
    _view = [[MFMetalView alloc] initWithFrame:frame device:dev];
    if (!_view) {
        _initFailed = YES;
        return NO;
    }

    _gfx = [[MFMetalContext alloc] initWithView:_view];
    if (!_gfx) {
        _view = nil;
        _initFailed = YES;
        return NO;
    }

    _host = [[MFDomHost alloc] initWithMetalContext:_gfx];
    if (!_host || !_host.dom) {
        _host = nil;
        _gfx = nil;
        _view = nil;
        _initFailed = YES;
        return NO;
    }

    if (_cfg.enable_a11y) {
        _a11yTree = (MfA11yTree *)calloc(1, sizeof(MfA11yTree));
        if (_a11yTree) {
            mf_a11y_init(_a11yTree);
            _view.a11yTree = _a11yTree;
        }
    }

    _host.darkMode = _darkMode;
    _gfx.clearColor = mf_dom_app_clear_color(_darkMode);
    _gfx.delegate = self;

    if (!_headless) {
        if (_cfg.enable_audio) {
            _audioInitialized = mf_audio_init() ? YES : NO;
        }

        NSWindowStyleMask style = NSWindowStyleMaskTitled |
                                  NSWindowStyleMaskClosable |
                                  NSWindowStyleMaskMiniaturizable |
                                  NSWindowStyleMaskResizable;
        _window = [[NSWindow alloc] initWithContentRect:frame
                                              styleMask:style
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
        NSString *nsTitle = [NSString stringWithUTF8String:_titleBuf] ?: @"MetalForge App";
        _window.title = nsTitle;
        _window.minSize = NSMakeSize((CGFloat)_minW, (CGFloat)_minH);
        _window.delegate = self;
        _view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        _window.contentView = _view;
        [self _syncWindowAppearance];
        [_window center];

        if (_followSystemTheme && NSApp != nil && !_observingAppearance) {
            [NSApp addObserver:self
                    forKeyPath:@"effectiveAppearance"
                       options:NSKeyValueObservingOptionNew
                       context:kMfDomAppAppearanceCtx];
            _observingAppearance = YES;
        }
    }

    _mounted = YES;
    if (_cfg.on_mount) {
        _cfg.on_mount(&_cHandle, _host.dom, _cfg.userdata);
    }

    if (!_headless && _window) {
        [_gfx wake];
        [_window makeKeyAndOrderFront:nil];
        [_window makeFirstResponder:_view];
        [NSApp activate];
    }

    return YES;
}

- (void)shutdownOnce {
    if (_shutdownCalled) return;
    _shutdownCalled = YES;

    if (_mounted && _cfg.on_shutdown && _host && _host.dom) {
        _cfg.on_shutdown(&_cHandle, _host.dom, _cfg.userdata);
    }
    _mounted = NO;

    if (_observingAppearance && NSApp != nil) {
        [NSApp removeObserver:self forKeyPath:@"effectiveAppearance" context:kMfDomAppAppearanceCtx];
        _observingAppearance = NO;
    }

    if (_view) {
        _view.a11yTree = NULL;
    }
    if (_a11yTree) {
        free(_a11yTree);
        _a11yTree = NULL;
    }

    if (_ownedImages.count > 0) {
        NSArray<NSString *> *keys = [_ownedImages allKeys];
        for (NSString *k in keys) {
            NSNumber *num = _ownedImages[k];
            if (_host) [_host unregisterImageForName:k];
            if (_gfx && num) [_gfx releaseImage:num.unsignedIntValue];
        }
        [_ownedImages removeAllObjects];
    }

    if (_gfx) {
        _gfx.delegate = nil;
    }
    if (_host) {
        [_host resetDocument];
        _host = nil;
    }
    if (_window) {
        _window.delegate = nil;
        _window.contentView = nil;
        _window = nil;
    }
    _view = nil;
    _gfx = nil;

    if (_audioInitialized) {
        mf_audio_shutdown();
        _audioInitialized = NO;
    }

    _keymap = NULL;
    _keymapActionFn = NULL;
    _keymapActionUd = NULL;
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(void *)context {
    if (context == kMfDomAppAppearanceCtx) {
        (void)keyPath; (void)object; (void)change;
        if (_followSystemTheme) {
            BOOL sysDark = mf_os_is_dark_mode() ? YES : NO;
            if (sysDark != _darkMode) {
                [self applyDarkMode:sysDark overrideFollowSystem:NO];
            }
        }
        return;
    }
    [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

/* =========================================================================
 * NSApplicationDelegate & NSWindowDelegate
 * ========================================================================= */

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    if (![self setupPipeline]) {
        [NSApp terminate:nil];
    }
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    [self shutdownOnce];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return YES;
}

- (void)windowWillClose:(NSNotification *)notification {
    (void)notification;
    if (_window) {
        _window.delegate = nil;
    }
}

/* =========================================================================
 * MFMetalSceneDelegate (120Hz Render Loop, Input & Keymap Dispatch)
 * ========================================================================= */

- (BOOL)metalContext:(MFMetalContext *)ctx updateAndDrawWithDt:(float)dt time:(double)nowSec {
    (void)ctx;
    if (!_host || !_host.dom) return NO;

    if (_followSystemTheme && !_headless) {
        BOOL sysDark = mf_os_is_dark_mode() ? YES : NO;
        if (sysDark != _darkMode) {
            _darkMode = sysDark;
            _host.darkMode = _darkMode;
            _gfx.clearColor = mf_dom_app_clear_color(_darkMode);
        }
    }

    if (_cfg.on_frame) {
        _cfg.on_frame(&_cHandle, _host.dom, dt, nowSec, _cfg.userdata);
    }

    if (_cfg.auto_sync_signals) {
        [_host syncSignals];
    }

    BOOL anim = [_host updateAndRenderWithDt:dt time:nowSec];

    if (_cfg.enable_a11y && _a11yTree != NULL) {
        [_host syncAccessibilityToTree:_a11yTree];
    }

    return anim;
}

- (void)metalContext:(MFMetalContext *)ctx mouseMovedAt:(NSPoint)pt {
    (void)ctx;
    if (_host && [_host handleMouseMovedAt:pt]) [_gfx wake];
}

- (void)metalContext:(MFMetalContext *)ctx mouseDownAt:(NSPoint)pt {
    (void)ctx;
    if (_host && [_host handleMouseDownAt:pt]) [_gfx wake];
}

- (void)metalContext:(MFMetalContext *)ctx mouseDownAt:(NSPoint)pt pressure:(float)pressure {
    (void)ctx;
    if (_host && [_host handleMouseDownAt:pt pressure:pressure]) [_gfx wake];
}

- (void)metalContext:(MFMetalContext *)ctx mouseDraggedAt:(NSPoint)pt {
    (void)ctx;
    if (_host && [_host handleMouseDraggedAt:pt]) [_gfx wake];
}

- (void)metalContext:(MFMetalContext *)ctx mouseDraggedAt:(NSPoint)pt pressure:(float)pressure {
    (void)ctx;
    if (_host && [_host handleMouseDraggedAt:pt pressure:pressure]) [_gfx wake];
}

- (void)metalContext:(MFMetalContext *)ctx mouseUpAt:(NSPoint)pt {
    (void)ctx;
    if (_host && [_host handleMouseUpAt:pt]) [_gfx wake];
}

- (void)metalContext:(MFMetalContext *)ctx scrollWithEvent:(NSEvent *)event at:(NSPoint)pt {
    (void)ctx;
    if (_host && [_host handleScrollEvent:event at:pt]) [_gfx wake];
}

- (void)metalContext:(MFMetalContext *)ctx keyDownWithEvent:(NSEvent *)event {
    (void)ctx;
    if (!_host || !event) return;

    if (_keymap && _keymapActionFn) {
        MfKeyStroke stroke = mf_dom_app_keystroke_from_event(event);
        BOOL textFocused = [_host hasFocusedTextInput];
        BOOL allowKeymap = !textFocused ||
                           ((stroke.modifiers & (MF_MOD_CMD | MF_MOD_CTRL)) != 0u) ||
                           (stroke.keycode == MF_KEY_ESCAPE);
        if (allowKeymap && stroke.keycode != MF_KEY_NONE) {
            uint64_t nowMs = (uint64_t)(CACurrentMediaTime() * 1000.0);
            uint32_t actionId = 0u;
            const char *ctxName = _keymapContext[0] ? _keymapContext : "global";
            MfKeymapDispatchResult res = mf_keymap_dispatch(_keymap, ctxName, stroke, nowMs, &actionId);
            if (res == MF_KEYMAP_MATCHED) {
                _keymapActionFn(&_cHandle, actionId, _keymapActionUd);
                [_gfx wake];
                return;
            } else if (res == MF_KEYMAP_PENDING_CHORD) {
                [_gfx wake];
                return;
            }
        }
    }

    if ([_host handleKeyDownEvent:event]) {
        [_gfx wake];
    }
}

@end

/* =========================================================================
 * Public Pure-C API Implementation
 * ========================================================================= */

int mf_dom_app_run(const MfDomAppConfig *cfg) {
    if (!cfg) return -1;
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];

        MFDomAppController *ctrl = [[MFDomAppController alloc] initWithConfig:cfg headless:NO];
        NSString *nsTitle = [NSString stringWithUTF8String:ctrl->_titleBuf] ?: @"MetalForge App";
        mf_dom_app_install_default_menus(nsTitle);

        [NSApp setDelegate:ctrl];
        [NSApp run];
        [ctrl shutdownOnce];
        [NSApp setDelegate:nil];
        return ctrl->_initFailed ? -1 : 0;
    }
}

bool mf_dom_app_render_snapshot(const MfDomAppConfig *cfg,
                                const char *png_path,
                                int warmup_frames,
                                float dt) {
    if (!cfg || !png_path || png_path[0] == '\0') return false;
    @autoreleasepool {
        NSString *outPath = [NSString stringWithUTF8String:png_path];
        if (!outPath || outPath.length == 0) return false;

        NSString *parentDir = [outPath stringByDeletingLastPathComponent];
        if (parentDir && parentDir.length > 0) {
            [[NSFileManager defaultManager] createDirectoryAtPath:parentDir
                                      withIntermediateDirectories:YES
                                                       attributes:nil
                                                            error:nil];
        }

        float stepDt = (isfinite(dt) && dt > 0.0f && dt <= 1.0f) ? dt : (1.0f / 60.0f);
        int warm = warmup_frames;
        if (warm < 0) warm = 0;
        if (warm > 600) warm = 600;

        MFDomAppController *ctrl = [[MFDomAppController alloc] initWithConfig:cfg headless:YES];
        if (![ctrl setupPipeline]) {
            [ctrl shutdownOnce];
            return false;
        }

        for (int i = 0; i < warm; i++) {
            double t = (double)i * (double)stepDt;
            [ctrl metalContext:ctrl->_gfx updateAndDrawWithDt:stepDt time:t];
        }

        double snapTime = (double)warm * (double)stepDt;
        BOOL ok = [ctrl->_gfx renderSnapshotToPng:outPath
                                            width:(int)lroundf(ctrl->_initW)
                                           height:(int)lroundf(ctrl->_initH)
                                               dt:stepDt
                                             time:snapTime];
        [ctrl shutdownOnce];
        return ok ? true : false;
    }
}

MfDom *mf_dom_app_dom(MfDomApp *app) {
    if (!app || !app->controller) return NULL;
    return app->controller->_host ? app->controller->_host.dom : NULL;
}

void mf_dom_app_wake(MfDomApp *app) {
    if (!app || !app->controller) return;
    if (app->controller->_gfx) {
        [app->controller->_gfx wake];
    }
}

void mf_dom_app_quit(MfDomApp *app) {
    if (!app || !app->controller) return;
    MFDomAppController *ctrl = app->controller;
    if (!ctrl->_headless && NSApp != nil) {
        [NSApp terminate:nil];
    }
}

void mf_dom_app_set_title(MfDomApp *app, const char *title) {
    if (!app || !app->controller || !title) return;
    [app->controller setTitleCString:title];
}

void mf_dom_app_set_dark_mode(MfDomApp *app, bool dark) {
    if (!app || !app->controller) return;
    [app->controller applyDarkMode:(dark ? YES : NO) overrideFollowSystem:YES];
}

bool mf_dom_app_is_dark_mode(const MfDomApp *app) {
    if (!app || !app->controller) return false;
    return app->controller->_darkMode ? true : false;
}

void mf_dom_app_toast(MfDomApp *app, const char *message, uint32_t accent_hex, float duration_sec) {
    if (!app || !app->controller || !app->controller->_host || !message || message[0] == '\0') return;
    @autoreleasepool {
        NSString *ns = [NSString stringWithUTF8String:message];
        if (ns && ns.length > 0) {
            [app->controller->_host pushToast:ns accentHex:accent_hex duration:duration_sec];
        }
    }
}

uint32_t mf_dom_app_load_image_file(MfDomApp *app, const char *name, const char *path) {
    if (!app || !app->controller || !app->controller->_gfx || !app->controller->_host) return 0u;
    if (!name || name[0] == '\0' || !path || path[0] == '\0') return 0u;
    @autoreleasepool {
        NSString *nsName = [NSString stringWithUTF8String:name];
        NSString *nsPath = [NSString stringWithUTF8String:path];
        if (!nsName || !nsPath) return 0u;
        uint32_t imgId = [app->controller->_gfx loadImageFromFile:nsPath];
        if (imgId == 0u) return 0u;
        return [app->controller registerOwnedImageId:imgId forName:nsName];
    }
}

uint32_t mf_dom_app_create_image_rgba8(MfDomApp *app, const char *name,
                                       const uint8_t *rgba, uint32_t w, uint32_t h) {
    if (!app || !app->controller || !app->controller->_gfx || !app->controller->_host) return 0u;
    if (!name || name[0] == '\0' || !rgba || w == 0u || h == 0u) return 0u;
    @autoreleasepool {
        NSString *nsName = [NSString stringWithUTF8String:name];
        if (!nsName) return 0u;
        uint32_t imgId = [app->controller->_gfx createImageFromRGBA8:rgba width:w height:h];
        if (imgId == 0u) return 0u;
        return [app->controller registerOwnedImageId:imgId forName:nsName];
    }
}

void mf_dom_app_unregister_image(MfDomApp *app, const char *name) {
    if (!app || !app->controller || !name || name[0] == '\0') return;
    @autoreleasepool {
        NSString *nsName = [NSString stringWithUTF8String:name];
        if (nsName) {
            [app->controller unregisterImageByName:nsName];
        }
    }
}

bool mf_dom_app_attach_keymap(MfDomApp *app,
                              MfKeymap *keymap,
                              const char *context_name,
                              void (*on_action)(MfDomApp *app, uint32_t action_id, void *ud),
                              void *ud) {
    if (!app || !app->controller) return false;
    MFDomAppController *ctrl = app->controller;
    if (!keymap) {
        ctrl->_keymap = NULL;
        ctrl->_keymapContext[0] = '\0';
        ctrl->_keymapActionFn = NULL;
        ctrl->_keymapActionUd = NULL;
        return true;
    }
    ctrl->_keymap = keymap;
    const char *ctx = (context_name && context_name[0] != '\0') ? context_name : "global";
    snprintf(ctrl->_keymapContext, sizeof(ctrl->_keymapContext), "%s", ctx);
    ctrl->_keymapActionFn = on_action;
    ctrl->_keymapActionUd = ud;
    return true;
}

float mf_dom_app_last_layout_us(const MfDomApp *app) {
    if (!app || !app->controller || !app->controller->_host) return 0.0f;
    return app->controller->_host.lastLayoutUs;
}

float mf_dom_app_fps(const MfDomApp *app) {
    if (!app || !app->controller || !app->controller->_gfx) return 0.0f;
    return app->controller->_gfx.smoothedFps;
}

const MfA11yTree *mf_dom_app_a11y_tree(const MfDomApp *app) {
    if (!app || !app->controller) return NULL;
    return app->controller->_a11yTree;
}

bool mf_dom_app_set_chart_sparkline(MfDomApp *app,
                                    uint32_t node_id,
                                    const float *values,
                                    uint32_t count,
                                    MfColor4 color,
                                    bool fill_area) {
    if (!app || !app->controller || !app->controller->_host || node_id == MF_DOM_INVALID) return false;
    return [app->controller->_host setChartSparkline:values
                                               count:count
                                               color:mf_dom_app_color4_to_simd(color)
                                            fillArea:(fill_area ? YES : NO)
                                           forNodeId:node_id] ? true : false;
}

bool mf_dom_app_set_chart_donut(MfDomApp *app,
                                uint32_t node_id,
                                const char *const *labels,
                                const float *values,
                                const MfColor4 *colors,
                                uint32_t count,
                                float inner_ratio) {
    if (!app || !app->controller || !app->controller->_host || node_id == MF_DOM_INVALID) return false;
    if (!values || count == 0u) {
        return [app->controller->_host setChartDonut:NULL
                                               count:0u
                                          innerRatio:inner_ratio
                                           forNodeId:node_id] ? true : false;
    }
    enum { kMaxDonut = 32 };
    uint32_t n = count < (uint32_t)kMaxDonut ? count : (uint32_t)kMaxDonut;
    MfDomDonutItem items[kMaxDonut];
    for (uint32_t i = 0u; i < n; i++) {
        items[i].label = (labels && labels[i]) ? labels[i] : "";
        items[i].value = isfinite(values[i]) ? values[i] : 0.0f;
        if (colors) {
            items[i].color = mf_dom_app_color4_to_simd(colors[i]);
        } else {
            items[i].color = simd_make_float4(NAN, NAN, NAN, NAN); /* Triggers host theme palette fallback */
        }
    }
    return [app->controller->_host setChartDonut:items
                                           count:n
                                      innerRatio:inner_ratio
                                       forNodeId:node_id] ? true : false;
}

bool mf_dom_app_spawn_particles(MfDomApp *app,
                                uint32_t node_id,
                                float x,
                                float y,
                                bool confetti) {
    if (!app || !app->controller || !app->controller->_host || node_id == MF_DOM_INVALID) return false;
    if (!isfinite(x) || !isfinite(y)) return false;
    return [app->controller->_host spawnParticlesAt:simd_make_float2(x, y)
                                          forNodeId:node_id
                                           confetti:(confetti ? YES : NO)] ? true : false;
}

bool mf_dom_app_spawn_ripple(MfDomApp *app,
                             uint32_t node_id,
                             float x,
                             float y) {
    if (!app || !app->controller || !app->controller->_host || node_id == MF_DOM_INVALID) return false;
    if (!isfinite(x) || !isfinite(y)) return false;
    return [app->controller->_host spawnRippleAt:simd_make_float2(x, y)
                                       forNodeId:node_id] ? true : false;
}
