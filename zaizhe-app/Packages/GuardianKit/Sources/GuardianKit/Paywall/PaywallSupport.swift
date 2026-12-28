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

/// 订阅页头图（V4.11 马甲工厂动效版：`Resources/Motion/paywall.mp4` 循环播放，1320×1044，
/// 9.6 秒，H.264 / 30fps / 无音轨）。
///
/// 动效口径（motion.json / index.html）：
///   · 社区背景缓慢推近再还原，银发妈妈定位标周围交替扩散两层波纹；
///   · 默认视频自带「已到家」「今日平安」两个浮动标签与定位针头像——应用层不再另绘
///     标签与脉冲光晕（否则与视频重叠）；若工厂另绘标签或文字，改用
///     variants/paywall-clean.mp4（无标签循环）；
///   · 视频不含可操作控件：关闭 / 恢复购买工具条仍由 PaywallView 叠加绘制；
///   · 减少动效 / 播放失败 / 仅静态图环境回退静态备用图 PaywallHeader（paywall.png，
///     含标签与定位针，无文字与操作）。
/// 注意：V4.11 素材底部已自带渐隐到页面底色 #F2EEF9（视频与静态图同款），不要再套
/// SwiftUI `.mask`——mask 的离屏合成不渲染 AVPlayerLayer，会把视频层吃掉只剩底图。
struct PaywallHeader: View {
    var body: some View {
        MotionBackdrop(asset: MotionAssets.paywall, contentMode: .fill)
            .clipped()
            .accessibilityHidden(true)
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
        .padding(.horizontal, PaywallBenefitRow.hPadding)
        .frame(minHeight: 44)
    }

    /// 行左右内边距（测试反馈 12.28：此前无内边距，图标直接压到卡片左边框上）
    static let hPadding: CGFloat = 14
    /// 行内分隔线缩进 = 左内边距 + 图标块宽 29 + 间距 10（分隔线从文字起、不穿过图标）
    static var dividerLeading: CGFloat { hPadding + 29 + 10 }
}

/// 套餐卡（圆点选择器 + 套餐名 + 大价格 + 备注 + 推荐角标）
struct PaywallPlanCard: View {
    let display: PaywallPlanDisplay
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    // 测试反馈（12.22 表 row=5）：选中对勾样式不对——此前用 Rectangle().trim
                    // 手绘对勾（细长、起止点不稳），改用 SF Symbol checkmark 与身份卡角标、
                    // 会员状态胶囊同一套选中语言（紫圆白勾）。
                    Circle()
                        .strokeBorder(Color(hex: "C2B8D3"), lineWidth: 1)   // 原型色，无对应令牌
                        .background(Circle().fill(selected ? GuardianTheme.primary : GuardianTheme.card))
                        .frame(width: 16, height: 16)
                        .overlay(
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(.white)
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
                Text(display.subtitleText)
                    .font(.system(size: 12))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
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
                if let badge = display.badgeText {
                    Text(badge)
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
        .accessibilityIdentifier(display.plan == .week ? "paywall.weekCard" : "paywall.yearlyCard")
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
