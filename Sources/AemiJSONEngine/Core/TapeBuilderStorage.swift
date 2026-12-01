/// Exclusively-owned growable buffer (`~Copyable`) for `TapeBuilder` tape slots and container stack
/// frames. Eliminates `swift_isUniquelyReferenced_nonNull_native` CoW checks on every token append
/// and container push/pop while keeping every pointer confined inside `@safe` bounds-checked methods.
@safe
struct OwnedSlotBuffer: ~Copyable {
    var buffer: UnsafeMutableBufferPointer<UInt64>
    var count: Int

    init(capacity: Int) {
        let cap = max(capacity, 16)
        unsafe buffer = UnsafeMutableBufferPointer<UInt64>.allocate(capacity: cap)
        count = 0
    }

    deinit {
        unsafe buffer.deallocate()
    }

    mutating func grow() {
        let current = unsafe buffer.count
        let nextCap = current <= Int.max / 2 ? current * 2 : Int.max
        let next = UnsafeMutableBufferPointer<UInt64>.allocate(capacity: nextCap)
        if count > 0, let src = unsafe buffer.baseAddress, let dst = next.baseAddress {
            unsafe dst.initialize(from: src, count: count)
        }
        unsafe buffer.deallocate()
        unsafe buffer = next
    }

    @inline(__always)
    mutating func append(_ value: UInt64) {
        let c = count
        if unsafe c == buffer.count { grow() }
        unsafe buffer.baseAddress!.advanced(by: c).pointee = value
        count = c &+ 1
    }

    @inline(__always)
    subscript(index: Int) -> UInt64 {
        get {
            precondition(index >= 0 && index < count)
            return unsafe buffer.baseAddress!.advanced(by: index).pointee
        }
        set {
            precondition(index >= 0 && index < count)
            unsafe buffer.baseAddress!.advanced(by: index).pointee = newValue
        }
    }

    consuming func finish() -> ContiguousArray<UInt64> {
        let n = count
        guard n > 0, let src = unsafe buffer.baseAddress else { return [] }
        return unsafe ContiguousArray<UInt64>(unsafeUninitializedCapacity: n) { out, initialized in
            if let dst = out.baseAddress {
                unsafe dst.initialize(from: src, count: n)
            }
            initialized = n
        }
    }
}

/// Exclusively-owned growable stack of trivial `TapeBuilder.Frame` values (`~Copyable`).
@safe
struct OwnedFrameStack: ~Copyable {
    var buffer: UnsafeMutableBufferPointer<TapeBuilder.Frame>
    var count: Int

    init(capacity: Int = 32) {
        let cap = max(capacity, 16)
        unsafe buffer = UnsafeMutableBufferPointer<TapeBuilder.Frame>.allocate(capacity: cap)
        count = 0
    }

    deinit {
        unsafe buffer.deallocate()
    }

    @inline(__always)
    var isEmpty: Bool { count == 0 }

    mutating func grow() {
        let current = unsafe buffer.count
        let nextCap = current <= Int.max / 2 ? current * 2 : Int.max
        let next = UnsafeMutableBufferPointer<TapeBuilder.Frame>.allocate(capacity: nextCap)
        if count > 0, let src = unsafe buffer.baseAddress, let dst = next.baseAddress {
            unsafe dst.initialize(from: src, count: count)
        }
        unsafe buffer.deallocate()
        unsafe buffer = next
    }

    @inline(__always)
    mutating func append(_ value: TapeBuilder.Frame) {
        let c = count
        if unsafe c == buffer.count { grow() }
        unsafe buffer.baseAddress!.advanced(by: c).pointee = value
        count = c &+ 1
    }

    @inline(__always)
    mutating func removeLast() -> TapeBuilder.Frame {
        let c = count &- 1
        precondition(c >= 0)
        count = c
        return unsafe buffer.baseAddress!.advanced(by: c).pointee
    }

    @inline(__always)
    mutating func incrementTopCount() -> Bool {
        let idx = count &- 1
        let ptr = unsafe buffer.baseAddress!.advanced(by: idx)
        unsafe ptr.pointee.count &+= 1
        return unsafe ptr.pointee.isObject
    }
}
