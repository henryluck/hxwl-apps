import XCTest
@testable import GuardianCore

/// 订阅管理弹层的当前套餐名（自拟兜底「当前订阅」；周/年判断按 spec 商品 id）
final class SubscriptionPlanNameTests: XCTestCase {
    func testWeeklyYearlyAndFallback() {
        XCTAssertEqual(SubscriptionPlanName.name(currentProductID: "com.hxwl.zaizem.guard.week",
                                                 weeklyProductID: "com.hxwl.zaizem.guard.week",
                                                 yearlyProductID: "com.hxwl.zaizem.guard.year"), "周会员")
        XCTAssertEqual(SubscriptionPlanName.name(currentProductID: "com.hxwl.zaizem.guard.year",
                                                 weeklyProductID: "com.hxwl.zaizem.guard.week",
                                                 yearlyProductID: "com.hxwl.zaizem.guard.year"), "年会员")
        XCTAssertEqual(SubscriptionPlanName.name(currentProductID: nil,
                                                 weeklyProductID: "w", yearlyProductID: "y"), "当前订阅")
        XCTAssertEqual(SubscriptionPlanName.name(currentProductID: "other",
                                                 weeklyProductID: "w", yearlyProductID: "y"), "当前订阅")
    }
}
