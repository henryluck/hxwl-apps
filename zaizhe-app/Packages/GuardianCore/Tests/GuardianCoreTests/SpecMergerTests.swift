import XCTest
@testable import GuardianCore

/// Task 26：spec.local.json 深合并（JSONValue 层）。
final class SpecMergerTests: XCTestCase {

    private func json(_ string: String) -> JSONValue {
        try! JSONDecoder().decode(JSONValue.self, from: Data(string.utf8))
    }

    func testDeepMergesNestedObjects() {
        let base = json(#"{"a": {"b": 1, "c": {"d": 2, "e": 3}}, "keep": "me"}"#)
        let local = json(#"{"a": {"c": {"d": 99}}}"#)
        let merged = SpecMerger.merge(base: base, local: local)
        XCTAssertEqual(merged.objectValue?["a"]?.objectValue?["b"], .number(1), "local 缺的键保留 base")
        XCTAssertEqual(merged.objectValue?["a"]?.objectValue?["c"]?.objectValue?["d"], .number(99))
        XCTAssertEqual(merged.objectValue?["a"]?.objectValue?["c"]?.objectValue?["e"], .number(3))
        XCTAssertEqual(merged.objectValue?["keep"], .string("me"))
    }

    func testScalarOverwriteAndArrayReplaceWhole() {
        let base = json(#"{"channel": 61, "pages": ["a", "b"]}"#)
        let local = json(#"{"channel": 99, "pages": ["z"]}"#)
        let merged = SpecMerger.merge(base: base, local: local)
        XCTAssertEqual(merged.objectValue?["channel"], .number(99))
        XCTAssertEqual(merged.objectValue?["pages"], .array([.string("z")]), "数组整体替换不逐项合并")
    }

    func testLocalAddsNewKey() {
        let base = json(#"{"a": 1}"#)
        let local = json(#"{"new": {"deep": true}}"#)
        let merged = SpecMerger.merge(base: base, local: local)
        XCTAssertEqual(merged.objectValue?["a"], .number(1))
        XCTAssertEqual(merged.objectValue?["new"]?.objectValue?["deep"], .bool(true))
    }

    func testLocalNullOverwritesWithoutDeletingStructure() {
        // null 覆盖 = 置空值，不删除键（字段契约只增不删；decoder 层给默认值兜底）
        let base = json(#"{"a": {"b": 1}}"#)
        let local = json(#"{"a": null}"#)
        let merged = SpecMerger.merge(base: base, local: local)
        XCTAssertEqual(merged.objectValue?["a"], .null)
    }

    func testNonObjectLocalReplacesObjectBase() {
        let base = json(#"{"a": {"b": 1}}"#)
        let local = json(#"{"a": "flat"}"#)
        let merged = SpecMerger.merge(base: base, local: local)
        XCTAssertEqual(merged.objectValue?["a"], .string("flat"))
    }

    func testEmptyLocalKeepsBase() {
        let base = json(#"{"a": 1}"#)
        let merged = SpecMerger.merge(base: base, local: .object([:]))
        XCTAssertEqual(merged, base)
    }

    func testMergeDataBrokenLocalReturnsBase() throws {
        let baseData = Data(#"{"a": 1}"#.utf8)
        let out = try SpecMerger.merge(baseData: baseData, localData: Data("not json".utf8))
        XCTAssertTrue(String(decoding: out, as: UTF8.self).contains("\"a\""))
    }

    func testMergeDataBrokenBaseTreatedAsEmptyObject() throws {
        let out = try SpecMerger.merge(baseData: Data("not json".utf8),
                                       localData: Data(#"{"a": 1}"#.utf8))
        let value = try JSONDecoder().decode(JSONValue.self, from: out)
        XCTAssertEqual(value.objectValue?["a"], .number(1))
    }
}
