import Capabilities
import Combine
import CoreKit
import Foundation
import GuardianCore

// MARK: - 订阅页状态机（pay.html 行为的 SwiftUI 移植；文案全部取 PaywallPlanPresenter）

@MainActor
final class PaywallViewModel: ObservableObject {
    /// 按钮阶段：idle=常态；connecting=已点订阅、等待 StoreKit（CTA 显示「正在连接 App Store…」）
    enum Phase: Equatable {
        case idle
        case connecting
    }

    /// 居中弹层（原型 dialog；支付确认模拟弹层不做，真实支付弹层由系统提供）
    enum Dialog: Equatable {
        case purchaseFailure
        case restoreSuccess(planName: String)
        case restoreEmpty
    }

    // MARK: 可观察状态

    /// 选中套餐（默认年会员：PaywallPlanPresenter.defaultPlan）
    @Published var selectedPlan: PaywallPlan = PaywallPlanPresenter.defaultPlan
    /// 协议勾选（pay.html `#agree` 默认 checked）
    @Published var agreed = true
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var toast: String?
    @Published private(set) var dialog: Dialog?
    /// 协议行抖动触发计数（原型 `v43-terms-shake`；每次未勾选点订阅 +1，View 靠 onChange 播放）
    @Published private(set) var termsShakeTrigger = 0
    /// 恢复购买进行中（按钮显示「校验中…」并禁用）
    @Published private(set) var restoreInFlight = false

    // MARK: 依赖

    let pay: any PayService
    let config: PaywallPlanConfig
    private var toastTask: Task<Void, Never>?
    private(set) var onOutcome: (PaywallOutcome) -> Void

    init(pay: any PayService, config: PaywallPlanConfig,
         onOutcome: @escaping (PaywallOutcome) -> Void) {
        self.pay = pay
        self.config = config
        self.onOutcome = onOutcome
    }

    deinit { toastTask?.cancel() }

    // MARK: 套餐展示（价格固定 spec 配置价；2026-12-28 起不读 StoreKit displayPrice）

    func planDisplay(_ plan: PaywallPlan) -> PaywallPlanDisplay {
        PaywallPlanPresenter.display(
            for: plan, config: config,
            introEligible: pay.isEligibleForIntroOffer)
    }

    /// 恢复购买按钮文案（原型：校验中… → 恢复购买）
    var restoreButtonTitle: String {
        restoreInFlight ? PaywallPlanPresenter.restoreInProgressTitle
                        : PaywallPlanPresenter.restoreButtonTitle
    }

    // MARK: 交互

    func selectPlan(_ plan: PaywallPlan) {
        selectedPlan = plan
    }

    func closeTapped() {
        onOutcome(.dismissed)
    }

    /// 点订阅（pay.html `next.onclick`：未勾选 → 抖动 + 提示；勾选 → 调 PayService）
    func subscribeTapped() async {
        guard phase != .connecting else { return }
        guard agreed else {
            termsShakeTrigger += 1
            showToast(PaywallPlanPresenter.needAgreementToast)
            return
        }
        // 12.30 防御：本机已订阅时不再调 purchase()——StoreKitPayService 对「已订阅且同商品」
        // 短路返回 true 不弹支付框，用户感知是「点了订阅没反应、页面就关了」（删除家庭后
        // 重建的家庭流入口已改为不拉订阅页，这里是其余入口的兜底）。直接按购买成功收口，
        // 路由按来源续接（建家页解锁 / 加入续接 / 原地解锁）。
        if pay.isSubscribed {
            onOutcome(.purchased)
            return
        }
        let productID = selectedPlan.productID(in: config)
        phase = .connecting
        do {
            let granted = try await pay.purchase(productID)
            phase = .idle
            if granted {
                // 购买成功不在订阅页内提示：路由在订阅页关闭后给通用提示
                //「订阅成功，已解锁全部守护区块」（Task 26）；各入口专属文案经
                // PostPaywallAction.toast（Task 23）。
                onOutcome(.purchased)
            }
            // granted == false：Ask to Buy 等待审批——留在订阅页，updates 到账后由权益翻转
        } catch is CancellationError {
            phase = .idle
        } catch {
            phase = .idle
            if error.isUserPurchaseCancel {
                showToast(PaywallPlanPresenter.purchaseCancelledToast)
            } else {
                Log.warn("[Paywall] 购买失败: \(error)")
                dialog = .purchaseFailure
            }
        }
    }

    /// 失败弹层「返回套餐页」（原型 executeFailure secondary）
    func failureDialogDismissed() {
        dialog = nil
    }

    /// 失败弹层「重新尝试」（原型 executeFailure primary → 重新走一次订阅）
    func failureDialogRetryTapped() async {
        dialog = nil
        await subscribeTapped()
    }

    /// 点恢复购买（pay.html `#restore`：校验中… → 成功弹层 / 无记录弹层 / 失败轻提示）
    func restoreTapped() async {
        guard !restoreInFlight else { return }
        restoreInFlight = true
        defer { restoreInFlight = false }
        do {
            let restored = try await pay.restore()
            if restored {
                let planName = pay.currentProductID
                    .flatMap { pay.product(id: $0)?.displayName }
                    ?? PaywallPlan.yearly.name
                dialog = .restoreSuccess(planName: planName)
            } else {
                dialog = .restoreEmpty
            }
        } catch {
            Log.warn("[Paywall] 恢复失败: \(error)")
            showToast(PaywallPlanPresenter.restoreFailureToast)
        }
    }

    /// 恢复成功弹层「立即返回使用」
    func restoreSuccessConfirmed() {
        dialog = nil
        onOutcome(.purchased)
    }

    /// 恢复无记录弹层「知道了」
    func restoreEmptyConfirmed() {
        dialog = nil
    }

    /// 轻提示（原型 `showToast`：2 秒后自动消失）
    private func showToast(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, !Task.isCancelled else { return }
            if self.toast == text { self.toast = nil }
        }
    }
}
