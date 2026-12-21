import XCTest
import Capabilities
import GuardianCore
@testable import GuardianKit

/// Task 28：订阅页状态机（购买成功/取消/失败、协议勾选、恢复三分支）
final class PaywallViewModelTests: XCTestCase {
    private let config = PaywallPlanConfig(
        weeklyProductID: "com.hxwl.zaizem.guard.week.test",
        weeklyRenewPrice: 18,
        weeklyIntroPrice: 15.8,
        yearlyProductID: "com.hxwl.zaizem.guard.year.test",
        yearlyRenewPrice: 138)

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
        vm.selectPlan(.year)
        await vm.subscribeTapped()
        XCTAssertEqual(fake.purchaseCalls, ["com.hxwl.zaizem.guard.year.test"])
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
        XCTAssertEqual(fake.purchaseCalls, ["com.hxwl.zaizem.guard.year.test"])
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
        XCTAssertEqual(vm.planDisplay(.year).ctaText, "立即订阅 · ¥138 / 年")
        XCTAssertEqual(vm.planDisplay(.week).noteText, "首周优惠¥15.8/ 周")
    }
}
