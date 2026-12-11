extension TapeBuilder {
    struct NDJSONRecord {
        let line: Int
        let rootIndex: Int
    }

    /// Parses every non-blank line inside `p[start ..< end]` directly into this builder's single
    /// `slots` buffer, enforcing strictly one complete JSON value per line.
    consuming func buildNDJSON(
        from start: Int,
        end: Int,
        startLine: inout Int,
        maxLineBytes: Int
    ) throws(JSONLineError) -> (slots: ContiguousArray<UInt64>, spans: ContainerSpans, records: [NDJSONRecord]) {
        let useFastStrict =
            strict && !json5 && !checkDuplicates && !enforceIEEE754Numbers && !rejectNoncharacters && !recordSpans
        var records: [NDJSONRecord] = []
        records.reserveCapacity(max(8, (end - start) / 48))

        var pos = start
        while pos < end {
            let lineNo = startLine
            var lineEnd = pos
            while lineEnd < end, unsafe p[lineEnd] != 0x0A { lineEnd &+= 1 }
            let nextPos = lineEnd < end ? lineEnd &+ 1 : end

            var s = pos
            var e = lineEnd
            if e > s, unsafe p[e &- 1] == 0x0D { e &-= 1 }
            if e - s > maxLineBytes {
                throw .lineTooLong(line: lineNo, limit: maxLineBytes)
            }
            while s < e, unsafe (p[s] == 0x20 || p[s] == 0x09) { s &+= 1 }
            while e > s, unsafe (p[e &- 1] == 0x20 || p[e &- 1] == 0x09) { e &-= 1 }

            startLine &+= 1
            pos = nextPos
            guard s < e else { continue }

            let rootIndex = slots.count
            self.i = s
            self.n = e
            do throws(JSONError) {
                if useFastStrict {
                    try buildStrictFast()
                } else {
                    try parseValue()
                    skipWS()
                    if self.i != self.n { throw JSONError.trailingData(at: self.i) }
                }
            } catch {
                throw .syntax(line: lineNo, error: error)
            }
            records.append(NDJSONRecord(line: lineNo, rootIndex: rootIndex))
        }
        return (slots.finish(), spans, records)
    }
}

extension AemiJSON {
    /// Streams newline-delimited JSON records from a borrowed `RawSpan` in bounded batches,
    /// invoking `onRecord(line, json)` with exact 1-based line numbers and zero input copies.
    public static func forEachJSONLine(
        in span: RawSpan,
        options: JSONParseOptions = .strict,
        maxLineBytes: Int = 16 * 1024 * 1024,
        maxTotalBytes: Int = 1024 * 1024 * 1024,
        batchBytes: Int = 256 * 1024,
        _ onRecord: (Int, JSON) throws -> Void
    ) throws {
        var reader = JSONLinesReader(options: options, maxLineBytes: maxLineBytes, maxTotalBytes: maxTotalBytes)
        let total = span.byteCount
        let step = max(4096, batchBytes)
        try span.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < total {
                let len = min(step, total - offset)
                let slice = unsafe RawSpan(_unsafeBytes: UnsafeRawBufferPointer(start: base + offset, count: len))
                try reader.feed(slice, onRecord)
                offset += len
            }
        }
        try reader.finish(onRecord)
    }

    /// Convenience overload of ``forEachJSONLine(in:options:maxLineBytes:maxTotalBytes:batchBytes:_:)`` for `[UInt8]`.
    public static func forEachJSONLine(
        in bytes: [UInt8],
        options: JSONParseOptions = .strict,
        maxLineBytes: Int = 16 * 1024 * 1024,
        maxTotalBytes: Int = 1024 * 1024 * 1024,
        batchBytes: Int = 256 * 1024,
        _ onRecord: (Int, JSON) throws -> Void
    ) throws {
        try bytes.withUnsafeBytes { raw in
            let span = unsafe RawSpan(_unsafeBytes: raw)
            try forEachJSONLine(
                in: span,
                options: options,
                maxLineBytes: maxLineBytes,
                maxTotalBytes: maxTotalBytes,
                batchBytes: batchBytes,
                onRecord
            )
        }
    }
}
