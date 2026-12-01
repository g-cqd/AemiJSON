import AemiJSONEngine
import AemiKernel

#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

// Direct-streaming Encoder: writes JSON straight into one shared JSONWriter as
// `encode(to:)` runs — no reference tree, no value tree. Containers are closed
// lazily: before writing a member at frame depth `d`, any still-open deeper
// frames (completed children) are closed. Assumes well-behaved sequential,
// properly-nested Codable usage (universal for synthesized + hand-written
// conformances); does not rely on `deinit`.
final class EncodeState {
    let w: JSONWriter
    let options: JSONEncodingOptions
    let strategies: EncodeStrategies
    let userInfo: [CodingUserInfoKey: Any]
    /// Single-pass pretty printing. When set, `beginMember`/`closeDownTo` interleave newline +
    /// `depth * 2` spaces and keys are written `"k" : v`, byte-identical to `JSON.encodedBytes`'
    /// pretty style — so the encoder never re-parses to indent (sorted output still does, since the
    /// streaming writer can't reorder members).
    let pretty: Bool
    // The frame stacks and the depth are exempt from the run-time exclusivity check, like the writer's buffer (roadmap 0003): each access
    // is a push, a pop, or one element read or bumped in place, and none spans a call into user code.
    @exclusivity(unchecked) var kinds: [Bool] = []  // true = object, false = array
    @exclusivity(unchecked) var counts: [Int] = []
    // Symmetric with the decoder's `maxDecodeDepth`: the Codable encode path is unavoidably
    // recursive (`encodeValue` → `value.encode(to:)` → a container → `encodeValue`), so a
    // recursive / self-referential `Encodable` would overflow the native stack. `encodeValue` bumps
    // `encodeDepth` on entry and throws past `maxEncodeDepth`. The depth is threaded across the
    // `EncodeState` ↔ `_JSONByteWriter` (fast-path) boundary so it can't be reset mid-recursion.
    @exclusivity(unchecked) var encodeDepth = 0
    let maxEncodeDepth: Int
    /// The container each live `TapeEncoder` has opened, by its slot: `noContainer`, `singleValueSlot`, or a frame shifted left once
    /// with the low bit set for an object. Encoders are values (an encoder per value was a class, and half a Codable encode's mallocs),
    /// so the state they used to hold lives here. Exempt from the run-time exclusivity check like the frame stacks.
    @exclusivity(unchecked) var encoders: [Int] = []
    static let noContainer = -1
    static let singleValueSlot = -2

    init(
        _ w: JSONWriter,
        options: JSONEncodingOptions = .rfc8259,
        strategies: EncodeStrategies = EncodeStrategies(),
        userInfo: [CodingUserInfoKey: Any] = [:],
        maxEncodeDepth: Int = 2048,
        pretty: Bool = false
    ) {
        self.w = w
        self.options = options
        self.strategies = strategies
        self.userInfo = userInfo
        self.maxEncodeDepth = maxEncodeDepth
        self.pretty = pretty
    }

    @inline(__always) func appendDouble(_ v: Double) throws {
        try JSONOutput.appendDouble(v, options: options, to: &w.bytes)
    }

    @inline(__always) func appendFloat(_ v: Float) throws {
        try JSONOutput.appendFloat(v, options: options, to: &w.bytes)
    }

    /// True when a key-encoding strategy is set, which forces the generic path so the transform in
    /// `KeyedTapeEncodingContainer.member` applies to every object key (the fast writer can't).
    var keyStrategyActive: Bool {
        if case .useDefaultKeys = strategies.key { return false }
        return true
    }

    /// Convert a `CodingKey` string to its JSON form under the active key-encoding strategy.
    func transformedKey(_ key: String) -> String {
        switch strategies.key {
            case .useDefaultKeys: return key
            case .convertToSnakeCase: return KeyCoding.toSnakeCase(key)
            case .custom(let transform): return transform(key)
        }
    }

    /// Central value dispatch: `Date`/`Data` are intercepted by type and routed through their
    /// configured strategy before the fast path or generic `encode(to:)`, matching Foundation. The
    /// fast path is skipped when a key strategy is active so keys flow through `member`.
    func encodeValue<T: Encodable>(_ value: T) throws {
        encodeDepth += 1
        defer { encodeDepth -= 1 }
        guard encodeDepth <= maxEncodeDepth else { throw EncodingError.nestingTooDeep(value, maxDepth: maxEncodeDepth) }
        // Metatype compares first: a cast to `Date` or to an existential is a runtime call per value, and a cast that succeeds into
        // `any AemiJSONFastEncodable` boxes a value larger than the existential's inline buffer.
        if T.self == Date.self, let date = value as? Date {
            try encodeDate(date)
        } else if T.self == Data.self, let data = value as? Data {
            try encodeData(data)
        } else if T.self == Decimal.self, let decimal = value as? Decimal {
            try encodeDecimal(decimal)
        } else if T.self == URL.self, let url = value as? URL {
            w.writeString(url.absoluteString)
        } else if !pretty, !keyStrategyActive, let fastType = T.self as? any AemiJSONFastEncodable.Type {
            // The fast writer (`_JSONByteWriter`) is compact-only, so pretty output takes the generic
            // container path (which threads the indent through `beginMember`/`closeDownTo`); a
            // `@JSONCodable` type keeps its standard `Encodable` conformance for exactly this fallback.
            try encodeFast(value, as: fastType)
        } else {
            try withEncoder { try value.encode(to: $0) }
        }
    }

    /// Runs `body` with a fresh encoder; its slot, and those of any encoder handed out below it (`superEncoder`), end with the call.
    @inline(__always) func withEncoder(_ body: (TapeEncoder) throws -> Void) rethrows {
        let base = encoders.count
        encoders.append(Self.noContainer)
        defer { encoders.removeLast(encoders.count - base) }
        try body(TapeEncoder(state: self, slot: base, codingPath: []))
    }

    /// An encoder for a `superEncoder` call, whose use the protocol does not scope: its slot lives until the enclosing value ends.
    func makeEncoder(codingPath: [any CodingKey]) -> TapeEncoder {
        encoders.append(Self.noContainer)
        return TapeEncoder(state: self, slot: encoders.count - 1, codingPath: codingPath)
    }

    /// Runs `body`, an `EncodingError` from it reported under `prefix` (see CodingPaths.swift). The prefix is built only on that error.
    @inline(__always) func under<R>(_ prefix: @autoclosure () -> [any CodingKey], _ body: () throws -> R) throws -> R {
        do {
            return try body()
        } catch let error as EncodingError {
            throw error.prefixed(prefix())
        }
    }

    func encodeDate(_ date: Date) throws {
        switch strategies.date {
            case .deferredToDate:
                try withEncoder { try date.encode(to: $0) }
            case .secondsSince1970:
                try appendDouble(date.timeIntervalSince1970)
            case .millisecondsSince1970:
                try appendDouble(date.timeIntervalSince1970 * 1000)
            case .iso8601:
                // `Date.ISO8601FormatStyle` (Sendable, allocation-free) replaces the non-Sendable
                // `ISO8601DateFormatter`; its default output is byte-identical to Foundation's `.iso8601`.
                w.writeString(date.formatted(.iso8601))
            #if !canImport(FoundationEssentials)  // DateFormatter is corelibs-only
                case .formatted(let formatter):
                    w.writeString(formatter.string(from: date))
            #endif
            case .custom(let body):
                try withEncoder { try body(date, $0) }
        }
    }

    func encodeData(_ data: Data) throws {
        switch strategies.data {
            case .deferredToData:
                try withEncoder { try data.encode(to: $0) }
            case .base64:
                w.writeString(data.base64EncodedString())
            case .custom(let body):
                try withEncoder { try body(data, $0) }
        }
    }

    /// Emit a `Decimal` as a JSON number, exactly (`Decimal.description` is always a valid,
    /// locale-independent JSON number literal). Matches Foundation, which special-cases `Decimal`
    /// rather than serializing its keyed `Codable` form. `NaN` has no JSON representation.
    func encodeDecimal(_ decimal: Decimal) throws {
        guard !decimal.isNaN else {
            throw EncodingError.invalidValue(
                decimal,
                .init(codingPath: [], debugDescription: "Decimal.nan cannot be represented in JSON")
            )
        }
        w.bytes.append(contentsOf: decimal.description.utf8)
    }

    @inline(__always) func open(object: Bool) -> Int {
        w.byte(object ? 0x7B : 0x5B)
        kinds.append(object)
        counts.append(0)
        return kinds.count - 1
    }

    @inline(__always) func closeDownTo(_ target: Int) {
        while kinds.count > target {
            let frame = kinds.count - 1
            let isObject = kinds.removeLast()
            let count = counts.removeLast()
            // A non-empty container breaks before its closing brace (`[]`/`{}` stay on one line).
            if pretty, count > 0 { w.newlineIndent(frame) }
            w.byte(isObject ? 0x7D : 0x5D)
        }
    }

    @inline(__always) func beginMember(_ frame: Int) {
        closeDownTo(frame + 1)
        if counts[frame] > 0 { w.byte(0x2C) }
        if pretty { w.newlineIndent(frame + 1) }
        counts[frame] += 1
    }

    /// Write an object key — `"k":` compact, `"k" : ` pretty — sharing `JSONWriter`'s indent policy
    /// so the streaming encoder, the `JSONValue` walk, and the `JSON` cursor all agree byte-for-byte.
    @inline(__always) func writeMemberKey(_ key: String) {
        if pretty { w.writeKeyPretty(key) } else { w.writeKey(key) }
    }

    /// Bridge a fast-path value nested inside a generic encode: move the shared buffer
    /// into a value `_JSONByteWriter` (so its appends don't trigger CoW), then move back.
    @inline(__always) func encodeFast<T, F: AemiJSONFastEncodable>(_ value: T, as _: F.Type) throws {
        // `T` is `F`: the cast only names the conformance, without boxing the value.
        guard let fast = value as? F else { preconditionFailure("AemiJSON: \(T.self) is not \(F.self)") }
        try encodeFast(fast)
    }

    @inline(__always) func encodeFast<F: AemiJSONFastEncodable>(_ fast: F) throws {
        var bw = _JSONByteWriter(capacity: 256, options: options, maxDepth: maxEncodeDepth)
        bw.depth = encodeDepth  // continue the depth count into the fast writer (no reset)
        try fast.__adjsonEncode(into: &bw)
        bw.sink.withUnsafeBytes { buf in w.bytes.append(contentsOf: buf) }
    }
}

/// The `Encoder` handed to `encode(to:)`: the shared state, a slot in its `encoders` and the path below the value being encoded (empty but
/// for a `superEncoder`), three words, so the existential holds it inline.
struct TapeEncoder: Encoder {
    let state: EncodeState
    let slot: Int
    let codingPath: [any CodingKey]
    var userInfo: [CodingUserInfoKey: Any] { state.userInfo }

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
        let current = state.encoders[slot]
        let frame: Int
        if current == EncodeState.noContainer {
            frame = state.open(object: true)
            state.encoders[slot] = frame << 1 | 1
        } else {
            precondition(current >= 0 && current & 1 == 1, "Encoder already requested a different container type.")
            frame = current >> 1
        }
        return KeyedEncodingContainer(
            KeyedTapeEncodingContainer<Key>(state: state, frame: frame, codingPath: codingPath)
        )
    }

    func unkeyedContainer() -> any UnkeyedEncodingContainer {
        let current = state.encoders[slot]
        let frame: Int
        if current == EncodeState.noContainer {
            frame = state.open(object: false)
            state.encoders[slot] = frame << 1
        } else {
            precondition(current >= 0 && current & 1 == 0, "Encoder already requested a different container type.")
            frame = current >> 1
        }
        return UnkeyedTapeEncodingContainer(state: state, frame: frame, codingPath: codingPath)
    }

    func singleValueContainer() -> any SingleValueEncodingContainer {
        let current = state.encoders[slot]
        precondition(
            current == EncodeState.noContainer || current == EncodeState.singleValueSlot,
            "Encoder already requested a different container type."
        )
        state.encoders[slot] = EncodeState.singleValueSlot
        return SingleValueTapeEncodingContainer(state: state, codingPath: codingPath)
    }
}

// MARK: - Keyed

private struct KeyedTapeEncodingContainer<Key: CodingKey>: KeyedEncodingContainerProtocol {
    let state: EncodeState
    let frame: Int
    let codingPath: [any CodingKey]

    @inline(__always) func member(_ key: Key) {
        state.beginMember(frame)
        state.writeMemberKey(state.transformedKey(key.stringValue))
    }

    mutating func encodeNil(forKey key: Key) {
        member(key)
        state.w.writeNull()
    }
    mutating func encode(_ v: Bool, forKey key: Key) {
        member(key)
        state.w.writeBool(v)
    }
    mutating func encode(_ v: String, forKey key: Key) {
        member(key)
        state.w.writeString(v)
    }
    mutating func encode(_ v: Double, forKey key: Key) throws {
        member(key)
        try state.under(codingPath + [key]) { try state.appendDouble(v) }
    }
    mutating func encode(_ v: Float, forKey key: Key) throws {
        member(key)
        try state.under(codingPath + [key]) { try state.appendFloat(v) }
    }
    /// An integer member: every fixed-width integer is written the same way.
    @inline(__always) private mutating func integer(_ v: some FixedWidthInteger, _ key: Key) {
        member(key)
        state.w.writeInteger(v)
    }
    // @dolly:disable near-clone -- the ten fixed-width integer requirements of the Codable container protocol, one line each; no default implementations exist
    mutating func encode(_ v: Int, forKey key: Key) { integer(v, key) }
    mutating func encode(_ v: Int8, forKey key: Key) { integer(v, key) }
    mutating func encode(_ v: Int16, forKey key: Key) { integer(v, key) }
    mutating func encode(_ v: Int32, forKey key: Key) { integer(v, key) }
    mutating func encode(_ v: Int64, forKey key: Key) { integer(v, key) }
    mutating func encode(_ v: UInt, forKey key: Key) { integer(v, key) }
    mutating func encode(_ v: UInt8, forKey key: Key) { integer(v, key) }
    mutating func encode(_ v: UInt16, forKey key: Key) { integer(v, key) }
    mutating func encode(_ v: UInt32, forKey key: Key) { integer(v, key) }
    mutating func encode(_ v: UInt64, forKey key: Key) { integer(v, key) }
    // @dolly:enable near-clone

    mutating func encode<T: Encodable>(_ v: T, forKey key: Key) throws {
        member(key)
        try state.under(codingPath + [key]) { try state.encodeValue(v) }
    }

    mutating func nestedContainer<NK: CodingKey>(
        keyedBy keyType: NK.Type,
        forKey key: Key
    ) -> KeyedEncodingContainer<NK> {
        member(key)
        let f = state.open(object: true)
        return KeyedEncodingContainer(
            KeyedTapeEncodingContainer<NK>(state: state, frame: f, codingPath: codingPath + [key])
        )
    }

    mutating func nestedUnkeyedContainer(forKey key: Key) -> any UnkeyedEncodingContainer {
        member(key)
        let f = state.open(object: false)
        return UnkeyedTapeEncodingContainer(state: state, frame: f, codingPath: codingPath + [key])
    }

    mutating func superEncoder() -> any Encoder {
        // Foundation encodes the superclass under a literal "super" key. Without one, the returned
        // encoder would write a value into the open object with no preceding key — malformed JSON.
        state.beginMember(frame)
        state.writeMemberKey(state.transformedKey("super"))
        return state.makeEncoder(codingPath: codingPath + [MemberKey("super")])
    }
    mutating func superEncoder(forKey key: Key) -> any Encoder {
        member(key)
        return state.makeEncoder(codingPath: codingPath + [key])
    }
}

// MARK: - Unkeyed

private struct UnkeyedTapeEncodingContainer: UnkeyedEncodingContainer {
    let state: EncodeState
    let frame: Int
    let codingPath: [any CodingKey]
    var count: Int { state.counts[frame] }

    @inline(__always) func elem() { state.beginMember(frame) }

    mutating func encodeNil() {
        elem()
        state.w.writeNull()
    }
    mutating func encode(_ v: Bool) {
        elem()
        state.w.writeBool(v)
    }
    mutating func encode(_ v: String) {
        elem()
        state.w.writeString(v)
    }
    mutating func encode(_ v: Double) throws {
        let position = count
        elem()
        try state.under(codingPath + [IndexKey(position)]) { try state.appendDouble(v) }
    }
    mutating func encode(_ v: Float) throws {
        let position = count
        elem()
        try state.under(codingPath + [IndexKey(position)]) { try state.appendFloat(v) }
    }
    /// An integer element: every fixed-width integer is written the same way.
    @inline(__always) private mutating func integer(_ v: some FixedWidthInteger) {
        elem()
        state.w.writeInteger(v)
    }
    // @dolly:disable near-clone -- the ten fixed-width integer requirements of the Codable container protocol, one line each; no default implementations exist
    mutating func encode(_ v: Int) { integer(v) }
    mutating func encode(_ v: Int8) { integer(v) }
    mutating func encode(_ v: Int16) { integer(v) }
    mutating func encode(_ v: Int32) { integer(v) }
    mutating func encode(_ v: Int64) { integer(v) }
    mutating func encode(_ v: UInt) { integer(v) }
    mutating func encode(_ v: UInt8) { integer(v) }
    mutating func encode(_ v: UInt16) { integer(v) }
    mutating func encode(_ v: UInt32) { integer(v) }
    mutating func encode(_ v: UInt64) { integer(v) }
    // @dolly:enable near-clone

    mutating func encode<T: Encodable>(_ v: T) throws {
        let position = count
        elem()
        try state.under(codingPath + [IndexKey(position)]) { try state.encodeValue(v) }
    }

    mutating func nestedContainer<NK: CodingKey>(keyedBy keyType: NK.Type) -> KeyedEncodingContainer<NK> {
        let path = codingPath + [IndexKey(count)]
        elem()
        let f = state.open(object: true)
        return KeyedEncodingContainer(KeyedTapeEncodingContainer<NK>(state: state, frame: f, codingPath: path))
    }

    mutating func nestedUnkeyedContainer() -> any UnkeyedEncodingContainer {
        let path = codingPath + [IndexKey(count)]
        elem()
        let f = state.open(object: false)
        return UnkeyedTapeEncodingContainer(state: state, frame: f, codingPath: path)
    }

    mutating func superEncoder() -> any Encoder {
        let path = codingPath + [IndexKey(count)]
        elem()
        return state.makeEncoder(codingPath: path)
    }
}

// MARK: - Single value

private struct SingleValueTapeEncodingContainer: SingleValueEncodingContainer {
    let state: EncodeState
    let codingPath: [any CodingKey]

    mutating func encodeNil() { state.w.writeNull() }
    mutating func encode(_ v: Bool) { state.w.writeBool(v) }
    mutating func encode(_ v: String) { state.w.writeString(v) }
    mutating func encode(_ v: Double) throws {
        try state.under(codingPath) { try state.appendDouble(v) }
    }
    mutating func encode(_ v: Float) throws {
        try state.under(codingPath) { try state.appendFloat(v) }
    }
    // @dolly:disable near-clone -- the ten fixed-width integer requirements of the Codable container protocol, one line each; no default implementations exist
    mutating func encode(_ v: Int) { state.w.writeInteger(v) }
    mutating func encode(_ v: Int8) { state.w.writeInteger(v) }
    mutating func encode(_ v: Int16) { state.w.writeInteger(v) }
    mutating func encode(_ v: Int32) { state.w.writeInteger(v) }
    mutating func encode(_ v: Int64) { state.w.writeInteger(v) }
    mutating func encode(_ v: UInt) { state.w.writeInteger(v) }
    mutating func encode(_ v: UInt8) { state.w.writeInteger(v) }
    mutating func encode(_ v: UInt16) { state.w.writeInteger(v) }
    mutating func encode(_ v: UInt32) { state.w.writeInteger(v) }
    mutating func encode(_ v: UInt64) { state.w.writeInteger(v) }
    // @dolly:enable near-clone

    mutating func encode<T: Encodable>(_ v: T) throws {
        try state.under(codingPath) { try state.encodeValue(v) }
    }
}
