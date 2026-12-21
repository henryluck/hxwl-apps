import XCTest
@testable import GuardianCore

/// 错误码语义映射（服务端 app/errors.py 常量 + README 错误码表）。
final class APIErrorTests: XCTestCase {
    func testSemanticPredicates() {
        XCTAssertTrue(APIError(code: 9020, message: "需要有效订阅").isSubscriptionRequired)
        XCTAssertTrue(APIError(code: 9021, message: "登录已失效").isUnauthenticated)
        XCTAssertTrue(APIError(code: 9007, message: "操作过于频繁").isRateLimited)
        XCTAssertTrue(APIError(code: 9023, message: "邀请码无效").isInviteCodeInvalid)
        XCTAssertTrue(APIError(code: 9024, message: "你已在家庭中").isAlreadyInFamily)
        XCTAssertTrue(APIError(code: 9025, message: "仅家庭创建者可操作").isForbidden)
        XCTAssertTrue(APIError(code: 9026, message: "家庭成员已满").isFamilyFull)
        XCTAssertTrue(APIError(code: 9027, message: "这条求助已响应").isSOSNotPending)
        XCTAssertTrue(APIError(code: 9028, message: "该成员不在家庭中").isBusinessInvalid)
    }

    func testServerErrorRange() {
        for code in 9000...9004 {
            XCTAssertTrue(APIError(code: code, message: "内部/上游错误").isServerError, "code \(code)")
        }
        XCTAssertFalse(APIError(code: 9005, message: "").isServerError)
        XCTAssertFalse(APIError(code: 9020, message: "").isServerError)
    }

    func testDecodeFromEnvelope() throws {
        let json = #"{"ok":false,"code":9021,"message":"登录已失效，请重新登录"}"#
        let error = try JSONDecoder().decode(APIError.self, from: Data(json.utf8))
        XCTAssertEqual(error.code, 9021)
        XCTAssertEqual(error.message, "登录已失效，请重新登录")
        XCTAssertTrue(error.isUnauthenticated)
    }

    // MARK: R-47-5（Task 47 修复轮）：localizedDescription 携带错误码与文案（仅日志消费）

    func testLocalizedDescriptionIncludesMessageAndCode() {
        let error = APIError(code: 9021, message: "登录已失效，请重新登录")
        XCTAssertEqual(error.errorDescription, "登录已失效，请重新登录［9021］")
        XCTAssertTrue(error.localizedDescription.contains("登录已失效"),
                      "localizedDescription 必须含服务端文案（排障可读）")
        XCTAssertTrue(error.localizedDescription.contains("9021"),
                      "localizedDescription 必须含错误码")
    }

    func testLocalizedDescriptionWithEmptyMessageStillCarriesCode() {
        let error = APIError(code: 9000, message: "")
        XCTAssertEqual(error.errorDescription, "［9000］")
    }
}
