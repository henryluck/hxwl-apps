import BDASignalSDK
import Foundation

/// 巨量引擎归因采集门面：冷启动上报 / IDFA 开关 / Deeplink clickid 采集。
/// 对接文档：天枢《iOS 对接巨量归因SDK》（BDASignalSDK 2.0.0）。
/// 无凭据需求（区别于广点通的 actionSetId/secretKey）——SDK 自采集，spec 只配开关。
public enum JuliangAttribution {

    /// 启动上报（App 启动同步调用，须在中台归因请求前）：
    /// 注册可选参数（业务用户 id，非必传，此处传 IDFV 作设备标识）+ 上报冷启动事件。
    /// 本 App 隐私协议随首次启动同意、无阻塞弹窗，按文档 2.2 备注
    /// 「没有隐私协议弹窗的，可以忽略本步骤」——不走延时上报
    /// （enableDelayUpload/startSendingEvents 一旦开启延时未放开会造成归因异常，不用最稳）。
    /// SwiftUI 生命周期无 launchOptions/connectionOptions，两个参数按 nil 透传
    /// （deeplink clickid 由 handleOpenURL 单独采集，不依赖冷启参数）。
    public static func setup(userId: String?) {
        if let userId, !userId.isEmpty {
            BDASignalManager.register(withOptionalData: [kBDADSignalSDKUserUniqueId: userId])
        }
        // 与 GDT 先例同因（my-rules #24）：ObjC 选择器 didFinishLaunchingWithOptions:
        // connectOptions: 的 Swift 导入签名不稳定，选择器直呼最稳；两参皆传 nil
        _ = BDASignalManager.perform(
            NSSelectorFromString("didFinishLaunchingWithOptions:connectOptions:"),
            with: nil, with: nil)
    }

    /// ATT 授权同意后调用（文档 2.5）：允许 SDK 采集 IDFA。拒绝/未决定不调用。
    public static func enableIdfa() {
        BDASignalManager.enableIdfa(true)
    }

    /// 任意 URL Scheme / Universal Link 唤起时采集 clickid（文档 2.6）。
    /// 返回值为 SDK 提取到的 clickid（通常无需关心），@discardableResult。
    @discardableResult
    public static func handleOpenURL(_ url: URL) -> String? {
        BDASignalManager.anylyseDeeplinkClickid(withOpenUrl: url.absoluteString)
    }

    /// 注册上报结果回调（验收用；SDK 自身亦打 console「采集SDK上报结果」日志，文档 2.4）。
    /// ObjC NSDictionary 经 block 导入为 [AnyHashable: Any]。
    public static func onUploadResult(_ handler: @escaping ([AnyHashable: Any]) -> Void) {
        BDASignalManager.registerEventUploadCallback { result in
            if let result {
                handler(result)
            }
        }
    }
}
