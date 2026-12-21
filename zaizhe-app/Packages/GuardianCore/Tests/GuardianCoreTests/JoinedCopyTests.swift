import XCTest
@testable import GuardianCore

/// Task 33：欢迎加入页文案（原型 family.html family-joined 逐字）。
final class JoinedCopyTests: XCTestCase {

    func testFixedCopy() {
        XCTAssertEqual(JoinedCopy.stepLabel, "加入家庭")
        XCTAssertEqual(JoinedCopy.subline, "你们已连成一家人，随时可以互相关心与联系")
        XCTAssertEqual(JoinedCopy.infoFamilyLabel, "所属家庭")
        XCTAssertEqual(JoinedCopy.infoRoleLabel, "我的身份")
        XCTAssertEqual(JoinedCopy.enterButton, "进入家庭")
    }

    func testHeadingAndRole() {
        XCTAssertEqual(JoinedCopy.heading(familyName: "幸福一家"), "欢迎加入「幸福一家」")
        XCTAssertEqual(JoinedCopy.roleText(.parent), "父母")
        XCTAssertEqual(JoinedCopy.roleText(.child), "子女")
    }

    func testMemberCountNote() {
        XCTAssertEqual(JoinedCopy.memberCountNote(1), "家庭当前共有 1 位家人")
        XCTAssertEqual(JoinedCopy.memberCountNote(4), "家庭当前共有 4 位家人")
    }
}
