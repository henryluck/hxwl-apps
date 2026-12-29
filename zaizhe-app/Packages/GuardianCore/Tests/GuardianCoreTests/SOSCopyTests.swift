import XCTest
@testable import GuardianCore

/// Task 41：SOS 弹窗与全屏警示层文案（原型 child.html showSOS / family.html showSosAlert 逐字）。
final class SOSCopyTests: XCTestCase {

    private func bjt(_ year: Int, _ month: Int, _ day: Int,
                     _ hour: Int = 0, _ minute: Int = 0) -> Millis {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return Int64(calendar.date(from: DateComponents(year: year, month: month, day: day,
                                                        hour: hour, minute: minute))!
            .timeIntervalSince1970 * 1000)
    }

    func testAlertLayerCopyMatchesPrototype() {
        XCTAssertEqual(SOSCopy.alertTitle, "收到 SOS 求助")
        XCTAssertEqual(SOSCopy.alertSubtitle, "家庭成员发起了紧急求助")
        XCTAssertEqual(SOSCopy.alertProcess, "去处理")
        XCTAssertEqual(SOSCopy.alertCall, "拨打电话")
        XCTAssertEqual(SOSCopy.alertLater, "稍后处理")
    }

    func testDetailSheetCopyMatchesPrototype() {
        XCTAssertEqual(SOSCopy.locationCaption, "求助时的位置")
        XCTAssertEqual(SOSCopy.noLocation, "未能获取求助时的位置")
        XCTAssertEqual(SOSCopy.respondButton, "我来响应")
        XCTAssertEqual(SOSCopy.callButton, "打电话")
        XCTAssertEqual(SOSCopy.laterButton, "稍后处理")
    }

    func testSheetTitleByEntry() {
        XCTAssertEqual(SOSCopy.sheetTitle(whoName: "妈妈", incoming: true), "收到 SOS 求助",
                       "推送打开 → 全屏同款标题（原型 incoming 分支）")
        XCTAssertEqual(SOSCopy.sheetTitle(whoName: "妈妈", incoming: false), "妈妈的 SOS 求助",
                       "列表/横幅进入 → 「{who}的 SOS 求助」（原型 `who+'的 SOS 求助'`）")
    }

    func testHeaderLinePending() {
        let at = bjt(2026, 12, 9, 13, 55)
        XCTAssertEqual(SOSCopy.headerLine(createdAt: at, isPending: true, responderName: nil),
                       "13:55 发起 · 待响应")
    }

    func testHeaderLineResponded() {
        let at = bjt(2026, 12, 6, 16, 2)
        XCTAssertEqual(SOSCopy.headerLine(createdAt: at, isPending: false, responderName: "小雨"),
                       "16:02 发起 · 小雨已响应")
        XCTAssertEqual(SOSCopy.headerLine(createdAt: at, isPending: false, responderName: nil),
                       "16:02 发起 · 家人已响应", "响应人缺失回退「家人」（原型 `e.responder||'家人'`）")
    }

    /// 12.29 表 row=53：非当天发起的 SOS 抬头要带日期，否则「16:11 发起」会被读成今天
    func testHeaderLineCarriesDateWhenNotToday() {
        let at = bjt(2026, 12, 28, 16, 11)
        let now = bjt(2026, 12, 29, 16, 34)
        XCTAssertEqual(SOSCopy.headerLine(createdAt: at, isPending: false, responderName: "小雨", now: now),
                       "昨天 16:11 发起 · 小雨已响应")
        let older = bjt(2026, 12, 20, 9, 5)
        XCTAssertEqual(SOSCopy.headerLine(createdAt: older, isPending: true, responderName: nil, now: now),
                       "12月20日 09:05 发起 · 待响应")
        // 当天：仍只显示时钟
        XCTAssertEqual(SOSCopy.headerLine(createdAt: bjt(2026, 12, 29, 15, 20), isPending: true,
                                           responderName: nil, now: now),
                       "15:20 发起 · 待响应")
    }
}
