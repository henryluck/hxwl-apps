import Foundation

/// 协议页文档源（在线优先 + 磁盘缓存 + 包内兜底）。
///
/// 口径（2026-12-26）：隐私政策 / 用户协议正文以 server 在线 HTML 为唯一事实源，
/// App 不再自绘正文。加载顺序：
///   1. 磁盘缓存命中 → 立刻展示缓存，同时后台刷新（刷新成功覆盖缓存并通知）；
///   2. 无缓存 → 请求在线 URL，成功写缓存并展示；
///   3. 在线失败且有缓存 → 展示缓存（缓存即兜底）；
///   4. 在线失败且无缓存 → 展示包内 `Legal/{privacy,terms}.html` 副本（随版本冻结的离线兜底）。
///
/// 纯逻辑、不碰 UIKit/WebKit；URLSession 可注入（测试用 StubURLProtocol）。
public final class LegalDocumentStore: @unchecked Sendable {
    public enum Kind: String, CaseIterable {
        case privacy
        case terms
    }

    /// 一次加载的结果快照（页面按此渲染；`isStale` 用于标记「在线失败、正在展示缓存」）
    public struct Snapshot: Equatable {
        public let html: String
        /// html 的来源：online = 刚从 server 拿到；cache = 磁盘缓存；bundle = 包内副本
        public let source: Source
        public enum Source: Equatable { case online, cache, bundle }
    }

    private let session: URLSession
    private let cacheDirectory: URL
    private let bundle: Bundle
    private let lock = NSLock()
    private var inflight: [Kind: Task<Snapshot, Error>] = [:]

    /// - Parameters:
    ///   - session: 网络会话（默认 .shared；测试注入 stub）
    ///   - cacheDirectory: 磁盘缓存目录（默认 Caches/Legal）
    ///   - bundle: 包内副本所在 bundle（默认 main；测试注入合成 bundle）
    public init(session: URLSession = .shared,
                cacheDirectory: URL? = nil,
                bundle: Bundle = .main) {
        self.session = session
        self.bundle = bundle
        self.cacheDirectory = cacheDirectory
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Legal", isDirectory: true)
    }

    // MARK: - 对外

    /// 磁盘缓存（无则 nil）
    public func cachedSnapshot(for kind: Kind) -> Snapshot? {
        guard let html = readCache(kind), !html.isEmpty else { return nil }
        return Snapshot(html: html, source: .cache)
    }

    /// 包内副本（无则 nil；只在既无缓存又拉不到在线时作最后兜底）
    public func bundledSnapshot(for kind: Kind) -> Snapshot? {
        guard let url = bundle.url(forResource: kind.rawValue, withExtension: "html", subdirectory: "Legal"),
              let html = try? String(contentsOf: url, encoding: .utf8), !html.isEmpty else { return nil }
        return Snapshot(html: html, source: .bundle)
    }

    /// 请求在线文档；成功写磁盘缓存并返回。同 kind 并发请求合并为一个。
    public func fetchRemote(for kind: Kind, url: URL) async throws -> Snapshot {
        lock.lock()
        if let task = inflight[kind] {
            lock.unlock()
            return try await task.value
        }
        let target = cacheURL(kind)
        let task = Task<Snapshot, Error> { [session] in
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            guard let html = String(data: data, encoding: .utf8), html.contains("<html") else {
                throw URLError(.cannotDecodeContentData)
            }
            try Self.write(html, to: target)
            return Snapshot(html: html, source: .online)
        }
        inflight[kind] = task
        lock.unlock()
        defer { lock.lock(); inflight[kind] = nil; lock.unlock() }
        do {
            return try await task.value
        } catch {
            throw error
        }
    }

    /// 一步到位：缓存优先展示 + 后台刷新。返回 (首屏快照, 刷新结果)。
    /// 页面用法：先按 first 渲染；若 refresh 非 nil 且 source == .online 则替换为新正文。
    public func load(for kind: Kind, url: URL) async -> (first: Snapshot, refresh: Snapshot?) {
        let cached = cachedSnapshot(for: kind)
        do {
            let remote = try await fetchRemote(for: kind, url: url)
            return (cached ?? remote, remote)
        } catch {
            if let cached {
                return (cached, nil)
            }
            if let bundled = bundledSnapshot(for: kind) {
                return (bundled, nil)
            }
            // 在线失败、无缓存、包内也没有：返回空文档，页面显示错误态
            return (Snapshot(html: emptyDocument(kind), source: .bundle), nil)
        }
    }

    // MARK: - 磁盘缓存

    private func cacheURL(_ kind: Kind) -> URL {
        cacheDirectory.appendingPathComponent("\(kind.rawValue).html")
    }

    private func readCache(_ kind: Kind) -> String? {
        try? String(contentsOf: cacheURL(kind), encoding: .utf8)
    }

    private static func write(_ html: String, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try html.write(to: file, atomically: true, encoding: .utf8)
    }

    private func emptyDocument(_ kind: Kind) -> String {
        "<!doctype html><html lang=\"zh-CN\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"></head><body style=\"font-family:-apple-system,sans-serif;padding:32px 20px;color:#655f73\">协议内容暂时无法加载，请检查网络后稍后重试。</body></html>"
    }
}
