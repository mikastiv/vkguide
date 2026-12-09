const vk = @import("vulkan");

pub fn imageSubresourceRange(aspect_mask: vk.ImageAspectFlags) vk.ImageSubresourceRange {
    return .{
        .aspect_mask = aspect_mask,
        .level_count = vk.REMAINING_MIP_LEVELS,
        .layer_count = vk.REMAINING_ARRAY_LAYERS,
        .base_array_layer = 0,
        .base_mip_level = 0,
    };
}

pub fn semaphoreWaitInfo(semaphore: vk.Semaphore, wait_value: u64) vk.SemaphoreWaitInfo {
    return .{
        .semaphore_count = 1,
        .p_semaphores = @ptrCast(&semaphore),
        .p_values = @ptrCast(&wait_value),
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
    wait_semaphore: *const vk.SemaphoreSubmitInfo,
    signal_semaphores: []const vk.SemaphoreSubmitInfo,
) vk.SubmitInfo2 {
    return .{
        .wait_semaphore_info_count = 1,
        .p_wait_semaphore_infos = @ptrCast(wait_semaphore),
        .command_buffer_info_count = 1,
        .p_command_buffer_infos = @ptrCast(cmd),
        .signal_semaphore_info_count = @intCast(signal_semaphores.len),
        .p_signal_semaphore_infos = signal_semaphores.ptr,
    };
}
