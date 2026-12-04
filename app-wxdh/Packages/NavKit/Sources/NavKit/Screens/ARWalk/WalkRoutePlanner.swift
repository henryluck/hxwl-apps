import Foundation
import CoreLocation
import Capabilities

#if canImport(BaiduMapKit)
import BaiduMapKit
#endif

// MARK: - 步行算路实现（1118 Task 5）
//
// 设备：转给 WalkNaviEngine——官方流程要求「先 initNaviEngine 成功、再算路」；回调
// onRoutePlanResult 不带 result 载荷，路线信息经 manager 现取（见 WalkNaviEngine 注释）。
// sim：UnavailableWalkRouter（sim 分片无 DUI/bx 实现）。
// 两边入参一律 GCJ-02（调用方负责转换）。

#if !targetEnvironment(simulator) && canImport(BaiduMapKit)

/// 设备侧算路：薄适配层
final class BMKWalkRouter: WalkRouting {
    func plan(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D, selecting: Int,
              completion: @escaping (Result<WalkRoutePlan, Error>) -> Void) {
        WalkNaviEngine.shared.plan(from: from, to: to, selecting: selecting, completion: completion)
    }
}

#else

/// sim 降级算路（引擎不可用——AR 视觉/诱导属真机能力，设计 §5.2）
struct UnavailableWalkRouter: WalkRouting {
    func plan(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D, selecting: Int,
              completion: @escaping (Result<WalkRoutePlan, Error>) -> Void) {
        completion(.failure(ARWalkRoutingError.unavailable))
    }
}

#endif

enum WalkRouterFactory {
    /// 设备 BMK / sim 不可用（编译期分片）；UITest 会员态注入成功 stub
    /// （评审 F8：概览→诱导降级卡在 sim 上可达的唯一路径）
    static func make() -> WalkRouting {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uitest-arwalk-member") {
            return UITestStubRouter()
        }
        #endif
        #if !targetEnvironment(simulator) && canImport(BaiduMapKit)
        return BMKWalkRouter()
        #else
        return UnavailableWalkRouter()
        #endif
    }
}

/// UITest 成功 stub：三条路线（1130 路线选择——概览卡出胶囊、切换可验；原单路线口径的第 0 条不变）。
/// 标签依次是「推荐」「距离短」「红绿灯少」。
struct UITestStubRouter: WalkRouting {
    static let routes = [
        WalkRoute(distanceMeters: 800, durationSeconds: 600, trafficLights: 2),
        WalkRoute(distanceMeters: 700, durationSeconds: 720, trafficLights: 3),
        WalkRoute(distanceMeters: 900, durationSeconds: 540, trafficLights: 1),
    ]

    func plan(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D, selecting: Int,
              completion: @escaping (Result<WalkRoutePlan, Error>) -> Void) {
        let index = min(max(selecting, 0), Self.routes.count - 1)
        completion(.success(WalkRoutePlan(routes: Self.routes, selectedIndex: index)))
    }
}
