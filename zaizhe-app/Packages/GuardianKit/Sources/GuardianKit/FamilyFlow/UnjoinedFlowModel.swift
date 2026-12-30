import Capabilities
import Combine
import CoreKit
import GuardianCore
import SwiftUI

/// 未加入家庭阶段（guest → 选身份 → 建家 → [Task 32] 建家成功页 → [Task 33] 加入/欢迎页）的协调器。
/// 服务只经能力协议（SessionStore/FamilyService/AccountService/EntitlementReading），无厂商依赖。
@MainActor
public final class UnjoinedFlowModel: ObservableObject {
    public let session: SessionStore
    public let familyService: FamilyService
    public let accountService: AccountService
    public let entitlement: any EntitlementReading
    public let router: AppRouter
    public let privacyURL: URL
    public let termsURL: URL

    /// 建家/加入在途标记（防重复提交）
    @Published public private(set) var inFlight = false

    private var cancellables: [AnyCancellable] = []

    public init(session: SessionStore, familyService: FamilyService,
                accountService: AccountService, entitlement: any EntitlementReading,
                router: AppRouter, privacyURL: URL, termsURL: URL) {
        self.session = session
        self.familyService = familyService
        self.accountService = accountService
        self.entitlement = entitlement
        self.router = router
        self.privacyURL = privacyURL
        self.termsURL = termsURL
        // 控制方通知（Task 32 审查 C-1 的配套，Task 33 模型完整性）：登出（9021 signOut /
        // 手动登出）后不得停留在建家成功页/欢迎加入页——两页读会话快照渲染家庭信息，
        // 未登录态下快照已清空；且宿主修复轮给 mainContent 加 familyFlow 优先条件后，
        // 流程页不再随会话状态自动退出。会话一变 .notLoggedIn 即退出家庭流程宿主。
        session.$state
            .sink { [weak self] state in
                guard state == .notLoggedIn else { return }
                guard let flow = self?.router.familyFlow,
                      flow == .createdInvite || flow == .joined else { return }
                self?.router.exitFamilyFlow()
            }
            .store(in: &cancellables)
        // Task 32 修复轮 M-7：转发依赖对象的变更信号。本类把 session/entitlement 以 let
        // 持有（非 @Published），InviteCreatedView 等经 `model.familyService.snapshot` /
        // `model.entitlement.status` 读值的页面拿不到变更通知（快照更新、masked→unlocked
        // 翻转不会重渲染）。转发后这些页面随快照/权益变化重算（二维码重生成依赖它）。
        session.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        if let store = entitlement as? EntitlementStore {
            store.objectWillChange
                .sink { [weak self] _ in self?.objectWillChange.send() }
                .store(in: &cancellables)
        }
        // Task 33 修复轮 I-5：流程退出即重置输入/确认卡/错误与在途标记——同一次运行里
        // 再次进入（尤其第二次点深链、不同家庭的码）从干净状态开始；`JoinCodeView.onAppear`
        // 只在 `codeInput` 为空时预填深链码，不清 codeInput 就会压制第二次预填。
        router.$familyFlow
            .sink { [weak self] flow in
                guard flow == nil else { return }
                self?.resetJoinInputState()
            }
            .store(in: &cancellables)
    }

    /// 加入流程是否仍在途中（Task 33 修复轮 I-2）。查码/join/登录续接都是异步请求，
    /// 用户可在请求在途时点「返回」（`exitFamilyFlow`）回到未加入首页——返回后的一切
    /// 写回（`pendingJoinCode`/`pendingJoinFamilyName`/`familyFlow`）必须丢弃，否则用户
    /// 会被莫名拉回流程页。深链/建家成功页/欢迎加入页等非加入阶段一律视为已退出。
    private var isJoinFlowActive: Bool {
        switch router.familyFlow {
        case .joinCode, .rolePicker(kind: .join):
            return true
        default:
            return false
        }
    }

    /// I-5：清空加入流程页的输入与反馈状态（`familyFlow` 变 nil 时由订阅调用）。
    private func resetJoinInputState() {
        codeInput = ""
        lookupSummary = nil
        codeError = nil
        lookingUp = false
        router.pendingAutoJoinGroup = nil
    }

    // MARK: - 未加入家庭首页（guest）

    public func guestCreate() {
        router.familyFlow = .rolePicker(kind: .create)
    }

    public func guestJoin() {
        router.openJoinFlow(prefill: nil)
    }

    // MARK: - 选身份（创建版式）

    /// 创建版式「下一步」：直接建家。方案 A（2026-12-22）后会话来自设备匿名身份，
    /// 不再弹 Apple 登录；只有无令牌（匿名会话因网络失败没拿到）时才提示重试。
    public func roleNext(_ role: FamilyRole, group: RolePickerCopy.AvatarGroup) {
        guard session.hasToken else {
            router.showToast("网络不给力，请稍后重试")
            return
        }
        createFamily(role: role, group: group)
    }

    /// 弹 Apple 账号绑定层（方案 A 后唯一入口在「我的」页；本方法保留给未来可能的流程内
    /// 引导，onSignedIn 为绑定成功后的续接动作）
    public func presentLogin(entry: AppleLoginEntry, continuation: @escaping () -> Void) {
        let context = AppleLoginContext(entry: entry, privacyURL: privacyURL, termsURL: termsURL,
                                        onSignedIn: continuation)
        router.present(sheet: .appleLogin(context))
    }

    /// 建家（/family/create；home 传 nil =「家」待设置，Task 36 的围栏编辑页补选点——本阶段无定位服务）。
    /// 成功后进建家成功与邀请页（`FamilyFlowStage.createdInvite`），并**直接拉起订阅页**——
    /// 测试反馈（定位 App 12.22 表 row=4）：选择身份创建家庭后应直接拉起订阅，关闭订阅
    /// 停留在家庭创建成功的二维码页面。订阅页来源 `.inviteFamily(.createdPage)` 的关闭
    /// 续接就是留在建家成功页（AppRouter.perform 的 .invite(.unlockCreatedPage) 分支）。
    ///
    /// 12.30 修复（「删除家庭后再建家拉起订阅页但无法支付」）：已订阅用户不再拉订阅页。
    /// 删除家庭不动订阅（服务端 entitlements 一律不动），已订阅者删家重建时此前仍无条件
    /// 拉订阅页——StoreKitPayService.purchase 对「已订阅且同商品」短路返回 true 不弹支付框，
    /// 用户看到的是「点了订阅没反应、页面就关了」。现在 status == .subscribed 直接进建家
    /// 成功页（InviteCreatedView 自身按 status 解锁邀请码），新用户/过期用户行为不变。
    public func createFamily(role: FamilyRole, group: RolePickerCopy.AvatarGroup) {
        guard !inFlight else { return }
        inFlight = true
        Task {
            defer { inFlight = false }
            do {
                _ = try await familyService.createFamily(role: role, home: nil, group: group.rawValue)
                router.dismissSheet()   // 若从登录弹层续接
                router.familyFlow = .createdInvite   // 建家成功与邀请页
                guard entitlement.status == .subscribed else {
                    // 直接拉起订阅页：presentPaywall 会先把在屏 sheet 置 nil，订阅页 binding
                    // 经时序门在 sheet 关闭后放行，无需额外延迟。
                    router.presentPaywall(source: .inviteFamily(entry: .createdPage))
                    return
                }
                // 已订阅：停留建家成功页即可，邀请码已解锁
            } catch let error as APIError {
                router.dismissSheet()
                router.showToast(error.message)   // 9024「你已在家庭中」等，服务端文案（契约 §5）
                router.exitFamilyFlow()
            } catch {
                router.dismissSheet()
                router.showToast("网络不给力，请稍后重试")   // 自拟（网络类兜底文案）
            }
        }
    }

    /// 家庭内邀请入口（等待页「邀请家人加入 / + 添加家庭成员」、首页「邀请」chip、设置页邀请空位共用）：
    /// 非创建者提示；未订阅/过期拉订阅页（来源按入口）；已订阅开邀请面板。
    public func inviteTapped(origin: PaywallSource.InviteEntry) {
        guard familyService.isOwner else {
            router.showToast(InviteCopy.notOwnerMessage(familyName: familyService.snapshot?.family.name ?? "家庭"))
            return
        }
        guard entitlement.status == .subscribed else {
            router.presentPaywall(source: .inviteFamily(entry: origin))
            return
        }
        router.openInvitePanel()
    }

    /// 「稍后邀请，进入家庭」：退出流程宿主，根视图按会话态渲染等待页
    public func laterFromCreated() {
        router.exitFamilyFlow()
    }

    // MARK: - 加入家庭（Task 33：输入邀请码 / 扫码 / 加入版式 / 欢迎页）

    /// 输入邀请码页输入框内容（maxlength 24 = InviteCodeParser.inputMaxLength）
    @Published public var codeInput = ""
    /// 查码确认卡数据（lookup 成功后展示「{家庭名} · {N} 位成员」，自拟文案）
    @Published public var lookupSummary: String?
    /// 输入框/查码错误行（含输入格式与服务端错误文案）
    @Published public var codeError: String?
    @Published public private(set) var lookingUp = false

    /// 输入邀请码页「继续」：解析 → 查码 → 登录门 → 订阅门 → 加入版式选身份
    public func submitCode() {
        let code: String
        do {
            code = try InviteCodeParser.parse(codeInput)
        } catch {
            codeError = "邀请码无效，请核对后重试。"   // 原型 join-code 页错误文案（输入格式口径）
            return
        }
        codeError = nil
        // M-5：同步置位（与 join 的 inFlight 同款）——Task 尚未起跑的同一 tick 内双击
        // 也被「继续」按钮的 disabled 挡住，不会发两次 lookup。
        lookingUp = true
        Task { await lookupAndContinue(code: code) }
    }

    /// 查码在途序号令牌（第二轮修复 Minor-C）：每次发起 `lookupAndContinue` 自增并捕获，
    /// 返回时不等则说明已有更新的查码在途——旧结果（含成功写回与失败文案）整体丢弃，
    /// 堵住「在途退出后立即重进并提交新码时，旧查码先返回把用户带去旧码的选身份页」的
    /// 亚秒级窗口。所有调用都在主 actor 上，序号读写无竞争。
    private var lookupToken = 0

    /// 查码（family/lookup 公开接口）：9023 展示服务端文案；成功后走登录/订阅门
    public func lookupAndContinue(code: String) async {
        lookupToken += 1
        let token = lookupToken
        lookingUp = true
        defer {
            // 只有「仍是最新一次查码」才落 lookingUp——旧任务的返回不清掉新任务的在途态
            if token == lookupToken {
                lookingUp = false
            }
        }
        do {
            let result = try await familyService.lookup(code: code)
            guard token == lookupToken else { return }   // Minor-C：已被更新的查码取代
            lookupSummary = "\(result.familyName) · \(result.memberCount) 位成员"   // 自拟
            proceedAfterLookup(code: code, familyName: result.familyName)
        } catch let error as APIError {
            guard token == lookupToken else { return }
            lookupSummary = nil   // M-5：旧确认卡与新错误不并存
            codeError = error.message   // 9023「邀请码无效，请核对后重试」等服务端文案（契约 §5）
        } catch {
            guard token == lookupToken else { return }
            lookupSummary = nil   // M-5：旧确认卡与新错误不并存
            codeError = "网络不给力，请稍后重试"   // 自拟
        }
    }

    /// 订阅门（原型 acceptFamilyCode 的三段判定，方案 A 后登录门退化为「有会话即可」）
    /// I-2：查码是异步请求，返回时用户可能已点「返回」退出流程——已退出则静默丢弃续接。
    private func proceedAfterLookup(code: String, familyName: String) {
        guard isJoinFlowActive else { return }
        router.pendingJoinCode = code
        router.pendingJoinFamilyName = familyName   // Task 31 审查 Minor-1：家庭名随码保存（不读会话快照）
        guard session.hasToken else {
            codeError = "网络不给力，请稍后重试"   // 匿名会话未拿到（启动时网络失败）
            return
        }
        continueJoinAfterLogin(code: code)
    }

    /// 有会话后续接：校验订阅状态——未订阅/过期拉订阅页 joinFamily(.codeInput)，
    /// 关闭回本页并提示（backToCodeInput 续接在 AppRouter.perform）；已订阅进加入版式选身份
    /// I-2：登录续接也在用户可操作之外异步完成，写回前同样核对流程仍在途中。
    private func continueJoinAfterLogin(code: String) {
        guard isJoinFlowActive else { return }
        guard entitlement.status == .subscribed else {
            router.presentPaywall(source: .joinFamily(entry: .codeInput))
            return
        }
        router.dismissSheet()
        router.familyFlow = .rolePicker(kind: .join)
    }

    /// 扫码入口（输入邀请码页的扫码卡）：有会话 → 订阅门 → 扫码弹层
    public func openScannerEntry() {
        guard session.hasToken else {
            codeError = "网络不给力，请稍后重试"
            return
        }
        continueScanAfterLogin()
    }

    private func continueScanAfterLogin() {
        // I-2：登录续接异步完成，扫码入口所在流程可能已被用户退出（familyFlow 非 .joinCode）。
        guard isJoinFlowActive else { return }
        guard entitlement.status == .subscribed else {
            router.presentPaywall(source: .joinFamily(entry: .scan))
            return
        }
        router.dismissSheet()
        presentScanSheet()
    }

    /// 打开扫码弹层（上下文工厂由 RootView 装配在 router.scanContextProvider）
    public func presentScanSheet() {
        router.present(sheet: .qrScan(makeScanContext()))
    }

    /// 扫码弹层上下文：解码 → 解析 → 与输入码同一查码/门控链路（登录门/订阅门已在扫码入口
    /// 把关，此处自然通过）；返回 false（内容无效）由扫码页提示（原型 applyScan 兜底文案）
    public func makeScanContext() -> JoinScanContext {
        JoinScanContext(onDecoded: { [weak self] raw in
            self?.scanned(raw) ?? false
        }, onManualInput: { [weak self] in
            self?.router.dismissSheet()
            self?.router.familyFlow = .joinCode
        })
    }

    /// 扫码续接（扫码弹层与订阅续接 openScanner 共用）：解析成功即接受并关闭弹层（返回 true），
    /// 随后与输入邀请码同走查码 → 门控 → 选身份（原型 applyScan 即调用 acceptFamilyCode）；
    /// 解析失败返回 false（扫码页提示）。查码失败时回到输入邀请码页并展示服务端文案。
    @discardableResult
    public func scanned(_ raw: String) -> Bool {
        guard let code = try? InviteCodeParser.parse(raw) else { return false }
        router.dismissSheet()
        Task { await lookupAndContinue(code: code) }
        return true
    }

    /// 加入版式选身份（原型 role 页 data-flow-role 直接触发）：订阅门 → join。
    /// group：用户选定的头像分类（V4.12.2），订阅门续接时经 `pendingAutoJoinGroup` 暂存。
    public func joinRoleSelected(_ role: FamilyRole, group: RolePickerCopy.AvatarGroup? = nil) {
        guard let code = router.pendingJoinCode, !code.isEmpty else {
            router.familyFlow = .joinCode
            return
        }
        guard entitlement.status == .subscribed else {
            router.pendingAutoJoinGroup = group ?? router.pendingAutoJoinGroup
            router.presentPaywall(source: .joinFamily(entry: .roleChosen(role: role, code: code)))
            return
        }
        performJoin(role: role, code: code,
                    group: group ?? router.pendingAutoJoinGroup ?? defaultGroup(for: role))
    }

    /// 未显式选头像分类时的默认（与服务端「不猜性别」口径一致：父母默认妈妈、子女默认儿子）
    private func defaultGroup(for role: FamilyRole) -> RolePickerCopy.AvatarGroup {
        role == .parent ? .mother : .son
    }

    /// /family/join：9024/9026 等服务端文案提示并回输入邀请码页；成功进欢迎加入页。
    /// I-2：join 是异步请求，返回时用户可能已退出流程——已退出则不写回 `familyFlow`
    /// （服务端已加入成功时会话已随快照写穿成 `.inFamily`，根视图按会话态落首页/等待页）、
    /// 不弹 toast；暂存的 join 提示（M-4）一并丢弃。
    public func performJoin(role: FamilyRole, code: String,
                            group: RolePickerCopy.AvatarGroup? = nil) {
        guard !inFlight else { return }
        inFlight = true
        Task {
            defer { inFlight = false }
            do {
                _ = try await familyService.joinFamily(code: code, role: role,
                                                       group: (group ?? defaultGroup(for: role)).rawValue)
                // M-4：先消费暂存的 join 提示（任何后续分支都不再使用它）
                let joinToast = router.takePendingJoinToast()
                // 第二轮修复 Minor-A：无条件清理（在守卫之前）——续接被守卫丢弃时若留下
                // 陈旧的非 nil 角色，下一次同角色的 .finishJoin 续接因值未变不触发 onChange，
                // 自动续接会被静默跳过。
                router.pendingAutoJoinRole = nil
                router.pendingAutoJoinGroup = nil
                guard isJoinFlowActive else { return }
                router.pendingJoinCode = nil
                router.pendingJoinFamilyName = nil
                router.familyFlow = .joined
                if let joinToast {
                    router.showToast(joinToast)   // M-4：「订阅成功，已加入家庭」在加入成功后才提示
                }
            } catch let error as APIError {
                _ = router.takePendingJoinToast()   // M-4：失败即丢弃，避免与错误 toast 矛盾
                guard isJoinFlowActive else { return }   // I-2：已退出则不写回、不弹错误 toast
                router.familyFlow = .joinCode
                router.showToast(error.message)   // 「你已在这个家庭中」/「家庭成员已满（最多 6 人）」等
            } catch {
                _ = router.takePendingJoinToast()
                guard isJoinFlowActive else { return }
                router.familyFlow = .joinCode
                router.showToast("网络不给力，请稍后重试")   // 自拟
            }
        }
    }

    /// 欢迎加入页「进入家庭」：退出流程宿主，根视图按身份与订阅状态直达首页（不进等待页）
    public func enterFamily() {
        router.exitFamilyFlow()
    }
}
