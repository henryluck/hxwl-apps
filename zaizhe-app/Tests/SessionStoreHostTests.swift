import XCTest
import Capabilities
import CoreKit
import GuardianCore

/// [sim] 宿主测试：SessionStore 用 URLProtocol 桩打 bootstrap 往返与 9021 清会话。
/// SIM_READY=0 时整体 SKIPPED(sim)，不得假装跑过。

@MainActor
final class SessionStoreHostTests: XCTestCase {

    /// 桩后端：明文包络（EncryptedAPIClient 支持明文联调口径）；可切 9021 / snapshot=nil。
    final class BootstrapStub: URLProtocol {
        static var respondUnauthenticated = false
        static var snapshotNil = false
        static var requestCount = 0
        static var sawTokenInBody = false

        static func reset() {
            respondUnauthenticated = false
            snapshotNil = false
            requestCount = 0
            sawTokenInBody = false
        }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            Self.requestCount += 1
            // 解密请求体确认 token 在 body（协议：body = AES({"data":…, "token":…})）。
            // httpBody 经 URLProtocol 常为 nil（内容挪到 httpBodyStream）——兜底读流
            //（与 Sources/UITestSupport.swift 的 requestBody 同口径，Task 47 实测）。
            let body = Self.readBody(request)
            if let cipher = String(data: body, encoding: .utf8),
               // 收尾 Task 44 后裸名无歧义（Capabilities 同名遗留件已删）
               let payload = try? TianxAES.decryptBase64(cipher,
                                                         key: "0123456789abcdef",
                                                         iv: "abcdef0123456789") as? [String: Any],
               let token = payload["token"] as? String, !token.isEmpty {
                Self.sawTokenInBody = true
            }

            let user = """
            {"id": 1, "displayName": "测试我", "phone": "", "createdAt": 1700000000000}
            """
            let snapshot = """
            {"serverTime": 1700000000000,
             "me": \(user),
             "family": {"id": 1, "name": "测试之家", "inviteCode": "654321", "memberCount": 1,
                        "isOwner": true, "myRole": "parent", "createdAt": 1700000000000,
                        "inactivity": {"enabled": false, "hours": 12, "sendMessage": true, "message": "测试提醒"}},
             "places": [],
             "members": [{"userId": 1, "displayName": "测试我", "phone": "", "role": "parent",
                          "joinedAt": 1700000000000, "isOwner": true, "isSelf": true, "latest": null}]}
            """
            let result = Self.snapshotNil
                ? """
                {"user": \(user), "snapshot": null, "pendingSos": [],
                 "entitlement": {"state": "none", "expiresAt": 0, "productId": ""}}
                """
                : """
                {"user": \(user), "snapshot": \(snapshot), "pendingSos": [],
                 "entitlement": {"state": "none", "expiresAt": 0, "productId": ""}}
                """
            let envelope: String
            if Self.respondUnauthenticated {
                envelope = #"{"ok": false, "code": 9021, "message": "未登录或会话失效"}"#
            } else {
                envelope = #"{"ok": true, "code": 0, "message": "", "result": "# + result + "}"
            }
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

    private var client: EncryptedAPIClient!

    override func setUpWithError() throws {
        BootstrapStub.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [BootstrapStub.self]
        let session = URLSession(configuration: config)
        client = EncryptedAPIClient(
            config: .init(baseURL: URL(string: "http://127.0.0.1:8000")!,
                          aesKey: "0123456789abcdef", aesIv: "abcdef0123456789"),
            adhead: AdheadBuilder(profile: DeviceProfile(phone: "iPhone15,2", model: "iPhone",
                                                         systemVersion: "17.0",
                                                         deviceId: "d3b07384d11300ec0000aaaf02f9bf01",
                                                         appVersion: "1.0.0", appVersionCode: 1,
                                                         prdId: "TEST_PRD", channel: 61,
                                                         packageName: "com.hxwl.zaizem",
                                                         idfa: "", digitalUnionId: "none")),
            session: session,
            // 生产装配同款（AppContainer：tokenProvider 直读 Keychain）——不传则默认
            // { nil }，bootstrap 恒抛 9021 并清 Keychain，用例必挂（Task 47 模拟器实测）
            tokenProvider: SessionStore.keychainTokenProvider)
        KeychainStore.set("test-session-token", for: SessionStore.tokenKey)
    }

    override func tearDownWithError() throws {
        KeychainStore.remove(SessionStore.tokenKey)
    }

    func testBootstrapBuildsInFamilyStateFromSnapshot() async throws {
        let store = SessionStore(client: client)
        await store.bootstrap()
        XCTAssertEqual(BootstrapStub.requestCount, 1)
        XCTAssertTrue(BootstrapStub.sawTokenInBody, "bootstrap 请求体携带会话令牌")
        XCTAssertEqual(store.state, .inFamily(role: .parent))
        XCTAssertEqual(store.user?.id, 1)
        XCTAssertEqual(store.snapshot?.family.inviteCode, "654321")
    }

    func testBootstrapNoSnapshotGoesNoFamily() async throws {
        BootstrapStub.snapshotNil = true
        let store = SessionStore(client: client)
        await store.bootstrap()
        XCTAssertEqual(store.state, .noFamily, "snapshot == nil → 未加入家庭")
        XCTAssertNil(store.snapshot)
    }

    func testBootstrapClearsSessionOn9021() async throws {
        BootstrapStub.respondUnauthenticated = true
        let store = SessionStore(client: client)
        await store.bootstrap()
        XCTAssertEqual(store.state, .notLoggedIn, "9021 → 清令牌回未登录（契约 §5）")
        XCTAssertFalse(store.hasToken, "令牌已从 Keychain 清除")
    }

    func testNoTokenSkipsRequestAndGoesNotLoggedIn() async throws {
        KeychainStore.remove(SessionStore.tokenKey)
        let store = SessionStore(client: client)
        await store.bootstrap()
        XCTAssertEqual(store.state, .notLoggedIn)
        XCTAssertEqual(BootstrapStub.requestCount, 0, "无令牌不发网络请求")
    }

    func testSignInAndSignOut() {
        let store = SessionStore(client: client)
        store.signIn(token: "fresh-token", user: User(id: 2, displayName: "新用户",
                                                       phone: "", createdAt: 1_700_000_000_000))
        XCTAssertEqual(store.state, .noFamily, "登录后默认未加入家庭")
        XCTAssertTrue(store.hasToken)
        store.apply(snapshot: FamilySnapshotFixture.anyParent)
        XCTAssertEqual(store.state, .inFamily(role: .parent))
        store.signOut()
        XCTAssertEqual(store.state, .notLoggedIn)
        XCTAssertFalse(store.hasToken)
    }

    // MARK: - 测试反馈 12.24 表 row=21：令牌失效换匿名时不得闪「创建家庭」页

    /// reestablish 与 signOut 的区别：清令牌/快照相同，但状态回 .unknown（根视图停加载页）。
    func testReestablishKeepsUnknownSoRootNeverShowsUnjoinedHome() {
        let store = SessionStore(client: client)
        store.signIn(token: "t", user: User(id: 2, displayName: "x", phone: "", createdAt: 1))
        store.apply(snapshot: FamilySnapshotFixture.anyParent)
        store.reestablish()
        XCTAssertFalse(store.hasToken)
        XCTAssertNil(store.snapshot)
        XCTAssertEqual(store.state, .unknown, "reestablish 状态回 .unknown，不落 .notLoggedIn")
    }

    /// 9021 场景：令牌失效 → 匿名登录拿回同一账号 → 同一次 bootstrap 内拉到快照 →
    /// 直接 .inFamily。全程不出现 .noFamily（否则根视图会闪一帧「创建我的家庭」）。
    func test9021ThenAnonymousWithFamilyNeverPassesThroughNoFamily() async throws {
        BootstrapStub.respondUnauthenticated = true
        BootstrapStub.snapshotNil = false
        let store = SessionStore(client: client)
        var seen: [SessionState] = []
        let cancellable = store.$state.sink { seen.append($0) }
        defer { cancellable.cancel() }
        store.anonymousSignIn = { [weak store] in
            // 模拟 AccountService：匿名登录成功后置新令牌（9021 桩只对首个旧令牌生效）
            BootstrapStub.respondUnauthenticated = false
            // 与 AccountService.signInAnonymously 同口径：resolveState=false 不落 .noFamily
            store?.signIn(token: "anon-token", user: User(id: 6, displayName: "家人6", phone: "",
                                                          createdAt: 1_700_000_000_000), resolveState: false)
            return User(id: 6, displayName: "家人6", phone: "", createdAt: 1_700_000_000_000)
        }
        await store.bootstrap()
        XCTAssertEqual(store.state, .inFamily(role: .parent), "匿名登录拿回同一账号的家庭")
        XCTAssertTrue(store.hasToken)
        XCTAssertFalse(seen.contains(.noFamily),
                       "状态序列不得经过 .noFamily（会闪创建页）；实际：\(seen)")
    }

    // MARK: - 修复轮 E3：bootstrap 重入防护

    func testConcurrentBootstrapIssuesSingleRequest() async throws {
        let store = SessionStore(client: client)
        async let first: Void = store.bootstrap()
        async let second: Void = store.bootstrap()
        _ = await (first, second)
        XCTAssertEqual(BootstrapStub.requestCount, 1, "并发 bootstrap（启动 + 网络恢复重试）只发一次请求")
        XCTAssertEqual(store.state, .inFamily(role: .parent))
    }

    // MARK: - 修复轮 F2：资料单点更新写穿

    func testApplyUserUpdatesOnlyUserLeavingSnapshotAndStateIntact() {
        let store = SessionStore(client: client)
        store.signIn(token: "fresh-token", user: User(id: 2, displayName: "旧称呼",
                                                      phone: "", createdAt: 1_700_000_000_000))
        store.apply(snapshot: FamilySnapshotFixture.anyParent)
        XCTAssertEqual(store.user?.displayName, "测试我", "apply(snapshot:) 会用快照 me 覆盖 user")

        store.apply(user: User(id: 2, displayName: "新称呼", phone: "", createdAt: 1_700_000_000_000))
        XCTAssertEqual(store.user?.displayName, "新称呼", "apply(user:) 写穿资料（updateMe 之后立即生效）")
        XCTAssertEqual(store.state, .inFamily(role: .parent), "会话状态不受影响")
        // c33a0cd「头像刷新」：apply(user:) 同步写穿 snapshot.me，首页/成员条立即显示新称呼，
        // 不必等下次快照拉取。
        XCTAssertEqual(store.snapshot?.me.displayName, "新称呼", "apply(user:) 同步写穿快照 me（头像/称呼立即生效）")
        XCTAssertEqual(store.snapshot?.members.first { $0.isSelf }?.displayName, "新称呼",
                       "成员列表里的自己同步刷新")
        XCTAssertTrue(store.hasToken, "令牌不受影响")
    }
}

/// 快照夹具（全假值）。响应模型只有 User 暴露 public init（-a12.md），
/// 其余用 Decodable 从 JSON 构造。
enum FamilySnapshotFixture {
    static let json = """
    {"serverTime": 1700000000000,
     "me": {"id": 1, "displayName": "测试我", "phone": "", "createdAt": 1700000000000},
     "family": {"id": 1, "name": "测试之家", "inviteCode": "654321", "memberCount": 1,
                "isOwner": true, "myRole": "parent", "createdAt": 1700000000000,
                "inactivity": {"enabled": false, "hours": 12, "sendMessage": true, "message": "测试提醒"}},
     "places": [],
     "members": [{"userId": 1, "displayName": "测试我", "phone": "", "role": "parent",
                  "joinedAt": 1700000000000, "isOwner": true, "isSelf": true, "latest": null}]}
    """

    static var anyParent: FamilySnapshot {
        try! JSONDecoder().decode(FamilySnapshot.self, from: Data(json.utf8))
    }
}
