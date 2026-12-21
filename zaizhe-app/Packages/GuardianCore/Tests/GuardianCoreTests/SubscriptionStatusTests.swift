import XCTest
@testable import GuardianCore

/// SubscriptionStatus：客户端三态与服务端 EntitlementState.state（none|active|expired）的映射。
final class SubscriptionStatusTests: XCTestCase {

    func testRawValues() {
        XCTAssertEqual(SubscriptionStatus.unsubscribed.rawValue, "unsubscribed")
        XCTAssertEqual(SubscriptionStatus.subscribed.rawValue, "subscribed")
        XCTAssertEqual(SubscriptionStatus.expired.rawValue, "expired")
    }

    func testFromServerState() {
        XCTAssertEqual(SubscriptionStatus(serverState: "none"), .unsubscribed)
        XCTAssertEqual(SubscriptionStatus(serverState: "active"), .subscribed)
        XCTAssertEqual(SubscriptionStatus(serverState: "expired"), .expired)
    }

    func testFromServerStateUnknownValueIsUnsubscribed() {
        XCTAssertEqual(SubscriptionStatus(serverState: ""), .unsubscribed)
        XCTAssertEqual(SubscriptionStatus(serverState: "unknown"), .unsubscribed)
        XCTAssertEqual(SubscriptionStatus(serverState: "ACTIVE"), .unsubscribed)  // 大小写敏感，未知按未订阅
    }

    func testFromEntitlementStateRecord() throws {
        func decode(_ json: String) throws -> EntitlementState {
            let data = json.data(using: .utf8)!
            return try JSONDecoder().decode(EntitlementState.self, from: data)
        }
        let active = try decode(#"{"state":"active","expiresAt":1797801600000,"productId":"test.product.week"}"#)
        XCTAssertEqual(SubscriptionStatus(active), .subscribed)

        let expired = try decode(#"{"state":"expired","expiresAt":1760000000000,"productId":"test.product.week"}"#)
        XCTAssertEqual(SubscriptionStatus(expired), .expired)

        let none = try decode(#"{"state":"none","expiresAt":0,"productId":""}"#)
        XCTAssertEqual(SubscriptionStatus(none), .unsubscribed)
    }
}
