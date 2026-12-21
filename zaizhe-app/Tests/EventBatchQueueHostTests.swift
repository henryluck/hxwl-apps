import XCTest
import Capabilities
import GuardianCore

/// [sim] 宿主测试：批量队列阈值触发/失败退回/文件持久化（SIM_READY=0 时整体 SKIPPED(sim)）。

@MainActor
final class EventBatchQueueHostTests: XCTestCase {
    private var directory: URL!
    private var store: EventFileStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("zaizhe-queue-tests-\(UUID().uuidString)", isDirectory: true)
        store = EventFileStore(directory: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func settle(until condition: () -> Bool, timeout: TimeInterval = 3) async {
        let start = Date()
        while !condition() && Date().timeIntervalSince(start) < timeout {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func testFlushFiresAtThresholdWithWireFormat() async throws {
        let queue = EventBatchQueue(store: store)
        var received: [JSONValue]?
        queue.sender = { sensorList in
            if received == nil { received = sensorList }
        }
        for i in 0..<19 {
            queue.enqueue(eventName: "e\(i)", params: ["i": i])
        }
        XCTAssertNil(received, "不满 20 条不触发（15s 定时在测试窗口外）")
        queue.enqueue(eventName: "e19", params: [:])   // 第 20 条立即批量
        await settle(until: { received != nil })
        let batch = try XCTUnwrap(received)
        XCTAssertEqual(batch.count, 20)
        XCTAssertEqual(batch[0].objectValue?["eventName"]?.stringValue, "e0")
        XCTAssertNotNil(batch[0].objectValue?["offset"]?.numberValue, "线格式带 offset 毫秒")

        // 成功后再入队仍能上传（成功路径解锁 flushing；参考实现此处有 early-return 不解锁的潜在 bug）
        received = nil
        queue.enqueue(eventName: "after", params: [:])
        queue.flush()
        await settle(until: { received != nil })
        XCTAssertEqual(try XCTUnwrap(received).count, 1)
        XCTAssertEqual(try XCTUnwrap(received)[0].objectValue?["eventName"]?.stringValue, "after")
    }

    func testFailedFlushRestoresBatchAndPersistsToFile() async throws {
        let queue = EventBatchQueue(store: store)
        var shouldFail = true
        var attempts = 0
        queue.sender = { _ in
            attempts += 1
            if shouldFail { throw APIError(code: 9003, message: "上游不可达") }
        }
        queue.enqueue(eventName: "only", params: ["k": "v"])
        await settle(until: { attempts >= 1 })
        await settle(until: { store.load().count == 1 })
        XCTAssertEqual(store.load().count, 1, "失败整批退回并落文件（不漏事件）")
        shouldFail = false
        queue.flush()   // 启动/回前台触发等价：手动 flush 成功后清空
        await settle(until: { store.load().isEmpty })
        XCTAssertTrue(store.load().isEmpty, "成功后队列清空（文件删除）")
    }

    func testCapacityDropsOldest() async {
        let queue = EventBatchQueue(store: store)
        for i in 0..<(EventBatchQueue.capacity + 10) {
            queue.enqueue(eventName: "e\(i)", params: [:])
        }
        // 入队满 20 条会同步发起 flush（计划口径）；默认 sender 抛错 → 失败整批退回队头
        // → 超限安全阀丢最旧——这些都是异步收尾（flush 的 Task 在主 actor 上排队）。
        // 收敛后的落盘终态 = [e0..e19] 退回 + [e20..e509] = 510 → 丢最旧 10 条 = e10..e509，
        // 与计划断言的期望值精确一致；首轮直接同步断言读的是收敛前的中间态（490 条）。
        await settle(until: { self.store.load().count == EventBatchQueue.capacity })
        let persisted = self.store.load()
        XCTAssertEqual(persisted.count, EventBatchQueue.capacity, "容量 500 上限")
        XCTAssertEqual(persisted.first?.eventName, "e10", "超限丢最旧")
    }
}
