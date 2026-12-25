import CoreKit
import Foundation
import GuardianCore
import UIKit
import UserNotifications

// MARK: - 通知编排（Task 42；spec §5.7）
//
// 职责（契约 §4：NotificationService 归 Capabilities）：
//   - 通知授权已由 PermissionSequencer 在订阅页门控后请求——本服务只接「授权结果 → 注册远程通知」；
//   - APNs 令牌 → FamilyService.registerDevice（pushEnv：Debug=sandbox / Release=production）；
//   - 前台呈现与点击跳转的解析（ForegroundNoticePlan/PushTapRoute）回壳层 handlers。
// 推送载荷（README + app/family/apns.py）：顶层自定义键 type / sosId / messageId；
// alert.title/body 服务端拼好；interruption-level 仅发起求助为 time-sensitive。
@MainActor
public final class NotificationService: NSObject, ObservableObject {

    /// 推送 token 上报环境（Debug 构建 sandbox、Release production；spec §5.1 环境口径）
    public static var pushEnv: String {
        #if DEBUG
        "sandbox"
        #else
        "production"
        #endif
    }

    public struct Handlers {
        /// (呈现计划, alert title, alert body)
        public var onNoticePlan: (ForegroundNoticePlan, String, String) -> Void
        public var onOpenRoute: (PushTapRoute) -> Void
        public var onRefresh: () -> Void

        public init(onNoticePlan: @escaping (ForegroundNoticePlan, String, String) -> Void,
                    onOpenRoute: @escaping (PushTapRoute) -> Void,
                    onRefresh: @escaping () -> Void) {
            self.onNoticePlan = onNoticePlan
            self.onOpenRoute = onOpenRoute
            self.onRefresh = onRefresh
        }
    }

    public var handlers = Handlers(onNoticePlan: { _, _, _ in }, onOpenRoute: { _ in }, onRefresh: {})

    private let familyService: FamilyService
    private let deviceProfile: DeviceProfile
    private var hasRegisteredToken = false   // 进程内成功一次即停（复报由服务端去重，防御性省流）
    /// 未上报的令牌（R-rt-8）：registerDevice 失败（无会话/网络）时保留，
    /// 会话变为已登录/已入家庭、回前台刷新时经 `retryPendingRegistration()` 重试
    private var pendingToken: String?
    /// --ui-test 下不发起真实 APNs 注册（不触发系统推送注册管线；Task 42 修复口径，
    /// 与 LocationService 的 uiTestActive 短路同款；判据单一源：UITestMode，Task 44 6g-2）
    private let uiTestActive: Bool

    public init(familyService: FamilyService, deviceProfile: DeviceProfile) {
        self.familyService = familyService
        self.deviceProfile = deviceProfile
        self.uiTestActive = UITestMode.isActive
        super.init()
        // UNUserNotificationCenterDelegate 必须在启动结束前就位（SwiftUI 装配序：容器构造
        // 先于首个场景激活，点击/前台回调可达；简报已知坑按计划写法由组合根 init 注册）
        UNUserNotificationCenter.current().delegate = self
    }

    // MARK: 注册远程通知（授权结果之后；幂等）

    public func registerForRemoteNotifications() {
        // --ui-test 下桩后端没有 /device/register 的真实回包语义，不发起注册（无令牌回调）
        guard !uiTestActive else { return }
        UIApplication.shared.registerForRemoteNotifications()
    }

    /// AppDelegate 转发：APNs 令牌 → registerDevice（失败缓存 pendingToken，见上）
    public func handleAPNSToken(_ deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        guard !hasRegisteredToken, !token.isEmpty else { return }
        pendingToken = token
        register(token: token)
    }

    /// R-rt-8：重试未上报的令牌（会话状态变为已登录/已入家庭、回前台刷新时由 RootView 调用；
    /// 无在途令牌或已成功时空转）。
    public func retryPendingRegistration() {
        guard !hasRegisteredToken, let token = pendingToken else { return }
        register(token: token)
    }

    private func register(token: String) {
        let request = DeviceRegisterRequest(
            pushToken: token,
            pushEnv: Self.pushEnv,
            model: deviceProfile.model,
            systemVersion: deviceProfile.systemVersion,
            appVersion: deviceProfile.appVersion)
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.familyService.registerDevice(request)
                self.hasRegisteredToken = true
                self.pendingToken = nil
                Log.info("[Notify] 设备推送令牌已登记")
            } catch {
                Log.warn("[Notify] registerDevice 失败（会话建立/回前台刷新时重试）: \(error.localizedDescription)")
            }
        }
    }

    /// 统一分发（主线程；delegate 回调与点击回调的共享入口）。
    /// - Parameters:
    ///   - userInfo: content.userInfo
    ///   - timeSensitive: content.interruptionLevel == .timeSensitive
    ///   - openedByTap: false = 前台 willPresent；true = 用户点击（didReceive）
    private func dispatch(userInfo: [AnyHashable: Any], timeSensitive: Bool,
                          openedByTap: Bool, title: String, body: String) {
        let dataType = userInfo["type"] as? String
        // V4.12.2 通知矩阵：按 data.code 分级 / 路由；旧载荷无 code 时按 type 兼容
        let code = userInfo["code"] as? String
        let sosId = (userInfo["sosId"] as? NSNumber)?.intValue
        let messageId = (userInfo["messageId"] as? NSNumber)?.intValue
        handlers.onRefresh()   // 推送到达即刷新（spec §5.7；R-rt-2：不再写消息收件记录）
        if openedByTap {
            if let route = PushTapRoute.resolve(dataType: dataType, code: code, sosId: sosId,
                                                messageId: messageId) {
                handlers.onOpenRoute(route)
            }
            return
        }
        let plan = ForegroundNoticePlan.resolve(dataType: dataType, code: code, sosId: sosId,
                                                timeSensitive: timeSensitive)
        handlers.onNoticePlan(plan, title, body)
    }
}

// MARK: - UNUserNotificationCenterDelegate（前台呈现 + 点击）

extension NotificationService: UNUserNotificationCenterDelegate {

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let content = notification.request.content
        let timeSensitive = content.interruptionLevel == .timeSensitive
        let userInfo = content.userInfo
        Task { @MainActor in
            self.dispatch(userInfo: userInfo, timeSensitive: timeSensitive,
                          openedByTap: false, title: content.title, body: content.body)
        }
        // App 内自绘呈现（警示层/轻提示条），不弹系统横幅——**但声音必须交给系统**
        // （测试反馈 12.24 表 row=31：自绘横幅/轻提示无声，用户在 App 内收消息没有任何
        // 提示音）。非静默级别给 .sound；P0 求助再加 .banner（App 内也要系统级强提醒）。
        var options: UNNotificationPresentationOptions = []
        let raw = NoticeMatrix.foregroundPresentationOptions(code: userInfo["code"] as? String,
                                                             dataType: userInfo["type"] as? String)
        if raw.contains("sound") { options.insert(.sound) }
        if raw.contains("banner") { options.insert(.banner) }
        completionHandler(options)
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let content = response.notification.request.content
        Task { @MainActor in
            self.dispatch(userInfo: content.userInfo,
                          timeSensitive: content.interruptionLevel == .timeSensitive,
                          openedByTap: true, title: content.title, body: content.body)
        }
        completionHandler()
    }
}
