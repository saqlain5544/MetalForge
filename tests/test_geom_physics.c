#include "mf_geom.h"
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static int g_pass = 0;
#define CHECK(cond, msg) do { if (!(cond)) { fprintf(stderr, "FAIL: %s (%s:%d)\n", msg, __FILE__, __LINE__); return 1; } g_pass++; } while (0)

static uint32_t g_rng = 0x12345678u;
static float rand01(void) {
    uint32_t x = g_rng;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    g_rng = x;
    return (float)(x & 0x00FFFFFFu) / 16777216.0f;
}

static int cmp_u32(const void *a, const void *b) {
    uint32_t va = *(const uint32_t *)a;
    uint32_t vb = *(const uint32_t *)b;
    return (va > vb) - (va < vb);
}

static double now_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e9 + (double)ts.tv_nsec;
}

static bool bf_ray_aabb(MfRect r, float ox, float oy, float dx, float dy, float best_t, float *out_t) {
    float tmin = 0.0f;
    float tmax = best_t;
    if (dx == 0.0f) {
        if (ox < r.x || ox > r.x + r.w) return false;
    } else {
        float inv = 1.0f / dx;
        float t0 = (r.x - ox) * inv;
        float t1 = (r.x + r.w - ox) * inv;
        if (t0 > t1) { float tmp = t0; t0 = t1; t1 = tmp; }
        if (t0 > tmin) tmin = t0;
        if (t1 < tmax) tmax = t1;
    }
    if (dy == 0.0f) {
        if (oy < r.y || oy > r.y + r.h) return false;
    } else {
        float inv = 1.0f / dy;
        float t0 = (r.y - oy) * inv;
        float t1 = (r.y + r.h - oy) * inv;
        if (t0 > t1) { float tmp = t0; t0 = t1; t1 = tmp; }
        if (t0 > tmin) tmin = t0;
        if (t1 < tmax) tmax = t1;
    }
    if (tmin <= tmax) {
        *out_t = tmin;
        return true;
    }
    return false;
}

static double seg_dist_sq(double px, double py, double ax, double ay, double bx, double by) {
    double abx = bx - ax, aby = by - ay;
    double apx = px - ax, apy = py - ay;
    double l2 = abx * abx + aby * aby;
    double t = (l2 > 1e-24) ? ((apx * abx + apy * aby) / l2) : 0.0;
    if (t < 0.0) t = 0.0;
    if (t > 1.0) t = 1.0;
    double dx = px - (ax + abx * t);
    double dy = py - (ay + aby * t);
    return dx * dx + dy * dy;
}

int main(void) {
    /* 1. Exact Orient2D predicate (including catastrophic cancellation & NaN/Inf) */
    CHECK(mf_geom_orient2d(0.0, 0.0, 1.0, 0.0, 0.0, 1.0) > 0.0, "orient2d CCW > 0");
    CHECK(mf_geom_orient2d(0.0, 0.0, 0.0, 1.0, 1.0, 0.0) < 0.0, "orient2d CW < 0");
    CHECK(mf_geom_orient2d(0.0, 0.0, 3.0, 3.0, 9.0, 9.0) == 0.0, "orient2d collinear == 0");
    double big = 1125899906842624.0; /* 2^50 */
    CHECK(mf_geom_orient2d(0.0, 0.0, big, big, big + 1.0, big) < 0.0, "orient2d exact CW at 2^50");
    CHECK(mf_geom_orient2d(0.0, 0.0, big, big, big, big + 1.0) > 0.0, "orient2d exact CCW at 2^50");
    CHECK(mf_geom_orient2d(NAN, 0.0, 1.0, 0.0, 0.0, 1.0) == 0.0, "orient2d NaN safe");
    CHECK(mf_geom_orient2d(0.0, 0.0, INFINITY, 0.0, 0.0, 1.0) == 0.0, "orient2d Inf safe");

    /* 2. Exact winding-number point-in-polygon */
    const MfVec2 concave[6] = {
        { 0.0f, 0.0f }, { 12.0f, 0.0f }, { 12.0f, 4.0f },
        { 4.0f, 4.0f }, { 4.0f, 12.0f }, { 0.0f, 12.0f }
    };
    CHECK(mf_geom_point_in_poly(2.0f, 2.0f, concave, 6), "point inside concave poly");
    CHECK(mf_geom_point_in_poly(10.0f, 2.0f, concave, 6), "point inside right arm");
    CHECK(!mf_geom_point_in_poly(8.0f, 8.0f, concave, 6), "point outside concave notch");
    CHECK(mf_geom_point_in_poly(4.0f, 8.0f, concave, 6), "point on edge inclusive");
    CHECK(!mf_geom_point_in_poly(2.0f, 2.0f, NULL, 6), "point_in_poly NULL safe");
    CHECK(!mf_geom_point_in_poly(NAN, 2.0f, concave, 6), "point_in_poly NaN safe");

    /* 3. Andrew's Monotone Chain Convex Hull (O(N log N), zero alloc, in-place safe) */
    MfVec2 cloud[128];
    cloud[0] = (MfVec2){ -50.0f, -50.0f };
    cloud[1] = (MfVec2){  50.0f, -50.0f };
    cloud[2] = (MfVec2){  50.0f,  50.0f };
    cloud[3] = (MfVec2){ -50.0f,  50.0f };
    for (int i = 4; i < 126; i++) {
        cloud[i].x = -45.0f + rand01() * 90.0f;
        cloud[i].y = -45.0f + rand01() * 90.0f;
    }
    cloud[126] = (MfVec2){ 0.0f, -50.0f }; /* collinear on bottom edge */
    cloud[127] = (MfVec2){ NAN, 0.0f };    /* non-finite ignored */

    MfVec2 hull[128];
    uint32_t hn = mf_geom_convex_hull(cloud, 128, hull, 128);
    CHECK(hn == 4, "convex hull produces exact 4 outer corners");
    for (uint32_t i = 0; i < hn; i++) {
        MfVec2 a = hull[i];
        MfVec2 b = hull[(i + 1) % hn];
        MfVec2 c = hull[(i + 2) % hn];
        CHECK(mf_geom_orient2d(a.x, a.y, b.x, b.y, c.x, c.y) > 0.0, "convex hull strictly CCW");
    }
    CHECK(mf_geom_convex_hull(NULL, 10, hull, 10) == 0, "convex hull NULL safe");
    CHECK(mf_geom_convex_hull(cloud, 128, cloud, 128) == 4, "convex hull in-place alias safe");

    /* 4. Iterative RDP polyline simplification (ratio + strict epsilon bound) */
    MfVec2 poly[600];
    for (int i = 0; i < 600; i++) {
        float t = (float)i / 599.0f;
        poly[i].x = t * 500.0f;
        poly[i].y = sinf(t * 6.2831853f) * 45.0f + cosf(t * 70.0f) * 0.4f;
    }
    MfVec2 simp[600];
    const float eps = 1.5f;
    uint32_t sn = mf_geom_simplify_rdp(poly, 600, eps, simp, 600);
    CHECK(sn >= 4 && sn < 90, "RDP compresses 600 points significantly");
    CHECK(simp[0].x == poly[0].x && simp[sn - 1].x == poly[599].x, "RDP preserves endpoints");
    double max_err = 0.0;
    for (int i = 0; i < 600; i++) {
        double best = 1e30;
        for (uint32_t j = 0; j + 1 < sn; j++) {
            double d2 = seg_dist_sq(poly[i].x, poly[i].y, simp[j].x, simp[j].y, simp[j + 1].x, simp[j + 1].y);
            if (d2 < best) best = d2;
        }
        double err = sqrt(best);
        if (err > max_err) max_err = err;
    }
    CHECK(max_err <= (double)eps + 1e-3, "RDP guarantees max deviation <= epsilon");
    CHECK(mf_geom_simplify_rdp(NULL, 10, 1.0f, simp, 10) == 0, "RDP NULL safe");

    /* 5. Analytic 2D SDFs + IQ Smooth-Min */
    CHECK(fabsf(mf_sdf_rounded_box(0.0f, 0.0f, 30.0f, 20.0f, 5.0f) - (-20.0f)) < 1e-4f, "SDF rounded box interior");
    CHECK(fabsf(mf_sdf_rounded_box(30.0f, 0.0f, 30.0f, 20.0f, 5.0f)) < 1e-4f, "SDF rounded box boundary");
    CHECK(fabsf(mf_sdf_segment(5.0f, 4.0f, 0.0f, 0.0f, 10.0f, 0.0f) - 4.0f) < 1e-4f, "SDF segment perpendicular");
    CHECK(fabsf(mf_sdf_smin(2.0f, 2.0f, 4.0f) - 1.0f) < 1e-4f, "SDF smin blends equal distances by k/4");
    CHECK(fabsf(mf_sdf_smin(1.0f, 9.0f, 4.0f) - 1.0f) < 1e-4f, "SDF smin exact outside blend radius");
    CHECK(isfinite(mf_sdf_rounded_box(NAN, 0.0f, 10.0f, 10.0f, 2.0f)), "SDF NaN safe");

    /* 6. Flat Zero-Alloc 2D BVH: 1000-item exact parity vs brute force + latency */
    MfRect rects[1000];
    uint32_t ids[1000];
    for (int i = 0; i < 1000; i++) {
        rects[i] = (MfRect){
            rand01() * 2000.0f - 1000.0f,
            rand01() * 2000.0f - 1000.0f,
            8.0f + rand01() * 40.0f,
            8.0f + rand01() * 40.0f
        };
        ids[i] = (uint32_t)(i + 1000);
    }

    MfBvh2D bvh;
    double t0 = now_ns();
    mf_bvh_build(&bvh, rects, ids, 1000);
    double build_us = (now_ns() - t0) / 1000.0;
    CHECK(bvh.item_count == 1000, "BVH built with 1000 items");
    CHECK(bvh.node_count > 0 && bvh.node_count <= MF_BVH_MAX_NODES, "BVH node count valid");

    uint32_t bvh_hits[1000], bf_hits[1000];
    double q_t0 = now_ns();
    for (int q = 0; q < 64; q++) {
        MfRect qr = {
            rand01() * 1800.0f - 900.0f,
            rand01() * 1800.0f - 900.0f,
            30.0f + rand01() * 300.0f,
            30.0f + rand01() * 300.0f
        };
        uint32_t bn = mf_bvh_query_rect(&bvh, qr, bvh_hits, 1000);
        uint32_t fn = 0;
        for (int i = 0; i < 1000; i++) {
            if (rects[i].x <= qr.x + qr.w && rects[i].x + rects[i].w >= qr.x &&
                rects[i].y <= qr.y + qr.h && rects[i].y + rects[i].h >= qr.y) {
                bf_hits[fn++] = ids[i];
            }
        }
        CHECK(bn == fn, "BVH rect query hit count == brute force");
        qsort(bvh_hits, bn, sizeof(uint32_t), cmp_u32);
        qsort(bf_hits, fn, sizeof(uint32_t), cmp_u32);
        CHECK(memcmp(bvh_hits, bf_hits, bn * sizeof(uint32_t)) == 0, "BVH rect query exact set parity");
    }
    double query_us = (now_ns() - q_t0) / (64.0 * 1000.0);

    double r_t0 = now_ns();
    for (int ri = 0; ri < 128; ri++) {
        float ox = rand01() * 2200.0f - 1100.0f;
        float oy = rand01() * 2200.0f - 1100.0f;
        float dx, dy;
        if (ri == 0)      { dx = 0.0f; dy = 1.0f; }
        else if (ri == 1) { dx = 1.0f; dy = 0.0f; }
        else {
            float ang = rand01() * 6.2831853f;
            dx = cosf(ang);
            dy = sinf(ang);
        }
        uint32_t b_id = 0;
        float b_t = 0.0f;
        bool b_hit = mf_bvh_raycast(&bvh, ox, oy, dx, dy, 2500.0f, &b_id, &b_t);

        bool f_hit = false;
        uint32_t f_id = 0;
        float f_t = 2500.0f;
        for (int i = 0; i < 1000; i++) {
            float ht = 0.0f;
            if (bf_ray_aabb(rects[i], ox, oy, dx, dy, f_t, &ht)) {
                if (!f_hit || ht < f_t || (ht == f_t && ids[i] < f_id)) {
                    f_hit = true;
                    f_t = ht;
                    f_id = ids[i];
                }
            }
        }
        CHECK(b_hit == f_hit, "BVH raycast hit bool == brute force");
        if (f_hit) {
            CHECK(b_id == f_id, "BVH raycast nearest hit ID == brute force");
            CHECK(fabsf(b_t - f_t) < 1e-3f, "BVH raycast nearest t == brute force");
        }
    }
    double ray_us = (now_ns() - r_t0) / (128.0 * 1000.0);

    /* NULL / NaN BVH safety */
    CHECK(mf_bvh_query_rect(NULL, (MfRect){0, 0, 10, 10}, bvh_hits, 10) == 0, "BVH query NULL safe");
    CHECK(!mf_bvh_raycast(&bvh, NAN, 0.0f, 1.0f, 0.0f, 100.0f, NULL, NULL), "BVH raycast NaN safe");

    /* 7. One-Euro Adaptive Low-Pass Filter */
    MfOneEuroFilter euro;
    mf_one_euro_init(&euro, 1.0f, 0.05f, 1.0f);
    float max_jitter = 0.0f;
    for (int i = 0; i < 240; i++) {
        float y = mf_one_euro_step(&euro, 50.0f + ((i & 1) ? 2.0f : -2.0f), 1.0f / 120.0f);
        if (i >= 120) {
            float dev = fabsf(y - 50.0f);
            if (dev > max_jitter) max_jitter = dev;
        }
    }
    CHECK(max_jitter < 0.35f, "One-Euro strongly attenuates slow jitter");
    float target = 50.0f, y_fast = 50.0f;
    for (int i = 0; i < 60; i++) {
        target += 25.0f;
        y_fast = mf_one_euro_step(&euro, target, 1.0f / 120.0f);
    }
    CHECK(fabsf(target - y_fast) < 12.0f, "One-Euro tracks fast stroke with low lag");
    CHECK(mf_one_euro_step(&euro, NAN, 1.0f / 120.0f) == y_fast, "One-Euro NaN safe");
    CHECK(mf_one_euro_step(&euro, 999.0f, 0.0f) == y_fast, "One-Euro zero dt safe");
    CHECK(mf_one_euro_step(NULL, 1.0f, 0.016f) == 0.0f, "One-Euro NULL safe");

    /* 8. XPBD 2D Soft-Body / Elastic Chain Physics (1000 steps + latency) */
    MfXpbdWorld world;
    mf_xpbd_init(&world, 0.0f, 980.0f, 0.35f);
    mf_xpbd_set_bounds(&world, (MfRect){ 0.0f, 0.0f, 800.0f, 600.0f }, 0.4f);
    for (uint32_t i = 0; i < 16; i++) {
        int32_t idx = mf_xpbd_add_particle(&world, 400.0f + (float)i * 20.0f, 40.0f, (i == 0) ? 0.0f : 1.0f, 6.0f);
        CHECK(idx == (int32_t)i, "XPBD particle added");
        if (i > 0) {
            CHECK(mf_xpbd_add_distance_constraint(&world, i - 1, i, 20.0f, 1e-5f) >= 0, "XPBD distance constraint added");
        }
    }
    mf_xpbd_pin(&world, 0, true, 400.0f, 40.0f);
    mf_xpbd_impulse(&world, 15, 1000.0f, -200.0f);
    mf_xpbd_impulse(&world, 15, NAN, INFINITY);
    mf_xpbd_step(&world, NAN, 8);
    mf_xpbd_step(&world, -0.5f, 8);

    double xpbd_t0 = now_ns();
    for (int step = 0; step < 1000; step++) {
        mf_xpbd_step(&world, 1.0f / 120.0f, 8);
    }
    double xpbd_step_us = (now_ns() - xpbd_t0) / (1000.0 * 1000.0);

    CHECK(fabsf(world.particles[0].x - 400.0f) < 1e-4f && fabsf(world.particles[0].y - 40.0f) < 1e-4f, "XPBD anchor pinned");
    for (uint32_t i = 0; i < 16; i++) {
        CHECK(isfinite(world.particles[i].x) && isfinite(world.particles[i].y), "XPBD particle position finite");
        CHECK(world.particles[i].x >= 0.0f && world.particles[i].x <= 800.0f, "XPBD particle within X bounds");
        CHECK(world.particles[i].y >= 0.0f && world.particles[i].y <= 600.0f, "XPBD particle within Y bounds");
        if (i > 0) {
            float dx = world.particles[i].x - world.particles[i - 1].x;
            float dy = world.particles[i].y - world.particles[i - 1].y;
            float dist = sqrtf(dx * dx + dy * dy);
            CHECK(fabsf(dist - 20.0f) < 2.0f, "XPBD link length preserved after 1000 steps");
        }
    }
    CHECK(world.particles[15].y > 280.0f, "XPBD chain hangs under gravity");

    /* 9. C-ABI struct parity & regression guards */
    _Static_assert(sizeof(MfVec2) == 8, "MfVec2 ABI size");
    _Static_assert(sizeof(MfBvhNode) == 24, "MfBvhNode ABI size");
    _Static_assert(sizeof(MfBvhItem) == 20, "MfBvhItem ABI size");
    _Static_assert(sizeof(MfBvh2D) == 69640, "MfBvh2D ABI size");
    _Static_assert(sizeof(MfOneEuroFilter) == 24, "MfOneEuroFilter ABI size");
    _Static_assert(sizeof(MfXpbdParticle) == 36, "MfXpbdParticle ABI size");
    _Static_assert(sizeof(MfXpbdDistConstraint) == 20, "MfXpbdDistConstraint ABI size");
    _Static_assert(sizeof(MfXpbdWorld) == 9772, "MfXpbdWorld ABI size");

    /* Extreme 1e300 orient2d scaling */
    CHECK(mf_geom_orient2d(0.0, 0.0, 1.0e300, 0.0, 0.0, 1.0e300) > 0.0, "orient2d 1e300 CCW > 0");

    /* Large convexHull (> 256 points) */
    MfVec2 big_cloud[320];
    big_cloud[0] = (MfVec2){ -20.0f, -20.0f };
    big_cloud[1] = (MfVec2){  20.0f, -20.0f };
    big_cloud[2] = (MfVec2){  20.0f,  20.0f };
    big_cloud[3] = (MfVec2){ -20.0f,  20.0f };
    for (int i = 4; i < 320; i++) {
        big_cloud[i] = (MfVec2){ -15.0f + rand01() * 30.0f, -15.0f + rand01() * 30.0f };
    }
    MfVec2 big_hull[320];
    CHECK(mf_geom_convex_hull(big_cloud, 320, big_hull, 320) == 4, "convex_hull large path (>256 pts) exact");

    /* BVH equal-centroid rects + subnormal raycast on AABB edge */
    MfRect eq_rects[128];
    for (int i = 0; i < 128; i++) {
        float s = (float)((i % 4) + 1) * 4.0f;
        eq_rects[i] = (MfRect){ 10.0f - s * 0.5f, 10.0f - s * 0.5f, s, s };
    }
    MfBvh2D bvh_eq;
    mf_bvh_build(&bvh_eq, eq_rects, NULL, 128);
    CHECK(mf_bvh_query_rect(&bvh_eq, (MfRect){ 9.5f, 9.5f, 1.0f, 1.0f }, bvh_hits, 128) == 128,
          "BVH equal-centroid build & query exact");

    MfRect single_box[1] = { { 0.0f, 10.0f, 20.0f, 20.0f } };
    mf_bvh_build(&bvh_eq, single_box, NULL, 1);
    uint32_t sub_id = 999;
    float sub_t = 0.0f;
    CHECK(mf_bvh_raycast(&bvh_eq, 0.0f, 0.0f, 1.0e-40f, 1.0f, 100.0f, &sub_id, &sub_t) &&
          sub_id == 0 && fabsf(sub_t - 10.0f) < 1e-4f,
          "BVH raycast subnormal dx on edge hits accurately");

    /* XPBD subnormal mass (1e-40) safely treated as static */
    MfXpbdWorld w_sub;
    mf_xpbd_init(&w_sub, 0.0f, 980.0f, 0.2f);
    CHECK(mf_xpbd_add_particle(&w_sub, 0.0f, 0.0f, 1.0e-40f, 2.0f) == 0, "XPBD adds subnormal-mass particle");
    CHECK(w_sub.particles[0].inv_mass == 0.0f && w_sub.particles[0].pinned, "XPBD subnormal mass guarded as static");
    mf_xpbd_step(&w_sub, 1.0e-8f, 32);
    CHECK(isfinite(w_sub.particles[0].x) && isfinite(w_sub.particles[0].y), "XPBD tiny dt remains finite");

    printf("test_geom_physics: %d checks PASSED | BVH-1000 build=%.1fus rectQuery=%.2fus raycast=%.2fus | XPBD-16x8 step=%.2fus\n",
           g_pass, build_us, query_us, ray_us, xpbd_step_us);
    return 0;
}
