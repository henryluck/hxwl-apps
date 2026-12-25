import Foundation

// MARK: - 位置与今日轨迹页文案（Task 38；原型 child.html `track` 入口逐字；
// V4.12.3 今日轨迹专项：底部列表改为「今日行程」，口径见 TR07）

/// 轨迹页的标题、说明条、行程行与记录点行文案。
public enum TrackInfoText {

    /// 页面标题（原型 `people[journalPerson].name+'的位置与今日轨迹'`，child.html:1654）
    public static func navTitle(memberName: String) -> String {
        "\(memberName)的位置与今日轨迹"
    }

    /// 「今日行程」标题（V4.12.3 TR07：底部列表名）
    public static let itineraryTitle = "今日行程"

    /// 行程明细弹层标题
    public static let sectionSheetTitle = "行程明细"

    /// 记录点弹层标题（旧入口保留兼容；V4.12.3 起页面入口改为「今日行程」）
    public static let recordsSheetTitle = "今日的记录点"

    /// 地图下说明条（原型 `$('#ranges')`：有轨迹「仅保留当天轨迹，每天 0 点清空」；无轨迹加「今日暂无轨迹」前缀）
    public static func rangeBar(pointCount: Int) -> String {
        pointCount > 0 ? "仅保留当天轨迹，每天 0 点清空" : "今日暂无轨迹 · 每天 0 点清空"
    }

    /// 汇总行（今日 · N 个记录点；旧版后缀「分段显示 / 记录位于同一地点」已被行程列表取代，
    /// 只保留点数；`now` 形参按前序计划冻结保留）
    public static func summary(pointCount: Int, hasMultipleSegments: Bool,
                               allSamePlace: Bool, now: Millis) -> String {
        var line = "今日 · \(pointCount) 个记录点"
        if pointCount == 0 {
            line += " · 暂无轨迹"
        } else if pointCount == 1 {
            line += " · 仅有一个位置点"
        }
        return line
    }

    // MARK: 今日行程（V4.12.3 TR07）

    /// 行程行摘要：`HH:mm–HH:mm · {地点或移动} · {时长}`。
    /// - stay：地点名（placeName 为空 → 「未命名地点」，不默认写「家」）+ 停留时长
    /// - move：「移动」（有起终地名时「起点 → 终点」，本版服务端不提供地名，固定「移动」）+ 时长
    /// - observation：「位置记录」，不显示时长（TR07：未满 15 分钟不写成已停留）
    public static func sectionRow(kind: TrackSectionKind, start: Millis, end: Millis,
                                  durationMs: Millis?, placeName: String?) -> String {
        let range = "\(TimeText.clock(start))–\(TimeText.clock(end))"
        switch kind {
        case .stay:
            let name = (placeName?.isEmpty == false) ? placeName! : "未命名地点"
            return "\(range) · \(name) · 停留 \(durationText(durationMs))"
        case .move:
            return "\(range) · 移动 · \(durationText(durationMs))"
        case .observation:
            return "\(range) · 位置记录"
        }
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

    /// 行程明细里单个有效定位的时间（同一分钟有多次时显示秒；本版统一到秒以便区分）
    public static func pointTime(_ ts: Millis) -> String {
        TimeText.clockWithSeconds(ts)
    }

    /// 停留记录行（旧记录点弹层用；V4.12.3 口径：固定中心 30 m / ≥ 15 分钟）
    public static func stopRowLabel(arriveAt: Millis, leaveAt: Millis) -> String {
        "\(TimeText.clock(arriveAt))–\(TimeText.clock(leaveAt)) · 停留 \(durationText(leaveAt - arriveAt))"
    }

    /// 记录点行（旧口径：MM-dd HH:mm + 距「家」中心 ≤ 半径 → 家名，否则「位置记录」；
    /// 「家」无坐标 → 一律「位置记录」）
    public static func pointRowLabel(ts: Millis, distanceToHomeMeters: Double?,
                                     homeRadiusMeters: Int, homeName: String?,
                                     now: Millis) -> String {
        let day = TimeText.dayKey(ts)
        let tail = day.count >= 10 ? String(day.suffix(5)) : day   // "MM-dd"
        let stamp = "\(tail) \(TimeText.clock(ts))"
        if let distance = distanceToHomeMeters, let home = homeName,
           !home.isEmpty, distance <= Double(homeRadiusMeters) {
            return "\(stamp) · \(home)"
        }
        return "\(stamp) · 位置记录"
    }
}
