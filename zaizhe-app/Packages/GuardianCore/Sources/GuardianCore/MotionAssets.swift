import Foundation

// MARK: - 动效物料清单（V4.11 马甲工厂动效版；motion.json 逐项）

/// 一支动效物料：MP4 基名（Resources/Motion/<videoName>.mp4）+ 静态备用图（Assets.xcassets 的
/// imageset 名）+ 是否循环。纯数据，供 GuardianKit 的播放视图与测试共用。
public struct MotionAsset: Equatable {
    /// Resources/Motion 下的 MP4 基名（不含扩展名）
    public let videoName: String
    /// 静态备用 imageset 名（减少动效 / 播放失败 / 仅支持图片的环境）
    public let stillName: String
    /// true = 无缝循环（引导背景、订阅头图）；false = 播放一次并停帧（启动视频）
    public let loops: Bool

    public init(videoName: String, stillName: String, loops: Bool) {
        self.videoName = videoName
        self.stillName = stillName
        self.loops = loops
    }
}

/// V4.11 动效版五组物料（motion.json：splash / guide-01 / guide-02 / guide-03 / paywall）。
/// 全部 H.264、30 帧/秒、无音轨（播放端仍强制静音，避免打断用户音频）。
public enum MotionAssets {
    /// 主包内 folder reference 的子目录名（project.yml：Resources/Motion → Motion/）
    public static let subdirectory = "Motion"

    /// 启动视频：播放一次（3.6 秒），播完停在品牌画面；加载期间用 SplashLoad 首帧图。
    public static let splash = MotionAsset(videoName: "splash", stillName: "SplashStill", loops: false)

    /// 启动加载图（splash-load.png）：视频首帧前先显示，保证冷启动不闪白。
    public static let splashLoadImageName = "SplashLoad"

    /// 三张引导页背景（循环）：顺序与 OnboardingFlow.pages 一一对应（01 家人在身边 /
    /// 02 位置有迹可循 / 03 有事及时联系）。静态备用沿用原 imageset 名（GuideFamily 等），
    /// 即 spec.onboarding.guide_pages。
    public static let guidePages: [MotionAsset] = [
        MotionAsset(videoName: "guide-01", stillName: "GuideFamily", loops: true),
        MotionAsset(videoName: "guide-02", stillName: "GuideLocation", loops: true),
        MotionAsset(videoName: "guide-03", stillName: "GuideCare", loops: true),
    ]

    /// 订阅页头图（循环，9.6 秒）：视频自带「已到家」「今日平安」两个浮动标签与定位波纹；
    /// 静态备用 PaywallHeader（paywall.png，含标签与定位针，无文字与操作）。
    public static let paywall = MotionAsset(videoName: "paywall", stillName: "PaywallHeader", loops: true)

    /// 解析视频文件 URL；主包缺资源（裁剪 / 仅静态图环境）返回 nil → 调用方回退静态备用图。
    public static func url(for asset: MotionAsset, in bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: asset.videoName, withExtension: "mp4", subdirectory: subdirectory)
    }
}
