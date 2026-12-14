# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.11.0] - 2026-12-14

### Added

- `msgpack.Value` represents messages and fields whose shape is known only at runtime. It supports string-keyed maps and preserves the distinction between 32-bit and 64-bit floats.
- `msgpack.Ext` stores a MessagePack extension's signed type ID and raw payload. Use it as a field type or read and write it with `Unpacker.readExt`, `Packer.writeExt`, `unpackExt`, and `packExt`.
- `Unpacker.peek()` reports the kind of the next value without consuming it. `Unpacker.readArrayHeader` reads an array's length before its elements.
- `msgpack.UnpackError` and `msgpack.PackError` provide explicit error sets for recursive custom readers and writers. Writers that recurse through a pointer can use inferred `!void`.
- Decoding accepts MessagePack integers for Zig float destinations, for interoperability with encoders that represent whole numbers as integers. The conversion can round to infinity for a narrow float type such as `f16`.

### Changed

- `decode`, `decodeLeaky`, `decodeFromSlice`, and `decodeFromSliceLeaky` now require a final `DecodeOptions` argument. Pass `.{}` for the defaults. Decoding now returns `error.TrailingData` when bytes follow the first message. Pass `.{ .allow_trailing_data = true }` to read consecutive messages from a reader.
- Duplicate struct fields fail with `error.DuplicateField`. Nesting beyond `msgpack.max_depth` (256) fails with `error.DepthLimitExceeded`, including values skipped by `skipAny` or `skip_unknown_fields`.
- Custom `msgpackRead` and `msgpackWrite` methods now work on structs, unions, and enums through both generic and type-specific APIs. An `.as_tagged` union still processes its payload field by field alongside the tag. A variant whose payload is neither a struct nor `void` now fails at compile time with this format.
- Nonnegative signed integers now use unsigned MessagePack encodings when they exceed the positive fixint range. For example, an `i64` holding 200 now encodes as `cc c8`. The decoder continues to accept the old encoding.
- Decoding errors follow `std.json` where the cases match and share names with json.zig. Update error handling that refers to the previous names.

| Previous error | New behavior |
| --- | --- |
| `EndOfStream` | `UnexpectedEndOfInput` in the four high-level decode functions. |
| `InvalidFormat` | `SyntaxError` for invalid MessagePack bytes, such as the reserved byte `0xc1`. A valid value of the wrong kind or shape returns `UnexpectedToken`. A string of the wrong length for a `[N]u8` returns `LengthMismatch`. |
| `Null` | `UnexpectedToken` for `nil` where the destination type requires a value. |
| `IntegerOverflow` | `Overflow` for an integer that does not fit the destination type. Struct and union container lengths above 65,535 are now handled by the normal format checks. |
| `UnknownStructField`, `MissingStructFields` | `UnknownField`, `MissingField`, respectively. |
| `UnknownUnionField`, `InvalidTagField` | `UnknownUnionVariant`, `MissingUnionTag`, respectively. `MissingUnionTag` also covers a non-string first key in an `.as_tagged` union map. |
| `InvalidUnionFieldCount` | `UnknownUnionVariant` for an empty union map, or `UnexpectedToken` for a union map with multiple entries in the single-entry format. |
| `InvalidTaggedUnionFieldCount` | `MissingUnionTag` for an empty tagged union map. Extra entries on a `void` variant return `UnknownField` unless `skip_unknown_fields` is enabled. |

### Fixed

- A large declared length can no longer force an up-front allocation for the entire value when its data is still unread. `DecodeOptions.max_prealloc_size` (64 KiB by default) controls preallocation for strings, binary data, arrays, and maps. Larger values grow as their data arrives. Fully buffered strings and binary payloads can still be allocated in full.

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

[Unreleased]: https://github.com/lalinsky/msgpack.zig/compare/v0.11.0...HEAD
[0.11.0]: https://github.com/lalinsky/msgpack.zig/compare/v0.10.0...v0.11.0
[0.10.0]: https://github.com/lalinsky/msgpack.zig/compare/v0.9.0...v0.10.0
[0.9.0]: https://github.com/lalinsky/msgpack.zig/compare/v0.8.0...v0.9.0
[0.8.0]: https://github.com/lalinsky/msgpack.zig/compare/v0.7.0...v0.8.0
[0.7.0]: https://github.com/lalinsky/msgpack.zig/compare/v0.6.0...v0.7.0
[0.6.0]: https://github.com/lalinsky/msgpack.zig/compare/v0.5.0...v0.6.0
[0.5.0]: https://github.com/lalinsky/msgpack.zig/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/lalinsky/msgpack.zig/compare/v0.2.0...v0.4.0
[0.2.0]: https://github.com/lalinsky/msgpack.zig/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/lalinsky/msgpack.zig/releases/tag/v0.1.0
