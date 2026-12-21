import CoreKit
import Foundation
import GuardianCore

// MARK: - 神策事件批量上传队列（天枢文档 §8.6.2 客户端接入要求 1-5）
//
// 文档要求：20条/15秒/启动app时/从后台返回 时批量上传未成功上传的；
// 本地持久化保证不漏事件；实时上传失败的事件加入批量队列。
// Task 25：持久化改 EventFileStore 文件存储（spec §6「本地数据库存储」→ 本地文件）。

/// 神策事件批量队列：实时失败兜底 + 条数/定时/前后台触发批量上传。
@MainActor
public final class EventBatchQueue: ObservableObject {
    /// 单例：ZhongtaiClient（实时失败入队）与运行时（启动/回前台 flush）共享。
    public static let shared = EventBatchQueue()

    /// 待上传事件（持久化记录）。
    @Published private var pending: [EventRecord] = []
    /// 上游发送闭包（ZhongtaiClient 注入 → /telemetry/event/batch；测试注入 mock）。
    /// 默认抛错（防发送通道未装配时 flush 假成功丢事件）。
    public var sender: ([JSONValue]) async throws -> Void = { _ in throw URLError(.unsupportedURL) }
    /// 队列上限（安全阀：超出丢最旧，防病理性膨胀；正常触发节奏远达不到）。
    public static let capacity = 500
    /// 批量触发条数（文档：20条）。
    public static let batchThreshold = 20
    /// 定时触发间隔（文档：15秒）。
    public static let flushInterval: TimeInterval = 15

    private let store: EventFileStore
    private let now: () -> Int64
    private var flushTask: Task<Void, Never>?
    private var flushing = false

    public init(store: EventFileStore = .defaultStore(),
                now: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }) {
        self.store = store
        self.now = now
        self.pending = store.load()
        // 启动即满足「启动app时上传未成功上传的」触发条件
        Task { [weak self] in
            self?.flush()   // init 随 @MainActor 类隔离，Task 继承主 actor：无需 await 跳转
        }
    }

    /// 入队一条实时上传失败的事件（公共属性由实时路径合并好再传入）。
    public func enqueue(eventName: String, params: [String: Any]) {
        pending.append(EventRecord(eventName: eventName,
                                   occurredAt: now(),
                                   params: JSONBridge.objectValue(from: params)))
        if pending.count > Self.capacity {
            pending.removeFirst(pending.count - Self.capacity)   // 超限丢最旧（安全阀）
        }
        persist()
        if pending.count >= Self.batchThreshold {
            flush()          // 满 20 条立即批量
        } else {
            scheduleFlush()  // 否则排 15 秒定时
        }
    }

    /// 立即尝试上传（启动/回前台触发；无待传或正在上传则跳过）。
    public func flush() {
        guard !flushing, !pending.isEmpty else { return }
        flushing = true
        let batch = pending
        pending = []
        persist()
        let wire = batch.map { Self.wireEvent($0, now: now()) }
        Task { [weak self] in
            do {
                try await self?.sender(wire)
                Log.info("[EventQueue] 批量上传成功 \(wire.count) 条")
                self?.afterFlush(restore: [])
            } catch {
                Log.error("[EventQueue] 批量上传失败，退回 \(wire.count) 条待重试: \(error.localizedDescription)")
                self?.afterFlush(restore: batch)
            }
        }
    }

    /// flush 收尾：失败整批退回队头（不漏事件），解除在传标记，续排 15s 定时。
    /// 与参考实现的差异：成功路径（restore 为空）也必须解锁 flushing——参考版 early-return
    /// 不解锁，首次成功后队列被永久锁死（潜在 bug，本版本修复）。
    private func afterFlush(restore batch: [EventRecord]) {
        guard !batch.isEmpty else {
            flushing = false
            return
        }
        pending = batch + pending
        if pending.count > Self.capacity {
            pending.removeFirst(pending.count - Self.capacity)
        }
        flushing = false
        persist()
        scheduleFlush()
    }

    /// 15 秒后触发一次 flush（同一时刻只排一个定时；无待传则不排）。
    private func scheduleFlush() {
        guard flushTask == nil, !pending.isEmpty else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.flushInterval * 1_000_000_000))
            await MainActor.run { [weak self] in
                self?.flushTask = nil
                self?.flush()
            }
        }
    }

    // MARK: - 持久化（EventFileStore）

    private func persist() {
        store.save(pending)
    }

    /// 持久化记录 → 天枢批量格式（offset = 当前时间 - 事件发生时间，毫秒）。
    private static func wireEvent(_ record: EventRecord, now: Int64) -> JSONValue {
        .object([
            "eventName": .string(record.eventName),
            "offset": .number(Double(max(0, now - record.occurredAt))),
            "params": record.params,
        ])
    }
}
