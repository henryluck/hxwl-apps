import XCTest
@testable import GuardianCore

/// 客服反馈表单纯校验与内置字段集（spec 未配 fields 时的兜底）
final class FeedbackFormTests: XCTestCase {
    private let fields: [AppSpec.Support.FeedbackField] = [
        .init(key: "type", label: "问题类型", kind: "picker",
              options: ["功能异常", "体验建议", "其他"], required: true),
        .init(key: "content", label: "反馈内容", kind: "text", options: nil, required: true),
        .init(key: "contact", label: "联系方式（选填）", kind: "text", options: nil, required: false),
    ]

    func testRequiredEmptyFailsWithFillPrompt() {
        // 修复轮 I-1：picker 默认选项是事实值——未动问题类型不再误报「请填写问题类型」，
        // 只缺内容时报内容；text 字段仍按 trim 后为空判定
        XCTAssertEqual(FeedbackForm.validate(values: [:], fields: fields), "请填写反馈内容")
        XCTAssertEqual(FeedbackForm.validate(values: ["type": "功能异常", "content": "  "], fields: fields),
                       "请填写反馈内容")
    }

    /// ① 必填 picker 无存值但有选项：默认选项成为事实值（validate 不再误报）
    func testResolvedValueDefaultsToFirstPickerOptionAndPassesValidation() {
        XCTAssertEqual(FeedbackForm.resolvedValue(for: fields[0], values: [:]), "功能异常")
        XCTAssertNil(FeedbackForm.validate(values: [:], fields: [fields[0]]))
    }

    /// ② 必填 picker 的 options 为空且无存值：仍返回「请填写{label}」
    func testEmptyOptionsPickerWithoutValueStillFailsValidation() {
        let emptyOptions = AppSpec.Support.FeedbackField(
            key: "type", label: "问题类型", kind: "picker", options: [], required: true)
        XCTAssertEqual(FeedbackForm.resolvedValue(for: emptyOptions, values: [:]), "")
        XCTAssertEqual(FeedbackForm.validate(values: [:], fields: [emptyOptions]), "请填写问题类型")
    }

    /// ③ 用户选了第二项：resolvedValue 是用户选的项，不是默认项
    func testResolvedValueKeepsUserChoice() {
        XCTAssertEqual(FeedbackForm.resolvedValue(for: fields[0], values: ["type": "体验建议"]), "体验建议")
    }

    func testAllFilledPassesAndOptionalUntouched() {
        let values = ["type": "功能异常", "content": "地图不动", "contact": ""]
        XCTAssertNil(FeedbackForm.validate(values: values, fields: fields))
    }

    func testBuiltInFieldsShapeMatchesSpecJSON() {
        XCTAssertEqual(FeedbackForm.builtInFields.map(\.key), ["type", "content", "contact"])
        XCTAssertTrue(FeedbackForm.builtInFields.allSatisfy { $0.kind == "picker" || $0.kind == "text" })
        XCTAssertEqual(FeedbackForm.fallbackSuccessToast, "反馈已提交")
        XCTAssertEqual(FeedbackForm.fallbackSubmitError, "网络不给力，请稍后重试")
    }

    func testSpecJSONFieldsDecodeAndLegacyOmitsFields() throws {
        // Step 11b 的 spec.json 字段集可解码；旧 spec（无 fields 键）仍照常解码（可选字段）
        let json = """
        {"enabled": true, "fields": [
          {"key": "type", "label": "问题类型", "kind": "picker",
           "options": ["功能异常", "体验建议", "其他"], "required": true},
          {"key": "content", "label": "反馈内容", "kind": "text", "required": true},
          {"key": "contact", "label": "联系方式（选填）", "kind": "text", "required": false}
        ]}
        """.data(using: .utf8)!
        let feedback = try JSONDecoder().decode(AppSpec.Support.Feedback.self, from: json)
        XCTAssertEqual(feedback.fields?.count, 3)
        XCTAssertEqual(feedback.fields?.first?.options?.count, 3)
        XCTAssertEqual(feedback.fields?.last?.required, false)
        let legacy = try JSONDecoder().decode(AppSpec.Support.Feedback.self,
                                              from: Data(#"{"enabled": true}"#.utf8))
        XCTAssertNil(legacy.fields)
    }
}
