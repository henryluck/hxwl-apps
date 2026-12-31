import Foundation

// MARK: - 今日行程 ↔ 地图联动（V4.12.5 T 组 T17：点停留聚焦单点、点移动高亮路段并包络起终；
// 再点一次取消；回中回最新位置。按段标识（start/end）匹配而非列表下标——T 组「不能用列表下标作为持久 ID」）

public enum TrackSelection {

    /// 行程段的稳定标识（start+end+kind；服务端重算后同一时段仍可匹配）
    public static func key(_ section: TrackSection) -> String {
        "\(section.kind.rawValue)|\(section.start)|\(section.end)"
    }

    /// 选中段在 sections 里的当前实例（重算 / 轮询后按标识找回；找不到 → nil = 取消选中）
    public static func resolve(key: String?, in sections: [TrackSection]) -> TrackSection? {
        guard let key else { return nil }
        return sections.first { self.key($0) == key }
    }

    /// 选中移动段时需要高亮的 strokes 下标：边的两端时间都落在该段 [start, end] 内。
    /// 停留 / observation 不高亮（停留聚焦单点，无路段可选）。
    public static func highlightedStrokeIndexes(for section: TrackSection?,
                                                strokes: [TrackStroke]) -> Set<Int> {
        guard let section, section.kind == .move else { return [] }
        var out: Set<Int> = []
        for (i, stroke) in strokes.enumerated() {
            if stroke.from >= section.start, stroke.to <= section.end {
                out.insert(i)
            }
        }
        return out
    }

    /// 停留聚焦点（anchor；无 anchor → 段内首个点 → nil）
    public static func focusPoint(for section: TrackSection, points: [TrackPoint]) -> TrackPoint? {
        if let lat = section.anchorLat, let lng = section.anchorLng, let ts = section.anchorTs {
            // 复用 TrackPoint 结构承载坐标（字段齐全，避免再造类型）
            if let p = points.first(where: { $0.ts == ts }) { return p }
            return TrackPoint(ts: ts, lat: lat, lng: lng, acc: 0)
        }
        return points.first { $0.ts >= section.start && $0.ts <= section.end }
    }

    /// 移动段包络用的点（段内全部有效点；不足 2 个仍返回，交给相机层退化为聚焦）
    public static func fitPoints(for section: TrackSection, points: [TrackPoint]) -> [TrackPoint] {
        points.filter { $0.ts >= section.start && $0.ts <= section.end }
    }

    // MARK: V4.12.6 今日行程 · 地点汇总（visits / itineraryEdges）

    /// 行程行标识（服务端 id = kind/首点 ID，已含家庭/成员/日期作用域；轮询重算后同一行不变）
    public static func key(_ visit: TrackVisit) -> String {
        visit.id
    }

    /// 选中行在 visits 里的当前实例（重算后按 id 找回；找不到 → nil = 取消选中）
    public static func resolve(visitKey: String?, in visits: [TrackVisit]) -> TrackVisit? {
        guard let visitKey else { return nil }
        return visits.first { $0.id == visitKey }
    }

    /// 选中活动行时需高亮的 edges 下标：边两端时间都落在该活动 [start, end] 内。
    /// 停留不高亮（聚焦代表点）。
    public static func highlightedEdgeIndexes(for visit: TrackVisit?, edges: [TrackItineraryEdge]) -> Set<Int> {
        guard let visit, visit.kind == .activity else { return [] }
        var out: Set<Int> = []
        for (i, e) in edges.enumerated() {
            if e.fromTs >= visit.start, e.toTs <= visit.end {
                out.insert(i)
            }
        }
        return out
    }

    /// 活动行包络用的点（该时段内所有边的端点）
    public static func fitPoints(for visit: TrackVisit, edges: [TrackItineraryEdge]) -> [TrackCameraPoint] {
        guard visit.kind == .activity else { return [] }
        var out: [TrackCameraPoint] = []
        for e in edges where e.fromTs >= visit.start && e.toTs <= visit.end {
            out.append(TrackCameraPoint(lat: e.fromLat, lng: e.fromLng))
            out.append(TrackCameraPoint(lat: e.toLat, lng: e.toLng))
        }
        return out
    }
}
