# MetalForge

**A zero-dependency, pure-native macOS Metal UI, 120Hz Animation, Full UTF-8/RTL Typography, Procedural CoreAudio & Signal-Processing framework written in Zig 0.17 + Objective-C + Metal Shading Language.**

Zero Electron. Zero WebView. Zero SwiftUI overhead. Sub-millisecond GPU frames with automatic 0% idle sleep.

---

## Highlights

- **Zig 0.17 Core (`src/*.zig`)** with full C-ABI exports (`include/metalforge.h`) and native Zig module (`@import("metalforge")`):
  - **`anim.zig`** — Analytical closed-form harmonic oscillators (underdamped, critically damped, overdamped — exact timestep invariance across 60/120/240Hz), SIMD `@Vector(2, f32)` 2D springs, CSS cubic-Bezier & Catmull-Rom splines, 12 easing functions, zero-malloc 64-slot keyframe `Timeline`, AppKit-style momentum decay + rubber-band scroll physics, trauma micro-shake, bounded 16-slot ripple ring pool, and 256-slot particle/confetti physics pool.
  - **`utf8.zig`** — Full UTF-8 & Unicode complex-script engine: Arabic / Hebrew / Syriac / Thaana RTL detection, Arabic Harakat/Tashkeel (`U+064B..0x065F`, `U+0670`) & combining-mark cluster awareness, Emoji + ZWJ grapheme boundaries (`prevCluster` / `nextCluster`), cluster-safe `…` truncation, and Unicode FSI/PDI (`U+2068`/`U+2069`) BiDi isolation for mixed LTR/RTL UI & `NSMenu` dropdowns.
  - **`math.zig`** — 64-byte cache-line aligned bump `Arena`, 1D scalar `Kalman1D` filter with adaptive $3\sigma$ outlier rejection, online Bayesian `BetaBinomial` posterior & Expected Information Gain, Weighted Least Squares (`wlsFit` with $R^2$), comptime-generic `GenericRingBuf(T, N)` + EWMA/CV metrics, and 64-bit FNV-1a hashing.
  - **`memory.zig` / `mf_memory.h`** — Double-buffered ping-pong `FrameArena` (64-byte Apple Silicon cache-line alignment, `std.mem.Allocator` vtable, `mark`/`rewind` nested scratch, peak watermark telemetry) + `comptime`-generic `FixedPool(T, cap)` with generational handles preventing use-after-free/ABA bugs.
  - **`concurrent.zig` / `mf_concurrent.h`** — Wait-free `comptime`-checked `SpscRing(T, cap_pow2)` (64-byte cache-line padded atomics, zero false sharing), lock-free `TripleBuffer(T)` snapshot handoff for 120Hz render threads, and fixed-thread persistent `JobPool` (`std.Thread` workers + bounded queue + `waitIdle()`).
  - **`comptime_kit.zig`** — Compile-time baked `[12][257]f32` easing LUT (`easeFast`), compile-time WCAG AAA contrast assertions (`contrastRatio`), and 4-wide ARM64 NEON SIMD `@Vector(4, f32)` batch spring stepper (`stepSpringBatch`).
  - **`a11y.zig` / `mf_a11y.h` + `mf_platform.m`** — First-class macOS **Accessibility & VoiceOver** (`NSAccessibilityElement` bridge exposing every GPU widget's role, UTF-8 label, value, and exact screen frame; `Tab`/`Shift+Tab` keyboard traversal with animated macOS focus ring; `Space`/`Return` activation & `←`/`→` slider/tab stepping; live `NSAccessibilityAnnouncementRequestedNotification`; automatic OS **Reduced Motion**, **High Contrast**, and **Dynamic Font Scale** support).
  - **`layout.zig` / `mf_layout.h`** — Zero-allocation declarative `Rect` splits (`splitTop`/`Bottom`/`Left`/`Right`, `inset`, `pad`, `center`), Flexbox-style weighted `HStack`/`VStack`, responsive `Grid`, and `comptime`-generic bounded `UndoStack(T, cap)`.
  - **`mf_platform.m` / `mf_platform.h`** — Native macOS UTF-8 Clipboard (`⌘C`/`⌘V`/`⌘X`/`⌘A` in text inputs), Force Touch Trackpad Haptics (`NSHapticFeedbackManager`), System Dark Mode detection, crash-safe atomic file persistence (`temp + fsync + rename`), and native `NSOpenPanel`/`NSSavePanel` dialogs.
  - **`audio.zig` + `mf_audio_mac.c`** — Lock-free 16-voice polyphonic procedural CoreAudio synthesizer with `comptime`-generated noise table, 2-pole resonant biquad bandpass filter, constant-power stereo panning, `tanh` soft-clip limiter, and 9 built-in tactile/UI sound presets.
- **Pure Metal GPU Engine (`src/mf_metal.m` + `src/mf_shaders.metal`)**:
  - Shaders embedded zero-copy into ARM64 `__TEXT,__const` via `.incbin` and compiled at runtime via `newLibraryWithSource:` (no Xcode MetalToolchain CLI required).
  - **4 GPU Pipelines**:
    1. **SDF Material Rectangles** (10 material modes: Flat, Vertical/Horizontal Gradients, Sculpted Keycap Bevel, Anodized Aluminum, Frosted Glass with micro-dither, Breathing Halo, Analytic Soft Elevation Shadow, GPU SDF Radial Progress Ring with rounded end-caps, and Animated Specular Shimmer).
    2. **Full UTF-8 Retina CoreText LRU Text Engine** (384-slot bounded cache, automatic font cascade `SF Pro` → `GeezaPro` → `PingFangSC` → `AppleColorEmoji` → `AppleSymbols`, automatic RTL writing direction, glyph-path bounds so Harakat never clip, optional 22pt horizontal edge feather).
    3. **Antialiased Flowing Lines & Quadratic Bezier Arcs** with GPU-marched soft dashes.
    4. **Instanced Luminous Particle & Ripple Disc Pipeline** (radial glow cores + antialiased ring strokes).
  - **Event-driven 120Hz ProMotion frame pacing** with automatic `MTKView.paused = YES` sleep-on-idle (0% GPU/CPU when static).
  - **Headless offscreen Retina PNG snapshot API** (`renderSnapshotToPng:`) for automated visual regression testing.
- **Immediate-Mode Native UI Kit (`src/mf_ui.m`)**:
  - Theme engine (`mf_theme_light`, `mf_theme_dark`) + `NSAppearance`-synced native `NSMenu` dropdowns.
  - Buttons (Primary gradient, Secondary, Ghost, Danger, Pill), Spring Toggle Switch, Continuous Slider, Animated Segmented Control, Collapsible Accordion, Cluster-safe UTF-8 Text Input with spring caret, Badges, Shimmer Progress Bar, Radial Progress Ring, Sparkline Area Chart, Interactive Gradient Bar Chart, Elevated Cards, Slide-Over Drawer, Spring-Scaled Modal Dialog, Auto-Dismiss Toast Queue, and Auto-Positioned Tooltips.

---

## Quickstart

### Requirements
- macOS on Apple Silicon (`arm64`)
- [Zig 0.17.0+](https://ziglang.org/) and macOS Command Line Tools (`clang`, `libtool`)

### Build, Test & Verify (Zig + GPU Snapshots)
```bash
# Run all native Zig unit tests + build Showcase + render Retina GPU PNG snapshots
zig build verify -Doptimize=ReleaseFast

# Launch the interactive macOS Metal showcase app
zig build showcase -Doptimize=ReleaseFast && ./zig-out/bin/MetalForgeShowcase

# Build unified static archive (build/libmetalforge.a) for C / Objective-C / Swift apps
make lib
```

### Using in a Zig Project
Add MetalForge to `build.zig.zon`, then import:
```zig
const mf = @import("metalforge");

var spring = mf.anim.Spring1D{ .x = 0, .v = 0 };
mf.anim.springStep(&spring, 1.0, mf.anim.SpringConfig.bouncy, 1.0 / 120.0);

const script = mf.utf8.analyze("بِالْعَمَلِ الدَّؤُوبِ 🚀");
// script.has_arabic == true, script.has_combining_marks == true, script.rtl_dominant == true
```

### Using in an Objective-C / C Project
Link `build/libmetalforge.a` with `-framework Cocoa -framework Metal -framework MetalKit -framework QuartzCore -framework CoreText -framework CoreGraphics -framework AudioToolbox` and `#import "metalforge.h"`.

---

## Documentation

- [Architecture & GPU Pipeline Guide](docs/ARCHITECTURE.md)
- [Complete API Reference](docs/API_REFERENCE.md)

## License

MIT — see [LICENSE](LICENSE).
