import Foundation
import WebKit

/// WebView UA 捕获：归因 uaWeb 字段用（Demo AppUtils.getWebViewUserAgent 口径）。
/// 启动时懒取一次缓存（WKWebView evaluateJavaScript("navigator.userAgent")），失败保持 nil。
final class UserAgentFetcher: @unchecked Sendable {
    static let shared = UserAgentFetcher()
    private let lock = NSLock()
    private var _ua: String?
    private var fetching = false

    var ua: String? { lock.lock(); defer { lock.unlock() }; return _ua }

    /// 冷启动调用；WebView 须主线程建，取到后回填（归因发起前大概率就绪，未就绪则该次不带 uaWeb）。
    func fetch() {
        DispatchQueue.main.async { [self] in
            lock.lock()
            if _ua != nil || fetching { lock.unlock(); return }
            fetching = true
            lock.unlock()
            let webView = WKWebView()
            webView.evaluateJavaScript("navigator.userAgent") { [weak self] result, _ in
                guard let self, let ua = result as? String, !ua.isEmpty else { return }
                self.lock.lock(); self._ua = ua; self.fetching = false; self.lock.unlock()
            }
        }
    }
}
