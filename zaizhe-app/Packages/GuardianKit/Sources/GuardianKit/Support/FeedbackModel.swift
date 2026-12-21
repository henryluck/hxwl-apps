import Capabilities
import CoreKit
import GuardianCore
import SwiftUI
import UIKit   // UIDevice.systemVersion（GuardianKit 允许 UIKit，禁的是厂商 SDK；显式 import——无模块 @_exported 转发）

/// 客服反馈表单模型：按 spec 字段渲染输入项，提交经 `ZhongtaiService.submitFeedback`。
/// 结果约定：`submit()` 返回 nil = 成功（呈现方经 `onSubmitResult(nil)` 收到并弹成功
/// toast「反馈已提交」）；返回非 nil = 失败文案（服务端 message 优先，缺失时本地兜底），
/// 由表单内 `errorText` 展示、不清空已输入内容。
@MainActor
public final class FeedbackModel: ObservableObject {
    public let fields: [AppSpec.Support.FeedbackField]
    private let zhongtai: any ZhongtaiService
    /// 提交结果回调：nil = 成功（呈现方弹成功 toast）；非 nil = 失败文案
    private let onSubmitResult: ((String?) -> Void)?
    @Published public var values: [String: String] = [:]
    @Published public var busy = false
    @Published public var errorText: String?

    public init(fields: [AppSpec.Support.FeedbackField], zhongtai: any ZhongtaiService,
                onSubmitResult: ((String?) -> Void)? = nil) {
        self.fields = fields
        self.zhongtai = zhongtai
        self.onSubmitResult = onSubmitResult
    }

    public func validationError() -> String? {
        FeedbackForm.validate(values: values, fields: fields)
    }

    /// 提交：组装 fields dict（只带非空项；选填空值不上报）+ 设备结构化字段。
    /// 修复轮 I-1：校验失败写 `errorText`（表单内 `feedback.error` 可见），不再只返回
    /// 字符串；payload 用 `FeedbackForm.resolvedValue`——picker 默认选项是事实值。
    public func submit() async -> String? {
        errorText = nil
        if let error = validationError() {
            errorText = error
            return error
        }
        busy = true
        defer { busy = false }
        var payloadFields: [String: String] = [:]
        for field in fields {
            let text = FeedbackForm.resolvedValue(for: field, values: values)
            if !text.isEmpty { payloadFields[field.key] = text }
        }
        let request = FeedbackRequest(
            fields: payloadFields,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
                as? String ?? "1.0.0",
            deviceModel: ProcessInfo.processInfo.physicalMachineName,
            systemVersion: systemVersionString)
        do {
            // 成功包络的 message 不经 FeedbackResult 透出（result 只有 id），
            // 成功提示统一用本地同文案（真实服务端 message 即「反馈已提交」）
            _ = try await zhongtai.submitFeedback(request)
            onSubmitResult?(nil)
            return nil
        } catch {
            // 失败：优先取 LocalizedError 的 errorDescription（承载服务端 message 的错误类型
            // 经它透出），缺失时本地兜底文案
            let message = (error as? LocalizedError)?.errorDescription
                ?? FeedbackForm.fallbackSubmitError
            errorText = message
            onSubmitResult?(message)
            return message
        }
    }

    /// UIDevice.systemVersion（UIKit 取值隔离在私有计算属性里）
    private var systemVersionString: String { UIDevice.current.systemVersion }
}

private extension ProcessInfo {
    /// 物理机型标识（iPhone14,2 形态；日志禁止出现手机号/坐标，机型标识允许）
    var physicalMachineName: String {
        var systemInfo = utsname()
        uname(&systemInfo)
        return withUnsafeBytes(of: &systemInfo.machine) { buffer -> String in
            let data = Data(buffer.prefix(64))
            if let name = String(data: data, encoding: .utf8)?.trimmingCharacters(
                in: CharacterSet(charactersIn: "\0 ")) , !name.isEmpty {
                return name
            }
            return "unknown"
        }
    }
}
