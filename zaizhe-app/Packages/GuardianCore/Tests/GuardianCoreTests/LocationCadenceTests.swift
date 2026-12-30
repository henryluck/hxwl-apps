import XCTest
@testable import GuardianCore

/// Task 37：上报节奏判定（静止心跳 5 分钟 vs 移动 25 米）与入队前单点过滤。
final class LocationCadenceTests: XCTestCase {

    private func point(_ ts: Millis, lat: Double = 30.0, lng: Double = 120.0, acc: Double = 10) -> TrackPoint {
        TrackPoint(ts: ts, lat: lat, lng: lng, acc: acc)
    }

    // MARK: 单点有效性过滤

    func testValidSamplePasses() {
        XCTAssertTrue(LocationCadence.isValidSample(lat: 30.0, lng: 120.0, acc: 10))
        XCTAssertTrue(LocationCadence.isValidSample(lat: -90, lng: 180, acc: 0),
                      "边界经纬度与 0 精度合法")
        XCTAssertTrue(LocationCadence.isValidSample(lat: 39.9, lng: 116.4, acc: 65),
                      "精度差只影响质量，不算非法")
    }

    func testInvalidSampleRejected() {
        XCTAssertFalse(LocationCadence.isValidSample(lat: 30.0, lng: 120.0, acc: -1),
                       "负精度 = 定位无效（CLLocation horizontalAccuracy < 0）")
        XCTAssertFalse(LocationCadence.isValidSample(lat: 91, lng: 120.0, acc: 10))
        XCTAssertFalse(LocationCadence.isValidSample(lat: 30.0, lng: -181, acc: 10))
        XCTAssertFalse(LocationCadence.isValidSample(lat: Double.nan, lng: 120.0, acc: 10))
        XCTAssertFalse(LocationCadence.isValidSample(lat: 30.0, lng: Double.infinity, acc: 10))
    }

    // MARK: 首点必报

    func testFirstSampleAlwaysEnqueued() {
        XCTAssertTrue(LocationCadence.shouldEnqueue(sample: point(1_000), previous: nil))
    }

    // MARK: 静止心跳：距上个入队点 ≥ 5 分钟必报

    func testHeartbeatAfterFiveMinutes() {
        let previous = point(0, lat: 30.0, lng: 120.0)
        let sample = point(LocationCadence.heartbeatMillis, lat: 30.0, lng: 120.0)
        XCTAssertTrue(LocationCadence.shouldEnqueue(sample: sample, previous: previous),
                      "位置几乎没动但过了 5 分钟 → 心跳点")
    }

    func testJustBeforeHeartbeatWindowStillSkippedWhenStationary() {
        let previous = point(0, lat: 30.0, lng: 120.0)
        let sample = point(LocationCadence.heartbeatMillis - 1, lat: 30.0, lng: 120.0)
        XCTAssertFalse(LocationCadence.shouldEnqueue(sample: sample, previous: previous),
                       "不足 5 分钟且没动 → 跳过")
    }

    // MARK: 移动：位移 ≥ 25 米立即报

    func testMovingTwentyFiveMetersEnqueues() {
        let previous = point(0, lat: 30.0, lng: 120.0)
        // 纬度 0.0005° ≈ 55.6 米（GeoMath haversine 自证）
        let sample = point(60_000, lat: 30.0005, lng: 120.0)
        XCTAssertGreaterThanOrEqual(
            GeoMath.distanceMeters(aLat: 30.0, aLng: 120.0, bLat: 30.0005, bLng: 120.0),
            LocationCadence.movingDistanceMeters)
        XCTAssertTrue(LocationCadence.shouldEnqueue(sample: sample, previous: previous))
    }

    func testSmallJitterBelowThresholdSkipped() {
        let previous = point(0, lat: 30.0, lng: 120.0)
        // ≈ 11 米漂移（GPS 抖动典型值）
        let sample = point(20_000, lat: 30.0001, lng: 120.0)
        XCTAssertLessThan(
            GeoMath.distanceMeters(aLat: 30.0, aLng: 120.0, bLat: 30.0001, bLng: 120.0),
            LocationCadence.movingDistanceMeters)
        XCTAssertFalse(LocationCadence.shouldEnqueue(sample: sample, previous: previous))
    }

    // MARK: 围栏即时样本（R-rt-13：只过 isValidSample，不受节奏门槛约束）

    func testImmediateSampleBypassesRhythmGate() {
        let previous = point(0, lat: 30.0, lng: 120.0)
        // 原地抖动：距上个入队点 20 秒、位移 ≈ 11 米——常规裁决两条都不满足
        let sample = point(20_000, lat: 30.0001, lng: 120.0)
        XCTAssertFalse(LocationCadence.shouldEnqueue(sample: sample, previous: previous))
        XCTAssertTrue(LocationCadence.shouldEnqueue(sample: sample, previous: previous, isImmediate: true),
                      "围栏进出的即时样本不受 25 米 / 5 分钟门槛约束（spec §5.6：进出边界时立即取一次位置上报）")
    }

    func testImmediateSampleStillRecordedAsPrevious() {
        // 即时样本入队后同样成为 previous：紧随其后的常规点（同位置、30 秒后）仍被节奏裁决
        // 丢弃，不因门槛放行而重复上报。
        let immediate = point(0, lat: 30.0001, lng: 120.0)
        let followUp = point(30_000, lat: 30.0001, lng: 120.0)
        XCTAssertTrue(LocationCadence.shouldEnqueue(sample: immediate, previous: point(0), isImmediate: true))
        XCTAssertFalse(LocationCadence.shouldEnqueue(sample: followUp, previous: immediate),
                       "即时样本入队后即成为 previous，紧随的常规点走完整裁决")
    }

    // MARK: 移动最短间隔（12.28 表 row 61：轨迹「还是比较密」）

    func testMovingSamplesInsideMinIntervalAreSkipped() {
        // 乘车 5 秒走 80 m（远超 25 m 位移门槛）但不足 15 秒间隔 → 不入队
        let previous = point(0, lat: 30.0, lng: 120.0, acc: 10)
        let sample = point(5_000, lat: 30.00072, lng: 120.0, acc: 10)
        XCTAssertGreaterThan(
            GeoMath.distanceMeters(aLat: 30.0, aLng: 120.0, bLat: 30.00072, bLng: 120.0),
            LocationCadence.movingThresholdMeters(previousAcc: 10, sampleAcc: 10))
        XCTAssertFalse(LocationCadence.shouldEnqueue(sample: sample, previous: previous),
                       "移动中也按 15 秒最短间隔节流，避免乘车每秒一个点")
    }

    func testMovingSampleAfterMinIntervalEnqueues() {
        let previous = point(0, lat: 30.0, lng: 120.0, acc: 10)
        let sample = point(LocationCadence.movingMinIntervalMillis, lat: 30.002, lng: 120.0, acc: 10)
        XCTAssertTrue(LocationCadence.shouldEnqueue(sample: sample, previous: previous))
    }

    func testImmediateSampleIgnoresMinInterval() {
        // 围栏进出即时样本不受移动间隔约束（与 25 米 / 5 分钟门槛同口径）
        let previous = point(0, lat: 30.0, lng: 120.0, acc: 10)
        let sample = point(5_000, lat: 30.00072, lng: 120.0, acc: 10)
        XCTAssertTrue(LocationCadence.shouldEnqueue(sample: sample, previous: previous, isImmediate: true))
    }

    func testConstantsMatchSpec() {
        XCTAssertEqual(LocationCadence.heartbeatMillis, 5 * 60_000, "spec §5.6：静止时每 5 分钟一次心跳点")
        XCTAssertEqual(LocationCadence.movingDistanceMeters, 25, "spec §5.6：距离过滤 25 米")
    }

    // MARK: 位移门槛叠加精度（2026-12-26 生产回归：轨迹「太密」成毛线球）

    func testThresholdTakesMaxOfDistanceAndAccuracySum() {
        XCTAssertEqual(LocationCadence.movingThresholdMeters(previousAcc: 5, sampleAcc: 5), 25,
                       "精度好时仍按 25 米门槛")
        XCTAssertEqual(LocationCadence.movingThresholdMeters(previousAcc: 30, sampleAcc: 30), 60,
                       "精度差时门槛抬到两点精度之和")
    }

    func testGpsJitterWithinAccuracyIsSkipped() {
        // 生产实测典型抖动：精度 30 m、10 秒「位移」28 m——落在误差量级内，不是真实移动
        let previous = point(0, lat: 30.0, lng: 120.0, acc: 30)
        let sample = point(10_000, lat: 30.00025, lng: 120.0, acc: 30)   // ≈ 27.8 m
        XCTAssertFalse(LocationCadence.shouldEnqueue(sample: sample, previous: previous),
                       "位移 < 两点精度之和（60 m）→ 抖动，不入队")
    }

    func testRealMovementBeyondAccuracySumIsKept() {
        // 真实移动：精度 30 m、位移 80 m > 精度之和 60 m → 入队
        let previous = point(0, lat: 30.0, lng: 120.0, acc: 30)
        let sample = point(30_000, lat: 30.00072, lng: 120.0, acc: 30)   // ≈ 80 m
        XCTAssertTrue(LocationCadence.shouldEnqueue(sample: sample, previous: previous),
                      "位移超出误差量级 → 真实移动，入队")
    }

    func testGoodAccuracyStillUsesTwentyFiveMeterGate() {
        // 精度 8 m：门槛 = max(25, 16) = 25，位移 27 m 仍入队（不误杀真实慢走）
        let previous = point(0, lat: 30.0, lng: 120.0, acc: 8)
        let sample = point(60_000, lat: 30.00024, lng: 120.0, acc: 8)   // ≈ 26.7 m
        XCTAssertTrue(LocationCadence.shouldEnqueue(sample: sample, previous: previous))
    }

    // MARK: GPS 飞点过滤

    func testImplausibleJumpIsRejected() {
        // 5 秒跨 2 km = 400 m/s（1440 km/h）：GPS 瞬断重连的飞点
        let previous = point(0, lat: 30.0, lng: 120.0)
        let sample = point(5_000, lat: 30.018, lng: 120.0)
        XCTAssertGreaterThan(
            GeoMath.distanceMeters(aLat: 30.0, aLng: 120.0, bLat: 30.018, bLng: 120.0) / 5,
            LocationCadence.maxPlausibleSpeedMps)
        XCTAssertFalse(LocationCadence.shouldEnqueue(sample: sample, previous: previous),
                       "折算速度超上限 → 飞点，不入队")
    }

    func testPlausibleSpeedIsKept() {
        // 60 秒跨 1.5 km = 25 m/s（90 km/h）：乘车正常速度
        let previous = point(0, lat: 30.0, lng: 120.0)
        let sample = point(60_000, lat: 30.0135, lng: 120.0)
        XCTAssertTrue(LocationCadence.shouldEnqueue(sample: sample, previous: previous),
                      "合理速度不触发飞点过滤")
    }

    func testSameMillisecondPointIsNotTreatedAsJump() {
        // dt = 0 不做除法：交给距离门槛处理，不崩不误判
        let previous = point(1_000, lat: 30.0, lng: 120.0)
        let sample = point(1_000, lat: 30.0, lng: 120.0)
        XCTAssertFalse(LocationCadence.isImplausibleJump(sample: sample, previous: previous))
    }
}
