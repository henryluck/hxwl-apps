import Foundation

// MARK: - 欢迎加入页文案（Task 33；原型 family.html `family-joined`，逐字）

/// 欢迎加入页（`joined` 入口）的文案纯函数。
public enum JoinedCopy {
    /// 顶部步号（原型 `<span class="v2-step">加入家庭</span>`）
    public static let stepLabel = "加入家庭"
    /// 卡片标题（原型 `欢迎加入「幸福一家」`）
    public static func heading(familyName: String) -> String {
        "欢迎加入「\(familyName)」"
    }
    /// 副标题（原型 `.v4-joined-sub`）
    public static let subline = "你们已连成一家人，随时可以互相关心与联系"
    /// 成员叠排头像下的注记（原型 `家庭当前共有 N 位家人`）
    public static func memberCountNote(_ count: Int) -> String {
        "家庭当前共有 \(count) 位家人"
    }
    /// 信息行标签（原型 `.v4-joined-row`）
    public static let infoFamilyLabel = "所属家庭"
    public static let infoRoleLabel = "我的身份"
    /// 身份展示（原型 `role==='parent'?'父母':'子女'`）
    public static func roleText(_ role: FamilyRole) -> String {
        role == .parent ? "父母" : "子女"
    }
    /// 底部主按钮（原型 `进入家庭`；按身份与订阅状态直达首页，不进等待页）
    public static let enterButton = "进入家庭"
}
