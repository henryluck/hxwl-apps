import Foundation
import CommonCrypto

// MARK: - AES-128-CBC + PKCS7 + base64（与 ios-server app/crypto.py 字节级兼容）
//
// 客户端把 adhead 与 {"data": <载荷>} 各自 AES 加密后 base64，分别放进 Authorization 头和
// body；响应为 {"enc": <base64>} 时按同一密钥解密（spec §3.2，ENCRYPT_RESPONSES=true 时）。
// CryptoKit 只支持 GEM/不支持 CBC，因此用 CommonCrypto 的 CCCrypt。
// 固定测试向量见 TianxAESTests（服务端 venv 生成，字节级一致）。

public enum TianxAES {
    public enum Error: Swift.Error {
        case invalidKeyLength       // key 必须 16 字节（AES-128）
        case invalidIVLength        // iv 必须 16 字节
        case cryptFailed            // CCCrypt 返回非 0
        case invalidBase64          // 解密入参不是合法 base64
        case jsonFailed             // JSON 序列化/反序列化失败
    }

    /// 把任意可 JSON 序列化对象加密为 base64 字符串（功能口径对齐 server encrypt_to_b64；
    /// 客户端序列化用 .sortedKeys + 紧凑分隔符——服务端运行时不排序键、分隔符带空格，
    /// 两侧密文不逐字节一致也无妨：只做各自解密后的 JSON 解析，无密文比对；
    /// sort_keys + 紧凑分隔符仅是固定测试向量的生成口径）。
    public static func encryptToBase64(_ object: Any, key: String, iv: String) throws -> String {
        let plain: Data
        do {
            plain = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        } catch { throw Error.jsonFailed }
        return try encryptDataToBase64(plain, key: key, iv: iv)
    }

    /// 把任意明文字节加密为 base64 字符串（字节级口径；响应解密往返与固定向量用）。
    public static func encryptDataToBase64(_ data: Data, key: String, iv: String) throws -> String {
        let keyBytes = Array(key.utf8)
        let ivBytes = Array(iv.utf8)
        guard keyBytes.count == kCCKeySizeAES128 else { throw Error.invalidKeyLength }
        guard ivBytes.count == kCCBlockSizeAES128 else { throw Error.invalidIVLength }
        let cipher = try crypt(data: data, key: keyBytes, iv: ivBytes, encrypt: true)
        return cipher.base64EncodedString()
    }

    /// 解密 base64 密文为已解析的 JSON 对象（对齐 server decrypt_b64）。
    public static func decryptBase64(_ base64String: String, key: String, iv: String) throws -> Any {
        let plain = try decryptBase64ToData(base64String, key: key, iv: iv)
        do {
            return try JSONSerialization.jsonObject(with: plain)
        } catch { throw Error.jsonFailed }
    }

    /// 解密 base64 密文为原始明文 Data（响应 {"enc": …} 解密用）。
    public static func decryptBase64ToData(_ base64String: String, key: String, iv: String) throws -> Data {
        let keyBytes = Array(key.utf8)
        let ivBytes = Array(iv.utf8)
        guard keyBytes.count == kCCKeySizeAES128 else { throw Error.invalidKeyLength }
        guard ivBytes.count == kCCBlockSizeAES128 else { throw Error.invalidIVLength }
        let cleaned = base64String.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let cipher = Data(base64Encoded: cleaned) else { throw Error.invalidBase64 }
        return try crypt(data: cipher, key: keyBytes, iv: ivBytes, encrypt: false)
    }

    private static func crypt(data: Data, key: [UInt8], iv: [UInt8], encrypt: Bool) throws -> Data {
        let bufferSize = data.count + kCCBlockSizeAES128
        var buffer = Data(count: bufferSize)
        var written = 0
        let status = buffer.withUnsafeMutableBytes { outBytes -> CCCryptorStatus in
            data.withUnsafeBytes { inBytes in
                CCCrypt(encrypt ? CCOperation(kCCEncrypt) : CCOperation(kCCDecrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionPKCS7Padding),
                        key, key.count,
                        iv,
                        inBytes.baseAddress, data.count,
                        outBytes.baseAddress, bufferSize, &written)
            }
        }
        guard status == kCCSuccess else { throw Error.cryptFailed }
        return buffer.prefix(written)
    }
}
