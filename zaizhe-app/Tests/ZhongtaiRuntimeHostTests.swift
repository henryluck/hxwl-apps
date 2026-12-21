import XCTest
import Capabilities
import GuardianCore

/// [sim] 宿主测试：假 ZhongtaiService + 虚拟时钟驱动 ZhongtaiRuntime 状态机
/// （登录失败→网络恢复重试、归因门控、心跳暂停）。SIM_READY=0 时整体 SKIPPED(sim)。

@MainActor
final class ZhongtaiRuntimeHostTests: XCTestCase {

    /// 假中台服务：只记录调用。runtime 是 @MainActor，但本类型非隔离——async 方法
    /// 被调用后会跳到协作线程池执行，计数与主线程代码之间没有顺序保证（R-47-4：
    /// 旧注释「全部在主线程被调」是错误假设，2026-12-20 修复轮订正）；需要顺序的
    /// 断言一律用 settle(until:) 或「先等在途落定再计数」。
    final class FakeZhongtai: ZhongtaiService {
        var isConfigured = true
        var userId: Int64?
        var attributionSucceeded = false
        var userLocation: String?
        var customizeCodes: [Int] = []
        private(set) var loginAttempts = 0
        private(set) var attributionAttempts = 0
        private(set) var heartbeatCount = 0
        private(set) var appStarts: [Bool] = []
        private(set) var digitalUnionReports: [String] = []
        var loginError: Error?
        var nextAttributionSucceeds = true

        func login() async throws {
            loginAttempts += 1
            if let loginError { throw loginError }
            userId = 7
        }

        func reportAttribution() async throws {
            attributionAttempts += 1
            attributionSucceeded = nextAttributionSucceeds
        }

        func reportDigitalUnion(id: String) async throws {
            digitalUnionReports.append(id)
        }

        func reportBehavior(code: Int, value: Int) async throws {}

        func reportEvent(name: String, params: [String: Any]) async throws {
            if name == "sdk_heartbeat" { heartbeatCount += 1 }
            if name == "$AppStart" {
                appStarts.append(params["$resume_from_background"] as? Bool ?? false)
            }
        }

        func reportEventsBatch(_ sensorList: [JSONValue]) async throws {}
        func setProfile(params: [String: Any], create: Bool) async throws {}
        func storeCatalog(commodityProperty: String?) async throws -> [StoreProduct] { [] }
        func storeOrder(type: Int, commodityId: String, commoditNum: String,
                        identifier: Int64?) async throws -> String? { nil }
        func storeVerify(_ body: StoreVerifyRequest) async throws {}
        func storeRestore(_ body: StoreRestoreRequest) async throws {}
        func storeState(_ body: StoreStateRequest) async throws {}
        func submitFeedback(_ body: FeedbackRequest) async throws -> FeedbackResult {
            FeedbackResult(id: 0)
        }
        func makeCommonProps() async -> [String: Any] { [:] }
    }

    /// 虚拟时钟：sleep(wait) 把虚拟时间推进 wait 秒（决策时序确定性推进），再让权 1ms。
    final class VirtualClock {
        private let lock = NSLock()
        private var seconds: TimeInterval = 1_000_000

        var now: TimeInterval {
            lock.lock(); defer { lock.unlock() }
            return seconds
        }

        func advance(_ dt: TimeInterval) {
            lock.lock(); defer { lock.unlock() }
            seconds += max(dt, 0)
        }

        func makeClock() -> ZhongtaiRuntime.Clock {
            .init(now: { [self] in self.now },
                  sleep: { [self] wait in
                      self.advance(wait)
                      try? await Task.sleep(nanoseconds: 1_000_000)
                  })
        }
    }

    private func makeQueue() -> EventBatchQueue {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zaizhe-runtime-tests-\(UUID().uuidString)", isDirectory: true)
        return EventBatchQueue(store: EventFileStore(directory: dir))
    }

    /// 等 async 任务链落定（条件满足或超时）。
    private func settle(until condition: () -> Bool, timeout: TimeInterval = 3) async {
        let start = Date()
        while !condition() && Date().timeIntervalSince(start) < timeout {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func testLoginFailureThenRetryOnNetworkRecovery() async throws {
        let fake = FakeZhongtai()
        fake.loginError = APIError(code: 9003, message: "上游不可达")
        let clock = VirtualClock()
        let runtime = ZhongtaiRuntime(zhongtai: fake, signals: .init(),
                                      clock: clock.makeClock(), eventQueue: makeQueue())
        runtime.start()
        await settle(until: { fake.loginAttempts >= 1 })
        XCTAssertEqual(fake.loginAttempts, 1, "首登失败只尝试一次")
        XCTAssertEqual(fake.attributionAttempts, 0, "登录失败不得触发归因（门控）")
        fake.loginError = nil
        runtime.handleNetworkSatisfied()   // NetworkMonitor.onPathSatisfied 接线的入口
        await settle(until: { fake.attributionAttempts >= 1 })
        XCTAssertEqual(fake.loginAttempts, 2, "网络恢复后重试登录成功")
        XCTAssertEqual(fake.attributionAttempts, 1, "登录成功后归因放行（ATT/数盟走 2s 超时兜底）")
        XCTAssertEqual(fake.appStarts, [false], "启动首传 $AppStart（resume=false）")
        runtime.handleEnterBackground()   // 停心跳任务，收尾
    }

    func testAttributionDelaysUntilCAIDReady() async throws {
        let fake = FakeZhongtai()
        var caidReady = false
        let clock = VirtualClock()
        let runtime = ZhongtaiRuntime(
            zhongtai: fake,
            signals: .init(attDecider: { true }, setupShumeng: {}, shumengCDID: { "test-cdid" },
                           caidReady: { caidReady }),
            clock: clock.makeClock(), eventQueue: makeQueue())
        runtime.start()
        // 前几轮轮询 CAID 未就绪（每次 poll 虚拟推进 0.2s）；就绪后归因立即发出
        try await Task.sleep(nanoseconds: 50_000_000)
        caidReady = true
        await settle(until: { fake.attributionAttempts >= 1 })
        XCTAssertEqual(fake.attributionAttempts, 1, "CAID 就绪后才发归因（有界等待）")
        XCTAssertEqual(fake.digitalUnionReports, ["test-cdid"], "登录后数盟 CDID 上报")
        runtime.handleEnterBackground()
    }

    func testAppStartResumesOnlyAfter30SecondsInBackground() async throws {
        let fake = FakeZhongtai()
        let clock = VirtualClock()
        let runtime = ZhongtaiRuntime(zhongtai: fake, signals: .init(attDecider: { true }, setupShumeng: {}),
                                      clock: clock.makeClock(), eventQueue: makeQueue())
        runtime.start()
        await settle(until: { !fake.appStarts.isEmpty })
        XCTAssertEqual(fake.appStarts, [false])
        runtime.handleEnterBackground()
        clock.advance(10)                // 后台 10 秒
        runtime.handleBecomeActive()
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(fake.appStarts, [false], "后台 <30 秒回前台不补传")
        runtime.handleEnterBackground()
        clock.advance(31)                // 后台再 31 秒（跨 30 秒阈值）
        runtime.handleBecomeActive()
        await settle(until: { fake.appStarts.count >= 2 })
        XCTAssertEqual(fake.appStarts, [false, true], "后台 ≥30 秒回前台补传（resume=true）")
        runtime.handleEnterBackground()   // 停心跳任务，收尾
    }

    func testHeartbeatSendsThenPausesInBackground() async throws {
        let fake = FakeZhongtai()
        let clock = VirtualClock()
        let runtime = ZhongtaiRuntime(zhongtai: fake, signals: .init(attDecider: { true }, setupShumeng: {}),
                                      clock: clock.makeClock(), eventQueue: makeQueue())
        runtime.start()
        await settle(until: { fake.heartbeatCount >= 1 })
        XCTAssertGreaterThanOrEqual(fake.heartbeatCount, 1, "首发心跳（虚拟时钟推进 5 分钟档）")
        runtime.handleEnterBackground()   // 后台暂停计时（任务取消 + 暂停标志 + 在途复核）
        // R-47-4（Task 47 修复轮）确定性断言：先等一小段让「派发后、执行前」在途的
        // 那一次落定（计数不再增长），记下 settled；再等 200 毫秒断言计数不再变化。
        // 虚拟时钟下未暂停时心跳每几毫秒一发——暂停失效会在 200 毫秒里多出几十次，
        // 断言强度足够；不靠加长等待或重试。
        try await Task.sleep(nanoseconds: 100_000_000)
        let settled = fake.heartbeatCount
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(fake.heartbeatCount, settled,
                       "后台暂停后不再发送心跳（200 毫秒窗口计数不变）")
    }

    // MARK: - 修复轮 A：冷启动不弹 ATT 框

    func testATTUndecidedHoldsGateUntilHandleATTDecided() async throws {
        let fake = FakeZhongtai()
        let clock = VirtualClock()
        // attDecider 返回 false = notDetermined（启动只消费既有决策，不发起请求）
        let runtime = ZhongtaiRuntime(
            zhongtai: fake,
            signals: .init(attDecider: { false }, setupShumeng: {}, shumengCDID: { "fixup-cdid" }),
            clock: clock.makeClock(), eventQueue: makeQueue())
        runtime.start()
        await settle(until: { fake.loginAttempts >= 1 })
        try await Task.sleep(nanoseconds: 50_000_000)   // 2s 数盟超时兜底（虚拟时钟即刻走完）
        XCTAssertEqual(fake.attributionAttempts, 0, "ATT 未决定 → 归因门控保持关闭（启动不弹框）")
        runtime.handleATTDecided()   // 权限序列 ATT 步骤出结果（拒绝也算已决定）
        await settle(until: { fake.attributionAttempts >= 1 })
        XCTAssertEqual(fake.attributionAttempts, 1, "ATT 决策到达后归因放行（无 IDFA 照常归因）")
        runtime.handleEnterBackground()
    }

    func testATTDecidedAtStartupConsumesDecisionWithoutRequest() async throws {
        let fake = FakeZhongtai()
        let clock = VirtualClock()
        // attDecider 返回 true = 启动时已有决策（授权/拒绝/受限）→ 直接置门控续归因
        let runtime = ZhongtaiRuntime(zhongtai: fake,
                                      signals: .init(attDecider: { true }, setupShumeng: {}),
                                      clock: clock.makeClock(), eventQueue: makeQueue())
        runtime.start()
        await settle(until: { fake.attributionAttempts >= 1 })
        XCTAssertEqual(fake.attributionAttempts, 1, "既有决策直接消费（不等待权限序列）")
        runtime.handleEnterBackground()
    }

    /// 修复轮 I-2：回前台归因补调必须遵守 ATT 门控。notDetermined 成为常态后，
    /// 新用户停在引导/订阅页期间切后台再回来（登录已成功、节流首查即满足）
    /// 不得在无 ATT 决策时上报归因；决策到达后才放行。
    func testForegroundRetryHonorsATTGate() async throws {
        let fake = FakeZhongtai()
        fake.nextAttributionSucceeds = false   // 未成功 → 补调路径续试
        let clock = VirtualClock()
        let runtime = ZhongtaiRuntime(
            zhongtai: fake,
            signals: .init(attDecider: { false }, setupShumeng: {}, shumengCDID: { "cdid-retry" }),
            clock: clock.makeClock(), eventQueue: makeQueue())
        runtime.start()
        await settle(until: { fake.loginAttempts >= 1 })
        try await Task.sleep(nanoseconds: 50_000_000)   // 2s 数盟超时兜底（虚拟时钟即刻走完）
        XCTAssertEqual(fake.attributionAttempts, 0, "ATT 未决定：主路径与补调都不发归因")
        runtime.handleBecomeActive()   // 回前台（老实现在此直发补调）
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(fake.attributionAttempts, 0, "ATT 未决定时回前台补调不发归因（I-2）")
        // 决策到达：主路径放行（失败），未成功才留给回前台补调
        runtime.handleATTDecided()
        await settle(until: { fake.attributionAttempts >= 1 })
        XCTAssertEqual(fake.attributionAttempts, 1, "ATT 已决定后归因放行")
        runtime.handleEnterBackground()
        clock.advance(10)
        runtime.handleBecomeActive()   // 回前台：未成功 + ≥5 分钟节流满足 → 补调
        await settle(until: { fake.attributionAttempts >= 2 })
        XCTAssertEqual(fake.attributionAttempts, 2, "ATT 已决定后回前台补调才发")
        runtime.handleEnterBackground()
    }
}
