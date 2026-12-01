public import AemiJSONEngine

#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

// A value-type `Decoder` over the tape. No eager dictionary, no key-String
// allocation, no per-node class/ARC churn: keyed lookups match `CodingKey`
// bytes against the tape and skip unread subtrees in O(1). A single shared
// `DecodeContext` holds a stable base pointer for the duration of one decode, so scalar
// access needs no per-value `withUnsafeBufferPointer`.
//
// Unlike the tape parser, lazy navigation, and `JSONValue` materialization — all iterative — this
// decoder is necessarily recursive: the `Decodable` protocol drives nesting by having each value's
// `init(from:)` decode its children, so one native-stack frame per container level is unavoidable.
// To keep that bounded *independently of* `JSONParseOptions.maxDepth` (which can be raised for the
// iterative paths), `decodeValue` — the single choke point every nested / single-value decode flows
// through — counts its own depth and throws a `DecodingError` past `maxDecodeDepth` rather than
// overflowing the call stack. A self-referential `Decodable` (e.g. one recursing through
// `singleValueContainer`) that adds no JSON structure is caught by the same guard.

@usableFromInline
final class DecodeContext {
    @usableFromInline let doc: JSONDocument  // retains backing storage for the decode's lifetime
    @usableFromInline let bytes: UnsafePointer<UInt8>
    @usableFromInline let tape: UnsafePointer<UInt64>
    @usableFromInline let byteCount: Int
    @usableFromInline let tapeCount: Int
    @usableFromInline let keysAreUnique: Bool
    let userInfo: [CodingUserInfoKey: Any]
    @usableFromInline let strategies: DecodeStrategies
    // Native-recursion guard for the (unavoidably recursive) Codable path. `decodeValue` bumps
    // `decodeDepth` on entry and throws past `maxDecodeDepth`, converting a stack overflow on deeply
    // nested input into a catchable error — even when `maxDepth` is raised far past it. Exempt from the
    // runtime exclusivity check, like `isLive`: it is only ever read or bumped in place, never borrowed
    // across a call, and two checked accesses per decoded value showed up in the decode benchmarks.
    @usableFromInline @exclusivity(unchecked) var decodeDepth = 0
    @usableFromInline let maxDecodeDepth: Int
    /// Cleared when the decode that created this context returns (see `withDecodeContext`). A
    /// `Decoder` or container can outlive that call: a `Decodable` may store its decoder, or hand a
    /// `superDecoder()` to code that keeps it. `bytes` and `tape` are dead by then, so every tape
    /// read checks this flag and traps rather than read through them. Exempt from the runtime
    /// exclusivity check, which would otherwise make each read a call: the flag is written once, at
    /// the end of the decode, and never borrowed across a call.
    @usableFromInline @exclusivity(unchecked) var isLive = true
    /// Keys converted under the key-decoding strategy so far in this decode, by raw key. The records
    /// of an array repeat the same keys, so each distinct key is converted once per decode rather than
    /// once per object. Capped, so a document of ever-new keys cannot grow it without bound.
    var convertedKeys: [String: String] = [:]
    // Keyed containers' places in their objects, a ring by decode depth (see MemberHints.swift): the object, the member to compare
    // first, and its ordinal. Vectors so that the ring and the key table below live in the context without an allocation of their own.
    // Exempt from the run-time exclusivity check: each access is a single element read or written in place, never borrowed across a call.
    @exclusivity(unchecked) var hintObject = SIMD8<Int>(repeating: -1)
    @exclusivity(unchecked) var hintKey = SIMD8<Int>()
    @exclusivity(unchecked) var hintOrdinal = SIMD8<Int>()
    /// The table that checks the keys of an object of up to `inlineMembers` members are distinct.
    @exclusivity(unchecked) var inlineKeyTable = SIMD64<Int32>()
    /// The same for larger objects, allocated by the first and reused.
    @exclusivity(unchecked) var keyTable: UnsafeMutablePointer<Int32>?
    @exclusivity(unchecked) var keyTableCapacity = 0
    #if DEBUG
        /// The comparison counter bound when the decode began (see `KeyComparisonCounter`).
        @usableFromInline let keyComparisons = KeyComparisonCounter.current
    #endif

    // INVARIANT: `bytes`/`tape` are borrowed from `doc`'s storage for the duration of one
    // `withBuffers` scope (see Bytes.swift), and are valid only inside it: a `ByteSource` may lend a
    // temporary (`Data` lends a copy of its inline bytes), so retaining `doc` does not keep them
    // alive. `isLive` marks the end of that scope. We use raw pointers rather than `Span` because
    // Codable's `Decoder` must be `Escapable` (a `Span` cannot be stored in this shared context).
    // `slot`/`decodeString` bounds-check every access under `assert`, so debug/test builds trap on any
    // out-of-range index while release builds keep the raw-pointer speed.
    @usableFromInline
    init(
        doc: JSONDocument,
        bytes: UnsafePointer<UInt8>,
        byteCount: Int,
        tape: UnsafePointer<UInt64>,
        tapeCount: Int,
        userInfo: [CodingUserInfoKey: Any],
        strategies: DecodeStrategies,
        maxDecodeDepth: Int
    ) {
        self.doc = doc
        self.bytes = bytes
        self.byteCount = byteCount
        self.tape = tape
        self.tapeCount = tapeCount
        self.keysAreUnique = doc.keysAreUnique
        self.userInfo = userInfo
        self.strategies = strategies
        self.maxDecodeDepth = maxDecodeDepth
    }

    deinit { keyTable?.deallocate() }

    /// Traps when this context is used after the decode that created it returned (see `isLive`).
    @inline(__always) @inlinable func checkLive() {
        precondition(isLive, "AemiJSON: a Decoder was used after the decode call that created it returned")
    }

    /// Bounds-checked tape read (the single choke point for tape navigation). Every read of the
    /// document starts with a slot, so this is also where a context used past its decode traps.
    @inline(__always) @inlinable func slot(_ i: Int) -> UInt64 {
        checkLive()
        return uncheckedSlot(i)
    }

    /// `slot` without the liveness check, for the body of a member or element walk whose first read
    /// went through `slot`. A context cannot die during the synchronous call that walks it, so one check
    /// per call covers the walk, which would otherwise pay it on every slot. The bounds stay asserted.
    @inline(__always) @inlinable func uncheckedSlot(_ i: Int) -> UInt64 {
        assert(i >= 0 && i < tapeCount, "AemiJSON: tape index \(i) out of bounds [0, \(tapeCount))")
        return tape[i]
    }

    /// `nextIndex(after:)` without the liveness check; see `uncheckedSlot`.
    @inline(__always) @inlinable func uncheckedNextIndex(after i: Int) -> Int { Slot.next(after: i, uncheckedSlot(i)) }

    @inline(__always) @inlinable func assertBytes(_ off: Int, _ len: Int) {
        assert(off >= 0 && len >= 0 && off + len <= byteCount, "AemiJSON: byte range out of bounds")
    }

    /// The error for reading members from a node that is not an object. Shared by the keyed container
    /// and the fast cursor's by-key readers, so both paths report a non-object alike (as Foundation
    /// does: a type mismatch against a dictionary).
    @usableFromInline func objectExpected(codingPath: [any CodingKey]) -> DecodingError {
        DecodingError.typeMismatch(
            [String: Any].self,
            .init(codingPath: codingPath, debugDescription: "Expected an object")
        )
    }

    @inline(__always) @inlinable func tag(_ i: Int) -> UInt8 { Slot.tag(slot(i)) }
    @inline(__always) @inlinable func count(_ i: Int) -> Int { Slot.count(slot(i)) }
    @inline(__always) @inlinable func isNull(_ i: Int) -> Bool { Slot.tag(slot(i)) == JSONKind.null.rawValue }

    @inline(__always) @inlinable func nextIndex(after i: Int) -> Int { Slot.next(after: i, slot(i)) }

    @inline(__always) @inlinable func bool(_ i: Int) -> Bool? {
        switch Slot.tag(slot(i)) {
            case JSONKind.boolTrue.rawValue: return true
            case JSONKind.boolFalse.rawValue: return false
            default: return nil
        }
    }

    /// The offset and length of the number lexeme at `i`, or nil for a non-number node.
    @inline(__always) @inlinable func numberSpan(_ i: Int) -> (offset: Int, length: Int)? {
        let s = slot(i)
        guard Slot.tag(s) == JSONKind.number.rawValue else { return nil }
        assertBytes(Slot.low(s), Slot.length(s))
        return (Slot.low(s), Slot.length(s))
    }

    @inline(__always) @inlinable func double(_ i: Int) -> Double? {
        guard let (off, len) = numberSpan(i) else { return nil }
        return JSONNumber.parseDouble(bytes, off, len)
    }

    /// Parse the number node at `i` straight to `Float`, correctly rounded to the nearest `Float`.
    /// NOT `Float(double(i))`: narrowing a `Double` rounds twice and can yield a different `Float` bit
    /// pattern than rounding the source decimal directly (double rounding). The encoder writes the
    /// shortest `Float` decimal, so this single-rounded parse is what round-trips its exact bits.
    @inline(__always) @inlinable func float(_ i: Int) -> Float? {
        guard let (off, len) = numberSpan(i) else { return nil }
        return JSONNumber.parseFloat(bytes, off, len)
    }

    @inline(__always) @inlinable func integer<T: FixedWidthInteger>(_ i: Int, _ type: T.Type) -> T? {
        guard let (off, len) = numberSpan(i) else { return nil }
        if let v = JSONNumber.parseInteger(bytes, off, len, type) { return v }
        // Foundation parity: a Codable integer decode accepts an integral-valued number written in
        // float syntax (`100.0`, `1e2`) — `JSONDecoder` coerces via `T(exactly: Double)`. The exact
        // integer-syntax parse above is tried first; only a fractional/exponent (or out-of-range)
        // lexeme reaches this fallback, which succeeds solely when the value is integral and fits `T`.
        return T(exactly: JSONNumber.parseDouble(bytes, off, len))
    }

    /// The raw number lexeme at `i` (the exact source digits), or nil for a non-number node. Lets the
    /// decoder build a `Decimal` at full precision instead of routing through `Double`.
    @inline(__always) @inlinable func numberLexeme(_ i: Int) -> String? {
        guard let (off, len) = numberSpan(i) else { return nil }
        return String(decoding: UnsafeBufferPointer(start: bytes + off, count: len), as: UTF8.self)
    }

    @inlinable func string(_ i: Int) -> String? {
        let s = slot(i)
        guard Slot.tag(s) == JSONKind.string.rawValue else { return nil }
        return decodeString(s)
    }

    @inline(__always) @usableFromInline func decodeString(_ s: UInt64) -> String {
        let off = Slot.low(s)
        let len = Slot.length(s)
        assertBytes(off, len)
        if Slot.flags(s) & 1 == 0 {
            return String(decoding: UnsafeBufferPointer(start: bytes + off, count: len), as: UTF8.self)
        }
        return doc.isJSON5 ? JSONString.unescapeJSON5(bytes, off, len) : JSONString.unescape(bytes, off, len)
    }

    /// Whether the member key at tape index `i` is `key`, compared on raw bytes (decoded only when escaped). Every keyed lookup's
    /// comparison, so debug builds count them here (see `KeyComparisonCounter`).
    @inline(__always) func keyMatches(at i: Int, _ key: String) -> Bool {
        let ks = uncheckedSlot(i)
        let koff = Slot.low(ks)
        let klen = Slot.length(ks)
        assertBytes(koff, klen)
        #if DEBUG
            keyComparisons?.count += 1
        #endif
        return JSONKey.matches(bytes, koff, klen, escaped: Slot.flags(ks) & 1 == 1, json5: doc.isJSON5, key)
    }

    /// Index of the value slot for `key` within the object at `obj`, or nil, matching the JSON keys'
    /// raw bytes. Under a key-decoding strategy the keyed container looks keys up in
    /// `convertedMembers(of:)` instead.
    // Returns the LAST matching member (duplicate keys resolve last-value-wins,
    // consistent with `JSON.object` and JS / Foundation semantics).
    func memberValueIndex(of obj: Int, key: String) -> Int? {
        let c = Slot.count(slot(obj))
        var i = obj + 1
        var found: Int? = nil
        for _ in 0 ..< c {
            let valIdx = i + 1
            if keyMatches(at: i, key) {
                found = valIdx
                if keysAreUnique { break }  // unique keys → first match is the only match
            }
            i = uncheckedNextIndex(after: valIdx)
        }
        return found
    }

    /// The members of the object at `obj`, keyed by their keys converted under the key-decoding
    /// strategy (e.g. snake_case → camelCase) and mapped to their value indices; a later duplicate
    /// wins, as in `memberValueIndex`. A keyed container builds this once, so each lookup costs a hash
    /// instead of converting every key of the object again.
    func convertedMembers(of obj: Int) -> [String: Int] {
        let c = count(obj)
        var members = [String: Int](minimumCapacity: c)
        var i = obj + 1
        for _ in 0 ..< c {
            members[convertedKey(decodeString(uncheckedSlot(i)))] = i + 1
            i = uncheckedNextIndex(after: i + 1)
        }
        return members
    }

    private func convertedKey(_ raw: String) -> String {
        if let converted = convertedKeys[raw] { return converted }
        let converted = strategies.applyKeyDecoding(raw)
        if convertedKeys.count < 1024 { convertedKeys[raw] = converted }
        return converted
    }
}

extension JSONDocument {
    /// Runs `body` with a decode context over this document's buffers. The context's pointers are
    /// borrowed for this call only, so it is marked dead when `body` returns: a `Decoder` or container
    /// kept past that point traps on its next read instead of reading freed memory.
    func withDecodeContext<R>(
        userInfo: [CodingUserInfoKey: Any],
        strategies: DecodeStrategies,
        maxDecodeDepth: Int,
        _ body: (DecodeContext) throws -> R
    ) rethrows -> R {
        try withBuffers { bytes, byteCount, tape, tapeCount in
            let ctx = DecodeContext(
                doc: self,
                bytes: bytes,
                byteCount: byteCount,
                tape: tape,
                tapeCount: tapeCount,
                userInfo: userInfo,
                strategies: strategies,
                maxDecodeDepth: maxDecodeDepth
            )
            defer { ctx.isLive = false }
            return try body(ctx)
        }
    }
}

struct TapeDecoder: Decoder {
    let ctx: DecodeContext
    let index: Int
    let codingPath: [any CodingKey]
    var userInfo: [CodingUserInfoKey: Any] { ctx.userInfo }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        guard ctx.tag(index) == JSONKind.object.rawValue else { throw ctx.objectExpected(codingPath: codingPath) }
        let converted = ctx.keyConversionActive ? ctx.convertedMembers(of: index) : nil
        let hint = converted == nil ? ctx.openMemberHint(of: index) : -1
        return KeyedDecodingContainer(
            KeyedTapeDecodingContainer<Key>(
                ctx: ctx,
                index: index,
                codingPath: codingPath,
                convertedMembers: converted,
                hint: hint
            )
        )
    }

    func unkeyedContainer() throws -> any UnkeyedDecodingContainer {
        guard ctx.tag(index) == JSONKind.array.rawValue else {
            throw DecodingError.typeMismatch(
                [Any].self,
                .init(codingPath: codingPath, debugDescription: "Expected an array")
            )
        }
        return UnkeyedTapeDecodingContainer(ctx: ctx, containerIndex: index, codingPath: codingPath)
    }

    func singleValueContainer() throws -> any SingleValueDecodingContainer {
        SingleValueTapeDecodingContainer(ctx: ctx, index: index, codingPath: codingPath)
    }
}

// MARK: - Keyed

private struct KeyedTapeDecodingContainer<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let ctx: DecodeContext
    let index: Int
    let codingPath: [any CodingKey]
    /// Under a key-decoding strategy, the object's members by converted key (see `convertedMembers`);
    /// nil without one, when keys are matched on their raw bytes.
    let convertedMembers: [String: Int]?
    /// The context's hint slot for this object (see MemberHints.swift), or -1 to scan from the first member.
    let hint: Int

    var allKeys: [Key] {
        var out: [Key] = []
        let c = ctx.count(index)
        out.reserveCapacity(c)
        var i = index + 1
        for _ in 0 ..< c {
            let key = ctx.strategies.applyKeyDecoding(ctx.decodeString(ctx.uncheckedSlot(i)))
            if let k = Key(stringValue: key) { out.append(k) }
            i = ctx.uncheckedNextIndex(after: i + 1)
        }
        return out
    }

    func contains(_ key: Key) -> Bool { memberValueIndex(key) != nil }

    func decodeNil(forKey key: Key) throws -> Bool {
        let vi = try requireIndex(key)
        return ctx.isNull(vi)
    }

    /// The value of `key` read by `read`, a type mismatch when `read` gives nil.
    @inline(__always) private func scalar<T>(_ type: T.Type, _ key: Key, _ read: (Int) -> T?) throws -> T {
        let vi = try requireIndex(key)
        guard let value = read(vi) else { throw mismatch(type, key) }
        return value
    }

    func decode(_ type: Bool.Type, forKey key: Key) throws -> Bool { try scalar(type, key) { ctx.bool($0) } }

    func decode(_ type: String.Type, forKey key: Key) throws -> String { try scalar(type, key) { ctx.string($0) } }

    func decode(_ type: Double.Type, forKey key: Key) throws -> Double {
        try scalar(type, key) { ctx.decodeFloatingPoint($0) }
    }

    func decode(_ type: Float.Type, forKey key: Key) throws -> Float { try scalar(type, key) { ctx.decodeFloat($0) } }

    // @dolly:disable near-clone -- the ten fixed-width integer requirements of the Codable container protocol, one line each; no default implementations exist
    func decode(_ type: Int.Type, forKey key: Key) throws -> Int { try integer(type, key) }
    func decode(_ type: Int8.Type, forKey key: Key) throws -> Int8 { try integer(type, key) }
    func decode(_ type: Int16.Type, forKey key: Key) throws -> Int16 { try integer(type, key) }
    func decode(_ type: Int32.Type, forKey key: Key) throws -> Int32 { try integer(type, key) }
    func decode(_ type: Int64.Type, forKey key: Key) throws -> Int64 { try integer(type, key) }
    func decode(_ type: UInt.Type, forKey key: Key) throws -> UInt { try integer(type, key) }
    func decode(_ type: UInt8.Type, forKey key: Key) throws -> UInt8 { try integer(type, key) }
    func decode(_ type: UInt16.Type, forKey key: Key) throws -> UInt16 { try integer(type, key) }
    func decode(_ type: UInt32.Type, forKey key: Key) throws -> UInt32 { try integer(type, key) }
    func decode(_ type: UInt64.Type, forKey key: Key) throws -> UInt64 { try integer(type, key) }
    // @dolly:enable near-clone

    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T {
        let vi = try requireIndex(key)
        do {
            return try ctx.decodeValue(T.self, at: vi)
        } catch let error as DecodingError {
            throw error.prefixed(codingPath + [key])
        }
    }

    func nestedContainer<NK: CodingKey>(keyedBy type: NK.Type, forKey key: Key) throws -> KeyedDecodingContainer<NK> {
        let vi = try requireIndex(key)
        return try TapeDecoder(ctx: ctx, index: vi, codingPath: codingPath + [key]).container(keyedBy: type)
    }

    func nestedUnkeyedContainer(forKey key: Key) throws -> any UnkeyedDecodingContainer {
        let vi = try requireIndex(key)
        return try TapeDecoder(ctx: ctx, index: vi, codingPath: codingPath + [key]).unkeyedContainer()
    }

    func superDecoder() throws -> any Decoder {
        TapeDecoder(ctx: ctx, index: index, codingPath: codingPath)
    }

    func superDecoder(forKey key: Key) throws -> any Decoder {
        TapeDecoder(ctx: ctx, index: try requireIndex(key), codingPath: codingPath + [key])
    }

    @inline(__always) private func memberValueIndex(_ key: Key) -> Int? {
        guard let convertedMembers else {
            if hint >= 0, let found = ctx.hintedMemberValueIndex(of: index, key: key.stringValue, slot: hint) {
                return found
            }
            return ctx.memberValueIndex(of: index, key: key.stringValue)
        }
        return convertedMembers[key.stringValue]
    }

    @inline(__always) private func requireIndex(_ key: Key) throws -> Int {
        guard let vi = memberValueIndex(key) else {
            throw DecodingError.keyNotFound(
                key,
                .init(codingPath: codingPath, debugDescription: "No value for key \(key.stringValue)")
            )
        }
        return vi
    }

    @inline(__always) private func integer<T: FixedWidthInteger>(_ type: T.Type, _ key: Key) throws -> T {
        let vi = try requireIndex(key)
        guard let n = ctx.integer(vi, type) else { throw mismatch(type, key) }
        return n
    }

    private func mismatch(_ type: Any.Type, _ key: Key) -> DecodingError {
        DecodingError.typeMismatch(type, .init(codingPath: codingPath + [key], debugDescription: "Expected \(type)"))
    }
}

// MARK: - Unkeyed (no array materialization; walks the tape via a cursor)

private struct UnkeyedTapeDecodingContainer: UnkeyedDecodingContainer {
    let ctx: DecodeContext
    let containerIndex: Int
    let codingPath: [any CodingKey]
    let total: Int
    var currentIndex = 0
    var cursor: Int

    init(ctx: DecodeContext, containerIndex: Int, codingPath: [any CodingKey]) {
        self.ctx = ctx
        self.containerIndex = containerIndex
        self.codingPath = codingPath
        self.total = ctx.count(containerIndex)
        self.cursor = containerIndex + 1
    }

    var count: Int? { total }
    var isAtEnd: Bool { currentIndex >= total }

    @inline(__always) private mutating func advance() {
        cursor = ctx.nextIndex(after: cursor)
        currentIndex += 1
    }

    mutating func decodeNil() throws -> Bool {
        guard !isAtEnd else { throw end(Any?.self) }
        if ctx.isNull(cursor) {
            advance()
            return true
        }
        return false
    }

    mutating func decode(_ type: Bool.Type) throws -> Bool { try scalar { c, i in c.bool(i) } }
    mutating func decode(_ type: String.Type) throws -> String { try scalar { c, i in c.string(i) } }
    mutating func decode(_ type: Double.Type) throws -> Double { try scalar { c, i in c.decodeFloatingPoint(i) } }
    mutating func decode(_ type: Float.Type) throws -> Float {
        try scalar { c, i in c.decodeFloat(i) }
    }
    // @dolly:disable near-clone -- the ten fixed-width integer requirements of the Codable container protocol, one line each; no default implementations exist
    mutating func decode(_ type: Int.Type) throws -> Int { try scalar { c, i in c.integer(i, type) } }
    mutating func decode(_ type: Int8.Type) throws -> Int8 { try scalar { c, i in c.integer(i, type) } }
    mutating func decode(_ type: Int16.Type) throws -> Int16 { try scalar { c, i in c.integer(i, type) } }
    mutating func decode(_ type: Int32.Type) throws -> Int32 { try scalar { c, i in c.integer(i, type) } }
    mutating func decode(_ type: Int64.Type) throws -> Int64 { try scalar { c, i in c.integer(i, type) } }
    mutating func decode(_ type: UInt.Type) throws -> UInt { try scalar { c, i in c.integer(i, type) } }
    mutating func decode(_ type: UInt8.Type) throws -> UInt8 { try scalar { c, i in c.integer(i, type) } }
    mutating func decode(_ type: UInt16.Type) throws -> UInt16 { try scalar { c, i in c.integer(i, type) } }
    mutating func decode(_ type: UInt32.Type) throws -> UInt32 { try scalar { c, i in c.integer(i, type) } }
    mutating func decode(_ type: UInt64.Type) throws -> UInt64 { try scalar { c, i in c.integer(i, type) } }
    // @dolly:enable near-clone

    mutating func decode<T: Decodable>(_ type: T.Type) throws -> T {
        guard !isAtEnd else { throw end(type) }
        let at = cursor
        let position = currentIndex
        advance()
        do {
            return try ctx.decodeValue(T.self, at: at)
        } catch let error as DecodingError {
            throw error.prefixed(codingPath + [IndexKey(position)])
        }
    }

    mutating func nestedContainer<NK: CodingKey>(keyedBy type: NK.Type) throws -> KeyedDecodingContainer<NK> {
        let decoder = try nextDecoder()
        return try decoder.container(keyedBy: type)
    }

    mutating func nestedUnkeyedContainer() throws -> any UnkeyedDecodingContainer {
        let decoder = try nextDecoder()
        return try decoder.unkeyedContainer()
    }

    mutating func superDecoder() throws -> any Decoder { try nextDecoder() }

    /// A decoder for the next element, whose path ends with the element's position.
    private mutating func nextDecoder() throws -> TapeDecoder {
        guard !isAtEnd else { throw end(Any.self) }
        let decoder = TapeDecoder(ctx: ctx, index: cursor, codingPath: codingPath + [IndexKey(currentIndex)])
        advance()
        return decoder
    }

    @inline(__always) private mutating func scalar<T>(_ extract: (DecodeContext, Int) -> T?) throws -> T {
        guard !isAtEnd else { throw end(T.self) }
        let c = ctx
        let at = cursor
        guard let result = extract(c, at) else {
            throw DecodingError.typeMismatch(
                T.self,
                .init(codingPath: codingPath + [IndexKey(currentIndex)], debugDescription: "Expected \(T.self)")
            )
        }
        advance()
        return result
    }

    private func end(_ type: Any.Type) -> DecodingError {
        DecodingError.valueNotFound(
            type,
            .init(codingPath: codingPath + [IndexKey(currentIndex)], debugDescription: "Unkeyed container is at end")
        )
    }
}

// MARK: - Single value

private struct SingleValueTapeDecodingContainer: SingleValueDecodingContainer {
    let ctx: DecodeContext
    let index: Int
    let codingPath: [any CodingKey]

    func decodeNil() -> Bool { ctx.isNull(index) }

    func decode(_ type: Bool.Type) throws -> Bool { try value(ctx.bool(index), type) }
    func decode(_ type: String.Type) throws -> String { try value(ctx.string(index), type) }
    func decode(_ type: Double.Type) throws -> Double { try value(ctx.decodeFloatingPoint(index), type) }
    func decode(_ type: Float.Type) throws -> Float { try value(ctx.decodeFloat(index), type) }
    // @dolly:disable near-clone -- the ten fixed-width integer requirements of the Codable container protocol, one line each; no default implementations exist
    func decode(_ type: Int.Type) throws -> Int { try value(ctx.integer(index, type), type) }
    func decode(_ type: Int8.Type) throws -> Int8 { try value(ctx.integer(index, type), type) }
    func decode(_ type: Int16.Type) throws -> Int16 { try value(ctx.integer(index, type), type) }
    func decode(_ type: Int32.Type) throws -> Int32 { try value(ctx.integer(index, type), type) }
    func decode(_ type: Int64.Type) throws -> Int64 { try value(ctx.integer(index, type), type) }
    func decode(_ type: UInt.Type) throws -> UInt { try value(ctx.integer(index, type), type) }
    func decode(_ type: UInt8.Type) throws -> UInt8 { try value(ctx.integer(index, type), type) }
    func decode(_ type: UInt16.Type) throws -> UInt16 { try value(ctx.integer(index, type), type) }
    func decode(_ type: UInt32.Type) throws -> UInt32 { try value(ctx.integer(index, type), type) }
    func decode(_ type: UInt64.Type) throws -> UInt64 { try value(ctx.integer(index, type), type) }
    // @dolly:enable near-clone

    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        do {
            return try ctx.decodeValue(T.self, at: index)
        } catch let error as DecodingError {
            throw error.prefixed(codingPath)
        }
    }

    private func value<T>(_ v: T?, _ type: Any.Type) throws -> T {
        guard let v else {
            throw DecodingError.typeMismatch(type, .init(codingPath: codingPath, debugDescription: "Expected \(type)"))
        }
        return v
    }
}
