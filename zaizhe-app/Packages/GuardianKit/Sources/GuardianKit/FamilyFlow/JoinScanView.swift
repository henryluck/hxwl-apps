import Capabilities
import CoreKit
import GuardianCore
import SwiftUI

/// 扫码加入家庭（原型 scan-window：取景框 + 提示 + 「手动输入邀请码」入口）。
/// 解码回调经 JoinScanContext.onDecoded（true = 已接受并关弹层；false = 内容无效，页内提示）。
public struct JoinScanView: View {
    let service: any QRScanService
    let context: JoinScanContext
    @State private var hint = "正在打开摄像头…"
    @Environment(\.dismiss) private var dismiss

    public init(service: any QRScanService, context: JoinScanContext) {
        self.service = service
        self.context = context
    }

    public var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("扫码加入家庭")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                Spacer()
                Button {
                    service.stop()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16))
                        .foregroundColor(GuardianTheme.textSecondary)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(GuardianTheme.background))
                }
                .accessibilityIdentifier("scan.close")
            }
            // 内容顶对齐（r3 回归 R3-x：WP-C 之后内容块被弹层垂直居中，large detent 下
            // 标题距顶约 115pt/高屏 160pt；参照 09「标题紧贴页面顶部」口径撑满高度、
            // 顶部对齐——提示只留一处与取景框对齐两项成果不变）
            // 取景框 overlay 在扫描视图上（原型 family.html `.scan-window`：方形窗口 +
            // 内框 inset、圆角 14、描边 2px #A997CE）。此前取景框是 ZStack 里独立的一层
            // ——Shape 无固有尺寸，会被撑到整个提案高度，而无相机占位视图约束成方形，
            // 出现「框比面板高出一截」的错位（X-扫码加入弹层体检 B 级）；overlay 与
            // 扫描视图同界，天然对齐。
            service.makeScannerView(onDecoded: handleDecoded,
                                    onHint: { hint = $0 })
                .aspectRatio(1, contentMode: .fit)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color(hex: "A997CE"), lineWidth: 2)
                        .padding(28)
                        .allowsHitTesting(false)
                )
            // 无相机（Null 服务）时占位面板内已有同一句提示，页下不再重复（X-扫码加入
            // 弹层体检 B 级「同一提示出现两次，保留一处」）；有相机时页下提示照常展示。
            if service.isAvailable {
                Text(hint)
                    .font(.system(size: 14))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("scan.hint")
            }
            Button {
                service.stop()
                context.onManualInput()
            } label: {
                Text("手动输入邀请码")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(GuardianTheme.textPurple)
            }
            .accessibilityIdentifier("scan.manual")
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .presentationDetents([.large])
        .background(GuardianTheme.card)
        .onDisappear { service.stop() }
        .task {
            let granted = await service.requestAccess()
            // 第二轮修复 Minor-B：授权回调可能晚于 sheet 关闭（权限弹窗还开着时用户关掉
            // 扫码层，.task 随视图消失被取消）——sheet 已关则不重启取景、不改页内状态，
            // 否则会在 onDisappear 的 stop() 之后又把会话拉起来且无人再关。
            guard !Task.isCancelled else { return }
            if granted {
                // Task 33 修复轮（相机首用授权窗口）：授权成功后显式启动取景——
                // makeScannerView 在 body 求值时先于本 task 配置会话，首用授权弹窗期间的
                // 配置/启动会失败，此前靠 hint 变化触发的重渲染副作用「碰巧」重启，时序脆弱。
                service.start()
            }
            // M-3：拒绝态文案是对原型「摄像头未开启，可选择二维码图片或手动输入。」的
            // 有意调整（产品不做从图片识别，删去图片选项），非逐字。
            hint = granted ? "将家人的邀请二维码放入框内"   // 原型 scanHint
                           : "摄像头未开启，可手动输入邀请码。"
        }
    }

    private func handleDecoded(_ raw: String) {
        if context.onDecoded(raw) {
            service.stop()
            dismiss()
        } else {
            hint = "这不是有效的家庭邀请码，请换一张二维码。"   // 原型 applyScan 兜底文案
        }
    }
}
