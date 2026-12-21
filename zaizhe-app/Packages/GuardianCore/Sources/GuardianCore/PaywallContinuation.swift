import Foundation

// MARK: - 订阅页来源与去向（契约 §9 共用接缝，逐字声明；行为表见 spec §5.4）

/// 订阅页来源（原型拉起订阅页的全部入口）。
public enum PaywallSource: Equatable {
    /// 引导结束「继续」时未订阅或过期
    case afterGuide
    /// 加入家庭流程中（按入口区分）
    case joinFamily(entry: JoinEntry)
    /// 邀请相关（按入口区分）
    case inviteFamily(entry: InviteEntry)
    /// 待响应 SOS 弹窗里点「我来响应」
    case sosResponse(sosId: Int)
    /// 「我的」页守护会员卡
    case profileVip
    /// 底部悬浮解锁条
    case bottomCta
    /// 上锁区块点击（source 字符串 = LockBlock.rawValue）
    case block(LockBlock)

    public enum JoinEntry: Equatable { case codeInput, scan, roleChosen(role: FamilyRole, code: String) }
    public enum InviteEntry: Equatable { case createdPage, panel, homeButton }
}

/// 订阅页关闭方式：购买成功或用户关闭。
public enum PaywallOutcome: Equatable { case purchased, dismissed }

/// 订阅页去向（spec §5.4 的表；`toast` 为需要提示的原型文案，无则 nil）。
public enum PostPaywallAction: Equatable {
    /// 留在原页 / 原地解锁
    case stay
    /// 未加入家庭首页
    case goUnjoinedHome
    /// 加入流程续接
    case join(JoinStep)
    /// 邀请续接
    case invite(InviteStep)
    /// 回到原求助弹窗（购买后需再点「我来响应」）
    case reopenSOS(sosId: Int)

    public enum JoinStep: Equatable { case showRolePicker(code: String), openScanner,
                                      finishJoin(role: FamilyRole, code: String), backToCodeInput }
    public enum InviteStep: Equatable { case unlockCreatedPage, openPanel }

    /// 需要提示的文案（原型原文），无则 nil。
    /// `.stay`、`.goUnjoinedHome`、`.reopenSOS` 无提示；购买成功的通用提示
    /// 「订阅成功，已解锁全部守护区块」由路由侧在 `outcome == .purchased` 且本值为 nil 时给出。
    public var toast: String? {
        switch self {
        case .stay, .goUnjoinedHome, .reopenSOS:
            return nil
        case .join(let step):
            switch step {
            case .showRolePicker: return "订阅成功，请选择你在家庭中的身份"
            case .openScanner: return "订阅成功，请扫描家人的邀请二维码"
            case .finishJoin: return "订阅成功，已加入家庭"
            case .backToCodeInput: return "未完成订阅，已返回加入家庭页"
            }
        case .invite(let step):
            switch step {
            case .unlockCreatedPage: return "已开通，可以复制或分享邀请码"
            case .openPanel: return "订阅成功，现在可以邀请家人加入"
            }
        }
    }
}

// MARK: - 去向纯函数（spec §5.4 表）

/// spec §5.4 的表：记录订阅页来源，决定关闭或购买成功后的去向。
public enum PaywallContinuation {

    /// spec §5.4 的表；购买成功与关闭各自的去向。
    /// `joinFamily(.codeInput)` 购买成功时邀请码未知（用户输入在路由侧），等价于 `pendingJoinCode` 传空串，
    /// 路由侧用自己已核对的邀请码补上 `JoinStep.showRolePicker(code:)`。
    public static func action(for source: PaywallSource, outcome: PaywallOutcome) -> PostPaywallAction {
        action(for: source, outcome: outcome, pendingJoinCode: "")
    }

    /// 带路由侧当前邀请码的版本：`joinFamily(.codeInput)` 购买成功时
    /// 用 `pendingJoinCode` 填充 `JoinStep.showRolePicker(code:)`。
    public static func action(for source: PaywallSource, outcome: PaywallOutcome,
                              pendingJoinCode: String) -> PostPaywallAction {
        switch source {
        case .afterGuide:
            // 购买成功与关闭都进未加入家庭首页（spec §5.4 第一行）
            return .goUnjoinedHome

        case .joinFamily(let entry):
            switch outcome {
            case .purchased:
                switch entry {
                case .codeInput:
                    return .join(.showRolePicker(code: pendingJoinCode))
                case .scan:
                    return .join(.openScanner)
                case .roleChosen(let role, let code):
                    return .join(.finishJoin(role: role, code: code))
                }
            case .dismissed:
                // 关闭一律回到输入邀请码页（spec §5.4；原型 stage='family-join'）
                return .join(.backToCodeInput)
            }

        case .inviteFamily(let entry):
            switch outcome {
            case .purchased:
                switch entry {
                case .createdPage:
                    // 建家成功页 → 留在邀请页并解锁（原型 toast）
                    return .invite(.unlockCreatedPage)
                case .panel, .homeButton:
                    // 邀请面板或首页邀请按钮 → 自动弹出邀请面板
                    return .invite(.openPanel)
                }
            case .dismissed:
                // 关闭留在原页
                return .stay
            }

        case .sosResponse(let sosId):
            // 购买成功与关闭都回到原求助弹窗（购买后需再点「我来响应」）
            return .reopenSOS(sosId: sosId)

        case .profileVip, .bottomCta, .block:
            // 原地解锁 / 原地
            return .stay
        }
    }
}
