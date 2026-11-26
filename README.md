# MetalForge v4.0 — SVGs, Graphs, Pro Audio, Any-Style & Crash-Free Safety

**A zero-dependency, pure-native macOS Metal UI, Zero-Alloc SVG Vector Engine, 1M-Point Data Visualization & DAG Node-Graph, Production Multi-Bus Pro Audio DSP, Universal Any-Style Design Token, ARM64 NEON SIMD, 120Hz Analytical Animation, 2-Pass CSS Flexbox, GPU Code Editor, Reactive Signal DAG & Crash-Free Safety framework written in Zig 0.17 + Objective-C + Metal Shading Language.**

Build almost any desktop application — DAWs, creative tools, financial terminals, IDEs, node editors, design studios, or hardware control surfaces — in **any visual style** (Liquid Glass, Neobrutalist, Cyberpunk HUD, Swiss Minimal, Tactile Hardware, WCAG AAA, or custom tokens). Zero Electron. Zero WebView. Zero SwiftUI overhead. Zero per-frame heap churn. Sub-millisecond GPU frames with automatic 0% idle sleep.

---

## MetalForge v4.0 — Build Almost Any App in Any Style

- **Native GPU Drawing Canvas (`src/canvas.zig` + `MFUICtx drawingCanvas:`) — Beyond HTML `<canvas>`** — Pure-native infinite-zoom vector ink & sketching engine with **zero per-frame heap allocations**:
  - **Infinite `0.05×..64×` Retina Zoom & Pan**: Scroll-wheel zoom-to-cursor (`mf_canvas_zoom_at`), Space/Option/Middle-mouse/Pan-tool navigation, and a theme-aware zoom-adaptive `MF_SDF_BLUEPRINT_GRID` background — stays razor-sharp at 6,400% zoom unlike raster HTML `<canvas>`.
  - **9 Tools & Force Touch / Velocity Variable-Width Catmull-Rom Ink**: `PEN`, `MARKER`, `GLOW_BRUSH`, `LINE`, `RECT`, `ELLIPSE`, `ARROW` (with `Shift` 45° / square / circle constraints), `ERASER`, and `PAN`, backed by an exponential input stabilizer, Force Touch pressure sensitivity (with velocity-derived pressure fallback for mice), and **guaranteed single-click dot stamping** across every drawing tool.
  - **8-Layer Stack & Non-Destructive O(1) Undo/Redo**: Per-layer visibility, lock, opacity, and clear; 256-op grouped undo/redo ring with instant tail reclamation (`1,024` strokes, `65,536` points).
  - **4-Wide NEON AABB Frustum Culling & 1-Draw-Call GPU Mesh**: SoA world AABBs (`@Vector(4, f32)`) cull offscreen strokes before tessellating directly into 32-byte `MfCanvasVert == MfVecVertex` GPU meshes — rendering **500 strokes (29,572 verts, 38,658 tris, 120 culled) in `0.102 ms/frame` (`9,841 fps`) in a single Metal draw call**, plus **zero-alloc vector `<svg>` export** (`mf_canvas_export_svg`).
  - **Coalesced Sub-Frame Force Touch Pointer Input & Zero Single-Click Bugs**: `MFMetalView` enables `acceptsFirstMouse:` for inactive-window click-through; a 64-sample per-frame `MfPointerSample` ring (`MF_MAX_POINTER_SAMPLES = 64`) preserves every sub-frame down/drag/up pressure event, paired with a dedicated same-frame fast-tap state machine in `MFUICtx` that eliminates dropped trackpad taps, stale widget presses, and drag-release leaks across all widgets.
- **Zero-Alloc SVG Vector Engine, 32 Built-In Vector Icons & Single-Draw-Call GPU 2D Vector Mesh Pipeline (`src/svg.zig` + `src/mf_metal.m` + `src/mf_shaders.metal`)** — Full SVG path `d` parser (`M/m`, `L/l`, `H/h`, `V/v`, `C/c`, `S/s`, `Q/q`, `T/t`, `A/a`, `Z/z`) with adaptive flatness Bezier/arc flattening, bounded XML `<svg>` document loader (`<path>`, `<rect>`, `<circle>`, `<ellipse>`, `<line>`, `<polyline>`, `<polygon>`, up to 64 shapes), CW/CCW concave ear-clipping triangulator, analytical AA stroke tessellator (miter/bevel/round joins, butt/round/square caps, miter-limit clamping), and **32 crisp 24×24 vector icons** — parsing, triangulating, and stroking the entire 32-icon pack at **0.80 µs/icon (1,246,551 icons/s)** with zero heap allocations. Submits directly into the new single-draw-call GPU 2D Vector Mesh pipeline (`mf_vec_vs`/`mf_vec_fs`: 32,768 base + 8,192 overlay vertices, analytical `edgeAA`, and per-instance rounded SDF clipping) via `drawTriangles:`, `drawConvexPolygon:`, `drawSmoothPolyline:`, and `MFUICtx svgIcon:` / `svgPath:` / `svgDoc:`.
- **High-Performance Data Visualization, 1024-pt Real FFT & Interactive DAG Node-Graphs (`src/charts.zig` + `src/mf_ui.m`)** —
  - **1M-Point LTTB Line & Area Charts (`lineChart:`)**: Largest-Triangle-Three-Buckets $O(N)$ downsampling reduces **1,000,000 points to 1,000 in 1.18 ms (844.2 M pts/s)**, paired with Wilkinson/Heckbert nice axis ticks and nearest-point hover hit testing.
  - **OHLC Financial Candlesticks (`candlestickChart:`)** & **Vector Donut Charts (`donutChart:`)**: Price/volume bounds with bullish/bearish tallies and GPU vector-mesh donut rings with label anchors.
  - **1024-pt Radix-2 Real FFT Spectrum Analyzer (`spectrumAnalyzer:`)**: Zero-alloc in-place Radix-2 Real FFT (sizes 64–1024) with optional Hann windowing in **5.36 µs/FFT (186,483 FFTs/s)**, reading live audio directly from the DSP engine.
  - **Draggable DAG Node-Graph (`nodeGraph:`)**: Bounded 128-node, 256-typed-port, 256-edge interactive graph with DFS cycle rejection, typed port compatibility (`type_id == 0` wildcard or strict match), zero-alloc Kahn topological sort, and smooth cubic Bezier wires.
- **Production Multi-Bus Real Audio Engine — Not Just Beeps! (`src/audio_codec.zig` + `src/audio.zig` + `src/mf_audio_mac.c`)** —
  - **Zero-Alloc WAV Codec & Resampler**: Parses and decodes 8/16/24/32-bit PCM & 32-bit IEEE float WAV (mono/stereo) with automatic **4-point Hermite cubic resampling** to 48kHz, plus an in-memory stereo 48kHz 16-bit drum + Cmaj9 demo loop generator (`mf_audio_generate_demo_wav`).
  - **Leak-Proof Generational `SampleBank`**: 32 generational slots (`MfSampleHandle`) over a static 16s @ 48kHz planar stereo pool with extent coalescing and a lock-free `seq_cst` Dekker RT reader guard — zero use-after-free, zero heap leaks, pitch-shifted Hermite playback & looping.
  - **4-Bus Mixing Console**: `MASTER`, `MUSIC`, `SFX`, and `VOICE` buses with lock-free gain/pan/mute controls and live stereo peak + RMS metering (`mf_audio_bus_meter`).
  - **Studio Real-Time Effects Rack** (denormal-safe, **zero CPU cost when bypassed**): 3-Band Robert Bristow-Johnson Stereo Biquad EQ (120Hz low-shelf, 1kHz peaking, 6kHz high-shelf), Freeverb/Schroeder Stereo Reverb (4 parallel damped combs + 2 allpass diffusers/ch), 500ms Stereo Ping-Pong Delay, and Soft-Knee Dynamics Compressor/Limiter with linked envelope follower & `fastTanh` ceiling.
  - **Expressive Musical Instruments & PCM Streaming**: 32 polyphonic voices + 4 **Karplus-Strong** physical plucked strings, **2-Operator FM** synth (Rhodes/DX7/bass), **3-Oscillator detuned stereo supersaw pad** with dual-channel Cytomic SVF, 9 procedural SFX presets, PolyBLEP MIDI ADSR synth, and a **32,768-frame (~682ms) lock-free SPSC stereo PCM streaming ring** with 32-sample anti-click underrun fade. Full chain (Pluck + FM + 3-Band EQ + Freeverb + Compressor) renders 256-frame blocks in **34.15 µs/block (156x real-time @ 48kHz)**.
- **Universal Any-Style Design-Token Engine (`src/style.zig` + `src/mf_ui.m`)** — Break out of single-look UI toolkits with **6 radically distinct built-in aesthetic presets** (`MF_STYLE_LIQUID_GLASS`, `MF_STYLE_NEOBRUTALIST`, `MF_STYLE_CYBERPUNK_HUD`, `MF_STYLE_SWISS_MINIMAL`, `MF_STYLE_TACTILE_HARDWARE`, `MF_STYLE_HIGH_CONTRAST_AAA`), perceptually uniform **Oklab theme morphing** (`mf_style_lerp`), WCAG 2.1 contrast auditing (`mf_style_contrast_ratio`), unified `MfBoxStyle` (`styledBox:spec:`), and 16-level scoped `pushStyle:` / `popStyle` nesting so a single window can mix glass sidebars, Swiss data grids, and tactile hardware meters cleanly.
- **Crash-Free & Leak-Proof Architecture (`src/style.zig` + `src/mf_metal.m` + `src/mf_ui.m`)** — Strictly **0 per-frame heap allocations** across every subsystem, generational handles (`SlabPool`, `SignalStore`, `SampleBank`) rejecting stale/double-free accesses, **automatic end-of-frame unwinding** of unbalanced clip, scroll, overlay, drawer, modal, command-palette, and style scopes, pervasive NaN/Inf/NULL/bounds guards across every C-ABI & ObjC entry point, and the lock-free atomic **`MfSafetyStats`** live leak & fault auditor displayed via `MFUICtx safetyBadge:`.

### Built on the v3.0 & v2.0 Native Foundation

- **Hybrid 2048×2048 R8 Glyph Atlas + CoreText BGRA8 Text (`src/mf_metal.m`)**: Single-draw-call instanced text (16,384 base + 4,096 overlay glyphs, quarter-pixel subpixel X) with nanosecond NEON routing of Arabic Harakat/Tashkeel, Hebrew RTL, CJK, and Color Emoji+ZWJ to an O(1) CoreText LRU cache.
- **Per-Instance Rounded SDF Clipping & 15 GPU SDF Material Modes (`src/mf_shaders.metal`)**: Analytic rounded-corner clipping across all **7 visual Metal pipelines** with zero stencil cost, real-time half-res **Dual-Kawase GPU Backdrop Blur** (`MF_MAT_BACKDROP_BLUR`, 0.00ms when unused), and analytical diagnostic squiggles (`MF_MAT_SQUIGGLE`).
- **2-Pass CSS Flexbox, Gap-Buffer Code Editor, Reactive DAG & Chord Keymaps**: Zero-alloc 2,048-node `MfFlexTree` (**22.13 µs** for 1,021 nodes), 4 MiB Gap Buffer (**42.43 ns/edit**) + 5-language zero-alloc syntax highlighter (**42.63 M tokens/s**) + native 120Hz GPU `codeEditor:`, 256-slot topological `MfSignalStore` (**93.8 ns/flush**) with 0% idle auto-wake, and hierarchical `⌘K ⌘S` `MfKeymap` (**18.8 ns/dispatch**).
- **ARM64 NEON SIMD, Hardened Allocators, Concurrency & Telemetry**: 4-wide NEON rect culling (**1,573.7 M rects/s**), `is_ascii` (**64.33 GB/s**), `FrameArena`, guard-canaried `SlabPool` (**188.74 M pairs/s**), `StringInterner` (**92.44 M ops/s**), Vyukov `MpscQueue` (**6.94 M msgs/s**), `JobPool.parallel_for` (**4.45x** speedup), 120Hz analytical springs, 1M-row O(1) `VirtualList`, VoiceOver A11y, and `MfFrameProfiler` + live `PerfHUD`.

---

## MetalForge v4.0 vs. GPUI & Tauri

| Capability | MetalForge v4.0 | GPUI (Zed) | Tauri v2 (WebView) |
|---|---|---|---|
| **Core Stack** | Zig 0.17 + ObjC + Metal (zero deps) | Rust + Metal / Vulkan / DX12 | Rust backend + WKWebView (HTML/CSS/JS) |
| **Vector & SVG GPU Pipeline** | **Zero-alloc SVG parser/triangulator/AA stroke + 32 icons** (**0.80 µs/icon**) + **1-draw-call 2D vector mesh** | External SVG rasterizer (`resvg`/textures) | WebKit SVG DOM + Canvas2D |
| **Native Drawing Canvas & Input** | **Infinite `0.05×..64×` Retina GPU Canvas** (9 tools, 8 layers, Force Touch Catmull-Rom ink, O(1) undo, **0.102 ms / 500 strokes**, `<svg>` export) + **64-sample coalesced pointer ring** | Manual custom canvas paint | Raster HTML `<canvas>` (blurry on zoom, GC churn, 1-sample/frame JS events) |
| **Charts, FFT & Node-Graphs** | Built-in **1M-pt LTTB** (**1.18 ms**), **OHLC**, **Donut**, **1024-pt FFT** (**5.36 µs**), **DAG Node-Graph** | External crates | JS charting libs (D3/ECharts/ReactFlow) |
| **Audio Engine** | Built-in **48kHz 4-bus mixer**, WAV codec, **Dekker-safe SampleBank**, EQ/Reverb/Delay/Comp, **Pluck/FM/Pad**, **156x RT** | External crates | Web Audio API (GC/browser sandbox) |
| **Design System & Styling** | **6 radical built-in styles** (Liquid Glass → Neobrutalist → Hardware → WCAG AAA) + **Oklab morph** + **scoped stack** | Single theme tokens (Zed aesthetic) | CSS / Tailwind (heavy style recalc) |
| **Glyphs, Blur & Rounded Clip** | **2048×2048 R8 Instanced Atlas** + CoreText fallback, **Dual-Kawase Blur** (0ms idle), **SDF rounded clip on all 7 pipelines** | Monolithic atlas + OS vibrancy | WebKit compositor layers + CSS filters |
| **Layout, Code Editor & Reactivity** | **Zero-alloc 2-pass Flexbox** (**22.13 µs**), **4 MiB GapBuffer + 5-lang highlighter**, **Signal DAG + Chord Keymap** | Taffy + external rope/Tree-sitter | WebKit DOM + external Monaco/JS state |
| **Safety & Crash Resilience** | **0 per-frame allocs**, generational handles, **auto end-of-frame scope unwinding**, NaN/NULL guards, live **`MfSafetyStats`** | Rust memory safety (manual state leaks possible) | JS GC pauses + WebContent process crashes |

---

## Apple Silicon Benchmarks (v4.0 ReleaseFast)

Measured with `zig build bench -Doptimize=ReleaseFast` (`clang -O3 -arch arm64`, Zig 0.17.0) on Apple Silicon:

| ID | Benchmark | Workload | Throughput / Result | Latency |
|---|---|---|---|---|
| `[1]` | **NEON `cull_rects`** | 16,384 rects × 2,000 iters (32.7M rects) | **1,573.7 M rects/s** | 0.64 ns / rect |
| `[2]` | **NEON `minmax_f32`** | 65,536 floats × 2,000 iters (524 MB) | **38.46 GB/s** (9,615.7 M f32/s) | — |
| `[3]` | **Oklab `color_lerp`** | 2,000,000 perceptual color blends | **8.56 M ops/s** | 116.84 ns / op |
| `[4]` | **NEON `is_ascii`** | 64 KB × 4,000 iters (262 MB) | **64.33 GB/s** | — |
| `[4b]` | **NEON `utf8_analyze`** | 64 KB × 4,000 iters (262 MB) | **12.38 GB/s** | — |
| `[5]` | **`SlabPool` alloc + free** | 2,000,000 canaried generational pairs | **188.74 M pairs/s** | 5.30 ns / pair |
| `[6]` | **`StringInterner` lookup** | 4,000,000 FNV-1a lookups (512 strings) | **92.44 M ops/s** | 10.82 ns / lookup |
| `[7]` | **`MpscQueue` (4P / 1C)** | 400,000 concurrent messages | **6.94 M msgs/s** | 144.0 ns / msg |
| `[8]` | **`JobPool.parallel_for`** | 262,144 compute elements (4 workers + main) | **4.45x speedup** | 8.73 ms → 1.96 ms |
| `[9]` | **2-Pass Flexbox Solver** | 1,021-node nested tree × 5,000 solves | **45,189 solves/s** | **22.13 µs / solve** |
| `[10]` | **GapBuffer Mid-File Edits** | 10,000-line doc, 100,000 localized edits | **23.57 M edits/s** | **42.43 ns / edit** |
| `[11]` | **Zero-Alloc Syntax Highlighter** | 10,000 lines Zig × 50 passes | **42.63 M tokens/s** (3.58 ms / 10k lines) | **0.358 µs / line** |
| `[12]` | **Reactive Signal DAG Flush** | Diamond DAG (`A → B,C → D` + observer, 500K flushes) | **10.66 M ops/s** | **93.8 ns / op** |
| `[12b]` | **Keymap Chord Dispatch** | 32 bindings, 1,000,000 stroke dispatches (`⌘K ⌘C`) | **53.33 M ops/s** | **18.8 ns / op** |
| `[13]` | **LTTB Downsampling** | 1,000,000 → 1,000 points × 40 passes | **844.2 M pts/s** | **1.18 ms / pass** |
| `[14]` | **1024-pt Radix-2 Real FFT** | 1,024 samples + Hann window × 50,000 passes | **186,483 FFTs/s** | **5.36 µs / FFT** |
| `[15]` | **SVG Parse + Triangulate + AA Stroke** | All 32 built-in icons × 400 passes (12,800 icons) | **1,246,551 icons/s** | **0.80 µs / icon** |
| `[16]` | **Pro Audio DSP (256-frame block)** | Pluck + 2-Op FM + 3-Band EQ + Freeverb + Comp × 4,000 blocks | **156x real-time @ 48kHz** | **34.15 µs / block** |
| `[17]` | **Canvas 500-Stroke GPU Mesh** | 500 strokes (380 visible, 120 offscreen culled) × 200 frames | **9,841 fps** (29,572 verts, 38,658 tris, 120 culled) | **0.102 ms / frame** |

---

## Quickstart & MetalForge Studio v4.0

### Requirements
- macOS on Apple Silicon (`arm64`)
- [Zig 0.17.0+](https://ziglang.org/) and macOS Command Line Tools (`clang`, `libtool`)

### Build, Verify, Benchmark & Launch Studio
```bash
# Run everything: Zig unit tests + all 9 C-ABI suites (-Werror) + Showcase & Studio Retina GPU snapshots
zig build verify-all -Doptimize=ReleaseFast

# Build and launch MetalForge Studio v4.0 (interactive native macOS companion app)
zig build companion -Doptimize=ReleaseFast && ./zig-out/bin/MetalForgeStudio

# Headless offscreen Retina GPU snapshot verification for MetalForge Studio
zig build verify-companion -Doptimize=ReleaseFast

# Build and launch the interactive Showcase app
zig build showcase -Doptimize=ReleaseFast && ./zig-out/bin/MetalForgeShowcase

# Run all 9 C-ABI integration test suites (clang -O2 -Wall -Wextra -Werror)
zig build test-c

# Run all 17 ReleaseFast microbenchmarks (NEON, Flexbox, Text, Reactive, LTTB, FFT, SVG, Pro Audio, Canvas)
zig build bench -Doptimize=ReleaseFast

# Build unified static archive (build/libmetalforge.a) for C / Objective-C / Swift apps
make lib
```

Inside **MetalForge Studio**, use `⌘K` to open the Dual-Kawase frosted Command Palette, `⌘1`–`⌘8` (or the top navigation bar) to explore Motion & Physics, GPU Shaders & Vector Meshes, UTF-8 & 100k Virtualization, SIMD/Memory/Jobs, Pro Audio Studio & UI Kit, IDE/Flexbox/Style/Graph workspaces, and **Tab 8: Native GPU Drawing Canvas** (`⌘8` or chord `⌘K ⌘C`), and `⌘K ⌘H` to toggle the live GPU/CPU `PerfHUD` + `MfSafetyStats` leak/fault auditor.

### Using in a Zig Project
Add MetalForge to `build.zig.zon`, then import `@import("metalforge")`:
```zig
const mf = @import("metalforge");

// Zero-alloc SVG path parsing + concave triangulation + AA stroke tessellation
var verts: [512]mf.svg.Point = undefined;
var subpaths: [16]mf.svg.Subpath = undefined;
const icon_d = mf.svg.builtinIcon(@intFromEnum(mf.svg.IconId.sparkles)).?;
const res = mf.svg.parsePath(icon_d, 0.25, &verts, &subpaths);

// 1M-point LTTB downsampling + 1024-pt Radix-2 Real FFT + DAG NodeGraph
var downsampled: [1000]mf.charts.ChartPoint = undefined;
_ = mf.charts.lttb(null, samples_1m, &downsampled);

// Universal Any-Style Design Tokens with Oklab perceptual morphing
const glass = mf.style.stylePreset(@intFromEnum(mf.style.StylePresetId.liquid_glass));
const brutal = mf.style.stylePreset(@intFromEnum(mf.style.StylePresetId.neobrutalist));
const blended = mf.style.styleLerp(&glass, &brutal, 0.5);

// Production Multi-Bus Pro Audio DSP (SampleBank + FX Rack + Instruments)
mf.audio.setEq(2.5, -1.0, 3.0);
mf.audio.setReverb(0.75, 0.35, 0.28);
mf.audio.setCompressor(-14.0, 4.0, 3.0, 60.0, 2.0);
mf.audio.playPluck(60.0, 0.25, 0.72, -0.2, 0.55);
mf.audio.playFm(67.0, 2.0, 3.0, 0.8, 0.2, 0.45);
```

### Using in an Objective-C / C Project
Link `build/libmetalforge.a` with:
```text
-framework Cocoa -framework Metal -framework MetalKit -framework QuartzCore -framework CoreText -framework CoreGraphics -framework AudioToolbox
```
and `#import "metalforge.h"` (which includes all 18 C headers — including `mf_canvas.h`, `mf_svg.h`, `mf_charts.h`, `mf_style.h`, `mf_audio.h`, `mf_flexbox.h`, `mf_reactive.h`, and `mf_text_buffer.h` — and, under `__OBJC__`, `mf_metal.h` and `mf_ui.h`):
```objc
// Switch global aesthetic or nest scoped styles per card/panel
[ui applyStylePreset:MF_STYLE_NEOBRUTALIST];
[ui pushStyle:mf_style_preset(MF_STYLE_CYBERPUNK_HUD)];
[ui spectrumAnalyzer:"fft" rect:fftRect title:"Live 1024-pt FFT"
            colorLow:mf_rgba(0x00F0FF, 1.0f) colorHigh:mf_rgba(0xFF2A85, 1.0f)];
[ui svgIcon:MF_ICON_WAVEFORM rect:iconRect color:mf_rgba(0x00F0FF, 1.0f) strokeWidth:1.75f];
[ui popStyle];

// Infinite-zoom Native GPU Drawing Canvas (coalesced Force Touch input -> 1-draw-call mesh)
MfCanvasWidgetResult cr = [ui drawingCanvas:"studio_canvas" rect:canvasRect
                                     canvas:canvas brush:&brush showGrid:YES];

// Live crash-free leak & fault badge (0 leaks · 0 faults · 0 unbalanced)
[ui safetyBadge:badgeRect];
```

---

## Documentation

- [Architecture & GPU/DSP Pipeline Guide](docs/ARCHITECTURE.md)
- [Complete API Reference](docs/API_REFERENCE.md)

## License

MIT — see [LICENSE](LICENSE).
