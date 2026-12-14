const std = @import("std");
const compat = @import("compat.zig");
const hdrs = @import("headers.zig");

const NonOptional = @import("utils.zig").NonOptional;
const Optional = @import("utils.zig").Optional;
const isOptional = @import("utils.zig").isOptional;
const NoAllocator = @import("utils.zig").NoAllocator;

const maybePackNull = @import("null.zig").maybePackNull;
const maybeUnpackNull = @import("null.zig").maybeUnpackNull;

const packMapHeader = @import("map.zig").packMapHeader;
const unpackMapHeader = @import("map.zig").unpackMapHeader;

const packInt = @import("int.zig").packInt;
const unpackInt = @import("int.zig").unpackInt;

const packStringLiteral = @import("string.zig").packStringLiteral;
const unpackStringBorrowed = @import("string.zig").unpackStringBorrowed;
const eqlLiteral = @import("utils.zig").eqlLiteral;

const packArrayHeader = @import("array.zig").packArrayHeader;
const unpackArrayHeader = @import("array.zig").unpackArrayHeader;

const packAny = @import("any.zig").packAny;
const unpackAnyAt = @import("any.zig").unpackAnyAt;
const unpackCustomAt = @import("any.zig").unpackCustomAt;
const packer = @import("msgpack.zig").packer;
const nest = @import("utils.zig").nest;
const Context = @import("utils.zig").Context;

const unpackStructAsMap = @import("struct.zig").unpackStructAsMap;
const unpackStructFromMapBody = @import("struct.zig").unpackStructFromMapBody;
const StructAsMapOptions = @import("struct.zig").StructAsMapOptions;

pub const UnionAsMapOptions = struct {
    key: union(enum) {
        field_name,
        field_name_prefix: u8,
        field_index,
    },
};

pub const UnionAsTaggedOptions = struct {
    tag_field: []const u8 = "type",
    tag_value: union(enum) {
        field_name,
        field_name_prefix: u8,
        field_index,
    } = .field_name,
    /// Step over entries in the flattened map that match neither the tag field
    /// nor a field of the selected variant. See
    /// `StructAsMapOptions.skip_unknown_fields`.
    skip_unknown_fields: bool = false,
};

pub const UnionFormat = union(enum) {
    as_map: UnionAsMapOptions,
    as_tagged: UnionAsTaggedOptions,
};

pub const default_union_format = UnionFormat{
    .as_map = .{
        .key = .field_name,
    },
};

fn strPrefix(src: []const u8, len: usize) []const u8 {
    return src[0..@min(src.len, len)];
}

pub fn packUnionAsMap(writer: *std.Io.Writer, comptime T: type, value: T, comptime opts: UnionAsMapOptions) !void {
    const fields = comptime compat.unionFields(T);

    const TagType = @typeInfo(T).@"union".tag_type.?;

    try packMapHeader(writer, 1);

    inline for (fields, 0..) |field, i| {
        if (value == @field(TagType, field.name)) {
            switch (opts.key) {
                .field_index => {
                    try packInt(writer, u16, i);
                },
                .field_name => {
                    try packStringLiteral(writer, field.name);
                },
                .field_name_prefix => |prefix| {
                    try packStringLiteral(writer, comptime strPrefix(field.name, prefix));
                },
            }
            try packAny(writer, @field(value, field.name));
        }
    }
}

pub fn packUnionAsTagged(writer: *std.Io.Writer, comptime T: type, value: T, comptime opts: UnionAsTaggedOptions) !void {
    const fields = comptime compat.unionFields(T);

    const TagType = @typeInfo(T).@"union".tag_type.?;

    inline for (fields, 0..) |field, i| {
        if (value == @field(TagType, field.name)) {
            const field_value = @field(value, field.name);
            const field_type_info = @typeInfo(field.type);

            const field_count = if (field_type_info == .@"struct") comptime compat.structFields(field.type).len else 0;

            try packMapHeader(writer, field_count + 1);

            try packStringLiteral(writer, opts.tag_field);
            switch (opts.tag_value) {
                .field_index => {
                    try packInt(writer, u16, i);
                },
                .field_name => {
                    try packStringLiteral(writer, field.name);
                },
                .field_name_prefix => |prefix| {
                    try packStringLiteral(writer, comptime strPrefix(field.name, prefix));
                },
            }

            if (field_type_info == .@"struct") {
                inline for (comptime compat.structFields(field.type)) |struct_field| {
                    try packStringLiteral(writer, struct_field.name);
                    try packAny(writer, @field(field_value, struct_field.name));
                }
            } else if (field.type != void) {
                @compileError("msgpack: as_tagged needs a struct or void payload, but " ++
                    @typeName(T) ++ "." ++ field.name ++ " is " ++ @typeName(field.type));
            }

            return;
        }
    }
}

pub fn packUnion(writer: *std.Io.Writer, comptime T: type, value_or_maybe_null: T) !void {
    const value = try maybePackNull(writer, T, value_or_maybe_null) orelse return;
    const Type = @TypeOf(value);
    const type_info = @typeInfo(Type);

    if (type_info != .@"union") {
        @compileError("Expected union type");
    }
    if (comptime std.meta.hasFn(Type, "msgpackWrite")) return value.msgpackWrite(packer(writer));

    const format = comptime if (std.meta.hasFn(Type, "msgpackFormat")) Type.msgpackFormat() else default_union_format;
    switch (format) {
        .as_map => |opts| {
            return packUnionAsMap(writer, Type, value, opts);
        },
        .as_tagged => |opts| {
            return packUnionAsTagged(writer, Type, value, opts);
        },
    }
}

pub fn unpackUnionAsMap(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime T: type, comptime opts: UnionAsMapOptions, ctx: Context) !T {
    const len = if (@typeInfo(T) == .optional)
        try unpackMapHeader(reader, ?u32) orelse return null
    else
        try unpackMapHeader(reader, u32);

    if (len == 0) return error.UnknownUnionVariant;
    if (len > 1) return error.UnexpectedToken;
    const inner = try nest(ctx);

    const Type = NonOptional(T);
    const fields = comptime compat.unionFields(Type);

    var result: Type = undefined;

    switch (opts.key) {
        .field_index => {
            const field_index = try unpackInt(reader, u16);
            inline for (fields, 0..) |field, i| {
                if (field_index == i) {
                    const value = try unpackAnyAt(reader, allocator, field.type, inner);
                    result = @unionInit(Type, field.name, value);
                    break;
                }
            } else {
                return error.UnknownUnionVariant;
            }
        },
        .field_name => {
            const field_name = try unpackStringBorrowed(reader);
            inline for (fields) |field| {
                if (eqlLiteral(field.name, field_name)) {
                    const value = try unpackAnyAt(reader, allocator, field.type, inner);
                    result = @unionInit(Type, field.name, value);
                    break;
                }
            } else {
                return error.UnknownUnionVariant;
            }
        },
        .field_name_prefix => |prefix| {
            const field_name = try unpackStringBorrowed(reader);
            inline for (fields) |field| {
                if (std.mem.startsWith(u8, field.name, strPrefix(field_name, prefix))) {
                    const value = try unpackAnyAt(reader, allocator, field.type, inner);
                    result = @unionInit(Type, field.name, value);
                    break;
                }
            } else {
                return error.UnknownUnionVariant;
            }
        },
    }

    return result;
}

pub fn unpackUnionAsTagged(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime T: type, comptime opts: UnionAsTaggedOptions, ctx: Context) !T {
    const len = if (@typeInfo(T) == .optional)
        try unpackMapHeader(reader, ?u32) orelse return null
    else
        try unpackMapHeader(reader, u32);

    if (len == 0) {
        return error.MissingUnionTag;
    }
    const inner = try nest(ctx);

    const Type = NonOptional(T);
    const fields = comptime compat.unionFields(Type);

    const tag_field_name = unpackStringBorrowed(reader) catch |err| switch (err) {
        error.UnexpectedToken => return error.MissingUnionTag,
        else => |e| return e,
    };
    if (!eqlLiteral(opts.tag_field, tag_field_name)) {
        return error.MissingUnionTag;
    }

    var union_field_index: ?usize = null;
    var union_field_name: ?[]const u8 = null;

    switch (opts.tag_value) {
        .field_index => {
            const field_index = try unpackInt(reader, u16);
            union_field_index = field_index;
        },
        .field_name => {
            const field_name = try unpackStringBorrowed(reader);
            union_field_name = field_name;
        },
        .field_name_prefix => {
            const field_name = try unpackStringBorrowed(reader);
            union_field_name = field_name;
        },
    }

    inline for (fields, 0..) |field, i| {
        const is_match = switch (opts.tag_value) {
            .field_index => union_field_index == i,
            .field_name => if (union_field_name) |name| eqlLiteral(field.name, name) else false,
            .field_name_prefix => |prefix| if (union_field_name) |name| std.mem.startsWith(u8, field.name, strPrefix(name, prefix)) else false,
        };

        if (is_match) {
            const field_type_info = @typeInfo(field.type);

            const struct_opts = StructAsMapOptions{
                .key = .field_name,
                .skip_unknown_fields = opts.skip_unknown_fields,
            };
            if (field.type == void) {
                // Any entry after the tag is an unknown field of an empty struct.
                _ = try unpackStructFromMapBody(reader, allocator, struct {}, len - 1, struct_opts, inner);
                return @unionInit(Type, field.name, {});
            } else if (field_type_info == .@"struct") {
                const struct_value = try unpackStructFromMapBody(reader, allocator, field.type, len - 1, struct_opts, inner);
                return @unionInit(Type, field.name, struct_value);
            } else {
                @compileError("msgpack: as_tagged needs a struct or void payload, but " ++
                    @typeName(Type) ++ "." ++ field.name ++ " is " ++ @typeName(field.type));
            }
        }
    }

    return error.UnknownUnionVariant;
}

pub fn unpackUnion(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime T: type) !T {
    return unpackUnionAt(reader, allocator, T, .{});
}

pub fn unpackUnionAt(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime T: type, ctx: Context) !T {
    const Type = NonOptional(T);
    if (comptime std.meta.hasFn(Type, "msgpackRead")) return unpackCustomAt(reader, allocator, T, ctx);

    const format = comptime if (std.meta.hasFn(Type, "msgpackFormat")) Type.msgpackFormat() else default_union_format;
    switch (format) {
        .as_map => |opts| {
            return try unpackUnionAsMap(reader, allocator, T, opts, ctx);
        },
        .as_tagged => |opts| {
            return try unpackUnionAsTagged(reader, allocator, T, opts, ctx);
        },
    }
}
const Msg1 = union(enum) {
    a: u32,
    b: u64,

    pub fn msgpackFormat() UnionFormat {
        return .{ .as_map = .{ .key = .field_index } };
    }
};
const msg1 = Msg1{ .a = 1 };
const msg1_packed = [_]u8{
    0x81, // map with 1 elements
    0x00, // key: fixint 0
    0x01, // value: u32(1)
};

const Msg2 = union(enum) {
    a,
    b: u64,

    pub fn msgpackFormat() UnionFormat {
        return .{ .as_map = .{ .key = .field_index } };
    }
};
const msg2 = Msg2{ .a = {} };
const msg2_packed = [_]u8{
    0x81, // map with 1 elements
    0x00, // key: fixint 0
    0xc0, // value: nil
};

test "writeUnion: int field" {
    var buffer: [100]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packUnion(&writer, Msg1, msg1);

    try std.testing.expectEqualSlices(u8, &msg1_packed, writer.buffered());
}

test "writeUnion: optional custom format" {
    const Msg = union(enum) {
        a: u32,
        b: u64,

        pub fn msgpackFormat() UnionFormat {
            return .{ .as_map = .{ .key = .field_index } };
        }
    };

    var buffer: [100]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packUnion(&writer, ?Msg, Msg{ .a = 1 });

    try std.testing.expectEqualSlices(u8, &.{
        0x81,
        0x00,
        0x01,
    }, writer.buffered());
}

test "readUnion: optional custom format" {
    const Msg = union(enum) {
        a: u32,
        b: u64,

        pub fn msgpackFormat() UnionFormat {
            return .{ .as_map = .{ .key = .field_index } };
        }
    };

    const packed_msg = [_]u8{
        0x81,
        0x00,
        0x2a,
    };
    var reader = std.Io.Reader.fixed(&packed_msg);
    const decoded = try unpackUnion(&reader, std.testing.allocator, ?Msg);

    try std.testing.expectEqualDeep(@as(?Msg, Msg{ .a = 42 }), decoded);
}

test "writeUnion: void field" {
    var buffer: [100]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packUnion(&writer, Msg2, msg2);

    try std.testing.expectEqualSlices(u8, &msg2_packed, writer.buffered());
}

test "readUnion: int field" {
    var reader = std.Io.Reader.fixed(&msg1_packed);
    const value = try unpackUnion(&reader, NoAllocator.allocator(), Msg1);
    try std.testing.expectEqual(msg1, value);
}

test "readUnion: void field" {
    var reader = std.Io.Reader.fixed(&msg2_packed);
    const value = try unpackUnion(&reader, NoAllocator.allocator(), Msg2);
    try std.testing.expectEqual(msg2, value);
}

test "readUnion: a map with no entry or more than one" {
    var empty = std.Io.Reader.fixed("\x80");
    try std.testing.expectError(error.UnknownUnionVariant, unpackUnion(&empty, NoAllocator.allocator(), Msg1));
    var two = std.Io.Reader.fixed("\x82\xa1a\x01\xa1b\x02");
    try std.testing.expectError(error.UnexpectedToken, unpackUnion(&two, NoAllocator.allocator(), Msg1));
}

const Msg3 = union(enum) {
    get: struct { key: u32 },
    put: struct { key: u32, val: u64 },

    pub fn msgpackFormat() UnionFormat {
        return .{ .as_tagged = .{} };
    }
};

const Msg4 = union(enum) {
    get: struct { key: u32 },
    put: struct { key: u32, val: u64 },

    pub fn msgpackFormat() UnionFormat {
        return .{ .as_tagged = .{
            .tag_field = "op",
            .tag_value = .field_index,
        } };
    }
};

const msg3_get = Msg3{ .get = .{ .key = 42 } };
const msg3_get_packed = [_]u8{
    0x82, // map with 2 elements
    0xa4, 't', 'y', 'p', 'e', // key: "type"
    0xa3, 'g', 'e', 't', // value: "get"
    0xa3, 'k', 'e', 'y', // key: "key"
    42, // value: 42
};

const msg3_put = Msg3{ .put = .{ .key = 10, .val = 20 } };
const msg3_put_packed = [_]u8{
    0x83, // map with 3 elements
    0xa4, 't', 'y', 'p', 'e', // key: "type"
    0xa3, 'p', 'u', 't', // value: "put"
    0xa3, 'k', 'e', 'y', // key: "key"
    10, // value: 10
    0xa3, 'v', 'a', 'l', // key: "val"
    20, // value: 20
};

const msg4_get = Msg4{ .get = .{ .key = 99 } };
const msg4_get_packed = [_]u8{
    0x82, // map with 2 elements
    0xa2, 'o', 'p', // key: "op"
    0x00, // value: 0 (field index)
    0xa3, 'k', 'e', 'y', // key: "key"
    99, // value: 99
};

test "writeUnion: tagged format with field name" {
    var buffer: [100]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packUnion(&writer, Msg3, msg3_get);
    try std.testing.expectEqualSlices(u8, &msg3_get_packed, writer.buffered());
}

test "writeUnion: tagged format with multiple fields" {
    var buffer: [100]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packUnion(&writer, Msg3, msg3_put);
    try std.testing.expectEqualSlices(u8, &msg3_put_packed, writer.buffered());
}

test "writeUnion: tagged format with field index" {
    var buffer: [100]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packUnion(&writer, Msg4, msg4_get);
    try std.testing.expectEqualSlices(u8, &msg4_get_packed, writer.buffered());
}

test "readUnion: tagged format with field name" {
    var reader = std.Io.Reader.fixed(&msg3_get_packed);
    const value = try unpackUnion(&reader, NoAllocator.allocator(), Msg3);
    try std.testing.expectEqual(42, value.get.key);
}

test "readUnion: tagged format with multiple fields" {
    var reader = std.Io.Reader.fixed(&msg3_put_packed);
    const value = try unpackUnion(&reader, NoAllocator.allocator(), Msg3);
    try std.testing.expectEqual(10, value.put.key);
    try std.testing.expectEqual(20, value.put.val);
}

test "readUnion: tagged format with field index" {
    var reader = std.Io.Reader.fixed(&msg4_get_packed);
    const value = try unpackUnion(&reader, NoAllocator.allocator(), Msg4);
    try std.testing.expectEqual(99, value.get.key);
}

test "readUnion: as_tagged rejects unknown variant fields by default" {
    const Msg = union(enum) {
        get: struct { key: u32 },

        pub fn msgpackFormat() UnionFormat {
            return .{ .as_tagged = .{} };
        }
    };

    const buffer = [_]u8{
        0x83, // map with 3 entries
        0xa4, 't', 'y', 'p', 'e', 0xa3, 'g', 'e', 't', // "type": "get"
        0xa3, 'k', 'e', 'y', 0x2a, // "key": 42
        0xa1, 'z', 0xc3, // "z": true, not a field of `get`
    };
    var reader = std.Io.Reader.fixed(&buffer);
    try std.testing.expectError(
        error.UnknownField,
        unpackUnion(&reader, NoAllocator.allocator(), Msg),
    );
}

test "readUnion: as_tagged with a first key that is not a string" {
    // {1: "get"}
    var reader = std.Io.Reader.fixed("\x81\x01\xa3get");
    try std.testing.expectError(error.MissingUnionTag, unpackUnion(&reader, NoAllocator.allocator(), Msg3));
}

test "readUnion: as_tagged skip_unknown_fields steps over extra variant fields" {
    const Msg = union(enum) {
        get: struct { key: u32 },
        put: struct { key: u32, val: u64 },

        pub fn msgpackFormat() UnionFormat {
            return .{ .as_tagged = .{ .skip_unknown_fields = true } };
        }
    };

    // A newer producer added a field to the `get` variant.
    const buffer = [_]u8{
        0x84, // map with 4 entries
        0xa4, 't', 'y', 'p', 'e', 0xa3, 'g', 'e', 't', // "type": "get"
        0xa1, 'z', 0x92, 0x01, 0x02, // "z": [1,2], unknown, a container
        0xa3, 'k', 'e', 'y', 0x2a, // "key": 42
        0xa1, 'w', 0xc0, // "w": nil, unknown
    };
    var reader = std.Io.Reader.fixed(&buffer);
    const value = try unpackUnion(&reader, NoAllocator.allocator(), Msg);
    try std.testing.expectEqual(@as(u32, 42), value.get.key);
}

test "readUnion: as_tagged void variant with extra entries" {
    const Msg = union(enum) {
        ping,

        pub fn msgpackFormat() UnionFormat {
            return .{ .as_tagged = .{} };
        }
    };
    const SkipMsg = union(enum) {
        ping,

        pub fn msgpackFormat() UnionFormat {
            return .{ .as_tagged = .{ .skip_unknown_fields = true } };
        }
    };
    // {"type": "ping", "z": [1, 2]}
    const buffer = "\x82\xa4type\xa4ping\xa1z\x92\x01\x02";
    var reader = std.Io.Reader.fixed(buffer);
    try std.testing.expectError(error.UnknownField, unpackUnion(&reader, NoAllocator.allocator(), Msg));
    reader = std.Io.Reader.fixed(buffer);
    try std.testing.expectEqual(SkipMsg.ping, try unpackUnion(&reader, NoAllocator.allocator(), SkipMsg));
    try std.testing.expectEqual(0, reader.bufferedLen());
}

test "readUnion: as_tagged skip_unknown_fields still requires the variant's own fields" {
    const Msg = union(enum) {
        put: struct { key: u32, val: u64 },

        pub fn msgpackFormat() UnionFormat {
            return .{ .as_tagged = .{ .skip_unknown_fields = true } };
        }
    };

    const buffer = [_]u8{
        0x83, // map with 3 entries
        0xa4, 't', 'y', 'p', 'e', 0xa3, 'p', 'u', 't', // "type": "put"
        0xa3, 'k', 'e', 'y', 0x2a, // "key": 42
        0xa1, 'z', 0xc3, // "z": true, skipped; `val` never arrives
    };
    var reader = std.Io.Reader.fixed(&buffer);
    try std.testing.expectError(
        error.MissingField,
        unpackUnion(&reader, NoAllocator.allocator(), Msg),
    );
}
