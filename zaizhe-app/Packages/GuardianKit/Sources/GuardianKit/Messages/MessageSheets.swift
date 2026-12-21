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

/// 回复上下文（kind = "greet"|"peace"；senderName/body 供弹层展示原文）
public struct ReplyContext {
    public let messageId: Int
    public let kind: String
    public let senderName: String
    public let body: String

    public init(messageId: Int, kind: String, senderName: String, body: String) {
        self.messageId = messageId
        self.kind = kind
        self.senderName = senderName
        self.body = body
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
    public func sendGreet(toUserId: Int, text: String) async -> Bool {
        await send(toUserId: toUserId, text: text) {
            try await self.familyService.sendMessage(toUserId: toUserId, text: text)
        }
    }

    /// 发报平安（父母身份；服务端 kind=peace）
    public func sendPeace(toUserId: Int, text: String) async -> Bool {
        await send(toUserId: toUserId, text: text) {
            try await self.familyService.sendMessage(toUserId: toUserId, text: text)
        }
    }

    /// 回复（仅收件人；失败展示服务端原文，如「只有收件人可以回复」）
    public func reply(messageId: Int, kind: String, text: String) async -> Bool {
        await send(toUserId: 0, text: text) {
            try await self.familyService.replyMessage(messageId: messageId, text: text)
        }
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

// MARK: - 回复弹层（回复报平安/回复问候；快捷语 spec §4.4；标题自拟）

public struct ReplySheet: View {
    let context: ReplyContext
    let onClose: () -> Void
    @StateObject private var model: MessageSendModel
    @State private var selected = ""

    public init(context: ReplyContext, familyService: FamilyService, onClose: @escaping () -> Void) {
        self.context = context
        self.onClose = onClose
        _model = StateObject(wrappedValue: MessageSendModel(familyService: familyService))
    }

    private var words: [String] {
        context.kind == FeedItemKind.peace.rawValue
            ? MessageQuickWords.replyPeace : MessageQuickWords.replyGreet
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
            // 快捷语列表可滚动（与报平安 / 发问候弹层同构同口径，见各 body 内注释）
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(words, id: \.self) { word in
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
                        .accessibilityIdentifier("reply.word.\(word)")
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
                    if await model.reply(messageId: context.messageId,
                                         kind: context.kind, text: selected) {
                        onClose()
                    }
                }
            } label: {
                Text("发送回复")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 46)
                    .background(Capsule().fill(selected.isEmpty || model.busy
                                              ? GuardianTheme.separator : GuardianTheme.primary))
            }
            .disabled(selected.isEmpty || model.busy)
            .accessibilityIdentifier("reply.send")
        }
        .padding(20)
        .presentationDetents([.medium])
    }
}
