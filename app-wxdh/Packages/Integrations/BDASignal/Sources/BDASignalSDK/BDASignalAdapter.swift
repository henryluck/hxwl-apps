import Foundation
#if canImport(CBDASignalSDK)
import CBDASignalSDK
#endif

/// 巨量引擎（穿山甲）归因采集 SDK 适配层 —— 天枢文档 361-645。
///
/// 壳层通过 `#if canImport(BDASignalSDK)` 条件调用；SDK 未装配时全部空转。
/// 业务语义（何时初始化/延时上报/IDFA/Deeplink）由 App 壳层决定，本层仅做透传。
public enum BDASignalAdapter {
    ///  SDK 是否真正编译进二进制
    public static var isAvailable: Bool {
        #if canImport(CBDASignalSDK)
        return true
        #else
        return false
        #endif
    }

    /// 冷启动：注册可选参数（文档 §2.1/§2.3 userUniqueId 可传设备 id）。
    /// 隐私未同意时应先调 `enableDelayUpload()`，同意后调 `startSendingEvents()`。
    public static func initialize(userUniqueId: String?, launchOptions: [AnyHashable: Any]?) {
        #if canImport(CBDASignalSDK)
        if let uid = userUniqueId, !uid.isEmpty {
            BDASignalManager.register(withOptionalData: [kBDADSignalSDKUserUniqueId: uid])
        } else {
            BDASignalManager.register(withOptionalData: nil)
        }
        BDASignalManager.didFinishLaunching(options: launchOptions, connect: nil)
        #endif
    }

    /// 开启延时上报（隐私协议同意前调用，文档 §2.2）
    public static func enableDelayUpload() {
        #if canImport(CBDASignalSDK)
        BDASignalManager.enableDelayUpload()
        #endif
    }

    /// 允许数据上报（隐私协议同意后调用，文档 §2.2）——未调用会导致归因异常
    public static func startSendingEvents() {
        #if canImport(CBDASignalSDK)
        BDASignalManager.startSendingEvents()
        #endif
    }

    /// ATT 授权后开启 IDFA 采集（文档 §2.5）
    public static func enableIdfa(_ enable: Bool) {
        #if canImport(CBDASignalSDK)
        BDASignalManager.enableIdfa(enable)
        #endif
    }

    /// Deeplink clickid 采集（文档 §2.6）
    @discardableResult
    public static func analyseDeeplinkClickid(openURL: String) -> String? {
        #if canImport(CBDASignalSDK)
        return BDASignalManager.anylyseDeeplinkClickid(withOpenUrl: openURL)
        #else
        return nil
        #endif
    }

    /// 获取 clickid（归因可注入到请求/上报）
    public static var clickID: String? {
        #if canImport(CBDASignalSDK)
        return BDASignalManager.getClickId()
        #else
        return nil
        #endif
    }
}
