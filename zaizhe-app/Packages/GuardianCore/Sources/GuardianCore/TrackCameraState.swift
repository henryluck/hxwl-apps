import Foundation

// MARK: - 轨迹页地图相机指令（Task 48 收尾修复 C-1；原型 child.html:637–640 的
// data-camera="in" / "out" / "current" 三钮：放大地图 / 缩小地图 / 回到家人最新位置）

/// 相机指令种类（原型三钮；纯逻辑，Capabilities.MapCameraRequest 经协议携带）
public enum MapCameraAction: Equatable {
    /// 放大地图（缩放级别 +1）
    case zoomIn
    /// 缩小地图（缩放级别 −1）
    case zoomOut
    /// 回到家人最新位置（只回中，不改缩放）
    case recenter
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
