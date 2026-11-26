#include <metal_stdlib>
using namespace metal;

struct MfFrameUniforms {
    float2 viewport_size;
    float  backing_scale;
    float  time_sec;
};

/* =========================================================================
 * 1. Enhanced Instanced SDF Material Pipeline
 *    Modes:
 *      0 = Flat rounded rect + crisp AA border
 *      1 = Vertical linear gradient (fill -> secondary)
 *      2 = Horizontal linear gradient (fill -> secondary)
 *      3 = Sculpted concave keycap bevel + studio top specular rim
 *      4 = Anodized unibody aluminum sheen
 *      5 = Frosted Glass / Acrylic panel with luminous top-left specular rim
 *      6 = Breathing exponential spotlight halo
 *      7 = Analytic soft elevation drop shadow
 *      8 = GPU SDF Radial Progress Ring (extra.x = progress 0..1, extra.y = ring_width)
 *      9 = Animated diagonal specular shimmer bar
 * ========================================================================= */
struct MfSdfInstance {
    float4 rect;            /* x, y, w, h */
    float4 fill_color;
    float4 secondary_color;
    float4 border_color;
    float4 params;          /* x: radius, y: border_w, z: softness, w: mode */
    float4 extra;           /* mode-specific params */
    float4 clip_rect;       /* x, y, w, h */
};

struct MfSdfOut {
    float4 position [[position]];
    float2 local_px;
    float2 half_size;
    float2 screen_px;
    float4 fill_color;
    float4 secondary_color;
    float4 border_color;
    float4 params;
    float4 extra;
    float4 clip_rect;
    float  time_sec;
};

vertex MfSdfOut mf_sdf_vs(uint vid [[vertex_id]],
                          uint iid [[instance_id]],
                          constant MfFrameUniforms &u [[buffer(0)]],
                          constant MfSdfInstance *insts [[buffer(1)]]) {
    const float2 corners[6] = {
        float2(-1.0, -1.0), float2( 1.0, -1.0), float2( 1.0,  1.0),
        float2(-1.0, -1.0), float2( 1.0,  1.0), float2(-1.0,  1.0)
    };
    MfSdfInstance inst = insts[iid];
    float mode = inst.params.w;
    float pad = max(2.5f, inst.params.z * 2.5f + 3.0f);
    if (mode > 6.5f && mode < 7.5f) pad = max(pad, inst.extra.x * 2.2f + 8.0f); /* shadow spread */
    if (mode > 5.5f && mode < 6.5f) pad = max(pad, 14.0f);                     /* halo spread */

    float2 half_sz = inst.rect.zw * 0.5f;
    float2 center  = inst.rect.xy + half_sz;
    float2 local   = corners[vid] * (half_sz + float2(pad));
    float2 pos_px  = center + local;

    float2 ndc = float2((pos_px.x / u.viewport_size.x) * 2.0f - 1.0f,
                        1.0f - (pos_px.y / u.viewport_size.y) * 2.0f);

    MfSdfOut out;
    out.position        = float4(ndc, 0.0f, 1.0f);
    out.local_px        = local;
    out.half_size       = half_sz;
    out.screen_px       = pos_px;
    out.fill_color      = inst.fill_color;
    out.secondary_color = inst.secondary_color;
    out.border_color    = inst.border_color;
    out.params          = inst.params;
    out.extra           = inst.extra;
    out.clip_rect       = inst.clip_rect;
    out.time_sec        = u.time_sec;
    return out;
}

static inline float mf_sd_rbox(float2 p, float2 b, float r) {
    float rr = min(r, min(b.x, b.y));
    float2 q = abs(p) - b + float2(rr);
    return length(max(q, float2(0.0f))) + min(max(q.x, q.y), 0.0f) - rr;
}

fragment float4 mf_sdf_fs(MfSdfOut in [[stage_in]]) {
    if (in.clip_rect.z > 0.0f) {
        float2 c0 = in.clip_rect.xy;
        float2 c1 = c0 + in.clip_rect.zw;
        if (in.screen_px.x < c0.x || in.screen_px.x > c1.x ||
            in.screen_px.y < c0.y || in.screen_px.y > c1.y) {
            discard_fragment();
        }
    }

    float radius   = in.params.x;
    float border_w = in.params.y;
    float softness = max(0.65f, in.params.z);
    int   mode     = (int)round(in.params.w);

    /* Mode 7: Analytic Soft Elevation Shadow */
    if (mode == 7) {
        float blur = max(2.0f, in.extra.x);
        float d = mf_sd_rbox(in.local_px, in.half_size, radius);
        float a = exp(-max(0.0f, d) * (2.2f / blur)) * (1.0f - smoothstep(-blur * 0.4f, blur * 1.4f, d));
        float out_a = clamp(a * in.fill_color.a, 0.0f, 1.0f);
        if (out_a <= 0.002f) discard_fragment();
        return float4(in.fill_color.rgb * out_a, out_a);
    }

    /* Mode 6: Breathing Exponential Spotlight Halo */
    if (mode == 6) {
        float d = mf_sd_rbox(in.local_px, in.half_size, radius);
        float pulse = 0.72f + 0.28f * sin(in.time_sec * 3.4f);
        float glow = exp(-max(0.0f, d) * 0.30f) * smoothstep(-4.0f, 1.0f, d);
        float a = clamp(glow * pulse * in.border_color.a, 0.0f, 1.0f);
        if (a <= 0.002f) discard_fragment();
        return float4(in.border_color.rgb * a, a);
    }

    /* Mode 8: GPU SDF Radial Progress Ring */
    if (mode == 8) {
        float progress = clamp(in.extra.x, 0.0f, 1.0f);
        float rw = max(2.0f, in.extra.y);
        float outer_r = min(in.half_size.x, in.half_size.y) - 1.0f;
        float mid_r = outer_r - rw * 0.5f;
        float dist_center = length(in.local_px);
        float ring_d = abs(dist_center - mid_r) - rw * 0.5f;
        float ring_a = 1.0f - smoothstep(-0.65f, 0.65f, ring_d);
        if (ring_a <= 0.002f) discard_fragment();

        /* Clockwise angle starting from 12 o'clock (0..1) */
        float ang = atan2(in.local_px.x, -in.local_px.y);
        if (ang < 0.0f) ang += 6.2831853f;
        float norm_ang = ang / 6.2831853f;

        /* Rounded end-caps for active arc */
        float fill_mask = (progress > 0.001f && norm_ang <= progress) ? 1.0f : 0.0f;
        if (progress > 0.001f && progress < 0.999f) {
            float2 cap0 = float2(0.0f, -mid_r);
            float end_a = progress * 6.2831853f;
            float2 cap1 = float2(sin(end_a) * mid_r, -cos(end_a) * mid_r);
            float dc = min(length(in.local_px - cap0), length(in.local_px - cap1)) - rw * 0.5f;
            float cap_m = 1.0f - smoothstep(-0.65f, 0.65f, dc);
            fill_mask = max(fill_mask, cap_m);
        }

        float4 track = in.secondary_color;
        float4 active_col = in.fill_color;
        /* Subtle bright tip highlight */
        float4 col = mix(track, active_col, fill_mask);
        col.a *= ring_a;
        return float4(col.rgb * col.a, col.a);
    }

    float d = mf_sd_rbox(in.local_px, in.half_size, radius);
    float outer_alpha = 1.0f - smoothstep(-softness * 0.5f, softness * 0.5f, d);
    if (outer_alpha <= 0.001f) discard_fragment();

    float2 uv = (in.local_px / max(in.half_size, float2(1.0f))) * 0.5f + 0.5f;
    float4 col = in.fill_color;

    if (mode == 1) {
        col = mix(in.fill_color, in.secondary_color, clamp(uv.y, 0.0f, 1.0f));
    } else if (mode == 2) {
        col = mix(in.fill_color, in.secondary_color, clamp(uv.x, 0.0f, 1.0f));
    } else if (mode == 3) {
        /* Sculpted concave bevel */
        float2 n = in.local_px / max(in.half_size, float2(1.0f));
        float dish = dot(n, n);
        float top_bevel = 1.0f - smoothstep(0.0f, 2.2f, (in.local_px.y + in.half_size.y));
        float bot_shade = 1.0f - smoothstep(0.0f, 3.0f, (in.half_size.y - in.local_px.y));
        col.rgb = clamp(col.rgb + float3((0.45f - uv.y) * 0.055f + dish * 0.018f + top_bevel * 0.06f - bot_shade * 0.05f), 0.0f, 1.0f);
    } else if (mode == 4) {
        /* Anodized aluminum sheen */
        float sheen = (1.0f - uv.y) * 0.055f - uv.y * 0.035f;
        float top_rim = (1.0f - smoothstep(0.0f, 3.0f, (in.local_px.y + in.half_size.y))) * smoothstep(-2.5f, 0.0f, -d);
        float side_grad = (0.5f - abs(uv.x - 0.5f)) * 0.025f;
        col.rgb = clamp(col.rgb + float3(sheen + side_grad + top_rim * 0.08f), 0.0f, 1.0f);
    } else if (mode == 5) {
        /* Frosted glass highlight + subtle diagonal sheen + micro-dither */
        float sheen = (1.0f - uv.y) * 0.08f + (1.0f - smoothstep(0.0f, 2.0f, (in.local_px.y + in.half_size.y))) * 0.10f;
        float hash = fract(sin(dot(floor(in.screen_px), float2(12.9898f, 78.233f))) * 43758.5453f);
        col.rgb = clamp(col.rgb + float3(sheen + (hash - 0.5f) * 0.012f), 0.0f, 1.0f);
    } else if (mode == 9) {
        /* Animated diagonal shimmer highlight */
        float sweep = fract(in.time_sec * 0.65f) * 2.4f - 0.7f;
        float band = exp(-pow((uv.x - uv.y * 0.25f - sweep) * 4.5f, 2.0f));
        col.rgb = clamp(col.rgb + float3(band * 0.22f), 0.0f, 1.0f);
    }

    if (border_w > 0.01f && in.border_color.a > 0.001f) {
        float inner_alpha = 1.0f - smoothstep(-0.55f, 0.55f, d + border_w);
        float border_mask = clamp(1.0f - inner_alpha, 0.0f, 1.0f);
        float4 bcol = in.border_color;
        float out_a = bcol.a * border_mask + col.a * (1.0f - bcol.a * border_mask);
        float3 out_rgb = (bcol.rgb * bcol.a * border_mask + col.rgb * col.a * (1.0f - bcol.a * border_mask)) / max(out_a, 1e-5f);
        col = float4(out_rgb, out_a);
    }

    col.a *= outer_alpha;
    return float4(col.rgb * col.a, col.a);
}

/* =========================================================================
 * 2. CoreText / Texture Quad Pipeline (with optional soft horizontal fade)
 * ========================================================================= */
struct MfQuadUniforms {
    float4 rect;
    float4 uv_rect;
    float4 tint;
    float4 clip_rect;
};

struct MfQuadOut {
    float4 position [[position]];
    float2 uv;
    float2 screen_px;
    float4 tint;
    float4 clip_rect;
};

vertex MfQuadOut mf_quad_vs(uint vid [[vertex_id]],
                            constant MfFrameUniforms &u [[buffer(0)]],
                            constant MfQuadUniforms &q [[buffer(1)]]) {
    const float2 kPos[6] = {
        float2(0.0, 0.0), float2(1.0, 0.0), float2(1.0, 1.0),
        float2(0.0, 0.0), float2(1.0, 1.0), float2(0.0, 1.0)
    };
    float2 f = kPos[vid];
    float2 px = q.rect.xy + f * q.rect.zw;
    float2 ndc = float2((px.x / u.viewport_size.x) * 2.0f - 1.0f,
                        1.0f - (px.y / u.viewport_size.y) * 2.0f);
    MfQuadOut out;
    out.position  = float4(ndc, 0.0f, 1.0f);
    out.uv        = mix(q.uv_rect.xy, q.uv_rect.zw, f);
    out.screen_px = px;
    out.tint      = q.tint;
    out.clip_rect = q.clip_rect;
    return out;
}

fragment float4 mf_quad_fs(MfQuadOut in [[stage_in]],
                           texture2d<float> tex [[texture(0)]]) {
    float edge_fade = 1.0f;
    if (abs(in.clip_rect.z) > 0.5f) {
        bool soft_x = (in.clip_rect.z < 0.0f);
        float cw = abs(in.clip_rect.z);
        float2 c0 = in.clip_rect.xy;
        float2 c1 = c0 + float2(cw, in.clip_rect.w);
        if (in.screen_px.x < c0.x || in.screen_px.x > c1.x ||
            in.screen_px.y < c0.y || in.screen_px.y > c1.y) {
            discard_fragment();
        }
        if (soft_x) {
            edge_fade = smoothstep(c0.x, c0.x + 22.0f, in.screen_px.x) *
                        (1.0f - smoothstep(c1.x - 22.0f, c1.x, in.screen_px.x));
        }
    }
    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float4 t = tex.sample(s, in.uv);
    float a = in.tint.a * edge_fade;
    return float4(t.rgb * in.tint.rgb * a, t.a * a);
}

/* =========================================================================
 * 3. Antialiased Flowing Line / Bezier / Sparkline Pipeline
 * ========================================================================= */
struct MfLineInstance {
    float4 pts;
    float4 color;
    float  thickness;
    float  dashed;
    float  dash_offset;
    float  flow_speed;
};

struct MfLineOut {
    float4 position [[position]];
    float2 local;
    float  seg_len;
    float  half_thick;
    float  dashed;
    float  dash_offset;
    float4 color;
};

vertex MfLineOut mf_line_vs(uint vid [[vertex_id]],
                            uint iid [[instance_id]],
                            constant MfFrameUniforms &u [[buffer(0)]],
                            constant MfLineInstance *lines [[buffer(1)]]) {
    MfLineInstance ln = lines[iid];
    float2 p0 = ln.pts.xy, p1 = ln.pts.zw;
    float2 d = p1 - p0;
    float len = max(0.001f, length(d));
    float2 dir = d / len;
    float2 nrm = float2(-dir.y, dir.x);
    float ht = ln.thickness * 0.5f;
    float pad = ht + 1.6f;

    const float2 quad[6] = {
        float2(0.0, -1.0), float2(1.0, -1.0), float2(1.0, 1.0),
        float2(0.0, -1.0), float2(1.0,  1.0), float2(0.0, 1.0)
    };
    float2 q = quad[vid];
    float along = mix(-pad, len + pad, q.x);
    float perp  = q.y * pad;
    float2 px   = p0 + dir * along + nrm * perp;
    float2 ndc  = float2((px.x / u.viewport_size.x) * 2.0f - 1.0f,
                         1.0f - (px.y / u.viewport_size.y) * 2.0f);

    MfLineOut out;
    out.position    = float4(ndc, 0.0f, 1.0f);
    out.local       = float2(along, perp);
    out.seg_len     = len;
    out.half_thick  = ht;
    out.dashed      = ln.dashed;
    out.dash_offset = ln.dash_offset - u.time_sec * ln.flow_speed;
    out.color       = ln.color;
    return out;
}

fragment float4 mf_line_fs(MfLineOut in [[stage_in]]) {
    float cx = clamp(in.local.x, 0.0f, in.seg_len);
    float dist = length(in.local - float2(cx, 0.0f)) - in.half_thick;
    float a = 1.0f - smoothstep(-0.6f, 0.6f, dist);
    if (in.dashed > 0.5f) {
        float phase = fract((in.local.x + in.dash_offset) / in.dashed);
        a *= smoothstep(0.0f, 0.08f, phase) * (1.0f - smoothstep(0.54f, 0.64f, phase));
    }
    if (a <= 0.002f) discard_fragment();
    float4 c = in.color;
    c.a *= a;
    return float4(c.rgb * c.a, c.a);
}

/* =========================================================================
 * 4. GPU Instanced Luminous Particle & Ripple Disc Pipeline
 * ========================================================================= */
struct MfParticleInstance {
    float4 pos_size;   /* x, y, radius, softness (0 = soft glow spark, >0 = crisp ring stroke) */
    float4 color;      /* r, g, b, a */
};

struct MfParticleOut {
    float4 position [[position]];
    float2 local;
    float  radius;
    float  ring_w;
    float4 color;
};

vertex MfParticleOut mf_particle_vs(uint vid [[vertex_id]],
                                    uint iid [[instance_id]],
                                    constant MfFrameUniforms &u [[buffer(0)]],
                                    constant MfParticleInstance *parts [[buffer(1)]]) {
    const float2 corners[6] = {
        float2(-1.0, -1.0), float2( 1.0, -1.0), float2( 1.0,  1.0),
        float2(-1.0, -1.0), float2( 1.0,  1.0), float2(-1.0,  1.0)
    };
    MfParticleInstance pt = parts[iid];
    float r = max(1.0f, pt.pos_size.z);
    float pad = max(r * 1.25f + 1.0f, r + pt.pos_size.w * 0.5f + 2.0f);
    float2 local = corners[vid] * pad;
    float2 px = pt.pos_size.xy + local;
    float2 ndc = float2((px.x / u.viewport_size.x) * 2.0f - 1.0f,
                        1.0f - (px.y / u.viewport_size.y) * 2.0f);

    MfParticleOut out;
    out.position = float4(ndc, 0.0f, 1.0f);
    out.local    = local;
    out.radius   = r;
    out.ring_w   = pt.pos_size.w;
    out.color    = pt.color;
    return out;
}

fragment float4 mf_particle_fs(MfParticleOut in [[stage_in]]) {
    float d = length(in.local);
    float a = 0.0f;
    if (in.ring_w > 0.1f) {
        float rd = abs(d - in.radius) - in.ring_w * 0.5f;
        a = 1.0f - smoothstep(-0.7f, 0.7f, rd);
    } else {
        /* Soft luminous spark core + glow halo */
        float norm = d / max(in.radius, 1.0f);
        if (norm > 1.25f) discard_fragment();
        float core = 1.0f - smoothstep(0.35f, 0.92f, norm);
        float halo = exp(-norm * norm * 2.8f) * 0.55f;
        a = clamp(core + halo, 0.0f, 1.0f);
    }
    float out_a = a * in.color.a;
    if (out_a <= 0.002f) discard_fragment();
    return float4(in.color.rgb * out_a, out_a);
}
