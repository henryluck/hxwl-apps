import Capabilities
import Combine
import CoreKit
import GuardianCore
import SwiftUI

/// 父母端 · 今日动态全部（原型 parent-activity：feedList 全量、无底栏、保留返回）。
/// Task 39 实时化：进入即刷新 + 15 秒轮询 + 回前台补刷（同一套订阅机制与
/// ChildHomeView/ParentHomeView 同款）；条目动作 sos → 求助详情、place → 查看地点。
public struct ParentFeedView: View {
    @ObservedObject var router: AppRouter
    private let familyService: FamilyService
    private let entitlement: any EntitlementReading
    /// 快照 places 按 placeId 取坐标（与 ActivityView 同款；R-rt-16：父母端地点条目也弹真实地点卡）
    private let placeLookup: (Int) -> Place?
    /// 回复资格判定（壳层装配注入，复用 AppContainer.replyEligibility(for:)；R-rt-2）
    private let replyEligibility: (FeedItem) -> ReplyContext?
    @StateObject private var feedModel: HomeFeedModel
    @State private var now: Millis = 0
    /// 15 秒轮询订阅（@State 持有，不随重渲染重建——审查 M-8 口径）
    @State private var pollTimer: AnyCancellable?
    @Environment(\.scenePhase) private var scenePhase
    /// 退后台门控（sink 闭包捕获的视图值可能是订阅那一刻的旧值——
    /// 改用 @State 由 `.onChange(of: scenePhase)` 维护，变 `.active` 时立即补刷一次）
    @State private var sceneActive = true
    /// 在途刷新守卫（轮询 / 下拉 / 回前台补刷共用；HomeFeedModel 自身无在途保护——
    /// Task 38 复审 M-7 已登记收尾，视图侧先挡住重入；在途则跳过本拍）
    @State private var refreshing = false

    public init(familyService: FamilyService, entitlement: any EntitlementReading,
                router: AppRouter,
                placeLookup: @escaping (Int) -> Place?,
                replyEligibility: @escaping (FeedItem) -> ReplyContext?) {
        self.familyService = familyService
        self.entitlement = entitlement
        self.router = router
        self.placeLookup = placeLookup
        self.replyEligibility = replyEligibility
        _feedModel = StateObject(wrappedValue: HomeFeedModel(familyService: familyService,
                                                             entitlement: entitlement))
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    if !router.homePath.isEmpty { router.homePath.removeLast() }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(GuardianTheme.textPurple)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(GuardianTheme.card))
                        .overlay(Circle().stroke(GuardianTheme.separator, lineWidth: 1))
                }
                .accessibilityIdentifier("parentfeed.back")
                Spacer()
                Text("今日家庭动态")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                Spacer()
                Color.clear.frame(width: 40, height: 40)
            }
            .padding(.horizontal, GuardianTheme.hMargin)
            .padding(.vertical, 8)

            ScrollView {
                VStack(spacing: 0) {
                    if let items = feedModel.feed?.items, !items.isEmpty {
                        ForEach(items, id: \.id) { item in
                            Button {
                                rowTap(item)
                            } label: {
                                HStack(alignment: .top, spacing: 9) {
                                    Circle()
                                        .fill(item.kind == FeedItemKind.sos.rawValue
                                              ? GuardianTheme.sosRed : Color(hex: "C4B5DF"))   // 原型色，无对应令牌
                                        .frame(width: 7, height: 7)
                                        .padding(.top, 6)
                                    Text(feedModel.timeText(item, now: now))
                                        .font(.system(size: 13))
                                        .foregroundColor(GuardianTheme.textSecondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.text)
                                            .font(.system(size: 14))
                                            .foregroundColor(GuardianTheme.textPrimary)
                                        if let state = item.state, !state.isEmpty {
                                            Text(state)
                                                .font(.system(size: 12.5))
                                                .foregroundColor(item.kind == FeedItemKind.sos.rawValue
                                                                 ? Color(hex: "C23838")
                                                                 : GuardianTheme.textSecondary)   // 原型色，无对应令牌
                                        }
                                    }
                                    Spacer()
                                    // 测试反馈 12.23 row=15：等待回复的问候/报平安给显式「回复」按钮
                                    if let context = replyEligibility(item) {
                                        Button {
                                            router.present(sheet: .reply(context))
                                        } label: {
                                            Text("回复")
                                                .font(.system(size: 14, weight: .medium))
                                                .foregroundColor(.white)
                                                .padding(.horizontal, 16)
                                                .frame(minHeight: 34)
                                                .background(Capsule().fill(GuardianTheme.textPurple))
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityIdentifier("parentfeed.reply.\(item.refId)")
                                    }
                                }
                                .padding(.vertical, 12)   // 行动距（修复轮 I-3：包 Button 时原 padding 被落下，内容贴分隔线）
                            }
                            .buttonStyle(.plain)
                            // 分隔线只在行间（审核稿 15 B-1：最后一条下方不再渲染）
                            if item.id != items.last?.id {
                                Rectangle().fill(Color(hex: "EEE9F4")).frame(height: 1)   // 原型色，无对应令牌
                            }
                        }
                    } else if !feedModel.hasLoaded
                                && !LockPolicy.isLocked(.parentFeed, status: entitlement.status) {
                        // 首次加载仍在途：先转圈占位，不闪「暂无家庭动态」空态（12.31 表 row 58）
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                            .accessibilityIdentifier("parentfeed.loading")
                    } else {
                        Text(feedModel.loadFailed ? "动态加载失败，下拉重试" : "暂无家庭动态，家人加入后将同步显示")
                            .font(.system(size: 14))
                            .foregroundColor(Color(hex: "777183"))   // 原型色，无对应令牌
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                        .fill(GuardianTheme.card)
                        .overlay(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                            .stroke(GuardianTheme.separator, lineWidth: 1))
                )
                .padding(.horizontal, GuardianTheme.hMargin)
            }
        }
        .background(GuardianTheme.background.ignoresSafeArea())
        // 页面用原型 parent-activity 的自绘返回（parentfeed.back），隐藏系统导航栏返回，
        // 避免双返回并存（审查 M-7）
        .navigationBarBackButtonHidden(true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("parentfeed.root")
        .task {
            now = Int64(Date().timeIntervalSince1970 * 1000)
            await refreshAll()
        }
        .refreshable { await refreshAll() }
        .onAppear {
            pollTimer?.cancel()
            pollTimer = Timer.publish(every: 15, on: .main, in: .common).autoconnect().sink { _ in
                guard sceneActive else { return }   // 退后台暂停（spec §5.7）
                now = Int64(Date().timeIntervalSince1970 * 1000)   // 时间文案随拍老化
                Task { await refreshAll() }
            }
        }
        .onDisappear {
            pollTimer?.cancel()
            pollTimer = nil
        }
        .onChange(of: scenePhase) { phase in
            sceneActive = phase == .active
            if phase == .active {
                now = Int64(Date().timeIntervalSince1970 * 1000)
                Task { await refreshAll() }   // 回前台立即刷新（spec §5.7）
            }
        }
    }

    /// 全量动态（limit 100；解锁态才请求）。HomeFeedModel.feed 的写入器是 private(set)，
    /// 全量口径由模型自己的 `refreshAll()` 提供（不做前缀截断、全量覆盖）。
    /// 在途未完成则跳过本拍（轮询 / 下拉 / 回前台补刷共用 `refreshing` 守卫）。
    private func refreshAll() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        await feedModel.refreshAll()
    }

    /// 条目动作（sos → 求助详情；place → 查看地点；greet/peace 可回复 → 回复弹层）
    private func rowTap(_ item: FeedItem) {
        switch FeedItemKind(serverKind: item.kind) {
        case .sos:
            router.present(sheet: .sosDetail(sosId: item.sosId ?? 0, incoming: false))
        case .place:
            router.present(sheet: .placeCard(placeContext(for: item)))
        default:
            if let context = replyEligibility(item) {
                router.present(sheet: .reply(context))
            }
        }
    }

    /// 「查看地点」上下文：快照 places 按 placeId 取坐标（R-rt-16）；坐标缺失 → lat/lng nil 占位
    private func placeContext(for item: FeedItem) -> PlaceCardContext {
        guard let place = item.place else {
            return PlaceCardContext(name: item.text, latitude: nil, longitude: nil, radiusMeters: nil)
        }
        let snapshotPlace = placeLookup(place.placeId)
        return PlaceCardContext(name: place.placeName.isEmpty ? "常用地点" : place.placeName,
                                latitude: snapshotPlace?.lat, longitude: snapshotPlace?.lng,
                                radiusMeters: snapshotPlace?.radius)
    }
}
