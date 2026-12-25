import XCTest
@testable import GuardianCore

/// MotionEvidence：定位点的运动证据裁决（V4.12.3）——CMMotionActivity 优先、其次速度、拿不到为 nil。
final class MotionEvidenceTests: XCTestCase {

    private let t: Millis = 1_798_106_400_000

    // MARK: 活动识别优先

    func testRecentMediumConfidenceActivityWins() {
        let samples = [MotionEvidence.ActivitySample(moving: true, confidence: .medium, at: t - 5_000)]
        XCTAssertEqual(MotionEvidence.resolve(speed: 0, timestamp: t, recentActivities: samples), .moving)
    }

    func testStationaryActivityBeatsNonzeroSpeed() {
        // 等红灯：speed 0.3 但系统判定 stationary → quiet（加速度计优先）
        let samples = [MotionEvidence.ActivitySample(moving: false, confidence: .high, at: t - 3_000)]
        XCTAssertEqual(MotionEvidence.resolve(speed: 0.3, timestamp: t, recentActivities: samples), .quiet)
    }

    func testLowConfidenceActivityIsIgnored() {
        let samples = [MotionEvidence.ActivitySample(moving: true, confidence: .low, at: t - 2_000)]
        XCTAssertEqual(MotionEvidence.resolve(speed: 0.1, timestamp: t, recentActivities: samples), .quiet)
    }

    func testStaleActivityIsIgnored() {
        // 31 秒前的采样超出 30 秒有效期 → 退回速度裁决
        let samples = [MotionEvidence.ActivitySample(moving: true, confidence: .high, at: t - 31_000)]
        XCTAssertEqual(MotionEvidence.resolve(speed: 0.1, timestamp: t, recentActivities: samples), .quiet)
    }

    func testNearestSampleWinsWhenTwoValid() {
        let samples: [MotionEvidence.ActivitySample] = [
            .init(moving: false, confidence: .medium, at: t - 20_000),
            .init(moving: true, confidence: .medium, at: t - 2_000)]
        XCTAssertEqual(MotionEvidence.resolve(speed: 0, timestamp: t, recentActivities: samples), .moving)
    }

    // MARK: 速度裁决

    func testWalkingSpeedIsMoving() {
        XCTAssertEqual(MotionEvidence.resolve(speed: 1.2, timestamp: t, recentActivities: []), .moving)
    }

    func testStillSpeedIsQuiet() {
        XCTAssertEqual(MotionEvidence.resolve(speed: 0.0, timestamp: t, recentActivities: []), .quiet)
    }

    func testAmbiguousSpeedIsNil() {
        // 0.4–1.0 m/s 之间拿不准：不猜
        XCTAssertNil(MotionEvidence.resolve(speed: 0.7, timestamp: t, recentActivities: []))
    }

    func testInvalidSpeedIsNil() {
        XCTAssertNil(MotionEvidence.resolve(speed: -1, timestamp: t, recentActivities: []))
    }

    // MARK: 模型编解码

    func testTrackPointDecodesWithoutMotionForLegacyQueueFile() {
        let json = #"{"ts":1700000000000,"lat":30,"lng":120,"acc":10}"#.data(using: .utf8)!
        let p = try! JSONDecoder().decode(TrackPoint.self, from: json)
        XCTAssertNil(p.motion)
        XCTAssertEqual(p.ts, 1_700_000_000_000)
    }

    func testTrackPointEncodesMotion() {
        let p = TrackPoint(ts: 1, lat: 30, lng: 120, acc: 10, motion: .moving)
        let s = String(data: try! JSONEncoder().encode(p), encoding: .utf8)!
        XCTAssertTrue(s.contains("\"motion\":\"moving\""))
    }

    func testTrackPointEncodingOmitsNilMotion() {
        // JSONEncoder 默认对 Optional nil 不输出键（合成 encode 时）；验证兼容旧队列文件格式
        let p = TrackPoint(ts: 1, lat: 30, lng: 120, acc: 10)
        let s = String(data: try! JSONEncoder().encode(p), encoding: .utf8)!
        XCTAssertFalse(s.contains("motion"))
    }

    func testReportPointOmitsNilMotion() {
        let r = ReportPoint(lat: 30, lng: 120, acc: 10, ts: 1)
        let s = String(data: try! JSONEncoder().encode(r), encoding: .utf8)!
        XCTAssertFalse(s.contains("motion"))
    }
}
