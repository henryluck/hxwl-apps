import Foundation

// MARK: - 家庭快照便捷查询（Task 29）

/// 家庭快照便捷查询纯函数（FamilyService 的 myRole/isOwner/parentMembers/childMembers/
/// homePlace/member(userId:) 全部委托到这里；纯函数可测）。
public enum SnapshotQueries {
    /// 我的角色（role ∈ "parent"/"child"，异常串返回 nil）
    public static func myRole(in snapshot: FamilySnapshot) -> FamilyRole? {
        FamilyRole(rawValue: snapshot.family.myRole)
    }

    /// 我是否是家庭创建者
    public static func isOwner(in snapshot: FamilySnapshot) -> Bool {
        snapshot.family.isOwner
    }

    /// 父母成员（保持服务端顺序）
    public static func parentMembers(in snapshot: FamilySnapshot) -> [Member] {
        snapshot.members.filter { $0.role == FamilyRole.parent.rawValue }
    }

    /// 子女成员（保持服务端顺序）
    public static func childMembers(in snapshot: FamilySnapshot) -> [Member] {
        snapshot.members.filter { $0.role == FamilyRole.child.rawValue }
    }

    /// 「家」地点（is_home 恰好一条；坐标可能为 null=「家」待设置）
    public static func homePlace(in snapshot: FamilySnapshot) -> Place? {
        snapshot.places.first(where: { $0.isHome })
    }

    /// 按用户 id 查成员
    public static func member(userId: Int, in snapshot: FamilySnapshot) -> Member? {
        snapshot.members.first(where: { $0.userId == userId })
    }
}
