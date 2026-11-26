# MetalForge v2.0 Architecture

MetalForge splits cleanly into a **platform-agnostic, strictly bounded, zero-per-frame-heap Zig 0.17 core** and a **thin, hardware-accelerated macOS Metal / CoreText / CoreAudio / Accessibility presentation layer**.

```mermaid
flowchart TD
    App["macOS App / MetalForge Studio (ObjC / C / Zig)"] --> UI["mf_ui.m (Immediate-Mode UI Kit, O(1) 512-Slot Hash Table)"]
    App --> ZigCore["Zig 0.17 Core (src/root.zig)"]
    UI --> Metal["mf_metal.m (MTKView, Scissor Stack, Triple-Buffered GPU)"]
    UI --> Platform["mf_platform.m (VoiceOver, Clipboard, Haptics, Cursors, Dialogs)"]
    UI --> ZigCore

    ZigCore --> SIMD["simd.zig (ARM64 NEON Color, Cull, Signal, 16B ASCII)"]
    ZigCore --> Telemetry["telemetry.zig (FrameProfiler, Phase Spans, MemBudget)"]
    ZigCore --> Mem["memory.zig (FrameArena, FixedPool, Canaried SlabPool, StringInterner)"]
    ZigCore --> Conc["concurrent.zig (SpscRing, Vyukov MpscQueue, TripleBuffer, parallel_for)"]
    ZigCore --> Anim["anim.zig (Analytical Springs, SmoothDamp, ScrollView, Pools)"]
    ZigCore --> Layout["layout.zig (Flexbox, Grid, O(1) VirtualRange, SplitPane, UndoStack)"]
    ZigCore --> UTF8["utf8.zig (16B NEON ASCII, Arabic RTL, Harakat, BiDi, ZWJ Emoji)"]
    ZigCore --> Comp["comptime_kit.zig (Comptime Easing LUT, WCAG, NEON Spring Batch)"]
    ZigCore --> Math["math.zig (Arena, Kalman1D, BetaBinomial, WLS, RingBuf, FNV-1a)"]
    ZigCore --> A11y["a11y.zig (256-Node Accessibility Tree & Focus Nav)"]
    ZigCore --> AudioDSP["audio.zig (16-Voice MIDI/ADSR/SVF/Delay + Scope Tap)"]

    UTF8 --> SIMD
    AudioDSP --> AudioMac["mf_audio_mac.c (48kHz CoreAudio AudioUnit)"]
    AudioDSP -. "Lock-free 256-sample Scope & VU" .-> UI
    Telemetry -. "256-frame stats + spans" .-> UI
    Metal -. "MFMetalStats (GPU/CPU ms, cache, culls)" .-> UI
    Metal --> Shaders["mf_shaders.metal (13 SDF Modes, Zero-Copy .incbin)"]
    Metal --> CoreText["CoreText O(1) Hash + Intrusive LRU Cache (384 Slots)"]
```

---

## 1. Memory-Safety Invariants & Zero Per-Frame Heap Churn

Every hot-path data structure in MetalForge is **strictly bounded** and eliminates per-frame `malloc`/`free` traffic:

- **Double-Buffered `FrameArena` (`src/memory.zig`)**: Allocates two page-aligned backing slabs (`buf[0]`, `buf[1]`) and swaps active index on every frame in $O(1)$ (`mf_frame_arena_swap`). Supports arbitrary power-of-two alignments (default 64-byte Apple Silicon cache lines), nested `mark`/`rewind` scratch scopes, peak watermark tracking, and Zig's `std.mem.Allocator` vtable.
- **Guard-Canaried Generational `SlabPool` (`src/memory.zig`)**:
  - Every slot is padded to a **64-byte cache-line stride** and bracketed by 64-bit head and tail guard canaries (`SLAB_HEAD_CANARY = 0x4D46534C41424844` `"MFSLABHD"`, `SLAB_TAIL_CANARY = 0x4D46534C4142544C` `"MFSLABTL"`).
  - Handles are 64-bit `{ index: u32, gen: u32 }`. Every free increments `gen` (wrapping past `0` to `1`), deterministically rejecting stale handles, double-frees, and ABA reuse (`rejected_frees` counter).
  - Intrusive freelist next-indices are XOR-masked (`0xDEDEDEDE`) and, in `Debug` / `ReleaseSafe`, freed payloads are immediately scrubbed with `0xDE` (**poison-on-free**) to surface use-after-free bugs deterministically.
  - `mf_slab_pool_verify` audits every slot's head/tail canaries in a single pass; live corruption increments `canary_failures`.
- **Comptime `FixedPool(T, cap)`**: Stack/static-embeddable generational object pool (`packed struct(u32)` handles) for Zig consumers with zero dynamic allocation.
- **Strictly Bounded O(1) `StringInterner`**: Pre-allocates a flat byte arena, entry array, and power-of-2 open-addressing 64-bit FNV-1a bucket table (load factor $\le 0.5$). Returns dense, stable `u32` IDs with zero heap fragmentation and overflow-checked capacity bounds.
- **Fixed GPU & UI Scratch Tables**:
  - `MFMetalContext` owns fixed-capacity per-frame primitive queues (`MF_MAX_SDF = 2048`, `MF_MAX_OV_SDF = 512`, `MF_MAX_LINES = 1024`, `MF_MAX_OV_LINES = 256`, `MF_MAX_QUADS = 1024`, `MF_MAX_OV_QUADS = 512`, `MF_MAX_PART_GPU = 512`, `MF_MAX_CLIP_BATCHES = 512`) — zero `malloc` calls occur inside `drawInMTKView:`.
  - `MFUICtx` stores stateful widget animations in an **O(1) 512-slot FNV-1a open-addressing hash table** (`MF_UI_MAX_WIDGET_STATES = 512`, `MF_UI_WIDGET_HASH_SIZE = 1024`) alongside 32 scroll states, 4 toasts, and a 256-node accessibility tree.
  - Zig pools: `Timeline` (64 tweens), `RipplePool` (16 ripples), `ParticlePool` (256 particles), `Voice` pool (16 audio voices).

---

## 2. O(1) CoreText Hash + Intrusive Doubly-Linked LRU Cache

Text rasterization in `src/mf_metal.m` combines CoreText fidelity with strict $O(1)$ cache lookup, promotion, and eviction:

- **Key & Indexing**: Every string render hashes `(utf8, fontKind, size, bold, color, backingScale)` with 64-bit FNV-1a, passed through a **SplitMix64 avalanche finalizer** into a 1024-entry open-addressing table (`MF_TEXT_HASH_SIZE = 1024`) indexing `MF_TEXT_CACHE_CAP = 384` entries (max load factor $\le 0.375$).
- **Tombstone-Free Deletion**: On LRU eviction, the evicted key is removed using **Knuth Algorithm R backward-shift deletion**, so probe chains never accumulate tombstones even across hours of scrolling dynamic text.
- **Intrusive Doubly-Linked LRU**: Each `MfTextCacheEntry` carries `int16_t prev, next` links. Cache hits unlink and push to the head in $O(1)$; misses evict `_textLruTail` in $O(1)$ and increment `stats.textCacheEvictions`.
- **Full Complex-Script Typography**:
  - Font descriptors attach explicit cascade fallbacks (`SF Pro` → `GeezaPro` → `PingFangSC-Regular` → `AppleColorEmoji` → `AppleSymbols`), eliminating `□` tofu boxes across Latin, Arabic, CJK, and Emoji.
  - `CTLineGetBoundsWithOptions(..., kCTLineBoundsUseGlyphPathBounds)` is unioned with typographic ascent/descent so stacked Arabic Harakat/Tashkeel (`U+064B..0x065F`, `U+0670`) never clip vertically.
  - Optional soft horizontal fade (`clip_rect.z < 0`) applies a 22pt `smoothstep` edge feather in `mf_quad_fs`.

---

## 3. Nested Hardware Metal Scissor Batching, Triple-Buffering & CPU Culling

`src/mf_metal.m` + `src/mf_shaders.metal` drive 4 GPU pipelines across base and overlay layers (for Drawers, Modals, Command Palette, Toasts, and Tooltips):

1. **Nested Hardware Scissor Stack (`MF_MAX_CLIP_STACK = 16`)**:
   - `pushClipRect:` intersects the incoming logical rect with the parent clip (or full viewport), pushing onto `_clipStack`. `popClipRect` restores the parent clip.
   - Consecutive SDF, line, and particle draws sharing the same scissor rect are coalesced into contiguous `MfClipBatch` ranges (`mf_clip_batch_append`). During encoding, `[enc setScissorRect:]` is only issued when the physical-pixel `MTLScissorRect` changes (`!mf_scissor_eq`), keeping Metal state transitions and `drawPrimitives` call counts minimal.
2. **CPU Frustum & Clip-Rect Culling**:
   - Before queuing any SDF rect, line, particle, or text quad, its screen-space AABB is tested against the active scissor rect (and viewport). Primitives completely outside are discarded before touching GPU instance buffers and counted in `MFMetalStats.culledCount`.
3. **Triple-Buffered Shared `MTLBuffer` (`MF_MAX_INFLIGHT = 3`)**:
   - Three 256-byte-aligned `MTLStorageModeShared` instance buffers rotate under a `dispatch_semaphore_t` (`_inFlightSem`) signaled in each command buffer's `addCompletedHandler:`, guaranteeing zero CPU/GPU read-write hazards at 120Hz ProMotion.
4. **13 GPU SDF Shader Modes (Zero-Copy `.incbin`)**:
   - `src/mf_shaders_inc.S` embeds `src/mf_shaders.metal` directly into ARM64 `__TEXT,__const` and compiles it once via `[device newLibraryWithSource:]` (~4ms on Apple Silicon, no Xcode Metal CLI toolchain required).
   - Modes 0–9 cover Flat, Gradient V/H, Sculpted Bevel Key, Anodized Aluminum, Frosted Glass, Breathing Halo, Analytic Soft Elevation Shadow, Radial Progress Ring, and Animated Diagonal Shimmer.
   - **v2.0 Modes 10–12**:
     - `MF_MAT_AURORA (10)`: 4-corner phase-warped iridescent mesh gradient with luminous ribbon and **Interleaved Gradient Noise (IGN)** micro-dither to eliminate 8-bit color banding.
     - `MF_MAT_SPECTRUM_RING (11)`: Concentric radial harmonic visualizer + expanding sonar pulse ring using **analytical polar gradient correction** (`dr/dtheta`) so stroke width stays razor-sharp at high harmonic counts.
     - `MF_MAT_BLUEPRINT_GRID (12)`: Analytic `fwidth`-antialiased CAD dot matrix (with 4×4 major anchors), crosshair ticks, or minor/major line grid with pan offset support.
5. **0% Idle Sleep**: When `updateAndDrawWithDt:time:` returns `NO` and no input event is pending, `MFMetalContext` sets `MTKView.paused = YES`, dropping CPU and GPU utilization to **0.0%** until `[ctx wake]` fires on the next event.

---

## 4. ARM64 NEON SIMD & 16-Byte UTF-8 ASCII Fast Path

- **Vectorized Core (`src/simd.zig`)**: Uses Zig `@Vector(4, f32)` and `@Vector(16, u8)` lowering directly to ARM64 NEON instructions, with explicit finite/NaN/Inf sanitization (`sanitizeFiniteVec4`) so malformed UI inputs never propagate `NaN` into rendering or layout.
  - **Perceptual Color**: Implements Björn Ottosson's **Oklab** color space (`srgbToLinear` → LMS cube root → Lab lerp → inverse cube → `linearToSrgb`), used by `mf_ui_color_mix` to prevent muddy gray midpoints in UI transitions.
  - **Batch Spatial & Signal Ops**: 4-wide SoA-style rect frustum culling (`cullRects` @ ~2B rects/s), back-to-front AABB hit testing (`hitTestFirst`), 4/8-wide `minmaxF32` (~40 GB/s), EMA smoothing, dot products, and lerp batches.
- **16-Byte NEON UTF-8 Fast Path (`src/utf8.zig`)**:
  - `isAsciiFast` / `mf_simd_is_ascii` checks 16 bytes per iteration via `@reduce(.Or, vec16) < 0x80` (~59 GB/s).
  - `utf8.analyze` executes a 16-byte NEON fast loop for pure ASCII spans (counting ASCII letters, codepoints, and clusters simultaneously via SIMD bit-OR lowercasing and `@select`), falling back seamlessly to resilient UTF-8 decoding for Arabic, Hebrew, Syriac, Thaana, Harakat/combining marks, and ZWJ Emoji sequences (~11.3 GB/s on ASCII).
  - `prevCluster` / `nextCluster` / `truncateClusters` preserve multi-byte UTF-8, combining marks, and ZWJ chains; `bidiIsolate` wraps mixed strings in Unicode FSI (`U+2068`) / PDI (`U+2069`).

---

## 5. Analytical 120Hz Physics & O(1) Virtualized Layout

- **Timestep-Invariant Harmonic Oscillators (`src/anim.zig`)**: Evaluates the exact closed-form solution of $\ddot{x} + 2\zeta\omega\dot{x} + \omega^2(x - x_t) = 0$ for critically damped ($\zeta = 1$), underdamped ($\zeta < 1$), and overdamped ($\zeta > 1$) regimes, plus `@Vector(2, f32)` 2D springs, 4-wide NEON batch stepping (`comptime_kit.stepSpringBatch`), and `smoothDamp` velocity-clamped chase. Produces identical trajectories at 60Hz, 120Hz ProMotion, and 240Hz.
- **Self-Contained `MfScrollView` (`src/anim.zig`)**: Unifies wheel impulses, pointer drag tracking, exponential momentum coast, iOS/macOS rubber-band overscroll springs, optional item snap detents, and animated `scroll_to` — settling cleanly to `active = false` for 0% idle CPU.
- **O(1) Virtualized Lists & Split Panes (`src/layout.zig`)**: `mf_layout_virtual_range` computes `[first_idx, last_idx)` and `first_y_offset` in $O(1)$ using `f64` arithmetic so lists with **1,000,000+ rows** never suffer `f32` precision loss or allocation overhead. `mf_layout_split_pane` enforces `min_a`/`min_b` constraints with clamped split ratios.

---

## 6. Lock-Free Concurrency & CoreAudio DSP + Scope Tap

- **Concurrency Primitives (`src/concurrent.zig`)**:
  - `SpscRing(T, cap_pow2)`: Wait-free ring with `head` and `tail` on separate 64-byte cache lines (`align(64)`).
  - `MpscQueue(T, cap_pow2)`: Bounded lock-free **Vyukov sequence-stamped** MPSC ring; producer cursor, consumer cursor, and every slot `Cell` are 64-byte aligned to eliminate false sharing across Apple Silicon P/E cores.
  - `TripleBuffer(T)`: Wait-free 3-slot snapshot handoff using an atomic packed index + dirty bit (`@atomicRmw(.Xchg)`).
  - `JobPool` + `parallel_for`: Persistent `std.Thread` workers with bounded job queue; `mf_job_pool_parallel_for` uses a **stack-allocated synchronization context** (`@atomicRmw` chunk claiming) where the calling thread executes chunks inline alongside workers — zero heap allocation per dispatch.
- **Lock-Free CoreAudio DSP (`src/audio.zig` + `src/mf_audio_mac.c`)**:
  - Runs at **48 kHz** inside CoreAudio's real-time `AudioUnit` render callback with zero locks and zero allocations.
  - UI/main threads enqueue `Voice` commands into a bounded 128-slot ring buffer; the audio callback drains commands, renders up to 16 polyphonic voices (9 tactile/UI SFX presets + musical MIDI **PolyBLEP** Sine/Triangle/Saw/Square oscillators with **ADSR** envelope and optional **2-pole Butterworth SVF** lowpass filter), applies denormal flushing (`|x| < 1e-18 -> 0`), routes through a bounded **500ms stereo ping-pong delay** (`24,000` frames/channel, zero CPU cost when `wet == 0`), and finishes with a `tanh` soft-clip limiter.
  - **Real-Time Oscilloscope & Stereo VU Tap**: At the end of each audio buffer, `pushScopeTap` atomically writes the tail samples and peak L/R levels into a lock-free 256-sample ring (`g_scope_l`, `g_scope_r`, `g_scope_write_idx`). The 120Hz Metal UI thread reads chronological snapshots via `mf_audio_read_scope` / `mf_audio_read_scope_stereo` with zero contention.

---

## 7. End-to-End Telemetry Pipeline

MetalForge instruments both CPU and GPU timelines without heap allocation:

1. **CPU Frame & Phase Spans (`src/telemetry.zig`)**: `MfFrameProfiler` reads Apple Silicon's hardware counter via `mach_absolute_time()` + cached `mach_timebase_info` (~10ns/call). Each frame records up to 16 named phase spans (`beginSpan`/`endSpan`, auto-closed on `endFrame`), stores total frame time into a 256-sample ring, tracks 120Hz (>8.333ms) and 60Hz (>16.667ms) dropped frames, and computes sorted `p50`/`p95`/`p99` and jitter on demand on the stack.
2. **Memory Budget (`MfMemBudget`)**: Lock-free atomic counters track `current_bytes`, `peak_bytes`, `limit_bytes`, `live_objects`, `peak_objects`, `total_allocs`, `total_frees`, and `failed_bounds_checks` (supporting either a caller-owned budget or a global default when `NULL`).
3. **Metal GPU Telemetry (`MFMetalStats`)**: Command buffer completion handlers compute exact GPU duration from `completed.GPUEndTime - completed.GPUStartTime` and store it atomically (`_lastGpuMsBits`), combined on the next frame with CPU encode ms, instance counts, `drawCalls`, `culledCount`, CoreText cache hits/misses/evictions, and `FrameArena` usage/peak.
4. **Live `PerfHUD` (`MFUICtx perfHud:profiler:stats:`)**: Renders real-time FPS, CPU/GPU ms, p99 frame time, draw calls, culled primitives, cache hit rate, and frame-time sparkline directly in Metal.
