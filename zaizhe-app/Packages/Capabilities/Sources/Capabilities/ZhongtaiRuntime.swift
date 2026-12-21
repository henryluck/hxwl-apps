import CoreKit
import Foundation
import GuardianCore
import UIKit

// MARK: - 中台启动编排
//
// 登录（网络恢复重试）→ 数盟id上报（去重）→ 归因（ATT+数盟门控 + CAID 有界等待）
// → $AppStart（首传 + 后台≥30s 补传）→ 心跳（首发 5min、之后 25min，后台暂停，过期回前台补发）。
// 口径全部对齐 MustangOpenDev Demo（AppInitHelper / StatisticsTool / TimeCountTool），
// 决策逻辑下沉 GuardianCore.RuntimePolicy（swift test 覆盖），时间可注入。

/// 中台启动运行时：由壳层（AppContainer）在装配后 `start()` 一次。
@MainActor
public final class ZhongtaiRuntime {
    /// 壳层注入的设备信号闭包（数盟包未装配时全 nil，运行时退化为超时兜底直连归因）。
    public struct Signals {
        /// 消费式 ATT 决策（修复轮 A：spec §5.3 冷启动不弹任何系统弹窗）。
        /// 返回 true = 设备已有决策（授权/拒绝/受限）→ 运行时置归因门控并续归因；
        /// 返回 false = notDetermined → 运行时**不**置门控（保持关闭），等待
        /// PermissionSequencer（订阅页门后 通知→ATT）真实请求出结果后经
        /// `handleATTDecided()` 续归因。启动路径不得发起 ATT 请求。
        public var attDecider: (() async -> Bool)?
        /// 数盟初始化（setCustomerId + getQueryID）
        public var setupShumeng: (() -> Void)?
        /// 数盟失败后的网络恢复重试（内部 failed 门控）
        public var retryShumeng: (() -> Void)?
        /// 当前数盟 CDID
        public var shumengCDID: (() -> String?)?
        /// 广点通 CAID 是否已就绪（getCaid 成功返回非空数据；nil=未装配 GDT，跳过等待）。
        /// 归因上报前据此做有界等待——冷启动第一笔归因也带上 zgxMap
        public var caidReady: (() -> Bool)?
        public init(attDecider: (() async -> Bool)? = nil,
                    setupShumeng: (() -> Void)? = nil,
                    retryShumeng: (() -> Void)? = nil,
                    shumengCDID: (() -> String?)? = nil,
                    caidReady: (() -> Bool)? = nil) {
            self.attDecider = attDecider
            self.setupShumeng = setupShumeng
            self.retryShumeng = retryShumeng
            self.shumengCDID = shumengCDID
            self.caidReady = caidReady
        }
    }

    /// 时钟注入：`now` 秒；`sleep` 可替换为立即返回/虚拟时间推进（宿主测试驱动状态机）。
    public struct Clock {
        public var now: () -> TimeInterval
        public var sleep: (TimeInterval) async -> Void

        public init(now: @escaping () -> TimeInterval, sleep: @escaping (TimeInterval) async -> Void) {
            self.now = now
            self.sleep = sleep
        }

        /// 真实时钟。
        public static let live = Clock(
            now: { Date().timeIntervalSince1970 },
            sleep: { seconds in
                guard seconds > 0 else { return }
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            }
        )
    }

    private let zhongtai: any ZhongtaiService
    private let signals: Signals
    private let clock: Clock
    private let queue: EventBatchQueue
    private var started = false

    // 纯决策状态（逻辑在 GuardianCore.RuntimePolicy）
    private var gate = AttributionGate()
    private var heartbeat = HeartbeatScheduler()
    private var foregroundRetry = ForegroundRetryPolicy()
    // 登录重试（文档 8.2：登录失败，网络变为可用时重新调用）
    private var loginFailed = false
    // $AppStart（Demo StatisticsTool 口径：后台 ≥30s 回前台补传）
    private var firstAppStartUploaded = false
    private var backgroundedAt: TimeInterval?
    private var heartbeatTask: Task<Void, Never>?

    /// 归因上报返回后触发（无论成败——后续决策链路的时序锚点；本产品无投放分流，
    /// 保留回调供装配层扩展）。
    public var onAttributionAttempted: (() -> Void)?

    // eventQueue 无缺省值：缺省参数表达式按非隔离编译，引用主 actor 隔离的
    // EventBatchQueue.shared 会报 warning（Swift 6 是 error，Task 47 修复轮必修 3
    // 的第一方警告清零口径）。全部调用点本就显式传入（AppContainer 用 .shared、
    // 测试用注入队列），签名收紧不改任何调用行为。
    public init(zhongtai: any ZhongtaiService, signals: Signals = Signals(),
                clock: Clock = .live, eventQueue: EventBatchQueue) {
        self.zhongtai = zhongtai
        self.signals = signals
        self.clock = clock
        self.queue = eventQueue
    }

    /// 装配后调用一次（幂等）。
    public func start() {
        guard !started else { return }
        started = true
        // 启动触发批量队列 flush（文档 8.6.2：启动app时上传所有未成功上传的）
        queue.flush()
        NetworkMonitor.shared.onPathSatisfied = { [weak self] in
            Task { @MainActor in self?.handleNetworkSatisfied() }
        }
        // 数盟：立即初始化；2s 未回调按超时放行归因（文档 8.1「2S数盟等待定时器」口径）
        signals.setupShumeng?()
        let clock = self.clock
        Task { [weak self] in
            await clock.sleep(2)
            self?.gate.markShumengDone()
            self?.tryAttribution()
        }
        // ATT：启动只消费既有决策（修复轮 A：冷启动不弹 ATT 框——spec §5.3
        // 「订阅页关闭后先请求通知，通知出结果后再弹 ATT」）。已有决策 → 置门控续归因；
        // notDetermined → 门控保持关闭，等 PermissionSequencer 真实请求出结果后经
        // handleATTDecided() 续归因（拒绝也算已决定，无 IDFA 照常归因）。
        // 修复轮 M-3：与文件内其余 Task 一致全程 [weak self]，不在 await 期间强持有。
        Task { [weak self] in
            let decided = await self?.signals.attDecider?() ?? true
            if decided { self?.handleATTDecided() }
        }
        Task { [weak self] in await self?.loginOnce() }
        observeLifecycle()
        handleBecomeActive()   // 冷启当前即 active（Demo：startAnalytics 立即触发首传）
    }

    /// ATT 决策到达时由壳层接线调用（修复轮 A：PermissionSequencer 的 ATT 步骤结束后
    /// 经 `onATTDecided` 回调进入；启动消费式决策已走同一入口）：置归因门控的 ATT
    /// 已决定并触发归因。拒绝/受限也算「已决定」，归因照常进行（无 IDFA）。
    public func handleATTDecided() {
        gate.markATTDecided()
        tryAttribution()
    }

    /// 数盟 CDID 回调到达时由壳层调用：已登录则立即补报数盟 id，并推进归因门控。
    public func shumengCDIDArrived() {
        gate.markShumengDone()
        if gate.hasLogin { reportDigitalUnionIfPending() }
        tryAttribution()
    }

    /// 网络从不可用恢复（NetworkMonitor.onPathSatisfied 接线；宿主测试直接调用）：
    /// 登录失败则重试登录，并触发数盟重试。
    public func handleNetworkSatisfied() {
        if loginFailed { Task { await loginOnce() } }
        signals.retryShumeng?()
    }

    /// 回前台（UIApplication.didBecomeActiveNotification 接线；宿主测试直接调用）。
    public func handleBecomeActive() {
        switch AppStartPolicy.decide(firstStartUploaded: firstAppStartUploaded,
                                     backgroundedAt: backgroundedAt,
                                     now: clock.now()) {
        case .first:
            firstAppStartUploaded = true
            sendAppStart(resumeFromBackground: false)
        case .resume:
            sendAppStart(resumeFromBackground: true)
        case .none:
            break
        }
        backgroundedAt = nil
        // 归因未匹配成功 → 回前台补调（≥5min 节流；天枢点击数据回传延迟）
        retryAttributionOnForegroundIfNeeded()
        resumeHeartbeat()
        // 回前台触发批量队列 flush（文档 8.6.2：从后台返回上传未成功上传的）
        queue.flush()
    }

    /// 进后台（UIApplication.didEnterBackgroundNotification 接线；宿主测试直接调用）。
    public func handleEnterBackground() {
        backgroundedAt = clock.now()
        pauseHeartbeat()
    }

    // MARK: - 登录与数盟

    private func loginOnce() async {
        do {
            try await zhongtai.login()
            loginFailed = false
            gate.markLoginSucceeded()
            reportDigitalUnionIfPending()
            // 登录成功=网络确已真通：CDID 仍空则立刻补取（app-clarity fetchDUIfMissing
            // 口径；ShumengService 内部 ≥20s 节流防多路踩踏）
            if signals.shumengCDID?()?.isEmpty != false {
                signals.retryShumeng?()
            }
            tryAttribution()
        } catch {
            loginFailed = true
            Log.error("[Zhongtai] 登录失败（待网络恢复重试）: \(error.localizedDescription)")
        }
    }

    /// 数盟 id 上报：登录成功 ∧ 有 cdid ∧ 与上次成功上报值不同（Demo 去重口径）。
    private func reportDigitalUnionIfPending() {
        guard let cdid = signals.shumengCDID?(), !cdid.isEmpty, cdid != "none",
              cdid != UserDefaults.standard.string(forKey: "zhongtai.du.reported") else { return }
        let zhongtai = self.zhongtai
        Task {
            do {
                try await zhongtai.reportDigitalUnion(id: cdid)
                UserDefaults.standard.set(cdid, forKey: "zhongtai.du.reported")
            } catch {
                Log.error("[Zhongtai] 数盟id上报失败: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - 归因门控与补调

    /// 归因门控：登录 ∧ ATT 决策 ∧ 数盟回调或 2s 超时（无数盟装配时超时兜底直连）。
    /// 失败或未匹配成功 → 复位 attributed，由回前台补调路径续试（天枢侧点击数据
    /// 回传小时级延迟，冷启动单次调用匹配不上会长期标自然量——app-clarity cea94ff）。
    private func tryAttribution() {
        guard gate.canAttempt else { return }
        gate.markAttributionAttempted()
        let caidReady = signals.caidReady
        let clock = self.clock
        let zhongtai = self.zhongtai
        Task { [weak self] in
            // 1013 需求：归因上报前等 CAID 就绪（最多 2s，0.2s 轮询）。GDT 的 CAID 是
            // 启动后异步拉取（冷启 1~3s 窗口常处「请求中」），门控三条件齐了 CAID 未必到货
            // ——不等的话第一笔归因就不带 zgxMap。就绪即零等待；拿不到 CAID 的环境
            // （模拟器）2s 放行不挂链；未装配 GDT（caidReady nil）直接跳过。
            if let caidReady {
                let startedAt = clock.now()
                while CAIDWait.shouldKeepWaiting(ready: caidReady(), startedAt: startedAt, now: clock.now()) {
                    await clock.sleep(CAIDWait.pollSeconds)
                }
            }
            do {
                try await zhongtai.reportAttribution()
                if !zhongtai.attributionSucceeded {
                    self?.gate.markAttributionUnmatched()
                }
            } catch {
                self?.gate.markAttributionUnmatched()
                Log.error("[Zhongtai] 归因上报失败: \(error.localizedDescription)")
            }
            self?.onAttributionAttempted?()
        }
    }

    /// 归因回前台补调（≥5 分钟节流）：未匹配成功时补调，直至 isAttributionSuccess=true。
    /// 补调成功才触发 onAttributionAttempted（未成功的补调不浪费决策请求）。
    /// 修复轮 I-2：补调同样受 ATT 门控（`gate.attDecided`）——修复轮 A 之后 notDetermined
    /// 从瞬态变常态，新用户停在引导/订阅页期间回前台（登录已成功、节流首查即满足）
    /// 不得在无 ATT 决策时上报归因。选择「guard 补条件」而非「改走 tryAttribution()」：
    /// 保留 ForegroundRetryPolicy 的 ≥5 分钟节流与「未成功才补调」语义，且不打乱
    /// tryAttribution 的 markAttributionAttempted 门控时序（节流检查必须发生在标记之前）。
    private func retryAttributionOnForegroundIfNeeded() {
        let now = clock.now()
        guard gate.hasLogin, gate.attDecided,
              foregroundRetry.shouldRetry(atNow: now, succeeded: zhongtai.attributionSucceeded) else { return }
        foregroundRetry.recordAttempt(atNow: now)
        let zhongtai = self.zhongtai
        Task { [weak self] in
            try? await zhongtai.reportAttribution()
            if zhongtai.attributionSucceeded {
                self?.onAttributionAttempted?()
            }
        }
    }

    // MARK: - 生命周期接线（$AppStart + 心跳暂停恢复）

    private func observeLifecycle() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didBecomeActiveNotification,
                       object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleBecomeActive() }
        }
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                       object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleEnterBackground() }
        }
    }

    private func sendAppStart(resumeFromBackground: Bool) {
        let zhongtai = self.zhongtai
        Task {
            try? await zhongtai.reportEvent(name: "$AppStart",
                                            params: ["$resume_from_background": resumeFromBackground])
        }
    }

    // MARK: - 心跳（Demo TimeCountTool 口径；调度决策在 GuardianCore.HeartbeatScheduler）

    /// 暂停标志（@MainActor 串行读写；pause 与「sleep 后续排新任务」的取消竞态用它闭环）
    private var heartbeatPaused = false

    private func resumeHeartbeat() {
        heartbeatPaused = false
        heartbeatTask?.cancel()
        let overdue = heartbeat.resume(atNow: clock.now())
        if overdue {
            fireHeartbeat()          // 过期兜底（后台跨过期）回前台即补发
        } else {
            scheduleHeartbeat()
        }
    }

    private func scheduleHeartbeat() {
        let wait = heartbeat.waitForSend(atNow: clock.now())
        heartbeatTask = Task { [weak self] in
            await self?.clock.sleep(wait)
            guard let self, !Task.isCancelled, !self.heartbeatPaused else { return }
            self.fireHeartbeat()
        }
    }

    private func fireHeartbeat() {
        heartbeat.markSent(atNow: clock.now())
        AnchorReporter.shared.noteHeartbeat()
        let zhongtai = self.zhongtai
        // R-47-4（Task 47 修复轮）：发送任务开头复核暂停标志——派发后、执行前进入
        // 后台的那次上报不再发出。本 Task 在 @MainActor 方法内创建、继承主 actor
        // 隔离，复核与 pauseHeartbeat 在主线程串行：pause 先入队则复核必见 paused。
        // 已通过复核、进入网络层的那次不打断（现状不变）。
        Task { [weak self] in
            guard let self, !self.heartbeatPaused else { return }
            try? await zhongtai.reportEvent(name: "sdk_heartbeat", params: [:])
        }
        scheduleHeartbeat()
    }

    private func pauseHeartbeat() {
        heartbeatPaused = true
        heartbeatTask?.cancel()
        heartbeatTask = nil
        // deadline 不动：回前台按剩余等待（过期则立即补发）
    }
}
