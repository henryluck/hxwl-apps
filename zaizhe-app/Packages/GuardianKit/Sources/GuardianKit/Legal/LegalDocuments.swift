import Foundation
import GuardianCore

/// 协议页文档源的全局配置（隐私政策 / 用户协议在线 HTML 的 URL + 缓存存储）。
///
/// 2026-12-26 口径：正文以 server 在线 HTML 为唯一事实源；App 缓存一份，URL 不可访问时
/// 展示缓存（既无缓存则展示包内 `Legal/*.html` 副本）。壳层 `RootView` 启动时
/// `configure` 一次；`LegalPageSheet` 默认读 `.shared`（UI 测试可注入关闭联网的实例）。
@MainActor
public final class LegalDocuments: ObservableObject {
    public static let shared = LegalDocuments()

    public let store: LegalDocumentStore
    /// 在线文档地址；nil = 不联网（纯包内副本，UI 测试用）
    public private(set) var urls: [LegalKind: URL] = [:]

    private var remoteEnabled = true

    public init(store: LegalDocumentStore = LegalDocumentStore()) {
        self.store = store
    }

    /// 壳层调用：登记两份文档的在线 URL。
    /// - Parameter remoteEnabled: false = 不联网（UI 测试夹具 / 离线走查），只展示包内副本与既有缓存。
    public func configure(privacyURL: URL, termsURL: URL, remoteEnabled: Bool = true) {
        urls[.privacy] = privacyURL
        urls[.terms] = termsURL
        self.remoteEnabled = remoteEnabled
    }

    public func url(for kind: LegalKind) -> URL? {
        remoteEnabled ? urls[kind] : nil
    }
}

extension LegalDocumentStore.Kind {
    public init(_ kind: LegalKind) {
        switch kind {
        case .privacy: self = .privacy
        case .terms: self = .terms
        }
    }
}
