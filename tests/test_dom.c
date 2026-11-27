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

int main(void) {
    printf("[test_dom] Running Zero-GC HTML/CSS DOM, Auto-Wrapping & W3C Event Runtime suite...\n");
    test_css_parser();
    test_html_dom_wrapping_and_reflow();
    test_events_and_controls();
    test_benchmark_and_leaks();
    test_memory_and_dom_regressions();
    printf("[test_dom] Passed %d checks, %d failed.\n", g_pass, g_fail);
    return (g_fail == 0) ? 0 : 1;
}
