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
    if (target.result.cpu.arch == .aarch64) {
        mf_mod.addAssemblyFile(b.path("src/arm64_asm.S"));
    }

    // 2. Pure Zig C-ABI static library (`libmetalforge_zig.a`, embeds ARM64 NEON ASM on aarch64)
    const zig_mod = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    if (target.result.cpu.arch == .aarch64) {
        zig_mod.addAssemblyFile(b.path("src/arm64_asm.S"));
    }
    const zig_lib = b.addLibrary(.{
        .name = "metalforge_zig",
        .linkage = .static,
        .root_module = zig_mod,
    });
    b.installArtifact(zig_lib);

    // 3. Native Zig unit tests (`zig build test`)
    const unit_tests = b.addTest(.{
        .root_module = mf_mod,
    });
    const run_unit_tests = b.addRunArtifact(unit_tests);
    const test_step = b.step("test", "Run all Zig unit tests");
    test_step.dependOn(&run_unit_tests.step);

    const mkdir_bin = b.addSystemCommand(&.{ "mkdir", "-p", "zig-out/bin" });

    // 3b. C-ABI Integration Test Suites (`zig build test-c`)
    const test_c_step = b.step("test-c", "Compile and run all 19 C/ObjC test suites (-O2 -Wall -Wextra -Werror)");

    const c_tests = [_]struct {
        name: []const u8,
        src: []const u8,
        extra_flags: []const []const u8,
    }{
        .{ .name = "test_math", .src = "tests/test_math.c", .extra_flags = &.{"-lm"} },
        .{ .name = "test_anim", .src = "tests/test_anim.c", .extra_flags = &.{"-lm"} },
        .{ .name = "test_audio", .src = "tests/test_audio.c", .extra_flags = &.{"-lm"} },
        .{ .name = "test_memory_concurrent", .src = "tests/test_memory_concurrent.c", .extra_flags = &.{ "-lm", "-lpthread" } },
        .{ .name = "test_simd_telemetry", .src = "tests/test_simd_telemetry.c", .extra_flags = &.{"-lm"} },
        .{ .name = "test_flex_reactive", .src = "tests/test_flex_reactive.c", .extra_flags = &.{"-lm"} },
        .{ .name = "test_text_buffer", .src = "tests/test_text_buffer.c", .extra_flags = &.{"-lm"} },
        .{ .name = "test_svg_charts_style", .src = "tests/test_svg_charts_style.c", .extra_flags = &.{"-lm"} },
        .{ .name = "test_canvas", .src = "tests/test_canvas.c", .extra_flags = &.{"-lm"} },
        .{ .name = "test_oklch", .src = "tests/test_oklch.c", .extra_flags = &.{"-lm"} },
        .{ .name = "test_geom_physics", .src = "tests/test_geom_physics.c", .extra_flags = &.{"-lm"} },
        .{ .name = "test_css", .src = "tests/test_css.c", .extra_flags = &.{"-lm"} },
        .{ .name = "test_dom", .src = "tests/test_dom.c", .extra_flags = &.{"-lm"} },
        .{ .name = "test_dom_tools", .src = "tests/test_dom_tools.c", .extra_flags = &.{"-lm"} },
    };

    for (c_tests) |tc| {
        const out_bin = b.fmt("zig-out/bin/{s}", .{tc.name});
        const cc_cmd = b.addSystemCommand(&.{
            "clang", "-O2", "-arch", "arm64", "-Wall", "-Wextra", "-Werror",
            "-Iinclude",
            tc.src,
        });
        cc_cmd.addArtifactArg(zig_lib);
        cc_cmd.addArgs(tc.extra_flags);
        cc_cmd.addArgs(&.{ "-o", out_bin });
        cc_cmd.step.dependOn(&mkdir_bin.step);

        const run_cmd = b.addSystemCommand(&.{out_bin});
        run_cmd.step.dependOn(&cc_cmd.step);
        test_c_step.dependOn(&run_cmd.step);
    }

    // test_a11y_layout links src/mf_platform.m + macOS frameworks
    const platform_obj_cmd = b.addSystemCommand(&.{
        "clang", "-O2", "-arch", "arm64", "-Wall", "-Wextra", "-Werror", "-fobjc-arc",
        "-Iinclude",
        "-c", "src/mf_platform.m",
        "-o", "zig-out/bin/mf_platform_test.o",
    });
    platform_obj_cmd.step.dependOn(&mkdir_bin.step);

    const a11y_cc_cmd = b.addSystemCommand(&.{
        "clang", "-O2", "-arch", "arm64", "-Wall", "-Wextra", "-Werror",
        "-Iinclude",
        "tests/test_a11y_layout.c",
        "zig-out/bin/mf_platform_test.o",
    });
    a11y_cc_cmd.addArtifactArg(zig_lib);
    a11y_cc_cmd.addArgs(&.{
        "-framework", "Cocoa",
        "-framework", "QuartzCore",
        "-framework", "AppKit",
        "-lm",
        "-o", "zig-out/bin/test_a11y_layout",
    });
    a11y_cc_cmd.step.dependOn(&platform_obj_cmd.step);

    const a11y_run_cmd = b.addSystemCommand(&.{"zig-out/bin/test_a11y_layout"});
    a11y_run_cmd.step.dependOn(&a11y_cc_cmd.step);
    test_c_step.dependOn(&a11y_run_cmd.step);

    // test_ui_input verifies MFUICtx tap-to-click, drag commit, native trackpad/wheel scroll & pinch gestures
    const ui_input_cc_cmd = b.addSystemCommand(&.{
        "clang", "-O2", "-arch", "arm64", "-Wall", "-Wextra", "-Werror", "-fobjc-arc",
        "-Iinclude",
        "src/mf_shaders_inc.S",
        "src/mf_audio_mac.c",
        "src/mf_platform.m",
        "src/mf_metal.m",
        "src/mf_css_metal.m",
        "src/mf_dom_metal.m",
        "src/mf_ui.m",
        "tests/test_ui_input.m",
    });
    ui_input_cc_cmd.addArtifactArg(zig_lib);
    ui_input_cc_cmd.addArgs(&.{
        "-framework", "Cocoa",
        "-framework", "Metal",
        "-framework", "MetalKit",
        "-framework", "QuartzCore",
        "-framework", "CoreText",
        "-framework", "CoreGraphics",
        "-framework", "AudioToolbox",
        "-lm",
        "-o", "zig-out/bin/test_ui_input",
    });
    ui_input_cc_cmd.step.dependOn(&mkdir_bin.step);

    const ui_input_run_cmd = b.addSystemCommand(&.{"zig-out/bin/test_ui_input"});
    ui_input_run_cmd.step.dependOn(&ui_input_cc_cmd.step);
    test_c_step.dependOn(&ui_input_run_cmd.step);

    // test_css_render verifies full Metal GPU CSS Grid, gradients, Gaussian shadows, 3D transforms, images, backdrop blur & CoreText
    const css_render_cc_cmd = b.addSystemCommand(&.{
        "clang", "-O2", "-arch", "arm64", "-Wall", "-Wextra", "-Werror", "-fobjc-arc",
        "-Iinclude",
        "src/mf_shaders_inc.S",
        "src/mf_audio_mac.c",
        "src/mf_platform.m",
        "src/mf_metal.m",
        "src/mf_css_metal.m",
        "tests/test_css_render.m",
    });
    css_render_cc_cmd.addArtifactArg(zig_lib);
    css_render_cc_cmd.addArgs(&.{
        "-framework", "Cocoa",
        "-framework", "Metal",
        "-framework", "MetalKit",
        "-framework", "QuartzCore",
        "-framework", "CoreText",
        "-framework", "CoreGraphics",
        "-framework", "AudioToolbox",
        "-lm",
        "-o", "zig-out/bin/test_css_render",
    });
    css_render_cc_cmd.step.dependOn(&mkdir_bin.step);

    const css_render_run_cmd = b.addSystemCommand(&.{"zig-out/bin/test_css_render"});
    css_render_run_cmd.step.dependOn(&css_render_cc_cmd.step);
    test_c_step.dependOn(&css_render_run_cmd.step);

    // test_dom_render verifies declarative HTML + CSS + pure C event runtime + Metal GPU MFDomHost rendering
    const dom_render_cc_cmd = b.addSystemCommand(&.{
        "clang", "-O2", "-arch", "arm64", "-Wall", "-Wextra", "-Werror", "-fobjc-arc",
        "-Iinclude",
        "src/mf_shaders_inc.S",
        "src/mf_audio_mac.c",
        "src/mf_platform.m",
        "src/mf_metal.m",
        "src/mf_css_metal.m",
        "src/mf_dom_metal.m",
        "tests/test_dom_render.m",
    });
    dom_render_cc_cmd.addArtifactArg(zig_lib);
    dom_render_cc_cmd.addArgs(&.{
        "-framework", "Cocoa",
        "-framework", "Metal",
        "-framework", "MetalKit",
        "-framework", "QuartzCore",
        "-framework", "CoreText",
        "-framework", "CoreGraphics",
        "-framework", "AudioToolbox",
        "-lm",
        "-o", "zig-out/bin/test_dom_render",
    });
    dom_render_cc_cmd.step.dependOn(&mkdir_bin.step);

    const dom_render_run_cmd = b.addSystemCommand(&.{"zig-out/bin/test_dom_render"});
    dom_render_run_cmd.step.dependOn(&dom_render_cc_cmd.step);
    test_c_step.dependOn(&dom_render_run_cmd.step);

    // test_dom_app verifies the pure-C11 mf_dom_app runtime (headless snapshot, theme, a11y, images, keymap, zero leaks)
    const dom_app_test_cc_cmd = b.addSystemCommand(&.{
        "clang", "-O2", "-arch", "arm64", "-Wall", "-Wextra", "-Werror", "-fobjc-arc",
        "-Iinclude",
        "src/mf_shaders_inc.S",
        "src/mf_audio_mac.c",
        "src/mf_platform.m",
        "src/mf_metal.m",
        "src/mf_css_metal.m",
        "src/mf_dom_metal.m",
        "src/mf_dom_app.m",
        "src/mf_ui.m",
        "tests/test_dom_app.m",
    });
    dom_app_test_cc_cmd.addArtifactArg(zig_lib);
    dom_app_test_cc_cmd.addArgs(&.{
        "-framework", "Cocoa",
        "-framework", "Metal",
        "-framework", "MetalKit",
        "-framework", "QuartzCore",
        "-framework", "CoreText",
        "-framework", "CoreGraphics",
        "-framework", "AudioToolbox",
        "-lm",
        "-o", "zig-out/bin/test_dom_app",
    });
    dom_app_test_cc_cmd.step.dependOn(&mkdir_bin.step);

    const dom_app_test_run_cmd = b.addSystemCommand(&.{"zig-out/bin/test_dom_app"});
    dom_app_test_run_cmd.step.dependOn(&dom_app_test_cc_cmd.step);
    test_c_step.dependOn(&dom_app_test_run_cmd.step);

    // 3c. Core Microbenchmarks (`zig build bench`, always ReleaseFast + -O3)
    const bench_zig_lib = if (optimize == .fast)
        zig_lib
    else blk: {
        const bench_mod = b.createModule(.{
            .root_source_file = b.path("src/root.zig"),
            .target = target,
            .optimize = .fast,
        });
        if (target.result.cpu.arch == .aarch64) {
            bench_mod.addAssemblyFile(b.path("src/arm64_asm.S"));
        }
        break :blk b.addLibrary(.{
            .name = "metalforge_zig_bench",
            .linkage = .static,
            .root_module = bench_mod,
        });
    };

    const bench_cc_cmd = b.addSystemCommand(&.{
        "clang", "-O3", "-arch", "arm64", "-Wall", "-Wextra", "-Werror",
        "-Iinclude",
        "tests/bench_core.c",
    });
    bench_cc_cmd.addArtifactArg(bench_zig_lib);
    bench_cc_cmd.addArgs(&.{ "-lm", "-lpthread", "-o", "zig-out/bin/bench_core" });
    bench_cc_cmd.step.dependOn(&mkdir_bin.step);

    const bench_run_cmd = b.addSystemCommand(&.{"zig-out/bin/bench_core"});
    bench_run_cmd.step.dependOn(&bench_cc_cmd.step);

    const bench_step = b.step("bench", "Compile and run core microbenchmarks in ReleaseFast (-O3)");
    bench_step.dependOn(&bench_run_cmd.step);

    // 4. Full macOS Metal + AppKit + CoreText Showcase App via clang linking Zig static lib
    const showcase_cmd = b.addSystemCommand(&.{
        "clang", "-O3", "-arch", "arm64", "-Wall", "-Wextra", "-fobjc-arc",
        "-Iinclude",
        "src/mf_shaders_inc.S",
        "src/mf_audio_mac.c",
        "src/mf_platform.m",
        "src/mf_metal.m",
        "src/mf_css_metal.m",
        "src/mf_dom_metal.m",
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

    // 6. Full MetalForge Studio Companion App
    const companion_cmd = b.addSystemCommand(&.{
        "clang", "-O3", "-arch", "arm64", "-Wall", "-Wextra", "-fobjc-arc",
        "-Iinclude",
        "-Iexamples/companion",
        "src/mf_shaders_inc.S",
        "src/mf_audio_mac.c",
        "src/mf_platform.m",
        "src/mf_metal.m",
        "src/mf_css_metal.m",
        "src/mf_dom_metal.m",
        "src/mf_ui.m",
        "examples/companion/main.m",
        "zig-out/lib/libmetalforge_zig.a",
        "-framework", "Cocoa",
        "-framework", "Metal",
        "-framework", "MetalKit",
        "-framework", "QuartzCore",
        "-framework", "CoreText",
        "-framework", "CoreGraphics",
        "-framework", "AudioToolbox",
        "-o", "zig-out/bin/MetalForgeStudio",
    });
    companion_cmd.step.dependOn(b.getInstallStep());
    companion_cmd.step.dependOn(&mkdir_bin.step);

    const companion_step = b.step("companion", "Build the interactive macOS MetalForge Studio companion app");
    companion_step.dependOn(&companion_cmd.step);

    const verify_companion_cmd = b.addSystemCommand(&.{
        "zig-out/bin/MetalForgeStudio", "--verify-shots", "zig-out/companion_shots",
    });
    verify_companion_cmd.step.dependOn(&companion_cmd.step);

    const verify_companion_step = b.step("verify-companion", "Build and capture Retina GPU snapshots of MetalForge Studio");
    verify_companion_step.dependOn(&verify_companion_cmd.step);

    // 6b. 100% Pure-C11 Native macOS DOM Desktop App (`examples/dom_app/main.c` + `mf_dom_app`)
    const dom_app_main_obj_cmd = b.addSystemCommand(&.{
        "clang", "-std=c11", "-O3", "-arch", "arm64", "-Wall", "-Wextra", "-Werror",
        "-Iinclude",
        "-c", "examples/dom_app/main.c",
        "-o", "zig-out/bin/dom_app_main.o",
    });
    dom_app_main_obj_cmd.step.dependOn(&mkdir_bin.step);

    const dom_app_cmd = b.addSystemCommand(&.{
        "clang", "-O3", "-arch", "arm64", "-Wall", "-Wextra", "-fobjc-arc",
        "-Iinclude",
        "src/mf_shaders_inc.S",
        "src/mf_audio_mac.c",
        "src/mf_platform.m",
        "src/mf_metal.m",
        "src/mf_css_metal.m",
        "src/mf_dom_metal.m",
        "src/mf_dom_app.m",
        "src/mf_ui.m",
        "zig-out/bin/dom_app_main.o",
        "zig-out/lib/libmetalforge_zig.a",
        "-framework", "Cocoa",
        "-framework", "Metal",
        "-framework", "MetalKit",
        "-framework", "QuartzCore",
        "-framework", "CoreText",
        "-framework", "CoreGraphics",
        "-framework", "AudioToolbox",
        "-lm",
        "-o", "zig-out/bin/MetalForgeDomApp",
    });
    dom_app_cmd.step.dependOn(b.getInstallStep());
    dom_app_cmd.step.dependOn(&dom_app_main_obj_cmd.step);

    const dom_app_step = b.step("dom-app", "Build the 100% pure-C11 MetalForge Pulse DOM desktop app");
    dom_app_step.dependOn(&dom_app_cmd.step);

    const verify_dom_app_cmd = b.addSystemCommand(&.{
        "zig-out/bin/MetalForgeDomApp", "--verify-shots", "zig-out/dom_app_shots",
    });
    verify_dom_app_cmd.step.dependOn(&dom_app_cmd.step);

    const verify_dom_app_step = b.step("verify-dom-app", "Build and capture Retina GPU snapshots of the Pure-C11 MetalForgeDomApp");
    verify_dom_app_step.dependOn(&verify_dom_app_cmd.step);

    // 7. Full end-to-end verification: Zig tests + 19 C/ObjC tests + Showcase + Companion + Pure-C11 DomApp GPU snapshots
    const verify_all_step = b.step("verify-all", "Run Zig tests, 19 C/ObjC tests, and Showcase + Companion + DomApp GPU verification");
    verify_all_step.dependOn(test_step);
    verify_all_step.dependOn(test_c_step);
    verify_all_step.dependOn(verify_step);
    verify_all_step.dependOn(verify_companion_step);
    verify_all_step.dependOn(verify_dom_app_step);
}
