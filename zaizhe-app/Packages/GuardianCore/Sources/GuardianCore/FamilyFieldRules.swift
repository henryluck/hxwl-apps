import Foundation

// MARK: - 家庭资料字段校验（Task 35；口径与 ios-server users.py / families.py 一致）

/// 称呼 / 电话 / 家庭名的提交前校验（去首尾空白；错误文案与服务端逐字一致，
/// 页面先行拦截，服务端文案兜底）。返回 nil = 通过；非 nil = 展示文案。
public enum FamilyFieldRules {
    /// 称呼上限（users.py：`1 <= len <= 10`）
    public static let displayNameMax = 10
    /// 电话位数（测试反馈 12.22 表 row=8：手机号应为 11 位；此前沿用服务端 ≤16 上限，
    /// 输入框只截长不校验位数，错号/短号都能提交）。输入框截断与校验同用此值。
    public static let phoneMax = 11
    /// 家庭名上限（families.py：`1 <= len <= 12`）
    public static let familyNameMax = 12

    /// 称呼：1–10 个字（服务端文案「称呼需为 1–10 个字」）
    public static func validateDisplayName(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= displayNameMax else {
            return "称呼需为 1–\(displayNameMax) 个字"
        }
        return nil
    }

    /// 电话：可空（清空 = 不展示），非空必须为 11 位数字（测试反馈 12.22 表 row=8）。
    /// 页面先行拦截；服务端 ≤16 的宽松校验兜底不变。
    public static func validatePhone(_ raw: String) -> String? {
        let phone = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !phone.isEmpty else { return nil }
        guard phone.count == phoneMax, phone.allSatisfy(\.isNumber) else {
            return "请输入 \(phoneMax) 位手机号"
        }
        return nil
    }

    /// 家庭名：1–12 个字（服务端文案「家庭名称需为 1–12 个字」）
    public static func validateFamilyName(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= familyNameMax else {
            return "家庭名称需为 1–\(familyNameMax) 个字"
        }
        return nil
    }
}
