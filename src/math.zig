// column-major

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const math = std.math;
const Child = std.meta.Child;

pub const Vec2 = [2]f32;
pub const Vec3 = [3]f32;
pub const Vec4 = [4]f32;
pub const Vec2i = [2]i32;
pub const Vec3i = [3]i32;
pub const Vec4i = [4]i32;

pub const Quat = Vec4;
const QVec = @Vector(vec.size(Quat), Child(Quat));

pub const Mat2 = [2]Vec2;
pub const Mat3 = [3]Vec3;
pub const Mat4 = [4]Vec4;

pub fn scale(comptime T: type, v: T, factor: f32) T {
    const v_float: f32 = @floatFromInt(v);
    return @trunc(v_float * factor);
}

pub fn aspectRatio(width: u32, height: u32) f32 {
    const w: f32 = @floatFromInt(width);
    const h: f32 = @floatFromInt(height);
    return w / h;
}

pub const vec2 = struct {
    pub inline fn toVec3(v: anytype, z: Child(@TypeOf(v))) [3]Child(@TypeOf(v)) {
        return .{ v[0], v[1], z };
    }

    pub inline fn toVec4(v: anytype, z: Child(@TypeOf(v)), w: Child(@TypeOf(v))) [4]Child(@TypeOf(v)) {
        return .{ v[0], v[1], z, w };
    }
};

pub const vec3 = struct {
    pub inline fn toVec2(v: anytype) [2]Child(@TypeOf(v)) {
        return .{ v[0], v[1] };
    }

    pub inline fn toVec4(v: anytype, w: Child(@TypeOf(v))) [4]Child(@TypeOf(v)) {
        return .{ v[0], v[1], v[2], w };
    }
};

pub const vec4 = struct {
    pub inline fn toVec2(v: anytype) [2]Child(@TypeOf(v)) {
        return .{ v[0], v[1] };
    }

    pub inline fn toVec3(v: anytype) [3]Child(@TypeOf(v)) {
        return .{ v[0], v[1], v[2] };
    }
};

pub const vec = struct {
    pub inline fn neg(v: anytype) @TypeOf(v) {
        const T = @TypeOf(v);
        const V = @Vector(vec.size(T), Child(T));

        const x: V = v;

        return -x;
    }

    pub inline fn add(a: anytype, b: @TypeOf(a)) @TypeOf(a, b) {
        const T = @TypeOf(a);
        const V = @Vector(vec.size(T), Child(T));

        const x: V = a;
        const y: V = b;

        return x + y;
    }

    pub inline fn sub(a: anytype, b: @TypeOf(a)) @TypeOf(a, b) {
        const T = @TypeOf(a);
        const V = @Vector(vec.size(T), Child(T));

        const x: V = a;
        const y: V = b;

        return x - y;
    }

    pub inline fn mul(a: anytype, b: Child(@TypeOf(a))) @TypeOf(a) {
        const T = @TypeOf(a);
        const V = @Vector(vec.size(T), Child(T));

        const x: V = a;
        const y: V = @splat(b);

        return x * y;
    }

    pub inline fn mulV(a: anytype, b: @TypeOf(a)) @TypeOf(a, b) {
        const T = @TypeOf(a);
        const V = @Vector(vec.size(T), Child(T));

        const x: V = a;
        const y: V = b;

        return x * y;
    }

    pub inline fn div(a: anytype, b: Child(@TypeOf(a))) @TypeOf(a) {
        const T = @TypeOf(a);
        const V = @Vector(vec.size(T), Child(T));

        const x: V = a;
        const y: V = @splat(b);

        return x / y;
    }

    pub inline fn dot(a: anytype, b: @TypeOf(a)) Child(@TypeOf(a)) {
        const T = @TypeOf(a);
        const V = @Vector(vec.size(T), Child(T));

        const x: V = a;
        const y: V = b;

        return @reduce(.Add, x * y);
    }

    pub inline fn length(v: anytype) Child(@TypeOf(v)) {
        return @sqrt(lengthSq(v));
    }

    pub inline fn lengthSq(v: anytype) Child(@TypeOf(v)) {
        return dot(v, v);
    }

    pub inline fn normalize(v: anytype) @TypeOf(v) {
        const len = length(v);
        return div(v, len);
    }

    pub fn distanceSq(a: anytype, b: anytype) Child(@TypeOf(a, b)) {
        return lengthSq(b - a);
    }

    pub fn distance(a: anytype, b: anytype) Child(@TypeOf(a, b)) {
        return @sqrt(distanceSq(a, b));
    }

    pub fn cross(a: anytype, b: @TypeOf(a)) @TypeOf(a) {
        const T = @TypeOf(a, b);
        if (vec.size(T) != 3)
            @compileError("cross product is only supported for 3-element vectors");

        const Base = Child(T);

        const x: T = a;
        const y: T = b;

        // https://geometrian.com/programming/tutorials/cross-product/index.php
        const tmp0 = @shuffle(Base, x, undefined, [3]i32{ 1, 2, 0 });
        const tmp1 = @shuffle(Base, y, undefined, [3]i32{ 2, 0, 1 });

        const tmp2 = tmp0 * y;
        const tmp3 = tmp0 * tmp1;

        const tmp4 = @shuffle(Base, tmp2, undefined, [3]i32{ 1, 2, 0 });

        return tmp3 - tmp4;
    }

    pub fn min(a: anytype, b: @TypeOf(a)) @TypeOf(a, b) {
        const T = @TypeOf(a, b);
        const V = @Vector(vec.size(T), Child(T));

        const x: V = a;
        const y: V = b;

        return @min(x, y);
    }

    pub fn max(a: anytype, b: @TypeOf(a)) @TypeOf(a, b) {
        const T = @TypeOf(a, b);
        const V = @Vector(vec.size(T), Child(T));

        const x: V = a;
        const y: V = b;

        return @max(x, y);
    }

    pub const Component = enum(i32) { x, y, z, w };

    pub inline fn swizzle2(
        v: anytype,
        comptime c0: Component,
        comptime c1: Component,
    ) [2]Child(@TypeOf(v)) {
        const m: [2]i32 = .{ @backingInt(c0), @backingInt(c1) };
        return @shuffle(Child(@TypeOf(v)), v, undefined, m);
    }

    pub inline fn swizzle3(
        v: anytype,
        comptime c0: Component,
        comptime c1: Component,
        comptime c2: Component,
    ) [3]Child(@TypeOf(v)) {
        const m: [3]i32 = .{ @backingInt(c0), @backingInt(c1), @backingInt(c2) };
        return @shuffle(Child(@TypeOf(v)), v, undefined, m);
    }

    pub inline fn swizzle4(
        v: anytype,
        comptime c0: Component,
        comptime c1: Component,
        comptime c2: Component,
        comptime c3: Component,
    ) [4]Child(@TypeOf(v)) {
        const m: [4]i32 = .{ @backingInt(c0), @backingInt(c1), @backingInt(c2), @backingInt(c3) };
        return @shuffle(Child(@TypeOf(v)), v, undefined, m);
    }

    fn size(comptime T: type) comptime_int {
        return @typeInfo(T).array.len;
    }

    inline fn vecSwizzle4(
        v: anytype,
        comptime c0: Component,
        comptime c1: Component,
        comptime c2: Component,
        comptime c3: Component,
    ) @Vector(4, Child(@TypeOf(v))) {
        const m: [4]i32 = .{ @backingInt(c0), @backingInt(c1), @backingInt(c2), @backingInt(c3) };
        return @shuffle(Child(@TypeOf(v)), v, undefined, m);
    }
};

test "vec.cross" {
    const a: Vec3i = .{ 3, 9, 2 };
    const b: Vec3i = .{ 1, 8, 6 };
    const c = vec.cross(a, b);

    try testing.expectEqual(38, c[0]);
    try testing.expectEqual(-16, c[1]);
    try testing.expectEqual(15, c[2]);
}

test "vec.swizzle" {
    {
        const v = Vec2i{ 82, 12 };
        try expectVecEqual(vec.swizzle2(v, .x, .x), .{ 82, 82 });
        try expectVecEqual(vec.swizzle2(v, .y, .x), .{ 12, 82 });
        try expectVecEqual(vec.swizzle3(v, .y, .x, .y), .{ 12, 82, 12 });
    }
    {
        const v = Vec3i{ 82, 12, 97 };
        try expectVecEqual(vec.swizzle3(v, .z, .z, .z), .{ 97, 97, 97 });
        try expectVecEqual(vec.swizzle3(v, .z, .y, .y), .{ 97, 12, 12 });
        try expectVecEqual(vec.swizzle3(v, .x, .y, .z), .{ 82, 12, 97 });
    }
    {
        const v = Vec4i{ 82, 12, 97, 26 };
        try expectVecEqual(vec.swizzle2(v, .w, .z), .{ 26, 97 });
        try expectVecEqual(vec.swizzle4(v, .w, .w, .w, .w), .{ 26, 26, 26, 26 });
        try expectVecEqual(vec.swizzle4(v, .x, .y, .z, .w), .{ 82, 12, 97, 26 });
        try expectVecEqual(vec.swizzle4(v, .y, .y, .x, .z), .{ 12, 12, 82, 97 });
        try expectVecEqual(vec.swizzle4(v, .z, .x, .x, .y), .{ 97, 82, 82, 12 });
    }
}

const mask = struct {
    const movelh = [4]i32{ 0, 1, ~@as(i32, 0), ~@as(i32, 1) };
    const movehl = [4]i32{ ~@as(i32, 2), ~@as(i32, 3), 2, 3 };

    const movelh_1 = [4]i32{ 0, 1, 0, 1 };
    const movehl_1 = [4]i32{ 2, 3, 2, 3 };
};

pub const mat = struct {
    pub inline fn identity(comptime T: type) T {
        const s = mat.size(T);

        comptime var result = std.mem.zeroes(T);
        inline for (0..s) |i| {
            result[i][i] = 1;
        }

        return result;
    }

    pub fn mul(a: anytype, b: @TypeOf(a)) @TypeOf(a, b) {
        const M = @TypeOf(a, b);
        switch (M) {
            Mat2, Mat3, Mat4 => {
                const s = size(M);

                var result: M = undefined;
                inline for (0..s) |i| {
                    result[i] = mulV(a, b[i]);
                }

                return result;
            },
            else => @compileError("unsupported type: " ++ @typeName(M)),
        }
    }

    pub fn mulV(m: anytype, v: Child(@TypeOf(m))) @TypeOf(v) {
        const M = @TypeOf(m);
        const V = @TypeOf(v);
        const T = Child(V);

        const Vec = @Vector(v.len, T);

        switch (M) {
            Mat2 => {
                const v0 = @shuffle(T, v, undefined, [4]i32{ 0, 0, 1, 1 });
                const m0 = @shuffle(T, m[0], m[1], mask.movelh);

                const a0 = m0 * v0;

                const f0 = @shuffle(T, a0, undefined, [4]i32{ 2, 3, 2, 3 });
                const g0 = a0 + f0;

                return .{ g0[0], g0[1] };
            },
            Mat3 => {
                const vx = @shuffle(T, v, undefined, [3]i32{ 0, 0, 0 });
                const vy = @shuffle(T, v, undefined, [3]i32{ 1, 1, 1 });
                const vz = @shuffle(T, v, undefined, [3]i32{ 2, 2, 2 });

                const m0 = m[0] * vx;
                const m1 = @mulAdd(Vec, m[1], vy, m0);
                const m2 = @mulAdd(Vec, m[2], vz, m1);

                return m2;
            },
            Mat4 => {
                const vx = @shuffle(T, v, undefined, [4]i32{ 0, 0, 0, 0 });
                const vy = @shuffle(T, v, undefined, [4]i32{ 1, 1, 1, 1 });
                const vz = @shuffle(T, v, undefined, [4]i32{ 2, 2, 2, 2 });
                const vw = @shuffle(T, v, undefined, [4]i32{ 3, 3, 3, 3 });

                const m0 = m[0] * vx;
                const m1 = @mulAdd(Vec, m[1], vy, m0);
                const m2 = @mulAdd(Vec, m[2], vz, m1);
                const m3 = @mulAdd(Vec, m[3], vw, m2);

                return m3;
            },
            else => @compileError("unsupported type: " ++ @typeName(M)),
        }
    }

    pub fn mulS(m: anytype, s: Child(Child(@TypeOf(m)))) @TypeOf(m) {
        const M = @TypeOf(m);
        const V = Child(@TypeOf(m));
        const T = @TypeOf(s);

        const Vec = @Vector(vec.size(V), T);

        switch (M) {
            Mat2 => {
                return .{
                    .{ m[0][0] * s, m[0][1] * s },
                    .{ m[1][0] * s, m[1][1] * s },
                };
            },
            Mat3 => {
                const m0: Vec = m[0];
                const m1: Vec = m[1];
                const m2: Vec = m[2];

                const factor: Vec = @splat(s);

                return .{
                    m0 * factor,
                    m1 * factor,
                    m2 * factor,
                };
            },
            Mat4 => {
                const m0: Vec = m[0];
                const m1: Vec = m[1];
                const m2: Vec = m[2];
                const m3: Vec = m[3];

                const factor: Vec = @splat(s);

                return .{
                    m0 * factor,
                    m1 * factor,
                    m2 * factor,
                    m3 * factor,
                };
            },
            else => @compileError("unsupported type: " ++ @typeName(M)),
        }
    }

    pub fn determinant(m: anytype) Child(Child(@TypeOf(m))) {
        const M = @TypeOf(m);
        const V = Child(@TypeOf(m));
        const T = Child(V);

        switch (M) {
            Mat2 => return (m[0][0] * m[1][1]) - (m[1][0] * m[0][1]),
            Mat3 => {
                const a = m[0][0] * (m[1][1] * m[2][2] - m[1][2] * m[2][1]);
                const b = m[0][1] * (m[1][0] * m[2][2] - m[1][2] * m[2][0]);
                const c = m[0][2] * (m[1][0] * m[2][1] - m[1][1] * m[2][0]);
                return a - b + c;
            },
            Mat4 => {
                // https://gitlab.com/libeigen/eigen/-/blob/master/Eigen/src/LU/arch/InverseSize4.h

                const a = @shuffle(T, m[0], m[1], mask.movelh);
                const b = @shuffle(T, m[1], m[0], mask.movehl);
                const c = @shuffle(T, m[2], m[3], mask.movelh);
                const d = @shuffle(T, m[3], m[2], mask.movehl);

                const mask0 = Vec4i{ 3, 3, 0, 0 };
                const mask1 = Vec4i{ 1, 1, 2, 2 };
                const mask2 = Vec4i{ 2, 3, 0, 1 };
                const mask3 = Vec4i{ 3, 3, 1, 1 };

                var ab = @shuffle(T, a, undefined, mask0) * b;
                ab -= @shuffle(T, a, undefined, mask1) * @shuffle(T, b, undefined, mask2);

                var dc = @shuffle(T, d, undefined, mask0) * c;
                dc -= @shuffle(T, d, undefined, mask1) * @shuffle(T, c, undefined, mask2);

                var det_a = @shuffle(T, a, undefined, mask3) * a;
                det_a -= @shuffle(T, det_a, undefined, mask.movehl_1);

                var det_b = @shuffle(T, b, undefined, mask3) * b;
                det_b -= @shuffle(T, det_b, undefined, mask.movehl_1);

                var det_c = @shuffle(T, c, undefined, mask3) * c;
                det_c -= @shuffle(T, det_c, undefined, mask.movehl_1);

                var det_d = @shuffle(T, d, undefined, mask3) * d;
                det_d -= @shuffle(T, det_d, undefined, mask.movehl_1);

                var x = @shuffle(T, dc, undefined, Vec4i{ 0, 2, 1, 3 }) * ab;
                x += @shuffle(T, x, undefined, mask.movehl_1);
                x += @shuffle(T, x, undefined, Vec4i{ 1, 0, 0, 0 });

                const d1 = det_a * det_d;
                const d2 = det_b * det_c;

                const det = (d1 + d2) - x;

                return det[0];
            },
            else => @compileError("unsupported type: " ++ @typeName(M)),
        }
    }

    pub fn inverse(m: anytype) @TypeOf(m) {
        const M = @TypeOf(m);
        const V = Child(@TypeOf(m));
        const T = Child(V);

        switch (M) {
            Mat2 => {
                const rd = 1 / determinant(m);

                const m0 = @shuffle(T, m[0], m[1], Vec4i{ -2, 1, -1, 0 });
                const m1 = @Vector(4, T){ rd, -rd, -rd, rd };

                const a0 = m0 * m1;

                const f0 = @shuffle(T, a0, undefined, Vec2i{ 0, 1 });
                const f1 = @shuffle(T, a0, undefined, Vec2i{ 2, 3 });

                return .{ f0, f1 };
            },
            Mat3 => {
                // https://www.onlinemathstutor.org/post/3x3_inverses

                const a = vec.cross(m[1], m[2]);
                const b = vec.cross(m[2], m[0]);
                const c = vec.cross(m[0], m[1]);

                const inv = mat.transpose(Mat3{ a, b, c });

                const det = vec.dot(m[0], a);
                const rq = 1 / det;

                return mulS(inv, rq);
            },
            Mat4 => {
                // https://gitlab.com/libeigen/eigen/-/blob/master/Eigen/src/LU/arch/InverseSize4.h

                const Vec = @Vector(vec.size(V), T);

                const a = @shuffle(T, m[0], m[1], mask.movelh);
                const b = @shuffle(T, m[1], m[0], mask.movehl);
                const c = @shuffle(T, m[2], m[3], mask.movelh);
                const d = @shuffle(T, m[3], m[2], mask.movehl);

                const mask0 = Vec4i{ 3, 3, 0, 0 };
                const mask1 = Vec4i{ 1, 1, 2, 2 };
                const mask2 = Vec4i{ 2, 3, 0, 1 };
                const mask3 = Vec4i{ 3, 3, 1, 1 };

                var ab = @shuffle(T, a, undefined, mask0) * b;
                ab -= @shuffle(T, a, undefined, mask1) * @shuffle(T, b, undefined, mask2);

                var dc = @shuffle(T, d, undefined, mask0) * c;
                dc -= @shuffle(T, d, undefined, mask1) * @shuffle(T, c, undefined, mask2);

                var det_a = @shuffle(T, a, undefined, mask3) * a;
                det_a -= @shuffle(T, det_a, undefined, mask.movehl_1);

                var det_b = @shuffle(T, b, undefined, mask3) * b;
                det_b -= @shuffle(T, det_b, undefined, mask.movehl_1);

                var det_c = @shuffle(T, c, undefined, mask3) * c;
                det_c -= @shuffle(T, det_c, undefined, mask.movehl_1);

                var det_d = @shuffle(T, d, undefined, mask3) * d;
                det_d -= @shuffle(T, det_d, undefined, mask.movehl_1);

                var x = @shuffle(T, dc, undefined, Vec4i{ 0, 2, 1, 3 }) * ab;
                x += @shuffle(T, x, undefined, mask.movehl_1);
                x += @shuffle(T, x, undefined, Vec4i{ 1, 0, 0, 0 });

                const d1 = det_a * det_d;
                const d2 = det_b * det_c;

                const t = (d1 + d2) - x;

                const det = @shuffle(T, t, undefined, Vec4i{ 0, 0, 0, 0 });
                var rd = @as(Vec, @splat(1)) / det;

                var id = @shuffle(T, c, undefined, Vec4i{ 0, 0, 2, 2 }) * @shuffle(T, ab, undefined, mask.movelh_1);
                id += @shuffle(T, c, undefined, Vec4i{ 1, 1, 3, 3 }) * @shuffle(T, ab, undefined, mask.movehl_1);
                id = (d * @shuffle(T, det_a, undefined, Vec4i{ 0, 0, 0, 0 })) - id;

                var ia = @shuffle(T, b, undefined, Vec4i{ 0, 0, 2, 2 }) * @shuffle(T, dc, undefined, mask.movelh_1);
                ia += @shuffle(T, b, undefined, Vec4i{ 1, 1, 3, 3 }) * @shuffle(T, dc, undefined, mask.movehl_1);
                ia = (a * @shuffle(T, det_d, undefined, Vec4i{ 0, 0, 0, 0 })) - ia;

                var ib = d * @shuffle(T, ab, undefined, Vec4i{ 3, 0, 3, 0 });
                ib -= @shuffle(T, d, undefined, Vec4i{ 1, 0, 3, 2 }) * @shuffle(T, ab, undefined, Vec4i{ 2, 1, 2, 1 });
                ib = (c * @shuffle(T, det_b, undefined, Vec4i{ 0, 0, 0, 0 })) - ib;

                var ic = a * @shuffle(T, dc, undefined, Vec4i{ 3, 0, 3, 0 });
                ic -= @shuffle(T, a, undefined, Vec4i{ 1, 0, 3, 2 }) * @shuffle(T, dc, undefined, Vec4i{ 2, 1, 2, 1 });
                ic = (b * @shuffle(T, det_c, undefined, Vec4i{ 0, 0, 0, 0 })) - ic;

                const sign = Vec{ 1, -1, -1, 1 };
                rd *= sign;

                ia *= rd;
                ib *= rd;
                ic *= rd;
                id *= rd;

                const m0 = @shuffle(T, ia, ib, Vec4i{ 3, 1, -4, -2 });
                const m1 = @shuffle(T, ia, ib, Vec4i{ 2, 0, -3, -1 });
                const m2 = @shuffle(T, ic, id, Vec4i{ 3, 1, -4, -2 });
                const m3 = @shuffle(T, ic, id, Vec4i{ 2, 0, -3, -1 });

                return .{ m0, m1, m2, m3 };
            },
            else => @compileError("unsupported type: " ++ @typeName(M)),
        }
    }

    pub fn transpose(m: anytype) @TypeOf(m) {
        const M = @TypeOf(m);
        const Base = Child(Child(M));

        switch (M) {
            Mat2 => {
                const m0 = @shuffle(Base, m[0], m[1], [2]i32{ 0, ~@as(i32, 0) });
                const m1 = @shuffle(Base, m[0], m[1], [2]i32{ 1, ~@as(i32, 1) });

                return .{ m0, m1 };
            },
            Mat3 => {
                const t0 = @shuffle(Base, m[0], m[1], [4]i32{ 0, 1, ~@as(i32, 0), ~@as(i32, 1) });
                const t2 = @shuffle(Base, m[0], m[1], [4]i32{ 2, 2, ~@as(i32, 2), ~@as(i32, 2) });
                const t1 = @shuffle(Base, m[2], undefined, [4]i32{ 0, 1, 0, 0 });
                const t3 = @shuffle(Base, m[2], undefined, [4]i32{ 2, 2, 0, 0 });

                const m0 = @shuffle(Base, t0, t1, [3]i32{ 0, 2, ~@as(i32, 0) });
                const m1 = @shuffle(Base, t0, t1, [3]i32{ 1, 3, ~@as(i32, 1) });
                const m2 = @shuffle(Base, t2, t3, [3]i32{ 0, 2, ~@as(i32, 0) });

                return .{ m0, m1, m2 };
            },
            Mat4 => {
                const t0 = @shuffle(Base, m[0], m[1], [4]i32{ 0, 1, ~@as(i32, 0), ~@as(i32, 1) });
                const t2 = @shuffle(Base, m[0], m[1], [4]i32{ 2, 3, ~@as(i32, 2), ~@as(i32, 3) });
                const t1 = @shuffle(Base, m[2], m[3], [4]i32{ 0, 1, ~@as(i32, 0), ~@as(i32, 1) });
                const t3 = @shuffle(Base, m[2], m[3], [4]i32{ 2, 3, ~@as(i32, 2), ~@as(i32, 3) });

                const m0 = @shuffle(Base, t0, t1, [4]i32{ 0, 2, ~@as(i32, 0), ~@as(i32, 2) });
                const m1 = @shuffle(Base, t0, t1, [4]i32{ 1, 3, ~@as(i32, 1), ~@as(i32, 3) });
                const m2 = @shuffle(Base, t2, t3, [4]i32{ 0, 2, ~@as(i32, 0), ~@as(i32, 2) });
                const m3 = @shuffle(Base, t2, t3, [4]i32{ 1, 3, ~@as(i32, 1), ~@as(i32, 3) });

                return .{ m0, m1, m2, m3 };
            },
            else => @compileError("unsupported type: " ++ @typeName(M)),
        }
    }

    pub fn translation(t: Vec3) Mat4 {
        return .{
            .{ 1.0, 0.0, 0.0, 0.0 },
            .{ 0.0, 1.0, 0.0, 0.0 },
            .{ 0.0, 0.0, 1.0, 0.0 },
            .{ t[0], t[1], t[2], 1.0 },
        };
    }

    pub fn scaling(s: Vec3) Mat4 {
        return .{
            .{ s[0], 0.0, 0.0, 0.0 },
            .{ 0.0, s[1], 0.0, 0.0 },
            .{ 0.0, 0.0, s[2], 0.0 },
            .{ 0.0, 0.0, 0.0, 1.0 },
        };
    }

    pub const Axis = enum { x, y, z };

    pub fn rotation(angle: f32, comptime axis: Axis) Mat4 {
        const s = @sin(angle);
        const c = @cos(angle);

        return switch (axis) {
            .x => .{
                .{ 1.0, 0.0, 0.0, 0.0 },
                .{ 0.0, c, s, 0.0 },
                .{ 0.0, -s, c, 0.0 },
                .{ 0.0, 0.0, 0.0, 1.0 },
            },
            .y => .{
                .{ c, 0.0, -s, 0.0 },
                .{ 0.0, 1.0, 0.0, 0.0 },
                .{ s, 0.0, c, 0.0 },
                .{ 0.0, 0.0, 0.0, 1.0 },
            },
            .z => .{
                .{ c, s, 0.0, 0.0 },
                .{ -s, c, 0.0, 0.0 },
                .{ 0.0, 0.0, 1.0, 0.0 },
                .{ 0.0, 0.0, 0.0, 1.0 },
            },
        };
    }

    pub fn perspectiveFovLh(fovy: f32, aspect: f32, near: f32, far: f32) Mat4 {
        const tan = @tan(fovy * 0.5);

        assert(near > 0.0 and far > 0.0);
        assert(!math.approxEqAbs(f32, tan, 0.0, 0.001));
        assert(!math.approxEqAbs(f32, far, near, 0.001));
        assert(!math.approxEqAbs(f32, aspect, 0.0, 0.01));

        const h = 1.0 / tan;
        const w = h / aspect;
        const r = far / (far - near);
        return .{
            .{ w, 0.0, 0.0, 0.0 },
            .{ 0.0, h, 0.0, 0.0 },
            .{ 0.0, 0.0, r, 1.0 },
            .{ 0.0, 0.0, -r * near, 0.0 },
        };
    }

    pub fn perspectiveFovRh(fovy: f32, aspect: f32, near: f32, far: f32) Mat4 {
        const tan = @tan(fovy * 0.5);

        assert(near > 0.0 and far > 0.0);
        assert(!math.approxEqAbs(f32, tan, 0.0, 0.001));
        assert(!math.approxEqAbs(f32, far, near, 0.001));
        assert(!math.approxEqAbs(f32, aspect, 0.0, 0.01));

        const h = 1.0 / tan;
        const w = h / aspect;
        const r = far / (near - far);
        return .{
            .{ w, 0.0, 0.0, 0.0 },
            .{ 0.0, h, 0.0, 0.0 },
            .{ 0.0, 0.0, r, -1.0 },
            .{ 0.0, 0.0, r * near, 0.0 },
        };
    }

    pub fn orthographicLh(w: f32, h: f32, near: f32, far: f32) Mat4 {
        assert(!math.approxEqAbs(f32, w, 0.0, 0.001));
        assert(!math.approxEqAbs(f32, h, 0.0, 0.001));
        assert(!math.approxEqAbs(f32, far, near, 0.001));

        const r = 1 / (far - near);
        return .{
            .{ 2.0 / w, 0.0, 0.0, 0.0 },
            .{ 0.0, 2.0 / h, 0.0, 0.0 },
            .{ 0.0, 0.0, r, 0.0 },
            .{ 0.0, 0.0, -r * near, 1.0 },
        };
    }

    pub fn orthographicRh(w: f32, h: f32, near: f32, far: f32) Mat4 {
        assert(!math.approxEqAbs(f32, w, 0.0, 0.001));
        assert(!math.approxEqAbs(f32, h, 0.0, 0.001));
        assert(!math.approxEqAbs(f32, far, near, 0.001));

        const r = 1 / (near - far);
        return .{
            .{ 2.0 / w, 0.0, 0.0, 0.0 },
            .{ 0.0, 2.0 / h, 0.0, 0.0 },
            .{ 0.0, 0.0, r, 0.0 },
            .{ 0.0, 0.0, r * near, 1.0 },
        };
    }

    pub fn orthographicTopLeft(w: f32, h: f32) Mat4 {
        assert(!math.approxEqAbs(f32, w, 0.0, 0.001));
        assert(!math.approxEqAbs(f32, h, 0.0, 0.001));

        return .{
            .{ 2.0 / w, 0.0, 0.0, 0.0 },
            .{ 0.0, -2.0 / h, 0.0, 0.0 },
            .{ 0.0, 0.0, 0.0, 0.0 },
            .{ -1.0, 1.0, 0.0, 1.0 },
        };
    }

    pub fn lookToRh(eye: Vec3, dir: Vec3, up: Vec3) Mat4 {
        const z = vec.normalize(vec.neg(dir));
        const x = vec.normalize(vec.cross(up, z));
        const y = vec.cross(z, x);

        return .{
            .{ x[0], y[0], z[0], 0.0 },
            .{ x[1], y[1], z[1], 0.0 },
            .{ x[2], y[2], z[2], 0.0 },
            .{ -vec.dot(x, eye), -vec.dot(y, eye), -vec.dot(z, eye), 1.0 },
        };
    }

    pub fn lookToLh(eye: Vec3, dir: Vec3, up: Vec3) Mat4 {
        return lookToRh(eye, vec.neg(dir), up);
    }

    pub fn lookAtLh(eye: Vec3, target: Vec3, up: Vec3) Mat4 {
        return lookToLh(eye, vec.sub(target, eye), up);
    }

    pub fn lookAtRh(eye: Vec3, target: Vec3, up: Vec3) Mat4 {
        return lookToRh(eye, vec.sub(target, eye), up);
    }

    pub fn decompose(m: Mat4) struct { Vec3, Vec3, Quat } {
        const factor = m[3][3];
        const normalized = mulS(m, factor);

        const t = vec4.toVec3(normalized[3]);

        const x = vec4.toVec3(normalized[0]);
        const y = vec4.toVec3(normalized[1]);
        const z = vec4.toVec3(normalized[2]);
        const s: Vec3 = .{ vec.length(x), vec.length(y), vec.length(z) };

        const r: Mat3 = .{
            vec.mul(x, 1.0 / s[0]),
            vec.mul(y, 1.0 / s[1]),
            vec.mul(z, 1.0 / s[2]),
        };

        const q = quat.fromMat(r);

        return .{ t, s, q };
    }

    fn size(comptime T: type) comptime_int {
        const info = @typeInfo(T);
        const n_rows = vec.size(info.array.child);
        const n_cols = info.array.len;
        if (n_rows != n_cols)
            @compileError("non square matrix are not supported");

        return n_rows;
    }
};

test "mat.mul" {
    const a = Mat4{
        .{ 3, 4, 8, 8 },
        .{ 9, 1, 5, 2 },
        .{ 8, 2, 8, 4 },
        .{ 9, 6, 5, 2 },
    };
    const b = Mat4{
        .{ 7, 9, 1, 3 },
        .{ 8, 6, 2, 5 },
        .{ 3, 9, 1, 3 },
        .{ 0, 4, 2, 1 },
    };
    const c = mat.mul(a, b);

    try expectMatApproxEqAbs(
        Mat4{
            .{ 137, 57, 124, 84 },
            .{ 139, 72, 135, 94 },
            .{ 125, 41, 92, 52 },
            .{ 61, 14, 41, 18 },
        },
        c,
    );

    const x = Mat3{
        .{ 3, 4, 8 },
        .{ 9, 1, 5 },
        .{ 8, 2, 8 },
    };
    const y = Mat3{
        .{ 7, 9, 1 },
        .{ 8, 6, 2 },
        .{ 3, 9, 1 },
    };
    const z = mat.mul(x, y);

    try expectMatApproxEqAbs(
        Mat3{
            .{ 110, 39, 109 },
            .{ 94, 42, 110 },
            .{ 98, 23, 77 },
        },
        z,
    );

    const t = Mat2{
        .{ 3, 4 },
        .{ 9, 1 },
    };
    const u = Mat2{
        .{ 7, 9 },
        .{ 8, 6 },
    };
    const v = mat.mul(t, u);

    try expectMatApproxEqAbs(
        Mat2{
            .{ 102, 37 },
            .{ 78, 38 },
        },
        v,
    );
}

test "mat.mulV" {
    const a = Mat4{
        .{ 9, 3, 1, 9 },
        .{ 5, 4, 7, 6 },
        .{ 1, 2, 0, 8 },
        .{ 3, 1, 9, 2 },
    };
    const b = Vec4{ 3, 8, 5, 1 };
    const c = mat.mulV(a, b);

    try expectVecApproxEqAbs(Vec4{ 75, 52, 68, 117 }, c);

    const x = Mat3{
        .{ 3, 4, 8 },
        .{ 9, 1, 5 },
        .{ 8, 2, 8 },
    };
    const y = Vec3{ 7, 9, 1 };
    const z = mat.mulV(x, y);

    try expectVecApproxEqAbs(Vec3{ 110, 39, 109 }, z);

    const t = Mat2{
        .{ 3, 4 },
        .{ 9, 1 },
    };
    const u = Vec2{ 7, 9 };
    const v = mat.mulV(t, u);

    try expectVecApproxEqAbs(Vec2{ 102, 37 }, v);
}

test "mat.determinant" {
    const tolerance = 0.0001;

    const a = Mat4{
        .{ 2, 1, 9, 3 },
        .{ 8, 9, 2, 1 },
        .{ 6, 4, 2, 9 },
        .{ 7, 0, 1, 3 },
    };

    try testing.expectApproxEqRel(3961, mat.determinant(a), tolerance);

    const b = Mat2{
        .{ 4, 6 },
        .{ 3, 8 },
    };

    try testing.expectApproxEqRel(14, mat.determinant(b), tolerance);

    const c = Mat3{
        .{ 6, 1, 1 },
        .{ 4, -2, 5 },
        .{ 2, 8, 7 },
    };

    try testing.expectApproxEqRel(-306, mat.determinant(c), tolerance);
}

test "mat.inverse" {
    const a = Mat2{
        .{ 4, 6 },
        .{ 3, 8 },
    };

    const b = mat.inverse(a);

    try expectMatApproxEqAbs(
        Mat2{
            .{ 1.0 / 14.0 * 8, 1.0 / 14.0 * -6 },
            .{ 1.0 / 14.0 * -3, 1.0 / 14.0 * 4 },
        },
        b,
    );

    const x = Mat3{
        .{ 6, 1, 1 },
        .{ 4, -2, 5 },
        .{ 2, 8, 7 },
    };

    const y = mat.inverse(x);

    try expectMatApproxEqAbs(
        Mat3{
            .{ 1.0 / 306.0 * 54, 1.0 / 306.0 * -1, 1.0 / 306.0 * -7 },
            .{ 1.0 / 306.0 * 18, 1.0 / 306.0 * -40, 1.0 / 306.0 * 26 },
            .{ 1.0 / 306.0 * -36, 1.0 / 306.0 * 46, 1.0 / 306.0 * 16 },
        },
        y,
    );

    const u = Mat4{
        .{ 2, 1, 9, 3 },
        .{ 8, 9, 2, 1 },
        .{ 6, 4, 2, 9 },
        .{ 7, 0, 1, 3 },
    };

    const v = mat.inverse(u);

    try expectMatApproxEqAbs(
        Mat4{
            .{ 1.0 / 3961.0 * -47, 1.0 / 3961.0 * 99, 1.0 / 3961.0 * -211, 1.0 / 3961.0 * 647 },
            .{ 1.0 / 3961.0 * -58, 1.0 / 3961.0 * 375, 1.0 / 3961.0 * 161, 1.0 / 3961.0 * -550 },
            .{ 1.0 / 3961.0 * 473, 1.0 / 3961.0 * 15, 1.0 / 3961.0 * -152, 1.0 / 3961.0 * -22 },
            .{ 1.0 / 3961.0 * -48, 1.0 / 3961.0 * -236, 1.0 / 3961.0 * 543, 1.0 / 3961.0 * -182 },
        },
        v,
    );
}

test "mat.transpose" {
    const a = Mat4{
        .{ 1, 2, 3, 4 },
        .{ 5, 6, 7, 8 },
        .{ 9, 10, 11, 12 },
        .{ 13, 14, 15, 16 },
    };
    const b = mat.transpose(a);

    try expectMatApproxEqAbs(
        Mat4{
            .{ 1, 5, 9, 13 },
            .{ 2, 6, 10, 14 },
            .{ 3, 7, 11, 15 },
            .{ 4, 8, 12, 16 },
        },
        b,
    );

    const x = Mat3{
        .{ 1, 2, 3 },
        .{ 4, 5, 6 },
        .{ 7, 8, 9 },
    };
    const y = mat.transpose(x);

    try expectMatApproxEqAbs(
        Mat3{
            .{ 1, 4, 7 },
            .{ 2, 5, 8 },
            .{ 3, 6, 9 },
        },
        y,
    );

    const u = Mat2{
        .{ 1, 2 },
        .{ 3, 4 },
    };
    const v = mat.transpose(u);

    try expectMatApproxEqAbs(
        Mat2{
            .{ 1, 3 },
            .{ 2, 4 },
        },
        v,
    );
}

test "mat.rotation" {
    {
        const r = mat.rotation(std.math.degreesToRadians(90), .x);
        try expectVecApproxEqAbs(Vec4{ 1.0, 0.0, 0.0, 0.0 }, r[0]);
        try expectVecApproxEqAbs(Vec4{ 0.0, 0.0, 1.0, 0.0 }, r[1]);
        try expectVecApproxEqAbs(Vec4{ 0.0, -1.0, 0.0, 0.0 }, r[2]);
        try expectVecApproxEqAbs(Vec4{ 0.0, 0.0, 0.0, 1.0 }, r[3]);
    }
    {
        const r = mat.rotation(std.math.degreesToRadians(90), .y);
        try expectVecApproxEqAbs(Vec4{ 0.0, 0.0, -1.0, 0.0 }, r[0]);
        try expectVecApproxEqAbs(Vec4{ 0.0, 1.0, 0.0, 0.0 }, r[1]);
        try expectVecApproxEqAbs(Vec4{ 1.0, 0.0, 0.0, 0.0 }, r[2]);
        try expectVecApproxEqAbs(Vec4{ 0.0, 0.0, 0.0, 1.0 }, r[3]);
    }
    {
        const r = mat.rotation(std.math.degreesToRadians(90), .z);
        try expectVecApproxEqAbs(Vec4{ 0.0, 1.0, 0.0, 0.0 }, r[0]);
        try expectVecApproxEqAbs(Vec4{ -1.0, 0.0, 0.0, 0.0 }, r[1]);
        try expectVecApproxEqAbs(Vec4{ 0.0, 0.0, 1.0, 0.0 }, r[2]);
        try expectVecApproxEqAbs(Vec4{ 0.0, 0.0, 0.0, 1.0 }, r[3]);
    }
}

pub const quat = struct {
    pub const identity: Quat = .{ 0, 0, 0, 1 };

    pub inline fn conjugate(q: Quat) Quat {
        return .{ -q[0], -q[1], -q[2], q[3] };
    }

    pub fn rotate(q: Quat, v: Vec3) Vec3 {
        const axis = vec4.toVec3(q);
        const uv = vec.cross(axis, v);
        const t = vec.cross(axis, uv);
        const r = vec.add(vec.mul(uv, q[3]), t);
        return vec.add(v, vec.mul(r, 2.0));
    }

    pub fn mul(p: Quat, q: Quat) Quat {
        // x = p.w * q.x + p.x * q.w + p.y * q.z - p.z * q.y;
        // y = p.w * q.y + p.y * q.w + p.z * q.x - p.x * q.z;
        // z = p.w * q.z + p.z * q.w + p.x * q.y - p.y * q.x;
        // w = p.w * q.w - p.x * q.x - p.y * q.y - p.z * q.z;

        const pvec: QVec = p;
        const qvec: QVec = q;

        const p0 = vec.vecSwizzle4(pvec, .w, .w, .w, .w);
        const q0 = vec.vecSwizzle4(qvec, .x, .y, .z, .w);

        const p1 = vec.vecSwizzle4(pvec, .x, .y, .z, .x) * Quat{ 1.0, 1.0, 1.0, -1.0 };
        const q1 = vec.vecSwizzle4(qvec, .w, .w, .w, .x);

        const p2 = vec.vecSwizzle4(pvec, .y, .z, .x, .y) * Quat{ 1.0, 1.0, 1.0, -1.0 };
        const q2 = vec.vecSwizzle4(qvec, .z, .x, .y, .y);

        const p3 = vec.vecSwizzle4(pvec, .z, .x, .y, .z);
        const q3 = vec.vecSwizzle4(qvec, .y, .z, .x, .z);

        const t = @mulAdd(QVec, p0, q0, p1 * q1);
        const v = @mulAdd(QVec, p2, q2, -(p3 * q3));

        return t + v;
    }

    pub fn toMat(q: Quat) Mat4 {
        const qv: QVec = q;
        const q_sq = qv + qv;

        // xx yy zz
        const q0 = qv * q_sq;
        // xz yz wz wx
        const q1 = vec.vecSwizzle4(qv, .x, .y, .w, .w) * vec.vecSwizzle4(q_sq, .z, .z, .z, .x);
        // xy -- -- wy
        const q2 = qv * vec.vecSwizzle4(q_sq, .y, .y, .y, .y);

        const zero: QVec = .{ 0.0, 0.0, 0.0, 0.0 };

        // yy xx xx 0
        const d0 = @shuffle(f32, q0, zero, [4]i32{ 1, 0, 0, ~@as(i32, 0) });
        // zz zz yy 0
        const d1 = @shuffle(f32, q0, zero, [4]i32{ 2, 2, 1, ~@as(i32, 0) });
        // (1 - (yy + zz)) (1 - (xx + zz)) (1 - (xx + yy)) 0
        const d2 = QVec{ 1.0, 1.0, 1.0, 0.0 } - (d0 + d1);

        // xy yz xz
        const p0 = @shuffle(f32, q1, q2, [4]i32{ ~@as(i32, 0), 1, 0, 0 });
        // wz wx wy
        const p1 = @shuffle(f32, q1, q2, [4]i32{ 2, 3, ~@as(i32, 3), ~@as(i32, 3) });
        // (xy + wz) (yz + wx) (xz + wy)
        const p2 = p0 + p1;

        // xz xy yz
        const n0 = @shuffle(f32, q1, q2, [4]i32{ 0, ~@as(i32, 0), 1, 1 });
        // wy wz wx
        const n1 = @shuffle(f32, q1, q2, [4]i32{ ~@as(i32, 3), 2, 3, 3 });
        // (xz - wy) (xy - wz) (yz - wx)
        const n2 = n0 - n1;

        // (xy + wz) (yz + wx) (xz - wy) (xy - wz)
        const a0 = @shuffle(f32, p2, n2, [4]i32{ 0, 1, ~@as(i32, 0), ~@as(i32, 1) });

        // (xz + wy) (yz - wx)
        const b0 = @shuffle(f32, p2, n2, [4]i32{ 2, ~@as(i32, 2), ~@as(i32, 2), ~@as(i32, 2) });

        var result: Mat4 = undefined;
        result[0] = @shuffle(f32, a0, d2, [4]i32{ ~@as(i32, 0), 0, 2, ~@as(i32, 3) });
        result[1] = @shuffle(f32, a0, d2, [4]i32{ 3, ~@as(i32, 1), 1, ~@as(i32, 3) });
        result[2] = @shuffle(f32, b0, d2, [4]i32{ 0, 1, ~@as(i32, 2), ~@as(i32, 3) });
        result[3] = .{ 0.0, 0.0, 0.0, 1.0 };

        return result;
    }

    pub fn fromMat(m: Mat3) Quat {
        const one: QVec = @splat(1.0);
        const two: QVec = @splat(2.0);
        const signs: QVec = .{ 1.0, -1.0, -1.0, -1.0 };
        const s0: QVec = .{ m[0][0], m[0][0], m[1][1], m[2][2] };
        const s1 = vec.vecSwizzle4(s0, .z, .z, .x, .x) * signs;
        const s2 = vec.vecSwizzle4(s0, .w, .w, .w, .z) * signs;
        const s3 = s0 + s1 + s2;
        const t = one + s3; // 4 * { w², x², y², z² }
        const s = two * @sqrt(t);

        const xy = m[0][1] + m[1][0];
        const xz = m[0][2] + m[2][0];
        const yz = m[1][2] + m[2][1];

        const wx = m[1][2] - m[2][1];
        const wy = m[2][0] - m[0][2];
        const wz = m[0][1] - m[1][0];

        const from_w: QVec = .{ wx, wy, wz, t[0] };
        const from_x: QVec = .{ t[1], xy, xz, wx };
        const from_y: QVec = .{ xy, t[2], yz, wy };
        const from_z: QVec = .{ xz, yz, t[3], wz };

        const Mask = @Vector(4, bool);
        const use_w: Mask = @splat(s3[0] > 0.0);
        const use_x: Mask = @splat(m[0][0] > m[1][1] and m[0][0] > m[2][2]);
        const use_y: Mask = @splat(m[1][1] > m[2][2]);

        // order is reversed:
        // use w or xyz
        // use x or yz
        // use y or z
        const numerator_yz = @select(f32, use_y, from_y, from_z);
        const numerator_xyz = @select(f32, use_x, from_x, numerator_yz);
        const numerator = @select(f32, use_w, from_w, numerator_xyz);

        const denominator_w: QVec = @splat(s[0]);
        const denominator_x: QVec = @splat(s[1]);
        const denominator_y: QVec = @splat(s[2]);
        const denominator_z: QVec = @splat(s[3]);

        const denominator_yz = @select(f32, use_y, denominator_y, denominator_z);
        const denominator_xyz = @select(f32, use_x, denominator_x, denominator_yz);
        const denominator = @select(f32, use_w, denominator_w, denominator_xyz);

        return numerator / denominator;
    }

    pub const RotationOrder = enum {
        xyz,
        xzy,
        yxz,
        yzx,
        zxy,
        zyx,

        fn signs(self: RotationOrder) Vec4 {
            return switch (self) {
                // x y z w
                .xyz => .{ 1.0, -1.0, 1.0, -1.0 },
                .xzy => .{ -1.0, -1.0, 1.0, 1.0 },
                .yxz => .{ 1.0, -1.0, -1.0, 1.0 },
                .yzx => .{ 1.0, 1.0, -1.0, -1.0 },
                .zxy => .{ -1.0, 1.0, 1.0, -1.0 },
                .zyx => .{ -1.0, 1.0, -1.0, 1.0 },
            };
        }
    };

    pub fn fromEulerWithOrder(angles: Vec3, comptime order: RotationOrder) Quat {
        const V = @Vector(3, f32);

        const ang: V = angles;
        const v = ang * @as(V, @splat(0.5));
        const s = @sin(v);
        const c = @cos(v);

        //     0    1    2    3    4    5
        // x = sr * cp * cy + cr * sp * sy
        // y = cr * sp * cy - sr * cp * sy
        // z = cr * cp * sy - sr * sp * cy
        // w = cr * cp * cy + sr * sp * sy

        const col0 = @shuffle(f32, c, s, [4]i32{ ~@as(i32, 0), 0, 0, 0 });
        const col1 = @shuffle(f32, c, s, [4]i32{ 1, ~@as(i32, 1), 1, 1 });
        const col2 = @shuffle(f32, c, s, [4]i32{ 2, 2, ~@as(i32, 2), 2 });
        const col3 = @shuffle(f32, s, c, [4]i32{ ~@as(i32, 0), 0, 0, 0 });
        const col4 = @shuffle(f32, s, c, [4]i32{ 1, ~@as(i32, 1), 1, 1 });
        const col5 = @shuffle(f32, s, c, [4]i32{ 2, 2, ~@as(i32, 2), 2 });

        const a = col0 * col1 * col2;
        const b = col3 * col4 * comptime order.signs();

        return @mulAdd(QVec, b, col5, a);
    }

    // ZYX rotation order
    pub fn fromEuler(angles: Vec3) Quat {
        return fromEulerWithOrder(angles, .zyx);
    }

    pub fn axisAngle(angle: f32, axis: Vec3) Quat {
        const half_angle = angle * 0.5;
        const s = @sin(half_angle);

        return .{
            axis[0] * s,
            axis[1] * s,
            axis[2] * s,
            @cos(half_angle),
        };
    }
};

test "quat.rotate" {
    const v: Vec3 = .{ 1.0, 0.0, 0.0 };
    try expectVecApproxEqAbs(v, quat.rotate(quat.identity, v));

    const half_angle: f32 = math.pi / 4.0;
    const q: Quat = .{ 0.0, 0.0, @sin(half_angle), @cos(half_angle) };
    try expectVecApproxEqAbs(Vec3{ 0.0, 1.0, 0.0 }, quat.rotate(q, v));
    try expectVecApproxEqAbs(v, quat.rotate(quat.conjugate(q), quat.rotate(q, v)));
}

test "quat.mul" {
    const q0: Quat = .{ 2.0, 3.0, 4.0, 1.0 };
    const q1: Quat = .{ 3.0, 2.0, 1.0, 4.0 };
    try expectVecApproxEqAbs(Quat{ 6.0, 24.0, 12.0, -12.0 }, quat.mul(q0, q1));
}

test "quat.toMat" {
    {
        const m = quat.toMat(.{ 0.0, 0.0, 0.0, 1.0 });
        try expectVecApproxEqAbs(m[0], .{ 1.0, 0.0, 0.0, 0.0 });
        try expectVecApproxEqAbs(m[1], .{ 0.0, 1.0, 0.0, 0.0 });
        try expectVecApproxEqAbs(m[2], .{ 0.0, 0.0, 1.0, 0.0 });
        try expectVecApproxEqAbs(m[3], .{ 0.0, 0.0, 0.0, 1.0 });
    }
    {
        const m = quat.toMat(.{ 0.0442962, 0.4427488, 0.1601198, 0.8811203 });
        try expectVecApproxEqAbs(m[0], .{ 0.5566704, 0.3213938, -0.7660444, 0.0 });
        try expectVecApproxEqAbs(m[1], .{ -0.2429454, 0.9447990, 0.2198463, 0.0 });
        try expectVecApproxEqAbs(m[2], .{ 0.7944152, 0.0637250, 0.6040228, 0.0 });
        try expectVecApproxEqAbs(m[3], .{ 0.0, 0.0, 0.0, 1.0 });
    }
}

test "quat.fromMat" {
    {
        const q = quat.fromMat(.{
            .{ 1, 0, 0 },
            .{ 0, 1, 0 },
            .{ 0, 0, 1 },
        });

        try testing.expectApproxEqAbs(0.0, q[0], 0.0001);
        try testing.expectApproxEqAbs(0.0, q[1], 0.0001);
        try testing.expectApproxEqAbs(0.0, q[2], 0.0001);
        try testing.expectApproxEqAbs(1.0, q[3], 0.0001);
    }

    {
        const q = quat.fromMat(.{
            .{ 0.5566704, 0.3213938, -0.7660444 },
            .{ -0.2429454, 0.9447990, 0.2198463 },
            .{ 0.7944152, 0.0637250, 0.6040228 },
        });
        try testing.expectApproxEqAbs(0.0442962, q[0], 0.0001);
        try testing.expectApproxEqAbs(0.4427488, q[1], 0.0001);
        try testing.expectApproxEqAbs(0.1601198, q[2], 0.0001);
        try testing.expectApproxEqAbs(0.8811203, q[3], 0.0001);
    }
}

test "quat.fromEuler" {
    {
        // zyx
        const q = quat.fromEuler(.{
            std.math.degreesToRadians(20),
            std.math.degreesToRadians(50),
            std.math.degreesToRadians(30),
        });
        try expectVecApproxEqAbs(Quat{ 0.04429623, 0.44274873, 0.16011977, 0.88112026 }, q);
    }
    {
        const q = quat.fromEulerWithOrder(.{
            std.math.degreesToRadians(20),
            std.math.degreesToRadians(50),
            std.math.degreesToRadians(30),
        }, .xyz);
        try expectVecApproxEqAbs(Quat{ 0.25973603, 0.36128354, 0.30189237, 0.84313244 }, q);
    }
    {
        const q = quat.fromEulerWithOrder(.{
            std.math.degreesToRadians(20),
            std.math.degreesToRadians(50),
            std.math.degreesToRadians(30),
        }, .xzy);
        try expectVecApproxEqAbs(Quat{ 0.04429623, 0.36128354, 0.30189237, 0.88112026 }, q);
    }
    {
        const q = quat.fromEulerWithOrder(.{
            std.math.degreesToRadians(20),
            std.math.degreesToRadians(50),
            std.math.degreesToRadians(30),
        }, .yxz);
        try expectVecApproxEqAbs(Quat{ 0.25973603, 0.36128354, 0.16011977, 0.88112026 }, q);
    }
    {
        const q = quat.fromEulerWithOrder(.{
            std.math.degreesToRadians(20),
            std.math.degreesToRadians(50),
            std.math.degreesToRadians(30),
        }, .yzx);
        try expectVecApproxEqAbs(Quat{ 0.25973603, 0.44274873, 0.16011977, 0.84313244 }, q);
    }
    {
        const q = quat.fromEulerWithOrder(.{
            std.math.degreesToRadians(20),
            std.math.degreesToRadians(50),
            std.math.degreesToRadians(30),
        }, .zxy);
        try expectVecApproxEqAbs(Quat{ 0.04429623, 0.44274873, 0.30189237, 0.84313244 }, q);
    }
}

fn expectVecEqual(expected: anytype, actual: anytype) !void {
    const Vec = @TypeOf(expected, actual);
    inline for (0..vec.size(Vec)) |i| {
        try testing.expectEqual(expected[i], actual[i]);
    }
}

fn expectVecApproxEqAbs(expected: anytype, actual: anytype) !void {
    const epsilon: f32 = 0.0001;

    const Vec = @TypeOf(expected, actual);
    inline for (0..vec.size(Vec)) |i| {
        try testing.expectApproxEqAbs(expected[i], actual[i], epsilon);
    }
}

fn expectMatApproxEqAbs(expected: anytype, actual: anytype) !void {
    const Mat = @TypeOf(expected, actual);
    inline for (0..mat.size(Mat)) |i| {
        try expectVecApproxEqAbs(expected[i], actual[i]);
    }
}
