import AdServices
import CoreKit
import Foundation
import GuardianCore
import UIKit

// MARK: - 天枢客户端（Task 25 重写）：全部请求经 GuardianCore.EncryptedAPIClient 对接 ios-server 代理
//
// 与参考 ZhongtaiService.swift 的差异（迁移说明）：
//   1. 传输层不再自己拼 AES 信封——EncryptedAPIClient 负责 Authorization 头/请求体加密/
//      响应 {"enc":…} 解密/包络 ok 判定；客户端只产出端点常量与可 Encodable 载荷
//      （GuardianCore.RequestModels/ResponseModels）。
//   2. 响应形状从 {success, code, msg, data} 换成 {ok, code, message, result}（服务端已 remap）。
//   3. 端点从 /api/... 换成 APIEndpoint 常量（/api/v1/...，天枢代理段）。
//   4. 删除本产品没有的方法（投放分流决策/兜底配置、AI 聊天流式、领域通用 POST、
//      健康探针均已裁剪，spec §1「不做」；具体方法名见 Task 25 报告验收清单）。
//   5. 保留 makeCommonProps 神策公共属性全集（spec §6 对照表「已有」项）。
//   6. 登录成功把 userId 写进注入的 AdheadBuilder.userId（后续请求 adhead 自动携带；
//      login 请求本身绝不带 userId——参考 forceNoUserId 口径，见 login() 实现）。

/// 中台服务协议（Task 28 订阅页、意见反馈、启动编排只面向此协议编程；
/// 假实现即可驱动宿主测试与 UI 测试）。
/// IAP 端点唯一通道（跨计划裁定）：`storeCatalog/storeOrder/storeVerify/storeRestore/storeState`
/// 是 Task 28 `StoreKitPayService` 调用 IAP 的唯一入口——经协议方法走本客户端内部的
/// EncryptedAPIClient，Task 28 不直连 EncryptedAPIClient、不自己拼 IAP 请求。
public protocol ZhongtaiService {
    var isConfigured: Bool { get }
    var userId: Int64? { get }
    /// 归因是否已匹配成功（false 时回前台应补调归因——天枢侧点击数据回传有延迟，
    /// 冷启动单次调用可能匹配不上）
    var attributionSucceeded: Bool { get }
    /// 归因响应的用户城市（神策公共属性 user_location）
    var userLocation: String? { get }
    /// 自定义回传锚点白名单（归因响应 customizeCodeList；AnchorReporter 门控）
    var customizeCodes: [Int] { get }

    // 1. 账号
    /// 登录（启动流程调用）。成功后 userId 写入 adhead。
    func login() async throws
    /// 归因上报（appStartNew；返回 activityChannel 写入 adhead）。
    func reportAttribution() async throws
    /// 数盟 CDID 上报（登录后、与上次成功上报值不同才发；Demo 去重口径）。
    func reportDigitalUnion(id: String) async throws

    // 2. 统计
    /// 关键行为回传（锚点 10030/10029/10 等）。
    func reportBehavior(code: Int, value: Int) async throws
    /// 神策事件（公共属性已合并；实时失败入批量队列后原样抛错）。
    func reportEvent(name: String, params: [String: Any]) async throws
    /// 神策批量事件（EventBatchQueue 的 flush 通道；线格式 {eventName, offset, params}）。
    func reportEventsBatch(_ sensorList: [JSONValue]) async throws
    /// 神策用户属性设置。
    func setProfile(params: [String: Any], create: Bool) async throws

    // 3. IAP（Task 28 StoreKitPayService 消费；spec §5.5 全链路）
    /// 商品列表（自动续期类传 "TYPE_AUTO_RENEWAL"）。
    func storeCatalog(commodityProperty: String?) async throws -> [StoreProduct]
    /// 服务端下单，返回 orderId（type=3、commoditNum 是天枢约定拼写非笔误）。
    func storeOrder(type: Int, commodityId: String, commoditNum: String,
                    identifier: Int64?) async throws -> String?
    /// 验单（iosVerifyOrderV2；expiresAtMs/productId/originalTransactionId/environment
    /// 只用于服务端记录权益）。
    func storeVerify(_ body: StoreVerifyRequest) async throws
    /// 恢复购买（orderInfoList 来自 AppStore.sync() 的交易）。
    func storeRestore(_ body: StoreRestoreRequest) async throws
    /// 上报支付状态（PAY_SUCCESS / PAY_FAILURE）。
    func storeState(_ body: StoreStateRequest) async throws

    // 4. 反馈
    func submitFeedback(_ body: FeedbackRequest) async throws -> FeedbackResult

    /// 神策公共属性全集（文档 §6；对齐 Demo StatisticsTool getPreParamsDic + autoProperties）。
    func makeCommonProps() async -> [String: Any]
}

/// 空实现（zhongtai 段未配置或 --ui-test 关闭运行时时注入）。
public final class NullZhongtaiService: ZhongtaiService {
    public init() {}
    public var isConfigured: Bool { false }
    public var userId: Int64? { nil }
    public var attributionSucceeded: Bool { false }
    public var userLocation: String? { nil }
    public var customizeCodes: [Int] { [] }
    public func login() async throws { throw URLError(.unsupportedURL) }
    public func reportAttribution() async throws { throw URLError(.unsupportedURL) }
    public func reportDigitalUnion(id: String) async throws {}
    public func reportBehavior(code: Int, value: Int) async throws {}
    public func reportEvent(name: String, params: [String: Any]) async throws {}
    public func reportEventsBatch(_ sensorList: [JSONValue]) async throws {}
    public func setProfile(params: [String: Any], create: Bool) async throws {}
    public func storeCatalog(commodityProperty: String?) async throws -> [StoreProduct] { [] }
    public func storeOrder(type: Int, commodityId: String, commoditNum: String,
                           identifier: Int64?) async throws -> String? { nil }
    public func storeVerify(_ body: StoreVerifyRequest) async throws {}
    public func storeRestore(_ body: StoreRestoreRequest) async throws {}
    public func storeState(_ body: StoreStateRequest) async throws {}
    public func submitFeedback(_ body: FeedbackRequest) async throws -> FeedbackResult {
        throw URLError(.unsupportedURL)
    }
    public func makeCommonProps() async -> [String: Any] { [:] }
}

/// [String: Any] 天枢载荷字典 → JSONValue（JSONSerialization 往返；失败回空对象）。
enum JSONBridge {
    static func objectValue(from dictionary: [String: Any]) -> JSONValue {
        guard let data = try? JSONSerialization.data(withJSONObject: dictionary),
              let value = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            return .object([:])
        }
        return value
    }
}

// MARK: - 中台客户端：经 EncryptedAPIClient 调用全部代理接口

public final class ZhongtaiClient: ZhongtaiService {
    /// 归因匹配成功标记（天枢返回 isAttributionSuccess=true 置位；未成功前回前台补调归因）
    public private(set) var attributionSucceeded = false
    /// 归因响应回填：用户城市（神策公共属性 user_location）与自定义锚点白名单
    public private(set) var userLocation: String?
    public private(set) var customizeCodes: [Int] = []

    /// 传输层（AES 信封/包络/9021 拦截都在 GuardianCore）
    private let client: EncryptedAPIClient
    /// adhead 状态载体（userId/activityChannel/zgxMap 回填 + prdId/channel/版本画像）
    private let adhead: AdheadBuilder
    /// 广点通 CAID 提供者：返回值以 zgxMap 字段并入 adhead 与归因 body（装配层注入，
    /// #if canImport(AdsGDT) 段；Capabilities 不依赖具体广告 SDK）
    private let caidProvider: (@Sendable () -> [String: Any]?)?
    /// 设备信号（ATT IDFA/IDFV 解析 + 数盟 CDID）：装配层注入（数盟包未装配时 nil）
    private let deviceSignals: (@Sendable () -> ZhongtaiDeviceSignals?)?
    /// WebView UA 提供者（归因 uaWeb 字段）：装配层注入（懒取一次缓存；取不到该次不带）
    private let userAgentProvider: (@Sendable () -> String?)?
    /// 神策批量队列（实时失败入队；flush 通道在 init 里接 reportEventsBatch）
    private let eventQueue: EventBatchQueue

    public var userId: Int64? { adhead.userId }

    /// prdId 为空 = zhongtai 段未配置（baseURL 的有无由装配层判断：只配好才构造本客户端）。
    public var isConfigured: Bool { !adhead.profile.prdId.isEmpty }

    // eventQueue 无缺省值（本类型非隔离，无法在缺省参数里引用主 actor 隔离的
    // EventBatchQueue.shared——Swift 6 是 error；Task 47 修复轮第一方警告清零口径）。
    // 唯一调用点 AppContainer.swift:224 本就显式传 .shared，行为不变。
    public init(client: EncryptedAPIClient, adhead: AdheadBuilder,
                caidProvider: (@Sendable () -> [String: Any]?)? = nil,
                deviceSignals: (@Sendable () -> ZhongtaiDeviceSignals?)? = nil,
                userAgentProvider: (@Sendable () -> String?)? = nil,
                eventQueue: EventBatchQueue) {
        self.client = client
        self.adhead = adhead
        self.caidProvider = caidProvider
        self.deviceSignals = deviceSignals
        self.userAgentProvider = userAgentProvider
        self.eventQueue = eventQueue
        // 批量队列发送通道：flush 时回调 reportEventsBatch（client 与 app 同生命周期；
        // Task @MainActor 跳主 actor 装配，绕开同步 init 的隔离限制）
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.eventQueue.sender = { [weak self] sensorList in
                guard let self else { throw URLError(.unsupportedURL) }
                try await self.reportEventsBatch(sensorList)
            }
        }
    }

    // MARK: - 1. 账号

    public func login() async throws {
        // login 绝不带 userId（userId 是 login 的返回值；参考 forceNoUserId 口径——
        // EncryptedAPIClient 接口冻结（-a12.md），这里在调用前清空、按返回值回填。
        // 主线程使用约定下，await 期间无并发写 adhead.userId。
        let previous = adhead.userId
        adhead.userId = nil
        let result = try await client.postPublic(APIEndpoint.sessionStart,
                                                 body: EmptyBody(),
                                                 as: SessionStartResult.self)
        adhead.userId = result.userId ?? previous
        Log.info("[Zhongtai] 登录成功 userId=\(adhead.userId.map(String.init) ?? "-") tongdunTimeout=\(result.tongdunTimeout.map(String.init) ?? "-")")
    }

    public func reportAttribution() async throws {
        // 载荷对齐 Demo Account.appAttribution：uaWeb/idfa/idfaDigitalUnion/adsToken/idfv
        // + isSimCardReady/isVpn/riskExtras（文档 8.4.1 风控指标）
        let signals = deviceSignals?()
        let data = AttributionRequest(
            idfv: signals?.idfv ?? "",
            isVpn: RiskExtras.isVPN(),
            isSimCardReady: RiskExtras.isSimCardReady(),
            riskExtras: JSONBridge.objectValue(from: RiskExtras.collect()),
            uaWeb: userAgentProvider?().flatMap { $0.isEmpty ? nil : $0 },
            idfa: signals?.idfaAuthorized == true ? signals?.idfa : nil,
            idfaDigitalUnion: signals?.idfaFromShumeng == true ? signals?.idfa : nil,
            adsToken: try? AAAttribution.attributionToken(),
            zgxMap: caidMapJSON()
        )
        let result = try await client.postPublic(APIEndpoint.installAttribute,
                                                 body: data,
                                                 as: AttributionResult.self)
        if let ch = result.activityChannel { adhead.activityChannel = ch }
        if let ok = result.isAttributionSuccess { attributionSucceeded = ok }
        userLocation = result.city ?? result.province ?? userLocation
        customizeCodes = result.customizeCodeList ?? []
        Log.info("[Zhongtai] 归因结果 channel=\(adhead.activityChannel) 匹配=\(attributionSucceeded ? "成功" : "未匹配（回前台将补调）")")
    }

    public func reportDigitalUnion(id: String) async throws {
        // 数盟 id 上报格式（Demo AppInitHelper.m:542）：[{"key": "digital_union_id", "val": cdid}]
        _ = try await client.postPublic(APIEndpoint.deviceUnion,
                                    body: [DigitalUnionItem(key: "digital_union_id", val: id)],
                                    as: APIAny.self)
    }

    /// 广点通 CAID（zgxMap）→ JSONValue；未就绪/空字典返回 nil（载荷键缺省）。
    private func caidMapJSON() -> JSONValue? {
        guard let zgx = caidProvider?(), !zgx.isEmpty else { return nil }
        return JSONBridge.objectValue(from: zgx)
    }

    // MARK: - 2. 统计

    public func reportBehavior(code: Int, value: Int) async throws {
        _ = try await client.postPublic(APIEndpoint.actionReport,
                                    body: BehaviorReportRequest(code: code, value: value),
                                    as: APIAny.self)
    }

    public func reportEvent(name: String, params: [String: Any]) async throws {
        var merged = await makeCommonProps()
        params.forEach { merged[$0.key] = $0.value }   // 业务字段覆盖同名公共属性
        let body = TelemetryEventRequest(eventName: name,
                                         params: JSONBridge.objectValue(from: merged))
        do {
            _ = try await client.postPublic(APIEndpoint.telemetryEvent, body: body, as: APIAny.self)
        } catch {
            // 实时上传失败 → 入批量队列等 20条/15s/启动/回前台触发（文档 8.6.2-5「实时失败加入批量」）
            await eventQueue.enqueue(eventName: name, params: merged)
            throw error
        }
    }

    public func reportEventsBatch(_ sensorList: [JSONValue]) async throws {
        _ = try await client.postPublic(APIEndpoint.telemetryEventBatch,
                                    body: TelemetryEventBatchRequest(sensorList: sensorList),
                                    as: APIAny.self)
    }

    public func setProfile(params: [String: Any], create: Bool) async throws {
        // 文档 §8.6.3：params = 用户属性 + 神策公共属性（与事件上报同口径合并）
        var merged = await makeCommonProps()
        params.forEach { merged[$0.key] = $0.value }   // 用户属性覆盖同名公共属性
        _ = try await client.postPublic(APIEndpoint.telemetryProfile,
                                    body: TelemetryProfileRequest(params: JSONBridge.objectValue(from: merged),
                                                                  create: create),
                                    as: APIAny.self)
    }

    // MARK: - 3. IAP

    public func storeCatalog(commodityProperty: String?) async throws -> [StoreProduct] {
        let result = try await client.postPublic(APIEndpoint.storeCatalog,
                                                 body: StoreCatalogRequest(commodityProperty: commodityProperty),
                                                 as: StoreProductsResult.self)
        return result.purchaseCommodities ?? []
    }

    public func storeOrder(type: Int, commodityId: String, commoditNum: String,
                           identifier: Int64?) async throws -> String? {
        let result = try await client.postPublic(APIEndpoint.storeOrder,
                                                 body: StoreOrderRequest(type: type,
                                                                         commodityId: commodityId,
                                                                         commoditNum: commoditNum,
                                                                         identifier: identifier),
                                                 as: CreateOrderResult.self)
        return result.orderId
    }

    public func storeVerify(_ body: StoreVerifyRequest) async throws {
        // 服务端把 expiresAtMs 等权益字段记到请求体 token 的用户上（README：家庭业务身份
        // 只认请求体令牌）：已登录必须带 token；未登录（引导后先购买）保持公开形态，
        // 权益等登录后的补单/恢复购买再记（离线契约联调 Task 46 修复）。
        _ = try await client.postWithOptionalSession(APIEndpoint.storeVerify, body: body, as: APIAny.self)
    }

    public func storeRestore(_ body: StoreRestoreRequest) async throws {
        // 同 storeVerify：恢复购买同样写服务端权益记录，会话可选携带（Task 46 修复）。
        _ = try await client.postWithOptionalSession(APIEndpoint.storeRestore, body: body, as: APIAny.self)
    }

    public func storeState(_ body: StoreStateRequest) async throws {
        _ = try await client.postPublic(APIEndpoint.storeState, body: body, as: APIAny.self)
    }

    // MARK: - 4. 反馈

    public func submitFeedback(_ body: FeedbackRequest) async throws -> FeedbackResult {
        try await client.postPublic(APIEndpoint.supportFeedback, body: body, as: FeedbackResult.self)
    }

    // MARK: - 神策公共属性（文档 §6 全集；对齐 Demo StatisticsTool getPreParamsDic + autoProperties）
    //
    // 静态部分每次现算（字段廉价，无需缓存）；动态部分取当前信号。
    // 与参考实现的字段差异：无（逐字保留全集）；数据源从 config 改为 adhead.profile、
    // idfv 从 UIDevice 直取改为 deviceSignals 闭包（装配层统一供数）。

    public func makeCommonProps() async -> [String: Any] {
        let signals = deviceSignals?()
        let sysVersion = await UIDevice.current.systemVersion
        let model = Self.machineIdentifier()
        let screen = await MainActor.run { (Int(UIScreen.main.bounds.width), Int(UIScreen.main.bounds.height)) }
        let channel = "\(adhead.profile.channel)"
        var props: [String: Any] = [
            "device_id": adhead.profile.deviceId, "$device_id": adhead.profile.deviceId,
            "sdk_version_name": "3.0.6.5", "sdk_version": 3065,
            "xm_lib_version": "3.0.6.5",
            "xm_os_version": sysVersion, "$os_version": sysVersion,
            "s_channel": channel, "cur_channel": channel,
            "prd_id": adhead.profile.prdId, "b_channel": adhead.profile.prdId,
            "xm_manufacturer": "Apple", "$manufacturer": "Apple",
            "xm_os": "iOS", "$os": "iOS", "xm_lib": "iOS",
            "xm_model": model, "$model": model,
            "xm_screen_width": screen.0, "$screen_width": screen.0,
            "xm_screen_height": screen.1, "$screen_height": screen.1,
            "app_version_name": adhead.profile.appVersion, "$app_version": adhead.profile.appVersion,
            "app_version": adhead.profile.appVersionCode,
            "$is_first_day": Self.isFirstDay(),
        ]
        if let loc = userLocation { props["user_location"] = loc }   // 归因/登录接口返回
        let net = NetworkMonitor.shared.networkType
        if net != "Unknown" {
            props["xm_network_type"] = net
            props["$network_type"] = net
            props["$wifi"] = (net == "WiFi")
        }
        if let idfa = signals?.idfa { props["idfa"] = idfa }
        props["idfv"] = signals?.idfv ?? ""
        if signals?.idfaFromShumeng == true { props["idfa_s"] = true }
        if signals?.idfaAuthorized == true { props["idfa_u"] = true }
        return props
    }

    /// $is_first_day：首次启动日（持久化 yyyyMMdd）== 今天。首启写入，永不再变。
    private static func isFirstDay() -> Bool {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd"
        fmt.locale = Locale(identifier: "en_US_POSIX")
        let today = fmt.string(from: Date())
        let key = "zhongtai.firstLaunchDay"
        if let stored = UserDefaults.standard.string(forKey: key) { return stored == today }
        UserDefaults.standard.set(today, forKey: key)
        return true
    }

    /// 机器标识（如 iPhone15,2）。模拟器可能返回 arm64/x86_64，仅用于上报，不影响业务。
    private static func machineIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        return mirror.children.reduce(into: "") { result, element in
            guard let value = element.value as? Int8, value != 0 else { return }
            result.append(Character(UnicodeScalar(UInt8(value))))
        }
    }
}
