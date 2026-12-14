# Zig library for working with msgpack messages

This is a Zig library for encoding/decoding [msgpack](https://msgpack.org/) messages based on static types.

You can define a struct type and then serialize it using a stable binary format that is readable with any
language that supports msgpack. This is useful for data files and network APIs. You can use it like protobuf,
but with the advantage that you use Zig's type system instead of a foreign schema language.

There are multiple options on how to encode struct fields, in order to generate compact messages, see below for details.

## Installation

Requires Zig 0.16 or 0.17.

1) Add msgpack.zig as a dependency in your `build.zig.zon`:

```bash
zig fetch --save "git+https://github.com/lalinsky/msgpack.zig?ref=v0.10.0"
```

2) In your `build.zig`, add the `msgpack` module as a dependency you your program:

```zig
const msgpack = b.dependency("msgpack", .{
    .target = target,
    .optimize = optimize,
});

// the executable from your call to b.addExecutable(...)
exe.root_module.addImport("msgpack", msgpack.module("msgpack"));
```

## Usage

Basic encoding and decoding:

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

`decodeFromSlice` creates an arena of its own for the decoded value, which is what `deinit` frees.
If you are already decoding into memory you release in one go — a per-request arena, or a fixed
buffer — use `decodeFromSliceLeaky` instead. It allocates straight from the allocator you give it,
so there is nothing to deinit, and it avoids a second arena inside your own:

```zig
var arena = std.heap.ArenaAllocator.init(allocator);
defer arena.deinit();

const message = try msgpack.decodeFromSliceLeaky(Message, arena.allocator(), buffer.written(), .{});
```

`decodeLeaky` is the same for a reader.

The last argument is `msgpack.DecodeOptions`. A decode reads one message, and anything after it is
`error.TrailingData`. To read a stream of messages, pass `.{ .allow_trailing_data = true }`: the
decode stops after the message and leaves the reader there, so the next decode reads the next one.
In a loop, reuse one arena and `reset(.retain_capacity)` between messages; the arena then stops
going back to its backing allocator entirely.

A string, binary, array or map is allocated whole as soon as its length is read, as long as it
needs at most `max_prealloc_size` bytes, 64 KiB by default. A larger one grows as its data
arrives instead, so a short message claiming a huge value cannot make the decode allocate it.
Strings and binary already in the reader's buffer are allocated whole at any size, which covers
every string decoded from a slice. Raise the limit if your messages carry large arrays and you
would rather not have them grow.

Decoding errors take their names from `std.json` wherever it has the same case, and are the same
as [json.zig](https://github.com/lalinsky/json.zig)'s, so code handling both formats can treat them
alike: `error.SyntaxError` for bytes that are not MessagePack, `error.UnexpectedToken` for a valid
value of the wrong kind for the type, `error.UnexpectedEndOfInput` for a message cut short, and so
on. `msgpack.SliceDecodeError` lists them all.

Nesting deeper than `msgpack.max_depth` (256) levels, counting the values skipped by
`skip_unknown_fields`, fails with `error.DepthLimitExceeded`, and a map that names the same field
twice fails with `error.DuplicateField`.

The encoded message will use field names as keys to encode the message. In order to generate more compact messages, you can change the format to use field indexes:

```zig
const std = @import("std");
const msgpack = @import("msgpack");

const Message = struct {
    name: []const u8,
    age: u8,

    pub fn msgpackFormat() msgpack.StructFormat {
        return .{ .as_map = .{ .key = .field_index } };
    }
};
```

Or you can also use field name prefixes:

```zig
const std = @import("std");
const msgpack = @import("msgpack");

const Message = struct {
    name: []const u8,
    age: u8,

    pub fn msgpackFormat() msgpack.StructFormat {
        return .{ .as_map = .{ .key = .{ .field_name_prefix = 1 } } };
    }
};
```

Both options have the disadvantage that changing the fields in the struct will have impact on the encoded message, so you need to be careful about backwards compatibility.
You can also use custom protobuf-like field keys, so that renaming or reordering fields does not change the encoded message:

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

Stable keys alone are not enough to read messages from a *newer* encoder, though: by default a key
that matches no field is an error. Set `skip_unknown_fields` to step over those entries instead, so
adding a field on the producer does not break existing consumers:

```zig
const Message = struct {
    name: []const u8,
    age: u8,

    pub fn msgpackFormat() msgpack.StructFormat {
        return .{ .as_map = .{ .key = .custom, .skip_unknown_fields = true } };
    }

    pub fn msgpackFieldKey(field: std.meta.FieldEnum(@This())) u8 {
        return switch (field) {
            .name => 1,
            .age => 2,
        };
    }
};
```

It works with every key mode, and with `.as_tagged` unions. Missing fields are already accepted
without any option, as long as they have a default value or are optional.

Or you can use a completely custom format:

```zig
const std = @import("std");
const msgpack = @import("msgpack");

const Message = struct {
    items: []u32,

    pub fn msgpackWrite(self: Message, packer: anytype) !void {
        try packer.writeArray(u32, self.items);
    }

    pub fn msgpackRead(unpacker: anytype) !Message {
        const items = try unpacker.readArray(u32);
        return Message{ .items = items };
    }
};
```


`msgpackWrite` and `msgpackRead` work on any struct, union or enum, and take over its encoding
wherever it appears: on its own, as a field, inside an optional, a slice or an array, or through
`writeUnion`, `readEnum` and the like. The one exception is the payload of an `.as_tagged` union,
whose fields are written next to the tag. For an optional, a nil is handled before your
`msgpackRead` is called. `unpacker.peek()` tells you what
kind of value comes next without consuming it, for a value that can come in more than one form:

```zig
const UserRef = union(enum) {
    id: u64,
    name: []const u8,

    pub fn msgpackWrite(self: UserRef, packer: msgpack.Packer) !void {
        switch (self) {
            .id => |id| try packer.writeInt(id),
            .name => |name| try packer.writeString(name),
        }
    }

    pub fn msgpackRead(unpacker: msgpack.Unpacker) !UserRef {
        return switch (try unpacker.peek()) {
            .int => .{ .id = try unpacker.readInt(u64) },
            .string => .{ .name = try unpacker.readString() },
            else => error.UnexpectedToken,
        };
    }
};
```

A `msgpackRead` counts as one level toward `max_depth`. One that reads its own type, directly or
through other types, has to spell out its error sets, since Zig cannot infer them for recursion:
`msgpack.UnpackError` for `msgpackRead` and `msgpack.PackError` for `msgpackWrite`. The exception
is a `msgpackWrite` whose recursion goes through a pointer, such as `next: ?*const Node`: writing a
pointer may return any error, so leave that one's error set inferred, as `!void`.

`msgpack.Value` holds a value of any shape, laid out like `std.json.Value` with MessagePack's own
kinds added: a union of `null`, `bool`, `int` (`i64`), `uint` (`u64`), `float32`, `float64`,
`string`, `binary`, `array` (`std.ArrayList(msgpack.Value)`), `map`
(`std.StringArrayHashMapUnmanaged(msgpack.Value)`) and `ext`. It can be decoded on its own, or be
one field of a struct whose other fields are fixed. An integer that fits an `i64` is an `int`
whatever its encoded width, and only one above that is a `uint`. A float32 stays a `float32` and
is written back as one. Integers are written back in their smallest encoding. Maps
keep their entries in order, and when a key appears more than once, the last value wins. Only
string keys are supported for now: a map with any other kind of key fails with
`error.UnexpectedToken`. A `Value` has no `deinit` of its own, so decode it with `decode` or into
an arena. It is an ordinary type with `msgpackRead` and `msgpackWrite`, built on the public
`Packer` and `Unpacker`, so it is also a worked example of writing one.

`msgpack.Ext` is an extension value, its type and raw data, which this library does not interpret.
A field of type `msgpack.Ext` is written as a MessagePack ext, and `packer.writeExt` and
`unpacker.readExt` read and write one by hand.
