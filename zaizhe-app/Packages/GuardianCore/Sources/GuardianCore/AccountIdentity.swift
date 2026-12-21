import CryptoKit
import Foundation

// MARK: - Apple 登录可测部分（Task 29）

/// Apple 登录随机 nonce 的摘要（随机串生成在 AccountService，Security 的
/// `SecRandomCopyBytes`；GuardianCore 只做可单测的 SHA256）。
public enum AppleNonce {
    /// SHA256 小写十六进制摘要。发给 `ASAuthorizationAppleIDRequest.nonce` 的就是它；
    /// Apple 会把摘要签进 identityToken，凭证复核链路保留同口径。
    public static func sha256(of input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// Apple 姓名 → 家庭内称呼。与服务端 `app/family/auth.py display_name_from_apple`
/// 同口径：familyName+givenName 直接拼接（不加分隔）→ 去首尾空白 → 截到 10 字 →
/// 空/取不到回退「家人」。
public enum AppleDisplayName {
    public static let fallback = "家人"
    public static let maxLength = 10

    /// ASAuthorizationAppleIDCredential 的 familyName / givenName（首次授权才有，可都为 nil）
    public static func from(familyName: String?, givenName: String?) -> String {
        let full = ((familyName ?? "") + (givenName ?? "")).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !full.isEmpty else { return fallback }
        return String(full.prefix(maxLength))
    }
}
