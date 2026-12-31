import XCTest
@testable import GuardianCore

/// V4.12.5 T 组 T17：行程行 ↔ 地图联动纯逻辑（按段标识选中 / 找回 / 高亮下标 / 聚焦点）。
final class TrackSelectionTests: XCTestCase {

    private func sec(_ kind: TrackSectionKind, _ start: Millis, _ end: Millis,
                     anchor: (Millis, Double, Double)? = nil) -> TrackSection {
        TrackSection(kind: kind, start: start, end: end,
                     durationMs: kind == .observation ? nil : (end - start),
                     anchorTs: anchor?.0, anchorLat: anchor?.1, anchorLng: anchor?.2, pointCount: 2)
    }

    private func stroke(_ from: Millis, _ to: Millis) -> TrackStroke {
        TrackStroke(from: from, to: to, level: .first, width: 3,
                    fromLat: 31, fromLng: 121, toLat: 31.0001, toLng: 121.0001)
    }

    private func point(_ ts: Millis, _ lat: Double) -> TrackPoint {
        TrackPoint(ts: ts, lat: lat, lng: 121, acc: 10)
    }

    func testKeyIsStableAcrossEqualSectionsAndDistinctAcrossKinds() {
        let a = sec(.stay, 100, 200, anchor: (100, 31, 121))
        let b = sec(.stay, 100, 200, anchor: (100, 31.5, 121.5))
        XCTAssertEqual(TrackSelection.key(a), TrackSelection.key(b), "同段标识只看 kind+start+end，不随 anchor 漂移")
        XCTAssertNotEqual(TrackSelection.key(a), TrackSelection.key(sec(.move, 100, 200)))
    }

    func testResolveFindsSameSectionAfterRecompute() {
        let original = sec(.move, 300, 400)
        let key = TrackSelection.key(original)
        let recomputed = [sec(.stay, 0, 300, anchor: (0, 31, 121)), sec(.move, 300, 400)]
        XCTAssertEqual(TrackSelection.resolve(key: key, in: recomputed), recomputed[1])
        XCTAssertNil(TrackSelection.resolve(key: key, in: [sec(.stay, 0, 500)]), "段消失 → 取消选中")
        XCTAssertNil(TrackSelection.resolve(key: nil, in: recomputed))
    }

    func testHighlightOnlyForMoveAndOnlyStrokesInsideRange() {
        let move = sec(.move, 1000, 2000)
        let strokes = [stroke(900, 1100), stroke(1200, 1400), stroke(1500, 1900), stroke(1900, 2100)]
        XCTAssertEqual(TrackSelection.highlightedStrokeIndexes(for: move, strokes: strokes), [1, 2],
                       "两端都落在段内的边才高亮（跨界边不属于该段）")
        XCTAssertTrue(TrackSelection.highlightedStrokeIndexes(for: sec(.stay, 1000, 2000), strokes: strokes).isEmpty,
                      "停留不高亮路段")
        XCTAssertTrue(TrackSelection.highlightedStrokeIndexes(for: nil, strokes: strokes).isEmpty)
    }

    func testFocusPointPrefersAnchorThenFirstPointInSegment() {
        let pts = [point(100, 31.0), point(150, 31.1), point(200, 31.2)]
        let anchored = sec(.stay, 100, 200, anchor: (150, 31.1, 121))
        XCTAssertEqual(TrackSelection.focusPoint(for: anchored, points: pts)?.ts, 150)
        // anchor 时间不在点集里（重算后）→ 仍按 anchor 坐标聚焦
        let drifted = sec(.stay, 100, 200, anchor: (160, 31.15, 121))
        let p = TrackSelection.focusPoint(for: drifted, points: pts)
        XCTAssertEqual(p?.lat, 31.15)
        // move 无 anchor → 段内首点
        XCTAssertEqual(TrackSelection.focusPoint(for: sec(.move, 100, 200), points: pts)?.ts, 100)
    }

    func testFitPointsAreWithinSegment() {
        let pts = [point(50, 31), point(100, 31), point(200, 31), point(300, 31)]
        let inside = TrackSelection.fitPoints(for: sec(.move, 100, 200), points: pts)
        XCTAssertEqual(inside.map(\.ts), [100, 200])
        XCTAssertTrue(TrackSelection.fitPoints(for: sec(.move, 400, 500), points: pts).isEmpty)
    }
}

// MARK: - V4.12.6 今日行程 · 地点汇总（visits / itineraryEdges 联动）

final class TrackVisitSelectionTests: XCTestCase {

    private func visit(_ kind: TrackVisitKind, _ id: String, _ start: Millis, _ end: Millis,
                       name: String = "家") -> TrackVisit {
        TrackVisit(id: id, kind: kind, name: name, start: start, end: end, durationMs: end - start,
                   firstId: "p0", lastId: "p1", lat: 31.23, lng: 121.47)
    }

    private func edge(_ from: Millis, _ to: Millis, level: TrackStrokeLevel = .first) -> TrackItineraryEdge {
        TrackItineraryEdge(from: "a", to: "b", level: level, fromTs: from, toTs: to,
                           fromLat: 31.23, fromLng: 121.47, toLat: 31.2301, toLng: 121.4701)
    }

    func testKeyIsServerID() {
        XCTAssertEqual(TrackSelection.key(visit(.stay, "stay/p0", 100, 200)), "stay/p0")
    }

    func testResolveFindsVisitAfterRecomputeAndDropsVanished() {
        let v = visit(.activity, "activity/p1", 300, 900)
        let key = TrackSelection.key(v)
        let recomputed = [visit(.stay, "stay/p0", 0, 300), visit(.activity, "activity/p1", 300, 900, name: "散步")]
        XCTAssertEqual(TrackSelection.resolve(visitKey: key, in: recomputed)?.id, "activity/p1",
                       "重算后行名可能补全，但 id 不变 → 选中态保持")
        XCTAssertNil(TrackSelection.resolve(visitKey: key, in: [visit(.stay, "stay/p0", 0, 500)]), "行消失 → 取消选中")
        XCTAssertNil(TrackSelection.resolve(visitKey: nil, in: recomputed))
    }

    func testHighlightOnlyForActivityAndOnlyEdgesInsideRange() {
        let act = visit(.activity, "activity/p1", 1000, 2000)
        let edges = [edge(900, 1100), edge(1200, 1400), edge(1500, 1900), edge(1900, 2100)]
        XCTAssertEqual(TrackSelection.highlightedEdgeIndexes(for: act, edges: edges), [1, 2],
                       "两端都落在活动时段内的边才高亮")
        XCTAssertTrue(TrackSelection.highlightedEdgeIndexes(for: visit(.stay, "stay/p0", 1000, 2000), edges: edges).isEmpty,
                      "停留不高亮路段")
        XCTAssertTrue(TrackSelection.highlightedEdgeIndexes(for: nil, edges: edges).isEmpty)
    }

    func testFitPointsCollectEdgeEndpointsInsideActivity() {
        let act = visit(.activity, "activity/p1", 1000, 2000)
        let pts = TrackSelection.fitPoints(for: act, edges: [edge(900, 1100), edge(1200, 1400), edge(1500, 1900)])
        XCTAssertEqual(pts.count, 4, "两条在时段内的边 → 4 个端点（跨界边不算）")
        XCTAssertTrue(TrackSelection.fitPoints(for: visit(.stay, "stay/p0", 1000, 2000), edges: [edge(1000, 1500)]).isEmpty,
                      "停留不走包络")
    }
}
