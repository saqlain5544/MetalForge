const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // 1. Public Zig Module (`@import("metalforge")`) for downstream Zig apps
    const mf_mod = b.addModule("metalforge", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    // 2. Pure Zig C-ABI static library (`libmetalforge_zig.a`)
    const zig_lib = b.addLibrary(.{
        .name = "metalforge_zig",
        .linkage = .static,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/root.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    b.installArtifact(zig_lib);

    // 3. Native Zig unit tests (`zig build test`)
    const unit_tests = b.addTest(.{
        .root_module = mf_mod,
    });
    const run_unit_tests = b.addRunArtifact(unit_tests);
    const test_step = b.step("test", "Run all Zig unit tests (anim, math, utf8, audio)");
    test_step.dependOn(&run_unit_tests.step);

    // 4. Full macOS Metal + AppKit + CoreText Showcase App via clang linking Zig static lib
    const showcase_cmd = b.addSystemCommand(&.{
        "clang", "-O3", "-arch", "arm64", "-Wall", "-Wextra", "-fobjc-arc",
        "-Iinclude",
        "src/mf_shaders_inc.S",
        "src/mf_audio_mac.c",
        "src/mf_platform.m",
        "src/mf_metal.m",
        "src/mf_ui.m",
        "examples/showcase/main.m",
        "zig-out/lib/libmetalforge_zig.a",
        "-framework", "Cocoa",
        "-framework", "Metal",
        "-framework", "MetalKit",
        "-framework", "QuartzCore",
        "-framework", "CoreText",
        "-framework", "CoreGraphics",
        "-framework", "AudioToolbox",
        "-o", "zig-out/bin/MetalForgeShowcase",
    });
    showcase_cmd.step.dependOn(b.getInstallStep());

    const mkdir_bin = b.addSystemCommand(&.{ "mkdir", "-p", "zig-out/bin" });
    showcase_cmd.step.dependOn(&mkdir_bin.step);

    const showcase_step = b.step("showcase", "Build the interactive macOS MetalForge Showcase app");
    showcase_step.dependOn(&showcase_cmd.step);

    // 5. Full verification step: Zig unit tests + offscreen Retina GPU PNG snapshots
    const verify_cmd = b.addSystemCommand(&.{
        "zig-out/bin/MetalForgeShowcase", "--verify-shots", "zig-out/verify_shots",
    });
    verify_cmd.step.dependOn(&showcase_cmd.step);

    const verify_step = b.step("verify", "Run Zig unit tests + Retina GPU snapshot verification");
    verify_step.dependOn(&run_unit_tests.step);
    verify_step.dependOn(&verify_cmd.step);
}
