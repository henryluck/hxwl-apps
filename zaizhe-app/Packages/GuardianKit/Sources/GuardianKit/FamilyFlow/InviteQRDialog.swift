import CoreKit
import GuardianCore
import SwiftUI

/// 邀请二维码弹层（原型 showInvitationQR；建家成功页与邀请面板共用）。
/// R-fam-17 单呈现不变量：分享状态由弹层自持，分享 sheet 挂在弹层内容上——
/// 弹层已呈现后再呈现分享是受支持的嵌套呈现；不经 Binding 打到宿主页的 sheet
///（宿主页自己的弹层 sheet 与分享 sheet 永不同时为 true）。
public struct InviteQRDialog: View {
    let qrImage: UIImage
    let code: String
    @ObservedObject var router: AppRouter
    /// 关闭回调（Task 32 执行修正）：弹层由宿主页本地 `showQRDialog` 呈现，
    /// `router.dismissSheet()` 关不掉它（建家成功页 presentedSheet 本为 nil），
    /// 在面板里则会连面板一起关——由宿主传 `{ showQRDialog = false }`。
    let onClosed: () -> Void
    @State private var shareItems: [Any]?
    @State private var saveFailed = false

    public init(qrImage: UIImage, code: String, router: AppRouter,
                onClosed: @escaping () -> Void) {
        self.qrImage = qrImage
        self.code = code
        self.router = router
        self.onClosed = onClosed
    }

    public var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(InviteCopy.qrSheetTitle)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                Spacer()
                Button(action: onClosed) {
                    // 审核 34：关闭钮 = 浅紫白底圆 + 紫色描边圆环 + 紫 ×（与邀请面板同款）
                    Image(systemName: "xmark")
                        .font(.system(size: 16))
                        .foregroundColor(GuardianTheme.sheetCloseRing)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(GuardianTheme.background))
                        .overlay(Circle().stroke(GuardianTheme.sheetCloseRing, lineWidth: 1.5))
                }
                .accessibilityIdentifier("invite.qrClose")
            }
            Image(uiImage: qrImage)
                .resizable()
                .interpolation(.none)
                .scaledToFit()
                .frame(maxWidth: 244)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color(hex: "E1D8F2"), lineWidth: 1))
                .accessibilityLabel("家庭邀请二维码，邀请码 \(code)")
            Button {
                shareItems = [InviteCopy.shareTitle, qrImage, InviteCopy.shareMessage(code)]
            } label: {
                Text(InviteCopy.qrSheetShareButton)
            }
            .buttonStyle(InvitePrimaryStyle())
            .accessibilityIdentifier("invite.qrShare")
            Button {
                PhotoSaver.shared.save(qrImage) { [router] ok in
                    if ok {
                        router.showToast(InviteCopy.qrSavedToast)
                    } else {
                        saveFailed = true
                    }
                }
            } label: {
                Text(InviteCopy.qrSheetSaveButton)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(GuardianTheme.textPurple)
            }
            .accessibilityIdentifier("invite.qrSave")
        }
        .padding(22)
        // 测试反馈（12.22 表 row=6-2）：弹窗上下空白太多——此前固定 .medium 半屏，
        // 内容只占一小半。改 sheetFitContentHeight 贴合内容（与移出确认 / 版本信息同款）。
        .sheetFitContentHeight(estimatedHeight: 430)
        .background(GuardianTheme.card)
        .sheetOpaquePanel()   // R-48-11：嵌套本地弹层不经 RootView 宿主，实底白面板各自调用
        // 本地弹层在屏登记（Task 41：警示层 binding 的延后依据；面板里呈现时路由级
        // sheetOnScreen 已在屏，计数同增同减、语义不变）
        .trackedLocalSheet(router)
        // 分享 sheet 挂在弹层内容上（嵌套呈现）；关掉即清状态，不留粘滞 binding
        .sheet(isPresented: Binding(get: { shareItems != nil },
                                    set: { if !$0 { shareItems = nil } })) {
            if let shareItems {
                ActivityShareSheet(items: shareItems)
                    .trackedLocalSheet(router)
            }
        }
        .alert("保存失败", isPresented: $saveFailed) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("二维码图片未能保存到相册，请重试。")   // 自拟（保存失败提示）
        }
    }
}
