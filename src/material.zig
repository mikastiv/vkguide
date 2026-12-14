const std = @import("std");
const vk = @import("vulkan");
const math = @import("math.zig");
const gpu = @import("gpu.zig");
const resource = @import("resource.zig");

const Gfx = @import("Gfx.zig");

pub const max_count = 256;

pub const Pass = enum(u8) {
    main_color,
    transparent,
    other,
};

pub const Instance = struct {
    pipeline: vk.Pipeline,
    pass_type: Pass,
};

pub const GltfMaterial = struct {
    data: Instance,
};

pub const GltfMetallicRoughness = struct {
    opaque_pipeline: vk.Pipeline,
    transparent_pipeline: vk.Pipeline,

    pub const Constants = extern struct {
        color_factors: math.Vec4,
        metal_rough_factors: math.Vec4,
        color_image_index: u32,
        color_sampler_index: u32,
        metal_rough_image_index: u32,
        metal_rough_sampler_index: u32,
        extra: [13]math.Vec4 = @splat(@splat(0)),
    };

    pub const Resources = struct {
        color_image: resource.ImageHandle,
        color_sampler: resource.SamplerHandle,
        metal_rough_image: resource.ImageHandle,
        metal_rough_sampler: resource.SamplerHandle,
        data_buffer: resource.BufferHandle,
    };

    pub fn init(
        gfx: *const Gfx,
        format: vk.Format,
        depth_format: vk.Format,
        resource_heap: *const gpu.DescriptorHeap,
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

        var pipeline_settings: gpu.PipelineCreateSettings = .{
            .vertex_shader = @alignCast(@embedFile("shader.mesh.vert")),
            .fragment_shader = @alignCast(@embedFile("shader.mesh.frag")),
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
            .vertex_mappings = vertex_mappings,
            .fragment_mappings = fragment_mappings,
        };

        const opaque_pipeline = try gpu.createGraphicsPipeline(gfx, pipeline_settings);
        errdefer gfx.device.destroyPipeline(opaque_pipeline, null);

        pipeline_settings.blend_enable = .true;
        pipeline_settings.blend_mode = .additive;
        pipeline_settings.depth_write_enable = .false;

        const transparent_pipeline = try gpu.createGraphicsPipeline(gfx, pipeline_settings);
        errdefer gfx.device.destroyPipeline(transparent_pipeline, null);

        return .{
            .opaque_pipeline = opaque_pipeline,
            .transparent_pipeline = transparent_pipeline,
        };
    }

    pub fn deinit(self: *const GltfMetallicRoughness, gfx: *const Gfx) void {
        gfx.device.destroyPipeline(self.opaque_pipeline, null);
        gfx.device.destroyPipeline(self.transparent_pipeline, null);
    }
};
