import XCTest
@testable import GuardianCore

/// 订阅管理弹层的当前套餐名（自拟兜底「当前会员」；周/年判断按 spec 商品 id）
final class SubscriptionPlanNameTests: XCTestCase {
    func testWeeklyYearlyAndFallback() {
        XCTAssertEqual(SubscriptionPlanName.name(currentProductID: "com.hxwl.zaizem.weekly",
                                                 weeklyProductID: "com.hxwl.zaizem.weekly",
                                                 yearlyProductID: "com.hxwl.zaizem.yearly"), "周会员")
        XCTAssertEqual(SubscriptionPlanName.name(currentProductID: "com.hxwl.zaizem.yearly",
                                                 weeklyProductID: "com.hxwl.zaizem.weekly",
                                                 yearlyProductID: "com.hxwl.zaizem.yearly"), "年会员")
        XCTAssertEqual(SubscriptionPlanName.name(currentProductID: nil,
                                                 weeklyProductID: "w", yearlyProductID: "y"), "当前会员")
        XCTAssertEqual(SubscriptionPlanName.name(currentProductID: "other",
                                                 weeklyProductID: "w", yearlyProductID: "y"), "当前会员")
    }
}
