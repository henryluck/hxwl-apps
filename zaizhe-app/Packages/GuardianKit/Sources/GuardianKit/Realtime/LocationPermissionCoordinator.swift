import Capabilities
import Combine
import CoreKit
import GuardianCore
import SwiftUI
import UIKit

/// 父母定位两步授权编排（Task 37；纯状态机 ParentLocationAuthMachine 的宿主）。
/// 机器整体以 JSON 存 UserDefaults（defaultsKey）；事件源：
///   - onSessionChanged()（RootView onChange(of: session.state)）——进入家庭成功触发第一步；
///   - onForeground()（RootView scenePhase == .active）——第二步计数；
///   - onAuthorizationChanged()（locationService.authorizationStatus 变化）——推进/启停服务；
///   - explainAccepted()/explainDeclined()（LocationExplainSheet 回调）。
@MainActor
public final class LocationPermissionCoordinator: ObservableObject {

    public static let defaultsKey = "zaizhe.location.auth.v1"

    @Published public private(set) var guideNeeded = false

    private let session: SessionStore
    private let permissions: PermissionSequencer
    private let locationService: LocationService
    private let router: AppRouter
    private let defaults: UserDefaults
    private var machine = ParentLocationAuthMachine()
    private var cancellables: Set<AnyCancellable> = []

    /// --ui-test 判据（单一源：UITestMode.isActive，Task 44 6g-2；原 I-2 口径不变）：UI 测试模式下编排器
    /// 不推进状态机、不呈现预说明、不落盘——guideNeeded 恒 false，家庭设置不出现引导行。
    private var uiTestActive: Bool { UITestMode.isActive }

    public init(session: SessionStore, permissions: PermissionSequencer,
                locationService: LocationService, router: AppRouter,
                defaults: UserDefaults = .standard) {
        self.session = session
        self.permissions = permissions
        self.locationService = locationService
        self.router = router
        self.defaults = defaults
        load()
        // 授权状态变化（系统框出结果）→ 状态机推进 + 服务启停。removeDuplicates 在 dropFirst
        // 之前：@Published 对同值赋值也会发射——onAuthorizationChanged 内的
        // refreshAuthorizationStatus()（同值回写）与 publishGuideNeeded 的同值刷新否则会把
        // 订阅变成无限递归（修复轮二随 R-rt-15 加固）；去重后只对真实授权变化响应。
        locationService.$authorizationStatus
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in self?.onAuthorizationChanged() }
            .store(in: &cancellables)
        // 快照变化（地点增删改）→ 重注册围栏。Task 38 起 15 秒轮询每次 apply(snapshot:) 都发
        // 新快照：按 id / 坐标 / 半径等值去抖（M-7），等值时跳过 stop / start 同一批区域。
        session.$snapshot
            .dropFirst()
            .removeDuplicates { Self.fenceKey(of: $0) == Self.fenceKey(of: $1) }
            .sink { [weak self] _ in self?.locationService.registerFenceRegions() }
            .store(in: &cancellables)
        publishGuideNeeded()
    }

    /// 围栏注册键（id / 坐标 / 半径；M-7 去抖的比较口径——围栏监控只依赖这三个字段）。
    /// 用结构体而非元组：元组只有 ≤6 元的自由 `==` 函数、不遵循 Equatable 协议，
    /// 数组 `==` 编不过。
    private struct FenceKey: Equatable {
        let id: Int
        let lat: Double?
        let lng: Double?
        let radius: Int

        init(_ place: Place) {
            id = place.id
            lat = place.lat
            lng = place.lng
            radius = place.radius
        }
    }

    private static func fenceKey(of snapshot: FamilySnapshot?) -> [FenceKey] {
        snapshot?.places.map(FenceKey.init) ?? []
    }

    // MARK: 持久化

    private func load() {
        if uiTestActive {
            // I-2 配套（修复轮二）：coordinator 在 AppContainer.init 构造，早于 boot() 的
            // resetStateIfNeeded()——--ui-test 下直接置空机器：不读、不写 UserDefaults、
            // 不 reconcile，保证 guideNeeded 恒 false、上次运行留下的旧状态（如 declined）
            // 不残留。
            machine = ParentLocationAuthMachine()
            return
        }
        guard let data = defaults.data(forKey: Self.defaultsKey),
              let decoded = try? JSONDecoder().decode(ParentLocationAuthMachine.self, from: data) else {
            machine = ParentLocationAuthMachine()
            return
        }
        machine = decoded
        machine.reconcile(status: locationService.refreshAuthorizationStatus())
    }

    private func save() {
        if let data = try? JSONEncoder().encode(machine) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
        publishGuideNeeded()
    }

    private func publishGuideNeeded() {
        // R-rt-15：引导行 = machine.isSettingsGuideNeeded ∧ 授权不足（notDetermined / denied /
        // restricted）——declined ∧ 已授权（用户在系统设置里开了定位）时隐藏：不再弹预说明，
        // 上报服务读系统状态自行启停。load() / save() 都经这里重新发布；授权变化时机由
        // onAuthorizationChanged 末尾的 save() 覆盖。
        let status = locationService.refreshAuthorizationStatus()
        guideNeeded = machine.isSettingsGuideNeeded
            && !(status == .whenInUse || status == .always)
    }

    // MARK: 事件

    /// session.state 变化：父母身份进入家庭成功 → 第一步预说明（notStarted 才触发）。
    /// --ui-test 下编排器短路（I-2）：不推进状态机、不呈现预说明、不落盘——预说明弹层
    /// 会模态遮挡被测页面；状态机零写入避免持久化残留串到后续用例。服务启停仍交
    /// locationService（其 startIfParent 在 --ui-test 下自带短路）。
    public func onSessionChanged() {
        guard case .inFamily(let role) = session.state, role == .parent else {
            locationService.stop()
            return
        }
        if uiTestActive {
            locationService.startIfParent()
            return
        }
        machine.familyJoined(isParent: true)
        locationService.startIfParent()
        // M-6：step 取自状态机当前阶段（停在第二步时杀 App 冷重启，会话变化仍会走到这里，
        // 必须弹第二步文案、发 requestAlways，而不是硬编码 .whenInUse）。
        if case .awaitingExplain(let step) = machine.stage {
            router.present(sheet: .locationExplain(step))
        }
        save()
    }

    /// App 回前台：第二步计数（grantedWhenInUse 且第二次 → 预说明）。--ui-test 下短路（I-2）。
    /// 测试反馈（12.29 表 row=51 第 2 条）：父母端进入 App 时若定位权限未开，弹提醒去设置
    /// ——与 R-rt-15 不冲突（不弹系统授权框，只弹普通 alert）。每次会话只提醒一次：
    /// 用户点「稍后」后本次运行不再打扰，下次冷启动再提醒。
    public func onForeground() {
        guard !uiTestActive else { return }
        let action = machine.foregrounded()
        if case .showExplain(let step) = action {
            router.present(sheet: .locationExplain(step))
            save()
            return
        }
        save()
        remindIfLocationOff()
    }

    /// 本会话是否已提醒过（用户点「稍后」后不再重复弹）
    private var remindedThisSession = false

    /// 父母 ∧ 定位权限未开（拒绝/受限/未询问且预说明阶段已过）→ 弹「去开启定位」提醒。
    private func remindIfLocationOff() {
        guard !remindedThisSession else { return }
        guard case .inFamily(let role) = session.state, role == .parent else { return }
        guard router.presentedSheet == nil, router.presentedPaywall == nil, router.sosAlert == nil else { return }
        let status = locationService.refreshAuthorizationStatus()
        guard !(status == .whenInUse || status == .always) else { return }
        // 预说明弹层正在等用户决策（awaitingExplain）时不叠加提醒
        if case .awaitingExplain = machine.stage { return }
        remindedThisSession = true
        router.showLocationPermissionReminder("定位权限未开启，家人将看不到你的位置。请到系统设置中开启定位。")
    }

    /// 用户在提醒 alert 上点了「去设置」：跳系统设置并清提醒。
    public func locationReminderOpenSettings() {
        router.locationPermissionReminder = nil
        openSystemSettings()
    }

    /// 用户点了「稍后」：只清提醒，本会话不再弹。
    public func locationReminderDismissed() {
        router.locationPermissionReminder = nil
    }

    /// 授权状态变化：推进状态机 + 服务启停。--ui-test 下短路（I-2 同口径）：UI 测试模式
    /// 不会出现系统授权框、此事件理论上不触发；防御性短路维持「状态机在 UI 测试模式
    /// 零写入」的不变式（guideNeeded 恒 false）。
    public func onAuthorizationChanged() {
        guard !uiTestActive else { return }
        let status = locationService.refreshAuthorizationStatus()
        let action = machine.authorizationChanged(status)
        if action == .startService {
            locationService.startIfParent()
        }
        save()
    }

    /// 预说明「允许」→ 发系统授权请求。
    public func explainAccepted() {
        let action = machine.explainAccepted()
        machine.systemPromptShown()
        router.dismissSheet()
        switch action {
        case .requestWhenInUse:
            permissions.requestParentLocationWhenInUse()
        case .requestAlways:
            permissions.requestParentLocationAlways()
        default:
            break
        }
        save()
    }

    /// 预说明「暂不」→ declined（不再弹系统框，家庭设置保留引导入口）。
    public func explainDeclined() {
        machine.explainDeclined()
        router.dismissSheet()
        save()
    }

    /// 家庭设置的引导入口：跳系统设置（declined 后唯一的开启路径）。
    public func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
