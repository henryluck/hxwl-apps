import AdServices
// ASIdentifierManager 在 AdSupport 框架（AdServices 只有归因 token API；计划漏了这条 import）
import AdSupport
import AMapUI
import AppTrackingTransparency
import Capabilities
import CoreKit
import GuardianCore
import GuardianKit
import SwiftUI
import UIKit

#if canImport(AdsGDT)
import AdsGDT
#endif
#if canImport(AdsJuliang)
import AdsJuliang
#endif
#if canImport(RiskShumeng)
import RiskShumeng
#endif

/// 组合根（契约 §4：唯一知道 Integrations 的地方是壳层；本阶段未接地图——Task 30 接 AMapUI）。
/// 权益读取是 EntitlementStore(PayService)（Task 28：StoreKit 2 + 服务端 V2 验单）。
@MainActor
final class AppContainer: ObservableObject {
    let spec: AppSpec
    let adhead: AdheadBuilder
    let api: EncryptedAPIClient
    let zhongtaiClient: ZhongtaiClient?
    let zhongtai: any ZhongtaiService
    let runtime: ZhongtaiRuntime?
    let session: SessionStore
    let entitlement: any EntitlementReading
    /// Task 28：订阅与 IAP 全链路（UI 测试下为 FakePayService）
    let payService: any PayService
    /// Task 29：Apple 登录与家庭业务服务
    let accountService: AccountService
    let familyService: FamilyService
    /// Task 30：地图能力（协议在 Capabilities，实现是 AMapUI；UI 测试下用 Null）
    let mapService: any MapService
    let mapViews: any MapViews
    /// Task 33：相机扫码（--ui-test 下 Null，不弹相机权限）
    let qrScan: any QRScanService
    let router: AppRouter
    let permissions: PermissionSequencer
    /// Task 37：位置上报服务与两步授权编排（--ui-test 下构造真类但不启动）
    let locationService: LocationService
    let locationCoordinator: LocationPermissionCoordinator
    /// 组合根单例（AppDelegate 取 NotificationService 用；App 本就单实例）
    static var shared: AppContainer?
    /// Task 42：通知编排（授权后的远程注册、令牌上报、前台呈现/点击跳转解析）
    let notificationService: NotificationService
    /// 订阅页内容工厂（契约 §9 签名逐字）；本任务放占位页，Task 28 换真实订阅页。
    let paywallContent: @MainActor (PaywallSource, @escaping (PaywallOutcome) -> Void) -> AnyView

    /// 启动流程状态（BootFlow reducer 的宿主）
    @Published var bootState = BootState.initial

    /// 启动页最短展示时长（秒）：启动视频 splash.mp4 单次播放 3.6 秒，播完停在品牌画面。
    /// 回访用户此前权益就绪即自动进主流程，启动页一闪而过（12.31 表 row 59）——至少让动效播完。
    static let minimumSplashDuration: TimeInterval = 3.6
    /// 回访用户在启动页等待会话预取的总时长上限（自 boot 起算，秒）：弱网到点即放行，
    /// 不把启动页挂死；未完成时预取任务在后台继续并派发 .sessionChanged。
    static let splashSessionWaitLimit: TimeInterval = 6.0
    /// 启动页并行跑的会话预取（登录/凭证复核/bootstrap）是否已出结论（含 .sessionChanged 派发）
    private var sessionPrefetchFinished = false

    /// Debug 连测试环境、Release 连正式环境（spec §5.1；编译条件只在壳层出现）
    static var isDebugBuild: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    init() {
        // —— spec：bundle spec.json + git 忽略的 spec.local.json 深合并（契约 §1）——
        let spec: AppSpec = {
            guard let url = Bundle.main.url(forResource: "spec", withExtension: "json"),
                  let data = try? Data(contentsOf: url) else {
                fatalError("spec.json 缺失或格式错误，无法启动装配")
            }
            var merged = data
            if let localURL = Bundle.main.url(forResource: "spec.local", withExtension: "json"),
               let localData = try? Data(contentsOf: localURL) {
                merged = (try? SpecMerger.merge(baseData: data, localData: localData)) ?? data
            }
            guard let decoded = try? JSONDecoder().decode(AppSpec.self, from: merged) else {
                fatalError("spec.json 解析失败，无法启动装配")
            }
            return decoded
        }()
        self.spec = spec

        // —— 设备画像 + adhead（设备信息在组合根读取；GuardianCore 不碰 UIKit）——
        var systemInfo = utsname()
        uname(&systemInfo)
        let machine = Mirror(reflecting: systemInfo.machine).children.reduce(into: "") { result, element in
            guard let value = element.value as? Int8, value != 0 else { return }
            result.append(Character(UnicodeScalar(UInt8(value))))
        }
        let deviceKey = "zaizhe.deviceId"
        let deviceId: String = {
            if let existing = KeychainStore.get(deviceKey) { return existing }
            let fresh = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            KeychainStore.set(fresh, for: deviceKey)
            return fresh
        }()
        let zt = spec.integrations?.zhongtai
        let adhead = AdheadBuilder(profile: DeviceProfile(
            phone: machine,
            model: UIDevice.current.model,
            systemVersion: UIDevice.current.systemVersion,
            deviceId: deviceId,
            appVersion: spec.identity.version,
            appVersionCode: spec.identity.build,
            prdId: zt?.prdId ?? "",
            channel: zt?.channel ?? 61,
            packageName: Bundle.main.bundleIdentifier ?? "",
            idfa: "",
            digitalUnionId: "none"))
        self.adhead = adhead

        // —— 加密 API 客户端（tokenProvider 直读 Keychain，避免与 SessionStore 构造环）——
        #if DEBUG
        let uiTestSession: URLSession? = {
            guard UITestSupport.isActive else { return nil }
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [StubURLProtocol.self]
            return URLSession(configuration: configuration)
        }()
        #else
        let uiTestSession: URLSession? = nil
        #endif
        let api = EncryptedAPIClient(
            config: .init(baseURL: URL(string: zt?.baseURL(isDebug: Self.isDebugBuild)
                                          ?? "http://127.0.0.1:8000")!,
                          aesKey: zt?.aesKey ?? "0123456789abcdef",
                          aesIv: zt?.aesIv ?? "abcdef0123456789"),
            adhead: adhead,
            session: uiTestSession ?? .shared,
            tokenProvider: SessionStore.keychainTokenProvider)
        self.api = api

        // —— 会话（权益真实值在 zhongtai 就绪后构造，见下方 Task 28 段）——
        let session = SessionStore(client: api)
        self.session = session

        // —— 天枢客户端与运行时（--ui-test 关闭真实调用：运行时不启动、厂商 SDK 不装配）——
        #if DEBUG
        let uiTestActive = UITestSupport.isActive
        #else
        let uiTestActive = false
        #endif
        let zhongtaiConfigured = (zt?.prdId.isEmpty == false) && (zt?.baseURL.isEmpty == false)

        var gdtCaidProvider: (@Sendable () -> [String: Any]?)?
        #if canImport(AdsGDT)
        if !uiTestActive, let gdt = spec.integrations?.ads?.gdt,
           !gdt.actionSetId.isEmpty, !gdt.secretKey.isEmpty {
            // 广点通转化归因：初始化须在中台归因前（对接文档；归因 SDK 采 CAID）
            GDTAttribution.setup(actionSetId: gdt.actionSetId, secretKey: gdt.secretKey)
            gdtCaidProvider = { GDTAttribution.caidMap() }
            Log.info("[GDT] 转化归因初始化完成")
        }
        #endif

        #if canImport(AdsJuliang)
        if !uiTestActive, zhongtaiConfigured {
            // 巨量引擎归因采集：无凭据，ATT 授权后的 IDFA 采集开关在 TrackingPermission.onAuthorized
            JuliangAttribution.setup(userId: UIDevice.current.identifierForVendor?.uuidString)
            TrackingPermission.onAuthorized = { JuliangAttribution.enableIdfa() }
            Log.info("[Juliang] 冷启动上报已发起")
        }
        #endif

        // 数盟信号（ATT IDFA 解析 + 数盟 CDID/IDFA 回退 + IDFV）：数盟装配时经闭包注入
        var shumengInUse = false
        #if canImport(RiskShumeng)
        shumengInUse = !uiTestActive && zhongtaiConfigured
        // 镜像种子：duIDFA/cdid 是 @MainActor 属性，init 在主 actor 上先同步一次
        if shumengInUse {
            ShumengMirror.lock.lock()
            ShumengMirror.idfa = ShumengService.shared.duIDFA
            ShumengMirror.cdid = ShumengService.shared.cdid
            ShumengMirror.lock.unlock()
        }
        #endif
        let deviceSignals: (@Sendable () -> ZhongtaiDeviceSignals?)?
        if shumengInUse {
            // IDFV 在安装期内不变：init（主 actor）先取一次再捕获——@Sendable 闭包直读
            // UIDevice.current.identifierForVendor 是 Swift 6 前置警告
            let idfv = UIDevice.current.identifierForVendor?.uuidString
            deviceSignals = {
                var idfa: String?
                var authorized = false
                if ATTrackingManager.trackingAuthorizationStatus == .authorized {
                    let value = ASIdentifierManager.shared().advertisingIdentifier.uuidString
                    if !value.hasPrefix("00000000-") { idfa = value; authorized = true }
                }
                var shumengIDFA: String?
                var cdid: String?
                #if canImport(RiskShumeng)
                // 读镜像（本闭包 @Sendable，跑在并发执行器上；直读 @MainActor 属性是隔离错误）
                ShumengMirror.lock.lock()
                let du = ShumengMirror.idfa
                let mirrorCDID = ShumengMirror.cdid
                ShumengMirror.lock.unlock()
                // 数盟回传全零 IDFA 视为无 IDFA（修复轮 E1，计划 -c13 口径：镜像存原始值，
                // 过滤在消费侧）：idfa 回退与 idfaFromShumeng 都用过滤后的值
                let shumengFiltered = du.flatMap { $0.hasPrefix("00000000-") ? nil : $0 }
                if idfa == nil { idfa = shumengFiltered }
                shumengIDFA = shumengFiltered
                cdid = mirrorCDID
                #endif
                return ZhongtaiDeviceSignals(idfa: idfa, idfaAuthorized: authorized,
                                             idfaFromShumeng: shumengIDFA != nil,
                                             shumengCDID: cdid,
                                             idfv: idfv)
            }
        } else {
            deviceSignals = nil
        }

        let zhongtaiClient: ZhongtaiClient? = zhongtaiConfigured ? ZhongtaiClient(
            client: api,
            adhead: adhead,
            caidProvider: gdtCaidProvider,
            deviceSignals: deviceSignals,
            userAgentProvider: { UserAgentFetcher.shared.ua },
            eventQueue: .shared
        ) : nil
        self.zhongtaiClient = zhongtaiClient
        let zhongtai: any ZhongtaiService = zhongtaiClient ?? NullZhongtaiService()
        self.zhongtai = zhongtai

        // —— Task 28：订阅与权益（真实 PayService + EntitlementStore，替换占位）——
        // UI 测试不得构造 StoreKitPayService：它会启动 Transaction.updates 监听与商品加载
        // （FakePayService 在 Capabilities 里是 #if DEBUG；Release 分支照本文件既有的
        // #if DEBUG/#else 模式直配真实现——收尾 Task 44 release-check 首次暴露）
        #if DEBUG
        let payService: any PayService = uiTestActive
            ? Capabilities.FakePayService()
            : StoreKitPayService(
                zhongtai: zhongtai,
                weeklyProductID: spec.monetization?.weekly_product_id ?? "",
                yearlyProductID: spec.monetization?.yearly_product_id ?? "",
                legacyLifetimeProductID: spec.monetization?.lifetime_product_id ?? "")
        #else
        let payService: any PayService = StoreKitPayService(
            zhongtai: zhongtai,
            weeklyProductID: spec.monetization?.weekly_product_id ?? "",
            yearlyProductID: spec.monetization?.yearly_product_id ?? "",
                legacyLifetimeProductID: spec.monetization?.lifetime_product_id ?? "")
        #endif
        self.payService = payService
        // 先落局部量再赋属性：familyService 构造要传 EntitlementStore（存储属性 entitlement
        // 的类型是 any EntitlementReading，宽于 EntitlementRefreshing，直接传编不过）
        let entitlementStore = EntitlementStore(pay: payService)
        self.entitlement = entitlementStore

        // 归因 uaWeb 用：启动即取一次 WebView UA（失败该次归因不带，不阻塞）
        if zhongtaiConfigured, !uiTestActive {
            UserAgentFetcher.shared.fetch()
        }

        var runtime: ZhongtaiRuntime?
        if zhongtaiClient != nil, !uiTestActive {
            var sig = ZhongtaiRuntime.Signals()
            // 修复轮 A：启动只消费既有 ATT 决策（spec §5.3 冷启动不弹任何系统弹窗）；
            // notDetermined → 门控保持关闭，ATT 请求权在 PermissionSequencer
            //（订阅页门后 通知→ATT），出结果经 onATTDecided → handleATTDecided 续归因。
            sig.attDecider = { await TrackingPermission.consumeExistingDecision() }
            // CAID 就绪探针：只在 GDT 已装配时注入——nil 时探针恒 false 会白等 2s
            if let caid = gdtCaidProvider {
                sig.caidReady = { caid() != nil }
            }
            #if canImport(RiskShumeng)
            if shumengInUse {
                let prd = zt?.prdId ?? ""
                sig.setupShumeng = { ShumengService.shared.setup(prdId: prd) }          // start() 触发
                sig.retryShumeng = { ShumengService.shared.retryIfNeeded(prdId: prd) }  // 网络恢复重试
                sig.shumengCDID = { ShumengService.shared.cdid }
            }
            #endif
            let built = ZhongtaiRuntime(zhongtai: zhongtaiClient!, signals: sig, eventQueue: .shared)
            runtime = built
            #if canImport(RiskShumeng)
            if shumengInUse {
                // CDID 到达：已登录立即补报数盟 id + 推进归因门控（2s 超时兜底在前）；
                // 同时把到达值写进 ShumengMirror（deviceSignals 闭包从镜像读）
                ShumengService.shared.onCDID = { [weak built] cdid in
                    if let cdid {
                        ShumengMirror.lock.lock(); ShumengMirror.cdid = cdid; ShumengMirror.lock.unlock()
                    }
                    Task { @MainActor in built?.shumengCDIDArrived() }
                }
                // IDFA 到达：原样镜像（可能 nil/全零串，deviceSignals 自行过滤）
                ShumengService.shared.onIDFA = { idfa in
                    ShumengMirror.lock.lock(); ShumengMirror.idfa = idfa; ShumengMirror.lock.unlock()
                }
            }
            #endif
            // 锚点回传（8.4.3）：code 白名单来自归因响应，发送走中台行为回传
            AnchorReporter.shared.codesProvider = { [weak zhongtaiClient] in
                zhongtaiClient?.customizeCodes ?? []
            }
            AnchorReporter.shared.send = { [weak zhongtaiClient] code, value in
                try await zhongtaiClient?.reportBehavior(code: code, value: value)
            }
        }
        self.runtime = runtime

        // —— 权限序列（--ui-test 下注入 no-op，不弹系统弹窗）——
        #if DEBUG
        let permissions: PermissionSequencer = uiTestActive
            ? PermissionSequencer(notificationGranter: { true }, attDecider: {})
            : PermissionSequencer()
        #else
        let permissions = PermissionSequencer()
        #endif
        self.permissions = permissions
        // 修复轮 A：权限序列 ATT 步骤出结果（拒绝也算已决定）→ 通知运行时续归因。
        // 只捕获局部量，不捕获 self（paywallContent 仍是最后一个初始化的存储属性）。
        permissions.onATTDecided = { [weak runtime] in runtime?.handleATTDecided() }

        // —— 位置上报与两步授权（Task 37；registerDevice 由 Task 42 的 NotificationService 接）——
        // --ui-test 下 LocationService 仍构造（队列/订阅照常），但 startIfParent 内部短路不启动采样。
        let locationService = LocationService(api: api, session: session)
        self.locationService = locationService

        // —— 路由与订阅页内容工厂 ——
        // 顺序（跨计划裁定）：paywallContent 是最后一个存储属性，赋值放在 init 最末；
        // 全部存储属性初始化完成后才允许在逃逸闭包里捕获 self——所以
        // `router.onPaywallFinished`（捕获 self）必须排在 paywallContent 之后。
        let router = AppRouter()
        self.router = router
        // —— Task 29：Apple 登录与家庭业务服务 ——
        // familyService 不自持快照副本：snapshot/me 读 session（单一事实源，R-iOS-26）；
        // 9021 → session.signOut()，9020 → entitlementStore.refresh()（修复轮 F1：
        // refresh 返回即完成同步，路由按 LockPolicy 决定是否拉订阅页）
        let accountService = AccountService(api: api, session: session)
        self.accountService = accountService
        // 方案 A：无令牌启动 / 9021 清令牌后，SessionStore 经此闭包换设备匿名会话
        session.anonymousSignIn = { [weak accountService] in
            guard let accountService else { throw APIError(code: 9000, message: "服务未就绪") }
            return try await accountService.signInAnonymously()
        }
        let familyService = FamilyService(api: api, session: session, entitlement: entitlementStore)
        self.familyService = familyService
        // —— Task 30：高德地图实现 ——
        // UI 测试用 Null（无高德 Key 依赖、不建真图）；正常分支装配高德实现。
        // 构造只登记 key，不触 SDK（隐私同意/配置在首启队列放行时进行，R-iOS-16）。
        let amapKey = spec.integrations?.amap?.key ?? ""
        #if DEBUG
        let mapService: any MapService = uiTestActive ? NullMapService() : AMapMapService(key: amapKey)
        let mapViews: any MapViews = uiTestActive ? NullMapViews() : AMapViews(key: amapKey)
        #else
        let mapService: any MapService = AMapMapService(key: amapKey)
        let mapViews: any MapViews = AMapViews(key: amapKey)
        #endif
        self.mapService = mapService
        self.mapViews = mapViews
        // —— Task 33：相机扫码（--ui-test 下 Null，不弹相机权限）——
        #if DEBUG
        let qrScan: any QRScanService = uiTestActive ? NullQRScanService() : AVQRScanService()
        #else
        let qrScan: any QRScanService = AVQRScanService()
        #endif
        self.qrScan = qrScan
        // Task 37：两步授权编排（router 就绪后才可构造；保持「paywallContent 是最后一个
        // 初始化的存储属性」的既有裁定）。
        let locationCoordinator = LocationPermissionCoordinator(
            session: session, permissions: permissions,
            locationService: locationService, router: router)
        self.locationCoordinator = locationCoordinator
        // —— Task 42：通知编排（registerDevice 由它接；DeviceProfile 复用 adhead.profile）——
        // 构造在 locationCoordinator 之后、paywallContent 之前，保持「paywallContent 最后
        // 赋值」的既定裁定；UNUserNotificationCenter delegate 在其 init 里注册。
        let notificationService = NotificationService(familyService: familyService,
                                                       deviceProfile: adhead.profile)
        self.notificationService = notificationService
        // Task 28：订阅页真实内容（契约 §9 签名不变）。
        // 计划按「[weak self] 可捕获」书写——实际编译器要求：paywallContent 自身初始化完成前，
        // self 不可被任何逃逸闭包捕获（definite initialization）。改捕获 init 内同名局部量
        // （spec/payService/router，与存储属性同对象），语义等价且不依赖 self。
        paywallContent = { source, onOutcome in
            AnyView(
                PaywallView(
                    pay: payService,
                    config: PaywallPlanConfig(
                        weeklyProductID: spec.monetization?.weekly_product_id ?? "",
                        weeklyRenewPrice: spec.monetization?.weekly_renew_price ?? 48,
                        weeklyIntroPrice: spec.monetization?.weekly_intro_price ?? 8,
                        yearlyProductID: spec.monetization?.yearly_product_id ?? "",
                        yearlyPrice: spec.monetization?.yearly_price ?? 198),
                    onOutcome: onOutcome))
        }
        router.onPaywallFinished = { [weak self] outcome in
            self?.dispatch(.paywallClosed(outcome))
        }
        // Task 42：组合根单例登记（AppDelegate 经 AppContainer.shared 转发 APNs 令牌）。
        // 必须在全部存储属性初始化完成后（init 末尾）——完成前引用 self 是编译错误，
        // 与「router.onPaywallFinished（捕获 self）排在 paywallContent 之后」同一口径。
        Self.shared = self
    }

    // MARK: - 启动编排（spec §5.3）

    func dispatch(_ event: BootEvent) {
        BootFlow.reduce(&bootState, event)
    }

    /// 修复轮 B：冷启动还原 bootState——把持久引导完成态（UserDefaults `finishedOnboarding`）
    /// 同步进 reducer。必须在 ui-test `--reset-state` 之后、首个事件派发之前调用
    /// （reset 会清掉该键），否则老用户 `onboardingFinished` 恒 false：进 `.guides` 后
    /// `.guidesFinished` 只挂在 onChange(of: finishedOnboarding) 的值变化上（已 true 不再变）
    /// → 永久卡死引导页。
    static func restoredBootState(defaults: UserDefaults) -> BootState {
        BootState.restored(onboardingFinished: defaults.bool(forKey: "finishedOnboarding"))
    }

    /// RootView `.task` 调用一次：天枢运行时启动（不等网络）→ 等权益就绪（≤1.5 秒）→ 会话预取。
    func boot() async {
        #if DEBUG
        // 修复轮 I-1：重置引导/会话状态脱离 --ui-test 门——`resetStateIfNeeded` 自带
        // `shouldResetState` 守卫、与桩后端无关；LaunchUITests 只传 `--reset-state`
        // （保持「无后端」测试性质，不加 --ui-test），重置必须真实执行。位置必须在
        // `restoredBootState` 之前，否则上次落盘的 finishedOnboarding=true 被还原成
        // .main 直达、引导冒烟必超时。
        UITestSupport.resetStateIfNeeded()
        if UITestSupport.isActive {
            UITestSupport.installIfNeeded(spec: spec)
            // 走查捷径要在桩后端 reset 之后预置「已入家庭」状态
            UITestSupport.prepareOpenShortcutIfNeeded()
            UITestSupport.prepareTabShortcutIfNeeded()
            UITestSupport.prepareExpiredTokenIfNeeded()
            UITestSupport.preparePendingSOSIfNeeded()
            // Task 25 装配提醒②：--ui-test 下批量队列发送通道换成不发网络的闭包
            //（ZhongtaiClient.init 会在 init 后经 Task 把 sender 换成真实通道——
            // boot 晚于该 Task 执行，此处赋值最终生效；否则 sender 每 15 秒空转并把事件退回队列）
            EventBatchQueue.shared.sender = { _ in }
        }
        #endif
        // 修复轮 B：同步持久引导完成态（在 reset 之后、首个事件之前）。
        bootState = Self.restoredBootState(defaults: .standard)
        // Task 25 装配提醒①：新的 ZhongtaiRuntime.start() 不再调 NetworkMonitor.start()，
        // 壳层必须自启网络监视（否则 $network_type 恒 Unknown 且登录的网络恢复重试不触发）。
        NetworkMonitor.shared.start()
        runtime?.start()   // 天枢运行时启动：登录 → 数盟上报 → 归因门控 → $AppStart → 心跳
        // R-iOS-39（Task 26 审查留下的接线）：onPathSatisfied 是单闭包且已被运行时 start()
        // 占用——只能包一层不能覆盖：先调运行时原闭包（登录/数盟恢复重试），再在会话
        // 停在 .unknown 且令牌仍在（启动 bootstrap 因网络失败）时切主 actor 重试
        // session.bootstrap() 并派发 .sessionChanged 刷新根视图（bootstrap 自带重入防护）
        let runtimeOnPathSatisfied = NetworkMonitor.shared.onPathSatisfied
        NetworkMonitor.shared.onPathSatisfied = { [weak self] in
            runtimeOnPathSatisfied?()
            guard let self else { return }
            Task { @MainActor in
                guard Self.shouldRetryBootstrap(state: self.session.state,
                                                hasToken: self.session.hasToken) else { return }
                await self.session.bootstrap()
                self.dispatch(.sessionChanged(self.session.state))
            }
        }
        // 12.31 表 row 58 / 59：冷启动「今日动态先空后补」+「启动页一闪而过」。
        // 会话预取（Debug 开发登录 / Apple 凭证复核 / bootstrap 拉快照）从串行改成与启动页
        // 动效并行：启动页展示期间就把会话结论与快照准备好；回访用户放行前等它落地（有上限），
        // 进入主流程时 mainContent 不再先渲染 .unknown 加载页或空快照。
        let isReturningUser = bootState.onboardingFinished
        let bootStartedAt = Date()
        sessionPrefetchFinished = false
        let prefetch = Task { @MainActor [weak self] in
            guard let self else { return }
            // Task 29：Debug 开发登录（--dev-login + ZAIZHE_DEV_IDENTITY_TOKEN，契约 §9）
            // 与 Apple 凭证复核（R-iOS-37：revoked/notFound/transferred → session.signOut()）。
            #if DEBUG
            _ = try? await self.accountService.devLoginIfRequested()   // --ui-test 下由 StubURLProtocol 应答 family/session
            #endif
            await self.accountService.verifyAppleCredentialOnLaunch()
            await self.session.bootstrap()
            self.dispatch(.sessionChanged(self.session.state))
            self.sessionPrefetchFinished = true
        }
        // Splash：等权益就绪，最多 1.5 秒（spec §5.3）
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline {
            if entitlement.isReady { break }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        // 回访用户（引导已完成）：启动页至少展示 minimumSplashDuration（让启动视频播完，
        // 12.31 表 row 59「一闪而过」），并等会话预取落地（总时长上限 splashSessionWaitLimit，
        // 弱网到点即放行，不把启动页挂死）。首启用户照旧停留等点击「开始」，不在这里延时。
        if isReturningUser {
            let remaining = Self.minimumSplashDuration - Date().timeIntervalSince(bootStartedAt)
            if remaining > 0 {
                try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
            }
            let waitDeadline = bootStartedAt.addingTimeInterval(Self.splashSessionWaitLimit)
            while !sessionPrefetchFinished && Date() < waitDeadline {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        if entitlement.isReady {
            dispatch(.entitlementReady(entitlement.status))
        } else {
            dispatch(.splashTimeout)
            // 修复轮（Task 28 C0，R-iOS-35）：超时放行 ≠ 权益复核放弃。StoreKit 冷启动
            // （尤其弱网）权益复核可能晚于 1.5 秒到账——另起有界轮询（≤10 秒、每 100ms），
            // 就绪即补派发 .entitlementReady。reducer 对非 splash 阶段只更新 entitlement
            // 不改阶段：引导期内到账 → 引导「继续」按真实三态弹订阅页（R-iOS-33 新语义：
            // 未订阅也算就绪）；已进 main 的老用户只回填三态、不弹订阅页。
            // 不阻塞 boot()（session.bootstrap 照常）；--ui-test 下桩恒就绪，本 Task 立即退出。
            Task { [weak self] in
                let deadline = Date().addingTimeInterval(10)
                while Date() < deadline {
                    guard let self else { return }
                    if self.entitlement.isReady {
                        if self.bootState.entitlement == nil {
                            self.dispatch(.entitlementReady(self.entitlement.status))
                        }
                        return
                    }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }
        }
        // 首启用户保持原口径：boot() 返回前会话预取已完成（RootView 随后跑权限序列）。
        // 回访用户已在上面等过（带上限），此处不再阻塞——即使超时未完成，预取任务也会
        // 在后台继续并派发 .sessionChanged。
        if !isReturningUser {
            await prefetch.value
        }
    }

    /// R-iOS-39：网络恢复后是否需要重试启动 bootstrap 的判据（静态纯函数，宿主可测）：
    /// `.unknown`（令牌在但启动时网络失败，结论未得出）要重试；方案 A 后无令牌 + `.notLoggedIn`
    /// 也是「匿名会话因网络失败没拿到」的中间态，同样重试（成功即 .noFamily）。
    /// 有令牌的 notLoggedIn / noFamily / inFamily 已有结论，重试只会白发请求。
    static func shouldRetryBootstrap(state: SessionState, hasToken: Bool) -> Bool {
        state == .unknown || (state == .notLoggedIn && !hasToken)
    }

    // MARK: - 消息（Task 40）

    /// 回复资格判定（附录 A；ActivityView/ParentFeedView 共用；R-rt-2：直接消费服务端 canReply）
    func replyEligibility(for item: FeedItem) -> ReplyContext? {
        guard let messageId = item.messageId else { return nil }
        let eligible: Bool
        switch FeedItemKind(serverKind: item.kind) {
        case .greet:
            eligible = MessageReplyRule.greetReplyEligible(canReply: item.canReply)
        case .peace:
            eligible = MessageReplyRule.peaceReplyEligible(canReply: item.canReply)
        default:
            return nil
        }
        guard eligible else { return nil }
        return ReplyContext(messageId: messageId, kind: item.kind,
                            senderName: item.whoName, body: item.body ?? "", templateId: item.templateId)
    }

    // MARK: - SOS（Task 41）

    /// R-rt-11：最近一次警示层「拨打电话」的 sos/get 结果是否仍待响应
    ///（rearmSOSAlertAfterDial 消费；详情拿不到时不回弹——状态未知不假设）
    private var lastSOSLookupStillPending = false

    /// SOS 警示层「拨打电话」：查详情拿发起人 → DialCenter（parent 样式，R-rt-10；
    /// 无号码 → noPhone 弹层；两者都经门控排在警示层关闭之后）。
    /// I-1（修复轮）：只有确认要弹拨号/无号码弹层（其关闭才会触发回弹消费）才记
    /// pending 判定；详情/发起人拿不到的兜底分支同时清掉回弹登记与 lookup 标志——
    /// 否则二者残留会让之后任意一个路由级 sheet 关闭时警示层幽灵重现。
    func sosCall(for sosId: Int) {
        Task { @MainActor in
            let item = try? await familyService.getSOS(sosId: sosId)
            guard let item, let snapshot = session.snapshot,
                  let sender = SnapshotQueries.member(userId: item.userId, in: snapshot) else {
                lastSOSLookupStillPending = false
                _ = router.takeSOSAlertReturnPending()
                router.showToast("暂无法获取发起人电话")   // 自拟（详情/成员都拿不到的兜底）
                return
            }
            lastSOSLookupStillPending = (item.state == "pending")
            DialCenter.requestCall(memberName: sender.displayName, phone: sender.phone,
                                   style: .parent, router: router)
        }
    }

    /// 拨号/无号码弹层关闭后（RootView `.sheet` onDismiss 调用）：有待回登记
    ///（「拨打电话」关闭来由）且求助仍待响应 → 重新登记呈现警示层；已响应或
    /// 详情拿不到 → 只丢弃待登记，不回弹。已有更新的警示登记（sosAlert != nil，
    /// 如回弹窗口内又到了新推送）时不回弹旧上下文——不覆盖新警示。
    func rearmSOSAlertAfterDial() {
        guard let context = router.takeSOSAlertReturnPending() else { return }
        guard lastSOSLookupStillPending else { return }
        guard router.sosAlert == nil else { return }
        router.showSOSAlert(sosId: context.sosId, senderName: context.senderName)
    }

    /// RootView `.sheet` onDismiss 的统一消费点（Task 41）：
    /// ① `afterSheetAction`（在屏弹层「关 A 开 B」的登记：SOS 详情「打电话」→ 拨号/
    ///    无号码弹层；「待响应求助」选择器选中 → 详情弹窗）——R-fam-16/17 不在同一
    ///    事务里换 presentedSheet，这里在弹层完全关闭后才 present；
    /// ② `rearmSOSAlertAfterDial`（警示层「拨打电话」的回弹登记，R-rt-11）；
    /// ③ `.legal`（版本信息弹层协议行 → App 内协议页，收尾 Task 43 R-wrap-10）。
    /// 各份登记在一次弹层会话里互斥（详情/选择器/协议行与警示层不会同时在屏），顺序消费无害。
    func consumeAfterSheetDismiss() {
        switch router.takeAfterSheetAction() {
        case .dial(let memberName, let phone, let style):
            DialCenter.requestCall(memberName: memberName, phone: phone,
                                   style: style, router: router)
        case .sosDetail(let sosId):
            router.presentSOS(sosId: sosId, incoming: false)
        case .legal(let kind):
            // 版本信息弹层的协议行（收尾 Task 43 R-wrap-10）：弹层完全关闭后再呈现协议页
            router.present(sheet: .legal(kind))
        case nil:
            break
        }
        rearmSOSAlertAfterDial()
    }
}

/// 数盟 @MainActor 属性（duIDFA/cdid）的锁保护镜像（Task 26 计划修正的连带新增）：
/// `deviceSignals` 闭包是 `@Sendable`（ZhongtaiClient 归因路径在并发执行器上调用），
/// 直读 @MainActor 属性是 Swift 6 语言模式错误。duIDFA/cdid 只在 ShumengService 的
/// onCDID/onIDFA 回调（主 actor）处变化——镜像在回调处同步更新，语义与直读一致。
private enum ShumengMirror {
    static let lock = NSLock()
    static var idfa: String?
    static var cdid: String?
}
