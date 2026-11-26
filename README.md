# MetalForge v3.0 — Beyond GPUI

**A zero-dependency, pure-native macOS Metal UI, ARM64 NEON SIMD, 120Hz Analytical Animation, 2-Pass CSS Flexbox, GPU Code Editor, Reactive Signal DAG, Full UTF-8/RTL Typography, Procedural CoreAudio DSP & Telemetry framework written in Zig 0.17 + Objective-C + Metal Shading Language.**

Zero Electron. Zero WebView. Zero SwiftUI overhead. Zero per-frame heap churn. Sub-millisecond GPU frames with automatic 0% idle sleep.

---

## MetalForge v3.0 — GPUI-Surpassing Pillars

- **2048×2048 R8 Shelf-Packed Metal Glyph Atlas + Single-Draw-Call Instanced Text Pipeline (`src/mf_metal.m` + `src/mf_shaders.metal`)** — Lazily rasterizes glyphs into a 2048×2048 `R8Unorm` shelf-packed GPU atlas (8,192 unique glyph slots, 16,384-bucket SplitMix64 hash, 4-bucket quarter-pixel subpixel X positioning, 64-slot `MfCachedFont` ASCII advance fast table) and renders up to **16,384 base + 4,096 overlay glyphs** (e.g., **10,625 glyphs in 1 draw call**) via `mf_atlas_text_vs`/`mf_atlas_text_fs`. A nanosecond NEON script check (`mf_simd_is_ascii` + `mf_utf8_analyze`) automatically routes Arabic Harakat/Tashkeel, Hebrew RTL, CJK cascade runs, and Color Emoji+ZWJ to the O(1) CoreText BGRA8 LRU cache with zero tofu boxes and zero vertical Harakat clipping.
- **Per-Instance Rounded-Corner SDF Clipping Across All 6 Metal Pipelines (`pushRoundedClipRect:radius:` / `popRoundedClipRect`)** — Every visual pipeline (SDF Materials, Dual-Kawase Backdrop Blur, Instanced Glyph Atlas, CoreText Quads, Flowing Lines/Beziers, and GPU Particles/Ripples) evaluates `mf_rounded_clip_alpha` (`mf_sd_rbox` + subpixel `smoothstep`) from the 16-level hardware scissor + rounded clip stack, clipping scrollable cards, code editors, and drawers to pixel-crisp rounded corners without stencil attachments.
- **Real-Time Half-Res Dual-Kawase GPU Backdrop Blur (`MF_MAT_BACKDROP_BLUR`) & Analytical Diagnostic Squiggles (`MF_MAT_SQUIGGLE`)** — Expands MetalForge to **15 GPU SDF Material Modes** (embedded zero-copy via `.incbin`). Mode 13 runs a 5-pass half-res/quarter-res Dual-Kawase downsample + tent upsample pipeline with macOS vibrancy saturation boost, top specular rim, and IGN micro-dither — with **0.00 ms GPU cost when unused** (lazy texture allocation and single-pass bypass). Mode 14 renders gradient-corrected analytical sine-wave error/warning underlines in a single instanced quad.
- **Zero-Allocation 2-Pass CSS Flexbox Constraint Layout Solver (`src/flexbox.zig` / `include/mf_flexbox.h`)** — Strictly bounded 2,048-node flat `MfFlexTree` supporting `ROW`/`COLUMN` (plus reverse), `WRAP`/`NO_WRAP`, all 6 `justify_content` modes, `align_items`/`align_self`, `flex_grow`/`flex_shrink`/`flex_basis`, `min`/`max`, `padding`, `margin`, `row_gap`/`col_gap`, `aspect_ratio`, intrinsic `MfFlexMeasureFn` callbacks (with built-in `mf_ui_flex_measure_text`), Retina physical-pixel snapping, deepest-node hit testing, and embedded `MFUICtx` helpers (`flexReset`, `flexAddNode:parent:`, `flexSolveRoot:...`) — solving **1,021 nodes in 25.21 µs** (~39,666 solves/s) with zero heap allocations.
- **Gap-Buffer Multi-Line UTF-8 Text Engine, Zero-Alloc 5-Language Syntax Highlighter & Native 120Hz GPU `codeEditor:` (`src/text_buffer.zig` / `include/mf_text_buffer.h` + `src/mf_ui.m`)** — Bounded 4 MiB Gap Buffer with zero per-keystroke allocations, O(1) incremental + 16-byte NEON newline index (`O(log L)` byte→line lookup), grapheme-cluster-safe editing/navigation, 512-op / 64 KiB circular coalescing Undo/Redo ring, bracket matching, gap-aware search, 128 diagnostic spans, and single-pass zero-alloc syntax highlighting (`PLAIN`, `ZIG`, `C_OBJC`, `JSON`, `MARKDOWN`) at **44.71 ns/edit** and **42.06 M tokens/s** (3.63 ms for 10,000 Zig lines). Exposed directly as `MFUICtx codeEditor:` with virtualized line rendering, gutter, selection, bracket match, and live GPU squiggle diagnostics.
- **Reactive Signal DAG & Context-Scoped Chord Keymaps (`src/reactive.zig` / `include/mf_reactive.h`)** — 256-slot generational `MfSignalStore` with bitset-tracked cycle-guarded DAG edges, topological derived evaluation (**19.27 M ops/s**, 51.9 ns/op), 64 observers, and immediate `wake_cb` hooking into `[MFMetalContext wake]` for **0% idle auto-wake**. Paired with a 256-binding hierarchical `MfKeymap` supporting multi-stroke **`⌘K ⌘S`** chords, configurable timeout, context specificity (`editor.code` > `editor` > `global`), macOS HIG formatting (`⌃ ⌥ ⇧ ⌘`), and `MFUICtx dispatchKeymap:` / `chordIndicator:` (**56.65 M ops/s**, 17.7 ns/op).

### Built on the v2.0 Native Foundation

- **ARM64 NEON SIMD (`src/simd.zig`)**: Oklab perceptual color interpolation, 4-wide Porter-Duff `SrcOver` alpha blending, 4-wide spatial rect frustum culling (**1,238 M rects/s**), `minmax_f32` (**39.56 GB/s**), and 16-byte NEON ASCII scanning (**59.69 GB/s**, driving `utf8_analyze` at **12.36 GB/s**).
- **Hardened Allocators & Lock-Free Concurrency (`src/memory.zig`, `src/concurrent.zig`)**: Double-buffered `FrameArena`, guard-canaried generational `SlabPool` (**190.9 M pairs/s**), O(1) `StringInterner` (**92.1 M lookups/s**), wait-free `SpscRing` / `TripleBuffer`, Vyukov sequence-stamped `MpscQueue` (**7.25 M msgs/s**), and zero-alloc `JobPool.parallel_for` (**3.69x** speedup).
- **120Hz Analytical Springs, O(1) 1M-Row Virtualization, CoreAudio DSP & Telemetry**: Closed-form springs + `MfScrollView` rubber-band physics, overflow-safe `f64` `VirtualList`, lock-free 16-voice 48kHz PolyBLEP/ADSR/SVF/Ping-Pong Delay synth + live Oscilloscope/VU tap, `MfFrameProfiler` + `MFMetalStats` + live `PerfHUD`, and macOS VoiceOver accessibility.

---

## MetalForge v3.0 vs. GPUI & Tauri

| Capability | MetalForge v3.0 | GPUI (Zed) | Tauri v2 (WebView) |
|---|---|---|---|
| **Core Stack** | Zig 0.17 + ObjC + Metal (zero deps) | Rust + Metal / Vulkan / DX12 | Rust backend + WKWebView (HTML/CSS/JS) |
| **Glyph Rendering** | Hybrid **2048×2048 R8 Instanced Atlas** (1 draw call for 10K+ glyphs) + **CoreText BGRA8** fallback (Arabic Harakat, Emoji+ZWJ) | Monolithic glyph atlas + CoreText shaping | WebKit CPU/GPU layer rasterization |
| **Rounded Clipping** | Per-instance **analytical SDF rounded clip** across all 6 GPU pipelines (zero stencil cost) | Per-primitive rounded clip in shader | CSS `overflow: hidden` compositor masks |
| **Backdrop Blur** | **Real-time half-res Dual-Kawase GPU blur** (`MF_MAT_BACKDROP_BLUR`), **0.00 ms when unused** | Window-level OS vibrancy only (`NSVisualEffectView`) | CSS `backdrop-filter` (heavy compositor pass) |
| **Layout Engine** | **Zero-alloc 2-pass CSS Flexbox** (`MfFlexTree`, 1,021 nodes in **25.21 µs**, zero heap allocs) | Taffy (Rust heap-backed Flexbox/Grid tree) | WebKit DOM + CSS layout engine |
| **Code Editor & Syntax** | Built-in **4 MiB Gap Buffer** (**44.71 ns/edit**), NEON newline index, **zero-alloc 5-lang tokenizer** (**42.06 M tok/s**), GPU `MF_MAT_SQUIGGLE` | External crate (`rope` + Tree-sitter in Zed) | External JS editor (Monaco / CodeMirror) |
| **Reactivity & Keymaps** | **Zero-alloc 256-signal DAG** (**51.9 ns/flush**) + **hierarchical chord keymaps** (**17.7 ns/dispatch**) | Entity/Model observation + Rust keymap | JS framework state + DOM key listeners |
| **Idle Power & Binary** | **0.0% CPU/GPU auto-sleep**, single native static lib, zero runtime/GC | Low idle sleep, larger Rust compile/link | WebContent helper process + JS heap GC |
| **Audio & Telemetry** | Built-in **48kHz CoreAudio PolyBLEP/SVF/Delay DSP** + Oscilloscope + **GPU/CPU PerfHUD** | External crates | Web Audio API + DevTools |

---

## Apple Silicon Benchmarks (v3.0 ReleaseFast)

Measured with `zig build bench -Doptimize=ReleaseFast` (`clang -O3 -arch arm64`, Zig 0.17.0) on **Apple M5**:

| ID | Benchmark | Workload | Throughput / Result | Latency |
|---|---|---|---|---|
| `[1]` | **NEON `cull_rects`** | 16,384 rects × 2,000 iters (32.7M rects) | **1,238.2 M rects/s** | 0.81 ns / rect |
| `[2]` | **NEON `minmax_f32`** | 65,536 floats × 2,000 iters (524 MB) | **39.56 GB/s** (9,890.5 M f32/s) | — |
| `[3]` | **Oklab `color_lerp`** | 2,000,000 perceptual color blends | **8.35 M ops/s** | 119.72 ns / op |
| `[4]` | **NEON `is_ascii`** | 64 KB × 4,000 iters (262 MB) | **59.69 GB/s** | — |
| `[4b]` | **NEON `utf8_analyze`** | 64 KB × 4,000 iters (262 MB) | **12.36 GB/s** | — |
| `[5]` | **`SlabPool` alloc + free** | 2,000,000 canaried generational pairs | **190.91 M pairs/s** | 5.24 ns / pair |
| `[6]` | **`StringInterner` lookup** | 4,000,000 FNV-1a lookups (512 strings) | **92.09 M ops/s** | 10.86 ns / lookup |
| `[7]` | **`MpscQueue` (4P / 1C)** | 400,000 concurrent messages | **7.25 M msgs/s** | 137.9 ns / msg |
| `[8]` | **`JobPool.parallel_for`** | 262,144 compute elements (4 workers + main) | **3.69x speedup** | 8.71 ms → 2.36 ms |
| `[9]` | **2-Pass Flexbox Solver** | 1,021-node nested tree × 5,000 solves | **39,666 solves/s** | **25.21 µs / solve** |
| `[10]` | **GapBuffer Mid-File Edits** | 10,000-line doc, 100,000 localized edits | **22.37 M edits/s** | **44.71 ns / edit** |
| `[11]` | **Zero-Alloc Syntax Highlighter** | 10,000 lines Zig × 50 passes | **42.06 M tokens/s** (3.63 ms / 10k lines) | **0.363 µs / line** |
| `[12]` | **Reactive Signal DAG Flush** | Diamond DAG (`A → B,C → D` + observer, 500K flushes) | **19.27 M ops/s** | **51.9 ns / op** |
| `[12b]` | **Keymap Chord Dispatch** | 32 bindings, 1,000,000 stroke dispatches (`⌘K ⌘C`) | **56.65 M ops/s** | **17.7 ns / op** |

---

## Quickstart

### Requirements
- macOS on Apple Silicon (`arm64`)
- [Zig 0.17.0+](https://ziglang.org/) and macOS Command Line Tools (`clang`, `libtool`)

### Build, Test, Benchmark & Run
```bash
# Run everything: Zig unit tests + all 8 C-ABI suites (-Werror) + Showcase & Studio GPU snapshots
zig build verify-all -Doptimize=ReleaseFast

# Build and launch MetalForge Studio (interactive native macOS companion app)
zig build companion -Doptimize=ReleaseFast && ./zig-out/bin/MetalForgeStudio

# Build and launch the interactive Showcase app
zig build showcase -Doptimize=ReleaseFast && ./zig-out/bin/MetalForgeShowcase

# Run all 8 C-ABI integration test suites (clang -O2 -Wall -Wextra -Werror)
zig build test-c

# Run ARM64 NEON, Flexbox, GapBuffer, Syntax, Reactive DAG & Keymap benchmarks
zig build bench -Doptimize=ReleaseFast

# Build unified static archive (build/libmetalforge.a) for C / Objective-C / Swift apps
make lib
```

### Using in a Zig Project
Add MetalForge to `build.zig.zon`, then import `@import("metalforge")`:
```zig
const mf = @import("metalforge");

// Zero-allocation 2-pass CSS Flexbox layout
var flex: mf.flexbox.FlexTree = undefined;
flex.init();
var root_style = mf.flexbox.FlexStyle.default();
root_style.direction = .column;
root_style.row_gap = 8.0;
const root = flex.addNode(mf.flexbox.INVALID_NODE, root_style);
flex.solve(root, 1280.0, 800.0);

// Reactive Signal DAG + Context-Scoped Chord Keymap
var store: mf.reactive.SignalStore = undefined;
store.init();
const count = store.create(mf.reactive.SignalValue.fromI64(42));
_ = store.flush();

// NEON-accelerated UTF-8 & Arabic RTL/Harakat analysis
const script = mf.utf8.analyze("بِالْعَمَلِ الدَّؤُوبِ 🚀");
// script.has_arabic == true, script.has_combining_marks == true, script.rtl_dominant == true
```

### Using in an Objective-C / C Project
Link `build/libmetalforge.a` with:
```text
-framework Cocoa -framework Metal -framework MetalKit -framework QuartzCore -framework CoreText -framework CoreGraphics -framework AudioToolbox
```
and `#import "metalforge.h"` (which pulls in all C headers — including `mf_flexbox.h`, `mf_reactive.h`, and `mf_text_buffer.h` — and, under `__OBJC__`, `mf_metal.h` and `mf_ui.h`).

---

## Documentation

- [Architecture & GPU Pipeline Guide](docs/ARCHITECTURE.md)
- [Complete API Reference](docs/API_REFERENCE.md)

## License

MIT — see [LICENSE](LICENSE).
