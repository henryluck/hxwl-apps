import XCTest
@testable import GuardianCore

/// Task 35：守护会员卡三态文案（原型 child.html applyLockState 的 vip 分支逐字）。
final class VipCardCopyTests: XCTestCase {

    func testTitleAndPerks() {
        XCTAssertEqual(VipCardCopy.title, "守护会员")
        XCTAssertEqual(VipCardCopy.perks, ["实时位置", "今日轨迹", "常用地点围栏", "SOS 优先通知"])
        XCTAssertEqual(VipCardCopy.secondaryButton, "订阅管理")
    }

    func testSubscribedState() {
        XCTAssertEqual(VipCardCopy.subtitle(.subscribed), "守护权益生效中，安心陪伴每一天")
        XCTAssertEqual(VipCardCopy.statusPill(.subscribed), "已订阅")
        XCTAssertEqual(VipCardCopy.primaryButton(.subscribed), "会员权益")
    }

    func testUnsubscribedState() {
        XCTAssertEqual(VipCardCopy.subtitle(.unsubscribed), "开通个人守护会员，随时掌握家人平安")
        XCTAssertEqual(VipCardCopy.statusPill(.unsubscribed), "未订阅")
        XCTAssertEqual(VipCardCopy.primaryButton(.unsubscribed), "立即开通")
    }

    func testExpiredState() {
        XCTAssertEqual(VipCardCopy.subtitle(.expired), "会员已到期，续费立即恢复守护")
        XCTAssertEqual(VipCardCopy.statusPill(.expired), "会员已过期")
        XCTAssertEqual(VipCardCopy.primaryButton(.expired), "立即续费")
    }
}
