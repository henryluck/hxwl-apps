import Capabilities
import Combine
import CoreKit
import GuardianCore
import SwiftUI

/// 子女端守护首页（原型 child / child-sibling）。
/// 选中父母成员 → 地图态（homeMiniMap + 状态胶囊 + 地址行 + 查看轨迹）；选中子女成员 → 日常联系卡。
/// 今日动态：3 条 + 待响应 SOS 横幅入口（实时业务阶段完整实现，本阶段渲染外壳）。
public struct ChildHomeView: View {
    @ObservedObject var router: AppRouter
    private let familyService: FamilyService
    private let entitlement: any EntitlementReading
    private let mapViews: any MapViews
    private let onInviteTap: () -> Void
    private let onOpenSettings: () -> Void
    /// 子女端头部无「我的」入口（原型 child 只有 ⚙️），Tab 切换由 `ChildTabBar` 承担；
    /// 保留参数与父母端接口对称（Task 35「我的」落地前的占位消费者/后续复用）。
    private let onOpenProfile: () -> Void
    /// 测试反馈（12.29 表 row=51 第 1 条）：子女端查看定位处要有「父母关闭了定位」的提醒。
    /// 由壳层注入最新定位鲜度判定（nil = 不判定）：父母端 `latest.ts` 停在关定位前那一刻，
    /// 位置胶囊只会显示「N 分钟前更新」，子女看不出是「没动」还是「没开定位」。

    /// 围栏外最新位置逆地理（测试反馈 12.28 表 row=57：地图卡地址要显示父母当前地址而非家围栏地址；
    /// 围栏外由客户端查高德，失败静默回落「在外 · 暂无详细地址」）
    private let mapService: any MapService
    @StateObject private var feedModel: HomeFeedModel
    @State private var selectedUserId: Int?
    @State private var now: Millis = 0
    /// 围栏外逆地理地址缓存（按所选成员 + 坐标键；坐标变化才重查）
    @State private var outsideAddress: String?
    @State private var outsideAddressKey: String?
    @Environment(\.scenePhase) private var scenePhase
    /// 轮询门控（Task 44 6g-3）：sink 闭包捕获的 scenePhase 环境值不随退后台更新，
    /// 改读 @State 并由 onChange 维护（与 ParentHomeView/ParentFeedView 同款）
    @State private var sceneActive = true
    @State private var pollTimer: AnyCancellable?
    /// 已见过的待响应 SOS id（前台轮询兜底弹警示层用；测试反馈 12.23 row=16）
    @State private var seenPendingSosIds: Set<Int>?
    /// 测试反馈（12.29 截图）：地图卡地址行被下半「快速联系」卡压住——上半区固定高 `half`，
    /// 而 `mapHeight` 的 chrome 是手算估算（header 76），实测 header ≈ 88（家庭名行 44 + chips 32
    /// + 间距 4 + 上下 padding 8），再加半区顶部 4 与 header↔卡间距 12 都没算进去，卡片底部
    /// 溢出中线约 28pt 被下半 ScrollView 盖住。改为实测 header 高度，地图精确填满剩余空间。
    @State private var headerHeight: CGFloat = 0
    /// 测试反馈（12.29 表 row=50）：下拉刷新要把地图卡一起刷——此前 `.refreshable` 只挂在
    /// 下半 ScrollView、只刷 feed；地图卡在上半区（成员最新位置经 bootstrap 快照）不刷。
    /// 改为整页单一 ScrollView 包上下两区，`.refreshable` 走完整 `refreshHome()`。
    @State private var refreshingHome = false

    public init(familyService: FamilyService, entitlement: any EntitlementReading,
                mapViews: any MapViews, mapService: any MapService, router: AppRouter,
                onInviteTap: @escaping () -> Void,
                onOpenSettings: @escaping () -> Void,
                onOpenProfile: @escaping () -> Void) {
        self.familyService = familyService
        self.entitlement = entitlement
        self.mapViews = mapViews
        self.mapService = mapService
        self.router = router
        self.onInviteTap = onInviteTap
        self.onOpenSettings = onOpenSettings
        self.onOpenProfile = onOpenProfile
        _feedModel = StateObject(wrappedValue: HomeFeedModel(familyService: familyService,
                                                             entitlement: entitlement))
    }

    private var snapshot: FamilySnapshot? { familyService.snapshot }
    private var status: SubscriptionStatus { entitlement.status }
    /// 其他成员（chips 与默认选中源；原型 others = childMembers.filter(!isSelf)）
    private var otherMembers: [Member] {
        guard let snapshot else { return [] }
        return snapshot.members.filter { !$0.isSelf }
    }
    private var selected: Member? {
        otherMembers.first(where: { $0.userId == selectedUserId }) ?? otherMembers.first
    }
    private var isGuardianSelected: Bool { selected?.role == FamilyRole.parent.rawValue }

    public var body: some View {
        // 演进史：
        // · 12.26 表 row=32：地图视野太少——地图卡固定 150pt 被下方动态挤成一条 → 上下各占 1/2。
        // · 12.29 表 row=44：选中子女成员时上半 siblingCard 比地图卡矮，中间露背景空白 → 子女走整页滚动。
        // · 12.28 表 row=50（build 16 验证不通过）：此前选中父母是「上半固定 + 下半独立 ScrollView」，
        //   `.refreshable` 只挂在下半——下拉指示器从地图卡底边出现，地图卡本身不在滚动区，
        //   视觉上就是「从地图下方刷新」。
        // · 12.28 表 row=55 第 3 条：下半 ScrollView 顶边贴着地图卡，上滑时内容紧挨卡片无间隙。
        // · 12.28 表 row=56：选父母（半屏 + 独立滚动）与选子女（整页滚动）两套结构，切换人员布局跳变。
        // 统一为：**整页单一 ScrollView**，首屏内容 = header + 地图卡（高度仍按半屏算，地图视野不变）
        // + 下半内容；下拉刷新从页面顶部开始、覆盖地图卡；切换人员只换卡片内容不换结构。
        GeometryReader { proxy in
            let half = proxy.size.height / 2
            ScrollView {
                VStack(spacing: 12) {
                    topSection(mapHeight: isGuardianSelected ? mapHeight(in: half) : nil)
                    lowerContent
                }
                .padding(.horizontal, GuardianTheme.hMargin)
                .padding(.top, 4)
                .padding(.bottom, 20)
            }
            .refreshable { await refreshHome() }
        }
        .background(GuardianTheme.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            if LockPolicy.isLocked(.childLocation, status: status) {
                BottomUnlockBar(status: status) {
                    router.presentPaywall(source: .bottomCta)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("child.root")
        .task {
            if selectedUserId == nil {
                selectedUserId = otherMembers.first?.userId
            }
            now = Int64(Date().timeIntervalSince1970 * 1000)
            await refreshHome()
        }
        .onAppear {
            // 15 秒轮询用 @State 持有订阅，不用 `.onReceive(Timer.publish(...).autoconnect())`
            // ——后者随每次重渲染重建发布器并重置 15 秒间隔（Task 34 审查 M-8 对 ParentHomeView
            // 的同类问题已按此模式修复）；轮询触发时一并刷新 `now`，状态胶囊的
            // 「N 分钟前更新」在子女端不再冻结（Task 34 复审 Minor B：`now` 原本只在
            // `.task` 设一次）。
            pollTimer?.cancel()
            pollTimer = Timer.publish(every: 15, on: .main, in: .common).autoconnect().sink { _ in
                guard sceneActive else { return }   // 退后台暂停（spec §5.7；@State 由 onChange 维护——闭包捕获的环境值不更新）
                pollTick()
            }
        }
        .onDisappear {
            pollTimer?.cancel()
            pollTimer = nil
        }
        .onChange(of: scenePhase) { phase in
            sceneActive = phase == .active
            if phase == .active {
                Task { await refreshHome() }
            }
        }
        // V4.12.2：点通知直达原消息（M01–M06）→ 按 messageId 拉候选与原消息快照并打开回复弹层
        // 测试反馈（12.22 表 row=24）：SOS 响应 / 解决后立即刷新（不等 15 秒轮询）
        .onChange(of: router.sosStateVersion) { _ in
            Task { await refreshHome() }
        }
        // 测试反馈（12.25 表 row=29）：回复 / 发出消息后立即刷新，卡片即时翻转为「已回复」
        .onChange(of: router.messageStateVersion) { _ in
            Task { await refreshHome() }
        }
        .onChange(of: router.pendingOpenMessageId) { messageId in
            guard let messageId else { return }
            router.pendingOpenMessageId = nil
            Task { @MainActor in
                guard let opts = try? await familyService.messageOptions(messageId: messageId) else {
                    router.showToast("网络不给力，请稍后重试")
                    return
                }
                let sender = opts.senderName.flatMap { $0.isEmpty ? nil : $0 }
                    ?? snapshot?.members.first(where: { $0.userId == opts.senderId })?.displayTitle
                    ?? "家人"
                router.present(sheet: .reply(ReplyContext(
                    messageId: messageId, kind: opts.kind ?? "greet", senderName: sender,
                    body: opts.body ?? "", templateId: opts.templateId)))
            }
        }
        // row=57：切换所选成员时地址行立即对应（围栏外成员需按其坐标逆地理）
        .onChange(of: selectedUserId) { _ in
            Task { await resolveOutsideAddressIfNeeded() }
        }
    }

    /// 一次轮询节拍：`now` 老化 + feed 刷新 + 成员最新位置（成员位置在快照里；经
    /// SessionStore.bootstrap 拉取）。回前台 / 跨页信号 / 下拉刷新共用同一入口（row=50）。
    private func pollTick() {
        Task { await refreshHome() }
    }

    /// 整页刷新（row=50：下拉刷新要覆盖地图卡——成员最新位置与 feed 一起刷）。
    /// 在途守卫：轮询 tick 与下拉并发时跳过本拍（ParentHomeView.refreshHome 同款）。
    private func refreshHome() async {
        now = Int64(Date().timeIntervalSince1970 * 1000)
        guard !refreshingHome else { return }
        refreshingHome = true
        defer { refreshingHome = false }
        await familyService.sessionBootstrap()
        await feedModel.refresh()
        await resolveOutsideAddressIfNeeded()
    }

    // MARK: 布局（整页单一 ScrollView：header + 所选成员卡 + 下半内容；见 body 注释）

    /// 上半区内容（头栏 + 所选成员卡）；`mapHeight` 为 nil 时地图卡不渲染（子女成员走 siblingCard）。
    /// 横向 padding 由 body 的滚动容器统一加。
    private func topSection(mapHeight: CGFloat?) -> some View {
        VStack(spacing: 12) {
            header
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            if let member = selected {
                if isGuardianSelected, let mapHeight {
                    LockBlockView(lock: .childLocation, status: status, role: .child,
                                  onTap: { router.presentPaywall(source: .block(.childLocation)) }) {
                        // V4.12.5 L 组：有资格 + 已订阅但无有效位置 → 统一提示卡（不出旧地图 / 地址 / 轨迹入口）
                        if member.latest == nil {
                            LocationUnavailableCard(memberName: member.displayTitle,
                                                    height: mapHeight + 14 * 2 + 10 + 30,
                                                    retrying: refreshingHome) {
                                Task { await refreshHome() }
                            }
                        } else {
                            locationCard(member, mapHeight: mapHeight)
                        }
                    }
                } else {
                    // child-sibling（日常快捷联系卡）的遮罩文案是同一区块（child_contact）
                    // 在原型里的第二种文案（child.html:952「日常快捷联系 · 点击解锁」），
                    // 不是 quick-card 的「快捷问候与通话 · 点击解锁」（Task 34 修复轮 I-3）
                    LockBlockView(lock: .childContact, status: status, role: .child,
                                  maskText: LockPolicy.siblingContactMaskText(status: status),
                                  onTap: { router.presentPaywall(source: .block(.childContact)) }) {
                        siblingCard(member)
                    }
                }
            }
        }
    }

    /// 下半区内容（快捷卡 + 待响应 SOS 横幅 + 今日动态）。横向 padding 由 body 的滚动容器统一加。
    private var lowerContent: some View {
        VStack(spacing: 12) {
            // R-rt-18（修复轮）：快捷卡只在选中父母时显示，与兄弟姐妹卡互斥
            // （原型 child.html:1018–1019 `$('#quick-card').hidden=!isGuarded;
            // $('#sibling-card').hidden=isGuarded||!current`；Task 34 起的无条件
            // 渲染按原型订正）——选中子女成员时只显示兄弟姐妹卡。
            if isGuardianSelected {
                LockBlockView(lock: .childContact, status: status, role: .child,
                              onTap: { router.presentPaywall(source: .block(.childContact)) }) {
                    quickCard
                }
            }
            urgentBanner
            LockBlockView(lock: .childFeed, status: status, role: .child,
                          onTap: { router.presentPaywall(source: .block(.childFeed)) }) {
                feedSection
            }
        }
    }

    private func onPollSnapshot() async {
        await familyService.sessionBootstrap()
        presentNewPendingSosIfAny()
    }

    /// 前台轮询兜底（测试反馈 12.23 row=16：父母端发 SOS，子女端在 App 内要弹框）。
    /// 已上提到 RootView（全局三 Tab 生效），此处保留空实现占位。
    private func presentNewPendingSosIfAny() {}

    // MARK: 两行顶栏（原型 ce-family-header）

    private var header: some View {
        VStack(spacing: 4) {
            HStack {
                Text(snapshot?.family.name ?? "家庭")
                    .font(.system(size: 25, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                    .accessibilityIdentifier("child.familyName")
                Spacer()
                Button(action: onOpenSettings) {
                    // 测试反馈（12.22 表 row=13）：设置图标不对——此前用 SF gearshape（实心粗齿轮），
                    // 与等待页 / 原型的线稿齿轮（IconGearOutline，.ce-settings 24）不一致，统一。
                    IconAsset("IconGearOutline", size: 24)
                        .foregroundColor(GuardianTheme.textPurple)
                        .frame(width: 44, height: 44)
                }
                .accessibilityIdentifier("child.settingsButton")
                .accessibilityLabel("家庭设置")
            }
            HStack(spacing: 6) {
                ForEach(otherMembers, id: \.userId) { member in
                    chip(member)
                }
                if FamilyCapacity.canShowInvite(isOwner: snapshot?.family.isOwner ?? false,
                                                memberCount: snapshot?.family.memberCount ?? 1) {
                    inviteChip
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.vertical, 4)
    }

    /// 成员切换 chip（原型 ph-chip：头像 + 名字，选中反色）
    private func chip(_ member: Member) -> some View {
        let isSelected = selected?.userId == member.userId
        return Button {
            selectedUserId = member.userId
        } label: {
            HStack(spacing: 6) {
                MemberAvatar(name: member.displayTitle,
                             role: FamilyRole(rawValue: member.role) ?? .child, diameter: 24,
                             seed: member.userId,
                             avatarURL: familyService.avatarURL(member.avatarUrl), avatarId: member.avatarId, placeholderSlot: member.placeholderSlot ?? 0)
                Text(member.displayTitle)
                    .font(.system(size: 14, weight: isSelected ? .medium : .regular))
            }
            .padding(.leading, 4)
            .padding(.trailing, 11)
            .frame(minHeight: 32)
            .foregroundColor(isSelected ? .white : GuardianTheme.textPrimary)
            .background(
                Capsule().fill(isSelected ? GuardianTheme.primary : GuardianTheme.card)
                    .overlay(Capsule().stroke(GuardianTheme.separator, lineWidth: 1))
            )
        }
        .accessibilityIdentifier("child.chip.\(member.userId)")
    }

    /// 「邀请」chip（仅创建者且不足 6 人；原型 ph-invite-chip）
    private var inviteChip: some View {
        Button(action: onInviteTap) {
            Label("邀请", systemImage: "plus")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundColor(GuardianTheme.textPurple)
                .padding(.leading, 11)
                .padding(.trailing, 13)
                .frame(minHeight: 32)
                .background(
                    Capsule().fill(Color(hex: "FAF8FE"))   // 原型色，无对应令牌
                        .overlay(Capsule().stroke(Color(hex: "CBBCE6"),   // 原型色，无对应令牌
                                                  style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                )
        }
        .accessibilityLabel("邀请家人加入")
        .accessibilityIdentifier("child.inviteChip")
    }

    // MARK: 地图卡（原型 location card；地图经 MapViews.homeMiniMap）

    /// 地图区可用高度（row=32）：上半区高度减去头栏与成员 chips 的固定占高，再减去
    /// 卡片内边距与地址行，剩余全给地图——地图撑满上半区，不再被挤成 150pt 一条。
    private func mapHeight(in halfHeight: CGFloat) -> CGFloat {
        // 上半区：顶部 4 + header（实测；未测到前按 88 兜底）+ header↔卡间距 12
        // 卡内：内边距 14×2 + 地图↔地址行间距 10 + 地址行 30（「查看轨迹」按钮 minHeight）
        let outerChrome: CGFloat = 4 + (headerHeight > 0 ? headerHeight : 88) + 12
        let cardChrome: CGFloat = 14 * 2 + 10 + 30
        return max(120, halfHeight - outerChrome - cardChrome)
    }

    private func locationCard(_ member: Member, mapHeight: CGFloat) -> some View {
        VStack(spacing: 10) {
            ZStack(alignment: .topLeading) {
                mapViews.homeMiniMap(
                    members: member.latest.map { latest in
                        [MapMemberMarker(userId: member.userId, name: member.displayTitle,
                                         latitude: latest.lat, longitude: latest.lng)]
                    } ?? [],
                    onTapMember: { userId in selectedUserId = userId }
                )
                .frame(height: mapHeight)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(alignment: .topLeading) {
                    Text(statusPill(member))
                        .font(.system(size: 12))
                        .foregroundColor(GuardianTheme.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(GuardianTheme.card))
                        .padding(8)
                }
            }
            HStack {
                Label(addressText, systemImage: "mappin.and.ellipse")
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .lineLimit(1)
                Spacer()
                Button {
                    router.homePath.append(HomeRoute.track(userId: member.userId,
                                                           memberName: member.displayTitle))
                } label: {
                    Text("查看轨迹")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(GuardianTheme.textPurple)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 30)
                        .background(Capsule().fill(GuardianTheme.lightPurple))
                }
                .accessibilityIdentifier("child.trackButton")
            }
        }
        .padding(14)
        .background(cardBackground)
        // 测试反馈（12.29 表 row=43）：整个地图卡点击都应进轨迹页——此前只有「查看轨迹」
        // 按钮能点。整卡加 tap 手势；地图上的成员点按（onTapMember 切 chip）仍由 SDK 回调
        // 先消费（SDK 命中标注时不再向外冒泡），「查看轨迹」按钮自身响应、不被外层吞掉。
        .contentShape(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous))
        .onTapGesture {
            router.homePath.append(HomeRoute.track(userId: member.userId,
                                                   memberName: member.displayTitle))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("child.locationCard")
    }

    /// 状态胶囊（MemberStatusText；无位置上报兜底）
    private func statusPill(_ member: Member) -> String {
        guard let latest = member.latest, let snapshot else { return MemberStatusText.noReport }
        return MemberStatusText.pill(insidePlaceIds: latest.insidePlaceIds,
                                     places: snapshot.places,
                                     ts: latest.ts,
                                     now: now)
    }

    /// 地址行（测试反馈 12.28 表 row=57）：显示所选成员**当前所在地点**的地址——
    /// 在某围栏内 → 该围栏地址；在所有围栏外 → 客户端按最新坐标逆地理；
    /// 逆地理失败 / 不可用 →「在外 · 暂无详细地址」。此前在外时无脑回落「家」地址，
    /// 家在西安、父母在徐州，卡片却写西安地址（截图 row57）。
    private var addressText: String {
        guard let snapshot else { return "家庭" }
        guard let selected, let latest = selected.latest else {
            return snapshot.family.name
        }
        if let inside = MemberStatusText.insideAddress(insidePlaceIds: latest.insidePlaceIds,
                                                       places: snapshot.places) {
            return inside
        }
        if let outsideAddress, !outsideAddress.isEmpty { return outsideAddress }
        return MemberStatusText.outsideFallbackAddress
    }

    /// 围栏外最新位置逆地理（row=57）：只在所选成员不在任何围栏内、地图服务可用、坐标变化时查一次
    private func resolveOutsideAddressIfNeeded() async {
        guard let latest = selected?.latest, let snapshot,
              mapService.isAvailable,
              MemberStatusText.insideAddress(insidePlaceIds: latest.insidePlaceIds,
                                             places: snapshot.places) == nil
        else { return }
        let key = "\(selected?.userId ?? 0)|\(latest.lat),\(latest.lng)"
        guard key != outsideAddressKey else { return }
        outsideAddressKey = key
        if let g = try? await mapService.reGeocode(latitude: latest.lat, longitude: latest.lng),
           !g.formattedAddress.isEmpty {
            outsideAddress = g.formattedAddress
        }
    }

    // MARK: 日常联系卡（原型 sibling-card：child-sibling 无地图态）

    private func siblingCard(_ member: Member) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                MemberAvatar(name: member.displayTitle, role: .child, diameter: 44, seed: member.userId,
                             avatarURL: familyService.avatarURL(member.avatarUrl), avatarId: member.avatarId, placeholderSlot: member.placeholderSlot ?? 0)
                VStack(alignment: .leading, spacing: 3) {
                    Text(member.displayTitle)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(GuardianTheme.textPrimary)
                        .accessibilityIdentifier("child.siblingName")
                    Text("家庭成员 · 仅支持日常联系")
                        .font(.system(size: 13))
                        .foregroundColor(GuardianTheme.textSecondary)
                }
                Spacer()
            }
            HStack(spacing: 8) {
                Button {
                    if let selected {
                        router.present(sheet: .greet(GreetContext(userId: selected.userId,
                                                                  name: selected.displayTitle,
                                                                  role: .child)))
                    }
                } label: {
                    Text("发问候")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(GuardianTheme.textPurple)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 40)
                        .background(Capsule().fill(GuardianTheme.lightPurple))
                }
                .accessibilityIdentifier("child.siblingGreet")
                Button {
                    dial(member)
                } label: {
                    // 原型 19 / 交互稿 child.html:563 为纯文字按钮（父母端 14 同位带话筒，
                    // 原型自身不一致；r2 R2-3 裁定按 19 去图标——两处都只动子女端）
                    Text("打电话")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 40)
                        .background(Capsule().fill(GuardianTheme.primary))
                }
                .accessibilityIdentifier("child.siblingCall")
            }
            HStack(spacing: 6) {
                ForEach(["在忙吗", "爸妈今天挺好", "晚上通电话"], id: \.self) { text in
                    Button {
                        if let selected {
                            router.present(sheet: .greet(GreetContext(userId: selected.userId,
                                                                      name: selected.displayTitle,
                                                                      role: .child,
                                                                      preselected: text)))
                        }
                    } label: {
                        Text(text)
                            .font(.system(size: 13))
                            .foregroundColor(GuardianTheme.textPurple)
                            .padding(.horizontal, 11)
                            .frame(minHeight: 30)
                            .background(Capsule().fill(Color(hex: "F6F3FC")))   // 原型色，无对应令牌
                    }
                    .accessibilityIdentifier("child.siblingSuggestion.\(text)")
                }
                Spacer()
            }
        }
        .padding(14)
        .background(cardBackground)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("child.siblingCard")
    }

    // MARK: 快捷联系卡（原型 quick-card：guardian 建议语〔吃过啦/注意保暖/记得吃药〕）

    private var quickCard: some View {
        VStack(spacing: 12) {
            HStack {
                Text("快速联系\(selected?.displayTitle ?? "家人")")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                    .accessibilityIdentifier("child.quickTitle")
                Spacer()
                Button {
                    if let selected {
                        router.present(sheet: .greet(GreetContext(userId: selected.userId,
                                                                  name: selected.displayTitle,
                                                                  role: FamilyRole(rawValue: selected.role) ?? .parent)))
                    }
                } label: {
                    Text("发问候")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(GuardianTheme.textPurple)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(Capsule().fill(GuardianTheme.lightPurple))
                }
                .accessibilityIdentifier("child.greetButton")
                Button {
                    if let selected { dial(selected) }
                } label: {
                    Text("打电话")   // 同上：子女端纯文字（child.html:563）
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(Capsule().fill(GuardianTheme.primary))
                }
                .accessibilityIdentifier("child.callButton")
            }
            HStack(spacing: 6) {
                ForEach(["吃过啦", "注意保暖", "记得吃药"], id: \.self) { text in
                    Button {
                        if let selected {
                            router.present(sheet: .greet(GreetContext(userId: selected.userId,
                                                                      name: selected.displayTitle,
                                                                      role: FamilyRole(rawValue: selected.role) ?? .parent,
                                                                      preselected: text)))
                        }
                    } label: {
                        Text(text)
                            .font(.system(size: 13))
                            .foregroundColor(GuardianTheme.textPurple)
                            .padding(.horizontal, 11)
                            .frame(minHeight: 30)
                            .background(Capsule().fill(Color(hex: "F6F3FC")))   // 原型色，无对应令牌
                    }
                    .accessibilityIdentifier("child.suggestion.\(text)")
                }
                Spacer()
            }
        }
        .padding(14)
        .background(cardBackground)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("child.quickCard")
    }

    // MARK: 待响应 SOS 横幅（原型 child.html:965–967 首页口径，R-rt-19：每条待响应一行
    // 「{name}发起了 SOS 求助」+「查看位置 ›」，点开对应详情；与动态页共用 SOSUrgentBanner）

    @ViewBuilder private var urgentBanner: some View {
        if !pendingSosItems.isEmpty {
            SOSUrgentBanner(items: pendingSosItems, router: router, style: .home)
        }
    }

    /// 待响应 SOS 条目（数据源口径不变——R-rt-2 时代的 Task 34 裁定：从 feedModel 的
    /// 条目里按 pendingSosIds 过滤）
    private var pendingSosItems: [FeedItem] {
        guard let feed = feedModel.feed, !feed.pendingSosIds.isEmpty else { return [] }
        let pendingIds = Set(feed.pendingSosIds)
        return feed.items.filter {
            $0.kind == FeedItemKind.sos.rawValue && $0.sosId.map(pendingIds.contains) == true
        }
    }

    // MARK: 今日动态（原型 activity-section：标题 + 查看全部 + 3 条）

    private var feedSection: some View {
        VStack(spacing: 7) {
            HStack {
                Text("今日家庭动态")   // V4.12.5 D 组改名
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                Spacer()
                Button {
                    // 原型 child.html activity-section 的查看全部 = data-view="activity"（切到动态 Tab；
                    // Task 39 动态页已接入，替换 Task 34 的过渡 toast。触发时本视图是首页 Tab 根内容，
                    // homePath 为空，无需先清栈）
                    router.selectedTab = .activity
                } label: {
                    Text("查看全部")
                        .font(.system(size: 13))
                        .foregroundColor(GuardianTheme.textPurple)
                }
                .accessibilityIdentifier("child.feedMore")
            }
            VStack(spacing: 0) {
                let items = sortedFeedItems
                if !items.isEmpty {
                    ForEach(items, id: \.id) { item in
                        feedRow(item)
                    }
                } else if !feedModel.hasLoaded && !LockPolicy.isLocked(.childFeed, status: status) {
                    // 首次加载仍在途：先转圈占位，不闪「暂无家庭动态」空态（12.31 表 row 58）
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 78)
                        .accessibilityIdentifier("child.feedLoading")
                } else {
                    Text(feedModel.loadFailed ? "动态加载失败，下拉重试" : "暂无家庭动态")
                        .font(.system(size: 14))
                        .foregroundColor(Color(hex: "777183"))   // 原型色，无对应令牌
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 78)
                }
            }
            .padding(.horizontal, 14)
            .background(cardBackground)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("child.feedSection")
    }

    /// 动态条目（服务端 text 直接展示；时间 TimeText.feedTime）
    /// 测试反馈（12.29 表 row=46）：按**事件发生时间**（at）倒序——SOS 被响应 / 问候被回复后
    /// updatedAt 会跳到最前，守护页看起来「排序不对」。与服务端 feed.home 同口径（at 倒序）。
    /// 测试反馈（12.28 表 row=55 第 1 条）：只呈现**今日**动态，非今日的一律不出（含 SOS）——
    /// 服务端 feed.home 已同步限定当天，这里按服务器时间兜底再滤一次（旧服务端 / 缓存场景）。
    private var sortedFeedItems: [FeedItem] {
        guard let items = feedModel.feed?.items else { return [] }
        let todayKey = TimeText.dayKey(serverNow)
        let todays = items.filter { TimeText.dayKey($0.at) == todayKey }
        let pending = todays.filter { $0.kind == FeedItemKind.sos.rawValue && $0.sosState == "pending" }
        let rest = todays.filter { !($0.kind == FeedItemKind.sos.rawValue && $0.sosState == "pending") }
            .sorted { $0.at > $1.at }
        return pending + rest
    }

    /// 「今日」判定的基准时间：优先服务端 serverTime（与服务端日界一致），无则本机时钟。
    private var serverNow: Millis {
        feedModel.feed?.serverTime ?? now
    }

    private func feedRow(_ item: FeedItem) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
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
                        // 12.28 表 row=37：「待你回复」用紫链接色（与动态页同口径）
                        // 12.29 表 row=45 第 3 条：SOS「已响应」改灰色——「待响应」保持红，
                        // 已响应降重要度，两者视觉上差别化（与动态页同口径）。
                        Text(state)
                            .font(.system(size: 12.5))
                            .foregroundColor(feedStateColor(item, state: state))
                    }
                    // SOS 行的第三行操作链接（与动态页 ActivityView.rowActionText 同口径）：
                    // 待响应「处理求助」；已响应且有位置「求助位置」——测试反馈 12.28 表 row=55 第 2 条：
                    // 此前守护页只有待响应才有链接，已响应的求助看不到位置弹窗（动态页可以）。
                    // 两者都点开对应 SOS 详情弹层（详情内含位置卡）。
                    if item.kind == FeedItemKind.sos.rawValue, let sosId = item.sosId,
                       let action = sosRowAction(item) {
                        Button {
                            router.presentSOS(sosId: sosId, incoming: false)
                        } label: {
                            Text(action)
                                .font(.system(size: 13))
                                .foregroundColor(GuardianTheme.textPurple)
                                .padding(.top, 2)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("child.sosAction.\(sosId)")
                    }
                }
                Spacer()
                // 测试反馈（12.29 表 row=38）：守护页父母报平安「点击回复无响应」——此前守护页
                // 整行无任何点击动作，只有「待你回复」状态字（紫色看着像链接）。子女端回复
                // 父母的报平安/问候走与父母端同款显式「回复」胶囊按钮（row 15 口径）。
                if let context = replyContext(for: item) {
                    Button {
                        router.present(sheet: .reply(context))
                    } label: {
                        Text("回复")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 30)
                            .background(Capsule().fill(GuardianTheme.textPurple))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("child.reply.\(item.refId)")
                }
            }
            .padding(.vertical, 12)
            if item.id != sortedFeedItems.last?.id {
                Rectangle().fill(Color(hex: "EEE9F4")).frame(height: 1)   // 原型色，无对应令牌
            }
        }
    }

    /// 状态行颜色：SOS 待响应红 / 已响应灰；greet/peace「待你回复」紫；其余灰（row 45 第 3 条）
    private func feedStateColor(_ item: FeedItem, state: String) -> Color {
        if item.kind == FeedItemKind.sos.rawValue {
            return item.sosState == "pending" ? Color(hex: "C23838") : GuardianTheme.textSecondary
        }
        return state == "待你回复" ? GuardianTheme.textPurple : GuardianTheme.textSecondary
    }

    /// SOS 行第三行链接文案（ActivityView.rowActionText 同口径）：待响应「处理求助」；
    /// 非待响应且有位置「求助位置」；否则无链接。
    private func sosRowAction(_ item: FeedItem) -> String? {
        if item.sosState == "pending" { return "处理求助" }
        if item.hasLocation == true { return "求助位置" }
        return nil
    }

    /// 问候/报平安的回复上下文（子女端守护页；口径同 AppContainer.replyEligibility）
    private func replyContext(for item: FeedItem) -> ReplyContext? {
        guard let messageId = item.messageId, item.canReply == true,
              let kind = FeedItemKind(serverKind: item.kind), kind == .greet || kind == .peace
        else { return nil }
        return ReplyContext(messageId: messageId, kind: item.kind,
                            senderName: item.whoName, body: item.body ?? "", templateId: item.templateId)
    }

    /// 一键拨号（DialCenter：无号码 → 无号码弹层；有号码 → 拨号确认弹层；R-rt-10 子女端样式）
    private func dial(_ member: Member) {
        DialCenter.requestCall(memberName: member.displayTitle, phone: member.phone,
                               style: .child, router: router)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
            .fill(GuardianTheme.card)
            .overlay(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                .stroke(GuardianTheme.separator, lineWidth: 1))
    }
}
