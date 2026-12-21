import Foundation

// MARK: - 位置点本地队列（上报失败的兜底，spec §5.6）

/// 位置点文件持久化队列：攒批上报失败时落盘，网络恢复后按 FIFO 补发。
/// - 上限 5000 点（`capacity`），满时丢最旧（保留最新的 5000 个）；
/// - 存储为 JSON（目录由调用方注入，App 用 Application Support；测试用临时目录）；
/// - 同一进程内多次构造实例共享同一文件时以文件内容为准（跨实例恢复）。
///
/// 线程约定：主线程或单一上报队列串行调用；不做内部加锁（与 EventBatchQueue 同口径）。
public final class PointQueue {

    /// 队列上限（点数）
    public static let capacity = 5000

    /// 队列文件损坏时的回调（进程内至多触发一次；GuardianCore 不依赖 CoreKit，
    /// App 装配处接 `CoreKit.Log.warn` —— Task 24 审查遗留项：损坏要留痕一次性日志）。
    /// 线程约定与队列本体一致：主线程或单一上报队列串行调用，不做内部加锁。
    public static var onCorruptedFile: ((String) -> Void)?
    private static var hasReportedCorruption = false

    private static func reportCorruptionIfFirstTime() {
        guard !hasReportedCorruption else { return }
        hasReportedCorruption = true
        onCorruptedFile?("位置点队列文件损坏，已按空队列重建（pending-points.json）")
    }

    /// 测试钩子（@testable 可见）：重置一次性损坏报告标记。
    static func hasReportedCorruptionResetForTesting() {
        hasReportedCorruption = false
    }

    private let fileURL: URL
    private var points: [TrackPoint] = []

    /// - Parameters:
    ///   - directory: 持久化目录（不存在时自动创建）
    ///   - filename: 队列文件名，默认 "pending-points.json"
    /// - Throws: 目录创建或文件读取失败（损坏文件按空队列处理并重建）
    public init(directory: URL, filename: String = "pending-points.json") throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent(filename)
        if let data = try? Data(contentsOf: fileURL) {
            if let stored = try? JSONDecoder().decode([TrackPoint].self, from: data) {
                points = stored.count > Self.capacity ? Array(stored.suffix(Self.capacity)) : stored
            } else if !data.isEmpty {
                Self.reportCorruptionIfFirstTime()
                points = []
            } else {
                points = []
            }
        } else {
            points = []
        }
    }

    /// 当前排队点数
    public var count: Int { points.count }

    /// 是否为空
    public var isEmpty: Bool { points.isEmpty }

    /// 追加点（FIFO 尾部）；超过上限时丢最旧，只保留最新 `PointQueue.capacity` 个并落盘。
    public func enqueue(_ newPoints: [TrackPoint]) throws {
        guard !newPoints.isEmpty else { return }
        points.append(contentsOf: newPoints)
        if points.count > Self.capacity {
            points = Array(points.suffix(Self.capacity))
        }
        try persist()
    }

    /// 取出最早至多 `maxCount` 个点（FIFO 头部），取出的点从队列移除并落盘。
    public func dequeue(maxCount: Int) throws -> [TrackPoint] {
        guard maxCount > 0, !points.isEmpty else { return [] }
        let taken = Array(points.prefix(maxCount))
        points = Array(points.dropFirst(taken.count))
        try persist()
        return taken
    }

    /// 清空队列并落盘（删除文件）
    public func removeAll() throws {
        points = []
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
    }

    private func persist() throws {
        let data = try JSONEncoder().encode(points)
        try data.write(to: fileURL, options: .atomic)
    }
}

// MARK: - 批量切分

/// 上报批次切分：服务端 `MAX_POINTS_PER_BATCH = 500`（`app/family/location.py`），
/// 单次最多上报 500 个位置点，超出整批被拒（9028）。
public enum BatchPlanner {

    /// 服务端单批上限
    public static let maxPointsPerBatch = 500

    /// 把待发点按 FIFO 顺序切成 ≤ `maxPerBatch` 的批（不足一批时原样返回一批）
    public static func batches(from points: [TrackPoint], maxPerBatch: Int = BatchPlanner.maxPointsPerBatch) -> [[TrackPoint]] {
        guard maxPerBatch > 0 else { return points.isEmpty ? [] : [points] }
        guard points.count > maxPerBatch else {
            return points.isEmpty ? [] : [points]
        }
        return stride(from: 0, to: points.count, by: maxPerBatch).map {
            Array(points[$0..<Swift.min($0 + maxPerBatch, points.count)])
        }
    }
}
