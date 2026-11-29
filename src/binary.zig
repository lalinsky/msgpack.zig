const std = @import("std");
const Context = @import("utils.zig").Context;
const readBytesAlloc = @import("utils.zig").readBytesAlloc;
const hdrs = @import("headers.zig");

const isOptional = @import("utils.zig").isOptional;
const NonOptional = @import("utils.zig").NonOptional;

const maybePackNull = @import("null.zig").maybePackNull;
const maybeUnpackNull = @import("null.zig").maybeUnpackNull;

const packHeaderAndInt = @import("utils.zig").packHeaderAndInt;
const writeAll = @import("utils.zig").writeAll;
const unpackIntValue = @import("int.zig").unpackIntValue;
const readSliceFast = @import("utils.zig").readSliceFast;
const unpackShortIntValue = @import("int.zig").unpackShortIntValue;

pub fn sizeOfPackedBinaryHeader(len: usize) !usize {
    if (len <= std.math.maxInt(u8)) {
        return 1 + @sizeOf(u8);
    } else if (len <= std.math.maxInt(u16)) {
        return 1 + @sizeOf(u16);
    } else if (len <= std.math.maxInt(u32)) {
        return 1 + @sizeOf(u32);
    } else {
        return error.BinaryTooLong;
    }
}

pub fn packBinaryHeader(writer: *std.Io.Writer, len: usize) !void {
    if (len <= std.math.maxInt(u8)) {
        try packHeaderAndInt(writer, hdrs.BIN8, u8, @intCast(len));
    } else if (len <= std.math.maxInt(u16)) {
        try packHeaderAndInt(writer, hdrs.BIN16, u16, @intCast(len));
    } else if (len <= std.math.maxInt(u32)) {
        try packHeaderAndInt(writer, hdrs.BIN32, u32, @intCast(len));
    } else {
        return error.BinaryTooLong;
    }
}

pub fn unpackBinaryHeader(reader: *std.Io.Reader, comptime MaybeOptionalType: type) !MaybeOptionalType {
    const Type = NonOptional(MaybeOptionalType);
    const header = try reader.takeByte();
    switch (header) {
        hdrs.BIN8 => return try unpackIntValue(reader, u8, Type),
        hdrs.BIN16 => return try unpackIntValue(reader, u16, Type),
        hdrs.BIN32 => return try unpackIntValue(reader, u32, Type),
        hdrs.FIXSTR_MIN...hdrs.FIXSTR_MAX => return try unpackShortIntValue(header, hdrs.FIXSTR_MIN, hdrs.FIXSTR_MAX, Type),
        hdrs.STR8 => return try unpackIntValue(reader, u8, Type),
        hdrs.STR16 => return try unpackIntValue(reader, u16, Type),
        hdrs.STR32 => return try unpackIntValue(reader, u32, Type),
        else => return maybeUnpackNull(header, MaybeOptionalType),
    }
}

pub fn packBinary(writer: *std.Io.Writer, comptime T: type, value_or_maybe_null: T) !void {
    const value = try maybePackNull(writer, T, value_or_maybe_null) orelse return;
    try packBinaryHeader(writer, value.len);
    try writeAll(writer, value);
}

pub fn unpackBinary(reader: *std.Io.Reader, allocator: std.mem.Allocator) ![]u8 {
    return unpackBinaryAt(reader, allocator, .{});
}

pub fn unpackBinaryAt(reader: *std.Io.Reader, allocator: std.mem.Allocator, ctx: Context) ![]u8 {
    const len = try unpackBinaryHeader(reader, u32);
    return try readBytesAlloc(reader, allocator, len, ctx);
}

pub fn unpackBinaryInto(reader: *std.Io.Reader, buf: []u8) ![]u8 {
    const len = try unpackBinaryHeader(reader, u32);

    if (len > buf.len) {
        return error.NoSpaceLeft;
    }

    const data = buf[0..len];
    try readSliceFast(reader, data);
    return data;
}

pub const Binary = struct {
    data: []const u8,

    pub fn msgpackWrite(self: Binary, packer: anytype) !void {
        try packer.writeBinary(self.data);
    }

    pub fn msgpackRead(unpacker: anytype) !Binary {
        const data = try unpacker.readBinary();
        return Binary{ .data = data };
    }
};

const packed_null = [_]u8{0xc0};
const packed_abc = [_]u8{ 0xa3, 0x61, 0x62, 0x63 };
const packed_bin_abc = [_]u8{ 0xc4, 0x03, 0x61, 0x62, 0x63 };

test "packBinary: abc" {
    var buffer: [16]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packBinary(&writer, []const u8, "abc");
    try std.testing.expectEqualSlices(u8, &packed_bin_abc, writer.buffered());
}

test "unpackBinary: abc from string header" {
    var reader = std.Io.Reader.fixed(&packed_abc);
    const data = try unpackBinary(&reader, std.testing.allocator);
    defer std.testing.allocator.free(data);
    try std.testing.expectEqualSlices(u8, "abc", data);
}

test "unpackBinary: abc bin8" {
    var reader = std.Io.Reader.fixed(&packed_bin_abc);
    const data = try unpackBinary(&reader, std.testing.allocator);
    defer std.testing.allocator.free(data);
    try std.testing.expectEqualSlices(u8, "abc", data);
}

test "packBinary: null" {
    var buffer: [16]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packBinary(&writer, ?[]const u8, null);
    try std.testing.expectEqualSlices(u8, &packed_null, writer.buffered());
}
