import XCTest
@testable import GuardianCore

/// Task 36：久未出门提醒设置（原型 inactivity 页 + 服务端 families.py 口径）。
final class InactivityFormTests: XCTestCase {

    func testConstantsMatchServerAndPrototype() {
        XCTAssertEqual(InactivityForm.allowedHours, [8, 12, 24, 36])
        XCTAssertEqual(InactivityForm.defaultHours, 12)
        XCTAssertEqual(InactivityForm.messageLimit, 80)
        XCTAssertEqual(InactivityForm.defaultMessage,
                       "爸妈，今天天气不错，方便的话下楼散散步，或者点一下报平安呀～")
    }

    func testWarmMessagesMatchPrototype() {
        XCTAssertEqual(InactivityForm.warmMessages, [
            "爸妈，今天天气不错，方便的话下楼散散步，或者点一下报平安呀～",
            "很久没看到出门记录啦，在家都挺好的吧？",
            "记得按时吃饭喝水，看到消息点个报平安哦",
        ])
    }

    func testWarmChipLabelTruncates() {
        XCTAssertEqual(InactivityForm.warmChipLabel(InactivityForm.warmMessages[0]),
                       "爸妈，今天天气不错，方便的话…")
        XCTAssertEqual(InactivityForm.warmChipLabel("短消息"), "短消息")
    }

    func testSummary() {
        XCTAssertEqual(InactivityForm.summary(enabled: false, hours: 12, sendMessage: true), "已关闭")
        XCTAssertEqual(InactivityForm.summary(enabled: true, hours: 24, sendMessage: false), "24 小时")
        XCTAssertEqual(InactivityForm.summary(enabled: true, hours: 12, sendMessage: true),
                       "12 小时 · 含关怀消息")
    }

    // MARK: 校验

    func testValidateMessageRequired() {
        XCTAssertEqual(InactivityForm.validate(enabled: true, sendMessage: true, message: ""),
                       .messageRequired)
        XCTAssertEqual(InactivityForm.validate(enabled: true, sendMessage: true, message: "   "),
                       .messageRequired)
    }

    func testValidateAllowsEmptyWhenSendOff() {
        XCTAssertNil(InactivityForm.validate(enabled: true, sendMessage: false, message: ""))
        XCTAssertNil(InactivityForm.validate(enabled: false, sendMessage: true, message: ""))
    }

    func testValidateTooLong() {
        let long = String(repeating: "暖", count: 81)
        XCTAssertEqual(InactivityForm.validate(enabled: true, sendMessage: false, message: long),
                       .messageTooLong)
        XCTAssertNil(InactivityForm.validate(enabled: true, sendMessage: false,
                                             message: String(repeating: "暖", count: 80)))
    }

    func testToastCopy() {
        XCTAssertEqual(InactivityForm.toast(for: .messageRequired), "请填写自定义关怀消息内容")
        XCTAssertEqual(InactivityForm.toast(for: .messageTooLong), "关怀消息不能超过 80 字")
    }

    // MARK: 预览

    func testPreviewLead() {
        XCTAssertEqual(InactivityForm.previewLead(enabled: true, sendMessage: true, hours: 12),
                       "触发 12 小时提醒时，将同步发给妈妈/爸爸：")
        XCTAssertEqual(InactivityForm.previewLead(enabled: true, sendMessage: false, hours: 12),
                       "当前未开启同步发送关怀消息")
        XCTAssertEqual(InactivityForm.previewLead(enabled: false, sendMessage: true, hours: 12),
                       "当前未开启同步发送关怀消息")
        XCTAssertEqual(InactivityForm.emptyPreviewText, "（未填写消息内容）")
    }
}
