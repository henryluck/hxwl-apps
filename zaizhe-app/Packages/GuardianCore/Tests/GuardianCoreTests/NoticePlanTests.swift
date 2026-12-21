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
        XCTAssertEqual(ForegroundNoticePlan.resolve(dataType: "message", sosId: nil, timeSensitive: false),
                       .banner, "问候/报平安/家人回复推送 data.type=message")
        XCTAssertEqual(ForegroundNoticePlan.resolve(dataType: "family", sosId: nil, timeSensitive: false),
                       .banner, "家人加入推送 data.type=family")
    }

    func testFeedAndUnknownAreSilentRefresh() {
        XCTAssertEqual(ForegroundNoticePlan.resolve(dataType: "feed", sosId: nil, timeSensitive: false),
                       .silentRefresh, "地点进出/久未出门推送 data.type=feed → 静默刷新")
        XCTAssertEqual(ForegroundNoticePlan.resolve(dataType: nil, sosId: nil, timeSensitive: false),
                       .silentRefresh)
    }

    // MARK: 点击跳转（spec §5.7：SOS 弹窗、动态页、首页）

    func testTapRoutes() {
        XCTAssertEqual(PushTapRoute.resolve(dataType: "sos", sosId: 3), .openSOS(sosId: 3))
        XCTAssertEqual(PushTapRoute.resolve(dataType: "feed", sosId: nil), .openActivity)
        XCTAssertEqual(PushTapRoute.resolve(dataType: "family", sosId: nil), .openActivity)
        XCTAssertEqual(PushTapRoute.resolve(dataType: "message", sosId: nil), .openHome)
        XCTAssertNil(PushTapRoute.resolve(dataType: nil, sosId: nil))
        XCTAssertNil(PushTapRoute.resolve(dataType: "sos", sosId: nil), "sos 无 sosId → 无法路由")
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
