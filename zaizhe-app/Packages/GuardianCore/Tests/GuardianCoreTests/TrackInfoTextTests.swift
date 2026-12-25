import XCTest
@testable import GuardianCore

/// Task 38：位置与今日轨迹页文案（原型 child.html drawTrack / ranges / point label 逐字）。
final class TrackInfoTextTests: XCTestCase {

    private func bjt(_ year: Int, _ month: Int, _ day: Int,
                     _ hour: Int = 0, _ minute: Int = 0) -> Millis {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let components = DateComponents(year: year, month: month, day: day,
                                        hour: hour, minute: minute)
        return Int64(calendar.date(from: components)!.timeIntervalSince1970 * 1000)
    }

    private let now: Millis = 1_796_797_500_000   // bjt(2026,12,9,14,25)

    // MARK: 页面标题（原型 sub-title：`{name}的位置与今日轨迹`）

    func testNavTitle() {
        XCTAssertEqual(TrackInfoText.navTitle(memberName: "妈妈"), "妈妈的位置与今日轨迹")
    }

    // MARK: 地图下说明条（原型 ranges）

    func testRangeBar() {
        XCTAssertEqual(TrackInfoText.rangeBar(pointCount: 3), "仅保留当天轨迹，每天 0 点清空")
        XCTAssertEqual(TrackInfoText.rangeBar(pointCount: 0), "今日暂无轨迹 · 每天 0 点清空")
    }

    // MARK: 记录点汇总行（原型 track-info keyline）

    func testSummaryEmpty() {
        XCTAssertEqual(TrackInfoText.summary(pointCount: 0, hasMultipleSegments: false,
                                             allSamePlace: true, now: now),
                       "今日 · 0 个记录点 · 暂无轨迹")
    }

    func testSummarySinglePoint() {
        XCTAssertEqual(TrackInfoText.summary(pointCount: 1, hasMultipleSegments: false,
                                             allSamePlace: true, now: now),
                       "今日 · 1 个记录点 · 仅有一个位置点")
    }

    func testSummarySegmented() {
        // V4.12.3：「分段显示 / 记录位于同一地点」后缀由「今日行程」列表取代，汇总行只报点数
        XCTAssertEqual(TrackInfoText.summary(pointCount: 10, hasMultipleSegments: true,
                                             allSamePlace: false, now: now),
                       "今日 · 10 个记录点")
    }

    func testSummarySamePlace() {
        XCTAssertEqual(TrackInfoText.summary(pointCount: 7, hasMultipleSegments: false,
                                             allSamePlace: true, now: now),
                       "今日 · 7 个记录点")
    }

    func testSummaryMovingSingleSegmentHasNoSuffix() {
        XCTAssertEqual(TrackInfoText.summary(pointCount: 4, hasMultipleSegments: false,
                                             allSamePlace: false, now: now),
                       "今日 · 4 个记录点")
    }

    // MARK: 记录点行（原型 label：MM-DD HH:mm · {家名|位置记录}）

    func testPointRowInsideHomeUsesHomeName() {
        let ts = bjt(2026, 12, 9, 13, 5)
        XCTAssertEqual(
            TrackInfoText.pointRowLabel(ts: ts, distanceToHomeMeters: 80, homeRadiusMeters: 200,
                                        homeName: "家", now: now),
            "12-09 13:05 · 家")
        // 家名为空串（「家」待设置、无名字）→ 即便在半径内也一律「位置记录」（审查 M-6 补测）
        XCTAssertEqual(
            TrackInfoText.pointRowLabel(ts: ts, distanceToHomeMeters: 80, homeRadiusMeters: 200,
                                        homeName: "", now: now),
            "12-09 13:05 · 位置记录")
    }

    func testPointRowOutsideHomeUsesGenericLabel() {
        let ts = bjt(2026, 12, 9, 8, 12)
        XCTAssertEqual(
            TrackInfoText.pointRowLabel(ts: ts, distanceToHomeMeters: 500, homeRadiusMeters: 200,
                                        homeName: "家", now: now),
            "12-09 08:12 · 位置记录")
        XCTAssertEqual(
            TrackInfoText.pointRowLabel(ts: ts, distanceToHomeMeters: nil, homeRadiusMeters: 200,
                                        homeName: "家", now: now),
            "12-09 08:12 · 位置记录", "「家」未设置坐标 → 一律「位置记录」")
        // 「day.count < 10」防御分支补测（审查 M-6）：TimeText.dayKey 对可达 ts 只产出
        // ≥ 10 位的键（正常 10 位；极端 ts 被 Foundation 钳成 13 位，如 Int64.max），
        // < 10 兜底经公开 API 不可达、保留作防御——此处锁定非规范键仍按 suffix(5)
        // 取「MM-dd HH:mm」尾、家判定照常走空兜底。
        let extreme = Int64.max
        XCTAssertGreaterThanOrEqual(TimeText.dayKey(extreme).count, 10)
        XCTAssertEqual(
            TrackInfoText.pointRowLabel(ts: extreme, distanceToHomeMeters: nil,
                                        homeRadiusMeters: 0, homeName: nil, now: now),
            "\(String(TimeText.dayKey(extreme).suffix(5))) \(TimeText.clock(extreme)) · 位置记录")
    }

    // MARK: 记录点弹层标题（原型 sheet 标题 `今日的记录点`）

    func testRecordsSheetTitle() {
        XCTAssertEqual(TrackInfoText.recordsSheetTitle, "今日的记录点")
    }

    // MARK: 今日行程（V4.12.3 TR07）

    private func bjt(_ h: Int, _ m: Int, _ s: Int = 0) -> Millis {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return Int64(calendar.date(from: DateComponents(year: 2026, month: 12, day: 24,
                                                        hour: h, minute: m, second: s))!
            .timeIntervalSince1970 * 1000)
    }

    func testStayRowUsesPlaceNameAndDuration() {
        // 12:46–14:11 = 85 分钟 → 「1 小时 25 分钟」（TR07 产品示例逐字）
        let row = TrackInfoText.sectionRow(kind: .stay, start: bjt(12, 46), end: bjt(14, 11),
                                           durationMs: 85 * 60_000, placeName: "家")
        XCTAssertEqual(row, "12:46–14:11 · 家 · 停留 1 小时 25 分钟")
    }

    func testStayRowWithoutPlaceNameSaysUnnamedNotHome() {
        // TR07：地点缺失用「未命名地点」，不默认写「家」
        let row = TrackInfoText.sectionRow(kind: .stay, start: bjt(9, 0), end: bjt(9, 20),
                                           durationMs: 20 * 60_000, placeName: nil)
        XCTAssertEqual(row, "09:00–09:20 · 未命名地点 · 停留 20 分钟")
        let empty = TrackInfoText.sectionRow(kind: .stay, start: bjt(9, 0), end: bjt(9, 20),
                                             durationMs: 20 * 60_000, placeName: "")
        XCTAssertTrue(empty.contains("未命名地点"))
    }

    func testMoveRow() {
        let row = TrackInfoText.sectionRow(kind: .move, start: bjt(12, 46), end: bjt(13, 46),
                                           durationMs: 3_600_000, placeName: nil)
        XCTAssertEqual(row, "12:46–13:46 · 移动 · 1 小时")
    }

    func testObservationRowHasNoDuration() {
        // TR07：未满 15 分钟不写成已停留，不显示时长
        let row = TrackInfoText.sectionRow(kind: .observation, start: bjt(8, 0), end: bjt(8, 10),
                                           durationMs: nil, placeName: nil)
        XCTAssertEqual(row, "08:00–08:10 · 位置记录")
    }

    func testDurationTextRoundsDownAndSubMinute() {
        XCTAssertEqual(TrackInfoText.durationText(59_999), "不足 1 分钟")
        XCTAssertEqual(TrackInfoText.durationText(60_000), "1 分钟")
        XCTAssertEqual(TrackInfoText.durationText(14 * 60_000 + 59_999), "14 分钟")
        XCTAssertEqual(TrackInfoText.durationText(60 * 60_000), "1 小时")
        XCTAssertEqual(TrackInfoText.durationText(85 * 60_000), "1 小时 25 分钟")
        XCTAssertEqual(TrackInfoText.durationText(nil), "")
        XCTAssertEqual(TrackInfoText.durationText(0), "")
    }

    func testPointTimeShowsSeconds() {
        XCTAssertEqual(TrackInfoText.pointTime(bjt(12, 46, 5)), "12:46:05")
    }

    func testItineraryTitles() {
        XCTAssertEqual(TrackInfoText.itineraryTitle, "今日行程")
        XCTAssertEqual(TrackInfoText.sectionSheetTitle, "行程明细")
    }
}
