import Foundation

// MARK: - 父母端 SOS 长按 3 秒状态机

/// 父母端 SOS 长按状态机，口径与 family.html 父母首页的长按实现一致：
/// - 进度 = min(1, 已按毫秒 / 3000)（原型 conic-gradient 的 `dt/30`%，即 3000ms 走满一圈）；
/// - 按住时剩余秒数显示 = max(1, 3 - 已按整秒)（原型按钮首位数字，3 → 2 → 1）；
/// - 满 3000ms 触发 `.firing`（调用方此刻发起 `/api/v1/sos/send` 上报），上报完成后 `markSent()`；
/// - 提前松开取消回 `.idle`（原型提示「已取消，未发送求助」）。
/// 时间由调用方注入（毫秒），可单测；本类型是值类型，页面持为 `@State`。
public struct SOSPressMachine: Equatable {

    /// 长按触发时长（毫秒）
    public static let holdDurationMillis: Int64 = 3_000

    public enum Phase: Equatable { case idle, pressing, firing, sent }

    public private(set) var phase: Phase = .idle
    /// 本次按下的起始毫秒时间戳（初始 0；提前取消回 `.idle` 时清零；
    /// `.pressing` 起始终保持按下时刻，`.firing` / `.sent` 态保留本次起始值）
    public private(set) var startedAtMillis: Int64 = 0
    /// 按压进度 0...1；非按压态为 0
    public private(set) var progress: Double = 0
    /// 按住时按钮上显示的剩余秒数（3 → 2 → 1）；非按压态为 0
    public private(set) var remainingSeconds: Int = 0

    public init() {}

    /// 是否按住中（UI 据此切环形进度与「秒」标签）
    public var isHolding: Bool { phase == .pressing }

    /// 按下：`.idle` / `.sent` → `.pressing`；按住中或已触发时重复按下无效。
    public mutating func pressBegan(atMillis now: Int64) {
        guard phase == .idle || phase == .sent else { return }
        phase = .pressing
        startedAtMillis = now
        progress = 0
        remainingSeconds = 3
    }

    /// 推进进度（页面每次刷新调用）。跨过 3000ms 时转 `.firing` 并返回 true——
    /// 调用方此刻发起 SOS 上报；未到时更新 progress / remainingSeconds 并返回 false。
    @discardableResult
    public mutating func tick(atMillis now: Int64) -> Bool {
        guard phase == .pressing else { return false }
        let elapsed = max(0, now - startedAtMillis)
        progress = min(1, Double(elapsed) / Double(Self.holdDurationMillis))
        guard elapsed < Self.holdDurationMillis else {
            phase = .firing
            remainingSeconds = 0
            return true
        }
        remainingSeconds = max(1, 3 - Int(elapsed / 1_000))
        return false
    }

    /// 松开：未满 3000ms 取消回 `.idle`（返回 false）；已满 3000ms 或已 `.firing`
    /// 则转/保持 `.firing`（返回 true，调用方按触发处理）。非按压态返回 false。
    @discardableResult
    public mutating func pressEnded(atMillis now: Int64) -> Bool {
        switch phase {
        case .pressing:
            if now - startedAtMillis >= Self.holdDurationMillis {
                phase = .firing
                remainingSeconds = 0
                return true
            }
            phase = .idle
            startedAtMillis = 0
            progress = 0
            remainingSeconds = 0
            return false
        case .firing:
            return true
        case .idle, .sent:
            return false
        }
    }

    /// SOS 上报完成后由调用方置为 `.sent`（之后可再次按下）。
    public mutating func markSent() {
        guard phase == .firing else { return }
        phase = .sent
    }
}
