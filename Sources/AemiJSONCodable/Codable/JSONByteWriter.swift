public import AemiJSONEngine
public import AemiKernel

/// Value-type (`~Copyable`) byte buffer for the fast encode path. Threaded `inout` through
/// `__adjsonEncode`, backed by `AemiKernel.ByteSink` so macro-generated code in the user's module
/// writes JSON with zero class indirection and zero CoW uniqueness checks (`swift_isUniquelyReferenced`).
/// `@inlinable` so those writes inline across the module boundary.
public struct _JSONByteWriter: ~Copyable {
    @usableFromInline var sink: ByteSink
    @usableFromInline var options: JSONEncodingOptions
    // Native-recursion guard, symmetric with `EncodeState.maxEncodeDepth`. `encode` bumps `depth`
    // and throws past `maxDepth` so a recursive / self-referential fast (`@JSONCodable`) type fails
    // closed rather than overflowing the stack. Threaded across the `EncodeState` boundary.
    @usableFromInline var depth = 0
    @usableFromInline var maxDepth: Int

    @inlinable
    public init(capacity: Int = 256, options: JSONEncodingOptions = .rfc8259, maxDepth: Int = 2048) {
        self.sink = ByteSink(capacity: capacity)
        self.options = options
        self.maxDepth = maxDepth
    }

    init(adopting buffer: [UInt8], options: JSONEncodingOptions = .rfc8259, maxDepth: Int = 2048) {
        self.sink = ByteSink(capacity: max(buffer.count + 256, 1024))
        if !buffer.isEmpty { self.sink.append(buffer) }
        self.options = options
        self.maxDepth = maxDepth
    }

    @inlinable
    public consuming func finish() -> [UInt8] {
        sink.finish()
    }

    @inlinable @inline(__always) public mutating func beginObject() { sink.append(0x7B) }
    @inlinable @inline(__always) public mutating func endObject() { sink.append(0x7D) }
    @inlinable @inline(__always) public mutating func beginArray() { sink.append(0x5B) }
    @inlinable @inline(__always) public mutating func endArray() { sink.append(0x5D) }
    @inlinable @inline(__always) public mutating func comma() { sink.append(0x2C) }

    @inlinable @inline(__always) public mutating func null() { JSONOutput.appendNull(to: &sink) }

    @inlinable @inline(__always) public mutating func bool(_ v: Bool) { JSONOutput.appendBool(v, to: &sink) }

    /// A statically-known object key: `"key":`, written with a single capacity check.
    @inlinable @inline(__always) public mutating func key(_ k: StaticString) {
        let len = k.utf8CodeUnitCount
        sink.reserveAdditional(len &+ 3)
        sink.append(0x22)
        k.withUTF8Buffer { sink.append($0) }
        sink.append(0x22, 0x3A)
    }

    /// A runtime object key (escaped) followed by `:`. Used for `Dictionary` keys.
    @inlinable @inline(__always) public mutating func dynamicKey(_ k: String) {
        JSONOutput.appendString(
            k,
            to: &sink,
            escapeSlashes: options.escapeSlashes,
            escapeHTMLUnsafe: options.escapeHTMLUnsafe
        )
        sink.append(0x3A)
    }

    @inlinable @inline(__always) public mutating func string(_ v: String) {
        JSONOutput.appendString(
            v,
            to: &sink,
            escapeSlashes: options.escapeSlashes,
            escapeHTMLUnsafe: options.escapeHTMLUnsafe
        )
    }

    @inlinable @inline(__always) public mutating func integer<T: FixedWidthInteger>(_ v: T) {
        JSONOutput.appendInteger(v, to: &sink)
    }

    @inlinable @inline(__always) public mutating func double(_ v: Double) throws {
        try JSONOutput.appendDouble(v, options: options, to: &sink)
    }

    @inlinable @inline(__always) public mutating func float(_ v: Float) throws {
        try JSONOutput.appendFloat(v, options: options, to: &sink)
    }

    @inlinable public mutating func encode<T: Encodable>(_ v: T) throws {
        depth &+= 1
        defer { depth &-= 1 }
        guard depth <= maxDepth else { throw EncodingError.nestingTooDeep(v, maxDepth: maxDepth) }
        if let fast = v as? any AemiJSONFastEncodable {
            try fast.__adjsonEncode(into: &self)
        } else {
            try encodeGeneric(v)
        }
    }

    /// Generic fallback: stream the nested value into a temporary `JSONWriter`, then append its bytes
    /// into our `ByteSink` (O(nested_size), never O(total_output_so_far)).
    @usableFromInline mutating func encodeGeneric<T: Encodable>(_ v: T) throws {
        let writer = JSONWriter(capacity: 64)
        writer.escapeSlashes = options.escapeSlashes
        writer.escapeHTMLUnsafe = options.escapeHTMLUnsafe
        let state = EncodeState(writer, options: options, maxEncodeDepth: maxDepth)
        state.encodeDepth = depth  // continue the depth count into the generic encoder (no reset)
        try state.withEncoder { try v.encode(to: $0) }
        state.closeDownTo(0)
        sink.append(writer.bytes)
    }
}

extension EncodingError {
    /// The error every encoder throws past its `maxEncodingDepth`, so a recursive value fails rather than overflowing the stack.
    @usableFromInline static func nestingTooDeep(_ value: Any, maxDepth: Int, codingPath: [any CodingKey] = [])
        -> EncodingError
    {
        .invalidValue(
            value,
            .init(codingPath: codingPath, debugDescription: "Encoding exceeded the maximum nesting depth (\(maxDepth))")
        )
    }
}
