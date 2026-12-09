const std = @import("std");
const sdl_lib = @import("sdl");

pub const sdl = std.log.scoped(.sdl);

pub fn sdlError() void {
    sdl.err("{s}", .{sdl_lib.SDL_GetError()});
}

pub fn debug(comptime fmt: []const u8, args: anytype) void {
    std.log.debug(fmt, args);
}

pub fn info(comptime fmt: []const u8, args: anytype) void {
    std.log.info(fmt, args);
}

pub fn warn(comptime fmt: []const u8, args: anytype) void {
    std.log.warn(fmt, args);
}

pub fn err(comptime fmt: []const u8, args: anytype) void {
    std.log.err(fmt, args);
}
