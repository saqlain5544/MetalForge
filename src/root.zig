pub const anim = @import("anim.zig");
pub const math = @import("math.zig");
pub const utf8 = @import("utf8.zig");
pub const audio = @import("audio.zig");

comptime {
    _ = anim;
    _ = math;
    _ = utf8;
    _ = audio;
}

test {
    @import("std").testing.refAllDecls(@This());
}
