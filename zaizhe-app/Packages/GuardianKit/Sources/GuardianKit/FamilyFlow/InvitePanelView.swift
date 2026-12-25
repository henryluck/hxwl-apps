import CoreKit
import GuardianCore
import SwiftUI

/// 邀请面板（家庭设置/等待页/首页邀请 chip 共用；原型 `openV4InviteDialog`）。
public struct InvitePanelView: View {
    let familyName: String
    let code: String
    let memberCount: Int
    @ObservedObject var router: AppRouter
    let onClosed: () -> Void

    @State private var qrImage: UIImage?
    /// 二维码弹层载荷（测试反馈 12.22 表 row=6-1：此前 `.sheet(isPresented:)` + 按钮里
    /// 先置 qrImage 再置 bool，sheet 内容闭包首帧求值时 @State 尚未传播 → 第一次点击
    /// 渲染 nil 分支的空白弹层并立即自关（「闪现白色无内容弹框」），第二次才正常。
    /// 改 `.sheet(item:)`：呈现直接由图片驱动，图在才弹、图片与内容同帧到位。
    @State private var qrDialog: QRDialogPayload?
    // R-fam-17 单呈现不变量：本面板两个 `.sheet` 分别只由 qrDialog / sharePayload 驱动。
    // 弹层内的「分享二维码」由 InviteQRDialog 自持分享状态（嵌套呈现），不经本面板转发——
    // 原「弹层内分享 → 面板内容上的分享 sheet」竞争路径不存在。
    @State private var sharePayload: InviteSharePayload?

    /// 二维码弹层载荷（Identifiable；图片随载荷携带，呈现时必有图）
    private struct QRDialogPayload: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    public init(familyName: String, code: String, memberCount: Int,
                router: AppRouter, onClosed: @escaping () -> Void) {
        self.familyName = familyName
        self.code = code
        self.memberCount = memberCount
        self.router = router
        self.onClosed = onClosed
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(InviteCopy.panelTitle)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                Spacer()
                Button(action: onClosed) {
                    // 审核 34：关闭钮 = 浅紫白底圆 + 紫色描边圆环 + 紫 ×（此前无环、× 深灰）
                    Image(systemName: "xmark")
                        .font(.system(size: 16))
                        .foregroundColor(GuardianTheme.sheetCloseRing)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(GuardianTheme.background))
                        .overlay(Circle().stroke(GuardianTheme.sheetCloseRing, lineWidth: 1.5))
                }
                .accessibilityIdentifier("invite.panelClose")
            }
            if code.isEmpty {
                Text(InviteCopy.notOwnerMessage(familyName: familyName))
                    .font(.system(size: 14))
                    .foregroundColor(GuardianTheme.textSecondary)
            } else {
                codeCard
                Button {
                    sharePayload = InviteSharePayload(code: code, qrImage: nil)
                } label: {
                    Text(InviteCopy.panelShareCodeButton)
                }
                .buttonStyle(InvitePrimaryStyle())
                .accessibilityIdentifier("invite.panelShareCode")
                Button {
                    guard let image = InviteQRCode.image(content: code) else { return }   // 拿不到图不弹空层
                    qrDialog = QRDialogPayload(image: image)
                } label: {
                    Label(InviteCopy.panelGenerateQRButton, systemImage: "qrcode")
                }
                .buttonStyle(InviteSecondaryStyle())
                .accessibilityIdentifier("invite.panelQR")
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 20)
        .padding(.bottom, 24)
        // 测试反馈（12.22 表 row=6-2）：此前 `.medium` 固定半屏，内容只占上半 → 上下大片空白。
        // 改贴合内容高度（sheetFitContentHeight 量内容高定 detent）。
        .sheetFitContentHeight(estimatedHeight: 320)
        .background(GuardianTheme.card)
        .sheet(item: $qrDialog) { payload in
            InviteQRDialog(qrImage: payload.image, code: code, router: router,
                           onClosed: { qrDialog = nil })
        }
        .sheet(item: $sharePayload) { payload in
            // 测试反馈 row=7：微信只收单张图，走按目标定制的 InviteShareSheet
            InviteShareSheet(code: payload.code, qrImage: payload.qrImage)
                .trackedLocalSheet(router)   // 本地弹层在屏登记（Task 41：警示层延后依据）
        }
    }

    /// 分享载荷（Identifiable；邀请码 + 是否带二维码图）
    private struct InviteSharePayload: Identifiable {
        let id = UUID()
        let code: String
        let qrImage: UIImage?
    }

    /// 邀请码卡（原型 wait-code：标签 + 大码 + 复制）
    private var codeCard: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(InviteCopy.panelCodeTitle(memberCount: memberCount))
                    .font(.system(size: 12))
                    .foregroundColor(GuardianTheme.textSecondary)
                Text(InviteCopy.grouped(code))
                    .font(.system(size: 26, weight: .medium))
                    .kerning(1.2)
                    .foregroundColor(GuardianTheme.textPrimary)
            }
            Spacer()
            Button {
                UIPasteboard.general.string = code
                router.showToast(InviteCopy.copiedToast)
            } label: {
                Text(InviteCopy.panelCopyButton)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(GuardianTheme.textPurple)
            }
            .accessibilityIdentifier("invite.panelCopy")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color(hex: "F6F3FC"))
        )
    }
}
