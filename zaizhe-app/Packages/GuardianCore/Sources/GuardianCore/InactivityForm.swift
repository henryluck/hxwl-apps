import Foundation

// MARK: - 久未出门提醒设置（Task 36；原型 inactivity 页 + ios-server families.py 口径）

/// 久未出门提醒的设置项校验、摘要与预览文案（阈值档位、80 字上限、内置暖心话术）。
/// 页面文案统一取 child.html（共享设置页双端一致；与 spec 假设 A5 同口径，见计划说明）。
public enum InactivityForm {
    /// 阈值档位（服务端 `ALLOWED_INACTIVITY_HOURS`；原型 chips「8/12/24/36 小时」）
    public static let allowedHours: [Int] = [8, 12, 24, 36]
    /// 默认阈值（服务端与原型初值）
    public static let defaultHours = 12
    /// 关怀消息上限（服务端：超过 80 字报「关怀消息不能超过 80 字」）
    public static let messageLimit = 80
    /// 默认消息（原型初值 `v3InactMsg`）
    public static let defaultMessage = "爸妈，今天天气不错，方便的话下楼散散步，或者点一下报平安呀～"

    /// 内置暖心话术（原型 `V3_WARM_MSGS` 三条逐字；chips 标签取前 14 字 + …）
    public static let warmMessages: [String] = [
        "爸妈，今天天气不错，方便的话下楼散散步，或者点一下报平安呀～",
        "很久没看到出门记录啦，在家都挺好的吧？",
        "记得按时吃饭喝水，看到消息点个报平安哦",
    ]

    /// 话术 chip 的截断标签（原型 `t.slice(0,14)+'…'`）
    public static func warmChipLabel(_ message: String) -> String {
        message.count > 14 ? "\(message.prefix(14))…" : message
    }

    /// 家庭设置里「久未出门提醒」行的摘要（原型 `v3InactSummary`）
    public static func summary(enabled: Bool, hours: Int, sendMessage: Bool) -> String {
        guard enabled else { return "已关闭" }
        return "\(hours) 小时" + (sendMessage ? " · 含关怀消息" : "")
    }

    // MARK: 提交校验

    public enum Problem: Equatable {
        /// 开启关怀消息但内容为空（child.html toast：「请填写自定义关怀消息内容」）
        case messageRequired
        /// 内容超 80 字（服务端文案「关怀消息不能超过 80 字」）
        case messageTooLong
    }

    /// 保存前校验（开关开启且同步关怀消息时，消息不得为空；内容 ≤80 字）
    public static func validate(enabled: Bool, sendMessage: Bool, message: String) -> Problem? {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if enabled && sendMessage && trimmed.isEmpty {
            return .messageRequired
        }
        if trimmed.count > messageLimit {
            return .messageTooLong
        }
        return nil
    }

    /// 校验结果对应的提示文案
    public static func toast(for problem: Problem) -> String {
        switch problem {
        case .messageRequired: return "请填写自定义关怀消息内容"
        case .messageTooLong: return "关怀消息不能超过 \(messageLimit) 字"
        }
    }

    // MARK: 实时预览（原型 `v3-preview`）

    /// 预览区引导语（child.html 口径：`触发 N 小时提醒时，将同步发给妈妈/爸爸：`）
    public static func previewLead(enabled: Bool, sendMessage: Bool, hours: Int) -> String {
        enabled && sendMessage
            ? "触发 \(hours) 小时提醒时，将同步发给妈妈/爸爸："
            : "当前未开启同步发送关怀消息"
    }

    /// 消息气泡的空态占位（原型 `（未填写消息内容）`）
    public static let emptyPreviewText = "（未填写消息内容）"
}
