import XCTest
@testable import GuardianCore

/// 离线契约联调（Task 46-B）：服务端真实响应 → iOS 生产解码器。
///
/// 夹具由服务端 `scripts/export_contract_fixtures.py` 生成到
/// `Tests/Fixtures/ServerContract/responses/`（不属任何 SwiftPM target，测试用
/// `#filePath` 相对路径读取；`index.json` 是端点 → 文件 → 场景清单）。夹具是
/// 明文包络 `{ok, code, message, result}`（ENCRYPT_RESPONSES=false，即客户端解密后
/// 看到的那一层）。解码走与生产完全相同的路径：`EncryptedAPIClient` 经 URLProtocol
/// 桩回放夹具字节 → `decodeEnvelope`（"enc" 检测 + `JSONDecoder()` 默认策略 +
/// `APIEnvelope<Result>`），Result 用生产调用点（FamilyService / SessionStore /
/// LocationService / ZhongtaiService）实际使用的模型。
final class ServerContractTests: XCTestCase {
    // MARK: 夹具与清单

    private struct ContractManifest: Decodable {
        let entries: [Entry]
        struct Entry: Decodable {
            let endpoint: String
            let file: String
            let scenario: String
            let note: String
        }
    }

    /// Tests/GuardianCoreTests/../Fixtures/ServerContract/responses
    private static let responsesDir = URL(fileURLWithPath: (#filePath as NSString)
        .deletingLastPathComponent)
        .appendingPathComponent("..", isDirectory: true)
        .appendingPathComponent("Fixtures", isDirectory: true)
        .appendingPathComponent("ServerContract", isDirectory: true)
        .appendingPathComponent("responses", isDirectory: true)

    private func fixtureURL(_ file: String) -> URL {
        Self.responsesDir.appendingPathComponent(file)
    }

    private func loadManifest() throws -> ContractManifest {
        try JSONDecoder().decode(ContractManifest.self,
                                 from: Data(contentsOf: fixtureURL("index.json")))
    }

    private func envelope(_ file: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: fixtureURL(file)))
            as? [String: Any], file)
    }

    // MARK: 生产回放桩（只回放夹具字节；请求体不影响响应解码路径）

    private final class ReplayURLProtocol: URLProtocol {
        static var payload: Data?

        override class func canInit(with _: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let payload = Self.payload else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(
                url: request.url!, statusCode: 200, httpVersion: nil,
                headerFields: ["Content-Type": "application/json"])!,
                cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: payload)
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    /// 生产客户端（与 AppContainer 装配一致的默认配置：AES 测试对、tokenProvider 有会话）。
    private func makeClient() -> EncryptedAPIClient {
        let profile = DeviceProfile(phone: "iPhone15,2", model: "iPhone", systemVersion: "17.0",
                                    deviceId: "contract-fixture-device", appVersion: "1.0.0",
                                    appVersionCode: 1, prdId: "1", channel: 61,
                                    packageName: "com.hxwl.zaizem", idfa: "",
                                    digitalUnionId: "none")
        let config = EncryptedAPIClient.Config(baseURL: URL(string: "http://127.0.0.1:8000")!,
                                               aesKey: "0123456789abcdef", aesIv: "abcdef0123456789")
        return EncryptedAPIClient(config: config, adhead: AdheadBuilder(profile: profile),
                                  session: {
                                      let config = URLSessionConfiguration.ephemeral
                                      config.protocolClasses = [ReplayURLProtocol.self]
                                      return URLSession(configuration: config)
                                  }(),
                                  tokenProvider: { "session-token-placeholder" })
    }

    /// 生产解码路径回放：`EncryptedAPIClient.post` → `decodeEnvelope`。
    private func play<T: Decodable>(_ entry: ContractManifest.Entry, as type: T.Type) async throws -> T {
        ReplayURLProtocol.payload = try Data(contentsOf: fixtureURL(entry.file))
        return try await makeClient().post(entry.endpoint, body: EmptyBody(), as: type)
    }

    /// 失败包络夹具：生产路径应抛出与夹具 code 一致的 APIError（语义判定可选）。
    @discardableResult
    private func playError(_ entry: ContractManifest.Entry,
                           semantic: ((APIError) -> Bool)? = nil,
                           file: StaticString = #filePath, line: UInt = #line) async throws -> APIError {
        ReplayURLProtocol.payload = try Data(contentsOf: fixtureURL(entry.file))
        do {
            _ = try await makeClient().post(entry.endpoint, body: EmptyBody(), as: APIAny.self)
            XCTFail("\(entry.file) 应按 ok=false 抛 APIError", file: file, line: line)
            throw APIError(code: -1, message: "unreachable")
        } catch let error as APIError {
            XCTAssertEqual(error.code, try expectCode(entry.file), entry.file, file: file, line: line)
            if let semantic {
                XCTAssertTrue(semantic(error), "\(entry.file): \(error)", file: file, line: line)
            }
            return error
        }
    }

    private func expectCode(_ file: String) throws -> Int {
        try envelope(file)["code"] as? Int ?? -2
    }

    private func entry(_ endpoint: String, _ scenario: String,
                       from manifest: ContractManifest? = nil) throws -> ContractManifest.Entry {
        let manifest = try manifest ?? loadManifest()
        guard let found = manifest.entries.first(where: { $0.endpoint == endpoint && $0.scenario == scenario }) else {
            XCTFail("夹具清单缺 \(endpoint) [\(scenario)]")
            throw APIError(code: -1, message: "missing fixture")
        }
        return found
    }

    // MARK: 全量矩阵：每条夹具都过一遍生产解码路径

    /// 生产 Result 类型映射（调用点反查）。ok=true 的夹具解码必须成功；ok=false 必须抛 APIError。
    func testAllFixturesDecodeThroughProductionPath() async throws {
        let manifest = try loadManifest()
        for entry in manifest.entries {
            ReplayURLProtocol.payload = try Data(contentsOf: fixtureURL(entry.file))
            let client = makeClient()
            do {
                switch entry.endpoint {
                case APIEndpoint.familySession:
                    _ = try await client.post(entry.endpoint, body: EmptyBody(), as: SessionResult.self)
                case APIEndpoint.familyBootstrap:
                    _ = try await client.post(entry.endpoint, body: EmptyBody(), as: BootstrapResult.self)
                case APIEndpoint.familyCreate, APIEndpoint.familyJoin, APIEndpoint.familyUpdate,
                     APIEndpoint.familyInactivity, APIEndpoint.familyMembersRemove,
                     APIEndpoint.familyPlacesSave, APIEndpoint.familyPlacesDelete:
                    _ = try await client.post(entry.endpoint, body: EmptyBody(), as: FamilySnapshot.self)
                case APIEndpoint.familyLookup:
                    _ = try await client.post(entry.endpoint, body: EmptyBody(), as: LookupResult.self)
                case APIEndpoint.familyInvite:
                    _ = try await client.post(entry.endpoint, body: EmptyBody(), as: InviteResult.self)
                case APIEndpoint.familyMembersMe:
                    _ = try await client.post(entry.endpoint, body: EmptyBody(), as: User.self)
                case APIEndpoint.familyDelete:
                    _ = try await client.post(entry.endpoint, body: EmptyBody(), as: FamilyDeleteResponse.self)
                case APIEndpoint.familyLog:
                    _ = try await client.post(entry.endpoint, body: EmptyBody(), as: [FamilyLogItem].self)
                case APIEndpoint.familyLeave,
                     APIEndpoint.deviceRegister, APIEndpoint.storeVerify, APIEndpoint.storeRestore,
                     APIEndpoint.storeState, APIEndpoint.telemetryEvent, APIEndpoint.telemetryProfile,
                     APIEndpoint.telemetryEventBatch, APIEndpoint.actionReport, APIEndpoint.deviceUnion:
                    _ = try await client.post(entry.endpoint, body: EmptyBody(), as: APIAny.self)
                case APIEndpoint.locationReport:
                    _ = try await client.post(entry.endpoint, body: EmptyBody(), as: LocationReportResult.self)
                case APIEndpoint.locationTrack:
                    _ = try await client.post(entry.endpoint, body: EmptyBody(), as: TrackResult.self)
                case APIEndpoint.feedList:
                    _ = try await client.post(entry.endpoint, body: EmptyBody(), as: FeedListResult.self)
                case APIEndpoint.activityStats:
                    _ = try await client.post(entry.endpoint, body: EmptyBody(), as: StatsResult.self)
                case APIEndpoint.activityHistory:
                    _ = try await client.post(entry.endpoint, body: EmptyBody(), as: HistoryResult.self)
                case APIEndpoint.messageSend, APIEndpoint.messageReply:
                    _ = try await client.post(entry.endpoint, body: EmptyBody(), as: Message.self)
                case APIEndpoint.sosSend, APIEndpoint.sosRespond, APIEndpoint.sosGet:
                    _ = try await client.post(entry.endpoint, body: EmptyBody(), as: SOSItem.self)
                case APIEndpoint.sessionStart:
                    _ = try await client.post(entry.endpoint, body: EmptyBody(), as: SessionStartResult.self)
                case APIEndpoint.installAttribute:
                    _ = try await client.post(entry.endpoint, body: EmptyBody(), as: AttributionResult.self)
                case APIEndpoint.storeCatalog:
                    _ = try await client.post(entry.endpoint, body: EmptyBody(), as: StoreProductsResult.self)
                case APIEndpoint.storeOrder:
                    _ = try await client.post(entry.endpoint, body: EmptyBody(), as: CreateOrderResult.self)
                case APIEndpoint.supportFeedback:
                    _ = try await client.post(entry.endpoint, body: EmptyBody(), as: FeedbackResult.self)
                default:
                    XCTFail("夹具清单出现未映射的端点：\(entry.endpoint)（生产 Result 类型待反查）")
                }
            } catch let error as APIError where (try? expectCode(entry.file)) == error.code {
                // ok=false 的夹具：生产路径抛出与夹具 code 一致的 APIError，符合预期
                continue
            } catch {
                XCTFail("\(entry.file)（\(entry.endpoint) [\(entry.scenario)]）解码失败: \(error)")
            }
        }
    }

    // MARK: 会话与启动

    func testSessionFixture() async throws {
        let result = try await play(try entry(APIEndpoint.familySession, "ok"), as: SessionResult.self)
        XCTAssertEqual(result.token, "session-token-placeholder")   // 令牌占位串，非空字符串
        XCTAssertEqual(result.user.id, 4)
        XCTAssertEqual(result.user.displayName, "钱小霞")            // iOS 发拼接字符串姓名（Task 46 修复后）
        XCTAssertEqual(result.user.createdAt, 1_800_000_000_000)    // 毫秒 Int64
    }

    func testBootstrapNoFamilyFixture() async throws {
        let result = try await play(try entry(APIEndpoint.familyBootstrap, "no_family"),
                                    as: BootstrapResult.self)
        XCTAssertEqual(result.user.displayName, "李小华")
        XCTAssertNil(result.snapshot, "未加入家庭时 snapshot 为 null（README 口径）")
        XCTAssertEqual(result.pendingSos, [])
        XCTAssertEqual(result.entitlement.state, "none")
        XCTAssertEqual(result.entitlement.expiresAt, 0)
        XCTAssertEqual(result.entitlement.productId, "")
    }

    func testBootstrapWithFamilyFixture() async throws {
        let result = try await play(try entry(APIEndpoint.familyBootstrap, "with_family"),
                                    as: BootstrapResult.self)
        let snap = try XCTUnwrap(result.snapshot)
        XCTAssertEqual(snap.family.inviteCode, "520131", "创建者可见邀请码")
        XCTAssertEqual(snap.family.myRole, "parent")
        XCTAssertEqual(snap.family.memberCount, 1)
        XCTAssertTrue(snap.family.isOwner)
        XCTAssertEqual(snap.family.inactivity.hours, 12)
        XCTAssertEqual(result.entitlement.state, "active")
        XCTAssertEqual(result.entitlement.expiresAt, 1_802_592_000_000, "毫秒 Int64")
        XCTAssertEqual(result.entitlement.productId, "guard.week")
        XCTAssertEqual(result.pendingSos, [])
        XCTAssertNil(snap.members[0].latest, "尚无位置上报时 latest 为 null")
    }

    // MARK: 家庭生命周期

    func testFamilyLifecycleFixtures() async throws {
        let created = try await play(try entry(APIEndpoint.familyCreate, "ok"), as: FamilySnapshot.self)
        XCTAssertEqual(created.family.name, "幸福一家")
        XCTAssertEqual(created.family.inviteCode, "520131")
        XCTAssertEqual(created.family.memberCount, 1)
        XCTAssertEqual(created.places.count, 1)
        XCTAssertEqual(created.places[0].name, "家")
        XCTAssertEqual(created.places[0].radius, 200)
        XCTAssertEqual(created.places[0].lat, 31.23)
        XCTAssertEqual(created.places[0].lng, 121.47)
        XCTAssertTrue(created.places[0].isHome)

        let joined = try await play(try entry(APIEndpoint.familyJoin, "ok"), as: FamilySnapshot.self)
        XCTAssertEqual(joined.family.inviteCode, "", "非创建者邀请码下发空串（README 口径）")
        XCTAssertEqual(joined.family.memberCount, 2)
        XCTAssertFalse(joined.family.isOwner)
        XCTAssertEqual(joined.members.map(\.role), ["parent", "child"])
        XCTAssertTrue(joined.members[1].isSelf)

        let lateJoin = try await play(try entry(APIEndpoint.familyJoin, "ok_with_latest"),
                                      as: FamilySnapshot.self)
        let parent = try XCTUnwrap(lateJoin.members.first { $0.role == "parent" && !$0.isSelf })
        let latest = try XCTUnwrap(parent.latest, "父母成员带最新位置")
        XCTAssertEqual(latest.insidePlaceIds, [1])
        XCTAssertEqual(latest.accuracy, 18.0)
        XCTAssertEqual(latest.ts, 1_799_999_970_000)

        let renamed = try await play(try entry(APIEndpoint.familyUpdate, "ok"), as: FamilySnapshot.self)
        XCTAssertEqual(renamed.family.name, "幸福之家")

        let inactivity = try await play(try entry(APIEndpoint.familyInactivity, "ok"),
                                        as: FamilySnapshot.self)
        XCTAssertEqual(inactivity.family.inactivity.enabled, true)
        XCTAssertEqual(inactivity.family.inactivity.hours, 12)
        XCTAssertEqual(inactivity.family.inactivity.sendMessage, true)
        XCTAssertEqual(inactivity.family.inactivity.message, "记得出门走走，注意身体")

        let me = try await play(try entry(APIEndpoint.familyMembersMe, "ok"), as: User.self)
        XCTAssertEqual(me.displayName, "小华")

        let invite = try await play(try entry(APIEndpoint.familyInvite, "ok"), as: InviteResult.self)
        XCTAssertEqual(invite.code, "520131")
        XCTAssertEqual(invite.memberCount, 2)

        let removed = try await play(try entry(APIEndpoint.familyMembersRemove, "ok"),
                                     as: FamilySnapshot.self)
        XCTAssertEqual(removed.family.memberCount, 3, "第四名成员被创建者移出后回到三人")
        XCTAssertFalse(removed.members.contains { $0.userId == 4 })
    }

    // MARK: 查询与权限错误码（APIError 语义判定）

    func testLookupAndErrorSemanticsFixtures() async throws {
        let lookup = try await play(try entry(APIEndpoint.familyLookup, "ok"), as: LookupResult.self)
        XCTAssertEqual(lookup.familyName, "幸福一家")
        XCTAssertEqual(lookup.memberCount, 1)

        try await playError(try entry(APIEndpoint.familyLookup, "invalid_9023")) { $0.isInviteCodeInvalid }
        try await playError(try entry(APIEndpoint.familyJoin, "no_subscription_9020")) { $0.isSubscriptionRequired }
        try await playError(try entry(APIEndpoint.familyCreate, "already_in_family_9024")) { $0.isAlreadyInFamily }
        try await playError(try entry(APIEndpoint.familyInvite, "forbidden_9025")) { $0.isForbidden }
        try await playError(try entry(APIEndpoint.familyBootstrap, "unauthenticated_9021")) { $0.isUnauthenticated }
        try await playError(try entry(APIEndpoint.familyBootstrap, "decrypt_failed_9001")) { $0.isServerError }
    }

    // MARK: 位置

    func testLocationFixtures() async throws {
        let report = try await play(try entry(APIEndpoint.locationReport, "ok"),
                                    as: LocationReportResult.self)
        XCTAssertEqual(report.accepted, 4)

        let track = try await play(try entry(APIEndpoint.locationTrack, "ok"), as: TrackResult.self)
        let latest = try XCTUnwrap(track.latest)
        XCTAssertEqual(latest.placeName, "家", "最新位置在围栏内时下发地点名")
        XCTAssertEqual(latest.lat, 31.23)
        XCTAssertEqual(latest.acc, 18.0)
        XCTAssertEqual(latest.ts, 1_799_999_970_000)
        XCTAssertEqual(track.points.count, 4)
        XCTAssertEqual(track.points.map(\.ts), [1_799_999_880_000, 1_799_999_910_000,
                                                1_799_999_940_000, 1_799_999_970_000])
        XCTAssertEqual(track.segments.count, 1, "点间隔 30 秒内不分段")
        XCTAssertEqual(track.serverTime, 1_800_000_000_000)

        let empty = try await play(try entry(APIEndpoint.locationTrack, "no_points"), as: TrackResult.self)
        XCTAssertNil(empty.latest)
        XCTAssertTrue(empty.points.isEmpty)
        XCTAssertTrue(empty.segments.isEmpty)
        XCTAssertNil(empty.itineraryStatus, "≤ V4.12.5 服务端无 visits 字段 → 页面退回 sections 渲染")

        // V4.12.6 今日行程 · 地点汇总
        let v4126 = try await play(try entry(APIEndpoint.locationTrack, "v4126_itinerary"), as: TrackResult.self)
        XCTAssertEqual(v4126.itineraryStatus, "ok")
        XCTAssertEqual(v4126.visits.map(\.kind), [.stay])
        XCTAssertEqual(v4126.visits.first?.name, "家")
        XCTAssertEqual(v4126.visits.first?.durationMs, 90_000)
        XCTAssertTrue(v4126.itineraryEdges.isEmpty, "停留不画移动边")

        try await playError(try entry(APIEndpoint.locationTrack, "not_parent_9028")) { $0.isBusinessInvalid }
    }

    // MARK: 动态

    func testFeedFixtures() async throws {
        let empty = try await play(try entry(APIEndpoint.feedList, "empty"), as: FeedListResult.self)
        XCTAssertTrue(empty.items.isEmpty)
        XCTAssertEqual(empty.pendingSos, [])

        let feed = try await play(try entry(APIEndpoint.feedList, "with_data"), as: FeedListResult.self)
        XCTAssertEqual(feed.pendingSos, [2], "pendingSos 是 sosId 整数数组（README 注意项）")
        XCTAssertEqual(feed.items.first?.kind, "sos", "待响应 SOS 置顶")
        XCTAssertEqual(feed.items.first?.sosId, 2)
        XCTAssertEqual(feed.items.first?.state, "待响应")
        XCTAssertTrue(feed.items.contains { $0.kind == "greet" && $0.canReply == false && $0.isSelf })
        XCTAssertTrue(feed.items.contains { $0.kind == "peace" && $0.canReply == true })
        XCTAssertTrue(feed.items.contains {
            $0.kind == "place" && $0.place?.action == "out" && $0.place?.placeName == "家"
        })
        XCTAssertTrue(feed.items.contains {
            $0.kind == "place" && $0.place?.action == "in" && $0.text == "王小明已回到 家"
        })
        let greet = try XCTUnwrap(feed.items.first { $0.kind == "greet" })
        XCTAssertEqual(greet.messageId, 1)
        XCTAssertEqual(greet.replied, true)
        XCTAssertEqual(greet.state, "王小明回复：好棒，注意休息")
        XCTAssertEqual(greet.at, 1_800_000_000_000, "毫秒 Int64")
        XCTAssertTrue(feed.items.allSatisfy { !$0.text.isEmpty }, "服务端拼好的展示文案")
    }

    // MARK: 统计与历史

    func testStatsFixtures() async throws {
        let stats = try await play(try entry(APIEndpoint.activityStats, "ok"), as: StatsResult.self)
        XCTAssertEqual(stats.metrics.greetSent, 1, "greetSent 统计目标父母收到的问候数")
        XCTAssertEqual(stats.metrics.greetReplied, 1)
        XCTAssertEqual(stats.metrics.peaceDays, 1)
        XCTAssertEqual(stats.metrics.outingDays, 1)
        XCTAssertEqual(stats.daily.count, 7, "近 7 天含今天")
        XCTAssertEqual(stats.daily.last?.label, "今天")
        XCTAssertEqual(stats.range.label, "01.09 – 01.15")
        XCTAssertEqual(stats.range.startMs, 1_799_424_000_000)
        XCTAssertEqual(stats.serverTime, 1_800_000_000_000)

        let noGreet = try await play(try entry(APIEndpoint.activityStats, "no_greet"), as: StatsResult.self)
        XCTAssertNil(noGreet.metrics.greetReplied, "从没收到过问候时为 null（README 口径）")

        try await playError(try entry(APIEndpoint.activityStats, "not_parent_9028")) { $0.isBusinessInvalid }
    }

    func testHistoryFixtures() async throws {
        let history = try await play(try entry(APIEndpoint.activityHistory, "ok"), as: HistoryResult.self)
        XCTAssertEqual(history.groups.count, 1)
        XCTAssertEqual(history.groups.first?.label, "今天")
        XCTAssertEqual(history.groups.first?.date, "2027-01-15", "北京时间日期键 YYYY-MM-DD")
        XCTAssertFalse(history.groups.first?.items.isEmpty ?? true)

        let filtered = try await play(try entry(APIEndpoint.activityHistory, "type_filter"),
                                      as: HistoryResult.self)
        XCTAssertTrue(filtered.groups.flatMap(\.items).allSatisfy { $0.kind == "sos" })
    }

    // MARK: 消息

    func testMessageFixtures() async throws {
        let greet = try await play(try entry(APIEndpoint.messageSend, "greet"), as: Message.self)
        XCTAssertEqual(greet.kind, "greet", "子女发出 → 问候")
        XCTAssertEqual(greet.body, "爸妈我今天一切都好")
        XCTAssertEqual(greet.reply, "", "未回复为空串")
        XCTAssertEqual(greet.repliedAt, 0, "未回复为 0")
        XCTAssertEqual(greet.origin, "manual")
        XCTAssertEqual(greet.canReply, false, "发送者不是收件人")
        XCTAssertEqual(greet.createdAt, 1_800_000_000_000)

        let reply = try await play(try entry(APIEndpoint.messageReply, "ok"), as: Message.self)
        XCTAssertEqual(reply.reply, "好棒，注意休息")
        XCTAssertEqual(reply.canReply, true, "回复响应里表示「你是收件人」")
        XCTAssertEqual(reply.repliedAt, 1_800_000_000_000)

        let peace = try await play(try entry(APIEndpoint.messageSend, "peace"), as: Message.self)
        XCTAssertEqual(peace.kind, "peace", "父母发出 → 报平安")

        try await playError(try entry(APIEndpoint.messageSend, "not_member_9028")) { $0.isBusinessInvalid }
    }

    // MARK: SOS

    func testSOSFixtures() async throws {
        let withLocation = try await play(try entry(APIEndpoint.sosSend, "with_location"), as: SOSItem.self)
        XCTAssertTrue(withLocation.hasLocation)
        XCTAssertEqual(withLocation.lat, 31.23)
        XCTAssertEqual(withLocation.lng, 121.47)
        XCTAssertEqual(withLocation.acc, 15)
        XCTAssertEqual(withLocation.locationAt, 1_799_999_990_000)
        XCTAssertEqual(withLocation.state, "pending")
        XCTAssertTrue(withLocation.isSelf)
        XCTAssertFalse(withLocation.canRespond)

        let noLocation = try await play(try entry(APIEndpoint.sosSend, "no_location"), as: SOSItem.self)
        XCTAssertFalse(noLocation.hasLocation)
        XCTAssertNil(noLocation.lat, "hasLocation=false 时 lat/lng/acc 键仍下发、值为 null（R-iOS-11）")
        XCTAssertNil(noLocation.lng)
        XCTAssertNil(noLocation.acc)
        XCTAssertEqual(noLocation.locationAt, 0)
        XCTAssertEqual(noLocation.userName, "赵小刚")

        let responded = try await play(try entry(APIEndpoint.sosRespond, "ok"), as: SOSItem.self)
        XCTAssertEqual(responded.state, "responded")
        XCTAssertEqual(responded.responderId, 2)
        XCTAssertEqual(responded.responderName, "小华", "响应人称呼为其最新资料（members/me 改过）")
        XCTAssertEqual(responded.respondedAt, 1_800_000_000_000)
        XCTAssertFalse(responded.canRespond)

        let pending = try await play(try entry(APIEndpoint.sosGet, "pending"), as: SOSItem.self)
        XCTAssertEqual(pending.id, 2)
        XCTAssertTrue(pending.canRespond, "相对查看者（非发起人）可响应")
        XCTAssertFalse(pending.isSelf)

        let viewed = try await play(try entry(APIEndpoint.sosGet, "responded"), as: SOSItem.self)
        XCTAssertEqual(viewed.state, "responded")

        try await playError(try entry(APIEndpoint.sosRespond, "not_pending_9027")) { $0.isSOSNotPending }
        try await playError(try entry(APIEndpoint.sosSend, "not_parent_9028")) { $0.isBusinessInvalid }
    }

    // MARK: 家庭消息与地点

    func testFamilyLogAndPlaceFixtures() async throws {
        let log = try await play(try entry(APIEndpoint.familyLog, "ok"), as: [FamilyLogItem].self)
        XCTAssertFalse(log.isEmpty)
        XCTAssertTrue(log.contains { $0.title == "家庭名称已修改" && $0.detail == "幸福之家" })
        XCTAssertTrue(log.contains { $0.title == "李小华加入了家庭" })
        XCTAssertTrue(log.allSatisfy { $0.createdAt > 0 }, "毫秒 Int64")

        let saved = try await play(try entry(APIEndpoint.familyPlacesSave, "new_place"),
                                   as: FamilySnapshot.self)
        let park = try XCTUnwrap(saved.places.first { $0.name == "公园" })
        XCTAssertEqual(park.radius, 300)
        XCTAssertEqual(park.lat, 31.24)
        XCTAssertFalse(park.isHome)

        let editedHome = try await play(try entry(APIEndpoint.familyPlacesSave, "edit_home"),
                                        as: FamilySnapshot.self)
        let home = try XCTUnwrap(editedHome.places.first { $0.isHome })
        XCTAssertEqual(home.name, "家", "「家」名称不可改")
        XCTAssertEqual(home.address, "幸福小区 3 号楼")

        let deleted = try await play(try entry(APIEndpoint.familyPlacesDelete, "ok"),
                                     as: FamilySnapshot.self)
        XCTAssertFalse(deleted.places.contains { $0.name == "公园" })
    }

    // MARK: 设备与空 result 接口（APIAny：result 为 null 也要走通）

    func testNullResultFixturesDecodeAsAPIAny() async throws {
        for endpoint in [APIEndpoint.deviceRegister, APIEndpoint.familyLeave] {
            _ = try await play(try entry(endpoint, "ok"), as: APIAny.self)   // result null → APIAny 短路返回
        }
    }

    // MARK: 天枢代理（测试替身返回空 data：全可选字段模型必须能解码）

    func testTianxuProxyFixtures() async throws {
        let sessionStart = try await play(try entry(APIEndpoint.sessionStart, "ok"),
                                          as: SessionStartResult.self)
        XCTAssertNil(sessionStart.userId)
        XCTAssertNil(sessionStart.newUser)
        XCTAssertNil(sessionStart.accessToken)

        let attribution = try await play(try entry(APIEndpoint.installAttribute, "ok"),
                                         as: AttributionResult.self)
        XCTAssertNil(attribution.activityChannel)
        XCTAssertNil(attribution.isAttributionSuccess)

        let catalog = try await play(try entry(APIEndpoint.storeCatalog, "ok"),
                                     as: StoreProductsResult.self)
        XCTAssertNil(catalog.purchaseCommodities)

        let order = try await play(try entry(APIEndpoint.storeOrder, "ok"), as: CreateOrderResult.self)
        XCTAssertNil(order.orderId)

        let feedback = try await play(try entry(APIEndpoint.supportFeedback, "ok"),
                                      as: FeedbackResult.self)
        XCTAssertEqual(feedback.id, 1, "意见反馈返回自增 id")

        for proxy in [APIEndpoint.storeVerify, APIEndpoint.storeRestore, APIEndpoint.storeState,
                      APIEndpoint.telemetryEvent, APIEndpoint.telemetryProfile,
                      APIEndpoint.telemetryEventBatch, APIEndpoint.actionReport,
                      APIEndpoint.deviceUnion] {
            _ = try await play(try entry(proxy, "ok"), as: APIAny.self)
        }
    }
}
