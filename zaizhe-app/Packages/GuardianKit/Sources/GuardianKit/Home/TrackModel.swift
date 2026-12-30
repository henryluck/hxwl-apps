import Capabilities
import GuardianCore
import Foundation

/// 轨迹页模型（Task 38 → V4.12.3 今日轨迹专项 → V4.12.5 T 组）：20 秒轮询 + 下拉刷新 +
/// 回前台刷新 + 北京时间跨日清空 + 行程分段选中。
///
/// 数据 = location/track（服务端只返回北京时间当天的点；latest 来自 member_location 不受跨日影响）。
/// 地图与「今日行程」共用服务端同一份 sections / strokes（TR01：同一份计算结果）。
/// V4.12.5：点详情 / 选点 / 坐标取消；选中改为「行程段」——停留聚焦单点、移动高亮路段，
/// 再点一次取消（T17）。选中态按段标识（start/end/kind）保持，轮询重算后仍能找回。
@MainActor
public final class TrackModel: ObservableObject {
    @Published public private(set) var result: TrackResult?
    @Published public private(set) var loadFailed = false
    @Published public private(set) var loading = false
    /// 当前选中的行程段标识（nil = 未选中；见 TrackSelection.key）
    @Published public private(set) var selectedKey: String?

    public let userId: Int
    /// 本页所属家庭（L07 跨家庭乱序：家庭变化后迟到的原家庭响应不得写入新家庭缓存）
    public let familyId: Int
    private let familyService: FamilyService
    private var pollTask: Task<Void, Never>?
    /// 请求序号（L04 / L06「同一轮只发一次」+ 迟到响应不得覆盖新状态）：每次 refresh 自增，
    /// 回包时序号不等于当前值 → 丢弃
    private var requestSeq = 0

    public init(familyService: FamilyService, userId: Int, familyId: Int) {
        self.familyService = familyService
        self.userId = userId
        self.familyId = familyId
    }

    deinit { pollTask?.cancel() }

    /// 单次刷新（下拉/回前台/轮询共用）。
    public func refresh() async {
        guard !loading else { return }
        guard familyService.snapshot?.family.id == familyId else {
            // L07：已不在本页所属家庭（被移出 / 删除 / 切换）→ 不再请求，旧数据立即不可读
            clearForNewDay()
            return
        }
        requestSeq += 1
        let seq = requestSeq
        loading = true
        defer { loading = false }
        do {
            let fresh = try await familyService.locationTrack(userId: userId)
            // 同一家庭 + 同一序号才落地：家庭已变 / 被更新一轮抢先 → 丢弃迟到回包
            guard seq == requestSeq, familyService.snapshot?.family.id == familyId else { return }
            loadFailed = false
            apply(fresh)
        } catch is CancellationError {
            return   // 轮询被 stopPolling 取消 / 手势中断不算失败，保持旧数据与说明条（审查 M-1；HomeFeedModel 同口径）
        } catch let error as URLError where error.code == .cancelled {
            return   // URLSession 取消抛 URLError.cancelled（非 CancellationError），同口径不计失败
        } catch {
            loadFailed = true   // 静默：保持旧数据 + 说明条；9021/9020 由 FamilyService 统一处理
        }
    }

    /// 应用新结果（TR08/TR09）：跨日先清空；选中段重算后按标识找回，找不到则取消选中。
    private func apply(_ fresh: TrackResult) {
        if let old = result, TimeText.dayKey(old.serverTime) != TimeText.dayKey(fresh.serverTime) {
            clearForNewDay()   // 跨日：昨日轨迹、选中态一并清掉（TR09 / T14）
        }
        result = fresh
        if selectedKey != nil, TrackSelection.resolve(key: selectedKey, in: fresh.sections) == nil {
            selectedKey = nil
        }
    }

    /// 跨日清空（TR09）：昨日点、行程、图层、选态全部清掉，不继承停留或路线颜色
    public func clearForNewDay() {
        result = nil
        selectedKey = nil
    }

    /// 家庭变化（被移出 / 家庭删除）→ 本页数据立即不可读（L03 / L06 / L07）
    public func invalidate() {
        requestSeq += 1   // 作废在途回包
        clearForNewDay()
    }

    /// 20 秒轮询（视图 onAppear 启动、onDisappear 停）。
    public func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: 20_000_000_000)   // spec §5.7：轨迹页每 20 秒
            }
        }
    }

    public func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    // MARK: 行程 / 选中（V4.12.3 TR07 → V4.12.5 T17）

    /// 「今日行程」行（TR07：按本段结束时间倒序）
    public var itinerary: [TrackSection] {
        (result?.sections ?? []).sorted { $0.end > $1.end }
    }

    /// 当前选中的段实例
    public var selectedSection: TrackSection? {
        TrackSelection.resolve(key: selectedKey, in: result?.sections ?? [])
    }

    /// 选中 / 取消选中（同一段再点一次取消）
    public func toggle(_ section: TrackSection) {
        let key = TrackSelection.key(section)
        selectedKey = (selectedKey == key) ? nil : key
    }

    public func clearSelection() {
        selectedKey = nil
    }

    /// 选中移动段需高亮的 strokes 下标（页面按 segments 顺序传给地图）
    public var highlightedStrokeIndexes: Set<Int> {
        TrackSelection.highlightedStrokeIndexes(for: selectedSection, strokes: result?.strokes ?? [])
    }

    /// 行程段的地点名（停留 / observation：中心落在哪个围栏 → 该地名；move 无中心 → nil）。
    /// 12.28 表 row 42「轨迹没有报出来在什么位置」：此前只比对「家」一个围栏，其余已保存
    /// 地点（公司、清溪公园等）一律「地点待确认」——改为对快照全部地点匹配（命中多个取最近）。
    public func placeName(for section: TrackSection, places: [Place]) -> String? {
        guard section.kind != .move, let lat = section.anchorLat, let lng = section.anchorLng else {
            return nil
        }
        var best: (name: String, distance: Double)?
        for place in places {
            guard let pLat = place.lat, let pLng = place.lng else { continue }
            let d = GeoMath.distanceMeters(aLat: lat, aLng: lng, bLat: pLat, bLng: pLng)
            guard d <= Double(place.radius) else { continue }
            if best == nil || d < best!.distance { best = (place.name, d) }
        }
        return best?.name
    }

    /// 移动行标题「起点 → 终点」：取该段前后相邻停留段的地名（都有才显示，否则「移动」）
    public func moveTitleContext(for section: TrackSection, places: [Place]) -> (from: String?, to: String?) {
        guard section.kind == .move else { return (nil, nil) }
        let sorted = result?.sections ?? []   // 服务端正序
        guard let idx = sorted.firstIndex(where: { $0.start == section.start && $0.end == section.end }) else {
            return (nil, nil)
        }
        let before = sorted[..<idx].last { $0.kind == .stay }
        let after = sorted[(idx + 1)...].first { $0.kind == .stay }
        return (before.flatMap { placeName(for: $0, places: places) },
                after.flatMap { placeName(for: $0, places: places) })
    }
}
