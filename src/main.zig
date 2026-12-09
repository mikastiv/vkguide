const std = @import("std");
const sdl = @import("sdl");
const log = @import("log.zig");
const builtin = @import("builtin");
const vk = @import("vulkan");
const vkinit = @import("vkinit.zig");
const assert = std.debug.assert;

const Gfx = @import("Gfx.zig");
const Window = @import("Window.zig");
const Swapchain = @import("Swapchain.zig");
const FrameData = @import("FrameData.zig");
const CommandBuffer = vk.CommandBufferProxy;

const debug_mode = builtin.mode == .debug;
const frame_overlap = 2;

pub fn main(init: std.process.Init) !void {
    var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    const static_allocator = arena.allocator();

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

    const gfx: Gfx = try .init(static_allocator, &window, debug_mode);
    defer gfx.deinit(static_allocator, debug_mode);

    var swapchain: Swapchain = try .init(
        gpa,
        gfx.instance,
        gfx.device,
        gfx.physical_device,
        gfx.graphics_queue_family_index,
        gfx.present_queue_family_index,
        gfx.surface,
        width,
        height,
        .null,
    );
    defer swapchain.deinit(gpa, gfx.device);

    const frames: [frame_overlap]FrameData = .{
        try FrameData.init(&gfx),
        try FrameData.init(&gfx),
    };
    defer {
        for (&frames) |frame| {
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

    var frame_number: u64 = 0;
    var current_frame: u64 = 0;
    var next_signal_value: u64 = frame_overlap + 1;
    var recreate_swapchain = false;
    var stop_rendering = false;
    var running = true;
    while (running) {
        var event: sdl.SDL_Event = undefined;
        while (sdl.SDL_PollEvent(&event)) {
            switch (event.type) {
                sdl.SDL_EVENT_QUIT => running = false,
                sdl.SDL_EVENT_WINDOW_MINIMIZED => stop_rendering = true,
                sdl.SDL_EVENT_WINDOW_RESTORED => stop_rendering = false,
                else => {},
            }
        }

        if (stop_rendering) {
            sdl.SDL_Delay(100);
            continue;
        }

        const frame_data = &frames[current_frame];
        const image_index = try beginFrame(
            &gfx,
            &swapchain,
            frame_data.swapchain_semaphore,
            timeline_semaphore,
            next_signal_value,
            &recreate_swapchain,
        ) orelse continue;

        try gfx.device.resetCommandPool(frames[current_frame].command_pool, .{});
        const cmd = frames[current_frame].command_buffer;

        const cmd_begin_info: vk.CommandBufferBeginInfo = .{ .flags = .{ .one_time_submit = true } };
        try cmd.beginCommandBuffer(&cmd_begin_info);

        transitionImage(cmd, swapchain.images[image_index], .undefined, .general, .{});
        const flash: f32 = @abs(@sin(@as(f32, @floatFromInt(frame_number)) / 120.0));
        const clear_value: vk.ClearColorValue = .{ .float_32 = .{ 0, 0, flash, 1 } };
        const clear_range = vkinit.imageSubresourceRange(.{ .color = true });

        cmd.clearColorImage(swapchain.images[image_index], .general, &clear_value, @ptrCast(&clear_range));

        transitionImage(cmd, swapchain.images[image_index], .general, .present_src_khr, .{ .dst_access_mask = .{} });

        try cmd.endCommandBuffer();

        const cmd_info = vkinit.commandBufferSubmitInfo(cmd.handle);
        const wait_info = vkinit.semaphoreSubmitInfo(frame_data.swapchain_semaphore, .{ .color_attachment_output = true }, 0);
        const signal_infos = [_]vk.SemaphoreSubmitInfo{
            vkinit.semaphoreSubmitInfo(render_semaphores[image_index], .{ .all_graphics = true }, 0),
            vkinit.semaphoreSubmitInfo(timeline_semaphore, .{ .all_graphics = true }, next_signal_value),
        };

        const submit = vkinit.submitInfo(&cmd_info, &wait_info, &signal_infos);
        try gfx.gfx_queue.submit2(@ptrCast(&submit), .null);

        current_frame = (current_frame + 1) % frame_overlap;
        frame_number += 1;
        next_signal_value += 1;

        const present_info: vk.PresentInfoKHR = .{
            .wait_semaphore_count = 1,
            .p_wait_semaphores = @ptrCast(&render_semaphores[image_index]),
            .swapchain_count = 1,
            .p_swapchains = @ptrCast(&swapchain.handle),
            .p_image_indices = @ptrCast(&image_index),
        };

        const present_result = gfx.gfx_queue.presentKHR(&present_info) catch |err|
            switch (err) {
                error.OutOfDateKHR => {
                    recreate_swapchain = true;
                    return;
                },
                else => return err,
            };

        if (present_result == .suboptimal_khr) {
            recreate_swapchain = true;
        }
    }

    try gfx.device.deviceWaitIdle();
}

fn transitionImage(
    cmd: CommandBuffer,
    image: vk.Image,
    current_layout: vk.ImageLayout,
    new_layout: vk.ImageLayout,
    options: struct {
        dst_access_mask: vk.AccessFlags2 = .{ .memory_write = true, .memory_read = true },
    },
) void {
    const is_depth = new_layout == .depth_attachment_optimal;
    const aspect_mask: vk.ImageAspectFlags = .{
        .depth = is_depth,
        .color = !is_depth,
    };

    const image_barrier: vk.ImageMemoryBarrier2 = .{
        .src_stage_mask = .{ .all_commands = true },
        .src_access_mask = .{ .memory_write = true },
        .dst_stage_mask = .{ .all_commands = true },
        .dst_access_mask = options.dst_access_mask,
        .old_layout = current_layout,
        .new_layout = new_layout,
        .image = image,
        .subresource_range = vkinit.imageSubresourceRange(aspect_mask),
        .src_queue_family_index = vk.QUEUE_FAMILY_IGNORED,
        .dst_queue_family_index = vk.QUEUE_FAMILY_IGNORED,
    };

    const dependency_info: vk.DependencyInfo = .{
        .image_memory_barrier_count = 1,
        .p_image_memory_barriers = @ptrCast(&image_barrier),
    };
    cmd.pipelineBarrier2(&dependency_info);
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
