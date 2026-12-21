import Foundation

/// 中台设备信号：ATT 决策后的 IDFA/IDFV 解析结果 + 数盟产物。
/// 由壳层（AppContainer）以闭包注入 ZhongtaiClient——Capabilities 不依赖具体 SDK 包
/// （同 caidProvider 注入模式）。数盟包未装配时返回 nil，adhead 回退默认值。
public struct ZhongtaiDeviceSignals: @unchecked Sendable {
    /// 最终写入 adhead.phoneId/imei 的 IDFA（ATT 授权非零，或数盟 getAdsID 非零回退）；取不到为 nil
    public var idfa: String?
    /// idfa_u：用户授权且拿到非零 IDFA
    public var idfaAuthorized: Bool
    /// idfa_s：数盟取到非零 IDFA
    public var idfaFromShumeng: Bool
    /// 数盟 CDID；未获取为 nil（adhead.digitalUnionId 回退 "none"）
    public var shumengCDID: String?
    /// IDFV（归因 idfv 字段与神策公共属性 idfv；Task 25 新增，模拟器同样有值）
    public var idfv: String?

    public init(idfa: String?, idfaAuthorized: Bool, idfaFromShumeng: Bool,
                shumengCDID: String?, idfv: String? = nil) {
        self.idfa = idfa
        self.idfaAuthorized = idfaAuthorized
        self.idfaFromShumeng = idfaFromShumeng
        self.shumengCDID = shumengCDID
        self.idfv = idfv
    }
}
