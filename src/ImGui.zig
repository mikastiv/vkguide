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
    deletion_queue: *DeletionQueue,
) !ImGui {
    const imgui_pool_sizes = [_]vk.DescriptorPoolSize{
        .{ .type = .sampled_image, .descriptor_count = imgui.IMGUI_IMPL_VULKAN_MINIMUM_SAMPLED_IMAGE_POOL_SIZE },
        .{ .type = .sampler, .descriptor_count = imgui.IMGUI_IMPL_VULKAN_MINIMUM_SAMPLER_POOL_SIZE },
    };
    const imgui_pool_info: vk.DescriptorPoolCreateInfo = .{
        .flags = .{ .free_descriptor_set = true },
        .max_sets = imgui_pool_sizes[0].descriptor_count + imgui_pool_sizes[1].descriptor_count,
        .pool_size_count = imgui_pool_sizes.len,
        .p_pool_sizes = &imgui_pool_sizes,
    };
    const imgui_pool = try gfx.device.createDescriptorPool(&imgui_pool_info, null);
    try deletion_queue.push(.{ .descriptor_pool = imgui_pool });

    const ctx = imgui.igCreateContext(null) orelse return error.ImGuiContextCreationFailed;
    errdefer imgui.igDestroyContext(ctx);

    const scale = sdl.SDL_GetDisplayContentScale(sdl.SDL_GetPrimaryDisplay());
    const style = imgui.igGetStyle();
    imgui.igStyleColorsDark(style);
    imgui.ImGuiStyle_ScaleAllSizes(style, scale);
    style.*.FontScaleDpi = 1;

    if (!imgui.ImGui_ImplSDL3_InitForVulkan(@ptrCast(sdl_window))) return error.ImGuiSDLInitFailed;
    errdefer imgui.ImGui_ImplSDL3_Shutdown();

    const imgui_color_format: imgui.VkFormat = @intCast(@backingInt(swapchain_format));
    var imgui_info: imgui.ImGui_ImplVulkan_InitInfo = .{
        .ApiVersion = @bitCast(vk.API_VERSION_1_3),
        .Instance = @ptrCast(gfx.instance.handle),
        .PhysicalDevice = @ptrCast(gfx.physical_device),
        .Device = @ptrCast(gfx.device.handle),
        .QueueFamily = gfx.graphics_queue_family_index,
        .Queue = @ptrCast(gfx.gfx_queue.handle),
        .DescriptorPool = @ptrFromInt(@backingInt(imgui_pool)),
        .ImageCount = image_count,
        .MinImageCount = image_count,
        .UseDynamicRendering = true,
        .PipelineInfoMain = .{
            .PipelineRenderingCreateInfo = .{
                .sType = imgui.VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO,
                .colorAttachmentCount = 1,
                .pColorAttachmentFormats = &imgui_color_format,
            },
            .MSAASamples = vk.SampleCountFlags.toInt(.{ .@"1" = true }),
        },
    };
    if (!imgui.ImGui_ImplVulkan_Init(&imgui_info)) return error.ImGuiVulkanInitFailed;
    errdefer imgui.ImGui_ImplVulkan_Shutdown();

    return .{ .ctx = ctx };
}

pub fn deinit(self: *const ImGui) void {
    imgui.ImGui_ImplVulkan_Shutdown();
    imgui.ImGui_ImplSDL3_Shutdown();
    imgui.igDestroyContext(self.ctx);
}
