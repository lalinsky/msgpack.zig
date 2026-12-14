const std = @import("std");
const hdrs = @import("headers.zig");
const utils = @import("utils.zig");
const Context = utils.Context;
const takeInt = utils.takeInt;
const writeAll = utils.writeAll;
const writeByte = utils.writeByte;
const packHeaderAndInt = utils.packHeaderAndInt;
const readBytesAlloc = utils.readBytesAlloc;
const isOptional = utils.isOptional;
const NonOptional = utils.NonOptional;

const maybePackNull = @import("null.zig").maybePackNull;
const maybeUnpackNull = @import("null.zig").maybeUnpackNull;

/// An extension value: an application-defined type and its raw data, neither
/// of which this library interprets. A timestamp is the extension of type -1.
pub const Ext = struct {
    type: i8,
    data: []const u8,

    pub fn msgpackWrite(self: Ext, packer: anytype) !void {
        return packer.writeExt(self);
    }

    pub fn msgpackRead(unpacker: anytype) !Ext {
        return unpacker.readExt();
    }
};

pub fn packExt(writer: *std.Io.Writer, comptime T: type, value_or_maybe_null: T) !void {
    const ext: Ext = try maybePackNull(writer, T, value_or_maybe_null) orelse return;
    const len = ext.data.len;
    const tag: u8 = @bitCast(ext.type);
    switch (len) {
        1 => try writeAll(writer, &.{ hdrs.FIXEXT1, tag }),
        2 => try writeAll(writer, &.{ hdrs.FIXEXT2, tag }),
        4 => try writeAll(writer, &.{ hdrs.FIXEXT4, tag }),
        8 => try writeAll(writer, &.{ hdrs.FIXEXT8, tag }),
        16 => try writeAll(writer, &.{ hdrs.FIXEXT16, tag }),
        else => {
            if (len <= std.math.maxInt(u8)) {
                try packHeaderAndInt(writer, hdrs.EXT8, u8, @intCast(len));
            } else if (len <= std.math.maxInt(u16)) {
                try packHeaderAndInt(writer, hdrs.EXT16, u16, @intCast(len));
            } else if (len <= std.math.maxInt(u32)) {
                try packHeaderAndInt(writer, hdrs.EXT32, u32, @intCast(len));
            } else {
                return error.ExtTooLong;
            }
            try writeByte(writer, tag);
        },
    }
    try writeAll(writer, ext.data);
}

pub fn unpackExt(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime T: type) !T {
    return unpackExtAt(reader, allocator, T, .{});
}

pub fn unpackExtAt(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime T: type, ctx: Context) !T {
    comptime std.debug.assert(NonOptional(T) == Ext);
    const header = try reader.takeByte();
    const len: usize = switch (header) {
        hdrs.FIXEXT1 => 1,
        hdrs.FIXEXT2 => 2,
        hdrs.FIXEXT4 => 4,
        hdrs.FIXEXT8 => 8,
        hdrs.FIXEXT16 => 16,
        hdrs.EXT8 => try takeInt(reader, u8),
        hdrs.EXT16 => try takeInt(reader, u16),
        hdrs.EXT32 => try takeInt(reader, u32),
        else => return maybeUnpackNull(header, T),
    };
    const tag: i8 = @bitCast(try reader.takeByte());
    return Ext{ .type = tag, .data = try readBytesAlloc(reader, allocator, len, ctx) };
}

test "ext: every length picks the smallest header and round-trips" {
    const lengths = [_]usize{ 0, 1, 2, 3, 4, 8, 16, 17, 255, 256, 65535, 65536 };
    const headers = [_]u8{ hdrs.EXT8, hdrs.FIXEXT1, hdrs.FIXEXT2, hdrs.EXT8, hdrs.FIXEXT4, hdrs.FIXEXT8, hdrs.FIXEXT16, hdrs.EXT8, hdrs.EXT8, hdrs.EXT16, hdrs.EXT16, hdrs.EXT32 };
    const data = try std.testing.allocator.alloc(u8, 65536);
    defer std.testing.allocator.free(data);
    for (data, 0..) |*b, i| b.* = @truncate(i);

    for (lengths, headers) |len, header| {
        var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
        defer aw.deinit();
        try packExt(&aw.writer, Ext, .{ .type = -1, .data = data[0..len] });
        try std.testing.expectEqual(header, aw.written()[0]);

        var reader = std.Io.Reader.fixed(aw.written());
        const back = try unpackExt(&reader, std.testing.allocator, Ext);
        defer std.testing.allocator.free(back.data);
        try std.testing.expectEqual(@as(i8, -1), back.type);
        try std.testing.expectEqualSlices(u8, data[0..len], back.data);
        try std.testing.expectEqual(0, reader.bufferedLen());
    }
}

test "ext: optional, and the wrong kind of value" {
    var reader = std.Io.Reader.fixed(&.{0xc0});
    try std.testing.expectEqual(@as(?Ext, null), try unpackExt(&reader, std.testing.allocator, ?Ext));

    reader = std.Io.Reader.fixed(&.{0xc0});
    try std.testing.expectError(error.UnexpectedToken, unpackExt(&reader, std.testing.allocator, Ext));
    reader = std.Io.Reader.fixed(&.{ 0xa1, 'x' });
    try std.testing.expectError(error.UnexpectedToken, unpackExt(&reader, std.testing.allocator, Ext));
}
