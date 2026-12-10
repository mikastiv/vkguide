const std = @import("std");
const assert = std.debug.assert;
const vk = @import("vulkan");
const vkinit = @import("vkinit.zig");

const ImmediateContext = @This();
const Gfx = @import("Gfx.zig");
const CommandBuffer = vk.CommandBufferProxy;

fence: vk.Fence,
command_pool: vk.CommandPool,
command_buffer: CommandBuffer,

pub fn init(gfx: *const Gfx, queue_family_index: u32) !ImmediateContext {
    const fence_info: vk.FenceCreateInfo = .{ .flags = .{ .signaled = true } };
    const fence = try gfx.device.createFence(&fence_info, null);
    errdefer gfx.device.destroyFence(fence, null);

    const pool_info: vk.CommandPoolCreateInfo = .{
        .flags = .{ .transient = true },
        .queue_family_index = queue_family_index,
    };
    const command_pool = try gfx.device.createCommandPool(&pool_info, null);
    errdefer gfx.device.destroyCommandPool(command_pool, null);

    const command_buffer_info = vkinit.commandBufferAllocateInfo(command_pool);
    var command_buffer: vk.CommandBuffer = undefined;
    try gfx.device.allocateCommandBuffers(&command_buffer_info, @ptrCast(&command_buffer));

    const cmd: CommandBuffer = .init(command_buffer, gfx.device.wrapper);

    return .{
        .fence = fence,
        .command_pool = command_pool,
        .command_buffer = cmd,
    };
}

pub fn deinit(self: *const ImmediateContext, gfx: *const Gfx) void {
    gfx.device.destroyCommandPool(self.command_pool, null);
    gfx.device.destroyFence(self.fence, null);
}

pub fn submit(self: *const ImmediateContext, gfx: *const Gfx, ctx: anytype) !void {
    try gfx.device.resetFences(@ptrCast(&self.fence));
    try gfx.device.resetCommandPool(self.command_pool, .{});

    const cmd = self.command_buffer;
    const cmd_begin_info: vk.CommandBufferBeginInfo = .{ .flags = .{ .one_time_submit = true } };
    try cmd.beginCommandBuffer(&cmd_begin_info);

    ctx.record(cmd);

    try cmd.endCommandBuffer();

    const cmd_info = vkinit.commandBufferSubmitInfo(cmd.handle);
    const submit_info = vkinit.submitInfo(&cmd_info, &.{}, &.{});

    try gfx.gfx_queue.submit2(@ptrCast(&submit_info), self.fence);
    const result = try gfx.device.waitForFences(@ptrCast(&self.fence), .true, std.math.maxInt(u64));
    assert(result == .success);
}
