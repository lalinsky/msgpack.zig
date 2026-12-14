//! A MessagePack value of any shape, for messages or parts of messages that
//! have no fixed type. Shaped like `json.Value` from json.zig and
//! `std.json.Value`, with MessagePack's own kinds added.
//!
//! It is an ordinary type with `msgpackRead` and `msgpackWrite`, written
//! against the public `Packer` and `Unpacker`, so a custom value type of your
//! own can be built the same way.

const std = @import("std");
const hdrs = @import("headers.zig");
const msgpack = @import("msgpack.zig");
const Packer = msgpack.Packer;
const Unpacker = msgpack.Unpacker;
const UnpackError = msgpack.UnpackError;
const PackError = msgpack.PackError;
const Ext = msgpack.Ext;

pub const Array = std.ArrayList(Value);
pub const Map = std.StringArrayHashMapUnmanaged(Value);

/// Any MessagePack value. Decoding one allocates everything it points at with
/// the decode's allocator and frees none of it on its own, so decode it with
/// `decode` or into an arena.
///
/// It can be decoded on its own, or be the type of one field of a struct
/// whose other fields are fixed.
pub const Value = union(enum) {
    null,
    bool: bool,
    /// An integer that fits an `i64`, whatever its encoded width.
    int: i64,
    /// An integer above the largest `i64`.
    uint: u64,
    /// A float32 stays a float32, and is written back as one.
    float32: f32,
    float64: f64,
    string: []const u8,
    binary: []const u8,
    array: Array,
    /// Members in the order they appeared. Only string keys are supported: a
    /// map with any other kind of key fails with `error.UnexpectedToken`.
    /// When a key appears more than once, its last value wins.
    map: Map,
    ext: Ext,

    pub fn msgpackWrite(self: Value, p: Packer) PackError!void {
        switch (self) {
            .null => try p.writeNull(),
            .bool => |b| try p.writeBool(b),
            .int => |i| try p.writeInt(i),
            .uint => |u| try p.writeInt(u),
            .float32 => |f| try p.writeFloat(f),
            .float64 => |f| try p.writeFloat(f),
            .string => |s| try p.writeString(s),
            .binary => |b| try p.writeBinary(b),
            .array => |array| {
                try p.writeArrayHeader(array.items.len);
                for (array.items) |item| try p.write(item);
            },
            .map => |map| {
                try p.writeMapHeader(map.count());
                for (map.keys(), map.values()) |key, item| {
                    try p.writeString(key);
                    try p.write(item);
                }
            },
            .ext => |ext| try p.writeExt(ext),
        }
    }

    pub fn msgpackRead(u: Unpacker) UnpackError!Value {
        switch (try u.peek()) {
            .null => {
                try u.readNull();
                return .null;
            },
            .bool => return .{ .bool = try u.readBool(bool) },
            .int => {
                // Only a uint64 can be past the largest i64.
                if (try u.reader.peekByte() == hdrs.UINT64) {
                    const n = try u.readInt(u64);
                    return if (std.math.cast(i64, n)) |i| .{ .int = i } else .{ .uint = n };
                }
                return .{ .int = try u.readInt(i64) };
            },
            .float => {
                if (try u.reader.peekByte() == hdrs.FLOAT32) return .{ .float32 = try u.readFloat(f32) };
                return .{ .float64 = try u.readFloat(f64) };
            },
            .string => return .{ .string = try u.readString() },
            .binary => return .{ .binary = try u.readBinary() },
            .array => return .{ .array = try readArray(u) },
            .map => return .{ .map = try readMap(u) },
            .ext => return .{ .ext = try u.readExt() },
        }
    }
};

// The recursion goes through these two. Kept out of line so that the frame
// they add per level of nesting holds only what they need, not every local of
// every other branch of `msgpackRead`.

noinline fn readArray(u: Unpacker) UnpackError!Array {
    const len = try u.readArrayHeader(u32);
    var array: Array = try .initCapacity(u.allocator, preallocLen(u, len, Value));
    for (0..len) |_| try array.append(u.allocator, try u.read(Value));
    return array;
}

noinline fn readMap(u: Unpacker) UnpackError!Map {
    const len = try u.readMapHeader(u32);
    var map: Map = .empty;
    try map.ensureTotalCapacity(u.allocator, preallocLen(u, len, Map.Data));
    for (0..len) |_| {
        const key = try u.readString();
        const item = try u.read(Value);
        try map.put(u.allocator, key, item);
    }
    return map;
}

/// How many items to reserve room for up front: all of them, unless that is
/// past `max_prealloc_size`, in which case the length is not trusted and the
/// rest grow as they arrive.
fn preallocLen(u: Unpacker, len: usize, comptime Item: type) usize {
    return @min(len, u.max_prealloc_size / @sizeOf(Item));
}

// ------------------------------------------------------------------- tests

const testing = std.testing;

fn encodeAlloc(value: anytype) ![]u8 {
    var aw: std.Io.Writer.Allocating = .init(testing.allocator);
    errdefer aw.deinit();
    try msgpack.encode(value, &aw.writer);
    return aw.toOwnedSlice();
}

test "Value decodes every kind" {
    // {"n": nil, "t": true, "i": -42, "u": 2^64-1, "f": 1.5f32, "d": 1.5,
    //  "s": "hi", "b": bin "\x00\xff", "a": [1, []], "m": {}, "x": ext(-1, "abcd")}
    const msg = "\x8b" ++
        "\xa1n\xc0" ++
        "\xa1t\xc3" ++
        "\xa1i\xd0\xd6" ++
        "\xa1u\xcf\xff\xff\xff\xff\xff\xff\xff\xff" ++
        "\xa1f\xca\x3f\xc0\x00\x00" ++
        "\xa1d\xcb\x3f\xf8\x00\x00\x00\x00\x00\x00" ++
        "\xa1s\xa2hi" ++
        "\xa1b\xc4\x02\x00\xff" ++
        "\xa1a\x92\x01\x90" ++
        "\xa1m\x80" ++
        "\xa1x\xd6\xffabcd";
    const decoded = try msgpack.decodeFromSlice(Value, testing.allocator, msg, .{});
    defer decoded.deinit();
    const m = decoded.value.map;

    try testing.expectEqual(11, m.count());
    try testing.expectEqualStrings("n", m.keys()[0]);
    try testing.expectEqualStrings("x", m.keys()[10]);
    try testing.expect(m.get("n").? == .null);
    try testing.expectEqual(true, m.get("t").?.bool);
    try testing.expectEqual(-42, m.get("i").?.int);
    try testing.expectEqual(std.math.maxInt(u64), m.get("u").?.uint);
    try testing.expectEqual(@as(f32, 1.5), m.get("f").?.float32);
    try testing.expectEqual(@as(f64, 1.5), m.get("d").?.float64);
    try testing.expectEqualStrings("hi", m.get("s").?.string);
    try testing.expectEqualSlices(u8, "\x00\xff", m.get("b").?.binary);
    const a = m.get("a").?.array.items;
    try testing.expectEqual(2, a.len);
    try testing.expectEqual(1, a[0].int);
    try testing.expectEqual(0, a[1].array.items.len);
    try testing.expectEqual(0, m.get("m").?.map.count());
    try testing.expectEqual(@as(i8, -1), m.get("x").?.ext.type);
    try testing.expectEqualStrings("abcd", m.get("x").?.ext.data);

    // Every value above is in its smallest encoding, so it comes back as is.
    const out = try encodeAlloc(decoded.value);
    defer testing.allocator.free(out);
    try testing.expectEqualSlices(u8, msg, out);
}

test "Value integers of every width" {
    const Case = struct { msg: []const u8, want: Value };
    const cases = [_]Case{
        .{ .msg = "\x00", .want = .{ .int = 0 } },
        .{ .msg = "\x7f", .want = .{ .int = 127 } },
        .{ .msg = "\xe0", .want = .{ .int = -32 } },
        .{ .msg = "\xcc\xff", .want = .{ .int = 255 } },
        .{ .msg = "\xcd\xff\xff", .want = .{ .int = 65535 } },
        .{ .msg = "\xce\xff\xff\xff\xff", .want = .{ .int = 4294967295 } },
        .{ .msg = "\xcf\x7f\xff\xff\xff\xff\xff\xff\xff", .want = .{ .int = std.math.maxInt(i64) } },
        .{ .msg = "\xcf\x80\x00\x00\x00\x00\x00\x00\x00", .want = .{ .uint = 1 << 63 } },
        .{ .msg = "\xd0\x80", .want = .{ .int = -128 } },
        .{ .msg = "\xd1\x80\x00", .want = .{ .int = -32768 } },
        .{ .msg = "\xd2\x80\x00\x00\x00", .want = .{ .int = -2147483648 } },
        .{ .msg = "\xd3\x80\x00\x00\x00\x00\x00\x00\x00", .want = .{ .int = std.math.minInt(i64) } },
        // Not the smallest encoding, but the same integer.
        .{ .msg = "\xd3\x00\x00\x00\x00\x00\x00\x00\x05", .want = .{ .int = 5 } },
    };
    for (cases) |c| {
        const got = try msgpack.decodeFromSliceLeaky(Value, null, c.msg, .{});
        try testing.expectEqual(c.want, got);
    }
}

test "Value writes every integer in its smallest encoding" {
    const Case = struct { value: Value, msg: []const u8 };
    const cases = [_]Case{
        .{ .value = .{ .int = 127 }, .msg = "\x7f" },
        .{ .value = .{ .int = 128 }, .msg = "\xcc\x80" },
        .{ .value = .{ .int = 255 }, .msg = "\xcc\xff" },
        .{ .value = .{ .int = 256 }, .msg = "\xcd\x01\x00" },
        .{ .value = .{ .int = 1 << 32 }, .msg = "\xcf\x00\x00\x00\x01\x00\x00\x00\x00" },
        .{ .value = .{ .int = std.math.maxInt(i64) }, .msg = "\xcf\x7f\xff\xff\xff\xff\xff\xff\xff" },
        .{ .value = .{ .int = -1 }, .msg = "\xff" },
        .{ .value = .{ .int = -33 }, .msg = "\xd0\xdf" },
        .{ .value = .{ .int = -129 }, .msg = "\xd1\xff\x7f" },
        .{ .value = .{ .int = std.math.minInt(i64) }, .msg = "\xd3\x80\x00\x00\x00\x00\x00\x00\x00" },
        .{ .value = .{ .uint = std.math.maxInt(u64) }, .msg = "\xcf\xff\xff\xff\xff\xff\xff\xff\xff" },
    };
    for (cases) |c| {
        const out = try encodeAlloc(c.value);
        defer testing.allocator.free(out);
        try testing.expectEqualSlices(u8, c.msg, out);
    }
}

test "Value numbers decode as the kind they were encoded from" {
    const cases = [_]Value{
        .{ .int = 0 },
        .{ .int = -1 },
        .{ .int = std.math.minInt(i64) },
        .{ .int = std.math.maxInt(i64) },
        .{ .uint = std.math.maxInt(u64) },
        .{ .float32 = 1.0 },
        .{ .float32 = -0.0 },
        .{ .float64 = 1.0 },
        .{ .float64 = -0.0 },
        .{ .float64 = 1e300 },
    };
    for (cases) |v| {
        const out = try encodeAlloc(v);
        defer testing.allocator.free(out);
        const back = try msgpack.decodeFromSliceLeaky(Value, null, out, .{});
        try testing.expectEqual(std.meta.activeTag(v), std.meta.activeTag(back));
        switch (v) {
            .int => |i| try testing.expectEqual(i, back.int),
            .uint => |u| try testing.expectEqual(u, back.uint),
            .float32 => |f| try testing.expectEqual(@as(u32, @bitCast(f)), @as(u32, @bitCast(back.float32))),
            .float64 => |f| try testing.expectEqual(@as(u64, @bitCast(f)), @as(u64, @bitCast(back.float64))),
            else => unreachable,
        }
    }
}

test "Value rejects what it cannot hold" {
    const Case = struct { msg: []const u8, err: anyerror };
    const cases = [_]Case{
        .{ .msg = "", .err = error.UnexpectedEndOfInput },
        .{ .msg = "\xc1", .err = error.SyntaxError },
        .{ .msg = "\x91\xc1", .err = error.SyntaxError },
        .{ .msg = "\x92\x01", .err = error.UnexpectedEndOfInput },
        .{ .msg = "\xa3ab", .err = error.UnexpectedEndOfInput },
        .{ .msg = "\x01\x02", .err = error.TrailingData },
        // Map keys other than strings.
        .{ .msg = "\x81\x01\x02", .err = error.UnexpectedToken },
        .{ .msg = "\x81\xc0\x02", .err = error.UnexpectedToken },
        .{ .msg = "\x81\xc4\x01a\x02", .err = error.UnexpectedToken },
        .{ .msg = "\x81\xc1\x02", .err = error.SyntaxError },
    };
    for (cases) |c| {
        try testing.expectError(c.err, msgpack.decodeFromSlice(Value, testing.allocator, c.msg, .{}));
    }
}

test "Value keeps the last of duplicate keys, in first position" {
    const decoded = try msgpack.decodeFromSlice(Value, testing.allocator, "\x83\xa1a\x01\xa1b\x02\xa1a\x03", .{});
    defer decoded.deinit();
    const m = decoded.value.map;
    try testing.expectEqual(2, m.count());
    try testing.expectEqualStrings("a", m.keys()[0]);
    try testing.expectEqual(3, m.get("a").?.int);
}

test "Value does not trust lengths past max_prealloc_size" {
    // An array32 and a map32 claiming 2^32-1 items, with none of them there.
    for ([_][]const u8{ "\xdd\xff\xff\xff\xff", "\xdf\xff\xff\xff\xff" }) |msg| {
        try testing.expectError(error.UnexpectedEndOfInput, msgpack.decodeFromSlice(Value, testing.allocator, msg, .{}));
    }
}

test "Value as a field of a fixed struct" {
    const Message = struct {
        id: u32,
        payload: Value,
        extra: ?Value = null,
    };
    // {"id": 7, "payload": {"kind": "click", "at": [3, 4]}}
    const msg = "\x82\xa2id\x07\xa7payload\x82\xa4kind\xa5click\xa2at\x92\x03\x04";
    const decoded = try msgpack.decodeFromSlice(Message, testing.allocator, msg, .{});
    defer decoded.deinit();
    try testing.expectEqual(7, decoded.value.id);
    try testing.expectEqualStrings("click", decoded.value.payload.map.get("kind").?.string);
    try testing.expect(decoded.value.extra == null);

    // A nil for an optional Value is the optional's null, and for a plain
    // Value it is Value.null.
    const with_nil = try msgpack.decodeFromSlice(Message, testing.allocator, "\x83\xa2id\x01\xa7payload\xc0\xa5extra\xc0", .{});
    defer with_nil.deinit();
    try testing.expect(with_nil.value.payload == .null);
    try testing.expect(with_nil.value.extra == null);

    const out = try encodeAlloc(Message{ .id = 1, .payload = .{ .int = 2 }, .extra = .{ .string = "x" } });
    defer testing.allocator.free(out);
    try testing.expectEqualSlices(u8, "\x83\xa2id\x01\xa7payload\x02\xa5extra\xa1x", out);
}

test "Value counts toward max_depth" {
    // `levels` nested arrays, the innermost empty.
    var buf: [max_depth + 1]u8 = undefined;
    for ([_]usize{ max_depth, max_depth + 1 }) |levels| {
        @memset(buf[0 .. levels - 1], 0x91);
        buf[levels - 1] = 0x90;
        const result = msgpack.decodeFromSlice(Value, testing.allocator, buf[0..levels], .{});
        if (levels <= max_depth) {
            (try result).deinit();
        } else {
            try testing.expectError(error.DepthLimitExceeded, result);
        }
    }
}

const max_depth = msgpack.max_depth;
