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
        // 原型 quick()：目标为父母 → 尾句〔记得吃药、天凉注意添衣〕；目标为子女 → 尾句〔天凉注意添衣、早点休息〕
        // （spec §4.4 把两组尾句的目标写反了，R-rt-3 以原型为准）
        XCTAssertEqual(MessageQuickWords.peaceWords(targetRole: .parent),
                       ["今天挺好的", "我已到家", "刚吃过饭啦", "出门散散步", "记得吃药", "天凉注意添衣"])
        XCTAssertEqual(MessageQuickWords.peaceWords(targetRole: .child),
                       ["今天挺好的", "我已到家", "刚吃过饭啦", "出门散散步", "天凉注意添衣", "早点休息"])
    }

    func testReplyWords() {
        XCTAssertEqual(MessageQuickWords.replyPeace, ["收到啦", "那就好", "晚上通电话"])
        XCTAssertEqual(MessageQuickWords.replyGreet, ["现在方便", "晚点联系", "晚上通电话"])
    }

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
