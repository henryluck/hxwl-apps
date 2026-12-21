import Foundation

/// 关键行为回传（文档 8.4.3 通用锚点，customizeCodeList 门控）。
/// 完整实现见后续任务（首日/24h Arpu、24h 心跳数）；先落骨架保证心跳计数调用点可编译。
public final class AnchorReporter: @unchecked Sendable {
    public static let shared = AnchorReporter()
    public typealias AnchorSend = (_ code: Int, _ value: Int) async throws -> Void
    /// customizeCodes 来自归因响应（ZhongtaiClient.customizeCodes），由装配层注入
    public var codesProvider: (() -> [Int])?
    public var send: AnchorSend?

    private let lock = NSLock()
    private var heartbeatTimestamps: [Date] = []
    private var revenue24h: [(at: Date, cents: Int)] = []
    private var firstDayRevenueCents = 0

    private init() {}

    /// 心跳计数：24h 滑窗内第 N 次；每日首心跳上报一次 code 10030（24h 心跳次数）。
    public func noteHeartbeat() {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        heartbeatTimestamps.append(now)
        heartbeatTimestamps.removeAll { now.timeIntervalSince($0) >= 86_400 }
        let todaysCount = heartbeatTimestamps.filter { Calendar.current.isDate($0, inSameDayAs: now) }.count
        if todaysCount == 1 {   // 今天第一次心跳才上报当日累计口径
            reportIfAllowed(code: 10030, value: heartbeatTimestamps.count)
        }
    }

    /// 购买收入（分）：24h 窗累计报 code 10029；首日累计报 code 10（首日判定与 $is_first_day 同源）。
    public func notePurchaseRevenue(cents: Int) {
        guard cents > 0 else { return }
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        revenue24h.append((now, cents))
        revenue24h.removeAll { now.timeIntervalSince($0.at) >= 86_400 }
        let total24 = revenue24h.map(\.cents).reduce(0, +)
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd"; fmt.locale = Locale(identifier: "en_US_POSIX")
        let isTodayFirstDay = UserDefaults.standard.string(forKey: "zhongtai.firstLaunchDay") == fmt.string(from: now)
        if isTodayFirstDay { firstDayRevenueCents += cents }
        reportIfAllowed(code: 10029, value: total24)
        if isTodayFirstDay { reportIfAllowed(code: 10, value: firstDayRevenueCents) }
    }

    private func reportIfAllowed(code: Int, value: Int) {
        guard let codes = codesProvider?(), codes.contains(code), let send else { return }
        Task { try? await send(code, value) }
    }
}
