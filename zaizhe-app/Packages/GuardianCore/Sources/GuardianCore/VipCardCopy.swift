import Foundation

// MARK: - 守护会员卡三态文案（Task 35；原型 child.html `applyLockState` 的 vip 分支，逐字）

/// 「我的」页守护会员卡（已订阅 / 未订阅 / 过期三态联动；订阅页本体由 Task 28 负责）。
public enum VipCardCopy {
    public static let title = "守护会员"

    /// 副标题（原型 `vip-subtitle`）
    public static func subtitle(_ status: SubscriptionStatus) -> String {
        switch status {
        case .subscribed: return "守护权益生效中，安心陪伴每一天"
        case .expired: return "会员已到期，续费立即恢复守护"
        case .unsubscribed: return "开通个人守护会员，随时掌握家人平安"
        }
    }

    /// 状态胶囊（原型 `pass-status`：「✓ 已订阅」的 ✓ 是图标，文本为「已订阅」）
    public static func statusPill(_ status: SubscriptionStatus) -> String {
        switch status {
        case .subscribed: return "已订阅"
        case .expired: return "会员已过期"
        case .unsubscribed: return "未订阅"
        }
    }

    /// 主按钮（原型 `profile-primary-btn`；未订阅/过期拉订阅页 profile_vip）
    public static func primaryButton(_ status: SubscriptionStatus) -> String {
        switch status {
        case .subscribed: return "会员权益"
        case .expired: return "立即续费"
        case .unsubscribed: return "立即开通"
        }
    }

    /// 次按钮（原型「订阅管理」）
    public static let secondaryButton = "订阅管理"

    /// 权益标签（原型 `.v4-vip-perks` 四枚）
    public static let perks = ["实时位置", "今日轨迹", "常用地点围栏", "SOS 优先通知"]
}
