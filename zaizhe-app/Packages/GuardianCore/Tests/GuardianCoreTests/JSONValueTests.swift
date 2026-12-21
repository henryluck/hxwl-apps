import XCTest
@testable import GuardianCore

final class JSONValueTests: XCTestCase {
    func testDecodeAllKinds() throws {
        let json = #"{ "s": "文本", "n": 3.5, "i": 12, "b": true, "arr": [1, "x"], "obj": {"k": null} }"#
        let v = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        guard case .object(let obj) = v else { return XCTFail("应为 object") }
        XCTAssertEqual(obj["s"], .string("文本"))
        XCTAssertEqual(obj["n"], .number(3.5))
        XCTAssertEqual(obj["i"], .number(12))
        XCTAssertEqual(obj["b"], .bool(true))
        XCTAssertEqual(obj["arr"], .array([.number(1), .string("x")]))
        XCTAssertEqual(obj["obj"], .object(["k": .null]))
    }

    func testDecodeTopLevelScalarAndNull() throws {
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: Data("42".utf8)), .number(42))
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: Data("null".utf8)), .null)
    }

    func testLiterals() {
        let v: JSONValue = ["a": 1, "b": "文本", "c": [true, nil]]
        XCTAssertEqual(v, .object([
            "a": .number(1), "b": .string("文本"), "c": .array([.bool(true), .null]),
        ]))
        XCTAssertEqual(JSONValue("x"), .string("x"))
        XCTAssertEqual(JSONValue(7), .number(7))
        XCTAssertEqual(JSONValue(2.5), .number(2.5))
        XCTAssertEqual(JSONValue(false), .bool(false))
    }

    func testEncodeRoundtrip() throws {
        let original = JSONValue.object(["k": .array([.number(1), .string("s"), .null])])
        let data = try JSONEncoder().encode(original)
        let back = try JSONDecoder().decode(JSONValue.self, from: data)
        XCTAssertEqual(back, original)
    }

    func testAccessors() throws {
        let json = #"{"name": "妈妈", "count": 2, "on": true, "ids": [1, 2]}"#
        let v = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        XCTAssertEqual(v.objectValue?["name"]?.stringValue, "妈妈")
        XCTAssertEqual(v.objectValue?["count"]?.numberValue, 2)
        XCTAssertEqual(v.objectValue?["on"]?.boolValue, true)
        XCTAssertEqual(v.objectValue?["ids"]?.arrayValue?.count, 2)
        XCTAssertNil(v.stringValue)
        XCTAssertNil(v.arrayValue)
    }
}
