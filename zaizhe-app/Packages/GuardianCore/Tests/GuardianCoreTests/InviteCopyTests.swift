import XCTest
@testable import GuardianCore

/// Task 32：邀请页 / 邀请面板文案与呈现形态（原型 family.html family-invite 与 openV4InviteDialog 逐字）。
final class InviteCopyTests: XCTestCase {

    // MARK: 呈现形态

    func testDisplayResolve() {
        XCTAssertEqual(InvitePageDisplay.resolve(origin: .createdPage, status: .subscribed), .unlocked)
        XCTAssertEqual(InvitePageDisplay.resolve(origin: .createdPage, status: .unsubscribed), .masked)
        XCTAssertEqual(InvitePageDisplay.resolve(origin: .createdPage, status: .expired), .masked)
        XCTAssertEqual(InvitePageDisplay.resolve(origin: .panel, status: .subscribed), .unlocked,
                       "面板只在已订阅时可达，恒解锁")
        // Task 32 修复轮 M-1：pin 面板分支与订阅态无关（origin 判定在前）
        XCTAssertEqual(InvitePageDisplay.resolve(origin: .panel, status: .unsubscribed), .unlocked,
                       "面板不在未订阅时可达，但 resolve 语义恒解锁")
        XCTAssertEqual(InvitePageDisplay.resolve(origin: .panel, status: .expired), .unlocked,
                       "面板不在过期时可达，但 resolve 语义恒解锁")
    }

    // MARK: 邀请码文案

    func testGrouped() {
        XCTAssertEqual(InviteCopy.grouped("123456"), "123 456")
        XCTAssertEqual(InviteCopy.grouped("000000"), "000 000")
        XCTAssertEqual(InviteCopy.grouped("12345"), "12345", "非 6 位原样返回（防御）")
    }

    func testShareMessages() {
        XCTAssertEqual(InviteCopy.shareMessage("123456"),
                       "家庭邀请码：123456。打开「在这儿吗」，选择「输入邀请码加入家庭」。")
        XCTAssertEqual(InviteCopy.fallbackMessage("123456"),
                       "家庭邀请码：123456。复制后即可发送给家人。")
        XCTAssertEqual(InviteCopy.shareTitle, "邀请加入我的家庭")
        XCTAssertEqual(InviteCopy.copiedToast, "已复制邀请码")
        XCTAssertEqual(InviteCopy.fallbackTitle, "分享邀请码给家人")
        XCTAssertEqual(InviteCopy.fallbackCopyButton, "复制邀请码")
    }

    // MARK: 标题与步号

    func testStepLabelAndHeading() {
        XCTAssertEqual(InviteCopy.stepLabel(.createdPage), "创建家庭 · 2/2")
        // Task 32 修复轮 M-4：步号取原型 family.html:1586（inviteOrigin!=='create' → 「邀请家人」），
        // 卡片标题（:1589）才是「邀请家人加入」——两者不同。
        XCTAssertEqual(InviteCopy.stepLabel(.panel), "邀请家人")
        XCTAssertEqual(InviteCopy.heading(.createdPage), "家庭创建成功")
        XCTAssertEqual(InviteCopy.heading(.panel), "邀请家人加入")
    }

    func testDescription() {
        XCTAssertEqual(InviteCopy.description(.createdPage, display: .unlocked, familyName: "幸福一家"),
                       "将二维码或邀请码发给家人，即可加入「幸福一家」")
        XCTAssertEqual(InviteCopy.description(.createdPage, display: .masked, familyName: "幸福一家"),
                       "开通守护会员后，即可获取邀请码与二维码邀请家人加入「幸福一家」")
    }

    func testFootnote() {
        XCTAssertEqual(InviteCopy.footnote(.unlocked), "后续可在「家庭设置」中随时查看二维码与邀请码。")
        XCTAssertEqual(InviteCopy.footnote(.masked), "仅创建家庭的家人可邀请成员；守护会员按个人订阅生效。")
    }

    // MARK: 遮罩态

    func testMaskedCopy() {
        XCTAssertEqual(InviteCopy.payButtonTitle(expired: false), "开通守护会员并邀请家人")
        XCTAssertEqual(InviteCopy.payButtonTitle(expired: true), "续费守护会员并邀请家人")
        XCTAssertEqual(InviteCopy.lockVeilLabel(expired: false), "开通守护会员后即可邀请家人")
        XCTAssertEqual(InviteCopy.lockVeilLabel(expired: true), "会员已过期 · 点击续费并邀请家人")
        XCTAssertEqual(InviteCopy.maskedCodeBadge, "待解锁")
        XCTAssertEqual(InviteCopy.maskedCodeCopyLabel, "复制")
    }

    // MARK: 解锁态按钮与二维码弹层

    func testUnlockedButtons() {
        XCTAssertEqual(InviteCopy.shareQRButton, "分享二维码")
        XCTAssertEqual(InviteCopy.shareCodeButton, "分享邀请码")
        XCTAssertEqual(InviteCopy.laterButton, "稍后邀请，进入家庭")
        XCTAssertEqual(InviteCopy.qrSheetTitle, "家庭邀请二维码")
        XCTAssertEqual(InviteCopy.qrSheetShareButton, "分享二维码")
        XCTAssertEqual(InviteCopy.qrSheetSaveButton, "保存二维码图片")
        XCTAssertEqual(InviteCopy.qrShareFallbackNotice, "请保存二维码图片，再发给家人。")
    }

    // MARK: 面板

    func testPanelCopy() {
        XCTAssertEqual(InviteCopy.panelTitle, "邀请家人加入")
        XCTAssertEqual(InviteCopy.panelCodeTitle(memberCount: 3),
                       "家庭邀请码（当前 3/6 位成员，仅创建者可邀请）")
        XCTAssertEqual(InviteCopy.panelCopyButton, "复制")
        XCTAssertEqual(InviteCopy.panelShareCodeButton, "分享邀请码给家人")
        XCTAssertEqual(InviteCopy.panelGenerateQRButton, "生成邀请二维码")
        XCTAssertEqual(InviteCopy.notOwnerMessage(familyName: "幸福一家"),
                       "仅创建家庭的家人可以邀请新成员加入「幸福一家」。")
        XCTAssertEqual(InviteCopy.slotHint(remaining: 3), "还可加入 3 位")
        // Task 32 修复轮 M-2：空位边界（满员 0 与最后 1 位）
        XCTAssertEqual(InviteCopy.slotHint(remaining: 0), "还可加入 0 位")
        XCTAssertEqual(InviteCopy.slotHint(remaining: 1), "还可加入 1 位")
    }
}
