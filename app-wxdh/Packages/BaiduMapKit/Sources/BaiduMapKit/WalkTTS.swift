import Foundation
@_exported import BaiduSDKsBridge

/// 步行诱导 TTS 封装（1118 Task 6）：BNOpenTTComponent 三件套鉴权（协议官方口径）。
///
/// ⚠️ 设备门：sim 分片不含 TTS 引擎核心（houyi 缺件——SDK-BINARIES 台账），
/// BMK 实调全部 `#if !targetEnvironment(simulator)`；sim 侧空实现（诱导无语音）。
/// 鉴权一次性（幂等）；播报接口经 BNOpenTTSComponentInstance（SDK 宏）。
public enum WalkTTS {
    private static var authorized = false

    /// 一次性鉴权（spec.integrations.baidu.tts* 三键；BNOpenTTComponentProtocol.authorizeAppId）
    public static func start(appID: String, apiKey: String, secretKey: String,
                             completion: ((Bool) -> Void)? = nil) {
        #if !targetEnvironment(simulator)
        if authorized { completion?(true); return }
        BNOpenTTSComponentManager.shareInstance().getTTSComponent().authorizeAppId(
            appID, apiKey: apiKey, secretKey: secretKey) { ok in
            authorized = ok
            completion?(ok)
        }
        #else
        completion?(false)
        #endif
    }

    /// 诱导播报（步行导航语音由 SDK 内部经组件发声——本方法供自定文案补充播报）
    public static func speak(_ text: String) {
        // BNOpenTTComponentProtocol 仅暴露鉴权接口；播报由 WalkNavi 引擎内部驱动
        // （BMKWalkNaviLaunchParam 的 TTS 配置）。保留占位接口供 v2 自定文案。
        _ = text
    }

    public static func stop() {
        // 同上：停播由引擎退出流程驱动（ARWalkScreen 退出时引擎 destroy）。
    }
}
