import Capabilities
import Combine
import CoreKit
import GuardianCore
import SwiftUI

/// 子女端 · 动态 Tab（原型 activity：顶部切换父母 + 近 7 天守护概况 + 每日报平安打卡
/// + 待响应 SOS 横幅 + 按日明细/筛选；activity-lock：概况与全部动态各自轻锁 + 底部解锁条）。
public struct ActivityView: View {
    @ObservedObject var router: AppRouter
    private let entitlement: any EntitlementReading
    private let placeLookup: (Int) -> Place?
    /// 回复资格判定（壳层装配注入，复用 AppContainer.replyEligibility(for:)；R-rt-2）
    private let replyEligibility: (FeedItem) -> ReplyContext?
    @StateObject private var model: ActivityModel
    /// 构造时即取当前时间：首帧时间文案不按 1970 短暂计算（修复轮顺手项；`.task` 里仍会再刷一次）
    @State private var now = Millis(Date().timeIntervalSince1970 * 1000)
    @State private var showFilter = false
    @Environment(\.scenePhase) private var scenePhase
    /// row=34：在屏 15 秒轮询（父母端首页同口径）；离开页面即停
    @State private var pollTimer: AnyCancellable?

    public init(familyService: FamilyService, entitlement: any EntitlementReading,
                session: SessionStore, router: AppRouter,
                placeLookup: @escaping (Int) -> Place?,
                replyEligibility: @escaping (FeedItem) -> ReplyContext?) {
        self.entitlement = entitlement
        self.router = router
        self.placeLookup = placeLookup
        self.replyEligibility = replyEligibility
        _model = StateObject(wrappedValue: ActivityModel(familyService: familyService,
                                                         entitlement: entitlement,
                                                         session: session))
    }

    private var status: SubscriptionStatus { entitlement.status }

    public var body: some View {
        VStack(spacing: 0) {
            header
            if model.parentChoices.isEmpty {
                noParentCard
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        memberPicks
                        LockBlockView(lock: .activityWeek, status: status, role: .child,
                                      onTap: { router.presentPaywall(source: .block(.activityWeek)) }) {
                            weekCard
                        }
                        urgentBanner
                        LockBlockView(lock: .activityHistory, status: status, role: .child,
                                      onTap: { router.presentPaywall(source: .block(.activityHistory)) }) {
                            historySection
                        }
                    }
                    .padding(.horizontal, GuardianTheme.hMargin)
                    .padding(.top, 4)
                    .padding(.bottom, 20)
                }
                .refreshable { await model.refresh() }
            }
        }
        .background(GuardianTheme.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            // 过期态近 7 天概况已放行（展示类），但续费入口仍要露出：按「互动是否需订阅」判定
            if model.parentChoices.isEmpty == false,
               LockPolicy.isInteractionLocked(status: status) {
                BottomUnlockBar(status: status) {
                    router.presentPaywall(source: .bottomCta)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("activity.root")
        .task {
            now = Int64(Date().timeIntervalSince1970 * 1000)
            if model.selectedParentId == nil, let first = model.parentChoices.first {
                model.selectParent(first.userId)
            } else {
                await model.refresh()
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                now = Int64(Date().timeIntervalSince1970 * 1000)
                Task { await model.refresh() }   // 回前台立即刷新（spec §5.7）
            }
        }
        .onChange(of: status) { _ in
            // 解锁回填（修复轮 I-2）：锁态点订阅页购买成功回来后遮罩消失，但 stats/items
            // 尚未拉取——订阅页关闭（presentedPaywall 置 nil）时 RootView 重渲染、本页 body
            // 重算，status 新旧值不同即触发；refresh() 的锁态门控自动补拉两块。
            // 首页有 15 秒轮询能自愈，本页没有，必须显式回填。
            Task { await model.refresh() }
        }
        // 测试反馈（12.22 表 row=24）：SOS 响应 / 解决后立即刷新（不等轮询）
        .onChange(of: router.sosStateVersion) { _ in
            Task { await model.refresh() }
        }
        // 测试反馈（12.25 表 row=29）：回复 / 发出消息后立即刷新，卡片即时翻转为「已回复」
        .onChange(of: router.messageStateVersion) { _ in
            Task { await model.refresh() }
        }
        // 测试反馈（12.26 表 row=34）：父母报平安后子女端打卡条带要等一会才变紫——
        // 本页此前没有轮询（父母端首页有 15 秒轮询），只能等回前台才刷新。跨设备没有
        // 本地信号可依赖，按父母端同口径补一条在屏时的 15 秒轮询；退后台暂停。
        .onAppear {
            pollTimer = Timer.publish(every: 15, on: .main, in: .common).autoconnect().sink { _ in
                guard scenePhase == .active else { return }
                Task { await model.refresh() }
            }
        }
        .onDisappear {
            pollTimer?.cancel()
            pollTimer = nil
        }
        .sheet(isPresented: $showFilter) {
            filterSheet
                .sheetOpaquePanel()   // 本地弹层不经 RootView 宿主，实底白面板各自调用（R-48-11 口径统一）
                .presentationDetents([.medium])
                .trackedLocalSheet(router)   // 本地弹层在屏登记（Task 41：警示层延后依据）
        }
    }

    // MARK: 顶栏（原型 journal-head：「动态」+ 日期「M月d日」）

    private var header: some View {
        HStack {
            Text("动态")
                .font(.system(size: 25, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
            Spacer()
            if model.parentChoices.isEmpty == false {
                Text(todayLabel)
                    .font(.system(size: 14))
                    .foregroundColor(GuardianTheme.textSecondary)
            }
        }
        .padding(.horizontal, GuardianTheme.hMargin)
        .padding(.vertical, 8)
    }

    /// 「12月9日」（原型 `Number(days[6].slice(5,7))+'月'+Number(days[6].slice(-2))+'日'`，月/日去前导零）
    private var todayLabel: String {
        let key = TimeText.dayKey(now)
        let parts = key.split(separator: "-")
        guard parts.count == 3, let month = Int(parts[1]), let day = Int(parts[2]) else { return key }
        return "\(month)月\(day)日"
    }

    /// 无父母成员态（原型 no-parent411）
    private var noParentCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "clock")
                .font(.system(size: 30))
                .foregroundColor(GuardianTheme.primary)
                .frame(width: 72, height: 72)
                .background(Circle().fill(GuardianTheme.lightPurple))
            Text("暂无守护动态")
                .font(.system(size: 20, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
            Text("父母加入家庭后，可在这里查看守护概况与动态。")
                .font(.system(size: 14))
                .foregroundColor(GuardianTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
        .accessibilityIdentifier("activity.noParent")
    }

    // MARK: 成员切换（原型 member-picks：选择被守护父母）

    private var memberPicks: some View {
        HStack(spacing: 8) {
            ForEach(model.parentChoices, id: \.userId) { member in
                let isSelected = model.selectedParent?.userId == member.userId
                Button {
                    model.selectParent(member.userId)
                } label: {
                    HStack(spacing: 6) {
                        MemberAvatar(name: member.displayTitle, role: .parent, diameter: 24,
                                     seed: member.userId,
                                     avatarURL: model.familyService.avatarURL(member.avatarUrl), avatarId: member.avatarId, placeholderSlot: member.placeholderSlot ?? 0)
                        Text(member.displayTitle)
                            .font(.system(size: 14, weight: isSelected ? .medium : .regular))
                    }
                    .padding(.leading, 4)
                    .padding(.trailing, 11)
                    .frame(minHeight: 32)
                    .foregroundColor(isSelected ? .white : GuardianTheme.textPrimary)
                    .background(
                        Capsule().fill(isSelected ? GuardianTheme.primary : GuardianTheme.card)
                            .overlay(Capsule().stroke(Color(hex: "E1D8F2"), lineWidth: 1))
                    )
                }
                .accessibilityIdentifier("activity.member.\(member.userId)")
            }
            Spacer(minLength: 0)
        }
    }

    /// 待响应 SOS 横幅（原型 child.html:885–890 动态页口径，R-rt-19：单条/多条文案
    /// + 多条弹「待响应求助」选择器；与首页共用 SOSUrgentBanner；入口始终可看——在锁态区块之外）
    @ViewBuilder private var urgentBanner: some View {
        if !model.pendingSosItems.isEmpty {
            SOSUrgentBanner(items: model.pendingSosItems, router: router, style: .activity)
        }
    }

    // MARK: 近 7 天守护概况（原型 week-card；文案经 StatsText；统计口径按钮 → statsInfo 弹层）

    private var weekCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("近 7 天守护概况")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                Spacer()
                Button {
                    router.present(sheet: .statsInfo)
                } label: {
                    Image(systemName: "info.circle")
                        .font(.system(size: 17))
                        .foregroundColor(GuardianTheme.textSecondary)
                }
                .accessibilityIdentifier("activity.statsInfo")
            }
            if let stats = model.stats {
                Text(stats.range.label)   // 服务端 "12.03 – 12.09"（child.html week-range 同源）
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.textSecondary)
                // 三列统计（原型 .metrics：数字+单位在上、标签在下，列内**左对齐**——审核稿 22 B-5）
                HStack(spacing: 0) {
                    ForEach(StatsText.metricRows(stats.metrics), id: \.label) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text(row.value)
                                    .font(.system(size: 26, weight: .medium))   // 原型 dd 1.65rem
                                    .foregroundColor(GuardianTheme.textPrimary)
                                if !row.unit.isEmpty {
                                    Text(row.unit)
                                        .font(.system(size: 12))
                                        .foregroundColor(GuardianTheme.textSecondary)
                                }
                            }
                            Text(row.label)
                                .font(.system(size: 13))
                                .foregroundColor(GuardianTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.vertical, 12)   // 原型 .metrics margin 12px 0 14px
                Rectangle().fill(Color(hex: "EBE6F3")).frame(height: 1)   // 原型 .week-strip border-top（审核稿 22 B-6）
                strip(stats: stats)
                    .padding(.top, 10)   // 原型 .week-strip padding-top
            } else if !model.statsLoaded {
                // row=33 同口径：概况未出结论先转圈，不闪「暂无数据」
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                Text(model.loadFailed ? "加载失败，下拉重试" : "暂无数据")
                    .font(.system(size: 13))
                    .foregroundColor(Color(hex: "777183"))
                    .frame(maxWidth: .infinity, minHeight: 60)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("activity.weekCard")
    }

    /// 每日报平安打卡条带（原型 week-strip / week-days：7 格；勾选日 = 浅紫实底胶囊 +
    /// 深紫勾、≥2 人实底紫 + 白勾、未勾选浅灰胶囊（.day-dot/.one/.two，审核稿 22 B-4））
    ///
    /// 测试反馈（12.28 表 row=37 第 1 条）：「每次进来应选中当天，即使当天没有数据」——
    /// 原型只有打卡态没有「今天」选中态；按反馈给今天格加浅紫底 + 紫描边（无论有无记录），
    /// 有记录时沿用打卡配色、只补描边；标签「今天」同色。
    private func strip(stats: StatsResult) -> some View {
        let todayKey = TimeText.dayKey(now)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("每日报平安记录")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                Spacer()
                Text("— 暂无记录")   // 常驻图例（原型 child.html:817 无条件写入——「—」格的说明，非空态提示；修复轮 M-5）
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: "777183"))
            }
            HStack(spacing: 5) {
                ForEach(stats.daily, id: \.date) { day in
                    let isToday = day.date == todayKey
                    VStack(spacing: 3) {
                        Text(day.peaceCount > 0 ? "✓" : "—")
                            .font(.system(size: 12))
                            .foregroundColor(day.peaceCount == 0
                                             ? (isToday ? GuardianTheme.textPurple : Color(hex: "777082"))
                                             : (day.peaceCount == 1 ? Color(hex: "5D488D") : .white))   // 原型色，无对应令牌
                            .frame(maxWidth: .infinity)
                            .frame(height: 20)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(day.peaceCount == 0
                                          ? (isToday ? GuardianTheme.lightPurple : Color(hex: "F6F3FA"))   // 原型色，无对应令牌
                                          : (day.peaceCount == 1 ? Color(hex: "E4DCF4")   // 原型色，无对应令牌
                                                                : GuardianTheme.primary))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .stroke(isToday ? GuardianTheme.primary.opacity(0.55) : .clear, lineWidth: 1)
                            )
                        Text(TimeText.stripDayLabel(dateKey: day.date, now: now))
                            .font(.system(size: 11))
                            .foregroundColor(isToday ? GuardianTheme.textPurple : GuardianTheme.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier(isToday ? "activity.strip.today" : "activity.strip.\(day.date)")
                }
            }
        }
    }

    // MARK: 全部动态（原型 journal-history：标题 + 筛选 + 按日分组列表 + 空态）

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("全部动态")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                Spacer()
                Button {
                    showFilter = true
                } label: {
                    // 原型 .filter-toggle：浅紫实底胶囊 + 紫描边 + 双行滑杆图标（审核稿 22 B-7）
                    HStack(spacing: 4) {
                        FilterSlidersIcon()
                            .stroke(GuardianTheme.textPurple,
                                    style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .frame(width: 14, height: 14)
                        Text(model.filter.label)
                            .font(.system(size: 13))
                    }
                    .foregroundColor(GuardianTheme.textPurple)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 32)
                    .background(Capsule().fill(GuardianTheme.lightPurple))
                    .overlay(Capsule().stroke(Color(hex: "C9BAE6"), lineWidth: 1))   // 原型色，无对应令牌
                }
                .accessibilityIdentifier("activity.filterButton")
            }
            if model.items.isEmpty {
                // row=33：首屏未出结论时显示加载态，不闪「暂无相关动态」
                if !model.historyLoaded {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 78)
                    .background(cardBackground)
                    .accessibilityIdentifier("activity.historyLoading")
                } else {
                    Text(model.loadFailed ? "动态加载失败，下拉重试" : "暂无相关动态")
                        .font(.system(size: 14))
                        .foregroundColor(Color(hex: "777183"))
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 78)
                        .background(cardBackground)
                }
            } else {
                // 「今天」「昨天」分组标题在卡片**外**的页面背景上，每组各一张白卡
                // （原型 renderHistory 的 .day-heading + 单组 card，审核稿 22 A-1）
                VStack(alignment: .leading, spacing: 8) {
                    let grouped = model.groupedItems(now: now)
                    ForEach(grouped.indices, id: \.self) { groupIndex in
                        let group = grouped[groupIndex]
                        Text(group.label)   // 今天 / 昨天 / M月d日（服务端同口径）
                            .font(.system(size: 13))   // 原型 .day-heading 0.8rem 灰
                            .foregroundColor(GuardianTheme.textSecondary)
                            .padding(.leading, 2)
                            .padding(.bottom, 5)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(group.items, id: \.id) { item in
                                historyRow(item)
                                if item.id != group.items.last?.id {
                                    Rectangle().fill(Color(hex: "EEE9F4")).frame(height: 1)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .background(cardBackground)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("activity.history")
    }

    /// 历史条目行（时间 TimeText.feedTime；补充行/动作按 kind）
    private func historyRow(_ item: FeedItem) -> some View {
        Button {
            rowTap(item)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .top, spacing: 10) {
                    Circle()
                        .fill(item.kind == FeedItemKind.sos.rawValue
                              ? GuardianTheme.sosRed : Color(hex: "C4B5DF"))
                        .frame(width: 7, height: 7)
                        .padding(.top, 6)
                    Text(TimeText.feedTime(item.updatedAt, now: now))
                        .font(.system(size: 13))
                        .foregroundColor(GuardianTheme.textSecondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.text)
                            .font(.system(size: 14))
                            .foregroundColor(GuardianTheme.textPrimary)
                            .multilineTextAlignment(.leading)
                        if let note = model.outingNote(for: item) {
                            Text(note)   // 附录 A：「N 点 M 分已记录到离开家」
                                .font(.system(size: 12.5))
                                .foregroundColor(GuardianTheme.successGreen)
                        }
                        if let state = item.state, !state.isEmpty {
                            // 测试反馈（12.28 表 row=37 第 2 条）：「待你回复」改成可点击的链接色
                            // （紫）——整行本就可点进回复弹层，灰色状态字让用户以为不可操作。
                            // 仅「待回复」态用紫；其余状态（等待回复 / 已回复 / SOS 红）保持原色。
                            Text(state)
                                .font(.system(size: 12.5))
                                .foregroundColor(stateTextColor(item, state: state))
                        }
                        if let action = rowActionText(item) {
                            // 第三行紫色操作链接（原型行模板 'more'：child.html:731–735；
                            // 整行可点、动作与改版前一致——见 rowTap）
                            Text(action)
                                .font(.system(size: 13))
                                .foregroundColor(GuardianTheme.textPurple)
                                .padding(.top, 2)
                        }
                    }
                    Spacer()
                }
            }
            .padding(.vertical, 12)
            .onAppear {
                Task { await model.loadMoreIfNeeded(current: item) }
            }
        }
        .buttonStyle(.plain)
    }

    /// 状态行颜色：SOS 红；「待你回复」（服务端 state 字面，用户需操作）紫链接色；其余灰
    private func stateTextColor(_ item: FeedItem, state: String) -> Color {
        if item.kind == FeedItemKind.sos.rawValue { return Color(hex: "C23838") }
        if state == "待你回复" { return GuardianTheme.textPurple }
        return GuardianTheme.textSecondary
    }

    /// 行内第三行操作链接文案（依据交互稿行模板 eventRows，child.html:724–740：
    /// **仅 SOS 行有**——待响应「处理求助」、非待响应且有位置「求助位置」，均为 'more'
    /// 紫色文字链接；place/greet/peace/inactivity 行模板没有链接，App 的
    /// 「查看地点 ›／发问候 ›／回复 ›」按裁定移除（R-48-8 / 简报第 5 条））
    private func rowActionText(_ item: FeedItem) -> String? {
        switch FeedItemKind(serverKind: item.kind) {
        case .sos:
            if item.sosState == "pending" {
                return "处理求助"
            } else if item.hasLocation == true {
                return "求助位置"
            }
            return nil
        default:
            return nil
        }
    }

    /// 行点击动作（附录 A：查看地点 / 发问候；SOS → 详情弹层）
    private func rowTap(_ item: FeedItem) {
        switch FeedItemKind(serverKind: item.kind) {
        case .place:
            let context = placeContext(for: item)
            router.present(sheet: .placeCard(context))
        case .inactivity:
            // V4.12.2：父母端收到的自动关怀（careMessageId + canReplyCare）点开走关怀回复弹层
            //（候选按关怀消息的模板 C01 下发）；子女端点久未出门条目仍直达发问候（目标父母：
            // 事件归属人优先，兜底第一位父母成员）
            if item.canReplyCare == true, let careId = item.careMessageId {
                router.present(sheet: .reply(ReplyContext(messageId: careId, kind: "greet",
                                                          senderName: "家庭", body: item.careBody ?? "",
                                                          templateId: nil)))
            } else if let parent = model.parentChoices.first(where: { $0.userId == item.whoId }) {
                router.present(sheet: .greet(GreetContext(userId: parent.userId,
                                                          name: parent.displayTitle,
                                                          role: .parent)))
            } else if let parent = model.parentChoices.first {
                router.present(sheet: .greet(GreetContext(userId: parent.userId,
                                                          name: parent.displayTitle,
                                                          role: .parent)))
            }
        case .sos:
            // SOS 行必带 sosId（服务端下发）；缺值防御不开 0 号详情（Task 39 审查登记项收口）
            guard let sosId = item.sosId else { return }
            router.presentSOS(sosId: sosId, incoming: false)
        default:
            if let context = replyEligibility(item) {
                router.present(sheet: .reply(context))
            }
        }
    }

    /// 「查看地点」上下文：快照 places 按 placeId 取（无名称坐标事件 → lat/lng nil 占位，附录 A 末行）
    private func placeContext(for item: FeedItem) -> PlaceCardContext {
        guard let place = item.place else {
            return PlaceCardContext(name: item.text, latitude: nil, longitude: nil, radiusMeters: nil)
        }
        let snapshotPlace = placeLookup(place.placeId)
        return PlaceCardContext(name: place.placeName.isEmpty ? "常用地点" : place.placeName,
                                latitude: snapshotPlace?.lat, longitude: snapshotPlace?.lng,
                                radiusMeters: snapshotPlace?.radius)
    }

    // MARK: 筛选弹层（原型 sheet `筛选动态`；action-list 选项 = 全部类型 + 5 类）

    private var filterSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("筛选动态")
                .font(.system(size: 19, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
            VStack(spacing: 8) {
                ForEach(HistoryFilter.allCases, id: \.self) { candidate in
                    let isSelected = candidate == model.filter
                    Button {
                        model.setFilter(candidate)
                        showFilter = false
                    } label: {
                        Text(candidate.label)
                            .font(.system(size: 15, weight: isSelected ? .medium : .regular))
                            .foregroundColor(isSelected ? GuardianTheme.primary : GuardianTheme.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                            .padding(.horizontal, 14)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(isSelected ? GuardianTheme.lightPurple : Color(hex: "F6F3FC"))
                            )
                    }
                    .accessibilityIdentifier("activity.filter.\(candidate.rawValue)")
                }
            }
        }
        .padding(20)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
            .fill(GuardianTheme.card)
            .overlay(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                .stroke(Color(hex: "E1D8F2"), lineWidth: 1))
    }
}

/// 双行滑杆式过滤图标（原型 journal-filter 的内联 SVG，child.html:591：
/// `M3 7h11m4 0h3M3 17h3m4 0h11` + 两枚旋钮圆；审核稿 22 B-7「双行滑杆式」，
/// 无贴切 SF Symbol 故按简报移植原型路径；24×24 视图坐标、随容器缩放）。
private struct FilterSlidersIcon: Shape {
    static let sliderPath: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 3, y: 7))
        path.addLine(to: CGPoint(x: 14, y: 7))
        path.move(to: CGPoint(x: 18, y: 7))
        path.addLine(to: CGPoint(x: 21, y: 7))
        path.move(to: CGPoint(x: 3, y: 17))
        path.addLine(to: CGPoint(x: 6, y: 17))
        path.move(to: CGPoint(x: 10, y: 17))
        path.addLine(to: CGPoint(x: 21, y: 17))
        return path
    }()

    static let knobPath: Path = {
        var path = Path()
        path.addEllipse(in: CGRect(x: 14, y: 5, width: 4, height: 4))   // 圆心 (16,7) r2
        path.addEllipse(in: CGRect(x: 6, y: 15, width: 4, height: 4))   // 圆心 (8,17) r2
        return path
    }()

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / 24, rect.height / 24)
        let transform = CGAffineTransform(scaleX: scale, y: scale)
        var merged = Self.sliderPath.applying(transform)
        merged.addPath(Self.knobPath.applying(transform))
        return merged
    }
}
