import SwiftUI

/// 三屏引导（Task 27；文案逐字取原型 family.html 的 guide1–guide3）。
/// R-48-2 版式对齐原型审核稿（`.walkthrough` 三页，全部精确值取审核稿 CSS）：
///   guide1 拱顶照片卡（上圆角 100 / 下圆角 26，SE 高 35vh）+ 卡内左下胶囊 + 卡下浅底
///          左对齐文字区（眉题字距 .14em / 标题 ≤700=24px）+ 左下页点 + 紫色实心主按钮；
///   guide2 文字区在上 + 圆角 24 插画卡（flex:1）+ 卡内底部居中胶囊（pin outline）；
///   guide3 照片全出血到顶（下圆角左 55 / 右 15，SE 高 43%）+ 右下气泡 + 下方文字区。
/// 完成时写 @AppStorage("finishedOnboarding")（App工厂 §8：不要用 @State 代替 @AppStorage，
/// 否则每次冷启都走引导）；订阅页是否弹由壳层 RootView 的
/// onChange(of: finishedOnboarding) → BootFlow 决定（引导走完弹订阅页的逻辑不挪进本视图）。
public struct OnboardingFlow: View {
    public struct Page: Identifiable, Equatable {
        public let id: Int
        public let image: String
        public let kicker: String
        public let title: String
        public let message: String
        public let buttonLabel: String
    }

    /// imageset 名与 `Resources/Assets.xcassets` 的 GuideFamily/GuideLocation/GuideCare 对应
    /// （= spec.onboarding.guide_pages）。
    public static let pages: [Page] = [
        Page(id: 0, image: "GuideFamily", kicker: "FAMILY", title: "家人在身边",
             message: "与家人建立家庭组，分享日常关心", buttonLabel: "下一步"),
        Page(id: 1, image: "GuideLocation", kicker: "LOCATION", title: "位置有迹可循",
             message: "查看父母共享的位置和今日动态", buttonLabel: "下一步"),
        Page(id: 2, image: "GuideCare", kicker: "CARE", title: "有事及时联系",
             message: "发送问候，紧急时向家人求助", buttonLabel: "继续"),
    ]

    /// onFinish 仅供外层扩展；订阅页决策走 finishedOnboarding 的 onChange（见视图头注释）。
    let onFinish: () -> Void
    @State private var index = 0
    @AppStorage("finishedOnboarding") private var finishedOnboarding = false

    public init(onFinish: @escaping () -> Void = {}) {
        self.onFinish = onFinish
    }

    private var page: Page { Self.pages[index] }
    private var isLast: Bool { index == Self.pages.count - 1 }

    public var body: some View {
        // R-48-17：GeometryReader 不再忽略安全区——safeAreaInsets 读到真实插页
        //（此前挂在 GR 上的 .ignoresSafeArea() 让插页恒为 0，异形屏上内容顶进状态栏 /
        // Home 指示条）。与同包 RolePickerView / GuestHomeView / WaitHomeView 同款写法：
        // fullH = size.height + 上 + 下，审核稿的 vh 高度断言仍用全屏高。
        GeometryReader { geo in
            let topInset = geo.safeAreaInsets.top
            let bottomInset = geo.safeAreaInsets.bottom
            let fullH = geo.size.height + topInset + bottomInset
            let compact = fullH <= 700   // 审核 @media(max-height:700px)
            ZStack(alignment: .top) {
                GuardianTheme.background.ignoresSafeArea()
                Group {
                    switch index {
                    case 0: familyGuide(fullH: fullH, compact: compact,
                                        topInset: topInset, bottomInset: bottomInset)
                    case 1: locationGuide(compact: compact,
                                          topInset: topInset, bottomInset: bottomInset)
                    default: careGuide(fullH: fullH, compact: compact,
                                       topInset: topInset, bottomInset: bottomInset)
                    }
                }
                // 容器语义必须显式声明：ZStack 直接挂 .accessibilityIdentifier 会被系统
                // 合并成单一可达性元素（label 取自子按钮），把 guide.next 一起吞掉——
                // UI 测试看不到「下一步」按钮（2026-12-20 Task 47 模拟器实测）。
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("guide.root")
            }
        }
    }

    // MARK: - guide1 家人在身边（拱顶照片卡在上、文字在下）

    private func familyGuide(fullH: CGFloat, compact: Bool,
                             topInset: CGFloat, bottomInset: CGFloat) -> some View {
        // 审核 .family-photo：clamp(210px,45vh,350px)；≤700 断言 height:35vh;min-height:155px
        let photoH = compact ? max(fullH * 0.35, 155) : min(max(fullH * 0.45, 210), 350)
        // R-48-17：照片卡顶距屏幕上缘 max(24, 安全区上 + 4)——SE（安全区上 20）
        // = 24 与修复前逐像素一致；异形屏 = 安全区上 + 4。落到安全区坐标系需减 topInset。
        let photoTopFromScreenTop = max(24, topInset + 4)
        return VStack(alignment: .leading, spacing: 0) {
            photoCard(height: photoH, topRadius: 100, bottomRadius: 26, image: page.image)
                .padding(.top, photoTopFromScreenTop - topInset)
            walkCopy(compact: compact, topPadding: compact ? 12 : 20)
            Spacer(minLength: 8)
            walkBottom(compact: compact, bottomInset: bottomInset)
        }
        .padding(.horizontal, 24)
    }

    // MARK: - guide2 位置有迹可循（文字在上、插画卡 flex:1）

    private func locationGuide(compact: Bool, topInset: CGFloat, bottomInset: CGFloat) -> some View {
        // R-48-17：文字区顶距屏幕上缘 max(32, 安全区上 + 12)——SE = 32 与修复前逐像素一致；
        // 异形屏 = 安全区上 + 12。落到安全区坐标系需减 topInset。
        let copyTopFromScreenTop = max(32, topInset + 12)
        return VStack(alignment: .leading, spacing: 0) {
            walkCopy(compact: compact, topPadding: copyTopFromScreenTop - topInset)   // 原 padding-top 24 + .walk-copy 8px
                .padding(.bottom, 12)
            ZStack(alignment: .bottom) {
                // 布局锚固定提案尺寸（scaledToFill 图片经 background 填充，不撑开 ZStack）
                Color.clear
                capsuleChip(text: "查看家人的位置", icon: "IconPinOutline", iconSize: 17, font: 12)
                    .padding(.bottom, 16)   // .location-chip bottom:16，水平居中
            }
            .background(Image(page.image).resizable().scaledToFill().accessibilityHidden(true))
            .frame(maxWidth: .infinity)
            .frame(maxHeight: 430)   // .location-art flex:1 + max-height:430
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            Spacer(minLength: 0)   // 剩余空间留在插画卡与底部块之间（原型 walk-bottom margin-top:auto）
            walkBottom(compact: compact, bottomInset: bottomInset)
        }
        .padding(.horizontal, 24)
    }

    // MARK: - guide3 有事及时联系（照片全出血到顶、文字在下）

    private func careGuide(fullH: CGFloat, compact: Bool,
                           topInset: CGFloat, bottomInset: CGFloat) -> some View {
        // 审核 .care-art：54%（min 250 / max 430）；≤700 断言 43%（min 180）——口径不变
        let artH = compact ? max(fullH * 0.43, 180) : min(max(fullH * 0.54, 250), 430)
        return VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomTrailing) {
                Color.clear   // 布局锚固定提案尺寸（同 guide2）
                LinearGradient(
                    stops: [
                        .init(color: Color(red: 57 / 255, green: 38 / 255, blue: 66 / 255).opacity(0.22), location: 0),
                        .init(color: .clear, location: 0.25),
                        .init(color: Color(red: 72 / 255, green: 52 / 255, blue: 80 / 255).opacity(0.12), location: 1.0),
                    ],
                    startPoint: .top, endPoint: .bottom)
                capsuleChip(text: "收到一份问候", icon: "IconChatOutline", iconSize: 19, font: 13)
                    .padding(.trailing, 18)
                    .padding(.bottom, 22)   // .care-bubble right:18 bottom:22
            }
            .background(Image(page.image).resizable().scaledToFill().accessibilityHidden(true))
            .frame(maxWidth: .infinity)
            .frame(height: artH, alignment: .top)
            .clipShape(UnevenCornerShape(topRadius: 0, bottomRadius: 15, largeBottomRadius: 55))
            // R-48-17：照片按 .care-guide padding:0 的设计意图全出血到屏幕上缘——只把
            // 照片块向上延展 topInset（负 padding），文字区 / 页点 / 按钮留在安全区内。
            .padding(.top, -topInset)
            walkCopy(compact: compact, topPadding: compact ? 14 : 2)   // ≤700: .care-content 14px
                .padding(.horizontal, 24)   // .care-guide padding:0 只给照片；文字区随 walkthrough 内边距
            Spacer(minLength: 8)
            walkBottom(compact: compact, bottomInset: bottomInset)
                .padding(.horizontal, 24)
        }
    }

    // MARK: - 公共块（眉题 / 标题 / 副标题、页点 + 主按钮、照片胶囊）

    /// 文字区（.walk-copy：眉题 11px 字距 .14em #765CC4；标题 ≤700=24px 否则 27px #241F31；
    /// 正文 14px #585268）
    private func walkCopy(compact: Bool, topPadding: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(page.kicker)
                .font(.system(size: 11, weight: .medium))
                .kerning(1.54)   // letter-spacing .14em × 11px
                .foregroundColor(GuardianTheme.primary)
                .padding(.bottom, 8)
            Text(page.title)
                .font(.system(size: compact ? 24 : 27, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
                .accessibilityIdentifier("guide.title")
            Text(page.message)
                .font(.system(size: 14))
                .foregroundColor(GuardianTheme.textSecondary)
                .lineSpacing(3)
                .padding(.top, 9)
        }
        .padding(.horizontal, 2)
        .padding(.top, topPadding)
    }

    /// 页点（左下；激活 = 紫色宽胶囊 19×6）+ 主按钮（紫色实心胶囊白字 16px min-height 48）。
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

    /// 照片卡（审核稿 .family-photo.guide-photo：拱顶 100/26 + 轻遮罩 + 左下胶囊）
    private func photoCard(height: CGFloat, topRadius: CGFloat, bottomRadius: CGFloat,
                           image: String) -> some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear   // 布局锚固定提案尺寸（同 guide2/guide3）
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.58),
                    .init(color: Color(red: 75 / 255, green: 53 / 255, blue: 93 / 255).opacity(0.12), location: 1.0),
                ],
                startPoint: .top, endPoint: .bottom)
            capsuleChip(text: "家人在一起", icon: "IconHouseOutline", iconSize: 17, font: 12)
                .padding(.leading, 15)
                .padding(.bottom, 15)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        // 容器规则（R-48-17 新用例）：先 .contain 收拢再挂标识符。a11y 边界压在卡片几何上，
        // 照片背景挂到边界之外——scaledToFill 的溢出不污染容器 frame（否则新用例的
        // minY 断言读到的是背景图溢出后的界外坐标）。
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("guide.photoCard")
        .background(Image(image).resizable().scaledToFill().accessibilityHidden(true))
        // clipShape 必须挂在 background 之后：裁掉 scaledToFill 的溢出部分
        //（若挂在 background 前，溢出的照片会盖住照片卡下方的文字区——2026-12-21 SE 截图实证）
        .clipShape(UnevenCornerShape(topRadius: topRadius, bottomRadius: bottomRadius))
        .shadow(color: Color(hex: "80679D").opacity(0.14), radius: 14, x: 0, y: 14)
    }

    /// 照片内胶囊（.family-tag / .location-chip / .care-bubble 的 V2 统一口径：
    /// 白底 + #E1D8F2 描边 + #5C4891 500 字重 + 胶囊圆角）
    private func capsuleChip(text: String, icon: String, iconSize: CGFloat, font: CGFloat) -> some View {
        HStack(spacing: 7) {
            IconAsset(icon, size: iconSize)
            Text(text)
                .font(.system(size: font, weight: .medium))
        }
        .foregroundColor(GuardianTheme.textPurple)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Capsule().fill(Color.white))
        .overlay(Capsule().stroke(GuardianTheme.separator, lineWidth: 1))
        .shadow(color: Color(hex: "3A2E57").opacity(0.08), radius: 7, x: 0, y: 4)
    }

    private func advance() {
        if isLast {
            finishedOnboarding = true   // App工厂 §8：引导完成态必须落 @AppStorage
            onFinish()
        } else {
            withAnimation(.easeInOut(duration: 0.22)) { index += 1 }
        }
    }
}

// MARK: - 形状辅助

/// 上下不等圆角（审核稿 guide1 照片卡 100/100/26/26 拱顶卡、guide3 照片 0/0/55/15）。
/// iOS 16.0 兼容（UnevenRoundedRectangle 要 16.4）。
public struct UnevenCornerShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    /// 底部大圆角（guide3 左 55 / 右 15；传 0 = 与 bottomRadius 相同）
    var largeBottomRadius: CGFloat

    public init(topRadius: CGFloat, bottomRadius: CGFloat, largeBottomRadius: CGFloat = 0) {
        self.topRadius = topRadius
        self.bottomRadius = bottomRadius
        self.largeBottomRadius = largeBottomRadius
    }

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width, h = rect.height
        let tr = min(topRadius, w / 2, h / 2)
        let br = min(bottomRadius, w / 2, h / 2)
        let bl = min(largeBottomRadius > 0 ? largeBottomRadius : bottomRadius, w / 2, h / 2)
        path.move(to: CGPoint(x: tr, y: 0))
        path.addLine(to: CGPoint(x: w - tr, y: 0))
        path.addArc(center: CGPoint(x: w - tr, y: tr), radius: tr,
                    startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: w, y: h - br))
        path.addArc(center: CGPoint(x: w - br, y: h - br), radius: br,
                    startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: bl, y: h))
        path.addArc(center: CGPoint(x: bl, y: h - bl), radius: bl,
                    startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        path.addLine(to: CGPoint(x: 0, y: tr))
        path.addArc(center: CGPoint(x: tr, y: tr), radius: tr,
                    startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.closeSubpath()
        return path
    }
}
