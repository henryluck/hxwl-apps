import Capabilities
import CoreKit
import CoreLocation
import Foundation
import SwiftUI

/// 统一返回栏（子流程顶部）
struct NavTopBar<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    let onBack: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(NavTheme.ink)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回")

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(NavTheme.ink)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(NavTheme.inkMute)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 8)
        .frame(height: 52)
        .background(NavTheme.panel)
        .overlay(alignment: .bottom) {
            Rectangle().fill(NavTheme.line).frame(height: 0.5)
        }
    }
}

extension NavTopBar where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, onBack: @escaping () -> Void) {
        self.init(title: title, subtitle: subtitle, onBack: onBack) { EmptyView() }
    }
}

/// 地点行：名称 / 类别·地址 / 直线距离（NAV-09）
struct PlaceRow: View {
    let place: Place
    var distance: Double?
    var showsChevron = false
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(place.name)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(NavTheme.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    HStack(spacing: 6) {
                        if !place.category.isEmpty {
                            Text(place.category)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(NavTheme.accentDeep)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(NavTheme.accentSoft, in: Capsule())
                        }
                        Text(place.subtitle.isEmpty ? "地址待补充" : place.subtitle)
                            .font(.system(size: 15))
                            .foregroundStyle(NavTheme.inkMute)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    if distance != nil || showsChevron {
                        HStack(spacing: 8) {
                            if let distance {
                                Text("直线 \(NavFormat.distance(distance))")
                                    .font(.system(size: 14))
                                    .foregroundStyle(NavTheme.inkMute)
                            }
                            if showsChevron {
                                Text("去这里")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(NavTheme.accent)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(NavTheme.inkMute.opacity(0.6))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 100, alignment: .center)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(place.name)，\(place.subtitle)\(distance.map { "，直线距离\(NavFormat.distance($0))" } ?? "")")
    }
}

/// 失败/空态：一条主提示 + 可用动作（补充要求·失败分流表）
struct NavFailureView: View {
    let failure: NavFailure
    var onAction: (NavFailureAction) -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: iconName)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(NavTheme.inkMute)
            Text(failure.title)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(NavTheme.ink)
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                ForEach(failure.actions, id: \.self) { action in
                    Button {
                        onAction(action)
                    } label: {
                        Text(action.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(action == failure.actions.first ? .white : NavTheme.accentDeep)
                            .padding(.horizontal, 20)
                            .frame(height: 44)
                            .background(
                                action == failure.actions.first
                                    ? AnyShapeStyle(NavTheme.accent)
                                    : AnyShapeStyle(NavTheme.accentSoft),
                                in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .padding(.horizontal, 24)
    }

    private var iconName: String {
        switch failure {
        case .offline: return "wifi.slash"
        case .locationDenied, .locationServicesOff: return "location.slash"
        case .weakLocation, .locationUnavailable: return "location.magnifyingglass"
        case .noRoute, .outOfServiceArea: return "point.topleft.down.curvedto.point.bottomright.up"
        case .authRequired: return "lock.fill"
        default: return "exclamationmark.triangle"
        }
    }
}

/// 空结果（与失败严格区分，NAV-07）
struct NavEmptyView: View {
    let title: String
    var detail: String? = nil
    var actionTitle: String? = nil
    var onAction: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(NavTheme.inkMute)
            Text(title)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(NavTheme.ink)
            if let detail {
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(NavTheme.inkMute)
                    .multilineTextAlignment(.center)
            }
            if let actionTitle, let onAction {
                Button(actionTitle, action: onAction)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(NavTheme.accentDeep)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .padding(.horizontal, 24)
    }
}

/// 主按钮（44pt 触控目标，NAV-41）
struct NavPrimaryButton: View {
    let title: String
    var systemImage: String? = nil
    var enabled: Bool = true
    var loading: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if loading {
                    ProgressView().tint(.white)
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 15, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(enabled ? NavTheme.accent : NavTheme.inkMute.opacity(0.45),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled || loading)
    }
}

/// 加载行
struct NavLoadingRow: View {
    var text: String = "加载中…"
    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
            Text(text).font(.system(size: 13)).foregroundStyle(NavTheme.inkMute)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
    }
}

extension CLLocationCoordinate2D {
    var place: Place {
        Place(id: "coord", name: "地图选点", address: "",
              latitude: latitude, longitude: longitude, coordinateSystem: .gcj02)
    }
}

// MARK: - 会员自动提醒（R-047～054 继承规则）

/// 符合条件页面连续停留 10 秒 → 请求宿主弹订阅页；订阅页关闭后重新计时。
/// 暂停条件：非活动页、退后台、会员已解锁、弹层/弹窗覆盖。
/// 行中（导航沉浸）、搜索编辑、权限弹层等页面本就不挂此修饰器，天然不计时。
///
/// 次数规则未在需求中给出（07 P03 待客户产品确认），当前保守实现：
/// 每次进入页面最多自动提醒 1 次，避免关闭后 10 秒再弹、形成连环弹窗。
private struct AutoPaywallReminder: ViewModifier {
    let active: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var timer: Task<Void, Never>?
    @State private var fired = false

    /// DEBUG 自动化兜底：沙盒 shell 下 SIMCTL_CHILD_* env 注入不稳定，
    /// UserDefaults(debug.noAutoPaywall=1) 可同样抑制 10 秒自动订阅提醒
    private static var debugSuppressed: Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "debug.noAutoPaywall")
        #else
        return false
        #endif
    }

    func body(content: Content) -> some View {
        content
            .onAppear { fired = false; restart() }
            .onDisappear { cancel(); fired = false }
            .onChange(of: active) { _ in restart() }
            .onChange(of: scenePhase) { phase in
                phase == .active ? restart() : cancel()
            }
            .onReceive(NotificationCenter.default.publisher(for: .paywallDidDismiss)) { _ in
                // 关闭订阅页后重新计时（不是立刻再弹）
                restart()
            }
    }

    private func cancel() {
        timer?.cancel()
        timer = nil
    }

    private func restart() {
        cancel()
        guard active, !fired, scenePhase == .active, !Self.debugSuppressed else { return }
        timer = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled else { return }
            fired = true
            NotificationCenter.default.post(name: .presentPaywall, object: nil)
        }
    }
}

extension View {
    /// 未解锁页面自动提醒：连续停留 10 秒拉起订阅页（关闭后重新计时）
    func autoPaywallReminder(active: Bool) -> some View {
        modifier(AutoPaywallReminder(active: active))
    }
}

// MARK: - Bundle 素材图（NavKit 内部用）
/// 与 BaseComponents 的 AssetImage 同名同实现：NavKit 不依赖 BaseComponents，
/// 海拔页 hero 实景图等 Bundle 图片加载在此自含（internal，不跨包泄漏）。
struct AssetImage: View {
    let path: String
    var contentMode: ContentMode = .fill

    var body: some View {
        if let url = Bundle.main.resourceURL?.appendingPathComponent(path),
           let uiImage = UIImage(contentsOfFile: url.path) {
            Image(uiImage: uiImage)
                .resizable()
                .aspectRatio(contentMode: contentMode)
        } else {
            Color(.systemGray5)
        }
    }
}

// MARK: - 页头「我的 | 会员」胶囊（四页统一组件，对齐原型 gentle-account）
/// 原型样式：白底胶囊 + 细分隔线；「我的」深绿人形+文字；
/// 「会员」金色渐变皇冠（右上闪光点缀）+ 红橙文字 #B45418。
struct AccountMemberCapsule: View {
    let model: NavAppModel
    /// 深色背景页（天气）白底不透明度更高，保证白字可读；浅色页用略透明
    var onDarkBackground: Bool = false
    var height: CGFloat = 40

    var body: some View {
        HStack(spacing: 0) {
            Button {
                model.showProfile = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "person")
                        .font(.system(size: 14, weight: .medium))
                    Text("我的")
                        .font(.system(size: 15, weight: .medium))
                }
                .foregroundStyle(Color(hex: "1E5038"))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("我的")

            Rectangle()
                .fill(Color(hex: "C9E2D2"))
                .frame(width: 1, height: 17)
                .padding(.horizontal, 6)

            Button {
                // 【会员入口】未订阅 → 弹订阅页（解锁场景，终身默认选中）；
                // 已订阅 → 弹「会员权益已生效」卡（同一订阅页的 active 形态，宿主 isPro 短路呈现）。
                // source=memberEntry 让宿主区分于普通功能拦截（后者默认周方案）。
                // 【Bug 行22】加日志：验证点击是否到达按钮、通知是否发出（排查"无响应"断点）
                Log.warn("[MemberEntry] 会员按钮点击，发出 presentPaywall 通知")
                NotificationCenter.default.post(name: .presentPaywall,
                                                object: nil,
                                                userInfo: ["source": "memberEntry"])
            } label: {
                HStack(spacing: 5) {
                    // 金色渐变皇冠（原型为独立金 SVG：#F9B950 主体 + 高光 #FFE29C）
                    Image(systemName: "crown.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(
                            LinearGradient(colors: [Color(hex: "FFD97E"), Color(hex: "F0A93C")],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                        // 原型皇冠右上角有小闪光点缀（✦），SF Symbols 无对应图标，用小星叠加
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: "sparkle")
                                .font(.system(size: 7, weight: .bold))
                                .foregroundStyle(Color(hex: "FFD97E"))
                                .offset(x: 5, y: -4)
                        }
                    Text("会员")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color(hex: "B45418"))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("会员中心")
        }
        .padding(.horizontal, 10)
        .frame(height: height)
        .background(Color.white.opacity(onDarkBackground ? 0.93 : 0.94), in: Capsule())
        .overlay(Capsule().strokeBorder(Color(hex: "FFFFFF").opacity(0.6), lineWidth: 0.5))
        .shadow(color: Color(hex: "164C2C").opacity(onDarkBackground ? 0.07 : 0.10),
                radius: onDarkBackground ? 16 : 10, x: 0, y: 3)
    }
}

// MARK: - 统一「立即解锁」按钮（v0.36.2 需求：四入口统一）
/// 原型 member-unlock-cta 1:1：金色渐变胶囊 + 锁图标 + 「立即解锁」+ 右箭头。
/// 规格：渐变 #F9D67D→#EDB04D、文字 #563711 17pt/700、高 50、圆角 999（Capsule）、
/// 内边距水平 22、锁 19pt、箭头 18pt、投影 #BD8534 14/5。
/// 使用场景：指南针锁定页 / 海拔锁定页 / 天气解锁遮罩 / 周边服务未解锁（导航模块地点类型）。
/// 点击统一走 model.requireMembership()（未解锁 → 宿主弹订阅页）。
struct MemberUnlockButton: View {
    /// 点击动作（各页面统一传 requireMembership；独立参数便于预览/扩展）
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 15, weight: .semibold))
                Text("立即解锁")
                    .font(.system(size: 17, weight: .bold))
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .bold))
            }
            .foregroundStyle(Color(hex: "563711"))
            .frame(maxWidth: .infinity)
            .frame(minHeight: 50)
            .padding(.horizontal, 22)
            .background(
                LinearGradient(colors: [Color(hex: "F9D67D"), Color(hex: "EDB04D")],
                               startPoint: .leading, endPoint: .trailing),
                in: Capsule())
            .shadow(color: Color(hex: "BD8534").opacity(0.16), radius: 14, x: 0, y: 5)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("立即解锁会员功能")
    }
}
