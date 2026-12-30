import Foundation

// MARK: - 轨迹页地图相机指令（Task 48 收尾修复 C-1；原型 child.html:637–640 的
// data-camera="in" / "out" / "current" 三钮：放大地图 / 缩小地图 / 回到家人最新位置；
// V4.12.5 T 组 T17 追加：停留聚焦单点 / 移动段包络起终）

/// 相机指令种类（纯逻辑，Capabilities.MapCameraRequest 经协议携带）
public enum MapCameraAction: Equatable {
    /// 放大地图（缩放级别 +1）
    case zoomIn
    /// 缩小地图（缩放级别 −1）
    case zoomOut
    /// 回到家人最新位置（只回中，不改缩放）
    case recenter
    /// 聚焦单点（停留行：V4.12.5 T17「选中停留聚焦单点」；放大到街道级）
    case focus(lat: Double, lng: Double)
    /// 包络一组点（移动行：V4.12.5 T17「显示起终并高亮路段」）
    case fit(points: [TrackCameraPoint])
}

/// 相机包络用的纯坐标（GuardianCore 不依赖 Capabilities.MapCoordinate）
public struct TrackCameraPoint: Equatable {
    public let lat: Double
    public let lng: Double

    public init(lat: Double, lng: Double) {
        self.lat = lat
        self.lng = lng
    }
}

/// 相机指令状态：id 单调递增、0 = 无指令——复刻 AMapMapConfig.centerToken
/// 「token 变化才执行」的口径（AMapMapView.swift:38–44），协调器只认 id 变化，
/// 同值重复渲染不重复执行。页面持 @State，按钮动作经 perform(_:) 追加指令。
public struct TrackCameraState: Equatable {
    /// 已发出的指令序号（0 = 尚无指令；每次 perform +1）
    public private(set) var id: Int = 0
    /// 最近一次指令（nil = 无指令）
    public private(set) var action: MapCameraAction?

    public init() {}

    public mutating func perform(_ action: MapCameraAction) {
        id += 1
        self.action = action
    }
}
