#ifndef MF_A11Y_H
#define MF_A11Y_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    MF_A11Y_BUTTON = 0,
    MF_A11Y_TOGGLE = 1,
    MF_A11Y_SLIDER = 2,
    MF_A11Y_TAB = 3,
    MF_A11Y_TEXT_FIELD = 4,
    MF_A11Y_POPUP_BUTTON = 5,
    MF_A11Y_PROGRESS = 6,
    MF_A11Y_STATIC_TEXT = 7,
    MF_A11Y_GROUP = 8,
    MF_A11Y_DIALOG = 9
} MfA11yRole;

#define MF_A11Y_MAX_NODES 256

typedef struct {
    uint64_t id;
    MfA11yRole role;
    float x, y, w, h;
    char label[128];
    char value_text[128];
    char help_text[128];
    float numeric_value;
    float min_value;
    float max_value;
    bool focusable;
    bool disabled;
    bool checked;
    bool selected;
} MfA11yNode;

typedef struct {
    bool reduced_motion;
    bool high_contrast;
    bool voiceover_enabled;
    float font_scale; /* 1.0 default; 0.85 .. 1.60 */
} MfA11yPrefs;

typedef struct {
    MfA11yNode nodes[MF_A11Y_MAX_NODES];
    uint32_t count;
    uint64_t focused_id;
    uint64_t pending_activate_id;
    int32_t  pending_step_delta; /* -1 or +1 from Left/Right arrows on focused slider/tab */
    MfA11yPrefs prefs;
    bool keyboard_nav_active;    /* Shows focus ring after Tab/arrow key use */
} MfA11yTree;

/* Lifecycle & per-frame node registration (Zig core) */
void mf_a11y_init(MfA11yTree *tree);
void mf_a11y_begin_frame(MfA11yTree *tree);
int  mf_a11y_push_node(MfA11yTree *tree, const MfA11yNode *node);

/* Keyboard focus traversal (Tab / Shift+Tab / Space / Return / Left / Right) */
uint64_t mf_a11y_focus_next(MfA11yTree *tree);
uint64_t mf_a11y_focus_prev(MfA11yTree *tree);
void     mf_a11y_set_focus(MfA11yTree *tree, uint64_t id, bool show_ring);
void     mf_a11y_clear_focus(MfA11yTree *tree);
void     mf_a11y_trigger_focused(MfA11yTree *tree);
void     mf_a11y_step_focused(MfA11yTree *tree, int32_t delta);
bool     mf_a11y_consume_activation(MfA11yTree *tree, uint64_t id);
int32_t  mf_a11y_consume_step(MfA11yTree *tree, uint64_t id);
int      mf_a11y_find_by_id(const MfA11yTree *tree, uint64_t id);
int      mf_a11y_hit_test(const MfA11yTree *tree, float x, float y);

/* Bounds-checked inline accessors */
static inline const MfA11yNode *mf_a11y_get_node(const MfA11yTree *tree, int idx) {
    if (!tree || idx < 0) return NULL;
    uint32_t limit = tree->count < MF_A11Y_MAX_NODES ? tree->count : MF_A11Y_MAX_NODES;
    if ((uint32_t)idx >= limit) return NULL;
    return &tree->nodes[idx];
}

static inline bool mf_a11y_is_focused(const MfA11yTree *tree, uint64_t id) {
    return tree != NULL && id != 0 && tree->focused_id == id;
}

/* macOS System Accessibility Integration (mf_platform.m) */
MfA11yPrefs mf_a11y_query_os_prefs(void);
void        mf_a11y_announce(const char *utf8_message);

#ifdef __cplusplus
}
#endif

#endif /* MF_A11Y_H */
