const std = @import("std");
const hdrs = @import("headers.zig");

const takeInt = @import("utils.zig").takeInt;
const max_depth = @import("msgpack.zig").max_depth;

/// Discards exactly one complete msgpack value from the reader without
/// materialising any of it. Used to step over map entries a struct has no
/// field for.
pub fn skipAny(reader: *std.Io.Reader) !void {
    return skipAnyAt(reader, 0);
}

/// `skipAny` for a value inside `depth` enclosing containers. Nesting is
/// tracked in a fixed array rather than by recursion, so it costs the same
/// stack however deep the value goes.
pub fn skipAnyAt(reader: *std.Io.Reader, depth: u16) !void {
    // Items still to skip at each level below the starting value: values of
    // an array, entries of a map. An entry is two values, so `value_due` marks
    // a map level whose key has been skipped and whose value has not.
    var remaining: [max_depth + 1]u32 = undefined;
    var is_map: std.bit_set.StaticBitSet(max_depth + 1) = .empty;
    var value_due: std.bit_set.StaticBitSet(max_depth + 1) = .empty;
    var level: usize = 0;
    remaining[0] = 1;
    while (true) {
        if (value_due.isSet(level)) {
            value_due.unset(level);
        } else if (remaining[level] == 0) {
            if (level == 0) return;
            level -= 1;
            continue;
        } else {
            remaining[level] -= 1;
            if (is_map.isSet(level)) value_due.set(level);
        }
        const header = try reader.takeByte();
        var count: u32 = undefined;
        var map = false;
        switch (header) {
            // Values carried entirely in the header byte.
            hdrs.POSITIVE_FIXINT_MIN...hdrs.POSITIVE_FIXINT_MAX,
            hdrs.NEGATIVE_FIXINT_MIN...hdrs.NEGATIVE_FIXINT_MAX,
            hdrs.NIL,
            hdrs.FALSE,
            hdrs.TRUE,
            => continue,

            // Fixed-width payloads.
            hdrs.UINT8, hdrs.INT8 => {
                try reader.discardAll(1);
                continue;
            },
            hdrs.UINT16, hdrs.INT16 => {
                try reader.discardAll(2);
                continue;
            },
            hdrs.UINT32, hdrs.INT32, hdrs.FLOAT32 => {
                try reader.discardAll(4);
                continue;
            },
            hdrs.UINT64, hdrs.INT64, hdrs.FLOAT64 => {
                try reader.discardAll(8);
                continue;
            },

            // Length-prefixed byte payloads.
            hdrs.FIXSTR_MIN...hdrs.FIXSTR_MAX => {
                try reader.discardAll(header - hdrs.FIXSTR_MIN);
                continue;
            },
            hdrs.STR8, hdrs.BIN8 => {
                try reader.discardAll(try takeInt(reader, u8));
                continue;
            },
            hdrs.STR16, hdrs.BIN16 => {
                try reader.discardAll(try takeInt(reader, u16));
                continue;
            },
            hdrs.STR32, hdrs.BIN32 => {
                try reader.discardAll64(try takeInt(reader, u32));
                continue;
            },

            // Extension types: a one-byte type tag followed by the payload.
            hdrs.FIXEXT1 => {
                try reader.discardAll(1 + 1);
                continue;
            },
            hdrs.FIXEXT2 => {
                try reader.discardAll(1 + 2);
                continue;
            },
            hdrs.FIXEXT4 => {
                try reader.discardAll(1 + 4);
                continue;
            },
            hdrs.FIXEXT8 => {
                try reader.discardAll(1 + 8);
                continue;
            },
            hdrs.FIXEXT16 => {
                try reader.discardAll(1 + 16);
                continue;
            },
            hdrs.EXT8 => {
                try reader.discardAll(1 + @as(usize, try takeInt(reader, u8)));
                continue;
            },
            hdrs.EXT16 => {
                try reader.discardAll(1 + @as(usize, try takeInt(reader, u16)));
                continue;
            },
            hdrs.EXT32 => {
                try reader.discardAll64(1 + @as(u64, try takeInt(reader, u32)));
                continue;
            },

            hdrs.FIXARRAY_MIN...hdrs.FIXARRAY_MAX => count = header - hdrs.FIXARRAY_MIN,
            hdrs.ARRAY16 => count = try takeInt(reader, u16),
            hdrs.ARRAY32 => count = try takeInt(reader, u32),
            hdrs.FIXMAP_MIN...hdrs.FIXMAP_MAX => {
                count = header - hdrs.FIXMAP_MIN;
                map = true;
            },
            hdrs.MAP16 => {
                count = try takeInt(reader, u16);
                map = true;
            },
            hdrs.MAP32 => {
                count = try takeInt(reader, u32);
                map = true;
            },

            hdrs.NEVER_USED => return error.SyntaxError,
        }
        if (depth + level >= max_depth) return error.DepthLimitExceeded;
        level += 1;
        remaining[level] = count;
        is_map.setValue(level, map);
    }
}

test "skipAny: values carried in the header byte" {
    for ([_][]const u8{
        &[_]u8{0x00}, // positive fixint 0
        &[_]u8{0x7f}, // positive fixint 127
        &[_]u8{0xe0}, // negative fixint -32
        &[_]u8{0xff}, // negative fixint -1
        &[_]u8{0xc0}, // nil
        &[_]u8{0xc2}, // false
        &[_]u8{0xc3}, // true
    }) |encoding| {
        var reader = std.Io.Reader.fixed(encoding);
        try skipAny(&reader);
        try std.testing.expectEqual(0, reader.bufferedLen());
    }
}

test "skipAny: fixed-width payloads" {
    for ([_][]const u8{
        &[_]u8{ 0xcc, 0x01 }, // uint8
        &[_]u8{ 0xd0, 0x01 }, // int8
        &[_]u8{ 0xcd, 0x01, 0x02 }, // uint16
        &[_]u8{ 0xd1, 0x01, 0x02 }, // int16
        &[_]u8{ 0xce, 0x01, 0x02, 0x03, 0x04 }, // uint32
        &[_]u8{ 0xca, 0x40, 0x49, 0x0f, 0xdb }, // float32
        &[_]u8{ 0xcf, 1, 2, 3, 4, 5, 6, 7, 8 }, // uint64
        &[_]u8{ 0xcb, 1, 2, 3, 4, 5, 6, 7, 8 }, // float64
    }) |encoding| {
        var reader = std.Io.Reader.fixed(encoding);
        try skipAny(&reader);
        try std.testing.expectEqual(0, reader.bufferedLen());
    }
}

test "skipAny: length-prefixed payloads" {
    for ([_][]const u8{
        &[_]u8{ 0xa3, 'a', 'b', 'c' }, // fixstr
        &[_]u8{ 0xd9, 0x03, 'a', 'b', 'c' }, // str8
        &[_]u8{ 0xda, 0x00, 0x03, 'a', 'b', 'c' }, // str16
        &[_]u8{ 0xdb, 0x00, 0x00, 0x00, 0x03, 'a', 'b', 'c' }, // str32
        &[_]u8{ 0xc4, 0x03, 1, 2, 3 }, // bin8
        &[_]u8{ 0xc5, 0x00, 0x03, 1, 2, 3 }, // bin16
        &[_]u8{ 0xc6, 0x00, 0x00, 0x00, 0x03, 1, 2, 3 }, // bin32
    }) |encoding| {
        var reader = std.Io.Reader.fixed(encoding);
        try skipAny(&reader);
        try std.testing.expectEqual(0, reader.bufferedLen());
    }
}

test "skipAny: extension types" {
    for ([_][]const u8{
        &[_]u8{ 0xd4, 0x01, 0xff }, // fixext1
        &[_]u8{ 0xd5, 0x01, 0xff, 0xff }, // fixext2
        &[_]u8{ 0xd6, 0x01, 1, 2, 3, 4 }, // fixext4
        &[_]u8{ 0xd7, 0x01, 1, 2, 3, 4, 5, 6, 7, 8 }, // fixext8
        &[_]u8{ 0xd8, 0x01 } ++ &@as([16]u8, @splat(0xab)), // fixext16
        &[_]u8{ 0xc7, 0x03, 0x01, 1, 2, 3 }, // ext8
        &[_]u8{ 0xc8, 0x00, 0x03, 0x01, 1, 2, 3 }, // ext16
        &[_]u8{ 0xc9, 0x00, 0x00, 0x00, 0x03, 0x01, 1, 2, 3 }, // ext32
    }) |encoding| {
        var reader = std.Io.Reader.fixed(encoding);
        try skipAny(&reader);
        try std.testing.expectEqual(0, reader.bufferedLen());
    }
}

test "skipAny: containers" {
    for ([_][]const u8{
        &[_]u8{0x90}, // empty fixarray
        &[_]u8{ 0x93, 0x01, 0x02, 0x03 }, // fixarray of 3
        &[_]u8{ 0xdc, 0x00, 0x02, 0x01, 0x02 }, // array16 of 2
        &[_]u8{ 0xdd, 0x00, 0x00, 0x00, 0x02, 0x01, 0x02 }, // array32 of 2
        &[_]u8{0x80}, // empty fixmap
        &[_]u8{ 0x81, 0xa1, 'a', 0x01 }, // fixmap of 1
        &[_]u8{ 0xde, 0x00, 0x01, 0xa1, 'a', 0x01 }, // map16 of 1
        &[_]u8{ 0xdf, 0x00, 0x00, 0x00, 0x01, 0xa1, 'a', 0x01 }, // map32 of 1
    }) |encoding| {
        var reader = std.Io.Reader.fixed(encoding);
        try skipAny(&reader);
        try std.testing.expectEqual(0, reader.bufferedLen());
    }
}

test "skipAny: nested containers" {
    // {"a": [1, {"b": [2, 3]}], "c": nil}
    const encoding = [_]u8{
        0x82, // map of 2
        0xa1, 'a', // key "a"
        0x92, // array of 2
        0x01, // 1
        0x81, // map of 1
        0xa1, 'b', // key "b"
        0x92, 0x02, 0x03, // [2, 3]
        0xa1, 'c', // key "c"
        0xc0, // nil
    };
    var reader = std.Io.Reader.fixed(&encoding);
    try skipAny(&reader);
    try std.testing.expectEqual(0, reader.bufferedLen());
}

test "skipAny: stops at the end of one value, leaving the rest" {
    const encoding = [_]u8{ 0x93, 0x01, 0x02, 0x03, 0xc3 }; // [1,2,3] then true
    var reader = std.Io.Reader.fixed(&encoding);
    try skipAny(&reader);
    try std.testing.expectEqualSlices(u8, &[_]u8{0xc3}, reader.buffered());
}

test "skipAny: truncated input reports end of stream" {
    for ([_][]const u8{
        &[_]u8{}, // nothing at all
        &[_]u8{0xcc}, // uint8 with no payload
        &[_]u8{ 0xa3, 'a' }, // fixstr claiming 3 bytes, only 1 present
        &[_]u8{ 0x93, 0x01 }, // array of 3 with only 1 element
        &[_]u8{ 0x81, 0xa1, 'a' }, // map entry missing its value
    }) |encoding| {
        var reader = std.Io.Reader.fixed(encoding);
        try std.testing.expectError(error.EndOfStream, skipAny(&reader));
    }
}

test "skipAny: unassigned header byte is rejected" {
    const encoding = [_]u8{0xc1};
    var reader = std.Io.Reader.fixed(&encoding);
    try std.testing.expectError(error.SyntaxError, skipAny(&reader));
}

test "skipAny: nesting up to max_depth, and no deeper" {
    // Nested single-element arrays with a nil at the bottom.
    var encoding: [max_depth + 2]u8 = undefined;
    @memset(&encoding, 0x91);

    encoding[max_depth] = 0xc0;
    var reader = std.Io.Reader.fixed(encoding[0 .. max_depth + 1]);
    try skipAny(&reader);
    try std.testing.expectEqual(0, reader.bufferedLen());

    encoding[max_depth] = 0x91;
    encoding[max_depth + 1] = 0xc0;
    reader = std.Io.Reader.fixed(&encoding);
    try std.testing.expectError(error.DepthLimitExceeded, skipAny(&reader));
}
