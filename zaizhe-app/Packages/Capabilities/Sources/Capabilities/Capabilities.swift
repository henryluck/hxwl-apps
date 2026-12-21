import Combine
import CoreKit
import Foundation

// MARK: - 能力协议层（家庭守护版，App工厂约定保留：协议 + Null 兜底）
// 装配职责在壳层 AppContainer（不再有 CapabilitySet 容器）。
// 服务端调用一律经 GuardianCore.EncryptedAPIClient；本层不再提供 REST 客户端。

// MARK: 1. 付费 —— 协议/Null/Fake/StoreKit 实现与权益店见 PayService.swift 与 StoreKitPayService.swift（Task 28 重写）

// MARK: 2. 登录（真实实现在后续任务：AccountService，Apple 登录 → /api/v1/family/session）

public protocol AuthService {
    var isSignedIn: Bool { get }
    func signIn() async throws
    func signOut()
    func deleteAccount() async throws
}

public struct NullAuthService: AuthService {
    public init() {}
    public var isSignedIn: Bool { false }
    public func signIn() async throws {}
    public func signOut() {}
    public func deleteAccount() async throws {}
}

// MARK: 3. 崩溃

public protocol CrashReporter {
    func start()
    func breadcrumb(_ message: String)
}

public struct ConsoleCrashReporter: CrashReporter {
    public init() {}
    public func start() { print("[Crash] console reporter started") }
    public func breadcrumb(_ message: String) { print("[Crash] \(message)") }
}

// MARK: 4. 埋点

public protocol AnalyticsService {
    func track(_ event: String, _ params: [String: String])
}

public struct NullAnalyticsService: AnalyticsService {
    public init() {}
    public func track(_ event: String, _ params: [String: String]) {}
}

// MARK: 5. 推送

public protocol PushService {
    func register() async
    func scheduleLocal(title: String, body: String, after seconds: TimeInterval) async
}

public struct NullPushService: PushService {
    public init() {}
    public func register() async {}
    public func scheduleLocal(title: String, body: String, after seconds: TimeInterval) async {}
}

// MARK: 6. 日志

public protocol LoggerService {
    func info(_ message: String)
    func warn(_ message: String)
    func error(_ message: String)
}

public struct OSLogLoggerService: LoggerService {
    public init() {}
    public func info(_ message: String) { Log.info(message) }
    public func warn(_ message: String) { Log.warn(message) }
    public func error(_ message: String) { Log.error(message) }
}

// MARK: 7. 后端（本产品全部服务端调用走 GuardianCore.EncryptedAPIClient；
// 此协议仅保留作能力层占位，新代码不要再经它发请求）

public protocol ServerService {
    func get(_ path: String) async throws -> Data
    func post(_ path: String, json: [String: Any]) async throws -> Data
}

public struct NullServerService: ServerService {
    public init() {}
    public func get(_ path: String) async throws -> Data { Data() }
    public func post(_ path: String, json: [String: Any]) async throws -> Data { Data() }
}
