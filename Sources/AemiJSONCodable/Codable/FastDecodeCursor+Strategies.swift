public import AemiKernel

#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

extension _FastDecodeCursor {
    /// Returns a child cursor positioned at value slot `vi`.
    @inlinable public func cursorAt(_ vi: Int) -> _FastDecodeCursor {
        _FastDecodeCursor(ctx: ctx, index: vi)
    }

    /// Decodes a required field at `vi` using an `AemiJSONDecodingStrategy`.
    @inlinable public func decodeAt<S: AemiJSONDecodingStrategy>(
        _ vi: Int,
        _ key: StaticString,
        using strategy: S
    ) throws -> S.Value {
        guard vi >= 0 else { throw missing(key) }
        do {
            return try strategy.decode(from: _FastDecodeCursor(ctx: ctx, index: vi))
        } catch let error as DecodingError {
            throw error.prefixed(field: key)
        }
    }

    /// Decodes an optional field at `vi` using an `AemiJSONDecodingStrategy` (returns `nil` when absent or `null`).
    @inlinable public func decodeIfPresentAt<S: AemiJSONDecodingStrategy>(
        _ vi: Int,
        using strategy: S
    ) throws -> S.Value? {
        guard vi >= 0, !ctx.isNull(vi) else { return nil }
        return try strategy.decode(from: _FastDecodeCursor(ctx: ctx, index: vi))
    }

    /// Decodes a `Float` field at `vi`, throwing `keyNotFound` when absent.
    @inlinable public func floatAt(_ vi: Int, _ key: StaticString) throws -> Float {
        if vi >= 0, let value = ctx.float(vi) { return value }
        throw missing(key)
    }

    /// Decodes an optional `Float` field at `vi`.
    @inlinable public func floatIfPresentAt(_ vi: Int) -> Float? {
        vi >= 0 && !ctx.isNull(vi) ? ctx.float(vi) : nil
    }

    /// Reads the single-key envelope `{ "<caseName>": { ... } }` used by Swift-synthesized enum encodings.
    /// Returns the case key and a child cursor positioned at its payload object.
    @inlinable public func singleEnumCase() throws -> (_FastKey, _FastDecodeCursor) {
        try requireObject()
        let count = ctx.count(index)
        guard count == 1 else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: [], debugDescription: "Expected single-key enum object, found \(count) keys")
            )
        }
        let ks = ctx.uncheckedSlot(index + 1)
        let key = _FastKey(
            ctx: ctx,
            off: Slot.low(ks),
            len: Slot.length(ks),
            escaped: Slot.flags(ks) & 1 == 1
        )
        return (key, _FastDecodeCursor(ctx: ctx, index: index + 2))
    }

    /// Throws a `DecodingError.dataCorrupted` for an unrecognized enum case key.
    public func unknownEnumCase(_ key: _FastKey) -> DecodingError {
        let name = ctx.decodeString(ctx.uncheckedSlot(index + 1))
        return .dataCorrupted(.init(codingPath: [], debugDescription: "Unknown enum case '\(name)'"))
    }

    /// Checks whether member `position` (0-based) of an object matches `expectedKey` directly without
    /// scanning. Returns `(valueIndex, nextSlotIndex)` on match, or `nil` on mismatch.
    @inlinable public func matchExpectedMember(at slotIndex: Int, key expected: StaticString) -> (Int, Int)? {
        let ks = ctx.uncheckedSlot(slotIndex)
        let matched = JSONKey.matches(
            ctx.bytes,
            Slot.low(ks),
            Slot.length(ks),
            escaped: Slot.flags(ks) & 1 == 1,
            json5: ctx.doc.isJSON5,
            expected
        )
        guard matched else { return nil }
        let vi = slotIndex + 1
        return (vi, ctx.uncheckedNextIndex(after: vi))
    }

    /// Member count of the current object node (caller must have already called `requireObject()`).
    @inlinable public var memberCount: Int { ctx.count(index) }

    /// First key slot index of the current object node.
    @inlinable public var firstMemberSlot: Int { index + 1 }

    /// Runs `body` with a lifetime-bounded root cursor over `document` (used by `AemiSerialization` backends).
    public static func withRootCursor<R>(
        of document: JSONDocument,
        maxDepth: Int = 128,
        _ body: (_FastDecodeCursor) throws -> R
    ) throws -> R {
        try document.withDecodeContext(
            userInfo: [:],
            strategies: DecodeStrategies(),
            maxDecodeDepth: maxDepth
        ) { ctx in
            try body(_FastDecodeCursor(ctx: ctx, index: 0))
        }
    }

    /// Whether the node at slot index `vi` is JSON `null`.
    @inlinable public func isNullAt(_ vi: Int) -> Bool { ctx.isNull(vi) }

    /// Non-throwing scalar readers for typed-throws callers (zero `DecodingError` existential bridging).
    @inlinable @inline(__always) public func currentBoolOrNil() -> Bool? { ctx.bool(index) }
    @inlinable @inline(__always) public func currentStringOrNil() -> String? { ctx.string(index) }
    @inlinable @inline(__always) public func currentDoubleOrNil() -> Double? { ctx.double(index) }
    @inlinable @inline(__always) public func currentFloatOrNil() -> Float? { ctx.float(index) }
    @inlinable @inline(__always) public func currentIntegerOrNil<T: FixedWidthInteger>(_ type: T.Type) -> T? {
        ctx.integer(index, type)
    }
    @inlinable @inline(__always) public var isObject: Bool { ctx.tag(index) == JSONKind.object.rawValue }
    @inlinable @inline(__always) public var isArray: Bool { ctx.tag(index) == JSONKind.array.rawValue }

    /// Typed-throws array element walker with zero per-element `do/catch` or `DecodingError` overhead.
    @inlinable @inline(__always)
    public func forEachElement<E: Error>(_ body: (Int) throws(E) -> Void) throws(E) {
        let total = ctx.count(index)
        var elementIndex = index + 1
        for _ in 0 ..< total {
            try body(elementIndex)
            elementIndex = ctx.uncheckedNextIndex(after: elementIndex)
        }
    }
}

extension _FastDecodeCursor._FastKey {
    /// Materializes the decoded UTF-8 key string (handling JSON escapes).
    @inlinable public func decodedString() -> String {
        if !escaped {
            return String(decoding: UnsafeBufferPointer(start: ctx.bytes + off, count: len), as: UTF8.self)
        }
        return ctx.doc.isJSON5
            ? JSONString.unescapeJSON5(ctx.bytes, off, len)
            : JSONString.unescape(ctx.bytes, off, len)
    }
}

extension _JSONByteWriter {
    /// Encodes a value using an `AemiJSONEncodingStrategy`.
    @inlinable public mutating func encode<S: AemiJSONEncodingStrategy>(_ value: S.Value, using strategy: S) throws {
        try strategy.encode(value, into: &self)
    }

    /// Borrows the written UTF-8 JSON bytes as a zero-copy `RawSpan` (macOS 15+ safe).
    @inlinable public func withRawSpan<R>(_ body: (RawSpan) throws -> R) throws -> R {
        try sink.withRawSpan(body)
    }

    /// Copies the written UTF-8 JSON bytes into an owned `[UInt8]`.
    @inlinable public func copyBytes() -> [UInt8] {
        sink.copyBytes()
    }
}
