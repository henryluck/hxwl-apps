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
}
