import Foundation

// MARK: - 位置上报节奏（Task 37；spec §5.6）
//
// 上报节奏判定（纯函数；CLLocationManager 只负责采样，入队与否全部在这里裁决）：
//   - 首个点必报（服务端首个点只记围栏状态）；
//   - 静止心跳：距上个入队点 ≥ 5 分钟必报（保证「刚刚更新」的鲜度）；
//   - 移动：位移 ≥ 25 米立即报（与 CLLocationManager.distanceFilter 同值，双保险）；
//   - 其余采样（GPS 抖动 < 25 米且不足 5 分钟）丢弃——单成员单日上限 2000 点
//     （服务端 MAX_POINTS_PER_DAY），按 25 米/5 分钟口径移动一天最多约千余点。

/// 上报节奏判定与入队前过滤。
public enum LocationCadence {

    /// 静止心跳间隔（spec §5.6「静止时每 5 分钟上报一次心跳点」）
    public static let heartbeatMillis: Int64 = 5 * 60_000

    /// 移动上报的位移门槛（spec §5.6「距离过滤 25 米」；CLLocationManager.distanceFilter 同值）
    public static let movingDistanceMeters: Double = 25

    /// 单点有效性过滤（入队前）：坐标有限且在合法域、精度 ≥ 0。
    /// 负精度（CLLocation.horizontalAccuracy < 0）= 定位无效，直接丢弃。
    public static func isValidSample(lat: Double, lng: Double, acc: Double) -> Bool {
        guard lat.isFinite, lng.isFinite, acc.isFinite else { return false }
        guard lat >= -90, lat <= 90, lng >= -180, lng <= 180 else { return false }
        return acc >= 0
    }

    /// 上报节奏判定：`sample` 是否应入队（`previous` = 上一个已入队的点，nil = 本会话首个点）。
    /// 判定用采样点自带时间戳（GPS 时间），与设备当前时间无关。
    /// - Parameter isImmediate: 围栏进出的即时样本（spec §5.6「进出边界时立即取一次位置上报」，
    ///   R-rt-13）传 true——跳过距离 / 时间门槛，有效性只由调用方的 `isValidSample` 把关；
    ///   入队后同样成为下一个点的 `previous`，避免紧随其后的常规点重复上报。心跳样本仍走完整裁决。
    public static func shouldEnqueue(sample: TrackPoint, previous: TrackPoint?,
                                     isImmediate: Bool = false) -> Bool {
        if isImmediate { return true }
        guard let previous else { return true }
        if sample.ts - previous.ts >= heartbeatMillis { return true }
        let distance = GeoMath.distanceMeters(aLat: previous.lat, aLng: previous.lng,
                                              bLat: sample.lat, bLng: sample.lng)
        return distance >= movingDistanceMeters
    }
}
