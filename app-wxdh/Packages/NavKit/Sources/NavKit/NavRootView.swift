import Capabilities
import CoreKit
import SwiftUI

/// 导航 App 根视图：四 Tab + 全屏子流程（子流程不显示 Tab，NAV-01）
public struct NavRootView: View {
    @StateObject private var model: NavAppModel
    private let appName: String
    private let privacyURL: URL?
    private let termsURL: URL?
    private let supportEmail: String
    /// AR 导航 Tab 是否可用（百度集成配置在位）；由壳层经插件 config 传入
    private let arwalkEnabled: Bool

    public init(context: PluginContext, appName: String = "智能卫星定位") {
        _model = StateObject(wrappedValue: NavAppModel(pay: context.pay, theme: context.theme))
        self.appName = appName
        self.privacyURL = context.config["privacy_url"]?.stringValue.flatMap(URL.init(string:))
        self.termsURL = context.config["terms_url"]?.stringValue.flatMap(URL.init(string:))
        self.supportEmail = context.config["support_email"]?.stringValue ?? ""
        self.arwalkEnabled = context.config["baidu_enabled"]?.boolValue ?? false
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                tabContent
                if model.flow == .home {
                    NavTabBar(selection: $model.tab, showsARWalk: arwalkEnabled)
                }
            }
            .background(NavTheme.bg)

            flowLayer
        }
        .tint(NavTheme.accent)
        .sheet(isPresented: $model.showProfile) {
            ProfileScreen(model: model, appName: appName,
                          privacyURL: privacyURL, termsURL: termsURL,
                          supportEmail: supportEmail)
        }
        .onChange(of: model.engine.phase) { phase in
            if phase == .arrived { model.handleArrival() }
        }
        .task {
            #if DEBUG
            model.applyDebugLaunchScreenIfNeeded()
            #endif
        }
        .onReceive(NotificationCenter.default.publisher(for: .permissionFlowDidFinish)) { _ in
            // 宿主 ATT/通知弹窗已结束：只置「前置弹窗已走完」标记，**不在这里弹定位**。
            // 【2026-12-31 用户反馈】ATT/通知 12-30 起改为启动即申请，本通知到达时新用户
            // 还在引导页，若此时弹定位，系统窗视觉上就压在引导页上。定位弹窗改由
            // `.homeDidBecomeVisible`（宿主判定首页真正可见）放行。
            model.locationPermissionAllowed = true
            model.requestLocationPermissionIfNeeded()
        }
        .onReceive(NotificationCenter.default.publisher(for: .homeDidBecomeVisible)) { _ in
            // 宿主首页真正可见（引导走完、订阅页/挽留页均未显示）→ 允许弹定位授权。
            // 内部仍要求前置权限弹窗已结束（locationPermissionAllowed）且权限未决，幂等。
            model.homeVisible = true
            model.requestLocationPermissionIfNeeded()
        }
        .onReceive(NotificationCenter.default.publisher(for: .presentPaywall)) { _ in
            // 【Bug 行11】「我的」是本视图的 sheet，宿主的订阅页是 fullScreenCover：
            // SwiftUI 里父视图的 fullScreenCover 在子视图已有活跃 sheet 时会被静默吞掉
            // （一次呈现通道冲突），表现为点「开通会员」无响应。
            // 修复：插件先收起自己的「我的」sheet，宿主订阅页下一帧即可正常弹出。
            if model.showProfile {
                model.showProfile = false
            }
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch model.tab {
        case .navigate:
            NavigateHomeView(model: model)
        case .compass:
            CompassScreen(model: model)
        case .altitude:
            AltitudeScreen(model: model)
        case .weather:
            WeatherScreen(model: model)
        case .arwalk:
            ARWalkScreen(model: model)
        }
    }

    @ViewBuilder
    private var flowLayer: some View {
        switch model.flow {
        case .home:
            EmptyView()
        case .search:
            SearchView(model: model)
                .transition(.move(edge: .trailing))
        case .nearby:
            NearbyListView(model: model)
                .transition(.move(edge: .trailing))
        case .plan:
            RoutePlanView(model: model)
                .transition(.move(edge: .trailing))
        case .navigating:
            NavigatingView(model: model)
                .transition(.opacity)
        case .arrived:
            ArrivalView(model: model)
                .transition(.opacity)
        }
    }
}

/// 底部一级 Tab：五项（导航/罗盘/AR/海拔/天气，R-074-01），AR 居中凸起圆角按钮。
/// 原型规格（ar-navigation.css .ar-tab-face）：65×65、圆角 23、上凸 17pt；
/// 默认浅青渐变底 + 上缘内高光 + 柔边阴影；选中深青绿渐变底 + 浅色图文。
/// showsARWalk=false 时 AR Tab 不渲染（百度未配置——AR 页地图/引擎都依赖百度 SDK）。
struct NavTabBar: View {
    @Binding var selection: NavTab
    var showsARWalk: Bool = false

    /// 实际渲染的 Tab（arwalk 受 showsARWalk 门控）
    private var visibleTabs: [NavTab] {
        NavTab.allCases.filter { $0 != .arwalk || showsARWalk }
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(visibleTabs) { tab in
                if tab == .arwalk {
                    arwalkTab
                } else {
                    plainTab(tab)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 2)
        .background(
            NavTheme.panel
                .overlay(alignment: .top) {
                    Rectangle().fill(NavTheme.line).frame(height: 0.5)
                }
                .ignoresSafeArea(edges: .bottom)
        )
    }

    // MARK: 普通 Tab（导航/罗盘/海拔/天气）

    private func plainTab(_ tab: NavTab) -> some View {
        Button {
            if selection != tab {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
            selection = tab
        } label: {
            VStack(spacing: 4) {
                Image(systemName: tab.icon)
                    .font(.system(size: tab == .navigate ? 21 : 19,
                                  weight: selection == tab ? .bold : .medium))
                Text(tab.title)
                    .font(.system(size: 12, weight: selection == tab ? .bold : .medium))
            }
            .foregroundStyle(selection == tab ? NavTheme.accentDeep : NavTheme.inkMute)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selection == tab ? [.isSelected] : [])
    }

    // MARK: AR 居中凸起按钮（原型 .ar-tab-face：65×65 圆角23 上凸17pt）

    private var arwalkTab: some View {
        Button {
            if selection != .arwalk {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
            selection = .arwalk
        } label: {
            VStack(spacing: 5) {
                // 原型图标 = lucide Scan（取景框，24pt/1.65 线宽）+ Navigation2（12pt，fill，rotate30°）。
                // 【居中对齐】原型 .ar-tab-icon{display:grid;place-items:center} + 第二个 svg{position:absolute}：
                // 两个 SVG 完全居中叠加，角标无 offset。之前误用 bottomTrailing + offset(3,2)，
                // 箭头被压在取景框右下角、与框线黏连显得错位——改为居中叠加。
                ZStack {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 21, weight: .medium))
                    NavTabNavigation2Icon()
                        .frame(width: 12, height: 12)
                        .rotationEffect(.degrees(30))
                }
                Text("AR导航")
                    .font(.system(size: 12, weight: .bold))
            }
            .foregroundStyle(selection == .arwalk ? ARWalkPalette.inkOnAccent : NavTheme.accentDeep)
            .frame(width: 65, height: 65)
            .background(arwalkFaceBackground)
            .offset(y: 0)     // 上凸出 Tab 条：原型 -17px 偏大，用户反馈逐步下调 -10→-4→0；
                              // 按钮本身 65pt > tab 条 52pt，不上移也自带轻微凸起（顶/底各多 6.5pt）
            .contentShape(Rectangle().offset(y: 0))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("AR导航")
        .accessibilityAddTraits(selection == .arwalk ? [.isSelected] : [])
        .frame(maxWidth: .infinity)
        .frame(height: 52)
    }

    /// 凸起面底（默认浅青渐变 + 内高光；选中深青绿渐变）——照原型 linear-gradient(145deg)
    @ViewBuilder
    private var arwalkFaceBackground: some View {
        let selected = selection == .arwalk
        ZStack {
            RoundedRectangle(cornerRadius: 23, style: .continuous)
                .fill(LinearGradient(colors: selected
                        ? [ARWalkPalette.accentDeepA, ARWalkPalette.accentDeepB]          // 选中 #1a785e→#08523f
                        : [ARWalkPalette.faceA, ARWalkPalette.faceB],                     // 默认 #fcfffc→#d7ecdf
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            // 上缘内高光（inset 0 1px 2px #fff）
            RoundedRectangle(cornerRadius: 23, style: .continuous)
                .strokeBorder(LinearGradient(colors: [selected ? ARWalkPalette.hiOnAccent : .white,
                                                       .clear],
                                             startPoint: .top, endPoint: .center),
                              lineWidth: 1.5)
                .blur(radius: 0.5)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 23, style: .continuous)
                .strokeBorder(LinearGradient(colors: selected
                        ? [ARWalkPalette.ringA, ARWalkPalette.ringB]       // 选中描边 #e1fbeb→#205b49
                        : [.white, ARWalkPalette.faceRing],                // 默认描边 #fff→#83b3a0
                                     startPoint: .topLeading, endPoint: .bottomTrailing),
                              lineWidth: 1)
        )
        // 柔边阴影（0 5px 13px #153d302e / 选中 0 6px 15px #153d304a）
        .shadow(color: ARWalkPalette.shadow.opacity(selected ? 0.29 : 0.18),
                radius: selected ? 15 : 13, y: selected ? 6 : 5)
    }
}

/// 原型 lucide navigation-2 图标：polygon「12 2 19 21 12 17 5 21 12 2」，fill 填充。
/// 用 24×24 viewBox 归一坐标绘制，外部 .frame 控制实际尺寸（AR tab 角标 12pt）。
struct NavTabNavigation2Icon: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let s = min(rect.width, rect.height) / 24
        let ox = rect.midX - 12 * s
        let oy = rect.midY - 12 * s
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * s, y: oy + y * s)
        }
        p.move(to: pt(12, 2))
        p.addLine(to: pt(19, 21))
        p.addLine(to: pt(12, 17))
        p.addLine(to: pt(5, 21))
        p.closeSubpath()
        return p
    }
}

/// AR Tab 凸起面与 AR 页专用调色（原型 ar-navigation.css 的取色）。
/// 与 NavTheme 分开维护：这些值来自本轮 R-074 视觉规格，不改全局主题。
enum ARWalkPalette {
    static let faceA = Color(hex: "FCFFFC")
    static let faceB = Color(hex: "D7ECDF")
    static let faceRing = Color(hex: "83B3A0")
    static let accentDeepA = Color(hex: "1A785E")
    static let accentDeepB = Color(hex: "08523F")
    static let hiOnAccent = Color(hex: "E6FFF1")
    static let ringA = Color(hex: "E1FBEB")
    static let ringB = Color(hex: "205B49")
    static let inkOnAccent = Color(hex: "EAF9F0")
    static let shadow = Color(hex: "153D30")
}
