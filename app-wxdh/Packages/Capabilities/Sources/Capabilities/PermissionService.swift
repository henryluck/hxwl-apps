import AppTrackingTransparency
import CoreKit
import Foundation
import UIKit
import UserNotifications

// MARK: - 权限统一编排（网络/通知/ATT/定位）
//
// 需求时序（导航类 App，2026-12-30 调整）：
//   1. ATT 弹窗：**启动 App 立刻申请**（ShellRootView.onAppear 即跑），不再等 splash/引导/
//      订阅页结束。runIfNeeded 内部先等 App 回到 active 再弹。
//   2. 通知权限：ATT 之后立刻弹（系统限制一次只显示一个系统弹窗，串行排队）。
//   3. 定位权限：不在这里弹——宿主在首页真正可见（引导走完、订阅页/挽留页均未显示）时发
//      `.homeDidBecomeVisible`，NavKit 收到且本流程（ATT/通知）已结束才调 LocationService.requestAuthorization()。
//      弹窗因此落在首页上，不会压在引导页/订阅页上（2026-12-31 调整）。
//   4. 网络权限：iOS 无「网络权限弹窗」（蜂窝数据开关在系统设置，国内设备联网弹窗由
//      系统在首次网络请求时自动触发），无需代码索权。
//
// 只在首次（未决定时）真正弹窗；已授权/已拒绝的静默返回，避免重复打扰。

// MARK: - ATT 授权状态

public enum TrackingAuthStatus: Equatable {
    case notDetermined   // 未询问：需要弹窗
    case allowed         // authorized
    case denied          // 拒绝
    case restricted      // 受限（家长控制等）
    case unsupported     // iOS < 14 或无 ATTrackingManager（理论不可达）

    public var needsRequest: Bool { self == .notDetermined }
}

// MARK: - 通知授权状态

public enum NotificationAuthStatus: Equatable {
    case notDetermined
    case allowed
    case denied
    case provisional    // 静默推送（不弹窗的临时授权）

    public var needsRequest: Bool { self == .notDetermined }
}

// MARK: - 单项权限服务

public enum PermissionService {

    // MARK: ATT（App Tracking Transparency）

    /// 当前 ATT 状态（读缓存值，不触发弹窗）
    public static var trackingStatus: TrackingAuthStatus {
        guard #available(iOS 14, *) else { return .unsupported }
        switch ATTrackingManager.trackingAuthorizationStatus {
        case .notDetermined: return .notDetermined
        case .authorized: return .allowed
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .notDetermined
        }
    }

    /// 请求 ATT 授权。非 notDetermined 状态直接返回当前结果，不弹窗。
    @discardableResult
    public static func requestTracking() async -> TrackingAuthStatus {
        guard #available(iOS 14, *) else { return .unsupported }
        // 弹窗前再读一次实时状态（启动早期偶发读到缓存 notDetermined 的竞态）
        guard ATTrackingManager.trackingAuthorizationStatus == .notDetermined else {
            return trackingStatus
        }
        let status = await withCheckedContinuation { cont in
            ATTrackingManager.requestTrackingAuthorization { resp in
                cont.resume(returning: resp)
            }
        }
        switch status {
        case .notDetermined: return .notDetermined
        case .authorized: return .allowed
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .notDetermined
        }
    }

    // MARK: 通知

    /// 当前通知授权状态（不触发弹窗）
    public static var notificationStatus: NotificationAuthStatus {
        let center = UNUserNotificationCenter.current()
        // notificationSettings 是同步 API（回调立即返回缓存）
        var result = NotificationAuthStatus.notDetermined
        let semaphore = DispatchSemaphore(value: 0)
        center.getNotificationSettings { s in
            switch s.authorizationStatus {
            case .notDetermined: result = .notDetermined
            case .authorized, .ephemeral: result = .allowed
            case .provisional: result = .provisional
            case .denied: result = .denied
            @unknown default: result = .notDetermined
            }
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 1)
        return result
    }

    /// 请求通知授权（alert + sound + badge）。非 notDetermined 直接返回当前结果，不弹窗。
    @discardableResult
    public static func requestNotification() async -> NotificationAuthStatus {
        let current = await withCheckedContinuation { (cont: CheckedContinuation<NotificationAuthStatus, Never>) in
            UNUserNotificationCenter.current().getNotificationSettings { s in
                switch s.authorizationStatus {
                case .notDetermined: cont.resume(returning: .notDetermined)
                case .authorized, .ephemeral: cont.resume(returning: .allowed)
                case .provisional: cont.resume(returning: .provisional)
                case .denied: cont.resume(returning: .denied)
                @unknown default: cont.resume(returning: .notDetermined)
                }
            }
        }
        guard current == .notDetermined else { return current }
        do {
            let granted = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound, .badge])
            return granted ? .allowed : .denied
        } catch {
            return .denied
        }
    }
}

// MARK: - 权限流程编排器
//
/// 串行调度：ATT → 通知 →（发通知让 NavKit 请求定位）。全部静默失败，不影响主流程。
public enum PermissionFlowController {

    /// 是否已跑过权限流程（防止每次冷启动重复弹）。按需在宿主重置。
    private static let storageKey = "factory.permissionFlowCompleted"

    public static var hasCompleted: Bool {
        UserDefaults.standard.bool(forKey: storageKey)
    }

    /// 本会话 ATT/通知权限流程是否仍在进行中（runIfNeeded 已启动但尚未跑完）。
    /// 系统权限弹窗在屏上时 StoreKit 支付确认框无法呈现、`purchase()` 直接返回
    /// `.userCancelled`——购买路径据此决定是否等待后重试（见 PayService.purchase）。
    public static private(set) var isFlowRunning = false

    /// 等待权限流程结束（最多 timeout 秒；流程未在跑时立即返回、零开销）。
    /// 只有流程**确实在跑**时才顺带等 App 回到 active（弹窗收起动画期间仍 inactive，
    /// 此时发起 StoreKit 支付会被吞）；流程没跑时不等 active——模拟器实测 App 冷启后
    /// applicationState 可能长时间读 inactive，无条件等会白等 3s 超时。
    @MainActor
    public static func waitUntilFlowFinished(timeout: TimeInterval = 8) async {
        let wasRunning = isFlowRunning
        let deadline = Date().addingTimeInterval(timeout)
        while isFlowRunning, Date() < deadline {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        if wasRunning { await waitForActiveScene() }
    }

    /// 重置（DEBUG / spec revision 变化重装时用）
    public static func reset() {
        UserDefaults.standard.removeObject(forKey: storageKey)
    }

    /// 执行权限流程：ATT → 通知 → 通知 NavKit 请求定位。
    /// 【2026-12-30】宿主在 ShellRootView.onAppear 启动即调（不再等订阅链路结束）；
    /// 内部先等 App 回到 active 再弹，且只在本会话首次未决时弹。
    @MainActor
    public static func runIfNeeded() async {
        #if DEBUG
        // 联调/截图：PERMISSION_DEBUG_SKIP=1 完全跳过权限流程（含定位通知），仅 DEBUG。
        // 支持环境变量或 UserDefaults(debug.permissionSkip=1)——模拟器自动化场景
        // env 注入不可靠时用 defaults write 兜底。
        if ProcessInfo.processInfo.environment["PERMISSION_DEBUG_SKIP"] == "1"
            || UserDefaults.standard.bool(forKey: "debug.permissionSkip") { return }
        #endif
        guard !hasCompleted else {
            // 已跑过：仍通知 NavKit 补一次定位状态刷新（用户可能在设置里改过）
            NotificationCenter.default.post(name: .permissionFlowDidFinish, object: nil)
            return
        }
        // 【Bug 修复·行7】iOS 15+ 要求 App 处于 active 状态才能弹 ATT；
        // 订阅页关闭动画期间可能仍在 inactive，先等回到前台，否则 requestTracking
        // 直接返回 notDetermined 且不再弹（本次启动 ATT 永远缺席）。
        // isFlowRunning 必须在等 active **之前**置位：等待期（≤3s）内若用户点了购买，
        // 置位太晚会让购买路径误以为流程没在跑而放行，随后 ATT 弹出吞掉支付框。
        isFlowRunning = true
        defer { isFlowRunning = false }
        await waitForActiveScene()
        // 1. ATT（系统一次只显示一个权限弹窗，await 串行保证不叠弹）
        await PermissionService.requestTracking()
        // 2. 通知
        await PermissionService.requestNotification()
        // 3. 定位：发通知，NavKit 收到后调 LocationService.requestAuthorization()
        NotificationCenter.default.post(name: .permissionFlowDidFinish, object: nil)
        UserDefaults.standard.set(true, forKey: storageKey)
    }

    /// 等待 App 回到 active（最多 3s 超时兜底，避免异常态卡死权限链路）
    @MainActor
    private static func waitForActiveScene() async {
        for _ in 0..<30 {
            if UIApplication.shared.applicationState == .active { return }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }
}

public extension Notification.Name {
    /// 权限流程（ATT+通知）走完 → NavKit 收到后请求定位权限
    static let permissionFlowDidFinish = Notification.Name("com.factory.core.permissionFlowDidFinish")
}
