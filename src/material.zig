const std = @import("std");
const vk = @import("vulkan");
const math = @import("math.zig");
const gpu = @import("gpu.zig");
const assert = std.debug.assert;

const shader_mesh_vert align(4) = @embedFile("shader.mesh.vert").*;
const shader_mesh_frag align(4) = @embedFile("shader.mesh_pbr.frag").*;

const Gfx = @import("Gfx.zig");
const DeletionQueue = @import("DeletionQueue.zig");

pub const max_count = 256;

pub const Pass = enum(u8) {
    main_color,
    transparent,
    other,
};

pub const Instance = struct {
    id: u32,
    pipeline: gpu.GraphicsPipeline,
};

pub const GltfMaterial = struct {
    data: Instance,
};

pub const GltfMetallicRoughness = struct {
    opaque_pipeline: gpu.GraphicsPipeline,
    transparent_pipeline: gpu.GraphicsPipeline,

    pub const Constants = extern struct {
        color_factors: math.Vec4,
        metal_rough_factors: math.Vec4,
        color_image_index: u32,
        color_sampler_index: u32,
        metal_rough_image_index: u32,
        metal_rough_sampler_index: u32,
        extra: [13]math.Vec4 = @splat(@splat(0)),
    };

    pub fn init(
        gfx: *const Gfx,
        format: vk.Format,
        depth_format: vk.Format,
        resource_heap: *const gpu.DescriptorHeap,
        deletion_queue: *DeletionQueue,
    ) !GltfMetallicRoughness {
        const vertex_mappings: []const vk.DescriptorSetAndBindingMappingEXT = &.{
            gpu.heapConstantOffsetMapping(0, 0, .{ .uniform_buffer_ext = true }, resource_heap.stride * gpu.scene_data_slot, resource_heap.stride),
            gpu.heapConstantOffsetMapping(0, 1, .{ .read_write_storage_buffer_ext = true }, resource_heap.stride * gpu.materials_slot, resource_heap.stride),
            gpu.heapPushAddressMapping(0, 2, .{ .read_write_storage_buffer_ext = true }, @offsetOf(gpu.DrawPushConstants, "vertex_buffer")),
        };
        const fragment_mappings: []const vk.DescriptorSetAndBindingMappingEXT = &.{
            gpu.heapConstantOffsetMapping(0, 0, .{ .uniform_buffer_ext = true }, resource_heap.stride * gpu.scene_data_slot, resource_heap.stride),
            gpu.heapPushDataMapping(0, 1, .{ .uniform_buffer_ext = true }, @offsetOf(gpu.DrawPushConstants, "resource_heap_texture_base_slot")),
            gpu.heapPushDataMapping(0, 2, .{ .uniform_buffer_ext = true }, @offsetOf(gpu.DrawPushConstants, "sampler_heap_base_slot")),
            gpu.heapConstantOffsetMapping(0, 3, .{ .read_write_storage_buffer_ext = true }, resource_heap.stride * gpu.materials_slot, resource_heap.stride),
        };

        const shaders = try gpu.createGraphicsShaders(
            gfx,
            &shader_mesh_vert,
            &shader_mesh_frag,
            vertex_mappings,
            fragment_mappings,
        );
        try deletion_queue.push(.{ .shader = shaders[0] });
        try deletion_queue.push(.{ .shader = shaders[1] });

        var pipeline: gpu.GraphicsPipeline = .{
            .shaders = shaders,
            .topology = .triangle_list,
            .mode = .fill,
            .cull_mode = .{ .back = true },
            .front_face = .counter_clockwise,
            .format = format,
            .depth_format = depth_format,
            .depth_write_enable = .true,
            .depth_compare_op = .greater_or_equal,
            .blend_enable = .false,
            .blend_mode = .additive,
        };

        const opaque_pipeline = pipeline;

        pipeline.blend_enable = .true;
        pipeline.blend_mode = .additive;
        pipeline.depth_write_enable = .false;

        const transparent_pipeline = pipeline;

        return .{
            .opaque_pipeline = opaque_pipeline,
            .transparent_pipeline = transparent_pipeline,
        };
    }
};
