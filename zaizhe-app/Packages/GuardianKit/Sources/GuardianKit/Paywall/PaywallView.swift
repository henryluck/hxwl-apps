import Capabilities
import CoreKit
import GuardianCore
import SwiftUI

// MARK: - 订阅页（pay.html 全文复刻；文案取 PaywallPlanPresenter；支付确认模拟弹层不做；
// 购买成功不在页内提示——路由在订阅页关闭后给通用提示，Task 26）

public struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel: PaywallViewModel
    /// App 内协议页（收尾 Task 43 / R-wrap-11：协议链接立即在订阅页上方呈现——
    /// 路由级 sheet binding 受 paywallOnScreen 门控，走 router.present 会在订阅页
    /// 关闭后才出现；嵌套呈现与登录弹层同款，处在全屏层之内、paywallOnScreen 已覆盖门控）
    @State private var legalPage: LegalKind?

    public init(pay: any PayService,
                config: PaywallPlanConfig,
                onOutcome: @escaping (PaywallOutcome) -> Void) {
        _viewModel = StateObject(wrappedValue: PaywallViewModel(
            pay: pay, config: config, onOutcome: onOutcome))
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack {
                GuardianTheme.background.ignoresSafeArea()
                VStack(spacing: 0) {
                    // pay.html `map-head`：flex 0 0 36.3%。
                    // 宽高都显式约束 + .clipped()（B4 根因修复）：头图是 `scaledToFill`
                    // 插画，异形屏上头部容器更高（18 Pro ≈359pt），fill 按高度放大后
                    // 报告宽度（1320×359/880 ≈ 538pt）超过屏宽；`.frame(height:)` 不约束
                    // 宽度、子视图宽度原样穿透 → 整页 VStack 被撑宽，权益卡/价格卡右缘
                    // 贴屏、「推荐」徽标与「恢复购买」被裁，SE（363pt < 375pt）侥幸不触发。
                    // 显式 width + clipped 后 = 居中 cover 裁切，两种屏边距对称。
                    PaywallHeader()
                        .frame(width: proxy.size.width, height: proxy.size.height * 0.363)
                        .clipped()
                        .overlay(alignment: .top) { toolbar }
                    ScrollView(showsIndicators: false) {
                        // 测试反馈 12.28：按钮上方空白过大。此前 CTA 固定在底部，内容比可视区短时
                        // 剩余空间全堆在按钮上方。现在 CTA 进内容流，多余高度用 Spacer(minLength:)
                        // 均摊到「头图↔标题 / 标题↔权益卡 / 权益卡↔套餐卡 / 套餐卡↔CTA / CTA↔协议行」
                        // 五段，各段最小值按视觉权重递进，整体均匀。
                        VStack(spacing: 0) {
                            Spacer(minLength: 10)
                            Text(PaywallPlanPresenter.title)
                                .font(.system(size: 24, weight: .medium))
                                .foregroundColor(GuardianTheme.textPrimary)
                                .accessibilityIdentifier("paywall.title")
                            Spacer(minLength: 14)
                            benefitsCard
                            Spacer(minLength: 14)
                            packageCards
                            Spacer(minLength: 16)
                            ctaButton
                        }
                        .padding(.horizontal, GuardianTheme.hMargin)
                        // 让 Spacer 能撑开：内容高度至少铺满滚动区可视高度
                        .frame(minHeight: proxy.size.height * (1 - 0.363)
                               - safeAreaBottom(proxy) - agreementRowHeight, alignment: .top)
                    }
                    // 协议行固定底部
                    agreementRow
                        .padding(.top, 8)
                        .padding(.bottom, 10)
                        .padding(.horizontal, GuardianTheme.hMargin)
                }
                if let toast = viewModel.toast {
                    PaywallToast(text: toast)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 84)
                        .transition(.opacity)
                }
                if let dialog = viewModel.dialog {
                    GuardianTheme.textPrimary.opacity(0.24).ignoresSafeArea()
                    dialogView(dialog)
                }
            }
        }
        .preferredColorScheme(.light)
        .animation(.easeInOut(duration: 0.2), value: viewModel.toast)
        .modifier(PaywallShakeTrigger(trigger: viewModel.termsShakeTrigger))
        .task {
            // spec §5.5 第 7 条：进入订阅页时补单 + 商品自愈补拉
            await viewModel.pay.handleUnfinishedTransactions()
            await viewModel.pay.loadProducts()
        }
        .sheet(item: Binding(
            get: { legalPage },
            set: { legalPage = $0 })) { kind in
            LegalPageSheet(kind: kind, onClose: { legalPage = nil })
        }
    }

    // MARK: 顶部工具条（pay.html `.toolbar`：左关闭、右恢复购买）

    private var toolbar: some View {
        HStack {
            Button {
                viewModel.closeTapped()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .frame(width: 35, height: 35)
            }
            .accessibilityIdentifier("paywall.close")
            Spacer()
            Button {
                Task { await viewModel.restoreTapped() }
            } label: {
                Text(viewModel.restoreButtonTitle)
                    .font(.system(size: 14))
                    .foregroundColor(viewModel.restoreInFlight
                                     ? Color(hex: "9689A8")   // 原型色，无对应令牌
                                     : GuardianTheme.textSecondary)
            }
            .disabled(viewModel.restoreInFlight)
            .accessibilityIdentifier("paywall.restore")
        }
        .padding(.horizontal, GuardianTheme.hMargin)
    }

    // MARK: 权益卡（pay.html `.benefits card`：4 条）

    private var benefitsCard: some View {
        VStack(spacing: 0) {
            PaywallBenefitRow(icon: .pin, name: "实时位置共享", detail: "随时查看父母当前位置")
            benefitDivider
            PaywallBenefitRow(icon: .bell, name: "到家离开提醒", detail: "常用地点自动推送通知")
            benefitDivider
            PaywallBenefitRow(icon: .route, name: "今日轨迹回顾", detail: "查看当天的出行记录")
            benefitDivider
            PaywallBenefitRow(icon: .siren, name: "家人求助响应", detail: "向家人发出求助并查看位置")
        }
        .padding(.vertical, 2)
        .background(GuardianTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner))
        .overlay(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner)
            .stroke(GuardianTheme.separator, lineWidth: 1))
    }

    /// 权益行分隔线：从文字起、不穿过图标（缩进随行内边距走）
    private var benefitDivider: some View {
        Divider()
            .background(Color(hex: "F2EFF7"))   // 原型色，无对应令牌
            .padding(.leading, PaywallBenefitRow.dividerLeading)
    }

    // MARK: 套餐卡（两列 grid：周会员 / 年会员，均为自动续期订阅）+ 卡片下方续订说明

    private var packageCards: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                PaywallPlanCard(
                    display: viewModel.planDisplay(.week),
                    selected: viewModel.selectedPlan == .week,
                    action: { viewModel.selectPlan(.week) })
                PaywallPlanCard(
                    display: viewModel.planDisplay(.yearly),
                    selected: viewModel.selectedPlan == .yearly,
                    action: { viewModel.selectPlan(.yearly) })
            }
            // 原型 6a89754f：卡片下方居中一行续订说明，随选中套餐变化
            Text(viewModel.planDisplay(viewModel.selectedPlan).renewalNote)
                .font(.system(size: 12.5))
                .foregroundColor(GuardianTheme.textSecondary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("paywall.renewalNote")
        }
    }

    // MARK: 转化区（pay.html `.conversion`：CTA + 协议行；CTA 在内容流里，协议行固定底部）

    /// 协议行高度估算（12pt 字 + 按钮 14pt 图标，行高约 24；供 ScrollView minHeight 扣减用）
    private var agreementRowHeight: CGFloat { 24 + 8 + 10 }

    private func safeAreaBottom(_ proxy: GeometryProxy) -> CGFloat {
        proxy.safeAreaInsets.bottom
    }

    private var ctaButton: some View {
        Button {
            Task { await viewModel.subscribeTapped() }
        } label: {
            Text(ctaTitle)
                .font(.system(size: 17, weight: .medium))
                .foregroundColor(viewModel.phase == .connecting
                                 ? Color(hex: "6D657D")   // 原型色，无对应令牌
                                 : .white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(viewModel.phase == .connecting
                            ? Color(hex: "E3DDEE")   // 原型色，无对应令牌
                            : GuardianTheme.primary)
                .clipShape(Capsule())
        }
        .disabled(viewModel.phase == .connecting)
        .accessibilityIdentifier("paywall.cta")
    }

    private var agreementRow: some View {
        HStack(spacing: 0) {
                Button {
                    viewModel.agreed.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: viewModel.agreed ? "checkmark.square.fill" : "square")
                            .font(.system(size: 14))
                            .foregroundColor(viewModel.agreed
                                             ? GuardianTheme.primary
                                             : GuardianTheme.textSecondary)
                        Text(PaywallPlanPresenter.agreedPrefix)
                            .font(.system(size: 12))
                            .foregroundColor(GuardianTheme.textSecondary)
                    }
                }
                .accessibilityIdentifier("paywall.agree")
            legalButton(PaywallPlanPresenter.privacyTitle, kind: .privacy)
            Text("·").font(.system(size: 12)).foregroundColor(GuardianTheme.textSecondary)
            legalButton(PaywallPlanPresenter.termsTitle, kind: .terms)
        }
        .frame(maxWidth: .infinity)
    }

    private func legalButton(_ title: String, kind: LegalKind) -> some View {
        Button {
            legalPage = kind
        } label: {
            // 原型 `.terms button` 无下划线（对照 C 级：移除 App 自加的 underline）
            Text("《\(title)》")
                .font(.system(size: 12))
                .foregroundColor(GuardianTheme.textPurple)
        }
    }

    /// CTA 文案随选中套餐变化（pay.html `updateCtaCopy`）
    private var ctaTitle: String {
        if viewModel.phase == .connecting {
            return PaywallPlanPresenter.purchaseInProgressTitle
        }
        return viewModel.planDisplay(viewModel.selectedPlan).ctaText
    }

    // MARK: 弹层（支付失败 / 恢复成功 / 恢复无记录）

    @ViewBuilder
    private func dialogView(_ dialog: PaywallViewModel.Dialog) -> some View {
        switch dialog {
        case .purchaseFailure:
            PaywallDialog(
                title: PaywallPlanPresenter.purchaseFailureTitle,
                bodyText: PaywallPlanPresenter.purchaseFailureBody,
                actions: [
                    (PaywallPlanPresenter.purchaseFailureDismissTitle, false,
                     { viewModel.failureDialogDismissed() }),
                    (PaywallPlanPresenter.purchaseFailureRetryTitle, true,
                     { Task { await viewModel.failureDialogRetryTapped() } }),
                ])
        case .restoreSuccess(let planName):
            PaywallDialog(
                title: PaywallPlanPresenter.restoreSuccessTitle,
                bodyText: PaywallPlanPresenter.restoreSuccessBody(planName: planName),
                actions: [
                    (PaywallPlanPresenter.restoreSuccessButtonTitle, true,
                     { viewModel.restoreSuccessConfirmed(); dismiss() }),
                ])
        case .restoreEmpty:
            PaywallDialog(
                title: PaywallPlanPresenter.restoreEmptyTitle,
                bodyText: PaywallPlanPresenter.restoreEmptyBody,
                actions: [
                    (PaywallPlanPresenter.restoreEmptyButtonTitle, false,
                     { viewModel.restoreEmptyConfirmed() }),
                ])
        }
    }
}

/// 协议行抖动触发器（`termsShakeTrigger` 变化时播放 0.28s 抖动，pay.html `v43PayShake`）
struct PaywallShakeTrigger: ViewModifier {
    let trigger: Int
    @State private var shake: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .modifier(PaywallShake(travel: 4, shakesPerUnit: 2, animatableData: shake))
            .onChange(of: trigger) { _ in
                guard trigger > 0 else { return }
                withAnimation(.easeOut(duration: 0.28)) {
                    shake += 1
                }
            }
    }
}
