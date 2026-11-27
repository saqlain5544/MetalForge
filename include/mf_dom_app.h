#ifndef MF_DOM_APP_H
#define MF_DOM_APP_H

/* =========================================================================
 * MetalForge Pure-C11 Native macOS DOM Application Runtime (mf_dom_app)
 *
 * Build and ship complete 120Hz Apple Silicon Metal desktop applications
 * with ZERO Objective-C boilerplate:
 *   - 100% pure-C11, C++17, and Objective-C ARC clean header
 *   - Automatic NSApplication, NSWindow, MFMetalView, MFMetalContext & MFDomHost
 *   - 0% CPU/GPU idle sleep when animations & events settle
 *   - Optional CoreAudio DSP lifecycle (`enable_audio`)
 *   - Live macOS Dark/Light appearance tracking (`follow_system_theme`)
 *   - Live macOS VoiceOver accessibility sync (`enable_a11y`)
 *   - Automatic per-frame reactive signal sync (`auto_sync_signals`)
 *   - Headless offscreen Retina PNG snapshot rendering (`mf_dom_app_render_snapshot`)
 *   - Strictly zero-leak teardown across owned GPU images, DOM tools & a11y
 * ========================================================================= */

#include "mf_dom.h"
#include "mf_reactive.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MfDomApp MfDomApp;

typedef void (*MfDomAppMountFn)(MfDomApp *app, MfDom *dom, void *userdata);
typedef void (*MfDomAppFrameFn)(MfDomApp *app, MfDom *dom, float dt, double time_sec, void *userdata);
typedef void (*MfDomAppShutdownFn)(MfDomApp *app, MfDom *dom, void *userdata);
typedef void (*MfDomAppKeyActionFn)(MfDomApp *app, uint32_t action_id, void *userdata);

typedef struct {
    const char        *title;
    float              width;
    float              height;
    float              min_width;
    float              min_height;
    bool               enable_audio;        /* Auto-calls mf_audio_init() / mf_audio_shutdown() */
    bool               follow_system_theme; /* Tracks macOS Dark/Light mode via mf_os_is_dark_mode() + NSApp appearance */
    bool               initial_dark_mode;   /* Used when !follow_system_theme */
    bool               enable_a11y;         /* Auto-syncs mf_dom_sync_a11y() into MFMetalView.a11yTree */
    bool               auto_sync_signals;   /* Auto-runs mf_dom_sync_signals() every frame */
    MfDomAppMountFn    on_mount;
    MfDomAppFrameFn    on_frame;
    MfDomAppShutdownFn on_shutdown;
    void              *userdata;
} MfDomAppConfig;

static inline MfDomAppConfig mf_dom_app_config_default(const char *title, float w, float h) {
    MfDomAppConfig cfg;
    cfg.title               = (title && title[0] != '\0') ? title : "MetalForge App";
    cfg.width               = (w > 0.0f) ? w : 1140.0f;
    cfg.height              = (h > 0.0f) ? h : 760.0f;
    cfg.min_width           = (cfg.width < 640.0f) ? cfg.width : 640.0f;
    cfg.min_height          = (cfg.height < 420.0f) ? cfg.height : 420.0f;
    cfg.enable_audio        = true;
    cfg.follow_system_theme = true;
    cfg.initial_dark_mode   = true;
    cfg.enable_a11y         = true;
    cfg.auto_sync_signals   = true;
    cfg.on_mount            = NULL;
    cfg.on_frame            = NULL;
    cfg.on_shutdown         = NULL;
    cfg.userdata            = NULL;
    return cfg;
}

/* =========================================================================
 * 1. Application Entry Points (Interactive 120Hz Window & Headless Snapshot)
 * ========================================================================= */

/* Launches a native macOS Metal window, invokes on_mount, runs the 120Hz
 * event loop (with 0% idle GPU/CPU sleep), and invokes on_shutdown on exit.
 * Returns 0 on clean exit, non-zero on initialization error. */
int  mf_dom_app_run(const MfDomAppConfig *cfg);

/* Headless offscreen Retina PNG renderer for visual regression & CI testing
 * of any pure-C DOM application. Invokes on_mount, steps `warmup_frames`
 * frames at `dt`, renders a 2x Retina PNG to `png_path`, and invokes
 * on_shutdown with strictly zero leaks. */
bool mf_dom_app_render_snapshot(const MfDomAppConfig *cfg,
                                const char *png_path,
                                int warmup_frames,
                                float dt);

/* =========================================================================
 * 2. Runtime Handle Controls, Theme, Toast & Telemetry
 * ========================================================================= */

MfDom *mf_dom_app_dom(MfDomApp *app);
void   mf_dom_app_wake(MfDomApp *app);
void   mf_dom_app_quit(MfDomApp *app);
void   mf_dom_app_set_title(MfDomApp *app, const char *title);
void   mf_dom_app_set_dark_mode(MfDomApp *app, bool dark);
bool   mf_dom_app_is_dark_mode(const MfDomApp *app);
void   mf_dom_app_toast(MfDomApp *app, const char *message, uint32_t accent_hex, float duration_sec);
float  mf_dom_app_last_layout_us(const MfDomApp *app);
float  mf_dom_app_fps(const MfDomApp *app);

/* Read-only access to the live VoiceOver accessibility tree (NULL if !enable_a11y). */
const MfA11yTree *mf_dom_app_a11y_tree(const MfDomApp *app);

/* =========================================================================
 * 3. GPU Image Registry (Owned & Auto-Released on Unregister / Shutdown)
 * ========================================================================= */

uint32_t mf_dom_app_load_image_file(MfDomApp *app, const char *name, const char *path);
uint32_t mf_dom_app_create_image_rgba8(MfDomApp *app, const char *name,
                                       const uint8_t *rgba, uint32_t w, uint32_t h);
void     mf_dom_app_unregister_image(MfDomApp *app, const char *name);

/* =========================================================================
 * 4. Context-Scoped Chord Keymap Attachment
 * ========================================================================= */

/* Attaches a caller-owned MfKeymap (pass keymap == NULL to detach). */
bool mf_dom_app_attach_keymap(MfDomApp *app,
                              MfKeymap *keymap,
                              const char *context_name,
                              void (*on_action)(MfDomApp *app, uint32_t action_id, void *ud),
                              void *ud);

/* =========================================================================
 * 5. Pure-C Bridges for Native `<mf-chart>` & `<mf-particles>` Elements
 * ========================================================================= */

bool mf_dom_app_set_chart_sparkline(MfDomApp *app,
                                    uint32_t node_id,
                                    const float *values,
                                    uint32_t count,
                                    MfColor4 color,
                                    bool fill_area);

bool mf_dom_app_set_chart_donut(MfDomApp *app,
                                uint32_t node_id,
                                const char *const *labels,
                                const float *values,
                                const MfColor4 *colors,
                                uint32_t count,
                                float inner_ratio);

bool mf_dom_app_spawn_particles(MfDomApp *app,
                                uint32_t node_id,
                                float x,
                                float y,
                                bool confetti);

bool mf_dom_app_spawn_ripple(MfDomApp *app,
                             uint32_t node_id,
                             float x,
                             float y);

#ifdef __cplusplus
}
#endif

#endif /* MF_DOM_APP_H */
