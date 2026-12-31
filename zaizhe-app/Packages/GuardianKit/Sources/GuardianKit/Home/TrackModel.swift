import Capabilities
import GuardianCore
import Foundation

/// 轨迹页模型（Task 38 → V4.12.3 今日轨迹专项 → V4.12.5 T 组 → V4.12.6 地点汇总）：
/// 20 秒轮询 + 下拉刷新 + 回前台刷新 + 北京时间跨日清空 + 行程行选中。
///
/// 数据 = location/track（服务端只返回北京时间当天的点；latest 来自 member_location 不受跨日影响）。
/// V4.12.6：「今日行程」= 服务端 visits（stay / activity，≥ 10 分钟成行，倒序）；地图路线 =
/// itineraryEdges（带重复着色级别）。旧服务端无 visits 时退回 V4.12.5 的 sections / strokes。
/// 选中态按行 id（服务端 kind/首点）保持，轮询重算后仍能找回。
///
/// V4.12.6 场所补名：服务端只能用家庭已保存地点命名停留；去公园但没保存 → 「地点待确认 /
/// xx附近」。客户端拿高德 iOS SDK 周边检索（mapService.venueCandidates）对无名停留的代表点
/// 查一次，经 TrackVenueResolver 复核后把名字补进 `venueNames`（按 visit id 键）。
/// 轮询每 20 秒重算 visits，但坐标级缓存 + 只查无名行，实际出网极少；补名结果按请求序号校验，
/// 跨日 / 换家庭 / 撤权后迟到回包不落地。
@MainActor
public final class TrackModel: ObservableObject {
    @Published public private(set) var result: TrackResult?
    @Published public private(set) var loadFailed = false
    @Published public private(set) var loading = false
    /// 当前选中的行程行标识（nil = 未选中；见 TrackSelection.key(_ visit:)）
    @Published public private(set) var selectedKey: String?
    /// V4.12.6 高德补名结果（visit id → 场所名）；只对服务端无名停留生效
    @Published public private(set) var venueNames: [String: String] = [:]

    public let userId: Int
    /// 本页所属家庭（L07 跨家庭乱序：家庭变化后迟到的原家庭响应不得写入新家庭缓存）
    public let familyId: Int
    private let familyService: FamilyService
    private var pollTask: Task<Void, Never>?
    /// 请求序号（L04 / L06「同一轮只发一次」+ 迟到响应不得覆盖新状态）：每次 refresh 自增，
    /// 回包时序号不等于当前值 → 丢弃
    private var requestSeq = 0

    private let mapService: any MapService
    /// 坐标级补名缓存（lat/lng 4 位小数 → 场所名；nil = 已查过无可信场所）。停留锚点在轮询间稳定
    private var venueCache: [String: String?] = [:]
    private var venueTask: Task<Void, Never>?
    /// 补名请求序号：跨日 / 失效后迟到的补名回包不落地
    private var venueSeq = 0

    public init(familyService: FamilyService, userId: Int, familyId: Int,
                mapService: (any MapService)? = nil) {
        self.familyService = familyService
        self.userId = userId
        self.familyId = familyId
        // 默认 Null：无地图服务时不补名，行程名保持服务端口径
        self.mapService = mapService ?? NullMapService()
    }

    deinit {
        pollTask?.cancel()
        venueTask?.cancel()
    }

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

    /// 应用新结果（TR08/TR09）：跨日先清空；选中行重算后按 id 找回，找不到则取消选中。
    private func apply(_ fresh: TrackResult) {
        if let old = result, TimeText.dayKey(old.serverTime) != TimeText.dayKey(fresh.serverTime) {
            clearForNewDay()   // 跨日：昨日轨迹、选中态一并清掉（TR09 / T14）
        }
        result = fresh
        if selectedKey != nil, TrackSelection.resolve(visitKey: selectedKey, in: fresh.visits) == nil,
           TrackSelection.resolve(key: selectedKey, in: fresh.sections) == nil {
            selectedKey = nil
        }
        // 补名结果只保留仍存在的行（服务端重算后行可能消失 / 已自带头名）
        let ids = Set(fresh.visits.map(\.id))
        venueNames = venueNames.filter { ids.contains($0.key) }
        Task { await resolveVenues(for: fresh.visits) }
    }

    /// 行的展示名：高德补名 > 服务端名
    public func displayName(for visit: TrackVisit) -> String {
        venueNames[visit.id] ?? visit.name
    }

    /// 跨日清空（TR09）：昨日点、行程、图层、选态全部清掉，不继承停留或路线颜色
    public func clearForNewDay() {
        result = nil
        selectedKey = nil
        venueNames = [:]
        venueCache = [:]
        venueSeq += 1
        venueTask?.cancel()
        venueTask = nil
    }

    // MARK: V4.12.6 高德场所补名

    /// 对服务端无名停留按代表点查高德周边检索（只查未缓存坐标；并发只保留最新一轮）。
    /// 公开给宿主测试直接驱动（不经网络）；apply() 在每次结果落地后自动调用。
    public func resolveVenues(for visits: [TrackVisit]) async {
        guard mapService.isAvailable, !visits.isEmpty else { return }
        var pending: [(id: String, lat: Double, lng: Double)] = []
        for v in visits where TrackVenueResolver.needsResolve(name: v.name, kind: v.kind) {
            let key = Self.cacheKey(lat: v.lat, lng: v.lng)
            if let cached = venueCache[key] {
                if let name = cached { venueNames[v.id] = name }
                continue
            }
            pending.append((v.id, v.lat, v.lng))
        }
        guard !pending.isEmpty else { return }
        venueSeq += 1
        let seq = venueSeq
        venueTask?.cancel()
        let service = mapService
        let task = Task { [weak self] in
            for item in pending {
                if Task.isCancelled { return }
                let candidates: [TrackVenueCandidate]
                do {
                    candidates = try await service.venueCandidates(near: item.lat, longitude: item.lng)
                } catch is CancellationError {
                    return
                } catch {
                    // 高德失败 / 未就绪：保持服务端道路级名，不缓存（下轮轮询会再试）
                    continue
                }
                let picked = TrackVenueResolver.pick(candidates)
                guard let self else { return }
                // 迟到回包不落地（含缓存）：跨日 / 失效已递增序号；明确知道家庭已变才丢弃（snapshot 未就绪不拦）
                guard seq == self.venueSeq else { return }
                if let snap = self.familyService.snapshot, snap.family.id != self.familyId { return }
                self.venueCache[Self.cacheKey(lat: item.lat, lng: item.lng)] = picked
                // 服务端若已自带头名（如轮询期间 places 变化）→ 不覆盖
                if let current = self.result?.visits.first(where: { $0.id == item.id }),
                   !TrackVenueResolver.needsResolve(name: current.name, kind: current.kind) {
                    continue
                }
                if let picked {
                    self.venueNames[item.id] = picked
                }
            }
        }
        venueTask = task
        await task.value
    }

    private static func cacheKey(lat: Double, lng: Double) -> String {
        String(format: "%.4f,%.4f", lat, lng)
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

    // MARK: 行程 / 选中（V4.12.6 visits；旧服务端退回 V4.12.5 sections）

    /// 服务端是否已带 V4.12.6 行程投影（旧服务端 → false，页面按 sections 渲染）
    public var hasItinerary: Bool {
        result?.itineraryStatus != nil
    }

    /// 「今日行程」行（服务端已倒序：开始时间新 → 旧）
    public var itinerary: [TrackVisit] {
        result?.visits ?? []
    }

    /// 旧服务端兼容：V4.12.5 行程段（按 end 倒序）
    public var legacySections: [TrackSection] {
        (result?.sections ?? []).sorted { $0.end > $1.end }
    }

    /// 当前选中的行（V4.12.6）
    public var selectedVisit: TrackVisit? {
        TrackSelection.resolve(visitKey: selectedKey, in: result?.visits ?? [])
    }

    /// 当前选中的段（旧服务端兼容）
    public var selectedSection: TrackSection? {
        TrackSelection.resolve(key: selectedKey, in: result?.sections ?? [])
    }

    /// 选中 / 取消选中（同一行再点一次取消）
    public func toggle(_ visit: TrackVisit) {
        let key = TrackSelection.key(visit)
        selectedKey = (selectedKey == key) ? nil : key
    }

    public func toggle(_ section: TrackSection) {
        let key = TrackSelection.key(section)
        selectedKey = (selectedKey == key) ? nil : key
    }

    public func clearSelection() {
        selectedKey = nil
    }

    /// 选中活动行需高亮的 edges 下标（页面按 itineraryEdges 顺序传给地图）
    public var highlightedEdgeIndexes: Set<Int> {
        TrackSelection.highlightedEdgeIndexes(for: selectedVisit, edges: result?.itineraryEdges ?? [])
    }

    /// 选中移动段需高亮的 strokes 下标（旧服务端兼容）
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
