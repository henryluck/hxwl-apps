import Foundation

// MARK: - 问候 / 报平安快捷语与回复资格（Task 40）

/// 快捷语（V4.12.2 起与交互字典对齐：每条快捷语都能在服务端 reply_templates 里找到
/// 同方向模板，这样收件人回复时拿到的是贴合原意的 3 条候选，而不是 U01 兜底）。
///
/// 问候按 spec §4.4 = child.html 首页清单；报平安的目标映射按原型 `family.html`
/// 的 `quick()` 逐字（R-rt-3：spec §4.4 把两组尾句的目标写反了，以原型为准）。
/// 报平安尾句原为「天凉注意添衣 / 早点休息 / 记得吃药」——这些在字典里是父母→父母的
/// **问候**（K 系列），不是报平安；V4.12.2 改为 P 系列模板句，保证回复候选贴合原意。
public enum MessageQuickWords {
    /// 子女 → 父母（问候；G10 吃过啦 / G02 注意保暖 / G03 记得吃药）
    public static let greetToParent = ["吃过啦", "注意保暖", "记得吃药"]
    /// 子女 → 其他子女（问候；B01/B02/B03）
    public static let greetToChild = ["在忙吗", "爸妈今天挺好", "晚上通电话"]
    /// 父母 → 子女（报平安；P01–P04 本次覆盖 + P05/P06 按需扩展）
    public static let peaceToChild = ["今天挺好的", "我已到家", "刚吃过饭啦", "出门散散步", "在家休息呢", "准备睡觉了"]
    /// 父母 → 另一位父母（报平安；同上——字典里报平安不区分目标角色）
    public static let peaceToParent = ["今天挺好的", "我已到家", "刚吃过饭啦", "出门散散步", "在家休息呢", "准备睡觉了"]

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
