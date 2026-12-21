import CoreKit
import GuardianCore
import SwiftUI

/// App 内协议页（spec §5.8 弹层：隐私政策 / 用户协议）。
/// 替换壳层 RootView 的 Task 28 协议占位页（收尾阶段已删除）。
/// 正文来自主包 `Legal/{privacy,terms}.md`（可替换承载，见 project.yml 注释）；
/// 文件缺失时渲染 LegalText 的占位正文常量（同一口径，双保险）。
public struct LegalPageSheet: View {
    let kind: LegalKind
    let onClose: () -> Void

    public init(kind: LegalKind, onClose: @escaping () -> Void) {
        self.kind = kind
        self.onClose = onClose
    }

    private var blocks: [LegalText.Block] {
        let (resource, fallback) = kind == .privacy
            ? ("privacy", LegalText.placeholderPrivacy)
            : ("terms", LegalText.placeholderTerms)
        if let url = Bundle.main.url(forResource: resource, withExtension: "md", subdirectory: "Legal"),
           let source = try? String(contentsOf: url, encoding: .utf8),
           !source.isEmpty {
            return LegalText.blocks(source)
        }
        return LegalText.blocks(fallback)
    }

    public var body: some View {
        ZStack(alignment: .topTrailing) {
            GuardianTheme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                        blockText(block)
                    }
                }
                .padding(.horizontal, GuardianTheme.hMargin)
                .padding(.top, 60)
                .padding(.bottom, 24)
            }
            Button {
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(GuardianTheme.card))
            }
            .padding(.trailing, 17)
            .accessibilityIdentifier("legal.close")
            .accessibilityLabel("关闭")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("legal.root")
    }

    @ViewBuilder
    private func blockText(_ block: LegalText.Block) -> some View {
        switch block.style {
        case .title:
            Text(block.text)
                .font(.system(size: 22, weight: .semibold))
                .foregroundColor(GuardianTheme.textPrimary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.bottom, 6)
        case .section:
            Text(block.text)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(GuardianTheme.textPrimary)
                .padding(.top, 8)
        case .bullet:
            HStack(alignment: .top, spacing: 8) {
                Circle().fill(GuardianTheme.primary).frame(width: 5, height: 5).padding(.top, 7)
                Text(block.text)
                    .font(.system(size: 14))
                    .foregroundColor(GuardianTheme.textSecondary)
            }
        case .body:
            Text(block.text)
                .font(.system(size: 14))
                .foregroundColor(GuardianTheme.textSecondary)
        }
    }
}
