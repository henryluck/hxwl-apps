import GuardianCore
import SwiftUI
import WebKit

/// App 内协议页（spec §5.8 弹层：隐私政策 / 用户协议）。
///
/// 2026-12-26 起正文改为 server 在线 HTML（`LegalDocuments` 登记 URL）：
///   · 磁盘缓存命中 → 立刻展示缓存，后台刷新；
///   · 无缓存 → 拉在线，成功落缓存；
///   · 在线失败 → 展示缓存；既无缓存则展示包内 `Legal/{privacy,terms}.html` 副本。
/// 页面由 `WKWebView` 渲染（html 自带标题栏、目录、锚点与「返回」），App 只叠加关闭按钮。
public struct LegalPageSheet: View {
    let kind: LegalKind
    let onClose: () -> Void
    @StateObject private var loader: LegalLoader

    public init(kind: LegalKind, onClose: @escaping () -> Void,
                documents: LegalDocuments = .shared) {
        self.kind = kind
        self.onClose = onClose
        _loader = StateObject(wrappedValue: LegalLoader(kind: kind, documents: documents))
    }

    public var body: some View {
        ZStack(alignment: .topTrailing) {
            GuardianTheme.background.ignoresSafeArea()
            LegalWebView(html: loader.html, baseURL: loader.baseURL)
                .opacity(loader.html.isEmpty ? 0 : 1)
                .accessibilityIdentifier("legal.web")
            if loader.isLoading {
                ProgressView()
                    .tint(GuardianTheme.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button {
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(GuardianTheme.card))
            }
            .padding(.trailing, 17)
            .padding(.top, 8)
            .accessibilityIdentifier("legal.close")
            .accessibilityLabel("关闭")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("legal.root")
        .task { await loader.start() }
    }
}

// MARK: - 加载状态

/// 协议页加载器：首屏缓存 → 后台刷新在线 → 落缓存。
@MainActor
final class LegalLoader: ObservableObject {
    @Published var html: String = ""
    @Published var isLoading = true
    /// 在线文档目录（webview 相对链接 / 互链的 base）；不联网时为 nil
    @Published var baseURL: URL?

    private let kind: LegalKind
    private let documents: LegalDocuments
    private var started = false

    init(kind: LegalKind, documents: LegalDocuments) {
        self.kind = kind
        self.documents = documents
        baseURL = documents.url(for: kind)?.deletingLastPathComponent()
    }

    func start() async {
        guard !started else { return }
        started = true
        let storeKind = LegalDocumentStore.Kind(kind)
        let store = documents.store
        // 先用缓存/包内占位首屏（有则不转圈）
        if let cached = store.cachedSnapshot(for: storeKind) {
            html = cached.html
        } else if let bundled = store.bundledSnapshot(for: storeKind) {
            html = bundled.html
        }
        guard let url = documents.url(for: kind) else {
            isLoading = false
            return
        }
        let result = await store.load(for: storeKind, url: url)
        if let refreshed = result.refresh {
            html = refreshed.html
        } else if html.isEmpty {
            html = result.first.html
        }
        isLoading = false
    }
}
