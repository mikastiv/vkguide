const std = @import("std");

pub fn Array(comptime T: type) type {
    return struct {
        items: std.ArrayList(T),

        const Self = @This();

        pub const Handle = enum(u32) { _ };

        pub const empty: Self = .{
            .items = .empty,
        };

        pub fn append(self: *Self, allocator: std.mem.Allocator, item: T) !Handle {
            try self.items.append(allocator, item);

            return @fromBackingInt(@intCast(self.items.items.len));
        }

        pub fn get(self: *const Self, handle: Handle) ?*T {
            const index = @backingInt(handle);

            if (index == 0) return null;
            if (index - 1 >= self.items.items.len) return null;

            return &self.items.items[index - 1];
        }
    };
}
