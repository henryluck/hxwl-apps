import CoreLocation
import Foundation
import UserNotifications

/// 权限顺序编排（Task 26；spec §5.3：订阅页关闭后先请求通知，通知出结果后再弹 ATT；
/// 启动不弹任何系统弹窗；定位、相机、相册在对应场景使用时才请求）。
/// 幂等：持久标志（一次安装只真正请求一轮）+ 进程内标记；重复触发直接返回。
public final class PermissionSequencer {
    private let notificationGranter: () async -> Bool
    private let attDecider: () async -> Void
    private let defaults: UserDefaults
    private let doneKey = "zaizhe.permissionSequence.done"
    /// 防重入标记：触发即置位（修复轮 E2：持久 done 标志改在序列完成后落，
    /// 弹框期间杀 App 不再永久跳过本轮权限；重入由本标记挡住）。
    private var sequenceStarted = false

    /// ATT 步骤结束后的回调（修复轮 A：壳层接 `ZhongtaiRuntime.handleATTDecided()`——
    /// ATT 出结果（拒绝也算已决定）后通知运行时续归因；Capabilities 不 import
    /// Integrations / 不持有运行时，经闭包注入保持依赖方向）。
    public var onATTDecided: (() -> Void)?

    /// 默认实现：UNUserNotificationCenter 请求 [.alert,.sound,.badge]；ATT 走 TrackingPermission。
    /// 测试/UI 测试注入 no-op（--ui-test 下不弹系统弹窗）。
    public init(notificationGranter: @escaping () async -> Bool = {
        await withCheckedContinuation { continuation in
            let center = UNUserNotificationCenter.current()
            center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
                continuation.resume(returning: granted)
            }
        }
    }, attDecider: @escaping () async -> Void = {
        await TrackingPermission.requestAndAwaitDecision()
    }, defaults: UserDefaults = .standard) {
        self.notificationGranter = notificationGranter
        self.attDecider = attDecider
        self.defaults = defaults
    }

    /// 订阅页门之后的权限序列（BootFlow.permissionSequenceRequested 的消费入口）。
    /// 先通知、出结果后再 ATT；一个安装只真正请求一轮（持久 done 标志在序列完成后落——
    /// 修复轮 E2：弹框期间被杀不会把「从未问过」永久记成「已问过」）。
    /// 挂点：RootView 的 `.main` 进入分支（R-iOS-40 补偿）+ `permissionSequenceRequested` 分支——未来若改成可重问，需同步复审这两处。
    public func runAfterPaywallGate() {
        guard !sequenceStarted, !defaults.bool(forKey: doneKey) else { return }
        sequenceStarted = true
        let granter = notificationGranter
        let att = attDecider
        let onDone = onATTDecided
        let defaults = self.defaults
        let doneKey = self.doneKey
        Task {
            _ = await granter()      // 先通知，等出结果
            await att()              // 再 ATT（内部含等 active 与吞框看门狗）
            onDone?()                // 修复轮 A：ATT 出结果 → 通知运行时续归因
            defaults.set(true, forKey: doneKey)   // 修复轮 E2：完成后才落持久标志
        }
    }

    // MARK: - 父母定位两步授权（spec §5.3；本任务只定义方法与调用约定，实际调用点在位置任务）
    //
    // 约定（位置任务实现编排）：第一步「进入家庭成功时」请求使用期间；
    // 第二步「授权后 App 第二次回到前台」请求始终。两步都先弹 explanatory 预说明（GuardianKit），
    // 用户拒绝后不再重复弹系统框，只在家庭设置里保留引导入口。
    // 注意：CLLocationManager 结果回调需要 delegate——由位置任务的 LocationService 持有，
    // 这里只负责发起请求（重复请求系统自动忽略已决策状态）。

    /// 第一步：请求「使用期间」。
    public func requestParentLocationWhenInUse() {
        Self.locationManager.requestWhenInUseAuthorization()
    }

    /// 第二步：请求「始终」。
    public func requestParentLocationAlways() {
        Self.locationManager.requestAlwaysAuthorization()
    }

    private static let locationManager = CLLocationManager()
}
