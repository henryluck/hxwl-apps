import Foundation

// MARK: - 位置与今日轨迹页文案（Task 38；原型 child.html `track` 入口逐字）

/// 轨迹页的标题、说明条、记录点汇总与记录点行文案（拼接逻辑复刻原型 drawTrack/ranges）。
public enum TrackInfoText {

    /// 页面标题（原型 `people[journalPerson].name+'的位置与今日轨迹'`，child.html:1654）
    public static func navTitle(memberName: String) -> String {
        "\(memberName)的位置与今日轨迹"
    }

    /// 记录点弹层标题（原型 `caption+'的记录点'`，caption 固定「今日」）
    public static let recordsSheetTitle = "今日的记录点"

    /// 停留记录行（测试反馈 12.22 row=25：出围栏后停留 ≥10 分钟合并为一条）
    /// `HH:mm–HH:mm · 停留 N 分钟`
    public static func stopRowLabel(arriveAt: Millis, leaveAt: Millis) -> String {
        let minutes = max(1, Int((leaveAt - arriveAt) / 60_000))
        return "\(TimeText.clock(arriveAt))–\(TimeText.clock(leaveAt)) · 停留 \(minutes) 分钟"
    }

    /// 地图下说明条（原型 `$('#ranges')`：有轨迹「仅保留当天轨迹，每天 0 点清空」；无轨迹加「今日暂无轨迹」前缀）
    public static func rangeBar(pointCount: Int) -> String {
        pointCount > 0 ? "仅保留当天轨迹，每天 0 点清空" : "今日暂无轨迹 · 每天 0 点清空"
    }

    /// 记录点汇总行（原型 keyline：`'今日 · N 个记录点'` + 后缀——
    /// 0 点「 · 暂无轨迹」；1 点「 · 仅有一个位置点」；多段且有位移「 · 分段显示」；
    /// 全部同位「 · 记录位于同一地点」；移动但单段无后缀）。
    /// `allSamePlace` = 所有记录点同位（原型 movement 反相）。
    /// （`now` 形参保留：接口签名按前序计划冻结、时钟由调用方注入；当前拼接未消费——审查 M-4）
    public static func summary(pointCount: Int, hasMultipleSegments: Bool,
                               allSamePlace: Bool, now: Millis) -> String {
        var line = "今日 · \(pointCount) 个记录点"
        if pointCount == 0 {
            line += " · 暂无轨迹"
        } else if pointCount == 1 {
            line += " · 仅有一个位置点"
        } else if !allSamePlace, hasMultipleSegments {
            line += " · 分段显示"
        } else if allSamePlace {
            line += " · 记录位于同一地点"
        }
        return line
    }

    /// 记录点行（原型 label：`MM-DD HH:mm` +（距「家」中心 ≤ 半径 → ` · {homeName}`，否则 ` · 位置记录`）；
    /// 「家」无坐标（distanceToHomeMeters = nil）→ 一律「位置记录」）。
    /// （`now` 形参保留：接口签名按前序计划冻结、时钟由调用方注入；当前拼接未消费——审查 M-4）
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
