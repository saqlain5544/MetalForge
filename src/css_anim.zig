const std = @import("std");
const math = std.math;
const T = @import("css_types.zig");
const anim = @import("anim.zig");

// =========================================================================
// 1. Compact Sparse CSS StyleSheet Codec, Cascade, Custom Vars & Media
// =========================================================================
const RuleBuf = struct {
    buf: []u8,
    pos: usize = 0,
    overflow: bool = false,

    fn putByte(self: *RuleBuf, b: u8) void {
        if (self.overflow or self.pos >= self.buf.len) {
            self.overflow = true;
            return;
        }
        self.buf[self.pos] = b;
        self.pos += 1;
    }

    fn putBytes(self: *RuleBuf, src: []const u8) void {
        if (self.overflow or self.pos + src.len > self.buf.len) {
            self.overflow = true;
            return;
        }
        @memcpy(self.buf[self.pos .. self.pos + src.len], src);
        self.pos += src.len;
    }

    fn putVal(self: *RuleBuf, op: T.SubProp, val: anytype) void {
        self.putByte(@intFromEnum(op));
        self.putBytes(std.mem.asBytes(&val));
    }
};

fn readVal(comptime V: type, bytes: []const u8, pos: *usize) ?V {
    const sz = @sizeOf(V);
    if (pos.* + sz > bytes.len) return null;
    var out: V = undefined;
    @memcpy(std.mem.asBytes(&out), bytes[pos.* .. pos.* + sz]);
    pos.* += sz;
    return out;
}

fn encodeGridTemplate(rb: *RuleBuf, op: T.SubProp, tmpl: *const T.CssGridTemplate) void {
    rb.putByte(@intFromEnum(op));
    const cnt: u8 = @intCast(@min(tmpl.count, T.MAX_TEMPLATE_TRACKS));
    rb.putByte(cnt);
    rb.putByte(@intCast(@min(tmpl.repeat_mode, 255)));
    const rcnt: u16 = @intCast(@min(tmpl.repeat_count, 65535));
    rb.putBytes(std.mem.asBytes(&rcnt));
    if (tmpl.repeat_mode != 0 and tmpl.repeat_mode != @intFromEnum(T.RepeatMode.subgrid)) {
        rb.putBytes(std.mem.asBytes(&tmpl.repeat_track));
    }
    for (0..cnt) |i| {
        rb.putBytes(std.mem.asBytes(&tmpl.tracks[i]));
    }
}

fn decodeGridTemplate(bytes: []const u8, pos: *usize) ?T.CssGridTemplate {
    var tmpl = T.CssGridTemplate{};
    const cnt = readVal(u8, bytes, pos) orelse return null;
    const rmode = readVal(u8, bytes, pos) orelse return null;
    const rcnt = readVal(u16, bytes, pos) orelse return null;
    tmpl.count = @min(@as(u32, cnt), T.MAX_TEMPLATE_TRACKS);
    tmpl.repeat_mode = rmode;
    tmpl.repeat_count = rcnt;
    if (rmode != 0 and rmode != @intFromEnum(T.RepeatMode.subgrid)) {
        tmpl.repeat_track = readVal(T.CssTrackSize, bytes, pos) orelse return null;
    }
    for (0..tmpl.count) |i| {
        tmpl.tracks[i] = readVal(T.CssTrackSize, bytes, pos) orelse return null;
    }
    return tmpl;
}

fn encodeGradient(rb: *RuleBuf, g: *const T.CssGradient) void {
    rb.putByte(@intFromEnum(T.SubProp.bg_gradient));
    const sc: u8 = @intCast(@min(g.stop_count, T.MAX_GRADIENT_STOPS));
    rb.putByte(@intCast(@min(g.type, 255)));
    rb.putByte(sc);
    rb.putByte(@intCast(@min(g.interp_space, 255)));
    rb.putByte(@intCast(@min(g.hue_interp, 255)));
    rb.putByte(if (g.repeating) 1 else 0);
    rb.putBytes(std.mem.asBytes(&g.angle_deg));
    rb.putBytes(std.mem.asBytes(&g.center_x));
    rb.putBytes(std.mem.asBytes(&g.center_y));
    rb.putBytes(std.mem.asBytes(&g.radius_x));
    rb.putBytes(std.mem.asBytes(&g.radius_y));
    for (0..sc) |i| {
        rb.putBytes(std.mem.asBytes(&g.stops[i]));
    }
}

fn decodeGradient(bytes: []const u8, pos: *usize) ?T.CssGradient {
    var g = T.CssGradient{};
    g.type = readVal(u8, bytes, pos) orelse return null;
    const sc = readVal(u8, bytes, pos) orelse return null;
    g.stop_count = @min(@as(u32, sc), T.MAX_GRADIENT_STOPS);
    g.interp_space = readVal(u8, bytes, pos) orelse return null;
    g.hue_interp = readVal(u8, bytes, pos) orelse return null;
    g.repeating = (readVal(u8, bytes, pos) orelse return null) != 0;
    g.angle_deg = readVal(f32, bytes, pos) orelse return null;
    g.center_x = readVal(f32, bytes, pos) orelse return null;
    g.center_y = readVal(f32, bytes, pos) orelse return null;
    g.radius_x = readVal(f32, bytes, pos) orelse return null;
    g.radius_y = readVal(f32, bytes, pos) orelse return null;
    for (0..g.stop_count) |i| {
        g.stops[i] = readVal(T.CssGradientStop, bytes, pos) orelse return null;
    }
    return g;
}

pub fn sheetInit(sheet: *T.CssStyleSheet) void {
    sheet.rule_count = 0;
    sheet.var_count = 0;
    sheet.payload_used = 0;
    sheet._pad = 0;
}

pub fn sheetAddRuleWithSubMask(
    sheet: *T.CssStyleSheet,
    hdr_in: *const T.CssRuleHeader,
    st: *const T.CssStyle,
    sm: u128,
) bool {
    return sheetAddRuleWithExtSel(sheet, hdr_in, &.{}, st, sm);
}

pub fn sheetAddRuleWithExtSel(
    sheet: *T.CssStyleSheet,
    hdr_in: *const T.CssRuleHeader,
    ext_sel: []const u8,
    st: *const T.CssStyle,
    sm: u128,
) bool {
    if (sheet.rule_count >= T.MAX_RULES) return false;
    if (ext_sel.len > 255) return false;
    const start: usize = sheet.payload_used;
    if (start >= T.SHEET_PAYLOAD_CAP) return false;

    var rb = RuleBuf{ .buf = sheet.payload[start..] };
    if (ext_sel.len > 0) rb.putBytes(ext_sel);

    if ((sm & T.subBit(.display)) != 0) rb.putVal(.display, st.display);
    if ((sm & T.subBit(.position)) != 0) rb.putVal(.position, st.position);
    if ((sm & T.subBit(.box_sizing)) != 0) rb.putVal(.box_sizing, st.box_sizing);
    if ((sm & T.subBit(.width)) != 0) rb.putVal(.width, st.width);
    if ((sm & T.subBit(.height)) != 0) rb.putVal(.height, st.height);
    if ((sm & T.subBit(.min_width)) != 0) rb.putVal(.min_width, st.min_width);
    if ((sm & T.subBit(.min_height)) != 0) rb.putVal(.min_height, st.min_height);
    if ((sm & T.subBit(.max_width)) != 0) rb.putVal(.max_width, st.max_width);
    if ((sm & T.subBit(.max_height)) != 0) rb.putVal(.max_height, st.max_height);
    if ((sm & T.subBit(.aspect_ratio)) != 0) rb.putVal(.aspect_ratio, st.aspect_ratio);
    if ((sm & T.subBit(.margin_top)) != 0) rb.putVal(.margin_top, st.margin[0]);
    if ((sm & T.subBit(.margin_right)) != 0) rb.putVal(.margin_right, st.margin[1]);
    if ((sm & T.subBit(.margin_bottom)) != 0) rb.putVal(.margin_bottom, st.margin[2]);
    if ((sm & T.subBit(.margin_left)) != 0) rb.putVal(.margin_left, st.margin[3]);
    if ((sm & T.subBit(.padding_top)) != 0) rb.putVal(.padding_top, st.padding[0]);
    if ((sm & T.subBit(.padding_right)) != 0) rb.putVal(.padding_right, st.padding[1]);
    if ((sm & T.subBit(.padding_bottom)) != 0) rb.putVal(.padding_bottom, st.padding[2]);
    if ((sm & T.subBit(.padding_left)) != 0) rb.putVal(.padding_left, st.padding[3]);
    if ((sm & T.subBit(.inset_top)) != 0) rb.putVal(.inset_top, st.inset[0]);
    if ((sm & T.subBit(.inset_right)) != 0) rb.putVal(.inset_right, st.inset[1]);
    if ((sm & T.subBit(.inset_bottom)) != 0) rb.putVal(.inset_bottom, st.inset[2]);
    if ((sm & T.subBit(.inset_left)) != 0) rb.putVal(.inset_left, st.inset[3]);
    if ((sm & T.subBit(.z_index)) != 0) {
        rb.putByte(@intFromEnum(T.SubProp.z_index));
        rb.putBytes(std.mem.asBytes(&st.z_index));
        rb.putByte(if (st.has_z_index) 1 else 0);
    }
    if ((sm & T.subBit(.overflow_x)) != 0) rb.putVal(.overflow_x, st.overflow_x);
    if ((sm & T.subBit(.overflow_y)) != 0) rb.putVal(.overflow_y, st.overflow_y);
    if ((sm & T.subBit(.visibility)) != 0) rb.putVal(.visibility, st.visibility);
    if ((sm & T.subBit(.pointer_events)) != 0) rb.putVal(.pointer_events, st.pointer_events);
    if ((sm & T.subBit(.cursor)) != 0) rb.putVal(.cursor, st.cursor);
    if ((sm & T.subBit(.isolation)) != 0) rb.putVal(.isolation, st.isolation);
    if ((sm & T.subBit(.grid_template_cols)) != 0) encodeGridTemplate(&rb, .grid_template_cols, &st.grid_cols);
    if ((sm & T.subBit(.grid_template_rows)) != 0) encodeGridTemplate(&rb, .grid_template_rows, &st.grid_rows);
    if ((sm & T.subBit(.grid_auto_cols)) != 0) rb.putVal(.grid_auto_cols, st.grid_auto_cols);
    if ((sm & T.subBit(.grid_auto_rows)) != 0) rb.putVal(.grid_auto_rows, st.grid_auto_rows);
    if ((sm & T.subBit(.grid_auto_flow)) != 0) rb.putVal(.grid_auto_flow, st.grid_auto_flow);
    if ((sm & T.subBit(.row_gap)) != 0) rb.putVal(.row_gap, st.row_gap);
    if ((sm & T.subBit(.col_gap)) != 0) rb.putVal(.col_gap, st.col_gap);
    if ((sm & T.subBit(.grid_col_place)) != 0) {
        rb.putByte(@intFromEnum(T.SubProp.grid_col_place));
        rb.putBytes(std.mem.asBytes(&st.grid_place.col_start));
        rb.putBytes(std.mem.asBytes(&st.grid_place.col_end));
        rb.putBytes(std.mem.asBytes(&st.grid_place.col_span));
    }
    if ((sm & T.subBit(.grid_row_place)) != 0) {
        rb.putByte(@intFromEnum(T.SubProp.grid_row_place));
        rb.putBytes(std.mem.asBytes(&st.grid_place.row_start));
        rb.putBytes(std.mem.asBytes(&st.grid_place.row_end));
        rb.putBytes(std.mem.asBytes(&st.grid_place.row_span));
    }
    if ((sm & T.subBit(.grid_area)) != 0) rb.putVal(.grid_area, st.grid_place.area_hash);
    if ((sm & T.subBit(.justify_items)) != 0) rb.putVal(.justify_items, st.justify_items);
    if ((sm & T.subBit(.align_items)) != 0) rb.putVal(.align_items, st.align_items);
    if ((sm & T.subBit(.justify_content)) != 0) rb.putVal(.justify_content, st.justify_content);
    if ((sm & T.subBit(.align_content)) != 0) rb.putVal(.align_content, st.align_content);
    if ((sm & T.subBit(.justify_self)) != 0) rb.putVal(.justify_self, st.justify_self);
    if ((sm & T.subBit(.align_self)) != 0) rb.putVal(.align_self, st.align_self);
    if ((sm & T.subBit(.order)) != 0) rb.putVal(.order, st.order);
    if ((sm & T.subBit(.bg_color)) != 0) rb.putVal(.bg_color, st.bg_color);
    if ((sm & T.subBit(.bg_gradient)) != 0) encodeGradient(&rb, &st.bg_gradient);
    if ((sm & T.subBit(.bg_image)) != 0) rb.putVal(.bg_image, st.bg_image);
    if ((sm & T.subBit(.content_image)) != 0) {
        rb.putByte(@intFromEnum(T.SubProp.content_image));
        rb.putBytes(std.mem.asBytes(&st.content_image_id));
        rb.putBytes(std.mem.asBytes(&st.content_image_w));
        rb.putBytes(std.mem.asBytes(&st.content_image_h));
    }
    if ((sm & T.subBit(.object_fit)) != 0) {
        rb.putByte(@intFromEnum(T.SubProp.object_fit));
        rb.putBytes(std.mem.asBytes(&st.object_fit));
        rb.putBytes(std.mem.asBytes(&st.object_pos_x));
        rb.putBytes(std.mem.asBytes(&st.object_pos_y));
    }
    if ((sm & T.subBit(.image_rendering)) != 0) rb.putVal(.image_rendering, st.image_rendering);
    if ((sm & T.subBit(.border_w0)) != 0) rb.putVal(.border_w0, st.border_width[0]);
    if ((sm & T.subBit(.border_w1)) != 0) rb.putVal(.border_w1, st.border_width[1]);
    if ((sm & T.subBit(.border_w2)) != 0) rb.putVal(.border_w2, st.border_width[2]);
    if ((sm & T.subBit(.border_w3)) != 0) rb.putVal(.border_w3, st.border_width[3]);
    if ((sm & T.subBit(.border_c0)) != 0) rb.putVal(.border_c0, st.border_color[0]);
    if ((sm & T.subBit(.border_c1)) != 0) rb.putVal(.border_c1, st.border_color[1]);
    if ((sm & T.subBit(.border_c2)) != 0) rb.putVal(.border_c2, st.border_color[2]);
    if ((sm & T.subBit(.border_c3)) != 0) rb.putVal(.border_c3, st.border_color[3]);
    if ((sm & T.subBit(.border_s0)) != 0) rb.putVal(.border_s0, st.border_style[0]);
    if ((sm & T.subBit(.border_s1)) != 0) rb.putVal(.border_s1, st.border_style[1]);
    if ((sm & T.subBit(.border_s2)) != 0) rb.putVal(.border_s2, st.border_style[2]);
    if ((sm & T.subBit(.border_s3)) != 0) rb.putVal(.border_s3, st.border_style[3]);
    if ((sm & T.subBit(.border_r0)) != 0) rb.putVal(.border_r0, st.border_radius[0]);
    if ((sm & T.subBit(.border_r1)) != 0) rb.putVal(.border_r1, st.border_radius[1]);
    if ((sm & T.subBit(.border_r2)) != 0) rb.putVal(.border_r2, st.border_radius[2]);
    if ((sm & T.subBit(.border_r3)) != 0) rb.putVal(.border_r3, st.border_radius[3]);
    if ((sm & T.subBit(.corner_squircle)) != 0) rb.putVal(.corner_squircle, st.corner_squircle);
    if ((sm & T.subBit(.outline_main)) != 0) {
        rb.putByte(@intFromEnum(T.SubProp.outline_main));
        rb.putBytes(std.mem.asBytes(&st.outline.width));
        rb.putBytes(std.mem.asBytes(&st.outline.style));
        rb.putBytes(std.mem.asBytes(&st.outline.color));
    }
    if ((sm & T.subBit(.outline_offset)) != 0) rb.putVal(.outline_offset, st.outline.offset);
    if ((sm & T.subBit(.box_shadow)) != 0) {
        rb.putByte(@intFromEnum(T.SubProp.box_shadow));
        const sc: u8 = @intCast(@min(st.shadow_count, T.MAX_SHADOWS));
        rb.putByte(sc);
        for (0..sc) |i| rb.putBytes(std.mem.asBytes(&st.shadows[i]));
    }
    if ((sm & T.subBit(.opacity)) != 0) rb.putVal(.opacity, st.opacity);
    if ((sm & T.subBit(.blend_mode)) != 0) rb.putVal(.blend_mode, st.blend_mode);
    if ((sm & T.subBit(.filter)) != 0) rb.putVal(.filter, st.filter);
    if ((sm & T.subBit(.backdrop_filter)) != 0) rb.putVal(.backdrop_filter, st.backdrop_filter);
    if ((sm & T.subBit(.clip_path)) != 0) rb.putVal(.clip_path, st.clip_path);
    if ((sm & T.subBit(.transform)) != 0) {
        rb.putByte(@intFromEnum(T.SubProp.transform));
        const oc: u8 = @intCast(@min(st.transform.op_count, T.MAX_TRANSFORM_OPS));
        rb.putByte(oc);
        rb.putByte(if (st.transform.has_raw_matrix) 1 else 0);
        for (0..oc) |i| rb.putBytes(std.mem.asBytes(&st.transform.ops[i]));
        if (st.transform.has_raw_matrix) rb.putBytes(std.mem.asBytes(&st.transform.raw_matrix));
    }
    if ((sm & T.subBit(.transform_origin)) != 0) {
        rb.putByte(@intFromEnum(T.SubProp.transform_origin));
        rb.putBytes(std.mem.asBytes(&st.transform.origin_x));
        rb.putBytes(std.mem.asBytes(&st.transform.origin_y));
        rb.putBytes(std.mem.asBytes(&st.transform.origin_z));
    }
    if ((sm & T.subBit(.perspective)) != 0) {
        rb.putByte(@intFromEnum(T.SubProp.perspective));
        rb.putBytes(std.mem.asBytes(&st.transform.perspective));
        rb.putBytes(std.mem.asBytes(&st.transform.perspective_ox));
        rb.putBytes(std.mem.asBytes(&st.transform.perspective_oy));
        rb.putByte(if (st.transform.preserve_3d) 1 else 0);
        rb.putByte(if (st.transform.backface_hidden) 1 else 0);
    }
    if ((sm & T.subBit(.color)) != 0) rb.putVal(.color, st.typo.color);
    if ((sm & T.subBit(.font_family)) != 0) {
        rb.putByte(@intFromEnum(T.SubProp.font_family));
        rb.putBytes(std.mem.asBytes(&st.typo.font_generic));
        rb.putBytes(&st.typo.font_family);
    }
    if ((sm & T.subBit(.font_size)) != 0) rb.putVal(.font_size, st.typo.font_size);
    if ((sm & T.subBit(.font_weight)) != 0) rb.putVal(.font_weight, st.typo.font_weight);
    if ((sm & T.subBit(.font_style)) != 0) rb.putVal(.font_style, st.typo.font_style);
    if ((sm & T.subBit(.line_height)) != 0) {
        rb.putByte(@intFromEnum(T.SubProp.line_height));
        rb.putBytes(std.mem.asBytes(&st.typo.line_height));
        rb.putBytes(std.mem.asBytes(&st.typo.line_height_px));
    }
    if ((sm & T.subBit(.letter_spacing)) != 0) rb.putVal(.letter_spacing, st.typo.letter_spacing);
    if ((sm & T.subBit(.word_spacing)) != 0) rb.putVal(.word_spacing, st.typo.word_spacing);
    if ((sm & T.subBit(.text_align)) != 0) rb.putVal(.text_align, st.typo.text_align);
    if ((sm & T.subBit(.vertical_align)) != 0) rb.putVal(.vertical_align, st.typo.vertical_align);
    if ((sm & T.subBit(.text_decoration)) != 0) {
        rb.putByte(@intFromEnum(T.SubProp.text_decoration));
        rb.putBytes(std.mem.asBytes(&st.typo.text_decoration_line));
        rb.putBytes(std.mem.asBytes(&st.typo.text_decoration_style));
        rb.putBytes(std.mem.asBytes(&st.typo.text_decoration_color));
        rb.putBytes(std.mem.asBytes(&st.typo.text_decoration_thickness));
    }
    if ((sm & T.subBit(.text_transform)) != 0) rb.putVal(.text_transform, st.typo.text_transform);
    if ((sm & T.subBit(.white_space)) != 0) rb.putVal(.white_space, st.typo.white_space);
    if ((sm & T.subBit(.overflow_wrap)) != 0) rb.putVal(.overflow_wrap, st.typo.overflow_wrap);
    if ((sm & T.subBit(.text_overflow)) != 0) rb.putVal(.text_overflow, st.typo.text_overflow);
    if ((sm & T.subBit(.line_clamp)) != 0) rb.putVal(.line_clamp, st.typo.line_clamp);
    if ((sm & T.subBit(.text_shadow)) != 0) rb.putVal(.text_shadow, st.typo.text_shadow);
    if ((sm & T.subBit(.direction)) != 0) rb.putVal(.direction, st.typo.direction);
    if ((sm & T.subBit(.tabular_nums)) != 0) rb.putVal(.tabular_nums, @as(u8, if (st.typo.tabular_nums) 1 else 0));
    if ((sm & T.subBit(.optimal_wrapping)) != 0) rb.putVal(.optimal_wrapping, @as(u8, if (st.typo.optimal_wrapping) 1 else 0));
    if ((sm & T.subBit(.transitions)) != 0) {
        rb.putByte(@intFromEnum(T.SubProp.transitions));
        const tc: u8 = @intCast(@min(st.transition_count, T.MAX_TRANSITIONS));
        rb.putByte(tc);
        for (0..tc) |i| rb.putBytes(std.mem.asBytes(&st.transitions[i]));
    }
    if ((sm & T.subBit(.animation)) != 0) rb.putVal(.animation, st.animation);

    if (rb.overflow or rb.pos > math.maxInt(u16)) return false;

    var hdr = hdr_in.*;
    hdr.payload_offset = @intCast(start);
    hdr.payload_len = @intCast(rb.pos);
    hdr.ext_sel_len = @intCast(ext_sel.len);
    hdr.inherit_mask = st.inherit_mask;
    sheet.rule_headers[sheet.rule_count] = hdr;
    sheet.rule_count += 1;
    sheet.payload_used = @intCast(start + rb.pos);
    return true;
}

pub fn sheetAddRule(sheet: *T.CssStyleSheet, rule: *const T.CssRule) bool {
    var sm = T.explicitMaskToSubMask(rule.style.explicit_mask);
    if (rule.style.typo.tabular_nums) sm |= T.subBit(.tabular_nums);
    if (rule.style.typo.vertical_align != 0) sm |= T.subBit(.vertical_align);
    if (!rule.style.typo.optimal_wrapping) sm |= T.subBit(.optimal_wrapping);
    const hdr = T.CssRuleHeader{
        .selector_hash = rule.selector_hash,
        .selector_hash2 = rule.selector_hash2,
        .selector_hash3 = 0,
        .inherit_mask = rule.style.inherit_mask,
        .state_mask = rule.state_mask,
        .specificity = rule.specificity,
        .media_min_w = rule.media_min_w,
        .media_max_w = rule.media_max_w,
        .media_dark = rule.media_dark,
        .media_reduced_motion = rule.media_reduced_motion,
    };
    return sheetAddRuleWithSubMask(sheet, &hdr, &rule.style, sm);
}

fn applyRulePayload(dst: *T.CssStyle, bytes: []const u8, inherit_mask: u64) void {
    var pos: usize = 0;
    var applied_mask: u64 = 0;
    while (pos < bytes.len) {
        const op_raw = bytes[pos];
        pos += 1;
        const op = std.enums.fromInt(T.SubProp, op_raw) orelse break;
        switch (op) {
            .display => { dst.display = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.display); },
            .position => { dst.position = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.position); },
            .box_sizing => { dst.box_sizing = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.box_sizing); },
            .width => { dst.width = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.width); },
            .height => { dst.height = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.height); },
            .min_width => { dst.min_width = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.min_size); },
            .min_height => { dst.min_height = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.min_size); },
            .max_width => { dst.max_width = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.max_size); },
            .max_height => { dst.max_height = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.max_size); },
            .aspect_ratio => { dst.aspect_ratio = readVal(f32, bytes, &pos) orelse break; applied_mask |= T.propBit(.aspect_ratio); },
            .margin_top => { dst.margin[0] = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.margin); },
            .margin_right => { dst.margin[1] = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.margin); },
            .margin_bottom => { dst.margin[2] = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.margin); },
            .margin_left => { dst.margin[3] = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.margin); },
            .padding_top => { dst.padding[0] = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.padding); },
            .padding_right => { dst.padding[1] = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.padding); },
            .padding_bottom => { dst.padding[2] = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.padding); },
            .padding_left => { dst.padding[3] = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.padding); },
            .inset_top => { dst.inset[0] = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.inset); },
            .inset_right => { dst.inset[1] = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.inset); },
            .inset_bottom => { dst.inset[2] = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.inset); },
            .inset_left => { dst.inset[3] = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.inset); },
            .z_index => {
                dst.z_index = readVal(i32, bytes, &pos) orelse break;
                dst.has_z_index = (readVal(u8, bytes, &pos) orelse break) != 0;
                applied_mask |= T.propBit(.z_index);
            },
            .overflow_x => { dst.overflow_x = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.overflow); },
            .overflow_y => { dst.overflow_y = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.overflow); },
            .visibility => { dst.visibility = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.visibility); },
            .pointer_events => { dst.pointer_events = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.pointer_events); },
            .cursor => { dst.cursor = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.cursor); },
            .isolation => { dst.isolation = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.isolation); },
            .grid_template_cols => { dst.grid_cols = decodeGridTemplate(bytes, &pos) orelse break; applied_mask |= T.propBit(.grid_template_cols); },
            .grid_template_rows => { dst.grid_rows = decodeGridTemplate(bytes, &pos) orelse break; applied_mask |= T.propBit(.grid_template_rows); },
            .grid_auto_cols => { dst.grid_auto_cols = readVal(T.CssTrackSize, bytes, &pos) orelse break; applied_mask |= T.propBit(.grid_auto_tracks); },
            .grid_auto_rows => { dst.grid_auto_rows = readVal(T.CssTrackSize, bytes, &pos) orelse break; applied_mask |= T.propBit(.grid_auto_tracks); },
            .grid_auto_flow => { dst.grid_auto_flow = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.grid_auto_flow); },
            .row_gap => { dst.row_gap = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.gap); },
            .col_gap => { dst.col_gap = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.gap); },
            .grid_col_place => {
                dst.grid_place.col_start = readVal(i16, bytes, &pos) orelse break;
                dst.grid_place.col_end = readVal(i16, bytes, &pos) orelse break;
                dst.grid_place.col_span = readVal(u16, bytes, &pos) orelse break;
                applied_mask |= T.propBit(.grid_placement);
            },
            .grid_row_place => {
                dst.grid_place.row_start = readVal(i16, bytes, &pos) orelse break;
                dst.grid_place.row_end = readVal(i16, bytes, &pos) orelse break;
                dst.grid_place.row_span = readVal(u16, bytes, &pos) orelse break;
                applied_mask |= T.propBit(.grid_placement);
            },
            .grid_area => { dst.grid_place.area_hash = readVal(u64, bytes, &pos) orelse break; applied_mask |= T.propBit(.grid_placement); },
            .justify_items => { dst.justify_items = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.align_container); },
            .align_items => { dst.align_items = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.align_container); },
            .justify_content => { dst.justify_content = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.align_container); },
            .align_content => { dst.align_content = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.align_container); },
            .justify_self => { dst.justify_self = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.align_self); },
            .align_self => { dst.align_self = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.align_self); },
            .order => { dst.order = readVal(i32, bytes, &pos) orelse break; applied_mask |= T.propBit(.order); },
            .bg_color => { dst.bg_color = readVal(T.CssColor, bytes, &pos) orelse break; applied_mask |= T.propBit(.bg_color); },
            .bg_gradient => { dst.bg_gradient = decodeGradient(bytes, &pos) orelse break; applied_mask |= T.propBit(.bg_gradient); },
            .bg_image => { dst.bg_image = readVal(T.CssBgImage, bytes, &pos) orelse break; applied_mask |= T.propBit(.bg_image); },
            .content_image => {
                dst.content_image_id = readVal(u32, bytes, &pos) orelse break;
                dst.content_image_w = readVal(f32, bytes, &pos) orelse break;
                dst.content_image_h = readVal(f32, bytes, &pos) orelse break;
                applied_mask |= T.propBit(.content_image);
            },
            .object_fit => {
                dst.object_fit = readVal(u32, bytes, &pos) orelse break;
                dst.object_pos_x = readVal(T.CssLength, bytes, &pos) orelse break;
                dst.object_pos_y = readVal(T.CssLength, bytes, &pos) orelse break;
                applied_mask |= T.propBit(.object_fit);
            },
            .image_rendering => { dst.image_rendering = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.image_rendering); },
            .border_w0 => { dst.border_width[0] = readVal(f32, bytes, &pos) orelse break; applied_mask |= T.propBit(.border_width); },
            .border_w1 => { dst.border_width[1] = readVal(f32, bytes, &pos) orelse break; applied_mask |= T.propBit(.border_width); },
            .border_w2 => { dst.border_width[2] = readVal(f32, bytes, &pos) orelse break; applied_mask |= T.propBit(.border_width); },
            .border_w3 => { dst.border_width[3] = readVal(f32, bytes, &pos) orelse break; applied_mask |= T.propBit(.border_width); },
            .border_c0 => { dst.border_color[0] = readVal(T.CssColor, bytes, &pos) orelse break; applied_mask |= T.propBit(.border_color); },
            .border_c1 => { dst.border_color[1] = readVal(T.CssColor, bytes, &pos) orelse break; applied_mask |= T.propBit(.border_color); },
            .border_c2 => { dst.border_color[2] = readVal(T.CssColor, bytes, &pos) orelse break; applied_mask |= T.propBit(.border_color); },
            .border_c3 => { dst.border_color[3] = readVal(T.CssColor, bytes, &pos) orelse break; applied_mask |= T.propBit(.border_color); },
            .border_s0 => { dst.border_style[0] = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.border_style); },
            .border_s1 => { dst.border_style[1] = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.border_style); },
            .border_s2 => { dst.border_style[2] = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.border_style); },
            .border_s3 => { dst.border_style[3] = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.border_style); },
            .border_r0 => { dst.border_radius[0] = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.border_radius); },
            .border_r1 => { dst.border_radius[1] = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.border_radius); },
            .border_r2 => { dst.border_radius[2] = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.border_radius); },
            .border_r3 => { dst.border_radius[3] = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.border_radius); },
            .corner_squircle => { dst.corner_squircle = readVal(f32, bytes, &pos) orelse break; applied_mask |= T.propBit(.corner_squircle); },
            .outline_main => {
                dst.outline.width = readVal(f32, bytes, &pos) orelse break;
                dst.outline.style = readVal(u32, bytes, &pos) orelse break;
                dst.outline.color = readVal(T.CssColor, bytes, &pos) orelse break;
                applied_mask |= T.propBit(.outline);
            },
            .outline_offset => { dst.outline.offset = readVal(f32, bytes, &pos) orelse break; applied_mask |= T.propBit(.outline); },
            .box_shadow => {
                const sc = readVal(u8, bytes, &pos) orelse break;
                dst.shadow_count = @min(@as(u32, sc), T.MAX_SHADOWS);
                for (0..dst.shadow_count) |i| {
                    dst.shadows[i] = readVal(T.CssBoxShadow, bytes, &pos) orelse break;
                }
                applied_mask |= T.propBit(.box_shadow);
            },
            .opacity => { dst.opacity = readVal(f32, bytes, &pos) orelse break; applied_mask |= T.propBit(.opacity); },
            .blend_mode => { dst.blend_mode = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.blend_mode); },
            .filter => { dst.filter = readVal(T.CssFilter, bytes, &pos) orelse break; applied_mask |= T.propBit(.filter); },
            .backdrop_filter => { dst.backdrop_filter = readVal(T.CssBackdropFilter, bytes, &pos) orelse break; applied_mask |= T.propBit(.backdrop_filter); },
            .clip_path => { dst.clip_path = readVal(T.CssClipPath, bytes, &pos) orelse break; applied_mask |= T.propBit(.clip_path); },
            .transform => {
                const oc = readVal(u8, bytes, &pos) orelse break;
                const has_rm = (readVal(u8, bytes, &pos) orelse break) != 0;
                dst.transform.op_count = @min(@as(u32, oc), T.MAX_TRANSFORM_OPS);
                dst.transform.has_raw_matrix = has_rm;
                for (0..dst.transform.op_count) |i| {
                    dst.transform.ops[i] = readVal(T.CssTransformOp, bytes, &pos) orelse break;
                }
                if (has_rm) {
                    dst.transform.raw_matrix = readVal([16]f32, bytes, &pos) orelse break;
                }
                applied_mask |= T.propBit(.transform);
            },
            .transform_origin => {
                dst.transform.origin_x = readVal(T.CssLength, bytes, &pos) orelse break;
                dst.transform.origin_y = readVal(T.CssLength, bytes, &pos) orelse break;
                dst.transform.origin_z = readVal(f32, bytes, &pos) orelse break;
                applied_mask |= T.propBit(.transform_origin);
            },
            .perspective => {
                dst.transform.perspective = readVal(f32, bytes, &pos) orelse break;
                dst.transform.perspective_ox = readVal(T.CssLength, bytes, &pos) orelse break;
                dst.transform.perspective_oy = readVal(T.CssLength, bytes, &pos) orelse break;
                dst.transform.preserve_3d = (readVal(u8, bytes, &pos) orelse break) != 0;
                dst.transform.backface_hidden = (readVal(u8, bytes, &pos) orelse break) != 0;
                applied_mask |= T.propBit(.perspective);
            },
            .color => { dst.typo.color = readVal(T.CssColor, bytes, &pos) orelse break; applied_mask |= T.propBit(.color); },
            .font_family => {
                dst.typo.font_generic = readVal(u32, bytes, &pos) orelse break;
                dst.typo.font_family = readVal([32]u8, bytes, &pos) orelse break;
                applied_mask |= T.propBit(.font_family);
            },
            .font_size => { dst.typo.font_size = readVal(T.CssLength, bytes, &pos) orelse break; applied_mask |= T.propBit(.font_size); },
            .font_weight => { dst.typo.font_weight = readVal(f32, bytes, &pos) orelse break; applied_mask |= T.propBit(.font_weight); },
            .font_style => { dst.typo.font_style = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.font_style); },
            .line_height => {
                dst.typo.line_height = readVal(f32, bytes, &pos) orelse break;
                dst.typo.line_height_px = readVal(f32, bytes, &pos) orelse break;
                applied_mask |= T.propBit(.line_height);
            },
            .letter_spacing => { dst.typo.letter_spacing = readVal(f32, bytes, &pos) orelse break; applied_mask |= T.propBit(.letter_spacing); },
            .word_spacing => { dst.typo.word_spacing = readVal(f32, bytes, &pos) orelse break; applied_mask |= T.propBit(.word_spacing); },
            .text_align => { dst.typo.text_align = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.text_align); },
            .vertical_align => { dst.typo.vertical_align = readVal(u32, bytes, &pos) orelse break; },
            .text_decoration => {
                dst.typo.text_decoration_line = readVal(u32, bytes, &pos) orelse break;
                dst.typo.text_decoration_style = readVal(u32, bytes, &pos) orelse break;
                dst.typo.text_decoration_color = readVal(T.CssColor, bytes, &pos) orelse break;
                dst.typo.text_decoration_thickness = readVal(f32, bytes, &pos) orelse break;
                applied_mask |= T.propBit(.text_decoration);
            },
            .text_transform => { dst.typo.text_transform = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.text_transform); },
            .white_space => { dst.typo.white_space = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.white_space); },
            .overflow_wrap => { dst.typo.overflow_wrap = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.white_space); },
            .text_overflow => { dst.typo.text_overflow = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.text_overflow); },
            .line_clamp => { dst.typo.line_clamp = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.text_overflow); },
            .text_shadow => { dst.typo.text_shadow = readVal(T.CssTextShadow, bytes, &pos) orelse break; applied_mask |= T.propBit(.text_shadow); },
            .direction => { dst.typo.direction = readVal(u32, bytes, &pos) orelse break; applied_mask |= T.propBit(.direction); },
            .tabular_nums => { dst.typo.tabular_nums = (readVal(u8, bytes, &pos) orelse break) != 0; },
            .optimal_wrapping => { dst.typo.optimal_wrapping = (readVal(u8, bytes, &pos) orelse break) != 0; },
            .transitions => {
                const tc = readVal(u8, bytes, &pos) orelse break;
                dst.transition_count = @min(@as(u32, tc), T.MAX_TRANSITIONS);
                for (0..dst.transition_count) |i| {
                    dst.transitions[i] = readVal(T.CssTransition, bytes, &pos) orelse break;
                }
                applied_mask |= T.propBit(.transitions);
            },
            .animation => { dst.animation = readVal(T.CssAnimationSpec, bytes, &pos) orelse break; applied_mask |= T.propBit(.animation); },
            .measure_cb => break,
        }
    }
    dst.explicit_mask |= applied_mask;
    dst.inherit_mask = (dst.inherit_mask & ~applied_mask) | inherit_mask;
}

fn findOrAllocVar(sheet: *T.CssStyleSheet, name_hash: u64) ?*T.CssCustomProp {
    if (name_hash == 0) return null;
    const vc: usize = @min(sheet.var_count, T.MAX_CUSTOM_PROPS);
    for (0..vc) |i| {
        if (sheet.vars[i].name_hash == name_hash) return &sheet.vars[i];
    }
    if (vc >= T.MAX_CUSTOM_PROPS) return null;
    sheet.var_count = @intCast(vc + 1);
    sheet.vars[vc] = .{ .name_hash = name_hash };
    return &sheet.vars[vc];
}

fn findVar(sheet: *const T.CssStyleSheet, name_hash: u64) ?*const T.CssCustomProp {
    if (name_hash == 0) return null;
    const vc: usize = @min(sheet.var_count, T.MAX_CUSTOM_PROPS);
    for (0..vc) |i| {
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

pub inline fn hashesContain(selector_hashes: []const u64, target: u64) bool {
    for (selector_hashes) |sh| {
        if (sh == target) return true;
    }
    return false;
}

pub inline fn matchesNthChild(a: i16, b: i16, idx: i32) bool {
    if (idx <= 0) return false;
    if (a == 0) return idx == @as(i32, b);
    const diff = idx - @as(i32, b);
    if (a > 0) {
        return diff >= 0 and @rem(diff, @as(i32, a)) == 0;
    } else {
        const neg_a: i32 = -@as(i32, a);
        return diff <= 0 and @rem(-diff, neg_a) == 0;
    }
}

pub inline fn matchesStructural(pseudo_flags: u8, nth_a: i16, nth_b: i16, info: T.StructuralInfo) bool {
    if ((pseudo_flags & T.PseudoFlags.first_child) != 0 and !info.is_first) return false;
    if ((pseudo_flags & T.PseudoFlags.last_child) != 0 and !info.is_last) return false;
    if ((pseudo_flags & T.PseudoFlags.empty) != 0 and !info.is_empty) return false;
    if ((pseudo_flags & T.PseudoFlags.nth_child) != 0 and !matchesNthChild(nth_a, nth_b, info.child_index)) return false;
    return true;
}

pub const MAX_EXT_STEPS: usize = 10;

pub const ExtStep = struct {
    combinator: T.Combinator = .subject_extra,
    hashes: [6]u64 = @splat(0),
    hash_count: u8 = 0,
    not_hash: u64 = 0,
    state_mask: u8 = 0,
    not_state_mask: u8 = 0,
    pseudo_flags: u8 = 0,
    nth_a: i16 = 0,
    nth_b: i16 = 0,
};

pub fn decodeExtSteps(bytes: []const u8, out: *[MAX_EXT_STEPS]ExtStep) usize {
    var pos: usize = 0;
    var count: usize = 0;
    while (pos + 2 <= bytes.len and count < MAX_EXT_STEPS) {
        const comb_raw = bytes[pos];
        const flags = bytes[pos + 1];
        pos += 2;
        const comb = std.enums.fromInt(T.Combinator, comb_raw) orelse break;
        const hc: usize = @min(@as(usize, flags & T.ExtSelFlags.hash_count_mask), 6);
        var step = ExtStep{ .combinator = comb, .hash_count = @intCast(hc) };
        var ok = true;
        for (0..hc) |i| {
            step.hashes[i] = readVal(u64, bytes, &pos) orelse {
                ok = false;
                break;
            };
        }
        if (!ok) break;
        if ((flags & T.ExtSelFlags.has_not_hash) != 0) {
            step.not_hash = readVal(u64, bytes, &pos) orelse break;
        }
        if ((flags & T.ExtSelFlags.has_state) != 0) {
            step.state_mask = readVal(u8, bytes, &pos) orelse break;
            step.not_state_mask = readVal(u8, bytes, &pos) orelse break;
        }
        if ((flags & T.ExtSelFlags.has_structural) != 0) {
            step.pseudo_flags = readVal(u8, bytes, &pos) orelse break;
            step.nth_a = readVal(i16, bytes, &pos) orelse break;
            step.nth_b = readVal(i16, bytes, &pos) orelse break;
        }
        out[count] = step;
        count += 1;
    }
    return count;
}

pub inline fn sheetHeaderMatchesSelectors(r: *const T.CssRuleHeader, selector_hashes: []const u64) bool {
    if (r.selector_hash != 0 and !hashesContain(selector_hashes, r.selector_hash)) return false;
    if (r.selector_hash2 != 0 and !hashesContain(selector_hashes, r.selector_hash2)) return false;
    if (r.selector_hash3 != 0 and !hashesContain(selector_hashes, r.selector_hash3)) return false;
    if (r.not_hash != 0 and hashesContain(selector_hashes, r.not_hash)) return false;
    return true;
}

fn ruleMatchesMedia(r: *const T.CssRuleHeader, env: T.CssEnv, vw_ok: bool) bool {
    if (r.media_min_w > 0.0 and (!vw_ok or env.viewport_w < r.media_min_w)) return false;
    if (r.media_max_w > 0.0 and (!vw_ok or env.viewport_w > r.media_max_w)) return false;
    if (r.media_dark == 1 and !env.dark_mode) return false;
    if (r.media_dark == 0 and env.dark_mode) return false;
    if (r.media_reduced_motion == 1 and !env.reduced_motion) return false;
    if (r.media_reduced_motion == 0 and env.reduced_motion) return false;
    return true;
}

fn stepMatchesDomNode(step: *const ExtStep, node_id: u32, ctx: anytype, ignore_hover: bool) bool {
    for (0..step.hash_count) |i| {
        if (!ctx.nodeMatchesHash(node_id, step.hashes[i])) return false;
    }
    if (step.not_hash != 0 and ctx.nodeMatchesHash(node_id, step.not_hash)) return false;
    if (step.state_mask != 0 or step.not_state_mask != 0) {
        const hover_u8: u8 = @intCast(@intFromEnum(T.StateFlags.hover));
        const sf = ctx.nodeStateFlags(node_id);
        const req: u32 = if (ignore_hover) (@as(u32, step.state_mask & ~hover_u8)) else @as(u32, step.state_mask);
        const forb: u32 = if (ignore_hover) (@as(u32, step.not_state_mask & ~hover_u8)) else @as(u32, step.not_state_mask);
        if ((sf & req) != req) return false;
        if ((sf & forb) != 0) return false;
    }
    if ((step.pseudo_flags & T.PseudoFlags.structural_mask) != 0) {
        if (!matchesStructural(step.pseudo_flags, step.nth_a, step.nth_b, ctx.nodeStructuralInfo(node_id))) return false;
    }
    return true;
}

fn matchExtStepsDom(steps: []const ExtStep, idx: usize, cur_node: u32, ctx: anytype, ignore_hover: bool) bool {
    if (idx >= steps.len) return true;
    const st = &steps[idx];
    switch (st.combinator) {
        .subject_extra => {
            if (!stepMatchesDomNode(st, cur_node, ctx, ignore_hover)) return false;
            return matchExtStepsDom(steps, idx + 1, cur_node, ctx, ignore_hover);
        },
        .child => {
            const p = ctx.nodeParent(cur_node) orelse return false;
            if (!stepMatchesDomNode(st, p, ctx, ignore_hover)) return false;
            return matchExtStepsDom(steps, idx + 1, p, ctx, ignore_hover);
        },
        .descendant => {
            var anc_opt = ctx.nodeParent(cur_node);
            var guard: usize = 0;
            while (anc_opt) |anc| : (guard += 1) {
                if (guard >= 512) break;
                if (stepMatchesDomNode(st, anc, ctx, ignore_hover)) {
                    if (matchExtStepsDom(steps, idx + 1, anc, ctx, ignore_hover)) return true;
                }
                anc_opt = ctx.nodeParent(anc);
            }
            return false;
        },
    }
}

pub fn sheetNodeAffectedByHover(
    sheet: *const T.CssStyleSheet,
    node_id: u32,
    subject_hashes: []const u64,
    ctx: anytype,
) bool {
    const hover_bit: u32 = @intFromEnum(T.StateFlags.hover);
    const hover_u8: u8 = @intCast(hover_bit);
    const rc: usize = @min(sheet.rule_count, T.MAX_RULES);

    var struct_loaded = false;
    var struct_info = T.StructuralInfo{};

    for (0..rc) |i| {
        const r = &sheet.rule_headers[i];
        const subj_has_hover = ((r.state_mask & hover_bit) != 0) or ((r.not_state_mask & hover_u8) != 0);
        const anc_has_hover = (r.pseudo_flags & T.PseudoFlags.ancestor_hover) != 0;
        if (!subj_has_hover and !anc_has_hover) continue;

        if (subj_has_hover and sheetHeaderMatchesSelectors(r, subject_hashes)) {
            var ok = true;
            if ((r.pseudo_flags & T.PseudoFlags.structural_mask) != 0) {
                if (!struct_loaded) {
                    struct_info = ctx.nodeStructuralInfo(node_id);
                    struct_loaded = true;
                }
                if (!matchesStructural(r.pseudo_flags, r.nth_a, r.nth_b, struct_info)) ok = false;
            }
            if (ok and r.ext_sel_len > 0) {
                const off: usize = r.payload_offset;
                const ext_end: usize = @min(T.SHEET_PAYLOAD_CAP, off + r.ext_sel_len);
                if (off < ext_end) {
                    var steps: [MAX_EXT_STEPS]ExtStep = undefined;
                    const sn = decodeExtSteps(sheet.payload[off..ext_end], &steps);
                    if (!matchExtStepsDom(steps[0..sn], 0, node_id, ctx, true)) ok = false;
                }
            }
            if (ok) return true;
        }

        if (anc_has_hover and r.ext_sel_len > 0) {
            const off: usize = r.payload_offset;
            const ext_end: usize = @min(T.SHEET_PAYLOAD_CAP, off + r.ext_sel_len);
            if (off < ext_end) {
                var steps: [MAX_EXT_STEPS]ExtStep = undefined;
                const sn = decodeExtSteps(sheet.payload[off..ext_end], &steps);
                for (0..sn) |si| {
                    const st = &steps[si];
                    if (st.combinator != .subject_extra and
                        (((st.state_mask & hover_u8) != 0) or ((st.not_state_mask & hover_u8) != 0)))
                    {
                        if (stepMatchesDomNode(st, node_id, ctx, true)) return true;
                    }
                }
            }
        }
    }
    return false;
}

pub fn sheetResolveWithCtx(
    sheet: *const T.CssStyleSheet,
    base: *const T.CssStyle,
    node_id: u32,
    subject_hashes: []const u64,
    state_flags: u32,
    ctx: anytype,
    env: T.CssEnv,
) T.CssStyle {
    var out = base.*;
    var matched: [T.MAX_RULES]u16 = undefined;
    var mn: usize = 0;

    const rc: usize = @min(sheet.rule_count, T.MAX_RULES);
    const vw_ok = math.isFinite(env.viewport_w);
    var struct_loaded = false;
    var struct_info = T.StructuralInfo{};

    for (0..rc) |i| {
        const r = &sheet.rule_headers[i];
        if (!sheetHeaderMatchesSelectors(r, subject_hashes)) continue;
        if ((state_flags & r.state_mask) != r.state_mask) continue;
        if ((state_flags & @as(u32, r.not_state_mask)) != 0) continue;
        if (!ruleMatchesMedia(r, env, vw_ok)) continue;

        if ((r.pseudo_flags & T.PseudoFlags.structural_mask) != 0) {
            if (!struct_loaded) {
                struct_info = ctx.nodeStructuralInfo(node_id);
                struct_loaded = true;
            }
            if (!matchesStructural(r.pseudo_flags, r.nth_a, r.nth_b, struct_info)) continue;
        }

        if (r.ext_sel_len > 0) {
            const off: usize = r.payload_offset;
            const ext_end: usize = @min(T.SHEET_PAYLOAD_CAP, off + r.ext_sel_len);
            if (off >= ext_end) continue;
            var steps: [MAX_EXT_STEPS]ExtStep = undefined;
            const sn = decodeExtSteps(sheet.payload[off..ext_end], &steps);
            if (!matchExtStepsDom(steps[0..sn], 0, node_id, ctx, false)) continue;
        }

        matched[mn] = @intCast(i);
        mn += 1;
    }

    // Stable insertion sort by specificity ascending (preserving source order on ties)
    var i: usize = 1;
    while (i < mn) : (i += 1) {
        const key = matched[i];
        const kspec = sheet.rule_headers[key].specificity;
        var j = i;
        while (j > 0 and sheet.rule_headers[matched[j - 1]].specificity > kspec) : (j -= 1) {
            matched[j] = matched[j - 1];
        }
        matched[j] = key;
    }

    for (0..mn) |k| {
        const h = &sheet.rule_headers[matched[k]];
        const off: usize = h.payload_offset;
        const end: usize = @min(T.SHEET_PAYLOAD_CAP, off + h.payload_len);
        const prop_off: usize = @min(end, off + h.ext_sel_len);
        if (prop_off <= end) {
            applyRulePayload(&out, sheet.payload[prop_off..end], h.inherit_mask);
        }
    }
    return out;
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

    const rc: usize = @min(sheet.rule_count, T.MAX_RULES);
    const vw_ok = math.isFinite(env.viewport_w);

    for (0..rc) |i| {
        const r = &sheet.rule_headers[i];
        // Combinator & structural rules require DOM tree topology
        if ((r.pseudo_flags & (T.PseudoFlags.has_combinator | T.PseudoFlags.structural_mask)) != 0) continue;
        if (!sheetHeaderMatchesSelectors(r, selector_hashes)) continue;
        if ((state_flags & r.state_mask) != r.state_mask) continue;
        if ((state_flags & @as(u32, r.not_state_mask)) != 0) continue;
        if (!ruleMatchesMedia(r, env, vw_ok)) continue;

        if (r.ext_sel_len > 0) {
            const off: usize = r.payload_offset;
            const ext_end: usize = @min(T.SHEET_PAYLOAD_CAP, off + r.ext_sel_len);
            if (off >= ext_end) continue;
            var steps: [MAX_EXT_STEPS]ExtStep = undefined;
            const sn = decodeExtSteps(sheet.payload[off..ext_end], &steps);
            var ext_ok = true;
            for (0..sn) |si| {
                const st = &steps[si];
                if (st.combinator != .subject_extra) {
                    ext_ok = false;
                    break;
                }
                for (0..st.hash_count) |hi| {
                    if (!hashesContain(selector_hashes, st.hashes[hi])) {
                        ext_ok = false;
                        break;
                    }
                }
                if (!ext_ok) break;
            }
            if (!ext_ok) continue;
        }

        matched[mn] = @intCast(i);
        mn += 1;
    }

    // Stable insertion sort by specificity ascending (preserving source order on ties)
    var i: usize = 1;
    while (i < mn) : (i += 1) {
        const key = matched[i];
        const kspec = sheet.rule_headers[key].specificity;
        var j = i;
        while (j > 0 and sheet.rule_headers[matched[j - 1]].specificity > kspec) : (j -= 1) {
            matched[j] = matched[j - 1];
        }
        matched[j] = key;
    }

    for (0..mn) |k| {
        const h = &sheet.rule_headers[matched[k]];
        const off: usize = h.payload_offset;
        const end: usize = @min(T.SHEET_PAYLOAD_CAP, off + h.payload_len);
        const prop_off: usize = @min(end, off + h.ext_sel_len);
        if (prop_off <= end) {
            applyRulePayload(&out, sheet.payload[prop_off..end], h.inherit_mask);
        }
    }
    return out;
}

// =========================================================================
// 2. CSS Timing Functions, Compact Pooled Transitions & @keyframes Engine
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
    a.reduced_motion = false;
    a.any_active = false;
    a._pad0 = .{ 0, 0 };
    a.next_kf_id = 1;
    a.frame_counter = 0;
    a._pad1 = 0;
    for (0..T.MAX_ANIM_SLOTS) |i| {
        a.slots[i] = .{};
    }
    for (0..T.MAX_KEYFRAME_DEFS) |i| {
        a.keyframe_defs[i] = .{};
    }
    @memset(&a.snap_flags, 0);
    @memset(&a.xform_used, 0);
    @memset(&a.grad_used, 0);
    @memset(&a.shadow_used, 0);
}

fn freeXform(a: *T.CssAnimator, idx: u16) void {
    if (idx < T.MAX_ANIM_XFORMS) a.xform_used[idx] = 0;
}

fn allocXform(a: *T.CssAnimator, xf: *const T.CssTransform) u16 {
    for (0..T.MAX_ANIM_XFORMS) |i| {
        if (a.xform_used[i] == 0) {
            a.xform_used[i] = 1;
            a.xforms[i] = xf.*;
            return @intCast(i);
        }
    }
    return T.ANIM_NO_SLOT;
}

fn freeGrad(a: *T.CssAnimator, idx: u16) void {
    if (idx < T.MAX_ANIM_GRADS) a.grad_used[idx] = 0;
}

fn allocGrad(a: *T.CssAnimator, g: *const T.CssGradient) u16 {
    for (0..T.MAX_ANIM_GRADS) |i| {
        if (a.grad_used[i] == 0) {
            a.grad_used[i] = 1;
            a.grads[i] = g.*;
            return @intCast(i);
        }
    }
    return T.ANIM_NO_SLOT;
}

fn freeShadows(a: *T.CssAnimator, idx: u16) void {
    if (idx < T.MAX_ANIM_SHADOWS) a.shadow_used[idx] = 0;
}

fn allocShadows(a: *T.CssAnimator, st: *const T.CssStyle) u16 {
    for (0..T.MAX_ANIM_SHADOWS) |i| {
        if (a.shadow_used[i] == 0) {
            a.shadow_used[i] = 1;
            a.shadow_lists[i] = .{ .shadows = st.shadows, .count = st.shadow_count };
            return @intCast(i);
        }
    }
    return T.ANIM_NO_SLOT;
}

fn freeSnap(a: *T.CssAnimator, idx: u16) void {
    if (idx >= T.MAX_ANIM_SNAPS) return;
    if (a.snap_flags[idx] == 0) return;
    freeXform(a, a.snaps[idx].xform_idx);
    freeGrad(a, a.snaps[idx].grad_idx);
    freeShadows(a, a.snaps[idx].shadow_idx);
    a.snaps[idx].xform_idx = T.ANIM_NO_SLOT;
    a.snaps[idx].grad_idx = T.ANIM_NO_SLOT;
    a.snaps[idx].shadow_idx = T.ANIM_NO_SLOT;
    a.snap_flags[idx] = 0;
}

fn evictOldestSlotSnap(a: *T.CssAnimator, protected_slot: ?usize) ?u16 {
    var best_slot: ?usize = null;
    var best_frame: u32 = math.maxInt(u32);
    // Prefer evicting an inactive slot first, then oldest active slot
    for (0..2) |pass| {
        for (0..T.MAX_ANIM_SLOTS) |i| {
            if (protected_slot != null and i == protected_slot.?) continue;
            const sl = &a.slots[i];
            if (!sl.used) continue;
            if (sl.target_snap == T.ANIM_NO_SLOT and sl.from_snap == T.ANIM_NO_SLOT) continue;
            if (pass == 0 and sl.trans_active) continue;
            if (sl.last_seen_frame < best_frame) {
                best_frame = sl.last_seen_frame;
                best_slot = i;
            }
        }
        if (best_slot != null) break;
    }
    if (best_slot) |si| {
        const sl = &a.slots[si];
        const freed = if (sl.target_snap != T.ANIM_NO_SLOT) sl.target_snap else sl.from_snap;
        freeSnap(a, sl.target_snap);
        freeSnap(a, sl.from_snap);
        sl.target_snap = T.ANIM_NO_SLOT;
        sl.from_snap = T.ANIM_NO_SLOT;
        sl.trans_active = false;
        sl.used = false;
        return freed;
    }
    return null;
}

fn allocSnapIdx(a: *T.CssAnimator, flag: u8, protected_slot: ?usize) ?u16 {
    for (0..T.MAX_ANIM_SNAPS) |i| {
        if (a.snap_flags[i] == 0) {
            a.snap_flags[i] = flag;
            a.snaps[i] = .{};
            return @intCast(i);
        }
    }
    if (evictOldestSlotSnap(a, protected_slot)) |reclaimed| {
        a.snap_flags[reclaimed] = flag;
        a.snaps[reclaimed] = .{};
        return reclaimed;
    }
    return null;
}

fn writeStyleIntoSnap(a: *T.CssAnimator, snap_idx: u16, st: *const T.CssStyle) void {
    const sn = &a.snaps[snap_idx];
    const old_xf = sn.xform_idx;
    const old_gr = sn.grad_idx;
    const old_sh = sn.shadow_idx;

    sn.explicit_mask = st.explicit_mask;
    sn.opacity = st.opacity;
    sn.corner_squircle = st.corner_squircle;
    sn.font_weight = st.typo.font_weight;
    sn.letter_spacing = st.typo.letter_spacing;
    sn.word_spacing = st.typo.word_spacing;
    sn.bg_color = st.bg_color;
    sn.typo_color = st.typo.color;
    sn.font_size = st.typo.font_size;
    sn.width = st.width;
    sn.height = st.height;
    sn.row_gap = st.row_gap;
    sn.col_gap = st.col_gap;
    sn.padding = st.padding;
    sn.margin = st.margin;
    sn.inset = st.inset;
    sn.border_radius = st.border_radius;
    sn.border_width = st.border_width;
    sn.border_color = st.border_color;
    sn.filter = st.filter;
    sn.backdrop_filter = st.backdrop_filter;
    sn.display = @intCast(@min(st.display, 255));
    sn.visibility = @intCast(@min(st.visibility, 255));

    const has_xf = st.transform.op_count > 0 or st.transform.has_raw_matrix;
    if (has_xf) {
        if (old_xf < T.MAX_ANIM_XFORMS) {
            a.xforms[old_xf] = st.transform;
            sn.xform_idx = old_xf;
        } else {
            sn.xform_idx = allocXform(a, &st.transform);
        }
    } else {
        freeXform(a, old_xf);
        sn.xform_idx = T.ANIM_NO_SLOT;
    }

    const has_gr = st.bg_gradient.type != 0 and st.bg_gradient.stop_count > 0;
    if (has_gr) {
        if (old_gr < T.MAX_ANIM_GRADS) {
            a.grads[old_gr] = st.bg_gradient;
            sn.grad_idx = old_gr;
        } else {
            sn.grad_idx = allocGrad(a, &st.bg_gradient);
        }
    } else {
        freeGrad(a, old_gr);
        sn.grad_idx = T.ANIM_NO_SLOT;
    }

    const has_sh = st.shadow_count > 0;
    if (has_sh) {
        if (old_sh < T.MAX_ANIM_SHADOWS) {
            a.shadow_lists[old_sh] = .{ .shadows = st.shadows, .count = st.shadow_count };
            sn.shadow_idx = old_sh;
        } else {
            sn.shadow_idx = allocShadows(a, st);
        }
    } else {
        freeShadows(a, old_sh);
        sn.shadow_idx = T.ANIM_NO_SLOT;
    }
}

fn applySnapToStyle(a: *const T.CssAnimator, base: *const T.CssStyle, snap_idx: u16) T.CssStyle {
    var out = base.*;
    if (snap_idx >= T.MAX_ANIM_SNAPS) return out;
    const sn = &a.snaps[snap_idx];
    out.opacity = sn.opacity;
    out.corner_squircle = sn.corner_squircle;
    out.typo.font_weight = sn.font_weight;
    out.typo.letter_spacing = sn.letter_spacing;
    out.typo.word_spacing = sn.word_spacing;
    out.bg_color = sn.bg_color;
    out.typo.color = sn.typo_color;
    out.typo.font_size = sn.font_size;
    out.width = sn.width;
    out.height = sn.height;
    out.row_gap = sn.row_gap;
    out.col_gap = sn.col_gap;
    out.padding = sn.padding;
    out.margin = sn.margin;
    out.inset = sn.inset;
    out.border_radius = sn.border_radius;
    out.border_width = sn.border_width;
    out.border_color = sn.border_color;
    out.filter = sn.filter;
    out.backdrop_filter = sn.backdrop_filter;
    if (sn.xform_idx < T.MAX_ANIM_XFORMS) {
        out.transform = a.xforms[sn.xform_idx];
    } else {
        out.transform.op_count = 0;
        out.transform.has_raw_matrix = false;
    }
    if (sn.grad_idx < T.MAX_ANIM_GRADS) {
        out.bg_gradient = a.grads[sn.grad_idx];
    } else {
        out.bg_gradient.type = 0;
        out.bg_gradient.stop_count = 0;
    }
    if (sn.shadow_idx < T.MAX_ANIM_SHADOWS) {
        out.shadows = a.shadow_lists[sn.shadow_idx].shadows;
        out.shadow_count = a.shadow_lists[sn.shadow_idx].count;
    } else {
        out.shadow_count = 0;
    }
    return out;
}

fn mergeKeyframeSnap(a: *const T.CssAnimator, base: *const T.CssStyle, snap_idx: u16) T.CssStyle {
    var out = base.*;
    if (snap_idx >= T.MAX_ANIM_SNAPS) return out;
    const sn = &a.snaps[snap_idx];
    const m = sn.explicit_mask;
    if (m == 0) return out;

    if ((m & T.propBit(.display)) != 0) out.display = sn.display;
    if ((m & T.propBit(.visibility)) != 0) out.visibility = sn.visibility;
    if ((m & T.propBit(.opacity)) != 0) out.opacity = sn.opacity;
    if ((m & T.propBit(.corner_squircle)) != 0) out.corner_squircle = sn.corner_squircle;
    if ((m & T.propBit(.bg_color)) != 0) out.bg_color = sn.bg_color;
    if ((m & T.propBit(.color)) != 0) out.typo.color = sn.typo_color;
    if ((m & T.propBit(.font_size)) != 0) out.typo.font_size = sn.font_size;
    if ((m & T.propBit(.font_weight)) != 0) out.typo.font_weight = sn.font_weight;
    if ((m & T.propBit(.letter_spacing)) != 0) out.typo.letter_spacing = sn.letter_spacing;
    if ((m & T.propBit(.word_spacing)) != 0) out.typo.word_spacing = sn.word_spacing;
    if ((m & T.propBit(.width)) != 0) out.width = sn.width;
    if ((m & T.propBit(.height)) != 0) out.height = sn.height;
    if ((m & T.propBit(.gap)) != 0) {
        out.row_gap = sn.row_gap;
        out.col_gap = sn.col_gap;
    }
    if ((m & T.propBit(.padding)) != 0) out.padding = sn.padding;
    if ((m & T.propBit(.margin)) != 0) out.margin = sn.margin;
    if ((m & T.propBit(.inset)) != 0) out.inset = sn.inset;
    if ((m & T.propBit(.border_radius)) != 0) out.border_radius = sn.border_radius;
    if ((m & T.propBit(.border_width)) != 0) out.border_width = sn.border_width;
    if ((m & T.propBit(.border_color)) != 0) out.border_color = sn.border_color;
    if ((m & T.propBit(.filter)) != 0) out.filter = sn.filter;
    if ((m & T.propBit(.backdrop_filter)) != 0) out.backdrop_filter = sn.backdrop_filter;
    if ((m & T.propBit(.transform)) != 0) {
        if (sn.xform_idx < T.MAX_ANIM_XFORMS) {
            out.transform.ops = a.xforms[sn.xform_idx].ops;
            out.transform.op_count = a.xforms[sn.xform_idx].op_count;
            out.transform.has_raw_matrix = a.xforms[sn.xform_idx].has_raw_matrix;
            out.transform.raw_matrix = a.xforms[sn.xform_idx].raw_matrix;
        } else {
            out.transform.op_count = 0;
            out.transform.has_raw_matrix = false;
        }
    }
    if ((m & T.propBit(.bg_gradient)) != 0) {
        if (sn.grad_idx < T.MAX_ANIM_GRADS) {
            out.bg_gradient = a.grads[sn.grad_idx];
        } else {
            out.bg_gradient.type = 0;
            out.bg_gradient.stop_count = 0;
        }
    }
    if ((m & T.propBit(.box_shadow)) != 0) {
        if (sn.shadow_idx < T.MAX_ANIM_SHADOWS) {
            out.shadows = a.shadow_lists[sn.shadow_idx].shadows;
            out.shadow_count = a.shadow_lists[sn.shadow_idx].count;
        } else {
            out.shadow_count = 0;
        }
    }
    out.explicit_mask |= m;
    return out;
}

pub fn animatorRegisterKeyframes(a: *T.CssAnimator, frames: []const T.CssKeyframe) u32 {
    if (frames.len == 0) return 0;
    for (0..T.MAX_KEYFRAME_DEFS) |i| {
        if (!a.keyframe_defs[i].used) {
            const n = @min(frames.len, T.MAX_KEYFRAMES);
            // Sort indices ascending by clamped offset
            var order: [T.MAX_KEYFRAMES]usize = undefined;
            for (0..n) |k| order[k] = k;
            var s: usize = 1;
            while (s < n) : (s += 1) {
                const key = order[s];
                const koff = T.clamp01(frames[key].offset);
                var j = s;
                while (j > 0 and T.clamp01(frames[order[j - 1]].offset) > koff) : (j -= 1) {
                    order[j] = order[j - 1];
                }
                order[j] = key;
            }

            var kf = T.CssKeyframes{ .frame_count = @intCast(n), .used = true };
            var ok = true;
            for (0..n) |k| {
                const src = &frames[order[k]];
                const sidx = allocSnapIdx(a, 2, null) orelse {
                    ok = false;
                    break;
                };
                writeStyleIntoSnap(a, sidx, &src.style);
                kf.frame_snaps[k] = sidx;
                kf.frame_offsets[k] = T.clamp01(src.offset);
                kf.frame_timings[k] = src.timing;
            }
            if (!ok) {
                for (0..n) |k| freeSnap(a, kf.frame_snaps[k]);
                return 0;
            }
            const id = a.next_kf_id;
            a.next_kf_id +%= 1;
            if (a.next_kf_id == 0) a.next_kf_id = 1;
            kf.id = id;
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

fn snapChangedForProperty(a: *const T.CssAnimator, snap_idx: u16, b: *const T.CssStyle, prop: u32) bool {
    if (snap_idx >= T.MAX_ANIM_SNAPS) return true;
    const sn = &a.snaps[snap_idx];
    const all = (prop == 0);

    if (all or prop == 1) {
        if (@abs(sn.opacity - b.opacity) > 1e-4) return true;
    }
    if (all or prop == 2) {
        if (colorDiff(sn.bg_color, b.bg_color)) return true;
        const has_gr_a = sn.grad_idx < T.MAX_ANIM_GRADS;
        const has_gr_b = b.bg_gradient.type != 0 and b.bg_gradient.stop_count > 0;
        if (has_gr_a != has_gr_b) return true;
        if (has_gr_a) {
            const ga = &a.grads[sn.grad_idx];
            if (ga.type != b.bg_gradient.type or ga.stop_count != b.bg_gradient.stop_count or
                @abs(ga.angle_deg - b.bg_gradient.angle_deg) > 1e-2) return true;
            for (0..@min(ga.stop_count, T.MAX_GRADIENT_STOPS)) |i| {
                if (colorDiff(ga.stops[i].color, b.bg_gradient.stops[i].color) or
                    @abs(ga.stops[i].position - b.bg_gradient.stops[i].position) > 1e-3) return true;
            }
        }
    }
    if (all or prop == 3) {
        if (colorDiff(sn.typo_color, b.typo.color)) return true;
    }
    if (all or prop == 4) {
        for (0..4) |i| {
            if (colorDiff(sn.border_color[i], b.border_color[i]) or @abs(sn.border_width[i] - b.border_width[i]) > 1e-3) return true;
        }
    }
    if (all or prop == 5) {
        if (@abs(sn.corner_squircle - b.corner_squircle) > 1e-3) return true;
        for (0..4) |i| {
            if (lenDiff(sn.border_radius[i], b.border_radius[i])) return true;
        }
    }
    if (all or prop == 6) {
        const has_a = sn.xform_idx < T.MAX_ANIM_XFORMS;
        const has_b = b.transform.op_count > 0 or b.transform.has_raw_matrix;
        if (has_a != has_b) return true;
        if (has_a) {
            const xa = &a.xforms[sn.xform_idx];
            if (xa.op_count != b.transform.op_count or xa.has_raw_matrix != b.transform.has_raw_matrix) return true;
            if (xa.has_raw_matrix) {
                for (0..16) |k| {
                    if (@abs(xa.raw_matrix[k] - b.transform.raw_matrix[k]) > 1e-4) return true;
                }
            }
            for (0..@min(xa.op_count, T.MAX_TRANSFORM_OPS)) |i| {
                const oa = xa.ops[i];
                const ob = b.transform.ops[i];
                if (oa.kind != ob.kind or lenDiff(oa.x, ob.x) or lenDiff(oa.y, ob.y) or
                    @abs(oa.a - ob.a) > 1e-3 or @abs(oa.b - ob.b) > 1e-3 or @abs(oa.c - ob.c) > 1e-3 or @abs(oa.d - ob.d) > 1e-3)
                {
                    return true;
                }
            }
        }
    }
    if (all or prop == 7) {
        const sc_a: u32 = if (sn.shadow_idx < T.MAX_ANIM_SHADOWS) a.shadow_lists[sn.shadow_idx].count else 0;
        if (sc_a != b.shadow_count) return true;
        if (sc_a > 0) {
            const sha = &a.shadow_lists[sn.shadow_idx].shadows;
            for (0..@min(sc_a, T.MAX_SHADOWS)) |i| {
                if (@abs(sha[i].offset_x - b.shadows[i].offset_x) > 1e-3 or
                    @abs(sha[i].offset_y - b.shadows[i].offset_y) > 1e-3 or
                    @abs(sha[i].blur_radius - b.shadows[i].blur_radius) > 1e-3 or
                    @abs(sha[i].spread_radius - b.shadows[i].spread_radius) > 1e-3 or
                    colorDiff(sha[i].color, b.shadows[i].color))
                {
                    return true;
                }
            }
        }
    }
    if (all or prop == 8) {
        if (@abs(sn.filter.blur_px - b.filter.blur_px) > 1e-2 or
            @abs(sn.filter.brightness - b.filter.brightness) > 1e-3 or
            @abs(sn.filter.contrast - b.filter.contrast) > 1e-3 or
            @abs(sn.filter.saturate - b.filter.saturate) > 1e-3 or
            @abs(sn.filter.grayscale - b.filter.grayscale) > 1e-3 or
            @abs(sn.filter.sepia - b.filter.sepia) > 1e-3 or
            @abs(sn.filter.invert - b.filter.invert) > 1e-3 or
            @abs(sn.filter.hue_rotate_deg - b.filter.hue_rotate_deg) > 1e-2 or
            @abs(sn.backdrop_filter.blur_px - b.backdrop_filter.blur_px) > 1e-2)
        {
            return true;
        }
    }
    if (all or prop == 9) {
        if (lenDiff(sn.width, b.width) or lenDiff(sn.height, b.height) or
            lenDiff(sn.row_gap, b.row_gap) or lenDiff(sn.col_gap, b.col_gap) or
            lenDiff(sn.font_size, b.typo.font_size)) return true;
        for (0..4) |i| {
            if (lenDiff(sn.padding[i], b.padding[i]) or lenDiff(sn.margin[i], b.margin[i]) or lenDiff(sn.inset[i], b.inset[i])) return true;
        }
    }
    return false;
}

const SlotLookup = struct {
    idx: usize,
    existed: bool,
};

fn findOrAllocSlot(a: *T.CssAnimator, key: u64) SlotLookup {
    var empty: ?usize = null;
    var oldest_idx: usize = 0;
    var oldest_frame: u32 = math.maxInt(u32);
    for (0..T.MAX_ANIM_SLOTS) |i| {
        if (a.slots[i].used and a.slots[i].node_key == key) {
            a.slots[i].last_seen_frame = a.frame_counter;
            return .{ .idx = i, .existed = true };
        }
        if (!a.slots[i].used and empty == null) empty = i;
        if (a.slots[i].used and a.slots[i].last_seen_frame < oldest_frame) {
            oldest_frame = a.slots[i].last_seen_frame;
            oldest_idx = i;
        }
    }
    const idx = empty orelse blk: {
        freeSnap(a, a.slots[oldest_idx].target_snap);
        freeSnap(a, a.slots[oldest_idx].from_snap);
        break :blk oldest_idx;
    };
    a.slots[idx] = .{ .node_key = key, .last_seen_frame = a.frame_counter, .used = true };
    return .{ .idx = idx, .existed = false };
}

fn findMatchingTransition(a: *const T.CssAnimator, snap_idx: u16, target: *const T.CssStyle) ?T.CssTransition {
    const tc: usize = @min(target.transition_count, T.MAX_TRANSITIONS);
    for (0..tc) |i| {
        if (snapChangedForProperty(a, snap_idx, target, target.transitions[i].property)) {
            return target.transitions[i];
        }
    }
    return null;
}

fn filterTransitionStyle(target: *const T.CssStyle, lerped: *const T.CssStyle, prop: u8) T.CssStyle {
    if (prop == 0) return lerped.*;
    var out = target.*;
    switch (prop) {
        1 => out.opacity = lerped.opacity,
        2 => {
            out.bg_color = lerped.bg_color;
            out.bg_gradient = lerped.bg_gradient;
        },
        3 => out.typo.color = lerped.typo.color,
        4 => {
            out.border_color = lerped.border_color;
            out.border_width = lerped.border_width;
        },
        5 => {
            out.border_radius = lerped.border_radius;
            out.corner_squircle = lerped.corner_squircle;
        },
        6 => out.transform = lerped.transform,
        7 => {
            out.shadows = lerped.shadows;
            out.shadow_count = lerped.shadow_count;
        },
        8 => {
            out.filter = lerped.filter;
            out.backdrop_filter = lerped.backdrop_filter;
        },
        9 => {
            out.width = lerped.width;
            out.height = lerped.height;
            out.row_gap = lerped.row_gap;
            out.col_gap = lerped.col_gap;
            out.padding = lerped.padding;
            out.margin = lerped.margin;
            out.inset = lerped.inset;
            out.typo.font_size = lerped.typo.font_size;
        },
        else => return lerped.*,
    }
    return out;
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

    const lookup = findOrAllocSlot(a, node_key);
    const slot_idx = lookup.idx;
    const slot = &a.slots[slot_idx];
    const has_transitions = target_style.transition_count > 0;

    if (!lookup.existed) {
        slot.trans_active = false;
        slot.last_eased = 1.0;
        slot.anim_elapsed = 0.0;
        slot.anim_kf_id = target_style.animation.keyframes_id;
        if (has_transitions) {
            if (allocSnapIdx(a, 1, slot_idx)) |ti| {
                writeStyleIntoSnap(a, ti, target_style);
                slot.target_snap = ti;
            }
        }
    }

    var active = false;
    var result = target_style.*;

    // 1. CSS Transition Retargeting & Stepping (wired to anim.zig springs & cubic-bezier)
    if (has_transitions) {
        if (slot.target_snap == T.ANIM_NO_SLOT) {
            if (allocSnapIdx(a, 1, slot_idx)) |ti| {
                writeStyleIntoSnap(a, ti, target_style);
                slot.target_snap = ti;
            }
        } else if (findMatchingTransition(a, slot.target_snap, target_style)) |tr| {
            const is_spring = (tr.timing.kind == @intFromEnum(T.TimingKind.spring));
            if (is_reduced or (!is_spring and tr.duration <= 1e-4)) {
                writeStyleIntoSnap(a, slot.target_snap, target_style);
                freeSnap(a, slot.from_snap);
                slot.from_snap = T.ANIM_NO_SLOT;
                slot.trans_active = false;
                slot.last_eased = 1.0;
            } else {
                // Capture current live visual state as the new `from_snap` (C1 retargeting!)
                var cur_live = applySnapToStyle(a, target_style, slot.target_snap);
                if (slot.trans_active and slot.from_snap != T.ANIM_NO_SLOT) {
                    const prev_from = applySnapToStyle(a, target_style, slot.from_snap);
                    const lerped = T.styleLerp(&prev_from, &cur_live, slot.last_eased, border_box, env);
                    cur_live = filterTransitionStyle(&cur_live, &lerped, slot.trans_prop);
                }
                if (slot.from_snap == T.ANIM_NO_SLOT) {
                    slot.from_snap = allocSnapIdx(a, 1, slot_idx) orelse T.ANIM_NO_SLOT;
                }
                if (slot.from_snap != T.ANIM_NO_SLOT) {
                    writeStyleIntoSnap(a, slot.from_snap, &cur_live);
                    writeStyleIntoSnap(a, slot.target_snap, target_style);
                    slot.trans_elapsed = 0.0;
                    slot.trans_duration = @max(0.001, T.finiteOr(tr.duration, 0.25));
                    slot.trans_delay = @max(0.0, T.finiteOr(tr.delay, 0.0));
                    slot.trans_timing = tr.timing;
                    slot.trans_prop = @intCast(@min(tr.property, 255));
                    slot.spring_t = .{ .x = 0.0, .v = 0.0 };
                    slot.last_eased = 0.0;
                    slot.trans_active = true;
                } else {
                    writeStyleIntoSnap(a, slot.target_snap, target_style);
                    slot.trans_active = false;
                }
            }
        } else if (!slot.trans_active and snapChangedForProperty(a, slot.target_snap, target_style, 0)) {
            // Non-transitioned animatable property changed -> snap immediately!
            writeStyleIntoSnap(a, slot.target_snap, target_style);
        }
    } else if (slot.trans_active or slot.target_snap != T.ANIM_NO_SLOT) {
        freeSnap(a, slot.from_snap);
        freeSnap(a, slot.target_snap);
        slot.from_snap = T.ANIM_NO_SLOT;
        slot.target_snap = T.ANIM_NO_SLOT;
        slot.trans_active = false;
    }

    if (slot.trans_active and slot.from_snap != T.ANIM_NO_SLOT and slot.target_snap != T.ANIM_NO_SLOT) {
        if (is_reduced) {
            freeSnap(a, slot.from_snap);
            slot.from_snap = T.ANIM_NO_SLOT;
            slot.trans_active = false;
            slot.last_eased = 1.0;
        } else {
            slot.trans_elapsed += dt;
            if (slot.trans_elapsed < slot.trans_delay) {
                const from_s = applySnapToStyle(a, target_style, slot.from_snap);
                result = filterTransitionStyle(target_style, &from_s, slot.trans_prop);
                slot.last_eased = 0.0;
                active = true;
            } else if (slot.trans_timing.kind == @intFromEnum(T.TimingKind.spring)) {
                const cfg = anim.SpringConfig{
                    .omega = @max(1.0, T.finiteOr(slot.trans_timing.p0, 26.0)),
                    .zeta = @max(0.1, T.finiteOr(slot.trans_timing.p1, 1.0)),
                };
                anim.springStep(&slot.spring_t, 1.0, cfg, dt);
                if (@abs(slot.spring_t.x - 1.0) <= 1e-3 and @abs(slot.spring_t.v) <= 1e-2) {
                    freeSnap(a, slot.from_snap);
                    slot.from_snap = T.ANIM_NO_SLOT;
                    slot.trans_active = false;
                    slot.last_eased = 1.0;
                } else {
                    const from_s = applySnapToStyle(a, target_style, slot.from_snap);
                    const tgt_s = applySnapToStyle(a, target_style, slot.target_snap);
                    slot.last_eased = slot.spring_t.x;
                    const lerped = T.styleLerp(&from_s, &tgt_s, slot.spring_t.x, border_box, env);
                    result = filterTransitionStyle(target_style, &lerped, slot.trans_prop);
                    active = true;
                }
            } else {
                const t_raw = (slot.trans_elapsed - slot.trans_delay) / slot.trans_duration;
                if (t_raw >= 1.0) {
                    freeSnap(a, slot.from_snap);
                    slot.from_snap = T.ANIM_NO_SLOT;
                    slot.trans_active = false;
                    slot.last_eased = 1.0;
                } else {
                    const eased = evalTiming(slot.trans_timing, t_raw);
                    const from_s = applySnapToStyle(a, target_style, slot.from_snap);
                    const tgt_s = applySnapToStyle(a, target_style, slot.target_snap);
                    slot.last_eased = eased;
                    const lerped = T.styleLerp(&from_s, &tgt_s, eased, border_box, env);
                    result = filterTransitionStyle(target_style, &lerped, slot.trans_prop);
                    active = true;
                }
            }
        }
    }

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
                        const last_iter_odd = if (!infinite)
                            (@mod(@max(0.0, @ceil(max_iters) - 1.0), 2.0) >= 1.0)
                        else
                            false;
                        const rev = (dir == .reverse) or
                            (dir == .alternate and last_iter_odd) or
                            (dir == .alternate_reverse and !last_iter_odd);
                        progress = if (rev) 0.0 else 1.0;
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
                            const last_iter_odd = @mod(@max(0.0, @ceil(max_iters) - 1.0), 2.0) >= 1.0;
                            const rem = max_iters - @floor(max_iters);
                            var p = if (rem > 1e-5) rem else 1.0;
                            const rev = (dir == .reverse) or
                                (dir == .alternate and last_iter_odd) or
                                (dir == .alternate_reverse and !last_iter_odd);
                            if (rev) p = 1.0 - p;
                            progress = p;
                        }
                    } else {
                        if (!aspec.paused) active = true;
                        apply_kf = true;
                        const iter_odd = @mod(@floor(run_t), 2.0) >= 1.0;
                        var p = run_t - @floor(run_t);
                        const rev = (dir == .reverse) or
                            (dir == .alternate and iter_odd) or
                            (dir == .alternate_reverse and !iter_odd);
                        if (rev) p = 1.0 - p;
                        progress = p;
                    }
                }

                if (apply_kf) {
                    const n: usize = kf.frame_count;
                    if (progress <= kf.frame_offsets[0]) {
                        result = mergeKeyframeSnap(a, &result, kf.frame_snaps[0]);
                    } else if (progress >= kf.frame_offsets[n - 1]) {
                        result = mergeKeyframeSnap(a, &result, kf.frame_snaps[n - 1]);
                    } else {
                        var idx_a: usize = 0;
                        var idx_b: usize = n - 1;
                        for (0..n - 1) |k| {
                            if (progress >= kf.frame_offsets[k] and progress <= kf.frame_offsets[k + 1]) {
                                idx_a = k;
                                idx_b = k + 1;
                                break;
                            }
                        }
                        const off_a = kf.frame_offsets[idx_a];
                        const off_b = kf.frame_offsets[idx_b];
                        const span = off_b - off_a;
                        const local_t = if (span > 1e-5) T.clamp01((progress - off_a) / span) else 1.0;
                        const fa_timing = kf.frame_timings[idx_a];
                        const timing_fn = if (fa_timing.kind != 0 or aspec.timing.kind == 0) fa_timing else aspec.timing;
                        const eased = evalTiming(timing_fn, local_t);

                        const sa = mergeKeyframeSnap(a, &result, kf.frame_snaps[idx_a]);
                        const sb = mergeKeyframeSnap(a, &result, kf.frame_snaps[idx_b]);
                        result = T.styleLerp(&sa, &sb, eased, border_box, env);
                    }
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
