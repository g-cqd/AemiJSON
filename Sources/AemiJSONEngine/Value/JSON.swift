/// A lightweight, lazy view into a parsed JSON document: a reference to the
/// immutable `JSONDocument` plus a tape index. Navigation (`json.user.name`,
/// `json[0]`, `json["k"]`) walks the tape without materializing; concrete Swift
/// values are produced only when an accessor like `.string`/`.int` is read.
///
/// Missing values are represented by a sentinel (`index < 0`), so dotted access
/// chains never trap — `json.a.b.c.string` returns `nil` if any link is absent.
@dynamicMemberLookup
public struct JSON: Sendable {
    package let doc: JSONDocument
    package let index: Int

    init(doc: JSONDocument, index: Int) {
        self.doc = doc
        self.index = index
    }

    public static func missing(_ doc: JSONDocument) -> JSON { JSON(doc: doc, index: -1) }

    @inline(__always) var slot: UInt64 { doc.tape[index] }
    @inline(__always) var tag: UInt8 { index < 0 ? 0xFF : Slot.tag(slot) }

    // MARK: Presence / kind

    public var exists: Bool { index >= 0 }
    public var isNull: Bool { tag == JSONKind.null.rawValue }
    public var isObject: Bool { tag == JSONKind.object.rawValue }
    public var isArray: Bool { tag == JSONKind.array.rawValue }

    public var count: Int {
        (tag == JSONKind.object.rawValue || tag == JSONKind.array.rawValue) ? Slot.count(slot) : 0
    }

    // MARK: Scalars

    public var bool: Bool? {
        switch tag {
            case JSONKind.boolTrue.rawValue: return true
            case JSONKind.boolFalse.rawValue: return false
            default: return nil
        }
    }

    public var int: Int? {
        guard tag == JSONKind.number.rawValue, Slot.flags(slot) & 1 == 1 else { return nil }
        let off = Slot.low(slot)
        let len = Slot.length(slot)
        return unsafe doc.withBytePointer { unsafe JSONNumber.parseInteger($0, off, len, Int.self) }
    }

    public var double: Double? {
        guard tag == JSONKind.number.rawValue else { return nil }
        let off = Slot.low(slot)
        let len = Slot.length(slot)
        return unsafe doc.withBytePointer { unsafe JSONNumber.parseDouble($0, off, len) }
    }

    /// Parse the number as any fixed-width integer type (used by the decoder).
    func integer<T: FixedWidthInteger>(_ type: T.Type) -> T? {
        guard tag == JSONKind.number.rawValue else { return nil }
        let off = Slot.low(slot)
        let len = Slot.length(slot)
        return unsafe doc.withBytePointer { unsafe JSONNumber.parseInteger($0, off, len, T.self) }
    }

    public var float: Float? {
        guard tag == JSONKind.number.rawValue else { return nil }
        let off = Slot.low(slot)
        let len = Slot.length(slot)
        // Parse the source decimal straight to `Float` (single rounding) rather than `Float(double)`:
        // narrowing a `Double` rounds twice and can yield a different `Float` bit pattern than rounding
        // the source decimal directly. This matches the Codable byte/tape `Float` decode path.
        return unsafe doc.withBytePointer { unsafe JSONNumber.parseFloat($0, off, len) }
    }

    /// The number node's raw source text — the exact lexeme as it appeared in the input — or nil for a
    /// non-number node. Unlike ``double`` / ``int`` it preserves the original digits, so a consumer can
    /// re-parse at higher precision (e.g. `Decimal`) without `Double`'s rounding. The bytes are ASCII
    /// (RFC 8259 numbers), so the decode never fails.
    public var numberLexeme: String? {
        guard tag == JSONKind.number.rawValue else { return nil }
        let off = Slot.low(slot)
        let len = Slot.length(slot)
        return unsafe doc.withBytePointer {
            unsafe String(decoding: UnsafeBufferPointer(start: $0 + off, count: len), as: UTF8.self)
        }
    }

    public var string: String? {
        guard tag == JSONKind.string.rawValue else { return nil }
        let off = Slot.low(slot)
        let len = Slot.length(slot)
        let esc = Slot.flags(slot) & 1 == 1
        return unsafe doc.withBytePointer { p in
            if !esc { return unsafe String(decoding: UnsafeBufferPointer(start: p + off, count: len), as: UTF8.self) }
            return unsafe doc.isJSON5 ? JSONString.unescapeJSON5(p, off, len) : JSONString.unescape(p, off, len)
        }
    }

    // MARK: Zero-copy / alloc-free string access

    /// Compares this node's string value to `literal` by UTF-8 bytes, allocating **no** `String` on
    /// the common (unescaped) path — a fast equivalent of `string == literal.description` for the
    /// frequent "is this field named X?" / "is this value the literal Y?" tests. Returns `false` for
    /// any non-string node.
    ///
    /// Comparison is on the string's *decoded* content, so an escaped string node (rare for
    /// literal-like values) is unescaped once before comparing — the alloc-free guarantee holds only
    /// for unescaped nodes. The literal is matched as raw UTF-8, so non-ASCII literals work too.
    public func utf8Equals(_ literal: StaticString) -> Bool {
        guard tag == JSONKind.string.rawValue else { return false }
        let off = Slot.low(slot)
        let len = Slot.length(slot)
        if Slot.flags(slot) & 1 == 1 {
            // JSON5's escape set requires the dedicated decoder, so it materializes once; strict/lenient
            // compare the decoded bytes on the fly via the alloc-free comparator.
            if doc.isJSON5 {
                let decoded = unsafe doc.withBytePointer { unsafe JSONString.unescapeJSON5($0, off, len) }
                return decoded == literal.description
            }
            return unsafe doc.withBytePointer {
                unsafe JSONString.unescapedEquals($0, off, len, literal.utf8Start, literal.utf8CodeUnitCount)
            }
        }
        // Unescaped fast path: raw byte compare against the literal's UTF-8, no allocation.
        guard len == literal.utf8CodeUnitCount else { return false }
        return unsafe doc.withBytePointer { p in unsafe JSONKey.bytesEqual(p + off, literal.utf8Start, len) }
    }

    /// Borrows the raw UTF-8 bytes of an **unescaped** string node for the duration of `body`,
    /// without allocating a `String`. Returns `nil` — and does not call `body` — for a non-string
    /// node *or* an escaped one (whose on-disk bytes still carry escape sequences); callers handle
    /// that case with ``string``, which decodes. The pointer is valid only within `body`; do not
    /// escape it.
    public func withUTF8Bytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R? {
        guard tag == JSONKind.string.rawValue, Slot.flags(slot) & 1 == 0 else { return nil }
        let off = Slot.low(slot)
        let len = Slot.length(slot)
        return try unsafe doc.withBytePointer { p in
            try unsafe body(UnsafeRawBufferPointer(start: p + off, count: len))
        }
    }

    /// Borrows the **raw source bytes** of this node's complete JSON text — for a container, from
    /// its opening `{`/`[` through its closing bracket; for a string, including the surrounding
    /// quotes (escapes left as-is); for numbers/literals, the lexeme. Zero-copy: the bytes are a
    /// slice of the parsed input, valid only within `body`; do not escape the pointer.
    ///
    /// Container nodes are available only when the document was parsed with
    /// ``JSONParseOptions/recordsContainerSpans`` enabled (scalars always work — their slots carry
    /// offsets). Returns `nil` — without calling `body` — for a missing node or an unrecorded
    /// container.
    ///
    /// Use it to forward a subtree verbatim — to another process, a cache, or a log — without
    /// re-encoding it (`encodedBytes()` or a materialized tree). To decode a node into a `Decodable`
    /// type, pass the node itself to `AemiJSON.JSONDecoder`'s `decode(_:from:)`, which reads the
    /// parsed tape and needs neither these bytes nor a second parse.
    public func withRawJSONBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R? {
        guard let range = sourceRange else { return nil }
        return try unsafe doc.withBytePointer { p in
            try unsafe body(UnsafeRawBufferPointer(start: p + range.lowerBound, count: range.count))
        }
    }

    /// This number node rendered as an ECMAScript number string — the JavaScript `String(n)` /
    /// `JSON.stringify(n)` shortest-round-trip form (see ``JSONOutput/ecmaNumberToString(_:)``).
    /// `nil` for any non-number node. JSON5 `Infinity`/`NaN` literals render as `"Infinity"`/`"NaN"`.
    public var jsNumberString: String? {
        guard tag == JSONKind.number.rawValue, let d = double else { return nil }
        return JSONOutput.ecmaNumberToString(d)
    }

    // MARK: Containers

    public var array: [JSON]? {
        guard tag == JSONKind.array.rawValue else { return nil }
        let c = Slot.count(slot)
        var out: [JSON] = []
        out.reserveCapacity(c)
        var i = index + 1
        for _ in 0 ..< c {
            out.append(JSON(doc: doc, index: i))
            i = nextIndex(after: i)
        }
        return out
    }

    public var object: [String: JSON]? {
        guard tag == JSONKind.object.rawValue else { return nil }
        let c = Slot.count(slot)
        var out = [String: JSON](minimumCapacity: c)
        unsafe doc.withBytePointer { p in
            var i = index + 1
            for _ in 0 ..< c {
                let k = doc.tape[i]
                let keyStr = unsafe decodeKey(p, k)
                out[keyStr] = JSON(doc: doc, index: i + 1)
                i = nextIndex(after: i + 1)
            }
        }
        return out
    }

    // MARK: Lazy walks (no intermediate collection)

    /// Visit each array element in order without materializing an intermediate `[JSON]`.
    public func forEachElement(_ body: (JSON) -> Void) {
        guard tag == JSONKind.array.rawValue else { return }
        let c = Slot.count(slot)
        var i = index + 1
        for _ in 0 ..< c {
            body(JSON(doc: doc, index: i))
            i = nextIndex(after: i)
        }
    }

    /// Visit each `(key, value)` member in document order without materializing an intermediate
    /// `[String: JSON]`. Duplicate keys are visited as they appear (callers that build a dictionary
    /// get last-value-wins for free).
    public func forEachMember(_ body: (String, JSON) -> Void) {
        unsafe forEachMemberSlot { p, i in
            body(unsafe decodeKey(p, doc.tape[i]), JSON(doc: doc, index: i + 1))
        }
    }

    /// Visit each `(keyUTF8, value)` member in document order without allocating a Swift `String`
    /// for unescaped keys. Escaped keys are unescaped into a temporary UTF-8 buffer before yielding.
    public func forEachMemberUTF8(_ body: (Span<UInt8>, JSON) -> Void) {
        unsafe forEachMemberSlot { p, i in
            let keySlot = doc.tape[i]
            let off = Slot.low(keySlot)
            let len = Slot.length(keySlot)
            let val = JSON(doc: doc, index: i + 1)
            if Slot.flags(keySlot) & 1 == 1 {
                let decoded =
                    unsafe doc.isJSON5 ? JSONString.unescapeJSON5(p, off, len) : JSONString.unescape(p, off, len)
                let bytes = Array(decoded.utf8)
                bytes.withUnsafeBufferPointer { buf in
                    body(unsafe buf.span, val)
                }
            } else {
                let buf = unsafe UnsafeBufferPointer(start: p + off, count: len)
                body(unsafe buf.span, val)
            }
        }
    }

    /// The walk of an object's members in document order: the input's bytes and each member's key slot (its value is
    /// the next). One walk for ``forEachMember(_:)`` and ``forEachMemberWithKeyRange(_:)``.
    /// - Parameter body: Called with the bytes and the tape index of each key.
    @inline(__always)
    func forEachMemberSlot(_ body: (UnsafePointer<UInt8>, Int) -> Void) {
        guard tag == JSONKind.object.rawValue else { return }
        let c = Slot.count(slot)
        unsafe doc.withBytePointer { p in
            var i = index + 1
            for _ in 0 ..< c {
                unsafe body(p, i)
                i = nextIndex(after: i + 1)
            }
        }
    }

    // MARK: Resumable child cursor (for the iterative `JSONValue` materializer)

    /// The tape index of this container's first child slot — an array element, or an object member's
    /// key — for use as the seed of ``childAfterCursor(_:)``. Meaningful only when ``isArray`` /
    /// ``isObject``; the caller bounds iteration by ``count``.
    @inline(__always)
    package var firstChildCursor: Int { index + 1 }

    /// One step of an explicit child walk in document order, resuming from a saved tape `cursor` (seeded
    /// by ``firstChildCursor`` and threaded through `next`). Returns the child value, its key when this
    /// is an object (`nil` for an array), and the cursor for the following child. Uses the very same
    /// tape navigation (`nextIndex`) and key decode (`decodeKey`) as ``forEachMember`` /
    /// ``forEachElement``, so the traversal order and decoded keys are identical — it just hands control
    /// back to the caller between children instead of driving a closure, letting the materializer walk
    /// without first snapshotting every child into an array. The caller guarantees `cursor` is a valid
    /// child slot (it has visited fewer than ``count`` children).
    package func childAfterCursor(_ cursor: Int) -> (key: String?, value: JSON, next: Int) {
        if tag == JSONKind.object.rawValue {
            let keySlot = doc.tape[cursor]
            let key = unsafe doc.withBytePointer { unsafe decodeKey($0, keySlot) }
            let valueIndex = cursor + 1
            return (key, JSON(doc: doc, index: valueIndex), nextIndex(after: valueIndex))
        }
        return (nil, JSON(doc: doc, index: cursor), nextIndex(after: cursor))
    }

    // MARK: Subscripts / dynamic member lookup

    /// Look up an object member by key. Each lookup is an O(n) tape walk over the object's members
    /// (the tape is order-preserving, not hashed), so resolving many keys on the same object — or
    /// indexing the same array repeatedly — is O(n·k). For repeated random access, materialize the
    /// container once with ``object`` / ``array`` (each O(n), then O(1) per key/index) and read from
    /// the resulting `Dictionary`/`Array` instead.
    public subscript(key: String) -> JSON { member(key) }
    /// Look up an array element by index. O(n) in the element's position (the tape stores no offset
    /// index); see ``JSON/subscript(_:)`` for the materialize-once guidance on repeated access.
    public subscript(index idx: Int) -> JSON { element(idx) }
    public subscript(dynamicMember key: String) -> JSON { member(key) }

    // MARK: Non-optional convenience accessors

    public var stringValue: String { string ?? "" }
    public var intValue: Int { int ?? 0 }
    public var doubleValue: Double { double ?? 0 }
    public var boolValue: Bool { bool ?? false }
    public var arrayValue: [JSON] { array ?? [] }
    public var objectValue: [String: JSON] { object ?? [:] }

    // MARK: Navigation helpers

    // O(n) in the member count: an order-preserving linear scan, not a hash lookup. Callers doing
    // repeated random access should materialize once via `object` (see the subscript docs).
    private func member(_ key: String) -> JSON {
        guard tag == JSONKind.object.rawValue else { return .missing(doc) }
        let c = Slot.count(slot)
        let unique = doc.keysAreUnique  // unique keys → first match is the only match
        return unsafe doc.withBytePointer { p -> JSON in
            var i = index + 1
            var found = -1  // last match wins (consistent with `object` and JS / Foundation)
            for _ in 0 ..< c {
                let k = doc.tape[i]
                let valIdx = i + 1
                if unsafe keyMatches(p, k, key) {
                    found = valIdx
                    if unique { break }
                }
                i = nextIndex(after: valIdx)
            }
            return found >= 0 ? JSON(doc: doc, index: found) : .missing(doc)
        }
    }

    private func element(_ idx: Int) -> JSON {
        guard tag == JSONKind.array.rawValue, idx >= 0 else { return .missing(doc) }
        let c = Slot.count(slot)
        guard idx < c else { return .missing(doc) }
        var i = index + 1
        for _ in 0 ..< idx { i = nextIndex(after: i) }
        return JSON(doc: doc, index: i)
    }

    /// Append the elements selected by a Python-style slice (`start:end:step`, RFC 9535 semantics) to
    /// `out`, walking the tape once and stopping at the slice's upper bound — without materializing the
    /// whole array into a `[JSON]`. Negative `step` collects forward (the tape's only direction) and
    /// emits the matched range reversed.
    package func appendSlice(start: Int?, end: Int?, step: Int, into out: inout [JSON]) {
        guard tag == JSONKind.array.rawValue, step != 0 else { return }
        let len = Slot.count(slot)
        if len == 0 { return }
        func normalize(_ v: Int) -> Int { v >= 0 ? v : len + v }

        if step > 0 {
            let lower = Swift.min(Swift.max(start.map(normalize) ?? 0, 0), len)
            let upper = Swift.min(Swift.max(end.map(normalize) ?? len, 0), len)
            guard lower < upper else { return }
            var i = index + 1
            var p = 0
            while p < upper {
                if p >= lower && (p - lower) % step == 0 { out.append(JSON(doc: doc, index: i)) }
                i = nextIndex(after: i)
                p += 1
            }
        } else {
            let s = Swift.min(Swift.max(start.map(normalize) ?? (len - 1), -1), len - 1)
            let e = Swift.min(Swift.max(end.map(normalize) ?? (-len - 1), -1), len - 1)
            guard s > e else { return }
            // Walk forward to the lowest in-range position, then collect matches ascending and reverse
            // them into descending slice order.
            var i = index + 1
            var p = 0
            while p < e + 1 {
                i = nextIndex(after: i)
                p += 1
            }
            let mark = out.count
            while p <= s {
                if (s - p) % (-step) == 0 { out.append(JSON(doc: doc, index: i)) }
                i = nextIndex(after: i)
                p += 1
            }
            out[mark...].reverse()
        }
    }

    /// Index of the slot immediately after the value's whole subtree.
    @inline(__always)
    private func nextIndex(after node: Int) -> Int { Slot.next(after: node, doc.tape[node]) }

    @inline(__always)
    private func keyMatches(_ p: UnsafePointer<UInt8>, _ keySlot: UInt64, _ key: String) -> Bool {
        unsafe JSONKey.matches(
            p,
            Slot.low(keySlot),
            Slot.length(keySlot),
            escaped: Slot.flags(keySlot) & 1 == 1,
            json5: doc.isJSON5,
            key
        )
    }

    @inline(__always)
    private func decodeKey(_ p: UnsafePointer<UInt8>, _ keySlot: UInt64) -> String {
        let off = Slot.low(keySlot)
        let len = Slot.length(keySlot)
        if Slot.flags(keySlot) & 1 == 1 {
            return unsafe doc.isJSON5 ? JSONString.unescapeJSON5(p, off, len) : JSONString.unescape(p, off, len)
        }
        return unsafe String(decoding: UnsafeBufferPointer(start: p + off, count: len), as: UTF8.self)
    }
}
