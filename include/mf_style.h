#ifndef MF_STYLE_H
#define MF_STYLE_H

#include "mf_oklch.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * MetalForge v5.0 Universal Any-Style OKLCH Design Token Engine & Live
 * Crash-Proof Safety Auditor (src/style.zig). Zero heap allocations,
 * lock-free atomics, perceptual OKLCH theme morphing & fault telemetry hook.
 * ========================================================================= */

#define MF_STYLE_STACK_MAX_DEPTH 16

typedef enum {
    MF_STYLE_LIQUID_GLASS      = 0,
    MF_STYLE_NEOBRUTALIST      = 1,
    MF_STYLE_CYBERPUNK_HUD     = 2,
    MF_STYLE_SWISS_MINIMAL     = 3,
    MF_STYLE_TACTILE_HARDWARE  = 4,
    MF_STYLE_HIGH_CONTRAST_AAA = 5,
    MF_STYLE_PRESET_COUNT      = 6
} MfStylePresetId;

typedef enum {
    MF_MATERIAL_FLAT          = 0,
    MF_MATERIAL_GLASS         = 1,
    MF_MATERIAL_BACKDROP_BLUR = 2,
    MF_MATERIAL_BEVEL         = 3,
    MF_MATERIAL_ALUMINUM      = 4
} MfMaterialStyle;

typedef struct {
    /* Semantic sRGB RGBA palette */
    MfColor4 bg;
    MfColor4 surface;
    MfColor4 elevated;
    MfColor4 overlay;
    MfColor4 text_primary;
    MfColor4 text_secondary;
    MfColor4 text_muted;
    MfColor4 accent;
    MfColor4 accent2;
    MfColor4 success;
    MfColor4 warning;
    MfColor4 danger;
    MfColor4 border;
    MfColor4 shadow;

    /* Border & elevation geometry */
    float border_width;
    float shadow_offset_x;
    float shadow_offset_y;
    float shadow_blur;

    /* Corner radii */
    float radius_sm;
    float radius_md;
    float radius_lg;
    float radius_pill;

    /* Spacing scale */
    float space_xs;
    float space_sm;
    float space_md;
    float space_lg;
    float space_xl;

    /* Surface material, typography & accessibility metrics */
    float backdrop_blur;
    float font_scale;
    float contrast_ratio;

    uint32_t material_style; /* MfMaterialStyle */
    uint32_t preset_id;      /* MfStylePresetId */
    bool hard_shadow;
} MfThemeSpec;

typedef struct {
    MfThemeSpec items[MF_STYLE_STACK_MAX_DEPTH];
    uint32_t depth;
    uint32_t overflow_count;
    uint32_t underflow_count;
} MfStyleStack;

typedef enum {
    MF_FAULT_NULL_GUARD       = 0,
    MF_FAULT_BOUNDS_GUARD     = 1,
    MF_FAULT_NAN_GUARD        = 2,
    MF_FAULT_UNBALANCED_SCOPE = 3,
    MF_FAULT_STALE_HANDLE     = 4
} MfSafetyFaultKind;

typedef struct {
    uint64_t live_resources;
    uint64_t peak_resources;
    uint64_t unbalanced_scopes;
    uint64_t null_guard_hits;
    uint64_t bounds_guard_hits;
    uint64_t nan_guard_hits;
    uint64_t stale_handle_rejects;
    uint64_t total_faults;
} MfSafetyStats;

/* Optional telemetry/logging callback invoked on every MF_FAULT_* event.
 * Stored atomically (lock-free, thread-safe). Pass NULL to unregister. */
typedef void (*MfFaultCallback)(uint32_t fault_kind, void *user_data);

/* Built-in aesthetic presets (returns Liquid Glass fallback for out-of-range id). */
MfThemeSpec mf_style_preset(uint32_t preset_id);

/* Re-skins any structural aesthetic preset with a harmonious, WCAG-verified
 * OKLCH palette generated from any seed hue (degrees) & chroma. */
MfThemeSpec mf_style_from_oklch_seed(float hue_deg, float chroma, bool dark, MfStylePresetId base_structure);

/* Perceptual OKLCH color & smooth scalar interpolation between any two themes. */
MfThemeSpec mf_style_lerp(const MfThemeSpec *a, const MfThemeSpec *b, float t);

/* WCAG 2.1 relative luminance contrast ratio [1.0, 21.0] between two sRGB colors. */
float mf_style_contrast_ratio(MfColor4 fg, MfColor4 bg);

/* Scoped style stack (depth 16) with deterministic overflow/underflow safety tracking. */
void        mf_style_stack_init(MfStyleStack *stack, const MfThemeSpec *base_theme);
bool        mf_style_stack_push(MfStyleStack *stack, const MfThemeSpec *theme);
bool        mf_style_stack_pop(MfStyleStack *stack);
MfThemeSpec mf_style_stack_current(const MfStyleStack *stack);
uint32_t    mf_style_stack_depth(const MfStyleStack *stack);

/* Global lock-free atomic crash-proof safety & resource leak auditor. */
void          mf_safety_record_fault(uint32_t fault_kind);
void          mf_safety_track_resource(int64_t delta);
MfSafetyStats mf_safety_get_stats(void);
void          mf_safety_reset(void);
void          mf_safety_set_fault_callback(MfFaultCallback callback, void *user_data);

#ifdef __cplusplus
}
#endif

#endif /* MF_STYLE_H */
