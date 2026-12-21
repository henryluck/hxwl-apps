import XCTest
@testable import GuardianCore

/// Task 28：订阅页套餐文案与价格格式化（文案逐字 pay.html）
final class PaywallCopyTests: XCTestCase {
    private let config = PaywallPlanConfig(
        weeklyProductID: "com.hxwl.zaizem.guard.week.test",
        weeklyRenewPrice: 18,
        weeklyIntroPrice: 15.8,
        yearlyProductID: "com.hxwl.zaizem.guard.year.test",
        yearlyRenewPrice: 138
    )

    func testDefaultPlanIsYear() {
        XCTAssertEqual(PaywallPlanPresenter.defaultPlan, .year)
    }

    func testAmountTextStripsCurrencyAndTrailingZeros() {
        XCTAssertEqual(PaywallPlanPresenter.amountText(fromDisplayPrice: "¥18.00"), "18")
        XCTAssertEqual(PaywallPlanPresenter.amountText(fromDisplayPrice: "¥15.80"), "15.8")
        XCTAssertEqual(PaywallPlanPresenter.amountText(fromDisplayPrice: "¥138.00"), "138")
        XCTAssertEqual(PaywallPlanPresenter.amountText(fromDisplayPrice: "US$ 1.99"), "1.99")
        XCTAssertEqual(PaywallPlanPresenter.amountText(fromDisplayPrice: "18.00"), "18")
        XCTAssertNil(PaywallPlanPresenter.amountText(fromDisplayPrice: nil))
        XCTAssertNil(PaywallPlanPresenter.amountText(fromDisplayPrice: ""))
        XCTAssertNil(PaywallPlanPresenter.amountText(fromDisplayPrice: "免费"))
    }

    func testAmountTextFromDouble() {
        XCTAssertEqual(PaywallPlanPresenter.amountText(from: 18), "18")
        XCTAssertEqual(PaywallPlanPresenter.amountText(from: 15.8), "15.8")
        XCTAssertEqual(PaywallPlanPresenter.amountText(from: 138), "138")
    }

    func testPriceTextFallsBackToConfigWhenStorePriceMissing() {
        XCTAssertEqual(PaywallPlanPresenter.priceText(storeDisplayPrice: nil, fallback: 18), "18")
        XCTAssertEqual(PaywallPlanPresenter.priceText(storeDisplayPrice: "¥138.00", fallback: 138), "138")
    }

    func testMonthlyText() {
        XCTAssertEqual(PaywallPlanPresenter.monthlyText(yearlyPrice: 138), "11.5")
    }

    func testWeekDisplayWithIntroEligible() {
        let display = PaywallPlanPresenter.display(
            for: .week, config: config, storeDisplayPrice: nil, storeIntroPrice: nil, introEligible: true)
        XCTAssertEqual(display.plan, .week)
        XCTAssertEqual(display.name, "周会员")
        XCTAssertEqual(display.currency, "¥")
        XCTAssertEqual(display.priceText, "18")
        XCTAssertEqual(display.periodText, " / 周")
        XCTAssertEqual(display.noteText, "首周优惠¥15.8/ 周")
        XCTAssertEqual(display.ctaText, "首周特惠订阅 · ¥15.8")
        XCTAssertFalse(display.isRecommended)
    }

    func testWeekDisplayWithoutIntroEligibilityShowsRenewPrice() {
        let display = PaywallPlanPresenter.display(
            for: .week, config: config, storeDisplayPrice: nil, storeIntroPrice: nil, introEligible: false)
        XCTAssertEqual(display.noteText, "¥18 / 周，到期自动续费")
        XCTAssertEqual(display.ctaText, "立即订阅 · ¥18 / 周")
    }

    func testWeekDisplayPrefersStoreKitPrices() {
        let display = PaywallPlanPresenter.display(
            for: .week, config: config,
            storeDisplayPrice: "¥20.00", storeIntroPrice: "¥6.80", introEligible: true)
        XCTAssertEqual(display.priceText, "20")
        XCTAssertEqual(display.noteText, "首周优惠¥6.8/ 周")
        XCTAssertEqual(display.ctaText, "首周特惠订阅 · ¥6.8")
    }

    func testYearDisplay() {
        let display = PaywallPlanPresenter.display(
            for: .year, config: config, storeDisplayPrice: nil, storeIntroPrice: nil, introEligible: true)
        XCTAssertEqual(display.plan, .year)
        XCTAssertEqual(display.name, "年会员")
        XCTAssertEqual(display.currency, "¥")
        XCTAssertEqual(display.priceText, "138")
        XCTAssertEqual(display.periodText, " / 年")
        XCTAssertEqual(display.noteText, "折合 ¥11.5 / 月")
        XCTAssertEqual(display.ctaText, "立即订阅 · ¥138 / 年")
        XCTAssertTrue(display.isRecommended)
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
        XCTAssertEqual(PaywallPlanPresenter.restoreSuccessBody(planName: "年会员"),
                       "检测到有效订阅记录（年会员），已为您恢复全部家庭守护权益。")
        XCTAssertEqual(PaywallPlanPresenter.restoreSuccessButtonTitle, "立即返回使用")
        XCTAssertEqual(PaywallPlanPresenter.restoreEmptyTitle, "未检测到有效会员记录")
        XCTAssertEqual(PaywallPlanPresenter.restoreEmptyBody, "当前 Apple ID 下暂无可恢复的家庭守护会员订阅记录。")
        XCTAssertEqual(PaywallPlanPresenter.restoreEmptyButtonTitle, "知道了")
        XCTAssertEqual(PaywallPlanPresenter.restoreFailureToast, "恢复失败，请稍后重试")
    }

    func testPlanProductIDLookup() {
        XCTAssertEqual(PaywallPlan.week.productID(in: config), "com.hxwl.zaizem.guard.week.test")
        XCTAssertEqual(PaywallPlan.year.productID(in: config), "com.hxwl.zaizem.guard.year.test")
    }
}
