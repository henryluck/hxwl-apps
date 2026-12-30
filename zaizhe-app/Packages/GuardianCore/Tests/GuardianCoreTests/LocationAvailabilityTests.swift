import XCTest
@testable import GuardianCore

/// V4.12.5 L 组：位置可用性判定（对齐交付包 guard.cjs `location()`）+ 统一提示文案。
final class LocationAvailabilityTests: XCTestCase {

    func testHiddenWhenNoFamilyOrNotGuardian() {
        // L09：无家庭 → 原空态；同辈（非监护）→ 联系卡，不出地图也不出提示卡
        XCTAssertEqual(LocationAvailabilityPolicy.resolve(hasFamily: false, isGuardianView: true,
                                                          paid: true, hasUsableLocation: true), .hidden)
        XCTAssertEqual(LocationAvailabilityPolicy.resolve(hasFamily: true, isGuardianView: false,
                                                          paid: true, hasUsableLocation: true), .hidden)
    }

    func testLockedWhenNotPaid() {
        // L09：未订阅 → 锁区优先于可用性（有位置也锁）
        XCTAssertEqual(LocationAvailabilityPolicy.resolve(hasFamily: true, isGuardianView: true,
                                                          paid: false, hasUsableLocation: true), .locked)
        XCTAssertEqual(LocationAvailabilityPolicy.resolve(hasFamily: true, isGuardianView: true,
                                                          paid: false, hasUsableLocation: false), .locked)
    }

    func testMapOnlyWithUsableLocation() {
        XCTAssertEqual(LocationAvailabilityPolicy.resolve(hasFamily: true, isGuardianView: true,
                                                          paid: true, hasUsableLocation: true), .map)
    }

    func testUnavailableForAnyReasonWithoutLocation() {
        // L01 / L02：首次未定位 / 关定位 / 停共享 / 失联 / 断网 / 撤权 → 服务端 latest=nil → 同一态
        XCTAssertEqual(LocationAvailabilityPolicy.resolve(hasFamily: true, isGuardianView: true,
                                                          paid: true, hasUsableLocation: false), .unavailable)
    }

    func testUnavailableCopyIsGenericAndActionable() {
        // L01 逐字；L02 不含具体原因
        XCTAssertEqual(LocationAvailabilityPolicy.unavailableTitle(memberName: "妈妈"), "暂时无法获取妈妈的位置")
        XCTAssertEqual(LocationAvailabilityPolicy.unavailableBody, "请确认家人的设备定位和网络是否正常")
        XCTAssertEqual(LocationAvailabilityPolicy.unavailableAction, "重新获取")
        let all = LocationAvailabilityPolicy.unavailableTitle(memberName: "x")
            + LocationAvailabilityPolicy.unavailableBody
        for leak in ["关闭", "停用", "失联", "断网", "撤销", "授权"] {
            XCTAssertFalse(all.contains(leak), "统一提示不得披露原因：\(leak)")
        }
    }
}
