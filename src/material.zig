const std = @import("std");
const vk = @import("vulkan");
const math = @import("math.zig");
const gpu = @import("gpu.zig");
const assert = std.debug.assert;

const Gfx = @import("Gfx.zig");

pub const max_count = 256;

pub const Pass = enum(u8) {
    main_color,
    transparent,
    other,
};

pub const Instance = struct {
    id: u32,
    pipeline: gpu.PipelineSettings,
    pass_type: Pass,
};

pub const GltfMaterial = struct {
    data: Instance,
};

pub const GltfMetallicRoughness = struct {
    shaders: [2]vk.ShaderEXT,
    opaque_pipeline: gpu.PipelineSettings,
    transparent_pipeline: gpu.PipelineSettings,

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

        const vertex_mapping_info: vk.ShaderDescriptorSetAndBindingMappingInfoEXT = .{
            .mapping_count = @intCast(vertex_mappings.len),
            .p_mappings = vertex_mappings.ptr,
        };
        const fragment_mapping_info: vk.ShaderDescriptorSetAndBindingMappingInfoEXT = .{
            .mapping_count = @intCast(fragment_mappings.len),
            .p_mappings = fragment_mappings.ptr,
        };

        const vertex_code align(4) = @embedFile("shader.mesh.vert").*;
        const fragment_code align(4) = @embedFile("shader.mesh.frag").*;
        const shader_create_infos: [2]vk.ShaderCreateInfoEXT = .{
            .{
                .p_next = &vertex_mapping_info,
                .flags = .{ .link_stage_ext = true, .descriptor_heap_ext = true },
                .stage = .{ .vertex = true },
                .next_stage = .{ .fragment = true },
                .code_type = .spirv_ext,
                .code_size = vertex_code.len,
                .p_code = &vertex_code,
                .p_name = "main",
            },
            .{
                .p_next = &fragment_mapping_info,
                .flags = .{ .link_stage_ext = true, .descriptor_heap_ext = true },
                .stage = .{ .fragment = true },
                .next_stage = .{},
                .code_type = .spirv_ext,
                .code_size = fragment_code.len,
                .p_code = &fragment_code,
                .p_name = "main",
            },
        };
        var shaders: [2]vk.ShaderEXT = undefined;
        const result = try gfx.device.createShadersEXT(&shader_create_infos, null, &shaders);
        assert(result == .success);

        var pipeline_settings: gpu.PipelineSettings = .{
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

        const opaque_pipeline = pipeline_settings;

        pipeline_settings.blend_enable = .true;
        pipeline_settings.blend_mode = .additive;
        pipeline_settings.depth_write_enable = .false;

        const transparent_pipeline = pipeline_settings;

        return .{
            .shaders = shaders,
            .opaque_pipeline = opaque_pipeline,
            .transparent_pipeline = transparent_pipeline,
        };
    }

    pub fn deinit(self: *const GltfMetallicRoughness, gfx: *const Gfx) void {
        for (self.shaders) |shader| {
            gfx.device.destroyShaderEXT(shader, null);
        }
    }
};
