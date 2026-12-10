const std = @import("std");
const vk = @import("vulkan");
const vma = @import("vma");
const math = @import("math.zig");
const assert = std.debug.assert;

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

    pub fn initResource(
        gfx: *const Gfx,
        data_size: vk.DeviceSize,
        heap_properties: *const vk.PhysicalDeviceDescriptorHeapPropertiesEXT,
    ) !DescriptorHeap {
        const alignment = @max(
            heap_properties.image_descriptor_alignment,
            heap_properties.buffer_descriptor_alignment,
        );

        const resource_heap: DescriptorHeap = try .init(
            gfx,
            data_size,
            alignment,
            heap_properties.resource_heap_alignment,
            heap_properties.min_resource_heap_reserved_range,
            heap_properties.max_resource_heap_size,
        );

        return resource_heap;
    }

    pub fn deinit(self: *const DescriptorHeap, gfx: *const Gfx) void {
        gfx.vma.destroyBuffer(self.buffer.handle, self.buffer.allocation);
    }

    pub fn map(self: *const DescriptorHeap, gfx: *const Gfx) ![]u8 {
        const ptr: [*]u8 = @ptrCast(try gfx.vma.mapMemory(self.buffer.allocation));
        return ptr[0..self.data_size];
    }

    pub fn writeImage(
        self: *const DescriptorHeap,
        gfx: *const Gfx,
        view_info: *const vk.ImageViewCreateInfo,
        layout: vk.ImageLayout,
        descriptor_type: vk.DescriptorType,
        slot: u32,
        stride: vk.DeviceSize,
        size: vk.DeviceSize,
    ) !void {
        const bytes = try self.map(gfx);
        defer gfx.vma.unmapMemory(self.buffer.allocation);

        const image_info: vk.ImageDescriptorInfoEXT = .{
            .p_view = view_info,
            .layout = layout,
        };
        const resource: vk.ResourceDescriptorInfoEXT = .{
            .type = descriptor_type,
            .data = .{ .p_image = &image_info },
        };
        const image_descriptor: vk.HostAddressRangeEXT = .{
            .address = bytes.ptr + slot * stride,
            .size = size,
        };
        try gfx.device.writeResourceDescriptorsEXT(@ptrCast(&resource), @ptrCast(&image_descriptor));
    }
};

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

    const color_blend_attachment: vk.PipelineColorBlendAttachmentState = .{
        .blend_enable = .false,
        .src_color_blend_factor = .src_alpha,
        .dst_color_blend_factor = .one_minus_src_alpha,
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
        .p_depth_stencil_state = null,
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
