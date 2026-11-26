# MetalForge API Reference

## 1. Animation Engine (`include/mf_anim.h` / `src/anim.zig`)

| Symbol (C-ABI / Zig) | Purpose |
|---|---|
| `mf_spring_critical_step` / `anim.springCriticalStep` | Exact closed-form $\zeta = 1$ spring step |
| `mf_spring_step` / `anim.springStep` | General analytical spring ($\zeta < 1$, $= 1$, $> 1$) |
| `mf_spring2d_step` / `anim.spring2DStep` | SIMD `@Vector(2, f32)` 2D spring step |
| `mf_scroll_init`, `mf_scroll_impulse`, `mf_scroll_step`, `mf_rubber_band` | Exponential decay + rubber-band overscroll physics |
| `mf_ease`, `mf_cubic_bezier`, `mf_catmull_rom`, `mf_stagger_progress` | 12 easing curves, Newton-Raphson CSS Bezier, splines, stagger |
| `mf_timeline_init`, `mf_timeline_start`, `mf_timeline_start_loop`, `mf_timeline_tick` | Bounded 64-slot keyframe tween timeline |
| `mf_shake_trigger`, `mf_shake_step` | Trauma-squared sinusoidal micro-shake |
| `mf_ripples_init`, `mf_ripples_spawn`, `mf_ripples_step` | Bounded 16-slot expanding ring ripple pool |
| `mf_particles_init`, `mf_particles_burst`, `mf_particles_confetti`, `mf_particles_step` | Bounded 256-slot gravity/drag GPU particle simulator |

## 2. Full UTF-8 & BiDi Engine (`include/mf_utf8.h` / `src/utf8.zig`)

| Symbol (C-ABI / Zig) | Purpose |
|---|---|
| `mf_utf8_analyze` / `utf8.analyze` | Returns `MfScriptInfo` (`has_arabic`, `has_rtl`, `rtl_dominant`, `has_combining_marks`, `has_emoji`, codepoints & clusters) |
| `mf_utf8_prev_cluster` / `utf8.prevCluster` | Cluster-safe step backward (preserves multi-byte UTF-8, Harakat, ZWJ Emoji) |
| `mf_utf8_next_cluster` / `utf8.nextCluster` | Cluster-safe step forward |
| `mf_utf8_truncate_clusters` / `utf8.truncateClusters` | Truncates to $N$ grapheme clusters with `…` (`U+2026`) |
| `mf_utf8_bidi_isolate` / `utf8.bidiIsolate` | Wraps text in Unicode FSI (`U+2068`) / PDI (`U+2069`) for safe mixed menus |

## 3. Memory, Concurrency & Comptime (`mf_memory.h`, `mf_concurrent.h`, `memory.zig`, `concurrent.zig`, `comptime_kit.zig`)

| Symbol (C-ABI / Zig) | Purpose |
|---|---|
| `mf_frame_arena_init/swap/alloc/mark/rewind/peak` / `memory.FrameArena` | Double-buffered ping-pong arena with 64-byte alignment + `std.mem.Allocator` |
| `memory.FixedPool(T, cap)` | Comptime-generic generational handle object pool (prevents ABA / use-after-free) |
| `mf_event_ring_create/push/pop/len` / `concurrent.SpscRing(T, N)` | Wait-free 64-byte cache-line-padded SPSC ring buffer |
| `concurrent.TripleBuffer(T)` | Wait-free zero-tearing snapshot handoff to 120Hz render thread |
| `mf_jobpool_create/submit/wait_idle/destroy` / `concurrent.JobPool` | Persistent `std.Thread` worker pool with bounded circular queue |
| `mf_ease_fast` / `comptime_kit.EASING_LUT` | Compile-time baked `[12][257]f32` $O(1)$ easing lookup table |
| `mf_spring_batch_step` / `comptime_kit.stepSpringBatch` | 4-wide ARM64 NEON SIMD `@Vector(4, f32)` analytical spring batch stepper |
| `comptime_kit.contrastRatio` | Compile-time WCAG luminance & contrast enforcement |

## 4. Accessibility, Declarative Layout & macOS Platform (`mf_a11y.h`, `mf_layout.h`, `mf_platform.h`)

| Symbol (C-ABI / Zig) | Purpose |
|---|---|
| `mf_a11y_init/begin_frame/push_node/focus_next/focus_prev/hit_test` / `a11y.Tree` | Bounded 256-node VoiceOver tree & keyboard focus traversal |
| `mf_a11y_query_os_prefs`, `mf_a11y_announce` | OS Reduced Motion / High Contrast / VoiceOver query & live screen-reader announcements |
| `mf_rect_split_*`, `mf_layout_hstack`, `mf_layout_vstack`, `mf_layout_grid_cell` | Declarative zero-allocation Flexbox & Grid layout |
| `layout.UndoStack(T, cap)` | Comptime-generic bounded Undo/Redo command snapshot ring |
| `mf_clipboard_set`, `mf_clipboard_get` | Full UTF-8 macOS `NSPasteboard` clipboard |
| `mf_haptic_perform` | Force Touch Trackpad tactile feedback (`GENERIC`, `ALIGNMENT`, `LEVEL_CHANGE`) |
| `mf_os_is_dark_mode`, `mf_file_write_atomic`, `mf_dialog_open_file`, `mf_dialog_save_file` | System appearance sync, crash-safe atomic persistence, native Open/Save panels |

## 5. Adaptive Math & Memory (`include/mf_math.h` / `src/math.zig`)

| Symbol (C-ABI / Zig) | Purpose |
|---|---|
| `mf_arena_init`, `mf_arena_alloc`, `mf_arena_reset`, `mf_arena_destroy` | Cache-line aligned bump arena |
| `mf_kalman_init`, `mf_kalman_update`, `mf_kalman_stddev` | 1D Kalman filter with adaptive $3\sigma$ outlier gate |
| `mf_beta_init`, `mf_beta_observe`, `mf_beta_mean`, `mf_beta_lower_bound`, `mf_beta_info_gain_bits` | Online Bayesian Beta-Binomial & Information Gain |
| `mf_wls_fit` / `math.wlsFit` | Weighted Least Squares linear regression ($a, b, R^2$) |
| `mf_ring_init`, `mf_ring_push`, `mf_ring_mean`, `mf_ring_stddev`, `mf_ring_cv` | Bounded rolling signal stats & EWMA |
| `mf_utf8_to_utf32`, `mf_utf32_to_utf8`, `mf_fnv1a` | Resilient Unicode codec & 64-bit FNV-1a hash |

## 4. Procedural CoreAudio (`include/mf_audio.h` / `src/audio.zig`)

- `mf_audio_init()`, `mf_audio_shutdown()`, `mf_audio_set_master_gain(float)`, `mf_audio_set_muted(bool)`
- `mf_audio_play(MfSfxPreset, float pitch_scale, float stereo_pan)` — 9 presets (`MF_SFX_TACTILE`, `CLICKY`, `LINEAR`, `UI_TICK`, `TOGGLE_ON`, `TOGGLE_OFF`, `ERROR_THUD`, `SUCCESS_CHIME`, `SWOOSH`)
- `mf_audio_play_tone(f_start, f_end, duration, gain, pan, delay)`
- `mf_audio_render_offline(out_l, out_r, frames)` — deterministic headless rendering for tests

## 5. Metal GPU Context (`include/mf_metal.h` / `src/mf_metal.m`)

- **Materials**: `MF_MAT_FLAT`, `GRADIENT_V`, `GRADIENT_H`, `BEVEL_KEY`, `ALUMINUM`, `GLASS`, `HALO_PULSE`, `SHADOW`, `RADIAL_RING`, `SHIMMER`
- **Drawing**: `drawRect:style:clip:overlay:`, `drawRoundedRect:...`, `drawElevatedCard:...`, `drawRadialRing:...`, `drawLineFrom:to:...`, `drawQuadBezierP0:p1:p2:...`, `drawRipplePool:overlay:`, `drawParticlePool:overlay:`
- **Text**: `measureTextWidth:...`, `drawText:...`, `drawTextClipped:...`
- **Testing**: `renderSnapshotToPng:width:height:dt:time:`

## 6. Immediate-Mode Native UI (`include/mf_ui.h` / `src/mf_ui.m`)

- **Theme**: `mf_theme_light(accent_hex)`, `mf_theme_dark(accent_hex)`
- **Controls**: `button:rect:variant:`, `toggle:id:rect:value:`, `slider:id:rect:value:min:max:format:`, `segmentedControl:rect:labels:count:selected:`, `accordionHeader:id:rect:expanded:animProgress:`, `dropdownButton:id:rect:items:selectedIndex:inView:`, `textInput:id:rect:state:`
- **Display**: `badge:x:y:colorHex:`, `progressBar:progress:shimmer:color:`, `radialProgress:progress:label:color:`, `sparkline:values:count:color:fillArea:`, `barChart:values:labels:count:color:`, `card:title:elevation:`
- **Overlays**: `beginDrawer:open:width:fromRight:` / `endDrawer`, `beginModal:open:size:title:outRect:` / `endModal`, `pushToast:accentHex:duration:`, `setTooltip:forRect:`
