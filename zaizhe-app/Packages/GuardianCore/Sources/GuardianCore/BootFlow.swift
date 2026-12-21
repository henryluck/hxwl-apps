import Foundation

// MARK: - 会话状态（Task 26；契约 §9：unknown / notLoggedIn / noFamily / inFamily(role)）

/// 客户端会话三态 + 未知态。定义在 GuardianCore：BootFlow（纯 reducer）与 Capabilities.SessionStore 共用。
public enum SessionState: Equatable {
    /// 尚未完成首次 bootstrap（冷启动极早期）
    case unknown
    /// 无会话令牌或 9021 清会话后
    case notLoggedIn
    /// 已登录但未加入家庭（bootstrap 的 snapshot == nil）
    case noFamily
    /// 已加入家庭（bootstrap 快照）
    case inFamily(role: FamilyRole)

    /// 是否落在「未加入家庭首页」（spec §5.3 根选择：未登录或未加入家庭 → 未加入家庭首页）。
    public var showsUnjoinedHome: Bool {
        switch self {
        case .unknown, .notLoggedIn, .noFamily: return true
        case .inFamily: return false
        }
    }
}

// MARK: - 权益读取面（Task 26 定义、Task 28 实现；契约 §9 声明 + @MainActor 隔离）
//
// @MainActor 是跨计划裁定的补充：Task 28 的 EntitlementStore 与壳层占位实现都是
// @MainActor 类，非隔离协议在本工具链的 Swift 5 语言模式下会产生
// 「conformance crosses into main actor-isolated code」警告。签名（status/isReady）不变。

/// 启动流程与锁态只依赖这个协议；`EntitlementStore`（Task 28）遵循它。
@MainActor
public protocol EntitlementReading: AnyObject {
    var status: SubscriptionStatus { get }
    var isReady: Bool { get }
}

// MARK: - 启动流程 reducer（Task 26；spec §5.3）

/// 启动应呈现的阶段。paywall 只会以 `.afterGuide` 出现（订阅页其余来源由各入口拉起，不经启动流程）。
public enum BootStage: Equatable {
    case splash
    case guides
    case paywall(PaywallSource)
    case main
}

public struct BootState: Equatable {
    public var stage: BootStage
    /// 权益就绪时的三态；nil = 尚未就绪（1.5 秒超时也不弹订阅页——「已订阅不弹订阅页」优先，D4）
    public var entitlement: SubscriptionStatus?
    public var onboardingFinished: Bool
    public var session: SessionState
    /// 权限序列触发标记（RootView 观察后调 PermissionSequencer；只置位一次，幂等由序列器自持）
    public var permissionSequenceRequested: Bool

    public init(stage: BootStage = .splash, entitlement: SubscriptionStatus? = nil,
                onboardingFinished: Bool = false, session: SessionState = .unknown,
                permissionSequenceRequested: Bool = false) {
        self.stage = stage
        self.entitlement = entitlement
        self.onboardingFinished = onboardingFinished
        self.session = session
        self.permissionSequenceRequested = permissionSequenceRequested
    }

    public static let initial = BootState()

    /// 冷启动还原（修复轮 B）：壳层在派发首个事件前把持久引导完成态（UserDefaults
    /// `finishedOnboarding`）同步进来——否则老用户 `onboardingFinished` 恒 false，
    /// 会进 `.guides` 且 `.guidesFinished` 只挂在 onChange(of: finishedOnboarding) 的
    /// 值变化上（已 true 不再变化）→ 永久卡死引导页。
    public static func restored(onboardingFinished: Bool) -> BootState {
        BootState(onboardingFinished: onboardingFinished)
    }
}

public enum BootEvent: Equatable {
    /// 权益就绪（1.5 秒内 EntitlementReading.isReady == true）
    case entitlementReady(SubscriptionStatus)
    /// 1.5 秒到点权益仍未就绪
    case splashTimeout
    /// 启动页「开始」按下（R-48-1：splash 停留到用户显式点击，权益就绪/超时不再自动放行）
    case splashStartTapped
    /// 引导「继续」按下（最后一页；或 Task 26 的占位引导结束）
    case guidesFinished
    /// 订阅页关闭或购买成功（来源恒为 afterGuide）
    case paywallClosed(PaywallOutcome)
    /// SessionStore 状态推进
    case sessionChanged(SessionState)
}

/// 纯 reducer：无副作用、无时钟；时序由壳层 RootView/AppContainer 驱动。
/// 规则（spec §5.3 逐条；规则 1/2 经 R-48-1 及其修订）：
///   1. Splash 等权益就绪，最多 1.5 秒。R-48-1（修订）口径：**首次启动（引导未完成）
///      停留在启动页等用户点「开始」**——权益就绪 / 超时只回填权益、不切阶段；
///      **回访用户（引导已完成）保持原行为**——权益就绪或超时自动进 main，
///      「开始」按钮仍显示可点（`splashStartTapped` 的阶段守卫使自动放行后的点击
///      成为空操作）。迟到权益（R-iOS-35）因阶段守卫只回填、不拽回。
///   2. 点「开始」：首次启动（引导未完成）→ 引导；回访用户 → main（与自动放行同终态）。
///   3. 引导「继续」：未订阅或过期弹订阅页（afterGuide）；已订阅不弹（D4）；
///      权益未知（超时且未就绪）同样不弹——宁可少弹不可误弹已订阅用户。
///   4. 订阅页关闭或购买成功 → main + 权限序列；未弹订阅页时在引导结束直接置权限序列。
///   5. 老用户直达 main 不经 reducer 置权限序列（permissionSequenceRequested 只覆盖
///      「订阅页门关闭」的常规路径）；壳层进入 main 时调用 PermissionSequencer 补偿
///      （修复轮 M-1，R-iOS-40：首启序列未完成——如上次在订阅页期间杀 App——的用户
///      由序列器的进程内标记 + once-per-install 持久标志兜底，一个安装只真正问一轮，
///      且不早于权限门控（`.main` 进入点补偿，R-iOS-40）——
///      序列器的进程内标记保证同一安装不重复弹框，冷启动仍不主动弹任何系统弹窗）。
///   6. sessionChanged 只更新会话（根视图选择用它），不改阶段。
public enum BootFlow {
    public static func reduce(_ state: inout BootState, _ event: BootEvent) {
        switch event {
        case .entitlementReady(let status):
            // R-48-1（修订）：三态恒回填（供引导「继续」的订阅页决策）；仅回访用户
            //（引导已完成）保持原行为——权益就绪自动进主流程。首启用户绝不因权益
            // 就绪自动进引导（停在启动页等点击「开始」）。阶段守卫保证迟到权益
            // 不会把已进引导 / 主流程的用户拽回 .main（R-iOS-35）。
            state.entitlement = status
            if state.stage == .splash, state.onboardingFinished {
                state.stage = .main
            }
        case .splashTimeout:
            // R-48-1（修订）：回访用户超时同样自动进主流程；首启维持停留
            //（只是权益查询窗口结束，三态维持 nil）。
            if state.stage == .splash, state.onboardingFinished {
                state.stage = .main
            }
        case .splashStartTapped:
            // 「开始」恒可点：首启进引导；回访用户已被自动放行时此处 guard 成为空操作
            //（防双击 / 自动放行后按钮残留一帧再点）。
            guard state.stage == .splash else { return }
            state.stage = state.onboardingFinished ? .main : .guides
        case .guidesFinished:
            guard state.stage == .guides else { return }
            switch state.entitlement {
            case .subscribed, nil:
                // 已订阅不弹（D4）；权益未知不弹——直接进入主流程并跑权限序列
                state.stage = .main
                state.permissionSequenceRequested = true
            case .unsubscribed, .expired:
                state.stage = .paywall(.afterGuide)
            }
        case .paywallClosed(let outcome):
            guard case .paywall = state.stage else { return }
            if outcome == .purchased { state.entitlement = .subscribed }
            state.stage = .main
            state.permissionSequenceRequested = true
        case .sessionChanged(let session):
            state.session = session
        }
    }
}
