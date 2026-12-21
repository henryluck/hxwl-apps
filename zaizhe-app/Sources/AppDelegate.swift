import CoreKit
import UIKit

/// 远程通知令牌回调（Task 42；SwiftUI 无 AppDelegate 场景的标准接法）。
/// 令牌转发给 NotificationService（容器装配后可用；容器未就绪时忽略——下次冷启动再报）。
final class AppDelegate: NSObject, UIApplicationDelegate {

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        true
    }

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in
            AppContainer.shared?.notificationService.handleAPNSToken(deviceToken)
        }
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { @MainActor in
            CoreKit.Log.warn("[Notify] 远程通知注册失败: \(error.localizedDescription)")
        }
    }
}
