# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- `DecodeOptions`, the last argument of `decode`, `decodeLeaky`, `decodeFromSlice` and `decodeFromSliceLeaky`, with `allow_trailing_data`
- `max_depth`, 256 as in json.zig: decoding fails with `error.DepthLimitExceeded` when values nest deeper than that, including values stepped over by `skipAny` and `skip_unknown_fields`
- `DecodeOptions.max_prealloc_size`, 64 KiB by default: the largest string, binary, array or map that is allocated whole as soon as its length is read. Larger ones grow as their data arrives. `Unpacker` has the same field
- `msgpack.Value`, for a value of any shape, laid out like `std.json.Value` with MessagePack's own kinds added. It decodes and encodes like any other type, so it can also be one field of an otherwise fixed struct. Only maps with string keys are supported
- `msgpack.Ext`, an extension value kept as its type and raw data, with `Packer.writeExt`, `Unpacker.readExt`, `packExt` and `unpackExt`. A field of type `Ext` is written as a MessagePack ext
- `Unpacker.peek()`, which tells what kind of value comes next without consuming it, and `Unpacker.readArrayHeader`, the counterpart of `Packer.writeArrayHeader`
- `msgpack.UnpackError` and `msgpack.PackError`, the error sets for a `msgpackRead` or `msgpackWrite` that calls itself, other than a `msgpackWrite` that recurses through a pointer
- An integer decodes into a float, since encoders without a separate float type, such as JavaScript's, write `5.0` as the integer `5`. An integer too large for the float type decodes to infinity, as a float64 would

### Changed
- `msgpackRead` and `msgpackWrite` work on unions and enums too, not only on structs, and take over a type's encoding wherever it appears, including through `writeUnion`, `readUnion`, `writeEnum`, `readEnum`, `packUnion`, `unpackUnion`, `packEnum` and `unpackEnum`. The payload of an `.as_tagged` union is still written field by field next to the tag
- A signed integer that is zero or positive is written in the unsigned formats, which is a byte shorter from 128 on: an `i64` holding 200 is now `cc c8` instead of `d1 00 c8`. Every MessagePack decoder reads either form, this one included, but the encoded bytes change
- `decode`, `decodeLeaky`, `decodeFromSlice` and `decodeFromSliceLeaky` take a `DecodeOptions` as their last argument; pass `.{}` for the defaults
- Decoding fails with `error.TrailingData` when bytes follow the message, instead of ignoring them. Pass `.{ .allow_trailing_data = true }` to read a stream of messages
- Decoding errors are renamed to follow `std.json` and match json.zig; update any `catch` or `switch` that names them:
  - `EndOfStream` is `UnexpectedEndOfInput` when returned from `decode`, `decodeLeaky`, `decodeFromSlice` and `decodeFromSliceLeaky`
  - `InvalidFormat` is split: `SyntaxError` for bytes that are not MessagePack, such as the unassigned 0xc1, and `UnexpectedToken` for a valid value of the wrong kind for the type, such as a string where an integer belongs, or an array of the wrong length for a fixed-size array or a struct encoded as an array
  - `Null` is `UnexpectedToken`
  - `IntegerOverflow` is `Overflow`
  - `UnknownStructField` is `UnknownField`, and `MissingStructFields` is `MissingField`
  - `UnknownUnionField` is `UnknownUnionVariant`, and `InvalidTagField` is `MissingUnionTag`, which is also what an `.as_tagged` union map whose first key is not a string now fails with
  - `InvalidUnionFieldCount` is `UnknownUnionVariant` for an empty map and `UnexpectedToken` for a map with more than one entry
  - `InvalidTaggedUnionFieldCount` is `MissingUnionTag` for an empty map and `UnknownField` for a `void` variant with more entries than its tag, unless `skip_unknown_fields` is set, which now steps over them
  - A string of the wrong length for a `[N]u8` is `LengthMismatch`
  - A struct or union map, or a struct encoded as an array, with more than 65535 entries is no longer `IntegerOverflow`; its entries are read like any other, so the error is the one they cause, such as `UnexpectedToken` for an array with the wrong number of items
- A map that names the same struct field twice fails with `error.DuplicateField`, instead of the last value winning
- Encoding or decoding an `.as_tagged` union with a variant that is neither `void` nor a struct is a compile error, instead of `error.TaggedUnionUnsupportedFieldType` at runtime

### Fixed
- A length in the input was allocated in full before its data was read, so a 5-byte message claiming a 4 GB string made the decode allocate 4 GB. A length is now only trusted up to `max_prealloc_size`, and past it the value grows as its data arrives, so what a message can make the decode allocate is proportional to what it really carries, plus at most `max_prealloc_size` per level of nesting

## [0.10.0] - 2026-10-26

### Added
- Support for Zig 0.17, alongside 0.16
- Decoding fixed-size arrays (`[N]T`), which could already be encoded
- Decoding single-item pointers (`*T`, `?*T`), including recursive types; a type holding a pointer to a struct or union decodes and encodes with `anyerror`

### Changed
- Encoding writes straight into the writer's buffer when there is room, and keeps the drain path out of line, which is about 13% cheaper on a typical struct and 37% on an array of integers
- Encoding a struct is about 25% cheaper again, by telling the compiler that writing into the buffer cannot change the writer itself

### Fixed
- Decoding numbers from a streaming reader whose buffer is smaller than the number (under 8 bytes) works, instead of failing with `error.ReaderBufferTooSmall`; that error is now only for strings that have to be buffered whole, such as struct field names

## [0.9.0] - 2026-09-05

### Changed
- Decoding an optional is about 18% cheaper, by letting each type's own unpacker recognise a nil header instead of testing for one beforehand
- Decoding string and binary values copies straight out of the reader's buffer when the value is already buffered, which is 3-7% cheaper on string-heavy messages

### Removed
- `omit_nulls` and `omit_defaults` on `UnionAsMapOptions`, which were never read; a union-as-map always writes exactly one entry, so there is nothing to omit

### Fixed
- Decoding an enum whose tag names no field returns `error.InvalidEnumTag` instead of being illegal behavior; non-exhaustive enums still accept unknown tags

## [0.8.0] - 2026-09-04

### Added
- `skip_unknown_fields` option on `StructAsMapOptions` and `UnionAsTaggedOptions`, to step over map entries with no matching field instead of failing with `error.UnknownStructField`; off by default
- `skipAny`, which discards one complete msgpack value of any type from a reader

### Changed
- Faster encoding and decoding of fixed-size values, and of struct map keys, by avoiding intermediate copies

### Removed
- `sizeOfPackedArray` and `sizeOfPackedMap`, which under-reported sizes by adding the element count to the header size; the `sizeOfPackedArrayHeader` and `sizeOfPackedMapHeader` variants are correct and remain
- `Packer.getArrayHeaderSize` and `Packer.getMapHeaderSize`; call `sizeOfPackedArrayHeader` and `sizeOfPackedMapHeader` directly

### Fixed
- `Unpacker.readArray` could not be instantiated with any type; it now takes the element type, like `Packer.writeArray` and `Unpacker.readArrayInto`, so the custom format example in the README compiles
- `Unpacker.readUnion` returned `!?T` while `unpackUnion` returns `!T`, so it could not be instantiated

## [0.7.0] - 2026-04-30

### Added
- Support for Zig 0.16

### Fixed
- Binary data is now encoded with the correct `bin8`/`bin16`/`bin32` msgpack headers instead of string headers; string headers are still accepted when decoding for backwards compatibility
- Array and map header size calculation incorrectly included a non-existent `u8` size tier; arrays/maps with 16–65535 elements now correctly use the `array16`/`map16` 3-byte header
- `sizeOfPackedAny` now correctly handles optional values and propagates errors from string/array size calculations
- Custom formats (`msgpackFormat`, `msgpackFieldKey`, `msgpackRead`, `msgpackWrite`) now work correctly when the type is wrapped in an optional

## [0.6.0] - 2025-10-26

### Changed
- Switched to the new `std.Io.Reader` and `std.Io.Writer` types

## [0.5.0] - 2025-10-05

### Added
- Support for Zig 0.15
- Added msgspec-style encoding of tagged unions

## [0.4.0] - 2025-09-01

### Added
- Added new `as_tagged` union format for serializing unions as flat maps with type tags
- Provides msgspec compatibility for tagged union serialization
- Configurable tag field name (default: "type") and tag value strategies (field name, field index, or field name prefix)
- Supports struct fields within union variants

### Fixed
- Fixed `msgpackFieldKey` function type reflection for custom struct field keys
- Improved integer overflow testing with helper function

## [0.2.0] - 2025-03-09

### Added
- Support for Zig 0.14

## [0.1.0] - 2024-12-02

- Initial release

[Unreleased]: https://github.com/lalinsky/msgpack.zig/compare/v0.10.0...HEAD
[0.10.0]: https://github.com/lalinsky/msgpack.zig/compare/v0.9.0...v0.10.0
[0.9.0]: https://github.com/lalinsky/msgpack.zig/compare/v0.8.0...v0.9.0
[0.8.0]: https://github.com/lalinsky/msgpack.zig/compare/v0.7.0...v0.8.0
[0.7.0]: https://github.com/lalinsky/msgpack.zig/compare/v0.6.0...v0.7.0
[0.6.0]: https://github.com/lalinsky/msgpack.zig/compare/v0.5.0...v0.6.0
[0.5.0]: https://github.com/lalinsky/msgpack.zig/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/lalinsky/msgpack.zig/compare/v0.2.0...v0.4.0
[0.2.0]: https://github.com/lalinsky/msgpack.zig/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/lalinsky/msgpack.zig/releases/tag/v0.1.0
