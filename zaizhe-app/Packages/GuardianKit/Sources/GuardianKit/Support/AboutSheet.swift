import GuardianCore
import SwiftUI

/// 「关于在这儿吗」弹层（V4.12.2 03：只放 App 图标、应用名、安装版本、一句话产品介绍；
/// 隐私协议 / 用户协议不在此展示——入口在「我的 → 隐私与协议」已独立存在）。
///
/// 版本取 `CFBundleShortVersionString`，展示为「版本 x.y.z」；字段缺失或为空显示「版本暂不可用」。
public struct AboutSheet: View {
    let onClose: () -> Void

    public init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    /// 安装版本（CFBundleShortVersionString）；缺失或空 → nil
    static var installedVersion: String? {
        let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 版本行文案：「版本 1.0.0」；异常 →「版本暂不可用」
    static var versionLine: String {
        installedVersion.map { "版本 \($0)" } ?? "版本暂不可用"
    }

    /// 产品介绍（about.json intro，逐字）
    static let intro = "在这儿吗支持位置共享、日常问候和紧急求助，让分开居住的家人也能了解彼此的近况。"

    public var body: some View {
        VStack(spacing: 0) {
            // 顶栏：标题居中 + 右上角关闭（与邀请面板 / 编辑弹层同款关闭圆钮）
            ZStack {
                Text("关于在这儿吗")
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
                    .accessibilityIdentifier("about.close")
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
                Text(Self.versionLine)
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .accessibilityIdentifier("about.version")
            }
            .padding(.top, 6)

            Text(Self.intro)
                .font(.system(size: 13.5))
                .foregroundColor(GuardianTheme.textSecondary)
                .lineSpacing(4)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 28)
                .padding(.top, 22)
                .accessibilityIdentifier("about.intro")

            Spacer(minLength: 28)
        }
        .background(GuardianTheme.card)
        // 小信息弹层高度贴合内容（detent 由内容视图内的 sheetFitContentHeight 声明）
        .sheetFitContentHeight(estimatedHeight: 300)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("about.root")
    }
}
