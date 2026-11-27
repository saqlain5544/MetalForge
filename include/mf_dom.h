#ifndef MF_DOM_H
#define MF_DOM_H

#include "mf_css.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * MetalForge Zero-GC Retained HTML/UI DOM, Markup & Event Runtime (mf_dom)
 *
 * Recreates the productivity of HTML + CSS + DOM APIs entirely in pure
 * Zig/C with:
 *   - ZERO garbage collector & ZERO per-frame heap allocations
 *   - Compact pooled SoA document arena (~575 KB vs 15.4 MB — ~28x smaller)
 *   - Full semantic HTML element catalog with built-in UA stylesheet
 *   - Real CSS stylesheet & inline style="..." parser (Grid, OKLCH, var(),
 *     @media, @keyframes, :hover/:active/:focus/:disabled/:checked)
 *   - Declarative HTML-like markup parser (`mf_dom_mount_html`) with <style>
 *   - Pure Zig/C W3C event bubbling, keyboard focus, text editing, toggles,
 *     range sliders, and inertial container scrolling
 * ========================================================================= */

#define MF_DOM_INVALID    0xFFFFFFFFu
#define MF_DOM_MAX_NODES  512

typedef enum {
    /* Structure & Layout */
    MF_TAG_DIV        = 0,
    MF_TAG_SECTION    = 1,
    MF_TAG_HEADER     = 2,
    MF_TAG_FOOTER     = 3,
    MF_TAG_MAIN       = 4,
    MF_TAG_NAV        = 5,
    MF_TAG_ASIDE      = 6,
    MF_TAG_ARTICLE    = 7,
    MF_TAG_SPAN       = 8,
    MF_TAG_SCROLL     = 9,

    /* Typography */
    MF_TAG_H1         = 10,
    MF_TAG_H2         = 11,
    MF_TAG_H3         = 12,
    MF_TAG_H4         = 13,
    MF_TAG_H5         = 14,
    MF_TAG_H6         = 15,
    MF_TAG_P          = 16,
    MF_TAG_LABEL      = 17,
    MF_TAG_STRONG     = 18,
    MF_TAG_EM         = 19,
    MF_TAG_CODE       = 20,
    MF_TAG_PRE        = 21,
    MF_TAG_BLOCKQUOTE = 22,
    MF_TAG_SMALL      = 23,
    MF_TAG_HR         = 24,

    /* Interactive Controls */
    MF_TAG_BUTTON     = 25,
    MF_TAG_A          = 26,
    MF_TAG_INPUT      = 27,
    MF_TAG_TEXTAREA   = 28,
    MF_TAG_CHECKBOX   = 29,
    MF_TAG_SWITCH     = 30,
    MF_TAG_SLIDER     = 31,
    MF_TAG_PROGRESS   = 32,
    MF_TAG_BADGE      = 33,

    /* Lists & Tables (CSS Grid backed) */
    MF_TAG_UL         = 34,
    MF_TAG_OL         = 35,
    MF_TAG_LI         = 36,
    MF_TAG_TABLE      = 37,
    MF_TAG_TR         = 38,
    MF_TAG_TH         = 39,
    MF_TAG_TD         = 40,

    /* Media */
    MF_TAG_IMG        = 41,
    MF_TAG_CANVAS     = 42
} MfDomTag;

typedef enum {
    MF_EVT_CLICK       = 0,
    MF_EVT_MOUSE_DOWN  = 1,
    MF_EVT_MOUSE_UP    = 2,
    MF_EVT_MOUSE_ENTER = 3,
    MF_EVT_MOUSE_LEAVE = 4,
    MF_EVT_HOVER       = 5,
    MF_EVT_FOCUS       = 6,
    MF_EVT_BLUR        = 7,
    MF_EVT_INPUT       = 8,
    MF_EVT_CHANGE      = 9,
    MF_EVT_KEY_DOWN    = 10,
    MF_EVT_SCROLL      = 11
} MfDomEventKind;

/* Standard special key codes for mf_dom_dispatch_key */
typedef enum {
    MF_DOM_KEY_NONE      = 0,
    MF_DOM_KEY_ENTER     = 13,
    MF_DOM_KEY_TAB       = 9,
    MF_DOM_KEY_BACKSPACE = 8,
    MF_DOM_KEY_ESCAPE    = 27,
    MF_DOM_KEY_SPACE     = 32,
    MF_DOM_KEY_LEFT      = 123,
    MF_DOM_KEY_RIGHT     = 124,
    MF_DOM_KEY_DOWN      = 125,
    MF_DOM_KEY_UP        = 126
} MfDomKeyCode;

typedef struct MfDom MfDom;

typedef struct {
    uint32_t kind;             /* MfDomEventKind */
    uint32_t target_id;        /* Originating node */
    uint32_t current_target_id;/* Node currently handling bubbled event */
    float    x, y;             /* Pointer coordinates in viewport logical px */
    float    delta_x, delta_y; /* Scroll deltas */
    uint32_t key_code;         /* Key code for MF_EVT_KEY_DOWN */
    bool     shift;
    bool     checked;          /* Current checked state for checkbox/switch */
    float    value_f32;        /* Current numeric value for slider/progress */
    bool     stop_propagation; /* Set true inside handler to stop bubbling */
    bool     prevent_default;  /* Set true inside handler to cancel default behavior */
} MfDomEvent;

MF_CSS_STATIC_ASSERT(sizeof(MfDomEvent) == 44, "MfDomEvent ABI mismatch");

typedef void (*MfDomEventFn)(MfDom *dom, MfDomEvent *event, void *userdata);

/* Optional image source resolver invoked when HTML `<img src="name">` is mounted */
typedef uint32_t (*MfDomImageResolverFn)(const char *src, size_t len,
                                         float *out_w, float *out_h,
                                         void *ctx);

/* Optional text measurement hook (wired to CoreText by MFDomHost) */
typedef void (*MfDomMeasureHookFn)(MfCssTree *tree, uint32_t css_node_id,
                                   uint32_t dom_node_id, void *ctx);

/* =========================================================================
 * 1. Lifecycle, CSS Loading & Declarative HTML Mounting
 * ========================================================================= */
MfDom   *mf_dom_create(void);
void     mf_dom_destroy(MfDom *dom);
void     mf_dom_clear(MfDom *dom);

/* Parse CSS rules, :root --vars, @media, and @keyframes into the document */
uint32_t mf_dom_load_css(MfDom *dom, const char *css, size_t len);
static inline uint32_t mf_dom_load_css_cstr(MfDom *dom, const char *css) {
    return mf_dom_load_css(dom, css ? css : "", mf_css_cstr_len_(css));
}

/* Register an image resolver for <img src="..."> tags before mounting HTML */
void     mf_dom_set_image_resolver(MfDom *dom, MfDomImageResolverFn fn, void *ctx);

/* Register a text measurement hook (used by CoreText / Metal host) */
void     mf_dom_set_measure_hook(MfDom *dom, MfDomMeasureHookFn fn, void *ctx);

/* Parse declarative HTML-like markup (including embedded <style> blocks!)
 * and mount under `parent_id` (MF_DOM_INVALID => becomes document root).
 * Returns the root element ID of the mounted subtree, or MF_DOM_INVALID. */
uint32_t mf_dom_mount_html(MfDom *dom, uint32_t parent_id, const char *html, size_t len);
static inline uint32_t mf_dom_mount_html_cstr(MfDom *dom, uint32_t parent_id, const char *html) {
    return mf_dom_mount_html(dom, parent_id, html ? html : "", mf_css_cstr_len_(html));
}

/* =========================================================================
 * 2. Pure Zig/C DOM Manipulation & Query API (Replaces JavaScript DOM)
 * ========================================================================= */
uint32_t mf_dom_create_element(MfDom *dom, MfDomTag tag);
bool     mf_dom_append_child(MfDom *dom, uint32_t parent_id, uint32_t child_id);
bool     mf_dom_insert_before(MfDom *dom, uint32_t parent_id, uint32_t child_id, uint32_t ref_id);
bool     mf_dom_remove_node(MfDom *dom, uint32_t node_id);

uint32_t mf_dom_root(const MfDom *dom);
uint32_t mf_dom_node_count(const MfDom *dom);      /* High-water node slot index */
uint32_t mf_dom_live_node_count(const MfDom *dom); /* Active live DOM nodes */
size_t   mf_dom_memory_bytes(const MfDom *dom);    /* Total resident memory bytes (pass NULL for base sizeof) */
MfDomTag mf_dom_get_tag(const MfDom *dom, uint32_t node_id);
uint32_t mf_dom_parent(const MfDom *dom, uint32_t node_id);
uint32_t mf_dom_first_child(const MfDom *dom, uint32_t node_id);
uint32_t mf_dom_next_sibling(const MfDom *dom, uint32_t node_id);

/* IDs, Classes, Attributes, Inline Styles & Text */
bool        mf_dom_set_id(MfDom *dom, uint32_t node_id, const char *id_str);
const char *mf_dom_get_id(const MfDom *dom, uint32_t node_id);
bool        mf_dom_add_class(MfDom *dom, uint32_t node_id, const char *cls);
bool        mf_dom_remove_class(MfDom *dom, uint32_t node_id, const char *cls);
bool        mf_dom_toggle_class(MfDom *dom, uint32_t node_id, const char *cls);
bool        mf_dom_has_class(const MfDom *dom, uint32_t node_id, const char *cls);

bool        mf_dom_set_attr(MfDom *dom, uint32_t node_id, const char *key, const char *val);
const char *mf_dom_get_attr(const MfDom *dom, uint32_t node_id, const char *key);
bool        mf_dom_remove_attr(MfDom *dom, uint32_t node_id, const char *key);

bool        mf_dom_set_text(MfDom *dom, uint32_t node_id, const char *utf8, size_t len);
const char *mf_dom_get_text(const MfDom *dom, uint32_t node_id, size_t *out_len);

bool        mf_dom_set_inline_css(MfDom *dom, uint32_t node_id, const char *css, size_t len);

/* Zero-boilerplate C-string convenience helpers */
static inline bool mf_dom_set_text_cstr(MfDom *dom, uint32_t node_id, const char *cstr) {
    return mf_dom_set_text(dom, node_id, cstr ? cstr : "", mf_css_cstr_len_(cstr));
}
static inline bool mf_dom_set_inline_css_cstr(MfDom *dom, uint32_t node_id, const char *css) {
    return mf_dom_set_inline_css(dom, node_id, css ? css : "", mf_css_cstr_len_(css));
}

bool              mf_dom_set_style(MfDom *dom, uint32_t node_id, const MfCssStyle *style);
const MfCssStyle *mf_dom_get_inline_style(const MfDom *dom, uint32_t node_id);
const MfCssStyle *mf_dom_get_computed_style(const MfDom *dom, uint32_t node_id);
bool              mf_dom_set_image(MfDom *dom, uint32_t node_id, uint32_t image_id, float w, float h);
bool              mf_dom_add_grid_area(MfDom *dom, uint32_t node_id, const char *name,
                                       uint16_t col_start, uint16_t col_end,
                                       uint16_t row_start, uint16_t row_end);

/* Interactive Control State (<input>, <textarea>, <checkbox>, <switch>, <slider>, <progress>, <scroll>) */
bool        mf_dom_set_value_str(MfDom *dom, uint32_t node_id, const char *utf8, size_t len);
static inline bool mf_dom_set_value_cstr(MfDom *dom, uint32_t node_id, const char *cstr) {
    return mf_dom_set_value_str(dom, node_id, cstr ? cstr : "", mf_css_cstr_len_(cstr));
}
const char *mf_dom_get_value_str(const MfDom *dom, uint32_t node_id, size_t *out_len);
bool        mf_dom_set_placeholder(MfDom *dom, uint32_t node_id, const char *utf8);
const char *mf_dom_get_placeholder(const MfDom *dom, uint32_t node_id);
bool        mf_dom_set_value_f32(MfDom *dom, uint32_t node_id, float val);
float       mf_dom_get_value_f32(const MfDom *dom, uint32_t node_id);
bool        mf_dom_set_range(MfDom *dom, uint32_t node_id, float min_v, float max_v, float step);
bool        mf_dom_get_range(const MfDom *dom, uint32_t node_id, float *out_min, float *out_max, float *out_step);
bool        mf_dom_set_checked(MfDom *dom, uint32_t node_id, bool checked);
bool        mf_dom_is_checked(const MfDom *dom, uint32_t node_id);
bool        mf_dom_set_disabled(MfDom *dom, uint32_t node_id, bool disabled);
bool        mf_dom_is_disabled(const MfDom *dom, uint32_t node_id);
void        mf_dom_set_scroll(MfDom *dom, uint32_t node_id, float sx, float sy);
void        mf_dom_get_scroll(const MfDom *dom, uint32_t node_id, float *out_sx, float *out_sy);
uint32_t    mf_dom_get_state_flags(const MfDom *dom, uint32_t node_id);

/* Query Selectors (#id, .class, tag, compound tag.a.b, comma-separated lists) */
uint32_t mf_dom_get_by_id(const MfDom *dom, const char *id_str);
uint32_t mf_dom_query_selector(const MfDom *dom, const char *selector);
uint32_t mf_dom_query_selector_all(const MfDom *dom, const char *selector,
                                   uint32_t *out_ids, uint32_t max_out);

/* =========================================================================
 * 3. W3C Event Listeners, Focus & Input Dispatch
 * ========================================================================= */
bool     mf_dom_on(MfDom *dom, uint32_t node_id, MfDomEventKind kind, MfDomEventFn fn, void *userdata);
void     mf_dom_off(MfDom *dom, uint32_t node_id, MfDomEventKind kind);
void     mf_dom_focus(MfDom *dom, uint32_t node_id);
uint32_t mf_dom_focused_node(const MfDom *dom);
uint32_t mf_dom_hovered_node(const MfDom *dom);

bool     mf_dom_dispatch_mouse_move(MfDom *dom, float x, float y);
bool     mf_dom_dispatch_mouse_down(MfDom *dom, float x, float y);
bool     mf_dom_dispatch_mouse_up(MfDom *dom, float x, float y);
bool     mf_dom_dispatch_scroll(MfDom *dom, float x, float y, float dx, float dy);
bool     mf_dom_dispatch_key(MfDom *dom, uint32_t key_code, const char *utf8_char, size_t len, bool shift);
static inline bool mf_dom_dispatch_key_cstr(MfDom *dom, uint32_t key_code, const char *utf8_cstr, bool shift) {
    return mf_dom_dispatch_key(dom, key_code, utf8_cstr ? utf8_cstr : "", mf_css_cstr_len_(utf8_cstr), shift);
}

/* =========================================================================
 * 4. Cascade, Animation & CSS Grid Layout Solve
 * ========================================================================= */
void               mf_dom_set_env(MfDom *dom, MfCssEnv env);
bool               mf_dom_update_and_layout(MfDom *dom, float width, float height, float dt);
bool               mf_dom_update_and_layout_in_rect(MfDom *dom, float origin_x, float origin_y,
                                                    float width, float height, float dt);
MfCssLayoutResult  mf_dom_get_layout(const MfDom *dom, uint32_t node_id);
uint32_t           mf_dom_hit_test(const MfDom *dom, float x, float y);
MfCssTree         *mf_dom_get_css_tree(MfDom *dom);
MfCssAnimator     *mf_dom_get_animator(MfDom *dom);
MfCssStyleSheet   *mf_dom_get_stylesheet(MfDom *dom);
uint32_t           mf_dom_css_node_for_dom(const MfDom *dom, uint32_t dom_node_id);
uint32_t           mf_dom_dom_node_for_css(const MfDom *dom, uint32_t css_node_id);

#ifdef __cplusplus
}
#endif

#endif /* MF_DOM_H */
