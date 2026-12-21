import AuthenticationServices
import Capabilities
import CoreKit
import GuardianCore
import SwiftUI

// MARK: - Apple 登录弹层（family.html `auth` 入口逐字复刻；仅支持 Apple 登录）

/// 登录入口（决定弹层描述文案；复刻原型 `openFamilyAuth` 的四段 desc 拼接逻辑）
public enum AppleLoginEntry: Equatable {
    case create(role: FamilyRole)
    case join(role: FamilyRole, familyName: String)
    case joinCode(familyName: String)
    case joinScan
}

/// 弹层装配参数（AppRouter.case 载荷）
public struct AppleLoginContext {
    public let entry: AppleLoginEntry
    /// spec.compliance 两链接（协议页在收尾阶段实现，此前经系统浏览器打开）
    public let privacyURL: URL
    public let termsURL: URL
    public let onSignedIn: () -> Void

    public init(entry: AppleLoginEntry, privacyURL: URL, termsURL: URL,
                onSignedIn: @escaping () -> Void) {
        self.entry = entry
        self.privacyURL = privacyURL
        self.termsURL = termsURL
        self.onSignedIn = onSignedIn
    }

    /// 原型 `openFamilyAuth` 的描述文案（逐字）
    var descriptionText: String {
        switch entry {
        case .joinCode(let familyName):
            return "登录后将校验守护会员状态，并继续加入「\(familyName)」。"
        case .joinScan:
            return "登录后将校验守护会员状态，并开启扫码加入家庭。"
        case .create(let role):
            return "登录后将以\(role == .parent ? "父母" : "子女")身份创建家庭。"
        case .join(let role, let familyName):
            return "登录后将以\(role == .parent ? "父母" : "子女")身份加入「\(familyName)」。"
        }
    }
}

/// 登录弹层（底部圆角 24 白卡：Apple 账号标签 + 关闭、标题、描述、仅支持说明、
/// Apple 登录钮、错误框（抖动）、协议勾选行；勾选默认未勾选 = 原型 `v43AuthAgreed=false`）
public struct AppleLoginSheet: View {
    @State private var agreed = false
    @State private var errorText: String?
    @State private var inFlight = false
    @State private var shake: CGFloat = 0
    /// App 内协议页（收尾 Task 43：替换 Task 29 的系统浏览器打开口径）
    @State private var legalPage: LegalKind?
    private let account: AccountService
    private let context: AppleLoginContext
    private let onDismiss: () -> Void

    public init(account: AccountService, context: AppleLoginContext,
                onDismiss: @escaping () -> Void) {
        self.account = account
        self.context = context
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headRow
            Text("登录「在这儿吗」")
                .font(.system(size: 21, weight: .semibold))
                .foregroundColor(GuardianTheme.textPrimary)
                .padding(.top, 8)
            Text(context.descriptionText)
                .font(.system(size: 14))
                .foregroundColor(GuardianTheme.textSecondary)
                .lineSpacing(4)
                .padding(.top, 6)
                .padding(.bottom, 18)
            onlyAppleNotice   // R-48-5 保留（交互稿 family.html:1484 有此说明框）
            appleButtonContainer
                .padding(.top, 14)
            if let errorText {
                errorBox(errorText)
                    .padding(.top, 10)
            }
            consentRow
                .padding(.top, 14)
                .padding(.bottom, 22)
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GuardianTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 24))
        // R-48-11（07）：弹层以带 detent 的底部弹层呈现——底层「选择身份」页保持可见
        // 并被系统压暗（替换原「整屏均匀灰遮罩」自绘），高度取内容比例（弹层比
        // 原型多一块保留的隐私说明框，0.55 ≈ 原型比例 + 说明框）
        .presentationDetents([.fraction(0.55)])
        .presentationDragIndicator(.hidden)
        .sheet(item: Binding(
            get: { legalPage },
            set: { legalPage = $0 })) { kind in
            LegalPageSheet(kind: kind, onClose: { legalPage = nil })
        }
    }

    // MARK: 头行（pay/family 原型 `.v43-auth-head`：左标签、右圆形关闭）

    private var headRow: some View {
        HStack {
            Text("Apple 账号")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(GuardianTheme.textPurple)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(GuardianTheme.background)
                .clipShape(Capsule())
            Spacer()
            Button(action: onDismiss) {
                Text("×")
                    .font(.system(size: 18))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .frame(width: 32, height: 32)
                    .background(Color(hex: "F5F2FA"))
                    .clipShape(Circle())
            }
            .accessibilityIdentifier("auth.closeButton")
        }
    }

    /// 仅支持 Apple 登录说明（原型 `.v43-legal-box` 文案逐字）
    private var onlyAppleNotice: some View {
        Text("在这儿吗仅支持通过 Apple 登录。我们仅在您明确授权的范围内收集必要信息，保护全家隐私安全。")
            .font(.system(size: 13))
            .foregroundColor(Color(hex: "4C455E"))   // 原型色，无对应令牌
            .lineSpacing(4)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color(hex: "F8F5FD"))   // 原型色，无对应令牌
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(hex: "E8E0F5"), lineWidth: 1))   // 原型色，无对应令牌
    }

    // MARK: Apple 登录钮（原型 `.v43-btn-apple`：#181424 胶囊、白字、48 高 +
    // V4.11 审核稿按钮外的紫色描边圆角容器「双层样式」）

    /// 按钮组容器：黑色按钮外再包一层白底紫描边胶囊（原型 07 截图双层描边样式）。
    private var appleButtonContainer: some View {
        appleButton
            .padding(5)
            .background(Capsule().fill(GuardianTheme.card))
            .overlay(Capsule().stroke(GuardianTheme.primary, lineWidth: 2))
    }

    private var appleButton: some View {
        Group {
            if agreed {
                // 已勾选：真实 SignInWithAppleButton（系统授权框；onRequest 注入 nonce+fullName；
                // 系统按钮自带 Apple logo + 文案）
                SignInWithAppleButton(
                    .signIn,
                    onRequest: { request in
                        // onRequest 闭包参数是 let：inout 透传需经可变局部引用
                        //（ASAuthorizationAppleIDRequest 是类，变异落在同一对象上）
                        var prepared = request
                        account.prepare(&prepared)
                    },
                    onCompletion: { result in
                        handleCompletion(result)
                    }
                )
                .signInWithAppleButtonStyle(.black)
                .frame(maxWidth: .infinity, minHeight: 48)
                .clipShape(Capsule())
                // 修复轮 F3：已勾选分支与拦截钮共用同一标识符——UI 测试「勾选 → 点登录钮」
                // 两态都能定位到（SignInWithAppleButton 默认无测试标识符）
                .accessibilityIdentifier("auth.appleButton")
            } else {
                // 未勾选：同样式的占位钮拦截点击（原型：先勾选才允许登录）。
                // R-48-11（07）：按钮补 Apple logo（原型 V43_APPLE_SVG，19pt）
                Button {
                    showError("请先阅读并勾选同意《用户协议》及《隐私政策》")
                } label: {
                    HStack(spacing: 9) {
                        IconAsset("IconAppleLogoFill", size: 19)
                        Text("通过 Apple 登录")
                            .font(.system(size: 15.5, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Color(hex: "181424"))   // 原型色（Apple 黑），无对应令牌
                    .clipShape(Capsule())
                }
                .accessibilityIdentifier("auth.appleButton")
            }
        }
    }

    private func handleCompletion(_ result: Result<ASAuthorization, Error>) {
        guard !inFlight else { return }
        inFlight = true
        Task {
            defer { inFlight = false }
            do {
                _ = try await account.completeSignIn(result)
                // Task 33 修复轮 I-3：必须先 onDismiss() 再 onSignedIn()。原顺序是续接动作
                // 先置目标（如 presentScanSheet() 置 .qrScan），随后的 dismissSheet() 在同一
                // 更新周期把它清空——登录成功后扫码弹层永不出现。先请求关闭，续接再呈现；
                // 同一续接里对 presentedSheet 的两次写入由 SwiftUI 合并为一次更新（终态 =
                // 续接请求的呈现），呈现不会丢；与订阅页互斥的呈现由时序门（R-fam-16）自动
                // 延后到本 sheet 的 onDismiss 之后。不要加延迟。
                onDismiss()
                context.onSignedIn()
            } catch let error as APIError {
                showError(error.message)   // 业务提示优先服务端文案（契约 §5）
            } catch {
                showError("Apple 登录未完成，请重试")
            }
        }
    }

    // MARK: 错误框（原型 `.v43-auth-err`：#FFF4F4 红字，出现即抖动）

    private func errorBox(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5))
            .foregroundColor(Color(hex: "C23838"))   // 原型色，无对应令牌
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(Color(hex: "FFF4F4"))   // 原型色，无对应令牌
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(hex: "F5D5D5"), lineWidth: 1))   // 原型色，无对应令牌
            .modifier(PaywallShake(travel: 4, shakesPerUnit: 2, animatableData: shake))
            .accessibilityIdentifier("auth.error")
    }

    private func showError(_ text: String) {
        errorText = text
        withAnimation(.easeOut(duration: 0.28)) {
            shake += 1
        }
    }

    // MARK: 协议勾选行（原型 `.v43-consent`：勾选 + 《用户协议》及《隐私政策》）

    private var consentRow: some View {
        HStack(spacing: 2) {
            Button {
                agreed.toggle()
                if agreed { errorText = nil }   // 原型：勾选即撤下错误框
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: agreed ? "checkmark.square.fill" : "square")
                        .font(.system(size: 15))
                        .foregroundColor(agreed ? GuardianTheme.primary : GuardianTheme.textSecondary)
                    Text("我已阅读并同意")
                        .font(.system(size: 12))
                        .foregroundColor(GuardianTheme.textSecondary)
                }
            }
            .accessibilityIdentifier("auth.agreeToggle")
            legalLink(context.termsURL, title: "《用户协议》", kind: .terms)
            Text("及").font(.system(size: 12)).foregroundColor(GuardianTheme.textSecondary)
            legalLink(context.privacyURL, title: "《隐私政策》", kind: .privacy)
        }
    }

    private func legalLink(_ url: URL, title: String, kind: LegalKind) -> some View {
        Button {
            legalPage = kind
            // 收尾 Task 43：改走 App 内协议页（url 参数保留在 AppleLoginContext，暂不消费）
        } label: {
            Text(title)
                .font(.system(size: 12))
                .foregroundColor(GuardianTheme.textPurple)
                .underline()
        }
    }
}
