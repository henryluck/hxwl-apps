import Foundation
import CoreLocation

// MARK: - AR 步行导航会员流程纯逻辑（1118 Task 5）
//
// 状态机与算路协议在 Capabilities（可单测）；BMK 真实算路在 NavFieldKit 的
// WalkRoutePlanner 以 `#if !targetEnvironment(simulator)` 门接入（台账 Ruling：
// sim 分片无 DUI/bx 实现，任何 BMK 符号引用都会炸链接）。坐标口径：SDK 全局
// GCJ02（Task 2 Ruling），**无逐点转换**——直传即契约。

/// 算路结果概览（概览卡数据）
public struct WalkRouteOverview: Equatable {
    public let distanceMeters: Int
    public let durationSeconds: Int
    public init(distanceMeters: Int, durationSeconds: Int) {
        self.distanceMeters = distanceMeters
        self.durationSeconds = durationSeconds
    }
}

/// 目的地（1129 起只来自搜索选点；坐标口径 GCJ-02，由选点方负责转换）
public struct WalkDestination: Equatable {
    public let name: String
    public let coordinate: CLLocationCoordinate2D
    public init(name: String, coordinate: CLLocationCoordinate2D) {
        self.name = name
        self.coordinate = coordinate
    }
    public static func == (l: WalkDestination, r: WalkDestination) -> Bool { l.name == r.name }
}

/// 算路门面协议（NavFieldKit 设备实现 / sim 不可用实现 / 测试 mock）
public protocol WalkRouting {
    /// 算路。回调时引擎**已经算好** `selecting` 那一条，调用方可以直接开始导航；
    /// 算出的条数不够时引擎取最后一条，并在 `WalkRoutePlan.selectedIndex` 里如实回报。
    func plan(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D, selecting: Int,
              completion: @escaping (Result<WalkRoutePlan, Error>) -> Void)
}

public enum ARWalkRoutingError: Error, Equatable {
    /// sim/引擎不可用（降级文案口径）
    case unavailable
    /// SDK 算路失败（网络/无路）
    case routeFailed
}

/// 会员流程状态机：idle → (选点) overview / failed；retry 重发。
/// 另带一条「算完即开始」的意图（`startWhenPlanned`）：退出过导航后点「开始」要先重算一次，
/// 算完自动进导航；换了目的地、失败、超时都作废。
@MainActor
public final class ARWalkFlow: ObservableObject {
    public enum State: Equatable {
        case idle
        case overview(WalkDestination)
        case failed(WalkDestination)
    }

    @Published public private(set) var state: State = .idle
    /// 选中那条路线的距离时长（概览卡用；failed 时保留上次或 nil）
    @Published public private(set) var lastOverview: WalkRouteOverview?
    /// 这次算出的全部路线（1130 路线选择）；换目的地或回 idle 时清空
    @Published public private(set) var routes: [WalkRoute] = []
    /// 路线形状（地图画线用），与 `routes` 同生同灭
    @Published public private(set) var routeShapes: [WalkRouteShape] = []
    /// 选中的是第几条——引擎实际算好的那一条
    @Published public private(set) var selectedRouteIndex = 0
    private let router: WalkRouting
    private var from: CLLocationCoordinate2D?

    /// 现在能不能点胶囊：概览已出（算路不在途）、不在重备引擎，并且不止一条路线
    public var canSelectRoute: Bool {
        lastOverview != nil && !startWhenPlanned && routes.count > 1
    }

    /// 算路无响应超时（秒）：SDK 回调丢失时兜底进 failed 态（1128 真机卡死排障）。
    /// 注入 0 关闭超时（UITest stub 秒回场景不需要）。默认 12s（算路网络常规上界）。
    public var planTimeout: TimeInterval

    public init(router: WalkRouting, planTimeout: TimeInterval = 12) {
        self.router = router
        self.planTimeout = planTimeout
    }

    public func select(_ destination: WalkDestination, from: CLLocationCoordinate2D) {
        awaiting = nil
        startWhenPlanned = false          // 普通选点（搜索 / 重试）不是点「开始」发起的
        plan(destination, from: from)
    }

    /// 为进导航算一次（1129）：退出过导航后点「开始」，引擎已销毁，而百度要求「初始化 + 算路
    /// 成功」才能开始。算路成功后调用方 `takeStartWhenPlanned()` 读到真就接着开始导航。
    public func selectForStart(_ destination: WalkDestination, from: CLLocationCoordinate2D) {
        awaiting = nil
        startWhenPlanned = true
        plan(destination, from: from)
    }

    /// 出发点尚未就绪（定位未到）：先进概览态挂起、**不发起算路**——此前无定位时拿
    /// 「成都中心」硬当出发点，算出来的是一条假路线。定位到达后调用方再
    /// `resumeAwaitingLocation(from:)`；迟迟不到同样超时进 failed（可重试），不永停。
    /// - `toStart`：这次挂起是为了进导航（定位到达后的续算沿用，见 `resumeAwaitingLocation`）
    public func selectAwaitingLocation(_ destination: WalkDestination, toStart: Bool = false) {
        if destinationInState != destination { clearRoutes() }   // 换目的地：旧路线立刻作废
        awaiting = destination
        startWhenPlanned = toStart
        from = nil
        lastOverview = nil
        state = .overview(destination)
        planGeneration += 1
        guard planTimeout > 0 else { return }
        scheduleTimeout(after: planTimeout, destination: destination, generation: planGeneration)
    }

    /// 挂起中等到了定位：对着挂起的目的地续算，沿用挂起时记下的「算完即开始」。
    /// 没有挂起中的目的地就什么都不做。
    public func resumeAwaitingLocation(from: CLLocationCoordinate2D) {
        guard let destination = awaiting else { return }
        awaiting = nil
        plan(destination, from: from)
    }

    /// 回 idle（换目的地）：在途算路的晚到回调/超时一并作废。
    public func reset() {
        planGeneration += 1
        cancelPlanTimeout()
        awaiting = nil
        startWhenPlanned = false
        from = nil
        lastOverview = nil
        clearRoutes()
        state = .idle
    }

    /// 点胶囊切到第 `index` 条路线。**带下标重算**——真机实证（1130 U3）：引擎算完一条路线后
    /// 原地再调 naviCalcRoute 不回调（引擎停在导航态），切换只能走重算，真机约 0.35 秒。
    /// 算路在途、重备引擎期间，以及越界或点的就是当前这条：不响应。
    public func selectRoute(at index: Int) {
        guard canSelectRoute, routes.indices.contains(index), index != selectedRouteIndex,
              let destination = destinationInState, let origin = from else { return }
        plan(destination, from: origin, forcedSelecting: index)
    }

    /// 算路成功后读一次：真 = 这次算路是为了进导航，调用方接着开始导航。读完即清。
    public func takeStartWhenPlanned() -> Bool {
        defer { startWhenPlanned = false }
        return startWhenPlanned
    }

    /// 发起算路（各入口共用）。不动「算完即开始」——由入口决定、由失败 / 超时作废。
    /// `forcedSelecting`：切换路线失败转重算时带上用户点的那条（评审 I-1）；nil = 按入口默认。
    private func plan(_ destination: WalkDestination, from origin: CLLocationCoordinate2D,
                      forcedSelecting: Int? = nil) {
        if destinationInState != destination { clearRoutes() }   // 换目的地：旧路线立刻作废
        self.from = origin
        lastOverview = nil               // 评审 M：换目的地先清旧概览（新数字由回调补，防旧值残留）
        state = .overview(destination)   // 乐观概览（距离时长由回调补）
        planGeneration += 1              // 旧 plan 的回调/超时作废（新选择优先）
        let generation = planGeneration
        // 退出后再点开始的重算带上用户选的那条；普通算路从第 0 条（推荐）起
        let selecting = forcedSelecting ?? (startWhenPlanned ? selectedRouteIndex : 0)
        if planTimeout > 0 {
            scheduleTimeout(after: planTimeout, destination: destination, generation: generation)
        }
        router.plan(from: origin, to: destination.coordinate, selecting: selecting) { [weak self] result in
            Task { @MainActor in
                guard let self, self.planGeneration == generation else { return }   // 过期回调丢弃
                self.cancelPlanTimeout()
                switch result {
                case .success(let planResult):
                    guard planResult.selectedRoute != nil else {      // 一条都没算出来 = 失败
                        self.fail(destination)
                        return
                    }
                    self.apply(planResult)
                    self.state = .overview(destination)
                case .failure:
                    self.fail(destination)
                }
            }
        }
    }

    /// 算路成功落地：全部路线、形状，以及引擎实际算好的那一条
    private func apply(_ result: WalkRoutePlan) {
        let index = result.routes.indices.contains(result.selectedIndex) ? result.selectedIndex : 0
        routes = result.routes
        routeShapes = result.shapes
        selectedRouteIndex = index
        lastOverview = result.routes[index].overview
    }

    /// 清掉路线（换目的地 / 回 idle）
    private func clearRoutes() {
        routes = []
        routeShapes = []
        selectedRouteIndex = 0
    }

    /// 状态里的目的地（idle 为 nil）
    private var destinationInState: WalkDestination? {
        switch state {
        case .overview(let destination), .failed(let destination): return destination
        case .idle: return nil
        }
    }

    private func fail(_ destination: WalkDestination) {
        startWhenPlanned = false          // 没算成就不进导航（之后点「重试」成功也不进）
        state = .failed(destination)
    }

    // MARK: 算路超时兜底（1128）

    private var planGeneration = 0
    private var planTimeoutTask: Task<Void, Never>?

    /// 「算完即开始」（1129）：这次算路是为了直接进导航。只有 `selectForStart` 和
    /// `selectAwaitingLocation(_:toStart: true)` 会置起；其它任何算路入口、失败、超时、回 idle
    /// 都作废它。算路成功后由 `takeStartWhenPlanned()` 读一次。发布出来是给视图画「正在启动导航…」。
    @Published public private(set) var startWhenPlanned = false
    /// 挂起等定位的目的地（定位到达后 `resumeAwaitingLocation` 对它续算）
    private var awaiting: WalkDestination?

    private func scheduleTimeout(after seconds: TimeInterval, destination: WalkDestination, generation: Int) {
        cancelPlanTimeout()
        planTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.planGeneration == generation else { return }   // 已换目的地
                guard case .overview = self.state else { return }                    // 已有结论
                self.cancelPlanTimeout()
                self.fail(destination)   // 回调丢失 → 可重试错误态（不再永停规划中）
            }
        }
    }

    private func cancelPlanTimeout() {
        planTimeoutTask?.cancel()
        planTimeoutTask = nil
    }

    public func retry() {
        // 评审 F3 修复：错误卡是重试的唯一真实入口——failed 态必须可重试
        // （overview 态保留：乐观概览中重算）
        let dest: WalkDestination?
        switch state {
        case .overview(let d): dest = d
        case .failed(let d): dest = d
        case .idle: dest = nil
        }
        guard let d = dest, let from else { return }
        select(d, from: from)
    }
}
