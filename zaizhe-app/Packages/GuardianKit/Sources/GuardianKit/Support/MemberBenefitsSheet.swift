import GuardianCore
import SwiftUI

/// 会员权益弹层（原型 services.benefits：标题 + 4 条带对勾的权益条目；dialog 的 × 关闭）。
public struct MemberBenefitsSheet: View {
    let onClose: () -> Void

    public init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Spacer()
                Text(BenefitsCopy.title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(GuardianTheme.textPrimary)
                Spacer()
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(GuardianTheme.textSecondary)
                        .frame(width: 30, height: 30)
                }
                .accessibilityIdentifier("benefits.close")
            }
            .padding(.horizontal, 17)
            .padding(.top, 18)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(BenefitsCopy.items, id: \.self) { item in
                    HStack(alignment: .top, spacing: 9) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(GuardianTheme.primary)
                            .padding(.top, 2)
                        Text(item)
                            .font(.system(size: 14))
                            .foregroundColor(GuardianTheme.textPrimary)
                    }
                }
            }
            .padding(.horizontal, 17)
            .padding(.top, 16)
            .padding(.bottom, 24)
        }
        .background(GuardianTheme.card)
        // R-48-20：小信息弹层高度贴合内容（宿主级 medium 会覆盖内容内 detent——实测，
        // RootView 的 memberBenefits 分支已不再给 detent；本文件在简报清单外，理由：
        // B7 点名的成员权益弹层 detent 只能改在内容视图自身）
        .sheetFitContentHeight(estimatedHeight: 240)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("benefits.root")
    }
}
