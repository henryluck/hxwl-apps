import Foundation

// MARK: - 家庭容量（Task 34；服务端 families.py MAX_MEMBERS = 6，成员上限 6 人）

/// 家庭成员上限相关的纯判定（原型：「仅家庭创建者在不足 6 人时末尾显示『+ 邀请』，普通成员不显示邀请入口」）。
public enum FamilyCapacity {
    /// 成员上限（与服务端 `families.MAX_MEMBERS` 一致）
    public static let maxMembers = 6

    /// 是否显示邀请入口（首页成员条尾部的「邀请」chip、设置页底部的邀请空位）：
    /// 仅创建者且未满员。
    public static func canShowInvite(isOwner: Bool, memberCount: Int) -> Bool {
        isOwner && memberCount < maxMembers
    }

    /// 剩余可加入名额（原型 `还可加入 N 位`；已满返回 0）
    public static func remainingSlots(_ memberCount: Int) -> Int {
        max(0, maxMembers - memberCount)
    }

    /// 成员计数徽标（原型 `N / 6`）
    public static func quotaBadge(_ memberCount: Int) -> String {
        "\(memberCount) / \(maxMembers)"
    }
}
