const std = @import("std");
const vk = @import("vulkan");
const math = @import("main.zig");
const gpu = @import("gpu.zig");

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
};
