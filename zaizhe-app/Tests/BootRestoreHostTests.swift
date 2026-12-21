import XCTest
import GuardianCore
@testable import Zaizhe

/// [sim] 宿主测试（修复轮 B；R-48-1 修订口径）：冷启动引导完成态还原——boot() 在
/// 派发首个事件前以持久 `finishedOnboarding` 还原 bootState；回访用户超时 / 权益就绪
/// 自动直达主流程，首次启动停留在启动页等点击「开始」。
/// SIM_READY=0 时整体 SKIPPED(sim)，不得假装跑过。
@MainActor
final class BootRestoreHostTests: XCTestCase {

    func testRestoredBootStateFollowsPersistedOnboardingFlag() {
        let suiteName = "boot-restore-tests"
        UserDefaults().removePersistentDomain(forName: suiteName)
        let suite = UserDefaults(suiteName: suiteName)!

        suite.set(true, forKey: "finishedOnboarding")
        var state = AppContainer.restoredBootState(defaults: suite)
        XCTAssertTrue(state.onboardingFinished)
        BootFlow.reduce(&state, .splashTimeout)
        XCTAssertEqual(state.stage, .main, "回访用户超时直达主流程（R-48-1 修订）")
        BootFlow.reduce(&state, .entitlementReady(.unsubscribed))
        XCTAssertEqual(state.stage, .main, "迟到权益只回填三态不改阶段")

        suite.removeObject(forKey: "finishedOnboarding")
        state = AppContainer.restoredBootState(defaults: suite)
        XCTAssertFalse(state.onboardingFinished)
        BootFlow.reduce(&state, .entitlementReady(.unsubscribed))
        XCTAssertEqual(state.stage, .splash, "首次启动（含 --reset-state 后）停留启动页等点击")
        BootFlow.reduce(&state, .splashStartTapped)
        XCTAssertEqual(state.stage, .guides, "首次启动点「开始」仍进引导")
    }
}
