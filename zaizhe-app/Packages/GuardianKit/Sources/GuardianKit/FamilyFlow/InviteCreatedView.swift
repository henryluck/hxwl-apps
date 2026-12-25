import CoreKit
import GuardianCore
import SwiftUI

/// 创建成功与邀请页（原型 family.html `invite` 入口完整版）。
/// masked 态（未订阅/过期）：二维码与邀请码带锁遮罩，点二维码/锁标/复制行/主按钮都拉订阅页；
/// 解锁态：真二维码（点开弹层）+ 邀请码（复制）+ 分享二维码 + 分享邀请码 + 稍后邀请（进等待页）。
public struct InviteCreatedView: View {
    @ObservedObject var model: UnjoinedFlowModel
    @ObservedObject var router: AppRouter

    @State private var qrImage: UIImage?
    /// 二维码弹层载荷（测试反馈 12.22 表 row=6-1：此前 `.sheet(isPresented:)` 首帧 @State
    /// 未传播会闪现空白弹层；改 `.sheet(item:)` 由图片驱动，图在才弹、同帧到位）
    @State private var qrDialog: QRDialogPayload?
    // 分享状态（R-fam-17 单呈现不变量：本页两个 `.sheet` 分别只由 qrDialog / sharePayload
    // 驱动，任何按钮动作只置其一；「分享二维码」不再同时开二维码弹层）
    @State private var sharePayload: InviteSharePayload?

    /// 分享载荷（Identifiable；邀请码 + 是否带二维码图）
    private struct InviteSharePayload: Identifiable {
        let id = UUID()
        let code: String
        let qrImage: UIImage?
    }

    /// 二维码弹层载荷（Identifiable；图片随载荷携带，呈现时必有图）
    private struct QRDialogPayload: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    public init(model: UnjoinedFlowModel, router: AppRouter) {
        self.model = model
        self.router = router
    }

    private var familyName: String { model.familyService.snapshot?.family.name ?? "家庭" }
    private var code: String { model.familyService.snapshot?.family.inviteCode ?? "" }
    private var status: SubscriptionStatus { model.entitlement.status }
    private var display: InvitePageDisplay { InvitePageDisplay.resolve(origin: .createdPage, status: status) }
    private var isSubscribed: Bool { status == .subscribed }

    public var body: some View {
        // 最终小修 A4：二维码面尺寸要按屏宽换算（原型画布 475 CSS px），GeometryReader
        // 只提供宽度/高度参照，页面结构不变
        GeometryReader { geo in
            let shortScreen = (geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom) <= 700
            let scale = geo.size.width / 475   // 原型画布宽 475 → App pt
            let qrSide = (shortScreen ? 135.0 : 168.0) * scale   // 原型 family.html:409/:425 + V2 基准 168
            let qrPadding = 10.0 * scale
            content(qrSide: qrSide, qrPadding: qrPadding)
        }
    }

    private func content(qrSide: CGFloat, qrPadding: CGFloat) -> some View {
        ScrollView {
            VStack(spacing: 14) {
                Text(InviteCopy.stepLabel(.createdPage))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(GuardianTheme.textPurple)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 12)

                VStack(spacing: 14) {
                    IconAsset("IconHouseOutline", size: 28)   // R-48-13(08)：房子改 outline
                        .foregroundColor(GuardianTheme.primary)
                        .frame(width: 64, height: 64)
                        .background(Circle().fill(GuardianTheme.lightPurple))
                    Text(InviteCopy.heading(.createdPage))
                        .font(.system(size: 22, weight: .medium))
                        .foregroundColor(GuardianTheme.textPrimary)
                        .accessibilityIdentifier("invite.heading")
                    Text(InviteCopy.description(.createdPage, display: display, familyName: familyName))
                        .font(.system(size: 14))
                        .foregroundColor(GuardianTheme.textSecondary)
                        .multilineTextAlignment(.center)

                    switch display {
                    case .unlocked:
                        unlockedBody(qrSide: qrSide, qrPadding: qrPadding)
                    case .masked:
                        maskedBody(qrSide: qrSide, qrPadding: qrPadding)
                    }
                    Button(action: { model.laterFromCreated() }) {
                        Text(InviteCopy.laterButton)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(GuardianTheme.textPurple)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity)
                    }
                    .accessibilityIdentifier("invite.laterButton")
                }
                .padding(24)
                .background(
                    RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                        .fill(GuardianTheme.card)
                        .overlay(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                            .stroke(Color(hex: "E1D8F2"), lineWidth: 1))
                )
                .padding(.horizontal, GuardianTheme.hMargin)
                .padding(.top, 18)

                Text(InviteCopy.footnote(display))
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: "817A90"))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
            .padding(.bottom, 32)
        }
        .background(GuardianTheme.background.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("invite.root")
        // 修复轮 C-2：随「权益状态 + 邀请码」重算——`.task` 只在首次出现跑一次，遮罩态
        // return 后原地订阅解锁（fullScreenCover 底层不重建）永远拿不到真码；id 变化
        // （masked→unlocked 或码刷新）即重新生成。
        // R-48-16：遮罩态用固定占位串生成码再做原型程度的模糊——真实邀请码在未订阅
        // 锁态下不进渲染树（也无障碍标签 / 复制 / 分享不出现，见 InviteCopy.maskedQRLabel
        // 与码行「••• •••」）。id 已含 status|code，解锁 / 续订翻转时自动重生成真码。
        .task(id: "\(status.rawValue)|\(code)") {
            guard !code.isEmpty else { return }
            let content = display == .unlocked ? code : "zaizhe-masked-invite"
            qrImage = InviteQRCode.image(content: content)
        }
        // 修复轮 C-3：弹层不弹空——`.sheet(item:)` 由图片驱动呈现，qrDialog 置非 nil 的前提
        // 是 qrImage 已生成（按钮动作里 guard）；拿不到图（理论上不可达）时按钮无动作。
        .sheet(item: $qrDialog) { payload in
            InviteQRDialog(qrImage: payload.image, code: code, router: router,
                           onClosed: { qrDialog = nil })   // 本地 sheet 关闭
        }
        .sheet(item: $sharePayload) { payload in
            // 测试反馈 row=7：微信只收单张图，走按目标定制的 InviteShareSheet
            InviteShareSheet(code: payload.code, qrImage: payload.qrImage)
                .trackedLocalSheet(router)   // 本地弹层在屏登记（Task 41：警示层延后依据）
        }
    }

    // MARK: 解锁态（真码 + 分享；原型 unlockedBody）

    @ViewBuilder private func unlockedBody(qrSide: CGFloat, qrPadding: CGFloat) -> some View {
        Button {
            guard let qrImage else { return }   // C-2：拿不到图不弹空层
            qrDialog = QRDialogPayload(image: qrImage)
        } label: {
            qrTile(revealed: true, side: qrSide, padding: qrPadding)
        }
        .accessibilityIdentifier("invite.qrTile")
        Button {
            UIPasteboard.general.string = code
            router.showToast(InviteCopy.copiedToast)
        } label: {
            codeRow(codeText: InviteCopy.grouped(code), badge: InviteCopy.maskedCodeCopyLabel,
                    badgeColor: GuardianTheme.primary)
        }
        .accessibilityIdentifier("invite.codeRow")
        Button {
            // 分享二维码：只起系统分享（图片 + 标题 + 文案，原型 shareQrImage 分享图片文件）；
            // 二维码弹层的进路只有点二维码面（修复轮 C-3：不再同时置 showQRDialog）
            guard let qrImage else { return }
            sharePayload = InviteSharePayload(code: code, qrImage: qrImage)
        } label: {
            Text(InviteCopy.shareQRButton)
        }
        .buttonStyle(InvitePrimaryStyle())
        .accessibilityIdentifier("invite.shareQR")
        Button {
            sharePayload = InviteSharePayload(code: code, qrImage: nil)
        } label: {
            Text(InviteCopy.shareCodeButton)
        }
        .buttonStyle(InviteSecondaryStyle())
        .accessibilityIdentifier("invite.shareCode")
    }

    // MARK: 遮罩态（原型 mask08 / lockedBody：点二维码、锁标、复制行、主按钮都拉订阅页。
    // R-48-13(08) 样式对齐原型：真实二维码重度模糊化 + 中央白圆底 outline 挂锁；
    // 邀请码条同样加中央白圆底挂锁。结构不变（R-fam-18）：单颗开通按钮 + 待解锁徽标。）

    @ViewBuilder private func maskedBody(qrSide: CGFloat, qrPadding: CGFloat) -> some View {
        Button {
            router.presentPaywall(source: .inviteFamily(entry: .createdPage))
        } label: {
            qrTile(revealed: false, side: qrSide, padding: qrPadding)
                .overlay(centerLock(size: 40, icon: 19))
        }
        .accessibilityLabel(InviteCopy.maskedQRLabel)   // 常量串（R-48-16：锁态不出现真码）
        .accessibilityIdentifier("invite.lockVeil")
        Button {
            router.presentPaywall(source: .inviteFamily(entry: .createdPage))
        } label: {
            codeRow(codeText: "••• •••", badge: InviteCopy.maskedCodeBadge,
                    badgeColor: GuardianTheme.textSecondary)
                .overlay(centerLock(size: 32, icon: 17))
        }
        .accessibilityIdentifier("invite.codeRowLocked")
        Button {
            router.presentPaywall(source: .inviteFamily(entry: .createdPage))
        } label: {
            Text(InviteCopy.payButtonTitle(expired: status == .expired))
        }
        .buttonStyle(InvitePrimaryStyle())
        .accessibilityIdentifier("invite.payButton")
    }

    /// 中央白圆底挂锁（原型 .v43-lock-icon：白圆 + #765CC4 outline 挂锁 + 柔和投影）
    private func centerLock(size: CGFloat, icon: CGFloat) -> some View {
        IconAsset("IconLockOutline", size: icon)
            .foregroundColor(status == .expired ? GuardianTheme.sosRed : GuardianTheme.primary)
            .frame(width: size, height: size)
            .background(Circle().fill(Color.white))
            .shadow(color: Color(hex: "5C4891").opacity(0.18), radius: 8, x: 0, y: 5)
    }

    /// 邀请码行（原型 invite-code：#F6F3FC 底 + 虚线感描边；码字距 1.5 复刻 letter-spacing:.14em）
    private func codeRow(codeText: String, badge: String, badgeColor: Color) -> some View {
        HStack {
            Text(codeText)
                .font(.system(size: 22, weight: .medium))
                .kerning(1.5)
                .foregroundColor(GuardianTheme.textPrimary)
            Spacer()
            Text(badge)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(badgeColor)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(hex: "F6F3FC"))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color(hex: "E1D8F2"), lineWidth: 1))
        )
    }

    /// 二维码面（原型 invite-qr：白底圆角，基准 168×168 / 内边距 10，短屏 ≤700 规格降为
    /// 135×135——family.html:409/:425）。尺寸按「屏宽 / 475」从原型 CSS 像素换算成 pt
    ///（此前把 CSS px 当成了 pt：SE 上占屏宽约 50%，原型约 35%，r1 B-②）。
    /// `revealed: false`（遮罩态）渲染占位串生成码 + 原型程度模糊（R-48-16：码内容为
    /// 固定占位串「zaizhe-masked-invite」，真实邀请码不进渲染树；blur 2pt ≈ CSS blur(4px)
    /// @2x、opacity 0.64 同 .sealed08>img）；码未生成时（极早期一帧）回落占位图形。
    private func qrTile(revealed: Bool, side: CGFloat, padding: CGFloat) -> some View {
        Group {
            if let qrImage {
                Image(uiImage: qrImage)
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
                    .blur(radius: revealed ? 0 : 2)
                    .opacity(revealed ? 1 : 0.64)   // 原型 .sealed08>img opacity:.64
            } else {
                Image(systemName: "qrcode")
                    .font(.system(size: 64))
                    .foregroundColor(GuardianTheme.textPurple)
            }
        }
        .frame(width: side, height: side)
        .padding(padding)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(GuardianTheme.card)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color(hex: "E1D8F2"), lineWidth: 1))
        )
    }

}

// MARK: - 按钮样式（原型 flow-primary / flow-secondary 胶囊；Task 33/34 复用；
// Task 39 修复轮起 InvitePrimaryStyle 公开——壳层动态 Tab 等待卡邀请按钮复用同一类型，
// 带按压反馈；既有使用处不变）

public struct InvitePrimaryStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .medium))
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 46)
            .background(Capsule().fill(GuardianTheme.primary))
            .opacity(configuration.isPressed ? 0.9 : 1)
    }
}

struct InviteSecondaryStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .medium))
            .foregroundColor(GuardianTheme.textPurple)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 44)
            .background(Capsule().fill(GuardianTheme.lightPurple))
            .overlay(Capsule().stroke(Color(hex: "D6CBEA"), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.9 : 1)
    }
}
