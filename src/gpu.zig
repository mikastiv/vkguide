const std = @import("std");
const vk = @import("vulkan");
const vma = @import("vma");
const math = @import("math.zig");
const assert = std.debug.assert;
const vkinit = @import("vkinit.zig");
const material = @import("material.zig");

const Gfx = @import("Gfx.zig");
const ImmediateContext = @import("ImmediateContext.zig");
const CommandBuffer = vk.CommandBufferProxy;
const Vec2 = math.Vec2;
const Vec3 = math.Vec3;
const Vec4 = math.Vec4;
const Mat4 = math.Mat4;

pub const draw_image_slot = 0;
pub const scene_data_slot = 1;
pub const materials_slot = 2;
pub const textures_slot = 3;

pub const max_resources = 64;
pub const max_samplers = 16;

pub const Vertex = extern struct {
    position: Vec3,
    normal: Vec3,
    uv: Vec2,
    color: Vec4,
};

pub const ComputePushConstants = extern struct {
    data1: Vec4,
    data2: Vec4,
    data3: Vec4,
    data4: Vec4,
};

pub const DrawPushConstants = extern struct {
    world_matrix: Mat4,
    vertex_buffer: vk.DeviceAddress,
    frame_index: u32,
    material_index: u32,
    resource_heap_texture_base_slot: u32,
    sampler_heap_base_slot: u32,
};

pub const SceneData = extern struct {
    view: Mat4,
    proj: Mat4,
    view_proj: Mat4,
    ambient_color: Vec4,
    // w for sun power
    sunlight_direction: Vec4,
    sunlight_color: Vec4,
};

pub const MeshBuffers = struct {
    vertex_buffer: Buffer,
    index_buffer: Buffer,
};

pub const GeometrySurface = struct {
    start_index: u32,
    count: u32,
    material: u32,
};

pub const MeshAsset = struct {
    name: []const u8,
    surfaces: []GeometrySurface,
    buffers: MeshBuffers,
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
    size: vk.DeviceSize,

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
            .size = size,
        };
    }

    pub fn deinit(self: *const Buffer, gfx: *const Gfx) void {
        gfx.vma.destroyBuffer(self.handle, self.allocation);
    }

    pub fn mapCopyData(self: *const Buffer, gfx: *const Gfx, data: []const u8, offset: vk.DeviceSize) !void {
        const ptr: [*]u8 = @ptrCast(try gfx.vma.mapMemory(self.allocation));
        defer gfx.vma.unmapMemory(self.allocation);

        const slice = ptr[offset..][0..self.size];

        @memcpy(slice[0..data.len], data);
    }
};

pub const Image = struct {
    handle: vk.Image,
    view: vk.ImageView,
    view_info: vk.ImageViewCreateInfo,
    allocation: vma.Allocation,
    extent: vk.Extent3D,
    format: vk.Format,

    pub fn init(
        gfx: *const Gfx,
        format: vk.Format,
        extent: vk.Extent2D,
        usage: vk.ImageUsageFlags,
        mipmapped: bool,
    ) !Image {
        const draw_image_extent: vk.Extent3D = .{
            .width = extent.width,
            .height = extent.height,
            .depth = 1,
        };

        var image_info = vkinit.imageCreateInfo(format, usage, draw_image_extent);
        if (mipmapped) {
            image_info.mip_levels = std.math.log2_int(u32, @max(extent.width, extent.height));
        }

        const alloc_info: vma.AllocationCreateInfo = .{
            .usage = .auto,
            .required_flags = .{ .device_local = true },
            .memory_type_bits = 0,
            .priority = 0,
            .min_alignment = 0,
        };
        const image, const allocation = try gfx.vma.createImage(&image_info, &alloc_info, null);
        errdefer gfx.vma.destroyImage(image, allocation);

        var aspect_mask: vk.ImageAspectFlags = .{ .color = true };
        if (format == .d32_sfloat) {
            aspect_mask = .{ .depth = true };
        }

        var view_info = vkinit.imageViewCreateInfo(image, format, aspect_mask);
        view_info.subresource_range.level_count = image_info.mip_levels;

        const view = try gfx.device.createImageView(&view_info, null);

        return .{
            .handle = image,
            .view = view,
            .view_info = view_info,
            .allocation = allocation,
            .extent = draw_image_extent,
            .format = format,
        };
    }

    pub fn initWithData(
        gfx: *const Gfx,
        format: vk.Format,
        extent: vk.Extent2D,
        usage: vk.ImageUsageFlags,
        mipmapped: bool,
        imm: *const ImmediateContext,
        data: []const u8,
    ) !Image {
        const staging: Buffer = try .init(gfx, data.len, 0, .{ .transfer_src = true }, .auto, true);
        defer staging.deinit(gfx);

        try staging.mapCopyData(gfx, data, 0);

        const image: Image = try .init(gfx, format, extent, usage.merge(.{ .transfer_dst = true, .transfer_src = true }), mipmapped);
        errdefer image.deinit(gfx);

        const ctx: struct {
            buffer: vk.Buffer,
            image: vk.Image,
            extent: vk.Extent2D,

            pub fn record(ctx: @This(), cmd: CommandBuffer) void {
                transitionImage(cmd, ctx.image, .undefined, .general, .{ .color = true });

                const copy_region: vk.BufferImageCopy = .{
                    .buffer_offset = 0,
                    .buffer_row_length = 0,
                    .buffer_image_height = 0,
                    .image_subresource = .{
                        .aspect_mask = .{ .color = true },
                        .mip_level = 0,
                        .base_array_layer = 0,
                        .layer_count = 1,
                    },
                    .image_offset = .{
                        .x = 0,
                        .y = 0,
                        .z = 0,
                    },
                    .image_extent = .{
                        .width = ctx.extent.width,
                        .height = ctx.extent.height,
                        .depth = 1,
                    },
                };

                cmd.copyBufferToImage(ctx.buffer, ctx.image, .general, @ptrCast(&copy_region));

                transitionImage(cmd, ctx.image, .general, .general, .{ .color = true });
            }
        } = .{ .buffer = staging.handle, .image = image.handle, .extent = extent };

        try imm.submit(gfx, ctx);

        return image;
    }

    pub fn deinit(self: *const Image, gfx: *const Gfx) void {
        gfx.device.destroyImageView(self.view, null);
        gfx.vma.destroyImage(self.handle, self.allocation);
    }
};

pub fn transitionImage(
    cmd: CommandBuffer,
    image: vk.Image,
    current_layout: vk.ImageLayout,
    new_layout: vk.ImageLayout,
    aspect_mask: vk.ImageAspectFlags,
) void {
    const is_present_src = new_layout == .present_src_khr;
    const dst_access_mask: vk.AccessFlags2 = .{
        .memory_read = !is_present_src,
        .memory_write = !is_present_src,
    };

    const image_barrier: vk.ImageMemoryBarrier2 = .{
        .src_stage_mask = .{ .all_commands = true },
        .src_access_mask = .{ .memory_write = true },
        .dst_stage_mask = .{ .all_commands = true },
        .dst_access_mask = dst_access_mask,
        .old_layout = current_layout,
        .new_layout = new_layout,
        .image = image,
        .subresource_range = vkinit.imageSubresourceRange(aspect_mask),
        .src_queue_family_index = vk.QUEUE_FAMILY_IGNORED,
        .dst_queue_family_index = vk.QUEUE_FAMILY_IGNORED,
    };

    const dependency_info: vk.DependencyInfo = .{
        .image_memory_barrier_count = 1,
        .p_image_memory_barriers = @ptrCast(&image_barrier),
    };

    cmd.pipelineBarrier2(&dependency_info);
}

pub fn copyImageToImage(
    cmd: CommandBuffer,
    src: vk.Image,
    dst: vk.Image,
    src_size: vk.Extent2D,
    dst_size: vk.Extent2D,
) void {
    const blit_region: vk.ImageBlit2 = .{
        .src_subresource = .{
            .aspect_mask = .{ .color = true },
            .base_array_layer = 0,
            .layer_count = 1,
            .mip_level = 0,
        },
        .src_offsets = .{
            .{ .x = 0, .y = 0, .z = 0 },
            .{ .x = @intCast(src_size.width), .y = @intCast(src_size.height), .z = 1 },
        },
        .dst_subresource = .{
            .aspect_mask = .{ .color = true },
            .base_array_layer = 0,
            .layer_count = 1,
            .mip_level = 0,
        },
        .dst_offsets = .{
            .{ .x = 0, .y = 0, .z = 0 },
            .{ .x = @intCast(dst_size.width), .y = @intCast(dst_size.height), .z = 1 },
        },
    };

    const blit_info: vk.BlitImageInfo2 = .{
        .src_image = src,
        .src_image_layout = .general,
        .dst_image = dst,
        .dst_image_layout = .general,
        .region_count = 1,
        .p_regions = @ptrCast(&blit_region),
        .filter = .linear,
    };

    cmd.blitImage2(&blit_info);
}

pub const DescriptorHeap = struct {
    buffer: Buffer,
    bind_info: vk.BindHeapInfoEXT,
    data_size: vk.DeviceSize,
    stride: u32,
    mapped: []u8,

    pub fn init(
        gfx: *const Gfx,
        descriptor_count: u32,
        heap_alignment: vk.DeviceSize,
        descriptor_properties: *const Gfx.DescriptorProperties,
    ) !DescriptorHeap {
        assert(std.mem.isAligned(descriptor_properties.size, descriptor_properties.alignment));

        const data_size = descriptor_count * descriptor_properties.size;
        const size = data_size + descriptor_properties.reserved_size;

        if (size > descriptor_properties.max_size) return error.DescriptorHeapTooLarge;

        const usage: vk.BufferUsageFlags = .{ .descriptor_heap_ext = true, .shader_device_address = true };
        const buffer: Buffer = try .init(gfx, size, heap_alignment, usage, .auto, true);
        assert(std.mem.isAligned(buffer.device_address, heap_alignment));

        const ptr: [*]u8 = @ptrCast(try gfx.vma.mapMemory(buffer.allocation));
        const mapped = ptr[0..data_size];

        return .{
            .buffer = buffer,
            .bind_info = .{
                .heap_range = .{ .address = buffer.device_address, .size = size },
                .reserved_range_offset = data_size,
                .reserved_range_size = descriptor_properties.reserved_size,
            },
            .data_size = data_size,
            .stride = @intCast(descriptor_properties.size),
            .mapped = mapped,
        };
    }

    pub fn initResource(
        gfx: *const Gfx,
        descriptor_count: u32,
        heap_properties: *const Gfx.DescriptorHeapProperties,
    ) !DescriptorHeap {
        const resource_heap: DescriptorHeap = try .init(
            gfx,
            descriptor_count,
            heap_properties.resource_heap_alignment,
            &heap_properties.descriptor.resource,
        );

        return resource_heap;
    }

    pub fn initSampler(
        gfx: *const Gfx,
        descriptor_count: u32,
        heap_properties: *const Gfx.DescriptorHeapProperties,
    ) !DescriptorHeap {
        const sampler_heap: DescriptorHeap = try .init(
            gfx,
            descriptor_count,
            heap_properties.sampler_heap_alignment,
            &heap_properties.descriptor.sampler,
        );

        return sampler_heap;
    }

    pub fn deinit(self: *const DescriptorHeap, gfx: *const Gfx) void {
        gfx.vma.unmapMemory(self.buffer.allocation);
        self.buffer.deinit(gfx);
    }

    pub fn map(self: *const DescriptorHeap, gfx: *const Gfx) ![]u8 {
        const ptr: [*]u8 = @ptrCast(try gfx.vma.mapMemory(self.buffer.allocation));
        return ptr[0..self.data_size];
    }

    pub fn writeBuffers(
        self: *const DescriptorHeap,
        gfx: *const Gfx,
        buffers: []const Buffer,
        descriptor_type: vk.DescriptorType,
        first_slot: u32,
    ) !void {
        const max = 32;
        var address_ranges: [max]vk.DeviceAddressRangeEXT = undefined;
        var resources: [max]vk.ResourceDescriptorInfoEXT = undefined;
        var descriptors: [max]vk.HostAddressRangeEXT = undefined;

        const offset = first_slot * self.stride;
        for (buffers, 0..) |*buffer, i| {
            address_ranges[i] = .{
                .address = buffer.device_address,
                .size = buffer.size,
            };

            resources[i] = .{
                .type = descriptor_type,
                .data = .{
                    .p_address_range = &address_ranges[i],
                },
            };

            descriptors[i] = .{
                .address = self.mapped.ptr + offset + i * self.stride,
                .size = self.stride,
            };
        }

        try gfx.device.writeResourceDescriptorsEXT(resources[0..buffers.len], descriptors[0..buffers.len]);
    }

    pub fn writeImages(
        self: *const DescriptorHeap,
        gfx: *const Gfx,
        images: []const Image,
        descriptor_type: vk.DescriptorType,
        first_slot: u32,
    ) !void {
        const max = 32;
        var image_infos: [max]vk.ImageDescriptorInfoEXT = undefined;
        var resources: [max]vk.ResourceDescriptorInfoEXT = undefined;
        var descriptors: [max]vk.HostAddressRangeEXT = undefined;

        const offset = first_slot * self.stride;
        for (images, 0..) |*image, i| {
            image_infos[i] = .{
                .p_view = &image.view_info,
                .layout = .general,
            };

            resources[i] = .{
                .type = descriptor_type,
                .data = .{ .p_image = &image_infos[i] },
            };

            descriptors[i] = .{
                .address = self.mapped.ptr + offset + i * self.stride,
                .size = self.stride,
            };
        }

        try gfx.device.writeResourceDescriptorsEXT(resources[0..images.len], descriptors[0..images.len]);
    }

    pub fn writeSamplers(
        self: *const DescriptorHeap,
        gfx: *const Gfx,
        samplers: []const vk.SamplerCreateInfo,
        first_slot: u32,
    ) !void {
        const max = 32;
        var descriptors: [max]vk.HostAddressRangeEXT = undefined;

        const offset = first_slot * self.stride;
        for (0..samplers.len) |i| {
            descriptors[i] = .{
                .address = self.mapped.ptr + offset + i * self.stride,
                .size = self.stride,
            };
        }

        try gfx.device.writeSamplerDescriptorsEXT(samplers, descriptors[0..samplers.len]);
    }
};

pub fn heapPushAddressMapping(
    set: u32,
    binding: u32,
    resource_mask: vk.SpirvResourceTypeFlagsEXT,
    offset: u32,
) vk.DescriptorSetAndBindingMappingEXT {
    return .{
        .descriptor_set = set,
        .first_binding = binding,
        .binding_count = 1,
        .resource_mask = resource_mask,
        .source = .push_address_ext,
        .source_data = .{
            .push_address_offset = offset,
        },
    };
}

pub fn heapPushDataMapping(
    set: u32,
    binding: u32,
    resource_mask: vk.SpirvResourceTypeFlagsEXT,
    offset: u32,
) vk.DescriptorSetAndBindingMappingEXT {
    return .{
        .descriptor_set = set,
        .first_binding = binding,
        .binding_count = 1,
        .resource_mask = resource_mask,
        .source = .push_data_ext,
        .source_data = .{
            .push_data_offset = offset,
        },
    };
}

pub fn heapConstantOffsetMapping(
    set: u32,
    binding: u32,
    resource_mask: vk.SpirvResourceTypeFlagsEXT,
    offset: u32,
    stride: u32,
) vk.DescriptorSetAndBindingMappingEXT {
    return .{
        .descriptor_set = set,
        .first_binding = binding,
        .binding_count = 1,
        .resource_mask = resource_mask,
        .source = .heap_with_constant_offset_ext,
        .source_data = .{
            .constant_offset = .{
                .heap_offset = offset,
                .heap_array_stride = stride,
                .sampler_heap_offset = offset,
                .sampler_heap_array_stride = stride,
            },
        },
    };
}

pub fn uploadMesh(
    gfx: *const Gfx,
    immediate: *const ImmediateContext,
    vertices: []const Vertex,
    indices: []const u32,
) !MeshBuffers {
    const vertex_buffer_size = vertices.len * @sizeOf(Vertex);
    const index_buffer_size = indices.len * @sizeOf(u32);

    const vertex_usage: vk.BufferUsageFlags = .{ .storage_buffer = true, .transfer_dst = true, .shader_device_address = true };
    const vertex_buffer: Buffer = try .init(gfx, vertex_buffer_size, 0, vertex_usage, .auto, false);
    errdefer vertex_buffer.deinit(gfx);

    const index_usage: vk.BufferUsageFlags = .{ .index_buffer = true, .transfer_dst = true };
    const index_buffer: Buffer = try .init(gfx, index_buffer_size, 0, index_usage, .auto, false);
    errdefer index_buffer.deinit(gfx);

    const staging: Buffer = try .init(gfx, index_buffer_size + vertex_buffer_size, 0, .{ .transfer_src = true }, .auto, true);
    defer staging.deinit(gfx);

    try staging.mapCopyData(gfx, std.mem.sliceAsBytes(vertices), 0);
    try staging.mapCopyData(gfx, std.mem.sliceAsBytes(indices), vertex_buffer_size);

    const ctx: struct {
        staging: vk.Buffer,
        vertex_buffer: vk.Buffer,
        vertex_buffer_size: vk.DeviceSize,
        index_buffer: vk.Buffer,
        index_buffer_size: vk.DeviceSize,

        pub fn record(ctx: @This(), cmd: CommandBuffer) void {
            const vertex_copy: vk.BufferCopy = .{
                .src_offset = 0,
                .dst_offset = 0,
                .size = ctx.vertex_buffer_size,
            };

            cmd.copyBuffer(ctx.staging, ctx.vertex_buffer, @ptrCast(&vertex_copy));

            const index_copy: vk.BufferCopy = .{
                .src_offset = ctx.vertex_buffer_size,
                .dst_offset = 0,
                .size = ctx.index_buffer_size,
            };

            cmd.copyBuffer(ctx.staging, ctx.index_buffer, @ptrCast(&index_copy));
        }
    } = .{
        .staging = staging.handle,
        .vertex_buffer = vertex_buffer.handle,
        .vertex_buffer_size = vertex_buffer_size,
        .index_buffer = index_buffer.handle,
        .index_buffer_size = index_buffer_size,
    };

    try immediate.submit(gfx, ctx);

    return .{
        .index_buffer = index_buffer,
        .vertex_buffer = vertex_buffer,
    };
}

pub fn createComputePipeline(
    gfx: *const Gfx,
    shader_bytecode: []align(4) const u8,
    mappings: []const vk.DescriptorSetAndBindingMappingEXT,
) !vk.Pipeline {
    const shader = try createShaderModule(gfx, shader_bytecode);
    defer gfx.device.destroyShaderModule(shader, null);

    const mapping_info: vk.ShaderDescriptorSetAndBindingMappingInfoEXT = .{
        .mapping_count = @intCast(mappings.len),
        .p_mappings = mappings.ptr,
    };

    const stage_info: vk.PipelineShaderStageCreateInfo = .{
        .p_next = if (mappings.len > 0) &mapping_info else null,
        .stage = .{ .compute = true },
        .module = shader,
        .p_name = "main",
    };

    const flags: vk.PipelineCreateFlags2CreateInfo = .{
        .flags = .{ .descriptor_heap_ext = true },
    };

    const pipeline_info: vk.ComputePipelineCreateInfo = .{
        .p_next = &flags,
        .stage = stage_info,
        .base_pipeline_index = 0,
    };

    var pipeline: vk.Pipeline = .null;
    const result = try gfx.device.createComputePipelines(.null, @ptrCast(&pipeline_info), null, @ptrCast(&pipeline));
    assert(result == .success);

    return pipeline;
}

pub const PipelineCreateSettings = struct {
    vertex_shader: []align(4) const u8,
    fragment_shader: []align(4) const u8,
    topology: vk.PrimitiveTopology,
    mode: vk.PolygonMode,
    cull_mode: vk.CullModeFlags,
    front_face: vk.FrontFace,
    format: vk.Format,
    depth_format: vk.Format,
    depth_write_enable: vk.Bool32,
    depth_compare_op: vk.CompareOp,
    blend_enable: vk.Bool32,
    blend_mode: enum { additive, alpha_blend },
    vertex_mappings: []const vk.DescriptorSetAndBindingMappingEXT,
    fragment_mappings: []const vk.DescriptorSetAndBindingMappingEXT,
};

pub fn createGraphicsPipeline(gfx: *const Gfx, settings: PipelineCreateSettings) !vk.Pipeline {
    const vertex_shader = try createShaderModule(gfx, settings.vertex_shader);
    defer gfx.device.destroyShaderModule(vertex_shader, null);

    const fragment_shader = try createShaderModule(gfx, settings.fragment_shader);
    defer gfx.device.destroyShaderModule(fragment_shader, null);

    const vertex_mapping_info: vk.ShaderDescriptorSetAndBindingMappingInfoEXT = .{
        .mapping_count = @intCast(settings.vertex_mappings.len),
        .p_mappings = settings.vertex_mappings.ptr,
    };
    const fragment_mapping_info: vk.ShaderDescriptorSetAndBindingMappingInfoEXT = .{
        .mapping_count = @intCast(settings.fragment_mappings.len),
        .p_mappings = settings.fragment_mappings.ptr,
    };
    const shader_stage_infos = [_]vk.PipelineShaderStageCreateInfo{
        .{
            .p_next = if (settings.vertex_mappings.len > 0) &vertex_mapping_info else null,
            .stage = .{ .vertex = true },
            .module = vertex_shader,
            .p_name = "main",
        },
        .{
            .p_next = if (settings.fragment_mappings.len > 0) &fragment_mapping_info else null,
            .stage = .{ .fragment = true },
            .module = fragment_shader,
            .p_name = "main",
        },
    };

    const vertex_input_info: vk.PipelineVertexInputStateCreateInfo = .{};

    const input_assembly_info: vk.PipelineInputAssemblyStateCreateInfo = .{
        .topology = settings.topology,
        .primitive_restart_enable = .false,
    };

    const viewport_state_info: vk.PipelineViewportStateCreateInfo = .{
        .viewport_count = 1,
        .scissor_count = 1,
    };

    const rasterizer_info: vk.PipelineRasterizationStateCreateInfo = .{
        .depth_clamp_enable = .false,
        .rasterizer_discard_enable = .false,
        .polygon_mode = settings.mode,
        .line_width = 1.0,
        .cull_mode = settings.cull_mode,
        .front_face = settings.front_face,
        .depth_bias_enable = .false,
        .depth_bias_constant_factor = 0.0,
        .depth_bias_clamp = 0.0,
        .depth_bias_slope_factor = 0.0,
    };

    const multisample_info: vk.PipelineMultisampleStateCreateInfo = .{
        .rasterization_samples = .{ .@"1" = true },
        .sample_shading_enable = .false,
        .min_sample_shading = 1.0,
        .alpha_to_coverage_enable = .false,
        .alpha_to_one_enable = .false,
    };

    const depth_stencil_info: vk.PipelineDepthStencilStateCreateInfo = .{
        .depth_test_enable = .true,
        .depth_write_enable = settings.depth_write_enable,
        .depth_compare_op = settings.depth_compare_op,
        .depth_bounds_test_enable = .false,
        .stencil_test_enable = .false,
        .front = .{
            .fail_op = .keep,
            .pass_op = .keep,
            .depth_fail_op = .keep,
            .compare_op = .never,
            .compare_mask = 0,
            .write_mask = 0,
            .reference = 0,
        },
        .back = .{
            .fail_op = .keep,
            .pass_op = .keep,
            .depth_fail_op = .keep,
            .compare_op = .never,
            .compare_mask = 0,
            .write_mask = 0,
            .reference = 0,
        },
        .min_depth_bounds = 0,
        .max_depth_bounds = 1,
    };

    const color_blend_attachment: vk.PipelineColorBlendAttachmentState = .{
        .blend_enable = settings.blend_enable,
        .src_color_blend_factor = .src_alpha,
        .dst_color_blend_factor = switch (settings.blend_mode) {
            .additive => .one,
            .alpha_blend => .one_minus_src_alpha,
        },
        .color_blend_op = .add,
        .src_alpha_blend_factor = .one,
        .dst_alpha_blend_factor = .one_minus_src_alpha,
        .alpha_blend_op = .add,
        .color_write_mask = .{ .r = true, .g = true, .b = true, .a = true },
    };
    const color_blend_info: vk.PipelineColorBlendStateCreateInfo = .{
        .logic_op_enable = .false,
        .logic_op = .copy,
        .attachment_count = 1,
        .p_attachments = @ptrCast(&color_blend_attachment),
        .blend_constants = .{ 0, 0, 0, 0 },
    };

    const dynamic_states: []const vk.DynamicState = &.{ .viewport, .scissor };
    const dynamic_state_info: vk.PipelineDynamicStateCreateInfo = .{
        .dynamic_state_count = @intCast(dynamic_states.len),
        .p_dynamic_states = dynamic_states.ptr,
    };

    const rendering_ci: vk.PipelineRenderingCreateInfo = .{
        .view_mask = 0,
        .color_attachment_count = 1,
        .p_color_attachment_formats = @ptrCast(&settings.format),
        .depth_attachment_format = settings.depth_format,
        .stencil_attachment_format = .undefined,
    };

    const flags: vk.PipelineCreateFlags2CreateInfo = .{
        .flags = .{ .descriptor_heap_ext = true },
        .p_next = &rendering_ci,
    };

    const pipeline_info: vk.GraphicsPipelineCreateInfo = .{
        .p_next = &flags,
        .stage_count = @intCast(shader_stage_infos.len),
        .p_stages = &shader_stage_infos,
        .p_vertex_input_state = &vertex_input_info,
        .p_input_assembly_state = &input_assembly_info,
        .p_tessellation_state = null,
        .p_viewport_state = &viewport_state_info,
        .p_rasterization_state = &rasterizer_info,
        .p_multisample_state = &multisample_info,
        .p_depth_stencil_state = &depth_stencil_info,
        .p_color_blend_state = &color_blend_info,
        .p_dynamic_state = &dynamic_state_info,
        .subpass = 0,
        .base_pipeline_index = 0,
    };

    var pipeline: vk.Pipeline = .null;
    const result = try gfx.device.createGraphicsPipelines(.null, @ptrCast(&pipeline_info), null, @ptrCast(&pipeline));
    assert(result == .success);

    return pipeline;
}

fn createShaderModule(gfx: *const Gfx, bytecode: []align(4) const u8) !vk.ShaderModule {
    const create_info = vk.ShaderModuleCreateInfo{
        .code_size = bytecode.len,
        .p_code = std.mem.bytesAsSlice(u32, bytecode).ptr,
    };

    const module = try gfx.device.createShaderModule(&create_info, null);
    return module;
}
