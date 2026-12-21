import XCTest
@testable import GuardianCore

/// 请求模型编码键名与服务端/天枢契约逐字核对（JSONEncoder 合成编码；Optional 为 nil 时键缺省）。
final class RequestModelsTests: XCTestCase {
    private func json<T: Encodable>(_ value: T) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as! [String: Any]
    }

    func testStoreOrderUsesTianxuSpelling() throws {
        let body = StoreOrderRequest(type: 3, commodityId: "c1", commoditNum: "1", identifier: 42)
        let dict = try json(body)
        XCTAssertEqual(dict["type"] as? Int, 3)
        XCTAssertEqual(dict["commodityId"] as? String, "c1")
        XCTAssertEqual(dict["commoditNum"] as? String, "1")   // 天枢约定拼写
        XCTAssertEqual(dict["identifier"] as? Int64, 42)
    }

    func testStoreVerifyCarriesAppEntitlementFields() throws {
        let body = StoreVerifyRequest(transactionId: "tx-1", simulatesAskToBuyInSandbox: true,
                                      uuidString: "u-1", orderId: "ord-1",
                                      expiresAtMs: 1_700_000_000_000,
                                      productId: "com.hxwl.zaizem.guard.week",
                                      originalTransactionId: "otx-1", environment: "sandbox")
        let dict = try json(body)
        XCTAssertEqual(dict["transactionId"] as? String, "tx-1")
        XCTAssertEqual(dict["simulatesAskToBuyInSandbox"] as? Bool, true)
        XCTAssertEqual(dict["orderId"] as? String, "ord-1")
        XCTAssertEqual(dict["uuidString"] as? String, "u-1")
        XCTAssertEqual(dict["expiresAtMs"] as? Int64, 1_700_000_000_000)   // 只用于服务端记录权益
        XCTAssertEqual(dict["productId"] as? String, "com.hxwl.zaizem.guard.week")
        XCTAssertEqual(dict["originalTransactionId"] as? String, "otx-1")
        XCTAssertEqual(dict["environment"] as? String, "sandbox")
        XCTAssertNil(dict["receiptData"])   // V2 纯 transactionId 验单；receiptData 可选不带
    }

    func testOptionalFieldsOmittedWhenNil() throws {
        let me = UpdateMeRequest(displayName: nil, phone: "13800000000")
        let dict = try json(me)
        XCTAssertNil(dict["displayName"])          // 传 None 的字段不改（服务端 update_me 口径）
        XCTAssertEqual(dict["phone"] as? String, "13800000000")
        let sos = SOSSendRequest(lat: nil, lng: nil, acc: nil, ts: 1_700_000_000_000)
        let sosDict = try json(sos)
        XCTAssertNil(sosDict["lat"]); XCTAssertNil(sosDict["lng"]); XCTAssertNil(sosDict["acc"])
        XCTAssertEqual(sosDict["ts"] as? Int64, 1_700_000_000_000)
    }

    func testLocationReportPointsShape() throws {
        let body = LocationReportRequest(points: [
            ReportPoint(lat: 31.23, lng: 121.47, acc: 10.5, ts: 1_700_000_000_000),
        ])
        let dict = try json(body)
        let points = try XCTUnwrap(dict["points"] as? [[String: Any]])
        XCTAssertEqual(points[0]["lat"] as? Double, 31.23)
        XCTAssertEqual(points[0]["acc"] as? Double, 10.5)
        XCTAssertEqual(points[0]["ts"] as? Int64, 1_700_000_000_000)
    }
}
