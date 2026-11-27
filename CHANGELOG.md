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

### Changed & Optimized (Memory, GPU Batching & API Hardening)
- **CSS & DOM 6.8×–36.3× Memory Reduction (`src/css*.zig`, `src/dom.zig`, `include/mf_css.h`, `include/mf_dom.h`)**:
  - `MfDom`: `15.44 MB → 584,112 B` (`-96.4%` / `27.7×` smaller; `DomNode` `5,520 B → 152 B` `36.3×` smaller; lazy `CssAnimator`; reusable tiered 64 B / 512 B NUL-terminated slabs; 201-node live DOM uses `592,304 B` with `unique_styles = 4`).
  - `MfCssTree`: `8.26 MB → 346,800 B` (`-96.0%` / `25.0×` smaller via refcounted COW content-addressed style interning; 512-node Grid solve improved to `~145.7 µs/frame`).
  - `MfCssAnimator`: `3.97 MB → 231,856 B` (`-94.4%` / `18.0×` smaller via 728 B `MfCssAnimSnap` + pooled transforms/gradients/shadows with `reduced_motion` locked at offset 0 and property-filtered transitions).
  - `MfCssStyleSheet`: `526,864 B → 77,328 B` (`-85.3%` / `6.8×` smaller via 56 B `MfCssRuleHeader` + 64 KiB sparse 103-op `SubProp` bytecode payload arena eliminating shorthand/longhand clobbering).
  - Locked C/Zig binary ABI parity with `MF_CSS_STATIC_ASSERT` across 25 structs and added `*_memory_bytes`, `mf_css_tree_unique_style_count`, `mf_dom_live_node_count`, `mf_dom_remove_attr`, `mf_dom_get_{inline,computed}_style`, `*_cstr` wrappers, and CSS setter inline helpers.
- **Lazy Grow-on-Demand Metal GPU Pools & Instanced CSS Batching (`src/mf_metal.m`, `src/mf_css_metal.m`, `src/mf_dom_metal.m`, `src/mf_ui.m`, `src/mf_shaders.metal`)**:
  - Triple-buffered MTLBuffers start at `0 B` (`12.2 MB → 0 B` at init; `64.0 KB` in full CSS showcase, `-99.5%`), alongside lazy Glyph Atlas (`-6.33 MB`), lazy 2D vector queues (`-6.27 MB`), grow-on-demand CSS queues (`-3.4 MB`), `1 MB` `_frameArena` (`-3.0 MB`), lazy Dual-Kawase blur targets (`~21.5 MB` @ 2560×1600 auto-released after 120 idle frames), lazy `MFUICtx` scratch buffers (`~1.52 MB → 0 B`), and 16 MB VRAM-capped CoreText/CSS text LRU caches with tight-fit LTR textures and O(N) memoized ancestor clips.
  - Shared `_cssBuf[slot]` instanced CSS batching + encoder state deduplication (`test_css_render` `31 → 23` draw calls, `0.38 ms` CPU encode; 25 CSS boxes in 2 draw calls; `test_dom_render` `66 → 54` draw calls, `0.39 ms` CPU encode).
  - Added backward-compatible introspection & cache-control APIs: `MFMetalContext` (`textCacheBytes`, `textCacheMaxBytes`, `gpuBufferBytes`, `hasBlurTargets`, `purgeTextCache`, `releaseUnusedTargets`), `MFCssRenderer` (`textCacheBytes`, `textCacheCount`, `textCacheMaxBytes`), `MFDomHost` (`unregisterImageForName:`, `purgeCaches`, `handleScrollDeltaX:deltaY:precise:phase:momentumPhase:at:`), and `MFUICtx` (`scratchMemoryBytes`, `releaseScratchBuffers`).
- **Zig Core & Media Footprint, Concurrency & SIMD Optimizations (`src/*.zig`, `include/mf_*.h`)**:
  - Coalesced single-`mmap` pools (`FrameArena`, `CSlabPool` 64 B slots `-50%`, `StringInterner` `-48 KB`, `SmallBlockPool`), compacted `MpscQueue` (`131 KB → 66 KB`, `-50%`), hybrid Dekker spin-then-park `JobPool` (`0%` idle CPU), 16-wide NEON FMA (`dot_f32` `131.5 GB/s`, `cull_rects` `2,187 M/s`, `minmax_f32` `43.8 GB/s`), and Hoare median-of-3 BVH quickselect (`22.17 µs` build).
  - Compacted static `libmetalforge_zig.a` `(__DATA, __data)` `40,368 B → 304 B` (`-99.2%`) via 96 B `extern union` `Voice`, `MfCanvas` (`1.20 MB → 897 KB`, `-25.1%`, streaming `RibbonStreamer` eliminating 48 KiB stack `spine_buf`), `MfNodeGraph` (`14.9 KB → 10.3 KB`, `-31.0%`), `MfSvgDoc` (`13.3 KB → 12.8 KB`), `TextBuffer` (`108.7 KB → 98.4 KB` + grow-on-demand `line_starts` `2 MiB → 16 KiB`), plus Stage-1 real FFT specialization (`5.18 µs/FFT`).
  - Added backward-compatible C inline & struct-size introspection helpers across `mf_a11y.h`, `mf_anim.h`, `mf_audio.h`, `mf_canvas.h`, `mf_charts.h`, `mf_layout.h`, `mf_math.h`, `mf_memory.h`, `mf_oklch.h`, `mf_reactive.h`, `mf_svg.h`, `mf_telemetry.h`, and `mf_text_buffer.h`.

### Fixed
- **Core, Media, CSS/DOM & Metal Stability Hardening**:
  - Fixed `VERSION_MAJOR` parity (`5 → 6`), CSS Flexbox §9.7 shrink redistribution, 2-pass centered `f64` WLS regression, `f64` spring & bracketed `cubicBezier`, `orient2d` `2^±520` scaling, atomic `mach_timebase`, seqlock `mf_safety_set_fault_callback`, `MemBudget.trackFree` rollback, non-exhaustive C-ABI `SignalKind`, atomic UTF-8 keymap truncation, and Hebrew Niqqud RTL filtering.
  - Fixed RT audio stream-ring race via Dekker guard (`g_stream_rt_reading` + `g_stream_discard_to`), `WAVE_FORMAT_EXTENSIBLE` 16-byte GUID validation, resampler tail clamp, mono downmix, SVG `<g>` inheritance & CCW triangulator fallback, `TextBuffer` invalid-UTF-8 underflow & atomic undo/redo capacity guards.
  - Fixed CSS Grid W3C §7.2.3.2 `auto-fit` / §11.7.1 `sum(fr)<1` / `sticky` / `display: contents` / `pre-wrap`, DOM ancestor-cycle & callback re-entrancy guards, `prev_boxes` snapshot before reset, HTML `<!DOCTYPE>` & entity decoding, MSL fast-math NaNs (zero shader warnings), `MFA11yElement`/`MFUICtx` VoiceOver UAF, nil `commandBuffer` semaphore deadlock, safe UTF-8 `Cmd+C/X/V` paste clamping, and 4-corner projected `mf_dom_box_screen_aabb` ancestor overflow clipping.
- **DOM/CSS 120Hz Frame-Time Optimization (`src/mf_css_metal.m`, `src/dom.zig`)**: Eliminated main-thread layout/hover lag via a 64-slot 4-way Font + precomputed 128-entry ASCII advance LUT, 2-tier 512-slot O(1) node measurement caches, 512-slot 4-way paragraph texture cache with reusable scratch buffer, early `<scroll>` clip culling, `MfDom` dirty-state short-circuit + env diffing (**135.7 µs** warm dirty CoreText solve / **0.004 µs** clean skip), and smart `:hover` rule/listener filtering.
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
