const std = @import("std");
const hdrs = @import("headers.zig");

const NonOptional = @import("utils.zig").NonOptional;
const maybePackNull = @import("null.zig").maybePackNull;
const packHeaderAndInt = @import("utils.zig").packHeaderAndInt;
const takeInt = @import("utils.zig").takeInt;
const maybeUnpackNull = @import("null.zig").maybeUnpackNull;

inline fn assertFloatType(comptime T: type) type {
    switch (@typeInfo(T)) {
        .float => return T,
        .optional => |opt_info| {
            return assertFloatType(opt_info.child);
        },
        else => @compileError("Expected float, got " ++ @typeName(T)),
    }
}

pub fn getMaxFloatSize(comptime T: type) usize {
    const Type = assertFloatType(T);
    return 1 + @sizeOf(Type);
}

pub fn getFloatSize(comptime T: type, value: T) usize {
    const Type = assertFloatType(T);
    _ = value;
    return getMaxFloatSize(Type);
}

pub fn packFloat(writer: *std.Io.Writer, comptime T: type, value_or_maybe_null: T) !void {
    const Type = assertFloatType(T);
    const value: Type = try maybePackNull(writer, T, value_or_maybe_null) orelse return;

    const type_info = @typeInfo(Type);
    const TargetType = switch (type_info.float.bits) {
        0...32 => f32,
        33...64 => f64,
        else => @compileError("Unsupported float size"),
    };
    const header = switch (type_info.float.bits) {
        0...32 => hdrs.FLOAT32,
        33...64 => hdrs.FLOAT64,
        else => unreachable,
    };

    const IntType = @Int(.unsigned, @bitSizeOf(TargetType));
    const int_value = @as(IntType, @bitCast(@as(TargetType, @floatCast(value))));
    return packHeaderAndInt(writer, header, IntType, int_value);
}

pub fn readFloatValue(reader: *std.Io.Reader, comptime SourceFloat: type, comptime TargetFloat: type) !TargetFloat {
    const IntType = @Int(.unsigned, @bitSizeOf(SourceFloat));
    const int_value = try takeInt(reader, IntType);

    return @floatCast(@as(SourceFloat, @bitCast(int_value)));
}

pub fn unpackFloat(reader: *std.Io.Reader, comptime T: type) !T {
    const Type = assertFloatType(T);
    const header = try reader.takeByte();
    switch (header) {
        hdrs.FLOAT32 => return try readFloatValue(reader, f32, Type),
        hdrs.FLOAT64 => return try readFloatValue(reader, f64, Type),
        else => return try unpackFloatFromOther(reader, header, T),
    }
}

/// Encoders without a separate float type, such as JavaScript's, write whole
/// numbers as integers, so an integer decodes into a float too.
noinline fn unpackFloatFromOther(reader: *std.Io.Reader, header: u8, comptime T: type) !T {
    const Type = assertFloatType(T);
    return switch (header) {
        hdrs.POSITIVE_FIXINT_MIN...hdrs.POSITIVE_FIXINT_MAX => @floatFromInt(header),
        hdrs.NEGATIVE_FIXINT_MIN...hdrs.NEGATIVE_FIXINT_MAX => @floatFromInt(@as(i8, @bitCast(header))),
        hdrs.UINT8 => @as(Type, @floatFromInt(try takeInt(reader, u8))),
        hdrs.UINT16 => @as(Type, @floatFromInt(try takeInt(reader, u16))),
        hdrs.UINT32 => @as(Type, @floatFromInt(try takeInt(reader, u32))),
        hdrs.UINT64 => @as(Type, @floatFromInt(try takeInt(reader, u64))),
        hdrs.INT8 => @as(Type, @floatFromInt(try takeInt(reader, i8))),
        hdrs.INT16 => @as(Type, @floatFromInt(try takeInt(reader, i16))),
        hdrs.INT32 => @as(Type, @floatFromInt(try takeInt(reader, i32))),
        hdrs.INT64 => @as(Type, @floatFromInt(try takeInt(reader, i64))),
        else => maybeUnpackNull(header, T),
    };
}

const packed_null = [_]u8{0xc0};
const packed_float32_zero = [_]u8{ 0xca, 0x00, 0x00, 0x00, 0x00 };
const packed_float64_zero = [_]u8{ 0xcb, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 };
const packed_float32_pi = [_]u8{ 0xca, 0x40, 0x49, 0x0f, 0xdb };
const packed_float64_pi = [_]u8{ 0xcb, 0x40, 0x09, 0x21, 0xfb, 0x54, 0x44, 0x2d, 0x18 };
const packed_float32_nan = [_]u8{ 0xca, 0x7f, 0xc0, 0x00, 0x00 };
const packed_float64_nan = [_]u8{ 0xcb, 0x7f, 0xf8, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 };
const packed_float32_inf = [_]u8{ 0xca, 0x7f, 0x80, 0x00, 0x00 };
const packed_float64_inf = [_]u8{ 0xcb, 0x7f, 0xf0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 };

const float_types = [_]type{ f16, f32, f64 };

fn MinFloatType(comptime T1: type, comptime T2: type) type {
    const ti1 = @typeInfo(T1);
    const ti2 = @typeInfo(T2);
    return std.meta.Float(@min(ti1.float.bits, ti2.float.bits));
}

test "readFloat: null" {
    inline for (float_types) |T| {
        var reader = std.Io.Reader.fixed(&packed_null);
        try std.testing.expectEqual(null, try unpackFloat(&reader, ?T));
    }
}

test "readFloat: float32 (zero)" {
    inline for (float_types) |T| {
        var reader = std.Io.Reader.fixed(&packed_float32_zero);
        const value = try unpackFloat(&reader, T);
        try std.testing.expectApproxEqAbs(0.0, value, std.math.floatEpsAt(MinFloatType(T, f32), @floatCast(value)));
    }
}

test "readFloat: float64 (zero)" {
    inline for (float_types) |T| {
        var reader = std.Io.Reader.fixed(&packed_float64_zero);
        const value = try unpackFloat(&reader, T);
        try std.testing.expectApproxEqAbs(0.0, value, std.math.floatEpsAt(MinFloatType(T, f64), @floatCast(value)));
    }
}

test "readFloat: float32 (pi)" {
    inline for (float_types) |T| {
        var reader = std.Io.Reader.fixed(&packed_float32_pi);
        const value = try unpackFloat(&reader, T);
        try std.testing.expectApproxEqAbs(std.math.pi, value, std.math.floatEpsAt(MinFloatType(T, f32), @floatCast(value)));
    }
}

test "readFloat: float64 (pi)" {
    inline for (float_types) |T| {
        var reader = std.Io.Reader.fixed(&packed_float64_pi);
        const value = try unpackFloat(&reader, T);
        try std.testing.expectApproxEqAbs(std.math.pi, value, std.math.floatEpsAt(MinFloatType(T, f64), @floatCast(value)));
    }
}

test "readFloat: float32 (nan)" {
    inline for (float_types) |T| {
        var reader = std.Io.Reader.fixed(&packed_float32_nan);
        const value = try unpackFloat(&reader, T);
        try std.testing.expect(std.math.isNan(value));
    }
}

test "readFloat: float64 (nan)" {
    inline for (float_types) |T| {
        var reader = std.Io.Reader.fixed(&packed_float64_nan);
        const value = try unpackFloat(&reader, T);
        try std.testing.expect(std.math.isNan(value));
    }
}

test "readFloat: float32 (inf)" {
    inline for (float_types) |T| {
        var reader = std.Io.Reader.fixed(&packed_float32_inf);
        const value = try unpackFloat(&reader, T);
        try std.testing.expect(std.math.isInf(value));
    }
}

test "readFloat: float64 (inf)" {
    inline for (float_types) |T| {
        var reader = std.Io.Reader.fixed(&packed_float64_inf);
        const value = try unpackFloat(&reader, T);
        try std.testing.expect(std.math.isInf(value));
    }
}

test "readFloat: integers" {
    const cases = [_]struct { bytes: []const u8, value: f64 }{
        .{ .bytes = &.{0x05}, .value = 5 },
        .{ .bytes = &.{0xff}, .value = -1 },
        .{ .bytes = &.{ 0xcc, 0xc8 }, .value = 200 },
        .{ .bytes = &.{ 0xcd, 0x01, 0x00 }, .value = 256 },
        .{ .bytes = &.{ 0xce, 0x00, 0x01, 0x00, 0x00 }, .value = 65536 },
        .{ .bytes = &.{ 0xcf, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff }, .value = 18446744073709551616.0 },
        .{ .bytes = &.{ 0xd0, 0x80 }, .value = -128 },
        .{ .bytes = &.{ 0xd1, 0xff, 0x00 }, .value = -256 },
        .{ .bytes = &.{ 0xd2, 0xff, 0xff, 0x00, 0x00 }, .value = -65536 },
        .{ .bytes = &.{ 0xd3, 0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 }, .value = -9223372036854775808 },
    };
    for (cases) |case| {
        var reader = std.Io.Reader.fixed(case.bytes);
        try std.testing.expectEqual(case.value, try unpackFloat(&reader, f64));
        reader = std.Io.Reader.fixed(case.bytes);
        try std.testing.expectEqual(@as(f32, @floatCast(case.value)), (try unpackFloat(&reader, ?f32)).?);
    }

    // Too large for an f16, like a float64 would be.
    var reader = std.Io.Reader.fixed(&.{ 0xce, 0x00, 0x10, 0x00, 0x00 });
    try std.testing.expect(std.math.isInf(try unpackFloat(&reader, f16)));

    reader = std.Io.Reader.fixed(&.{ 0xa1, 'x' });
    try std.testing.expectError(error.UnexpectedToken, unpackFloat(&reader, f64));
}

test "writeFloat: float32 (pi)" {
    var buffer: [16]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packFloat(&writer, f32, std.math.pi);
    try std.testing.expectEqualSlices(u8, &packed_float32_pi, writer.buffered());
}

test "writeFloat: float64 (pi)" {
    var buffer: [16]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packFloat(&writer, f64, std.math.pi);
    try std.testing.expectEqualSlices(u8, &packed_float64_pi, writer.buffered());
}

test "writeFloat: float32 (zero)" {
    var buffer: [16]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packFloat(&writer, f32, 0.0);
    try std.testing.expectEqualSlices(u8, &packed_float32_zero, writer.buffered());
}

test "writeFloat: float64 (zero)" {
    var buffer: [16]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packFloat(&writer, f64, 0.0);
    try std.testing.expectEqualSlices(u8, &packed_float64_zero, writer.buffered());
}

test "writeFloat: float32 (nan)" {
    var buffer: [16]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packFloat(&writer, f32, std.math.nan(f32));
    try std.testing.expectEqualSlices(u8, &packed_float32_nan, writer.buffered());
}

test "writeFloat: float64 (nan)" {
    var buffer: [16]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packFloat(&writer, f64, std.math.nan(f64));
    try std.testing.expectEqualSlices(u8, &packed_float64_nan, writer.buffered());
}

test "writeFloat: float32 (inf)" {
    var buffer: [16]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packFloat(&writer, f32, std.math.inf(f32));
    try std.testing.expectEqualSlices(u8, &packed_float32_inf, writer.buffered());
}

test "writeFloat: float64 (inf)" {
    var buffer: [16]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packFloat(&writer, f64, std.math.inf(f64));
    try std.testing.expectEqualSlices(u8, &packed_float64_inf, writer.buffered());
}

test "writeFloat: null" {
    inline for (float_types) |T| {
        var buffer: [16]u8 = undefined;
        var writer = std.Io.Writer.fixed(&buffer);
        try packFloat(&writer, ?T, null);
        try std.testing.expectEqualSlices(u8, &packed_null, writer.buffered());
    }
}

test "getMaxFloatsize" {
    try std.testing.expectEqual(5, getMaxFloatSize(f32));
    try std.testing.expectEqual(9, getMaxFloatSize(f64));
}

test "getFloatSize" {
    try std.testing.expectEqual(5, getFloatSize(f32, 0.0));
    try std.testing.expectEqual(9, getFloatSize(f64, 0.0));
}
