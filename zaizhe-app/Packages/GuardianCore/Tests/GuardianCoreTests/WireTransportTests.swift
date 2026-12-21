import XCTest
@testable import GuardianCore

/// 传输层互通（Task 46b）：iOS 与服务端之间真正传输的**密文层**互通验证。
///
/// 方向一（请求密文 → 服务端）：URLProtocol 桩截下生产 `EncryptedAPIClient` 真实发出的
/// 请求——`Authorization` 头原值（加密的 adhead）、请求体原字节（加密的
/// `{"data": …, "token": …}`）、URL 路径——连同**加密前明文字节**（与
/// `TianxAES.encryptToBase64` 内部完全同款的 JSONSerialization .sortedKeys 序列化，
/// 即密文内的确切字节）按样本落为黄金文件；服务端 `tests/test_wire_requests.py`
/// 用生产 `decrypt_b64` / `parse_request` / `build_tianxu_adheader` 验证。
/// `ZAIZHE_UPDATE_GOLDEN=1` 时重新生成（同时写 index.json），之后每次测试比对，
/// 意外变化即失败。
///
/// 方向二（响应密文 → iOS）：服务端 `tests/test_wire_responses.py` 用生产
/// `encrypt_to_b64` 加密真实业务包络，按 main.py 响应加密中间件的字节口径落盘
/// `{"enc": …}` 黄金文件；本文件把那些字节原样喂给生产的响应处理路径
/// （`decodeEnvelope` 的 "enc" 检测 → `TianxAES` 解密 → `APIEnvelope` 解码），
/// 并断言解出的包络字节与服务端写下的明文（`*.plain.json`）逐字相等。
///
/// AES 值为测试专用固定值（服务端 tests/conftest.py 同款）；样本全部假值，
/// 不含真实设备标识、令牌、域名。
final class WireTransportTests: XCTestCase {
    private static let key = "0123456789abcdef"
    private static let iv = "abcdef0123456789"

    // MARK: 黄金目录与更新开关

    /// Tests/GuardianCoreTests/../Fixtures/ServerContract/wire/{requests,responses}
    private static func wireDir(_ branch: String) -> URL {
        URL(fileURLWithPath: (#filePath as NSString).deletingLastPathComponent)
            .appendingPathComponent("..", isDirectory: true)
            .appendingPathComponent("Fixtures", isDirectory: true)
            .appendingPathComponent("ServerContract", isDirectory: true)
            .appendingPathComponent("wire", isDirectory: true)
            .appendingPathComponent(branch, isDirectory: true)
    }

    private static let requestsDir = wireDir("requests")
    private static let responsesDir = wireDir("responses")
    private static let updateMode = ProcessInfo.processInfo.environment["ZAIZHE_UPDATE_GOLDEN"] == "1"

    /// 业务时间参考（固定假值：2027-01-15 16:00 北京时间；与服务端夹具导出脚本一致）
    private static let fixedNowMs: Int64 = 1_800_000_000_000
    private static let tokenPlaceholder = "session-token-placeholder"

    // MARK: 请求截取桩

    /// 截下生产客户端真实发出的请求：Authorization 头原值、请求体原字节、URL 路径。
    private final class WireCaptureURLProtocol: URLProtocol {
        static let lock = NSLock()
        static var authHeader: String?
        static var bodyBytes: Data?
        static var path: String?

        static func reset() {
            lock.lock(); defer { lock.unlock() }
            authHeader = nil; bodyBytes = nil; path = nil
        }

        static func captured() -> (auth: String, body: Data, path: String)? {
            lock.lock(); defer { lock.unlock() }
            guard let auth = authHeader, let body = bodyBytes, let path = path else { return nil }
            return (auth, body, path)
        }

        override class func canInit(with _: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            Self.lock.lock()
            Self.authHeader = request.value(forHTTPHeaderField: "Authorization")
            Self.bodyBytes = Self.body(of: request)
            Self.path = request.url?.path
            Self.lock.unlock()
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(#"{"ok":true,"code":0,"message":"","result":{}}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}

        /// URLProtocol 场景 httpBody 为 nil，须从 httpBodyStream 读全量字节。
        static func body(of request: URLRequest) -> Data {
            if let body = request.httpBody { return body }
            guard let stream = request.httpBodyStream else { return Data() }
            stream.open()
            defer { stream.close() }
            var data = Data()
            let size = 4096
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
            defer { buffer.deallocate() }
            while stream.hasBytesAvailable {
                let n = stream.read(buffer, maxLength: size)
                if n <= 0 { break }
                data.append(buffer, count: n)
            }
            return data
        }
    }

    // MARK: 样本（每个有代表性的调用形态各一份；取值与 Task 46 黄金/夹具同款假值）

    private struct WireSample {
        let stem: String
        let endpoint: String
        let note: String
        let authed: Bool            // body 是否带 token（会话调用）
        let adheadUserId: Int64?    // 登录后才有 userId（login/公开调用不带）
        let data: () throws -> Any  // 生产编码后的 data（JSONSerialization 对象）
        let call: (EncryptedAPIClient) async throws -> Void
    }

    private func samples() -> [WireSample] {
        let now = Self.fixedNowMs
        return [
            WireSample(stem: "family_bootstrap__authed_empty",
                       endpoint: APIEndpoint.familyBootstrap,
                       note: "会话调用 + 无入参 EmptyBody（登录后第一个请求；body 带 token、adhead 带 userId）",
                       authed: true, adheadUserId: 42,
                       data: { try self.productionData(EmptyBody()) },
                       call: { client in
                           _ = try await client.post(APIEndpoint.familyBootstrap, body: EmptyBody(), as: APIAny.self)
                       }),
            WireSample(stem: "location_report__authed_data",
                       endpoint: APIEndpoint.locationReport,
                       note: "会话调用 + 业务数据（位置两点；Double 坐标与毫秒 Int64 混合）",
                       authed: true, adheadUserId: 42,
                       data: { try self.productionData(LocationReportRequest(points: [
                           ReportPoint(lat: 31.23, lng: 121.47, acc: 20, ts: now - 60_000),
                           ReportPoint(lat: 31.23, lng: 121.47, acc: 18, ts: now - 30_000)])) },
                       call: { client in
                           _ = try await client.post(APIEndpoint.locationReport, body: LocationReportRequest(points: [
                               ReportPoint(lat: 31.23, lng: 121.47, acc: 20, ts: now - 60_000),
                               ReportPoint(lat: 31.23, lng: 121.47, acc: 18, ts: now - 30_000)]),
                               as: APIAny.self)
                       }),
            WireSample(stem: "family_session__public_login",
                       endpoint: APIEndpoint.familySession,
                       note: "公开调用（Apple 登录：body 无 token 键；adhead 无 userId——登录前不存在）",
                       authed: false, adheadUserId: nil,
                       data: { try self.productionData(SessionStartFamilyRequest(
                           identityToken: "apple-identity-token-fixture", name: "王小明")) },
                       call: { client in
                           _ = try await client.postPublic(APIEndpoint.familySession,
                                                       body: SessionStartFamilyRequest(
                                                           identityToken: "apple-identity-token-fixture",
                                                           name: "王小明"), as: APIAny.self)
                       }),
            WireSample(stem: "session_start__proxy_empty",
                       endpoint: APIEndpoint.sessionStart,
                       note: "天枢代理公开调用 + 无入参（login 前清空 adhead.userId 的传输形态）",
                       authed: false, adheadUserId: nil,
                       data: { try self.productionData(EmptyBody()) },
                       call: { client in
                           _ = try await client.postPublic(APIEndpoint.sessionStart, body: EmptyBody(), as: APIAny.self)
                       }),
            WireSample(stem: "device_union__proxy_array",
                       endpoint: APIEndpoint.deviceUnion,
                       note: "天枢代理公开调用 + 数组载荷（data 为 JSON 数组而非对象；生产 reportDigitalUnion 同款调用）",
                       authed: false, adheadUserId: nil,
                       data: { try self.productionData(
                           [DigitalUnionItem(key: "digital_union_id", val: "fixture-cdid")]) },
                       call: { client in
                           _ = try await client.postPublic(APIEndpoint.deviceUnion,
                                                           body: [DigitalUnionItem(key: "digital_union_id",
                                                                                   val: "fixture-cdid")],
                                                           as: APIAny.self)
                       }),
        ]
    }

    // MARK: 方向一：导出/比对「线上形态」请求黄金文件

    private func productionData<T: Encodable>(_ body: T) throws -> Any {
        // 与 EncryptedAPIClient.toJSONObject 同配置：JSONEncoder 默认策略 → JSONSerialization 还原
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(body))
    }

    /// 构造生产客户端（固定设备画像 + 固定时钟；tokenProvider 按样本会话形态）。
    private func makeClient(token: String?, userId: Int64?) -> (EncryptedAPIClient, AdheadBuilder) {
        let profile = DeviceProfile(phone: "iPhone15,2", model: "iPhone", systemVersion: "17.0",
                                    deviceId: "device-uuid-1", appVersion: "1.0.0", appVersionCode: 1,
                                    prdId: "1", channel: 61, packageName: "com.hxwl.zaizem",
                                    idfa: "", digitalUnionId: "none")
        let adhead = AdheadBuilder(profile: profile, now: { Self.fixedNowMs })
        adhead.userId = userId
        let config = EncryptedAPIClient.Config(baseURL: URL(string: "http://127.0.0.1:8000")!,
                                               aesKey: Self.key, aesIv: Self.iv)
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [WireCaptureURLProtocol.self]
        let client = EncryptedAPIClient(config: config, adhead: adhead,
                                        session: URLSession(configuration: sessionConfig),
                                        tokenProvider: { token })
        return (client, adhead)
    }

    func testWireRequestGoldenFiles() async throws {
        try FileManager.default.createDirectory(at: Self.requestsDir, withIntermediateDirectories: true)
        for sample in samples() {
            WireCaptureURLProtocol.reset()
            let (client, adhead) = makeClient(token: sample.authed ? Self.tokenPlaceholder : nil,
                                              userId: sample.adheadUserId)
            try await sample.call(client)
            let captured = try XCTUnwrap(WireCaptureURLProtocol.captured(), sample.stem)
            XCTAssertEqual(captured.path, sample.endpoint,
                           "\(sample.stem): URL 路径与端点常量不一致（baseURL 拼接口径变化）")

            // 加密前明文：与 TianxAES.encryptToBase64 内部完全同款序列化（.sortedKeys），
            // 因此这里写下的字节 = 密文内的确切明文字节
            var payload: [String: Any] = ["data": try sample.data()]
            if sample.authed { payload["token"] = Self.tokenPlaceholder }
            let adheadPlain = try JSONSerialization.data(withJSONObject: adhead.makeAdhead(),
                                                         options: [.sortedKeys])
            let payloadPlain = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])

            let files: [(String, Data)] = [
                ("\(sample.stem).auth.b64", Data(captured.auth.utf8)),
                ("\(sample.stem).body.b64", captured.body),
                ("\(sample.stem).adhead.json", adheadPlain),
                ("\(sample.stem).payload.json", payloadPlain),
            ]
            for (file, bytes) in files {
                let url = Self.requestsDir.appendingPathComponent(file)
                if Self.updateMode {
                    try bytes.write(to: url)
                    continue
                }
                XCTAssertEqual(try Data(contentsOf: url), bytes,
                               "\(file) 与黄金文件不一致：生产请求密文/明文意外变化（若为契约更新，" +
                               "用 ZAIZHE_UPDATE_GOLDEN=1 重新生成并同步服务端校验测试）")
            }
        }
        if Self.updateMode {
            let entries: [[String: Any]] = samples().map { sample in
                ["stem": sample.stem, "endpoint": sample.endpoint, "authed": sample.authed,
                 "note": sample.note,
                 "files": ["auth": "\(sample.stem).auth.b64", "body": "\(sample.stem).body.b64",
                           "adhead": "\(sample.stem).adhead.json", "payload": "\(sample.stem).payload.json"]]
            }
            let index = try JSONSerialization.data(
                withJSONObject: ["transport": "iOS 生产 EncryptedAPIClient 真实发出的请求密文（URLProtocol 桩截取）："
                    + "*.auth.b64 = Authorization 头原值（加密 adhead）；*.body.b64 = 请求体原字节（加密 "
                    + "{\"data\": …, \"token\": …}）；*.adhead.json / *.payload.json = 加密前明文"
                    + "（JSONSerialization .sortedKeys，即密文内的确切字节）",
                                 "aes": ["key": Self.key, "iv": Self.iv],
                                 "token": Self.tokenPlaceholder,
                                 "entries": entries],
                options: [.prettyPrinted, .sortedKeys])
            try index.write(to: Self.requestsDir.appendingPathComponent("index.json"))
        } else {
            _ = try Data(contentsOf: Self.requestsDir.appendingPathComponent("index.json"))
        }
    }

    // MARK: 方向二：服务端 {"enc": …} 黄金 → 生产解密/解码路径

    /// 服务端黄金样本（tests/test_wire_responses.py 生成；期望值与服务端导出流种子对齐）
    func testServerEncryptedResponseGoldensDecodeViaProductionPath() async throws {
        // 1) 字节级：解出的包络字节与服务端写下的明文（*.plain.json）逐字相等
        for stem in ["family_bootstrap__ok", "family_join__error_9020"] {
            let encFile = Self.responsesDir.appendingPathComponent("\(stem).enc.json")
            let outer = try JSONSerialization.jsonObject(with: Data(contentsOf: encFile))
            let enc = try XCTUnwrap((outer as? [String: Any])?["enc"] as? String, stem)
            let decrypted = try TianxAES.decryptBase64ToData(enc, key: Self.key, iv: Self.iv)
            let plain = try Data(contentsOf: Self.responsesDir.appendingPathComponent("\(stem).plain.json"))
            XCTAssertEqual(decrypted, plain,
                           "\(stem): 解出的包络字节与服务端写下的明文不一致（AES 参数/填充/base64 口径变化）")
        }

        // 2) 生产路径：enc.json 字节原样作为 HTTP 响应体回放给生产的 EncryptedAPIClient
        //    （decodeEnvelope 的 "enc" 检测 → TianxAES 解密 → APIEnvelope 解码）
        try await replayOKEnvelopeAndDecode()
        try await replayErrorEnvelopeExpect9020()
    }

    /// 成功包络回放：解码值与服务端写下的明文包络逐字段一致
    private func replayOKEnvelopeAndDecode() async throws {
        ReplayURLProtocol.payload = try Data(
            contentsOf: Self.responsesDir.appendingPathComponent("family_bootstrap__ok.enc.json"))
        let (client, _) = makeReplayClient(token: Self.tokenPlaceholder)
        let result = try await client.post(APIEndpoint.familyBootstrap, body: EmptyBody(),
                                           as: BootstrapResult.self)

        XCTAssertEqual(result.user.id, 1)
        XCTAssertEqual(result.user.displayName, "王小明")
        let snapshot = try XCTUnwrap(result.snapshot)
        XCTAssertEqual(snapshot.serverTime, Self.fixedNowMs)
        XCTAssertEqual(snapshot.family.id, 1)
        XCTAssertEqual(snapshot.family.name, "我的家庭")
        XCTAssertEqual(snapshot.family.inviteCode, "246810")
        XCTAssertEqual(snapshot.family.memberCount, 2)
        XCTAssertTrue(snapshot.family.isOwner)
        XCTAssertEqual(snapshot.family.myRole, "parent")
        XCTAssertEqual(snapshot.family.createdAt, Self.fixedNowMs)
        XCTAssertEqual(snapshot.family.inactivity.hours, 12)
        XCTAssertTrue(snapshot.family.inactivity.enabled)
        XCTAssertEqual(snapshot.places.count, 1)
        XCTAssertEqual(snapshot.places.first?.name, "家")
        XCTAssertEqual(snapshot.places.first?.lat, 31.23)
        XCTAssertEqual(snapshot.places.first?.lng, 121.47)
        XCTAssertEqual(snapshot.places.first?.radius, 200)
        XCTAssertTrue(snapshot.places.first?.isHome ?? false)
        XCTAssertEqual(snapshot.members.count, 2)
        XCTAssertEqual(snapshot.members.first?.displayName, "王小明")
        XCTAssertTrue(snapshot.members.first?.isSelf ?? false)
        XCTAssertEqual(snapshot.members.last?.displayName, "家人")
        XCTAssertNil(snapshot.members.last?.latest, "子女成员最新位置恒为 null 键")
        XCTAssertTrue(result.pendingSos.isEmpty)
        XCTAssertEqual(result.entitlement.state, "active")
        XCTAssertEqual(result.entitlement.productId, "guard.week")
        XCTAssertEqual(result.entitlement.expiresAt, 1_802_592_000_000)
    }

    /// 业务错误包络回放：ok=false → 生产路径抛 APIError(9020, 服务端文案)
    private func replayErrorEnvelopeExpect9020() async throws {
        ReplayURLProtocol.payload = try Data(
            contentsOf: Self.responsesDir.appendingPathComponent("family_join__error_9020.enc.json"))
        let (client, _) = makeReplayClient(token: Self.tokenPlaceholder)
        do {
            _ = try await client.post(APIEndpoint.familyJoin,
                                      body: JoinFamilyRequest(code: "246810", role: "child"),
                                      as: APIAny.self)
            XCTFail("9020 包络应抛 APIError")
        } catch let error as APIError {
            XCTAssertTrue(error.isSubscriptionRequired)
            XCTAssertEqual(error.code, 9020)
            XCTAssertEqual(error.message, "开通守护会员后即可使用")
        }
    }

    /// 回放客户端：响应用服务端黄金字节（生产响应处理路径的唯一输入）；请求照常发出（不校验）。
    private func makeReplayClient(token: String) -> (EncryptedAPIClient, AdheadBuilder) {
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [ReplayURLProtocol.self]
        let profile = DeviceProfile(phone: "iPhone15,2", model: "iPhone", systemVersion: "17.0",
                                    deviceId: "device-uuid-1", appVersion: "1.0.0", appVersionCode: 1,
                                    prdId: "1", channel: 61, packageName: "com.hxwl.zaizem",
                                    idfa: "", digitalUnionId: "none")
        let adhead = AdheadBuilder(profile: profile, now: { Self.fixedNowMs })
        let config = EncryptedAPIClient.Config(baseURL: URL(string: "http://127.0.0.1:8000")!,
                                               aesKey: Self.key, aesIv: Self.iv)
        let client = EncryptedAPIClient(config: config, adhead: adhead,
                                        session: URLSession(configuration: sessionConfig),
                                        tokenProvider: { token })
        return (client, adhead)
    }
}

/// 回放桩：把给定字节作为 HTTP 200 响应体原样回放（服务端黄金文件）。
private final class ReplayURLProtocol: URLProtocol {
    static var payload: Data?

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let payload = Self.payload else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: payload)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
