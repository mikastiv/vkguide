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
const resource = @import("resource.zig");
const material = @import("material.zig");

const Gfx = @import("Gfx.zig");
const Window = @import("Window.zig");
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

const DefaultData = struct {
    white_image: resource.ImageHandle,
    grey_image: resource.ImageHandle,
    black_image: resource.ImageHandle,
    checkerboard_image: resource.ImageHandle,
    nearest_sampler: resource.SamplerHandle,
    linear_sampler: resource.SamplerHandle,
};

const Node = struct {
    parent: *Node,
    children: std.ArrayList(*Node),
    local_transform: Mat4,
    world_transform: Mat4,
    mesh: *MeshAsset,

    fn updateTransform(self: *Node, parent_matrix: *const Mat4) void {
        self.world_transform = math.mat.mul(parent_matrix, self.local_transform);
        for (self.children.items) |child| {
            child.updateTransform(self.world_transform);
        }
    }

    fn draw(self: *const Node, allocator: std.mem.Allocator, top_matrix: Mat4, ctx: *DrawContext) !void {
        const node_matrix = math.mat.mul(top_matrix, self.world_transform);
        for (self.mesh.surfaces) |*surface| {
            const def: RenderObject = .{
                .index_count = surface.count,
                .first_index = surface.start_index,
                .index_buffer = self.mesh.buffers.index_buffer.handle,
                .material = &surface.material.data,
                .transform = node_matrix,
                .vertex_buffer_address = self.mesh.buffers.vertex_buffer.device_address,
            };
            try ctx.opaque_surfaces.append(allocator, def);
        }

        for (self.children.items) |child| {
            try child.draw(allocator, top_matrix, ctx);
        }
    }
};

const RenderObject = struct {
    index_count: u32,
    first_index: u32,
    index_buffer: vk.Buffer,
    material: *const material.Instance,
    transform: Mat4,
    vertex_buffer_address: vk.DeviceAddress,
};

const DrawContext = struct {
    opaque_surfaces: std.ArrayList(RenderObject),
};

const debug_mode = builtin.mode == .debug;
const frame_overlap = 2;

pub fn main(init: std.process.Init) !void {
    var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    const static_allocator = arena.allocator();

    var scratch_arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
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

    var frames: [frame_overlap]FrameData = .{
        try .init(gpa, &gfx),
        try .init(gpa, &gfx),
    };
    defer {
        for (&frames) |*frame| {
            frame.deinit(&gfx);
        }
    }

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

    var buffers: resource.BufferArray = .empty;
    var images: resource.ImageArray = .empty;
    var samplers: resource.SamplerArray = .empty;

    const scene_data_buffer: gpu.Buffer = try .init(&gfx, @sizeOf(gpu.SceneData), 0, .{ .uniform_buffer = true, .shader_device_address = true }, .auto, true);
    try main_deletion_queue.push(.{ .gpu_buffer = scene_data_buffer });
    const scene_data_handle = try buffers.append(static_allocator, scene_data_buffer, 0);
    _ = scene_data_handle;

    const material_constants: gpu.Buffer = try .init(&gfx, @sizeOf(material.GltfMetallicRoughness.Constants), 0, .{ .uniform_buffer = true, .shader_device_address = true }, .auto, true);
    try main_deletion_queue.push(.{ .gpu_buffer = material_constants });
    const material_constants_handle = try buffers.append(static_allocator, material_constants, 0);

    const default_data = try initDefaultData(static_allocator, &gfx, &imm, &images, &samplers, &main_deletion_queue);

    const heap_properties = gfx.getDescriptorHeapProperties();

    // draw_image, scene_data_buffer, material_data_buffer, textures
    const resource_count = images.items.items.len + gpu.textures_slot;

    const resource_heap: gpu.DescriptorHeap = try .initResource(&gfx, @intCast(resource_count), &heap_properties);
    defer resource_heap.deinit(&gfx);

    const sampler_heap: gpu.DescriptorHeap = try .initSampler(&gfx, @intCast(samplers.items.items.len), &heap_properties);
    defer sampler_heap.deinit(&gfx);

    try resource_heap.writeImages(&gfx, @ptrCast(&draw_image), .storage_image, gpu.draw_image_slot);
    try resource_heap.writeBuffers(&gfx, &.{ scene_data_buffer, material_constants }, .uniform_buffer, gpu.scene_data_slot);
    try resource_heap.writeImages(&gfx, images.items.items, .sampled_image, gpu.textures_slot);
    try sampler_heap.writeSamplers(&gfx, samplers.items.items, 0);

    const compute_mappings: []const vk.DescriptorSetAndBindingMappingEXT = &.{
        gpu.heapConstantOffsetMapping(1, 0, .{ .read_write_image_ext = true }, gpu.draw_image_slot * resource_heap.stride, resource_heap.stride),
    };

    const gradient_pipeline = try gpu.createComputePipeline(&gfx, @alignCast(@embedFile("shader.gradient")), compute_mappings);
    try main_deletion_queue.push(.{ .pipeline = gradient_pipeline });

    const sky_pipeline = try gpu.createComputePipeline(&gfx, @alignCast(@embedFile("shader.sky")), compute_mappings);
    try main_deletion_queue.push(.{ .pipeline = sky_pipeline });

    var background_effects: std.ArrayList(gpu.ComputeEffect) = .empty;
    var current_background_effect: u32 = 0;

    var compute_data = std.mem.zeroes(gpu.ComputePushConstants);

    compute_data.data1 = .{ 1, 0, 0, 1 };
    compute_data.data2 = .{ 0, 0, 1, 1 };
    try background_effects.append(static_allocator, .{ .name = "gradient", .pipeline = gradient_pipeline, .data = compute_data });

    compute_data.data1 = .{ 0.1, 0.2, 0.4, 0.97 };
    try background_effects.append(static_allocator, .{ .name = "sky", .pipeline = sky_pipeline, .data = compute_data });

    const vertex_mappings: []const vk.DescriptorSetAndBindingMappingEXT = &.{
        gpu.heapConstantOffsetMapping(0, 0, .{ .uniform_buffer_ext = true }, gpu.scene_data_slot * resource_heap.stride, resource_heap.stride),
        gpu.heapPushAddressMapping(0, 1, .{ .read_write_storage_buffer_ext = true }, @offsetOf(gpu.DrawPushConstants, "vertex_buffer")),
    };
    const fragment_mappings: []const vk.DescriptorSetAndBindingMappingEXT = &.{
        gpu.heapPushDataMapping(0, 0, .{ .uniform_buffer_ext = true }, @offsetOf(gpu.DrawPushConstants, "resource_heap_texture_base_slot")),
        gpu.heapPushDataMapping(0, 1, .{ .uniform_buffer_ext = true }, @offsetOf(gpu.DrawPushConstants, "sampler_heap_base_slot")),
    };
    const mesh_pipeline = try gpu.createGraphicsPipeline(&gfx, .{
        .vertex_shader = @alignCast(@embedFile("shader.colored_triangle_mesh.vert")),
        .fragment_shader = @alignCast(@embedFile("shader.tex_image.frag")),
        .topology = .triangle_list,
        .mode = .fill,
        .cull_mode = .{ .back = true },
        .front_face = .counter_clockwise,
        .format = draw_image.format,
        .blend_enable = .false,
        .blend_mode = .additive,
        .depth_format = depth_image.format,
        .depth_write_enable = .true,
        .depth_compare_op = .greater_or_equal,
        .vertex_mappings = vertex_mappings,
        .fragment_mappings = fragment_mappings,
    });
    try main_deletion_queue.push(.{ .pipeline = mesh_pipeline });

    const gltf_metallic_roughness: material.GltfMetallicRoughness = try .init(&gfx, draw_image.format, depth_image.format, &resource_heap);
    try main_deletion_queue.push(.{ .gltf_metallic_roughness = gltf_metallic_roughness });

    const test_mesh = try loadGltfMeshes(scratch_allocator, static_allocator, io, &gfx, &imm, "assets/basicmesh.glb");
    defer {
        for (test_mesh.?) |asset| {
            asset.buffers.vertex_buffer.deinit(&gfx);
            asset.buffers.index_buffer.deinit(&gfx);
        }
    }

    const imgui_ctx = try ImGui.init(&gfx, window.handle, swapchain.image_format, swapchain.image_count, &main_deletion_queue);
    defer imgui_ctx.deinit();

    var scene_data = std.mem.zeroes(gpu.SceneData);
    var material_resources = std.mem.zeroes(material.GltfMetallicRoughness.Resources);
    material_resources.color_image = default_data.white_image;
    material_resources.color_sampler = default_data.linear_sampler;
    material_resources.metal_rough_image = default_data.white_image;
    material_resources.metal_rough_sampler = default_data.linear_sampler;
    material_resources.data_buffer = material_constants_handle;
    const default_material_data: material.GltfMaterial = .{
        .data = .{
            .pass_type = .main_color,
            .pipeline = gltf_metallic_roughness.opaque_pipeline,
        },
    };

    var loaded_nodes: std.StringHashMap(Node) = .init(static_allocator);
    for (test_mesh.?) |*mesh| {
        const node: Node = .{
            .parent = undefined,
            .children = .empty,
            .local_transform = math.mat.identity(Mat4),
            .world_transform = math.mat.identity(Mat4),
            .mesh = mesh,
        };

        for (node.mesh.surfaces) |*surface| {
            surface.material = &default_material_data;
        }

        try loaded_nodes.put(mesh.name, node);
    }

    const scene_uniform_data: material.GltfMetallicRoughness.Constants = .{
        .color_factors = .{ 1, 1, 1, 1 },
        .metal_rough_factors = .{ 1, 0.5, 0, 0 },
        .color_image_index = images.descriptorIndex(material_resources.color_image).?,
        .color_sampler_index = samplers.descriptorIndex(material_resources.color_sampler).?,
        .metal_rough_image_index = images.descriptorIndex(material_resources.metal_rough_image).?,
        .metal_rough_sampler_index = samplers.descriptorIndex(material_resources.metal_rough_sampler).?,
    };
    try material_constants.mapCopyData(&gfx, std.mem.asBytes(&scene_uniform_data), 0);

    var main_draw_ctx: DrawContext = .{ .opaque_surfaces = .empty };
    var render_scale: f32 = 1.0;
    var texture_index: u32 = 0;
    var sampler_index: u32 = 0;
    var draw_extent: vk.Extent2D = .{ .width = draw_image.extent.width, .height = draw_image.extent.height };
    var frame_number: u64 = 0;
    var current_frame: u64 = 0;
    var next_signal_value: u64 = frame_overlap + 1;
    var resize_requested = false;
    var stop_rendering = false;
    var fullscreen = false;
    var running = true;
    while (running) {
        var event: sdl.SDL_Event = undefined;
        while (sdl.SDL_PollEvent(&event)) {
            switch (event.type) {
                sdl.SDL_EVENT_QUIT => running = false,
                sdl.SDL_EVENT_WINDOW_MINIMIZED => stop_rendering = true,
                sdl.SDL_EVENT_WINDOW_RESTORED => stop_rendering = false,
                sdl.SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED => resize_requested = true,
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

            _ = imgui.ImGui_ImplSDL3_ProcessEvent(@ptrCast(&event));
        }

        if (stop_rendering) {
            sdl.SDL_Delay(100);
            continue;
        }

        if (resize_requested) {
            try gfx.device.deviceWaitIdle();

            const w, const h = window.getSize();
            swapchain = try .init(gpa, &gfx, w, h, swapchain);

            resize_requested = false;
        }

        draw_extent.width = @min(swapchain.extent.width, draw_image.extent.width);
        draw_extent.height = @min(swapchain.extent.height, draw_image.extent.height);
        draw_extent.width = @trunc(@as(f32, @floatFromInt(draw_extent.width)) * render_scale);
        draw_extent.height = @trunc(@as(f32, @floatFromInt(draw_extent.height)) * render_scale);

        main_draw_ctx.opaque_surfaces.clearRetainingCapacity();

        const suzanne = loaded_nodes.get("Suzanne").?;
        try suzanne.draw(static_allocator, math.mat.identity(Mat4), &main_draw_ctx);

        const cube = loaded_nodes.get("Cube").?;
        var x: i32 = -3;
        while (x < 3) : (x += 1) {
            const scale = math.mat.scaling(.{ 0.2, 0.2, 0.2 });
            const translation = math.mat.translation(.{ @floatFromInt(x), 1, 0 });
            const model = math.mat.mul(translation, scale);
            try cube.draw(static_allocator, model, &main_draw_ctx);
        }

        const frame = &frames[current_frame];
        const image_index = try beginFrame(
            &gfx,
            &swapchain,
            frame.swapchain_semaphore,
            timeline_semaphore,
            next_signal_value,
            &resize_requested,
        ) orelse continue;

        const render_semaphore = render_semaphores[image_index];
        const effect = &background_effects.items[current_background_effect];
        const swapchain_image = swapchain.images[image_index];

        const aspect_ratio = @as(f32, @floatFromInt(draw_extent.width)) / @as(f32, @floatFromInt(draw_extent.height));
        scene_data.view = math.mat.lookAtRh(.{ 0, 0, 5 }, .{ 0, 0, 0 }, .{ 0, 1, 0 });
        scene_data.proj = math.mat.perspectiveFovRh(std.math.degreesToRadians(70), aspect_ratio, 10000, 0.1);
        scene_data.view_proj = math.mat.mul(scene_data.proj, scene_data.view);
        scene_data.ambient_color = .{ 0.1, 0.1, 0.1, 0.1 };
        scene_data.sunlight_color = .{ 1, 1, 1, 1 };
        scene_data.sunlight_direction = math.vec.normalize(Vec4{ 0, 1, 0.5, 1 });

        try scene_data_buffer.mapCopyData(&gfx, std.mem.asBytes(&scene_data), 0);

        imgui.ImGui_ImplVulkan_NewFrame();
        imgui.ImGui_ImplSDL3_NewFrame();
        imgui.igNewFrame();

        if (imgui.igBegin("background", null, 0)) {
            _ = imgui.igSliderFloat("Render Scale", &render_scale, 0.3, 1.0, null, 0);

            _ = imgui.igSliderInt("Texture Index", @ptrCast(&texture_index), 0, 3, null, 0);
            _ = imgui.igSliderInt("Sampler Index", @ptrCast(&sampler_index), 0, 1, null, 0);

            imgui.igText("Selected effect: %s", effect.name.ptr);

            _ = imgui.igSliderInt("Effect Index", @ptrCast(&current_background_effect), 0, @intCast(background_effects.items.len - 1), null, 0);

            _ = imgui.igDragFloat4("data1", &effect.data.data1, 0.01, 0, 1, null, 0);
            _ = imgui.igDragFloat4("data2", &effect.data.data2, 0.01, 0, 1, null, 0);
            _ = imgui.igDragFloat4("data3", &effect.data.data3, 0.01, 0, 1, null, 0);
            _ = imgui.igDragFloat4("data4", &effect.data.data4, 0.01, 0, 1, null, 0);
        }
        imgui.igEnd();

        imgui.igRender();

        frame.deletion_queue.flush(&gfx);

        try gfx.device.resetCommandPool(frames[current_frame].command_pool, .{});
        const cmd = frames[current_frame].command_buffer;

        const cmd_begin_info: vk.CommandBufferBeginInfo = .{ .flags = .{ .one_time_submit = true } };
        try cmd.beginCommandBuffer(&cmd_begin_info);

        gpu.transitionImage(cmd, draw_image.handle, .undefined, .general, .{ .color = true });

        cmd.bindResourceHeapEXT(&resource_heap.bind_info);
        cmd.bindSamplerHeapEXT(&sampler_heap.bind_info);

        drawBackground(cmd, draw_extent, effect);

        gpu.transitionImage(cmd, draw_image.handle, .general, .general, .{ .color = true });
        gpu.transitionImage(cmd, depth_image.handle, .undefined, .general, .{ .depth = true });

        drawGeometry(
            cmd,
            draw_image.view,
            depth_image.view,
            draw_extent,
            &main_draw_ctx,
        );

        gpu.transitionImage(cmd, draw_image.handle, .general, .general, .{ .color = true });
        gpu.transitionImage(cmd, swapchain_image, .undefined, .general, .{ .color = true });

        gpu.copyImageToImage(cmd, draw_image.handle, swapchain.images[image_index], draw_extent, swapchain.extent);

        gpu.transitionImage(cmd, swapchain_image, .general, .general, .{ .color = true });

        drawImGui(cmd, swapchain.image_views[image_index], swapchain.extent);

        gpu.transitionImage(cmd, swapchain_image, .general, .present_src_khr, .{ .color = true });

        try cmd.endCommandBuffer();

        try endFrame(&gfx, cmd, frame.swapchain_semaphore, render_semaphore, timeline_semaphore, next_signal_value);

        current_frame = (current_frame + 1) % frame_overlap;
        frame_number += 1;
        next_signal_value += 1;

        const present_info: vk.PresentInfoKHR = .{
            .wait_semaphore_count = 1,
            .p_wait_semaphores = @ptrCast(&render_semaphore),
            .swapchain_count = 1,
            .p_swapchains = @ptrCast(&swapchain.handle),
            .p_image_indices = @ptrCast(&image_index),
        };

        const present_result = gfx.gfx_queue.presentKHR(&present_info) catch |err|
            switch (err) {
                error.OutOfDateKHR => {
                    resize_requested = true;
                    break;
                },
                else => return err,
            };

        if (present_result == .suboptimal_khr) {
            resize_requested = true;
        }
    }

    try gfx.device.deviceWaitIdle();
}

fn drawGeometry(
    cmd: CommandBuffer,
    image_view: vk.ImageView,
    depth_view: vk.ImageView,
    extent: vk.Extent2D,
    draw_ctx: *const DrawContext,
) void {
    const color_attachment = vkinit.renderingAttachmentInfo(image_view, .general, null);
    const depth_attachment = vkinit.renderingAttachmentInfo(depth_view, .general, .{ .depth_stencil = .{ .depth = 0, .stencil = 0 } });

    const render_info = vkinit.renderingInfo(extent, &color_attachment, &depth_attachment);
    cmd.beginRendering(&render_info);

    const viewport: vk.Viewport = .{
        .x = 0,
        .y = @floatFromInt(extent.height),
        .width = @floatFromInt(extent.width),
        .height = -@as(f32, @floatFromInt(extent.height)),
        .min_depth = 0,
        .max_depth = 1,
    };
    cmd.setViewport(0, @ptrCast(&viewport));

    const scissor: vk.Rect2D = .{
        .offset = .{ .x = 0, .y = 0 },
        .extent = extent,
    };
    cmd.setScissor(0, @ptrCast(&scissor));

    for (draw_ctx.opaque_surfaces.items) |*draw| {
        cmd.bindPipeline(.graphics, draw.material.pipeline);

        cmd.bindIndexBuffer(draw.index_buffer, 0, .uint32);

        const push: gpu.DrawPushConstants = .{
            .world_matrix = draw.transform,
            .vertex_buffer = draw.vertex_buffer_address,
            .texture_index = 0,
            .sampler_index = 0,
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
    }

    cmd.endRendering();
}

fn drawBackground(
    cmd: CommandBuffer,
    draw_extent: vk.Extent2D,
    effect: *const gpu.ComputeEffect,
) void {
    cmd.bindPipeline(.compute, effect.pipeline);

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

fn loadGltfMeshes(
    scratch_allocator: std.mem.Allocator,
    gpa: std.mem.Allocator,
    io: std.Io,
    gfx: *const Gfx,
    imm: *const ImmediateContext,
    filepath: []const u8,
) !?[]gpu.MeshAsset {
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

    const parent_dir = std.fs.path.dirname(filepath) orelse ".";
    const binary = if (gltf.binary) |binary|
        binary
    else
        try Gltf.loadUri(scratch_allocator, io, parent_dir, gltf.buffers.?[0].uri.?);

    var meshes: std.ArrayList(gpu.MeshAsset) = .empty;
    var indices: std.ArrayList(u32) = .empty;
    var vertices: std.ArrayList(gpu.Vertex) = .empty;

    for (gltf.meshes.?) |mesh| {
        const name = try gpa.dupe(u8, mesh.name orelse "");
        var surfaces: std.ArrayList(gpu.GeometrySurface) = .empty;

        vertices.clearRetainingCapacity();
        indices.clearRetainingCapacity();

        for (mesh.primitives) |p| {
            const start_index = indices.items.len;
            const count = gltf.accessors.?[p.indices.?].count;

            // load indices
            {
                const accessor = &gltf.accessors.?[p.indices.?];
                try indices.ensureTotalCapacity(scratch_allocator, indices.items.len + accessor.count);

                switch (accessor.componentType) {
                    inline .unsigned_int, .unsigned_short => |component_type| {
                        const T = switch (component_type) {
                            .unsigned_int => u32,
                            .unsigned_short => u16,
                            else => unreachable,
                        };

                        var it = accessor.iterator(T, &gltf, binary);
                        while (it.next()) |index| {
                            try indices.append(scratch_allocator, index);
                        }
                    },
                    else => unreachable,
                }
            }

            // load vertex positions
            const position_accessor = &gltf.accessors.?[p.attributes.map.get("POSITION").?];
            const slice = try vertices.addManyAsSlice(scratch_allocator, position_accessor.count);
            {
                var it = position_accessor.iterator(Vec3, &gltf, binary);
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
                const accessor = &gltf.accessors.?[normals];

                var it = accessor.iterator(Vec3, &gltf, binary);
                var i: usize = 0;
                while (it.next()) |normal| : (i += 1) {
                    slice[i].normal = normal;
                }
            }

            // load UVs
            const maybe_uvs = p.attributes.map.get("TEXCOORD_0");
            if (maybe_uvs) |uvs| {
                const accessor = &gltf.accessors.?[uvs];

                var it = accessor.iterator(Vec2, &gltf, binary);
                var i: usize = 0;
                while (it.next()) |uv| : (i += 1) {
                    slice[i].uv = uv;
                }
            }

            // load vertex colors
            const maybe_colors = p.attributes.map.get("COLOR_0");
            if (maybe_colors) |colors| {
                const accessor = &gltf.accessors.?[colors];

                var it = accessor.iterator(Vec4, &gltf, binary);
                var i: usize = 0;
                while (it.next()) |color| : (i += 1) {
                    slice[i].color = color;
                }
            }

            try surfaces.append(gpa, .{
                .start_index = @intCast(start_index),
                .count = @intCast(count),
                .material = undefined,
            });
        }

        const override_colors = true;
        if (override_colors) {
            for (vertices.items) |*vertex| {
                vertex.color = math.vec3.toVec4(vertex.normal, 1);
            }
        }

        const mesh_buffers = try gpu.uploadMesh(gfx, imm, vertices.items, indices.items);

        try meshes.append(gpa, .{
            .name = name,
            .surfaces = try surfaces.toOwnedSlice(gpa),
            .buffers = mesh_buffers,
        });
    }

    return try meshes.toOwnedSlice(gpa);
}

fn beginFrame(
    gfx: *const Gfx,
    swapchain: *const Swapchain,
    swapchain_semaphore: vk.Semaphore,
    timeline_semaphore: vk.Semaphore,
    signal_value: u64,
    recreate_swapchain_pending: *bool,
) !?u32 {
    const wait_value = signal_value - frame_overlap;

    const semaphore_info = vkinit.semaphoreWaitInfo(timeline_semaphore, wait_value);
    const wait_result = try gfx.device.waitSemaphores(&semaphore_info, std.math.maxInt(u64));
    assert(wait_result == .success);

    const next_image_result = gfx.device.acquireNextImageKHR(
        swapchain.handle,
        std.math.maxInt(u64),
        swapchain_semaphore,
        .null,
    ) catch |err| switch (err) {
        error.OutOfDateKHR => {
            recreate_swapchain_pending.* = true;
            return null;
        },
        else => return err,
    };

    if (next_image_result.result == .suboptimal_khr) {
        recreate_swapchain_pending.* = true;
    }

    return next_image_result.image_index;
}

fn endFrame(
    gfx: *const Gfx,
    cmd: CommandBuffer,
    swapchain_semaphore: vk.Semaphore,
    render_semaphore: vk.Semaphore,
    timeline_semaphore: vk.Semaphore,
    signal_value: u64,
) !void {
    const cmd_info = vkinit.commandBufferSubmitInfo(cmd.handle);
    const wait_info = vkinit.semaphoreSubmitInfo(swapchain_semaphore, .{ .all_commands = true }, 0);
    const signal_infos = [_]vk.SemaphoreSubmitInfo{
        vkinit.semaphoreSubmitInfo(render_semaphore, .{ .all_commands = true }, 0),
        vkinit.semaphoreSubmitInfo(timeline_semaphore, .{ .all_commands = true }, signal_value),
    };

    const submit = vkinit.submitInfo(&cmd_info, @ptrCast(&wait_info), &signal_infos);
    try gfx.gfx_queue.submit2(@ptrCast(&submit), .null);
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
    textures: *resource.ImageArray,
    samplers: *resource.SamplerArray,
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
    const checkerboard_image_handle = try textures.append(allocator, checkerboard_image, 0);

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
    const white_image_handle = try textures.append(allocator, white_image, 1);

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
    const grey_image_handle = try textures.append(allocator, grey_image, 2);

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
    const black_image_handle = try textures.append(allocator, black_image, 3);

    const nearest_sampler = vkinit.samplerCreateInfo(.nearest);
    const nearest_sampler_handle = try samplers.append(allocator, nearest_sampler, 0);

    const linear_sampler = vkinit.samplerCreateInfo(.linear);
    const linear_sampler_handle = try samplers.append(allocator, linear_sampler, 1);

    return .{
        .white_image = white_image_handle,
        .grey_image = grey_image_handle,
        .black_image = black_image_handle,
        .checkerboard_image = checkerboard_image_handle,
        .nearest_sampler = nearest_sampler_handle,
        .linear_sampler = linear_sampler_handle,
    };
}
