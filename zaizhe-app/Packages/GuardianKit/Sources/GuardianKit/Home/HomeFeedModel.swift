import Capabilities
import Combine
import GuardianCore
import Foundation

/// 首页动态模型（两端共用：feedList(limit: 3) → FeedMerge.home → 前缀 3 条）。
/// 锁态（今日动态区块未解锁）不发起请求；动态/SOS 的完整实现在实时业务阶段。
@MainActor
public final class HomeFeedModel: ObservableObject {
    @Published public private(set) var feed: HomeFeedMerge?
    @Published public private(set) var loadFailed = false
    /// 是否已得出一次加载结论（成功或失败）。false = 首次加载仍在途——视图显示加载占位
    /// 而不是「暂无家庭动态」空态（测试反馈 12.31 表 row 58：冷启动进入 App 后今日动态
    /// 先空一段时间才补出数据，观感像「没有数据」）。
    @Published public private(set) var hasLoaded = false

    private let familyService: FamilyService
    private let entitlement: any EntitlementReading
    /// 在途标志（Task 44 6g-4 收敛：轮询 tick 与下拉刷新并发时保旧值）。
    /// 刻意用普通 private var 而非 @Published——纯内部状态，不上 UI；
    /// @Published 的每次刷新起止都会发 objectWillChange、触发无谓重绘。
    /// refresh()/refreshAll() 均无参（不按成员切换），在途跳过不会丢掉切换请求。
    private var refreshing = false

    public init(familyService: FamilyService, entitlement: any EntitlementReading) {
        self.familyService = familyService
        self.entitlement = entitlement
    }

    /// 首页口径刷新。
    /// 测试反馈（12.29 表 row=45 / 46）：此前 limit 3 + `prefix(3)` 前缀截断——多条待响应 SOS
    /// 置顶后把报平安/问候全挤出 3 条，守护页「今日动态」只剩 SOS（动态页却完整）；
    /// 且被截断的条目在 SOS 响应后顺序漂移，看起来「排序不对」。改为与父母端首页同口径：
    /// 全量当天动态（服务端 home 已限定当天 + 待响应 SOS 置顶），不再前缀截断。
    public func refresh() async {
        // 锁态门：LockPolicy.isLocked 对所有区块同判（status != .subscribed），`.childFeed`
        // 只表意「这是首页动态区块」；父母端共用本模型时语义不变（审查 M-9：参数不分行注释说明）。
        guard !LockPolicy.isLocked(.childFeed, status: entitlement.status) else { return }
        guard !refreshing else { return }   // 在途跳过（Task 44 收敛：轮询 tick 与下拉刷新并发时保旧值）
        refreshing = true
        defer { refreshing = false }
        do {
            let result = try await familyService.feedList(limit: 100)
            let merged = FeedMerge.home(items: result.items, pendingSosIds: result.pendingSos)
            feed = HomeFeedMerge(items: merged.items, pendingSosIds: merged.pendingSosIds,
                                 serverTime: result.serverTime)
            loadFailed = false
            hasLoaded = true
        } catch is CancellationError {
            return   // 视图消失/下拉取消不算失败，保留空态或旧数据（审查 M-1）
        } catch let error as URLError where error.code == .cancelled {
            return   // 任务被取消时 URLSession 抛 URLError.cancelled（非 CancellationError），同口径不计失败
        } catch {
            loadFailed = true   // 静默：动态区保持空态/旧数据，9020 已由 FamilyService 刷新权益
            hasLoaded = true    // 失败也是结论：视图转「加载失败，下拉重试」而不是一直转圈
        }
    }

    /// 今日动态全部页（ParentFeedView）的全量口径：limit 100，不做前缀截断、全量覆盖
    /// `feed`（首页口径只存前 3 条；两页各自的 `.task` 出现时重拉，互不残留）。
    public func refreshAll() async {
        // 锁态门：同 refresh 的说明，`.parentFeed` 表意「这是父母端全量动态页」。
        guard !LockPolicy.isLocked(.parentFeed, status: entitlement.status) else { return }
        guard !refreshing else { return }   // 在途跳过（同 refresh；取消路径经 defer 复位，M-1 口径不变）
        refreshing = true
        defer { refreshing = false }
        do {
            let result = try await familyService.feedList(limit: 100)
            let merged = FeedMerge.home(items: result.items, pendingSosIds: result.pendingSos)
            feed = HomeFeedMerge(items: merged.items, pendingSosIds: merged.pendingSosIds,
                                 serverTime: result.serverTime)
            loadFailed = false
            hasLoaded = true
        } catch is CancellationError {
            return   // 同 refresh：取消不算失败（审查 M-1）
        } catch let error as URLError where error.code == .cancelled {
            return   // 同 refresh：URLSession 取消不计失败
        } catch {
            loadFailed = true
            hasLoaded = true   // 同 refresh：失败也是结论，不再停在加载占位
        }
    }

    /// 今日动态条目时间（TimeText.feedTime）
    public func timeText(_ item: FeedItem, now: Millis) -> String {
        TimeText.feedTime(item.updatedAt, now: now)
    }
}
