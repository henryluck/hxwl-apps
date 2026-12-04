import AdSupport
import AppTrackingTransparency
import CoreKit
import Foundation
import UIKit

// MARK: - 中台网关接入：经 ios-server AES 代理调用天枢（iOS-基础服务对接中台服务Api 新版）
//
// 设计：配置驱动（spec.integrations.edge）→ 走 ios-server AES 加密代理（非直连天枢）。
// 线格式（对齐 ios-server app/crypto.py）：
//   - Authorization 头 = AES(adhead) 后 base64
//   - body            = AES({"data": <payload>}) 后 base64 的 UTF8 字节
//   - POST application/json，不带 Access-Token（代理自管天枢 token）
//   - 响应明文 JSON：{ ok, code, message, result }；错误也返回 HTTP 200，按 ok 判断
// prdId 是**唯一权威来源**（服务端只透传、不覆盖）。
// 文档要求（361-617）：登录/归因/数盟/埋点（实时+批量+用户属性）/锚点/IAP 全链路全部接入。

/// 反馈提交载荷：设备/版本元信息 + 动态字段键值（按 spec.support.feedback.fields）。
public struct FeedbackPayload: Encodable {
    public let fields: [String: String]      // 字段 key → 用户填写值
    public let appVersion: String
    public let deviceModel: String
    public let systemVersion: String
    public init(fields: [String: String], appVersion: String, deviceModel: String, systemVersion: String) {
        self.fields = fields
        self.appVersion = appVersion
        self.deviceModel = deviceModel
        self.systemVersion = systemVersion
    }
}

/// 中台网关代理配置（说明书 integrations.edge 段注入）。
/// baseURL 为 ios-server 代理地址；aesKey/aesIv 各 16 字节。
public struct ZhongtaiConfig: Codable {
    public let prdId: String
    public let baseURL: String
    public let aesKey: String
    public let aesIv: String
    public let channel: Int

    public init(prdId: String, baseURL: String, aesKey: String, aesIv: String, channel: Int = 61) {
        self.prdId = prdId
        self.baseURL = baseURL
        self.aesKey = aesKey
        self.aesIv = aesIv
        self.channel = channel
    }
}

/// 稳定设备 ID（Keychain 持久化，卸载重装不变）。
/// 文档 2.2：设备 id 需稳定（影响用户新增和次留）——Keychain 是 iOS 上唯一
/// 卸载重装仍保留的本地存储（FCUUID uuidForDevice 的等价实现）。
public enum DeviceID {
    private static let key = "zhongtai.deviceId"

    public static var current: String {
        if let existing = KeychainStore.get(key) { return existing }
        let fresh = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        KeychainStore.set(fresh, for: key)
        return fresh
    }
}

/// 中台服务协议（对接 ios-server 全部业务接口）。插件/壳只面向此协议编程。
public protocol QingliZhongtaiService: AnyObject {
    var isConfigured: Bool { get }
    var userId: Int64? { get }
    var activityChannel: Int { get }
    /// 归因返回的投放平台（渠道低价墙分流用，如「广点通」/「自投广点通」）。
    /// nil = 尚未归因成功或未匹配；移植文档 §4。
    var marketingPlatform: String? { get }

    // 1. 账号（文档 8.2 登录 / 8.3 数盟 / 8.4 归因）
    /// 登录（隐私同意后调用；失败在网络恢复时重试）。成功后 userId 写入 adhead。
    func login() async throws
    /// 归因上报（登录成功后调用；返回 activityChannel 写入 adhead）。
    func reportAttribution() async throws
    /// 数盟风险 ID 上报（无数盟 SDK 时静默跳过；契约保留）。
    func reportDigitalUnion() async throws

    // 2. 统计（文档 8.6 埋点）
    /// 关键行为回传（锚点：24h Arpu code=10029、心跳次数 10030、首日 Arpu 10 等）。
    func reportBehavior(code: Int, value: Int) async throws
    /// 神策事件上报（实时；$AppStart 必须实时）。
    func reportEvent(name: String, params: [String: Any]) async throws
    /// 神策批量事件上报。`sensorList` 每项：["eventName", "offset"(ms), "params"]。
    func reportEventBatch(_ sensorList: [[String: Any]]) async throws
    /// 神策用户属性设置。
    func setProfile(params: [String: Any], create: Bool) async throws
    /// 登录成功后上报一次基础用户属性（幂等，可覆盖；文档 8.6.3）。
    func reportUserProfileOnce() async

    // 3. IAP（文档 8.5：查询→下单→苹果支付→状态上报→验单→补单→恢复）
    /// 查询商品列表（解析 commodityId + iosProductId，用后者查 StoreKit）。
    func iapProducts(type: TianxuCommodityProperty?) async throws -> [TianxuProduct]
    /// 服务端下单（购买前调用；返回 orderId，本地记录 commodityId↔orderId）。
    func iapCreateOrder(commodityId: String, userId: Int64?) async throws -> String?
    /// 恢复购买（苹果恢复回调成功且有可恢复交易时上报 orderInfoList）。
    func iapRestore(orderInfoList: [[String: Any]]) async throws
    /// 服务端验单（购买成功事务；失败重试 3 次由调用方负责）。
    /// amount/currency/promotionAmount 为文档 8.5.4 建议字段（推介优惠价仅首购时有）。
    func iapVerify(receiptData: String, transactionId: String, orderId: String?, isSandbox: Bool,
                   amount: Decimal?, currency: String?, promotionAmount: Decimal?) async throws
    /// 上报苹果购买状态（PAY_SUCCESS / PAY_FAILURE）。
    func iapReportPayState(state: TianxuPayState, orderId: String?, tranId: String?) async throws

    // 4. 反馈
    /// 用户意见反馈（服务端 SQLite 持久化）。
    func submitFeedback(_ payload: FeedbackPayload) async throws

    // 5. 订阅页策略决策
    /// 按投放策略返回 {strategyId, plan, productId, copy}；失败调用方回退内置。
    func paywallStrategy() async throws -> TianxuPaywallDecision

    /// 健康检查探针：真实调 login。
    func healthCheck() async throws -> Bool
}

/// 归因结果更新通知（移植文档 §4 第 3 条）：每次归因接口调用完成后发出
///（后台线程），壳层订阅时 `.receive(on: RunLoop.main)` —— 归因门的解除信号之一。
public extension Notification.Name {
    static let zhongtaiAttributionDidUpdate = Notification.Name("zhongtaiAttributionDidUpdate")
}

/// 空实现（未配置 edge 时注入）。
public final class QingliNullZhongtaiService: QingliZhongtaiService {
    public init() {}
    public var isConfigured: Bool { false }
    public var userId: Int64? { nil }
    public var activityChannel: Int { 0 }
    public var marketingPlatform: String? { nil }
    public func login() async throws {}
    public func reportAttribution() async throws {}
    public func reportDigitalUnion() async throws {}
    public func reportBehavior(code: Int, value: Int) async throws {}
    public func reportEvent(name: String, params: [String: Any]) async throws {}
    public func reportEventBatch(_ sensorList: [[String: Any]]) async throws {}
    public func setProfile(params: [String: Any], create: Bool) async throws {}
    public func reportUserProfileOnce() async {}
    public func iapProducts(type: TianxuCommodityProperty?) async throws -> [TianxuProduct] { [] }
    public func iapCreateOrder(commodityId: String, userId: Int64?) async throws -> String? { nil }
    public func iapRestore(orderInfoList: [[String: Any]]) async throws {}
    public func iapVerify(receiptData: String, transactionId: String, orderId: String?, isSandbox: Bool,
                          amount: Decimal?, currency: String?, promotionAmount: Decimal?) async throws {}
    public func iapReportPayState(state: TianxuPayState, orderId: String?, tranId: String?) async throws {}
    public func submitFeedback(_ payload: FeedbackPayload) async throws {
        // 未配置网关：FeedbackView 调用前应判 isConfigured 回退 mailto；这里抛错兜底。
        throw URLError(.badURL)
    }
    public func paywallStrategy() async throws -> TianxuPaywallDecision {
        throw URLError(.badURL)
    }
    public func healthCheck() async throws -> Bool { false }
}

/// 中台客户端：经 ios-server AES 代理调用全部业务接口。
public final class QingliZhongtaiClient: QingliZhongtaiService {
    public private(set) var userId: Int64?
    public private(set) var activityChannel: Int = 0

    // MARK: - 归因平台（移植文档 §4 + §6.1 修复1：落盘）
    //
    // ⚠️ 必须落盘不能只放内存：归因链路本身耗时（数盟等待 + CAID 探针 + HTTP），
    // 弹墙经常早于归因；只存内存则每次冷启从 nil 开始，复访用户/「我的→去解锁」
    // 入口全部裸奔。线上复盘约 10% 广点通用户错买 ¥8 即此竞态。
    // 「仅非空覆盖」：归因未匹配时天枢返 null，不得把已匹配值冲掉（回前台重新
    // 归因第二次返 null 会把「广点通」抹成自然量）。
    private static let platformDefaultsKey = "zhongtai.marketingPlatform"
    private let platformLock = NSLock()
    private var _marketingPlatform: String?
    public private(set) var marketingPlatform: String?

    private let config: ZhongtaiConfig
    private let appVersion: String
    private let appVersionCode: Int

    /// 归因接口附加字段提供者（壳层注入：巨量 idfv / 广点通 zgxMap=CAID）。
    /// Capabilities 不依赖 App 层 AttributionSDK，由 FactoryApp 装配时赋值。
    /// 异步形态：壳层可在其中做 CAID 就绪等待探针。
    public static var attributionExtrasProviderAsync: () async -> [String: Any] = { [:] }

    public init(config: ZhongtaiConfig, appVersion: String, appVersionCode: Int,
                digitalUnionProvider: (() async -> String?)? = nil,
                digitalUnionIdfaProvider: (() async -> String?)? = nil) {
        self.config = config
        self.appVersion = appVersion
        self.appVersionCode = appVersionCode
        self.digitalUnionProvider = digitalUnionProvider
        self.digitalUnionIdfaProvider = digitalUnionIdfaProvider
        // §6.1 修复1：启动时恢复落盘的平台值（复访/插件入口/慢网不再依赖归因时序）
        self._marketingPlatform = UserDefaults.standard.string(forKey: Self.platformDefaultsKey)
        self.marketingPlatform = _marketingPlatform
    }

    /// 数盟 CDID 提供闭包（壳层注入 DigitalUnionService；nil=无数盟 SDK，报占位 none）。
    public let digitalUnionProvider: (() async -> String?)?
    /// 数盟侧 IDFA 补位闭包（文档 §5 phoneId：ATT 拒绝/拿到全 0 时取数盟返回的 IDFA）。
    public let digitalUnionIdfaProvider: (() async -> String?)?

    public var isConfigured: Bool {
        !config.prdId.isEmpty && !config.baseURL.isEmpty && !config.aesKey.isEmpty
    }

    // MARK: - 传输层

    /// 构造 adhead（文档第 5 节「请求头」全字段；server 会覆盖 platform/version/
    /// currentChannel/timestamp 并注入 ip）。
    /// `forceNoUserId`：login 接口绝不带 userId（userId 是 login 的返回值）。
    /// 字段口径：`phone` 与 `model` 都取 machine（systemInfo.machine），
    /// `imei` 与 `phoneId` 同值（IDFA——文档：ATT 授权且拿到非 0 才填，否则留空）。
    private func makeAdhead(forceNoUserId: Bool) async -> [String: Any] {
        let sysVersion = await UIDevice.current.systemVersion
        let machine = Self.machineIdentifier()
        let idfa = await Self.currentIDFA(duFallback: digitalUnionIdfaProvider)
        // 数盟 CDID（文档第 5 节：获取成功赋值，默认 none）。provider 未注入或
        // 取号未就绪时用 "none"；一旦取到（含数盟 IDFA 补位）后续请求自动携带。
        let cdid = (await digitalUnionProvider?()) ?? "none"
        var adhead: [String: Any] = [
            "phone": machine,
            "model": machine,
            "sys": sysVersion,
            "sysVersion": sysVersion,
            "platform": "iOS",
            "phoneType": "iOS",
            "manufacturer": "Apple",
            "sdk_version": Self.sdkVersion,
            "deviceId": DeviceID.current,
            "prdId": config.prdId,
            "currentChannel": config.channel,
            "appVersion": appVersion,
            "appVersionCode": appVersionCode,
            "version": Self.sdkVersion,
            "versionCode": Self.sdkVersionCode,
            "packageName": Bundle.main.bundleIdentifier ?? "",
            "phoneId": idfa,
            "imei": idfa,
            "activityChannel": activityChannel,
            "digitalUnionId": cdid,
            "timestamp": Int(Date().timeIntervalSince1970 * 1000),
        ]
        if let uid = userId, !forceNoUserId { adhead["userId"] = uid }
        return adhead
    }

    /// 当前 IDFA（文档第 5 节：ATT 授权且拿到非 0 idfa 才赋值；拒绝/全 0 返回空串）。
    /// 每次构请求头现取——ATT 授权是异步的，授权后后续请求自动带上。
    /// 数盟补位（2026-11-28 文档核对）：拒绝/全 0 且数盟拿到非 0 IDFA 时取数盟的——
    /// 补位闭包由壳层注入（digitalUnionIdfaProvider）。
    private static func currentIDFA(duFallback: (() async -> String?)?) async -> String {
        guard ATTrackingManager.trackingAuthorizationStatus == .authorized else {
            return (await duFallback?()) ?? ""
        }
        let idfa = await ASIdentifierManager.shared().advertisingIdentifier.uuidString
        let zero = "00000000-0000-0000-0000-000000000000"
        if idfa == zero || idfa.isEmpty {
            return (await duFallback?()) ?? ""
        }
        return idfa
    }

    /// 加密 POST：返回原始响应 Data（业务成败由调用方解包络判断）。
    ///
    /// `data` 是 `Any` 而不是 `[String: Any]`：上游「上报数盟id」的
    /// body 是**数组**（`data: [{key, val}]`），不是对象。
    private func post(_ endpoint: String, data: Any, forceNoUserId: Bool = false) async throws -> Data {
        guard isConfigured else { throw URLError(.badURL) }
        let adhead = await makeAdhead(forceNoUserId: forceNoUserId)
        let auth = try TianxAES.encryptToBase64(adhead, key: config.aesKey, iv: config.aesIv)
        let bodyCipher = try TianxAES.encryptToBase64(["data": data], key: config.aesKey, iv: config.aesIv)

        guard let url = URL(string: config.baseURL + endpoint) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(auth, forHTTPHeaderField: "Authorization")
        request.httpBody = Data(bodyCipher.utf8)

        let (raw, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return raw
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch {
            Log.error("[Zhongtai] 响应解析失败: \(error)")
            throw error
        }
    }

    /// 仅判 ok、不关心 result 的接口统一处理。
    @discardableResult
    private func postVoid(_ endpoint: String, data: Any, forceNoUserId: Bool = false) async throws -> Bool {
        let raw = try await post(endpoint, data: data, forceNoUserId: forceNoUserId)
        let resp = try decode(TianxuVoid.self, from: raw)
        guard resp.ok else { throw TianxuError(code: resp.code, msg: resp.message) }
        return true
    }

    // MARK: - 1. 账号

    public func login() async throws {
        let raw = try await post("/api/v1/session/start", data: [:], forceNoUserId: true)
        let resp = try decode(TianxuResponse<TianxuLoginData>.self, from: raw)
        guard resp.ok else { throw TianxuError(code: resp.code, msg: resp.message) }
        if let uid = resp.result?.userId { userId = uid }
        Log.info("[Zhongtai] 登录成功 userId=\(userId.map(String.init) ?? "-")")
    }

    /// DEBUG 取证钩子（移植文档 §8 / §6.2 验证）：
    /// - `-attribution gdt|organic`：直接覆盖平台值并发通知（本地不依赖天枢真实返回
    ///   验证分流；gdt=「广点通」命中 sale 墙，organic 置 nil 强制不命中）；
    /// - `-attributionLate gdt`：启动延迟（默认 8s，`-attributionLateMs` 可调）后置值
    ///   并发归因通知——验证订阅页加载态 → 原地变 ¥1.8（不能与 `-attribution` 同用：
    ///   覆盖钩子即时发通知会让 pendingGate 立即解除，验证加载态必须用晚到钩子）。
    /// DEBUG/UI 测试：清运行时已恢复的平台值（配合 -uitest-clear-platform；
    /// 清内存实例 + 落盘，不发通知——调用时机在壳层 onAppear，此后的归因流程重新走）
    public static func clearPersistedMarketingPlatformForTesting() {
        #if DEBUG
        UserDefaults.standard.removeObject(forKey: QingliZhongtaiClient.platformDefaultsKey)
        #endif
    }

    /// 实例版：清本实例内存中的平台值（onAppear 时 init 已恢复过落盘值，须一并清）
    public func clearInMemoryMarketingPlatformForTesting() {
        #if DEBUG
        platformLock.lock()
        _marketingPlatform = nil
        platformLock.unlock()
        marketingPlatform = nil
        #endif
    }

    public func applyDebugAttributionOverrideIfNeeded() {
        let args = ProcessInfo.processInfo.arguments
        #if DEBUG
        // gdt 是命令行简写，落盘/内存值必须用天枢真实返回的「广点通」——
        // isSaleAttributed 按 sale_platforms（["广点通","自投广点通"]）+ contains("广点通")
        // 匹配，存 "gdt" 永远不命中（12-03 实测踩坑：T3 一直显示 ¥8 常规墙）
        func resolvePlatform(_ key: String) -> String? {
            key == "organic" ? nil : (key == "gdt" ? "广点通" : key)
        }
        func install(_ platform: String?) {
            platformLock.lock()
            _marketingPlatform = platform
            platformLock.unlock()
            marketingPlatform = platform
            if let platform {
                UserDefaults.standard.set(platform, forKey: Self.platformDefaultsKey)
            }
            NotificationCenter.default.post(name: .zhongtaiAttributionDidUpdate,
                                            object: nil,
                                            userInfo: ["platform": platform as Any])
        }
        if let idx = args.firstIndex(of: "-attribution"), args.indices.contains(idx + 1) {
            let platform = resolvePlatform(args[idx + 1])
            NSLog("[Zhongtai] DEBUG 归因覆盖 platform=%@", platform ?? "nil")
            // 延迟到主循环下一拍：QingliFactoryApp.init 里同步调用时壳层 .onReceive
            // 尚未挂上，即时发通知会被错过（organic 路径无落盘兜底 → 永远加载态，
            // 12-04 实测踩坑）。asyncAfter 0.05s 保证订阅先就位。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                install(platform)
            }
            return
        }
        if let idx = args.firstIndex(of: "-attributionLate"), args.indices.contains(idx + 1) {
            let key = args[idx + 1]
            var delay: TimeInterval = 8
            if let mIdx = args.firstIndex(of: "-attributionLateMs"),
               args.indices.contains(mIdx + 1), let ms = Double(args[mIdx + 1]) {
                delay = ms / 1000
            }
            NSLog("[Zhongtai] DEBUG 归因晚到钩子 %.1fs 后置 platform=%@", delay, resolvePlatform(key) ?? "nil")
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                install(resolvePlatform(key))
            }
            return
        }
        #endif
    }

    public func reportAttribution() async throws {
        // DEBUG：钩子接管时跳过真实归因（避免真实响应晚到把覆盖值冲掉、
        // 或提前解除 pendingGate 使加载态验证失真）
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-attribution") || args.contains("-attributionLate") {
            NSLog("[Zhongtai] DEBUG 归因钩子接管，跳过真实归因请求")
            return
        }
        #endif
        // 归因请求体：以天枢 appStartNew 契约为准。
        // iOS 无真实安装时间，用首次启动时间近似；newAttribution/oceanengineAttr 按文档惯例。
        // 文档 361-645 §2.8 / 361-815 §3：归因接口加 idfv（与 idfa 同层级）与
        // zgxMap（广点通 CAID 字典）——壳层注入的 extrasProvider 可挂「就绪或 ≤2s
        // 有界等待」探针（my-rules.md #58），保证冷启首笔归因也带 CAID。
        var data: [String: Any] = [
            "installTime": Self.installTimeMillis,
            "idfv": await UIDevice.current.identifierForVendor?.uuidString ?? "",
            "newAttribution": 1,
            "oceanengineAttr": 1,
        ]
        for (key, value) in await Self.attributionExtrasProviderAsync() {
            data[key] = value
        }
        let raw = try await post("/api/v1/install/attribute", data: data)
        let resp = try decode(TianxuResponse<TianxuAttributionData>.self, from: raw)
        guard resp.ok else {
            notifyAttributionUpdate(platform: nil)
            throw TianxuError(code: resp.code, msg: resp.message)
        }
        // 归因成功：activityChannel 写入请求头，后续所有接口自动带上。
        if let ch = resp.result?.activityChannel, ch != 0 {
            activityChannel = ch
            Log.info("[Zhongtai] 归因成功 activityChannel=\(ch)")
        } else {
            Log.info("[Zhongtai] 归因返回无渠道号（自然量或未匹配）")
        }
        // 移植文档 §4：marketingPlatform 仅响应非 nil 才覆盖（null 不得冲掉已匹配值）；
        // 非空值落盘（§6.1 修复1）。每次归因调用完成后发通知（§4 第 3 条）。
        let platform = resp.result?.marketingPlatform
        if let platform, !platform.isEmpty {
            platformLock.lock()
            _marketingPlatform = platform
            platformLock.unlock()
            marketingPlatform = platform
            UserDefaults.standard.set(platform, forKey: Self.platformDefaultsKey)
        }
        Log.info("[Zhongtai] 归因结果 platform=\(platform ?? "nil")")
        notifyAttributionUpdate(platform: platform)
    }

    /// 归因完成后广播（后台线程发出；壳层 `.receive(on: RunLoop.main)` 消费）。
    private func notifyAttributionUpdate(platform: String?) {
        NotificationCenter.default.post(name: .zhongtaiAttributionDidUpdate,
                                        object: nil,
                                        userInfo: ["platform": platform as Any])
    }

    public func reportDigitalUnion() async throws {
        // 文档 8.3：登录后上报数盟 CDID（请求头须带 userId，否则跳过）。
        // 壳层注入 DigitalUnionService 时取真实 CDID；无数盟 SDK 时报占位 none
        // （文档允许不接风控时去除数盟逻辑）。契约：body 为数组 [{key, val}]。
        guard userId != nil else {
            Log.warn("[Zhongtai] userId 未就绪，数盟 ID 上报跳过")
            return
        }
        let cdid = (await digitalUnionProvider?()) ?? "none"
        try await postVoid("/api/v1/device/union",
                           data: [["key": "digital_union_id", "val": cdid]])
    }

    // MARK: - 2. 统计

    public func reportBehavior(code: Int, value: Int) async throws {
        try await postVoid("/api/v1/action/report", data: ["code": code, "value": value])
    }

    public func reportEvent(name: String, params: [String: Any]) async throws {
        // 文档 §6：事件 params 必须含神策公共属性（device_id/$os/xm_* 等）——
        // 业务参数优先，公共属性只补缺失键（不覆盖调用方显式传的值）。
        let merged = await paramsMergedWithCommon(params)
        try await postVoid("/api/v1/telemetry/event",
                           data: ["eventName": name, "params": merged])
    }

    public func reportEventBatch(_ sensorList: [[String: Any]]) async throws {
        // 批量上报同样逐条注入公共属性（文档 8.6.2：sensorList 每项 params 均需含）
        var enriched: [[String: Any]] = []
        for item in sensorList {
            var out = item
            if let p = item["params"] as? [String: Any] {
                out["params"] = await paramsMergedWithCommon(p)
            }
            enriched.append(out)
        }
        try await postVoid("/api/v1/telemetry/event/batch", data: ["sensorList": enriched])
    }

    public func setProfile(params: [String: Any], create: Bool) async throws {
        try await postVoid("/api/v1/telemetry/profile", data: ["params": params, "create": create])
    }

    /// 【文档 8.6.3·server 日志对齐】登录成功后上报一次基础用户属性（幂等，可覆盖）。
    /// 属性口径对齐神策公共属性（§6）。失败静默（链路加法项，不影响主流程）。
    public func reportUserProfileOnce() async {
        let params: [String: Any] = [
            "xm_os": "iOS",
            "xm_os_version": await UIDevice.current.systemVersion,
            "app_version_name": appVersion,
            "app_version": appVersionCode,
            "s_channel": String(config.channel),
            "cur_channel": String(config.channel),
            "first_launch_time": Self.installTimeMillis,
        ]
        try? await setProfile(params: params, create: false)
    }

    // MARK: - 3. IAP

    public func iapProducts(type: TianxuCommodityProperty?) async throws -> [TianxuProduct] {
        var data: [String: Any] = [:]
        if let type { data["commodityProperty"] = type.rawValue }
        let raw = try await post("/api/v1/store/catalog", data: data)
        let resp = try decode(TianxuResponse<TianxuProductsData>.self, from: raw)
        guard resp.ok else { throw TianxuError(code: resp.code, msg: resp.message) }
        return resp.result?.purchaseCommodities ?? []
    }

    public func iapCreateOrder(commodityId: String, userId: Int64?) async throws -> String? {
        // 天枢 addOrder 契约：required commodityId / commoditNum(number) / type。
        // "commoditNum" 是上游字段拼写（少一个 y），且必须是数字。
        var data: [String: Any] = ["type": 3, "commodityId": commodityId, "commoditNum": 1]
        if let userId { data["identifier"] = userId }
        let raw = try await post("/api/v1/store/order", data: data)
        let resp = try decode(TianxuResponse<TianxuCreateOrderData>.self, from: raw)
        guard resp.ok else { throw TianxuError(code: resp.code, msg: resp.message) }
        return resp.result?.orderId
    }

    public func iapRestore(orderInfoList: [[String: Any]]) async throws {
        var data: [String: Any] = ["orderInfoList": orderInfoList]
        if let userId { data["identifier"] = userId }
        try await postVoid("/api/v1/store/restore", data: data)
    }

    public func iapVerify(receiptData: String, transactionId: String, orderId: String?, isSandbox: Bool,
                          amount: Decimal?, currency: String?, promotionAmount: Decimal?) async throws {
        let data = IAPVerificationPayload.make(
            receiptData: receiptData,
            transactionId: transactionId,
            orderId: orderId,
            userId: userId,
            isSandbox: isSandbox,
            amount: amount,
            currency: currency,
            promotionAmount: promotionAmount
        )
        try await postVoid("/api/v1/store/verify", data: data)
    }

    public func iapReportPayState(state: TianxuPayState, orderId: String?, tranId: String?) async throws {
        // 天枢 reportState 契约：required orderId / orderState / platform；platform 固定 apple。
        var data: [String: Any] = ["orderState": state.rawValue, "platform": "apple"]
        if let orderId { data["orderId"] = orderId }
        if let tranId { data["tranId"] = tranId }
        try await postVoid("/api/v1/store/state", data: data)
    }

    // MARK: - 4. 反馈

    public func submitFeedback(_ payload: FeedbackPayload) async throws {
        var data: [String: Any] = [
            "fields": payload.fields,
            "appVersion": payload.appVersion,
            "deviceModel": payload.deviceModel,
            "systemVersion": payload.systemVersion,
        ]
        if let uid = userId { data["userId"] = uid }
        try await postVoid("/api/v1/support/feedback", data: data)
    }

    // MARK: - 5. 订阅页策略决策

    public func paywallStrategy() async throws -> TianxuPaywallDecision {
        let raw = try await post("/api/v1/paywall/strategy", data: [:])
        let resp = try decode(TianxuResponse<TianxuPaywallDecision>.self, from: raw)
        guard resp.ok, let decision = resp.result else {
            throw TianxuError(code: resp.code, msg: resp.message)
        }
        return decision
    }

    public func healthCheck() async throws -> Bool {
        guard isConfigured else { return false }
        do {
            try await login()
            return true
        } catch {
            Log.error("[Zhongtai] 健康检查失败: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: - 常量与设备信息

    /// 神策公共属性（文档 §6）：静态设备口径拼合（静态方法，参数齐全）。
    /// 与 wxdh 同口径：device_id/$device_id、sdk_version（名+数）、xm_os/$os、
    /// xm_os_version/$os_version、xm_model/$model、s_channel/cur_channel、
    /// b_channel/prd_id、$manufacturer/xm_manufacturer、app_version_name/$app_version。
    /// 2026-11-28 对照文档补齐：xm_lib、屏幕宽高（xm_screen_*/$screen_*）、
    /// $is_first_day（安装当天 23:59:59 前，与锚点首日窗口同口径）。
    /// 16.0+ 取不到网络类型（文档允许不传）。user_location/idfa/idfv 属动态归因字段，
    /// 由调用方在拿到归因结果后自行并入业务 params。
    public static func sensorsCommonParams(deviceId: String, sysVersion: String,
                                           machine: String, prdId: String, channel: Int,
                                           appVersion: String, appVersionCode: Int) -> [String: Any] {
        let channelStr = String(channel)
        // 首日窗口：安装当天 23:59:59 前（与 QingliAnchorReporter code=10 同口径）
        let install = Date(timeIntervalSince1970: TimeInterval(installTimeMillis) / 1000)
        let isFirstDay: Bool = {
            guard let dayEnd = Calendar.current.date(bySettingHour: 23, minute: 59,
                                                     second: 59, of: install) else { return false }
            return Date() <= dayEnd
        }()
        return [
            "device_id": deviceId,
            "$device_id": deviceId,
            "sdk_version_name": sdkVersion,
            "sdk_version": sdkVersionCode,
            "xm_lib_version": sdkVersion,
            "xm_lib": "iOS",
            "xm_os": "iOS",
            "$os": "iOS",
            "xm_os_version": sysVersion,
            "$os_version": sysVersion,
            "xm_manufacturer": "Apple",
            "$manufacturer": "Apple",
            "xm_model": machine,
            "$model": machine,
            "s_channel": channelStr,
            "cur_channel": channelStr,
            "b_channel": prdId,
            "prd_id": prdId,
            "app_version_name": appVersion,
            "$app_version": appVersion,
            "app_version": appVersionCode,
            "$is_first_day": isFirstDay,
        ]
    }

    /// 实例便捷入口：业务 params 并入公共属性（公共属性只补缺失键，不覆盖业务值）。
    /// sysVersion/屏幕尺寸经主线程取（UIDevice/UIScreen），machine/prdId 等本类已有。
    func paramsMergedWithCommon(_ params: [String: Any]) async -> [String: Any] {
        let sysVersion = await UIDevice.current.systemVersion
        let screen = await MainActor.run { UIScreen.main.bounds.size }
        var common = Self.sensorsCommonParams(
            deviceId: DeviceID.current, sysVersion: sysVersion,
            machine: Self.machineIdentifier(), prdId: config.prdId,
            channel: config.channel, appVersion: appVersion, appVersionCode: appVersionCode)
        // 屏幕尺寸（文档 §6：xm_screen_*/$screen_*，逻辑点单位）——UIScreen 须主线程取，
        // 故在 async 侧并入而非塞进纯函数 sensorsCommonParams
        common["xm_screen_width"] = Int(screen.width)
        common["$screen_width"] = Int(screen.width)
        common["xm_screen_height"] = Int(screen.height)
        common["$screen_height"] = Int(screen.height)
        var merged = common
        for (k, v) in params where merged[k] == nil { merged[k] = v }
        return merged
    }

    /// 中台 SDK 版本号（文档第 5 节：默认 3.0.6.5 / 3065）。
    static let sdkVersion = "3.0.6.5"
    static let sdkVersionCode = 3065

    /// 首次启动时间（毫秒）：iOS 不暴露真实安装时间，用首次启动近似（归因 installTime /
    /// 锚点首日窗口 / $is_first_day 共用基准；public 供壳层 QingliAnchorReporter 取窗口起点）。
    public static let installTimeMillis: Int64 = {
        let key = "zhongtai.installTime"
        if let existing = UserDefaults.standard.object(forKey: key) as? Int64 { return existing }
        let fresh = Int64(Date().timeIntervalSince1970 * 1000)
        UserDefaults.standard.set(fresh, forKey: key)
        return fresh
    }()

    /// 机器标识（如 iPhone15,2；文档 phone/model 字段取 systemInfo.machine）。
    /// 模拟器可能返回 arm64/x86_64，仅用于上报，不影响业务。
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
