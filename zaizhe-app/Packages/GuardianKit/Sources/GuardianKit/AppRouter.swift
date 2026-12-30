import Combine
import GuardianCore
import SwiftUI

/// 底部 Tab（子女端三 Tab；父母端无底栏——父母端首页是独立页，不占 Tab）。
public enum AppTab: Int, CaseIterable, Equatable {
    case home, activity, profile
}

/// 弹层登记（Task 33 续加 `qrScan`）。
/// 不加 Equatable（跨计划裁定）：`appleLogin(AppleLoginContext)` 载荷带闭包；
/// 本计划对它只用 `if case` / `!= nil` 判断，呈现用 isPresented Binding。
public enum AppSheet {
    /// 登录弹层（Task 29 AppleLoginSheet）
    case appleLogin(AppleLoginContext)
    /// 协议入口（Task 28 既有；占位页在 RootView）
    case legal(LegalKind)
    /// 邀请面板（Task 32；数据由呈现方从 SessionStore.snapshot 读）
    case invitePanel
    /// 扫码弹层（Task 33；载荷带解码回调，无法合成 Equatable，沿用 if case 判定）
    case qrScan(JoinScanContext)
    /// 父母定位两步授权预说明弹层（Task 37；载荷是纯值，可 Equatable）
    case locationExplain(ParentLocationAuthStep)
    /// SOS 求助详情弹层（Task 39 落 case 与占位内容，Task 41 替换为 SOSDetailView）
    case sosDetail(sosId: Int, incoming: Bool)
    /// 统计口径弹层（Task 39）
    case statsInfo
    /// 查看地点小地图卡（Task 39）
    case placeCard(PlaceCardContext)
    /// 发问候弹层（Task 40）
    case greet(GreetContext)
    /// 报平安弹层（Task 40）
    case peace(PeaceContext)
    /// 回复弹层（Task 40）
    case reply(ReplyContext)
    /// 拨号确认弹层（Task 40）
    case dial(DialContext)
    /// 无号码提示弹层（Task 40）
    case noPhone(NoPhoneContext)
    /// 「待响应求助」选择器（Task 41；多条待响应时经 AppRouter 呈现——R-fam-17 单呈现，
    /// 页面不再挂本地 .sheet；载荷是纯值行数组）
    case sosPick([SOSPickRow])

    // MARK: - 收尾 Task 43：我的页四个正式弹层

    /// 会员权益（已订阅态点「会员权益」；未订阅/过期仍由 ProfileView 直拉订阅页）
    case memberBenefits
    /// 订阅管理（已订阅态：当前套餐 + 系统订阅管理入口）
    case subscriptionManage
    /// 客服反馈（表单提交 /api/v1/support/feedback）
    case feedback
    /// 关于在这儿吗（图标 / 应用名 / 安装版本 / 产品介绍；V4.12.2）
    case about
}

/// 家庭流程页（未加入家庭阶段的主内容；Task 33 增 `joined`）。
public enum FamilyFlowStage: Equatable {
    /// 选身份（kind 区分创建/加入版式；加入版式的码在 `pendingJoinCode`）
    case rolePicker(kind: FamilyFlowKind)
    /// 输入邀请码（Task 31 先放占位页，Task 33 换 `JoinCodeView`）
    case joinCode
    /// 建家成功与邀请页（Task 32）
    case createdInvite
    /// 欢迎加入页（Task 33）
    case joined
}

/// Tab + 各 Tab 的 NavigationStack 路径 + 弹层 + 订阅页路由（Task 26）。
/// 订阅页呈现契约（§9）：presentPaywall 存来源，RootView 用 AppContainer.paywallContent
/// 全屏呈现；finishPaywall 经 PaywallContinuation 派发 PostPaywallAction。
@MainActor
public final class AppRouter: ObservableObject {
    @Published public var selectedTab: AppTab = .home
    @Published public var homePath = NavigationPath()
    @Published public var activityPath = NavigationPath()
    @Published public var profilePath = NavigationPath()
    @Published public var presentedSheet: AppSheet?
    @Published public var presentedPaywall: PaywallSource?
    /// 呈现在屏标志（Task 32 修复轮 R-fam-16 时序门）：由 RootView 在呈现内容根节点的
    /// `onAppear` 置 true、呈现修饰符的 `onDismiss` 置 false。标志只在「已出现且未
    /// Dismiss」之间为 true——呈现从未发生时不会粘滞；SwiftUI 在「A 正在关闭的同一
    /// 事务里呈现 B」时不可靠（iOS 16 常见 `Attempt to present … while a presentation
    /// is in progress`，B 不出现而状态停在 true），时序门让后到的呈现自动延后到
    /// 在屏呈现的 `onDismiss` 之后。各任务不得自己加延迟绕行。
    @Published public private(set) var sheetOnScreen = false
    @Published public private(set) var paywallOnScreen = false
    /// 轻提示条文案（4 秒自动消失；RootView 渲染）
    @Published public var toast: String?
    /// 轻提示条（标题+正文+关闭；4 秒自动消失——渲染与计时在 RootView overlay）
    @Published public var notice: NoticeContext?

    // MARK: - 家庭流程路由（Task 31）

    /// 家庭流程页（未加入家庭阶段的主内容；Task 32 增 `createdInvite`、Task 33 增 `joined`）
    @Published public var familyFlow: FamilyFlowStage?
    /// 待处理邀请码：深链预填 / 查码通过后携带 / 订阅续接 `showRolePicker(code:)` 的码
    @Published public var pendingJoinCode: String?
    /// 待加入家庭的名称（Task 31 审查 Minor-1：查码结果随码保存——用户此时尚未入家，
    /// 会话快照恒为 nil；加入版式顶栏语境与登录弹层文案读这里，不读会话快照）
    @Published public var pendingJoinFamilyName: String?
    /// 订阅续接 finishJoin(role:code:) 的落地角色（加入版式页观察到非 nil 即自动续接加入）
    @Published public var pendingAutoJoinRole: FamilyRole?
    /// 订阅门续接时暂存的头像分类（V4.12.2）：加入版式选卡后订阅门打开前保存，
    /// 续接 join 时取出；流程退出时清空。
    @Published public var pendingAutoJoinGroup: RolePickerCopy.AvatarGroup?
    /// join 结果提示的暂存（Task 33 修复轮 M-4）：`perform` 的 `.finishJoin` 分支不再立即
    /// 弹「订阅成功，已加入家庭」——购买成功 ≠ 加入成功，join 失败（9026 等）时先弹成功
    /// 文案再弹错误 toast 是矛盾的。文案仍由 `PaywallContinuation` 给出（R-iOS-24：路由是
    /// 成功提示的归属），暂存在此，`UnjoinedFlowModel.performJoin` 成功后经
    /// `takePendingJoinToast()` 取出提示；失败或续接被丢弃时取出即弃。
    @Published public private(set) var pendingJoinToast: String?
    /// 扫码弹层上下文工厂（RootView 装配；订阅续接 openScanner 经它构造含回调的上下文）
    public var scanContextProvider: (() -> JoinScanContext)?

    /// 进入加入流程（guest「扫码或输入邀请码加入家庭」与深链共用）
    public func openJoinFlow(prefill: String?) {
        pendingJoinCode = prefill
        familyFlow = .joinCode
    }

    /// 流程结束：回未加入家庭首页（已加入时由根视图按角色选首页）
    public func exitFamilyFlow() {
        familyFlow = nil
        pendingJoinCode = nil
        pendingJoinFamilyName = nil
        _ = takePendingJoinToast()   // M-4：流程退出时未消费的 join 提示一并丢弃
    }

    /// 取出并清空暂存的 join 结果提示（M-4；取出即清，保证一次购买续接只提示一次）
    public func takePendingJoinToast() -> String? {
        defer { pendingJoinToast = nil }
        return pendingJoinToast
    }

    /// 订阅续接：进加入版式选身份（码为购买前已核对的码；spec §5.4「输入邀请码后 → 选身份」）
    public func showRolePicker(code: String) {
        pendingJoinCode = code
        familyFlow = .rolePicker(kind: .join)
    }

    /// 订阅续接：打开扫码弹层（spec §5.4「扫码入口 → 打开扫码」；工厂缺失时回输入邀请码页兜底）
    public func openScannerViaPaywall() {
        if familyFlow == nil { familyFlow = .joinCode }
        if let provider = scanContextProvider {
            present(sheet: .qrScan(provider()))
        } else {
            familyFlow = .joinCode
        }
    }

    /// 打开邀请面板（已订阅前提由调用方 `inviteTapped(origin:)` 把门；此处仅呈现）
    public func openInvitePanel() {
        present(sheet: .invitePanel)
    }

    /// 订阅页结局回传（AppContainer 装配后接线 → BootFlow.dispatch(.paywallClosed(outcome))）。
    public var onPaywallFinished: (PaywallOutcome) -> Void = { _ in }

    public init() {}

    // MARK: 呈现时序门（Task 32 修复轮 R-fam-16；RootView 在呈现回调里维护）

    public func sheetDidAppear() { sheetOnScreen = true }
    public func sheetDidDismiss() { sheetOnScreen = false }
    public func paywallDidAppear() { paywallOnScreen = true }
    public func paywallDidDismiss() { paywallOnScreen = false }

    /// 拉起订阅页。订阅页是全屏呈现，不能叠在在屏 sheet 上（iOS 不允许同呈现者叠加）——
    /// 先把在屏 sheet 置 nil（其 `onDismiss` → `sheetDidDismiss()` 后，RootView 的时序门
    /// binding 自然放行订阅页呈现）。
    public func presentPaywall(source: PaywallSource) {
        if presentedSheet != nil { presentedSheet = nil }
        presentedPaywall = source
    }

    /// 订阅页宿主回调（购买成功或关闭都经这里）。
    public func finishPaywall(outcome: PaywallOutcome) {
        guard let source = presentedPaywall else { return }
        presentedPaywall = nil
        onPaywallFinished(outcome)
        perform(PaywallContinuation.action(for: source, outcome: outcome), outcome: outcome)
    }

    public func present(sheet: AppSheet) { presentedSheet = sheet }
    public func dismissSheet() { presentedSheet = nil }

    public func showToast(_ text: String) { toast = text }

    /// 轻提示条序号（Task 42）：重发时递增，让相同文案的 NoticeContext 可区分——
    /// RootView 的 `.task(id: notice)` 按值重启 4 秒计时（重发重置计时）。
    private var noticeSeq = 0

    /// 轻提示条入口（push 前台呈现 / 加入差分共用；Task 42 接线）
    public func showNotice(title: String, message: String) {
        noticeSeq += 1
        notice = NoticeContext(title: title, message: message, seq: noticeSeq)
    }

    /// V4.12.2 通知分级：普通互动的**底栏**轻提示（P2：问候 / 报平安 / 回复 / 到离家 /
    /// 新成员）。与顶部横幅 `notice`（P1 重要事件）区分；4 秒自动消失（RootView 渲染）。
    @Published public var interactionToast: NoticeContext?

    /// 底栏轻提示入口（V4.12.2 通知矩阵 P2 级；推送前台呈现）
    public func showInteractionToast(title: String, message: String) {
        noticeSeq += 1
        interactionToast = NoticeContext(title: title, message: message, seq: noticeSeq)
    }

    /// 父母端「定位未开启」提醒（测试反馈 12.29 表 row=51 第 2 条）：父母进 App 时若定位
    /// 权限未开（拒绝/受限/从未询问且已走过预说明），弹系统 alert 提醒去设置开启——
    /// 不再是系统授权框（R-rt-15：declined 后不重弹系统授权框），只是普通 alert + 跳设置。
    /// RootView 用 `.alert` 呈现；协调器每次会话（冷启动后首次回前台）触发一次。
    @Published public var locationPermissionReminder: String?

    /// 触发「定位未开启」提醒（LocationPermissionCoordinator 调用；非父母 / 已授权不触发）
    public func showLocationPermissionReminder(_ text: String) {
        locationPermissionReminder = text
    }

    /// 点通知直达原事件的待打开消息 ID（V4.12.2：M01–M06 点开原问候 → 回复弹层）。
    /// 首页/动态页观察到非 nil 即拉取该消息并打开回复弹层，随后清空。
    @Published public var pendingOpenMessageId: Int?

    /// SOS 状态变更信号（测试反馈 12.22 表 row=24）：响应 / 解决后递增，首页与动态页
    /// 观察到变化立即刷新 feed（待响应横幅与卡片状态即时翻转，不等 15 秒轮询）。
    @Published public private(set) var sosStateVersion: Int = 0

    /// 通知首页 / 动态页：SOS 状态已变更，请立即刷新
    public func notifySOSStateChanged() { sosStateVersion += 1 }

    /// 消息状态变更信号（测试反馈 12.25 表 row=29 / 12.22 表 row=24）：回复成功后递增，
    /// 首页与动态页观察到变化立即刷新 feed——否则卡片仍显示「待回复」，用户再点发现
    /// 候选为空回复不了（服务端其实已回复），表现为「有时能回复有时不能」。
    @Published public private(set) var messageStateVersion: Int = 0

    /// 通知首页 / 动态页：消息回复状态已变更，请立即刷新
    public func notifyMessageStateChanged() { messageStateVersion += 1 }

    /// 家庭成员关系变更信号（V4.12.5 L 组 L03 / L06 / L07）：移出成员 / 退出 / 删除家庭 / 加入后递增。
    /// 带缓存的页面（轨迹、动态）观察到变化即校验所属家庭，不在本家庭 → 清缓存退出，
    /// 原家庭的定位 / 行程 / 动态立即不可读，迟到响应不得写入新家庭。
    @Published public private(set) var familyStateVersion: Int = 0

    /// 通知：家庭成员关系已变更（移出 / 删除 / 加入），持有家庭缓存的数据页请重新校验
    public func notifyFamilyStateChanged() { familyStateVersion += 1 }

    // MARK: - SOS 全屏警示层与续接（Task 41；R-rt-7 / R-rt-11）

    /// 前台 SOS 全屏警示层上下文（sosId + 推送 alert 里的发起人名；Task 42 的前台呈现填充）
    @Published public var sosAlert: SOSAlertContext?

    /// 警示层上下文（Equatable 纯值；发起人显示名取推送 alert 原文，空则回退「家人」）
    public struct SOSAlertContext: Equatable {
        public let sosId: Int
        public let senderName: String
        /// 发起人头像绝对 URL（sos/get 查到后覆盖；推送阶段为 nil 用默认插画）
        public let senderAvatarURL: URL?
        /// 发起人系统头像（V4.12.2）：avatarId / 文字占位序号（sos/get 查到后覆盖）
        public let senderAvatarId: String?
        public let senderPlaceholderSlot: Int
        public init(sosId: Int, senderName: String, senderAvatarURL: URL? = nil,
                    senderAvatarId: String? = nil, senderPlaceholderSlot: Int = 0) {
            self.sosId = sosId
            self.senderName = senderName
            self.senderAvatarURL = senderAvatarURL
            self.senderAvatarId = senderAvatarId
            self.senderPlaceholderSlot = senderPlaceholderSlot
        }
    }

    /// 警示层关闭来由（R-rt-11）：later/handle 关闭不回弹；call 关闭后在拨号弹层关闭
    /// 且求助仍待响应时重新登记呈现（原型 family.html:2138 closeSheet 的 returnSheetToSos）
    public enum SOSAlertDismissReason {
        case later, handle, call
    }

    /// 警示层在屏标志（R-rt-11 第三标志，与 R-fam-16 的 sheetOnScreen/paywallOnScreen 同款）：
    /// RootView 的 `.sheet` binding 受 `!sosAlertOnScreen` 门控、本层 binding 受
    /// `!sheetOnScreen` 门控——警示层在屏时到达的 sheet 请求自动延后到层关闭之后
    @Published public private(set) var sosAlertOnScreen = false

    /// 「拨号后回警示层」的待登记上下文（仅 reason == .call 时暂存；壳层在拨号弹层
    /// 关闭时经 takeSOSAlertReturnPending 消费——pending 判定在壳层，见 AppContainer.rearmSOSAlertAfterDial）
    @Published public private(set) var sosAlertReturnPending: SOSAlertContext?

    /// 呈现回调（RootView 维护；语义同 sheetDidAppear/paywallDidAppear）
    public func sosAlertDidAppear() { sosAlertOnScreen = true }
    public func sosAlertDidDismiss() { sosAlertOnScreen = false }

    /// 前台 SOS 推送呈现（Task 42）/警示层重开入口：紧急层优先，先清在屏 sheet
    ///（与 presentPaywall 同款——sheet 的关闭动画期间本层 binding 不放行，无并发呈现）
    public func showSOSAlert(sosId: Int, senderName: String, senderAvatarURL: URL? = nil,
                             senderAvatarId: String? = nil, senderPlaceholderSlot: Int = 0) {
        if presentedSheet != nil { presentedSheet = nil }
        sosAlert = SOSAlertContext(sosId: sosId, senderName: senderName,
                                   senderAvatarURL: senderAvatarURL, senderAvatarId: senderAvatarId,
                                   senderPlaceholderSlot: senderPlaceholderSlot)
    }

    /// 关闭警示层。reason == .call 时把当前上下文暂存为「拨号后回警示层」的待登记；
    /// later/handle 不暂存（关闭不回弹）。
    public func dismissSOSAlert(reason: SOSAlertDismissReason) {
        if reason == .call { sosAlertReturnPending = sosAlert }
        sosAlert = nil
    }

    /// 取出并清空「拨号后回警示层」的待登记（takePendingJoinToast 同款：取出即清）
    public func takeSOSAlertReturnPending() -> SOSAlertContext? {
        defer { sosAlertReturnPending = nil }
        return sosAlertReturnPending
    }

    /// 打开求助详情弹窗（横幅/列表/推送点击/订阅续接 reopenSOS 共用）
    public func presentSOS(sosId: Int, incoming: Bool) {
        present(sheet: .sosDetail(sosId: sosId, incoming: incoming))
    }

    // MARK: 弹层关闭后动作（Task 41；R-fam-16/17——弹层 → 弹层不在同一事务里切换）

    /// 在屏弹层要「关 A 开 B」时的关闭后动作：先登记、`dismissSheet()`，由 RootView
    /// `.sheet` 的 onDismiss 消费执行——同一事务里把 presentedSheet 从 A 原地换成 B
    /// 在 SwiftUI 不可靠（detents 可能不跟着变）。消费点：AppContainer.consumeAfterSheetDismiss。
    public enum AfterSheetAction: Equatable {
        /// SOS 详情「打电话」→ 拨号/无号码弹层（DialCenter；样式由登记方按上下文给）
        case dial(memberName: String, phone: String, style: DialCopyStyle)
        /// 「待响应求助」选择器选中一条 → SOS 详情弹窗
        case sosDetail(sosId: Int)
        /// 协议页呈现延后登记（历史来源：收尾 Task 43 R-wrap-10；V4.12.2 起关于页不再放协议入口）
        case legal(LegalKind)
    }

    @Published public private(set) var afterSheetAction: AfterSheetAction?

    /// 登记「弹层关闭后动作」（与 dismissSheet 搭配使用：先登记、再关）
    public func performAfterDismiss(_ action: AfterSheetAction) {
        afterSheetAction = action
    }

    /// 取出并清空「弹层关闭后动作」（取出即清；RootView `.sheet` onDismiss 每次都消费一次）
    public func takeAfterSheetAction() -> AfterSheetAction? {
        defer { afterSheetAction = nil }
        return afterSheetAction
    }

    // MARK: 页面内本地弹层在屏登记（Task 41 已知坑：R-rt-11 对本地弹层的补口；
    // 修复轮加固为按身份 + 释放即注销——见 LocalSheetLease）

    /// 在屏本地弹层的租约 id 集合（@Published：登记/注销即驱动 binding 重算）。
    /// 不经 AppRouter 的本地 `.sheet`/`fullScreenCover`（TrackView 记录点、ActivityView
    /// 筛选、设置页编辑/移出确认、家庭流程页二维码/分享）不会置 `sheetOnScreen`——
    /// 警示层与路由级 sheet binding 经 `localSheetOnScreen == 0` 看到它们。
    /// 纯 `+= 1/−1` 计数器一次错配就永不自愈（警示层被静默压制到重启）；按身份登记
    /// 后重复 appear 幂等、lease 释放即注销，错配可收敛。
    @Published public private(set) var localSheetLeases: Set<UUID> = []

    /// 在屏本地弹层计数（binding 门控读这个）
    public var localSheetOnScreen: Int { localSheetLeases.count }

    /// 登记（幂等：同一租约 id 重复登记不变化）
    public func localSheetAppear(id: UUID) { localSheetLeases.insert(id) }

    /// 注销（幂等：不存在的 id 无副作用）
    public func localSheetDisappear(id: UUID) { localSheetLeases.remove(id) }

    /// PostPaywallAction 派发。afterGuide 两个结局与「留在原页 + toast」是本任务实现；
    /// reopenSOS 的页面级续接由实时业务计划补全（join 已于 Task 33、invite 已于 Task 32 落地）——
    /// 未接线阶段行为落「留在原页 + 服务端/策略文案 toast」（可编译、可走查）。
    /// 提示文案统一经 PaywallToastResolver 判定（跨计划裁定：购买成功且入口无专属提示时
    /// 显示通用成功提示，路由是成功提示的唯一归属；入口专属提示优先）。
    private func perform(_ action: PostPaywallAction, outcome: PaywallOutcome) {
        let toast = PaywallToastResolver.toast(for: outcome, action: action)
        switch action {
        case .stay:
            if let toast { showToast(toast) }
        case .goUnjoinedHome:
            // afterGuide 两个结局的去向：根视图跟随 SessionState（noFamily/notLoggedIn
            // → 未加入家庭首页，见 RootView），无需额外导航。
            // 购买成功时 toast 非空（通用成功提示）——落在未加入家庭首页上提示。
            if let toast { showToast(toast) }
        case .join(let step):
            // 加入流程续接（spec §5.4 表 join 行；Task 33 落地）
            switch step {
            case .showRolePicker(let code):
                if code.isEmpty {
                    showRolePicker(code: pendingJoinCode ?? "")
                } else {
                    showRolePicker(code: code)
                }
            case .openScanner:
                openScannerViaPaywall()
            case .finishJoin(let role, let code):
                pendingJoinCode = code
                pendingAutoJoinRole = role
                familyFlow = .rolePicker(kind: .join)
                // M-4：购买成功 ≠ 加入成功——join 结果 toast（「订阅成功，已加入家庭」，
                // 文案出自 PaywallContinuation）暂存，待 UnjoinedFlowModel.performJoin
                // 成功后才提示；join 失败或续接被守卫丢弃时取出即弃。
                pendingJoinToast = toast
                return   // 该分支的提示延迟到 join 成功，不走下面的立即弹 toast
            case .backToCodeInput:
                familyFlow = .joinCode
            }
            if let toast { showToast(toast) }
        case .invite(let step):
            switch step {
            case .unlockCreatedPage:
                // 建家成功页：留在邀请页并解锁（familyFlow 驱动；Task 26 的兼容置位标记
                // 已在 Task 32 修复轮删除——只写不读的死状态）
                familyFlow = .createdInvite
            case .openPanel:
                // 邀请面板或首页邀请按钮 → 自动弹出邀请面板（spec §5.4）
                openInvitePanel()
            }
            if let toast { showToast(toast) }
        case .reopenSOS(let sosId):
            // 回到原求助弹窗（spec §5.4：购买成功与关闭都回；购买后需再点「我来响应」）
            presentSOS(sosId: sosId, incoming: false)
            if let toast { showToast(toast) }
        }
    }
}

/// 本地弹层在屏租约（Task 41 修复轮）：创建即登记 id，释放（deinit）即注销——
/// 覆盖「呈现它的视图被移出层级、`onDisappear` 没回调」的情形（例如会话状态切换
/// 把根内容整体换掉）。deinit 不能同步碰 `@MainActor` 的 router：经
/// `Task { @MainActor in … }` 跳回主线程注销（与 DialCenter.placeCall 打开结果回调、
/// AppContainer 回调接线同款既有模式；这是线程跳票，不是呈现时序延迟）。
@MainActor
final class LocalSheetLease {
    let id = UUID()
    let router: AppRouter

    init(router: AppRouter) {
        self.router = router
        router.localSheetAppear(id: id)
    }

    deinit {
        // 拷贝局部量再闭包捕获（deinit 不依赖 self 的生命周期）
        let id = self.id
        let router = self.router
        Task { @MainActor in
            router.localSheetDisappear(id: id)
        }
    }
}

/// 页面内本地弹层的在屏登记修饰符（Task 41；见 `AppRouter.localSheetLeases` 注释）。
/// 套在弹层内容根部（不经 AppRouter 的 `.sheet`/`fullScreenCover` 的内容上）：
/// appear 创建租约（幂等——同一内容重复 onAppear 不多记），disappear 或内容销毁
/// 释放租约（deinit 注销），警示层 binding 借 `localSheetOnScreen == 0` 在任一
/// 本地弹层在屏时自动延后。
struct TrackedLocalSheet: ViewModifier {
    let router: AppRouter
    @State private var lease: LocalSheetLease?

    func body(content: Content) -> some View {
        content
            .onAppear {
                if lease == nil { lease = LocalSheetLease(router: router) }
            }
            .onDisappear {
                lease = nil   // 释放即注销（deinit 回主 actor）
            }
    }
}

extension View {
    public func trackedLocalSheet(_ router: AppRouter) -> some View {
        modifier(TrackedLocalSheet(router: router))
    }
}
