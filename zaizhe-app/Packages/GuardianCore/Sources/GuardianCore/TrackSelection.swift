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
}
