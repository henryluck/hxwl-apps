import Foundation

/// 订阅管理弹层的「当前套餐」名（自拟：周会员 / 年会员 / 当前订阅）。
/// 判断依据 `PayService.currentProductID` 与 spec 商品 id 的相等关系（纯函数可测）。
public enum SubscriptionPlanName {
    public static let weekly = "周会员"
    public static let yearly = "年会员"
    public static let fallback = "当前订阅"
    public static func name(currentProductID: String?, weeklyProductID: String, yearlyProductID: String) -> String {
        if !weeklyProductID.isEmpty, currentProductID == weeklyProductID { return weekly }
        if !yearlyProductID.isEmpty, currentProductID == yearlyProductID { return yearly }
        return fallback
    }
}
