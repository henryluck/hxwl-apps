import CoreKit
import GuardianCore
import SwiftUI

/// 三屏引导（Task 27；V4.11 马甲工厂动效版：整页动效背景 + 应用层绘制的按钮与页点）。
///
/// V4.11 动效版口径（index.html / motion.json）：
///   · 三张引导页背景为整页循环视频 `Resources/Motion/guide-01~03.mp4`（1320×2868，H.264、
///     30fps、无音轨）：照片、胶囊、眉题、标题、说明均已烘进视频，循环时不重复入场；
///   · 状态栏避让、进度点、主按钮由应用层绘制（视频不含按钮、系统栏和进度点）——
///     底部留白区即按钮与页点位置，按钮文字 下一步 / 下一步 / 继续（工厂统一「继续」，
///     支持逐页配置时前两页为「下一步」）；
///   · 减少动效 / 播放失败 / 仅静态图环境回退静态备用图（Assets.xcassets 的
///     GuideFamily / GuideLocation / GuideCare，即 spec.onboarding.guide_pages）。
///
/// 视频按设计稿 440×956 等比适配（.fit）居中、页面底色铺满全屏：主流全面屏与设计稿宽高比
/// 一致（≈0.460），几乎无留边；SE 等 16:9 屏左右留底色边而不是裁掉顶部文案。
/// 页面的读屏语义（标题 + 说明）挂在背景元素上（guide.title，静态文本 trait，既有
/// `app.staticTexts["家人在身边"]` 断言不变）。
///
/// 完成时写 @AppStorage("finishedOnboarding")（App工厂 §8：不要用 @State 代替 @AppStorage，
/// 否则每次冷启都走引导）；订阅页是否弹由壳层 RootView 的
/// onChange(of: finishedOnboarding) → BootFlow 决定（引导走完弹订阅页的逻辑不挪进本视图）。
public struct OnboardingFlow: View {
    public struct Page: Identifiable, Equatable {
        public let id: Int
        /// 静态备用 imageset 名（= spec.onboarding.guide_pages）
        public let image: String
        public let kicker: String
        public let title: String
        public let message: String
        public let buttonLabel: String
        /// 动效背景（视频名 + 静态备用图 + 循环口径）
        public let motion: MotionAsset
    }

    /// 文案逐字取原型 family.html 的 guide1–guide3；动效素材见 `MotionAssets.guidePages`。
    public static let pages: [Page] = [
        Page(id: 0, image: "GuideFamily", kicker: "FAMILY", title: "家人在身边",
             message: "与家人建立家庭组，分享日常关心", buttonLabel: "下一步",
             motion: MotionAssets.guidePages[0]),
        Page(id: 1, image: "GuideLocation", kicker: "LOCATION", title: "位置有迹可循",
             message: "查看父母共享的位置和今日动态", buttonLabel: "下一步",
             motion: MotionAssets.guidePages[1]),
        Page(id: 2, image: "GuideCare", kicker: "CARE", title: "有事及时联系",
             message: "发送问候，紧急时向家人求助", buttonLabel: "继续",
             motion: MotionAssets.guidePages[2]),
    ]

    /// onFinish 仅供外层扩展；订阅页决策走 finishedOnboarding 的 onChange（见视图头注释）。
    let onFinish: () -> Void
    @State private var index = 0
    @AppStorage("finishedOnboarding") private var finishedOnboarding = false

    public init(onFinish: @escaping () -> Void = {}) {
        self.onFinish = onFinish
    }

    private var page: Page { Self.pages[index] }

    public var body: some View {
        GeometryReader { geo in
            let bottomInset = geo.safeAreaInsets.bottom
            let fullH = geo.size.height + geo.safeAreaInsets.top + bottomInset
            let compact = fullH <= 700   // 审核 @media(max-height:700px)
            ZStack(alignment: .top) {
                GuardianTheme.background.ignoresSafeArea()
                // 整页动效背景（循环；减少动效 / 失败 / UI 测试回退静态备用图）
                MotionBackdrop(asset: page.motion, contentMode: .fit)
                    .ignoresSafeArea()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(page.title)
                    .accessibilityValue(page.message)
                    .accessibilityAddTraits(.isStaticText)
                    .accessibilityIdentifier("guide.title")
                // 应用层控件：底部页点 + 主按钮（安全区内，避让 Home 指示条）
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    walkBottom(compact: compact, bottomInset: bottomInset)
                }
                .padding(.horizontal, 24)
            }
            // 容器语义必须显式声明：ZStack 直接挂 .accessibilityIdentifier 会被系统
            // 合并成单一可达性元素（label 取自子按钮），把 guide.next 一起吞掉——
            // UI 测试看不到「下一步」按钮（2026-12-20 Task 47 模拟器实测）。
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("guide.root")
        }
    }

    // MARK: - 页点 + 主按钮（审核稿 .walk-bottom：左下页点 + 紫色实心胶囊白字 16px min-height 48）

    /// 页点（左下；激活 = 紫色宽胶囊 19×6）+ 主按钮（紫色实心胶囊白字 16px min-height 48）。
    /// 底边距 23 + bottomInset（异形屏避让 Home 指示条；R-48-17 既有断言 ≥ 57 不变）。
    private func walkBottom(compact: Bool, bottomInset: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                ForEach(Self.pages) { entry in
                    Capsule()
                        .fill(entry.id == index ? GuardianTheme.primary : Color(hex: "D5CAE8"))
                        .frame(width: entry.id == index ? 19 : 6, height: 6)
                }
            }
            .padding(.top, compact ? 8 : 14)
            .padding(.bottom, compact ? 10 : 15)
            Button(action: advance) {
                Text(page.buttonLabel)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 48)
                    .background(Capsule().fill(GuardianTheme.primary))
            }
            .accessibilityIdentifier("guide.next")
        }
        .padding(.bottom, 23 + bottomInset)
    }

    private func advance() {
        if index == Self.pages.count - 1 {
            finishedOnboarding = true   // App工厂 §8：引导完成态必须落 @AppStorage
            onFinish()
        } else {
            withAnimation(.easeInOut(duration: 0.22)) { index += 1 }
        }
    }
}
