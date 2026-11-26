# MetalForge v3.0 API Reference

Include the umbrella header `#include "metalforge.h"` (or `#import "metalforge.h"` in Objective-C to also include `mf_metal.h` and `mf_ui.h`), or import the native Zig module `const mf = @import("metalforge");`.

---

## 1. Zero-Allocation 2-Pass CSS Flexbox (`include/mf_flexbox.h` / `src/flexbox.zig`)

Strictly bounded, zero-malloc flat 2-pass CSS Flexbox constraint layout engine with intrinsic measurement callbacks, Retina pixel snapping, and deepest-node hit testing.

### Constants & Enums
- `MF_FLEX_MAX_NODES` (`2048`), `MF_FLEX_INVALID` (`0xFFFFFFFFu`), `MF_FLEX_AUTO` (`-1.0f`)
- `MfFlexDirection` (Zig: `flexbox.Direction`): `MF_FLEX_ROW` (`0`), `MF_FLEX_COLUMN` (`1`), `MF_FLEX_ROW_REVERSE` (`2`), `MF_FLEX_COLUMN_REVERSE` (`3`)
- `MfFlexWrap` (Zig: `flexbox.Wrap`): `MF_FLEX_NO_WRAP` (`0`), `MF_FLEX_WRAP` (`1`)
- `MfFlexJustify` (Zig: `flexbox.Justify`): `MF_FLEX_JUSTIFY_START` (`0`), `MF_FLEX_JUSTIFY_CENTER` (`1`), `MF_FLEX_JUSTIFY_END` (`2`), `MF_FLEX_JUSTIFY_SPACE_BETWEEN` (`3`), `MF_FLEX_JUSTIFY_SPACE_AROUND` (`4`), `MF_FLEX_JUSTIFY_SPACE_EVENLY` (`5`)
- `MfFlexAlign` (Zig: `flexbox.Align`): `MF_FLEX_ALIGN_STRETCH` (`0`), `MF_FLEX_ALIGN_START` (`1`), `MF_FLEX_ALIGN_CENTER` (`2`), `MF_FLEX_ALIGN_END` (`3`), `MF_FLEX_ALIGN_AUTO` (`4`)

### Types & Callbacks
- `typedef void (*MfFlexMeasureFn)(uint32_t node_id, float avail_w, float avail_h, void *ctx, float *out_w, float *out_h);` (`avail_w` / `avail_h < 0.0f` means unconstrained along that axis)
- `MfFlexStyle` (Zig: `flexbox.FlexStyle`): `direction`, `wrap`, `justify_content`, `align_items`, `align_self`, `width`, `height`, `min_w`, `min_h`, `max_w`, `max_h`, `flex_grow`, `flex_shrink`, `flex_basis`, `padding[4]` (`[top, right, bottom, left]`), `margin[4]`, `row_gap`, `col_gap`, `aspect_ratio`, `measure_fn`, `measure_ctx`, `user_id`
- `MfFlexTree` (Zig: `flexbox.FlexTree`): flat 2,048-node tree containing `styles`, `rects`, `intrinsic_w`/`intrinsic_h`, intrusive `u16` tree links, zero-alloc pass scratch arrays, `node_count`, `solve_epoch`, `last_visited_count`, and `backing_scale`

### Functions
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `MfFlexStyle mf_flex_style_default(void)` | `FlexStyle.default` | CSS-default style (`auto` width/height/basis, `flex_shrink=1`, `align_items=STRETCH`, `align_self=AUTO`) |
| `void mf_flex_init(MfFlexTree *tree)` | `FlexTree.init` | Zero-initialize a `MfFlexTree` |
| `void mf_flex_reset(MfFlexTree *tree)` | `FlexTree.reset` | $O(1)$ reset for a new layout pass (zero heap allocations) |
| `void mf_flex_set_backing_scale(MfFlexTree *tree, float backing_scale)` | `FlexTree.setBackingScale` | Configure default Retina pixel-snapping scale (`0` disables, `2.0` = 2x Retina) |
| `uint32_t mf_flex_add_node(MfFlexTree *tree, uint32_t parent_id, const MfFlexStyle *style)` | `FlexTree.addNode` | Add node under `parent_id` (`MF_FLEX_INVALID` for root/detached); returns `node_id` or `MF_FLEX_INVALID` |
| `bool mf_flex_set_style(MfFlexTree *tree, uint32_t node_id, const MfFlexStyle *style)` | `FlexTree.setStyle` | Update an existing node's style (`false` if out of range) |
| `bool mf_flex_append_child(MfFlexTree *tree, uint32_t parent_id, uint32_t child_id)` | `FlexTree.appendChild` | Attach detached `child_id` as last child of `parent_id` (cycle-guarded) |
| `void mf_flex_solve(MfFlexTree *tree, uint32_t root_id, float avail_w, float avail_h)` | `FlexTree.solve` | Run 2-pass Flexbox constraint solver rooted at `root_id` within `(avail_w, avail_h)` |
| `void mf_flex_solve_ex(MfFlexTree *tree, uint32_t root_id, float origin_x, float origin_y, float avail_w, float avail_h, float backing_scale)` | `FlexTree.solveEx` | Extended 2-pass solver with explicit root origin and per-solve Retina `backing_scale` override |
| `MfRect mf_flex_get_rect(const MfFlexTree *tree, uint32_t node_id)` | `FlexTree.getRect` | Query computed absolute rect for `node_id` (zero rect if invalid) |
| `uint32_t mf_flex_node_count(const MfFlexTree *tree)` | `FlexTree.node_count` | Number of allocated nodes in the tree |
| `uint32_t mf_flex_hit_test(const MfFlexTree *tree, uint32_t root_id, float x, float y)` | `FlexTree.hitTest` | Deepest-node hit test in last solved tree (`MF_FLEX_INVALID` on miss) |

---

## 2. Reactive Signal DAG & Chord Keymap (`include/mf_reactive.h` / `src/reactive.zig`)

### Part 1: Zero-Allocation Reactive Signal Graph (`MfSignalStore`)

#### Constants, Enums & Types
- `MF_SIGNAL_MAX` (`256`), `MF_SIGNAL_MAX_OBSERVERS` (`64`), `MF_SIGNAL_BYTES_CAP` (`64`), `MF_SIGNAL_BITSET_WORDS` (`4`), `MF_OBSERVER_INVALID` (`0xFFFFFFFFu`), `MF_SIGNAL_INVALID` (`{ 0xFFFFu, 0u }`)
- `MfSignalId` (`uint16_t index; uint16_t gen;` — `gen == 0` is invalid)
- `MfSignalKind` (Zig: `reactive.SignalKind`): `MF_SIG_NONE` (`0`), `MF_SIG_I64` (`1`), `MF_SIG_U64` (`2`), `MF_SIG_F32` (`3`), `MF_SIG_F64` (`4`), `MF_SIG_BOOL` (`5`), `MF_SIG_BYTES` (`6`)
- `MfSignalValue` (`kind`, `byte_len`, `data.{i64_val, u64_val, f32_val, f64_val, bool_val, bytes[64]}`)
- Callbacks:
  - `typedef MfSignalValue (*MfSignalComputeFn)(const struct MfSignalStore *store, MfSignalId self_id, void *ctx);`
  - `typedef void (*MfSignalObserverFn)(struct MfSignalStore *store, MfSignalId signal_id, const MfSignalValue *value, void *ctx);`
  - `typedef void (*MfSignalWakeFn)(uint64_t dirty_generation, void *ctx);`
- `MfSignalObserver` (`target`, `handle`, `callback`, `ctx`, `active`), `MfSignalStore` (Zig: `reactive.SignalStore`)

#### Signal Functions
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `void mf_signal_store_init(MfSignalStore *store)` | `SignalStore.init` | Zero-initialize 256-slot reactive signal store |
| `void mf_signal_set_wake_cb(MfSignalStore *store, MfSignalWakeFn wake_cb, void *ctx)` | `SignalStore.setWakeCb` | Register immediate wake callback fired on mutation (0% idle event loops) |
| `MfSignalId mf_signal_create(MfSignalStore *store, MfSignalValue initial)` | `SignalStore.create` | Create signal with generic `MfSignalValue` |
| `MfSignalId mf_signal_create_i64(MfSignalStore *store, int64_t initial)` | `SignalStore.create` + `.fromI64` | Create `int64_t` signal |
| `MfSignalId mf_signal_create_u64(MfSignalStore *store, uint64_t initial)` | `SignalStore.create` + `.fromU64` | Create `uint64_t` signal |
| `MfSignalId mf_signal_create_f32(MfSignalStore *store, float initial)` | `SignalStore.create` + `.fromF32` | Create `float` signal |
| `MfSignalId mf_signal_create_f64(MfSignalStore *store, double initial)` | `SignalStore.create` + `.fromF64` | Create `double` signal |
| `MfSignalId mf_signal_create_bool(MfSignalStore *store, bool initial)` | `SignalStore.create` + `.fromBool` | Create `bool` signal |
| `MfSignalId mf_signal_create_bytes(MfSignalStore *store, const void *data, size_t len)` | `SignalStore.create` + `.fromBytes` | Create inline byte-blob signal (up to 64 bytes) |
| `MfSignalId mf_signal_create_computed(MfSignalStore *store, MfSignalComputeFn compute_fn, void *ctx)` | `SignalStore.createComputed` | Create derived signal evaluated topologically during `flush` |
| `bool mf_signal_destroy(MfSignalStore *store, MfSignalId id)` | `SignalStore.destroy` | Destroy signal, bump generation, clear dependency edges & observers |
| `bool mf_signal_is_valid(const MfSignalStore *store, MfSignalId id)` | `SignalStore.isValid` | Check whether generational handle is live |
| `bool mf_signal_set(MfSignalStore *store, MfSignalId id, MfSignalValue value)` | `SignalStore.set` | Set value (no-op if equal; returns `true` if mutated & invokes `wake_cb`) |
| `bool mf_signal_set_i64(MfSignalStore *store, MfSignalId id, int64_t v)` | `SignalStore.set` | Typed `int64_t` setter |
| `bool mf_signal_set_u64(MfSignalStore *store, MfSignalId id, uint64_t v)` | `SignalStore.set` | Typed `uint64_t` setter |
| `bool mf_signal_set_f32(MfSignalStore *store, MfSignalId id, float v)` | `SignalStore.set` | Typed `float` setter |
| `bool mf_signal_set_f64(MfSignalStore *store, MfSignalId id, double v)` | `SignalStore.set` | Typed `double` setter |
| `bool mf_signal_set_bool(MfSignalStore *store, MfSignalId id, bool v)` | `SignalStore.set` | Typed `bool` setter |
| `bool mf_signal_set_bytes(MfSignalStore *store, MfSignalId id, const void *data, size_t len)` | `SignalStore.set` | Typed inline bytes setter (up to `MF_SIGNAL_BYTES_CAP`) |
| `bool mf_signal_get(const MfSignalStore *store, MfSignalId id, MfSignalValue *out_value)` | `SignalStore.get` | Read generic `MfSignalValue` (`false` if invalid) |
| `int64_t mf_signal_get_i64(const MfSignalStore *store, MfSignalId id, int64_t fallback)` | `SignalStore.get` | Typed `int64_t` getter with fallback |
| `uint64_t mf_signal_get_u64(const MfSignalStore *store, MfSignalId id, uint64_t fallback)` | `SignalStore.get` | Typed `uint64_t` getter with fallback |
| `float mf_signal_get_f32(const MfSignalStore *store, MfSignalId id, float fallback)` | `SignalStore.get` | Typed `float` getter with fallback |
| `double mf_signal_get_f64(const MfSignalStore *store, MfSignalId id, double fallback)` | `SignalStore.get` | Typed `double` getter with fallback |
| `bool mf_signal_get_bool(const MfSignalStore *store, MfSignalId id, bool fallback)` | `SignalStore.get` | Typed `bool` getter with fallback |
| `size_t mf_signal_get_bytes(const MfSignalStore *store, MfSignalId id, void *out_buf, size_t cap)` | `SignalStore.get` | Copy inline bytes into `out_buf`; returns bytes copied |
| `uint64_t mf_signal_version(const MfSignalStore *store, MfSignalId id)` | `SignalStore.version` | Monotonic per-signal mutation counter (`0` if invalid) |
| `bool mf_signal_is_dirty(const MfSignalStore *store, MfSignalId id)` | `SignalStore.isDirty` | Query whether signal is pending flush |
| `bool mf_signal_has_dirty(const MfSignalStore *store)` | `SignalStore.hasDirty` | Query whether any signal in store is dirty |
| `uint64_t mf_signal_dirty_generation(const MfSignalStore *store)` | `SignalStore.dirty_generation` | Global store mutation generation counter |
| `bool mf_signal_mark_dirty(MfSignalStore *store, MfSignalId id)` | `SignalStore.markDirty` | Force-mark a signal dirty and trigger `wake_cb` |
| `bool mf_signal_add_dep(MfSignalStore *store, MfSignalId derived_id, MfSignalId source_id)` | `SignalStore.addDep` | Register DAG edge `source_id -> derived_id` (`false` if cycle or invalid) |
| `bool mf_signal_remove_dep(MfSignalStore *store, MfSignalId derived_id, MfSignalId source_id)` | `SignalStore.removeDep` | Remove DAG edge `source_id -> derived_id` |
| `uint32_t mf_signal_subscribe(MfSignalStore *store, MfSignalId id, MfSignalObserverFn cb, void *ctx)` | `SignalStore.subscribe` | Subscribe observer to signal; returns handle or `MF_OBSERVER_INVALID` |
| `bool mf_signal_unsubscribe(MfSignalStore *store, uint32_t observer_handle)` | `SignalStore.unsubscribe` | Remove observer subscription by handle |
| `uint32_t mf_signal_flush(MfSignalStore *store)` | `SignalStore.flush` | Evaluate dirty derived signals topologically & fire observers; returns flushed count |

### Part 2: Context-Scoped Hierarchical Chord Keymap (`MfKeymap`)

#### Constants, Modifiers, Keycodes & Types
- Capacity & defaults: `MF_KEYMAP_MAX_BINDINGS` (`256`), `MF_KEYMAP_CONTEXT_MAX` (`32`), `MF_KEYMAP_LABEL_MAX` (`64`), `MF_KEYMAP_DEFAULT_TIMEOUT_MS` (`1200u`)
- Modifier bitmask (macOS HIG symbol order `⌃ ⌥ ⇧ ⌘`): `MF_MOD_NONE` (`0u`), `MF_MOD_SHIFT` (`1u << 0`), `MF_MOD_CTRL` (`1u << 1`), `MF_MOD_ALT` (`1u << 2`), `MF_MOD_CMD` (`1u << 3`)
- Named keycodes (printable ASCII `0x20..0x7E` passed directly, e.g. `'K'`, `'S'`, `'/'`): `MF_KEY_NONE`, `MF_KEY_ENTER`, `MF_KEY_ESCAPE`, `MF_KEY_TAB`, `MF_KEY_BACKSPACE`, `MF_KEY_DELETE`, `MF_KEY_SPACE`, `MF_KEY_UP`, `MF_KEY_DOWN`, `MF_KEY_LEFT`, `MF_KEY_RIGHT`, `MF_KEY_HOME`, `MF_KEY_END`, `MF_KEY_PAGE_UP`, `MF_KEY_PAGE_DOWN`, `MF_KEY_F1` .. `MF_KEY_F12`
- Types: `MfKeyStroke` (`keycode`, `modifiers`), `MfKeyBinding` (`context[32]`, `label[64]`, `first`, `second`, `action_id`, `has_second`), `MfKeymapDispatchResult` (`MF_KEYMAP_NO_MATCH = 0`, `MF_KEYMAP_MATCHED = 1`, `MF_KEYMAP_PENDING_CHORD = 2`), `MfKeymap` (Zig: `reactive.Keymap`)

#### Keymap Functions
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `void mf_keymap_init(MfKeymap *km)` | `Keymap.init` | Initialize keymap with default 1200ms chord timeout |
| `void mf_keymap_set_timeout(MfKeymap *km, uint64_t timeout_ms)` | `Keymap.setTimeout` | Set chord timeout duration in milliseconds |
| `bool mf_keymap_bind(MfKeymap *km, const char *context, MfKeyStroke first, MfKeyStroke second, bool has_second, uint32_t action_id, const char *label)` | `Keymap.bind` | Register single-stroke or 2-stroke chord binding under `context` |
| `bool mf_keymap_bind_single(MfKeymap *km, const char *context, MfKeyStroke stroke, uint32_t action_id, const char *label)` | `Keymap.bind` | Convenience wrapper for a single-stroke binding |
| `bool mf_keymap_bind_chord(MfKeymap *km, const char *context, MfKeyStroke first, MfKeyStroke second, uint32_t action_id, const char *label)` | `Keymap.bind` | Convenience wrapper for a 2-stroke chord binding (e.g., `⌘K ⌘S`) |
| `uint32_t mf_keymap_unbind(MfKeymap *km, uint32_t action_id)` | `Keymap.unbind` | Remove all bindings matching `action_id`; returns count removed |
| `void mf_keymap_cancel_pending(MfKeymap *km)` | `Keymap.cancelPending` | Abort any active pending chord prefix |
| `bool mf_keymap_is_pending(const MfKeymap *km, uint64_t now_ms)` | `Keymap.isPending` | Query whether a chord prefix is pending and unexpired at `now_ms` |
| `MfKeymapDispatchResult mf_keymap_dispatch(MfKeymap *km, const char *active_context, MfKeyStroke stroke, uint64_t now_ms, uint32_t *out_action_id)` | `Keymap.dispatch` | Match stroke with automatic timeout & specificity (`specific > parent > "global"`) |
| `const MfKeyBinding *mf_keymap_find_binding(const MfKeymap *km, uint32_t action_id, const char *active_context)` | `Keymap.findBinding` | Lookup highest-specificity binding for `action_id` (e.g., for Command Palette hints) |
| `size_t mf_keymap_format_stroke(MfKeyStroke stroke, char *out_buf, size_t cap)` | `reactive.formatStroke` | Format single stroke as macOS HIG UTF-8 string (e.g., `"⌃⇧P"`), NUL-terminated |
| `size_t mf_keymap_format_chord(MfKeyStroke first, MfKeyStroke second, bool has_second, char *out_buf, size_t cap)` | `reactive.formatChord` | Format single stroke or 2-stroke chord (e.g., `"⌘K ⌘S"`), NUL-terminated |

---

## 3. Gap-Buffer Text Engine & Syntax Highlighter (`include/mf_text_buffer.h` / `src/text_buffer.zig`)

Strictly bounded Gap Buffer with zero per-keystroke heap allocations, incremental + 16-byte NEON line-start index, grapheme-cluster-safe editing, coalescing circular Undo/Redo ring, bracket matching, diagnostic spans, and a zero-alloc 5-language single-pass syntax highlighter.

### Constants, Enums & Types
- `MF_TEXTBUF_DEFAULT_CAPACITY` (`4 MiB`), `MF_TEXTBUF_MAX_DIAGNOSTICS` (`128u`), `MF_DIAG_MSG_MAX` (`128u`)
- `MfNavAction` (Zig: `text_buffer.NavAction`): `MF_NAV_LEFT`, `MF_NAV_RIGHT`, `MF_NAV_WORD_LEFT`, `MF_NAV_WORD_RIGHT`, `MF_NAV_UP`, `MF_NAV_DOWN`, `MF_NAV_LINE_START`, `MF_NAV_LINE_END`, `MF_NAV_DOC_START`, `MF_NAV_DOC_END`, `MF_NAV_SELECT_ALL`
- `MfSyntaxLang` (Zig: `text_buffer.SyntaxLang`): `MF_LANG_PLAIN`, `MF_LANG_ZIG`, `MF_LANG_C_OBJC`, `MF_LANG_JSON`, `MF_LANG_MARKDOWN`
- `MfTokenKind` (Zig: `text_buffer.TokenKind`): `MF_TOK_PLAIN`, `MF_TOK_KEYWORD`, `MF_TOK_TYPE`, `MF_TOK_STRING`, `MF_TOK_NUMBER`, `MF_TOK_COMMENT`, `MF_TOK_PREPROC`, `MF_TOK_FUNCTION`, `MF_TOK_OPERATOR`, `MF_TOK_PUNCTUATION`, `MF_TOK_HEADING`, `MF_TOK_EMPHASIS`
- `MfDiagSeverity` (Zig: `text_buffer.DiagSeverity`): `MF_DIAG_INFO`, `MF_DIAG_WARNING`, `MF_DIAG_ERROR`
- Types: `MfTextBuffer` (opaque in C; Zig: `text_buffer.TextBuffer`), `MfSyntaxToken` (`start_byte`, `len_bytes`, `kind`), `MfDiagnostic` (`line`, `start_col`, `end_col`, `severity`, `msg[128]`), `MfBracketMatch` (`found`, `open_byte`, `close_byte`, `open_char`, `close_char`), `MfTextBufferState` (`byte_len`, `capacity`, `line_count`, `cursor_byte`, `anchor_byte`, `cursor_line`, `cursor_col`, `preferred_col`, `has_selection`, `can_undo`, `can_redo`)

### Lifecycle & Document Access
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `MfTextBuffer *mf_textbuf_create(size_t capacity_bytes)` | `TextBuffer.create` | Allocate bounded Gap Buffer (`NULL` if 0 or OOM) |
| `void mf_textbuf_destroy(MfTextBuffer *buf)` | `TextBuffer.destroy` | Destroy buffer (safe on `NULL`) |
| `void mf_textbuf_clear(MfTextBuffer *buf)` | `TextBuffer.clear` | Clear text, cursor, selection, and undo/redo history in $O(1)$ |
| `bool mf_textbuf_set_text(MfTextBuffer *buf, const char *utf8, size_t len)` | `TextBuffer.setText` | Replace entire document and reset cursor/undo (`false` if `len > capacity`) |
| `size_t mf_textbuf_len(const MfTextBuffer *buf)` | `TextBuffer.byte_len` | Logical document length in bytes |
| `size_t mf_textbuf_capacity(const MfTextBuffer *buf)` | `TextBuffer.capacity` | Bounded maximum byte capacity |
| `size_t mf_textbuf_copy_all(const MfTextBuffer *buf, char *out_buf, size_t out_cap)` | `TextBuffer.copyAllC` | Copy whole document (NUL-terminated if `out_cap > 0`); returns content bytes copied |
| `size_t mf_textbuf_copy_range(const MfTextBuffer *buf, size_t start_byte, size_t len, char *out_buf, size_t out_cap)` | `TextBuffer.copyRangeC` | Copy logical byte range `[start_byte, start_byte + len)` (NUL-terminated) |
| `MfTextBufferState mf_textbuf_state(MfTextBuffer *buf)` | `TextBuffer.state` | Snapshot cursor, selection, line count, and undo/redo availability |

### Incremental Line-Start Index
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `uint32_t mf_textbuf_line_count(MfTextBuffer *buf)` | `TextBuffer.lineCount` | Total line count (always $\ge 1$) |
| `bool mf_textbuf_line_range(MfTextBuffer *buf, uint32_t line_idx, size_t *out_start_byte, size_t *out_len_bytes)` | `TextBuffer.lineRange` | $O(1)$ byte start and length (excluding trailing `'\n'`) of `line_idx` |
| `bool mf_textbuf_byte_to_line_col(MfTextBuffer *buf, size_t byte_offset, uint32_t *out_line, uint32_t *out_col)` | `TextBuffer.byteToLineCol` | $O(\log L)$ mapping from logical byte offset to 0-based `(line, cluster_col)` |
| `size_t mf_textbuf_line_col_to_byte(MfTextBuffer *buf, uint32_t line, uint32_t col)` | `TextBuffer.lineColToByte` | Map 0-based `(line, cluster_col)` to valid UTF-8 cluster-boundary logical byte offset |
| `size_t mf_textbuf_copy_line(MfTextBuffer *buf, uint32_t line_idx, char *out_buf, size_t out_cap)` | `TextBuffer.copyLineC` | Copy line `line_idx` (excluding `'\n'`, NUL-terminated); returns bytes written |

### Cluster-Safe Editing, Selection, Navigation, Undo/Redo, Brackets & Diagnostics
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `size_t mf_textbuf_cursor_byte(const MfTextBuffer *buf)` | `TextBuffer.cursor` | Current cursor logical byte offset |
| `size_t mf_textbuf_anchor_byte(const MfTextBuffer *buf)` | `TextBuffer.anchor` | Current selection anchor logical byte offset |
| `uint32_t mf_textbuf_preferred_col(const MfTextBuffer *buf)` | `TextBuffer.preferred_col` | Sticky visual column preserved across vertical `UP`/`DOWN` movement |
| `bool mf_textbuf_has_selection(const MfTextBuffer *buf)` | — | `true` when `cursor != anchor` |
| `bool mf_textbuf_selection_range(const MfTextBuffer *buf, size_t *out_start, size_t *out_end)` | — | Ordered `[start, end)` selection byte range (`false` if no selection) |
| `void mf_textbuf_set_cursor(MfTextBuffer *buf, size_t byte_offset, bool extend_selection)` | `TextBuffer.setCursor` | Clamp & snap cursor to UTF-8 cluster boundary (optionally extending selection) |
| `bool mf_textbuf_insert(MfTextBuffer *buf, const char *utf8, size_t len)` | `TextBuffer.insert` | Insert UTF-8 at cursor (atomically replaces selection; `false` if capacity exceeded) |
| `bool mf_textbuf_backspace(MfTextBuffer *buf)` | `TextBuffer.backspace` | Delete selection, or delete one grapheme cluster backward |
| `bool mf_textbuf_delete_forward(MfTextBuffer *buf)` | `TextBuffer.deleteForward` | Delete selection, or delete one grapheme cluster forward |
| `bool mf_textbuf_delete_selection(MfTextBuffer *buf)` | `TextBuffer.deleteSelection` | Delete active selection (`true` if anything deleted) |
| `size_t mf_textbuf_copy_selection(const MfTextBuffer *buf, char *out_buf, size_t out_cap)` | `TextBuffer.copySelectionC` | Copy active selection into `out_buf` (NUL-terminated) |
| `void mf_textbuf_navigate(MfTextBuffer *buf, MfNavAction action, bool extend_selection)` | `TextBuffer.navigate` | Cluster-safe navigation (`LEFT`, `WORD_RIGHT`, `UP`/`DOWN`, `LINE_START/END`, `DOC_START/END`, `SELECT_ALL`) |
| `bool mf_textbuf_undo(MfTextBuffer *buf)` | `TextBuffer.undo` | Undo last edit group (`false` if undo stack empty) |
| `bool mf_textbuf_redo(MfTextBuffer *buf)` | `TextBuffer.redo` | Redo next edit group (`false` if redo stack empty) |
| `bool mf_textbuf_can_undo(const MfTextBuffer *buf)` | `TextBuffer.canUndo` | Query undo availability |
| `bool mf_textbuf_can_redo(const MfTextBuffer *buf)` | `TextBuffer.canRedo` | Query redo availability |
| `void mf_textbuf_break_undo_group(MfTextBuffer *buf)` | `TextBuffer.breakUndoGroup` | Force-close current single-char typing coalescing group |
| `MfBracketMatch mf_textbuf_match_bracket(const MfTextBuffer *buf, size_t byte_offset)` | `TextBuffer.matchBracket` | Find matching `()` / `{}` / `[]` bracket at or immediately before `byte_offset` |
| `bool mf_textbuf_find(const MfTextBuffer *buf, const char *needle, size_t needle_len, size_t start_byte, bool case_sensitive, size_t *out_match_byte)` | `TextBuffer.find` | Gap-aware substring search starting at `start_byte` |
| `uint32_t mf_textbuf_set_diagnostics(MfTextBuffer *buf, const MfDiagnostic *diags, uint32_t count)` | `TextBuffer.setDiagnostics` | Replace attached diagnostics (up to 128); returns count stored |
| `uint32_t mf_textbuf_get_diagnostics(const MfTextBuffer *buf, MfDiagnostic *out_diags, uint32_t max_count)` | `TextBuffer.getDiagnostics` | Copy up to `max_count` diagnostics (if `out_diags == NULL`, returns total count) |
| `uint32_t mf_textbuf_diagnostic_count(const MfTextBuffer *buf)` | `TextBuffer.diag_count` | Number of currently attached diagnostics |
| `void mf_textbuf_clear_diagnostics(MfTextBuffer *buf)` | `TextBuffer.clearDiagnostics` | Clear all attached diagnostics |

### Zero-Alloc Single-Pass Syntax Highlighter
| C-ABI Signature | Zig Symbol | Purpose |
|---|---|---|
| `uint32_t mf_syntax_tokenize_line(MfSyntaxLang lang, const char *line_utf8, size_t line_len, bool in_block_comment, MfSyntaxToken *out_tokens, uint32_t max_tokens, bool *out_block_comment)` | `text_buffer.tokenizeLine` | Tokenize one line into caller-provided `out_tokens` (0 allocs), propagating cross-line `/* ... */` / fenced ```` ``` ```` state via `in_block_comment` / `out_block_comment`; returns token count |

---

## 4. ARM64 NEON SIMD (`include/mf_simd.h` / `src/simd.zig`)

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

## 5. Telemetry & Memory Budgets (`include/mf_telemetry.h` / `src/telemetry.zig`)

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

## 6. Memory Allocators & Comptime Kit (`include/mf_memory.h` / `src/memory.zig`, `src/comptime_kit.zig`)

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

## 7. Concurrency (`include/mf_concurrent.h` / `src/concurrent.zig`)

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

## 8. Animation & Scroll Physics (`include/mf_anim.h` / `src/anim.zig`)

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

## 9. Rect Layout, Virtualization & Split Panes (`include/mf_layout.h` / `src/layout.zig`)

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
| `void mf_layout_hstack(MfRect bounds, const float *weights, int count, float gap, MfRect *out)` | `layout.hstack` | Zero-allocation weighted horizontal stack distribution |
| `void mf_layout_vstack(MfRect bounds, const float *weights, int count, float gap, MfRect *out)` | `layout.vstack` | Zero-allocation weighted vertical stack distribution |
| `MfRect mf_layout_grid_cell(MfRect bounds, int cols, int index, float row_height, float gap_x, float gap_y)` | `layout.gridCell` | Responsive N-column grid cell rect |
| `MfVirtualRange mf_layout_virtual_range(float viewport_h, float scroll_y, float row_h, uint32_t total_count, uint32_t overscan)` | `layout.virtualRange` | $O(1)$ overflow-safe (`f64`) visible row window for 1M+ rows |
| `MfSplitPaneResult mf_layout_split_pane(MfRect outer, float ratio, float min_a, float min_b, float divider_thickness, bool horizontal)` | `layout.splitPane` | Constrained horizontal or vertical split-pane geometry |
| — (Zig generic) | `layout.UndoStack(T, cap)` | Comptime-generic bounded Undo/Redo snapshot ring |

---

## 10. Procedural CoreAudio DSP (`include/mf_audio.h` / `src/audio.zig`, `src/mf_audio_mac.c`)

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

## 11. UTF-8, BiDi, Adaptive Math, Accessibility & macOS Platform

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

## 12. Metal GPU Context (`include/mf_metal.h` / `src/mf_metal.m`)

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
| `8` | `MF_MAT_RADIAL_RING` | GPU SDF circular progress arc (`extra.x` = progress `0..1`, `extra.y` = ring width) |
| `9` | `MF_MAT_SHIMMER` | Animated diagonal specular shimmer bar |
| `10` | `MF_MAT_AURORA` / `MF_SDF_AURORA` | 4-corner iridescent aurora mesh gradient + IGN micro-dither (`extra.x` = phase) |
| `11` | `MF_MAT_SPECTRUM_RING` / `MF_SDF_SPECTRUM_RING` | Concentric radial harmonic/sonar ring (`extra` = energy, phase, thickness, harmonics) |
| `12` | `MF_MAT_BLUEPRINT_GRID` / `MF_SDF_BLUEPRINT_GRID` | Analytic pixel-crisp CAD dot/crosshair/grid (`extra` = spacing, scrollX, scrollY, style) |
| `13` | `MF_MAT_BACKDROP_BLUR` / `MF_SDF_BACKDROP_BLUR` | Real-time half-res Dual-Kawase GPU backdrop blur (`extra.x` = blurStrength, `extra.y` = satBoost; 0.00ms when unused) |
| `14` | `MF_MAT_SQUIGGLE` / `MF_SDF_SQUIGGLE` | Analytical sine-wave diagnostic underline (`extra` = wavelength, amplitude, thickness, phase) |

### Telemetry & Helpers
- `MF_MAX_CLIP_STACK` (`16`), `mf_rgba(hex, a)`, `mf_no_clip()`
- `MFMetalStats`:
  - Timing & geometry: `lastGpuMs`, `lastCpuEncodeMs`, `sdfCount`, `overlaySdfCount`, `lineCount`, `particleCount`, `textQuadCount`, `drawCalls`, `culledCount`
  - CoreText BGRA8 LRU cache: `textCacheHits`, `textCacheMisses`, `textCacheEvictions`, `textCacheUsed`, `textCacheCap`
  - Frame arena: `frameArenaUsed`, `frameArenaPeak`
  - **2048×2048 R8 Glyph Atlas (v3.0)**: `atlasGlyphCount`, `atlasOccupancy`, `atlasHits`, `atlasMisses`, `atlasGlyphInstances`, `atlasDrawCalls`
- C helper: `MFMetalStats mf_metal_get_stats(MFMetalContext *ctx);`

### `MFMetalContext` Methods
- **Lifecycle**: `- (instancetype)initWithView:(MFMetalView *)view;`, `- (void)wake;`, `@property (readonly) MFMetalStats stats;`
- **Hardware Scissor & Rounded-Corner SDF Clipping Stack (v3.0)**:
  - `- (void)pushClipRect:(simd_float4)rect;`
  - `- (void)popClipRect;`
  - `- (void)pushRoundedClipRect:(simd_float4)rect radius:(float)radius;`
  - `- (void)popRoundedClipRect;`
  - `- (simd_float4)currentClipRect;`
  - `- (float)currentClipRadius;`
- **SDF, Dual-Kawase Backdrop Blur & Geometry Primitives**:
  - `- (void)drawRect:(simd_float4)rect style:(MfRectStyle)style clip:(simd_float4)clip overlay:(BOOL)overlay;`
  - `- (void)drawRoundedRect:(simd_float4)rect fill:(simd_float4)fill border:(simd_float4)border radius:(float)rad borderWidth:(float)bw clip:(simd_float4)clip overlay:(BOOL)overlay;`
  - `- (void)drawElevatedCard:(simd_float4)rect fill:(simd_float4)fill border:(simd_float4)border radius:(float)rad elevation:(float)elev dark:(BOOL)dark clip:(simd_float4)clip overlay:(BOOL)overlay;`
  - `- (void)drawRadialRing:(simd_float4)rect progress:(float)progress01 ringWidth:(float)rw trackColor:(simd_float4)track fillColor:(simd_float4)fill clip:(simd_float4)clip overlay:(BOOL)overlay;`
  - `- (void)drawBackdropBlurRect:(simd_float4)rect radius:(float)radius tint:(simd_float4)tint blurStrength:(float)blurStrength;`
  - `- (void)drawLineFrom:(simd_float2)p0 to:(simd_float2)p1 color:(simd_float4)color thickness:(float)thick dashed:(float)dashPeriod flowSpeed:(float)flowSpeed overlay:(BOOL)overlay;`
  - `- (void)drawQuadBezierP0:(simd_float2)p0 p1:(simd_float2)p1 p2:(simd_float2)p2 color:(simd_float4)color thickness:(float)thick segments:(int)segs dashed:(float)dashPeriod flowSpeed:(float)flowSpeed overlay:(BOOL)overlay;`
  - `- (void)drawRipplePool:(const MfRipplePool *)pool overlay:(BOOL)overlay;`
  - `- (void)drawParticlePool:(const MfParticlePool *)pool overlay:(BOOL)overlay;`
- **Hybrid Instanced Glyph Atlas + Retina CoreText LRU Text Engine**:
  - `- (float)measureTextWidth:(const char *)utf8 font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold;`
  - `- (void)drawText:(const char *)utf8 x:(float)x y:(float)y align:(MfTextAlign)align font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold color:(simd_float4)color alpha:(float)alpha clip:(simd_float4)clip overlay:(BOOL)overlay;`
  - `- (void)drawTextClipped:(const char *)utf8 x:(float)x y:(float)y maxWidth:(float)maxW font:(MfFontKind)fk size:(float)sz bold:(BOOL)bold color:(simd_float4)color alpha:(float)alpha overlay:(BOOL)overlay;`
- **Visual Regression Testing**:
  - `- (BOOL)renderSnapshotToPng:(NSString *)pngPath width:(int)ptW height:(int)ptH dt:(float)dt time:(double)nowSec;`

---

## 13. Immediate-Mode Native UI Kit (`include/mf_ui.h` / `src/mf_ui.m`)

### Constants, Theme, Structs & C Helpers
- Capacity constants: `MF_UI_MAX_WIDGET_STATES` (`512`), `MF_UI_WIDGET_HASH_SIZE` (`1024`), `MF_UI_MAX_SCROLL_STATES` (`32`), `MF_UI_MAX_TOASTS` (`4`).
- Theme & color: `MfTheme mf_theme_light(uint32_t accent_hex);`, `MfTheme mf_theme_dark(uint32_t accent_hex);`, `simd_float4 mf_ui_color_mix(simd_float4 a, simd_float4 b, float t);`
- Fuzzy search: `int mf_ui_fuzzy_match(const char *query, const char *candidate);` (`0` = no match, `> 0` = relevance score)
- Virtual list row helper: `simd_float4 mf_virtual_list_row_rect(const MfVirtualListInfo *list, uint32_t row_idx);`
- **v3.0 Keymap alias**: `typedef MfKeymapDispatchResult MfKeymapMatch;`
- **v3.0 Code Editor types & helper**:
  - `MfCodeEditorConfig` (`lang`, `font_size`, `line_height`, `corner_radius`, `tab_size`, `show_gutter`, `read_only`, `auto_indent`)
  - `MfCodeEditorResult` (`changed`, `focused`, `hovered`, `cursor_line`, `cursor_col`, `line_count`, `visible_first`, `visible_last`, `has_selection`, `hovered_diag_idx`)
  - `static inline MfCodeEditorConfig mf_code_editor_config_default(MfSyntaxLang lang);`
- **v3.0 Flexbox CoreText measurement helper**:
  - `MfFlexTextMeasureCtx` (`gfx`, `text`, `font`, `size`, `bold`, `pad_x`, `pad_y`)
  - `void mf_ui_flex_measure_text(uint32_t node_id, float avail_w, float avail_h, void *ctx, float *out_w, float *out_h);`

### `MFUICtx` Properties, Lifecycle & Input Routing
- Properties: `gfx`, `theme`, `overlayMode`, `soundEnabled`, `hapticsEnabled`, `reducedMotion`, `highContrast`, `fontScale`, `needsAnimation` (readonly), `a11yTree` (readonly), `flexTree` (readonly, v3.0), `scrollDeltaX` (readonly), `scrollDeltaY` (readonly).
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

### v3.0 GPU Code Editor, Flexbox Integration & Chord Keymaps
- **Native 120Hz GPU Code Editor (`MfTextBuffer` + Syntax Highlighting + `MF_MAT_SQUIGGLE` + Rounded Clip)**:
  - `- (MfCodeEditorResult)codeEditor:(const char *)wid rect:(simd_float4)rect buffer:(MfTextBuffer *)buffer config:(const MfCodeEditorConfig *)config scroll:(MfScrollView *)scroll;`
  - `- (MfCodeEditorResult)codeEditor:(const char *)wid rect:(simd_float4)rect buffer:(MfTextBuffer *)buffer lang:(MfSyntaxLang)lang scroll:(MfScrollView *)scroll focused:(BOOL *)focused;`
- **Declarative 2-Pass Zero-Alloc Flexbox Layout Integration (backed by `self.flexTree`)**:
  - `- (void)flexReset;`
  - `- (uint32_t)flexAddNode:(const MfFlexStyle *)style parent:(uint32_t)parentId;`
  - `- (void)flexSolveRoot:(uint32_t)rootId width:(float)width height:(float)height;`
  - `- (void)flexSolveRoot:(uint32_t)rootId origin:(simd_float2)origin width:(float)width height:(float)height;`
  - `- (simd_float4)flexRectForNode:(uint32_t)nodeId;`
- **Context-Scoped Chord Keymap Dispatch & Pending Chord Indicator Pill**:
  - `- (MfKeymapMatch)dispatchKeymap:(MfKeymap *)keymap context:(const char *)context outAction:(uint32_t *)outAction;`
  - `- (void)chordIndicator:(const MfKeymap *)keymap;`
  - `- (void)chordIndicator:(const MfKeymap *)keymap at:(simd_float2)origin;`

### Containers, Virtualization, Split Panes & Overlays
- **Hardware-Clipped & Rounded-SDF-Clipped ScrollArea**:
  - `- (MfScrollAreaInfo)beginScrollArea:(const char *)wid rect:(simd_float4)viewport contentSize:(simd_float2)contentSize state:(MfScrollView *)state;`
  - `- (MfScrollAreaInfo)beginScrollArea:(const char *)wid rect:(simd_float4)viewport cornerRadius:(float)radius contentSize:(simd_float2)contentSize state:(MfScrollView *)state;`
  - `- (void)endScrollArea;`
- **O(1) Virtualized List (100K–1M+ rows)**:
  - `- (MfVirtualListInfo)beginVirtualList:(const char *)wid rect:(simd_float4)viewport rowHeight:(float)rowHeight totalCount:(uint32_t)totalCount overscan:(uint32_t)overscan state:(MfScrollView *)state;`
  - `- (MfVirtualRowResult)virtualListRow:(const MfVirtualListInfo *)list index:(uint32_t)rowIndex selected:(int32_t *)selectedIndex label:(const char *)a11yLabel;`
  - `- (void)endVirtualList;`
- **Interactive Split-Pane Divider**:
  - `- (MfSplitPaneResult)splitDivider:(const char *)wid outer:(MfRect)outer ratio:(float *)ratio minA:(float)minA minB:(float)minB thickness:(float)dividerThickness horizontal:(BOOL)horizontal;`
- **Spotlight-Style `⌘K` Command Palette (Dual-Kawase Frosted Backdrop Blur + Fuzzy Search)**:
  - `- (BOOL)beginCommandPalette:(const char *)wid open:(BOOL *)open state:(MfCommandPaletteState *)state items:(const MfCommandItem *)items count:(int)count outExecutedIndex:(int *)outExecutedIndex;`
  - `- (void)endCommandPalette;`
- **Cards, Drawers, Modals, Toasts & Tooltips**:
  - `- (void)card:(simd_float4)rect title:(const char *)title elevation:(float)elev;`
  - `- (float)beginDrawer:(const char *)wid open:(BOOL *)open width:(float)width fromRight:(BOOL)fromRight;` / `- (void)endDrawer;`
  - `- (BOOL)beginModal:(const char *)wid open:(BOOL *)open size:(simd_float2)size title:(const char *)title outRect:(simd_float4 *)outRect;` / `- (void)endModal;`
  - `- (void)pushToast:(const char *)message accentHex:(uint32_t)hex duration:(float)sec;` / `- (void)drawToasts;`
  - `- (void)setTooltip:(const char *)text forRect:(simd_float4)rect;` / `- (void)drawActiveTooltip;`
