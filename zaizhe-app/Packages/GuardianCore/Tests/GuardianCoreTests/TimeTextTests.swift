import XCTest
@testable import GuardianCore

/// 北京时间构造：bjt(2026, 12, 9, 14, 25) = 2026-12-09 14:25:00（UTC+8）
private func bjt(_ year: Int, _ month: Int, _ day: Int,
                 _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0) -> Millis {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
    let components = DateComponents(year: year, month: month, day: day,
                                    hour: hour, minute: minute, second: second)
    let date = calendar.date(from: components)!
    return Int64(date.timeIntervalSince1970 * 1000)
}

/// TimeText：北京时间展示（原型 child.html 的 dayKey / clockText / 日期标签口径）。
final class TimeTextTests: XCTestCase {

    /// 原型快照：2026-12-09 14:25（北京时间）
    private let now = bjt(2026, 12, 9, 14, 25)

    // MARK: 基础口径

    func testDayKeyUsesBeijingTime() {
        XCTAssertEqual(TimeText.dayKey(now), "2026-12-09")
        // UTC 已是次日、北京还在当天：2026-12-09 23:30 北京 = UTC 15:30 同日
        XCTAssertEqual(TimeText.dayKey(bjt(2026, 12, 9, 23, 30)), "2026-12-09")
        // 北京 00:00 跨日
        XCTAssertEqual(TimeText.dayKey(bjt(2026, 12, 10, 0, 0)), "2026-12-10")
    }

    func testClockFormatsHHmm() {
        XCTAssertEqual(TimeText.clock(now), "14:25")
        XCTAssertEqual(TimeText.clock(bjt(2026, 12, 9, 0, 3)), "00:03")   // 前导零
        XCTAssertEqual(TimeText.clock(bjt(2026, 12, 9, 23, 56)), "23:56")
    }

    func testDayStartMillis() {
        XCTAssertEqual(TimeText.dayStartMillis(now), bjt(2026, 12, 9))
        XCTAssertEqual(TimeText.dayStartMillis(bjt(2026, 12, 9, 0, 0)), bjt(2026, 12, 9))
        XCTAssertEqual(TimeText.dayStartMillis(bjt(2026, 12, 9, 23, 59, 59)), bjt(2026, 12, 9))
    }

    // MARK: 日期标签（今天 / 昨天 / M月d日）

    func testDayLabelTodayYesterdayAndEarlier() {
        XCTAssertEqual(TimeText.dayLabel(now, now: now), "今天")
        XCTAssertEqual(TimeText.dayLabel(bjt(2026, 12, 8, 23, 56), now: now), "昨天")
        XCTAssertEqual(TimeText.dayLabel(bjt(2026, 12, 3, 9, 0), now: now), "12月3日")
        XCTAssertEqual(TimeText.dayLabel(bjt(2026, 12, 1, 9, 0), now: now), "12月1日")   // 去前导零
    }

    func testDayLabelFromServerDayKey() {
        XCTAssertEqual(TimeText.dayLabel(dayKey: "2026-12-09", now: now), "今天")
        XCTAssertEqual(TimeText.dayLabel(dayKey: "2026-12-08", now: now), "昨天")
        XCTAssertEqual(TimeText.dayLabel(dayKey: "2026-11-29", now: now), "11月29日")
    }

    func testDayLabelAtMidnightBoundary() {
        let midnight = bjt(2026, 12, 10, 0, 0)
        XCTAssertEqual(TimeText.dayLabel(bjt(2026, 12, 9, 23, 59, 59), now: midnight), "昨天")
        XCTAssertEqual(TimeText.dayLabel(midnight, now: midnight), "今天")
    }

    // MARK: 近 7 天概况条带标签

    func testStripDayLabel() {
        XCTAssertEqual(TimeText.stripDayLabel(dateKey: "2026-12-09", now: now), "今天")
        XCTAssertEqual(TimeText.stripDayLabel(dateKey: "2026-12-08", now: now), "8日")
        XCTAssertEqual(TimeText.stripDayLabel(dateKey: "2026-12-03", now: now), "3日")
        XCTAssertEqual(TimeText.stripDayLabel(dateKey: "2026-12-01", now: now), "1日")
    }

    func testWeekRangeLabel() {
        XCTAssertEqual(TimeText.weekRangeLabel(startKey: "2026-12-03", endKey: "2026-12-09"),
                       "12.03 – 12.09")
        XCTAssertEqual(TimeText.weekRangeLabel(startKey: "2026-11-30", endKey: "2026-12-06"),
                       "11.30 – 12.06")
    }

    // MARK: 动态条目时间

    func testFeedTimeTodayYesterdayEarlier() {
        XCTAssertEqual(TimeText.feedTime(bjt(2026, 12, 9, 14, 20), now: now), "14:20")
        XCTAssertEqual(TimeText.feedTime(bjt(2026, 12, 8, 23, 56), now: now), "昨天 23:56")
        XCTAssertEqual(TimeText.feedTime(bjt(2026, 12, 4, 9, 28), now: now), "12月4日 09:28")
    }

    func testFeedTimeCrossDayBoundary() {
        let justAfterMidnight = bjt(2026, 12, 10, 0, 1)
        XCTAssertEqual(TimeText.feedTime(bjt(2026, 12, 9, 23, 59), now: justAfterMidnight), "昨天 23:59")
        XCTAssertEqual(TimeText.feedTime(justAfterMidnight, now: justAfterMidnight), "00:01")
    }

    // MARK: 成员位置鲜度（「在家 · 」后半段）

    func testLocationFreshnessFresh() {
        XCTAssertEqual(TimeText.locationFreshness(now, now: now), "刚刚更新")
        XCTAssertEqual(TimeText.locationFreshness(now - 4 * 60_000, now: now), "刚刚更新")
        XCTAssertEqual(TimeText.locationFreshness(now - 4 * 60_000 - 59_999, now: now), "刚刚更新")
    }

    func testLocationFreshnessMinutes() {
        XCTAssertEqual(TimeText.locationFreshness(now - 5 * 60_000, now: now), "5 分钟前更新")
        XCTAssertEqual(TimeText.locationFreshness(now - 10 * 60_000, now: now), "10 分钟前更新")
        XCTAssertEqual(TimeText.locationFreshness(now - 59 * 60_000, now: now), "59 分钟前更新")
    }

    func testLocationFreshnessOlderFallsBackToDate() {
        XCTAssertEqual(TimeText.locationFreshness(now - 61 * 60_000, now: now), "今天 13:24")
        XCTAssertEqual(TimeText.locationFreshness(bjt(2026, 12, 8, 22, 0), now: now), "昨天 22:00")
        XCTAssertEqual(TimeText.locationFreshness(bjt(2026, 11, 29, 8, 0), now: now), "11月29日")
    }

    func testLocationFreshnessFutureTimestampClamps() {
        // 服务端最多下发「服务器时间 + 5 分钟」内的点；客户端对超前的点按刚刚处理
        XCTAssertEqual(TimeText.locationFreshness(now + 60_000, now: now), "刚刚更新")
    }

    // MARK: 畸形日期键防御（键来自服务端 HistoryGroup.date / StatsDay.date，不得崩溃）

    func testDayLabelMalformedKeyReturnsKeyAsIs() {
        XCTAssertEqual(TimeText.dayLabel(dayKey: "", now: now), "")
        XCTAssertEqual(TimeText.dayLabel(dayKey: "2026", now: now), "2026")
        XCTAssertEqual(TimeText.dayLabel(dayKey: "20261219", now: now), "20261219")   // 缺分隔符
    }

    func testStripDayLabelMalformedKeyReturnsKeyAsIs() {
        XCTAssertEqual(TimeText.stripDayLabel(dateKey: "", now: now), "")
        XCTAssertEqual(TimeText.stripDayLabel(dateKey: "2026", now: now), "2026")
        XCTAssertEqual(TimeText.stripDayLabel(dateKey: "20261219", now: now), "20261219")
    }

    func testWeekRangeLabelMalformedSideFallsBackToFullKey() {
        XCTAssertEqual(TimeText.weekRangeLabel(startKey: "20261219", endKey: "2026-12-09"),
                       "20261219 – 12.09")
        XCTAssertEqual(TimeText.weekRangeLabel(startKey: "2026-11-30", endKey: ""),
                       "11.30 – ")
        XCTAssertEqual(TimeText.weekRangeLabel(startKey: "", endKey: ""),
                       " – ")
    }

    func testNormalDayKeysUnaffectedAfterGuard() {
        XCTAssertEqual(TimeText.dayLabel(dayKey: "2026-12-09", now: now), "今天")
        XCTAssertEqual(TimeText.dayLabel(dayKey: "2026-11-29", now: now), "11月29日")
        XCTAssertEqual(TimeText.stripDayLabel(dateKey: "2026-12-08", now: now), "8日")
        XCTAssertEqual(TimeText.weekRangeLabel(startKey: "2026-12-03", endKey: "2026-12-09"),
                       "12.03 – 12.09")
    }
}
