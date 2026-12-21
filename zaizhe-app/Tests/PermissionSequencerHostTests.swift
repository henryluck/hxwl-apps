import XCTest
import Capabilities
import GuardianCore

/// [sim] 宿主测试：权限序列幂等与顺序（先通知、出结果后再 ATT）。
/// SIM_READY=0 时整体 SKIPPED(sim)，不得假装跑过。
@MainActor
final class PermissionSequencerHostTests: XCTestCase {

    func testRunsOnceAndNotifiesBeforeATT() async throws {
        let suiteName = "permission-sequencer-tests"
        UserDefaults().removePersistentDomain(forName: suiteName)
        let suite = UserDefaults(suiteName: suiteName)!
        var order: [String] = []
        let sequencer = PermissionSequencer(
            notificationGranter: { order.append("notification"); return true },
            attDecider: { order.append("att") },
            defaults: suite)
        sequencer.runAfterPaywallGate()
        sequencer.runAfterPaywallGate()   // 幂等：进程内标记挡住重复触发
        try await Task.sleep(nanoseconds: 200_000_000)   // 等 async 序列跑完
        XCTAssertEqual(order, ["notification", "att"], "先通知、出结果后再 ATT；只跑一轮")
        XCTAssertTrue(suite.bool(forKey: "zaizhe.permissionSequence.done"))

        // 持久标志：新实例不再跑
        var ranAgain = false
        let second = PermissionSequencer(notificationGranter: { ranAgain = true; return true },
                                         attDecider: {}, defaults: suite)
        second.runAfterPaywallGate()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertFalse(ranAgain, "done 标志已置位不再请求")
    }

    // MARK: - 修复轮 A/E2：ATT 出结果通知运行时；持久标志序列完成后才落

    /// 挂起序列的释放器（通知步等待期间检查 done 标志尚未落）。
    private final class ReleaseBox: @unchecked Sendable {
        var continuation: CheckedContinuation<Void, Never>?
    }

    func testDoneFlagLandsAfterSequenceCompletesAndNotifiesATTDone() async throws {
        let suiteName = "permission-sequencer-tests-fix"
        UserDefaults().removePersistentDomain(forName: suiteName)
        let suite = UserDefaults(suiteName: suiteName)!
        let box = ReleaseBox()
        var order: [String] = []
        let sequencer = PermissionSequencer(
            notificationGranter: {
                order.append("notification")
                await withCheckedContinuation { box.continuation = $0 }
                return true
            },
            attDecider: { order.append("att") },
            defaults: suite)
        var attDoneNotifications = 0
        sequencer.onATTDecided = { attDoneNotifications += 1 }

        sequencer.runAfterPaywallGate()
        try await Task.sleep(nanoseconds: 200_000_000)   // 通知步挂起中
        XCTAssertEqual(order, ["notification"])
        XCTAssertFalse(suite.bool(forKey: "zaizhe.permissionSequence.done"),
                       "序列未完成不落持久标志（弹框期间杀 App 不永久跳过本轮权限）")

        box.continuation?.resume()   // 通知出结果 → ATT → 完成
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(order, ["notification", "att"], "通知出结果后再 ATT")
        XCTAssertEqual(attDoneNotifications, 1, "ATT 步骤结束后通知运行时续归因（修复轮 A）")
        XCTAssertTrue(suite.bool(forKey: "zaizhe.permissionSequence.done"), "序列完成后才落持久标志")
    }
}
