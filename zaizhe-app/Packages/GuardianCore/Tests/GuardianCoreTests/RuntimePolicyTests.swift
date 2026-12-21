import XCTest
@testable import GuardianCore

/// Task 25：启动编排纯决策（归因门控 / CAID 等待 / $AppStart / 心跳 / 回前台补调）。
final class RuntimePolicyTests: XCTestCase {

    // MARK: AttributionGate

    func testGateBlocksUntilAllConditionsMet() {
        var gate = AttributionGate()
        XCTAssertFalse(gate.canAttempt)
        gate.markLoginSucceeded()
        XCTAssertFalse(gate.canAttempt, "缺 ATT 决策")
        gate.markATTDecided()
        XCTAssertFalse(gate.canAttempt, "缺数盟回调/超时")
        gate.markShumengDone()
        XCTAssertTrue(gate.canAttempt)
    }

    func testGateAttemptResetsWhenUnmatched() {
        var gate = AttributionGate(hasLogin: true, attDecided: true, shumengDone: true)
        gate.markAttributionAttempted()
        XCTAssertFalse(gate.canAttempt, "在途/已尝试时不再重发")
        gate.markAttributionUnmatched()
        XCTAssertTrue(gate.canAttempt, "未匹配成功复位后允许补调")
    }

    func testGateLoginFailureDoesNotUnlock() {
        var gate = AttributionGate()
        gate.markATTDecided()
        gate.markShumengDone()
        XCTAssertFalse(gate.canAttempt, "登录失败不得触发归因（登录是门控之一）")
    }

    // MARK: CAIDWait

    func testCAIDWaitBounds() {
        XCTAssertTrue(CAIDWait.shouldKeepWaiting(ready: false, startedAt: 0, now: 1.9))
        XCTAssertFalse(CAIDWait.shouldKeepWaiting(ready: false, startedAt: 0, now: 2.0))
        XCTAssertFalse(CAIDWait.shouldKeepWaiting(ready: false, startedAt: 0, now: 2.1))
        XCTAssertFalse(CAIDWait.shouldKeepWaiting(ready: true, startedAt: 0, now: 0))
        XCTAssertEqual(CAIDWait.maxSeconds, 2)
        XCTAssertEqual(CAIDWait.pollSeconds, 0.2, accuracy: 1e-9)
    }

    // MARK: AppStartPolicy

    func testAppStartFirstSend() {
        XCTAssertEqual(AppStartPolicy.decide(firstStartUploaded: false, backgroundedAt: nil, now: 100), .first)
    }

    func testAppStartResumeAfter30Seconds() {
        XCTAssertEqual(AppStartPolicy.decide(firstStartUploaded: true, backgroundedAt: 1000, now: 1030), .resume)
        XCTAssertEqual(AppStartPolicy.decide(firstStartUploaded: true, backgroundedAt: 1000, now: 1029.9), .none)
    }

    func testAppStartNoBackgroundTimestamp() {
        XCTAssertEqual(AppStartPolicy.decide(firstStartUploaded: true, backgroundedAt: nil, now: 5_000), .none)
    }

    // MARK: HeartbeatScheduler

    func testHeartbeatFirstSendAfterFiveMinutes() {
        var hb = HeartbeatScheduler()
        let overdue = hb.resume(atNow: 1_000)
        XCTAssertFalse(overdue)
        XCTAssertEqual(hb.waitForSend(atNow: 1_000), 300, accuracy: 1e-9, "首发 5 分钟")
        XCTAssertEqual(hb.waitForSend(atNow: 1_200), 100, accuracy: 1e-9, "剩余续计")
    }

    func testHeartbeatSwitchesTo25MinutesAfterFirstSend() {
        var hb = HeartbeatScheduler()
        _ = hb.resume(atNow: 0)
        hb.markSent(atNow: 300)
        XCTAssertTrue(hb.firstSent)
        XCTAssertEqual(hb.waitForSend(atNow: 300), 1500, accuracy: 1e-9, "之后 25 分钟一次")
    }

    func testHeartbeatPauseKeepsDeadlineAndResumeContinuesCountdown() {
        var hb = HeartbeatScheduler()
        _ = hb.resume(atNow: 0)
        hb.markSent(atNow: 300)                       // 第一跳发出，deadline=300+1500
        let deadlineBefore = hb.deadline
        // 后台 10 分钟（暂停 = 不动 scheduler，直接 resume）
        let overdue = hb.resume(atNow: 300 + 600)
        XCTAssertFalse(overdue, "未过期不补发")
        XCTAssertEqual(hb.deadline, deadlineBefore, "暂停期间 deadline 冻结")
        XCTAssertEqual(hb.waitForSend(atNow: 300 + 600), 900, accuracy: 1e-9, "剩余 900 秒续计")
    }

    func testHeartbeatOverdueSendsImmediatelyOnForeground() {
        var hb = HeartbeatScheduler()
        _ = hb.resume(atNow: 0)
        hb.markSent(atNow: 300)                       // deadline = 1800
        let overdue = hb.resume(atNow: 5_000)
        XCTAssertTrue(overdue, "后台跨过期 → 回前台立即补发")
        XCTAssertEqual(hb.waitForSend(atNow: 5_000), 0)
        hb.markSent(atNow: 5_000)
        XCTAssertEqual(hb.waitForSend(atNow: 5_000), 1500, accuracy: 1e-9)
    }

    func testHeartbeatReArmAfterOverdueSend() {
        var hb = HeartbeatScheduler()
        _ = hb.resume(atNow: 0)
        hb.markSent(atNow: 300)
        XCTAssertTrue(hb.resume(atNow: 5_000))
        hb.markSent(atNow: 5_000)
        let overdueAgain = hb.resume(atNow: 6_000)
        XCTAssertFalse(overdueAgain)
        XCTAssertEqual(hb.waitForSend(atNow: 6_000), 1500 - 1_000, accuracy: 1e-9)
    }

    // MARK: ForegroundRetryPolicy

    func testForegroundRetryThrottledToFiveMinutes() {
        var policy = ForegroundRetryPolicy()
        XCTAssertTrue(policy.shouldRetry(atNow: 100, succeeded: false), "初始（从未尝试）允许补调")
        policy.recordAttempt(atNow: 100)
        XCTAssertFalse(policy.shouldRetry(atNow: 200, succeeded: false), "5 分钟内不补调")
        XCTAssertTrue(policy.shouldRetry(atNow: 100 + 300, succeeded: false), "≥5 分钟允许补调")
        XCTAssertFalse(policy.shouldRetry(atNow: 100 + 300, succeeded: true), "已匹配成功不再补调")
    }
}
