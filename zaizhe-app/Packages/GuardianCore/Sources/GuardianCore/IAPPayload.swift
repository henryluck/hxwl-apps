import Foundation

// MARK: - IAP 请求组装与验单节奏（spec §5.5 第 2/3/4/5/6 条；Task 28）

/// 一笔已验证 StoreKit 交易的原始事实。
/// Capabilities 的 StoreKitPayService 从 `Transaction` / `Product.PurchaseResult` 提取；
/// GuardianCore 只认值类型（不 import StoreKit，纯函数可测）。
public struct IAPTransactionFacts: Equatable {
    /// `String(transaction.id)`
    public let transactionID: String
    /// `String(transaction.originalID)`
    public let originalTransactionID: String
    /// ASC 商品 id
    public let productID: String
    /// `transaction.environment` 的 rawValue（"sandbox" / "xcode" / "production"；取不到传 ""）
    public let environment: String
    /// 到期毫秒（`transaction.expirationDate`；自动续期订阅必有，nil=无到期）
    public let expiresAtMs: Int64?
    /// 交易是否已撤销（`transaction.revocationDate != nil`）
    public let isRevoked: Bool
    /// 购买时经 `.appAccountToken(uuid)` 附带的 UUID 字符串（updates/unfinished 回放从
    /// `transaction.appAccountToken` 取回；没有则空串——verify/state 的 uuidString 用）
    public let uuidString: String

    public init(transactionID: String, originalTransactionID: String, productID: String,
                environment: String, expiresAtMs: Int64?, isRevoked: Bool, uuidString: String) {
        self.transactionID = transactionID
        self.originalTransactionID = originalTransactionID
        self.productID = productID
        self.environment = environment
        self.expiresAtMs = expiresAtMs
        self.isRevoked = isRevoked
        self.uuidString = uuidString
    }
}

/// 验单重试节奏（spec §5.5 第 3 条「失败重试 3 次」；间隔沿用参考工程 5 秒口径）
public enum IAPRetryPolicy {
    /// 首次之后最多重试 3 次（第 4 次失败放弃）
    public static let maxRetries = 3
    /// 每次重试间隔毫秒
    public static let retryDelayMillis: Int64 = 5_000

    /// failures = 刚失败的次数（1 起）；还有重试机会返回 true
    public static func shouldRetry(afterFailures failures: Int) -> Bool {
        failures <= maxRetries
    }

    /// 下一次重试前的等待毫秒
    public static func delayMillis(afterFailures failures: Int) -> Int64 {
        retryDelayMillis
    }
}

/// 客户端三态判定（spec §5.4：有有效交易=已订阅；无有效但有订阅组历史=过期；否则未订阅）
public enum SubscriptionStatusResolver {
    /// `Transaction.currentEntitlements` 存在未撤销的本订阅商品交易 → subscribed；
    /// 否则 `Transaction.all` 里订阅组任一历史交易 → expired；否则 unsubscribed。
    public static func resolve(hasValidTransaction: Bool, hasSubscriptionHistory: Bool) -> SubscriptionStatus {
        if hasValidTransaction { return .subscribed }
        if hasSubscriptionHistory { return .expired }
        return .unsubscribed
    }
}

/// store/verify、store/restore、store/state 三类请求的组装
/// （字段口径见 GuardianCore.RequestModels 与服务端 app/routers/iap.py）
public enum IAPPayload {
    /// 沙盒判定：environment rawValue == "sandbox"。
    /// 本地 Xcode StoreKit 测试环境是 "xcode"，不视为沙盒——与参考工程
    /// `transaction.environment == .sandbox` 同口径（verify 的 simulatesAskToBuyInSandbox 用）。
    public static func isSandbox(environment: String) -> Bool {
        environment == "sandbox"
    }

    /// /store/verify（iosVerifyOrderV2）请求：
    /// transactionId、simulatesAskToBuyInSandbox、identifier（天枢 userId 字符串）、uuidString、
    /// orderId + 应用权益字段（expiresAtMs/productId/originalTransactionId/environment，
    /// 服务端只用于写 entitlements 表不转发天枢，见 app/routers/iap.py 的 APP_ENTITLEMENT_FIELDS）。
    public static func verify(facts: IAPTransactionFacts, orderId: String?, identifier: Int64?) -> StoreVerifyRequest {
        StoreVerifyRequest(
            transactionId: facts.transactionID,
            simulatesAskToBuyInSandbox: isSandbox(environment: facts.environment),
            receiptData: nil,
            identifier: identifier.map(String.init),
            uuidString: facts.uuidString.isEmpty ? nil : facts.uuidString,
            orderId: orderId,
            expiresAtMs: facts.expiresAtMs,
            productId: facts.productID,
            originalTransactionId: facts.originalTransactionID,
            environment: facts.environment.isEmpty ? nil : facts.environment
        )
    }

    /// 一笔待恢复交易（orderInfoList 元素）
    public struct RestoreOrder: Equatable {
        public let facts: IAPTransactionFacts
        public let orderId: String?
        public init(facts: IAPTransactionFacts, orderId: String?) {
            self.facts = facts
            self.orderId = orderId
        }
    }

    /// /store/restore 请求：orderInfoList（Transaction.all 里本产品全部已验证交易）+ 权益字段取
    /// 主记录（无到期时间的历史终身买断优先，否则到期最晚的一笔；服务端一人一条权益记录，见
    /// app/family/entitlement.py）。orders 为空时返回只带空 orderInfoList 的请求。
    public static func restore(orders: [RestoreOrder]) -> StoreRestoreRequest {
        let primary = primaryEntitlementFacts(in: orders)
        return StoreRestoreRequest(
            orderInfoList: orders.map {
                StoreRestoreOrder(transactionId: $0.facts.transactionID,
                                  originTransactionId: $0.facts.originalTransactionID)
            },
            expiresAtMs: primary?.expiresAtMs,
            productId: primary?.productID,
            originalTransactionId: primary?.originalTransactionID,
            environment: primary.flatMap { $0.environment.isEmpty ? nil : $0.environment }
        )
    }

    /// 选权益主记录：无到期时间的非消耗型（历史终身买断）优先——它永久有效，覆盖订阅；
    /// 否则取到期最晚的一笔自动续期订阅（周/年同组，到期最晚者即当前档）。恢复后补验单也用同一口径。
    public static func primaryEntitlementFacts(in orders: [RestoreOrder]) -> IAPTransactionFacts? {
        if let lifetime = orders.first(where: { $0.facts.expiresAtMs == nil }) {
            return lifetime.facts
        }
        return orders.compactMap { order -> IAPTransactionFacts? in
                guard order.facts.expiresAtMs != nil else { return nil }
                return order.facts
            }
            .max { ($0.expiresAtMs ?? 0) < ($1.expiresAtMs ?? 0) }
    }

    /// /store/state 请求（orderState ∈ "PAY_SUCCESS" / "PAY_FAILURE"，spec §5.5 第 3/4 条）
    public static func state(_ orderState: String, orderId: String?, tranId: String?,
                             oriTranId: String?, uuidString: String?) -> StoreStateRequest {
        StoreStateRequest(orderState: orderState, orderId: orderId, tranId: tranId,
                          oriTranId: oriTranId, uuidString: uuidString)
    }

    /// 一笔交易是否值得验单/补单：商品在本订阅商品集内且未撤销
    /// （updates 监听到的已退款交易、其他订阅组的商品不值得上报）。
    public static func shouldVerify(productID: String, subscriptionProductIDs: Set<String>,
                                    isRevoked: Bool) -> Bool {
        !isRevoked && subscriptionProductIDs.contains(productID)
    }
}
