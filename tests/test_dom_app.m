#import <Cocoa/Cocoa.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "metalforge.h"
#include "mf_dom_app.h"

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

typedef struct {
    int             mount_calls;
    int             frame_calls;
    int             shutdown_calls;
    double          last_time;
    bool            monotonic_time;
    bool            dark_mode;
    bool            saw_dark_match;
    uint32_t        img1_id;
    uint32_t        img1_replaced_id;
    uint32_t        img_file_id;
    const char     *load_file_path;
    bool            spark_ok;
    bool            donut_ok;
    bool            particles_ok;
    bool            ripple_ok;
    bool            keymap_attach_ok;
    bool            keymap_detach_ok;
    float           last_layout_us;
    float           last_fps;
    uint32_t        a11y_count;
    bool            a11y_found_btn;
    bool            signal_text_synced;
    MfSignalStore  *signals;
    MfSignalId      sig_val;
    MfKeymap        keymap;
    uint32_t        sig_node_id;
    uint32_t        btn_node_id;
    uint32_t        spark_id;
    uint32_t        donut_id;
    uint32_t        pt_id;
} TestAppState;

static void dummy_key_action(MfDomApp *app, uint32_t action_id, void *ud) {
    (void)app; (void)action_id; (void)ud;
}

static void test_on_mount(MfDomApp *app, MfDom *dom, void *ud) {
    TestAppState *st = (TestAppState *)ud;
    st->mount_calls++;
    st->saw_dark_match = (mf_dom_app_is_dark_mode(app) == st->dark_mode);
    mf_dom_app_set_title(app, st->dark_mode ? "Test Dark App" : "Test Light App");
    mf_dom_app_wake(app);

    /* Image create, overwrite, file load, and unregister */
    uint8_t rgba[16 * 16 * 4];
    for (size_t i = 0; i < sizeof(rgba); i += 4) {
        rgba[i + 0] = 64;
        rgba[i + 1] = 180;
        rgba[i + 2] = 245;
        rgba[i + 3] = 255;
    }
    st->img1_id = mf_dom_app_create_image_rgba8(app, "swatch", rgba, 16u, 16u);
    /* Overwrite same logical name to verify old GPU texture is released cleanly */
    rgba[0] = 240;
    st->img1_replaced_id = mf_dom_app_create_image_rgba8(app, "swatch", rgba, 16u, 16u);

    uint32_t tempImg = mf_dom_app_create_image_rgba8(app, "temp-img", rgba, 16u, 16u);
    if (tempImg != 0u) {
        mf_dom_app_unregister_image(app, "temp-img");
    }

    if (st->load_file_path) {
        st->img_file_id = mf_dom_app_load_image_file(app, "loaded-png", st->load_file_path);
    }

    /* Keymap attach + re-attach */
    mf_dom_keymap_init(&st->keymap);
    mf_dom_keymap_bind_single(&st->keymap, "global", mf_keystroke('K', MF_MOD_CMD), 1u, "Test Action");
    st->keymap_attach_ok = mf_dom_app_attach_keymap(app, &st->keymap, "global", dummy_key_action, st);

    /* Apply OKLCH theme vars BEFORE mounting HTML so var(--mf-*) resolves at parse time */
    mf_dom_apply_oklch_seed(dom, st->dark_mode ? 245.0f : 195.0f, 0.20f, st->dark_mode, MF_STYLE_LIQUID_GLASS);

    const char *html =
        "<style>\n"
        "  .root { display: grid; grid-template-columns: 1fr 1fr; gap: 14px; padding: 18px; width: 100%; height: 100%; background: var(--mf-bg, #0f172a); color: var(--mf-text, #f8fafc); }\n"
        "  .card { padding: 14px; border-radius: 14px; background: var(--mf-surface, #1e293b); border: 1px solid var(--mf-border, rgba(148,163,184,0.22)); }\n"
        "</style>\n"
        "<div class='root'>\n"
        "  <div class='card'>\n"
        "    <h2 id='title'>DomApp Runtime Test</h2>\n"
        "    <span id='sig-readout'>Init</span>\n"
        "    <button id='action-btn'>Trigger Action</button>\n"
        "    <img src='swatch' style='width: 64px; height: 48px; border-radius: 8px;' />\n"
        "    <mf-chart id='ch-spark' type='sparkline' style='width: 100%; height: 70px;' />\n"
        "  </div>\n"
        "  <div class='card' style='position: relative;'>\n"
        "    <mf-chart id='ch-donut' type='donut' style='width: 100%; height: 110px;' />\n"
        "    <mf-particles id='pt-box' style='width: 100%; height: 96px;' />\n"
        "  </div>\n"
        "</div>\n";
    (void)mf_dom_mount_html_cstr(dom, MF_DOM_INVALID, html);

    st->sig_node_id = mf_dom_get_by_id(dom, "sig-readout");
    st->btn_node_id = mf_dom_get_by_id(dom, "action-btn");
    st->spark_id    = mf_dom_get_by_id(dom, "ch-spark");
    st->donut_id    = mf_dom_get_by_id(dom, "ch-donut");
    st->pt_id       = mf_dom_get_by_id(dom, "pt-box");

    /* Reactive signal bound to #sig-readout */
    st->signals = mf_dom_signal_store_create();
    if (st->signals && st->sig_node_id != MF_DOM_INVALID) {
        st->sig_val = mf_dom_signal_create_i64(st->signals, 10);
        mf_dom_bind_signal_text(dom, st->sig_node_id, st->signals, st->sig_val, "Frame=", "");
    }

    /* Sparkline & Donut pure-C bridges */
    const float sv[8] = { 12.0f, 28.0f, 22.0f, 54.0f, 48.0f, 76.0f, 69.0f, 94.0f };
    MfColor4 sc = { 0.22f, 0.74f, 0.97f, 1.0f };
    st->spark_ok = mf_dom_app_set_chart_sparkline(app, st->spark_id, sv, 8u, sc, true);

    const char *const dl[3] = { "Metal", "Zig", "DOM" };
    const float dv[3] = { 45.0f, 35.0f, 20.0f };
    const MfColor4 dc[3] = {
        { 0.22f, 0.74f, 0.97f, 1.0f },
        { 0.20f, 0.83f, 0.60f, 1.0f },
        { 0.65f, 0.55f, 0.98f, 1.0f }
    };
    st->donut_ok = mf_dom_app_set_chart_donut(app, st->donut_id, dl, dv, dc, 3u, 0.55f);

    /* Particles, ripple & toast */
    st->particles_ok = mf_dom_app_spawn_particles(app, st->pt_id, 520.0f, 240.0f, true);
    st->ripple_ok    = mf_dom_app_spawn_ripple(app, st->pt_id, 520.0f, 240.0f);
    mf_dom_app_toast(app, "DomApp Toast Online", 0x10B981u, 2.5f);
}

static void test_on_frame(MfDomApp *app, MfDom *dom, float dt, double time_sec, void *ud) {
    (void)dt;
    TestAppState *st = (TestAppState *)ud;
    if (st->frame_calls == 0) {
        st->monotonic_time = true;
    } else if (time_sec < st->last_time) {
        st->monotonic_time = false;
    }
    st->last_time = time_sec;
    st->frame_calls++;

    /* Mutate signal in on_frame -> auto_sync_signals syncs it before layout/render */
    if (st->signals) {
        mf_dom_signal_set_i64(st->signals, st->sig_val, (int64_t)(100 + st->frame_calls));
    }

    /* Check telemetry & a11y tree populated by previous frame */
    if (st->frame_calls >= 2) {
        st->last_layout_us = mf_dom_app_last_layout_us(app);
        st->last_fps = mf_dom_app_fps(app);
        const MfA11yTree *a11y = mf_dom_app_a11y_tree(app);
        if (a11y) {
            st->a11y_count = a11y->count;
            if (st->btn_node_id != MF_DOM_INVALID) {
                int idx = mf_a11y_find_by_id(a11y, (uint64_t)st->btn_node_id + 1u);
                if (idx >= 0 && a11y->nodes[idx].role == MF_A11Y_BUTTON) {
                    st->a11y_found_btn = true;
                }
            }
        }
        if (st->sig_node_id != MF_DOM_INVALID) {
            size_t len = 0u;
            const char *txt = mf_dom_get_text(dom, st->sig_node_id, &len);
            if (txt && strncmp(txt, "Frame=10", 8) == 0) {
                st->signal_text_synced = true;
            }
        }
    }
}

static void test_on_shutdown(MfDomApp *app, MfDom *dom, void *ud) {
    TestAppState *st = (TestAppState *)ud;
    st->shutdown_calls++;

    /* Final verification of signal sync & a11y tree before teardown */
    if (st->sig_node_id != MF_DOM_INVALID && dom) {
        size_t len = 0u;
        const char *txt = mf_dom_get_text(dom, st->sig_node_id, &len);
        if (txt && strncmp(txt, "Frame=10", 8) == 0) {
            st->signal_text_synced = true;
        }
        mf_dom_unbind_signals(dom, st->sig_node_id);
    }

    const MfA11yTree *a11y = mf_dom_app_a11y_tree(app);
    if (a11y) {
        st->a11y_count = a11y->count;
        if (st->btn_node_id != MF_DOM_INVALID) {
            int idx = mf_a11y_find_by_id(a11y, (uint64_t)st->btn_node_id + 1u);
            if (idx >= 0 && a11y->nodes[idx].role == MF_A11Y_BUTTON) {
                st->a11y_found_btn = true;
            }
        }
    }

    st->keymap_detach_ok = mf_dom_app_attach_keymap(app, NULL, NULL, NULL, NULL);

    if (st->signals) {
        mf_dom_signal_store_destroy(st->signals);
        st->signals = NULL;
    }
}

static double average_png_luminance(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data || data.length < 32) return -1.0;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithData:data];
    if (!rep || rep.pixelsWide <= 0 || rep.pixelsHigh <= 0) return -1.0;

    double sum = 0.0;
    NSInteger count = 0;
    NSInteger stepX = MAX(1, rep.pixelsWide / 32);
    NSInteger stepY = MAX(1, rep.pixelsHigh / 32);
    for (NSInteger y = 0; y < rep.pixelsHigh; y += stepY) {
        for (NSInteger x = 0; x < rep.pixelsWide; x += stepX) {
            NSColor *c = [[rep colorAtX:x y:y] colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
            if (c) {
                sum += 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent;
                count++;
            }
        }
    }
    return count > 0 ? (sum / (double)count) : -1.0;
}

int main(void) {
    @autoreleasepool {
        printf("[test_dom_app] Running Pure-C DOM Application Runtime verification...\n");

        /* 1. Default config & NULL-safety checks */
        MfDomAppConfig defCfg = mf_dom_app_config_default("Hello", 900.0f, 600.0f);
        CHECK(strcmp(defCfg.title, "Hello") == 0);
        CHECK(fabsf(defCfg.width - 900.0f) < 0.01f);
        CHECK(fabsf(defCfg.height - 600.0f) < 0.01f);
        CHECK(defCfg.enable_audio == true);
        CHECK(defCfg.follow_system_theme == true);
        CHECK(defCfg.enable_a11y == true);
        CHECK(defCfg.auto_sync_signals == true);

        CHECK(mf_dom_app_run(NULL) != 0);
        CHECK(mf_dom_app_render_snapshot(NULL, "/tmp/nope.png", 1, 0.016f) == false);
        CHECK(mf_dom_app_render_snapshot(&defCfg, NULL, 1, 0.016f) == false);
        CHECK(mf_dom_app_render_snapshot(&defCfg, "", 1, 0.016f) == false);
        CHECK(mf_dom_app_dom(NULL) == NULL);
        CHECK(mf_dom_app_is_dark_mode(NULL) == false);
        CHECK(mf_dom_app_last_layout_us(NULL) == 0.0f);
        CHECK(mf_dom_app_fps(NULL) == 0.0f);
        CHECK(mf_dom_app_a11y_tree(NULL) == NULL);
        CHECK(mf_dom_app_load_image_file(NULL, "a", "/tmp/a.png") == 0u);
        CHECK(mf_dom_app_create_image_rgba8(NULL, "a", NULL, 0u, 0u) == 0u);
        CHECK(mf_dom_app_attach_keymap(NULL, NULL, NULL, NULL, NULL) == false);
        CHECK(mf_dom_app_set_chart_sparkline(NULL, 0u, NULL, 0u, (MfColor4){0,0,0,1}, false) == false);
        CHECK(mf_dom_app_set_chart_donut(NULL, 0u, NULL, NULL, NULL, 0u, 0.5f) == false);
        CHECK(mf_dom_app_spawn_particles(NULL, 0u, 0.0f, 0.0f, true) == false);
        CHECK(mf_dom_app_spawn_ripple(NULL, 0u, 0.0f, 0.0f) == false);
        mf_dom_app_wake(NULL);
        mf_dom_app_quit(NULL);
        mf_dom_app_set_title(NULL, "ignored");
        mf_dom_app_set_dark_mode(NULL, true);
        mf_dom_app_toast(NULL, "ignored", 0xFFFFFFu, 1.0f);
        mf_dom_app_unregister_image(NULL, "ignored");

        /* 2. Dark snapshot verification */
        NSString *darkPng = @"/tmp/mf_test_dom_app_dark.png";
        NSString *lightPng = @"/tmp/mf_test_dom_app_light.png";
        [[NSFileManager defaultManager] removeItemAtPath:darkPng error:nil];
        [[NSFileManager defaultManager] removeItemAtPath:lightPng error:nil];

        TestAppState darkSt;
        memset(&darkSt, 0, sizeof(darkSt));
        darkSt.dark_mode = true;

        MfDomAppConfig cfg = mf_dom_app_config_default("Test DomApp Dark", 760.0f, 480.0f);
        cfg.enable_audio        = false;
        cfg.follow_system_theme = false;
        cfg.initial_dark_mode   = true;
        cfg.enable_a11y         = true;
        cfg.auto_sync_signals   = true;
        cfg.on_mount            = test_on_mount;
        cfg.on_frame            = test_on_frame;
        cfg.on_shutdown         = test_on_shutdown;
        cfg.userdata            = &darkSt;

        bool okDark = mf_dom_app_render_snapshot(&cfg, darkPng.UTF8String, 4, 1.0f / 60.0f);
        CHECK(okDark == true);
        CHECK(darkSt.mount_calls == 1);
        CHECK(darkSt.frame_calls == 5); /* 4 warmup + 1 snapshot frame */
        CHECK(darkSt.shutdown_calls == 1);
        CHECK(darkSt.monotonic_time == true);
        CHECK(darkSt.saw_dark_match == true);
        CHECK(darkSt.img1_id != 0u && darkSt.img1_replaced_id != 0u);
        CHECK(darkSt.spark_ok == true);
        CHECK(darkSt.donut_ok == true);
        CHECK(darkSt.particles_ok == true);
        CHECK(darkSt.ripple_ok == true);
        CHECK(darkSt.keymap_attach_ok == true);
        CHECK(darkSt.keymap_detach_ok == true);
        CHECK(darkSt.last_layout_us > 0.0f);
        CHECK(darkSt.last_fps > 0.0f);
        CHECK(darkSt.a11y_count >= 4u);
        CHECK(darkSt.a11y_found_btn == true);
        CHECK(darkSt.signal_text_synced == true);

        NSData *darkData = [NSData dataWithContentsOfFile:darkPng];
        CHECK(darkData != nil && darkData.length > 10000);
        const uint8_t *db = (const uint8_t *)darkData.bytes;
        CHECK(darkData.length >= 8 && db[0] == 0x89 && db[1] == 'P' && db[2] == 'N' && db[3] == 'G');

        /* 3. Light snapshot verification + mf_dom_app_load_image_file */
        TestAppState lightSt;
        memset(&lightSt, 0, sizeof(lightSt));
        lightSt.dark_mode = false;
        lightSt.load_file_path = darkPng.UTF8String;

        cfg.title             = "Test DomApp Light";
        cfg.initial_dark_mode = false;
        cfg.userdata          = &lightSt;

        bool okLight = mf_dom_app_render_snapshot(&cfg, lightPng.UTF8String, 3, 1.0f / 60.0f);
        CHECK(okLight == true);
        CHECK(lightSt.mount_calls == 1);
        CHECK(lightSt.frame_calls == 4); /* 3 warmup + 1 snapshot frame */
        CHECK(lightSt.shutdown_calls == 1);
        CHECK(lightSt.saw_dark_match == true);
        CHECK(lightSt.img_file_id != 0u);
        CHECK(lightSt.a11y_count >= 4u);
        CHECK(lightSt.a11y_found_btn == true);
        CHECK(lightSt.signal_text_synced == true);

        NSData *lightData = [NSData dataWithContentsOfFile:lightPng];
        CHECK(lightData != nil && lightData.length > 10000);

        /* Verify Dark snapshot is measurably darker than Light snapshot */
        double lumDark = average_png_luminance(darkPng);
        double lumLight = average_png_luminance(lightPng);
        printf("  [shots] dark=%.3f (%lu B) | light=%.3f (%lu B)\n",
               lumDark, (unsigned long)darkData.length,
               lumLight, (unsigned long)lightData.length);
        CHECK(lumDark >= 0.0 && lumDark < 0.35);
        CHECK(lumLight > 0.55 && lumLight <= 1.0);
        CHECK(lumLight - lumDark > 0.35);

        [[NSFileManager defaultManager] removeItemAtPath:darkPng error:nil];
        [[NSFileManager defaultManager] removeItemAtPath:lightPng error:nil];

        /* 4. Strict zero-leak check via global mf_mem_budget */
        MfMemBudgetStats ms = mf_mem_budget_stats(NULL);
        printf("  [mem] live_objects=%llu current_bytes=%llu\n",
               (unsigned long long)ms.live_objects,
               (unsigned long long)ms.current_bytes);
        CHECK(ms.live_objects == 0u);
        CHECK(ms.current_bytes == 0u);

        printf("[test_dom_app] Passed %d checks, %d failed.\n", g_pass, g_fail);
        return (g_fail == 0) ? 0 : 1;
    }
}
