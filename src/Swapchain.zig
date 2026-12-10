const std = @import("std");
const vk = @import("vulkan");
const vkk = @import("vk-kickstart");

const Swapchain = @This();
const Instance = vk.InstanceProxy;
const Device = vk.DeviceProxy;

handle: vk.SwapchainKHR,
image_count: u32,
extent: vk.Extent2D,
image_format: vk.Format,
images: []vk.Image,
image_views: []vk.ImageView,

pub fn init(
    allocator: std.mem.Allocator,
    instance: Instance,
    device: Device,
    physical_device: vk.PhysicalDevice,
    graphics_queue_family_index: u32,
    present_queue_family_index: u32,
    surface: vk.SurfaceKHR,
    width: u32,
    height: u32,
    old_swapchain: vk.SwapchainKHR,
) !Swapchain {
    const format: vk.Format = .b8g8r8a8_unorm;
    const color_space: vk.ColorSpaceKHR = .srgb_nonlinear_khr;
    const present_mode: vk.PresentModeKHR = .fifo_khr;

    const swapchain = try vkk.Swapchain.create(
        allocator,
        instance,
        device,
        physical_device,
        surface,
        .{
            .graphics_queue_family_index = graphics_queue_family_index,
            .present_queue_family_index = present_queue_family_index,
            .desired_extent = .{ .width = width, .height = height },
            .desired_formats = &.{.{ .format = format, .color_space = color_space }},
            .desired_present_modes = &.{present_mode},
            .image_usage_flags = .{ .color_attachment = true, .transfer_dst = true },
            .old_swapchain = old_swapchain,
        },
        null,
    );
    errdefer device.destroySwapchainKHR(swapchain.handle, null);

    const images = try device.getSwapchainImagesAllocKHR(swapchain.handle, allocator);
    errdefer allocator.free(images);

    const image_views = try swapchain.getImageViewsAlloc(allocator, device, images, null);
    errdefer {
        for (image_views) |view| {
            device.destroyImageView(view, null);
        }
        allocator.free(image_views);
    }

    return .{
        .handle = swapchain.handle,
        .image_count = swapchain.image_count,
        .extent = swapchain.extent,
        .image_format = swapchain.image_format,
        .images = images,
        .image_views = image_views,
    };
}

pub fn deinit(self: *const Swapchain, allocator: std.mem.Allocator, device: Device) void {
    for (self.image_views) |view| {
        device.destroyImageView(view, null);
    }
    device.destroySwapchainKHR(self.handle, null);
    allocator.free(self.image_views);
    allocator.free(self.images);
}
