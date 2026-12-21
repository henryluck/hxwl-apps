import XCTest
@testable import GuardianCore

/// Task 31：选身份页文案（原型 family.html createRolePage / familyRolePage 逐字）。
final class RolePickerCopyTests: XCTestCase {

    func testHeadingAndFixedCopy() {
        XCTAssertEqual(RolePickerCopy.heading, "你在家里是什么身份？")
        XCTAssertEqual(RolePickerCopy.createSubheading, "选择你的身份，开启家庭守护")
        XCTAssertEqual(RolePickerCopy.back, "返回")
        XCTAssertEqual(RolePickerCopy.createContext, "创建家庭")
        XCTAssertEqual(RolePickerCopy.nextButton, "下一步")
        XCTAssertEqual(RolePickerCopy.fixedHint, "身份选定后不可修改")
    }

    func testStepBadgeOnlyForUnsignedCreate() {
        XCTAssertEqual(RolePickerCopy.stepBadge(flow: .create, isSignedIn: false), "· 1/2")
        XCTAssertNil(RolePickerCopy.stepBadge(flow: .create, isSignedIn: true),
                     "已登录直接创建，无步号（原型渲染条件 create && !signedIn）")
        XCTAssertNil(RolePickerCopy.stepBadge(flow: .join, isSignedIn: false),
                     "加入版式没有步号")
        XCTAssertNil(RolePickerCopy.stepBadge(flow: .join, isSignedIn: true))
    }

    func testJoinContextWrapsFamilyName() {
        XCTAssertEqual(RolePickerCopy.joinContext(familyName: "幸福一家"), "加入「幸福一家」")
        XCTAssertEqual(RolePickerCopy.joinContext(familyName: "我的家庭"), "加入「我的家庭」")
    }

    func testCardTitles() {
        XCTAssertEqual(RolePickerCopy.cardTitle(.parent), "我是父母")
        XCTAssertEqual(RolePickerCopy.cardTitle(.child), "我是子女")
    }

    func testCreateCardLines() {
        XCTAssertEqual(RolePickerCopy.cardLines(.parent, flow: .create),
                       ["向子女分享位置", "有事向家人求助"])
        XCTAssertEqual(RolePickerCopy.cardLines(.child, flow: .create),
                       ["查看共享位置", "随时关心家人"])
    }

    func testJoinCardLines() {
        XCTAssertEqual(RolePickerCopy.cardLines(.parent, flow: .join),
                       ["长按求助，", "轻松报平安"])
        XCTAssertEqual(RolePickerCopy.cardLines(.child, flow: .join),
                       ["远程守护，", "随时关心家人"])
    }

    // MARK: - R-48-4 默认选中态（原型 createRolePage 的 selected 表达式）

    /// 创建版式默认选中「我是子女」（原型 `pendingRole === 'parent' ? 'parent' : 'child'`
    /// ——进页时 pendingRole 为空，恒落 child 分支）、「下一步」随之可用。
    func testCreateDefaultsToChildSelection() {
        XCTAssertEqual(RolePickerLogic.defaultSelection(flow: .create), .child,
                       "创建版式默认选中「我是子女」（R-48-4）")
        XCTAssertTrue(RolePickerLogic.isNextEnabled(
            selected: RolePickerLogic.defaultSelection(flow: .create)),
            "默认选中后「下一步」可用")
    }

    /// 加入版式默认不选中（审核稿 10 两卡均为未选态；选卡即继续）。
    func testJoinDefaultsToNoSelection() {
        XCTAssertNil(RolePickerLogic.defaultSelection(flow: .join),
                     "加入版式默认不选中")
        XCTAssertFalse(RolePickerLogic.isNextEnabled(selected: nil))
        XCTAssertTrue(RolePickerLogic.isNextEnabled(selected: .parent))
    }
}
