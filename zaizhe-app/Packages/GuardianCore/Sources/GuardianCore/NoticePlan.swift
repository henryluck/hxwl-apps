import Foundation

// MARK: - 推送呈现与跳转计划（Task 42；spec §5.7）

/// 前台收到推送的呈现计划：
/// - 发起求助（time-sensitive）→ 全屏警示层（spec §5.7；README：只有发起求助的推送是 time-sensitive）；
/// - 问候/报平安/家人回复/家人加入（data.type = message / family）与 SOS 响应（active 级）→ 轻提示条；
/// - 其余（data.type = feed 的地点进出/久未出门）→ 静默刷新。
/// 标题与正文取推送 alert 原文（服务端拼好），本计划只决定呈现形态。
public enum ForegroundNoticePlan: Equatable {
    /// 全屏警示层（带 sosId 打开求助详情）
    case sosAlert(sosId: Int)
    /// 轻提示条（标题/正文由调用方从通知 alert 取）
    case banner
    /// 只刷新数据，不打扰
    case silentRefresh

    /// - Parameters:
    ///   - dataType: 推送自定义键 `type`（family|feed|message|sos）
    ///   - sosId: 推送自定义键 `sosId`
    ///   - timeSensitive: 通知内容 interruptionLevel == .timeSensitive
    public static func resolve(dataType: String?, sosId: Int?, timeSensitive: Bool) -> ForegroundNoticePlan {
        if dataType == "sos" {
            if let sosId, timeSensitive { return .sosAlert(sosId: sosId) }
            return .banner
        }
        if dataType == "message" || dataType == "family" { return .banner }
        return .silentRefresh
    }
}

/// 点击通知的跳转（spec §5.7：按类型跳到 SOS 弹窗、动态页、首页）。
public enum PushTapRoute: Equatable {
    case openSOS(sosId: Int)
    case openActivity
    case openHome

    /// - Parameters:
    ///   - dataType: 推送自定义键 `type`
    ///   - sosId: 推送自定义键 `sosId`（sos 推送缺 sosId 时无法路由 → nil）
    public static func resolve(dataType: String?, sosId: Int?) -> PushTapRoute? {
        switch dataType {
        case "sos":
            guard let sosId else { return nil }
            return .openSOS(sosId: sosId)
        case "feed", "family":
            return .openActivity
        case "message":
            return .openHome
        default:
            return nil
        }
    }
}

/// 成员加入差分：创建者视角快照轮询发现新增成员 → 轻提示条（推送不可用时的兜底，联调用）。
public enum FamilyJoinDiff {

    /// 恰好新增一名成员时返回其称呼；首帧无基线、无变化、一次多人变动均返回 nil。
    public static func joinedMemberName(previousIds: [Int], currentMembers: [Member]) -> String? {
        guard !previousIds.isEmpty else { return nil }
        let previous = Set(previousIds)
        let added = currentMembers.filter { !previous.contains($0.userId) }
        guard added.count == 1, currentMembers.count > previousIds.count else { return nil }
        return added[0].displayName
    }
}

/// 轻提示条文案（原型 family.html notice 逐字；标题/正文也直接采用推送 alert 原文，二者同源）。
public enum NoticeBannerCopy {
    /// 收到问候/报平安的标题（推送 title 原文）
    public static let greetingTitle = "收到家人问候"
    /// 家人加入的标题（推送 title 原文）
    public static let familyJoinTitle = "家庭成员加入"
    /// 家人加入正文（推送 body 原文：`{name}加入了你创建的家庭`）
    public static func familyJoinBody(joinedName: String) -> String {
        "\(joinedName)加入了你创建的家庭"
    }
    /// 问候/报平安正文（推送 body 原文：`{sender}：{body}`）。
    /// 保留（Task 42 审查 O5，收尾 Task 44 6h-1 口径）：生产横幅的正文直接用推送 alert 原文、
    /// 不经本拼接，当前无生产调用方——有测试钉死文案形态，横幅若改走同源拼接可直接复用。
    public static func greetingBody(senderName: String, body: String) -> String {
        "\(senderName)：\(body)"
    }
}
