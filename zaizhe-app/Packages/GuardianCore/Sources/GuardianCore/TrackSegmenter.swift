import Foundation

// MARK: - 轨迹 30 分钟分段（与服务端 location.py::split_segments 同口径）

/// 把当天的轨迹点按「相邻点间隔超过 30 分钟」分成若干段。
///
/// 口径（服务端 `app/family/location.py`）：
/// - `SEGMENT_GAP_MS = 30 * 60_000`；
/// - `pt.ts - 前段最后一点.ts <= 30 分钟` 续段，**恰好 30 分钟续段**，超过才分段；
/// - 服务端查询按 `ts` 升序；本函数对乱序输入先按 `ts` 升序稳定排序再分段。
public enum TrackSegmenter {

    /// 相邻点分段阈值：30 分钟（毫秒）
    public static let segmentGapMillis: Int64 = 30 * 60_000

    /// 输入轨迹点（允许乱序）→ 分段结果（每段内点按 ts 升序，段与段按时间先后）
    public static func split(_ points: [TrackPoint]) -> [[TrackPoint]] {
        let sorted = points.enumerated().sorted { lhs, rhs in
            if lhs.element.ts != rhs.element.ts { return lhs.element.ts < rhs.element.ts }
            return lhs.offset < rhs.offset   // 同毫秒点保持输入顺序（稳定排序）
        }.map(\.element)
        var segments: [[TrackPoint]] = []
        for point in sorted {
            if let last = segments.last?.last,
               point.ts - last.ts <= segmentGapMillis {
                segments[segments.count - 1].append(point)
            } else {
                segments.append([point])
            }
        }
        return segments
    }
}
