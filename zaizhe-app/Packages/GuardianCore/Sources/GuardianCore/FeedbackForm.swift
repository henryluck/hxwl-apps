import Foundation

/// 客服反馈表单纯校验（提交走 `ZhongtaiService.submitFeedback` → /api/v1/support/feedback）。
/// 服务端口径：`data.fields` 为动态键值 dict（save_feedback fields 优先、顶层兜底）；
/// `appVersion/deviceModel/systemVersion` 由 `FeedbackRequest` 结构化字段承载。
public enum FeedbackForm {
    /// 字段的事效值（修复轮 I-1）：picker（options 非空）没有存值时取 `options.first`
    /// ——picker 默认显示的那个选项就是提交值，不是仅显示的合成值；其余取存值 trim。
    /// `validate`、`FeedbackModel.submit()` 组装 payload、`FeedbackSheet` 的 picker
    /// binding get 三处统一走它，保证「显示的默认值 = 校验值 = 提交值」。
    public static func resolvedValue(for field: AppSpec.Support.FeedbackField,
                                     values: [String: String]) -> String {
        if field.kind == "picker", let options = field.options, !options.isEmpty,
           values[field.key] == nil {
            return options[0]
        }
        return (values[field.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 逐字段校验：required 且事效值为空 → 「请填写{label}」（自拟）；全通过返回 nil
    public static func validate(values: [String: String],
                                fields: [AppSpec.Support.FeedbackField]) -> String? {
        for field in fields {
            guard field.required == true else { continue }
            if resolvedValue(for: field, values: values).isEmpty {
                return "请填写\(field.label)"
            }
        }
        return nil
    }

    /// spec 未配 fields 时的内置表单（与 `Resources/spec.json` 的占位字段集一致，自拟）
    public static let builtInFields: [AppSpec.Support.FeedbackField] = [
        .init(key: "type", label: "问题类型", kind: "picker",
              options: ["功能异常", "体验建议", "其他"], required: true),
        .init(key: "content", label: "反馈内容", kind: "text", options: nil, required: true),
        .init(key: "contact", label: "联系方式（选填）", kind: "text", options: nil, required: false),
    ]

    /// 提交成功 toast：服务端 message（真实服务端为「反馈已提交」）非空优先；
    /// 空（桩后端/离线兜底路径）用本地同文案（自拟兜底，与服务端一致）
    public static let fallbackSuccessToast = "反馈已提交"
    /// 提交失败的本地兜底（服务端 message 优先；网络层无 message 时用，自拟）
    public static let fallbackSubmitError = "网络不给力，请稍后重试"
}
