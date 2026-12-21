import Foundation

// MARK: - 订阅页结局的轻提示判定（Task 26；跨计划裁定：成功提示的唯一归属是路由）
//
// 订阅页本体不自弹成功提示（D 侧 Task 28 的真实订阅页会删掉自弹逻辑），
// 路由派发 PostPaywallAction 时统一经本判定取文案：
//   购买成功 ∧ 入口无专属提示 → 通用成功提示（原型 child.html:1685 / family.html:2515 原文）
//   其余（关闭、或入口有专属提示）→ 透传入口提示（可能为 nil = 不提示）

public enum PaywallToastResolver {
    /// 通用购买成功提示（原型原文，逐字）。
    public static let genericPurchaseSuccess = "订阅成功，已解锁全部守护区块"

    /// 路由派发入口：从续接动作取入口专属提示再判定。
    public static func toast(for outcome: PaywallOutcome, action: PostPaywallAction) -> String? {
        resolve(outcome: outcome, entryToast: action.toast)
    }

    /// 纯判定（swift test 直测；不依赖 Task 23 的 toast 映射细节）。
    public static func resolve(outcome: PaywallOutcome, entryToast: String?) -> String? {
        if outcome == .purchased, entryToast == nil {
            return genericPurchaseSuccess
        }
        return entryToast
    }
}
