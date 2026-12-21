import Foundation

// MARK: - 问候 / 报平安快捷语与回复资格（Task 40）

/// 快捷语。问候按 spec §4.4 = child.html 首页清单；报平安的目标映射按原型 `family.html`
/// 的 `quick()` 逐字（R-rt-3：spec §4.4 把两组尾句的目标写反了，以原型为准——
/// 目标为父母以「记得吃药」收尾、目标为子女以「早点休息」收尾）。
public enum MessageQuickWords {
    /// 子女 → 父母（问候；原型 child.html parent-suggestions）
    public static let greetToParent = ["吃过啦", "注意保暖", "记得吃药"]
    /// 子女 → 其他子女（问候；原型 child.html sibling-suggestions）
    public static let greetToChild = ["在忙吗", "爸妈今天挺好", "晚上通电话"]
    /// 父母 → 子女（报平安；原型 quick() 目标为子女的六个词）
    public static let peaceToChild = ["今天挺好的", "我已到家", "刚吃过饭啦", "出门散散步", "天凉注意添衣", "早点休息"]
    /// 父母 → 另一位父母（报平安；原型 quick() 目标为父母的六个词）
    public static let peaceToParent = ["今天挺好的", "我已到家", "刚吃过饭啦", "出门散散步", "记得吃药", "天凉注意添衣"]
    /// 回复报平安（spec §4.4）
    public static let replyPeace = ["收到啦", "那就好", "晚上通电话"]
    /// 回复问候（spec §4.4）
    public static let replyGreet = ["现在方便", "晚点联系", "晚上通电话"]

    /// 按目标角色取问候快捷语
    public static func greetWords(targetRole: FamilyRole) -> [String] {
        targetRole == .parent ? greetToParent : greetToChild
    }

    /// 按目标角色取报平安快捷语
    public static func peaceWords(targetRole: FamilyRole) -> [String] {
        targetRole == .child ? peaceToChild : peaceToParent
    }
}

/// 消息文本规则（服务端 app/family/messages.py：strip 后 1–50 字，否则 9028）
public enum MessageTextRule {
    /// 服务端 MAX_TEXT_LEN
    public static let maxLength = 50

    /// 提交前校验：nil = 通过；非 nil = 提示文案（本地预检文案，自拟；服务端原文以包络 message 为准）
    public static func validate(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "内容需为 1–50 个字" }
        guard text.count <= maxLength else { return "内容需为 1–50 个字" }
        return nil
    }
}

/// 回复资格判定（R-rt-2：服务端 Task S2 给 feed 的问候与报平安条目都补了 `canReply`，
/// 同一公式 = 查看者是收件人且未回复——客户端直接消费，不做本地推测；
/// 原「两人家庭 ∨ 本机收过前台推送」的推测与 MessageReceiptLog 已删）。
public enum MessageReplyRule {

    public static func greetReplyEligible(canReply: Bool?) -> Bool {
        canReply == true
    }

    public static func peaceReplyEligible(canReply: Bool?) -> Bool {
        canReply == true
    }
}
