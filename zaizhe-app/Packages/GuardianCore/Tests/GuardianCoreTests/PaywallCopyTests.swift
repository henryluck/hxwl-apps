import XCTest
@testable import GuardianCore

/// Task 28：订阅页套餐文案与价格格式化（文案逐字 pay.html）
final class PaywallCopyTests: XCTestCase {
    private let config = PaywallPlanConfig(
        weeklyProductID: "com.hxwl.zaizem.weekly.test",
        weeklyRenewPrice: 48,
        weeklyIntroPrice: 8,
        lifetimeProductID: "com.hxwl.zaizem.unlimited.test",
        lifetimePrice: 198
    )

    func testDefaultPlanIsLifetime() {
        XCTAssertEqual(PaywallPlanPresenter.defaultPlan, .lifetime)
    }

    func testAmountTextStripsCurrencyAndTrailingZeros() {
        XCTAssertEqual(PaywallPlanPresenter.amountText(fromDisplayPrice: "¥48.00"), "48")
        XCTAssertEqual(PaywallPlanPresenter.amountText(fromDisplayPrice: "¥8.00"), "8")
        XCTAssertEqual(PaywallPlanPresenter.amountText(fromDisplayPrice: "¥198.00"), "198")
        XCTAssertEqual(PaywallPlanPresenter.amountText(fromDisplayPrice: "US$ 1.99"), "1.99")
        XCTAssertEqual(PaywallPlanPresenter.amountText(fromDisplayPrice: "18.00"), "18")
        XCTAssertNil(PaywallPlanPresenter.amountText(fromDisplayPrice: nil))
        XCTAssertNil(PaywallPlanPresenter.amountText(fromDisplayPrice: ""))
        XCTAssertNil(PaywallPlanPresenter.amountText(fromDisplayPrice: "免费"))
    }

    func testAmountTextFromDouble() {
        XCTAssertEqual(PaywallPlanPresenter.amountText(from: 48), "48")
        XCTAssertEqual(PaywallPlanPresenter.amountText(from: 8), "8")
        XCTAssertEqual(PaywallPlanPresenter.amountText(from: 198), "198")
    }

    func testPriceTextFallsBackToConfigWhenStorePriceMissing() {
        XCTAssertEqual(PaywallPlanPresenter.priceText(storeDisplayPrice: nil, fallback: 48), "48")
        XCTAssertEqual(PaywallPlanPresenter.priceText(storeDisplayPrice: "¥198.00", fallback: 198), "198")
    }

    func testWeekDisplayWithIntroEligible() {
        let display = PaywallPlanPresenter.display(
            for: .week, config: config, storeDisplayPrice: nil, storeIntroPrice: nil, introEligible: true)
        XCTAssertEqual(display.plan, .week)
        XCTAssertEqual(display.name, "周会员")
        XCTAssertEqual(display.currency, "¥")
        XCTAssertEqual(display.priceText, "48")
        XCTAssertEqual(display.periodText, " / 周")
        XCTAssertEqual(display.noteText, "首周优惠¥8/ 周")
        XCTAssertEqual(display.ctaText, "首周特惠订阅 · ¥8")
        XCTAssertFalse(display.isRecommended)
    }

    func testWeekDisplayWithoutIntroEligibilityShowsRenewPrice() {
        let display = PaywallPlanPresenter.display(
            for: .week, config: config, storeDisplayPrice: nil, storeIntroPrice: nil, introEligible: false)
        XCTAssertEqual(display.noteText, "¥48 / 周，到期自动续费")
        XCTAssertEqual(display.ctaText, "立即订阅 · ¥48 / 周")
    }

    func testWeekDisplayPrefersStoreKitPrices() {
        let display = PaywallPlanPresenter.display(
            for: .week, config: config,
            storeDisplayPrice: "¥50.00", storeIntroPrice: "¥6.80", introEligible: true)
        XCTAssertEqual(display.priceText, "50")
        XCTAssertEqual(display.noteText, "首周优惠¥6.8/ 周")
        XCTAssertEqual(display.ctaText, "首周特惠订阅 · ¥6.8")
    }

    func testLifetimeDisplay() {
        let display = PaywallPlanPresenter.display(
            for: .lifetime, config: config, storeDisplayPrice: nil, storeIntroPrice: nil, introEligible: true)
        XCTAssertEqual(display.plan, .lifetime)
        XCTAssertEqual(display.name, "终身会员")
        XCTAssertEqual(display.currency, "¥")
        XCTAssertEqual(display.priceText, "198")
        XCTAssertEqual(display.periodText, "")
        XCTAssertEqual(display.noteText, "一次购买，永久有效")
        XCTAssertEqual(display.ctaText, "立即开通 · ¥198")
        XCTAssertTrue(display.isRecommended)
    }

    func testLifetimeDisplayPrefersStoreKitPriceAndIgnoresIntroOffer() {
        let display = PaywallPlanPresenter.display(
            for: .lifetime, config: config,
            storeDisplayPrice: "¥198.00", storeIntroPrice: "¥99.00", introEligible: true)
        XCTAssertEqual(display.priceText, "198")
        XCTAssertEqual(display.noteText, "一次购买，永久有效")
        XCTAssertEqual(display.ctaText, "立即开通 · ¥198")
    }

    func testFixedCopyMatchesPrototype() {
        XCTAssertEqual(PaywallPlanPresenter.title, "守护家庭，安心常伴")
        XCTAssertEqual(PaywallPlanPresenter.agreedPrefix, "已阅读并同意")
        XCTAssertEqual(PaywallPlanPresenter.needAgreementToast, "请先阅读并勾选《隐私政策》及《用户协议》")
        XCTAssertEqual(PaywallPlanPresenter.privacyTitle, "隐私政策")
        XCTAssertEqual(PaywallPlanPresenter.termsTitle, "用户协议")
        XCTAssertEqual(PaywallPlanPresenter.restoreButtonTitle, "恢复购买")
        XCTAssertEqual(PaywallPlanPresenter.restoreInProgressTitle, "校验中…")
        XCTAssertEqual(PaywallPlanPresenter.purchaseInProgressTitle, "正在连接 App Store…")
        XCTAssertEqual(PaywallPlanPresenter.purchaseCancelledToast, "已取消支付，保留当前套餐")
        XCTAssertEqual(PaywallPlanPresenter.purchaseFailureTitle, "支付未完成")
        XCTAssertEqual(PaywallPlanPresenter.purchaseFailureBody, "Apple ID 扣款失败或网络超时。\n当前仍停留在订阅页，套餐选择已保留。")
        XCTAssertEqual(PaywallPlanPresenter.purchaseFailureDismissTitle, "返回套餐页")
        XCTAssertEqual(PaywallPlanPresenter.purchaseFailureRetryTitle, "重新尝试")
        XCTAssertEqual(PaywallPlanPresenter.restoreSuccessTitle, "已恢复购买")
        XCTAssertEqual(PaywallPlanPresenter.restoreSuccessBody(planName: "终身会员"),
                       "检测到有效会员记录（终身会员），已为您恢复全部家庭守护权益。")
        XCTAssertEqual(PaywallPlanPresenter.restoreSuccessButtonTitle, "立即返回使用")
        XCTAssertEqual(PaywallPlanPresenter.restoreEmptyTitle, "未检测到有效会员记录")
        XCTAssertEqual(PaywallPlanPresenter.restoreEmptyBody, "当前 Apple ID 下暂无可恢复的家庭守护会员记录。")
        XCTAssertEqual(PaywallPlanPresenter.restoreEmptyButtonTitle, "知道了")
        XCTAssertEqual(PaywallPlanPresenter.restoreFailureToast, "恢复失败，请稍后重试")
    }

    func testPlanProductIDLookup() {
        XCTAssertEqual(PaywallPlan.week.productID(in: config), "com.hxwl.zaizem.weekly.test")
        XCTAssertEqual(PaywallPlan.lifetime.productID(in: config), "com.hxwl.zaizem.unlimited.test")
    }
}
