import Foundation

/// 订阅管理弹层的「当前套餐」名（自拟：周会员 / 终身会员 / 当前会员）。
/// 判断依据 `PayService.currentProductID` 与 spec 商品 id 的相等关系（纯函数可测）。
public enum SubscriptionPlanName {
    public static let weekly = "周会员"
    public static let lifetime = "终身会员"
    public static let fallback = "当前会员"
    public static func name(currentProductID: String?, weeklyProductID: String, lifetimeProductID: String) -> String {
        if !weeklyProductID.isEmpty, currentProductID == weeklyProductID { return weekly }
        if !lifetimeProductID.isEmpty, currentProductID == lifetimeProductID { return lifetime }
        return fallback
    }
}
