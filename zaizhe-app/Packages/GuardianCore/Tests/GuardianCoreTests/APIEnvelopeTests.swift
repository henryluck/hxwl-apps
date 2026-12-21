import XCTest
@testable import GuardianCore

struct SampleResult: Decodable, Equatable {
    let accepted: Int
}

final class APIEnvelopeTests: XCTestCase {
    private let key = "0123456789abcdef"
    private let iv = "abcdef0123456789"

    func testPlaintextEnvelopeDecode() throws {
        let json = #"{"ok":true,"code":0,"message":"","result":{"accepted":2}}"#
        let envelope = try JSONDecoder().decode(APIEnvelope<SampleResult>.self, from: Data(json.utf8))
        XCTAssertTrue(envelope.ok)
        XCTAssertEqual(envelope.code, 0)
        XCTAssertEqual(envelope.message, "")
        XCTAssertEqual(envelope.result?.accepted, 2)
    }

    func testErrorEnvelopeHasNoResult() throws {
        // 服务端失败包络：{"ok": false, "code": <码>, "message": <说明>}，无 result 键
        let json = #"{"ok":false,"code":9020,"message":"需要有效订阅"}"#
        let envelope = try JSONDecoder().decode(APIEnvelope<SampleResult>.self, from: Data(json.utf8))
        XCTAssertFalse(envelope.ok)
        XCTAssertEqual(envelope.code, 9020)
        XCTAssertEqual(envelope.message, "需要有效订阅")
        XCTAssertNil(envelope.result)
    }

    func testEncryptedEnvelopeDecode() throws {
        // 服务端 ENCRYPT_RESPONSES=true 时响应为 {"enc": base64(AES(包络))}（spec §3.2）
        let envelopeJSON = #"{"ok":true,"code":0,"message":"","result":{"accepted":2}}"#
        let cipher = try TianxAES.encryptDataToBase64(Data(envelopeJSON.utf8), key: key, iv: iv)
        let outer = #"{"enc":"\#(cipher)"}"#
        let outerDict = try JSONSerialization.jsonObject(with: Data(outer.utf8)) as? [String: Any]
        let enc = try XCTUnwrap(outerDict?["enc"] as? String)
        let plain = try TianxAES.decryptBase64ToData(enc, key: key, iv: iv)
        let envelope = try JSONDecoder().decode(APIEnvelope<SampleResult>.self, from: plain)
        XCTAssertEqual(envelope.result?.accepted, 2)
    }

    func testNullResultToleratedByAPIAny() throws {
        // leave / account/delete / device/register 等接口 success_response(None) → result 为 null
        let json = #"{"ok":true,"code":0,"message":"","result":null}"#
        let envelope = try JSONDecoder().decode(APIEnvelope<APIAny>.self, from: Data(json.utf8))
        XCTAssertTrue(envelope.ok)
        XCTAssertNil(envelope.result)
    }
}
