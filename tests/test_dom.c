#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "mf_dom.h"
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

#define CHECK_NEAR(a, b, eps) CHECK(fabsf((a) - (b)) <= (eps))

static double now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

typedef struct {
    int btn_clicks;
    int parent_clicks;
    int changes;
    int inputs;
    int scrolls;
    bool stop_on_btn;
    float last_slider_val;
    bool last_checked;
} EventLog;

static void on_btn_click(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)dom;
    EventLog *log = (EventLog *)ud;
    log->btn_clicks++;
    if (log->stop_on_btn) e->stop_propagation = true;
}

static void on_parent_click(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)dom; (void)e;
    EventLog *log = (EventLog *)ud;
    log->parent_clicks++;
}

static void on_change(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)dom;
    EventLog *log = (EventLog *)ud;
    log->changes++;
    log->last_checked = e->checked;
}

static void on_input(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)dom;
    EventLog *log = (EventLog *)ud;
    log->inputs++;
    log->last_slider_val = e->value_f32;
}

static void on_scroll(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)dom; (void)e;
    EventLog *log = (EventLog *)ud;
    log->scrolls++;
}

/* =========================================================================
 * 1. Standalone CSS Declaration & Stylesheet Parser
 * ========================================================================= */
static void test_css_parser(void) {
    MfCssStyleSheet *sheet = (MfCssStyleSheet *)calloc(1, sizeof(MfCssStyleSheet));
    MfCssAnimator *anim = mf_css_animator_create();
    mf_css_sheet_init(sheet);

    const char *css =
        ":root { --primary: oklch(0.62 0.22 255deg); --gap: 14px; }\n"
        "@keyframes fade { from { opacity: 0.2; } to { opacity: 1.0; } }\n"
        ".grid-box { display: grid; grid-template-columns: 180px repeat(3, 1fr); gap: var(--gap); padding: 12px 20px; }\n"
        ".card { background: linear-gradient(120deg, var(--primary), #ec4899); border-radius: 16px; corner-squircle: 4.2; box-shadow: 0 8px 20px rgba(0,0,0,0.4); transition: all 0.25s spring(26, 0.88); }\n"
        ".card:hover { transform: scale(1.03) translateY(-2px); }\n"
        "@media (prefers-color-scheme: dark) { .card { border: 1.5px solid rgba(255,255,255,0.2); } }\n";

    uint32_t rules = mf_css_parse_stylesheet(css, strlen(css), sheet, anim);
    CHECK(rules == 4);

    MfCssColor primary;
    CHECK(mf_css_sheet_get_var_color(sheet, "--primary", &primary));
    CHECK_NEAR(primary.oklch.h, 255.0f, 1.0f);

    MfCssStyle st = mf_css_style_default();
    const char *inline_css = "width: calc(100% - 32px); padding: 8px 16px; white-space: normal; overflow-wrap: break-word; text-transform: uppercase;";
    mf_css_parse_declarations(inline_css, strlen(inline_css), &st, sheet);
    CHECK(st.width.unit == MF_CSS_UNIT_CALC_PX_PCT);
    CHECK_NEAR(st.padding[0].value, 8.0f, 1e-3f);
    CHECK_NEAR(st.padding[1].value, 16.0f, 1e-3f);
    CHECK(st.typo.overflow_wrap == MF_CSS_WRAP_BREAK_WORD);
    CHECK(st.typo.text_transform == MF_CSS_TEXT_TRANSFORM_UPPERCASE);

    mf_css_animator_destroy(anim);
    free(sheet);
}

/* =========================================================================
 * 2. Declarative HTML Mounting, Overflow Auto-Wrapping & Reflow
 * ========================================================================= */
static void test_html_dom_wrapping_and_reflow(void) {
    MfDom *dom = mf_dom_create();
    CHECK(dom != NULL);

    const char *html =
        "<style>\n"
        "  .shell { display: grid; grid-template-columns: 180px 1fr; gap: 16px; padding: 16px; }\n"
        "  .col { background: #1e293b; padding: 12px; border-radius: 12px; }\n"
        "  .tag { display: inline-block; width: 68px; height: 24px; margin: 4px; }\n"
        "</style>\n"
        "<div id='root' class='shell'>\n"
        "  <!-- Narrow column tests automatic word & mid-word overflow wrapping -->\n"
        "  <aside class='col' id='left'>\n"
        "    <p id='para'>Typography must automatically wrap onto the next line whenever text overflows its container width cleanly.</p>\n"
        "    <p id='longurl'>https://metalforge.dev/zero-gc/supercalifragilisticexpialidocious/layout</p>\n"
        "  </aside>\n"
        "  <main class='col' id='right'>\n"
        "    <h1 id='title'>HTML &amp; CSS in Pure Zig &mdash; Zero GC</h1>\n"
        "    <div id='tag-cloud' style='width: 170px;'>\n"
        "      <badge class='tag'>Zig</badge>\n"
        "      <badge class='tag'>Metal</badge>\n"
        "      <badge class='tag'>Grid</badge>\n"
        "      <badge class='tag'>OKLCH</badge>\n"
        "    </div>\n"
        "  </main>\n"
        "</div>\n";

    uint32_t root = mf_dom_mount_html(dom, MF_DOM_INVALID, html, strlen(html));
    CHECK(root != MF_DOM_INVALID);
    CHECK(root == mf_dom_root(dom));

    mf_dom_update_and_layout(dom, 720.0f, 520.0f, 1.0f / 60.0f);

    /* HTML entities decoded */
    uint32_t titleId = mf_dom_get_by_id(dom, "title");
    size_t tlen = 0;
    const char *tstr = mf_dom_get_text(dom, titleId, &tlen);
    CHECK(tstr != NULL && strstr(tstr, "HTML & CSS") != NULL);

    /* Long paragraph in 180px column (156px content width) automatically wrapped onto >= 4 lines */
    uint32_t paraId = mf_dom_get_by_id(dom, "para");
    MfCssLayoutResult lPara = mf_dom_get_layout(dom, paraId);
    CHECK(lPara.border_box.w <= 160.0f);
    CHECK(lPara.border_box.h >= 75.0f);

    /* Single oversized URL without spaces automatically broke mid-word onto >= 3 lines! */
    uint32_t urlId = mf_dom_get_by_id(dom, "longurl");
    MfCssLayoutResult lUrl = mf_dom_get_layout(dom, urlId);
    CHECK(lUrl.border_box.h >= 55.0f);

    /* Inline-block tag cloud inside 170px container: 2 pills per line (76px each = 152px <= 170px),
     * 3rd & 4th pills automatically shifted to row 2! */
    uint32_t tags[8];
    uint32_t tc = mf_dom_query_selector_all(dom, ".tag", tags, 8);
    CHECK(tc == 4);
    MfRect t0 = mf_dom_get_layout(dom, tags[0]).border_box;
    MfRect t1 = mf_dom_get_layout(dom, tags[1]).border_box;
    MfRect t2 = mf_dom_get_layout(dom, tags[2]).border_box;
    MfRect t3 = mf_dom_get_layout(dom, tags[3]).border_box;
    CHECK_NEAR(t0.y, t1.y, 1.0f);
    CHECK(t1.x > t0.x + t0.w);
    CHECK(t2.y >= t0.y + t0.h);
    CHECK_NEAR(t2.y, t3.y, 1.0f);

    /* Pure C imperative DOM manipulation: create, insert, toggle class, remove */
    uint32_t extra = mf_dom_create_element(dom, MF_TAG_BADGE);
    CHECK(mf_dom_add_class(dom, extra, "tag"));
    CHECK(mf_dom_has_class(dom, extra, "tag"));
    CHECK(!mf_dom_toggle_class(dom, extra, "tag"));
    CHECK(!mf_dom_has_class(dom, extra, "tag"));
    CHECK(mf_dom_toggle_class(dom, extra, "tag"));
    CHECK(mf_dom_set_attr(dom, extra, "data-role", "chip"));
    CHECK(strcmp(mf_dom_get_attr(dom, extra, "data-role"), "chip") == 0);
    uint32_t cloud = mf_dom_get_by_id(dom, "tag-cloud");
    CHECK(mf_dom_insert_before(dom, cloud, extra, tags[0]));
    CHECK(mf_dom_first_child(dom, cloud) == extra);
    CHECK(mf_dom_remove_node(dom, extra));
    CHECK(mf_dom_first_child(dom, cloud) == tags[0]);

    mf_dom_destroy(dom);
}

/* =========================================================================
 * 3. W3C Events, Bubbling, Controls (<switch>, <slider>, <input>, <scroll>)
 * ========================================================================= */
static void test_events_and_controls(void) {
    MfDom *dom = mf_dom_create();
    const char *html =
        "<style>\n"
        "  .root { display: grid; grid-template-columns: 1fr; gap: 12px; padding: 16px; }\n"
        "  .btn { transition: all 0.2s spring(24, 0.9); }\n"
        "  .btn:hover { background: #ec4899; }\n"
        "</style>\n"
        "<div id='wrap' class='root'>\n"
        "  <button id='btn' class='btn'>Run</button>\n"
        "  <switch id='sw' />\n"
        "  <checkbox id='chk' checked />\n"
        "  <slider id='sl' min='0' max='100' step='5' value='25' style='width: 200px;' />\n"
        "  <input id='inp' placeholder='Enter text' />\n"
        "  <scroll id='sc' style='height: 80px;'>\n"
        "    <div style='height: 300px;'>Tall scrollable content</div>\n"
        "  </scroll>\n"
        "</div>\n";

    mf_dom_mount_html(dom, MF_DOM_INVALID, html, strlen(html));
    mf_dom_update_and_layout(dom, 400.0f, 600.0f, 1.0f / 60.0f);

    EventLog log;
    memset(&log, 0, sizeof(log));
    uint32_t wrap = mf_dom_get_by_id(dom, "wrap");
    uint32_t btn  = mf_dom_get_by_id(dom, "btn");
    uint32_t sw   = mf_dom_get_by_id(dom, "sw");
    uint32_t chk  = mf_dom_get_by_id(dom, "chk");
    uint32_t sl   = mf_dom_get_by_id(dom, "sl");
    uint32_t inp  = mf_dom_get_by_id(dom, "inp");
    uint32_t sc   = mf_dom_get_by_id(dom, "sc");

    mf_dom_on(dom, wrap, MF_EVT_CLICK, on_parent_click, &log);
    mf_dom_on(dom, btn,  MF_EVT_CLICK, on_btn_click, &log);
    mf_dom_on(dom, sw,   MF_EVT_CHANGE, on_change, &log);
    mf_dom_on(dom, sl,   MF_EVT_INPUT, on_input, &log);
    mf_dom_on(dom, sc,   MF_EVT_SCROLL, on_scroll, &log);

    /* Hovering a non-hoverable container does NOT dirty/wake the DOM; hovering .btn:hover DOES */
    MfRect wb = mf_dom_get_layout(dom, wrap).border_box;
    CHECK(!mf_dom_dispatch_mouse_move(dom, wb.x + 2, wb.y + 2));

    /* Hover + click bubbling */
    MfRect bb = mf_dom_get_layout(dom, btn).border_box;
    CHECK(mf_dom_dispatch_mouse_move(dom, bb.x + 8, bb.y + 8));
    CHECK(mf_dom_hovered_node(dom) == btn);
    CHECK((mf_dom_get_state_flags(dom, btn) & MF_CSS_STATE_HOVER) != 0);
    /* Hover triggered spring transition -> updateAndLayout returns true! */
    CHECK(mf_dom_update_and_layout(dom, 400.0f, 600.0f, 1.0f / 60.0f));

    mf_dom_dispatch_mouse_down(dom, bb.x + 8, bb.y + 8);
    mf_dom_dispatch_mouse_up(dom, bb.x + 8, bb.y + 8);
    CHECK(log.btn_clicks == 1 && log.parent_clicks == 1);

    /* stop_propagation blocks bubbling to wrap */
    log.stop_on_btn = true;
    mf_dom_dispatch_mouse_down(dom, bb.x + 8, bb.y + 8);
    mf_dom_dispatch_mouse_up(dom, bb.x + 8, bb.y + 8);
    CHECK(log.btn_clicks == 2 && log.parent_clicks == 1);

    /* Switch toggle + checkbox */
    MfRect sb = mf_dom_get_layout(dom, sw).border_box;
    CHECK(!mf_dom_is_checked(dom, sw));
    mf_dom_dispatch_mouse_down(dom, sb.x + 8, sb.y + 8);
    mf_dom_dispatch_mouse_up(dom, sb.x + 8, sb.y + 8);
    CHECK(mf_dom_is_checked(dom, sw) && log.changes == 1 && log.last_checked);
    CHECK(mf_dom_is_checked(dom, chk));

    /* Slider scrubbing with step=5 */
    MfRect slb = mf_dom_get_layout(dom, sl).border_box;
    mf_dom_dispatch_mouse_down(dom, slb.x + slb.w * 0.76f, slb.y + 10.0f);
    mf_dom_dispatch_mouse_up(dom, slb.x + slb.w * 0.76f, slb.y + 10.0f);
    CHECK_NEAR(mf_dom_get_value_f32(dom, sl), 75.0f, 1e-3f);
    CHECK(log.inputs >= 1);

    /* Input focus + typing + Backspace + Tab cycling */
    mf_dom_focus(dom, inp);
    CHECK(mf_dom_focused_node(dom) == inp);
    mf_dom_dispatch_key(dom, 0, "Metal", 5, false);
    mf_dom_dispatch_key(dom, MF_DOM_KEY_BACKSPACE, "", 0, false);
    size_t vlen = 0;
    const char *v = mf_dom_get_value_str(dom, inp, &vlen);
    CHECK(vlen == 4 && strcmp(v, "Meta") == 0);
    mf_dom_dispatch_key(dom, MF_DOM_KEY_TAB, "", 0, false);
    CHECK(mf_dom_focused_node(dom) != inp);

    /* Scroll container clamps cleanly & fires MF_EVT_SCROLL */
    MfRect scb = mf_dom_get_layout(dom, sc).border_box;
    CHECK(mf_dom_dispatch_scroll(dom, scb.x + 10, scb.y + 10, 0.0f, -60.0f));
    float sx = 0, sy = 0;
    mf_dom_get_scroll(dom, sc, &sx, &sy);
    CHECK_NEAR(sy, 60.0f, 0.5f);
    CHECK(log.scrolls == 1);

    mf_dom_destroy(dom);

    /* Compound CSS selectors (.tab.active) + embedded sub-rect layout origin */
    MfDom *emb = mf_dom_create();
    const char *embHtml =
        "<style>\n"
        "  .bar { display: grid; grid-template-columns: 1fr 1fr; gap: 8px; padding: 10px; }\n"
        "  .tab { background: #1e293b; color: #94a3b8; padding: 8px; }\n"
        "  .tab.active { background: #6366f1; color: #ffffff; }\n"
        "</style>\n"
        "<div class='bar'>\n"
        "  <button id='t1' class='tab active'>Active</button>\n"
        "  <button id='t2' class='tab'>Inactive</button>\n"
        "</div>\n";
    mf_dom_mount_html(emb, MF_DOM_INVALID, embHtml, strlen(embHtml));
    mf_dom_update_and_layout_in_rect(emb, 292.0f, 70.0f, 600.0f, 300.0f, 1.0f / 60.0f);
    uint32_t t1 = mf_dom_get_by_id(emb, "t1");
    uint32_t t2 = mf_dom_get_by_id(emb, "t2");
    CHECK(t1 != MF_DOM_INVALID && t2 != MF_DOM_INVALID);
    /* Verify compound selector matched t1 (.tab.active) but not t2 (.tab) */
    const MfCssStyle *s1 = mf_css_tree_get_style(mf_dom_get_css_tree(emb), mf_dom_css_node_for_dom(emb, t1));
    const MfCssStyle *s2 = mf_css_tree_get_style(mf_dom_get_css_tree(emb), mf_dom_css_node_for_dom(emb, t2));
    CHECK(s1 != NULL && s2 != NULL);
    CHECK_NEAR(s1->bg_color.srgb.b, 241.0f / 255.0f, 0.03f);
    CHECK_NEAR(s2->bg_color.srgb.r, 30.0f / 255.0f, 0.03f);
    /* Verify sub-rect origin shifted layout boxes AND hit-testing accurately */
    MfRect r1 = mf_dom_get_layout(emb, t1).border_box;
    CHECK(r1.x >= 300.0f && r1.y >= 78.0f);
    CHECK(mf_dom_hit_test(emb, r1.x + 12.0f, r1.y + 10.0f) == t1);
    CHECK(mf_dom_hit_test(emb, 12.0f, 10.0f) == MF_DOM_INVALID);
    mf_dom_destroy(emb);
}

/* =========================================================================
 * 4. Zero-GC Benchmark & Leak Audit
 * ========================================================================= */
static void test_benchmark_and_leaks(void) {
    MfDom *dom = mf_dom_create();
    const char *css =
        ".grid { display: grid; grid-template-columns: repeat(4, 1fr); gap: 8px; padding: 12px; }\n"
        ".cell { background: #1e293b; padding: 8px; border-radius: 8px; color: #f8fafc; }\n";
    mf_dom_load_css(dom, css, strlen(css));

    uint32_t root = mf_dom_create_element(dom, MF_TAG_DIV);
    mf_dom_add_class(dom, root, "grid");
    for (int i = 0; i < 200; i++) {
        uint32_t c = mf_dom_create_element(dom, MF_TAG_DIV);
        mf_dom_add_class(dom, c, "cell");
        mf_dom_set_text(dom, c, "Zero-GC card text wraps cleanly", 31);
        mf_dom_append_child(dom, root, c);
    }

    double t0 = now_us();
    for (int it = 0; it < 100; it++) {
        mf_dom_set_text(dom, root, "", 0); /* force dirty re-solve */
        mf_dom_update_and_layout(dom, 1280.0f, 800.0f, 1.0f / 60.0f);
    }
    double avg_dirty_us = (now_us() - t0) / 100.0;

    double t1 = now_us();
    for (int it = 0; it < 1000; it++) {
        mf_dom_update_and_layout(dom, 1280.0f, 800.0f, 1.0f / 60.0f);
    }
    double avg_clean_us = (now_us() - t1) / 1000.0;
    printf("  [bench] 201-node Retained DOM: dirty solve=%.1f us/frame | clean skip=%.3f us/frame\n",
           avg_dirty_us, avg_clean_us);
    CHECK(avg_dirty_us < 8000.0);
    CHECK(avg_clean_us < 10.0);

    mf_dom_destroy(dom);

    MfMemBudgetStats ms = mf_mem_budget_stats(NULL);
    CHECK(ms.live_objects == 0);
    CHECK(ms.current_bytes == 0);
}

/* =========================================================================
 * 5. Memory Utilization, Pool Lifecycle, HTML/Query/Event/Key Regressions
 * ========================================================================= */
static void on_clear_dom_click(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)e;
    int *fired = (int *)ud;
    (*fired)++;
    mf_dom_clear(dom);
}

static void test_memory_and_dom_regressions(void) {
    /* 5A. Dramatic memory reduction (< 768 KB vs 15.44 MB before!) */
    size_t base_dom_bytes = mf_dom_memory_bytes(NULL);
    CHECK(base_dom_bytes < 768u * 1024u);

    MfDom *dom = mf_dom_create();
    CHECK(dom != NULL);
    CHECK(mf_dom_memory_bytes(dom) == base_dom_bytes);
    CHECK(mf_dom_live_node_count(dom) == 0);

    /* 5B. HTML parser edge cases: DOCTYPE, </STYLE>, &apos;, numeric entities, stray close tag, comments */
    const char *html =
        "<!DOCTYPE html>\n"
        "<STYLE>\n"
        "  .box { display: grid; grid-template-columns: 1fr; padding: 12px; gap: 6px; }\n"
        "  .hidden { display: none; }\n"
        "</STYLE>\n"
        "<div id='root' class='box'>\n"
        "  <h1 id='h'>Hello <!-- gap --> world &apos;&#65;&#x2605;</h1>\n"
        "  <p id='after-stray'></span>Kept inside root</p>\n"
        "  <button id='b1' class='tab active'>B1</button>\n"
        "  <button id='b-hid' class='tab hidden'>Hidden</button>\n"
        "  <input id='inp' placeholder='Say &apos;hi&apos;' />\n"
        "  <slider id='sl' min='0' max='100' step='10' value='30' style='width: 200px;' />\n"
        "  <scroll id='outer' style='height: 90px;'>\n"
        "    <scroll id='inner' style='height: 60px;'>\n"
        "      <div style='height: 120px;'>Inner tall</div>\n"
        "    </scroll>\n"
        "    <div style='height: 240px;'>Outer tall</div>\n"
        "  </scroll>\n"
        "</div>\n";

    uint32_t root = mf_dom_mount_html_cstr(dom, MF_DOM_INVALID, html);
    CHECK(root != MF_DOM_INVALID);
    CHECK(mf_dom_live_node_count(dom) >= 9);
    mf_dom_update_and_layout(dom, 640.0f, 480.0f, 1.0f / 60.0f);

    /* Introspection APIs: mf_dom_get_computed_style & mf_dom_get_inline_style */
    const MfCssStyle *rootComp = mf_dom_get_computed_style(dom, root);
    CHECK(rootComp != NULL && rootComp->display == MF_CSS_DISPLAY_GRID);
    CHECK_NEAR(rootComp->padding[0].value, 12.0f, 1e-3f);
    uint32_t sl = mf_dom_get_by_id(dom, "sl");
    CHECK(mf_dom_get_inline_style(dom, sl) != NULL);
    CHECK_NEAR(mf_dom_get_inline_style(dom, sl)->width.value, 200.0f, 1e-3f);
    CHECK(mf_dom_get_inline_style(dom, root) == NULL);

    /* HTML entity + comment space + stray closing tag checks */
    uint32_t h = mf_dom_get_by_id(dom, "h");
    size_t hlen = 0;
    const char *htxt = mf_dom_get_text(dom, h, &hlen);
    CHECK(htxt != NULL && strcmp(htxt, "Hello world 'A\xE2\x98\x85") == 0);
    uint32_t afterStray = mf_dom_get_by_id(dom, "after-stray");
    CHECK(afterStray != MF_DOM_INVALID && mf_dom_parent(dom, afterStray) == root);

    /* Compound & comma-separated querySelectorAll */
    uint32_t qids[8];
    CHECK(mf_dom_query_selector_all(dom, "button.tab.active", qids, 8) == 1);
    CHECK(qids[0] == mf_dom_get_by_id(dom, "b1"));
    CHECK(mf_dom_query_selector_all(dom, "h1, button.tab.active", qids, 8) == 2);

    /* Placeholder entities + macOS PUA function key filter + Enter change event on <input> */
    uint32_t inp = mf_dom_get_by_id(dom, "inp");
    CHECK(strcmp(mf_dom_get_placeholder(dom, inp), "Say 'hi'") == 0);
    EventLog log; memset(&log, 0, sizeof(log));
    mf_dom_on(dom, inp, MF_EVT_CHANGE, on_change, &log);
    mf_dom_on(dom, sl, MF_EVT_INPUT, on_input, &log);
    mf_dom_on(dom, sl, MF_EVT_CHANGE, on_change, &log);
    mf_dom_focus(dom, inp);
    mf_dom_dispatch_key_cstr(dom, MF_DOM_KEY_NONE, "OK", false);
    mf_dom_dispatch_key(dom, MF_DOM_KEY_LEFT, "\xEF\x9C\x82", 3, false); /* macOS NSLeftArrowFunctionKey */
    mf_dom_dispatch_key(dom, MF_DOM_KEY_NONE, "\x7F", 1, false);         /* ASCII DEL */
    size_t ilen = 0;
    CHECK(strcmp(mf_dom_get_value_str(dom, inp, &ilen), "OK") == 0 && ilen == 2);
    mf_dom_dispatch_key(dom, MF_DOM_KEY_ENTER, "\r", 1, false);
    CHECK(log.changes == 1);

    /* Tab cycle follows document order and SKIPS display:none hidden button! */
    uint32_t b1 = mf_dom_get_by_id(dom, "b1");
    mf_dom_focus(dom, b1);
    mf_dom_dispatch_key(dom, MF_DOM_KEY_TAB, "", 0, false);
    CHECK(mf_dom_focused_node(dom) == inp); /* Skipped #b-hid! */
    mf_dom_dispatch_key(dom, MF_DOM_KEY_TAB, "", 0, false);
    CHECK(mf_dom_focused_node(dom) == sl);

    /* Keyboard arrow stepping on focused <slider> */
    CHECK(mf_dom_dispatch_key(dom, MF_DOM_KEY_RIGHT, "", 0, false));
    CHECK_NEAR(mf_dom_get_value_f32(dom, sl), 40.0f, 1e-3f);
    CHECK(mf_dom_dispatch_key(dom, MF_DOM_KEY_LEFT, "", 0, true)); /* shift = 2x step */
    CHECK_NEAR(mf_dom_get_value_f32(dom, sl), 20.0f, 1e-3f);
    CHECK(log.inputs >= 2 && log.changes >= 3);

    /* Scroll chaining: inner hits bottom, subsequent wheel chains to outer; scrolling at top returns false */
    uint32_t outer = mf_dom_get_by_id(dom, "outer");
    uint32_t inner = mf_dom_get_by_id(dom, "inner");
    MfRect ib = mf_dom_get_layout(dom, inner).border_box;
    CHECK(!mf_dom_dispatch_scroll(dom, ib.x + 8, ib.y + 8, 0.0f, 50.0f)); /* Already at top -> no-op! */
    CHECK(mf_dom_dispatch_scroll(dom, ib.x + 8, ib.y + 8, 0.0f, -200.0f)); /* Scrolls inner to bottom */
    float sx = 0, sy = 0;
    mf_dom_get_scroll(dom, inner, &sx, &sy);
    CHECK(sy > 10.0f);
    CHECK(mf_dom_dispatch_scroll(dom, ib.x + 8, ib.y + 8, 0.0f, -50.0f)); /* Chains to outer! */
    mf_dom_get_scroll(dom, outer, &sx, &sy);
    CHECK(sy > 10.0f);

    /* 5C. Cycle protection, pooled text tier upgrades/downgrades, long attrs & IDs, remove_attr */
    CHECK(!mf_dom_append_child(dom, b1, root));
    CHECK(!mf_dom_insert_before(dom, b1, root, MF_DOM_INVALID));
    CHECK(mf_dom_insert_before(dom, root, b1, b1)); /* self-ref no-op must not loop */

    char longTxt[200];
    memset(longTxt, 'X', 180);
    longTxt[180] = '\0';
    CHECK(mf_dom_set_text_cstr(dom, b1, longTxt)); /* upgrades to large text pool */
    size_t lt = 0;
    CHECK(strlen(mf_dom_get_text(dom, b1, &lt)) == 180 && lt == 180);
    CHECK(mf_dom_set_text_cstr(dom, b1, "tiny")); /* downgrades to small text pool */
    CHECK(strcmp(mf_dom_get_text(dom, b1, &lt), "tiny") == 0 && lt == 4);
    CHECK(mf_dom_set_text_cstr(dom, b1, "")); /* frees slot */
    CHECK(strcmp(mf_dom_get_text(dom, b1, &lt), "") == 0 && lt == 0);

    const char *longKey = "data-very-long-attribute-key-over-24-bytes";
    CHECK(mf_dom_set_attr(dom, b1, longKey, "v1"));
    CHECK(strcmp(mf_dom_get_attr(dom, b1, longKey), "v1") == 0);
    CHECK(mf_dom_set_attr(dom, b1, longKey, "v2"));
    CHECK(strcmp(mf_dom_get_attr(dom, b1, longKey), "v2") == 0);
    CHECK(mf_dom_remove_attr(dom, b1, longKey));
    CHECK(mf_dom_get_attr(dom, b1, longKey) == NULL);

    const char *longId = "node-identifier-that-is-longer-than-forty-eight-characters-total";
    CHECK(mf_dom_set_id(dom, b1, longId));
    CHECK(mf_dom_get_by_id(dom, longId) == b1);

    /* Repeated create/remove recycles slots cleanly without exhausting pools */
    uint32_t beforeLive = mf_dom_live_node_count(dom);
    for (int i = 0; i < 600; i++) {
        uint32_t tmp = mf_dom_create_element(dom, MF_TAG_P);
        CHECK(tmp != MF_DOM_INVALID);
        mf_dom_set_text_cstr(dom, tmp, "pooled");
        mf_dom_set_inline_css_cstr(dom, tmp, "padding-right: 12px;");
        mf_dom_set_attr(dom, tmp, "data-k", "v");
        CHECK(mf_dom_remove_node(dom, tmp));
    }
    CHECK(mf_dom_live_node_count(dom) == beforeLive);

    /* 5D. Re-entrancy safety: clearing DOM inside a click callback on a <switch> */
    mf_dom_clear(dom);
    CHECK(mf_dom_live_node_count(dom) == 0);
    uint32_t swRoot = mf_dom_mount_html_cstr(dom, MF_DOM_INVALID, "<div><switch id='sw-clear' /></div>");
    CHECK(swRoot != MF_DOM_INVALID);
    mf_dom_update_and_layout(dom, 300.0f, 200.0f, 1.0f / 60.0f);
    uint32_t swc = mf_dom_get_by_id(dom, "sw-clear");
    int clearFired = 0;
    mf_dom_on(dom, swc, MF_EVT_CLICK, on_clear_dom_click, &clearFired);
    MfRect swr = mf_dom_get_layout(dom, swc).border_box;
    mf_dom_dispatch_mouse_down(dom, swr.x + 8, swr.y + 8);
    mf_dom_dispatch_mouse_up(dom, swr.x + 8, swr.y + 8);
    CHECK(clearFired == 1 && mf_dom_live_node_count(dom) == 0);

    /* 5E. 201-node DOM resident memory footprint stays < 768 KB (27x smaller than 15.4 MB!) */
    mf_dom_load_css_cstr(dom,
        ".grid { display: grid; grid-template-columns: repeat(4, 1fr); gap: 8px; padding: 12px; }\n"
        ".cell { background: #1e293b; padding: 8px; border-radius: 8px; color: #f8fafc; }\n");
    uint32_t g = mf_dom_create_element(dom, MF_TAG_DIV);
    mf_dom_add_class(dom, g, "grid");
    for (int i = 0; i < 200; i++) {
        uint32_t c = mf_dom_create_element(dom, MF_TAG_DIV);
        mf_dom_add_class(dom, c, "cell");
        mf_dom_set_text_cstr(dom, c, "Zero-GC card text");
        mf_dom_append_child(dom, g, c);
    }
    mf_dom_update_and_layout(dom, 1280.0f, 800.0f, 1.0f / 60.0f);
    size_t resident201 = mf_dom_memory_bytes(dom);
    uint32_t uniq201 = mf_css_tree_unique_style_count(mf_dom_get_css_tree(dom));
    printf("  [mem] 201-node Retained DOM: resident=%zu B (%.2f MB), unique_styles=%u\n",
           resident201, (double)resident201 / (1024.0 * 1024.0), uniq201);
    CHECK(resident201 < 768u * 1024u);
    CHECK(uniq201 <= 4);

    mf_dom_destroy(dom);
}

/* =========================================================================
 * 6. Native <mf-*> Tool Element Tags (43..60) & Zero-Bloat Size Budget
 * ========================================================================= */
static void test_native_mf_tags_and_budget(void) {
    /* Verify exact enum values MF_TAG_MF_SVG..MF_TAG_MF_PALETTE = 43..60 */
    CHECK(MF_TAG_MF_SVG          == 43);
    CHECK(MF_TAG_MF_CANVAS       == 44);
    CHECK(MF_TAG_MF_CHART        == 45);
    CHECK(MF_TAG_MF_SPECTRUM     == 46);
    CHECK(MF_TAG_MF_OSCILLOSCOPE == 47);
    CHECK(MF_TAG_MF_NODE_GRAPH   == 48);
    CHECK(MF_TAG_MF_CODE_EDITOR  == 49);
    CHECK(MF_TAG_MF_COLOR_WHEEL  == 50);
    CHECK(MF_TAG_MF_XPBD         == 51);
    CHECK(MF_TAG_MF_PARTICLES    == 52);
    CHECK(MF_TAG_MF_SPLIT_PANE   == 53);
    CHECK(MF_TAG_MF_VIRTUAL_LIST == 54);
    CHECK(MF_TAG_MF_PERF_HUD     == 55);
    CHECK(MF_TAG_MF_SAFETY_BADGE == 56);
    CHECK(MF_TAG_MF_MODAL        == 57);
    CHECK(MF_TAG_MF_DRAWER       == 58);
    CHECK(MF_TAG_MF_TOAST        == 59);
    CHECK(MF_TAG_MF_PALETTE      == 60);

    size_t base_dom_bytes = mf_dom_memory_bytes(NULL);
    printf("  [mem] Base MfDom sizeof: %zu B (%.1f KB, budget <= 620 KB)\n",
           base_dom_bytes, (double)base_dom_bytes / 1024.0);
    CHECK(base_dom_bytes <= 620u * 1024u);

    MfDom *dom = mf_dom_create();
    CHECK(dom != NULL);

    const char *html =
        "<div id='app' style='display: grid; grid-template-columns: 1fr; gap: 8px; padding: 12px;'>\n"
        "  <mf-svg id='t-svg'>\n"
        "  <mf-canvas id='t-canvas'></mf-canvas>\n"
        "  <mf-chart id='t-chart'>\n"
        "  <mf-spectrum id='t-spec'>\n"
        "  <mf-oscilloscope id='t-osc'>\n"
        "  <mf-node-graph id='t-graph'></mf-node-graph>\n"
        "  <mf-code-editor id='t-editor'>int main(void) { return 0; }</mf-code-editor>\n"
        "  <mf-color-wheel id='t-wheel'>\n"
        "  <mf-xpbd id='t-xpbd'></mf-xpbd>\n"
        "  <mf-particles id='t-parts'></mf-particles>\n"
        "  <mf-split-pane id='t-split'>\n"
        "    <div id='pane-l' style='height: 80px;'>Left</div>\n"
        "    <div id='pane-r' style='height: 80px;'>Right</div>\n"
        "  </mf-split-pane>\n"
        "  <mf-virtual-list id='t-vlist'></mf-virtual-list>\n"
        "  <mf-perf-hud id='t-hud'>120 FPS</mf-perf-hud>\n"
        "  <mf-safety-badge id='t-safe'>0 faults</mf-safety-badge>\n"
        "  <mf-modal id='t-modal'><p>Confirm action</p></mf-modal>\n"
        "  <mf-drawer id='t-drawer'><p>Inspector</p></mf-drawer>\n"
        "  <mf-toast id='t-toast'>Saved!</mf-toast>\n"
        "  <mf-palette id='t-palette'><input placeholder='Type command' /></mf-palette>\n"
        "</div>\n";

    uint32_t root = mf_dom_mount_html_cstr(dom, MF_DOM_INVALID, html);
    CHECK(root != MF_DOM_INVALID);
    mf_dom_update_and_layout(dom, 1024.0f, 768.0f, 1.0f / 60.0f);

    static const struct { const char *id; const char *tag_sel; MfDomTag tag; } expected[18] = {
        { "t-svg",     "mf-svg",          MF_TAG_MF_SVG },
        { "t-canvas",  "mf-canvas",       MF_TAG_MF_CANVAS },
        { "t-chart",   "mf-chart",        MF_TAG_MF_CHART },
        { "t-spec",    "mf-spectrum",     MF_TAG_MF_SPECTRUM },
        { "t-osc",     "mf-oscilloscope", MF_TAG_MF_OSCILLOSCOPE },
        { "t-graph",   "mf-node-graph",   MF_TAG_MF_NODE_GRAPH },
        { "t-editor",  "mf-code-editor",  MF_TAG_MF_CODE_EDITOR },
        { "t-wheel",   "mf-color-wheel",  MF_TAG_MF_COLOR_WHEEL },
        { "t-xpbd",    "mf-xpbd",         MF_TAG_MF_XPBD },
        { "t-parts",   "mf-particles",    MF_TAG_MF_PARTICLES },
        { "t-split",   "mf-split-pane",   MF_TAG_MF_SPLIT_PANE },
        { "t-vlist",   "mf-virtual-list", MF_TAG_MF_VIRTUAL_LIST },
        { "t-hud",     "mf-perf-hud",     MF_TAG_MF_PERF_HUD },
        { "t-safe",    "mf-safety-badge", MF_TAG_MF_SAFETY_BADGE },
        { "t-modal",   "mf-modal",        MF_TAG_MF_MODAL },
        { "t-drawer",  "mf-drawer",       MF_TAG_MF_DRAWER },
        { "t-toast",   "mf-toast",        MF_TAG_MF_TOAST },
        { "t-palette", "mf-palette",      MF_TAG_MF_PALETTE },
    };

    for (int i = 0; i < 18; i++) {
        uint32_t nid = mf_dom_get_by_id(dom, expected[i].id);
        CHECK(nid != MF_DOM_INVALID);
        CHECK(mf_dom_get_tag(dom, nid) == expected[i].tag);
        CHECK(mf_dom_query_selector(dom, expected[i].tag_sel) == nid);
        CHECK(mf_dom_parent(dom, nid) == root);
    }

    /* Check UA defaults: split-pane lays out 2 columns side-by-side */
    MfRect pl = mf_dom_get_layout(dom, mf_dom_get_by_id(dom, "pane-l")).border_box;
    MfRect pr = mf_dom_get_layout(dom, mf_dom_get_by_id(dom, "pane-r")).border_box;
    CHECK_NEAR(pl.y, pr.y, 1.0f);
    CHECK(pr.x >= pl.x + pl.w + 4.0f);

    /* Check UA defaults: color-wheel dimensions, particles pointer-events, overlays fixed + z-index */
    MfRect cw = mf_dom_get_layout(dom, mf_dom_get_by_id(dom, "t-wheel")).border_box;
    CHECK_NEAR(cw.w, 160.0f, 1.0f);
    CHECK_NEAR(cw.h, 160.0f, 1.0f);
    const MfCssStyle *parts_s = mf_dom_get_computed_style(dom, mf_dom_get_by_id(dom, "t-parts"));
    CHECK(parts_s != NULL && parts_s->pointer_events == MF_CSS_PE_NONE);
    const MfCssStyle *modal_s = mf_dom_get_computed_style(dom, mf_dom_get_by_id(dom, "t-modal"));
    CHECK(modal_s != NULL && modal_s->position == MF_CSS_POS_FIXED && modal_s->z_index >= 1000);

    /* Check interactive native tags are keyboard-focusable */
    uint32_t ed = mf_dom_get_by_id(dom, "t-editor");
    uint32_t canvas = mf_dom_get_by_id(dom, "t-canvas");
    uint32_t wheel = mf_dom_get_by_id(dom, "t-wheel");
    uint32_t pal = mf_dom_get_by_id(dom, "t-palette");
    mf_dom_focus(dom, ed);     CHECK(mf_dom_focused_node(dom) == ed);
    mf_dom_focus(dom, canvas); CHECK(mf_dom_focused_node(dom) == canvas);
    mf_dom_focus(dom, wheel);  CHECK(mf_dom_focused_node(dom) == wheel);
    mf_dom_focus(dom, pal);    CHECK(mf_dom_focused_node(dom) == pal);

    /* Check inner text preserved for non-void tags */
    size_t ed_len = 0;
    CHECK(strstr(mf_dom_get_text(dom, ed, &ed_len), "int main") != NULL);

    mf_dom_destroy(dom);
}

/* =========================================================================
 * 7. Zero-Bloat Node Attachment Registry (32-Slot Lifecycle & Zero Leaks)
 * ========================================================================= */
typedef struct {
    int id;
    int *dtor_counter;
} TestAttachment;

static void test_attach_dtor(void *ptr) {
    TestAttachment *a = (TestAttachment *)ptr;
    if (a && a->dtor_counter) {
        (*(a->dtor_counter))++;
    }
    free(a);
}

static TestAttachment *make_attachment(int id, int *counter) {
    TestAttachment *a = (TestAttachment *)malloc(sizeof(TestAttachment));
    a->id = id;
    a->dtor_counter = counter;
    return a;
}

static void test_node_attachments(void) {
    MfDom *dom = mf_dom_create();
    int dtor_count = 0;

    uint32_t root = mf_dom_create_element(dom, MF_TAG_DIV);
    uint32_t c1 = mf_dom_create_element(dom, MF_TAG_MF_CANVAS);
    uint32_t c2 = mf_dom_create_element(dom, MF_TAG_MF_CHART);
    uint32_t c3 = mf_dom_create_element(dom, MF_TAG_MF_CODE_EDITOR);
    mf_dom_append_child(dom, root, c1);
    mf_dom_append_child(dom, c1, c2);
    mf_dom_append_child(dom, root, c3);

    /* NULL / invalid guards */
    CHECK(!mf_dom_set_node_data(NULL, c1, 1, NULL, NULL));
    CHECK(!mf_dom_set_node_data(dom, MF_DOM_INVALID, 1, NULL, NULL));
    CHECK(mf_dom_get_node_data(dom, c1, 0) == NULL);
    CHECK(mf_dom_get_node_data_kind(dom, c1) == 0);

    /* Attach, query by matching kind, wrong kind, and wildcard kind=0 */
    TestAttachment *a1 = make_attachment(1, &dtor_count);
    CHECK(mf_dom_set_node_data(dom, c1, 101, a1, test_attach_dtor));
    CHECK(mf_dom_get_node_data(dom, c1, 101) == a1);
    CHECK(mf_dom_get_node_data(dom, c1, 999) == NULL);
    CHECK(mf_dom_get_node_data(dom, c1, 0) == a1);
    CHECK(mf_dom_get_node_data_kind(dom, c1) == 101);

    /* Re-registering SAME pointer updates kind without invoking dtor */
    CHECK(mf_dom_set_node_data(dom, c1, 102, a1, test_attach_dtor));
    CHECK(dtor_count == 0);
    CHECK(mf_dom_get_node_data_kind(dom, c1) == 102);

    /* Overwriting with a NEW pointer invokes old dtor immediately */
    TestAttachment *a1_new = make_attachment(2, &dtor_count);
    CHECK(mf_dom_set_node_data(dom, c1, 103, a1_new, test_attach_dtor));
    CHECK(dtor_count == 1);
    CHECK(mf_dom_get_node_data(dom, c1, 103) == a1_new);

    /* Removing parent node invokes dtors on BOTH parent and nested child */
    TestAttachment *a2 = make_attachment(3, &dtor_count);
    CHECK(mf_dom_set_node_data(dom, c2, 201, a2, test_attach_dtor));
    CHECK(mf_dom_remove_node(dom, c1));
    CHECK(dtor_count == 3);

    /* Explicit detach with ptr == NULL invokes dtor and frees slot */
    TestAttachment *a3 = make_attachment(4, &dtor_count);
    CHECK(mf_dom_set_node_data(dom, c3, 301, a3, test_attach_dtor));
    CHECK(mf_dom_set_node_data(dom, c3, 0, NULL, NULL));
    CHECK(dtor_count == 4);
    CHECK(mf_dom_get_node_data_kind(dom, c3) == 0);

    /* Fill all 32 slots -> 33rd fails gracefully; mf_dom_clear frees all 32 */
    int cleared_dtors = 0;
    for (int i = 0; i < MF_DOM_MAX_ATTACHMENTS; i++) {
        uint32_t n = mf_dom_create_element(dom, MF_TAG_MF_SVG);
        mf_dom_append_child(dom, root, n);
        CHECK(mf_dom_set_node_data(dom, n, (uint32_t)(i + 1), make_attachment(i, &cleared_dtors), test_attach_dtor));
    }
    uint32_t extra = mf_dom_create_element(dom, MF_TAG_MF_SVG);
    int dummy = 99;
    CHECK(!mf_dom_set_node_data(dom, extra, 777, &dummy, NULL));
    mf_dom_clear(dom);
    CHECK(cleared_dtors == MF_DOM_MAX_ATTACHMENTS);

    /* mf_dom_destroy invokes dtors for remaining attachments */
    int destroy_dtors = 0;
    uint32_t r2 = mf_dom_create_element(dom, MF_TAG_DIV);
    CHECK(mf_dom_set_node_data(dom, r2, 55, make_attachment(55, &destroy_dtors), test_attach_dtor));
    mf_dom_destroy(dom);
    CHECK(destroy_dtors == 1);
}

/* =========================================================================
 * 8. Unified Programmatic Layout Builders
 * ========================================================================= */
static void test_layout_builders(void) {
    MfDom *dom = mf_dom_create();
    uint32_t root = mf_dom_create_element(dom, MF_TAG_DIV);
    CHECK(mf_dom_set_grid_layout(dom, root, "200px 1fr", "60px 1fr", 12.0f));
    CHECK(mf_dom_set_spacing(dom, root, 10.0f, 16.0f, 0.0f, 0.0f));

    uint32_t header = mf_dom_create_element(dom, MF_TAG_HEADER);
    CHECK(mf_dom_set_grid_item(dom, header, 1, 3, 1, 2)); /* Span cols 1..3, row 1 */
    mf_dom_append_child(dom, root, header);

    uint32_t vstack = mf_dom_create_element(dom, MF_TAG_DIV);
    CHECK(mf_dom_set_grid_item(dom, vstack, 1, 2, 2, 3));
    CHECK(mf_dom_set_stack_layout(dom, vstack, true, 10.0f));
    uint32_t v0 = mf_dom_create_element(dom, MF_TAG_DIV);
    uint32_t v1 = mf_dom_create_element(dom, MF_TAG_DIV);
    CHECK(mf_dom_set_size(dom, v0, "100%", "30px"));
    CHECK(mf_dom_set_size(dom, v1, "100%", "40px"));
    mf_dom_append_child(dom, vstack, v0);
    mf_dom_append_child(dom, vstack, v1);
    mf_dom_append_child(dom, root, vstack);

    uint32_t hstack = mf_dom_create_element(dom, MF_TAG_DIV);
    CHECK(mf_dom_set_grid_item(dom, hstack, 2, 3, 2, 3));
    CHECK(mf_dom_set_stack_layout(dom, hstack, false, 12.0f));
    uint32_t h0 = mf_dom_create_element(dom, MF_TAG_DIV);
    uint32_t h1 = mf_dom_create_element(dom, MF_TAG_DIV);
    CHECK(mf_dom_set_size(dom, h0, NULL, "40px"));
    CHECK(mf_dom_set_size(dom, h1, NULL, "40px"));
    mf_dom_append_child(dom, hstack, h0);
    mf_dom_append_child(dom, hstack, h1);
    mf_dom_append_child(dom, root, hstack);

    /* Positioned overlay badge with NAN auto sides */
    uint32_t badge = mf_dom_create_element(dom, MF_TAG_BADGE);
    CHECK(mf_dom_set_size(dom, badge, "80px", "24px"));
    CHECK(mf_dom_set_position(dom, badge, MF_CSS_POS_ABSOLUTE, 12.0f, 20.0f, NAN, NAN, 42));
    CHECK(mf_dom_set_visibility(dom, badge, false, 0.35f));
    mf_dom_append_child(dom, root, badge);

    /* Partial NAN spacing update preserves untouched axes */
    CHECK(mf_dom_set_spacing(dom, v0, 6.0f, 12.0f, 2.0f, 4.0f));
    CHECK(mf_dom_set_spacing(dom, v0, NAN, 18.0f, NAN, NAN));

    mf_dom_update_and_layout(dom, 800.0f, 500.0f, 1.0f / 60.0f);

    MfRect hr = mf_dom_get_layout(dom, header).border_box;
    CHECK_NEAR(hr.h, 60.0f, 1.0f);
    CHECK(hr.w >= 760.0f); /* Spanned both columns inside 800 - 32 pad */

    MfRect vr0 = mf_dom_get_layout(dom, v0).border_box;
    MfRect vr1 = mf_dom_get_layout(dom, v1).border_box;
    CHECK(vr1.y >= vr0.y + vr0.h + 8.0f);

    MfRect hsr0 = mf_dom_get_layout(dom, h0).border_box;
    MfRect hsr1 = mf_dom_get_layout(dom, h1).border_box;
    CHECK_NEAR(hsr0.y, hsr1.y, 1.0f);
    CHECK(hsr1.x >= hsr0.x + hsr0.w + 10.0f);
    CHECK(hsr0.w > 100.0f && hsr1.w > 100.0f);

    const MfCssStyle *v0s = mf_dom_get_computed_style(dom, v0);
    CHECK(v0s != NULL);
    CHECK_NEAR(v0s->padding[0].value, 6.0f, 1e-3f);
    CHECK_NEAR(v0s->padding[1].value, 18.0f, 1e-3f);
    CHECK_NEAR(v0s->margin[0].value, 2.0f, 1e-3f);

    MfCssLayoutResult blr = mf_dom_get_layout(dom, badge);
    const MfCssStyle *bs = mf_dom_get_computed_style(dom, badge);
    CHECK(!blr.visible);
    CHECK(bs != NULL && bs->position == MF_CSS_POS_ABSOLUTE && bs->z_index == 42 && bs->has_z_index);
    CHECK(bs->inset[0].unit == MF_CSS_UNIT_PX && bs->inset[2].unit == MF_CSS_UNIT_AUTO);
    CHECK_NEAR(bs->opacity, 0.35f, 1e-3f);
    CHECK_NEAR(blr.border_box.x, 800.0f - 20.0f - 80.0f, 1.5f);
    CHECK_NEAR(blr.border_box.y, 12.0f, 1.5f);

    /* Re-show while keeping opacity unchanged via NAN */
    CHECK(mf_dom_set_visibility(dom, badge, true, NAN));
    mf_dom_update_and_layout(dom, 800.0f, 500.0f, 1.0f / 60.0f);
    CHECK(mf_dom_get_layout(dom, badge).visible);
    CHECK_NEAR(mf_dom_get_computed_style(dom, badge)->opacity, 0.35f, 1e-3f);

    /* NaN/Inf/NULL safety */
    CHECK(!mf_dom_set_grid_layout(NULL, root, "1fr", NULL, NAN));
    CHECK(!mf_dom_set_stack_layout(dom, MF_DOM_INVALID, true, INFINITY));
    CHECK(!mf_dom_set_position(NULL, root, MF_CSS_POS_FIXED, NAN, NAN, NAN, NAN, 0));

    mf_dom_destroy(dom);
}

/* =========================================================================
 * 9. Unified Animation, Spring, Keyframe, Transform & Reduced Motion APIs
 * ========================================================================= */
static void test_animations_springs_keyframes(void) {
    MfDom *dom = mf_dom_create();
    uint32_t root = mf_dom_create_element(dom, MF_TAG_DIV);
    uint32_t box = mf_dom_create_element(dom, MF_TAG_DIV);
    uint32_t card = mf_dom_create_element(dom, MF_TAG_DIV);
    mf_dom_set_size(dom, box, "100px", "40px");
    mf_dom_set_size(dom, card, "120px", "60px");
    mf_dom_append_child(dom, root, box);
    mf_dom_append_child(dom, root, card);

    /* Timed opacity transition */
    CHECK(mf_dom_set_transition(dom, box, "opacity", 0.4f, "ease-out"));
    CHECK(mf_dom_set_visibility(dom, box, true, 1.0f));
    mf_dom_update_and_layout(dom, 640.0f, 480.0f, 1.0f / 60.0f);

    CHECK(mf_dom_set_visibility(dom, box, true, 0.2f));
    bool animating = mf_dom_update_and_layout(dom, 640.0f, 480.0f, 0.1f);
    CHECK(animating);
    float mid_op = mf_dom_get_computed_style(dom, box)->opacity;
    CHECK(mid_op > 0.2f && mid_op < 1.0f);

    /* Analytical spring transition on transform */
    CHECK(mf_dom_spring_transition(dom, card, "transform", 28.0f, 0.9f));
    CHECK(mf_dom_set_transform(dom, card, "translateX(0px)"));
    mf_dom_update_and_layout(dom, 640.0f, 480.0f, 1.0f / 60.0f);

    CHECK(mf_dom_set_transform(dom, card, "translateX(80px) scale(1.1)"));
    CHECK(mf_dom_get_inline_style(dom, card)->transform.op_count == 2);
    CHECK(mf_dom_update_and_layout(dom, 640.0f, 480.0f, 1.0f / 60.0f));
    const MfCssStyle *card_mid = mf_dom_get_computed_style(dom, card);
    CHECK(card_mid != NULL && card_mid->transform.has_raw_matrix);
    CHECK(card_mid->transform.raw_matrix[12] > 0.0f && card_mid->transform.raw_matrix[12] < 80.0f);

    /* Step spring until settled (0% CPU idle!) */
    int settle_steps = 0;
    while (mf_dom_update_and_layout(dom, 640.0f, 480.0f, 1.0f / 60.0f) && settle_steps < 200) {
        settle_steps++;
    }
    CHECK(settle_steps > 0 && settle_steps < 200);
    CHECK(mf_dom_get_computed_style(dom, card)->transform.op_count == 2);

    /* Register & play named @keyframes animation */
    CHECK(mf_dom_register_keyframes(dom, "invalid", "not valid") == 0);
    uint32_t kf_id = mf_dom_register_keyframes(dom, "pulse", "from { opacity: 0.25; } to { opacity: 1.0; }");
    CHECK(kf_id != 0);
    CHECK(!mf_dom_play_animation(dom, card, "does-not-exist", 0.5f, 1.0f, false));
    CHECK(mf_dom_play_animation(dom, card, "pulse", 0.5f, 0.0f, true));
    CHECK(mf_dom_update_and_layout(dom, 640.0f, 480.0f, 0.125f));
    float kf_op = mf_dom_get_computed_style(dom, card)->opacity;
    CHECK(kf_op >= 0.24f && kf_op <= 1.0f);

    /* Stop animation */
    CHECK(mf_dom_stop_animation(dom, card));
    CHECK(mf_dom_get_inline_style(dom, card)->animation.keyframes_id == 0);

    /* Reduced motion snaps transitions immediately */
    mf_dom_set_reduced_motion(dom, true);
    CHECK(mf_css_animator_is_reduced_motion(mf_dom_get_animator(dom)));
    CHECK(mf_dom_set_visibility(dom, box, true, 0.9f));
    CHECK(!mf_dom_update_and_layout(dom, 640.0f, 480.0f, 1.0f / 60.0f));
    CHECK_NEAR(mf_dom_get_computed_style(dom, box)->opacity, 0.9f, 1e-3f);

    mf_dom_destroy(dom);
}

/* =========================================================================
 * 10. Unified CSS Vars, Theme Preset & OKLCH Seed Theme APIs
 * ========================================================================= */
static void test_vars_themes_and_oklch_seed(void) {
    MfDom *dom = mf_dom_create();
    MfCssStyleSheet *sheet = mf_dom_get_stylesheet(dom);

    /* mf_dom_set_var supports both "--name", bare "name", and var() fallback */
    CHECK(mf_dom_set_var(dom, "--custom-accent", "#22d3ee"));
    CHECK(mf_dom_set_var(dom, "custom-gap", "18px"));
    CHECK(mf_dom_set_var(dom, "--fallback-col", "var(--missing, #10b981)"));
    CHECK(!mf_dom_set_var(dom, "--cycle", "var(--cycle, var(--cycle, var(--cycle, var(--cycle))))"));
    CHECK(!mf_dom_set_var(dom, "", "#fff"));
    CHECK(!mf_dom_set_var(NULL, "--x", "10px"));

    MfCssColor col;
    MfCssLength len;
    CHECK(mf_css_sheet_get_var_color(sheet, "--custom-accent", &col));
    CHECK_NEAR(col.srgb.r, 34.0f / 255.0f, 0.02f);
    CHECK(mf_css_sheet_get_var_length(sheet, "--custom-gap", &len));
    CHECK_NEAR(len.value, 18.0f, 1e-3f);

    /* Apply Cyberpunk HUD dark preset -> verify all 14 --mf-* tokens & dark_mode */
    CHECK(mf_dom_apply_theme_preset(dom, MF_STYLE_CYBERPUNK_HUD));
    MfThemeSpec cyber = mf_style_preset(MF_STYLE_CYBERPUNK_HUD);
    static const char *color_vars[10] = {
        "--mf-bg", "--mf-surface", "--mf-surface-alt", "--mf-accent",
        "--mf-text", "--mf-text-muted", "--mf-border",
        "--mf-success", "--mf-warning", "--mf-danger"
    };
    for (int i = 0; i < 10; i++) {
        CHECK(mf_css_sheet_get_var_color(sheet, color_vars[i], &col));
    }
    CHECK(mf_css_sheet_get_var_color(sheet, "--mf-accent", &col));
    CHECK_NEAR(col.srgb.g, cyber.accent.g, 0.02f);
    CHECK(mf_css_sheet_get_var_length(sheet, "--mf-radius-sm", &len) && fabsf(len.value - cyber.radius_sm) <= 1e-3f);
    CHECK(mf_css_sheet_get_var_length(sheet, "--mf-radius-md", &len) && fabsf(len.value - cyber.radius_md) <= 1e-3f);
    CHECK(mf_css_sheet_get_var_length(sheet, "--mf-radius-lg", &len) && fabsf(len.value - cyber.radius_lg) <= 1e-3f);
    CHECK(mf_css_sheet_get_var_length(sheet, "--mf-border-width", &len) && fabsf(len.value - cyber.border_width) <= 1e-3f);

    /* Load CSS referencing injected --mf-* tokens + dark/light @media */
    const char *theme_css =
        ".panel { background: var(--mf-surface); border-radius: var(--mf-radius-md); color: var(--mf-text); }\n"
        "@media (prefers-color-scheme: dark)  { .mode { opacity: 0.9; } }\n"
        "@media (prefers-color-scheme: light) { .mode { opacity: 0.4; } }\n";
    mf_dom_load_css_cstr(dom, theme_css);
    uint32_t root = mf_dom_mount_html_cstr(dom, MF_DOM_INVALID, "<div id='p' class='panel mode'>Themed</div>");
    CHECK(root != MF_DOM_INVALID);
    mf_dom_update_and_layout(dom, 400.0f, 300.0f, 1.0f / 60.0f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, root)->opacity, 0.9f, 1e-3f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, root)->border_radius[0].value, cyber.radius_md, 1e-3f);

    /* Switch to Swiss Minimal light preset -> dark_mode flips false! */
    CHECK(mf_dom_apply_theme_preset(dom, MF_STYLE_SWISS_MINIMAL));
    mf_dom_update_and_layout(dom, 400.0f, 300.0f, 1.0f / 60.0f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, root)->opacity, 0.4f, 1e-3f);

    /* Apply custom theme spec */
    MfThemeSpec custom = mf_style_preset(MF_STYLE_TACTILE_HARDWARE);
    custom.radius_lg = 26.0f;
    CHECK(mf_dom_apply_theme_spec(dom, &custom));
    CHECK(mf_css_sheet_get_var_length(sheet, "--mf-radius-lg", &len));
    CHECK_NEAR(len.value, 26.0f, 1e-3f);
    CHECK(!mf_dom_apply_theme_spec(dom, NULL));

    /* Apply OKLCH seed -> populates --mf-tone-50..--mf-tone-950 monotonically */
    CHECK(mf_dom_apply_oklch_seed(dom, 215.0f, 0.22f, true, MF_STYLE_LIQUID_GLASS));
    static const char *tone_vars[11] = {
        "--mf-tone-50", "--mf-tone-100", "--mf-tone-200", "--mf-tone-300",
        "--mf-tone-400", "--mf-tone-500", "--mf-tone-600", "--mf-tone-700",
        "--mf-tone-800", "--mf-tone-900", "--mf-tone-950"
    };
    float prev_l = 2.0f;
    for (int i = 0; i < 11; i++) {
        CHECK(mf_css_sheet_get_var_color(sheet, tone_vars[i], &col));
        CHECK(col.oklch.l < prev_l);
        prev_l = col.oklch.l;
    }

    /* NaN/Inf resilience on OKLCH seed */
    CHECK(mf_dom_apply_oklch_seed(dom, NAN, INFINITY, false, (MfStylePresetId)99));
    CHECK(mf_css_sheet_get_var_color(sheet, "--mf-tone-500", &col));
    CHECK(isfinite(col.srgb.r) && isfinite(col.srgb.g) && isfinite(col.srgb.b));

    mf_dom_destroy(dom);
}

/* =========================================================================
 * 11. Reactive Signal-to-DOM Bindings & VoiceOver Accessibility Sync
 * ========================================================================= */
static void test_signal_bindings_and_a11y_sync(void) {
    MfDom *dom = mf_dom_create();
    MfSignalStore store;
    mf_signal_store_init(&store);

    const char *html =
        "<div id='root' style='display: grid; grid-template-columns: 1fr; gap: 8px; padding: 12px;'>\n"
        "  <h2 id='title'>Mixer</h2>\n"
        "  <p id='gain-lbl'>init</p>\n"
        "  <badge id='step-lbl'>0</badge>\n"
        "  <slider id='gain-sl' min='0' max='100' value='10' style='width: 240px;' />\n"
        "  <switch id='mute-sw' />\n"
        "  <input id='search' placeholder='Filter tracks' />\n"
        "  <button id='go-btn' aria-label='Apply Mix'>Apply</button>\n"
        "  <button id='hid-btn' style='display: none;'>Hidden</button>\n"
        "  <mf-modal id='dlg'><p>Dialog Body</p></mf-modal>\n"
        "</div>\n";
    uint32_t root = mf_dom_mount_html_cstr(dom, MF_DOM_INVALID, html);
    CHECK(root != MF_DOM_INVALID);

    uint32_t gain_lbl = mf_dom_get_by_id(dom, "gain-lbl");
    uint32_t step_lbl = mf_dom_get_by_id(dom, "step-lbl");
    uint32_t gain_sl  = mf_dom_get_by_id(dom, "gain-sl");
    uint32_t mute_sw  = mf_dom_get_by_id(dom, "mute-sw");
    uint32_t search   = mf_dom_get_by_id(dom, "search");
    uint32_t go_btn   = mf_dom_get_by_id(dom, "go-btn");
    uint32_t hid_btn  = mf_dom_get_by_id(dom, "hid-btn");
    uint32_t dlg      = mf_dom_get_by_id(dom, "dlg");

    MfSignalId s_gain = mf_signal_create_f32(&store, 42.5f);
    MfSignalId s_step = mf_signal_create_i64(&store, 7);
    MfSignalId s_mute = mf_signal_create_bool(&store, true);

    CHECK(mf_dom_bind_signal_text(dom, gain_lbl, &store, s_gain, "Gain: ", " dB"));
    CHECK(mf_dom_bind_signal_text(dom, step_lbl, &store, s_step, "#", ""));
    CHECK(mf_dom_bind_signal_value(dom, gain_sl, &store, s_gain));
    CHECK(mf_dom_bind_signal_checked(dom, mute_sw, &store, s_mute));

    /* First sync pushes initial signal values into all 4 bound nodes */
    CHECK(mf_dom_sync_signals(dom) == 4);
    size_t len = 0;
    CHECK(strcmp(mf_dom_get_text(dom, gain_lbl, &len), "Gain: 42.5 dB") == 0);
    CHECK(strcmp(mf_dom_get_text(dom, step_lbl, &len), "#7") == 0);
    CHECK_NEAR(mf_dom_get_value_f32(dom, gain_sl), 42.5f, 1e-4f);
    CHECK(mf_dom_is_checked(dom, mute_sw));

    /* Second sync with NO mutations returns 0 and does not dirty DOM */
    mf_dom_update_and_layout(dom, 640.0f, 480.0f, 1.0f / 60.0f);
    CHECK(mf_dom_sync_signals(dom) == 0);
    CHECK(!mf_dom_update_and_layout(dom, 640.0f, 480.0f, 1.0f / 60.0f));

    /* Mutate f32 signal -> only gain_lbl and gain_sl update (count == 2) */
    CHECK(mf_signal_set_f32(&store, s_gain, 100.0f));
    CHECK(mf_dom_sync_signals(dom) == 2);
    CHECK(strcmp(mf_dom_get_text(dom, gain_lbl, &len), "Gain: 100 dB") == 0);
    CHECK_NEAR(mf_dom_get_value_f32(dom, gain_sl), 100.0f, 1e-4f);

    /* Unbind gain_lbl -> further mutations only update gain_sl */
    mf_dom_unbind_signals(dom, gain_lbl);
    CHECK(mf_signal_set_f32(&store, s_gain, 55.25f));
    CHECK(mf_dom_sync_signals(dom) == 1);
    CHECK(strcmp(mf_dom_get_text(dom, gain_lbl, &len), "Gain: 100 dB") == 0);
    CHECK_NEAR(mf_dom_get_value_f32(dom, gain_sl), 55.25f, 1e-4f);

    /* VoiceOver A11y sync */
    mf_dom_set_value_cstr(dom, search, "synth");
    mf_dom_focus(dom, go_btn);
    mf_dom_update_and_layout(dom, 640.0f, 480.0f, 1.0f / 60.0f);

    MfA11yTree tree;
    mf_a11y_init(&tree);
    uint32_t synced = mf_dom_sync_a11y(dom, &tree);
    CHECK(synced >= 8 && synced == tree.count);
    CHECK(tree.focused_id == (uint64_t)go_btn + 1);

    /* Hidden display:none button must NOT appear in a11y tree */
    CHECK(mf_a11y_find_by_id(&tree, (uint64_t)hid_btn + 1) < 0);

    /* Verify roles, boxes, labels, values, and states */
    int idx_btn = mf_a11y_find_by_id(&tree, (uint64_t)go_btn + 1);
    CHECK(idx_btn >= 0);
    const MfA11yNode *n_btn = mf_a11y_get_node(&tree, idx_btn);
    CHECK(n_btn->role == MF_A11Y_BUTTON && n_btn->focusable && !n_btn->disabled);
    CHECK(strcmp(n_btn->label, "Apply Mix") == 0);
    MfRect btn_box = mf_dom_get_layout(dom, go_btn).border_box;
    CHECK_NEAR(n_btn->x, btn_box.x, 1e-3f);
    CHECK_NEAR(n_btn->w, btn_box.w, 1e-3f);

    int idx_sl = mf_a11y_find_by_id(&tree, (uint64_t)gain_sl + 1);
    CHECK(idx_sl >= 0);
    const MfA11yNode *n_sl = mf_a11y_get_node(&tree, idx_sl);
    CHECK(n_sl->role == MF_A11Y_SLIDER && n_sl->focusable);
    CHECK_NEAR(n_sl->numeric_value, 55.25f, 1e-3f);
    CHECK_NEAR(n_sl->max_value, 100.0f, 1e-3f);
    CHECK(strcmp(n_sl->value_text, "55.25") == 0);

    int idx_sw = mf_a11y_find_by_id(&tree, (uint64_t)mute_sw + 1);
    CHECK(idx_sw >= 0);
    const MfA11yNode *n_sw = mf_a11y_get_node(&tree, idx_sw);
    CHECK(n_sw->role == MF_A11Y_TOGGLE && n_sw->checked);
    CHECK(strcmp(n_sw->value_text, "on") == 0);

    int idx_inp = mf_a11y_find_by_id(&tree, (uint64_t)search + 1);
    CHECK(idx_inp >= 0);
    const MfA11yNode *n_inp = mf_a11y_get_node(&tree, idx_inp);
    CHECK(n_inp->role == MF_A11Y_TEXT_FIELD);
    CHECK(strcmp(n_inp->label, "Filter tracks") == 0);
    CHECK(strcmp(n_inp->value_text, "synth") == 0);

    int idx_dlg = mf_a11y_find_by_id(&tree, (uint64_t)dlg + 1);
    CHECK(idx_dlg >= 0);
    CHECK(mf_a11y_get_node(&tree, idx_dlg)->role == MF_A11Y_DIALOG);

    /* NULL guards */
    CHECK(mf_dom_sync_a11y(NULL, &tree) == 0);
    CHECK(mf_dom_sync_a11y(dom, NULL) == 0);

    mf_dom_destroy(dom);

    MfMemBudgetStats ms = mf_mem_budget_stats(NULL);
    CHECK(ms.live_objects == 0 && ms.current_bytes == 0);
}

/* =========================================================================
 * 12. Synthetic Bubbling Event Emission (mf_dom_emit)
 * ========================================================================= */
typedef struct {
    uint32_t order[8];
    uint32_t count;
    uint32_t last_kind;
    uint32_t last_target;
    float    last_x;
    float    last_y;
    float    last_val;
    bool     last_checked;
    uint32_t stop_at_id;
} EmitCapture;

static void on_emit_capture(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)dom;
    EmitCapture *cap = (EmitCapture *)ud;
    if (cap->count < 8) cap->order[cap->count] = e->current_target_id;
    cap->count++;
    cap->last_kind    = e->kind;
    cap->last_target  = e->target_id;
    cap->last_x       = e->x;
    cap->last_y       = e->y;
    cap->last_val     = e->value_f32;
    cap->last_checked = e->checked;
    if (cap->stop_at_id != MF_DOM_INVALID && e->current_target_id == cap->stop_at_id) {
        e->stop_propagation = true;
    }
}

static void test_synthetic_emit_bubbling(void) {
    MfDom *dom = mf_dom_create();
    CHECK(dom != NULL);
    const char *html =
        "<div id='gp'><section id='par'><mf-color-wheel id='cw' /><span id='quiet'>Q</span></section></div>";
    uint32_t gp    = mf_dom_mount_html_cstr(dom, MF_DOM_INVALID, html);
    uint32_t par   = mf_dom_get_by_id(dom, "par");
    uint32_t cw    = mf_dom_get_by_id(dom, "cw");
    uint32_t quiet = mf_dom_get_by_id(dom, "quiet");
    CHECK(gp != MF_DOM_INVALID && par != MF_DOM_INVALID && cw != MF_DOM_INVALID && quiet != MF_DOM_INVALID);

    EmitCapture cap;
    memset(&cap, 0, sizeof(cap));
    cap.stop_at_id = MF_DOM_INVALID;
    CHECK(mf_dom_on(dom, cw,  MF_EVT_INPUT, on_emit_capture, &cap));
    CHECK(mf_dom_on(dom, par, MF_EVT_INPUT, on_emit_capture, &cap));
    CHECK(mf_dom_on(dom, gp,  MF_EVT_INPUT, on_emit_capture, &cap));

    /* Bubbles cw -> par -> gp with exact payload */
    CHECK(mf_dom_emit(dom, cw, MF_EVT_INPUT, 123.5f, 45.25f, 215.0f, true));
    CHECK(cap.count == 3);
    CHECK(cap.order[0] == cw && cap.order[1] == par && cap.order[2] == gp);
    CHECK(cap.last_kind == MF_EVT_INPUT);
    CHECK(cap.last_target == cw);
    CHECK_NEAR(cap.last_x, 123.5f, 1e-4f);
    CHECK_NEAR(cap.last_y, 45.25f, 1e-4f);
    CHECK_NEAR(cap.last_val, 215.0f, 1e-4f);
    CHECK(cap.last_checked == true);

    /* stop_propagation on parent halts bubbling before gp */
    memset(&cap, 0, sizeof(cap));
    cap.stop_at_id = par;
    CHECK(mf_dom_emit(dom, cw, MF_EVT_INPUT, 10.0f, 20.0f, 0.72f, false));
    CHECK(cap.count == 2);
    CHECK(cap.order[0] == cw && cap.order[1] == par);
    CHECK_NEAR(cap.last_val, 0.72f, 1e-4f);
    CHECK(cap.last_checked == false);

    /* NaN/Inf floats sanitize cleanly to 0.0f */
    memset(&cap, 0, sizeof(cap));
    cap.stop_at_id = cw;
    CHECK(mf_dom_emit(dom, cw, MF_EVT_INPUT, NAN, INFINITY, -INFINITY, false));
    CHECK(cap.count == 1);
    CHECK(isfinite(cap.last_x) && cap.last_x == 0.0f);
    CHECK(isfinite(cap.last_y) && cap.last_y == 0.0f);
    CHECK(isfinite(cap.last_val) && cap.last_val == 0.0f);

    /* Valid live node with no listener for event kind still returns true */
    CHECK(mf_dom_emit(dom, quiet, MF_EVT_CHANGE, 1.0f, 2.0f, 3.0f, false));

    /* Guardrails: NULL dom, invalid/out-of-range/dead node, invalid event kind */
    memset(&cap, 0, sizeof(cap));
    cap.stop_at_id = MF_DOM_INVALID;
    CHECK(!mf_dom_emit(NULL, cw, MF_EVT_INPUT, 0.0f, 0.0f, 0.0f, false));
    CHECK(!mf_dom_emit(dom, MF_DOM_INVALID, MF_EVT_INPUT, 0.0f, 0.0f, 0.0f, false));
    CHECK(!mf_dom_emit(dom, MF_DOM_MAX_NODES + 5u, MF_EVT_INPUT, 0.0f, 0.0f, 0.0f, false));
    CHECK(!mf_dom_emit(dom, cw, (MfDomEventKind)99u, 0.0f, 0.0f, 0.0f, false));
    CHECK(mf_dom_remove_node(dom, cw));
    CHECK(!mf_dom_emit(dom, cw, MF_EVT_INPUT, 0.0f, 0.0f, 0.0f, false));
    CHECK(cap.count == 0);

    mf_dom_destroy(dom);

    MfMemBudgetStats ms = mf_mem_budget_stats(NULL);
    CHECK(ms.live_objects == 0 && ms.current_bytes == 0);
}

/* =========================================================================
 * 13. Web-Parity CSS Selectors (Combinators, Structural, :not, [attr])
 *     & Accurate Combinator Hover Invalidation
 * ========================================================================= */
static void test_web_selectors_and_combinators(void) {
    MfDom *dom = mf_dom_create();
    CHECK(dom != NULL);

    const char *html =
        "<style>\n"
        "  .app { display: grid; grid-template-columns: 1fr; gap: 8px; padding: 12px; }\n"
        "  /* Combinators + specificity */\n"
        "  h3 { opacity: 0.40; }\n"
        "  .card > h3 { opacity: 0.90; padding-left: 18px; }\n"
        "  .sidebar .nav-tab { opacity: 0.50; }\n"
        "  .sidebar .nav-tab.active { opacity: 0.95; }\n"
        "  nav > button { opacity: 0.60; }\n"
        "  nav > button:hover { opacity: 0.99; }\n"
        "  .hover-card:hover > .title { padding-right: 30px; }\n"
        "  /* Structural pseudo-classes */\n"
        "  ul > li { padding-left: 4px; }\n"
        "  ul > li:nth-child(odd) { padding-top: 10px; }\n"
        "  ul > li:nth-child(even) { padding-top: 20px; }\n"
        "  ul > li:first-child { padding-left: 11px; }\n"
        "  ul > li:last-child { padding-left: 44px; }\n"
        "  ul > li:nth-child(3) { padding-right: 33px; }\n"
        "  .empty-box:empty { padding-bottom: 25px; }\n"
        "  /* :not() pseudo-class */\n"
        "  .chip:not(.muted) { padding-left: 16px; }\n"
        "  .not-tag > *:not(span) { padding-right: 19px; }\n"
        "  .act-btn:not([disabled]) { padding-top: 15px; }\n"
        "  /* Attribute selectors */\n"
        "  button[disabled] { padding-bottom: 17px; }\n"
        "  checkbox[checked] { padding-top: 9px; }\n"
        "  mf-modal[open] { opacity: 0.88; }\n"
        "  div[data-x=\"y\"] { padding-left: 27px; }\n"
        "</style>\n"
        "<div id='app' class='app'>\n"
        "  <div id='card' class='card'>\n"
        "    <h3 id='direct-h3'>Direct Child</h3>\n"
        "    <div id='nested'><h3 id='deep-h3'>Nested Descendant</h3></div>\n"
        "  </div>\n"
        "  <aside class='sidebar'>\n"
        "    <div><button id='tab-a' class='nav-tab active'>Active Tab</button></div>\n"
        "    <div><button id='tab-b' class='nav-tab'>Idle Tab</button></div>\n"
        "  </aside>\n"
        "  <nav id='nav'><button id='nav-btn'>Nav Action</button></nav>\n"
        "  <div id='plain-wrap'><button id='plain-btn'>Plain Action</button></div>\n"
        "  <div id='hcard' class='hover-card' style='height: 40px;'><p id='htitle' class='title'>Card Title</p></div>\n"
        "  <ul id='list'>\n"
        "    <li id='li1'>One</li>\n"
        "    <li id='li2'>Two</li>\n"
        "    <li id='li3'>Three</li>\n"
        "    <li id='li4'>Four</li>\n"
        "  </ul>\n"
        "  <div id='eb1' class='empty-box'></div>\n"
        "  <div id='eb2' class='empty-box'>Has text</div>\n"
        "  <div id='eb3' class='empty-box'><span></span></div>\n"
        "  <div id='chips'>\n"
        "    <badge id='c1' class='chip'>Live</badge>\n"
        "    <badge id='c2' class='chip muted'>Muted</badge>\n"
        "  </div>\n"
        "  <div class='not-tag'>\n"
        "    <p id='nt-p'>Para</p>\n"
        "    <span id='nt-s'>Span</span>\n"
        "  </div>\n"
        "  <button id='btn-en' class='act-btn'>Enabled</button>\n"
        "  <button id='btn-dis' class='act-btn' disabled>Disabled</button>\n"
        "  <checkbox id='chk-on' checked />\n"
        "  <checkbox id='chk-off' />\n"
        "  <mf-modal id='mod' open>Modal</mf-modal>\n"
        "  <div id='attr-y' data-x='y'>Y</div>\n"
        "  <div id='attr-z' data-x='z'>Z</div>\n"
        "</div>\n";

    uint32_t root = mf_dom_mount_html_cstr(dom, MF_DOM_INVALID, html);
    CHECK(root != MF_DOM_INVALID);
    mf_dom_update_and_layout(dom, 800.0f, 1200.0f, 1.0f / 60.0f);

    /* Direct child `.card > h3` matches direct-h3, NOT deep-h3 */
    uint32_t direct_h3 = mf_dom_get_by_id(dom, "direct-h3");
    uint32_t deep_h3   = mf_dom_get_by_id(dom, "deep-h3");
    CHECK_NEAR(mf_dom_get_computed_style(dom, direct_h3)->opacity, 0.90f, 1e-3f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, direct_h3)->padding[3].value, 18.0f, 1e-3f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, deep_h3)->opacity, 0.40f, 1e-3f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, deep_h3)->padding[3].value, 0.0f, 1e-3f);

    /* Descendant `.sidebar .nav-tab.active` beats `.sidebar .nav-tab` */
    uint32_t tab_a = mf_dom_get_by_id(dom, "tab-a");
    uint32_t tab_b = mf_dom_get_by_id(dom, "tab-b");
    CHECK_NEAR(mf_dom_get_computed_style(dom, tab_a)->opacity, 0.95f, 1e-3f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, tab_b)->opacity, 0.50f, 1e-3f);

    /* Structural pseudo-classes: :first-child, :last-child, :nth-child(odd/even/N), :empty */
    uint32_t li1 = mf_dom_get_by_id(dom, "li1");
    uint32_t li2 = mf_dom_get_by_id(dom, "li2");
    uint32_t li3 = mf_dom_get_by_id(dom, "li3");
    uint32_t li4 = mf_dom_get_by_id(dom, "li4");
    CHECK_NEAR(mf_dom_get_computed_style(dom, li1)->padding[3].value, 11.0f, 1e-3f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, li1)->padding[0].value, 10.0f, 1e-3f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, li2)->padding[3].value, 4.0f, 1e-3f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, li2)->padding[0].value, 20.0f, 1e-3f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, li3)->padding[0].value, 10.0f, 1e-3f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, li3)->padding[1].value, 33.0f, 1e-3f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, li4)->padding[3].value, 44.0f, 1e-3f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, li4)->padding[0].value, 20.0f, 1e-3f);

    uint32_t eb1 = mf_dom_get_by_id(dom, "eb1");
    uint32_t eb2 = mf_dom_get_by_id(dom, "eb2");
    uint32_t eb3 = mf_dom_get_by_id(dom, "eb3");
    CHECK_NEAR(mf_dom_get_computed_style(dom, eb1)->padding[2].value, 25.0f, 1e-3f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, eb2)->padding[2].value, 0.0f, 1e-3f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, eb3)->padding[2].value, 0.0f, 1e-3f);

    /* :not(.cls), :not(tag), :not([attr]) */
    uint32_t c1 = mf_dom_get_by_id(dom, "c1");
    uint32_t c2 = mf_dom_get_by_id(dom, "c2");
    CHECK_NEAR(mf_dom_get_computed_style(dom, c1)->padding[3].value, 16.0f, 1e-3f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, c2)->padding[3].value, 10.0f, 1e-3f); /* UA badge default 10px */

    uint32_t nt_p = mf_dom_get_by_id(dom, "nt-p");
    uint32_t nt_s = mf_dom_get_by_id(dom, "nt-s");
    CHECK_NEAR(mf_dom_get_computed_style(dom, nt_p)->padding[1].value, 19.0f, 1e-3f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, nt_s)->padding[1].value, 0.0f, 1e-3f);

    uint32_t btn_en  = mf_dom_get_by_id(dom, "btn-en");
    uint32_t btn_dis = mf_dom_get_by_id(dom, "btn-dis");
    CHECK_NEAR(mf_dom_get_computed_style(dom, btn_en)->padding[0].value, 15.0f, 1e-3f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, btn_dis)->padding[0].value, 9.0f, 1e-3f); /* UA button default 9px */
    CHECK_NEAR(mf_dom_get_computed_style(dom, btn_dis)->padding[2].value, 17.0f, 1e-3f);

    /* [checked], [open], [data-x="y"] + dynamic attribute mutation triggers dirty re-style! */
    uint32_t chk_on  = mf_dom_get_by_id(dom, "chk-on");
    uint32_t chk_off = mf_dom_get_by_id(dom, "chk-off");
    CHECK_NEAR(mf_dom_get_computed_style(dom, chk_on)->padding[0].value, 9.0f, 1e-3f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, chk_off)->padding[0].value, 0.0f, 1e-3f);

    uint32_t mod    = mf_dom_get_by_id(dom, "mod");
    uint32_t attr_y = mf_dom_get_by_id(dom, "attr-y");
    uint32_t attr_z = mf_dom_get_by_id(dom, "attr-z");
    CHECK_NEAR(mf_dom_get_computed_style(dom, mod)->opacity, 0.88f, 1e-3f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, attr_y)->padding[3].value, 27.0f, 1e-3f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, attr_z)->padding[3].value, 0.0f, 1e-3f);

    /* Remove `open` & set `data-x="y"` dynamically -> styles update cleanly */
    CHECK(mf_dom_remove_attr(dom, mod, "open"));
    CHECK(mf_dom_set_attr(dom, attr_z, "data-x", "y"));
    mf_dom_update_and_layout(dom, 800.0f, 1200.0f, 1.0f / 60.0f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, mod)->opacity, 1.0f, 1e-3f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, attr_z)->padding[3].value, 27.0f, 1e-3f);

    /* Hover combinator accuracy (`nav > button:hover` & `.hover-card:hover > .title`) */
    uint32_t plain_btn = mf_dom_get_by_id(dom, "plain-btn");
    uint32_t nav_btn   = mf_dom_get_by_id(dom, "nav-btn");
    uint32_t htitle    = mf_dom_get_by_id(dom, "htitle");
    MfRect pbox = mf_dom_get_layout(dom, plain_btn).border_box;
    MfRect nbox = mf_dom_get_layout(dom, nav_btn).border_box;
    MfRect tbox = mf_dom_get_layout(dom, htitle).border_box;

    /* Plain button is NOT inside <nav> -> hovering it does NOT trigger dirty */
    CHECK(!mf_dom_dispatch_mouse_move(dom, pbox.x + 8.0f, pbox.y + 8.0f));
    /* Nav button IS inside <nav> -> hovering it DOES trigger dirty and updates opacity to 0.99 */
    CHECK(mf_dom_dispatch_mouse_move(dom, nbox.x + 8.0f, nbox.y + 8.0f));
    mf_dom_update_and_layout(dom, 800.0f, 1200.0f, 1.0f / 60.0f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, nav_btn)->opacity, 0.99f, 1e-3f);
    /* Ancestor hover rule `.hover-card:hover > .title` triggers dirty when hovering child `.title` */
    CHECK(mf_dom_dispatch_mouse_move(dom, tbox.x + 8.0f, tbox.y + 8.0f));
    mf_dom_update_and_layout(dom, 800.0f, 1200.0f, 1.0f / 60.0f);
    CHECK_NEAR(mf_dom_get_computed_style(dom, htitle)->padding[1].value, 30.0f, 1e-3f);

    /* query_selector / query_selector_all with combinators, attributes, structural pseudos & :not() */
    uint32_t out[8];
    CHECK(mf_dom_query_selector(dom, ".card > h3") == direct_h3);
    CHECK(mf_dom_query_selector_all(dom, ".card h3", out, 8) == 2);
    CHECK(out[0] == direct_h3 && out[1] == deep_h3);
    CHECK(mf_dom_query_selector(dom, ".sidebar .nav-tab.active") == tab_a);
    CHECK(mf_dom_query_selector(dom, "button[disabled]") == btn_dis);
    CHECK(mf_dom_query_selector_all(dom, "div[data-x=\"y\"]", out, 8) == 2);
    CHECK(mf_dom_query_selector_all(dom, "ul > li:nth-child(even)", out, 8) == 2);
    CHECK(out[0] == li2 && out[1] == li4);
    CHECK(mf_dom_query_selector(dom, ".empty-box:empty") == eb1);
    CHECK(mf_dom_query_selector(dom, ".chip:not(.muted)") == c1);

    /* mf_dom_matches & mf_dom_closest */
    CHECK(mf_dom_matches(dom, direct_h3, ".card > h3"));
    CHECK(!mf_dom_matches(dom, deep_h3, ".card > h3"));
    CHECK(mf_dom_matches(dom, deep_h3, ".card h3"));
    CHECK(mf_dom_matches(dom, li3, "ul > li:nth-child(3)"));
    CHECK(mf_dom_matches(dom, btn_dis, "button[disabled]"));
    CHECK(!mf_dom_matches(dom, btn_en, "button[disabled]"));
    CHECK(!mf_dom_matches(NULL, direct_h3, "h3"));
    CHECK(!mf_dom_matches(dom, MF_DOM_INVALID, "h3"));

    CHECK(mf_dom_closest(dom, deep_h3, "h3") == deep_h3);
    CHECK(mf_dom_closest(dom, deep_h3, ".card") == mf_dom_get_by_id(dom, "card"));
    CHECK(mf_dom_closest(dom, tab_a, "aside.sidebar") != MF_DOM_INVALID);
    CHECK(mf_dom_closest(dom, tab_a, ".card") == MF_DOM_INVALID);
    CHECK(mf_dom_closest(NULL, deep_h3, ".card") == MF_DOM_INVALID);

    mf_dom_destroy(dom);

    MfMemBudgetStats ms = mf_mem_budget_stats(NULL);
    CHECK(ms.live_objects == 0 && ms.current_bytes == 0);
}

/* =========================================================================
 * 14. Ergonomic DOM Mutation & Scroll APIs
 *     (clear_children, set_inner_html, clone_node, scroll_into_view)
 * ========================================================================= */
static void test_dom_mutations_clone_and_scroll_into_view(void) {
    MfDom *dom = mf_dom_create();
    CHECK(dom != NULL);
    MfSignalStore store;
    mf_signal_store_init(&store);
    MfSignalId sig = mf_signal_create_i64(&store, 42);

    const char *html =
        "<div id='root' style='display: grid; grid-template-columns: 1fr; gap: 8px; padding: 10px;'>\n"
        "  <div id='host'>Old host text\n"
        "    <div id='ch1'><mf-canvas id='nested-cv'></mf-canvas></div>\n"
        "    <p id='ch2'>Bound</p>\n"
        "  </div>\n"
        "  <div id='tpl' class='card featured' data-kind='item' style='padding-left: 14px;'>\n"
        "    <span id='tpl-lbl' class='lbl'>Template</span>\n"
        "    <slider id='tpl-sl' min='10' max='90' step='5' value='55' />\n"
        "    <checkbox id='tpl-chk' checked disabled />\n"
        "    <input id='tpl-inp' placeholder='Enter...' value='abc' />\n"
        "  </div>\n"
        "  <scroll id='scroller' style='width: 240px; height: 100px; overflow-x: auto; overflow-y: auto;'>\n"
        "    <div id='row0' style='width: 400px; height: 40px;'>R0</div>\n"
        "    <div id='row1' style='width: 400px; height: 40px;'>R1</div>\n"
        "    <div id='row2' style='width: 400px; height: 40px;'>R2</div>\n"
        "    <div id='row3' style='width: 400px; height: 40px;'>R3</div>\n"
        "    <div id='row4' style='width: 400px; height: 40px;'>R4</div>\n"
        "    <div id='row5' style='width: 400px; height: 40px;'>R5</div>\n"
        "  </scroll>\n"
        "</div>\n";

    uint32_t root = mf_dom_mount_html_cstr(dom, MF_DOM_INVALID, html);
    CHECK(root != MF_DOM_INVALID);

    /* 14A. mf_dom_clear_children fires nested attachment dtors & unbinds signals cleanly */
    uint32_t host = mf_dom_get_by_id(dom, "host");
    uint32_t nested_cv = mf_dom_get_by_id(dom, "nested-cv");
    uint32_t ch2 = mf_dom_get_by_id(dom, "ch2");
    int dtor_hits = 0;
    CHECK(mf_dom_set_node_data(dom, nested_cv, 77, make_attachment(77, &dtor_hits), test_attach_dtor));
    CHECK(mf_dom_bind_signal_text(dom, ch2, &store, sig, "S=", ""));
    CHECK(mf_dom_sync_signals(dom) == 1);

    CHECK(mf_dom_clear_children(dom, host));
    CHECK(dtor_hits == 1);
    CHECK(mf_dom_first_child(dom, host) == MF_DOM_INVALID);
    CHECK(mf_signal_set_i64(&store, sig, 99));
    CHECK(mf_dom_sync_signals(dom) == 0); /* unbound cleanly when child was cleared! */
    CHECK(!mf_dom_clear_children(NULL, host));
    CHECK(!mf_dom_clear_children(dom, MF_DOM_INVALID));

    /* 14B. mf_dom_set_inner_html_cstr replaces old text & children */
    uint32_t first_new = mf_dom_set_inner_html_cstr(dom, host, "<p id='nh1'>Alpha</p><p id='nh2'>Beta</p>");
    CHECK(first_new != MF_DOM_INVALID);
    CHECK(first_new == mf_dom_get_by_id(dom, "nh1"));
    CHECK(mf_dom_first_child(dom, host) == first_new);
    size_t hlen = 0;
    CHECK(strlen(mf_dom_get_text(dom, host, &hlen)) == 0 && hlen == 0);
    /* Replacing again frees previous children and mounts new subtree */
    uint32_t replaced = mf_dom_set_inner_html_cstr(dom, host, "<span id='nh3'>Gamma</span>");
    CHECK(replaced != MF_DOM_INVALID && replaced == mf_dom_get_by_id(dom, "nh3"));
    CHECK(mf_dom_get_by_id(dom, "nh1") == MF_DOM_INVALID);
    /* Empty HTML clears cleanly and returns MF_DOM_INVALID */
    CHECK(mf_dom_set_inner_html_cstr(dom, host, "") == MF_DOM_INVALID);
    CHECK(mf_dom_first_child(dom, host) == MF_DOM_INVALID);
    CHECK(mf_dom_set_inner_html_cstr(NULL, host, "<p>X</p>") == MF_DOM_INVALID);

    /* 14C. mf_dom_clone_node (shallow & deep): copies state/attrs/style, omits id & attachments */
    uint32_t tpl = mf_dom_get_by_id(dom, "tpl");
    int tpl_dtor = 0;
    CHECK(mf_dom_set_node_data(dom, tpl, 88, make_attachment(88, &tpl_dtor), test_attach_dtor));

    uint32_t shallow = mf_dom_clone_node(dom, tpl, false);
    CHECK(shallow != MF_DOM_INVALID && shallow != tpl);
    CHECK(mf_dom_first_child(dom, shallow) == MF_DOM_INVALID);
    CHECK(mf_dom_has_class(dom, shallow, "card") && mf_dom_has_class(dom, shallow, "featured"));
    CHECK(strcmp(mf_dom_get_attr(dom, shallow, "data-kind"), "item") == 0);
    CHECK(mf_dom_get_inline_style(dom, shallow) != NULL);
    CHECK_NEAR(mf_dom_get_inline_style(dom, shallow)->padding[3].value, 14.0f, 1e-3f);
    CHECK(strlen(mf_dom_get_id(dom, shallow)) == 0);
    CHECK(mf_dom_get_by_id(dom, "tpl") == tpl);
    CHECK(mf_dom_get_node_data(dom, shallow, 0) == NULL); /* no duplicate attachment! */
    CHECK(mf_dom_remove_node(dom, shallow));
    CHECK(tpl_dtor == 0); /* removing clone must NOT invoke original's dtor */

    uint32_t deep = mf_dom_clone_node(dom, tpl, true);
    CHECK(deep != MF_DOM_INVALID && deep != tpl);
    CHECK(mf_dom_append_child(dom, host, deep));
    uint32_t d_lbl = mf_dom_first_child(dom, deep);
    uint32_t d_sl  = mf_dom_next_sibling(dom, d_lbl);
    uint32_t d_chk = mf_dom_next_sibling(dom, d_sl);
    uint32_t d_inp = mf_dom_next_sibling(dom, d_chk);
    CHECK(d_lbl != MF_DOM_INVALID && d_sl != MF_DOM_INVALID && d_chk != MF_DOM_INVALID && d_inp != MF_DOM_INVALID);
    CHECK(mf_dom_get_tag(dom, d_lbl) == MF_TAG_SPAN);
    CHECK(strcmp(mf_dom_get_text(dom, d_lbl, &hlen), "Template") == 0);
    CHECK_NEAR(mf_dom_get_value_f32(dom, d_sl), 55.0f, 1e-3f);
    float rmin = 0, rmax = 0, rstep = 0;
    CHECK(mf_dom_get_range(dom, d_sl, &rmin, &rmax, &rstep));
    CHECK_NEAR(rmin, 10.0f, 1e-3f); CHECK_NEAR(rmax, 90.0f, 1e-3f); CHECK_NEAR(rstep, 5.0f, 1e-3f);
    CHECK(mf_dom_is_checked(dom, d_chk) && mf_dom_is_disabled(dom, d_chk));
    CHECK(strcmp(mf_dom_get_placeholder(dom, d_inp), "Enter...") == 0);
    CHECK(strcmp(mf_dom_get_value_str(dom, d_inp, &hlen), "abc") == 0);
    CHECK(mf_dom_clone_node(NULL, tpl, true) == MF_DOM_INVALID);
    CHECK(mf_dom_clone_node(dom, MF_DOM_INVALID, true) == MF_DOM_INVALID);

    /* 14D. mf_dom_scroll_into_view: scrolls down, up, no-ops when visible */
    mf_dom_update_and_layout(dom, 640.0f, 600.0f, 1.0f / 60.0f);
    uint32_t scroller = mf_dom_get_by_id(dom, "scroller");
    uint32_t row0 = mf_dom_get_by_id(dom, "row0");
    uint32_t row5 = mf_dom_get_by_id(dom, "row5");

    /* Row 5 is at y=[200..240] inside 100px scroll container -> scroll_y becomes ~140 */
    CHECK(mf_dom_scroll_into_view(dom, row5));
    float sx = 0, sy = 0;
    mf_dom_get_scroll(dom, scroller, &sx, &sy);
    CHECK_NEAR(sy, 140.0f, 2.0f);

    /* Re-layout -> Row 5 is now cleanly visible inside scroller's content_box! */
    mf_dom_update_and_layout(dom, 640.0f, 600.0f, 1.0f / 60.0f);
    MfRect sc_cbox = mf_dom_get_layout(dom, scroller).content_box;
    MfRect r5_box  = mf_dom_get_layout(dom, row5).border_box;
    CHECK(r5_box.y >= sc_cbox.y - 1.0f);
    CHECK(r5_box.y + r5_box.h <= sc_cbox.y + sc_cbox.h + 1.0f);

    /* Already visible -> calling scroll_into_view again does NOT jump scroll_y or dirty DOM */
    CHECK(mf_dom_scroll_into_view(dom, row5));
    CHECK(!mf_dom_update_and_layout(dom, 640.0f, 600.0f, 1.0f / 60.0f));

    /* Scroll back up to Row 0 -> scroll_y returns to 0 */
    CHECK(mf_dom_scroll_into_view(dom, row0));
    mf_dom_get_scroll(dom, scroller, &sx, &sy);
    CHECK_NEAR(sy, 0.0f, 1.0f);

    /* Node without scrollable ancestor returns false */
    CHECK(!mf_dom_scroll_into_view(dom, tpl));
    CHECK(!mf_dom_scroll_into_view(NULL, row0));
    CHECK(!mf_dom_scroll_into_view(dom, MF_DOM_INVALID));

    mf_dom_destroy(dom);
    CHECK(tpl_dtor == 1);

    MfMemBudgetStats ms = mf_mem_budget_stats(NULL);
    CHECK(ms.live_objects == 0 && ms.current_bytes == 0);
}

int main(void) {
    printf("[test_dom] Running Zero-GC HTML/CSS DOM, Auto-Wrapping & W3C Event Runtime suite...\n");
    test_css_parser();
    test_html_dom_wrapping_and_reflow();
    test_events_and_controls();
    test_benchmark_and_leaks();
    test_memory_and_dom_regressions();
    test_native_mf_tags_and_budget();
    test_node_attachments();
    test_layout_builders();
    test_animations_springs_keyframes();
    test_vars_themes_and_oklch_seed();
    test_signal_bindings_and_a11y_sync();
    test_synthetic_emit_bubbling();
    test_web_selectors_and_combinators();
    test_dom_mutations_clone_and_scroll_into_view();
    printf("[test_dom] Passed %d checks, %d failed.\n", g_pass, g_fail);
    return (g_fail == 0) ? 0 : 1;
}
