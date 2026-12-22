import Foundation

/// 会员权益弹层文案（原型 child.html `services.benefits` 逐字；标题 + 4 条权益条目）。
/// 与 `VipCardCopy.perks`（卡片上的短词条）是两组文案，互不复用。
public enum BenefitsCopy {
    public static let title = "会员权益"
    public static let items = [
        "实时位置共享 · 查看父母当前位置",
        "到家离开提醒 · 常用地点自动通知",
        "今日轨迹回顾 · 查看当天的出行记录",
        "家人求助响应 · 向家人发出求助并查看位置",
    ]
    /// 关闭按钮（原型 dialog 的 × 关闭；自拟无障碍标签）
    public static let closeLabel = "关闭"
}
