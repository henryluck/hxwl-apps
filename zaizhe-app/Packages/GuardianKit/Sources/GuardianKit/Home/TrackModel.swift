import Capabilities
import GuardianCore
import Foundation

/// 轨迹页模型（Task 38 → V4.12.3 今日轨迹专项）：20 秒轮询 + 下拉刷新 + 回前台刷新 +
/// 北京时间跨日清空 + 行程分段 / 选点。
///
/// 数据 = location/track（服务端只返回北京时间当天的点；latest 来自 member_location 不受跨日影响）。
/// 地图与「今日行程」共用服务端同一份 sections / strokes（TR01：同一份计算结果）。
@MainActor
public final class TrackModel: ObservableObject {
    @Published public private(set) var result: TrackResult?
    @Published public private(set) var loadFailed = false
    @Published public private(set) var loading = false
    /// 当前选中的有效点（行程明细里按时间选点；nil = 未选中）
    @Published public var selectedPointId: Millis?
    /// 当前展开明细的行程段（nil = 列表态）
    @Published public var expandedSection: TrackSection?

    public let userId: Int
    private let familyService: FamilyService
    private var pollTask: Task<Void, Never>?

    public init(familyService: FamilyService, userId: Int) {
        self.familyService = familyService
        self.userId = userId
    }

    deinit { pollTask?.cancel() }

    /// 单次刷新（下拉/回前台/轮询共用）。
    public func refresh() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let fresh = try await familyService.locationTrack(userId: userId)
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

    /// 应用新结果（TR08/TR09）：跨日先清空；刷新时选点仍有效就保持焦点，失效则取消选态。
    private func apply(_ fresh: TrackResult) {
        if let old = result, TimeText.dayKey(old.serverTime) != TimeText.dayKey(fresh.serverTime) {
            clearForNewDay()   // 跨日：昨日轨迹、明细、选态一并清掉（TR09）
        }
        result = fresh
        if let id = selectedPointId, !fresh.points.contains(where: { $0.ts == id }) {
            selectedPointId = nil   // 选中的点已不在今日有效集（重算/撤权/跨日）→ 取消选态
            expandedSection = nil
        }
        if let sec = expandedSection, !fresh.sections.contains(sec) {
            // 重算后按选中点找回所属行；找不到就回列表态（TR07）
            if let id = selectedPointId,
               let again = fresh.sections.first(where: { $0.start <= id && id <= $0.end }) {
                expandedSection = again
            } else {
                expandedSection = nil
            }
        }
    }

    /// 跨日清空（TR09）：昨日点、行程、图层、选态全部清掉，不继承停留或路线颜色
    public func clearForNewDay() {
        result = nil
        selectedPointId = nil
        expandedSection = nil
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

    // MARK: 行程 / 选点（V4.12.3）

    /// 「今日行程」行（TR07：按本段结束时间倒序）
    public var itinerary: [TrackSection] {
        (result?.sections ?? []).sorted { $0.end > $1.end }
    }

    /// 选中点的坐标（地图聚焦用）
    public var selectedPoint: TrackPoint? {
        guard let id = selectedPointId else { return nil }
        return result?.points.first { $0.ts == id }
    }

    /// 行程段内的有效点（明细按时间正序）
    public func points(in section: TrackSection) -> [TrackPoint] {
        (result?.points ?? []).filter { $0.ts >= section.start && $0.ts <= section.end }
    }

    /// 行程段的地点名（停留：中心落在哪个围栏 → 该地名；否则 nil → 「未命名地点」）
    public func placeName(for section: TrackSection, homePlace: Place?) -> String? {
        guard section.kind == .stay, let lat = section.anchorLat, let lng = section.anchorLng else {
            return nil
        }
        if let home = homePlace, let hLat = home.lat, let hLng = home.lng,
           GeoMath.distanceMeters(aLat: lat, aLng: lng, bLat: hLat, bLng: hLng) <= Double(home.radius) {
            return home.name
        }
        return nil
    }

    /// 汇总行（今日 · N 个记录点；hasMultipleSegments / allSamePlace 形参保留，V4.12.3 不再出后缀）
    public func summary(now: Millis) -> String {
        let n = result?.points.count ?? 0
        return TrackInfoText.summary(pointCount: n, hasMultipleSegments: false,
                                     allSamePlace: true, now: now)
    }

    /// 旧记录点行（记录点弹层；倒序）
    public func pointRowLabels(now: Millis, homePlace: Place?) -> [String] {
        guard let result else { return [] }
        return result.points.reversed().map { point in
            let distance: Double?
            if let home = homePlace, let homeLat = home.lat, let homeLng = home.lng {
                distance = GeoMath.distanceMeters(aLat: point.lat, aLng: point.lng,
                                                  bLat: homeLat, bLng: homeLng)
            } else {
                distance = nil
            }
            return TrackInfoText.pointRowLabel(ts: point.ts, distanceToHomeMeters: distance,
                                               homeRadiusMeters: homePlace?.radius ?? 0,
                                               homeName: homePlace?.name, now: now)
        }
    }
}
