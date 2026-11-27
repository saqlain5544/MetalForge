// =========================================================================
// MetalForge v6.0 — Hand-Tuned Apple Silicon ARM64 NEON Assembly Kernels
// Darwin Mach-O arm64 ABI, .align 4, strict AAPCS64 callee-saved discipline
// (Pure leaf functions: ONLY caller-saved x0-x15, v0-v7, v16-v31 touched;
//  NEVER touches x16-x18 [including Darwin x18], x19-x28, x29, x30, sp,
//  or v8-v15 / d8-d15.)
//
// Kernels (28 total: 19 v1 + ld4 AoS rect cull + 8 v2):
//  1.  _mf_asm_minmax_f32            (16-float/iter finite-only NaN/Inf-skipping min/max)
//  2.  _mf_asm_dot_f32               (32-float/iter 8-accum NEON FMA dot product)
//  3.  _mf_asm_is_ascii              (128-byte/iter ldp x4 OR-tree ASCII check)
//  4.  _mf_asm_cull_rects_aabb       (8-wide 2x4-pipe NEON SoA AABB frustum cull)
//  4b. _mf_asm_cull_rects_aos        (8-rect/4-rect ld4 NEON AoS MfRect frustum cull)
//  5.  _mf_asm_spring_step4_crit     (4-wide branchless critically-damped spring)
//  6.  _mf_asm_lerp_f32              (16-float/iter in-place-safe FMA lerp)
//  7.  _mf_asm_premultiply_rgba_f32  (4-color/iter clamped RGBA premultiply)
//  8.  _mf_asm_alpha_blend_rgba_f32  (4-color/iter Porter-Duff SrcOver blend)
//  9.  _mf_asm_mat4_mul              (pure-register alias-safe 4x4 col-major mul)
//  10. _mf_asm_mat4_mul_vec4_batch   (4-vec4/iter alias-safe mat4 * vec4 batch)
//  11. _mf_asm_audio_mix_add_f32     (16-float/iter fmla audio bus mix-add)
//  12. _mf_asm_audio_peak_rms_f32    (16-float/iter single-pass stereo peak + sumsq)
//  13. _mf_asm_fft_butterfly_f32     (8-wide / 4-wide NEON Radix-2 complex butterfly)
//  14. _mf_asm_scan_exclusive_u32    (8-u32/iter NEON Hillis-Steele exclusive scan)
//  15. _mf_asm_radix_hist4_u32       (4-way unrolled single-pass 4x256 LSD histogram)
//  16. _mf_asm_fnv1a_u64             (4x unrolled ARM64 integer FNV-1a 64-bit hash)
//  17. _mf_asm_find_newlines         (64-byte/iter NEON cmeq + fast-skip + 64-bit mask)
//  18. _mf_asm_ascii_advance_f32     (4x unrolled printable ASCII + LUT advance sum)
//  19. _mf_asm_mem_zero_128          (128-byte/iter stp q0,q0 cache-line zero)
//  20. _mf_asm_utf8_count_cp         (64-byte/iter ASCII fast-skip + NEON cmge codepoint count)
//  21. _mf_asm_bvh_aabb_test4_f32    (4-wide NEON BVH AABB-vs-rect overlap 4-bit mask)
//  22. _mf_asm_bvh_ray_slab4_f32     (4-wide NEON BVH ray-slab 4-bit mask + t_near4)
//  23. _mf_asm_lttb_bucket_f32       (4-wide NEON LTTB bucket max-triangle-area index)
//  24. _mf_asm_mul_f32               (16-float/iter 4x unrolled elementwise multiply)
//  25. _mf_asm_stereo_gain_pan_f32   (16-float/iter 4x unrolled mono->stereo FMA pan mix)
//  26. _mf_asm_tanh_approx_f32       (8/4-wide NEON Pade [3/2] clamped tanh approx)
//  27. _mf_asm_srgb_to_linear_f32    (8/4-wide NEON sRGB->linear toe + deg-5 minimax poly)
// =========================================================================

.section __TEXT,__text,regular,pure_instructions

// =========================================================================
// 1. bool mf_asm_minmax_f32(const float *data, size_t count,
//                           float *out_min, float *out_max)
//    4x unrolled 16-float/iter ldp q0,q1 + facge/orn NaN & +/-Inf filter +
//    fminnm/fmaxnm + horizontal fminnmv/fmaxnmv + scalar tail.
//    Returns true (1) if at least one finite element exists, else false (0).
// =========================================================================
.globl _mf_asm_minmax_f32
.align 4
_mf_asm_minmax_f32:
    cbz     x0, .Lminmax_false
    cbz     x1, .Lminmax_false

    // v24 = FLT_MAX (0x7f7fffff) for branchless finite check (|x| <= FLT_MAX)
    movz    w9, #0xffff
    movk    w9, #0x7f7f, lsl #16
    dup     v24.4s, w9

    // Broadcast canonical quiet NaN (0x7FC00000) into 4 min + 4 max accumulators.
    // Non-finite lanes (NaN or +/-Inf) are masked to 0xFFFFFFFF (-qNaN) via facge+orn,
    // which IEEE 754-2008 fminnm/fmaxnm cleanly ignores.
    movz    w9, #0x7fc0, lsl #16
    dup     v16.4s, w9
    mov     v17.16b, v16.16b
    mov     v18.16b, v16.16b
    mov     v19.16b, v16.16b
    mov     v20.16b, v16.16b
    mov     v21.16b, v16.16b
    mov     v22.16b, v16.16b
    mov     v23.16b, v16.16b

    cmp     x1, #16
    b.lo    .Lminmax_vec4

.Lminmax_loop16:
    ldp     q0, q1, [x0], #32
    ldp     q2, q3, [x0], #32
    facge   v4.4s, v24.4s, v0.4s
    facge   v5.4s, v24.4s, v1.4s
    facge   v6.4s, v24.4s, v2.4s
    facge   v7.4s, v24.4s, v3.4s
    orn     v0.16b, v0.16b, v4.16b
    orn     v1.16b, v1.16b, v5.16b
    orn     v2.16b, v2.16b, v6.16b
    orn     v3.16b, v3.16b, v7.16b
    fminnm  v16.4s, v16.4s, v0.4s
    fmaxnm  v20.4s, v20.4s, v0.4s
    fminnm  v17.4s, v17.4s, v1.4s
    fmaxnm  v21.4s, v21.4s, v1.4s
    fminnm  v18.4s, v18.4s, v2.4s
    fmaxnm  v22.4s, v22.4s, v2.4s
    fminnm  v19.4s, v19.4s, v3.4s
    fmaxnm  v23.4s, v23.4s, v3.4s
    sub     x1, x1, #16
    cmp     x1, #16
    b.hs    .Lminmax_loop16

    // Combine 4 min and 4 max accumulators
    fminnm  v16.4s, v16.4s, v17.4s
    fminnm  v18.4s, v18.4s, v19.4s
    fmaxnm  v20.4s, v20.4s, v21.4s
    fmaxnm  v22.4s, v22.4s, v23.4s
    fminnm  v16.4s, v16.4s, v18.4s
    fmaxnm  v20.4s, v20.4s, v22.4s

.Lminmax_vec4:
    cmp     x1, #4
    b.lo    .Lminmax_reduce

.Lminmax_loop4:
    ldr     q0, [x0], #16
    facge   v4.4s, v24.4s, v0.4s
    orn     v0.16b, v0.16b, v4.16b
    fminnm  v16.4s, v16.4s, v0.4s
    fmaxnm  v20.4s, v20.4s, v0.4s
    sub     x1, x1, #4
    cmp     x1, #4
    b.hs    .Lminmax_loop4

.Lminmax_reduce:
    fminnmv s0, v16.4s
    fmaxnmv s1, v20.4s

    cbz     x1, .Lminmax_done

.Lminmax_scalar:
    ldr     s2, [x0], #4
    fabs    s3, s2
    fcmp    s3, s24
    b.hi    1f
    fminnm  s0, s0, s2
    fmaxnm  s1, s1, s2
1:
    subs    x1, x1, #1
    b.ne    .Lminmax_scalar

.Lminmax_done:
    // If result is still NaN (no finite inputs existed), return false
    fcmp    s0, s0
    b.vs    .Lminmax_false
    cbz     x2, 1f
    str     s0, [x2]
1:
    cbz     x3, 2f
    str     s1, [x3]
2:
    mov     w0, #1
    ret

.Lminmax_false:
    mov     w0, #0
    ret


// =========================================================================
// 2. float mf_asm_dot_f32(const float *a, const float *b, size_t count)
//    8-accumulator NEON fmla v.4s loop (32 floats/iter) completely hiding
//    Apple Silicon FMA pipeline latency + 16-float + 4-float + scalar tail.
// =========================================================================
.globl _mf_asm_dot_f32
.align 4
_mf_asm_dot_f32:
    cbz     x0, .Ldot_zero
    cbz     x1, .Ldot_zero
    cbz     x2, .Ldot_zero

    movi    v16.4s, #0
    movi    v17.4s, #0
    movi    v18.4s, #0
    movi    v19.4s, #0

    cmp     x2, #32
    b.lo    .Ldot_vec16

    movi    v20.4s, #0
    movi    v21.4s, #0
    movi    v22.4s, #0
    movi    v23.4s, #0

.Ldot_loop32:
    ldp     q0, q1, [x0]
    ldp     q2, q3, [x1]
    fmla    v16.4s, v0.4s, v2.4s
    fmla    v17.4s, v1.4s, v3.4s
    ldp     q4, q5, [x0, #32]
    ldp     q6, q7, [x1, #32]
    fmla    v18.4s, v4.4s, v6.4s
    fmla    v19.4s, v5.4s, v7.4s
    ldp     q0, q1, [x0, #64]
    ldp     q2, q3, [x1, #64]
    fmla    v20.4s, v0.4s, v2.4s
    fmla    v21.4s, v1.4s, v3.4s
    ldp     q4, q5, [x0, #96]
    ldp     q6, q7, [x1, #96]
    add     x0, x0, #128
    add     x1, x1, #128
    fmla    v22.4s, v4.4s, v6.4s
    fmla    v23.4s, v5.4s, v7.4s
    sub     x2, x2, #32
    cmp     x2, #32
    b.hs    .Ldot_loop32

    fadd    v16.4s, v16.4s, v20.4s
    fadd    v17.4s, v17.4s, v21.4s
    fadd    v18.4s, v18.4s, v22.4s
    fadd    v19.4s, v19.4s, v23.4s

.Ldot_vec16:
    cmp     x2, #16
    b.lo    .Ldot_combine4

    ldp     q0, q1, [x0], #32
    ldp     q2, q3, [x1], #32
    fmla    v16.4s, v0.4s, v2.4s
    fmla    v17.4s, v1.4s, v3.4s
    ldp     q4, q5, [x0], #32
    ldp     q6, q7, [x1], #32
    fmla    v18.4s, v4.4s, v6.4s
    fmla    v19.4s, v5.4s, v7.4s
    sub     x2, x2, #16

.Ldot_combine4:
    fadd    v16.4s, v16.4s, v17.4s
    fadd    v18.4s, v18.4s, v19.4s
    fadd    v16.4s, v16.4s, v18.4s

    cmp     x2, #4
    b.lo    .Ldot_hsum

.Ldot_loop4:
    ldr     q0, [x0], #16
    ldr     q1, [x1], #16
    fmla    v16.4s, v0.4s, v1.4s
    sub     x2, x2, #4
    cmp     x2, #4
    b.hs    .Ldot_loop4

.Ldot_hsum:
    faddp   v16.4s, v16.4s, v16.4s
    faddp   s0, v16.2s

    cbz     x2, .Ldot_ret

.Ldot_scalar:
    ldr     s1, [x0], #4
    ldr     s2, [x1], #4
    fmadd   s0, s1, s2, s0
    subs    x2, x2, #1
    b.ne    .Ldot_scalar

.Ldot_ret:
    ret

.Ldot_zero:
    fmov    s0, wzr
    ret


// =========================================================================
// 3. bool mf_asm_is_ascii(const uint8_t *ptr, size_t len)
//    128-byte/iter ldp x4 + balanced OR-tree + single umaxv/branch per 128B,
//    plus 32-byte, 16-byte, and 1-byte tails. Returns true (1) if len==0 or ptr==NULL.
// =========================================================================
.globl _mf_asm_is_ascii
.align 4
_mf_asm_is_ascii:
    cbz     x1, .Lascii_true
    cbz     x0, .Lascii_true

    cmp     x1, #128
    b.lo    .Lascii_vec32

.Lascii_loop128:
    ldp     q0, q1, [x0]
    ldp     q2, q3, [x0, #32]
    ldp     q4, q5, [x0, #64]
    ldp     q6, q7, [x0, #96]
    add     x0, x0, #128
    orr     v0.16b, v0.16b, v1.16b
    orr     v2.16b, v2.16b, v3.16b
    orr     v4.16b, v4.16b, v5.16b
    orr     v6.16b, v6.16b, v7.16b
    orr     v0.16b, v0.16b, v2.16b
    orr     v4.16b, v4.16b, v6.16b
    orr     v0.16b, v0.16b, v4.16b
    umaxv   b0, v0.16b
    fmov    w9, s0
    tbnz    w9, #7, .Lascii_false
    sub     x1, x1, #128
    cmp     x1, #128
    b.hs    .Lascii_loop128

.Lascii_vec32:
    cmp     x1, #32
    b.lo    .Lascii_vec16

.Lascii_loop32:
    ldp     q0, q1, [x0], #32
    orr     v0.16b, v0.16b, v1.16b
    umaxv   b0, v0.16b
    fmov    w9, s0
    tbnz    w9, #7, .Lascii_false
    sub     x1, x1, #32
    cmp     x1, #32
    b.hs    .Lascii_loop32

.Lascii_vec16:
    cmp     x1, #16
    b.lo    .Lascii_scalar

    ldr     q0, [x0], #16
    umaxv   b0, v0.16b
    fmov    w9, s0
    tbnz    w9, #7, .Lascii_false
    sub     x1, x1, #16

.Lascii_scalar:
    cbz     x1, .Lascii_true

.Lascii_loop1:
    ldrb    w9, [x0], #1
    tbnz    w9, #7, .Lascii_false
    subs    x1, x1, #1
    b.ne    .Lascii_loop1

.Lascii_true:
    mov     w0, #1
    ret

.Lascii_false:
    mov     w0, #0
    ret


// =========================================================================
// 4. size_t mf_asm_cull_rects_aabb(const float *xs, const float *ys,
//                                  const float *ws, const float *hs,
//                                  size_t count, float cx, float cy,
//                                  float cw, float ch, uint8_t *out_vis)
//    8-wide unrolled (2x 4-wide NEON pipelines + uadalp u64 counter with
//    zero NEON->GPR crossings in loop + uzp1/xtn 8-byte store) + 4-wide +
//    scalar tail. Returns visible rect count.
// =========================================================================
.globl _mf_asm_cull_rects_aabb
.align 4
_mf_asm_cull_rects_aabb:
    cbz     x4, .Lcull_ret_zero
    cbz     x0, .Lcull_empty
    cbz     x1, .Lcull_empty
    cbz     x2, .Lcull_empty
    cbz     x3, .Lcull_empty

    // Validate clip rect is finite and cw > 0, ch > 0
    movz    w9, #0xffff
    movk    w9, #0x7f7f, lsl #16
    fmov    s16, w9                 // s16 = FLT_MAX
    fabs    s17, s0
    fcmp    s17, s16
    b.hi    .Lcull_empty
    fabs    s17, s1
    fcmp    s17, s16
    b.hi    .Lcull_empty
    fabs    s17, s2
    fcmp    s17, s16
    b.hi    .Lcull_empty
    fabs    s17, s3
    fcmp    s17, s16
    b.hi    .Lcull_empty
    fcmp    s2, #0.0
    b.le    .Lcull_empty
    fcmp    s3, #0.0
    b.le    .Lcull_empty

    // Broadcast clip bounds: v16=cx0, v17=cy0, v18=cx1, v19=cy1
    fadd    s4, s0, s2              // cx1 = cx + cw
    fadd    s5, s1, s3              // cy1 = cy + ch
    dup     v16.4s, v0.s[0]
    dup     v17.4s, v1.s[0]
    dup     v18.4s, v4.s[0]
    dup     v19.4s, v5.s[0]
    movi    v20.2d, #0              // u64x2 visible count accumulator
    movi    v21.4s, #1              // mask to 0/1 per lane

    cmp     x4, #8
    b.lo    .Lcull_vec4

.Lcull_loop8:
    ldp     q0, q1, [x0], #32       // vx0, vx1
    ldp     q2, q3, [x1], #32       // vy0, vy1
    ldp     q4, q5, [x2], #32       // vw0, vw1
    ldp     q6, q7, [x3], #32       // vh0, vh1
    fadd    v22.4s, v0.4s, v4.4s    // vx2_0 = vx0 + vw0
    fadd    v23.4s, v1.4s, v5.4s    // vx2_1 = vx1 + vw1
    fadd    v24.4s, v2.4s, v6.4s    // vy2_0 = vy0 + vh0
    fadd    v25.4s, v3.4s, v7.4s    // vy2_1 = vy1 + vh1
    fcmgt   v26.4s, v4.4s, #0.0     // vw0 > 0
    fcmgt   v27.4s, v5.4s, #0.0     // vw1 > 0
    fcmgt   v28.4s, v6.4s, #0.0     // vh0 > 0
    fcmgt   v29.4s, v7.4s, #0.0     // vh1 > 0
    and     v26.16b, v26.16b, v28.16b
    and     v27.16b, v27.16b, v29.16b
    fcmgt   v28.4s, v22.4s, v16.4s  // vx2_0 > cx0
    fcmgt   v29.4s, v23.4s, v16.4s  // vx2_1 > cx0
    fcmgt   v30.4s, v18.4s, v0.4s   // cx1 > vx0
    fcmgt   v31.4s, v18.4s, v1.4s   // cx1 > vx1
    and     v26.16b, v26.16b, v28.16b
    and     v27.16b, v27.16b, v29.16b
    and     v26.16b, v26.16b, v30.16b
    and     v27.16b, v27.16b, v31.16b
    fcmgt   v28.4s, v24.4s, v17.4s  // vy2_0 > cy0
    fcmgt   v29.4s, v25.4s, v17.4s  // vy2_1 > cy0
    fcmgt   v30.4s, v19.4s, v2.4s   // cy1 > vy0
    fcmgt   v31.4s, v19.4s, v3.4s   // cy1 > vy1
    and     v26.16b, v26.16b, v28.16b
    and     v27.16b, v27.16b, v29.16b
    and     v26.16b, v26.16b, v30.16b
    and     v27.16b, v27.16b, v31.16b
    and     v26.16b, v26.16b, v21.16b // 0/1 lanes 0..3
    and     v27.16b, v27.16b, v21.16b // 0/1 lanes 4..7
    add     v28.4s, v26.4s, v27.4s
    uadalp  v20.2d, v28.4s          // accumulate u64 count with zero GPR stall
    cbz     x5, 1f
    uzp1    v26.8h, v26.8h, v27.8h  // pack 8x u32 (0/1) -> 8x u16
    xtn     v26.8b, v26.8h          // pack 8x u16 -> 8x u8 in d26
    str     d26, [x5], #8           // store 8 visibility bytes
1:
    sub     x4, x4, #8
    cmp     x4, #8
    b.hs    .Lcull_loop8

.Lcull_vec4:
    cmp     x4, #4
    b.lo    .Lcull_reduce_vec

    ldr     q0, [x0], #16           // vx
    ldr     q1, [x1], #16           // vy
    ldr     q2, [x2], #16           // vw
    ldr     q3, [x3], #16           // vh
    fadd    v4.4s, v0.4s, v2.4s     // vx2
    fadd    v5.4s, v1.4s, v3.4s     // vy2
    fcmgt   v6.4s, v2.4s, #0.0      // vw > 0
    fcmgt   v7.4s, v3.4s, #0.0      // vh > 0
    and     v6.16b, v6.16b, v7.16b
    fcmgt   v7.4s, v4.4s, v16.4s    // vx2 > cx0
    and     v6.16b, v6.16b, v7.16b
    fcmgt   v7.4s, v18.4s, v0.4s    // cx1 > vx
    and     v6.16b, v6.16b, v7.16b
    fcmgt   v7.4s, v5.4s, v17.4s    // vy2 > cy0
    and     v6.16b, v6.16b, v7.16b
    fcmgt   v7.4s, v19.4s, v1.4s    // cy1 > vy
    and     v6.16b, v6.16b, v7.16b
    and     v6.16b, v6.16b, v21.16b
    uadalp  v20.2d, v6.4s
    cbz     x5, 2f
    xtn     v6.4h, v6.4s
    xtn     v6.8b, v6.8h
    str     s6, [x5], #4
2:
    sub     x4, x4, #4

.Lcull_reduce_vec:
    addp    d20, v20.2d
    fmov    x6, d20                 // x6 = visible_total from NEON loops

    cbz     x4, .Lcull_done

.Lcull_scalar_loop:
    ldr     s0, [x0], #4            // rx
    ldr     s1, [x1], #4            // ry
    ldr     s2, [x2], #4            // rw
    ldr     s3, [x3], #4            // rh
    mov     w10, #0
    fcmp    s2, #0.0
    b.le    .Lcull_scalar_store
    fcmp    s3, #0.0
    b.le    .Lcull_scalar_store
    fadd    s4, s0, s2              // rx + rw
    fcmp    s4, s16                 // (rx + rw) > cx0
    b.le    .Lcull_scalar_store
    fcmp    s18, s0                 // cx1 > rx
    b.le    .Lcull_scalar_store
    fadd    s5, s1, s3              // ry + rh
    fcmp    s5, s17                 // (ry + rh) > cy0
    b.le    .Lcull_scalar_store
    fcmp    s19, s1                 // cy1 > ry
    b.le    .Lcull_scalar_store
    mov     w10, #1
    add     x6, x6, #1

.Lcull_scalar_store:
    cbz     x5, 3f
    strb    w10, [x5], #1
3:
    subs    x4, x4, #1
    b.ne    .Lcull_scalar_loop

.Lcull_done:
    mov     x0, x6
    ret

.Lcull_empty:
    cbz     x5, .Lcull_ret_zero
    movi    v0.16b, #0
    cmp     x4, #16
    b.lo    .Lcull_zero_byte
.Lcull_zero16:
    str     q0, [x5], #16
    sub     x4, x4, #16
    cmp     x4, #16
    b.hs    .Lcull_zero16
    cbz     x4, .Lcull_ret_zero
.Lcull_zero_byte:
    strb    wzr, [x5], #1
    subs    x4, x4, #1
    b.ne    .Lcull_zero_byte

.Lcull_ret_zero:
    mov     x0, #0
    ret


// =========================================================================
// 5. void mf_asm_spring_step4_crit(float *x4, float *v4,
//                                  const float *target4,
//                                  float omega, float dt, float exp_neg_wdt)
//    Branchless 4-wide NEON critically-damped analytical spring step:
//      dx = x - t
//      c2 = v + omega * dx
//      x' = t + (dx + c2 * dt) * exp_neg_wdt
//      v' = (v - c2 * omega * dt) * exp_neg_wdt
// =========================================================================
.globl _mf_asm_spring_step4_crit
.align 4
_mf_asm_spring_step4_crit:
    cbz     x0, .Lspring_ret
    cbz     x1, .Lspring_ret
    cbz     x2, .Lspring_ret

    ldr     q3, [x0]                // v3 = x
    ldr     q4, [x1]                // v4 = v
    ldr     q5, [x2]                // v5 = t
    fsub    v6.4s, v3.4s, v5.4s     // v6 = dx = x - t
    fmul    s7, s0, s1              // s7 = wdt = omega * dt
    mov     v16.16b, v4.16b         // v16 = v
    fmla    v16.4s, v6.4s, v0.s[0]  // v16 = c2 = v + omega * dx
    fmla    v6.4s, v16.4s, v1.s[0]  // v6 = dx + c2 * dt
    fmla    v5.4s, v6.4s, v2.s[0]   // v5 = x' = t + (dx + c2 * dt) * e
    fmls    v4.4s, v16.4s, v7.s[0]  // v4 = v - c2 * (omega * dt)
    fmul    v4.4s, v4.4s, v2.s[0]   // v4 = v' = (v - c2 * wdt) * e
    str     q5, [x0]
    str     q4, [x1]

.Lspring_ret:
    ret


// =========================================================================
// 6. void mf_asm_lerp_f32(const float *a, const float *b, float *out,
//                         size_t count, float t)
//    16-float/iter ldp/fsub/fmla/stp (in-place safe for out==a / out==b).
//    Non-finite t is sanitized to 0.0f matching mf_simd_lerp_batch.
// =========================================================================
.globl _mf_asm_lerp_f32
.align 4
_mf_asm_lerp_f32:
    cbz     x0, .Llerp_ret
    cbz     x1, .Llerp_ret
    cbz     x2, .Llerp_ret
    cbz     x3, .Llerp_ret

    // Sanitize non-finite t -> 0.0f
    movz    w9, #0xffff
    movk    w9, #0x7f7f, lsl #16
    fmov    s16, w9
    fabs    s17, s0
    fcmp    s17, s16
    fmov    s18, wzr
    fcsel   s0, s18, s0, hi
    dup     v16.4s, v0.s[0]

    cmp     x3, #16
    b.lo    .Llerp_vec4

.Llerp_loop16:
    ldp     q0, q1, [x0], #32
    ldp     q2, q3, [x0], #32
    ldp     q4, q5, [x1], #32
    ldp     q6, q7, [x1], #32
    fsub    v4.4s, v4.4s, v0.4s
    fsub    v5.4s, v5.4s, v1.4s
    fsub    v6.4s, v6.4s, v2.4s
    fsub    v7.4s, v7.4s, v3.4s
    fmla    v0.4s, v4.4s, v16.4s
    fmla    v1.4s, v5.4s, v16.4s
    fmla    v2.4s, v6.4s, v16.4s
    fmla    v3.4s, v7.4s, v16.4s
    stp     q0, q1, [x2], #32
    stp     q2, q3, [x2], #32
    sub     x3, x3, #16
    cmp     x3, #16
    b.hs    .Llerp_loop16

.Llerp_vec4:
    cmp     x3, #4
    b.lo    .Llerp_scalar

.Llerp_loop4:
    ldr     q0, [x0], #16
    ldr     q4, [x1], #16
    fsub    v4.4s, v4.4s, v0.4s
    fmla    v0.4s, v4.4s, v16.4s
    str     q0, [x2], #16
    sub     x3, x3, #4
    cmp     x3, #4
    b.hs    .Llerp_loop4

.Llerp_scalar:
    cbz     x3, .Llerp_ret

.Llerp_scalar_loop:
    ldr     s1, [x0], #4
    ldr     s2, [x1], #4
    fsub    s2, s2, s1
    fmadd   s1, s2, s16, s1
    str     s1, [x2], #4
    subs    x3, x3, #1
    b.ne    .Llerp_scalar_loop

.Llerp_ret:
    ret


// =========================================================================
// 7. void mf_asm_premultiply_rgba_f32(float *rgba, size_t count)
//    4-color/iter (64B/iter) NEON RGBA premultiply: sanitizes NaN/Inf -> 0,
//    clamps [0, 1], multiplies RGB by alpha, preserves exact alpha lane.
// =========================================================================
.globl _mf_asm_premultiply_rgba_f32
.align 4
_mf_asm_premultiply_rgba_f32:
    cbz     x0, .Lpremul_ret
    cbz     x1, .Lpremul_ret

    movz    w9, #0xffff
    movk    w9, #0x7f7f, lsl #16
    dup     v24.4s, w9              // FLT_MAX
    movi    v25.4s, #0              // 0.0f
    fmov    v26.4s, #1.0            // 1.0f

    cmp     x1, #4
    b.lo    .Lpremul_tail

.Lpremul_loop4:
    ldp     q0, q1, [x0]
    ldp     q2, q3, [x0, #32]
    facge   v4.4s, v24.4s, v0.4s
    facge   v5.4s, v24.4s, v1.4s
    facge   v6.4s, v24.4s, v2.4s
    facge   v7.4s, v24.4s, v3.4s
    and     v0.16b, v0.16b, v4.16b
    and     v1.16b, v1.16b, v5.16b
    and     v2.16b, v2.16b, v6.16b
    and     v3.16b, v3.16b, v7.16b
    fmaxnm  v0.4s, v0.4s, v25.4s
    fmaxnm  v1.4s, v1.4s, v25.4s
    fmaxnm  v2.4s, v2.4s, v25.4s
    fmaxnm  v3.4s, v3.4s, v25.4s
    fminnm  v0.4s, v0.4s, v26.4s
    fminnm  v1.4s, v1.4s, v26.4s
    fminnm  v2.4s, v2.4s, v26.4s
    fminnm  v3.4s, v3.4s, v26.4s
    dup     v4.4s, v0.s[3]
    dup     v5.4s, v1.s[3]
    dup     v6.4s, v2.s[3]
    dup     v7.4s, v3.s[3]
    fmul    v16.4s, v0.4s, v4.4s
    fmul    v17.4s, v1.4s, v5.4s
    fmul    v18.4s, v2.4s, v6.4s
    fmul    v19.4s, v3.4s, v7.4s
    ins     v16.s[3], v0.s[3]
    ins     v17.s[3], v1.s[3]
    ins     v18.s[3], v2.s[3]
    ins     v19.s[3], v3.s[3]
    stp     q16, q17, [x0]
    stp     q18, q19, [x0, #32]
    add     x0, x0, #64
    sub     x1, x1, #4
    cmp     x1, #4
    b.hs    .Lpremul_loop4

.Lpremul_tail:
    cbz     x1, .Lpremul_ret

.Lpremul_loop1:
    ldr     q0, [x0]
    facge   v4.4s, v24.4s, v0.4s
    and     v0.16b, v0.16b, v4.16b
    fmaxnm  v0.4s, v0.4s, v25.4s
    fminnm  v0.4s, v0.4s, v26.4s
    dup     v4.4s, v0.s[3]
    fmul    v16.4s, v0.4s, v4.4s
    ins     v16.s[3], v0.s[3]
    str     q16, [x0], #16
    subs    x1, x1, #1
    b.ne    .Lpremul_loop1

.Lpremul_ret:
    ret


// =========================================================================
// 8. void mf_asm_alpha_blend_rgba_f32(const float *src, float *dst,
//                                     size_t count, bool premultiply_src)
//    4-color/iter NEON Porter-Duff SrcOver: out = src_eff + dst * (1 - sa),
//    with finite/unit clamping matching mf_simd_alpha_blend_batch (in-place safe).
// =========================================================================
.globl _mf_asm_alpha_blend_rgba_f32
.align 4
_mf_asm_alpha_blend_rgba_f32:
    cbz     x0, .Lblend_ret
    cbz     x1, .Lblend_ret
    cbz     x2, .Lblend_ret

    movz    w9, #0xffff
    movk    w9, #0x7f7f, lsl #16
    dup     v24.4s, w9              // FLT_MAX
    movi    v25.4s, #0              // 0.0f
    fmov    v26.4s, #1.0            // 1.0f

    tst     w3, #0xff
    b.eq    .Lblend_nopremul

    // --- Path A: premultiply_src == true ---
    cmp     x2, #4
    b.lo    .Lblend_pm_tail

.Lblend_pm_loop4:
    ldp     q0, q1, [x0]
    ldp     q2, q3, [x0, #32]
    add     x0, x0, #64
    ldp     q4, q5, [x1]
    ldp     q6, q7, [x1, #32]

    // Sanitize + clamp src (v0..v3) and dst (v4..v7) to [0, 1]
    facge   v16.4s, v24.4s, v0.4s
    facge   v17.4s, v24.4s, v1.4s
    facge   v18.4s, v24.4s, v2.4s
    facge   v19.4s, v24.4s, v3.4s
    facge   v20.4s, v24.4s, v4.4s
    facge   v21.4s, v24.4s, v5.4s
    facge   v22.4s, v24.4s, v6.4s
    facge   v23.4s, v24.4s, v7.4s
    and     v0.16b, v0.16b, v16.16b
    and     v1.16b, v1.16b, v17.16b
    and     v2.16b, v2.16b, v18.16b
    and     v3.16b, v3.16b, v19.16b
    and     v4.16b, v4.16b, v20.16b
    and     v5.16b, v5.16b, v21.16b
    and     v6.16b, v6.16b, v22.16b
    and     v7.16b, v7.16b, v23.16b
    fmaxnm  v0.4s, v0.4s, v25.4s
    fmaxnm  v1.4s, v1.4s, v25.4s
    fmaxnm  v2.4s, v2.4s, v25.4s
    fmaxnm  v3.4s, v3.4s, v25.4s
    fmaxnm  v4.4s, v4.4s, v25.4s
    fmaxnm  v5.4s, v5.4s, v25.4s
    fmaxnm  v6.4s, v6.4s, v25.4s
    fmaxnm  v7.4s, v7.4s, v25.4s
    fminnm  v0.4s, v0.4s, v26.4s
    fminnm  v1.4s, v1.4s, v26.4s
    fminnm  v2.4s, v2.4s, v26.4s
    fminnm  v3.4s, v3.4s, v26.4s
    fminnm  v4.4s, v4.4s, v26.4s
    fminnm  v5.4s, v5.4s, v26.4s
    fminnm  v6.4s, v6.4s, v26.4s
    fminnm  v7.4s, v7.4s, v26.4s

    // Premultiply src and compute (1 - sa)
    dup     v16.4s, v0.s[3]
    dup     v17.4s, v1.s[3]
    dup     v18.4s, v2.s[3]
    dup     v19.4s, v3.s[3]
    fmul    v20.4s, v0.4s, v16.4s
    fmul    v21.4s, v1.4s, v17.4s
    fmul    v22.4s, v2.4s, v18.4s
    fmul    v23.4s, v3.4s, v19.4s
    ins     v20.s[3], v0.s[3]
    ins     v21.s[3], v1.s[3]
    ins     v22.s[3], v2.s[3]
    ins     v23.s[3], v3.s[3]
    fsub    v16.4s, v26.4s, v16.4s
    fsub    v17.4s, v26.4s, v17.4s
    fsub    v18.4s, v26.4s, v18.4s
    fsub    v19.4s, v26.4s, v19.4s

    // SrcOver: s_eff + dst * (1 - sa), clamp [0, 1]
    fmla    v20.4s, v4.4s, v16.4s
    fmla    v21.4s, v5.4s, v17.4s
    fmla    v22.4s, v6.4s, v18.4s
    fmla    v23.4s, v7.4s, v19.4s
    fminnm  v20.4s, v20.4s, v26.4s
    fminnm  v21.4s, v21.4s, v26.4s
    fminnm  v22.4s, v22.4s, v26.4s
    fminnm  v23.4s, v23.4s, v26.4s

    stp     q20, q21, [x1]
    stp     q22, q23, [x1, #32]
    add     x1, x1, #64
    sub     x2, x2, #4
    cmp     x2, #4
    b.hs    .Lblend_pm_loop4

.Lblend_pm_tail:
    cbz     x2, .Lblend_ret

.Lblend_pm_loop1:
    ldr     q0, [x0], #16
    ldr     q4, [x1]
    facge   v16.4s, v24.4s, v0.4s
    facge   v20.4s, v24.4s, v4.4s
    and     v0.16b, v0.16b, v16.16b
    and     v4.16b, v4.16b, v20.16b
    fmaxnm  v0.4s, v0.4s, v25.4s
    fmaxnm  v4.4s, v4.4s, v25.4s
    fminnm  v0.4s, v0.4s, v26.4s
    fminnm  v4.4s, v4.4s, v26.4s
    dup     v16.4s, v0.s[3]
    fmul    v20.4s, v0.4s, v16.4s
    ins     v20.s[3], v0.s[3]
    fsub    v16.4s, v26.4s, v16.4s
    fmla    v20.4s, v4.4s, v16.4s
    fminnm  v20.4s, v20.4s, v26.4s
    str     q20, [x1], #16
    subs    x2, x2, #1
    b.ne    .Lblend_pm_loop1
    ret

    // --- Path B: premultiply_src == false ---
.Lblend_nopremul:
    cmp     x2, #4
    b.lo    .Lblend_np_tail

.Lblend_np_loop4:
    ldp     q0, q1, [x0]
    ldp     q2, q3, [x0, #32]
    add     x0, x0, #64
    ldp     q4, q5, [x1]
    ldp     q6, q7, [x1, #32]

    facge   v16.4s, v24.4s, v0.4s
    facge   v17.4s, v24.4s, v1.4s
    facge   v18.4s, v24.4s, v2.4s
    facge   v19.4s, v24.4s, v3.4s
    facge   v20.4s, v24.4s, v4.4s
    facge   v21.4s, v24.4s, v5.4s
    facge   v22.4s, v24.4s, v6.4s
    facge   v23.4s, v24.4s, v7.4s
    and     v0.16b, v0.16b, v16.16b
    and     v1.16b, v1.16b, v17.16b
    and     v2.16b, v2.16b, v18.16b
    and     v3.16b, v3.16b, v19.16b
    and     v4.16b, v4.16b, v20.16b
    and     v5.16b, v5.16b, v21.16b
    and     v6.16b, v6.16b, v22.16b
    and     v7.16b, v7.16b, v23.16b
    fmaxnm  v0.4s, v0.4s, v25.4s
    fmaxnm  v1.4s, v1.4s, v25.4s
    fmaxnm  v2.4s, v2.4s, v25.4s
    fmaxnm  v3.4s, v3.4s, v25.4s
    fmaxnm  v4.4s, v4.4s, v25.4s
    fmaxnm  v5.4s, v5.4s, v25.4s
    fmaxnm  v6.4s, v6.4s, v25.4s
    fmaxnm  v7.4s, v7.4s, v25.4s
    fminnm  v0.4s, v0.4s, v26.4s
    fminnm  v1.4s, v1.4s, v26.4s
    fminnm  v2.4s, v2.4s, v26.4s
    fminnm  v3.4s, v3.4s, v26.4s
    fminnm  v4.4s, v4.4s, v26.4s
    fminnm  v5.4s, v5.4s, v26.4s
    fminnm  v6.4s, v6.4s, v26.4s
    fminnm  v7.4s, v7.4s, v26.4s

    dup     v16.4s, v0.s[3]
    dup     v17.4s, v1.s[3]
    dup     v18.4s, v2.s[3]
    dup     v19.4s, v3.s[3]
    fsub    v16.4s, v26.4s, v16.4s
    fsub    v17.4s, v26.4s, v17.4s
    fsub    v18.4s, v26.4s, v18.4s
    fsub    v19.4s, v26.4s, v19.4s

    fmla    v0.4s, v4.4s, v16.4s
    fmla    v1.4s, v5.4s, v17.4s
    fmla    v2.4s, v6.4s, v18.4s
    fmla    v3.4s, v7.4s, v19.4s
    fminnm  v0.4s, v0.4s, v26.4s
    fminnm  v1.4s, v1.4s, v26.4s
    fminnm  v2.4s, v2.4s, v26.4s
    fminnm  v3.4s, v3.4s, v26.4s

    stp     q0, q1, [x1]
    stp     q2, q3, [x1, #32]
    add     x1, x1, #64
    sub     x2, x2, #4
    cmp     x2, #4
    b.hs    .Lblend_np_loop4

.Lblend_np_tail:
    cbz     x2, .Lblend_ret

.Lblend_np_loop1:
    ldr     q0, [x0], #16
    ldr     q4, [x1]
    facge   v16.4s, v24.4s, v0.4s
    facge   v20.4s, v24.4s, v4.4s
    and     v0.16b, v0.16b, v16.16b
    and     v4.16b, v4.16b, v20.16b
    fmaxnm  v0.4s, v0.4s, v25.4s
    fmaxnm  v4.4s, v4.4s, v25.4s
    fminnm  v0.4s, v0.4s, v26.4s
    fminnm  v4.4s, v4.4s, v26.4s
    dup     v16.4s, v0.s[3]
    fsub    v16.4s, v26.4s, v16.4s
    fmla    v0.4s, v4.4s, v16.4s
    fminnm  v0.4s, v0.4s, v26.4s
    str     q0, [x1], #16
    subs    x2, x2, #1
    b.ne    .Lblend_np_loop1

.Lblend_ret:
    ret


// =========================================================================
// 9. void mf_asm_mat4_mul(const float a[16], const float b[16], float out[16])
//    Pure-register NEON 4x4 column-major matrix multiply.
//    100% alias-safe (out == a, out == b, or out == a == b).
// =========================================================================
.globl _mf_asm_mat4_mul
.align 4
_mf_asm_mat4_mul:
    cbz     x0, .Lmat4_ret
    cbz     x1, .Lmat4_ret
    cbz     x2, .Lmat4_ret

    ldp     q0, q1, [x0]            // a col0, col1
    ldp     q2, q3, [x0, #32]       // a col2, col3
    ldp     q4, q5, [x1]            // b col0, col1
    ldp     q6, q7, [x1, #32]       // b col2, col3

    fmul    v16.4s, v0.4s, v4.s[0]
    fmul    v17.4s, v0.4s, v5.s[0]
    fmul    v18.4s, v0.4s, v6.s[0]
    fmul    v19.4s, v0.4s, v7.s[0]

    fmla    v16.4s, v1.4s, v4.s[1]
    fmla    v17.4s, v1.4s, v5.s[1]
    fmla    v18.4s, v1.4s, v6.s[1]
    fmla    v19.4s, v1.4s, v7.s[1]

    fmla    v16.4s, v2.4s, v4.s[2]
    fmla    v17.4s, v2.4s, v5.s[2]
    fmla    v18.4s, v2.4s, v6.s[2]
    fmla    v19.4s, v2.4s, v7.s[2]

    fmla    v16.4s, v3.4s, v4.s[3]
    fmla    v17.4s, v3.4s, v5.s[3]
    fmla    v18.4s, v3.4s, v6.s[3]
    fmla    v19.4s, v3.4s, v7.s[3]

    stp     q16, q17, [x2]
    stp     q18, q19, [x2, #32]

.Lmat4_ret:
    ret


// =========================================================================
// 10. void mf_asm_mat4_mul_vec4_batch(const float mat[16], const float *in4,
//                                     float *out4, size_t count)
//     4-vec4/iter NEON column-major mat4 * vec4 batch transform.
//     100% alias-safe (out4 == in4 or out4 == mat).
// =========================================================================
.globl _mf_asm_mat4_mul_vec4_batch
.align 4
_mf_asm_mat4_mul_vec4_batch:
    cbz     x0, .Lm4v_ret
    cbz     x1, .Lm4v_ret
    cbz     x2, .Lm4v_ret
    cbz     x3, .Lm4v_ret

    ldp     q0, q1, [x0]            // mat col0, col1
    ldp     q2, q3, [x0, #32]       // mat col2, col3

    cmp     x3, #4
    b.lo    .Lm4v_tail

.Lm4v_loop4:
    ldp     q4, q5, [x1], #32
    ldp     q6, q7, [x1], #32
    fmul    v16.4s, v0.4s, v4.s[0]
    fmul    v17.4s, v0.4s, v5.s[0]
    fmul    v18.4s, v0.4s, v6.s[0]
    fmul    v19.4s, v0.4s, v7.s[0]
    fmla    v16.4s, v1.4s, v4.s[1]
    fmla    v17.4s, v1.4s, v5.s[1]
    fmla    v18.4s, v1.4s, v6.s[1]
    fmla    v19.4s, v1.4s, v7.s[1]
    fmla    v16.4s, v2.4s, v4.s[2]
    fmla    v17.4s, v2.4s, v5.s[2]
    fmla    v18.4s, v2.4s, v6.s[2]
    fmla    v19.4s, v2.4s, v7.s[2]
    fmla    v16.4s, v3.4s, v4.s[3]
    fmla    v17.4s, v3.4s, v5.s[3]
    fmla    v18.4s, v3.4s, v6.s[3]
    fmla    v19.4s, v3.4s, v7.s[3]
    stp     q16, q17, [x2], #32
    stp     q18, q19, [x2], #32
    sub     x3, x3, #4
    cmp     x3, #4
    b.hs    .Lm4v_loop4

.Lm4v_tail:
    cbz     x3, .Lm4v_ret

.Lm4v_loop1:
    ldr     q4, [x1], #16
    fmul    v16.4s, v0.4s, v4.s[0]
    fmla    v16.4s, v1.4s, v4.s[1]
    fmla    v16.4s, v2.4s, v4.s[2]
    fmla    v16.4s, v3.4s, v4.s[3]
    str     q16, [x2], #16
    subs    x3, x3, #1
    b.ne    .Lm4v_loop1

.Lm4v_ret:
    ret


// =========================================================================
// 11. void mf_asm_audio_mix_add_f32(float *dst, const float *src,
//                                   size_t count, float gain)
//     16-float/iter fmla v.4s, v_src.4s, v0.s[0] audio bus accumulation
//     (in-place safe for dst == src).
// =========================================================================
.globl _mf_asm_audio_mix_add_f32
.align 4
_mf_asm_audio_mix_add_f32:
    cbz     x0, .Lamix_ret
    cbz     x1, .Lamix_ret
    cbz     x2, .Lamix_ret

    cmp     x2, #16
    b.lo    .Lamix_vec4

.Lamix_loop16:
    ldp     q1, q2, [x0]
    ldp     q3, q4, [x0, #32]
    ldp     q16, q17, [x1], #32
    ldp     q18, q19, [x1], #32
    fmla    v1.4s, v16.4s, v0.s[0]
    fmla    v2.4s, v17.4s, v0.s[0]
    fmla    v3.4s, v18.4s, v0.s[0]
    fmla    v4.4s, v19.4s, v0.s[0]
    stp     q1, q2, [x0]
    stp     q3, q4, [x0, #32]
    add     x0, x0, #64
    sub     x2, x2, #16
    cmp     x2, #16
    b.hs    .Lamix_loop16

.Lamix_vec4:
    cmp     x2, #4
    b.lo    .Lamix_scalar

.Lamix_loop4:
    ldr     q1, [x0]
    ldr     q16, [x1], #16
    fmla    v1.4s, v16.4s, v0.s[0]
    str     q1, [x0], #16
    sub     x2, x2, #4
    cmp     x2, #4
    b.hs    .Lamix_loop4

.Lamix_scalar:
    cbz     x2, .Lamix_ret

.Lamix_scalar_loop:
    ldr     s1, [x0]
    ldr     s2, [x1], #4
    fmadd   s1, s2, s0, s1
    str     s1, [x0], #4
    subs    x2, x2, #1
    b.ne    .Lamix_scalar_loop

.Lamix_ret:
    ret


// =========================================================================
// 12. void mf_asm_audio_peak_rms_f32(const float *l, const float *r,
//                                    size_t count,
//                                    float *out_peak_l, float *out_peak_r,
//                                    float *out_sumsq_l, float *out_sumsq_r)
//     Single-pass 16-float/iter stereo peak (fabs+fmaxnm) + sum-of-squares
//     (fmla) metering. Safely handles NULL l/r and nullable output pointers.
// =========================================================================
.globl _mf_asm_audio_peak_rms_f32
.align 4
_mf_asm_audio_peak_rms_f32:
    fmov    s0, wzr                 // peak_l
    fmov    s1, wzr                 // peak_r
    fmov    s2, wzr                 // sumsq_l
    fmov    s3, wzr                 // sumsq_r

    cbz     x2, .Lmeter_store
    cbz     x0, .Lmeter_check_r_only
    cbz     x1, .Lmeter_l_only

    // --- Stereo path (l != NULL && r != NULL) ---
    movi    v16.4s, #0              // peak_l0
    movi    v17.4s, #0              // peak_l1
    movi    v18.4s, #0              // sumsq_l0
    movi    v19.4s, #0              // sumsq_l1
    movi    v20.4s, #0              // peak_r0
    movi    v21.4s, #0              // peak_r1
    movi    v22.4s, #0              // sumsq_r0
    movi    v23.4s, #0              // sumsq_r1

    cmp     x2, #16
    b.lo    .Lmeter_stereo_vec4

.Lmeter_stereo16:
    ldp     q0, q1, [x0], #32       // L0, L1
    ldp     q4, q5, [x1], #32       // R0, R1
    fabs    v24.4s, v0.4s
    fabs    v25.4s, v1.4s
    fabs    v26.4s, v4.4s
    fabs    v27.4s, v5.4s
    fmla    v18.4s, v0.4s, v0.4s
    fmla    v19.4s, v1.4s, v1.4s
    fmla    v22.4s, v4.4s, v4.4s
    fmla    v23.4s, v5.4s, v5.4s
    fmaxnm  v16.4s, v16.4s, v24.4s
    fmaxnm  v17.4s, v17.4s, v25.4s
    fmaxnm  v20.4s, v20.4s, v26.4s
    fmaxnm  v21.4s, v21.4s, v27.4s

    ldp     q2, q3, [x0], #32       // L2, L3
    ldp     q6, q7, [x1], #32       // R2, R3
    fabs    v28.4s, v2.4s
    fabs    v29.4s, v3.4s
    fabs    v30.4s, v6.4s
    fabs    v31.4s, v7.4s
    fmla    v18.4s, v2.4s, v2.4s
    fmla    v19.4s, v3.4s, v3.4s
    fmla    v22.4s, v6.4s, v6.4s
    fmla    v23.4s, v7.4s, v7.4s
    fmaxnm  v16.4s, v16.4s, v28.4s
    fmaxnm  v17.4s, v17.4s, v29.4s
    fmaxnm  v20.4s, v20.4s, v30.4s
    fmaxnm  v21.4s, v21.4s, v31.4s

    sub     x2, x2, #16
    cmp     x2, #16
    b.hs    .Lmeter_stereo16

    fmaxnm  v16.4s, v16.4s, v17.4s
    fadd    v18.4s, v18.4s, v19.4s
    fmaxnm  v20.4s, v20.4s, v21.4s
    fadd    v22.4s, v22.4s, v23.4s

.Lmeter_stereo_vec4:
    cmp     x2, #4
    b.lo    .Lmeter_stereo_reduce

.Lmeter_stereo4:
    ldr     q0, [x0], #16
    ldr     q4, [x1], #16
    fabs    v24.4s, v0.4s
    fabs    v26.4s, v4.4s
    fmla    v18.4s, v0.4s, v0.4s
    fmla    v22.4s, v4.4s, v4.4s
    fmaxnm  v16.4s, v16.4s, v24.4s
    fmaxnm  v20.4s, v20.4s, v26.4s
    sub     x2, x2, #4
    cmp     x2, #4
    b.hs    .Lmeter_stereo4

.Lmeter_stereo_reduce:
    fmaxnmv s0, v16.4s              // peak_l
    fmaxnmv s1, v20.4s              // peak_r
    faddp   v18.4s, v18.4s, v18.4s
    faddp   s2, v18.2s              // sumsq_l
    faddp   v22.4s, v22.4s, v22.4s
    faddp   s3, v22.2s              // sumsq_r

    cbz     x2, .Lmeter_store

.Lmeter_stereo_scalar:
    ldr     s4, [x0], #4
    ldr     s5, [x1], #4
    fabs    s6, s4
    fabs    s7, s5
    fmaxnm  s0, s0, s6
    fmaxnm  s1, s1, s7
    fmadd   s2, s4, s4, s2
    fmadd   s3, s5, s5, s3
    subs    x2, x2, #1
    b.ne    .Lmeter_stereo_scalar
    b       .Lmeter_store

    // --- Mono L-only path (l != NULL, r == NULL) ---
.Lmeter_l_only:
    movi    v16.4s, #0
    movi    v17.4s, #0
    movi    v18.4s, #0
    movi    v19.4s, #0
    movi    v20.4s, #0
    movi    v21.4s, #0
    movi    v22.4s, #0
    movi    v23.4s, #0
    cmp     x2, #16
    b.lo    .Lmeter_l_vec4
.Lmeter_l16:
    ldp     q0, q1, [x0], #32
    ldp     q2, q3, [x0], #32
    fabs    v4.4s, v0.4s
    fabs    v5.4s, v1.4s
    fabs    v6.4s, v2.4s
    fabs    v7.4s, v3.4s
    fmla    v20.4s, v0.4s, v0.4s
    fmla    v21.4s, v1.4s, v1.4s
    fmla    v22.4s, v2.4s, v2.4s
    fmla    v23.4s, v3.4s, v3.4s
    fmaxnm  v16.4s, v16.4s, v4.4s
    fmaxnm  v17.4s, v17.4s, v5.4s
    fmaxnm  v18.4s, v18.4s, v6.4s
    fmaxnm  v19.4s, v19.4s, v7.4s
    sub     x2, x2, #16
    cmp     x2, #16
    b.hs    .Lmeter_l16
    fmaxnm  v16.4s, v16.4s, v17.4s
    fmaxnm  v18.4s, v18.4s, v19.4s
    fmaxnm  v16.4s, v16.4s, v18.4s
    fadd    v20.4s, v20.4s, v21.4s
    fadd    v22.4s, v22.4s, v23.4s
    fadd    v20.4s, v20.4s, v22.4s
.Lmeter_l_vec4:
    cmp     x2, #4
    b.lo    .Lmeter_l_reduce
.Lmeter_l4:
    ldr     q0, [x0], #16
    fabs    v4.4s, v0.4s
    fmla    v20.4s, v0.4s, v0.4s
    fmaxnm  v16.4s, v16.4s, v4.4s
    sub     x2, x2, #4
    cmp     x2, #4
    b.hs    .Lmeter_l4
.Lmeter_l_reduce:
    fmaxnmv s0, v16.4s
    faddp   v20.4s, v20.4s, v20.4s
    faddp   s2, v20.2s
    fmov    s1, wzr
    fmov    s3, wzr
    cbz     x2, .Lmeter_store
.Lmeter_l_scalar:
    ldr     s4, [x0], #4
    fabs    s6, s4
    fmaxnm  s0, s0, s6
    fmadd   s2, s4, s4, s2
    subs    x2, x2, #1
    b.ne    .Lmeter_l_scalar
    b       .Lmeter_store

    // --- Mono R-only path (l == NULL, r != NULL) ---
.Lmeter_check_r_only:
    cbz     x1, .Lmeter_store
    movi    v16.4s, #0
    movi    v20.4s, #0
    cmp     x2, #4
    b.lo    .Lmeter_r_reduce
.Lmeter_r4:
    ldr     q0, [x1], #16
    fabs    v4.4s, v0.4s
    fmla    v20.4s, v0.4s, v0.4s
    fmaxnm  v16.4s, v16.4s, v4.4s
    sub     x2, x2, #4
    cmp     x2, #4
    b.hs    .Lmeter_r4
.Lmeter_r_reduce:
    fmov    s0, wzr
    fmaxnmv s1, v16.4s
    fmov    s2, wzr
    faddp   v20.4s, v20.4s, v20.4s
    faddp   s3, v20.2s
    cbz     x2, .Lmeter_store
.Lmeter_r_scalar:
    ldr     s5, [x1], #4
    fabs    s7, s5
    fmaxnm  s1, s1, s7
    fmadd   s3, s5, s5, s3
    subs    x2, x2, #1
    b.ne    .Lmeter_r_scalar

.Lmeter_store:
    cbz     x3, 1f
    str     s0, [x3]
1:
    cbz     x4, 2f
    str     s1, [x4]
2:
    cbz     x5, 3f
    str     s2, [x5]
3:
    cbz     x6, 4f
    str     s3, [x6]
4:
    ret


// =========================================================================
// 13. void mf_asm_fft_butterfly_f32(float *re, float *im,
//                                   const float *wr, const float *wi,
//                                   size_t half_len)
//     8-wide (ldp/stp) + 4-wide + scalar NEON Radix-2 complex butterfly:
//       tr = wr * br - wi * bi
//       ti = wr * bi + wi * br
//       a' = a + t,  b' = a - t
//     where a = [0..half_len), b = [half_len..2*half_len).
// =========================================================================
.globl _mf_asm_fft_butterfly_f32
.align 4
_mf_asm_fft_butterfly_f32:
    cbz     x0, .Lfft_ret
    cbz     x1, .Lfft_ret
    cbz     x2, .Lfft_ret
    cbz     x3, .Lfft_ret
    cbz     x4, .Lfft_ret

    add     x5, x0, x4, lsl #2      // x5 = re + half_len
    add     x6, x1, x4, lsl #2      // x6 = im + half_len

    cmp     x4, #8
    b.lo    .Lfft_vec4

.Lfft_loop8:
    ldp     q0, q1, [x0]            // ar0, ar1
    ldp     q2, q3, [x1]            // ai0, ai1
    ldp     q4, q5, [x5]            // br0, br1
    ldp     q6, q7, [x6]            // bi0, bi1
    ldp     q16, q17, [x2], #32     // wr0, wr1
    ldp     q18, q19, [x3], #32     // wi0, wi1

    fmul    v20.4s, v16.4s, v4.4s   // wr0 * br0
    fmul    v21.4s, v17.4s, v5.4s   // wr1 * br1
    fmul    v22.4s, v16.4s, v6.4s   // wr0 * bi0
    fmul    v23.4s, v17.4s, v7.4s   // wr1 * bi1
    fmls    v20.4s, v18.4s, v6.4s   // tr0 = wr0*br0 - wi0*bi0
    fmls    v21.4s, v19.4s, v7.4s   // tr1 = wr1*br1 - wi1*bi1
    fmla    v22.4s, v18.4s, v4.4s   // ti0 = wr0*bi0 + wi0*br0
    fmla    v23.4s, v19.4s, v5.4s   // ti1 = wr1*bi1 + wi1*br1

    fadd    v24.4s, v0.4s, v20.4s   // ar0 + tr0
    fadd    v25.4s, v1.4s, v21.4s   // ar1 + tr1
    fsub    v26.4s, v0.4s, v20.4s   // ar0 - tr0
    fsub    v27.4s, v1.4s, v21.4s   // ar1 - tr1
    fadd    v28.4s, v2.4s, v22.4s   // ai0 + ti0
    fadd    v29.4s, v3.4s, v23.4s   // ai1 + ti1
    fsub    v30.4s, v2.4s, v22.4s   // ai0 - ti0
    fsub    v31.4s, v3.4s, v23.4s   // ai1 - ti1

    stp     q24, q25, [x0], #32
    stp     q28, q29, [x1], #32
    stp     q26, q27, [x5], #32
    stp     q30, q31, [x6], #32

    sub     x4, x4, #8
    cmp     x4, #8
    b.hs    .Lfft_loop8

.Lfft_vec4:
    cmp     x4, #4
    b.lo    .Lfft_scalar

    ldr     q0, [x0]                // ar
    ldr     q1, [x1]                // ai
    ldr     q2, [x5]                // br
    ldr     q3, [x6]                // bi
    ldr     q4, [x2], #16           // wr
    ldr     q5, [x3], #16           // wi

    fmul    v6.4s, v4.4s, v2.4s
    fmul    v7.4s, v4.4s, v3.4s
    fmls    v6.4s, v5.4s, v3.4s     // tr = wr*br - wi*bi
    fmla    v7.4s, v5.4s, v2.4s     // ti = wr*bi + wi*br

    fadd    v16.4s, v0.4s, v6.4s
    fsub    v17.4s, v0.4s, v6.4s
    fadd    v18.4s, v1.4s, v7.4s
    fsub    v19.4s, v1.4s, v7.4s

    str     q16, [x0], #16
    str     q18, [x1], #16
    str     q17, [x5], #16
    str     q19, [x6], #16
    sub     x4, x4, #4

.Lfft_scalar:
    cbz     x4, .Lfft_ret

.Lfft_scalar_loop:
    ldr     s0, [x0]                // ar
    ldr     s1, [x1]                // ai
    ldr     s2, [x5]                // br
    ldr     s3, [x6]                // bi
    ldr     s4, [x2], #4            // wr
    ldr     s5, [x3], #4            // wi

    fmul    s6, s4, s2              // wr*br
    fmsub   s6, s5, s3, s6          // tr = wr*br - wi*bi
    fmul    s7, s4, s3              // wr*bi
    fmadd   s7, s5, s2, s7          // ti = wr*bi + wi*br

    fadd    s16, s0, s6
    fsub    s17, s0, s6
    fadd    s18, s1, s7
    fsub    s19, s1, s7

    str     s16, [x0], #4
    str     s18, [x1], #4
    str     s17, [x5], #4
    str     s19, [x6], #4

    subs    x4, x4, #1
    b.ne    .Lfft_scalar_loop

.Lfft_ret:
    ret


// =========================================================================
// 14. uint32_t mf_asm_scan_exclusive_u32(const uint32_t *in, uint32_t *out,
//                                        size_t count)
//     8-u32/iter (2x 4-wide NEON Hillis-Steele ext+add+carry dup) + 4-u32 +
//     scalar tail exclusive prefix sum (wrapping u32, in-place safe).
//     Returns total sum.
// =========================================================================
.globl _mf_asm_scan_exclusive_u32
.align 4
_mf_asm_scan_exclusive_u32:
    cbz     x0, .Lscan_zero
    cbz     x1, .Lscan_zero
    cbz     x2, .Lscan_zero

    movi    v16.4s, #0              // zero vector for ext shift-in
    movi    v17.4s, #0              // broadcast carry vector

    cmp     x2, #8
    b.lo    .Lscan_vec4

.Lscan_loop8:
    ldp     q0, q2, [x0], #32
    ext     v1.16b, v16.16b, v0.16b, #12
    ext     v3.16b, v16.16b, v2.16b, #12
    add     v0.4s, v0.4s, v1.4s
    add     v2.4s, v2.4s, v3.4s
    ext     v1.16b, v16.16b, v0.16b, #8
    ext     v3.16b, v16.16b, v2.16b, #8
    add     v0.4s, v0.4s, v1.4s     // local inclusive0 (lane 3 = S0)
    add     v2.4s, v2.4s, v3.4s     // local inclusive1 (lane 3 = S1)

    // Decoupled carry recurrence: only ONE `add` on loop-carried v17 per 8 u32s!
    add     v5.4s, v0.4s, v2.4s     // lane 3 = S0 + S1
    dup     v4.4s, v0.s[3]          // [S0, S0, S0, S0]
    dup     v6.4s, v5.s[3]          // [S0+S1, S0+S1, S0+S1, S0+S1]
    add     v0.4s, v0.4s, v17.4s    // C + inclusive0
    add     v4.4s, v4.4s, v17.4s    // C_mid = C + S0
    ext     v1.16b, v17.16b, v0.16b, #12 // exclusive0
    add     v17.4s, v17.4s, v6.4s   // C_next = C + S0 + S1 (critical path: 2 cyc / 8 u32s!)
    add     v2.4s, v2.4s, v4.4s     // C_mid + inclusive1
    ext     v3.16b, v4.16b, v2.16b, #12  // exclusive1
    stp     q1, q3, [x1], #32

    sub     x2, x2, #8
    cmp     x2, #8
    b.hs    .Lscan_loop8

.Lscan_vec4:
    cmp     x2, #4
    b.lo    .Lscan_scalar

    ldr     q0, [x0], #16
    ext     v1.16b, v16.16b, v0.16b, #12
    add     v0.4s, v0.4s, v1.4s
    ext     v1.16b, v16.16b, v0.16b, #8
    add     v0.4s, v0.4s, v1.4s
    add     v0.4s, v0.4s, v17.4s
    ext     v1.16b, v17.16b, v0.16b, #12
    dup     v17.4s, v0.s[3]
    str     q1, [x1], #16
    sub     x2, x2, #4

.Lscan_scalar:
    fmov    w9, s17
    cbz     x2, .Lscan_done

.Lscan_scalar_loop:
    ldr     w10, [x0], #4
    str     w9, [x1], #4
    add     w9, w9, w10
    subs    x2, x2, #1
    b.ne    .Lscan_scalar_loop

.Lscan_done:
    mov     w0, w9
    ret

.Lscan_zero:
    mov     w0, #0
    ret


// =========================================================================
// 15. void mf_asm_radix_hist4_u32(const uint32_t *keys, size_t count,
//                                 uint32_t hist[1024])
//     Zeroes hist[1024] (4 KB) then runs a single-pass 4-way unrolled
//     4x256-bucket LSD radix histogram builder across disjoint 1 KB tables.
// =========================================================================
.globl _mf_asm_radix_hist4_u32
.align 4
_mf_asm_radix_hist4_u32:
    cbz     x2, .Lhist_ret

    // Zero all 1024 u32 buckets (4096 bytes = 64 x 64B)
    movi    v0.16b, #0
    mov     x3, x2
    mov     x4, #64
.Lhist_zero:
    stp     q0, q0, [x3]
    stp     q0, q0, [x3, #32]
    add     x3, x3, #64
    subs    x4, x4, #1
    b.ne    .Lhist_zero

    cbz     x0, .Lhist_ret
    cbz     x1, .Lhist_ret

    // Four disjoint 256-bucket (1024-byte) table bases
    mov     x3, x2                  // hist[0..255]   (byte 0)
    add     x4, x2, #1024           // hist[256..511] (byte 1)
    add     x5, x2, #2048           // hist[512..767] (byte 2)
    add     x6, x2, #3072           // hist[768..1023](byte 3)

    cmp     x1, #4
    b.lo    .Lhist_tail

.Lhist_loop4:
    ldp     x7, x8, [x0], #16       // 4 u32 keys: x7={k0,k1}, x8={k2,k3}

    // Key 0 (x7 low 32)
    and     x9, x7, #0xff
    ubfx    x10, x7, #8, #8
    ubfx    x11, x7, #16, #8
    ubfx    x12, x7, #24, #8
    ldr     w13, [x3, x9, lsl #2]
    ldr     w14, [x4, x10, lsl #2]
    ldr     w15, [x5, x11, lsl #2]
    add     w13, w13, #1
    add     w14, w14, #1
    add     w15, w15, #1
    str     w13, [x3, x9, lsl #2]
    str     w14, [x4, x10, lsl #2]
    str     w15, [x5, x11, lsl #2]
    ldr     w13, [x6, x12, lsl #2]
    add     w13, w13, #1
    str     w13, [x6, x12, lsl #2]

    // Key 1 (x7 high 32)
    lsr     x7, x7, #32
    and     x9, x7, #0xff
    ubfx    x10, x7, #8, #8
    ubfx    x11, x7, #16, #8
    ubfx    x12, x7, #24, #8
    ldr     w13, [x3, x9, lsl #2]
    ldr     w14, [x4, x10, lsl #2]
    ldr     w15, [x5, x11, lsl #2]
    add     w13, w13, #1
    add     w14, w14, #1
    add     w15, w15, #1
    str     w13, [x3, x9, lsl #2]
    str     w14, [x4, x10, lsl #2]
    str     w15, [x5, x11, lsl #2]
    ldr     w13, [x6, x12, lsl #2]
    add     w13, w13, #1
    str     w13, [x6, x12, lsl #2]

    // Key 2 (x8 low 32)
    and     x9, x8, #0xff
    ubfx    x10, x8, #8, #8
    ubfx    x11, x8, #16, #8
    ubfx    x12, x8, #24, #8
    ldr     w13, [x3, x9, lsl #2]
    ldr     w14, [x4, x10, lsl #2]
    ldr     w15, [x5, x11, lsl #2]
    add     w13, w13, #1
    add     w14, w14, #1
    add     w15, w15, #1
    str     w13, [x3, x9, lsl #2]
    str     w14, [x4, x10, lsl #2]
    str     w15, [x5, x11, lsl #2]
    ldr     w13, [x6, x12, lsl #2]
    add     w13, w13, #1
    str     w13, [x6, x12, lsl #2]

    // Key 3 (x8 high 32)
    lsr     x8, x8, #32
    and     x9, x8, #0xff
    ubfx    x10, x8, #8, #8
    ubfx    x11, x8, #16, #8
    ubfx    x12, x8, #24, #8
    ldr     w13, [x3, x9, lsl #2]
    ldr     w14, [x4, x10, lsl #2]
    ldr     w15, [x5, x11, lsl #2]
    add     w13, w13, #1
    add     w14, w14, #1
    add     w15, w15, #1
    str     w13, [x3, x9, lsl #2]
    str     w14, [x4, x10, lsl #2]
    str     w15, [x5, x11, lsl #2]
    ldr     w13, [x6, x12, lsl #2]
    add     w13, w13, #1
    str     w13, [x6, x12, lsl #2]

    sub     x1, x1, #4
    cmp     x1, #4
    b.hs    .Lhist_loop4

.Lhist_tail:
    cbz     x1, .Lhist_ret

.Lhist_loop1:
    ldr     w7, [x0], #4
    and     x9, x7, #0xff
    ubfx    x10, x7, #8, #8
    ubfx    x11, x7, #16, #8
    lsr     x12, x7, #24
    ldr     w13, [x3, x9, lsl #2]
    ldr     w14, [x4, x10, lsl #2]
    ldr     w15, [x5, x11, lsl #2]
    add     w13, w13, #1
    add     w14, w14, #1
    add     w15, w15, #1
    str     w13, [x3, x9, lsl #2]
    str     w14, [x4, x10, lsl #2]
    str     w15, [x5, x11, lsl #2]
    ldr     w13, [x6, x12, lsl #2]
    add     w13, w13, #1
    str     w13, [x6, x12, lsl #2]
    subs    x1, x1, #1
    b.ne    .Lhist_loop1

.Lhist_ret:
    ret


// =========================================================================
// 16. uint64_t mf_asm_fnv1a_u64(const uint8_t *ptr, size_t len, uint64_t seed)
//     4x unrolled ARM64 integer FNV-1a 64-bit hash (prime 0x100000001b3 kept
//     in x3). Returns seed unchanged if ptr == NULL or len == 0.
// =========================================================================
.globl _mf_asm_fnv1a_u64
.align 4
_mf_asm_fnv1a_u64:
    cbz     x0, .Lfnv_done
    cbz     x1, .Lfnv_done

    movz    x3, #0x01b3
    movk    x3, #0x0100, lsl #32    // x3 = 0x00000100000001b3

    cmp     x1, #4
    b.lo    .Lfnv_tail

.Lfnv_loop4:
    ldr     w4, [x0], #4
    and     x5, x4, #0xff
    ubfx    x6, x4, #8, #8
    ubfx    x7, x4, #16, #8
    lsr     x8, x4, #24
    eor     x2, x2, x5
    mul     x2, x2, x3
    eor     x2, x2, x6
    mul     x2, x2, x3
    eor     x2, x2, x7
    mul     x2, x2, x3
    eor     x2, x2, x8
    mul     x2, x2, x3
    sub     x1, x1, #4
    cmp     x1, #4
    b.hs    .Lfnv_loop4

.Lfnv_tail:
    cbz     x1, .Lfnv_done

.Lfnv_loop1:
    ldrb    w4, [x0], #1
    eor     x2, x2, x4
    mul     x2, x2, x3
    subs    x1, x1, #1
    b.ne    .Lfnv_loop1

.Lfnv_done:
    mov     x0, x2
    ret


// =========================================================================
// 17. size_t mf_asm_find_newlines(const uint8_t *ptr, size_t len,
//                                 uint32_t base_offset,
//                                 uint32_t *out_offsets, size_t max_out)
//     64-byte/iter NEON cmeq against 0x0A + zero-block fast skip (orr+umaxv)
//     + 64-bit movemask via addp x3 + rbit/clz bit extraction.
//     Records (uint32_t)(base_offset + i) for every ptr[i] == '\n' while
//     found < max_out and out_offsets != NULL; returns total newline count.
// =========================================================================
.globl _mf_asm_find_newlines
.align 4
_mf_asm_find_newlines:
    cbz     x0, .Lnl_ret_zero
    cbz     x1, .Lnl_ret_zero

    // If out_offsets == NULL, clamp max_out = 0 so we count safely without writing
    cmp     x3, #0
    csel    x4, xzr, x4, eq

    mov     w5, w2                  // w5 = current byte offset (base_offset + pos)
    mov     x6, #0                  // x6 = total newlines found

    cmp     x1, #64
    b.lo    .Lnl_vec16_setup

    movi    v16.16b, #0x0a          // '\n' splat
    movz    x9, #0x0201
    movk    x9, #0x0804, lsl #16
    movk    x9, #0x2010, lsl #32
    movk    x9, #0x8040, lsl #48
    dup     v17.2d, x9              // bit weights [1,2,4,8,16,32,64,128] x 2

.Lnl_loop64:
    ldp     q0, q1, [x0]
    ldp     q2, q3, [x0, #32]
    add     x0, x0, #64
    cmeq    v0.16b, v0.16b, v16.16b
    cmeq    v1.16b, v1.16b, v16.16b
    cmeq    v2.16b, v2.16b, v16.16b
    cmeq    v3.16b, v3.16b, v16.16b
    orr     v4.16b, v0.16b, v1.16b
    orr     v5.16b, v2.16b, v3.16b
    orr     v4.16b, v4.16b, v5.16b
    umaxv   b4, v4.16b
    fmov    w9, s4
    cbz     w9, .Lnl_next64         // Zero-newline 64B fast skip!

    // Build exact 64-bit bitmask in x9 via 4x and + 3x addp
    and     v0.16b, v0.16b, v17.16b
    and     v1.16b, v1.16b, v17.16b
    and     v2.16b, v2.16b, v17.16b
    and     v3.16b, v3.16b, v17.16b
    addp    v0.16b, v0.16b, v1.16b
    addp    v2.16b, v2.16b, v3.16b
    addp    v0.16b, v0.16b, v2.16b
    addp    v0.16b, v0.16b, v0.16b

    // If output buffer already full (or NULL), count bits via cnt+addv in 3 insns
    cmp     x6, x4
    b.hs    .Lnl_count64_only

    fmov    x9, d0
.Lnl_bits64:
    rbit    x10, x9
    clz     x10, x10                // bit index 0..63
    sub     x11, x9, #1
    and     x9, x9, x11
    cmp     x6, x4
    b.hs    1f
    add     w12, w5, w10
    str     w12, [x3, x6, lsl #2]
1:
    add     x6, x6, #1
    cbnz    x9, .Lnl_bits64
    b       .Lnl_next64

.Lnl_count64_only:
    cnt     v0.8b, v0.8b
    addv    b0, v0.8b
    fmov    w10, s0
    add     x6, x6, x10

.Lnl_next64:
    add     w5, w5, #64
    sub     x1, x1, #64
    cmp     x1, #64
    b.hs    .Lnl_loop64

.Lnl_vec16_setup:
    cmp     x1, #16
    b.lo    .Lnl_scalar

    movi    v16.16b, #0x0a
    movz    x9, #0x0201
    movk    x9, #0x0804, lsl #16
    movk    x9, #0x2010, lsl #32
    movk    x9, #0x8040, lsl #48
    dup     v17.2d, x9

.Lnl_loop16:
    ldr     q0, [x0], #16
    cmeq    v0.16b, v0.16b, v16.16b
    umaxv   b4, v0.16b
    fmov    w9, s4
    cbz     w9, .Lnl_next16

    and     v0.16b, v0.16b, v17.16b
    addp    v0.16b, v0.16b, v0.16b
    addp    v0.16b, v0.16b, v0.16b
    addp    v0.16b, v0.16b, v0.16b
    fmov    w9, s0
    and     x9, x9, #0xffff
.Lnl_bits16:
    rbit    x10, x9
    clz     x10, x10
    sub     x11, x9, #1
    and     x9, x9, x11
    cmp     x6, x4
    b.hs    2f
    add     w12, w5, w10
    str     w12, [x3, x6, lsl #2]
2:
    add     x6, x6, #1
    cbnz    x9, .Lnl_bits16

.Lnl_next16:
    add     w5, w5, #16
    sub     x1, x1, #16
    cmp     x1, #16
    b.hs    .Lnl_loop16

.Lnl_scalar:
    cbz     x1, .Lnl_done

.Lnl_loop1:
    ldrb    w9, [x0], #1
    cmp     w9, #0x0a
    b.ne    3f
    cmp     x6, x4
    b.hs    4f
    str     w5, [x3, x6, lsl #2]
4:
    add     x6, x6, #1
3:
    add     w5, w5, #1
    subs    x1, x1, #1
    b.ne    .Lnl_loop1

.Lnl_done:
    mov     x0, x6
    ret

.Lnl_ret_zero:
    mov     x0, #0
    ret


// =========================================================================
// 18. bool mf_asm_ascii_advance_f32(const uint8_t *utf8, size_t len,
//                                   const float lut[128],
//                                   float letter_spacing, float word_spacing,
//                                   float *out_adv)
//     4x unrolled printable ASCII (0x20..0x7E + '\t') check + exact LUT
//     advance accumulation matching MFCssRenderer::mf_css_measure_ascii_fast:
//       - Printable 0x20..0x7E: adv += lut[c]; if (c==' ') adv += word_spacing;
//         if (i + 1 < len) adv += letter_spacing;
//       - Tab '\t' (0x09): adv += lut[' '] * 4.0f;
//       - Any other byte: writes 0.0f to *out_adv (if non-NULL) and returns false.
//     Result is clamped to fmaxf(0.0f, adv).
// =========================================================================
.globl _mf_asm_ascii_advance_f32
.align 4
_mf_asm_ascii_advance_f32:
    cbz     x1, .Ladv_empty
    cbz     x0, .Ladv_fail
    cbz     x2, .Ladv_fail

    fmov    s2, wzr                 // adv accumulator A
    fmov    s3, wzr                 // adv accumulator B
    mov     x7, #0                  // space_count (' ')
    mov     x8, #0                  // kern_count (printable chars with i + 1 < len)

    // 4x unrolled fast loop while x1 >= 5 (guarantees all 4 chars have i + 1 < len!)
    cmp     x1, #5
    b.lo    .Ladv_scalar

.Ladv_loop4:
    ldr     w4, [x0]
    and     x9, x4, #0xff           // c0
    ubfx    x10, x4, #8, #8         // c1
    ubfx    x11, x4, #16, #8        // c2
    lsr     x12, x4, #24            // c3

    sub     w13, w9, #0x20
    sub     w14, w10, #0x20
    cmp     w13, #0x5e
    b.hi    .Ladv_scalar
    cmp     w14, #0x5e
    b.hi    .Ladv_scalar
    sub     w13, w11, #0x20
    sub     w14, w12, #0x20
    cmp     w13, #0x5e
    b.hi    .Ladv_scalar
    cmp     w14, #0x5e
    b.hi    .Ladv_scalar

    // All 4 bytes are printable ASCII [0x20, 0x7E]
    ldr     s4, [x2, x9, lsl #2]
    ldr     s5, [x2, x10, lsl #2]
    ldr     s6, [x2, x11, lsl #2]
    ldr     s7, [x2, x12, lsl #2]
    fadd    s4, s4, s5
    fadd    s6, s6, s7
    fadd    s2, s2, s4
    fadd    s3, s3, s6

    cmp     w9, #0x20
    cinc    x7, x7, eq
    cmp     w10, #0x20
    cinc    x7, x7, eq
    cmp     w11, #0x20
    cinc    x7, x7, eq
    cmp     w12, #0x20
    cinc    x7, x7, eq

    add     x8, x8, #4
    add     x0, x0, #4
    sub     x1, x1, #4
    cmp     x1, #5
    b.hs    .Ladv_loop4

.Ladv_scalar:
    cbz     x1, .Ladv_finish

.Ladv_loop1:
    ldrb    w9, [x0], #1
    sub     w13, w9, #0x20
    cmp     w13, #0x5e
    b.hi    .Ladv_check_tab

    ldr     s4, [x2, x9, lsl #2]
    fadd    s2, s2, s4
    cmp     w9, #0x20
    cinc    x7, x7, eq
    cmp     x1, #1                  // i + 1 < len iff remaining x1 > 1
    cinc    x8, x8, hi
    subs    x1, x1, #1
    b.ne    .Ladv_loop1
    b       .Ladv_finish

.Ladv_check_tab:
    cmp     w9, #0x09               // '\t'
    b.ne    .Ladv_fail
    ldr     s4, [x2, #128]          // lut[' '] = lut[32] at byte offset 32*4 = 128
    fmov    s5, #4.0
    fmadd   s2, s4, s5, s2
    subs    x1, x1, #1
    b.ne    .Ladv_loop1

.Ladv_finish:
    fadd    s2, s2, s3
    cbz     x7, 1f
    ucvtf   s4, x7
    fmadd   s2, s4, s1, s2          // + space_count * word_spacing
1:
    cbz     x8, 2f
    ucvtf   s5, x8
    fmadd   s2, s5, s0, s2          // + kern_count * letter_spacing
2:
    fmov    s16, wzr
    fmaxnm  s2, s2, s16             // clamp >= 0.0f
    cbz     x3, 3f
    str     s2, [x3]
3:
    mov     w0, #1
    ret

.Ladv_empty:
    cbz     x3, 4f
    str     wzr, [x3]
4:
    mov     w0, #1
    ret

.Ladv_fail:
    cbz     x3, 5f
    str     wzr, [x3]
5:
    mov     w0, #0
    ret


// =========================================================================
// 19. void mf_asm_mem_zero_128(void *ptr, size_t bytes)
//     128-byte/iter stp q0,q0 cache-line zeroing with 64/16/8/4/1-byte tails.
//     Safe for NULL ptr, bytes == 0, and arbitrary misaligned addresses.
// =========================================================================
.globl _mf_asm_mem_zero_128
.align 4
_mf_asm_mem_zero_128:
    cbz     x0, .Lmz_ret
    cbz     x1, .Lmz_ret

    movi    v0.16b, #0

    cmp     x1, #128
    b.lo    .Lmz_check64

.Lmz_loop128:
    stp     q0, q0, [x0]
    stp     q0, q0, [x0, #32]
    stp     q0, q0, [x0, #64]
    stp     q0, q0, [x0, #96]
    add     x0, x0, #128
    sub     x1, x1, #128
    cmp     x1, #128
    b.hs    .Lmz_loop128

.Lmz_check64:
    cmp     x1, #64
    b.lo    .Lmz_vec16
    stp     q0, q0, [x0]
    stp     q0, q0, [x0, #32]
    add     x0, x0, #64
    sub     x1, x1, #64

.Lmz_vec16:
    cmp     x1, #16
    b.lo    .Lmz_tail8

.Lmz_loop16:
    str     q0, [x0], #16
    sub     x1, x1, #16
    cmp     x1, #16
    b.hs    .Lmz_loop16

.Lmz_tail8:
    cmp     x1, #8
    b.lo    .Lmz_tail4
    str     xzr, [x0], #8
    sub     x1, x1, #8

.Lmz_tail4:
    cmp     x1, #4
    b.lo    .Lmz_tail1
    str     wzr, [x0], #4
    sub     x1, x1, #4

.Lmz_tail1:
    cbz     x1, .Lmz_ret

.Lmz_loop1:
    strb    wzr, [x0], #1
    subs    x1, x1, #1
    b.ne    .Lmz_loop1

.Lmz_ret:
    ret


// =========================================================================
// 4b. size_t mf_asm_cull_rects_aos(const float *rects_xywh, size_t count,
//                                  float cx, float cy, float cw, float ch,
//                                  uint8_t *out_vis)
//     8-rect (2x ld4) + 4-rect (ld4) NEON AoS MfRect {x,y,w,h} frustum cull
//     + scalar tail. Exact bit-for-bit parity with mf_asm_cull_rects_aabb.
//     Args: x0=rects_xywh, x1=count, s0=cx, s1=cy, s2=cw, s3=ch, x2=out_vis
// =========================================================================
.globl _mf_asm_cull_rects_aos
.align 4
_mf_asm_cull_rects_aos:
    cbz     x1, .Lcaos_ret_zero
    cbz     x0, .Lcaos_empty

    // Validate clip rect is finite and cw > 0, ch > 0
    movz    w9, #0xffff
    movk    w9, #0x7f7f, lsl #16
    fmov    s16, w9                 // s16 = FLT_MAX
    fabs    s17, s0
    fcmp    s17, s16
    b.hi    .Lcaos_empty
    fabs    s17, s1
    fcmp    s17, s16
    b.hi    .Lcaos_empty
    fabs    s17, s2
    fcmp    s17, s16
    b.hi    .Lcaos_empty
    fabs    s17, s3
    fcmp    s17, s16
    b.hi    .Lcaos_empty
    fcmp    s2, #0.0
    b.le    .Lcaos_empty
    fcmp    s3, #0.0
    b.le    .Lcaos_empty

    // Broadcast clip bounds: v16=cx0, v17=cy0, v18=cx1, v19=cy1
    fadd    s4, s0, s2              // cx1 = cx + cw
    fadd    s5, s1, s3              // cy1 = cy + ch
    dup     v16.4s, v0.s[0]
    dup     v17.4s, v1.s[0]
    dup     v18.4s, v4.s[0]
    dup     v19.4s, v5.s[0]
    movi    v20.2d, #0              // u64x2 visible count accumulator
    movi    v21.4s, #1              // mask to 0/1 per lane

    cmp     x1, #8
    b.lo    .Lcaos_vec4

.Lcaos_loop8:
    ld4     {v0.4s, v1.4s, v2.4s, v3.4s}, [x0], #64 // 4 rects: x0,y0,w0,h0
    ld4     {v4.4s, v5.4s, v6.4s, v7.4s}, [x0], #64 // 4 rects: x1,y1,w1,h1
    fadd    v22.4s, v0.4s, v2.4s    // vx2_0 = x0 + w0
    fadd    v23.4s, v4.4s, v6.4s    // vx2_1 = x1 + w1
    fadd    v24.4s, v1.4s, v3.4s    // vy2_0 = y0 + h0
    fadd    v25.4s, v5.4s, v7.4s    // vy2_1 = y1 + h1
    fcmgt   v26.4s, v2.4s, #0.0     // w0 > 0
    fcmgt   v27.4s, v6.4s, #0.0     // w1 > 0
    fcmgt   v28.4s, v3.4s, #0.0     // h0 > 0
    fcmgt   v29.4s, v7.4s, #0.0     // h1 > 0
    and     v26.16b, v26.16b, v28.16b
    and     v27.16b, v27.16b, v29.16b
    fcmgt   v28.4s, v22.4s, v16.4s  // vx2_0 > cx0
    fcmgt   v29.4s, v23.4s, v16.4s  // vx2_1 > cx0
    fcmgt   v30.4s, v18.4s, v0.4s   // cx1 > x0
    fcmgt   v31.4s, v18.4s, v4.4s   // cx1 > x1
    and     v26.16b, v26.16b, v28.16b
    and     v27.16b, v27.16b, v29.16b
    and     v26.16b, v26.16b, v30.16b
    and     v27.16b, v27.16b, v31.16b
    fcmgt   v28.4s, v24.4s, v17.4s  // vy2_0 > cy0
    fcmgt   v29.4s, v25.4s, v17.4s  // vy2_1 > cy0
    fcmgt   v30.4s, v19.4s, v1.4s   // cy1 > y0
    fcmgt   v31.4s, v19.4s, v5.4s   // cy1 > y1
    and     v26.16b, v26.16b, v28.16b
    and     v27.16b, v27.16b, v29.16b
    and     v26.16b, v26.16b, v30.16b
    and     v27.16b, v27.16b, v31.16b
    and     v26.16b, v26.16b, v21.16b
    and     v27.16b, v27.16b, v21.16b
    add     v28.4s, v26.4s, v27.4s
    uadalp  v20.2d, v28.4s
    cbz     x2, 1f
    uzp1    v26.8h, v26.8h, v27.8h
    xtn     v26.8b, v26.8h
    str     d26, [x2], #8
1:
    sub     x1, x1, #8
    cmp     x1, #8
    b.hs    .Lcaos_loop8

.Lcaos_vec4:
    cmp     x1, #4
    b.lo    .Lcaos_reduce_vec

    ld4     {v0.4s, v1.4s, v2.4s, v3.4s}, [x0], #64
    fadd    v4.4s, v0.4s, v2.4s     // vx2
    fadd    v5.4s, v1.4s, v3.4s     // vy2
    fcmgt   v6.4s, v2.4s, #0.0      // vw > 0
    fcmgt   v7.4s, v3.4s, #0.0      // vh > 0
    and     v6.16b, v6.16b, v7.16b
    fcmgt   v7.4s, v4.4s, v16.4s    // vx2 > cx0
    and     v6.16b, v6.16b, v7.16b
    fcmgt   v7.4s, v18.4s, v0.4s    // cx1 > vx
    and     v6.16b, v6.16b, v7.16b
    fcmgt   v7.4s, v5.4s, v17.4s    // vy2 > cy0
    and     v6.16b, v6.16b, v7.16b
    fcmgt   v7.4s, v19.4s, v1.4s    // cy1 > vy
    and     v6.16b, v6.16b, v7.16b
    and     v6.16b, v6.16b, v21.16b
    uadalp  v20.2d, v6.4s
    cbz     x2, 2f
    xtn     v6.4h, v6.4s
    xtn     v6.8b, v6.8h
    str     s6, [x2], #4
2:
    sub     x1, x1, #4

.Lcaos_reduce_vec:
    addp    d20, v20.2d
    fmov    x6, d20

    cbz     x1, .Lcaos_done

.Lcaos_scalar_loop:
    ldp     s0, s1, [x0]
    ldp     s2, s3, [x0, #8]
    add     x0, x0, #16
    mov     w10, #0
    fcmp    s2, #0.0
    b.le    .Lcaos_scalar_store
    fcmp    s3, #0.0
    b.le    .Lcaos_scalar_store
    fadd    s4, s0, s2
    fcmp    s4, s16
    b.le    .Lcaos_scalar_store
    fcmp    s18, s0
    b.le    .Lcaos_scalar_store
    fadd    s5, s1, s3
    fcmp    s5, s17
    b.le    .Lcaos_scalar_store
    fcmp    s19, s1
    b.le    .Lcaos_scalar_store
    mov     w10, #1
    add     x6, x6, #1

.Lcaos_scalar_store:
    cbz     x2, 3f
    strb    w10, [x2], #1
3:
    subs    x1, x1, #1
    b.ne    .Lcaos_scalar_loop

.Lcaos_done:
    mov     x0, x6
    ret

.Lcaos_empty:
    cbz     x2, .Lcaos_ret_zero
    movi    v0.16b, #0
    cmp     x1, #16
    b.lo    .Lcaos_zero_byte
.Lcaos_zero16:
    str     q0, [x2], #16
    sub     x1, x1, #16
    cmp     x1, #16
    b.hs    .Lcaos_zero16
    cbz     x1, .Lcaos_ret_zero
.Lcaos_zero_byte:
    strb    wzr, [x2], #1
    subs    x1, x1, #1
    b.ne    .Lcaos_zero_byte

.Lcaos_ret_zero:
    mov     x0, #0
    ret


// =========================================================================
// 20. size_t mf_asm_utf8_count_cp(const uint8_t *src, size_t len)
//     64-byte/iter NEON ASCII fast-skip + signed cmge (-64 = 0xC0) non-
//     continuation byte count ((b & 0xC0) != 0x80), plus 16B and 1B tails.
//     Args: x0=src, x1=len -> Returns x0=codepoint count.
// =========================================================================
.globl _mf_asm_utf8_count_cp
.align 4
_mf_asm_utf8_count_cp:
    cbz     x0, .Lucp_zero
    cbz     x1, .Lucp_zero

    mov     x2, #0                  // total codepoints
    movi    v16.16b, #0xc0          // -64 as int8: (int8_t)b >= -64 iff (b & 0xC0) != 0x80

    cmp     x1, #64
    b.lo    .Lucp_vec16

.Lucp_loop64:
    ldp     q0, q1, [x0]
    ldp     q2, q3, [x0, #32]
    add     x0, x0, #64
    orr     v4.16b, v0.16b, v1.16b
    orr     v5.16b, v2.16b, v3.16b
    orr     v4.16b, v4.16b, v5.16b
    umaxv   b4, v4.16b
    fmov    w9, s4
    tbnz    w9, #7, .Lucp_nonascii64
    add     x2, x2, #64
    sub     x1, x1, #64
    cmp     x1, #64
    b.hs    .Lucp_loop64
    b       .Lucp_vec16

.Lucp_nonascii64:
    cmge    v0.16b, v0.16b, v16.16b
    cmge    v1.16b, v1.16b, v16.16b
    cmge    v2.16b, v2.16b, v16.16b
    cmge    v3.16b, v3.16b, v16.16b
    add     v0.16b, v0.16b, v1.16b
    add     v2.16b, v2.16b, v3.16b
    add     v0.16b, v0.16b, v2.16b  // each lane in [-4, 0]
    neg     v0.16b, v0.16b          // each lane in [0, 4]
    uaddlv  h4, v0.16b              // sum in [0, 64]
    umov    w9, v4.h[0]
    add     x2, x2, x9
    sub     x1, x1, #64
    cmp     x1, #64
    b.hs    .Lucp_loop64

.Lucp_vec16:
    cmp     x1, #16
    b.lo    .Lucp_scalar

.Lucp_loop16:
    ldr     q0, [x0], #16
    cmge    v0.16b, v0.16b, v16.16b
    neg     v0.16b, v0.16b
    uaddlv  h4, v0.16b
    umov    w9, v4.h[0]
    add     x2, x2, x9
    sub     x1, x1, #16
    cmp     x1, #16
    b.hs    .Lucp_loop16

.Lucp_scalar:
    cbz     x1, .Lucp_done

.Lucp_loop1:
    ldrb    w9, [x0], #1
    and     w9, w9, #0xc0
    cmp     w9, #0x80
    cinc    x2, x2, ne
    subs    x1, x1, #1
    b.ne    .Lucp_loop1

.Lucp_done:
    mov     x0, x2
    ret

.Lucp_zero:
    mov     x0, #0
    ret


// =========================================================================
// 21. uint32_t mf_asm_bvh_aabb_test4_f32(const float *min_x4, const float *min_y4,
//                                        const float *max_x4, const float *max_y4,
//                                        float qmin_x, float qmin_y,
//                                        float qmax_x, float qmax_y)
//     4-wide NEON inclusive AABB-vs-rect overlap returning 4-bit mask (bits 0..3).
//     Args: x0=min_x4, x1=min_y4, x2=max_x4, x3=max_y4,
//           s0=qmin_x, s1=qmin_y, s2=qmax_x, s3=qmax_y -> Returns w0 (0..15).
// =========================================================================
.globl _mf_asm_bvh_aabb_test4_f32
.align 4
_mf_asm_bvh_aabb_test4_f32:
    cbz     x0, .Lbvh_aabb_zero
    cbz     x1, .Lbvh_aabb_zero
    cbz     x2, .Lbvh_aabb_zero
    cbz     x3, .Lbvh_aabb_zero

    ldr     q4, [x0]                // min_x4
    ldr     q5, [x1]                // min_y4
    ldr     q6, [x2]                // max_x4
    ldr     q7, [x3]                // max_y4

    dup     v16.4s, v0.s[0]         // qmin_x
    dup     v17.4s, v1.s[0]         // qmin_y
    dup     v18.4s, v2.s[0]         // qmax_x
    dup     v19.4s, v3.s[0]         // qmax_y

    fcmge   v20.4s, v6.4s, v16.4s   // max_x >= qmin_x
    fcmge   v21.4s, v18.4s, v4.4s   // qmax_x >= min_x
    fcmge   v22.4s, v7.4s, v17.4s   // max_y >= qmin_y
    fcmge   v23.4s, v19.4s, v5.4s   // qmax_y >= min_y
    and     v20.16b, v20.16b, v21.16b
    and     v22.16b, v22.16b, v23.16b
    and     v20.16b, v20.16b, v22.16b

    // Pack 4 lane masks into bits 0..3 using {1, 2, 4, 8}
    movz    x9, #1
    movk    x9, #2, lsl #32
    movz    x10, #4
    movk    x10, #8, lsl #32
    fmov    d24, x9
    ins     v24.d[1], x10
    and     v20.16b, v20.16b, v24.16b
    addv    s20, v20.4s
    fmov    w0, s20
    ret

.Lbvh_aabb_zero:
    mov     w0, #0
    ret


// =========================================================================
// 22. uint32_t mf_asm_bvh_ray_slab4_f32(const float *min_x4, const float *min_y4,
//                                       const float *max_x4, const float *max_y4,
//                                       float ox, float oy, float inv_dx, float inv_dy,
//                                       float t_max, float *out_tnear4)
//     4-wide NEON Kay-Kajiya ray-slab test returning 4-bit hit mask and writing
//     4 clamped t_near values to out_tnear4 (if non-NULL).
//     Args: x0=min_x4, x1=min_y4, x2=max_x4, x3=max_y4, x4=out_tnear4,
//           s0=ox, s1=oy, s2=inv_dx, s3=inv_dy, s4=t_max -> Returns w0 (0..15).
// =========================================================================
.globl _mf_asm_bvh_ray_slab4_f32
.align 4
_mf_asm_bvh_ray_slab4_f32:
    cbz     x0, .Lbvh_ray_zero
    cbz     x1, .Lbvh_ray_zero
    cbz     x2, .Lbvh_ray_zero
    cbz     x3, .Lbvh_ray_zero

    ldr     q5, [x0]                // min_x4
    ldr     q6, [x1]                // min_y4
    ldr     q7, [x2]                // max_x4
    ldr     q16, [x3]               // max_y4

    dup     v17.4s, v0.s[0]         // ox
    dup     v18.4s, v1.s[0]         // oy
    dup     v19.4s, v2.s[0]         // inv_dx
    dup     v20.4s, v3.s[0]         // inv_dy
    dup     v21.4s, v4.s[0]         // t_max
    movi    v22.4s, #0              // 0.0f

    fsub    v5.4s, v5.4s, v17.4s    // min_x - ox
    fsub    v7.4s, v7.4s, v17.4s    // max_x - ox
    fmul    v5.4s, v5.4s, v19.4s    // tx1
    fmul    v7.4s, v7.4s, v19.4s    // tx2
    fminnm  v23.4s, v5.4s, v7.4s    // tmin_x
    fmaxnm  v24.4s, v5.4s, v7.4s    // tmax_x

    fsub    v6.4s, v6.4s, v18.4s    // min_y - oy
    fsub    v16.4s, v16.4s, v18.4s  // max_y - oy
    fmul    v6.4s, v6.4s, v20.4s    // ty1
    fmul    v16.4s, v16.4s, v20.4s  // ty2
    fminnm  v25.4s, v6.4s, v16.4s   // tmin_y
    fmaxnm  v26.4s, v6.4s, v16.4s   // tmax_y

    fmaxnm  v23.4s, v23.4s, v25.4s  // max(tmin_x, tmin_y)
    fminnm  v24.4s, v24.4s, v26.4s  // min(tmax_x, tmax_y)
    fmaxnm  v23.4s, v23.4s, v22.4s  // t_enter = max(t_enter, 0.0f)
    fminnm  v24.4s, v24.4s, v21.4s  // t_exit  = min(t_exit, t_max)

    cbz     x4, 1f
    str     q23, [x4]
1:
    fcmge   v25.4s, v24.4s, v23.4s  // hit = (t_exit >= t_enter)

    movz    x9, #1
    movk    x9, #2, lsl #32
    movz    x10, #4
    movk    x10, #8, lsl #32
    fmov    d26, x9
    ins     v26.d[1], x10
    and     v25.16b, v25.16b, v26.16b
    addv    s25, v25.4s
    fmov    w0, s25
    ret

.Lbvh_ray_zero:
    mov     w0, #0
    ret


// =========================================================================
// 23. size_t mf_asm_lttb_bucket_f32(const float *xs, const float *ys, size_t n,
//                                   float ax, float ay, float avg_x, float avg_y)
//     4-wide NEON LTTB bucket max-triangle-area index finder:
//       area2 = fabsf((ax - avg_x)*(y - ay) - (ax - x)*(avg_y - ay))
//     Deterministic tie-breaking (lowest index wins), NaN-skipping.
//     Args: x0=xs, x1=ys, x2=n, s0=ax, s1=ay, s2=avg_x, s3=avg_y -> Returns x0=idx.
// =========================================================================
.globl _mf_asm_lttb_bucket_f32
.align 4
_mf_asm_lttb_bucket_f32:
    cbz     x0, .Llttb_zero
    cbz     x1, .Llttb_zero
    cmp     x2, #1
    b.ls    .Llttb_zero

    fsub    s4, s0, s2              // dx = ax - avg_x
    fsub    s5, s3, s1              // dy = avg_y - ay
    dup     v16.4s, v4.s[0]         // v16 = dx
    dup     v17.4s, v5.s[0]         // v17 = dy
    dup     v18.4s, v0.s[0]         // v18 = ax
    dup     v19.4s, v1.s[0]         // v19 = ay

    // v20 = best_area (-1.0f), v21 = best_idx (0), v22 = cur_idx ({0,1,2,3}), v23 = {4,4,4,4}
    fmov    v20.4s, #-1.0
    movi    v21.4s, #0
    movz    x9, #0
    movk    x9, #1, lsl #32
    movz    x10, #2
    movk    x10, #3, lsl #32
    fmov    d22, x9
    ins     v22.d[1], x10
    movi    v23.4s, #4

    mov     x5, #0                  // scalar start index
    cmp     x2, #4
    b.lo    .Llttb_init_scalar

.Llttb_loop4:
    ldr     q0, [x0], #16           // x
    ldr     q1, [x1], #16           // y
    fsub    v1.4s, v1.4s, v19.4s    // y - ay
    fsub    v0.4s, v18.4s, v0.4s    // ax - x
    fmul    v1.4s, v1.4s, v16.4s    // dx * (y - ay)
    fmls    v1.4s, v0.4s, v17.4s    // dx*(y - ay) - (ax - x)*dy
    fabs    v1.4s, v1.4s            // area2
    fcmgt   v2.4s, v1.4s, v20.4s    // mask = area2 > best_area (false if NaN)
    bit     v20.16b, v1.16b, v2.16b
    bit     v21.16b, v22.16b, v2.16b
    add     v22.4s, v22.4s, v23.4s
    add     x5, x5, #4
    sub     x2, x2, #4
    cmp     x2, #4
    b.hs    .Llttb_loop4

    // Horizontal reduction across 4 lanes with deterministic lowest-index tie-break
    fmov    s6, s20                 // best_a = lane 0
    umov    w6, v21.s[0]            // x6 = best_idx (zero-extended)

    // Lane 1
    mov     s7, v20.s[1]
    umov    w9, v21.s[1]
    fcmp    s7, s6
    b.gt    1f
    b.ne    2f
    cmp     w9, w6
    b.hs    2f
1:
    fmov    s6, s7
    mov     x6, x9
2:
    // Lane 2
    mov     s7, v20.s[2]
    umov    w9, v21.s[2]
    fcmp    s7, s6
    b.gt    3f
    b.ne    4f
    cmp     w9, w6
    b.hs    4f
3:
    fmov    s6, s7
    mov     x6, x9
4:
    // Lane 3
    mov     s7, v20.s[3]
    umov    w9, v21.s[3]
    fcmp    s7, s6
    b.gt    5f
    b.ne    6f
    cmp     w9, w6
    b.hs    6f
5:
    fmov    s6, s7
    mov     x6, x9
6:
    b       .Llttb_tail_check

.Llttb_init_scalar:
    fmov    s6, #-1.0
    mov     x6, #0

.Llttb_tail_check:
    cbz     x2, .Llttb_done

.Llttb_scalar:
    ldr     s0, [x0], #4
    ldr     s1, [x1], #4
    fsub    s1, s1, s19             // y - ay
    fsub    s0, s18, s0             // ax - x
    fmul    s1, s1, s16             // dx * (y - ay)
    fmsub   s1, s0, s17, s1         // s1 - s0 * s17 = dx*(y - ay) - (ax - x)*dy
    fabs    s1, s1
    fcmp    s1, s6
    b.le    7f
    fmov    s6, s1
    mov     x6, x5
7:
    add     x5, x5, #1
    subs    x2, x2, #1
    b.ne    .Llttb_scalar

.Llttb_done:
    mov     x0, x6
    ret

.Llttb_zero:
    mov     x0, #0
    ret


// =========================================================================
// 24. void mf_asm_mul_f32(float *dst, const float *a, const float *b, size_t n)
//     4x unrolled (16 f32/iter) NEON elementwise multiply + 4-wide + scalar tail.
//     In-place safe (dst==a, dst==b, dst==a==b).
//     Args: x0=dst, x1=a, x2=b, x3=n
// =========================================================================
.globl _mf_asm_mul_f32
.align 4
_mf_asm_mul_f32:
    cbz     x0, .Lmul_ret
    cbz     x1, .Lmul_ret
    cbz     x2, .Lmul_ret
    cbz     x3, .Lmul_ret

    cmp     x3, #16
    b.lo    .Lmul_vec4

.Lmul_loop16:
    ldp     q0, q1, [x1], #32
    ldp     q2, q3, [x1], #32
    ldp     q4, q5, [x2], #32
    ldp     q6, q7, [x2], #32
    fmul    v0.4s, v0.4s, v4.4s
    fmul    v1.4s, v1.4s, v5.4s
    fmul    v2.4s, v2.4s, v6.4s
    fmul    v3.4s, v3.4s, v7.4s
    stp     q0, q1, [x0], #32
    stp     q2, q3, [x0], #32
    sub     x3, x3, #16
    cmp     x3, #16
    b.hs    .Lmul_loop16

.Lmul_vec4:
    cmp     x3, #4
    b.lo    .Lmul_scalar

.Lmul_loop4:
    ldr     q0, [x1], #16
    ldr     q1, [x2], #16
    fmul    v0.4s, v0.4s, v1.4s
    str     q0, [x0], #16
    sub     x3, x3, #4
    cmp     x3, #4
    b.hs    .Lmul_loop4

.Lmul_scalar:
    cbz     x3, .Lmul_ret

.Lmul_loop1:
    ldr     s0, [x1], #4
    ldr     s1, [x2], #4
    fmul    s0, s0, s1
    str     s0, [x0], #4
    subs    x3, x3, #1
    b.ne    .Lmul_loop1

.Lmul_ret:
    ret


// =========================================================================
// 25. void mf_asm_stereo_gain_pan_f32(float *out_l, float *out_r,
//                                     const float *in_mono, size_t n,
//                                     float gain_l, float gain_r)
//     4x unrolled (16 f32/iter) NEON FMA mono-to-stereo pan mix:
//       out_l[i] += in_mono[i] * gain_l;
//       out_r[i] += in_mono[i] * gain_r;
//     Args: x0=out_l, x1=out_r, x2=in_mono, x3=n, s0=gain_l, s1=gain_r
// =========================================================================
.globl _mf_asm_stereo_gain_pan_f32
.align 4
_mf_asm_stereo_gain_pan_f32:
    cbz     x0, .Lpan_ret
    cbz     x1, .Lpan_ret
    cbz     x2, .Lpan_ret
    cbz     x3, .Lpan_ret

    dup     v16.4s, v0.s[0]         // gain_l
    dup     v17.4s, v1.s[0]         // gain_r

    cmp     x3, #16
    b.lo    .Lpan_vec4

.Lpan_loop16:
    ldp     q0, q1, [x2]
    ldp     q2, q3, [x2, #32]
    add     x2, x2, #64
    ldp     q4, q5, [x0]
    ldp     q6, q7, [x0, #32]
    ldp     q18, q19, [x1]
    ldp     q20, q21, [x1, #32]
    fmla    v4.4s, v0.4s, v16.4s
    fmla    v5.4s, v1.4s, v16.4s
    fmla    v6.4s, v2.4s, v16.4s
    fmla    v7.4s, v3.4s, v16.4s
    fmla    v18.4s, v0.4s, v17.4s
    fmla    v19.4s, v1.4s, v17.4s
    fmla    v20.4s, v2.4s, v17.4s
    fmla    v21.4s, v3.4s, v17.4s
    stp     q4, q5, [x0]
    stp     q6, q7, [x0, #32]
    add     x0, x0, #64
    stp     q18, q19, [x1]
    stp     q20, q21, [x1, #32]
    add     x1, x1, #64
    sub     x3, x3, #16
    cmp     x3, #16
    b.hs    .Lpan_loop16

.Lpan_vec4:
    cmp     x3, #4
    b.lo    .Lpan_scalar

.Lpan_loop4:
    ldr     q0, [x2], #16
    ldr     q4, [x0]
    ldr     q18, [x1]
    fmla    v4.4s, v0.4s, v16.4s
    fmla    v18.4s, v0.4s, v17.4s
    str     q4, [x0], #16
    str     q18, [x1], #16
    sub     x3, x3, #4
    cmp     x3, #4
    b.hs    .Lpan_loop4

.Lpan_scalar:
    cbz     x3, .Lpan_ret

.Lpan_loop1:
    ldr     s0, [x2], #4
    ldr     s4, [x0]
    ldr     s18, [x1]
    fmadd   s4, s0, s16, s4
    fmadd   s18, s0, s17, s18
    str     s4, [x0], #4
    str     s18, [x1], #4
    subs    x3, x3, #1
    b.ne    .Lpan_loop1

.Lpan_ret:
    ret


// =========================================================================
// 26. void mf_asm_tanh_approx_f32(float *dst, const float *src, size_t n)
//     8/4-wide NEON Pade [3/2] tanh approximation:
//       x_c = clamp(x, -3, 3)  (NaN propagates via fmax/fmin; +/-Inf -> +/-1)
//       dst = x_c * (27 + x_c^2) / (27 + 9 * x_c^2)
//     In-place safe (dst == src).
//     Args: x0=dst, x1=src, x2=n
// =========================================================================
.globl _mf_asm_tanh_approx_f32
.align 4
_mf_asm_tanh_approx_f32:
    cbz     x0, .Ltanh_ret
    cbz     x1, .Ltanh_ret
    cbz     x2, .Ltanh_ret

    fmov    v16.4s, #3.0
    fmov    v17.4s, #-3.0
    fmov    v18.4s, #27.0
    fmov    v19.4s, #9.0

    cmp     x2, #8
    b.lo    .Ltanh_vec4

.Ltanh_loop8:
    ldp     q0, q1, [x1], #32
    fmax    v0.4s, v0.4s, v17.4s
    fmax    v1.4s, v1.4s, v17.4s
    fmin    v0.4s, v0.4s, v16.4s
    fmin    v1.4s, v1.4s, v16.4s
    fmul    v2.4s, v0.4s, v0.4s     // x0^2
    fmul    v3.4s, v1.4s, v1.4s     // x1^2
    fadd    v4.4s, v2.4s, v18.4s    // 27 + x0^2
    fadd    v5.4s, v3.4s, v18.4s    // 27 + x1^2
    mov     v6.16b, v18.16b
    mov     v7.16b, v18.16b
    fmla    v6.4s, v2.4s, v19.4s    // 27 + 9*x0^2
    fmla    v7.4s, v3.4s, v19.4s    // 27 + 9*x1^2
    fmul    v4.4s, v0.4s, v4.4s     // x0*(27 + x0^2)
    fmul    v5.4s, v1.4s, v5.4s     // x1*(27 + x1^2)
    fdiv    v0.4s, v4.4s, v6.4s
    fdiv    v1.4s, v5.4s, v7.4s
    stp     q0, q1, [x0], #32
    sub     x2, x2, #8
    cmp     x2, #8
    b.hs    .Ltanh_loop8

.Ltanh_vec4:
    cmp     x2, #4
    b.lo    .Ltanh_scalar

    ldr     q0, [x1], #16
    fmax    v0.4s, v0.4s, v17.4s
    fmin    v0.4s, v0.4s, v16.4s
    fmul    v2.4s, v0.4s, v0.4s
    fadd    v4.4s, v2.4s, v18.4s
    mov     v6.16b, v18.16b
    fmla    v6.4s, v2.4s, v19.4s
    fmul    v4.4s, v0.4s, v4.4s
    fdiv    v0.4s, v4.4s, v6.4s
    str     q0, [x0], #16
    sub     x2, x2, #4

.Ltanh_scalar:
    cbz     x2, .Ltanh_ret

.Ltanh_loop1:
    ldr     s0, [x1], #4
    fmax    s0, s0, s17
    fmin    s0, s0, s16
    fmul    s2, s0, s0
    fadd    s4, s2, s18
    fmadd   s6, s2, s19, s18
    fmul    s4, s0, s4
    fdiv    s0, s4, s6
    str     s0, [x0], #4
    subs    x2, x2, #1
    b.ne    .Ltanh_loop1

.Ltanh_ret:
    ret


// =========================================================================
// 27. void mf_asm_srgb_to_linear_f32(float *dst, const float *src, size_t n)
//     8/4-wide NEON IEC 61966-2-1 sRGB -> linear transfer curve:
//       - Sanitizes NaN/Inf -> 0.0f, clamps input to [0, 1]
//       - Linear toe: x <= 0.04045 -> x * (1 / 12.92)
//       - Curve (0.04045, 1]: degree-5 minimax polynomial (max abs error 2.1e-5)
//       - Output clamped to [0, 1] (exact 0.0 at 0.0 and 1.0 at 1.0)
//     In-place safe (dst == src).
//     Args: x0=dst, x1=src, x2=n
// =========================================================================
.globl _mf_asm_srgb_to_linear_f32
.align 4
_mf_asm_srgb_to_linear_f32:
    cbz     x0, .Lsrgb_ret
    cbz     x1, .Lsrgb_ret
    cbz     x2, .Lsrgb_ret

    movz    w9, #0xffff
    movk    w9, #0x7f7f, lsl #16
    dup     v16.4s, w9              // FLT_MAX
    movi    v17.4s, #0              // 0.0f
    fmov    v18.4s, #1.0            // 1.0f

    movz    w9, #0xaee6
    movk    w9, #0x3d25, lsl #16
    dup     v19.4s, w9              // 0.04045f

    movz    w9, #0x8391
    movk    w9, #0x3d9e, lsl #16
    dup     v20.4s, w9              // 1.0f / 12.92f

    movz    w9, #0x8541
    movk    w9, #0x3a84, lsl #16
    dup     v21.4s, w9              // c0 = 0.00101105135f

    movz    w9, #0xf1ad
    movk    w9, #0x3cf6, lsl #16
    dup     v22.4s, w9              // c1 = 0.0301445369f

    movz    w9, #0xf60b
    movk    w9, #0x3f09, lsl #16
    dup     v23.4s, w9              // c2 = 0.538910568f

    movz    w9, #0x7cc4
    movk    w9, #0x3f1c, lsl #16
    dup     v24.4s, w9              // c3 = 0.611278772f

    movz    w9, #0xdb7a
    movk    w9, #0xbe76, lsl #16
    dup     v25.4s, w9              // c4 = -0.241071612f

    movz    w9, #0xba34
    movk    w9, #0x3d74, lsl #16
    dup     v26.4s, w9              // c5 = 0.0597478896f

    cmp     x2, #8
    b.lo    .Lsrgb_vec4

.Lsrgb_loop8:
    ldp     q0, q1, [x1], #32
    facge   v2.4s, v16.4s, v0.4s
    facge   v3.4s, v16.4s, v1.4s
    and     v0.16b, v0.16b, v2.16b
    and     v1.16b, v1.16b, v3.16b
    fmaxnm  v0.4s, v0.4s, v17.4s
    fmaxnm  v1.4s, v1.4s, v17.4s
    fminnm  v0.4s, v0.4s, v18.4s
    fminnm  v1.4s, v1.4s, v18.4s

    fmul    v2.4s, v0.4s, v20.4s    // toe0
    fmul    v3.4s, v1.4s, v20.4s    // toe1

    mov     v4.16b, v25.16b
    mov     v5.16b, v25.16b
    fmla    v4.4s, v0.4s, v26.4s    // c5*x + c4
    fmla    v5.4s, v1.4s, v26.4s

    mov     v6.16b, v24.16b
    mov     v7.16b, v24.16b
    fmla    v6.4s, v4.4s, v0.4s     // *x + c3
    fmla    v7.4s, v5.4s, v1.4s

    mov     v4.16b, v23.16b
    mov     v5.16b, v23.16b
    fmla    v4.4s, v6.4s, v0.4s     // *x + c2
    fmla    v5.4s, v7.4s, v1.4s

    mov     v6.16b, v22.16b
    mov     v7.16b, v22.16b
    fmla    v6.4s, v4.4s, v0.4s     // *x + c1
    fmla    v7.4s, v5.4s, v1.4s

    mov     v4.16b, v21.16b
    mov     v5.16b, v21.16b
    fmla    v4.4s, v6.4s, v0.4s     // *x + c0
    fmla    v5.4s, v7.4s, v1.4s

    fcmge   v6.4s, v19.4s, v0.4s    // 0.04045 >= x
    fcmge   v7.4s, v19.4s, v1.4s
    bsl     v6.16b, v2.16b, v4.16b
    bsl     v7.16b, v3.16b, v5.16b
    fmaxnm  v6.4s, v6.4s, v17.4s
    fmaxnm  v7.4s, v7.4s, v17.4s
    fminnm  v6.4s, v6.4s, v18.4s
    fminnm  v7.4s, v7.4s, v18.4s
    stp     q6, q7, [x0], #32
    sub     x2, x2, #8
    cmp     x2, #8
    b.hs    .Lsrgb_loop8

.Lsrgb_vec4:
    cmp     x2, #4
    b.lo    .Lsrgb_scalar

    ldr     q0, [x1], #16
    facge   v2.4s, v16.4s, v0.4s
    and     v0.16b, v0.16b, v2.16b
    fmaxnm  v0.4s, v0.4s, v17.4s
    fminnm  v0.4s, v0.4s, v18.4s
    fmul    v2.4s, v0.4s, v20.4s
    mov     v4.16b, v25.16b
    fmla    v4.4s, v0.4s, v26.4s
    mov     v6.16b, v24.16b
    fmla    v6.4s, v4.4s, v0.4s
    mov     v4.16b, v23.16b
    fmla    v4.4s, v6.4s, v0.4s
    mov     v6.16b, v22.16b
    fmla    v6.4s, v4.4s, v0.4s
    mov     v4.16b, v21.16b
    fmla    v4.4s, v6.4s, v0.4s
    fcmge   v6.4s, v19.4s, v0.4s
    bsl     v6.16b, v2.16b, v4.16b
    fmaxnm  v6.4s, v6.4s, v17.4s
    fminnm  v6.4s, v6.4s, v18.4s
    str     q6, [x0], #16
    sub     x2, x2, #4

.Lsrgb_scalar:
    cbz     x2, .Lsrgb_ret

.Lsrgb_loop1:
    ldr     s0, [x1], #4
    fabs    s1, s0
    fcmp    s1, s16
    fcsel   s0, s17, s0, hi
    fmaxnm  s0, s0, s17
    fminnm  s0, s0, s18
    fcmp    s0, s19
    b.gt    1f
    fmul    s0, s0, s20
    b       2f
1:
    fmadd   s4, s0, s26, s25
    fmadd   s4, s4, s0, s24
    fmadd   s4, s4, s0, s23
    fmadd   s4, s4, s0, s22
    fmadd   s0, s4, s0, s21
    fmaxnm  s0, s0, s17
    fminnm  s0, s0, s18
2:
    str     s0, [x0], #4
    subs    x2, x2, #1
    b.ne    .Lsrgb_loop1

.Lsrgb_ret:
    ret
