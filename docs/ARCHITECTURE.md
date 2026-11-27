# MetalForge v6.0.0 Production Architecture

MetalForge splits cleanly into a **platform-agnostic, strictly bounded, zero-per-frame-heap Zig 0.17 core**, a **hand-tuned Darwin Mach-O ARM64 NEON assembly layer**, and a **thin, hardware-accelerated macOS Metal / CoreText / CoreAudio / Accessibility presentation layer** supporting both **declarative Zero-GC HTML + CSS Grid Web UIs** and **immediate-mode native Any-Style UIs** with 128-byte Apple Silicon cache-line efficiency and a verified binary ABI (`60000`).

```mermaid
flowchart TD
    App["macOS App / MetalForge Studio (ObjC / C / Zig · pkg-config)"] --> UI["mf_ui.m (Any-Style OKLCH UI Kit, drawingCanvas:, SVG, Charts/FFT/NodeGraph, CodeEditor, Fast-Tap & Phase Scroll)"]
    App --> DomHost["mf_dom_metal.m (MFDomHost: Standalone or Embedded Sub-Rect HTML+CSS Web UI Host)"]
    DomHost --> CssMetal["mf_css_metal.m (MFCssRenderer: Squircles, Gaussian erf() Shadows, Oklab Gradients, 3D Transforms, CoreText Wrap)"]
    DomHost --> ZigCore["Zig 0.17 Core (src/root.zig · ABI 60000)"]
    CssMetal --> Metal["mf_metal.m (MTKView, 64-Sample Pointer Ring, 9 Pipelines incl. CSS Box/Image/Blur, Image Cache, Dual-Kawase)"]
    UI --> Metal
    UI --> Platform["mf_platform.m (VoiceOver, Clipboard, Haptics, Cursors, Dialogs)"]
    UI --> ZigCore

    ZigCore --> DOM["dom.zig (Zero-GC HTML Parser, Flat SoA DOM Arena, Inline-Block Flow, W3C Event Dispatch, Sub-Rect Layout)"]
    ZigCore --> CSS["css.zig + css_types/grid/text/anim/parser.zig (CSS Cascade, Compound Selectors, Grid L2, Knuth-Plass Wrap, 3D SLERP)"]
    DOM --> CSS
    ZigCore --> OKLCH["oklch.zig (Bjorn Ottosson OKLCH, Halley Gamut Clip, APCA-W3/WCAG 2.1, 11-Step Ramps, Seed Palettes)"]
    ZigCore --> Geom["geom_physics.zig (Shewchuk orient2d, Convex Hull, Iterative RDP, Flat 2D BVH, One-Euro Filter, XPBD Solver)"]
    ZigCore --> SIMD["simd.zig (ARM64 NEON Color, Cull, Signal, 16B ASCII, SoA Cull & Spring Refs)"]
    SIMD --> ASM["arm64_asm.S (5 Pure-Leaf Mach-O ARM64 NEON Kernels: up to 133.8 GB/s)"]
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
    Metal --> Shaders["mf_shaders.metal (7 Visual Pipelines, 16 SDF Modes incl. Mode 15 OKLCH Wheel & Oklab Gradients, .incbin)"]
    Metal --> VecMesh["Single-Draw-Call 2D Vector Mesh Pipeline (mf_vec_vs / mf_vec_fs)"]
    Canvas -. "32B MfCanvasVert == MfVecVertex (Direct 1-Draw-Call Upload)" .-> VecMesh
    Metal --> Atlas["2048x2048 R8 Shelf-Packed Glyph Atlas (1-Draw-Call Instanced Text)"]
    Metal --> CoreText["CoreText BGRA8 O(1) Hash + Intrusive LRU Cache (Arabic/CJK/Emoji Fallback)"]
    Metal --> Kawase["Half/Quarter-Res Dual-Kawase Backdrop Blur (0.00ms When Unused)"]
```

---

## 1. Perceptual OKLCH Color Pipeline — CPU & GPU (`src/oklch.zig` + `src/style.zig` + `src/mf_shaders.metal`)

MetalForge v5.0 elevates perceptual color accuracy across both CPU design-token generation and GPU fragment shaders using Björn Ottosson's Oklab / OKLCH color space with zero heap allocations and strict NaN/Inf/NULL hardening:

```mermaid
flowchart LR
    Seed["Seed Hue/Chroma or sRGB Color"] --> CPU["oklch.zig (LMS Cube-Root <-> Oklab <-> OKLCH)"]
    CPU --> Halley["Halley-Newton Constant-L/H Gamut Clip (81.87 ns/op)"]
    CPU --> Contrast["WCAG 2.1 + APCA-W3 (0.0.98G-4g) Binary-Search Solver"]
    Halley --> Palette["11-Step Tonal Ramp / 15-Token MfOklchPalette"]
    Contrast --> Palette
    Palette --> Style["mf_style_from_oklch_seed + OKLCH Theme Morphing"]
    Style --> GPU["mf_shaders.metal (Oklab Gradients + Mode 15 OKLCH Wheel + IGN Dither)"]
```

- **Exact Björn Ottosson OKLCH ↔ sRGB & Constant-`L`/`H` Halley-Newton Gamut Clipping (`src/oklch.zig`)**:
  - Converts linear sRGB ↔ LMS cone responses (`cbrtf`) ↔ Oklab `(L, a, b)` ↔ cylindrical OKLCH `(L, C, H)` with exact IEC 61966-2-1 gamma transfer functions.
  - Out-of-gamut OKLCH colors are clipped onto the exact sRGB gamut triangle along constant lightness `L` and constant hue angle `H` using Björn Ottosson's analytic sRGB gamut cusp approximation followed by Halley-Newton root refinement (`mf_oklch_gamut_clip`). Unlike naive per-channel RGB clamping, this guarantees **zero hue shifts** while running full gamut-clip + sRGB conversion at **12.21 M ops/s (81.87 ns/op)**.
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

To saturate Apple Silicon's wide out-of-order NEON execution units and 128-byte L2 streaming bandwidth beyond compiler auto-vectorization, `src/arm64_asm.S` provides 5 pure-leaf Mach-O `arm64` assembly kernels linked directly into `libmetalforge_zig.a` and `libmetalforge.a`:

- **Strict Darwin Mach-O AAPCS64 ABI Discipline**:
  - Section `.section __TEXT,__text,regular,pure_instructions`, 16-byte function alignment (`.align 4`), Mach-O leading-underscore exports (`_mf_asm_*`).
  - Pure leaf routines with zero stack frame overhead: touch **only** caller-saved registers (`x0`–`x15`, `v0`–`v7`, `v16`–`v31`), strictly preserving `x18` (Darwin platform register), `x19`–`x28`, and `d8`–`d15`.
  - Every kernel implements full `NULL`/zero-count guards, non-finite input safety, and exact vector + scalar tail handling.
- **Microarchitectural Design & Verified Apple Silicon Speedups (64K elements, ReleaseFast)**:
  1. **`_mf_asm_minmax_f32` — 117.47 GB/s (`2.64x` vs. Zig NEON 44.54 GB/s)**: Seeds 4 min + 4 max NEON accumulators with quiet NaN (`0x7FC00000`) and streams 16 floats/iter (`2 × ldp q`) through IEEE 754-2008 NaN-ignoring `fminnm`/`fmaxnm`, collapsing horizontally with `fminnmv`/`fmaxnmv` and returning `false` if all inputs are NaN.
  2. **`_mf_asm_dot_f32` — 133.84 GB/s (`1.34x` vs. Zig NEON 99.72 GB/s)**: Uses 4 independent FMA accumulators (`v16`–`v19`, `fmla v.4s`) fed by paired `ldp q` loads (16 floats/iter per operand) to completely hide Apple Silicon's multi-cycle FMA latency before reducing via `faddp` + scalar `fmadd` tail.
  3. **`_mf_asm_is_ascii` — 124.42 GB/s (`2.03x` vs. Zig NEON 61.23 GB/s)**: Streams 64 bytes/iter (`ldp q0,q1` + `ldp q2,q3`), bitwise-ORs all 4 vectors into `v0.16b`, and checks the high bit across all 64 bytes with a single `umaxv b0, v0.16b` + `tbnz w9, #7` branch.
  4. **`_mf_asm_cull_rects_aabb`**: Validates finite positive clip dimensions (`fabs`/`fcmp` against `FLT_MAX`), broadcasts clip edges, evaluates 4 SoA rects per iteration with `fadd`/`fcmgt`/`and`, accumulates visible counts via `addv`, and narrows 4× `u32` lanes to 4 packed visibility bytes (`2 × xtn` + single 32-bit `str s6`) when `out_vis != NULL`.
  5. **`_mf_asm_spring_step4_crit`**: Branchless ~12-instruction 4-wide NEON critically-damped analytical spring integration (`fsub`, `fmla`, `fmls`, `fmul`) updating `x4[4]` and `v4[4]` in-place.

---

## 3. 128-Byte Apple Silicon L2 Cache-Line Memory & Lock-Free Concurrency (`src/memory.zig` + `src/concurrent.zig`)

Apple Silicon P-cores and E-cores operate on **128-byte L2 cache lines** (`MF_APPLE_CACHELINE = 128u`), double the traditional x86-64 64-byte line. Placing independent producer/consumer atomics or adjacent pool slots on the same 128-byte line causes cross-core cache-line ping-pong. MetalForge v5.0 aligns all hot allocator and concurrent structures to 128 bytes:

- **Segregated 6-Class Fixed-Arena `MfSmallBlockPool` (`mf_sballoc_*`)**:
  - Eliminates system `malloc`/`free` overhead for small dynamic UI/graph/tooling objects via 6 segregated size classes: **`32, 64, 128, 256, 512, 1024` bytes** (`MF_SB_NUM_CLASSES = 6`).
  - Backed by a single contiguous page-aligned arena per pool with **O(1) intrusive per-class freelists**, **128-byte cache-line slot isolation**, head and tail **guard canaries** (`mf_sballoc_verify`), `0xDE` poison-on-free in `Debug`/`ReleaseSafe`, double-free & foreign-pointer rejection (`rejected_frees`), and exact `live_blocks`, `live_bytes`, `peak_bytes`, `live_class_bytes`, and per-class `class_live[6]` leak telemetry.
- **128B-Aligned `FrameArena`, Canaried `SlabPool` & `StringInterner`**:
  - `MfFrameArena` aligns ping-pong buffers to 128 bytes; `MfSlabPool` pairs 64-bit generational handles (`MfSlabHandle`) with `MFSLABHD`/`MFSLABTL` canaries (**172.91 M pairs/s**, 5.78 ns/pair); `MfStringInterner` provides bounded O(1) FNV-1a deduplication (**90.75 M lookups/s**).
- **Chase-Lev Bounded Lock-Free Work-Stealing Deque (`MfWorkStealingDeque` / `WorkStealingDeque(T, cap_pow2)`)**:
  - Separates `top` and `bottom` atomic indices onto distinct **128-byte cache lines** to eliminate false sharing between the owning worker and remote stealers.
  - Owner pushes and pops **LIFO** at `bottom` (preserving L1/L2 temporal locality); stealers steal **FIFO** from `top` via `cmpxchgStrong` (`seq_cst` ordering on the single-item race between `popBottom` and `steal`).
- **Zero-Alloc O(N) 4-Pass 8-Bit LSD Radix Sort (`mf_radix_sort_u32_pairs`)**:
  - Performs 4 least-significant-byte counting-sort passes over `u32` keys (with optional co-sorted `u32` payloads for Z-ordered GPU draw items, BVH primitives, or particles) using caller-provided scratch buffers and **zero heap allocations**.
  - **Skip-Constant-Byte Optimization**: Computes all 4 byte-histograms in a single initial linear pass; any byte pass where a single bucket holds all `count` keys is skipped automatically — sorting **100,000 random `u32` key/payload pairs in 0.315 ms (317.6 M pairs/s)**.
- **Zero-Alloc NEON Exclusive Prefix Sums (`mf_scan_exclusive_f32` / `mf_scan_exclusive_u32`)**:
  - Computes in-place-safe exclusive prefix sums (`output[i] = sum(input[0..i])`) using 4-wide NEON intra-register Blelloch-style vector shifts plus running carry propagation, returning the total sum.
- **Wait-Free SPSC `MfEventRing`, Vyukov `MfMpscQueue` & `MfJobPool.parallel_for`**:
  - All inter-thread atomic cursors are 128-byte padded (`MpscQueue` 4P/1C at **9.45 M msgs/s**; stack-synchronized `parallel_for` with inline main-thread participation achieves **4.47x speedup**).

---

## 4. Computational Geometry, Flat 2D BVH, One-Euro Filter & XPBD Physics (`src/geom_physics.zig` + `include/mf_geom.h`)

`src/geom_physics.zig` supplies deterministic, strictly bounded, zero-heap geometric and physics kernels tailored for CAD tools, canvas editors, hit testing, and tactile 120Hz UI motion:

- **Exact-Sign 2D Predicates, Hulls, Simplification & Analytic SDFs**:
  - **`mf_geom_orient2d`**: Implements Jonathan Shewchuk's adaptive-precision `f64` orientation predicate (fast IEEE filter falling back to exact error-free Two-Product / Two-Sum floating-point expansions on near-collinear configurations) — guarantees topologically consistent signs even for nearly collinear coordinates.
  - **`mf_geom_point_in_poly`**: Exact non-zero winding-number test inclusive of boundary edges.
  - **`mf_geom_convex_hull`**: Andrew's Monotone Chain $O(N \log N)$ strictly convex CCW hull with zero heap allocations and **in-place aliasing support** (`in_pts == out_hull`).
  - **`mf_geom_simplify_rdp`**: Iterative explicit-stack Ramer-Douglas-Peucker polyline simplification (zero recursion, zero stack-overflow risk, in-place safe) guaranteeing every dropped point lies within $\le \varepsilon$ Euclidean distance of the simplified polyline.
  - **Analytic SDFs**: Exact rounded-box SDF (`mf_sdf_rounded_box`), line-segment SDF (`mf_sdf_segment`), and Inigo Quilez polynomial smooth-minimum blending (`mf_sdf_smin`).
- **Flat Cache-Friendly Zero-Alloc 2D BVH (`MfBvh2D`)**:
  - Fixed capacity (`MF_BVH_MAX_ITEMS = 1024`, `MF_BVH_MAX_NODES = 2048`) laid out in a compact **24-byte preorder `MfBvhNode`** (`min_x, min_y, max_x, max_y, right_or_first, count`):
    - `count > 0` ⇒ leaf covering `items[right_or_first .. right_or_first + count)`.
    - `count == 0` ⇒ internal node where left child is implicitly `this_idx + 1` (linear prefetch friendly) and right child is `right_or_first`.
  - Built in-place with longest-axis median partitioning (**25.85 µs** for 1,000 items); iterative stack-based AABB rect query runs in **59 ns**, and front-to-back slab-ordered raycast (`mf_bvh_raycast`) with early-out pruning on `best_t` runs in **118 ns**.
- **Casiez One-Euro Adaptive Low-Pass Filter (`MfOneEuroFilter`)**:
  - Smooths noisy trackpad/stylus/drag signals by dynamically scaling the low-pass cutoff frequency $f_c = f_{c,\min} + \beta |\dot{\hat{x}}|$ — rock-steady jitter elimination at low velocity with minimal phase lag during rapid pointer flicks.
- **2D XPBD Elastic Physics Solver (`MfXpbdWorld`)**:
  - Bounded Extended Position-Based Dynamics solver (`MF_XPBD_MAX_BODIES = 128`, `MF_XPBD_MAX_CONSTRAINTS = 256`) supporting sub-stepped semi-implicit prediction, physically consistent compliance $\tilde{\alpha} = \text{compliance} / \Delta t_{\text{sub}}^2$ with accumulated Lagrange multipliers (`lambda`), pinning, impulses, and AABB boundary collisions with restitution — solving a 16-link pinned chain × 8 substeps in **1.39 µs/step (721,845 steps/s)**.

---

## 5. Production ABI Contract, Safety Invariants & Fault Telemetry (`include/mf_version.h`, `src/style.zig`, `Makefile`)

Every subsystem enforces strict crash-free and production-packaging guarantees:

1. **Binary ABI & Version Contract (`include/mf_version.h`, `src/memory.zig`)**:
   - Headers define `MF_VERSION_MAJOR = 5`, `MF_VERSION_MINOR = 0`, `MF_VERSION_PATCH = 0`, `MF_VERSION_STRING = "5.0.0"`, and `MF_ABI_VERSION = 50000u`.
   - The compiled archive exports `mf_version_string()` and `mf_abi_version()`; consumers call `mf_abi_is_compatible()` at startup to verify exact header-vs-library ABI parity.
2. **Zero Per-Frame Heap Allocations & Generational Handles**:
   - All GPU vertex/index/instance queues, BVH/XPBD/SVG/LTTB/FFT/NodeGraph working arrays, audio voices/FX/SampleBank pools, style stacks, and widget hash tables use fixed bounded storage or 128B-aligned ping-pong `FrameArena` memory.
   - `MfSlabPool`, `MfSmallBlockPool`, `MfSignalStore`, and `SampleBank` reject stale handles, double frees, and buffer overruns deterministically (guard canaries + `0xDE` poison-on-free in `Debug`/`ReleaseSafe`).
3. **Automatic End-of-Frame Scope Unwinding & Pervasive Guards**:
   - `MFUICtx endFrame` unwinds unclosed `beginScrollArea:` / `beginVirtualList:`, `beginCommandPalette:`, `beginModal:`, `beginDrawer:`, `overlayMode`, and `pushStyle:` scopes (`MF_FAULT_UNBALANCED_SCOPE`).
   - `MFMetalContext` automatically drains unpopped `pushClipRect:` / `pushRoundedClipRect:radius:` entries at frame submission (`MFMetalStats.unbalancedClipPops`).
   - Every C-ABI, ARM64 ASM, and Objective-C entry point guards `NULL` pointers (`MF_FAULT_NULL_GUARD`), out-of-range indices (`MF_FAULT_BOUNDS_GUARD`), and non-finite floats (`MF_FAULT_NAN_GUARD`).
4. **Lock-Free Atomic Safety Auditor & Deterministic Fault Callback Hook**:
   - `mf_safety_get_stats()` snapshots global lock-free `MfSafetyStats` counters (`live_resources`, `peak_resources`, `unbalanced_scopes`, `null_guard_hits`, `bounds_guard_hits`, `nan_guard_hits`, `stale_handle_rejects`, `total_faults`), rendered live by `MFUICtx safetyBadge:`.
   - `mf_safety_set_fault_callback(MfFaultCallback cb, void *user_data)` atomically registers a production telemetry/logging hook invoked synchronously on every `MF_FAULT_*` event (pass `NULL` to unregister).
5. **Production Packaging & Apple Silicon CI**:
   - `make lib` merges `zig-out/lib/libmetalforge_zig.a` (including `arm64_asm.o`) and all compiled Objective-C/Metal objects (`mf_shaders_inc.o`, `mf_audio_mac.o`, `mf_platform.o`, `mf_metal.o`, `mf_ui.o`) via `libtool -static` into `build/libmetalforge.a`.
   - `make install` installs `libmetalforge.a`, all 24 headers (`include/*.h`), and a prefix-expanded `metalforge.pc` (`pkg-config`).
   - `.github/workflows/ci.yml` continuously validates `Debug`, `ReleaseSafe`, and `ReleaseFast` Zig unit tests, all 12 `-Wall -Wextra -Werror` C-ABI suites, ReleaseFast microbenchmarks `[1]`–`[22]`, headless Showcase & Studio GPU snapshots, and an end-to-end `make install` + `pkg-config` consumer compile/run smoke test on `macos-15` Apple Silicon.

---

## 6. Single-Draw-Call 2D Vector Mesh GPU Pipeline (`src/mf_metal.m` + `src/mf_shaders.metal`)

`MFMetalContext` runs **7 visual Metal render pipelines** (`_sdfPipe`, `_backdropPipe`, `_vecPipe`, `_atlasTextPipe`, `_quadPipe`, `_linePipe`, `_particlePipe`, plus 3 full-screen Dual-Kawase/blit helper pipelines):

- **32-Byte Aligned `MfVecVertex` Format**: `{ simd_float2 pos; float edgeAA; float _pad; simd_float4 color; }` in logical points (top-left origin), straight RGBA color, and analytical edge coverage `edgeAA` (`0.0` outer feather, `1.0` solid interior).
- **Fixed Triple-Buffered Shared GPU Queues**: Base layer (`MF_MAX_VEC_VERTS = 32,768`, `MF_MAX_VEC_INDICES = 65,536`) and overlay layer (`MF_MAX_OV_VEC_VERTS = 8,192`, `MF_MAX_OV_VEC_INDICES = 16,384`) uploaded into 256-byte-aligned triple-buffered `MTLStorageModeShared` buffers.
- **Analytical Edge AA & Rounded SDF Clipping (`mf_vec_vs` / `mf_vec_fs`)**: Evaluates `mf_rounded_clip_alpha` in screen space with zero stencil attachments, applies smooth Hermite coverage `cov = aa * aa * (3.0 - 2.0 * aa)`, coalesces contiguous identical clip batches via `mf_vec_batch_append`, and reports live telemetry in `MFMetalStats.vecVertices`, `vecTriangles`, and `vecDrawCalls`.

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

- **Bounded Storage & 9 Tools**: Fixed capacities (`8` layers, `1,024` strokes, `65,536` points, `256` grouped undo ops, `4,096` live active points), exponential coordinate stabilization, Force Touch pressure with automatic velocity-pressure fallback for mice, and **guaranteed single-click dot stamping** across all tools.
- **4-Wide NEON SoA AABB Culling → Direct 32-Byte GPU Upload**: Compile-time verified `@sizeOf(CanvasVert) == 32` matching `MfVecVertex` byte-for-byte — tessellating 500 strokes (29,572 verts, 38,658 tris, 120 culled) in **0.103 ms/frame (9,750 fps)** in a single `drawTriangles:` call, plus zero-alloc `<svg>` export (`mf_canvas_export_svg`).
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

- **SVG Vector Engine (`src/svg.zig`)**: Full path `d` parser (`M/L/H/V/C/S/Q/T/A/Z`) with adaptive Bezier/arc flattening, bounded XML `<svg>` document loader (`MF_SVG_MAX_SHAPES = 64`), CW/CCW concave ear-clipping triangulator (`mf_svg_triangulate`), analytical AA stroke tessellator (miter/bevel/round joins, butt/round/square caps), and 32 built-in 24×24 vector icons (**0.82 µs/icon**, 1,219,067 icons/s).
- **Data Visualization & 1024-pt Real FFT (`src/charts.zig`)**: $O(N)$ LTTB downsampling (**1.17 ms** for 1,000,000 → 1,000 points, 852.0 M pts/s), Wilkinson/Heckbert nice axis ticks, OHLC candlesticks, vector donut charts, and stack-only in-place Radix-2 Real FFT (`64..1024` + Hann window, **6.03 µs/FFT**).
- **Bounded Interactive DAG Node-Graph (`MfNodeGraph`)**: Fixed arrays (`128` nodes, `256` typed ports, `256` edges) with zero-alloc DFS cycle rejection, strict/wildcard port typing, Kahn topological sort, and smooth cubic Bezier wires.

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

- **Zero-Alloc WAV Codec & 4-Point Hermite Cubic Resampler**: Decodes 8/16/24/32-bit PCM & 32-bit IEEE float WAV (mono/stereo) directly into planar 48kHz buffers, plus `mf_audio_generate_demo_wav`.
- **Leak-Proof Generational `SampleBank` & `seq_cst` Dekker RT Reclamation Guard**: Fixed 16s @ 48kHz static planar pool across 32 generational slots (`MfSampleHandle`). Lock-free `seq_cst` reader counting (`g_sample_readers[slot]`) paired with `g_sample_live_gen[slot]` invalidation guarantees wait-free RT reads, zero use-after-free, and zero RT mutex blocking.
- **Full Studio Chain**: 32 polyphonic voices + 4 Karplus-Strong plucks + 2-Op FM + 3-Osc detuned supersaw pad + 4-bus mixer + zero-cost-bypass EQ/Delay/Freeverb/Compressor + 32,768-frame SPSC PCM streaming ring (**33.98 µs / 256-frame block = 157x real-time @ 48kHz**).

---

## 10. Hybrid Glyph Atlas, Dual-Kawase Blur, 16 SDF Modes, Flexbox, Code Editor & Reactive DAG

- **Hybrid 2048×2048 R8 Glyph Atlas + CoreText BGRA8 Text (`src/mf_metal.m`)**: `mf_simd_is_ascii` / `mf_utf8_analyze` route ASCII/BMP glyphs (up to 72pt) to a 2048×2048 shelf-packed `R8Unorm` instanced atlas (16,384 base + 4,096 overlay glyphs, quarter-pixel subpixel X), while Arabic Harakat/Tashkeel, Hebrew RTL, CJK, and Color Emoji+ZWJ route to an O(1) 384-slot CoreText LRU cache.
- **16 GPU SDF Material Modes (`0..15`) & Dual-Kawase Backdrop Blur**: Embedded zero-copy into `__TEXT,__const` via `src/mf_shaders_inc.S` (`.incbin`). Modes `0..15` include perceptual Oklab gradients (Modes 1, 2, 10), half-res 5-pass Dual-Kawase backdrop blur (Mode 13, 0.00ms when unused), analytical sine-wave diagnostic squiggles (Mode 14), and the analytical OKLCH perceptual color wheel (Mode 15) — all unified under a 16-level hardware scissor + rounded SDF clip stack (`MF_MAX_CLIP_STACK = 16`, `MF_MAX_CLIP_BATCHES = 512`) and triple-buffered `MTLStorageModeShared` buffers (`MF_MAX_INFLIGHT = 3`) with 0.0% idle sleep.
- **Universal Any-Style Design Tokens (`src/style.zig`)**: 6 distinct presets (`MF_STYLE_LIQUID_GLASS`, `MF_STYLE_NEOBRUTALIST`, `MF_STYLE_CYBERPUNK_HUD`, `MF_STYLE_SWISS_MINIMAL`, `MF_STYLE_TACTILE_HARDWARE`, `MF_STYLE_HIGH_CONTRAST_AAA`), OKLCH seed re-skinning (`mf_style_from_oklch_seed`), perceptual OKLCH theme morphing (`mf_style_lerp`), and 16-level scoped `MfStyleStack`.
- **2-Pass CSS Flexbox, Gap-Buffer Code Editor & Reactive Signal DAG**: Zero-alloc 2,048-node `MfFlexTree` (**23.11 µs** for 1,021 nodes), 4 MiB Gap Buffer (**40.65 ns/edit**) + 5-language zero-alloc syntax highlighter (**42.58 M tokens/s**), 256-slot topological `MfSignalStore` (**50.1 ns/flush**) with `wake_cb` → `[MFMetalContext wake]` 0% idle auto-wake, and 256-binding hierarchical chord `MfKeymap` (**18.7 ns/dispatch**).
- **Fixed GPU & UI Queues**: `MFMetalContext` owns fixed capacities (`MF_MAX_SDF = 2048`, `MF_MAX_OV_SDF = 512`, `MF_MAX_LINES = 1024`, `MF_MAX_OV_LINES = 256`, `MF_MAX_QUADS = 1024`, `MF_MAX_OV_QUADS = 512`, `MF_MAX_PART_GPU = 512`, `MF_MAX_VEC_VERTS = 32768`, `MF_MAX_VEC_INDICES = 65536`, `MF_MAX_OV_VEC_VERTS = 8192`, `MF_MAX_OV_VEC_INDICES = 16384`, `MF_MAX_ATLAS_GLYPHS = 16384`, `MF_MAX_OV_ATLAS_GLYPHS = 4096`, `MF_MAX_CLIP_BATCHES = 512`, `MF_MAX_POINTER_SAMPLES = 64`); `MFUICtx` owns a 512-slot FNV-1a widget table (`MF_UI_WIDGET_HASH_SIZE = 1024`), 32 scroll states, 4 toasts, 256 a11y nodes, a 16-level `MfStyleStack`, a 64-sample `MfPointerSample` ring, reusable SVG/chart/canvas scratch buffers, and an embedded 2,048-node `MfFlexTree`.

---

## 11. General CSS Styling, Cascade, Grid Level 2, Knuth-Plass Typography & 3D GPU Pipeline (`src/css*.zig`, `src/mf_css_metal.m`, `src/mf_shaders.metal`)

MetalForge v6.0 adds a complete, browser-grade CSS engine built purely in Zig + Metal with zero garbage collection:

```mermaid
flowchart LR
    CSS["CSS Stylesheet + Inline CSS"] --> Parser["css_parser.zig (Compound Selectors, :root var(), @media, @keyframes)"]
    Parser --> Cascade["css_anim.zig (Specificity Cascade + Spring/Bezier Animator + 3D Mat4 SLERP)"]
    Cascade --> Grid["css_grid.zig (CSS Grid L2: minmax, repeat, auto-fit, fr water-fill, sticky/abs/fixed, Stacking Contexts)"]
    Grid --> Text["css_text.zig (Knuth-Plass DP Wrapping + UTF-8 Grapheme Mid-Word Break + Justify/Ellipsis)"]
    Grid --> GPU["mf_css_metal.m + mf_shaders.metal (Squircles, erf() Shadows, Oklab Gradients, 4x4 Filter, Dual-Kawase Blur, Image Cache)"]
```

- **CSS Grid Level 2 (`src/css_grid.zig`)**: Iterative `fr` water-filling, `minmax(min, max)`, `repeat(N | auto-fill | auto-fit, ...)`, explicit line placement + `span`, `dense` auto-placement, `aspect-ratio`, `align`/`justify` self/items/content, and Retina physical-pixel snapping (**512 nodes in ~180 µs/frame**).
- **Positioning, Stacking Contexts & 3D Projective Math (`src/css_types.zig`, `src/css_grid.zig`)**: Full `static`/`relative`/`absolute`/`fixed`/`sticky` layout with CSS containing-block resolution, W3C stacking-context paint ordering, Thomas / Graphics Gems II 4×4 matrix decomposition + quaternion SLERP (**0.11 µs/op**), and exact inverse projective hit-testing.
- **Knuth-Plass Dynamic Programming Line Breaker & 3-Tier Typography Cache (`src/css_text.zig`, `src/mf_css_metal.m`)**: Optimal multi-line paragraph balancing with automatic word & UTF-8 grapheme-cluster mid-word breaking (`overflow-wrap: break-word`), `text-align: justify`, `text-overflow: ellipsis`, `-webkit-line-clamp`, and analytical wavy/dashed/dotted/double underlines positioned cleanly below glyph descenders. `MFCssRenderer` eliminates per-frame CoreText overhead via:
  1. **64-Slot 4-Way Font & Precomputed 128-Entry ASCII Advance LUT (`_fontCache`)**: Measures printable ASCII (`0x20..0x7E`) in ~10 ns via a pure-C loop with zero ObjC/CoreText allocations (non-ASCII Arabic/CJK/Emoji falls back to CoreText using the cached `NSFont`).
  2. **2-Tier 512-Slot O(1) Node Measurement Cache (`_minmaxCache` + `_wrapCache`)**: Separately caches intrinsic `(min_w, max_w)` and width-dependent wrapped height so unchanged text nodes and live slider resizes skip redundant Knuth-Plass passes.
  3. **512-Slot 4-Way Set-Associative Paragraph Texture Cache (`_textCache`) + Persistent Scratch Buffer + Early Ancestor-Clip Culling**: O(1) texture hits with zero `calloc`/`free` churn on misses, skipping nodes scrolled outside their `<scroll>` viewport before baking or Metal submission.
- **Ordered Metal CSS Pipeline (`src/mf_css_metal.m`, `src/mf_metal.m`, `src/mf_shaders.metal`)**: Renders independent 4-corner SDFs + Apple G2 superellipse squircles (`corner-squircle`), Evan Wallace analytical Gaussian `erf()` outer & inset shadows, multi-stop (≤8) linear/radial/conic Oklab & sRGB gradients with IGN micro-dithering, per-side styled borders/outlines, `clip-path`, 4×4 GPU CSS `filter` color matrices, GPU Image Texture Cache (`createImageFromRGBA8/CGImage/NSImage`, `loadImageFromFile:`), and Dual-Kawase `backdrop-filter: blur()`. Overlay CSS commands (`_ovCssCmds`) encode prior to host `_ovSdf`/`_ovGlyphs`/`_ovQuads` so host Drawer/Modal/Palette overlays always composite cleanly on top of embedded DOM glass layers.

---

## 12. Zero-GC Declarative HTML/CSS DOM & Embedded `MFDomHost` (`src/dom.zig`, `src/mf_dom_metal.m`)

- **Flat SoA Zero-GC DOM, Dirty-State Short-Circuit & Smart `:hover` Filtering (`src/dom.zig`)**: Stores up to `MF_DOM_MAX_NODES` (`1,024`) nodes in fixed struct-of-arrays tables with built-in UA stylesheet defaults, compound selector matching (`.nav-tab.active`, `button.cta:hover`, `#hero.dark`), inline-block row flow reflow, and automatic container height expansion. `updateAndLayoutInRect()` tracks dirty state, active animations, and layout/env parameters to short-circuit clean frames in **~5 ns (0.005 µs)** while full dirty CoreText + CSS Grid solves complete in **~119.5 µs**. `dispatchMouseMove()` checks whether the old or new hovered node (or an ancestor) matches a `:hover` stylesheet rule or pointer listener before dirtying/waking the renderer, eliminating spurious rebuilds when moving over static content.
- **Pure Zig/C W3C Event Runtime**: Capture/target/bubble dispatch (`MF_EVT_CLICK`, `INPUT`, `CHANGE`, `FOCUS`, `BLUR`, `KEYDOWN`, `SCROLL`, `stop_propagation`), native interactive state machines for `<button>`, `<input>`, `<textarea>`, `<checkbox>`, `<switch>`, `<slider>`, `<progress>`, and `<scroll>`, plus `mf_dom_update_and_layout_in_rect(dom, origin_x, origin_y, w, h, dt)` for accurate sub-rectangle embedding.
- **Standalone or Embedded `MFDomHost` (`src/mf_dom_metal.m`)**: Bridges `MfDom` to `MFCssRenderer` and `MFMetalContext` with automatic `<img src="...">` resolution, hardware scissor clipping, live Dark/Light `@media (prefers-color-scheme)` syncing, exact `lastLayoutUs` telemetry, and bounded pointer/scroll/keyboard forwarders (demonstrated live across 3 views in MetalForge Studio Tab 9, `examples/companion/studio_webui.h`).
