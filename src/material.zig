const std = @import("std");
const vk = @import("vulkan");
const math = @import("main.zig");
const gpu = @import("gpu.zig");

const Gfx = @import("Gfx.zig");
const Vec4 = math.Vec4;

pub const Pass = enum(u8) {
    main_color,
    transparent,
    other,
};

pub const Instance = struct {
    pipeline: vk.Pipeline,
    pass_type: Pass,
};

pub const GltfMetallicRoughness = struct {
    opaque_pipeline: vk.Pipeline,
    transparent_pipeline: vk.Pipeline,

    pub const Constants = extern struct {
        color_factors: Vec4,
        metal_rough_factors: Vec4,
        extra: [14]Vec4,
    };

    pub const Resources = struct {
        color_image: gpu.Image,
        color_sampler: vk.Sampler,
        metal_rough_image: gpu.Image,
        metal_rough_sampler: vk.Sampler,
        data_buffer: vk.Buffer,
        data_buffer_offset: u32,
    };

    pub fn init(gfx: *const Gfx, format: vk.Format, depth_format: vk.Format) !GltfMetallicRoughness {
        const vertex_mappings: []vk.DescriptorSetAndBindingMappingEXT = &.{
            gpu.heapPushDataMapping(0, 0, .{ .uniform_buffer_ext = true }, @offsetOf(gpu.DrawPushConstants, "resource_heap_scene_data_slot")),
        };
        const fragment_mappings: []vk.DescriptorSetAndBindingMappingEXT = &.{};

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
