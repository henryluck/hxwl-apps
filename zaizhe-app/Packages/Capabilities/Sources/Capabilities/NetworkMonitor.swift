import Foundation
import Network

/// 网络状态单例：神策公共属性 $network_type + 登录失败后的网络恢复回调。
/// NWPath 无 2G/3G/4G 粒度，蜂窝统一 "4G"（文档 §6：16.0+ 取不到可不传，这里尽力而为）。
public final class NetworkMonitor: @unchecked Sendable {
    public static let shared = NetworkMonitor()
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "zhongtai.network.monitor")
    private var _networkType: String = "Unknown"
    private var lastSatisfied = true
    /// 网络从不可用 → 可用时回调（queue 线程触发，接收方自行切主线程）
    public var onPathSatisfied: (@Sendable () -> Void)?

    /// 当前网络类型："WiFi" / "4G" / "Not network" / "Unknown"（跨线程读，锁保护）
    public var networkType: String {
        queue.sync { _networkType }
    }

    private init() {}

    public func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            // handler 串行跑在 monitor queue（start(queue:) 指定）上——
            // 不可再 queue.sync 自同队（dispatch_sync 自锁 = 启动即崩，实测踩过）
            let type: String
            if path.status != .satisfied {
                type = "Not network"
            } else if path.usesInterfaceType(.wifi) {
                type = "WiFi"
            } else if path.usesInterfaceType(.cellular) {
                type = "4G"
            } else {
                type = "Unknown"
            }
            self._networkType = type
            let satisfied = path.status == .satisfied
            if satisfied && !self.lastSatisfied { self.onPathSatisfied?() }
            self.lastSatisfied = satisfied
        }
        monitor.start(queue: queue)
    }
}
