import XCTest
@testable import GuardianCore

/// StatsText：近 7 天概况文案（child.html 动态页 weekData 逐字）。
final class StatsTextTests: XCTestCase {

    func testMetricRowsOrderAndLabels() {
        let metrics = StatsMetrics(peaceDays: 4, outingDays: 2, greetSent: 5, greetReplied: 3)
        let rows = StatsText.metricRows(metrics)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[0], StatsMetricRow(label: "主动报平安", value: "4", unit: "天"))
        XCTAssertEqual(rows[1], StatsMetricRow(label: "有外出记录", value: "2", unit: "天"))
        XCTAssertEqual(rows[2], StatsMetricRow(label: "问候已回复", value: "3/5", unit: "条"))
    }

    func testGreetReplyText() {
        XCTAssertEqual(StatsText.greetReplyText(StatsMetrics(peaceDays: 0, outingDays: 0, greetSent: 5, greetReplied: 5)), "5/5")
        XCTAssertEqual(StatsText.greetReplyText(StatsMetrics(peaceDays: 0, outingDays: 0, greetSent: 7, greetReplied: 0)), "0/7")
    }

    func testGreetReplyTextWhenNeverGreeted() {
        // 服务端：从没收到过问候时 greetReplied 为 null（README 注意项）
        let metrics = StatsMetrics(peaceDays: 1, outingDays: 1, greetSent: 0, greetReplied: nil)
        XCTAssertEqual(StatsText.greetReplyText(metrics), "—")
        let row = StatsText.metricRows(metrics)[2]
        XCTAssertEqual(row.value, "—")
        XCTAssertEqual(row.unit, "")
    }

    func testZeroDays() {
        let metrics = StatsMetrics(peaceDays: 0, outingDays: 0, greetSent: 0, greetReplied: nil)
        let rows = StatsText.metricRows(metrics)
        XCTAssertEqual(rows[0].value, "0")
        XCTAssertEqual(rows[1].value, "0")
    }
}
