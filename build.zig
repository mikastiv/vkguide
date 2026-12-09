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

    const optimize_shaders = optimize != .debug;
    const module_dir = createBentoModuleDir(b);

    addBentoShader(b, exe, module_dir, "src/shaders/gradient.bento", "shader.gradient", optimize_shaders);
}

fn createBentoModuleDir(b: *std.Build) std.Build.LazyPath {
    const wf = b.addWriteFiles();
    const module_dir = wf.getDirectory();
    const install_modules = b.addInstallDirectory(.{
        .install_dir = .header,
        .install_subdir = "",
        .source_dir = module_dir,
    });
    b.getInstallStep().dependOn(&install_modules.step);

    return module_dir;
}

fn addBentoModule(b: *std.Build, wf: *std.Build.Step.WriteFile, path: []const u8) void {
    const stem = std.fs.path.stem(path);
    const module = bentoCompile(b, path, null);

    const filename = b.fmt("{s}.sbc", .{stem});
    _ = wf.addCopyFile(module, filename);
}

fn addBentoShader(
    b: *std.Build,
    exe: *std.Build.Step.Compile,
    module_dir: std.Build.LazyPath,
    path: []const u8,
    name: []const u8,
    optimize: bool,
) void {
    const bento_output = bentoCompile(b, path, module_dir);

    const stem = std.fs.path.stem(path);
    const output_name = b.fmt("{s}.spv", .{stem});
    const shader_spv = shokadoGenerate(b, bento_output, output_name, optimize);

    exe.root_module.addAnonymousImport(name, .{ .root_source_file = shader_spv });
}

fn shokadoGenerate(
    b: *std.Build,
    ir_path: std.Build.LazyPath,
    output_path: []const u8,
    optimize: bool,
) std.Build.LazyPath {
    const skd_llc = b.findProgramLazy(.{ .names = &.{"skd-llc"} });
    const run_step = b.addRunFile(skd_llc);
    run_step.addArg("--target=spirv");
    run_step.addArg("--env=vulkan1.3");
    run_step.addArg("--vk-scalar-block-layout");
    run_step.addArg("--vk-descriptor-heap");
    if (optimize) {
        run_step.addArg("--opt");
    }
    run_step.addFileArg(ir_path);
    run_step.addArg("-o");
    const output = run_step.addOutputFileArg(output_path);

    return output;
}

fn bentoCompile(
    b: *std.Build,
    path: []const u8,
    module_dir: ?std.Build.LazyPath,
) std.Build.LazyPath {
    const stem = std.fs.path.stem(path);
    const output_name = b.fmt("{s}.sbc", .{stem});

    const run_step = b.addSystemCommand(&.{"bto-c"});
    if (module_dir) |dir| {
        run_step.addArg("-i");
        run_step.addDirectoryArg2(dir, .{});
    }
    run_step.addFileArg(b.path(path));
    run_step.addArg("-o");
    const output = run_step.addOutputFileArg(output_name);

    return output;
}
