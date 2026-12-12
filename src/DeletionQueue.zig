const std = @import("std");
const vk = @import("vulkan");
const gpu = @import("gpu.zig");
const material = @import("material.zig");

const DeletionQueue = @This();
const Gfx = @import("Gfx.zig");

pub const Entry = union(enum) {
    command_pool: vk.CommandPool,
    semaphore: vk.Semaphore,
    image: vk.Image,
    image_view: vk.ImageView,
    pipeline: vk.Pipeline,
    descriptor_pool: vk.DescriptorPool,
    gpu_buffer: gpu.Buffer,
    gpu_image: gpu.Image,
    sampler: vk.Sampler,
    gltf_metallic_roughness: material.GltfMetallicRoughness,
};

gpa: std.mem.Allocator,
entries: std.ArrayList(Entry),

pub fn init(gpa: std.mem.Allocator) DeletionQueue {
    return .{ .gpa = gpa, .entries = .empty };
}

pub fn deinit(self: *DeletionQueue) void {
    self.entries.deinit(self.gpa);
}

pub fn push(self: *DeletionQueue, entry: Entry) !void {
    try self.entries.append(self.gpa, entry);
}

pub fn flush(self: *DeletionQueue, gfx: *const Gfx) void {
    var it = std.mem.reverseIterator(self.entries.items);
    while (it.next()) |entry| {
        switch (entry) {
            .command_pool => |pool| gfx.device.destroyCommandPool(pool, null),
            .semaphore => |semaphore| gfx.device.destroySemaphore(semaphore, null),
            .image => |image| gfx.device.destroyImage(image, null),
            .image_view => |view| gfx.device.destroyImageView(view, null),
            .pipeline => |pipeline| gfx.device.destroyPipeline(pipeline, null),
            .descriptor_pool => |pool| gfx.device.destroyDescriptorPool(pool, null),
            .gpu_buffer => |buffer| buffer.deinit(gfx),
            .gpu_image => |image| image.deinit(gfx),
            .sampler => |sampler| gfx.device.destroySampler(sampler, null),
            .gltf_metallic_roughness => |mat| mat.deinit(gfx),
        }
    }

    self.entries.clearRetainingCapacity();
}
