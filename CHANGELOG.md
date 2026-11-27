# Changelog

All notable changes to MetalForge are documented in this file.
This project adheres to Semantic Versioning (`MF_VERSION_MAJOR.MF_VERSION_MINOR.MF_VERSION_PATCH`) and exposes a runtime ABI contract via `include/mf_version.h` (`mf_abi_version()` / `mf_abi_is_compatible()`).

## [6.0.0] — Zero-GC HTML + CSS Grid Web Engine, Auto-Wrapping Typography & Input Polish

### Added
- **General CSS Styling, Cascade, Grid Level 2 & 3D Transform Engine (`src/css*.zig`, `include/mf_css.h`, `src/mf_css_metal.m`, `include/mf_css_metal.h`, `src/mf_shaders.metal`)**:
  - Full CSS Grid Level 2 solver (`minmax()`, `repeat()`, `auto-fit`/`auto-fill`, iterative `fr` water-filling, `span`, explicit placement, `dense` auto-placement, `gap`, `align`/`justify`, `aspect-ratio`, Retina physical-pixel snapping) — **512-node Grid solve in ~180 µs/frame**.
  - Full CSS Positioning (`static`/`relative`/`absolute`/`fixed`/`sticky` with containing-block & stacking-context Z-sorting), 3D projective `mat4` transforms (`translate3d`, `rotate3d`, `scale3d`, `skew`, `perspective`) with Thomas/Graphics Gems II matrix decomposition + quaternion SLERP (**0.11 µs/op**), and inverse projective hit-testing.
  - Knuth-Plass dynamic-programming optimal line wrapping + automatic word & UTF-8 grapheme-cluster mid-word overflow breaking (`overflow-wrap: break-word`), `text-align: justify`, `text-overflow: ellipsis`, `-webkit-line-clamp`, analytical wavy/dashed/dotted/double `text-decoration`, `text-shadow`, `text-transform`, `tabular-nums`, and Arabic RTL / CJK / Color Emoji CoreText fallback with O(1) LRU texture caching.
  - GPU CSS Renderer (`MFCssRenderer` + Metal `mf_css_vs`/`mf_css_fs`): independent 4-corner SDF + Apple G2 Superellipse squircles (`corner-squircle`), Evan Wallace analytical Gaussian `erf()` outer & inset box shadows, multi-stop (≤8) linear/radial/conic Oklab & sRGB gradients with IGN dithering, per-side dashed/dotted/double borders & outlines, `clip-path`, 4×4 GPU CSS `filter` color matrix, Dual-Kawase `backdrop-filter: blur()`, and GPU Image Texture Cache (`createImageFromRGBA8/CGImage/NSImage`, `loadImageFromFile:`).
  - CSS Cascade, Compound Selectors (`.tab.active`, `button.cta:hover`, `#hero.dark`), `:root` custom properties (`var(--token)`), `@media (prefers-color-scheme)` / viewport breakpoints, `@keyframes`, and analytical spring / cubic-bezier transition engine (`MfCssAnimator`).
- **Zero-GC Declarative HTML + CSS DOM & W3C Event Runtime (`src/dom.zig`, `src/css_parser.zig`, `include/mf_dom.h`, `src/mf_dom_metal.m`, `include/mf_dom_metal.h`)**:
  - Single-pass zero-GC CSS stylesheet & inline style parser + HTML5-style declarative UI parser (`<style>`, `<div>`, `<section>`, `<h1>`–`<h6>`, `<p>`, `<span>`, `<blockquote>`, `<pre>`, `<badge>`, `<img>`, `<button>`, `<input>`, `<textarea>`, `<checkbox>`, `<switch>`, `<slider>`, `<progress>`, `<scroll>`).
  - Pure Zig/C DOM tree (`MfDom`) with built-in UA stylesheet, automatic container reflow on text/inline-block overflow, W3C capture/target/bubble event dispatch (`MF_EVT_CLICK`, `INPUT`, `CHANGE`, `FOCUS`, `BLUR`, `KEYDOWN`, `SCROLL`), and embedded sub-rectangle layout (`mf_dom_update_and_layout_in_rect`).
  - First-class `MFDomHost` working both standalone (`MFMetalSceneDelegate`) and embedded cleanly inside native apps (`updateAndRenderInRect:dark:dt:time:` with hardware scissor clipping, live Dark/Light `@media` sync, `lastLayoutUs` telemetry, and bounded pointer/scroll/keyboard forwarders).
- **MetalForge Studio Tab 9 (`examples/companion/studio_webui.h`, `examples/companion/main.m`)**: Interactive 3-view Zero-GC HTML+CSS Web UI Showcase (SaaS Bento Dashboard, Auto-Wrap Typography Lab, Pricing & Shaders Design System) with `⌘9` / `⌘K ⌘W` shortcuts and 2 new Retina verification snapshots (`14_v6_webui_bento_dark.png`, `15_v6_webui_typo_light.png`).
- **Expanded Verification (17 C/ObjC Suites + 15 Studio Snapshots)**: Added `test_css`, `test_css_render`, `test_dom`, `test_dom_render`, and `test_ui_input` (`clang -Wall -Wextra -Werror`).

### Fixed
- **DOM/CSS 120Hz Frame-Time Optimization (`src/mf_css_metal.m`, `src/dom.zig`)**: Eliminated main-thread layout/hover lag via a 64-slot 4-way Font + precomputed 128-entry ASCII advance LUT, 2-tier 512-slot O(1) node measurement caches, 512-slot 4-way paragraph texture cache with reusable scratch buffer, early `<scroll>` clip culling, `MfDom` dirty-state short-circuit + env diffing (**119.5 µs** warm dirty CoreText solve / **0.005 µs** clean skip), and smart `:hover` rule/listener filtering.
- **macOS Trackpad Momentum Scroll & Tap-to-Click Reliability (`src/mf_metal.m`, `src/mf_ui.m`, `src/anim.zig`)**: Phase-aware AppKit scroll routing (`NSEventPhase` + `momentumPhase`) preventing rubber-band fighting and stray overscroll momentum, plus reliable fast-tap click registration on trackpad tap-to-click.
- **Compositor Overlay Z-Order (`src/mf_metal.m`)**: Encoded `_ovCssCmds` prior to `_ovSdf`/`_ovGlyphs`/`_ovQuads` so host Drawer/Modal/Palette/HUD overlays always draw above embedded DOM `backdrop-filter` glass layers.
- **Wavy CSS Underline Placement & Safety Auditor Calibration (`src/mf_css_metal.m`, `src/dom.zig`, `src/css.zig`)**: Positioned wavy underlines cleanly below glyph descenders and aligned `MfDom`/`MfCssTree` allocation tracking with `mf_mem_budget` without false-positive `safetyBadge` alarms.

## [5.0.0] — Production Release

### Added
- **Perceptual OKLCH Color Engine (`src/oklch.zig`, `include/mf_oklch.h`)**: Exact Björn Ottosson OKLCH ↔ sRGB conversion, Halley-Newton gamut clipping strictly preserving lightness `L` and hue `H`, powerless achromatic hue interpolation, WCAG 2.1 + APCA-W3 (0.0.98G-4g) contrast solvers, 11-step perceptual tonal ramps, and seed-based harmonious UI palette generation.
- **Hand-Tuned Apple Silicon ARM64 NEON Assembly Kernels (`src/arm64_asm.S`, `include/mf_simd.h`)**: Pure-leaf Mach-O arm64 kernels (`mf_asm_minmax_f32`, `mf_asm_dot_f32`, `mf_asm_is_ascii`, `mf_asm_cull_rects_aabb`, `mf_asm_spring_step4_crit`) embedded directly into `libmetalforge_zig.a` and `libmetalforge.a`.
- **Segregated Small-Block Allocator, Chase-Lev Deque & O(N) Radix Sort (`src/memory.zig`, `src/concurrent.zig`)**: Zero-malloc 6-class `MfSmallBlockPool` (32–1024 B) with guard canaries & leak telemetry, 128-byte cache-line-aligned Chase-Lev `MfWorkStealingDeque`, 4-pass 8-bit LSD `mf_radix_sort_u32_pairs`, and NEON exclusive prefix scans (`mf_scan_exclusive_f32` / `u32`).
- **Computational Geometry, 2D BVH, One-Euro Filter & XPBD Physics (`src/geom_physics.zig`, `include/mf_geom.h`)**: Shewchuk adaptive `mf_geom_orient2d`, exact winding-number point-in-polygon, Andrew's monotone chain convex hull, iterative RDP polyline simplification, analytic 2D SDFs + IQ smooth-min, flat zero-alloc 2D BVH (`build` / `query_rect` / `raycast`), Casiez One-Euro adaptive pointer filter, and 2D XPBD soft-body/chain solver.
- **GPU Oklab/OKLCH Shaders & Fault Callback Hook**: Native Metal shader Oklab/OKLCH perceptual gradients and optional deterministic fault callback registration on `MfSafetyStats`.
- **Production Packaging & CI**: Runtime version/ABI contract (`include/mf_version.h`), `make install` / `make uninstall` with `pkg-config` (`metalforge.pc.in`), GitHub Actions Apple Silicon CI (`.github/workflows/ci.yml`), `CHANGELOG.md`, `SECURITY.md`, and `CONTRIBUTING.md`.
- **Expanded Verification & Benchmarks**: 12 C-ABI integration suites (`-O2 -Wall -Wextra -Werror`) including `test_oklch` and `test_geom_physics`, plus v5.0 ReleaseFast microbenchmarks `[18]`–`[22]`.

## [4.0.0] — SVGs, Graphs, Pro Audio, Canvas & Any-Style

### Added
- **Native GPU Drawing Canvas (`src/canvas.zig`, `include/mf_canvas.h`)**: Infinite `0.05×..64×` Retina zoom/pan, 9 drawing tools, Force Touch / velocity variable-width Catmull-Rom ink, 8-layer stack, O(1) undo/redo, 4-wide NEON AABB culling, single-draw-call vector mesh output, and `<svg>` export.
- **Coalesced Sub-Frame Pointer Input**: 64-sample per-frame `MfPointerSample` ring with `acceptsFirstMouse:` and same-frame fast-tap state machine.
- **Zero-Alloc SVG Vector Engine (`src/svg.zig`, `include/mf_svg.h`)**: Full path `d` parser, bounded XML `<svg>` loader, ear-clipping triangulator, analytical AA stroke tessellator, 32 built-in vector icons, and single-draw-call Metal 2D vector mesh pipeline.
- **Data Visualization, FFT & DAG Node-Graphs (`src/charts.zig`, `include/mf_charts.h`)**: 1M-point LTTB downsampling, OHLC candlesticks, donut charts, 1024-pt Radix-2 Real FFT + Hann window, and interactive cycle-safe DAG node graphs.
- **Multi-Bus Pro Audio DSP (`src/audio_codec.zig`, `src/audio.zig`, `src/mf_audio_mac.c`)**: Zero-alloc WAV codec + 4-point Hermite resampler, Dekker-safe generational `SampleBank`, 4-bus mixer with metering, 3-band biquad EQ, Freeverb reverb, ping-pong delay, dynamics compressor, Karplus-Strong pluck, 2-op FM, supersaw pad, and lock-free PCM streaming ring.
- **Any-Style Design Token Engine & Crash-Free Safety (`src/style.zig`, `include/mf_style.h`)**: 6 radical visual presets, Oklab theme morphing, scoped `pushStyle:` / `popStyle`, automatic end-of-frame scope unwinding, and atomic `MfSafetyStats`.

## [3.0.0] — Flexbox, Code Editor, Reactive DAG & Dual-Kawase Blur

### Added
- **2-Pass Zero-Alloc CSS Flexbox (`src/flexbox.zig`)**: 2,048-node `MfFlexTree` with Retina pixel snapping.
- **4 MiB Gap-Buffer Code Editor & 5-Language Syntax Highlighter (`src/text_buffer.zig`)**: Zero-alloc single-pass tokenizer (Zig, C/ObjC, Metal, JSON, Markdown) and native 120Hz `codeEditor:`.
- **Reactive Signal DAG & Hierarchical Chord Keymap (`src/reactive.zig`)**: Topological `MfSignalStore` with 0% idle auto-wake and context-scoped `⌘K ⌘S` chord dispatcher.
- **Hybrid 2048×2048 R8 Glyph Atlas, Dual-Kawase Backdrop Blur & Per-Instance Rounded SDF Clipping (`src/mf_metal.m`, `src/mf_shaders.metal`)**.

## [2.0.0] — NEON SIMD, Hardened Allocators, Concurrency & Telemetry

### Added
- **ARM64 NEON SIMD (`src/simd.zig`)**: 4-wide rect culling, hit testing, alpha blending, Oklab lerp, minmax, dot product, and 16-byte ASCII scan.
- **Hardened Allocators & Concurrency (`src/memory.zig`, `src/concurrent.zig`)**: Double-buffered 128-byte aligned `MfFrameArena`, guard-canaried generational `MfSlabPool`, bounded FNV-1a `MfStringInterner`, wait-free SPSC `MfEventRing`, Vyukov `MfMpscQueue`, and persistent `MfJobPool` with `parallel_for`.
- **Telemetry & Virtualized UI (`src/telemetry.zig`, `src/layout.zig`, `src/a11y.zig`)**: `MfFrameProfiler`, `PerfHUD`, O(1) `VirtualList`, and macOS VoiceOver accessibility bridge.

## [1.0.0] — Initial Native Metal + Zig Foundation

### Added
- Core Zig C-ABI math, UTF-8, and 120Hz analytical spring/easing animation engines (`src/math.zig`, `src/utf8.zig`, `src/anim.zig`).
- Pure Objective-C Metal SDF renderer (`src/mf_metal.m`), immediate-mode widget kit (`src/mf_ui.m`), and initial Showcase app.
