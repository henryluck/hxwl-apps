import Capabilities
import Combine
import CoreKit
import GuardianCore
import SwiftUI

/// 父母端守护首页（原型 parent：无底栏；头行（家庭名 + ⚙️ + 头像）+ 成员条 + 联系卡 +
/// SOS 长按 3 秒 + 今日动态（查看全部 → ParentFeedView））。
/// 锁态：联系 / SOS / 今日动态三区块各自遮罩（parent_contact / parent_sos / parent_feed）+ 底部解锁条。
public struct ParentHomeView: View {
    @ObservedObject var router: AppRouter
    private let familyService: FamilyService
    private let entitlement: any EntitlementReading
    /// SOS 发送时的位置（实时业务阶段的 LocationService 注入；nil = 无位置分支；
    /// ts 取定位时刻——服务端记录的「求助时的位置」时间与真实定位一致，Task 41 修复轮订正）
    private let sosLocation: (() -> (lat: Double, lng: Double, acc: Double, ts: Millis)?)?
    private let onInviteTap: () -> Void
    private let onOpenSettings: () -> Void
    private let onOpenProfile: () -> Void

    @StateObject private var feedModel: HomeFeedModel
    @State private var machine = SOSPressMachine()
    @State private var now: Millis = 0
    @State private var sending = false
    /// 发送后的提示行（原型 ph-sos-note 位置；提前松开取消等文案也走这里）
    @State private var sosNote = "按住 3 秒向家人求助，提前松开取消"
    @State private var noteResetTask: Task<Void, Never>?
    /// 联系卡选中成员（默认第一个非本人成员）
    @State private var selectedUserId: Int?
    /// 本手势是否物理按着（Task 34 修复轮 I-2）：状态机 `.sent`/`.idle` 都允许再次 `pressBegan`，
    /// 那是给「新的一次按压」用的——不区分的话，发送成功后手指仍按着时同一次手势的下一次
    /// `onChanged` 微动会被当成新的按压，3 秒后真实重发 SOS。
    @State private var gestureDown = false
    /// SOS 按住计时节拍（0.05s）：只在手势按住期间订阅（审查 M-8——body 内
    /// `Timer.publish(...).autoconnect()` 随每次重渲染重建/重订阅）。
    @State private var holdTimer: AnyCancellable?
    /// 「now」分钟节拍（60s）：视图在屏期间刷新状态胶囊的「N 分钟前更新」，不冻结（审查 M-8）。
    @State private var nowTimer: AnyCancellable?
    /// 首页 15 秒轮询（feed + 成员最新位置；@State 持有，不随重渲染重建）
    @State private var pollTimer: AnyCancellable?
    @Environment(\.scenePhase) private var scenePhase
    /// 退后台门控（轮询 sink 闭包捕获的视图值可能是订阅那一刻的旧值——
    /// 改用 @State 由 `.onChange(of: scenePhase)` 维护，变 `.active` 时立即补刷一次）
    @State private var sceneActive = true
    /// 在途刷新守卫（轮询 / 下拉 / 回前台补刷共用；HomeFeedModel 自身无在途保护——
    /// Task 38 复审 M-7 已登记收尾，视图侧先挡住重入；在途则跳过本拍）
    @State private var refreshing = false

    public init(familyService: FamilyService, entitlement: any EntitlementReading,
                router: AppRouter,
                sosLocation: (() -> (lat: Double, lng: Double, acc: Double, ts: Millis)?)?,
                onInviteTap: @escaping () -> Void,
                onOpenSettings: @escaping () -> Void,
                onOpenProfile: @escaping () -> Void) {
        self.familyService = familyService
        self.entitlement = entitlement
        self.router = router
        self.sosLocation = sosLocation
        self.onInviteTap = onInviteTap
        self.onOpenSettings = onOpenSettings
        self.onOpenProfile = onOpenProfile
        _feedModel = StateObject(wrappedValue: HomeFeedModel(familyService: familyService,
                                                             entitlement: entitlement))
    }

    private var snapshot: FamilySnapshot? { familyService.snapshot }
    private var status: SubscriptionStatus { entitlement.status }

    /// 底部解锁条显隐（R-48-6）：仅未订阅 / 过期显示（与 ChildHomeView 同口径——
    /// 经 LockPolicy 判定。修复前实现写成 `!LockPolicy.isLocked(...)` 条件反了，
    /// 已订阅反而渲染一条文案为空的紫色胶囊；宿主测试 Task48BVisualHostTests 锚定）。
    static func showsBottomUnlockBar(_ status: SubscriptionStatus) -> Bool {
        LockPolicy.isLocked(.parentContact, status: status)
    }
    private var otherMembers: [Member] {
        snapshot?.members.filter { !$0.isSelf } ?? []
    }
    private var selected: Member? {
        otherMembers.first(where: { $0.userId == selectedUserId }) ?? otherMembers.first
    }

    /// 一次刷新（轮询节拍 / 回前台补刷 / 下拉共用）：成员最新位置（sessionBootstrap）
    /// + feed 刷新 + `now` 老化。在途未完成则跳过本拍；取消不计失败（HomeFeedModel 内部口径）。
    /// 测试反馈（12.29 表 row=52）：父母端首页今日动态改**全量**（refreshAll，limit 100）、
    /// 时间倒序、不再有「查看全部」——此前 limit 3 + 「查看全部」按钮，老人要多点一步。
    private func refreshHome() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        now = Int64(Date().timeIntervalSince1970 * 1000)
        await familyService.sessionBootstrap()
        await feedModel.refreshAll()
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                header
                slotRow
                LockBlockView(lock: .parentContact, status: status, role: .parent,
                              onTap: { router.presentPaywall(source: .block(.parentContact)) }) {
                    contactCard
                }
                LockBlockView(lock: .parentSOS, status: status, role: .parent,
                              onTap: { router.presentPaywall(source: .block(.parentSOS)) }) {
                    sosSection
                }
                LockBlockView(lock: .parentFeed, status: status, role: .parent,
                              onTap: { router.presentPaywall(source: .block(.parentFeed)) }) {
                    feedSection
                }
            }
            .padding(.horizontal, GuardianTheme.hMargin)
            .padding(.top, 4)
            .padding(.bottom, 20)
        }
        .background(GuardianTheme.background.ignoresSafeArea())
        // 简报裁定「刷新失败展示失败态文案并允许重试」：失败态文案见 feedList，重试走下拉刷新
        .refreshable { await refreshHome() }
        .safeAreaInset(edge: .bottom) {
            // 底部解锁条显隐经 LockPolicy（审查 M-2：页面不自判订阅态；R-48-6 显隐口径）。
            // 勿改条件方向：这里是「isLocked = 显示解锁条」（未订阅/过期才显示），
            // 与 ChildHomeView 同口径；测试 Task48BVisualHostTests 只锚定 helper 本身。
            if Self.showsBottomUnlockBar(status) {
                BottomUnlockBar(status: status) {
                    router.presentPaywall(source: .bottomCta)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("parent.root")
        .task {
            if selectedUserId == nil { selectedUserId = otherMembers.first?.userId }
            await refreshHome()
        }
        // 「now」分钟节拍：状态胶囊的「N 分钟前更新」随在屏时间推进，不冻结（审查 M-8；
        // Task 38 的 15 秒位置轮询落地后会顺带带动刷新，本条先保证独立不冻结）。
        .onAppear {
            nowTimer = Timer.publish(every: 60, on: .main, in: .common).autoconnect().sink { _ in
                now = Int64(Date().timeIntervalSince1970 * 1000)
            }
            pollTimer?.cancel()
            pollTimer = Timer.publish(every: 15, on: .main, in: .common).autoconnect().sink { _ in
                guard sceneActive else { return }   // 退后台暂停（spec §5.7）
                Task { await refreshHome() }
            }
        }
        .onDisappear {
            nowTimer?.cancel()
            nowTimer = nil
            pollTimer?.cancel()
            pollTimer = nil
            stopHoldTimer()
            // Task 34 复审 Minor A（fail-safe）：按压中视图被移出层级且 onEnded 未回调时，
            // gestureDown 卡在 true 会让按钮对后续按压失联——离开层级即重置，不会误发
            //（真发送的 fireSOS 只在 pressEnded/tick 满 3 秒时触发）。
            gestureDown = false
            machine = SOSPressMachine()
        }
        .onChange(of: scenePhase) { phase in
            sceneActive = phase == .active
            if phase == .active {
                Task { await refreshHome() }   // 回前台立即刷新（spec §5.7）
            }
        }
        // V4.12.2：点通知直达原消息（M01–M06）→ 按 messageId 拉候选与原消息快照并打开回复弹层
        // 测试反馈（12.22 表 row=24）：SOS 响应 / 解决后立即刷新（不等 15 秒轮询）
        .onChange(of: router.sosStateVersion) { _ in
            Task { await refreshHome() }
        }
        // 测试反馈（12.25 表 row=29）：回复 / 发出消息后立即刷新——否则卡片仍显示
        // 「待回复」，再点发现候选为空（服务端已回复），表现为「有时能回复有时不能」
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
    }

    // MARK: 头行（原型 ce-title-row：家庭名 + ⚙️ 家庭设置 + 头像 我的）

    private var header: some View {
        HStack {
            Text(snapshot?.family.name ?? "家庭")
                .font(.system(size: 25, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
                .accessibilityIdentifier("parent.familyName")
            Spacer()
            Button(action: onOpenSettings) {
                // 测试反馈（12.22 表 row=13）：设置图标不对——此前用 SF gearshape，与等待页 /
                // 原型的线稿齿轮（IconGearOutline，.v4-top-gear 38pt 白底圆 + 描边）不一致，统一。
                IconAsset("IconGearOutline", size: 20)
                    .foregroundColor(GuardianTheme.textPurple)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(GuardianTheme.card))
                    .overlay(Circle().stroke(GuardianTheme.separator, lineWidth: 1))
            }
            .accessibilityIdentifier("parent.settingsButton")
            .accessibilityLabel("家庭设置")
            Button(action: onOpenProfile) {
                MemberAvatar(name: snapshot?.me.displayTitle ?? "家人", role: .parent, diameter: 34,
                             seed: snapshot?.me.id,
                             avatarURL: familyService.avatarURL(snapshot?.me.avatarUrl ?? ""), avatarId: snapshot?.me.avatarId, placeholderSlot: snapshot?.me.placeholderSlot ?? 0)
            }
            .accessibilityIdentifier("parent.profileButton")
            .accessibilityLabel("\(snapshot?.me.displayTitle ?? "家人")，进入我的")
        }
        .padding(.vertical, 6)
    }

    /// 成员条（原型 ph-chip 成员 chips + 「邀请」chip）。
    /// 测试反馈（12.22 表 row=20）：家庭成员不应出现「我」——原型 `const list=otherMembers.map(m=>m.id)`
    /// 只列其他成员；此前含本人 chip 且能被选中（联系卡显示自己）是错的。
    private var slotRow: some View {
        HStack(spacing: 6) {
            ForEach(otherMembers, id: \.userId) { member in
                Button {
                    selectedUserId = member.userId
                } label: {
                    HStack(spacing: 6) {
                        MemberAvatar(name: member.displayTitle,
                                     role: FamilyRole(rawValue: member.role) ?? .parent, diameter: 24,
                                     seed: member.userId,
                                     avatarURL: familyService.avatarURL(member.avatarUrl), avatarId: member.avatarId, placeholderSlot: member.placeholderSlot ?? 0)
                        Text(member.displayTitle)
                            .font(.system(size: 14, weight: selected?.userId == member.userId ? .medium : .regular))
                    }
                    .padding(.leading, 4)
                    .padding(.trailing, 11)
                    .frame(minHeight: 32)
                    .foregroundColor(selected?.userId == member.userId ? .white : GuardianTheme.textPrimary)
                    .background(
                        Capsule().fill(selected?.userId == member.userId ? GuardianTheme.primary : GuardianTheme.card)
                            .overlay(Capsule().stroke(GuardianTheme.separator, lineWidth: 1))
                    )
                }
                .accessibilityIdentifier("parent.chip.\(member.userId)")
            }
            if FamilyCapacity.canShowInvite(isOwner: snapshot?.family.isOwner ?? false,
                                            memberCount: snapshot?.family.memberCount ?? 1) {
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
                .accessibilityIdentifier("parent.inviteChip")
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: 联系卡（原型 ph-contact：随时联系家人，报声平安 + 报平安 / 打电话）

    private var contactCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 15) {
                // 头像角色按选中成员取（审查 M-10：联系卡可选中子女成员，不用写死父母色）
                MemberAvatar(name: selected?.displayTitle ?? "家人",
                             role: FamilyRole(rawValue: selected?.role ?? "") ?? .parent,
                             diameter: 64, seed: selected?.userId,
                             avatarURL: familyService.avatarURL(selected?.avatarUrl ?? ""), avatarId: selected?.avatarId, placeholderSlot: selected?.placeholderSlot ?? 0)
                VStack(alignment: .leading, spacing: 4) {
                    Text(selected?.displayTitle ?? "家人")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundColor(GuardianTheme.textPrimary)
                        .accessibilityIdentifier("parent.contactName")
                    Text("随时联系家人，报声平安")
                        .font(.system(size: 14))
                        .foregroundColor(GuardianTheme.textSecondary)
                }
                Spacer()
            }
            HStack(spacing: 10) {
                Button {
                    if let selected {
                        router.present(sheet: .peace(PeaceContext(userId: selected.userId,
                                                                  name: selected.displayTitle,
                                                                  role: FamilyRole(rawValue: selected.role) ?? .child)))
                    }
                } label: {
                    Text("报平安")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(GuardianTheme.textPurple)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .background(Capsule().fill(GuardianTheme.lightPurple))
                        .overlay(Capsule().stroke(Color(hex: "D6CBEA"), lineWidth: 1))   // 原型色，无对应令牌
                }
                .accessibilityIdentifier("parent.greetButton")
                Button {
                    if let selected { dial(selected) }
                } label: {
                    Label("打电话", systemImage: "phone.fill")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .background(Capsule().fill(GuardianTheme.primary))
                }
                .accessibilityIdentifier("parent.callButton")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("parent.contactCard")
    }

    // MARK: SOS（原型 pe-sos：紧急求助 + 长按按钮 + 提示行）

    /// SOS 分区（原型 pe-sos / 审核稿 14：「紧急求助」标题在暖色卡片**外**的页面背景上，
    /// 卡片从标题下方开始——R-48-6 差异 1）
    private var sosSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("紧急求助")
                .font(.system(size: 18, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
            VStack(spacing: 11) {
                sosButton
                Text(sosNote)
                    .font(.system(size: 13))
                    .foregroundColor(machine.isHolding ? Color(hex: "A53636") : GuardianTheme.textSecondary)   // 原型色，无对应令牌
                    .accessibilityIdentifier("parent.sosNote")
            }
            .frame(maxWidth: .infinity)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                    .fill(Color(hex: "FFFBFB"))   // 原型色，无对应令牌
                    .overlay(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                        .stroke(Color(hex: "F2D4D4"), lineWidth: 1))   // 原型色，无对应令牌
            )
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("parent.sosCard")
    }

    /// SOS 长按按钮（原型 ph-sos-button：外环进度 conic-gradient 的 SwiftUI 对应 = 圆环 trim；
    /// 按住中首位数字 = remainingSeconds，副字「秒」。
    /// 尺寸与描边按原型 `.ph-sos-button`（family.html:903）：总径 clamp(76,12dvh,102)px
    /// = 101.3px/475 屏宽 = 21.3%，`border: 5px solid #FCE7E7` 在总径**内**（border-box）
    /// → 375pt 屏换算总径 80pt、红部 72pt（r2 R2-1：改前红部 92pt = 24.5% 偏大 28%）。
    /// 长按进度环叠在浅粉描边区（静止时不显示、按住时红色进度扫过描边带）。
    /// 触控区域不小于改前：视觉 80pt 外圈再扩 11pt 命中区（102pt = 改前视觉径）。
    private var sosButton: some View {
        ZStack {
            Circle()
                .fill(Color(hex: "FCE7E7"))   // 原型浅粉描边底（红部外露 4pt 环带）
                .frame(width: 80, height: 80)
            Circle()
                .trim(from: 0, to: machine.progress)
                .stroke(GuardianTheme.sosRed, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: 80, height: 80)
            Circle()
                .fill(GuardianTheme.sosRed)
                .frame(width: 72, height: 72)
            VStack(spacing: 1) {
                Text(machine.isHolding ? "\(machine.remainingSeconds)" : "SOS")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundColor(.white)
                Text(machine.isHolding ? "秒" : "求助")
                    .font(.system(size: 14))
                    .foregroundColor(.white)
            }
        }
        .frame(width: 80, height: 80)
        .contentShape(Circle())
        .padding(11)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    // 一次物理按压只武装一次（Task 34 修复轮 I-2）：发送成功后状态机已是
                    // `.sent`（isHolding == false），不设 gestureDown 时同一手势的下一次
                    // onChanged 微动会被当成新的一次按压 → 重新武装 → 3 秒后真实重发 SOS。
                    // SOSPressMachine 允许从 .sent/.idle 再次 pressBegan 是给「新的一次按压」
                    // 用的（松手后重新按下），不是给同一次手势。
                    guard !gestureDown else { return }
                    gestureDown = true
                    handlePressChange(true)
                }
                .onEnded { _ in
                    gestureDown = false
                    handlePressChange(false)
                }
        )
        .accessibilityIdentifier("parent.sosButton")
        .accessibilityLabel("长按 3 秒发出 SOS 求助")
    }

    /// 长按状态迁移（原型 beginHold/stopHold/releaseHold：按住中提示「继续按住，松开取消」；
    /// 提前松开「已取消，未发送求助」；满 3 秒由 tick 转 firing 后发送）。
    /// 锁态经 LockPolicy（审查 M-2：页面不自判订阅态）。
    private func handlePressChange(_ pressing: Bool) {
        guard !LockPolicy.isLocked(.parentSOS, status: status), !sending else { return }
        let nowMillis = Int64(Date().timeIntervalSince1970 * 1000)
        if pressing {
            machine.pressBegan(atMillis: nowMillis)
            sosNote = "继续按住，松开取消"
            startHoldTimer()
        } else {
            stopHoldTimer()
            // 「已取消」只在取消了一次已武装的按压时提示（wasPressing）：发送失败后状态机
            // 已被重置为 .idle，此时抬手不能再把具体错误提示覆盖成「已取消，未发送求助」
            // （修复轮第 1 项顺带核对：发送进行中抬手/再按的路径）。
            let wasPressing = machine.isHolding
            let fired = machine.pressEnded(atMillis: nowMillis)
            if !fired, wasPressing {
                sosNote = "已取消，未发送求助"
                scheduleNoteReset()
            }
            if fired {
                Task { await fireSOS() }
            }
        }
    }

    /// 按住计时节拍（0.05s）：手势按住期间订阅，松开/状态机离开按压态即取消（审查 M-8）。
    private func startHoldTimer() {
        holdTimer?.cancel()
        holdTimer = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect().sink { _ in
            guard machine.isHolding else {
                stopHoldTimer()   // 已转 firing/sent/idle（tick 满 3 秒或取消），节拍即停
                return
            }
            now = Int64(Date().timeIntervalSince1970 * 1000)
            if machine.tick(atMillis: now) {
                Task { await fireSOS() }
            }
        }
    }

    private func stopHoldTimer() {
        holdTimer?.cancel()
        holdTimer = nil
    }

    /// 发送 SOS（位置闭包 nil → 不带坐标；成功 toast 自拟「已发送求助」；失败展示服务端文案）
    private func fireSOS() async {
        guard !sending, machine.phase == .firing else { return }
        sending = true
        defer { sending = false }
        let location = sosLocation?()
        do {
            _ = try await familyService.sendSOS(
                lat: location?.lat, lng: location?.lng, acc: location?.acc,
                // ts = 定位时刻（修复轮订正）；无定位时无时刻可指，沿用发送时刻兜底
                ts: location?.ts ?? Int64(Date().timeIntervalSince1970 * 1000))
            machine.markSent()
            sosNote = "已发送求助"   // 自拟（原型「已模拟发送…」为审核文案，不实现）
        } catch let error as APIError {
            machine = SOSPressMachine()
            sosNote = error.message
        } catch {
            machine = SOSPressMachine()
            sosNote = "网络不给力，请稍后重试"   // 自拟
        }
        scheduleNoteReset()
    }

    /// 1.8 秒后恢复默认提示行（原型 restoreNote 1800ms 口径）。恢复条件用「物理手指已抬」
    ///（!gestureDown）而非状态机——发送失败但手指仍按着时，错误文案不被 1.8 秒后的
    /// 默认提示覆盖；抬手后 gestureDown = false，已在途的任务到点恢复默认提示。
    private func scheduleNoteReset() {
        noteResetTask?.cancel()
        noteResetTask = Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if !Task.isCancelled, !gestureDown {
                sosNote = "按住 3 秒向家人求助，提前松开取消"
            }
        }
    }

    // MARK: 今日动态（原型 pe-feed-section：标题 + 查看全部 → ParentFeedView）

    /// 今日动态（测试反馈 12.29 表 row=52）：父母端首页展示**完整**当天动态、时间倒序、
    /// 不再有「查看全部」按钮——首页直接就是全部，老人不用再点一层。
    private var feedSection: some View {
        VStack(spacing: 7) {
            HStack {
                Text("今日家庭动态")   // V4.12.5 D 组改名
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                Spacer()
            }
            feedList
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("parent.feedSection")
    }

    /// 动态列表（空态「暂无家庭动态，家人加入后将同步显示」；失败态自拟 + 下拉重试）。
    /// row=52：待响应 SOS 仍置顶（FeedMerge.home 口径），其余按 updatedAt 倒序。
    var feedList: some View {
        VStack(spacing: 0) {
            let items = sortedFeedItems
            if !items.isEmpty {
                ForEach(items, id: \.id) { item in
                    feedRow(item)
                }
            } else if !feedModel.hasLoaded && !LockPolicy.isLocked(.parentFeed, status: status) {
                // 首次加载仍在途：先转圈占位，不闪「暂无家庭动态」空态（12.31 表 row 58）
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 78)
                    .accessibilityIdentifier("parent.feedLoading")
            } else {
                Text(feedModel.loadFailed ? "动态加载失败，下拉重试" : "暂无家庭动态，家人加入后将同步显示")
                    .font(.system(size: 14))
                    .foregroundColor(Color(hex: "777183"))   // 原型色，无对应令牌
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 78)
            }
        }
        .padding(.horizontal, 14)
        .background(cardBackground)
    }

    private func feedRow(_ item: FeedItem) -> some View {
        VStack(spacing: 0) {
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
                                             ? Color(hex: "C23838") : GuardianTheme.textSecondary)   // 原型色，无对应令牌
                    }
                }
                Spacer()
                // 测试反馈 12.23 row=15：父母端收到问候/报平安等待回复时给显式「回复」按钮
                //（此前整行不可点，老人找不到回复入口）
                if let context = replyContext(for: item) {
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
                    .accessibilityIdentifier("parent.reply.\(item.refId)")
                }
            }
            .padding(.vertical, 12)
            if item.id != sortedFeedItems.last?.id {
                Rectangle().fill(Color(hex: "EEE9F4")).frame(height: 1)   // 原型色，无对应令牌
            }
        }
    }

    /// 展示顺序：待响应 SOS 置顶，其余按事件发生时间 at 倒序（row=52「按照时间倒叙排列」；与 ChildHomeView / 服务端 feed.home 同口径）
    private var sortedFeedItems: [FeedItem] {
        guard let items = feedModel.feed?.items else { return [] }
        let pending = items.filter { $0.kind == FeedItemKind.sos.rawValue && $0.sosState == "pending" }
        let rest = items.filter { !($0.kind == FeedItemKind.sos.rawValue && $0.sosState == "pending") }
            .sorted { $0.at > $1.at }
        return pending + rest
    }

    /// 问候/报平安的回复上下文（查看者是收件人且未回复 → canReply；口径同
    /// AppContainer.replyEligibility / MessageReplyRule）
    private func replyContext(for item: FeedItem) -> ReplyContext? {
        // V4.12.2：久未出门关怀消息（父母端收到、未回复）也走回复弹层，候选按关怀模板 C01
        if item.kind == FeedItemKind.inactivity.rawValue, item.canReplyCare == true,
           let careId = item.careMessageId {
            return ReplyContext(messageId: careId, kind: "greet", senderName: "家庭",
                                body: item.careBody ?? "", templateId: nil)
        }
        guard let messageId = item.messageId, item.canReply == true,
              let kind = FeedItemKind(serverKind: item.kind), kind == .greet || kind == .peace
        else { return nil }
        return ReplyContext(messageId: messageId, kind: item.kind,
                            senderName: item.whoName, body: item.body ?? "", templateId: item.templateId)
    }

    /// 一键拨号（DialCenter：无号码 → 无号码弹层；有号码 → 拨号确认弹层；R-rt-10 父母端样式）
    private func dial(_ member: Member) {
        DialCenter.requestCall(memberName: member.displayTitle, phone: member.phone,
                               style: .parent, router: router)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
            .fill(GuardianTheme.card)
            .overlay(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                .stroke(GuardianTheme.separator, lineWidth: 1))
    }
}
