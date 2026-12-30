import Foundation

// MARK: - 位置可用性判定（V4.12.5 L 组；对齐交付包 guard.cjs `location()`）
//
// 判定顺序（规格 02「L · 位置」）：① 家庭与角色 → ② 权益 → ③ 可用性。
// 客户端能判的只有 ①②（无家庭 / 非监护人 / 未订阅），③ 的「对方是否开了定位 / 网络 / 授权终止」
// 由服务端在快照里体现为 latest == nil（撤权必须同时清缓存）。本枚举是纯逻辑，GuardianKit 据此分流。

/// 查看某个家人位置的渲染状态
public enum LocationAvailability: Equatable {
    /// 当前家庭无成员关系 / 查看者不是监护人（同辈子女看子女）→ 原空态或同辈联系卡，不出地图
    case hidden
    /// 有查看资格但未订阅 → 沿用锁区（点击到订阅页）
    case locked
    /// 有查看资格 + 已订阅 + 有有效位置 → 正常地图卡
    case map
    /// 有查看资格 + 已订阅，但未返回有效位置（未定位 / 关定位 / 失联 / 断网 / 撤权）→ 统一提示卡
    case unavailable
}

public enum LocationAvailabilityPolicy {

    /// 判定入口。
    /// - Parameters:
    ///   - hasFamily: 当前家庭仍有成员关系
    ///   - isGuardianView: 查看者对目标是监护关系（父母看子女 / 子女看父母）
    ///   - paid: 订阅有效
    ///   - hasUsableLocation: 目标当前有效位置（`member.latest != nil`，服务端已按授权 / 有效期裁剪）
    public static func resolve(hasFamily: Bool, isGuardianView: Bool, paid: Bool,
                               hasUsableLocation: Bool) -> LocationAvailability {
        guard hasFamily, isGuardianView else { return .hidden }
        guard paid else { return .locked }
        return hasUsableLocation ? .map : .unavailable
    }

    /// 统一提示卡文案（L01 / L02 逐字；多原因同一提示，不显示具体原因 / 旧地图 / 地址 / 时间）
    public static func unavailableTitle(memberName: String) -> String {
        "暂时无法获取\(memberName)的位置"
    }

    public static let unavailableBody = "请确认家人的设备定位和网络是否正常"
    public static let unavailableAction = "重新获取"
}
