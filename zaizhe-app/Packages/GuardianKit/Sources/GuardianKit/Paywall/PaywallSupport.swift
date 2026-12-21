import CoreKit
import GuardianCore
import SwiftUI

// MARK: - 订阅页支撑组件（pay.html 结构逐项；文案取 PaywallPlanPresenter）

/// 协议入口种类（AppRouter.presentedSheet 的 case 载荷；页面在收尾阶段实现）
public enum LegalKind: Equatable {
    case privacy
    case terms

    /// （计划原文 internal，壳层协议占位页跨模块取标题——改 public）
    public var title: String {
        switch self {
        case .privacy: return PaywallPlanPresenter.privacyTitle
        case .terms: return PaywallPlanPresenter.termsTitle
        }
    }
}

/// 订阅页头图（pay.html `map-head`：头图 + 脉冲光晕 + 状态胶囊；底部 36.3% 高度由 PaywallView 给定）
/// R-48-10：渐隐遮罩只作用于插画层（pay.html 的 mask 挂在 map-art/map-scene 上）——
/// 此前把胶囊一起罩进遮罩导致「已到家 / 今日平安」贴底且近乎不可见；胶囊改为按原型
/// `.map-tag` 定位（is-home 右缘 37%、top 52%；is-well 左缘 62%、top 35%），不透明清晰。
/// 头像素材 pay-01.jpg 本身已含大头针头像，原型 `map-portrait`（pay-02.svg）是与大头针
/// 窗口对位的叠加层；App 曾以 scaledToFit(132) 右下摆放，把叠加层里的小头像错位渲染到
/// 插画右缘（对照 B 级「多余头像」）——整个叠加层移除，头像只保留插画自带的一处。
struct PaywallHeader: View {
    /// is-home 胶囊按右缘定位，需先量出自身宽度（is-well 按左缘定位无需测量）
    @State private var homeTagWidth: CGFloat = 84

    var body: some View {
        ZStack(alignment: .topLeading) {
            art
            PaywallPulseHalo()
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    statusChip(icon: "house", text: "已到家")
                        .background(
                            GeometryReader { tag in
                                Color.clear.preference(key: PaywallHomeTagWidthKey.self,
                                                       value: tag.size.width)
                            }
                        )
                        .offset(x: geo.size.width * 0.37 - homeTagWidth,
                                y: geo.size.height * 0.52)
                    statusChip(icon: "checkmark.circle", text: "今日平安")
                        .offset(x: geo.size.width * 0.62,
                                y: geo.size.height * 0.35)
                }
            }
        }
        .clipped()
        .onPreferenceChange(PaywallHomeTagWidthKey.self) { homeTagWidth = $0 }
    }

    /// 插画层（pay.html `map-art`；渐隐遮罩按原型只挂在这一层）
    private var art: some View {
        Image("PaywallHeader")
            .resizable()
            .scaledToFill()
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black.opacity(1), location: 0.62),
                        .init(color: .black.opacity(0.95), location: 0.67),
                        .init(color: .black.opacity(0.8), location: 0.72),
                        .init(color: .black.opacity(0.49), location: 0.8),
                        .init(color: .black.opacity(0.17), location: 0.88),
                        .init(color: .black.opacity(0), location: 0.98),
                    ],
                    startPoint: .top, endPoint: .bottom)
            )
    }

    /// 状态胶囊（pay.html `.map-tag`：白底 88%、白描边 82%、圆角 9px、紫灰字）
    private func statusChip(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
            Text(text)
        }
        .font(.system(size: 12))
        .foregroundColor(Color(hex: "594770"))   // 原型色，无对应令牌
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(GuardianTheme.card.opacity(0.88))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(GuardianTheme.card.opacity(0.82), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 9))
    }
}

/// is-home 胶囊宽度测量（右缘按 37% 宽度定位需要）
private struct PaywallHomeTagWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// 头像定位针外圈光晕（pay.html `.map-pulse-svg`：r=118 双环雷达脉冲，中心 (658, 310.5)@1320×880）。
/// 几何与头图同 cover 口径（scaledToFill 等价），动画参数照搬原型 CSS
/// （3.2s cubic-bezier(.22,.61,.36,1)；第二环 1.6s 相位差）。Task 48 收尾修复
/// （WP-C 审查 Minor①②）：第二环改「延时触发同一无 delay 动画」——挂在
/// repeatForever 里的 delay 会被计入每次重复（第二环周期变 4.8s、两环相位随时间
/// 漂移），原型 CSS 的 animation-delay 只延迟首个循环；reduceMotion 静止在原型
/// 0% 关键帧（scale .86 / opacity .85）并隐藏第二环（原实现静止在 1/1 且双环叠画）。
struct PaywallPulseHalo: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false
    /// 第二环相位（延时 1.6s 置位，与第一环共用同一无 delay 动画）
    @State private var secondPulsing = false

    var body: some View {
        GeometryReader { geo in
            let scale = max(geo.size.width / 1320, geo.size.height / 880)
            let diameter = 236 * scale
            let center = CGPoint(
                x: 658 * scale - (1320 * scale - geo.size.width) / 2,
                y: 310.5 * scale - (880 * scale - geo.size.height) / 2)
            ZStack {
                ring(diameter: diameter, strokeWidth: max(1, 5.5 * scale), pulsing: pulsing)
                if !reduceMotion {
                    ring(diameter: diameter, strokeWidth: max(1, 5.5 * scale), pulsing: secondPulsing)
                        // 1.6s 后才置位起动画 = 恒定 1.6s 相位差（.task 随视图消失取消）
                        .task {
                            try? await Task.sleep(nanoseconds: 1_600_000_000)
                            guard !Task.isCancelled else { return }
                            secondPulsing = true
                        }
                }
            }
            .position(center)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            pulsing = true
        }
    }

    private func ring(diameter: CGFloat, strokeWidth: CGFloat, pulsing: Bool) -> some View {
        Circle()
            .fill(GuardianTheme.primary.opacity(0.12))
            .overlay(Circle().stroke(GuardianTheme.primary.opacity(0.66), lineWidth: strokeWidth))
            .frame(width: diameter, height: diameter)
            .scaleEffect(reduceMotion ? 0.86 : (pulsing ? 1.78 : 0.86))
            .opacity(reduceMotion ? 0.85 : (pulsing ? 0 : 0.85))
            .animation(.timingCurve(0.22, 0.61, 0.36, 1, duration: 3.2)
                .repeatForever(autoreverses: false), value: pulsing)
    }
}

/// 权益图标（pay.html sprite：bell 与 SF Symbol 同形沿用；pin/route/siren 按原型
/// 24×24 线稿 1:1 移植成矢量素材 IconPayPinDrop / IconRouteOutline / IconSirenOutline
/// ——R-48-10 路线节点 / 警灯；r3 R3-1「实时位置共享」第 1 行换水滴定位针 `#pin`
/// （pay.html:221，水滴线稿内含圆点）——原 SF `mappin` 是圆头棒棒糖形，字形不符）
enum PaywallBenefitIcon {
    case pin
    case bell
    case route
    case siren

    var image: Image {
        switch self {
        case .pin: return Image("IconPayPinDrop")
        case .bell: return Image(systemName: "bell")
        case .route: return Image("IconRouteOutline")
        case .siren: return Image("IconSirenOutline")
        }
    }
}

/// 权益行（pay.html `.benefit`：圆角方块图标 + 名称 · 说明）
struct PaywallBenefitRow: View {
    let icon: PaywallBenefitIcon
    let name: String
    let detail: String

    var body: some View {
        HStack(spacing: 10) {
            icon.image
                .resizable()
                .scaledToFit()
                .frame(width: 17, height: 17)
                .foregroundColor(GuardianTheme.primary)
                .frame(width: 29, height: 29)
                .background(GuardianTheme.lightPurple)
                .clipShape(RoundedRectangle(cornerRadius: 9))
            Text(name)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
            Text(" · ")
                .font(.system(size: 12))
                .foregroundColor(Color(hex: "9689A8"))   // 原型色，无对应令牌
            Text(detail)
                .font(.system(size: 13))
                .foregroundColor(GuardianTheme.textSecondary)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
    }
}

/// 套餐卡（pay.html `.offer`：圆点选择器 + 套餐名 + 大价格 + 备注 + 推荐角标）
struct PaywallPlanCard: View {
    let display: PaywallPlanDisplay
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Circle()
                        .strokeBorder(Color(hex: "C2B8D3"), lineWidth: 1)   // 原型色，无对应令牌
                        .background(Circle().fill(selected ? GuardianTheme.primary : GuardianTheme.card))
                        .frame(width: 14, height: 14)
                        .overlay(
                            Rectangle()
                                .trim(from: 0, to: 0.5)
                                .stroke(Color.white, style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                                .frame(width: 7, height: 4)
                                .rotationEffect(.degrees(-45))
                                .offset(y: -1)
                                .opacity(selected ? 1 : 0)
                        )
                    Text(display.name)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(GuardianTheme.textPrimary)
                }
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(display.currency)
                        .font(.system(size: 19, weight: .medium))
                    Text(display.priceText)
                        .font(.system(size: 30, weight: .medium))
                        .monospacedDigit()
                    Text(display.periodText)
                        .font(.system(size: 13))
                        .foregroundColor(GuardianTheme.textSecondary)
                }
                Text(display.noteText)
                    .font(.system(size: 12))
                    .foregroundColor(GuardianTheme.textSecondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GuardianTheme.card)
            .overlay(
                RoundedRectangle(cornerRadius: GuardianTheme.cardCorner)
                    .stroke(selected ? GuardianTheme.primary : GuardianTheme.separator, lineWidth: 1)
            )
            .overlay(
                // 选中态内描边（pay.html `input:checked + .offer-body` 的 inset shadow）
                RoundedRectangle(cornerRadius: GuardianTheme.cardCorner)
                    .stroke(selected ? GuardianTheme.primary : .clear, lineWidth: 1)
                    .padding(1)
            )
            .clipShape(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner))
            .overlay(alignment: .topTrailing) {
                if display.isRecommended {
                    Text("推荐")
                        .font(.system(size: 11))
                        .foregroundColor(.white)
                        .padding(.horizontal, 9)
                        .padding(.top, 2)
                        .padding(.bottom, 3)
                        .background(GuardianTheme.primary)
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 0, bottomTrailingRadius: 10))
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(display.plan == .week ? "paywall.weekCard" : "paywall.yearCard")
    }
}

/// 轻提示（pay.html `.v43-pay-toast`：底部悬浮深色胶囊）
struct PaywallToast: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12.5))
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(GuardianTheme.textPrimary.opacity(0.92))
            .clipShape(Capsule())
    }
}

/// 居中弹层（pay.html `.modal`：标题 + 正文 + 按钮排；正文保留 `\n` 分行）
struct PaywallDialog: View {
    let title: String
    let bodyText: String
    let actions: [(title: String, primary: Bool, action: () -> Void)]

    var body: some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.system(size: 19, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
                .multilineTextAlignment(.center)
            Text(bodyText)
                .font(.system(size: 15))
                .foregroundColor(GuardianTheme.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
            HStack(spacing: 10) {
                ForEach(actions.indices, id: \.self) { index in
                    let item = actions[index]
                    Button(action: item.action) {
                        Text(item.title)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(item.primary ? .white : GuardianTheme.textPurple)
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .background(item.primary ? GuardianTheme.primary : GuardianTheme.lightPurple)
                            .overlay(Capsule().stroke(Color(hex: "B9AADA"),   // 原型色，无对应令牌
                                                      lineWidth: item.primary ? 0 : 1))
                            .clipShape(Capsule())
                    }
                    .accessibilityIdentifier("paywall.dialog.\(item.title)")
                }
            }
            .padding(.top, 10)
        }
        .padding(22)
        .background(GuardianTheme.card)
        .overlay(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner)
            .stroke(GuardianTheme.separator, lineWidth: 1))
        .padding(.horizontal, 24)
    }
}

/// 协议行抖动（pay.html `v43PayShake`：0.28s 左右 4pt）
struct PaywallShake: GeometryEffect {
    var travel: CGFloat = 4
    var shakesPerUnit: CGFloat = 2
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        let offset = travel * sin(animatableData * .pi * shakesPerUnit * 2)
        return ProjectionTransform(CGAffineTransform(translationX: offset, y: 0))
    }
}

extension LegalKind: Identifiable {
    public var id: String { self == .privacy ? "privacy" : "terms" }
}
