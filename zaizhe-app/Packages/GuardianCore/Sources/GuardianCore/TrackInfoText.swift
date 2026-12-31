import Foundation

// MARK: - 位置与今日轨迹页文案（Task 38；原型 child.html `track` 入口逐字；
// V4.12.3 今日轨迹专项：底部列表改为「今日行程」，口径见 TR07；
// V4.12.5 T 组：取消点详情 / 坐标 / 计数 / 右箭头，行改两列）

/// 轨迹页的标题、说明条与行程行文案（V4.12.5 T 组：两列行，无记录点 / 坐标 / 计数）。
public enum TrackInfoText {

    /// 页面标题（原型 `people[journalPerson].name+'的位置与今日轨迹'`，child.html:1654）
    public static func navTitle(memberName: String) -> String {
        "\(memberName)的位置与今日轨迹"
    }

    /// 「今日行程」标题（V4.12.3 TR07：底部列表名）
    public static let itineraryTitle = "今日行程"

    /// V4.12.5 T 组：点详情弹层 / 记录点列表已取消（T17「无坐标弹窗」），不再有 sheet 标题

    /// 地图下说明条（原型 `$('#ranges')`：有轨迹「仅保留当天轨迹，每天 0 点清空」；无轨迹加「今日暂无轨迹」前缀）
    public static func rangeBar(pointCount: Int) -> String {
        pointCount > 0 ? "仅保留当天轨迹，每天 0 点清空" : "今日暂无轨迹 · 每天 0 点清空"
    }

    // MARK: 今日行程（V4.12.3 TR07）

    /// 行程行时间（两列布局左列第二行；原型 02「09:12–09:41」）
    public static func sectionTime(start: Millis, end: Millis) -> String {
        "\(TimeText.clock(start))–\(TimeText.clock(end))"
    }

    /// 行程行标题（两列布局左列第一行）：
    /// - stay：地点名（placeName 为空 → 「地点待确认」，不默认写「家」，T16）
    /// - move：「家 → 清溪公园」（起终地名都有时；本版服务端只给停留地名，缺任一 → 「移动」）
    /// - observation：有地名用地名（T04「仅显示地点和时间」），否则「位置记录」
    public static func sectionTitle(kind: TrackSectionKind, placeName: String?,
                                    fromPlaceName: String? = nil, toPlaceName: String? = nil) -> String {
        let named = placeName.flatMap { $0.isEmpty ? nil : $0 }
        switch kind {
        case .stay:
            return named ?? "地点待确认"
        case .move:
            if let from = fromPlaceName, !from.isEmpty, let to = toPlaceName, !to.isEmpty {
                return "\(from) → \(to)"
            }
            return "移动"
        case .observation:
            return named ?? "位置记录"
        }
    }

    /// 行程行右列（「停留 1 小时 25 分钟」/「移动 15 分钟」/「位置记录」→ 空串不显示时长，T04）
    public static func sectionTrailing(kind: TrackSectionKind, durationMs: Millis?) -> String {
        switch kind {
        case .stay: return "停留 \(durationText(durationMs))"
        case .move: return "移动 \(durationText(durationMs))"
        case .observation: return ""   // 未满 10 分钟不四舍五入成停留
        }
    }

    /// 整行文案（无障碍 label / 单行测试用）：`HH:mm–HH:mm · {标题} · {右列}`
    public static func sectionRow(kind: TrackSectionKind, start: Millis, end: Millis,
                                  durationMs: Millis?, placeName: String?,
                                  fromPlaceName: String? = nil, toPlaceName: String? = nil) -> String {
        let trailing = sectionTrailing(kind: kind, durationMs: durationMs)
        return "\(sectionTime(start: start, end: end)) · \(sectionTitle(kind: kind, placeName: placeName, fromPlaceName: fromPlaceName, toPlaceName: toPlaceName))"
            + (trailing.isEmpty ? "" : " · \(trailing)")
    }

    /// 时长文案：分钟向下取整；正时长不足一分钟 → 「不足 1 分钟」；nil → 空串
    public static func durationText(_ ms: Millis?) -> String {
        guard let ms, ms > 0 else { return "" }
        let minutes = Int(ms / 60_000)
        if minutes >= 60 {
            let h = minutes / 60
            let m = minutes % 60
            return m == 0 ? "\(h) 小时" : "\(h) 小时 \(m) 分钟"
        }
        return minutes == 0 ? "不足 1 分钟" : "\(minutes) 分钟"
    }

    // MARK: V4.12.6 今日行程 · 地点汇总（visits）

    /// 行程行标题 = 服务端地点名（家 / 文欣路附近 / 地点待确认 / 散步），V4.12.6 无名停留
    /// 可由高德补名覆盖（清溪公园）。名字由服务端按可信场所 + 道路/区域降级产出，
    /// 客户端不再自己拿围栏名冒充。
    public static func visitTitle(_ name: String) -> String {
        name.isEmpty ? "地点待确认" : name
    }

    public static func visitTitle(_ visit: TrackVisit) -> String {
        visitTitle(visit.name)
    }

    /// 行程行右列：stay「停留 X」/ activity「活动 X」（时长按完整分钟向下取整）
    public static func visitTrailing(kind: TrackVisitKind, durationMs: Millis) -> String {
        let verb = kind == .activity ? "活动" : "停留"
        return "\(verb) \(durationText(durationMs))"
    }

    /// 整行文案（无障碍 label）：`HH:mm–HH:mm · {地名} · 停留 X`
    public static func visitRow(_ visit: TrackVisit, displayName: String? = nil) -> String {
        "\(sectionTime(start: visit.start, end: visit.end)) · \(displayName.map(visitTitle) ?? visitTitle(visit))"
            + " · \(visitTrailing(kind: visit.kind, durationMs: visit.durationMs))"
    }
}
