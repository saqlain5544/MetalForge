#ifndef MF_REACTIVE_H
#define MF_REACTIVE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * 1. Zero-Allocation Reactive Signal Graph (MfSignalStore)
 * ========================================================================= */

#define MF_SIGNAL_MAX           256
#define MF_SIGNAL_MAX_OBSERVERS 64
#define MF_SIGNAL_BYTES_CAP     64
#define MF_SIGNAL_BITSET_WORDS  4   /* 4 * 64 = 256 bits */
#define MF_OBSERVER_INVALID     0xFFFFFFFFu

typedef struct {
    uint16_t index;
    uint16_t gen; /* 0 == invalid handle */
} MfSignalId;

#define MF_SIGNAL_INVALID ((MfSignalId){ 0xFFFFu, 0u })

static inline bool mf_signal_id_is_valid(MfSignalId id) {
    return id.index < MF_SIGNAL_MAX && id.gen != 0u;
}

static inline bool mf_signal_id_eql(MfSignalId a, MfSignalId b) {
    return a.index == b.index && a.gen == b.gen;
}

typedef enum {
    MF_SIG_NONE  = 0,
    MF_SIG_I64   = 1,
    MF_SIG_U64   = 2,
    MF_SIG_F32   = 3,
    MF_SIG_F64   = 4,
    MF_SIG_BOOL  = 5,
    MF_SIG_BYTES = 6
} MfSignalKind;

typedef struct {
    MfSignalKind kind;
    uint32_t     byte_len;
    union {
        int64_t  i64_val;
        uint64_t u64_val;
        float    f32_val;
        double   f64_val;
        bool     bool_val;
        uint8_t  bytes[MF_SIGNAL_BYTES_CAP];
    } data;
} MfSignalValue;

struct MfSignalStore;

/* Computed/derived signal evaluation callback (invoked in topological order during flush). */
typedef MfSignalValue (*MfSignalComputeFn)(const struct MfSignalStore *store,
                                           MfSignalId self_id,
                                           void *ctx);

/* Observer callback dispatched during mf_signal_flush when a subscribed signal changes. */
typedef void (*MfSignalObserverFn)(struct MfSignalStore *store,
                                   MfSignalId signal_id,
                                   const MfSignalValue *value,
                                   void *ctx);

/* Wake callback invoked immediately when any signal mutates (for 0% CPU idle event loops). */
typedef void (*MfSignalWakeFn)(uint64_t dirty_generation, void *ctx);

typedef struct {
    MfSignalId         target;
    uint32_t           handle;
    MfSignalObserverFn callback;
    void              *ctx;
    bool               active;
} MfSignalObserver;

typedef struct MfSignalStore {
    MfSignalValue     values[MF_SIGNAL_MAX];
    uint64_t          versions[MF_SIGNAL_MAX];
    MfSignalComputeFn compute_fns[MF_SIGNAL_MAX];
    void             *compute_ctxs[MF_SIGNAL_MAX];
    uint64_t          dependents[MF_SIGNAL_MAX][MF_SIGNAL_BITSET_WORDS]; /* source -> derived bitset */
    uint64_t          dirty_bits[MF_SIGNAL_BITSET_WORDS];
    uint16_t          gens[MF_SIGNAL_MAX];
    uint8_t           alive[MF_SIGNAL_MAX];

    MfSignalObserver  observers[MF_SIGNAL_MAX_OBSERVERS];

    uint64_t          dirty_generation;
    MfSignalWakeFn    wake_cb;
    void             *wake_ctx;
    uint32_t          live_count;
    uint32_t          observer_count;
    uint32_t          next_observer_handle;
} MfSignalStore;

/* Lifecycle */
void mf_signal_store_init(MfSignalStore *store);
void mf_signal_set_wake_cb(MfSignalStore *store, MfSignalWakeFn wake_cb, void *ctx);

/* Signal creation & destruction */
MfSignalId mf_signal_create(MfSignalStore *store, MfSignalValue initial);
MfSignalId mf_signal_create_i64(MfSignalStore *store, int64_t initial);
MfSignalId mf_signal_create_u64(MfSignalStore *store, uint64_t initial);
MfSignalId mf_signal_create_f32(MfSignalStore *store, float initial);
MfSignalId mf_signal_create_f64(MfSignalStore *store, double initial);
MfSignalId mf_signal_create_bool(MfSignalStore *store, bool initial);
MfSignalId mf_signal_create_bytes(MfSignalStore *store, const void *data, size_t len);
MfSignalId mf_signal_create_computed(MfSignalStore *store, MfSignalComputeFn compute_fn, void *ctx);
bool       mf_signal_destroy(MfSignalStore *store, MfSignalId id);
bool       mf_signal_is_valid(const MfSignalStore *store, MfSignalId id);

/* Typed setters (no-op if equal to current value; returns true if mutated) */
bool mf_signal_set(MfSignalStore *store, MfSignalId id, MfSignalValue value);
bool mf_signal_set_i64(MfSignalStore *store, MfSignalId id, int64_t v);
bool mf_signal_set_u64(MfSignalStore *store, MfSignalId id, uint64_t v);
bool mf_signal_set_f32(MfSignalStore *store, MfSignalId id, float v);
bool mf_signal_set_f64(MfSignalStore *store, MfSignalId id, double v);
bool mf_signal_set_bool(MfSignalStore *store, MfSignalId id, bool v);
bool mf_signal_set_bytes(MfSignalStore *store, MfSignalId id, const void *data, size_t len);

/* Typed getters */
bool          mf_signal_get(const MfSignalStore *store, MfSignalId id, MfSignalValue *out_value);
int64_t       mf_signal_get_i64(const MfSignalStore *store, MfSignalId id, int64_t fallback);
uint64_t      mf_signal_get_u64(const MfSignalStore *store, MfSignalId id, uint64_t fallback);
float         mf_signal_get_f32(const MfSignalStore *store, MfSignalId id, float fallback);
double        mf_signal_get_f64(const MfSignalStore *store, MfSignalId id, double fallback);
bool          mf_signal_get_bool(const MfSignalStore *store, MfSignalId id, bool fallback);
size_t        mf_signal_get_bytes(const MfSignalStore *store, MfSignalId id, void *out_buf, size_t cap);

/* Versioning, dirty tracking, dependencies & observer flush */
uint64_t mf_signal_version(const MfSignalStore *store, MfSignalId id);
bool     mf_signal_is_dirty(const MfSignalStore *store, MfSignalId id);
bool     mf_signal_has_dirty(const MfSignalStore *store);
uint64_t mf_signal_dirty_generation(const MfSignalStore *store);
bool     mf_signal_mark_dirty(MfSignalStore *store, MfSignalId id);

/* Register DAG edge: source_id -> derived_id (returns false if cycle or invalid handles). */
bool mf_signal_add_dep(MfSignalStore *store, MfSignalId derived_id, MfSignalId source_id);
bool mf_signal_remove_dep(MfSignalStore *store, MfSignalId derived_id, MfSignalId source_id);

/* Subscriptions & flush */
uint32_t mf_signal_subscribe(MfSignalStore *store, MfSignalId id, MfSignalObserverFn cb, void *ctx);
bool     mf_signal_unsubscribe(MfSignalStore *store, uint32_t observer_handle);
uint32_t mf_signal_flush(MfSignalStore *store);

/* =========================================================================
 * 2. Context-Scoped Hierarchical Chord Keymap (MfKeymap)
 * ========================================================================= */

#define MF_KEYMAP_MAX_BINDINGS 256
#define MF_KEYMAP_CONTEXT_MAX  32
#define MF_KEYMAP_LABEL_MAX    64
#define MF_KEYMAP_DEFAULT_TIMEOUT_MS 1200u

/* Modifier bitmask (matches macOS HIG symbol order: ⌃ ⌥ ⇧ ⌘) */
#define MF_MOD_NONE  0u
#define MF_MOD_SHIFT (1u << 0)
#define MF_MOD_CTRL  (1u << 1)
#define MF_MOD_ALT   (1u << 2)
#define MF_MOD_CMD   (1u << 3)

/* Named special keycodes (ASCII printable 0x20..0x7E are passed directly, e.g. 'K', 'S', '/') */
#define MF_KEY_NONE      0x0000u
#define MF_KEY_ENTER     0x0100u
#define MF_KEY_ESCAPE    0x0101u
#define MF_KEY_TAB       0x0102u
#define MF_KEY_BACKSPACE 0x0103u
#define MF_KEY_DELETE    0x0104u
#define MF_KEY_SPACE     0x0105u
#define MF_KEY_UP        0x0106u
#define MF_KEY_DOWN      0x0107u
#define MF_KEY_LEFT      0x0108u
#define MF_KEY_RIGHT     0x0109u
#define MF_KEY_HOME      0x010Au
#define MF_KEY_END       0x010Bu
#define MF_KEY_PAGE_UP   0x010Cu
#define MF_KEY_PAGE_DOWN 0x010Du
#define MF_KEY_F1        0x0110u
#define MF_KEY_F2        0x0111u
#define MF_KEY_F3        0x0112u
#define MF_KEY_F4        0x0113u
#define MF_KEY_F5        0x0114u
#define MF_KEY_F6        0x0115u
#define MF_KEY_F7        0x0116u
#define MF_KEY_F8        0x0117u
#define MF_KEY_F9        0x0118u
#define MF_KEY_F10       0x0119u
#define MF_KEY_F11       0x011Au
#define MF_KEY_F12       0x011Bu

typedef struct {
    uint16_t keycode;
    uint16_t modifiers;
} MfKeyStroke;

static inline MfKeyStroke mf_keystroke(uint16_t keycode, uint16_t modifiers) {
    MfKeyStroke s = { keycode, modifiers };
    return s;
}

typedef struct {
    char        context[MF_KEYMAP_CONTEXT_MAX];
    char        label[MF_KEYMAP_LABEL_MAX];
    MfKeyStroke first;
    MfKeyStroke second;
    uint32_t    action_id;
    bool        has_second;
} MfKeyBinding;

typedef enum {
    MF_KEYMAP_NO_MATCH      = 0,
    MF_KEYMAP_MATCHED       = 1,
    MF_KEYMAP_PENDING_CHORD = 2
} MfKeymapDispatchResult;

typedef struct {
    MfKeyBinding bindings[MF_KEYMAP_MAX_BINDINGS];
    uint32_t     count;
    uint64_t     chord_timeout_ms;
    uint64_t     pending_since_ms;
    MfKeyStroke  pending_stroke;
    bool         pending_active;
} MfKeymap;

/* Keymap lifecycle & binding API */
void     mf_keymap_init(MfKeymap *km);
void     mf_keymap_set_timeout(MfKeymap *km, uint64_t timeout_ms);
bool     mf_keymap_bind(MfKeymap *km,
                        const char *context,
                        MfKeyStroke first,
                        MfKeyStroke second,
                        bool has_second,
                        uint32_t action_id,
                        const char *label);
bool     mf_keymap_bind_single(MfKeymap *km,
                               const char *context,
                               MfKeyStroke stroke,
                               uint32_t action_id,
                               const char *label);
bool     mf_keymap_bind_chord(MfKeymap *km,
                              const char *context,
                              MfKeyStroke first,
                              MfKeyStroke second,
                              uint32_t action_id,
                              const char *label);
uint32_t mf_keymap_unbind(MfKeymap *km, uint32_t action_id);
void     mf_keymap_cancel_pending(MfKeymap *km);
bool     mf_keymap_is_pending(const MfKeymap *km, uint64_t now_ms);

/* Stateful chord matcher with automatic timeout and context precedence (specific > parent > "global"). */
MfKeymapDispatchResult mf_keymap_dispatch(MfKeymap *km,
                                          const char *active_context,
                                          MfKeyStroke stroke,
                                          uint64_t now_ms,
                                          uint32_t *out_action_id);

/* Lookup best binding for an action_id in a context (e.g., for Command Palette shortcut hints). */
const MfKeyBinding *mf_keymap_find_binding(const MfKeymap *km,
                                           uint32_t action_id,
                                           const char *active_context);

/* Human-readable macOS shortcut string formatters (e.g., "⌘K ⌘S", "⌃⇧P").
 * Returns bytes written (excluding null terminator); always NUL-terminates when cap > 0. */
size_t mf_keymap_format_stroke(MfKeyStroke stroke, char *out_buf, size_t cap);
size_t mf_keymap_format_chord(MfKeyStroke first,
                              MfKeyStroke second,
                              bool has_second,
                              char *out_buf,
                              size_t cap);

#ifdef __cplusplus
}
#endif

#endif /* MF_REACTIVE_H */
