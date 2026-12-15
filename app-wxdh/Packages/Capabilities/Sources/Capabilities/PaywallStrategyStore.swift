import CoreKit
import Foundation

// MARK: - 订阅页策略决策存储（多策略商品映射 A/B/C/D）
//
// 参考实现：《多策略商品映射-跨App移植参考.md》（qnzndh-app 已上线版本移植）。
// 职责：拉取决策（中台 /api/v1/paywall/strategy）→ 校验 productId ∈ spec 商品集
// → 持久化（冷启秒显非 B 决策）→ 有界等待（订阅页最多等 2s）→ 埋点。
// 任何失败都静默维持既有决策 / 回落兜底套餐，绝不阻塞启动、绝不改变放权。

/// 策略决策（客户端侧持久化模型；服务端原始模型见 TianxuPaywallDecision）。
public struct StrategyDecision: Codable, Equatable {
    public let strategyId: Int?
    /// "A" | "B" | "C" | "D" | "DEFAULT"（DEFAULT = 服务端兜底）
    public let plan: String
    public let productId: String
    public let copy: TianxuPaywallCopy?
    /// true = 未经服务端命中（校验失败/接口失败/演示），走了兜底
    public let isFallback: Bool

    public init(strategyId: Int?, plan: String, productId: String,
                copy: TianxuPaywallCopy?, isFallback: Bool) {
        self.strategyId = strategyId
        self.plan = plan
        self.productId = productId
        self.copy = copy
        self.isFallback = isFallback
    }
}

/// 后台配置的兜底套餐（独立接口 /api/v1/paywall/fallback 下发，不复用策略接口）。
/// 持久化到本地：接口失败且无既有决策时按它显示价格——兜底套餐由后台说了算，
/// 运营在管理页改 default_plan，存量用户下次成功拉取后即跟随。
public struct ServerFallbackPlan: Codable, Equatable {
    /// 套餐代号（"A"|"B"|"C"|"D"）
    public let plan: String
    public let productId: String
    public let copy: TianxuPaywallCopy?

    public init(plan: String, productId: String, copy: TianxuPaywallCopy?) {
        self.plan = plan
        self.productId = productId
        self.copy = copy
    }
}

/// 决策存储：@MainActor ObservableObject，壳层装配，订阅页经环境键读取。
@MainActor
public final class PaywallStrategyStore: ObservableObject {
    /// 决策拉取闭包（壳层注入中台客户端；nil = 未配置，恒兜底）。
    public typealias Fetcher = () async throws -> TianxuPaywallDecision
    /// 兜底配置拉取闭包（独立接口 /api/v1/paywall/fallback；nil = 未配置）。
    public typealias FallbackFetcher = () async throws -> TianxuPaywallFallback
    /// 埋点闭包（paywall_strategy_show）。
    public typealias EventReporter = (String, [String: String]) async -> Void

    /// 当前生效决策（nil = 尚未确定，订阅页按兜底渲染）。
    @Published public private(set) var decision: StrategyDecision?

    /// 后台配置的兜底套餐（独立接口下发；冷启恢复）。
    /// 与 decision 解耦：decision 为真实决策时它只在后台待命。
    public private(set) var serverFallback: ServerFallbackPlan?

    private let fetcher: Fetcher?
    private let fallbackFetcher: FallbackFetcher?
    private let validProductIDs: Set<String>
    private let defaultProductID: String     // 本地兜底商品（spec.monetization.product_id，
                                             // 后台从未拉到过兜底配置时的最终底牌）
    private let planProductIDs: [String: String]   // 套餐代号 → productId（DEBUG 演示用）
    private let reporter: EventReporter?
    private var refreshing = false
    private var hasAttemptedRefresh = false
    private let defaults: UserDefaults
    private static let storageKey = "paywall.strategy.decision"
    private static let fallbackKey = "paywall.strategy.server_fallback"

    /// 未配置中台时的共享空实例：decision 恒 nil → 恒兜底，无状态污染。
    public static let unconfigured = PaywallStrategyStore(
        fetcher: nil, validProductIDs: [], defaultProductID: "")

    public init(fetcher: Fetcher?,
                fallbackFetcher: FallbackFetcher? = nil,
                validProductIDs: Set<String>,
                defaultProductID: String,
                planProductIDs: [String: String] = [:],
                eventReporter: EventReporter? = nil,
                defaults: UserDefaults = .standard) {
        self.fetcher = fetcher
        self.fallbackFetcher = fallbackFetcher
        self.validProductIDs = validProductIDs
        self.defaultProductID = defaultProductID
        self.planProductIDs = planProductIDs
        self.reporter = eventReporter
        self.defaults = defaults
        // 冷启恢复持久化决策：订阅页秒显上次决策，不等接口
        if let data = defaults.data(forKey: Self.storageKey),
           let saved = try? JSONDecoder().decode(StrategyDecision.self, from: data),
           validProductIDs.contains(saved.productId) {
            decision = saved
        }
        // 冷启恢复后台兜底配置：本次会话接口失败时仍按后台配置的兜底套餐显示
        if let data = defaults.data(forKey: Self.fallbackKey),
           let saved = try? JSONDecoder().decode(ServerFallbackPlan.self, from: data),
           validProductIDs.contains(saved.productId) {
            serverFallback = saved
        }
    }

    /// 拉取决策：归因完成后调用（时序红线：先归因后决策）。
    /// 先经独立接口拉后台兜底配置（/api/v1/paywall/fallback，失败不阻塞决策链），
    /// 再拉策略决策；决策缺席（接口失败 / 校验拒绝 / 无 fetcher）时回落后台配置的
    /// 兜底套餐，连后台兜底都从未拉到过才落到 spec 本地兜底（全局口径）。
    /// 【D2·1117 复盘移植】fallback（DEFAULT）决策**不持久化**，且清掉旧兜底残留——
    /// 此前 DEFAULT 被照常落盘 → 复访冷启 loadPersisted 秒回非 nil → waitForDecision
    /// 被短路 → 在途的新鲜刷新（可能已能返回真实 A）被无视，每复访一次就再赌一次
    /// 「刷新是否赶在打开订阅页前」。fallback 只活在当次会话（本会话展示口径不变）。
    public func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false; hasAttemptedRefresh = true }
        // ① 后台兜底配置（独立接口）：成功即刷新缓存；失败不阻塞决策链
        //   （用既有缓存顶住；首次安装且失败则本轮退回 spec 本地兜底）
        if let fallbackFetcher {
            do {
                let fb = try await fallbackFetcher()
                refreshServerFallback(fb)
            } catch {
                Log.error("[PaywallStrategy] 兜底配置拉取失败（用既有缓存）: \(error.localizedDescription)")
            }
        }
        // ② 策略决策
        if let fetcher {
            do {
                let remote = try await fetcher()
                // 校验红线：productId 必须在 spec 商品集合内，否则整单丢弃走兜底
                if validProductIDs.contains(remote.productId), !remote.productId.isEmpty {
                    let d = StrategyDecision(strategyId: remote.strategyId,
                                             plan: remote.plan,
                                             productId: remote.productId,
                                             copy: remote.copy,
                                             isFallback: remote.plan == "DEFAULT")
                    decision = d
                    if d.isFallback {
                        // 兜底不落盘 + 清残留：升版后旧持久化兜底自动清除，
                        // 复访冷启回到「无决策 → 有界等待」的正确路径
                        defaults.removeObject(forKey: Self.storageKey)
                    } else {
                        persist(d)
                    }
                } else {
                    logRejected(remote)
                }
            } catch {
                // 接口失败：静默维持既有决策；决策缺席则末尾按后台兜底显示
                Log.error("[PaywallStrategy] 拉取失败（维持现状）: \(error.localizedDescription)")
            }
        }
        // 决策仍缺席（失败/拒绝/无 fetcher）→ 后台配置的兜底套餐立为当次会话决策
        adoptServerFallbackAsDecision()
    }

    /// 后台兜底配置入缓存（productId 必须在 spec 商品集内才缓存）。
    private func refreshServerFallback(_ fb: TianxuPaywallFallback) {
        guard validProductIDs.contains(fb.productId), !fb.productId.isEmpty else { return }
        let plan = ServerFallbackPlan(plan: fb.plan, productId: fb.productId, copy: fb.copy)
        guard plan != serverFallback else { return }
        serverFallback = plan
        if let data = try? JSONEncoder().encode(plan) {
            defaults.set(data, forKey: Self.fallbackKey)
        }
    }

    /// 无既有决策时把后台配置的兜底套餐立为当次会话决策（isFallback=true，不落盘）。
    private func adoptServerFallbackAsDecision() {
        guard decision == nil, let fb = serverFallback else { return }
        decision = StrategyDecision(strategyId: nil, plan: fb.plan,
                                    productId: fb.productId, copy: fb.copy,
                                    isFallback: true)
        adoptedFallbackInPlace = true
        defaults.removeObject(forKey: Self.storageKey)
    }

    /// 当前决策是**本会话客户端采纳**的后台兜底（区别于服务端策略接口下发的 DEFAULT）：
    /// waitForDecision 用它区分「后台兜底已就绪可立即渲染」与「服务端 DEFAULT 需继续等真实决策」。
    private var adoptedFallbackInPlace = false

    /// 后台配置的兜底套餐是否已就绪（缓存里有效，或立为决策时校验过）。
    /// 订阅页首显等待的「最低就绪线」：至少拿到后台兜底，才按后台口径渲染价格。
    public var hasServerFallback: Bool {
        serverFallback != nil || (decision?.isFallback == true)
    }

    /// 有界等待：订阅页展示前调用。
    /// 【D2·1117 复盘移植】服务端策略接口下发的 DEFAULT 决策不算「已到」，继续等真实
    /// 决策顶替（B != A 病灶）；真实决策落地立即返回。
    /// 【2026-12-15 兜底价格口径】就绪线扩展为三条，按优先级：
    /// ① 真实决策（isFallback=false）——最高优先，任何时刻先查；
    /// ② **客户端采纳的后台兜底**（策略接口缺席/失败时采纳的 default_plan 配置）——
    ///    后台口径就绪即返回，不空等慢策略接口；真实决策晚到由 D1 升级链路顶替；
    /// ③ 决策缺席但后台兜底缓存已就绪（refresh 在途）——当场采纳并返回。
    /// 此前实现在等待里同步 `await refresh()`，慢策略接口会把串行的 refresh 整体
    /// 拖住——兜底接口明明先返回了，订阅页仍干等满 timeout 才按本地底牌渲染。
    public func waitForDecision(timeout: TimeInterval = 2) async -> StrategyDecision? {
        if let decision, !decision.isFallback { return decision }
        // 从未刷新过 → 后台触发一次（不 await：慢策略接口不得阻塞兜底就绪判定；
        // refresh 在途时 refreshing=true，天然防重入）
        if !hasAttemptedRefresh && !refreshing {
            Task { await self.refresh() }
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
            // ① 真实决策：最高优先
            if let decision, !decision.isFallback { return decision }
            // ② 客户端已采纳的后台兜底：后台口径就绪，立即返回
            if adoptedFallbackInPlace, let d = decision { return d }
            // ③ 决策缺席但后台兜底配置已就绪：当场采纳立为决策返回
            if decision == nil, hasServerFallback {
                adoptServerFallbackAsDecision()
                if let d = decision { return d }
            }
            // 决策是服务端 DEFAULT（非 adopt）：保持 D2 语义，继续等真实决策顶替
        }
        return decision
    }

    /// 订阅页曝光埋点：decision 为 nil 也报（否则接口没上线测不出来）。
    public func noteShown() {
        let d = decision
        let params = ["plan": d?.plan ?? "UNDECIDED",
                      "productId": d?.productId ?? defaultProductID,
                      "strategyId": d?.strategyId.map(String.init) ?? "",
                      "fallback": d.map { $0.isFallback ? "true" : "false" } ?? "true"]
        Task { await reporter?("paywall_strategy_show", params) }
    }

    /// 【D1·1117 复盘移植】兜底→真实升级埋点（paywall_strategy_upgrade）：
    /// 命中率 = 本次修复的直接收益（首访被救回的比例）。
    public func noteUpgraded() {
        let d = decision
        let params = ["plan": d?.plan ?? "UNDECIDED",
                      "productId": d?.productId ?? defaultProductID,
                      "strategyId": d?.strategyId.map(String.init) ?? "",
                      "fallback": "false"]
        Task { await reporter?("paywall_strategy_upgrade", params) }
    }

    private func persist(_ d: StrategyDecision) {
        if let data = try? JSONEncoder().encode(d) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    private func logRejected(_ remote: TianxuPaywallDecision) {
        Log.error("[PaywallStrategy] 服务端下发非法 productId(\(remote.productId))，维持兜底")
    }

    // MARK: - DEBUG 演示（服务端未就绪时验证分流 UI）

    /// `simctl launch <udid> <bundleId> -paywallPlan A` 强制指定套餐（仅 DEBUG 编入）。
    /// XCUITest runner 下 argv 注入不生效是既有教训——只用于手工演示。
    public static func debugPlanOverride() -> String? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-paywallPlan"), i + 1 < args.count {
            return args[i + 1]
        }
        #endif
        return nil
    }

    /// 应用 DEBUG 套餐覆盖（壳层在装配后调用；套餐代号不在映射内则忽略）。
    public func applyDebugOverrideIfAny() {
        #if DEBUG
        guard let plan = Self.debugPlanOverride(),
              let productID = planProductIDs[plan] else { return }
        decision = StrategyDecision(strategyId: nil, plan: plan, productId: productID,
                                    copy: nil, isFallback: false)
        persist(decision!)
        #endif
    }
}
