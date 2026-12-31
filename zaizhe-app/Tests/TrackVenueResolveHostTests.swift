import Capabilities
import CoreKit
import GuardianCore
import GuardianKit
import XCTest

/// V4.12.6 今日行程 · 高德场所补名（TrackModel.resolveVenues）。
///
/// 服务端只能用家庭已保存地点命名停留；去公园但没保存 → 「地点待确认 / xx附近」。
/// 客户端用高德 iOS SDK 周边检索对无名停留代表点补名，经 TrackVenueResolver 复核。
/// 本套锚定：只补无名行、已命名行（家）不覆盖、同坐标只查一次（缓存）、无可信场所时保持原名、
/// 跨日清空后迟到回包不落地。
@MainActor
final class TrackVenueResolveHostTests: XCTestCase {

    /// 可编程的地图服务替身：记录调用次数，按坐标返回预设候选；
    /// `gate` 非空时在返回前挂起，用于构造「出网中 → 跨日 → 迟到回包」时序。
    final class FakeMapService: MapService {
        let isAvailable: Bool
        var calls: [(Double, Double)] = []
        private var stub: [String: [TrackVenueCandidate]]
        private let gate: Gate?

        init(available: Bool = true, stub: [String: [TrackVenueCandidate]] = [:], gate: Gate? = nil) {
            self.isAvailable = available
            self.stub = stub
            self.gate = gate
        }

        func agreePrivacy() {}
        func searchPOI(keyword: String, near: MapCoordinate?, city: String?) async throws -> [MapPlace] { [] }
        func reGeocode(latitude: Double, longitude: Double) async throws -> MapReGeocode {
            throw MapServiceError.unavailable
        }

        func venueCandidates(near latitude: Double, longitude: Double) async throws -> [TrackVenueCandidate] {
            calls.append((latitude, longitude))
            await gate?.wait()
            return stub[String(format: "%.4f,%.4f", latitude, longitude)] ?? []
        }
    }

    /// 一次性闸门：`wait()` 挂起直到 `open()`。
    final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var continuations: [CheckedContinuation<Void, Never>] = []
        private var isOpen = false

        func wait() async {
            if isOpen { return }
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                lock.lock()
                if isOpen { lock.unlock(); c.resume(); return }
                continuations.append(c)
                lock.unlock()
            }
        }

        func open() {
            lock.lock()
            isOpen = true
            let pending = continuations
            continuations = []
            lock.unlock()
            pending.forEach { $0.resume() }
        }
    }

    private func visit(_ id: String, name: String, lat: Double = 31.2301, lng: Double = 121.47,
                       kind: TrackVisitKind = .stay) -> TrackVisit {
        TrackVisit(id: id, kind: kind, name: name, start: 1_700_000_000_000, end: 1_700_000_600_000,
                   durationMs: 600_000, firstId: "a", lastId: "b", lat: lat, lng: lng)
    }

    private func park(_ distance: Double = 12) -> TrackVenueCandidate {
        TrackVenueCandidate(id: "BV100", name: "清溪公园", typecode: "110101", distance: distance)
    }

    private func makeModel(_ map: FakeMapService) -> TrackModel {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocol.self]
        let sessionStore = SessionStore(client: makeAPI())
        let family = FamilyService(api: makeAPI(), session: sessionStore)
        return TrackModel(familyService: family, userId: 1, familyId: 0, mapService: map)
    }

    // MARK: 用例

    func testUnnamedStayGetsParkNameAndNamedStayIsUntouched() async {
        let map = FakeMapService(stub: ["31.2301,121.4700": [park()]])
        let model = makeModel(map)
        let home = visit("stay/h", name: "家", lat: 31.23, lng: 121.47)
        let unnamed = visit("stay/p", name: "地点待确认")
        await model.resolveVenues(for: [home, unnamed])
        XCTAssertEqual(model.displayName(for: unnamed), "清溪公园")
        XCTAssertEqual(model.displayName(for: home), "家", "服务端 places 命中的行不查、不覆盖")
        XCTAssertEqual(map.calls.count, 1, "只对无名停留出网")
    }

    func testSameCoordinateIsLookedUpOnceAcrossPolls() async {
        let map = FakeMapService(stub: ["31.2301,121.4700": [park()]])
        let model = makeModel(map)
        let a = visit("stay/a", name: "文欣路附近")
        await model.resolveVenues(for: [a])
        // 轮询后服务端重算：行 id 变了但坐标同 → 走缓存，新行也能拿到名字
        let b = visit("stay/b", name: "文欣路附近")
        await model.resolveVenues(for: [b])
        XCTAssertEqual(map.calls.count, 1, "坐标级缓存：轮询间不重复出网")
        XCTAssertEqual(model.displayName(for: b), "清溪公园")
    }

    func testNoTrustedVenueKeepsServerRoadLevelNameAndRetriesNextPoll() async {
        let map = FakeMapService(stub: ["31.2301,121.4700": [
            TrackVenueCandidate(id: "x", name: "益丰大药房", typecode: "080301", distance: 5)]])
        let model = makeModel(map)
        let v = visit("stay/v", name: "文欣路附近")
        await model.resolveVenues(for: [v])
        XCTAssertEqual(model.displayName(for: v), "文欣路附近", "候选全是路过型 → 保持道路级，不猜")
        // 「查过无可信场所」也缓存（nil），轮询不再出网
        await model.resolveVenues(for: [visit("stay/v2", name: "文欣路附近")])
        XCTAssertEqual(map.calls.count, 1)
    }

    func testRoadSuffixOnlyIsResolvedActivityNever() async {
        let map = FakeMapService()
        let model = makeModel(map)
        await model.resolveVenues(for: [visit("act/1", name: "散步", kind: .activity),
                                        visit("stay/1", name: "阳光花园小区")])
        XCTAssertEqual(map.calls.count, 0, "活动行与已命名小区都不是无名停留")
    }

    func testMapUnavailableSkipsResolution() async {
        let map = FakeMapService(available: false)
        let model = makeModel(map)
        let v = visit("stay/v", name: "地点待确认")
        await model.resolveVenues(for: [v])
        XCTAssertEqual(map.calls.count, 0)
        XCTAssertEqual(model.displayName(for: v), "地点待确认")
    }

    func testClearForNewDayDropsLateResolution() async {
        let gate = Gate()
        let map = FakeMapService(stub: ["31.2301,121.4700": [park()]], gate: gate)
        let model = makeModel(map)
        let v = visit("stay/v", name: "地点待确认")
        let task = Task { await model.resolveVenues(for: [v]) }
        // 等到真的出网中（已过序号快照），再跨日 → 构造真实的迟到回包
        while map.calls.isEmpty { await Task.yield() }
        model.clearForNewDay()   // 跨日：序号递增 + 缓存清空
        gate.open()
        await task.value
        XCTAssertNil(model.venueNames["stay/v"], "跨日后迟到的补名不得写回")
        XCTAssertTrue(model.venueNames.isEmpty)
        // 跨日后缓存已清，新一轮会重新出网并正常落地
        await model.resolveVenues(for: [v])
        XCTAssertEqual(map.calls.count, 2)
        XCTAssertEqual(model.displayName(for: v), "清溪公园")
    }

    // MARK: 装配

    private func makeAPI() -> GuardianCore.EncryptedAPIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocol.self]
        let profile = DeviceProfile(phone: "iPhone15,2", model: "iPhone", systemVersion: "17.0.0",
                                    deviceId: "00000000-0000-0000-0000-000000000001",
                                    appVersion: "1.0.0", appVersionCode: 1, prdId: "TEST_PRD_ID",
                                    channel: 61, packageName: "com.hxwl.zaizem", idfa: "",
                                    digitalUnionId: "none")
        let adhead = AdheadBuilder(profile: profile)
        let config = GuardianCore.EncryptedAPIClient.Config(
            baseURL: URL(string: "http://127.0.0.1:1")!,
            aesKey: "0123456789abcdef", aesIv: "abcdef0123456789")
        return GuardianCore.EncryptedAPIClient(config: config, adhead: adhead,
                                               session: URLSession(configuration: configuration),
                                               tokenProvider: { nil })
    }
}
