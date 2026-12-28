import Capabilities
import Combine
import CoreKit
import GuardianCore
import StoreKit   // AppStore.showManageSubscriptions（iOS 15+）
import SwiftUI
import UIKit   // UIApplication.shared / UIWindowScene（GuardianKit 允许 UIKit，禁的是厂商 SDK）

/// 订阅管理弹层（已订阅态）：当前套餐（PayService.currentProductID 推导）+
/// 「管理订阅」按钮 → 系统 `AppStore.showManageSubscriptions`（iOS 15+）。
/// 周会员/年会员均为自动续订，统一提供「管理订阅」入口；历史终身买断（已下架）用户无续订项，
/// 改为展示「一次购买，无需续订」说明。
/// 原型已订阅文案是审核占位话术（R-wrap-4），不实现；真实行为即本弹层
///（自拟标签，见自拟清单）。
public struct SubscriptionManageSheet: View {
    // Swift 5 语言模式下 `@ObservedObject` 不接受存在类型 `any PayService`（计划原稿
    // 编译不过）——改 let 持有，objectWillChange 经 onReceive 转发成重渲染 tick
    //（UnjoinedFlowModel 的 objectWillChange 转发同款语义）
    private let pay: any PayService
    private let weeklyProductID: String
    private let yearlyProductID: String
    /// 历史终身买断商品 id（空串 = 不识别）
    private let legacyLifetimeProductID: String
    private let onClose: () -> Void
    private let onOpenFailed: () -> Void
    @State private var opening = false
    @State private var payChangeTick = 0

    public init(pay: any PayService, weeklyProductID: String, yearlyProductID: String,
                legacyLifetimeProductID: String = "",
                onClose: @escaping () -> Void, onOpenFailed: @escaping () -> Void) {
        self.pay = pay
        self.weeklyProductID = weeklyProductID
        self.yearlyProductID = yearlyProductID
        self.legacyLifetimeProductID = legacyLifetimeProductID
        self.onClose = onClose
        self.onOpenFailed = onOpenFailed
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Spacer()
                Text(VipCardCopy.secondaryButton)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(GuardianTheme.textPrimary)
                Spacer()
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(GuardianTheme.textSecondary)
                        .frame(width: 30, height: 30)
                }
                .accessibilityIdentifier("manage.close")
            }
            .padding(.horizontal, 17)
            .padding(.top, 18)
            HStack {
                Text("当前套餐")
                    .font(.system(size: 14))
                    .foregroundColor(GuardianTheme.textSecondary)
                Spacer()
                Text(planName)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
            }
            .padding(.horizontal, 17)
            if isLegacyLifetime {
                Text("终身会员一次购买，无需管理续订")
                    .font(.system(size: 14))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 17)
                    .padding(.bottom, 24)
                    .accessibilityIdentifier("manage.legacyLifetimeNote")
            } else {
                Button {
                    openManageSubscriptions()
                } label: {
                    Text(opening ? "正在打开…" : "管理订阅")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(Capsule().fill(GuardianTheme.primary))
                }
                .disabled(opening)
                .padding(.horizontal, 17)
                .padding(.bottom, 24)
            }
        }
        .background(GuardianTheme.card)
        // 高度贴合内容：标题 + 一行套餐 + 按钮只有 ~200pt，medium 半屏下上下各空 ~130pt
        .sheetFitContentHeight(estimatedHeight: 210)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("manage.root")
        .onReceive(payWillChange) { _ in payChangeTick += 1 }
    }

    /// 变更信号：`any PayService` 在 Swift 5 语言模式不能直接作 @ObservedObject /
    /// 访问受约束扩展成员——按 UnjoinedFlowModel 的 EntitlementStore 同款，向具体类
    /// 下探取 objectWillChange；其余实现（Null/Fake）不发布变更，用永不完成的空信号
    private var payWillChange: AnyPublisher<Void, Never> {
        if let store = pay as? StoreKitPayService {
            return store.objectWillChange.eraseToAnyPublisher()
        }
        return Empty<Void, Never>(completeImmediately: false).eraseToAnyPublisher()
    }

    private var derivedPlanName: String {
        SubscriptionPlanName.name(currentProductID: pay.currentProductID,
                                  weeklyProductID: weeklyProductID,
                                  yearlyProductID: yearlyProductID)
    }

    /// 历史终身买断（非消耗型）没有可管理的自动续订项
    private var isLegacyLifetime: Bool {
        !legacyLifetimeProductID.isEmpty && pay.currentProductID == legacyLifetimeProductID
    }

    private var planName: String {
        if isLegacyLifetime { return "终身会员" }
        let product = pay.currentProductID.flatMap { pay.product(id: $0) }
        // StoreKit 本地化名优先（与商店一致）；未加载时回退周/年推导；历史终身买断强制用推导名（商品已下架拉不到）
        if let displayName = product?.displayName, !displayName.isEmpty,
           derivedPlanName != SubscriptionPlanName.fallback {
            return displayName
        }
        return derivedPlanName
    }

    private func openManageSubscriptions() {
        // showManageSubscriptions 需要前台 UIWindowScene（修复轮 M-2）：优先前台活跃场景，
        // 取不到（非常态时序）再回退第一个；行为其余不变
        let scene = UIApplication.shared.connectedScenes
            .first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene
            ?? UIApplication.shared.connectedScenes.first as? UIWindowScene
        guard let scene else {
            return
        }
        opening = true
        Task {
            defer { opening = false }
            do {
                try await AppStore.showManageSubscriptions(in: scene)
            } catch {
                // 打不开（未登录 Store 账号等）：失败回调（RootView 分支里转 toast，自拟
                // 「未能打开订阅管理，请稍后重试」）+ 关弹层；保持视图无路由依赖
                Log.warn("[Pay] showManageSubscriptions 失败: \(error)")
                onOpenFailed()
                onClose()
            }
        }
    }
}
