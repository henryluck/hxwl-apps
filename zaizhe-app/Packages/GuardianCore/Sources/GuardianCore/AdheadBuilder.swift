import Foundation

// MARK: - adhead 构造（与参考 makeAdhead() 字段一致；设备信息与时间注入，便于纯逻辑测试）
//
// 服务端 app/adheader.py 只做透传 + 覆盖固定字段（platform/phoneType/manufacturer/
// currentChannel/version/versionCode）+ 注入 ip/timestamp；prdId 以客户端为权威来源。
// version 3.0.6.5 / versionCode 3065 / currentChannel 61 是天枢文档规定的不变值。

/// 设备与版本画像：装配层（壳 AppContainer）采集后注入；GuardianCore 不碰 UIKit。
public struct DeviceProfile {
    /// 机器标识（uname machine，如 iPhone15,2）
    public let phone: String
    /// UIDevice.model（如 iPhone）
    public let model: String
    public let systemVersion: String
    /// Keychain 持久 UUID（去横线小写；KeychainStore 读写由装配层负责）
    public let deviceId: String
    public let appVersion: String
    public let appVersionCode: Int
    /// 天枢产品 id（spec.json integrations.zhongtai.prdId；服务端透传）
    public let prdId: String
    /// 渠道号（天枢固定 61）
    public let channel: Int
    public let packageName: String
    /// IDFA（ATT 授权非零或数盟回退；默认空串）。var（Task 25）：IDFA 在 ATT 决策后才到货，
    /// 装配层收到信号后原地更新（参考实现为请求时现读 signals 的迁移口径）。
    public var idfa: String
    /// 数盟 CDID；获取成功赋值，取不到用 "none"（文档 §5）。var（Task 25）：CDID 异步到货后更新。
    public var digitalUnionId: String

    public init(phone: String, model: String, systemVersion: String, deviceId: String,
                appVersion: String, appVersionCode: Int, prdId: String, channel: Int,
                packageName: String, idfa: String, digitalUnionId: String) {
        self.phone = phone
        self.model = model
        self.systemVersion = systemVersion
        self.deviceId = deviceId
        self.appVersion = appVersion
        self.appVersionCode = appVersionCode
        self.prdId = prdId
        self.channel = channel
        self.packageName = packageName
        self.idfa = idfa
        self.digitalUnionId = digitalUnionId
    }
}

/// adhead 状态与构造器。登录成功写入 userId；归因成功回填 activityChannel；
/// CAID 就绪后写入 zgxMap。Swift 5 语言模式，调用方保证单线程（主线程/串行队列）使用。
public final class AdheadBuilder {
    /// var（Task 25）：IDFA/数盟 CDID 在 ATT 决策与数盟回调后才到货，装配层更新
    /// profile.idfa / profile.digitalUnionId（struct var 成员经类引用原地变更）。
    public var profile: DeviceProfile
    /// 毫秒时间戳来源（测试注入固定值）
    public var now: () -> Int64
    /// 天枢 userId（login 成功后写入；login 请求本身不带）
    public var userId: Int64?
    /// 归因响应的 activityChannel 回填
    public var activityChannel: Int
    /// 广点通 CAID（zgxMap 字段，与 phoneId 同层级）；就绪后由装配层写入
    public var zgxMap: [String: Any]?

    public init(profile: DeviceProfile, now: @escaping () -> Int64 = {
        Int64(Date().timeIntervalSince1970 * 1000)
    }) {
        self.profile = profile
        self.now = now
        self.activityChannel = 0
    }

    /// 构造 adhead。`forceNoUserId`：login 接口绝不带 userId（userId 是 login 的返回值）。
    public func makeAdhead(forceNoUserId: Bool = false) -> [String: Any] {
        var adhead: [String: Any] = [
            "phone": profile.phone,
            "model": profile.model,
            "sys": profile.systemVersion,
            "sysVersion": profile.systemVersion,
            "platform": "iOS",
            "phoneType": "iOS",
            "manufacturer": "Apple",
            "deviceId": profile.deviceId,
            "prdId": profile.prdId,
            "currentChannel": profile.channel,
            "appVersion": profile.appVersion,
            "appVersionCode": profile.appVersionCode,
            "version": "3.0.6.5",
            "sdk_version": "3.0.6.5",
            "versionCode": 3065,
            "packageName": profile.packageName,
            "phoneId": profile.idfa,
            "imei": profile.idfa,
            "activityChannel": activityChannel,
            "digitalUnionId": profile.digitalUnionId,
            "timestamp": now(),
        ]
        if let uid = userId, !forceNoUserId { adhead["userId"] = uid }
        if let zgx = zgxMap, !zgx.isEmpty { adhead["zgxMap"] = zgx }
        return adhead
    }
}
