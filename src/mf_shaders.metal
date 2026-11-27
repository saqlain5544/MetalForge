#include <metal_stdlib>
using namespace metal;

struct MfFrameUniforms {
    float2 viewport_size;
    float  backing_scale;
    float  time_sec;
};

static inline float mf_sd_rbox(float2 p, float2 b, float r) {
    float2 hb = max(b, float2(0.0f));
    float rr = clamp(r, 0.0f, min(hb.x, hb.y));
    float2 q = abs(p) - hb + float2(rr);
    return length(max(q, float2(0.0f))) + min(max(q.x, q.y), 0.0f) - rr;
}

static inline float2 mf_px_to_ndc(float2 px, float2 viewport_size) {
    float2 inv_vp = 2.0f / max(viewport_size, float2(1.0f));
    return float2(px.x * inv_vp.x - 1.0f, 1.0f - px.y * inv_vp.y);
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
 * Perceptual Oklab / OKLCH Color Math (Bjorn Ottosson 2020) + IGN Dither
 * Native Apple Silicon 16-bit half/half3 color pipelines (2x ALU, half VGPRs)
 * ========================================================================= */
static inline float mf_cbrt_signed(float x) {
    float ax = abs(x);
    if (ax <= 1e-20f) return 0.0f;
    return copysign(powr(ax, 1.0f / 3.0f), x);
}

static inline half3 srgb_to_linear_h(half3 c) {
    half3 cc = clamp(c, half3(0.0h), half3(1.0h));
    half3 lo = cc * half(1.0h / 12.92h);
    half3 hi = powr(max((cc + half3(0.055h)) * half(1.0h / 1.055h), half3(1e-4h)), half3(2.4h));
    return select(hi, lo, cc <= half3(0.04045h));
}

static inline half3 linear_to_srgb_h(half3 c) {
    half3 cc = clamp(c, half3(0.0h), half3(1.0h));
    half3 lo = cc * half(12.92h);
    half3 hi = fma(half3(1.055h), powr(max(cc, half3(0.0031308h)), half3(1.0h / 2.4h)), half3(-0.055h));
    return select(hi, lo, cc <= half3(0.0031308h));
}

static inline half3 linear_to_oklab_h(half3 c) {
    float3 cf = float3(c);
    float l = fma(0.4122214708f, cf.r, fma(0.5363325363f, cf.g, 0.0514459929f * cf.b));
    float m = fma(0.2119034982f, cf.r, fma(0.6806995451f, cf.g, 0.1073969566f * cf.b));
    float s = fma(0.0883024619f, cf.r, fma(0.2817188376f, cf.g, 0.6299787005f * cf.b));

    half l_ = half(mf_cbrt_signed(l));
    half m_ = half(mf_cbrt_signed(m));
    half s_ = half(mf_cbrt_signed(s));

    return half3(
        fma(half(0.2104542553h), l_, fma(half(0.7936177850h), m_, half(-0.0040720468h) * s_)),
        fma(half(1.9779984951h), l_, fma(half(-2.4285922050h), m_, half(0.4505937099h) * s_)),
        fma(half(0.0259040371h), l_, fma(half(0.7827717662h), m_, half(-0.8086757660h) * s_))
    );
}

static inline half3 oklab_to_linear_h(half3 lab) {
    half l_ = fma(half(0.3963377774h), lab.y, fma(half(0.2158037573h), lab.z, lab.x));
    half m_ = fma(half(-0.1055613458h), lab.y, fma(half(-0.0638541728h), lab.z, lab.x));
    half s_ = fma(half(-0.0894841775h), lab.y, fma(half(-1.2914855480h), lab.z, lab.x));

    half l = l_ * l_ * l_;
    half m = m_ * m_ * m_;
    half s = s_ * s_ * s_;

    return half3(
        fma(half(4.0767416621h), l, fma(half(-3.3077115913h), m, half(0.2309699292h) * s)),
        fma(half(-1.2684380046h), l, fma(half(2.6097574011h), m, half(-0.3413193965h) * s)),
        fma(half(-0.0041960863h), l, fma(half(-0.7034186147h), m, half(1.7076147010h) * s))
    );
}

static inline half3 oklab_mix_h(half3 srgb_a, half3 srgb_b, half t) {
    half3 la = linear_to_oklab_h(srgb_to_linear_h(srgb_a));
    half3 lb = linear_to_oklab_h(srgb_to_linear_h(srgb_b));
    return linear_to_srgb_h(oklab_to_linear_h(mix(la, lb, clamp(t, half(0.0h), half(1.0h)))));
}

/* Hue-preserving sRGB gamut ray-clip from neutral gray luminance L^3 */
static inline half3 mf_oklch_to_srgb_h(float L, float C, float hue_rad) {
    half3 lab = half3(half(L), half(C * cos(hue_rad)), half(C * sin(hue_rad)));
    half3 rgb = oklab_to_linear_h(lab);
    half Lh = half(L);
    half gray = clamp(Lh * Lh * Lh, half(0.0h), half(1.0h));
    half3 g = half3(gray);
    half3 d = rgb - g;
    half t_max = half(1.0h);
    if (rgb.r < half(0.0h) && d.r < half(-1e-4h)) t_max = min(t_max, -g.r / d.r);
    if (rgb.g < half(0.0h) && d.g < half(-1e-4h)) t_max = min(t_max, -g.g / d.g);
    if (rgb.b < half(0.0h) && d.b < half(-1e-4h)) t_max = min(t_max, -g.b / d.b);
    if (rgb.r > half(1.0h) && d.r >  half(1e-4h)) t_max = min(t_max, (half(1.0h) - g.r) / d.r);
    if (rgb.g > half(1.0h) && d.g >  half(1e-4h)) t_max = min(t_max, (half(1.0h) - g.g) / d.g);
    if (rgb.b > half(1.0h) && d.b >  half(1e-4h)) t_max = min(t_max, (half(1.0h) - g.b) / d.b);
    half3 clipped = fma(d, half3(clamp(t_max, half(0.0h), half(1.0h))), g);
    return linear_to_srgb_h(clipped);
}

static inline half mf_ign_dither_h(float2 screen_px) {
    float ign = fract(52.9829189f * fract(dot(floor(screen_px), float2(0.06711056f, 0.00583715f))));
    return half((ign - 0.5f) * (1.0f / 255.0f));
}

/* =========================================================================
 * 1. Enhanced Instanced SDF Material Pipeline
 *    Modes:
 *      0 = Flat rounded rect + crisp AA border
 *      1 = Vertical perceptual Oklab gradient (fill -> secondary) + IGN micro-dither
 *      2 = Horizontal perceptual Oklab gradient (fill -> secondary) + IGN micro-dither
 *      3 = Sculpted concave keycap bevel + studio top specular rim
 *      4 = Anodized unibody aluminum sheen
 *      5 = Frosted Glass / Acrylic panel with luminous top-left specular rim
 *      6 = Breathing exponential spotlight halo
 *      7 = Analytic soft elevation drop shadow
 *      8 = GPU SDF Radial Progress Ring (extra.x = progress 0..1, extra.y = ring_width)
 *      9 = Animated diagonal specular shimmer bar
 *     10 = Smooth 4-corner Oklab iridescent aurora mesh gradient + IGN micro-dither (extra.x = phase)
 *     11 = Concentric radial spectrum visualizer / sonar ring (extra: energy, phase, thickness, harmonics)
 *     12 = Analytic pixel-crisp CAD blueprint dot/crosshair/grid (extra: spacing, scrollX, scrollY, style)
 *     13 = Real-Time Half-Res Dual-Kawase GPU Backdrop Blur (rendered via mf_backdrop_blur_fs)
 *     14 = Analytical Sine-Wave Diagnostic Squiggle Underline (extra: wavelength, amplitude, thickness, phase)
 *     15 = Analytical OKLCH Perceptual Color Wheel / Hue-Chroma Disc (extra: L, maxC, hueDeg, style)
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
    float2 half_size [[flat]];
    float2 screen_px;
    float2 viewport_size [[flat]];
    half4  fill_color [[flat]];
    half4  secondary_color [[flat]];
    half4  border_color [[flat]];
    float4 params [[flat]];
    float4 extra [[flat]];
    float4 clip_rect [[flat]];
    float4 rclip_rect [[flat]];
    float  rclip_radius [[flat]];
    float  time_sec [[flat]];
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

    float2 half_sz = max(inst.rect.zw * 0.5f, float2(0.0f));
    float2 center  = inst.rect.xy + half_sz;
    float2 local   = corners[vid] * (half_sz + float2(pad));
    float2 pos_px  = center + local;

    float2 ndc = mf_px_to_ndc(pos_px, u.viewport_size);

    MfSdfOut out;
    out.position        = float4(ndc, 0.0f, 1.0f);
    out.local_px        = local;
    out.half_size       = half_sz;
    out.screen_px       = pos_px;
    out.viewport_size   = u.viewport_size;
    out.fill_color      = half4(inst.fill_color);
    out.secondary_color = half4(inst.secondary_color);
    out.border_color    = half4(inst.border_color);
    out.params          = inst.params;
    out.extra           = inst.extra;
    out.clip_rect       = inst.clip_rect;
    out.rclip_rect      = inst.rclip_rect;
    out.rclip_radius    = inst.rclip_params.x;
    out.time_sec        = u.time_sec;
    return out;
}

fragment half4 mf_sdf_fs(MfSdfOut in [[stage_in]]) {
    if (in.clip_rect.z > 0.0f) {
        float2 c0 = in.clip_rect.xy;
        float2 c1 = c0 + in.clip_rect.zw;
        if (in.screen_px.x < c0.x || in.screen_px.x > c1.x ||
            in.screen_px.y < c0.y || in.screen_px.y > c1.y) {
            discard_fragment();
        }
    }

    half rclip_a = half(mf_rounded_clip_alpha(in.screen_px, in.rclip_rect, in.rclip_radius));
    if (rclip_a <= half(0.002h)) discard_fragment();

    float radius   = in.params.x;
    float border_w = in.params.y;
    float softness = max(0.65f, in.params.z);
    int   mode     = (int)round(in.params.w);

    /* Mode 7: Analytic Soft Elevation Shadow */
    if (mode == 7) {
        float blur = max(2.0f, in.extra.x);
        float d = mf_sd_rbox(in.local_px, in.half_size, radius);
        float a = exp(-max(0.0f, d) * (2.2f / blur)) * (1.0f - smoothstep(-blur * 0.4f, blur * 1.4f, d));
        half out_a = clamp(half(a) * half(in.fill_color.a) * rclip_a, half(0.0h), half(1.0h));
        if (out_a <= half(0.002h)) discard_fragment();
        return half4(half3(in.fill_color.rgb) * out_a, out_a);
    }

    /* Mode 6: Breathing Exponential Spotlight Halo */
    if (mode == 6) {
        float d = mf_sd_rbox(in.local_px, in.half_size, radius);
        float pulse = fma(0.28f, sin(in.time_sec * 3.4f), 0.72f);
        float glow = exp(-max(0.0f, d) * 0.30f) * smoothstep(-4.0f, 1.0f, d);
        half a = clamp(half(glow * pulse) * half(in.border_color.a) * rclip_a, half(0.0h), half(1.0h));
        if (a <= half(0.002h)) discard_fragment();
        return half4(half3(in.border_color.rgb) * a, a);
    }

    /* Mode 8: GPU SDF Radial Progress Ring */
    if (mode == 8) {
        float progress = clamp(in.extra.x, 0.0f, 1.0f);
        float outer_r = min(in.half_size.x, in.half_size.y) - 1.0f;
        if (outer_r <= 0.5f) discard_fragment();
        float rw = clamp(in.extra.y, 1.0f, outer_r * 2.0f);
        float mid_r = max(0.0f, outer_r - rw * 0.5f);
        float dist_center = length(in.local_px);
        float ring_d = abs(dist_center - mid_r) - rw * 0.5f;
        half ring_a = half(1.0f - smoothstep(-0.65f, 0.65f, ring_d));
        if (ring_a <= half(0.002h)) discard_fragment();

        /* Clockwise angle starting from 12 o'clock (0..1) */
        float ang = (dist_center > 1e-5f) ? atan2(in.local_px.x, -in.local_px.y) : 0.0f;
        if (ang < 0.0f) ang += 6.2831853f;
        float norm_ang = ang * (1.0f / 6.2831853f);

        /* Rounded end-caps for active arc */
        half fill_mask = (progress > 0.001f && norm_ang <= progress) ? half(1.0h) : half(0.0h);
        if (progress > 0.001f && progress < 0.999f) {
            float2 cap0 = float2(0.0f, -mid_r);
            float end_a = progress * 6.2831853f;
            float2 cap1 = float2(sin(end_a) * mid_r, -cos(end_a) * mid_r);
            float dc = min(length(in.local_px - cap0), length(in.local_px - cap1)) - rw * 0.5f;
            half cap_m = half(1.0f - smoothstep(-0.65f, 0.65f, dc));
            fill_mask = max(fill_mask, cap_m);
        }

        half4 col = mix(half4(in.secondary_color), half4(in.fill_color), fill_mask);
        col.a *= ring_a * rclip_a;
        return half4(col.rgb * col.a, col.a);
    }

    /* Mode 11: Concentric Radial Spectrum Visualizer / Sonar Equalizer Ring */
    if (mode == 11) {
        float energy    = clamp(in.extra.x, 0.0f, 2.0f);
        float phase     = in.extra.y;
        float rw        = max(1.5f, in.extra.z > 0.0f ? in.extra.z : 3.0f);
        float harmonics = clamp(in.extra.w > 0.0f ? round(in.extra.w) : 6.0f, 1.0f, 32.0f);

        float max_r = max(4.0f, min(in.half_size.x, in.half_size.y) - 2.0f);
        float r     = length(in.local_px);
        float ang   = (r > 1e-5f) ? atan2(in.local_px.y, in.local_px.x) : 0.0f;

        float a1    = fma(ang, harmonics, phase * 2.4f);
        float a2    = fma(ang, harmonics * 2.0f, -phase * 3.6f);
        float wave1 = sin(a1);
        float wave2 = 0.5f * cos(a2);
        float amp   = energy * max_r * 0.14f;
        float base_r   = max_r * 0.68f;
        float target_r = fma(amp * 0.65f, wave1 + wave2, base_r);

        /* Analytical gradient correction using hardware rsqrt */
        float dr_dtheta = amp * 0.65f * harmonics * (cos(a1) - sin(a2));
        float inv_grad  = rsqrt(fma(dr_dtheta * dr_dtheta, 1.0f / max(target_r * target_r, 4.0f), 1.0f));
        float d_main    = fma(abs(r - target_r), inv_grad, -rw * 0.5f);
        float a_main    = 1.0f - smoothstep(-0.65f, 0.65f, d_main);

        /* Inner concentric harmonic ring */
        float energy01 = clamp(energy, 0.0f, 1.0f);
        float inner_h  = max(1.0f, round(harmonics * 0.5f));
        float inner_r  = fma(amp * 0.35f, sin(fma(ang, inner_h, -phase * 1.8f)), max_r * 0.44f);
        float d_inner  = abs(r - inner_r) - max(1.0f, rw * 0.45f) * 0.5f;
        float a_inner  = (1.0f - smoothstep(-0.65f, 0.65f, d_inner)) * fma(0.35f, energy01, 0.42f);

        /* Expanding concentric sonar pulse ring */
        float sonar_t = fract(phase * 0.35f);
        float sonar_r = mix(base_r, max_r, sonar_t);
        float d_sonar = abs(r - sonar_r) - 0.85f;
        float a_sonar = (1.0f - smoothstep(-0.65f, 0.65f, d_sonar)) * (1.0f - sonar_t) * fma(0.45f, energy01, 0.35f);

        /* Soft radial bloom around active equalizer ring */
        float glow = exp(-max(0.0f, d_main) * (0.32f / max(rw * 0.25f, 0.5f))) * fma(0.24f, energy01, 0.26f);

        half total_a = clamp(half(a_main + a_inner * 0.8f + a_sonar * 0.7f + glow * 0.5f) * half(in.fill_color.a) * rclip_a, half(0.0h), half(1.0h));
        if (total_a <= half(0.002h)) discard_fragment();

        half3 fc = half3(in.fill_color.rgb);
        half3 sc = half3(in.secondary_color.rgb);
        half3 main_rgb = mix(fc, sc, half(fma(0.5f, wave1, 0.5f) * 0.45f));
        half3 out_rgb  = mix(sc, main_rgb, clamp(half(fma(0.6f, glow, a_main)), half(0.0h), half(1.0h)));
        return half4(out_rgb * total_a, total_a);
    }

    /* Mode 14: Analytical Sine-Wave Diagnostic Squiggle Underline (IDE Errors/Warnings in 1 Quad) */
    if (mode == 14) {
        float wavelength = max(2.0f, in.extra.x > 0.0f ? in.extra.x : 6.0f);
        float amplitude  = max(0.35f, in.extra.y > 0.0f ? in.extra.y : 1.5f);
        float thickness  = max(0.5f, in.extra.z > 0.0f ? in.extra.z : 1.25f);
        float phase      = in.extra.w;

        float k = 6.2831853f / wavelength;
        float x = in.local_px.x + in.half_size.x;
        float ph = fma(x, k, phase);
        float y_wave = amplitude * sin(ph);
        float dy_dx  = amplitude * k * cos(ph);
        float inv_grad = rsqrt(fma(dy_dx, dy_dx, 1.0f));
        float d_wave = fma(abs(in.local_px.y - y_wave), inv_grad, -thickness * 0.5f);

        float cap_d = abs(in.local_px.x) - in.half_size.x;
        float cap_a = 1.0f - smoothstep(-0.55f, 0.55f, cap_d);
        float wave_a = (1.0f - smoothstep(-0.55f, 0.55f, d_wave)) * cap_a;

        half out_a = clamp(half(wave_a) * half(in.fill_color.a) * rclip_a, half(0.0h), half(1.0h));
        if (out_a <= half(0.002h)) discard_fragment();
        return half4(half3(in.fill_color.rgb) * out_a, out_a);
    }

    /* Mode 15: Analytical OKLCH Perceptual Color Wheel / Hue-Chroma Disc (1 Single SDF Quad) */
    if (mode == 15) {
        float L           = clamp(in.extra.x > 0.0f ? in.extra.x : 0.72f, 0.05f, 0.98f);
        float max_c       = clamp(in.extra.y > 0.0f ? in.extra.y : 0.22f, 0.01f, 0.40f);
        float sel_hue_rad = in.extra.z * 0.017453292519943295f; /* deg -> rad */
        float style       = in.extra.w;

        float outer_r = max(4.0f, min(in.half_size.x, in.half_size.y) - 1.5f);
        float r       = length(in.local_px);
        float ang     = (r > 1e-5f) ? atan2(in.local_px.y, in.local_px.x) : 0.0f;

        half  wheel_a  = half(0.0h);
        half3 rgb      = half3(0.0h);
        float handle_r = outer_r * 0.80f;

        if (style < 0.5f) {
            /* Style 0: Full Hue-Chroma Disc (chroma 0 at center -> max_c at rim) */
            float d_disc = r - outer_r;
            wheel_a = half(1.0f - smoothstep(-0.65f, 0.65f, d_disc));
            if (wheel_a > half(0.001h)) {
                float norm_r = clamp(r / outer_r, 0.0f, 1.0f);
                float C = max_c * norm_r;
                rgb = mf_oklch_to_srgb_h(L, C, ang);
                if (border_w > 0.01f && in.border_color.a > half(0.001h)) {
                    half rim_in = half(1.0f - smoothstep(-0.55f, 0.55f, d_disc + border_w));
                    half rim_m  = clamp(half(1.0h) - rim_in, half(0.0h), half(1.0h)) * in.border_color.a;
                    rgb = mix(rgb, in.border_color.rgb, rim_m);
                }
            }
            handle_r = outer_r * 0.78f;
        } else if (style < 1.5f) {
            /* Style 1: Outer Hue Ring + Inner Selected OKLCH Swatch Disc */
            float inner_ring_r = outer_r * 0.68f;
            float swatch_r     = outer_r * 0.56f;
            float ring_mid     = (outer_r + inner_ring_r) * 0.5f;
            float ring_half_w  = (outer_r - inner_ring_r) * 0.5f;

            float d_ring   = abs(r - ring_mid) - ring_half_w;
            half  a_ring   = half(1.0f - smoothstep(-0.65f, 0.65f, d_ring));
            float d_swatch = r - swatch_r;
            half  a_swatch = half(1.0f - smoothstep(-0.65f, 0.65f, d_swatch));

            wheel_a = max(a_ring, a_swatch);
            if (wheel_a > half(0.001h)) {
                half3 ring_rgb   = (a_ring > half(0.001h)) ? mf_oklch_to_srgb_h(L, max_c, ang) : half3(0.0h);
                half3 swatch_rgb = (a_swatch > half(0.001h)) ? mf_oklch_to_srgb_h(L, max_c, sel_hue_rad) : ring_rgb;
                rgb = mix(ring_rgb, swatch_rgb, clamp(a_swatch / max(wheel_a, half(1e-4h)), half(0.0h), half(1.0h)));
            }
            handle_r = ring_mid;
        } else {
            /* Style 2: Pure Annular Hue Ring (transparent center) */
            float inner_ring_r = outer_r * 0.72f;
            float ring_mid     = (outer_r + inner_ring_r) * 0.5f;
            float ring_half_w  = (outer_r - inner_ring_r) * 0.5f;
            float d_ring       = abs(r - ring_mid) - ring_half_w;
            wheel_a = half(1.0f - smoothstep(-0.65f, 0.65f, d_ring));
            if (wheel_a > half(0.001h)) {
                rgb = mf_oklch_to_srgb_h(L, max_c, ang);
            }
            handle_r = ring_mid;
        }

        /* Crisp analytical selection reticle at selectedHue */
        float2 handle_pos = float2(cos(sel_hue_rad), sin(sel_hue_rad)) * handle_r;
        float handle_rad  = clamp(outer_r * 0.095f, 3.0f, 9.0f);
        float d_handle    = length(in.local_px - handle_pos);
        half  a_h_outer   = half(1.0f - smoothstep(-0.6f, 0.6f, d_handle - (handle_rad + 1.4f)));

        if (a_h_outer > half(0.002h)) {
            half  a_h_ring = half(1.0f - smoothstep(-0.55f, 0.55f, abs(d_handle - handle_rad) - 1.15f));
            half  a_h_core = half(1.0f - smoothstep(-0.55f, 0.55f, d_handle - max(1.0f, handle_rad - 1.15f)));
            half3 sel_rgb  = mf_oklch_to_srgb_h(L, max_c, sel_hue_rad);
            half3 h_col    = mix(half3(0.06h, 0.08h, 0.12h), half3(1.0h), a_h_ring);
            h_col = mix(h_col, sel_rgb, a_h_core);
            rgb = mix(rgb, h_col, a_h_outer);
            wheel_a = max(wheel_a, a_h_outer);
        }

        half out_a = clamp(wheel_a * half(in.fill_color.a) * rclip_a, half(0.0h), half(1.0h));
        if (out_a <= half(0.002h)) discard_fragment();
        rgb = clamp(rgb + half3(mf_ign_dither_h(in.screen_px)), half3(0.0h), half3(1.0h));
        return half4(rgb * out_a, out_a);
    }

    float d = mf_sd_rbox(in.local_px, in.half_size, radius);
    half outer_alpha = half(1.0f - smoothstep(-softness * 0.5f, softness * 0.5f, d));
    if (outer_alpha <= half(0.001h)) discard_fragment();

    half4 col = half4(in.fill_color);

    if (mode != 0) {
        float2 uv = fma(in.local_px / max(in.half_size, float2(1.0f)), float2(0.5f), float2(0.5f));
        if (mode == 1) {
            half t = clamp(half(uv.y), half(0.0h), half(1.0h));
            col.rgb = clamp(oklab_mix_h(half3(in.fill_color.rgb), half3(in.secondary_color.rgb), t) + half3(mf_ign_dither_h(in.screen_px)), half3(0.0h), half3(1.0h));
            col.a   = mix(half(in.fill_color.a), half(in.secondary_color.a), t);
        } else if (mode == 2) {
            half t = clamp(half(uv.x), half(0.0h), half(1.0h));
            col.rgb = clamp(oklab_mix_h(half3(in.fill_color.rgb), half3(in.secondary_color.rgb), t) + half3(mf_ign_dither_h(in.screen_px)), half3(0.0h), half3(1.0h));
            col.a   = mix(half(in.fill_color.a), half(in.secondary_color.a), t);
        } else if (mode == 3) {
            /* Sculpted concave bevel */
            float2 n = in.local_px / max(in.half_size, float2(1.0f));
            half dish = half(dot(n, n));
            half top_bevel = half(1.0f - smoothstep(0.0f, 2.2f, (in.local_px.y + in.half_size.y)));
            half bot_shade = half(1.0f - smoothstep(0.0f, 3.0f, (in.half_size.y - in.local_px.y)));
            half delta = (half(0.45h) - half(uv.y)) * half(0.055h) + dish * half(0.018h) + top_bevel * half(0.06h) - bot_shade * half(0.05h);
            col.rgb = clamp(col.rgb + half3(delta), half3(0.0h), half3(1.0h));
        } else if (mode == 4) {
            /* Anodized aluminum sheen */
            half sheen = fma(half(-0.09h), half(uv.y), half(0.055h));
            half top_rim = half((1.0f - smoothstep(0.0f, 3.0f, (in.local_px.y + in.half_size.y))) * smoothstep(-2.5f, 0.0f, -d));
            half side_grad = (half(0.5h) - abs(half(uv.x) - half(0.5h))) * half(0.025h);
            col.rgb = clamp(col.rgb + half3(fma(top_rim, half(0.08h), sheen + side_grad)), half3(0.0h), half3(1.0h));
        } else if (mode == 5) {
            /* Frosted glass highlight + subtle diagonal sheen + IGN micro-dither */
            half sheen = fma(half(1.0h) - half(uv.y), half(0.08h), half(1.0f - smoothstep(0.0f, 2.0f, (in.local_px.y + in.half_size.y))) * half(0.10h));
            col.rgb = clamp(col.rgb + half3(fma(mf_ign_dither_h(in.screen_px), half(3.0h), sheen)), half3(0.0h), half3(1.0h));
        } else if (mode == 9) {
            /* Animated diagonal shimmer highlight */
            float sweep = fma(fract(in.time_sec * 0.65f), 2.4f, -0.7f);
            float sd = (uv.x - uv.y * 0.25f - sweep) * 4.5f;
            half band = half(exp(-(sd * sd)));
            col.rgb = clamp(col.rgb + half3(band * half(0.22h)), half3(0.0h), half3(1.0h));
        } else if (mode == 10) {
            /* Mode 10: Smooth 4-corner perceptual Oklab iridescent aurora mesh gradient + IGN micro-dither */
            float phase = fma(in.time_sec, 0.35f, in.extra.x);
            float2 uvc = clamp(uv, float2(0.0f), float2(1.0f));
            half wx = half(clamp(fma(0.14f, sin(fma(uvc.y, 3.14159265f, phase)), uvc.x), 0.0f, 1.0f));
            half wy = half(clamp(fma(0.14f, cos(fma(uvc.x, 3.14159265f, -phase * 0.8f)), uvc.y), 0.0f, 1.0f));

            half3 lab00 = linear_to_oklab_h(srgb_to_linear_h(half3(in.fill_color.rgb)));
            half3 lab11 = linear_to_oklab_h(srgb_to_linear_h(half3(in.secondary_color.rgb)));
            half3 mid = linear_to_srgb_h(oklab_to_linear_h(mix(lab00, lab11, half(0.5h))));
            half3 c10 = clamp(mid + half3(half(0.12f * sin(phase)),
                                          half(0.10f * sin(phase + 2.094395f)),
                                          half(0.14f * sin(phase + 4.188790f))), half3(0.0h), half3(1.0h));
            half3 c01 = clamp(linear_to_srgb_h(oklab_to_linear_h(mix(lab11, lab00, half(0.35h)))) +
                              half3(half(0.10f * cos(phase * 0.7f + 1.0f)),
                                    half(0.12f * cos(phase * 0.7f + 3.1f)),
                                    half(0.10f * cos(phase * 0.7f + 5.2f))), half3(0.0h), half3(1.0h));

            half3 lab10 = linear_to_oklab_h(srgb_to_linear_h(c10));
            half3 lab01 = linear_to_oklab_h(srgb_to_linear_h(c01));
            half3 lab_mesh = mix(mix(lab00, lab10, wx), mix(lab01, lab11, wx), wy);
            half3 mesh_rgb = linear_to_srgb_h(oklab_to_linear_h(lab_mesh));

            float rd = (uvc.y - 0.5f - 0.22f * sin(fma(uvc.x, 4.2f, phase))) * 4.0f;
            half ribbon = half(exp(-(rd * rd)));
            mesh_rgb = fma(half3(0.09h, 0.11h, 0.14h), half3(ribbon), mesh_rgb);

            /* Interleaved Gradient Noise (blue-noise-like micro-dither eliminates 8-bit banding) */
            col.rgb = clamp(mesh_rgb + half3(mf_ign_dither_h(in.screen_px) * half(1.5h)), half3(0.0h), half3(1.0h));
            col.a = mix(half(in.fill_color.a), half(in.secondary_color.a), half(0.5h));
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

            half grid_a = clamp(half(pattern) * half(in.secondary_color.a), half(0.0h), half(1.0h));
            col.rgb = mix(col.rgb, half3(in.secondary_color.rgb), grid_a);
            col.a = max(col.a, grid_a);
        }
    }

    if (border_w > 0.01f && in.border_color.a > half(0.001h)) {
        half inner_alpha = half(1.0f - smoothstep(-0.55f, 0.55f, d + border_w));
        half border_mask = clamp(half(1.0h) - inner_alpha, half(0.0h), half(1.0h));
        half4 bcol = in.border_color;
        half bm = bcol.a * border_mask;
        half inv_bm = half(1.0h) - bm;
        half out_a = fma(col.a, inv_bm, bm);
        half3 out_rgb = fma(col.rgb, half3(col.a * inv_bm), bcol.rgb * bm) / max(out_a, half(1e-4h));
        col = half4(out_rgb, out_a);
    }

    col.a *= outer_alpha * rclip_a;
    return half4(col.rgb * col.a, col.a);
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

fragment half4 mf_blit_fs(MfFullscreenOut in [[stage_in]],
                          texture2d<half> srcTex [[texture(0)]]) {
    constexpr sampler s(mag_filter::nearest, min_filter::nearest, address::clamp_to_edge);
    return srcTex.sample(s, in.uv);
}

fragment half4 mf_kawase_down_fs(MfFullscreenOut in [[stage_in]],
                                 constant MfKawaseUniforms &k [[buffer(0)]],
                                 texture2d<half> srcTex [[texture(0)]]) {
    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float2 hp = k.texel_size * k.offset;
    float2 hp_flip = float2(hp.x, -hp.y);
    half4 sum = srcTex.sample(s, in.uv) * half(4.0h);
    sum += srcTex.sample(s, in.uv - hp);
    sum += srcTex.sample(s, in.uv + hp);
    sum += srcTex.sample(s, in.uv + hp_flip);
    sum += srcTex.sample(s, in.uv - hp_flip);
    return sum * half(0.125h);
}

fragment half4 mf_kawase_up_fs(MfFullscreenOut in [[stage_in]],
                               constant MfKawaseUniforms &k [[buffer(0)]],
                               texture2d<half> srcTex [[texture(0)]]) {
    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float2 hp = k.texel_size * k.offset;
    float2 hp2 = hp * 2.0f;
    half4 sum = srcTex.sample(s, in.uv + float2(-hp2.x, 0.0f));
    sum = fma(srcTex.sample(s, in.uv + float2(-hp.x,  hp.y)), half4(2.0h), sum);
    sum += srcTex.sample(s, in.uv + float2( 0.0f,  hp2.y));
    sum = fma(srcTex.sample(s, in.uv + float2( hp.x,  hp.y)), half4(2.0h), sum);
    sum += srcTex.sample(s, in.uv + float2( hp2.x,  0.0f));
    sum = fma(srcTex.sample(s, in.uv + float2( hp.x, -hp.y)), half4(2.0h), sum);
    sum += srcTex.sample(s, in.uv + float2( 0.0f, -hp2.y));
    sum = fma(srcTex.sample(s, in.uv + float2(-hp.x, -hp.y)), half4(2.0h), sum);
    return sum * half(1.0h / 12.0h);
}

fragment half4 mf_backdrop_blur_fs(MfSdfOut in [[stage_in]],
                                   texture2d<half> blurTex [[texture(0)]]) {
    if (in.clip_rect.z > 0.0f) {
        float2 c0 = in.clip_rect.xy;
        float2 c1 = c0 + in.clip_rect.zw;
        if (in.screen_px.x < c0.x || in.screen_px.x > c1.x ||
            in.screen_px.y < c0.y || in.screen_px.y > c1.y) {
            discard_fragment();
        }
    }

    half rclip_a = half(mf_rounded_clip_alpha(in.screen_px, in.rclip_rect, in.rclip_radius));
    if (rclip_a <= half(0.002h)) discard_fragment();

    float radius   = in.params.x;
    float border_w = in.params.y;
    float softness = max(0.65f, in.params.z);

    float d = mf_sd_rbox(in.local_px, in.half_size, radius);
    half outer_alpha = half(1.0f - smoothstep(-softness * 0.5f, softness * 0.5f, d));
    if (outer_alpha <= half(0.001h)) discard_fragment();

    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float2 screen_uv = clamp(in.screen_px / max(in.viewport_size, float2(1.0f)), float2(0.0f), float2(1.0f));
    half4 bg = blurTex.sample(s, screen_uv);

    /* Vibrancy saturation boost (Apple macOS frosted acrylic feel) */
    half sat = half(in.extra.y > 0.01f ? in.extra.y : 1.28f);
    half luma = dot(bg.rgb, half3(0.2126h, 0.7152h, 0.0722h));
    half3 sat_rgb = clamp(mix(half3(luma), bg.rgb, sat), half3(0.0h), half3(1.0h));

    /* Blend frosted tint color over blurred backdrop */
    half tint_a = clamp(half(in.fill_color.a), half(0.0h), half(1.0h));
    half3 frosted = mix(sat_rgb, half3(in.fill_color.rgb), tint_a);

    /* Subtle frosted inner bevel, top specular rim & IGN micro-dither */
    float2 uv = fma(in.local_px / max(in.half_size, float2(1.0f)), float2(0.5f), float2(0.5f));
    half top_rim = half((1.0f - smoothstep(0.0f, 2.5f, in.local_px.y + in.half_size.y)) *
                        smoothstep(-2.5f, 0.0f, d));
    half inner_bevel = half(smoothstep(-2.2f, 0.0f, d)) * half(0.07h) * fma(half(-0.65h), half(uv.y), half(1.0h));
    half sheen = (half(1.0h) - half(uv.y)) * half(0.045h);
    half dither = mf_ign_dither_h(in.screen_px) * half(255.0h / 160.0h);
    frosted = clamp(frosted + half3(fma(top_rim, half(0.14h), sheen + inner_bevel + dither)), half3(0.0h), half3(1.0h));

    half4 col = half4(frosted, half(1.0h));
    if (border_w > 0.01f && in.border_color.a > half(0.001h)) {
        half inner_alpha = half(1.0f - smoothstep(-0.55f, 0.55f, d + border_w));
        half border_mask = clamp(half(1.0h) - inner_alpha, half(0.0h), half(1.0h));
        half4 bcol = in.border_color;
        half bm = bcol.a * border_mask;
        half inv_bm = half(1.0h) - bm;
        half out_a = fma(col.a, inv_bm, bm);
        half3 out_rgb = fma(col.rgb, half3(col.a * inv_bm), bcol.rgb * bm) / max(out_a, half(1e-4h));
        col = half4(out_rgb, out_a);
    }

    col.a *= outer_alpha * rclip_a;
    return half4(col.rgb * col.a, col.a);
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
    half4  tint [[flat]];
    float4 clip_rect [[flat]];
    float4 rclip_rect [[flat]];
    float  rclip_radius [[flat]];
};

vertex MfQuadOut mf_quad_vs(uint vid [[vertex_id]],
                            uint iid [[instance_id]],
                            constant MfFrameUniforms &u [[buffer(0)]],
                            const device MfQuadUniforms *quads [[buffer(1)]]) {
    const float2 kPos[6] = {
        float2(0.0, 0.0), float2(1.0, 0.0), float2(1.0, 1.0),
        float2(0.0, 0.0), float2(1.0, 1.0), float2(0.0, 1.0)
    };
    const device MfQuadUniforms &q = quads[iid];
    float2 f = kPos[vid];
    float2 px = fma(f, q.rect.zw, q.rect.xy);
    float2 ndc = mf_px_to_ndc(px, u.viewport_size);
    MfQuadOut out;
    out.position     = float4(ndc, 0.0f, 1.0f);
    out.uv           = mix(q.uv_rect.xy, q.uv_rect.zw, f);
    out.screen_px    = px;
    out.tint         = half4(q.tint);
    out.clip_rect    = q.clip_rect;
    out.rclip_rect   = q.rclip_rect;
    out.rclip_radius = q.rclip_params.x;
    return out;
}

fragment half4 mf_quad_fs(MfQuadOut in [[stage_in]],
                          texture2d<half> tex [[texture(0)]]) {
    half edge_fade = half(1.0h);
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
            edge_fade = half(smoothstep(c0.x, c0.x + 22.0f, in.screen_px.x) *
                             (1.0f - smoothstep(c1.x - 22.0f, c1.x, in.screen_px.x)));
        }
    }
    half rclip_a = half(mf_rounded_clip_alpha(in.screen_px, in.rclip_rect, in.rclip_radius));
    if (rclip_a <= half(0.002h)) discard_fragment();

    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    half4 t = tex.sample(s, in.uv);
    half a = in.tint.a * edge_fade * rclip_a;
    return half4(t.rgb * in.tint.rgb * a, t.a * a);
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
    half4  color [[flat]];
    float4 clip_rect [[flat]];
    float4 rclip_rect [[flat]];
    float  rclip_radius [[flat]];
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
    float2 px = fma(f, g.pos_size.zw, g.pos_size.xy);
    float2 ndc = mf_px_to_ndc(px, u.viewport_size);

    MfGlyphOut out;
    out.position     = float4(ndc, 0.0f, 1.0f);
    out.uv           = mix(g.uv_rect.xy, g.uv_rect.zw, f);
    out.screen_px    = px;
    out.color        = half4(g.color);
    out.clip_rect    = g.clip_rect;
    out.rclip_rect   = g.rclip_rect;
    out.rclip_radius = g.rclip_params.x;
    return out;
}

fragment half4 mf_atlas_text_fs(MfGlyphOut in [[stage_in]],
                                texture2d<half> atlasTex [[texture(0)]]) {
    half edge_fade = half(1.0h);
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
            edge_fade = half(smoothstep(c0.x, c0.x + 22.0f, in.screen_px.x) *
                             (1.0f - smoothstep(c1.x - 22.0f, c1.x, in.screen_px.x)));
        }
    }

    half rclip_a = half(mf_rounded_clip_alpha(in.screen_px, in.rclip_rect, in.rclip_radius));
    if (rclip_a <= half(0.002h)) discard_fragment();

    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    half cov = atlasTex.sample(s, in.uv).r;
    half a = cov * in.color.a * edge_fade * rclip_a;
    if (a <= half(0.002h)) discard_fragment();
    return half4(in.color.rgb * a, a);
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
    float  seg_len [[flat]];
    float  half_thick [[flat]];
    float  dashed [[flat]];
    float  dash_offset [[flat]];
    half4  color [[flat]];
    float4 rclip_rect [[flat]];
    float  rclip_radius [[flat]];
};

vertex MfLineOut mf_line_vs(uint vid [[vertex_id]],
                            uint iid [[instance_id]],
                            constant MfFrameUniforms &u [[buffer(0)]],
                            constant MfLineInstance *lines [[buffer(1)]]) {
    MfLineInstance ln = lines[iid];
    float2 p0 = ln.pts.xy, p1 = ln.pts.zw;
    float2 d = p1 - p0;
    float raw_len = length(d);
    float2 dir = (raw_len > 1e-4f) ? (d / raw_len) : float2(1.0f, 0.0f);
    float2 nrm = float2(-dir.y, dir.x);
    float len = raw_len;
    float ht = max(0.0f, ln.thickness * 0.5f);
    float pad = ht + 1.6f;

    const float2 quad[6] = {
        float2(0.0, -1.0), float2(1.0, -1.0), float2(1.0, 1.0),
        float2(0.0, -1.0), float2(1.0,  1.0), float2(0.0, 1.0)
    };
    float2 q = quad[vid];
    float along = mix(-pad, len + pad, q.x);
    float perp  = q.y * pad;
    float2 px   = p0 + dir * along + nrm * perp;
    float2 ndc  = mf_px_to_ndc(px, u.viewport_size);

    MfLineOut out;
    out.position     = float4(ndc, 0.0f, 1.0f);
    out.local        = float2(along, perp);
    out.screen_px    = px;
    out.seg_len      = len;
    out.half_thick   = ht;
    out.dashed       = ln.dashed;
    out.dash_offset  = ln.dash_offset - u.time_sec * ln.flow_speed;
    out.color        = half4(ln.color);
    out.rclip_rect   = ln.rclip_rect;
    out.rclip_radius = ln.rclip_params.x;
    return out;
}

fragment half4 mf_line_fs(MfLineOut in [[stage_in]]) {
    half rclip_a = half(mf_rounded_clip_alpha(in.screen_px, in.rclip_rect, in.rclip_radius));
    if (rclip_a <= half(0.002h)) discard_fragment();

    float cx = clamp(in.local.x, 0.0f, in.seg_len);
    float dist = length(in.local - float2(cx, 0.0f)) - in.half_thick;
    half a = half(1.0f - smoothstep(-0.6f, 0.6f, dist));
    if (in.dashed > 0.5f) {
        float phase = fract((in.local.x + in.dash_offset) / in.dashed);
        a *= half(smoothstep(0.0f, 0.08f, phase) * (1.0f - smoothstep(0.54f, 0.64f, phase)));
    }
    a *= rclip_a;
    if (a <= half(0.002h)) discard_fragment();
    half4 c = in.color;
    c.a *= a;
    return half4(c.rgb * c.a, c.a);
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
    float  radius [[flat]];
    float  ring_w [[flat]];
    half4  color [[flat]];
    float4 rclip_rect [[flat]];
    float  rclip_radius [[flat]];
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
    float2 ndc = mf_px_to_ndc(px, u.viewport_size);

    MfParticleOut out;
    out.position     = float4(ndc, 0.0f, 1.0f);
    out.local        = local;
    out.screen_px    = px;
    out.radius       = r;
    out.ring_w       = pt.pos_size.w;
    out.color        = half4(pt.color);
    out.rclip_rect   = pt.rclip_rect;
    out.rclip_radius = pt.rclip_params.x;
    return out;
}

fragment half4 mf_particle_fs(MfParticleOut in [[stage_in]]) {
    half rclip_a = half(mf_rounded_clip_alpha(in.screen_px, in.rclip_rect, in.rclip_radius));
    if (rclip_a <= half(0.002h)) discard_fragment();

    float d = length(in.local);
    half a = half(0.0h);
    if (in.ring_w > 0.1f) {
        float rd = abs(d - in.radius) - in.ring_w * 0.5f;
        a = half(1.0f - smoothstep(-0.7f, 0.7f, rd));
    } else {
        /* Soft luminous spark core + glow halo */
        float norm = d / max(in.radius, 1.0f);
        if (norm > 1.25f) discard_fragment();
        half core = half(1.0f - smoothstep(0.35f, 0.92f, norm));
        half halo = half(exp(-norm * norm * 2.8f)) * half(0.55h);
        a = clamp(core + halo, half(0.0h), half(1.0h));
    }
    half out_a = a * in.color.a * rclip_a;
    if (out_a <= half(0.002h)) discard_fragment();
    return half4(in.color.rgb * out_a, out_a);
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
    half4  color;
    half   edge_aa;
};

vertex MfVecOut mf_vec_vs(uint vid [[vertex_id]],
                          constant MfFrameUniforms &u [[buffer(0)]],
                          const device MfVecVertex *verts [[buffer(1)]]) {
    MfVecVertex v = verts[vid];
    float2 ndc = mf_px_to_ndc(v.pos, u.viewport_size);
    MfVecOut out;
    out.position  = float4(ndc, 0.0f, 1.0f);
    out.screen_px = v.pos;
    out.color     = half4(v.color);
    out.edge_aa   = half(v.edgeAA);
    return out;
}

fragment half4 mf_vec_fs(MfVecOut in [[stage_in]],
                         constant MfVecClipUniforms &vc [[buffer(0)]]) {
    half rclip_a = half(mf_rounded_clip_alpha(in.screen_px, vc.rclip_rect, vc.rclip_params.x));
    if (rclip_a <= half(0.002h)) discard_fragment();

    /* Analytical smooth edge antialiasing (0 = outer feather edge, 1 = solid interior) */
    half aa = clamp(in.edge_aa, half(0.0h), half(1.0h));
    half cov = aa * aa * fma(half(-2.0h), aa, half(3.0h));
    half out_a = clamp(in.color.a * cov * rclip_a, half(0.0h), half(1.0h));
    if (out_a <= half(0.002h)) discard_fragment();
    return half4(in.color.rgb * out_a, out_a);
}

/* =========================================================================
 * 6. MetalForge General CSS GPU Rendering Pipelines
 *    - Independent 4-corner SDF + Apple G2 Superellipse Squircle
 *    - Evan Wallace Analytical Gaussian erf() Outer & Inset Box Shadows
 *    - Multi-Stop (<=8) Linear / Radial / Conic Oklab & sRGB Gradients + IGN
 *    - Per-Side Border Widths, Colors & Solid/Dashed/Dotted/Double Styles
 *    - Full 4x4 Perspective-Correct Projective Transforms (2D & 3D)
 *    - CSS Image Pipeline with Repeat, Pixelated Mode & 4x4 Filter Color Matrix
 *    - Transformed 4-Corner Dual-Kawase Backdrop Filter Pipeline
 * ========================================================================= */
static inline float mf_erf_approx(float x) {
    float s = sign(x);
    float a = abs(x);
    float a2 = a * a;
    float p = fma(0.078108f, a2, 0.230389f);
    p = fma(p, a, 0.278393f);
    float t = fma(p, a, 1.0f);
    t *= t;
    float t2 = t * t;
    return fma(-s, 1.0f / t2, s);
}

static inline float mf_sd_rbox4(float2 p, float2 b, float4 radii, float squircle_n) {
    /* radii: x=TL, y=TR, z=BR, w=BL — branchless corner selection */
    float2 hb = max(b, float2(0.0f));
    float2 r_tb = select(radii.xw, radii.yz, p.x > 0.0f);
    float r = clamp(select(r_tb.x, r_tb.y, p.y > 0.0f), 0.0f, min(hb.x, hb.y));
    float2 q = abs(p) - hb + float2(r);
    float2 qpos = max(q, float2(0.0f));
    float corner_d;
    if (squircle_n > 2.05f && r > 0.5f && (qpos.x > 0.0f && qpos.y > 0.0f)) {
        float2 u = qpos / r;
        if (abs(squircle_n - 4.0f) < 0.02f) {
            /* Fast hardware-friendly squircle-4 (Apple G2 standard): 0 transcendental pow() */
            float2 u2 = u * u;
            float2 u4 = u2 * u2;
            corner_d = sqrt(sqrt(u4.x + u4.y)) * r;
        } else {
            float pn = clamp(squircle_n, 2.0f, 6.0f);
            corner_d = powr(powr(u.x, pn) + powr(u.y, pn), 1.0f / pn) * r;
        }
    } else {
        corner_d = length(qpos);
    }
    return corner_d + min(max(q.x, q.y), 0.0f) - r;
}

static inline float mf_shadow_gaussian_rbox(float2 p, float2 half_sz, float4 radii, float blur_radius) {
    float2 b = max(half_sz, float2(0.001f));
    if (blur_radius <= 0.5f) {
        float d = mf_sd_rbox4(p, b, radii, 2.0f);
        return 1.0f - smoothstep(-0.55f, 0.55f, d);
    }
    float avg_r = clamp((radii.x + radii.y + radii.z + radii.w) * 0.25f, 0.0f, min(b.x, b.y));
    float sigma = max(0.5f, blur_radius * 0.5f);
    float inv_s2 = 1.0f / (sigma * 1.41421356f);
    float y0 = max(-b.y, p.y - 3.0f * sigma);
    float y1 = min( b.y, p.y + 3.0f * sigma);
    if (y1 <= y0) return 0.0f;

    /* Exact closed-form separable Gaussian fast path when unrounded or in straight vertical band */
    float straight_y = b.y - avg_r;
    if (avg_r <= 0.01f || (y0 >= -straight_y && y1 <= straight_y)) {
        float gx = 0.5f * (mf_erf_approx((p.x + b.x) * inv_s2) - mf_erf_approx((p.x - b.x) * inv_s2));
        float gy = 0.5f * (mf_erf_approx((p.y + b.y) * inv_s2) - mf_erf_approx((p.y - b.y) * inv_s2));
        return clamp(gx * gy, 0.0f, 1.0f);
    }

    float step_y  = (y1 - y0) * (1.0f / 6.0f);
    float inv_2s2 = 0.5f / (sigma * sigma);
    float scale_y = (0.39894228f / sigma) * step_y;
    float r2      = avg_r * avg_r;
    float acc     = 0.0f;
    for (int i = 0; i < 6; i++) {
        float y = fma(float(i) + 0.5f, step_y, y0);
        float dy_c = max(0.0f, abs(y) - straight_y);
        float inset_x = (dy_c > 0.0f)
            ? (avg_r - sqrt(max(0.0f, fma(-dy_c, dy_c, r2))))
            : 0.0f;
        float hx = max(0.0f, b.x - inset_x);
        float gx = 0.5f * (mf_erf_approx((p.x + hx) * inv_s2) - mf_erf_approx((p.x - hx) * inv_s2));
        float dy = p.y - y;
        float gy = exp(-(dy * dy) * inv_2s2);
        acc = fma(gx, gy, acc);
    }
    return clamp(acc * scale_y, 0.0f, 1.0f);
}

static inline float mf_css_clip_path_alpha(float2 local_px, float2 half_sz, float4 clip_params, float2 clip_meta, float aa_w) {
    /* clip_meta.x: kind (0=none, 1=inset, 2=circle, 3=ellipse), clip_meta.y: radius */
    int kind = (int)round(clip_meta.x);
    if (kind == 0) return 1.0f;
    float2 sz = half_sz * 2.0f;
    if (kind == 1) {
        /* inset(top, right, bottom, left round radius) */
        float2 cmin = -half_sz + float2(clip_params.w, clip_params.x);
        float2 cmax =  half_sz - float2(clip_params.y, clip_params.z);
        float2 ch = max((cmax - cmin) * 0.5f, float2(0.0f));
        float2 cc = (cmin + cmax) * 0.5f;
        float d = mf_sd_rbox(local_px - cc, ch, clip_meta.y);
        return 1.0f - smoothstep(-aa_w, aa_w, d);
    } else if (kind == 2) {
        /* circle(r at cx cy) */
        float2 center = (clip_params.xy - 0.5f) * sz;
        float rad = (clip_params.z > 0.0f) ? clip_params.z : min(half_sz.x, half_sz.y);
        float d = length(local_px - center) - rad;
        return 1.0f - smoothstep(-aa_w, aa_w, d);
    } else if (kind == 3) {
        /* ellipse(rx ry at cx cy) */
        float2 center = (clip_params.xy - 0.5f) * sz;
        float2 rad = max(float2(clip_params.z > 0.0f ? clip_params.z : half_sz.x,
                                clip_params.w > 0.0f ? clip_params.w : half_sz.y), float2(1.0f));
        float2 q = (local_px - center) / rad;
        float k0 = length(q);
        float k1 = length(q / rad);
        float d = (k0 > 1e-5f) ? (k0 * (k0 - 1.0f) / max(k1, 1e-5f)) : -min(rad.x, rad.y);
        return 1.0f - smoothstep(-aa_w, aa_w, d);
    }
    return 1.0f;
}

static inline float4 mf_css_project_pos(float2 logical_px, float4x4 world_m, float2 viewport_size, thread float2 &out_screen_px) {
    float4 wp = world_m * float4(logical_px, 0.0f, 1.0f);
    float w = (abs(wp.w) > 1e-5f) ? wp.w : 1.0f;
    out_screen_px = wp.xy / w;
    /* Preserve clip-space w so Metal executes hardware perspective-correct interpolation for 3D transforms */
    float2 ndc = mf_px_to_ndc(out_screen_px, viewport_size);
    return float4(ndc * w, 0.0f, w);
}

struct MfCssBoxUniforms {
    float4x4 world_matrix;
    float4   rect;              /* x, y, w, h in local space */
    float4   radii;             /* TL, TR, BR, BL */
    float4   border_widths;     /* top, right, bottom, left */
    float4   border_styles;     /* top, right, bottom, left (0..4) */
    float4   border_colors[4];  /* top, right, bottom, left straight RGBA */
    float4   bg_color;          /* straight RGBA */
    float4   grad_params;       /* x: type (0..3), y: angle_rad, z: center_x, w: center_y */
    float4   grad_extra;        /* x: radius_x, y: radius_y, z: stop_count, w: interp_space + 16*repeating */
    float4   grad_colors[8];    /* straight RGBA stops */
    float4   grad_pos_03;       /* stop positions 0..3 */
    float4   grad_pos_47;       /* stop positions 4..7 */
    float4   shadow_params;     /* x: mode (0=box, 1=outer shadow, 2=inset shadow), y: blur, z: spread, w: squircle_n */
    float4   shadow_offset;     /* x: ox, y: oy, z: opacity, w: pad */
    float4   clip_params;       /* clip-path params */
    float4   clip_meta;         /* x: clip kind, y: clip radius, z: reserved, w: reserved */
    float4   rclip_rect;        /* active rounded ancestor clip */
    float4   rclip_params;      /* x: rounded clip radius */
    float4x4 filter_matrix;     /* composed CSS filter 4x4 color matrix */
    float4   filter_bias;       /* additive bias; w > 0.5 => filter active */
};

struct MfCssBoxOut {
    float4 position [[position]];
    float2 local_px;
    float2 half_size [[flat]];
    float2 screen_px;
    float2 viewport_size [[flat]];
    uint   box_idx [[flat]];
};

vertex MfCssBoxOut mf_css_box_vs(uint vid [[vertex_id]],
                                 uint iid [[instance_id]],
                                 constant MfFrameUniforms &u [[buffer(0)]],
                                 const device MfCssBoxUniforms *boxes [[buffer(1)]]) {
    const float2 corners[6] = {
        float2(-1.0, -1.0), float2( 1.0, -1.0), float2( 1.0,  1.0),
        float2(-1.0, -1.0), float2( 1.0,  1.0), float2(-1.0,  1.0)
    };
    const device MfCssBoxUniforms &b = boxes[iid];
    float2 half_sz = max(b.rect.zw * 0.5f, float2(0.0f));
    float2 center  = b.rect.xy + half_sz;
    float pad = max(2.0f, b.shadow_offset.w);
    float2 local = corners[vid] * (half_sz + float2(pad));
    float2 pos_px = center + local;

    float2 screen_px;
    MfCssBoxOut out;
    out.position      = mf_css_project_pos(pos_px, b.world_matrix, u.viewport_size, screen_px);
    out.local_px      = local;
    out.half_size     = half_sz;
    out.screen_px     = screen_px;
    out.viewport_size = u.viewport_size;
    out.box_idx       = iid;
    return out;
}

static inline float mf_css_grad_stop_pos(const device MfCssBoxUniforms &b, int idx) {
    if (idx < 4) return b.grad_pos_03[idx];
    return b.grad_pos_47[idx - 4];
}

static inline half4 mf_css_sample_gradient_h(float2 local_px, float2 half_sz, float2 screen_px, const device MfCssBoxUniforms &b) {
    int gtype = (int)round(b.grad_params.x);
    int scount = clamp((int)round(b.grad_extra.z), 0, 8);
    if (gtype == 0 || scount <= 0) return half4(0.0h);

    float2 sz = max(half_sz * 2.0f, float2(1.0f));
    float2 uv = (local_px + half_sz) / sz;
    float t = 0.0f;

    if (gtype == 1) {
        /* CSS linear-gradient: 0deg = to top (0,-1), 90deg = to right (1,0), 180deg = to bottom (0,1) */
        float ang = b.grad_params.y;
        float2 dir = float2(sin(ang), -cos(ang));
        float proj_len = fma(abs(dir.x), half_sz.x, abs(dir.y) * half_sz.y);
        t = fma(dot(local_px, dir) / max(proj_len, 1e-4f), 0.5f, 0.5f);
    } else if (gtype == 2) {
        /* CSS radial-gradient */
        float2 ctr = float2(b.grad_params.z, b.grad_params.w);
        float2 d = uv - ctr;
        float rx = (b.grad_extra.x > 0.01f) ? b.grad_extra.x : max(ctr.x, 1.0f - ctr.x);
        float ry = (b.grad_extra.y > 0.01f) ? b.grad_extra.y : max(ctr.y, 1.0f - ctr.y);
        t = length(d / max(float2(rx, ry), float2(1e-4f)));
    } else if (gtype == 3) {
        /* CSS conic-gradient: 0deg = 12 o'clock clockwise */
        float2 ctr = (float2(b.grad_params.z, b.grad_params.w) - 0.5f) * sz;
        float2 d = local_px - ctr;
        float ang = ((dot(d, d) > 1e-10f) ? atan2(d.x, -d.y) : 0.0f) - b.grad_params.y;
        t = fract(ang * (1.0f / 6.28318530718f));
    }

    bool repeating = (b.grad_extra.w >= 16.0f);
    int interp = (int)round(fmod(b.grad_extra.w, 16.0f));
    float s_first = b.grad_pos_03.x;
    float s_last  = mf_css_grad_stop_pos(b, scount - 1);
    if (repeating) {
        float span = max(1e-4f, s_last - s_first);
        t = fma(fract((t - s_first) / span), span, s_first);
    }
    t = clamp(t, 0.0f, 1.0f);

    if (t <= s_first || scount == 1) return half4(b.grad_colors[0]);
    if (t >= s_last) return half4(b.grad_colors[scount - 1]);

    half4 ca = half4(b.grad_colors[0]);
    half4 cb = half4(b.grad_colors[scount - 1]);
    half frac = half(0.0h);
    if (scount == 2) {
        float dspan = s_last - s_first;
        frac = half((dspan > 1e-5f) ? clamp((t - s_first) / dspan, 0.0f, 1.0f) : 0.0f);
    } else {
        float prev_s = s_first;
        for (int i = 0; i < scount - 1; i++) {
            float next_s = mf_css_grad_stop_pos(b, i + 1);
            if (t >= prev_s && t <= next_s) {
                ca = half4(b.grad_colors[i]);
                cb = half4(b.grad_colors[i + 1]);
                float dspan = next_s - prev_s;
                frac = half((dspan > 1e-5f) ? clamp((t - prev_s) / dspan, 0.0f, 1.0f) : 0.0f);
                break;
            }
            prev_s = next_s;
        }
    }

    half4 res;
    if (interp == 2 || interp == 3) {
        /* Perceptual Oklab/OKLCH interpolation */
        res.rgb = oklab_mix_h(ca.rgb, cb.rgb, frac);
    } else if (interp == 1) {
        res.rgb = linear_to_srgb_h(mix(srgb_to_linear_h(ca.rgb), srgb_to_linear_h(cb.rgb), frac));
    } else {
        res.rgb = mix(ca.rgb, cb.rgb, frac);
    }
    res.rgb = clamp(res.rgb + half3(mf_ign_dither_h(screen_px)), half3(0.0h), half3(1.0h));
    res.a = mix(ca.a, cb.a, frac);
    return res;
}

fragment half4 mf_css_box_fs(MfCssBoxOut in [[stage_in]],
                             const device MfCssBoxUniforms *boxes [[buffer(0)]]) {
    const device MfCssBoxUniforms &b = boxes[in.box_idx];
    half rclip_a = half(mf_rounded_clip_alpha(in.screen_px, b.rclip_rect, b.rclip_params.x));
    if (rclip_a <= half(0.002h)) discard_fragment();

    float aa_w = max(0.55f, length(fwidth(in.local_px)) * 0.5f);
    half opacity = clamp(half(b.shadow_offset.z), half(0.0h), half(1.0h));
    int pass_mode = (int)round(b.shadow_params.x);
    float squircle_n = max(2.0f, b.shadow_params.w);

    /* Mode 1: Outer Drop Shadow (Evan Wallace analytical Gaussian erf() rounded-box convolution) */
    if (pass_mode == 1) {
        float blur = max(0.0f, b.shadow_params.y);
        float spread = b.shadow_params.z;
        float2 sh_half = max(in.half_size + float2(spread), float2(0.5f));
        float4 sh_rad = max(b.radii + float4(spread), float4(0.0f));
        float2 sp = in.local_px - b.shadow_offset.xy;
        half cov = half(mf_shadow_gaussian_rbox(sp, sh_half, sh_rad, blur));
        half out_a = clamp(cov * half(b.bg_color.a) * opacity * rclip_a, half(0.0h), half(1.0h));
        if (out_a <= half(0.002h)) discard_fragment();
        return half4(half3(b.bg_color.rgb) * out_a, out_a);
    }

    /* Mode 2: Inset Inner Shadow (clipped strictly inside the element's rounded box) */
    if (pass_mode == 2) {
        float d_outer = mf_sd_rbox4(in.local_px, in.half_size, b.radii, squircle_n);
        half box_mask = half(1.0f - smoothstep(-aa_w, aa_w, d_outer));
        if (box_mask <= half(0.002h)) discard_fragment();
        float blur = max(0.0f, b.shadow_params.y);
        float spread = b.shadow_params.z;
        float2 sh_half = max(in.half_size - float2(spread), float2(0.5f));
        float4 sh_rad = max(b.radii - float4(spread), float4(0.0f));
        float2 sp = in.local_px - b.shadow_offset.xy;
        half inner_cov = half(mf_shadow_gaussian_rbox(sp, sh_half, sh_rad, blur));
        half inset_a = (half(1.0h) - inner_cov) * box_mask;
        half out_a = clamp(inset_a * half(b.bg_color.a) * opacity * rclip_a, half(0.0h), half(1.0h));
        if (out_a <= half(0.002h)) discard_fragment();
        return half4(half3(b.bg_color.rgb) * out_a, out_a);
    }

    /* Mode 0: Main CSS Box (Background Color + Multi-Stop Gradient + Per-Side Borders + Clip-Path + Filter Matrix) */
    half clip_a = (b.clip_meta.x > 0.5f)
        ? half(mf_css_clip_path_alpha(in.local_px, in.half_size, b.clip_params, b.clip_meta.xy, aa_w))
        : half(1.0h);
    if (clip_a <= half(0.002h)) discard_fragment();

    float d_outer = mf_sd_rbox4(in.local_px, in.half_size, b.radii, squircle_n);
    half outer_mask = half(1.0f - smoothstep(-aa_w, aa_w, d_outer));
    if (outer_mask <= half(0.002h)) discard_fragment();

    /* Base background color + gradient composite */
    half4 col = half4(b.bg_color);
    if (b.grad_params.x > 0.5f) {
        half4 g = mf_css_sample_gradient_h(in.local_px, in.half_size, in.screen_px, b);
        half inv_ga = half(1.0h) - g.a;
        half out_a = fma(col.a, inv_ga, g.a);
        half3 out_rgb = fma(col.rgb, half3(col.a * inv_ga), g.rgb * g.a) / max(out_a, half(1e-4h));
        col = half4(out_rgb, out_a);
    }

    /* Per-side borders (top=x, right=y, bottom=z, left=w) */
    float max_bw = max(max(b.border_widths.x, b.border_widths.y), max(b.border_widths.z, b.border_widths.w));
    if (max_bw > 0.01f) {
        float2 inner_half = max(in.half_size - float2((b.border_widths.y + b.border_widths.w) * 0.5f,
                                                      (b.border_widths.x + b.border_widths.z) * 0.5f), float2(0.0f));
        float2 inner_shift = float2((b.border_widths.w - b.border_widths.y) * 0.5f,
                                    (b.border_widths.x - b.border_widths.z) * 0.5f);
        float4 inner_rad = max(b.radii - float4(max(b.border_widths.x, b.border_widths.w),
                                                max(b.border_widths.x, b.border_widths.y),
                                                max(b.border_widths.z, b.border_widths.y),
                                                max(b.border_widths.z, b.border_widths.w)), float4(0.0f));
        float d_inner = mf_sd_rbox4(in.local_px - inner_shift, inner_half, inner_rad, squircle_n);
        half inner_mask = half(1.0f - smoothstep(-aa_w, aa_w, d_inner));
        half border_band = clamp(half(1.0h) - inner_mask, half(0.0h), half(1.0h));

        if (border_band > half(0.002h)) {
            /* Select closest border side via diagonal corner miter */
            float dt = (b.border_widths.x > 0.01f) ? ((in.local_px.y + in.half_size.y) / b.border_widths.x) : 1e6f;
            float dr = (b.border_widths.y > 0.01f) ? ((in.half_size.x - in.local_px.x) / b.border_widths.y) : 1e6f;
            float db = (b.border_widths.z > 0.01f) ? ((in.half_size.y - in.local_px.y) / b.border_widths.z) : 1e6f;
            float dl = (b.border_widths.w > 0.01f) ? ((in.local_px.x + in.half_size.x) / b.border_widths.w) : 1e6f;

            float min_d = min(min(dt, dr), min(db, dl));
            int side = 0;
            float side_bw = b.border_widths.x;
            float along = in.local_px.x;
            if (min_d == dr) { side = 1; side_bw = b.border_widths.y; along = in.local_px.y; }
            else if (min_d == db) { side = 2; side_bw = b.border_widths.z; along = in.local_px.x; }
            else if (min_d == dl) { side = 3; side_bw = b.border_widths.w; along = in.local_px.y; }

            int bstyle = (int)round(b.border_styles[side]);
            half4 bcol = half4(b.border_colors[side]);
            half pattern = half(1.0h);
            if (bstyle == 0) {
                pattern = half(0.0h);
            } else if (bstyle == 2) { /* dashed */
                float per = max(4.0f, side_bw * 4.5f);
                pattern = (fmod(abs(along), per) < per * 0.58f) ? half(1.0h) : half(0.0h);
            } else if (bstyle == 3) { /* dotted */
                float per = max(3.0f, side_bw * 2.2f);
                float cell = fmod(abs(along), per) - per * 0.5f;
                pattern = half(1.0f - smoothstep(side_bw * 0.42f, side_bw * 0.58f, abs(cell)));
            } else if (bstyle == 4 && side_bw >= 2.5f) { /* double */
                float frac = clamp(-d_outer / max(side_bw, 1.0f), 0.0f, 1.0f);
                pattern = (frac < 0.34f || frac > 0.66f) ? half(1.0h) : half(0.0h);
            }

            half bm = border_band * pattern * bcol.a;
            half inv_bm = half(1.0h) - bm;
            half out_a = fma(col.a, inv_bm, bm);
            half3 out_rgb = fma(col.rgb, half3(col.a * inv_bm), bcol.rgb * bm) / max(out_a, half(1e-4h));
            col = half4(out_rgb, out_a);
        }
    }

    /* Optional composed 4x4 CSS Filter color matrix */
    if (b.filter_bias.w > 0.5f) {
        half4x4 fm = half4x4(half4(b.filter_matrix[0]), half4(b.filter_matrix[1]),
                             half4(b.filter_matrix[2]), half4(b.filter_matrix[3]));
        half4 fc = fm * half4(col.rgb, half(1.0h)) + half4(half3(b.filter_bias.rgb), half(0.0h));
        col.rgb = clamp(fc.rgb, half3(0.0h), half3(1.0h));
    }

    col.a *= outer_mask * clip_a * opacity * rclip_a;
    if (col.a <= half(0.002h)) discard_fragment();
    return half4(col.rgb * col.a, col.a);
}

/* =========================================================================
 * 6B. CSS Transformed Image & Background-Image Pipeline + 4x4 Filter Matrix
 * ========================================================================= */
struct MfCssImageUniforms {
    float4x4 world_matrix;
    float4   dest_rect;     /* target quad x, y, w, h in element local space */
    float4   box_rect;      /* element border/clip box x, y, w, h */
    float4   radii;         /* TL, TR, BR, BL */
    float4   uv_rect;       /* u0, v0, u1, v1 */
    float4   params;        /* x: opacity, y: squircle_n, z: repeat_mode (0..3), w: pixelated (0/1) */
    float4   clip_params;
    float4   clip_meta;
    float4   rclip_rect;
    float4   rclip_params;
    float4x4 filter_matrix;
    float4   filter_bias;   /* w > 0.5 => apply filter_matrix */
};

struct MfCssImageOut {
    float4 position [[position]];
    float2 uv;
    float2 box_local_px;
    float2 box_half_size [[flat]];
    float2 screen_px;
    uint   img_idx [[flat]];
};

vertex MfCssImageOut mf_css_image_vs(uint vid [[vertex_id]],
                                     uint iid [[instance_id]],
                                     constant MfFrameUniforms &u [[buffer(0)]],
                                     const device MfCssImageUniforms *imgs [[buffer(1)]]) {
    const float2 kPos[6] = {
        float2(0.0, 0.0), float2(1.0, 0.0), float2(1.0, 1.0),
        float2(0.0, 0.0), float2(1.0, 1.0), float2(0.0, 1.0)
    };
    const device MfCssImageUniforms &img = imgs[iid];
    float2 f = kPos[vid];
    float2 px = fma(f, img.dest_rect.zw, img.dest_rect.xy);
    float2 box_half = max(img.box_rect.zw * 0.5f, float2(0.0f));
    float2 box_ctr  = img.box_rect.xy + box_half;

    float2 screen_px;
    MfCssImageOut out;
    out.position      = mf_css_project_pos(px, img.world_matrix, u.viewport_size, screen_px);
    out.uv            = mix(img.uv_rect.xy, img.uv_rect.zw, f);
    out.box_local_px  = px - box_ctr;
    out.box_half_size = box_half;
    out.screen_px     = screen_px;
    out.img_idx       = iid;
    return out;
}

fragment half4 mf_css_image_fs(MfCssImageOut in [[stage_in]],
                               const device MfCssImageUniforms *imgs [[buffer(0)]],
                               texture2d<half> tex [[texture(0)]]) {
    const device MfCssImageUniforms &img = imgs[in.img_idx];
    half rclip_a = half(mf_rounded_clip_alpha(in.screen_px, img.rclip_rect, img.rclip_params.x));
    if (rclip_a <= half(0.002h)) discard_fragment();

    float aa_w = max(0.55f, length(fwidth(in.box_local_px)) * 0.5f);
    half clip_a = (img.clip_meta.x > 0.5f)
        ? half(mf_css_clip_path_alpha(in.box_local_px, in.box_half_size, img.clip_params, img.clip_meta.xy, aa_w))
        : half(1.0h);
    if (clip_a <= half(0.002h)) discard_fragment();

    float d = mf_sd_rbox4(in.box_local_px, in.box_half_size, img.radii, max(2.0f, img.params.y));
    half box_a = half(1.0f - smoothstep(-aa_w, aa_w, d));
    if (box_a <= half(0.002h)) discard_fragment();

    float2 uv = in.uv;
    int rep = (int)round(img.params.z);
    if (rep == 1) { uv = fract(uv); }
    else if (rep == 2) { uv.x = fract(uv.x); if (uv.y < 0.0f || uv.y > 1.0f) discard_fragment(); }
    else if (rep == 3) { uv.y = fract(uv.y); if (uv.x < 0.0f || uv.x > 1.0f) discard_fragment(); }

    half4 texel;
    if (img.params.w > 0.5f) {
        constexpr sampler s_near(mag_filter::nearest, min_filter::nearest, address::clamp_to_edge);
        texel = tex.sample(s_near, uv);
    } else {
        constexpr sampler s_lin(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
        texel = tex.sample(s_lin, uv);
    }

    half mask = clamp(half(img.params.x) * box_a * clip_a * rclip_a, half(0.0h), half(1.0h));
    half out_a = clamp(texel.a * mask, half(0.0h), half(1.0h));
    if (out_a <= half(0.002h)) discard_fragment();

    if (img.filter_bias.w > 0.5f) {
        /* Convert premultiplied texture sample to straight RGB only when applying CSS filter matrix */
        half3 rgb = (texel.a > half(1e-4h)) ? clamp(texel.rgb / texel.a, half3(0.0h), half3(1.0h)) : texel.rgb;
        half4x4 fm = half4x4(half4(img.filter_matrix[0]), half4(img.filter_matrix[1]),
                             half4(img.filter_matrix[2]), half4(img.filter_matrix[3]));
        half4 fc = fm * half4(rgb, half(1.0h)) + half4(half3(img.filter_bias.rgb), half(0.0h));
        rgb = clamp(fc.rgb, half3(0.0h), half3(1.0h));
        return half4(rgb * out_a, out_a);
    }
    return half4(texel.rgb * mask, out_a);
}

/* =========================================================================
 * 6C. CSS Transformed 4-Corner Dual-Kawase Backdrop Filter Pipeline
 * ========================================================================= */
fragment half4 mf_css_backdrop_fs(MfCssBoxOut in [[stage_in]],
                                  const device MfCssBoxUniforms *boxes [[buffer(0)]],
                                  texture2d<half> blurTex [[texture(0)]]) {
    const device MfCssBoxUniforms &b = boxes[in.box_idx];
    half rclip_a = half(mf_rounded_clip_alpha(in.screen_px, b.rclip_rect, b.rclip_params.x));
    if (rclip_a <= half(0.002h)) discard_fragment();

    float aa_w = max(0.55f, length(fwidth(in.local_px)) * 0.5f);
    float d = mf_sd_rbox4(in.local_px, in.half_size, b.radii, max(2.0f, b.shadow_params.w));
    half mask = half(1.0f - smoothstep(-aa_w, aa_w, d));
    if (mask <= half(0.002h)) discard_fragment();

    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float2 suv = clamp(in.screen_px / max(in.viewport_size, float2(1.0f)), float2(0.0f), float2(1.0f));
    half4 bg = blurTex.sample(s, suv);

    half sat = max(half(0.0h), half(b.clip_meta.z > 0.0f ? b.clip_meta.z : 1.0f));
    half bri = max(half(0.0h), half(b.clip_meta.w > 0.0f ? b.clip_meta.w : 1.0f));
    half luma = dot(bg.rgb, half3(0.2126h, 0.7152h, 0.0722h));
    half3 rgb = clamp(mix(half3(luma), bg.rgb, sat) * bri, half3(0.0h), half3(1.0h));

    half out_a = clamp(mask * half(b.shadow_offset.z) * rclip_a, half(0.0h), half(1.0h));
    if (out_a <= half(0.002h)) discard_fragment();
    return half4(rgb * out_a, out_a);
}
