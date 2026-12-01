public import AemiKernel
public import AemiKernels

// `ByteSink` overloads of `JSONOutput`: identical bytes to the `[UInt8]` overloads, with zero CoW
// checks (`ByteSink` is `~Copyable`), fused NEON/AVX2/SSE2 scan-and-copy for string escaping, and
// 2-digit table formatting for integers and shortest doubles.
extension JSONOutput {
    @inlinable
    @inline(__always)
    public static func appendNull(to sink: inout ByteSink) {
        sink.append(0x6E, 0x75, 0x6C, 0x6C)
    }

    @inlinable
    @inline(__always)
    public static func appendBool(_ v: Bool, to sink: inout ByteSink) {
        if v {
            sink.append(0x74, 0x72, 0x75, 0x65)
        } else {
            sink.append(0x66, 0x61, 0x6C, 0x73, 0x65)
        }
    }

    @inlinable
    @inline(__always)
    public static func appendInteger<T: FixedWidthInteger>(_ v: T, to sink: inout ByteSink) {
        DecimalFormat.appendInteger(v, to: &sink)
    }

    @inlinable
    @inline(__always)
    public static func appendShortestDouble(_ v: Double, to sink: inout ByteSink) {
        DecimalFormat.appendShortestDouble(v, to: &sink)
    }

    @inlinable
    @inline(__always)
    public static func appendECMANumber(_ v: Double, to sink: inout ByteSink) {
        DecimalFormat.appendECMADouble(v, to: &sink)
    }

    /// Appends a quoted, JSON-escaped UTF-8 string into `sink`. Fast-paths short strings with inline
    /// 8-byte SWAR + single copy, and long strings with `AemiKernels.copyUntilControlOrAny` (fused
    /// NEON/AVX2/SSE2 load-check-store).
    @inlinable
    public static func appendString(
        _ s: borrowing String,
        to sink: inout ByteSink,
        escapeSlashes: Bool = false,
        escapeHTMLUnsafe: Bool = false
    ) {
        sink.append(0x22)
        // Borrow contiguous UTF-8 directly when the String is native UTF-8 (always true for Swift Strings).
        let handled: Bool =
            s.utf8.withContiguousStorageIfAvailable { utf8 in
                unsafe appendEscapedUTF8(
                    utf8,
                    to: &sink,
                    escapeSlashes: escapeSlashes,
                    escapeHTMLUnsafe: escapeHTMLUnsafe
                )
                return true
            } ?? false
        if !handled {
            var copy = copy s
            copy.withUTF8 { utf8 in
                unsafe appendEscapedUTF8(
                    utf8,
                    to: &sink,
                    escapeSlashes: escapeSlashes,
                    escapeHTMLUnsafe: escapeHTMLUnsafe
                )
            }
        }
        sink.append(0x22)
    }

    /// Appends the escaped body of `utf8` (no surrounding quotes) straight into `sink`.
    @inlinable
    public static func appendEscapedUTF8(
        _ utf8: UnsafeBufferPointer<UInt8>,
        to sink: inout ByteSink,
        escapeSlashes: Bool = false,
        escapeHTMLUnsafe: Bool = false
    ) {
        guard let base = utf8.baseAddress, !utf8.isEmpty else { return }
        let n = utf8.count
        var i = 0
        if !escapeHTMLUnsafe {
            // Fast path: reserve at least `n` bytes once so a clean string (the 99% case) pays
            // a single capacity check for the whole string!
            sink.reserveAdditional(n &+ 1)
            let n2: UInt8 = escapeSlashes ? 0x2F : 0x22
            while i < n {
                let remaining = n &- i
                if remaining < 32 {
                    // Short string (< 32B — most JSON keys & short values): inline 8-byte SWAR + scalar
                    // directly into `sink` without a cross-module C call.
                    let runStart = i
                    while i &+ 8 <= n {
                        let word = UInt64(
                            littleEndian: unsafe UnsafeRawPointer(base + i).loadUnaligned(as: UInt64.self)
                        )
                        let mask = encodeStopMask(word, escapeSlashes: escapeSlashes)
                        if mask == 0 {
                            i &+= 8
                            continue
                        }
                        i &+= mask.trailingZeroBitCount >> 3
                        break
                    }
                    while i < n {
                        let b = unsafe base[i]
                        if b == 0x22 || b == 0x5C || b < 0x20 || (escapeSlashes && b == 0x2F) { break }
                        i &+= 1
                    }
                    if i > runStart {
                        unsafe sink.append(bytes: base + runStart, count: i &- runStart)
                    }
                    if i == n { return }
                } else {
                    // Longer string (>= 32B): fused SIMD load-check-store directly into the sink's tail.
                    var copied = 0
                    unsafe sink.appendWriting(maxCount: remaining) { dst in
                        copied = unsafe AemiKernels.copyUntilControlOrAny(
                            dst: dst,
                            src: base + i,
                            count: remaining,
                            0x22,
                            0x5C,
                            n2,
                            0x22,
                            0x22
                        )
                        return copied
                    }
                    i &+= copied
                    if i == n { return }
                }
                appendEscapedByte(unsafe base[i], to: &sink)
                i &+= 1
            }
            return
        }
        unsafe appendEscapedHTMLUTF8(base: base, count: n, to: &sink, escapeSlashes: escapeSlashes)
    }

    @inlinable
    @unsafe
    static func appendEscapedHTMLUTF8(
        base: UnsafePointer<UInt8>,
        count n: Int,
        to sink: inout ByteSink,
        escapeSlashes: Bool
    ) {
        var i = 0
        // HTML-safe path: escape `<`, `>`, `&`, and U+2028/U+2029 too.
        while i < n {
            let runStart = i
            while i < n {
                let b = unsafe base[i]
                if unsafe (b == 0x22 || b == 0x5C || b < 0x20 || (escapeSlashes && b == 0x2F)
                    || b == 0x3C || b == 0x3E || b == 0x26
                    || (b == 0xE2 && i &+ 2 < n && base[i &+ 1] == 0x80
                        && (base[i &+ 2] == 0xA8 || base[i &+ 2] == 0xA9)))
                {
                    break
                }
                i &+= 1
            }
            if i > runStart {
                unsafe sink.append(bytes: base + runStart, count: i &- runStart)
            }
            if i == n { break }
            let b = unsafe base[i]
            if unsafe (b == 0xE2 && i &+ 2 < n && base[i &+ 1] == 0x80) {
                let b2 = unsafe base[i &+ 2]
                if b2 == 0xA8 {
                    sink.append("\\u2028" as StaticString)
                    i &+= 3
                    continue
                }
                if b2 == 0xA9 {
                    sink.append("\\u2029" as StaticString)
                    i &+= 3
                    continue
                }
            }
            appendEscapedByte(b, to: &sink)
            i &+= 1
        }
    }

    @inlinable
    @inline(__always)
    static func appendEscapedByte(_ b: UInt8, to sink: inout ByteSink) {
        switch b {
            case 0x22: sink.append(0x5C, 0x22)
            case 0x5C: sink.append(0x5C, 0x5C)
            case 0x2F: sink.append(0x5C, 0x2F)
            case 0x08: sink.append(0x5C, 0x62)
            case 0x0C: sink.append(0x5C, 0x66)
            case 0x0A: sink.append(0x5C, 0x6E)
            case 0x0D: sink.append(0x5C, 0x72)
            case 0x09: sink.append(0x5C, 0x74)
            default:
                let hi = b >> 4
                let lo = b & 0x0F
                unsafe sink.appendWriting(maxCount: 6) { out in
                    unsafe out[0] = 0x5C
                    unsafe out[1] = 0x75
                    unsafe out[2] = 0x30
                    unsafe out[3] = 0x30
                    unsafe out[4] = hi < 10 ? 0x30 &+ hi : 0x57 &+ hi
                    unsafe out[5] = lo < 10 ? 0x30 &+ lo : 0x57 &+ lo
                    return 6
                }
        }
    }

    /// Formats a finite `Double` into `sink` per `numberFormat`.
    @inlinable
    @inline(__always)
    public static func appendFiniteDouble(
        _ v: Double,
        numberFormat: JSONEncodingOptions.NumberFormat,
        to sink: inout ByteSink
    ) {
        switch numberFormat {
            case .swiftShortest:
                DecimalFormat.appendShortestDouble(v, to: &sink)
            case .ecma262:
                DecimalFormat.appendECMADouble(v, to: &sink)
            case .sqlitePrintfG:
                var tmp: [UInt8] = []
                tmp.reserveCapacity(32)
                appendSQLitePrintfG(v, to: &tmp)
                sink.append(tmp)
        }
    }

    /// Formats a `Double` into `sink` per `options` (exact parity with `appendDouble(_:options:to:)`).
    @inlinable
    public static func appendDouble(_ v: Double, options: JSONEncodingOptions, to sink: inout ByteSink) throws {
        guard v.isFinite else {
            switch options.nonFinite {
                case .throw:
                    throw EncodingError.invalidValue(
                        v,
                        .init(codingPath: [], debugDescription: "Non-finite \(v) cannot be encoded as JSON")
                    )
                case .null:
                    appendNull(to: &sink)
                case .stringLiterals(let pos, let neg, let nan):
                    appendString(
                        v.isNaN ? nan : (v > 0 ? pos : neg),
                        to: &sink,
                        escapeSlashes: options.escapeSlashes,
                        escapeHTMLUnsafe: options.escapeHTMLUnsafe
                    )
            }
            return
        }
        appendFiniteDouble(v, numberFormat: options.numberFormat, to: &sink)
    }

    /// Formats a `Float` into `sink` per `options` (exact parity with `appendFloat(_:options:to:)`).
    @inlinable
    public static func appendFloat(_ v: Float, options: JSONEncodingOptions, to sink: inout ByteSink) throws {
        guard v.isFinite else {
            switch options.nonFinite {
                case .throw:
                    throw EncodingError.invalidValue(
                        v,
                        .init(codingPath: [], debugDescription: "Non-finite \(v) cannot be encoded as JSON")
                    )
                case .null:
                    appendNull(to: &sink)
                case .stringLiterals(let pos, let neg, let nan):
                    appendString(
                        v.isNaN ? nan : (v > 0 ? pos : neg),
                        to: &sink,
                        escapeSlashes: options.escapeSlashes,
                        escapeHTMLUnsafe: options.escapeHTMLUnsafe
                    )
            }
            return
        }
        switch options.numberFormat {
            case .ecma262: DecimalFormat.appendECMADouble(Double(v), to: &sink)
            case .swiftShortest:
                var copy = v.description
                copy.withUTF8 { buf in unsafe sink.append(buf) }
            case .sqlitePrintfG:
                var tmp: [UInt8] = []
                tmp.reserveCapacity(32)
                appendSQLitePrintfG(Double(v), to: &tmp)
                sink.append(tmp)
        }
    }
}
