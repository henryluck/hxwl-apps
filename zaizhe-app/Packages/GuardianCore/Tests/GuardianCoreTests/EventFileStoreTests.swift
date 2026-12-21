import XCTest
@testable import GuardianCore

/// Task 25：埋点事件文件存储（容量与退回逻辑在 Capabilities.EventBatchQueue，宿主测试覆盖）。
final class EventFileStoreTests: XCTestCase {
    private var directory: URL!
    private var store: EventFileStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("zaizhe-tests-\(UUID().uuidString)", isDirectory: true)
        store = EventFileStore(directory: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testLoadReturnsEmptyWhenFileMissing() {
        XCTAssertEqual(store.load(), [])
    }

    func testSaveThenLoadRoundTrip() throws {
        let records = [
            EventRecord(eventName: "$AppStart", occurredAt: 1_700_000_000_000,
                        params: .object(["$resume_from_background": .bool(false)])),
            EventRecord(eventName: "sdk_heartbeat", occurredAt: 1_700_000_060_000, params: .object([:])),
        ]
        store.save(records)
        XCTAssertEqual(store.load(), records)
    }

    func testSaveEmptyClearsFile() throws {
        store.save([EventRecord(eventName: "e", occurredAt: 1, params: .null)])
        store.save([])
        XCTAssertEqual(store.load(), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path))
    }

    func testCorruptedFileIsDroppedAndLoadsEmpty() throws {
        store.save([EventRecord(eventName: "e", occurredAt: 1, params: .null)])
        try Data("not json".utf8).write(to: store.fileURL)
        XCTAssertEqual(store.load(), [], "损坏文件视为空队列")
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path), "坏文件顺手清掉")
    }

    func testSaveCreatesMissingDirectory() throws {
        let nested = directory.appendingPathComponent("a/b", isDirectory: true)
        let nestedStore = EventFileStore(directory: nested)
        nestedStore.save([EventRecord(eventName: "e", occurredAt: 1, params: .null)])
        XCTAssertEqual(nestedStore.load().count, 1)
    }

    func testDeviceProfileDynamicSignalsReachAdhead() {
        // Task 25 改动点：DeviceProfile.idfa/digitalUnionId 与 AdheadBuilder.profile 由 let 改 var
        // （ATT 决策与数盟 CDID 异步到货后由装配层回填；参考实现为请求时现读 signals 的迁移口径）。
        let adhead = AdheadBuilder(profile: DeviceProfile(phone: "iPhone15,2", model: "iPhone",
                                                          systemVersion: "17.0",
                                                          deviceId: "d3b07384d11300ec0000aaaf02f9bf01",
                                                          appVersion: "1.0.0", appVersionCode: 1,
                                                          prdId: "TEST_PRD", channel: 61,
                                                          packageName: "com.hxwl.zaizem", idfa: "",
                                                          digitalUnionId: "none"),
                                   now: { 1_700_000_000_000 })
        XCTAssertEqual(adhead.makeAdhead()["phoneId"] as? String, "")
        XCTAssertEqual(adhead.makeAdhead()["digitalUnionId"] as? String, "none")
        adhead.profile.idfa = "11111111-2222-3333-4444-555555555555"
        adhead.profile.digitalUnionId = "test-cdid"
        XCTAssertEqual(adhead.makeAdhead()["phoneId"] as? String, "11111111-2222-3333-4444-555555555555")
        XCTAssertEqual(adhead.makeAdhead()["digitalUnionId"] as? String, "test-cdid")
    }
}
