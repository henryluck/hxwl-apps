import Foundation

// MARK: - 埋点事件文件存储（Task 25；只有天枢事件队列使用，契约 §9 分工声明）
//
// 「神策批量 20 条/15 秒/启动/回前台 + 本地持久化不丢」的持久化部分（spec §6）：
// 参考工程用 UserDefaults（参考 EventBatchQueue.swift:102-113），本产品改文件存储。
// 队列逻辑（触发时机/退回/丢最旧）在 Capabilities.EventBatchQueue；本类型只管字节进出。

/// 批量队列的一条持久化记录（线格式由队列在发送时补 offset）。
public struct EventRecord: Codable, Equatable {
    public var eventName: String
    /// 事件发生时刻（毫秒）
    public var occurredAt: Millis
    public var params: JSONValue

    public init(eventName: String, occurredAt: Millis, params: JSONValue) {
        self.eventName = eventName
        self.occurredAt = occurredAt
        self.params = params
    }
}

public final class EventFileStore {
    public let fileURL: URL
    private let fileManager: FileManager

    /// `directory` 不存在时 `save` 会自动创建（联调时目录常指向 Caches/zhongtai）。
    public init(directory: URL, fileName: String = "events.json",
                fileManager: FileManager = .default) {
        self.fileURL = directory.appendingPathComponent(fileName)
        self.fileManager = fileManager
    }

    /// App 默认存储位：Caches/zhongtai/events.json（可被系统清理，事件丢失可接受——
    /// 埋点是尽力而为数据，不应占用户信息空间）。
    public static func defaultStore() -> EventFileStore {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return EventFileStore(directory: caches.appendingPathComponent("zhongtai", isDirectory: true))
    }

    /// 读取全部记录；文件缺失/损坏返回 []（损坏时顺手清掉坏文件，下次写入重建）。
    public func load() -> [EventRecord] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        do {
            return try JSONDecoder().decode([EventRecord].self, from: data)
        } catch {
            try? fileManager.removeItem(at: fileURL)
            return []
        }
    }

    /// 原子覆盖写入（先建目录；写失败静默——埋点丢失不致命，调用方不因此中断业务）。
    public func save(_ records: [EventRecord]) {
        guard !records.isEmpty else {
            try? fileManager.removeItem(at: fileURL)
            return
        }
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? fileManager.createDirectory(at: fileURL.deletingLastPathComponent(),
                                        withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    /// 删除队列文件（测试与清空用）。
    public func clear() {
        try? fileManager.removeItem(at: fileURL)
    }
}
