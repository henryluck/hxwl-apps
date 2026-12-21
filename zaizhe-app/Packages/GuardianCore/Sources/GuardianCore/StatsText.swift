import Foundation

// MARK: - 近 7 天概况文案（原型 child.html 动态页 weekData）

/// 单行指标的展示结构（label + 数值 + 单位）。
public struct StatsMetricRow: Equatable {
    public let label: String
    public let value: String
    public let unit: String

    public init(label: String, value: String, unit: String) {
        self.label = label
        self.value = value
        self.unit = unit
    }
}

/// 近 7 天守护概况的三行指标文案，逐字取自原型 child.html 动态页 `weekData()`：
/// - 「主动报平安」`peaceDays` 天；
/// - 「有外出记录」`outingDays` 天；
/// - 「问候已回复」`greetReplied`/`greetSent` 条；从未收到问候（greetSent == 0，服务端
///   此时 `greetReplied` 为 null）时数值显示「—」且无单位。
public enum StatsText {

    /// 三行指标（顺序与原型一致：主动报平安 → 有外出记录 → 问候已回复）
    public static func metricRows(_ metrics: StatsMetrics) -> [StatsMetricRow] {
        [
            StatsMetricRow(label: "主动报平安", value: "\(metrics.peaceDays)", unit: "天"),
            StatsMetricRow(label: "有外出记录", value: "\(metrics.outingDays)", unit: "天"),
            greetRow(metrics),
        ]
    }

    /// 「问候已回复 x/y」；无问候时「—」（原型 `greets.length ? replied+'/'+greets : '—'`）
    public static func greetReplyText(_ metrics: StatsMetrics) -> String {
        guard metrics.greetSent > 0 else { return "—" }
        let replied = metrics.greetReplied ?? 0
        return "\(replied)/\(metrics.greetSent)"
    }

    private static func greetRow(_ metrics: StatsMetrics) -> StatsMetricRow {
        guard metrics.greetSent > 0 else {
            return StatsMetricRow(label: "问候已回复", value: "—", unit: "")
        }
        return StatsMetricRow(label: "问候已回复", value: greetReplyText(metrics), unit: "条")
    }
}
