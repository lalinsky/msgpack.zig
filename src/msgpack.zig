const std = @import("std");
const Allocator = std.mem.Allocator;
const ArenaAllocator = std.heap.ArenaAllocator;

const compat = @import("compat.zig");
const NoAllocator = @import("utils.zig").NoAllocator;

pub const getNullSize = @import("null.zig").getNullSize;
pub const packNull = @import("null.zig").packNull;
pub const unpackNull = @import("null.zig").unpackNull;

pub const getBoolSize = @import("bool.zig").getBoolSize;
pub const packBool = @import("bool.zig").packBool;
pub const unpackBool = @import("bool.zig").unpackBool;

pub const getIntSize = @import("int.zig").getIntSize;
pub const getMaxIntSize = @import("int.zig").getMaxIntSize;
pub const packInt = @import("int.zig").packInt;
pub const unpackInt = @import("int.zig").unpackInt;

pub const getFloatSize = @import("float.zig").getFloatSize;
pub const getMaxFloatSize = @import("float.zig").getMaxFloatSize;
pub const packFloat = @import("float.zig").packFloat;
pub const unpackFloat = @import("float.zig").unpackFloat;

pub const sizeOfPackedArrayHeader = @import("array.zig").sizeOfPackedArrayHeader;
pub const packArray = @import("array.zig").packArray;
pub const packArrayHeader = @import("array.zig").packArrayHeader;

pub const sizeOfPackedMapHeader = @import("map.zig").sizeOfPackedMapHeader;
pub const packMap = @import("map.zig").packMap;
pub const packMapHeader = @import("map.zig").packMapHeader;
pub const unpackMapHeader = @import("map.zig").unpackMapHeader;
pub const unpackMap = @import("map.zig").unpackMap;
pub const unpackMapInto = @import("map.zig").unpackMapInto;

pub const sizeOfPackedString = @import("string.zig").sizeOfPackedString;
pub const sizeOfPackedStringHeader = @import("string.zig").sizeOfPackedStringHeader;
pub const packStringHeader = @import("string.zig").packStringHeader;
pub const packString = @import("string.zig").packString;
pub const packStringLiteral = @import("string.zig").packStringLiteral;
pub const unpackStringHeader = @import("string.zig").unpackStringHeader;
pub const unpackString = @import("string.zig").unpackString;
pub const unpackStringInto = @import("string.zig").unpackStringInto;
pub const unpackStringBorrowed = @import("string.zig").unpackStringBorrowed;

pub const packBinaryHeader = @import("binary.zig").packBinaryHeader;
pub const packBinary = @import("binary.zig").packBinary;
pub const unpackBinaryHeader = @import("binary.zig").unpackBinaryHeader;
pub const unpackBinary = @import("binary.zig").unpackBinary;
pub const unpackBinaryInto = @import("binary.zig").unpackBinaryInto;

pub const unpackArrayHeader = @import("array.zig").unpackArrayHeader;
pub const unpackArray = @import("array.zig").unpackArray;
pub const unpackArrayInto = @import("array.zig").unpackArrayInto;

pub const StructFormat = @import("struct.zig").StructFormat;
pub const StructAsMapOptions = @import("struct.zig").StructAsMapOptions;
pub const StructAsArrayOptions = @import("struct.zig").StructAsArrayOptions;
pub const packStruct = @import("struct.zig").packStruct;
pub const unpackStruct = @import("struct.zig").unpackStruct;

pub const UnionFormat = @import("union.zig").UnionFormat;
pub const UnionAsMapOptions = @import("union.zig").UnionAsMapOptions;
pub const packUnion = @import("union.zig").packUnion;
pub const unpackUnion = @import("union.zig").unpackUnion;

pub const getEnumSize = @import("enum.zig").getEnumSize;
pub const getMaxEnumSize = @import("enum.zig").getMaxEnumSize;
pub const packEnum = @import("enum.zig").packEnum;
pub const unpackEnum = @import("enum.zig").unpackEnum;

pub const skipAny = @import("skip.zig").skipAny;

pub const Ext = @import("ext.zig").Ext;
pub const packExt = @import("ext.zig").packExt;
pub const unpackExt = @import("ext.zig").unpackExt;

pub const Value = @import("value.zig").Value;
pub const ValueArray = @import("value.zig").Array;
pub const ValueMap = @import("value.zig").Map;

pub const packAny = @import("any.zig").packAny;
pub const unpackAny = @import("any.zig").unpackAny;

const unpackAnyAt = @import("any.zig").unpackAnyAt;
const unpackArrayAt = @import("array.zig").unpackArrayAt;
const unpackArrayIntoAt = @import("array.zig").unpackArrayIntoAt;
const unpackMapAt = @import("map.zig").unpackMapAt;
const unpackMapIntoAt = @import("map.zig").unpackMapIntoAt;
const unpackStructAt = @import("struct.zig").unpackStructAt;
const unpackUnionAt = @import("union.zig").unpackUnionAt;

/// Guards against stack exhaustion from deeply nested input. Only reached by
/// recursive types and skipped values, since nesting depth is otherwise
/// bounded by the Zig type.
pub const max_depth = 256;

/// The default for `DecodeOptions.max_prealloc_size`.
pub const default_max_prealloc_size = 64 * 1024;

const Context = @import("utils.zig").Context;
const unpackStringValueAt = @import("string.zig").unpackStringValueAt;
const unpackExtAt = @import("ext.zig").unpackExtAt;
const unpackCustomAt = @import("any.zig").unpackCustomAt;
const NonOptional = @import("utils.zig").NonOptional;
const hdrs = @import("headers.zig");
const unpackBinaryAt = @import("binary.zig").unpackBinaryAt;

/// What `Unpacker.peek` sees coming.
pub const Kind = enum { null, bool, int, float, string, binary, array, map, ext };

/// What the `Unpacker` methods can fail with: everything a decode can, and the
/// reader's own `EndOfStream`, which `decode` reports as
/// `error.UnexpectedEndOfInput`. A `msgpackRead` that calls itself, directly
/// or through other types, has to spell out its error set, and this is the
/// one to use.
pub const UnpackError = DecodeError || error{EndOfStream};

/// What writing a value can fail with, for a `msgpackWrite` that has to
/// spell out its error set because it calls itself.
pub const PackError = std.Io.Writer.Error || error{
    StringTooLong,
    BinaryTooLong,
    ArrayTooLong,
    MapTooLong,
    ExtTooLong,
};

pub const Packer = struct {
    writer: *std.Io.Writer,

    pub fn init(writer: *std.Io.Writer) Packer {
        return .{ .writer = writer };
    }

    pub fn writeNull(self: Packer) !void {
        try packNull(self.writer);
    }

    pub fn writeBool(self: Packer, value: anytype) !void {
        try packBool(self.writer, value);
    }

    pub fn writeInt(self: Packer, value: anytype) !void {
        try packInt(self.writer, @TypeOf(value), value);
    }

    pub fn writeFloat(self: Packer, value: anytype) !void {
        return packFloat(self.writer, @TypeOf(value), value);
    }

    pub fn writeStringHeader(self: Packer, len: usize) !void {
        return packStringHeader(self.writer, len);
    }

    pub fn writeString(self: Packer, value: []const u8) !void {
        return packString(self.writer, value);
    }

    pub fn writeBinaryHeader(self: Packer, len: usize) !void {
        return packBinaryHeader(self.writer, len);
    }

    pub fn writeBinary(self: Packer, value: []const u8) !void {
        return packBinary(self.writer, []const u8, value);
    }

    pub fn writeArrayHeader(self: Packer, len: usize) !void {
        return packArrayHeader(self.writer, len);
    }

    pub fn writeArray(self: Packer, comptime T: type, value: []const T) !void {
        return packArray(self.writer, @TypeOf(value), value);
    }

    pub fn writeMapHeader(self: Packer, len: usize) !void {
        return packMapHeader(self.writer, len);
    }

    pub fn writeMap(self: Packer, value: anytype) !void {
        return packMap(self.writer, value);
    }

    pub fn writeStruct(self: Packer, value: anytype) !void {
        return packStruct(self.writer, @TypeOf(value), value);
    }

    pub fn writeUnion(self: Packer, value: anytype) !void {
        return packUnion(self.writer, @TypeOf(value), value);
    }

    pub fn writeEnum(self: Packer, value: anytype) !void {
        return packEnum(self.writer, @TypeOf(value), value);
    }

    pub fn writeExt(self: Packer, value: Ext) !void {
        return packExt(self.writer, Ext, value);
    }

    pub fn write(self: Packer, value: anytype) !void {
        return packAny(self.writer, value);
    }
};

pub const Unpacker = struct {
    reader: *std.Io.Reader,
    allocator: Allocator,
    /// How many containers enclose the values read through this unpacker. The
    /// library sets it; leave it alone. A custom `msgpackRead` counts as one
    /// level and is handed the depth below it, so nesting through it still
    /// counts toward `max_depth`.
    depth: u16 = 0,
    /// See `DecodeOptions.max_prealloc_size`.
    max_prealloc_size: usize = default_max_prealloc_size,

    pub fn init(reader: *std.Io.Reader, allocator: Allocator) Unpacker {
        return .{
            .reader = reader,
            .allocator = allocator,
        };
    }

    pub fn readNull(self: Unpacker) !void {
        try unpackNull(self.reader);
    }

    pub fn readBool(self: Unpacker, comptime T: type) !T {
        return unpackBool(self.reader, T);
    }

    pub fn readInt(self: Unpacker, comptime T: type) !T {
        return unpackInt(self.reader, T);
    }

    pub fn readFloat(self: Unpacker, comptime T: type) !T {
        return unpackFloat(self.reader, T);
    }

    pub fn readStringHeader(self: Unpacker, comptime T: type) !T {
        return unpackStringHeader(self.reader, T);
    }

    pub fn readString(self: Unpacker) ![]const u8 {
        return unpackStringValueAt(self.reader, self.allocator, []u8, self.context());
    }

    pub fn readStringInto(self: Unpacker, buffer: []u8) ![]const u8 {
        return unpackStringInto(self.reader, buffer);
    }

    pub fn readBinaryHeader(self: Unpacker, comptime T: type) !T {
        return unpackBinaryHeader(self.reader, T);
    }

    pub fn readBinary(self: Unpacker) ![]const u8 {
        return unpackBinaryAt(self.reader, self.allocator, self.context());
    }

    pub fn readBinaryInto(self: Unpacker, buffer: []u8) ![]const u8 {
        return unpackBinaryInto(self.reader, buffer);
    }

    pub fn readArrayHeader(self: Unpacker, comptime T: type) !T {
        return unpackArrayHeader(self.reader, T);
    }

    pub fn readArray(self: Unpacker, comptime T: type) ![]T {
        return unpackArrayAt(self.reader, self.allocator, []T, self.context());
    }

    pub fn readArrayInto(self: Unpacker, comptime T: type, buffer: []T) ![]T {
        return unpackArrayIntoAt(self.reader, self.allocator, T, buffer, self.context());
    }

    pub fn readMapHeader(self: Unpacker, comptime T: type) !T {
        return unpackMapHeader(self.reader, T);
    }

    pub fn readMap(self: Unpacker, comptime T: type) !T {
        return unpackMapAt(self.reader, self.allocator, T, self.context());
    }

    pub fn readMapInto(self: Unpacker, map: anytype) !void {
        return unpackMapIntoAt(self.reader, self.allocator, map, self.context());
    }

    pub fn readStruct(self: Unpacker, comptime T: type) !T {
        return unpackStructAt(self.reader, self.allocator, T, self.context());
    }

    pub fn readUnion(self: Unpacker, comptime T: type) !T {
        return unpackUnionAt(self.reader, self.allocator, T, self.context());
    }

    pub fn readEnum(self: Unpacker, comptime T: type) !T {
        if (comptime std.meta.hasFn(NonOptional(T), "msgpackRead")) return unpackCustomAt(self.reader, self.allocator, T, self.context());
        return unpackEnum(self.reader, T);
    }

    pub fn readExt(self: Unpacker) !Ext {
        return unpackExtAt(self.reader, self.allocator, Ext, self.context());
    }

    /// The kind of the next value, from its header, without consuming
    /// anything. The unassigned 0xc1 is `error.SyntaxError`.
    pub fn peek(self: Unpacker) !Kind {
        return switch (try self.reader.peekByte()) {
            hdrs.NIL => .null,
            hdrs.FALSE, hdrs.TRUE => .bool,
            hdrs.POSITIVE_FIXINT_MIN...hdrs.POSITIVE_FIXINT_MAX,
            hdrs.NEGATIVE_FIXINT_MIN...hdrs.NEGATIVE_FIXINT_MAX,
            hdrs.UINT8...hdrs.INT64,
            => .int,
            hdrs.FLOAT32, hdrs.FLOAT64 => .float,
            hdrs.FIXSTR_MIN...hdrs.FIXSTR_MAX, hdrs.STR8, hdrs.STR16, hdrs.STR32 => .string,
            hdrs.BIN8, hdrs.BIN16, hdrs.BIN32 => .binary,
            hdrs.FIXARRAY_MIN...hdrs.FIXARRAY_MAX, hdrs.ARRAY16, hdrs.ARRAY32 => .array,
            hdrs.FIXMAP_MIN...hdrs.FIXMAP_MAX, hdrs.MAP16, hdrs.MAP32 => .map,
            hdrs.FIXEXT1...hdrs.FIXEXT16, hdrs.EXT8, hdrs.EXT16, hdrs.EXT32 => .ext,
            hdrs.NEVER_USED => error.SyntaxError,
        };
    }

    fn context(self: Unpacker) Context {
        return .{ .depth = self.depth, .max_prealloc_size = self.max_prealloc_size };
    }

    pub fn read(self: Unpacker, comptime T: type) !T {
        return unpackAnyAt(self.reader, self.allocator, T, self.context());
    }
};

pub fn packer(writer: *std.Io.Writer) Packer {
    return Packer.init(writer);
}

pub fn unpacker(reader: *std.Io.Reader, allocator: ?Allocator) Unpacker {
    return Unpacker.init(reader, allocator orelse NoAllocator.allocator());
}

pub fn encode(value: anytype, writer: *std.Io.Writer) !void {
    return try packer(writer).write(value);
}

pub const Decoded = std.json.Parsed;

/// What decoding a message from a slice can fail with. The names follow
/// `std.json` where it has the same case.
pub const SliceDecodeError = error{
    /// Bytes that are not MessagePack at all, such as the unassigned 0xc1.
    SyntaxError,
    /// A well-formed value of the wrong kind for the destination type: a nil
    /// where the type is not optional, a string where a number belongs, or an
    /// array with the wrong number of items for a fixed-size one.
    UnexpectedToken,
    /// The input ended in the middle of the message, or before it began.
    UnexpectedEndOfInput,
    /// Bytes followed the message, and `allow_trailing_data` was not set.
    TrailingData,
    /// The number is well-formed but does not fit the destination type.
    Overflow,
    /// A map key that matches no field, when the type did not opt into
    /// `skip_unknown_fields`.
    UnknownField,
    /// A field with no default and no optional type was absent.
    MissingField,
    /// The same field appeared twice in one map.
    DuplicateField,
    /// A string or binary did not have exactly as many bytes as the
    /// fixed-size array it was being decoded into.
    LengthMismatch,
    /// Nesting deeper than `max_depth`.
    DepthLimitExceeded,
    /// A number did not name any tag of the destination enum.
    InvalidEnumTag,
    /// A map did not name any variant of the destination union.
    UnknownUnionVariant,
    /// An `as_tagged` union map did not start with its tag field.
    MissingUnionTag,
    OutOfMemory,
};

/// What decoding a message from a reader can fail with: everything decoding
/// from a slice can, and the reader's own failures.
pub const DecodeError = SliceDecodeError || error{
    /// The reader failed, and its own error says why.
    ReadFailed,
    /// A string had to be buffered whole, such as a struct field name, and
    /// the reader's buffer is smaller.
    ReaderBufferTooSmall,
};

/// Options for one whole decode.
pub const DecodeOptions = struct {
    /// Stop after the message instead of failing with `error.TrailingData`
    /// when anything follows it. The reader is left right after the message,
    /// so the next decode from it reads the next one, which is how a stream
    /// of messages is read.
    allow_trailing_data: bool = false,
    /// The largest string, binary, array or map, in bytes, that is
    /// allocated whole as soon as its length is read. Anything larger grows
    /// as its data arrives, so a short message claiming huge values cannot
    /// make the decode allocate them. A string or binary already in the
    /// reader's buffer is allocated whole at any size.
    max_prealloc_size: usize = default_max_prealloc_size,
};

pub fn decode(comptime T: type, allocator: Allocator, reader: *std.Io.Reader, options: DecodeOptions) DecodeError!Decoded(T) {
    var parsed = Decoded(T){
        .arena = try allocator.create(ArenaAllocator),
        .value = undefined,
    };
    errdefer allocator.destroy(parsed.arena);
    parsed.arena.* = ArenaAllocator.init(allocator);
    errdefer parsed.arena.deinit();

    parsed.value = try decodeLeaky(T, parsed.arena.allocator(), reader, options);

    return parsed;
}

pub fn decodeLeaky(comptime T: type, allocator: ?Allocator, reader: *std.Io.Reader, options: DecodeOptions) DecodeError!T {
    // The reader's `EndOfStream` mid-message is the message being cut short.
    var u = unpacker(reader, allocator);
    u.max_prealloc_size = options.max_prealloc_size;
    const value = u.read(T) catch |err| switch (err) {
        error.EndOfStream => return error.UnexpectedEndOfInput,
        else => |e| return e,
    };
    if (!options.allow_trailing_data) try endOfMessage(reader);
    return value;
}

pub fn decodeFromSlice(comptime T: type, allocator: Allocator, data: []const u8, options: DecodeOptions) SliceDecodeError!Decoded(T) {
    var reader = std.Io.Reader.fixed(data);
    return decode(T, allocator, &reader, options) catch |err| return sliceError(err);
}

pub fn decodeFromSliceLeaky(comptime T: type, allocator: ?Allocator, data: []const u8, options: DecodeOptions) SliceDecodeError!T {
    var reader = std.Io.Reader.fixed(data);
    return decodeLeaky(T, allocator, &reader, options) catch |err| return sliceError(err);
}

/// Fails with `error.TrailingData` unless the reader has nothing left.
fn endOfMessage(reader: *std.Io.Reader) DecodeError!void {
    _ = reader.peekByte() catch |err| switch (err) {
        error.EndOfStream => return,
        error.ReadFailed => return error.ReadFailed,
    };
    return error.TrailingData;
}

/// A reader over a slice cannot fail, and its buffer is the whole slice, so
/// a value too big for the buffer is a slice that ends before the value does.
fn sliceError(err: DecodeError) SliceDecodeError {
    return switch (err) {
        error.ReadFailed => unreachable,
        error.ReaderBufferTooSmall => error.UnexpectedEndOfInput,
        else => |e| e,
    };
}

test {
    _ = std.testing.refAllDecls(@This());
}

/// A reader that yields one byte per fill, out of a caller-sized buffer. Models
/// a trickling network stream, where a value can straddle a fill and the
/// reader's buffer can be smaller than the value being decoded. `Reader.fixed`
/// cannot express either case, since its buffer is the whole payload.
const TrickleReader = struct {
    data: []const u8,
    pos: usize = 0,
    reader: std.Io.Reader,

    fn init(buffer: []u8, data: []const u8) TrickleReader {
        return .{
            .data = data,
            .reader = .{
                .vtable = &.{ .stream = stream },
                .buffer = buffer,
                .seek = 0,
                .end = 0,
            },
        };
    }

    /// Hands over a single byte per call. `stream` is the only operation a
    /// `std.Io.Reader` must provide; `readVec`, `discard` and `rebase` all
    /// default to implementations derived from it, so leaving them alone is
    /// what makes this reader behave correctly everywhere rather than only in
    /// the situations it was tried in.
    fn stream(r: *std.Io.Reader, w: *std.Io.Writer, limit: std.Io.Limit) std.Io.Reader.StreamError!usize {
        const self: *TrickleReader = @fieldParentPtr("reader", r);
        if (self.pos >= self.data.len) return error.EndOfStream;
        if (!limit.nonzero()) return 0;

        try w.writeByte(self.data[self.pos]);
        self.pos += 1;
        return 1;
    }
};

fn encodeToBuffer(value: anytype, buffer: []u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    try encode(value, &writer);
    return writer.buffered();
}

test "a slice that ends before its message is UnexpectedEndOfInput" {
    const Message = struct { id: u64, name: []const u8 };
    var buffer: [64]u8 = undefined;
    const encoded = try encodeToBuffer(Message{ .id = 0x1_0000_0000, .name = "hello" }, &buffer);

    try std.testing.expectError(error.UnexpectedEndOfInput, decodeFromSliceLeaky(Message, std.testing.allocator, "", .{}));
    // Cut inside the name, and inside the id.
    for ([_]usize{ encoded.len - 2, 8 }) |len| {
        try std.testing.expectError(error.UnexpectedEndOfInput, decodeFromSliceLeaky(Message, std.testing.allocator, encoded[0..len], .{}));
        try std.testing.expectError(error.UnexpectedEndOfInput, decodeFromSlice(Message, std.testing.allocator, encoded[0..len], .{}));
    }
    var int_buffer: [16]u8 = undefined;
    // A slice shorter than the integer it is cut inside used to be reported
    // as the reader's buffer being too small, when the buffer of a slice is
    // the whole slice.
    const int = try encodeToBuffer(@as(u64, 0x1_0000_0000), &int_buffer);
    try std.testing.expectError(error.UnexpectedEndOfInput, decodeFromSliceLeaky(u64, null, int[0..5], .{}));
}

test "0xc1 is a SyntaxError" {
    try std.testing.expectError(error.SyntaxError, decodeFromSliceLeaky(u8, null, "\xc1", .{}));
    try std.testing.expectError(error.SyntaxError, decodeFromSliceLeaky(struct { a: u8 }, null, "\x81\xa1a\xc1", .{}));
}

test "a value of the wrong kind is UnexpectedToken" {
    try std.testing.expectError(error.UnexpectedToken, decodeFromSliceLeaky(u8, null, "\xa1a", .{}));
    try std.testing.expectError(error.UnexpectedToken, decodeFromSliceLeaky(u8, null, "\xc0", .{}));
}

test "a key that appears twice is DuplicateField" {
    const Message = struct { a: u8 };
    try std.testing.expectError(error.DuplicateField, decodeFromSliceLeaky(Message, null, "\x82\xa1a\x01\xa1a\x02", .{}));
}

test "nesting deeper than max_depth is DepthLimitExceeded" {
    const Node = struct { next: ?*@This() = null };
    const link = "\x81\xa4next";
    var buffer: [max_depth * link.len + 1]u8 = undefined;
    for (0..max_depth) |i| @memcpy(buffer[i * link.len ..][0..link.len], link);
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    // max_depth + 1 nodes, the innermost an empty map.
    buffer[buffer.len - 1] = 0x80;
    try std.testing.expectError(error.DepthLimitExceeded, decodeFromSliceLeaky(Node, arena.allocator(), &buffer, .{}));

    // max_depth nodes.
    const fits = buffer[0 .. (max_depth - 1) * link.len + 1];
    fits[fits.len - 1] = 0x80;
    _ = try decodeFromSliceLeaky(Node, arena.allocator(), fits, .{});
}

test "a custom msgpackRead counts toward max_depth" {
    const Nested = struct {
        levels: u32,

        pub fn msgpackRead(u: Unpacker) anyerror!@This() {
            if (try u.readMapHeader(u32) == 0) return .{ .levels = 1 };
            _ = try u.readInt(u8);
            const inner = try u.read(@This());
            return .{ .levels = inner.levels + 1 };
        }
    };
    // {0: {0: ... {}}}, max_depth + 1 maps, read one per msgpackRead.
    const link = "\x81\x00";
    var buffer: [max_depth * link.len + 1]u8 = undefined;
    for (0..max_depth) |i| @memcpy(buffer[i * link.len ..][0..link.len], link);
    buffer[buffer.len - 1] = 0x80;
    var reader = std.Io.Reader.fixed(&buffer);
    try std.testing.expectError(error.DepthLimitExceeded, unpackAny(&reader, NoAllocator.allocator(), Nested));

    reader = std.Io.Reader.fixed(buffer[link.len..]);
    try std.testing.expectEqual(max_depth, (try unpackAny(&reader, NoAllocator.allocator(), Nested)).levels);
}

test "a skipped value counts toward max_depth" {
    const Message = struct {
        pub fn msgpackFormat() StructFormat {
            return .{ .as_map = .{ .key = .field_name, .skip_unknown_fields = true } };
        }
    };
    // {"x": [[...[nil]...]]}, with max_depth arrays inside the map.
    var buffer: [3 + max_depth + 1]u8 = undefined;
    @memcpy(buffer[0..3], "\x81\xa1x");
    @memset(buffer[3..], 0x91);
    buffer[buffer.len - 1] = 0xc0;
    try std.testing.expectError(error.DepthLimitExceeded, decodeFromSliceLeaky(Message, null, &buffer, .{}));

    // One array fewer.
    buffer[buffer.len - 2] = 0xc0;
    _ = try decodeFromSliceLeaky(Message, null, buffer[0 .. buffer.len - 1], .{});
}

test "bytes after the message are TrailingData unless allow_trailing_data is set" {
    const Message = struct { a: u8 };
    // {"a": 1}, then one more byte.
    const data = "\x81\xa1a\x01\x02";

    try std.testing.expectError(error.TrailingData, decodeFromSliceLeaky(Message, null, data, .{}));
    try std.testing.expectError(error.TrailingData, decodeFromSlice(Message, std.testing.allocator, data, .{}));
    var reader = std.Io.Reader.fixed(data);
    try std.testing.expectError(error.TrailingData, decodeLeaky(Message, null, &reader, .{}));

    const value = try decodeFromSliceLeaky(Message, null, data, .{ .allow_trailing_data = true });
    try std.testing.expectEqual(1, value.a);
    reader = std.Io.Reader.fixed(data);
    _ = try decodeLeaky(Message, null, &reader, .{ .allow_trailing_data = true });
    // The reader is left right after the message.
    try std.testing.expectEqual(2, try decodeLeaky(u8, null, &reader, .{}));
}

test "TrailingData through a reader that reads nothing before the trailing byte" {
    const Gappy = struct {
        reader: std.Io.Reader,
        data: []const u8,
        pos: usize = 0,
        gap_done: bool = false,

        fn stream(r: *std.Io.Reader, w: *std.Io.Writer, limit: std.Io.Limit) std.Io.Reader.StreamError!usize {
            const self: *@This() = @fieldParentPtr("reader", r);
            if (self.pos == self.data.len) return error.EndOfStream;
            // After the message, one read that produces nothing.
            if (self.pos == self.data.len - 1 and !self.gap_done) {
                self.gap_done = true;
                return 0;
            }
            if (!limit.nonzero()) return 0;
            try w.writeByte(self.data[self.pos]);
            self.pos += 1;
            return 1;
        }
    };
    var buffer: [8]u8 = undefined;
    // {"a": 1}, then one more byte.
    var gappy: Gappy = .{
        .reader = .{ .vtable = &.{ .stream = Gappy.stream }, .buffer = &buffer, .seek = 0, .end = 0 },
        .data = "\x81\xa1a\x01\x02",
    };
    try std.testing.expectError(error.TrailingData, decodeLeaky(struct { a: u8 }, null, &gappy.reader, .{}));
}

test "a reader that fails is ReadFailed, not a malformed message" {
    var buffer: [16]u8 = undefined;
    var reader: std.Io.Reader = .{ .vtable = std.Io.Reader.failing.vtable, .buffer = &buffer, .seek = 0, .end = 0 };
    try std.testing.expectError(error.ReadFailed, decodeLeaky(u32, null, &reader, .{}));
}

test "reading a sequence of messages: a clean end, and a message cut short" {
    const Message = struct { a: u8 };
    // Two whole messages, then the first two bytes of a third.
    const stream = "\x81\xa1a\x01\x81\xa1a\x02\x81\xa1";

    for ([_][]const u8{ stream[0..8], stream }) |data| {
        var reader = std.Io.Reader.fixed(data);
        var count: usize = 0;
        const result: anyerror!void = while (true) {
            // Nothing left before a message begins: the sequence is over.
            _ = reader.peekByte() catch |err| switch (err) {
                error.EndOfStream => break {},
                else => |e| break e,
            };
            // From here a message has begun, and has to be all there.
            _ = decodeLeaky(Message, null, &reader, .{ .allow_trailing_data = true }) catch |err| break err;
            count += 1;
        };
        try std.testing.expectEqual(2, count);
        if (data.len == 8) {
            try result;
        } else {
            try std.testing.expectError(error.UnexpectedEndOfInput, result);
        }
    }
}

test "decode a recursive type" {
    const Node = struct {
        value: u32,
        next: ?*@This() = null,
    };
    var tail: Node = .{ .value = 2 };
    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try encode(Node{ .value = 1, .next = &tail }, &aw.writer);

    const decoded = try decodeFromSlice(Node, std.testing.allocator, aw.written(), .{});
    defer decoded.deinit();
    try std.testing.expectEqual(1, decoded.value.value);
    try std.testing.expectEqual(2, decoded.value.next.?.value);
    try std.testing.expectEqual(null, decoded.value.next.?.next);
}

test "decode from a streaming reader whose buffer holds the largest value" {
    const Numeric = struct { id: u64, seq: i32, ratio: f64, ok: bool };
    const value = Numeric{ .id = 0xdead_beef_cafe_1234, .seq = -4242, .ratio = 3.14159, .ok = true };

    var encoded: [64]u8 = undefined;
    const bytes = try encodeToBuffer(value, &encoded);

    // 8 bytes is the largest fixed-size payload (u64/f64), and every field name
    // here is a fixstr short enough to fit alongside its header.
    for ([_]usize{ 8, 9, 16, 64 }) |buffer_len| {
        var buffer: [64]u8 = undefined;
        var trickle = TrickleReader.init(buffer[0..buffer_len], bytes);
        const decoded = try decodeLeaky(Numeric, std.testing.allocator, &trickle.reader, .{});
        try std.testing.expectEqualDeep(value, decoded);
    }
}

test "decode numbers from a streaming reader whose buffer is smaller than them" {
    const Numeric = struct {
        id: u64,
        seq: i32,
        ratio: f64,
        ok: bool,

        pub fn msgpackFormat() StructFormat {
            return .{ .as_array = .{} };
        }
    };
    const value = Numeric{ .id = 0xdead_beef_cafe_1234, .seq = -4242, .ratio = 3.14159, .ok = true };

    var encoded: [64]u8 = undefined;
    const bytes = try encodeToBuffer(value, &encoded);

    // The u64 and f64 payloads are 8 bytes, more than any of these buffers.
    for ([_]usize{ 1, 2, 4, 7 }) |buffer_len| {
        var buffer: [8]u8 = undefined;
        var trickle = TrickleReader.init(buffer[0..buffer_len], bytes);
        const decoded = try decodeLeaky(Numeric, std.testing.allocator, &trickle.reader, .{});
        try std.testing.expectEqualDeep(value, decoded);
    }
}

test "decode a key too long for the reader buffer errors, never panics" {
    // 33 characters, so the key is a str8 rather than a fixstr.
    const LongKey = struct {
        this_field_name_is_longer_than_32: u8,
    };
    const value = LongKey{ .this_field_name_is_longer_than_32 = 7 };

    var encoded: [64]u8 = undefined;
    const bytes = try encodeToBuffer(value, &encoded);

    {
        var buffer: [16]u8 = undefined;
        var trickle = TrickleReader.init(&buffer, bytes);
        try std.testing.expectError(
            error.ReaderBufferTooSmall,
            decodeLeaky(LongKey, std.testing.allocator, &trickle.reader, .{}),
        );
    }

    {
        var buffer: [64]u8 = undefined;
        var trickle = TrickleReader.init(&buffer, bytes);
        const decoded = try decodeLeaky(LongKey, std.testing.allocator, &trickle.reader, .{});
        try std.testing.expectEqualDeep(value, decoded);
    }
}

test "decode a string value larger than the reader buffer" {
    // String *values* are copied out rather than borrowed, so unlike map keys
    // they have no size limit relative to the reader's buffer. This drives
    // `readSliceShort`, which hands the reader the caller's destination rather
    // than asking it to buffer.
    const Msg = struct { s: []const u8 };
    const long = &@as([200]u8, @splat('a'));
    const value = Msg{ .s = long };

    var encoded: [256]u8 = undefined;
    const bytes = try encodeToBuffer(value, &encoded);

    for ([_]usize{ 16, 33, 64 }) |buffer_len| {
        var buffer: [64]u8 = undefined;
        var trickle = TrickleReader.init(buffer[0..buffer_len], bytes);
        const decoded = try decodeLeaky(Msg, std.testing.allocator, &trickle.reader, .{});
        defer std.testing.allocator.free(decoded.s);
        try std.testing.expectEqualStrings(long, decoded.s);
    }
}

test "skip a value larger than the reader buffer" {
    // Exercises the reader's `discard`, which now comes from the std default
    // built on `stream`. With `discard` stubbed out this returned
    // `error.EndOfStream` even though the bytes were available.
    var encoded: [512]u8 = undefined;
    var writer = std.Io.Writer.fixed(&encoded);
    try packString(&writer, &@as([200]u8, @splat('a')));
    try packInt(&writer, u8, 42);
    const bytes = writer.buffered();

    var buffer: [16]u8 = undefined;
    var trickle = TrickleReader.init(&buffer, bytes);

    try skipAny(&trickle.reader);
    // The skip must land exactly on the next value, not past it or short of it.
    try std.testing.expectEqual(@as(u8, 42), try unpackInt(&trickle.reader, u8));
}

/// A writer that moves everything out of its buffer on every drain. With a
/// buffer smaller than the values written to it, the encoder has to take the
/// paths for when a value does not fit, which a large `Writer.fixed` never does.
const DrainingWriter = struct {
    allocator: Allocator,
    out: std.ArrayList(u8) = .empty,
    writer: std.Io.Writer,

    fn init(allocator: Allocator, buffer: []u8) DrainingWriter {
        return .{
            .allocator = allocator,
            .writer = .{ .vtable = &.{ .drain = drain }, .buffer = buffer },
        };
    }

    fn deinit(self: *DrainingWriter) void {
        self.out.deinit(self.allocator);
    }

    fn drain(w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
        const self: *DrainingWriter = @fieldParentPtr("writer", w);
        self.out.appendSlice(self.allocator, w.buffered()) catch return error.WriteFailed;
        w.end = 0;
        var n: usize = 0;
        for (data[0 .. data.len - 1]) |bytes| {
            self.out.appendSlice(self.allocator, bytes) catch return error.WriteFailed;
            n += bytes.len;
        }
        const pattern = data[data.len - 1];
        for (0..splat) |_| {
            self.out.appendSlice(self.allocator, pattern) catch return error.WriteFailed;
            n += pattern.len;
        }
        return n;
    }
};

test "encode through a writer whose buffer is smaller than a value" {
    const Inner = struct { flag: bool, ratio: f32 };
    const Record = struct {
        none: ?u8,
        yes: bool,
        fix: u8,
        neg: i8,
        u_8: u8,
        u_16: u16,
        u_32: u32,
        u_64: u64,
        i_16: i16,
        i_64: i64,
        f_64: f64,
        short: []const u8,
        long: []const u8,
        list: []const u32,
        inner: Inner,
    };
    const value = Record{
        .none = null,
        .yes = true,
        .fix = 7,
        .neg = -3,
        .u_8 = 200,
        .u_16 = 0xbeef,
        .u_32 = 0xdead_beef,
        .u_64 = 0xdead_beef_cafe_1234,
        .i_16 = -1000,
        .i_64 = -0x1234_5678_9abc,
        .f_64 = 3.14159,
        .short = "hi",
        .long = "a string that is longer than thirty one bytes",
        .list = &.{ 1, 300, 70000 },
        .inner = .{ .flag = false, .ratio = 0.5 },
    };

    var encoded: [512]u8 = undefined;
    const expected = try encodeToBuffer(value, &encoded);

    for (1..12) |buffer_len| {
        var buffer: [12]u8 = undefined;
        var draining = DrainingWriter.init(std.testing.allocator, buffer[0..buffer_len]);
        defer draining.deinit();
        try encode(value, &draining.writer);
        try draining.writer.flush();
        try std.testing.expectEqualSlices(u8, expected, draining.out.items);
    }
}

test "encode/decode" {
    const Message = struct {
        name: []const u8,
        age: u8,
    };

    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();

    try encode(Message{
        .name = "John",
        .age = 20,
    }, &aw.writer);

    const decoded = try decodeFromSlice(Message, std.testing.allocator, aw.written(), .{});
    defer decoded.deinit();

    try std.testing.expectEqualStrings("John", decoded.value.name);
    try std.testing.expectEqual(20, decoded.value.age);
}

test "encode/decode enum" {
    const Status = enum(u8) { pending = 1, active = 2, inactive = 3 };
    const PlainEnum = enum { foo, bar, baz };

    // Test enum(u8)
    {
        var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
        defer aw.deinit();

        try encode(Status.active, &aw.writer);

        const decoded = try decodeFromSlice(Status, std.testing.allocator, aw.written(), .{});
        defer decoded.deinit();

        try std.testing.expectEqual(Status.active, decoded.value);
    }

    // Test plain enum
    {
        var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
        defer aw.deinit();

        try encode(PlainEnum.bar, &aw.writer);

        const decoded = try decodeFromSlice(PlainEnum, std.testing.allocator, aw.written(), .{});
        defer decoded.deinit();

        try std.testing.expectEqual(PlainEnum.bar, decoded.value);
    }

    // Test optional enum with null
    {
        var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
        defer aw.deinit();

        try encode(@as(?Status, null), &aw.writer);

        const decoded = try decodeFromSlice(?Status, std.testing.allocator, aw.written(), .{});
        defer decoded.deinit();

        try std.testing.expectEqual(@as(?Status, null), decoded.value);
    }

    // Test optional enum with value
    {
        var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
        defer aw.deinit();

        try encode(@as(?Status, .pending), &aw.writer);

        const decoded = try decodeFromSlice(?Status, std.testing.allocator, aw.written(), .{});
        defer decoded.deinit();

        try std.testing.expectEqual(@as(?Status, .pending), decoded.value);
    }
}

test "unpacker readBinary reads bin8" {
    const packed_bin_abc = [_]u8{ 0xc4, 0x03, 0x61, 0x62, 0x63 };
    var reader = std.Io.Reader.fixed(&packed_bin_abc);
    const value = try unpacker(&reader, std.testing.allocator).readBinary();
    defer std.testing.allocator.free(value);
    try std.testing.expectEqualSlices(u8, "abc", value);
}

test "unpacker readArray takes the element type" {
    // `refAllDecls` does not instantiate generic functions, so a signature
    // mismatch here stays invisible until something actually calls it.
    const packed_u32_array = [_]u8{ 0x93, 0x01, 0x02, 0x03 };
    var reader = std.Io.Reader.fixed(&packed_u32_array);
    const value = try unpacker(&reader, std.testing.allocator).readArray(u32);
    defer std.testing.allocator.free(value);
    try std.testing.expectEqualSlices(u32, &[_]u32{ 1, 2, 3 }, value);
}

test "custom msgpackWrite/msgpackRead using writeArray and readArray" {
    // The "completely custom format" example from README.md, verbatim.
    const Message = struct {
        items: []u32,

        pub fn msgpackWrite(self: @This(), p: anytype) !void {
            try p.writeArray(u32, self.items);
        }

        pub fn msgpackRead(u: anytype) !@This() {
            const items = try u.readArray(u32);
            return .{ .items = items };
        }
    };

    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();

    var items = [_]u32{ 1, 2, 3 };
    try encode(Message{ .items = &items }, &aw.writer);

    const decoded = try decodeFromSlice(Message, std.testing.allocator, aw.written(), .{});
    defer decoded.deinit();

    try std.testing.expectEqualSlices(u32, &items, decoded.value.items);
}

test "unpacker readUnion" {
    // `refAllDecls` does not instantiate generic functions, so a signature
    // mismatch here stays invisible until something actually calls it.
    const Choice = union(enum) { a: u8, b: u16 };

    const packed_union_a = [_]u8{ 0x81, 0xa1, 'a', 0x01 };
    var reader = std.Io.Reader.fixed(&packed_union_a);
    try std.testing.expectEqual(
        Choice{ .a = 1 },
        try unpacker(&reader, std.testing.allocator).readUnion(Choice),
    );

    // An optional union is expressed by asking for `?Choice`, which
    // `unpackUnion` already handles.
    const packed_null_union = [_]u8{0xc0};
    var null_reader = std.Io.Reader.fixed(&packed_null_union);
    try std.testing.expectEqual(
        @as(?Choice, null),
        try unpacker(&null_reader, std.testing.allocator).readUnion(?Choice),
    );
}

// -- Packer/Unpacker smoke coverage ------------------------------------------
//
// Zig only analyses a generic function when something instantiates it, and
// `refAllDecls` does not instantiate generics. A `Packer` or `Unpacker` method
// that no test calls is therefore never type-checked, however wrong it is.
// That is how `readArray` and `readUnion` shipped with signatures that could
// not compile against any type argument, and how `skipAny` nearly shipped
// having never been analysed at all.
//
// The tests below call every method once with concrete types. `assertCovered`
// then fails the build if a method exists that the list does not name, so a
// newly added method cannot quietly go unexercised.

fn assertCovered(comptime T: type, comptime covered: []const []const u8) void {
    comptime {
        for (compat.declNames(T)) |decl_name| {
            if (@typeInfo(@TypeOf(@field(T, decl_name))) != .@"fn") continue;
            for (covered) |name| {
                if (std.mem.eql(u8, name, decl_name)) break;
            } else {
                @compileError(@typeName(T) ++ "." ++ decl_name ++
                    " is not exercised by the smoke test; add a call for it");
            }
        }
    }
}

const SmokeStruct = struct { a: u8 };
const SmokeUnion = union(enum) { a: u8 };
const SmokeEnum = enum(u8) { a = 1 };

test "smoke: every Packer method is instantiated and called" {
    assertCovered(Packer, &.{
        "init",        "writeNull",         "writeBool",   "writeInt",
        "writeFloat",  "writeStringHeader", "writeString", "writeBinaryHeader",
        "writeBinary", "writeArrayHeader",  "writeArray",  "writeMapHeader",
        "writeMap",    "writeStruct",       "writeUnion",  "writeEnum",
        "writeExt",    "write",
    });

    var buffer: [256]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    const p = packer(&writer);

    try p.writeNull();
    try p.writeBool(true);
    try p.writeInt(@as(u32, 1));
    try p.writeFloat(@as(f64, 1.5));
    try p.writeStringHeader(3);
    try p.writeString("abc");
    try p.writeBinaryHeader(3);
    try p.writeBinary("abc");
    try p.writeArrayHeader(1);
    try p.writeArray(u32, &[_]u32{1});
    try p.writeMapHeader(1);
    try p.writeStruct(SmokeStruct{ .a = 1 });
    try p.writeUnion(SmokeUnion{ .a = 1 });
    try p.writeEnum(SmokeEnum.a);
    try p.writeExt(.{ .type = 1, .data = "ab" });
    try p.write(@as(u8, 1));

    var map: std.AutoHashMap(u8, u8) = .init(std.testing.allocator);
    defer map.deinit();
    try map.put(1, 2);
    try p.writeMap(map);

    try std.testing.expect(writer.buffered().len > 0);
}

test "smoke: every Unpacker method is instantiated and called" {
    assertCovered(Unpacker, &.{
        "init",             "readNull",         "readBool",       "readInt",
        "readFloat",        "readStringHeader", "readString",     "readStringInto",
        "readBinaryHeader", "readBinary",       "readBinaryInto", "readArray",
        "readArrayInto",    "readMapHeader",    "readMap",        "readMapInto",
        "readStruct",       "readUnion",        "readEnum",       "readExt",
        "readArrayHeader",  "peek",             "read",
    });

    const alloc = std.testing.allocator;

    // Each method gets its own reader holding exactly the bytes it expects, so
    // a failure points at one method rather than a shared cursor.
    {
        var r = std.Io.Reader.fixed(&[_]u8{0xc0});
        try unpacker(&r, alloc).readNull();
    }
    {
        var r = std.Io.Reader.fixed(&[_]u8{ 0xd5, 0x01, 'a', 'b' });
        const ext = try unpacker(&r, alloc).readExt();
        defer alloc.free(ext.data);
        try std.testing.expectEqual(@as(i8, 1), ext.type);
        try std.testing.expectEqualStrings("ab", ext.data);
    }
    {
        var r = std.Io.Reader.fixed(&[_]u8{0x93});
        try std.testing.expectEqual(Kind.array, try unpacker(&r, alloc).peek());
        try std.testing.expectEqual(1, r.bufferedLen());
        try std.testing.expectEqual(@as(u32, 3), try unpacker(&r, alloc).readArrayHeader(u32));
    }
    {
        var r = std.Io.Reader.fixed(&[_]u8{0xc3});
        try std.testing.expectEqual(true, try unpacker(&r, alloc).readBool(bool));
    }
    {
        var r = std.Io.Reader.fixed(&[_]u8{0x2a});
        try std.testing.expectEqual(@as(u32, 42), try unpacker(&r, alloc).readInt(u32));
    }
    {
        var r = std.Io.Reader.fixed(&[_]u8{ 0xcb, 0x3f, 0xf8, 0, 0, 0, 0, 0, 0 });
        try std.testing.expectEqual(@as(f64, 1.5), try unpacker(&r, alloc).readFloat(f64));
    }
    {
        var r = std.Io.Reader.fixed(&[_]u8{ 0xa3, 'a', 'b', 'c' });
        try std.testing.expectEqual(@as(u32, 3), try unpacker(&r, alloc).readStringHeader(u32));
    }
    {
        var r = std.Io.Reader.fixed(&[_]u8{ 0xa3, 'a', 'b', 'c' });
        const s = try unpacker(&r, alloc).readString();
        defer alloc.free(s);
        try std.testing.expectEqualStrings("abc", s);
    }
    {
        var r = std.Io.Reader.fixed(&[_]u8{ 0xa3, 'a', 'b', 'c' });
        var buf: [8]u8 = undefined;
        try std.testing.expectEqualStrings("abc", try unpacker(&r, alloc).readStringInto(&buf));
    }
    {
        var r = std.Io.Reader.fixed(&[_]u8{ 0xc4, 0x03, 'a', 'b', 'c' });
        try std.testing.expectEqual(@as(u32, 3), try unpacker(&r, alloc).readBinaryHeader(u32));
    }
    {
        var r = std.Io.Reader.fixed(&[_]u8{ 0xc4, 0x03, 'a', 'b', 'c' });
        const b = try unpacker(&r, alloc).readBinary();
        defer alloc.free(b);
        try std.testing.expectEqualSlices(u8, "abc", b);
    }
    {
        var r = std.Io.Reader.fixed(&[_]u8{ 0xc4, 0x03, 'a', 'b', 'c' });
        var buf: [8]u8 = undefined;
        try std.testing.expectEqualSlices(u8, "abc", try unpacker(&r, alloc).readBinaryInto(&buf));
    }
    {
        var r = std.Io.Reader.fixed(&[_]u8{ 0x93, 0x01, 0x02, 0x03 });
        const a = try unpacker(&r, alloc).readArray(u32);
        defer alloc.free(a);
        try std.testing.expectEqualSlices(u32, &[_]u32{ 1, 2, 3 }, a);
    }
    {
        var r = std.Io.Reader.fixed(&[_]u8{ 0x93, 0x01, 0x02, 0x03 });
        var buf: [8]u32 = undefined;
        const a = try unpacker(&r, alloc).readArrayInto(u32, &buf);
        try std.testing.expectEqualSlices(u32, &[_]u32{ 1, 2, 3 }, a);
    }
    {
        var r = std.Io.Reader.fixed(&[_]u8{0x81});
        try std.testing.expectEqual(@as(u32, 1), try unpacker(&r, alloc).readMapHeader(u32));
    }
    {
        var r = std.Io.Reader.fixed(&[_]u8{ 0x81, 0x01, 0x02 });
        var m = try unpacker(&r, alloc).readMap(std.AutoHashMap(u8, u8));
        defer m.deinit();
        try std.testing.expectEqual(@as(?u8, 2), m.get(1));
    }
    {
        var r = std.Io.Reader.fixed(&[_]u8{ 0x81, 0x01, 0x02 });
        var m: std.AutoHashMap(u8, u8) = .init(alloc);
        defer m.deinit();
        try unpacker(&r, alloc).readMapInto(&m);
        try std.testing.expectEqual(@as(?u8, 2), m.get(1));
    }
    {
        var r = std.Io.Reader.fixed(&[_]u8{ 0x81, 0xa1, 'a', 0x07 });
        try std.testing.expectEqual(SmokeStruct{ .a = 7 }, try unpacker(&r, alloc).readStruct(SmokeStruct));
    }
    {
        var r = std.Io.Reader.fixed(&[_]u8{ 0x81, 0xa1, 'a', 0x07 });
        try std.testing.expectEqual(SmokeUnion{ .a = 7 }, try unpacker(&r, alloc).readUnion(SmokeUnion));
    }
    {
        var r = std.Io.Reader.fixed(&[_]u8{0x01});
        try std.testing.expectEqual(SmokeEnum.a, try unpacker(&r, alloc).readEnum(SmokeEnum));
    }
    {
        var r = std.Io.Reader.fixed(&[_]u8{0x2a});
        try std.testing.expectEqual(@as(u8, 42), try unpacker(&r, alloc).read(u8));
    }
}

/// Counts what is allocated, and fails any single allocation larger than
/// `max`, so a test can tell an allocation sized by a lying header from one
/// sized by real input.
const CountingAllocator = struct {
    child: Allocator,
    max: usize = std.math.maxInt(usize),
    total: usize = 0,

    fn allocator(self: *CountingAllocator) Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *CountingAllocator = @ptrCast(@alignCast(ctx));
        if (len > self.max) return null;
        self.total += len;
        return self.child.rawAlloc(len, alignment, ret_addr);
    }

    fn resize(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
        const self: *CountingAllocator = @ptrCast(@alignCast(ctx));
        if (new_len > self.max) return false;
        if (!self.child.rawResize(memory, alignment, new_len, ret_addr)) return false;
        self.total += new_len -| memory.len;
        return true;
    }

    fn remap(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        const self: *CountingAllocator = @ptrCast(@alignCast(ctx));
        if (new_len > self.max) return null;
        const ptr = self.child.rawRemap(memory, alignment, new_len, ret_addr) orelse return null;
        self.total += new_len -| memory.len;
        return ptr;
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        const self: *CountingAllocator = @ptrCast(@alignCast(ctx));
        self.child.rawFree(memory, alignment, ret_addr);
    }
};

const LyingMap = struct {
    map: std.AutoHashMapUnmanaged(u32, u32),

    pub fn msgpackRead(u: anytype) !LyingMap {
        return .{ .map = try u.readMap(std.AutoHashMapUnmanaged(u32, u32)) };
    }
};

const Bytes = struct {
    data: []const u8,

    pub fn msgpackRead(u: anytype) !Bytes {
        return .{ .data = try u.readBinary() };
    }
};

/// A tree whose children are read through `readArray`, so every level is
/// an allocation sized by a header.
const Tree = struct {
    children: []const Tree,

    // Recursive, so the error set has to be spelled out.
    pub fn msgpackRead(u: anytype) anyerror!Tree {
        return .{ .children = try u.readArray(Tree) };
    }
};

fn expectDecodeError(comptime T: type, expected: anyerror, input: []const u8, max_prealloc_size: usize) !void {
    var arena: ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const options: DecodeOptions = .{ .max_prealloc_size = max_prealloc_size };

    var counting: CountingAllocator = .{ .child = arena.allocator(), .max = 4096 };
    try std.testing.expectError(expected, decodeFromSliceLeaky(T, counting.allocator(), input, options));
    try std.testing.expect(counting.total <= 4096);

    counting.total = 0;
    var buf: [16]u8 = undefined;
    var trickle = TrickleReader.init(&buf, input);
    try std.testing.expectError(expected, decodeLeaky(T, counting.allocator(), &trickle.reader, options));
    try std.testing.expect(counting.total <= 4096);
}

test "a length in the input is not trusted past max_prealloc_size" {
    // Each claims gigabytes in five bytes.
    try expectDecodeError([]const u8, error.UnexpectedEndOfInput, "\xdb\xff\xff\xff\xff", 1024);
    try expectDecodeError(Bytes, error.UnexpectedEndOfInput, "\xc6\x7f\xff\xff\xff", 1024);
    try expectDecodeError([]const u64, error.UnexpectedEndOfInput, "\xdd\x10\x00\x00\x00", 1024);
    try expectDecodeError(LyingMap, error.UnexpectedEndOfInput, "\xdf\x10\x00\x00\x00", 1024);
    try expectDecodeError(struct { name: []const u8 }, error.UnexpectedEndOfInput, "\x81\xa4name\xdb\xff\xff\xff\xff", 1024);
}

test "nested lengths each preallocate at most max_prealloc_size" {
    // Every level claims 4096 children, 64 KiB of slices, and the first child
    // is the next level. 64 levels would preallocate 4 MiB if trusted.
    var input: [5 * 64]u8 = undefined;
    for (0..64) |i| @memcpy(input[i * 5 ..][0..5], "\xdd\x00\x00\x10\x00");

    var arena: ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var counting: CountingAllocator = .{ .child = arena.allocator() };
    var reader: std.Io.Reader = .fixed(&input);
    var u = unpacker(&reader, counting.allocator());
    u.max_prealloc_size = 1024;
    try std.testing.expectError(error.EndOfStream, u.read(Tree));
    try std.testing.expect(counting.total <= 64 * 1024);
}

test "values past max_prealloc_size decode as they arrive" {
    var text: [3000]u8 = undefined;
    for (&text, 0..) |*c, i| c.* = @intCast('a' + i % 26);
    var numbers: [500]u64 = undefined;
    for (&numbers, 0..) |*n, i| n.* = i * 1_000_003;

    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try encode(.{ .text = @as([]const u8, &text), .numbers = @as([]const u64, &numbers) }, &out.writer);

    const Decoded2 = struct { text: []const u8, numbers: []const u64 };
    for ([_]usize{ 0, 100, default_max_prealloc_size }) |limit| {
        var arena: ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        const options: DecodeOptions = .{ .max_prealloc_size = limit };

        const from_slice = try decodeFromSliceLeaky(Decoded2, arena.allocator(), out.written(), options);
        try std.testing.expectEqualSlices(u8, &text, from_slice.text);
        try std.testing.expectEqualSlices(u64, &numbers, from_slice.numbers);

        var buf: [16]u8 = undefined;
        var trickle = TrickleReader.init(&buf, out.written());
        const from_stream = try decodeLeaky(Decoded2, arena.allocator(), &trickle.reader, options);
        try std.testing.expectEqualSlices(u8, &text, from_stream.text);
        try std.testing.expectEqualSlices(u64, &numbers, from_stream.numbers);
    }
}

test "a map past max_prealloc_size decodes as it arrives" {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try out.writer.writeAll("\xde\x01\x2c"); // map of 300
    for (0..300) |i| {
        try encode(@as(u32, @intCast(i)), &out.writer);
        try encode(@as(u32, @intCast(i * 7)), &out.writer);
    }

    var arena: ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var buf: [16]u8 = undefined;
    var trickle = TrickleReader.init(&buf, out.written());
    const decoded = try decodeLeaky(LyingMap, arena.allocator(), &trickle.reader, .{ .max_prealloc_size = 100 });
    try std.testing.expectEqual(300, decoded.map.count());
    for (0..300) |i| try std.testing.expectEqual(@as(u32, @intCast(i * 7)), decoded.map.get(@intCast(i)).?);
}

test "zero-size items decode" {
    const items = try decodeFromSliceLeaky([]const void, std.testing.allocator, "\x92\xc0\xc0", .{});
    try std.testing.expectEqual(2, items.len);
}

test "items that take no input decode at any length" {
    const NoInput = struct {
        x: u32,
        pub fn msgpackRead(_: anytype) !@This() {
            return .{ .x = 1 };
        }
    };
    var arena: ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const few = try decodeFromSliceLeaky([]const NoInput, arena.allocator(), "\x93", .{});
    try std.testing.expectEqual(3, few.len);
    const many = try decodeFromSliceLeaky([]const NoInput, arena.allocator(), "\xdc\x01\x00", .{ .max_prealloc_size = 16 });
    try std.testing.expectEqual(256, many.len);
}

test "Value through a streaming reader at every buffer size" {
    // {"long": a string longer than the buffers, "big": 2^64-1, "f": float32,
    //  "x": ext(5, 20 bytes), "a": [true, nil, {"k": []}]}
    const long = "a string longer than any of the buffers it trickles through";
    const msg = "\x85" ++
        "\xa4long" ++ "\xd9" ++ [_]u8{long.len} ++ long ++
        "\xa3big\xcf\xff\xff\xff\xff\xff\xff\xff\xff" ++
        "\xa1f\xca\x3f\xc0\x00\x00" ++
        "\xa1x\xc7\x14\x05" ++ "0123456789abcdefghij" ++
        "\xa1a\x93\xc3\xc0\x81\xa1k\x90";
    for ([_]usize{ 1, 2, 8, 9, 64 }) |buffer_len| {
        var buffer: [64]u8 = undefined;
        var trickle = TrickleReader.init(buffer[0..buffer_len], msg);
        const decoded = try decode(Value, std.testing.allocator, &trickle.reader, .{});
        defer decoded.deinit();
        const m = decoded.value.map;
        try std.testing.expectEqualStrings(long, m.get("long").?.string);
        try std.testing.expectEqual(std.math.maxInt(u64), m.get("big").?.uint);
        try std.testing.expectEqual(@as(f32, 1.5), m.get("f").?.float32);
        try std.testing.expectEqual(@as(i8, 5), m.get("x").?.ext.type);
        try std.testing.expectEqualStrings("0123456789abcdefghij", m.get("x").?.ext.data);
        try std.testing.expectEqual(3, m.get("a").?.array.items.len);
    }
}

test "Value reads a stream of messages with allow_trailing_data" {
    var reader = std.Io.Reader.fixed("\x01\x81\xa1a\x02\x91\x03\xa1s");
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const opts: DecodeOptions = .{ .allow_trailing_data = true };

    try std.testing.expectEqual(1, (try decodeLeaky(Value, arena.allocator(), &reader, opts)).int);
    try std.testing.expectEqual(2, (try decodeLeaky(Value, arena.allocator(), &reader, opts)).map.get("a").?.int);
    try std.testing.expectEqual(3, (try decodeLeaky(Value, arena.allocator(), &reader, opts)).array.items[0].int);
    try std.testing.expectEqualStrings("s", (try decodeLeaky(Value, arena.allocator(), &reader, opts)).string);
    try std.testing.expectError(error.UnexpectedEndOfInput, decodeLeaky(Value, arena.allocator(), &reader, opts));
}

test "msgpackRead and msgpackWrite work on a union, using peek" {
    const UserRef = union(enum) {
        id: u64,
        name: []const u8,

        pub fn msgpackWrite(self: @This(), p: Packer) !void {
            switch (self) {
                .id => |id| try p.writeInt(id),
                .name => |name| try p.writeString(name),
            }
        }

        pub fn msgpackRead(u: Unpacker) !@This() {
            return switch (try u.peek()) {
                .int => .{ .id = try u.readInt(u64) },
                .string => .{ .name = try u.readString() },
                else => error.UnexpectedToken,
            };
        }
    };
    const Message = struct { from: UserRef, to: ?UserRef };

    var buffer: [64]u8 = undefined;
    const bytes = try encodeToBuffer(Message{ .from = .{ .id = 7 }, .to = .{ .name = "bob" } }, &buffer);
    try std.testing.expectEqualSlices(u8, "\x82\xa4from\x07\xa2to\xa3bob", bytes);

    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const back = try decodeFromSliceLeaky(Message, arena.allocator(), bytes, .{});
    try std.testing.expectEqual(7, back.from.id);
    try std.testing.expectEqualStrings("bob", back.to.?.name);

    // The direct entry points use the hooks too.
    {
        var w = std.Io.Writer.fixed(&buffer);
        try packer(&w).writeUnion(UserRef{ .id = 7 });
        try packUnion(&w, ?UserRef, UserRef{ .name = "x" });
        try std.testing.expectEqualSlices(u8, "\x07\xa1x", w.buffered());
        var r = std.Io.Reader.fixed(w.buffered());
        try std.testing.expectEqual(7, (try unpacker(&r, arena.allocator()).readUnion(UserRef)).id);
        try std.testing.expectEqualStrings("x", (try unpackUnion(&r, arena.allocator(), ?UserRef)).?.name);
    }

    const no_to = try decodeFromSliceLeaky(Message, arena.allocator(), "\x82\xa4from\x07\xa2to\xc0", .{});
    try std.testing.expect(no_to.to == null);
    try std.testing.expectError(error.UnexpectedToken, decodeFromSliceLeaky(Message, arena.allocator(), "\x82\xa4from\xc3\xa2to\xc0", .{}));
}

test "msgpackRead and msgpackWrite work on an enum" {
    // Written as its name in upper case, instead of the default integer.
    const Level = enum {
        low,
        high,

        pub fn msgpackWrite(self: @This(), p: Packer) !void {
            try p.writeString(switch (self) {
                .low => "LOW",
                .high => "HIGH",
            });
        }

        pub fn msgpackRead(u: Unpacker) !@This() {
            var buf: [4]u8 = undefined;
            const name = u.readStringInto(&buf) catch return error.UnexpectedToken;
            if (std.mem.eql(u8, name, "LOW")) return .low;
            if (std.mem.eql(u8, name, "HIGH")) return .high;
            return error.InvalidEnumTag;
        }
    };

    var buffer: [16]u8 = undefined;
    const bytes = try encodeToBuffer([_]Level{ .high, .low }, &buffer);
    try std.testing.expectEqualSlices(u8, "\x92\xa4HIGH\xa3LOW", bytes);
    const back = try decodeFromSliceLeaky([2]Level, null, bytes, .{});
    try std.testing.expectEqual([2]Level{ .high, .low }, back);

    // The direct entry points use the hooks too.
    var w = std.Io.Writer.fixed(&buffer);
    try packer(&w).writeEnum(Level.high);
    try packEnum(&w, ?Level, .low);
    try std.testing.expectEqualSlices(u8, "\xa4HIGH\xa3LOW", w.buffered());
    var r = std.Io.Reader.fixed(w.buffered());
    try std.testing.expectEqual(Level.high, try unpacker(&r, null).readEnum(Level));
    try std.testing.expectEqual(@as(?Level, .low), try unpackEnum(&r, ?Level));
}

test "a msgpackWrite reached through a pointer: recursion, and errors of its own" {
    // Recursion through a pointer works with an inferred error set.
    const Branch = struct {
        value: u8,
        left: ?*const @This() = null,

        pub fn msgpackWrite(self: @This(), p: Packer) !void {
            try p.writeArrayHeader(2);
            try p.writeInt(self.value);
            try p.write(self.left);
        }
    };
    const leaf: Branch = .{ .value = 2 };
    var buffer: [16]u8 = undefined;
    const bytes = try encodeToBuffer(Branch{ .value = 1, .left = &leaf }, &buffer);
    try std.testing.expectEqualSlices(u8, "\x92\x01\x92\x02\xc0", bytes);

    // A hook's own errors come out through a pointer as they do by value.
    const Checked = struct {
        value: u8,

        pub fn msgpackWrite(self: @This(), p: Packer) !void {
            if (self.value == 0) return error.Invalid;
            try p.writeInt(self.value);
        }
    };
    const Holder = struct { checked: Checked };
    const bad: Checked = .{ .value = 0 };
    const holder: Holder = .{ .checked = bad };
    try std.testing.expectError(error.Invalid, encodeToBuffer(&bad, &buffer));
    try std.testing.expectError(error.Invalid, encodeToBuffer(&holder, &buffer));
}

test "an Ext field is written as a MessagePack ext" {
    const Message = struct { at: Ext, note: ?Ext = null };
    var buffer: [32]u8 = undefined;
    const bytes = try encodeToBuffer(Message{ .at = .{ .type = -1, .data = "\x00\x00\x00\x01" } }, &buffer);
    try std.testing.expectEqualSlices(u8, "\x81\xa2at\xd6\xff\x00\x00\x00\x01", bytes);

    const decoded = try decodeFromSlice(Message, std.testing.allocator, bytes, .{});
    defer decoded.deinit();
    try std.testing.expectEqual(@as(i8, -1), decoded.value.at.type);
    try std.testing.expectEqualSlices(u8, "\x00\x00\x00\x01", decoded.value.at.data);
    try std.testing.expect(decoded.value.note == null);
}
