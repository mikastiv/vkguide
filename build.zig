const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const vk_kickstart = b.dependency("vk_kickstart", .{
        // .verbose = true,
        .target = target,
        .optimize = optimize,
    });

    const vulkan = vk_kickstart.module("vulkan");

    const sdl = b.dependency("sdl", .{
        .target = target,
        .optimize = .fast,
    });

    const vma = b.dependency("vma_zig", .{
        .target = target,
        .optimize = optimize,
    });
    vma.module("vma-zig").addImport("vulkan", vulkan);

    const exe = b.addExecutable(.{
        .name = "vkguide",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "vk-kickstart", .module = vk_kickstart.module("vk-kickstart") },
                .{ .name = "vulkan", .module = vulkan },
                .{ .name = "sdl", .module = sdl.module("sdl3") },
                .{ .name = "vma", .module = vma.module("vma-zig") },
            },
        }),
    });

    b.installArtifact(exe);

    const run_step = b.step("run", "Run the app");

    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);

    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();
}
