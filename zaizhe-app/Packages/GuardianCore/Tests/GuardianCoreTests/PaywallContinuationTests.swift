import XCTest
@testable import GuardianCore

/// PaywallContinuation：spec §5.4 的表逐行覆盖（购买成功 / 关闭 × 每个来源 / 入口）。
final class PaywallContinuationTests: XCTestCase {

    // MARK: after_guide —— 购买成功与关闭都是未加入家庭首页

    func testAfterGuide() {
        XCTAssertEqual(PaywallContinuation.action(for: .afterGuide, outcome: .purchased), .goUnjoinedHome)
        XCTAssertEqual(PaywallContinuation.action(for: .afterGuide, outcome: .dismissed), .goUnjoinedHome)
        XCTAssertNil(PaywallContinuation.action(for: .afterGuide, outcome: .purchased).toast)
        XCTAssertNil(PaywallContinuation.action(for: .afterGuide, outcome: .dismissed).toast)
    }

    // MARK: join_family（输入邀请码入口）

    func testJoinFamilyFromCodeInputPurchasedContinuesToRolePicker() {
        // 邀请码在路由侧；纯函数版用 pendingJoinCode 填充
        let withPending = PaywallContinuation.action(for: .joinFamily(entry: .codeInput), outcome: .purchased,
                                                     pendingJoinCode: "123456")
        XCTAssertEqual(withPending, .join(.showRolePicker(code: "123456")))
        XCTAssertEqual(withPending.toast, "订阅成功，请选择你在家庭中的身份")
        // 契约签名版：路由侧自行补码
        let plain = PaywallContinuation.action(for: .joinFamily(entry: .codeInput), outcome: .purchased)
        XCTAssertEqual(plain, .join(.showRolePicker(code: "")))
    }

    func testJoinFamilyFromCodeInputDismissedBackToCodeInput() {
        let action = PaywallContinuation.action(for: .joinFamily(entry: .codeInput), outcome: .dismissed)
        XCTAssertEqual(action, .join(.backToCodeInput))
        XCTAssertEqual(action.toast, "未完成订阅，已返回加入家庭页")
    }

    // MARK: join_family（扫码入口）

    func testJoinFamilyFromScanPurchasedOpensScanner() {
        let action = PaywallContinuation.action(for: .joinFamily(entry: .scan), outcome: .purchased)
        XCTAssertEqual(action, .join(.openScanner))
        XCTAssertEqual(action.toast, "订阅成功，请扫描家人的邀请二维码")
    }

    func testJoinFamilyFromScanDismissedBackToCodeInput() {
        let action = PaywallContinuation.action(for: .joinFamily(entry: .scan), outcome: .dismissed)
        XCTAssertEqual(action, .join(.backToCodeInput))
        XCTAssertEqual(action.toast, "未完成订阅，已返回加入家庭页")
    }

    // MARK: join_family（已选身份入口）

    func testJoinFamilyFromRoleChosenPurchasedFinishesJoin() {
        let action = PaywallContinuation.action(for: .joinFamily(entry: .roleChosen(role: .parent, code: "654321")),
                                                outcome: .purchased)
        XCTAssertEqual(action, .join(.finishJoin(role: .parent, code: "654321")))
        XCTAssertEqual(action.toast, "订阅成功，已加入家庭")

        let childAction = PaywallContinuation.action(for: .joinFamily(entry: .roleChosen(role: .child, code: "111111")),
                                                     outcome: .purchased)
        XCTAssertEqual(childAction, .join(.finishJoin(role: .child, code: "111111")))
    }

    func testJoinFamilyFromRoleChosenDismissedBackToCodeInput() {
        let action = PaywallContinuation.action(for: .joinFamily(entry: .roleChosen(role: .child, code: "111111")),
                                                outcome: .dismissed)
        XCTAssertEqual(action, .join(.backToCodeInput))
        XCTAssertEqual(action.toast, "未完成订阅，已返回加入家庭页")
    }

    // MARK: invite_family（建家成功页入口）

    func testInviteFamilyFromCreatedPagePurchasedUnlocksCreatedPage() {
        let action = PaywallContinuation.action(for: .inviteFamily(entry: .createdPage), outcome: .purchased)
        XCTAssertEqual(action, .invite(.unlockCreatedPage))
        XCTAssertEqual(action.toast, "已开通，可以复制或分享邀请码")
    }

    // MARK: invite_family（邀请面板 / 首页邀请按钮入口）

    func testInviteFamilyFromPanelAndHomeButtonPurchasedOpensPanel() {
        for entry in [PaywallSource.InviteEntry.panel, .homeButton] {
            let action = PaywallContinuation.action(for: .inviteFamily(entry: entry), outcome: .purchased)
            XCTAssertEqual(action, .invite(.openPanel))
            XCTAssertEqual(action.toast, "订阅成功，现在可以邀请家人加入")
        }
    }

    // MARK: invite_family —— 关闭留在原页

    func testInviteFamilyDismissedStays() {
        for entry in [PaywallSource.InviteEntry.createdPage, .panel, .homeButton] {
            let action = PaywallContinuation.action(for: .inviteFamily(entry: entry), outcome: .dismissed)
            XCTAssertEqual(action, .stay)
            XCTAssertNil(action.toast)
        }
    }

    // MARK: sos_response —— 购买成功与关闭都回到原求助弹窗

    func testSOSResponseReopensDialogEitherWay() {
        XCTAssertEqual(PaywallContinuation.action(for: .sosResponse(sosId: 42), outcome: .purchased),
                       .reopenSOS(sosId: 42))
        XCTAssertEqual(PaywallContinuation.action(for: .sosResponse(sosId: 42), outcome: .dismissed),
                       .reopenSOS(sosId: 42))
        XCTAssertNil(PaywallContinuation.action(for: .sosResponse(sosId: 42), outcome: .purchased).toast)
    }

    // MARK: profile_vip / bottom_cta / 区块点击 —— 原地解锁 / 原地

    func testInPlaceSourcesStayEitherWay() {
        let sources: [PaywallSource] = [
            .profileVip,
            .bottomCta,
            .block(.childLocation),
            .block(.activityWeek),
            .block(.settingsMembers),
            .block(.parentSOS),
        ]
        for source in sources {
            XCTAssertEqual(PaywallContinuation.action(for: source, outcome: .purchased), .stay)
            XCTAssertEqual(PaywallContinuation.action(for: source, outcome: .dismissed), .stay)
        }
    }

    // MARK: toast 映射（契约 §9：PostPaywallAction.toast）

    func testToastMapping() {
        XCTAssertNil(PostPaywallAction.stay.toast)
        XCTAssertNil(PostPaywallAction.goUnjoinedHome.toast)
        XCTAssertNil(PostPaywallAction.reopenSOS(sosId: 1).toast)
        XCTAssertEqual(PostPaywallAction.join(.showRolePicker(code: "123456")).toast,
                       "订阅成功，请选择你在家庭中的身份")
        XCTAssertEqual(PostPaywallAction.join(.openScanner).toast, "订阅成功，请扫描家人的邀请二维码")
        XCTAssertEqual(PostPaywallAction.join(.finishJoin(role: .child, code: "123456")).toast,
                       "订阅成功，已加入家庭")
        XCTAssertEqual(PostPaywallAction.join(.backToCodeInput).toast, "未完成订阅，已返回加入家庭页")
        XCTAssertEqual(PostPaywallAction.invite(.unlockCreatedPage).toast, "已开通，可以复制或分享邀请码")
        XCTAssertEqual(PostPaywallAction.invite(.openPanel).toast, "订阅成功，现在可以邀请家人加入")
    }
}
