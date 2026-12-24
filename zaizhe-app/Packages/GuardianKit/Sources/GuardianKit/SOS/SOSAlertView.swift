import GuardianCore
import SwiftUI

/// 前台收到 SOS 的全屏警示层（spec §5.7；原型 family.html showSosAlert：
/// 图标 + 「收到 SOS 求助」+「家庭成员发起了紧急求助」+ 发起人行 + 去处理/拨打电话/稍后处理）。
public struct SOSAlertView: View {
    let senderName: String
    let senderRole: FamilyRole?
    /// 发起人头像绝对 URL；nil 用默认插画
    let senderAvatarURL: URL?
    /// 发起人系统头像（V4.12.2）
    let senderAvatarId: String?
    let senderPlaceholderSlot: Int
    let onProcess: () -> Void
    let onCall: () -> Void
    let onLater: () -> Void

    public init(senderName: String, senderRole: FamilyRole?, senderAvatarURL: URL? = nil,
                senderAvatarId: String? = nil, senderPlaceholderSlot: Int = 0,
                onProcess: @escaping () -> Void,
                onCall: @escaping () -> Void,
                onLater: @escaping () -> Void) {
        self.senderName = senderName
        self.senderRole = senderRole
        self.senderAvatarURL = senderAvatarURL
        self.senderAvatarId = senderAvatarId
        self.senderPlaceholderSlot = senderPlaceholderSlot
        self.onProcess = onProcess
        self.onCall = onCall
        self.onLater = onLater
    }

    public var body: some View {
        ZStack {
            GuardianTheme.background.ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 64, height: 64)
                    .background(Circle().fill(GuardianTheme.sosRed))
                Text(SOSCopy.alertTitle)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                Text(SOSCopy.alertSubtitle)
                    .font(.system(size: 14))
                    .foregroundColor(GuardianTheme.textSecondary)
                HStack(spacing: 10) {
                    MemberAvatar(name: senderName, role: senderRole ?? .parent, diameter: 44,
                                 avatarURL: senderAvatarURL, avatarId: senderAvatarId,
                                 placeholderSlot: senderPlaceholderSlot)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(senderName)
                            .font(.system(size: 17, weight: .medium))
                            .foregroundColor(GuardianTheme.textPrimary)
                        Text("\(senderRole.map(JoinedCopy.roleText) ?? "家人") · 刚刚")
                            .font(.system(size: 13))
                            .foregroundColor(GuardianTheme.textSecondary)
                    }
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(GuardianTheme.card)
                )
                Button(action: onProcess) {
                    Text(SOSCopy.alertProcess)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 50)
                        .background(Capsule().fill(GuardianTheme.sosRed))
                }
                .accessibilityIdentifier("sosalert.process")
                Button(action: onCall) {
                    Label(SOSCopy.alertCall, systemImage: "phone.fill")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(GuardianTheme.textPurple)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 48)
                        .background(Capsule().fill(GuardianTheme.lightPurple))
                }
                .accessibilityIdentifier("sosalert.call")
                Button(action: onLater) {
                    Text(SOSCopy.alertLater)
                        .font(.system(size: 14))
                        .foregroundColor(GuardianTheme.textSecondary)
                        .frame(minHeight: 40)
                }
                .accessibilityIdentifier("sosalert.later")
            }
            .padding(GuardianTheme.hMargin)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sosalert.root")
    }
}
