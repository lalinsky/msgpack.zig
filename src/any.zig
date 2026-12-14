const std = @import("std");
const Context = @import("utils.zig").Context;

const NonOptional = @import("utils.zig").NonOptional;

const packNull = @import("null.zig").packNull;
const unpackNull = @import("null.zig").unpackNull;

const packBool = @import("bool.zig").packBool;
const unpackBool = @import("bool.zig").unpackBool;

const packInt = @import("int.zig").packInt;
const unpackInt = @import("int.zig").unpackInt;

const packFloat = @import("float.zig").packFloat;
const unpackFloat = @import("float.zig").unpackFloat;

const packString = @import("string.zig").packString;
const unpackStringValueAt = @import("string.zig").unpackStringValueAt;
const String = @import("string.zig").String;
const Binary = @import("binary.zig").Binary;

const packArray = @import("array.zig").packArray;
const unpackArrayAt = @import("array.zig").unpackArrayAt;
const unpackFixedArray = @import("array.zig").unpackFixedArray;

const unpackNullIfPresent = @import("null.zig").unpackNullIfPresent;
const DecodeError = @import("msgpack.zig").DecodeError;
const PackError = @import("msgpack.zig").PackError;
const isOptional = @import("utils.zig").isOptional;

const packStruct = @import("struct.zig").packStruct;
const unpackStructAt = @import("struct.zig").unpackStructAt;

const packUnion = @import("union.zig").packUnion;
const unpackUnionAt = @import("union.zig").unpackUnionAt;

const packer = @import("msgpack.zig").packer;
const Unpacker = @import("msgpack.zig").Unpacker;
const nest = @import("utils.zig").nest;

const packEnum = @import("enum.zig").packEnum;
const unpackEnum = @import("enum.zig").unpackEnum;

inline fn isString(comptime T: type) bool {
    switch (@typeInfo(T)) {
        .pointer => |ptr_info| {
            if (ptr_info.size == .slice) {
                if (ptr_info.child == u8) {
                    return true;
                }
            }
        },
        .optional => |opt_info| {
            return isString(opt_info.child);
        },
        else => {},
    }
    return false;
}

pub fn packAny(writer: *std.Io.Writer, value: anytype) !void {
    const T = @TypeOf(value);
    // A type that writes itself takes over before anything else looks at
    // it, whatever kind of type it is.
    if (comptime std.meta.hasFn(NonOptional(T), "msgpackWrite")) {
        if (comptime isOptional(T)) {
            const payload = value orelse return packNull(writer);
            return payload.msgpackWrite(packer(writer));
        }
        return value.msgpackWrite(packer(writer));
    }
    switch (@typeInfo(T)) {
        .void => return packNull(writer),
        .bool => return packBool(writer, value),
        .int => return packInt(writer, T, value),
        .float => return packFloat(writer, T, value),
        .comptime_int => return packInt(writer, i64, @intCast(value)),
        .comptime_float => return packFloat(writer, f64, @floatCast(value)),
        .array => |arr_info| {
            switch (arr_info.child) {
                u8 => {
                    return packString(writer, &value);
                },
                else => {
                    return packArray(writer, []const arr_info.child, &value);
                },
            }
        },
        .pointer => |ptr_info| {
            if (ptr_info.size == .slice) {
                switch (ptr_info.child) {
                    u8 => {
                        return packString(writer, value);
                    },
                    else => {
                        return packArray(writer, T, value);
                    },
                }
            } else if (ptr_info.size == .one) {
                if (comptime isContainer(ptr_info.child)) return packPointee(writer, value);
                return packAny(writer, value.*);
            }
        },
        .@"struct" => return packStruct(writer, T, value),
        .@"union" => return packUnion(writer, T, value),
        .@"enum" => return packEnum(writer, T, value),
        .optional => {
            if (value) |val| {
                return packAny(writer, val);
            } else {
                return packNull(writer);
            }
        },
        else => {},
    }
    @compileError("Unsupported type '" ++ @typeName(T) ++ "'");
}

/// Every `unpack*` below accepts an optional type and decodes a nil header to
/// null as one more case of the header switch it already performs. So dispatch
/// on the shape underneath the optional and pass `T` through untouched, rather
/// than testing for nil here and stripping it — that would read the header
/// twice and leave each leaf's own nil handling unused.
pub fn unpackAny(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime T: type) !T {
    return unpackAnyAt(reader, allocator, T, .{});
}

/// `unpackAny` for a value inside `depth` enclosing containers.
pub fn unpackAnyAt(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime T: type, ctx: Context) !T {
    if (comptime std.meta.hasFn(NonOptional(T), "msgpackRead")) return unpackCustomAt(reader, allocator, T, ctx);
    switch (@typeInfo(NonOptional(T))) {
        .void => return unpackNull(reader),
        .bool => return unpackBool(reader, T),
        .int => return unpackInt(reader, T),
        .float => return unpackFloat(reader, T),
        .@"struct" => return unpackStructAt(reader, allocator, T, ctx),
        .@"union" => return unpackUnionAt(reader, allocator, T, ctx),
        .@"enum" => return unpackEnum(reader, T),
        .array => return unpackFixedArray(reader, allocator, T, ctx),
        .pointer => |ptr_info| {
            if (ptr_info.size == .slice) {
                if (isString(T)) {
                    return unpackStringValueAt(reader, allocator, T, ctx);
                } else {
                    return unpackArrayAt(reader, allocator, T, ctx);
                }
            } else if (ptr_info.size == .one) {
                if (comptime isContainer(ptr_info.child)) return unpackPointerToContainer(reader, allocator, T, ctx);
                return unpackPointer(reader, allocator, T, ctx);
            }
        },
        else => {},
    }
    @compileError("Unsupported type '" ++ @typeName(T) ++ "'");
}

/// Hands the value to `T.msgpackRead`. A custom reader decides its own
/// encoding, so it cannot be asked to recognise a nil: for an optional `T`
/// the nil is taken care of here, before handing over. The custom reader
/// counts as one level of nesting, so a type that reads itself recursively
/// still stops at `max_depth`.
pub fn unpackCustomAt(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime T: type, ctx: Context) !T {
    if (isOptional(T) and try unpackNullIfPresent(reader)) return null;
    const inner = try nest(ctx);
    const u: Unpacker = .{
        .reader = reader,
        .allocator = allocator,
        .depth = inner.depth,
        .max_prealloc_size = inner.max_prealloc_size,
    };
    return try NonOptional(T).msgpackRead(u);
}

/// A struct or union reached through a pointer may be recursive, holding a
/// pointer to its own type. Its inferred error set would then depend on itself,
/// which Zig rejects as a dependency loop, so the recursion through such a
/// pointer goes through a function with an explicit error set: `UnpackError`
/// for unpacking, and `anyerror` for packing, since a `msgpackWrite` may
/// return errors of its own.
fn isContainer(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .@"struct", .@"union" => true,
        else => false,
    };
}

fn packPointee(writer: *std.Io.Writer, value: anytype) anyerror!void {
    return packAny(writer, value.*);
}

const UnpackError = @import("msgpack.zig").UnpackError;

fn unpackPointerToContainer(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime T: type, ctx: Context) UnpackError!T {
    return unpackPointer(reader, allocator, T, ctx);
}

/// Allocates the pointee and unpacks into it. This is what recursive types
/// need, such as a node that holds an optional pointer to another node.
fn unpackPointer(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime T: type, ctx: Context) !T {
    if (isOptional(T) and try unpackNullIfPresent(reader)) return null;

    const Child = @typeInfo(NonOptional(T)).pointer.child;
    const ptr = try allocator.create(Child);
    errdefer allocator.destroy(ptr);
    ptr.* = try unpackAnyAt(reader, allocator, Child, ctx);
    return ptr;
}

test "packAny/unpackAny: bool" {
    var buffer: [16]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packAny(&writer, true);

    var reader = std.Io.Reader.fixed(writer.buffered());
    try std.testing.expectEqual(true, try unpackAny(&reader, std.testing.allocator, bool));
}

test "packAny/unpackAny: optional bool" {
    const values = [_]?bool{ true, null };
    for (values) |value| {
        var buffer: [16]u8 = undefined;
        var writer = std.Io.Writer.fixed(&buffer);
        try packAny(&writer, value);

        var reader = std.Io.Reader.fixed(writer.buffered());
        try std.testing.expectEqual(value, try unpackAny(&reader, std.testing.allocator, ?bool));
    }
}

test "packAny/unpackAny: int" {
    var buffer: [16]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packAny(&writer, -42);

    var reader = std.Io.Reader.fixed(writer.buffered());
    try std.testing.expectEqual(-42, try unpackAny(&reader, std.testing.allocator, i32));
}

test "packAny/unpackAny: optional int" {
    const values = [_]?i32{ -42, null };
    for (values) |value| {
        var buffer: [16]u8 = undefined;
        var writer = std.Io.Writer.fixed(&buffer);
        try packAny(&writer, value);

        var reader = std.Io.Reader.fixed(writer.buffered());
        try std.testing.expectEqual(value, try unpackAny(&reader, std.testing.allocator, ?i32));
    }
}

test "packAny/unpackAny: float" {
    var buffer: [16]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packAny(&writer, 3.14);

    var reader = std.Io.Reader.fixed(writer.buffered());
    try std.testing.expectEqual(3.14, try unpackAny(&reader, std.testing.allocator, f32));
}

test "packAny/unpackAny: optional float" {
    const values = [_]?f32{ 3.14, null };
    for (values) |value| {
        var buffer: [16]u8 = undefined;
        var writer = std.Io.Writer.fixed(&buffer);
        try packAny(&writer, value);

        var reader = std.Io.Reader.fixed(writer.buffered());
        try std.testing.expectEqual(value, try unpackAny(&reader, std.testing.allocator, ?f32));
    }
}

test "packAny/unpackAny: string" {
    var buffer: [32]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packAny(&writer, "hello");

    var reader = std.Io.Reader.fixed(writer.buffered());
    const result = try unpackAny(&reader, std.testing.allocator, []const u8);
    defer std.testing.allocator.free(result);
    try std.testing.expectEqualStrings("hello", result);
}

test "packAny/unpackAny: optional string" {
    const values = [_]?[]const u8{ "hello", null };
    for (values) |value| {
        var buffer: [32]u8 = undefined;
        var writer = std.Io.Writer.fixed(&buffer);
        try packAny(&writer, value);

        var reader = std.Io.Reader.fixed(writer.buffered());
        const result = try unpackAny(&reader, std.testing.allocator, ?[]const u8);
        defer if (result) |str| std.testing.allocator.free(str);
        if (value) |str| {
            try std.testing.expectEqualStrings(str, result.?);
        } else {
            try std.testing.expectEqual(value, result);
        }
    }
}

test "packAny/unpackAny: array" {
    var buffer: [64]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    const array = [_]i32{ 1, 2, 3, 4, 5 };
    try packAny(&writer, &array);

    var reader = std.Io.Reader.fixed(writer.buffered());
    const result = try unpackAny(&reader, std.testing.allocator, []const i32);
    defer std.testing.allocator.free(result);
    try std.testing.expectEqualSlices(i32, &array, result);
}

test "packAny/unpackAny: optional array" {
    const array = [_]i32{ 1, 2, 3, 4, 5 };
    const values = [_]?[]const i32{ &array, null };
    for (values) |value| {
        var buffer: [64]u8 = undefined;
        var writer = std.Io.Writer.fixed(&buffer);
        try packAny(&writer, value);

        var reader = std.Io.Reader.fixed(writer.buffered());
        const result = try unpackAny(&reader, std.testing.allocator, ?[]const i32);
        defer if (result) |arr| std.testing.allocator.free(arr);
        if (value) |arr| {
            try std.testing.expectEqualSlices(i32, arr, result.?);
        } else {
            try std.testing.expectEqual(value, result);
        }
    }
}

test "packAny/unpackAny: struct" {
    const Point = struct {
        x: i32,
        y: i32,
    };
    var buffer: [64]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    const point = Point{ .x = 10, .y = 20 };
    try packAny(&writer, point);

    var reader = std.Io.Reader.fixed(writer.buffered());
    const result = try unpackAny(&reader, std.testing.allocator, Point);
    try std.testing.expectEqualDeep(point, result);
}

test "packAny/unpackAny: optional struct" {
    const Point = struct {
        x: i32,
        y: i32,
    };
    const point = Point{ .x = 10, .y = 20 };
    const values = [_]?Point{ point, null };
    for (values) |value| {
        var buffer: [64]u8 = undefined;
        var writer = std.Io.Writer.fixed(&buffer);
        try packAny(&writer, value);

        var reader = std.Io.Reader.fixed(writer.buffered());
        const result = try unpackAny(&reader, std.testing.allocator, ?Point);
        try std.testing.expectEqualDeep(value, result);
    }
}

test "packAny/unpackAny: union" {
    const Value = union(enum) {
        int: i32,
        float: f32,
    };

    const values = [_]Value{
        Value{ .int = 42 },
        Value{ .float = 3.14 },
    };

    for (values) |value| {
        var buffer: [64]u8 = undefined;
        var writer = std.Io.Writer.fixed(&buffer);
        try packAny(&writer, value);

        var reader = std.Io.Reader.fixed(writer.buffered());
        const result = try unpackAny(&reader, std.testing.allocator, Value);
        try std.testing.expectEqualDeep(value, result);
    }
}

test "packAny/unpackAny: optional union" {
    const Value = union(enum) {
        int: i32,
        float: f32,
    };

    const values = [_]?Value{
        Value{ .int = 42 },
        Value{ .float = 3.14 },
        null,
    };

    for (values) |value| {
        var buffer: [64]u8 = undefined;
        var writer = std.Io.Writer.fixed(&buffer);
        try packAny(&writer, value);

        var reader = std.Io.Reader.fixed(writer.buffered());
        const result = try unpackAny(&reader, std.testing.allocator, ?Value);
        try std.testing.expectEqualDeep(value, result);
    }
}

test "packAny/unpackAny: fixed array" {
    var buffer: [16]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packAny(&writer, [2]u16{ 300, 7 });

    var reader = std.Io.Reader.fixed(writer.buffered());
    try std.testing.expectEqual([2]u16{ 300, 7 }, try unpackAny(&reader, std.testing.allocator, [2]u16));
}

test "packAny/unpackAny: pointer" {
    var buffer: [16]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    const value: u32 = 1234;
    try packAny(&writer, &value);

    var reader = std.Io.Reader.fixed(writer.buffered());
    const ptr = try unpackAny(&reader, std.testing.allocator, *const u32);
    defer std.testing.allocator.destroy(ptr);
    try std.testing.expectEqual(1234, ptr.*);
}

test "packAny/unpackAny: recursive struct through an optional pointer" {
    const Node = struct {
        value: u32,
        next: ?*@This() = null,
    };
    var buffer: [32]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    var tail: Node = .{ .value = 2 };
    try packAny(&writer, Node{ .value = 1, .next = &tail });

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var reader = std.Io.Reader.fixed(writer.buffered());
    const head = try unpackAny(&reader, arena.allocator(), Node);
    try std.testing.expectEqual(1, head.value);
    try std.testing.expectEqual(2, head.next.?.value);
    try std.testing.expectEqual(null, head.next.?.next);

    // Cut short inside the pointee: still the reader's own error here.
    reader = std.Io.Reader.fixed(writer.buffered()[0 .. writer.buffered().len - 1]);
    try std.testing.expectError(error.EndOfStream, unpackAny(&reader, arena.allocator(), Node));
}

test "packAny/unpackAny: String struct" {
    var buffer: [64]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    const str = String{ .data = "hello" };
    try packAny(&writer, str);

    var reader = std.Io.Reader.fixed(writer.buffered());
    const result = try unpackAny(&reader, std.testing.allocator, String);
    defer std.testing.allocator.free(result.data);
    try std.testing.expectEqualStrings("hello", result.data);
}

test "packAny/unpackAny: Binary struct" {
    var buffer: [64]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    const binary = Binary{ .data = "\x01\x02\x03\x04" };
    try packAny(&writer, binary);

    var reader = std.Io.Reader.fixed(writer.buffered());
    const result = try unpackAny(&reader, std.testing.allocator, Binary);
    defer std.testing.allocator.free(result.data);
    try std.testing.expectEqualSlices(u8, "\x01\x02\x03\x04", result.data);
}

test "unpackAny: optional dispatches to the leaf without disturbing the stream" {
    // The optional is handed to the leaf unpacker intact, so a present value
    // must consume exactly its own bytes and leave the next value readable.
    const buffer = [_]u8{ 0x2a, 0xc3 }; // 42, then true
    var reader = std.Io.Reader.fixed(&buffer);
    try std.testing.expectEqual(@as(?u8, 42), try unpackAny(&reader, std.testing.allocator, ?u8));
    try std.testing.expectEqual(true, try unpackAny(&reader, std.testing.allocator, bool));
}

test "unpackAny: optional string reads nil as null" {
    const packed_nil = [_]u8{0xc0};
    var reader = std.Io.Reader.fixed(&packed_nil);
    const value = try unpackAny(&reader, std.testing.allocator, ?[]const u8);
    try std.testing.expectEqual(@as(?[]const u8, null), value);
}

test "unpackAny: optional string reads a value" {
    const packed_abc = [_]u8{ 0xa3, 'a', 'b', 'c' };
    var reader = std.Io.Reader.fixed(&packed_abc);
    const value = try unpackAny(&reader, std.testing.allocator, ?[]const u8);
    defer if (value) |v| std.testing.allocator.free(v);
    try std.testing.expectEqualStrings("abc", value.?);
}

test "unpackAny: a non-optional receiving nil still errors" {
    const packed_nil = [_]u8{0xc0};
    inline for (.{ u32, bool, f64 }) |T| {
        var reader = std.Io.Reader.fixed(&packed_nil);
        try std.testing.expectError(error.UnexpectedToken, unpackAny(&reader, std.testing.allocator, T));
    }
}
