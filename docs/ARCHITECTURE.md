# MetalForge Architecture

MetalForge splits cleanly into a **platform-agnostic, zero-allocation Zig 0.17 core** and a **thin, hardware-accelerated macOS Metal / CoreText / CoreAudio presentation layer**.

```mermaid
flowchart TD
    App["macOS App (Zig / ObjC / C)"] --> UI["mf_ui.m (Immediate-Mode UI Kit)"]
    App --> ZigCore["Zig 0.17 Core (src/root.zig)"]
    UI --> Metal["mf_metal.m (MTKView + 4 GPU Pipelines)"]
    UI --> ZigCore
    ZigCore --> Anim["anim.zig (SIMD Springs, Splines, Pools)"]
    ZigCore --> UTF8["utf8.zig (Arabic RTL, Harakat, BiDi, Emoji)"]
    ZigCore --> Mem["memory.zig (FrameArena + Generational FixedPool)"]
    ZigCore --> Conc["concurrent.zig (Wait-Free SpscRing, TripleBuffer, JobPool)"]
    ZigCore --> Comp["comptime_kit.zig (Comptime Easing LUT, WCAG, NEON Batch)"]
    ZigCore --> Math["math.zig (Arena, Kalman, Beta, WLS, Ring)"]
    ZigCore --> AudioDSP["audio.zig (Lock-free 16-Voice DSP)"]
    AudioDSP --> AudioMac["mf_audio_mac.c (CoreAudio AudioUnit)"]
    Metal --> Shaders["mf_shaders.metal (Zero-copy .incbin)"]
    Metal --> CoreText["CoreText 2x/3x Retina Font Cascade LRU"]
```

## 1. Memory Model (Strictly Bounded, Zero Per-Frame Heap Churn)
- **GPU Scratch Queues**: All per-frame geometry buffers (`_sdf`, `_ovSdf`, `_lines`, `_parts`, `_quads`) are fixed-size arrays owned by `MFMetalContext`. Zero `malloc` calls happen inside `drawInMTKView:`.
- **Bounded LRU Text Atlas**: `MF_TEXT_CACHE_CAP = 384` textures keyed by 64-bit FNV-1a hash of `(utf8, fontKind, size, bold, color, backingScale)`. Least-recently-used textures are recycled automatically.
- **Fixed Pools in Zig**: `Timeline` (64 tweens), `RipplePool` (16 ripples), `ParticlePool` (256 particles), `Voice` pool (16 polyphonic audio voices), and `MFUICtx` widget animation table (128 stateful widgets) all use fixed-size ring/slot storage.
- **Arena Allocator**: `mf.math.Arena` allocates page-aligned backing storage and serves arbitrary alignment (`16`, `32`, `64` bytes) in $O(1)$ bump time.

## 2. Analytical 120Hz Physics (`src/anim.zig`)
Rather than naive semi-implicit Euler integration (which drifts or explodes at variable refresh rates), MetalForge evaluates the **exact closed-form analytical solution** of the damped harmonic oscillator $\ddot{x} + 2\zeta\omega\dot{x} + \omega^2(x - x_t) = 0$ across all three regimes:
- **Critically damped ($\zeta = 1$)**: $x(t) = x_t + e^{-\omega t}\big(\Delta x + (v_0 + \omega \Delta x)t\big)$, accelerated with Zig `@Vector(2, f32)` SIMD for 2D motion.
- **Underdamped ($\zeta < 1$)**: $\omega_d = \omega\sqrt{1-\zeta^2}$, decaying sinusoidal overshoot.
- **Overdamped ($\zeta > 1$)**: Real exponential roots $r_{1,2} = -\omega(\zeta \mp \sqrt{\zeta^2 - 1})$.

Result: **Identical trajectories at 60Hz, 120Hz ProMotion, and 240Hz**, verified automatically by `zig build test`.

## 3. Full UTF-8, Arabic RTL & Complex-Script Typography (`src/utf8.zig` + `src/mf_metal.m`)
- **Zero MacRoman Pitfalls**: All Cocoa bridges convert C strings strictly with `[NSString stringWithUTF8String:]` and wrap mixed-script dropdown items in Unicode First-Strong Isolate (`U+2068 ... U+2069`) so numbers, symbols, and Arabic phrases never scramble under BiDi reordering.
- **CoreText Font Cascade**: Every font descriptor attaches explicit fallbacks (`GeezaPro`, `PingFangSC-Regular`, `AppleColorEmoji`, `AppleSymbols`) so Latin, Arabic cursive + Harakat, CJK, and Emoji render with zero `□` tofu boxes.
- **Glyph-Path Bounds**: `CTLineGetBoundsWithOptions(..., kCTLineBoundsUseGlyphPathBounds)` is unioned with typographic ascent/descent so stacked Arabic Harakat (Shadda + Fatha/Kasra/Damma/Tanween) never clip vertically.
- **Cluster-Safe Editing & Ellipsis**: `mf_utf8_prev_cluster` and `mf_utf8_next_cluster` treat base letters + combining marks (`U+064B..U+065F`, `U+0300..U+036F`) and ZWJ Emoji sequences as indivisible units during Backspace and `…` truncation.

## 4. Zero-Copy Metal Shaders & Sleep-on-Idle GPU Pacing
- `src/mf_shaders_inc.S` embeds `src/mf_shaders.metal` directly into ARM64 `__TEXT,__const` via `.incbin`. At startup `MFMetalContext` compiles it once via `[device newLibraryWithSource:]` (~4ms on Apple Silicon) with zero runtime file I/O and no dependency on Xcode's optional Metal CLI toolchain.
- When `updateAndDrawWithDt:time:` returns `NO` and no user event arrived, `MFMetalContext` sets `MTKView.paused = YES`, dropping CPU and GPU utilization to **0.0%** until the next pointer, scroll, or keyboard event triggers `[ctx wake]`.
