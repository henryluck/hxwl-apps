import Foundation

// MARK: - 上锁区块（契约 §9：Task 23 按 spec §5.4 的上锁区块定义 case）

/// 上锁区块（spec §5.4）。rawValue 与原型拉起订阅页时的 source 字符串逐字一致，
/// `PaywallSource.block(_:)` 与埋点直接使用。
public enum LockBlock: String, CaseIterable {
    /// 子女首页 · 位置（实时位置与轨迹）
    case childLocation = "child_location"
    /// 子女首页 · 快捷联系（快捷问候与通话卡 / 日常快捷联系卡共用）
    case childContact = "child_contact"
    /// 子女首页 · 今日动态
    case childFeed = "child_feed"
    /// 动态页 · 近 7 天概况
    case activityWeek = "activity_week"
    /// 动态页 · 全部动态
    case activityHistory = "activity_history"
    /// 设置页 · 家庭成员（子女端与父母端家庭设置共用）
    case settingsMembers = "settings_members"
    /// 设置页 · 家庭设置（常用地点与围栏、久未出门提醒）
    case settingsRules = "settings_rules"
    /// 父母端 · 联系（报平安与一键通话）
    case parentContact = "parent_contact"
    /// 父母端 · SOS（长按紧急求助）
    case parentSOS = "parent_sos"
    /// 父母端 · 今日动态
    case parentFeed = "parent_feed"

    /// 展示类区块（只看不改）：首页今日动态、近 7 天概况、全部历史动态。
    /// 权益过期时这些区块**不上锁**——家庭成员与动态照常可见，过期只在互动环节拉订阅
    ///（2026-12-23 产品口径：过期不清家庭数据）。
    public var isDisplayOnly: Bool {
        switch self {
        case .childFeed, .parentFeed, .activityWeek, .activityHistory: return true
        default: return false
        }
    }
}

// MARK: - 单区块锁态

/// 单个区块的锁态（页面按 `LockPolicy.blockLocks` 取用）。
public struct BlockLock: Equatable {
    public let block: LockBlock
    public let isLocked: Bool
    /// 遮罩提示（锁标旁与无障碍标签共用）；未上锁为空串
    public let maskText: String

    public init(block: LockBlock, isLocked: Bool, maskText: String) {
        self.block = block
        self.isLocked = isLocked
        self.maskText = maskText
    }
}

// MARK: - 锁态策略（spec §5.4：页面不自己判断 isSubscribed，一律问 LockPolicy）

/// 锁态纯函数：输入订阅三态 → 各区块是否上锁、遮罩提示、底部按钮文案。
/// 文案逐字取自原型（child.html 的 child-lock / activity-lock / settings-lock，family.html 的 parent-lock）。
public enum LockPolicy {
    /// 过期态所有区块的统一遮罩提示（原型 aria-label）
    public static let expiredMaskText = "会员已过期 · 点击续费"
    /// SOS 求助弹窗底部提示（待响应且未订阅时显示；原型 sos-hint411）
    public static let sosResponseHint = "可查看求助位置，响应需订阅"

    /// 全部区块的锁态（顺序 = LockBlock.allCases；角色只影响 settingsMembers 的遮罩文案）
    public static func blockLocks(status: SubscriptionStatus, role: FamilyRole) -> [BlockLock] {
        LockBlock.allCases.map {
            BlockLock(block: $0,
                      isLocked: isLocked($0, status: status),
                      maskText: maskText($0, status: status, role: role))
        }
    }

    /// 是否上锁：已订阅全部解锁；未订阅全部上锁（spec §5.4）；
    /// **过期只锁互动环节**——展示类区块（`isDisplayOnly`）放行，数据照常拉取与呈现；
    /// 问候/关心/SOS/邀请成员/查看轨迹等互动区块仍上锁，点击拉订阅页续费。
    /// 待响应 SOS 的入口与求助位置永不上锁——页面上这两处不经过本方法。
    public static func isLocked(_ block: LockBlock, status: SubscriptionStatus) -> Bool {
        switch status {
        case .subscribed: return false
        case .unsubscribed: return true
        case .expired: return !block.isDisplayOnly
        }
    }

    /// 互动环节是否需要订阅（问候 / 关心回复 / SOS 发起与响应 / 邀请成员 / 查看轨迹 / 底部续费入口）：
    /// 已订阅放行，未订阅与过期都拦——过期不清家庭数据，只在互动处拉订阅。
    public static func isInteractionLocked(status: SubscriptionStatus) -> Bool {
        status != .subscribed
    }

    /// 区块遮罩提示；已订阅 / 过期放行的展示类区块为空串。过期态上锁区块统一「会员已过期 · 点击续费」。
    public static func maskText(_ block: LockBlock, status: SubscriptionStatus, role: FamilyRole) -> String {
        guard isLocked(block, status: status) else { return "" }
        if status == .expired { return expiredMaskText }
        switch block {
        case .childLocation: return "实时位置与轨迹 · 点击解锁"
        case .childContact: return "快捷问候与通话 · 点击解锁"
        case .childFeed: return "今日家庭动态 · 点击解锁"
        case .activityWeek: return "近 7 天守护概况 · 点击解锁"
        case .activityHistory: return "全部历史动态 · 点击解锁"
        case .settingsMembers:
            return role == .parent ? "家庭成员与邀请 · 点击解锁" : "家庭成员管理 · 点击解锁"
        case .settingsRules: return "围栏与久未出门设置 · 点击解锁"
        case .parentContact: return "报平安与一键通话 · 点击解锁"
        case .parentSOS: return "SOS 长按紧急求助 · 点击解锁"
        case .parentFeed: return "全家今日动态 · 点击解锁"
        }
    }

    /// 子女首页「日常快捷联系」卡（切换到其他子女、无地图态）的遮罩提示——
    /// 同一区块（child_contact）在原型里的第二种文案。
    public static func siblingContactMaskText(status: SubscriptionStatus) -> String {
        guard status != .subscribed else { return "" }
        return status == .expired ? expiredMaskText : "日常快捷联系 · 点击解锁"
    }

    /// 底部悬浮解锁按钮文案；已订阅为空串（页面不显示该按钮）。
    public static func bottomButtonText(status: SubscriptionStatus) -> String {
        switch status {
        case .subscribed: return ""
        case .expired: return "立即续费守护家人"
        case .unsubscribed: return "立即解锁守护家人"
        }
    }
}
