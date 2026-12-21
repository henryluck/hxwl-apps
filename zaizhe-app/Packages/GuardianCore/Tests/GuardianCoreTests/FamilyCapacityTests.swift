import XCTest
@testable import GuardianCore

/// Task 34：家庭容量判定（上限 6 人；仅创建者在不足 6 人时显示邀请入口）。
/// （Task 32 前移落盘——`InviteCopy.panelCodeTitle` 引用 `FamilyCapacity.maxMembers`。）
final class FamilyCapacityTests: XCTestCase {

    func testMaxMatchesServer() {
        XCTAssertEqual(FamilyCapacity.maxMembers, 6)
    }

    func testCanShowInvite() {
        XCTAssertTrue(FamilyCapacity.canShowInvite(isOwner: true, memberCount: 1))
        XCTAssertTrue(FamilyCapacity.canShowInvite(isOwner: true, memberCount: 5))
        XCTAssertFalse(FamilyCapacity.canShowInvite(isOwner: true, memberCount: 6), "满员不显示")
        XCTAssertFalse(FamilyCapacity.canShowInvite(isOwner: false, memberCount: 1), "非创建者不显示")
    }

    func testRemainingSlots() {
        XCTAssertEqual(FamilyCapacity.remainingSlots(1), 5)
        XCTAssertEqual(FamilyCapacity.remainingSlots(4), 2)
        XCTAssertEqual(FamilyCapacity.remainingSlots(6), 0)
        XCTAssertEqual(FamilyCapacity.remainingSlots(7), 0, "防御：不减为负")
    }

    func testQuotaBadge() {
        XCTAssertEqual(FamilyCapacity.quotaBadge(3), "3 / 6")
        XCTAssertEqual(FamilyCapacity.quotaBadge(6), "6 / 6")
    }
}
