import Capabilities
import GuardianCore
import Foundation

/// 轨迹页模型（Task 38）：20 秒轮询 + 下拉刷新 + 回前台刷新（spec §5.7）。
/// 数据 = location/track（服务端只返回北京时间当天的点；latest 来自 member_location 不受跨日影响）。
@MainActor
public final class TrackModel: ObservableObject {
    @Published public private(set) var result: TrackResult?
    @Published public private(set) var loadFailed = false
    @Published public private(set) var loading = false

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
            result = try await familyService.locationTrack(userId: userId)
            loadFailed = false
        } catch is CancellationError {
            return   // 轮询被 stopPolling 取消 / 手势中断不算失败，保持旧数据与说明条（审查 M-1；HomeFeedModel 同口径）
        } catch let error as URLError where error.code == .cancelled {
            return   // URLSession 取消抛 URLError.cancelled（非 CancellationError），同口径不计失败
        } catch {
            loadFailed = true   // 静默：保持旧数据 + 说明条；9021/9020 由 FamilyService 统一处理
        }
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

    /// 汇总行（allSamePlace：全部点与第一个点等位——GeoMath 距离 ≤ 1 米视为同位）
    public func summary(now: Millis) -> String {
        guard let result, !result.points.isEmpty else {
            return TrackInfoText.summary(pointCount: 0, hasMultipleSegments: false,
                                         allSamePlace: true, now: now)
        }
        let points = result.points
        let first = points[0]
        let allSame = points.allSatisfy {
            GeoMath.distanceMeters(aLat: first.lat, aLng: first.lng, bLat: $0.lat, bLng: $0.lng) < 1
        }
        return TrackInfoText.summary(pointCount: points.count,
                                     hasMultipleSegments: result.segments.count > 1,
                                     allSamePlace: allSame, now: now)
    }

    /// 记录点行文案（全部点倒序——原型 `slice().reverse()`）。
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
