const std = @import("std");
const hdrs = @import("headers.zig");
const writeByte = @import("utils.zig").writeByte;

const NonOptional = @import("utils.zig").NonOptional;
const Optional = @import("utils.zig").Optional;
const isOptional = @import("utils.zig").isOptional;

const maybePackNull = @import("null.zig").maybePackNull;
const maybeUnpackNull = @import("null.zig").maybeUnpackNull;

const packHeaderAndInt = @import("utils.zig").packHeaderAndInt;
const unpackIntValue = @import("int.zig").unpackIntValue;

const packAny = @import("any.zig").packAny;
const unpackAnyAt = @import("any.zig").unpackAnyAt;
const nest = @import("utils.zig").nest;
const Context = @import("utils.zig").Context;
const mapAllocSize = @import("utils.zig").mapAllocSize;

pub fn sizeOfPackedMapHeader(len: usize) !usize {
    if (len <= hdrs.FIXMAP_MAX - hdrs.FIXMAP_MIN) {
        return 1;
    } else if (len <= std.math.maxInt(u16)) {
        return 1 + @sizeOf(u16);
    } else if (len <= std.math.maxInt(u32)) {
        return 1 + @sizeOf(u32);
    } else {
        return error.MapTooLong;
    }
}

pub fn packMapHeader(writer: *std.Io.Writer, len: usize) !void {
    if (len <= hdrs.FIXMAP_MAX - hdrs.FIXMAP_MIN) {
        try writeByte(writer, hdrs.FIXMAP_MIN + @as(u8, @intCast(len)));
    } else if (len <= std.math.maxInt(u16)) {
        try packHeaderAndInt(writer, hdrs.MAP16, u16, @intCast(len));
    } else if (len <= std.math.maxInt(u32)) {
        try packHeaderAndInt(writer, hdrs.MAP32, u32, @intCast(len));
    } else {
        return error.MapTooLong;
    }
}

pub fn unpackMapHeader(reader: *std.Io.Reader, comptime T: type) !T {
    const header = try reader.takeByte();
    switch (header) {
        hdrs.FIXMAP_MIN...hdrs.FIXMAP_MAX => {
            return @intCast(header - hdrs.FIXMAP_MIN);
        },
        hdrs.MAP16 => {
            return try unpackIntValue(reader, u16, NonOptional(T));
        },
        hdrs.MAP32 => {
            return try unpackIntValue(reader, u32, NonOptional(T));
        },
        else => {
            return maybeUnpackNull(header, T);
        },
    }
}

pub fn packMap(writer: *std.Io.Writer, value_or_maybe_null: anytype) !void {
    const value = try maybePackNull(writer, @TypeOf(value_or_maybe_null), value_or_maybe_null) orelse return;

    try packMapHeader(writer, value.count());

    var iter = value.iterator();
    while (iter.next()) |entry| {
        try packAny(writer, entry.key_ptr.*);
        try packAny(writer, entry.value_ptr.*);
    }
}

pub fn unpackMap(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime T: type) !T {
    return unpackMapAt(reader, allocator, T, .{});
}

pub fn unpackMapAt(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime T: type, ctx: Context) !T {
    const is_managed = @hasField(T, "unmanaged");

    var map: T = if (is_managed) T.init(allocator) else .{};
    errdefer if (is_managed) map.deinit() else map.deinit(allocator);

    try unpackMapIntoAt(reader, allocator, &map, ctx);

    return map;
}

pub fn unpackMapInto(reader: *std.Io.Reader, allocator: std.mem.Allocator, map: anytype) !void {
    return unpackMapIntoAt(reader, allocator, map, .{});
}

pub fn unpackMapIntoAt(reader: *std.Io.Reader, allocator: std.mem.Allocator, map: anytype, ctx: Context) !void {
    const T = std.meta.Child(@TypeOf(map));
    const len = try unpackMapHeader(reader, T.Size);
    const inner = try nest(ctx);
    // Past the limit, the length is not trusted: the map grows as entries
    // arrive.
    if (mapAllocSize(T, len) <= ctx.max_prealloc_size) {
        if (@hasField(T, "unmanaged")) {
            try map.ensureTotalCapacity(len);
        } else {
            try map.ensureTotalCapacity(allocator, len);
        }
    }

    for (0..len) |_| {
        var kv: T.KV = undefined;
        kv.key = try unpackAnyAt(reader, allocator, @TypeOf(kv.key), inner);
        kv.value = try unpackAnyAt(reader, allocator, @TypeOf(kv.value), inner);
        if (@hasField(T, "unmanaged")) {
            try map.put(kv.key, kv.value);
        } else {
            try map.put(allocator, kv.key, kv.value);
        }
    }
}

test "packMap managed" {
    var map = std.AutoHashMap(u8, u8).init(std.testing.allocator);
    defer map.deinit();

    try map.put(1, 2);

    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();

    try packMap(&aw.writer, map);

    try std.testing.expectEqualSlices(u8, &[_]u8{ 0x81, 0x01, 0x02 }, aw.written());
}

test "packMap unmanaged" {
    var map = std.AutoHashMap(u8, u8).init(std.testing.allocator);
    defer map.deinit();

    try map.put(1, 2);

    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();

    try packMap(&aw.writer, map.unmanaged);

    try std.testing.expectEqualSlices(u8, &[_]u8{ 0x81, 0x01, 0x02 }, aw.written());
}

test "unpackMap managed" {
    const buf = [_]u8{ 0x81, 0x01, 0x02 };
    var reader = std.Io.Reader.fixed(&buf);

    var map = try unpackMap(&reader, std.testing.allocator, std.AutoHashMap(u8, u8));
    defer map.deinit();

    try std.testing.expectEqual(2, map.get(1));
}

test "unpackMap unmanaged" {
    const buf = [_]u8{ 0x81, 0x01, 0x02 };
    var reader = std.Io.Reader.fixed(&buf);

    var map = try unpackMap(&reader, std.testing.allocator, std.AutoHashMapUnmanaged(u8, u8));
    defer map.deinit(std.testing.allocator);

    try std.testing.expectEqual(2, map.get(1));
}

test "sizeOfPackedMapHeader: map16 boundary" {
    try std.testing.expectEqual(3, sizeOfPackedMapHeader(16));
}
