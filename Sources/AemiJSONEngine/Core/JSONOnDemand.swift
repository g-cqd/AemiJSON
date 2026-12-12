internal import AemiKernel
internal import AemiKernels

/// Selective On-Demand JSON structural index powered by `CAemiKernels/aemi_json_stage1` (Langdale & Lemire,
/// VLDB 2019; Keiser & Lemire, Software: Practice & Experience 2024: *On-Demand JSON*).
///
/// Runs a single SIMD pass (UTF-8 validation + 64-byte `PMULL`/NEON structural indexing at ~4.6 GB/s on
/// Apple Silicon) to emit the byte offsets of every unquoted JSON structural token (`{`, `}`, `[`, `]`,
/// `:`, `,`) and scalar start. Callers traverse only the object fields or array elements they actually
/// read, skipping unread subtrees in $O(\text{structural tokens})$ without building a full tape or DOM.
public struct JSONOnDemandIndex: Sendable {
    /// Source UTF-8 JSON bytes (validated upfront when `validateUTF8: true`).
    public let bytes: [UInt8]
    /// Structural token byte offsets produced by `AemiKernels.jsonStage1`.
    public let structuralOffsets: [UInt32]

    /// Indexes `bytes` in one SIMD Stage-1 pass (optionally validating UTF-8 upfront via `AemiKernels.isValidUTF8`).
    public init(_ bytes: [UInt8], validateUTF8: Bool = true) throws(JSONError) {
        if validateUTF8, let bad = AemiKernels.firstInvalidUTF8(bytes) {
            throw JSONError.invalidUTF8(at: bad)
        }

        var offsets: [UInt32] = []
        if !bytes.isEmpty {
            var scratch = [UInt32](repeating: 0, count: 4096)
            offsets.reserveCapacity(bytes.count / 6)
            var state: UInt8 = 0
            var pos = 0
            bytes.withUnsafeBufferPointer { inBuf in
                guard let inBase = inBuf.baseAddress else { return }
                scratch.withUnsafeMutableBufferPointer { outBuf in
                    guard let outBase = outBuf.baseAddress else { return }
                    while pos < bytes.count {
                        let (written, consumed) = unsafe AemiKernels.jsonStage1(
                            base: inBase + pos,
                            count: bytes.count - pos,
                            origin: UInt32(pos),
                            out: outBase,
                            capacity: outBuf.count,
                            state: &state
                        )
                        if written > 0 {
                            unsafe offsets.append(contentsOf: UnsafeBufferPointer(start: outBase, count: written))
                        }
                        guard consumed > 0 else { break }
                        pos += consumed
                    }
                }
            }
            guard state == 0 else {
                throw JSONError.invalidString(at: bytes.count)
            }
        }
        self.bytes = bytes
        self.structuralOffsets = offsets
    }

    /// Visits every top-level key-value pair of the root JSON object without allocating strings or
    /// materializing unread subtrees. Passes raw key byte range and raw value byte range to `body`.
    /// Return `false` from `body` to stop scanning early.
    public func forEachRootField(
        _ body: (_ keyRange: Range<Int>, _ valueRange: Range<Int>) -> Bool
    ) {
        let count = structuralOffsets.count
        guard count >= 2, bytes[Int(structuralOffsets[0])] == 0x7B else { return }  // '{'
        var idx = 1
        while idx < count {
            let keyStart = Int(structuralOffsets[idx])
            let b = bytes[keyStart]
            if b == 0x7D { return }  // '}'
            guard b == 0x22, idx + 2 < count else { return }  // '"'
            let colonPos = Int(structuralOffsets[idx + 1])
            guard bytes[colonPos] == 0x3A else { return }  // ':'
            var keyEnd = colonPos - 1
            while keyEnd > keyStart, isWhitespace(bytes[keyEnd]) { keyEnd -= 1 }
            guard keyEnd > keyStart, bytes[keyEnd] == 0x22 else { return }

            let valIdx = idx + 2
            let valStart = Int(structuralOffsets[valIdx])
            let nextIdx = skipValue(from: valIdx)
            let valEnd = valueEndOffset(valStart: valStart, nextStructIdx: nextIdx)
            if !body((keyStart + 1) ..< keyEnd, valStart ..< valEnd) {
                return
            }
            idx = nextIdx
            if idx < count, bytes[Int(structuralOffsets[idx])] == 0x2C {  // ','
                idx += 1
            }
        }
    }

    /// Extracts the raw UTF-8 byte slice of the first top-level field named `key`, or `nil` if absent.
    /// Skips all preceding/following nested arrays and objects without building a full tape.
    public func rawFieldBytes(named key: String) -> ArraySlice<UInt8>? {
        let target = Array(key.utf8)
        var found: ArraySlice<UInt8>?
        forEachRootField { keyRange, valueRange in
            if keyRange.count == target.count, bytes[keyRange].elementsEqual(target) {
                found = bytes[valueRange]
                return false
            }
            return true
        }
        return found
    }

    private func skipValue(from startIdx: Int) -> Int {
        let count = structuralOffsets.count
        guard startIdx < count else { return count }
        let first = bytes[Int(structuralOffsets[startIdx])]
        if first != 0x7B && first != 0x5B {
            return startIdx + 1
        }
        var depth = 0
        var i = startIdx
        while i < count {
            let ch = bytes[Int(structuralOffsets[i])]
            if ch == 0x7B || ch == 0x5B {
                depth += 1
            } else if ch == 0x7D || ch == 0x5D {
                depth -= 1
                if depth == 0 { return i + 1 }
            }
            i += 1
        }
        return count
    }

    private func valueEndOffset(valStart: Int, nextStructIdx: Int) -> Int {
        var end = nextStructIdx < structuralOffsets.count ? Int(structuralOffsets[nextStructIdx]) : bytes.count
        while end > valStart, isWhitespace(bytes[end - 1]) { end -= 1 }
        return end
    }

    @inline(__always)
    private func isWhitespace(_ b: UInt8) -> Bool {
        b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D
    }
}
