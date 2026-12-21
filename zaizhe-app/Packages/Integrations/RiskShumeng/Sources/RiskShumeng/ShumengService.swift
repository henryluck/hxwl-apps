// du 为原厂 framework 自带 Clang module（Modules/module.modulemap）——不再走
// 裸 .a 重封装（真机实证该形态下 SDK 网络子系统不工作，CDID 恒空；app-clarity
// 2026-09-15 定案，同步 5d85ac4/0fca208/9b5501d/7df7231/df258ba 系列）
import du
import Foundation

/// 数盟门面（framework 形态定案版）：
/// - setCustomerId 固定值（天枢文档 8.3）**写死并紧贴 getQueryID**——顺序代码层可见（厂商 demo 结构）
/// - getQueryID 自定义消息传非空 "app-start"（对齐 demo；setChannel 传 prdId）
/// - CDID 失败：getTraceInfo 诊断（数盟官方排障接口）+ 仍试取一次 IDFA（phoneId 兜底链不断）
/// - **首帧前预热**（primeCDIDPreRunloop，App.init / runloop 未转，对齐参考项目
///   didFinishLaunching 时机）：结果静态缓存，正式 fetch 直接复用不重复请求
/// - **串行护栏 + ≥20s 补取节流**：SDK 线程敏感不可重入，多路（启动/网络恢复/登录钩子）
///   并发打进 getQueryID 实测 SIGTRAP；进行中跳过、CDID 仍空才补取
/// - **@MainActor**：文档示例回调全 dispatch 回主队列，调用统一主线程发起
/// 回调经 DUBox 语义的中转：onCDID/onIDFA 供壳层接线（补报数盟 id / 推进归因门控）。
@MainActor
public final class ShumengService {
    public static let shared = ShumengService()

    /// 数盟 CDID（getQueryID 成功后非空）
    public private(set) var cdid: String?
    /// 数盟 IDFA（getAdsID 回调；可能全零串——用户未授权且数盟未取到时）
    public private(set) var duIDFA: String?

    /// CDID 到达回调（nil = 本次获取失败；ZhongtaiRuntime 据此推进归因门控）
    public var onCDID: (@MainActor @Sendable (String?) -> Void)?
    /// 数盟 IDFA 到达回调
    public var onIDFA: (@MainActor @Sendable (String?) -> Void)?

    /// 上次获取发起时刻（补取节流 ≥20s，防多路触发踩踏）
    private var lastFetchAt = Date.distantPast
    /// 串行护栏：进行中直接跳过（真机实测并发进 getQueryID 会 SIGTRAP）
    private var inFlight = false
    private var prdId = ""

    private init() {}

    /// 隐私同意后调用（ZhongtaiRuntime.start() 触发）。getQueryID 自定义消息固定
    /// "app-start"（非空串，对齐厂商 demo）；channel 传 prdId。
    public func setup(prdId: String) {
        self.prdId = prdId
        fetch()
    }

    /// 网络恢复 / 登录成功后的补取（CDID 仍空才发；≥20s 节流）。
    /// 旧版 failed 门控改为「cdid 为空即待补」——含「无线数据」弹窗未作答期间的首调失败。
    public func retryIfNeeded(prdId: String) {
        guard cdid?.isEmpty != false else { return }
        guard Date().timeIntervalSince(lastFetchAt) >= 20 else { return }
        self.prdId = prdId
        fetch()
    }

    private func fetch() {
        guard !inFlight else {
            #if DEBUG
            NSLog("[Shumeng] fetch 跳过（进行中）")
            #endif
            return
        }
        inFlight = true
        lastFetchAt = Date()
        // 复用首帧前预热结果（framework 形态下活代码直接引用 SDK，无需防 dead_strip）
        if let primed = Self.primedCDID, !primed.isEmpty {
            inFlight = false
            apply(cdid: primed)
            return
        }
        let entry = Self.duEntry()
        // customerId 写死（天枢文档 8.3 固定值，与 SDK 版本+天枢账户绑定，不经变量——
        // 排查时可确凿排除「变量没传到/传错」的可能）。紧贴 getQueryID 调用。
        entry.setCustomerId("nvgag_shuzilm_cn")
        if !prdId.isEmpty { entry.setChannel(prdId) }
        entry.getQueryID("app-start") { [weak self] cdid in
            Task { @MainActor in
                guard let self else { return }
                self.inFlight = false
                self.apply(cdid: cdid)
            }
        }
    }

    private func apply(cdid: String?) {
        let got = (cdid ?? "").isEmpty == false
        if got {
            self.cdid = cdid
            UserDefaults.standard.set(cdid, forKey: "Digital_Union_Id")   // Demo 口径
        } else {
            // 数盟官方排障接口：常用于确认包名白名单/网络被拒
            let trace = Self.duEntry().getTraceInfo() ?? ""
            NSLog("[Shumeng] CDID 为空 trace=%@", trace)
        }
        onCDID?(got ? cdid : nil)
        if got {
            fetchIDFANow()
        } else {
            // CDID 失败也试取一次 IDFA（对齐 demo：phoneId 兜底链不断）
            fetchIDFANow()
        }
    }

    /// 数盟 IDFA：必须在 getQueryID 的回调链里发起（文档 8.3，否则 IDFA 会为空）
    private func fetchIDFANow() {
        Self.duEntry().getAdsID { [weak self] idfa in
            Task { @MainActor in
                guard let self else { return }
                self.duIDFA = idfa
                if let idfa, !idfa.hasPrefix("00000000-") {
                    UserDefaults.standard.set(true, forKey: "Digital_IDFA")
                    UserDefaults.standard.set(idfa, forKey: "Digital_IDFA_Value")
                }
                self.onIDFA?(idfa)
            }
        }
    }

    /// SDK 单例入口（Swift 桥接 sharedInstance 为可选，保底自建——旧载体时代同款处理）
    nonisolated static func duEntry() -> DUEntry {
        DUEntry.sharedInstance() ?? DUEntry()
    }

    // MARK: - 首帧前预热（App.init 调用，主线程、runloop 未转）

    nonisolated(unsafe) static var primedCDID: String?

    /// 与参考项目/厂商 demo 的 didFinishLaunching 时机一致：splash 期间 CDID 即到货，
    /// 中台首报可带真实 digitalUnionId。结果存静态缓存供 fetch 复用。
    nonisolated public static func primeCDIDPreRunloop() {
        let entry = duEntry()
        entry.setCustomerId("nvgag_shuzilm_cn")
        entry.getQueryID("app-start") { cdid in
            #if DEBUG
            NSLog("[Shumeng] 预热(首帧前) CDID=%@", cdid ?? "(nil)")
            #endif
            if let c = cdid, !c.isEmpty { Self.primedCDID = c }
        }
    }
}
