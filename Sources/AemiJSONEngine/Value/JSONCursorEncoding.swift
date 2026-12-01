import AemiKernel

// Serialize a lazy `JSON` cursor straight to UTF-8 bytes — compact, sorted, and/or pretty — without
// materializing a `JSONValue` tree. Output is byte-identical to `JSONValue(cursor).encodedBytes(...)`
// (it mirrors `JSONValue.writeIterative` and shares its `writeNumber`), so it is a drop-in, lower-
// allocation replacement for the encoder's pretty/sorted path and a useful accessor in its own right.

extension JSON {
    private enum WriteOp {
        case value(JSON, depth: Int)
        case key(String, pretty: Bool)
        case byte(UInt8)
        case indent(level: Int, comma: Bool)
    }

    /// Emits one tape node — a scalar (mirroring `JSONValue.scalarValue`), or a container
    /// whose children + separators are pushed onto `stack` in reverse for the iterative
    /// walk. Throws past `maxEncodingDepth`.
    private func emitValue(
        _ node: JSON,
        depth: Int,
        into bytes: inout [UInt8],
        stack: inout [WriteOp],
        options: JSONEncodingOptions
    ) throws {
        guard depth <= JSONValue.maxEncodingDepth else {
            throw EncodingError.invalidValue(
                node,
                .init(codingPath: [], debugDescription: "Nesting exceeds \(JSONValue.maxEncodingDepth)")
            )
        }
        let pretty = options.prettyPrinted
        let escapeSlashes = options.escapeSlashes
        let escapeHTMLUnsafe = options.escapeHTMLUnsafe
        // Scalar dispatch mirrors `JSONValue.scalarValue`: an integer-shaped token within
        // Int64 prints via `appendInteger`, every other number via the shared `writeNumber`.
        if node.isNull {
            JSONOutput.appendNull(to: &bytes)
        } else if let b = node.bool {
            JSONOutput.appendBool(b, to: &bytes)
        } else if let i = node.integer(Int64.self) {
            JSONOutput.appendInteger(i, to: &bytes)
        } else if node.isNumberKind, let d = node.double {
            try JSONValue.writeNumber(d, into: &bytes, options: options)
        } else if let s = node.string {
            JSONOutput.appendString(
                s,
                to: &bytes,
                escapeSlashes: escapeSlashes,
                escapeHTMLUnsafe: escapeHTMLUnsafe
            )
        } else if node.isArray {
            emitArray(node.arrayValue, depth: depth, into: &bytes, stack: &stack, pretty: pretty)
        } else if node.isObject {
            emitObject(
                node,
                depth: depth,
                into: &bytes,
                stack: &stack,
                pretty: pretty,
                sorted: options.keyOrder == .sorted
            )
        } else {
            JSONOutput.appendNull(to: &bytes)  // missing sentinel → null (matches scalarValue)
        }
    }

    /// Emits a `[`-array: pushes the closing `]`, then each element + separator in reverse.
    private func emitArray(
        _ elements: [JSON],
        depth: Int,
        into bytes: inout [UInt8],
        stack: inout [WriteOp],
        pretty: Bool
    ) {
        bytes.append(0x5B)
        if elements.isEmpty {
            bytes.append(0x5D)
            return
        }
        stack.append(.byte(0x5D))
        if pretty { stack.append(.indent(level: depth, comma: false)) }
        var i = elements.count - 1
        while i >= 0 {
            stack.append(.value(elements[i], depth: depth + 1))
            if pretty {
                stack.append(.indent(level: depth + 1, comma: i > 0))
            } else if i > 0 {
                stack.append(.byte(0x2C))
            }
            i -= 1
        }
    }

    /// Emits a `{`-object (members sorted when `sorted`): pushes the closing `}`, then each
    /// value + key + separator in reverse.
    private func emitObject(
        _ node: JSON,
        depth: Int,
        into bytes: inout [UInt8],
        stack: inout [WriteOp],
        pretty: Bool,
        sorted: Bool
    ) {
        var pairs: [(String, JSON)] = []
        pairs.reserveCapacity(node.count)
        node.forEachMember { pairs.append(($0, $1)) }
        if sorted { pairs.sort { $0.0 < $1.0 } }
        bytes.append(0x7B)
        if pairs.isEmpty {
            bytes.append(0x7D)
            return
        }
        stack.append(.byte(0x7D))
        if pretty { stack.append(.indent(level: depth, comma: false)) }
        var i = pairs.count - 1
        while i >= 0 {
            stack.append(.value(pairs[i].1, depth: depth + 1))
            stack.append(.key(pairs[i].0, pretty: pretty))
            if pretty {
                stack.append(.indent(level: depth + 1, comma: i > 0))
            } else if i > 0 {
                stack.append(.byte(0x2C))
            }
            i -= 1
        }
    }

    /// Serialize this value to UTF-8 JSON bytes under `options` (number format, key order, pretty
    /// printing, slash / HTML escaping). Walks the tape iteratively, so it serializes any depth and
    /// allocates no intermediate value tree. Integer-shaped numbers within `Int64` keep full
    /// precision; other numbers follow `options.numberFormat` (matching ``JSONValue``).
    public func encodedBytes(options: JSONEncodingOptions = .rfc8259) throws -> [UInt8] {
        guard exists else { return [0x6E, 0x75, 0x6C, 0x6C] }
        if !options.prettyPrinted, options.keyOrder == .declaration {
            var sink = ByteSink(capacity: 256)
            try unsafe doc.withBytePointer { ptr in
                try unsafe Self.writeCompactTape(
                    ptr: ptr,
                    index: index,
                    into: &sink,
                    depth: 0,
                    options: options,
                    doc: doc
                )
            }
            return sink.finish()
        }
        return try encodedBytesIterative(options: options)
    }

    /// Fast recursive compact emitter over the tape: zero `[JSON]` allocations, zero `String`
    /// allocations for unescaped keys/strings, zero CoW checks (`ByteSink`). Falls back to
    /// `encodedBytesIterative` past depth 64.
    @unsafe
    private static func writeCompactTape(
        ptr: UnsafePointer<UInt8>,
        index: Int,
        into sink: inout ByteSink,
        depth: Int,
        options: JSONEncodingOptions,
        doc: JSONDocument
    ) throws {
        let tape = doc.tape
        if depth >= 64 {
            let sub = try JSON(doc: doc, index: index).encodedBytesIterative(options: options, initialDepth: depth)
            sink.append(sub)
            return
        }
        let slot = tape[index]
        switch Slot.tag(slot) {
            case JSONKind.null.rawValue:
                JSONOutput.appendNull(to: &sink)
            case JSONKind.boolTrue.rawValue:
                JSONOutput.appendBool(true, to: &sink)
            case JSONKind.boolFalse.rawValue:
                JSONOutput.appendBool(false, to: &sink)
            case JSONKind.string.rawValue:
                unsafe emitStringSlot(slot, ptr: ptr, isJSON5: doc.isJSON5, into: &sink, options: options)
            case JSONKind.number.rawValue:
                let off = Slot.low(slot)
                let len = Slot.length(slot)
                if (Slot.flags(slot) & 1) != 0, let i = unsafe JSONNumber.parseInteger(ptr, off, len, Int64.self) {
                    JSONOutput.appendInteger(i, to: &sink)
                } else {
                    let d = unsafe JSONNumber.parseDouble(ptr, off, len)
                    try JSONOutput.appendDouble(d, options: options, to: &sink)
                }
            case JSONKind.array.rawValue:
                sink.append(0x5B)
                let end = Slot.low(slot)
                var cur = index &+ 1
                var first = true
                let nextDepth = depth &+ 1
                while cur < end {
                    if !first { sink.append(0x2C) }
                    first = false
                    try unsafe writeCompactTape(
                        ptr: ptr,
                        index: cur,
                        into: &sink,
                        depth: nextDepth,
                        options: options,
                        doc: doc
                    )
                    cur = Slot.next(after: cur, tape[cur])
                }
                sink.append(0x5D)
            case JSONKind.object.rawValue:
                sink.append(0x7B)
                let end = Slot.low(slot)
                var cur = index &+ 1
                var first = true
                let nextDepth = depth &+ 1
                while cur < end {
                    if !first { sink.append(0x2C) }
                    first = false
                    unsafe emitStringSlot(tape[cur], ptr: ptr, isJSON5: doc.isJSON5, into: &sink, options: options)
                    sink.append(0x3A)
                    let valIdx = cur &+ 1
                    try unsafe writeCompactTape(
                        ptr: ptr,
                        index: valIdx,
                        into: &sink,
                        depth: nextDepth,
                        options: options,
                        doc: doc
                    )
                    cur = Slot.next(after: valIdx, tape[valIdx])
                }
                sink.append(0x7D)
            default:
                JSONOutput.appendNull(to: &sink)
        }
    }

    @inline(__always)
    @unsafe
    private static func emitStringSlot(
        _ slot: UInt64,
        ptr: UnsafePointer<UInt8>,
        isJSON5: Bool,
        into sink: inout ByteSink,
        options: JSONEncodingOptions
    ) {
        let off = Slot.low(slot)
        let len = Slot.length(slot)
        let hasEscape = (Slot.flags(slot) & 1) != 0
        if !hasEscape {
            if !options.escapeSlashes && !options.escapeHTMLUnsafe {
                sink.reserveAdditional(len &+ 2)
                sink.append(0x22)
                if len > 0 { unsafe sink.append(bytes: ptr + off, count: len) }
                sink.append(0x22)
                return
            }
            sink.append(0x22)
            unsafe JSONOutput.appendEscapedUTF8(
                UnsafeBufferPointer(start: ptr + off, count: len),
                to: &sink,
                escapeSlashes: options.escapeSlashes,
                escapeHTMLUnsafe: options.escapeHTMLUnsafe
            )
            sink.append(0x22)
            return
        }
        let decoded =
            unsafe (isJSON5 ? JSONString.unescapeJSON5(ptr, off, len) : JSONString.unescape(ptr, off, len))
        JSONOutput.appendString(
            decoded,
            to: &sink,
            escapeSlashes: options.escapeSlashes,
            escapeHTMLUnsafe: options.escapeHTMLUnsafe
        )
    }

    private func encodedBytesIterative(
        options: JSONEncodingOptions = .rfc8259,
        initialDepth: Int = 0
    ) throws -> [UInt8] {
        // Serialize straight into a value-type `[UInt8]` (no class `JSONWriter` indirection), the same
        // win `JSONValue.encodedBytes` gets: the buffer stays uniquely referenced so each append elides
        // its copy-on-write check. The escape policy rides along in `options`.
        var bytes: [UInt8] = []
        bytes.reserveCapacity(256)
        let pretty = options.prettyPrinted
        let spaceBeforeColon = options.prettyKeySeparator == .foundation
        let indentUnit = pretty ? options.indent.unitBytes : []
        let escapeSlashes = options.escapeSlashes
        let escapeHTMLUnsafe = options.escapeHTMLUnsafe
        var stack: [WriteOp] = [.value(self, depth: initialDepth)]
        while let op = stack.popLast() {
            switch op {
                case .byte(let b):
                    bytes.append(b)
                case .key(let k, let pretty):
                    JSONOutput.appendString(
                        k,
                        to: &bytes,
                        escapeSlashes: escapeSlashes,
                        escapeHTMLUnsafe: escapeHTMLUnsafe
                    )
                    if pretty {
                        if spaceBeforeColon { bytes.append(0x20) }  // `"k" : ` (Foundation) vs `"k": ` (JS)
                        bytes.append(0x3A)
                        bytes.append(0x20)
                    } else {
                        bytes.append(0x3A)
                    }
                case .indent(let level, let comma):
                    if comma { bytes.append(0x2C) }
                    JSONOutput.appendNewlineIndent(to: &bytes, level: level, unit: indentUnit)
                case .value(let node, let depth):
                    try emitValue(node, depth: depth, into: &bytes, stack: &stack, options: options)
            }
        }
        return bytes
    }
}
