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

    func testConstantsMatchSpec() {
        XCTAssertEqual(LocationCadence.heartbeatMillis, 5 * 60_000, "spec §5.6：静止时每 5 分钟一次心跳点")
        XCTAssertEqual(LocationCadence.movingDistanceMeters, 25, "spec §5.6：距离过滤 25 米")
    }
}
