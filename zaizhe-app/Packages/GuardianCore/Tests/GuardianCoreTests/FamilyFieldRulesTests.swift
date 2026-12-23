import XCTest
@testable import GuardianCore

/// Task 35：称呼 / 电话 / 家庭名校验（口径与 ios-server users.py、families.py 逐字一致）。
final class FamilyFieldRulesTests: XCTestCase {

    // MARK: 称呼（1–10 字）

    func testDisplayNameAcceptsValid() {
        XCTAssertNil(FamilyFieldRules.validateDisplayName("妈妈"))
        XCTAssertNil(FamilyFieldRules.validateDisplayName("  小明 "))
        XCTAssertNil(FamilyFieldRules.validateDisplayName("一二三四五六七八九十"))
    }

    func testDisplayNameRejectsEmptyAndOverlong() {
        XCTAssertEqual(FamilyFieldRules.validateDisplayName(""), "称呼需为 1–10 个字")
        XCTAssertEqual(FamilyFieldRules.validateDisplayName("   "), "称呼需为 1–10 个字")
        XCTAssertEqual(FamilyFieldRules.validateDisplayName("一二三四五六七八九十一"),
                       "称呼需为 1–10 个字", "11 字 = max+1 精确边界（M-6）")
        XCTAssertEqual(FamilyFieldRules.validateDisplayName("一二三四五六七八九十十一"),
                       "称呼需为 1–10 个字")
    }

    // MARK: 电话（可空，非空恰 11 位数字；测试反馈 12.22 row=8）

    func testPhoneAllowsEmpty() {
        XCTAssertNil(FamilyFieldRules.validatePhone(""))
        XCTAssertNil(FamilyFieldRules.validatePhone("   "), "空 = 清空电话")
    }

    func testPhoneBoundaries() {
        XCTAssertNil(FamilyFieldRules.validatePhone("13820196201"), "标准 11 位手机号")
        XCTAssertEqual(FamilyFieldRules.validatePhone("1382019620"),
                       "请输入 11 位手机号", "10 位 = 不足")
        XCTAssertEqual(FamilyFieldRules.validatePhone("138201962011"),
                       "请输入 11 位手机号", "12 位 = 超出")
        XCTAssertEqual(FamilyFieldRules.validatePhone("138 2019 6201"),
                       "请输入 11 位手机号", "带空格不是纯数字（输入框 numberPad 不会产生，trim 后仍带内空格则拒绝）")
        XCTAssertEqual(FamilyFieldRules.validatePhone("abcdefghijk"),
                       "请输入 11 位手机号", "11 位非数字")
    }

    // MARK: 家庭名（1–12 字）

    func testFamilyNameAcceptsValid() {
        XCTAssertNil(FamilyFieldRules.validateFamilyName("幸福一家"))
        XCTAssertNil(FamilyFieldRules.validateFamilyName("我的家庭"))
        XCTAssertNil(FamilyFieldRules.validateFamilyName("一二三四五六七八九十一二"))
    }

    func testFamilyNameRejectsEmptyAndOverlong() {
        XCTAssertEqual(FamilyFieldRules.validateFamilyName(""), "家庭名称需为 1–12 个字")
        XCTAssertEqual(FamilyFieldRules.validateFamilyName("一二三四五六七八九十一二三"),
                       "家庭名称需为 1–12 个字", "13 字 = max+1 精确边界（M-6）")
        XCTAssertEqual(FamilyFieldRules.validateFamilyName(" 一二三四五六七八九十一二三 "),
                       "家庭名称需为 1–12 个字")
    }
}
