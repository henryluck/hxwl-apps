import XCTest
import Capabilities
import CoreKit
import GuardianCore
@testable import Zaizhe

/// Task 29：family/session 与 bootstrap 往返、FamilyService 请求体断言、9020/9021 分支。
/// URLProtocol 桩：解密请求体（AES 信封 {"data":…, "token":…}）断言字段，回明文包络
/// （EncryptedAPIClient 对无 "enc" 键的响应按明文包络解析）。
@MainActor
final class AccountFamilyServiceTests: XCTestCase {
    // nonisolated：StubURLProtocol 的 startLoading 是非隔离上下文，直读 @MainActor
    // 静态属性是新编译器告警（Swift 6 是错误）；两个常量是值类型，跨隔离安全
    private nonisolated static let aesKey = "0123456789abcdef"
    private nonisolated static let aesIv = "abcdef0123456789"

    /// 请求拦截：handler(requestPath, decryptedBodyDict) -> (HTTP status, response data)
    private final class StubURLProtocol: URLProtocol {
        static var handler: ((String, [String: Any]) throws -> (Int, Data))?

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let handler = Self.handler else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            do {
                let bodyData = Self.requestBody(of: request)
                var decrypted: [String: Any] = [:]
                let cipher = String(decoding: bodyData, as: UTF8.self)
                if !cipher.isEmpty,
                   let payload = try? GuardianCore.TianxAES.decryptBase64(
                       // 嵌套类型里 Self 指向 StubURLProtocol，外层静态成员须显式写出类型名
                       cipher, key: AccountFamilyServiceTests.aesKey,
                       iv: AccountFamilyServiceTests.aesIv)
                       as? [String: Any] {
                    decrypted = (payload["data"] as? [String: Any]) ?? [:]
                    decrypted["__token__"] = payload["token"]
                }
                let (status, data) = try handler(request.url?.path ?? "", decrypted)
                let response = HTTPURLResponse(url: request.url!, statusCode: status,
                                               httpVersion: nil, headerFields: nil)!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }

        override func stopLoading() {}

        /// URLSession 走 URLProtocol 时 httpBody 为 nil，须从 httpBodyStream 读
        static func requestBody(of request: URLRequest) -> Data {
            if let body = request.httpBody { return body }
            guard let stream = request.httpBodyStream else { return Data() }
            stream.open()
            defer { stream.close() }
            var data = Data()
            let bufferSize = 4096
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
            defer { buffer.deallocate() }
            while stream.hasBytesAvailable {
                let read = stream.read(buffer, maxLength: bufferSize)
                if read <= 0 { break }
                data.append(buffer, count: read)
            }
            return data
        }
    }

    /// 明文包络响应
    private static func envelope(_ result: [String: Any]) -> (Int, Data) {
        let payload: [String: Any] = ["ok": true, "code": 0, "message": "", "result": result]
        return (200, try! JSONSerialization.data(withJSONObject: payload))
    }

    private static func errorEnvelope(code: Int, message: String) -> (Int, Data) {
        let payload: [String: Any] = ["ok": false, "code": code, "message": message]
        return (200, try! JSONSerialization.data(withJSONObject: payload))
    }

    private func makeAPI(token: String? = nil) -> GuardianCore.EncryptedAPIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let profile = DeviceProfile(
            phone: "iPhone15,2", model: "iPhone", systemVersion: "17.0.0",
            deviceId: "00000000-0000-0000-0000-000000000001", appVersion: "1.0.0",
            appVersionCode: 1, prdId: "TEST_PRD_ID", channel: 61,
            packageName: "com.hxwl.zaizem", idfa: "", digitalUnionId: "none")
        let adhead = AdheadBuilder(profile: profile)
        let config = GuardianCore.EncryptedAPIClient.Config(
            baseURL: URL(string: "http://127.0.0.1:1")!, aesKey: Self.aesKey, aesIv: Self.aesIv)
        return GuardianCore.EncryptedAPIClient(
            config: config, adhead: adhead, session: session,
            tokenProvider: { token })
    }

    /// 真实 SessionStore（final 类直接构造；令牌进 Keychain，tearDown 清理）
    private func makeSession(token: String? = nil) -> SessionStore {
        SessionStore(client: makeAPI(token: token))
    }

    @MainActor
    private func makeFamilyService(session: SessionStore,
                                   entitlement: (any EntitlementRefreshing)? = nil) -> FamilyService {
        FamilyService(api: makeAPI(token: "fake-session-jwt"), session: session, entitlement: entitlement)
    }

    private let snapshotJSON: [String: Any] = [
        "serverTime": 1_700_000_300_000,
        "me": ["id": 1, "displayName": "妈妈", "phone": "", "createdAt": 1_700_000_000_000],
        "family": ["id": 10, "name": "我的家庭", "inviteCode": "123456", "memberCount": 2,
                   "isOwner": true, "myRole": "parent", "createdAt": 1_700_000_000_000,
                   "inactivity": ["enabled": false, "hours": 12, "sendMessage": false, "message": ""]],
        "places": [],
        "members": [["userId": 1, "displayName": "妈妈", "phone": "", "role": "parent",
                     "joinedAt": 1_700_000_000_000, "isOwner": true, "isSelf": true,
                     "latest": NSNull()]],   // NSNull：JSONSerialization 需要，nil 会告警且序列化崩溃
    ]

    override func tearDown() {
        StubURLProtocol.handler = nil
        KeychainStore.remove(SessionStore.tokenKey)   // 测试令牌不残留
        KeychainStore.remove("zaizhe.appleSub")       // F4：appleSub 同样不残留
        super.tearDown()
    }

    // MARK: family/session（AccountService.signIn 链路 → 真实 SessionStore）

    func testFamilySessionRoundTripStoresTokenInSessionStore() async throws {
        StubURLProtocol.handler = { path, body in
            XCTAssertEqual(path, "/api/v1/family/session")
            XCTAssertEqual(body["identityToken"] as? String, "fake-identity-token")
            XCTAssertEqual(body["name"] as? String, "王小明")
            XCTAssertNil(body["__token__"], "公开请求不带 token 键")
            return Self.envelope([
                "token": "fake-session-jwt",
                "user": ["id": 7, "displayName": "王小明", "phone": "", "createdAt": 1_700_000_000_000],
            ])
        }
        let sessionStore = makeSession()
        let account = AccountService(api: makeAPI(), session: sessionStore)
        let user = try await account.signIn(identityToken: "fake-identity-token",
                                            name: "王小明", appleSub: "fake-apple-sub")
        XCTAssertEqual(user.id, 7)
        XCTAssertEqual(sessionStore.user?.id, 7, "signIn 后 session.user 已写入")
        XCTAssertEqual(sessionStore.state, .noFamily, "登录后默认未加入家庭（SessionStore 语义）")
        XCTAssertTrue(sessionStore.hasToken, "令牌已入 Keychain")
    }

    // MARK: bootstrap 往返（带 token；快照写穿 SessionStore）

    func testBootstrapRoundTripWritesThroughToSessionStore() async throws {
        StubURLProtocol.handler = { path, body in
            XCTAssertEqual(path, "/api/v1/family/bootstrap")
            XCTAssertEqual(body["__token__"] as? String, "fake-session-jwt", "会话请求 body 带 token")
            return Self.envelope([
                "user": ["id": 1, "displayName": "妈妈", "phone": "", "createdAt": 1_700_000_000_000],
                "snapshot": self.snapshotJSON,
                "pendingSos": [["id": 5, "userId": 2, "userName": "爸爸", "lat": NSNull(), "lng": NSNull(),
                                "acc": NSNull(), "locationAt": 0, "hasLocation": false,
                                "state": "pending", "createdAt": 1_700_000_100_000,
                                "responderId": NSNull(), "responderName": NSNull(), "respondedAt": 0,
                                "isSelf": false, "canRespond": true]],   // NSNull 同上
                "entitlement": ["state": "active", "expiresAt": 1_800_000_000_000,
                                "productId": "com.hxwl.zaizem.guard.year"],
            ])
        }
        KeychainStore.set("fake-session-jwt", for: SessionStore.tokenKey)   // bootstrap 需要令牌
        let sessionStore = makeSession(token: "fake-session-jwt")
        let service = makeFamilyService(session: sessionStore)
        let result = try await service.bootstrap()
        XCTAssertEqual(result.snapshot?.family.inviteCode, "123456")
        // 写穿断言：FamilyService 不自持副本，RootView 读的就是这些
        XCTAssertEqual(sessionStore.snapshot?.family.inviteCode, "123456")
        XCTAssertEqual(sessionStore.user?.id, 1)
        XCTAssertEqual(sessionStore.state, .inFamily(role: .parent))
        XCTAssertEqual(service.snapshot?.family.inviteCode, "123456", "便捷属性读 session.snapshot")
        XCTAssertEqual(service.entitlement?.state, "active")
        XCTAssertEqual(service.pendingSos.map(\.id), [5])
        XCTAssertEqual(service.myRole, .parent)
        XCTAssertTrue(service.isOwner)
    }

    // MARK: FamilyService 请求体断言（抽查 join / sos / places / device / message）

    func testJoinSendsCodeAndRoleAndWritesThrough() async throws {
        StubURLProtocol.handler = { path, body in
            XCTAssertEqual(path, "/api/v1/family/join")
            XCTAssertEqual(body["code"] as? String, "123456")
            XCTAssertEqual(body["role"] as? String, "parent")
            return Self.envelope(self.snapshotJSON)
        }
        KeychainStore.set("fake-session-jwt", for: SessionStore.tokenKey)
        let sessionStore = makeSession(token: "fake-session-jwt")
        let service = makeFamilyService(session: sessionStore)
        let snap = try await service.joinFamily(code: "123456", role: .parent)
        XCTAssertEqual(snap.family.name, "我的家庭")
        XCTAssertEqual(sessionStore.state, .inFamily(role: .parent), "join 快照写穿 SessionStore")
    }

    func testSendSOSWithoutLocationOmitsCoordinateKeys() async throws {
        StubURLProtocol.handler = { path, body in
            XCTAssertEqual(path, "/api/v1/sos/send")
            XCTAssertNil(body["lat"])
            XCTAssertNil(body["lng"])
            XCTAssertNil(body["acc"])
            XCTAssertEqual((body["ts"] as? NSNumber)?.int64Value ?? 0, 1_700_000_000_000)
            return Self.envelope(["id": 5, "userId": 1, "userName": "妈妈", "lat": NSNull(), "lng": NSNull(),
                                  "acc": NSNull(), "locationAt": 0, "hasLocation": false,
                                  "state": "pending", "createdAt": 1_700_000_100_000,
                                  "responderId": NSNull(), "responderName": NSNull(), "respondedAt": 0,
                                  "isSelf": true, "canRespond": false])   // NSNull 同上
        }
        KeychainStore.set("fake-session-jwt", for: SessionStore.tokenKey)
        let service = makeFamilyService(session: makeSession(token: "fake-session-jwt"))
        let sos = try await service.sendSOS(lat: nil, lng: nil, acc: nil, ts: 1_700_000_000_000)
        XCTAssertTrue(sos.isSelf)
    }

    func testSavePlaceSendsFields() async throws {
        StubURLProtocol.handler = { path, body in
            XCTAssertEqual(path, "/api/v1/family/places/save")
            XCTAssertEqual(body["name"] as? String, "菜市场")
            XCTAssertEqual(body["address"] as? String, "测试路 2 号")
            XCTAssertEqual((body["lat"] as? NSNumber)?.doubleValue ?? 0, 39.91, accuracy: 0.0001)
            XCTAssertEqual((body["radius"] as? NSNumber)?.intValue, 100)
            XCTAssertNil(body["id"], "新建不带 id")
            return Self.envelope(self.snapshotJSON)
        }
        KeychainStore.set("fake-session-jwt", for: SessionStore.tokenKey)
        let service = makeFamilyService(session: makeSession(token: "fake-session-jwt"))
        _ = try await service.savePlace(PlaceSaveRequest(id: nil, name: "菜市场",
                                                         address: "测试路 2 号",
                                                         lat: 39.91, lng: 116.41, radius: 100))
    }

    func testRegisterDeviceSendsFields() async throws {
        StubURLProtocol.handler = { path, body in
            XCTAssertEqual(path, "/api/v1/device/register")
            XCTAssertEqual(body["pushToken"] as? String, "fake-device-token")
            XCTAssertEqual(body["pushEnv"] as? String, "sandbox")
            XCTAssertEqual(body["model"] as? String, "iPhone")
            return Self.envelope([:])
        }
        KeychainStore.set("fake-session-jwt", for: SessionStore.tokenKey)
        let service = makeFamilyService(session: makeSession(token: "fake-session-jwt"))
        try await service.registerDevice(DeviceRegisterRequest(
            pushToken: "fake-device-token", pushEnv: "sandbox", model: "iPhone",
            systemVersion: "17.0.0", appVersion: "1.0.0"))
    }

    func testSendMessageBody() async throws {
        StubURLProtocol.handler = { path, body in
            XCTAssertEqual(path, "/api/v1/message/send")
            XCTAssertEqual((body["toUserId"] as? NSNumber)?.intValue, 3)
            XCTAssertEqual(body["text"] as? String, "吃过啦")
            return Self.envelope(["id": 9, "kind": "greet", "senderId": 1, "recipientId": 3,
                                  "body": "吃过啦", "origin": "manual", "reply": "",
                                  "repliedAt": 0, "createdAt": 1_700_000_200_000,
                                  "canReply": false])
        }
        KeychainStore.set("fake-session-jwt", for: SessionStore.tokenKey)
        let service = makeFamilyService(session: makeSession(token: "fake-session-jwt"))
        let message = try await service.sendMessage(toUserId: 3, text: "吃过啦")
        XCTAssertEqual(message.id, 9)
    }

    // MARK: 9020 / 9021 统一处理（契约 §5）

    func testUnauthenticatedSignsOutSession() async {
        StubURLProtocol.handler = { _, _ in
            Self.errorEnvelope(code: 9021, message: "会话失效")
        }
        let sessionStore = makeSession(token: "fake-session-jwt")
        let service = makeFamilyService(session: sessionStore)
        do {
            _ = try await service.bootstrap()
            XCTFail("应抛 APIError(9021)")
        } catch let error as APIError {
            XCTAssertTrue(error.isUnauthenticated)
            XCTAssertEqual(sessionStore.state, .notLoggedIn, "9021 → session.signOut() 清会话")
            XCTAssertFalse(sessionStore.hasToken, "令牌已从 Keychain 清除")
        } catch {
            XCTFail("错误类型应为 APIError: \(error)")
        }
    }

    func testSubscriptionRequiredRefreshesEntitlementBeforeRethrow() async {
        StubURLProtocol.handler = { _, _ in
            Self.errorEnvelope(code: 9020, message: "需要有效订阅")
        }
        let fake = FakePayService()
        let service = makeFamilyService(session: makeSession(token: "fake-session-jwt"),
                                        entitlement: EntitlementStore(pay: fake))
        do {
            _ = try await service.feedList(limit: nil)
            XCTFail("应抛 APIError(9020)")
        } catch let error as APIError {
            XCTAssertTrue(error.isSubscriptionRequired)
            XCTAssertEqual(fake.refreshCalls, 1, "9020 先刷新一次权益")
        } catch {
            XCTFail("错误类型应为 APIError: \(error)")
        }
    }

    // MARK: 修复轮 F1：9020 刷新返回即读到新权益（refresh 内联 sync，不等下一轮 runloop）

    /// 测试内可变权益桩：refreshEntitlement() 翻转订阅态（模拟 9020 复核期间 StoreKit 到账）。
    /// 写法同 EntitlementStoreHostTests.MutablePayStub（嵌套类继承 @MainActor 隔离）。
    private final class FlippingPayStub: ObservableObject, PayService {
        @Published var isSubscribed = false
        @Published var hasSubscriptionHistory = false
        var isEntitlementReady = true
        var productsLoading = false
        var productsLoadFailed = false
        var purchaseInProgress = false
        var isEligibleForIntroOffer = true
        var loadedProducts: [PaywallProductInfo] = []
        var currentProductID: String?

        func product(id: String) -> PaywallProductInfo? { nil }
        func loadProducts() async {}
        func purchase(_ productID: String) async throws -> Bool { false }
        func restore() async throws -> Bool { false }
        func refreshEntitlement() async {
            isSubscribed = true
            hasSubscriptionHistory = true
        }
        func handleUnfinishedTransactions() async {}
    }

    func testSubscriptionRequiredRethrowSeesRefreshedStatus() async {
        StubURLProtocol.handler = { _, _ in
            Self.errorEnvelope(code: 9020, message: "需要有效订阅")
        }
        let store = EntitlementStore(pay: FlippingPayStub())
        let service = makeFamilyService(session: makeSession(token: "fake-session-jwt"),
                                        entitlement: store)
        XCTAssertEqual(store.status, .unsubscribed, "前置：刷新前是未订阅")
        do {
            _ = try await service.feedList(limit: nil)
            XCTFail("应抛 APIError(9020)")
        } catch let error as APIError {
            XCTAssertTrue(error.isSubscriptionRequired)
            XCTAssertEqual(store.status, .subscribed,
                           "9020 抛错后立即读 status 已是刷新后的值（旧实现经 Task 入队 sync 会读到旧值）")
        } catch {
            XCTFail("错误类型应为 APIError: \(error)")
        }
    }

    // MARK: 9020 自愈（R-46-1）：本机已订阅 → 静默补报权益 → 原请求重试一次

    /// 线程安全计数器：URLProtocol 的 startLoading 在非主线程回调
    private final class LockedCounter {
        private let lock = NSLock()
        private var value = 0
        @discardableResult
        func increment() -> Int {
            lock.lock(); defer { lock.unlock() }
            value += 1
            return value
        }
        var current: Int {
            lock.lock(); defer { lock.unlock() }
            return value
        }
    }

    /// 9020 自愈测试的权益桩：refreshEntitlement 翻转为已订阅（模拟 StoreKit 有效交易）；
    /// reportEntitlementQuietly 按 quietReportResult 返回（模拟补报发出 / 失败吞错）。
    private final class SelfHealPayStub: ObservableObject, PayService {
        @Published var isSubscribed = false
        @Published var hasSubscriptionHistory = false
        var isEntitlementReady = true
        var productsLoading = false
        var productsLoadFailed = false
        var purchaseInProgress = false
        var isEligibleForIntroOffer = true
        var loadedProducts: [PaywallProductInfo] = []
        var currentProductID: String?
        /// reportEntitlementQuietly 的返回值（false = 模拟补报失败/无订单，吞错口径）
        var quietReportResult = false
        /// refreshEntitlement 是否翻转为已订阅（false = 模拟本机始终未订阅）
        var flipOnRefresh = true
        private(set) var quietReportCalls = 0

        func product(id: String) -> PaywallProductInfo? { nil }
        func loadProducts() async {}
        func purchase(_ productID: String) async throws -> Bool { false }
        func restore() async throws -> Bool { false }
        func refreshEntitlement() async {
            guard flipOnRefresh else { return }
            isSubscribed = true
            hasSubscriptionHistory = true
        }
        func handleUnfinishedTransactions() async {}
        func reportEntitlementQuietly() async -> Bool {
            quietReportCalls += 1
            return quietReportResult
        }
    }

    /// 未登录先购买（引导后订阅页）→ 登录后家庭业务 9020：本机 StoreKit 已订阅 →
    /// 静默补报一次权益（storeRestore 口径）→ 原请求重试一次成功。服务端对 9020 的
    /// 拦截在任何写操作之前（dependencies.subscribed_user 在依赖解析期），重试安全。
    func testSubscriptionRequiredRetriesOnceAfterQuietReport() async throws {
        let requests = LockedCounter()
        StubURLProtocol.handler = { _, _ in
            requests.increment() == 1
                ? Self.errorEnvelope(code: 9020, message: "需要有效订阅")
                : Self.envelope(["items": [], "pendingSos": [], "serverTime": 1_700_000_000_000])
        }
        let stub = SelfHealPayStub()
        stub.quietReportResult = true   // 模拟补报发出（storeRestore 上报成功）
        let store = EntitlementStore(pay: stub)
        let service = makeFamilyService(session: makeSession(token: "fake-session-jwt"),
                                        entitlement: store)
        let feed = try await service.feedList(limit: nil)
        XCTAssertEqual(feed.serverTime, 1_700_000_000_000, "补报后重试成功，返回业务数据")
        XCTAssertEqual(requests.current, 2, "原请求 9020 + 重试一次 = 恰好两次")
        XCTAssertEqual(stub.quietReportCalls, 1, "补报只发一次（重试不经 9020 处理层）")
    }

    /// 重试仍 9020 → 原样重抛（既有分支 R-iOS-5），且不再触发第二次补报。
    func testRetryStillGateRethrowsWithoutSecondReport() async {
        let requests = LockedCounter()
        StubURLProtocol.handler = { _, _ in
            _ = requests.increment()
            return Self.errorEnvelope(code: 9020, message: "需要有效订阅")
        }
        let stub = SelfHealPayStub()
        stub.quietReportResult = true   // 补报成功但服务端仍 9020（如权益未生效）
        let store = EntitlementStore(pay: stub)
        let service = makeFamilyService(session: makeSession(token: "fake-session-jwt"),
                                        entitlement: store)
        do {
            _ = try await service.feedList(limit: nil)
            XCTFail("应抛 APIError(9020)")
        } catch let error as APIError {
            XCTAssertTrue(error.isSubscriptionRequired)
            XCTAssertEqual(requests.current, 2, "一次请求最多重试一次")
            XCTAssertEqual(stub.quietReportCalls, 1, "补报只发一次，不得循环")
        } catch {
            XCTFail("错误类型应为 APIError: \(error)")
        }
    }

    /// 本机未订阅（refresh 后仍 unsubscribed）→ 不补报、不重试，照既有分支重抛。
    func testNoRetryWhenLocalNotSubscribed() async {
        let requests = LockedCounter()
        StubURLProtocol.handler = { _, _ in
            _ = requests.increment()
            return Self.errorEnvelope(code: 9020, message: "需要有效订阅")
        }
        let stub = SelfHealPayStub()
        stub.flipOnRefresh = false      // 模拟本机始终未订阅（无有效交易）
        let store = EntitlementStore(pay: stub)
        let service = makeFamilyService(session: makeSession(token: "fake-session-jwt"),
                                        entitlement: store)
        do {
            _ = try await service.feedList(limit: nil)
            XCTFail("应抛 APIError(9020)")
        } catch let error as APIError {
            XCTAssertTrue(error.isSubscriptionRequired)
            XCTAssertEqual(requests.current, 1, "本机未订阅：不重试")
            XCTAssertEqual(stub.quietReportCalls, 0, "本机未订阅：连补报动作都不发生")
        } catch {
            XCTFail("错误类型应为 APIError: \(error)")
        }
    }

    /// 修复轮 I-1：自愈重试返回 9021 时清会话。重试发生在 catch 块内，其 9021 不会
    /// 再经过外层 catch（那里捕获的是第一次的 9020）——「9021 → signOut 单点处理」
    /// 不变量必须由重试自己的包装补上：清会话回未登录、错误照抛给调用方、补报恰一次、
    /// 请求恰两次（9021 包装不重入自愈）。
    func testRetryUnauthenticatedSignsOutSession() async {
        let requests = LockedCounter()
        StubURLProtocol.handler = { _, _ in
            requests.increment() == 1
                ? Self.errorEnvelope(code: 9020, message: "需要有效订阅")
                : Self.errorEnvelope(code: 9021, message: "登录已失效，请重新登录")
        }
        let stub = SelfHealPayStub()
        stub.quietReportResult = true   // 补报成功，触发重试
        let sessionStore = makeSession(token: "fake-session-jwt")
        let store = EntitlementStore(pay: stub)
        let service = makeFamilyService(session: sessionStore, entitlement: store)
        do {
            _ = try await service.feedList(limit: nil)
            XCTFail("应抛 APIError(9021)")
        } catch let error as APIError {
            XCTAssertTrue(error.isUnauthenticated, "重试的 9021 照抛给调用方")
            XCTAssertEqual(sessionStore.state, .notLoggedIn, "9021 → session.signOut()（单点处理不变量）")
            XCTAssertFalse(sessionStore.hasToken, "令牌已从 Keychain 清除")
            XCTAssertEqual(requests.current, 2, "原请求 + 重试一次，不得更多")
            XCTAssertEqual(stub.quietReportCalls, 1, "补报恰一次")
        } catch {
            XCTFail("错误类型应为 APIError: \(error)")
        }
    }

    /// 本机已订阅但补报失败（网络等，吞错口径返回 false）→ 不重试，照既有分支重抛；
    /// 下次 9020 或用户手动恢复购买时再报。
    func testNoRetryWhenQuietReportFailed() async {
        let requests = LockedCounter()
        StubURLProtocol.handler = { _, _ in
            _ = requests.increment()
            return Self.errorEnvelope(code: 9020, message: "需要有效订阅")
        }
        let stub = SelfHealPayStub()
        stub.quietReportResult = false   // reportEntitlementQuietly 失败吞错后的返回值
        let store = EntitlementStore(pay: stub)
        let service = makeFamilyService(session: makeSession(token: "fake-session-jwt"),
                                        entitlement: store)
        do {
            _ = try await service.feedList(limit: nil)
            XCTFail("应抛 APIError(9020)")
        } catch let error as APIError {
            XCTAssertTrue(error.isSubscriptionRequired)
            XCTAssertEqual(requests.current, 1, "补报失败：服务端状态未变，重试必得同样的 9020 → 不重试")
            XCTAssertEqual(stub.quietReportCalls, 1, "补报动作确实尝试过")
        } catch {
            XCTFail("错误类型应为 APIError: \(error)")
        }
    }
}
