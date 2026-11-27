# MetalForge Unified DOM Developer Guide & Cookbook

Build complete, production-grade native macOS Apple Silicon applications — SaaS dashboards, creative drawing tools, DAWs, financial terminals, IDEs, node-graph editors, physics sandboxes, and hardware control surfaces — **purely through MetalForge's unified DOM APIs** (`mf_dom_*`, 18 declarative `<mf-*>` native elements, and `MFDomHost`), with **zero JavaScript, zero WebView, zero garbage collection, and zero per-frame heap allocations**.

---

## Table of Contents

1. [Overview, Architecture & Headers](#1-overview-architecture--headers)
2. [Quickstart: Pure-C11 App Runner (`mf_dom_app_run`), Standalone, Embedded & Headless](#2-quickstart-pure-c11-app-runner-mf_dom_app_run-standalone-embedded--headless)
3. [Building Layouts: CSS Grid L2, Selectors, Typography & Programmatic Builders](#3-building-layouts-css-grid-l2-selectors-typography--programmatic-builders)
4. [Building Animations, 3D Transforms & Native Physics/Motion](#4-building-animations-3d-transforms--native-physicsmotion)
5. [OKLCH Color, Any-Style Themes & Custom Properties](#5-oklch-color-any-style-themes--custom-properties)
6. [Events, DOM Queries/Mutation, Reactive Signals, Chord Keymaps & VoiceOver](#6-events-dom-queriesmutation-reactive-signals-chord-keymaps--voiceover)
7. [Complete `<mf-*>` Native Element Catalog (All 18 Tags: `43..60`)](#7-complete-mf--native-element-catalog-all-18-tags-4360)
8. [Unified `mf_dom_*` Native Tool Reference (All 287 Tool APIs)](#8-unified-mf_dom_-native-tool-reference-all-287-tool-apis)
9. [Memory, Performance & Zero-Leak Checklist](#9-memory-performance--zero-leak-checklist)

---

## 1. Overview, Architecture & Headers

MetalForge v6.0.0 unifies every subsystem in the framework under a single cohesive DOM surface:

- **423 unique `mf_dom_*` functions** with **zero symbol collisions**:
  - **115 core DOM APIs** in [`include/mf_dom.h`](../include/mf_dom.h) (`src/dom.zig`): lifecycle, CSS/HTML parsing (with CSS combinators, structural/attribute/`:not(...)` selectors), tree mutation & cloning (`clear_children`, `set_inner_html`, `clone_node`), selector matching & scrolling (`matches`, `closest`, `scroll_into_view`), interactive controls, W3C event bubbling & synthetic `mf_dom_emit`, CSS Grid L2 layout, 32-slot zero-leak node attachments, programmatic layout builders, spring/keyframe animations, OKLCH/Any-Style themes, 64-slot reactive signal bindings, and VoiceOver accessibility sync.
  - **287 unified tool & subsystem APIs** in [`include/mf_dom_tools.h`](../include/mf_dom_tools.h) (`src/dom_tools.zig`, 76 Zig C-ABI exports + 211 zero-overhead C `static inline` facades): 2D BVH spatial index, XPBD physics, GPU particles/ripples/shake, GPU drawing canvas, DAG node-graph, gap-buffer code editor, SVG parser/tessellator, charts/LTTB/FFT, reactive signal store, 48kHz multi-bus audio DSP + live spectrum, OKLCH/Any-Style math, chord keymaps, virtual list/split-pane math, profiler/safety auditor, 128B memory pools, lock-free concurrency/radix/scans, ARM64 NEON SIMD, computational geometry/One-Euro filter, statistical math, UTF-8 BiDi/clusters, and macOS platform helpers.
  - **21 pure-C11 native macOS application runtime APIs** in [`include/mf_dom_app.h`](../include/mf_dom_app.h) (`src/mf_dom_app.m`): launch a complete 120Hz Apple Silicon Metal window (`mf_dom_app_run`) or headless Retina PNG snapshot (`mf_dom_app_render_snapshot`) from pure C11/C++17 with **zero Objective-C boilerplate**, automatic KVO Dark/Light tracking, CoreAudio DSP, VoiceOver sync, signal sync, owned GPU image lifecycle, chord keymaps, toasts, and `<mf-chart>`/`<mf-particles>` helpers.
- **61 semantic & native element tags (`MfDomTag` `0..60`)**, including **18 `<mf-*>` native tool & overlay elements (`43..60`)** rendered directly by Metal GPU pipelines inside `MFDomHost`.
- **Zero-bloat compact memory footprint**: `sizeof(DomNode) == 152 B` and base `sizeof(MfDom) == 591,536 B` (`577.7 KiB`) for up to `MF_DOM_MAX_NODES = 512` nodes, backed by reusable 64 B / 512 B NUL-terminated slabs, a `79,376 B` (`77.5 KiB`) sparse-bytecode `MfCssStyleSheet`, a lazy `MfCssAnimator` (allocated only when transitions or `@keyframes` are used), a 32-slot attachment table (`MF_DOM_MAX_ATTACHMENTS = 32`), and a 64-slot signal-binding table (`MF_DOM_MAX_SIGNAL_BINDINGS = 64`).

### Header Includes & Zero-Link Platform Guarantees

```c
/* Umbrella header (recommended): brings in all 25 C headers including mf_dom.h, mf_dom_tools.h,
 * and mf_dom_app.h, plus mf_metal.h, mf_ui.h, mf_css_metal.h, and mf_dom_metal.h under __OBJC__. */
#include <metalforge.h>

/* Or include only the DOM headers in pure C / C++17 projects: */
#include <mf_dom.h>
#include <mf_dom_tools.h>
#include <mf_dom_app.h>
```

> **Zero-link guarantee for pure-C / headless binaries:** macOS AppKit (`mf_dom_platform_*`) and CoreAudio (`mf_dom_audio_init` / `mf_dom_audio_shutdown`) wrappers in `include/mf_dom_tools.h` are `static inline`, so pure-C binaries link cleanly against `libmetalforge_zig.a -lm` without Cocoa or AudioToolbox unless those platform calls are invoked.

### Startup Binary ABI Verification

Always verify header-vs-library ABI compatibility at startup:

```c
#include <metalforge.h>
#include <stdio.h>

if (!mf_dom_abi_is_compatible()) {
    fprintf(stderr, "MetalForge ABI mismatch: header=%u lib=%u (%s)\n",
            MF_ABI_VERSION, mf_dom_abi_version(), mf_dom_version_string());
    return 1;
}
```

---

## 2. Quickstart: Pure-C11 App Runner (`mf_dom_app_run`), Standalone, Embedded & Headless

MetalForge's DOM runtime supports four integration patterns using the exact same HTML, CSS, and C/Zig callback code.

### 2.0 10-Line Pure-C11 Native macOS Metal App (`mf_dom_app_run`)

Write a complete, 120Hz native macOS Metal desktop app in **100% pure C11 or C++17** with **zero Objective-C**:

```c
#include <metalforge.h>

static void on_click(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)e;
    mf_dom_set_text_cstr(dom, mf_dom_get_by_id(dom, "msg"), "Zero ObjC. Zero JS. 120Hz Metal!");
    mf_dom_app_toast((MfDomApp *)ud, "Triggered from pure C11", 0x38BDF8u, 2.2f);
}

static void on_mount(MfDomApp *app, MfDom *dom, void *ud) {
    (void)ud;
    mf_dom_apply_oklch_seed(dom, 245.0f, 0.22f, mf_dom_app_is_dark_mode(app), MF_STYLE_LIQUID_GLASS);
    mf_dom_mount_html_cstr(dom, MF_DOM_INVALID,
        "<main style='display:grid; gap:12px; padding:24px; background:var(--mf-bg); height:100%;'>"
        "  <h1>MetalForge Pure-C11 App</h1>"
        "  <p id='msg'>Ready — automatic Dark/Light tracking, VoiceOver, and 0% idle sleep.</p>"
        "  <button id='go'>Say Hello</button>"
        "</main>");
    mf_dom_on(dom, mf_dom_get_by_id(dom, "go"), MF_EVT_CLICK, on_click, app);
}

int main(void) {
    MfDomAppConfig cfg = mf_dom_app_config_default("Hello MetalForge", 720.0f, 420.0f);
    cfg.on_mount = on_mount;
    return mf_dom_app_run(&cfg);
}
```

- **Compile & link against installed `libmetalforge.a`**: `clang -std=c11 -O3 -arch arm64 -Wall -Wextra -Werror app.c $(pkg-config --cflags --libs metalforge) -lm -o app && ./app`
- **Headless Retina PNG visual regression**: Call `mf_dom_app_render_snapshot(&cfg, "shot.png", 8, 1.0f / 60.0f)` to render any pure-C11 app offscreen at 2× Retina with zero leaks.
- **Full flagship pure-C11 reference app**: See [`examples/dom_app/main.c`](../examples/dom_app/main.c) (**MetalForge Pulse** — zero Objective-C; OKLCH live theme + `<mf-color-wheel>`, `<mf-svg>`, `<mf-chart>` sparkline & donut, `<mf-xpbd>` + `<mf-particles>`, `<mf-code-editor lang="zig">`, `<mf-safety-badge>`, `<mf-perf-hud>`, `MfSignalStore`, Karplus-Strong audio pluck, `MfKeymap`, toasts, and `--verify-shots`). Build and run it with `zig build dom-app -Doptimize=ReleaseFast && ./zig-out/bin/MetalForgeDomApp` or verify its Retina snapshots via `zig build verify-dom-app -Doptimize=ReleaseFast`.

### 2.1 Standalone `MFDomHost` (Full-Window Metal App)

`MFDomHost` conforms directly to `MFMetalSceneDelegate`, wiring Metal rendering, CoreText Knuth-Plass text measurement, `<img src="...">` texture lookup, native `<mf-*>` GPU/audio tools, and W3C mouse/trackpad/keyboard routing automatically.

```objc
#import <metalforge.h>

static void on_launch_click(MfDom *dom, MfDomEvent *evt, void *userdata) {
    (void)evt; (void)userdata;
    uint32_t status = mf_dom_get_by_id(dom, "status");
    mf_dom_set_text_cstr(dom, status, "Engine armed — 0 leaks, 120 Hz ready!");
    mf_dom_play_animation(dom, status, "pop", 0.35f, 1.0f, false);
    mf_dom_audio_play_sfx(MF_SFX_SUCCESS_CHIME, 1.0f, 0.0f);
}

static MFDomHost *createStandaloneApp(MFMetalContext *ctx) {
    MFDomHost *host = [[MFDomHost alloc] initWithMetalContext:ctx];

    /* Apply a perceptual OKLCH seed theme -> populates --mf-* and --mf-tone-50..950 */
    [host applyOklchSeedHue:255.0f chroma:0.22f dark:YES basePreset:MF_STYLE_LIQUID_GLASS];

    [host loadCSS:
        @".app { display: grid; grid-template-columns: 240px 1fr; gap: 16px;"
         "       padding: 20px; width: 100%; height: 100%; background: var(--mf-bg); }"
         ".card { background: var(--mf-surface); border: 1px solid var(--mf-border);"
         "        border-radius: var(--mf-radius-md); corner-squircle: 4.0; padding: 16px; }"
         "button.cta { background: var(--mf-accent); color: #fff; }"
         "button.cta:hover { transform: translate3d(0, -1px, 0) scale3d(1.02, 1.02, 1); }"];

    [host mountHTML:
        @"<div class='app'>"
         "  <aside class='card'>"
         "    <h3>Palette</h3>"
         "    <mf-color-wheel id='wheel' lightness='0.70' chroma='0.22' hue='255' />"
         "    <mf-safety-badge id='safety' />"
         "  </aside>"
         "  <main class='card'>"
         "    <h1>MetalForge Unified DOM</h1>"
         "    <p id='status'>Zero JS. Zero GC. Pure native Metal.</p>"
         "    <button id='go' class='cta'>Launch</button>"
         "  </main>"
         "</div>"];

    mf_dom_register_keyframes(host.dom, "pop",
        "from { transform: scale3d(0.95, 0.95, 1); opacity: 0.7; } "
        "to   { transform: scale3d(1, 1, 1); opacity: 1; }");

    uint32_t btn = mf_dom_get_by_id(host.dom, "go");
    mf_dom_spring_transition(host.dom, btn, "transform", 28.0f, 0.85f);
    mf_dom_on(host.dom, btn, MF_EVT_CLICK, on_launch_click, NULL);

    /* Attach host directly as the MTKView's scene delegate */
    ctx.delegate = host;
    return host;
}
```

In standalone mode, `MFMetalView` invokes `[host metalContext:ctx updateAndDrawWithDt:dt time:nowSec]` (which calls `[host updateAndRenderWithDt:dt time:nowSec]`) and routes all mouse, trackpad scroll, and keyboard events directly into `MFDomHost`.

### 2.2 Embedded Sub-Rect `MFDomHost` Inside an Existing MetalForge App

To embed a complete DOM view inside any sub-rectangle of a larger app (e.g., an inspector pane, settings panel, or tab view like MetalForge Studio Tab 9):

```objc
/* Inside your MFMetalSceneDelegate's updateAndDrawWithDt:time: */
simd_float4 subRect = { contentX, contentY, contentW, contentH };
BOOL needsMoreFrames = [self.domHost updateAndRenderInRect:subRect
                                                      dark:self.darkMode
                                                        dt:dt
                                                      time:nowSec];
if (needsMoreFrames) [ctx wake];

/* Forward input from your delegate — MFDomHost automatically clips hit-tests to lastRenderRect */
- (void)mouseMovedAt:(NSPoint)pt                      { [self.domHost handleMouseMovedAt:pt]; }
- (void)mouseDownAt:(NSPoint)pt pressure:(float)p     { [self.domHost handleMouseDownAt:pt pressure:p]; }
- (void)mouseDraggedAt:(NSPoint)pt pressure:(float)p  { [self.domHost handleMouseDraggedAt:pt pressure:p]; }
- (void)mouseUpAt:(NSPoint)pt                         { [self.domHost handleMouseUpAt:pt]; }
- (void)scrollEvent:(NSEvent *)ev at:(NSPoint)pt      { [self.domHost handleScrollEvent:ev at:pt]; }
- (void)keyDownWithEvent:(NSEvent *)ev {
    if ([self.domHost handleKeyDownEvent:ev]) return;
    /* Only handle global single-key shortcuts when no DOM text input/editor is focused */
    if (![self.domHost hasFocusedTextInput]) {
        /* ... */
    }
}

/* Sync reactive signals, VoiceOver accessibility, and toast notifications in one call */
[self.domHost syncSignals];
[self.domHost syncAccessibilityToTree:self.view.a11yTree];
[self.domHost pushToast:@"Saved project" accentHex:0x38BDF8 duration:2.5f];
```

Key embedded-mode guarantees:
- **Hardware scissor clipping**: `updateAndRenderInRect:dark:dt:time:` automatically clips all CSS boxes, text, images, and `<mf-*>` tools to `subRect`.
- **Live Dark/Light `@media` sync**: Toggling `dark:` updates `@media (prefers-color-scheme: dark|light)` and UA default colors automatically.
- **Asset & cache hygiene**: Register textures with `[host registerImageId:imgId forName:@"hero"]` (released cleanly via `unregisterImageForName:` or on `dealloc`), reclaim cached text textures without dropping the DOM via `[host purgeCaches]`, or clear everything via `[host resetDocument]`.
- **Trackpad inertia**: Pass raw `NSEvent *` to `handleScrollEvent:at:` (or granular phase info to `handleScrollDeltaX:deltaY:precise:phase:momentumPhase:at:`) for native macOS rubber-band-free momentum latching.

### 2.3 Pure C / Zig Headless `MfDom` Usage

You can build, query, animate, hit-test, and run automated tests against `MfDom` in pure C11 or Zig with zero Objective-C or Metal dependency:

```c
#include <mf_dom.h>
#include <mf_dom_tools.h>
#include <stdio.h>

int main(void) {
    MfDom *dom = mf_dom_create();
    mf_dom_apply_theme_preset(dom, MF_STYLE_SWISS_MINIMAL);

    uint32_t root = mf_dom_mount_html_cstr(dom, MF_DOM_INVALID,
        "<main id='app'>"
        "  <header id='hdr'><h1>Dashboard</h1></header>"
        "  <section id='body'><button id='ok'>Apply</button></section>"
        "</main>");

    mf_dom_set_grid_layout(dom, root, "1fr", "56px 1fr", 12.0f);
    mf_dom_update_and_layout(dom, 1280.0f, 800.0f, 1.0f / 60.0f);

    uint32_t ok_btn = mf_dom_get_by_id(dom, "ok");
    MfCssLayoutResult lay = mf_dom_get_layout(dom, ok_btn);
    printf("Button box: (%.1f, %.1f, %.1f x %.1f)\n",
           lay.border_box.x, lay.border_box.y, lay.border_box.w, lay.border_box.h);

    /* Simulate a click right at the button's center */
    float cx = lay.border_box.x + lay.border_box.w * 0.5f;
    float cy = lay.border_box.y + lay.border_box.h * 0.5f;
    mf_dom_dispatch_mouse_down(dom, cx, cy);
    mf_dom_dispatch_mouse_up(dom, cx, cy);

    mf_dom_destroy(dom); /* Automatically frees all nodes & attached tools */
    return 0;
}
```

---

## 3. Building Layouts: CSS Grid L2, Selectors, Typography & Programmatic Builders

### 3.1 Declarative HTML + CSS Grid Level 2 & Web-Parity Selectors

MetalForge ships a full W3C CSS Grid Level 2 solver (`src/css_grid.zig`) solving a 512-node grid in **~146 µs/frame**, backed by a compact `79,376 B` (`77.5 KiB`) zero-GC stylesheet (`src/css_parser.zig`, `src/css_anim.zig`):

- **Track templates**: `px`, `%`, `em`, `rem`, `vw`, `vh`, `auto`, `min-content`, `max-content`, `fr` (W3C §11.7.1 iterative water-filling including `sum(fr) < 1`), `minmax(min, max)`, `repeat(N, ...)`, `repeat(auto-fit, minmax(220px, 1fr))` (W3C §7.2.3.2 collapsed-track gutter suppression), `repeat(auto-fill, ...)`, and `calc()` / `min()` / `max()` / `clamp()`.
- **Placement & sizing**: Explicit `grid-column` / `grid-row` line indices (positive or negative), `span N`, named grid areas (`mf_dom_add_grid_area`), `grid-auto-flow: row | column | dense`, `gap` / `row-gap` / `column-gap`, `align-items`, `justify-items`, `aspect-ratio`, and Retina physical-pixel snapping.
- **Positioning & stacking contexts**: `position: static | relative | absolute | fixed | sticky` (sticky headers inside `<scroll>` containers work out of the box), `top`/`right`/`bottom`/`left`, and `z-index` stacking contexts.
- **Web-Parity CSS Selectors (Zero Heap)**:
  - **Multi-level combinators**: Descendant (`A B`) and direct-child (`A > B`) chains with full backtracking (e.g. `.sidebar > nav button.active`).
  - **Structural pseudo-classes**: `:first-child`, `:last-child`, `:nth-child(odd | even | N | An+B)`, and `:empty`.
  - **Negation pseudo-class**: `:not(.cls)`, `:not(tag)`, `:not(#id)`, `:not([attr])`, `:not([attr="val"])`, and `:not(:hover|:active|:focus|:disabled|:checked)`.
  - **Attribute selectors**: `[disabled]`, `[open]`, `[checked]`, `[attr]`, and `[attr="val"]` (matches both live node attributes and boolean control states; `mf_dom_set_attr` / `mf_dom_remove_attr` automatically dirty layout/cascade).
  - **Accurate hover invalidation**: Both subject-hover (`nav > button:hover`) and ancestor-hover (`.hover-card:hover > .title`) rules automatically trigger targeted re-cascade on hover enter/leave without dirtying unrelated frames.

```html
<style>
  .shell {
    display: grid;
    grid-template-columns: 240px 1fr;
    grid-template-rows: 52px 1fr;
    gap: 12px;
    width: 100%;
    height: 100%;
  }
  .topbar {
    grid-column: 1 / -1;
    position: sticky;
    top: 0;
    z-index: 20;
    backdrop-filter: blur(16px);
  }
  .cards {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(220px, 1fr));
    gap: 14px;
  }
  .cards > .card:nth-child(odd) { background: var(--mf-surface); }
  .cards > .card:not([disabled]):hover > .title { color: var(--mf-accent); }
  .list > li:first-child { border-top-left-radius: 10px; border-top-right-radius: 10px; }
  .list > li:last-child  { border-bottom-left-radius: 10px; border-bottom-right-radius: 10px; }
  .featured { grid-column: span 2; }
  .badge-pin { position: absolute; top: 10px; right: 10px; z-index: 5; }
</style>
```

### 3.2 Auto-Wrapping Knuth-Plass Typography

All text-bearing DOM elements (`<h1>`–`<h6>`, `<p>`, `<label>`, `<span>`, `<code>`, `<pre>`, `<blockquote>`, `<button>`, `<badge>`, etc.) automatically flow and wrap inside CSS Grid cells and containers:

- **Knuth-Plass dynamic programming** finds globally balanced line breaks rather than ragged greedy breaks.
- **Overflow protection**: `overflow-wrap: break-word` is enabled by default in the UA stylesheet, splitting overly long words cleanly on **UTF-8 grapheme cluster boundaries** (never mid-codepoint or mid-emoji ZWJ sequence).
- **Whitespace modes**: `white-space: normal | nowrap | pre | pre-wrap | pre-line`.
- **Truncation & styling**: `text-align: left | center | right | justify`, `text-overflow: ellipsis`, `-webkit-line-clamp: N`, `text-transform`, `font-variant-numeric: tabular-nums`, `text-shadow`, and analytical wavy/dashed/dotted/double `text-decoration`.
- **Automatic container reflow**: When a container narrows, CoreText measures the wrapped height (cached in a 2-tier 512-slot O(1) cache) and CSS Grid reflows sibling rows automatically.

### 3.3 Programmatic Layout Builders (Pure C / Zig)

When building dynamic UIs from C or Zig without string-formatting inline CSS, use the 7 programmatic layout builders in `include/mf_dom.h`. Every builder updates both the node's inline `MfCssStyle` and fine-grained `sub_mask` without clobbering unrelated CSS properties, guards against `NaN`/`Inf`/`NULL`, and marks the DOM dirty.

| Function | Behavior & Sentinel Conventions |
|---|---|
| `mf_dom_set_grid_layout(dom, id, cols_css, rows_css, gap_px)` | Sets `display: grid`, parses optional `cols_css` / `rows_css` (`NULL` or `""` leaves axis unchanged), sets `row-gap` & `column-gap` to `max(0, gap_px)` |
| `mf_dom_set_stack_layout(dom, id, vertical, gap_px)` | Configures a 1-column vertical stack (`vertical=true`: `1fr`, `auto-flow: row`) or horizontal stack (`vertical=false`: `auto-flow: column`, `auto-cols: 1fr`) with `gap_px` |
| `mf_dom_set_grid_item(dom, id, col_start, col_end, row_start, row_end)` | Places a child at explicit 1-based (or negative) CSS grid lines (`0` = auto; clamped to `[-1024, 1024]`) |
| `mf_dom_set_position(dom, id, pos, top, right, bottom, left, z_index)` | Sets `MfCssPosition` (`STATIC`/`RELATIVE`/`ABSOLUTE`/`FIXED`/`STICKY`), pixel insets (**pass `NAN` for `auto`**), and `z_index` (`0` clears `has_z_index`) |
| `mf_dom_set_size(dom, id, w_css, h_css)` | Parses CSS width/height strings (`"240px"`, `"100%"`, `"calc(100% - 32px)"`); pass `NULL` to leave a dimension untouched |
| `mf_dom_set_spacing(dom, id, pad_v, pad_h, mar_v, mar_h)` | Sets vertical/horizontal padding (clamped `>= 0`) and margin in px; **pass `NAN` to leave any axis untouched** |
| `mf_dom_set_visibility(dom, id, visible, opacity)` | Sets `visibility: visible \| hidden` and clamped `opacity` in `[0, 1]` (**pass `NAN` to leave opacity unchanged**) |

```c
#include <math.h>

uint32_t root   = mf_dom_create_element(dom, MF_TAG_MAIN);
uint32_t side   = mf_dom_create_element(dom, MF_TAG_ASIDE);
uint32_t body   = mf_dom_create_element(dom, MF_TAG_SECTION);
uint32_t pill   = mf_dom_create_element(dom, MF_TAG_BADGE);

mf_dom_append_child(dom, root, side);
mf_dom_append_child(dom, root, body);
mf_dom_append_child(dom, body, pill);

/* 260px sidebar + flexible main content with 16px gap */
mf_dom_set_grid_layout(dom, root, "260px 1fr", "1fr", 16.0f);
mf_dom_set_spacing(dom, root, 16.0f, 20.0f, NAN, NAN); /* 16px top/bottom, 20px left/right padding */

/* Vertical toolbar stack inside sidebar */
mf_dom_set_stack_layout(dom, side, true, 10.0f);

/* Pin badge to top-right corner of body (bottom & left = auto via NAN) */
mf_dom_set_position(dom, body, MF_CSS_POS_RELATIVE, NAN, NAN, NAN, NAN, 0);
mf_dom_set_position(dom, pill, MF_CSS_POS_ABSOLUTE, 10.0f, 10.0f, NAN, NAN, 10);
mf_dom_set_size(dom, pill, NULL, "24px");
mf_dom_set_visibility(dom, pill, true, 0.92f);
```

### 3.4 `<mf-split-pane>` & `<mf-virtual-list>` Layouts

- **`<mf-split-pane>`**: Defaults to a 2-column CSS Grid (`1fr 1fr`, `6px` gap). Set `direction="horizontal"` (side-by-side) or `direction="vertical"` (top/bottom) and `ratio="0.35"`. Dragging the divider updates `ratio` and resizes the CSS Grid tracks live. For custom hit-testing/geometry in C, call `mf_dom_layout_split_pane(outer, ratio, min_a, min_b, divider_thickness, horizontal)`.
- **`<mf-virtual-list>`**: Displays 100,000+ rows in $O(1)$ time with zero DOM node bloat! Configure `row-height="32"` and `item-count="100000"`. In C, compute visible indices with `mf_dom_vlist_visible_range(vp_h, scroll_y, row_h, total, overscan)` and row rects with overflow-safe `mf_dom_vlist_row_rect(viewport, scroll_y, row_h, row_idx)`.

```html
<mf-split-pane id="ide-split" direction="horizontal" ratio="0.28" style="height: 460px;">
  <mf-virtual-list id="file-list" row-height="28" item-count="50000"></mf-virtual-list>
  <mf-code-editor id="editor" lang="zig">const std = @import("std");</mf-code-editor>
</mf-split-pane>
```

---

## 4. Building Animations, 3D Transforms & Native Physics/Motion

### 4.1 Declarative CSS Transitions & `@keyframes`

MetalForge's pooled `MfCssAnimator` (232 KB, allocated lazily on first animated property or `@keyframes` registration) supports:
- **Timing functions**: `linear`, `ease`, `ease-in`, `ease-out`, `ease-in-out`, `cubic-bezier(x1, y1, x2, y2)`, `steps(n, start|end)`, and native analytical **`spring(omega, zeta)`** (e.g. `spring(28, 0.85)`).
- **C1 velocity-preserving retargeting**: Interrupting an active spring transition smoothly preserves velocity without snapping.
- **0% idle sleep**: `mf_dom_update_and_layout*` returns `true` only while animations are active; once settled, Metal stops redrawing for 0% idle CPU/GPU usage.

```css
@keyframes pulse-glow {
  0%   { opacity: 0.65; transform: scale3d(0.98, 0.98, 1); }
  50%  { opacity: 1.0;  transform: scale3d(1.03, 1.03, 1); }
  100% { opacity: 0.65; transform: scale3d(0.98, 0.98, 1); }
}
.card {
  transition: transform 0.35s spring(26, 0.82), background-color 0.2s ease-out;
}
.card:hover {
  transform: perspective(600px) rotateY(4deg) translate3d(0, -3px, 0);
}
```

### 4.2 Programmatic Animation, Spring, Keyframe & 3D Transform APIs

| Function | Purpose |
|---|---|
| `mf_dom_set_transition(dom, id, prop_css, duration_s, timing_css)` | Upsert a property transition (`all`, `opacity`, `background`, `color`, `border`, `border-radius`, `transform`, `box-shadow`, `filter`, `width`/`height`/`padding`/`margin`/`gap`/`font-size`, or `none` to clear) |
| `mf_dom_spring_transition(dom, id, prop_css, omega, zeta)` | Configure a C1 analytical spring transition (e.g. snappy `omega=32, zeta=0.88`; bouncy `omega=22, zeta=0.58`; critical `omega=24, zeta=1.0`) |
| `mf_dom_register_keyframes(dom, name, frames_css)` | Register a named `@keyframes` definition (returns non-zero keyframe ID on success, `0` on failure) |
| `mf_dom_play_animation(dom, id, name, duration_s, iterations, alternate)` | Start a registered keyframe animation (`iterations <= 0.0f` or `INFINITY` loops infinitely; `alternate=true` ping-pongs) |
| `mf_dom_stop_animation(dom, id)` | Stop the active keyframe animation on `id` cleanly |
| `mf_dom_set_transform(dom, id, transform_css)` | Apply 2D/3D projective transform (`"perspective(800px) rotateX(8deg) translate3d(0, -4px, 0)"` or `"none"` to reset); interpolated via Thomas decomposition + quaternion SLERP |
| `mf_dom_set_reduced_motion(dom, reduced)` | Toggle OS/user reduced-motion preference on both `MfCssEnv` and `MfCssAnimator` (snaps transitions immediately) |

```c
/* Register & play an infinite breathing pulse + snappy spring hover */
uint32_t card = mf_dom_get_by_id(dom, "hero-card");
mf_dom_spring_transition(dom, card, "transform", 30.0f, 0.80f);
mf_dom_set_transition(dom, card, "opacity", 0.22f, "cubic-bezier(0.16, 1, 0.3, 1)");
mf_dom_set_transform(dom, card, "perspective(700px) rotateY(-6deg) scale3d(1.02, 1.02, 1)");

uint32_t kf_id = mf_dom_register_keyframes(dom, "float-y",
    "0%   { transform: translate3d(0, 0px, 0); } "
    "100% { transform: translate3d(0, -8px, 0); }");
if (kf_id != 0) {
    mf_dom_play_animation(dom, card, "float-y", 1.8f, 0.0f /* infinite */, true /* alternate */);
}
```

### 4.3 Native Physics & Motion Effects Bridges (`mf_dom_tools.h`)

Beyond CSS transitions, `mf_dom_tools.h` exposes four zero-per-frame-heap physics & tactile effect bridges that integrate directly with live DOM nodes:

#### 1. XPBD Elastic Physics Driving DOM Elements (`mf_dom_xpbd_*` + `mf_dom_xpbd_sync_nodes`)

Drive dangling tags, elastic menus, pendulums, or springy cards directly via Extended Position-Based Dynamics (**1.41 µs/step** for 16 bodies × 8 substeps):

```c
/* Create a budget-tracked XPBD world & attach it to a container node for auto-free */
MfXpbdWorld *world = mf_dom_xpbd_create(0.0f, 980.0f, 0.25f);
mf_dom_xpbd_set_bounds(world, (MfRect){ 0, 0, 420, 260 }, 0.45f);
mf_dom_xpbd_reset_chain(world, 210.0f, 20.0f, 34.0f, 6, 1.0f, 12.0f, 0.0005f, true);
mf_dom_set_node_data(dom, stage_id, MF_DOM_TOOL_KIND_XPBD, world, mf_dom_xpbd_dtor);

/* On click: kick the bottom body */
mf_dom_xpbd_impulse(world, 5, 420.0f, -120.0f);

/* Each frame: step simulation and sync particle positions to DOM nodes without
 * clobbering any other inline CSS properties on those nodes! */
mf_dom_xpbd_step(world, dt, 8);
mf_dom_xpbd_sync_nodes(dom, world, bead_node_ids, 6, 0.0f, 0.0f);
```

#### 2. GPU Particle Bursts & Confetti (`mf_dom_particles_*`) & Ripple Rings (`mf_dom_ripples_*`)

```c
MfParticlePool *parts = mf_dom_particles_create(0xC0FFEEu);
MfRipplePool   *rips  = mf_dom_ripples_create();
mf_dom_set_node_data(dom, fx_id, MF_DOM_TOOL_KIND_PARTICLES, parts, mf_dom_particles_dtor);

/* On button click: burst sparks + confetti + tactile expanding ring */
mf_dom_particles_burst(parts, click_x, click_y, 28, 60.0f, 240.0f, 4.0f, 0.65f, 320.0f,
                       0.38f, 0.72f, 1.0f);
mf_dom_particles_confetti(parts, click_x, click_y, 40);
mf_dom_ripples_spawn(rips, click_x, click_y, 96.0f, 0.45f, 0.38f, 0.72f, 1.0f, 0.65f);

/* Each frame (step both pools without short-circuiting): */
bool p_active = mf_dom_particles_step(parts, dt);
bool r_active = mf_dom_ripples_step(rips, dt);
bool active   = p_active || r_active;
```

#### 3. Trauma Micro-Shake on Any DOM Node (`mf_dom_shake_*`)

Shake an invalid form input or alert banner with one call:

```c
static MfShake form_shake = {0};

/* On validation error: */
mf_dom_shake_trigger(&form_shake, 1.0f, 28.0f, 4.5f);
mf_dom_platform_haptic(MF_HAPTIC_GENERIC);

/* Each frame until settled (resets translate to 0,0 automatically when finished): */
if (mf_dom_shake_apply_node(dom, input_id, &form_shake, dt)) {
    /* keep animating */
}
```

---

## 5. OKLCH Color, Any-Style Themes & Custom Properties

### 5.1 Live `:root` Custom Properties (`mf_dom_set_var`)

Update any CSS custom property at runtime (leading `--` is optional; supports OKLCH/Oklab/Hex/RGBA colors, CSS lengths, unitless scalars, and `var(--other, fallback)` references):

```c
mf_dom_set_var(dom, "--mf-accent", "oklch(0.68 0.22 155deg)");
mf_dom_set_var(dom, "card-radius", "16px");          /* automatically becomes --card-radius */
mf_dom_set_var(dom, "--hero-tint", "var(--mf-accent, #3b82f6)");
```

### 5.2 Applying Any-Style Presets, Custom Specs & OKLCH Seed Themes

MetalForge injects a standardized set of design tokens directly into the document's `:root` stylesheet:

| Function | What It Injects |
|---|---|
| `mf_dom_apply_theme_preset(dom, preset_id)` | Applies one of the 6 structural aesthetic presets (`MF_STYLE_LIQUID_GLASS`, `MF_STYLE_NEOBRUTALIST`, `MF_STYLE_CYBERPUNK_HUD`, `MF_STYLE_SWISS_MINIMAL`, `MF_STYLE_TACTILE_HARDWARE`, `MF_STYLE_HIGH_CONTRAST_AAA`) |
| `mf_dom_apply_theme_spec(dom, &spec)` | Injects any custom or morphed `MfThemeSpec` (e.g. interpolated with `mf_dom_style_lerp(&a, &b, t)`) and automatically updates `env.dark_mode` from `bg` luminance (`< 0.35`) |
| `mf_dom_apply_oklch_seed(dom, hue_deg, chroma, dark, base_preset)` | Synthesizes a WCAG-verified palette from `(hue_deg, chroma, dark)` keeping `base_preset`'s geometry, applies all 14 `--mf-*` tokens, **and** populates the 11-step perceptual tonal ramp `--mf-tone-50..--mf-tone-950` |

#### Injected CSS Custom Property Token Reference

| Token | Source | Usage Example |
|---|---|---|
| `--mf-bg` | `spec.bg` | App/viewport background |
| `--mf-surface` | `spec.surface` | Card / panel surface |
| `--mf-surface-alt` | `spec.elevated` | Raised panels, headers, hover wells |
| `--mf-accent` | `spec.accent` | Primary CTAs, active tabs, focus rings |
| `--mf-text` | `spec.text_primary` | High-contrast body & heading text |
| `--mf-text-muted` | `spec.text_muted` | Captions, metadata, placeholders |
| `--mf-border` | `spec.border` | Hairline or neobrutalist outlines |
| `--mf-success` | `spec.success` | Passing badges, positive deltas |
| `--mf-warning` | `spec.warning` | Caution indicators |
| `--mf-danger` | `spec.danger` | Destructive actions, error outlines |
| `--mf-radius-sm` | `spec.radius_sm` (px) | Badges, inputs, small chips |
| `--mf-radius-md` | `spec.radius_md` (px) | Cards, panels, buttons |
| `--mf-radius-lg` | `spec.radius_lg` (px) | Modals, hero sections |
| `--mf-border-width` | `spec.border_width` (px) | Crisp `1px` Glass vs `2.5px` Neobrutalist |
| `--mf-tone-50` … `--mf-tone-950` | `mf_oklch_tonal_ramp(hue, chroma)` | 11-step perceptual scale (`50, 100, 200, 300, 400, 500, 600, 700, 800, 900, 950`, set by `mf_dom_apply_oklch_seed`) |

### 5.3 Perceptual OKLCH Math & Live `<mf-color-wheel>` Theme Switching

```c
/* Verify APCA-W3 & WCAG 2.1 contrast and auto-adjust lightness if needed */
MfOklch accent = { 0.65f, 0.22f, 255.0f, 1.0f };
MfColor4 bg    = mf_dom_oklch_to_srgb((MfOklch){ 0.16f, 0.02f, 255.0f, 1.0f });
MfOklch safe   = mf_dom_oklch_ensure_contrast(accent, bg, 4.5f);
float   apca   = mf_dom_oklch_contrast_apca(mf_dom_oklch_to_srgb(safe), bg);
(void)apca;

/* Live theme re-skinning from <mf-color-wheel> drag events: */
static void on_wheel_change(MfDom *dom, MfDomEvent *evt, void *ud) {
    bool dark = *(const bool *)ud;
    /* evt->value_f32 carries the selected hue angle in degrees [0, 360) */
    mf_dom_apply_oklch_seed(dom, evt->value_f32, 0.22f, dark, MF_STYLE_LIQUID_GLASS);
}
```

---

## 6. Events, DOM Queries/Mutation, Reactive Signals, Chord Keymaps & VoiceOver

### 6.1 W3C Bubbling Events, CSS Selector Queries & Ergonomic DOM Mutation

`mf_dom_on` attaches pure C/Zig callbacks (`MfDomEventFn`) to any DOM node for any of the 12 `MfDomEventKind` events:

- Pointer: `MF_EVT_CLICK`, `MF_EVT_MOUSE_DOWN`, `MF_EVT_MOUSE_UP`, `MF_EVT_MOUSE_ENTER`, `MF_EVT_MOUSE_LEAVE`, `MF_EVT_HOVER`
- Focus & Controls: `MF_EVT_FOCUS`, `MF_EVT_BLUR`, `MF_EVT_INPUT`, `MF_EVT_CHANGE`
- Keyboard & Scroll: `MF_EVT_KEY_DOWN`, `MF_EVT_SCROLL`

Events bubble from `evt->target_id` up through ancestors (`evt->current_target_id`). Set `evt->stop_propagation = true` to halt bubbling or `evt->prevent_default = true` to cancel default control behavior.

You can also dispatch synthetic bubbling events directly from C/Zig or custom hosts using `mf_dom_emit` (used internally by `MFDomHost` to emit `MF_EVT_INPUT` when dragging `<mf-color-wheel>` hue or `<mf-split-pane>` ratios, and `MF_EVT_CHANGE` on `<mf-node-graph>` wiring or `<mf-modal>`/`<mf-drawer>` dismissal):

```c
/* Bubbles a synthetic MfDomEvent from target_id up through its ancestors.
 * Returns true if target_id is valid and live (sanitizes non-finite floats to 0). */
bool ok = mf_dom_emit(dom, target_id, MF_EVT_INPUT, ptr_x, ptr_y, value_f32, false);
```

Query, match, clone, replace subtrees, and scroll nodes using the full zero-GC selector & DOM mutation API:

| Function | Purpose |
|---|---|
| `mf_dom_query_selector(dom, selector)` / `mf_dom_query_selector_all(...)` | Full web-parity CSS selectors: `#id`, `.class`, `tag`, compound, descendant (`A B`) & direct-child (`A > B`) combinators, `[attr]` / `[attr="val"]`, `:first-child`, `:last-child`, `:nth-child(...)`, `:empty`, `:not(...)`, and comma lists |
| `mf_dom_matches(dom, node_id, selector)` | Returns `true` if `node_id` matches the full complex CSS selector |
| `mf_dom_closest(dom, node_id, selector)` | Walks from `node_id` up through ancestors and returns the nearest matching node (ideal for delegated click handlers!) |
| `mf_dom_clear_children(dom, node_id)` | Removes all children cleanly, firing nested attachment destructors and unbinding signals |
| `mf_dom_set_inner_html(dom, node_id, html, len)` / `mf_dom_set_inner_html_cstr` | Clears existing children/text of `node_id` and mounts fresh declarative HTML inside it |
| `mf_dom_clone_node(dom, node_id, deep)` | Zero-GC shallow/deep template clone (copies tag, classes, attrs, text, inline style, placeholder, control values; omits `id`, listeners, attachments, and signal bindings) |
| `mf_dom_scroll_into_view(dom, node_id)` | Adjusts the nearest scrollable ancestor's `scroll_x`/`scroll_y` so `node_id`'s `border_box` is cleanly visible inside the container's `content_box` |

```c
/* Event delegation with mf_dom_closest + dynamic subtree updates & template cloning */
static void on_list_click(MfDom *dom, MfDomEvent *evt, void *ud) {
    (void)ud;
    uint32_t row = mf_dom_closest(dom, evt->target_id, ".row-list > .row:not([disabled])");
    if (row != MF_DOM_INVALID) {
        mf_dom_scroll_into_view(dom, row);
    }
}

uint32_t list = mf_dom_get_by_id(dom, "items");
mf_dom_set_inner_html_cstr(dom, list,
    "<div class='row' data-role='tpl'><span>Template Item</span></div>");
uint32_t tpl = mf_dom_query_selector(dom, "#items > .row[data-role=\"tpl\"]");
for (int i = 0; i < 4; i++) {
    uint32_t copy = mf_dom_clone_node(dom, tpl, true);
    mf_dom_append_child(dom, list, copy);
}
```

### 6.2 Reactive Signal-to-DOM Bindings (`mf_dom_bind_signal_*` + `mf_dom_sync_signals`)

Bind reactive DAG signals (including computed derived signals) directly to DOM nodes with zero manual boilerplate and **dirty-only updates** (if a signal's version hasn't changed, the DOM stays clean and skips layout in ~4 ns):

```c
/* Create a budget-tracked reactive store and attach it to root for auto-cleanup */
MfSignalStore *store = mf_dom_signal_store_create();
mf_dom_set_node_data(dom, root, MF_DOM_TOOL_KIND_SIGNALS, store, mf_dom_signal_store_dtor);

MfSignalId gain_sig  = mf_dom_signal_create_f32(store, 0.75f);
MfSignalId muted_sig = mf_dom_signal_create_bool(store, false);

/* Bind directly to DOM text, slider/progress numeric value, and checkbox/switch state */
mf_dom_bind_signal_text(dom, mf_dom_get_by_id(dom, "gain-lbl"), store, gain_sig, "Gain: ", "x");
mf_dom_bind_signal_value(dom, mf_dom_get_by_id(dom, "gain-slider"), store, gain_sig);
mf_dom_bind_signal_checked(dom, mf_dom_get_by_id(dom, "mute-switch"), store, muted_sig);

/* Whenever app state mutates: */
mf_dom_signal_set_f32(store, gain_sig, 0.90f);
mf_dom_signal_flush(store);

/* Once per frame before layout (or [host syncSignals]): */
uint32_t updated = mf_dom_sync_signals(dom);
```

- Up to `MF_DOM_MAX_SIGNAL_BINDINGS = 64` simultaneous bindings per `MfDom`.
- Supports `i64`, `u64`, `f32`, `f64`, `bool`, and `bytes` signal kinds.
- Call `mf_dom_unbind_signals(dom, node_id)` to detach all bindings from a node; bindings are also automatically cleared on `mf_dom_remove_node` / `mf_dom_clear`.

### 6.3 Hierarchical Context-Scoped Chord Keymaps (`mf_dom_keymap_*`)

```c
MfKeymap km;
mf_dom_keymap_init(&km);
mf_dom_keymap_set_timeout(&km, 1200);

enum { ACT_SAVE = 1, ACT_SPLIT_V = 2 };
mf_dom_keymap_bind_single(&km, "global", mf_keystroke('s', MF_MOD_CMD), ACT_SAVE, "Save");
mf_dom_keymap_bind_chord(&km, "editor",
    mf_keystroke('k', MF_MOD_CMD),
    mf_keystroke('\\', MF_MOD_CMD),
    ACT_SPLIT_V, "Split Vertical");

uint32_t action = 0;
uint64_t now_ms = mf_dom_time_now_ns() / 1000000ULL;
MfKeymapDispatchResult res = mf_dom_keymap_dispatch(&km, "editor", stroke, now_ms, &action);
if (res == MF_KEYMAP_MATCHED && action == ACT_SPLIT_V) {
    /* perform command */
}
```

### 6.4 macOS VoiceOver Accessibility Sync (`mf_dom_sync_a11y`)

Sync your entire live visible DOM tree into `MfA11yTree` (wired to `MFMetalView.a11yTree` for native macOS VoiceOver) with one call:

```c
uint32_t synced = mf_dom_sync_a11y(dom, a11y_tree);
```

- **Stable IDs**: Every pushed `MfA11yNode` gets `id = (uint64_t)dom_node_id + 1`.
- **Automatic role mapping**: `<button>`/`<a>` → `BUTTON`, `<checkbox>`/`<switch>` → `TOGGLE`, `<slider>`/`<mf-color-wheel>` → `SLIDER`, `<input>`/`<textarea>`/`<mf-code-editor>` → `TEXT_FIELD`, `<progress>` → `PROGRESS`, `<mf-modal>`/`<mf-drawer>`/`<mf-palette>` → `DIALOG`, headings/text/badges/HUD/toast → `STATIC_TEXT`. Override any node via HTML `role="tab|dialog|button|slider|progressbar"`.
- **Label & help priority**: Label resolves `aria-label` → placeholder (for inputs) or text → `id` → tag name. Help text resolves `title` → `aria-description` → placeholder. `aria-selected="true"` sets `selected`.

---

## 7. Complete `<mf-*>` Native Element Catalog (All 18 Tags: `43..60`)

### 7.1 Zero-Bloat 32-Slot Node Attachment Registry (`mf_dom_set_node_data`)

To keep `DomNode` strictly at **152 bytes** with zero wasted memory on ordinary HTML tags, heavy native tool instances (canvas, node-graph, code editor, SVG doc, XPBD world, particle/ripple pools, signal store, BVH) attach through a compact 32-slot registry on `MfDom` (`MF_DOM_MAX_ATTACHMENTS = 32`):

```c
typedef void (*MfDomNodeDataDtorFn)(void *ptr);

bool     mf_dom_set_node_data(MfDom *dom, uint32_t node_id, uint32_t kind,
                              void *ptr, MfDomNodeDataDtorFn dtor);
void    *mf_dom_get_node_data(const MfDom *dom, uint32_t node_id, uint32_t kind);
uint32_t mf_dom_get_node_data_kind(const MfDom *dom, uint32_t node_id);
```

- **Strict zero-leak lifetime**: Passing a `MfDomToolKind` enum constant and its matching ISO-C UB-free `mf_dom_*_dtor` guarantees `dtor(old_ptr)` runs automatically on overwrite, detach (`ptr == NULL`), `mf_dom_remove_node` (including recursive subtrees), `mf_dom_clear`, and `mf_dom_destroy`.
- **Type-safe lookup**: Passing `kind != 0` to `mf_dom_get_node_data` returns `NULL` on type mismatch (pass `kind == 0` to match any attached tool).
- **Lazy auto-creation in `MFDomHost`**: Many `<mf-*>` elements work immediately from pure HTML with zero C setup — `MFDomHost` lazily allocates and attaches the backing tool on first render/interaction and cleans it up automatically when the node or host is destroyed. You can also pre-create and attach your own instance when you want full programmatic control.

| `MfDomToolKind` | Value | Factory / Destroy | `MfDomNodeDataDtorFn` |
|---|---|---|---|
| `MF_DOM_TOOL_KIND_NONE` | `0` | — | — |
| `MF_DOM_TOOL_KIND_CANVAS` | `1` | `mf_dom_canvas_create` / `destroy` | `mf_dom_canvas_dtor` |
| `MF_DOM_TOOL_KIND_GRAPH` | `2` | `mf_dom_graph_create` / `destroy` | `mf_dom_graph_dtor` |
| `MF_DOM_TOOL_KIND_EDITOR` | `3` | `mf_dom_editor_create` / `destroy` | `mf_dom_editor_dtor` |
| `MF_DOM_TOOL_KIND_SVG` | `4` | `mf_dom_svg_doc_create` / `destroy` | `mf_dom_svg_doc_dtor` |
| `MF_DOM_TOOL_KIND_XPBD` | `5` | `mf_dom_xpbd_create` / `destroy` | `mf_dom_xpbd_dtor` |
| `MF_DOM_TOOL_KIND_PARTICLES` | `6` | `mf_dom_particles_create` / `destroy` | `mf_dom_particles_dtor` |
| `MF_DOM_TOOL_KIND_RIPPLES` | `7` | `mf_dom_ripples_create` / `destroy` | `mf_dom_ripples_dtor` |
| `MF_DOM_TOOL_KIND_SIGNALS` | `8` | `mf_dom_signal_store_create` / `destroy` | `mf_dom_signal_store_dtor` |
| `MF_DOM_TOOL_KIND_BVH` | `9` | `mf_dom_bvh_create` / `destroy` | `mf_dom_bvh_dtor` |

### 7.2 At-a-Glance Summary Table (Tags `43..60`)

| Tag ID | `MfDomTag` Enum | HTML Tag | Void / Self-Closing | Focusable | A11y Role | Default Display / Min Size | Attachment Kind |
|---:|---|---|---|---|---|---|---|
| `43` | `MF_TAG_MF_SVG` | `<mf-svg>` | Yes (void ok) | No | `group` | `inline-block`, `24×24` | `SVG` (optional) |
| `44` | `MF_TAG_MF_CANVAS` | `<mf-canvas>` | `<mf-canvas></mf-canvas>` | Yes | `group` | `block`, `160×120`, crosshair | `CANVAS` |
| `45` | `MF_TAG_MF_CHART` | `<mf-chart>` | Yes (void ok) | No | `group` | `block`, `160×120` | — (host data/attr) |
| `46` | `MF_TAG_MF_SPECTRUM` | `<mf-spectrum>` | Yes (void ok) | No | `group` | `block`, `120×80` | — (live audio FFT) |
| `47` | `MF_TAG_MF_OSCILLOSCOPE` | `<mf-oscilloscope>` | Yes (void ok) | No | `group` | `block`, `120×80` | — (live audio scope) |
| `48` | `MF_TAG_MF_NODE_GRAPH` | `<mf-node-graph>` | `<mf-node-graph></mf-node-graph>` | Yes | `group` | `block`, `200×160`, grab | `GRAPH` |
| `49` | `MF_TAG_MF_CODE_EDITOR` | `<mf-code-editor>` | Container (text seed) | Yes | `text_field` | `block`, `200×140`, mono | `EDITOR` |
| `50` | `MF_TAG_MF_COLOR_WHEEL` | `<mf-color-wheel>` | Yes (void ok) | Yes | `slider` | `inline-block`, `160×160`, pill | — (value = hue) |
| `51` | `MF_TAG_MF_XPBD` | `<mf-xpbd>` | Container | No | `group` | `block`, `160×120`, relative | `XPBD` |
| `52` | `MF_TAG_MF_PARTICLES` | `<mf-particles>` | Container | No | `group` | `block`, `120×80`, `pointer-events:none` | `PARTICLES` / `RIPPLES` |
| `53` | `MF_TAG_MF_SPLIT_PANE` | `<mf-split-pane>` | Container (2 children) | No | `group` | `grid` (`1fr 1fr`, `6px` gap) | — |
| `54` | `MF_TAG_MF_VIRTUAL_LIST` | `<mf-virtual-list>` | Container | Yes | `group` | `block`, `120×120`, `overflow-y:auto` | — (host callback) |
| `55` | `MF_TAG_MF_PERF_HUD` | `<mf-perf-hud>` | Container / `/>` | No | `static_text` | `inline-block`, `140×40`, mono | — |
| `56` | `MF_TAG_MF_SAFETY_BADGE` | `<mf-safety-badge>` | Container / `/>` | No | `static_text` | `inline-block`, `min-h:24`, pill | — |
| `57` | `MF_TAG_MF_MODAL` | `<mf-modal>` | Container | No | `dialog` | `grid`, `fixed`, `z:1000` | — |
| `58` | `MF_TAG_MF_DRAWER` | `<mf-drawer>` | Container | No | `dialog` | `grid`, `fixed`, `z:900` | — |
| `59` | `MF_TAG_MF_TOAST` | `<mf-toast>` | Container | No | `static_text` | `inline-block`, `fixed`, `z:1100` | — |
| `60` | `MF_TAG_MF_PALETTE` | `<mf-palette>` | Container | Yes | `dialog` | `grid`, `fixed`, `z:1200` | — |

> **Tip on self-closing tags**: Any element works with explicit closing tags (`<mf-canvas></mf-canvas>`) or XML self-closing syntax (`<mf-canvas />`). Five leaf elements (`<mf-svg>`, `<mf-chart>`, `<mf-spectrum>`, `<mf-oscilloscope>`, `<mf-color-wheel>`) are also recognized as HTML void tags even without a trailing `/`.

---

### 7.3 Detailed Element Cookbook

#### 1. `<mf-svg>` (`MF_TAG_MF_SVG = 43`) — Zero-Alloc Vector Icon & SVG Renderer
- **HTML**:
  ```html
  <mf-svg icon="sparkles" stroke-width="2" style="width: 28px; height: 28px; color: var(--mf-accent);" />
  <mf-svg path="M4 12 L10 18 L20 6" viewbox="0 0 24 24" stroke-width="2.2" />
  ```
- **Attributes**: `icon` (any of the 32 built-in icon names — case-insensitive, `-` or `_` interchangeable: `play`, `pause`, `stop`, `search`, `settings`, `folder`, `file`, `terminal`, `code`, `chart`, `waveform`, `volume`, `mute`, `lock`, `check`, `alert`, `close`, `plus`, `minus`, `chevron-right`, `chevron-down`, `star`, `heart`, `bolt`, `layers`, `sliders`, `download`, `upload`, `sun`, `moon`, `graph`, `sparkles`), `path` + optional `viewbox` (`"0 0 24 24"`), `stroke-width`, `fill`, `stroke`.
- **Custom SVG Document Attachment (C)**:
  ```c
  MfSvgDoc *doc = mf_dom_svg_doc_create();
  mf_dom_svg_parse_doc_cstr("<svg viewBox='0 0 64 64'><circle cx='32' cy='32' r='24' fill='#38bdf8'/></svg>", doc);
  mf_dom_set_node_data(dom, svg_id, MF_DOM_TOOL_KIND_SVG, doc, mf_dom_svg_doc_dtor);
  ```

#### 2. `<mf-canvas>` (`MF_TAG_MF_CANVAS = 44`) — Infinite-Zoom Native GPU Drawing Canvas
- **HTML**:
  ```html
  <mf-canvas id="draw" grid="true" style="height: 360px;"></mf-canvas>
  ```
- **Attributes & Behavior**: `grid="true|false"`, live synced `tool="pen|marker|glow|line|rect|ellipse|arrow|eraser|pan"`, `color`, and `brush-size`. Supports Force Touch pressure & velocity-pressure ink strokes, single-click dot stamping, infinite scroll-wheel & trackpad pinch-to-zoom (`handleMagnify:at:`, `0.05×..64×`), pan, 8 layers, and click-focused `Cmd+Z` / `Shift+Cmd+Z` O(1) undo/redo, tessellated into a single Metal draw call.
- **C Attachment (DOM-owned)** & **`MFDomHost` Borrow**:
  ```c
  /* Option A (DOM-owned, zero-leak): DOM destroys `cv` automatically */
  MfCanvas *cv = mf_dom_canvas_create();
  mf_dom_canvas_seed_demo(cv);
  mf_dom_canvas_set_tool(cv, MF_CANVAS_TOOL_PEN);
  mf_dom_canvas_set_color(cv, 0.35f, 0.78f, 1.0f, 1.0f);
  mf_dom_canvas_set_brush_size(cv, 5.0f);
  mf_dom_set_node_data(dom, mf_dom_get_by_id(dom, "draw"),
                       MF_DOM_TOOL_KIND_CANVAS, cv, mf_dom_canvas_dtor);
  ```
  ```objc
  /* Option B (non-owning borrow in MFDomHost — pass NULL to detach; caller owns `cv`) */
  [host attachCanvas:cv forNodeId:mf_dom_get_by_id(host.dom, "draw")];
  ```

#### 3. `<mf-chart>` (`MF_TAG_MF_CHART = 45`) — GPU Line, Sparkline, Bar, Candlestick & Donut Charts
- **HTML**:
  ```html
  <mf-chart id="spark" type="sparkline" data="12,28,22,45,39,68,61,84" fill="true" style="height: 110px;" />
  <mf-chart id="pie"   type="donut"     data="42,26,18,14" inner-ratio="0.62" style="height: 160px;" />
  <mf-chart id="bars"  type="bar"       data="18,34,29,52,44,61" style="height: 140px;" />
  <mf-chart id="line"  type="line"      data="10,24,19,38,42,55" title="Throughput" style="height: 160px;" />
  ```
- **Attributes & Behavior**: `type="line|sparkline|bar|donut|candlestick"`, inline comma-separated `data="..."`, `title`, `fill="true|false"`, `inner-ratio`. For rich multi-series, candlestick, or 1M-point LTTB-downsampled datasets (`mf_dom_chart_lttb`), bind directly via `MFDomHost` (DOM-owned storage cleaned up automatically via `mf_dom_set_node_data` + dtor):
  ```objc
  const float vals[] = { 12, 28, 22, 45, 39, 68, 61, 84 };
  MfDomChartSeries ser = { "Latency", vals, 8, (simd_float4){0.35f, 0.78f, 1.0f, 1.0f}, true };
  [host setChartLineSeries:&ser count:1 forNodeId:mf_dom_get_by_id(host.dom, "line")];

  MfDomDonutItem items[] = {
      { "GPU", 42.0f, (simd_float4){0.35f, 0.78f, 1.0f, 1.0f} },
      { "CPU", 26.0f, (simd_float4){0.52f, 0.85f, 0.55f, 1.0f} },
  };
  [host setChartDonut:items count:2 innerRatio:0.62f forNodeId:mf_dom_get_by_id(host.dom, "pie")];
  [host setChartSparkline:vals count:8 color:(simd_float4){0.35f, 0.78f, 1.0f, 1.0f} fillArea:YES
                forNodeId:mf_dom_get_by_id(host.dom, "spark")];
  [host setChartCandles:ohlcBars count:barCount forNodeId:candlesId];
  [host setChartBars:vals labels:barLabels count:6 color:(simd_float4){0.98f, 0.68f, 0.28f, 1.0f}
           forNodeId:mf_dom_get_by_id(host.dom, "bars")];
  ```

#### 4. `<mf-spectrum>` (`MF_TAG_MF_SPECTRUM = 46`) — Live Real-Time Audio FFT Spectrum Analyzer
- **HTML**:
  ```html
  <mf-spectrum id="fft" style="height: 110px;" />
  ```
- **Behavior**: Reads the live lock-free audio scope through `mf_dom_audio_get_spectrum(linear, db, 256)` and renders smooth GPU frequency bars (with a clean baseline when silent). Play audio via `mf_dom_audio_play_pluck` / `mf_dom_audio_play_fm` / `mf_dom_audio_play_pad` to animate immediately.

#### 5. `<mf-oscilloscope>` (`MF_TAG_MF_OSCILLOSCOPE = 47`) — Live Real-Time Audio Waveform Scope
- **HTML**:
  ```html
  <mf-oscilloscope id="scope" style="height: 110px;" />
  ```
- **Behavior**: Samples the 256-sample lock-free stereo output tap (`mf_dom_audio_get_scope`) and renders an antialiased GPU vector waveform trace with peak VU telemetry.

#### 6. `<mf-node-graph>` (`MF_TAG_MF_NODE_GRAPH = 48`) — Interactive Cycle-Guarded DAG Node-Graph
- **HTML**:
  ```html
  <mf-node-graph id="dag" style="height: 300px;"></mf-node-graph>
  ```
- **Behavior**: Renders bounded DAG nodes (up to 128), typed input/output ports (up to 256), and smooth cubic Bezier wires (`mf_dom_graph_sample_wire`). Supports interactive node dragging AND bidirectional port-to-port wire dragging with a smooth curved Bezier preview wire, compatible port snap highlight, cycle-free edge commit (`mf_dom_graph_add_edge`), and `MF_EVT_CHANGE` emission.
- **C Attachment (DOM-owned)** or **`MFDomHost` Borrow (`attachNodeGraph:forNodeId:`)**:
  ```c
  MfNodeGraph *g = mf_dom_graph_create();
  int32_t n0 = mf_dom_graph_add_node(g, 24, 40, 120, 64, 1);
  int32_t n1 = mf_dom_graph_add_node(g, 220, 90, 120, 64, 2);
  int32_t p_out = mf_dom_graph_add_port(g, (uint32_t)n0, MF_PORT_OUTPUT, 1, 120, 32);
  int32_t p_in  = mf_dom_graph_add_port(g, (uint32_t)n1, MF_PORT_INPUT,  1,   0, 32);
  mf_dom_graph_add_edge(g, (uint32_t)p_out, (uint32_t)p_in);
  mf_dom_set_node_data(dom, mf_dom_get_by_id(dom, "dag"),
                       MF_DOM_TOOL_KIND_GRAPH, g, mf_dom_graph_dtor);
  ```

#### 7. `<mf-code-editor>` (`MF_TAG_MF_CODE_EDITOR = 49`) — Gap-Buffer Code Editor & 5-Language Highlighter
- **HTML**:
  ```html
  <mf-code-editor id="code" lang="zig" style="height: 240px;">
  const mf = @import("metalforge");
  pub fn main() void {}
  </mf-code-editor>
  ```
- **Attributes & Behavior**: `lang="zig|c|objc|metal|json|md|plain"`. Automatically seeds a lazy `MfTextBuffer` from the element's text content, draws line-number gutter, syntax-highlighted tokens (`mf_dom_editor_tokenize_line`), click/drag caret & selection rendering, Left/Right/Up/Down + Home/End + `Cmd+Arrow` navigation, `Cmd+Z`/`Shift+Cmd+Z` undo/redo, `Cmd+A`/`C`/`X`/`V` clipboard, caret auto-scroll, and smooth momentum vertical scrolling with overlay scrollbar.
- **C Attachment (DOM-owned)** or **`MFDomHost` Borrow (`attachCodeEditor:lang:forNodeId:`)**:
  ```c
  MfTextBuffer *tb = mf_dom_editor_create(65536);
  mf_dom_editor_set_text_cstr(tb, "int main(void) { return 0; }\n");
  mf_dom_set_node_data(dom, mf_dom_get_by_id(dom, "code"),
                       MF_DOM_TOOL_KIND_EDITOR, tb, mf_dom_editor_dtor);
  ```

#### 8. `<mf-color-wheel>` (`MF_TAG_MF_COLOR_WHEEL = 50`) — Analytical GPU Mode 15 OKLCH Color Wheel
- **HTML**:
  ```html
  <mf-color-wheel id="picker" lightness="0.72" chroma="0.22" hue="255" wheel-style="0" />
  ```
- **Attributes & Behavior**: `lightness` (`0..1`), `chroma` (`0..0.35`), `hue` (`0..360`), `wheel-style` (`0` = full Hue-Chroma disc, `1` = hue ring + inner swatch, `2` = annular hue ring). Rendered in a single Metal SDF quad (`MF_MAT_OKLCH_WHEEL`). Clicking/dragging updates the node's `value_f32` (hue in degrees) and `hue`/`chroma` attributes, and emits a bubbling `MF_EVT_INPUT` via `mf_dom_emit` with `event->value_f32 == hue`.

#### 9. `<mf-xpbd>` (`MF_TAG_MF_XPBD = 51`) — Interactive 2D XPBD Elastic Physics Stage
- **HTML**:
  ```html
  <mf-xpbd id="rope" links="10" style="height: 200px;"></mf-xpbd>
  ```
- **Attributes & Behavior**: `links` (default chain body count), `gravity`. Lazily creates and steps an `MfXpbdWorld` chain at `dt`, renders constraints/particles/pins, and applies impulses on pointer clicks/drags (`mf_dom_xpbd_impulse`). You can also attach a DOM-owned `MfXpbdWorld` via `MF_DOM_TOOL_KIND_XPBD` + `mf_dom_xpbd_dtor` or borrow an external one via `[host attachXpbd:world forNodeId:ropeId]`.

#### 10. `<mf-particles>` (`MF_TAG_MF_PARTICLES = 52`) — GPU Particle, Confetti & Ripple Overlay Stage
- **HTML**:
  ```html
  <mf-particles id="fx" style="height: 160px; pointer-events: auto;"></mf-particles>
  ```
- **Behavior**: Note the UA default sets `pointer-events: none` so `<mf-particles>` can safely overlay any UI without blocking clicks; set `style="pointer-events: auto;"` to make it an interactive click-to-burst stage. Trigger bursts directly in Objective-C with `[host spawnParticlesAt:(simd_float2){x, y} forNodeId:fxId confetti:YES]` and `[host spawnRippleAt:(simd_float2){x, y} forNodeId:fxId]`, or borrow external pools with `[host attachParticles:parts ripples:rips forNodeId:fxId]`.

#### 11. `<mf-split-pane>` (`MF_TAG_MF_SPLIT_PANE = 53`) — Resizable 2-Pane Split Container
- **HTML**:
  ```html
  <mf-split-pane direction="horizontal" ratio="0.35" style="height: 360px;">
    <aside>Left Pane</aside>
    <main>Right Pane</main>
  </mf-split-pane>
  ```
- **Attributes & Behavior**: `direction="horizontal|vertical"`, `ratio="0.1..0.9"`. Renders a tactile grab handle between its first two child elements, adjusts the CSS Grid track ratio and `value_f32` live while dragging, and emits a bubbling `MF_EVT_INPUT` via `mf_dom_emit` with `event->value_f32 == ratio`.

#### 12. `<mf-virtual-list>` (`MF_TAG_MF_VIRTUAL_LIST = 54`) — O(1) Million-Row Virtualized List
- **HTML**:
  ```html
  <mf-virtual-list id="logs" row-height="30" item-count="100000" style="height: 280px;"></mf-virtual-list>
  ```
- **Attributes & Behavior**: `row-height` (logical px), `item-count`. Uses `mf_dom_vlist_visible_range` to draw only the visible window plus overscan — zero DOM nodes created per row. Supply custom row rendering via `MFDomHost` (DOM-owned block, or omit for the built-in alternating striped row fallback):
  ```objc
  [host setVirtualListRenderer:^(MFMetalContext *ctx, uint32_t rowIndex,
                                 simd_float4 rowRect, BOOL hovered, BOOL selected) {
      NSString *label = [NSString stringWithFormat:@"Event #%u", rowIndex];
      [ctx drawText:label x:rowRect.x + 12.0f y:rowRect.y + 8.0f align:MF_ALIGN_LEFT
               font:MF_FONT_MONO size:12.0f bold:selected
              color:(simd_float4){0.92f, 0.95f, 1.0f, 1.0f} alpha:1.0f
               clip:rowRect overlay:NO];
  } forNodeId:mf_dom_get_by_id(host.dom, "logs")];
  ```

#### 13. `<mf-perf-hud>` (`MF_TAG_MF_PERF_HUD = 55`) — Live GPU / CPU / Memory Telemetry HUD
- **HTML**:
  ```html
  <mf-perf-hud style="position: fixed; bottom: 12px; right: 12px; z-index: 500;" />
  ```
- **Behavior**: Displays live frame time, FPS, DOM layout microseconds (`host.lastLayoutUs`), draw call count, and resident `mf_dom_memory_bytes(dom)` in tabular monospace figures.

#### 14. `<mf-safety-badge>` (`MF_TAG_MF_SAFETY_BADGE = 56`) — Live Zero-Leak & Zero-Fault Safety Pill
- **HTML**:
  ```html
  <mf-safety-badge />
  ```
- **Behavior**: Reads global lock-free `mf_dom_safety_stats()` and `MFMetalContext.stats.unbalancedClipPops`, rendering a live status pill (`0 leaks · 0 faults · 0 unbalanced` in green, shifting to warning/danger if any guard triggers).

#### 15. `<mf-modal>` (`MF_TAG_MF_MODAL = 57`) — Fixed Z-1000 Modal Dialog Overlay
- **HTML**:
  ```html
  <mf-modal id="confirm" open="true" style="top: 120px; left: 260px; width: 420px;">
    <h3>Export Project?</h3>
    <p>Writes atomic SVG + WAV bundle to disk.</p>
    <button id="close-modal">Done</button>
  </mf-modal>
  ```
- **Attributes & Behavior**: Fixed `z-index: 1000`, `role="dialog"`, squircle corners. Toggle visibility cleanly via `mf_dom_set_attr(dom, id, "open", "true"|"false")` or `mf_dom_remove_attr(dom, id, "open")` (draws backdrop scrim when open). Pressing `Escape` or clicking the dimmed backdrop scrim automatically closes the modal (`open="false"`, `visibility: hidden`) and emits `MF_EVT_CHANGE`.

#### 16. `<mf-drawer>` (`MF_TAG_MF_DRAWER = 58`) — Fixed Z-900 Slide-Over Inspector Drawer
- **HTML**:
  ```html
  <mf-drawer id="inspector" side="right" open="true" style="top: 0; right: 0; bottom: 0; width: 320px;">
    <h3>Inspector</h3>
  </mf-drawer>
  ```
- **Attributes & Behavior**: Fixed `z-index: 900`, `role="dialog"`, `side="left|right|bottom"`, `open="true|false"`. Combine with `mf_dom_spring_transition(dom, id, "transform", 28.0f, 0.88f)` for spring slide-in motion. Pressing `Escape` or clicking the dimmed backdrop scrim closes the drawer cleanly and emits `MF_EVT_CHANGE`.

#### 17. `<mf-toast>` (`MF_TAG_MF_TOAST = 59`) — Fixed Z-1100 Non-Blocking Toast Banner
- **HTML**:
  ```html
  <mf-toast id="toasts" style="bottom: 18px; right: 18px;"></mf-toast>
  ```
- **Behavior**: Fixed `z-index: 1100`. Displays either its own declarative text or timed toast notifications pushed via `[host pushToast:@"Exported SVG" accentHex:0x22C55E duration:2.5f]`.

#### 18. `<mf-palette>` (`MF_TAG_MF_PALETTE = 60`) — Fixed Z-1200 Spotlight Command Palette (`⌘K`)
- **HTML**:
  ```html
  <mf-palette id="cmdk" open="false" placeholder="Jump to command…" style="top: 80px; left: 280px; width: 480px;">
  </mf-palette>
  ```
- **Attributes & Behavior**: Fixed `z-index: 1200`, focusable, `role="dialog"`, `open="true|false"`, `placeholder`. Bind commands with `[host setPaletteItems:items count:n onExecute:^(int idx){ ... } forNodeId:cmdkId]` (ARC-safe & DOM-owned; freed automatically) for instant Spotlight fuzzy-search typing, `Up`/`Down`/`Enter`/`Escape` keyboard control, and row-click execution.

### 7.4 `MFDomHost` Native Scroll Physics, Auto-Cursor & Objective-C Helper Summary (`include/mf_dom_metal.h`)

`include/mf_dom_metal.h` includes `mf_dom_tools.h` and brings full native macOS ergonomics and high-level Objective-C helpers to every DOM app:

- **Native macOS Momentum Scroll Physics (16-slot `MfScrollPhysics` pool)**: Smoothly tracks `<scroll>`, `overflow: scroll|auto`, `<mf-virtual-list>`, and `<mf-code-editor>` containers. Trackpad gestures (`NSEventPhase` + `momentumPhase`) track 1:1 with zero scroll-fighting plus rubber-band edge elasticity and scrollbar thumb squish; discrete mouse wheels apply immediate delta + smooth exponential momentum via `mf_scroll_impulse`/`mf_scroll_step`, settling cleanly back to **0% idle CPU/GPU**.
- **Automatic macOS Cursor Adaptation (`host.activeCursor` / `mf_cursor_set`)**: Reads computed CSS `cursor` on hovered nodes (automatically inferring `pointer` for buttons/links/switches/sliders/color-wheel, `text` for inputs/textareas/code-editor, `ew-resize`/`ns-resize` for `<mf-split-pane>` dividers, `crosshair`/`grab`/`grabbing` for `<mf-canvas>` and `<mf-node-graph>`, and `not-allowed` for disabled controls). Updates only on change and restores `MF_CURSOR_ARROW` on pointer leave, `resetDocument`, and `dealloc`.
- **Ownership contract**: All `attach*` methods (`attachCanvas:forNodeId:`, `attachCodeEditor:lang:forNodeId:`, `attachNodeGraph:forNodeId:`, `attachXpbd:forNodeId:`, `attachParticles:ripples:forNodeId:`) are **non-owning borrows** (pass `NULL` to detach; the caller owns and frees the underlying C tool, or attaches it directly via `mf_dom_set_node_data(..., dtor)` for DOM-owned teardown). Lazy auto-created `<mf-*>` tools, all `setChart*` datasets, `setVirtualListRenderer:`, and `setPaletteItems:count:onExecute:forNodeId:` are **DOM-owned** via `mf_dom_set_node_data` + dtors for strict zero-leak cleanup.

| Category | Exact Objective-C Signatures on `MFDomHost` |
|---|---|
| **Themes & Toasts** | `- (BOOL)applyThemePreset:(MfStylePresetId)preset;`<br>`- (BOOL)applyOklchSeedHue:(float)hueDeg chroma:(float)chroma dark:(BOOL)dark basePreset:(MfStylePresetId)basePreset;`<br>`- (void)pushToast:(NSString *)message accentHex:(uint32_t)accentHex duration:(float)durationSec;` |
| **Signals, A11y & Cursor** | `@property (nonatomic, readonly) MfCssCursor activeCursor;`<br>`- (uint32_t)syncSignals;`<br>`- (uint32_t)syncAccessibilityToTree:(MfA11yTree *)tree;` |
| **Tool Borrows (Non-Owning)** | `- (BOOL)attachCanvas:(MfCanvas *)canvas forNodeId:(uint32_t)nodeId;`<br>`- (BOOL)attachCodeEditor:(MfTextBuffer *)buffer lang:(MfSyntaxLang)lang forNodeId:(uint32_t)nodeId;`<br>`- (BOOL)attachNodeGraph:(MfNodeGraph *)graph forNodeId:(uint32_t)nodeId;`<br>`- (BOOL)attachXpbd:(MfXpbdWorld *)world forNodeId:(uint32_t)nodeId;`<br>`- (BOOL)attachParticles:(MfParticlePool *)particles ripples:(MfRipplePool *)ripples forNodeId:(uint32_t)nodeId;` |
| **Charts (DOM-Owned)** | `- (BOOL)setChartLineSeries:(const MfDomChartSeries *)series count:(uint32_t)count forNodeId:(uint32_t)nodeId;`<br>`- (BOOL)setChartDonut:(const MfDomDonutItem *)items count:(uint32_t)count innerRatio:(float)innerRatio forNodeId:(uint32_t)nodeId;`<br>`- (BOOL)setChartSparkline:(const float *)values count:(uint32_t)count color:(simd_float4)color fillArea:(BOOL)fillArea forNodeId:(uint32_t)nodeId;`<br>`- (BOOL)setChartCandles:(const MfOhlcBar *)candles count:(uint32_t)count forNodeId:(uint32_t)nodeId;`<br>`- (BOOL)setChartBars:(const float *)values labels:(const char *const *)labels count:(uint32_t)count color:(simd_float4)color forNodeId:(uint32_t)nodeId;` |
| **Virtual List, Palette & FX** | `- (BOOL)setVirtualListRenderer:(MFDomVirtualListRowBlock)renderer forNodeId:(uint32_t)nodeId;`<br>`- (BOOL)setPaletteItems:(const MfCommandItem *)items count:(uint32_t)count onExecute:(void (^)(int index))block forNodeId:(uint32_t)nodeId;`<br>`- (BOOL)spawnParticlesAt:(simd_float2)pos forNodeId:(uint32_t)nodeId confetti:(BOOL)confetti;`<br>`- (BOOL)spawnRippleAt:(simd_float2)pos forNodeId:(uint32_t)nodeId;` |
| **Force Touch & Pinch Input** | `- (BOOL)handleMouseDownAt:(NSPoint)pt pressure:(float)pressure;`<br>`- (BOOL)handleMouseDraggedAt:(NSPoint)pt pressure:(float)pressure;`<br>`- (BOOL)handleMagnify:(CGFloat)magnification at:(NSPoint)pt;` |

---

## 8. Unified `mf_dom_*` Native Tool Reference (All 287 Tool APIs)

Every MetalForge native subsystem is reachable under `mf_dom_*` via [`include/mf_dom_tools.h`](../include/mf_dom_tools.h). All 9 heap-backed factories (`bvh`, `xpbd`, `particles`, `ripples`, `canvas`, `graph`, `editor`, `svg_doc`, `signal_store`) track allocations in `mf_mem_budget` and provide matching `mf_dom_*_dtor` callbacks for `mf_dom_set_node_data`.

### 8.1 Spatial Index — 2D BVH Built Directly From Live DOM (`8` fns + `dtor`)

Index all visible DOM elements into a cache-friendly 24-byte preorder 2D BVH (`22.2 µs` build / `72 ns` rect query / `115 ns` raycast) for marquee selection, custom lasso hit-testing, or raycast line-of-sight queries:

```c
MfBvh2D *bvh = mf_dom_bvh_create();
mf_dom_set_node_data(dom, root, MF_DOM_TOOL_KIND_BVH, bvh, mf_dom_bvh_dtor);

/* Index live border_box rects (or use mf_dom_bvh_build_from_dom_visual for transformed bounds) */
uint32_t indexed = mf_dom_bvh_build_from_dom(dom, bvh);

uint32_t hits[32];
uint32_t n = mf_dom_bvh_query_rect(bvh, (MfRect){ 100, 100, 260, 180 }, hits, 32);

uint32_t hit_dom_id = MF_DOM_INVALID;
float    hit_t = 0.0f;
if (mf_dom_bvh_raycast(bvh, 0.0f, 120.0f, 1.0f, 0.0f, 1000.0f, &hit_dom_id, &hit_t)) {
    /* hit_dom_id is directly a live MfDom node_id! */
}
```

- **APIs**: `mf_dom_bvh_create`, `mf_dom_bvh_destroy`, `mf_dom_bvh_dtor`, `mf_dom_bvh_build_from_dom`, `mf_dom_bvh_build_from_dom_visual`, `mf_dom_bvh_build`, `mf_dom_bvh_query_rect`, `mf_dom_bvh_raycast`, `mf_dom_bvh_item_count`.

### 8.2 Physics & Motion Effects (`24` fns + `3` dtors)

- **XPBD (`10` + `dtor`)**: `mf_dom_xpbd_create`, `destroy`, `dtor`, `reset_chain`, `impulse`, `step`, `sync_nodes`, `add_particle`, `add_constraint`, `set_bounds`, `pin`.
- **Particles (`6` + `dtor`)**: `mf_dom_particles_create`, `destroy`, `dtor`, `burst`, `confetti`, `step`, `active_count`.
- **Ripples (`5` + `dtor`)**: `mf_dom_ripples_create`, `destroy`, `dtor`, `spawn`, `step`, `active_count`.
- **Shake (`3`)**: `mf_dom_shake_trigger`, `step`, `apply_node`.

### 8.3 Pro Audio DSP, Instruments, FX Rack, SampleBank & Live Spectrum (`27` fns)

```c
mf_dom_audio_init(); /* Optional CoreAudio 48kHz live output */
mf_dom_audio_set_eq(2.0f, 0.0f, 3.0f);
mf_dom_audio_set_reverb(0.72f, 0.35f, 0.25f);
mf_dom_audio_set_delay(220.0f, 0.35f, 0.18f);
mf_dom_audio_set_compressor(-12.0f, 4.0f, 8.0f, 90.0f, 2.0f);
mf_dom_audio_play_pluck(60.0f, 0.25f, 0.75f, -0.2f, 0.6f);

float linear[129], db[129], scope[256], pk_l, pk_r;
uint32_t bins = mf_dom_audio_get_spectrum(linear, db, 256); /* 129 bins */
uint32_t n    = mf_dom_audio_get_scope(scope, 256, &pk_l, &pk_r);
```

- **Lifecycle & Global**: `mf_dom_audio_init`, `shutdown`, `set_master_gain`, `set_muted`, `is_muted`, `reset_voices`, `render_offline`.
- **Instruments & SFX**: `mf_dom_audio_play_tone`, `play_pluck`, `play_fm`, `play_pad`, `play_sfx`, `play_note`.
- **Mixer & FX Rack**: `mf_dom_audio_set_eq`, `set_reverb`, `set_delay`, `set_compressor`, `set_bus_gain`, `bus_meter`.
- **SampleBank & Live Analysis**: `mf_dom_audio_load_wav`, `play_sample`, `stop_sample`, `sample_is_valid`, `sample_pool_free_frames`, `generate_demo_wav`, `get_scope`, `get_spectrum`.

### 8.4 Vector SVG (`10` fns + `dtor`)

- **APIs**: `mf_dom_svg_doc_create`, `doc_destroy`, `doc_dtor`, `parse_doc`, `parse_doc_cstr`, `parse_path`, `icon_id` (case-insensitive `-`/`_` normalized lookup for all 32 built-in icons), `builtin_icon`, `tessellate`, `triangulate`, `shape_flatten`.

### 8.5 GPU Drawing Canvas (`18` fns + `dtor`)

- **APIs**: `mf_dom_canvas_create`, `destroy`, `dtor`, `set_tool`, `set_color`, `set_brush_size`, `stroke_begin`, `stroke_point`, `stroke_end`, `undo`, `redo`, `clear`, `seed_demo`, `stroke_count`, `zoom_at`, `pan_by`, `reset_view`, `tessellate_visible`, `export_svg` (supports `out_buf == NULL` dry-run byte length query).

### 8.6 Charts, LTTB Downsampling & Radix-2 Real FFT (`6` fns)

- **APIs**: `mf_dom_chart_lttb` (1M → 1k pts in `1.19 ms`), `mf_dom_chart_fft` (1024-pt real FFT in `5.18 µs`), `mf_dom_chart_nice_ticks`, `mf_dom_chart_hit_series`, `mf_dom_chart_donut_slices`, `mf_dom_chart_ohlc_bounds`.

### 8.7 Interactive DAG Node-Graph (`11` fns + `dtor`)

- **APIs**: `mf_dom_graph_create`, `destroy`, `dtor`, `add_node`, `remove_node`, `add_port`, `add_edge`, `remove_edge`, `topo_sort`, `sample_wire`, `hit_node`, `hit_port`.

### 8.8 Gap-Buffer Code Editor & Syntax Highlighter (`17` fns + `dtor`)

- **APIs**: `mf_dom_editor_create`, `destroy`, `dtor`, `set_text`, `set_text_cstr`, `get_text`, `insert`, `insert_cstr`, `delete_range`, `undo`, `redo`, `tokenize_line`, `find`, `len`, `line_count`, `set_cursor`, `navigate`, `state`.

### 8.9 Reactive Signals, OKLCH Color, Keymaps & Virtual Layout (`48` fns + `dtor`)

- **Signals (`21` + `dtor`)**: `mf_dom_signal_store_create`, `destroy`, `dtor`, `mf_dom_signal_create_{f32,i64,bool,computed}`, `set_{f32,i64,bool}`, `get_{f32,i64,bool}`, `flush`, `add_dep`, `subscribe`, `unsubscribe`, `destroy`, plus `mf_dom_signal_store_{create_f32,set_f32,get_f32,flush}` aliases.
- **OKLCH & Style Specs (`15`)**: `mf_dom_oklch_{to_srgb,to_linear_srgb,from_srgb,gamut_clip,mix,lerp,contrast_apca,contrast_wcag,ensure_contrast,tonal_ramp,palette_from_seed}`, `mf_dom_style_{preset_spec,from_oklch_seed,lerp,contrast_ratio}`.
- **Chord Keymaps (`9`)**: `mf_dom_keymap_{init,bind_single,bind_chord,dispatch,set_timeout,unbind,cancel_pending,is_pending,format_chord}`.
- **Virtual List & Split-Pane (`3`)**: `mf_dom_vlist_{visible_range,row_rect}`, `mf_dom_layout_split_pane`.

### 8.10 Profiler, Safety Auditor, Memory, Concurrency, SIMD, Geom, Math, UTF-8 & Platform (`119` fns)

| Domain | Functions |
|---|---|
| **Profiler & Safety (`16`)** | `mf_dom_time_now_ns`, `mf_dom_profiler_{init,reset,begin_frame,end_frame,record_frame_ms,begin_span,end_span,stats,last_span_count,last_span}`, `mf_dom_safety_{stats,reset,set_fault_callback,record_fault,track_resource}` |
| **Memory Pools (`29`)** | `mf_dom_mem_budget_{init,track_alloc,track_free,stats,has_leaks}`, `mf_dom_mem_frame_arena_{init,destroy,alloc,flip,used}`, `mf_dom_mem_slab_pool_{create,destroy,alloc,get,free,verify,stats}`, `mf_dom_mem_sballoc_{init,create,destroy,alloc,free,verify,stats}`, `mf_dom_mem_intern_{create,destroy,cstr,get,count}` |
| **Concurrency, Radix & Scans (`20`)** | `mf_dom_conc_radix_sort_u32_pairs`, `mf_dom_conc_scan_exclusive_{f32,u32}`, `mf_dom_conc_job_pool_{create,destroy,submit,wait_idle,parallel_for}`, `mf_dom_conc_mpsc_{create,destroy,push,pop,len}`, `mf_dom_conc_wsdeque_{init,create,destroy,push,pop,steal,len}` |
| **ARM64 NEON SIMD (`7`)** | `mf_dom_simd_{is_ascii,dot_f32,minmax_f32,cull_rects,color_lerp,alpha_blend_batch,hit_test_first}` |
| **Geometry, SDFs & One-Euro (`9`)** | `mf_dom_geom_{orient2d,point_in_poly,convex_hull,simplify_rdp,sdf_rounded_box,sdf_segment,sdf_smin,one_euro_init,one_euro_filter}` |
| **Statistical Math (`10`)** | `mf_dom_math_kalman_{init,update,stddev}`, `mf_dom_math_wls_fit`, `mf_dom_math_fnv1a`, `mf_dom_math_ring_{init,push,pop,mean,stddev}` |
| **UTF-8 BiDi & Clusters (`7`)** | `mf_dom_utf8_{analyze,codepoint_count,next_cluster,prev_cluster,is_ascii,truncate_clusters,bidi_isolate}` |
| **macOS Platform (`8`)** | `mf_dom_platform_clipboard_{get,set}`, `mf_dom_platform_haptic`, `mf_dom_platform_cursor`, `mf_dom_platform_os_is_dark_mode`, `mf_dom_platform_file_write_atomic`, `mf_dom_platform_dialog_{open_file,save_file}` |
| **Version & ABI (`3`)** | `mf_dom_version_string`, `mf_dom_abi_version`, `mf_dom_abi_is_compatible` |

---

## 9. Memory, Performance & Zero-Leak Checklist

1. **Let clean frames sleep**: Only call `[ctx wake]` when `updateAndRenderInRect:...` returns `YES` (active transitions, `@keyframes`, XPBD/particles, or audio visualizers). Clean DOM frames short-circuit in **~4 ns**.
2. **Use `mf_dom_sync_signals(dom)` instead of polling `mf_dom_set_text`**: Version-checked bindings only dirty the DOM when signal values actually change.
3. **Always pair attachments with their `mf_dom_*_dtor`**: Passing `mf_dom_canvas_dtor` / `mf_dom_editor_dtor` / etc. to `mf_dom_set_node_data` guarantees `mf_dom_mem_budget_has_leaks(NULL) == false` after `mf_dom_destroy(dom)`.
4. **Monitor live footprint & safety**: Inspect `mf_dom_memory_bytes(dom)` and `mf_dom_live_node_count(dom)`, render `<mf-perf-hud />` and `<mf-safety-badge />` during development, and register a deterministic fault hook via `mf_dom_safety_set_fault_callback`.
5. **See also**: [Complete API Reference](API_REFERENCE.md) · [Architecture & GPU/ASM/CSS/DOM/DSP Pipeline](ARCHITECTURE.md).
