import CoreKit
import GuardianCore
import SwiftUI

/// 待响应 SOS 横幅的两种原型口径（R-rt-19，Task 41 修复轮）：
/// - `.home`（原型 child.html:965–967 首页 #urgent411）：每条待响应一行
///   「{whoName}发起了 SOS 求助」+「查看位置 ›」，点开对应那条的详情；
/// - `.activity`（原型 child.html:885–890 动态页 renderUrgent）：单条
///   「{whoName}的求助待响应」/ 多条「N 条求助待响应」+「去处理 ›」，
///   多条弹「待响应求助」选择器。
public enum SOSUrgentBannerStyle {
    /// 子女端首页（ChildHomeView）
    case home
    /// 子女端动态页（ActivityView）
    case activity
}

/// 待响应 SOS 横幅（Task 41 把 ChildHomeView 与 ActivityView 两处各自实现收敛成
/// 这一份；修复轮起按 R-rt-19 分首页/动态页两种样式，共用卡片与数据口径）。
/// 入口始终可看——横幅不进锁态区块（spec §5.4；Task 34 既有裁定）。
public struct SOSUrgentBanner: View {
    /// 待响应 SOS 条目（各自页面的数据源：ChildHomeView 按 feed.pendingSosIds 过滤
    /// feed 条目；ActivityView 为 model.pendingSosItems）
    private let items: [FeedItem]
    private let router: AppRouter
    private let style: SOSUrgentBannerStyle

    public init(items: [FeedItem], router: AppRouter, style: SOSUrgentBannerStyle) {
        self.items = items
        self.router = router
        self.style = style
    }

    public var body: some View {
        switch style {
        case .home:
            // 原型首页：每条待响应一行（各一张 urgent-summary 卡），点开对应详情
            VStack(spacing: 8) {
                ForEach(items, id: \.id) { item in
                    homeRow(item)
                }
            }
        case .activity:
            activityCard
        }
    }

    // MARK: 首页样式（原型 child.html:965–967：'{name}发起了 SOS 求助' + small '查看位置 ›'）

    private func homeRow(_ item: FeedItem) -> some View {
        Button {
            if let sosId = item.sosId {
                router.presentSOS(sosId: sosId, incoming: false)
            }
        } label: {
            HStack {
                Text(homeRowTitle(item))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(GuardianTheme.sosRed)
                Spacer()
                Text("查看位置 ›")
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.textSecondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(urgentCardBackground)
        }
        .accessibilityIdentifier("sos.urgentRow.\(item.sosId ?? 0)")
    }

    /// 行标题（原型 `ev.name||people[e.person].name`：动作人名优先；空时回退服务端
    /// 已拼好的整句条目文案，不再二次拼接）
    private func homeRowTitle(_ item: FeedItem) -> String {
        if item.whoName.isEmpty { return item.text }
        return "\(item.whoName)发起了 SOS 求助"
    }

    // MARK: 动态页样式（原型 child.html:885–890 renderUrgent：单条/多条 + 去处理 ›；
    // 多条弹「待响应求助」选择器，经 AppRouter 呈现，遵守 R-fam-17 单呈现不变量）

    private var activityCard: some View {
        Button {
            openPending()
        } label: {
            HStack {
                Text("SOS")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 6).fill(GuardianTheme.sosRed))
                Text(bannerText)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(GuardianTheme.sosRed)
                Spacer()
                Text("去处理 ›")
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.textSecondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(urgentCardBackground)
        }
        .accessibilityIdentifier("sos.urgentBanner")
    }

    /// 横幅文案（原型 renderUrgent：单条 `{whoName}的求助待响应`；多条 `N 条求助待响应`）
    private var bannerText: String {
        if items.count == 1 {
            let name = items[0].isSelf ? "你" : items[0].whoName
            return "\(name)的求助待响应"
        }
        return "\(items.count) 条求助待响应"
    }

    /// 单条直接开详情；多条弹「待响应求助」选择器（原型 child.html:885–886）
    private func openPending() {
        if items.count == 1, let sosId = items[0].sosId {
            router.presentSOS(sosId: sosId, incoming: false)
            return
        }
        let now = Millis(Date().timeIntervalSince1970 * 1000)
        let rows = items.compactMap { item -> SOSPickRow? in
            guard let sosId = item.sosId else { return nil }
            let name = item.isSelf ? "你" : item.whoName
            return SOSPickRow(sosId: sosId,
                              title: "\(name) · \(TimeText.feedTime(item.at, now: now))")
        }
        guard !rows.isEmpty else { return }
        router.present(sheet: .sosPick(rows))
    }

    // MARK: 共用（urgent-summary 卡片底：原型色，无对应令牌）

    private var urgentCardBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(hex: "FFFBFB"))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color(hex: "F2D4D4"), lineWidth: 1))
    }
}

/// 「待响应求助」选择器行（原型 child.html:886 `{name} · {when}`；纯值载荷——
/// AppSheet 关联值可合成 Equatable，Task 40 口径）
public struct SOSPickRow: Identifiable, Equatable {
    public let sosId: Int
    public let title: String
    public var id: Int { sosId }

    public init(sosId: Int, title: String) {
        self.sosId = sosId
        self.title = title
    }
}

/// 多条待响应时的选择弹层（原型 `sheet('待响应求助', choices)` 的 action-list；
/// 经 AppRouter 的 `.sosPick` 呈现，选中一条 → 关选择器后开对应详情——「关 A 开 B」
/// 走 AppRouter 的关闭后动作登记，不在同一事务里换 presentedSheet）。
public struct SOSPickSheet: View {
    private let rows: [SOSPickRow]
    private let onClose: () -> Void
    private let onPick: (Int) -> Void

    public init(rows: [SOSPickRow], onClose: @escaping () -> Void,
                onPick: @escaping (Int) -> Void) {
        self.rows = rows
        self.onClose = onClose
        self.onPick = onPick
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("待响应求助")
                .font(.system(size: 19, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
            VStack(spacing: 8) {
                ForEach(rows) { row in
                    Button {
                        onPick(row.sosId)
                    } label: {
                        Text(row.title)
                            .font(.system(size: 15))
                            .foregroundColor(GuardianTheme.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                            .padding(.horizontal, 14)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color(hex: "F6F3FC"))   // 原型色，无对应令牌
                            )
                    }
                    .accessibilityIdentifier("sos.pick.\(row.sosId)")
                }
            }
            Button(action: onClose) {
                Text("返回")
                    .font(.system(size: 14))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 40)
            }
            .accessibilityIdentifier("sos.pickClose")
        }
        .padding(20)
        // 高度贴合内容：标题 + 行列表（每行 50）+ 返回只有 150~300pt，medium 半屏下上下大片空白
        .sheetFitContentHeight(estimatedHeight: 260)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sos.pickSheet")
    }
}
