# MetalForge v6.0.0 Production — Zero-GC HTML+CSS Grid Web Engine, OKLCH Color, ARM64 NEON ASM, Geometry/XPBD, SVGs, Charts, Pro Audio & Any-Style UI

**A zero-dependency, production-packaged, pure-native macOS Apple Silicon framework written in Zig 0.17 + ARM64 NEON Assembly + Objective-C + Metal Shading Language — combining a Zero-GC Declarative HTML + CSS Grid Level 2 + Knuth-Plass Auto-Wrapping Web UI Engine (zero JavaScript, zero browser, zero GC), Björn Ottosson's OKLCH Perceptual Color Engine, 28 hand-tuned Mach-O ARM64 NEON assembly kernels (up to 278.4 GB/s), a 128-byte Apple Silicon L2 cache-line memory & lock-free concurrency engine, Computational Geometry & 2D BVH/XPBD physics, an infinite-zoom Native GPU Drawing Canvas, Zero-Alloc SVG & 1M-point Charts/FFT/DAG Node-Graphs, Production Multi-Bus Pro Audio DSP (555x real-time), 2-Pass CSS Flexbox, a GPU Code Editor, and a crash-free Any-Style UI kit.**

Build almost any desktop application — web-grade SaaS dashboards, DAWs, vector design tools, CAD/physics editors, financial terminals, IDEs, node editors, or hardware control surfaces — using **declarative HTML + CSS + pure Zig/C callbacks** OR **immediate-mode Any-Style widgets** (Liquid Glass, Neobrutalist, Cyberpunk HUD, Swiss Minimal, Tactile Hardware, WCAG AAA, or seed-generated OKLCH themes). Zero Electron. Zero WebView. Zero JavaScript GC pauses. Sub-millisecond GPU frames with automatic 0% idle sleep.

---

## MetalForge v6.0.0 Production Highlights

- **Unified Zero-GC DOM API & Pure-C11 App Runner (`423` `mf_dom_*` APIs + `18` `<mf-*>` Native Elements — `src/dom.zig` + `src/dom_tools.zig` + `include/mf_dom.h` + `include/mf_dom_tools.h` + `include/mf_dom_app.h` + `src/mf_dom_metal.m` + `src/mf_dom_app.m`)** — Author entire native macOS Metal desktop applications in **100% pure C11 / C++17 / Zig / Objective-C** — layouts, springs/keyframes, OKLCH themes, reactive signals, spatial BVH, XPBD physics, particles/ripples, GPU canvas, SVG, charts/FFT, DAG node-graphs, code editor, 48kHz audio DSP, and VoiceOver — purely through one cohesive `mf_dom_*` & `<mf-*>` surface with zero Objective-C boilerplate, zero GC, zero JavaScript, and **6.6×–36.3× smaller memory footprint**:
  - **Pure-C11 Native App Runtime (`mf_dom_app_run` & `mf_dom_app_render_snapshot`)**: Ship a 120Hz native macOS Metal desktop window with 0% idle sleep, live KVO Dark/Light tracking, CoreAudio DSP, VoiceOver accessibility, reactive signals, chord keymaps, and offscreen Retina PNG regression testing from a single pure-C11 file (see flagship [`examples/dom_app/main.c`](examples/dom_app/main.c)).
  - **Compact Pooled Memory Architecture**: Tiered 64 B / 512 B slab + bitset-freelist `MfDom` (**`15.44 MB → 553 KB`**, `28.6×` smaller; `DomNode` `5,520 B → 152 B`, `36.3×` smaller; lazy `CssAnimator`; 32-slot zero-leak tool attachment registry; 64-slot dirty-only reactive signal bindings), refcounted COW style-interned `MfCssTree` (**`8.26 MB → 347 KB`**, `25.0×` smaller), sparse 103-op `SubProp` bytecode + combinator `MfCssStyleSheet` (**`527 KB → 79 KB`**, `6.6×` smaller), and pooled `MfCssAnimator` (**`3.97 MB → 232 KB`**, `18.0×` smaller) with compile-time `MF_CSS_STATIC_ASSERT` C/Zig ABI locks.
  - **18 Declarative `<mf-*>` Native GPU/DSP Elements (`43..60`)**: Drop `<mf-svg>`, `<mf-canvas>` (live attr sync + pinch-to-zoom + undo/redo), `<mf-chart>`, `<mf-spectrum>`, `<mf-oscilloscope>`, `<mf-node-graph>` (node drag + bidirectional Bezier port wiring), `<mf-code-editor>` (caret/selection, clipboard, undo/redo, momentum scroll), `<mf-color-wheel>`, `<mf-xpbd>`, `<mf-particles>`, `<mf-split-pane>`, `<mf-virtual-list>`, `<mf-perf-hud>`, `<mf-safety-badge>`, `<mf-modal>` & `<mf-drawer>` (Escape/scrim dismiss), `<mf-toast>`, and `<mf-palette>` (Spotlight fuzzy search) straight into HTML + CSS Grid with lazy DOM-owned zero-leak auto-creation or external C tool attachment.
  - **Web-Parity CSS Selectors, Ergonomic DOM Mutation & Programmatic Builders**: Parse `<style>` sheets with multi-level combinators (`A B`, `A > B`), structural pseudo-classes (`:first-child`, `:last-child`, `:nth-child(...)`, `:empty`), `:not(...)`, `[attr]`/`[attr="val"]`, `var(--token)`, `calc()`/`min()`/`max()`/`clamp()`, nested `@media`, `@keyframes`, and `:hover`/`:active`/`:focus` (with ancestor-hover invalidation); manipulate trees cleanly with `mf_dom_clear_children`, `mf_dom_set_inner_html(_cstr)`, `mf_dom_clone_node`, `mf_dom_matches`, `mf_dom_closest`, and `mf_dom_scroll_into_view`; or build layouts, springs, OKLCH themes, signal bindings, and VoiceOver trees directly in C/Zig.
  - **Automatic Overflow Wrapping & Container Reflow**: Prefix-sum O(1) Knuth-Plass dynamic-programming optimal line breaking (`pre`/`pre-wrap`/`pre-line` + automatic word and UTF-8 grapheme-cluster mid-word breaking), inline-block flow wrapping, justified spacing, `-webkit-line-clamp` + ellipsis, and analytical wavy/dashed/dotted/double `text-decoration` via ARM64 ASM `mf_asm_ascii_advance_f32` + CoreText + VRAM-capped 16 MB LRU Retina texture cache with tight-fit LTR textures.
  - **W3C Event Runtime, Momentum Scroll, Auto-Cursor & Embedded `MFDomHost`**: Capture/target/bubble pointer, Force Touch pressure, pinch-to-zoom (`handleMagnify:at:`), 16-slot `MfScrollPhysics` momentum scroll (1:1 trackpad + rubber-band elasticity settling to 0% idle), automatic `mf_cursor_set` cursor adaptation (`activeCursor`), focus, and keyboard dispatch directly into pure Zig/C callbacks (`mf_dom_on`). `MFDomHost` works standalone, via `mf_dom_app_run`, or embedded inside any sub-rectangle (`updateAndRenderInRect:dark:dt:time:`). See the **[Unified DOM Developer Guide & Cookbook](docs/DOM_API_GUIDE.md)**.
- **General CSS Styling, Grid Level 2 & Lazy `half4` Instanced Metal GPU Pipeline (`src/css*.zig` + `include/mf_css.h` + `src/mf_css_metal.m` + `src/mf_shaders.metal`)**:
  - **CSS Grid Level 2 & Positioning**: `minmax()`, `repeat()`, W3C §7.2.3.2 `auto-fit`/`auto-fill`, iterative `fr` water-filling (§11.7.1), `span`, explicit/dense placement, `aspect-ratio`, Retina pixel snapping (**512-node Grid solve in 32.5 µs/frame**), plus `static`/`relative`/`absolute`/`fixed`/`sticky` stacking contexts.
  - **Lazy Grow-on-Demand Metal Pools, Encoder State-Shadowing & `half4` Instanced CSS Batching (`src/mf_metal.m`, `src/mf_css_metal.m`, `src/mf_shaders.metal`)**: `MFMetalContext` cut **`1,105 KB → 69.0 KB` (`-93.8%`)** and `MFUICtx` cut **`541 KB → 142.6 KB` (`-73.6%`)**; triple-buffered MTLBuffers start at **0 B** (`12.2 MB → 0 B` at init; `64.0 KB` in full CSS showcase, `-99.5%`), lazy Glyph Atlas (`-6.33 MB`), lazy 2D vector queues (`-6.27 MB`), grow-on-demand CSS queues (`-3.4 MB`), lazy Dual-Kawase blur targets (`~21.5 MB` @ 2560×1600 auto-released after 120 idle frames), encoder state-shadowing cache (pipeline/scissor/buffer/texture deduplication) + shared `_cssBuf[slot]` + shared CSS image ring buffer (**25 CSS boxes in 2 draw calls**, `test_css_render` 23 draw calls, **0.075–0.099 ms** CPU encode, 0 per-frame ObjC allocs), and `flat half4` varyings + FP16 Metal fragment shaders (`mf_sdf_fs` **-15%..18%** GPU time).
  - **Analytical GPU CSS Shaders (`mf_css_vs` / `mf_css_fs`)**: Zero-warning MSL with fast-math NaN guards, independent 4-corner SDF + Apple G2 Superellipse squircles (`corner-squircle`), Evan Wallace analytical Gaussian `erf()` outer & inset box shadows, multi-stop (≤8) linear/radial/conic Oklab & sRGB gradients + IGN dithering, per-side dashed/dotted/double borders & outlines, `clip-path`, 4×4 GPU CSS `filter` color matrix, Dual-Kawase `backdrop-filter: blur()`, 3D projective `mat4` transforms with Thomas decomposition + quaternion SLERP (**0.11 µs/op**), and GPU Image Texture Cache.
- **Björn Ottosson Perceptual OKLCH Color Engine (`src/oklch.zig` + `include/mf_oklch.h` + `src/mf_shaders.metal`)** — Zero-heap, NaN/Inf/NULL-proof perceptual color math across both CPU and GPU:
  - **Constant-`L`/`H` Halley-Newton sRGB Gamut Clipping (`mf_oklch_gamut_clip`)**: Analytic cusp intersection + SIMD Halley-Newton refinement + Estrin `log2`/`exp2` clamps out-of-gamut chroma strictly onto the exact sRGB boundary with zero hue shifts (**25.98 M ops/s**, **38.49 ns/op** for full Halley gamut clip + sRGB conversion; **28.25–33.20 M ops/s** / **30.1–35.4 ns/op** for `mf_color_oklab_lerp`).
  - **APCA-W3 (0.0.98G-4g) & WCAG 2.1 Contrast Solvers**: Exact perceptual lightness contrast `Lc` (`[-108, +106]`, `mf_oklch_contrast_apca`), WCAG 2.1 luminance ratios (`[1, 21]`, `mf_oklch_contrast_wcag`, plus `mf_oklch_meets_aa`/`aaa`), and binary-search lightness adjustment (`mf_oklch_ensure_contrast`) that guarantees target WCAG ratios while preserving hue and chroma.
  - **11-Step Tonal Ramps & Seed-Generated Any-Style Themes**: Generate perceptually uniform 50–950 tonal scales (`mf_oklch_tonal_ramp`), complete 15-token WCAG AA/AAA-verified UI palettes (`mf_oklch_palette_from_seed`), and re-skin any structural aesthetic preset from a single hue/chroma seed (`mf_style_from_oklch_seed`), with powerless achromatic hue interpolation (`MF_HUE_SHORTEST`/`LONGEST`/`INCREASING`/`DECREASING`).
  - **GPU Oklab Gradients & Mode 15 Analytical OKLCH Color Wheel**: Metal shader Modes 1, 2, and 10 (`MF_MAT_GRADIENT_V/H`, `MF_MAT_AURORA`) evaluate perceptual Oklab blending + Interleaved Gradient Noise (IGN) micro-dithering; Mode 15 (`MF_MAT_OKLCH_WHEEL` / `[ctx drawOklchWheel:...]`) renders a full analytical Hue-Chroma disc, hue ring + swatch, or annular hue ring with a crisp selection reticle in a **single SDF quad**.
- **28 Hand-Tuned Apple Silicon ARM64 NEON Assembly Kernels (`src/arm64_asm.S` + `include/mf_simd.h`)** — Pure-leaf Darwin Mach-O `arm64` assembly obeying strict AAPCS64 callee-saved discipline (2,083 instructions, 0 forbidden registers; never touching `x18`, `x19`–`x28`, or `d8`–`d15`), wired directly into Zig & Metal hot paths with portable fallbacks intact:
  - **Audio, FFT & Signal (`39–278 GB/s`)**: `mf_asm_lerp_f32` (**278.4 GB/s**), `mf_asm_audio_mix_add_f32` (**278.0 GB/s**), `mf_asm_mul_f32` (**273.0 GB/s**), `mf_asm_fft_butterfly_f32` (**248.2 GB/s**), `mf_asm_stereo_gain_pan_f32` (**160.9 GB/s**), `mf_asm_dot_f32` (**144.9 GB/s** @ 64K), `mf_asm_tanh_approx_f32` (**75.3 GB/s**), `mf_asm_audio_peak_rms_f32` (**72.4 GB/s**), `mf_asm_minmax_f32` (**69.9 GB/s**), `mf_asm_srgb_to_linear_f32` (**38.7 GB/s**), and `mf_asm_lttb_bucket_f32` (**4,484 M pts/s**).
  - **Text, Memory, Geometry, BVH & Concurrency (`61–214 GB/s`)**: `mf_asm_is_ascii` (128B/iter, **214.0 GB/s**), `mf_asm_utf8_count_cp` (64B/iter, **174.4 GB/s**), `mf_asm_mat4_mul_vec4_batch` (**135.1 GB/s**), `mf_asm_mem_zero_128` (**123.8 GB/s**), `mf_asm_cull_rects_aos` (`ld4` 8/4-rect, **2,584–2,916 M rects/s**), `mf_asm_premultiply_rgba_f32` (**77.4 GB/s**), `mf_asm_cull_rects_aabb` (8-wide SoA, **71.2 GB/s**), `mf_asm_scan_exclusive_u32` (**64.6 GB/s**), `mf_asm_find_newlines` (**61.2 GB/s**), `mf_asm_alpha_blend_rgba_f32` (**58.4 GB/s**), `mf_asm_radix_hist4_u32` (**7.1 GB/s**), `mf_asm_ascii_advance_f32` (**4.06 GB/s**), `mf_asm_fnv1a_u64` (**1.09 GB/s**), `mf_asm_mat4_mul` (**7.4 ns/op**), `mf_asm_bvh_aabb_test4_f32` (**1.26 ns/call**), `mf_asm_bvh_ray_slab4_f32` (**1.86 ns/call**), and `mf_asm_spring_step4_crit`.
- **128-Byte Apple Silicon L2 Cache-Line Memory Engine (`src/memory.zig` + `include/mf_memory.h`)** — Aligned to `MF_APPLE_CACHELINE = 128` bytes with **coalesced single-`mmap` arenas** for Apple Silicon's 16 KB VM pages:
  - **`MfSmallBlockPool` (`mf_sballoc_*`)**: Zero-`malloc` segregated 6-class allocator (`32, 64, 128, 256, 512, 1024` bytes, comptime strides, single-`mmap` saving 16 KB/pool) with O(1) intrusive freelists, 128-byte slot isolation, head/tail guard canaries (`mf_sballoc_verify`), `0xDE` poison-on-free, and exact leak telemetry.
  - **`MfSlabPool`**, **`MfFrameArena`**, and **`MfStringInterner`**: Single-`mmap` coalesced pools (`CSlabPool` 64 B slots `-50%`, `StringInterner` `-48 KB`, `FrameArena` `-16 KB/arena`), guard-canaried generational slabs (**175.03 M pairs/s**, 5.71 ns/pair), and bounded O(1) FNV-1a string interning (**93.00 M lookups/s**, 10.75 ns/lookup).
- **Chase-Lev Work-Stealing Deque, O(N) LSD Radix Sort & Dekker Spin-Then-Park `JobPool` (`src/concurrent.zig` + `include/mf_concurrent.h`)**:
  - **`MfWorkStealingDeque` (`mf_wsdeque_*`)**: 128-byte cache-line-padded bounded lock-free Chase-Lev deque (owner LIFO bottom push/pop, multi-stealer FIFO top steal).
  - **O(N) 4-Pass 8-Bit LSD Radix Sort (`mf_radix_sort_u32_pairs`)**: Zero-alloc, alias-guarded, ASM 4-way histogram (`mf_asm_radix_hist4_u32`), `noalias` 2×-unrolled scatter, skip-constant-byte stable key/payload sort (`4 KB` stack) — **100,000 pairs in 0.297 ms (336.5 M pairs/s)**.
  - **Zero-Alloc NEON Exclusive Prefix Sums (`mf_scan_exclusive_f32` / `mf_scan_exclusive_u32` via `mf_asm_scan_exclusive_u32`)**, 128B-padded wait-free `MfEventRing`, compacted Vyukov `MfMpscQueue` (`131 KB → 66 KB`, `-50%`, **9.15 M msgs/s**), and hybrid **Dekker spin-then-park** `MfJobPool` (`0%` idle CPU, **4.26x `parallel_for` speedup**).
- **Computational Geometry, Flat 2D BVH, One-Euro Filter & XPBD Elastic Physics (`src/geom_physics.zig` + `include/mf_geom.h`)** — Strictly zero per-frame heap allocations, bounded memory, and NaN/Inf/NULL-proof:
  - **Flat Cache-Friendly 2D BVH (`MfBvh2D`)**: 24-byte preorder nodes with Hoare median-of-3 quickselect + NEON slab raycast — builds 1,000 items in **10.73 µs**, rect queries in **93 ns**, and front-to-back slab raycasts in **98 ns**.
  - **Robust 2D Geometry & Analytic SDFs**: Exact-sign Shewchuk adaptive `f64` orientation (`mf_geom_orient2d` with `2^±520` scaling), winding-number point-in-polygon, Andrew's Monotone Chain convex hull (`93.7%` smaller stack for `≤256` pts), iterative Ramer-Douglas-Peucker simplification, and analytic rounded-box/segment SDFs + IQ smooth-min.
  - **Casiez One-Euro Adaptive Pointer Filter (`MfOneEuroFilter`)** & **2D XPBD Elastic Physics (`MfXpbdWorld`)**: 16-link chain × 8 substeps in **1.14 µs/step (875,957 steps/s)**.
- **Native GPU Drawing Canvas (`src/canvas.zig` + `MFUICtx drawingCanvas:`)** — Compacted `MfCanvas` (**`1.20 MB → 897 KB`**, `-25.1%`; zero 48 KiB stack `spine_buf` via streaming `RibbonStreamer`), infinite `0.05×..64×` Retina zoom/pan, 9 tools, Force Touch / velocity variable-width Catmull-Rom ink, 8 layers, O(1) non-destructive undo/redo, 4-wide NEON SoA AABB frustum culling into 1-draw-call 32-byte `MfVecVertex` GPU meshes (**0.072 ms/frame / 13,853 fps** for 500 strokes), 64-sample coalesced pointer ring, and zero-alloc `<svg>` export with dry-run size query.
- **Zero-Alloc SVG Engine, 1M-Point Charts, 1024-pt FFT & Interactive DAG Node-Graphs (`src/svg.zig` + `src/charts.zig`)** — Compacted `MfSvgDoc` (`12.8 KB`) with `<g>` inheritance + CCW fallback triangulator & 32 built-in icons (**0.74 µs/icon**, 1.36M icons/s); 8-wide NEON 1M-point LTTB downsampling (**0.25 ms**, 4,003 M pts/s), OHLC candlesticks, vector donuts, N/2-complex 1024-pt Radix-2 Real FFT backed by `mf_asm_fft_butterfly_f32` (**0.99 µs/FFT**, 1.01M FFTs/s), and compacted `MfNodeGraph` (`14.9 KB → 10.3 KB`, `-31.0%`).
- **Production Multi-Bus Pro Audio DSP (`src/audio_codec.zig` + `src/audio.zig` + `src/mf_audio_mac.c`)** — Static `(__DATA, __data)` cut **`40,368 B → 368 B` (`-99.1%`)** and `(__DATA, __bss)` cut **`6.71 MB → 307 KB` (`-95.4%`)** via lazy control-thread pool backing, compact 96 B `extern union` `Voice` layout, zero-alloc WAV codec (incl. `WAVE_FORMAT_EXTENSIBLE` 16-byte GUID validation) + tail-clamped Hermite resampler, Dekker-guarded generational `SampleBank` & RT PCM stream ring, 4-bus mixer wired to `mf_asm_stereo_gain_pan_f32`, `mf_asm_audio_mix_add_f32` & `mf_asm_audio_peak_rms_f32`, zero-cost-bypass Studio FX Rack (Vec2 EQ, Vec4 parallel Freeverb, Delay, Compressor), Pluck/FM/Pad (**9.61 µs / 256-frame block = 555x real-time @ 48kHz**).
- **Universal Any-Style Design Tokens, Seqlock Fault Hook & Production Packaging (`src/style.zig`, `include/mf_version.h`, `Makefile`, `metalforge.pc.in`, CI)** — 6 radical aesthetic presets + OKLCH seed re-skinning + perceptual OKLCH theme morphing, 16-level scoped `pushStyle:`/`popStyle`, automatic end-of-frame scope unwinding, live atomic `MfSafetyStats` with seqlock-protected `mf_safety_set_fault_callback`, runtime binary ABI contract (`mf_abi_version() == 60000`), `make install` / `pkg-config` consumer packaging, GitHub Actions Apple Silicon CI (`.github/workflows/ci.yml`), [`CHANGELOG.md`](CHANGELOG.md), [`SECURITY.md`](SECURITY.md), and [`CONTRIBUTING.md`](CONTRIBUTING.md).

### Built on the Native macOS Foundation
- **Lazy Hybrid 2048×2048 R8 Glyph Atlas + VRAM-Capped CoreText BGRA8 Text (`src/mf_metal.m`)**: Single-draw-call instanced text (16,384 base + 4,096 overlay glyphs, quarter-pixel subpixel X, allocated lazily on first use) with nanosecond NEON routing of Arabic Harakat/Tashkeel, Hebrew RTL, CJK, and Color Emoji+ZWJ to an O(1) 16 MB VRAM-capped CoreText LRU cache.
- **Per-Instance Rounded SDF Clipping & 16 GPU SDF Material Modes (`src/mf_shaders.metal`)**: Analytic rounded-corner clipping across all **9 Metal visual pipelines** with zero stencil cost, lazy auto-releasing half-res **Dual-Kawase GPU Backdrop Blur** (`MF_MAT_BACKDROP_BLUR`, 0.00ms when unused), diagnostic squiggles (`MF_MAT_SQUIGGLE`), and Mode 15 **Analytical OKLCH Color Wheel** (`MF_MAT_OKLCH_WHEEL`).
- **2-Pass CSS Flexbox, Compacted Gap-Buffer Code Editor, Reactive DAG & Chord Keymaps**: Zero-alloc 2,048-node `MfFlexTree` (**21.63 µs** for 1,021 nodes, Flexbox §9.7 shrink redistribution), compacted `TextBuffer` (`98.4 KB` + grow-on-demand `16 KiB` initial `line_starts`, `mf_asm_find_newlines`, **46.99 ns/edit**) + 5-language O(1)-LUT zero-alloc syntax highlighter (**253.47 M tokens/s**, **0.60 ms / 10k lines**) + native 120Hz GPU `codeEditor:`, 256-slot topological `MfSignalStore` (**53.6 ns/flush**) with 0% idle auto-wake, and hierarchical `⌘K ⌘S` `MfKeymap` (**18.6 ns/dispatch**).

---

## MetalForge v6.0 vs. GPUI & Tauri

| Capability | MetalForge v6.0.0 | GPUI (Zed) | Tauri v2 (WebView) |
|---|---|---|---|
| **Core Stack** | Zig 0.17 + ARM64 NEON ASM + ObjC + Metal (zero deps) | Rust + Metal / Vulkan / DX12 | Rust backend + WKWebView (HTML/CSS/JS) |
| **Declarative Web UI & Layout** | **Unified Zero-GC DOM (`423` `mf_dom_*` APIs + `18` `<mf-*>` native elements + pure-C11 `mf_dom_app_run`)** (`553 KB` arena, `152 B` node), **CSS Grid L2 + combinators/structural/attr selectors** (**32.5 µs / 512 nodes**), **201-node DOM dirty solve in 28.4 µs**, **Knuth-Plass auto-wrapping**, **3D projective transforms**, **state-shadowed instanced `half4` CSS batching** (**0.075–0.099 ms** encode), **pure Zig/C events (0 B GC)** | Imperative Rust `div()` builder (Flexbox/Taffy) | Full browser engine (high RAM + JS GC pauses) |
| **Perceptual Color & Shaders** | **Björn Ottosson OKLCH + Halley gamut clip** (**25.98 M ops/s**, 38.5 ns/op) + **Oklab lerp** (**28.3–33.2 M ops/s**, 30–35 ns/op), **APCA-W3 & WCAG 2.1**, **GPU `flat half4` Oklab gradients + Mode 15 OKLCH Wheel** | sRGB/HSLA tokens | CSS `oklch()` (browser layout/repaint cost) |
| **ARM64 Hardware Acceleration** | **28 hand-tuned Mach-O ARM64 NEON ASM kernels** (**up to 278.4 GB/s**), **coalesced single-mmap 128B L2 allocators/deques**, **O(N) LSD Radix Sort** (**340.1 M pairs/s**) | Rust LLVM auto-vectorization | JS/WASM VM overhead |
| **Geometry, Spatial & Physics** | Built-in **2D BVH** (**10.7 µs build / 93 ns query / 98 ns raycast**), **Shewchuk `orient2d`**, **Convex Hull**, **RDP**, **One-Euro Filter**, **XPBD** (**1.14 µs/step**) | External crates | JS physics/geometry libs (GC pauses) |
| **Vector Canvas, SVG & Charts** | **Infinite `0.05×..64×` GPU Canvas** (`897 KB`, **0.072 ms / 500 strokes**), **Zero-alloc SVG** (**0.74 µs/icon**), **1M-pt LTTB** (**0.25 ms**, 4.0B pts/s), **1024-pt FFT** (**0.99 µs**, 1.01M FFTs/s), **DAG Node-Graph** (`10.3 KB`) | External crates (`resvg`, custom paint) | Raster HTML `<canvas>` + JS charting libs |
| **Audio Engine** | Built-in **48kHz 4-bus mixer** (`368 B` `__data`, `307 KB` `__bss`, `96 B` voice), WAV codec, **Dekker-safe lazy SampleBank & stream ring**, EQ/Reverb/Delay/Comp, **Pluck/FM/Pad**, **555x RT** | External crates | Web Audio API (GC/browser sandbox) |
| **Safety, ABI & Packaging** | **0 per-frame allocs**, guard canaries, **atomic `MfFaultCallback`**, **runtime `mf_abi_is_compatible()`**, **`make install` + `pkg-config`** | Rust memory safety (Cargo crate) | JS GC pauses + WebContent process crashes |

---

## Apple Silicon Benchmarks (v6.0.0 ReleaseFast)

Verified with `zig build bench -Doptimize=ReleaseFast` and `zig build verify-all -Doptimize=ReleaseFast` (`clang -O3 -arch arm64`, Zig 0.17.0) on Apple Silicon:

| ID | Benchmark | Workload | Throughput / Result | Latency |
|---|---|---|---|---|
| `[1]` | **NEON `cull_rects`** | 16,384 rects × 2,000 iters (32.7M rects, `mf_asm_cull_rects_aos`) | **2,584–2,916 M rects/s** | 0.34–0.39 ns / rect |
| `[2]` | **NEON `minmax_f32`** | 65,536 floats × 2,000 iters (524 MB, `mf_asm_minmax_f32`) | **68.98 GB/s** (17,246 M f32/s) | — |
| `[3]` | **Oklab `color_lerp`** | 2,000,000 perceptual color blends (SIMD Chebyshev + Halley `cbrt`) | **28.25–33.20 M ops/s** | **30.12–35.40 ns / op** |
| `[4]` | **NEON `is_ascii`** | 64 KB × 4,000 iters (262 MB, ASM 128B/iter) | **214.01 GB/s** | — |
| `[4b]` | **NEON `utf8_analyze`** | 64 KB × 4,000 iters (262 MB, 64B NEON ASCII prefix fast-skip) | **116.54–122.76 GB/s** | — |
| `[5]` | **`SlabPool` alloc + free** | 2,000,000 canaried generational pairs | **199.56 M pairs/s** | 5.01 ns / pair |
| `[6]` | **`StringInterner` lookup** | 4,000,000 FNV-1a lookups (512 strings) | **99.64 M ops/s** | 10.04 ns / lookup |
| `[7]` | **`MpscQueue` (4P / 1C)** | 400,000 concurrent messages (`66 KB` queue) | **8.65 M msgs/s** | 115.6 ns / msg |
| `[8]` | **`JobPool.parallel_for`** | 262,144 compute elements (4 workers + main, 0% idle) | **4.02x speedup** | 7.90 ms → 1.96 ms |
| `[9]` | **2-Pass Flexbox Solver** | 1,021-node nested tree × 5,000 solves | **47,018 solves/s** | **21.27 µs / solve** |
| `[10]` | **GapBuffer Mid-File Edits** | 10,000-line doc, 100,000 localized edits | **22.82 M edits/s** | **43.83 ns / edit** |
| `[11]` | **Zero-Alloc Syntax Highlighter** | 10,000 lines Zig × 50 passes (256B LUT + O(1) keyword hash) | **278.56 M tokens/s** (**0.55 ms** / 10k lines) | **0.055 µs / line** |
| `[12]` | **Reactive Signal DAG Flush** | Diamond DAG (`A → B,C → D` + observer, 500K flushes) | **12.00–16.32 M ops/s** | **61.3–83.3 ns / op** |
| `[12b]` | **Keymap Chord Dispatch** | 32 bindings, 1,000,000 stroke dispatches (`⌘K ⌘C`) | **56.88 M ops/s** | **17.6 ns / op** |
| `[13]` | **LTTB Downsampling** | 1,000,000 → 1,000 points × 40 passes (8-wide NEON + O(1) avg_x) | **4,003.2 M pts/s** | **0.25 ms / pass** |
| `[14]` | **1024-pt Radix-2 Real FFT** | 1,024 samples + Hann window × 50,000 passes (`mf_asm_fft_butterfly_f32`) | **1,007,881 FFTs/s** | **0.99 µs / FFT** |
| `[15]` | **SVG Parse + Triangulate + AA Stroke** | All 32 built-in icons × 400 passes (12,800 icons) | **1,360,177 icons/s** | **0.74 µs / icon** |
| `[16]` | **Pro Audio DSP (256-frame block)** | Pluck + 2-Op FM + 3-Band EQ + Freeverb + Comp × 4,000 blocks (`mf_asm_stereo_gain_pan_f32` + `mf_asm_audio_*`) | **555x real-time @ 48kHz** | **9.61 µs / block** |
| `[17]` | **Canvas 500-Stroke GPU Mesh** | 500 strokes (380 visible, 120 offscreen culled) × 200 frames | **13,853 fps** (29,572 verts, 38,658 tris, 120 culled) | **0.072 ms / frame** |
| `[18]` | **OKLCH Halley-Newton + sRGB** | 2,000,000 out-of-gamut constant-L/H clip + sRGB evals (SIMD f32 + Estrin) | **25.98 M ops/s** | **38.49 ns / op** |
| `[19]` | **ARM64 NEON ASM Kernels (64K)** | `is_ascii` (8K×64KB), `minmax_f32` (4K×256KB), `dot_f32` (4K×512KB) | **`is_ascii` 205.59 GB/s** · **`minmax` 69.90 GB/s** · **`dot` 144.94 GB/s** (Zig `simd.zig` dispatches directly to ASM) | — |
| `[20]` | **O(N) 4-Pass LSD Radix Sort** | 100,000 random `u32` key/payload pairs × 60 sorts (`mf_asm_radix_hist4_u32`) | **340.1 M pairs/s** | **0.294 ms / sort** |
| `[21]` | **Flat 2D BVH (1,000 items)** | 1,000 builds, 50,000 rect queries, 50,000 slab raycasts | **10.73 µs build** · **93 ns query** · **98 ns raycast** | 0.093 µs / 0.098 µs |
| `[22]` | **XPBD 2D Elastic Physics** | 16-link pinned chain × 8 substeps × 20,000 steps | **875,957 steps/s** | **1.14 µs / step** |
| `[23]` | **ARM64 NEON ASM 28-Kernel (Part 1)** | `audio_mix_add`, `fft_butterfly`, `lerp`, `find_newlines`, `mem_zero_128`, `mat4_mul_vec4_batch` | **`mix_add` 278.0 GB/s** · **`fft_bfly` 248.2 GB/s** · **`lerp` 278.4 GB/s** · **`newlines` 61.2 GB/s** · **`zero128` 123.8 GB/s** · **`mat4x4v` 135.1 GB/s** | — |
| `[24]` | **ARM64 NEON ASM v2 (9 New Kernels)** | `utf8_count_cp`, `mul_f32`, `stereo_gain_pan`, `tanh_approx`, `srgb_to_linear`, `lttb_bucket`, `cull_rects_aos`, `bvh_aabb_test4`, `bvh_ray_slab4` | **`utf8_cp` 174.4 GB/s** · **`mul` 273.0 GB/s** · **`pan` 160.9 GB/s** · **`tanh` 75.3 GB/s** · **`srgb` 38.7 GB/s** · **`lttb` 4,484 M/s** · **`aos` 2,584 M/s** | **`aabb4` 1.26 ns** · **`ray4` 1.86 ns** |
| `[CSS]` | **CSS Grid Level 2 + 3D Mat4 SLERP** | 512-node COW-interned Grid (`347 KB` tree) + Thomas 3D SLERP | **30,769 solves/s** · **9.0 M SLERP/s** (`0.075–0.099 ms` Metal encode, 23 draws) | **32.5 µs / solve** · **0.11 µs / op** |
| `[DOM]` | **Retained HTML/CSS DOM + CoreText Wrap** | 201-node DOM (`553 KB` bitset-pooled) + `MFDomHost` (54 draws, `0.099 ms` encode) | **35,211 DOM solves/s** · **18,939 CoreText dirty/s** · **333 M clean/s** | **28.4 µs DOM** · **52.8 µs CoreText** · **0.003 µs clean** |

---

## Quickstart, Installation & Packaging

### Requirements
- macOS on Apple Silicon (`arm64`)
- [Zig 0.17.0+](https://ziglang.org/) and macOS Command Line Tools (`clang`, `libtool`)

### Build, Verify, Benchmark & Launch Studio / Pure-C11 Pulse App
```bash
# Run everything: Zig unit tests + all 19 C/ObjC suites (-Werror) + Showcase, 16 Studio & 2 Pure-C11 DomApp Retina GPU snapshots
zig build verify-all -Doptimize=ReleaseFast

# Build and launch the 100% pure-C11 MetalForge Pulse DOM desktop app (ZERO Objective-C!)
zig build dom-app -Doptimize=ReleaseFast && ./zig-out/bin/MetalForgeDomApp

# Headless offscreen Retina GPU snapshot verification for Pure-C11 MetalForgeDomApp (2 Retina PNGs)
zig build verify-dom-app -Doptimize=ReleaseFast

# Build and launch MetalForge Studio (9-tab interactive native macOS companion app, incl. Tab 9 HTML+CSS & <mf-*> Tools)
zig build companion -Doptimize=ReleaseFast && ./zig-out/bin/MetalForgeStudio

# Headless offscreen Retina GPU snapshot verification for MetalForge Studio (16 Retina PNGs)
zig build verify-companion -Doptimize=ReleaseFast

# Build and launch the interactive Showcase app
zig build showcase -Doptimize=ReleaseFast && ./zig-out/bin/MetalForgeShowcase

# Run all 19 C/ObjC integration test suites (clang -O2 -Wall -Wextra -Werror)
zig build test-c

# Run all ReleaseFast core microbenchmarks
zig build bench -Doptimize=ReleaseFast

# Build unified static archive (build/libmetalforge.a) for C / Objective-C / Swift apps
make lib
```

### Installing & Consuming via `make install` + `pkg-config`

MetalForge v6.0.0 installs its unified static archive (`libmetalforge.a`), all 30 headers (`include/metalforge/*.h`, including `mf_dom_tools.h` and `mf_dom_app.h`), and a `pkg-config` descriptor (`metalforge.pc` generated from `metalforge.pc.in`):

```bash
# Install to /usr/local (override PREFIX or DESTDIR as needed)
make install PREFIX=/usr/local

# Or install to a custom prefix for isolated builds:
make install PREFIX=$HOME/.local
export PKG_CONFIG_PATH="$HOME/.local/lib/pkgconfig:${PKG_CONFIG_PATH}"

# Validate pkg-config metadata and inspect flags
pkg-config --validate metalforge
pkg-config --modversion metalforge   # 6.0.0
pkg-config --cflags --libs metalforge
```

Compile and link a C or Objective-C consumer against the installed library with runtime ABI verification:

```c
#include <metalforge.h>
#include <stdio.h>

int main(void) {
    if (!mf_abi_is_compatible()) {
        fprintf(stderr, "MetalForge ABI mismatch: header=%u lib=%u\n",
                MF_ABI_VERSION, mf_abi_version());
        return 1;
    }

    // Perceptual OKLCH -> Halley gamut-clipped sRGB + APCA-W3 contrast
    MfColor4 accent = mf_oklch_to_srgb((MfOklch){ 0.68f, 0.22f, 255.0f, 1.0f });
    MfColor4 bg     = mf_oklch_to_srgb((MfOklch){ 0.16f, 0.02f, 255.0f, 1.0f });
    float apca_lc   = mf_oklch_contrast_apca(accent, bg);

    printf("MetalForge %s (ABI %u) rgb=(%.3f, %.3f, %.3f) APCA Lc=%.1f\n",
           mf_version_string(), mf_abi_version(), accent.r, accent.g, accent.b, apca_lc);
    return 0;
}
```

```bash
clang -O3 -arch arm64 -Wall -Wextra -Werror app.c $(pkg-config --cflags --libs metalforge) -lm -o app && ./app

# Uninstall cleanly
make uninstall PREFIX=/usr/local
```

### Using in a Zig Project
Add MetalForge to `build.zig.zon`, then import `@import("metalforge")`:
```zig
const mf = @import("metalforge");

// Björn Ottosson OKLCH + Halley gamut clipping + APCA-W3 / WCAG 2.1 + Seed Themes
const palette = mf.oklch.paletteFromSeed(255.0, 0.22, true);
const theme   = mf.style.styleFromOklchSeed(255.0, 0.22, true, @intFromEnum(mf.style.StylePresetId.liquid_glass));
const lc      = mf.oklch.contrastApca(palette.ink_primary, palette.bg);

// Flat zero-alloc 2D BVH + XPBD elastic physics + One-Euro adaptive pointer filter
var bvh: mf.geom_physics.Bvh2D = undefined;
bvh.build(item_rects, null);
const hit = bvh.raycast(0.0, 0.0, 1.0, 0.0, 1000.0);

// 128B-aligned Chase-Lev WorkStealingDeque & O(N) LSD Radix Sort
mf.concurrent.radixSortU32Pairs(keys, payloads, scratch_keys, scratch_payloads);

// Production Multi-Bus Pro Audio DSP (SampleBank + FX Rack + Instruments)
mf.audio.setEq(2.5, -1.0, 3.0);
mf.audio.setReverb(0.75, 0.35, 0.28);
mf.audio.playPluck(60.0, 0.25, 0.72, -0.2, 0.55);
```

### Pure-C11 Native macOS Metal Desktop App (`mf_dom_app_run` — Zero Objective-C)
Launch a full 120Hz Apple Silicon Metal window with declarative HTML + CSS Grid, OKLCH themes, live Dark/Light tracking, VoiceOver accessibility, and 0% idle sleep in pure C11:
```c
#include <metalforge.h>

static void on_click(MfDom *dom, MfDomEvent *e, void *ud) {
    (void)e;
    mf_dom_set_text_cstr(dom, mf_dom_get_by_id(dom, "msg"), "Zero ObjC. Zero JS. 120Hz Metal!");
    mf_dom_app_toast((MfDomApp *)ud, "Hello from pure C11", 0x38BDF8u, 2.0f);
}

static void on_mount(MfDomApp *app, MfDom *dom, void *ud) {
    (void)ud;
    mf_dom_apply_oklch_seed(dom, 250.0f, 0.22f, mf_dom_app_is_dark_mode(app), MF_STYLE_LIQUID_GLASS);
    mf_dom_mount_html_cstr(dom, MF_DOM_INVALID,
        "<main style='display:grid; gap:12px; padding:24px; background:var(--mf-bg); height:100%;'>"
        "  <h1>MetalForge Pure-C11</h1>"
        "  <p id='msg'>Click below to trigger a native C11 event + toast.</p>"
        "  <button id='go'>Launch</button>"
        "</main>");
    mf_dom_on(dom, mf_dom_get_by_id(dom, "go"), MF_EVT_CLICK, on_click, app);
}

int main(void) {
    MfDomAppConfig cfg = mf_dom_app_config_default("MetalForge App", 720.0f, 420.0f);
    cfg.on_mount = on_mount;
    return mf_dom_app_run(&cfg);
}
```
```bash
clang -std=c11 -O3 -arch arm64 -Wall -Wextra -Werror app.c $(pkg-config --cflags --libs metalforge) -lm -o app && ./app
```

### Using in an Objective-C / Metal Project (Unified DOM & `<mf-*>` Native Elements)
Link `libmetalforge.a` (or `$(pkg-config --cflags --libs metalforge)`) and `#import <metalforge.h>` (which includes all 25 C headers — including `mf_version.h`, `mf_css.h`, `mf_dom.h`, `mf_dom_tools.h`, `mf_dom_app.h`, `mf_oklch.h`, `mf_geom.h`, `mf_simd.h`, `mf_memory.h`, `mf_concurrent.h`, `mf_canvas.h`, `mf_svg.h`, `mf_charts.h`, `mf_style.h`, `mf_audio.h`, `mf_flexbox.h`, `mf_reactive.h`, and `mf_text_buffer.h` — plus `mf_metal.h`, `mf_ui.h`, `mf_css_metal.h`, and `mf_dom_metal.h` under `__OBJC__`):
```objc
// Runtime ABI check + optional lock-free safety fault hook
NSCAssert(mf_dom_abi_is_compatible(), @"MetalForge ABI mismatch");
mf_dom_safety_set_fault_callback(my_fault_logger, NULL);

// Unified Zero-GC Declarative HTML + CSS Grid + <mf-*> Native Elements (standalone OR sub-rect)
MFDomHost *webHost = [[MFDomHost alloc] initWithMetalContext:ctx];
[webHost applyOklchSeedHue:255.0f chroma:0.22f dark:YES basePreset:MF_STYLE_LIQUID_GLASS];
[webHost mountHTML:
    @"<style>"
     "  .grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 14px; padding: 16px; }"
     "  .card { background: var(--mf-surface); border: 1px solid var(--mf-border);"
     "          border-radius: var(--mf-radius-md); corner-squircle: 4.0; padding: 14px; }"
     "</style>"
     "<div id='root' class='grid'>"
     "  <section class='card'>"
     "    <h3><mf-svg icon='sparkles' /> Zero-GC DOM</h3>"
     "    <mf-color-wheel id='wheel' lightness='0.70' chroma='0.22' hue='255' />"
     "    <mf-safety-badge />"
     "  </section>"
     "  <section class='card'>"
     "    <mf-chart type='sparkline' data='12,28,22,45,39,68,84' fill='true' />"
     "    <mf-xpbd links='8' />"
     "  </section>"
     "  <section class='card'>"
     "    <mf-code-editor lang='zig'>const mf = @import(\"metalforge\");</mf-code-editor>"
     "    <button id='cta'>Trigger Pure-C Callback</button>"
     "  </section>"
     "</div>"];

uint32_t cta = mf_dom_get_by_id(webHost.dom, "cta");
mf_dom_spring_transition(webHost.dom, cta, "transform", 28.0f, 0.84f);
mf_dom_on(webHost.dom, cta, MF_EVT_CLICK, on_click_c, user_ctx);
[webHost syncSignals];
[webHost updateAndRenderInRect:contentRect dark:YES dt:dt time:nowSec];
```

---

## Documentation & Governance

- [Unified DOM Developer Guide & Cookbook (`mf_dom_*` & `<mf-*>`)](docs/DOM_API_GUIDE.md)
- [Complete v6.0.0 API Reference](docs/API_REFERENCE.md)
- [Architecture & GPU/ASM/CSS/DOM/DSP Pipeline Guide](docs/ARCHITECTURE.md)
- [Changelog](CHANGELOG.md)
- [Security & Memory Safety Policy](SECURITY.md)
- [Contributing Guide](CONTRIBUTING.md)

## License

MIT — see [LICENSE](LICENSE).
