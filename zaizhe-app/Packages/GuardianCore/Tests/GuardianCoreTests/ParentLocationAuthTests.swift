import XCTest
@testable import GuardianCore

/// Task 37：父母定位两步授权状态机（spec §5.3：进入家庭成功请求「使用期间」；
/// 授权后 App 第二次回到前台请求「始终」；两步先弹预说明；拒绝后不再重复弹系统框）。
final class ParentLocationAuthTests: XCTestCase {

    // MARK: 冷启动对账（进程重启后按系统状态跳过已完成的步骤）

    func testReconcileSkipsPromptsBySystemStatus() {
        var always = ParentLocationAuthMachine()
        always.reconcile(status: .always)
        XCTAssertEqual(always.stage, .completed, "系统已是始终 → 直接完成，不弹任何预说明")

        var whenInUse = ParentLocationAuthMachine()
        whenInUse.reconcile(status: .whenInUse)
        XCTAssertEqual(whenInUse.stage, .grantedWhenInUse, "已有使用期间授权 → 等第二次回前台请求始终")

        var denied = ParentLocationAuthMachine()
        denied.reconcile(status: .denied)
        XCTAssertEqual(denied.stage, .declined, "已拒绝 → declined（家庭设置保留引导入口）")

        var fresh = ParentLocationAuthMachine()
        fresh.reconcile(status: .notDetermined)
        XCTAssertEqual(fresh.stage, .notStarted, "未决定 → 保持未开始（进入家庭时弹第一步）")
    }

    // MARK: 第一步：进入家庭成功 → 预说明 → 请求使用期间

    func testStepOneFlow() {
        var machine = ParentLocationAuthMachine()
        machine.familyJoined()
        XCTAssertEqual(machine.stage, .awaitingExplain(.whenInUse), "进入家庭 → 弹第一步预说明")

        let action = machine.explainAccepted()
        XCTAssertEqual(action, .requestWhenInUse)
        XCTAssertEqual(machine.stage, .awaitingSystem(.whenInUse))

        machine.systemPromptShown()
        XCTAssertEqual(machine.authorizationChanged(.notDetermined), .none, "未决定不推进")
        XCTAssertEqual(machine.authorizationChanged(.whenInUse), .startService)
        XCTAssertEqual(machine.stage, .grantedWhenInUse, "第一步授权成功 → 等第二次回前台")
    }

    func testStepOneExplainDeclinedGoesDeclined() {
        var machine = ParentLocationAuthMachine()
        machine.familyJoined()
        machine.explainDeclined()
        XCTAssertEqual(machine.stage, .declined, "预说明点「暂不」→ declined，不再弹系统框")
        machine.familyJoined()
        XCTAssertEqual(machine.stage, .declined, "declined 后再次进入家庭也不重新弹")
        XCTAssertTrue(machine.isSettingsGuideNeeded)
    }

    func testStepOneSystemDeniedGoesDeclined() {
        var machine = ParentLocationAuthMachine()
        machine.familyJoined()
        _ = machine.explainAccepted()
        machine.systemPromptShown()
        XCTAssertEqual(machine.authorizationChanged(.denied), .none)
        XCTAssertEqual(machine.stage, .declined)
        XCTAssertTrue(machine.isSettingsGuideNeeded)
    }

    // MARK: 第二步：授权后第二次回到前台 → 预说明 → 请求始终

    func testStepTwoTriggersOnSecondForeground() {
        var machine = ParentLocationAuthMachine()
        machine.familyJoined()
        _ = machine.explainAccepted()
        _ = machine.authorizationChanged(.whenInUse)

        XCTAssertEqual(machine.foregrounded(), .none, "第一次回前台不触发")
        let action = machine.foregrounded()
        XCTAssertEqual(action, .showExplain(.always), "第二次回前台 → 弹第二步预说明")
        XCTAssertEqual(machine.stage, .awaitingExplain(.always))

        XCTAssertEqual(machine.explainAccepted(), .requestAlways)
        machine.systemPromptShown()
        XCTAssertEqual(machine.authorizationChanged(.always), .startService,
                       "始终授权落定 → 位置上报处于运行态")
        XCTAssertEqual(machine.stage, .completed)
    }

    func testStepTwoDeclinedStaysCompletedWhenInUse() {
        var machine = ParentLocationAuthMachine()
        machine.familyJoined()
        _ = machine.explainAccepted()
        _ = machine.authorizationChanged(.whenInUse)
        _ = machine.foregrounded()
        _ = machine.foregrounded()
        machine.explainDeclined()
        XCTAssertEqual(machine.stage, .declined, "第二步拒绝 → declined（使用期间授权保留，但不再弹框）")
    }

    func testStepTwoExplainOnceOnly() {
        var machine = ParentLocationAuthMachine()
        machine.familyJoined()
        _ = machine.explainAccepted()
        _ = machine.authorizationChanged(.whenInUse)
        _ = machine.foregrounded()
        XCTAssertEqual(machine.foregrounded(), .showExplain(.always))
        machine.explainDeclined()
        XCTAssertEqual(machine.foregrounded(), .none, "弹过预说明（无论接受与否）不再重复触发")
        XCTAssertEqual(machine.foregrounded(), .none)
    }

    func testAlwaysOnRelaunchDoesNotReExplain() {
        var machine = ParentLocationAuthMachine()
        machine.familyJoined()
        _ = machine.explainAccepted()
        _ = machine.authorizationChanged(.whenInUse)
        _ = machine.foregrounded()
        _ = machine.foregrounded()
        _ = machine.explainAccepted()
        machine.systemPromptShown()
        _ = machine.authorizationChanged(.always)
        XCTAssertEqual(machine.stage, .completed)
        XCTAssertEqual(machine.foregrounded(), .none, "完成后回前台无动作")
    }

    // MARK: 非父母身份不启动

    func testFamilyJoinedOnlyStartsForParent() {
        var machine = ParentLocationAuthMachine()
        machine.familyJoined(isParent: false)
        XCTAssertEqual(machine.stage, .notStarted, "子女身份不做定位两步授权")
    }

    func testCodableRoundtripPersistsStageAndCount() throws {
        var machine = ParentLocationAuthMachine()
        machine.familyJoined(isParent: true)
        _ = machine.explainAccepted()
        _ = machine.authorizationChanged(.whenInUse)
        _ = machine.foregrounded()
        let data = try JSONEncoder().encode(machine)
        let decoded = try JSONDecoder().decode(ParentLocationAuthMachine.self, from: data)
        XCTAssertEqual(decoded, machine, "stage 与回前台计数可持久化（UserDefaults 存 JSON）")
    }

    // MARK: 收尾（R-rt-14）：awaitingSystem 卡死归位 / declined 自愈

    func testReconcileRehomesStuckAwaitingSystem() {
        // 系统授权框在途期间杀 App：冷启动系统状态仍是 notDetermined，stage 停在
        // awaitingSystem(step)——既不重发请求也不弹预说明，该轮静默终结。冷启动
        // reconcile 时归位为 awaitingExplain(step)，下次会话状态变化重新弹预说明。
        var stuckWhenInUse = ParentLocationAuthMachine(stage: .awaitingSystem(.whenInUse))
        stuckWhenInUse.reconcile(status: .notDetermined)
        XCTAssertEqual(stuckWhenInUse.stage, .awaitingExplain(.whenInUse),
                       "awaitingSystem(.whenInUse) 卡死 → 归位为 awaitingExplain(.whenInUse)")

        var stuckAlways = ParentLocationAuthMachine(stage: .awaitingSystem(.always))
        stuckAlways.reconcile(status: .notDetermined)
        XCTAssertEqual(stuckAlways.stage, .awaitingExplain(.always),
                       "awaitingSystem(.always) 卡死 → 归位为 awaitingExplain(.always)")

        var fresh = ParentLocationAuthMachine()
        fresh.reconcile(status: .notDetermined)
        XCTAssertEqual(fresh.stage, .notStarted, "notStarted 不受 notDetermined 对账影响")
    }

    // MARK: R-rt-15（Task 37 修复轮二）：拒绝后不再重复弹系统框

    func testAwaitingAlwaysUpgradedToWhenInUseGoesDeclinedNoReprompt() {
        // 升级框选「保持仅使用期间」（授权状态不变、无回调）或系统框期间杀 App 后冷启动
        // 首回调 .whenInUse——= 拒绝升级，落 declined，此后不再自动弹预说明/系统框
        // （spec §5.3：用户拒绝后不再重复弹系统框，只在家庭设置保留引导入口）。
        var machine = ParentLocationAuthMachine(stage: .awaitingSystem(.always))
        XCTAssertEqual(machine.authorizationChanged(.whenInUse), .none,
                       "没有新的授权事实，不返回 startService")
        XCTAssertEqual(machine.stage, .declined, "不再重弹")
        XCTAssertEqual(machine.foregrounded(), .none, "拒绝后回前台不触发第二步预说明")
    }

    func testDeclinedWithAlwaysReEnableCompletesAndStartsService() {
        // R-rt-15：declined 后用户在系统设置里升级到「始终」→ completed + startService
        //（运行时路径；冷启动路径由 testReconcileDeclinedWithAlwaysReEnableCompletes 覆盖）。
        var machine = ParentLocationAuthMachine(stage: .declined)
        XCTAssertEqual(machine.authorizationChanged(.always), .startService)
        XCTAssertEqual(machine.stage, .completed)
        XCTAssertFalse(machine.isSettingsGuideNeeded, "授权已足够，引导行随之消失")
    }

    func testReconcileWhenInUseFollowsRt15() {
        // R-rt-15 冷启动口径：awaitingSystem(.always) + .whenInUse → declined（不再重弹）；
        // declined + .whenInUse 保持 declined（订正 R-rt-14 的回退）；随后回前台恒 .none。
        var stuckAlways = ParentLocationAuthMachine(stage: .awaitingSystem(.always))
        stuckAlways.reconcile(status: .whenInUse)
        XCTAssertEqual(stuckAlways.stage, .declined,
                       "升级框选「保持仅使用期间」后冷启动 → declined，不再重弹")
        XCTAssertEqual(stuckAlways.foregrounded(), .none)

        var declined = ParentLocationAuthMachine(stage: .declined)
        declined.reconcile(status: .whenInUse)
        XCTAssertEqual(declined.stage, .declined, "declined 不回退 grantedWhenInUse（订正 R-rt-14）")
        XCTAssertEqual(declined.foregrounded(), .none)
    }

    func testReconcileDeclinedWithAlwaysReEnableCompletes() {
        // R-rt-15：declined 后用户在系统设置里升级到「始终」→ completed（唯一仍会推进的
        // 自愈路径）；授权已足够，引导行随之消失。
        var always = ParentLocationAuthMachine(stage: .declined)
        always.reconcile(status: .always)
        XCTAssertEqual(always.stage, .completed, "declined 自愈：→ completed")
        XCTAssertFalse(always.isSettingsGuideNeeded, "授权已足够（always），引导行随之消失")
    }

    func testAuthorizationChangedDeclinedStaysDeclinedReturnsStartService() {
        // R-rt-15（订正 R-rt-14）：declined 不回退 grantedWhenInUse——拒绝后不再重复弹
        // 预说明/系统框；但用户在系统设置里开了定位，上报应处于运行态（返回 .startService）。
        var machine = ParentLocationAuthMachine(stage: .declined)
        XCTAssertEqual(machine.authorizationChanged(.whenInUse), .startService,
                       "用户在系统设置里开了定位 → 上报应处于运行态")
        XCTAssertEqual(machine.stage, .declined, "declined 不回退 grantedWhenInUse（订正 R-rt-14）")
    }
}
