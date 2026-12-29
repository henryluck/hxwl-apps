import Capabilities
import CoreKit
import GuardianCore
import SwiftUI

/// 久未出门提醒设置（原型 inactivity：开关 + 时长 chips + 关怀消息开关 + 文本框 + 暖心话术 + 气泡预览）。
/// 仅创建者可改（isCreator=false 全部禁用并展示只读提示）；保存接 /family/inactivity。
public struct InactivityView: View {
    @ObservedObject var router: AppRouter
    private let familyService: FamilyService
    /// 保留：接口签名按前序计划冻结；当前实现未使用（锁态由入口行 LockPolicy 把门）
    private let entitlement: any EntitlementReading
    private let isCreator: Bool

    @State private var enabled: Bool
    @State private var hours: Int
    @State private var sendMessage: Bool
    @State private var message: String
    @State private var saving = false

    public init(familyService: FamilyService, entitlement: any EntitlementReading,
                router: AppRouter, isCreator: Bool) {
        self.familyService = familyService
        self.entitlement = entitlement
        self.router = router
        self.isCreator = isCreator
        let settings = familyService.snapshot?.family.inactivity
        _enabled = State(initialValue: settings?.enabled ?? true)
        _hours = State(initialValue: settings?.hours ?? InactivityForm.defaultHours)
        _sendMessage = State(initialValue: settings?.sendMessage ?? true)
        // Minor-6：安全解包（原型初值口径——存了非空消息用存值，否则默认话术）
        let savedMessage = settings?.message ?? ""
        _message = State(initialValue: savedMessage.isEmpty
                         ? InactivityForm.defaultMessage : savedMessage)
    }

    public var body: some View {
        ScrollView {
            // 测试反馈（12.22 表 row=11）：页面内容太挤——此前为塞进 SE 一屏把卡间距 /
            // 内边距 / 控件高度全面收紧，实际页面在 ScrollView 内不必强行一屏。卡间距
            // 10→14、卡内边距 13→16、卡内纵向间距 10→12，层级恢复可读。
            VStack(alignment: .leading, spacing: 14) {
                basicCard
                careCard
                if isCreator {
                    Button {
                        Task { await save() }
                    } label: {
                        Text("保存提醒设置")
                    }
                    .buttonStyle(InvitePrimaryStyle())
                    .disabled(saving)
                    .padding(.top, 4)
                    .accessibilityIdentifier("inactivity.save")
                } else {
                    Text("可查看当前的提醒时长与关怀消息内容，如需调整请联系建家家人修改。")
                        .font(.system(size: 12.5))
                        .foregroundColor(GuardianTheme.textSecondary)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, GuardianTheme.hMargin)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(GuardianTheme.background.ignoresSafeArea())
        .navigationTitle("久未出门提醒")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inactivity.root")
    }

    /// 卡一：开关 + 触发时长（文案逐字 child.html）
    private var basicCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            toggleRow(title: "开启久未出门提醒",
                      subtitle: "父母超过设定时长未离开「家」时温和提醒",
                      // Minor-7（原型 child.html:1382–1383）：关总开关只「禁用」关怀消息开关、
                      // 保留其原值——重开总开关即恢复；保存请求原样带 sendMessage
                      isOn: Binding(get: { enabled },
                                    set: { enabled = $0 }),
                      disabled: !isCreator)
            VStack(alignment: .leading, spacing: 8) {
                Text("提醒触发时长")
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.textSecondary)
                HStack(spacing: 8) {
                    ForEach(InactivityForm.allowedHours, id: \.self) { value in
                        Button {
                            hours = value
                        } label: {
                            Text("\(value) 小时")
                                .font(.system(size: 13, weight: hours == value ? .medium : .regular))
                                .foregroundColor(hours == value ? .white : GuardianTheme.textSecondary)
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 14)
                                .frame(minHeight: 34)
                                .background(
                                    Capsule().fill(hours == value ? GuardianTheme.primary : GuardianTheme.card)
                                        .overlay(Capsule().stroke(Color(hex: "E1D8F2"), lineWidth: 1))
                                )
                        }
                        .disabled(!isCreator || !enabled)
                        .accessibilityIdentifier("inactivity.hours.\(value)")
                    }
                    Spacer()
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inactivity.basicCard")
    }

    /// 卡二：关怀消息（文案逐字 child.html + 暖心话术 chips + 预览气泡）。
    /// 纵向尺寸按 R-48-19 对照原型 CSS 收紧：卡片内边距 16→13（.fence-form-card），
    /// 输入框最小高 78→62（.fence-field textarea min-height 78px 按 9:16 比例），
    /// 快捷语胶囊 32→28 / 间距 7→6（.quick-chip padding 5px 11px、.chip-grid gap 7px），
    /// 预览盒 13→10 / 气泡 11→9（.msg-preview-box 12px 14px、.msg-bubble 9px 12px）。
    private var careCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            toggleRow(title: "提醒同时发送关怀消息",
                      subtitle: "向父母发送自定义温暖问候，替代生硬的系统告警",
                      isOn: Binding(get: { sendMessage },
                                    set: { sendMessage = $0 }),
                      disabled: !isCreator || !enabled)
            VStack(alignment: .leading, spacing: 8) {
                Text("自定义消息内容")
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.textSecondary)
                // 测试反馈（12.29 表 row=48）：① 截图框出的「输入框」与「预览框」样式分不清——
                // 输入框加高到与预览气泡同高（72）、白底 + 紫描边，明确是可编辑区；
                // ② 预览盒禁灰（浅灰底 + 灰字、不可输入的观感）；③ 快捷语显示完整不截断。
                TextField("输入想对父母说的温暖话语…", text: Binding(
                    get: { message },
                    set: { message = String($0.prefix(InactivityForm.messageLimit)) }
                ))
                .disabled(!isCreator || !enabled || !sendMessage)
                .font(.system(size: 14.5))
                .foregroundColor(GuardianTheme.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, 13)
                .frame(height: 72)   // row=48：与预览气泡同高，输入/预览一眼可辨
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(GuardianTheme.card)
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color(hex: "B7A4E0"), lineWidth: 1.5))   // 原型色，无对应令牌；可编辑强调边
                )
                .accessibilityIdentifier("inactivity.messageField")
                if isCreator && enabled && sendMessage {
                    // 快捷话术纵向单列（原型 .chip-grid wrap 后一行一条；审核稿 25 B-1）。
                    // row=48 第 3 条：内容完整显示、不再 `…` 截断——胶囊随文字自适应宽度，
                    // 过长时自然换行（lineLimit 去掉），不改 chip 的单行居中布局。
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(InactivityForm.warmMessages.enumerated()), id: \.offset) { _, tpl in
                            Button {
                                message = tpl
                            } label: {
                                Text(tpl)
                                    .font(.system(size: 12.5))
                                    .foregroundColor(GuardianTheme.textPurple)
                                    .multilineTextAlignment(.leading)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                                            .fill(Color(hex: "F6F3FC")))
                            }
                            .accessibilityIdentifier("inactivity.warm")
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(InactivityForm.previewLead(enabled: enabled, sendMessage: sendMessage, hours: hours))
                        .font(.system(size: 11.5))
                        .foregroundColor(GuardianTheme.textPurple)
                    // 测试反馈（12.22 表 row=11）：自定义消息在预览框内应垂直居中，此前贴顶
                    // ——给气泡 minHeight 并居中对齐。
                    // row=48 第 1 条：预览盒禁灰——浅灰底 + 灰字，呈「只读、不可输入」观感，
                    // 与上方白底紫边输入框区分。
                    Text(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                         ? InactivityForm.emptyPreviewText
                         : message.trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(.system(size: 13.5))
                        .foregroundColor(GuardianTheme.textSecondary)
                        .lineSpacing(3)
                        .multilineTextAlignment(.center)
                        .padding(11)
                        .frame(maxWidth: .infinity, minHeight: 72, alignment: .center)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color(hex: "F3F1F6"))   // 原型色，无对应令牌；禁灰只读底
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(Color(hex: "E5DDF4"), lineWidth: 1))
                        )
                        .accessibilityIdentifier("inactivity.previewBubble")
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(Color(hex: "F6F3FC"))
                )
                .accessibilityIdentifier("inactivity.preview")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inactivity.careCard")
    }

    /// 开关行（原型 v3-sw-row / v3-sw：左侧标题说明、右侧 46×27 胶囊开关）
    private func toggleRow(title: String, subtitle: String,
                           isOn: Binding<Bool>, disabled: Bool) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .lineSpacing(2)
            }
            Spacer()
            Capsule()
                .fill(isOn.wrappedValue ? GuardianTheme.primary : Color(hex: "D9D1E8"))
                .frame(width: 46, height: 27)
                .overlay(alignment: .leading) {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 21, height: 21)
                        .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                        .offset(x: isOn.wrappedValue ? 22 : 3)
                        .animation(.easeInOut(duration: 0.18), value: isOn.wrappedValue)
                }
                .onTapGesture {
                    guard !disabled else { return }
                    isOn.wrappedValue.toggle()
                }
                .opacity(disabled ? 0.5 : 1)
                .accessibilityIdentifier("inactivity.toggle.\(title)")
        }
    }

    /// 保存（/family/inactivity；校验先行；成功 toast child.html 逐字并回设置页）
    private func save() async {
        if let problem = InactivityForm.validate(enabled: enabled, sendMessage: sendMessage,
                                                 message: message) {
            router.showToast(InactivityForm.toast(for: problem))
            return
        }
        guard !saving else { return }
        saving = true
        defer { saving = false }
        let request = InactivitySettingsRequest(enabled: enabled, hours: hours,
                                                sendMessage: sendMessage,
                                                message: message.trimmingCharacters(in: .whitespacesAndNewlines))
        do {
            _ = try await familyService.setInactivity(request)
            router.showToast("已保存久未出门提醒设置")   // child.html toast 逐字
            if !router.homePath.isEmpty { router.homePath.removeLast() }
        } catch let error as APIError {
            router.showToast(error.message)   // 「提醒时长仅支持 8/12/24/36 小时」等
        } catch {
            router.showToast("网络不给力，请稍后重试")   // 自拟
        }
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
            .fill(GuardianTheme.card)
            .overlay(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                .stroke(Color(hex: "E1D8F2"), lineWidth: 1))
    }
}
