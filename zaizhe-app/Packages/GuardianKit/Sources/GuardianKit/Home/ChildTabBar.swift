import CoreKit
import GuardianCore
import SwiftUI

/// 子女端底部导航（原型 ce-tabs：守护 / 动态 / 我的；动态页在实时业务阶段接入，本阶段占位）。
public struct ChildTabBar: View {
    @ObservedObject var router: AppRouter

    public init(router: AppRouter) {
        self.router = router
    }

    /// 图标形态（原型 ce-tabs / 审核稿 19/22/26）：盾牌两态都含对勾、选中态实心 + 白勾、
    /// 我的选中实心人形（R-48-12 只点名守护 / 我的两枚）；「动态」选中态为**紫色描边
    /// 时钟**（R-48-18：实心紫圆时钟是落实裁定时扩大化的回归，原型 22 与改前截图均为描边）。
    private static let tabs: [(tab: AppTab, label: String, base: String, selected: String)] = [
        (.home, "守护", "checkmark.shield", "checkmark.shield.fill"),
        (.activity, "动态", "clock", "clock"),
        (.profile, "我的", "person", "person.fill"),
    ]

    public var body: some View {
        HStack {
            ForEach(Self.tabs, id: \.tab) { entry in
                Button {
                    router.selectedTab = entry.tab
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: router.selectedTab == entry.tab
                              ? entry.selected : entry.base)
                            .font(.system(size: 19))
                        Text(entry.label)
                            .font(.system(size: 11))
                    }
                    .foregroundColor(router.selectedTab == entry.tab
                                     ? GuardianTheme.primary : Color(hex: "756E81"))   // 原型色，无对应令牌
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 43)
                }
                .accessibilityIdentifier("tab.\(entry.label)")
            }
        }
        .padding(.horizontal, 8)
        // R-fam-23：底色铺到底部安全区——原生 Home 指示条由系统绘制、落在底色上；
        // 自绘指示条胶囊已删（会与系统指示条出现两条）。
        .background(GuardianTheme.card.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) {
            Rectangle().fill(GuardianTheme.separator).frame(height: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tabbar.root")
    }
}
