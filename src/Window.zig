const std = @import("std");
const vk = @import("vulkan");
const sdl = @import("sdl");
const log = @import("log.zig");
const assert = std.debug.assert;

const Window = @This();

handle: ?*sdl.SDL_Window,
width: u32,
height: u32,

pub fn init(title: [:0]const u8, width: u32, height: u32) !Window {
    const handle = sdl.SDL_CreateWindow(
        title.ptr,
        @intCast(width),
        @intCast(height),
        sdl.SDL_WINDOW_VULKAN | sdl.SDL_WINDOW_RESIZABLE,
    ) orelse {
        log.sdlError();
        return error.CreateWindowFailed;
    };

    return .{
        .handle = handle,
        .width = width,
        .height = height,
    };
}

pub fn deinit(self: *const Window) void {
    sdl.SDL_DestroyWindow(self.handle);
}

pub fn getSize(self: *const Window) struct { u32, u32 } {
    var width: c_int = 0;
    var height: c_int = 0;
    const result = sdl.SDL_GetWindowSizeInPixels(self.handle, &width, &height);
    assert(result);

    return .{ @intCast(width), @intCast(height) };
}

pub fn createVulkanSurface(self: *const Window, instance: vk.Instance) !vk.SurfaceKHR {
    var surface: vk.SurfaceKHR = .null;
    if (!sdl.SDL_Vulkan_CreateSurface(
        self.handle,
        @ptrCast(instance),
        null,
        @ptrCast(&surface),
    )) {
        log.sdlError();
        return error.CreateVulkanSurfaceFailed;
    }

    return surface;
}
