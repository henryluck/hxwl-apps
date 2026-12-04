import CoreLocation
import Foundation

// MARK: - AR 步行导航路线选择（1130）：路线数据与胶囊标签
//
// 百度多路线是两段式：先算出路线列表，用户选一条，引擎再算一次这一条才能开始导航。
// 这里只放与 SDK 无关的数据和纯函数（FactoryCoreTests 能直接测）；两段式流程收在
// NavFieldKit 的 WalkNaviEngine，状态机在 ARWalkFlow。

/// 一条路线的摘要（概览卡与胶囊的数据）
public struct WalkRoute: Equatable {
    public let distanceMeters: Int
    public let durationSeconds: Int
    /// 途经红绿灯个数
    public let trafficLights: Int

    public init(distanceMeters: Int, durationSeconds: Int, trafficLights: Int) {
        self.distanceMeters = distanceMeters
        self.durationSeconds = durationSeconds
        self.trafficLights = trafficLights
    }

    public var overview: WalkRouteOverview {
        WalkRouteOverview(distanceMeters: distanceMeters, durationSeconds: durationSeconds)
    }
}

/// 画线用：第 `index` 条路线的坐标。坐标口径 GCJ-02（SDK 全局口径），直传给地图。
public struct WalkRouteShape: Equatable {
    public let index: Int
    public let coordinates: [CLLocationCoordinate2D]

    public init(index: Int, coordinates: [CLLocationCoordinate2D]) {
        self.index = index
        self.coordinates = coordinates
    }

    public static func == (lhs: WalkRouteShape, rhs: WalkRouteShape) -> Bool {
        lhs.index == rhs.index && lhs.coordinates.count == rhs.coordinates.count
            && zip(lhs.coordinates, rhs.coordinates).allSatisfy {
                $0.latitude == $1.latitude && $0.longitude == $1.longitude
            }
    }
}

/// 一次算路的结果：全部路线 + 形状 + 引擎实际算好的那一条
public struct WalkRoutePlan {
    public let routes: [WalkRoute]
    public let shapes: [WalkRouteShape]
    /// 引擎实际算好的那一条：等于请求的 `selecting`；算出的条数不够时引擎取最后一条，并在此如实回报
    public let selectedIndex: Int

    public init(routes: [WalkRoute], shapes: [WalkRouteShape] = [], selectedIndex: Int = 0) {
        self.routes = routes
        self.shapes = shapes
        self.selectedIndex = selectedIndex
    }

    public var selectedRoute: WalkRoute? {
        routes.indices.contains(selectedIndex) ? routes[selectedIndex] : routes.first
    }
}

/// 胶囊第一行的标签。只写事实，不编造。
public enum WalkRouteLabels {
    /// 第 0 条恒为「推荐」（SDK 给的顺序）；其余各条依次判断：比其它所有路线都短 →「距离短」，
    /// 否则红绿灯比其它所有路线都少 →「红绿灯少」，都不占 →「路线 N」（N 从 1 数）。
    /// 并列的不算「更短 / 更少」。越界返回空串。
    public static func label(for index: Int, in routes: [WalkRoute]) -> String {
        guard routes.indices.contains(index) else { return "" }
        if index == 0 { return "推荐" }
        let mine = routes[index]
        let others = routes.enumerated().filter { $0.offset != index }.map(\.element)
        if let shortest = others.map(\.distanceMeters).min(), mine.distanceMeters < shortest {
            return "距离短"
        }
        if let fewest = others.map(\.trafficLights).min(), mine.trafficLights < fewest {
            return "红绿灯少"
        }
        return "路线 \(index + 1)"
    }
}
