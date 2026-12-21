import XCTest
@testable import GuardianCore

/// 订阅页结局提示判定（Task 26；跨计划裁定：成功提示唯一归属是路由）。
final class PaywallToastResolverTests: XCTestCase {

    func testGenericSuccessConstantIsPrototypeCopy() {
        XCTAssertEqual(PaywallToastResolver.genericPurchaseSuccess, "订阅成功，已解锁全部守护区块")
    }

    func testPurchaseWithoutEntryToastShowsGenericSuccess() {
        XCTAssertEqual(PaywallToastResolver.resolve(outcome: .purchased, entryToast: nil),
                       PaywallToastResolver.genericPurchaseSuccess)
        XCTAssertEqual(PaywallToastResolver.toast(for: .purchased, action: .goUnjoinedHome),
                       PaywallToastResolver.genericPurchaseSuccess,
                       "afterGuide 购买成功（无专属提示）→ 通用成功提示")
    }

    func testEntryToastWinsOverGenericOnPurchase() {
        let entry = "订阅成功，现在可以邀请家人加入"
        XCTAssertEqual(PaywallToastResolver.resolve(outcome: .purchased, entryToast: entry), entry,
                       "入口专属提示优先于通用成功提示")
        // 邀请面板（openPanel）的入口专属提示；建家成功页（unlockCreatedPage）是
        // 「已开通，可以复制或分享邀请码」（原型 family.html:2512/2513、Task 23 映射口径）
        XCTAssertEqual(PaywallToastResolver.toast(for: .purchased, action: .invite(.openPanel)),
                       "订阅成功，现在可以邀请家人加入")
    }

    func testDismissedOnlyShowsEntryToast() {
        XCTAssertNil(PaywallToastResolver.resolve(outcome: .dismissed, entryToast: nil),
                     "关闭且无专属提示 → 不提示")
        let entry = "未完成订阅，已返回加入家庭页"
        XCTAssertEqual(PaywallToastResolver.resolve(outcome: .dismissed, entryToast: entry), entry)
        XCTAssertNil(PaywallToastResolver.toast(for: .dismissed, action: .stay))
    }
}
