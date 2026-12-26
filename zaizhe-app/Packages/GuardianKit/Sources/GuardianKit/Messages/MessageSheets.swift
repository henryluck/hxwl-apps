import Capabilities
import Combine
import CoreKit
import GuardianCore
import SwiftUI

// MARK: - 上下文（计划 Interfaces 逐字；AppSheet 五个新 case 的载荷）

/// 发问候上下文（target 取快照 Member；quick words 按 targetRole 现取；preselected = 快捷语点击直弹预选）
public struct GreetContext {
    public let userId: Int
    public let name: String
    public let role: FamilyRole
    public let preselected: String?

    public init(userId: Int, name: String, role: FamilyRole, preselected: String? = nil) {
        self.userId = userId
        self.name = name
        self.role = role
        self.preselected = preselected
    }
}

/// 报平安上下文
public struct PeaceContext {
    public let userId: Int
    public let name: String
    public let role: FamilyRole

    public init(userId: Int, name: String, role: FamilyRole) {
        self.userId = userId
        self.name = name
        self.role = role
    }
}

/// 回复上下文（kind = "greet"|"peace"；senderName/body 供弹层展示原文；templateId 为发送时冻结的模板）
public struct ReplyContext {
    public let messageId: Int
    public let kind: String
    public let senderName: String
    public let body: String
    public let templateId: String?

    public init(messageId: Int, kind: String, senderName: String, body: String, templateId: String? = nil) {
        self.messageId = messageId
        self.kind = kind
        self.senderName = senderName
        self.body = body
        self.templateId = templateId
    }
}

// MARK: - 发送模型（失败保持弹层并提示重试、不写入动态——附录 A）

/// 消息发送模型（问候/报平安/回复共用）。
@MainActor
public final class MessageSendModel: ObservableObject {
    @Published public private(set) var busy = false
    @Published public var errorText = ""

    private let familyService: FamilyService

    public init(familyService: FamilyService) {
        self.familyService = familyService
    }

    /// 发问候（子女身份；服务端 kind=greet）
    public func sendGreet(toUserId: Int, text: String, templateId: String? = nil) async -> Bool {
        await send(toUserId: toUserId, text: text) {
            try await self.familyService.sendMessage(toUserId: toUserId, text: text, templateId: templateId)
        }
    }

    /// 发报平安（父母身份；服务端 kind=peace）
    public func sendPeace(toUserId: Int, text: String, templateId: String? = nil) async -> Bool {
        await send(toUserId: toUserId, text: text) {
            try await self.familyService.sendMessage(toUserId: toUserId, text: text, templateId: templateId)
        }
    }

    /// 回复（仅收件人；optionId 优先，失败展示服务端原文如「只有收件人可以回复」）
    public func reply(messageId: Int, optionId: String?, text: String?) async -> Bool {
        await send(toUserId: 0, text: text ?? optionId ?? "") {
            try await self.familyService.replyMessage(messageId: messageId, optionId: optionId, text: text)
        }
    }

    /// 拉候选：服务端按发送时冻结的 templateId 下发 3 条；已回复返回空候选并带回读
    public func loadOptions(messageId: Int) async throws -> MessageOptionsResult {
        try await familyService.messageOptions(messageId: messageId)
    }

    private func send(toUserId: Int, text: String,
                      action: @escaping () async throws -> Message) async -> Bool {
        guard !busy else { return false }
        if let problem = MessageTextRule.validate(text) {
            errorText = problem
            return false
        }
        busy = true
        defer { busy = false }
        do {
            _ = try await action()
            errorText = ""
            return true
        } catch let error as APIError {
            errorText = error.message   // 9007/9028 等服务端原文（契约 §5）
            return false
        } catch {
            errorText = "网络不给力，请稍后重试"   // 自拟（网络层兜底，与 ParentHomeView.fireSOS 同文案）
            return false
        }
    }
}

// MARK: - 发问候弹层（原型 child.html openGreet：`向{name}发问候` + 快捷语列表 + `发送问候`）

public struct GreetSheet: View {
    let context: GreetContext
    let onClose: () -> Void
    @StateObject private var model: MessageSendModel
    @State private var selected: String

    public init(context: GreetContext, familyService: FamilyService, onClose: @escaping () -> Void) {
        self.context = context
        self.onClose = onClose
        _model = StateObject(wrappedValue: MessageSendModel(familyService: familyService))
        _selected = State(initialValue: context.preselected ?? "")
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("向\(context.name)发问候")
                .font(.system(size: 19, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
            // 快捷语列表可滚动（X-发问候弹层体检：SE 375×667 的 medium detent 装不下
            // 全部选项行，此前整列溢出把标题顶出弹层顶缘、主按钮压到屏幕底缘之下——
            // 标题与主按钮固定在弹层上下缘，列表在中间滚动，滚动指示系统默认可见）
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(MessageQuickWords.greetWords(targetRole: context.role), id: \.self) { word in
                        let isSelected = selected == word
                        Button {
                            selected = word
                        } label: {
                            Text(word)
                                .font(.system(size: 15, weight: isSelected ? .medium : .regular))
                                .foregroundColor(isSelected ? GuardianTheme.primary : GuardianTheme.textPrimary)
                                .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                                .padding(.horizontal, 14)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(isSelected ? GuardianTheme.lightPurple : Color(hex: "F6F3FC"))
                                )
                        }
                        .accessibilityIdentifier("greet.word.\(word)")
                    }
                }
            }
            if !model.errorText.isEmpty {
                Text(model.errorText)
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.sosRed)
            }
            Button {
                guard !selected.isEmpty else { return }
                Task {
                    if await model.sendGreet(toUserId: context.userId, text: selected) {
                        onClose()
                    }
                }
            } label: {
                Text("发送问候")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 46)
                    .background(Capsule().fill(selected.isEmpty || model.busy
                                              ? GuardianTheme.separator : GuardianTheme.primary))
            }
            .disabled(selected.isEmpty || model.busy)
            .accessibilityIdentifier("greet.send")
        }
        .padding(20)
        .presentationDetents([.medium])
    }
}

// MARK: - 报平安弹层（原型 family.html data-ph-greet：`向{name}报平安` + quick() 快捷语；确认按钮自拟「发送报平安」）

public struct PeaceSheet: View {
    let context: PeaceContext
    let onClose: () -> Void
    @StateObject private var model: MessageSendModel
    @State private var selected = ""

    public init(context: PeaceContext, familyService: FamilyService, onClose: @escaping () -> Void) {
        self.context = context
        self.onClose = onClose
        _model = StateObject(wrappedValue: MessageSendModel(familyService: familyService))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("向\(context.name)报平安")
                .font(.system(size: 19, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
            // 快捷语列表可滚动（X-报平安弹层 A 级：标题被弹层顶缘裁切、主按钮半截在
            // 屏幕底缘之下——SE medium detent 装不下六行选项，标题与主按钮固定、列表滚动）
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(MessageQuickWords.peaceWords(targetRole: context.role), id: \.self) { word in
                        let isSelected = selected == word
                        Button {
                            selected = word
                        } label: {
                            Text(word)
                                .font(.system(size: 15, weight: isSelected ? .medium : .regular))
                                .foregroundColor(isSelected ? GuardianTheme.primary : GuardianTheme.textPrimary)
                                .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                                .padding(.horizontal, 14)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(isSelected ? GuardianTheme.lightPurple : Color(hex: "F6F3FC"))
                                )
                        }
                        .accessibilityIdentifier("peace.word.\(word)")
                    }
                }
            }
            if !model.errorText.isEmpty {
                Text(model.errorText)
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.sosRed)
            }
            Button {
                guard !selected.isEmpty else { return }
                Task {
                    if await model.sendPeace(toUserId: context.userId, text: selected) {
                        onClose()
                    }
                }
            } label: {
                Text("发送报平安")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 46)
                    .background(Capsule().fill(selected.isEmpty || model.busy
                                              ? GuardianTheme.separator : GuardianTheme.primary))
            }
            .disabled(selected.isEmpty || model.busy)
            .accessibilityIdentifier("peace.send")
        }
        .padding(20)
        .presentationDetents([.medium])
    }
}

// MARK: - 回复弹层（V4.12.2：打开时按原消息 ID 拉 3 条候选；不预选；提交期间锁定）

public struct ReplySheet: View {
    let context: ReplyContext
    let onClose: () -> Void
    @StateObject private var model: MessageSendModel
    @State private var options: [ReplyOption] = []
    @State private var loading = true
    @State private var loadFailed = false
    /// 服务端明确拒绝时的原文（9028 等；非网络故障，重试无意义）
    @State private var serverErrorText: String?
    @State private var selectedOptionId: String?
    /// 已回复时服务端回读的回复正文
    @State private var loadedReply: String?

    public init(context: ReplyContext, familyService: FamilyService, onClose: @escaping () -> Void) {
        self.context = context
        self.onClose = onClose
        _model = StateObject(wrappedValue: MessageSendModel(familyService: familyService))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("回复\(context.senderName)")
                .font(.system(size: 19, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
            Text(context.body)
                .font(.system(size: 13))
                .foregroundColor(GuardianTheme.textSecondary)
                .lineLimit(2)

            if loading {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .frame(minHeight: 150)
            } else if let serverErrorText {
                // 服务端明确拒绝：展示原文，不提供无效重试
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(size: 28))
                        .foregroundColor(GuardianTheme.textSecondary)
                    Text(serverErrorText)
                        .font(.system(size: 14))
                        .foregroundColor(GuardianTheme.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 150)
            } else if loadFailed {
                // 测试反馈（12.25 表 row=29）：「有时能回复有时不能」——候选拉取失败时
                // 此前只有一行小字「候选加载失败」+ 细字「重试」，用户看不出这是可恢复的
                // 瞬时故障，观感就是「这条回复不了」。改为明确的可重试提示 + 主按钮式重试。
                VStack(spacing: 12) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 28))
                        .foregroundColor(GuardianTheme.textSecondary)
                    Text("回复选项加载失败")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(GuardianTheme.textPrimary)
                    Text("网络不稳定，重试即可回复")
                        .font(.system(size: 13))
                        .foregroundColor(GuardianTheme.textSecondary)
                    Button {
                        Task { await loadOptions() }
                    } label: {
                        Text("重新加载")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 42)
                            .background(Capsule().fill(GuardianTheme.primary))
                    }
                    .accessibilityIdentifier("reply.retry")
                }
                .frame(maxWidth: .infinity, minHeight: 150)
            } else if options.isEmpty {
                // 已回复（服务端回读）或其他设备已回复：展示现状、不可再提交
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 28))
                        .foregroundColor(GuardianTheme.primary)
                    Text("已回复")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(GuardianTheme.textPrimary)
                    if let reply = loadedReply, !reply.isEmpty {
                        Text("你回复：\(reply)")
                            .font(.system(size: 13))
                            .foregroundColor(GuardianTheme.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 150)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(options) { option in
                            let isSelected = selectedOptionId == option.optionId
                            Button {
                                guard !model.busy else { return }
                                selectedOptionId = option.optionId
                            } label: {
                                Text(option.text)
                                    .font(.system(size: 15, weight: isSelected ? .medium : .regular))
                                    .foregroundColor(isSelected ? GuardianTheme.primary : GuardianTheme.textPrimary)
                                    .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                                    .padding(.horizontal, 14)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(isSelected ? GuardianTheme.lightPurple : Color(hex: "F6F3FC"))
                                    )
                            }
                            .disabled(model.busy)
                            .accessibilityIdentifier("reply.option.\(option.optionId)")
                        }
                    }
                }
            }
            if !model.errorText.isEmpty {
                Text(model.errorText)
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.sosRed)
            }
            Button {
                guard let optionId = selectedOptionId, !model.busy else { return }
                Task {
                    if await model.reply(messageId: context.messageId, optionId: optionId, text: nil) {
                        onClose()
                    }
                }
            } label: {
                Text("发送回复")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 46)
                    .background(Capsule().fill(selectedOptionId == nil || model.busy || loading
                                              ? GuardianTheme.separator : GuardianTheme.primary))
            }
            .disabled(selectedOptionId == nil || model.busy || loading)
            .accessibilityIdentifier("reply.send")
        }
        .padding(20)
        .presentationDetents([.medium])
        .task { await loadOptions() }
    }

    private func loadOptions() async {
        loading = true
        loadFailed = false
        serverErrorText = nil
        do {
            let result = try await model.loadOptions(messageId: context.messageId)
            options = result.options
            loadedReply = result.reply
            selectedOptionId = nil   // 不预选
        } catch let error as APIError {
            // 服务端明确拒绝（9028「回复选项已更新，请重新打开」等）：不是网络问题，
            // 重试同一条请求仍会失败——直接展示服务端原文，不走「重新加载」。
            options = []
            serverErrorText = error.message
        } catch {
            options = []
            loadFailed = true
        }
        loading = false
    }
}
