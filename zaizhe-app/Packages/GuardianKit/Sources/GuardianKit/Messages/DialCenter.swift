import CoreKit
import GuardianCore
import SwiftUI
import UIKit

// MARK: - 上下文（计划 Interfaces 逐字）

/// 拨号上下文（R-rt-10：样式决定标题/无号码文案的上下文出处）
public struct DialContext {
    public let name: String
    public let phone: String
    public let style: DialCopyStyle

    public init(name: String, phone: String, style: DialCopyStyle) {
        self.name = name
        self.phone = phone
        self.style = style
    }
}

/// 无号码上下文
public struct NoPhoneContext {
    public let name: String
    public let style: DialCopyStyle

    public init(name: String, style: DialCopyStyle) {
        self.name = name
        self.style = style
    }
}

/// 拨号入口（Task 40）：首页卡片/联系卡/SOS 详情/警示层/家庭设置共用（唯一实现，收敛 Task 35 私有弹层）。
/// 无号码 → 无号码提示弹层（标题与文案由 `style` 决定，DialCopy）；有号码 → **直接 tel: 拨号**，
/// 由系统弹自己的拨号确认（测试反馈 12.23 row=18：不再叠一层 App 内确认弹窗）。
/// `open` 完成回调判失败给 toast（R-rt-17：canOpenURL 受白名单约束已弃用；
/// 闭合 Task 35 修复轮 M-9：`tel:` 打开失败无反馈）。
@MainActor
public enum DialCenter {

    /// 拨号入口：判断号码后按上下文样式弹对应弹层。
    public static func requestCall(memberName: String, phone: String,
                                   style: DialCopyStyle, router: AppRouter) {
        let trimmed = phone.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            router.present(sheet: .noPhone(NoPhoneContext(name: memberName, style: style)))
            return
        }
        placeCall(phone: trimmed, router: router)
    }

    /// 拨号弹层「拨打」回调：取纯数字拨 tel:；打不开 → toast（自拟，列入自拟清单）。
    /// R-rt-17（修复轮 C-1）：不用 `canOpenURL` 前置——工程白名单
    /// `LSApplicationQueriesSchemes` 只有 weixin，iOS 9 起未列入白名单的 scheme 查询恒
    /// false，会把所有入口的「拨打」挡死；`open` 不受白名单约束。失败由打开结果的完成
    /// 回调判断：真机成功唤起系统拨号确认回调 true；模拟器 / 无电话能力设备回调 false →
    /// 诚实的失败反馈（M-9 闭合）。回调线程 UIKit 头文件承诺主队列，但闭包非隔离，
    /// 碰 `router`（@MainActor）显式切回主 actor（与 AppContainer 回调接线同款；
    /// `Task { @MainActor }` 是既有回调模式，不是呈现时序延迟）。
    public static func placeCall(phone: String, router: AppRouter) {
        let digits = phone.filter { $0.isNumber }
        guard let url = URL(string: "tel://\(digits)") else { return }
        UIApplication.shared.open(url, options: [:]) { opened in
            guard !opened else { return }
            Task { @MainActor in
                router.showToast("无法打开拨号，请稍后重试")   // 自拟（打开失败兜底）
            }
        }
    }
}

/// 拨号确认弹层（标题经 DialCopy.dialTitle 按样式取——settings/child「打电话给{name}」、
/// parent「拨打{name}的电话」；正文经 DialCopy.dialBody 按样式取——settings
/// 「电话号码：{phone}」、child/parent 裸号码；按钮文案自拟）
public struct DialSheet: View {
    let context: DialContext
    let onClose: () -> Void
    let onCall: () -> Void

    public init(context: DialContext, onClose: @escaping () -> Void,
                onCall: @escaping () -> Void) {
        self.context = context
        self.onClose = onClose
        self.onCall = onCall
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(DialCopy.dialTitle(style: context.style, name: context.name))
                .font(.system(size: 19, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
            Text(DialCopy.dialBody(style: context.style, phone: context.phone))
                .font(.system(size: 17, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
            HStack(spacing: 10) {
                Button(action: onClose) {
                    Text("返回")
                        .font(.system(size: 15))
                        .foregroundColor(GuardianTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .background(Capsule().fill(Color(hex: "F6F3FC")))
                }
                .accessibilityIdentifier("dial.cancel")
                Button {
                    onClose()
                    onCall()
                } label: {
                    Text("拨打")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .background(Capsule().fill(GuardianTheme.primary))
                }
                .accessibilityIdentifier("dial.confirm")
            }
        }
        .padding(20)
        // 高度贴合内容：只有 ~200pt，medium 半屏下上下各空 ~130pt（与 NoPhoneSheet 同口径）
        .sheetFitContentHeight(estimatedHeight: 210)
    }
}

/// 无号码提示弹层（标题与正文经 DialCopy 按样式取原型逐字：settings/child 标题
/// 「未设置电话号码」、parent「没有电话号码」；三种正文见 DialCopy.noPhoneMessage）
public struct NoPhoneSheet: View {
    let context: NoPhoneContext
    let onClose: () -> Void

    public init(context: NoPhoneContext, onClose: @escaping () -> Void) {
        self.context = context
        self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(DialCopy.noPhoneTitle(style: context.style))
                .font(.system(size: 19, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
            Text(DialCopy.noPhoneMessage(style: context.style, name: context.name))
                .font(.system(size: 14))
                .foregroundColor(GuardianTheme.textSecondary)
            Button(action: onClose) {
                Text("返回")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(GuardianTheme.textPurple)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
                    .background(Capsule().fill(Color(hex: "F6F3FC")))
            }
            .accessibilityIdentifier("nophone.close")
        }
        .padding(20)
        // R-48-20：高度贴合内容（原型 37 紧凑包裹 ≈21% 屏高；medium 下标题距顶 115pt、
        // 按钮下方 140pt 空白，r3 判上轮漏看）。文案保持 App 现有版本（R-48-5）。
        .sheetFitContentHeight(estimatedHeight: 170)
    }
}
