import AemiKernel
import AemiKernels

// Specialized single-pass tape builder for the default strict RFC 8259 profile (`strict && !json5
// && !checkDuplicates && !enforceIEEE754Numbers && !recordSpans`):
// - Zero `json5` / `recordSpans` / `checkDuplicates` / `strict` branches on any token.
// - Single comparison `c <= 0x20` skips whitespace fast (95%+ of JSON bytes are `> 0x20`).
// - Single 4-byte `UInt32` loads for `true` / `false` / `null`.
// - Inline 8-byte SWAR string scan -> NEON/AVX2 fallback for > 32B strings.
// - Inline strict number scan with 8-byte SWAR digit run.
extension TapeBuilder {
    @inline(__always)
    private mutating func skipStrictWS() {
        while i < n {
            let c = unsafe p[i]
            if c > 0x20 { break }
            if c != 0x20 && c != 0x0A && c != 0x0D && c != 0x09 { break }
            i &+= 1
        }
    }

    /// Scans a strict JSON string starting at `p[i] == '"'`.
    @inline(__always)
    private mutating func scanStrictString() throws(JSONError) {
        let start = i &+ 1
        var j = start
        var esc: UInt64 = 0
        while j < n {
            let swarEnd = min(j &+ 32, n)
            var hit = false
            while j &+ 8 <= swarEnd {
                let word = UInt64(littleEndian: unsafe UnsafeRawPointer(p + j).loadUnaligned(as: UInt64.self))
                let mask = Self.stringStopMask(word)
                if mask == 0 {
                    j &+= 8
                    continue
                }
                j &+= mask.trailingZeroBitCount >> 3
                hit = true
                break
            }
            if !hit, n &- j >= Self.kernelStringScanMinBytes {
                j &+= unsafe AemiKernels.indexOfStringStop(base: p + j, count: n &- j, quote: 0x22, escape: 0x5C)
            }
            guard j < n else { break }
            let c = unsafe p[j]
            if c == 0x22 {
                let length = j &- start
                guard length <= Slot.maxLength else { throw JSONError.documentTooLarge }
                slots.append(Slot.scalar(JSONKind.string.rawValue, offset: start, length: length, flags: esc))
                i = j &+ 1
                return
            }
            if c == 0x5C {
                esc = 1
                try validateEscape(&j)
                continue
            }
            if c < 0x20 { throw JSONError.invalidString(at: j) }
            if c >= 0x80 {
                repeat {
                    j &+= try unsafe JSONUTF8.sequenceLength(p, j, n)
                } while unsafe j < n && p[j] >= 0x80
                continue
            }
            j &+= 1
        }
        throw JSONError.unexpectedEndOfInput
    }

    /// Reads `"key":` in strict mode with zero JSON5/duplicate-key branches.
    @inline(__always)
    private mutating func readStrictKeyColon() throws(JSONError) {
        skipStrictWS()
        guard i < n, unsafe p[i] == 0x22 else {
            throw JSONError.unexpectedCharacter(i < n ? unsafe p[i] : 0, at: i)
        }
        try scanStrictString()
        skipStrictWS()
        guard i < n, unsafe p[i] == 0x3A else {
            throw JSONError.unexpectedCharacter(i < n ? unsafe p[i] : 0, at: i)
        }
        i &+= 1
    }

    /// Opens `{` or `[`: closes immediately if empty, otherwise pushes a frame (and reads the first
    /// object key when `isObject`). Returns whether the container is already completed.
    @inline(__always)
    private mutating func openStrictContainer(isObject: Bool, closer: UInt8) throws(JSONError) -> Bool {
        if stack.count >= maxDepth { throw JSONError.depthExceeded(at: i) }
        let openIdx = slots.count
        slots.append(0)
        i &+= 1
        skipStrictWS()
        if unsafe i < n && p[i] == closer {
            i &+= 1
            try closeContainer(openIdx, spanEntry: -1, count: 0, isObject: isObject)
            return true
        }
        stack.append(Frame(openIndex: openIdx, spanEntry: -1, count: 0, isObject: isObject))
        if isObject { try readStrictKeyColon() }
        return false
    }

    /// Matches a 4- or 5-byte JSON literal (`true`, `false`, `null`) with a single unaligned `UInt32` load.
    @inline(__always)
    private mutating func scanStrictLiteral(
        length: Int,
        wordOffset: Int,
        expectedWord: UInt32,
        kind: JSONKind
    ) throws(JSONError) {
        guard i &+ length <= n,
            UInt32(littleEndian: unsafe UnsafeRawPointer(p + i + wordOffset).loadUnaligned(as: UInt32.self))
                == expectedWord
        else { throw JSONError.unexpectedCharacter(unsafe p[i], at: i) }
        slots.append(Slot.scalar(kind.rawValue, offset: i, length: length, flags: 0))
        i &+= length
    }

    /// Folds completed values up through parent containers; returns true when the root is finished.
    @inline(__always)
    private mutating func foldStrictUp(_ initiallyCompleted: Bool) throws(JSONError) -> Bool {
        var completed = initiallyCompleted
        while completed {
            if stack.isEmpty {
                skipStrictWS()
                if i != n { throw JSONError.trailingData(at: i) }
                return true
            }
            let isObject = stack.incrementTopCount()
            skipStrictWS()
            guard i < n else { throw JSONError.unexpectedEndOfInput }
            let sep = unsafe p[i]
            if sep == 0x2C {
                i &+= 1
                if isObject { try readStrictKeyColon() }
                completed = false
            } else if sep == (isObject ? 0x7D : 0x5D) {
                i &+= 1
                let frame = stack.removeLast()
                try closeContainer(frame.openIndex, spanEntry: -1, count: frame.count, isObject: isObject)
            } else {
                throw JSONError.unexpectedCharacter(sep, at: i)
            }
        }
        return false
    }

    mutating func buildStrictFast() throws(JSONError) {
        skipStrictWS()
        while true {
            skipStrictWS()
            guard i < n else { throw JSONError.unexpectedEndOfInput }
            let c = unsafe p[i]
            let completed: Bool
            switch c {
                case 0x22:  // '"'
                    try scanStrictString()
                    completed = true
                case 0x2D, 0x30 ... 0x39:  // number
                    let start = i
                    var isInt: UInt64 = 1
                    try scanNumberStrict(&isInt, start: start)
                    let length = i &- start
                    guard length <= Slot.maxLength else { throw JSONError.invalidNumber(at: start) }
                    slots.append(Slot.scalar(JSONKind.number.rawValue, offset: start, length: length, flags: isInt))
                    completed = true
                case 0x7B:
                    completed = try openStrictContainer(isObject: true, closer: 0x7D)
                case 0x5B:
                    completed = try openStrictContainer(isObject: false, closer: 0x5D)
                case 0x74:
                    try scanStrictLiteral(length: 4, wordOffset: 0, expectedWord: 0x6575_7274, kind: .boolTrue)
                    completed = true
                case 0x66:
                    try scanStrictLiteral(length: 5, wordOffset: 1, expectedWord: 0x6573_6C61, kind: .boolFalse)
                    completed = true
                case 0x6E:
                    try scanStrictLiteral(length: 4, wordOffset: 0, expectedWord: 0x6C6C_756E, kind: .null)
                    completed = true
                default:
                    throw JSONError.unexpectedCharacter(c, at: i)
            }
            if try foldStrictUp(completed) { return }
        }
    }
}
