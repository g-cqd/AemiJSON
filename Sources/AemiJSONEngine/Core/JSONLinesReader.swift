/// Error thrown while reading newline-delimited JSON (NDJSON / JSON Lines).
public enum JSONLineError: Error, Sendable, Equatable {
    /// Line `line` (1-based) failed JSON parsing with `error`.
    case syntax(line: Int, error: JSONError)
    /// Line `line` (1-based) exceeded the configured `maxLineBytes` limit.
    case lineTooLong(line: Int, limit: Int)
    /// Total streamed input exceeded the configured `maxTotalBytes` limit.
    case totalBytesExceeded(limit: Int)
}

/// Streaming, zero-copy, bounded newline-delimited JSON (NDJSON / JSON Lines) reader.
///
/// Feed chunks of any size via ``feed(_:_:)`` (from `FileHandle`, `System.FileDescriptor`,
/// `AsyncSequence`, or `NIO`), then call ``finish(_:)`` at EOF to flush any trailing record
/// without a final `\n`. Complete lines inside each chunk are parsed directly in-place on the
/// borrowed `RawSpan` into one shared tape per chunk (zero byte copies, zero per-line
/// `JSONDocument` allocations) with strict one-JSON-value-per-line validation and exact 1-based
/// line numbers.
public struct JSONLinesReader {
    public let options: JSONParseOptions
    public let maxLineBytes: Int
    public let maxTotalBytes: Int
    /// Total bytes accepted so far across all chunks.
    public private(set) var bytesRead: Int = 0
    /// 1-based line number of the next line to be emitted.
    public private(set) var currentLine: Int = 1

    private var carry: [UInt8] = []
    private var checkedBOM = false

    public init(
        options: JSONParseOptions = .strict,
        maxLineBytes: Int = 16 * 1024 * 1024,
        maxTotalBytes: Int = 1024 * 1024 * 1024
    ) {
        self.options = options
        self.maxLineBytes = Self.clampedPositiveLimit(maxLineBytes)
        self.maxTotalBytes = Self.clampedPositiveLimit(maxTotalBytes)
    }

    /// Clamps any configured byte limit to at least 1 byte.
    ///
    /// @fc:proof realizes smt2:clampedPositiveLimit
    /// @fc:spec ensures: result >= 1
    /// @fc:spec ensures: implies(limit >= 1, result == limit)
    static func clampedPositiveLimit(_ limit: Int) -> Int {
        limit < 1 ? 1 : limit
    }

    /// Checks whether accepting `incoming` additional bytes stays within `limit` without signed overflow.
    ///
    /// @fc:proof realizes smt2:canAcceptChunk
    /// @fc:spec requires: consumed >= 0
    /// @fc:spec requires: incoming >= 0
    /// @fc:spec requires: limit >= 0
    /// @fc:spec requires: consumed <= limit
    /// @fc:spec ensures: implies(result, incoming <= limit - consumed)
    static func canAcceptChunk(consumed: Int, incoming: Int, limit: Int) -> Bool {
        incoming <= limit - consumed
    }

    /// Checks whether appending `incoming` bytes to a partial-line carry buffer stays within `limit`
    /// without signed overflow.
    ///
    /// @fc:proof realizes smt2:canBufferCarry
    /// @fc:spec requires: carryCount >= 0
    /// @fc:spec requires: incoming >= 0
    /// @fc:spec requires: limit >= 0
    /// @fc:spec requires: carryCount <= limit
    /// @fc:spec ensures: implies(result, incoming <= limit - carryCount)
    static func canBufferCarry(carryCount: Int, incoming: Int, limit: Int) -> Bool {
        incoming <= limit - carryCount
    }

    /// Feeds one chunk of UTF-8 NDJSON bytes, invoking `onRecord(line, json)` for every complete line
    /// (`\n`-terminated) in input order. The yielded ``JSON`` value borrows the chunk and must not escape.
    public mutating func feed(
        _ chunk: RawSpan,
        _ onRecord: (Int, JSON) throws -> Void
    ) throws {
        let count = chunk.byteCount
        guard count > 0 else { return }
        guard Self.canAcceptChunk(consumed: bytesRead, incoming: count, limit: maxTotalBytes) else {
            throw JSONLineError.totalBytesExceeded(limit: maxTotalBytes)
        }
        bytesRead += count

        try chunk.withUnsafeBytes { raw in
            guard let rawBase = raw.baseAddress else { return }
            let p = unsafe rawBase.assumingMemoryBound(to: UInt8.self)
            try unsafe feedPointer(p, count: count, onRecord)
        }
    }

    /// Flushes any remaining partial line at EOF (when the stream does not end with `\n`).
    public mutating func finish(_ onRecord: (Int, JSON) throws -> Void) throws {
        guard !carry.isEmpty else { return }
        var local: [UInt8] = []
        swap(&local, &carry)
        try local.withUnsafeBufferPointer { bp in
            guard let base = bp.baseAddress else { return }
            try unsafe parseChunkLines(base, count: bp.count, onRecord)
        }
    }

    @unsafe
    private mutating func feedPointer(
        _ p: UnsafePointer<UInt8>,
        count: Int,
        _ onRecord: (Int, JSON) throws -> Void
    ) throws {
        var pos = 0

        if !carry.isEmpty {
            guard let nl = unsafe findNewline(p, from: 0, to: count) else {
                guard Self.canBufferCarry(carryCount: carry.count, incoming: count, limit: maxLineBytes) else {
                    throw JSONLineError.lineTooLong(line: currentLine, limit: maxLineBytes)
                }
                unsafe carry.append(contentsOf: UnsafeBufferPointer(start: p, count: count))
                return
            }
            guard Self.canBufferCarry(carryCount: carry.count, incoming: nl, limit: maxLineBytes) else {
                throw JSONLineError.lineTooLong(line: currentLine, limit: maxLineBytes)
            }
            if nl > 0 {
                unsafe carry.append(contentsOf: UnsafeBufferPointer(start: p, count: nl))
            }
            var lineBuf: [UInt8] = []
            swap(&lineBuf, &carry)
            try lineBuf.withUnsafeBufferPointer { bp in
                if let base = bp.baseAddress {
                    try unsafe parseChunkLines(base, count: bp.count, onRecord)
                } else {
                    currentLine += 1
                }
            }
            pos = nl + 1
        }

        guard pos < count else { return }
        if let lastNL = unsafe findLastNewline(p, from: pos, to: count) {
            let sliceCount = (lastNL + 1) - pos
            try unsafe parseChunkLines(p + pos, count: sliceCount, onRecord)
            pos = lastNL + 1
        }

        let rem = count - pos
        if rem > 0 {
            guard Self.canBufferCarry(carryCount: carry.count, incoming: rem, limit: maxLineBytes) else {
                throw JSONLineError.lineTooLong(line: currentLine, limit: maxLineBytes)
            }
            unsafe carry.append(contentsOf: UnsafeBufferPointer(start: p + pos, count: rem))
        }
    }

    @unsafe
    private mutating func parseChunkLines(
        _ base: UnsafePointer<UInt8>,
        count: Int,
        _ onRecord: (Int, JSON) throws -> Void
    ) throws {
        guard count > 0 else { return }
        guard UInt64(count) <= 0xFFFF_FFFF else {
            throw JSONLineError.syntax(line: currentLine, error: .documentTooLarge)
        }
        var startOffset = 0
        if !checkedBOM {
            checkedBOM = true
            if count >= 3, unsafe base[0] == 0xEF, unsafe base[1] == 0xBB, unsafe base[2] == 0xBF {
                startOffset = 3
            }
        }

        let builder = unsafe TapeBuilder(base, count, options: options)
        let built = try builder.buildNDJSON(
            from: startOffset,
            end: count,
            startLine: &currentLine,
            maxLineBytes: maxLineBytes
        )
        guard !built.records.isEmpty else { return }

        AemiJSON.Metrics.record(bytes: count)
        let rawBuf = unsafe UnsafeRawBufferPointer(start: UnsafeRawPointer(base), count: count)
        let doc = JSONDocument(
            backing: .source(unsafe BorrowedRawBytes(rawBuf), count: count),
            tape: built.slots,
            keysAreUnique: options.duplicateKeys == .throwError,
            isJSON5: options.isJSON5,
            containerSpans: built.spans
        )
        for rec in built.records {
            try onRecord(rec.line, JSON(doc: doc, index: rec.rootIndex))
        }
    }

    @unsafe
    @inline(__always)
    private func findNewline(_ p: UnsafePointer<UInt8>, from start: Int, to end: Int) -> Int? {
        var i = start
        while i < end {
            if unsafe p[i] == 0x0A { return i }
            i &+= 1
        }
        return nil
    }

    @unsafe
    @inline(__always)
    private func findLastNewline(_ p: UnsafePointer<UInt8>, from start: Int, to end: Int) -> Int? {
        var i = end &- 1
        while i >= start {
            if unsafe p[i] == 0x0A { return i }
            i &-= 1
        }
        return nil
    }
}
