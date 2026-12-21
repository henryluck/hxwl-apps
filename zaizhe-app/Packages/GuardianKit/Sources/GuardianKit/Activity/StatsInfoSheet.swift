import GuardianCore
import SwiftUI

/// 统计口径弹层（原型 child.html showStatsInfo：标题「统计口径」+ 四段 detail 逐字）。
public struct StatsInfoSheet: View {
    let onClose: () -> Void

    public init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    /// 原型四段（child.html:825-828 逐字）
    private static let paragraphs = [
        "近 7 天含今天，按中国标准时间统计到当前时刻。",
        "报平安和外出均按日期去重。只将家人主动提交的报平安、离开「家」围栏的记录计入各自天数。",
        "问候已回复为本期发给被守护人的问候中，由该家人明确回复的条数 / 发出的条数。无问候时显示「—」。",
        "暂无记录可能与位置授权、设备离线或家人未主动操作有关。",
    ]

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("统计口径")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(GuardianTheme.textSecondary)
                }
                .accessibilityIdentifier("statsinfo.close")
            }
            ForEach(Self.paragraphs, id: \.self) { paragraph in
                Text(paragraph)
                    .font(.system(size: 14))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        // R-48-20：小信息弹层高度贴合内容（medium 下上下各约 90–105pt 空白）
        .sheetFitContentHeight(estimatedHeight: 250)
    }
}
