const std = @import("std");
const Translator = @import("translate_c").Translator;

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

    const mksv = b.dependency("mksv", .{
        .target = target,
        .optimize = optimize,
    });

    const stb = b.dependency("stb", .{});
    const stb_include = stb.path(".");

    const wf = b.addWriteFiles();
    const stb_src = wf.add("stb_image.c",
        \\#include "stb_image.h"
        \\
    );

    const translate_c = b.dependency("translate_c", .{});
    const translator: Translator = .init(translate_c, .{
        .c_source_file = b.path("src/c.h"),
        .target = target,
        .optimize = optimize,
    });
    translator.addIncludePath(stb_include);

    const stb_image = b.addLibrary(.{
        .name = "stb_image",
        .linkage = .static,
        .root_module = b.createModule(.{
            .target = target,
            .optimize = .fast,
            .link_libc = true,
        }),
    });
    stb_image.root_module.addIncludePath(stb_include);
    stb_image.root_module.addCSourceFile(.{ .file = stb_src });
    stb_image.root_module.addCMacro("STB_IMAGE_IMPLEMENTATION", "1");

    const imgui = buildImGui(b, target, optimize, sdl.artifact("SDL3"));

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
                .{ .name = "imgui", .module = imgui },
                .{ .name = "mksv", .module = mksv.module("mksv") },
                .{ .name = "c", .module = translator.mod },
            },
        }),
        .use_llvm = true,
    });
    exe.root_module.linkLibrary(stb_image);

    b.installArtifact(exe);

    const run_step = b.step("run", "Run the app");

    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);

    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();

    const optimize_shaders = optimize != .debug;
    const bento_wf = b.addWriteFiles();
    const module_dir = createBentoModuleDir(b, bento_wf);

    addBentoModule(b, bento_wf, "src/shaders/input.bento");

    addBentoShader(b, exe, module_dir, "src/shaders/gradient.bento", optimize_shaders);
    addBentoShader(b, exe, module_dir, "src/shaders/sky.bento", optimize_shaders);
    addBentoShader(b, exe, module_dir, "src/shaders/colored_triangle.vert.bento", optimize_shaders);
    addBentoShader(b, exe, module_dir, "src/shaders/colored_triangle.frag.bento", optimize_shaders);
    addBentoShader(b, exe, module_dir, "src/shaders/colored_triangle_mesh.vert.bento", optimize_shaders);
    addBentoShader(b, exe, module_dir, "src/shaders/tex_image.frag.bento", optimize_shaders);
    addBentoShader(b, exe, module_dir, "src/shaders/mesh.vert.bento", optimize_shaders);
    addBentoShader(b, exe, module_dir, "src/shaders/mesh.frag.bento", optimize_shaders);
    addBentoShader(b, exe, module_dir, "src/shaders/mesh_pbr.frag.bento", optimize_shaders);
}

fn buildImGui(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    sdl: *std.Build.Step.Compile,
) *std.Build.Module {
    const cimgui = b.dependency("cimgui", .{});
    const imgui = b.dependency("imgui", .{});
    const vulkan_headers = b.dependency("vulkan_headers", .{});

    const wf = b.addWriteFiles();
    const src = wf.addCopyFile(cimgui.path("cimgui.cpp"), "cimgui.cpp");
    _ = wf.addCopyFile(cimgui.path("cimgui.h"), "cimgui.h");
    _ = wf.addCopyDirectory(imgui.path(""), "imgui", .{ .include_extensions = &.{".h"} });

    const library = b.addLibrary(.{
        .name = "cimgui",
        .linkage = .static,
        .root_module = b.createModule(.{
            .target = target,
            .optimize = .fast,
            .link_libcpp = true,
        }),
    });
    library.root_module.addCMacro("IMGUI_DISABLE_OBSOLETE_FUNCTIONS", "1");
    library.root_module.addCSourceFile(.{ .file = src });
    library.root_module.addCSourceFiles(.{
        .root = imgui.path(""),
        .files = &.{
            "imgui.cpp",
            "imgui_demo.cpp",
            "imgui_draw.cpp",
            "imgui_tables.cpp",
            "imgui_widgets.cpp",
        },
    });
    library.root_module.addIncludePath(imgui.path(""));
    library.root_module.addIncludePath(vulkan_headers.path("include"));
    library.root_module.linkLibrary(sdl);
    library.root_module.addCSourceFiles(.{
        .root = imgui.path("backends"),
        .files = &.{
            "imgui_impl_sdl3.cpp",
            "imgui_impl_vulkan.cpp",
        },
        .flags = &.{
            "-DIMGUI_IMPL_API=extern \"C\"",
        },
    });

    const bindings_header = wf.add("imgui_bindings.h",
        \\#include "cimgui.h"
        \\#include <vulkan/vulkan.h>
        \\#include "cimgui_impl.h"
        \\
    );
    const translator: Translator = .init(b.dependency("translate_c", .{}), .{
        .c_source_file = bindings_header,
        .target = target,
        .optimize = optimize,
    });
    translator.addIncludePath(cimgui.path(""));
    translator.addIncludePath(vulkan_headers.path("include"));
    translator.defineCMacro("CIMGUI_DEFINE_ENUMS_AND_STRUCTS", "1");
    translator.defineCMacro("CIMGUI_NO_EXPORT", "1");
    translator.defineCMacro("CIMGUI_USE_SDL3", "1");
    translator.defineCMacro("CIMGUI_USE_VULKAN", "1");

    const module = translator.mod;
    module.linkLibrary(library);

    return module;
}

fn createBentoModuleDir(b: *std.Build, wf: *std.Build.Step.WriteFile) std.Build.LazyPath {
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
    optimize: bool,
) void {
    const bento_output = bentoCompile(b, path, module_dir);

    const stem = std.fs.path.stem(path);
    const output_name = b.fmt("{s}.spv", .{stem});
    const import_name = b.fmt("shader.{s}", .{stem});
    const shader_spv = shokadoGenerate(b, bento_output, output_name, optimize);

    exe.root_module.addAnonymousImport(import_name, .{ .root_source_file = shader_spv });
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
