const std = @import("std");
const sdl = @import("sdl");
const log = @import("log.zig");
const builtin = @import("builtin");
const vk = @import("vulkan");
const vkinit = @import("vkinit.zig");
const vma = @import("vma");
const assert = std.debug.assert;
const gpu = @import("gpu.zig");
const imgui = @import("imgui");
const math = @import("math.zig");
const mksv = @import("mksv");
const material = @import("material.zig");
const c = @import("c");

const shader_gradient align(4) = @embedFile("shader.gradient").*;
const shader_sky align(4) = @embedFile("shader.sky").*;

const Gfx = @import("Gfx.zig");
const Window = @import("Window.zig");
const Camera = @import("Camera.zig");
const Swapchain = @import("Swapchain.zig");
const FrameData = @import("FrameData.zig");
const CommandBuffer = vk.CommandBufferProxy;
const DeletionQueue = @import("DeletionQueue.zig");
const ImGui = @import("ImGui.zig");
const ImmediateContext = @import("ImmediateContext.zig");
const Gltf = mksv.Gltf;
const Vec2 = math.Vec2;
const Vec3 = math.Vec3;
const Vec4 = math.Vec4;
const Mat4 = math.Mat4;
const Rgba = mksv.image.Rgba;
const MeshAsset = gpu.MeshAsset;
const RenderObject = gpu.RenderObject;

const DefaultData = struct {
    white_image: u32,
    grey_image: u32,
    black_image: u32,
    checkerboard_image: u32,
    nearest_sampler: u32,
    linear_sampler: u32,
};

var default_data: DefaultData = undefined;

const RenderLoopState = struct {
    frame_count: u64 = 0,
    frame_index: u32 = 0,
    next_signal_value: u64 = frame_overlap + 1,
    resize_requested: bool = false,
    stop_rendering: bool = false,
};

const EngineStats = struct {
    frame_time: f32,
    triangle_count: u32,
    drawcall_count: u32,
    scene_update_time: f32,
    mesh_draw_time: f32,
};

const LoadedGltf = struct {
    top_nodes: []const u32,

    fn draw(
        self: *const LoadedGltf,
        allocator: std.mem.Allocator,
        nodes: []const Node,
        materials: []const material.Instance,
        top_matrix: Mat4,
        ctx: *DrawContext,
    ) !void {
        for (self.top_nodes) |id| {
            try nodes[id].draw(allocator, nodes, materials, top_matrix, ctx);
        }
    }
};

const Node = struct {
    name: ?[]const u8,
    parent: ?u32,
    children: []const u32,
    local_transform: Mat4,
    world_transform: Mat4,
    mesh: ?*MeshAsset,

    fn updateTransform(self: *Node, nodes: []Node, parent_matrix: Mat4) void {
        self.world_transform = math.mat.mul(parent_matrix, self.local_transform);
        for (self.children) |id| {
            const child = &nodes[id];
            child.updateTransform(nodes, self.world_transform);
        }
    }

    fn draw(
        self: *const Node,
        allocator: std.mem.Allocator,
        nodes: []const Node,
        materials: []const material.Instance,
        top_matrix: Mat4,
        ctx: *DrawContext,
    ) !void {
        const node_matrix = math.mat.mul(top_matrix, self.world_transform);
        if (self.mesh) |mesh| {
            for (mesh.surfaces) |*surface| {
                const mat = &materials[surface.material];
                const def: RenderObject = .{
                    .index_count = surface.count,
                    .first_index = surface.start_index,
                    .index_buffer = mesh.buffers.index_buffer.handle,
                    .material = mat.*,
                    .transform = node_matrix,
                    .vertex_buffer_address = mesh.buffers.vertex_buffer.device_address,
                    .bounds = surface.bounds,
                };
                if (mat.pipeline.blend_enable == .true) {
                    try ctx.transparent_surfaces.append(allocator, def);
                } else {
                    try ctx.opaque_surfaces.append(allocator, def);
                }
            }
        }

        for (self.children) |id| {
            const child = &nodes[id];
            try child.draw(allocator, nodes, materials, top_matrix, ctx);
        }
    }
};

const DrawContext = struct {
    opaque_surfaces: std.ArrayList(RenderObject),
    transparent_surfaces: std.ArrayList(RenderObject),
    frame_index: u32,
};

const debug_mode = builtin.mode == .debug;
const frame_overlap = 2;

pub fn main(init: std.process.Init) !void {
    var arena: mksv.vmem.FixedArenaAllocator = try .init(256 * mksv.MiB);
    const static_allocator = arena.allocator();

    var scratch_arena: mksv.vmem.FixedArenaAllocator = try .init(256 * mksv.MiB);
    const scratch_allocator = scratch_arena.allocator();

    var frame_arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    const frame_allocator = frame_arena.allocator();
    _ = frame_allocator;

    const io = init.io;
    const gpa = init.gpa;

    if (!sdl.SDL_Init(sdl.SDL_INIT_VIDEO)) {
        log.sdlError();
        return error.SdlInitFailed;
    }
    defer sdl.SDL_Quit();

    const width = 1700;
    const height = 900;

    var window: Window = try .init("Vulkan Engine", width, height);
    defer window.deinit();

    const display_id = sdl.SDL_GetDisplayForWindow(window.handle);
    const display_mode = sdl.SDL_GetCurrentDisplayMode(display_id);

    log.info("resolution: {d}x{d}", .{ display_mode.*.w, display_mode.*.h });
    log.info("push constant size: {Bi}", .{@sizeOf(gpu.DrawPushConstants)});

    const gfx: Gfx = try .init(static_allocator, &window, debug_mode);
    defer gfx.deinit(static_allocator, debug_mode);

    var swapchain: Swapchain = try .init(gpa, &gfx, width, height, null);
    defer swapchain.deinit(gpa, &gfx);

    var main_deletion_queue: DeletionQueue = .init(gpa);
    defer main_deletion_queue.deinit();
    defer main_deletion_queue.flush(&gfx);

    const draw_image_extent: vk.Extent2D = .{
        .width = @intCast(display_mode.*.w),
        .height = @intCast(display_mode.*.h),
    };
    const draw_image_usage: vk.ImageUsageFlags = .{
        .transfer_src = true,
        .transfer_dst = true,
        .storage = true,
        .color_attachment = true,
    };

    const draw_image: gpu.Image = try .init(&gfx, .r16g16b16a16_sfloat, draw_image_extent, draw_image_usage, false);
    try main_deletion_queue.push(.{ .gpu_image = draw_image });

    const depth_image_usage: vk.ImageUsageFlags = .{ .depth_stencil_attachment = true };
    const depth_image: gpu.Image = try .init(&gfx, .d32_sfloat, draw_image_extent, depth_image_usage, false);
    try main_deletion_queue.push(.{ .gpu_image = depth_image });

    const render_semaphores = try gpa.alloc(vk.Semaphore, swapchain.image_count);
    defer gpa.free(render_semaphores);
    for (render_semaphores) |*semaphore| {
        semaphore.* = try gfx.device.createSemaphore(&.{}, null);
    }
    defer {
        for (render_semaphores) |semaphore| {
            gfx.device.destroySemaphore(semaphore, null);
        }
    }

    const timeline_semaphore_info: vk.SemaphoreTypeCreateInfo = .{
        .semaphore_type = .timeline,
        .initial_value = frame_overlap,
    };
    const timeline_semaphore = try gfx.device.createSemaphore(&.{ .p_next = &timeline_semaphore_info }, null);
    defer gfx.device.destroySemaphore(timeline_semaphore, null);

    const imm: ImmediateContext = try .init(&gfx, gfx.graphics_queue_family_index);
    defer imm.deinit(&gfx);

    const imgui_ctx = try ImGui.init(&gfx, window.handle, swapchain.image_format, swapchain.image_count);
    defer imgui_ctx.deinit();

    var buffers: std.ArrayList(gpu.Buffer) = .empty;
    var images: std.ArrayList(gpu.Image) = .empty;
    var samplers: std.ArrayList(vk.SamplerCreateInfo) = .empty;

    const scene_data_buffer: gpu.Buffer = try .init(
        &gfx,
        @sizeOf(gpu.SceneData) * frame_overlap,
        0,
        .{ .uniform_buffer = true, .shader_device_address = true },
        .auto,
        true,
    );
    try main_deletion_queue.push(.{ .gpu_buffer = scene_data_buffer });
    try buffers.append(static_allocator, scene_data_buffer);

    const material_size = @sizeOf(material.GltfMetallicRoughness.Constants) * material.max_count;
    const materials_buffer: gpu.Buffer = try .init(&gfx, material_size, 0, .{ .storage_buffer = true, .shader_device_address = true }, .auto, true);
    try main_deletion_queue.push(.{ .gpu_buffer = materials_buffer });

    default_data = try initDefaultData(static_allocator, &gfx, &imm, &images, &samplers, &main_deletion_queue);

    const heap_properties = gfx.getDescriptorHeapProperties();

    const resource_heap: gpu.DescriptorHeap = try .initResource(&gfx, gpu.max_resources, &heap_properties);
    defer resource_heap.deinit(&gfx);

    const sampler_heap: gpu.DescriptorHeap = try .initSampler(&gfx, gpu.max_samplers, &heap_properties);
    defer sampler_heap.deinit(&gfx);

    const compute_mappings: []const vk.DescriptorSetAndBindingMappingEXT = &.{
        gpu.heapConstantOffsetMapping(1, 0, .{ .read_write_image_ext = true }, gpu.draw_image_slot * resource_heap.stride, resource_heap.stride),
    };

    const gradient_pipeline: gpu.ComputePipeline = .{
        .shader = try gpu.createComputeShader(&gfx, &shader_gradient, compute_mappings),
    };
    try main_deletion_queue.push(.{ .shader = gradient_pipeline.shader });

    const sky_pipeline: gpu.ComputePipeline = .{
        .shader = try gpu.createComputeShader(&gfx, &shader_sky, compute_mappings),
    };
    try main_deletion_queue.push(.{ .shader = sky_pipeline.shader });

    var background_effects: std.ArrayList(gpu.ComputeEffect) = .empty;
    var current_background_effect: u32 = 0;

    var compute_data = std.mem.zeroes(gpu.ComputePushConstants);

    compute_data.data1 = .{ 1, 0, 0, 1 };
    compute_data.data2 = .{ 0, 0, 1, 1 };
    try background_effects.append(static_allocator, .{ .name = "gradient", .pipeline = gradient_pipeline, .data = compute_data });

    compute_data.data1 = .{ 0.1, 0.2, 0.4, 0.97 };
    try background_effects.append(static_allocator, .{ .name = "sky", .pipeline = sky_pipeline, .data = compute_data });

    const gltf_metallic_roughness: material.GltfMetallicRoughness = try .init(
        &gfx,
        draw_image.format,
        depth_image.format,
        &resource_heap,
        &main_deletion_queue,
    );

    var meshes: std.ArrayList(MeshAsset) = .empty;
    var materials: std.ArrayList(material.Instance) = .empty;
    var material_resources: std.ArrayList(material.GltfMetallicRoughness.Constants) = .empty;
    var nodes: std.ArrayList(Node) = .empty;
    var scenes: std.StringHashMap(LoadedGltf) = .init(static_allocator);

    var scene_data = std.mem.zeroes(gpu.SceneData);

    const loaded_gltf = try loadGltf(
        scratch_allocator,
        static_allocator,
        io,
        &gfx,
        &imm,
        gltf_metallic_roughness,
        "assets/structure.glb",
        &samplers,
        &images,
        &materials,
        &material_resources,
        &meshes,
        &nodes,
        &main_deletion_queue,
    ) orelse return error.NoScene;

    try scenes.put("structure", loaded_gltf);

    try materials_buffer.mapCopyData(&gfx, std.mem.sliceAsBytes(material_resources.items), 0);

    try resource_heap.writeImages(&gfx, @ptrCast(&draw_image), .storage_image, gpu.draw_image_slot); // 0
    try resource_heap.writeBuffers(&gfx, @ptrCast(&scene_data_buffer), .uniform_buffer, gpu.scene_data_slot); // 1
    try resource_heap.writeBuffers(&gfx, &.{materials_buffer}, .storage_buffer, gpu.materials_slot); // 2
    try resource_heap.writeImages(&gfx, images.items, .sampled_image, gpu.textures_slot); // 3+
    try sampler_heap.writeSamplers(&gfx, samplers.items, 0);

    var frames: [frame_overlap]FrameData = .{
        try .init(gpa, &gfx),
        try .init(gpa, &gfx),
    };
    defer {
        for (&frames) |*frame| {
            frame.deinit(&gfx);
        }
    }

    log.info("watermark: {Bi:.0}", .{scratch_arena.committed});
    log.info("offset: {Bi:.0}", .{scratch_arena.offset});

    scratch_arena.reset(0);
    // try scratch_arena.releaseMemory(0);

    var main_draw_ctx: DrawContext = .{ .opaque_surfaces = .empty, .transparent_surfaces = .empty, .frame_index = 0 };
    var main_camera: Camera = .{ .pitch = 0, .yaw = 0, .position = .{ 0, 0, 5 }, .velocity = @splat(0) };
    var render_scale: f32 = 1.0;
    var render_loop_state: RenderLoopState = .{};
    var stats = std.mem.zeroes(EngineStats);
    var last_tick = sdl.SDL_GetTicks();
    var fullscreen = false;
    var running = true;
    while (running) {
        const ticks = sdl.SDL_GetTicks();
        const delta = ticks - last_tick;
        last_tick = ticks;

        const delta_time = ticksToMs(delta);
        stats.frame_time = delta_time;

        var event: sdl.SDL_Event = undefined;
        while (sdl.SDL_PollEvent(&event)) {
            switch (event.type) {
                sdl.SDL_EVENT_QUIT => running = false,
                sdl.SDL_EVENT_WINDOW_MINIMIZED => render_loop_state.stop_rendering = true,
                sdl.SDL_EVENT_WINDOW_RESTORED => render_loop_state.stop_rendering = false,
                sdl.SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED => render_loop_state.resize_requested = true,
                sdl.SDL_EVENT_KEY_DOWN => {
                    switch (event.key.scancode) {
                        sdl.SDL_SCANCODE_F11 => {
                            fullscreen = !fullscreen;
                            _ = sdl.SDL_SetWindowFullscreen(window.handle, fullscreen);
                        },
                        sdl.SDL_SCANCODE_ESCAPE => running = false,
                        else => {},
                    }
                },
                else => {},
            }

            main_camera.processSdlEvent(&event, delta_time);
            _ = imgui.ImGui_ImplSDL3_ProcessEvent(@ptrCast(&event));
        }

        if (render_loop_state.stop_rendering) {
            sdl.SDL_Delay(100);
            continue;
        }

        if (render_loop_state.resize_requested) {
            const w, const h = window.getSize();
            swapchain = try .init(gpa, &gfx, w, h, swapchain);

            render_loop_state.resize_requested = false;
        }

        const draw_extent: vk.Extent2D = .{
            .width = math.scale(u32, @min(swapchain.extent.width, draw_image.extent.width), render_scale),
            .height = math.scale(u32, @min(swapchain.extent.height, draw_image.extent.height), render_scale),
        };

        main_draw_ctx.opaque_surfaces.clearRetainingCapacity();
        main_draw_ctx.transparent_surfaces.clearRetainingCapacity();
        main_draw_ctx.frame_index = render_loop_state.frame_index;

        if (scenes.get("structure")) |scene| {
            try scene.draw(static_allocator, nodes.items, materials.items, math.mat.identity(Mat4), &main_draw_ctx);
        }

        stats.scene_update_time = ticksToMs(sdl.SDL_GetTicks() - ticks);

        const frame = &frames[render_loop_state.frame_index];
        const swapchain_image_index = try beginFrame(
            &gfx,
            &swapchain,
            frame.swapchain_semaphore,
            timeline_semaphore,
            &render_loop_state,
        ) orelse continue;

        const render_semaphore = render_semaphores[swapchain_image_index];
        const effect = &background_effects.items[current_background_effect];
        const swapchain_image = swapchain.images[swapchain_image_index];

        const aspect_ratio = math.aspectRatio(draw_extent.width, draw_extent.height);

        main_camera.update();
        const view = main_camera.getViewMatrix();
        const projection = math.mat.perspectiveFovRh(std.math.degreesToRadians(70), aspect_ratio, 10000, 0.1);

        scene_data.view = view;
        scene_data.proj = projection;
        scene_data.view_proj = math.mat.mul(projection, view);
        scene_data.ambient_color = .{ 0.1, 0.1, 0.1, 0.1 };
        scene_data.sunlight_color = .{ 1, 1, 1, 1 };
        scene_data.sunlight_direction = math.vec.normalize(Vec4{ 0, 1, 0.5, 1 });
        const scene_data_offset = @sizeOf(@TypeOf(scene_data)) * render_loop_state.frame_index;
        try scene_data_buffer.mapCopyData(&gfx, std.mem.asBytes(&scene_data), scene_data_offset);

        // frustum culling
        var i: usize = 0;
        while (i < main_draw_ctx.opaque_surfaces.items.len) {
            if (!main_draw_ctx.opaque_surfaces.items[i].isVisible(scene_data.view_proj)) {
                _ = main_draw_ctx.opaque_surfaces.swapRemove(i);
                continue;
            }
            i += 1;
        }

        // material sort
        std.sort.pdq(gpu.RenderObject, main_draw_ctx.opaque_surfaces.items, {}, lessThanMaterial);

        imgui.ImGui_ImplVulkan_NewFrame();
        imgui.ImGui_ImplSDL3_NewFrame();
        imgui.igNewFrame();

        if (imgui.igBegin("background", null, 0)) {
            _ = imgui.igSliderFloat("Render Scale", &render_scale, 0.3, 1.0, null, 0);

            imgui.igText("Selected effect: %s", effect.name.ptr);

            _ = imgui.igSliderInt("Effect Index", @ptrCast(&current_background_effect), 0, @intCast(background_effects.items.len - 1), null, 0);

            _ = imgui.igDragFloat4("data1", &effect.data.data1, 0.01, 0, 1, null, 0);
            _ = imgui.igDragFloat4("data2", &effect.data.data2, 0.01, 0, 1, null, 0);
            _ = imgui.igDragFloat4("data3", &effect.data.data3, 0.01, 0, 1, null, 0);
            _ = imgui.igDragFloat4("data4", &effect.data.data4, 0.01, 0, 1, null, 0);
        }
        imgui.igEnd();

        if (imgui.igBegin("Stats", null, 0)) {
            imgui.igText("frametime %f ms", stats.frame_time);
            imgui.igText("draw time %f ms", stats.mesh_draw_time);
            imgui.igText("update time %f ms", stats.scene_update_time);
            imgui.igText("triangles %i", stats.triangle_count);
            imgui.igText("draws %i", stats.drawcall_count);
        }
        imgui.igEnd();

        imgui.igRender();

        frame.deletion_queue.flush(&gfx);

        try gfx.device.resetCommandPool(frames[render_loop_state.frame_index].command_pool, .{});
        const cmd = frames[render_loop_state.frame_index].command_buffer;

        const cmd_begin_info: vk.CommandBufferBeginInfo = .{ .flags = .{ .one_time_submit = true } };
        try cmd.beginCommandBuffer(&cmd_begin_info);

        gpu.transitionImage(cmd, draw_image.handle, .undefined, .general, .{ .color = true });

        cmd.bindResourceHeapEXT(&resource_heap.bind_info);
        cmd.bindSamplerHeapEXT(&sampler_heap.bind_info);

        drawBackground(cmd, draw_extent, effect);

        gpu.transitionImage(cmd, draw_image.handle, .general, .general, .{ .color = true });
        gpu.transitionImage(cmd, depth_image.handle, .undefined, .general, .{ .depth = true });

        drawGeometry(cmd, draw_image.view, depth_image.view, draw_extent, &gltf_metallic_roughness, &main_draw_ctx, &stats);

        gpu.transitionImage(cmd, draw_image.handle, .general, .general, .{ .color = true });
        gpu.transitionImage(cmd, swapchain_image, .undefined, .general, .{ .color = true });

        gpu.copyImageToImage(cmd, draw_image.handle, swapchain.images[swapchain_image_index], draw_extent, swapchain.extent);

        gpu.transitionImage(cmd, swapchain_image, .general, .general, .{ .color = true });

        drawImGui(cmd, swapchain.image_views[swapchain_image_index], swapchain.extent);

        gpu.transitionImage(cmd, swapchain_image, .general, .present_src_khr, .{ .color = true });

        try cmd.endCommandBuffer();

        try endFrame(
            &gfx,
            cmd,
            frame.swapchain_semaphore,
            render_semaphore,
            timeline_semaphore,
            &render_loop_state,
        );

        const present_info: vk.PresentInfoKHR = .{
            .wait_semaphore_count = 1,
            .p_wait_semaphores = @ptrCast(&render_semaphore),
            .swapchain_count = 1,
            .p_swapchains = @ptrCast(&swapchain.handle),
            .p_image_indices = @ptrCast(&swapchain_image_index),
        };

        const present_result = gfx.gfx_queue.presentKHR(&present_info) catch |err|
            switch (err) {
                error.OutOfDateKHR => {
                    render_loop_state.resize_requested = true;
                    return;
                },
                else => return err,
            };

        if (present_result == .suboptimal_khr) {
            render_loop_state.resize_requested = true;
        }
    }

    try gfx.device.deviceWaitIdle();
}

fn ticksToMs(ticks: u64) f32 {
    return @as(f32, @floatFromInt(ticks)) / std.time.ms_per_s;
}

fn drawGeometry(
    cmd: CommandBuffer,
    image_view: vk.ImageView,
    depth_view: vk.ImageView,
    extent: vk.Extent2D,
    mat: *const material.GltfMetallicRoughness,
    draw_ctx: *const DrawContext,
    stats: *EngineStats,
) void {
    stats.drawcall_count = 0;
    stats.triangle_count = 0;

    const start = sdl.SDL_GetTicks();

    const color_attachment = vkinit.renderingAttachmentInfo(image_view, .general, null);
    const depth_attachment = vkinit.renderingAttachmentInfo(depth_view, .general, .{ .depth_stencil = .{ .depth = 0, .stencil = 0 } });

    const render_info = vkinit.renderingInfo(extent, &color_attachment, &depth_attachment);
    cmd.beginRendering(&render_info);

    const viewport = vkinit.viewport(extent);
    const scissor: vk.Rect2D = .{
        .offset = .{ .x = 0, .y = 0 },
        .extent = extent,
    };

    cmd.setViewportWithCount(@ptrCast(&viewport));
    cmd.setScissorWithCount(@ptrCast(&scissor));
    cmd.setDepthTestEnable(.true);
    cmd.setRasterizerDiscardEnable(.false);
    cmd.setRasterizationSamplesEXT(.{ .@"1" = true });
    cmd.setAlphaToCoverageEnableEXT(.false);
    cmd.setDepthBiasEnable(.false);
    cmd.setStencilTestEnable(.false);
    cmd.setPrimitiveRestartEnable(.false);
    cmd.setVertexInputEXT(null, null);

    const color_component_flags: vk.ColorComponentFlags = .{ .r = true, .g = true, .b = true, .a = true };
    cmd.setColorWriteMaskEXT(0, @ptrCast(&color_component_flags));

    const sample_mask: u32 = 0xff;
    cmd.setSampleMaskEXT(.{ .@"1" = true }, @ptrCast(&sample_mask));

    var cull_mode: vk.CullModeFlags = .{ .back = true };
    cmd.setCullMode(cull_mode);

    var front_face: vk.FrontFace = .counter_clockwise;
    cmd.setFrontFace(front_face);

    var depth_write_enable: vk.Bool32 = .true;
    cmd.setDepthWriteEnable(depth_write_enable);

    var depth_compare_op: vk.CompareOp = .greater_or_equal;
    cmd.setDepthCompareOp(depth_compare_op);

    var topology: vk.PrimitiveTopology = .triangle_list;
    cmd.setPrimitiveTopology(topology);

    var mode: vk.PolygonMode = .fill;
    cmd.setPolygonModeEXT(mode);

    var blend_enable: vk.Bool32 = .false;
    cmd.setColorBlendEnableEXT(0, @ptrCast(&blend_enable));

    var blend_mode: gpu.BlendMode = .additive;
    var blend_equation: vk.ColorBlendEquationEXT = .{
        .src_color_blend_factor = .src_alpha,
        .dst_color_blend_factor = .one,
        .color_blend_op = .add,
        .src_alpha_blend_factor = .one,
        .dst_alpha_blend_factor = .one_minus_src_alpha,
        .alpha_blend_op = .add,
    };
    cmd.setColorBlendEquationEXT(0, @ptrCast(&blend_equation));

    var shaders = mat.opaque_pipeline.shaders;
    cmd.bindShadersEXT(&.{ .{ .vertex = true }, .{ .fragment = true } }, &shaders);

    var index_buffer: vk.Buffer = .null;

    const surface_groups: []const []const RenderObject = &.{
        draw_ctx.opaque_surfaces.items,
        draw_ctx.transparent_surfaces.items,
    };
    for (surface_groups) |surfaces| {
        for (surfaces) |*draw| {
            const pipeline = &draw.material.pipeline;

            if (pipeline.cull_mode.toInt() != cull_mode.toInt()) {
                cull_mode = pipeline.cull_mode;
                cmd.setCullMode(cull_mode);
            }

            if (pipeline.front_face != front_face) {
                front_face = pipeline.front_face;
                cmd.setFrontFace(front_face);
            }

            if (pipeline.depth_write_enable != depth_write_enable) {
                depth_write_enable = pipeline.depth_write_enable;
                cmd.setDepthWriteEnable(depth_write_enable);
            }

            if (pipeline.depth_compare_op != depth_compare_op) {
                depth_compare_op = pipeline.depth_compare_op;
                cmd.setDepthCompareOp(depth_compare_op);
            }

            if (pipeline.topology != topology) {
                topology = pipeline.topology;
                cmd.setPrimitiveTopology(topology);
            }

            if (pipeline.mode != mode) {
                mode = pipeline.mode;
                cmd.setPolygonModeEXT(mode);
            }

            if (pipeline.blend_enable != blend_enable) {
                blend_enable = pipeline.blend_enable;
                cmd.setColorBlendEnableEXT(0, @ptrCast(&blend_enable));
            }

            if (pipeline.blend_mode != blend_mode) {
                blend_mode = pipeline.blend_mode;
                blend_equation.dst_color_blend_factor = switch (blend_mode) {
                    .additive => .one,
                    .alpha_blend => .one_minus_src_alpha,
                };
                cmd.setColorBlendEquationEXT(0, @ptrCast(&blend_equation));
            }

            if (pipeline.shaders[0] != shaders[0] or pipeline.shaders[1] != shaders[1]) {
                shaders = pipeline.shaders;
                cmd.bindShadersEXT(&.{ .{ .vertex = true }, .{ .fragment = true } }, &shaders);
            }

            if (draw.index_buffer != index_buffer) {
                index_buffer = draw.index_buffer;
                cmd.bindIndexBuffer(index_buffer, 0, .uint32);
            }

            const push: gpu.DrawPushConstants = .{
                .world_matrix = draw.transform,
                .vertex_buffer = draw.vertex_buffer_address,
                .frame_index = draw_ctx.frame_index,
                .material_index = draw.material.id,
                .resource_heap_texture_base_slot = gpu.textures_slot,
                .sampler_heap_base_slot = 0,
            };

            const push_info: vk.PushDataInfoEXT = .{
                .offset = 0,
                .data = .{
                    .address = &push,
                    .size = @sizeOf(@TypeOf(push)),
                },
            };
            cmd.pushDataEXT(&push_info);

            cmd.drawIndexed(draw.index_count, 1, draw.first_index, 0, 0);

            stats.drawcall_count += 1;
            stats.triangle_count += draw.index_count / 3;
        }
    }

    cmd.endRendering();

    const end = sdl.SDL_GetTicks();
    stats.mesh_draw_time = ticksToMs(end - start);
}

fn drawBackground(
    cmd: CommandBuffer,
    draw_extent: vk.Extent2D,
    effect: *const gpu.ComputeEffect,
) void {
    cmd.bindShadersEXT(&.{.{ .compute = true }}, @ptrCast(&effect.pipeline.shader));

    cmd.pushDataEXT(&.{
        .offset = 0,
        .data = .{
            .address = &effect.data,
            .size = @sizeOf(@TypeOf(effect.data)),
        },
    });

    const width: f32 = @floatFromInt(draw_extent.width);
    const height: f32 = @floatFromInt(draw_extent.height);
    cmd.dispatch(@ceil(width / 16.0), @ceil(height / 16.0), 1);
}

fn drawImGui(cmd: CommandBuffer, image_view: vk.ImageView, extent: vk.Extent2D) void {
    const color_attachment = vkinit.renderingAttachmentInfo(image_view, .general, null);

    const render_info = vkinit.renderingInfo(extent, &color_attachment, null);
    cmd.beginRendering(&render_info);

    imgui.ImGui_ImplVulkan_RenderDrawData(imgui.igGetDrawData(), @ptrCast(cmd.handle), null);

    cmd.endRendering();
}

fn lessThanMaterial(_: void, a: RenderObject, b: RenderObject) bool {
    return a.material.id < b.material.id;
}

fn extractFilter(filter: Gltf.Sampler.Filter) vk.Filter {
    return switch (filter) {
        .nearest, .nearest_mipmap_nearest, .nearest_mipmap_linear => .nearest,
        .linear, .linear_mipmap_linear, .linear_mipmap_nearest => .linear,
    };
}

fn extractMipMapMode(filter: Gltf.Sampler.Filter) vk.SamplerMipmapMode {
    return switch (filter) {
        .linear_mipmap_linear, .nearest_mipmap_linear => .linear,
        .linear_mipmap_nearest, .nearest_mipmap_nearest => .nearest,
        else => .linear, // default
    };
}

fn extractAddressMode(mode: Gltf.Sampler.Wrap) vk.SamplerAddressMode {
    return switch (mode) {
        .repeat => .repeat,
        .mirrored_repeat => .mirrored_repeat,
        .clamp_to_edge => .clamp_to_edge,
    };
}

fn loadGltf(
    scratch_allocator: std.mem.Allocator,
    static_allocator: std.mem.Allocator,
    io: std.Io,
    gfx: *const Gfx,
    imm: *const ImmediateContext,
    metallic_roughness: material.GltfMetallicRoughness,
    filepath: []const u8,
    samplers: *std.ArrayList(vk.SamplerCreateInfo),
    images: *std.ArrayList(gpu.Image),
    materials: *std.ArrayList(material.Instance),
    material_resources: *std.ArrayList(material.GltfMetallicRoughness.Constants),
    meshes: *std.ArrayList(MeshAsset),
    nodes: *std.ArrayList(Node),
    deletion_queue: *DeletionQueue,
) !?LoadedGltf {
    const data = std.Io.Dir.cwd().readFileAllocOptions(
        io,
        filepath,
        scratch_allocator,
        .limited(std.math.maxInt(u32)),
        .@"4",
        null,
    ) catch return null;

    const gltf: Gltf = try .parse(scratch_allocator, data);

    var diagnostics: ?[]const u8 = null;
    gltf.validate(scratch_allocator, &diagnostics) catch |err| {
        log.err("{s}", .{diagnostics.?});
        return err;
    };

    const parent_dir = try std.Io.Dir.cwd().openDir(io, std.fs.path.dirname(filepath) orelse ".", .{});
    defer parent_dir.close(io);

    const gltf_buffers = try gltf.loadBuffers(scratch_allocator, io, parent_dir);

    // load samplers
    const base_sampler_index = samplers.items.len;
    try samplers.ensureTotalCapacity(static_allocator, samplers.items.len + gltf.samplers.len);
    for (gltf.samplers) |sampler| {
        const sampler_info: vk.SamplerCreateInfo = .{
            .max_lod = switch (sampler.minFilter orelse .linear_mipmap_linear) {
                .linear, .nearest => 0,
                else => vk.LOD_CLAMP_NONE,
            },
            .min_lod = 0,
            .mag_filter = extractFilter(sampler.magFilter orelse .nearest),
            .min_filter = extractFilter(sampler.minFilter orelse .nearest),
            .mipmap_mode = extractMipMapMode(sampler.minFilter orelse .nearest),
            .address_mode_u = .clamp_to_edge,
            .address_mode_v = .clamp_to_edge,
            .address_mode_w = .repeat,
            .mip_lod_bias = 0,
            .anisotropy_enable = .false,
            .max_anisotropy = 0,
            .compare_enable = .false,
            .compare_op = .never,
            .border_color = .float_transparent_black,
            .unnormalized_coordinates = .false,
        };
        try samplers.append(static_allocator, sampler_info);
    }

    // load images
    const base_images_index = images.items.len;
    try images.ensureTotalCapacity(static_allocator, images.items.len + gltf.images.len);
    for (gltf.images) |gltf_image| {
        var image_data: ?[]const u8 = null;
        if (gltf_image.uri) |uri| {
            image_data = try Gltf.loadUri(scratch_allocator, io, parent_dir, uri);
        } else if (gltf_image.bufferView) |bufferView| {
            const view = gltf.bufferViews[bufferView];
            const buffer = gltf_buffers[view.buffer];
            image_data = buffer[view.byteOffset..][0..view.byteLength];
        }

        var image: ?gpu.Image = null;
        if (image_data) |img_data| {
            var w: c_int = 0;
            var h: c_int = 0;
            const channels = 4;
            const pixels = c.stbi_load_from_memory(img_data.ptr, @intCast(img_data.len), &w, &h, null, channels);
            defer c.stbi_image_free(pixels);

            if (pixels != null) {
                const width: u32 = @intCast(w);
                const height: u32 = @intCast(h);
                image = try .initWithData(
                    gfx,
                    .r8g8b8a8_unorm,
                    .{ .width = width, .height = height },
                    .{ .sampled = true },
                    true,
                    imm,
                    pixels[0 .. width * height * channels],
                );
            }
        }

        if (image) |img| {
            try deletion_queue.push(.{ .gpu_image = img });
            images.appendAssumeCapacity(img);
        } else {
            images.appendAssumeCapacity(images.items[default_data.checkerboard_image]);
        }
    }

    // load materials
    const base_material_index = material_resources.items.len;
    try materials.ensureTotalCapacity(static_allocator, materials.items.len + gltf.materials.len);
    try material_resources.ensureTotalCapacity(static_allocator, materials.items.len + gltf.materials.len);
    for (gltf.materials, 0..) |mat, i| {
        const new_mat: material.Instance = .{
            .id = @intCast(base_material_index + i),
            .pipeline = if (mat.alphaMode == .BLEND) metallic_roughness.transparent_pipeline else metallic_roughness.opaque_pipeline,
        };
        materials.appendAssumeCapacity(new_mat);

        var mat_resources: material.GltfMetallicRoughness.Constants = .{
            .color_factors = @splat(1),
            .metal_rough_factors = @splat(1),
            .color_image_index = default_data.white_image,
            .color_sampler_index = default_data.linear_sampler,
            .metal_rough_image_index = default_data.white_image,
            .metal_rough_sampler_index = default_data.linear_sampler,
            .extra = @splat(@splat(0)),
        };
        if (mat.pbrMetallicRoughness) |pbr| {
            mat_resources.color_factors = pbr.baseColorFactor;
            mat_resources.metal_rough_factors[0] = pbr.metallicFactor;
            mat_resources.metal_rough_factors[1] = pbr.roughnessFactor;
            if (pbr.baseColorTexture) |tex_info| {
                const texture = gltf.textures[tex_info.index];
                const img = if (texture.source) |src| base_images_index + src else default_data.checkerboard_image;
                const sampler = if (texture.sampler) |sampler| base_sampler_index + sampler else default_data.nearest_sampler;
                mat_resources.color_image_index = @intCast(img);
                mat_resources.color_sampler_index = @intCast(sampler);
            }
        }
        material_resources.appendAssumeCapacity(mat_resources);
    }

    // load meshes
    var indices: std.ArrayList(u32) = .empty;
    var vertices: std.ArrayList(gpu.Vertex) = .empty;

    try meshes.ensureTotalCapacity(static_allocator, meshes.items.len + gltf.meshes.len);
    for (gltf.meshes) |mesh| {
        const name = mesh.name orelse "unknown";
        var surfaces: std.ArrayList(gpu.GeometrySurface) = .empty;

        vertices.clearRetainingCapacity();
        indices.clearRetainingCapacity();

        for (mesh.primitives) |p| {
            const base_index: u32 = @intCast(vertices.items.len);
            const start_index = indices.items.len;
            const count = gltf.accessors[p.indices.?].count;

            // load indices
            {
                const accessor = &gltf.accessors[p.indices.?];
                try indices.ensureTotalCapacity(scratch_allocator, indices.items.len + accessor.count);

                switch (accessor.componentType) {
                    inline .unsigned_int, .unsigned_short => |component_type| {
                        const T = component_type.zigType();
                        var it = accessor.iterator(T, &gltf, gltf_buffers);
                        while (it.next()) |index| {
                            indices.appendAssumeCapacity(base_index + index);
                        }
                    },
                    else => unreachable,
                }
            }

            // load vertex positions
            const position_accessor = &gltf.accessors[p.attributes.map.get("POSITION").?];
            const slice = try vertices.addManyAsSlice(scratch_allocator, position_accessor.count);
            {
                var it = position_accessor.iterator(Vec3, &gltf, gltf_buffers);
                var i: usize = 0;
                while (it.next()) |position| : (i += 1) {
                    const vertex: gpu.Vertex = .{
                        .position = position,
                        .normal = .{ 1, 0, 0 },
                        .uv = @splat(0),
                        .color = @splat(1),
                    };
                    slice[i] = vertex;
                }
            }

            // load vertex normals
            const maybe_normals = p.attributes.map.get("NORMAL");
            if (maybe_normals) |normals| {
                const accessor = &gltf.accessors[normals];

                var it = accessor.iterator(Vec3, &gltf, gltf_buffers);
                var i: usize = 0;
                while (it.next()) |normal| : (i += 1) {
                    slice[i].normal = normal;
                }
            }

            // load UVs
            const maybe_uvs = p.attributes.map.get("TEXCOORD_0");
            if (maybe_uvs) |uvs| {
                const accessor = &gltf.accessors[uvs];

                var it = accessor.iterator(Vec2, &gltf, gltf_buffers);
                var i: usize = 0;
                while (it.next()) |uv| : (i += 1) {
                    slice[i].uv = uv;
                }
            }

            // load vertex colors
            const maybe_colors = p.attributes.map.get("COLOR_0");
            if (maybe_colors) |colors| {
                const accessor = &gltf.accessors[colors];
                switch (accessor.componentType) {
                    inline .float, .unsigned_short, .unsigned_byte => |component_type| {
                        const T = component_type.zigType();
                        const divisor: f32 = switch (T) {
                            f32 => 1.0,
                            u16, u8 => std.math.maxInt(T),
                            inline else => unreachable,
                        };

                        if (accessor.normalized) {
                            assert(T == u16 or T == u8);
                        }

                        switch (accessor.type) {
                            inline .VEC3, .VEC4 => |accessor_type| {
                                const Color = [accessor_type.componentCount()]T;
                                var it = accessor.iterator(Color, &gltf, gltf_buffers);
                                var i: usize = 0;
                                var norm_color: Vec4 = .{ 0, 0, 0, 1 };
                                while (it.next()) |color| : (i += 1) {
                                    for (0..accessor_type.componentCount()) |j| {
                                        norm_color[j] = color[j];
                                    }
                                    norm_color = math.vec.div(norm_color, divisor);
                                    slice[i].color = norm_color;
                                }
                            },
                            else => unreachable,
                        }
                    },
                    else => unreachable,
                }
            }

            const mat_index = if (p.material) |idx| base_material_index + idx else base_material_index;

            var minpos = slice[0].position;
            var maxpos = minpos;

            for (slice) |vertex| {
                minpos = math.vec.min(minpos, vertex.position);
                maxpos = math.vec.max(maxpos, vertex.position);
            }

            var bounds: gpu.Bounds = .{
                .origin = math.vec.div(math.vec.add(maxpos, minpos), 2),
                .extents = math.vec.div(math.vec.sub(maxpos, minpos), 2),
                .sphere_radius = 0,
            };
            bounds.sphere_radius = math.vec.length(bounds.extents);

            try surfaces.append(static_allocator, .{
                .start_index = @intCast(start_index),
                .count = @intCast(count),
                .material = @intCast(mat_index),
                .bounds = bounds,
            });
        }

        const mesh_buffers = try gpu.uploadMesh(gfx, imm, vertices.items, indices.items);
        try deletion_queue.push(.{ .gpu_buffer = mesh_buffers.index_buffer });
        try deletion_queue.push(.{ .gpu_buffer = mesh_buffers.vertex_buffer });

        meshes.appendAssumeCapacity(.{
            .name = name,
            .surfaces = try surfaces.toOwnedSlice(static_allocator),
            .buffers = mesh_buffers,
        });
    }

    // load nodes
    const base_node_index = nodes.items.len;
    try nodes.ensureTotalCapacity(static_allocator, nodes.items.len + gltf.nodes.len);
    for (gltf.nodes) |node| {
        var mesh: ?*MeshAsset = null;
        if (node.mesh) |idx| {
            mesh = &meshes.items[idx];
        }

        var local_transform = math.mat.identity(Mat4);
        if (node.matrix) |matrix| {
            @memcpy(std.mem.asBytes(&local_transform), std.mem.asBytes(&matrix));
        } else {
            const t = math.mat.translation(node.translation);
            const r = math.quat.toMat(node.rotation);
            const s = math.mat.scaling(node.scale);
            local_transform = math.mat.mul(t, math.mat.mul(r, s));
        }

        const name = if (node.name) |name| try static_allocator.dupe(u8, name) else node.name;
        const n: Node = .{
            .name = name,
            .parent = null,
            .children = &.{},
            .local_transform = local_transform,
            .world_transform = math.mat.identity(Mat4),
            .mesh = mesh,
        };
        nodes.appendAssumeCapacity(n);
    }

    for (gltf.nodes, 0..) |node, i| {
        const scene_node = &nodes.items[base_node_index + i];
        scene_node.children = try static_allocator.dupe(u32, node.children);

        for (scene_node.children) |child| {
            const child_node = &nodes.items[child];
            child_node.parent = @intCast(base_node_index + i);
        }
    }

    var top_nodes: std.ArrayList(u32) = .empty;
    for (nodes.items, 0..) |*node, id| {
        if (node.parent == null) {
            try top_nodes.append(static_allocator, @intCast(id));
            node.updateTransform(nodes.items, math.mat.identity(Mat4));
        }
    }

    return .{ .top_nodes = try top_nodes.toOwnedSlice(static_allocator) };
}

fn beginFrame(
    gfx: *const Gfx,
    swapchain: *const Swapchain,
    swapchain_semaphore: vk.Semaphore,
    timeline_semaphore: vk.Semaphore,
    render_loop_state: *RenderLoopState,
) !?u32 {
    const wait_value = render_loop_state.next_signal_value - frame_overlap;

    const semaphore_info = vkinit.semaphoreWaitInfo(&timeline_semaphore, &wait_value);
    const wait_result = try gfx.device.waitSemaphores(&semaphore_info, std.math.maxInt(u64));
    assert(wait_result == .success);

    const next_image_result = gfx.device.acquireNextImageKHR(
        swapchain.handle,
        std.math.maxInt(u64),
        swapchain_semaphore,
        .null,
    ) catch |err| switch (err) {
        error.OutOfDateKHR => {
            render_loop_state.resize_requested = true;
            return null;
        },
        else => return err,
    };

    if (next_image_result.result == .suboptimal_khr) {
        render_loop_state.resize_requested = true;
    }

    return next_image_result.image_index;
}

fn endFrame(
    gfx: *const Gfx,
    cmd: CommandBuffer,
    swapchain_semaphore: vk.Semaphore,
    render_semaphore: vk.Semaphore,
    timeline_semaphore: vk.Semaphore,
    render_loop_state: *RenderLoopState,
) !void {
    const cmd_info = vkinit.commandBufferSubmitInfo(cmd.handle);
    const wait_info = vkinit.semaphoreSubmitInfo(swapchain_semaphore, .{ .all_commands = true }, 0);
    const signal_infos = [_]vk.SemaphoreSubmitInfo{
        vkinit.semaphoreSubmitInfo(render_semaphore, .{ .all_commands = true }, 0),
        vkinit.semaphoreSubmitInfo(timeline_semaphore, .{ .all_commands = true }, render_loop_state.next_signal_value),
    };

    const submit = vkinit.submitInfo(&cmd_info, @ptrCast(&wait_info), &signal_infos);
    try gfx.gfx_queue.submit2(@ptrCast(&submit), .null);

    render_loop_state.frame_index = (render_loop_state.frame_index + 1) % frame_overlap;
    render_loop_state.frame_count += 1;
    render_loop_state.next_signal_value += 1;
}

fn checkerboardTexture(comptime size: usize, comptime color_a: Rgba, comptime color_b: Rgba) [size * size]Rgba {
    var result: [size * size]Rgba = @splat(.black);
    for (0..size) |y| {
        for (0..size) |x| {
            const cond = (x % 2 != 0) ^ (y % 2 != 0);
            result[y * size + x] = if (cond) color_a else color_b;
        }
    }
    return result;
}

fn initDefaultData(
    allocator: std.mem.Allocator,
    gfx: *const Gfx,
    imm: *const ImmediateContext,
    images: *std.ArrayList(gpu.Image),
    samplers: *std.ArrayList(vk.SamplerCreateInfo),
    deletion_queue: *DeletionQueue,
) !DefaultData {
    const checkerboard_size = 16;
    const checkerboard = checkerboardTexture(checkerboard_size, .magenta, .black);
    const checkerboard_image: gpu.Image = try .initWithData(
        gfx,
        .r8g8b8a8_unorm,
        .{ .width = checkerboard_size, .height = checkerboard_size },
        .{ .sampled = true },
        false,
        imm,
        std.mem.asBytes(&checkerboard),
    );
    try deletion_queue.push(.{ .gpu_image = checkerboard_image });
    const checkerboard_image_handle: u32 = @intCast(images.items.len);
    try images.append(allocator, checkerboard_image);

    const white_image: gpu.Image = try .initWithData(
        gfx,
        .r8g8b8a8_unorm,
        .{ .width = 1, .height = 1 },
        .{ .sampled = true },
        false,
        imm,
        std.mem.asBytes(&Rgba.white),
    );
    try deletion_queue.push(.{ .gpu_image = white_image });
    const white_image_handle: u32 = @intCast(images.items.len);
    try images.append(allocator, white_image);

    const grey_image: gpu.Image = try .initWithData(
        gfx,
        .r8g8b8a8_unorm,
        .{ .width = 1, .height = 1 },
        .{ .sampled = true },
        false,
        imm,
        std.mem.asBytes(&Rgba.grey),
    );
    try deletion_queue.push(.{ .gpu_image = grey_image });
    const grey_image_handle: u32 = @intCast(images.items.len);
    try images.append(allocator, grey_image);

    const black_image: gpu.Image = try .initWithData(
        gfx,
        .r8g8b8a8_unorm,
        .{ .width = 1, .height = 1 },
        .{ .sampled = true },
        false,
        imm,
        std.mem.asBytes(&Rgba.black),
    );
    try deletion_queue.push(.{ .gpu_image = black_image });
    const black_image_handle: u32 = @intCast(images.items.len);
    try images.append(allocator, black_image);

    const nearest_sampler = vkinit.samplerCreateInfo(.nearest);
    const nearest_sampler_handle: u32 = @intCast(samplers.items.len);
    try samplers.append(allocator, nearest_sampler);

    const linear_sampler = vkinit.samplerCreateInfo(.linear);
    const linear_sampler_handle: u32 = @intCast(samplers.items.len);
    try samplers.append(allocator, linear_sampler);

    return .{
        .white_image = white_image_handle,
        .grey_image = grey_image_handle,
        .black_image = black_image_handle,
        .checkerboard_image = checkerboard_image_handle,
        .nearest_sampler = nearest_sampler_handle,
        .linear_sampler = linear_sampler_handle,
    };
}
