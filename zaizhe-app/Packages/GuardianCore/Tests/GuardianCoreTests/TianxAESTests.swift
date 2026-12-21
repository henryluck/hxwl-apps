import XCTest
@testable import GuardianCore

/// TianxAES 与服务端 app/crypto.py 的字节级兼容验证。
/// 固定向量由服务端自带 venv 只读计算生成（AES-128-CBC + PKCS7 + base64）：
/// key = 0123456789abcdef（测试专用值），iv = abcdef0123456789。
/// 对象级向量的明文字节 = JSONSerialization(.sortedKeys) 的输出（紧凑、键排序、UTF-8）。
final class TianxAESTests: XCTestCase {
    private let key = "0123456789abcdef"
    private let iv = "abcdef0123456789"

    func testEncryptObjectFixedVectors() throws {
        XCTAssertEqual(try TianxAES.encryptToBase64([String: Any](), key: key, iv: iv),
                       "AhxCfqqOwsfSEcXRvlCRXg==")
        XCTAssertEqual(try TianxAES.encryptToBase64(["data": [String: Any](), "token": ""], key: key, iv: iv),
                       "QRgW5TNve38l9iK6Z9GISC3XJMLK9tRwQ81xfco7bGw=")
        XCTAssertEqual(try TianxAES.encryptToBase64(["code": "123456"], key: key, iv: iv),
                       "fHqCPdIspppQamWAV94d4EQy0jsyFrONhW1q4UE5xE0=")
        XCTAssertEqual(try TianxAES.encryptToBase64(["identityToken": "tok-user-a", "name": "小明"], key: key, iv: iv),
                       "ycRR34ClqEMp/31hBvfGk31UYpngRCF6ltspE6oMl2U0oGUGhO/Jv0cVfEVZk5IR")
        XCTAssertEqual(
            try TianxAES.encryptToBase64(["ok": true, "code": 0, "message": "", "result": ["accepted": 2]],
                                         key: key, iv: iv),
            "XVbnuLdd0BcKgV/KfpXz/OdRV6b0X6tGkPLWwo8qcIPsx4LAqzVka/neNQa/f+pn1DFBK5A2K14xcbDvRYPthg==")
        XCTAssertEqual(
            try TianxAES.encryptToBase64(
                ["points": [["lat": 31.23, "lng": 121.47, "acc": 10.5, "ts": Int64(1_700_000_000_000)]]],
                key: key, iv: iv),
            "paRkaeO3kzwWCdUu6+POmvRpx92omvUgqMMmPDehZv19/Ksd0zbOTv7wEtLf8rPu89Oq+6X+A4PJCRCNcqlU30+uochJpWNJtYDimsOe3wc=")
    }

    /// Data 级加密：明文字节逐字给定，与 JSON 序列化细节完全解耦（字节级兼容的最终口径）。
    func testEncryptDataFixedVector() throws {
        let plain = Data("{\"data\":{},\"token\":\"\"}".utf8)
        XCTAssertEqual(try TianxAES.encryptDataToBase64(plain, key: key, iv: iv),
                       "QRgW5TNve38l9iK6Z9GISC3XJMLK9tRwQ81xfco7bGw=")
    }

    /// 解密方向：服务端加密的密文，Swift 解出原对象。
    func testDecryptFixedVector() throws {
        let obj = try TianxAES.decryptBase64(
            "XVbnuLdd0BcKgV/KfpXz/OdRV6b0X6tGkPLWwo8qcINQz0pFpnjk/L/t5hDjLI8PRtxrgpygo0fJdWcPSQaKCidZkNBa8ha1oaWyMzEIIAw=",
            key: key, iv: iv)
        let dict = try XCTUnwrap(obj as? [String: Any])
        XCTAssertEqual(dict["ok"] as? Bool, true)
        XCTAssertEqual(dict["code"] as? Int, 0)
        let result = try XCTUnwrap(dict["result"] as? [String: Any])
        XCTAssertEqual(result["userId"] as? Int64, 123)
        XCTAssertEqual(result["newUser"] as? Bool, true)
    }

    func testObjectRoundtrip() throws {
        let payload: [String: Any] = ["data": ["lat": 31.23, "ts": Int64(1)], "token": "tok-1"]
        let cipher = try TianxAES.encryptToBase64(payload, key: key, iv: iv)
        let back = try TianxAES.decryptBase64(cipher, key: key, iv: iv) as? [String: Any]
        XCTAssertEqual(back?["token"] as? String, "tok-1")
    }

    func testDataRoundtrip() throws {
        let plain = Data("{\"code\":\"123456\"}".utf8)
        let cipher = try TianxAES.encryptDataToBase64(plain, key: key, iv: iv)
        XCTAssertEqual(try TianxAES.decryptBase64ToData(cipher, key: key, iv: iv), plain)
    }

    func testRejectsBadKeyLengthAndBadBase64() throws {
        XCTAssertThrowsError(try TianxAES.encryptToBase64([:], key: "short", iv: iv)) { error in
            XCTAssertEqual(error as? TianxAES.Error, .invalidKeyLength)
        }
        XCTAssertThrowsError(try TianxAES.encryptToBase64([:], key: key, iv: "0123456789abcde")) { error in
            XCTAssertEqual(error as? TianxAES.Error, .invalidIVLength)
        }
        XCTAssertThrowsError(try TianxAES.decryptBase64("!!!not-base64!!!", key: key, iv: iv)) { error in
            XCTAssertEqual(error as? TianxAES.Error, .invalidBase64)
        }
    }
}
