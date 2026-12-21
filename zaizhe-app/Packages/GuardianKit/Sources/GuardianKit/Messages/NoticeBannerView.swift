import CoreKit
import GuardianCore
import SwiftUI

// MARK: - 上下文（计划 Interfaces 逐字）

/// 轻提示条上下文（4 秒自动消失或手动关闭；spec §5.7）
public struct NoticeContext: Equatable {
    public let title: String
    public let message: String
    /// 重发区分序号（Task 42，Task 40 审查登记的观察）：同一人连发两条相同文案是现实场景，
    /// 相同值时 RootView 的 `.task(id: notice)` 不会重启、第二条沿用第一条的剩余时长提前
    /// 消失——`showNotice` 每次赋新序号，Equatable 按它区分，计时随重发重置。
    public let seq: Int

    public init(title: String, message: String, seq: Int = 0) {
        self.title = title
        self.message = message
        self.seq = seq
    }
}

/// 轻提示条（原型 family.html notice：图标 + 标题 + 正文 + 关闭「✕」；4 秒自动消失——spec §5.7；
/// SOS 的全屏警示层是独立组件，本条只承载问候/加入/回复等非紧急通知）
public struct NoticeBannerView: View {
    let context: NoticeContext
    let onClose: () -> Void

    public init(context: NoticeContext, onClose: @escaping () -> Void) {
        self.context = context
        self.onClose = onClose
    }

    public var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "bubble.left.fill")
                .font(.system(size: 16))
                .foregroundColor(GuardianTheme.primary)
                .frame(width: 34, height: 34)
                .background(Circle().fill(GuardianTheme.lightPurple))
            VStack(alignment: .leading, spacing: 2) {
                Text(context.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(GuardianTheme.textPrimary)
                Text(context.message)
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .lineLimit(2)
            }
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .frame(width: 30, height: 30)
            }
            .accessibilityLabel("关闭提醒")   // 原型 notice 关闭钮 aria-label 逐字
            .accessibilityIdentifier("notice.close")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(GuardianTheme.card)
                .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        )
        .padding(.horizontal, GuardianTheme.hMargin)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("notice.banner")
    }
}
