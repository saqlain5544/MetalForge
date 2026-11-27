# MetalForge v6.0.0 Production — Zero-GC HTML+CSS Grid Web Engine, OKLCH Color, ARM64 NEON ASM, Geometry/XPBD, SVGs, Charts, Pro Audio & Any-Style UI

**A zero-dependency, production-packaged, pure-native macOS Apple Silicon framework written in Zig 0.17 + ARM64 NEON Assembly + Objective-C + Metal Shading Language — combining a Zero-GC Declarative HTML + CSS Grid Level 2 + Knuth-Plass Auto-Wrapping Web UI Engine (zero JavaScript, zero browser, zero GC), Björn Ottosson's OKLCH Perceptual Color Engine, 5 hand-tuned Mach-O ARM64 NEON assembly kernels (up to 133.8 GB/s), a 128-byte Apple Silicon L2 cache-line memory & lock-free concurrency engine, Computational Geometry & 2D BVH/XPBD physics, an infinite-zoom Native GPU Drawing Canvas, Zero-Alloc SVG & 1M-point Charts/FFT/DAG Node-Graphs, Production Multi-Bus Pro Audio DSP, 2-Pass CSS Flexbox, a GPU Code Editor, and a crash-free Any-Style UI kit.**

Build almost any desktop application — web-grade SaaS dashboards, DAWs, vector design tools, CAD/physics editors, financial terminals, IDEs, node editors, or hardware control surfaces — using **declarative HTML + CSS + pure Zig/C callbacks** OR **immediate-mode Any-Style widgets** (Liquid Glass, Neobrutalist, Cyberpunk HUD, Swiss Minimal, Tactile Hardware, WCAG AAA, or seed-generated OKLCH themes). Zero Electron. Zero WebView. Zero JavaScript GC pauses. Sub-millisecond GPU frames with automatic 0% idle sleep.

---

## MetalForge v6.0.0 Production Highlights

- **Zero-GC Declarative HTML + CSS DOM & Auto-Wrapping Engine (`src/dom.zig` + `src/css_parser.zig` + `include/mf_dom.h` + `src/mf_dom_metal.m`)** — Full web-style UI authoring compiled natively in Zig/C with zero GC and zero JavaScript:
  - **Single-Pass HTML & CSS Parsers**: Parse `<style>` sheets (compound selectors `.nav-tab.active`, `:hover`/`:active`/`:focus`, `:root` `var(--token)` custom properties, `@media (prefers-color-scheme)` & viewport breakpoints, `@keyframes`) and declarative HTML (`<div>`, `<section>`, `<h1>`–`<h6>`, `<p>`, `<span>`, `<blockquote>`, `<pre>`, `<badge>`, `<img>`, `<button>`, `<input>`, `<textarea>`, `<checkbox>`, `<switch>`, `<slider>`, `<progress>`, `<scroll>`) directly into a flat SoA Zig arena.
  - **Automatic Overflow Wrapping & Container Reflow**: Knuth-Plass dynamic-programming optimal line breaking + automatic word and UTF-8 grapheme-cluster mid-word breaking (`overflow-wrap: break-word`), inline-block flow wrapping, justified spacing, `-webkit-line-clamp` + ellipsis, and analytical wavy/dashed/dotted/double `text-decoration` via CoreText + O(1) LRU Retina texture cache.
  - **W3C Event Runtime & Embedded `MFDomHost`**: Capture/target/bubble pointer, scroll, focus, and keyboard dispatch directly into pure Zig/C callbacks (`mf_dom_on`). `MFDomHost` works both as a standalone `MFMetalSceneDelegate` and embedded inside any sub-rectangle of a larger app (`updateAndRenderInRect:dark:dt:time:` with hardware scissor clipping, live Dark/Light `@media` sync, and `lastLayoutUs` telemetry).
- **General CSS Styling, Grid Level 2 & 3D GPU Pipeline (`src/css*.zig` + `include/mf_css.h` + `src/mf_css_metal.m` + `src/mf_shaders.metal`)**:
  - **CSS Grid Level 2 & Positioning**: `minmax()`, `repeat()`, `auto-fit`/`auto-fill`, iterative `fr` water-filling, `span`, explicit/dense placement, `aspect-ratio`, Retina pixel snapping (**512-node Grid solve in ~180 µs/frame**), plus `static`/`relative`/`absolute`/`fixed`/`sticky` stacking contexts.
  - **Analytical GPU CSS Shaders (`mf_css_vs` / `mf_css_fs`)**: Independent 4-corner SDF + Apple G2 Superellipse squircles (`corner-squircle`), Evan Wallace analytical Gaussian `erf()` outer & inset box shadows, multi-stop (≤8) linear/radial/conic Oklab & sRGB gradients + IGN dithering, per-side dashed/dotted/double borders & outlines, `clip-path`, 4×4 GPU CSS `filter` color matrix, Dual-Kawase `backdrop-filter: blur()`, 3D projective `mat4` transforms with Thomas decomposition + quaternion SLERP (**0.11 µs/op**), and a GPU Image Texture Cache (`createImageFromRGBA8/CGImage/NSImage`, `loadImageFromFile:`).
  - **Phase-Aware macOS Trackpad Momentum Scroll & Fast-Tap Input (`src/mf_metal.m`, `src/mf_ui.m`, `src/anim.zig`)**: Native `NSEventPhase` + `momentumPhase` scroll physics preventing rubber-band fighting and stray overscroll, paired with reliable trackpad tap-to-click registration.
- **Björn Ottosson Perceptual OKLCH Color Engine (`src/oklch.zig` + `include/mf_oklch.h` + `src/mf_shaders.metal`)** — Zero-heap, NaN/Inf/NULL-proof perceptual color math across both CPU and GPU:
  - **Constant-`L`/`H` Halley-Newton sRGB Gamut Clipping (`mf_oklch_gamut_clip`)**: Analytic cusp intersection + Halley-Newton refinement clamps out-of-gamut chroma strictly onto the exact sRGB boundary with zero hue shifts (**12.21 M ops/s**, **81.87 ns/op** for full Halley gamut clip + sRGB conversion).
  - **APCA-W3 (0.0.98G-4g) & WCAG 2.1 Contrast Solvers**: Exact perceptual lightness contrast `Lc` (`[-108, +106]`, `mf_oklch_contrast_apca`), WCAG 2.1 luminance ratios (`[1, 21]`, `mf_oklch_contrast_wcag`), and binary-search lightness adjustment (`mf_oklch_ensure_contrast`) that guarantees target WCAG ratios while preserving hue and chroma.
  - **11-Step Tonal Ramps & Seed-Generated Any-Style Themes**: Generate perceptually uniform 50–950 tonal scales (`mf_oklch_tonal_ramp`), complete 15-token WCAG AA/AAA-verified UI palettes (`mf_oklch_palette_from_seed`), and re-skin any structural aesthetic preset from a single hue/chroma seed (`mf_style_from_oklch_seed`), with powerless achromatic hue interpolation (`MF_HUE_SHORTEST`/`LONGEST`/`INCREASING`/`DECREASING`).
  - **GPU Oklab Gradients & Mode 15 Analytical OKLCH Color Wheel**: Metal shader Modes 1, 2, and 10 (`MF_MAT_GRADIENT_V/H`, `MF_MAT_AURORA`) evaluate perceptual Oklab blending + Interleaved Gradient Noise (IGN) micro-dithering; Mode 15 (`MF_MAT_OKLCH_WHEEL` / `[ctx drawOklchWheel:...]`) renders a full analytical Hue-Chroma disc, hue ring + swatch, or annular hue ring with a crisp selection reticle in a **single SDF quad**.
- **5 Hand-Tuned Apple Silicon ARM64 NEON Assembly Kernels (`src/arm64_asm.S` + `include/mf_simd.h`)** — Pure-leaf Darwin Mach-O `arm64` assembly obeying strict AAPCS64 callee-saved discipline (never touching `x18`, `x19`–`x28`, or `d8`–`d15`):
  - **`mf_asm_dot_f32`**: 4-accumulator NEON `fmla v.4s` dot product hiding FMA latency — **133.84 GB/s** (`1.34x` vs. Zig NEON).
  - **`mf_asm_is_ascii`**: 64-byte/iter `ldp q0,q1` + `ldp q2,q3` + `orr` + `umaxv` ASCII validator — **124.42 GB/s** (`2.03x` vs. Zig NEON).
  - **`mf_asm_minmax_f32`**: 4× unrolled 16-float/iter IEEE 754-2008 NaN-ignoring `fminnm`/`fmaxnm` + `fminnmv`/`fmaxnmv` reduction — **117.47 GB/s** (`2.64x` vs. Zig NEON).
  - **`mf_asm_cull_rects_aabb`** & **`mf_asm_spring_step4_crit`**: 4-wide NEON SoA AABB frustum culling (`fcmgt` + `xtn` 4-byte packed visibility store) and branchless ~12-instruction 4-wide critically-damped analytical spring stepping.
- **128-Byte Apple Silicon L2 Cache-Line Memory Engine (`src/memory.zig` + `include/mf_memory.h`)** — Aligned to `MF_APPLE_CACHELINE = 128` bytes to eliminate false sharing across Apple Silicon P/E cores:
  - **`MfSmallBlockPool` (`mf_sballoc_*`)**: Zero-`malloc` segregated 6-class allocator (`32, 64, 128, 256, 512, 1024` bytes) with O(1) intrusive freelists, 128-byte cache-line slot isolation, head/tail guard canaries (`mf_sballoc_verify`), `0xDE` poison-on-free in `Debug`/`ReleaseSafe`, and exact `live_bytes`/`live_class_bytes` leak telemetry.
  - **`MfSlabPool`**, **`MfFrameArena`**, and **`MfStringInterner`**: Guard-canaried generational slabs (**172.91 M pairs/s**, 5.78 ns/pair), double-buffered 128B-aligned ping-pong frame arenas, and bounded O(1) FNV-1a string interning (**90.75 M lookups/s**, 11.02 ns/lookup).
- **Chase-Lev Work-Stealing Deque, O(N) LSD Radix Sort & NEON Exclusive Scans (`src/concurrent.zig` + `include/mf_concurrent.h`)**:
  - **`MfWorkStealingDeque` (`mf_wsdeque_*`)**: 128-byte cache-line-padded bounded lock-free Chase-Lev deque (owner LIFO bottom push/pop, multi-stealer FIFO top steal).
  - **O(N) 4-Pass 8-Bit LSD Radix Sort (`mf_radix_sort_u32_pairs`)**: Zero-alloc, skip-constant-byte stable key/payload sort for Z-ordered GPU draw items and particles — **100,000 pairs in 0.315 ms (317.6 M pairs/s)**.
  - **Zero-Alloc NEON Exclusive Prefix Sums (`mf_scan_exclusive_f32` / `mf_scan_exclusive_u32`)**, plus 128B-padded wait-free `MfEventRing`, Vyukov `MfMpscQueue` (**9.45 M msgs/s**), and `MfJobPool.parallel_for` (**4.47x speedup**).
- **Computational Geometry, Flat 2D BVH, One-Euro Filter & XPBD Elastic Physics (`src/geom_physics.zig` + `include/mf_geom.h`)** — Strictly zero per-frame heap allocations, bounded memory, and NaN/Inf/NULL-proof:
  - **Flat Cache-Friendly 2D BVH (`MfBvh2D`)**: 24-byte preorder nodes (up to 1,024 items / 2,048 nodes) — builds 1,000 items in **25.85 µs**, executes rect queries in **59 ns**, and front-to-back slab raycasts in **118 ns**.
  - **Robust 2D Geometry & Analytic SDFs**: Exact-sign Shewchuk adaptive `f64` orientation (`mf_geom_orient2d`), winding-number point-in-polygon (`mf_geom_point_in_poly`), in-place-safe Andrew's Monotone Chain convex hull (`mf_geom_convex_hull`), zero-recursion iterative stack-based Ramer-Douglas-Peucker simplification (`mf_geom_simplify_rdp`), and analytic rounded-box/segment SDFs + IQ polynomial smooth-min (`mf_sdf_smin`).
  - **Casiez One-Euro Adaptive Pointer Filter (`MfOneEuroFilter`)** & **2D XPBD Elastic Physics (`MfXpbdWorld`)**: Velocity-adaptive low-pass pointer smoothing and Extended Position-Based Dynamics (up to 128 bodies, 256 distance constraints, compliance, pinning, impulses, and boundary restitution) — 16-link chain × 8 substeps in **1.39 µs/step (721,845 steps/s)**.
- **Native GPU Drawing Canvas (`src/canvas.zig` + `MFUICtx drawingCanvas:`)** — Infinite `0.05×..64×` Retina zoom/pan, 9 tools (`PEN`, `MARKER`, `GLOW_BRUSH`, `LINE`, `RECT`, `ELLIPSE`, `ARROW`, `ERASER`, `PAN`), Force Touch / velocity variable-width Catmull-Rom ink, 8 layers, O(1) non-destructive undo/redo, 4-wide NEON SoA AABB frustum culling into 1-draw-call 32-byte `MfVecVertex` GPU meshes (**0.103 ms/frame / 9,750 fps** for 500 strokes), 64-sample coalesced Force Touch pointer ring (`MF_MAX_POINTER_SAMPLES`), and zero-alloc `<svg>` export.
- **Zero-Alloc SVG Engine, 1M-Point Charts, 1024-pt FFT & Interactive DAG Node-Graphs (`src/svg.zig` + `src/charts.zig`)** — Full SVG path `d` + XML `<svg>` loader, concave ear-clipping triangulator, AA stroke tessellator, and 32 built-in icons (**0.82 µs/icon**, 1.22M icons/s) feeding the single-draw-call GPU 2D Vector Mesh pipeline; 1M-point LTTB downsampling (**1.17 ms**, 852.0 M pts/s), OHLC candlesticks, vector donuts, 1024-pt Radix-2 Real FFT (**6.03 µs/FFT**), and cycle-guarded 128-node DAG Node-Graph.
- **Production Multi-Bus Pro Audio DSP (`src/audio_codec.zig` + `src/audio.zig` + `src/mf_audio_mac.c`)** — Zero-alloc 8/16/24/32-bit PCM & f32 WAV codec + 4-point Hermite cubic resampler, Dekker-guarded generational `SampleBank`, 4-bus mixer (`MASTER`/`MUSIC`/`SFX`/`VOICE`) with peak/RMS metering, zero-cost-bypass Studio FX Rack (3-Band RBJ EQ, Freeverb Reverb, 500ms Ping-Pong Delay, Soft-Knee Compressor), Karplus-Strong plucked strings, 2-Op FM, 3-Osc detuned supersaw pad, and 32,768-frame lock-free SPSC PCM streaming ring (**33.98 µs / 256-frame block = 157x real-time @ 48kHz**).
- **Universal Any-Style Design Tokens, Crash-Free Fault Hook & Production Packaging (`src/style.zig`, `include/mf_version.h`, `Makefile`, `metalforge.pc.in`, CI)** — 6 radical aesthetic presets + OKLCH seed re-skinning + perceptual OKLCH theme morphing, 16-level scoped `pushStyle:`/`popStyle`, automatic end-of-frame scope unwinding, live atomic `MfSafetyStats` with lock-free user telemetry callback (`mf_safety_set_fault_callback`), runtime binary ABI contract (`mf_version_string()` / `mf_abi_version()` / `mf_abi_is_compatible()`), `make install` / `pkg-config` consumer packaging, GitHub Actions Apple Silicon CI (`.github/workflows/ci.yml`), [`CHANGELOG.md`](CHANGELOG.md), [`SECURITY.md`](SECURITY.md), and [`CONTRIBUTING.md`](CONTRIBUTING.md).

### Built on the Native macOS Foundation
- **Hybrid 2048×2048 R8 Glyph Atlas + CoreText BGRA8 Text (`src/mf_metal.m`)**: Single-draw-call instanced text (16,384 base + 4,096 overlay glyphs, quarter-pixel subpixel X) with nanosecond NEON routing of Arabic Harakat/Tashkeel, Hebrew RTL, CJK, and Color Emoji+ZWJ to an O(1) CoreText LRU cache.
- **Per-Instance Rounded SDF Clipping & 16 GPU SDF Material Modes (`src/mf_shaders.metal`)**: Analytic rounded-corner clipping across all **7 visual Metal pipelines** with zero stencil cost, real-time half-res **Dual-Kawase GPU Backdrop Blur** (`MF_MAT_BACKDROP_BLUR`, 0.00ms when unused), diagnostic squiggles (`MF_MAT_SQUIGGLE`), and Mode 15 **Analytical OKLCH Color Wheel** (`MF_MAT_OKLCH_WHEEL`).
- **2-Pass CSS Flexbox, Gap-Buffer Code Editor, Reactive DAG & Chord Keymaps**: Zero-alloc 2,048-node `MfFlexTree` (**23.11 µs** for 1,021 nodes), 4 MiB Gap Buffer (**40.65 ns/edit**) + 5-language zero-alloc syntax highlighter (**42.58 M tokens/s**) + native 120Hz GPU `codeEditor:`, 256-slot topological `MfSignalStore` (**50.1 ns/flush**) with 0% idle auto-wake, and hierarchical `⌘K ⌘S` `MfKeymap` (**18.7 ns/dispatch**).

---

## MetalForge v6.0 vs. GPUI & Tauri

| Capability | MetalForge v6.0.0 | GPUI (Zed) | Tauri v2 (WebView) |
|---|---|---|---|
| **Core Stack** | Zig 0.17 + ARM64 NEON ASM + ObjC + Metal (zero deps) | Rust + Metal / Vulkan / DX12 | Rust backend + WKWebView (HTML/CSS/JS) |
| **Declarative Web UI & Layout** | **Zero-GC HTML + CSS DOM**, **CSS Grid L2** (**~180 µs / 512 nodes**), **Knuth-Plass auto-wrapping**, **3D projective transforms**, **analytical `erf()` shadows & squircles**, **pure Zig/C events (0 B GC)** | Imperative Rust `div()` builder (Flexbox/Taffy) | Full browser engine (high RAM + JS GC pauses) |
| **Perceptual Color & Shaders** | **Björn Ottosson OKLCH + Halley gamut clip** (**12.21 M ops/s**), **APCA-W3 & WCAG 2.1**, **GPU Oklab gradients + Mode 15 OKLCH Wheel** | sRGB/HSLA tokens | CSS `oklch()` (browser layout/repaint cost) |
| **ARM64 Hardware Acceleration** | **5 hand-tuned Mach-O ARM64 NEON ASM kernels** (**up to 133.8 GB/s**), **128B L2 cache-line allocators/deques**, **O(N) LSD Radix Sort** (**317.6 M pairs/s**) | Rust LLVM auto-vectorization | JS/WASM VM overhead |
| **Geometry, Spatial & Physics** | Built-in **2D BVH** (**59 ns query / 118 ns raycast**), **Shewchuk `orient2d`**, **Convex Hull**, **RDP**, **One-Euro Filter**, **XPBD** (**1.39 µs/step**) | External crates | JS physics/geometry libs (GC pauses) |
| **Vector Canvas, SVG & Charts** | **Infinite `0.05×..64×` GPU Canvas** (**0.103 ms / 500 strokes**), **Zero-alloc SVG** (**0.82 µs/icon**), **1M-pt LTTB** (**1.17 ms**), **1024-pt FFT** (**6.03 µs**), **DAG Node-Graph** | External crates (`resvg`, custom paint) | Raster HTML `<canvas>` + JS charting libs |
| **Audio Engine** | Built-in **48kHz 4-bus mixer**, WAV codec, **Dekker-safe SampleBank**, EQ/Reverb/Delay/Comp, **Pluck/FM/Pad**, **157x RT** | External crates | Web Audio API (GC/browser sandbox) |
| **Safety, ABI & Packaging** | **0 per-frame allocs**, guard canaries, **atomic `MfFaultCallback`**, **runtime `mf_abi_is_compatible()`**, **`make install` + `pkg-config`** | Rust memory safety (Cargo crate) | JS GC pauses + WebContent process crashes |

---

## Apple Silicon Benchmarks (v6.0.0 ReleaseFast)

Verified with `zig build bench -Doptimize=ReleaseFast` and `zig build verify-all -Doptimize=ReleaseFast` (`clang -O3 -arch arm64`, Zig 0.17.0) on Apple Silicon:

| ID | Benchmark | Workload | Throughput / Result | Latency |
|---|---|---|---|---|
| `[1]` | **NEON `cull_rects`** | 16,384 rects × 2,000 iters (32.7M rects) | **1,316.0 M rects/s** | 0.76 ns / rect |
| `[2]` | **NEON `minmax_f32`** | 65,536 floats × 2,000 iters (524 MB) | **31.56 GB/s** (7,891.0 M f32/s) | — |
| `[3]` | **Oklab `color_lerp`** | 2,000,000 perceptual color blends | **8.05 M ops/s** | 124.19 ns / op |
| `[4]` | **NEON `is_ascii`** | 64 KB × 4,000 iters (262 MB) | **56.29 GB/s** | — |
| `[4b]` | **NEON `utf8_analyze`** | 64 KB × 4,000 iters (262 MB) | **12.12 GB/s** | — |
| `[5]` | **`SlabPool` alloc + free** | 2,000,000 canaried generational pairs | **172.91 M pairs/s** | 5.78 ns / pair |
| `[6]` | **`StringInterner` lookup** | 4,000,000 FNV-1a lookups (512 strings) | **90.75 M ops/s** | 11.02 ns / lookup |
| `[7]` | **`MpscQueue` (4P / 1C)** | 400,000 concurrent messages | **9.45 M msgs/s** | 105.8 ns / msg |
| `[8]` | **`JobPool.parallel_for`** | 262,144 compute elements (4 workers + main) | **4.47x speedup** | 8.70 ms → 1.95 ms |
| `[9]` | **2-Pass Flexbox Solver** | 1,021-node nested tree × 5,000 solves | **43,269 solves/s** | **23.11 µs / solve** |
| `[10]` | **GapBuffer Mid-File Edits** | 10,000-line doc, 100,000 localized edits | **24.60 M edits/s** | **40.65 ns / edit** |
| `[11]` | **Zero-Alloc Syntax Highlighter** | 10,000 lines Zig × 50 passes | **42.58 M tokens/s** (3.58 ms / 10k lines) | **0.358 µs / line** |
| `[12]` | **Reactive Signal DAG Flush** | Diamond DAG (`A → B,C → D` + observer, 500K flushes) | **19.95 M ops/s** | **50.1 ns / op** |
| `[12b]` | **Keymap Chord Dispatch** | 32 bindings, 1,000,000 stroke dispatches (`⌘K ⌘C`) | **53.51 M ops/s** | **18.7 ns / op** |
| `[13]` | **LTTB Downsampling** | 1,000,000 → 1,000 points × 40 passes | **852.0 M pts/s** | **1.17 ms / pass** |
| `[14]` | **1024-pt Radix-2 Real FFT** | 1,024 samples + Hann window × 50,000 passes | **165,883 FFTs/s** | **6.03 µs / FFT** |
| `[15]` | **SVG Parse + Triangulate + AA Stroke** | All 32 built-in icons × 400 passes (12,800 icons) | **1,219,067 icons/s** | **0.82 µs / icon** |
| `[16]` | **Pro Audio DSP (256-frame block)** | Pluck + 2-Op FM + 3-Band EQ + Freeverb + Comp × 4,000 blocks | **157x real-time @ 48kHz** | **33.98 µs / block** |
| `[17]` | **Canvas 500-Stroke GPU Mesh** | 500 strokes (380 visible, 120 offscreen culled) × 200 frames | **9,750 fps** (29,572 verts, 38,658 tris, 120 culled) | **0.103 ms / frame** |
| `[18]` | **OKLCH Halley-Newton + sRGB** | 2,000,000 out-of-gamut constant-L/H clip + sRGB evals | **12.21 M ops/s** | **81.87 ns / op** |
| `[19]` | **ARM64 NEON ASM Kernels (64K)** | `is_ascii` (8K×64KB), `minmax_f32` (4K×256KB), `dot_f32` (4K×512KB) | **`is_ascii` 124.42 GB/s** (`2.03x` vs Zig 61.23) · **`minmax` 117.47 GB/s** (`2.64x` vs 44.54) · **`dot` 133.84 GB/s** (`1.34x` vs 99.72) | — |
| `[20]` | **O(N) 4-Pass LSD Radix Sort** | 100,000 random `u32` key/payload pairs × 60 sorts | **317.6 M pairs/s** | **0.315 ms / sort** |
| `[21]` | **Flat 2D BVH (1,000 items)** | 1,000 builds, 50,000 rect queries, 50,000 slab raycasts | **25.85 µs build** · **59 ns query** · **118 ns raycast** | 0.059 µs / 0.118 µs |
| `[22]` | **XPBD 2D Elastic Physics** | 16-link pinned chain × 8 substeps × 20,000 steps | **721,845 steps/s** | **1.39 µs / step** |
| `[CSS]` | **CSS Grid Level 2 + 3D Mat4 SLERP** | 512-node Grid solve + Thomas 3D matrix decompose/SLERP | **5,650 solves/s** · **9.0 M SLERP/s** | **177 µs / solve** · **0.11 µs / op** |
| `[DOM]` | **Retained HTML/CSS DOM + CoreText Wrap** | Full CoreText `MFDomHost` app (`dirty` vs `clean` skip); 201-node DOM | **8,368 dirty solves/s** · **200 M clean/s** | **119.5 µs dirty** · **0.005 µs clean** |

---

## Quickstart, Installation & Packaging

### Requirements
- macOS on Apple Silicon (`arm64`)
- [Zig 0.17.0+](https://ziglang.org/) and macOS Command Line Tools (`clang`, `libtool`)

### Build, Verify, Benchmark & Launch Studio
```bash
# Run everything: Zig unit tests + all 17 C/ObjC suites (-Werror) + Showcase & 15 Studio Retina GPU snapshots
zig build verify-all -Doptimize=ReleaseFast

# Build and launch MetalForge Studio (9-tab interactive native macOS companion app, incl. Tab 9 HTML+CSS Web UI)
zig build companion -Doptimize=ReleaseFast && ./zig-out/bin/MetalForgeStudio

# Headless offscreen Retina GPU snapshot verification for MetalForge Studio (15 Retina PNGs)
zig build verify-companion -Doptimize=ReleaseFast

# Build and launch the interactive Showcase app
zig build showcase -Doptimize=ReleaseFast && ./zig-out/bin/MetalForgeShowcase

# Run all 17 C/ObjC integration test suites (clang -O2 -Wall -Wextra -Werror)
zig build test-c

# Run all ReleaseFast core microbenchmarks
zig build bench -Doptimize=ReleaseFast

# Build unified static archive (build/libmetalforge.a) for C / Objective-C / Swift apps
make lib
```

### Installing & Consuming via `make install` + `pkg-config`

MetalForge v6.0.0 installs its unified static archive (`libmetalforge.a`), all 28 headers (`include/metalforge/*.h`), and a `pkg-config` descriptor (`metalforge.pc` generated from `metalforge.pc.in`):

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

### Using in an Objective-C / Metal Project
Link `libmetalforge.a` (or `$(pkg-config --cflags --libs metalforge)`) and `#import <metalforge.h>` (which includes all 23 C headers — including `mf_version.h`, `mf_css.h`, `mf_dom.h`, `mf_oklch.h`, `mf_geom.h`, `mf_simd.h`, `mf_memory.h`, `mf_concurrent.h`, `mf_canvas.h`, `mf_svg.h`, `mf_charts.h`, `mf_style.h`, `mf_audio.h`, `mf_flexbox.h`, `mf_reactive.h`, and `mf_text_buffer.h` — plus `mf_metal.h`, `mf_ui.h`, `mf_css_metal.h`, and `mf_dom_metal.h` under `__OBJC__`):
```objc
// Runtime ABI check + optional lock-free safety fault hook
NSCAssert(mf_abi_is_compatible(), @"MetalForge ABI mismatch");
mf_safety_set_fault_callback(my_fault_logger, NULL);

// Zero-GC Declarative HTML + CSS Grid Web UI (standalone OR embedded in any sub-rect)
MFDomHost *webHost = [[MFDomHost alloc] initWithMetalContext:ctx];
[webHost mountHTML:
    @"<style>"
     "  .grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 14px; padding: 16px; }"
     "  .card { background: oklch(0.22 0.02 258deg); border-radius: 14px; corner-squircle: 4.0; padding: 14px; }"
     "</style>"
     "<div class='grid'>"
     "  <section class='card'><h3>Zero-GC DOM</h3><p>Auto-wrapping Knuth-Plass text!</p></section>"
     "  <button id='cta'>Trigger Pure-C Callback</button>"
     "</div>"];
mf_dom_on(webHost.dom, mf_dom_get_by_id(webHost.dom, "cta"), MF_EVT_CLICK, on_click_c, user_ctx);
[webHost updateAndRenderInRect:contentRect dark:YES dt:dt time:nowSec];

// Re-skin Liquid Glass from any OKLCH seed hue & chroma
MfThemeSpec seeded = mf_style_from_oklch_seed(255.0f, 0.22f, true, MF_STYLE_LIQUID_GLASS);
[ui applyThemeSpec:seeded];

// Single-quad GPU Mode 15 Analytical OKLCH Perceptual Color Wheel
[ctx drawOklchWheel:wheelRect lightness:0.72f maxChroma:0.24f
        selectedHue:255.0f style:0.0f clip:mf_no_clip() overlay:NO];

// Infinite-zoom Native GPU Drawing Canvas (coalesced Force Touch input -> 1-draw-call mesh)
MfCanvasWidgetResult cr = [ui drawingCanvas:"studio_canvas" rect:canvasRect
                                     canvas:canvas brush:&brush showGrid:YES];

// Live crash-free leak & fault badge (0 leaks · 0 faults · 0 unbalanced)
[ui safetyBadge:badgeRect];
```

---

## Documentation & Governance

- [Architecture & GPU/ASM/CSS/DOM/DSP Pipeline Guide](docs/ARCHITECTURE.md)
- [Complete v6.0.0 API Reference](docs/API_REFERENCE.md)
- [Changelog](CHANGELOG.md)
- [Security & Memory Safety Policy](SECURITY.md)
- [Contributing Guide](CONTRIBUTING.md)

## License

MIT — see [LICENSE](LICENSE).
