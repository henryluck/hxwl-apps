import XCTest
import Capabilities
import GuardianCore
@testable import Zaizhe

/// [sim] 宿主测试（R-iOS-39）：网络恢复后重试启动 bootstrap 的判据——
/// `AppContainer.shouldRetryBootstrap(state:hasToken:)` 静态纯函数。会话停在 `.unknown`
/// （启动 bootstrap 因网络失败）要重试；方案 A 后无令牌 + `.notLoggedIn` 是「匿名会话
/// 没拿到」的中间态，同样重试；有令牌的 notLoggedIn / noFamily / inFamily 已有结论不重试。
/// SIM_READY=0 时整体 SKIPPED(sim)，不得假装跑过。
@MainActor
final class BootstrapRetryHostTests: XCTestCase {

    func testUnknownWithTokenRetries() {
        XCTAssertTrue(AppContainer.shouldRetryBootstrap(state: .unknown, hasToken: true),
                      "启动 bootstrap 因网络失败停在 .unknown、令牌仍在 → 网络恢复后重试")
    }

    func testUnknownWithoutTokenAlsoRetries() {
        XCTAssertTrue(AppContainer.shouldRetryBootstrap(state: .unknown, hasToken: false),
                      "无令牌的 .unknown 同样是匿名会话未得出的中间态 → 重试")
    }

    func testNotLoggedInWithoutTokenRetries() {
        XCTAssertTrue(AppContainer.shouldRetryBootstrap(state: .notLoggedIn, hasToken: false),
                      "无令牌的 notLoggedIn = 匿名会话因网络失败没拿到 → 重试")
    }

    func testResolvedStatesDoNotRetry() {
        XCTAssertFalse(AppContainer.shouldRetryBootstrap(state: .notLoggedIn, hasToken: true),
                       "有令牌的 notLoggedIn 已有结论")
        XCTAssertFalse(AppContainer.shouldRetryBootstrap(state: .noFamily, hasToken: true),
                       "noFamily 已有结论")
        XCTAssertFalse(AppContainer.shouldRetryBootstrap(state: .inFamily(role: .parent), hasToken: true),
                       "inFamily 已有结论")
    }
}
