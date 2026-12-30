import AMapUI
import Capabilities
import CoreKit
import GuardianCore
import GuardianKit
import SwiftUI

#if canImport(AdsGDT)
import AdsGDT
#endif
#if canImport(AdsJuliang)
import AdsJuliang
#endif

/// 壳根（家庭流程 Task 31 版）：splash / 引导 / 主流程；主流程 = 未加入家庭阶段的家庭流程宿主
/// 或（已加入）单人等待页（Task 32 的 WaitHomeView）/ 多人两端首页（父母端 ParentHomeView、
/// 子女端三 Tab，Task 34）。
struct RootView: View {
    @ObservedObject var container: AppContainer
    @ObservedObject var router: AppRouter
    @ObservedObject var session: SessionStore
    @StateObject private var flow: UnjoinedFlowModel
    /// Task 37：回前台接线（两步授权第二步计数）挂在 scenePhase 观察上
    @Environment(\.scenePhase) private var scenePhase
    /// Task 42：家人加入差分的基线（上次快照的成员 id 集合；onChange 每次回调后更新）
    @State private var previousMemberIds: [Int] = []
    /// 测试反馈（12.22 表 row=16）：全局 SOS 前台轮询兜底的已见基线——首页/动态/我的
    /// 三 Tab 任一在屏时，新出现的待响应 SOS（非本人发起、≤ 2 分钟）都弹全屏警示层。
    @State private var seenPendingSosIds: Set<Int>?
    /// 弹层走查捷径只消费一次（--ui-test-open-sheet；见 onChange(of: bootState.stage)）
    @State private var openShortcutConsumed = false

    init(container: AppContainer) {
        self.container = container
        self.router = container.router
        self.session = container.session
        _flow = StateObject(wrappedValue: UnjoinedFlowModel(
            session: container.session,
            familyService: container.familyService,
            accountService: container.accountService,
            entitlement: container.entitlement,
            router: container.router,
            privacyURL: URL(string: container.spec.compliance?.privacy_url ?? "") ?? URL(fileURLWithPath: "/"),
            termsURL: URL(string: container.spec.compliance?.terms_url ?? "") ?? URL(fileURLWithPath: "/")))
        // 协议页在线 HTML（2026-12-26）：登记 URL，LegalPageSheet 按「在线优先 + 缓存兜底」加载。
        // UI 测试下不联网（线上波动会让用例漂移），只展示包内副本。
        LegalDocuments.shared.configure(
            privacyURL: URL(string: container.spec.compliance?.privacy_url ?? "")
                ?? URL(fileURLWithPath: "/"),
            termsURL: URL(string: container.spec.compliance?.terms_url ?? "")
                ?? URL(fileURLWithPath: "/"),
            remoteEnabled: !UITestMode.isActive)
    }

    var body: some View {
        ZStack {
            switch container.bootState.stage {
            case .splash:
                SplashView(onStart: { container.dispatch(.splashStartTapped) })
            case .guides:
                OnboardingFlow(onFinish: {})   // 订阅页决策走 onChange(of: finishedOnboarding)
            case .paywall, .main:
                mainContent
            }
        }
        .task {
            await container.boot()
            // 测试反馈（12.22 表 row=23 / 产品裁定 2026-12-24）：通知 + ATT 权限改在
            // **启动页**请求（原 spec §5.3「订阅页关闭后」口径作废）。boot() 同步还原
            // bootState 后 stage 已就位（首启 .splash / 老用户可能直达 .main），此处立即跑
            // 序列——PermissionSequencer 自带「一个安装只问一轮」持久标志，与后面的
            // permissionSequenceRequested / .main 分支重复触发安全。
            container.permissions.runAfterPaywallGate()
        }
        .onChange(of: container.bootState.stage) { stage in
            if case .paywall(let source) = stage {
                router.presentPaywall(source: source)
            }
            // 修复轮 B 双保险：进入引导阶段时持久引导完成态已为 true（极端时序下
            // bootState 还原被跳过/竞态）——直接派发引导结束。否则 `.guidesFinished`
            // 只由下方 onChange(of: finishedOnboarding) 的值变化触发，老用户该值已是
            // true、按「继续」不产生变化 → 永久卡死引导页。
            if case .guides = stage, finishedOnboarding {
                container.dispatch(.guidesFinished)
            }
            // 修复轮 M-1（R-iOS-40）：进入主流程时补调权限序列。首启序列未完成的用户
            //（典型：上次在 afterGuide 订阅页期间杀 App）冷启动直达 .main，
            // permissionSequenceRequested 不置位，锁态入口的订阅页关闭时 reducer 因
            // 阶段已是 .main 忽略 paywallClosed——没有这条这批用户永远不会被请求
            // 通知与 ATT。序列器的进程内 sequenceStarted + 持久 done 标志保证一个安装
            // 只真正问一轮：与 permissionSequenceRequested 分支的重复触发安全（第二轮
            // 被 sequenceStarted 挡住），--ui-test 下序列器是注入的 no-op。
            // 同一挂点供 Task 30 高德放行（AMapViews.releaseForFirstLaunchQueue）使用。
            if case .main = stage {
                container.permissions.runAfterPaywallGate()
                // Task 42（R-rt-8 老用户补跑路径）：直达 .main 不经过首启序列分支——这里补
                // 注册远程通知（幂等，与 permissionSequenceRequested 分支重复触发安全），
                // 否则这批用户永远收不到推送。--ui-test 下注册被 NotificationService 短路。
                container.notificationService.registerForRemoteNotifications()
                // Task 30（R-iOS-40 挂点）：权限序列补调启动后放行高德首启队列（幂等）。
                // 此刻已进入 .main 且订阅页不在屏，SDK 自带的定位授权拉起与权限序列合流，
                // 不抢跑订阅页；key 未配置（spec.json 空串，接真实 Key 前的常态，M3 口径）
                // 时门控视图停在「地图服务未就绪」占位（R-iOS-42）。
                AMapViews.releaseForFirstLaunchQueue()
            }
            // 弹层样式走查捷径（仅 DEBUG + --ui-test）：`--ui-test-open-sheet <name>`
            // 主流程就绪后自动弹指定路由级弹层，配合 simctl screenshot 走查高度/留白。
            #if DEBUG
            presentOpenShortcutSheetIfReady()
            #endif
        }
        .onChange(of: container.bootState.permissionSequenceRequested) { requested in
            if requested {
                container.permissions.runAfterPaywallGate()
                // Task 42（R-rt-8 首启序列路径）：权限序列启动后注册远程通知（幂等）——
                // 通知授权在序列内出结果，注册按已授权状态直接走令牌回调。
                container.notificationService.registerForRemoteNotifications()
            }
        }
        .onChange(of: finishedOnboarding) { finished in
            // App工厂 §8：引导走完弹订阅页的钩子挂这里（BootFlow 决定弹不弹）
            if finished { container.dispatch(.guidesFinished) }
        }
        .onChange(of: session.state) { state in
            // Task 35：注销账号 / 9021 清会话等场景离开已加入态时的壳层最小修正——主内容
            // 已随会话态自然回到未加入家庭首页，但 router.homePath（二级路由栈）与
            // selectedTab 是残留值：同一次运行里再次建家/加入会原样还原旧页面（压着
            // 家庭设置/我的的栈顶、Tab 停在「我的」）。离开 .inFamily 即清，进入时不动。
            if case .inFamily = state {} else {
                router.homePath = NavigationPath()
                router.selectedTab = .home
            }
        }
        .onChange(of: session.state) { _ in
            // Task 37：会话状态变化 → 位置服务启停 + 两步授权推进（父母进入家庭成功触发
            // 第一步预说明）。同一视图链上多个 onChange(of: session.state) 合法且都会触发。
            container.locationCoordinator.onSessionChanged()
            #if DEBUG
            // 截图走查捷径：`--ui-test-tab <home|activity|profile>` 进入家庭后切到指定 Tab
            if case .inFamily = session.state, let tab = UITestSupport.tabShortcut {
                router.selectedTab = tab
            }
            presentOpenShortcutSheetIfReady()   // 弹层走查捷径：会话就绪后再弹（见方法注释）
            #endif
        }
        .onChange(of: session.state) { _ in
            // Task 42（R-rt-8）：会话状态变化（含变为已登录/已入家庭）→ 补报未上报的推送
            // 令牌——拿到令牌时会话可能尚未建立（首次登录后不等回前台即注册设备）；
            // 无在途令牌或已成功上报时空转。
            container.notificationService.retryPendingRegistration()
        }
        // 测试反馈（12.22 表 row=16）：SOS 全局前台兜底——此前只在子女首页生效，用户在
        // 动态/我的 Tab 时收不到。bootstrap 每次（推送到达 / 回前台 / 轮询）更新 pendingSos，
        // 这里统一观察：新出现（或首次基线时已存在）且新鲜、非本人发起的待响应求助 →
        // 全屏警示层。判定口径抽到 `SOSAlertPolicy.pick`（单测覆盖）。
        .onChange(of: container.familyService.pendingSos) { pending in
            let ids = Set(pending.map(\.id))
            defer { seenPendingSosIds = ids }
            guard router.presentedSheet == nil, router.presentedPaywall == nil,
                  router.sosAlert == nil, router.localSheetOnScreen == 0 else { return }
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            guard let item = SOSAlertPolicy.pick(pending, seen: seenPendingSosIds, now: now) else { return }
            router.showSOSAlert(sosId: item.id, senderName: item.userName,
                                senderAvatarURL: container.familyService.avatarURL(item.userAvatarUrl),
                                senderAvatarId: item.userAvatarId,
                                senderPlaceholderSlot: item.userPlaceholderSlot ?? 0)
        }
        .onChange(of: scenePhase) { phase in
            // Task 37：回前台 → 两步授权第二步计数（grantedWhenInUse 且第二次 → 预说明）。
            if phase == .active {
                container.locationCoordinator.onForeground()
            }
        }
        // 测试反馈（12.29 表 row=51 第 2 条）：父母端定位未开启时的进 App 提醒（普通 alert，
        // 非系统授权框——R-rt-15 口径不变）；协调器每次会话触发一次。
        .alert("开启定位", isPresented: Binding(
            get: { router.locationPermissionReminder != nil },
            set: { if !$0 { container.locationCoordinator.locationReminderDismissed() } }
        )) {
            Button("去设置") { container.locationCoordinator.locationReminderOpenSettings() }
            Button("稍后", role: .cancel) { container.locationCoordinator.locationReminderDismissed() }
        } message: {
            Text(router.locationPermissionReminder ?? "")
        }
        // Task 42：通知编排 handlers 接线（呈现计划/点击跳转/顶层刷新回壳层；幂等——
        // RootView 是根视图，.task 只在首次出现时执行一次）。
        .task {
            container.notificationService.handlers = .init(
                onNoticePlan: { plan, title, body in
                    switch plan {
                    case .sosAlert(let sosId):
                        // 发起人名：推送 body 为「{name}发起了紧急求助，请及时联系」——alert 里
                        // 取名不可靠，先以「家人」占位，sos/get 查到后立即覆盖（警示层 binding
                        // 绑 router.sosAlert，@Published 更新即时生效）。发起人角色推送载荷与
                        // sos/get 均不带（routers_sos.py 的 data 只有 type/sosId；SOSItem 无
                        // role 字段）→ senderRole 维持 Task 41 的 nil（详见 task-42 报告）。
                        router.showSOSAlert(sosId: sosId, senderName: "家人")
                        Task { @MainActor in
                            if let item = try? await container.familyService.getSOS(sosId: sosId) {
                                router.showSOSAlert(sosId: sosId, senderName: item.userName,
                                                    senderAvatarURL: container.familyService.avatarURL(item.userAvatarUrl),
                                                    senderAvatarId: item.userAvatarId,
                                                    senderPlaceholderSlot: item.userPlaceholderSlot ?? 0)
                            }
                        }
                    case .banner:
                        router.showNotice(title: title, message: body)
                    case .toast:
                        // V4.12.2 通知矩阵 P2：普通互动走底栏轻提示
                        router.showInteractionToast(title: title, message: body)
                    case .silentRefresh:
                        break   // onRefresh 已在 dispatch 里统一触发
                    }
                },
                onOpenRoute: { route in
                    switch route {
                    case .openSOS(let sosId):
                        router.presentSOS(sosId: sosId, incoming: true)
                    case .openActivity, .openHome:
                        // R-rt-9：子女端三 Tab 共用一条 homePath——切 Tab 前先清栈，否则
                        // 另一 Tab 的二级页（家庭设置/我的）还压在栈顶（R-fam-23 后底栏随
                        // 根内容一起被目的地覆盖，栈不清则切 Tab 后看到的仍是二级页）。
                        router.homePath = NavigationPath()
                        router.selectedTab = route == .openActivity ? .activity : .home
                    case .openMessageReply(let messageId):
                        // V4.12.2：M01–M06 点通知直达原消息 → 回首页并打开该条回复弹层
                        router.homePath = NavigationPath()
                        router.selectedTab = .home
                        router.pendingOpenMessageId = messageId
                    }
                },
                onRefresh: {
                    // 推送到达/回前台的顶层刷新：快照 + R-rt-8 的未上报令牌重试
                    container.notificationService.retryPendingRegistration()
                    Task { await container.familyService.sessionBootstrap() }
                })
        }
        // Task 42（裁定 5）：家人加入的轮询兜底——创建者视角快照成员差分出新成员（恰好
        // 一名）→ 轻提示条（推送不可用的联调环境兜底；不新建轮询器，挂在快照更新上）。
        // 基线在第一次回调时建立（joinedMemberName 对空基线回 nil，不误报）。
        .onChange(of: session.snapshot?.members.map(\.userId)) { ids in
            guard case .inFamily(let role) = session.state, role == .parent,
                  session.snapshot?.family.isOwner == true else {
                previousMemberIds = ids ?? []
                return
            }
            let joined = FamilyJoinDiff.joinedMemberName(
                previousIds: previousMemberIds,
                currentMembers: session.snapshot?.members ?? [])
            previousMemberIds = ids ?? []
            if let joined {
                router.showNotice(title: NoticeBannerCopy.familyJoinTitle,
                                  message: NoticeBannerCopy.familyJoinBody(joinedName: joined))
            }
        }
        // Task 42（裁定 6）：回前台顶层刷新（快照 + 未上报令牌重试）——动态/轨迹/首页各自的
        // onChange(of: scenePhase) 已在 Task 38/39 落地，顶层只拉快照避免重复请求。
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                container.notificationService.handlers.onRefresh()
            }
        }
        // R-fam-16 呈现时序门：sheet binding 额外受 `!paywallOnScreen` 门控、订阅页 binding
        // 额外受 `!sheetOnScreen` 门控——「A 正在关闭的同一事务里呈现 B」在 SwiftUI 不可靠，
        // 后到的呈现借标志延后到在屏呈现的 onDismiss 之后。事件顺序推演：
        // ① 购买成功 → finishPaywall 置空 presentedPaywall（订阅页开始关闭，paywallOnScreen
        //    仍为 true）→ perform 请求弹面板（presentedSheet = .invitePanel）→ sheet binding
        //    仍为 false、不呈现 → 订阅页 onDismiss → paywallDidDismiss() 发布 → 根视图重算
        //    sheet binding → 面板呈现 → 面板 onAppear → sheetDidAppear()。
        // ② 在屏 sheet 上拉订阅页（presentPaywall）→ presentedSheet 置 nil（sheet 开始关闭，
        //    sheetOnScreen 仍为 true）→ 订阅页 binding 仍为 false、不呈现 → sheet onDismiss →
        //    sheetDidDismiss() → 订阅页 binding 放行 → 订阅页呈现。
        // 标志只在「已出现且未 Dismiss」之间为 true，呈现从未发生时不会粘滞。
        .sheet(isPresented: Binding(
            // 修复轮对称门控（审查 M2）：本地弹层在屏时路由级 sheet 的呈现请求延后到
            // 其关闭之后（警示层「拨打电话」往返窗口内打开本地弹层的场景）。第二个
            // 析取是现状必需—— InvitePanelView（路由级 sheet）内嵌的二维码/分享弹层
            // 也登记计数，若不加 `|| sheetOnScreen`，嵌套弹层一登记就会把本 binding
            // 翻成 false、把在屏面板连带关掉（R-fam-17 的嵌套呈现不受本地登记影响）。
            get: { router.presentedSheet != nil && !router.paywallOnScreen && !router.sosAlertOnScreen
                && (router.localSheetOnScreen == 0 || router.sheetOnScreen) },
            set: { presented in if !presented { router.dismissSheet() } }
        ), onDismiss: {
            router.sheetDidDismiss()
            container.consumeAfterSheetDismiss()
        }) {
            Group {
                if case .appleLogin(let context) = router.presentedSheet {
                    AppleLoginSheet(account: container.accountService,
                                    context: context,
                                    onDismiss: { router.dismissSheet() })
                } else if case .legal(let kind) = router.presentedSheet {
                    LegalPageSheet(kind: kind, onClose: { router.dismissSheet() })
                } else if case .invitePanel = router.presentedSheet {
                    InvitePanelView(familyName: session.snapshot?.family.name ?? "家庭",
                                    code: session.snapshot?.family.inviteCode ?? "",
                                    memberCount: session.snapshot?.family.memberCount ?? 1,
                                    router: router,
                                    onClosed: { router.dismissSheet() })
                } else if case .qrScan(let context) = router.presentedSheet {
                    JoinScanView(service: container.qrScan, context: context)
                } else if case .locationExplain(let step) = router.presentedSheet {
                    LocationExplainSheet(step: step,
                                         onAllow: { container.locationCoordinator.explainAccepted() },
                                         onNotNow: { container.locationCoordinator.explainDeclined() })
                } else if case .sosDetail(let sosId, let incoming) = router.presentedSheet {
                    SOSDetailView(familyService: container.familyService,
                                  entitlement: container.entitlement,
                                  mapViews: container.mapViews,
                                  mapService: container.mapService,
                                  router: router,
                                  sosId: sosId, incoming: incoming)
                    // 高度贴合内容：detent 由 SOSDetailView 内的 sheetFitContentHeight 声明；
                    // 宿主级 detent 会覆盖内容内 detent（实测），故此处不再给
                } else if case .sosPick(let rows) = router.presentedSheet {
                    // 「待响应求助」选择器（Task 41；多条待响应经 AppRouter 呈现，R-fam-17）。
                    // 选中一条 → 登记关闭后动作再关——详情弹窗由 onDismiss 消费后呈现，
                    // 不在同一事务里把 presentedSheet 从选择器换成详情（R-fam-16/17）。
                    SOSPickSheet(rows: rows,
                                 onClose: { router.dismissSheet() },
                                 onPick: { sosId in
                                     router.performAfterDismiss(.sosDetail(sosId: sosId))
                                     router.dismissSheet()
                                 })
                    // 高度贴合内容：detent 由 SOSPickSheet 内的 sheetFitContentHeight 声明
                } else if case .statsInfo = router.presentedSheet {
                    StatsInfoSheet(onClose: { router.dismissSheet() })
                } else if case .placeCard(let context) = router.presentedSheet {
                    PlaceCardSheet(context: context, mapViews: container.mapViews,
                                   onClose: { router.dismissSheet() })
                } else if case .greet(let context) = router.presentedSheet {
                    GreetSheet(context: context, familyService: container.familyService,
                               onClose: {
                                   router.dismissSheet()
                                   router.notifyMessageStateChanged()   // 发出后 feed 立即显示新条目
                                   router.showToast("已向\(context.name)发送问候")   // 自拟（原型「已模拟…」为审核文案）
                               })
                } else if case .peace(let context) = router.presentedSheet {
                    PeaceSheet(context: context, familyService: container.familyService,
                               onClose: {
                                   router.dismissSheet()
                                   router.notifyMessageStateChanged()   // 发出后 feed 立即显示新条目
                                   router.showToast("已向\(context.name)报平安")   // 自拟
                               })
                } else if case .reply(let context) = router.presentedSheet {
                    ReplySheet(context: context, familyService: container.familyService,
                               onClose: {
                                   router.dismissSheet()
                                   router.notifyMessageStateChanged()   // row=29：卡片立即翻转为「已回复」
                                   router.showToast("已回复")   // 自拟
                               })
                } else if case .dial(let context) = router.presentedSheet {
                    DialSheet(context: context,
                              onClose: { router.dismissSheet() },
                              onCall: { DialCenter.placeCall(phone: context.phone, router: router) })
                } else if case .noPhone(let context) = router.presentedSheet {
                    NoPhoneSheet(context: context, onClose: { router.dismissSheet() })
                } else if case .memberBenefits = router.presentedSheet {
                    // R-48-20：小信息弹层高度贴合内容——detent 由内容视图内的
                    // sheetFitContentHeight 声明；宿主级 .medium 会覆盖内容内 detent（实测），
                    // 故此处不再给 detent
                    MemberBenefitsSheet(onClose: { router.dismissSheet() })
                } else if case .subscriptionManage = router.presentedSheet {
                    SubscriptionManageSheet(
                        pay: container.payService,
                        weeklyProductID: container.spec.monetization?.weekly_product_id ?? "",
                        yearlyProductID: container.spec.monetization?.yearly_product_id ?? "",
                        legacyLifetimeProductID: container.spec.monetization?.lifetime_product_id ?? "",
                        onClose: { router.dismissSheet() },
                        onOpenFailed: { router.showToast("未能打开订阅管理，请稍后重试") })
                        // 高度贴合内容：detent 由 SubscriptionManageSheet 内的 sheetFitContentHeight 声明
                } else if case .feedback = router.presentedSheet {
                    FeedbackSheet(
                        model: FeedbackModel(
                            fields: container.spec.support?.feedback?.fields ?? FeedbackForm.builtInFields,
                            zhongtai: container.zhongtai,
                            onSubmitResult: { result in
                                // 成功（nil）→ 弹「反馈已提交」；失败（非 nil）→ 表单内已展示，不重复 toast。
                                // 强捕获（收尾 Task 44）：闭包随弹层释放，router 不反向持有它，无环；
                                // 原显式 [weak router] 与外层隐式强捕获混合触发 Release 的
                                // #ImplicitStrongCapture 警告，语义相同就统一成强捕获。
                                if result == nil {
                                    router.showToast(FeedbackForm.fallbackSuccessToast)
                                }
                            }),
                        onClose: { router.dismissSheet() })
                        .presentationDetents([.medium, .large])
                } else if case .about = router.presentedSheet {
                    // R-48-20：同 memberBenefits——detent 由内容内 sheetFitContentHeight 声明
                    AboutSheet(onClose: { router.dismissSheet() })
                }
            }
            .onAppear { router.sheetDidAppear() }
            // R-48-11（WP-C）：路由级弹层宿主统一实底白色面板——半透明重模糊透出底层
            // 红色 SOS 元素形似污渍（无电话 / 报平安 / 统计口径等）。全 App 弹层共用
            // 样式的唯一出处就是本 sheet 宿主，按简报只动这一处修饰符；个别本地嵌套
            // 弹层（邀请二维码）在各自 body 内另调用 sheetOpaquePanel()。
            .sheetOpaquePanel()
            // R-fam-16 toast 投射：sheet 呈现期间根视图底部的 toast 被盖住（overlay 层级
            // 低于任何 sheet）——同一文案投射到 sheet 顶部让面板内「已复制邀请码」、弹层内
            // 「已保存二维码图片」、.openPanel 的「订阅成功，现在可以邀请家人加入」可见；
            // 4 秒计时仍由根视图既有的 .task(id: toast) 控制，这里只负责可见。
            .overlay(alignment: .top) {
                if let toast = router.toast {
                    // Task 33 修复轮并入项（Task 32 修复轮复审）：投射层只负责可见，
                    // 不参与命中与无障碍树——长提示（「订阅成功，现在可以邀请家人加入」）
                    // 会与面板/弹层右上角的关闭按钮重叠并吞掉点击，VoiceOver 也会对同一
                    // 提示双份播报。根视图底部的原实例不动（唯一的无障碍播报来源）。
                    ToastBannerView(text: toast)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
        .fullScreenCover(isPresented: Binding(
            // 修复轮对称门控（审查 O5）：警示层在屏时请求订阅页先延后到层关闭之后
            //（当前无可达触发方，Task 42 接推送后可能出现在屏警示层上拉订阅页）
            get: { router.presentedPaywall != nil && !router.sheetOnScreen && !router.sosAlertOnScreen },
            set: { presented in
                if !presented, router.presentedPaywall != nil {
                    router.finishPaywall(outcome: .dismissed)   // 仅订阅页自带 dismiss 时兜底
                }
            }
        ), onDismiss: {
            router.paywallDidDismiss()
        }) {
            if let source = router.presentedPaywall {
                container.paywallContent(source, { outcome in
                    router.finishPaywall(outcome: outcome)
                })
                .onAppear { router.paywallDidAppear() }
                // 订阅页不做 toast 投射（R-iOS-24：订阅页内不弹成功提示）
            }
        }
        // R-rt-7 + R-rt-11：SOS 全屏警示层（区别于订阅页的另一个 fullScreenCover）。
        // binding 的 get 同时受 !paywallOnScreen（R-rt-7：订阅页在屏时到达的 SOS 只登记，
        // 订阅页 onDismiss 后自动放行）、!sheetOnScreen（R-rt-11：在屏 sheet 上不叠层）与
        // localSheetOnScreen == 0（Task 41 已知坑：不经 AppRouter 的本地弹层不置
        // sheetOnScreen，经计数登记口延后）门控——全部只靠门控条件，无任何延迟；
        // onDismiss 维护第三在屏标志。
        .fullScreenCover(isPresented: Binding(
            get: { router.sosAlert != nil && !router.paywallOnScreen && !router.sheetOnScreen
                && router.localSheetOnScreen == 0 },
            set: { presented in
                if !presented, router.sosAlert != nil {
                    router.dismissSOSAlert(reason: .later)   // 交互式关闭兜底，视同「稍后处理」
                }
            }
        ), onDismiss: {
            router.sosAlertDidDismiss()
        }) {
            if let alert = router.sosAlert {
                SOSAlertView(senderName: alert.senderName,
                             senderRole: nil,   // 推送不带角色；显示名足够（原型 sos-person 行的 role 为示例数据）
                             senderAvatarURL: alert.senderAvatarURL,
                             senderAvatarId: alert.senderAvatarId,
                             senderPlaceholderSlot: alert.senderPlaceholderSlot,
                             onProcess: {
                                 router.dismissSOSAlert(reason: .handle)
                                 router.presentSOS(sosId: alert.sosId, incoming: true)
                             },
                             onCall: {
                                 router.dismissSOSAlert(reason: .call)
                                 container.sosCall(for: alert.sosId)
                             },
                             onLater: { router.dismissSOSAlert(reason: .later) })
                             .onAppear { router.sosAlertDidAppear() }
            }
        }
        .onAppear {
            // Task 33：扫码弹层上下文工厂（幂等只装配一次；闭包捕获 StateObject 的 flow，
            // 每次取值都是同一实例）。订阅续接 openScanner 经它构造含回调的上下文。
            if container.router.scanContextProvider == nil {
                container.router.scanContextProvider = { [flow] in
                    JoinScanContext(onDecoded: { raw in flow.scanned(raw) },
                                    onManualInput: {
                                        router.dismissSheet()
                                        router.familyFlow = .joinCode
                                    })
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = router.toast {
                ToastBannerView(text: toast)
                    .task(id: toast) {
                        try? await Task.sleep(nanoseconds: 4_000_000_000)   // 轻提示 4 秒自动消失
                        if router.toast == toast { router.toast = nil }
                    }
            }
        }
        // V4.12.2 通知分级：普通互动的底栏轻提示（标题+正文；4 秒自动消失，可点关闭）
        .overlay(alignment: .bottom) {
            if let item = router.interactionToast {
                ToastBannerView(text: item.title + "\n" + item.message)
                    .task(id: item.seq) {
                        try? await Task.sleep(nanoseconds: 4_000_000_000)
                        if router.interactionToast?.seq == item.seq { router.interactionToast = nil }
                    }
                    .onTapGesture { router.interactionToast = nil }
            }
        }
        .overlay(alignment: .top) {
            if let notice = router.notice {
                NoticeBannerView(context: notice, onClose: { router.notice = nil })
                    .task(id: notice) {
                        try? await Task.sleep(nanoseconds: 4_000_000_000)   // spec §5.7：4 秒自动消失
                        if router.notice == notice { router.notice = nil }
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onOpenURL { url in
            // Task 42（天枢接入缺口收口）：归因深链转发——包名 scheme `com.hxwl.zaizem://…`
            // 同时是巨量/广点通的广告 deeplink 通道。对任意 scheme 先转发归因采集（天枢文档
            // 2.6：排在其他归因处理前），再走下面的邀请 guard（两道 guard 原样保留在其后）；
            // 参考工程 ShellRootView.swift 同款写法。解析/上报失败均静默（采集失败不影响业务）。
            #if canImport(AdsJuliang)
            JuliangAttribution.handleOpenURL(url)   // 巨量 deeplink clickid 采集（天枢文档 2.6）
            #endif
            #if canImport(AdsGDT)
            GDTAttribution.logStartApp(url: url)    // 广点通融合归因：任意唤起上报 START_APP
            #endif
            // Task 33：邀请深链（zaizhema://invite?code= 与包名 scheme；InviteCodeParser
            // 兼容纯码/链接/夹码文本）。未加入家庭 → 进加入流程并预填码；已加入 → toast；
            // 解析失败静默忽略。
            // Task 33 审查 Important-4（控制方并入修复轮）：包名 scheme `com.hxwl.zaizem`
            // 同时是巨量广告的 deeplink 通道（透传 clickid），而 clickid 几乎必含 ≥6 位连续
            // 数字、`InviteCodeParser.parse` 对 URL 无 host 校验且对非纯数字文本兜底截 6 位码
            // ——不校验 host 会把广告归因链接误当邀请链接（未加入用户被拉进加入流程、已加入
            // 用户误弹「你已在这个家庭中」）。两种邀请链接的 host 都是 `invite`，只认它。
            guard url.host?.lowercased() == "invite" else { return }
            // Task 32 修复轮配套：启动早期（会话态还是 `.unknown`，bootstrap 未完成）到达的
            // 邀请深链静默忽略——宿主条件（familyFlow != nil 强制渲染流程宿主）下若此时进
            // 加入流程，已在家庭的用户会被留在「输入邀请码」页。
            guard session.state != .unknown else { return }
            guard let code = try? InviteCodeParser.parse(url.absoluteString) else { return }
            if session.state.showsUnjoinedHome {
                router.openJoinFlow(prefill: code)   // 深链进入加入流程并预填码
            } else {
                router.showToast("你已在这个家庭中")   // 服务端 9024 同家庭文案（已加入态）
            }
        }
    }

    /// 主流程：家庭流程宿主优先——createFamily/joinFamily 成功后会话已是 `.inFamily`
    ///（快照先于页面切换落地），建家成功页/欢迎加入页必须仍由宿主渲染；只有
    /// `exitFamilyFlow()` 把 `familyFlow` 置 nil 后才自然落等待页/按角色首页
    ///（Task 32 修复轮 C-1：只按 `showsUnjoinedHome` 判定会把流程宿主整体移出层级，
    /// 建家成功页不可达）。已加入且不在流程页时按角色分流（Task 34；R-fam-20 起成员数
    /// 只在栈内分流根内容、不再各建一条栈——两条 NavigationStack 都注册同一套
    /// HomeRoute 目的地，父母端（单人等待页 / 多人首页）与子女端（三 Tab：守护 /
    /// 动态 / 我的，等待期也走三 Tab 外壳）在单人 / 多人下都能进家庭设置与「我的」。
    @ViewBuilder private var mainContent: some View {
        // 测试反馈（12.22 表 row=21）：冷启动 bootstrap 未出结论（.unknown）时
        // `showsUnjoinedHome` 为 true，会先闪一帧「创建家庭」页再切到家庭首页——
        // 已有家庭的用户观感是「打开 App 闪创建页」。.unknown 期间改渲染中性加载页，
        // 会话结论（匿名→noFamily / 快照→inFamily）落地后再进对应首页。
        // 网络失败停在 .unknown 时由 NetworkMonitor.onPathSatisfied 重试 bootstrap。
        if session.state == .unknown {
            ZStack {
                GuardianTheme.background.ignoresSafeArea()
                ProgressView()
            }
        } else if session.state.showsUnjoinedHome || router.familyFlow != nil {
            UnjoinedFlowView(model: flow, router: router)
        } else if case .inFamily(let role) = session.state {
            if role == .parent {
                NavigationStack(path: $router.homePath) {
                    // R-fam-20：单人（等待页）/ 多人（首页）在同一栈里按成员数分流根内容
                    // ——成员数 1 ↔ 2 变化（家人加入 / 移出最后一位家人）时只换根内容，
                    // NavigationPath 与栈上已推入的二级页不重建（如在设置页移出家人，
                    // 设置页留在栈顶、底下换等待页）。
                    Group {
                        if session.snapshot.map({ $0.members.count <= 1 }) ?? true {
                            WaitHomeView(role: .parent,
                                         familyName: session.snapshot?.family.name ?? "家庭",
                                         isOwner: session.snapshot?.family.isOwner ?? true,
                                         onInviteTap: { flow.inviteTapped(origin: .homeButton) },
                                         onAddMemberTap: { flow.inviteTapped(origin: .homeButton) },
                                         memberName: session.snapshot?.me.displayTitle ?? "家人",
                                         memberAvatarURL: container.familyService.avatarURL(session.snapshot?.me.avatarUrl ?? ""),
                                         memberAvatarId: session.snapshot?.me.avatarId,
                                         memberPlaceholderSlot: session.snapshot?.me.placeholderSlot ?? 0,
                                         onOpenSettings: { router.homePath.append(HomeRoute.familySettings) },
                                         onOpenProfile: { router.homePath.append(HomeRoute.profile) })
                        } else {
                            ParentHomeView(familyService: container.familyService,
                                           entitlement: container.entitlement,
                                           router: router,
                                           sosLocation: {
                                               // Task 41：发送 SOS 时取最新定位（GCJ-02，与服务端、
                                               // 地图同口径）；ts = 定位时刻（修复轮订正，服务端
                                               // 「求助时的位置」时间即真实定位时间）；无定位返回
                                               // nil → 服务端 hasLocation=false
                                               container.locationService.latestFix.map {
                                                   (lat: $0.lat, lng: $0.lng, acc: $0.acc, ts: $0.ts)
                                               }
                                           },
                                           onInviteTap: { flow.inviteTapped(origin: .homeButton) },
                                           onOpenSettings: { router.homePath.append(HomeRoute.familySettings) },
                                           onOpenProfile: { router.homePath.append(HomeRoute.profile) })
                        }
                    }
                    .navigationDestination(for: HomeRoute.self) { route in
                        homeRouteDestination(route)
                    }
                }
            } else {
                // R-fam-23：底栏改为占位的根内容（原型 child.html:72 底栏在滚动容器之外、
                // 占自己的高度）——不再盖住各 Tab 滚到底的最后一行与 ChildHomeView 经
                // safeAreaInset 挂的 BottomUnlockBar（过期态续费入口贴在底栏上方）；
                // 推入二级页时根内容整体被目的地覆盖，底栏自然消失，无需按 homePath 显隐。
                NavigationStack(path: $router.homePath) {
                    VStack(spacing: 0) {
                        tabContent
                        ChildTabBar(router: router)
                    }
                    // 子女端与父母端共用同一条 homePath，二级目的地（家庭设置 / 我的，
                    // Task 35/36 的围栏、久未出门、家庭消息）也在这条栈上推入——iOS 16
                    // 对 NavigationPath 里未注册目的地的类型是静默不推（只有运行时日志），
                    // 根内容必须同样注册 navigationDestination（控制方通知补注册）。
                    // R-fam-20：等待期也走这套三 Tab 外壳（tabContent .home 按成员数分流）。
                    .navigationDestination(for: HomeRoute.self) { route in
                        homeRouteDestination(route)
                    }
                }
            }
        }
    }

    /// 子女端三 Tab 内容（动态 Tab 在实时业务阶段接入——本阶段占位；我的已由 Task 35 接入）。
    /// 守护 Tab 按成员数分流（R-fam-20）：单人 → 等待页（原型 waitingPage 各 Tab 照常可用，
    /// 头部仅齿轮、「我的」由 Tab 承担——onOpenProfile 不传）；多人 → 既有 ChildHomeView。
    @ViewBuilder private var tabContent: some View {
        switch router.selectedTab {
        case .home:
            if session.snapshot.map({ $0.members.count <= 1 }) ?? true {
                WaitHomeView(role: .child,
                             familyName: session.snapshot?.family.name ?? "家庭",
                             isOwner: session.snapshot?.family.isOwner ?? false,
                             onInviteTap: { flow.inviteTapped(origin: .homeButton) },
                             onAddMemberTap: { flow.inviteTapped(origin: .homeButton) },
                             memberName: session.snapshot?.me.displayTitle ?? "家人",
                             memberAvatarURL: container.familyService.avatarURL(session.snapshot?.me.avatarUrl ?? ""),
                             memberAvatarId: session.snapshot?.me.avatarId,
                             memberPlaceholderSlot: session.snapshot?.me.placeholderSlot ?? 0,
                             onOpenSettings: { router.homePath.append(HomeRoute.familySettings) })
                // R-fam-23：底栏已改占位布局，76pt 避让补丁删除（R-fam-20 曾加）。
            } else {
                ChildHomeView(familyService: container.familyService,
                              entitlement: container.entitlement,
                              mapViews: container.mapViews,
                              mapService: container.mapService,
                              router: router,
                              onInviteTap: { flow.inviteTapped(origin: .homeButton) },
                              onOpenSettings: { router.homePath.append(HomeRoute.familySettings) },
                              onOpenProfile: { router.selectedTab = .profile })
                // V4.12.5 L 组：旧「父母已关闭定位」10 分钟静止提示（row=51）取消——定位关 / 失联 /
                // 断网统一由服务端 latest=nil → LocationUnavailableCard 承接，不在客户端按时间猜原因。
            }
        case .activity:
            if session.snapshot.map({ $0.members.count <= 1 }) ?? true {
                // 等待态动态 Tab（原型 family.html waitingPage：wait-header 页头 + wait-extra 卡）；
                // 页头与 ActivityView 自己的顶栏同款（「动态」，不另起一套）。
                VStack(spacing: 0) {
                    HStack {
                        Text("动态")
                            .font(.system(size: 25, weight: .medium))
                            .foregroundColor(GuardianTheme.textPrimary)
                        Spacer()
                    }
                    .padding(.horizontal, GuardianTheme.hMargin)
                    .padding(.vertical, 8)
                    VStack(spacing: 12) {
                        Text("暂无家庭动态")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundColor(GuardianTheme.textPrimary)
                        Text("家人加入后，可在这里查看近 7 天守护概况与动态。")
                            .font(.system(size: 14))
                            .foregroundColor(GuardianTheme.textSecondary)
                            .multilineTextAlignment(.center)
                        if session.snapshot?.family.isOwner ?? false {
                            Button {
                                flow.inviteTapped(origin: .homeButton)
                            } label: {
                                Text("邀请家人加入")
                            }
                            // 与 WaitHomeView 的邀请按钮同一类型（Task 39 修复轮：InvitePrimaryStyle
                            // 公开，替换手写样式，补上按压反馈）
                            .buttonStyle(InvitePrimaryStyle())
                            .padding(.top, 6)
                            .accessibilityIdentifier("activity.waitInvite")
                        } else {
                            Text("等待创建家庭的家人邀请更多家人加入")
                                .font(.system(size: 13))
                                .foregroundColor(GuardianTheme.textSecondary)
                                .padding(.top, 6)
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("activity.waitCard")
                }
                // 12.31 表 row 62：等待态动态页顶部（状态栏 + 页头）此前无背景，露出窗口白底，
                // 页面主体是 F2EEF9 紫底——背景须挂在最外层并 ignoresSafeArea 通顶。
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(GuardianTheme.background.ignoresSafeArea())
            } else {
                ActivityView(familyService: container.familyService,
                             entitlement: container.entitlement,
                             session: container.session,
                             router: router,
                             placeLookup: { placeId in
                                 container.session.snapshot?.places.first(where: { $0.id == placeId })
                             },
                             replyEligibility: { container.replyEligibility(for: $0) })
            }
        case .profile:
            // 子女端 Tab 形态（无返回）；父母端的「我的」走 homeRouteDestination 推入
            ProfileView(session: container.session,
                        familyService: container.familyService,
                        entitlement: container.entitlement,
                        router: router,
                        onPaywall: { router.presentPaywall(source: .profileVip) },
                        onOpenLegal: { router.present(sheet: .legal($0)) })
        }
    }

    /// 父母端二级路由目的地（Task 36：围栏 / 久未出门 / 家庭消息 / 地点编辑；
    /// familySettings / profile / parentFeed 分别在 Task 35 / 35 / 34 落地）
    @ViewBuilder private func homeRouteDestination(_ route: HomeRoute) -> some View {
        switch route {
        case .parentFeed:
            ParentFeedView(familyService: container.familyService,
                           entitlement: container.entitlement, router: router,
                           placeLookup: { placeId in
                               container.session.snapshot?.places.first(where: { $0.id == placeId })
                           },
                           replyEligibility: { container.replyEligibility(for: $0) })
        case .familySettings:
            FamilySettingsView(session: container.session,
                               familyService: container.familyService,
                               entitlement: container.entitlement,
                               router: router,
                               onInviteTap: { flow.inviteTapped(origin: .panel) },
                               locationCoordinator: container.locationCoordinator)
        case .profile:
            ProfileView(session: container.session,
                        familyService: container.familyService,
                        entitlement: container.entitlement,
                        router: router,
                        onPaywall: { router.presentPaywall(source: .profileVip) },
                        onOpenLegal: { router.present(sheet: .legal($0)) },
                        onOpenSettings: { router.homePath.append(HomeRoute.familySettings) })
        case .fences:
            FencesView(familyService: container.familyService,
                       entitlement: container.entitlement,
                       mapService: container.mapService,
                       mapViews: container.mapViews,
                       router: router)
        case .inactivity:
            InactivityView(familyService: container.familyService,
                           entitlement: container.entitlement,
                           router: router,
                           isCreator: container.familyService.isOwner)
        case .familyMessages:
            FamilyMessagesView(familyService: container.familyService, router: router)
        case .placeEdit(let placeID, let isHome):
            // R-47-2：新增 / 待设置坐标时的初始地图中心按序取——家庭「家」的坐标 →
            // 成员最新位置里 ts 最新的点 → nil（PlaceEditView 回落自拟默认中心）。
            // searchPOI(near: center) 以初始中心为「附近」基准，恒用默认中心会让
            // 北京以外的用户搜到偏向北京的结果。
            let snapshot = container.familyService.snapshot
            // 家与成员点都先 compactMap 出「成对非空」的候选，避免强制解包。
            let homePlace = snapshot?.places.first(where: { $0.isHome }).flatMap { place in
                place.lat.flatMap { lat in place.lng.map { lng in
                    PlaceForm.CenterCandidate(latitude: lat, longitude: lng)
                } }
            }
            let memberLatests = (snapshot?.members.compactMap(\.latest) ?? []).map {
                PlaceForm.LatestLocationCandidate(latitude: $0.lat, longitude: $0.lng, ts: $0.ts)
            }
            let initialCenter = PlaceForm.initialCenter(home: homePlace, memberLatests: memberLatests)
            PlaceEditView(familyService: container.familyService,
                          mapService: container.mapService,
                          mapViews: container.mapViews,
                          router: router,
                          place: placeID.flatMap { id in
                              snapshot?.places.first(where: { $0.id == id })
                          },
                          isHome: isHome,
                          initialCenter: initialCenter.map {
                              MapCoordinate(latitude: $0.latitude, longitude: $0.longitude)
                          })
        case .track(let userId, let memberName):
            TrackView(familyService: container.familyService,
                      entitlement: container.entitlement,
                      mapViews: container.mapViews,
                      mapService: container.mapService,
                      router: router,
                      userId: userId,
                      memberName: memberName,
                      places: container.session.snapshot?.places ?? [])
        }
    }

    /// App工厂 §8：不要用 @State 代替 @AppStorage（否则每次冷启都走引导）。
    @AppStorage("finishedOnboarding") private var finishedOnboarding = false

    #if DEBUG
    /// 弹层样式走查捷径（仅 DEBUG + --ui-test）：`--ui-test-open-sheet <name>` 在主流程
    /// 且会话已入家庭（首页已切到已加入态）后自动弹指定路由级弹层，只弹一次。
    /// 由 onChange(of: bootState.stage) 与 onChange(of: session.state) 两处调用——
    /// stage 到 .main 时 dev-login 往往还没完成（session 还是 .unknown，弹层拉数据会失败），
    /// 要等会话态落 .inFamily 再弹。配合 `simctl launch … && simctl io screenshot`
    /// 走查弹层高度/留白（xcodebuild 的 test plan 在本机 Xcode 26.1 下读不到，
    /// UI 测试跑不起来时的替代路径）。
    private func presentOpenShortcutSheetIfReady() {
        guard !openShortcutConsumed, let name = UITestSupport.openSheetName,
              case .inFamily = session.state,
              let sheet = UITestSupport.debugSheet(named: name) else { return }
        openShortcutConsumed = true
        router.present(sheet: sheet)
    }
    #endif
}

/// 轻提示条（半透明黑底白字；4 秒自动消失由 RootView 的 task 控制）。
/// 测试反馈（12.29 表 row=39）：此前纯白底 + 深色字，与 App 浅底色融为一体看不见；
/// 改为 72% 黑底白字（iOS 系统 HUD 口径），任何页面底色上都能看清。
struct ToastBannerView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundColor(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.black.opacity(0.72))
            )
            .padding(.bottom, 48)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("toast.banner")
    }
}

/// Splash（V4.11 马甲工厂动效版：开机加载图 → 启动视频播放一次 → 停帧品牌画面 + 应用层
/// 白色胶囊「开始」）。
///
/// 动效口径（motion.json / index.html）：
///   · 先显示开机加载图 splash-load.png（MotionAssets.splashLoadImageName）——视频首帧
///     就绪前不闪白；
///   · 紧接着播放启动视频 `Resources/Motion/splash.mp4`（1320×2868，3.6 秒，单次播放）：
///     照片先出现，标识与标题 0.8 秒内渐入、房屋图标呼吸，播完停在最后一帧（品牌画面）；
///   · 减少动效 / 播放失败 / 仅静态图环境回退静态启动备用图 splash.png（SplashStill，
///     带完整品牌画面，无按钮）；
///   · 视频不含「开始」按钮：白色胶囊按钮由应用层绘制（底部 26 + 安全区、左右 22、
///     高 48、#5C4891 字）。
///
/// 放行策略不变（R-48-1 修订，分支只在 BootFlow reducer、本视图不按用户类型分支）：
/// 首次启动停在启动页等点击「开始」；回访用户（引导已完成）权益就绪 / 1.5 秒超时自动
/// 进主流程，按钮恒渲染恒可点。
struct SplashView: View {
    let onStart: () -> Void

    var body: some View {
        // 整页按 440×956 设计稿坐标：外层整体 ignoresSafeArea，按钮底边距取设计稿的
        // 2.4%（≈26pt，物理屏底）——素材副标题结束于 88.7%，设计稿按钮区就在其下方；
        // 若再叠安全区下边距（+34）按钮会顶到副标题上（2026-12-21 模拟器截图实证）。
        // 按钮 48pt 高、底距 26pt，仍在 Home 指示条（底部约 8–13pt）之上。
        ZStack(alignment: .bottom) {
            GuardianTheme.background
            // 整页启动动效（加载图占位 → 视频单次播放 → 停帧；降级见视图头注释）
            MotionBackdrop(asset: MotionAssets.splash,
                           placeholder: MotionAssets.splashLoadImageName,
                           contentMode: .fit)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("在这儿吗，距离再远，关心都在")
                .accessibilityAddTraits(.isStaticText)
                .accessibilityIdentifier("splash.brand")
            Button(action: onStart) {
                Text("开始")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(GuardianTheme.textPurple)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 48)
                    .background(Capsule().fill(Color.white))
                    .shadow(color: Color(red: 24 / 255, green: 16 / 255, blue: 38 / 255).opacity(0.22),
                            radius: 10, x: 0, y: 6)
            }
            .accessibilityIdentifier("splash.start")
            .padding(.horizontal, 22)
            .padding(.bottom, 26)   // 设计稿 2.4% / 原型 .splash-content margin-bottom 26
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("splash.root")
    }
}

/// 占位引导与主流程占位已由 Task 27 移除（OnboardingFlow 与骨架页接管）。
