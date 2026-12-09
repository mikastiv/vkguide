const std = @import("std");
const vk = @import("vulkan");

const FrameData = @This();
const CommandBuffer = vk.CommandBufferProxy;
const Gfx = @import("Gfx.zig");
const DeletionQueue = @import("DeletionQueue.zig");

command_pool: vk.CommandPool,
command_buffer: CommandBuffer,
swapchain_semaphore: vk.Semaphore,
deletion_queue: DeletionQueue,

pub fn init(gpa: std.mem.Allocator, gfx: *const Gfx) !FrameData {
    const command_pool_info: vk.CommandPoolCreateInfo = .{
        .queue_family_index = gfx.graphics_queue_family_index,
    };
    const command_pool = try gfx.device.createCommandPool(&command_pool_info, null);
    errdefer gfx.device.destroyCommandPool(command_pool, null);

    const command_buffer_info: vk.CommandBufferAllocateInfo = .{
        .command_buffer_count = 1,
        .command_pool = command_pool,
        .level = .primary,
    };
    var command_buffer: vk.CommandBuffer = undefined;
    try gfx.device.allocateCommandBuffers(&command_buffer_info, @ptrCast(&command_buffer));

    const cmd: CommandBuffer = .init(command_buffer, gfx.device.wrapper);

    const swapchain_semaphore = try gfx.device.createSemaphore(&.{}, null);
    errdefer gfx.device.destroySemaphore(swapchain_semaphore, null);

    return .{
        .command_pool = command_pool,
        .command_buffer = cmd,
        .swapchain_semaphore = swapchain_semaphore,
        .deletion_queue = .init(gpa),
    };
}

pub fn deinit(self: *FrameData, gfx: *const Gfx) void {
    self.deletion_queue.flush(gfx);
    self.deletion_queue.deinit();
    gfx.device.destroyCommandPool(self.command_pool, null);
    gfx.device.destroySemaphore(self.swapchain_semaphore, null);
}
