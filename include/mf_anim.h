#ifndef MF_ANIM_H
#define MF_ANIM_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * 1. Analytical Closed-Form Spring Physics (60 / 120 / 240Hz Timestep-Invariant)
 *    Supports underdamped (zeta < 1), critically damped (zeta == 1),
 *    and overdamped (zeta > 1) harmonic oscillators with zero Euler drift.
 * ========================================================================= */
typedef struct {
    float x;
    float v;
} MfSpring1D;

typedef struct {
    float x, y;
    float vx, vy;
} MfSpring2D;

typedef struct {
    float omega;    /* Natural angular frequency (rad/s), e.g., 18.0 .. 45.0 */
    float zeta;     /* Damping ratio: 1.0 = critical, <1.0 = bouncy, >1.0 = sluggish */
} MfSpringConfig;

/* Preset spring curves & constructors */
static inline MfSpring1D     mf_spring1d_make(float x)           { return (MfSpring1D){ x, 0.0f }; }
static inline MfSpring2D     mf_spring2d_make(float x, float y)  { return (MfSpring2D){ x, y, 0.0f, 0.0f }; }
static inline MfSpringConfig mf_spring_snappy(void)  { return (MfSpringConfig){ 32.0f, 1.0f }; }
static inline MfSpringConfig mf_spring_smooth(void)  { return (MfSpringConfig){ 20.0f, 1.0f }; }
static inline MfSpringConfig mf_spring_bouncy(void)  { return (MfSpringConfig){ 24.0f, 0.62f }; }
static inline MfSpringConfig mf_spring_gentle(void)  { return (MfSpringConfig){ 14.0f, 1.0f }; }
static inline MfSpringConfig mf_spring_stiff(void)   { return (MfSpringConfig){ 44.0f, 0.92f }; }

/* Exact closed-form critically damped step (zeta == 1.0) */
void mf_spring_critical_step(float *x, float *v, float target, float omega, float dt);

/* General analytical damped harmonic oscillator (under / critical / over damped) */
void mf_spring_step(MfSpring1D *s, float target, MfSpringConfig cfg, float dt);
void mf_spring2d_step(MfSpring2D *s, float tx, float ty, MfSpringConfig cfg, float dt);

/* Critically damped smooth chase helper for 1-line UI interpolation.
 * Updates *velocity in-place and returns the new position without overshooting target.
 * smooth_time: approximate convergence time in seconds (e.g. 0.15f).
 * max_speed:   optional speed cap (<= 0 or INFINITY for unlimited). */
float mf_smooth_damp(float current, float target, float *velocity,
                     float smooth_time, float max_speed, float dt);

/* Returns true if spring is within position & velocity settle tolerances */
bool mf_spring_settled(const MfSpring1D *s, float target, float eps_x, float eps_v);
bool mf_spring2d_settled(const MfSpring2D *s, float tx, float ty, float eps_x, float eps_v);

/* =========================================================================
 * 2. Momentum Decay & Rubber-Band Scroll Physics (macOS / iOS Feel)
 * ========================================================================= */
typedef struct {
    float pos;
    float vel;
    float min_pos;
    float max_pos;
    float decel_rate;     /* e.g. 5.5f (exponential decay rate per second) */
    float rubber_omega;   /* spring-back angular freq when overscrolled, e.g. 24.0f */
} MfScrollPhysics;

void mf_scroll_init(MfScrollPhysics *sp, float min_pos, float max_pos);
void mf_scroll_impulse(MfScrollPhysics *sp, float delta_pos, float velocity_kick);
/* Returns true if still animating */
bool mf_scroll_step(MfScrollPhysics *sp, float dt);
/* Rubber-band resistance mapping for over-drag */
float mf_rubber_band(float offset, float dimension, float coeff);

/* Self-contained 1D/2D spring-driven scrollable viewport state (0% idle CPU when settled) */
typedef struct {
    float x, y;             /* Current scroll offset */
    float vx, vy;           /* Current scroll velocity (pt/s) */
    float content_w, content_h;
    float viewport_w, viewport_h;
    float decel_rate;       /* Exponential coast decay (default 5.2f) */
    float rubber_omega;     /* Overscroll rubber-band spring omega (default 24.0f) */
    float target_omega;     /* Smooth scroll_to & snap spring omega (default 18.0f) */
    float rubber_coeff;     /* Drag rubber-band resistance (default 0.55f) */
    float snap_x, snap_y;   /* Optional item snap detent step (0.0f = disabled) */
    float target_x, target_y;
    float drag_raw_x, drag_raw_y;
    bool has_target_x;
    bool has_target_y;
    bool dragging;
    bool active;
} MfScrollView;

void mf_scroll_view_init(MfScrollView *sv, float viewport_w, float viewport_h,
                         float content_w, float content_h);
void mf_scroll_view_set_bounds(MfScrollView *sv, float viewport_w, float viewport_h,
                               float content_w, float content_h);
void mf_scroll_view_set_snap(MfScrollView *sv, float snap_x, float snap_y);
void mf_scroll_view_wheel(MfScrollView *sv, float dx, float dy, float vel_x, float vel_y);
void mf_scroll_view_drag_begin(MfScrollView *sv);
void mf_scroll_view_drag_move(MfScrollView *sv, float dx, float dy, float dt);
/* release_vx/release_vy: explicit release velocity (pass NAN to use velocity tracked by drag_move) */
void mf_scroll_view_drag_end(MfScrollView *sv, float release_vx, float release_vy);
void mf_scroll_view_scroll_to(MfScrollView *sv, float target_x, float target_y, bool animated);
/* Returns true while animating, false when fully settled (0% idle sleep) */
bool mf_scroll_view_step(MfScrollView *sv, float dt);
bool mf_scroll_view_is_active(const MfScrollView *sv);

static inline float mf_scroll_view_max_x(const MfScrollView *sv) {
    if (!sv) return 0.0f;
    float diff = sv->content_w - sv->viewport_w;
    return diff > 0.0f ? diff : 0.0f;
}

static inline float mf_scroll_view_max_y(const MfScrollView *sv) {
    if (!sv) return 0.0f;
    float diff = sv->content_h - sv->viewport_h;
    return diff > 0.0f ? diff : 0.0f;
}

/* =========================================================================
 * 3. Easing Curves & Splines (Cubic Bezier, Catmull-Rom, Stagger)
 * ========================================================================= */
typedef enum {
    MF_EASE_LINEAR = 0,
    MF_EASE_SMOOTHSTEP,
    MF_EASE_SMOOTHERSTEP,
    MF_EASE_IN_QUAD,
    MF_EASE_OUT_QUAD,
    MF_EASE_IN_OUT_QUAD,
    MF_EASE_IN_CUBIC,
    MF_EASE_OUT_CUBIC,
    MF_EASE_IN_OUT_CUBIC,
    MF_EASE_OUT_EXPO,
    MF_EASE_OUT_BACK,
    MF_EASE_OUT_ELASTIC
} MfEaseKind;

float mf_ease(MfEaseKind kind, float t);
float mf_cubic_bezier(float x1, float y1, float x2, float y2, float t);
float mf_catmull_rom(float p0, float p1, float p2, float p3, float t);
float mf_stagger_progress(float master_t, int index, int count, float overlap);

/* =========================================================================
 * 4. Bounded Keyframe Tween & Timeline Pool (Zero Heap Allocations)
 * ========================================================================= */
#define MF_MAX_TWEENS 64

typedef struct {
    uint32_t id;
    float from;
    float to;
    float value;
    float elapsed;
    float delay;
    float duration;
    MfEaseKind ease;
    bool active;
    bool loop;
    bool ping_pong;
} MfTween;

typedef struct {
    MfTween slots[MF_MAX_TWEENS];
    uint32_t next_id;
} MfTimeline;

void mf_timeline_init(MfTimeline *tl);
uint32_t mf_timeline_start(MfTimeline *tl, float from, float to, float duration, float delay, MfEaseKind ease);
uint32_t mf_timeline_start_loop(MfTimeline *tl, float from, float to, float duration, MfEaseKind ease, bool ping_pong);
void mf_timeline_cancel(MfTimeline *tl, uint32_t id);
float mf_timeline_value(const MfTimeline *tl, uint32_t id, float fallback);
bool mf_timeline_is_active(const MfTimeline *tl, uint32_t id);
/* Advances all active tweens; returns true if any tween is still active */
bool mf_timeline_tick(MfTimeline *tl, float dt);

/* =========================================================================
 * 5. Micro-Shake / Trauma Impulse & Ripple Ring Pool
 * ========================================================================= */
typedef struct {
    float trauma;      /* 0..1 */
    float decay_rate;  /* e.g. 4.2f */
    float freq_hz;     /* e.g. 26.0f */
    float phase;
    float offset_x;
    float offset_y;
} MfShake;

void mf_shake_trigger(MfShake *sh, float amount, float freq_hz, float decay_rate);
bool mf_shake_step(MfShake *sh, float dt);

#define MF_MAX_RIPPLES 16

typedef struct {
    float x, y;
    float radius;
    float max_radius;
    float age;
    float duration;
    float r, g, b, a;
    bool active;
} MfRipple;

typedef struct {
    MfRipple items[MF_MAX_RIPPLES];
    int cursor;
} MfRipplePool;

void mf_ripples_init(MfRipplePool *pool);
void mf_ripples_spawn(MfRipplePool *pool, float x, float y, float max_radius, float duration,
                      float r, float g, float b, float a);
bool mf_ripples_step(MfRipplePool *pool, float dt);

/* =========================================================================
 * 6. Bounded GPU Particle / Sparkle / Confetti Simulation Pool
 * ========================================================================= */
#define MF_MAX_PARTICLES 256

typedef struct {
    float x, y;
    float vx, vy;
    float size;
    float age;
    float lifetime;
    float r, g, b, a;
    float drag;
    float gravity;
    bool active;
} MfParticle;

typedef struct {
    MfParticle items[MF_MAX_PARTICLES];
    int cursor;
    uint32_t rng_state;
} MfParticlePool;

void mf_particles_init(MfParticlePool *pool, uint32_t seed);
void mf_particles_burst(MfParticlePool *pool, float x, float y, int count,
                        float speed_min, float speed_max, float size_px,
                        float lifetime, float gravity, float r, float g, float b);
void mf_particles_confetti(MfParticlePool *pool, float x, float y, int count);
bool mf_particles_step(MfParticlePool *pool, float dt);

#ifdef __cplusplus
}
#endif

#endif /* MF_ANIM_H */
