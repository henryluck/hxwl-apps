import GuardianCore
import SwiftUI

/// 父母定位两步授权的 explanatory 预说明（spec §5.3；文案自拟：原型无此弹层）。
/// 第一步「使用期间」、第二步「始终」；「暂不」= 拒绝，不再重复弹系统框（家庭设置保留引导入口）。
public struct LocationExplainSheet: View {
    let step: ParentLocationAuthStep
    let onAllow: () -> Void
    let onNotNow: () -> Void

    public init(step: ParentLocationAuthStep, onAllow: @escaping () -> Void,
                onNotNow: @escaping () -> Void) {
        self.step = step
        self.onAllow = onAllow
        self.onNotNow = onNotNow
    }

    /// 文案（自拟；两步共用版式，差异在标题与说明行）
    private var title: String {
        step == .whenInUse ? "开启位置共享" : "升级为始终允许"
    }
    private var message: String {
        step == .whenInUse
            ? "开启定位后，家人才能在首页看到你的实时位置，离开或回到常用地点时也能收到提醒。"
            : "允许始终使用定位后，即使 App 在后台，家人也能持续看到你的位置更新。"
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "location.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundColor(GuardianTheme.primary)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(GuardianTheme.lightPurple))
                Text(title)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
            }
            Text(message)
                .font(.system(size: 14))
                .foregroundColor(GuardianTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                Button(action: onAllow) {
                    Text("允许")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 46)
                        .background(Capsule().fill(GuardianTheme.primary))
                }
                .accessibilityIdentifier("location.explainAllow")
                Button(action: onNotNow) {
                    Text("暂不")
                        .font(.system(size: 15))
                        .foregroundColor(GuardianTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 40)
                }
                .accessibilityIdentifier("location.explainNotNow")
            }
            .padding(.top, 4)
        }
        .padding(20)
        .background(GuardianTheme.card)
        // 高度贴合内容：标题 + 两行说明 + 两个按钮只有 ~250pt，medium 半屏下上下各空 ~120pt
        .sheetFitContentHeight(estimatedHeight: 260)
    }
}
