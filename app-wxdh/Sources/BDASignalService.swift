import Capabilities
import CoreKit
import Foundation
#if canImport(BDASignalSDK)
import BDASignalSDK
#endif

// MARK: - 巨量引擎（穿山甲）归因采集服务 —— 天枢文档 361-645 / 361-617 §8.4.2
//
// 职责（严格对齐文档时序）：
// 1. App 启动：enableDelayUpload（隐私未同意先延时）→ initialize 上报冷启动事件（§2.1/§2.3）
// 2. 隐私同意后：startSendingEvents（§2.2）——不调会导致归因异常
// 3. ATT 授权后：enableIdfa(true)（§2.5）
// 4. Deeplink：analyseDeeplinkClickid（§2.6）+ 注入归因请求（clickid）
//
// 边界：SDK 未装配（canImport 失败）时全部空转，不影响主流程。
public final class BDASignalService {
    private var initialized = false
    private var sendingStarted = false
    private var idfaEnabled = false

    public init() {}

    /// App 启动即调用：开启延时上报 + 注册设备 id + 上报冷启动事件。
    /// 隐私同意前只采集不上传；同意后必须调 `startSendingEvents()`。
    public func initialize() {
        guard !initialized, BDASignalAdapter.isAvailable else { return }
        initialized = true
        BDASignalAdapter.enableDelayUpload()
        BDASignalAdapter.initialize(userUniqueId: DeviceID.current, launchOptions: nil)
        Log.info("[BDASignal] 冷启动采集已初始化（延时上报开启，待隐私同意放行）")
    }

    /// 隐私协议同意后调用（老用户主界面出现 / 新用户走完引导）：允许数据上报。
    /// 新用户冷启时 FactoryApp.init 跳过了 initialize（引导页期间不得初始化 SDK），
    /// 这里先补 initialize 再放行上传，保证「同意 → init → startSending」一次到位。
    public func startSendingIfNeeded() {
        guard !sendingStarted, BDASignalAdapter.isAvailable else { return }
        if !initialized { initialize() }
        guard initialized else { return }
        sendingStarted = true
        BDASignalAdapter.startSendingEvents()
        Log.info("[BDASignal] 隐私已同意，数据上报已放行")
    }

    /// ATT 授权后开启 IDFA 采集；拒绝则关闭。
    public func setIdfaEnabled(_ enabled: Bool) {
        guard BDASignalAdapter.isAvailable, sendingStarted else { return }
        if enabled && !idfaEnabled {
            idfaEnabled = true
            BDASignalAdapter.enableIdfa(true)
            Log.info("[BDASignal] ATT 已授权，IDFA 采集开启")
        } else if !enabled && idfaEnabled {
            idfaEnabled = false
            BDASignalAdapter.enableIdfa(false)
        }
    }

    /// Deeplink clickid 采集（SwiftUI onOpenURL）。
    @discardableResult
    public func handleOpenURL(_ url: URL) -> Bool {
        guard BDASignalAdapter.isAvailable else { return false }
        let clickid = BDASignalAdapter.analyseDeeplinkClickid(openURL: url.absoluteString)
        if let clickid, !clickid.isEmpty {
            Log.info("[BDASignal] Deeplink clickid 已采集: \(clickid.prefix(12))…")
        }
        return clickid != nil
    }

    /// 归因请求可注入的 clickid（巨量采集到时带上）。
    /// 读取巨量 clickid（中台归因注入用）。
    /// 【2026-12-29 真机定位弹窗根因】SDK 的 `getClickId()` 内部会走 `+[BDASignalManager sharedInstance]`
    /// **隐式初始化**（建 WKWebView + 采集设备信息，含触发系统定位弹窗）。引导页期间 SDK 尚未
    /// initialize，这里直接返回 nil，绝不在隐私同意前把它拉起来；归因请求缺 clickid 可接受
    ///（无 deeplink 时本来就为空）。SDK 初始化后 `clickID` 才透传。
    public var clickID: String? {
        guard BDASignalAdapter.isAvailable, initialized else { return nil }
        return BDASignalAdapter.clickID
    }
}
