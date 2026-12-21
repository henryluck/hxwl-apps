import XCTest
@testable import GuardianCore

/// Task 36：常用地点（围栏）表单纯判定（原型 fences 页 + 服务端 places.py 口径）。
final class PlaceFormTests: XCTestCase {

    func testConstantsMatchServer() {
        XCTAssertEqual(PlaceForm.allowedRadii, [100, 200, 300, 500])
        XCTAssertEqual(PlaceForm.maxPlaces, 5)
        XCTAssertEqual(PlaceForm.homeName, "家")
        XCTAssertEqual(PlaceForm.defaultRadius, 200)
    }

    func testDeleteAndAddRules() {
        XCTAssertFalse(PlaceForm.canDelete(isHome: true), "「家」不可删")
        XCTAssertTrue(PlaceForm.canDelete(isHome: false))
        XCTAssertTrue(PlaceForm.canAdd(placesCount: 0))
        XCTAssertTrue(PlaceForm.canAdd(placesCount: 4))
        XCTAssertFalse(PlaceForm.canAdd(placesCount: 5), "满 5 个不可再加")
    }

    func testAddButtonTitle() {
        XCTAssertEqual(PlaceForm.addButtonTitle(placesCount: 2), "+ 添加常用地点（2/5）")
        XCTAssertEqual(PlaceForm.addButtonTitle(placesCount: 5), "已达上限（最多 5 个地点）")
    }

    func testQuotaAndRadiusBadges() {
        XCTAssertEqual(PlaceForm.quotaBadge(placesCount: 3), "3 / 5")
        XCTAssertEqual(PlaceForm.radiusBadge(200), "半径 200m")
    }

    func testSummary() {
        XCTAssertEqual(PlaceForm.summary(placesCount: 0, firstPlaceName: nil), "未设置（0/5）")
        XCTAssertEqual(PlaceForm.summary(placesCount: 2, firstPlaceName: "家"), "已设 2/5 · 家")
        XCTAssertEqual(PlaceForm.summary(placesCount: 1, firstPlaceName: ""), "未设置（0/5）",
                       "名字为空按未设置处理（防御）")
    }

    // MARK: 提交前校验

    func testPrevalidateMissingNameOrAddress() {
        XCTAssertEqual(PlaceForm.prevalidate(name: "", address: "某地址", isHome: false),
                       [.missingNameOrAddress])
        XCTAssertEqual(PlaceForm.prevalidate(name: "菜市场", address: "  ", isHome: false),
                       [.missingNameOrAddress])
        XCTAssertEqual(PlaceForm.prevalidate(name: " ", address: "", isHome: true),
                       [.missingNameOrAddress], "家的地址同样必填（原型保存前两栏校验）")
    }

    func testPrevalidateHomeNameReused() {
        XCTAssertEqual(PlaceForm.prevalidate(name: "家", address: "某地址", isHome: false),
                       [.homeNameReused])
        XCTAssertEqual(PlaceForm.prevalidate(name: " 家 ", address: "某地址", isHome: false),
                       [.homeNameReused], "首尾空白不去重名判定")
    }

    func testPrevalidatePasses() {
        XCTAssertEqual(PlaceForm.prevalidate(name: "菜市场", address: "青松街 22 号", isHome: false), [])
        XCTAssertEqual(PlaceForm.prevalidate(name: "家", address: "滨海大道 88 号", isHome: true), [],
                       "「家」自身允许占用家名")
    }

    func testToastCopy() {
        XCTAssertEqual(PlaceForm.toast(for: .missingNameOrAddress), "请填写地点名称和详细地址")
        XCTAssertEqual(PlaceForm.toast(for: .homeNameReused), "名称已使用，请使用其他地点名称")
    }

    // MARK: R-47-1（Task 47 修复轮）：未选点校验（服务端 places.py:89 文案逐字）

    func testPrevalidateMissingCoordinatesWhenNothingPicked() {
        XCTAssertEqual(PlaceForm.prevalidate(name: "菜市场", address: "青松街 22 号", isHome: false,
                                             hasCoordinates: false, hasPickedCenter: false),
                       [.missingCoordinates], "新增未选点 → 未选点问题")
        XCTAssertEqual(PlaceForm.prevalidate(name: "家", address: "某地址", isHome: true,
                                             hasCoordinates: false, hasPickedCenter: false),
                       [.missingCoordinates], "「家」待设置坐标未选点 → 未选点问题")
    }

    func testPrevalidateCoordinateCheckComesAfterNameAddress() {
        XCTAssertEqual(PlaceForm.prevalidate(name: "", address: "", isHome: false,
                                             hasCoordinates: false, hasPickedCenter: false),
                       [.missingNameOrAddress, .missingCoordinates],
                       "校验顺序：名称 / 地址（原型两条）→ 未选点")
    }

    func testPrevalidatePassesWithExistingCoordinatesOrPickedCenter() {
        XCTAssertEqual(PlaceForm.prevalidate(name: "菜市场", address: "青松街 22 号", isHome: false,
                                             hasCoordinates: true, hasPickedCenter: false),
                       [], "编辑已有坐标的地点未重新选点 → 照旧可保存（沿用原坐标，places.py:97）")
        XCTAssertEqual(PlaceForm.prevalidate(name: "菜市场", address: "青松街 22 号", isHome: false,
                                             hasCoordinates: false, hasPickedCenter: true),
                       [], "用户已点地图 / 选搜索结果 → 放行")
    }

    func testMissingCoordinatesToastCopy() {
        XCTAssertEqual(PlaceForm.toast(for: .missingCoordinates), "请在地图上选择地点位置")
    }

    // MARK: R-47-2（Task 47 修复轮）：新增 / 待设置坐标时的初始地图中心

    func testInitialCenterPrefersHomeEvenWhenMemberPointIsNewer() {
        let home = PlaceForm.CenterCandidate(latitude: 30.0, longitude: 120.0)
        let member = PlaceForm.LatestLocationCandidate(latitude: 31.0, longitude: 121.0, ts: 9)
        XCTAssertEqual(PlaceForm.initialCenter(home: home, memberLatests: [member]), home,
                       "家有坐标时恒取家（优先级高于成员点的新旧）")
    }

    func testInitialCenterFallsBackToNewestMemberPoint() {
        let older = PlaceForm.LatestLocationCandidate(latitude: 31.0, longitude: 121.0, ts: 3)
        let newer = PlaceForm.LatestLocationCandidate(latitude: 32.0, longitude: 122.0, ts: 9)
        XCTAssertEqual(PlaceForm.initialCenter(home: nil, memberLatests: [older, newer]),
                       PlaceForm.CenterCandidate(latitude: 32.0, longitude: 122.0),
                       "无家坐标 → 成员最新位置里 ts 最新的点")
    }

    func testInitialCenterNilWhenNeitherHomeNorMemberPoint() {
        XCTAssertNil(PlaceForm.initialCenter(home: nil, memberLatests: []),
                     "都没有 → nil（调用方回落默认中心）")
    }
}
