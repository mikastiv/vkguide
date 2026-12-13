const std = @import("std");
const vk = @import("vulkan");
const gpu = @import("gpu.zig");

pub const BufferHandle = enum(u32) { _ };
pub const ImageHandle = enum(u32) { _ };
pub const SamplerHandle = enum(u32) { _ };

pub const BufferArray = Array(gpu.Buffer, BufferHandle);
pub const ImageArray = Array(gpu.Image, ImageHandle);
pub const SamplerArray = Array(vk.SamplerCreateInfo, SamplerHandle);

pub fn Array(comptime T: type, comptime H: type) type {
    return struct {
        items: std.ArrayList(T),

        const Self = @This();
        const PackedHandle = packed struct(u32) {
            index: u24,
            descriptor_index: u8,

            fn valid(self: PackedHandle) bool {
                return self.index != 0;
            }
        };

        pub const Handle = H;

        pub const empty: Self = .{
            .items = .empty,
        };

        pub fn append(self: *Self, allocator: std.mem.Allocator, item: T, descriptor_index: u8) !Handle {
            try self.items.append(allocator, item);

            const handle: PackedHandle = .{
                .index = @intCast(self.items.items.len),
                .descriptor_index = descriptor_index,
            };

            return @fromBackingInt(@bitCast(handle));
        }

        pub fn get(self: *const Self, handle: Handle) ?*T {
            const h: PackedHandle = @bitCast(handle);

            if (!h.valid()) return null;
            if (h.index - 1 >= self.items.items.len) return null;

            return &self.items.items[h.index - 1];
        }

        pub fn descriptorIndex(self: *const Self, handle: Handle) ?u8 {
            const h: PackedHandle = @bitCast(handle);

            if (!h.valid()) return null;
            if (h.index - 1 >= self.items.items.len) return null;

            return h.descriptor_index;
        }
    };
}
