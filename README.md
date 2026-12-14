# msgpack.zig

Encode and decode [MessagePack](https://msgpack.org/) using Zig types. Define a message as a Zig
struct and use it in data files or network APIs with other languages that support MessagePack.

[Installation](#installation) · [Usage](#usage) · [Decoding options](#decoding-options) ·
[Struct encoding](#struct-encoding) · [Custom serialization](#custom-serialization) ·
[Dynamic values](#dynamic-values) · [Extension types](#extension-types)

## Installation

Requires Zig 0.16 or 0.17.

Add the latest release to `build.zig.zon`.

```bash
zig fetch --save "git+https://github.com/lalinsky/msgpack.zig?ref=v0.10.0"
```

The examples below use the current `main` API, including `DecodeOptions`. To follow them, use
`ref=main` in the fetch command.

In `build.zig`, add the `msgpack` import to your executable's root module.

```zig
const msgpack = b.dependency("msgpack", .{
    .target = target,
    .optimize = optimize,
});

exe.root_module.addImport("msgpack", msgpack.module("msgpack"));
```

## Usage

```zig
const std = @import("std");
const msgpack = @import("msgpack");

const Message = struct {
    name: []const u8,
    age: u8,
};

var buffer: std.Io.Writer.Allocating = .init(allocator);
defer buffer.deinit();

try msgpack.encode(Message{
    .name = "John",
    .age = 20,
}, &buffer.writer);

const decoded = try msgpack.decodeFromSlice(Message, allocator, buffer.written(), .{});
defer decoded.deinit();

std.debug.assert(std.mem.eql(u8, decoded.value.name, "John"));
std.debug.assert(decoded.value.age == 20);
```

### Memory ownership

`decodeFromSlice` and `decode` return a value backed by an arena. Call `deinit()` on the result
to free the arena. Use `decodeFromSliceLeaky` or `decodeLeaky` to allocate directly from an
allocator you manage, such as a per-request arena or a fixed-buffer allocator.

```zig
var arena = std.heap.ArenaAllocator.init(allocator);
defer arena.deinit();

const message = try msgpack.decodeFromSliceLeaky(Message, arena.allocator(), buffer.written(), .{});
```

## Decoding options

Pass `msgpack.DecodeOptions` as the last argument to the decode functions. Use `.{}` for the defaults.

### Streams of messages

By default, the decoder reads one message and returns `error.TrailingData` if bytes follow it.
To read consecutive messages, set `.{ .allow_trailing_data = true }` and decode repeatedly from
the same reader. With `decodeLeaky`, you can reuse an arena and call `reset(.retain_capacity)`
after processing each message to retain its allocated capacity.

### Preallocation limit

`max_prealloc_size` limits how much memory the decoder reserves up front based on a declared length.
The default is 64 KiB. Larger values grow as their data arrives, so a length header alone cannot
trigger a large allocation. The decoder allocates strings and binary payloads in full when all
their bytes are already buffered, including when decoding from a slice.

### Decoding errors

Decoding errors follow `std.json` where the cases match and share names with
[json.zig](https://github.com/lalinsky/json.zig).

- `error.SyntaxError` for invalid MessagePack bytes, such as the reserved byte `0xc1`.
- `error.UnexpectedToken` for a valid value of the wrong kind for the destination type.
- `error.UnexpectedEndOfInput` when the input ends before the decoder can finish reading a message.
- `error.DepthLimitExceeded` for nesting beyond `msgpack.max_depth` (256), including skipped values.
- `error.DuplicateField` when a map repeats a struct field.

See [`SliceDecodeError` and `DecodeError`](src/msgpack.zig) for the full error sets.

## Struct encoding

By default, structs encode as maps keyed by field name. Define `msgpackFormat` on a struct to
choose a different map key or encode the fields as a positional array with `.as_array`.

### Field indexes and name prefixes

Use zero-based field indexes as map keys. Reordering fields can change their indexes.

```zig
pub fn msgpackFormat() msgpack.StructFormat {
    return .{ .as_map = .{ .key = .field_index } };
}
```

Use `.field_name_prefix` to take up to `n` bytes from the start of each field name. Renaming fields
can change their prefixes.

```zig
pub fn msgpackFormat() msgpack.StructFormat {
    return .{ .as_map = .{ .key = .{ .field_name_prefix = 1 } } };
}
```

### Custom field keys

Assign explicit keys with `msgpackFieldKey` to preserve field identities across renames and reordering.

```zig
const std = @import("std");
const msgpack = @import("msgpack");

const Message = struct {
    name: []const u8,
    age: u8,

    pub fn msgpackFormat() msgpack.StructFormat {
        return .{ .as_map = .{ .key = .custom } };
    }

    pub fn msgpackFieldKey(field: std.meta.FieldEnum(@This())) u8 {
        return switch (field) {
            .name => 1,
            .age => 2,
        };
    }
};
```

### Unknown and missing fields

The decoder rejects unknown keys by default. Enable `skip_unknown_fields` so older decoders can read
messages with newly added fields. The option works with all struct map key modes and with
`.as_tagged` unions. Missing fields are accepted if they are optional or have a default value.

For the custom keys above, update `msgpackFormat` as follows.

```zig
pub fn msgpackFormat() msgpack.StructFormat {
    return .{ .as_map = .{ .key = .custom, .skip_unknown_fields = true } };
}
```

## Custom serialization

Define `msgpackWrite` and `msgpackRead` on a struct, union or enum to control its wire format.
This example encodes a struct as a single MessagePack array.

```zig
const msgpack = @import("msgpack");

const Message = struct {
    items: []u32,

    pub fn msgpackWrite(self: @This(), packer: msgpack.Packer) !void {
        try packer.writeArray(u32, self.items);
    }

    pub fn msgpackRead(unpacker: msgpack.Unpacker) !@This() {
        return .{ .items = try unpacker.readArray(u32) };
    }
};
```

The library calls these methods for top-level values and nested values, including fields and array
elements. It handles `nil` for optionals before calling `msgpackRead`. An `.as_tagged` union encodes
and decodes its payload field by field alongside the tag, bypassing the payload type's methods.

### Reading multiple wire formats

Use `unpacker.peek()` to see what kind of value comes next without consuming it. This example
decodes either an integer ID or a string name.

```zig
const UserRef = union(enum) {
    id: u64,
    name: []const u8,

    pub fn msgpackWrite(self: @This(), packer: msgpack.Packer) !void {
        switch (self) {
            .id => |id| try packer.writeInt(id),
            .name => |name| try packer.writeString(name),
        }
    }

    pub fn msgpackRead(unpacker: msgpack.Unpacker) !@This() {
        return switch (try unpacker.peek()) {
            .int => .{ .id = try unpacker.readInt(u64) },
            .string => .{ .name = try unpacker.readString() },
            else => error.UnexpectedToken,
        };
    }
};
```

### Recursive types

Each `msgpackRead` call counts as one level toward `max_depth`. For direct or indirect recursion,
declare `msgpack.UnpackError` on `msgpackRead` and `msgpack.PackError` on `msgpackWrite`. If the
writer recurses through a pointer such as `next: ?*const Node`, use `!void` so it can propagate
any error from writing the pointer.

## Dynamic values

Use [`msgpack.Value`](src/value.zig) when the message or one of its fields has no fixed shape.
It is a tagged union similar to `std.json.Value`, with separate variants for strings, binary data,
and extensions.

- Integers that fit in `i64` decode as `.int`. Larger integers decode as `.uint`. Encoding uses
  the smallest integer representation and preserves float width.
- Maps require string keys. They preserve insertion order and keep the last value for duplicate keys.
- Decode into an arena you manage or use `decode` or `decodeFromSlice`, whose result owns the allocations.

## Extension types

`msgpack.Ext` stores a MessagePack extension's signed type ID and raw payload. The library treats
the payload as opaque. Use `Ext` as a field type or call `packer.writeExt` and `unpacker.readExt`
directly.
