import BaseComponents
import Capabilities
import SwiftUI

/// 壳根视图：按说明书装配 Tab（M1：占位首页 + 我的；M2 起插件页面挂载进来）
struct QingliRootView: View {
    let spec: AppSpec
    let capabilities: CapabilitySet

    @AppStorage("hasSeenWelcomePaywall") private var seenPaywall = false
    @AppStorage("hasFinishedOnboarding") private var finishedOnboarding = false
    @AppStorage("lastSeenSpecRevision") private var lastSeenRevision: Int = 0
    /// 挽留限购一次：购买过挽留产品后置 true，不再弹挽留页（与 QingliRetentionView 联动）
    @AppStorage("ql.purchasedRetentionOnce") private var purchasedRetentionOnce = false
    @State private var showPaywall = false
    @State private var showSubscribed = false    // 已订阅页（r24：首页会员图标入口）
    @State private var showRetention = false       // 挽留诱导页（订阅页关闭后弹）
    /// 完成订阅页：购买成功后整屏展示（替代原来的「购买成功」弹窗）
    @State private var showSubscriptionSuccess = false
    @State private var didTriggerPaywall = false   // 防重入：本次启动只触发一次订阅页
    @State private var entitlementReady = false    // isPro 查询完成（启动时等 StoreKit）
    /// 当前选中的 Tab（插件 id；nil 时自动选第一个插件）
    @State private var selectedTab: String?
    // MARK: - 渠道低价墙归因门（移植文档 §6）
    // 归因链路耗时（数盟等待+CAID 探针+HTTP），弹墙时归因可能未回——
    // 归因门 resolved 前按非广点通先弹常规墙，归因先到则零等待。
    // ⚠️ 超时只决定「先显示哪堵墙」；最终不错价靠落盘（§6.1 修复1）
    // + 订阅页原地刷新（§6.1 修复2）双保险，不能只加长超时（拖慢所有自然量）。
    @State private var attributionResolved = false
    @State private var attributionTimeoutArmed = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            if needsOnboarding, let pages = spec.onboarding?.pages, !pages.isEmpty {
                // 开机引导期间不装配 TabView：其 tab bar 会渲染到引导/订阅页之上（底部"没盖住"），
                // 故引导流程独占整屏，走完后才切到 mainTabs。
                QingliOnboardingFlow(pages: pages,
                               theme: capabilities.theme,
                               // 移植文档 §6：按归因分流求值（首装广点通用户引导末尾直接看 ¥1.8）
                               paywallConfig: paywallConfig(sale: isSaleAttributed),
                               pay: capabilities.pay,
                               continueLabel: spec.onboarding?.continue_label,
                               // §6.1 修复2：归因在引导播放期间晚到 → 通知到达原地重算
                               configRefresher: { paywallConfig(sale: isSaleAttributed) },
                               // §6.2：归因未决期价格区加载占位（首装错价主路径）
                               pricePending: pricePendingBinding,
                               onFinish: {
                                   withAnimation(.easeInOut(duration: 0.25)) { finishedOnboarding = true }
                               })
                .transition(.opacity)
            } else {
                mainTabs
                    .transition(.opacity)
            }

            // 挽留诱导弹层：原型版「限时特惠」以半透明遮罩 + 单张悬浮卡片呈现，
            // 底层功能页面仍可见，卡片右上角可关闭
            if showRetention {
                QingliProtoFlashSaleView(price: paywallConfig.retentionPrice,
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

            // 完成订阅页：顶层模态，盖住引导/主界面/挽留页/订阅墙。
            // 各购买入口只发 proto.subscription.didSucceed 通知，这里统一承接。
            if showSubscriptionSuccess {
                QingliProtoSubscriptionSuccessView {
                    showSubscriptionSuccess = false
                    seenPaywall = true
                    // 「立即清理」→ 直达清理 Tab
                    TabSwitcher.switchTo("clean_kit")
                }
                .transition(.opacity)
                .zIndex(10)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: showSubscriptionSuccess)
        .tint(capabilities.theme.accent)
        // 渠道低价墙归因门：收到首个归因结果 → 解除并补一次弹墙判定（移植文档 §6，
        // 通知后台线程发出，receive(on:) 切主线程；超时兜底见 armAttributionTimeoutOnce）
        .onReceive(NotificationCenter.default.publisher(for: .zhongtaiAttributionDidUpdate)
            .receive(on: RunLoop.main)) { note in
            NSLog("[Paywall] 归因门 收到归因结果 platform=%@",
                  note.userInfo?["platform"] as? String ?? "nil")
            resolveAttributionGate()
        }
        .task {
            // splash 期间等 isPro 查询就绪（StoreKit 几百 ms）
            await capabilities.pay.refreshEntitlement()
            // §6.2 修复4：落盘平台值秒解除归因门——同一安装的归因是稳定事实，
            // 复访/已归因渠道用户冷启第一帧就出最终价（零转圈），不等真实归因
            if capabilities.zhongtai.marketingPlatform != nil {
                NSLog("[Paywall] 归因门 落盘已有平台值(%@) 秒解除",
                      capabilities.zhongtai.marketingPlatform ?? "-")
                resolveAttributionGate()
            }
            entitlementReady = true
            tryTriggerPaywall()
            // 未订阅召回通知：启动（权益就绪后）同步排班
            await RetentionLocalNotifications.sync(pay: capabilities.pay)
            await RetentionLocalNotifications.scheduleVerificationBannerIfRequested()
        }
        .onChange(of: scenePhase) { phase in
            // 回到前台重查权益：isPro 只在启动/购买/交易更新时刷新，
            // App 一直开着跨过到期点（沙盒几分钟一期）不会自动变回未订阅。
            // 各处横幅/订阅墙短路读的都是实时 isPro，此处刷新后 UI 随之更新。
            if phase == .active {
                Task {
                    await capabilities.pay.refreshEntitlement()
                    // 订阅状态可能在后台变化（沙盒续期/到期/退款）→ 回前台收敛通知排班：
                    // 未订阅保证已排，已订阅则清掉全部召回通知
                    await RetentionLocalNotifications.sync(pay: capabilities.pay)
                }
            }
        }
        .onAppear {
            // UI 测试钩子：参数注入时强制重走开机流程
            if ProcessInfo.processInfo.arguments.contains("-uitest-reset-onboarding") {
                finishedOnboarding = false
                seenPaywall = false
                didTriggerPaywall = false
                purchasedRetentionOnce = false
                // Bug表R4 配套：bootCount 也归零，让测试回到「全新用户」语义
                // （否则残留 bootCount>=1 会在引导期弹订阅墙盖住引导页）
                UserDefaults.standard.removeObject(forKey: "ql.appBootCount")
                // §6.2 取证配套：一并清落盘平台值——UI 测试无法在 App 外可靠删除
                // （cfprefsd 域同步怪癖，12-03 实测 delete 后 App 内仍读到旧值），
                // 残留「广点通」会让 pendingGate 秒解除、加载态验证失真
                if ProcessInfo.processInfo.arguments.contains("-uitest-clear-platform") {
                    UserDefaults.standard.removeObject(forKey: "zhongtai.marketingPlatform")
                    QingliZhongtaiClient.clearPersistedMarketingPlatformForTesting()
                    (capabilities.zhongtai as? QingliZhongtaiClient)?
                        .clearInMemoryMarketingPlatformForTesting()
                }
            }
            // 默认选中第一个插件 Tab
            if selectedTab == nil {
                selectedTab = spec.plugins.first?.id ?? TabId.placeholder.rawValue
            }
            // 装配版本号变化（重装新包）→ 重置引导/订阅状态，重新走开机流程
            if let rev = spec.revision, lastSeenRevision != rev {
                lastSeenRevision = rev
                finishedOnboarding = false
                seenPaywall = false
                didTriggerPaywall = false
            }
            // row51：ATT/通知权限弹窗已改为 App 启动即申请（QingliFactoryApp.init），
            // 与网络权限一样逐个尽早出现，不再由页面出现/引导完成触发。
            // UI 测试钩子：跳过开机引导（截屏对照原型用）。放在 revision 检查之后防止被重置。
            if ProcessInfo.processInfo.arguments.contains("-uitest-skip-onboarding") {
                lastSeenRevision = spec.revision ?? lastSeenRevision
                finishedOnboarding = true
                seenPaywall = true
                didTriggerPaywall = true
            }
            // UI 测试钩子：直接展示「完成订阅页」用于截屏对照（无需真实 StoreKit 购买）
            if ProcessInfo.processInfo.arguments.contains("-uitest-subscription-success") {
                showSubscriptionSuccess = true
            }
            tryTriggerPaywall()
        }
        .onChange(of: finishedOnboarding) { done in
            // 引导页走完（含末尾订阅页被关闭）→ 检查 isPro + retention 决定是否弹挽留页（已购挽留不再弹）
            if done {
                // Bug表R4：首次启动完成 → 落冷启动计数，之后每次冷启动未订阅都补弹订阅墙
                if UserDefaults.standard.integer(forKey: "ql.appBootCount") == 0 {
                    UserDefaults.standard.set(1, forKey: "ql.appBootCount")
                }
                if capabilities.pay.isPro {
                    seenPaywall = true
                } else if shouldOfferRetention {
                    DispatchQueue.main.async { showRetention = true }
                } else {
                    seenPaywall = true
                }
                // row51：权限申请已移至 App 启动（QingliFactoryApp.init），此处只负责
                // 未订阅召回通知同步（通知权限由启动流程申请，授权成功的未订阅用户
                // 此时具备排班条件）
                Task { await RetentionLocalNotifications.sync(pay: capabilities.pay) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .switchPluginTab)) { note in
            // 插件间 Tab 切换：TabSwitcher.switchTo("xxx_kit") 触发
            if let target = note.userInfo?["tab"] as? String {
                selectedTab = target
            }
        }
        .onOpenURL { url in
            // 锁屏实时活动卡片「立即清理」深链：qlzs://clean → 切到清理 Tab
            if url.scheme == "qlzs", url.host == "clean" {
                finishedOnboarding = true
                seenPaywall = true
                TabSwitcher.switchTo("clean_kit")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .protoOpenPaywall)) { _ in
            // 原型版个人中心「开通会员」→ 统一走壳层订阅墙（关闭后自动接挽留/限时特惠页）
            showPaywall = true
        }
        .onReceive(NotificationCenter.default.publisher(for: QingliProtoSubscriptionFlow.didSucceed)) { _ in
            // 购买成功 → 展示「完成订阅页」（购买入口各自收起自己的页面）
            showSubscriptionSuccess = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .openSubscribedPage)) { _ in
            // Bug表r24：已订阅点首页右上角会员图标 → 打开「已订阅页面」
            showSubscribed = true
        }
        .fullScreenCover(isPresented: $showSubscribed) {
            QingliProtoSubscribedView(
                onClose: { showSubscribed = false },
                onContinue: {
                    showSubscribed = false
                    TabSwitcher.switchTo("clean_kit")
                })
        }
        .fullScreenCover(isPresented: $showPaywall) {
            // 原型版订阅墙（首购/复购按 isIntroEligible 自动切换文案与价格）
            // 移植文档 §6：sale 归因命中 → ¥1.8 低价墙 + 独立商品；§6.1 修复2 支持晚到重算；
            // §6.2：归因未决期价格区加载占位、禁购
            QingliProtoPaywallView(config: paywallConfig(sale: isSaleAttributed),
                             theme: capabilities.theme,
                             pay: capabilities.pay,
                             configRefresher: { paywallConfig(sale: isSaleAttributed) },
                             pricePending: pricePendingBinding)
        }
        .onChange(of: showPaywall) { shown in
            // 订阅页关闭：已订阅直接进主界面；否则按 retention 配置决定是否弹诱导页（已购挽留不再弹）
            if !shown {
                if capabilities.pay.isPro {
                    seenPaywall = true
                } else if shouldOfferRetention {
                    DispatchQueue.main.async { showRetention = true }
                } else {
                    seenPaywall = true
                }
            }
        }
        .onChange(of: showRetention) { shown in
            if !shown { seenPaywall = true }
        }
    }

    /// 未完成引导且配置了引导页时，强制进入开机流程
    private var needsOnboarding: Bool {
        !finishedOnboarding && !(spec.onboarding?.pages?.isEmpty ?? true)
    }

    /// 冷启动完成计数（Bug表R4）：≥1 表示非首次启动。
    /// 首次启动由引导末页自带订阅页承接；非首次启动的未订阅用户由 tryTriggerPaywall 补弹。
    private var bootCount: Int {
        UserDefaults.standard.integer(forKey: "ql.appBootCount")
    }

    private var mainTabs: some View {
        // Bug表R7：APP 所有页面都会出现底部首页 tab 栏 —— 根因是 TabView 的系统
        // tab bar 藏不干净（ ProtoTabBar 只是盖在上面，子页 push 时系统条仍占位/闪现）。
        // 改为纯 ZStack 页面切换 + 自绘 ProtoTabBar：彻底没有系统 TabBar。
        // Bug表R10 根因修复：二级页面（插件 push 进 NavigationStack）时隐藏 TabBar，
        // 否则页面底部按钮被 TabBar 盖住（点「完成，返回」会误触 Tab）。
        ZStack(alignment: .bottom) {
            Group {
                if selectedTab == TabId.settings.rawValue {
                    makeSettingsTab()
                } else if selectedTab == TabId.placeholder.rawValue {
                    HomePlaceholderView(appName: spec.identity.name,
                                        theme: capabilities.theme)
                } else if let ref = spec.plugins.first(where: { $0.id == selectedTab }),
                          let pluginType = PluginRegistry.plugin(for: ref.id) {
                    pluginEntry(pluginType, ref)
                } else if let first = spec.plugins.first,
                          let pluginType = PluginRegistry.plugin(for: first.id) {
                    pluginEntry(pluginType, first)
                } else {
                    HomePlaceholderView(appName: spec.identity.name,
                                        theme: capabilities.theme)
                }
            }

            // 原型版自绘 TabBar：仅 tab 根页面显示（插件二级页面隐藏）
            if !isPluginSubpage {
                ProtoTabBar(selected: $selectedTab,
                            tabs: tabItems,
                            accent: capabilities.theme.accent)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isPluginSubpage)
        .onReceive(NotificationCenter.default.publisher(for: .pluginSubpageDepth)) { note in
            let depth = note.userInfo?["depth"] as? Bool ?? false
            if isPluginSubpage != depth {
                isPluginSubpage = depth
            }
        }
        .onChange(of: selectedTab) { _ in
            isPluginSubpage = false   // 切 Tab 回根页面，恢复 TabBar
        }
    }

    /// 插件是否处于二级页面（NavigationStack path 非空）
    @State private var isPluginSubpage = false

    /// 插件 Tab 入口（深度变化走 NotificationCenter.pluginSubpageDepth 通知）
    @ViewBuilder
    private func pluginEntry(_ pluginType: any AppPlugin.Type, _ ref: AppSpec.PluginRef) -> some View {
        if let entry = pluginType.makeEntryView(context: context(for: ref)) {
            entry
        }
    }

    /// 「个人中心」Tab 视图
    @ViewBuilder
    private func makeSettingsTab() -> some View {
        QingliProtoSettingsView(appName: spec.identity.name,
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
                          zhongtai: capabilities.zhongtai)
    }

    /// Tab 定义（与 TabView tags 保持一致）
    private var tabItems: [(id: String?, title: String, icon: String?)] {
        var items: [(String?, String, String?)] = []
        for ref in spec.plugins {
            if let t = PluginRegistry.plugin(for: ref.id)?.manifest {
                items.append((ref.id, t.tabTitle, t.tabIcon))
            }
        }
        items.append((TabId.settings.rawValue, "个人中心", "person.fill"))
        return items
    }

    /// 触发订阅页（isPro 短路 + 防重入）
    /// row47修复（第二版）：上一版盲等 2 秒，但 splash 含开机视频时总时长 > 2s，
    /// 视频还在播订阅页就盖上来（用户复测「还是老样子，订阅页先出来」）。
    /// 现改事件驱动：QingliFactoryApp.finishSplashSequence 在 splash 淡出时广播
    /// .splashSequenceDidFinish，这里监听后再弹——顺序严格正确，不依赖时长估算。
    private func tryTriggerPaywall() {
        // UI 测试钩子：-uitest-no-paywall 彻底跳过订阅墙/挽留页弹窗。
        // 背景：R4 规则里「bootCount>=1 的未订阅用户每次冷启动都召回」，
        // 这会让截屏类 UI 测试被 fullScreenCover 盖住，测不到真实页面。
        if ProcessInfo.processInfo.arguments.contains("-uitest-no-paywall") {
            didTriggerPaywall = true
            seenPaywall = true
            return
        }
        guard entitlementReady, !didTriggerPaywall else { return }
        if capabilities.pay.isPro { return }   // 已订阅 → 什么都不弹
        // 引导未完成时不在此弹：QingliOnboardingFlow 末页自带 QingliProtoPaywallView 承接，
        // 此处再弹会 fullScreenCover 盖住引导页（实测：reset 后 bootCount>=1 的
        // 状态下订阅墙挡死引导页，测试「下一步不可点」）。
        if needsOnboarding { return }
        let hasOnboarding = !(spec.onboarding?.pages?.isEmpty ?? true)
        // Bug表R4：未订阅用户每次冷启动都要拉起订阅墙（此前只有「有订阅历史」或
        // 「首次+无引导页」才弹 → 有引导页的产品二次启动未订阅用户什么都不弹）。
        // 互斥三路：
        //   ① 老用户（有订阅历史，含到期未续）→ 每次冷启动召回；
        //   ② 非首次启动（bootCount>=1）且未订阅 → 补弹（含引导期关闭过订阅页的）；
        //   ③ 无引导页配置的首启 → 直接弹（没有引导末页订阅页承接）。
        //   有引导页配置的首启（bootCount==0 && hasOnboarding）→ 不在此弹，
        //   由引导末页自带的 QingliProtoPaywallView 承接，避免订阅墙盖住引导页。
        markBootedIfNeeded()
        let isFirstLaunchWithOnboarding = hasOnboarding && bootCount == 0
        if capabilities.pay.hasSubscriptionHistory || bootCount >= 1
            || (!seenPaywall && !isFirstLaunchWithOnboarding) {
            didTriggerPaywall = true
            // 归因门（移植文档 §6）：sale 功能开启时等首个归因结果（最多 3s）——
            // 归因先回来零等待；超时按非广点通先弹常规墙（后续靠落盘+原地刷新纠正）。
            // 未配置中台 / sale 关闭 → 门直接放行，行为与现状完全一致。
            if spec.monetization.isSaleEnabled && capabilities.zhongtai.isConfigured
                && !attributionResolved {
                NSLog("[Paywall] 判定 归因门=未决 武装3s超时")
                armAttributionTimeoutOnce()
                return   // 等 resolveAttributionGate() 或归因通知补触发
            }
            presentPaywallWhenSplashDone()
        }
    }

    /// 解除归因门并补一次弹墙判定（通知与超时双信号，先到先解除；移植文档 §6 规则9）
    private func resolveAttributionGate() {
        guard !attributionResolved else { return }
        attributionResolved = true
        // 只在「墙本来就该弹但被归因门挂起」时补弹（didTriggerPaywall 已置位即挂起中）
        if didTriggerPaywall, !showPaywall, !needsOnboarding {
            presentPaywallWhenSplashDone()
        }
    }

    /// 3s 超时兜底，只武装一次（§6：先到先解除并补调弹墙判定）
    private func armAttributionTimeoutOnce() {
        guard !attributionTimeoutArmed else { return }
        attributionTimeoutArmed = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard !attributionResolved else { return }
            NSLog("[Paywall] 归因门 超时 → 按非广点通弹常规墙")
            resolveAttributionGate()
        }
    }

    /// 弹墙瞬间的渠道判定（移植文档 §6 + §6.1 修复3）：
    /// sale 功能开启 且 归因平台命中 sale_platforms。每次弹墙读实时值，单一判定点。
    /// platform 为 nil/空串/未预期平台一律不命中；先 trim 精确命中，再 contains("广点通") 兜底
    /// （上游可能返回「广点通-信息流」等带前后缀变体，精确比较会漏）。
    private var isSaleAttributed: Bool {
        let mon = spec.monetization
        guard mon.isSaleEnabled else { return false }
        guard let platform = capabilities.zhongtai.marketingPlatform?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !platform.isEmpty else { return false }
        if mon.sale_platforms.contains(platform) { return true }
        return mon.sale_platforms.contains { $0.contains("广点通") } && platform.contains("广点通")
    }

    /// 归因未决加载态（移植文档 §6.2）：sale 开启且已配中台但归因还没落地 →
    /// 订阅墙价格区显示占位、禁购——任何渠道用户都见不到错误金额（12-03 终修：
    /// 「落盘+原地切墙」只保证最终变对，不保证从不闪错）。
    /// 未开 sale / 未配中台恒 false：自然量与旧配置包价格立即显示，零延迟。
    private var pendingGate: Bool {
        spec.monetization.isSaleEnabled
            && capabilities.zhongtai.isConfigured
            && !attributionResolved
    }

    /// 只读 Binding：传给订阅页的 pricePending（宿主解除时 onReceive 触发重渲染）
    private var pricePendingBinding: Binding<Bool> {
        Binding(get: { pendingGate }, set: { _ in })
    }

    /// row47：订阅墙等 splash 真正结束后再弹（事件驱动）。
    /// - splash 已结束（通知已发过/无 splash 配置）→ 立即弹；
    /// - splash 播放中 → 挂起，收到 .splashSequenceDidFinish 再弹；
    /// - 兜底：万一 splash 卡死不发通知（视频解码失败等极端情况），8s 后强制弹，
    ///   保证订阅墙不会永远不出现。
    /// @State 写入走闭包直接捕获（struct 无 weak，self 是值类型可安全持有；
    /// observer 与定时器只在启动期存活，不构成常驻引用）。
    private func presentPaywallWhenSplashDone() {
        var splashConfigured = false
        if let ob = spec.onboarding, ob.splash != nil || ob.splash_video != nil {
            splashConfigured = true
        }
        guard splashConfigured else {
            showPaywall = true
            return
        }
        var fired = false
        let fire: () -> Void = {
            guard !fired else { return }
            fired = true
            showPaywall = true
        }
        // 通知监听（splash 淡出时 QingliFactoryApp 广播）
        let observer = NotificationCenter.default.addObserver(
            forName: .splashSequenceDidFinish, object: nil, queue: .main) { _ in
            fire()
        }
        // 兜底定时器：splash 异常卡死时仍能弹出（正常路径下通知先到，fired 短路定时器）
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) {
            NotificationCenter.default.removeObserver(observer)
            fire()
        }
    }

    /// 首次启动结束时计数置 1（在权益查询后调用，保证第二次启动时已可见）
    private func markBootedIfNeeded() {
        if bootCount == 0 {
            // 首次启动：本次不补弹（引导末页有订阅页），计数在引导完成时落 1；
            // 若无引导页配置则立即落 1。
            if spec.onboarding?.pages?.isEmpty ?? true {
                UserDefaults.standard.set(1, forKey: "ql.appBootCount")
            }
        }
    }

    /// 挽留页门控：配置开启 + 未购过挽留 + 无订阅历史。
    /// 挽留价是首期优惠；有订阅历史（含到期未续）的用户已无首期资格、
    /// 实扣原价——展示「低价体验」即误导，故此类用户不弹挽留页。
    private var shouldOfferRetention: Bool {
        // UI 测试钩子：-uitest-no-paywall 一并跳过挽留页（限时特惠）
        if ProcessInfo.processInfo.arguments.contains("-uitest-no-paywall") { return false }
        return paywallConfig.retentionEnabled && !purchasedRetentionOnce
            && !capabilities.pay.hasSubscriptionHistory
    }

    /// 常规订阅墙配置（挽留页复用它的价格/协议字段）。
    private var paywallConfig: QingliPaywallConfig { paywallConfig(sale: false) }

    /// 构造订阅墙配置（移植文档 §6）：
    /// sale=true = 渠道低价墙（广点通首周 ¥1.8，独立订阅组）。两堵墙版式/文案相同，
    /// 只有首期价与购买商品不同（续费价沿用 weekly_renew，sale 商品续费价同主商品）。
    /// §6.1 修复4 说明：本仓底部价格说明是 QingliPaywallView.priceText 从价格数据源现拼的
    ///（无静态 plan_note 文案字段），取价已按 isSaleWall 切换 → 文案金额天然随墙替换。
    private func paywallConfig(sale: Bool) -> QingliPaywallConfig {
        let mon = spec.monetization
        let isTrial = mon.strategy == "free_trial"
        // Double 格式化去尾零（1.8 → "¥1.8"）
        let intro: String
        if isTrial {
            intro = ""
        } else if sale {
            intro = formattedCNY(mon.sale_weekly_intro)
        } else {
            intro = "¥\(mon.weekly_intro)"
        }
        return QingliPaywallConfig(appName: spec.identity.name,
                      plusName: spec.brand.plus_name,
                      welcome: mon.paywall_copy.welcome,
                      features: mon.paywall_copy.features,
                      strategy: mon.strategy,
                      introPrice: intro,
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
                      // 单一分流点：sale 墙传 sale 商品 id，常规墙 nil（买主商品）
                      purchaseProductID: sale ? mon.sale_product_id : nil)
    }

    /// Double 金额 → "¥1.8" 形态（去尾零：1.8→"¥1.8"，整 2.0→"¥2"）
    private func formattedCNY(_ value: Double) -> String {
        let v = value.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(value)) : String(value)
        return "¥" + v
    }

    /// 为插件构建上下文（说明书配置段 + 能力层）
    private func context(for ref: AppSpec.PluginRef) -> PluginContext {
        PluginContext(pluginID: ref.id,
                      config: ref.config ?? [:],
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

/// 原型版个人中心 → 壳层订阅墙的通知（BaseComponents 不能反向 import 主工程）
extension Notification.Name {
    static let protoOpenPaywall = Notification.Name("proto.open.paywall")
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
