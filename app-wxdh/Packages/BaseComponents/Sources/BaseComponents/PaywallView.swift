import Capabilities
import CoreKit
import StoreKit
import SwiftUI
import UIKit

// MARK: - 策略决策环境键（多策略商品映射：深层订阅页无需逐层传参）

private struct PaywallStrategyKey: EnvironmentKey {
    static let defaultValue: PaywallStrategyStore = .unconfigured
}

private struct WeeklyPlanDisplaysKey: EnvironmentKey {
    static let defaultValue: [String: WeeklyPlanDisplay] = [:]
}

private struct StrategySplitEnabledKey: EnvironmentKey {
    static let defaultValue = false
}

public extension EnvironmentValues {
    /// 订阅页策略决策存储（壳层注入；未注入 = .unconfigured，恒兜底）。
    var paywallStrategy: PaywallStrategyStore {
        get { self[PaywallStrategyKey.self] }
        set { self[PaywallStrategyKey.self] = newValue }
    }
    /// 周套餐展示定义（spec.weekly_plans 投影；key=套餐代号）。
    var weeklyPlanDisplays: [String: WeeklyPlanDisplay] {
        get { self[WeeklyPlanDisplaysKey.self] }
        set { self[WeeklyPlanDisplaysKey.self] = newValue }
    }
    /// 多策略分流是否启用（spec.weekly_plans 非空）。
    var strategySplitEnabled: Bool {
        get { self[StrategySplitEnabledKey.self] }
        set { self[StrategySplitEnabledKey.self] = newValue }
    }
}

/// 订阅页配置（说明书 monetization + brand 段注入）
public struct PaywallConfig {
    public let appName: String
    public let plusName: String
    public let welcome: String
    public let features: [String]
    /// 启动场景（01/03）主图下方四个圆形图标标签（R-075-02）；空 = 不显示图标行
    public let startupHighlights: [String]
    public let strategy: String       // 订阅策略：intro_price | free_trial
    public let introPrice: String     // 首期价（intro_price 策略用）
    public let trialDays: Int         // 免费试用天数（free_trial 策略用）
    public let renewPrice: String
    public let privacyURL: URL?
    public let termsURL: URL?
    /// 订阅名称（审核要求：应用内须明示自动续订订阅的名称；空则视图回退「{App名} {Plus名}」）
    public let subscriptionName: String
    /// 订阅页背景图（可选，Bundle 素材路径；设置后替换默认渐变卡片视觉区）
    public let backgroundImage: String?
    /// 挽留套餐（诱导页）：订阅页关闭后弹更低价半屏卡片
    public let retentionEnabled: Bool
    public let retentionPrice: String     // "¥1"
    public let retentionProductID: String
    public let buttonLabel: String        // 订阅主按钮文字（默认「立即解锁权益」）
    public let showPrivacy: Bool          // 显示「隐私政策」入口
    public let showTerms: Bool            // 显示「用户协议」入口
    public let showRestore: Bool          // 显示「恢复购买」
    public let privacyHTML: String?      // 内置协议正文（URL 未配置时的离线兜底）
    public let termsHTML: String?
    /// 终身会员（非消耗型买断）套餐：与周订阅并存时订阅页显示套餐选择
    public let lifetimeEnabled: Bool
    public let lifetimePrice: String      // "¥188"
    public let lifetimeProductID: String
    public let lifetimeName: String       // "终身会员"
    /// 默认选中套餐："weekly" | "lifetime"（lifetime 未启用时强制 weekly）
    public let defaultPlan: String

    public init(appName: String, plusName: String, welcome: String, features: [String],
                startupHighlights: [String] = [],
                strategy: String = "intro_price",
                introPrice: String, trialDays: Int = 0,
                renewPrice: String, privacyURL: URL?, termsURL: URL?,
                subscriptionName: String = "",
                backgroundImage: String? = nil,
                retentionEnabled: Bool = false, retentionPrice: String = "",
                retentionProductID: String = "",
                buttonLabel: String = "立即解锁权益",
                showPrivacy: Bool = true, showTerms: Bool = true, showRestore: Bool = true,
                privacyHTML: String? = nil, termsHTML: String? = nil,
                lifetimeEnabled: Bool = false, lifetimePrice: String = "",
                lifetimeProductID: String = "", lifetimeName: String = "终身会员",
                defaultPlan: String = "weekly") {
        self.appName = appName
        self.plusName = plusName
        self.welcome = welcome
        self.features = features
        self.startupHighlights = startupHighlights
        self.strategy = strategy
        self.introPrice = introPrice
        self.trialDays = trialDays
        self.renewPrice = renewPrice
        self.privacyURL = privacyURL
        self.termsURL = termsURL
        self.subscriptionName = subscriptionName
        self.backgroundImage = backgroundImage
        self.retentionEnabled = retentionEnabled
        self.retentionPrice = retentionPrice
        self.retentionProductID = retentionProductID
        self.buttonLabel = buttonLabel
        self.showPrivacy = showPrivacy
        self.showTerms = showTerms
        self.showRestore = showRestore
        self.privacyHTML = privacyHTML
        self.termsHTML = termsHTML
        self.lifetimeEnabled = lifetimeEnabled
        self.lifetimePrice = lifetimePrice
        self.lifetimeProductID = lifetimeProductID
        self.lifetimeName = lifetimeName
        self.defaultPlan = defaultPlan
    }
}

/// 订阅页套餐：周订阅（自动续费）/ 终身会员（一次性买断）
public enum PaywallPlan: String {
    case weekly
    case lifetime
}

/// 订阅页场景变体 —— 与需求「订阅四场景」一一对应（场景 = 变体 × 首期资格）：
/// - `startup`（启动场景）：场景 01（有首期资格）/ 03（无资格），只展示价格行，无方案选择，CTA「下一步」
/// - `unlock`（功能解锁 / 我的-会员卡）：场景 02 / 04，四卖点 + 两个方案框，默认选中周方案，CTA「继续」
///
/// 另有第三种页面形态与变体无关，由权益状态决定：
/// - 已生效（isPro）：标题「会员权益已生效」+ 权益卡，CTA「返回使用」
/// - 资格未确认（introOfferState == .unknown）：不展示首期价、不按新人处理，CTA 禁用 + 「重新检查」
public enum PaywallVariant {
    case startup
    case unlock
}

/// 订阅页当前形态（需求 03：有效权益→业务；权益或资格 unknown→核验/恢复/重试，不按新人）
private enum PaywallPhase {
    case offer        // 可购买：按变体展示价格行或方案选择
    case active       // 权益已生效
    case verifying    // 会员/资格核实中
}

/// 订阅页 —— 结构对齐 v0.37 原型（公路场景）：
/// 顶部整幅公路主图渐隐进 #fbfcfc 底色 → 标题 →（权益清单）→（方案行）→ 主按钮 → 同意条款。
/// 关闭/恢复购买为顶部半透明胶囊（软付费墙），主按钮静态青绿渐变。
public struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    let config: PaywallConfig
    let theme: any ThemeService
    let pay: any PayService
    /// 埋点（可选）：paywall_view / plan_select / purchase_result / restore_result
    let analytics: (any AnalyticsService)?
    /// 关闭回调（开机引导场景由外层接管；nil 时走 dismiss）
    let onClose: (() -> Void)?
    /// 场景变体（决定展示价格行还是方案选择）
    let variant: PaywallVariant

    @State private var purchasing = false
    @State private var restoring = false
    @State private var checking = false            // 「重新检查」进行中
    /// 进入页面后重新核验得到的首期资格。
    /// 本视图以 `any PayService` 传入（非被观察对象），且 AnyPayService 不转发 objectWillChange，
    /// StoreKit 商品异步到货后不会自动重绘；把解析结果落到 @State 才能从「正在确认会员方案」刷新为可购买。
    @State private var resolvedEligibility: IntroOfferState?
    @State private var inlineError: String?        // 行内错误（购买失败 / 未勾选同意）
    @State private var restoreMessage: String?     // 恢复购买结果提示（nil=不显示）
    @State private var purchaseSuccess = false     // 购买成功提示
    /// 诊断模式：购买链路快照（非 nil 时弹 alert 展示，截图用）
    @State private var diagText: String?
    @State private var legalDoc: LegalKind?        // 协议弹窗
    @State private var plan: PaywallPlan           // 当前选中方案
    /// 我已阅读并同意隐私政策及会员协议（原型默认勾选，可取消）
    @State private var consent = true
    /// 周套餐展示定义（分流启用时由环境注入；key=套餐代号，value=展示定义）
    @Environment(\.weeklyPlanDisplays) private var envWeeklyPlans
    /// 多策略分流是否启用（环境注入）
    @Environment(\.strategySplitEnabled) private var envSplitEnabled

    // 决策冻结（终审 I-1：首显冻结决策与 StoreKit 价格，防渲染中途热切换）
    @Environment(\.paywallStrategy) private var strategyStore
    @State private var frozenDecision: StrategyDecision?
    @State private var freezeApplied = false
    /// 首显冻结流程同步防重入门（等待是异步的，onAppear 重复触发不得并发进入）
    @State private var freezeStarted = false
    /// 【I-2】冻结时锁定的展示商品 ID + 该商品 StoreKit 价格快照：
    /// 展示价与扣款商品都绑定冻结决策，不随 sink 切 active 漂移（防「展示 B 价扣 A 款」）。
    @State private var frozenProductID: String?
    @State private var frozenIntroPrice: String?
    @State private var frozenRenewPrice: String?

    public init(config: PaywallConfig, variant: PaywallVariant = .unlock,
                theme: any ThemeService, pay: any PayService,
                analytics: (any AnalyticsService)? = nil,
                onClose: (() -> Void)? = nil,
                preferredPlan: PaywallPlan? = nil) {
        self.config = config
        self.variant = variant
        self.theme = theme
        self.pay = pay
        self.analytics = analytics
        self.onClose = onClose
        // 选中优先级：调用方指定（会员入口=终身）> spec defaultPlan > 周方案兜底。
        // 指定方案未启用（如终身未配商品）时自然回退周方案。
        if let preferredPlan {
            let usable = preferredPlan == .lifetime
                ? config.lifetimeEnabled && !config.lifetimeProductID.isEmpty
                : true
            _plan = State(initialValue: usable ? preferredPlan : .weekly)
            return
        }
        // 需求 03/A02：解锁场景默认选中周方案（终身为可选项）；未配终身商品时自然回退周方案
        let wantsLifetime = config.defaultPlan == "lifetime"
            && config.lifetimeEnabled && !config.lifetimeProductID.isEmpty
        _plan = State(initialValue: wantsLifetime ? .lifetime : .weekly)
    }

    // MARK: - 取色（v0.37 公路场景青绿主题，原型 paywall-highway 体系）

    private enum Ink {
        static let page = Color(hex: "FBFCFC")          // 页面底色（原型 #fbfcfc）
        static let title = Color(hex: "0C403E")          // 标题/正文主色（原型 .paywall-panel color）
        static let body = Color(hex: "0C403E")
        static let soft = Color(hex: "20534D")           // 亮点副文案（原型 .paywall-benefit-copy>span）
        static let consent = Color(hex: "182B36")        // 同意条款文字（原型 .paywall-consent）
        static let link = Color(hex: "007B64")           // 协议链接（原型 .paywall-consent button）
        static let border = Color(hex: "A2B7B6")         // 方案卡描边（原型 1.5px #a2b7b6）
        static let borderStrong = Color(hex: "009B79")   // 选中描边/单选点（原型 .selected #009b79）
        static let accent = Color(hex: "009B79")         // 勾选图标（原型 .paywall-benefits svg）
        static let danger = Color(hex: "A64036")
        /// 主按钮青绿渐变（原型 --subscription-cta-fill: 106deg #0ba37d → #007a67）
        static let ctaGradient = [Color(hex: "0BA37D"), Color(hex: "007A67")]
        static let ctaDisabled = Color(hex: "83A89F")    // 禁用底色（原型 :disabled #83a89f）
    }

    public var body: some View {
        ZStack(alignment: .top) {
            backdrop
            // 内容贴底排布：主视觉在上方吸收多余空间，面板与底部按钮始终挨在屏幕底。
            // 这里不能用 ScrollView 包 Spacer —— ScrollView 提议 nil 高度，Spacer 不撑开，
            // 短内容（启动场景）会整体悬空、底部留白。字号全部为固定 pt，不会因动态字号溢出。
            GeometryReader { geo in
                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: 0)
                    panel
                    footer
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            }
        }
        .alert("购买成功", isPresented: $purchaseSuccess) {
            Button("好") { closePaywall() }
        } message: {
            Text("已解锁全部高级功能，感谢支持")
        }
        .alert("恢复购买",
               isPresented: Binding(get: { restoreMessage != nil },
                                    set: { if !$0 { restoreMessage = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(restoreMessage ?? "")
        }
        .sheet(item: $legalDoc) { kind in
            // 合规功能链接：优先在线政策页（SFSafariViewController 应用内浏览），
            // spec 未配置真实 URL 时回退打包的 HTML 正文离线浏览
            LegalDocSheet(kind: kind,
                          url: kind == .privacy ? config.privacyURL : config.termsURL,
                          html: kind == .privacy ? config.privacyHTML : config.termsHTML)
        }
        .alert("购买诊断", isPresented: Binding(get: { diagText != nil },
                                                set: { if !$0 { diagText = nil } })) {
            Button("复制") {
                UIPasteboard.general.string = diagText
                diagText = nil
            }
            Button("关闭", role: .cancel) { diagText = nil }
        } message: {
            Text(diagText ?? "")
        }
        .onAppear {
            // 冻结决策与曝光埋点：只在本视图生命周期首显时执行（重建视图才用新决策）；
            // freezeStarted 同步防重入门挡住 onAppear 的重复触发（等待是异步的）
            Task { await freezeDecisionOnFirstAppear() }
            analytics?.track("paywall_view", ["scenario": scenarioID,
                                              "plan": plan.rawValue,
                                              "eligibility": eligibility.rawValue,
                                              "source": variant == .startup ? "onboarding" : "gate"])
        }
        // 【D1·1117 复盘移植】兜底→真实单向升级：决策链晚于首显 2s 窗落地且用户
        // 还在本页 → 价格当场翻到真实套餐（如 5.8 → 0 元试用，与广告锚点一致），
        // 不再「5.8 看到关页」。I-1 红线只放开这一向（真实→真实仍禁止热切换）。
        .onReceive(strategyStore.$decision) { incoming in
            guard freezeApplied,
                  PaywallPlanCopyResolver.shouldUpgradeFrozenDecision(frozen: frozenDecision,
                                                                      incoming: incoming),
                  !purchasing, !restoring, !purchaseSuccess, legalDoc == nil
            else { return }
            frozenDecision = incoming
            // 冻结决策与 StoreKit 价格快照同刻重建 → weeklyPurchaseTarget 随之切换，
            // 展示=扣款（I-2 不破）；重试卡在场也可升（重试按升级后目标下单）
            Task { await pay.reloadProducts() }
            applyFrozenPriceSnapshot()
            strategyStore.noteUpgraded()
        }
        // 【v0.37】主按钮动画全部移除（原型 .paywall-cta animation:none、box-shadow:none）：
        // 呼吸与扫光仅 v0.34 前原型口径，公路场景为静态按钮
        .onChange(of: plan) { newValue in
            analytics?.track("plan_select", ["scenario": scenarioID, "plan": newValue.rawValue])
        }
        .task {
            // 商品/资格可能在启动时尚未就绪（StoreKit 异步、无沙盒账号、网络抖动）：
            // 进页面主动重拉一次商品并重判资格，完成后由 resolvedEligibility 触发重绘。
            await resolveEligibility()
            #if DEBUG
            // 联调：PAY_DEBUG_AUTO_CTA=1（或 UserDefaults debug.autoCTA=1）→ 进页 1.5s 后
            // 自动点一次购买 CTA（模拟首装首次点击，免手动操作；仅 DEBUG）。
            if ProcessInfo.processInfo.environment["PAY_DEBUG_AUTO_CTA"] == "1"
                || UserDefaults.standard.bool(forKey: "debug.autoCTA") {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                Log.info("[Paywall] DEBUG 自动触发 CTA")
                ctaTapped()
            }
            #endif
        }
    }

    // MARK: - 背景（整屏主视觉 + 底部压成底色）

    /// 主视觉高度占屏比（收敛点按 874pt 屏实测标定）：
    /// - startup：白色收敛到权益图标带下边缘（带底 ≈0.76 屏高）→ 图框 0.72 实测白全点 0.755 ✓
    /// - unlock：白色收敛到标题字顶上 ~2pt（字顶 ≈0.539、frame 顶 ≈0.532）→ 图框 0.530
    ///   实测 0.521 时白全点距字顶 18pt 偏高，再延 0.009 屏高 ≈ 8pt 贴近
    /// 图框只是背景层，面板（图标带/标题/按钮）作为前景叠在其上，延伸部分垫底不挤布局。
    private var sceneHeightRatio: CGFloat {
        variant == .startup ? 0.72 : 0.530
    }

    /// 【v0.37】公路场景渐变：只在主图区域内完成（原型 scene::after inset:0）——
    /// 顶部深蓝压暗 22% 内淡出；白色自下而上渐显、场景底边全白，把图片下缘
    /// 无缝压进页面底色 #fbfcfc。
    /// startup 白起 0.78（≈屏 0.56，图标带顶上方一点）：照片透过玻璃卡可见，
    /// 卡下半随渐变磨砂，卡下缘全白；unlock 白起 0.86（原型同款斜率）。
    private var greenWash: LinearGradient {
        let whiteStart: CGFloat = variant == .startup ? 0.78 : 0.86
        return LinearGradient(stops: [
            .init(color: Color(hex: "244663").opacity(0.34), location: 0),
            .init(color: Color(hex: "547EAA").opacity(0), location: 0.21),
            .init(color: Color(hex: "FBFCFC").opacity(0), location: whiteStart),
            .init(color: Color(hex: "FBFCFC"), location: 1),
        ], startPoint: .top, endPoint: .bottom)
    }

    private var backdrop: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                // 页面底色（原型 .paywall-v18.paywall-highway background: #fbfcfc）
                Ink.page
                if let bg = config.backgroundImage {
                    // 顶部对齐、按场景裁高；渐变层与图片同框叠加（对齐原型 scene::after），
                    // 白色在场景底边完成过渡，页面其余部分保持底色
                    AssetMedia(path: bg, contentMode: .fill)
                        .frame(width: geo.size.width,
                               height: geo.size.height * sceneHeightRatio,
                               alignment: .top)
                        .clipped()
                        .overlay {
                            greenWash
                            // 顶部压暗，保证白色关闭按钮在亮图上可读
                            LinearGradient(colors: [.black.opacity(0.16), .clear],
                                           startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.3))
                        }
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            }
        }
        .ignoresSafeArea()
    }

    // MARK: - 顶部工具条（关闭 + 恢复购买）
    // 【v0.37】两枚 33pt 半透明胶囊（原型 .paywall-top button：33px 高、
    // #13372f61 底 + 白描边 1px + 白字 13px；startup 场景 padding 10/17）

    private var topBar: some View {
        HStack {
            Button { closePaywall() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 33, height: 33)
                    .background(Color(hex: "13372F").opacity(0.38), in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.23), lineWidth: 1))
            }
            .disabled(purchasing || restoring)
            .accessibilityLabel("关闭订阅页")

            Spacer(minLength: 0)

            if config.showRestore {
                Button { restoreTapped() } label: {
                    HStack(spacing: 5) {
                        if restoring {
                            ProgressView().tint(.white).scaleEffect(0.7)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        Text("恢复购买").font(.system(size: 13))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 33)
                    .background(Color(hex: "13372F").opacity(0.38), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.23), lineWidth: 1))
                    // 无重投影：原型胶囊自带轻描边即可压住亮图
                }
                .disabled(purchasing || restoring)
            }
        }
        .padding(.horizontal, 17)
        .padding(.top, 10)
    }

    // MARK: - 内容面板（标题 → 权益卡 / 价格行 / 权益 + 方案）

    private var panel: some View {
        VStack(spacing: 0) {
            // 【v0.37】启动单套餐：权益图标卡片仍在标题上方（原型
            // paywall-single-scene → paywall-single-highlights → h1 顺序）
            if showsStartupHighlightBand {
                startupHighlightBand
            }
            VStack(spacing: 0) {
                Text(phase == .active ? "会员权益已生效" : config.welcome)
                    .font(.system(size: 26, weight: .heavy))
                    .foregroundStyle(Ink.title)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, variant == .startup ? 10 : 13)

                switch phase {
                case .active:
                    activeCard
                case .verifying:
                    verifyingCard
                case .offer:
                    if variant == .startup {
                        startupPriceLine
                            .padding(.top, 4)
                            .padding(.bottom, 6)
                    } else {
                        benefitsList
                        plansBlock
                    }
                }
            }
            // 【v0.37】标题区与页面同底色 #fbfcfc（原型 panel 无独立渐变背景，
            // 由背景渐变层自然过渡到白），去掉旧单层浅绿渐变
            .padding(.horizontal, showsStartupHighlightBand ? -24 : 0)
        }
        .padding(.horizontal, 24)
        .padding(.top, 4)
        .readableContentWidth()
    }

    /// 启动单套餐是否显示权益图标带（可购买形态且已配置标签）
    private var showsStartupHighlightBand: Bool {
        variant == .startup && phase == .offer && !config.startupHighlights.isEmpty
    }

    // MARK: - 启动场景权益图标带（v0.37 原型 paywall-single-highlights 对齐）

    /// 图标卡片配色（原型 .paywall-highway .paywall-single-highlights /
    /// .paywall-highlight-icon：蓝灰渐变底 + 白描边 + 蓝光内外辉光）
    private enum HighlightInk {
        static let iconStroke = Color(hex: "B7CDE0")
        static let iconFill = Color(hex: "819CB3").opacity(0.28)
        static let label = Color.white
        static let divider = Color(hex: "EDF7FF").opacity(0.62)
        /// 卡片蓝灰渐变底（原型 135deg #6485a293 → #526d8496）
        static let cardGradient: [Color] = [Color(hex: "6485A2").opacity(0.58), Color(hex: "526D84").opacity(0.59)]
    }

    /// 四个 SF Symbol 对应原型四个线性图标（AR 纸飞机/卫星连线/路线/罗盘）
    private var highlightSymbols: [String] {
        ["paperplane.fill", "location.north.line.fill", "point.topleft.down.curvedto.point.bottomright.up.fill", "circle.dashed"]
    }

    /// 主图下方的权益图标卡片：圆角 22 蓝灰渐变 + 白描边 + 内外蓝光，
    /// 独立浮在主图上（不再全宽通底），宽度随内容收缩居中。
    private var startupHighlightBand: some View {
        startupHighlightIcons
            .padding(.vertical, 9)
            .background {
                RoundedRectangle(cornerRadius: 22)
                    .fill(LinearGradient(colors: HighlightInk.cardGradient,
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(RoundedRectangle(cornerRadius: 22)
                        .strokeBorder(Color(hex: "E6F5FF"), lineWidth: 1))
                    // 原型 box-shadow: inset 0 0 7px #beddffb0, 0 0 10px #67b9ff9c
                    .shadow(color: Color(hex: "67B9FF").opacity(0.6), radius: 10)
            }
            .padding(.horizontal, -17)      // 卡片比标题区略宽（原型 scene padding 7px）
            .padding(.bottom, 12)
    }

    private var startupHighlightIcons: some View {
        HStack(spacing: 0) {
            ForEach(Array(config.startupHighlights.enumerated()), id: \.offset) { index, title in
                VStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(HighlightInk.iconFill)
                            .overlay(Circle().strokeBorder(HighlightInk.iconStroke, lineWidth: 1.4))
                            .frame(width: 42, height: 42)
                        Image(systemName: highlightSymbols[min(index, highlightSymbols.count - 1)])
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(HighlightInk.label)
                    }
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(HighlightInk.label)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity)
                .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                // 相邻图标之间的细分隔线（原型 li+li:before：#edf7ff9e，上 8 下 1）
                .overlay(alignment: .leading) {
                    if index > 0 {
                        Rectangle()
                            .fill(HighlightInk.divider)
                            .frame(width: 1)
                            .padding(.top, 8)
                            .padding(.bottom, 1)
                    }
                }
            }
        }
    }

    /// 已生效权益卡：crown + 会员名 + 已解锁范围 + 续费/买断说明
    private var activeCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "crown.fill")
                .font(.system(size: 32))
                .foregroundStyle(Ink.accent)
            Text(pay.ownsLifetime ? config.lifetimeName : subscriptionDisplayName)
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(Ink.title)
            // 【R-075-01】订阅相关功能名称使用「指南针」
            Text("导航、指南针、海拔与天气预报已解锁")
                .font(.system(size: 14))
                .foregroundStyle(Ink.body)
                .multilineTextAlignment(.center)
            Text(pay.ownsLifetime ? "一次购买，无需自动续费" : "订阅管理请前往 Apple 账户订阅设置")
                .font(.system(size: 12))
                .foregroundStyle(Ink.soft)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .padding(.horizontal, 16)
        .background(Color.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16).strokeBorder(Ink.border, lineWidth: 1)
        }
        .padding(.bottom, 10)
    }

    /// 资格未确认：不展示首期价、不按新人处理，提供「重新检查」
    private var verifyingCard: some View {
        VStack(spacing: 9) {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 30))
                .foregroundStyle(Ink.accent)
            Text(checking ? "正在核实会员与优惠资格" : "正在确认会员方案")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Ink.title)
            Text(checking ? "正在重新获取商品与优惠信息。"
                          : "暂时无法获取商品信息，请检查网络或 Apple 账户后重试。")
                .font(.system(size: 13))
                .foregroundStyle(Ink.soft)
                .multilineTextAlignment(.center)
            Button { recheck() } label: {
                Text(checking ? "正在检查…" : "重新检查")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Ink.accent)
                    .padding(.horizontal, 18)
                    .frame(height: 36)
                    .overlay { Capsule().strokeBorder(Ink.accent, lineWidth: 1) }
            }
            .buttonStyle(.plain)
            .disabled(checking || purchasing || restoring)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .padding(.horizontal, 16)
        .background(Color.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16).strokeBorder(Ink.border, lineWidth: 1)
        }
        .padding(.bottom, 10)
    }

    /// 四卖点（R-075-03：整体水平居中，行内左对齐；「·」前关键词粗体、后亮点常规）
    private var benefitsList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(config.features.enumerated()), id: \.offset) { _, feature in
                HStack(spacing: 8) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Ink.accent)
                    // 「·」前关键词粗体（原型 b）、后段亮点常规色 #20534d
                    benefitAttributedText(feature)
                        .font(.system(size: 14))
                        .foregroundStyle(Ink.body)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 24)
            }
        }
        // 整体水平居中：以最长行为宽度收缩居中，行内仍左对齐（原型 .paywall-benefits-copy）
        .fixedSize(horizontal: true, vertical: false)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 3)
        .padding(.bottom, 10)
    }

    /// 卖点行富文本：「关键词 · 亮点」→ 关键词加粗 + 分隔符 + 亮点常规色
    private func benefitAttributedText(_ feature: String) -> Text {
        guard let dotIndex = feature.firstIndex(of: "·") else {
            return Text(feature).fontWeight(.semibold)
        }
        let keyword = feature[..<dotIndex].trimmingCharacters(in: .whitespaces)
        let rest = feature[feature.index(after: dotIndex)...].trimmingCharacters(in: .whitespaces)
        let keywordText = Text(keyword).fontWeight(.bold)
        let highlightText = Text(" · \(rest)")
            .fontWeight(.regular)
            .foregroundColor(Ink.soft)
        // SwiftUI Text 拼接：后者样式不污染前者
        return keywordText + highlightText
    }

    /// 方案框（68pt 高，默认周方案）
    private var plansBlock: some View {
        VStack(spacing: 7) {
            planRow(.weekly)
            if lifetimeAvailable { planRow(.lifetime) }
        }
    }

    /// 启动场景的价格行（场景 01/03）。
    /// 【v0.37】原型 .paywall-start-price：15px、#141c21、margin-top 12。
    /// 【R-075-02/05】01 与 03 显示相同版式和文字：统一价文案以 B 策略的新人优惠为展示口径
    /// 「新人优惠首周￥5.8，之后￥58/周」（原型 48 为笔误，2026-12-08 用户确认实际口径 58）；
    /// 省略单价下附加说明。
    /// 展示口径与真实扣款相互独立：实际购买按可用策略、StoreKit 商品与用户资格核验，
    /// 无资格按正式金额（StoreKit 自动跳过首期优惠），发起购买前由系统支付面板展示实付金额。
    /// 分流模式保留既有规则：A 试用套餐仍显示试用文案（D1 升级链路不变），C/D 按生效套餐价。
    private var startupPriceLine: Text {
        let size: CGFloat = 15
        let ink = Color(hex: "141C21")  // 原型 .paywall-start-price color

        // 生效价格：分流模式取决策套餐（A 试用 / B 5.8 / C 8 / D 1.8）；否则全局配置
        let isTrial: Bool
        let introDigitsForLine: String
        let renewForLine: String
        if envSplitEnabled, let activePlan {
            isTrial = activePlan.isTrial
            introDigitsForLine = activePlan.isTrial
                ? "\(activePlan.trialDays)"
                : PaywallPlanCopyResolver.yuan(activePlan.intro)
            // 【I-2】冻结快照优先（未加载时回退 spec 配置价），不读实时 active
            renewForLine = PaywallPlanCopyResolver.isZeroPrice(frozenRenewPrice)
                ? "¥\(PaywallPlanCopyResolver.yuan(activePlan.renew))"
                : frozenRenewPrice!
        } else if config.strategy == "free_trial" {
            isTrial = true
            introDigitsForLine = "\(config.trialDays)"
            renewForLine = renewPrice
        } else {
            isTrial = false
            introDigitsForLine = introDigits
            renewForLine = renewPrice
        }

        // A 试用套餐（分流生效时）：保持试用文案口径
        if isTrial {
            return Text("新用户特惠免费试用\(introDigitsForLine)天，之后\(renewForLine)/周")
                .font(.system(size: size))
                .foregroundColor(ink)
        }
        // 统一口径（01 有资格 / 03 无资格同文案；资格差异只影响真实扣款）
        return Text("新人优惠首周￥\(introDigitsForLine)，之后\(renewForLine)/周")
            .font(.system(size: size))
            .foregroundColor(ink)
    }

    /// 方案行（v0.37：51pt 高、描边 1.5/选中 2pt #009b79、价格大字 23px）
    private func planRow(_ target: PaywallPlan) -> some View {
        let selected = plan == target
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) { plan = target }
        } label: {
            HStack(spacing: 11) {
                ZStack {
                    Circle()
                        .strokeBorder(selected ? Ink.borderStrong : Color(hex: "C3CCDA"),
                                      lineWidth: 1.5)
                        .frame(width: 20, height: 20)
                    if selected {
                        Circle().fill(Ink.borderStrong).frame(width: 20, height: 20)
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(planTitle(target))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Ink.title)
                    Text(planSubtitle(target))
                        .font(.system(size: 12))
                        .foregroundStyle(Ink.soft)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                Spacer(minLength: 8)

                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(planPrice(target))
                        .font(.system(size: 23, weight: .bold))
                    if let unit = planPriceUnit(target) {
                        Text(unit).font(.system(size: 12, weight: .medium))
                    }
                }
                .foregroundStyle(Ink.title)
            }
            .padding(.horizontal, 12)
            .frame(height: 51)
            .frame(maxWidth: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 13)
                    .fill(Color.white.opacity(0.001))
                    .overlay(RoundedRectangle(cornerRadius: 13)
                        .strokeBorder(selected ? Ink.borderStrong : Ink.border,
                                      lineWidth: selected ? 2 : 1.5))
            }
            // 【2026-12-30】整卡可点：此前 background 只有 strokeBorder（内部透明），
            // Button 的命中区域只覆盖 radiobox/文字/价格等有像素的子视图，卡片空白处
            // 点不动——表现为"只有点 radiobox 才能切换"。contentShape 把整张卡片
            //（含 padding）定义为命中区域，不依赖子视图像素。
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(planTitle(target))，\(planPrice(target))")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    // MARK: - 底部（行内错误 + 主按钮 + 同意条款）

    private var footer: some View {
        VStack(spacing: 6) {
            if let inlineError {
                Text(inlineError)
                    .font(.system(size: 13))
                    .foregroundStyle(Ink.danger)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 4)
            }

            Button { ctaTapped() } label: {
                HStack(spacing: 8) {
                    if purchasing {
                        ProgressView().tint(.white)
                        Text(restoring ? "正在恢复…" : "正在处理…")
                    } else {
                        Text(ctaLabel)
                    }
                }
                .font(.system(size: 23, weight: .bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                // 【v0.37】两场景统一：53pt 高、青绿渐变 106deg #0ba37d → #007a67
                // （原型 .paywall-highway .paywall-cta，字重 750 ≈ bold）
                .frame(height: 53)
                .background {
                    LinearGradient(colors: ctaEnabled ? Ink.ctaGradient
                                                     : [Ink.ctaDisabled, Ink.ctaDisabled],
                                   startPoint: .leading, endPoint: .trailing)
                }
                .clipShape(Capsule())
            }
            .disabled(!ctaEnabled || purchasing)

            if phase != .active {
                consentRow
                    // 按钮与同意条款的行距（footer spacing 6 之外再加 6pt）
                    .padding(.top, 6)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 24)
        .readableContentWidth()
    }

    private var consentRow: some View {
        HStack(spacing: 5) {
            Button { consent.toggle() } label: {
                Image(systemName: consent ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14))
                    .foregroundStyle(consent ? Color(hex: "009578") : Color(hex: "9AA6A6"))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("同意隐私政策及会员协议")
            .accessibilityAddTraits(consent ? [.isSelected] : [])

            Text("我已阅读并同意")
                .font(.system(size: 13))
                .foregroundStyle(Ink.consent)

            if config.showPrivacy && hasLegalContent(url: config.privacyURL, html: config.privacyHTML) {
                Button("隐私政策") { openLegal(.privacy, url: config.privacyURL, html: config.privacyHTML) }
                    .font(.system(size: 13))
                    .foregroundStyle(Ink.link)
            }

            Text("及")
                .font(.system(size: 13))
                .foregroundStyle(Ink.consent)

            if config.showTerms && hasLegalContent(url: config.termsURL, html: config.termsHTML) {
                Button("会员协议") { openLegal(.terms, url: config.termsURL, html: config.termsHTML) }
                    .font(.system(size: 13))
                    .foregroundStyle(Ink.link)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 2)
    }

    // MARK: - 状态

    /// 页面形态：已生效 → 权益卡；资格未知 → 核实卡；否则可购买
    private var phase: PaywallPhase {
        if pay.isPro { return .active }
        return eligibility == .unknown ? .verifying : .offer
    }

    /// 首期资格（DEBUG 可用 PAY_DEBUG_ELIGIBILITY=available|unavailable|unknown 固定，便于四场景截图）
    private var eligibility: IntroOfferState {
        #if DEBUG
        // UserDefaults(debug.payEligibility=...) 兜底——沙盒 shell 下 SIMCTL_CHILD_* env 注入不稳定
        let raw = ProcessInfo.processInfo.environment["PAY_DEBUG_ELIGIBILITY"]
            ?? UserDefaults.standard.string(forKey: "debug.payEligibility")
        if let raw, let forced = IntroOfferState(rawValue: raw) {
            return forced
        }
        #endif
        return resolvedEligibility ?? pay.introOfferState
    }

    /// 场景编号 01–04（埋点用，与需求订阅四场景一致）
    private var scenarioID: String {
        switch (variant, introAvailable) {
        case (.startup, true): return "01"
        case (.unlock, true): return "02"
        case (.startup, false): return "03"
        case (.unlock, false): return "04"
        }
    }

    /// CTA 是否可点：核实中不可购买；购买/恢复进行中不可点
    private var ctaEnabled: Bool {
        phase != .verifying
    }

    // MARK: - 策略决策（冻结后的生效值）

    /// 【兜底价格口径 2026-12-15】首显冻结前有界等待决策就绪。
    /// 订阅页兜底价格由后台说了算（default_plan 配置下发）：后台配 D 时，冷启订阅页
    /// 首显即按 D 价展示，不再「先渲染 spec 本地兜底 B、晚到的兜底决策因 isFallback
    /// 不触发升级」。等待有界（≤1.2s）——启动链路在归因完成后已在拉兜底配置接口，
    /// 这里只是赶在冻结前等它落地；网络快不拖慢首显，网络慢也不悬空（超时按本地底牌）。
    private func freezeDecisionOnFirstAppear() async {
        guard !freezeApplied, !freezeStarted else { return }
        freezeStarted = true
        // 兜底价格口径：首显先等决策就绪（真实决策或后台配置的兜底套餐，≤1.2s），
        // 拿到后台口径再冻结价格；spec 本地底牌只是后台配置从未拉到时的最终兜底。
        if envSplitEnabled, strategyStore.decision == nil {
            _ = await strategyStore.waitForDecision(timeout: 1.2)
        }
        frozenDecision = strategyStore.decision
        applyFrozenPriceSnapshot()
        freezeApplied = true
        strategyStore.noteShown()
    }

    /// 【I-2】按冻结决策的 productId 同步锁定展示商品与价格快照。
    /// 用决策里的 productId 而非实时 active——active 由 sink 驱动、购买中也可能被切走，
    /// 用它取价会让「展示价」与「实际扣款商品」分叉。商品尚未加载时快照为 nil，
    /// resolver 自动回退 spec 配置价（与商品价一致），不影响正确性。
    private func applyFrozenPriceSnapshot() {
        // 用 frozenDecision 而非 effectiveDecision：两个调用点都已先写入 frozenDecision，
        // 直接读它可避免依赖 freezeApplied 的先后（onAppear 里 freezeApplied 还是 false）。
        guard envSplitEnabled, let d = frozenDecision else {
            frozenProductID = nil
            frozenIntroPrice = nil
            frozenRenewPrice = nil
            return
        }
        // d.productId 已经过 PaywallStrategyStore 的 spec 商品集校验，是合法周商品 ID。
        frozenProductID = d.productId
        let prices = pay.displayPrices(forProductID: d.productId)
        frozenIntroPrice = prices.intro
        frozenRenewPrice = prices.renew
    }

    /// 生效决策：冻结已施加后只认冻结值（防热切换）；展示套餐据此解析。
    private var effectiveDecision: StrategyDecision? {
        PaywallPlanCopyResolver.effectiveDecision(frozen: frozenDecision,
                                                  freezeApplied: freezeApplied,
                                                  live: strategyStore.decision)
    }

    /// 展示中的周套餐（分流启用且有决策时非 nil；否则 nil = 全局口径）。
    private var activePlan: WeeklyPlanDisplay? {
        guard envSplitEnabled, let d = effectiveDecision,
              let p = envWeeklyPlans.first(where: { $0.value.productID == d.productId })?.value else {
            return nil
        }
        return p
    }

    /// 服务端下发文案（决策在场时；无资格用户不吃 cardTitle/cardDesc——resolver 内处理）。
    private var serverCopy: TianxuPaywallCopy? {
        envSplitEnabled ? effectiveDecision?.copy : nil
    }

    /// 周卡文案（三级兜底解析结果；解锁场景周方案行与启动场景价格行共用）。
    private var weeklyCopy: PaywallPlanCopy {
        PaywallPlanCopyResolver.resolve(plan: activePlan,
                                        serverCopy: serverCopy,
                                        eligible: introAvailable,
                                        // 【I-2】用冻结商品的价格快照，不读实时 active（防展示价漂移）
                                        storeKitIntro: frozenIntroPrice,
                                        storeKitRenew: frozenRenewPrice,
                                        fallbackIntro: config.introPrice,
                                        fallbackRenew: config.renewPrice)
    }

    // MARK: - 文案与价格

    /// 终身方案是否可用（开关打开 + 商品 ID 已配）
    private var lifetimeAvailable: Bool {
        config.lifetimeEnabled && !config.lifetimeProductID.isEmpty
    }

    private var ctaLabel: String {
        switch phase {
        case .active: return "返回使用"
        case .verifying: return "继续"
        case .offer: return variant == .startup ? "下一步" : "继续"
        }
    }

    /// 订阅展示名：spec 未配置时回退「{App名} {Plus名}」
    private var subscriptionDisplayName: String {
        config.subscriptionName.isEmpty ? "\(config.appName) \(config.plusName)" : config.subscriptionName
    }

    /// 首期价是否可用（免费试用策略没有首期价；资格未知不算有资格）
    private var introAvailable: Bool {
        config.strategy != "free_trial" && eligibility == .available
    }

    /// StoreKit 实价优先，但零价 / 外币串 / 空串一律回退配置价，避免页面出现「0.00」。
    private func storeKitPrice(_ raw: String?, fallback: String) -> String {
        guard let raw, !PaywallPlanCopyResolver.isZeroPrice(raw) else { return fallback }
        // 【2026-12-29 用户反馈】StoreKit 实价串形如「¥58.00」「¥188.00」——页面价格
        // 统一去尾零（整数不带小数点、小数保留有效位）；拿不到数字时才原样透传
        if let digits = PaywallPlanCopyResolver.priceDigits(raw) {
            return PaywallPlanCopyResolver.withYuan(digits)
        }
        return raw
    }

    private var renewPrice: String {
        storeKitPrice(pay.renewDisplayPrice, fallback: config.renewPrice)
    }

    /// 首期金额（去掉货币符号与尾零："¥5.80" → "5.8"）
    private var introDigits: String {
        Self.amountDigits(storeKitPrice(pay.introDisplayPrice, fallback: config.introPrice))
    }

    /// 终身价（StoreKit 真实价优先，未加载/零价回退配置价）
    private var lifetimePriceText: String {
        storeKitPrice(pay.lifetimeDisplayPrice, fallback: config.lifetimePrice)
    }

    private func planTitle(_ target: PaywallPlan) -> String {
        guard target == .weekly else { return config.lifetimeName }
        // 分流模式：周卡标题走三级兜底（服务端 copy → 模板 → 全局口径）
        if envSplitEnabled { return weeklyCopy.title }
        if config.strategy == "free_trial" { return subscriptionDisplayName }
        return introAvailable ? "首周优惠" : subscriptionDisplayName
    }

    private func planSubtitle(_ target: PaywallPlan) -> String {
        guard target == .lifetime else {
            if envSplitEnabled { return weeklyCopy.subtitle }
            if config.strategy == "free_trial" {
                return "免费试用 \(config.trialDays) 天，之后 \(renewPrice)/周自动续费"
            }
            // 【R-075-04】原型口径「之后 ¥58/周，自动续费」
            return introAvailable ? "之后 \(renewPrice)/周，自动续费" : "每周自动续费，可随时取消"
        }
        return "一次购买，无需续费"
    }

    private func planPrice(_ target: PaywallPlan) -> String {
        guard target == .weekly else { return lifetimePriceText }
        if envSplitEnabled { return weeklyCopy.price }
        // 【2026-12-05 用户反馈】价格大字改「¥5.8」：去「首周」前缀（标题「首周优惠」已含语义）、
        // 加货币符号；无资格口径显示续费价「¥58」不变
        if introAvailable { return "¥\(introDigits)" }
        return renewPrice
    }

    private func planPriceUnit(_ target: PaywallPlan) -> String? {
        guard target == .weekly else { return nil }
        // 【2026-12-29 用户反馈】周卡价格大字一律不带单位：首周优惠价「¥5.8」与无资格口径
        //「¥58」都只显示金额（计费周期已由副标题「每周自动续费，可随时取消」说明）。
        return nil
    }

    // MARK: - 单元测试快照口径备注：
    // weeklyCopy.price（分流路径）由 PaywallPlanCopyResolver.defaultPrice 产出「￥X」格式，
    // 无资格口径「周会员 / ¥58」不带单位；启动行 startupPriceLine 用独立模板不走此函数。

    /// "¥188.00" → "188"；"¥5.80" → "5.8"；"¥58" → "58"
    private static func amountDigits(_ raw: String) -> String {
        var amount = raw.replacingOccurrences(of: "¥", with: "")
            .trimmingCharacters(in: .whitespaces)
        if amount.contains(".") {
            while amount.hasSuffix("0") { amount.removeLast() }
            if amount.hasSuffix(".") { amount.removeLast() }
        }
        return amount
    }

    // MARK: - 动作

    private func ctaTapped() {
        if phase == .active { closePaywall(); return }
        guard ctaEnabled else { return }
        // 已是会员（会话中途权益到账）：StoreKit 不会弹支付框，直接收起订阅页
        guard !pay.isPro else { closePaywall(); return }
        guard consent else {
            inlineError = "请先阅读并同意隐私政策及会员协议。"
            return
        }
        inlineError = nil
        purchasing = true
        Log.info("[Paywall] ctaTapped：plan=\(plan.rawValue) split=\(envSplitEnabled) frozen=\(frozenProductID ?? "nil") phase=\(phase) hasOnClose=\(onClose != nil)")
        // 【诊断模式】UserDefaults debug.diag=1（或 PAY_DEBUG_DIAG=1）：购买调用返回后把
        // 全链路关键数据弹 alert 展示——真机无 Mac 连接时靠截图定位，不依赖 Console/日志文件。
        // 诊断信息由 PayService 写入 PayDiag（全局追加），这里只负责展示。
        let diagEnabled = Self.diagEnabled
        if diagEnabled { PayDiag.begin("ctaTapped plan=\(plan.rawValue) split=\(envSplitEnabled) frozen=\(frozenProductID ?? "nil") phase=\(phase) hasOnClose=\(onClose != nil)") }
        Task {
            do {
                let t = Date()
                if plan == .lifetime {
                    try await pay.purchaseLifetime()
                } else {
                    // 【I-2】买冻结展示的商品，不读实时 active（决策晚到切 active 会致展示/扣款分叉）
                    try await pay.purchaseDisplayed(productID: envSplitEnabled ? frozenProductID : nil)
                }
                Log.info("[Paywall] purchase 调用返回 耗时\(String(format: "%.2f", Date().timeIntervalSince(t)))s isPro=\(pay.isPro)")
                if diagEnabled {
                    if !pay.isPro {
                        // 未放权：枚举 StoreKit 当前权益，看是「交易被拒」还是「权益为空」
                        var ents: [String] = []
                        for id in ["com.hxwl.wxdh.weekly", "com.hxwl.wxdh.unlimited", "com.hxwl.wxdh.weekly.deal", "com.hxwl.wxdh.weekly.offer", "com.hxwl.wxdh.weekly.sale"] {
                            if let latest = await StoreKit.Transaction.latest(for: id) {
                                if case .verified(let tx) = latest {
                                    ents.append("\(id.replacingOccurrences(of: "com.hxwl.wxdh.", with: ""))↑id=\(tx.id) exp=\(tx.expirationDate.map { String(describing: $0) } ?? "nil") revoked=\(tx.revocationDate != nil)")
                                } else { ents.append("\(id) 未验签") }
                            }
                        }
                        PayDiag.append("isPro=false 时各商品 latest: \(ents.isEmpty ? "全部无交易" : ents.joined(separator: " | "))")
                    }
                    PayDiag.append("返回 isPro=\(pay.isPro) 耗时\(String(format: "%.2f", Date().timeIntervalSince(t)))s")
                    diagText = PayDiag.consume()
                }
                if pay.isPro {
                    analytics?.track("purchase_result",
                                     ["scenario": scenarioID, "plan": plan.rawValue,
                                      "verifiedOutcome": "success"])
                    purchaseSuccess = true
                } else {
                    // userCancelled / pending：不解锁、不误报开通
                    analytics?.track("purchase_result",
                                     ["scenario": scenarioID, "plan": plan.rawValue,
                                      "verifiedOutcome": "not-completed"])
                }
            } catch {
                analytics?.track("purchase_result",
                                 ["scenario": scenarioID, "plan": plan.rawValue,
                                  "verifiedOutcome": "failed"])
                if diagEnabled {
                    PayDiag.append("抛错 \(error)")
                    diagText = PayDiag.consume()
                }
                // 展示映射后的中文文案（StoreKitError.unknown 原文是英文，审核曾因此被拒）
                inlineError = error.payUserMessage
            }
            purchasing = false
        }
    }

    /// 诊断模式开关（UserDefaults debug.diag=1 或 PAY_DEBUG_DIAG=1；Release 也生效，仅手动开启）。
    /// 【正式包】默认关闭。真机无 Mac 连接时需诊断购买链路，可临时改 true 打诊断包
    ///（购买返回后弹系统 alert 展示全链路，截图即可定位；见 PayDiag / 2026-12-31 build 24–26）。
    private static var diagEnabled: Bool {
        ProcessInfo.processInfo.environment["PAY_DEBUG_DIAG"] == "1"
            || UserDefaults.standard.bool(forKey: "debug.diag")
    }

    private func restoreTapped() {
        restoring = true
        Task {
            await pay.restore()
            let restored = pay.isPro
            restoreMessage = restored ? "已恢复，欢迎回来" : "未找到可恢复的有效会员"
            analytics?.track("restore_result",
                             ["scenario": scenarioID, "verifiedOutcome": restored ? "success" : "empty"])
            restoring = false
        }
    }

    /// 资格未确认 → 重新拉商品 + 刷权益 + 重判首期资格，并把结果落 @State 触发重绘
    /// （需求 03：unknown 先核验，不按新人）
    private func resolveEligibility() async {
        await pay.reloadProducts()
        resolvedEligibility = pay.introOfferState
    }

    private func recheck() {
        checking = true
        Task {
            await resolveEligibility()
            checking = false
        }
    }

    /// 协议入口：真实 URL 已配置 → 应用内 Safari sheet（审核功能链接）；
    /// URL 未配置但内置正文非空 → sheet 离线浏览；两者都缺 → openURL 外链兜底（旧 spec 行为）
    private func openLegal(_ kind: LegalKind, url: URL?, html: String?) {
        if isConfiguredPolicyURL(url) || (html?.isEmpty == false) {
            legalDoc = kind
        } else if let url {
            openURL(url)
        }
    }

    /// 统一关闭订阅墙：外层接管（开机引导走 onFinish）时调 onClose，否则走 dismiss。
    private func closePaywall() {
        if let onClose { onClose() } else { dismiss() }
    }
}

/// Plus 常驻角标（订阅框架 3.1）：各一级页面标题行右侧，点击回订阅页
public struct PlusBadgeView: View {
    let theme: any ThemeService
    let action: () -> Void

    public init(theme: any ThemeService, action: @escaping () -> Void) {
        self.theme = theme
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "crown.fill")
                Text(theme.plusName)
            }
            .font(.caption.bold())
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                LinearGradient(colors: [Color(hex: "FFB75E"), Color(hex: "ED8F03")],
                               startPoint: .leading, endPoint: .trailing)
            )
            .clipShape(Capsule())
        }
    }
}
