/// Namespace for the AemiJSON library. Use `AemiJSON.JSONDecoder` / `AemiJSON.JSONEncoder`
/// / `AemiJSON.JSONSerialization` where Foundation's same-named types are also in scope.
public enum AemiJSON {
    /// Parse a UTF-8 byte buffer into an immutable, lazily-navigable document.
    public static func parse(_ bytes: [UInt8], options: JSONParseOptions = .strict) throws(JSONError) -> JSONDocument {
        if options.assumesTopLevelDictionary { return try parseAssumingTopLevelDictionary(bytes, options: options) }
        guard !bytes.isEmpty else { throw JSONError.unexpectedEndOfInput }
        guard UInt64(bytes.count) <= 0xFFFF_FFFF else { throw JSONError.documentTooLarge }
        // `withUnsafeBufferPointer` is untyped `rethrows` (it erases the closure's error to
        // `any Error`), so the closure stays non-throwing and funnels the typed `JSONError`
        // out through `Result`, whose `.get()` is itself `throws(JSONError)`.
        let built =
            try bytes.withUnsafeBufferPointer {
                bp -> Result<(slots: ContiguousArray<UInt64>, spans: ContainerSpans), JSONError> in
                guard let base = bp.baseAddress else { return .failure(.unexpectedEndOfInput) }
                do throws(JSONError) {
                    let builder = unsafe TapeBuilder(base, bp.count, options: options)
                    return .success(try builder.build())
                } catch {
                    return .failure(error)
                }
            }
            .get()
        AemiJSON.Metrics.record(bytes: bytes.count)
        return JSONDocument(
            backing: .bytes(bytes),
            tape: built.slots,
            keysAreUnique: options.duplicateKeys == .throwError,
            isJSON5: options.isJSON5,
            containerSpans: built.spans
        )
    }

    /// Parse a `String` into an immutable, lazily-navigable document.
    public static func parse(_ string: String, options: JSONParseOptions = .strict) throws(JSONError) -> JSONDocument {
        try parse(Array(string.utf8), options: options)
    }

    // `assumesTopLevelDictionary`: wrap the input in `{ … }` unless its first significant byte is
    // already `{`, then parse with the flag cleared (one-shot). Leaving an already-braced input
    // untouched is what makes a single unmatched brace still a parse error. A leading byte-order mark
    // is dropped before wrapping, since inside the braces it would no longer lead the input.
    static func parseAssumingTopLevelDictionary(
        _ bytes: [UInt8],
        options: JSONParseOptions
    ) throws(JSONError) -> JSONDocument {
        var plain = options
        plain.assumesTopLevelDictionary = false
        let body = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? bytes.dropFirst(3) : bytes[...]
        let firstSignificant = body.first { $0 != 0x20 && $0 != 0x09 && $0 != 0x0A && $0 != 0x0D }
        if firstSignificant == 0x7B { return try parse(bytes, options: plain) }  // already an object
        var wrapped: [UInt8] = []
        wrapped.reserveCapacity(body.count + 2)
        wrapped.append(0x7B)  // '{'
        wrapped.append(contentsOf: body)
        wrapped.append(0x7D)  // '}'
        return try parse(wrapped, options: plain)
    }
}
