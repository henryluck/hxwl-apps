import XCTest
import Capabilities
import CoreKit
import GuardianCore
import GuardianKit

/// [sim] Task 33：加入流程门控（查码 → 登录门 → 订阅门 → join → 欢迎页）。
/// SIM_READY=0 时由 scripts/test-ui.sh 整体 SKIPPED(sim)，不得假装跑过。
@MainActor
final class JoinFlowHostTests: XCTestCase {

    private final class StubURLProtocol: URLProtocol {
        static var lookupResult: Result<[String: Any], StubError> = .success(
            ["familyName": "幸福一家", "memberCount": 2])

        struct StubError: Error { let code: Int; let message: String }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            // 本桩按路径回固定包络（lookup 用 lookupResult、join 恒 9026），
            // 不需要解析请求体——响应回明文包络（EncryptedAPIClient 对无 "enc" 键
            // 的响应按明文包络解析，AccountFamilyServiceTests 同口径）。
            let envelope: [String: Any]
            switch request.url?.path {
            case APIEndpoint.familyLookup:
                switch Self.lookupResult {
                case .success(let result):
                    envelope = ["ok": true, "code": 0, "message": "", "result": result]
                case .failure(let error):
                    envelope = ["ok": false, "code": error.code, "message": error.message]
                }
            case APIEndpoint.familyJoin:
                envelope = ["ok": false, "code": 9026, "message": "家庭成员已满（最多 6 人）"]
            case APIEndpoint.familyCreate:
                // 12.30 建家门控用例：回最小快照（shape 对齐 family_create__ok.json golden）
                envelope = ["ok": true, "code": 0, "message": "", "result": [
                    "serverTime": 1_800_000_000_000,
                    "me": ["id": 1, "displayName": "王小明", "phone": "",
                           "createdAt": 1_800_000_000_000],
                    "family": ["id": 1, "name": "幸福一家", "inviteCode": "520131", "version": 1,
                               "memberCount": 1, "isOwner": true, "myRole": "parent",
                               "createdAt": 1_800_000_000_000,
                               "inactivity": ["enabled": true, "hours": 12,
                                              "sendMessage": true, "message": ""]],
                    "places": [["id": 1, "name": "家", "address": "", "lat": 31.23, "lng": 121.47,
                                "radius": 200, "isHome": true]],
                    "members": [["userId": 1, "role": "parent", "displayName": "王小明",
                                 "phone": "", "isOwner": true, "isSelf": true,
                                 "joinedAt": 1_800_000_000_000, "latest": NSNull()]]] as [String: Any]]
            default:
                envelope = ["ok": false, "code": 9000, "message": "未覆盖路径"]
            }
            respond(envelope)
        }

        private func respond(_ envelope: [String: Any]) {
            let response = HTTPURLResponse(url: request.url!, statusCode: 200,
                                           httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: envelope))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    private var api: EncryptedAPIClient!
    private var session: SessionStore!
    private var router: AppRouter!

    override func setUpWithError() throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        api = EncryptedAPIClient(
            config: .init(baseURL: URL(string: "http://127.0.0.1:1")!,
                          aesKey: "0123456789abcdef", aesIv: "abcdef0123456789"),
            adhead: AdheadBuilder(profile: DeviceProfile(
                phone: "iPhone15,2", model: "iPhone", systemVersion: "17.0",
                deviceId: "00000000000000000000000000000001", appVersion: "1.0.0",
                appVersionCode: 1, prdId: "TEST_PRD", channel: 61,
                packageName: "com.hxwl.zaizem", idfa: "", digitalUnionId: "none")),
            session: URLSession(configuration: configuration),
            tokenProvider: { "fake-session-jwt" })
        session = SessionStore(client: api)
        router = AppRouter()
        router.openJoinFlow(prefill: "123456")
        // 已登录态（SessionStore.hasToken 读 Keychain，与请求 tokenProvider 无关）：
        // 本组用例聚焦「登录门之后」的查码/订阅门/加入链路；未登录分支（AppleLoginSheet
        // 呈现）不走真实登录，UI 层由 --dev-login 覆盖，宿主侧不造登录假实现。
        KeychainStore.set("fake-session-jwt", for: SessionStore.tokenKey)
    }

    override func tearDown() {
        StubURLProtocol.lookupResult = .success(
            ["familyName": "幸福一家", "memberCount": 2])
        KeychainStore.remove(SessionStore.tokenKey)   // 测试令牌不残留（AccountFamilyServiceTests 同口径）
        super.tearDown()
    }

    private func makeModel(status: SubscriptionStatus) -> UnjoinedFlowModel {
        let entitlement = StaticEntitlement(status: status)
        let account = AccountService(api: api, session: session)
        // Task 29 修复轮 F1：init 第三参为 `entitlement: any EntitlementRefreshing?`（不再叫 pay）
        let family = FamilyService(api: api, session: session, entitlement: nil)
        return UnjoinedFlowModel(session: session, familyService: family, accountService: account,
                                 entitlement: entitlement, router: router,
                                 privacyURL: URL(fileURLWithPath: "/"),
                                 termsURL: URL(fileURLWithPath: "/"))
    }

    /// 固定三态的 EntitlementReading（测试替身；协议 @MainActor）
    private final class StaticEntitlement: EntitlementReading {
        let status: SubscriptionStatus
        let isReady = true
        init(status: SubscriptionStatus) { self.status = status }
    }

    /// M-6：有界轮询（单次间隔 30ms、上限 3 秒），等条件成立或超时即返回——替代固定
    /// `Task.sleep`（慢机上 100–200ms 不够会 flake，快机上白等），断言语义不变。
    private func waitUntil(timeout: UInt64 = 3_000_000_000,
                           _ condition: () -> Bool) async {
        let interval: UInt64 = 30_000_000
        var waited: UInt64 = 0
        while !condition(), waited < timeout {
            try? await Task.sleep(nanoseconds: interval)
            waited += interval
        }
    }

    func testSubmitInvalidFormatShowsPrototypeError() async {
        let model = makeModel(status: .subscribed)
        model.codeInput = "12a456"
        model.submitCode()
        // 解析失败在同步路径返回（尚未起 Task），断言无需等待
        XCTAssertEqual(model.codeError, "邀请码无效，请核对后重试。")
    }

    func testLookupInvalidCodeSurfacesServerMessage() async {
        StubURLProtocol.lookupResult = .failure(.init(code: 9023, message: "邀请码无效，请核对后重试"))
        let model = makeModel(status: .subscribed)
        model.codeInput = "000000"
        model.submitCode()
        await waitUntil { model.codeError != nil }
        XCTAssertEqual(model.codeError, "邀请码无效，请核对后重试", "9023 展示服务端文案（契约 §5）")
    }

    func testLookupThenUnsubscribedOpensPaywallWithCodeInputEntry() async {
        let model = makeModel(status: .unsubscribed)
        model.codeInput = "123456"
        model.submitCode()
        await waitUntil { router.presentedPaywall != nil }
        XCTAssertEqual(model.lookupSummary, "幸福一家 · 2 位成员")
        XCTAssertEqual(router.presentedPaywall, .joinFamily(entry: .codeInput),
                       "未订阅拉订阅页 joinFamily(.codeInput)")
    }

    func testLookupThenSubscribedGoesJoinRolePicker() async {
        let model = makeModel(status: .subscribed)
        model.codeInput = "123456"
        model.submitCode()
        await waitUntil { router.familyFlow == .rolePicker(kind: .join) }
        XCTAssertEqual(router.familyFlow, .rolePicker(kind: .join))
        XCTAssertEqual(router.pendingJoinCode, "123456")
    }

    func testScannedGarbageRejectedAndCodeAccepted() async {
        let model = makeModel(status: .subscribed)
        XCTAssertFalse(model.scanned("邀请码忘了"), "非邀请码内容拒绝（扫码页提示）")
        XCTAssertTrue(model.scanned("zaizhema://invite?code=345678"))
        // 扫码内容与输入码同走查码 → 门控 → 选身份（原型 applyScan 即调用 acceptFamilyCode）
        await waitUntil { router.familyFlow == .rolePicker(kind: .join) }
        XCTAssertEqual(router.pendingJoinCode, "345678")
        XCTAssertEqual(router.pendingJoinFamilyName, "幸福一家", "家庭名随码保存（Task 31 审查 Minor-1）")
        XCTAssertEqual(router.familyFlow, .rolePicker(kind: .join))
    }

    func testJoinFullFamilyShowsServerMessageAndBackToCodeInput() async {
        let model = makeModel(status: .subscribed)
        router.pendingJoinCode = "123456"
        model.performJoin(role: .child, code: "123456")
        await waitUntil { router.toast != nil }
        XCTAssertEqual(router.familyFlow, .joinCode, "失败回输入邀请码页")
        XCTAssertEqual(router.toast, "家庭成员已满（最多 6 人）", "9026 展示服务端文案")
    }

    // MARK: 12.30「删除家庭后再建家拉起订阅页但无法支付」

    func testCreateFamilySubscribedSkipsPaywall() async {
        // 已订阅用户（删家重建场景）建家成功后直接停留建家成功页，不再拉订阅页——
        // 否则 StoreKit 对已订阅同商品短路不弹支付框，用户感知「无法支付」
        let model = makeModel(status: .subscribed)
        router.exitFamilyFlow()
        model.createFamily(role: .parent, group: .mother)
        await waitUntil { router.familyFlow == .createdInvite }
        XCTAssertEqual(router.familyFlow, .createdInvite)
        XCTAssertNil(router.presentedPaywall, "已订阅建家不得拉订阅页")
    }

    func testCreateFamilyUnsubscribedStillOpensPaywall() async {
        // 新用户行为不变：建家成功仍直接拉订阅页（12.22 表 row=4）
        let model = makeModel(status: .unsubscribed)
        router.exitFamilyFlow()
        model.createFamily(role: .parent, group: .mother)
        await waitUntil { router.presentedPaywall != nil }
        XCTAssertEqual(router.presentedPaywall, .inviteFamily(entry: .createdPage))
        XCTAssertEqual(router.familyFlow, .createdInvite)
    }
}
