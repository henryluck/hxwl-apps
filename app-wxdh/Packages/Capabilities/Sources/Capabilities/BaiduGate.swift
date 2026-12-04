import Foundation

/// 百度 SDK init 门控（1118 AR 步行导航）。
/// 纯函数（不链 SDK，测试靶可编）：「隐私同意 ∧ AK 非空」才放行——
/// 高德「同意时机=SDK 动作时机」红线同款：`BaiduMapSDK.start` 只许在此判真后调用。
public enum BaiduGate {
    public static func shouldStart(privacyAgreed: Bool, ak: String?) -> Bool {
        guard privacyAgreed, let ak, !ak.isEmpty else { return false }
        return true
    }
}
