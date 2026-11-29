//! One static library, `leanzio` (the zio.ev loop in zig/src/loop.zig and the
//! Lean glue in c/glue.c), and its test (`zig build test`, zig/src/loop_test.zig).
//! Reduced from lean-zio-http's zig/build.zig at
//! c968774fde3a220a1ed156066130f4a66b50f12e. Lake runs it (lakefile.lean).
const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const zio = b.dependency("zio", .{ .target = target, .optimize = optimize });

    // The library needs Lean's headers (c/glue.c); the test does not.
    if (b.option([]const u8, "lean-include", "Lean include directory (the library)")) |lean_include| {
        const mod = b.createModule(.{
            .root_source_file = b.path("zig/src/loop.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        });
        mod.addImport("zio", zio.module("zio"));
        mod.addIncludePath(.{ .cwd_relative = lean_include });
        mod.addCSourceFile(.{ .file = b.path("c/glue.c"), .flags = &.{ "-O2", "-Wall", "-Wextra", "-Werror" } });
        const lib = b.addLibrary(.{ .name = "leanzio", .root_module = mod, .linkage = .static });
        lib.bundle_compiler_rt = true;
        b.installArtifact(lib);
    } else {
        b.getInstallStep().dependOn(&b.addFail("zig build needs -Dlean-include").step);
    }

    const test_mod = b.createModule(.{
        .root_source_file = b.path("zig/src/loop_test.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    test_mod.addImport("zio", zio.module("zio"));
    const tests = b.addTest(.{ .name = "loop_test", .root_module = test_mod });
    b.step("test", "Run the loop's tests").dependOn(&b.addRunArtifact(tests).step);
}
