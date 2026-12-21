import Foundation

// MARK: - 天枢启动编排的纯决策（Task 25；时间全部注入，swift test 覆盖）
//
// 与参考 ZhongtaiRuntime.swift（Capabilities）的编排口径一致（spec §6 对照表）：
//   归因门控（文档 8.4.1）：登录 ∧ ATT 决策 ∧ 数盟回调或 2 秒超时 ∧ 未归因
//   CAID 有界等待：≤2 秒、0.2 秒轮询（1013 需求：冷启第一笔归因也带 zgxMap）
//   $AppStart：后台 ≥30 秒回前台补传（Demo StatisticsTool 口径）
//   心跳 sdk_heartbeat：首发 5 分钟、之后 25 分钟；后台暂停计时；过期回前台即补发
//   归因回前台补调：≥5 分钟节流，直至 isAttributionSuccess=true（app-clarity cea94ff）

/// 归因门控状态机：纯状态 + 迁移，供 ZhongtaiRuntime 持有与推进。
public struct AttributionGate: Equatable {
    public private(set) var hasLogin: Bool
    public private(set) var attDecided: Bool
    public private(set) var shumengDone: Bool
    /// true = 归因请求已在途/已完成且匹配成功；未匹配成功会被复位（补调续试）
    public private(set) var attributed: Bool

    public init(hasLogin: Bool = false, attDecided: Bool = false,
                shumengDone: Bool = false, attributed: Bool = false) {
        self.hasLogin = hasLogin
        self.attDecided = attDecided
        self.shumengDone = shumengDone
        self.attributed = attributed
    }

    /// 四条件齐备才允许发归因请求。
    public var canAttempt: Bool { hasLogin && attDecided && shumengDone && !attributed }

    public mutating func markLoginSucceeded() { hasLogin = true }
    public mutating func markATTDecided() { attDecided = true }
    public mutating func markShumengDone() { shumengDone = true }
    /// 发出请求前置位（防并发重复发）。
    public mutating func markAttributionAttempted() { attributed = true }
    /// 未匹配成功/请求失败 → 复位，等待回前台补调（天枢点击回传有小时级延迟）。
    public mutating func markAttributionUnmatched() { attributed = false }
}

/// 广点通 CAID 有界等待常量与判定（≤2 秒 / 0.2 秒轮询；my-rules #2：不等则首笔归因 CAID 携带率 0%）。
public enum CAIDWait {
    public static let maxSeconds: TimeInterval = 2
    public static let pollSeconds: TimeInterval = 0.2

    /// 是否继续轮询等待：未就绪 且 未超过 2 秒有界窗。
    public static func shouldKeepWaiting(ready: Bool, startedAt: TimeInterval, now: TimeInterval) -> Bool {
        !ready && now - startedAt < maxSeconds
    }
}

/// $AppStart 判定（后台 ≥30 秒回前台补传；Demo StatisticsTool 口径）。
public enum AppStartPolicy {
    public static let resumeThresholdSeconds: TimeInterval = 30

    public enum Decision: Equatable {
        case first          // 首传（resume=false）
        case resume         // 后台 ≥30 秒回前台补传（resume=true）
        case none           // 短暂后台回前台，不补传
    }

    public static func decide(firstStartUploaded: Bool, backgroundedAt: TimeInterval?,
                              now: TimeInterval) -> Decision {
        if !firstStartUploaded { return .first }
        guard let backgroundedAt else { return .none }
        return now - backgroundedAt >= resumeThresholdSeconds ? .resume : .none
    }
}

/// 心跳时序（首发 5 分钟、之后 25 分钟；后台暂停计时 = deadline 冻结；过期回前台即补发）。
/// 「过期即补发」按 spec §6 与参考实现注释口径（「过期兜底（后台跨过期）回前台即补发」）落地：
/// resume 返回 true 时运行时立即发送，而不是像参考代码那样重置 deadline 晚 5 分钟再发。
public struct HeartbeatScheduler: Equatable {
    public let firstInterval: TimeInterval
    public let laterInterval: TimeInterval
    public private(set) var armed: Bool
    public private(set) var firstSent: Bool
    public private(set) var deadline: TimeInterval

    public init(firstInterval: TimeInterval = 300, laterInterval: TimeInterval = 1500) {
        self.firstInterval = firstInterval
        self.laterInterval = laterInterval
        self.armed = false
        self.firstSent = false
        self.deadline = 0
    }

    /// 回前台布防：未布防 → deadline = now + 当前档位间隔；已布防 → deadline 不动（剩余续计）。
    /// 返回 true = deadline 已过（后台跨过期），应立即补发。
    @discardableResult
    public mutating func resume(atNow now: TimeInterval) -> Bool {
        if !armed {
            armed = true
            deadline = now + (firstSent ? laterInterval : firstInterval)
        }
        return deadline <= now
    }

    /// 发送完成后：切到 25 分钟档并排下一次 deadline。
    public mutating func markSent(atNow now: TimeInterval) {
        firstSent = true
        deadline = now + laterInterval
    }

    /// 距下一次发送的等待秒数（≤0 = 应立即发送）。
    public func waitForSend(atNow now: TimeInterval) -> TimeInterval {
        max(0, deadline - now)
    }
}

/// 归因回前台补调节流（≥5 分钟；scenePhase 每次变 active 都补调会打太多）。
public struct ForegroundRetryPolicy: Equatable {
    public let minInterval: TimeInterval
    public private(set) var lastAttemptAt: TimeInterval

    public init(minInterval: TimeInterval = 300, lastAttemptAt: TimeInterval = -1_000_000) {
        self.minInterval = minInterval
        self.lastAttemptAt = lastAttemptAt
    }

    /// 未匹配成功 且 距上次尝试 ≥ minInterval 才补调。
    public func shouldRetry(atNow now: TimeInterval, succeeded: Bool) -> Bool {
        !succeeded && now - lastAttemptAt >= minInterval
    }

    public mutating func recordAttempt(atNow now: TimeInterval) { lastAttemptAt = now }
}
