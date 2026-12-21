import XCTest
@testable import GuardianCore

/// URLProtocol 打桩：桩内用 TianxAES 解密请求断言载荷；响应按需返回加密/明文包络。
final class EncryptedAPIClientTests: XCTestCase {
    private static let key = "0123456789abcdef"
    private static let iv = "abcdef0123456789"

    // MARK: 打桩基础设施

    final class StubURLProtocol: URLProtocol {
        static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
        static var lock = NSLock()

        /// 同步作用域写法：NSLock.lock()/unlock() 不可从 async 上下文调用
        /// （Swift 6 语言模式为编译错误），async 用例统一经本方法设置 handler。
        static func setHandler(_ handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?) {
            lock.lock()
            defer { lock.unlock() }
            self.handler = handler
        }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            Self.lock.lock()
            let handler = Self.handler
            Self.lock.unlock()
            guard let handler else { fatalError("测试未设置 handler") }
            do {
                let (response, data) = try handler(request)
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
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

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: config)
    }

    /// 构造被测客户端：adhead 固定画像 + 固定 now；tokenProvider 可指定。
    private func makeClient(token: String?) -> EncryptedAPIClient {
        let profile = DeviceProfile(phone: "iPhone15,2", model: "iPhone", systemVersion: "17.0",
                                    deviceId: "device-uuid-1", appVersion: "1.0.0", appVersionCode: 1,
                                    prdId: "1", channel: 61, packageName: "com.hxwl.zaizem",
                                    idfa: "", digitalUnionId: "none")
        let adhead = AdheadBuilder(profile: profile, now: { 1_700_000_000_000 })
        adhead.userId = 42
        let config = EncryptedAPIClient.Config(
            baseURL: URL(string: "http://127.0.0.1:8000")!,
            aesKey: Self.key, aesIv: Self.iv)
        return EncryptedAPIClient(config: config, adhead: adhead, session: makeSession(),
                                  tokenProvider: { token })
    }

    /// 明文包络响应
    private func plainEnvelope(_ json: String) -> (HTTPURLResponse, Data) {
        (HTTPURLResponse(url: URL(string: "http://127.0.0.1:8000/x")!, statusCode: 200,
                         httpVersion: nil, headerFields: ["Content-Type": "application/json"])!,
         Data(json.utf8))
    }

    // MARK: 用例

    struct Accepted: Decodable, Equatable { let accepted: Int }

    func testAuthedPostCarriesAdheadHeaderAndTokenBody() async throws {
        var captured: [String: Any]?
        var capturedBody: [String: Any]?
        StubURLProtocol.setHandler { request in
            let auth = try XCTUnwrap(request.value(forHTTPHeaderField: "Authorization"))
            captured = try TianxAES.decryptBase64(auth, key: Self.key, iv: Self.iv) as? [String: Any]
            let raw = StubURLProtocol.body(of: request)
            capturedBody = try TianxAES.decryptBase64(String(decoding: raw, as: UTF8.self),
                                                      key: Self.key, iv: Self.iv) as? [String: Any]
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                    headerFields: ["Content-Type": "application/json"])!,
                    Data(#"{"ok":true,"code":0,"message":"","result":{"accepted":2}}"#.utf8))
        }

        let result = try await makeClient(token: "tok-1").post(
            APIEndpoint.locationReport, body: LocationReportRequest(points: []), as: Accepted.self)
        XCTAssertEqual(result.accepted, 2)
        // Authorization 头 = base64(AES(adhead))，adhead 字段齐全且带 userId
        XCTAssertEqual(captured?["deviceId"] as? String, "device-uuid-1")
        XCTAssertEqual(captured?["prdId"] as? String, "1")
        XCTAssertEqual(captured?["version"] as? String, "3.0.6.5")
        XCTAssertEqual(captured?["userId"] as? Int64, 42)
        XCTAssertEqual(captured?["timestamp"] as? Int64, 1_700_000_000_000)
        // body = base64(AES({"data":…, "token":…}))：token 在请求体里（不在头里）
        let data = try XCTUnwrap(capturedBody?["data"] as? [String: Any])
        XCTAssertEqual((data["points"] as? [Any])?.count, 0)
        XCTAssertEqual(capturedBody?["token"] as? String, "tok-1")
    }

    func testPublicPostOmitsToken() async throws {
        var capturedBody: [String: Any]?
        StubURLProtocol.setHandler { request in
            let raw = StubURLProtocol.body(of: request)
            capturedBody = try TianxAES.decryptBase64(String(decoding: raw, as: UTF8.self),
                                                      key: Self.key, iv: Self.iv) as? [String: Any]
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                    headerFields: ["Content-Type": "application/json"])!,
                    Data(#"{"ok":true,"code":0,"message":"","result":{"familyName":"幸福一家","memberCount":3}}"#.utf8))
        }

        let result = try await makeClient(token: nil).postPublic(
            APIEndpoint.familyLookup, body: LookupRequest(code: "123456"), as: LookupResult.self)
        XCTAssertEqual(result.familyName, "幸福一家")
        XCTAssertEqual(result.memberCount, 3)
        XCTAssertNil(capturedBody?["token"], "公开调用 body 不带 token 键")
        let data = try XCTUnwrap(capturedBody?["data"] as? [String: Any])
        XCTAssertEqual(data["code"] as? String, "123456")
    }

    func testEncryptedResponseDecoded() async throws {
        StubURLProtocol.setHandler { request in
            let envelope = #"{"ok":true,"code":0,"message":"","result":{"accepted":5}}"#
            let cipher = try TianxAES.encryptDataToBase64(Data(envelope.utf8), key: Self.key, iv: Self.iv)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                    headerFields: ["Content-Type": "application/json"])!,
                    Data(#"{"enc":"\#(cipher)"}"#.utf8))
        }

        let result = try await makeClient(token: nil).postPublic(
            APIEndpoint.familyLookup, body: EmptyBody(), as: Accepted.self)
        XCTAssertEqual(result.accepted, 5)
    }

    func testErrorEnvelopeThrowsAPIError() async throws {
        StubURLProtocol.setHandler { request in
            (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
             Data(#"{"ok":false,"code":9020,"message":"需要有效订阅"}"#.utf8))
        }

        do {
            _ = try await makeClient(token: "tok-1").post(
                APIEndpoint.familyJoin, body: JoinFamilyRequest(code: "123456", role: "child"),
                as: APIAny.self)
            XCTFail("应抛 APIError")
        } catch let error as APIError {
            XCTAssertTrue(error.isSubscriptionRequired)
            XCTAssertEqual(error.message, "需要有效订阅")
        }
    }

    func testAuthedPostWithoutTokenFailsLocally() async throws {
        StubURLProtocol.setHandler { _ in
            XCTFail("无令牌的会话调用不应发出网络请求")
            throw URLError(.badURL)
        }

        do {
            _ = try await makeClient(token: nil).post(
                APIEndpoint.familyBootstrap, body: EmptyBody(), as: APIAny.self)
            XCTFail("应抛本地 9021")
        } catch let error as APIError {
            XCTAssertTrue(error.isUnauthenticated)
        }
    }

    func testPostWithOptionalSessionCarriesTokenWhenSignedIn() async throws {
        // store/verify、store/restore 的会话可选调用：已登录 → body 带 token（服务端权益
        // 记录只认请求体令牌，README）。
        var capturedBody: [String: Any]?
        StubURLProtocol.setHandler { request in
            let raw = StubURLProtocol.body(of: request)
            capturedBody = try TianxAES.decryptBase64(String(decoding: raw, as: UTF8.self),
                                                      key: Self.key, iv: Self.iv) as? [String: Any]
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                    headerFields: ["Content-Type": "application/json"])!,
                    Data(#"{"ok":true,"code":0,"message":"","result":{}}"#.utf8))
        }
        _ = try await makeClient(token: "tok-family-session").postWithOptionalSession(
            APIEndpoint.storeVerify, body: EmptyBody(), as: APIAny.self)
        XCTAssertEqual(capturedBody?["token"] as? String, "tok-family-session")
    }

    func testPostWithOptionalSessionStaysPublicWithoutToken() async throws {
        // 未登录（引导后先购买）：保持公开形态，body 不带 token 键，也不本地拦 9021。
        var capturedBody: [String: Any]?
        StubURLProtocol.setHandler { request in
            let raw = StubURLProtocol.body(of: request)
            capturedBody = try TianxAES.decryptBase64(String(decoding: raw, as: UTF8.self),
                                                      key: Self.key, iv: Self.iv) as? [String: Any]
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                    headerFields: ["Content-Type": "application/json"])!,
                    Data(#"{"ok":true,"code":0,"message":"","result":{}}"#.utf8))
        }
        _ = try await makeClient(token: nil).postWithOptionalSession(
            APIEndpoint.storeVerify, body: EmptyBody(), as: APIAny.self)
        XCTAssertNil(capturedBody?["token"], "无令牌时会话可选调用不带 token 键")
    }
}
