import XCTest
@testable import GuardianCore

/// Task 26：启动流程 reducer（spec §5.3 每条规则的落点测试）。
final class BootFlowTests: XCTestCase {

    func testInitialStateIsSplash() {
        XCTAssertEqual(BootState.initial.stage, .splash)
        XCTAssertNil(BootState.initial.entitlement)
        XCTAssertFalse(BootState.initial.permissionSequenceRequested)
    }

    /// R-48-1：splash 停留到用户点「开始」——权益就绪只回填三态，不再自动放行。
    func testEntitlementReadyKeepsSplashUntilStartTapped() {
        var state = BootState.initial
        BootFlow.reduce(&state, .entitlementReady(.unsubscribed))
        XCTAssertEqual(state.stage, .splash, "权益就绪不自动离开启动页（R-48-1 点击「开始」口径）")
        XCTAssertEqual(state.entitlement, .unsubscribed, "三态已回填，供引导结束的订阅页决策")
    }

    /// R-48-1（修订）：回访用户（引导已完成）保持原行为——权益就绪直达主流程，
    /// 不被迫点「开始」；首启用户绝不因权益就绪自动进引导（上一条覆盖）。
    func testEntitlementReadyAdvancesReturningUserToMainDirectly() {
        var state = BootState(stage: .splash, entitlement: nil, onboardingFinished: true)
        BootFlow.reduce(&state, .entitlementReady(.subscribed))
        XCTAssertEqual(state.stage, .main, "回访用户权益就绪直达主流程（R-48-1 修订）")
        XCTAssertEqual(state.entitlement, .subscribed, "三态已回填")
        // 「开始」按钮仍显示可点：guard 使自动放行后的点击成为空操作（不回流 / 不翻转到引导）
        BootFlow.reduce(&state, .splashStartTapped)
        XCTAssertEqual(state.stage, .main, "自动放行后点「开始」仍是 main")
    }

    /// R-48-1：1.5 秒到点只是权益查询窗口结束，不再自动放行；「开始」才进引导。
    func testSplashTimeoutKeepsSplashUntilStartTapped() {
        var state = BootState.initial
        BootFlow.reduce(&state, .splashTimeout)
        XCTAssertEqual(state.stage, .splash, "超时不自动离开启动页")
        XCTAssertNil(state.entitlement)
        BootFlow.reduce(&state, .splashStartTapped)
        XCTAssertEqual(state.stage, .guides, "点「开始」→ 首次启动进引导")
    }

    /// R-48-1：非 splash 阶段忽略「开始」事件。
    func testSplashStartTappedIgnoredOutsideSplashStage() {
        var state = BootState(stage: .guides, entitlement: .unsubscribed)
        BootFlow.reduce(&state, .splashStartTapped)
        XCTAssertEqual(state.stage, .guides, "引导阶段忽略启动页「开始」事件")
    }

    func testGuidesFinishedWithUnsubscribedShowsPaywall() {
        var state = BootState(stage: .guides, entitlement: .unsubscribed)
        BootFlow.reduce(&state, .guidesFinished)
        XCTAssertEqual(state.stage, .paywall(.afterGuide), "未订阅在引导「继续」时弹订阅页")
        XCTAssertFalse(state.permissionSequenceRequested, "权限序列等订阅页关闭后再跑")
    }

    func testGuidesFinishedWithExpiredShowsPaywall() {
        var state = BootState(stage: .guides, entitlement: .expired)
        BootFlow.reduce(&state, .guidesFinished)
        XCTAssertEqual(state.stage, .paywall(.afterGuide), "过期用户也弹订阅页")
    }

    func testGuidesFinishedWithSubscribedSkipsPaywall() {
        var state = BootState(stage: .guides, entitlement: .subscribed)
        BootFlow.reduce(&state, .guidesFinished)
        XCTAssertEqual(state.stage, .main, "已订阅不弹订阅页（D4）")
        XCTAssertTrue(state.permissionSequenceRequested, "订阅页不需要出现时在引导结束直接跑权限序列")
    }

    func testGuidesFinishedWithUnknownEntitlementSkipsPaywall() {
        var state = BootState(stage: .guides, entitlement: nil)
        BootFlow.reduce(&state, .guidesFinished)
        XCTAssertEqual(state.stage, .main, "权益未知不弹订阅页（宁可少弹不误弹已订阅用户）")
        XCTAssertTrue(state.permissionSequenceRequested)
    }

    func testPaywallClosedGoesMainAndRequestsPermissionSequence() {
        var state = BootState(stage: .paywall(.afterGuide), entitlement: .unsubscribed)
        BootFlow.reduce(&state, .paywallClosed(.dismissed))
        XCTAssertEqual(state.stage, .main)
        XCTAssertTrue(state.permissionSequenceRequested, "关闭订阅页后跑权限序列")
        XCTAssertEqual(state.entitlement, .unsubscribed)
    }

    func testPaywallPurchasedMarksEntitlementSubscribed() {
        var state = BootState(stage: .paywall(.afterGuide), entitlement: .unsubscribed)
        BootFlow.reduce(&state, .paywallClosed(.purchased))
        XCTAssertEqual(state.stage, .main)
        XCTAssertEqual(state.entitlement, .subscribed, "购买成功后权益置为已订阅")
        XCTAssertTrue(state.permissionSequenceRequested)
    }

    func testPaywallClosedIgnoredOutsidePaywallStage() {
        var state = BootState(stage: .main, entitlement: .unsubscribed)
        BootFlow.reduce(&state, .paywallClosed(.dismissed))
        XCTAssertEqual(state.stage, .main)
        XCTAssertFalse(state.permissionSequenceRequested, "非订阅页阶段忽略该事件")
    }

    func testSessionChangeUpdatesStateWithoutTouchingStage() {
        var state = BootState(stage: .guides, entitlement: .unsubscribed)
        BootFlow.reduce(&state, .sessionChanged(.inFamily(role: .parent)))
        XCTAssertEqual(state.session, .inFamily(role: .parent))
        XCTAssertEqual(state.stage, .guides, "会话推进不改阶段")
    }

    func testGuidesFinishedIgnoredOutsideGuidesStage() {
        var state = BootState.initial
        BootFlow.reduce(&state, .guidesFinished)
        XCTAssertEqual(state.stage, .splash, "splash 阶段忽略引导结束事件")
    }

    func testUnjoinedHomeSelection() {
        XCTAssertTrue(SessionState.unknown.showsUnjoinedHome)
        XCTAssertTrue(SessionState.notLoggedIn.showsUnjoinedHome)
        XCTAssertTrue(SessionState.noFamily.showsUnjoinedHome)
        XCTAssertFalse(SessionState.inFamily(role: .parent).showsUnjoinedHome, "已加入家庭进对应端首页")
        XCTAssertFalse(SessionState.inFamily(role: .child).showsUnjoinedHome)
    }

    // MARK: - 修复轮 B：冷启动还原引导完成态（老用户不得卡死引导页）

    /// R-48-1（修订）：还原 onboardingFinished 的回访用户——超时 / 权益就绪都自动
    /// 直达主流程（不进引导、不被迫点「开始」）；两种事件先后顺序不影响终态。
    func testRestoredOnboardingFinishedGoesMainDirectly() {
        var state = BootState.restored(onboardingFinished: true)
        XCTAssertTrue(state.onboardingFinished)
        BootFlow.reduce(&state, .splashTimeout)
        XCTAssertEqual(state.stage, .main, "回访用户超时直达主流程（R-48-1 修订）")
        BootFlow.reduce(&state, .splashStartTapped)
        XCTAssertEqual(state.stage, .main, "自动放行后点「开始」仍是 main（guard 防回流）")
        var paid = BootState.restored(onboardingFinished: true)
        BootFlow.reduce(&paid, .entitlementReady(.subscribed))
        XCTAssertEqual(paid.stage, .main, "回访用户权益就绪同样直达主流程")
        XCTAssertFalse(paid.permissionSequenceRequested, "直达 main 不置权限序列（壳层 .main 进入点补偿）")
    }

    /// R-48-1（修订）不变量③：回访用户 `entitlementReady → splashTimeout` 与
    /// `splashTimeout → entitlementReady` 两种顺序终态一致（main + 三态已回填）。
    func testReturningUserReadyAndTimeoutOrderIndependent() {
        var readyFirst = BootState(stage: .splash, onboardingFinished: true)
        BootFlow.reduce(&readyFirst, .entitlementReady(.subscribed))
        BootFlow.reduce(&readyFirst, .splashTimeout)
        XCTAssertEqual(readyFirst.stage, .main)
        XCTAssertEqual(readyFirst.entitlement, .subscribed)
        XCTAssertFalse(readyFirst.permissionSequenceRequested)

        var timeoutFirst = BootState(stage: .splash, onboardingFinished: true)
        BootFlow.reduce(&timeoutFirst, .splashTimeout)
        BootFlow.reduce(&timeoutFirst, .entitlementReady(.subscribed))
        XCTAssertEqual(timeoutFirst.stage, .main)
        XCTAssertEqual(timeoutFirst.entitlement, .subscribed)
        XCTAssertFalse(timeoutFirst.permissionSequenceRequested)
    }

    /// R-48-1：首次启动（还原为未完成）点「开始」进引导。
    func testRestoredOnboardingUnfinishedGuidesOnStartTapped() {
        var state = BootState.restored(onboardingFinished: false)
        XCTAssertFalse(state.onboardingFinished)
        BootFlow.reduce(&state, .entitlementReady(.unsubscribed))
        XCTAssertEqual(state.stage, .splash, "权益就绪不放行（R-48-1）")
        BootFlow.reduce(&state, .splashStartTapped)
        XCTAssertEqual(state.stage, .guides, "首次启动点「开始」进引导")
    }

    // MARK: - 修复轮（Task 28 C0，R-iOS-35）：超时后权益迟到补派发

    /// R-48-1 口径下的迟到权益：超时后启动页停留（等「开始」），迟到权益照常回填三态；
    /// 点「开始」进引导后，引导「继续」按真实三态弹订阅页（未订阅 → paywall），
    /// 而不是按权益未知（nil）直接进 main 不弹（spec §5.3「继续」口径）。
    func testLateEntitlementAfterSplashTimeoutDrivesPaywallOnGuidesFinished() {
        var state = BootState.initial
        BootFlow.reduce(&state, .splashTimeout)
        XCTAssertEqual(state.stage, .splash)
        XCTAssertNil(state.entitlement)
        // 迟到的权益复核到账（R-iOS-33：就绪 = 三态已判定；新用户三态 = unsubscribed）
        BootFlow.reduce(&state, .entitlementReady(.unsubscribed))
        XCTAssertEqual(state.stage, .splash, "迟到权益不改阶段（仍在启动页等「开始」）")
        XCTAssertEqual(state.entitlement, .unsubscribed, "但三态已回填")
        BootFlow.reduce(&state, .splashStartTapped)
        XCTAssertEqual(state.stage, .guides, "点「开始」进引导")
        BootFlow.reduce(&state, .guidesFinished)
        XCTAssertEqual(state.stage, .paywall(.afterGuide), "引导「继续」按真实未订阅弹订阅页")
    }

    /// 回访用户（还原 onboardingFinished）：超时自动直达 main，迟到权益只回填三态，
    /// 不得补弹订阅页（宁可少弹不误弹）、不置权限序列（一次安装只问一轮）。
    /// （R-48-1 修订：删掉中间的点击步骤——回访用户超时即自动进 main。）
    func testLateEntitlementAfterStartKeepsMainWithoutPaywall() {
        var state = BootState.restored(onboardingFinished: true)
        BootFlow.reduce(&state, .splashTimeout)
        XCTAssertEqual(state.stage, .main, "回访用户超时直达主流程")
        BootFlow.reduce(&state, .entitlementReady(.unsubscribed))
        XCTAssertEqual(state.stage, .main, "迟到权益不改阶段")
        XCTAssertEqual(state.entitlement, .unsubscribed, "仅回填三态")
        // 权益回填不触发任何订阅页呈现（无 guidesFinished 可再消费）
        XCTAssertEqual(state.permissionSequenceRequested, false, "老用户不置权限序列（一次安装只问一轮）")
    }
}
