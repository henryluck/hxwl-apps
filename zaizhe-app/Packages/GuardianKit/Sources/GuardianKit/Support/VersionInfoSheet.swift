import GuardianCore
import SwiftUI

/// 版本信息弹层（原型 services.version「在这儿吗 · v1.0.0」的正式版形态：
/// 应用行 + build 行（自拟）+ 协议入口两行（spec §9 上线配置里的法条入口））。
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

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Spacer()
                Text("版本信息")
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
                .accessibilityIdentifier("version.close")
            }
            .padding(.horizontal, 17)
            .padding(.top, 18)
            Text("在这儿吗 · v\(version)")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
                .frame(maxWidth: .infinity, alignment: .center)
            Text("Build \(build)")
                .font(.system(size: 12))
                .foregroundColor(GuardianTheme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .center)
            Divider().overlay(GuardianTheme.separator)
            // R-wrap-10：本弹层还在屏时不能原地把 presentedSheet 从 .versionInfo 换成 .legal
            //（detents 可能不跟着变）——登记关闭后动作再关，协议页由 onDismiss 消费后呈现
            row(PaywallPlanPresenter.privacyTitle) {
                router.performAfterDismiss(.legal(.privacy))
                router.dismissSheet()
            }
            row(PaywallPlanPresenter.termsTitle) {
                router.performAfterDismiss(.legal(.terms))
                router.dismissSheet()
            }
            Spacer(minLength: 24)
        }
        .background(GuardianTheme.card)
        // R-48-20：小信息弹层高度贴合内容（RootView 的 versionInfo 分支已不再给
        // 宿主级 medium——实测宿主级会覆盖内容内 detent；本文件在简报清单外，
        // 理由同 MemberBenefitsSheet）
        .sheetFitContentHeight(estimatedHeight: 210)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("version.root")
    }

    private func row(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 14))
                    .foregroundColor(GuardianTheme.textPrimary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12))
                    .foregroundColor(GuardianTheme.textSecondary)
            }
            .padding(.horizontal, 17)
        }
        .accessibilityIdentifier("version.\(title)")
    }
}
