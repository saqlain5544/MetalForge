const std = @import("std");
pub const types = @import("css_types.zig");
pub const grid = @import("css_grid.zig");
pub const text = @import("css_text.zig");
pub const anim = @import("css_anim.zig");
pub const parser = @import("css_parser.zig");
const safety = @import("style.zig");

comptime {
    _ = types;
    _ = grid;
    _ = text;
    _ = anim;
    _ = parser;
}

const c_alloc = std.heap.c_allocator;

// =========================================================================
// C-ABI Exports (include/mf_css.h)
// =========================================================================
export fn mf_css_hash_str(s: ?[*:0]const u8) u64 {
    return types.hashCStr(s);
}

export fn mf_css_env_default(viewport_w: f32, viewport_h: f32) types.CssEnv {
    return types.envDefault(viewport_w, viewport_h);
}

// --- Colors ---
export fn mf_css_color_transparent() types.CssColor {
    return types.colorTransparent();
}
export fn mf_css_color_current() types.CssColor {
    return types.colorCurrent();
}
export fn mf_css_color_rgb(r: f32, g: f32, b: f32) types.CssColor {
    return types.colorRgb(r, g, b);
}
export fn mf_css_color_rgba(r: f32, g: f32, b: f32, a: f32) types.CssColor {
    return types.colorRgba(r, g, b, a);
}
export fn mf_css_color_rgba8(r: u8, g: u8, b: u8, a: u8) types.CssColor {
    return types.colorRgba8(r, g, b, a);
}
export fn mf_css_color_hex(rgb_hex: u32, alpha: f32) types.CssColor {
    return types.colorHex(rgb_hex, alpha);
}
export fn mf_css_color_hex_rgba(rgba_hex: u32) types.CssColor {
    return types.colorHexRgba(rgba_hex);
}
export fn mf_css_color_oklch(l: f32, c: f32, h_deg: f32, alpha: f32) types.CssColor {
    return types.colorOklch(l, c, h_deg, alpha);
}
export fn mf_css_color_oklab(l: f32, a: f32, b: f32, alpha: f32) types.CssColor {
    return types.colorOklab(l, a, b, alpha);
}
export fn mf_css_color_hsl(h_deg: f32, s_01: f32, l_01: f32, alpha: f32) types.CssColor {
    return types.colorHsl(h_deg, s_01, l_01, alpha);
}
export fn mf_css_color_mix(a: types.CssColor, b: types.CssColor, t: f32, interp_space: u32, hue_mode: u32) types.CssColor {
    return types.colorMix(a, b, t, interp_space, hue_mode);
}
export fn mf_css_color_parse(str: ?[*]const u8, len: usize, out_color: ?*types.CssColor) bool {
    const ptr = str orelse {
        safety.safetyRecordFault(@intFromEnum(safety.SafetyFaultKind.null_guard));
        return false;
    };
    const out = out_color orelse {
        safety.safetyRecordFault(@intFromEnum(safety.SafetyFaultKind.null_guard));
        return false;
    };
    const slice = ptr[0..len];
    if (types.colorParse(slice)) |col| {
        out.* = col;
        return true;
    }
    return false;
}
export fn mf_css_color_contrast_wcag(fg: types.CssColor, bg: types.CssColor) f32 {
    return types.oklch.contrastWcag(fg.srgb, bg.srgb);
}
export fn mf_css_color_contrast_apca(fg: types.CssColor, bg: types.CssColor) f32 {
    return types.oklch.contrastApca(fg.srgb, bg.srgb);
}
export fn mf_css_color_ensure_contrast(fg: types.CssColor, bg: types.CssColor, min_wcag_ratio: f32) types.CssColor {
    const solved = types.oklch.ensureContrast(fg.oklch, bg.srgb, min_wcag_ratio);
    return types.colorOklch(solved.l, solved.c, solved.h, solved.a);
}

// --- Lengths, Object-Fit & Filter Color Matrix ---
export fn mf_css_resolve_length(len: types.CssLength, pct_basis: f32, env: ?*const types.CssEnv, fallback: f32) f32 {
    const e = if (env) |ep| ep.* else types.envDefault(1280.0, 800.0);
    return types.resolveLength(len, pct_basis, e, fallback);
}
export fn mf_css_compute_object_fit(box: types.Rect, img_w: f32, img_h: f32, fit: u32, pos_x_01: f32, pos_y_01: f32) types.CssImagePlacement {
    return types.computeObjectFit(box, img_w, img_h, fit, pos_x_01, pos_y_01);
}
export fn mf_css_filter_identity() types.CssFilter {
    return types.filterIdentity();
}
export fn mf_css_filter_to_color_matrix(filter: ?*const types.CssFilter) types.CssColorMatrix {
    const f = filter orelse return .{};
    return types.filterToColorMatrix(f);
}

// --- Typography ---
export fn mf_css_break_lines(
    utf8_ptr: ?[*]const u8,
    len: usize,
    max_width: f32,
    typo: ?*const types.CssTypography,
    advance_fn: types.CssTextAdvanceFn,
    advance_ctx: ?*anyopaque,
) types.CssLineBreakResult {
    const t_def = types.CssTypography{};
    const tp = typo orelse &t_def;
    const slice: []const u8 = if (utf8_ptr) |p| p[0..len] else "";
    return text.breakLines(slice, max_width, tp, advance_fn, advance_ctx);
}
export fn mf_css_transform_text(
    utf8_ptr: ?[*]const u8,
    len: usize,
    mode: u32,
    out_buf: ?[*]u8,
    out_cap: usize,
) usize {
    const src_p = utf8_ptr orelse return 0;
    const dst_p = out_buf orelse return 0;
    if (out_cap == 0) return 0;
    return text.transformText(src_p[0..len], mode, dst_p[0..out_cap]);
}

// --- Transforms ---
export fn mf_css_mat4_identity() types.CssMat4 {
    return types.mat4Identity();
}
export fn mf_css_mat4_mul(a: types.CssMat4, b: types.CssMat4) types.CssMat4 {
    return types.mat4Mul(a, b);
}
export fn mf_css_mat4_invert(m: types.CssMat4, out_inv: ?*types.CssMat4) bool {
    const out = out_inv orelse return false;
    if (types.mat4Invert(m)) |inv| {
        out.* = inv;
        return true;
    }
    return false;
}
export fn mf_css_transform_to_mat4(xf: ?*const types.CssTransform, border_box: types.Rect, env: ?*const types.CssEnv) types.CssMat4 {
    const x = xf orelse return types.mat4Identity();
    const e = if (env) |ep| ep.* else types.envDefault(1280.0, 800.0);
    return types.transformToMat4(x, border_box, e);
}
export fn mf_css_mat4_decompose(m: types.CssMat4) types.CssDecomposedTransform {
    return types.mat4Decompose(m);
}
export fn mf_css_mat4_recompose(d: ?*const types.CssDecomposedTransform) types.CssMat4 {
    const dp = d orelse return types.mat4Identity();
    return types.mat4Recompose(dp);
}
export fn mf_css_mat4_lerp(a: types.CssMat4, b: types.CssMat4, t: f32) types.CssMat4 {
    return types.mat4Lerp(a, b, t);
}
export fn mf_css_mat4_project_point(m: types.CssMat4, x: f32, y: f32, out_x: ?*f32, out_y: ?*f32) bool {
    const p = types.mat4ProjectPoint(m, x, y) orelse return false;
    if (out_x) |ox| ox.* = p[0];
    if (out_y) |oy| oy.* = p[1];
    return true;
}
export fn mf_css_mat4_unproject_point(inv_m: types.CssMat4, sx: f32, sy: f32, out_x: ?*f32, out_y: ?*f32) bool {
    const p = types.mat4UnprojectPoint(inv_m, sx, sy) orelse return false;
    if (out_x) |ox| ox.* = p[0];
    if (out_y) |oy| oy.* = p[1];
    return true;
}

// --- Style Operations ---
export fn mf_css_style_default() types.CssStyle {
    return types.styleDefault();
}
export fn mf_css_style_merge(dst: ?*types.CssStyle, ov: ?*const types.CssStyle) void {
    const d = dst orelse return;
    const o = ov orelse return;
    types.styleMerge(d, o);
}
export fn mf_css_style_inherit(child: ?*types.CssStyle, parent: ?*const types.CssStyle) void {
    const c = child orelse return;
    const p = parent orelse return;
    types.styleInherit(c, p);
}
export fn mf_css_style_lerp(a: ?*const types.CssStyle, b: ?*const types.CssStyle, t: f32, border_box: types.Rect, env: ?*const types.CssEnv) types.CssStyle {
    const sa = a orelse return types.styleDefault();
    const sb = b orelse return sa.*;
    const e = if (env) |ep| ep.* else types.envDefault(1280.0, 800.0);
    return types.styleLerp(sa, sb, t, border_box, e);
}

// --- StyleSheet & Variables ---
export fn mf_css_sheet_init(sheet: ?*types.CssStyleSheet) void {
    anim.sheetInit(sheet orelse return);
}
export fn mf_css_sheet_add_rule(sheet: ?*types.CssStyleSheet, rule: ?*const types.CssRule) bool {
    const s = sheet orelse return false;
    const r = rule orelse return false;
    return anim.sheetAddRule(s, r);
}
export fn mf_css_sheet_set_var_color(sheet: ?*types.CssStyleSheet, name: ?[*:0]const u8, val: types.CssColor) bool {
    const s = sheet orelse return false;
    return anim.sheetSetVarColor(s, types.hashCStr(name), val);
}
export fn mf_css_sheet_set_var_length(sheet: ?*types.CssStyleSheet, name: ?[*:0]const u8, val: types.CssLength) bool {
    const s = sheet orelse return false;
    return anim.sheetSetVarLength(s, types.hashCStr(name), val);
}
export fn mf_css_sheet_set_var_scalar(sheet: ?*types.CssStyleSheet, name: ?[*:0]const u8, val: f32) bool {
    const s = sheet orelse return false;
    return anim.sheetSetVarScalar(s, types.hashCStr(name), val);
}
export fn mf_css_sheet_get_var_color(sheet: ?*const types.CssStyleSheet, name: ?[*:0]const u8, out_val: ?*types.CssColor) bool {
    const s = sheet orelse return false;
    const out = out_val orelse return false;
    if (anim.sheetGetVarColor(s, types.hashCStr(name))) |v| {
        out.* = v;
        return true;
    }
    return false;
}
export fn mf_css_sheet_get_var_length(sheet: ?*const types.CssStyleSheet, name: ?[*:0]const u8, out_val: ?*types.CssLength) bool {
    const s = sheet orelse return false;
    const out = out_val orelse return false;
    if (anim.sheetGetVarLength(s, types.hashCStr(name))) |v| {
        out.* = v;
        return true;
    }
    return false;
}
export fn mf_css_sheet_get_var_scalar(sheet: ?*const types.CssStyleSheet, name: ?[*:0]const u8, out_val: ?*f32) bool {
    const s = sheet orelse return false;
    const out = out_val orelse return false;
    if (anim.sheetGetVarScalar(s, types.hashCStr(name))) |v| {
        out.* = v;
        return true;
    }
    return false;
}
export fn mf_css_sheet_resolve(
    sheet: ?*const types.CssStyleSheet,
    base_style: ?*const types.CssStyle,
    selector_hashes: ?[*]const u64,
    selector_count: u32,
    state_flags: u32,
    env: ?*const types.CssEnv,
) types.CssStyle {
    const b_def = types.styleDefault();
    const b = base_style orelse &b_def;
    const s = sheet orelse return b.*;
    const e = if (env) |ep| ep.* else types.envDefault(1280.0, 800.0);
    const sels: []const u64 = if (selector_hashes) |p| p[0..selector_count] else &.{};
    return anim.sheetResolve(s, b, sels, state_flags, e);
}
export fn mf_css_sheet_memory_bytes(_: ?*const types.CssStyleSheet) usize {
    return @sizeOf(types.CssStyleSheet);
}
export fn mf_css_parse_declarations(
    css_ptr: ?[*]const u8,
    len: usize,
    style_opt: ?*types.CssStyle,
    sheet_opt: ?*const types.CssStyleSheet,
) void {
    const p = css_ptr orelse return;
    const st = style_opt orelse return;
    parser.parseDeclarations(p[0..len], st, sheet_opt, null);
}
export fn mf_css_parse_stylesheet(
    css_ptr: ?[*]const u8,
    len: usize,
    sheet_opt: ?*types.CssStyleSheet,
    anim_opt: ?*types.CssAnimator,
) u32 {
    const p = css_ptr orelse return 0;
    const sh = sheet_opt orelse return 0;
    return parser.parseStylesheet(p[0..len], sh, anim_opt, null);
}

// --- Animator ---
export fn mf_css_animator_create() ?*types.CssAnimator {
    const a = c_alloc.create(types.CssAnimator) catch return null;
    anim.animatorInit(a);
    return a;
}
export fn mf_css_animator_destroy(a_opt: ?*types.CssAnimator) void {
    const a = a_opt orelse return;
    c_alloc.destroy(a);
}
export fn mf_css_animator_init(a_opt: ?*types.CssAnimator) void {
    anim.animatorInit(a_opt orelse return);
}
export fn mf_css_animator_set_reduced_motion(a_opt: ?*types.CssAnimator, rm: bool) void {
    const a = a_opt orelse return;
    a.reduced_motion = rm;
}
export fn mf_css_animator_is_reduced_motion(a_opt: ?*const types.CssAnimator) bool {
    const a = a_opt orelse return false;
    return a.reduced_motion;
}
export fn mf_css_animator_memory_bytes(_: ?*const types.CssAnimator) usize {
    return @sizeOf(types.CssAnimator);
}
export fn mf_css_animator_register_keyframes(a_opt: ?*types.CssAnimator, frames: ?[*]const types.CssKeyframe, count: u32) u32 {
    const a = a_opt orelse return 0;
    const fp = frames orelse return 0;
    return anim.animatorRegisterKeyframes(a, fp[0..count]);
}
export fn mf_css_eval_timing(fn_in: types.CssTimingFn, t: f32) f32 {
    return anim.evalTiming(fn_in, t);
}
export fn mf_css_animator_update_node(
    a_opt: ?*types.CssAnimator,
    node_key: u64,
    target_style: ?*const types.CssStyle,
    border_box: types.Rect,
    env: ?*const types.CssEnv,
    dt: f32,
    out_animated: ?*types.CssStyle,
) bool {
    const a = a_opt orelse return false;
    const ts = target_style orelse return false;
    const out = out_animated orelse return false;
    const e = if (env) |ep| ep.* else types.envDefault(1280.0, 800.0);
    return anim.animatorUpdateNode(a, node_key, ts, border_box, e, dt, out);
}
export fn mf_css_animator_end_frame(a_opt: ?*types.CssAnimator) bool {
    const a = a_opt orelse return false;
    return anim.animatorEndFrame(a);
}

// --- Grid & Positioning Tree ---
export fn mf_css_tree_create() ?*grid.CssTree {
    const t = c_alloc.create(grid.CssTree) catch return null;
    t.init();
    return t;
}
export fn mf_css_tree_destroy(t_opt: ?*grid.CssTree) void {
    const t = t_opt orelse return;
    t.deinit();
    c_alloc.destroy(t);
}
export fn mf_css_tree_reset(t_opt: ?*grid.CssTree) void {
    const t = t_opt orelse return;
    t.reset();
}
export fn mf_css_tree_set_env(t_opt: ?*grid.CssTree, env: types.CssEnv) void {
    const t = t_opt orelse return;
    t.env = env;
}
export fn mf_css_tree_add_node(t_opt: ?*grid.CssTree, parent_id: u32, style_in: ?*const types.CssStyle) u32 {
    const t = t_opt orelse return types.INVALID;
    return t.addNode(parent_id, style_in);
}
export fn mf_css_tree_set_text(t_opt: ?*grid.CssTree, node_id: u32, utf8_ptr: ?[*]const u8, len: usize) void {
    const t = t_opt orelse return;
    if (node_id >= t.node_count) return;
    t.text_ptrs[node_id] = utf8_ptr;
    t.text_lens[node_id] = if (utf8_ptr != null) @intCast(@min(len, std.math.maxInt(u32))) else 0;
}
export fn mf_css_tree_get_text(t_opt: ?*const grid.CssTree, node_id: u32, out_len: ?*usize) ?[*]const u8 {
    const t = t_opt orelse return null;
    if (node_id >= t.node_count) {
        if (out_len) |ol| ol.* = 0;
        return null;
    }
    if (out_len) |ol| ol.* = t.text_lens[node_id];
    return t.text_ptrs[node_id];
}
export fn mf_css_tree_set_scroll(t_opt: ?*grid.CssTree, node_id: u32, sx: f32, sy: f32) void {
    const t = t_opt orelse return;
    t.setScroll(node_id, sx, sy);
}
export fn mf_css_tree_get_content_size(t_opt: ?*const grid.CssTree, node_id: u32, out_w: ?*f32, out_h: ?*f32) void {
    var cw: f32 = 0.0;
    var ch: f32 = 0.0;
    if (t_opt) |t| t.getContentSize(node_id, &cw, &ch);
    if (out_w) |ow| ow.* = cw;
    if (out_h) |oh| oh.* = ch;
}
export fn mf_css_tree_add_grid_area(
    t_opt: ?*grid.CssTree,
    container_id: u32,
    area_name: ?[*:0]const u8,
    col_start: u16,
    col_end: u16,
    row_start: u16,
    row_end: u16,
) bool {
    const t = t_opt orelse return false;
    return t.addGridArea(container_id, types.hashCStr(area_name), col_start, col_end, row_start, row_end);
}
export fn mf_css_tree_set_style(t_opt: ?*grid.CssTree, node_id: u32, style_in: ?*const types.CssStyle) bool {
    const t = t_opt orelse return false;
    const s = style_in orelse return false;
    return t.setNodeStyle(node_id, s);
}
export fn mf_css_tree_get_style(t_opt: ?*const grid.CssTree, node_id: u32) ?*const types.CssStyle {
    const t = t_opt orelse return null;
    if (node_id >= t.node_count) return null;
    return t.styleAt(node_id);
}
export fn mf_css_tree_get_computed_style(t_opt: ?*const grid.CssTree, node_id: u32) ?*const types.CssStyle {
    const t = t_opt orelse return null;
    if (node_id >= t.node_count) return null;
    return t.computedAt(node_id);
}
export fn mf_css_tree_node_count(t_opt: ?*const grid.CssTree) u32 {
    const t = t_opt orelse return 0;
    return t.node_count;
}
export fn mf_css_tree_unique_style_count(t_opt: ?*const grid.CssTree) u32 {
    const t = t_opt orelse return 0;
    return t.style_live_count;
}
export fn mf_css_tree_memory_bytes(t_opt: ?*const grid.CssTree) usize {
    const t = t_opt orelse return @sizeOf(grid.CssTree);
    return t.memoryBytes();
}
export fn mf_css_tree_parent(t_opt: ?*const grid.CssTree, node_id: u32) u32 {
    const t = t_opt orelse return types.INVALID;
    if (node_id >= t.node_count or t.parent[node_id] == 0xFFFF) return types.INVALID;
    return t.parent[node_id];
}
export fn mf_css_tree_first_child(t_opt: ?*const grid.CssTree, node_id: u32) u32 {
    const t = t_opt orelse return types.INVALID;
    if (node_id >= t.node_count or t.first_child[node_id] == 0xFFFF) return types.INVALID;
    return t.first_child[node_id];
}
export fn mf_css_tree_next_sibling(t_opt: ?*const grid.CssTree, node_id: u32) u32 {
    const t = t_opt orelse return types.INVALID;
    if (node_id >= t.node_count or t.next_sibling[node_id] == 0xFFFF) return types.INVALID;
    return t.next_sibling[node_id];
}
export fn mf_css_tree_solve(t_opt: ?*grid.CssTree, root_id: u32, ox: f32, oy: f32, avail_w: f32, avail_h: f32) void {
    const t = t_opt orelse return;
    t.solve(root_id, ox, oy, avail_w, avail_h);
}
export fn mf_css_tree_get_layout(t_opt: ?*const grid.CssTree, node_id: u32) types.CssLayoutResult {
    const t = t_opt orelse return .{};
    if (node_id >= t.node_count) return .{};
    return t.layoutAt(node_id).*;
}
export fn mf_css_tree_paint_order(t_opt: ?*const grid.CssTree, out_items: ?*?*const types.CssPaintItem) u32 {
    const t = t_opt orelse return 0;
    if (out_items) |oi| {
        oi.* = if (t.paint_count > 0) &t.paint_items[0] else null;
    }
    return t.paint_count;
}
export fn mf_css_tree_hit_test(t_opt: ?*const grid.CssTree, screen_x: f32, screen_y: f32) u32 {
    const t = t_opt orelse return types.INVALID;
    return t.hitTest(screen_x, screen_y);
}
