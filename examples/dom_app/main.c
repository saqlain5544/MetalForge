/* =========================================================================
 * MetalForge Pulse — 100% Pure-C11 Native macOS DOM Desktop Application
 *
 * ZERO Objective-C! ZERO JavaScript! ZERO WebView! ZERO Garbage Collector!
 *
 * Showcases:
 *   - `mf_dom_app_run` & `mf_dom_app_render_snapshot` pure-C runtime
 *   - Declarative HTML + CSS Grid L2 + live OKLCH theme (`mf_dom_apply_oklch_seed`)
 *   - `<mf-svg>` built-in vector icons & procedural RGBA8 GPU artwork
 *   - `<mf-color-wheel>` live perceptual theme re-skinning
 *   - `<mf-chart>` live GPU sparkline & donut visualization
 *   - `<mf-xpbd>` interactive elastic chain + `<mf-particles>` burst stage
 *   - `<mf-code-editor lang="zig">` syntax-highlighted gap-buffer editor
 *   - `<mf-safety-badge>` & `<mf-perf-hud>` zero-alloc telemetry overlays
 *   - Reactive `MfSignalStore` (`mf_dom_bind_signal_text` + auto-sync)
 *   - Karplus-Strong physical string pluck SFX (`mf_dom_audio_play_pluck`)
 *   - Context-scoped keymap (`mf_dom_app_attach_keymap`) & toast notifications
 * ========================================================================= */

#include <metalforge.h>
#include "mf_dom_app.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum {
    ACT_TOGGLE_THEME = 1,
    ACT_PULSE_BURST  = 2,
    ACT_HUE_OCEAN    = 3,
    ACT_HUE_EMERALD  = 4,
    ACT_HUE_VIOLET   = 5
};

typedef struct {
    MfDomApp       *app;
    MfSignalStore  *signals;
    MfSignalId      sig_hue;
    MfSignalId      sig_pulses;
    MfSignalId      sig_throughput;
    MfKeymap        keymap;

    float           hue_deg;
    float           chroma;
    bool            dark_mode;
    bool            audio_sfx;
    int64_t         pulse_count;
    float           spark_data[24];
    float           spark_phase;
    bool            snapshot_mode;

    uint32_t        spark_id;
    uint32_t        donut_id;
    uint32_t        particles_id;
    uint32_t        xpbd_id;
    uint32_t        theme_btn_id;
    uint32_t        wheel_id;
} PulseState;

static const float kPentatonicMidi[6] = { 60.0f, 62.0f, 64.0f, 67.0f, 69.0f, 72.0f };

static uint32_t pulse_accent_hex(float hue_deg, float chroma) {
    MfOklch ok = { 0.66f, chroma > 0.10f ? chroma : 0.18f, hue_deg, 1.0f };
    MfColor4 c = mf_dom_oklch_to_srgb(ok);
    uint32_t r = (uint32_t)(c.r * 255.0f + 0.5f);
    uint32_t g = (uint32_t)(c.g * 255.0f + 0.5f);
    uint32_t b = (uint32_t)(c.b * 255.0f + 0.5f);
    if (r > 255u) r = 255u;
    if (g > 255u) g = 255u;
    if (b > 255u) b = 255u;
    return (r << 16) | (g << 8) | b;
}

static void mf_color_to_css(MfColor4 c, char *buf, size_t cap) {
    int r = (int)(c.r * 255.0f + 0.5f);
    int g = (int)(c.g * 255.0f + 0.5f);
    int b = (int)(c.b * 255.0f + 0.5f);
    if (r < 0) r = 0; else if (r > 255) r = 255;
    if (g < 0) g = 0; else if (g > 255) g = 255;
    if (b < 0) b = 0; else if (b > 255) b = 255;
    if (c.a >= 0.995f) {
        snprintf(buf, cap, "#%02x%02x%02x", r, g, b);
    } else {
        float a = c.a < 0.0f ? 0.0f : (c.a > 1.0f ? 1.0f : c.a);
        snprintf(buf, cap, "rgba(%d,%d,%d,%.3f)", r, g, b, a);
    }
}

static void pulse_reskin_selector(MfDom *dom, const char *sel, const char *css) {
    uint32_t ids[32];
    uint32_t n = mf_dom_query_selector_all(dom, sel, ids, 32u);
    for (uint32_t i = 0u; i < n; i++) {
        mf_dom_set_inline_css_cstr(dom, ids[i], css);
    }
}

static void pulse_apply_theme(PulseState *st, MfDom *dom) {
    if (!st || !dom) return;
    mf_dom_apply_oklch_seed(dom, st->hue_deg, st->chroma, st->dark_mode, MF_STYLE_LIQUID_GLASS);
    if (st->app) {
        mf_dom_app_set_dark_mode(st->app, st->dark_mode);
    }

    /* Live-update surface & text tokens on already-mounted elements (zero rule growth) */
    MfThemeSpec spec = mf_dom_style_from_oklch_seed(st->hue_deg, st->chroma, st->dark_mode, MF_STYLE_LIQUID_GLASS);
    char cBg[32], cSurf[32], cElev[32], cBorder[32], cText[32], cMuted[32], cAcc[32];
    mf_color_to_css(spec.bg, cBg, sizeof(cBg));
    mf_color_to_css(spec.surface, cSurf, sizeof(cSurf));
    mf_color_to_css(spec.elevated, cElev, sizeof(cElev));
    mf_color_to_css(spec.border, cBorder, sizeof(cBorder));
    mf_color_to_css(spec.text_primary, cText, sizeof(cText));
    mf_color_to_css(spec.text_muted, cMuted, sizeof(cMuted));
    mf_color_to_css(spec.accent, cAcc, sizeof(cAcc));

    char css[256];
    snprintf(css, sizeof(css), "background: %s; color: %s;", cBg, cText);
    pulse_reskin_selector(dom, ".app", css);

    snprintf(css, sizeof(css), "background: %s; border: 1px solid %s; color: %s;", cSurf, cBorder, cText);
    pulse_reskin_selector(dom, ".topbar", css);
    pulse_reskin_selector(dom, ".sidebar", css);
    pulse_reskin_selector(dom, ".card", css);
    pulse_reskin_selector(dom, ".footer", css);

    snprintf(css, sizeof(css), "color: %s;", cMuted);
    pulse_reskin_selector(dom, ".muted", css);

    snprintf(css, sizeof(css), "color: %s;", cAcc);
    pulse_reskin_selector(dom, ".metric", css);

    snprintf(css, sizeof(css), "background: %s; color: #ffffff;", cAcc);
    pulse_reskin_selector(dom, ".cta", css);

    snprintf(css, sizeof(css), "background: %s; color: %s; border: 1px solid %s;", cElev, cText, cBorder);
    pulse_reskin_selector(dom, ".btn-ghost", css);

    snprintf(css, sizeof(css), "background: %s; color: %s;", cElev, cAcc);
    pulse_reskin_selector(dom, ".pill", css);

    snprintf(css, sizeof(css), "background: %s;", cElev);
    pulse_reskin_selector(dom, ".stage-wrap", css);

    if (st->theme_btn_id != MF_DOM_INVALID) {
        mf_dom_set_text_cstr(dom, st->theme_btn_id, st->dark_mode ? "Switch to Light" : "Switch to Dark");
    }
    if (st->wheel_id != MF_DOM_INVALID) {
        char hbuf[24];
        snprintf(hbuf, sizeof(hbuf), "%.1f", st->hue_deg);
        mf_dom_set_attr(dom, st->wheel_id, "hue", hbuf);
    }

    /* Refresh sparkline & donut palette from the active OKLCH seed */
    if (st->app && st->spark_id != MF_DOM_INVALID) {
        MfOklch sparkOk = { st->dark_mode ? 0.74f : 0.54f, 0.20f, st->hue_deg, 1.0f };
        MfColor4 sparkCol = mf_dom_oklch_to_srgb(sparkOk);
        mf_dom_app_set_chart_sparkline(st->app, st->spark_id, st->spark_data, 24u, sparkCol, true);
    }

    if (st->app && st->donut_id != MF_DOM_INVALID) {
        static const char *const kLabels[4] = { "Metal GPU", "Zig Core", "CSS Grid", "Audio DSP" };
        static const float kVals[4] = { 42.0f, 28.0f, 19.0f, 11.0f };
        float L = st->dark_mode ? 0.72f : 0.58f;
        MfColor4 cols[4];
        cols[0] = mf_dom_oklch_to_srgb((MfOklch){ L, 0.20f, fmodf(st->hue_deg, 360.0f), 1.0f });
        cols[1] = mf_dom_oklch_to_srgb((MfOklch){ L, 0.18f, fmodf(st->hue_deg + 75.0f, 360.0f), 1.0f });
        cols[2] = mf_dom_oklch_to_srgb((MfOklch){ L, 0.19f, fmodf(st->hue_deg + 165.0f, 360.0f), 1.0f });
        cols[3] = mf_dom_oklch_to_srgb((MfOklch){ L, 0.17f, fmodf(st->hue_deg + 250.0f, 360.0f), 1.0f });
        mf_dom_app_set_chart_donut(st->app, st->donut_id, kLabels, kVals, cols, 4u, 0.58f);
    }
}

static void pulse_fire_burst(PulseState *st, MfDom *dom, bool show_toast) {
    if (!st || !dom || !st->app) return;
    st->pulse_count++;
    if (st->signals) {
        mf_dom_signal_set_i64(st->signals, st->sig_pulses, st->pulse_count);
    }

    if (st->audio_sfx && !st->snapshot_mode) {
        float note = kPentatonicMidi[(size_t)(st->pulse_count % 6)];
        mf_dom_audio_play_pluck(note, 0.992f, 0.72f, 0.0f, 0.42f);
    }

    if (st->particles_id != MF_DOM_INVALID) {
        MfCssLayoutResult lr = mf_dom_get_layout(dom, st->particles_id);
        float cx = lr.border_box.x + lr.border_box.w * 0.5f;
        float cy = lr.border_box.y + lr.border_box.h * 0.46f;
        if (lr.border_box.w < 10.0f) { cx = 860.0f; cy = 320.0f; }
        mf_dom_app_spawn_particles(st->app, st->particles_id, cx, cy, true);
        mf_dom_app_spawn_ripple(st->app, st->particles_id, cx, cy);
    }

    if (st->xpbd_id != MF_DOM_INVALID) {
        MfXpbdWorld *w = (MfXpbdWorld *)mf_dom_get_node_data(dom, st->xpbd_id, MF_DOM_TOOL_KIND_XPBD);
        if (w && w->particle_count > 2u) {
            mf_dom_xpbd_impulse(w, w->particle_count / 2u, 220.0f, -140.0f);
        }
    }

    if (show_toast) {
        char msg[96];
        snprintf(msg, sizeof(msg), "Pulse #%lld · GPU Confetti + Pluck SFX", (long long)st->pulse_count);
        mf_dom_app_toast(st->app, msg, pulse_accent_hex(st->hue_deg, st->chroma), 2.4f);
    }
    mf_dom_app_wake(st->app);
}

static void on_burst_click(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)e;
    pulse_fire_burst((PulseState *)ud, dom, true);
}

static void on_theme_click(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)e;
    PulseState *st = (PulseState *)ud;
    if (!st) return;
    st->dark_mode = !st->dark_mode;
    pulse_apply_theme(st, dom);
    if (st->audio_sfx && !st->snapshot_mode) {
        mf_dom_audio_play_pluck(st->dark_mode ? 57.0f : 69.0f, 0.990f, 0.65f, 0.0f, 0.35f);
    }
    mf_dom_app_toast(st->app,
                     st->dark_mode ? "Switched to OKLCH Dark Surface" : "Switched to OKLCH Light Surface",
                     pulse_accent_hex(st->hue_deg, st->chroma), 2.2f);
}

static void on_sfx_toggle(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)dom;
    PulseState *st = (PulseState *)ud;
    if (!st || !e) return;
    st->audio_sfx = e->checked;
    if (st->audio_sfx && !st->snapshot_mode) {
        mf_dom_audio_play_pluck(64.0f, 0.991f, 0.70f, 0.0f, 0.35f);
    }
}

static void on_color_wheel_input(MfDom *dom, MfDomEvent *e, void *ud) {
    PulseState *st = (PulseState *)ud;
    if (!st || !e) return;
    if (isfinite(e->value_f32)) {
        st->hue_deg = fmodf(e->value_f32 + 360.0f, 360.0f);
        const char *cAttr = mf_dom_get_attr(dom, e->target_id, "chroma");
        if (cAttr && cAttr[0] != '\0') {
            float c = strtof(cAttr, NULL);
            if (isfinite(c) && c >= 0.04f && c <= 0.30f) st->chroma = c;
        }
        if (st->signals) {
            mf_dom_signal_set_f32(st->signals, st->sig_hue, st->hue_deg);
        }
        pulse_apply_theme(st, dom);
    }
}

static void on_keymap_action(MfDomApp *app, uint32_t action_id, void *ud) {
    PulseState *st = (PulseState *)ud;
    MfDom *dom = mf_dom_app_dom(app);
    if (!st || !dom) return;

    switch (action_id) {
        case ACT_TOGGLE_THEME:
            st->dark_mode = !st->dark_mode;
            pulse_apply_theme(st, dom);
            mf_dom_app_toast(app, st->dark_mode ? "Theme: Dark (Cmd+T)" : "Theme: Light (Cmd+T)",
                             pulse_accent_hex(st->hue_deg, st->chroma), 2.0f);
            break;
        case ACT_PULSE_BURST:
            pulse_fire_burst(st, dom, true);
            break;
        case ACT_HUE_OCEAN:
            st->hue_deg = 242.0f;
            if (st->signals) mf_dom_signal_set_f32(st->signals, st->sig_hue, st->hue_deg);
            pulse_apply_theme(st, dom);
            mf_dom_app_toast(app, "OKLCH Seed: Cobalt Ocean (242 deg)", pulse_accent_hex(st->hue_deg, st->chroma), 2.0f);
            break;
        case ACT_HUE_EMERALD:
            st->hue_deg = 158.0f;
            if (st->signals) mf_dom_signal_set_f32(st->signals, st->sig_hue, st->hue_deg);
            pulse_apply_theme(st, dom);
            mf_dom_app_toast(app, "OKLCH Seed: Emerald Pulse (158 deg)", pulse_accent_hex(st->hue_deg, st->chroma), 2.0f);
            break;
        case ACT_HUE_VIOLET:
            st->hue_deg = 304.0f;
            if (st->signals) mf_dom_signal_set_f32(st->signals, st->sig_hue, st->hue_deg);
            pulse_apply_theme(st, dom);
            mf_dom_app_toast(app, "OKLCH Seed: Aurora Violet (304 deg)", pulse_accent_hex(st->hue_deg, st->chroma), 2.0f);
            break;
        default:
            break;
    }
}

static void register_pulse_banner_texture(MfDomApp *app, float hue_deg) {
    const uint32_t W = 256u, H = 72u;
    uint8_t *rgba = (uint8_t *)malloc((size_t)W * (size_t)H * 4u);
    if (!rgba) return;

    for (uint32_t y = 0u; y < H; y++) {
        float v = (float)y / (float)(H - 1u);
        for (uint32_t x = 0u; x < W; x++) {
            float u = (float)x / (float)(W - 1u);
            float wave = 0.5f + 0.5f * sinf(u * 12.566f + v * 3.1415f);
            float ridge = expf(-powf((v - (0.5f + 0.24f * sinf(u * 9.4f))), 2.0f) * 32.0f);
            MfOklch ok = {
                0.28f + 0.34f * wave * (1.0f - v * 0.35f) + 0.28f * ridge,
                0.15f + 0.08f * ridge,
                fmodf(hue_deg + u * 64.0f, 360.0f),
                1.0f
            };
            MfColor4 c = mf_dom_oklch_to_srgb(ok);
            size_t idx = ((size_t)y * (size_t)W + (size_t)x) * 4u;
            rgba[idx + 0] = (uint8_t)(c.r * 255.0f + 0.5f);
            rgba[idx + 1] = (uint8_t)(c.g * 255.0f + 0.5f);
            rgba[idx + 2] = (uint8_t)(c.b * 255.0f + 0.5f);
            rgba[idx + 3] = 255u;
        }
    }

    (void)mf_dom_app_create_image_rgba8(app, "pulse-wave", rgba, W, H);
    free(rgba);
}

static const char *kPulseMarkup =
    "<style>\n"
    "  .app {\n"
    "    display: grid;\n"
    "    grid-template-columns: 288px 1fr;\n"
    "    grid-template-rows: 66px 1fr 44px;\n"
    "    gap: 14px;\n"
    "    padding: 16px;\n"
    "    width: 100%;\n"
    "    height: 100%;\n"
    "    background: var(--mf-bg, #0b1020);\n"
    "    color: var(--mf-text, #f8fafc);\n"
    "  }\n"
    "  .topbar {\n"
    "    grid-column: 1 / 3;\n"
    "    display: grid;\n"
    "    grid-template-columns: auto 1fr auto auto auto;\n"
    "    align-items: center;\n"
    "    gap: 12px;\n"
    "    padding: 10px 18px;\n"
    "    border-radius: 16px;\n"
    "    corner-squircle: 4.0;\n"
    "    background: var(--mf-surface, #151c2e);\n"
    "    border: 1px solid var(--mf-border, rgba(148,163,184,0.22));\n"
    "  }\n"
    "  .sidebar {\n"
    "    display: grid;\n"
    "    grid-template-columns: 1fr;\n"
    "    gap: 11px;\n"
    "    align-content: start;\n"
    "    padding: 16px;\n"
    "    border-radius: 16px;\n"
    "    corner-squircle: 4.0;\n"
    "    background: var(--mf-surface, #151c2e);\n"
    "    border: 1px solid var(--mf-border, rgba(148,163,184,0.22));\n"
    "  }\n"
    "  .workspace {\n"
    "    display: grid;\n"
    "    grid-template-columns: 1fr 1fr;\n"
    "    grid-template-rows: 1fr 1fr;\n"
    "    gap: 14px;\n"
    "  }\n"
    "  .card {\n"
    "    display: grid;\n"
    "    grid-template-columns: 1fr;\n"
    "    gap: 8px;\n"
    "    align-content: start;\n"
    "    padding: 14px 16px;\n"
    "    border-radius: 16px;\n"
    "    corner-squircle: 4.0;\n"
    "    background: var(--mf-surface, #151c2e);\n"
    "    border: 1px solid var(--mf-border, rgba(148,163,184,0.22));\n"
    "  }\n"
    "  .span2 { grid-column: 1 / 3; }\n"
    "  .footer {\n"
    "    grid-column: 1 / 3;\n"
    "    display: grid;\n"
    "    grid-template-columns: auto auto 1fr;\n"
    "    align-items: center;\n"
    "    gap: 14px;\n"
    "    padding: 6px 14px;\n"
    "    border-radius: 12px;\n"
    "    background: var(--mf-surface, #151c2e);\n"
    "    border: 1px solid var(--mf-border, rgba(148,163,184,0.18));\n"
    "  }\n"
    "  .row { display: grid; grid-template-columns: 1fr auto; align-items: center; gap: 8px; }\n"
    "  .hdr { display: grid; grid-template-columns: 20px 1fr auto; align-items: center; gap: 8px; }\n"
    "  .muted { color: var(--mf-text-muted, #94a3b8); font-size: 12px; }\n"
    "  .metric { font-size: 13px; font-weight: 700; color: var(--mf-accent, #38bdf8); }\n"
    "  .cta {\n"
    "    background: var(--mf-accent, #38bdf8);\n"
    "    color: #ffffff;\n"
    "    padding: 8px 14px;\n"
    "    border-radius: 10px;\n"
    "    corner-squircle: 4.0;\n"
    "    font-weight: 700;\n"
    "    font-size: 12px;\n"
    "  }\n"
    "  .btn-ghost {\n"
    "    background: var(--mf-surface-alt, #1e293b);\n"
    "    color: var(--mf-text, #f8fafc);\n"
    "    border: 1px solid var(--mf-border, rgba(148,163,184,0.25));\n"
    "    padding: 8px 12px;\n"
    "    border-radius: 10px;\n"
    "    font-size: 12px;\n"
    "    font-weight: 600;\n"
    "  }\n"
    "  .pill {\n"
    "    background: var(--mf-surface-alt, #1e293b);\n"
    "    color: var(--mf-accent, #38bdf8);\n"
    "    padding: 4px 10px;\n"
    "    border-radius: 999px;\n"
    "    font-size: 11px;\n"
    "    font-weight: 700;\n"
    "  }\n"
    "  .stage-wrap {\n"
    "    position: relative;\n"
    "    width: 100%;\n"
    "    height: 186px;\n"
    "    border-radius: 12px;\n"
    "    background: var(--mf-surface-alt, #1e293b);\n"
    "    overflow: hidden;\n"
    "  }\n"
    "</style>\n"
    "<div class='app'>\n"
    "  <header class='topbar'>\n"
    "    <mf-svg icon='sparkles' style='width: 24px; height: 24px; color: var(--mf-accent, #38bdf8);' />\n"
    "    <div>\n"
    "      <h3 style='margin: 0;'>MetalForge Pulse — Pure-C11 Native DOM</h3>\n"
    "      <span class='muted'>Zero Objective-C · Zero WebView · Zero GC · 120Hz Apple Silicon Metal 3</span>\n"
    "    </div>\n"
    "    <badge id='sig-throughput' class='pill'>120.0 GB/s</badge>\n"
    "    <button id='theme-btn' class='btn-ghost'>Switch to Light</button>\n"
    "    <button id='burst-btn' class='cta'>Pulse Burst</button>\n"
    "  </header>\n"
    "\n"
    "  <aside class='sidebar'>\n"
    "    <div class='hdr'>\n"
    "      <mf-svg icon='sliders' style='width: 18px; height: 18px; color: var(--mf-accent, #38bdf8);' />\n"
    "      <strong>OKLCH Live Theme</strong>\n"
    "      <span id='sig-hue' class='metric'>242 deg</span>\n"
    "    </div>\n"
    "    <div style='display: grid; justify-items: center; padding: 4px 0;'>\n"
    "      <mf-color-wheel id='theme-wheel' lightness='0.68' chroma='0.20' hue='242' wheel-style='0' style='width: 146px; height: 146px;' />\n"
    "    </div>\n"
    "    <img src='pulse-wave' style='width: 100%; height: 64px; border-radius: 12px; corner-squircle: 4.0;' />\n"
    "    <div class='row'>\n"
    "      <label class='muted'>Reactive Pulses</label>\n"
    "      <span id='sig-pulses' class='metric'>0</span>\n"
    "    </div>\n"
    "    <div class='row'>\n"
    "      <label>Pluck Click SFX</label>\n"
    "      <switch id='sfx-sw' checked />\n"
    "    </div>\n"
    "    <hr />\n"
    "    <p class='muted'>Drag the OKLCH wheel to re-skin every surface live. Shortcuts: Cmd+T theme, Cmd+B burst, Cmd+1/2/3 hue seeds.</p>\n"
    "  </aside>\n"
    "\n"
    "  <main class='workspace'>\n"
    "    <section class='card'>\n"
    "      <div class='hdr'>\n"
    "        <mf-svg icon='chart' style='width: 18px; height: 18px; color: var(--mf-accent, #38bdf8);' />\n"
    "        <strong>Live GPU Telemetry</strong>\n"
    "        <span class='muted'>Sparkline + Donut</span>\n"
    "      </div>\n"
    "      <mf-chart id='spark-chart' type='sparkline' style='width: 100%; height: 92px; min-height: 88px;' />\n"
    "      <mf-chart id='donut-chart' type='donut' style='width: 100%; height: 120px; min-height: 112px;' />\n"
    "    </section>\n"
    "\n"
    "    <section class='card'>\n"
    "      <div class='hdr'>\n"
    "        <mf-svg icon='bolt' style='width: 18px; height: 18px; color: var(--mf-accent, #38bdf8);' />\n"
    "        <strong>XPBD + GPU Particles Stage</strong>\n"
    "        <span class='muted'>Click to impulse</span>\n"
    "      </div>\n"
    "      <div class='stage-wrap'>\n"
    "        <mf-xpbd id='xpbd-stage' links='12' style='width: 100%; height: 186px;' />\n"
    "        <mf-particles id='fx-stage' style='position: absolute; top: 0px; left: 0px; width: 100%; height: 186px;' />\n"
    "      </div>\n"
    "      <span class='muted'>Elastic constraint chain + confetti &amp; ripple pool inside pure CSS Grid.</span>\n"
    "    </section>\n"
    "\n"
    "    <section class='card span2'>\n"
    "      <div class='hdr'>\n"
    "        <mf-svg icon='code' style='width: 18px; height: 18px; color: var(--mf-accent, #38bdf8);' />\n"
    "        <strong>Native Gap-Buffer Code Editor (Zig Syntax)</strong>\n"
    "        <span class='muted'>Zero-alloc tokenizer + Undo/Redo</span>\n"
    "      </div>\n"
    "      <mf-code-editor id='code-ed' lang='zig' style='width: 100%; height: 184px; min-height: 168px;' />\n"
    "    </section>\n"
    "  </main>\n"
    "\n"
    "  <footer class='footer'>\n"
    "    <mf-safety-badge id='safety' style='width: 268px; height: 28px;' />\n"
    "    <mf-perf-hud id='perf-hud' style='width: 248px; height: 30px;' />\n"
    "    <span class='muted'>100% Pure C11 entrypoint (examples/dom_app/main.c)</span>\n"
    "  </footer>\n"
    "</div>\n";

static const char *kEditorSeed =
    "// Zero-GC Native macOS App powered by MetalForge Pure-C DOM Runtime\n"
    "pub fn pulseStep(phase: f32, count: usize, out: []f32) void {\n"
    "    for (out, 0..) |*slot, i| {\n"
    "        const t = phase + @as(f32, @floatFromInt(i)) * 0.32;\n"
    "        slot.* = 52.0 + 34.0 * @sin(t) + 12.0 * @cos(t * 2.1);\n"
    "    }\n"
    "    _ = count;\n"
    "}\n";

static void on_mount(MfDomApp *app, MfDom *dom, void *ud) {
    PulseState *st = (PulseState *)ud;
    if (!st || !dom) return;
    st->app = app;

    /* Seed OKLCH CSS variables BEFORE mounting HTML so var(--mf-*) resolves cleanly */
    mf_dom_apply_oklch_seed(dom, st->hue_deg, st->chroma, st->dark_mode, MF_STYLE_LIQUID_GLASS);

    /* Create procedural banner texture owned & auto-released by MfDomApp */
    register_pulse_banner_texture(app, st->hue_deg);

    /* Mount declarative HTML + CSS Grid L2 layout */
    (void)mf_dom_mount_html_cstr(dom, MF_DOM_INVALID, kPulseMarkup);

    /* Seed gap-buffer code editor content via node text (picked up by <mf-code-editor>) */
    uint32_t edId = mf_dom_get_by_id(dom, "code-ed");
    if (edId != MF_DOM_INVALID) {
        mf_dom_set_text_cstr(dom, edId, kEditorSeed);
    }

    st->spark_id     = mf_dom_get_by_id(dom, "spark-chart");
    st->donut_id     = mf_dom_get_by_id(dom, "donut-chart");
    st->particles_id = mf_dom_get_by_id(dom, "fx-stage");
    st->xpbd_id      = mf_dom_get_by_id(dom, "xpbd-stage");
    st->theme_btn_id = mf_dom_get_by_id(dom, "theme-btn");
    st->wheel_id     = mf_dom_get_by_id(dom, "theme-wheel");

    /* Initialize sparkline waveform */
    for (uint32_t i = 0u; i < 24u; i++) {
        float t = (float)i * 0.32f;
        st->spark_data[i] = 54.0f + 26.0f * sinf(t) + 12.0f * cosf(t * 1.9f);
    }

    /* Setup reactive MfSignalStore (destroyed cleanly in on_shutdown!) */
    st->signals = mf_dom_signal_store_create();
    if (st->signals) {
        st->sig_hue        = mf_dom_signal_create_f32(st->signals, st->hue_deg);
        st->sig_pulses     = mf_dom_signal_create_i64(st->signals, st->pulse_count);
        st->sig_throughput = mf_dom_signal_create_f32(st->signals, 128.4f);

        uint32_t hueNode = mf_dom_get_by_id(dom, "sig-hue");
        uint32_t pulNode = mf_dom_get_by_id(dom, "sig-pulses");
        uint32_t thrNode = mf_dom_get_by_id(dom, "sig-throughput");
        if (hueNode != MF_DOM_INVALID) mf_dom_bind_signal_text(dom, hueNode, st->signals, st->sig_hue, "", " deg");
        if (pulNode != MF_DOM_INVALID) mf_dom_bind_signal_text(dom, pulNode, st->signals, st->sig_pulses, "", " bursts");
        if (thrNode != MF_DOM_INVALID) mf_dom_bind_signal_text(dom, thrNode, st->signals, st->sig_throughput, "", " GB/s");
    }

    /* Wire pure-C DOM event handlers */
    uint32_t burstBtn = mf_dom_get_by_id(dom, "burst-btn");
    if (burstBtn != MF_DOM_INVALID) {
        mf_dom_on(dom, burstBtn, MF_EVT_CLICK, on_burst_click, st);
    }
    if (st->theme_btn_id != MF_DOM_INVALID) {
        mf_dom_on(dom, st->theme_btn_id, MF_EVT_CLICK, on_theme_click, st);
    }
    uint32_t sfxSw = mf_dom_get_by_id(dom, "sfx-sw");
    if (sfxSw != MF_DOM_INVALID) {
        mf_dom_on(dom, sfxSw, MF_EVT_CHANGE, on_sfx_toggle, st);
    }
    if (st->wheel_id != MF_DOM_INVALID) {
        mf_dom_on(dom, st->wheel_id, MF_EVT_INPUT, on_color_wheel_input, st);
    }

    /* Attach context-scoped keyboard shortcuts */
    mf_dom_keymap_init(&st->keymap);
    mf_dom_keymap_bind_single(&st->keymap, "global", mf_keystroke('T', MF_MOD_CMD), ACT_TOGGLE_THEME, "Toggle Theme");
    mf_dom_keymap_bind_single(&st->keymap, "global", mf_keystroke('B', MF_MOD_CMD), ACT_PULSE_BURST,  "Pulse Burst");
    mf_dom_keymap_bind_single(&st->keymap, "global", mf_keystroke('1', MF_MOD_CMD), ACT_HUE_OCEAN,    "Ocean Seed");
    mf_dom_keymap_bind_single(&st->keymap, "global", mf_keystroke('2', MF_MOD_CMD), ACT_HUE_EMERALD,  "Emerald Seed");
    mf_dom_keymap_bind_single(&st->keymap, "global", mf_keystroke('3', MF_MOD_CMD), ACT_HUE_VIOLET,   "Violet Seed");
    mf_dom_app_attach_keymap(app, &st->keymap, "global", on_keymap_action, st);

    /* Apply initial OKLCH theme & welcome toast */
    pulse_apply_theme(st, dom);
    mf_dom_app_toast(app, "MetalForge Pulse Ready (100% Pure C11)", pulse_accent_hex(st->hue_deg, st->chroma), 3.0f);
}

static void on_frame(MfDomApp *app, MfDom *dom, float dt, double time_sec, void *ud) {
    PulseState *st = (PulseState *)ud;
    if (!st || !dom) return;

    /* Animate sparkline gently and update reactive throughput signal */
    st->spark_phase += dt * 1.4f;
    for (uint32_t i = 0u; i < 24u; i++) {
        float t = st->spark_phase + (float)i * 0.32f;
        st->spark_data[i] = 54.0f + 24.0f * sinf(t) + 11.0f * cosf(t * 1.85f);
    }
    if (st->spark_id != MF_DOM_INVALID) {
        MfOklch sparkOk = { st->dark_mode ? 0.74f : 0.54f, 0.20f, st->hue_deg, 1.0f };
        mf_dom_app_set_chart_sparkline(app, st->spark_id, st->spark_data, 24u, mf_dom_oklch_to_srgb(sparkOk), true);
    }
    if (st->signals) {
        float thr = 124.0f + 16.0f * sinf((float)time_sec * 1.1f);
        mf_dom_signal_set_f32(st->signals, st->sig_throughput, thr);
    }

    /* In snapshot verification mode, fire one celebratory burst after initial layout */
    if (st->snapshot_mode && st->pulse_count == 0 && time_sec >= 0.04) {
        pulse_fire_burst(st, dom, false);
    }
}

static void on_shutdown(MfDomApp *app, MfDom *dom, void *ud) {
    (void)app;
    PulseState *st = (PulseState *)ud;
    if (!st) return;
    if (dom) {
        uint32_t hueNode = mf_dom_get_by_id(dom, "sig-hue");
        uint32_t pulNode = mf_dom_get_by_id(dom, "sig-pulses");
        uint32_t thrNode = mf_dom_get_by_id(dom, "sig-throughput");
        if (hueNode != MF_DOM_INVALID) mf_dom_unbind_signals(dom, hueNode);
        if (pulNode != MF_DOM_INVALID) mf_dom_unbind_signals(dom, pulNode);
        if (thrNode != MF_DOM_INVALID) mf_dom_unbind_signals(dom, thrNode);
    }
    if (st->signals) {
        mf_dom_signal_store_destroy(st->signals);
        st->signals = NULL;
    }
}

static int run_verify_shots(const char *dir) {
    char dark_path[512];
    char light_path[512];
    int n1 = snprintf(dark_path, sizeof(dark_path), "%s/dom_app_dark.png", dir);
    int n2 = snprintf(light_path, sizeof(light_path), "%s/dom_app_light.png", dir);
    if (n1 <= 0 || (size_t)n1 >= sizeof(dark_path) || n2 <= 0 || (size_t)n2 >= sizeof(light_path)) {
        fprintf(stderr, "dom_app: output directory path too long\n");
        return 1;
    }

    PulseState dark_st;
    memset(&dark_st, 0, sizeof(dark_st));
    dark_st.hue_deg       = 242.0f;
    dark_st.chroma        = 0.20f;
    dark_st.dark_mode     = true;
    dark_st.audio_sfx     = false;
    dark_st.snapshot_mode = true;

    MfDomAppConfig cfg = mf_dom_app_config_default("MetalForge Pulse — Pure-C11 DOM", 1200.0f, 800.0f);
    cfg.enable_audio        = false;
    cfg.follow_system_theme = false;
    cfg.initial_dark_mode   = true;
    cfg.on_mount            = on_mount;
    cfg.on_frame            = on_frame;
    cfg.on_shutdown         = on_shutdown;
    cfg.userdata            = &dark_st;

    bool ok_dark = mf_dom_app_render_snapshot(&cfg, dark_path, 10, 1.0f / 60.0f);

    PulseState light_st;
    memset(&light_st, 0, sizeof(light_st));
    light_st.hue_deg       = 198.0f;
    light_st.chroma        = 0.18f;
    light_st.dark_mode     = false;
    light_st.audio_sfx     = false;
    light_st.snapshot_mode = true;

    cfg.initial_dark_mode = false;
    cfg.userdata          = &light_st;
    bool ok_light = mf_dom_app_render_snapshot(&cfg, light_path, 10, 1.0f / 60.0f);

    MfMemBudgetStats ms = mf_mem_budget_stats(NULL);
    printf("DOM_APP_VERIFY: dark=%d light=%d live_objs=%llu live_bytes=%llu\n",
           ok_dark ? 1 : 0, ok_light ? 1 : 0,
           (unsigned long long)ms.live_objects,
           (unsigned long long)ms.current_bytes);

    return (ok_dark && ok_light && ms.live_objects == 0u && ms.current_bytes == 0u) ? 0 : 1;
}

int main(int argc, const char **argv) {
    if (argc >= 3 && strcmp(argv[1], "--verify-shots") == 0) {
        return run_verify_shots(argv[2]);
    }

    PulseState st;
    memset(&st, 0, sizeof(st));
    st.hue_deg       = 242.0f;
    st.chroma        = 0.20f;
    st.dark_mode     = true;
    st.audio_sfx     = true;
    st.snapshot_mode = false;

    MfDomAppConfig cfg = mf_dom_app_config_default("MetalForge Pulse — Pure-C11 DOM", 1200.0f, 800.0f);
    cfg.enable_audio        = true;
    cfg.follow_system_theme = true;
    cfg.initial_dark_mode   = true;
    cfg.enable_a11y         = true;
    cfg.auto_sync_signals   = true;
    cfg.on_mount            = on_mount;
    cfg.on_frame            = on_frame;
    cfg.on_shutdown         = on_shutdown;
    cfg.userdata            = &st;

    return mf_dom_app_run(&cfg);
}
