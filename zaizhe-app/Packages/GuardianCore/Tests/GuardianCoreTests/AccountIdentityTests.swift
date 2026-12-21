import XCTest
@testable import GuardianCore

/// Task 29：Apple 登录可测部分（nonce 摘要、称呼回退）
final class AccountIdentityTests: XCTestCase {
    func testSHA256KnownVector() {
        XCTAssertEqual(
            AppleNonce.sha256(of: "abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(
            AppleNonce.sha256(of: ""),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    }

    func testSHA256IsLowercaseHexOf64Chars() {
        let digest = AppleNonce.sha256(of: "测试随机串-nonce-123")
        XCTAssertEqual(digest.count, 64)
        XCTAssertEqual(digest, digest.lowercased())
        for ch in digest where !("0"..."9").contains(String(ch)) && !("a"..."f").contains(String(ch)) {
            XCTFail("非小写十六进制字符: \(ch)")
        }
    }

    func testDisplayNameConcatenatesFamilyAndGiven() {
        XCTAssertEqual(AppleDisplayName.from(familyName: "王", givenName: "小明"), "王小明")
        XCTAssertEqual(AppleDisplayName.from(familyName: "Smith", givenName: "John"), "SmithJohn")
    }

    func testDisplayNameFallsBackWhenEmpty() {
        XCTAssertEqual(AppleDisplayName.from(familyName: nil, givenName: nil), "家人")
        XCTAssertEqual(AppleDisplayName.from(familyName: "", givenName: ""), "家人")
        XCTAssertEqual(AppleDisplayName.from(familyName: "  ", givenName: nil), "家人")
    }

    func testDisplayNameTruncatesToTenCharacters() {
        let twelve = "一二三四五六七八九十十一二"
        XCTAssertEqual(AppleDisplayName.from(familyName: twelve, givenName: nil), "一二三四五六七八九十")
        XCTAssertEqual(AppleDisplayName.from(familyName: "abcdefghijk", givenName: "l"), "abcdefghij")
    }
}
