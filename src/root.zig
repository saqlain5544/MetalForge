pub const anim = @import("anim.zig");
pub const math = @import("math.zig");
pub const utf8 = @import("utf8.zig");
pub const memory = @import("memory.zig");
pub const concurrent = @import("concurrent.zig");
pub const comptime_kit = @import("comptime_kit.zig");
pub const a11y = @import("a11y.zig");
pub const layout = @import("layout.zig");
pub const audio = @import("audio.zig");
pub const simd = @import("simd.zig");
pub const telemetry = @import("telemetry.zig");
pub const flexbox = @import("flexbox.zig");
pub const reactive = @import("reactive.zig");
pub const text_buffer = @import("text_buffer.zig");
pub const svg = @import("svg.zig");
pub const charts = @import("charts.zig");
pub const style = @import("style.zig");
pub const canvas = @import("canvas.zig");
pub const oklch = @import("oklch.zig");
pub const geom_physics = @import("geom_physics.zig");
pub const css = @import("css.zig");
pub const dom = @import("dom.zig");
pub const dom_tools = @import("dom_tools.zig");

comptime {
    _ = anim;
    _ = math;
    _ = utf8;
    _ = memory;
    _ = concurrent;
    _ = comptime_kit;
    _ = a11y;
    _ = layout;
    _ = audio;
    _ = simd;
    _ = telemetry;
    _ = flexbox;
    _ = reactive;
    _ = text_buffer;
    _ = svg;
    _ = charts;
    _ = style;
    _ = canvas;
    _ = oklch;
    _ = geom_physics;
    _ = css;
    _ = dom;
    _ = dom_tools;
}

test {
    @import("std").testing.refAllDecls(@This());
}
