import BaseComponents
import Capabilities
import CoreKit
import SwiftUI

// MARK: - 压缩插件（compress_kit）
//
// 1205 需求1：压缩从百宝箱宫格拆出，升级为独立一级 Tab（首页/压缩/百宝箱/个人中心）。
// 页面结构（原型「压缩页面.svg」）：
//   顶部自绘标题「压缩」
//   → 「照片压缩 / 视频压缩」双分段按钮（选中侧绿底绿边）
//   → 强度卡 / 添加区 / 预估卡 / 完成页（复用 CompressToolView，功能不变）。

/// 压缩插件：独立一级 Tab（1205 拆分需求）
public struct QingliCompressPlugin: AppPlugin {
    public static let manifest = PluginManifest(
        id: "compress_kit",
        name: "压缩",
        version: "1.0.0",
        summary: "照片压缩 · 视频压缩",
        minIOS: "16.0",
        needsWidgetExtension: false,
        tabTitle: "压缩",
        tabIcon: "arrow.down.doc.fill"
    )

    @MainActor
    public static func makeEntryView(context: PluginContext) -> AnyView? {
        AnyView(QingliCompressTab(context: context))
    }

    public init() {}
}

enum QingliCompressMode: String {
    case photo = "照片压缩"
    case video = "视频压缩"
}

enum QingliCompressRoute: Hashable {
    case liveToStill
}

// MARK: - 压缩 Tab 根视图

/// 压缩 Tab：页内「照片压缩 / 视频压缩」分段切换。
/// 与百宝箱旧入口的差异：不 push 二级页，而是原地切换 mode——底部 TabBar 始终
/// 可见（原型压缩页 tab 未隐藏），符合一级模块定位。模式选择记忆到 AppStorage。
struct QingliCompressTab: View {
    let context: PluginContext
    var onDepthChange: ((Bool) -> Void)? = nil

    /// 记忆用户上次选的模式（重进 App 保持照片/视频选择）
    @AppStorage("ql.compressTabMode") private var modeRaw: String = QingliCompressMode.photo.rawValue
    @State private var path = NavigationPath()

    private var mode: QingliCompressMode {
        QingliCompressMode(rawValue: modeRaw) ?? .photo
    }

    private func reportDepth(_ depth: Bool) {
        onDepthChange?(depth)
        NotificationCenter.default.post(name: .pluginSubpageDepth,
                                        object: nil,
                                        userInfo: ["depth": depth])
    }

    var body: some View {
        NavigationStack(path: $path) {
            QingliCompressHomeView(mode: mode,
                                   onSelectMode: { m in
                                       withAnimation(.easeInOut(duration: 0.2)) { modeRaw = m.rawValue }
                                   },
                                   pay: context.pay)
                .navigationDestination(for: QingliCompressRoute.self) { route in
                    switch route {
                    case .liveToStill:
                        // 深链兼容：老通知入口仍可能进 Live 转静态
                        LivePhotoToStillView(pay: context.pay)
                    }
                }
        }
        .onReceive(NotificationCenter.default.publisher(for: .cleanOpenLiveTool)) { _ in
            path.append(QingliCompressRoute.liveToStill)
        }
        .onChange(of: path) { newPath in
            reportDepth(newPath.count > 0)
        }
        .onAppear { reportDepth(path.count > 0) }
        .onDisappear { reportDepth(false) }
    }
}

// MARK: - 压缩主页（原型「压缩页面.svg」版式）

/// 自绘标题「压缩」+ CompressToolView(inline)。
/// 分段切换器通过 header 插槽注入 CompressToolView（随内容滚动，原型一致）；
/// `.id(mode.rawValue)` 让模式切换时整体重建（清空已选/工作态）。
struct QingliCompressHomeView: View {
    let mode: QingliCompressMode
    let onSelectMode: (QingliCompressMode) -> Void
    var pay: (any QingliPayService)? = nil

    var body: some View {
        VStack(spacing: 0) {
            // 原型顶部无绿渐变导航区，标题直接在浅色背景上
            QingliCompressTitleBar()
            CompressToolView(mode: mode == .photo ? .photo : .video,
                             pay: pay,
                             inline: true,
                             header: AnyView(modeSwitcher),
                             // 1207：一级 Tab 页外层 ProtoTabBar 高度（56+10+34），
                             // 底部「开始压缩」按钮与滚动内容需避让，否则被 TabBar 盖住
                             bottomBarInset: 100)
                .id(mode.rawValue)
        }
        .navigationBarHidden(true)
    }

    /// 1205 二版样式（与日历日程清理页一致）：白卡内两按钮并排；
    /// 选中侧主绿底 + 白字，未选侧白底灰字细边。左半/右半圆角（分界直线）。
    private var modeSwitcher: some View {
        HStack(spacing: 0) {
            segmentButton(.photo, roundCorners: [.topLeft, .bottomLeft])
            segmentButton(.video, roundCorners: [.topRight, .bottomRight])
        }
        .frame(height: 53)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white)
        )
        .accessibilityElement(children: .contain)
    }

    private func segmentButton(_ m: QingliCompressMode,
                               roundCorners: UIRectCorner) -> some View {
        let selected = (mode == m)
        return Button {
            onSelectMode(m)
        } label: {
            Text(m.rawValue)
                .font(.system(size: 16, weight: .medium))
                // 选中：主绿底 + 白字；未选：白底灰字
                .foregroundStyle(selected ? Color.white : Color(hex: "6B7078"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 10)
                .background(
                    QingliRoundedCorner(radius: 10, corners: roundCorners)
                        .fill(selected ? CleanPalette.green : Color.white)
                        .overlay(
                            QingliRoundedCorner(radius: 10, corners: roundCorners)
                                .stroke(selected ? CleanPalette.green : Color(hex: "F2F2F2"),
                                        lineWidth: 1)
                        )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("compress.segment.\(m.rawValue)")
    }
}

/// 指定角圆角形状（segment 左/右半边用）
struct QingliRoundedCorner: Shape {
    var radius: CGFloat
    var corners: UIRectCorner

    func path(in rect: CGRect) -> Path {
        let path = UIBezierPath(roundedRect: rect,
                                byRoundingCorners: corners,
                                cornerRadii: CGSize(width: radius, height: radius))
        return Path(path.cgPath)
    }
}

/// 压缩页顶部标题栏（原型：居中「压缩」二字，无返回键）。
/// 1207：加浅绿背景（与二级页导航栏 navBarGreen 一致），背景向上延伸进状态栏区域，
/// 修复「压缩页顶部标题与其他页面不一致、无绿色背景」。
struct QingliCompressTitleBar: View {
    var body: some View {
        Text("压缩")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Color(hex: "1A1A1A"))
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            // 背景只铺 44pt 标题栏 + 状态栏区域（ignoresSafeArea），文字仍在安全区内
            .background(CleanPalette.navBarGreen.ignoresSafeArea(edges: .top))
            .accessibilityIdentifier("compress.title")
    }
}
