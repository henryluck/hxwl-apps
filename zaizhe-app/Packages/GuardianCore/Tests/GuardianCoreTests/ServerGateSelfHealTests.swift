import XCTest
@testable import GuardianCore

/// 9020 自愈判定（R-46-1）：家庭业务收到 9020 且本机有有效订阅时，静默补报一次权益
/// （storeRestore 口径）后重试原请求一次。判定是纯函数：重试仅当
/// 「本机权益为已订阅 ∧ 补报动作确已发出」——其余情况重试必得同样的 9020，
/// 照既有分支重抛（补报失败不阻塞，下次 9020 或手动恢复购买再报）。
final class ServerGateSelfHealTests: XCTestCase {
    func testRetriesOnlyWhenSubscribedAndReported() {
        XCTAssertTrue(ServerGateSelfHeal.shouldRetryOriginalRequest(
            localStatus: .subscribed, entitlementReported: true), "已订阅 + 补报成功 → 重试一次")
    }

    func testDoesNotRetryWhenReportDidNotHappen() {
        XCTAssertFalse(ServerGateSelfHeal.shouldRetryOriginalRequest(
            localStatus: .subscribed, entitlementReported: false),
            "补报未发出（未订阅/无订单/上报失败）→ 不重试，重试必得同样的 9020")
    }

    func testDoesNotRetryWhenNotSubscribed() {
        XCTAssertFalse(ServerGateSelfHeal.shouldRetryOriginalRequest(
            localStatus: .unsubscribed, entitlementReported: true))
        XCTAssertFalse(ServerGateSelfHeal.shouldRetryOriginalRequest(
            localStatus: .expired, entitlementReported: true),
            "过期（有历史但无有效交易）→ 服务端仍会 9020，不重试")
        XCTAssertFalse(ServerGateSelfHeal.shouldRetryOriginalRequest(
            localStatus: .unsubscribed, entitlementReported: false))
    }
}
