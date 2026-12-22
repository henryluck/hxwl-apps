import XCTest
@testable import GuardianCore

/// 会员权益弹层文案（原型 child.html services.benefits 逐字）
final class BenefitsCopyTests: XCTestCase {
    func testTitleAndItemsMatchPrototype() {
        XCTAssertEqual(BenefitsCopy.title, "会员权益")
        XCTAssertEqual(BenefitsCopy.items, [
            "实时位置共享 · 查看父母当前位置",
            "到家离开提醒 · 常用地点自动通知",
            "今日轨迹回顾 · 查看当天的出行记录",
            "家人求助响应 · 向家人发出求助并查看位置",
        ])
    }
}
