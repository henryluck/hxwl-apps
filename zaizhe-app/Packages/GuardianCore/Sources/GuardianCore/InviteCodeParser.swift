import Foundation

// MARK: - 邀请码解析（纯数字 / 夹在说明文字里 / 链接形式）

/// 邀请码解析失败原因（原型 join-code 页错误文案：「邀请码无效，请核对后重试。」）。
public enum InviteCodeError: Error, Equatable {
    /// 输入为空或全是空白
    case empty
    /// 含非数字字符，或链接/文本里找不到 6 位数字
    case containsNonDigit
    /// 纯数字但长度不是 6 位
    case invalidLength
}

/// 从用户输入、剪贴板文本、二维码内容、深链 URL 里解析 6 位数字邀请码。
///
/// 口径与 family.html 一致：先把全部空白去掉（原型 `String(value).replace(/\s+/g,'')`，
/// 模拟扫码「123 456」即此口径），再校验 6 位纯数字。二维码内容是纯邀请码
/// （审核示例内容即 6 位数字），分享文案形如「家庭邀请码：123456。打开「在这儿吗」，选择「输入邀请码加入家庭」。」，
/// 深链形如 `zaizhema://invite?code=123456`（短 scheme）或 `com.hxwl.zaizem://invite?code=123456`（包名 scheme）。
public enum InviteCodeParser {

    /// 输入框长度上限（family.html join-code 页 input maxlength=24）
    public static let inputMaxLength = 24

    /// 解析邀请码；成功返回去掉空白后的 6 位数字串，失败抛 `InviteCodeError`。
    public static func parse(_ raw: String) throws -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { throw InviteCodeError.empty }

        // 链接形式：zaizhema://invite?code=123456 / com.hxwl.zaizem://invite?code=123456
        if let comps = URLComponents(string: text), comps.scheme != nil {
            if let value = comps.queryItems?.first(where: { $0.name == "code" })?.value,
               !value.trimmingCharacters(in: .whitespaces).isEmpty {
                text = value
            } else if let last = comps.path.split(separator: "/").last,
                      last.allSatisfy({ ("0"..."9").contains($0) }) {
                text = String(last)
            }
        }

        // 原型口径：去掉全部空白再校验
        let stripped = text.components(separatedBy: .whitespacesAndNewlines).joined()
        if stripped.isEmpty { throw InviteCodeError.empty }

        let isASCIIDigits = !stripped.isEmpty && stripped.allSatisfy { ("0"..."9").contains($0) }
        if isASCIIDigits {
            guard stripped.count == 6 else { throw InviteCodeError.invalidLength }
            return stripped
        }

        // 夹在说明文字里（分享文案、剪贴板）：取第一段连续 6 位 ASCII 数字
        if let range = stripped.range(of: "[0-9]{6}", options: .regularExpression) {
            return String(stripped[range])
        }
        throw InviteCodeError.containsNonDigit
    }
}
