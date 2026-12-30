import XCTest
@testable import GuardianCore

/// Task 34：成员位置状态文案（spec §5.6 状态规则 + TimeText 鲜度分档）。
final class MemberStatusTextTests: XCTestCase {

    /// 北京时间构造（与 TimeTextTests 同口径）
    private func bjt(_ year: Int, _ month: Int, _ day: Int,
                     _ hour: Int = 0, _ minute: Int = 0) -> Millis {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let components = DateComponents(year: year, month: month, day: day,
                                        hour: hour, minute: minute)
        return Int64(calendar.date(from: components)!.timeIntervalSince1970 * 1000)
    }

    private func place(_ json: String) -> Place {
        try! JSONDecoder().decode(Place.self, from: Data(json.utf8))
    }

    /// 家（id 1）与社区公园（id 2），与原型示例同构
    private var places: [Place] {
        [
            place(#"{"id": 1, "name": "家", "address": "滨海大道 88 号", "lat": 30.0, "lng": 120.0, "radius": 200, "isHome": true}"#),
            place(#"{"id": 2, "name": "社区公园", "address": "海棠路 16 号", "lat": 30.01, "lng": 120.01, "radius": 100, "isHome": false}"#),
        ]
    }

    private let now: Millis = 1_796_797_500_000   // bjt(2026,12,9,14,25)

    // MARK: 位置词

    func testLocationWordInsideHome() {
        XCTAssertEqual(MemberStatusText.locationWord(insidePlaceIds: [1], places: places), "在家")
        XCTAssertEqual(MemberStatusText.locationWord(insidePlaceIds: [1, 2], places: places), "在家",
                       "「家」优先于其他地点")
    }

    func testLocationWordInsideOtherPlace() {
        XCTAssertEqual(MemberStatusText.locationWord(insidePlaceIds: [2], places: places), "在社区公园")
    }

    func testLocationWordOutside() {
        XCTAssertEqual(MemberStatusText.locationWord(insidePlaceIds: [], places: places), "在外")
        XCTAssertEqual(MemberStatusText.locationWord(insidePlaceIds: [99], places: places), "在外",
                       "未知地点 id 视为在外（防御）")
    }

    // MARK: 状态胶囊

    func testPillFreshAtHome() {
        XCTAssertEqual(MemberStatusText.pill(insidePlaceIds: [1], places: places,
                                             ts: now - 4 * 60_000, now: now),
                       "在家 · 刚刚更新")
    }

    func testPillFreshInPlace() {
        XCTAssertEqual(MemberStatusText.pill(insidePlaceIds: [2], places: places,
                                             ts: now - 60_000, now: now),
                       "在社区公园 · 刚刚更新")
    }

    func testPillMinutesOutside() {
        XCTAssertEqual(MemberStatusText.pill(insidePlaceIds: [], places: places,
                                             ts: now - 10 * 60_000, now: now),
                       "在外 · 10 分钟前更新")
    }

    func testPillStaleCarriesLastKnownSuffix() {
        XCTAssertEqual(MemberStatusText.pill(insidePlaceIds: [], places: places,
                                             ts: now - 61 * 60_000, now: now),
                       "在外 · 今天 13:24 · 最后已知位置")
        XCTAssertEqual(MemberStatusText.pill(insidePlaceIds: [1], places: places,
                                             ts: 1_796_738_400_000, now: now),
                       "在家 · 昨天 22:00 · 最后已知位置")
    }

    func testNoReportFallback() {
        XCTAssertEqual(MemberStatusText.noReport, "暂无位置记录")
    }
}

// MARK: - 守护页地图卡地址行（12.28 表 row=57）

final class MemberAddressLineTests: XCTestCase {

    private func place(_ json: String) -> Place {
        try! JSONDecoder().decode(Place.self, from: Data(json.utf8))
    }

    /// 家在西安（id 1）、社区公园（id 2，无地址只有名）、空地点（id 3）
    private var places: [Place] {
        [
            place(#"{"id": 1, "name": "家", "address": "西安市雁塔区子午大道 100 米", "lat": 34.2, "lng": 108.9, "radius": 200, "isHome": true}"#),
            place(#"{"id": 2, "name": "社区公园", "address": "", "lat": 30.01, "lng": 120.01, "radius": 100, "isHome": false}"#),
        ]
    }

    func testInsideAddressReturnsFenceAddress() {
        XCTAssertEqual(MemberStatusText.insideAddress(insidePlaceIds: [1], places: places),
                       "西安市雁塔区子午大道 100 米")
    }

    func testInsideAddressFallsBackToNameWhenAddressEmpty() {
        XCTAssertEqual(MemberStatusText.insideAddress(insidePlaceIds: [2], places: places), "社区公园")
    }

    /// row=57 核心：父母在所有围栏外 → 必须返回 nil 让调用方逆地理，**不能**回落家地址
    func testOutsideReturnsNilInsteadOfHomeAddress() {
        XCTAssertNil(MemberStatusText.insideAddress(insidePlaceIds: [], places: places))
        XCTAssertNil(MemberStatusText.insideAddress(insidePlaceIds: [99], places: places))
    }

    func testOutsideFallbackTextDoesNotBorrowHomeName() {
        XCTAssertEqual(MemberStatusText.outsideFallbackAddress, "在外 · 暂无详细地址")
        XCTAssertFalse(MemberStatusText.outsideFallbackAddress.contains("家"))
    }
}
