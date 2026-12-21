import Foundation

// MARK: - 父母定位两步授权状态机（Task 37；spec §5.3 / §5.6）
//
// 编排约定（纯状态机；CLLocationManager 调用与预说明弹层由壳层/页面任务接线）：
//   第一步：进入家庭成功（父母身份）→ 弹 explanatory 预说明 → 用户允许 → 请求「使用期间」；
//   第二步：获得「使用期间」授权后 App 第二次回到前台 → 弹预说明 → 允许 → 请求「始终」；
//   任何一步用户拒绝（预说明点「暂不」，或系统框里没有授予权限——含升级框选「保持
//   仅使用期间」）→ declined：此后不再自动弹任何预说明或系统框（R-rt-15），只在家庭
//   设置保留引导入口；declined 之后用户在系统设置里开启定位也保持 declined（不回退
//   grantedWhenInUse），引导行按授权状态由宿主隐藏，上报服务读系统状态自行启停。
// 持久化：整个状态机 Codable，壳层存 UserDefaults（键 zaizhe.location.auth.v1），
// 冷启动先 `reconcile(status:)` 按系统当前授权状态跳过已完成的步骤。

/// 授权状态（CLAuthorizationStatus 的 Foundation 可表达映射；GuardianCore 不 import CoreLocation）
public enum LocationAuthStatus: Equatable, Codable {
    case notDetermined
    case whenInUse
    case always
    case denied
    case restricted
}

/// 状态机对外要求宿主执行的动作
public enum ParentLocationAuthAction: Equatable, Codable {
    /// 无动作
    case none
    /// 弹预说明弹层（step 区分第一步/第二步）
    case showExplain(ParentLocationAuthStep)
    /// 请求「使用期间」（PermissionSequencer.requestParentLocationWhenInUse）
    case requestWhenInUse
    /// 请求「始终」（PermissionSequencer.requestParentLocationAlways）
    case requestAlways
    /// 授权落定 → 启动/更新位置上报
    case startService
}

/// 预说明步骤
public enum ParentLocationAuthStep: Equatable, Codable {
    case whenInUse
    case always
}

/// 两步授权状态机（值类型；事件驱动，见各方法）。
public struct ParentLocationAuthMachine: Equatable, Codable {

    public enum Stage: Equatable, Codable {
        /// 未进入家庭 / 非父母身份
        case notStarted
        /// 预说明弹层展示中，等用户决策
        case awaitingExplain(ParentLocationAuthStep)
        /// 系统授权框已发，等授权回调
        case awaitingSystem(ParentLocationAuthStep)
        /// 第一步已授权，等第二次回前台
        case grantedWhenInUse
        /// 始终授权完成
        case completed
        /// 用户拒绝过（预说明拒绝或系统拒绝）——不再弹系统框，家庭设置保留引导入口
        case declined
    }

    public private(set) var stage: Stage
    public private(set) var foregroundCount: Int

    public init(stage: Stage = .notStarted, foregroundCount: Int = 0) {
        self.stage = stage
        self.foregroundCount = foregroundCount
    }

    /// 家庭设置里的定位引导入口的机器侧条件（declined）。R-rt-15：宿主还需结合系统授权
    /// 状态判断——仅授权不足（`notDetermined` / `denied` / `restricted`）才显示；
    /// declined ∧ 已授权（用户在系统设置里开了定位）时隐藏，上报服务读系统状态自行启停。
    /// 属性本身只回答 `stage == .declined`。
    public var isSettingsGuideNeeded: Bool { stage == .declined }

    /// 冷启动对账：按系统当前授权状态直接落到对应阶段（不弹任何框）。
    /// - `.always` → completed（含 declined 自愈的唯一推进路径：用户在系统设置里升级到始终）；
    /// - `.whenInUse`：`notStarted` / `awaitingSystem(.whenInUse)` → grantedWhenInUse；
    ///   `awaitingSystem(.always)` → declined（R-rt-15：升级框选「保持仅使用期间」= 拒绝
    ///   升级，不再重弹）；`declined` → 保持 declined（R-rt-15 订正 R-rt-14：不回退
    ///   grantedWhenInUse，引导行按授权状态由宿主隐藏）；
    /// - `awaitingSystem(step)` 卡死归位（R-rt-14）：系统授权框期间杀 App、冷启动系统仍是
    ///   notDetermined 时，归位为 awaitingExplain(step)——下次会话状态变化重新弹预说明；
    /// - `.denied/.restricted` → declined（completed 不动）。
    public mutating func reconcile(status: LocationAuthStatus) {
        switch status {
        case .always:
            stage = .completed
        case .whenInUse:
            if stage == .notStarted || stage == .awaitingSystem(.whenInUse) {
                stage = .grantedWhenInUse
            } else if stage == .awaitingSystem(.always) {
                stage = .declined
            }
        case .denied, .restricted:
            if stage != .completed { stage = .declined }
        case .notDetermined:
            if case .awaitingSystem(let step) = stage {
                stage = .awaitingExplain(step)
            }
        }
    }

    /// 进入家庭成功（isParent=false 不启动——子女身份不上报位置）。
    public mutating func familyJoined(isParent: Bool = true) {
        guard isParent else { return }
        guard stage == .notStarted else { return }
        stage = .awaitingExplain(.whenInUse)
    }

    /// 预说明用户点「允许」→ 发系统授权请求。返回要执行的动作。
    @discardableResult
    public mutating func explainAccepted() -> ParentLocationAuthAction {
        switch stage {
        case .awaitingExplain(.whenInUse):
            stage = .awaitingSystem(.whenInUse)
            return .requestWhenInUse
        case .awaitingExplain(.always):
            stage = .awaitingSystem(.always)
            return .requestAlways
        default:
            return .none
        }
    }

    /// 预说明用户点「暂不」→ 拒绝，不再弹系统框。
    public mutating func explainDeclined() {
        if stage == .awaitingExplain(.whenInUse) || stage == .awaitingExplain(.always) {
            stage = .declined
        }
    }

    /// 系统授权请求已发出（记录事实；便于审计与测试断言）。
    public mutating func systemPromptShown() {}

    /// 授权状态回调。返回 startService 表示「已获授权 → 位置上报应处于运行态」。
    @discardableResult
    public mutating func authorizationChanged(_ status: LocationAuthStatus) -> ParentLocationAuthAction {
        switch status {
        case .always:
            stage = .completed
            return .startService
        case .whenInUse:
            if stage == .awaitingSystem(.whenInUse) {
                stage = .grantedWhenInUse
                return .startService
            }
            if stage == .awaitingSystem(.always) {
                // R-rt-15：升级框选「保持仅使用期间」（授权状态不变、无回调）或系统框期间
                // 杀 App 后冷启动首回调 .whenInUse——= 拒绝升级，落 declined，此后不再自动
                // 弹任何预说明或系统框。没有新的授权事实，返回 .none（上报服务读系统状态
                // 自行启停）。
                stage = .declined
                return .none
            }
            if stage == .declined {
                // R-rt-15（订正 R-rt-14）：declined 不回退 grantedWhenInUse；用户在系统设置
                // 里开了定位 → 保持 declined，但上报应处于运行态。
                return .startService
            }
            return stage == .grantedWhenInUse || stage == .completed ? .startService : .none
        case .denied, .restricted:
            if stage != .completed { stage = .declined }
            return .none
        case .notDetermined:
            return .none
        }
    }

    /// App 回到前台。返回 showExplain(.always) = 第二次回前台，弹第二步预说明。
    @discardableResult
    public mutating func foregrounded() -> ParentLocationAuthAction {
        foregroundCount += 1
        guard stage == .grantedWhenInUse else { return .none }
        guard foregroundCount >= 2 else { return .none }
        stage = .awaitingExplain(.always)
        return .showExplain(.always)
    }
}
