import GuardianCore
import SwiftUI

/// 客服反馈弹层（原型 services.support 标题「客服反馈」逐字；表单为自拟——
/// 原型该入口是审核占位，无表单；字段按 spec.support.feedback.fields 动态渲染）。
public struct FeedbackSheet: View {
    @StateObject private var model: FeedbackModel
    private let onClose: () -> Void

    public init(model: FeedbackModel, onClose: @escaping () -> Void) {
        _model = StateObject(wrappedValue: model)
        self.onClose = onClose
    }

    public var body: some View {
        NavigationStack {
            Form {
                ForEach(model.fields, id: \.key) { field in
                    if field.kind == "picker", let options = field.options, !options.isEmpty {
                        Picker(field.label, selection: binding(for: field, options: options)) {
                            ForEach(options, id: \.self) { option in
                                Text(option).tag(option)
                            }
                        }
                        .accessibilityIdentifier("feedback.\(field.key)")
                    } else {
                        TextField(field.label, text: binding(for: field), axis: .vertical)
                            // lineLimit 区间重载（iOS 16）：内容框 3-6 行弹性，其余单行
                            .lineLimit(field.key == "content" ? (3...6) : (1...1))
                            .accessibilityIdentifier("feedback.\(field.key)")
                    }
                }
                if let error = model.errorText {
                    Text(error)
                        .font(.system(size: 13))
                        .foregroundColor(GuardianTheme.sosRed)
                        .accessibilityIdentifier("feedback.error")
                }
            }
            .navigationTitle("客服反馈")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { onClose() }
                        .accessibilityIdentifier("feedback.close")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(model.busy ? "提交中…" : "提交") {
                        Task {
                            if await model.submit() == nil {
                                onClose()
                            }
                        }
                    }
                    .disabled(model.busy)
                    .accessibilityIdentifier("feedback.submit")
                }
            }
            .background(GuardianTheme.background)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feedback.root")
    }

    private func binding(for field: AppSpec.Support.FeedbackField,
                         options: [String]? = nil) -> Binding<String> {
        Binding(
            get: {
                // 修复轮 I-1：picker 的默认显示值就是事效值（与 validate/payload 同源）；
                // get 不回写 values；text 字段保持存值原样（trim 会打断输入中的空格）
                if options != nil {
                    FeedbackForm.resolvedValue(for: field, values: model.values)
                } else {
                    model.values[field.key] ?? ""
                }
            },
            set: { model.values[field.key] = $0 })
    }
}
