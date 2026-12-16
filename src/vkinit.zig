const std = @import("std");
const vk = @import("vulkan");

pub fn imageSubresourceRange(aspect_mask: vk.ImageAspectFlags) vk.ImageSubresourceRange {
    return .{
        .aspect_mask = aspect_mask,
        .base_mip_level = 0,
        .level_count = vk.REMAINING_MIP_LEVELS,
        .base_array_layer = 0,
        .layer_count = vk.REMAINING_ARRAY_LAYERS,
    };
}

pub fn semaphoreWaitInfo(semaphore: *const vk.Semaphore, wait_value: *const u64) vk.SemaphoreWaitInfo {
    return .{
        .semaphore_count = 1,
        .p_semaphores = @ptrCast(semaphore),
        .p_values = @ptrCast(wait_value),
    };
}

pub fn semaphoreSubmitInfo(
    semaphore: vk.Semaphore,
    stage_mask: vk.PipelineStageFlags2,
    value: u64,
) vk.SemaphoreSubmitInfo {
    return .{
        .semaphore = semaphore,
        .value = value,
        .stage_mask = stage_mask,
        .device_index = 0,
    };
}

pub fn commandBufferSubmitInfo(cmd: vk.CommandBuffer) vk.CommandBufferSubmitInfo {
    return .{
        .command_buffer = cmd,
        .device_mask = 0,
    };
}

pub fn submitInfo(
    cmd: *const vk.CommandBufferSubmitInfo,
    wait_semaphores: []const vk.SemaphoreSubmitInfo,
    signal_semaphores: []const vk.SemaphoreSubmitInfo,
) vk.SubmitInfo2 {
    return .{
        .command_buffer_info_count = 1,
        .p_command_buffer_infos = @ptrCast(cmd),
        .wait_semaphore_info_count = @intCast(wait_semaphores.len),
        .p_wait_semaphore_infos = wait_semaphores.ptr,
        .signal_semaphore_info_count = @intCast(signal_semaphores.len),
        .p_signal_semaphore_infos = signal_semaphores.ptr,
    };
}

pub fn imageCreateInfo(
    format: vk.Format,
    usage: vk.ImageUsageFlags,
    extent: vk.Extent3D,
) vk.ImageCreateInfo {
    return .{
        .image_type = .@"2d",
        .format = format,
        .extent = extent,
        .mip_levels = 1,
        .array_layers = 1,
        .samples = .{ .@"1" = true },
        .tiling = .optimal,
        .usage = usage,
        .sharing_mode = .exclusive,
        .initial_layout = .undefined,
    };
}

pub fn imageViewCreateInfo(
    image: vk.Image,
    format: vk.Format,
    aspect_mask: vk.ImageAspectFlags,
) vk.ImageViewCreateInfo {
    return .{
        .image = image,
        .view_type = .@"2d",
        .format = format,
        .components = .{
            .r = .identity,
            .g = .identity,
            .b = .identity,
            .a = .identity,
        },
        .subresource_range = .{
            .aspect_mask = aspect_mask,
            .base_mip_level = 0,
            .level_count = 1,
            .base_array_layer = 0,
            .layer_count = 1,
        },
    };
}

pub fn renderingAttachmentInfo(
    view: vk.ImageView,
    layout: vk.ImageLayout,
    clear: ?vk.ClearValue,
) vk.RenderingAttachmentInfo {
    return .{
        .image_view = view,
        .image_layout = layout,
        .resolve_mode = .{},
        .resolve_image_layout = .undefined,
        .load_op = if (clear) |_| .clear else .load,
        .store_op = .store,
        .clear_value = if (clear) |c| c else std.mem.zeroes(vk.ClearValue),
    };
}

pub fn renderingInfo(
    extent: vk.Extent2D,
    color_attachment: *const vk.RenderingAttachmentInfo,
    depth_attachment: ?*const vk.RenderingAttachmentInfo,
) vk.RenderingInfo {
    return .{
        .render_area = .{
            .offset = .{ .x = 0, .y = 0 },
            .extent = extent,
        },
        .layer_count = 1,
        .view_mask = 0,
        .color_attachment_count = 1,
        .p_color_attachments = @ptrCast(color_attachment),
        .p_depth_attachment = depth_attachment,
    };
}

pub fn commandBufferAllocateInfo(pool: vk.CommandPool) vk.CommandBufferAllocateInfo {
    return .{
        .command_buffer_count = 1,
        .command_pool = pool,
        .level = .primary,
    };
}

pub fn samplerCreateInfo(filter: vk.Filter) vk.SamplerCreateInfo {
    return .{
        .mag_filter = filter,
        .min_filter = filter,
        .mipmap_mode = .nearest,
        .address_mode_u = .repeat,
        .address_mode_v = .repeat,
        .address_mode_w = .repeat,
        .anisotropy_enable = .false,
        .mip_lod_bias = 0,
        .max_anisotropy = 0,
        .compare_enable = .false,
        .compare_op = .never,
        .min_lod = 0,
        .max_lod = 0,
        .border_color = .float_transparent_black,
        .unnormalized_coordinates = .false,
    };
}

pub fn viewport(extent: vk.Extent2D) vk.Viewport {
    return .{
        .x = 0,
        .y = @floatFromInt(extent.height),
        .width = @floatFromInt(extent.width),
        .height = -@as(f32, @floatFromInt(extent.height)),
        .min_depth = 0,
        .max_depth = 1,
    };
}
