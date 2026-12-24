import CoreKit
import GuardianCore
import SwiftUI

/// 欢迎加入页（原型 family.html `joined`：庆祝徽 + 标题 + 成员叠排 + 信息行 + 「进入家庭」）。
/// 「进入家庭」按身份与订阅状态直达对应首页（不进等待页）。
public struct JoinedView: View {
    @ObservedObject var model: UnjoinedFlowModel
    @ObservedObject var router: AppRouter

    public init(model: UnjoinedFlowModel, router: AppRouter) {
        self.model = model
        self.router = router
    }

    private var snapshot: FamilySnapshot? { model.familyService.snapshot }
    private var myRole: FamilyRole {
        snapshot.flatMap { SnapshotQueries.myRole(in: $0) } ?? .child
    }

    public var body: some View {
        VStack(spacing: 14) {
            Text(JoinedCopy.stepLabel)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(GuardianTheme.textPurple)
                .frame(maxWidth: .infinity)
                .padding(.top, 12)

            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(colors: [Color(hex: "7B61CA"), Color(hex: "9A80E6")],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                        .frame(width: 72, height: 72)
                        .shadow(color: GuardianTheme.primary.opacity(0.26), radius: 11, y: 5)
                    Image(systemName: "checkmark")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundColor(.white)
                }
                .padding(.top, 18)
                .accessibilityHidden(true)

                Text(JoinedCopy.heading(familyName: snapshot?.family.name ?? "家庭"))
                    .font(.system(size: 23, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                    .accessibilityIdentifier("joined.heading")
                Text(JoinedCopy.subline)
                    .font(.system(size: 14))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .multilineTextAlignment(.center)

                HStack(spacing: -10) {
                    ForEach(snapshot?.members ?? [], id: \.userId) { member in
                        MemberAvatar(name: member.displayTitle,
                                     role: FamilyRole(rawValue: member.role) ?? .child,
                                     diameter: 40, seed: member.userId,
                                     avatarURL: model.familyService.avatarURL(member.avatarUrl), avatarId: member.avatarId, placeholderSlot: member.placeholderSlot ?? 0)
                    }
                }
                Text(JoinedCopy.memberCountNote(snapshot?.family.memberCount ?? 1))
                    .font(.system(size: 12.5))
                    .foregroundColor(Color(hex: "7C7294"))

                VStack(spacing: 0) {
                    infoRow(label: JoinedCopy.infoFamilyLabel,
                            value: snapshot?.family.name ?? "家庭")
                    // 最终小修 A3（r1 B-①）：两行间补分隔线（原型 .v4-joined-row+.v4-joined-row
                    // border-top:1px solid #ECE5F7，随 info 容器的 14pt 水平内缩）
                    Rectangle()
                        .fill(Color(hex: "ECE5F7"))
                        .frame(height: 1)
                        .padding(.horizontal, 14)
                    infoRow(label: JoinedCopy.infoRoleLabel,
                            value: JoinedCopy.roleText(myRole))
                }
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(hex: "F7F4FC"))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color(hex: "E8E0F5"), lineWidth: 1))
                )
                .padding(.horizontal, 4)

                Button {
                    model.enterFamily()
                } label: {
                    Text(JoinedCopy.enterButton)
                }
                .buttonStyle(InvitePrimaryStyle())
                .padding(.horizontal, 4)
                .padding(.bottom, 20)
                .accessibilityIdentifier("joined.enterButton")
            }
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(GuardianTheme.card)
                    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Color(hex: "E1D8F2"), lineWidth: 1))
            )
            .padding(.horizontal, GuardianTheme.hMargin)
            .padding(.top, 16)
            Spacer()
        }
        .background(GuardianTheme.background.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("joined.root")
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 13.5))
                .foregroundColor(Color(hex: "6C647E"))
            Spacer()
            Text(value)
                .font(.system(size: 14.5, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 14)
    }
}
