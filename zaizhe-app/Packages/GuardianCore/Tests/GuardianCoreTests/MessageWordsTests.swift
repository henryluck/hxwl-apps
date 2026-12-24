import XCTest
@testable import GuardianCore

/// Task 40：问候/报平安快捷语（目标映射按原型 family.html quick()，R-rt-3）与回复资格判定
/// （R-rt-2：问候与报平安统一消费服务端 canReply）。
final class MessageWordsTests: XCTestCase {

    // MARK: 快捷语（问候按 spec §4.4 = child.html 首页；报平安按原型 quick() 逐字）

    func testGreetWordsByTargetRole() {
        XCTAssertEqual(MessageQuickWords.greetWords(targetRole: .parent),
                       ["吃过啦", "注意保暖", "记得吃药"])
        XCTAssertEqual(MessageQuickWords.greetWords(targetRole: .child),
                       ["在忙吗", "爸妈今天挺好", "晚上通电话"])
    }

    func testPeaceWordsByTargetRole() {
        // V4.12.2：报平安快捷语与服务端 P 系列模板对齐（候选随原消息、按模板编号快照），
        // 不再按目标角色区分尾句。
        XCTAssertEqual(MessageQuickWords.peaceWords(targetRole: .parent),
                       ["今天挺好的", "我已到家", "刚吃过饭啦", "出门散散步", "在家休息呢", "准备睡觉了"])
        XCTAssertEqual(MessageQuickWords.peaceWords(targetRole: .child),
                       ["今天挺好的", "我已到家", "刚吃过饭啦", "出门散散步", "在家休息呢", "准备睡觉了"])
    }

    // V4.12.2：回复候选改由服务端按原消息下发（/message/options），本地不再维护回复快捷语。

    // MARK: 文本校验（服务端 messages.py MAX_TEXT_LEN = 50）

    func testTextValidation() {
        XCTAssertNil(MessageTextRule.validate("吃过啦"), "正常文本通过")
        XCTAssertNotNil(MessageTextRule.validate("   "), "纯空白 → 需提示")
        let long = String(repeating: "好", count: 51)
        XCTAssertNotNil(MessageTextRule.validate(long), "51 字超限")
        XCTAssertNil(MessageTextRule.validate(String(repeating: "好", count: 50)), "50 字恰好通过")
        XCTAssertEqual(MessageTextRule.validate("   "), "内容需为 1–50 个字")
    }

    // MARK: 回复资格（R-rt-2：两类条目同一公式 = 服务端 canReply）

    func testReplyEligibleFollowsServerCanReply() {
        XCTAssertTrue(MessageReplyRule.greetReplyEligible(canReply: true),
                      "服务端 canReply=true = 我是收件人且未回复")
        XCTAssertFalse(MessageReplyRule.greetReplyEligible(canReply: false),
                       "已回复或非收件人 → 只读（附录 A：家人之间的问候只读）")
        XCTAssertFalse(MessageReplyRule.greetReplyEligible(canReply: nil))
        XCTAssertTrue(MessageReplyRule.peaceReplyEligible(canReply: true),
                      "报平安与问候同一公式（服务端 Task S2 下发 canReply，R-rt-2）")
        XCTAssertFalse(MessageReplyRule.peaceReplyEligible(canReply: false))
        XCTAssertFalse(MessageReplyRule.peaceReplyEligible(canReply: nil))
    }
}
