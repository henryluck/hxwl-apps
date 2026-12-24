import Foundation

// MARK: - 家庭流程种类（Task 31；原型 role 页与 join-role 页共用一套版式、文案不同）

/// 家庭流程种类：创建版式（建家）/ 加入版式（凭已核对的邀请码加入）。
public enum FamilyFlowKind: Equatable {
    case create
    case join
}

// MARK: - 选身份页文案（原型 family.html `createRolePage` / `familyRolePage`，逐字）

/// 选身份页文案与卡片内容（创建版式与加入版式的差异都来自原型两处模板的字面差异）。
public enum RolePickerCopy {
    /// 页面大标题（两个版式相同）
    public static let heading = "你在家里是什么身份？"
    /// 创建版式的副标题（加入版式没有这一行——原型 createRolePage 有 `<p>`，familyRolePage 没有）
    public static let createSubheading = "选择你的身份，开启家庭守护"
    /// 顶栏返回
    public static let back = "返回"
    /// 创建版式顶栏语境（固定）
    public static let createContext = "创建家庭"
    /// 创建版式步号徽标：方案 A（2026-12-22）后建家不再经登录步骤，恒为 nil。
    /// 参数保留（调用方签名不变，避免连锁改动）；原「未登录显示 · 1/2」的语义已不存在。
    public static func stepBadge(flow: FamilyFlowKind, isSignedIn: Bool) -> String? {
        nil
    }
    /// 加入版式顶栏语境（原型 `${pendingFlow==='create'?'创建家庭':'加入「幸福一家」'}`）
    public static func joinContext(familyName: String) -> String {
        "加入「\(familyName)」"
    }
    /// 底部主按钮（两个版式相同）
    public static let nextButton = "下一步"
    /// 加入版式底部主按钮（V4.12.2：选身份 + 选头像后点「继续」）
    public static let continueButton = "继续"
    /// 底部固定提示（两个版式相同）
    public static let fixedHint = "身份选定后不可修改"

    // MARK: - 头像分类（V4.12.2：选身份后再选「妈妈/爸爸」或「儿子/女儿」；不猜性别）

    /// 头像四类 → 服务端 group 值
    public enum AvatarGroup: String, CaseIterable, Equatable {
        case mother, father, son, daughter

        /// 角色对应的两个分类（父母 → 妈妈/爸爸；子女 → 儿子/女儿）
        public static func groups(for role: FamilyRole) -> [AvatarGroup] {
            role == .parent ? [.mother, .father] : [.son, .daughter]
        }

        /// 展示名
        public var title: String {
            switch self {
            case .mother: return "妈妈"
            case .father: return "爸爸"
            case .son: return "儿子"
            case .daughter: return "女儿"
            }
        }

        /// 角色匹配校验（与服务端 profile_rules.map_group 同口径）
        public var role: FamilyRole {
            self == .mother || self == .father ? .parent : .child
        }
    }

    /// 头像二选一区标题
    public static let avatarHeading = "选择你的头像"
    /// 头像二选一区说明（同类池耗尽时服务端走文字占位，这里不承诺）
    public static let avatarHint = "用于在家人的首页、地图和动态里标识你；同类头像已被占用时将显示文字占位"

    /// 卡片标题（原型 `我是父母` / `我是子女`）
    public static func cardTitle(_ role: FamilyRole) -> String {
        role == .parent ? "我是父母" : "我是子女"
    }

    /// 卡片两行说明（原型创建版式 `portraits` 数组与加入版式 `choices` 数组逐字）。
    public static func cardLines(_ role: FamilyRole, flow: FamilyFlowKind) -> [String] {
        switch (role, flow) {
        case (.parent, .create): return ["向子女分享位置", "有事向家人求助"]
        case (.child, .create): return ["查看共享位置", "随时关心家人"]
        case (.parent, .join): return ["长按求助，", "轻松报平安"]
        case (.child, .join): return ["远程守护，", "随时关心家人"]
        }
    }
}

// MARK: - 选身份页默认选中态（Task 48 修复轮 R-48-4）

/// 选身份页的默认选中逻辑（原型 `createRolePage` 的
/// `const selected = pendingRole === 'parent' ? 'parent' : 'child'`——创建版式恒默认
/// 选中「我是子女」、主按钮可用；加入版式（审核稿 10）默认不选中，点卡即继续）。
public enum RolePickerLogic {
    /// 进入页面时的初始选中态。
    public static func defaultSelection(flow: FamilyFlowKind) -> FamilyRole? {
        flow == .create ? .child : nil
    }

    /// 创建版式「下一步」可用性（随选中态；加入版式没有该按钮）。
    public static func isNextEnabled(selected: FamilyRole?) -> Bool {
        selected != nil
    }
}
