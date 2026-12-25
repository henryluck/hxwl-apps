import Foundation

// MARK: - 北京时间展示纯函数

/// 北京时间（UTC+8，与服务端 timeutil.py、原型 child.html 的 `t+8*hour` 口径一致）展示纯函数。
/// 「当前时间」一律由调用方注入 `now` 毫秒时间戳，便于跨日边界单测。
public enum TimeText {

    private static let beijingTimeZone = TimeZone(secondsFromGMT: 8 * 3600)!

    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = beijingTimeZone
        return c
    }

    private static func date(_ ts: Millis) -> Date {
        Date(timeIntervalSince1970: Double(ts) / 1000)
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = beijingTimeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f
    }

    // MARK: 基础口径（对应原型 dayKey / clockText）

    /// 北京时间日期键，"YYYY-MM-DD"（原型 dayKey；服务端 bjt_day_key 同口径）
    public static func dayKey(_ ts: Millis) -> String {
        formatter("yyyy-MM-dd").string(from: date(ts))
    }

    /// 北京时间 "HH:mm"（原型 clockText）
    public static func clock(_ ts: Millis) -> String {
        formatter("HH:mm").string(from: date(ts))
    }

    /// 北京时间 "HH:mm:ss"（V4.12.3 TR07：行程明细同一分钟有多次定位时显示秒）
    public static func clockWithSeconds(_ ts: Millis) -> String {
        formatter("HH:mm:ss").string(from: date(ts))
    }

    /// 北京时间当天 0 点的毫秒时间戳（服务端 bjt_day_start_ms 同口径）
    public static func dayStartMillis(_ ts: Millis) -> Millis {
        Int64(calendar.startOfDay(for: date(ts)).timeIntervalSince1970 * 1000)
    }

    // MARK: 日期标签（原型历史分组标题 / feed.py::_day_label 同口径）

    /// 「今天」/「昨天」/「M月d日」（月/日去前导零，与原型 `Number(date.slice(5,7))+'月'` 一致）
    public static func dayLabel(_ ts: Millis, now: Millis) -> String {
        dayLabel(dayKey: dayKey(ts), now: now)
    }

    /// 校验并解析 "YYYY-MM-DD" 形状的日期键（长度 ≥ 10、第 5/8 位是 `-`、年月日均为 ASCII 数字）。
    /// 服务端 `HistoryGroup.date` / `StatsDay.date` 属外部输入，不合形状返回 nil（调用方降级，不得切片崩溃）。
    private static func parseDayKey(_ key: String) -> (y: Int, m: Int, d: Int)? {
        let chars = Array(key)
        let isDigit: (Character) -> Bool = { ("0"..."9").contains($0) }
        guard chars.count >= 10,
              chars[4] == "-", chars[7] == "-",
              (0..<4).allSatisfy({ isDigit(chars[$0]) }),
              (5..<7).allSatisfy({ isDigit(chars[$0]) }),
              (8..<10).allSatisfy({ isDigit(chars[$0]) })
        else { return nil }
        return (y: Int(String(chars[0...3])) ?? 0,
                m: Int(String(chars[5...6])) ?? 0,
                d: Int(String(chars[8...9])) ?? 0)
    }

    /// 同上，输入日期键（服务端 HistoryGroup.date / StatsDay.date 直接可用；
    /// 键畸形（空串/过短/缺分隔符/非数字）时原样返回键本身，不崩溃）
    public static func dayLabel(dayKey key: String, now: Millis) -> String {
        let today = dayKey(now)
        if key == today { return "今天" }
        let yesterday = dayKey(dayStartMillis(now) - 1)
        if key == yesterday { return "昨天" }
        guard let d = parseDayKey(key) else { return key }
        return "\(d.m)月\(d.d)日"
    }

    /// 近 7 天概况「每日报平安记录」条带的短标签：「今天」/「d日」（原型 `i===6?'今天':Number(days[i].slice(-2))+'日'`）；
    /// 键畸形时原样返回键本身。
    public static func stripDayLabel(dateKey key: String, now: Millis) -> String {
        if key == dayKey(now) { return "今天" }
        guard let d = parseDayKey(key) else { return key }
        return "\(d.d)日"
    }

    /// 近 7 天概况的日期区间："12.03 – 12.09"（原型 `days[0].slice(5).replace('-','.')+' – '+days[6].slice(5)...`）；
    /// 某一侧键畸形时该侧退回完整键原文（如 "20261219 – 12.09"）。
    public static func weekRangeLabel(startKey: String, endKey: String) -> String {
        func short(_ key: String) -> String {
            guard parseDayKey(key) != nil else { return key }
            return String(key[key.index(key.startIndex, offsetBy: 5)...]).replacingOccurrences(of: "-", with: ".")
        }
        return "\(short(startKey)) – \(short(endKey))"
    }

    // MARK: 组合文案

    /// 首页/动态条目的时间：今天 →「HH:mm」（原型 clockText）；昨天 →「昨天 HH:mm」；更早 →「M月d日 HH:mm」。
    public static func feedTime(_ ts: Millis, now: Millis) -> String {
        let key = dayKey(ts)
        if key == dayKey(now) { return clock(ts) }
        if key == dayKey(dayStartMillis(now) - 1) { return "昨天 \(clock(ts))" }
        return "\(dayLabel(dayKey: key, now: now)) \(clock(ts))"
    }

    /// 成员位置鲜度（原型状态胶囊「在家 · 」后半段）：
    /// 5 分钟内 →「刚刚更新」；60 分钟内 →「N 分钟前更新」；今天 →「今天 HH:mm」；
    /// 昨天 →「昨天 HH:mm」；更早 →「M月d日」。阈值口径：spec §5.6「静止时每 5 分钟上报一次心跳点，
    /// 保证『刚刚更新』的鲜度」。
    public static func locationFreshness(_ ts: Millis, now: Millis) -> String {
        let elapsed = max(0, now - ts)
        if elapsed < 5 * 60_000 { return "刚刚更新" }
        if elapsed < 60 * 60_000 { return "\(Int(elapsed / 60_000)) 分钟前更新" }
        let key = dayKey(ts)
        if key == dayKey(now) { return "今天 \(clock(ts))" }
        if key == dayKey(dayStartMillis(now) - 1) { return "昨天 \(clock(ts))" }
        return dayLabel(dayKey: key, now: now)
    }
}
