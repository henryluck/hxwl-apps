import XCTest
@testable import GuardianCore

/// InviteCodeParser：用户输入 / 剪贴板 / 二维码 / 深链 的 6 位数字邀请码解析。
final class InviteCodeParserTests: XCTestCase {

    private func assertCode(_ raw: String, _ expected: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        let result = Result<String, Error> { try InviteCodeParser.parse(raw) }
        guard case .success(let code) = result else {
            XCTFail("应解析成功：\(raw) → \(result)", file: file, line: line)
            return
        }
        XCTAssertEqual(code, expected, file: file, line: line)
    }

    private func assertError(_ raw: String, _ expected: InviteCodeError,
                             file: StaticString = #filePath, line: UInt = #line) {
        do {
            let code = try InviteCodeParser.parse(raw)
            XCTFail("应失败却得到 \(code)：\(raw)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? InviteCodeError, expected, file: file, line: line)
        }
    }

    // MARK: 纯数字

    func testPlainSixDigits() {
        assertCode("123456", "123456")
        assertCode("000000", "000000")
        assertCode("  654321  ", "654321")   // 首尾空白
        assertCode("\n903712\n", "903712")
    }

    // MARK: 二维码 / 模拟扫码内容（原型「123 456」含空格）

    func testQRContentWithSpaces() {
        assertCode("123 456", "123456")
        assertCode("1 2 3 4 5 6", "123456")
    }

    // MARK: 夹在说明文字里（family.html 分享文案原文）

    func testShareTextContainsCode() {
        assertCode("家庭邀请码：123456。打开「在这儿吗」，选择「输入邀请码加入家庭」。", "123456")
        assertCode("家庭邀请码：234567。复制后即可发送给家人。", "234567")
    }

    // MARK: 深链 URL（短 scheme 与包名 scheme）

    func testDeepLinkWithCodeQuery() {
        assertCode("zaizhema://invite?code=345678", "345678")
        assertCode("com.hxwl.zaizem://invite?code=456789", "456789")
        assertCode("zaizhema://invite?code=345 678", "345678")
        assertCode("zaizhema://invite?code=345678&src=share", "345678")
    }

    // MARK: 失败分支

    func testEmptyInput() {
        assertError("", .empty)
        assertError("   ", .empty)
        assertError("\n\t ", .empty)
    }

    func testNonDigitContent() {
        assertError("12a456", .containsNonDigit)
        assertError("邀请码忘了", .containsNonDigit)
        assertError("１２３４５６", .containsNonDigit)   // 全角数字不认
    }

    func testWrongLength() {
        assertError("12345", .invalidLength)
        assertError("1234567", .invalidLength)
        assertError("12345678", .invalidLength)
        assertError("12 345", .invalidLength)            // 去空白后 5 位
    }

    func testLinkWithoutCodeParam() {
        assertError("zaizhema://invite", .containsNonDigit)
        assertError("zaizhema://invite?src=share", .containsNonDigit)
    }

    // MARK: 输入框约束

    func testInputMaxLengthMatchesPrototype() {
        XCTAssertEqual(InviteCodeParser.inputMaxLength, 24)
    }
}
