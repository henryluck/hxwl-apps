import Foundation

// MARK: - 位置上报节奏（Task 37；spec §5.6）
//
// 上报节奏判定（纯函数；CLLocationManager 只负责采样，入队与否全部在这里裁决）：
//   - 首个点必报（服务端首个点只记围栏状态）；
//   - 静止心跳：距上个入队点 ≥ 5 分钟必报（保证「刚刚更新」的鲜度）；
//   - 跳点过滤：折算速度 > maxPlausibleSpeedMps 的样本视为 GPS 飞点，不入队；
//   - 移动：位移 ≥ max(25 米, 两点精度之和) 立即报（25 米与 CLLocationManager.distanceFilter
//     同值，双保险）；
//   - 其余采样丢弃——单成员单日上限 2000 点（服务端 MAX_POINTS_PER_DAY）。
//
// 位移门槛为什么要叠加精度（2026-12-26 生产回归「轨迹太密」）：
//   kCLLocationAccuracyNearestTenMeters 下真机精度常在 20~50 m，静止时坐标会漂 20~30 m。
//   若只按 25 米门槛放行，静止一小时能刷出上百个「移动」点——生产库实测 11.8 小时 373 点、
//   61% 相邻间隔 < 60 秒，间隔 < 10 秒的点对里 96 对标 moving 而中位位移仅 28 m。
//   把误差量级算进门槛后，这些抖动在入队前就被挡掉，不再污染服务端轨迹投影。

/// 上报节奏判定与入队前过滤。
public enum LocationCadence {

    /// 静止心跳间隔（spec §5.6「静止时每 5 分钟上报一次心跳点」）
    public static let heartbeatMillis: Int64 = 5 * 60_000

    /// 移动上报的位移门槛（spec §5.6「距离过滤 25 米」；CLLocationManager.distanceFilter 同值）
    public static let movingDistanceMeters: Double = 25

    /// 移动中最短上报间隔（12.28 表 row 61「今日轨迹还是比较密」）：位移门槛达标后仍要
    /// 满足此间隔才入队——此前乘车/骑车时系统每秒给一个点、位移轻松超门槛，一次出行能
    /// 刷出上百个点（轨迹糊成一片、行程列表密密麻麻）。15 秒在 60 km/h 下约 250 米一个点，
    /// 步行（1.4 m/s）仍由 25 米位移门槛主导；围栏即时样本（isImmediate）不受此限。
    public static let movingMinIntervalMillis: Int64 = 15_000

    /// 合理速度上限（米/秒，≈ 150 km/h）：超过视为 GPS 飞点。城市出行（含高架/高速乘车）
    /// 不会超过此值；定位瞬断重连时系统偶发吐出跨越数公里的点，靠这道闸挡住。
    public static let maxPlausibleSpeedMps: Double = 41.7

    /// 单点有效性过滤（入队前）：坐标有限且在合法域、精度 ≥ 0。
    /// 负精度（CLLocation.horizontalAccuracy < 0）= 定位无效，直接丢弃。
    public static func isValidSample(lat: Double, lng: Double, acc: Double) -> Bool {
        guard lat.isFinite, lng.isFinite, acc.isFinite else { return false }
        guard lat >= -90, lat <= 90, lng >= -180, lng <= 180 else { return false }
        return acc >= 0
    }

    /// 位移门槛：25 米与「两点精度之和」取大者。
    /// 精度 20~50 m 时 25 米门槛挡不住定位抖动，必须把误差量级算进去。
    public static func movingThresholdMeters(previousAcc: Double, sampleAcc: Double) -> Double {
        max(movingDistanceMeters, previousAcc + sampleAcc)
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
        if isImplausibleJump(sample: sample, previous: previous) { return false }
        if sample.ts - previous.ts >= heartbeatMillis { return true }
        let distance = GeoMath.distanceMeters(aLat: previous.lat, aLng: previous.lng,
                                              bLat: sample.lat, bLng: sample.lng)
        guard distance >= movingThresholdMeters(previousAcc: previous.acc, sampleAcc: sample.acc) else {
            return false
        }
        // 移动中也按最短间隔节流（row 61）：乘车/骑车时每秒采样会让轨迹过密
        return sample.ts - previous.ts >= movingMinIntervalMillis
    }

    /// GPS 飞点判定：两点折算速度超过 maxPlausibleSpeedMps。时间间隔 ≤ 0 时不判为飞点
    /// （同毫秒重复点交给后面的距离门槛处理，避免除零）。
    public static func isImplausibleJump(sample: TrackPoint, previous: TrackPoint) -> Bool {
        let dt = Double(sample.ts - previous.ts) / 1000
        guard dt > 0 else { return false }
        let distance = GeoMath.distanceMeters(aLat: previous.lat, aLng: previous.lng,
                                              bLat: sample.lat, bLng: sample.lng)
        return distance / dt > maxPlausibleSpeedMps
    }
}
