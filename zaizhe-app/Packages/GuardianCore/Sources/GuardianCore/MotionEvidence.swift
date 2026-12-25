import Foundation

// MARK: - 运动证据裁决（V4.12.3 今日轨迹专项）
//
// 家长端每个定位点附带「moving / quiet」证据，服务端据此判相邻点关系（trajectory.project），
// 不再单靠坐标位移推断——交付包明确「不能仅由坐标推断活动」。
//
// 两路信号（按可信度从高到低）：
//   1. CMMotionActivity：系统基于加速度计 + GPS 的活动识别，walking/running/cycling/
//      automotive → moving；stationary → quiet。只在 confidence ≥ medium 时采用，
//      且只看「与定位时刻最近 30 秒内」的采样，避免用几分钟前的旧结论给现在的点贴标签。
//   2. CLLocation.speed：有效（≥ 0）且 speed ≥ walkingSpeedMps（≈ 1 m/s，慢走约 1.1–1.3）
//      → moving；speed 有效且 < stillSpeedMps（≈ 0.4）→ quiet。
//   3. 两路都拿不到（无权限 / 无活动回调 / speed = -1）→ nil（无法判定，服务端按 unknown）。
// 两路冲突时以 CMMotionActivity 为准（加速度计比瞬时速度更稳；等红灯时 speed=0 但仍在出行）。
// 阈值参考交付包 TR04「真实移动优先」：宁可把慢走判成 moving，不要把真实移动判成静止。

/// 运动证据裁决（纯函数，LocationService 只负责采集）
public enum MotionEvidence {

    /// 步行速度下限（米/秒）：≥ 此值视为移动
    public static let walkingSpeedMps: Double = 1.0

    /// 静止速度上限（米/秒）：< 此值视为静止
    public static let stillSpeedMps: Double = 0.4

    /// 活动采样有效期（秒）：只采信定位时刻前这么久以内的活动识别
    public static let activityValiditySec: Double = 30

    /// 一次活动识别采样（CMMotionActivityManager 回调的字段子集）
    public struct ActivitySample: Equatable {
        public let moving: Bool
        public let confidence: Confidence
        public let at: Millis
        public init(moving: Bool, confidence: Confidence, at: Millis) {
            self.moving = moving
            self.confidence = confidence
            self.at = at
        }
        public enum Confidence: Int, Comparable {
            case low = 0, medium = 1, high = 2
            public static func < (a: Confidence, b: Confidence) -> Bool { a.rawValue < b.rawValue }
        }
    }

    /// 裁决单个定位点的运动证据。
    /// - Parameters:
    ///   - speed: CLLocation.speed（米/秒；< 0 = 无效）
    ///   - timestamp: 定位时刻（毫秒）
    ///   - recentActivities: 近期活动采样（任意顺序；超出 `activityValiditySec` 的忽略）
    public static func resolve(speed: Double, timestamp: Millis,
                               recentActivities: [ActivitySample]) -> PointMotion? {
        // 1. 最近的、可信度 ≥ medium 的活动采样（按时间取离定位时刻最近的一条）
        if let best = recentActivities
            .filter({ abs($0.at - timestamp) <= Millis(activityValiditySec * 1000) && $0.confidence >= .medium })
            .min(by: { abs($0.at - timestamp) < abs($1.at - timestamp) }) {
            return best.moving ? .moving : .quiet
        }
        // 2. 速度
        guard speed >= 0 else { return nil }
        if speed >= walkingSpeedMps { return .moving }
        if speed < stillSpeedMps { return .quiet }
        return nil   // 0.4–1.0 m/s 之间拿不准：不猜
    }
}
