# MetalForge v2.0

**A zero-dependency, pure-native macOS Metal UI, ARM64 NEON SIMD, 120Hz Analytical Animation, Full UTF-8/RTL Typography, Procedural CoreAudio DSP & Telemetry framework written in Zig 0.17 + Objective-C + Metal Shading Language.**

Zero Electron. Zero WebView. Zero SwiftUI overhead. Zero per-frame heap churn. Sub-millisecond GPU frames with automatic 0% idle sleep.

---

## What's New in v2.0

- **ARM64 NEON SIMD Core (`src/simd.zig` / `include/mf_simd.h`)** — Finite/NaN-guarded 4-wide & 16-wide NEON primitives: perceptually uniform Oklab color interpolation (`mf_color_oklab_lerp`), IEC sRGB ↔ linear conversion, 4-wide batch premultiply & Porter-Duff `SrcOver` alpha blending, 4-wide spatial rect frustum culling (`mf_simd_cull_rects` @ **2.0 billion rects/sec**), back-to-front AABB hit testing, 4/8-wide `minmax_f32` (**40+ GB/s**), EMA smoothing, dot products, batch lerp, and 16-byte NEON ASCII scanning (**59 GB/s**, accelerating `utf8.analyze` to **11+ GB/s**).
- **Zero-Allocation Telemetry & GPU Profiling (`src/telemetry.zig` / `include/mf_telemetry.h` + `MFMetalStats`)** — Apple Silicon `mach_absolute_time` nanosecond clock (`mf_time_now_ns`), 256-frame ring `MfFrameProfiler` (avg/min/max/p50/p95/p99, jitter, 120Hz/60Hz drop counters, up to 16 named phase spans per frame), lock-free atomic `MfMemBudget`, and per-frame `MFMetalStats` (`GPUEndTime - GPUStartTime`, CPU encode time, draw calls, culled primitives, CoreText cache hits/misses/evictions, and `FrameArena` watermarks).
- **Hardened Memory Allocators (`src/memory.zig` / `include/mf_memory.h`)** — Double-buffered ping-pong `FrameArena` (64-byte cache-line aligned, `std.mem.Allocator` vtable), comptime-generic generational `FixedPool(T, cap)`, O(1) cache-line-aligned **Guard-Canaried `SlabPool`** (`MFSLABHD`/`MFSLABTL` head & tail canaries, 64-bit generational handles, XOR-masked intrusive freelist, `0xDE` poison-on-free in Debug/ReleaseSafe), and strictly bounded O(1) FNV-1a **`StringInterner`** (**86.7M lookups/sec**).
- **Lock-Free Concurrency & Data-Parallelism (`src/concurrent.zig` / `include/mf_concurrent.h`)** — Wait-free 64-byte-padded `SpscRing(T, cap_pow2)`, bounded lock-free Vyukov sequence-stamped **`MpscQueue`** (**6.9M msgs/sec** across 4 producers), wait-free `TripleBuffer(T)`, and persistent `JobPool` with zero-allocation stack-synchronized **`parallel_for`** (inline main-thread participation, **4.09x** speedup with 4 workers + main).
- **Hardware Metal Scissor Stack, CPU Culling & O(1) CoreText Cache (`src/mf_metal.m` + `src/mf_shaders.metal`)**:
  - Nested 16-level hardware `MTLScissorRect` clip stack (`pushClipRect:`/`popClipRect:`/`currentClipRect`) with automatic `MfClipBatch` coalescing, CPU frustum/clip-rect culling, and triple-buffered shared `MTLBuffer` instance uploads (`MF_MAX_INFLIGHT = 3`).
  - **O(1) CoreText Hash + Intrusive Doubly-Linked LRU Cache** (`MF_TEXT_CACHE_CAP = 384`, 1024-bucket SplitMix64 table with Knuth Algorithm R backward-shift deletion) with Retina font cascade (`SF Pro` → `GeezaPro` → `PingFangSC` → `AppleColorEmoji` → `AppleSymbols`) and glyph-path bounds so Arabic Harakat never clip.
  - **13 GPU SDF Shader Modes** (embedded zero-copy via `.incbin`): Flat, Vertical/Horizontal Gradients, Sculpted Keycap Bevel, Anodized Aluminum, Frosted Glass, Breathing Halo, Analytic Soft Elevation Shadow, Radial Progress Ring, Animated Shimmer, plus v2.0 **Aurora** (4-corner iridescent mesh + Interleaved Gradient Noise micro-dither), **Radial Spectrum Ring** (concentric audio/sonar harmonic equalizer), and **Blueprint Grid** (analytic pixel-crisp dot/crosshair/major-minor CAD grid).
- **Musical CoreAudio DSP & Real-Time Oscilloscope Tap (`src/audio.zig` + `src/mf_audio_mac.c`)** — Lock-free 16-voice 48kHz polyphonic synthesizer with 9 tactile/UI SFX presets, musical **MIDI + PolyBLEP** oscillators (Sine, Triangle, Saw, Square), **ADSR** envelopes, 2-pole Butterworth **SVF** lowpass filter, zero-allocation 500ms **stereo ping-pong Delay** (`mf_audio_set_delay`), `tanh` soft-clip limiter, and lock-free 256-sample real-time **Oscilloscope + Stereo VU** ring tap (`mf_audio_read_scope` / `mf_audio_read_scope_stereo`).
- **O(1) 1M-Row Virtualized Lists & Spring ScrollView (`src/layout.zig` + `src/anim.zig`)** — Overflow-safe `f64` `mf_layout_virtual_range` supporting 1,000,000+ rows in $O(\text{visible\_rows})$, interactive `mf_layout_split_pane`, pixel-edge snapping (`mf_rect_snap_pixel`), aspect fit/fill, `mf_smooth_damp`, and self-contained 1D/2D `MfScrollView` with momentum decay, rubber-band overscroll, snap detents, and 0% idle settling.
- **Immediate-Mode Native UI Kit v2.0 (`src/mf_ui.m` / `include/mf_ui.h`)** — Upgraded to an **O(1) 512-slot FNV-1a open-addressing widget state hash table** (1024 buckets, zero heap allocations), Oklab `mf_ui_color_mix`, fuzzy search (`mf_ui_fuzzy_match`), hardware-clipped **`ScrollArea`**, **`VirtualList`**, draggable **`SplitDivider`** (with native `NSCursor` resize feedback), Spotlight-style **`⌘K` `CommandPalette`**, real-time **`Oscilloscope`** + Stereo VU widget, live **`PerfHUD`** (FPS, CPU/GPU ms, p99, draw calls, cache hit rate), plus Buttons, Toggles, Sliders, Segmented Controls, Accordions, `NSMenu` Dropdowns, Cluster-Safe UTF-8 Text Inputs, Charts, Cards, Drawers, Modals, Toasts, Tooltips, and full macOS VoiceOver Accessibility.
- **MetalForge Studio Companion App (`examples/companion/main.m`)** — Full 5-tab native macOS studio (`zig build companion`) interactively exercising Motion & Physics, GPU Materials & Shaders, Typography/UTF-8/RTL & Layout, Math/Memory/Concurrency, and Audio/Platform/Accessibility/UI Kit.

---

## Apple Silicon Benchmarks

Measured with `zig build bench -Doptimize=ReleaseFast` (`clang -O3 -arch arm64`, Zig 0.17.0) on **Apple M5**:

| Benchmark | Workload | Throughput / Result | Latency |
|---|---|---|---|
| **NEON `cull_rects`** | 16,384 rects × 2,000 iters (32.7M rects) | **2,001.6 M rects/s** | 0.50 ns / rect |
| **NEON `minmax_f32`** | 65,536 floats × 2,000 iters (524 MB) | **40.23 GB/s** (10,056.8 M f32/s) | — |
| **Oklab `color_lerp`** | 2,000,000 perceptual color blends | **7.80 M ops/s** | 128.27 ns / op |
| **NEON `is_ascii`** | 64 KB × 4,000 iters (262 MB) | **59.09 GB/s** | — |
| **NEON `utf8_analyze`** | 64 KB × 4,000 iters (262 MB) | **11.29 GB/s** | — |
| **`SlabPool` alloc + free** | 2,000,000 canaried generational pairs | **173.24 M pairs/s** | 5.77 ns / pair |
| **`StringInterner` lookup** | 4,000,000 FNV-1a lookups (512 strings) | **86.74 M ops/s** | 11.53 ns / lookup |
| **`MpscQueue` (4P / 1C)** | 400,000 concurrent messages | **6.91 M msgs/s** | 144.6 ns / msg |
| **`JobPool.parallel_for`** | 262,144 compute elements (4 workers + main) | **4.09x speedup** | 10.45 ms → 2.55 ms |

---

## Quickstart

### Requirements
- macOS on Apple Silicon (`arm64`)
- [Zig 0.17.0+](https://ziglang.org/) and macOS Command Line Tools (`clang`, `libtool`)

### Build, Test, Benchmark & Run
```bash
# Run everything: Zig unit tests + 6 C-ABI suites (-Werror) + Showcase & Studio GPU snapshots
zig build verify-all -Doptimize=ReleaseFast

# Build and launch MetalForge Studio (5-tab interactive companion app)
zig build companion -Doptimize=ReleaseFast && ./zig-out/bin/MetalForgeStudio

# Build and launch the interactive Showcase app
zig build showcase -Doptimize=ReleaseFast && ./zig-out/bin/MetalForgeShowcase

# Run all 6 C-ABI integration test suites (clang -O2 -Wall -Wextra -Werror)
zig build test-c

# Run ARM64 NEON / memory / concurrency microbenchmarks (ReleaseFast + -O3)
zig build bench -Doptimize=ReleaseFast

# Build unified static archive (build/libmetalforge.a) for C / Objective-C / Swift apps
make lib
```

### Using in a Zig Project
Add MetalForge to `build.zig.zon`, then import `@import("metalforge")`:
```zig
const mf = @import("metalforge");

// 120Hz analytical spring physics
var spring = mf.anim.Spring1D{ .x = 0, .v = 0 };
mf.anim.springStep(&spring, 1.0, mf.anim.SpringConfig.bouncy, 1.0 / 120.0);

// NEON-accelerated UTF-8 & Arabic RTL/Harakat analysis
const script = mf.utf8.analyze("بِالْعَمَلِ الدَّؤُوبِ 🚀");
// script.has_arabic == true, script.has_combining_marks == true, script.rtl_dominant == true

// Oklab perceptual color blending & 4-wide NEON frustum culling
const mixed = mf.simd.oklabLerp(.{ .r = 0.95, .g = 0.2, .b = 0.3, .a = 1.0 },
                                .{ .r = 0.1, .g = 0.7, .b = 0.98, .a = 1.0 }, 0.5);
```

### Using in an Objective-C / C Project
Link `build/libmetalforge.a` with:
```text
-framework Cocoa -framework Metal -framework MetalKit -framework QuartzCore -framework CoreText -framework CoreGraphics -framework AudioToolbox
```
and `#import "metalforge.h"` (which pulls in all C headers and, under `__OBJC__`, `mf_metal.h` and `mf_ui.h`).

---

## Documentation

- [Architecture & GPU Pipeline Guide](docs/ARCHITECTURE.md)
- [Complete API Reference](docs/API_REFERENCE.md)

## License

MIT — see [LICENSE](LICENSE).
