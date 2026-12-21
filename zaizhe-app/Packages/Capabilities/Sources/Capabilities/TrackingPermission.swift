import AppTrackingTransparency
import Foundation
import UIKit

/// ATT 跟踪授权：巨量引擎归因 SDK 与中台归因（文档 8.4.1 IDFA 决策门）的共同前置。
/// 时机：冷启动发起、等 App active 再弹——非 active 时 iOS 静默吞掉授权弹框
/// （不弹不留痕，状态停在 notDetermined，每次启动原样重演；参考工程 my-rules #13 实测，
/// 与 StoreKit 支付框被吞同机制）。仅 notDetermined 请求一次；拒绝/受限不打扰不重弹。
/// 与参考壳层的差异（Task 25 迁入 Capabilities）：public 化；enableIdfa 改 onAuthorized
/// 注入钩子——Capabilities 不 import Integrations（契约 §3），壳层装配时接巨量。
public enum TrackingPermission {

    /// ATT 已授权后的回调（巨量 IDFA 采集等）；壳层装配，未装配时 nil = no-op。
    public static var onAuthorized: (@MainActor () -> Void)?

    /// 只消费既有决策，不发起请求（修复轮 A：spec §5.3 启动不弹任何系统弹窗；
    /// ZhongtaiRuntime 启动路径的 attDecider 用）。
    /// 返回是否已有决策：true = 已授权/拒绝/受限（.authorized 时照常触发 onAuthorized）；
    /// false = notDetermined（归因门控保持关闭，等待 PermissionSequencer 通知→ATT
    /// 真实请求出结果后经 ZhongtaiRuntime.handleATTDecided() 续归因）。
    @MainActor
    public static func consumeExistingDecision() async -> Bool {
        let status = ATTrackingManager.trackingAuthorizationStatus
        guard status != .notDetermined else { return false }
        if status == .authorized { onAuthorized?() }
        return true
    }

    /// 请求 ATT 并等到用户决策返回（PermissionSequencer 权限序列的 ATT 步骤用——
    /// 这是 ATT 请求的唯一发起方；已决策状态立即返回）。
    @MainActor
    public static func requestAndAwaitDecision() async {
        let before = ATTrackingManager.trackingAuthorizationStatus
        guard before == .notDetermined else {
            if before == .authorized { onAuthorized?() }
            return
        }
        await waitForActive()
        let status = await ATTrackingManager.requestTrackingAuthorization()
        if status == .authorized { onAuthorized?() }
        // 参考工程 1110 反馈 1（iPhone 13 首启 ATT 不弹、复访才弹）：请求发出时若有**别的系统
        // 弹框在屏**（国行首启的无线数据授权框、定位授权框），或 app 仍非 active
        // （waitForActive 2s 超时放行），iOS 会**静默吞掉** ATT 框——本调用立即返回且
        // 状态仍是 notDetermined（= 未决策，不是拒绝）。此时挂看门狗：等回 active、
        // 让并发弹框退场后有界重试，让首启这轮就能弹出来，而不是等复访才补弹。
        if status == .notDetermined { armSwallowWatchdog() }
    }

    // MARK: - 吞框恢复看门狗（参考工程 1110 反馈 1）

    /// 每轮启动的重试上限（每次回 active 一试；仍 notDetermined 才继续）
    private static let swallowRetryLimit = 2
    /// 看门狗只挂一次（requestAndAwaitDecision 多路触发不叠加）
    private static var swallowWatchdogArmed = false

    /// ATT 框被吞（返回仍 notDetermined）→ 有界重试：等回 active（并发系统弹框在屏时
    /// 场景是 inactive，用户处理完才回来）+ 让一拍退场，再重新请求。
    /// 用户明确拒绝后状态变 denied，循环条件天然不满足，不会打扰。
    private static func armSwallowWatchdog() {
        guard !swallowWatchdogArmed else { return }
        swallowWatchdogArmed = true
        Task { @MainActor in
            for _ in 0..<Self.swallowRetryLimit {
                // 等回 active，10s 有界防挂（等不到就留给下次启动按原样重演，不新增行为）
                let start = Date()
                while UIApplication.shared.applicationState != .active,
                      Date().timeIntervalSince(start) < 10 {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
                guard UIApplication.shared.applicationState == .active else { return }
                // 让一拍：并发弹框退场动画 / 页面稳定（如订阅页滑入）
                try? await Task.sleep(nanoseconds: 800_000_000)
                guard ATTrackingManager.trackingAuthorizationStatus == .notDetermined else { return }
                let status = await ATTrackingManager.requestTrackingAuthorization()
                if status == .authorized { onAuthorized?(); return }
                if status != .notDetermined { return }   // denied / restricted：尊重决策
            }
        }
    }

    /// 等 App 回到 active 再发系统弹框类请求。
    /// @MainActor：调用方 requestAndAwaitDecision 已在主 actor 上（行为不变）；
    /// 吞框看门狗自带等 active 循环、不经过本函数。不标注时 `UIApplication.shared`
    /// （主 actor 隔离）在本工具链报 Swift 6 前置警告。
    @MainActor
    private static func waitForActive(maxWait: TimeInterval = 2) async {
        let start = Date()
        while UIApplication.shared.applicationState != .active,
              Date().timeIntervalSince(start) < maxWait {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }
}
