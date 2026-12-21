import Foundation

/// 首页二级路由（父母端 NavigationStack 推入与子女端设置入口共用；壳层 RootView 按 case 渲染目的地）。
public enum HomeRoute: Hashable {
    /// 家庭设置（Task 35）
    case familySettings
    /// 我的（Task 35）
    case profile
    /// 父母端 · 今日动态全部（Task 34）
    case parentFeed
    /// 常用地点与围栏（Task 36）
    case fences
    /// 久未出门提醒（Task 36）
    case inactivity
    /// 家庭消息（Task 36）
    case familyMessages
    /// 地点编辑（placeID nil = 新增；Task 36）
    case placeEdit(placeID: Int?, isHome: Bool)
    /// 位置与今日轨迹（Task 38；memberName 供标题）
    case track(userId: Int, memberName: String)
}
