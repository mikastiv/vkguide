const std = @import("std");
const assert = std.debug.assert;
const math = @import("math.zig");
const sdl = @import("sdl");

const Camera = @This();

velocity: math.Vec3,
position: math.Vec3,
pitch: f32,
yaw: f32,

pub fn processSdlEvent(self: *Camera, event: *const sdl.SDL_Event, delta_time: f32) void {
    const speed = 25;

    switch (event.type) {
        sdl.SDL_EVENT_KEY_DOWN => {
            switch (event.key.scancode) {
                sdl.SDL_SCANCODE_W => self.velocity[2] = -speed * delta_time,
                sdl.SDL_SCANCODE_S => self.velocity[2] = speed * delta_time,
                sdl.SDL_SCANCODE_A => self.velocity[0] = -speed * delta_time,
                sdl.SDL_SCANCODE_D => self.velocity[0] = speed * delta_time,
                else => {},
            }
        },
        sdl.SDL_EVENT_KEY_UP => {
            switch (event.key.scancode) {
                sdl.SDL_SCANCODE_W => self.velocity[2] = 0,
                sdl.SDL_SCANCODE_S => self.velocity[2] = 0,
                sdl.SDL_SCANCODE_A => self.velocity[0] = 0,
                sdl.SDL_SCANCODE_D => self.velocity[0] = 0,
                else => {},
            }
        },
        sdl.SDL_EVENT_MOUSE_MOTION => {
            self.yaw += event.motion.xrel / 5 * delta_time;
            self.pitch -= event.motion.yrel / 5 * delta_time;
        },
        else => {},
    }
}

pub fn update(self: *Camera) void {
    const rotation = self.getRotationMatrix();
    const velocity = math.vec.mul(self.velocity, 0.5);
    const v = math.mat.mulV(rotation, math.vec3.toVec4(velocity, 0));
    self.position = math.vec.add(self.position, math.vec4.toVec3(v));
}

pub fn getViewMatrix(self: *const Camera) math.Mat4 {
    const translation = math.mat.translation(self.position);
    const rotation = self.getRotationMatrix();
    return math.mat.inverse(math.mat.mul(translation, rotation));
}

pub fn getRotationMatrix(self: *const Camera) math.Mat4 {
    const pitch_rotation = math.quat.axisAngle(self.pitch, .{ 1, 0, 0 });
    const yaw_rotation = math.quat.axisAngle(self.yaw, .{ 0, -1, 0 });
    const p = math.quat.toMat(pitch_rotation);
    const y = math.quat.toMat(yaw_rotation);
    return math.mat.mul(y, p);
}
