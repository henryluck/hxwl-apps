import CoreKit
import Foundation
#if canImport(du)
import du
#endif

/// 数盟（数字联盟）可信 ID 服务 v3.8.3（文档 361-617 §8.3）。
///
/// 职责：
/// 1. 隐私同意后预热：setCustomerId(nvgag_shuzilm_cn) + 异步 getQueryID 取号缓存
/// 2. cdid：请求头 digitalUnionId 用（device/union 真实上报替换 "none" 占位）
/// 3. duIdfa：用户拒绝 ATT 时由数盟补位的 IDFA（归因 phoneId 用）
/// 4. deviceLabel：风险感知标签（归因门控条件之一）
///
/// 【规则 51/52/58 口径】
/// · CDID/IDFA 是异步拉取标识，取号前做「有界超时等待」——取不到不放行也不挂链
/// · 明文 HTTP 采集依赖 ATS 的 NSAllowsArbitraryLoads（工程已配，勿加 NSAllowsLocalNetworking）
/// · 「无线数据」授权弹窗期探测会瞬败——结果缓存 + 失败重试由调用方决策
public final class DigitalUnionService {
    /// 天枢中台要求的固定 CID（文档 §8.3；qnzndh 参考工程同值）
    private let customerId: String
    /// 单次取号的有界超时
    private let timeout: TimeInterval

    private var prepared = false
    private var cachedCdid: String?
    private var cachedIdfa: String?
    private var cachedLabel: String?
    /// 【文档 §8.3】数盟 SessionID（风控 + get_media_token 事件用）
    private var sessionIDValue: String?
    /// 取到 SessionID 时的回调（壳层注入上报 get_media_token；仅首次触发）
    /// 参数为 (sessionID, 取号耗时毫秒)——文档 §8.6.2 duration_media
    private var onSessionID: ((String, Int) -> Void)?
    private var sessionReported = false
    /// 预热起始时刻（计算 get_media_token 的 duration_media）
    private var warmupStart: Date?

    public init(customerId: String = "nvgag_shuzilm_cn", timeout: TimeInterval = 8) {
        self.customerId = customerId
        self.timeout = timeout
    }

    /// 取到 SessionID 时注入上报回调（文档 §8.6.2 get_media_token）。
    /// 若 SessionID 已先于注入就绪，立即补发一次，避免漏报。
    public func setSessionIDHandler(_ handler: @escaping (String, Int) -> Void) {
        self.onSessionID = handler
        if let sessionIDValue, !sessionReported {
            sessionReported = true
            let ms = warmupStart.map { Int(Date().timeIntervalSince($0) * 1000) } ?? 0
            handler(sessionIDValue, ms)
        }
    }

    // MARK: - 预热（隐私同意后调用；幂等）

    public func prepareIfNeeded() {
        guard !prepared else { return }
        #if canImport(du)
        guard let entry = DUEntry.sharedInstance() else {
            Log.warn("[DU] DUEntry 单例不可用，数盟链路跳过")
            return
        }
        prepared = true
        warmupStart = Date()
        entry.setCustomerId(customerId)
        Log.info("[DU] 数盟预热 customerId=\(customerId)")
        // 预热即发一次异步取号，结果进缓存供归因/device/union 同步读取
        entry.getQueryID("warmup") { [weak self] value in
            guard let self else { return }
            self.cachedCdid = value
            NSLog("[DU] CDID 预热回调: %@（原始留痕·规则58）", value ?? "nil")
            // 【文档 §8.3】IDFA 必须在 getQueryID 的 block 里取，否则会为空。
            // 级联取号并缓存；请求头/神策公共属性同步读缓存，绝不阻塞请求链。
            entry.getAdsID { [weak self] idfa in
                guard let self, let idfa, !idfa.isEmpty, idfa != "00000000-0000-0000-0000-000000000000" else {
                    NSLog("[DU] IDFA 预热回调为空/全0（原始留痕·规则58）")
                    return
                }
                self.cachedIdfa = idfa
                NSLog("[DU] IDFA 预热拿到: %@（原始留痕·规则58）", idfa)
            }
            // 【文档 §8.3】SessionID + 设备标签（风控接入）。均在 getQueryID block 内取。
            // onEvent 取 SessionID：拿到后缓存 + 回调上报 get_media_token（§8.6.2，仅首次）。
            entry.onEvent({ [weak self] sessionID in
                guard let self, let sessionID, !sessionID.isEmpty else {
                    NSLog("[DU] SessionID 预热回调为空（原始留痕·规则58）")
                    return
                }
                self.sessionIDValue = sessionID
                NSLog("[DU] SessionID 预热拿到: %@（原始留痕·规则58）", sessionID)
                if !self.sessionReported {
                    self.sessionReported = true
                    let ms = self.warmupStart.map { Int(Date().timeIntervalSince($0) * 1000) } ?? 0
                    self.onSessionID?(sessionID, ms)
                }
            }, eventCode: "attribution", optMsg: "cus_attribution_msg")
            // 设备标签复用既有 deviceLabel()（内部已缓存，这里触发一次预热）
            Task { _ = await self.deviceLabel() }
        }
        #else
        Log.info("[DU] SDK 未装配（canImport(du)=false），数盟链路空转")
        #endif
    }

    // MARK: - CDID（digitalUnionId）

    /// 取 CDID：先读缓存，未命中异步取号（有界超时）。
    /// 【2026-12-29 真机定位弹窗根因之一】隐私同意前（prepareIfNeeded 未跑）直接返回 nil：
    /// `DUEntry.sharedInstance()` + `getQueryID` 会隐式初始化 SDK 并采集设备信息（含定位），
    /// 引导页期间的中台 `reportDigitalUnion` 不得把它拉起来。同意后预热写入缓存，这里即命中。
    public func cdid() async -> String? {
        if let cachedCdid, !cachedCdid.isEmpty { return cachedCdid }
        guard prepared else { return nil }
        #if canImport(du)
        guard let entry = DUEntry.sharedInstance() else { return nil }
        let value: String? = await withCheckedContinuation { cont in
            var finished = false
            entry.getQueryID("") { value in
                guard !finished else { return }
                finished = true
                cont.resume(returning: value)
            }
            // 有界超时：取不到放行（不挂登录链）
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                guard !finished else { return }
                finished = true
                cont.resume(returning: nil)
            }
        }
        if let value, !value.isEmpty {
            cachedCdid = value
            NSLog("[DU] CDID 取到: %@（原始留痕·规则58）", value)
        } else {
            Log.warn("[DU] CDID 未取到（超时 \(timeout)s 或空）")
        }
        return cachedCdid
        #else
        return nil
        #endif
    }

    // MARK: - 数盟侧 IDFA（ATT 拒绝时补位）

    public func idfa() async -> String? {
        if let cachedIdfa, !cachedIdfa.isEmpty { return cachedIdfa }
        guard prepared else { return nil }   // 同 cdid()：同意前不隐式初始化 SDK
        #if canImport(du)
        guard let entry = DUEntry.sharedInstance() else { return nil }
        let value: String? = await withCheckedContinuation { cont in
            var finished = false
            entry.getAdsID { value in
                guard !finished else { return }
                finished = true
                cont.resume(returning: value)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                guard !finished else { return }
                finished = true
                cont.resume(returning: nil)
            }
        }
        if let value, !value.isEmpty, value != "0" {
            cachedIdfa = value
        }
        return cachedIdfa
        #else
        return nil
        #endif
    }

    // MARK: - 风险感知标签（归因门控）

    public func deviceLabel() async -> String? {
        if let cachedLabel, !cachedLabel.isEmpty { return cachedLabel }
        guard prepared else { return nil }   // 同 cdid()：同意前不隐式初始化 SDK
        #if canImport(du)
        guard let entry = DUEntry.sharedInstance() else { return nil }
        // 文档 §8.3 示例用 DU_LABEL_UNIVERSAL（=1）
        let value: String? = await withCheckedContinuation { cont in
            var finished = false
            entry.getDeviceLabel({ value in
                guard !finished else { return }
                finished = true
                cont.resume(returning: value)
            }, labelType: 1)
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                guard !finished else { return }
                finished = true
                cont.resume(returning: nil)
            }
        }
        if let value, !value.isEmpty { cachedLabel = value }
        return cachedLabel
        #else
        return nil
        #endif
    }

    /// 缓存是否有真实 CDID（device/union 是否可以发真实值）
    public var hasRealCdid: Bool { !(cachedCdid?.isEmpty ?? true) }

    /// 【文档 §5/§6】同步读取已缓存的 IDFA（预热级联取号写入）。
    /// 请求头/神策公共属性用：有缓存填真实值，无则空串——绝不在此阻塞等待。
    public var cachedIDFA: String { cachedIdfa ?? "" }

    /// 【文档 §8.3】同步读取已缓存的 SessionID（风控归因用）；无则空串。
    public var cachedSessionID: String { sessionIDValue ?? "" }
}
