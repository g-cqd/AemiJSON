extension AemiJSON {
    /// Parses a lifetime-bounded `RawSpan` without copying the input bytes and yields the
    /// resulting ``JSONDocument`` strictly inside `body`.
    ///
    /// Unlike ``parse(_:options:)-(UnsafeRawBufferPointer,_)``, the borrow cannot escape `body`,
    /// eliminating dangling-pointer risk at compile time while staying compatible with macOS 15+.
    @_disfavoredOverload
    public static func withParsed<R>(
        _ span: RawSpan,
        options: JSONParseOptions = .strict,
        _ body: (JSONDocument) throws -> R
    ) throws -> R {
        try span.withUnsafeBytes { raw in
            // SAFETY: `raw` is borrowed for the entire duration of `body` and `doc` does not escape.
            let doc = try unsafe parse(raw, options: options)
            return try body(doc)
        }
    }

    /// Typed-throws variant of ``withParsed(_:options:_:)`` for non-throwing readers that only
    /// surface ``JSONError``.
    public static func withParsed<R>(
        _ span: RawSpan,
        options: JSONParseOptions = .strict,
        _ body: (JSONDocument) -> R
    ) throws(JSONError) -> R {
        try span.withUnsafeBytes { raw -> Result<R, JSONError> in
            do throws(JSONError) {
                // SAFETY: `raw` is borrowed for the entire duration of `body` and `doc` does not escape.
                let doc = try unsafe parse(raw, options: options)
                return .success(body(doc))
            } catch {
                return .failure(error)
            }
        }
        .get()
    }
}
