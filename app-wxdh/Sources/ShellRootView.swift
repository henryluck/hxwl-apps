import BaseComponents
import Capabilities
import CoreKit
import SwiftUI
#if canImport(BaiduMapKit)
import BaiduMapKit
#endif

/// 壳根视图：按说明书装配 Tab（M1：占位首页 + 我的；M2 起插件页面挂载进来）
struct ShellRootView: View {
    let spec: AppSpec
    let capabilities: CapabilitySet
    /// 广点通转化 SDK（与中台/支付共享同一实例）：隐私同意语义下初始化
    /// （老用户已同意 → 主界面出现即启；新用户走完引导由 onChange 启动）。幂等安全。
    private let gdtConversion: GDTConversionService
    /// 巨量引擎归因服务（文档 361-645）：隐私同意后放行上报、ATT 后开 IDFA、Deeplink 采集
    private let bdaSignal: BDASignalService
    /// 数盟：隐私同意后预热（新用户引导完成时补调，与 bda 同一时机）
    private let digitalUnion: DigitalUnionService

    init(spec: AppSpec, capabilities: CapabilitySet, gdtConversion: GDTConversionService,
         bdaSignal: BDASignalService, digitalUnion: DigitalUnionService) {
        self.spec = spec
        self.capabilities = capabilities
        self.gdtConversion = gdtConversion
        self.bdaSignal = bdaSignal
        self.digitalUnion = digitalUnion
    }

    @AppStorage("hasSeenWelcomePaywall") private var seenPaywall = false
    @AppStorage("hasFinishedOnboarding") private var finishedOnboarding = false
    @AppStorage("lastSeenSpecRevision") private var lastSeenRevision: Int = 0
    /// 挽留限购一次：购买过挽留产品后置 true，不再弹挽留页（与 RetentionView 联动）
    @AppStorage("hasPurchasedRetention") private var hasPurchasedRetention = false
    @State private var showPaywall = false
    /// 订阅页场景变体：功能拦截 / 我的-会员卡 → 解锁场景（场景 02/04，周+终身双框）；
    /// 引导末页由 OnboardingFlow 自带启动场景（场景 01/03，只有价格行）
    @State private var paywallVariant: PaywallVariant = .unlock
    /// 调用方指定的默认选中方案（nil=按 spec defaultPlan；当前各入口统一 nil → 周方案）
    @State private var paywallPreferredPlan: PaywallPlan?
    @State private var showRetention = false       // 挽留诱导页（订阅页关闭后弹）
    @State private var didTriggerPaywall = false   // 防重入：本次启动只触发一次订阅页
    @State private var entitlementReady = false    // isPro 查询完成（启动时等 StoreKit）
    @State private var splashSequenceDone = false  // 开机图/视频播完、功能页面已显示
    /// 本会话权限流程（ATT/通知）是否已启动：启动即跑一次，防 onAppear 等多处重复触发
    @State private var permissionFlowStarted = false
    /// 冷启时引导是否已完成（上次会话走完 = 复访用户）。onAppear 快照，此后
    /// finishedOnboarding 的变化不影响它——tryTriggerPaywall 靠它区分
    /// 「复访（应弹订阅墙）」与「本次启动刚走完引导（防二弹，不弹）」。
    @State private var finishedOnboardingAtLaunch = false
    /// 主界面是否已预热挂载：引导期间把 mainTabs 以透明方式垫在引导之下，
    /// MKMapView 提前创建并下载瓦片 → 走完引导+订阅页进首页时地图已就绪（不再白屏加载）。
    /// 复访/无引导配置时首帧即为 true（无预热概念）。
    @State private var preloadedTabs = false
    /// 当前选中的 Tab（插件 id；nil 时自动选第一个插件）
    @State private var selectedTab: String?
    /// 法务正文（插件请求宿主用说明书正式协议渲染）
    @State private var legalDoc: String?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            // 主界面：复访/无引导配置时首帧直接挂载；首次走引导时也提前挂载（透明预热），
            // 让首页 MKMapView 在引导/订阅页展示期间并行创建+下载瓦片，走完进首页不再白屏。
            // 注意：条件写成「!needsOnboarding || preloadedTabs」保证引导前后同一分支命中，
            // 视图身份不变 → MKMapView 不重建（预热成果直接保留）。
            if !needsOnboarding || preloadedTabs {
                mainTabs
                    .transition(.opacity)
                    // 预热期间不可见也不可交互（引导页/订阅页盖在上面，纯防漏光防误触）
                    .opacity(needsOnboarding ? 0 : 1)
                    .allowsHitTesting(!needsOnboarding)
            }
            if needsOnboarding, let pages = spec.onboarding?.pages, !pages.isEmpty {
                // 开机引导流程独占整屏（自身带实底背景，盖住下面的预热主界面），
                // 走完后 finishedOnboarding 置 true，主界面透明度 0→1 淡入接管。
                OnboardingFlow(pages: pages,
                               theme: capabilities.theme,
                               paywallConfig: paywallConfig,
                               pay: capabilities.pay,
                               continueLabel: spec.onboarding?.continue_label,
                               analytics: capabilities.analytics,
                               onFinish: {
                                   withAnimation(.easeInOut(duration: 0.25)) { finishedOnboarding = true }
                               })
                .transition(.opacity)
            }

            // 挽留诱导弹窗：贴底白卡 + 遮罩，覆盖在引导页/主界面之上（非 sheet，礼物盒要溢出卡顶）
            if showRetention {
                RetentionView(price: paywallConfig.retentionPrice,
                              renewPrice: paywallConfig.renewPrice,
                              theme: capabilities.theme,
                              pay: capabilities.pay,
                              productID: paywallConfig.retentionProductID,
                              onClose: {
                                  withAnimation(.easeInOut(duration: 0.2)) { showRetention = false }
                              },
                              subscriptionName: paywallConfig.subscriptionName,
                              appName: spec.identity.name,
                              plusName: spec.brand.plus_name,
                              privacyURL: paywallConfig.privacyURL,
                              termsURL: paywallConfig.termsURL,
                              privacyHTML: paywallConfig.privacyHTML,
                              termsHTML: paywallConfig.termsHTML)
            }
        }
        .tint(capabilities.theme.accent)
        .task {
            // splash 期间等 isPro 查询就绪（StoreKit 几百 ms）
            await capabilities.pay.refreshEntitlement()
            entitlementReady = true
            // 【价格预热】并发预拉 StoreKit 商品（不阻塞权益查询）：
            // 此前商品只在订阅页进页面后才拉（PaywallView.task），首次启动要等
            // 「引导页 → 订阅页 → 再发一次商品请求 → 网络往返」才出价，表现为"价格出现偏慢"。
            // 冷启即拉，等订阅页出现时商品/资格多半已就绪（resolvedEligibility 直接命中缓存）。
            // reloadProducts 内部刷新权益 + 重判资格，幂等安全。
            Task { await capabilities.pay.reloadProducts() }
            #if DEBUG
            // 联调/截图：PAY_DEBUG_OPEN=1 直接拉起订阅页（绕过 isPro/引导态），仅 DEBUG 生效
            // PAY_DEBUG_VARIANT=startup 可切到启动场景（场景 01/03，默认解锁场景 02/04）
            // PAY_DEBUG_ELIGIBILITY=available|unavailable|unknown 可固定首期资格
            if ProcessInfo.processInfo.environment["PAY_DEBUG_OPEN"] == "1"
                || UserDefaults.standard.bool(forKey: "debug.paywallOpen") {
                if ProcessInfo.processInfo.environment["PAY_DEBUG_VARIANT"] == "startup" {
                    paywallVariant = .startup
                }
                // PAY_DEBUG_MEMBER_ENTRY=1 走「会员入口」路径（验证页头会员按钮行为；
                // 配合 PAY_DEBUG_UNLOCKED=1 验已订阅形态）。2026-12-31 起会员入口与功能解锁
                // 一致默认周方案，此开关不再改变默认选中。
                if ProcessInfo.processInfo.environment["PAY_DEBUG_MEMBER_ENTRY"] == "1" {
                    paywallPreferredPlan = nil
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showPaywall = true }
            }
            #endif
        }
        .onChange(of: scenePhase) { phase in
            // 回到前台重查权益：isPro 只在启动/购买/交易更新时刷新，
            // App 一直开着跨过到期点（沙盒几分钟一期）不会自动变回未订阅。
            // 各处横幅/订阅墙短路读的都是实时 isPro，此处刷新后 UI 随之更新。
            if phase == .active {
                Task { await capabilities.pay.refreshEntitlement() }
            }
        }
        .onAppear {
            // 默认选中第一个插件 Tab
            if selectedTab == nil {
                selectedTab = spec.plugins.first?.id ?? TabId.placeholder.rawValue
            }
            // 【复访判定快照】冷启时引导是否已完成（上次会话走完 = 复访用户）。
            // 引导流程 body 分支读取 needsOnboarding 是响应式的，onAppear 只跑一次，
            // 此处快照的值就是「本会话开始时」的值，后续 finishedOnboarding 变化不影响它。
            finishedOnboardingAtLaunch = finishedOnboarding
            // 【地图预热】引导进行中 → 立即把主界面（含首页 MKMapView）以透明方式挂到
            // 引导层之下预热：地图创建+瓦片下载与引导展示并行，走完进首页不再白屏。
            if needsOnboarding {
                preloadedTabs = true
            }
            // 装配版本号变化（重装新包）→ 重置引导/订阅状态，重新走开机流程
            if let rev = spec.revision, lastSeenRevision != rev {
                lastSeenRevision = rev
                finishedOnboarding = false
                finishedOnboardingAtLaunch = false  // 重装视为新用户：快照一并归零，防二弹逻辑保持生效
                seenPaywall = false
                didTriggerPaywall = false
            }
            // 广点通转化 SDK：老用户（已同意、无需再走引导）→ 主界面出现即初始化
            if !needsOnboarding { gdtConversion.startIfNeeded() }
            // 巨量引擎：老用户已同意隐私 → 放行采集数据上报
            if !needsOnboarding { bdaSignal.startSendingIfNeeded() }
            // 数盟：老用户已同意隐私 → 预热取号（新用户在引导完成时补）
            if !needsOnboarding { digitalUnion.prepareIfNeeded() }
            // 百度 SDK（AR 导航）：老用户/无引导配置的冷启补位——FactoryApp.init 已按
            // hasFinishedOnboarding 判过一次，这里幂等兜底（无引导页配置但标志为 false 时，
            // 主界面仍会出现 AR Tab，SDK 必须就绪，否则建图即崩）
            if !needsOnboarding { startBaiduIfNeeded() }
            // 【2026-12-30 需求】ATT + 通知权限：启动 App 立刻申请，不再等 splash/引导/订阅链路结束。
            // PermissionFlowController 内部会先等 App 回到 active 再弹，且只在未决时弹一次。
            tryTriggerPermissionFlow()
            // 【2026-12-31 需求】复访/无引导配置：冷启首帧首页即满足可见条件（订阅页要等
            // splash 结束才可能弹），此刻通知插件申请定位权限；若稍后弹了订阅页/挽留页，
            // 其关闭时 onChange 会再次通知。新用户（needsOnboarding）此处不触发，等引导走完。
            notifyHomeIfVisible()
        }
        .onChange(of: finishedOnboarding) { done in
            // 引导页走完（含末尾订阅页被关闭）→ 检查 isPro + retention 决定是否弹挽留页（已购挽留不再弹）
            if done {
                // 【防二弹】引导末页自带订阅页（startup 场景），本次启动已展示过订阅内容：
                // 冷启动订阅墙（unlock 场景）不得再弹，didTriggerPaywall 一并置位锁死。
                didTriggerPaywall = true
                if capabilities.pay.isPro {
                    seenPaywall = true
                } else if shouldOfferRetention {
                    DispatchQueue.main.async { showRetention = true }
                } else {
                    seenPaywall = true
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .switchPluginTab)) { note in
            // 插件间 Tab 切换：TabSwitcher.switchTo("xxx_kit") 触发
            if let target = note.userInfo?["tab"] as? String {
                selectedTab = target
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .presentPaywall)) { note in
            // 插件内会员拦截统一弹宿主订阅页（价格/商品只在此处）
            // 拦截场景一律走解锁场景（场景 02/04：四卖点 + 周/终身双框）。
            // 【2026-12-31 需求】会员入口与功能解锁统一默认选中周会员：不再传
            // preferredPlan=lifetime（nil = 按 spec default_plan，当前为 weekly）。
            // 已订阅 → PaywallView 自动呈现「会员权益已生效」卡（同一页面两种形态）。
            // 【Bug 行22】日志定位"会员按钮无响应"：确认宿主是否收到通知、走了哪个分支
            let fromMemberEntry = (note.userInfo?["source"] as? String) == "memberEntry"
            Log.warn("[Paywall] 收到 presentPaywall 通知 memberEntry=\(fromMemberEntry) isPro=\(capabilities.pay.isPro)")
            if !capabilities.pay.isPro {
                paywallVariant = .unlock
                paywallPreferredPlan = nil
                DispatchQueue.main.async { showPaywall = true }
            } else if fromMemberEntry {
                // 已订阅点「会员」：打开已订阅页面（会员权益已生效卡）
                paywallVariant = .unlock
                paywallPreferredPlan = nil
                DispatchQueue.main.async { showPaywall = true }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .splashSequenceDidFinish)) { _ in
            // 开机图/视频播完、功能页面开始显示 → 此时才拉起启动订阅页（splash 期间不弹）
            splashSequenceDone = true
            tryTriggerPaywall()
            // 【2026-12-30 需求】ATT/通知权限改为启动立刻申请（onAppear 已触发），此处不再重复调
        }
        .onReceive(NotificationCenter.default.publisher(for: .presentLegalDoc)) { note in
            if let doc = note.userInfo?["doc"] as? String {
                legalDoc = doc
            }
        }
        .sheet(isPresented: Binding(get: { legalDoc != nil },
                                    set: { if !$0 { legalDoc = nil } })) {
            legalSheet
        }
        .fullScreenCover(isPresented: $showPaywall) {
            PaywallView(config: paywallConfig,
                        variant: paywallVariant,
                        theme: capabilities.theme,
                        pay: capabilities.pay,
                        analytics: capabilities.analytics,
                        preferredPlan: paywallPreferredPlan)
        }
        .onChange(of: showPaywall) { shown in
            // 订阅页关闭：已订阅直接进主界面；否则按 retention 配置决定是否弹诱导页（已购挽留不再弹）
            if !shown {
                // 通知插件：订阅页已关闭 → 重启「连续停留 10 秒自动提醒」计时
                NotificationCenter.default.post(name: .paywallDidDismiss, object: nil)
                if capabilities.pay.isPro {
                    seenPaywall = true
                } else if shouldOfferRetention {
                    DispatchQueue.main.async { showRetention = true }
                } else {
                    seenPaywall = true
                }
                // 无挽留页时订阅链路到此结束 → 通知首页可见
                notifyHomeIfVisible()
            }
        }
        .onChange(of: showRetention) { shown in
            if !shown {
                seenPaywall = true
                notifyHomeIfVisible()
            }
        }
        .onChange(of: finishedOnboarding) { done in
            // 广点通转化 SDK：新用户走完引导（隐私同意完成）→ 初始化 + 启动上报
            if done { gdtConversion.startIfNeeded() }
            // 巨量引擎：新用户走完引导（隐私同意完成）→ 放行采集数据上报
            if done { bdaSignal.startSendingIfNeeded() }
            // 数盟：新用户走完引导（隐私同意完成）→ 预热取号
            if done { digitalUnion.prepareIfNeeded() }
            // 【崩溃修复 2026-12-04】百度 SDK 必须**当场**补启：冷启时 hasFinishedOnboarding
            // 还是 false，FactoryApp.init 的隐私门控没放行；不在这里补，用户切到 AR Tab 时
            // BMKMapView 会在未初始化的引擎上创建 → SwiftUI 挂载该 platform view 时
            // PlatformViewHost.updateNestedHosts 内 dynamicCast 失败崩溃（线上：首次启动点
            // AR 导航必崩、二次启动正常）。此处与 gdt/bda 同一时机（隐私同意完成）。
            if done { startBaiduIfNeeded() }
            // 【2026-12-31 需求】引导走完（末页订阅页已关）→ 若无挽留页则首页已可见，
            // 通知插件申请定位权限（弹窗落在首页而非引导页上）。
            if done { notifyHomeIfVisible() }
        }
        // 插件侧兜底：AR 页发现 SDK 未就绪时请求宿主补启（如引导态被 DEBUG 覆盖、
        // 或首次启动补启失败后重试）。幂等。
        .onReceive(NotificationCenter.default.publisher(for: .requestBaiduSDKStart)) { _ in
            startBaiduIfNeeded()
        }
        // 巨量引擎：ATT 权限流程结束后按授权结果开关 IDFA 采集（文档 §2.5）
        .onReceive(NotificationCenter.default.publisher(for: .permissionFlowDidFinish)) { _ in
            bdaSignal.setIdfaEnabled(PermissionService.trackingStatus == .allowed)
        }
        // 巨量引擎：Deeplink clickid 采集（文档 §2.6）
        .onOpenURL { url in
            bdaSignal.handleOpenURL(url)
        }
    }

    /// 未完成引导且配置了引导页时，强制进入开机流程
    /// DEBUG: ONBOARDING_DEBUG_DONE=1 模拟「引导已完成的老用户」（联调/截图冷启动订阅墙用）
    private var needsOnboarding: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["ONBOARDING_DEBUG_DONE"] == "1" { return false }
        #endif
        return !finishedOnboarding && !(spec.onboarding?.pages?.isEmpty ?? true)
    }

    /// 百度地图 SDK（AR 步行导航）补启：隐私同意 = 引导完成。
    ///
    /// 冷启时 `FactoryApp.init` 只按「上次是否已同意」判一次，新用户首次启动那一刻标志还是
    /// false，SDK 不会启动。引导走完必须在这里补——否则 AR Tab 一点就崩（见 onChange 处注释）。
    /// 幂等：`BaiduMapSDK.start` 内部已 started 直接返回 true，可被 onAppear / onChange /
    /// 插件请求三处重复调用。
    private func startBaiduIfNeeded() {
        #if canImport(BaiduMapKit)
        guard let cfg = spec.integrations?.baidu,
              let ak = cfg.ak,
              BaiduGate.shouldStart(privacyAgreed: finishedOnboarding, ak: ak) else { return }
        guard BaiduMapSDK.start(ak: ak) else {
            Log.warn("[Baidu] 补启失败：引擎未就绪（AR 地图将走占位降级）")
            return
        }
        Log.info("[Baidu] 隐私同意后补启完成（AR 步行导航）")
        // TTS 鉴权同段（spec 三键齐备才启；缺键静默跳过，视觉诱导不受影响）
        if let appID = cfg.ttsAppId, let apiKey = cfg.ttsApiKey, let secret = cfg.ttsSecretKey,
           !appID.isEmpty, !apiKey.isEmpty, !secret.isEmpty {
            WalkTTS.start(appID: appID, apiKey: apiKey, secretKey: secret)
        }
        #endif
    }

    /// 自管底部导航的插件（如四 Tab 业务 App）：整屏接管，不再套外层 TabView
    private var takeoverPlugin: AppSpec.PluginRef? {
        spec.plugins.first { PluginRegistry.plugin(for: $0.id)?.manifest.ownsTabBar == true }
    }

    /// Tab 渲染门控：AR 导航（field_arwalk）只在 integrations.baidu 配置在位时出现——
    /// spec 配了插件但没配百度 AK 时 Tab 不出现（AK 是引擎可用前提，照源 App 评审 M 口径）。
    private func tabRenderable(_ ref: AppSpec.PluginRef) -> Bool {
        if ref.id == "field_arwalk" { return spec.integrations?.baidu?.ak != nil }
        return true
    }

    @ViewBuilder
    private var legalSheet: some View {
        NavigationStack {
            Group {
                if legalDoc == "privacy" {
                    LegalDocView(title: "隐私政策",
                                 html: spec.compliance.legal?.privacy?.html ?? "<p>正文待配置</p>")
                } else {
                    LegalDocView(title: "用户协议",
                                 html: spec.compliance.legal?.terms?.html ?? "<p>正文待配置</p>")
                }
            }
            .navigationTitle(legalDoc == "privacy" ? "隐私政策" : "用户协议")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { legalDoc = nil }
                }
            }
        }
    }

    @ViewBuilder
    private var mainTabs: some View {
        if let ref = takeoverPlugin,
           let pluginType = PluginRegistry.plugin(for: ref.id),
           let entry = pluginType.makeEntryView(context: context(for: ref)) {
            entry
        } else {
            standardTabs
        }
    }

    private var standardTabs: some View {
        TabView(selection: $selectedTab) {
            if spec.plugins.isEmpty {
                HomePlaceholderView(appName: spec.identity.name,
                                    theme: capabilities.theme)
                    .tabItem { Label("首页", systemImage: "house.fill") }
                    .tag(TabId.placeholder.rawValue)
            } else {
                ForEach(spec.plugins, id: \.id) { ref in
                    if tabRenderable(ref),
                       let pluginType = PluginRegistry.plugin(for: ref.id),
                       let entry = pluginType.makeEntryView(context: context(for: ref)) {
                        entry
                            .tabItem {
                                Label(pluginType.manifest.tabTitle,
                                      systemImage: pluginType.manifest.tabIcon)
                            }
                            .tag(ref.id as String?)
                    }
                }
            }

            SettingsView(appName: spec.identity.name,
                         version: "\(spec.identity.version) (\(spec.identity.build))",
                         theme: capabilities.theme,
                         pay: capabilities.pay,
                         review: capabilities.review,
                         privacyURL: URL(string: spec.compliance.privacy_url),
                         termsURL: URL(string: spec.compliance.terms_url),
                         supportEmail: spec.compliance.support_email,
                         paywallConfig: paywallConfig,
                         support: makeSupportEntries(),
                         privacyHTML: spec.compliance.legal?.privacy?.html?.nonEmptyOrNil,
                         termsHTML: spec.compliance.legal?.terms?.html?.nonEmptyOrNil,
                         zhongtai: capabilities.zhongtai,
                         analytics: capabilities.analytics)
                .tabItem { Label("我的", systemImage: "person.fill") }
                .tag(TabId.settings.rawValue)
        }
    }

    /// 触发订阅页（isPro 短路 + 防重入 + 双就绪门控）
    /// 需求口径（2026-12-07）：
    /// - 新装（冷启动）：启动图 → 启动视频 → 引导页 1/2/3 → 单价格订阅页（引导末页自带）
    /// - 复访（已完成引导后再打开）：启动图 → 启动视频 → 单价格订阅页（未订阅时）
    /// - 复访弹的也是 **单价格订阅页（startup 场景）**，非双价格解锁场景
    /// 门槛：① 权益查询完成（isPro 短路依赖它）② 开机序列结束（splash 期间不弹）。
    /// 引导未走完时不触发——引导末尾自带订阅页，避免一次启动弹两次。
    private func tryTriggerPaywall() {
        guard entitlementReady, splashSequenceDone, !didTriggerPaywall else { return }
        #if DEBUG
        // 联调/截图：PAY_DEBUG_NO_WALL=1 抑制冷启动订阅墙（功能页截图用，仅 DEBUG）。
        // UserDefaults(debug.noWall=1) 等效兜底——沙盒 shell 下 SIMCTL_CHILD_* env 注入不稳定。
        if ProcessInfo.processInfo.environment["PAY_DEBUG_NO_WALL"] == "1" { return }
        if UserDefaults.standard.bool(forKey: "debug.noWall") { return }
        #endif
        if capabilities.pay.isPro { return }   // 已订阅 → 什么都不弹
        // 引导流程显示中不弹（引导末尾自带订阅页）；needsOnboarding 含 DEBUG 老用户覆盖。
        // 【防二弹·时序】splashSequenceDidFinish 通知可能晚于引导完成到达（低端机视频解码慢、
        // 用户快速走完引导）：此刻 needsOnboarding 已 false、didTriggerPaywall 仍 false，
        // 冷启动订阅墙会再弹一次——用户在引导后看到第二次订阅页即此因。
        //
        // 【复访弹订阅页·2026-12-07】区分两种情况：
        // ① 本次启动刚走完引导（冷启时未完成，快照 false）→ finishedOnboarding 已置 true，
        //    跳过（引导末页已展示过单价格订阅页，防二弹）；
        // ② 复访用户（冷启时已完成，快照 true）→ 本次启动并未展示过订阅内容，放行，
        //    弹 **startup 单价格订阅页**（需求：复访弹的与引导末页同款，非双价格解锁场景）。
        if needsOnboarding { return }
        if !finishedOnboardingAtLaunch && finishedOnboarding { return }
        didTriggerPaywall = true
        paywallVariant = .startup
        paywallPreferredPlan = nil
        DispatchQueue.main.async { showPaywall = true }
    }

    /// 首页可见 → 通知插件（NavKit 据此申请定位权限）。
    /// 【2026-12-31 需求】定位权限弹窗必须在首页显示时再申请，不能压在引导页/订阅页/挽留页上。
    /// 门控：引导已结束（含 DEBUG 老用户覆盖）∧ 订阅页未显示 ∧ 挽留页未显示。
    /// 调用点：引导完成、订阅页关闭、挽留页关闭、冷启（复访/无引导首帧即满足）。
    /// NavKit 内部仍只在权限未决且本会话未弹过时才真正弹系统窗，重复通知幂等安全。
    private func notifyHomeIfVisible() {
        guard !needsOnboarding, !showPaywall, !showRetention else { return }
        NotificationCenter.default.post(name: .homeDidBecomeVisible, object: nil)
    }

    /// 触发权限流程（ATT → 通知 → 定位）。
    /// 【2026-12-30 需求】改为 **启动 App 立刻申请**：onAppear 即跑，不再等 splash/引导/订阅页/挽留页结束。
    /// 系统权限弹窗一次只显示一个，PermissionFlowController 内部 await 串行并先等 App 回到 active；
    /// ATT 与通知两项时机不变；定位不在此链路里弹——由宿主 `.homeDidBecomeVisible` 通知放行，
    /// NavKit 收到后在首页可见时调 LocationService 请求。
    /// 首次之后不重复弹（UserDefaults 标记 + 本会话防重入）。
    private func tryTriggerPermissionFlow() {
        guard !permissionFlowStarted else { return }
        permissionFlowStarted = true
        Task { @MainActor in
            await PermissionFlowController.runIfNeeded()
        }
    }

    /// 挽留页门控：配置开启 + 未购过挽留 + 无订阅历史。
    /// 挽留价是首期优惠；有订阅历史（含到期未续）的用户已无首期资格、
    /// 实扣原价——展示「低价体验」即误导，故此类用户不弹挽留页。
    private var shouldOfferRetention: Bool {
        paywallConfig.retentionEnabled && !hasPurchasedRetention
            && !capabilities.pay.hasSubscriptionHistory
    }

    /// 价格数字 → 展示串：整数不带小数点，小数保留有效位（4.8 → "4.8"，5 → "5"）
    private static func priceDigits(_ value: Double) -> String {
        String(format: "%g", value)
    }

    private var paywallConfig: PaywallConfig {
        let mon = spec.monetization
        let isTrial = mon.strategy == "free_trial"
        return PaywallConfig(appName: spec.identity.name,
                      plusName: spec.brand.plus_name,
                      welcome: mon.paywall_copy.welcome,
                      features: mon.paywall_copy.features,
                      startupHighlights: mon.paywall_copy.startup_highlights ?? [],
                      strategy: mon.strategy,
                      introPrice: isTrial ? "" : "¥\(Self.priceDigits(mon.weekly_intro))",
                      trialDays: mon.trial_days,
                      renewPrice: "¥\(mon.weekly_renew)",
                      privacyURL: URL(string: spec.compliance.privacy_url),
                      termsURL: URL(string: spec.compliance.terms_url),
                      subscriptionName: mon.subscription_name,
                      backgroundImage: spec.onboarding?.paywall_bg,
                      retentionEnabled: mon.retention_enabled,
                      retentionPrice: mon.retention_price > 0 ? "¥\(mon.retention_price)" : "",
                      retentionProductID: mon.retention_product_id,
                      buttonLabel: mon.paywall_copy.button_label.flatMap { $0.isEmpty ? nil : $0 } ?? "立即解锁权益",
                      showPrivacy: mon.paywall_copy.show_privacy ?? true,
                      showTerms: mon.paywall_copy.show_terms ?? true,
                      showRestore: mon.paywall_copy.show_restore ?? true,
                      privacyHTML: spec.compliance.legal?.privacy?.html?.nonEmptyOrNil,
                      termsHTML: spec.compliance.legal?.terms?.html?.nonEmptyOrNil,
                      lifetimeEnabled: mon.lifetime_enabled,
                      lifetimePrice: mon.lifetime_price > 0 ? "¥\(mon.lifetime_price)" : "",
                      lifetimeProductID: mon.lifetime_product_id,
                      lifetimeName: mon.lifetime_name.isEmpty ? "终身会员" : mon.lifetime_name,
                      defaultPlan: mon.default_plan)
    }

    /// 为插件构建上下文（说明书配置段 + 能力层）。
    /// nav_kit 动态注入 baidu_enabled：integrations.baidu 配置在位 = AR 导航 Tab 可亮——
    /// 客户端自证，不依赖 spec 手写（spec 未写或写错都以上述集成为准）。
    private func context(for ref: AppSpec.PluginRef) -> PluginContext {
        var config = ref.config ?? [:]
        if ref.id == "nav_kit" {
            config["baidu_enabled"] = .bool(spec.integrations?.baidu?.ak != nil)
        }
        return PluginContext(pluginID: ref.id,
                             config: config,
                             theme: capabilities.theme,
                             pay: capabilities.pay,
                             analytics: capabilities.analytics,
                             content: capabilities.content)
    }

    /// 把 `spec.support`（AppSpec 类型）桥接到 BaseComponents 本地的 `SupportEntries`。
    /// AppSpec 类型只在工厂主模块可见，BaseComponents 跨包不可见，故做映射。
    private func makeSupportEntries() -> SupportEntries {
        let s = spec.support
        return SupportEntries(
            aboutEnabled: s?.aboutEnabled ?? false,
            aboutIntro: s?.about?.intro ?? "",
            aboutFeatures: s?.about?.features ?? [],
            aboutContactEmail: s?.about?.contact_email ?? spec.compliance.support_email,
            feedbackEnabled: s?.feedbackEnabled ?? false,
            feedbackFields: (s?.feedback?.fields ?? []).map {
                FeedbackView.Field(key: $0.key, label: $0.label, kind: $0.kind,
                                   options: $0.options ?? [], required: $0.required ?? false)
            },
            faqEnabled: s?.faqEnabled ?? false,
            faqItems: (s?.faq?.items ?? []).map { FAQView.Item(q: $0.q, a: $0.a) },
            rateEnabled: s?.rateEnabled ?? false,
            rateURL: s?.rate?.app_store_url ?? "")
    }
}

/// Tab 标识枚举（与插件 id 同为 String，让 TabView selection 统一）
enum TabId: String {
    case placeholder = "__home_placeholder__"
    case settings = "__settings__"
}

/// nil/空串归一为 nil（协议 HTML 接线用，两视图只判 nil）
extension String {
    var nonEmptyOrNil: String? { isEmpty ? nil : self }
}

/// 占位首页：M2 起由选配插件替换为真实业务页面
struct HomePlaceholderView: View {
    let appName: String
    let theme: any ThemeService

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(colors: theme.accentGradient,
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .ignoresSafeArea()
                VStack(spacing: 12) {
                    Image(systemName: "shippingbox.fill")
                        .font(.system(size: 48))
                    Text(appName)
                        .font(.title.bold())
                    Text("插件装配位 · M2 起由说明书挂载")
                        .font(.caption)
                        .opacity(0.8)
                }
                .foregroundStyle(.white)
            }
            .navigationTitle(appName)
        }
    }
}
