import XCTest
@testable import GuardianCore

/// Task 39：动态页类型筛选、久未出门的「已记录到离开家」补充（spec 附录 A）。
final class HistoryComposeTests: XCTestCase {

    private let now: Millis = 1_796_797_500_000   // bjt(2026,12,9,14,25)

    private func bjt(_ year: Int, _ month: Int, _ day: Int,
                     _ hour: Int = 0, _ minute: Int = 0) -> Millis {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return Int64(calendar.date(from: DateComponents(year: year, month: month, day: day,
                                                        hour: hour, minute: minute))!
            .timeIntervalSince1970 * 1000)
    }

    private func feedItem(_ id: String, kind: String, whoId: Int, at: Millis,
                          place: FeedPlace? = nil, hours: Int? = nil) -> FeedItem {
        FeedItem(id: id, refId: 1, kind: kind, at: at, updatedAt: at, whoId: whoId,
                 whoName: "妈妈", isSelf: false, text: "t", state: nil, place: place,
                 hours: hours)
    }

    // MARK: 类型筛选

    func testFilterLabelsMatchPrototype() {
        XCTAssertEqual(HistoryFilter.all.label, "全部类型")
        XCTAssertEqual(HistoryFilter.place.label, "地点进出")
        XCTAssertEqual(HistoryFilter.greet.label, "日常问候")
        XCTAssertEqual(HistoryFilter.peace.label, "报平安")
        XCTAssertEqual(HistoryFilter.inactivity.label, "久未出门")
        XCTAssertEqual(HistoryFilter.sos.label, "SOS 求助")
        XCTAssertEqual(HistoryFilter.allCases.count, 6, "全部类型 + 5 类")
    }

    func testFilterServerTypes() {
        XCTAssertNil(HistoryFilter.all.serverTypes, "全部类型不传 types（服务端忽略未知值）")
        XCTAssertEqual(HistoryFilter.place.serverTypes, ["place"])
        XCTAssertEqual(HistoryFilter.sos.serverTypes, ["sos"])
    }

    // MARK: 久未出门 → 已记录到离开家（spec 附录 A）

    func testNoteFormatIsBeijingClockWithoutPadding() {
        XCTAssertEqual(InactivityOutingNote.note(outingAt: bjt(2026, 12, 9, 16, 5)),
                       "16 点 5 分已记录到离开家")
        XCTAssertEqual(InactivityOutingNote.note(outingAt: bjt(2026, 12, 9, 9, 32)),
                       "9 点 32 分已记录到离开家")
    }

    func testSupplementFindsEarliestLaterHomeOuting() {
        let inactivityAt = bjt(2026, 12, 7, 10, 0)
        let inactivity = feedItem("evt-1", kind: FeedItemKind.inactivity.rawValue,
                                  whoId: 2, at: inactivityAt, hours: 12)
        let out1 = feedItem("evt-2", kind: FeedItemKind.place.rawValue, whoId: 2,
                            at: bjt(2026, 12, 8, 9, 15),
                            place: FeedPlace(placeId: 1, placeName: "家", action: "out", isHome: true))
        let out2 = feedItem("evt-3", kind: FeedItemKind.place.rawValue, whoId: 2,
                            at: bjt(2026, 12, 8, 15, 0),
                            place: FeedPlace(placeId: 1, placeName: "家", action: "out", isHome: true))
        XCTAssertEqual(InactivityOutingNote.supplement(for: inactivity, in: [out2, out1, inactivity]),
                       "9 点 15 分已记录到离开家", "取晚于久未出门事件的第一条离开家")
    }

    func testSupplementIgnoresOtherParentsAndNonHomeOuts() {
        let inactivityAt = bjt(2026, 12, 7, 10, 0)
        let inactivity = feedItem("evt-1", kind: FeedItemKind.inactivity.rawValue,
                                  whoId: 2, at: inactivityAt, hours: 12)
        let otherParentOut = feedItem("evt-2", kind: FeedItemKind.place.rawValue, whoId: 3,
                                      at: bjt(2026, 12, 8, 9, 0),
                                      place: FeedPlace(placeId: 1, placeName: "家", action: "out", isHome: true))
        let nonHomeOut = feedItem("evt-3", kind: FeedItemKind.place.rawValue, whoId: 2,
                                  at: bjt(2026, 12, 8, 9, 0),
                                  place: FeedPlace(placeId: 5, placeName: "社区公园", action: "out", isHome: false))
        let arriveHome = feedItem("evt-4", kind: FeedItemKind.place.rawValue, whoId: 2,
                                  at: bjt(2026, 12, 8, 10, 0),
                                  place: FeedPlace(placeId: 1, placeName: "家", action: "in", isHome: true))
        XCTAssertNil(InactivityOutingNote.supplement(for: inactivity,
                                                     in: [otherParentOut, nonHomeOut, arriveHome]),
                     "只认同一父母、离开「家」、晚于事件本身的条目")
        XCTAssertNil(InactivityOutingNote.supplement(for: inactivity, in: []),
                     "没有外出记录 → 无补充（附录 A：不补写、不推算）")
    }

    func testSupplementIgnoresOutingBeforeTheEvent() {
        // 「晚于事件」判据的负例：离开家发生在久未出门事件**之前** → 不拼接
        //（附录 A：只补「久未出门后记录到外出」，之前的记录与本事件无关）
        let inactivityAt = bjt(2026, 12, 8, 18, 0)
        let inactivity = feedItem("evt-1", kind: FeedItemKind.inactivity.rawValue,
                                  whoId: 2, at: inactivityAt, hours: 12)
        let earlierOut = feedItem("evt-2", kind: FeedItemKind.place.rawValue, whoId: 2,
                                  at: bjt(2026, 12, 8, 9, 15),
                                  place: FeedPlace(placeId: 1, placeName: "家", action: "out", isHome: true))
        XCTAssertNil(InactivityOutingNote.supplement(for: inactivity, in: [earlierOut, inactivity]),
                     "早于久未出门事件的离开家不参与拼接")
    }

    func testSupplementOnlyAppliesToInactivityItems() {
        let place = feedItem("evt-1", kind: FeedItemKind.place.rawValue, whoId: 2, at: now)
        XCTAssertNil(InactivityOutingNote.supplement(for: place, in: []))
    }
}
