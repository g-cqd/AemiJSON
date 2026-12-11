import AemiJSONEngine
import Testing

@Suite("JSON.forEachMemberUTF8")
struct JSONMemberUTF8Tests {
    @Test("visits unescaped ASCII, UTF-8, and escaped keys in document order")
    func visitsAllKeyShapes() throws {
        let json = #"{"a":1,"caf\u00e9":2,"λ":3,"nested":{"x":true}}"#
        let doc = try AemiJSON.parse(json)
        var pairs: [(String, Int?)] = []
        doc.root.forEachMemberUTF8 { keySpan, value in
            var bytes: [UInt8] = []
            bytes.reserveCapacity(keySpan.count)
            for i in keySpan.indices { bytes.append(keySpan[i]) }
            pairs.append((String(decoding: bytes, as: UTF8.self), value.int))
        }
        #expect(pairs.count == 4)
        #expect(pairs[0].0 == "a" && pairs[0].1 == 1)
        #expect(pairs[1].0 == "café" && pairs[1].1 == 2)
        #expect(pairs[2].0 == "λ" && pairs[2].1 == 3)
        #expect(pairs[3].0 == "nested" && pairs[3].1 == nil)
    }

    @Test("is a no-op on non-object JSON nodes")
    func ignoresNonObjects() throws {
        let doc = try AemiJSON.parse("[1,2,3]")
        var visited = 0
        doc.root.forEachMemberUTF8 { _, _ in visited += 1 }
        #expect(visited == 0)
    }
}
