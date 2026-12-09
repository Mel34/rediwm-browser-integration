const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    module.addCSourceFile(.{
        .file = b.path("src/mpris_bus.c"),
        .flags = &.{"-std=gnu11"},
    });
    module.linkSystemLibrary("libsystemd", .{});
    const host = b.addExecutable(.{
        .name = "browser-media-host",
        .root_module = module,
    });
    b.installArtifact(host);
}
