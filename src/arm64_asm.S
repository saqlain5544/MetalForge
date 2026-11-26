// =========================================================================
// MetalForge v5.0 — Hand-Tuned Apple Silicon ARM64 NEON Assembly Kernels
// Darwin Mach-O arm64 ABI, .align 4, strict AAPCS64 callee-saved discipline
// (Pure leaf functions: only caller-saved x0-x15, v0-v7, v16-v31 touched;
//  never touches x18 [Darwin platform reg], x19-x28, or d8-d15.)
// =========================================================================

.section __TEXT,__text,regular,pure_instructions

// =========================================================================
// 1. bool mf_asm_minmax_f32(const float *data, size_t count,
//                           float *out_min, float *out_max)
//    4x unrolled 16-float/iter ldp q0,q1 + fminnm/fmaxnm (IEEE 754-2008
//    NaN-ignoring min/max) + horizontal fminnmv/fmaxnmv + scalar tail.
//    Returns true (1) if at least one non-NaN element exists, else false (0).
// =========================================================================
.globl _mf_asm_minmax_f32
.align 4
_mf_asm_minmax_f32:
    cbz     x0, .Lminmax_false
    cbz     x1, .Lminmax_false

    // Broadcast canonical quiet NaN (0x7FC00000) into 4 min + 4 max accumulators.
    // IEEE 754-2008 fminnm/fmaxnm ignores NaN operands, so any non-NaN value
    // replaces qNaN cleanly; if all inputs are NaN, the result stays qNaN.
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
    fminnm  s0, s0, s2
    fmaxnm  s1, s1, s2
    subs    x1, x1, #1
    b.ne    .Lminmax_scalar

.Lminmax_done:
    // If result is still NaN (all inputs were NaN), return false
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
//    4-accumulator NEON fmla v.4s loop (16 floats/iter) hiding Apple Silicon
//    FMA pipeline latency + faddp horizontal reduction + scalar fmadd tail.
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

    cmp     x2, #16
    b.lo    .Ldot_vec4

.Ldot_loop16:
    ldp     q0, q1, [x0], #32
    ldp     q2, q3, [x1], #32
    fmla    v16.4s, v0.4s, v2.4s
    fmla    v17.4s, v1.4s, v3.4s
    ldp     q4, q5, [x0], #32
    ldp     q6, q7, [x1], #32
    fmla    v18.4s, v4.4s, v6.4s
    fmla    v19.4s, v5.4s, v7.4s
    sub     x2, x2, #16
    cmp     x2, #16
    b.hs    .Ldot_loop16

    fadd    v16.4s, v16.4s, v17.4s
    fadd    v18.4s, v18.4s, v19.4s
    fadd    v16.4s, v16.4s, v18.4s

.Ldot_vec4:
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
//    64-byte/iter ldp q0,q1 + ldp q2,q3 + orr + umaxv high-bit check (< 0x80)
//    with 16-byte and 1-byte tails. Returns true (1) if len==0 or ptr==NULL.
// =========================================================================
.globl _mf_asm_is_ascii
.align 4
_mf_asm_is_ascii:
    cbz     x1, .Lascii_true
    cbz     x0, .Lascii_true

    cmp     x1, #64
    b.lo    .Lascii_vec16

.Lascii_loop64:
    ldp     q0, q1, [x0], #32
    ldp     q2, q3, [x0], #32
    orr     v0.16b, v0.16b, v1.16b
    orr     v2.16b, v2.16b, v3.16b
    orr     v0.16b, v0.16b, v2.16b
    umaxv   b0, v0.16b
    umov    w9, v0.b[0]
    tbnz    w9, #7, .Lascii_false
    sub     x1, x1, #64
    cmp     x1, #64
    b.hs    .Lascii_loop64

.Lascii_vec16:
    cmp     x1, #16
    b.lo    .Lascii_scalar

.Lascii_loop16:
    ldr     q0, [x0], #16
    umaxv   b0, v0.16b
    umov    w9, v0.b[0]
    tbnz    w9, #7, .Lascii_false
    sub     x1, x1, #16
    cmp     x1, #16
    b.hs    .Lascii_loop16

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
//    4-wide NEON SoA AABB frustum culling (fadd, fcmgt, and, xtn narrow &
//    store 4 bytes/iter) + scalar tail. Returns visible rect count.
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
    movi    v21.4s, #1              // mask to 0/1 per lane
    mov     x6, #0                  // visible_total = 0

    cmp     x4, #4
    b.lo    .Lcull_scalar

.Lcull_loop4:
    ldr     q0, [x0], #16           // vx
    ldr     q1, [x1], #16           // vy
    ldr     q2, [x2], #16           // vw
    ldr     q3, [x3], #16           // vh
    fadd    v4.4s, v0.4s, v2.4s     // vx2 = vx + vw
    fadd    v5.4s, v1.4s, v3.4s     // vy2 = vy + vh
    fcmgt   v6.4s, v2.4s, #0.0      // vw > 0.0
    fcmgt   v7.4s, v3.4s, #0.0      // vh > 0.0
    and     v6.16b, v6.16b, v7.16b
    fcmgt   v7.4s, v4.4s, v16.4s    // vx2 > cx0
    and     v6.16b, v6.16b, v7.16b
    fcmgt   v7.4s, v18.4s, v0.4s    // cx1 > vx
    and     v6.16b, v6.16b, v7.16b
    fcmgt   v7.4s, v5.4s, v17.4s    // vy2 > cy0
    and     v6.16b, v6.16b, v7.16b
    fcmgt   v7.4s, v19.4s, v1.4s    // cy1 > vy
    and     v6.16b, v6.16b, v7.16b
    and     v6.16b, v6.16b, v21.16b // 0 or 1 per lane
    addv    s7, v6.4s               // horizontal sum of 4 u32 flags
    umov    w10, v7.s[0]
    add     x6, x6, x10
    cbz     x5, 1f
    xtn     v6.4h, v6.4s            // 4x u32 -> 4x u16 (upper 4x u16 zeroed)
    xtn     v6.8b, v6.8h            // 8x u16 -> 8x u8 (lower 4 bytes = vis[0..3])
    str     s6, [x5], #4            // store 4 visibility bytes at once
1:
    sub     x4, x4, #4
    cmp     x4, #4
    b.hs    .Lcull_loop4

.Lcull_scalar:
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
    cbz     x5, 2f
    strb    w10, [x5], #1
2:
    subs    x4, x4, #1
    b.ne    .Lcull_scalar_loop

.Lcull_done:
    mov     x0, x6
    ret

.Lcull_empty:
    cbz     x5, .Lcull_ret_zero
.Lcull_zero_loop:
    strb    wzr, [x5], #1
    subs    x4, x4, #1
    b.ne    .Lcull_zero_loop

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
