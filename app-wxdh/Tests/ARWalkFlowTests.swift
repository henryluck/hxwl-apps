import XCTest
import CoreLocation
@testable import Capabilities

/// 1118 AR 步行导航（Task 5）：会员流程纯逻辑——目的地选择状态机 + 坐标直传契约。
/// （1118 Ruling：SDK 全局 GCJ02 口径，无逐点转换——坐标直传即契约；
///  BMK 设备门内代码不进单测，见台账 sim/设备分片 Ruling。）
/// 测试用的固定目的地（GCJ02，成都一带）——流程只认名字和坐标，与业务无关
private enum Fixture {
    static let eastBank = WalkDestination(name: "东岸", coordinate: .init(latitude: 30.65860, longitude: 104.06480))
    static let reedMarsh = WalkDestination(name: "芦苇荡", coordinate: .init(latitude: 30.64210, longitude: 104.07660))
    static let oldWharf = WalkDestination(name: "老码头", coordinate: .init(latitude: 30.67140, longitude: 104.05270))
}

@MainActor
final class ARWalkFlowTests: XCTestCase {

    // 选点 → 概览态，坐标**原样直传** router（GCJ02 口径全局约定）
    func testSelectDestinationGoesOverviewAndPassesCoordinatesThrough() {
        let router = MockRouter(result: .success(.init(distanceMeters: 860, durationSeconds: 660)))
        let flow = ARWalkFlow(router: router)
        let from = CLLocationCoordinate2D(latitude: 39.9075, longitude: 116.39723)
        let dest = Fixture.eastBank
        flow.select(dest, from: from)
        waitForState(.overview(dest), in: flow)
        XCTAssertEqual(router.receivedFrom?.latitude ?? -999, from.latitude, accuracy: 1e-9, "出发点纬度直传（GCJ02 全局口径）")
        XCTAssertEqual(router.receivedFrom?.longitude ?? -999, from.longitude, accuracy: 1e-9, "出发点经度直传")
        XCTAssertEqual(router.receivedTo?.latitude ?? 0, dest.coordinate.latitude, accuracy: 1e-9)
    }

    // 算路失败 → 错误态（可重试）
    func testRoutingFailureEntersErrorState() {
        let router = MockRouter(result: .failure(ARWalkRoutingError.unavailable))
        let flow = ARWalkFlow(router: router)
        flow.select(Fixture.reedMarsh, from: CLLocationCoordinate2D(latitude: 0, longitude: 0))
        waitForState(.failed(Fixture.reedMarsh), in: flow)
    }

    // 重试（评审 F3）：错误态点重试 → 再次发起——唯一真实入口是 failed 态的错误卡
    func testRetryFromFailedStateReplans() {
        var calls = 0
        let router = CountingRouter { calls += 1 }
        let flow = ARWalkFlow(router: router)
        let dest = Fixture.eastBank
        flow.select(dest, from: .init(latitude: 1, longitude: 2))
        waitForState(.failed(dest), in: flow)
        XCTAssertEqual(calls, 1)
        flow.retry()   // failed 态重试（评审 F3 已修，本用例是回归锚）
        XCTAssertEqual(calls, 2, "failed 态重试必须重新发起算路（错误卡是唯一入口）")
    }


    // 评审 M 修复（TDD RED→GREEN）：换目的地必须清掉上一次的概览数据，
    // 否则新目的地概览卡显示旧数字、开始按钮在算路途中就可用。
    func testSelectAnotherDestinationClearsStaleOverview() {
        let router = MockRouter(result: .success(.init(distanceMeters: 860, durationSeconds: 660)))
        let flow = ARWalkFlow(router: router)
        let first = Fixture.eastBank
        let second = Fixture.reedMarsh
        flow.select(first, from: .init(latitude: 1, longitude: 2))
        waitForOverview(in: flow)   // 乐观概览同步置位，lastOverview 靠异步回调——等它
        XCTAssertNotNil(flow.lastOverview, "第一次算路成功后有概览")
        flow.select(second, from: .init(latitude: 1, longitude: 2))
        XCTAssertNil(flow.lastOverview, "换目的地必须立即清掉旧概览（新数据由回调补）")
        waitForOverview(in: flow)
        waitForState(.overview(second), in: flow)
        XCTAssertEqual(flow.lastOverview?.distanceMeters, 860, "新目的地回调到达后显示新数字")
    }


    // 1128 真机排障：算路回调不触发（节点 type 缺省=POIID 是根因，已修）——
    // 防同类卡死：plan 无响应必须超时进 failed 态（可重试），不能永停「正在规划…」。
    func testPlanTimeoutEntersFailedState() {
        let flow = ARWalkFlow(router: NeverRespondingRouter(), planTimeout: 0.15)
        let dest = Fixture.eastBank
        flow.select(dest, from: .init(latitude: 1, longitude: 2))
        waitForState(.failed(dest), in: flow)
    }

    // 1128：出发点未就绪（定位未到）——挂起、**不发起算路**；定位迟迟不到则超时进
    // failed（可重试），不永停。此前无定位时兜底「成都中心」硬算，路线是错的。
    func testSelectAwaitingLocationDoesNotPlanAndTimesOut() {
        var calls = 0
        let router = CountingRouter { calls += 1 }
        let flow = ARWalkFlow(router: router, planTimeout: 0.15)
        let dest = Fixture.eastBank
        flow.selectAwaitingLocation(dest)
        waitForState(.overview(dest), in: flow)
        XCTAssertEqual(calls, 0, "定位未到不应发起算路")
        waitForState(.failed(dest), in: flow)
        XCTAssertEqual(calls, 0, "超时进 failed 也不该偷偷拿假出发点算路")
    }

    // 1128：定位到达后正常 select——挂起态的旧超时不得再把新算路改成 failed
    func testSelectAfterAwaitingLocationSupersedesPendingTimeout() {
        let router = MockRouter(result: .success(.init(distanceMeters: 860, durationSeconds: 660)))
        let flow = ARWalkFlow(router: router, planTimeout: 0.15)
        let dest = Fixture.eastBank
        flow.selectAwaitingLocation(dest)
        flow.select(dest, from: .init(latitude: 1, longitude: 2))   // 定位到了
        waitForOverview(in: flow)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))      // 越过旧超时点
        XCTAssertEqual(flow.state, .overview(dest), "旧挂起超时不得覆盖已成功的算路")
        XCTAssertEqual(flow.lastOverview?.distanceMeters, 860)
    }

    // 1128：换目的地回 idle——在途算路的晚到回调/超时不得再把状态改走
    func testResetCancelsInflightPlan() {
        let router = NeverRespondingRouter()
        let flow = ARWalkFlow(router: router, planTimeout: 0.15)
        let dest = Fixture.eastBank
        flow.select(dest, from: .init(latitude: 1, longitude: 2))
        flow.reset()
        XCTAssertEqual(flow.state, .idle)
        XCTAssertNil(flow.lastOverview)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(flow.state, .idle, "reset 后旧超时不得再把状态改成 failed")
    }

    // MARK: 算完即开始（1129：退出过导航后引擎已销毁，再点「开始」要先重算一次才能进导航）

    // 为进导航发起的算路：成功后读一次为真，读完即清
    func testSelectForStartIsTakenOnceAfterSuccess() {
        let router = MockRouter(result: .success(.init(distanceMeters: 860, durationSeconds: 660)))
        let flow = ARWalkFlow(router: router, planTimeout: 0)
        flow.selectForStart(Fixture.eastBank, from: .init(latitude: 1, longitude: 2))
        waitForOverview(in: flow)
        XCTAssertTrue(flow.takeStartWhenPlanned(), "为进导航发起的算路，成功后要让调用方接上导航")
        XCTAssertFalse(flow.takeStartWhenPlanned(), "只读一次")
    }

    // 为进导航发起的算路失败：作废——之后点「重试」成功只回概览，不自动进导航
    func testFailedStartPlanIsNotTakenAfterRetrySucceeds() {
        let router = ScriptedRouter(.failure(ARWalkRoutingError.routeFailed),
                                    .success(.init(distanceMeters: 860, durationSeconds: 660)))
        let flow = ARWalkFlow(router: router, planTimeout: 0)
        let dest = Fixture.eastBank
        flow.selectForStart(dest, from: .init(latitude: 1, longitude: 2))
        waitForState(.failed(dest), in: flow)
        flow.select(dest, from: .init(latitude: 1, longitude: 2))   // 错误卡上的「重试」
        waitForOverview(in: flow)
        XCTAssertFalse(flow.takeStartWhenPlanned(), "重试成功不得自动进导航")
    }

    // 重备期内改从搜索选了别的目的地：不是点「开始」发起的，算完不进导航
    func testPlainPickDuringStartPlanCancelsStart() {
        let router = MockRouter(result: .success(.init(distanceMeters: 860, durationSeconds: 660)))
        let flow = ARWalkFlow(router: router, planTimeout: 0)
        flow.selectForStart(Fixture.eastBank, from: .init(latitude: 1, longitude: 2))
        flow.select(Fixture.reedMarsh, from: .init(latitude: 1, longitude: 2))   // 搜索选点
        waitForOverview(in: flow)
        XCTAssertFalse(flow.takeStartWhenPlanned(), "换了目的地就作废，选完不能自己弹导航页")
    }

    // 挂起等定位：为进导航挂起的，定位到达后的续算仍是为进导航
    func testAwaitingLocationForStartKeepsStartThroughContinuation() {
        let router = MockRouter(result: .success(.init(distanceMeters: 860, durationSeconds: 660)))
        let flow = ARWalkFlow(router: router, planTimeout: 0.5)
        flow.selectAwaitingLocation(Fixture.eastBank, toStart: true)
        flow.resumeAwaitingLocation(from: .init(latitude: 1, longitude: 2))
        waitForOverview(in: flow)
        XCTAssertTrue(flow.takeStartWhenPlanned(), "等定位不该把「算完即开始」弄丢")
    }

    // 挂起期间改从搜索选点（普通挂起）：之前的「算完即开始」作废
    func testPlainAwaitingPickCancelsStart() {
        let router = MockRouter(result: .success(.init(distanceMeters: 860, durationSeconds: 660)))
        let flow = ARWalkFlow(router: router, planTimeout: 0.5)
        flow.selectAwaitingLocation(Fixture.eastBank, toStart: true)
        flow.selectAwaitingLocation(Fixture.reedMarsh)
        flow.resumeAwaitingLocation(from: .init(latitude: 1, longitude: 2))
        waitForOverview(in: flow)
        XCTAssertFalse(flow.takeStartWhenPlanned(), "换了目的地就作废")
    }

    // 为进导航挂起等定位、定位一直不来：超时作废
    func testAwaitingLocationForStartTimeoutCancelsStart() {
        let flow = ARWalkFlow(router: NeverRespondingRouter(), planTimeout: 0.15)
        let dest = Fixture.eastBank
        flow.selectAwaitingLocation(dest, toStart: true)
        waitForState(.failed(dest), in: flow)
        XCTAssertFalse(flow.takeStartWhenPlanned(), "超时进错误卡后不得再自动进导航")
    }

    // 「换一个目的地」：作废
    func testResetCancelsStart() {
        let flow = ARWalkFlow(router: NeverRespondingRouter(), planTimeout: 0)
        flow.selectForStart(Fixture.eastBank, from: .init(latitude: 1, longitude: 2))
        flow.reset()
        XCTAssertFalse(flow.takeStartWhenPlanned(), "回 idle 后不得再自动进导航")
    }

    // 没有挂起中的目的地时，续算入口不发起算路
    func testResumeWithoutAwaitingDoesNotPlan() {
        var calls = 0
        let flow = ARWalkFlow(router: CountingRouter { calls += 1 }, planTimeout: 0)
        flow.resumeAwaitingLocation(from: .init(latitude: 1, longitude: 2))
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(flow.state, .idle)
    }

    // MARK: 路线选择（1130：算路带回路线列表，概览卡胶囊切换，开始走选中的那条）

    // 算路带回全部路线、形状和引擎实际选中的那一条；默认选中第 0 条
    func testPlanStoresRoutesShapesAndReportedIndex() {
        let flow = ARWalkFlow(router: MultiRouteRouter(), planTimeout: 0)
        flow.select(Fixture.eastBank, from: .init(latitude: 1, longitude: 2))
        waitForOverview(in: flow)
        XCTAssertEqual(flow.routes, MultiRouteRouter.routes)
        XCTAssertEqual(flow.routeShapes, MultiRouteRouter.shapes)
        XCTAssertEqual(flow.selectedRouteIndex, 0)
        XCTAssertEqual(flow.lastOverview, MultiRouteRouter.routes[0].overview)
    }

    // 点另一条：带下标重算（真机实证：引擎算完一条后原地切换不回调，1130 U3），新结果整体落地
    func testSelectRouteSwitchesIndexAndOverview() {
        let router = MultiRouteRouter()
        let flow = ARWalkFlow(router: router, planTimeout: 0)
        flow.select(Fixture.eastBank, from: .init(latitude: 1, longitude: 2))
        waitForOverview(in: flow)
        flow.selectRoute(at: 2)
        waitForOverview(in: flow)
        XCTAssertEqual(router.selectingCalls.last, 2, "切换 = 带下标重算")
        XCTAssertEqual(flow.selectedRouteIndex, 2)
        XCTAssertEqual(flow.lastOverview, MultiRouteRouter.routes[2].overview)
        XCTAssertEqual(flow.routeShapes.count, MultiRouteRouter.shapes.count)
    }

    // 越界的、点当前选中项的：不惊动引擎
    func testSelectRouteIgnoresOutOfRangeAndCurrentIndex() {
        let router = MultiRouteRouter()
        let flow = ARWalkFlow(router: router, planTimeout: 0)
        flow.select(Fixture.eastBank, from: .init(latitude: 1, longitude: 2))
        waitForOverview(in: flow)
        let callsBefore = router.selectingCalls.count
        flow.selectRoute(at: 5)
        flow.selectRoute(at: 0)
        XCTAssertEqual(router.selectingCalls.count, callsBefore, "越界 / 重复点当前条不得发起重算")
        XCTAssertEqual(flow.selectedRouteIndex, 0)
    }

    // 算路还在途（概览没出）时点：不响应
    func testSelectRouteIsIgnoredWhilePlanning() {
        let router = MultiRouteRouter()
        router.holdsPlans = true
        let flow = ARWalkFlow(router: router, planTimeout: 0)
        flow.select(Fixture.eastBank, from: .init(latitude: 1, longitude: 2))
        XCTAssertFalse(flow.canSelectRoute, "概览没出之前不可选")
        let callsBefore = router.selectingCalls.count
        flow.selectRoute(at: 1)
        XCTAssertEqual(router.selectingCalls.count, callsBefore, "概览没出之前不可选")
    }

    // 只有一条路线：没有可选的
    func testSingleRouteHasNothingToSelect() {
        let flow = ARWalkFlow(router: MockRouter(result: .success(.init(distanceMeters: 860, durationSeconds: 660))),
                              planTimeout: 0)
        flow.select(Fixture.eastBank, from: .init(latitude: 1, longitude: 2))
        waitForOverview(in: flow)
        XCTAssertEqual(flow.routes.count, 1)
        XCTAssertFalse(flow.canSelectRoute)
        flow.selectRoute(at: 0)
        XCTAssertEqual(flow.selectedRouteIndex, 0)
        XCTAssertEqual(flow.lastOverview, WalkRouteOverview(distanceMeters: 860, durationSeconds: 660))
    }

    // 换目的地：旧路线立刻作废（新结果到了再说）
    func testNewDestinationClearsRoutesAtOnce() {
        let router = MultiRouteRouter()
        let flow = ARWalkFlow(router: router, planTimeout: 0)
        flow.select(Fixture.eastBank, from: .init(latitude: 1, longitude: 2))
        waitForOverview(in: flow)
        XCTAssertEqual(flow.routes.count, 3)
        router.holdsPlans = true
        flow.select(Fixture.reedMarsh, from: .init(latitude: 1, longitude: 2))
        XCTAssertTrue(flow.routes.isEmpty, "换了目的地，旧路线不能留着")
        XCTAssertTrue(flow.routeShapes.isEmpty, "旧路线的线不能留在图上")
    }

    // 同一目的地重算：旧路线留到新结果到达（地图不闪）
    func testReplanSameDestinationKeepsRoutesUntilResult() {
        let router = MultiRouteRouter()
        let flow = ARWalkFlow(router: router, planTimeout: 0)
        flow.select(Fixture.eastBank, from: .init(latitude: 1, longitude: 2))
        waitForOverview(in: flow)
        router.holdsPlans = true
        flow.select(Fixture.eastBank, from: .init(latitude: 1, longitude: 2))
        XCTAssertNil(flow.lastOverview, "重算在途：概览先清")
        XCTAssertEqual(flow.routes.count, 3, "同一目的地重算，旧路线留到新结果到达")
        XCTAssertEqual(flow.routeShapes.count, MultiRouteRouter.shapes.count)
    }

    // 点胶囊换到第 2 条后退出再点开始：重算带上选中项；条数不够时以引擎回报的为准
    func testSelectForStartCarriesSelectedIndexAndHonorsReportedIndex() {
        let router = MultiRouteRouter()
        let flow = ARWalkFlow(router: router, planTimeout: 0)
        flow.select(Fixture.eastBank, from: .init(latitude: 1, longitude: 2))
        waitForOverview(in: flow)
        flow.selectRoute(at: 2)
        waitForOverview(in: flow)
        XCTAssertEqual(flow.selectedRouteIndex, 2)

        router.reportedIndex = 1                                     // 这次只算出 2 条：引擎取了最后一条
        flow.selectForStart(Fixture.eastBank, from: .init(latitude: 1, longitude: 2))
        waitForOverview(in: flow)
        XCTAssertEqual(router.selectingCalls.last, 2, "重算要带上用户选的那条")
        XCTAssertEqual(flow.selectedRouteIndex, 1, "以引擎实际算好的为准")
        XCTAssertEqual(flow.lastOverview, MultiRouteRouter.routes[1].overview)
    }

    // 「换一个目的地」：路线一并清空
    func testResetClearsRoutes() {
        let flow = ARWalkFlow(router: MultiRouteRouter(), planTimeout: 0)
        flow.select(Fixture.eastBank, from: .init(latitude: 1, longitude: 2))
        waitForOverview(in: flow)
        flow.reset()
        XCTAssertTrue(flow.routes.isEmpty)
        XCTAssertTrue(flow.routeShapes.isEmpty)
        XCTAssertEqual(flow.selectedRouteIndex, 0)
    }

    // 胶囊标签只写事实：第 0 条「推荐」；其余比别的都短叫「距离短」、红绿灯比别的都少叫「红绿灯少」，
    // 都不占叫「路线 N」
    func testLabelsStateFactsOnly() {
        let routes = MultiRouteRouter.routes
        XCTAssertEqual(WalkRouteLabels.label(for: 0, in: routes), "推荐")
        XCTAssertEqual(WalkRouteLabels.label(for: 1, in: routes), "距离短")
        XCTAssertEqual(WalkRouteLabels.label(for: 2, in: routes), "红绿灯少")

        let plain = [WalkRoute(distanceMeters: 800, durationSeconds: 600, trafficLights: 2),
                     WalkRoute(distanceMeters: 800, durationSeconds: 610, trafficLights: 2),
                     WalkRoute(distanceMeters: 800, durationSeconds: 620, trafficLights: 2)]
        XCTAssertEqual(WalkRouteLabels.label(for: 1, in: plain), "路线 2")
        XCTAssertEqual(WalkRouteLabels.label(for: 2, in: plain), "路线 3")
        XCTAssertEqual(WalkRouteLabels.label(for: 0, in: Array(routes.prefix(1))), "推荐")
        XCTAssertEqual(WalkRouteLabels.label(for: 3, in: routes), "")
    }

    // 并列最短的不叫「距离短」
    func testLabelsTieDoesNotClaimSuperiority() {
        let routes = [WalkRoute(distanceMeters: 800, durationSeconds: 600, trafficLights: 2),
                      WalkRoute(distanceMeters: 800, durationSeconds: 660, trafficLights: 1)]
        XCTAssertEqual(WalkRouteLabels.label(for: 1, in: routes), "红绿灯少")
    }

    // 挂起等定位时换了目的地：旧路线的线要立刻撤（与 select 同一口径；评审 M-6）
    func testAwaitingNewDestinationClearsRoutes() {
        let router = MultiRouteRouter()
        let flow = ARWalkFlow(router: router, planTimeout: 0)
        flow.select(Fixture.eastBank, from: .init(latitude: 1, longitude: 2))
        waitForOverview(in: flow)
        router.holdsPlans = true
        flow.selectAwaitingLocation(Fixture.reedMarsh)
        XCTAssertTrue(flow.routes.isEmpty, "换了目的地，旧路线不能留着")
        XCTAssertTrue(flow.routeShapes.isEmpty, "旧路线的线不能留在图上")
    }

    // MARK: 辅助

    /// 等待条件成立（主 runloop 轮询 ≤2s）；调用方自己断言最终状态
    private func waitUntil(_ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(2)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    /// 等待异步算路回调落地（lastOverview 非空；主 runloop 轮询 ≤2s）
    private func waitForOverview(in flow: ARWalkFlow) {
        let deadline = Date().addingTimeInterval(2)
        while flow.lastOverview == nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    /// 等待异步回调驱动状态到位（主 runloop 轮询 ≤2s）
    private func waitForState(_ expected: ARWalkFlow.State, in flow: ARWalkFlow) {
        let deadline = Date().addingTimeInterval(2)
        while flow.state != expected, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(flow.state, expected)
    }
}

private final class MockRouter: WalkRouting {
    let result: Result<WalkRouteOverview, Error>
    var receivedFrom: CLLocationCoordinate2D?
    var receivedTo: CLLocationCoordinate2D?
    init(result: Result<WalkRouteOverview, Error>) { self.result = result }
    func plan(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D, selecting: Int,
              completion: @escaping (Result<WalkRoutePlan, Error>) -> Void) {
        receivedFrom = from; receivedTo = to
        DispatchQueue.main.async { completion(asSingleRoutePlan(self.result)) }
    }
}

private final class CountingRouter: WalkRouting {
    let onPlan: () -> Void
    init(onPlan: @escaping () -> Void) { self.onPlan = onPlan }
    func plan(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D, selecting: Int,
              completion: @escaping (Result<WalkRoutePlan, Error>) -> Void) {
        onPlan()
        completion(.failure(ARWalkRoutingError.unavailable))
    }
}

/// 只发起、永不回调的算路桩（超时路径专用）
private final class NeverRespondingRouter: WalkRouting {
    func plan(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D, selecting: Int,
              completion: @escaping (Result<WalkRoutePlan, Error>) -> Void) {
        _ = completion   // 故意不调用——模拟 SDK 回调丢失
    }
}

/// 按顺序吐结果的算路桩（吐完以后一直吐最后一个）
private final class ScriptedRouter: WalkRouting {
    private var results: [Result<WalkRouteOverview, Error>]

    init(_ results: Result<WalkRouteOverview, Error>...) { self.results = results }

    func plan(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D, selecting: Int,
              completion: @escaping (Result<WalkRoutePlan, Error>) -> Void) {
        let result = results.count > 1 ? results.removeFirst() : results[0]
        DispatchQueue.main.async { completion(asSingleRoutePlan(result)) }
    }
}

/// 三条路线的桩（1130 路线选择）：记下每次算路的 `selecting`。
private final class MultiRouteRouter: WalkRouting {
    static let routes = [
        WalkRoute(distanceMeters: 800, durationSeconds: 600, trafficLights: 2),
        WalkRoute(distanceMeters: 700, durationSeconds: 720, trafficLights: 3),
        WalkRoute(distanceMeters: 900, durationSeconds: 540, trafficLights: 1),
    ]
    static let shapes = [
        WalkRouteShape(index: 0, coordinates: [.init(latitude: 1, longitude: 2), .init(latitude: 3, longitude: 4)]),
        WalkRouteShape(index: 1, coordinates: [.init(latitude: 1, longitude: 2), .init(latitude: 3, longitude: 5)]),
    ]
    var selectingCalls: [Int] = []
    /// 真 = 算路只记 `selecting`、不回调（在途）
    var holdsPlans = false
    /// 算路回报的选中序号；nil = 与请求的一致
    var reportedIndex: Int?

    func plan(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D, selecting: Int,
              completion: @escaping (Result<WalkRoutePlan, Error>) -> Void) {
        selectingCalls.append(selecting)
        guard !holdsPlans else { return }
        let requested = min(max(selecting, 0), Self.routes.count - 1)
        completion(.success(WalkRoutePlan(routes: Self.routes, shapes: Self.shapes,
                                          selectedIndex: reportedIndex ?? requested)))
    }

}

/// 单路线结果 → 只有一条路线的算路结果（旧用例的桩沿用单路线口径）
private func asSingleRoutePlan(_ result: Result<WalkRouteOverview, Error>) -> Result<WalkRoutePlan, Error> {
    result.map { WalkRoutePlan(routes: [WalkRoute(distanceMeters: $0.distanceMeters,
                                                  durationSeconds: $0.durationSeconds, trafficLights: 0)]) }
}
