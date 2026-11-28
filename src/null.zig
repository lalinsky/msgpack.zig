const std = @import("std");
const hdrs = @import("headers.zig");
const writeByte = @import("utils.zig").writeByte;

const isOptional = @import("utils.zig").isOptional;
const NonOptional = @import("utils.zig").NonOptional;

pub fn getNullSize() usize {
    return 1;
}

pub fn packNull(writer: *std.Io.Writer) !void {
    try writeByte(writer, hdrs.NIL);
}

/// Consumes a nil header if the next value is one, reporting whether it did and
/// leaving the reader untouched otherwise.
pub fn unpackNullIfPresent(reader: *std.Io.Reader) !bool {
    if (try reader.peekByte() == hdrs.NIL) {
        reader.toss(1);
        return true;
    }
    return false;
}

pub fn unpackNull(reader: *std.Io.Reader) !void {
    const header = try reader.takeByte();
    if (header != hdrs.NIL) return wrongHeader(header);
}

pub fn maybePackNull(writer: *std.Io.Writer, comptime T: type, value: T) !?NonOptional(T) {
    if (@typeInfo(T) == .optional) {
        if (value == null) {
            try packNull(writer);
            return null;
        } else {
            return value;
        }
    }
    return value;
}

/// Handles a header the caller's own switch did not match: nil for an
/// optional, and an error for anything else.
pub fn maybeUnpackNull(header: u8, comptime T: type) !T {
    if (isOptional(T) and header == hdrs.NIL) return null;
    return wrongHeader(header);
}

/// The error for a header that does not begin the expected kind of value.
pub fn wrongHeader(header: u8) error{ SyntaxError, UnexpectedToken } {
    if (header == hdrs.NEVER_USED) return error.SyntaxError;
    return error.UnexpectedToken;
}

const packed_null = [_]u8{0xc0};
const packed_zero = [_]u8{0x00};

test "packNull" {
    var buffer: [100]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try packNull(&writer);
    try std.testing.expectEqualSlices(u8, &packed_null, writer.buffered());
}

test "unpackNull" {
    var reader = std.Io.Reader.fixed(&packed_null);
    try unpackNull(&reader);
}

test "unpackNull: wrong data" {
    var reader = std.Io.Reader.fixed(&packed_zero);
    try std.testing.expectError(error.UnexpectedToken, unpackNull(&reader));
}

test "getMaxNullSize/getNullSize" {
    try std.testing.expectEqual(1, getNullSize());
}
