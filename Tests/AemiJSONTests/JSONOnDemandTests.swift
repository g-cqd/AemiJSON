import AemiJSONEngine
import Testing

@Suite("JSONOnDemandIndex (simdjson Stage-1 selective traversal)")
struct JSONOnDemandTests {
    @Test func `extracts trailing root fields while skipping nested structures`() throws {
        let json = """
            {
              "nested": {"a": [1, 2, {"quoted": "hello, } [ \\" world"}], "b": true},
              "status": "ok",
              "count": 42
            }
            """
        let index = try JSONOnDemandIndex(Array(json.utf8))
        let status = try #require(index.rawFieldBytes(named: "status"))
        let count = try #require(index.rawFieldBytes(named: "count"))
        #expect(String(decoding: status, as: UTF8.self) == "\"ok\"")
        #expect(String(decoding: count, as: UTF8.self) == "42")
        #expect(index.rawFieldBytes(named: "missing") == nil)
    }

    @Test func `rejects invalid UTF-8 and unterminated strings`() {
        #expect(throws: JSONError.invalidUTF8(at: 0)) {
            _ = try JSONOnDemandIndex([0xFF, 0xFE])
        }
        #expect(throws: JSONError.self) {
            _ = try JSONOnDemandIndex(Array("{\"a\":\"unterminated".utf8))
        }
    }
}
