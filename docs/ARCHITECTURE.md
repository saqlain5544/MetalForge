# MetalForge v6.0.0 Production Architecture

MetalForge splits cleanly into a **platform-agnostic, strictly bounded, zero-per-frame-heap Zig 0.17 core**, a **hand-tuned Darwin Mach-O ARM64 NEON assembly layer**, and a **thin, hardware-accelerated macOS Metal / CoreText / CoreAudio / Accessibility presentation layer** supporting both **declarative Zero-GC HTML + CSS Grid Web UIs** and **immediate-mode native Any-Style UIs** with 128-byte Apple Silicon cache-line efficiency and a verified binary ABI (`60000`).

```mermaid
flowchart TD
    App["macOS App / MetalForge Studio / Pure-C11 Pulse App (C11 / C++17 / ObjC / Zig · pkg-config)"] --> DomApp["mf_dom_app.m (Pure-C11 Native App Runtime: NSWindow, KVO Theme, Audio, A11y, Snapshots)"]
    App --> UI["mf_ui.m (Any-Style OKLCH UI Kit, drawingCanvas:, SVG, Charts/FFT/NodeGraph, CodeEditor, Fast-Tap & Phase Scroll)"]
    App --> DomHost["mf_dom_metal.m (MFDomHost: Standalone/Embedded HTML+CSS Host + 18 Native mf-* GPU Tools + Scroll Physics + Auto-Cursor)"]
    DomApp --> DomHost
    DomHost --> CssMetal["mf_css_metal.m (MFCssRenderer: Squircles, Gaussian erf() Shadows, Oklab Gradients, 3D Transforms, CoreText Wrap)"]
    DomHost --> ZigCore["Zig 0.17 Core (src/root.zig · ABI 60000)"]
    CssMetal --> Metal["mf_metal.m (MTKView, 64-Sample Pointer Ring, 9 Pipelines incl. CSS Box/Image/Blur, Image Cache, Dual-Kawase)"]
    UI --> Metal
    UI --> Platform["mf_platform.m (VoiceOver, Clipboard, Haptics, Cursors, Dialogs)"]
    UI --> ZigCore

    ZigCore --> DOM["dom.zig (553 KB Bitset+Tiered-Slab DOM, 152 B DomNode, 18 mf-* Tags, 32-Slot Attachments, 64-Slot Signal Bindings, Combinators/Mutation/Scroll)"]
    ZigCore --> DOMTools["dom_tools.zig + mf_dom_tools.h (Unified 287 mf_dom_* Facade: 9 Budget-Tracked Tool Factories, BVH/XPBD/Audio/Canvas/SVG/Charts/Editor)"]
    ZigCore --> CSS["css.zig + css_types/grid/text/anim/parser.zig (79 KB Bytecode+Combinator Sheet, 232 KB Pooled Animator, 347 KB COW CssTree, Grid L2, 3D SLERP)"]
    DOM --> CSS
    DOMTools -. "Zero-Duplication C-ABI Bridge (23 Comptime Parity Locks)" .-> DOM
    ZigCore --> OKLCH["oklch.zig (Bjorn Ottosson OKLCH, SIMD Halley Gamut Clip 38.5ns, APCA-W3/WCAG 2.1, 11-Step Ramps, Seed Palettes)"]
    ZigCore --> Geom["geom_physics.zig (Shewchuk orient2d, Convex Hull, Iterative RDP, Flat 2D BVH 10.7us, One-Euro Filter, XPBD 1.14us)"]
    ZigCore --> SIMD["simd.zig (ARM64 NEON Color 35ns, ld4 AoS Cull, Signal, 128B ASCII, SoA Cull & Spring Refs)"]
    SIMD --> ASM["arm64_asm.S (28 Pure-Leaf Mach-O ARM64 NEON Kernels: up to 278.4 GB/s)"]
    ZigCore --> Mem["memory.zig (128B L2 Alignment, SmallBlockPool 6-Class, Canaried SlabPool, FrameArena, StringInterner, ABI Version)"]
    ZigCore --> Conc["concurrent.zig (128B Chase-Lev WorkStealingDeque, O(N) LSD Radix Sort, NEON Exclusive Scans, SpscRing, MpscQueue, parallel_for)"]
    ZigCore --> Style["style.zig (6 Aesthetic Presets, OKLCH Seed Re-Skinning & Morphing, StyleStack, Atomic SafetyStats + FaultCallback)"]
    ZigCore --> Canvas["canvas.zig (Infinite Zoom, 9 Tools, 8 Layers, O(1) Undo, 4-Wide NEON AABB Cull, Catmull-Rom AA Mesh, SVG Export)"]
    ZigCore --> SVG["svg.zig (Zero-Alloc SVG Path/XML, Triangulator, AA Stroke, 32 Icons)"]
    ZigCore --> Charts["charts.zig (1M-pt LTTB, OHLC, Donut, 1024-pt Real FFT, DAG NodeGraph)"]
    ZigCore --> AudioDSP["audio.zig (32-Voice + Pluck/FM/Pad, 4-Bus Mixer, EQ/Reverb/Delay/Comp, SampleBank, Stream)"]
    ZigCore --> AudioCodec["audio_codec.zig (Zero-Alloc WAV 8/16/24/32/f32 Codec + 4-pt Hermite Resampler)"]
    ZigCore --> Flex["flexbox.zig (Zero-Alloc 2-Pass CSS Flexbox Solver, 2048 Nodes)"]
    ZigCore --> Reactive["reactive.zig (256-Signal DAG + Hierarchical Chord Keymap)"]
    ZigCore --> TextBuf["text_buffer.zig (4 MiB Gap Buffer, NEON Line Index, 5-Lang Syntax Highlighter)"]
    ZigCore --> Telemetry["telemetry.zig (FrameProfiler, Phase Spans, MemBudget)"]
    ZigCore --> Anim["anim.zig (Analytical Springs, SmoothDamp, ScrollView, Pools)"]
    ZigCore --> Layout["layout.zig (Stacks, Grid, O(1) VirtualRange, SplitPane, UndoStack)"]
    ZigCore --> UTF8["utf8.zig (16B NEON ASCII, Arabic RTL, Harakat, BiDi, ZWJ Emoji)"]
    ZigCore --> Comp["comptime_kit.zig (Comptime Easing LUT, WCAG, NEON Spring Batch)"]
    ZigCore --> Math["math.zig (Arena, Kalman1D, BetaBinomial, WLS, RingBuf, FNV-1a)"]
    ZigCore --> A11y["a11y.zig (256-Node Accessibility Tree & Focus Nav)"]

    Style --> OKLCH
    UTF8 --> SIMD
    TextBuf --> UTF8
    TextBuf --> SIMD
    AudioDSP --> AudioCodec
    AudioDSP --> AudioMac["mf_audio_mac.c (48kHz CoreAudio AudioUnit, 256f Low-Latency Hint)"]
    AudioDSP -. "Lock-free 256-sample Scope, VU & Bus Meters" .-> UI
    AudioDSP -. "1024-pt Live Audio -> FFT Spectrum" .-> Charts
    Reactive -. "wake_cb -> 0% Idle Auto-Wake" .-> Metal
    Style -. "Atomic MfSafetyStats + MfFaultCallback" .-> UI
    Telemetry -. "256-frame stats + spans" .-> UI
    Metal -. "MFMetalStats (GPU/CPU ms, Atlas, VecMesh, Clip Unwinds)" .-> UI
    Metal --> Shaders["mf_shaders.metal (9 Visual Pipelines incl. Instanced CSS Batching, 16 SDF Modes, .incbin)"]
    Metal --> VecMesh["Lazy Grow-on-Demand 2D Vector Mesh Pipeline (mf_vec_vs / mf_vec_fs)"]
    Canvas -. "32B MfCanvasVert == MfVecVertex (Direct 1-Draw-Call Upload)" .-> VecMesh
    Metal --> Atlas["Lazy 2048x2048 R8 Shelf-Packed Glyph Atlas (1-Draw-Call Instanced Text)"]
    Metal --> CoreText["VRAM-Capped CoreText BGRA8 O(1) Hash + Intrusive LRU Cache (16 MB default)"]
    Metal --> Kawase["Lazy Half/Quarter-Res Dual-Kawase Backdrop Blur (Auto-Released After 120 Idle Frames)"]
```

---

## 1. Perceptual OKLCH Color Pipeline — CPU & GPU (`src/oklch.zig` + `src/style.zig` + `src/mf_shaders.metal`)

MetalForge v5.0 elevates perceptual color accuracy across both CPU design-token generation and GPU fragment shaders using Björn Ottosson's Oklab / OKLCH color space with zero heap allocations and strict NaN/Inf/NULL hardening:

```mermaid
flowchart LR
    Seed["Seed Hue/Chroma or sRGB Color"] --> CPU["oklch.zig (LMS Cube-Root <-> Oklab <-> OKLCH)"]
    CPU --> Halley["Halley-Newton Constant-L/H Gamut Clip (38.5 ns/op)"]
    CPU --> Contrast["WCAG 2.1 + APCA-W3 (0.0.98G-4g) Binary-Search Solver"]
    Halley --> Palette["11-Step Tonal Ramp / 15-Token MfOklchPalette"]
    Contrast --> Palette
    Palette --> Style["mf_style_from_oklch_seed + OKLCH Theme Morphing"]
    Style --> GPU["mf_shaders.metal (Oklab Gradients + Mode 15 OKLCH Wheel + IGN Dither)"]
```

- **Exact Björn Ottosson OKLCH ↔ sRGB & Constant-`L`/`H` Halley-Newton Gamut Clipping (`src/oklch.zig`)**:
  - Converts linear sRGB ↔ LMS cone responses (`cbrtf`) ↔ Oklab `(L, a, b)` ↔ cylindrical OKLCH `(L, C, H)` with exact IEC 61966-2-1 gamma transfer functions.
  - Out-of-gamut OKLCH colors are clipped onto the exact sRGB gamut triangle along constant lightness `L` and constant hue angle `H` using Björn Ottosson's analytic sRGB gamut cusp approximation followed by SIMD Halley-Newton root refinement (`mf_oklch_gamut_clip`) and Estrin `log2`/`exp2` transfer curves. Unlike naive per-channel RGB clamping, this guarantees **zero hue shifts** while running full gamut-clip + sRGB conversion at **25.98 M ops/s (38.49 ns/op)** (and `mf_color_oklab_lerp` at **28.25–33.20 M ops/s / 30.1–35.4 ns/op**).
  - `mf_oklch_lerp` implements all four CSS Color 4 hue interpolation arcs (`MF_HUE_SHORTEST`, `MF_HUE_LONGEST`, `MF_HUE_INCREASING`, `MF_HUE_DECREASING`) with proper **powerless achromatic hue handling** when either endpoint approaches zero chroma.
- **Dual Accessibility Contrast Engine (WCAG 2.1 & APCA-W3 `0.0.98G-4g`)**:
  - `mf_oklch_contrast_wcag` computes exact relative luminance ratios in `[1.0, 21.0]`.
  - `mf_oklch_contrast_apca` computes polarity-aware perceptual lightness contrast `Lc` in `[-108, +106]` (positive = dark text on light background, negative = light text on dark background).
  - `mf_oklch_ensure_contrast` binary-searches perceptual lightness `L` along the OKLCH axis to guarantee a requested minimum WCAG ratio against `bg` without distorting hue or chroma.
- **11-Step Tonal Ramps & Seed-Generated Design Systems**:
  - `mf_oklch_tonal_ramp` synthesizes a perceptually balanced 11-step ramp (`50, 100..900, 950`).
  - `mf_oklch_palette_from_seed` constructs a complete 15-token WCAG AA/AAA-verified `MfOklchPalette` for dark or light mode; `mf_style_from_oklch_seed` injects that palette into any structural `MfStylePresetId` (preserving radii, border widths, shadows, spacing, and material style), and `mf_style_lerp` morphs between themes perceptually in OKLCH space.
- **GPU Oklab Gradients & Mode 15 Analytical OKLCH Color Wheel (`src/mf_shaders.metal`)**:
  - Fragment helpers `linear_to_oklab`, `oklab_to_linear`, `oklab_mix`, and `mf_oklch_to_srgb` upgrade `MF_MAT_GRADIENT_V` (Mode 1), `MF_MAT_GRADIENT_H` (Mode 2), and `MF_MAT_AURORA` (Mode 10) to perceptual Oklab interpolation with Interleaved Gradient Noise (`mf_ign_dither`) micro-dithering to eliminate 8-bit banding.
  - **Mode 15 (`MF_MAT_OKLCH_WHEEL` / `[MFMetalContext drawOklchWheel:...]`)** renders an analytical OKLCH color picker in a single SDF quad with `extra = { L, maxC, hueDeg, style }`:
    - `style == 0`: Full Hue-Chroma disc (`C = 0` at center → `maxC` at rim) with optional antialiased rim border.
    - `style == 1`: Outer full-chroma Hue ring + inner selected OKLCH swatch disc.
    - `style == 2`: Pure annular Hue ring with transparent center.
    - All three styles overlay an analytical selection reticle positioned at `selectedHue` with IGN micro-dither and per-instance rounded SDF clipping.

---

## 2. Hand-Tuned Apple Silicon ARM64 NEON Assembly Layer (`src/arm64_asm.S` + `include/mf_simd.h`)

To saturate Apple Silicon's wide out-of-order NEON execution units and 128-byte L2 streaming bandwidth beyond compiler auto-vectorization, `src/arm64_asm.S` provides **28 pure-leaf Mach-O `arm64` assembly kernels** (up to **278.4 GB/s**) linked directly into `libmetalforge_zig.a` and `libmetalforge.a`:

- **Strict Darwin Mach-O AAPCS64 ABI Discipline**:
  - Section `.section __TEXT,__text,regular,pure_instructions`, 16-byte function alignment (`.align 4`), Mach-O leading-underscore exports (`_mf_asm_*`).
  - Pure leaf routines with zero stack frame overhead: touch **only** caller-saved registers (`x0`–`x15`, `v0`–`v7`, `v16`–`v31`), strictly preserving `x18` (Darwin platform register), `x19`–`x28`, and `d8`–`d15` (verified across 2,083 disassembled instructions with 0 forbidden registers).
  - Every kernel implements full `NULL`/zero-count guards, NaN/±Inf safety, unaligned/arbitrary tail handling, and in-place aliasing safety where applicable.
- **Hot-Path Wiring & Verified Apple Silicon Throughput (ReleaseFast)**:
  - **Core SIMD (`src/simd.zig`)**: `is_ascii` (128B/iter `ldp` ×4 OR-tree + `umaxv`, **205.6–214.0 GB/s**), `dot_f32` (8-accumulator 32-float/iter `fmla`, **144.9 GB/s** @ 64K), `minmax_f32` (branchless `facge`+`orn` NaN/±Inf skip, **69.9 GB/s**), `cull_rects_aabb` (8-wide SoA, **71.2 GB/s**), `cull_rects_aos` (8/4-rect `ld4` AoS, **2,584–2,916 M rects/s**), `lerp_f32` (**278.4 GB/s**), `mul_f32` (**273.0 GB/s**), `premultiply_rgba_f32` (**77.4 GB/s**), `tanh_approx_f32` (**75.3 GB/s**), `alpha_blend_rgba_f32` (**58.4 GB/s**), and `srgb_to_linear_f32` (**38.7 GB/s**) all dispatch directly to `mf_asm_*` on macOS `aarch64` with portable Zig fallbacks intact.
  - **Pro Audio DSP (`src/audio.zig`)**: `_mf_asm_audio_mix_add_f32` (**278.0 GB/s**), `_mf_asm_stereo_gain_pan_f32` (**160.9 GB/s**, 16-float/iter fused mono-to-stereo FMA pan), and `_mf_asm_audio_peak_rms_f32` (**72.4 GB/s**, single-pass stereo peak + sum-of-squares) drive voice bus accumulation, sub-bus mixing, and master/sub-bus metering (**9.61 µs/block = 555x real-time @ 48kHz**).
  - **Real FFT & Charts (`src/charts.zig`)**: `_mf_asm_fft_butterfly_f32` (**248.2 GB/s**, 8-wide `ldp`/`stp` dual-pipe complex butterfly) executes all `half_len >= 8` Radix-2 stages over contiguous stage twiddles (**0.99 µs/FFT**, 1.01M FFTs/s); `_mf_asm_lttb_bucket_f32` provides 4-wide NEON LTTB bucket scanning (**4,484 M pts/s**).
  - **Radix Sort & Scans (`src/concurrent.zig`)**: `_mf_asm_scan_exclusive_u32` (8-u32/iter NEON Hillis-Steele exclusive prefix sum, **64.6 GB/s**) and `_mf_asm_radix_hist4_u32` (single-pass 4-way unrolled 4×256-bucket histogram, **7.1 GB/s**) accelerate `scanExclusiveU32` and `radixSortU32Pairs` (**0.294 ms / 100k pairs**, 340.1 M pairs/s).
  - **UTF-8, Gap-Buffer Text & CSS/Metal Hot Paths (`src/text_buffer.zig`, `src/mf_css_metal.m`)**: `_mf_asm_utf8_count_cp` (64B/iter NEON ASCII fast-skip + non-continuation count, **174.4 GB/s**), `_mf_asm_find_newlines` (**61.2 GB/s**), `_mf_asm_ascii_advance_f32` (**4.06 GB/s**), and `_mf_asm_mem_zero_128` (**123.8 GB/s**) accelerate UTF-8, `TextBuffer`, and `MFCssRenderer`.
  - **Geometry, BVH, Hashing & Springs (`include/mf_simd.h`)**: `_mf_asm_mat4_mul` (**7.4 ns/op**), `_mf_asm_mat4_mul_vec4_batch` (**135.1 GB/s**), `_mf_asm_bvh_aabb_test4_f32` (**1.26 ns/call**), `_mf_asm_bvh_ray_slab4_f32` (**1.86 ns/call**), `_mf_asm_fnv1a_u64` (**1.09 GB/s**), and `_mf_asm_spring_step4_crit` (~12 NEON instructions) are directly callable from C/C++/ObjC/Zig.

---

## 3. 128-Byte Apple Silicon L2 Cache-Line Memory & Lock-Free Concurrency (`src/memory.zig` + `src/concurrent.zig`)

Apple Silicon P-cores and E-cores operate on **128-byte L2 cache lines** (`MF_APPLE_CACHELINE = 128u`), double the traditional x86-64 64-byte line. Placing independent producer/consumer atomics or adjacent pool slots on the same 128-byte line causes cross-core cache-line ping-pong. MetalForge v5.0 aligns all hot allocator and concurrent structures to 128 bytes:

- **Segregated 6-Class Fixed-Arena `MfSmallBlockPool` (`mf_sballoc_*`)**:
  - Eliminates system `malloc`/`free` overhead for small dynamic UI/graph/tooling objects via 6 segregated size classes: **`32, 64, 128, 256, 512, 1024` bytes** (`MF_SB_NUM_CLASSES = 6`), using comptime class strides (zero runtime `udiv` on `free`) and a **coalesced single-mmap** backing region (saving 16 KB per pool on Apple Silicon's 16 KB pages).
  - Features **O(1) intrusive per-class freelists**, **128-byte cache-line slot isolation**, head and tail **guard canaries** (`mf_sballoc_verify`), `0xDE` poison-on-free in `Debug`/`ReleaseSafe`, double-free & foreign-pointer rejection (`rejected_frees`), and exact `live_blocks`, `live_bytes`, `peak_bytes`, `live_class_bytes`, and per-class `class_live[6]` leak telemetry.
- **Coalesced Single-`mmap` `FrameArena`, `SlabPool` & `StringInterner`**:
  - On Apple Silicon's 16 KB VM page size, separate control/data allocations waste whole pages. `MfFrameArena` (`-16 KB/arena`), `CSlabPool` (`-16 KB` + compact 64 B slots: `540 KB → 272 KB` for 4096×32 B, `-50%`), and `MfStringInterner` (`-48 KB`: 1 `mmap` instead of 4) each pack metadata and buffers into a **single contiguous `mmap`**.
  - `MfSlabPool` pairs 64-bit generational handles (`MfSlabHandle`) with `MFSLABHD`/`MFSLABTL` canaries; `MfStringInterner` provides bounded O(1) FNV-1a deduplication with `mf_intern_cstr`.
- **Chase-Lev Bounded Lock-Free Work-Stealing Deque (`MfWorkStealingDeque` / `WorkStealingDeque(T, cap_pow2)`)**:
  - Separates `top` and `bottom` atomic indices onto distinct **128-byte cache lines** to eliminate false sharing between the owning worker and remote stealers.
  - Owner pushes and pops **LIFO** at `bottom` (preserving L1/L2 temporal locality); stealers steal **FIFO** from `top` via `cmpxchgStrong` (`seq_cst` ordering on the single-item race between `popBottom` and `steal`).
- **Zero-Alloc O(N) 4-Pass 8-Bit LSD Radix Sort (`mf_radix_sort_u32_pairs`)**:
  - Performs 4 least-significant-byte counting-sort passes over `u32` keys (with optional co-sorted `u32` payloads for Z-ordered GPU draw items, BVH primitives, or particles) using caller-provided scratch buffers, **alias guards**, **50% smaller stack histograms (`8,192 B → 4,096 B`)**, and **zero heap allocations**.
  - **Skip-Constant-Byte Optimization**: Computes all 4 byte-histograms in a single initial linear pass; any byte pass where a single bucket holds all `count` keys is skipped automatically.
- **Zero-Alloc NEON Exclusive Prefix Sums (`mf_scan_exclusive_f32` / `mf_scan_exclusive_u32`)**:
  - Computes in-place-safe exclusive prefix sums (`output[i] = sum(input[0..i])`) using 4-wide NEON intra-register Blelloch-style vector shifts plus running carry propagation, returning the total sum.
- **Wait-Free SPSC `MfEventRing`, Compact Vyukov `MfMpscQueue` & Dekker Spin-Then-Park `MfJobPool`**:
  - `MpscQueue(MpscMsg, 1024)` compacts per-slot padding from `131,328 B → 65,792 B` (`-50%`) while preserving 128-byte producer/consumer cursor separation.
  - `MfJobPool` uses a **hybrid Dekker spin-then-park** protocol (`0%` idle CPU vs. 100% busy-spin) with stack-synchronized `parallel_for` inline main-thread participation.

---

## 4. Computational Geometry, Flat 2D BVH, One-Euro Filter & XPBD Physics (`src/geom_physics.zig` + `include/mf_geom.h`)

`src/geom_physics.zig` supplies deterministic, strictly bounded, zero-heap geometric and physics kernels tailored for CAD tools, canvas editors, hit testing, and tactile 120Hz UI motion:

- **Exact-Sign 2D Predicates, Hulls, Simplification & Analytic SDFs**:
  - **`mf_geom_orient2d`**: Implements Jonathan Shewchuk's adaptive-precision `f64` orientation predicate with `2^±520` scaling (fast IEEE filter falling back to exact error-free Two-Product / Two-Sum floating-point expansions on near-collinear configurations) — guarantees topologically consistent signs even for extreme or nearly collinear coordinates.
  - **`mf_geom_point_in_poly`**: Exact non-zero winding-number test inclusive of boundary edges.
  - **`mf_geom_convex_hull`**: Andrew's Monotone Chain $O(N \log N)$ strictly convex CCW hull with zero heap allocations, **93.7% smaller stack (`65,544 B → 4,104 B` for `≤256` pts)**, and **in-place aliasing support** (`in_pts == out_hull`).
  - **`mf_geom_simplify_rdp`**: Iterative explicit-stack Ramer-Douglas-Peucker polyline simplification (zero recursion, zero stack-overflow risk, in-place safe) guaranteeing every dropped point lies within $\le \varepsilon$ Euclidean distance of the simplified polyline.
  - **Analytic SDFs**: Exact rounded-box SDF (`mf_sdf_rounded_box`), line-segment SDF (`mf_sdf_segment`), and Inigo Quilez polynomial smooth-minimum blending (`mf_sdf_smin`).
- **Flat Cache-Friendly Zero-Alloc 2D BVH (`MfBvh2D`)**:
  - Fixed capacity (`MF_BVH_MAX_ITEMS = 1024`, `MF_BVH_MAX_NODES = 2048`) laid out in a compact **24-byte preorder `MfBvhNode`** (`min_x, min_y, max_x, max_y, right_or_first, count`):
    - `count > 0` ⇒ leaf covering `items[right_or_first .. right_or_first + count)`.
    - `count == 0` ⇒ internal node where left child is implicitly `this_idx + 1` (linear prefetch friendly) and right child is `right_or_first`.
  - Built in-place with **Hoare median-of-3 quickselect** longest-axis partitioning (eliminates $O(N^2)$ equal-centroid degeneracy; **10.73 µs** for 1,000 items); iterative stack-based AABB rect query runs in **93 ns**, and front-to-back NEON slab-ordered raycast (`mf_bvh_raycast`) with subnormal-safe edge handling and early-out pruning on `best_t` runs in **98 ns**.
- **Casiez One-Euro Adaptive Low-Pass Filter (`MfOneEuroFilter`)**:
  - Smooths noisy trackpad/stylus/drag signals by dynamically scaling the low-pass cutoff frequency $f_c = f_{c,\min} + \beta |\dot{\hat{x}}|$ — rock-steady jitter elimination at low velocity with minimal phase lag during rapid pointer flicks.
- **2D XPBD Elastic Physics Solver (`MfXpbdWorld`)**:
  - Bounded Extended Position-Based Dynamics solver (`MF_XPBD_MAX_BODIES = 128`, `MF_XPBD_MAX_CONSTRAINTS = 256`) supporting sub-stepped semi-implicit prediction, physically consistent compliance $\tilde{\alpha} = \text{compliance} / \Delta t_{\text{sub}}^2$ with accumulated Lagrange multipliers (`lambda`), pinning, impulses, and AABB boundary collisions with restitution — solving a 16-link pinned chain × 8 substeps in **1.14 µs/step (875,957 steps/s)**.

---

## 5. Production ABI Contract, Safety Invariants & Fault Telemetry (`include/mf_version.h`, `src/style.zig`, `Makefile`)

Every subsystem enforces strict crash-free and production-packaging guarantees:

1. **Binary ABI & Version Contract (`include/mf_version.h`, `src/memory.zig`)**:
   - Headers and Zig core lock `MF_VERSION_MAJOR = 6`, `MF_VERSION_MINOR = 0`, `MF_VERSION_PATCH = 0`, `MF_VERSION_STRING = "6.0.0"`, and `MF_ABI_VERSION = 60000u`.
   - Compile-time C `_Static_assert` / `MF_CSS_STATIC_ASSERT` guards paired with Zig `comptime` `@sizeOf` checks and runtime `mf_*_struct_size()` introspection lock binary struct layouts across all Zig ↔ C boundaries.
   - The compiled archive exports `mf_version_string()` and `mf_abi_version()`; consumers call `mf_abi_is_compatible()` at startup to verify exact header-vs-library ABI parity.
2. **Zero Per-Frame Heap Allocations & Generational Handles**:
   - All GPU vertex/index/instance queues, BVH/XPBD/SVG/LTTB/FFT/NodeGraph working arrays, audio voices/FX/SampleBank pools, style stacks, and widget hash tables use bounded or grow-on-demand lazy pools and 128B-aligned ping-pong `FrameArena` memory.
   - `MfSlabPool`, `MfSmallBlockPool`, `MfSignalStore`, and `SampleBank` reject stale handles, double frees, and buffer overruns deterministically (guard canaries + `0xDE` poison-on-free in `Debug`/`ReleaseSafe`).
3. **Automatic End-of-Frame Scope Unwinding & Pervasive Guards**:
   - `MFUICtx endFrame` unwinds unclosed `beginScrollArea:` / `beginVirtualList:`, `beginCommandPalette:`, `beginModal:`, `beginDrawer:`, `overlayMode`, and `pushStyle:` scopes (`MF_FAULT_UNBALANCED_SCOPE`).
   - `MFMetalContext` automatically drains unpopped `pushClipRect:` / `pushRoundedClipRect:radius:` entries at frame submission (`MFMetalStats.unbalancedClipPops`).
   - Every C-ABI, ARM64 ASM, and Objective-C entry point guards `NULL` pointers (`MF_FAULT_NULL_GUARD`), out-of-range indices (`MF_FAULT_BOUNDS_GUARD`), and non-finite floats (`MF_FAULT_NAN_GUARD`).
4. **Lock-Free Atomic Safety Auditor & Seqlock-Protected Fault Callback Hook**:
   - `mf_safety_get_stats()` snapshots global lock-free `MfSafetyStats` counters (`live_resources`, `peak_resources`, `unbalanced_scopes`, `null_guard_hits`, `bounds_guard_hits`, `nan_guard_hits`, `stale_handle_rejects`, `total_faults`), rendered live by `MFUICtx safetyBadge:`.
   - `mf_safety_set_fault_callback(MfFaultCallback cb, void *user_data)` uses a **seqlock** to pair `(callback, user_data)` atomically without torn reads across threads (`NULL` unregisters).
5. **Production Packaging & Apple Silicon CI**:
   - `make lib` merges `zig-out/lib/libmetalforge_zig.a` (including `arm64_asm.o`) and all compiled Objective-C/Metal objects (`mf_shaders_inc.o`, `mf_audio_mac.o`, `mf_platform.o`, `mf_metal.o`, `mf_css_metal.o`, `mf_dom_metal.o`, `mf_dom_app.o`, `mf_ui.o`) via `libtool -static` into `build/libmetalforge.a`.
   - `make install` installs `libmetalforge.a`, all 30 headers (`include/*.h`, including `mf_dom_tools.h` and `mf_dom_app.h`), and a prefix-expanded `metalforge.pc` (`pkg-config`).
   - `.github/workflows/ci.yml` continuously validates `Debug`, `ReleaseSafe`, and `ReleaseFast` Zig unit tests, all 19 `-Wall -Wextra -Werror` C/ObjC suites (including `test_dom_tools` and `test_dom_app`), ReleaseFast microbenchmarks `[1]`–`[23]`, headless Showcase, 16 Studio & 2 Pure-C11 DomApp Retina GPU snapshots, and an end-to-end `make install` + `pkg-config` pure-C11 consumer compile/run smoke test on `macos-15` Apple Silicon.

---

## 6. Lazy Grow-on-Demand Metal GPU Pools, `half4` Shaders & Single-Draw-Call Pipelines (`src/mf_metal.m` + `src/mf_shaders.metal`)

`MFMetalContext` runs **9 Metal render pipelines** (SDF, Backdrop Blur, 2D Vector Mesh, Instanced Atlas Text, Quad/CoreText, Lines, Particles, CSS Box/Gradient/Shadow, and CSS Image, plus 3 full-screen Dual-Kawase/blit helper pipelines) with **zero-waste lazy resource allocation** and **half-precision fragment execution**:

- **Ultra-Compact Context RAM (`1.61 MB → 211.6 KB`, `-87.1%`)**:
  - **`MFMetalContext` (`1,104.9 KB → 69.0 KB`, `-93.8%`, `< 128 KB`)**: Lazy CPU submission queues and clip batches allocate only for primitives actually drawn.
  - **`MFUICtx` (`540.6 KB → 142.6 KB`, `-73.6%`, `< 200 KB`)**: Lazy `MfFlexTree` plus lazy SVG/chart/canvas/editor scratch buffers (`~1.52 MB → 0 B` upfront, inspected via `ui.scratchMemoryBytes` and reclaimable via `[ui releaseScratchBuffers]`).
- **Lazy Grow-on-Demand Triple-Buffered MTLBuffers (`12.2 MB → 0 B` at init) & Encoder State-Shadowing**: Base and overlay triple-buffered `MTLStorageModeShared` buffers (`MF_MAX_INFLIGHT = 3`) start at **0 bytes** and grow on demand only for primitives actually submitted (`64.0 KB` total GPU buffers for the full CSS Engine Showcase, `-99.5%`), using an **encoder state-shadowing cache** (deduplicating redundant pipeline, scissor, buffer, and texture binds) + **shared CSS image ring buffer** (`setVertex/FragmentBufferOffset`) + instanced `mf_quad_vs` + 5 cached `MTLRenderPassDescriptor`s for **0 per-frame ObjC allocations** and **0.075–0.099 ms** CPU encode.
- **FP16 (`flat half4`) Metal Shaders**: Color interpolation, `flat half4` vertex-to-fragment varyings, IGN micro-dithering, Dual-Kawase blur sampling, and `mf_sdf_fs` Oklab/aurora/OKLCH wheel blending run in Apple Silicon native `half`/`half4` registers while preserving `float` for SDF coordinates and gradients — cutting `mf_sdf_fs` GPU time by **15–18%** with zero visual banding.
- **Lazy Subsystems & Auto-Releasing Blur Targets**:
  - **2048×2048 R8 Glyph Atlas** (`-6.33 MB` saved for pure CSS/DOM apps) and **2D Vector Mesh queues** (`-6.27 MB`) allocate only on first use.
  - **CSS command queues** grow on demand (`-3.4 MB` upfront savings) and `_frameArena` is sized to `1 MB` (`-3.0 MB`).
  - **Half/Quarter-Res Dual-Kawase Blur Targets** (`~21.5 MB` @ 2560×1600) allocate lazily on first `MF_MAT_BACKDROP_BLUR` / `backdrop-filter: blur()` draw and **auto-release after 120 idle frames** (or immediately via `[ctx releaseUnusedTargets]`, inspected via `ctx.hasBlurTargets`).
  - **CoreText BGRA8 LRU Cache** enforces a strict VRAM byte cap (`ctx.textCacheMaxBytes`, default `16 MB`, queryable via `ctx.textCacheBytes` and cleared with `[ctx purgeTextCache]`) with a single cached `CGColorSpaceRef`.
- **32-Byte Aligned `MfVecVertex` Format & Analytical Edge AA (`mf_vec_vs` / `mf_vec_fs`)**: `{ simd_float2 pos; float edgeAA; float _pad; simd_float4 color; }` (ABI-identical to `MfCanvasVert`) evaluates `mf_rounded_clip_alpha` in screen space with zero stencil attachments and smooth Hermite coverage `cov = aa * aa * (3.0 - 2.0 * aa)`, coalescing contiguous identical clip batches via `mf_vec_batch_append`.

---

## 7. Native GPU Drawing Canvas & Coalesced 64-Sample Force Touch Input (`src/canvas.zig`, `src/mf_metal.m`, `src/mf_ui.m`)

```mermaid
flowchart LR
    Input["Coalesced MfPointerSample Ring (64/frame, Force Touch Pressure)"] --> Widget["MFUICtx drawingCanvas: (Scroll Zoom, Pan, Eraser, Stroke Replay)"]
    Widget --> Core["canvas.zig (Stab + Velocity Pressure Fallback, 8 Layers, O(1) Undo)"]
    Core --> NEON["4-Wide NEON SoA AABB Cull (@Vector(4, f32) aabb_min/max_x/y)"]
    NEON --> Tess["Catmull-Rom Adaptive Ribbon / Shape / Disc Tessellator (Stack spine_buf)"]
    Tess --> Scratch["MFUICtx Scratch Pool (32B MfCanvasVert == MfVecVertex)"]
    Scratch --> MetalVec["MFMetalContext drawTriangles: (1 drawIndexedPrimitives: Call + Rounded SDF Clip)"]
    Core -. "Zero-Alloc SvgWriter" .-> SVGOut["Caller-Owned <svg> Buffer (mf_canvas_export_svg)"]
```

- **Compacted Storage & 9 Tools**: `MfCanvas` is compacted from `1,197,504 B → 897,480 B` (`-25.1%`: `MfCanvasPoint` `16 → 12 B`, `MfCanvasStroke` `60 → 40 B` reusing SoA AABBs, `MfCanvasUndoOp` `20 → 16 B`). Fixed capacities (`8` layers, `1,024` strokes, `65,536` points, `256` grouped undo ops, `4,096` live active points), exponential coordinate stabilization, Force Touch pressure with automatic velocity-pressure fallback for mice, grouped multi-point eraser undo, and **guaranteed single-click dot stamping** across all tools.
- **4-Wide NEON SoA AABB Culling + Streaming `RibbonStreamer` → Direct 32-Byte GPU Upload**: Compile-time verified `@sizeOf(CanvasVert) == 32` matching `MfVecVertex` byte-for-byte. `RibbonStreamer` eliminates the `49,152 B` stack `spine_buf` and removes 4096-point truncation on long strokes, plus zero-alloc `<svg>` export with dry-run size query (`mf_canvas_export_svg`).
- **Coalesced 64-Sample Force Touch Ring & Same-Frame Fast-Tap State Machine**:

```mermaid
stateDiagram-v2
    [*] --> Idle: endFrame clears edge flags & pointerSamples
    Idle --> Pressed: mouseDown (kind=1) sets _mouseDownPos, _hadPressThisFrame, _pressedWidgetId
    Pressed --> Dragging: mouseDragged (kind=2) appends MfPointerSample & locks _activeDragId
    Pressed --> SameFrameTap: mouseUp (kind=3) before frame ticks (_hadPress && _hadRelease)
    Dragging --> Released: mouseUp (kind=3) sets _dragConsumedRelease = (_activeDragId != 0)
    SameFrameTap --> Idle: Widgets hit-test _mouseDownPos/_mouseUpPos; canvas replays down+up -> dot stamped
    Released --> Idle: Click fires iff !_dragConsumedRelease & up hits pressed widget
```

  - `MFMetalView` returns `YES` from `-acceptsFirstMouse:` for immediate click-through on unfocused windows.
  - Every `mouseDown`/`mouseDragged`/`mouseUp`/`mouseMoved` appends a 16-byte `MfPointerSample { x, y, pressure, kind }` into `_pointerSamples[64]`, eliminating dropped trackpad taps, polygonal fast-stroke corners, and cross-widget drag-release leaks.

---

## 8. Zero-Alloc SVG Engine, Charts, 1024-pt Real FFT & DAG Node-Graph (`src/svg.zig`, `src/charts.zig`)

- **SVG Vector Engine (`src/svg.zig`)**: Compacted `MfSvgDoc` (`13,348 B → 12,836 B`; `MfSvgShape` `80 → 72 B`; `u16` triangulation stack ring `4,096 B → 2,048 B`), full path `d` parser (`M/L/H/V/C/S/Q/T/A/Z`) preserving post-`Z` subpath origins, bounded XML `<svg>` loader (`MF_SVG_MAX_SHAPES = 64`) with `<g>` style/opacity stack inheritance & `<![CDATA[...]]>` skipping, CW/CCW concave ear-clipping triangulator (`mf_svg_triangulate`) with CCW-only fallback, analytical AA stroke tessellator, and 32 built-in 24×24 vector icons.
- **Data Visualization & 1024-pt Real FFT (`src/charts.zig`)**: $O(N)$ `u64`-bucketed LTTB downsampling, Wilkinson/Heckbert nice axis ticks, OHLC candlesticks, vector donut charts, and stack-only in-place Radix-2 Real FFT (`64..1024` + Hann window) with Stage-1 real specialization and `f64` magnitude precision.
- **Bounded Interactive DAG Node-Graph (`MfNodeGraph`)**: Compacted from `14,860 B → 10,252 B` (`-31.0%`: `MfGraphNode` `28 → 24 B`, `MfGraphPort` `28 → 20 B`, `MfGraphEdge` `16 → 8 B`, plus `512 B` smaller stack traversal buffers), with zero-alloc DFS cycle rejection, strict/wildcard port typing, Kahn topological sort, and smooth cubic Bezier wires.

---

## 9. Production Multi-Bus Pro Audio Engine & SampleBank Dekker Guard (`src/audio_codec.zig`, `src/audio.zig`, `src/mf_audio_mac.c`)

```mermaid
flowchart LR
    subgraph Sources["RT Voices (32 Poly + 4 Plucks + Stream Ring)"]
        SFX["9 Procedural SFX / Sweeps"]
        Synth["PolyBLEP MIDI ADSR + SVF"]
        Inst["Karplus-Strong Pluck / 2-Op FM / 3-Osc Supersaw Pad"]
        Bank["32-Slot Generational SampleBank (4-pt Hermite)"]
        Stream["32,768-Frame Lock-Free SPSC PCM Stream Ring"]
    end

    subgraph Buses["4-Bus Mixing Console (Atomic Gain/Pan/Mute + Peak/RMS)"]
        B_Mus["MF_AUDIO_BUS_MUSIC"]
        B_Sfx["MF_AUDIO_BUS_SFX"]
        B_Vox["MF_AUDIO_BUS_VOICE"]
        B_Mst["MF_AUDIO_BUS_MASTER"]
    end

    subgraph FX["Master Studio FX Rack (Zero CPU When Bypassed)"]
        EQ["3-Band RBJ Stereo EQ (120Hz / 1kHz / 6kHz)"]
        Delay["500ms Stereo Ping-Pong Delay"]
        Rev["Freeverb/Schroeder Reverb (4 Combs + 2 Allpass/ch)"]
        Comp["Soft-Knee Compressor + fastTanh Limiter"]
    end

    SFX --> B_Sfx
    Synth --> B_Mus
    Inst --> B_Mus
    Bank --> Buses
    Stream --> B_Mus
    Stream -. "optional" .-> B_Vox
    B_Mus --> B_Mst
    B_Sfx --> B_Mst
    B_Vox --> B_Mst
    B_Mst --> EQ --> Delay --> Rev --> Comp --> Out["CoreAudio 48kHz Output + 256-Sample Scope Tap"]
```

- **Zero-Alloc WAV Codec & 4-Point Hermite Cubic Resampler**: Decodes 8/16/24/32-bit PCM & 32-bit IEEE float WAV (including full 16-byte `KSDATAFORMAT_SUBTYPE` GUID validation for `WAVE_FORMAT_EXTENSIBLE`) directly into planar 48kHz buffers with tail-clamped Hermite resampling and single-pass header decode, plus `mf_audio_generate_demo_wav`.
- **Leak-Proof Lazy Generational `SampleBank` & Dekker RT Guards**:
  - 16s @ 48kHz (`768,000` frames) planar pool across 32 generational slots (`MfSampleHandle`, live free frames via `mf_audio_sample_pool_free_frames`) plus 32,768-frame PCM stream ring are allocated **lazily on the control thread** via `std.heap.page_allocator` with `.release`/`.acquire` pointer publication — cutting static `libmetalforge_zig.a` `(__DATA, __bss)` from **`6.71 MB → 307 KB` (`-95.4%`)** while preserving a 100% lock-free, zero-allocation RT CoreAudio path. Lock-free `seq_cst` reader counting (`g_sample_readers[slot]`) paired with `g_sample_live_gen[slot]` invalidation guarantees wait-free RT reads and zero RT mutex blocking.
  - **Dekker RT Stream-Ring Guard (`g_stream_rt_reading` + `g_stream_discard_to` + producer lock)**: Eliminates concurrent `streamClear` / `streamPush` / RT read races with zero locks on the real-time CoreAudio thread and zero 1 KiB RT stack copy.
- **Compacted Static Audio Image & 555x Real-Time DSP (`9.61 µs/block @ 48kHz`)**: `(__DATA, __data)` `40,368 B → 368 B` (`-99.1%`), `(__DATA, __bss)` `6.71 MB → 307 KB` (`-95.4%`), 96-byte `extern union` `Voice` layout, `bus_active_mask` lazy bus clearing, ARM64 NEON ASM fused mono-to-stereo pan (`mf_asm_stereo_gain_pan_f32`), bus mixing (`mf_asm_audio_mix_add_f32`) & stereo peak/RMS metering (`mf_asm_audio_peak_rms_f32`), `Vec2` 3-band EQ, `Vec4` parallel Freeverb combs, `fastLog2Pos`/`fastExp2` + below-knee compressor bypass, and multiplicative-envelope FM synthesis.

---

## 10. Hybrid Glyph Atlas, Dual-Kawase Blur, 16 SDF Modes, Flexbox, Code Editor & Reactive DAG

- **Hybrid 2048×2048 R8 Glyph Atlas + CoreText BGRA8 Text (`src/mf_metal.m`)**: `mf_simd_is_ascii` / `mf_utf8_analyze` route ASCII/BMP glyphs (up to 72pt) to a 2048×2048 shelf-packed `R8Unorm` instanced atlas (16,384 base + 4,096 overlay glyphs, quarter-pixel subpixel X), while Arabic Harakat/Tashkeel, Hebrew RTL, CJK, and Color Emoji+ZWJ route to an O(1) 384-slot CoreText LRU cache.
- **16 GPU SDF Material Modes (`0..15`) & Dual-Kawase Backdrop Blur**: Embedded zero-copy into `__TEXT,__const` via `src/mf_shaders_inc.S` (`.incbin`). Modes `0..15` include perceptual Oklab gradients (Modes 1, 2, 10), half-res 5-pass Dual-Kawase backdrop blur (Mode 13, 0.00ms when unused), analytical sine-wave diagnostic squiggles (Mode 14), and the analytical OKLCH perceptual color wheel (Mode 15) — all unified under a 16-level hardware scissor + rounded SDF clip stack (`MF_MAX_CLIP_STACK = 16`, `MF_MAX_CLIP_BATCHES = 512`) and triple-buffered `MTLStorageModeShared` buffers (`MF_MAX_INFLIGHT = 3`) with 0.0% idle sleep.
- **Universal Any-Style Design Tokens (`src/style.zig`)**: 6 distinct presets (`MF_STYLE_LIQUID_GLASS`, `MF_STYLE_NEOBRUTALIST`, `MF_STYLE_CYBERPUNK_HUD`, `MF_STYLE_SWISS_MINIMAL`, `MF_STYLE_TACTILE_HARDWARE`, `MF_STYLE_HIGH_CONTRAST_AAA`), OKLCH seed re-skinning (`mf_style_from_oklch_seed`), perceptual OKLCH theme morphing (`mf_style_lerp`), and 16-level scoped `MfStyleStack`.
- **2-Pass CSS Flexbox, Compacted Gap-Buffer Code Editor & Reactive Signal DAG**: Zero-alloc 2,048-node `MfFlexTree` (CSS Flexbox §9.7 shrink redistribution), compacted `TextBuffer` (`108,656 B → 98,440 B`; `MfBracketMatch` `16 → 12 B`; grow-on-demand `line_starts` starting at `16 KiB` instead of `2.0 MiB` — `-99.2%` upfront per 4 MiB editor, with atomic undo/redo capacity pre-checks) + 5-language zero-alloc syntax highlighter, 256-slot topological `MfSignalStore` with `wake_cb` → `[MFMetalContext wake]` 0% idle auto-wake, and 256-binding hierarchical chord `MfKeymap`.
- **Lazy GPU & UI Capacities**: `MFMetalContext` caps queues (`MF_MAX_SDF = 2048`, `MF_MAX_OV_SDF = 512`, `MF_MAX_LINES = 1024`, `MF_MAX_OV_LINES = 256`, `MF_MAX_QUADS = 1024`, `MF_MAX_OV_QUADS = 512`, `MF_MAX_PART_GPU = 512`, `MF_MAX_VEC_VERTS = 32768`, `MF_MAX_VEC_INDICES = 65536`, `MF_MAX_OV_VEC_VERTS = 8192`, `MF_MAX_OV_VEC_INDICES = 16384`, `MF_MAX_ATLAS_GLYPHS = 16384`, `MF_MAX_OV_ATLAS_GLYPHS = 4096`, `MF_MAX_CLIP_BATCHES = 512`, `MF_MAX_POINTER_SAMPLES = 64`) while allocating triple-buffered MTLBuffers, Glyph Atlas, Vector queues, CSS queues, and Dual-Kawase blur targets lazily on demand; `MFUICtx` owns a 512-slot FNV-1a widget table (`MF_UI_WIDGET_HASH_SIZE = 1024`), 32 scroll states, 4 toasts, 256 a11y nodes, a 16-level `MfStyleStack`, a 64-sample `MfPointerSample` ring, lazy SVG/chart/canvas/editor scratch buffers (`0 B` upfront), and an embedded 2,048-node `MfFlexTree`.

---

## 11. General CSS Styling, Compact Memory Architecture, Grid Level 2 & Instanced GPU Pipeline (`src/css*.zig`, `src/mf_css_metal.m`, `src/mf_shaders.metal`)

MetalForge v6.0 delivers a complete, browser-grade CSS engine built purely in Zig + Metal with zero garbage collection and **6.8×–36.3× smaller memory footprint** through content-addressed interning, sparse bytecode, and pooled snapshots:

```mermaid
flowchart LR
    CSS["CSS Stylesheet + Inline CSS"] --> Parser["css_parser.zig (103-op SubProp Sparse Bytecode + Combinators, 79 KB StyleSheet)"]
    Parser --> Cascade["css_anim.zig (Pooled 232 KB Animator, 728 B AnimSnap, Property-Filtered Transitions, 3D SLERP)"]
    Cascade --> Grid["css_grid.zig (347 KB COW Style-Interned CssTree, Grid L2, auto-fit, sticky/abs/fixed, Stacking Contexts)"]
    Grid --> Text["css_text.zig (Knuth-Plass DP Wrapping + pre/pre-wrap + UTF-8 Grapheme Break + Justify/Ellipsis)"]
    Grid --> GPU["mf_css_metal.m + mf_shaders.metal (Instanced _cssBuf[slot] Batching, Tight-Fit LRU Text Cache, O(N) Ancestor Clips)"]
```

- **Refcounted Copy-on-Write (COW) Interned `CssTree` (`8.26 MB → 346,800 B`, `-96.0%` / `25.0×` smaller)**:
  - Stores unique `MfCssStyle` values (binary-identical 4,040 B C-ABI with zeroed padding for deterministic hashing) in a content-addressed refcounted interning pool shared across nodes, paired with `u16` `tree_order`, O(unique) `style_ht` reset, `u64` track bitmasks, `addNodeWithStyleIdx`, and identity-transform / zero-radius fast paths. A 512-node Grid holds `<= 4` unique interned styles in `< 512 KB` and solves in **32.5 µs/frame** (**30,769 solves/s**; 4.5× faster than Stage 3).
- **Sparse 103-Op `SubProp` Bytecode & Web-Parity Selector `CssStyleSheet` (`526,864 B → 79,376 B / 77.5 KiB`, `-84.9%` / `6.6×` smaller)**:
  - Replaces 128 dense 4 KB rule structs with compact 72 B `MfCssRuleHeader` entries (supporting multi-level `A B` descendant & `A > B` direct-child combinators with backtracking, `:first-child`, `:last-child`, `:nth-child(odd|even|N|An+B)`, `:empty`, `:not(...)`, and `[attr]`/`[attr="val"]` attribute selectors) pointing into a self-contained 64 KiB `payload` bytecode & combinator arena (`MF_CSS_SHEET_PAYLOAD_CAP`), with zero internal heap pointers, accurate subject & ancestor `:hover` invalidation, and fine-grained 128-bit `SubProp` cascade masks that eliminate shorthand/longhand clobbering.
- **Pooled `CssAnimator` (`4.16 MB → 231,856 B`, `-94.4%` / `18.0×` smaller)**:
  - Packs `MfCssAnimSlot` (72 B) references into compact 728 B `MfCssAnimSnap` entries plus separate LRU-evicted pools for transforms (`64`), gradients (`48`), and shadow lists (`48`), releasing `from_snap` immediately on settle, locking `reduced_motion` at byte offset `0`, and supporting property-filtered transitions (`filterTransitionStyle`) and C1 analytical spring retargeting.
- **CSS Grid Level 2 & 3D Projective Math (`src/css_grid.zig`, `src/css_types.zig`)**: W3C §7.2.3.2 `auto-fit` collapsed-track gutter suppression, W3C §11.7.1 `sum(fr) < 1` divisor, `minmax(auto/min-content/max-content, 1fr)`, explicit/reversed line placement + `span`, `dense` auto-placement, `aspect-ratio`, `position: sticky` inside scrolled containers, `display: contents` out-of-flow layout, Thomas / Graphics Gems II 4×4 matrix decomposition + quaternion SLERP (**0.11 µs/op**), and exact 4-corner asymmetric `pointInRoundedRect` projective hit-testing.
- **Prefix-Sum O(1) Knuth-Plass Line Breaker & VRAM-Capped 3-Tier Typography Cache (`src/css_text.zig`, `src/mf_css_metal.m`)**: Prefix-sum O(1) DP width queries with `1.5×max_w` early break, single-line fast path, zero-alloc `measureIntrinsicText`, `pre`/`pre-wrap`/`pre-line`, UTF-8 grapheme-cluster mid-word breaking, justification, `-webkit-line-clamp`, and wavy/dashed/dotted/double underlines. `MFCssRenderer` eliminates per-frame CoreText overhead via:
  1. **64-Slot 4-Way Font & Precomputed 128-Entry ASCII Advance LUT (`_fontCache`)**: Dispatches printable ASCII measurement directly to **`mf_asm_ascii_advance_f32`** (4× unrolled ARM64 ASM, **4.06 GB/s**) with zero ObjC/CoreText allocations.
  2. **2-Tier 512-Slot O(1) Node Measurement Cache (`_minmaxCache` + `_wrapCache`)**: Separately caches intrinsic `(min_w, max_w)` and width-dependent wrapped height.
  3. **VRAM-Capped 512-Slot 4-Way Paragraph Texture Cache (`textCacheMaxBytes`, default `16 MB`)**: Tight-fit LTR texture width (`"OK"` in a 1000 pt container = `13.9 KB`), single cached `CGColorSpaceRef`, `_bakeScratch` soft-capped at `512 KB` and cleared via **`mf_asm_mem_zero_128`** (**108–130 GB/s**), O(N) memoized ancestor clips, header-only uniform writes, and identity-filter skip (`drawSolvedTree:` `17.2 → 9.6 µs/frame`).
- **Instanced CSS Batching, Shared Image Ring & `half4` Metal Pipeline (`src/mf_css_metal.m`, `src/mf_metal.m`, `src/mf_shaders.metal`)**: Uploads CSS uniforms into a shared triple-buffered `_cssBuf[slot]` and CSS image quads into a shared ring buffer via `setVertex/FragmentBufferOffset` + `baseInstance` + encoder state deduplication (25 consecutive CSS boxes in **2 total draw calls**; `test_css_render` `31 → 23` draw calls, **0.37 ms** CPU encode, `64.0 KB` GPU bufs; `test_dom_render` `66 → 54` draw calls, **0.38 ms** CPU encode), while zero-warning `half4`-accelerated MSL shaders guard fast-math NaNs and render independent 4-corner squircles, analytical Gaussian `erf()` shadows, Oklab/sRGB gradients, per-side borders, 4×4 CSS filters, GPU images, and Dual-Kawase backdrop blur.

---

## 12. Compact Tiered-Slab Zero-GC DOM, Unified DOM Facade, Native `<mf-*>` Host & Pure-C11 App Runtime (`src/dom.zig`, `src/dom_tools.zig`, `src/mf_dom_metal.m`, `src/mf_dom_app.m`)

- **Compact Tiered-Slab `MfDom` (`15.44 MB → 589,616 B / 575.8 KiB`, `-96.3%` / `26.8×` smaller)**:
  - Stores up to `MF_DOM_MAX_NODES` (`512`) nodes using a compile-time-locked **152 B `DomNode`** (`5,520 B → 152 B`, **`36.3×` smaller**, `<= 160 B` comptime guard) backed by reusable tiered **64 B / 512 B NUL-terminated slabs** for text, IDs, placeholders, linked attributes, and inline styles, plus a **lazy `animator: ?*CssAnimator`** allocated only when transitions or `@keyframes` are present (`base sizeof(Dom) <= 620 KB` comptime guard).
  - **28.4 µs Dirty Solve / 0.003 µs Clean Skip (201-Node DOM)**: Comptime `TAG_HASHES`, in-place `initUaDefaultStyle` with plain-tag fast exit, frame-local 32-slot style-index cache (`FrameStyleCache`), partial `css_to_dom[0..prev_css_count]` clear, and cached tag-presence bitmask + compact pre-layout ID inventory in `MFDomHost` (**52.8 µs/frame** warm dirty CoreText layout, **0.004 µs** clean skip).
  - **18 Native `<mf-*>` Custom Elements (`MF_TAG_MF_SVG` `43`..`MF_TAG_MF_PALETTE` `60`)**: First-class HTML/CSS citizens with dedicated UA default styles, focusability rules, VoiceOver roles, and HTML void-tag handling (`<mf-svg>`, `<mf-chart>`, `<mf-spectrum>`, `<mf-oscilloscope>`, `<mf-color-wheel>`).
  - **Zero-Bloat 32-Slot Node Attachment Registry (`MF_DOM_MAX_ATTACHMENTS = 32`)**: Keeps `DomNode` strictly at `152 B` by storing heavy tool pointers (`MfCanvas`, `MfNodeGraph`, `MfTextBuffer`, `MfSvgDoc`, `MfXpbdWorld`, `MfParticlePool`, `MfRipplePool`, `MfSignalStore`, `MfBvh2D`) in a compact side table on `MfDom` tagged by `MfDomToolKind` with re-entrancy-safe `MfDomNodeDataDtorFn` cleanup on overwrite, detach (`NULL`), recursive `remove_node`, `clear_children`, `clear`, and `destroy`.
  - **64-Slot Dirty-Only Reactive Signal Bindings (`MF_DOM_MAX_SIGNAL_BINDINGS = 64`)**: `mf_dom_bind_signal_{text,value,checked}` + `mf_dom_sync_signals` track per-signal versions and mark the DOM dirty **only** when a bound value changes, preserving ~4 ns clean-frame short-circuiting.
  - **Web-Parity Selectors, Mutation/Scroll APIs, Programmatic Builders, OKLCH Themes & VoiceOver A11y (`115` Core APIs)**: Full combinator (`A B`, `A > B`), structural (`:first-child`, `:last-child`, `:nth-child(...)`, `:empty`), `:not(...)`, and `[attr]`/`[attr="val"]` matching in CSS cascade and `query_selector*` / `mf_dom_matches` / `mf_dom_closest`, plus `mf_dom_clear_children`, `mf_dom_set_inner_html(_cstr)`, `mf_dom_clone_node`, `mf_dom_scroll_into_view`, `mf_dom_emit`, programmatic layout builders, spring/keyframe animations, `:root` vars & OKLCH seed themes (`--mf-*` + `--mf-tone-50..950`), and `mf_dom_sync_a11y`.
- **Unified DOM Subsystems Facade (`src/dom_tools.zig`, `include/mf_dom_tools.h`)**:
  - Exposes **287 unique `mf_dom_*` APIs** (76 Zig C-ABI exports + 211 zero-overhead C `static inline` facades; **423** combined `mf_dom_*` APIs with `mf_dom.h` and `mf_dom_app.h`, **0** symbol collisions).
  - **Zero-Duplication C-ABI Bridge**: In library builds, `dom_tools.zig` invokes sibling C-ABI symbols without re-emitting duplicate exports, while `zig test` locks all 23 mirrored `extern struct` layouts via compile-time `@sizeOf` / `@offsetOf` assertions.
  - All 9 heap-managed factories (`bvh`, `xpbd`, `particles`, `ripples`, `canvas`, `graph`, `editor`, `svg_doc`, `signal_store`) track allocations symmetrically in `mf_mem_budget` (rolling back on budget exhaustion) and expose ISO-C UB-free `mf_dom_*_dtor` destructors. AppKit (`mf_dom_platform_*`) and CoreAudio (`mf_dom_audio_{init,shutdown}`) wrappers remain `static inline` for zero-link pure-C binaries.
- **Pure-C11 Native macOS DOM Application Runtime (`include/mf_dom_app.h`, `src/mf_dom_app.m`, `examples/dom_app/main.c`)**:
  - Exposes **21 `mf_dom_app_*` APIs** cleanly consumable from `-std=c11`, `-std=c++17`, and Objective-C ARC with zero Objective-C boilerplate: wraps `NSApplication`, `NSWindow`, `MFMetalView`, `MFMetalContext`, and `MFDomHost` with 0% idle sleep, KVO Dark/Light appearance tracking, CoreAudio DSP lifecycle, VoiceOver `MfA11yTree` sync, reactive signal sync, owned GPU image cleanup, chord keymaps, `<mf-chart>`/`<mf-particles>` pure-C bridges, and headless offscreen 2× Retina PNG rendering (`mf_dom_app_render_snapshot`, verified by `test_dom_app` and 2 Retina snapshots from `MetalForgeDomApp --verify-shots`).
- **Pure Zig/C W3C Event Runtime & Cycle/Re-Entrancy Guards**: Ancestor-cycle guards in `appendChild`/`insertBefore`, re-entrancy guards across JS-free C callbacks (`MF_EVT_CLICK`, `INPUT`, `CHANGE`, `FOCUS`, `BLUR`, `KEY_DOWN`, `SCROLL`), scroll chaining, macOS PUA function-key filtering, complex combinator/structural/attribute `querySelectorAll`, and `<!DOCTYPE>` + HTML entity decoding.
- **Standalone or Embedded `MFDomHost` (`include/mf_dom_metal.h`, `src/mf_dom_metal.m`)**: Bridges `MfDom`, `mf_dom_tools.h`, `MFCssRenderer`, and `MFMetalContext` — rendering all 18 `<mf-*>` native GPU/DSP/tool elements with **16-slot `MfScrollPhysics` momentum scroll** (1:1 trackpad + rubber-band edge elasticity, discrete wheel inertia settling to 0% idle), **automatic macOS cursor adaptation** (`activeCursor` / `mf_cursor_set` + restore on leave/reset/dealloc), full `<mf-code-editor>` caret/selection/undo/clipboard/scroll editing, `<mf-canvas>` live attribute sync + pinch-to-zoom (`handleMagnify:at:`) + undo/redo, `<mf-node-graph>` bidirectional port-to-port Bezier wire dragging (`MF_EVT_CHANGE`), ARC-safe Spotlight `<mf-palette>` (`setPaletteItems:count:onExecute:forNodeId:`), Escape & scrim dismissal for `<mf-modal>`/`<mf-drawer>`, lazy DOM-owned auto-creation OR non-owning `attach*` borrows, charts (`setChart*`), O(1) `MFDomVirtualListRowBlock` rows, particles/ripples, toasts, Force Touch pressure, owned-image cleanup, `purgeCaches`, 4-corner projected `mf_dom_box_screen_aabb` ancestor overflow clipping, hardware scissor clipping, and live Dark/Light `@media` syncing (demonstrated across 4 views in MetalForge Studio Tab 9, `examples/companion/studio_webui.h`, and the 100% pure-C11 Pulse app `examples/dom_app/main.c`).
