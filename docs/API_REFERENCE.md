# MetalForge v2.0 API Reference

Include the umbrella header `#include "metalforge.h"` (or `#import "metalforge.h"` in Objective-C to also include `mf_metal.h` and `mf_ui.h`), or import the native Zig module `const mf = @import("metalforge");`.

---

## 1. ARM64 NEON SIMD (`include/mf_simd.h` / `src/simd.zig`)

Zero-allocation, finite-safe (NaN/Inf guarded) 4-wide and 16-wide ARM64 NEON primitives.

### Types
- `typedef struct { float r, g, b, a; } MfColor4;` (Zig: `simd.Color4`)

### Functions
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `MfColor4 mf_color_srgb_to_linear(MfColor4 srgb)` | `simd.srgbToLinear` | IEC 61966-2-1 sRGB → linear RGBA (alpha clamped to `[0, 1]`) |
| `MfColor4 mf_color_linear_to_srgb(MfColor4 lin)` | `simd.linearToSrgb` | Linear RGBA → IEC 61966-2-1 sRGB |
| `MfColor4 mf_color_oklab_lerp(MfColor4 a, MfColor4 b, float t)` | `simd.oklabLerp` | Perceptually uniform Oklab interpolation between two sRGB colors |
| `void mf_simd_alpha_blend_batch(const MfColor4 *src, MfColor4 *dst, size_t count, bool premultiply_src)` | `simd.alphaBlendBatch` | 4-wide NEON Porter-Duff `SrcOver` batch alpha blend |
| `void mf_simd_premultiply_batch(MfColor4 *colors, size_t count)` | `simd.premultiplyBatch` | 4-wide NEON in-place RGB premultiplication |
| `size_t mf_simd_cull_rects(const MfRect *rects, size_t count, MfRect clip, uint8_t *out_visible)` | `simd.cullRects` | 4-wide NEON frustum/clip-rect culling; writes `1`/`0` to optional `out_visible`, returns visible count |
| `int32_t mf_simd_hit_test_first(const MfRect *rects, size_t count, float px, float py)` | `simd.hitTestFirst` | 4-wide AABB hit test (back-to-front / topmost wins); returns matching index or `-1` |
| `bool mf_simd_minmax_f32(const float *data, size_t count, float *out_min, float *out_max)` | `simd.minmaxF32` | 4/8-wide NEON finite min/max reduction (`false` if empty) |
| `void mf_simd_ema_smooth(const float *input, float *output, size_t count, float alpha)` | `simd.emaSmooth` | Exponential moving average smoothing pass |
| `float mf_simd_dot4(const float a[4], const float b[4])` | `simd.dot4` | 4-wide NEON dot product |
| `float mf_simd_dot_f32(const float *a, const float *b, size_t count)` | `simd.dotF32` | Vectorized `f32` dot product over arbitrary length |
| `void mf_simd_lerp_batch(const float *a, const float *b, float *out, size_t count, float t)` | `simd.lerpBatch` | 4-wide NEON batch linear interpolation |
| `bool mf_simd_is_ascii(const uint8_t *ptr, size_t len)` | `simd.isAscii` | 16-byte `@Vector(16, u8)` NEON ASCII fast validation |

---

## 2. Telemetry & Memory Budgets (`include/mf_telemetry.h` / `src/telemetry.zig`)

### Constants & Types
- `MF_PROFILER_HISTORY` (`256`), `MF_PROFILER_MAX_SPANS` (`16`), `MF_PROFILER_SPAN_NAME_MAX` (`32`)
- `MfSpanRecord` (`name[32]`, `start_ns`, `end_ns`, `duration_ms`, `active`)
- `MfProfilerStats` (`avg_ms`, `min_ms`, `max_ms`, `p50_ms`, `p95_ms`, `p99_ms`, `fps`, `jitter_ms`, `sample_count`, `total_frames`, `dropped_120hz`, `dropped_60hz`)
- `MfFrameProfiler` (Zig: `telemetry.FrameProfiler`)
- `MfMemBudget` / `MfMemBudgetStats` (`current_bytes`, `peak_bytes`, `limit_bytes`, `live_objects`, `peak_objects`, `total_allocs`, `total_frees`, `failed_bounds_checks`)

### Frame Profiler Functions
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `uint64_t mf_time_now_ns(void)` | `telemetry.nowNs` | High-resolution monotonic clock in nanoseconds (`mach_absolute_time` on macOS) |
| `void mf_profiler_init(MfFrameProfiler *p)` | `FrameProfiler.init` | Zero-initialize 256-frame ring profiler |
| `void mf_profiler_reset(MfFrameProfiler *p)` | `FrameProfiler.reset` | Clear all history, spans, and frame drop counters |
| `void mf_profiler_begin_frame(MfFrameProfiler *p)` | `FrameProfiler.beginFrame` | Start frame timer and reset per-frame span list |
| `float mf_profiler_end_frame(MfFrameProfiler *p)` | `FrameProfiler.endFrame` | Auto-close open spans, record frame ms, return elapsed ms |
| `void mf_profiler_record_frame_ms(MfFrameProfiler *p, float ms)` | `FrameProfiler.recordFrameMs` | Manually inject a frame duration sample in milliseconds |
| `int32_t mf_profiler_begin_span(MfFrameProfiler *p, const char *name)` | `FrameProfiler.beginSpan` | Begin named phase span; returns span index or `-1` if full |
| `float mf_profiler_end_span(MfFrameProfiler *p, int32_t span_idx)` | `FrameProfiler.endSpan` | End span and return duration in milliseconds |
| `MfProfilerStats mf_profiler_stats(const MfFrameProfiler *p)` | `FrameProfiler.stats` | Compute avg/min/max/p50/p95/p99/FPS/jitter/drops over ring |
| `uint32_t mf_profiler_last_span_count(const MfFrameProfiler *p)` | `FrameProfiler.last_span_count` | Number of spans recorded in the most recently completed frame |
| `bool mf_profiler_last_span(const MfFrameProfiler *p, uint32_t idx, MfSpanRecord *out)` | `FrameProfiler.lastSpan` | Copy span record `idx` from the last completed frame |

### Atomic Memory Budget Functions
Pass `NULL` for `b` to operate on the global default memory budget.

| C-ABI Signature | Purpose |
|---|---|
| `void mf_mem_budget_init(MfMemBudget *b, uint64_t limit_bytes)` | Initialize budget with hard limit (`0` = unlimited) |
| `bool mf_mem_budget_track_alloc(MfMemBudget *b, size_t bytes)` | Atomically track allocation; returns `false` if limit exceeded |
| `bool mf_mem_budget_track_free(MfMemBudget *b, size_t bytes)` | Atomically track free; returns `false` on underflow |
| `void mf_mem_budget_record_bounds_fail(MfMemBudget *b)` | Atomically increment `failed_bounds_checks` |
| `MfMemBudgetStats mf_mem_budget_stats(const MfMemBudget *b)` | Snapshot current/peak bytes, live objects, and failure counts |

---

## 3. Memory Allocators & Comptime Kit (`include/mf_memory.h` / `src/memory.zig`, `src/comptime_kit.zig`)

### Double-Buffered `FrameArena`
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `bool mf_frame_arena_init(MfFrameArena *fa, size_t bytes_per_frame)` | `memory.FrameArena.init` | Allocate two page-aligned ping-pong frame buffers |
| `void mf_frame_arena_destroy(MfFrameArena *fa)` | `FrameArena.deinit` | Release both backing buffers |
| `void mf_frame_arena_swap(MfFrameArena *fa)` | `FrameArena.swapFrames` | Swap active ping-pong buffer and reset offset in $O(1)$ |
| `void *mf_frame_arena_alloc(MfFrameArena *fa, size_t size, size_t align)` | `FrameArena.allocRaw` / `.allocator()` | Aligned bump allocation from active buffer |
| `size_t mf_frame_arena_mark(const MfFrameArena *fa)` | `FrameArena.mark` | Save nested scratch watermark |
| `void mf_frame_arena_rewind(MfFrameArena *fa, size_t mark)` | `FrameArena.rewind` | Rewind active frame buffer to saved mark |
| `size_t mf_frame_arena_used(const MfFrameArena *fa)` | `FrameArena.used` | Current bytes used in active buffer |
| `size_t mf_frame_arena_peak(const MfFrameArena *fa)` | `FrameArena.peak_bytes` | Lifetime peak watermark across frames |

### Guard-Canaried Generational `SlabPool`
Constants & Types: `MF_SLAB_INVALID_INDEX` (`0xFFFFFFFFu`), `MfSlabHandle` (`index`, `gen`), `mf_slab_handle_is_valid(h)`, `MfSlabStats` (`capacity`, `live_count`, `peak_count`, `block_size`, `total_allocs`, `total_frees`, `rejected_frees`, `canary_failures`), `MfSlabPool` (Zig: `memory.SlabPool(T, cap)` / `memory.CSlabPool` / `memory.FixedPool(T, cap)`).

| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `MfSlabPool *mf_slab_pool_create(size_t block_size, uint32_t capacity)` | `CSlabPool.create` | Create 64B-aligned canaried slab pool |
| `void mf_slab_pool_destroy(MfSlabPool *pool)` | `CSlabPool.destroy` | Free slab backing storage |
| `MfSlabHandle mf_slab_pool_alloc(MfSlabPool *pool, void **out_ptr)` | `SlabPool.alloc` | $O(1)$ slot allocation returning generational handle and optional payload pointer |
| `void *mf_slab_pool_get(MfSlabPool *pool, MfSlabHandle handle)` | `SlabPool.get` | Validate handle generation & canaries; returns payload pointer or `NULL` |
| `bool mf_slab_pool_free(MfSlabPool *pool, MfSlabHandle handle)` | `SlabPool.free` | Validate handle & canaries, bump generation, poison (`0xDE` in Debug/ReleaseSafe), push freelist |
| `bool mf_slab_pool_verify(const MfSlabPool *pool)` | `SlabPool.verifyIntegrity` | Audit every slot's head/tail guard canaries |
| `MfSlabStats mf_slab_pool_stats(const MfSlabPool *pool)` | `SlabPool.stats` | Return live/peak counts, rejected frees, and canary failure telemetry |

### Bounded O(1) `StringInterner`
Constant: `MF_INTERN_INVALID` (`0xFFFFFFFFu`).

| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `MfStringInterner *mf_intern_create(size_t arena_bytes, uint32_t max_strings)` | `StringInterner.create` | Create bounded FNV-1a open-addressing string interner |
| `void mf_intern_destroy(MfStringInterner *si)` | `StringInterner.destroy` | Destroy interner and backing arena |
| `uint32_t mf_intern_str(MfStringInterner *si, const char *str, size_t len)` | `StringInterner.intern` | Deduplicate string in $O(1)$; returns stable ID or `MF_INTERN_INVALID` |
| `const char *mf_intern_get(const MfStringInterner *si, uint32_t id, size_t *out_len)` | `StringInterner.get` | Resolve NUL-terminated string pointer and optional length |
| `uint32_t mf_intern_count(const MfStringInterner *si)` | `StringInterner.str_count` | Number of unique interned strings |
| `void mf_intern_reset(MfStringInterner *si)` | `StringInterner.reset` | Clear table and arena in $O(1)$ without freeing backing memory |

### Comptime Kit Exports (`mf_memory.h` / `src/comptime_kit.zig`)
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `float mf_ease_fast(int ease_kind, float t)` | `comptime_kit.easeFast` / `EASING_LUT` | $O(1)$ compile-time baked `[12][257]f32` easing LUT |
| `void mf_spring_batch_step(float *x, float *v, const float *targets, size_t count, float omega, float dt)` | `comptime_kit.stepSpringBatch` | 4-wide ARM64 NEON `@Vector(4, f32)` critically damped spring batch stepper |
| — (Zig comptime only) | `comptime_kit.contrastRatio`, `hexToRgba`, `relativeLuminance` | Compile-time WCAG luminance & contrast validation |

---

## 4. Concurrency (`include/mf_concurrent.h` / `src/concurrent.zig`)

### Wait-Free SPSC Event Ring (`MfEventRing` / `concurrent.SpscRing(T, cap_pow2)`)
Type: `typedef struct { uint32_t kind; uint32_t arg_u32; float arg_f32; double timestamp_sec; } MfEvent;`

| C-ABI Signature | Purpose |
|---|---|
| `MfEventRing *mf_event_ring_create(void)` | Create 64-byte cache-line-padded SPSC ring |
| `void mf_event_ring_destroy(MfEventRing *ring)` | Destroy ring |
| `bool mf_event_ring_push(MfEventRing *ring, MfEvent ev)` | Wait-free producer enqueue (`false` if full) |
| `bool mf_event_ring_pop(MfEventRing *ring, MfEvent *out)` | Wait-free consumer dequeue (`false` if empty) |
| `size_t mf_event_ring_len(const MfEventRing *ring)` | Approximate pending event count |

### Lock-Free Vyukov MPSC Queue (`MfMpscQueue` / `concurrent.MpscQueue(T, cap_pow2)`)
Type: `typedef struct { uint32_t kind; uint32_t flags; uint64_t tag; void *payload; } MfMpscMsg;`

| C-ABI Signature | Purpose |
|---|---|
| `MfMpscQueue *mf_mpsc_create(void)` | Create bounded sequence-stamped lock-free MPSC queue |
| `void mf_mpsc_destroy(MfMpscQueue *q)` | Destroy queue |
| `bool mf_mpsc_push(MfMpscQueue *q, MfMpscMsg msg)` | Lock-free multi-producer push (`false` if full) |
| `bool mf_mpsc_pop(MfMpscQueue *q, MfMpscMsg *out)` | Single-consumer pop (`false` if empty) |
| `size_t mf_mpsc_len(const MfMpscQueue *q)` | Approximate queued message count |
| `size_t mf_mpsc_capacity(const MfMpscQueue *q)` | Fixed power-of-2 ring capacity |

### Persistent `JobPool`, `parallel_for` & `TripleBuffer`
Callbacks: `typedef void (*MfJobFn)(void *ctx);`, `typedef void (*MfParallelRangeFn)(size_t start, size_t end, void *ctx);`

| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `MfJobPool *mf_jobpool_create(uint32_t num_workers)` | `JobPool.create` | Spawn persistent worker thread pool |
| `void mf_jobpool_destroy(MfJobPool *pool)` | `JobPool.destroy` | Gracefully join workers and release pool |
| `bool mf_jobpool_submit(MfJobPool *pool, MfJobFn fn, void *ctx)` | `JobPool.submit` | Enqueue asynchronous task (`false` if queue full) |
| `void mf_jobpool_wait_idle(MfJobPool *pool)` | `JobPool.waitIdle` | Block until all queued and active jobs finish |
| `uint32_t mf_jobpool_worker_count(const MfJobPool *pool)` | `JobPool.workerCount` | Number of active worker threads |
| `void mf_job_pool_parallel_for(MfJobPool *pool, size_t count, size_t chunk_size, MfParallelRangeFn fn, void *ctx)` | `JobPool.parallelFor` | Zero-allocation stack-synchronized parallel range dispatch with inline main-thread execution |
| — (Zig generic) | `concurrent.TripleBuffer(T)` | Wait-free 3-slot snapshot handoff (`back()`, `publish()`, `front()`) |

---

## 5. Animation & Scroll Physics (`include/mf_anim.h` / `src/anim.zig`)

### Analytical Springs & SmoothDamp
Presets: `mf_spring_snappy()` (`32, 1.0`), `mf_spring_smooth()` (`20, 1.0`), `mf_spring_bouncy()` (`24, 0.62`), `mf_spring_gentle()` (`14, 1.0`), `mf_spring_stiff()` (`44, 0.92`).

| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `void mf_spring_critical_step(float *x, float *v, float target, float omega, float dt)` | `anim.springCriticalStep` | Exact closed-form $\zeta = 1$ step |
| `void mf_spring_step(MfSpring1D *s, float target, MfSpringConfig cfg, float dt)` | `anim.springStep` | General closed-form harmonic oscillator ($\zeta < 1$, $= 1$, $> 1$) |
| `void mf_spring2d_step(MfSpring2D *s, float tx, float ty, MfSpringConfig cfg, float dt)` | `anim.spring2DStep` | `@Vector(2, f32)` SIMD 2D spring step |
| `float mf_smooth_damp(float current, float target, float *velocity, float smooth_time, float max_speed, float dt)` | `anim.smoothDamp` | Critically damped velocity-capped 1-line chase interpolation |
| `bool mf_spring_settled(const MfSpring1D *s, float target, float eps_x, float eps_v)` | `Spring1D.settled` | Check 1D spring convergence |
| `bool mf_spring2d_settled(const MfSpring2D *s, float tx, float ty, float eps_x, float eps_v)` | `Spring2D.settled` | Check 2D spring convergence |

### Momentum Scroll Physics & 1D/2D `MfScrollView`
| C-ABI Signature | Purpose |
|---|---|
| `void mf_scroll_init(MfScrollPhysics *sp, float min_pos, float max_pos)` | Initialize 1D momentum + rubber-band scroll physics |
| `void mf_scroll_impulse(MfScrollPhysics *sp, float delta_pos, float velocity_kick)` | Apply wheel/gesture impulse |
| `bool mf_scroll_step(MfScrollPhysics *sp, float dt)` | Advance momentum/overscroll (`false` when settled) |
| `float mf_rubber_band(float offset, float dimension, float coeff)` | iOS/macOS hyperbolic over-drag resistance curve |
| `void mf_scroll_view_init(MfScrollView *sv, float viewport_w, float viewport_h, float content_w, float content_h)` | Initialize 1D/2D spring-driven scrollable viewport |
| `void mf_scroll_view_set_bounds(MfScrollView *sv, float viewport_w, float viewport_h, float content_w, float content_h)` | Update viewport/content dimensions |
| `void mf_scroll_view_set_snap(MfScrollView *sv, float snap_x, float snap_y)` | Configure optional item snap detents (`0.0f` = disabled) |
| `void mf_scroll_view_wheel(MfScrollView *sv, float dx, float dy, float vel_x, float vel_y)` | Apply scroll wheel delta & velocity |
| `void mf_scroll_view_drag_begin(MfScrollView *sv)` | Begin interactive drag gesture |
| `void mf_scroll_view_drag_move(MfScrollView *sv, float dx, float dy, float dt)` | Update drag offset with rubber-banding & velocity tracking |
| `void mf_scroll_view_drag_end(MfScrollView *sv, float release_vx, float release_vy)` | End drag and launch coast/snap (`NAN` uses tracked velocity) |
| `void mf_scroll_view_scroll_to(MfScrollView *sv, float target_x, float target_y, bool animated)` | Jump or spring-animate to target offset |
| `bool mf_scroll_view_step(MfScrollView *sv, float dt)` | Advance scroll simulation (`false` when settled at 0% idle) |
| `bool mf_scroll_view_is_active(const MfScrollView *sv)` | Query whether scroll animation is active |

### Easing, Splines, Timeline, Shake, Ripples & Particles
- **Curves**: `mf_ease(MfEaseKind kind, float t)` (12 curves: `MF_EASE_LINEAR` .. `MF_EASE_OUT_ELASTIC`), `mf_cubic_bezier(x1, y1, x2, y2, t)`, `mf_catmull_rom(p0, p1, p2, p3, t)`, `mf_stagger_progress(master_t, index, count, overlap)`.
- **Timeline (`MF_MAX_TWEENS = 64`)**: `mf_timeline_init`, `mf_timeline_start`, `mf_timeline_start_loop`, `mf_timeline_cancel`, `mf_timeline_value`, `mf_timeline_is_active`, `mf_timeline_tick`.
- **Shake**: `mf_shake_trigger(MfShake *sh, float amount, float freq_hz, float decay_rate)`, `mf_shake_step(MfShake *sh, float dt)`.
- **Ripples (`MF_MAX_RIPPLES = 16`)**: `mf_ripples_init`, `mf_ripples_spawn`, `mf_ripples_step`.
- **Particles (`MF_MAX_PARTICLES = 256`)**: `mf_particles_init`, `mf_particles_burst`, `mf_particles_confetti`, `mf_particles_step`.

---

## 6. Declarative Layout & Virtualization (`include/mf_layout.h` / `src/layout.zig`)

### Types
- `MfRect` (`x`, `y`, `w`, `h`), `MfEdgeInsets` (`top`, `right`, `bottom`, `left`)
- `MfVirtualRange` (`first_idx`, `last_idx`, `first_y_offset`, `total_content_h`)
- `MfSplitPaneResult` (`pane_a`, `divider`, `pane_b`, `clamped_ratio`)

### Functions
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `MfRect mf_rect_inset(MfRect r, float dx, float dy)` | `layout.inset` | Symmetric horizontal/vertical inset |
| `MfRect mf_rect_pad(MfRect r, MfEdgeInsets pad)` | `layout.pad` | Per-edge padding inset |
| `MfRect mf_rect_split_top(MfRect *rem, float height, float gap)` | `layout.splitTop` | Carve top strip, mutating remaining rect |
| `MfRect mf_rect_split_bottom(MfRect *rem, float height, float gap)` | `layout.splitBottom` | Carve bottom strip |
| `MfRect mf_rect_split_left(MfRect *rem, float width, float gap)` | `layout.splitLeft` | Carve left column |
| `MfRect mf_rect_split_right(MfRect *rem, float width, float gap)` | `layout.splitRight` | Carve right column |
| `MfRect mf_rect_center(MfRect outer, float w, float h)` | `layout.center` | Center rect of `(w, h)` inside `outer` |
| `MfRect mf_rect_snap_pixel(MfRect r, float backing_scale)` | `layout.snapPixel` | Snap rect edges to Retina physical pixel grid |
| `MfRect mf_rect_fit_aspect(MfRect outer, float content_w, float content_h, bool fill)` | `layout.fitAspect` | Centered aspect-fit (`fill=false`) or aspect-fill (`fill=true`) |
| `bool mf_rect_intersects(MfRect a, MfRect b)` | `layout.intersects` | AABB overlap test |
| `MfRect mf_rect_intersection(MfRect a, MfRect b)` | `layout.intersection` | AABB intersection rect |
| `void mf_layout_hstack(MfRect bounds, const float *weights, int count, float gap, MfRect *out)` | `layout.hstack` | Zero-allocation weighted horizontal Flexbox distribution |
| `void mf_layout_vstack(MfRect bounds, const float *weights, int count, float gap, MfRect *out)` | `layout.vstack` | Zero-allocation weighted vertical Flexbox distribution |
| `MfRect mf_layout_grid_cell(MfRect bounds, int cols, int index, float row_height, float gap_x, float gap_y)` | `layout.gridCell` | Responsive N-column grid cell rect |
| `MfVirtualRange mf_layout_virtual_range(float viewport_h, float scroll_y, float row_h, uint32_t total_count, uint32_t overscan)` | `layout.virtualRange` | $O(1)$ overflow-safe (`f64`) visible row window for 1M+ rows |
| `MfSplitPaneResult mf_layout_split_pane(MfRect outer, float ratio, float min_a, float min_b, float divider_thickness, bool horizontal)` | `layout.splitPane` | Constrained horizontal or vertical split-pane geometry |
| — (Zig generic) | `layout.UndoStack(T, cap)` | Comptime-generic bounded Undo/Redo snapshot ring |

---

## 7. Procedural CoreAudio DSP (`include/mf_audio.h` / `src/audio.zig`, `src/mf_audio_mac.c`)

### Enums & Constants
- `MF_AUDIO_SCOPE_LEN` (`256`)
- `MfSfxPreset`: `MF_SFX_TACTILE`, `MF_SFX_CLICKY`, `MF_SFX_LINEAR`, `MF_SFX_UI_TICK`, `MF_SFX_TOGGLE_ON`, `MF_SFX_TOGGLE_OFF`, `MF_SFX_ERROR_THUD`, `MF_SFX_SUCCESS_CHIME`, `MF_SFX_SWOOSH`
- `MfWaveKind`: `MF_WAVE_SINE`, `MF_WAVE_TRIANGLE`, `MF_WAVE_SAW`, `MF_WAVE_SQUARE`

### Functions
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `bool mf_audio_init(void)` | — (macOS CoreAudio) | Start 48kHz CoreAudio `AudioUnit` (safe no-op if headless) |
| `void mf_audio_shutdown(void)` | — (macOS CoreAudio) | Stop and dispose `AudioUnit` |
| `void mf_audio_set_master_gain(float gain_0_to_1)` | — | Set atomic master output gain |
| `void mf_audio_set_muted(bool muted)` / `bool mf_audio_is_muted(void)` | — | Atomic mute toggle & query |
| `void mf_audio_play(MfSfxPreset preset, float pitch_scale, float stereo_pan)` | `audio.play` | Trigger 1 of 9 procedural tactile/UI presets (`pan` in `[-1, 1]`) |
| `void mf_audio_play_tone(float freq_start, float freq_end, float duration_sec, float gain, float stereo_pan, float delay_sec)` | — | Trigger custom swept sinusoidal tone |
| `float mf_audio_midi_to_hz(int midi_note)` | `audio.midiToHz` | Convert MIDI note `0..127` (`A4 = 69 -> 440.0 Hz`) |
| `void mf_audio_play_note(int midi_note, MfWaveKind wave, float attack_sec, float decay_sec, float sustain_level, float release_sec, float hold_sec, float gain, float stereo_pan, float cutoff_hz)` | `audio.playNote` | Trigger polyphonic PolyBLEP ADSR synth note with optional 2-pole Butterworth SVF lowpass (`cutoff_hz <= 0` bypasses) |
| `void mf_audio_set_delay(float delay_ms, float feedback, float wet)` | `audio.setDelay` | Configure stereo ping-pong delay (`delay_ms` `[1, 500]`, `feedback` `[0, 0.85]`, `wet` `[0, 1]`; zero CPU when `wet == 0`) |
| `uint32_t mf_audio_read_scope(float *out_samples, uint32_t max_n, float *out_peak_l, float *out_peak_r)` | `audio.readScope` | Lock-free chronological mono waveform + stereo VU peaks (safe at 120Hz) |
| `uint32_t mf_audio_read_scope_stereo(float *out_l, float *out_r, uint32_t max_n, float *out_peak_l, float *out_peak_r)` | `audio.readScopeStereo` | Lock-free chronological stereo L/R waveform + stereo VU peaks |
| `void mf_audio_render_offline(float *out_l, float *out_r, uint32_t frames)` | `audio.renderOffline` | Deterministic headless DSP render for tests & offline synthesis |
| `void mf_audio_reset_voices(void)` | — | Silence active voices and reset audio state |

---

## 8. UTF-8, BiDi, Adaptive Math, Accessibility & macOS Platform

### Full UTF-8 & BiDi (`include/mf_utf8.h` / `src/utf8.zig`)
- Classification: `mf_cp_is_arabic`, `mf_cp_is_arabic_mark`, `mf_cp_is_rtl`, `mf_cp_is_combining`, `mf_cp_is_emoji`.
- Analysis: `MfScriptInfo mf_utf8_analyze(const char *utf8, size_t byte_len)` (16-byte NEON ASCII accelerated), `bool mf_utf8_is_ascii(const char *utf8, size_t byte_len)`.
- Grapheme Navigation & Isolation: `mf_utf8_prev_cluster`, `mf_utf8_next_cluster`, `mf_utf8_truncate_clusters` (`U+2026` ellipsis), `mf_utf8_bidi_isolate` (`U+2068 ... U+2069`).

### Adaptive Math & Bump Arena (`include/mf_math.h` / `src/math.zig`)
- Bump Arena: `mf_arena_init`, `mf_arena_destroy`, `mf_arena_reset`, `mf_arena_alloc`.
- Kalman Filter ($3\sigma$ outlier gate): `mf_kalman_init`, `mf_kalman_update`, `mf_kalman_stddev`.
- Bayesian Beta-Binomial: `mf_beta_init`, `mf_beta_observe`, `mf_beta_mean`, `mf_beta_variance`, `mf_beta_lower_bound`, `mf_beta_info_gain_bits`.
- Regression & Ring Stats: `mf_wls_fit` (`MfLinearFit`), `mf_ring_init`, `mf_ring_push`, `mf_ring_mean`, `mf_ring_stddev`, `mf_ring_cv` (Zig: `math.GenericRingBuf(T, cap)`).
- Codec & Hashing: `mf_utf8_to_utf32`, `mf_utf32_to_utf8`, `mf_fnv1a`.

### Accessibility (`include/mf_a11y.h` / `src/a11y.zig`, `src/mf_platform.m`)
- Bounded 256-node tree (`MF_A11Y_MAX_NODES = 256`), 10 roles (`MF_A11Y_BUTTON` .. `MF_A11Y_DIALOG`): `mf_a11y_init`, `mf_a11y_begin_frame`, `mf_a11y_push_node`, `mf_a11y_focus_next`, `mf_a11y_focus_prev`, `mf_a11y_set_focus`, `mf_a11y_clear_focus`, `mf_a11y_trigger_focused`, `mf_a11y_step_focused`, `mf_a11y_consume_activation`, `mf_a11y_consume_step`, `mf_a11y_find_by_id`, `mf_a11y_hit_test`.
- macOS OS Integration: `MfA11yPrefs mf_a11y_query_os_prefs(void)`, `void mf_a11y_announce(const char *utf8_message)`.

### Native macOS Platform (`include/mf_platform.h` / `src/mf_platform.m`)
- Enums: `MfHapticKind` (`MF_HAPTIC_GENERIC`, `MF_HAPTIC_ALIGNMENT`, `MF_HAPTIC_LEVEL_CHANGE`), `MfCursorKind` (`MF_CURSOR_ARROW`, `MF_CURSOR_POINTING_HAND`, `MF_CURSOR_IBEAM`, `MF_CURSOR_RESIZE_LR`, `MF_CURSOR_RESIZE_UD`).
- Functions:
  - `bool mf_clipboard_set(const char *utf8)` / `size_t mf_clipboard_get(char *out_buf, size_t cap)`
  - `void mf_haptic_perform(MfHapticKind kind)`
  - `void mf_cursor_set(MfCursorKind kind)`
  - `bool mf_os_is_dark_mode(void)`
  - `bool mf_file_write_atomic(const char *path, const void *data, size_t len)`
  - `bool mf_dialog_open_file(const char *title, const char *allowed_ext, char *out_path, size_t cap)`
  - `bool mf_dialog_save_file(const char *title, const char *default_name, char *out_path, size_t cap)`

---

## 9. Metal GPU Context (`include/mf_metal.h` / `src/mf_metal.m`)

### Material Modes (`MfMaterialMode`)
| ID | Enum | Description |
|---|---|---|
| `0` | `MF_MAT_FLAT` | Crisp flat rounded rect with optional antialiased border |
| `1` | `MF_MAT_GRADIENT_V` | Vertical top-to-bottom linear gradient (`fill` → `secondary`) |
| `2` | `MF_MAT_GRADIENT_H` | Horizontal left-to-right linear gradient |
| `3` | `MF_MAT_BEVEL_KEY` | Sculpted concave bevel + top specular rim |
| `4` | `MF_MAT_ALUMINUM` | Anodized unibody aluminum sheen |
| `5` | `MF_MAT_GLASS` (alias `MF_SDF_FROSTED_GLASS`) | Frosted glass highlight + micro-dither |
| `6` | `MF_MAT_HALO_PULSE` | Breathing exponential spotlight halo |
| `7` | `MF_MAT_SHADOW` | Analytic soft Gaussian-like elevation drop shadow |
| `8` | `MF_MAT_RADIAL_RING` | GPU SDF circular progress arc (`extra.x` = progress, `extra.y` = ring width) |
| `9` | `MF_MAT_SHIMMER` | Animated diagonal specular shimmer bar |
| `10` | `MF_MAT_AURORA` / `MF_SDF_AURORA` | 4-corner iridescent aurora mesh gradient + IGN micro-dither (`extra.x` = phase) |
| `11` | `MF_MAT_SPECTRUM_RING` / `MF_SDF_SPECTRUM_RING` | Concentric radial harmonic/sonar ring (`extra` = energy, phase, thickness, harmonics) |
| `12` | `MF_MAT_BLUEPRINT_GRID` / `MF_SDF_BLUEPRINT_GRID` | Analytic pixel-crisp CAD dot/crosshair/grid (`extra` = spacing, scrollX, scrollY, style) |

### Telemetry & Helpers
- `MF_MAX_CLIP_STACK` (`16`), `mf_rgba(hex, a)`, `mf_no_clip()`
- `MFMetalStats`: `lastGpuMs`, `lastCpuEncodeMs`, `sdfCount`, `overlaySdfCount`, `lineCount`, `particleCount`, `textQuadCount`, `drawCalls`, `culledCount`, `textCacheHits`, `textCacheMisses`, `textCacheEvictions`, `textCacheUsed`, `textCacheCap`, `frameArenaUsed`, `frameArenaPeak`.
- C helper: `MFMetalStats mf_metal_get_stats(MFMetalContext *ctx);`

### `MFMetalContext` Methods
- **Lifecycle**: `- (instancetype)initWithView:(MFMetalView *)view;`, `- (void)wake;`, `@property (readonly) MFMetalStats stats;`
- **Hardware Scissor Clip Stack**:
  - `- (void)pushClipRect:(simd_float4)rect;`
  - `- (void)popClipRect;`
  - `- (simd_float4)currentClipRect;`
- **SDF & Geometry Primitives**:
  - `- (void)drawRect:(simd_float4)rect style:(MfRectStyle)style clip:(simd_float4)clip overlay:(BOOL)overlay;`
  - `- (void)drawRoundedRect:(simd_float4)rect fill:(simd_float4)fill border:(simd_float4)border radius:(float)rad borderWidth:(float)bw clip:(simd_float4)clip overlay:(BOOL)overlay;`
  - `- (void)drawElevatedCard:(simd_float4)rect fill:(simd_float4)fill border:(simd_float4)border radius:(float)rad elevation:(float)elev dark:(BOOL)dark clip:(simd_float4)clip overlay:(BOOL)overlay;`
  - `- (void)drawRadialRing:(simd_float4)rect progress:(float)progress01 ringWidth:(float)rw trackColor:(simd_float4)track fillColor:(simd_float4)fill clip:(simd_float4)clip overlay:(BOOL)overlay;`
  - `- (void)drawLineFrom:(simd_float2)p0 to:(simd_float2)p1 color:(simd_float4)color thickness:(float)thick dashed:(float)dashPeriod flowSpeed:(float)flowSpeed overlay:(BOOL)overlay;`
  - `- (void)drawQuadBezierP0:(simd_float2)p0 p1:(simd_float2)p1 p2:(simd_float2)p2 color:(simd_float4)color thickness:(float)thick segments:(int)segs dashed:(float)dashPeriod flowSpeed:(float)flowSpeed overlay:(BOOL)overlay;`
  - `- (void)drawRipplePool:(const MfRipplePool *)pool overlay:(BOOL)overlay;`
  - `- (void)drawParticlePool:(const MfParticlePool *)pool overlay:(BOOL)overlay;`
- **Retina CoreText O(1) LRU Text**:
  - `- (float)measureTextWidth:(const char *)utf8 font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold;`
  - `- (void)drawText:(const char *)utf8 x:(float)x y:(float)y align:(MfTextAlign)align font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold color:(simd_float4)color alpha:(float)alpha clip:(simd_float4)clip overlay:(BOOL)overlay;`
  - `- (void)drawTextClipped:(const char *)utf8 x:(float)x y:(float)y maxWidth:(float)maxW font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold color:(simd_float4)color alpha:(float)alpha overlay:(BOOL)overlay;`
- **Visual Regression Testing**:
  - `- (BOOL)renderSnapshotToPng:(NSString *)pngPath width:(int)ptW height:(int)ptH dt:(float)dt time:(double)nowSec;`

---

## 10. Immediate-Mode Native UI Kit (`include/mf_ui.h` / `src/mf_ui.m`)

### Constants, Theme & C Helpers
- Capacity constants: `MF_UI_MAX_WIDGET_STATES` (`512`), `MF_UI_WIDGET_HASH_SIZE` (`1024`), `MF_UI_MAX_SCROLL_STATES` (`32`), `MF_UI_MAX_TOASTS` (`4`).
- Theme: `MfTheme mf_theme_light(uint32_t accent_hex);`, `MfTheme mf_theme_dark(uint32_t accent_hex);`
- Oklab color mix: `simd_float4 mf_ui_color_mix(simd_float4 a, simd_float4 b, float t);`
- Fuzzy search: `int mf_ui_fuzzy_match(const char *query, const char *candidate);` (`0` = no match, `> 0` = relevance score)
- Row helper: `simd_float4 mf_virtual_list_row_rect(const MfVirtualListInfo *list, uint32_t row_idx);`

### `MFUICtx` Lifecycle & Input Routing
- `- (instancetype)initWithMetalContext:(MFMetalContext *)gfx;`
- `- (void)beginFrameWithDt:(float)dt;` / `- (void)endFrame;`
- `- (void)syncOsAccessibilityPrefs;` / `- (void)announce:(const char *)utf8;`
- `- (void)onMouseDownAt:(NSPoint)pt;` / `onMouseDraggedAt:` / `onMouseUpAt:` / `onMouseMovedAt:`
- `- (void)onScrollDeltaY:(CGFloat)deltaY at:(NSPoint)pt;` / `- (void)onScrollDeltaX:(CGFloat)deltaX deltaY:(CGFloat)deltaY at:(NSPoint)pt;`
- `- (void)onKeyDown:(NSEvent *)event;`

### Interactive Controls
- `- (BOOL)button:(const char *)label rect:(simd_float4)rect variant:(MfButtonVariant)variant;`
- `- (BOOL)toggle:(const char *)label id:(const char *)wid rect:(simd_float4)rect value:(BOOL *)val;`
- `- (BOOL)slider:(const char *)label id:(const char *)wid rect:(simd_float4)rect value:(float *)val min:(float)minV max:(float)maxV format:(const char *)fmt;`
- `- (BOOL)segmentedControl:(const char *)wid rect:(simd_float4)rect labels:(const char *const *)labels count:(int)count selected:(int *)selected;`
- `- (BOOL)accordionHeader:(const char *)title id:(const char *)wid rect:(simd_float4)rect expanded:(BOOL *)expanded animProgress:(float *)outProgress01;`
- `- (BOOL)dropdownButton:(const char *)label id:(const char *)wid rect:(simd_float4)rect items:(NSArray<NSString *> *)items selectedIndex:(int *)selectedIdx inView:(NSView *)view;`
- `- (BOOL)textInput:(const char *)placeholder id:(const char *)wid rect:(simd_float4)rect state:(MfTextInputState *)st;`

### Data Display, Oscilloscope & Live PerfHUD
- `- (void)badge:(const char *)label x:(float)x y:(float)y colorHex:(uint32_t)hex;`
- `- (void)progressBar:(simd_float4)rect progress:(float)p01 shimmer:(BOOL)shimmer color:(simd_float4)col;`
- `- (void)radialProgress:(simd_float4)rect progress:(float)p01 label:(const char *)label color:(simd_float4)col;`
- `- (void)sparkline:(simd_float4)rect values:(const float *)vals count:(int)count color:(simd_float4)col fillArea:(BOOL)fillArea;`
- `- (void)barChart:(simd_float4)rect values:(const float *)vals labels:(const char *const *)labels count:(int)count color:(simd_float4)col;`
- `- (void)oscilloscope:(simd_float4)rect title:(const char *)title color:(simd_float4)color;`
- `- (void)perfHud:(simd_float4)rect profiler:(const MfFrameProfiler *)profiler stats:(MFMetalStats)stats;`

### v2.0 Containers, Virtualization, Split Panes & Overlays
- **Hardware-Clipped ScrollArea**:
  - `- (MfScrollAreaInfo)beginScrollArea:(const char *)wid rect:(simd_float4)viewport contentSize:(simd_float2)contentSize state:(MfScrollView *)state;`
  - `- (void)endScrollArea;`
- **O(1) Virtualized List (100K–1M+ rows)**:
  - `- (MfVirtualListInfo)beginVirtualList:(const char *)wid rect:(simd_float4)viewport rowHeight:(float)rowHeight totalCount:(uint32_t)totalCount overscan:(uint32_t)overscan state:(MfScrollView *)state;`
  - `- (MfVirtualRowResult)virtualListRow:(const MfVirtualListInfo *)list index:(uint32_t)rowIndex selected:(int32_t *)selectedIndex label:(const char *)a11yLabel;`
  - `- (void)endVirtualList;`
- **Interactive Split-Pane Divider**:
  - `- (MfSplitPaneResult)splitDivider:(const char *)wid outer:(MfRect)outer ratio:(float *)ratio minA:(float)minA minB:(float)minB thickness:(float)dividerThickness horizontal:(BOOL)horizontal;`
- **Spotlight-Style `⌘K` Command Palette**:
  - `- (BOOL)beginCommandPalette:(const char *)wid open:(BOOL *)open state:(MfCommandPaletteState *)state items:(const MfCommandItem *)items count:(int)count outExecutedIndex:(int *)outExecutedIndex;`
  - `- (void)endCommandPalette;`
- **Cards, Drawers, Modals, Toasts & Tooltips**:
  - `- (void)card:(simd_float4)rect title:(const char *)title elevation:(float)elev;`
  - `- (float)beginDrawer:(const char *)wid open:(BOOL *)open width:(float)width fromRight:(BOOL)fromRight;` / `- (void)endDrawer;`
  - `- (BOOL)beginModal:(const char *)wid open:(BOOL *)open size:(simd_float2)size title:(const char *)title outRect:(simd_float4 *)outRect;` / `- (void)endModal;`
  - `- (void)pushToast:(const char *)message accentHex:(uint32_t)hex duration:(float)sec;` / `- (void)drawToasts;`
  - `- (void)setTooltip:(const char *)text forRect:(simd_float4)rect;` / `- (void)drawActiveTooltip;`
