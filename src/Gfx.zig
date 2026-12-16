const std = @import("std");
const vma_lib = @import("vma");
const vk = @import("vulkan");
const vkk = @import("vk-kickstart");
const sdl = @import("sdl");

const Gfx = @This();
const Instance = vk.InstanceProxy;
const Device = vk.DeviceProxy;
const Queue = vk.QueueProxy;
const Window = @import("Window.zig");

vma: vma_lib.Allocator,
instance: Instance,
debug_messenger: vk.DebugUtilsMessengerEXT,
physical_device: vk.PhysicalDevice,
device: Device,
surface: vk.SurfaceKHR,
gfx_queue: Queue,
graphics_queue_family_index: u32,
present_queue_family_index: u32,

pub fn init(allocator: std.mem.Allocator, window: *const Window, debug_mode: bool) !Gfx {
    var instance_extensions_count: u32 = undefined;
    const instance_extensions = sdl.SDL_Vulkan_GetInstanceExtensions(&instance_extensions_count);

    const loader: vk.PfnGetInstanceProcAddr = @ptrCast(sdl.SDL_Vulkan_GetVkGetInstanceProcAddr());

    const debug_message_severity: vk.DebugUtilsMessageSeverityFlagsEXT = .{ .info_ext = true, .warning_ext = true, .error_ext = true };
    const debug_message_type: vk.DebugUtilsMessageTypeFlagsEXT = .{ .validation_ext = true, .performance_ext = true };

    const instance = try vkk.instance.create(allocator, loader, .{
        .app_name = "Vulkan Engine",
        .minimum_api_version = vk.API_VERSION_1_3,
        .required_extensions = @ptrCast(instance_extensions[0..instance_extensions_count]),
        .enable_validation = debug_mode,
        .enabled_validation_features = &.{ .best_practices_ext, .synchronization_validation_ext },
        .debug_messenger = .{
            .enable = debug_mode,
            .message_severity = debug_message_severity,
            .message_type = debug_message_type,
        },
    }, null);
    errdefer {
        instance.destroyInstance(null);
        allocator.destroy(instance.wrapper);
    }

    const debug_messenger = switch (debug_mode) {
        true => try vkk.instance.createDebugMessenger(instance, .{}, null),
        false => .null,
    };
    errdefer if (debug_mode) {
        instance.destroyDebugUtilsMessengerEXT(debug_messenger, null);
    };

    const surface = try window.createVulkanSurface(instance.handle);
    errdefer instance.destroySurfaceKHR(surface, null);

    const physical_device = try vkk.PhysicalDevice.select(allocator, instance, .{
        .surface = surface,
        .preferred_types = &.{.discrete_gpu},
        .minimum_api_version = vk.API_VERSION_1_3,
        .required_extensions = &.{
            vk.device_extensions.khr_swapchain.name,
            vk.device_extensions.khr_shader_untyped_pointers.name,
            vk.device_extensions.khr_unified_image_layouts.name,
            vk.device_extensions.ext_descriptor_heap.name,
            vk.device_extensions.ext_shader_object.name,
        },
        .required_features = .{
            .shader_int_64 = .true,
        },
        .required_features_11 = .{},
        .required_features_12 = .{
            .timeline_semaphore = .true,
            .buffer_device_address = .true,
            .scalar_block_layout = .true,
            .descriptor_indexing = .true,
        },
        .required_features_13 = .{
            .synchronization_2 = .true,
            .dynamic_rendering = .true,
        },
    });
    defer physical_device.deinit(allocator);

    var untyped_pointers: vk.PhysicalDeviceShaderUntypedPointersFeaturesKHR = .{
        .shader_untyped_pointers = .true,
    };
    var heap: vk.PhysicalDeviceDescriptorHeapFeaturesEXT = .{
        .p_next = &untyped_pointers,
        .descriptor_heap = .true,
    };
    var unified_layouts: vk.PhysicalDeviceUnifiedImageLayoutsFeaturesKHR = .{
        .p_next = &heap,
        .unified_image_layouts = .true,
    };
    var shader_object: vk.PhysicalDeviceShaderObjectFeaturesEXT = .{
        .p_next = &unified_layouts,
        .shader_object = .true,
    };

    const device = try vkk.device.create(allocator, instance, &physical_device, &shader_object, null);
    errdefer {
        device.destroyDevice(null);
        allocator.destroy(device.wrapper);
    }

    const gfx_queue_handle = device.getDeviceQueue(physical_device.graphics_queue_family_index, 0);
    const gfx_queue: Queue = .init(gfx_queue_handle, device.wrapper);

    const vulkan_functions = vma_lib.initVulkanFunctions(loader, instance, device);
    const allocator_ci: vma_lib.AllocatorCreateInfo = .{
        .flags = .{ .buffer_device_address = true },
        .instance = instance.handle,
        .physical_device = physical_device.handle,
        .device = device.handle,
        .p_vulkan_functions = &vulkan_functions,
        .vulkan_api_version = physical_device.properties.api_version,
    };
    const vma = try vma_lib.Allocator.create(&allocator_ci);
    errdefer vma.destroy();

    return .{
        .vma = vma,
        .instance = instance,
        .debug_messenger = debug_messenger,
        .physical_device = physical_device.handle,
        .device = device,
        .surface = surface,
        .gfx_queue = gfx_queue,
        .graphics_queue_family_index = physical_device.graphics_queue_family_index,
        .present_queue_family_index = physical_device.present_queue_family_index.?,
    };
}

pub fn deinit(self: *const Gfx, allocator: std.mem.Allocator, debug_mode: bool) void {
    self.vma.destroy();
    self.device.destroyDevice(null);
    allocator.destroy(self.device.wrapper);
    if (debug_mode) {
        self.instance.destroyDebugUtilsMessengerEXT(self.debug_messenger, null);
    }
    self.instance.destroySurfaceKHR(self.surface, null);
    self.instance.destroyInstance(null);
    allocator.destroy(self.instance.wrapper);
}

pub const DescriptorProperties = struct {
    alignment: vk.DeviceSize,
    size: vk.DeviceSize,
    reserved_size: vk.DeviceSize,
    max_size: vk.DeviceSize,
};

pub const DescriptorHeapProperties = struct {
    resource_heap_alignment: vk.DeviceSize,
    sampler_heap_alignment: vk.DeviceSize,
    descriptor: struct {
        buffer: DescriptorProperties,
        image: DescriptorProperties,
        resource: DescriptorProperties,
        sampler: DescriptorProperties,
    },
};

pub fn getDescriptorHeapProperties(self: *const Gfx) DescriptorHeapProperties {
    var heap_properties = std.mem.zeroes(vk.PhysicalDeviceDescriptorHeapPropertiesEXT);
    heap_properties.s_type = .physical_device_descriptor_heap_properties_ext;

    var properties: vk.PhysicalDeviceProperties2 = .{ .p_next = &heap_properties, .properties = undefined };
    self.instance.getPhysicalDeviceProperties2(self.physical_device, &properties);

    const image_descriptor_size = std.mem.alignForward(vk.DeviceSize, heap_properties.image_descriptor_size, heap_properties.image_descriptor_alignment);
    const buffer_descriptor_size = std.mem.alignForward(vk.DeviceSize, heap_properties.buffer_descriptor_size, heap_properties.buffer_descriptor_alignment);
    const resource_descriptor_alignment = @max(heap_properties.buffer_descriptor_alignment, heap_properties.image_descriptor_alignment);
    const resource_descriptor_size = std.mem.alignForward(vk.DeviceSize, @max(buffer_descriptor_size, image_descriptor_size), resource_descriptor_alignment);
    const sampler_descriptor_size = std.mem.alignForward(vk.DeviceSize, heap_properties.sampler_descriptor_size, heap_properties.sampler_descriptor_alignment);

    return .{
        .resource_heap_alignment = heap_properties.resource_heap_alignment,
        .sampler_heap_alignment = heap_properties.resource_heap_alignment,
        .descriptor = .{
            .buffer = .{
                .alignment = heap_properties.buffer_descriptor_alignment,
                .size = buffer_descriptor_size,
                .reserved_size = heap_properties.min_resource_heap_reserved_range,
                .max_size = heap_properties.max_resource_heap_size,
            },
            .image = .{
                .alignment = heap_properties.image_descriptor_alignment,
                .size = image_descriptor_size,
                .reserved_size = heap_properties.min_resource_heap_reserved_range,
                .max_size = heap_properties.max_resource_heap_size,
            },
            .resource = .{
                .alignment = resource_descriptor_alignment,
                .size = resource_descriptor_size,
                .reserved_size = heap_properties.min_resource_heap_reserved_range,
                .max_size = heap_properties.max_resource_heap_size,
            },
            .sampler = .{
                .alignment = heap_properties.sampler_descriptor_alignment,
                .size = sampler_descriptor_size,
                .reserved_size = heap_properties.min_sampler_heap_reserved_range,
                .max_size = heap_properties.max_sampler_heap_size,
            },
        },
    };
}

pub fn getApiVersion(self: *const Gfx) u32 {
    const properties = self.instance.getPhysicalDeviceProperties(self.physical_device);
    return properties.api_version;
}
