const std = @import("std");
const vk = @import("vulkan");
const vma = @import("vma");
const math = @import("math.zig");

const Gfx = @import("Gfx.zig");
const Vec4 = math.Vec4;

pub const Image = struct {
    handle: vk.Image,
    view: vk.ImageView,
    view_info: vk.ImageViewCreateInfo,
    allocation: vma.Allocation,
    extent: vk.Extent3D,
    format: vk.Format,
};

pub const ComputePushConstants = extern struct {
    data1: Vec4,
    data2: Vec4,
    data3: Vec4,
    data4: Vec4,
};

pub const ComputeEffect = struct {
    name: [:0]const u8,
    pipeline: vk.Pipeline,
    data: ComputePushConstants,
};

pub const Buffer = struct {
    handle: vk.Buffer,
    allocation: vma.Allocation,
    device_address: vk.DeviceAddress,

    pub const empty: Buffer = .{
        .handle = .null,
        .allocation = null,
        .device_address = 0,
    };

    pub fn init(
        gfx: *const Gfx,
        size: vk.DeviceSize,
        alignment: vk.DeviceSize,
        usage: vk.BufferUsageFlags,
        memory_usage: vma.MemoryUsage,
        mappable: bool,
    ) !Buffer {
        const buffer_ci: vk.BufferCreateInfo = .{
            .size = size,
            .usage = usage,
            .sharing_mode = .exclusive,
        };
        const alloc_ci: vma.AllocationCreateInfo = .{
            .flags = .{ .host_access_sequential_write = mappable },
            .usage = memory_usage,
            .memory_type_bits = 0,
            .priority = 0,
            .min_alignment = alignment,
        };
        const buffer, const allocation = try gfx.vma.createBuffer(&buffer_ci, &alloc_ci, null);
        errdefer gfx.vma.destroyBuffer(buffer, allocation);

        var device_address: vk.DeviceAddress = 0;
        if (usage.shader_device_address) {
            const address_info: vk.BufferDeviceAddressInfo = .{ .buffer = buffer };
            device_address = gfx.device.getBufferDeviceAddress(&address_info);
        }

        return .{
            .handle = buffer,
            .allocation = allocation,
            .device_address = device_address,
        };
    }

    pub fn mapCopyData(self: *const Buffer, gfx: *const Gfx, data: []const u8) !void {
        const raw_ptr = try gfx.vma.mapMemory(self.allocation);
        defer gfx.vma.unmapMemory(self.allocation);

        const ptr: [*]u8 = @ptrCast(@alignCast(raw_ptr));
        @memcpy(ptr, data);
    }
};

pub const DescriptorHeap = struct {
    buffer: Buffer,
    bind_info: vk.BindHeapInfoEXT,
    data_size: usize,

    pub fn init(
        gfx: *const Gfx,
        data_size: vk.DeviceSize,
        descriptor_alignment: vk.DeviceSize,
        heap_alignment: vk.DeviceSize,
        reserved_size: vk.DeviceSize,
        max_size: vk.DeviceSize,
    ) !DescriptorHeap {
        const reserved_offset = std.mem.alignForward(vk.DeviceSize, data_size, descriptor_alignment);
        const size = reserved_offset + reserved_size;
        if (size > max_size) return error.DescriptorHeapTooLarge;

        const buffer: Buffer = try .init(
            gfx,
            size,
            heap_alignment,
            .{ .descriptor_heap_ext = true, .shader_device_address = true },
            .auto,
            true,
        );

        return .{
            .buffer = buffer,
            .bind_info = .{
                .heap_range = .{ .address = buffer.device_address, .size = size },
                .reserved_range_offset = reserved_offset,
                .reserved_range_size = reserved_size,
            },
            .data_size = data_size,
        };
    }

    pub fn deinit(self: *const DescriptorHeap, gfx: *const Gfx) void {
        gfx.vma.destroyBuffer(self.buffer.handle, self.buffer.allocation);
    }

    pub fn map(self: *const DescriptorHeap, gfx: *const Gfx) ![]u8 {
        const ptr: [*]u8 = @ptrCast(try gfx.vma.mapMemory(self.buffer.allocation));
        return ptr[0..self.data_size];
    }
};
