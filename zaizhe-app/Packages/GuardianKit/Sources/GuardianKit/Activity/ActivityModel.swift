import Capabilities
import Combine
import GuardianCore
import Foundation

/// 动态页模型（Task 39；原型 child.html `activity` 入口）：
/// 顶部父母切换 + 近 7 天概况（activity/stats → StatsText）+ 待响应 SOS 横幅（feed/list）
/// + 按日明细（activity/history 分页 before 游标 + types 筛选）。
/// 锁态（activityWeek/activityHistory 未解锁）不发起对应请求——页面用 LockBlockView 包区块，
/// 模型侧同样把门（与 HomeFeedModel 同口径）。
@MainActor
public final class ActivityModel: ObservableObject {

    /// 服务端 activity/history 默认分页大小（app/family/feed.py HISTORY_LIMIT）
    public static let pageSize = 50

    @Published public private(set) var selectedParentId: Int?
    @Published public private(set) var stats: StatsResult?
    @Published public private(set) var pendingSosItems: [FeedItem] = []
    /// 已载入的历史条目（跨页平铺；分组在渲染侧由 `TimeText.dayKey` 现算——
    /// 与服务端 `_day_label` 同口径（-b6.md），避免给 HistoryGroup 补公开构造）
    @Published public private(set) var items: [FeedItem] = []
    @Published public private(set) var filter: HistoryFilter = .all
    @Published public private(set) var hasMore = false
    @Published public private(set) var loadingMore = false
    @Published public private(set) var loadFailed = false
    /// 首屏历史是否已出结论（测试反馈 12.26 表 row=33）：`items` 初值就是空数组，
    /// 若直接拿 `items.isEmpty` 判空态，进页首帧会先闪一下「暂无相关动态」再被数据替换。
    /// 请求成功（含真空）或失败都置 true；只有「还没拿到任何结论」时才显示加载态。
    @Published public private(set) var historyLoaded = false
    /// 近 7 天概况是否已出结论（同 row=33 口径：`stats` 为 nil 时先转圈，不闪「暂无数据」）
    @Published public private(set) var statsLoaded = false

    /// 刷新代际号（修复轮 I-1）：父母 / 筛选切换时 +1；在途请求写回 `@Published` 前校验，
    /// 过代际的响应（含失败）直接丢弃——晚到的旧请求不得覆盖新选择的数据。
    /// 父母 / 筛选变化必然伴随 generation 变化，故校验代际即等价校验「发起时的选择仍有效」。
    private var generation = 0
    /// 在途任务句柄：切换时取消（取消不计失败——HistoryCompose/HomeFeedModel 同口径）。
    /// `.task` / `.refreshable` / 回前台 / 解锁回填走的 `refresh()` 不持句柄，靠代际校验作废写回。
    private var refreshTask: Task<Void, Never>?
    private var loadMoreTask: Task<Void, Never>?

    let familyService: FamilyService   // 同模块 View 用于拼头像绝对 URL
    private let entitlement: any EntitlementReading
    private let session: SessionStore

    public init(familyService: FamilyService, entitlement: any EntitlementReading,
                session: SessionStore) {
        self.familyService = familyService
        self.entitlement = entitlement
        self.session = session
    }

    // MARK: 成员选择（原型 journalScope：非本人父母成员）

    public var parentChoices: [Member] {
        guard let snapshot = session.snapshot else { return [] }
        return SnapshotQueries.parentMembers(in: snapshot).filter { !$0.isSelf }
    }

    public var selectedParent: Member? {
        guard let selectedParentId else { return parentChoices.first }
        return parentChoices.first(where: { $0.userId == selectedParentId })
    }

    /// 切换所选父母（V4.12.5 D 组 D01 / D10：家庭动态按家庭查询，**不按当前联系人过滤**——
    /// 切人只刷新「近 7 天概况」与待响应横幅；列表、筛选、滚动位置原样保留）。
    public func selectParent(_ userId: Int) {
        guard selectedParentId != userId else { return }
        selectedParentId = userId
        stats = nil   // 换人后旧概况不再属于当前父母（避免显示上一个人的数字；失败不回填）
        statsLoaded = false
        startRefresh()
    }

    // MARK: 分组（渲染侧现算；标签「今天/昨天/M月d日」与服务端同口径）

    /// 按日分组（items 已是倒序；dayLabel 用 TimeText——-b6.md「与服务端 feed.py::_day_label 同口径」）
    public func groupedItems(now: Millis) -> [(key: String, label: String, items: [FeedItem])] {
        var out: [(key: String, label: String, items: [FeedItem])] = []
        for item in items {
            let key = TimeText.dayKey(item.updatedAt)
            if var last = out.last, last.key == key {
                last.items.append(item)
                out[out.count - 1] = last
            } else {
                out.append((key, TimeText.dayLabel(dayKey: key, now: now), [item]))
            }
        }
        return out
    }

    // MARK: 刷新

    /// 全量刷新（视图入口：首现 / 下拉 / 回前台 / 解锁回填）：发起时捕获当前代际快照，
    /// 被父母 / 筛选切换打断时写回自动作废。
    public func refresh() async {
        await refresh(generation: generation, reloadHistory: true)
    }

    /// 切换父母 / 筛选后的刷新入口（I-1）：代际 +1 使在途写回作废、取消两个在途任务
    /// （取消不计失败、不置 loadFailed），再发起全量刷新。
    private func startRefresh(reloadHistory: Bool = false) {
        // 首次选定联系人（尚无任何列表结论）必须拉历史；否则切人只刷概况 + 横幅（D01）
        let reloadHistory = reloadHistory || !historyLoaded
        generation += 1
        refreshTask?.cancel()
        loadMoreTask?.cancel()
        refreshTask = nil
        loadMoreTask = nil
        loadingMore = false
        if reloadHistory {
            // 筛选变化：列表重置回第一页（滚动位置由视图侧按筛选保留；V4.12.5 D10）
            hasMore = false
            historyLoaded = false
            refreshTask = Task { await refresh(generation: generation, reloadHistory: true) }
        } else {
            // 切人：列表不动，只刷概况 + 横幅
            refreshTask = Task { await refresh(generation: generation, reloadHistory: false) }
        }
    }

    /// 全量刷新：stats + feedList（待响应横幅）+ history 第一页。类型筛选变化也走这里（重置分页）。
    private func refresh(generation gen: Int, reloadHistory: Bool) async {
        guard let parent = selectedParent else { return }
        let weekLocked = LockPolicy.isLocked(.activityWeek, status: entitlement.status)
        let historyLocked = LockPolicy.isLocked(.activityHistory, status: entitlement.status)
        async let pendingTask: Void = loadPendingSos(generation: gen)
        if !weekLocked {
            let fresh = try? await familyService.activityStats(userId: parent.userId)
            // 过代际时提前 return 是有意依赖 async-let 的作用域取消：跳过末尾的
            // `await pendingTask` 会让未完成的横幅请求随作用域取消，走 loadPendingSos
            // 的「失败保留旧值」路径（M-2）——旧父母的横幅得以保留，不被新代际清写。
            guard gen == generation else { return }   // 过代际：不写任何状态（I-1）
            // 测试反馈 12.23 row=17：下拉几次概况就没了——此前 `try?` 失败把 nil 写进 stats，
            // 一次瞬时失败整个「近 7 天概况」卡片消失。改为失败保留旧值（与横幅 M-2 同口径）；
            // 切换父母时旧值在新值到达前短暂保留，由 selectedParentId 驱动的标题已先变。
            if let fresh { stats = fresh }
            statsLoaded = true
        } else if gen == generation {
            statsLoaded = true   // 锁态：视为已出结论
        }
        if !reloadHistory { /* 切人：家庭列表按家庭查询，与联系人无关（D01），不动 */ }
        else if !historyLocked {
            await loadHistoryPage(reset: true, generation: gen)
        } else if gen == generation {
            // 锁态不发请求（LockBlockView 盖着列表）：视为已出结论，否则解锁前一直转圈
            historyLoaded = true
        }
        await pendingTask
    }

    /// 待响应 SOS 横幅（feed/list limit 100；V4.12.5 D01：全家可见的待响应求助，不按所选联系人过滤）。
    /// 失败（含取消）保留旧值不清空——瞬时失败不该把待响应横幅藏掉（修复轮 M-2）。
    private func loadPendingSos(generation gen: Int) async {
        guard selectedParent != nil else { return }
        if let result = try? await familyService.feedList(limit: 100) {
            guard gen == generation else { return }   // 过代际：不写任何状态（I-1）
            let merged = FeedMerge.home(items: result.items, pendingSosIds: result.pendingSos)
            pendingSosItems = merged.items.filter {
                $0.kind == FeedItemKind.sos.rawValue && $0.sosState == "pending"
            }
        }
    }

    private func loadHistoryPage(reset: Bool, generation gen: Int) async {
        guard selectedParent != nil else { return }
        let before: Int64? = reset ? nil : nextBefore()
        do {
            // V4.12.5 D01 / D10：家庭动态按家庭 + 查看者 + 日期 + 类型查询，**不传 userId**
            //（禁止用当前选中成员作列表过滤条件；服务端 userId=None 即全家可见范围）
            let result = try await familyService.activityHistory(
                userId: nil, types: filter.serverTypes,
                before: before, limit: Self.pageSize)
            guard gen == generation else { return }   // 过代际：响应作废，不写任何状态（I-1）
            let page = result.groups.flatMap { $0.items }
            // 追加按 id 去重（同一游标边界重复返回时不再入列）
            var seen = Set(reset ? [] : items.map(\.id))
            let fresh = page.filter { seen.insert($0.id).inserted }
            items = reset ? page : items + fresh
            hasMore = page.count >= Self.pageSize
            loadFailed = false
            historyLoaded = true
        } catch is CancellationError {
            return   // 取消不计失败：保留旧列表与空态（HomeFeedModel 同口径）
        } catch let error as URLError where error.code == .cancelled {
            return   // 任务被取消时 URLSession 抛 URLError.cancelled，同口径不计失败
        } catch {
            guard gen == generation else { return }   // 过代际的失败也不写（I-1）
            if reset { items = [] }
            loadFailed = true
            historyLoaded = true   // 失败也是结论：显示「加载失败」而非加载态
        }
    }

    /// 下一页游标（严格小于最后一个已载条目的 updatedAt；服务端 feed.py 口径）。
    private func nextBefore() -> Int64? {
        items.last?.updatedAt
    }

    /// 滚动到底部附近的条目回调 → 加载下一页（句柄存 `loadMoreTask`，切换时可取消；
    /// 与切换引发的 `refresh(reset: true)` 互斥：取消 + 代际校验保证旧筛选的翻页
    /// 响应不会在重置之后追加进来）。
    public func loadMoreIfNeeded(current: FeedItem) async {
        guard hasMore, !loadingMore else { return }
        guard let index = items.firstIndex(where: { $0.id == current.id }),
              index >= items.count - 5 else { return }
        loadingMore = true
        let gen = generation
        loadMoreTask = Task {
            defer { loadingMore = false }
            await loadHistoryPage(reset: false, generation: gen)
        }
        await loadMoreTask?.value
    }

    public func setFilter(_ newFilter: HistoryFilter) {
        guard newFilter != filter else { return }
        filter = newFilter
        startRefresh(reloadHistory: true)
    }

    /// 列表渲染辅助：久未出门条目的补充行（附录 A；现算——翻页后自动更新）。
    public func outingNote(for item: FeedItem) -> String? {
        InactivityOutingNote.supplement(for: item, in: items)
    }
}

/// 「查看地点」上下文（spec 附录 A）：快照 places 按 placeId 取坐标；
/// placeId 未知/已删或服务端未带坐标 → lat/lng nil，PlaceCardSheet/MapViews 画「位置待设置」占位。
public struct PlaceCardContext: Equatable {
    public let name: String
    public let latitude: Double?
    public let longitude: Double?
    public let radiusMeters: Int?
    public init(name: String, latitude: Double?, longitude: Double?, radiusMeters: Int?) {
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.radiusMeters = radiusMeters
    }
}
