import GuardianCore
import SwiftUI

/// 版本信息弹层（测试反馈 12.22 表 row=12 改版：只放 App 版本及介绍，隐私协议 / 用户协议
/// 不在此展示——协议入口在「我的 → 隐私与协议」已独立存在，此前重复且喧宾夺主）。
/// 结构：App 图标 + 应用名 + 版本号 / build + 一句话定位 + 功能介绍 + 版权行。
public struct VersionInfoSheet: View {
    let router: AppRouter
    let onClose: () -> Void

    public init(router: AppRouter, onClose: @escaping () -> Void) {
        self.router = router
        self.onClose = onClose
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }
    private var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }

    /// 应用介绍（自拟；面向家庭用户的守护定位说明）
    private static let introLines: [String] = [
        "「在这儿吗」是一款面向家庭的守护 App。",
        "父母端可一键上报位置、长按发起求助；子女端随时查看父母当前位置、今日轨迹，"
        + "并可发送问候、接收报平安。",
        "常用地点自动提醒到家与离开，久未出门时温和关怀——距离再远，关心都在。",
    ]

    public var body: some View {
        VStack(spacing: 0) {
            // 顶栏：标题居中 + 右上角关闭（与邀请面板 / 编辑弹层同款关闭圆钮）
            ZStack {
                Text("版本信息")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(GuardianTheme.textPrimary)
                HStack {
                    Spacer()
                    Button {
                        onClose()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16))
                            .foregroundColor(GuardianTheme.sheetCloseRing)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(GuardianTheme.background))
                            .overlay(Circle().stroke(GuardianTheme.sheetCloseRing, lineWidth: 1.5))
                    }
                    .accessibilityIdentifier("version.close")
                }
            }
            .padding(.horizontal, 17)
            .padding(.top, 18)

            VStack(spacing: 10) {
                // App 图标（Bundle 主图标）
                Image(uiImage: Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons")
                        .flatMap { ($0 as? [String: Any])?["CFBundlePrimaryIcon"] as? [String: Any] }
                        .flatMap { $0["CFBundleIconFiles"] as? [String] }?.last
                        .flatMap { UIImage(named: $0) }
                      ?? UIImage())
                    .resizable()
                    .scaledToFit()
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityHidden(true)
                Text("在这儿吗")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                Text("v\(version)（Build \(build)）")
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .accessibilityIdentifier("version.number")
                Text("距离再远，关心都在")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(GuardianTheme.textPurple)
            }
            .padding(.top, 6)

            Divider()
                .overlay(GuardianTheme.separator)
                .padding(.horizontal, 17)
                .padding(.vertical, 14)

            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(Self.introLines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(GuardianTheme.primary)
                            .frame(width: 4, height: 4)
                            .padding(.top, 6)
                        Text(line)
                            .font(.system(size: 13.5))
                            .foregroundColor(GuardianTheme.textSecondary)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, 17)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("version.intro")

            Spacer(minLength: 12)
            Text("© 2026 在这儿吗 · 保留所有权利")
                .font(.system(size: 11.5))
                .foregroundColor(GuardianTheme.textSecondary.opacity(0.8))
                .frame(maxWidth: .infinity)
                .padding(.bottom, 18)
        }
        .background(GuardianTheme.card)
        // R-48-20：小信息弹层高度贴合内容（detent 由内容视图内的 sheetFitContentHeight 声明）
        .sheetFitContentHeight(estimatedHeight: 400)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("version.root")
    }
}
