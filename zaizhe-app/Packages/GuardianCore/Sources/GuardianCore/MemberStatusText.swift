import Foundation

// MARK: - 成员位置状态文案（Task 34；spec §5.6 状态文案规则）

/// 成员状态胶囊与位置词（spec §5.6：「5 分钟内有上报 →『在家 · 刚刚更新』或『在{地点} · N 分钟前更新』；
/// 超过 5 分钟 →『{地点或在外} · N 分钟前更新 · 最后已知位置』」；鲜度分档复用 TimeText.locationFreshness）。
public enum MemberStatusText {

    /// 位置词：在「家」围栏内 →「在家」；在其他地点内 →「在{地点名}」；都不在 →「在外」。
    /// `insidePlaceIds` 与 `places` 均来自服务端快照（`Member.latest.insidePlaceIds` / `snapshot.places`）。
    public static func locationWord(insidePlaceIds: [Int], places: [Place]) -> String {
        guard !insidePlaceIds.isEmpty else { return "在外" }
        let idSet = Set(insidePlaceIds)
        if let home = places.first(where: { $0.isHome }), idSet.contains(home.id) {
            return "在家"
        }
        if let inside = places.first(where: { !insidePlaceIds.isEmpty && idSet.contains($0.id) }) {
            return "在\(inside.name)"
        }
        return "在外"
    }

    /// 状态胶囊整行。
    /// - 5 分钟内（freshness == 刚刚更新）→「{位置词} · 刚刚更新」
    /// - 5–60 分钟 →「{位置词} · N 分钟前更新」
    /// - ≥60 分钟 →「{位置词} · {今天 HH:mm|昨天 HH:mm|M月d日} · 最后已知位置」
    public static func pill(insidePlaceIds: [Int], places: [Place], ts: Millis, now: Millis) -> String {
        let whereWord = locationWord(insidePlaceIds: insidePlaceIds, places: places)
        let fresh = TimeText.locationFreshness(ts, now: now)
        if fresh == "刚刚更新" || fresh.hasSuffix("分钟前更新") {
            return "\(whereWord) · \(fresh)"
        }
        return "\(whereWord) · \(fresh) · 最后已知位置"
    }

    /// 无任何位置上报时的兜底行（`Member.latest == nil`）。
    public static let noReport = "暂无位置记录"

    /// 守护页地图卡地址行（测试反馈 12.28 表 row=57）：显示**所选成员当前所在地点**的地址——
    /// 在某围栏内 → 该围栏地址；在所有围栏之外 → nil（调用方按最新坐标逆地理，查不到再兜底）。
    /// 此前在外时无脑回落「家」地址，父母在徐州、家在西安，卡片却写西安地址，自相矛盾。
    public static func insideAddress(insidePlaceIds: [Int], places: [Place]) -> String? {
        guard !insidePlaceIds.isEmpty else { return nil }
        let idSet = Set(insidePlaceIds)
        guard let inside = places.first(where: { idSet.contains($0.id) }) else { return nil }
        if !inside.address.isEmpty { return inside.address }
        if !inside.name.isEmpty { return inside.name }
        return nil
    }

    /// 围栏外且逆地理也拿不到地址时的兜底（不借家名，与 `TrackView.placeLine`「在外」口径一致）。
    public static let outsideFallbackAddress = "在外 · 暂无详细地址"
}
