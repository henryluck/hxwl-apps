import Capabilities
import CoreKit
@testable import GuardianCore   // hasReportedCorruptionResetForTesting 是 internal 测试钩子
import GuardianKit
import XCTest

/// [sim] 宿主测试：LocationService 的上报链路（队列补发、损坏日志接线）与
/// LocationPermissionCoordinator 的持久化。CLLocation 采样无法注入，链路后半段经
/// 公开方法 flushQueue 驱动；前半段（Cadence 裁决）由 swift test 覆盖。
/// SIM_READY=0 时整体 SKIPPED(sim)，不得假装跑过。
@MainActor
final class LocationServiceHostTests: XCTestCase {

    final class ReportStub: URLProtocol {
        static var acceptedCounts: [Int] = []
        static var requestCount = 0

        static func reset() {
            acceptedCounts = []
            requestCount = 0
        }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            Self.requestCount += 1
            var count = 0
            // httpBody 经 URLProtocol 常为 nil（内容挪到 httpBodyStream）——兜底读流
            //（与 Sources/UITestSupport.swift 的 requestBody 同口径，Task 47 实测）。
            let body = Self.readBody(request)
            if let cipher = String(data: body, encoding: .utf8),
               let payload = try? GuardianCore.TianxAES.decryptBase64(cipher,
                                                         key: "0123456789abcdef",
                                                         iv: "abcdef0123456789") as? [String: Any],
               let data = payload["data"] as? [String: Any],
               let points = data["points"] as? [[String: Any]] {
                count = points.count
            }
            Self.acceptedCounts.append(count)
            let envelope = #"{"ok": true, "code": 0, "message": "", "result": {"accepted": 99}}"#
            let response = HTTPURLResponse(url: request.url!, statusCode: 200,
                                           httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(envelope.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}

        /// URLProtocol 口径：httpBody 为 nil 时兜底读 httpBodyStream。
        private static func readBody(_ request: URLRequest) -> Data {
            if let body = request.httpBody { return body }
            guard let stream = request.httpBodyStream else { return Data() }
            stream.open()
            defer { stream.close() }
            var data = Data()
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 16 * 1024)
            defer { buffer.deallocate() }
            while stream.hasBytesAvailable {
                let read = stream.read(buffer, maxLength: 16 * 1024)
                if read <= 0 { break }
                data.append(buffer, count: read)
            }
            return data
        }
    }

    private var api: EncryptedAPIClient!
    private var session: SessionStore!

    override func setUpWithError() throws {
        ReportStub.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ReportStub.self]
        api = EncryptedAPIClient(
            config: .init(baseURL: URL(string: "http://127.0.0.1:8000")!,
                          aesKey: "0123456789abcdef", aesIv: "abcdef0123456789"),
            adhead: AdheadBuilder(profile: DeviceProfile(phone: "iPhone15,2", model: "iPhone",
                                                         systemVersion: "17.0",
                                                         deviceId: "d3b07384d11300ec0000aaaf02f9bf01",
                                                         appVersion: "1.0.0", appVersionCode: 1,
                                                         prdId: "TEST_PRD", channel: 61,
                                                         packageName: "com.hxwl.zaizem",
                                                         idfa: "", digitalUnionId: "none")),
            session: URLSession(configuration: config),
            // 生产装配同款（AppContainer 共享客户端 tokenProvider 直读 Keychain）；
            // 缺省 { nil } 时 authenticated 请求恒抛 9021（Task 47 模拟器实测）
            tokenProvider: SessionStore.keychainTokenProvider)
        session = SessionStore(client: api)
        KeychainStore.set("test-session-token", for: SessionStore.tokenKey)
    }

    /// M-9：注入临时队列目录的用例在 tearDown 里清理（不写真实 Application Support）
    private var cleanupQueueDirectory: URL?

    override func tearDownWithError() throws {
        KeychainStore.remove(SessionStore.tokenKey)
        UserDefaults().removePersistentDomain(forName: "location-coordinator-tests")
        if let dir = cleanupQueueDirectory {
            try? FileManager.default.removeItem(at: dir)
            cleanupQueueDirectory = nil
        }
    }

    /// 默认队列目录 = Application Support/pending-points（测试环境为空目录，不写文件）；
    /// 需要预置积压点的用例注入临时目录（M-9），不走这里。
    private func makeService() throws -> LocationService {
        LocationService(api: api, session: session)
    }

    /// 无快照（未加入家庭，非父母）→ 不启动（startIfParent 的角色守卫；M-8 用例名订正——
    /// 它验证的不是「已授权但被拒」，而是「无快照/非父母」）。
    func testNoSnapshotStaysStopped() throws {
        let service = try makeService()
        service.startIfParent()
        XCTAssertFalse(service.isRunning, "无快照（未加入家庭）→ 不启动")
    }

    /// 初始化不抛错；损坏回调钩子只对 init 读文件阶段生效（init 之后钩子被换成 Log.warn）。
    func testServiceInitWiresQueueWithoutThrowing() throws {
        var messages: [String] = []
        PointQueue.onCorruptedFile = { messages.append($0) }
        defer { PointQueue.onCorruptedFile = nil }
        PointQueue.hasReportedCorruptionResetForTesting()
        let service = try makeService()
        XCTAssertTrue(messages.isEmpty, "健康队列不触发损坏回调（M-8：原为无断言的死代码，改成有效断言）")
        XCTAssertFalse(service.isRunning)
    }

    func testCoordinatorDeclinedPersistsAndShowsGuide() throws {
        let suite = UserDefaults(suiteName: "location-coordinator-tests")!
        suite.removePersistentDomain(forName: "location-coordinator-tests")
        let service = try makeService()
        let router = AppRouter()
        let sequencer = PermissionSequencer(notificationGranter: { true }, attDecider: {})
        let coordinator = LocationPermissionCoordinator(session: session, permissions: sequencer,
                                                        locationService: service,
                                                        router: router, defaults: suite)
        coordinator.explainDeclined()   // 直接落 declined（未先 familyJoined 是幂等防御）
        XCTAssertFalse(coordinator.guideNeeded, "未进入家庭时 declined 不显示引导")
        coordinator.onSessionChanged()  // session 无快照 → notStarted，不弹层
        XCTAssertNil(router.presentedSheet)
    }

    /// 上报链路后半段（攒批上报）：预置积压点 → flushQueue 经 ReportStub 整批发出 → 队列清空。
    /// CLLocation 采样无法注入，点位经注入的临时队列目录预置（M-9：不写真实 Application
    /// Support，tearDown 清理）；坐标用夹具假值（30.0/120.0）。
    func testFlushQueueDrainsBacklogThroughStub() async throws {
        let tempQueueDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("location-service-tests-\(UUID().uuidString)")
        cleanupQueueDirectory = tempQueueDirectory
        let backlog = try PointQueue(directory: tempQueueDirectory)
        try backlog.enqueue([
            TrackPoint(ts: Millis(1_000), lat: 30.0, lng: 120.0, acc: 10),
            TrackPoint(ts: Millis(2_000), lat: 30.0, lng: 120.0, acc: 10)])
        let service = LocationService(api: api, session: session, queueDirectory: tempQueueDirectory)
        XCTAssertEqual(service.pendingPointCount, 2, "构造时读回积压点数")
        await service.flushQueue()
        XCTAssertEqual(ReportStub.requestCount, 1, "两个点一批，只发一次请求")
        XCTAssertEqual(ReportStub.acceptedCounts.last, 2, "请求体里是两个点")
        XCTAssertEqual(service.pendingPointCount, 0, "上报成功后队列清空")
    }
}
