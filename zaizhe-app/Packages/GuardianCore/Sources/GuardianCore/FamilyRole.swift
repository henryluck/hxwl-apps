import Foundation

// MARK: - 家庭角色（契约 §9 共用接缝，逐字声明）

/// 家庭角色；rawValue 与服务端 members.role / 请求 role 字段一致（"parent" | "child"）。
public enum FamilyRole: String, Codable { case parent, child }

// MARK: - 客户端订阅三态（契约 §9 命名避让：与 Task 22 的服务端解码模型 EntitlementState 区分）

/// 客户端订阅三态。服务端 `EntitlementState.state`（none|active|expired）经 `init(serverState:)` 映射。
public enum SubscriptionStatus: String {
    case unsubscribed, subscribed, expired

    /// 由服务端权益状态字符串（`EntitlementState.state`：none|active|expired）映射；未知值一律按未订阅。
    public init(serverState: String) {
        switch serverState {
        case "active": self = .subscribed
        case "expired": self = .expired
        default: self = .unsubscribed
        }
    }

    /// 由 Task 22 的服务端权益记录映射（bootstrap / verify / restore 响应里的 `entitlement`）。
    public init(_ entitlement: EntitlementState) {
        self.init(serverState: entitlement.state)
    }
}
