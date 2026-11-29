const std = @import("std");
const compat = @import("compat.zig");
const hdrs = @import("headers.zig");

const NonOptional = @import("utils.zig").NonOptional;
const Optional = @import("utils.zig").Optional;
const isOptional = @import("utils.zig").isOptional;

const NoAllocator = @import("utils.zig").NoAllocator;

const maybePackNull = @import("null.zig").maybePackNull;
const maybeUnpackNull = @import("null.zig").maybeUnpackNull;
const unpackNullIfPresent = @import("null.zig").unpackNullIfPresent;

const packMapHeader = @import("map.zig").packMapHeader;
const unpackMapHeader = @import("map.zig").unpackMapHeader;

const packInt = @import("int.zig").packInt;
const unpackInt = @import("int.zig").unpackInt;

const packStringLiteral = @import("string.zig").packStringLiteral;
const unpackStringBorrowed = @import("string.zig").unpackStringBorrowed;
const eqlLiteral = @import("utils.zig").eqlLiteral;

const packArrayHeader = @import("array.zig").packArrayHeader;
const unpackArrayHeader = @import("array.zig").unpackArrayHeader;

const skipAnyAt = @import("skip.zig").skipAnyAt;
const nest = @import("utils.zig").nest;
const Context = @import("utils.zig").Context;

const packAny = @import("any.zig").packAny;
const unpackAnyAt = @import("any.zig").unpackAnyAt;

const packer = @import("msgpack.zig").packer;
const Unpacker = @import("msgpack.zig").Unpacker;

pub const StructAsMapOptions = struct {
    key: union(enum) {
        field_name,
        field_name_prefix: u8,
        field_index,
        custom,
    },
    omit_nulls: bool = true,
    omit_defaults: bool = false,
    /// Step over map entries whose key matches no field, instead of failing
    /// with `error.UnknownField`. Lets a decoder read messages from a
    /// newer encoder that added fields. Missing fields are already tolerated
    /// unconditionally, via defaults and optionals.
    skip_unknown_fields: bool = false,
};

pub const StructAsArrayOptions = struct {};

pub const StructFormat = union(enum) {
    as_map: StructAsMapOptions,
    as_array: StructAsArrayOptions,
};

pub const default_struct_format = StructFormat{
    .as_map = .{
        .key = .field_name,
    },
};

fn isStructFieldUsed(field: compat.StructField, value: anytype, opts: StructAsMapOptions) bool {
    const field_type_info = @typeInfo(field.type);
    const field_value = @field(value, field.name);

    if (opts.omit_defaults) {
        if (field.defaultValue()) |default_field_value| {
            if (std.meta.eql(field_value, default_field_value)) {
                return false;
            }
        }
    }

    if (opts.omit_nulls) {
        if (field_type_info == .optional) {
            if (field_value == null) {
                return false;
            }
        }
    }

    return true;
}

fn countUsedStructFields(comptime fields: []const compat.StructField, value: anytype, opts: StructAsMapOptions) u16 {
    var used_field_count: u16 = 0;
    inline for (fields) |field| {
        if (isStructFieldUsed(field, value, opts)) {
            used_field_count += 1;
        }
    }
    return used_field_count;
}

fn strPrefix(src: []const u8, len: usize) []const u8 {
    return src[0..@min(src.len, len)];
}

pub fn packStructAsMap(writer: *std.Io.Writer, comptime T: type, value: T, comptime opts: StructAsMapOptions) !void {
    const fields = comptime compat.structFields(T);
    const FieldEnum = std.meta.FieldEnum(T);

    try packMapHeader(writer, countUsedStructFields(fields, value, opts));

    inline for (fields, 0..) |field, i| {
        if (isStructFieldUsed(field, value, opts)) {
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
                .custom => {
                    const key = comptime T.msgpackFieldKey(@field(FieldEnum, field.name));
                    try packAny(writer, key);
                },
            }
            try packAny(writer, @field(value, field.name));
        }
    }
}

pub fn packStructAsArray(writer: *std.Io.Writer, comptime T: type, value: T, comptime opts: StructAsArrayOptions) !void {
    const fields = comptime compat.structFields(T);

    try packArrayHeader(writer, fields.len);

    inline for (fields) |field| {
        try packAny(writer, @field(value, field.name));
    }

    _ = opts;
}

pub fn packStruct(writer: *std.Io.Writer, comptime T: type, value_or_maybe_null: T) !void {
    const value = try maybePackNull(writer, T, value_or_maybe_null) orelse return;
    const Type = @TypeOf(value);
    const type_info = @typeInfo(Type);

    if (type_info != .@"struct") {
        @compileError("Expected struct type");
    }

    const has_custom_write_fn = std.meta.hasFn(Type, "msgpackWrite");
    if (has_custom_write_fn) {
        return try value.msgpackWrite(packer(writer));
    } else {
        const format = comptime if (std.meta.hasFn(Type, "msgpackFormat")) Type.msgpackFormat() else default_struct_format;
        switch (format) {
            .as_map => |opts| {
                return packStructAsMap(writer, Type, value, opts);
            },
            .as_array => |opts| {
                return packStructAsArray(writer, Type, value, opts);
            },
        }
    }
}

/// Unpacks the entries of a map whose header has been read. `ctx` counts
/// that map, so it is the context of the field values.
pub fn unpackStructFromMapBody(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime T: type, field_count: u32, comptime opts: StructAsMapOptions, ctx: Context) !T {
    const Type = NonOptional(T);
    const fields = comptime compat.structFields(Type);
    const FieldEnum = std.meta.FieldEnum(Type);

    var fields_seen = std.bit_set.StaticBitSet(fields.len).empty;

    var result: Type = undefined;

    for (0..field_count) |_| {
        var field_index: u16 = undefined;
        switch (opts.key) {
            .field_index => {
                field_index = try unpackInt(reader, u16);
                inline for (fields, 0..) |field, i| {
                    if (field_index == i) {
                        try markSeen(&fields_seen, i);
                        @field(result, field.name) = try unpackAnyAt(reader, allocator, field.type, ctx);
                        break;
                    }
                } else {
                    if (!opts.skip_unknown_fields) return error.UnknownField;
                    try skipAnyAt(reader, ctx.depth);
                }
            },
            .field_name => {
                const field_name = try unpackStringBorrowed(reader);
                inline for (fields, 0..) |field, i| {
                    if (eqlLiteral(field.name, field_name)) {
                        try markSeen(&fields_seen, i);
                        @field(result, field.name) = try unpackAnyAt(reader, allocator, field.type, ctx);
                        break;
                    }
                } else {
                    if (!opts.skip_unknown_fields) return error.UnknownField;
                    try skipAnyAt(reader, ctx.depth);
                }
            },
            .field_name_prefix => |prefix| {
                const field_name = try unpackStringBorrowed(reader);
                inline for (fields, 0..) |field, i| {
                    if (std.mem.startsWith(u8, field.name, strPrefix(field_name, prefix))) {
                        try markSeen(&fields_seen, i);
                        @field(result, field.name) = try unpackAnyAt(reader, allocator, field.type, ctx);
                        break;
                    }
                } else {
                    if (!opts.skip_unknown_fields) return error.UnknownField;
                    try skipAnyAt(reader, ctx.depth);
                }
            },
            .custom => {
                const KeyType = comptime @typeInfo(@TypeOf(Type.msgpackFieldKey)).@"fn".return_type.?;
                const key = try unpackAnyAt(reader, allocator, KeyType, ctx);
                inline for (fields, 0..) |field, i| {
                    if (Type.msgpackFieldKey(@field(FieldEnum, field.name)) == key) {
                        try markSeen(&fields_seen, i);
                        @field(result, field.name) = try unpackAnyAt(reader, allocator, field.type, ctx);
                        break;
                    }
                } else {
                    if (!opts.skip_unknown_fields) return error.UnknownField;
                    try skipAnyAt(reader, ctx.depth);
                }
            },
        }
    }

    inline for (fields, 0..) |field, i| {
        if (!fields_seen.isSet(i)) {
            if (field.defaultValue()) |default_field_value| {
                @field(result, field.name) = default_field_value;
                fields_seen.set(i);
            } else if (@typeInfo(field.type) == .optional) {
                @field(result, field.name) = null;
                fields_seen.set(i);
            }
        }
    }

    if (fields_seen.count() != fields.len) {
        return error.MissingField;
    }

    return result;
}

fn markSeen(seen: anytype, i: usize) error{DuplicateField}!void {
    if (seen.isSet(i)) return error.DuplicateField;
    seen.set(i);
}

pub fn unpackStructAsMap(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime T: type, comptime opts: StructAsMapOptions, ctx: Context) !T {
    const len = if (@typeInfo(T) == .optional)
        try unpackMapHeader(reader, ?u32) orelse return null
    else
        try unpackMapHeader(reader, u32);

    return unpackStructFromMapBody(reader, allocator, T, len, opts, try nest(ctx));
}

pub fn unpackStructAsArray(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime T: type, comptime opts: StructAsArrayOptions, ctx: Context) !T {
    const len = if (@typeInfo(T) == .optional)
        try unpackArrayHeader(reader, ?u32) orelse return null
    else
        try unpackArrayHeader(reader, u32);

    const Type = NonOptional(T);
    const fields = comptime compat.structFields(Type);

    if (len != fields.len) {
        return error.UnexpectedToken;
    }
    const inner = try nest(ctx);

    var result: Type = undefined;

    inline for (fields) |field| {
        @field(result, field.name) = try unpackAnyAt(reader, allocator, field.type, inner);
    }

    _ = opts;
    return result;
}

pub fn unpackStruct(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime T: type) !T {
    return unpackStructAt(reader, allocator, T, .{});
}

pub fn unpackStructAt(reader: *std.Io.Reader, allocator: std.mem.Allocator, comptime T: type, ctx: Context) !T {
    const Type = NonOptional(T);

    const has_custom_read_fn = std.meta.hasFn(Type, "msgpackRead");
    if (has_custom_read_fn) {
        // A custom reader decides its own encoding, so it cannot be asked to
        // recognise a nil. The formats below carry optionality in their own
        // header, but here the check has to happen before handing over.
        if (isOptional(T) and try unpackNullIfPresent(reader)) return null;
        const inner = try nest(ctx);
        const u: Unpacker = .{
            .reader = reader,
            .allocator = allocator,
            .depth = inner.depth,
            .max_prealloc_size = inner.max_prealloc_size,
        };
        return try Type.msgpackRead(u);
    } else {
        const format = comptime if (std.meta.hasFn(Type, "msgpackFormat")) Type.msgpackFormat() else default_struct_format;
        switch (format) {
            .as_map => |opts| {
                return try unpackStructAsMap(reader, allocator, T, opts, ctx);
            },
            .as_array => |opts| {
                return try unpackStructAsArray(reader, allocator, T, opts, ctx);
            },
        }
    }
}

test "writeStruct: map_by_index" {
    const Msg = struct {
        a: u32,
        b: u64,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{ .key = .field_index } };
        }
    };
    const msg = Msg{ .a = 1, .b = 2 };

    var buffer: [100]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packStruct(&writer, Msg, msg);

    try std.testing.expectEqualSlices(u8, &.{
        0x82, // map with 2 elements
        0x00, // key: fixint 0
        0x01, // value: u32(1)
        0x01, // key: fixint 1
        0x02, // value: i32(2)
    }, writer.buffered());
}

test "writeStruct: optional custom format" {
    const Msg = struct {
        a: u32,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{ .key = .field_index } };
        }
    };

    var buffer: [100]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packStruct(&writer, ?Msg, Msg{ .a = 1 });

    try std.testing.expectEqualSlices(u8, &.{
        0x81,
        0x00,
        0x01,
    }, writer.buffered());
}

test "readStruct: optional custom field key" {
    const Msg = struct {
        a: u32,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{ .key = .custom } };
        }

        pub fn msgpackFieldKey(field: std.meta.FieldEnum(@This())) u8 {
            return switch (field) {
                .a => 1,
            };
        }
    };

    const packed_msg = [_]u8{
        0x81,
        0x01,
        0x2a,
    };
    var reader = std.Io.Reader.fixed(&packed_msg);
    const decoded = try unpackStruct(&reader, std.testing.allocator, ?Msg);

    try std.testing.expectEqual(@as(?Msg, Msg{ .a = 42 }), decoded);
}

test "readStruct: optional custom reader" {
    const Msg = struct {
        a: u32,

        pub fn msgpackRead(unpacker_value: anytype) !@This() {
            return .{ .a = try unpacker_value.readInt(u32) };
        }
    };

    const packed_msg = [_]u8{0x2a};
    var reader = std.Io.Reader.fixed(&packed_msg);
    const decoded = try unpackStruct(&reader, std.testing.allocator, ?Msg);

    try std.testing.expectEqual(@as(?Msg, Msg{ .a = 42 }), decoded);
}

test "readStruct: optional custom reader accepts nil" {
    // A custom reader defines its own encoding and cannot be asked to
    // recognise a nil, so the optional has to be resolved before it is called.
    const Msg = struct {
        a: u32,

        pub fn msgpackRead(unpacker_value: anytype) !@This() {
            return .{ .a = try unpacker_value.readInt(u32) };
        }
    };

    const packed_nil = [_]u8{0xc0};
    var reader = std.Io.Reader.fixed(&packed_nil);
    try std.testing.expectEqual(
        @as(?Msg, null),
        try unpackStruct(&reader, std.testing.allocator, ?Msg),
    );
    try std.testing.expectEqual(0, reader.bufferedLen());
}

test "readStruct: non-optional custom reader still rejects nil" {
    const Msg = struct {
        a: u32,

        pub fn msgpackRead(unpacker_value: anytype) !@This() {
            return .{ .a = try unpacker_value.readInt(u32) };
        }
    };

    const packed_nil = [_]u8{0xc0};
    var reader = std.Io.Reader.fixed(&packed_nil);
    try std.testing.expectError(
        error.UnexpectedToken,
        unpackStruct(&reader, std.testing.allocator, Msg),
    );
}

test "writeStruct: map by field_name" {
    const Msg = struct {
        a: u32,
        b: u64,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{ .key = .field_name } };
        }
    };
    const msg = Msg{ .a = 1, .b = 2 };

    var buffer: [100]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packStruct(&writer, Msg, msg);

    try std.testing.expectEqualSlices(u8, &.{
        0x82, // map with 2 elements
        0xa1, 'a', // "a"
        0x01, // value: u32(1)
        0xa1, 'b', // "b"
        0x02, // value: i32(2)
    }, writer.buffered());
}

test "writeStruct: map by field_name_prefix" {
    const Msg = struct {
        a: u32,
        b: u64,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{ .key = .{ .field_name_prefix = 1 } } };
        }
    };
    const msg = Msg{ .a = 1, .b = 2 };

    var buffer: [100]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packStruct(&writer, Msg, msg);

    try std.testing.expectEqualSlices(u8, &.{
        0x82, // map with 2 elements
        0xa1, 'a', // "a"
        0x01, // value: u32(1)
        0xa1, 'b', // "b"
        0x02, // value: i32(2)
    }, writer.buffered());
}

test "writeStruct: map by custom key" {
    const Msg = struct {
        a: u32,
        b: u64,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{ .key = .custom } };
        }

        pub fn msgpackFieldKey(field: std.meta.FieldEnum(@This())) u8 {
            return switch (field) {
                .a => 101,
                .b => 102,
            };
        }
    };
    const msg = Msg{ .a = 1, .b = 2 };

    var buffer: [100]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packStruct(&writer, Msg, msg);

    try std.testing.expectEqualSlices(u8, &.{
        0x82, // map with 2 elements
        101, // key: 101
        0x01, // value: u32(1)
        102, // key: 102
        0x02, // value: i32(2)
    }, writer.buffered());
}

test "writeStruct: array" {
    const Msg = struct {
        a: u32,
        b: u64,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_array = .{} };
        }
    };
    const msg = Msg{ .a = 1, .b = 2 };

    var buffer: [100]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packStruct(&writer, Msg, msg);

    try std.testing.expectEqualSlices(u8, &.{
        0x92, // array with 2 elements
        0x01, // value: u32(1)
        0x02, // value: i32(2)
    }, writer.buffered());
}

test "writeStruct: omit defaults" {
    const Msg = struct {
        a: u32 = 1,
        b: u64,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{ .key = .field_index, .omit_defaults = true } };
        }
    };
    const msg = Msg{ .a = 1, .b = 2 };

    var buffer: [100]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packStruct(&writer, Msg, msg);

    try std.testing.expectEqualSlices(u8, &.{
        0x81, // map with 1 element
        0x01, // key: fixint 1
        0x02, // value: i32(2)
    }, writer.buffered());
}

test "writeStruct: omit nulls" {
    const Msg = struct {
        a: ?u32,
        b: u64,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{ .key = .field_index, .omit_nulls = true } };
        }
    };
    const msg = Msg{ .a = null, .b = 2 };

    var buffer: [100]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packStruct(&writer, Msg, msg);

    try std.testing.expectEqualSlices(u8, &.{
        0x81, // map with 1 element
        0x01, // key: fixint 1
        0x02, // value: i32(2)
    }, writer.buffered());
}

test "readStruct: map_by_index" {
    const Msg = struct {
        a: u32,
        b: u64,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{ .key = .field_index } };
        }
    };

    const buffer = [_]u8{
        0x82, // map with 2 elements
        0x00, // key: fixint 0
        0x01, // value: u32(1)
        0x01, // key: fixint 1
        0x02, // value: i32(2)
    };
    var reader = std.Io.Reader.fixed(&buffer);
    const value = try unpackStruct(&reader, NoAllocator.allocator(), Msg);
    try std.testing.expectEqual(Msg{ .a = 1, .b = 2 }, value);
}

test "readStruct: map_by_name" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const Msg = struct {
        a: u32,
        b: u64,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{ .key = .field_name } };
        }
    };

    const buffer = [_]u8{
        0x82, // map with 2 elements
        0xa1, 'a', // "a"
        0x01, // value: u32(1)
        0xa1, 'b', // "b"
        0x02, // value: i32(2)
    };
    var reader = std.Io.Reader.fixed(&buffer);
    const value = try unpackStruct(&reader, NoAllocator.allocator(), Msg);
    try std.testing.expectEqual(Msg{ .a = 1, .b = 2 }, value);
}

test "readStruct: array" {
    const Msg = struct {
        a: u32,
        b: u64,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_array = .{} };
        }
    };

    const buffer = [_]u8{
        0x92, // array with 2 elements
        0x01, // value: u32(1)
        0x02, // value: i32(2)
    };
    var reader = std.Io.Reader.fixed(&buffer);
    const value = try unpackStruct(&reader, NoAllocator.allocator(), Msg);
    try std.testing.expectEqual(Msg{ .a = 1, .b = 2 }, value);
}

test "readStruct: omit nulls" {
    const Msg = struct {
        a: ?u32,
        b: ?u64,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{
                .key = .field_index,
                .omit_nulls = true,
            } };
        }
    };

    const buffer = [_]u8{
        0x81, // map with 2 elements
        0x00, // 0
        0x01, // value: u32(1)
    };
    var reader = std.Io.Reader.fixed(&buffer);
    const value = try unpackStruct(&reader, NoAllocator.allocator(), Msg);
    try std.testing.expectEqual(Msg{ .a = 1, .b = null }, value);
}

test "readStruct: omit defaults" {
    const Msg = struct {
        a: u32,
        b: u64 = 100,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{
                .key = .field_index,
                .omit_defaults = true,
            } };
        }
    };

    const buffer = [_]u8{
        0x81, // map with 2 elements
        0x00, // 0
        0x01, // value: u32(1)
    };
    var reader = std.Io.Reader.fixed(&buffer);
    const value = try unpackStruct(&reader, NoAllocator.allocator(), Msg);
    try std.testing.expectEqual(Msg{ .a = 1, .b = 100 }, value);
}

test "readStruct: missing field" {
    const Msg = struct {
        a: u32,
        b: u64,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{ .key = .field_index } };
        }
    };

    const buffer = [_]u8{
        0x81, // map with 2 elements
        0x00, // 0
        0x01, // value: u32(1)
    };
    var reader = std.Io.Reader.fixed(&buffer);
    const value = unpackStruct(&reader, NoAllocator.allocator(), Msg);
    try std.testing.expectError(error.MissingField, value);
}

test "writeStruct: optional struct field with null default" {
    const InnerStruct = struct {
        x: u32,
    };

    const OuterStruct = struct {
        a: u32,
        inner: ?InnerStruct = null,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{ .key = .field_name, .omit_defaults = true } };
        }
    };

    const msg = OuterStruct{ .a = 42 };

    var buffer: [100]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packStruct(&writer, OuterStruct, msg);

    try std.testing.expectEqualSlices(u8, &.{
        0x81, // map with 1 element
        0xa1, 'a', // "a"
        42, // value: u32(42)
    }, writer.buffered());
}

test "readStruct: msgpackFieldKey" {
    const Msg = struct {
        a: u32,
        b: u64,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{ .key = .custom } };
        }

        pub fn msgpackFieldKey(field: std.meta.FieldEnum(@This())) u8 {
            return switch (field) {
                .a => 101,
                .b => 102,
            };
        }
    };

    const buffer = [_]u8{
        0x82, // map with 2 elements
        101, // key: 101
        0x01, // value: u32(1)
        102, // key: 102
        0x02, // value: i32(2)
    };
    var reader = std.Io.Reader.fixed(&buffer);
    const value = try unpackStruct(&reader, NoAllocator.allocator(), Msg);
    try std.testing.expectEqual(Msg{ .a = 1, .b = 2 }, value);
}

test "readStruct: unknown fields are rejected by default" {
    const Msg = struct { a: u32 };

    const buffer = [_]u8{
        0x82, // map with 2 entries
        0xa1, 'a', 0x01, // "a": 1
        0xa1, 'z', 0x02, // "z": 2, no such field
    };
    var reader = std.Io.Reader.fixed(&buffer);
    try std.testing.expectError(
        error.UnknownField,
        unpackStruct(&reader, NoAllocator.allocator(), Msg),
    );
}

test "readStruct: skip_unknown_fields steps over entries with no matching field" {
    const Msg = struct {
        a: u32,
        b: u32,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{ .key = .field_name, .skip_unknown_fields = true } };
        }
    };

    const buffer = [_]u8{
        0x84, // map with 4 entries
        0xa1, 'z', 0xc0, // "z": nil, before any known field
        0xa1, 'a', 0x01, // "a": 1
        0xa1, 'y', 0x93, 0x01, 0x02, 0x03, // "y": [1,2,3], a container
        0xa1, 'b', 0x02, // "b": 2
    };
    var reader = std.Io.Reader.fixed(&buffer);
    const value = try unpackStruct(&reader, NoAllocator.allocator(), Msg);
    try std.testing.expectEqual(1, value.a);
    try std.testing.expectEqual(2, value.b);
}

test "readStruct: skip_unknown_fields with a deeply nested unknown value" {
    const Msg = struct {
        a: u32,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{ .key = .field_name, .skip_unknown_fields = true } };
        }
    };

    const buffer = [_]u8{
        0x82, // map with 2 entries
        0xa1, 'z', // "z":
        0x82, //   map with 2 entries
        0xa1, 'p', 0x92, 0x01, 0x81, 0xa1, 'q', 0xc3, //     "p": [1, {"q": true}]
        0xa1, 'r', 0xa2, 'h', 'i', //     "r": "hi"
        0xa1, 'a', 0x07, // "a": 7
    };
    var reader = std.Io.Reader.fixed(&buffer);
    const value = try unpackStruct(&reader, NoAllocator.allocator(), Msg);
    try std.testing.expectEqual(7, value.a);
}

test "readStruct: skip_unknown_fields by field index" {
    const Msg = struct {
        a: u32,
        b: u32,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{ .key = .field_index, .skip_unknown_fields = true } };
        }
    };

    const buffer = [_]u8{
        0x83, // map with 3 entries
        0x00, 0x01, // 0: 1
        0x02, 0xc3, // 2: true, no field at that index
        0x01, 0x02, // 1: 2
    };
    var reader = std.Io.Reader.fixed(&buffer);
    const value = try unpackStruct(&reader, NoAllocator.allocator(), Msg);
    try std.testing.expectEqual(1, value.a);
    try std.testing.expectEqual(2, value.b);
}

test "readStruct: skip_unknown_fields with custom field keys" {
    const Msg = struct {
        a: u32,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{ .key = .custom, .skip_unknown_fields = true } };
        }

        pub fn msgpackFieldKey(field: std.meta.FieldEnum(@This())) u8 {
            return switch (field) {
                .a => 1,
            };
        }
    };

    const buffer = [_]u8{
        0x82, // map with 2 entries
        0x09, 0xa3, 'o', 'l', 'd', // 9: "old", retired field number
        0x01, 0x05, // 1: 5
    };
    var reader = std.Io.Reader.fixed(&buffer);
    const value = try unpackStruct(&reader, NoAllocator.allocator(), Msg);
    try std.testing.expectEqual(5, value.a);
}

test "readStruct: a newer encoder's message decodes into an older struct" {
    const V2 = struct {
        id: u32,
        name: []const u8,
        added_later: bool,
    };
    const V1 = struct {
        id: u32,
        name: []const u8,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{ .key = .field_name, .skip_unknown_fields = true } };
        }
    };

    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try packStruct(&aw.writer, V2, .{ .id = 42, .name = "hello", .added_later = true });

    var reader = std.Io.Reader.fixed(aw.written());
    const value = try unpackStruct(&reader, std.testing.allocator, V1);
    defer std.testing.allocator.free(value.name);

    try std.testing.expectEqual(42, value.id);
    try std.testing.expectEqualStrings("hello", value.name);
}

test "readStruct: skipping an unknown field does not satisfy a missing one" {
    const Msg = struct {
        a: u32,
        b: u32,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{ .key = .field_name, .skip_unknown_fields = true } };
        }
    };

    const buffer = [_]u8{
        0x82, // map with 2 entries
        0xa1, 'a', 0x01, // "a": 1
        0xa1, 'z', 0x02, // "z": 2, skipped, so b is still absent
    };
    var reader = std.Io.Reader.fixed(&buffer);
    try std.testing.expectError(
        error.MissingField,
        unpackStruct(&reader, NoAllocator.allocator(), Msg),
    );
}

test "readStruct: an array with more items than a u16 is UnexpectedToken" {
    const Msg = struct {
        a: u8,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_array = .{} };
        }
    };
    // array32 header for 70000 items
    var reader = std.Io.Reader.fixed("\xdd\x00\x01\x11\x70\x01");
    try std.testing.expectError(error.UnexpectedToken, unpackStruct(&reader, NoAllocator.allocator(), Msg));
}
