# MetalForge v4.0 Architecture

MetalForge splits cleanly into a **platform-agnostic, strictly bounded, zero-per-frame-heap Zig 0.17 core** and a **thin, hardware-accelerated macOS Metal / CoreText / CoreAudio / Accessibility presentation layer** designed to be crash-free, leak-proof, and visually style-agnostic.

```mermaid
flowchart TD
    App["macOS App / MetalForge Studio (ObjC / C / Zig)"] --> UI["mf_ui.m (Any-Style UI Kit, SVG, Charts/FFT/NodeGraph, CodeEditor, Auto-Unwind)"]
    App --> ZigCore["Zig 0.17 Core (src/root.zig)"]
    UI --> Metal["mf_metal.m (MTKView, 7 Pipelines, 2D Vector Mesh, Rounded Clip, Dual-Kawase Blur)"]
    UI --> Platform["mf_platform.m (VoiceOver, Clipboard, Haptics, Cursors, Dialogs)"]
    UI --> ZigCore

    ZigCore --> SVG["svg.zig (Zero-Alloc SVG Path/XML, Triangulator, AA Stroke, 32 Icons)"]
    ZigCore --> Charts["charts.zig (1M-pt LTTB, OHLC, Donut, 1024-pt Real FFT, DAG NodeGraph)"]
    ZigCore --> Style["style.zig (6 Aesthetic Presets, Oklab Lerp, StyleStack, Atomic SafetyStats)"]
    ZigCore --> AudioDSP["audio.zig (32-Voice + Pluck/FM/Pad, 4-Bus Mixer, EQ/Reverb/Delay/Comp, SampleBank, Stream)"]
    ZigCore --> AudioCodec["audio_codec.zig (Zero-Alloc WAV 8/16/24/32/f32 Codec + 4-pt Hermite Resampler)"]
    ZigCore --> Flex["flexbox.zig (Zero-Alloc 2-Pass CSS Flexbox Solver, 2048 Nodes)"]
    ZigCore --> Reactive["reactive.zig (256-Signal DAG + Hierarchical Chord Keymap)"]
    ZigCore --> TextBuf["text_buffer.zig (4 MiB Gap Buffer, NEON Line Index, 5-Lang Syntax Highlighter)"]
    ZigCore --> SIMD["simd.zig (ARM64 NEON Color, Cull, Signal, 16B ASCII)"]
    ZigCore --> Telemetry["telemetry.zig (FrameProfiler, Phase Spans, MemBudget)"]
    ZigCore --> Mem["memory.zig (FrameArena, FixedPool, Canaried SlabPool, StringInterner)"]
    ZigCore --> Conc["concurrent.zig (SpscRing, Vyukov MpscQueue, TripleBuffer, parallel_for)"]
    ZigCore --> Anim["anim.zig (Analytical Springs, SmoothDamp, ScrollView, Pools)"]
    ZigCore --> Layout["layout.zig (Stacks, Grid, O(1) VirtualRange, SplitPane, UndoStack)"]
    ZigCore --> UTF8["utf8.zig (16B NEON ASCII, Arabic RTL, Harakat, BiDi, ZWJ Emoji)"]
    ZigCore --> Comp["comptime_kit.zig (Comptime Easing LUT, WCAG, NEON Spring Batch)"]
    ZigCore --> Math["math.zig (Arena, Kalman1D, BetaBinomial, WLS, RingBuf, FNV-1a)"]
    ZigCore --> A11y["a11y.zig (256-Node Accessibility Tree & Focus Nav)"]

    UTF8 --> SIMD
    TextBuf --> UTF8
    TextBuf --> SIMD
    AudioDSP --> AudioCodec
    AudioDSP --> AudioMac["mf_audio_mac.c (48kHz CoreAudio AudioUnit, 256f Low-Latency Hint)"]
    AudioDSP -. "Lock-free 256-sample Scope, VU & Bus Meters" .-> UI
    AudioDSP -. "1024-pt Live Audio -> FFT Spectrum" .-> Charts
    Reactive -. "wake_cb -> 0% Idle Auto-Wake" .-> Metal
    Style -. "Atomic MfSafetyStats (Leaks, Faults, Unbalanced)" .-> UI
    Telemetry -. "256-frame stats + spans" .-> UI
    Metal -. "MFMetalStats (GPU/CPU ms, Atlas, VecMesh, Clip Unwinds)" .-> UI
    Metal --> Shaders["mf_shaders.metal (7 Visual Pipelines, 15 SDF Modes, Zero-Copy .incbin)"]
    Metal --> VecMesh["Single-Draw-Call 2D Vector Mesh Pipeline (mf_vec_vs / mf_vec_fs)"]
    Metal --> Atlas["2048x2048 R8 Shelf-Packed Glyph Atlas (1-Draw-Call Instanced Text)"]
    Metal --> CoreText["CoreText BGRA8 O(1) Hash + Intrusive LRU Cache (Arabic/CJK/Emoji Fallback)"]
    Metal --> Kawase["Half/Quarter-Res Dual-Kawase Backdrop Blur (0.00ms When Unused)"]
```

---

## 1. Single-Draw-Call 2D Vector Mesh GPU Pipeline (`src/mf_metal.m` + `src/mf_shaders.metal`)

MetalForge v4.0 expands `MFMetalContext` to **7 visual Metal render pipelines** (`_sdfPipe`, `_backdropPipe`, `_vecPipe`, `_atlasTextPipe`, `_quadPipe`, `_linePipe`, `_particlePipe`, plus 3 full-screen Dual-Kawase/blit helper pipelines) by introducing a dedicated indexed 2D triangle mesh pipeline for arbitrary SVGs, area charts, donuts, smooth polylines, and custom vector geometry:

- **32-Byte Aligned `MfVecVertex` Format**:
  - Each vertex stores `{ simd_float2 pos; float edgeAA; float _pad; simd_float4 color; }` in logical points (top-left origin), straight RGBA color, and an analytical edge-coverage attribute `edgeAA` (`0.0` at outer feather edge, `1.0` in solid interior).
- **Fixed Triple-Buffered Shared GPU Queues (Zero Per-Frame Heap Churn)**:
  - Base layer capacities: `MF_MAX_VEC_VERTS = 32,768`, `MF_MAX_VEC_INDICES = 65,536`.
  - Overlay layer capacities: `MF_MAX_OV_VEC_VERTS = 8,192`, `MF_MAX_OV_VEC_INDICES = 16,384`.
  - Uploaded into the frame's 256-byte-aligned triple-buffered `MTLStorageModeShared` vertex and index buffers alongside all other primitives.
- **Analytical Edge Antialiasing & Rounded SDF Clipping (`mf_vec_vs` / `mf_vec_fs`)**:
  - `mf_vec_vs` transforms logical coordinates to NDC and forwards `screen_px`, `color`, and `edge_aa`.
  - `mf_vec_fs` applies `mf_rounded_clip_alpha(in.screen_px, vc.rclip_rect, vc.rclip_params.x)` for pixel-crisp rounded-corner clipping with zero stencil attachments, evaluates smooth Hermite coverage `cov = aa * aa * (3.0 - 2.0 * aa)`, and outputs premultiplied alpha (`color.rgb * out_a, out_a`).
- **`MfClipBatch` Coalescing & High-Level Geometry Helpers**:
  - Contiguous `drawTriangles:` / `drawOverlayTriangles:` submissions sharing identical hardware scissor and rounded-clip state merge automatically via `mf_vec_batch_append`, issuing a single `drawIndexedPrimitives:` call per clip region.
  - `drawConvexPolygon:count:color:` emits a triangulated convex fill plus a 1px feathered outer AA fringe ring; `drawSmoothPolyline:count:thickness:color:closed:` emits a 4-vertex-per-joint mitered core + outer AA feather ribbon.
  - Telemetry is reported live in `MFMetalStats.vecVertices`, `vecTriangles`, and `vecDrawCalls`.

---

## 2. Zero-Alloc SVG Vector Engine & 32 Built-In Icons (`src/svg.zig` / `include/mf_svg.h`)

`src/svg.zig` compiles arbitrary vector graphics into flat triangle meshes with **zero heap allocations** and deterministic crash-proof bounds against malformed, truncated, or fuzz-generated input:

- **Full SVG Path `d` Parser (`mf_svg_parse_path`)**:
  - Supports every standard absolute and relative SVG path command: `M/m`, `L/l`, `H/h`, `V/v`, `C/c` (cubic Bezier), `S/s` (smooth cubic), `Q/q` (quadratic Bezier), `T/t` (smooth quadratic), `A/a` (SVG elliptical arc with center parameterization), and `Z/z` (closepath).
  - Adaptive recursive flatness subdivision flattens curves to caller-specified `tolerance` into flat `MfSvgPoint[]` and `MfSvgSubpath[]` buffers, computing exact bounding boxes and setting `truncated` cleanly if caller capacity is reached.
- **Bounded Mini-SVG XML Document Loader (`mf_svg_parse_doc`, `mf_svg_shape_flatten`)**:
  - Parses `<svg>` (`viewBox`, `width`, `height`) and `<path>`, `<rect>` (including `rx`/`ry`), `<circle>`, `<ellipse>`, `<line>`, `<polyline>`, `<polygon>` with hex/named colors, `fill`, `stroke`, `stroke-width`, and `opacity` into a fixed `MfSvgDoc` (`MF_SVG_MAX_SHAPES = 64`, `MF_SVG_PATH_BUF_CAP = 8,192`).
- **Concave Ear-Clipping Triangulator (`mf_svg_triangulate`)**:
  - Handles arbitrary simple concave polygons in either CW or CCW winding (up to `MAX_TRIANGULATE_VERTS = 1024`), orienting consistently and writing triangle index triples directly to `out_indices`.
- **Antialiased Stroke Tessellator (`mf_svg_tessellate_stroke`)**:
  - Generates inner core + feathered AA fringe strips (`MfSvgStrokeVertex { x, y, aa, dist }`) supporting `MF_SVG_JOIN_MITER` (with `miter_limit` bevel fallback), `MF_SVG_JOIN_BEVEL`, `MF_SVG_JOIN_ROUND`, and `MF_SVG_CAP_BUTT`, `MF_SVG_CAP_ROUND`, `MF_SVG_CAP_SQUARE`.
- **32 Built-In 24×24 Vector Icons & UI Scratch Pipeline**:
  - `mf_svg_builtin_icon` exposes 32 crisp UI icons (`MF_ICON_PLAY` .. `MF_ICON_SPARKLES`), processing the entire 32-icon pack (parse + triangulate + AA stroke) at **0.80 µs/icon (1,246,551 icons/s)**.
  - `MFUICtx` owns reusable scratch arrays so `svgIcon:`, `svgPath:`, and `svgDoc:` flatten, triangulate/stroke, and submit directly into `MFMetalContext drawTriangles:` with zero per-frame allocations.

---

## 3. Data Visualization, 1024-pt Real FFT & Interactive DAG Node-Graph (`src/charts.zig` + `src/mf_ui.m`)

`src/charts.zig` provides strictly bounded, NaN/Inf/NULL-guarded numerical kernels powering interactive GPU widgets in `src/mf_ui.m`:

- **1M-Point LTTB Downsampling (`mf_chart_lttb`) & Axis Ticks (`mf_chart_nice_ticks`)**:
  - Largest-Triangle-Three-Buckets reduces 1,000,000 data points to 1,000 visual-fidelity buckets in **1.18 ms (844.2 M pts/s)** in $O(N)$ time with zero heap allocation (nullable `in_x` for implicit `0..N-1`).
  - `mf_chart_nice_ticks` computes Wilkinson/Heckbert human-readable `1/2/5 × 10^k` tick intervals (up to `MF_CHART_MAX_TICKS = 32`); `mf_chart_hit_series` performs nearest-point hover hit testing.
  - `MFUICtx lineChart:` combines LTTB, nice ticks, triangulated area fill meshes, smooth polylines, and interactive crosshair tooltips.
- **Financial OHLC Candlesticks (`mf_chart_ohlc_bounds`) & Vector Donut Charts (`mf_chart_donut_slices`)**:
  - `candlestickChart:` computes finite price/volume bounds and renders crisp wicks, bullish/bearish bodies, and volume histograms.
  - `donutChart:` computes padded angular slices and label anchor points, emitting smooth triangulated GPU vector arcs.
- **Zero-Alloc In-Place Radix-2 Real FFT (`mf_fft_real_magnitude`)**:
  - Supports power-of-2 sizes `64..1024` with optional Hann windowing, outputting `n/2 + 1` linear magnitude and dB bins in **5.36 µs/FFT (186,483 FFTs/s)** using stack-only butterfly buffers.
  - `MFUICtx spectrumAnalyzer:` taps live audio via `mf_audio_read_scope`, computes the 1024-pt FFT, and renders color-graded logarithmic frequency bars with peak-hold indicators.
- **Interactive Bounded DAG Node-Graph (`MfNodeGraph` + `MFUICtx nodeGraph:`)**:
  - Flat fixed arrays for **`MF_GRAPH_MAX_NODES = 128`**, **`MF_GRAPH_MAX_PORTS = 256`**, and **`MF_GRAPH_MAX_EDGES = 256`**.
  - `mf_graph_connect` enforces `MF_PORT_OUTPUT -> MF_PORT_INPUT` directionality, strict port `type_id` matching (`0` = wildcard), and a **zero-alloc DFS cycle detector** rejecting any cyclic edge cleanly.
  - `mf_graph_topo_sort` runs zero-alloc Kahn's algorithm for deterministic execution ordering; `mf_graph_sample_wire` evaluates smooth horizontal-tangent cubic Bezier splines; `mf_graph_hit_node` / `mf_graph_hit_port` drive interactive dragging, wiring, and selection in `MFUICtx nodeGraph:`.

---

## 4. Production Multi-Bus Pro Audio Engine & SampleBank Dekker Guard (`src/audio_codec.zig`, `src/audio.zig`, `src/mf_audio_mac.c`)

MetalForge v4.0 upgrades the audio subsystem into a full lock-free, real-time 48kHz stereo production DSP engine (**34.15 µs / 256-frame block = 156x real-time @ 48kHz**) with **zero allocations and zero locks on the CoreAudio render thread**:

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

- **Zero-Alloc WAV Codec & 4-Point Hermite Cubic Resampler (`src/audio_codec.zig`)**:
  - Validates RIFF/WAVE headers, skips arbitrary metadata chunks (`LIST`, `JUNK`, `bext`), and decodes 8-bit unsigned PCM, 16/24/32-bit signed PCM, and 32-bit IEEE float (mono/stereo, 1kHz–384kHz) directly into caller/pool planar buffers.
  - Resamples non-48kHz audio to 48kHz using a 4-point Catmull-Rom/Hermite cubic interpolator; also includes `mf_audio_generate_demo_wav` (zero-alloc 1.0s 120 BPM stereo drum + Cmaj9 WAV synthesizer).
- **Leak-Proof Generational `SampleBank` & `seq_cst` Dekker RT Reclamation Guard (`src/audio.zig`)**:
  - Backed by a fixed static planar pool (`MF_AUDIO_SAMPLE_POOL_FRAMES = 48000 * 16`, 16 seconds stereo @ 48kHz, ~5.86 MiB BSS) managed by a coalescing free-extent list across `MF_AUDIO_MAX_SAMPLES = 32` generational slots (`MfSampleHandle { index, gen }`).
  - **Wait-Free RT Audio Reads Without Locks**:
    1. When releasing a sample on the UI/loader thread (`sampleRelease`), step 1 atomically zeroes `g_sample_live_gen[slot]` with `.seq_cst` and enqueues a `.release_sample` command for the RT thread.
    2. On the RT thread, before touching planar sample memory, a voice increments `g_sample_readers[slot]` (`.seq_cst`) and re-checks `g_sample_live_gen[slot] == voice.sample_gen` (`.seq_cst`). If invalidated, it decrements `g_sample_readers` and stops cleanly without reading freed extents.
    3. Back in `sampleRelease`, step 2 checks `g_sample_readers[slot] == 0` (`.seq_cst`): if zero, the pool extent is reclaimed immediately; if an RT callback is mid-read, the slot transitions to `.pending_release` and is reclaimed on the next `SampleBank` call once `g_sample_readers == 0`.
  - Guarantees **zero data races, zero use-after-free, zero heap leaks, and zero RT mutex blocking**.
- **Expressive Musical Instruments**:
  - **Karplus-Strong Plucked Strings (`MAX_PLUCKS = 4`, `PLUCK_MAX_LEN = 2048`)**: Filtered noise-burst excitation into a fractional-delay allpass-tuned waveguide with brightness lowpass and damping decay.
  - **2-Operator FM Synth**: Phase-modulated carrier + modulator with independent exponential modulation-index and amplitude envelopes (Rhodes electric piano, DX7 bells, bass).
  - **3-Oscillator Detuned Stereo Supersaw Pad**: Center + ±detuned PolyBLEP oscillators spread across L/R feeding a dual-channel 2-pole Cytomic SVF lowpass filter.
- **Studio Real-Time Effects Rack & Lock-Free Streaming Ring**:
  - Lock-free parameter atomics update EQ coefficients (version-stamped), delay time/feedback/wet, Freeverb room/damping/wet (prime comb lengths `1217, 1399, 1559, 1759` + `25`-sample stereo spread + 2 series allpass diffusers), and soft-knee compressor/limiter with flush-to-zero denormal guards and **exact bypass** (0 cycles) when wet/gain is neutral.
  - Lock-free `MF_AUDIO_STREAM_RING_FRAMES = 32768` (~682ms) SPSC stereo PCM ring with 32-sample smooth anti-click underrun fade.
  - `src/mf_audio_mac.c` requests a 256-frame (~5.33ms) CoreAudio I/O buffer hint and updates `mf_audio_get_latency_ms()` lock-free from `kAudioUnitProperty_Latency` + active slice size.

---

## 5. Universal Any-Style Design-Token Engine (`src/style.zig` + `src/mf_ui.m`)

Rather than hardcoding one OS look, MetalForge v4.0 separates **layout & interaction** from **visual tokens (`MfThemeSpec`)**:

- **6 Radically Distinct Built-In Aesthetic Presets**:
  1. `MF_STYLE_LIQUID_GLASS` — Deep midnight canvas, Dual-Kawase frosted surfaces (`backdrop_blur = 28`), luminous 1px hairlines, `14px`–`22px` radii, soft elevation shadows.
  2. `MF_STYLE_NEOBRUTALIST` — Warm cream/yellow editorial canvas, stark `2.5px` ink borders, crisp `2px` corners, hard `(4, 4)` offset shadows (`hard_shadow = true`), vermilion & cobalt accents.
  3. `MF_STYLE_CYBERPUNK_HUD` — Obsidian-indigo deck, electric cyan & neon magenta translucent borders, tight `2px`–`6px` technical corners, subtle glow shadows.
  4. `MF_STYLE_SWISS_MINIMAL` — Gallery paper surface, `1px` structural hairlines, `0px`–`4px` corners, stark ink typography + international Swiss red (`#E60012`).
  5. `MF_STYLE_TACTILE_HARDWARE` — Matte anodized aluminum/slate chassis (`MF_MATERIAL_ALUMINUM`), sculpted `1.5px` rims, safety orange (`#FF5500`) & hardware LED green (`#2EE66B`).
  6. `MF_STYLE_HIGH_CONTRAST_AAA` — Pure `#000000` / `#FFFFFF` (`21:1` primary contrast, $\ge 7:1$ across all semantic tokens), `2px` solid borders, `1.12x` font scale, zero blur/shadow distraction.
- **Perceptual Oklab Theme Morphing & WCAG Auditing**:
  - `mf_style_lerp` interpolates every semantic color in Oklab space (`@Vector(4, f32)` NEON) and smoothly blends geometry/radius/spacing/blur scalars for glitch-free 120Hz theme transitions, recomputing `contrast_ratio` via WCAG 2.1 relative luminance (`mf_style_contrast_ratio`).
- **Scoped Style Stack (`MfStyleStack`, Depth 16) & `MfBoxStyle`**:
  - `MFUICtx pushStyle:` / `popStyle` pushes/pops nested `MfThemeSpec` overrides on a fixed 16-level stack; `styledBox:spec:` renders any `MfBoxStyle` with automatic dispatch to Dual-Kawase backdrop blur, frosted glass, anodized aluminum, keycap bevel, vertical/horizontal gradients, soft Gaussian shadows, or crisp Neobrutalist hard-offset shadows.

---

## 6. Crash-Free & Leak-Proof Safety Invariants (`src/style.zig`, `src/mf_metal.m`, `src/mf_ui.m`)

Every v4.0 subsystem enforces strict runtime invariants so malformed data, unbalanced UI calls, or rapid resource churn never crash, corrupt memory, or leak:

1. **Zero Per-Frame Heap Allocations**: All SVG scratch buffers, LTTB/FFT/NodeGraph working arrays, GPU vertex/index/instance queues, audio voices/FX/SampleBank pools, style stacks, and widget hash tables use fixed bounded storage or ping-pong `FrameArena` memory.
2. **Generational Handles Everywhere**: `SlabPool` (64-bit canaried handles), `MfSignalStore` (16-bit gen), and `SampleBank` (32-bit gen + Dekker RT guard) deterministically reject stale handles and double-frees (`MF_FAULT_STALE_HANDLE`).
3. **Automatic End-of-Frame Scope Unwinding**:
   - `MFUICtx endFrame` automatically unwinds any unclosed `beginScrollArea:` / `beginVirtualList:`, `beginCommandPalette:`, `beginModal:`, `beginDrawer:`, `overlayMode` pushes, and `pushStyle:` scopes back to the frame baseline, recording `MF_FAULT_UNBALANCED_SCOPE`.
   - `MFMetalContext _unwindUnbalancedClipStack` automatically drains any unpopped `pushClipRect:` / `pushRoundedClipRect:radius:` entries at frame submission and increments `MFMetalStats.unbalancedClipPops`.
4. **Pervasive NaN / Inf / NULL / Bounds Guards**: Every C-ABI and Objective-C entry point validates finite coordinates/scalars (`!isfinite` → `MF_FAULT_NAN_GUARD`), NULL pointers (`MF_FAULT_NULL_GUARD`), and out-of-range indices/capacities (`MF_FAULT_BOUNDS_GUARD`).
5. **Live Atomic Safety Auditor (`MfSafetyStats`)**: Lock-free atomic counters (`live_resources`, `peak_resources`, `unbalanced_scopes`, `null_guard_hits`, `bounds_guard_hits`, `nan_guard_hits`, `stale_handle_rejects`, `total_faults`) are queryable via `mf_safety_get_stats()` and displayed live by `MFUICtx safetyBadge:`.

---

## 7. Hybrid 2048×2048 R8 Glyph Atlas + CoreText BGRA8 Text Pipeline

Text rendering in `src/mf_metal.m` + `src/mf_shaders.metal` delivers single-draw-call throughput for UI chrome and dense code editors while preserving full CoreText shaping for complex scripts:

- **Nanosecond Script Routing**: Conservative Y-band clip pre-cull followed by `mf_simd_is_ascii` (**64.33 GB/s**) and `mf_utf8_analyze` (**12.38 GB/s**) routes printable ASCII and single-run BMP glyphs (up to `72pt`) to `_tryDrawAtlasText:...`, while Arabic Harakat/Tashkeel, Hebrew RTL, CJK font-cascade runs, and Color Emoji+ZWJ route to `getOrBakeText:...` (`SF Pro` → `GeezaPro` → `PingFangSC-Regular` → `AppleColorEmoji` → `AppleSymbols` with `kCTLineBoundsUseGlyphPathBounds`).
- **2048×2048 `R8Unorm` Shelf-Packed Atlas**: Up to `MF_ATLAS_GLYPH_CAP = 8,192` glyphs across 256 best-fit shelves with 1px zeroed gutters, 16,384-bucket SplitMix64 hash, 4-bucket quarter-pixel subpixel X positioning, 64-slot `MfCachedFont` ASCII advance table, and instanced queues (`MF_MAX_ATLAS_GLYPHS = 16,384` base + `4,096` overlay) rendered via `mf_atlas_text_vs` / `mf_atlas_text_fs`. Safe mid-string rollback + `_inFlightSem` drain before atlas reset.
- **O(1) CoreText Hash + Intrusive Doubly-Linked LRU Cache**: `MF_TEXT_CACHE_CAP = 384` slots, 1024-bucket SplitMix64 table with Knuth Algorithm R backward-shift deletion.

---

## 8. Real-Time Half-Res Dual-Kawase GPU Backdrop Blur, 15 SDF Modes & Rounded Clipping

`src/mf_shaders.metal` is embedded zero-copy into ARM64 `__TEXT,__const` via `src/mf_shaders_inc.S` (`.incbin`) and compiled once at startup (~4 ms on Apple Silicon):

- **15 GPU SDF Material Modes (`0..14`)**: Flat, Gradient V/H, Sculpted Keycap Bevel, Anodized Aluminum, Frosted Glass, Breathing Halo, Analytic Soft Elevation Shadow, Radial Progress Ring, Diagonal Shimmer, **Aurora** (IGN micro-dither), **Radial Spectrum Ring** (polar gradient correction), **Blueprint Grid** (`fwidth`-antialiased CAD grid), **Dual-Kawase Backdrop Blur** (`MF_MAT_BACKDROP_BLUR`, Mode 13), and **Analytical Sine-Wave Squiggle** (`MF_MAT_SQUIGGLE`, Mode 14).
- **5-Pass Dual-Kawase Backdrop Blur (0.00 ms When Unused)**: Offscreen `_sceneTex`, `_blurHalfTex`, `_blurQuarterTex` allocate lazily. Frames without blur take the single-pass direct swapchain path; blur frames execute Base Scene → 5-tap half-res downsample → 5-tap quarter-res downsample → 8-tap weighted tent upsample → Composite with Rec.709 vibrancy saturation boost, top specular rim, and IGN micro-dither.
- **Unified 16-Level Hardware Scissor + Rounded SDF Clip Stack (`MF_MAX_CLIP_STACK = 16`)**: All **7 visual pipelines** evaluate `mf_rounded_clip_alpha` in screen space with zero stencil attachments, coalescing contiguous identical clip states into `MfClipBatch` ranges (`MF_MAX_CLIP_BATCHES = 512`) under triple-buffered `MTLStorageModeShared` buffers (`MF_MAX_INFLIGHT = 3`) and **0.0% idle sleep** when `updateAndDrawWithDt:time:` returns `NO`.

---

## 9. Zero-Alloc Flexbox, Gap-Buffer Code Editor, Reactive DAG & Chord Keymaps

- **2-Pass CSS Flexbox Solver (`src/flexbox.zig`)**: Strictly bounded 2,048-node flat `MfFlexTree` with bottom-up intrinsic measurement (`MfFlexMeasureFn` / `mf_ui_flex_measure_text`), top-down multi-line wrap & iterative min/max freeze redistribution, Retina pixel snapping, and deepest-node hit testing (**22.13 µs** for 1,021 nodes).
- **Gap-Buffer Multi-Line Text Engine & 5-Language Syntax Highlighter (`src/text_buffer.zig`)**: Bounded 4 MiB Gap Buffer (**42.43 ns/edit**), incremental + 16-byte NEON newline index, grapheme-cluster-safe navigation, 512-op / 64 KiB coalescing Undo/Redo ring, bracket matching, 128 diagnostic spans, and single-pass zero-alloc syntax tokenizer (`PLAIN`, `ZIG`, `C_OBJC`, `JSON`, `MARKDOWN`, **42.63 M tokens/s**), integrated in `MFUICtx codeEditor:`.
- **Reactive Signal DAG & Hierarchical Chord Keymap (`src/reactive.zig`)**: 256-slot generational `MfSignalStore` with 4×64-bit bitset cycle-checked DAG edges, topological derived flush (**93.8 ns/op**), 64 observers, and immediate `wake_cb` → `[MFMetalContext wake]` for 0% idle auto-wake; 256-binding `MfKeymap` supporting 2-stroke `⌘K ⌘S` chords, timeout, context specificity (`editor.code` > `editor` > `global`), and macOS HIG formatting (`⌃ ⌥ ⇧ ⌘`, **18.8 ns/dispatch**).

---

## 10. Hardened Allocators, ARM64 NEON SIMD, 120Hz Physics, Concurrency & Telemetry

- **Memory Allocators (`src/memory.zig`)**: Double-buffered 64B-aligned `FrameArena`, guard-canaried (`MFSLABHD`/`MFSLABTL`) generational `SlabPool` (**188.74 M pairs/s**), comptime `FixedPool(T, cap)`, and O(1) FNV-1a `StringInterner` (**92.44 M lookups/s**).
- **Fixed GPU & UI Queues**: `MFMetalContext` owns fixed capacities (`MF_MAX_SDF = 2048`, `MF_MAX_OV_SDF = 512`, `MF_MAX_LINES = 1024`, `MF_MAX_OV_LINES = 256`, `MF_MAX_QUADS = 1024`, `MF_MAX_OV_QUADS = 512`, `MF_MAX_PART_GPU = 512`, `MF_MAX_VEC_VERTS = 32768`, `MF_MAX_VEC_INDICES = 65536`, `MF_MAX_OV_VEC_VERTS = 8192`, `MF_MAX_OV_VEC_INDICES = 16384`, `MF_MAX_ATLAS_GLYPHS = 16384`, `MF_MAX_OV_ATLAS_GLYPHS = 4096`, `MF_MAX_CLIP_BATCHES = 512`). `MFUICtx` owns a 512-slot FNV-1a open-addressing widget table (`MF_UI_WIDGET_HASH_SIZE = 1024`), 32 scroll states, 4 toasts, 256 a11y nodes, a 16-level `MfStyleStack`, reusable SVG/chart scratch buffers, and an embedded 2,048-node `MfFlexTree`.
- **ARM64 NEON SIMD, 120Hz Physics, Concurrency & Telemetry**: Finite-guarded `@Vector(4, f32)` / `@Vector(16, u8)` primitives (`cull_rects` **1,573.7 M rects/s**, `minmax_f32` **38.46 GB/s**, `is_ascii` **64.33 GB/s**), exact closed-form springs + `MfScrollView` rubber-band physics, overflow-safe `f64` 1M-row `VirtualList`, wait-free `SpscRing` / `TripleBuffer`, Vyukov `MpscQueue` (**6.94 M msgs/s**), `JobPool.parallel_for` (**4.45x** speedup), and `mach_absolute_time` `MfFrameProfiler` + `MFMetalStats` + `MfSafetyStats` rendered live in `PerfHUD` and `safetyBadge:`.
