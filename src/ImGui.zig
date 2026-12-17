const std = @import("std");
const vk = @import("vulkan");
const imgui = @import("imgui");
const sdl = @import("sdl");

const ImGui = @This();
const Gfx = @import("Gfx.zig");
const DeletionQueue = @import("DeletionQueue.zig");

ctx: *imgui.ImGuiContext,

pub fn init(
    gfx: *const Gfx,
    sdl_window: *sdl.SDL_Window,
    swapchain_format: vk.Format,
    image_count: u32,
) !ImGui {
    const ctx = imgui.igCreateContext(null) orelse return error.ImGuiContextCreationFailed;
    errdefer imgui.igDestroyContext(ctx);

    const scale = sdl.SDL_GetDisplayContentScale(sdl.SDL_GetPrimaryDisplay());
    const style = imgui.igGetStyle();
    imgui.igStyleColorsDark(style);
    imgui.ImGuiStyle_ScaleAllSizes(style, scale);
    style.*.FontScaleDpi = 1;

    if (!imgui.ImGui_ImplSDL3_InitForVulkan(@ptrCast(sdl_window))) return error.ImGuiSDLInitFailed;
    errdefer imgui.ImGui_ImplSDL3_Shutdown();

    const min_pool_size = imgui.IMGUI_IMPL_VULKAN_MINIMUM_SAMPLED_IMAGE_POOL_SIZE + imgui.IMGUI_IMPL_VULKAN_MINIMUM_SAMPLER_POOL_SIZE;

    var imgui_info = std.mem.zeroes(imgui.ImGui_ImplVulkan_InitInfo);
    imgui_info.ApiVersion = @bitCast(vk.API_VERSION_1_3);
    imgui_info.Instance = @ptrCast(gfx.instance.handle);
    imgui_info.PhysicalDevice = @ptrCast(gfx.physical_device);
    imgui_info.Device = @ptrCast(gfx.device.handle);
    imgui_info.QueueFamily = gfx.graphics_queue_family_index;
    imgui_info.Queue = @ptrCast(gfx.gfx_queue.handle);
    imgui_info.DescriptorPoolSize = std.mem.alignForward(u32, min_pool_size, 16);
    imgui_info.MinImageCount = image_count;
    imgui_info.ImageCount = image_count;
    imgui_info.UseDynamicRendering = true;
    imgui_info.PipelineInfoMain.PipelineRenderingCreateInfo = .{
        .sType = imgui.VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO,
        .pNext = null,
        .colorAttachmentCount = 1,
        .pColorAttachmentFormats = @ptrCast(&swapchain_format),
        .depthAttachmentFormat = @backingInt(vk.Format.undefined),
        .stencilAttachmentFormat = @backingInt(vk.Format.undefined),
        .viewMask = 0,
    };
    imgui_info.PipelineInfoMain.MSAASamples = vk.SampleCountFlags.toInt(.{ .@"1" = true });

    if (!imgui.ImGui_ImplVulkan_Init(&imgui_info)) return error.ImGuiVulkanInitFailed;
    errdefer imgui.ImGui_ImplVulkan_Shutdown();

    return .{ .ctx = ctx };
}

pub fn deinit(self: *const ImGui) void {
    imgui.ImGui_ImplVulkan_Shutdown();
    imgui.ImGui_ImplSDL3_Shutdown();
    imgui.igDestroyContext(self.ctx);
}
