import XCTest
@testable import GuardianCore

/// LegalDocumentStore：协议页文档源「在线优先 + 磁盘缓存 + 包内兜底」口径
/// （2026-12-26：正文以 server 在线 HTML 为唯一事实源，App 不再自绘）。
final class LegalDocumentStoreTests: XCTestCase {
    private final class StubURLProtocol: URLProtocol {
        static let lock = NSLock()
        static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

        static func setHandler(_ handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?) {
            lock.lock(); defer { lock.unlock() }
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
    }

    private var cacheDir: URL!
    private var session: URLSession!

    override func setUp() async throws {
        cacheDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("legal-store-\(UUID().uuidString)", isDirectory: true)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        session = URLSession(configuration: config)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: cacheDir)
        StubURLProtocol.setHandler(nil)
    }

    private func ok(_ html: String) -> (HTTPURLResponse, Data) {
        (HTTPURLResponse(url: URL(string: "https://example.test/privacy.html")!, statusCode: 200,
                         httpVersion: nil, headerFields: ["Content-Type": "text/html"])!,
         Data(html.utf8))
    }

    private func makeStore(bundle: Bundle = .main) -> LegalDocumentStore {
        LegalDocumentStore(session: session, cacheDirectory: cacheDir, bundle: bundle)
    }

    private let url = URL(string: "https://example.test/privacy.html")!

    // MARK: 用例

    func testOnlineSuccessWritesCacheAndReturnsOnline() async throws {
        StubURLProtocol.setHandler { [ok] _ in ok("<html><body>隐私 v1</body></html>") }
        let store = makeStore()
        XCTAssertNil(store.cachedSnapshot(for: .privacy), "初始无缓存")
        let result = await store.load(for: .privacy, url: url)
        XCTAssertEqual(result.first.source, .online)
        XCTAssertEqual(result.refresh?.source, .online)
        XCTAssertTrue(result.first.html.contains("隐私 v1"))
        XCTAssertEqual(store.cachedSnapshot(for: .privacy)?.html, result.first.html, "成功后落盘缓存")
    }

    func testCacheHitShowsImmediatelyThenRefreshes() async throws {
        StubURLProtocol.setHandler { [ok] _ in ok("<html><body>旧版</body></html>") }
        let store = makeStore()
        _ = await store.load(for: .privacy, url: url)
        StubURLProtocol.setHandler { [ok] _ in ok("<html><body>新版</body></html>") }
        let result = await store.load(for: .privacy, url: url)
        XCTAssertEqual(result.first.source, .cache, "首屏立刻用缓存")
        XCTAssertTrue(result.first.html.contains("旧版"))
        XCTAssertEqual(result.refresh?.source, .online, "后台刷新成功给出新版")
        XCTAssertTrue(result.refresh?.html.contains("新版") == true)
        XCTAssertEqual(store.cachedSnapshot(for: .privacy)?.html, result.refresh?.html, "缓存被新版覆盖")
    }

    func testOfflineFallsBackToCache() async throws {
        StubURLProtocol.setHandler { [ok] _ in ok("<html><body>缓存版</body></html>") }
        let store = makeStore()
        _ = await store.load(for: .privacy, url: url)
        StubURLProtocol.setHandler { _ in throw URLError(.notConnectedToInternet) }
        let result = await store.load(for: .privacy, url: url)
        XCTAssertEqual(result.first.source, .cache)
        XCTAssertTrue(result.first.html.contains("缓存版"))
        XCTAssertNil(result.refresh, "刷新失败不给新快照")
        XCTAssertEqual(store.cachedSnapshot(for: .privacy)?.html, "<html><body>缓存版</body></html>", "失败不清缓存")
    }

    func testOfflineNoCacheFallsBackToBundle() async throws {
        StubURLProtocol.setHandler { _ in throw URLError(.notConnectedToInternet) }
        // 用本测试包当 bundle：GuardianCore 测试包里没有 Legal/privacy.html → 走空文档兜底
        let store = makeStore()
        let result = await store.load(for: .privacy, url: url)
        XCTAssertNil(result.refresh)
        XCTAssertTrue(result.first.html.contains("无法加载"), "无缓存无包内副本 → 空文档错误态")
    }

    func testHTTPErrorIsFailure() async throws {
        StubURLProtocol.setHandler { _ in
            (HTTPURLResponse(url: URL(string: "https://example.test/privacy.html")!, statusCode: 503,
                             httpVersion: nil, headerFields: nil)!, Data())
        }
        let store = makeStore()
        let result = await store.load(for: .privacy, url: url)
        XCTAssertNil(result.refresh, "5xx 视为失败")
        XCTAssertEqual(store.cachedSnapshot(for: .privacy), nil, "失败不写缓存")
    }

    func testNonHTMLBodyIsRejected() async throws {
        StubURLProtocol.setHandler { [ok] _ in ok("just plain text, no html tag") }
        let store = makeStore()
        let result = await store.load(for: .privacy, url: url)
        XCTAssertNil(result.refresh, "非 HTML 正文拒收")
        XCTAssertEqual(store.cachedSnapshot(for: .privacy), nil)
    }

    func testConcurrentFetchesShareOneRequest() async throws {
        let counter = Counter()
        StubURLProtocol.setHandler { [ok] _ in
            counter.increment()
            return ok("<html><body>once</body></html>")
        }
        let store = makeStore()
        async let a = store.fetchRemote(for: .terms, url: url)
        async let b = store.fetchRemote(for: .terms, url: url)
        let (sa, sb) = try await (a, b)
        XCTAssertEqual(sa, sb)
        XCTAssertEqual(counter.value, 1, "同 kind 并发合并为一次网络请求")
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.lock(); defer { lock.unlock() }; return count }
        func increment() { lock.lock(); count += 1; lock.unlock() }
    }
}
