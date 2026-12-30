import Foundation

// MARK: - 展示用动态类型（feed.py::compose 的 kind 取值）

/// 展示用动态类型；rawValue 与服务端 `app/family/feed.py::compose` 的 kind 取值逐字一致。
public enum FeedItemKind: String, Equatable, CaseIterable {
    /// 地点进出
    case place
    /// 问候（子女 → 父母）
    case greet
    /// 报平安（父母 → 子女）
    case peace
    /// 久未出门提醒
    case inactivity
    /// SOS 求助
    case sos

    /// 服务端 kind 字符串 → 展示类型（未知字符串返回 nil）
    public init?(serverKind: String) {
        self.init(rawValue: serverKind)
    }
}

// MARK: - 首页动态合并结果

/// 首页动态与 SOS 横幅所需的合并结果。
public struct HomeFeedMerge: Equatable {
    /// 首页动态条目：仍待响应的 SOS 置顶在前，其余保持服务端顺序；按 id 去重
    public let items: [FeedItem]
    /// 仍待响应的 sosId（横幅与「去处理」入口用；服务端已按时间倒序，重复剔除）
    public let pendingSosIds: [Int]
    /// 服务端时间（feed/list 的 serverTime；「今日」判定基准——与服务端日界一致）。
    /// nil = 未带（bootstrap 合成口径）。
    public let serverTime: Millis?

    /// Task 34 起补充的公开构造（GuardianKit 的 HomeFeedModel 组装结果用；
    /// 隐式成员wise 构造器是 internal，跨包不可见）
    public init(items: [FeedItem], pendingSosIds: [Int], serverTime: Millis? = nil) {
        self.items = items
        self.pendingSosIds = pendingSosIds
        self.serverTime = serverTime
    }
}

// MARK: - 动态合并纯函数

/// 把服务端排好序的动态与待响应 SOS 合并出首页所需结构。
///
/// 服务端口径（`feed.py::home`）：`items` 先放任意日期的待响应 SOS（时间倒序），
/// 再放北京时间今天的动态（倒序）；`feed/list` 的 `pendingSos` 是 sosId 整数数组，
/// `bootstrap` 的 `pendingSos` 是 SOS 对象数组（README 注意项）。合并规则：
/// - 按 `id` / `sosId` 去重（同一条 SOS 的动态条目与置顶副本只保留一份）；
/// - 只置顶仍待响应（state == "pending"）的 SOS，已结束的不置顶也不进 pendingSosIds；
/// - `pendingSosIds` 保留服务端给出的顺序（时间倒序）。
public enum FeedMerge {

    /// feed/list 口径：items + 待响应 sosId 数组
    public static func home(items: [FeedItem], pendingSosIds: [Int]) -> HomeFeedMerge {
        // 防御：条目里明确已结束（sosState 非 pending）的 sosId 从横幅数组剔除；
        // 条目被 limit 截断的 sosId 原样保留（横幅需要完整清单）
        let finishedSosIds = Set(items.filter { item in
            item.kind == FeedItemKind.sos.rawValue
                && item.sosState != nil && item.sosState != "pending"
        }.compactMap(\.sosId))
        let pendingIds = deduped(pendingSosIds).filter { !finishedSosIds.contains($0) }
        let pendingIdSet = Set(pendingIds)
        var pendingItems: [FeedItem] = []
        var seen = Set<String>()
        var rest: [FeedItem] = []
        for item in items {
            let isPendingSOS = item.kind == FeedItemKind.sos.rawValue
                && item.sosId.map { pendingIdSet.contains($0) } == true
                && (item.sosState == nil || item.sosState == "pending")
            if isPendingSOS {
                if seen.insert(item.id).inserted { pendingItems.append(item) }
            } else {
                if seen.insert(item.id).inserted { rest.append(item) }
            }
        }
        return HomeFeedMerge(items: pendingItems + rest, pendingSosIds: pendingIds)
    }

    /// bootstrap 口径：items + 待响应 SOS 对象数组（SOS 对象合成 sos 动态条目，文案与服务端 compose 一致）。
    /// 服务端只下发 state == "pending" 的对象；非 pending 的输入忽略（历史条目走 feed/list）。
    public static func home(items: [FeedItem], pendingSos: [SOSItem]) -> HomeFeedMerge {
        let pending = pendingSos.filter { $0.state == "pending" }
        return home(items: items + pending.map(sosFeedItem), pendingSosIds: pending.map(\.id))
    }

    /// 仍待响应的 SOS 对象 → sos 动态条目（文案复刻 `feed.py::compose` 的 sos 分支）。
    /// 注：服务端对「响应人是查看者本人」时省称呼；SOS 对象不携带查看者 id，
    /// 合成时用响应人姓名（缺省「家人」），该分支仅兜底（bootstrap 只下发待响应 SOS）。
    public static func sosFeedItem(_ sos: SOSItem) -> FeedItem {
        let who = sos.isSelf ? "" : (sos.userName.isEmpty ? "家人" : sos.userName)
        let state: String
        if sos.state == "pending" {
            state = "待响应"
        } else {
            let name = (sos.responderName?.isEmpty == false) ? sos.responderName! : "家人"
            state = "\(name)已响应"
        }
        return FeedItem(
            id: "sos-\(sos.id)",
            refId: sos.id,
            kind: FeedItemKind.sos.rawValue,
            at: sos.createdAt,
            updatedAt: sos.respondedAt > 0 ? sos.respondedAt : sos.createdAt,
            whoId: sos.userId,
            whoName: sos.userName,
            isSelf: sos.isSelf,
            text: "\(who)发起了 SOS 求助",
            state: state,
            sosId: sos.id,
            sosState: sos.state,
            hasLocation: sos.hasLocation,
            whoAvatarUrl: sos.userAvatarUrl.isEmpty ? nil : sos.userAvatarUrl
        )
    }

    private static func deduped(_ ids: [Int]) -> [Int] {
        var seen = Set<Int>()
        return ids.filter { seen.insert($0).inserted }
    }
}
