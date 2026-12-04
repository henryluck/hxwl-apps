import Capabilities
import UIKit
import SwiftUI
import AVFoundation

/// 无控件视频层：用 AVPlayerLayer 直接渲染，铺满、不带播放/暂停/镜像等任何系统控件。
/// 开机视频与引导/订阅页动态背景都是装饰性视频，绝不能出现可交互播放器界面——
/// SwiftUI 的 VideoPlayer 是 AVPlayerViewController 的封装，强制显示系统控件且无法关闭，
/// 故改用 AVPlayerLayer（纯 CALayer，原生无 UI）。
struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspectFill   // 铺满全屏（裁剪边缘），符合动态背景语义
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }

    /// 承载 AVPlayerLayer 的 UIView：把根 layer 类型定为 AVPlayerLayer。
    final class PlayerContainerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

/// Bundle 素材图（开机引导/加载页用）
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

/// 静音循环视频：作引导页/订阅页的动态背景，播到结尾自动 seek 回零循环。
/// 与开机视频（SplashVideoView 播一次淡出）语义不同：本视图永驻，由父视图生命周期管理。
struct LoopingVideo: View {
    let path: String
    var contentMode: ContentMode = .fill

    @StateObject private var holder = LoopHolder()

    var body: some View {
        ZStack {
            if let player = holder.player {
                PlayerLayerView(player: player)
                    .ignoresSafeArea()
            } else {
                Color(.systemGray5)
            }
        }
        .onAppear { holder.load(path: path) }
        .onDisappear { holder.teardown() }
    }
}

/// 持有循环 AVPlayer：监听播放结束 → seek(.zero) + play 实现无缝循环。
private final class LoopHolder: ObservableObject {
    @Published var player: AVPlayer?
    private var endObserver: NSObjectProtocol?

    func load(path: String) {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent(path) else { return }
        let player = AVPlayer(url: url)
        player.isMuted = true
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
        // 播放结束 → 回零循环
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: player.currentItem, queue: .main
        ) { [weak player] _ in
            player?.seek(to: .zero)
            player?.play()
        }
        self.player = player
        player.play()
    }

    func teardown() {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        player?.pause()
        player = nil
    }
}

/// 素材自适应视图：按后缀判断用图片还是视频。
/// `.mp4` → 静音循环视频（LoopingVideo）；其它 → 图片（AssetImage）。
/// 引导页/订阅页背景共用，同一产品的各页可图/视频混合。
struct AssetMedia: View {
    let path: String
    var contentMode: ContentMode = .fill

    var body: some View {
        if path.lowercased().hasSuffix(".mp4") {
            LoopingVideo(path: path, contentMode: contentMode)
                // 引导页翻页（点"继续"）时 path 变，但 LoopingVideo 在视图树同一位置重建：
                // @StateObject(LoopHolder) 按视图身份持有、不会被替换，.onAppear 也不再触发，
                // 于是新视频永不加载、一直循环首页视频。.id(path) 让身份随 path 变化 →
                // 旧视图 onDisappear(teardown 卸载旧播放器) + 新视图 onAppear(load 新视频)。
                .id(path)
        } else {
            AssetImage(path: path, contentMode: contentMode)
        }
    }
}

/// 开机加载页：每次启动展示的欢迎图，短暂停留后淡出
public struct SplashView: View {
    let image: String
    let theme: any ThemeService

    public init(image: String, theme: any ThemeService) {
        self.image = image
        self.theme = theme
    }

    public var body: some View {
        ZStack {
            AssetImage(path: image)
                .ignoresSafeArea()
        }
        .background(theme.colors.bgPage)
    }
}

/// 开机视频页：紧跟开机图之后播放，播完触发回调淡出，做出动态启动页效果。
///
/// 【闪白修复】本视图**不铺自己的背景色**：父层是常驻的开机图，视频层在首帧
/// 解码就绪前保持透明，此时露出的仍是开机图，不会出现「图已淡出、视频首帧
/// 还没到」之间那一整帧白底。此前这里铺了 `theme.colors.bgPage`（浅色），
/// 且 player 一创建就把 AVPlayerLayer 插入视图树（layer 尚无画面）→ 白闪。
public struct SplashVideoView: View {
    let path: String                     // assets 相对路径（如 assets/splash.mp4）
    let theme: any ThemeService
    let onFinish: () -> Void            // 视频播完（或加载失败）回调

    @StateObject private var playerHolder = PlayerHolder()

    public init(path: String, theme: any ThemeService, onFinish: @escaping () -> Void) {
        self.path = path
        self.theme = theme
        self.onFinish = onFinish
    }

    public var body: some View {
        ZStack {
            // 只有首帧就绪后才插入视频 layer；未就绪时整层透明，由父层开机图兜底
            if playerHolder.isReady, let player = playerHolder.player {
                PlayerLayerView(player: player)
                    .ignoresSafeArea()
                    .onAppear { playerHolder.play() }
            }
        }
        .onAppear { playerHolder.load(path: path, onFinish: onFinish) }
        .onDisappear { playerHolder.teardown() }
    }
}

/// 持有 AVPlayer（避免 View 重建导致播放中断）+ 首帧预热 + 监听播放结束。
private final class PlayerHolder: ObservableObject {
    @Published var player: AVPlayer?
    /// 首帧已解码、可以把 layer 上屏（未就绪前保持透明，露出父层开机图）
    @Published private(set) var isReady = false
    private var endObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?
    private var readyFallback: DispatchWorkItem?
    private var finished = false

    func load(path: String, onFinish: @escaping () -> Void) {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent(path) else {
            onFinish(); return
        }
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        // 静音播放不抢占音频会话，符合开机过渡的预期
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
        // 播放结束通知 → 回调（仅触发一次，防 didEnd 多次）
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            guard let self, !self.finished else { return }
            self.finished = true
            onFinish()
        }
        self.player = player

        // 首帧预热：item 就绪 → preroll 解码当前帧 → 才允许 layer 上屏。
        // 避免 AVPlayerLayer 在无可显示帧时以透明/黑底盖住开机图。
        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observed, _ in
            guard observed.status == .readyToPlay else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isReady else { return }
                player.preroll(atRate: 1.0) { _ in
                    DispatchQueue.main.async { [weak self] in self?.markReady() }
                }
            }
        }
        // 兜底：2s 内仍未就绪也放行，避免极端慢解码/损坏视频把启动序列卡死在静态图
        let fallback = DispatchWorkItem { [weak self] in self?.markReady() }
        readyFallback = fallback
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: fallback)
    }

    private func markReady() {
        guard !isReady else { return }
        readyFallback?.cancel()
        isReady = true
    }

    func play() {
        player?.seek(to: .zero)
        player?.play()
    }

    func teardown() {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        statusObservation?.invalidate()
        readyFallback?.cancel()
        player?.pause()
        player = nil
    }
}

/// 开机引导：图片页 N 张（主题色"继续"按钮），最后一页是订阅页。
/// 未走完前每次启动都进入；走完（含订阅页关闭）标记完成。
public struct QingliOnboardingFlow: View {
    let pages: [String]
    let theme: any ThemeService
    let paywallConfig: QingliPaywallConfig
    let pay: any QingliPayService
    let onFinish: () -> Void
    let continueLabel: String?   // 引导页底部按钮文字（空=默认「继续」）
    /// 归因晚到重算（移植文档 §6.1 修复2）：引导页末页订阅墙无归因门，
    /// 由壳层传入闭包——通知到达时原地重算配置，错价不会停留到付款。
    let configRefresher: (() -> QingliPaywallConfig)?
    /// 归因未决加载态透传（移植文档 §6.2 修复3）：引导末页正是首装错价主路径
    /// （无归因门），归因落地前价格区必须显示占位。nil = 不接（其他宿主零影响）。
    let pricePending: Binding<Bool>?

    @State private var index = 0

    private var isPaywallPage: Bool { index >= pages.count }

    public init(pages: [String], theme: any ThemeService, paywallConfig: QingliPaywallConfig,
                pay: any QingliPayService, continueLabel: String? = nil,
                configRefresher: (() -> QingliPaywallConfig)? = nil,
                pricePending: Binding<Bool>? = nil,
                onFinish: @escaping () -> Void) {
        self.pages = pages
        self.theme = theme
        self.paywallConfig = paywallConfig
        self.pay = pay
        self.onFinish = onFinish
        self.continueLabel = continueLabel
        self.configRefresher = configRefresher
        self.pricePending = pricePending
    }

    public var body: some View {
        ZStack {
            if isPaywallPage {
                // 最后一页：原型版订阅页（与个人中心「开通会员」进入的同一个 QingliProtoPaywallView，
                // 首购/复购双态、新人特惠角标、恢复购买、协议入口全部一致；关闭即走完引导）
                QingliProtoPaywallView(config: paywallConfig,
                                 theme: theme,
                                 pay: pay,
                                 onClose: onFinish,
                                 configRefresher: configRefresher,
                                 pricePending: pricePending ?? .constant(false))
            } else {
                pageView(pages[index])
                    .transition(.opacity)
            }
        }
        .background(theme.colors.bgPage.ignoresSafeArea())
    }

    private func pageView(_ image: String) -> some View {
        ZStack(alignment: .bottom) {
            // 背景层：引导图/视频铺满整个屏幕（mp4 自动循环播放，作动态背景）
            AssetMedia(path: image, contentMode: .fill)
                .ignoresSafeArea(edges: .top)

            // 前景层：底部"继续"按钮 + 页码指示，悬浮在图上
            VStack(spacing: 14) {
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        index += 1
                    }
                } label: {
                    Text((continueLabel ?? "").isEmpty ? "继续" : continueLabel!)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(LinearGradient(colors: theme.accentGradient,
                                                   startPoint: .leading, endPoint: .trailing))
                        .clipShape(Capsule())
                        .padding(.horizontal, 32)
                        .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
                }

                // 页码指示
                HStack(spacing: 6) {
                    ForEach(0..<pages.count, id: \.self) { i in
                        Circle()
                            .fill(i == index ? theme.accent : Color.white.opacity(0.6))
                            .frame(width: 6, height: 6)
                    }
                }
            }
            .padding(.bottom, 24)
        }
    }
}
