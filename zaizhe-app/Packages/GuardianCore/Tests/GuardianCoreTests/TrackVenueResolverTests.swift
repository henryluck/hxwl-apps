import XCTest
@testable import GuardianCore

/// V4.12.6 高德场所复核：类型白名单 / 距离门槛 / 附属设施排除 / 只补无名停留。
final class TrackVenueResolverTests: XCTestCase {

    private func c(_ name: String, _ typecode: String, _ distance: Double) -> TrackVenueCandidate {
        TrackVenueCandidate(id: name, name: name, typecode: typecode, distance: distance)
    }

    func testSearchTypesExcludeDefaultsAndRequireExplicitPark() {
        // 高德周边检索 types 为空时默认只搜餐饮/生活服务/商务住宅——公园必须显式列出
        XCTAssertTrue(TrackVenueResolver.searchTypes.contains("110100"))
        XCTAssertTrue(TrackVenueResolver.searchTypes.contains("141200"))
        XCTAssertFalse(TrackVenueResolver.searchTypes.contains("050000"), "餐饮不是到访场所")
        XCTAssertFalse(TrackVenueResolver.searchTypes.contains("170000"), "住宅不进 around types（家由服务端 places 命中）")
        XCTAssertTrue(TrackVenueResolver.searchTypes.contains("|"), "多类型用 | 分隔（高德契约）")
    }

    func testPickPrefersNearestAcceptedParkOverCloserPharmacyAndParking() {
        let picked = TrackVenueResolver.pick([
            c("益丰大药房", "080301", 5),
            c("文欣路停车场", "150901", 8),
            c("清溪公园", "110101", 20),
            c("阳光公园", "110101", 45),
        ])
        XCTAssertEqual(picked, "清溪公园")
    }

    func testPickExcludesFacilityNamesAndGateSuffixes() {
        XCTAssertEqual(TrackVenueResolver.pick([
            c("清溪公园-东门", "110101", 3), c("清溪公园售票处", "110101", 4), c("清溪公园", "110101", 15),
        ]), "清溪公园")
        XCTAssertNil(TrackVenueResolver.pick([c("清溪公园南门", "110101", 3)]), "门不是场所")
        XCTAssertNil(TrackVenueResolver.pick([c("阳光超市停车场", "060101", 3)]))
    }

    func testDistanceGateAndStricterGateForSchoolsAndShops() {
        XCTAssertEqual(TrackVenueResolver.pick([c("清溪公园", "110101", TrackVenueResolver.maxDistanceM)]), "清溪公园")
        XCTAssertNil(TrackVenueResolver.pick([c("清溪公园", "110101", TrackVenueResolver.maxDistanceM + 1)]))
        XCTAssertEqual(TrackVenueResolver.pick([c("阳光超市", "060300", 25)]), "阳光超市")
        XCTAssertNil(TrackVenueResolver.pick([c("阳光超市", "060300", 35)]), "学校/商场 30 m 门槛")
        XCTAssertNil(TrackVenueResolver.pick([c("文欣路小学", "141201", 35)]))
    }

    func testRejectsNonVenueTypesAndEmptyNames() {
        XCTAssertNil(TrackVenueResolver.pick([c("某某公司", "070000", 5)]))
        XCTAssertNil(TrackVenueResolver.pick([c("", "110101", 5)]))
        XCTAssertNil(TrackVenueResolver.pick([]))
    }

    func testNeedsResolveOnlyForUnnamedStays() {
        XCTAssertTrue(TrackVenueResolver.needsResolve(name: "地点待确认", kind: .stay))
        XCTAssertTrue(TrackVenueResolver.needsResolve(name: "文欣路附近", kind: .stay))
        XCTAssertFalse(TrackVenueResolver.needsResolve(name: "家", kind: .stay), "服务端 places 命中 → 不覆盖")
        XCTAssertFalse(TrackVenueResolver.needsResolve(name: "地点待确认", kind: .activity), "活动行不补")
        XCTAssertFalse(TrackVenueResolver.needsResolve(name: "散步", kind: .activity))
    }
}
