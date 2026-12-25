import GuardianCore
import SwiftUI
import UIKit

// MARK: - 邀请分享（测试反馈 12.22 表 row=7：「不支持的分享类型，无法分享到微信」）

/// 微信分享扩展（`com.tencent.xin.sharetimeline` / `sharemessage`）只接受**单张图片**
/// 或**单个 https 链接**：混合载荷（标题 + 文案 + 自定义 scheme URL）一律报
/// 「不支持的分享类型」；纯文本、`zaizhema://` 深链也不接收。此前补 scheme 白名单
/// 与深链 URL 都没解决，因为根因在载荷类型。
///
/// 方案：按目标 Activity 定制载荷——微信只给一张合成图（二维码 + 邀请码 + 说明文字，
/// 图片分享在微信侧最稳），其余 App 保持原混合载荷（标题 / 文案 / 深链）。
public struct InviteShareSheet: UIViewControllerRepresentable {
    let code: String
    /// 可选二维码图；有则合成进分享图（「分享二维码」），无则只放邀请码（「分享邀请码」）。
    let qrImage: UIImage?

    public init(code: String, qrImage: UIImage? = nil) {
        self.code = code
        self.qrImage = qrImage
    }

    public func makeUIViewController(context: Context) -> UIActivityViewController {
        let placeholder = InviteShareImage.render(code: code, qr: qrImage) ?? UIImage()
        let controller = UIActivityViewController(
            activityItems: [WeChatImageItem(code: code, qrImage: qrImage, fallback: placeholder)],
            applicationActivities: nil)
        controller.excludedActivityTypes = [.assignToContact, .saveToCameraRoll, .addToReadingList]
        return controller
    }

    public func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// 单一 `UIActivityItemSource`：按 `activityType` 决定给什么——微信给合成图，其他给
/// 链接 / 标题 / 文案（系统分享面板会依次取 placeholderItem / subject / item）。
final class WeChatImageItem: NSObject, UIActivityItemSource {
    private let code: String
    private let qrImage: UIImage?
    private let image: UIImage
    private let url: URL?

    init(code: String, qrImage: UIImage?, fallback: UIImage) {
        self.code = code
        self.qrImage = qrImage
        self.image = InviteShareImage.render(code: code, qr: qrImage) ?? fallback
        self.url = InviteCopy.shareURL(code)
    }

    private func isWeChat(_ type: UIActivity.ActivityType?) -> Bool {
        guard let id = type?.rawValue else { return false }
        return id.contains("com.tencent.xin")
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        image
    }

    func activityViewController(_ activityViewController: UIActivityViewController,
                                itemForActivityType type: UIActivity.ActivityType?) -> Any? {
        if isWeChat(type) { return image }
        // 其他 App：链接优先（iMessage / 备忘录等按链接渲染），拿不到链接给文案
        if let url { return url }
        return InviteCopy.shareMessage(code)
    }

    func activityViewController(_ activityViewController: UIActivityViewController,
                                subjectForActivityType type: UIActivity.ActivityType?) -> String {
        isWeChat(type) ? "" : InviteCopy.shareTitle
    }

    /// 非微信目标（信息 / 邮件 / 备忘录）在链接之外再附带邀请文案
    func activityViewController(_ activityViewController: UIActivityViewController,
                                dataTypeIdentifierForActivityType type: UIActivity.ActivityType?) -> String {
        isWeChat(type) ? UTTypePNGIdentifier : UTTypeURLIdentifier
    }
}

// MARK: - 合成分享图

/// 把二维码、邀请码（三三分组）、说明文字画成一张竖版图（1080 宽），微信里长按可识别二维码。
enum InviteShareImage {
    static let width: CGFloat = 1080

    static func render(code: String, qr: UIImage?) -> UIImage? {
        let hasQR = qr != nil
        let qrSide: CGFloat = hasQR ? 620 : 0
        let qrTop: CGFloat = 120
        let codeTop: CGFloat = qrTop + qrSide + (hasQR ? 90 : 160)
        let codeHeight: CGFloat = 150
        let hintTop: CGFloat = codeTop + codeHeight + 36
        let hintHeight: CGFloat = 120
        let height: CGFloat = hintTop + hintHeight + 120

        let size = CGSize(width: width, height: height)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            // 背景：白底 + 顶部淡紫渐变（与 GuardianTheme 一致）
            UIColor.white.setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            let colors = [UIColor(red: 0.82, green: 0.76, blue: 0.96, alpha: 1).cgColor,
                          UIColor.white.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero,
                                      end: CGPoint(x: 0, y: qrTop + 80), options: [])
            }

            if let qr {
                let side = qrSide - 80
                let rect = CGRect(x: (width - side) / 2, y: qrTop + 40, width: side, height: side)
                // 白色圆角底卡，保证二维码周围有静区
                let card = CGRect(x: rect.minX - 40, y: rect.minY - 40, width: side + 80, height: side + 80)
                cg.setFillColor(UIColor.white.cgColor)
                cg.addPath(UIBezierPath(roundedRect: card, cornerRadius: 36).cgPath)
                cg.fillPath()
                cg.saveGState()
                cg.interpolationQuality = .none
                qr.draw(in: rect)
                cg.restoreGState()
            }

            // 标题
            draw("邀请加入我的家庭", at: CGRect(x: 0, y: hasQR ? 40 : 120, width: width, height: 60),
                 font: .systemFont(ofSize: 48, weight: .semibold),
                 color: UIColor(red: 0.2, green: 0.16, blue: 0.3, alpha: 1))
            // 邀请码
            draw(InviteCopy.grouped(code), at: CGRect(x: 0, y: codeTop, width: width, height: codeHeight),
                 font: .monospacedDigitSystemFont(ofSize: 120, weight: .bold),
                 color: UIColor(red: 0.46, green: 0.36, blue: 0.77, alpha: 1))
            // 说明
            draw("打开「在这儿吗」，选择「输入邀请码加入家庭」",
                 at: CGRect(x: 60, y: hintTop, width: width - 120, height: hintHeight),
                 font: .systemFont(ofSize: 38, weight: .regular),
                 color: UIColor(red: 0.45, green: 0.42, blue: 0.5, alpha: 1))
        }
    }

    private static func draw(_ text: String, at rect: CGRect, font: UIFont, color: UIColor) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        (text as NSString).draw(in: rect, withAttributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: paragraph,
        ])
    }
}

private let UTTypePNGIdentifier = "public.png"
private let UTTypeURLIdentifier = "public.url"
