import XCTest
import Capabilities
import GuardianCore
@testable import GuardianKit

/// Task 28：订阅页状态机（购买成功/取消/失败、协议勾选、恢复三分支）
final class PaywallViewModelTests: XCTestCase {
    private let config = PaywallPlanConfig(
        weeklyProductID: "com.hxwl.zaizem.weekly.test",
        weeklyRenewPrice: 48,
        weeklyIntroPrice: 8,
        yearlyProductID: "com.hxwl.zaizem.yearly.test",
        yearlyPrice: 198)

    @MainActor
    private func makeVM(_ fake: FakePayService,
                        onOutcome: @escaping (PaywallOutcome) -> Void = { _ in }) -> PaywallViewModel {
        PaywallViewModel(pay: fake, config: config, onOutcome: onOutcome)
    }

    @MainActor
    func testSubscribeWithoutAgreementShakesAndToasts() async {
        let fake = FakePayService()
        let vm = makeVM(fake)
        vm.agreed = false
        await vm.subscribeTapped()
        XCTAssertEqual(vm.termsShakeTrigger, 1)
        XCTAssertEqual(vm.toast, "请先阅读并勾选《隐私政策》及《用户协议》")
        XCTAssertEqual(fake.purchaseCalls, [])
    }

    @MainActor
    func testSubscribeSuccessReportsPurchasedWithoutToast() async {
        let fake = FakePayService()
        fake.purchaseResult = true
        var outcomes: [PaywallOutcome] = []
        let vm = makeVM(fake) { outcomes.append($0) }
        vm.selectPlan(.yearly)
        await vm.subscribeTapped()
        XCTAssertEqual(fake.purchaseCalls, ["com.hxwl.zaizem.yearly.test"])
        XCTAssertNil(vm.toast, "订阅页不自带成功提示（通用提示由路由给出，Task 26）")
        XCTAssertEqual(vm.phase, .idle)
        XCTAssertEqual(outcomes, [.purchased])
    }

    @MainActor
    func testSubscribeCancelledShowsToastNotDialog() async {
        let fake = FakePayService()   // purchaseResult 为 nil → 抛 userCancelled
        let vm = makeVM(fake)
        await vm.subscribeTapped()
        XCTAssertNil(vm.dialog)
        XCTAssertEqual(vm.toast, "已取消支付，保留当前套餐")
    }

    @MainActor
    func testSubscribeWhileAlreadySubscribedShortCircuitsToPurchased() async {
        // 12.30 防御：本机已订阅时不调 purchase()（StoreKit 对已订阅同商品短路不弹支付框，
        // 用户感知「点了没反应」），直接按购买成功收口让路由按来源续接
        let fake = FakePayService(isSubscribed: true, hasSubscriptionHistory: true)
        var outcomes: [PaywallOutcome] = []
        let vm = makeVM(fake) { outcomes.append($0) }
        await vm.subscribeTapped()
        XCTAssertEqual(fake.purchaseCalls, [], "已订阅不得再调 purchase")
        XCTAssertEqual(outcomes, [.purchased])
        XCTAssertEqual(vm.phase, .idle)
    }

    @MainActor
    func testSubscribeFailureShowsDialog() async {
        let fake = FakePayService()
        fake.purchaseError = APIError(code: 9000, message: "网络断开")
        let vm = makeVM(fake)
        await vm.subscribeTapped()
        XCTAssertEqual(vm.dialog, .purchaseFailure)
        XCTAssertNil(vm.toast)
    }

    @MainActor
    func testFailureDialogRetryRepurchases() async {
        let fake = FakePayService()
        fake.purchaseResult = true
        let vm = makeVM(fake)
        vm.agreed = true
        await vm.failureDialogRetryTapped()
        XCTAssertEqual(vm.dialog, nil)
        XCTAssertEqual(fake.purchaseCalls, ["com.hxwl.zaizem.yearly.test"])
    }

    @MainActor
    func testRestoreSuccessShowsDialogWithPlanName() async {
        let fake = FakePayService(isSubscribed: true, hasSubscriptionHistory: true)
        let vm = makeVM(fake)
        await vm.restoreTapped()
        XCTAssertEqual(vm.dialog, .restoreSuccess(planName: "年会员"))
        vm.restoreSuccessConfirmed()
        XCTAssertNil(vm.dialog)
    }

    @MainActor
    func testRestoreEmptyShowsDialog() async {
        let fake = FakePayService()
        let vm = makeVM(fake)
        await vm.restoreTapped()
        XCTAssertEqual(vm.dialog, .restoreEmpty)
    }

    @MainActor
    func testPlanDisplayFallsBackToConfigWhenProductsMissing() {
        let fake = FakePayService()
        let vm = makeVM(fake)
        XCTAssertEqual(vm.planDisplay(.yearly).ctaText, "继续")
        XCTAssertEqual(vm.planDisplay(.week).subtitleText, "次周起 ¥48 / 周")
    }
}
