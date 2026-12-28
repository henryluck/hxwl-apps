import XCTest
@testable import GuardianCore

/// Task 28：订阅页套餐文案与价格格式化（原型 6a89754f：周会员 / 年会员双订阅，三态展示）
final class PaywallCopyTests: XCTestCase {
    private let config = PaywallPlanConfig(
        weeklyProductID: "com.hxwl.zaizem.weekly.test",
        weeklyRenewPrice: 48,
        weeklyIntroPrice: 8,
        yearlyProductID: "com.hxwl.zaizem.yearly.test",
        yearlyPrice: 198)

    func testDefaultPlanIsYearly() {
        XCTAssertEqual(PaywallPlanPresenter.defaultPlan, .yearly)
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

    func testMonthlyEquivalent() {
        XCTAssertEqual(PaywallPlanPresenter.monthlyEquivalent(ofYearly: 198), "16.5")
        XCTAssertEqual(PaywallPlanPresenter.monthlyEquivalent(ofYearly: 138), "11.5")
        XCTAssertEqual(PaywallPlanPresenter.monthlyEquivalent(ofYearly: 120), "10")
    }

    /// 新人态（原型右上）：周卡主价 = 首周价、角标「首周优惠」、副标题「次周起 ¥48 / 周」
    func testWeekDisplayWithIntroEligible() {
        let display = PaywallPlanPresenter.display(
            for: .week, config: config, introEligible: true)
        XCTAssertEqual(display.plan, .week)
        XCTAssertEqual(display.name, "周会员")
        XCTAssertEqual(display.badgeText, "首周优惠")
        XCTAssertEqual(display.currency, "¥")
        XCTAssertEqual(display.priceText, "8")
        XCTAssertEqual(display.periodText, "")
        XCTAssertEqual(display.subtitleText, "次周起 ¥48 / 周")
        XCTAssertEqual(display.renewalNote, "新人优惠首周¥8，次周起¥48/周，可随时取消")
        XCTAssertEqual(display.ctaText, "继续")
    }

    /// 标准价（原型右下）：周卡主价 = 续费价带周期、无角标
    func testWeekDisplayWithoutIntroEligibilityShowsRenewPrice() {
        let display = PaywallPlanPresenter.display(
            for: .week, config: config, introEligible: false)
        XCTAssertNil(display.badgeText)
        XCTAssertEqual(display.priceText, "48")
        XCTAssertEqual(display.periodText, " / 周")
        XCTAssertEqual(display.subtitleText, "按周订阅，灵活安排")
        XCTAssertEqual(display.renewalNote, "每周自动续订 ¥48，可随时取消")
        XCTAssertEqual(display.ctaText, "继续")
    }

    /// 年会员（原型左下默认选中）：角标「年付更省」、折合月价
    func testYearlyDisplay() {
        let display = PaywallPlanPresenter.display(
            for: .yearly, config: config, introEligible: true)
        XCTAssertEqual(display.plan, .yearly)
        XCTAssertEqual(display.name, "年会员")
        XCTAssertEqual(display.badgeText, "年付更省")
        XCTAssertEqual(display.currency, "¥")
        XCTAssertEqual(display.priceText, "198")
        XCTAssertEqual(display.periodText, " / 年")
        XCTAssertEqual(display.subtitleText, "折合每月仅 ¥16.5")
        XCTAssertEqual(display.renewalNote, "每年一次性支付 ¥198，自动续订，可随时取消")
        XCTAssertEqual(display.ctaText, "继续")
    }

    /// 2026-12-28 产品裁定：价格写死人民币配置价，不随 StoreKit 店面切换。
    /// 回归：沙盒美区店面曾把 ¥6.99 / ¥0.99 / ¥29.99 显示到订阅页。
    func testDisplayIgnoresStoreKitPriceEntirely() {
        let week = PaywallPlanPresenter.display(for: .week, config: config, introEligible: true)
        XCTAssertEqual(week.priceText, "8")
        let yearly = PaywallPlanPresenter.display(for: .yearly, config: config, introEligible: true)
        XCTAssertEqual(yearly.priceText, "198")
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
        XCTAssertEqual(PaywallPlan.yearly.productID(in: config), "com.hxwl.zaizem.yearly.test")
    }
}
