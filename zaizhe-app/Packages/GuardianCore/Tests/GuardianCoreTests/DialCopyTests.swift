import XCTest
@testable import GuardianCore

/// Task 40：拨号/无号码弹层文案（R-rt-10：同一弹层组件按上下文样式取原型逐字文案；
/// settings = child.html:1423/:1426、child = child.html:861/:1917、parent = family.html:2136）。
final class DialCopyTests: XCTestCase {

    func testNoPhoneTitleByStyle() {
        XCTAssertEqual(DialCopy.noPhoneTitle(style: .settings), "未设置电话号码")
        XCTAssertEqual(DialCopy.noPhoneTitle(style: .child), "未设置电话号码")
        XCTAssertEqual(DialCopy.noPhoneTitle(style: .parent), "没有电话号码")
    }

    func testNoPhoneMessageSettings() {
        XCTAssertEqual(DialCopy.noPhoneMessage(style: .settings, name: "妈妈"),
                       "妈妈暂未填写联系电话，可提醒家人在「家庭设置 · 个人信息」中补充。")
    }

    func testNoPhoneMessageChild() {
        XCTAssertEqual(DialCopy.noPhoneMessage(style: .child, name: "妈妈"),
                       "妈妈暂未填写联系电话。")
    }

    func testNoPhoneMessageParent() {
        XCTAssertEqual(DialCopy.noPhoneMessage(style: .parent, name: "妈妈"),
                       "妈妈尚未维护电话号码，暂时无法拨打。")
    }

    func testDialTitleByStyle() {
        XCTAssertEqual(DialCopy.dialTitle(style: .settings, name: "妈妈"), "打电话给妈妈")
        XCTAssertEqual(DialCopy.dialTitle(style: .child, name: "妈妈"), "打电话给妈妈")
        XCTAssertEqual(DialCopy.dialTitle(style: .parent, name: "妈妈"), "拨打妈妈的电话")
    }

    func testDialBodyByStyle() {
        // 号码用非真实段位的占位串（纯格式校验，dialBody 不校验号码格式）
        XCTAssertEqual(DialCopy.dialBody(style: .settings, phone: "12345678"),
                       "电话号码：12345678", "设置页样式带「电话号码：」前缀（child.html:1426 逐字）")
        XCTAssertEqual(DialCopy.dialBody(style: .child, phone: "12345678"),
                       "12345678", "子女端样式显示裸号码（child.html:861/:1917）")
        XCTAssertEqual(DialCopy.dialBody(style: .parent, phone: "12345678"),
                       "12345678", "父母端样式显示裸号码（原型该处为审核专用句，显示号码属自拟）")
    }

    func testStyleCoversThreePrototypeContexts() {
        XCTAssertEqual(DialCopyStyle.allCases.count, 3, "settings / child / parent 三种原型上下文")
    }
}
