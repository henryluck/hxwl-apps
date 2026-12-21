import Foundation

// MARK: - 拨号/无号码弹层文案（Task 40；R-rt-10：一套实现、文案按上下文逐字取原型）

/// 拨号上下文（三个原型入口的文案出处不同——同一弹层组件按样式取文案）
public enum DialCopyStyle: Equatable, CaseIterable {
    /// 家庭设置成员行（child.html:1423 无号码 / :1426 有号码）
    case settings
    /// 子女首页快捷卡与兄弟姐妹卡（child.html:861）、SOS 详情页（child.html:1917）
    case child
    /// 父母首页联系卡与 SOS 全屏警示层（family.html:2136 showPhone）
    case parent
}

/// 三种上下文的标题、正文与无号码文案（原型拨号弹层在审核稿形态下的专用字样一律
/// 不实现，真实产物即实际拨号口径；按钮统一「拨打」自拟）。标题与无号码文案按
/// 样式取；有号码弹层的正文只有设置页样式带「电话号码：」前缀（child.html:1426），
/// child/parent 都是裸号码。
public enum DialCopy {

    /// 无号码弹层标题（settings/child「未设置电话号码」｜parent「没有电话号码」）
    public static func noPhoneTitle(style: DialCopyStyle) -> String {
        style == .parent ? "没有电话号码" : "未设置电话号码"
    }

    /// 无号码弹层正文（settings 提醒去家庭设置补充；child 暂未填写；
    /// parent 尚未维护、暂时无法拨打）
    public static func noPhoneMessage(style: DialCopyStyle, name: String) -> String {
        switch style {
        case .settings:
            return "\(name)暂未填写联系电话，可提醒家人在「家庭设置 · 个人信息」中补充。"
        case .child:
            return "\(name)暂未填写联系电话。"
        case .parent:
            return "\(name)尚未维护电话号码，暂时无法拨打。"
        }
    }

    /// 拨号确认弹层标题（settings/child「打电话给{name}」（child.html:861/:1426）｜
    /// parent「拨打{name}的电话」（family.html:2136））
    public static func dialTitle(style: DialCopyStyle, name: String) -> String {
        style == .parent ? "拨打\(name)的电话" : "打电话给\(name)"
    }

    /// 拨号确认弹层正文（settings「电话号码：{phone}」——child.html:1426 逐字，审核后缀
    /// 「（审核演示，不会实际拨号）」不实现；child/parent 裸号码：child.html:861/:1917
    /// 只显示号码，parent 原型该处是审核专用句，显示号码属自拟——Task 40 修复轮 I-1）
    public static func dialBody(style: DialCopyStyle, phone: String) -> String {
        style == .settings ? "电话号码：\(phone)" : phone
    }
}
