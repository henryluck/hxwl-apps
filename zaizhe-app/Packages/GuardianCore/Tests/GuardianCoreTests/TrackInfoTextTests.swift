import XCTest
@testable import GuardianCore

/// Task 38 → V4.12.5 T 组：位置与今日轨迹页文案。
/// V4.12.5 起行程行为两列（左：地名 + 时间段；右：停留/移动 + 时长），
/// 记录点计数 / 坐标 / 明细弹层 / 右箭头全部取消（T01 / T04 / T16 / T17）。
final class TrackInfoTextTests: XCTestCase {

    private func bjt(_ year: Int, _ month: Int, _ day: Int,
                     _ hour: Int = 0, _ minute: Int = 0) -> Millis {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let components = DateComponents(year: year, month: month, day: day,
                                        hour: hour, minute: minute)
        return Int64(calendar.date(from: components)!.timeIntervalSince1970 * 1000)
    }

    private func bjt(_ h: Int, _ m: Int) -> Millis { bjt(2026, 12, 24, h, m) }

    // MARK: 页面标题（原型 sub-title：`{name}的位置与今日轨迹`）

    func testNavTitle() {
        XCTAssertEqual(TrackInfoText.navTitle(memberName: "妈妈"), "妈妈的位置与今日轨迹")
    }

    // MARK: 地图下说明条（原型 ranges；V4.12.5 不出点数）

    func testRangeBar() {
        XCTAssertEqual(TrackInfoText.rangeBar(pointCount: 3), "仅保留当天轨迹，每天 0 点清空")
        XCTAssertEqual(TrackInfoText.rangeBar(pointCount: 0), "今日暂无轨迹 · 每天 0 点清空")
    }

    // MARK: 行程行两列（原型 02：「清溪公园 / 09:12–09:41 | 停留 29 分钟」）

    func testStayRowUsesPlaceNameAndDuration() {
        // T01：家 → 一行「家」，停留 1 小时 25 分钟
        XCTAssertEqual(TrackInfoText.sectionTitle(kind: .stay, placeName: "家"), "家")
        XCTAssertEqual(TrackInfoText.sectionTime(start: bjt(12, 46), end: bjt(14, 11)), "12:46–14:11")
        XCTAssertEqual(TrackInfoText.sectionTrailing(kind: .stay, durationMs: 85 * 60_000), "停留 1 小时 25 分钟")
        XCTAssertEqual(TrackInfoText.sectionRow(kind: .stay, start: bjt(12, 46), end: bjt(14, 11),
                                               durationMs: 85 * 60_000, placeName: "家"),
                       "12:46–14:11 · 家 · 停留 1 小时 25 分钟")
    }

    func testStayWithoutPlaceNameSaysPendingNotHome() {
        // T16：地点缺失 → 「地点待确认」，不默认写「家」、不出裸坐标
        XCTAssertEqual(TrackInfoText.sectionTitle(kind: .stay, placeName: nil), "地点待确认")
        XCTAssertEqual(TrackInfoText.sectionTitle(kind: .stay, placeName: ""), "地点待确认")
        let row = TrackInfoText.sectionRow(kind: .stay, start: bjt(9, 0), end: bjt(9, 20),
                                           durationMs: 20 * 60_000, placeName: nil)
        XCTAssertEqual(row, "09:00–09:20 · 地点待确认 · 停留 20 分钟")
        XCTAssertFalse(row.contains(","), "不得出现坐标")
    }

    func testMoveRow() {
        // 原型 02 第 4 屏：「家 → 清溪公园 … 移动 15 分钟」；缺起终地名 → 「移动」
        XCTAssertEqual(TrackInfoText.sectionTitle(kind: .move, placeName: nil,
                                                  fromPlaceName: "家", toPlaceName: "清溪公园"),
                       "家 → 清溪公园")
        XCTAssertEqual(TrackInfoText.sectionTitle(kind: .move, placeName: nil), "移动")
        XCTAssertEqual(TrackInfoText.sectionTrailing(kind: .move, durationMs: 15 * 60_000), "移动 15 分钟")
        XCTAssertEqual(TrackInfoText.sectionRow(kind: .move, start: bjt(8, 57), end: bjt(9, 12),
                                               durationMs: 15 * 60_000, placeName: nil),
                       "08:57–09:12 · 移动 · 移动 15 分钟")
    }

    func testObservationRowHasNoDuration() {
        // T04：未满 10 分钟只显示地点和时间，不四舍五入成停留
        XCTAssertEqual(TrackInfoText.sectionTitle(kind: .observation, placeName: "小区内活动"), "小区内活动")
        XCTAssertEqual(TrackInfoText.sectionTrailing(kind: .observation, durationMs: 9 * 60_000 + 59_000), "")
        XCTAssertEqual(TrackInfoText.sectionRow(kind: .observation, start: bjt(8, 0), end: bjt(8, 10),
                                               durationMs: nil, placeName: nil),
                       "08:00–08:10 · 位置记录")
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

    func testItineraryTitle() {
        XCTAssertEqual(TrackInfoText.itineraryTitle, "今日行程")
    }
}

// MARK: - V4.12.6 今日行程 · 地点汇总文案

final class TrackVisitTextTests: XCTestCase {

    private func visit(_ kind: TrackVisitKind, _ durationMs: Millis, name: String = "清溪公园") -> TrackVisit {
        TrackVisit(id: "x", kind: kind, name: name, start: 1_700_000_000_000, end: 1_700_000_000_000 + durationMs,
                   durationMs: durationMs, firstId: "a", lastId: "b", lat: 31.23, lng: 121.47)
    }

    func testVisitTitleUsesServerNameAndFallsBackWhenEmpty() {
        XCTAssertEqual(TrackInfoText.visitTitle(visit(.stay, 600_000)), "清溪公园")
        XCTAssertEqual(TrackInfoText.visitTitle(visit(.stay, 600_000, name: "")), "地点待确认")
        XCTAssertEqual(TrackInfoText.visitTitle(visit(.activity, 600_000, name: "散步")), "散步")
    }

    func testVisitTrailingUsesVerbByKindAndFloorsMinutes() {
        XCTAssertEqual(TrackInfoText.visitTrailing(kind: .stay, durationMs: 26 * 60_000), "停留 26 分钟")
        XCTAssertEqual(TrackInfoText.visitTrailing(kind: .activity, durationMs: 60 * 60_000), "活动 1 小时")
        XCTAssertEqual(TrackInfoText.visitTrailing(kind: .activity, durationMs: 85 * 60_000), "活动 1 小时 25 分钟")
        XCTAssertEqual(TrackInfoText.visitTrailing(kind: .stay, durationMs: 10 * 60_000 + 59_999), "停留 10 分钟",
                       "完整分钟向下取整")
    }

    func testVisitRowCombinesTimeTitleAndTrailing() {
        let row = TrackInfoText.visitRow(visit(.stay, 26 * 60_000))
        XCTAssertTrue(row.contains("清溪公园") && row.contains("停留 26 分钟"), row)
        XCTAssertTrue(row.contains("–"), "起止时间用 en dash：\(row)")
    }
}
