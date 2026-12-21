import XCTest
@testable import GuardianCore

/// PointQueue：文件持久化点位队列（上限 5000、满时丢最旧、FIFO、跨实例恢复）与 BatchPlanner。
final class PointQueueTests: XCTestCase {

    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pointqueue-tests-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        if let dir = tempDir {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    private func point(_ ts: Millis, lat: Double = 30.0, lng: Double = 120.0) -> TrackPoint {
        TrackPoint(ts: ts, lat: lat, lng: lng, acc: 10)
    }

    // MARK: FIFO 与 count

    func testEmptyQueue() throws {
        let queue = try PointQueue(directory: tempDir)
        XCTAssertTrue(queue.isEmpty)
        XCTAssertEqual(queue.count, 0)
        XCTAssertEqual(try queue.dequeue(maxCount: 10), [])
    }

    func testFIFODequeue() throws {
        let queue = try PointQueue(directory: tempDir)
        let p1 = point(1), p2 = point(2), p3 = point(3)
        try queue.enqueue([p1, p2, p3])
        XCTAssertEqual(queue.count, 3)
        let taken = try queue.dequeue(maxCount: 2)
        XCTAssertEqual(taken, [p1, p2])
        XCTAssertEqual(queue.count, 1)
        XCTAssertEqual(try queue.dequeue(maxCount: 10), [p3])
        XCTAssertTrue(queue.isEmpty)
    }

    func testDequeueZeroReturnsEmpty() throws {
        let queue = try PointQueue(directory: tempDir)
        try queue.enqueue([point(1)])
        XCTAssertEqual(try queue.dequeue(maxCount: 0), [])
        XCTAssertEqual(queue.count, 1)
    }

    func testEnqueueEmptyIsNoOp() throws {
        let queue = try PointQueue(directory: tempDir)
        try queue.enqueue([])
        XCTAssertEqual(queue.count, 0)
    }

    // MARK: 上限 5000 与丢最旧

    func testCapacityConstantMatchesServerExpectation() {
        XCTAssertEqual(PointQueue.capacity, 5000)
    }

    func testOverflowDropsOldest() throws {
        let queue = try PointQueue(directory: tempDir)
        let many = (0..<5_010).map { point(Millis($0)) }
        try queue.enqueue(many)
        XCTAssertEqual(queue.count, 5_000)
        // 最旧的 10 个被丢弃：队头是 ts=10
        let head = try queue.dequeue(maxCount: 1)
        XCTAssertEqual(head, [point(10)])
    }

    func testOverflowAcrossMultipleEnqueues() throws {
        let queue = try PointQueue(directory: tempDir)
        try queue.enqueue((0..<4_000).map { point(Millis($0)) })
        try queue.enqueue((4_000..<6_000).map { point(Millis($0)) })
        XCTAssertEqual(queue.count, 5_000)
        let head = try queue.dequeue(maxCount: 1)
        XCTAssertEqual(head, [point(1_000)])
    }

    // MARK: 跨实例恢复

    func testPersistsAcrossInstances() throws {
        let first = try PointQueue(directory: tempDir)
        try first.enqueue([point(1, lat: 30.001), point(2, lat: 30.002)])
        let second = try PointQueue(directory: tempDir)
        XCTAssertEqual(second.count, 2)
        XCTAssertEqual(try second.dequeue(maxCount: 2),
                       [point(1, lat: 30.001), point(2, lat: 30.002)])
    }

    func testDequeueResultVisibleToNextInstance() throws {
        let first = try PointQueue(directory: tempDir)
        try first.enqueue([point(1), point(2), point(3)])
        let second = try PointQueue(directory: tempDir)
        _ = try second.dequeue(maxCount: 2)
        let third = try PointQueue(directory: tempDir)
        XCTAssertEqual(third.count, 1)
        XCTAssertEqual(try third.dequeue(maxCount: 5), [point(3)])
    }

    func testRemoveAllDeletesFile() throws {
        let first = try PointQueue(directory: tempDir)
        try first.enqueue([point(1)])
        try first.removeAll()
        XCTAssertEqual(first.count, 0)
        let second = try PointQueue(directory: tempDir)
        XCTAssertEqual(second.count, 0)
    }

    func testCorruptedFileRecoversAsEmptyQueue() throws {
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: tempDir.appendingPathComponent("pending-points.json"))
        let queue = try PointQueue(directory: tempDir)
        XCTAssertEqual(queue.count, 0)
        try queue.enqueue([point(1)])
        XCTAssertEqual(queue.count, 1)
    }

    // MARK: BatchPlanner

    func testBatchesUpTo500() {
        XCTAssertEqual(BatchPlanner.maxPointsPerBatch, 500)
        let points = (0..<1_250).map { point(Millis($0)) }
        let batches = BatchPlanner.batches(from: points)
        XCTAssertEqual(batches.count, 3)
        XCTAssertEqual(batches[0].count, 500)
        XCTAssertEqual(batches[1].count, 500)
        XCTAssertEqual(batches[2].count, 250)
        XCTAssertEqual(batches.flatMap { $0 }, points)   // 顺序保持 FIFO
    }

    func testBatchesSmallInputStaysOneBatch() {
        let points = (0..<500).map { point(Millis($0)) }
        XCTAssertEqual(BatchPlanner.batches(from: points).count, 1)
        XCTAssertEqual(BatchPlanner.batches(from: []), [])
    }

    func testBatchesExactlyOneOverLimit() {
        let points = (0..<501).map { point(Millis($0)) }
        let batches = BatchPlanner.batches(from: points)
        XCTAssertEqual(batches.map(\.count), [500, 1])
    }
}

// MARK: 损坏一次性日志（Task 37 补：Task 24 审查遗留项）

extension PointQueueTests {

    func testCorruptedFileReportsOnce() throws {
        var messages: [String] = []
        PointQueue.onCorruptedFile = { messages.append($0) }
        defer { PointQueue.onCorruptedFile = nil }
        PointQueue.hasReportedCorruptionResetForTesting()

        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: tempDir.appendingPathComponent("pending-points.json"))
        _ = try PointQueue(directory: tempDir)
        XCTAssertEqual(messages.count, 1, "损坏文件触发一次性回调")
        XCTAssertTrue(messages[0].contains("损坏"))

        _ = try PointQueue(directory: tempDir)
        XCTAssertEqual(messages.count, 1, "进程内至多报告一次")
    }

    func testHealthyFileDoesNotReport() throws {
        var called = false
        PointQueue.onCorruptedFile = { _ in called = true }
        defer { PointQueue.onCorruptedFile = nil }
        PointQueue.hasReportedCorruptionResetForTesting()

        let queue = try PointQueue(directory: tempDir)
        try queue.enqueue([point(1)])
        _ = try PointQueue(directory: tempDir)
        XCTAssertFalse(called, "健康文件不触发回调")
    }
}
