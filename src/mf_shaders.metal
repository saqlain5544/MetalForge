#include <metal_stdlib>
using namespace metal;

struct MfFrameUniforms {
    float2 viewport_size;
    float  backing_scale;
    float  time_sec;
};

static inline float mf_sd_rbox(float2 p, float2 b, float r) {
    float rr = min(r, min(b.x, b.y));
    float2 q = abs(p) - b + float2(rr);
    return length(max(q, float2(0.0f))) + min(max(q.x, q.y), 0.0f) - rr;
}

static inline float mf_rounded_clip_alpha(float2 screen_px, float4 rclip_rect, float rclip_radius) {
    if (rclip_rect.z <= 0.0f || rclip_rect.w <= 0.0f || rclip_radius <= 0.01f) {
        return 1.0f;
    }
    float2 half_sz = rclip_rect.zw * 0.5f;
    float2 center  = rclip_rect.xy + half_sz;
    float d = mf_sd_rbox(screen_px - center, half_sz, rclip_radius);
    return 1.0f - smoothstep(-0.6f, 0.6f, d);
}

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
 *     10 = Smooth 4-corner iridescent aurora mesh gradient + IGN micro-dither (extra.x = phase)
 *     11 = Concentric radial spectrum visualizer / sonar ring (extra: energy, phase, thickness, harmonics)
 *     12 = Analytic pixel-crisp CAD blueprint dot/crosshair/grid (extra: spacing, scrollX, scrollY, style)
 *     13 = Real-Time Half-Res Dual-Kawase GPU Backdrop Blur (rendered via mf_backdrop_blur_fs)
 *     14 = Analytical Sine-Wave Diagnostic Squiggle Underline (extra: wavelength, amplitude, thickness, phase)
 * ========================================================================= */
struct MfSdfInstance {
    float4 rect;            /* x, y, w, h */
    float4 fill_color;
    float4 secondary_color;
    float4 border_color;
    float4 params;          /* x: radius, y: border_w, z: softness, w: mode */
    float4 extra;           /* mode-specific params */
    float4 clip_rect;       /* explicit clip x, y, w, h */
    float4 rclip_rect;      /* active rounded clip stack x, y, w, h */
    float4 rclip_params;    /* x: rounded clip radius (0 = disabled) */
};

struct MfSdfOut {
    float4 position [[position]];
    float2 local_px;
    float2 half_size;
    float2 screen_px;
    float2 viewport_size;
    float4 fill_color;
    float4 secondary_color;
    float4 border_color;
    float4 params;
    float4 extra;
    float4 clip_rect;
    float4 rclip_rect;
    float  rclip_radius;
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
    if (mode > 13.5f && mode < 14.5f) {
        float amp = inst.extra.y > 0.0f ? inst.extra.y : 1.5f;
        float thk = inst.extra.z > 0.0f ? inst.extra.z : 1.25f;
        pad = max(pad, amp + thk + 2.0f);
    }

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
    out.viewport_size   = u.viewport_size;
    out.fill_color      = inst.fill_color;
    out.secondary_color = inst.secondary_color;
    out.border_color    = inst.border_color;
    out.params          = inst.params;
    out.extra           = inst.extra;
    out.clip_rect       = inst.clip_rect;
    out.rclip_rect      = inst.rclip_rect;
    out.rclip_radius    = inst.rclip_params.x;
    out.time_sec        = u.time_sec;
    return out;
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

    float rclip_a = mf_rounded_clip_alpha(in.screen_px, in.rclip_rect, in.rclip_radius);
    if (rclip_a <= 0.002f) discard_fragment();

    float radius   = in.params.x;
    float border_w = in.params.y;
    float softness = max(0.65f, in.params.z);
    int   mode     = (int)round(in.params.w);

    /* Mode 7: Analytic Soft Elevation Shadow */
    if (mode == 7) {
        float blur = max(2.0f, in.extra.x);
        float d = mf_sd_rbox(in.local_px, in.half_size, radius);
        float a = exp(-max(0.0f, d) * (2.2f / blur)) * (1.0f - smoothstep(-blur * 0.4f, blur * 1.4f, d));
        float out_a = clamp(a * in.fill_color.a * rclip_a, 0.0f, 1.0f);
        if (out_a <= 0.002f) discard_fragment();
        return float4(in.fill_color.rgb * out_a, out_a);
    }

    /* Mode 6: Breathing Exponential Spotlight Halo */
    if (mode == 6) {
        float d = mf_sd_rbox(in.local_px, in.half_size, radius);
        float pulse = 0.72f + 0.28f * sin(in.time_sec * 3.4f);
        float glow = exp(-max(0.0f, d) * 0.30f) * smoothstep(-4.0f, 1.0f, d);
        float a = clamp(glow * pulse * in.border_color.a * rclip_a, 0.0f, 1.0f);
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
        float4 col = mix(track, active_col, fill_mask);
        col.a *= ring_a * rclip_a;
        return float4(col.rgb * col.a, col.a);
    }

    /* Mode 11: Concentric Radial Spectrum Visualizer / Sonar Equalizer Ring */
    if (mode == 11) {
        float energy    = clamp(in.extra.x, 0.0f, 2.0f);
        float phase     = in.extra.y;
        float rw        = max(1.5f, in.extra.z > 0.0f ? in.extra.z : 3.0f);
        float harmonics = clamp(in.extra.w > 0.0f ? round(in.extra.w) : 6.0f, 1.0f, 32.0f);

        float max_r = max(4.0f, min(in.half_size.x, in.half_size.y) - 2.0f);
        float r     = length(in.local_px);
        float ang   = atan2(in.local_px.y, in.local_px.x);

        float wave1 = sin(ang * harmonics + phase * 2.4f);
        float wave2 = 0.5f * cos(ang * (harmonics * 2.0f) - phase * 3.6f);
        float amp   = energy * max_r * 0.14f;
        float base_r   = max_r * 0.68f;
        float target_r = base_r + amp * (wave1 + wave2) * 0.65f;

        /* Analytical gradient correction keeps ring thickness crisp across high harmonics */
        float dr_dtheta = amp * 0.65f * (harmonics * cos(ang * harmonics + phase * 2.4f) -
                                         harmonics * sin(ang * (harmonics * 2.0f) - phase * 3.6f));
        float grad_len = sqrt(1.0f + (dr_dtheta * dr_dtheta) / max(target_r * target_r, 4.0f));
        float d_main   = (abs(r - target_r) / grad_len) - rw * 0.5f;
        float a_main   = 1.0f - smoothstep(-0.65f, 0.65f, d_main);

        /* Inner concentric harmonic ring */
        float inner_h = max(1.0f, round(harmonics * 0.5f));
        float inner_r = max_r * 0.44f + amp * 0.35f * sin(ang * inner_h - phase * 1.8f);
        float d_inner = abs(r - inner_r) - max(1.0f, rw * 0.45f) * 0.5f;
        float a_inner = (1.0f - smoothstep(-0.65f, 0.65f, d_inner)) * (0.42f + 0.35f * clamp(energy, 0.0f, 1.0f));

        /* Expanding concentric sonar pulse ring */
        float sonar_t = fract(phase * 0.35f);
        float sonar_r = mix(base_r, max_r, sonar_t);
        float d_sonar = abs(r - sonar_r) - 0.85f;
        float a_sonar = (1.0f - smoothstep(-0.65f, 0.65f, d_sonar)) * (1.0f - sonar_t) * (0.35f + 0.45f * clamp(energy, 0.0f, 1.0f));

        /* Soft radial bloom around active equalizer ring */
        float glow = exp(-max(0.0f, d_main) * (0.32f / max(rw * 0.25f, 0.5f))) * (0.26f + 0.24f * clamp(energy, 0.0f, 1.0f));

        float total_a = clamp((a_main + a_inner * 0.8f + a_sonar * 0.7f + glow * 0.5f) * in.fill_color.a * rclip_a, 0.0f, 1.0f);
        if (total_a <= 0.002f) discard_fragment();

        float3 main_rgb = mix(in.fill_color.rgb, in.secondary_color.rgb, (0.5f + 0.5f * wave1) * 0.45f);
        float3 out_rgb  = mix(in.secondary_color.rgb, main_rgb, clamp(a_main + glow * 0.6f, 0.0f, 1.0f));
        return float4(out_rgb * total_a, total_a);
    }

    /* Mode 14: Analytical Sine-Wave Diagnostic Squiggle Underline (IDE Errors/Warnings in 1 Quad) */
    if (mode == 14) {
        float wavelength = max(2.0f, in.extra.x > 0.0f ? in.extra.x : 6.0f);
        float amplitude  = max(0.35f, in.extra.y > 0.0f ? in.extra.y : 1.5f);
        float thickness  = max(0.5f, in.extra.z > 0.0f ? in.extra.z : 1.25f);
        float phase      = in.extra.w;

        float k = 6.2831853f / wavelength;
        float x = in.local_px.x + in.half_size.x;
        float y_wave = amplitude * sin(x * k + phase);
        float dy_dx  = amplitude * k * cos(x * k + phase);
        float grad_len = sqrt(1.0f + dy_dx * dy_dx);
        float d_wave = (abs(in.local_px.y - y_wave) / grad_len) - (thickness * 0.5f);

        float cap_d = abs(in.local_px.x) - in.half_size.x;
        float cap_a = 1.0f - smoothstep(-0.55f, 0.55f, cap_d);
        float wave_a = (1.0f - smoothstep(-0.55f, 0.55f, d_wave)) * cap_a;

        float out_a = clamp(wave_a * in.fill_color.a * rclip_a, 0.0f, 1.0f);
        if (out_a <= 0.002f) discard_fragment();
        return float4(in.fill_color.rgb * out_a, out_a);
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
    } else if (mode == 10) {
        /* Mode 10: Smooth 4-corner iridescent aurora mesh gradient + IGN micro-dither */
        float phase = in.extra.x + in.time_sec * 0.35f;
        float2 uvc = clamp(uv, float2(0.0f), float2(1.0f));
        float wx = clamp(uvc.x + 0.14f * sin(uvc.y * 3.14159265f + phase), 0.0f, 1.0f);
        float wy = clamp(uvc.y + 0.14f * cos(uvc.x * 3.14159265f - phase * 0.8f), 0.0f, 1.0f);

        float3 c00 = in.fill_color.rgb;
        float3 c11 = in.secondary_color.rgb;
        float3 mid = mix(c00, c11, 0.5f);
        float3 c10 = clamp(mid + float3(0.12f * sin(phase),
                                        0.10f * sin(phase + 2.094395f),
                                        0.14f * sin(phase + 4.188790f)), 0.0f, 1.0f);
        float3 c01 = clamp(mix(c11, c00, 0.35f) + float3(0.10f * cos(phase * 0.7f + 1.0f),
                                                         0.12f * cos(phase * 0.7f + 3.1f),
                                                         0.10f * cos(phase * 0.7f + 5.2f)), 0.0f, 1.0f);
        float3 mesh_rgb = mix(mix(c00, c10, wx), mix(c01, c11, wx), wy);

        float ribbon = exp(-pow((uvc.y - 0.5f - 0.22f * sin(uvc.x * 4.2f + phase)) * 4.0f, 2.0f));
        mesh_rgb += float3(0.09f, 0.11f, 0.14f) * ribbon;

        /* Interleaved Gradient Noise (blue-noise-like micro-dither eliminates 8-bit banding) */
        float ign = fract(52.9829189f * fract(dot(floor(in.screen_px), float2(0.06711056f, 0.00583715f))));
        float dither = (ign - 0.5f) / 128.0f;
        col.rgb = clamp(mesh_rgb + float3(dither), 0.0f, 1.0f);
        col.a = mix(in.fill_color.a, in.secondary_color.a, 0.5f);
    } else if (mode == 12) {
        /* Mode 12: Analytic pixel-crisp CAD/Studio blueprint dot & crosshair grid */
        float spacing = max(4.0f, in.extra.x > 0.0f ? in.extra.x : 24.0f);
        float2 p = in.local_px + in.half_size + in.extra.yz;
        float2 cell = p - spacing * round(p / spacing);
        float2 ad = abs(cell);
        float px_w = max(0.5f, length(fwidth(p)) * 0.5f);
        float style = in.extra.w;
        float pattern = 0.0f;

        if (style < 0.5f) {
            /* Dot matrix with subtle major 4x4 anchor dots */
            float dot_r = max(0.85f, px_w * 1.15f);
            float d_dot = length(cell) - dot_r;
            pattern = 1.0f - smoothstep(-px_w * 0.6f, px_w * 0.6f, d_dot);
            float major_sp = spacing * 4.0f;
            float2 mcell = p - major_sp * round(p / major_sp);
            float d_mdot = length(mcell) - (dot_r * 1.55f);
            float major_dot = 1.0f - smoothstep(-px_w * 0.6f, px_w * 0.6f, d_mdot);
            pattern = max(pattern * 0.65f, major_dot);
        } else if (style < 1.5f) {
            /* Crosshair ticks at intersections + subtle minor grid lines */
            float arm = min(spacing * 0.22f, 5.0f);
            float half_lw = max(0.45f, px_w * 0.55f);
            float h_arm = (1.0f - smoothstep(-px_w * 0.5f, px_w * 0.5f, ad.y - half_lw)) *
                          (1.0f - smoothstep(-px_w * 0.5f, px_w * 0.5f, ad.x - arm));
            float v_arm = (1.0f - smoothstep(-px_w * 0.5f, px_w * 0.5f, ad.x - half_lw)) *
                          (1.0f - smoothstep(-px_w * 0.5f, px_w * 0.5f, ad.y - arm));
            float cross = max(h_arm, v_arm);
            float line_d = min(ad.x, ad.y) - half_lw * 0.8f;
            float minor_line = (1.0f - smoothstep(-px_w * 0.5f, px_w * 0.5f, line_d)) * 0.28f;
            pattern = max(minor_line, cross);
        } else {
            /* Full minor + 4x4 major blueprint line grid */
            float half_lw = max(0.42f, px_w * 0.5f);
            float d_minor = min(ad.x, ad.y) - half_lw;
            float minor_g = (1.0f - smoothstep(-px_w * 0.5f, px_w * 0.5f, d_minor)) * 0.42f;
            float major_sp = spacing * 4.0f;
            float2 mcell = p - major_sp * round(p / major_sp);
            float d_major = min(abs(mcell.x), abs(mcell.y)) - (half_lw * 1.35f);
            float major_g = 1.0f - smoothstep(-px_w * 0.5f, px_w * 0.5f, d_major);
            pattern = max(minor_g, major_g);
        }

        float grid_a = clamp(pattern * in.secondary_color.a, 0.0f, 1.0f);
        col.rgb = mix(col.rgb, in.secondary_color.rgb, grid_a);
        col.a = max(col.a, grid_a);
    }

    if (border_w > 0.01f && in.border_color.a > 0.001f) {
        float inner_alpha = 1.0f - smoothstep(-0.55f, 0.55f, d + border_w);
        float border_mask = clamp(1.0f - inner_alpha, 0.0f, 1.0f);
        float4 bcol = in.border_color;
        float out_a = bcol.a * border_mask + col.a * (1.0f - bcol.a * border_mask);
        float3 out_rgb = (bcol.rgb * bcol.a * border_mask + col.rgb * col.a * (1.0f - bcol.a * border_mask)) / max(out_a, 1e-5f);
        col = float4(out_rgb, out_a);
    }

    col.a *= outer_alpha * rclip_a;
    return float4(col.rgb * col.a, col.a);
}

/* =========================================================================
 * 1B. Real-Time Dual-Kawase GPU Backdrop Blur Pipeline (Mode 13)
 * ========================================================================= */
struct MfFullscreenOut {
    float4 position [[position]];
    float2 uv;
};

struct MfKawaseUniforms {
    float2 texel_size;
    float  offset;
    float  _pad;
};

vertex MfFullscreenOut mf_fullscreen_vs(uint vid [[vertex_id]]) {
    const float2 pos[3] = {
        float2(-1.0f, -1.0f),
        float2( 3.0f, -1.0f),
        float2(-1.0f,  3.0f)
    };
    const float2 uv[3] = {
        float2(0.0f, 1.0f),
        float2(2.0f, 1.0f),
        float2(0.0f, -1.0f)
    };
    MfFullscreenOut out;
    out.position = float4(pos[vid], 0.0f, 1.0f);
    out.uv = uv[vid];
    return out;
}

fragment float4 mf_blit_fs(MfFullscreenOut in [[stage_in]],
                           texture2d<float> srcTex [[texture(0)]]) {
    constexpr sampler s(mag_filter::nearest, min_filter::nearest, address::clamp_to_edge);
    return srcTex.sample(s, in.uv);
}

fragment float4 mf_kawase_down_fs(MfFullscreenOut in [[stage_in]],
                                  constant MfKawaseUniforms &k [[buffer(0)]],
                                  texture2d<float> srcTex [[texture(0)]]) {
    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float2 hp = k.texel_size * k.offset;
    float4 sum = srcTex.sample(s, in.uv) * 4.0f;
    sum += srcTex.sample(s, in.uv - hp);
    sum += srcTex.sample(s, in.uv + hp);
    sum += srcTex.sample(s, in.uv + float2(hp.x, -hp.y));
    sum += srcTex.sample(s, in.uv - float2(hp.x, -hp.y));
    return sum * (1.0f / 8.0f);
}

fragment float4 mf_kawase_up_fs(MfFullscreenOut in [[stage_in]],
                                constant MfKawaseUniforms &k [[buffer(0)]],
                                texture2d<float> srcTex [[texture(0)]]) {
    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float2 hp = k.texel_size * k.offset;
    float4 sum = float4(0.0f);
    sum += srcTex.sample(s, in.uv + float2(-hp.x * 2.0f,  0.0f));
    sum += srcTex.sample(s, in.uv + float2(-hp.x,         hp.y)) * 2.0f;
    sum += srcTex.sample(s, in.uv + float2( 0.0f,         hp.y * 2.0f));
    sum += srcTex.sample(s, in.uv + float2( hp.x,         hp.y)) * 2.0f;
    sum += srcTex.sample(s, in.uv + float2( hp.x * 2.0f,  0.0f));
    sum += srcTex.sample(s, in.uv + float2( hp.x,        -hp.y)) * 2.0f;
    sum += srcTex.sample(s, in.uv + float2( 0.0f,        -hp.y * 2.0f));
    sum += srcTex.sample(s, in.uv + float2(-hp.x,        -hp.y)) * 2.0f;
    return sum * (1.0f / 12.0f);
}

fragment float4 mf_backdrop_blur_fs(MfSdfOut in [[stage_in]],
                                    texture2d<float> blurTex [[texture(0)]]) {
    if (in.clip_rect.z > 0.0f) {
        float2 c0 = in.clip_rect.xy;
        float2 c1 = c0 + in.clip_rect.zw;
        if (in.screen_px.x < c0.x || in.screen_px.x > c1.x ||
            in.screen_px.y < c0.y || in.screen_px.y > c1.y) {
            discard_fragment();
        }
    }

    float rclip_a = mf_rounded_clip_alpha(in.screen_px, in.rclip_rect, in.rclip_radius);
    if (rclip_a <= 0.002f) discard_fragment();

    float radius   = in.params.x;
    float border_w = in.params.y;
    float softness = max(0.65f, in.params.z);

    float d = mf_sd_rbox(in.local_px, in.half_size, radius);
    float outer_alpha = 1.0f - smoothstep(-softness * 0.5f, softness * 0.5f, d);
    if (outer_alpha <= 0.001f) discard_fragment();

    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float2 screen_uv = clamp(in.screen_px / max(in.viewport_size, float2(1.0f)), float2(0.0f), float2(1.0f));
    float4 bg = blurTex.sample(s, screen_uv);

    /* Vibrancy saturation boost (Apple macOS frosted acrylic feel) */
    float sat = in.extra.y > 0.01f ? in.extra.y : 1.28f;
    float luma = dot(bg.rgb, float3(0.2126f, 0.7152f, 0.0722f));
    float3 sat_rgb = clamp(mix(float3(luma), bg.rgb, sat), 0.0f, 1.0f);

    /* Blend frosted tint color over blurred backdrop */
    float tint_a = clamp(in.fill_color.a, 0.0f, 1.0f);
    float3 frosted = mix(sat_rgb, in.fill_color.rgb, tint_a);

    /* Subtle frosted inner bevel, top specular rim & IGN micro-dither */
    float2 uv = (in.local_px / max(in.half_size, float2(1.0f))) * 0.5f + 0.5f;
    float top_rim = (1.0f - smoothstep(0.0f, 2.5f, in.local_px.y + in.half_size.y)) *
                    smoothstep(-2.5f, 0.0f, d);
    float inner_bevel = smoothstep(-2.2f, 0.0f, d) * 0.07f * (1.0f - uv.y * 0.65f);
    float sheen = (1.0f - uv.y) * 0.045f;
    float ign = fract(52.9829189f * fract(dot(floor(in.screen_px), float2(0.06711056f, 0.00583715f))));
    frosted = clamp(frosted + float3(sheen + top_rim * 0.14f + inner_bevel + (ign - 0.5f) / 160.0f), 0.0f, 1.0f);

    float4 col = float4(frosted, 1.0f);
    if (border_w > 0.01f && in.border_color.a > 0.001f) {
        float inner_alpha = 1.0f - smoothstep(-0.55f, 0.55f, d + border_w);
        float border_mask = clamp(1.0f - inner_alpha, 0.0f, 1.0f);
        float4 bcol = in.border_color;
        float out_a = bcol.a * border_mask + col.a * (1.0f - bcol.a * border_mask);
        float3 out_rgb = (bcol.rgb * bcol.a * border_mask + col.rgb * col.a * (1.0f - bcol.a * border_mask)) / max(out_a, 1e-5f);
        col = float4(out_rgb, out_a);
    }

    col.a *= outer_alpha * rclip_a;
    return float4(col.rgb * col.a, col.a);
}

/* =========================================================================
 * 2. CoreText / Texture Quad Pipeline (Complex Scripts: Arabic/CJK/Emoji)
 * ========================================================================= */
struct MfQuadUniforms {
    float4 rect;
    float4 uv_rect;
    float4 tint;
    float4 clip_rect;
    float4 rclip_rect;
    float4 rclip_params;
};

struct MfQuadOut {
    float4 position [[position]];
    float2 uv;
    float2 screen_px;
    float4 tint;
    float4 clip_rect;
    float4 rclip_rect;
    float  rclip_radius;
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
    out.position     = float4(ndc, 0.0f, 1.0f);
    out.uv           = mix(q.uv_rect.xy, q.uv_rect.zw, f);
    out.screen_px    = px;
    out.tint         = q.tint;
    out.clip_rect    = q.clip_rect;
    out.rclip_rect   = q.rclip_rect;
    out.rclip_radius = q.rclip_params.x;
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
    float rclip_a = mf_rounded_clip_alpha(in.screen_px, in.rclip_rect, in.rclip_radius);
    if (rclip_a <= 0.002f) discard_fragment();

    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float4 t = tex.sample(s, in.uv);
    float a = in.tint.a * edge_fade * rclip_a;
    return float4(t.rgb * in.tint.rgb * a, t.a * a);
}

/* =========================================================================
 * 2B. Single-Draw-Call Instanced Monochrome Glyph Atlas Pipeline (R8Unorm)
 * ========================================================================= */
struct MfGlyphInstance {
    float4 pos_size;     /* x, y, w, h in logical points */
    float4 uv_rect;      /* u0, v0, u1, v1 in 2048x2048 atlas */
    float4 color;        /* r, g, b, a (straight RGBA) */
    float4 clip_rect;    /* explicit clip x, y, w, h (negative w = soft horizontal fade) */
    float4 rclip_rect;   /* active rounded clip rect x, y, w, h */
    float4 rclip_params; /* x = rounded clip radius (0 = disabled) */
};

struct MfGlyphOut {
    float4 position [[position]];
    float2 uv;
    float2 screen_px;
    float4 color;
    float4 clip_rect;
    float4 rclip_rect;
    float  rclip_radius;
};

vertex MfGlyphOut mf_atlas_text_vs(uint vid [[vertex_id]],
                                   uint iid [[instance_id]],
                                   constant MfFrameUniforms &u [[buffer(0)]],
                                   constant MfGlyphInstance *glyphs [[buffer(1)]]) {
    const float2 kPos[6] = {
        float2(0.0, 0.0), float2(1.0, 0.0), float2(1.0, 1.0),
        float2(0.0, 0.0), float2(1.0, 1.0), float2(0.0, 1.0)
    };
    MfGlyphInstance g = glyphs[iid];
    float2 f = kPos[vid];
    float2 px = g.pos_size.xy + f * g.pos_size.zw;
    float2 ndc = float2((px.x / u.viewport_size.x) * 2.0f - 1.0f,
                        1.0f - (px.y / u.viewport_size.y) * 2.0f);

    MfGlyphOut out;
    out.position     = float4(ndc, 0.0f, 1.0f);
    out.uv           = mix(g.uv_rect.xy, g.uv_rect.zw, f);
    out.screen_px    = px;
    out.color        = g.color;
    out.clip_rect    = g.clip_rect;
    out.rclip_rect   = g.rclip_rect;
    out.rclip_radius = g.rclip_params.x;
    return out;
}

fragment float4 mf_atlas_text_fs(MfGlyphOut in [[stage_in]],
                                 texture2d<float> atlasTex [[texture(0)]]) {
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

    float rclip_a = mf_rounded_clip_alpha(in.screen_px, in.rclip_rect, in.rclip_radius);
    if (rclip_a <= 0.002f) discard_fragment();

    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float cov = atlasTex.sample(s, in.uv).r;
    float a = cov * in.color.a * edge_fade * rclip_a;
    if (a <= 0.002f) discard_fragment();
    return float4(in.color.rgb * a, a);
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
    float4 rclip_rect;
    float4 rclip_params;
};

struct MfLineOut {
    float4 position [[position]];
    float2 local;
    float2 screen_px;
    float  seg_len;
    float  half_thick;
    float  dashed;
    float  dash_offset;
    float4 color;
    float4 rclip_rect;
    float  rclip_radius;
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
    out.position     = float4(ndc, 0.0f, 1.0f);
    out.local        = float2(along, perp);
    out.screen_px    = px;
    out.seg_len      = len;
    out.half_thick   = ht;
    out.dashed       = ln.dashed;
    out.dash_offset  = ln.dash_offset - u.time_sec * ln.flow_speed;
    out.color        = ln.color;
    out.rclip_rect   = ln.rclip_rect;
    out.rclip_radius = ln.rclip_params.x;
    return out;
}

fragment float4 mf_line_fs(MfLineOut in [[stage_in]]) {
    float rclip_a = mf_rounded_clip_alpha(in.screen_px, in.rclip_rect, in.rclip_radius);
    if (rclip_a <= 0.002f) discard_fragment();

    float cx = clamp(in.local.x, 0.0f, in.seg_len);
    float dist = length(in.local - float2(cx, 0.0f)) - in.half_thick;
    float a = 1.0f - smoothstep(-0.6f, 0.6f, dist);
    if (in.dashed > 0.5f) {
        float phase = fract((in.local.x + in.dash_offset) / in.dashed);
        a *= smoothstep(0.0f, 0.08f, phase) * (1.0f - smoothstep(0.54f, 0.64f, phase));
    }
    a *= rclip_a;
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
    float4 rclip_rect;
    float4 rclip_params;
};

struct MfParticleOut {
    float4 position [[position]];
    float2 local;
    float2 screen_px;
    float  radius;
    float  ring_w;
    float4 color;
    float4 rclip_rect;
    float  rclip_radius;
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
    out.position     = float4(ndc, 0.0f, 1.0f);
    out.local        = local;
    out.screen_px    = px;
    out.radius       = r;
    out.ring_w       = pt.pos_size.w;
    out.color        = pt.color;
    out.rclip_rect   = pt.rclip_rect;
    out.rclip_radius = pt.rclip_params.x;
    return out;
}

fragment float4 mf_particle_fs(MfParticleOut in [[stage_in]]) {
    float rclip_a = mf_rounded_clip_alpha(in.screen_px, in.rclip_rect, in.rclip_radius);
    if (rclip_a <= 0.002f) discard_fragment();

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
    float out_a = a * in.color.a * rclip_a;
    if (out_a <= 0.002f) discard_fragment();
    return float4(in.color.rgb * out_a, out_a);
}

/* =========================================================================
 * 5. Single-Draw-Call 2D Vector Triangle Mesh Pipeline (SVGs, Charts, AA Polylines)
 * ========================================================================= */
struct MfVecVertex {
    float2 pos;
    float  edgeAA;
    float  _pad;
    float4 color;
};

struct MfVecClipUniforms {
    float4 rclip_rect;   /* x, y, w, h in logical points */
    float4 rclip_params; /* x = rounded clip radius (0 = disabled) */
};

struct MfVecOut {
    float4 position [[position]];
    float2 screen_px;
    float4 color;
    float  edge_aa;
};

vertex MfVecOut mf_vec_vs(uint vid [[vertex_id]],
                          constant MfFrameUniforms &u [[buffer(0)]],
                          const device MfVecVertex *verts [[buffer(1)]]) {
    MfVecVertex v = verts[vid];
    float2 ndc = float2((v.pos.x / u.viewport_size.x) * 2.0f - 1.0f,
                        1.0f - (v.pos.y / u.viewport_size.y) * 2.0f);
    MfVecOut out;
    out.position  = float4(ndc, 0.0f, 1.0f);
    out.screen_px = v.pos;
    out.color     = v.color;
    out.edge_aa   = v.edgeAA;
    return out;
}

fragment float4 mf_vec_fs(MfVecOut in [[stage_in]],
                          constant MfVecClipUniforms &vc [[buffer(0)]]) {
    float rclip_a = mf_rounded_clip_alpha(in.screen_px, vc.rclip_rect, vc.rclip_params.x);
    if (rclip_a <= 0.002f) discard_fragment();

    /* Analytical smooth edge antialiasing (0 = outer feather edge, 1 = solid interior) */
    float aa = clamp(in.edge_aa, 0.0f, 1.0f);
    float cov = aa * aa * (3.0f - 2.0f * aa);
    float out_a = clamp(in.color.a * cov * rclip_a, 0.0f, 1.0f);
    if (out_a <= 0.002f) discard_fragment();
    return float4(in.color.rgb * out_a, out_a);
}
