import GuardianCore
import SwiftUI

/// 位置统一不可用提示卡（V4.12.5 L 组 L01 / L02；原型 01 第 1 屏）。
///
/// 触发：有查看资格 + 已订阅，但服务端未返回该成员有效位置（首次未定位 / 关定位 / 停共享 /
/// 失联 / 断网 / 撤权——多原因同一提示，不披露具体原因，不出旧地图 / 地址 / 时间 / 轨迹入口）。
/// 「重新获取」= 重拉快照（L04：同一轮只发一次请求；失败回原提示可重试，不发通知、不触发本机授权）。
public struct LocationUnavailableCard: View {
    let memberName: String
    let height: CGFloat
    /// 「重新获取」在途（按钮禁用，避免重复请求）
    let retrying: Bool
    let onRetry: () -> Void

    public init(memberName: String, height: CGFloat, retrying: Bool, onRetry: @escaping () -> Void) {
        self.memberName = memberName
        self.height = height
        self.retrying = retrying
        self.onRetry = onRetry
    }

    public var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Image(systemName: "location.slash")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundColor(GuardianTheme.textPurple)
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(GuardianTheme.lightPurple))
            }
            Text(LocationAvailabilityPolicy.unavailableTitle(memberName: memberName))
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("location.unavailable.title")
            Text(LocationAvailabilityPolicy.unavailableBody)
                .font(.system(size: 13))
                .foregroundColor(GuardianTheme.textSecondary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("location.unavailable.body")
            Button(action: onRetry) {
                HStack(spacing: 6) {
                    if retrying { ProgressView().scaleEffect(0.7) }
                    Text(LocationAvailabilityPolicy.unavailableAction)
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .frame(minHeight: 30)
                .background(Capsule().fill(GuardianTheme.textPurple))
            }
            .disabled(retrying)
            .accessibilityIdentifier("location.unavailable.retry")
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("location.unavailableCard")
    }
}
