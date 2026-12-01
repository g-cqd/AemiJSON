public import AemiKernel

// Shortest round-trip decimal formatting for finite `Double` values, delegating to
// `AemiKernel.DecimalFormat.writeShortestDouble` (Ryu `d2s` + 2-digit table into a 32-byte stack
// buffer, then one bulk append). Byte-identical to Swift's `Double.description`, zero `String` alloc.
public enum JSONShortest {
    @inlinable
    public static func appendShortest(_ v: Double, to bytes: inout [UInt8]) {
        withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 32) { buf in
            guard let base = buf.baseAddress else { return }
            let len = unsafe DecimalFormat.writeShortestDouble(v, to: base)
            unsafe bytes.append(contentsOf: UnsafeBufferPointer(start: base, count: len))
        }
    }

    @inlinable
    @inline(__always)
    public static func appendShortest(_ v: Double, to sink: inout ByteSink) {
        DecimalFormat.appendShortestDouble(v, to: &sink)
    }
}
