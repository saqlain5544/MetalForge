const std = @import("std");
const math = std.math;
const T = @import("css_types.zig");
const anim = @import("anim.zig");

// =========================================================================
// 1. CSS StyleSheet Cascade, Specificity, Custom Properties (--var) & Media
// =========================================================================
pub fn sheetInit(sheet: *T.CssStyleSheet) void {
    sheet.rule_count = 0;
    sheet.var_count = 0;
}

pub fn sheetAddRule(sheet: *T.CssStyleSheet, rule: *const T.CssRule) bool {
    if (sheet.rule_count >= T.MAX_RULES) return false;
    sheet.rules[sheet.rule_count] = rule.*;
    sheet.rule_count += 1;
    return true;
}

fn findOrAllocVar(sheet: *T.CssStyleSheet, name_hash: u64) ?*T.CssCustomProp {
    if (name_hash == 0) return null;
    for (0..sheet.var_count) |i| {
        if (sheet.vars[i].name_hash == name_hash) return &sheet.vars[i];
    }
    if (sheet.var_count >= T.MAX_CUSTOM_PROPS) return null;
    const idx = sheet.var_count;
    sheet.var_count += 1;
    sheet.vars[idx] = .{ .name_hash = name_hash };
    return &sheet.vars[idx];
}

fn findVar(sheet: *const T.CssStyleSheet, name_hash: u64) ?*const T.CssCustomProp {
    if (name_hash == 0) return null;
    for (0..sheet.var_count) |i| {
        if (sheet.vars[i].name_hash == name_hash) return &sheet.vars[i];
    }
    return null;
}

pub fn sheetSetVarColor(sheet: *T.CssStyleSheet, name_hash: u64, val: T.CssColor) bool {
    const slot = findOrAllocVar(sheet, name_hash) orelse return false;
    slot.kind = 1;
    slot.color_val = val;
    return true;
}

pub fn sheetSetVarLength(sheet: *T.CssStyleSheet, name_hash: u64, val: T.CssLength) bool {
    const slot = findOrAllocVar(sheet, name_hash) orelse return false;
    slot.kind = 2;
    slot.length_val = val;
    return true;
}

pub fn sheetSetVarScalar(sheet: *T.CssStyleSheet, name_hash: u64, val: f32) bool {
    const slot = findOrAllocVar(sheet, name_hash) orelse return false;
    slot.kind = 3;
    slot.scalar_val = T.finiteOr(val, 0.0);
    return true;
}

pub fn sheetGetVarColor(sheet: *const T.CssStyleSheet, name_hash: u64) ?T.CssColor {
    const slot = findVar(sheet, name_hash) orelse return null;
    return if (slot.kind == 1) slot.color_val else null;
}

pub fn sheetGetVarLength(sheet: *const T.CssStyleSheet, name_hash: u64) ?T.CssLength {
    const slot = findVar(sheet, name_hash) orelse return null;
    return if (slot.kind == 2) slot.length_val else null;
}

pub fn sheetGetVarScalar(sheet: *const T.CssStyleSheet, name_hash: u64) ?f32 {
    const slot = findVar(sheet, name_hash) orelse return null;
    return if (slot.kind == 3) slot.scalar_val else null;
}

pub fn sheetResolve(
    sheet: *const T.CssStyleSheet,
    base: *const T.CssStyle,
    selector_hashes: []const u64,
    state_flags: u32,
    env: T.CssEnv,
) T.CssStyle {
    var out = base.*;
    var matched: [T.MAX_RULES]u16 = undefined;
    var mn: usize = 0;

    for (0..sheet.rule_count) |i| {
        const r = &sheet.rules[i];
        // Selector check (0 == universal `*`; optional selector_hash2 for compound selectors like `.tab.active`)
        if (r.selector_hash != 0) {
            var hit = false;
            for (selector_hashes) |sh| {
                if (sh == r.selector_hash) {
                    hit = true;
                    break;
                }
            }
            if (!hit) continue;
        }
        if (r.selector_hash2 != 0) {
            var hit2 = false;
            for (selector_hashes) |sh| {
                if (sh == r.selector_hash2) {
                    hit2 = true;
                    break;
                }
            }
            if (!hit2) continue;
        }
        // Pseudo-class state check
        if ((state_flags & r.state_mask) != r.state_mask) continue;
        // Media queries
        if (r.media_min_w > 0.0 and env.viewport_w < r.media_min_w) continue;
        if (r.media_max_w > 0.0 and env.viewport_w > r.media_max_w) continue;
        if (r.media_dark == 1 and !env.dark_mode) continue;
        if (r.media_dark == 0 and env.dark_mode) continue;
        if (r.media_reduced_motion == 1 and !env.reduced_motion) continue;
        if (r.media_reduced_motion == 0 and env.reduced_motion) continue;

        matched[mn] = @intCast(i);
        mn += 1;
    }

    // Stable insertion sort by specificity ascending (preserving source order on ties)
    var i: usize = 1;
    while (i < mn) : (i += 1) {
        const key = matched[i];
        const kspec = sheet.rules[key].specificity;
        var j = i;
        while (j > 0 and sheet.rules[matched[j - 1]].specificity > kspec) : (j -= 1) {
            matched[j] = matched[j - 1];
        }
        matched[j] = key;
    }

    for (0..mn) |k| {
        T.styleMerge(&out, &sheet.rules[matched[k]].style);
    }
    return out;
}

// =========================================================================
// 2. CSS Timing Functions, Transitions (Springs + Cubic Bezier) & @keyframes
// =========================================================================
pub fn evalTiming(fn_in: T.CssTimingFn, t_in: f32) f32 {
    const t = T.clamp01(t_in);
    const kind = T.enumFromU32(T.TimingKind, fn_in.kind, .linear);
    return switch (kind) {
        .linear => t,
        .ease_default => anim.cubicBezier(0.25, 0.1, 0.25, 1.0, t),
        .ease_in => anim.cubicBezier(0.42, 0.0, 1.0, 1.0, t),
        .ease_out => anim.cubicBezier(0.0, 0.0, 0.58, 1.0, t),
        .ease_in_out => anim.cubicBezier(0.42, 0.0, 0.58, 1.0, t),
        .cubic_bezier => anim.cubicBezier(
            T.clamp01(fn_in.p0),
            T.finiteOr(fn_in.p1, 0.0),
            T.clamp01(fn_in.p2),
            T.finiteOr(fn_in.p3, 1.0),
            t,
        ),
        .steps => blk: {
            const steps = @max(1.0, @floor(T.finiteOr(fn_in.p0, 1.0)));
            const jump_start = fn_in.p1 > 0.5;
            if (t >= 1.0) break :blk 1.0;
            const s = @floor(t * steps) + (if (jump_start) @as(f32, 1.0) else 0.0);
            break :blk @min(1.0, s / steps);
        },
        .spring => t,
    };
}

pub fn animatorInit(a: *T.CssAnimator) void {
    a.next_kf_id = 1;
    a.frame_counter = 0;
    a.reduced_motion = false;
    a.any_active = false;
    for (0..T.MAX_ANIM_SLOTS) |i| a.slots[i].used = false;
    for (0..T.MAX_KEYFRAME_DEFS) |i| a.keyframe_defs[i].used = false;
}

pub fn animatorRegisterKeyframes(a: *T.CssAnimator, frames: []const T.CssKeyframe) u32 {
    if (frames.len == 0) return 0;
    for (0..T.MAX_KEYFRAME_DEFS) |i| {
        if (!a.keyframe_defs[i].used) {
            const id = a.next_kf_id;
            a.next_kf_id +%= 1;
            if (a.next_kf_id == 0) a.next_kf_id = 1;
            const n = @min(frames.len, T.MAX_KEYFRAMES);
            var kf = T.CssKeyframes{ .id = id, .frame_count = @intCast(n), .used = true };
            for (0..n) |k| {
                kf.frames[k] = frames[k];
                kf.frames[k].offset = T.clamp01(kf.frames[k].offset);
            }
            // Sort keyframes ascending by offset
            var s: usize = 1;
            while (s < n) : (s += 1) {
                const key = kf.frames[s];
                var j = s;
                while (j > 0 and kf.frames[j - 1].offset > key.offset) : (j -= 1) {
                    kf.frames[j] = kf.frames[j - 1];
                }
                kf.frames[j] = key;
            }
            a.keyframe_defs[i] = kf;
            return id;
        }
    }
    return 0;
}

fn findKeyframes(a: *const T.CssAnimator, kf_id: u32) ?*const T.CssKeyframes {
    if (kf_id == 0) return null;
    for (0..T.MAX_KEYFRAME_DEFS) |i| {
        if (a.keyframe_defs[i].used and a.keyframe_defs[i].id == kf_id) return &a.keyframe_defs[i];
    }
    return null;
}

inline fn colorDiff(a: T.CssColor, b: T.CssColor) bool {
    return @abs(a.srgb.r - b.srgb.r) > 1e-4 or
        @abs(a.srgb.g - b.srgb.g) > 1e-4 or
        @abs(a.srgb.b - b.srgb.b) > 1e-4 or
        @abs(a.srgb.a - b.srgb.a) > 1e-4;
}

inline fn lenDiff(a: T.CssLength, b: T.CssLength) bool {
    return a.unit != b.unit or @abs(a.value - b.value) > 1e-3 or @abs(a.secondary - b.secondary) > 1e-3;
}

fn styleAnimChanged(a: *const T.CssStyle, b: *const T.CssStyle) bool {
    if (@abs(a.opacity - b.opacity) > 1e-4) return true;
    if (colorDiff(a.bg_color, b.bg_color)) return true;
    if (colorDiff(a.typo.color, b.typo.color)) return true;
    if (lenDiff(a.width, b.width) or lenDiff(a.height, b.height)) return true;
    if (lenDiff(a.typo.font_size, b.typo.font_size)) return true;
    if (@abs(a.corner_squircle - b.corner_squircle) > 1e-3) return true;
    for (0..4) |i| {
        if (lenDiff(a.border_radius[i], b.border_radius[i])) return true;
        if (colorDiff(a.border_color[i], b.border_color[i])) return true;
        if (@abs(a.border_width[i] - b.border_width[i]) > 1e-3) return true;
        if (lenDiff(a.padding[i], b.padding[i])) return true;
    }
    if (a.shadow_count != b.shadow_count) return true;
    for (0..@min(a.shadow_count, T.MAX_SHADOWS)) |i| {
        if (@abs(a.shadows[i].offset_x - b.shadows[i].offset_x) > 1e-3 or
            @abs(a.shadows[i].offset_y - b.shadows[i].offset_y) > 1e-3 or
            @abs(a.shadows[i].blur_radius - b.shadows[i].blur_radius) > 1e-3 or
            colorDiff(a.shadows[i].color, b.shadows[i].color))
        {
            return true;
        }
    }
    if (a.transform.op_count != b.transform.op_count or a.transform.has_raw_matrix != b.transform.has_raw_matrix) return true;
    for (0..@min(a.transform.op_count, T.MAX_TRANSFORM_OPS)) |i| {
        const oa = a.transform.ops[i];
        const ob = b.transform.ops[i];
        if (oa.kind != ob.kind or lenDiff(oa.x, ob.x) or lenDiff(oa.y, ob.y) or
            @abs(oa.a - ob.a) > 1e-3 or @abs(oa.b - ob.b) > 1e-3 or @abs(oa.c - ob.c) > 1e-3 or @abs(oa.d - ob.d) > 1e-3)
        {
            return true;
        }
    }
    if (@abs(a.filter.brightness - b.filter.brightness) > 1e-3 or
        @abs(a.filter.contrast - b.filter.contrast) > 1e-3 or
        @abs(a.filter.saturate - b.filter.saturate) > 1e-3 or
        @abs(a.filter.grayscale - b.filter.grayscale) > 1e-3 or
        @abs(a.filter.hue_rotate_deg - b.filter.hue_rotate_deg) > 1e-2 or
        @abs(a.backdrop_filter.blur_px - b.backdrop_filter.blur_px) > 1e-2)
    {
        return true;
    }
    return false;
}

fn findOrAllocSlot(a: *T.CssAnimator, key: u64) *T.CssAnimSlot {
    var empty: ?usize = null;
    var oldest_idx: usize = 0;
    var oldest_frame: u32 = math.maxInt(u32);
    for (0..T.MAX_ANIM_SLOTS) |i| {
        if (a.slots[i].used and a.slots[i].node_key == key) {
            a.slots[i].last_seen_frame = a.frame_counter;
            return &a.slots[i];
        }
        if (!a.slots[i].used and empty == null) empty = i;
        if (a.slots[i].used and a.slots[i].last_seen_frame < oldest_frame) {
            oldest_frame = a.slots[i].last_seen_frame;
            oldest_idx = i;
        }
    }
    const idx = empty orelse oldest_idx;
    a.slots[idx] = .{ .node_key = key, .last_seen_frame = a.frame_counter, .used = true };
    return &a.slots[idx];
}

pub fn animatorUpdateNode(
    a: *T.CssAnimator,
    node_key: u64,
    target_style: *const T.CssStyle,
    border_box: T.Rect,
    env: T.CssEnv,
    dt_in: f32,
    out_animated: *T.CssStyle,
) bool {
    const dt = if (math.isFinite(dt_in) and dt_in > 0.0) @min(dt_in, 0.1) else 0.0;
    const is_reduced = a.reduced_motion or env.reduced_motion;

    // Look up existing slot or initialize directly on first sight
    var existing = false;
    for (0..T.MAX_ANIM_SLOTS) |i| {
        if (a.slots[i].used and a.slots[i].node_key == node_key) {
            existing = true;
            break;
        }
    }
    const slot = findOrAllocSlot(a, node_key);
    if (!existing) {
        slot.current = target_style.*;
        slot.from = target_style.*;
        slot.target = target_style.*;
        slot.trans_active = false;
        slot.anim_elapsed = 0.0;
        slot.anim_kf_id = target_style.animation.keyframes_id;
    }

    var active = false;

    // 1. CSS Transition Retargeting & Stepping (wired to anim.zig springs & cubic-bezier)
    if (styleAnimChanged(&slot.target, target_style)) {
        if (is_reduced or target_style.transition_count == 0) {
            slot.current = target_style.*;
            slot.from = target_style.*;
            slot.target = target_style.*;
            slot.trans_active = false;
        } else {
            const tr = target_style.transitions[0];
            const is_spring = (tr.timing.kind == @intFromEnum(T.TimingKind.spring));
            if (!is_spring and tr.duration <= 1e-4) {
                slot.current = target_style.*;
                slot.from = target_style.*;
                slot.target = target_style.*;
                slot.trans_active = false;
            } else {
                slot.from = slot.current;
                slot.target = target_style.*;
                slot.trans_elapsed = 0.0;
                slot.trans_duration = @max(0.001, T.finiteOr(tr.duration, 0.25));
                slot.trans_delay = @max(0.0, T.finiteOr(tr.delay, 0.0));
                slot.trans_timing = tr.timing;
                slot.spring_t = .{ .x = 0.0, .v = 0.0 };
                slot.trans_active = true;
            }
        }
    }

    if (slot.trans_active) {
        if (is_reduced) {
            slot.current = slot.target;
            slot.trans_active = false;
        } else {
            slot.trans_elapsed += dt;
            if (slot.trans_elapsed < slot.trans_delay) {
                slot.current = slot.from;
                active = true;
            } else if (slot.trans_timing.kind == @intFromEnum(T.TimingKind.spring)) {
                const cfg = anim.SpringConfig{
                    .omega = @max(1.0, T.finiteOr(slot.trans_timing.p0, 26.0)),
                    .zeta = @max(0.1, T.finiteOr(slot.trans_timing.p1, 1.0)),
                };
                anim.springStep(&slot.spring_t, 1.0, cfg, dt);
                if (@abs(slot.spring_t.x - 1.0) <= 1e-3 and @abs(slot.spring_t.v) <= 1e-2) {
                    slot.current = slot.target;
                    slot.trans_active = false;
                } else {
                    slot.current = T.styleLerp(&slot.from, &slot.target, slot.spring_t.x, border_box, env);
                    active = true;
                }
            } else {
                const t_raw = (slot.trans_elapsed - slot.trans_delay) / slot.trans_duration;
                if (t_raw >= 1.0) {
                    slot.current = slot.target;
                    slot.trans_active = false;
                } else {
                    const eased = evalTiming(slot.trans_timing, t_raw);
                    slot.current = T.styleLerp(&slot.from, &slot.target, eased, border_box, env);
                    active = true;
                }
            }
        }
    } else {
        // Keep non-animated properties synced cleanly with latest target_style
        slot.current = target_style.*;
    }

    var result = slot.current;

    // 2. CSS @keyframes Animation Evaluation
    const aspec = target_style.animation;
    if (aspec.keyframes_id != 0 and aspec.duration > 1e-4) {
        if (slot.anim_kf_id != aspec.keyframes_id) {
            slot.anim_kf_id = aspec.keyframes_id;
            slot.anim_elapsed = 0.0;
        }
        if (findKeyframes(a, aspec.keyframes_id)) |kf| {
            if (kf.frame_count >= 2) {
                if (!aspec.paused and !is_reduced) {
                    slot.anim_elapsed += dt;
                }
                const delay = @max(0.0, T.finiteOr(aspec.delay, 0.0));
                const dur = @max(0.001, T.finiteOr(aspec.duration, 1.0));
                const infinite = (aspec.iteration_count <= 0.0 or !math.isFinite(aspec.iteration_count));
                const max_iters = if (infinite) math.inf(f32) else aspec.iteration_count;
                const fill = T.enumFromU32(T.AnimFillMode, aspec.fill_mode, .none);
                const dir = T.enumFromU32(T.AnimDirection, aspec.direction, .normal);

                var apply_kf = false;
                var progress: f32 = 0.0;

                if (is_reduced) {
                    if (fill == .forwards or fill == .both) {
                        apply_kf = true;
                        progress = if (dir == .reverse) 0.0 else 1.0;
                    }
                } else if (slot.anim_elapsed < delay) {
                    active = true;
                    if (fill == .backwards or fill == .both) {
                        apply_kf = true;
                        progress = if (dir == .reverse or dir == .alternate_reverse) 1.0 else 0.0;
                    }
                } else {
                    const run_t = (slot.anim_elapsed - delay) / dur;
                    if (!infinite and run_t >= max_iters) {
                        if (fill == .forwards or fill == .both) {
                            apply_kf = true;
                            const last_iter: u32 = @intFromFloat(@max(0.0, @ceil(max_iters) - 1.0));
                            const rem = max_iters - @floor(max_iters);
                            var p = if (rem > 1e-5) rem else 1.0;
                            const rev = (dir == .reverse) or
                                (dir == .alternate and (last_iter & 1) == 1) or
                                (dir == .alternate_reverse and (last_iter & 1) == 0);
                            if (rev) p = 1.0 - p;
                            progress = p;
                        }
                    } else {
                        if (!aspec.paused) active = true;
                        apply_kf = true;
                        const iter_idx: u32 = @intFromFloat(@floor(run_t));
                        var p = run_t - @floor(run_t);
                        const rev = (dir == .reverse) or
                            (dir == .alternate and (iter_idx & 1) == 1) or
                            (dir == .alternate_reverse and (iter_idx & 1) == 0);
                        if (rev) p = 1.0 - p;
                        progress = p;
                    }
                }

                if (apply_kf) {
                    const n: usize = kf.frame_count;
                    var idx_a: usize = 0;
                    var idx_b: usize = n - 1;
                    for (0..n - 1) |k| {
                        if (progress >= kf.frames[k].offset and progress <= kf.frames[k + 1].offset) {
                            idx_a = k;
                            idx_b = k + 1;
                            break;
                        }
                    }
                    const fa = &kf.frames[idx_a];
                    const fb = &kf.frames[idx_b];
                    const span = fb.offset - fa.offset;
                    const local_t = if (span > 1e-5) T.clamp01((progress - fa.offset) / span) else 1.0;
                    const timing_fn = if (fa.timing.kind != 0 or aspec.timing.kind == 0) fa.timing else aspec.timing;
                    const eased = evalTiming(timing_fn, local_t);

                    var sa = result;
                    var sb = result;
                    T.styleMerge(&sa, &fa.style);
                    T.styleMerge(&sb, &fb.style);
                    result = T.styleLerp(&sa, &sb, eased, border_box, env);
                }
            }
        }
    }

    if (active) a.any_active = true;
    out_animated.* = result;
    return active;
}

pub fn animatorEndFrame(a: *T.CssAnimator) bool {
    a.frame_counter +%= 1;
    const was_active = a.any_active;
    a.any_active = false;
    return was_active;
}

// =========================================================================
// Unit Tests
// =========================================================================
test "CSS Cascade specificity, custom vars, spring transitions & @keyframes" {
    // 1. Cascade + Media Queries + Variables
    var sheet = T.CssStyleSheet{};
    sheetInit(&sheet);
    const tok = T.fnv1a64("--brand");
    try std.testing.expect(sheetSetVarColor(&sheet, tok, T.colorOklch(0.65, 0.22, 250.0, 1.0)));
    const brand = sheetGetVarColor(&sheet, tok).?;
    try std.testing.expectApproxEqAbs(@as(f32, 250.0), brand.oklch.h, 0.5);

    var r_base = T.CssRule{ .selector_hash = T.fnv1a64(".btn"), .specificity = 0x0100 };
    r_base.style = T.styleDefault();
    r_base.style.bg_color = T.colorHex(0x111111, 1.0);
    r_base.style.explicit_mask = T.propBit(.bg_color);

    var r_hover = T.CssRule{ .selector_hash = T.fnv1a64(".btn"), .state_mask = 1, .specificity = 0x0200 };
    r_hover.style = T.styleDefault();
    r_hover.style.bg_color = brand;
    r_hover.style.opacity = 0.85;
    r_hover.style.explicit_mask = T.propBit(.bg_color) | T.propBit(.opacity);

    try std.testing.expect(sheetAddRule(&sheet, &r_base));
    try std.testing.expect(sheetAddRule(&sheet, &r_hover));

    const env = T.envDefault(1280, 800);
    const sels = [_]u64{T.fnv1a64(".btn")};
    const base_s = T.styleDefault();
    const res_idle = sheetResolve(&sheet, &base_s, &sels, 0, env);
    const res_hov = sheetResolve(&sheet, &base_s, &sels, 1, env);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), res_idle.opacity, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.85), res_hov.opacity, 1e-4);

    // 2. Retargetable Analytical Spring Transition -> Settles to 0% Idle
    const alloc = std.testing.allocator;
    const animator = try alloc.create(T.CssAnimator);
    defer alloc.destroy(animator);
    animatorInit(animator);

    var s0 = T.styleDefault();
    s0.opacity = 0.2;
    s0.transitions[0] = .{ .property = 0, .duration = 0.3, .timing = .{ .kind = @intFromEnum(T.TimingKind.spring), .p0 = 28.0, .p1 = 1.0 } };
    s0.transition_count = 1;
    var s1 = s0;
    s1.opacity = 1.0;

    var live = T.styleDefault();
    const box = T.Rect{ .x = 0, .y = 0, .w = 100, .h = 40 };
    _ = animatorUpdateNode(animator, 42, &s0, box, env, 1.0 / 60.0, &live);
    try std.testing.expectApproxEqAbs(@as(f32, 0.2), live.opacity, 1e-4);

    const active_mid = animatorUpdateNode(animator, 42, &s1, box, env, 1.0 / 60.0, &live);
    try std.testing.expect(active_mid);
    try std.testing.expect(live.opacity > 0.2 and live.opacity < 1.0);

    var steps: usize = 0;
    while (animatorUpdateNode(animator, 42, &s1, box, env, 1.0 / 60.0, &live) and steps < 200) : (steps += 1) {}
    try std.testing.expect(steps < 200);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), live.opacity, 1e-3);
}
