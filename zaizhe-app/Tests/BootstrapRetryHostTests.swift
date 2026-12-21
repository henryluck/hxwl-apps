import XCTest
import Capabilities
import GuardianCore
@testable import Zaizhe

/// [sim] 宿主测试（R-iOS-39）：网络恢复后重试启动 bootstrap 的判据——
/// `AppContainer.shouldRetryBootstrap(state:hasToken:)` 静态纯函数。会话停在 `.unknown`
/// 且令牌仍在（启动 bootstrap 因网络失败）才重试；其余状态已有结论不重试。
/// SIM_READY=0 时整体 SKIPPED(sim)，不得假装跑过。
@MainActor
final class BootstrapRetryHostTests: XCTestCase {

    func testUnknownWithTokenRetries() {
        XCTAssertTrue(AppContainer.shouldRetryBootstrap(state: .unknown, hasToken: true),
                      "启动 bootstrap 因网络失败停在 .unknown、令牌仍在 → 网络恢复后重试")
    }

    func testUnknownWithoutTokenDoesNotRetry() {
        XCTAssertFalse(AppContainer.shouldRetryBootstrap(state: .unknown, hasToken: false),
                       "无令牌（未登录）无 bootstrap 可重试")
    }

    func testResolvedStatesDoNotRetry() {
        XCTAssertFalse(AppContainer.shouldRetryBootstrap(state: .notLoggedIn, hasToken: false),
                       "notLoggedIn 已有结论")
        XCTAssertFalse(AppContainer.shouldRetryBootstrap(state: .noFamily, hasToken: true),
                       "noFamily 已有结论")
        XCTAssertFalse(AppContainer.shouldRetryBootstrap(state: .inFamily(role: .parent), hasToken: true),
                       "inFamily 已有结论")
    }
}
