const std = @import("std");
const hdrs = @import("headers.zig");
const writeByte = @import("utils.zig").writeByte;

const NonOptional = @import("utils.zig").NonOptional;
const isOptional = @import("utils.zig").isOptional;

const maybePackNull = @import("null.zig").maybePackNull;
const maybeUnpackNull = @import("null.zig").maybeUnpackNull;

const packHeaderAndInt = @import("utils.zig").packHeaderAndInt;
const readSliceFast = @import("utils.zig").readSliceFast;
const unpackStringHeader = @import("string.zig").unpackStringHeader;
const unpackIntValue = @import("int.zig").unpackIntValue;

const packAny = @import("any.zig").packAny;
const unpackAny = @import("any.zig").unpackAny;
const unpackAnyAt = @import("any.zig").unpackAnyAt;
const nest = @import("utils.zig").nest;
const Context = @import("utils.zig").Context;

pub fn sizeOfPackedArrayHeader(len: usize) !usize {
    if (len <= hdrs.FIXARRAY_MAX - hdrs.FIXARRAY_MIN) {
        return 1;
    } else if (len <= std.math.maxInt(u16)) {
        return 1 + @sizeOf(u16);
    } else if (len <= std.math.maxInt(u32)) {
        return 1 + @sizeOf(u32);
    } else {
        return error.ArrayTooLong;
    }
}

pub fn packArrayHeader(writer: *std.Io.Writer, len: usize) !void {
    if (len <= hdrs.FIXARRAY_MAX - hdrs.FIXARRAY_MIN) {
        try writeByte(writer, hdrs.FIXARRAY_MIN + @as(u8, @intCast(len)));
    } else if (len <= std.math.maxInt(u16)) {
        try packHeaderAndInt(writer, hdrs.ARRAY16, u16, @intCast(len));
    } else if (len <= std.math.maxInt(u32)) {
        try packHeaderAndInt(writer, hdrs.ARRAY32, u32, @intCast(len));
    } else {
        return error.ArrayTooLong;
    }
}

pub fn unpackArrayHeader(reader: *std.Io.Reader, comptime T: type) !T {
    const header = try reader.takeByte();
    switch (header) {
        hdrs.FIXARRAY_MIN...hdrs.FIXARRAY_MAX => {
            return header - hdrs.FIXARRAY_MIN;
        },
        hdrs.ARRAY16 => {
            return try unpackIntValue(reader, u16, NonOptional(T));
        },
        hdrs.ARRAY32 => {
            return try unpackIntValue(reader, u32, NonOptional(T));
        },
        else => {
            return maybeUnpackNull(header, T);
        },
    }
}

pub fn packArray(writer: *std.Io.Writer, comptime T: type, value_or_maybe_null: T) !void {
    const value = try maybePackNull(writer, T, value_or_maybe_null) orelse return;
    try packArrayHeader(writer, value.len);

    for (value) |item| {
        try packAny(writer, item);
    }
}

pub fn unpackArray(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime T: type) !T {
    return unpackArrayAt(reader, allocator, T, .{});
}

pub fn unpackArrayAt(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime T: type, ctx: Context) !T {
    const len = if (isOptional(T))
        try unpackArrayHeader(reader, ?u32) orelse return null
    else
        try unpackArrayHeader(reader, u32);
    const inner = try nest(ctx);

    const Item = std.meta.Child(NonOptional(T));
    const size = std.math.mul(usize, len, @sizeOf(Item)) catch std.math.maxInt(usize);
    if (@sizeOf(Item) == 0 or size <= ctx.max_prealloc_size) {
        @branchHint(.likely);
        const data = try allocator.alloc(Item, len);
        errdefer allocator.free(data);

        for (0..len) |i| {
            data[i] = try unpackAnyAt(reader, allocator, Item, inner);
        }

        return data;
    }

    return try unpackArrayGrowing(reader, allocator, Item, len, inner);
}

/// Past `max_prealloc_size`, the length is not trusted: the slice grows as
/// items arrive. `inner` is the context of the items.
noinline fn unpackArrayGrowing(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime Item: type, len: usize, inner: Context) ![]Item {
    @branchHint(.cold);
    var list: std.ArrayList(Item) = try .initCapacity(allocator, inner.max_prealloc_size / @sizeOf(Item));
    errdefer list.deinit(allocator);
    while (list.items.len < len) {
        if (list.items.len == list.capacity) try list.ensureUnusedCapacity(allocator, 1);
        const dest = list.unusedCapacitySlice();
        const n = @min(dest.len, len - list.items.len);
        for (dest[0..n]) |*item| {
            item.* = try unpackAnyAt(reader, allocator, Item, inner);
            list.items.len += 1;
        }
    }
    return list.toOwnedSlice(allocator);
}

/// Unpacks a fixed-size array, the counterpart of how `packAny` writes one: an
/// array of exactly `N` items, or for `[N]u8` a string of exactly `N` bytes.
pub fn unpackFixedArray(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime T: type, ctx: Context) !T {
    const info = @typeInfo(NonOptional(T)).array;
    const unpackHeader = if (info.child == u8) unpackStringHeader else unpackArrayHeader;

    const len = if (isOptional(T))
        try unpackHeader(reader, ?u32) orelse return null
    else
        try unpackHeader(reader, u32);
    if (len != info.len) return if (info.child == u8) error.LengthMismatch else error.UnexpectedToken;

    var result: NonOptional(T) = undefined;
    if (info.child == u8) {
        try readSliceFast(reader, &result);
    } else {
        const inner = try nest(ctx);
        for (&result) |*item| {
            item.* = try unpackAnyAt(reader, allocator, info.child, inner);
        }
    }
    return result;
}

pub fn unpackArrayInto(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime Item: type, buffer: []Item) ![]Item {
    return unpackArrayIntoAt(reader, allocator, Item, buffer, .{});
}

pub fn unpackArrayIntoAt(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime Item: type, buffer: []Item, ctx: Context) ![]Item {
    const len = try unpackArrayHeader(reader, u32);
    const inner = try nest(ctx);

    if (buffer.len < len) {
        return error.NoSpaceLeft;
    }

    const data = buffer[0..len];

    for (0..len) |i| {
        data[i] = try unpackAnyAt(reader, allocator, Item, inner);
    }

    return data;
}

pub fn Array(comptime T: type) type {
    return struct {
        data: []T,

        pub fn msgpackWrite(self: @This(), packer: anytype) !void {
            try packer.writeArray(T, self.data);
        }

        pub fn msgpackRead(unpacker: anytype) !@This() {
            const data = try unpacker.readArray(T);
            return .{ .data = data };
        }
    };
}

const packed_null = [_]u8{0xc0};
const packed_abc = [_]u8{ 0x93, 0x61, 0x62, 0x63 };

test "packArray: abc" {
    var buffer: [16]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packArray(&writer, []const u8, "abc");
    try std.testing.expectEqualSlices(u8, &packed_abc, writer.buffered());
}

test "packArray: null" {
    var buffer: [16]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packArray(&writer, ?[]const u8, null);
    try std.testing.expectEqualSlices(u8, &packed_null, writer.buffered());
}

test "unpackFixedArray: round trip" {
    var buffer: [32]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packAny(&writer, [2]f64{ 1.5, -2.25 });

    var reader = std.Io.Reader.fixed(writer.buffered());
    try std.testing.expectEqual([2]f64{ 1.5, -2.25 }, try unpackFixedArray(&reader, std.testing.allocator, [2]f64, .{}));
}

test "unpackFixedArray: [N]u8 is a string, like packAny writes it" {
    var buffer: [16]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packAny(&writer, [3]u8{ 'a', 'b', 'c' });

    var reader = std.Io.Reader.fixed(writer.buffered());
    try std.testing.expectEqual([3]u8{ 'a', 'b', 'c' }, try unpackFixedArray(&reader, std.testing.allocator, [3]u8, .{}));
}

test "unpackFixedArray: null" {
    var reader = std.Io.Reader.fixed(&packed_null);
    try std.testing.expectEqual(null, try unpackFixedArray(&reader, std.testing.allocator, ?[3]u32, .{}));
}

test "unpackFixedArray: wrong length" {
    const packed_two = [_]u8{ 0x92, 0x01, 0x02 };
    var reader = std.Io.Reader.fixed(&packed_two);
    try std.testing.expectError(error.UnexpectedToken, unpackFixedArray(&reader, std.testing.allocator, [3]u32, .{}));
}

test "unpackFixedArray: string of the wrong length" {
    var reader = std.Io.Reader.fixed("\xa2ab");
    try std.testing.expectError(error.LengthMismatch, unpackFixedArray(&reader, std.testing.allocator, [3]u8, .{}));
}

test "sizeOfPackedArrayHeader: array16 boundary" {
    try std.testing.expectEqual(3, sizeOfPackedArrayHeader(16));
}

test "Array wrapper round trip" {
    const packed_u32_array = [_]u8{ 0x93, 0x01, 0x02, 0x03 };
    var items = [_]u32{ 1, 2, 3 };

    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try packAny(&aw.writer, Array(u32){ .data = &items });
    try std.testing.expectEqualSlices(u8, &packed_u32_array, aw.written());

    var reader = std.Io.Reader.fixed(aw.written());
    const decoded = try unpackAny(&reader, std.testing.allocator, Array(u32));
    defer std.testing.allocator.free(decoded.data);
    try std.testing.expectEqualSlices(u32, &items, decoded.data);
}
