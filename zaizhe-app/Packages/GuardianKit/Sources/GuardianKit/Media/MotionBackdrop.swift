import AVFoundation
import CoreKit
import GuardianCore
import SwiftUI
import UIKit

// MARK: - 动效背景（V4.11 马甲工厂动效版）
//
// 三处使用：启动页（splash.mp4 单次播放）、三张引导页（guide-01~03.mp4 循环）、
// 订阅页头图（paywall.mp4 循环）。所有 MP4 均为 H.264 / 30fps / 无音轨，播放端仍强制
// 静音（isMuted），不碰 AVAudioSession——不打断用户正在播放的音乐。
//
// 降级口径（与 index.html「静态备用」一致）：
//   · 减少动效（accessibilityReduceMotion）→ 只显示静态备用图（assets/*.png 同名 imageset）
//   · --ui-test（UITestMode.isActive）→ 同样走静态图，截图与断言确定（同减少动效口径）
//   · 主包缺 MP4 / 资源加载失败 → 回退静态备用图，页面照常可用
//
// 播放期间图层在首帧就绪前保持透明（下方先显示占位图），就绪后淡入——冷启动不闪黑。

/// 视频播放的全局开关（减少动效或 UI 测试模式 → 不创建 AVPlayer，直接静态图）。
enum MotionPlaybackPolicy {
    static func isSuppressed(reduceMotion: Bool) -> Bool {
        reduceMotion || UITestMode.isActive
    }
}

/// 动效背景：静态备用图打底 + 视频图层（就绪后淡入；循环或单次播放并停帧）。
public struct MotionBackdrop: View {
    let asset: MotionAsset
    /// 静态备用图（视频未就绪 / 减少动效 / 播放失败时的画面）；nil = asset.stillName
    let placeholder: String?
    let contentMode: ContentMode

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ready = false
    @State private var failed = false

    public init(asset: MotionAsset, placeholder: String? = nil, contentMode: ContentMode) {
        self.asset = asset
        self.placeholder = placeholder
        self.contentMode = contentMode
    }

    private var suppressed: Bool { MotionPlaybackPolicy.isSuppressed(reduceMotion: reduceMotion) }
    private var stillName: String { asset.stillName }
    private var loadingName: String { placeholder ?? asset.stillName }

    public var body: some View {
        ZStack {
            // 打底图：正常播放时先显示占位图（如启动加载图 splash-load）；减少动效 /
            // 播放失败 / 视频缺失时显示静态备用图（含品牌/标题的完整画面）。
            Image(suppressed || failed ? stillName : loadingName)
                .resizable()
                .aspectRatio(contentMode: contentMode)
                .accessibilityHidden(true)
            if !suppressed, let url = MotionAssets.url(for: asset) {
                MotionPlayerView(
                    url: url,
                    loops: asset.loops,
                    videoGravity: contentMode == .fill ? .resizeAspectFill : .resizeAspect,
                    onReady: { ready = true },
                    onFailure: { failed = true })
                    .opacity(ready ? 1 : 0)
                    .accessibilityHidden(true)
            }
        }
        .onChange(of: asset) { _ in
            // 引导翻页复用同一视图位置：换素材时回到「未就绪」，新视频首帧前先露新页占位图
            ready = false
            failed = false
        }
    }
}

// MARK: - AVPlayerLayer 承载视图

/// 视频图层容器：layerClass = AVPlayerLayer（不创建额外子视图，videoGravity 直接生效）。
final class MotionPlayerContainerView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

/// 无控件视频播放层：静音、循环（AVQueuePlayer + AVPlayerLooper 无缝循环）或单次播放
/// （播完停在最后一帧），前后台自动暂停/恢复。
struct MotionPlayerView: UIViewRepresentable {
    let url: URL
    let loops: Bool
    let videoGravity: AVLayerVideoGravity
    let onReady: () -> Void
    let onFailure: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MotionPlayerContainerView {
        let view = MotionPlayerContainerView()
        view.backgroundColor = .clear
        view.playerLayer.backgroundColor = UIColor.clear.cgColor
        view.playerLayer.videoGravity = videoGravity
        context.coordinator.attach(to: view, url: url, loops: loops,
                                   onReady: onReady, onFailure: onFailure)
        return view
    }

    func updateUIView(_ view: MotionPlayerContainerView, context: Context) {
        view.playerLayer.videoGravity = videoGravity
        context.coordinator.update(url: url, loops: loops,
                                   onReady: onReady, onFailure: onFailure)
    }

    static func dismantleUIView(_ view: MotionPlayerContainerView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    /// 播放器协调器：持有 AVPlayer / AVPlayerLooper（looper 必须强持有，否则循环失效）、
    /// KVO 状态观察与前后台通知观察；全部在主线程操作（SwiftUI 回调本就在主线程）。
    final class Coordinator {
        private var player: AVPlayer?
        private var looper: AVPlayerLooper?
        private var item: AVPlayerItem?
        private var statusObservation: NSKeyValueObservation?
        private var endObserver: NSObjectProtocol?
        private var resignObserver: NSObjectProtocol?
        private var activeObserver: NSObjectProtocol?
        private var currentURL: URL?
        private var currentLoops = false
        private var finished = false
        private var onReady: () -> Void = {}
        private var onFailure: () -> Void = {}

        func attach(to view: MotionPlayerContainerView, url: URL, loops: Bool,
                    onReady: @escaping () -> Void, onFailure: @escaping () -> Void) {
            self.onReady = onReady
            self.onFailure = onFailure
            presentedView = view
            observeAppLifecycle()
            configure(url: url, loops: loops)
            view.playerLayer.player = player
        }

        /// SwiftUI 复用同一 UIView 时（如引导翻页）：URL / 循环口径变化才重建播放器
        func update(url: URL, loops: Bool,
                    onReady: @escaping () -> Void, onFailure: @escaping () -> Void) {
            self.onReady = onReady
            self.onFailure = onFailure
            guard url != currentURL || loops != currentLoops else { return }
            configure(url: url, loops: loops)
        }

        private func configure(url: URL, loops: Bool) {
            teardownPlayer()
            currentURL = url
            currentLoops = loops
            finished = false
            let item = AVPlayerItem(url: url)
            self.item = item
            let player: AVPlayer
            if loops {
                let queue = AVQueuePlayer()
                looper = AVPlayerLooper(player: queue, templateItem: item)
                player = queue
            } else {
                player = AVPlayer(playerItem: item)
                player.actionAtItemEnd = .pause   // 停在最后一帧（品牌画面）
            }
            player.isMuted = true
            player.allowsExternalPlayback = false
            player.preventsDisplaySleepDuringVideoPlayback = false
            self.player = player

            // 观察 AVPlayer.status（而不是模板 item 的 status）：循环路径用
            // AVQueuePlayer + AVPlayerLooper，looper 是把 templateItem 复制后入队播放，
            // 模板 item 自身永远不会进入 readyToPlay——观察它会让循环素材永远不淡入
            //（2026-12-21 模拟器实证：引导/订阅头图停在底图不动）。AVPlayer.status 在
            // 单次与循环两条路径都会在可播放时变为 readyToPlay。
            statusObservation = player.observe(\.status, options: [.initial, .new]) { [weak self] player, _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    switch player.status {
                    case .readyToPlay:
                        self.onReady()
                        player.play()
                    case .failed:
                        self.onFailure()
                    default:
                        break
                    }
                }
            }
            if !loops {
                endObserver = NotificationCenter.default.addObserver(
                    forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                        self?.finished = true
                    }
            }
            // 宿主视图的 playerLayer 指向新 player（attach 时视图已就绪；update 路径经 layer 取）
            if let view = presentedView { view.playerLayer.player = player }
        }

        /// 当前承载视图（attach 时登记，用于 update 路径换播放器）
        private weak var presentedView: MotionPlayerContainerView?

        private func observeAppLifecycle() {
            let center = NotificationCenter.default
            resignObserver = center.addObserver(
                forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                    self?.player?.pause()
                }
            activeObserver = center.addObserver(
                forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                    guard let self, let player = self.player else { return }
                    // 循环素材回前台继续；单次启动视频播完不重播
                    if self.currentLoops || !self.finished { player.play() }
                }
        }

        private func teardownPlayer() {
            statusObservation?.invalidate()
            statusObservation = nil
            if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
            endObserver = nil
            looper?.disableLooping()
            looper = nil
            player?.pause()
            player = nil
            item = nil
        }

        func teardown() {
            teardownPlayer()
            presentedView = nil
            let center = NotificationCenter.default
            if let resignObserver { center.removeObserver(resignObserver) }
            if let activeObserver { center.removeObserver(activeObserver) }
            resignObserver = nil
            activeObserver = nil
        }
    }
}
