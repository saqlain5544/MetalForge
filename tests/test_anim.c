#include "mf_anim.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>

static int g_pass = 0;
#define CHECK(cond, msg) do { if (!(cond)) { fprintf(stderr, "FAIL: %s (%s:%d)\n", msg, __FILE__, __LINE__); return 1; } g_pass++; } while (0)

static int test_spring_timestep_invariance(void) {
    /* Analytical solver MUST give identical results at 60Hz, 120Hz, and 240Hz over 0.25s */
    MfSpringConfig cfgs[3] = {
        { 26.0f, 1.0f },  /* critically damped */
        { 24.0f, 0.55f }, /* underdamped */
        { 22.0f, 1.45f }  /* overdamped */
    };
    for (int c = 0; c < 3; c++) {
        MfSpring1D s60 = { 0.0f, 15.0f };
        MfSpring1D s240 = { 0.0f, 15.0f };
        for (int i = 0; i < 15; i++) mf_spring_step(&s60, 100.0f, cfgs[c], 1.0f / 60.0f);
        for (int i = 0; i < 60; i++) mf_spring_step(&s240, 100.0f, cfgs[c], 1.0f / 240.0f);
        CHECK(fabsf(s60.x - s240.x) < 1e-3f, "spring position invariant across 60Hz vs 240Hz");
        CHECK(fabsf(s60.v - s240.v) < 1e-2f, "spring velocity invariant across 60Hz vs 240Hz");
    }

    /* Convergence & underdamped overshoot verification */
    MfSpring1D bouncy = { 0.0f, 0.0f };
    float max_x = 0.0f;
    for (int i = 0; i < 240; i++) {
        mf_spring_step(&bouncy, 1.0f, mf_spring_bouncy(), 1.0f / 120.0f);
        if (bouncy.x > max_x) max_x = bouncy.x;
    }
    CHECK(max_x > 1.04f, "underdamped spring overshoots target");
    CHECK(mf_spring_settled(&bouncy, 1.0f, 1e-3f, 1e-2f), "underdamped spring settles cleanly");

    /* SmoothDamp critically damped chase (no overshoot) */
    float sd_pos = 0.0f, sd_vel = 0.0f;
    for (int i = 0; i < 240; i++) {
        sd_pos = mf_smooth_damp(sd_pos, 100.0f, &sd_vel, 0.12f, 0.0f, 1.0f / 120.0f);
        CHECK(sd_pos <= 100.0f + 1e-4f, "smooth_damp does not overshoot");
    }
    CHECK(fabsf(sd_pos - 100.0f) < 1e-2f, "smooth_damp converges to target");

    /* NaN resilience */
    MfSpring1D bad = { NAN, INFINITY };
    mf_spring_step(&bad, 42.0f, mf_spring_snappy(), 1.0f / 120.0f);
    CHECK(isfinite(bad.x) && isfinite(bad.v), "NaN/Inf state safely recovered");
    return 0;
}

static int test_easings_and_splines(void) {
    for (int k = 0; k <= MF_EASE_OUT_ELASTIC; k++) {
        CHECK(fabsf(mf_ease((MfEaseKind)k, 0.0f) - 0.0f) < 1e-4f, "ease(0) == 0");
        CHECK(fabsf(mf_ease((MfEaseKind)k, 1.0f) - 1.0f) < 1e-4f, "ease(1) == 1");
    }
    float b_mid = mf_cubic_bezier(0.25f, 0.1f, 0.25f, 1.0f, 0.5f);
    CHECK(b_mid > 0.70f && b_mid < 0.88f, "CSS ease cubic bezier midpoint in expected range");
    CHECK(fabsf(mf_catmull_rom(0.0f, 10.0f, 20.0f, 30.0f, 0.5f) - 15.0f) < 1e-4f, "Catmull-Rom linear midpoint");
    CHECK(mf_stagger_progress(0.0f, 3, 5, 0.4f) == 0.0f, "stagger start == 0");
    CHECK(mf_stagger_progress(1.0f, 3, 5, 0.4f) == 1.0f, "stagger end == 1");
    return 0;
}

static int test_scroll_view(void) {
    MfScrollView sv;
    mf_scroll_view_init(&sv, 400.0f, 600.0f, 1200.0f, 3000.0f);
    CHECK(!mf_scroll_view_is_active(&sv), "ScrollView starts idle");

    /* Wheel momentum & settling */
    mf_scroll_view_wheel(&sv, 0.0f, 16.0f, 0.0f, 1400.0f);
    CHECK(mf_scroll_view_is_active(&sv), "ScrollView active after wheel");
    int steps = 0;
    while (mf_scroll_view_step(&sv, 1.0f / 120.0f) && steps < 600) steps++;
    CHECK(!mf_scroll_view_is_active(&sv), "ScrollView settles to 0% idle");
    CHECK(sv.y > 150.0f && sv.y <= 2400.0f, "ScrollView coasts within bounds");

    /* Rubber-band overscroll via drag + spring return */
    mf_scroll_view_scroll_to(&sv, 0.0f, 0.0f, false);
    mf_scroll_view_drag_begin(&sv);
    mf_scroll_view_drag_move(&sv, 0.0f, -250.0f, 1.0f / 60.0f);
    CHECK(sv.y < 0.0f && sv.y > -250.0f, "ScrollView rubber-bands negative drag");
    mf_scroll_view_drag_end(&sv, 0.0f, 0.0f);
    steps = 0;
    while (mf_scroll_view_step(&sv, 1.0f / 120.0f) && steps < 400) steps++;
    CHECK(!mf_scroll_view_is_active(&sv) && fabsf(sv.y) < 0.5f, "ScrollView rebounds to 0 and sleeps");

    /* Animated scroll_to + snap detent */
    mf_scroll_view_scroll_to(&sv, 500.0f, 900.0f, true);
    steps = 0;
    while (mf_scroll_view_step(&sv, 1.0f / 120.0f) && steps < 500) steps++;
    CHECK(!mf_scroll_view_is_active(&sv) && fabsf(sv.x - 500.0f) < 0.5f && fabsf(sv.y - 900.0f) < 0.5f, "ScrollView animated scroll_to settles");

    mf_scroll_view_set_snap(&sv, 0.0f, 100.0f);
    mf_scroll_view_drag_begin(&sv);
    mf_scroll_view_drag_move(&sv, 0.0f, 135.0f, 1.0f / 60.0f);
    mf_scroll_view_drag_end(&sv, 0.0f, 80.0f);
    steps = 0;
    while (mf_scroll_view_step(&sv, 1.0f / 120.0f) && steps < 500) steps++;
    float rem = fmodf(sv.y, 100.0f);
    CHECK(!mf_scroll_view_is_active(&sv) && (rem < 0.5f || rem > 99.5f), "ScrollView snaps cleanly to item detent");

    /* Regression: 100k-row VirtualList large-offset settle (f32 ULP == 0.25 at y=3.2M) */
    MfScrollView big;
    mf_scroll_view_init(&big, 400.0f, 500.0f, 400.0f, 3200000.0f);
    mf_scroll_view_scroll_to(&big, 0.0f, 3199000.0f, true);
    steps = 0;
    while (mf_scroll_view_step(&big, 1.0f / 120.0f) && steps < 600) steps++;
    CHECK(!mf_scroll_view_is_active(&big), "100k-row ScrollView settles to 0% idle at large offset");
    CHECK(fabsf(big.y - 3199000.0f) < 1.0f, "100k-row ScrollView converges accurately");

    /* Bottom overscroll rebound at y = 3,199,500 also settles cleanly */
    mf_scroll_view_drag_begin(&big);
    mf_scroll_view_drag_move(&big, 0.0f, 700.0f, 1.0f / 60.0f);
    CHECK(big.y > 3199500.0f, "100k-row bottom overscroll rubber-bands past maxY");
    mf_scroll_view_drag_end(&big, 0.0f, 0.0f);
    steps = 0;
    while (mf_scroll_view_step(&big, 1.0f / 120.0f) && steps < 600) steps++;
    CHECK(!mf_scroll_view_is_active(&big) && fabsf(big.y - 3199500.0f) < 1.0f,
          "100k-row bottom overscroll rebounds cleanly to maxY and sleeps");

    /* Regression: Re-grabbing during overscroll preserves exact position (zero pop) */
    MfScrollView regrab;
    mf_scroll_view_init(&regrab, 400.0f, 500.0f, 400.0f, 2000.0f);
    mf_scroll_view_drag_begin(&regrab);
    mf_scroll_view_drag_move(&regrab, 0.0f, -180.0f, 1.0f / 60.0f);
    float overY = regrab.y;
    CHECK(overY < -40.0f && overY > -180.0f, "overscroll compressed by rubber-band");
    mf_scroll_view_drag_end(&regrab, 0.0f, 0.0f);
    mf_scroll_view_step(&regrab, 1.0f / 60.0f);
    float midY = regrab.y;
    mf_scroll_view_drag_begin(&regrab);
    mf_scroll_view_drag_move(&regrab, 0.0f, 0.0f, 1.0f / 60.0f);
    CHECK(fabsf(regrab.y - midY) < 0.05f, "re-grab during overscroll has zero position pop");

    /* Regression: Wheel opposite-sign velocity reverses direction immediately */
    MfScrollView rev;
    mf_scroll_view_init(&rev, 400.0f, 500.0f, 400.0f, 3000.0f);
    mf_scroll_view_scroll_to(&rev, 0.0f, 500.0f, false);
    mf_scroll_view_wheel(&rev, 0.0f, 10.0f, 0.0f, 1000.0f);
    CHECK(rev.vy > 900.0f, "wheel downward builds positive velocity");
    mf_scroll_view_wheel(&rev, 0.0f, -10.0f, 0.0f, -200.0f);
    CHECK(rev.vy < -150.0f, "opposite-sign wheel impulse reverses velocity immediately");
    return 0;
}

static int test_timeline_scroll_pools(void) {
    MfTimeline tl;
    mf_timeline_init(&tl);
    uint32_t id = mf_timeline_start(&tl, 0.0f, 100.0f, 0.5f, 0.1f, MF_EASE_OUT_CUBIC);
    CHECK(mf_timeline_is_active(&tl, id), "timeline tween active");
    mf_timeline_tick(&tl, 0.05f);
    CHECK(mf_timeline_value(&tl, id, -1.0f) == 0.0f, "tween holds during delay");
    for (int i = 0; i < 60; i++) mf_timeline_tick(&tl, 0.01f);
    CHECK(!mf_timeline_is_active(&tl, id), "tween completes");
    CHECK(fabsf(mf_timeline_value(&tl, id, -1.0f) - 100.0f) < 1e-3f, "tween reaches target");

    MfScrollPhysics sp;
    mf_scroll_init(&sp, 0.0f, 500.0f);
    mf_scroll_impulse(&sp, 0.0f, 1200.0f);
    for (int i = 0; i < 240; i++) mf_scroll_step(&sp, 1.0f / 120.0f);
    CHECK(sp.pos > 100.0f && sp.pos <= 500.0f, "scroll momentum advances and clamps");

    /* Overscroll rubber-band returns cleanly to min_pos */
    mf_scroll_impulse(&sp, -600.0f, -200.0f);
    for (int i = 0; i < 240; i++) mf_scroll_step(&sp, 1.0f / 120.0f);
    CHECK(fabsf(sp.pos - 0.0f) < 0.5f, "overscroll springs back to min_pos");

    /* Bounded ripple & SIMD particle pools under stress */
    MfRipplePool rp;
    mf_ripples_init(&rp);
    for (int i = 0; i < 100; i++) mf_ripples_spawn(&rp, 10, 20, 50, 0.3f, 0, 0.5f, 1, 1);
    CHECK(mf_ripples_step(&rp, 0.1f), "ripples active");
    for (int i = 0; i < 10; i++) mf_ripples_step(&rp, 0.1f);
    CHECK(!mf_ripples_step(&rp, 0.1f), "ripples expire cleanly");

    MfParticlePool pp;
    mf_particles_init(&pp, 12345);
    mf_particles_confetti(&pp, 400, 300, 500); /* > MF_MAX_PARTICLES tests ring wrap */
    CHECK(mf_particles_step(&pp, 0.016f), "particles active");
    for (int i = 0; i < 120; i++) mf_particles_step(&pp, 0.02f);
    CHECK(!mf_particles_step(&pp, 0.02f), "all particles expire cleanly");

    MfShake sh = {0};
    mf_shake_trigger(&sh, 0.9f, 26.0f, 4.0f);
    CHECK(mf_shake_step(&sh, 0.016f), "shake active");
    for (int i = 0; i < 60; i++) mf_shake_step(&sh, 0.016f);
    CHECK(!mf_shake_step(&sh, 0.016f) && sh.offset_x == 0.0f, "shake decays to zero");

    /* C-ABI struct parity, new inline helpers & numerical regression checks */
    _Static_assert(sizeof(MfSpring1D) == 8, "MfSpring1D ABI size");
    _Static_assert(sizeof(MfSpring2D) == 16, "MfSpring2D ABI size");
    _Static_assert(sizeof(MfSpringConfig) == 8, "MfSpringConfig ABI size");

    MfSpring1D s1m = mf_spring1d_make(12.5f);
    MfSpring2D s2m = mf_spring2d_make(3.0f, 4.0f);
    CHECK(s1m.x == 12.5f && s1m.v == 0.0f && s2m.x == 3.0f && s2m.y == 4.0f && s2m.vx == 0.0f && s2m.vy == 0.0f,
          "mf_spring1d_make / mf_spring2d_make helpers");

    /* Extreme overdamped spring stays finite (f64 promotion prevents 0*-Inf=NaN) */
    MfSpring1D s_ext = mf_spring1d_make(0.0f);
    s_ext.v = 10.0f;
    mf_spring_step(&s_ext, 100.0f, (MfSpringConfig){ 1.0e6f, 1.0e6f }, 1.0e-6f);
    CHECK(isfinite(s_ext.x) && isfinite(s_ext.v), "extreme overdamped spring stays finite");

    /* Steep / zero-slope cubic bezier bracketed solver accuracy */
    float bz_steep = mf_cubic_bezier(1.0f, 0.0f, 0.0f, 1.0f, 0.5f);
    CHECK(fabsf(bz_steep - 0.5f) < 1e-4f, "cubicBezier(1,0,0,1) midpoint exact");
    float bz_zero = mf_cubic_bezier(0.0f, 0.0f, 0.0f, 1.0f, 0.125f); /* u=0.5 -> 3*(0.25)-2*(0.125)=0.5 */
    CHECK(fabsf(bz_zero - 0.5f) < 1e-4f, "cubicBezier(0,0,0,1) t=0.125 exact == 0.5");

    /* ScrollView max_x / max_y inline helpers */
    MfScrollView sv_h;
    mf_scroll_view_init(&sv_h, 400.0f, 600.0f, 1000.0f, 500.0f);
    CHECK(fabsf(mf_scroll_view_max_x(&sv_h) - 600.0f) < 1e-4f && mf_scroll_view_max_y(&sv_h) == 0.0f,
          "mf_scroll_view_max_x / max_y helpers exact");
    CHECK(mf_scroll_view_max_x(NULL) == 0.0f && mf_scroll_view_max_y(NULL) == 0.0f, "scroll_view max helpers NULL safe");

    /* Looping timeline huge dt stays finite */
    MfTimeline tl_big;
    mf_timeline_init(&tl_big);
    uint32_t lid = mf_timeline_start_loop(&tl_big, 0.0f, 100.0f, 0.5f, MF_EASE_LINEAR, true);
    mf_timeline_tick(&tl_big, 1.0e38f);
    CHECK(isfinite(mf_timeline_value(&tl_big, lid, -1.0f)), "timeline loop huge dt finite");

    /* Shake exact zero on settling tick */
    MfShake sh2 = {0};
    mf_shake_trigger(&sh2, 0.05f, 26.0f, 5.0f);
    CHECK(!mf_shake_step(&sh2, 0.02f) && sh2.offset_x == 0.0f && sh2.offset_y == 0.0f && sh2.trauma == 0.0f,
          "shake snaps to exact zero on settling tick");
    return 0;
}

int main(void) {
    if (test_spring_timestep_invariance() != 0) return 1;
    if (test_easings_and_splines() != 0) return 1;
    if (test_scroll_view() != 0) return 1;
    if (test_timeline_scroll_pools() != 0) return 1;
    printf("test_anim: %d checks PASSED\n", g_pass);
    return 0;
}
