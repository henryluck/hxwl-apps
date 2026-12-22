import XCTest
@testable import GuardianCore

/// 订阅管理弹层的当前套餐名（自拟兜底「当前会员」；周/终身判断按 spec 商品 id）
final class SubscriptionPlanNameTests: XCTestCase {
    func testWeeklyLifetimeAndFallback() {
        XCTAssertEqual(SubscriptionPlanName.name(currentProductID: "com.hxwl.zaizem.weekly",
                                                 weeklyProductID: "com.hxwl.zaizem.weekly",
                                                 lifetimeProductID: "com.hxwl.zaizem.unlimited"), "周会员")
        XCTAssertEqual(SubscriptionPlanName.name(currentProductID: "com.hxwl.zaizem.unlimited",
                                                 weeklyProductID: "com.hxwl.zaizem.weekly",
                                                 lifetimeProductID: "com.hxwl.zaizem.unlimited"), "终身会员")
        XCTAssertEqual(SubscriptionPlanName.name(currentProductID: nil,
                                                 weeklyProductID: "w", lifetimeProductID: "l"), "当前会员")
        XCTAssertEqual(SubscriptionPlanName.name(currentProductID: "other",
                                                 weeklyProductID: "w", lifetimeProductID: "l"), "当前会员")
    }
}
