# Changelog

All notable changes to MetalForge are documented in this file.
This project adheres to Semantic Versioning (`MF_VERSION_MAJOR.MF_VERSION_MINOR.MF_VERSION_PATCH`) and exposes a runtime ABI contract via `include/mf_version.h` (`mf_abi_version()` / `mf_abi_is_compatible()`).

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
