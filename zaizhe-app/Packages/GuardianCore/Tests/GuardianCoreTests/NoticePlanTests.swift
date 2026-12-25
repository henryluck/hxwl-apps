import XCTest
@testable import GuardianCore

/// Task 42：前台推送呈现计划与点击跳转（spec §5.7；README「推送 data.type」口径）。
final class NoticePlanTests: XCTestCase {

    // MARK: 前台呈现（SOS → 全屏警示层；问候/报平安/家人加入 → 轻提示条；其余 → 静默刷新）

    func testTimeSensitiveSOSOpensAlertLayer() {
        XCTAssertEqual(ForegroundNoticePlan.resolve(dataType: "sos", sosId: 7, timeSensitive: true),
                       .sosAlert(sosId: 7))
    }

    func testSOSResponsePushIsBannerNotAlert() {
        XCTAssertEqual(ForegroundNoticePlan.resolve(dataType: "sos", sosId: 7, timeSensitive: false),
                       .banner, "响应通知是 active 级（README），前台只弹轻提示条")
    }

    func testMessageAndFamilyPushesAreBanners() {
        // V4.12.2 通知矩阵：无 code 的旧载荷按 type 兼容——message/family 为普通互动 → 底栏
        XCTAssertEqual(ForegroundNoticePlan.resolve(dataType: "message", sosId: nil, timeSensitive: false),
                       .toast, "问候/报平安/家人回复推送 data.type=message → 底栏轻提示")
        XCTAssertEqual(ForegroundNoticePlan.resolve(dataType: "family", sosId: nil, timeSensitive: false),
                       .toast, "家人加入推送 data.type=family → 底栏轻提示")
    }

    func testFeedAndUnknownAreSilentRefresh() {
        XCTAssertEqual(ForegroundNoticePlan.resolve(dataType: "feed", sosId: nil, timeSensitive: false),
                       .silentRefresh, "地点进出/久未出门推送 data.type=feed → 静默刷新")
        XCTAssertEqual(ForegroundNoticePlan.resolve(dataType: nil, sosId: nil, timeSensitive: false),
                       .silentRefresh)
    }

    // MARK: V4.12.2 通知矩阵分级（按 data.code）

    func testSOSCodesOpenAlertLayer() {
        XCTAssertEqual(ForegroundNoticePlan.resolve(dataType: "sos", code: "S04", sosId: 9, timeSensitive: true),
                       .sosAlert(sosId: 9), "S04 发起求助（有位置）→ 强弹窗")
        XCTAssertEqual(ForegroundNoticePlan.resolve(dataType: "sos", code: "S05", sosId: 9, timeSensitive: true),
                       .sosAlert(sosId: 9), "S05 发起求助（缺位置）→ 强弹窗")
    }

    func testInactivityAndResponseAreBanners() {
        XCTAssertEqual(ForegroundNoticePlan.resolve(dataType: "feed", code: "L05", sosId: nil, timeSensitive: false),
                       .banner, "L05 久未出门 → 顶部横幅（P1）")
        XCTAssertEqual(ForegroundNoticePlan.resolve(dataType: "sos", code: "S08", sosId: 9, timeSensitive: false),
                       .banner, "S08 求助已响应 → 顶部横幅（P1）")
    }

    func testInteractionCodesAreToasts() {
        for code in ["M01", "M02", "M03", "M05", "L01", "L02", "F02", "S09"] {
            XCTAssertEqual(ForegroundNoticePlan.resolve(dataType: "message", code: code, sosId: nil,
                                                        timeSensitive: false), .toast, "\(code) → 底栏轻提示")
        }
    }

    func testNonPushCodesAreSilent() {
        XCTAssertEqual(ForegroundNoticePlan.resolve(dataType: "family", code: "F03", sosId: nil, timeSensitive: false),
                       .silentRefresh, "家庭消息（不推送）→ 静默")
        XCTAssertEqual(ForegroundNoticePlan.resolve(dataType: "feed", code: "ZZZ", sosId: nil, timeSensitive: false),
                       .silentRefresh, "未知编号 → 静默刷新")
    }

    // MARK: 点击跳转（spec §5.7 + V4.12.2：点通知直达原事件）

    func testTapRoutes() {
        XCTAssertEqual(PushTapRoute.resolve(dataType: "sos", sosId: 3), .openSOS(sosId: 3))
        XCTAssertEqual(PushTapRoute.resolve(dataType: "feed", sosId: nil), .openActivity)
        XCTAssertEqual(PushTapRoute.resolve(dataType: "family", sosId: nil), .openActivity)
        XCTAssertEqual(PushTapRoute.resolve(dataType: "message", sosId: nil), .openHome)
        XCTAssertNil(PushTapRoute.resolve(dataType: nil, sosId: nil))
        XCTAssertNil(PushTapRoute.resolve(dataType: "sos", sosId: nil), "sos 无 sosId → 无法路由")
    }

    func testTapMessageWithIdOpensReplySheet() {
        XCTAssertEqual(PushTapRoute.resolve(dataType: "message", code: "M01", sosId: nil, messageId: 42),
                       .openMessageReply(messageId: 42), "M01 通知带 messageId → 直达原消息回复弹层")
        XCTAssertEqual(PushTapRoute.resolve(dataType: "message", code: "M02", sosId: nil, messageId: 7),
                       .openMessageReply(messageId: 7), "M02 回复通知 → 看原问候的回复结果")
    }

    // MARK: NoticeMatrix 纯查表

    func testNoticeMatrixLevels() {
        XCTAssertEqual(NoticeMatrix.level(code: "S04", dataType: nil), .alert)
        XCTAssertEqual(NoticeMatrix.level(code: "L05", dataType: nil), .banner)
        XCTAssertEqual(NoticeMatrix.level(code: "F07", dataType: nil), .banner)
        XCTAssertEqual(NoticeMatrix.level(code: "M01", dataType: nil), .toast)
        XCTAssertEqual(NoticeMatrix.level(code: "F09", dataType: nil), .silent)
        XCTAssertEqual(NoticeMatrix.level(code: nil, dataType: "message"), .toast)
        XCTAssertEqual(NoticeMatrix.level(code: nil, dataType: "sos"), .alert)
        XCTAssertEqual(NoticeMatrix.level(code: nil, dataType: nil), .silent)
    }

    // MARK: 成员加入差分（创建者轻提示条的轮询兜底）

    func testJoinDiffDetectsNewMember() {
        let joined = FamilyJoinDiff.joinedMemberName(
            previousIds: [1, 2],
            currentMembers: [member(1, "妈妈"), member(2, "爸爸"), member(3, "老周")])
        XCTAssertEqual(joined, "老周")
    }

    func testJoinDiffNilWithoutChangeOrAmbiguous() {
        XCTAssertNil(FamilyJoinDiff.joinedMemberName(
            previousIds: [1, 2],
            currentMembers: [member(1, "妈妈"), member(2, "爸爸")]), "无新增 → nil")
        XCTAssertNil(FamilyJoinDiff.joinedMemberName(
            previousIds: [],
            currentMembers: [member(1, "妈妈"), member(2, "爸爸"), member(3, "老周")]),
            "首帧无基线 → nil（不把已有成员当新增）")
        XCTAssertNil(FamilyJoinDiff.joinedMemberName(
            previousIds: [1],
            currentMembers: [member(1, "妈妈"), member(2, "爸爸"), member(3, "老周"), member(4, "小雨")]),
            "一次多人变动（移出+加入）不可判定 → nil")
    }

    // MARK: 轻提示条文案（原型 notice 逐字）

    func testNoticeBannerCopy() {
        XCTAssertEqual(NoticeBannerCopy.greetingTitle, "收到家人问候")
        XCTAssertEqual(NoticeBannerCopy.familyJoinTitle, "家庭成员加入")
        XCTAssertEqual(NoticeBannerCopy.familyJoinBody(joinedName: "老周"), "老周加入了你创建的家庭")
        XCTAssertEqual(NoticeBannerCopy.greetingBody(senderName: "小雨", body: "记得吃饭"), "小雨：记得吃饭")
    }

    // MARK: 夹具

    private func member(_ id: Int, _ name: String) -> Member {
        let json = """
        {"userId": \(id), "displayName": "\(name)", "phone": "", "role": "parent",
         "joinedAt": 1700000000000, "isOwner": false, "isSelf": false, "latest": null}
        """
        return try! JSONDecoder().decode(Member.self, from: Data(json.utf8))
    }
}

// MARK: - 前台系统呈现选项（测试反馈 12.24 表 row=31：App 内收消息无提示音）

final class NoticeForegroundPresentationTests: XCTestCase {
    func testNonSilentLevelsPlaySound() {
        // P2 轻提示（问候 / 报平安）
        XCTAssertTrue(NoticeMatrix.foregroundPresentationOptions(code: "M01", dataType: "message").contains("sound"))
        // P1 横幅（久未出门）
        XCTAssertTrue(NoticeMatrix.foregroundPresentationOptions(code: "L05", dataType: "feed").contains("sound"))
    }

    func testAlertLevelGetsSoundAndBanner() {
        XCTAssertEqual(NoticeMatrix.foregroundPresentationOptions(code: "S04", dataType: "sos"),
                       ["sound", "banner"])
    }

    func testSilentLevelHandsNothingToSystem() {
        // 矩阵里不发手机通知的编号 / 未知编号：前台仍只静默刷新
        XCTAssertEqual(NoticeMatrix.foregroundPresentationOptions(code: "X99", dataType: nil), [])
        XCTAssertEqual(NoticeMatrix.foregroundPresentationOptions(code: nil, dataType: "unknown"), [])
    }

    func testLegacyPayloadByTypeStillSounds() {
        XCTAssertTrue(NoticeMatrix.foregroundPresentationOptions(code: nil, dataType: "message").contains("sound"))
        XCTAssertTrue(NoticeMatrix.foregroundPresentationOptions(code: nil, dataType: "sos").contains("banner"))
    }

    func testToastAndBannerNeverShowSystemBanner() {
        // App 内自绘横幅/轻提示的级别不叠系统横幅，只借系统声音
        XCTAssertFalse(NoticeMatrix.foregroundPresentationOptions(code: "M01", dataType: "message").contains("banner"))
        XCTAssertFalse(NoticeMatrix.foregroundPresentationOptions(code: "L05", dataType: "feed").contains("banner"))
    }
}
