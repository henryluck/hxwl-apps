import XCTest
@testable import GuardianCore

/// TrackSegmenter：30 分钟分段（服务端 location.py::split_segments 同口径）。
final class TrackSegmenterTests: XCTestCase {

    private func point(_ ts: Millis, lat: Double = 30.0, lng: Double = 120.0) -> TrackPoint {
        TrackPoint(ts: ts, lat: lat, lng: lng, acc: 10)
    }

    func testEmptyInput() {
        XCTAssertEqual(TrackSegmenter.split([]), [])
    }

    func testSinglePoint() {
        let points = [point(1_000)]
        XCTAssertEqual(TrackSegmenter.split(points), [points])
    }

    func testExactlyThirtyMinutesStaysInSameSegment() {
        // 服务端口径：pt.ts - 前段末点.ts <= SEGMENT_GAP_MS 续段（恰好 30 分钟续段）
        let points = [point(0), point(30 * 60_000)]
        XCTAssertEqual(TrackSegmenter.split(points), [points])
    }

    func testGapOfOneMillisecondOverThirtyMinutesSplits() {
        let a = point(0)
        let b = point(30 * 60_000 + 1)
        XCTAssertEqual(TrackSegmenter.split([a, b]), [[a], [b]])
    }

    func testContinuousAndGappedMix() {
        let base: Millis = 1_700_000_000_000
        let p1 = point(base)
        let p2 = point(base + 60_000)
        let p3 = point(base + 120_000)
        let p4 = point(base + 120_000 + 30 * 60_000 + 1)   // 与 p3 断开
        let p5 = point(p4.ts + 45_000)
        let p6 = point(p5.ts + 61 * 60_000)                // 与 p5 断开
        let result = TrackSegmenter.split([p1, p2, p3, p4, p5, p6])
        XCTAssertEqual(result, [[p1, p2, p3], [p4, p5], [p6]])
    }

    func testOutOfOrderInputIsSortedFirst() {
        let base: Millis = 1_700_000_000_000
        let p1 = point(base)
        let p2 = point(base + 10_000)
        let p3 = point(base + 45 * 60_000)
        let shuffled = [p3, p1, p2]
        XCTAssertEqual(TrackSegmenter.split(shuffled), [[p1, p2], [p3]])
    }

    func testSameTimestampPointsStayTogether() {
        let points = [point(5_000, lat: 30.1), point(5_000, lat: 30.2)]
        XCTAssertEqual(TrackSegmenter.split(points), [points])
    }

    func testGapIsMeasuredAgainstLastPointOfSegmentNotFirst() {
        // 长时间缓慢漂移：每点间隔都在阈值内 → 全在一段（比较对象是段末点）
        let base: Millis = 1_700_000_000_000
        let points = (0..<5).map { point(base + Int64($0) * 29 * 60_000) }
        XCTAssertEqual(TrackSegmenter.split(points), [points])
    }

    func testThresholdMatchesServer() {
        XCTAssertEqual(TrackSegmenter.segmentGapMillis, 30 * 60_000)
    }
}
