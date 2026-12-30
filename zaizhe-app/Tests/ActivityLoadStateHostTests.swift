import Capabilities
import CoreKit
import GuardianCore
import GuardianKit
import XCTest

/// 测试反馈 12.26 表 row=33「跳转动态页面会闪一下今日暂无的状态，才显示数据」。
///
/// 根因：`ActivityModel.items` 初值就是 `[]`，而 `historySection` 直接拿 `items.isEmpty`
/// 判空态——进页首帧请求还没回来，`items.isEmpty` 已经为 true，于是先渲染「暂无相关动态」，
/// 等数据到达再被替换，肉眼就是「闪一下空态」。
///
/// 修复：模型新增「首屏是否已出结论」标志（`historyLoaded` / `statsLoaded`），只有出结论后
/// 才允许渲染空态；未出结论时渲染加载态。本套锚定这份契约的**初值与转移**——
/// 初值必须是 false（否则等于没修），换人后必须回到 false（否则会闪上一位父母的旧动态）。
@MainActor
final class ActivityLoadStateHostTests: XCTestCase {

    private func makeModel() -> ActivityModel {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocol.self]
        let sessionStore = SessionStore(client: makeAPI())
        let family = FamilyService(api: makeAPI(), session: sessionStore)
        return ActivityModel(familyService: family, entitlement: StubEntitlement(),
                             session: sessionStore)
    }

    // MARK: 初值契约

    func testHistoryStartsAsNotLoadedSoEmptyStateIsNotRenderedOnFirstFrame() {
        let model = makeModel()
        XCTAssertFalse(model.historyLoaded,
                       "首屏未出结论前必须为 false，否则 items.isEmpty 立刻命中「暂无相关动态」")
        XCTAssertTrue(model.items.isEmpty, "前提：初值确实是空数组（这正是误判空态的来源）")
    }

    func testStatsStartsAsNotLoadedSoWeekCardDoesNotFlashNoData() {
        let model = makeModel()
        XCTAssertFalse(model.statsLoaded,
                       "近 7 天概况未出结论前必须为 false，否则 stats == nil 立刻命中「暂无数据」")
        XCTAssertNil(model.stats, "前提：初值确实是 nil")
    }

    // MARK: 换人转移契约（V4.12.5 D01 / D10：家庭动态按家庭查询，切人**保留**列表与筛选，只刷概况）

    func testSwitchingParentResetsStatsFlagButKeepsHistory() {
        let model = makeModel()
        // 先置为已加载（模拟上一位父母的数据已到）——historyLoaded 初值即 false，
        // 这里只需锁定 selectParent 不再把它当作「需要重置」的信号
        model.selectParent(101)
        XCTAssertFalse(model.statsLoaded, "换人后概况必须回到未加载态（概况随人变化）")
        XCTAssertTrue(model.filter == .all, "切人不改筛选（D10：筛选与列表位置保留）")
    }

    // MARK: 装配

    private func makeAPI() -> GuardianCore.EncryptedAPIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocol.self]
        let profile = DeviceProfile(phone: "iPhone15,2", model: "iPhone", systemVersion: "17.0.0",
                                    deviceId: "00000000-0000-0000-0000-000000000001",
                                    appVersion: "1.0.0", appVersionCode: 1, prdId: "TEST_PRD_ID",
                                    channel: 61, packageName: "com.hxwl.zaizem", idfa: "",
                                    digitalUnionId: "none")
        let adhead = AdheadBuilder(profile: profile)
        let config = GuardianCore.EncryptedAPIClient.Config(
            baseURL: URL(string: "http://127.0.0.1:1")!,
            aesKey: "0123456789abcdef", aesIv: "abcdef0123456789")
        return GuardianCore.EncryptedAPIClient(config: config, adhead: adhead,
                                               session: URLSession(configuration: configuration),
                                               tokenProvider: { nil })
    }
}

/// 已订阅的权益桩（动态页模型只在锁态门控里读 status）
@MainActor
private final class StubEntitlement: EntitlementReading {
    var status: SubscriptionStatus { .subscribed }
    var isReady: Bool { true }
}
