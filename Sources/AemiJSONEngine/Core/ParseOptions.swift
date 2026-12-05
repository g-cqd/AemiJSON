/// Controls how strictly input is validated and how edge cases are handled.
/// The default (`.strict`) conforms to RFC 8259 / ECMA-404 / ISO-IEC 21778.
public struct JSONParseOptions: Sendable {
    public enum Validation: Sendable {
        /// RFC 8259 grammar: strict numbers, validated escapes, well-formed UTF-8.
        case strict
        /// Permissive scanning (faster, accepts some malformed input). Strings are not re-validated,
        /// so escape sequences may pass through without RFC-conformant decoding — lenient string
        /// output can therefore differ from strict decoding. It remains memory-safe.
        case lenient
        /// JSON5 (json5.org): a superset of JSON that also accepts line (`//`) and block (`/* */`)
        /// comments, single-quoted and unquoted (identifier) object keys, single-quoted strings,
        /// trailing commas, leading `+`, leading/trailing decimal points (`.5`, `5.`), hexadecimal
        /// numbers (`0xFF`), and `Infinity` / `-Infinity` / `NaN`. White space includes U+00A0, U+FEFF
        /// and the Unicode space separators, and U+2028 / U+2029 end a `//` comment (json5.org §6, §8).
        /// A decimal integer part is `0` or a non-zero digit then digits, so `01` is rejected. UTF-8 is
        /// validated as in strict mode. Matches `Foundation.JSONDecoder.allowsJSON5`.
        case json5
    }

    public enum DuplicateKeyStrategy: Sendable {
        /// Keep the last value for a repeated object key (matches JS / Foundation).
        case useLast
        /// Reject objects containing duplicate keys (RFC 7493 I-JSON), throwing
        /// ``JSONError/duplicateKey(at:)`` at the second spelling.
        ///
        /// Keys are compared by their decoded bytes, so `"a"` and `"\u0061"` are one key, as are `'a'`,
        /// `"a"` and an unquoted `a` in JSON5. Keys that differ in code points are different keys even
        /// when they normalize alike (`é` and `e` + U+0301). A document accepted under this strategy has no
        /// two keys a lookup could confuse, so a lookup returns the one value there is. Keys without an
        /// escape (the common case) are hashed and compared in place; only an escaped key is decoded, into
        /// one reused buffer.
        case throwError
    }

    public var validation: Validation
    public var duplicateKeys: DuplicateKeyStrategy
    /// Restrict numbers to the IEEE-754 double domain (RFC 7493 I-JSON §2.2): an integer literal
    /// whose magnitude exceeds 2^53−1 is rejected (it can't survive a round-trip through a double),
    /// and any number whose value overflows to ±∞ (e.g. `1e400`) is rejected. Off for strict /
    /// lenient, which accept the full RFC 8259 number grammar; enabled by the `.iJSON` preset.
    public var restrictsNumbersToIEEE754: Bool
    /// Reject Unicode noncharacters (`U+FDD0...U+FDEF` and `U+nFFFE`/`U+nFFFF` across planes
    /// `0...16`) in strings and object keys, whether encoded as raw UTF-8 or `\uXXXX` escapes
    /// (RFC 7493 I-JSON §2.1). Off for `.strict` / `.lenient` / `.json5` (RFC 8259 allows
    /// noncharacters); enabled by `.iJSON`.
    public var rejectsNoncharacters: Bool
    /// Assume the top level of the input is an object even when it isn't wrapped in braces, so
    /// `"a":1,"b":2` parses as `{"a":1,"b":2}` (Foundation's `JSONDecoder.assumesTopLevelDictionary`;
    /// an extension to JSON5). Input that already starts with `{` is parsed unchanged — so a single
    /// unmatched brace (`{…` or `…}`) is still rejected. Off by default.
    public var assumesTopLevelDictionary: Bool
    /// Maximum container nesting accepted while parsing. The tape parser, lazy navigation,
    /// ``JSONValue`` materialization/serialization, and JSONPath evaluation are all iterative, so
    /// they stay safe at any depth. The recursive consumers carry their own, lower caps (the Codable
    /// decoder's `maxDecodingDepth`, schema validation's), but a materialized ``JSONValue`` tree is
    /// still released recursively; the default (512) keeps that within a 512 KiB thread's stack, with
    /// room to spare in a debug build. Raising it for untrusted input risks a stack overflow when
    /// such a tree is released; keep it modest unless the source is trusted.
    public var maxDepth: Int
    /// Record each container's raw source byte span (opening bracket through closing bracket)
    /// during the parse, enabling ``JSON/withRawJSONBytes(_:)`` on object/array nodes — the
    /// zero-copy "hand me the untouched subtree text" accessor (scalars need no recording; their
    /// slots already carry offsets). Off by default: recording appends one entry per container to
    /// two arrays (measured at roughly 5–15% over a plain parse on container-dense inputs), so only
    /// opt in when raw subtree extraction is actually consumed — e.g. a JSON-RPC router forwarding
    /// `result`/`params` payloads verbatim. A typed decode of a node needs no spans:
    /// `AemiJSON.JSONDecoder` decodes a ``JSON`` node straight from the tape.
    public var recordsContainerSpans: Bool

    public init(
        validation: Validation = .strict,
        duplicateKeys: DuplicateKeyStrategy = .useLast,
        maxDepth: Int = 512,
        restrictsNumbersToIEEE754: Bool = false,
        rejectsNoncharacters: Bool = false,
        assumesTopLevelDictionary: Bool = false,
        recordsContainerSpans: Bool = false
    ) {
        self.validation = validation
        self.duplicateKeys = duplicateKeys
        self.maxDepth = maxDepth
        self.restrictsNumbersToIEEE754 = restrictsNumbersToIEEE754
        self.rejectsNoncharacters = rejectsNoncharacters
        self.assumesTopLevelDictionary = assumesTopLevelDictionary
        self.recordsContainerSpans = recordsContainerSpans
    }

    /// RFC 8259 strict syntax, duplicate keys keep the last value. The default.
    public static let strict = JSONParseOptions(validation: .strict, duplicateKeys: .useLast)

    /// Permissive scanning for inputs that bend the grammar.
    public static let lenient = JSONParseOptions(validation: .lenient, duplicateKeys: .useLast)

    /// JSON5 (json5.org): comments, unquoted/single-quoted keys, single-quoted strings, trailing
    /// commas, and the extended number grammar. UTF-8 is still validated.
    public static let json5 = JSONParseOptions(validation: .json5, duplicateKeys: .useLast)

    /// RFC 7493 I-JSON profile: strict syntax, duplicate object keys rejected (§2.3), Unicode
    /// noncharacters rejected in strings and keys (§2.1), and numbers restricted to the IEEE-754
    /// double domain (integers within ±(2^53−1), no ±∞, §2.2).
    public static let iJSON = JSONParseOptions(
        validation: .strict,
        duplicateKeys: .throwError,
        restrictsNumbersToIEEE754: true,
        rejectsNoncharacters: true
    )

    @inline(__always) var isStrict: Bool {
        guard case .strict = validation else { return false }
        return true
    }
    @inline(__always) var isJSON5: Bool {
        guard case .json5 = validation else { return false }
        return true
    }
}
