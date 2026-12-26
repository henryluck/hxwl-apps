import SwiftUI
import WebKit

/// 协议页 WebView：`loadHTMLString` 以在线 URL 为 base，页内互链（`terms.html` / `#anchor`）
/// 直接按在线地址解析；缓存/包内副本亦同款渲染（base 仍指在线域名，锚点可用）。
///
/// 注入一段 CSS 隐藏 html 自带的「返回」按钮（App 已叠加关闭钮；`history.length<2` 时它本来
/// 也隐藏，这里保险起见强制隐藏，避免 webview 内出现两个关闭入口）。
struct LegalWebView: UIViewRepresentable {
    let html: String
    /// 在线文档所在目录（用于解析相对链接）；nil 则不设 base
    var baseURL: URL? = nil

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.userContentController.addUserScript(WKUserScript(
            source: "(()=>{const s=document.createElement('style');s.textContent='[data-back]{display:none!important}';document.head.appendChild(s);})();",
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true))
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = UIColor(GuardianTheme.background)
        webView.scrollView.backgroundColor = UIColor(GuardianTheme.background)
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let next = html
        guard !next.isEmpty, context.coordinator.loadedHTML != next else { return }
        context.coordinator.loadedHTML = next
        context.coordinator.baseHost = baseURL?.host
        webView.loadHTMLString(next, baseURL: baseURL)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var loadedHTML: String?
        var baseHost: String?

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url, let scheme = url.scheme else {
                decisionHandler(.allow)
                return
            }
            // mailto / tel 等非 http(s) 交给系统
            guard scheme == "http" || scheme == "https" else {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            // 站内（与在线文档同 host）留在 webview；站外（公司官网等）用系统浏览器打开
            if let host = url.host, let base = baseHost, host != base {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}
