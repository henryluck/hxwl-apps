import XCTest
@testable import GuardianCore

/// Task 28：验单/恢复/状态请求组装、重试节奏、沙盒判定、三态判定
final class IAPPayloadTests: XCTestCase {
    private let sandboxFacts = IAPTransactionFacts(
        transactionID: "110001", originalTransactionID: "100001",
        productID: "com.hxwl.zaizem.guard.year.test",
        environment: "sandbox", expiresAtMs: 1_800_000_000_000, isRevoked: false,
        uuidString: "D2F1-B003")

    private let productionFacts = IAPTransactionFacts(
        transactionID: "110002", originalTransactionID: "100002",
        productID: "com.hxwl.zaizem.guard.week.test",
        environment: "production", expiresAtMs: 1_700_000_000_000, isRevoked: false,
        uuidString: "")

    func testIsSandbox() {
        XCTAssertTrue(IAPPayload.isSandbox(environment: "sandbox"))
        XCTAssertFalse(IAPPayload.isSandbox(environment: "xcode"))
        XCTAssertFalse(IAPPayload.isSandbox(environment: "production"))
        XCTAssertFalse(IAPPayload.isSandbox(environment: ""))
    }

    func testVerifyRequestAssembly() {
        let request = IAPPayload.verify(facts: sandboxFacts, orderId: "600123", identifier: 9527)
        XCTAssertEqual(request.transactionId, "110001")
        XCTAssertTrue(request.simulatesAskToBuyInSandbox)
        XCTAssertEqual(request.identifier, "9527")
        XCTAssertEqual(request.uuidString, "D2F1-B003")
        XCTAssertEqual(request.orderId, "600123")
        XCTAssertEqual(request.expiresAtMs, 1_800_000_000_000)
        XCTAssertEqual(request.productId, "com.hxwl.zaizem.guard.year.test")
        XCTAssertEqual(request.originalTransactionId, "100001")
        XCTAssertEqual(request.environment, "sandbox")
        XCTAssertNil(request.receiptData)
    }

    func testVerifyRequestProductionOmitsSandboxAndEmptyFields() {
        let request = IAPPayload.verify(facts: productionFacts, orderId: nil, identifier: nil)
        XCTAssertFalse(request.simulatesAskToBuyInSandbox)
        XCTAssertNil(request.identifier)
        XCTAssertNil(request.uuidString)
        XCTAssertNil(request.orderId)
    }

    func testRestoreRequestPicksLatestExpiryForEntitlementFields() {
        let orders = [
            IAPPayload.RestoreOrder(facts: sandboxFacts, orderId: "600123"),
            IAPPayload.RestoreOrder(facts: productionFacts, orderId: nil),
        ]
        let request = IAPPayload.restore(orders: orders)
        XCTAssertEqual(request.orderInfoList.count, 2)
        XCTAssertEqual(request.orderInfoList[0].transactionId, "110001")
        XCTAssertEqual(request.orderInfoList[0].originTransactionId, "100001")
        XCTAssertEqual(request.orderInfoList[1].transactionId, "110002")
        // 到期最晚的一笔（sandboxFacts 的 1_800_000_000_000）决定权益字段
        XCTAssertEqual(request.expiresAtMs, 1_800_000_000_000)
        XCTAssertEqual(request.productId, "com.hxwl.zaizem.guard.year.test")
        XCTAssertEqual(request.originalTransactionId, "100001")
        XCTAssertEqual(request.environment, "sandbox")
    }

    func testRestoreRequestWithNoOrdersOmitsEntitlementFields() {
        let request = IAPPayload.restore(orders: [])
        XCTAssertTrue(request.orderInfoList.isEmpty)
        XCTAssertNil(request.expiresAtMs)
        XCTAssertNil(request.productId)
        XCTAssertNil(request.originalTransactionId)
        XCTAssertNil(request.environment)
    }

    func testStateRequestAssembly() {
        let success = IAPPayload.state("PAY_SUCCESS", orderId: "600123", tranId: "110001",
                                       oriTranId: "100001", uuidString: "D2F1-B003")
        XCTAssertEqual(success.orderState, "PAY_SUCCESS")
        XCTAssertEqual(success.orderId, "600123")
        XCTAssertEqual(success.tranId, "110001")
        XCTAssertEqual(success.oriTranId, "100001")
        XCTAssertEqual(success.uuidString, "D2F1-B003")

        let failure = IAPPayload.state("PAY_FAILURE", orderId: "600123", tranId: nil,
                                       oriTranId: nil, uuidString: nil)
        XCTAssertEqual(failure.orderState, "PAY_FAILURE")
        XCTAssertNil(failure.tranId)
    }

    func testShouldVerify() {
        let ids: Set<String> = ["com.hxwl.zaizem.guard.week.test", "com.hxwl.zaizem.guard.year.test"]
        XCTAssertTrue(IAPPayload.shouldVerify(
            productID: "com.hxwl.zaizem.guard.week.test", subscriptionProductIDs: ids, isRevoked: false))
        XCTAssertFalse(IAPPayload.shouldVerify(
            productID: "com.hxwl.zaizem.guard.week.test", subscriptionProductIDs: ids, isRevoked: true))
        XCTAssertFalse(IAPPayload.shouldVerify(
            productID: "com.otherapp.product", subscriptionProductIDs: ids, isRevoked: false))
    }

    func testRetryPolicy() {
        XCTAssertTrue(IAPRetryPolicy.shouldRetry(afterFailures: 1))
        XCTAssertTrue(IAPRetryPolicy.shouldRetry(afterFailures: 3))
        XCTAssertFalse(IAPRetryPolicy.shouldRetry(afterFailures: 4))
        XCTAssertEqual(IAPRetryPolicy.maxRetries, 3)
        XCTAssertEqual(IAPRetryPolicy.delayMillis(afterFailures: 1), 5_000)
        XCTAssertEqual(IAPRetryPolicy.delayMillis(afterFailures: 3), 5_000)
    }

    func testSubscriptionStatusResolver() {
        XCTAssertEqual(SubscriptionStatusResolver.resolve(hasValidTransaction: true, hasSubscriptionHistory: false),
                       .subscribed)
        XCTAssertEqual(SubscriptionStatusResolver.resolve(hasValidTransaction: true, hasSubscriptionHistory: true),
                       .subscribed)
        XCTAssertEqual(SubscriptionStatusResolver.resolve(hasValidTransaction: false, hasSubscriptionHistory: true),
                       .expired)
        XCTAssertEqual(SubscriptionStatusResolver.resolve(hasValidTransaction: false, hasSubscriptionHistory: false),
                       .unsubscribed)
    }
}
