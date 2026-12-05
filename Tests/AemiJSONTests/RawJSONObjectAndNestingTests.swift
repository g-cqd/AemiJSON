import AemiJSONCore
import OrderedCollections
import Testing

@Suite
struct RawJSONObjectAndNestingTests {
    @Test func `RawJSONObject validates object bytes and rejects non-objects`() throws {
        let obj = try RawJSONObject(validating: Array(#"{"a":1,"b":"ok"}"#.utf8))
        #expect(obj.bytes == Array(#"{"a":1,"b":"ok"}"#.utf8))
        #expect(RawJSONObject.empty.bytes == Array("{}".utf8))

        #expect(throws: RawJSONObject.Invalid.self) {
            _ = try RawJSONObject(validating: Array("[1,2,3]".utf8))
        }
        #expect(throws: RawJSONObject.Invalid.self) {
            _ = try RawJSONObject(validating: Array(#""str""#.utf8))
        }
        #expect(throws: RawJSONObject.Invalid.self) {
            _ = try RawJSONObject(validating: Array("{invalid".utf8))
        }
    }

    @Test func `RawJSONObject round-trips JSONValue and OrderedDictionary`() throws {
        let members: OrderedDictionary<String, JSONValue> = ["x": .int(7), "y": .bool(true)]
        let obj = try RawJSONObject(members)
        #expect(obj.jsonValue == .object(members))
        let fromVal = try RawJSONObject(encoding: .object(members))
        #expect(fromVal == obj)
        #expect(throws: RawJSONObject.Invalid.self) {
            _ = try RawJSONObject(encoding: .array([.int(1)]))
        }
    }

    @Test func `JSONNesting counts container depth, ignores brackets in strings, and stops above limit`() {
        #expect(JSONNesting.depth(of: Array(#"{"a":"[[[{{{","b":[1,{"c":2}]}"#.utf8), stoppingAbove: 10) == 3)
        #expect(JSONNesting.depth(of: Array(#"{"a":"\"[[["}"#.utf8), stoppingAbove: 10) == 1)
        let deep = Array((String(repeating: "[", count: 20) + String(repeating: "]", count: 20)).utf8)
        #expect(JSONNesting.depth(of: deep, stoppingAbove: 5) == 6)
    }
}
