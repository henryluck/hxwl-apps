import UIKit

/// 头像上传前的客户端预处理（bug#8：家人头像可维护）。
///
/// 服务端只校验魔数（JPEG/PNG）与体积 ≤ 400KB，不解析像素；客户端统一**居中裁方 +
/// 缩到 512×512 + JPEG(0.8)**，再 base64 交给加密信封（信封内 base64 膨胀 4/3，
/// 512² JPEG 实测 20–80KB，远在限内）。
enum AvatarPreprocessor {
    /// 输出边长（像素）
    static let side = 512
    /// JPEG 压缩质量
    static let quality: CGFloat = 0.8
    /// 客户端硬上限（与服务端 400KB 对齐；超出视为失败而不是硬传）
    static let maxBytes = 400 * 1024

    /// 把任意图片压成 512×512 JPEG 并 base64（不带 data URL 前缀）。
    /// - Returns: base64 字符串；无法编码/超限时返回 nil（调用方提示「图片处理失败，请换一张」）。
    static func jpegBase64(_ image: UIImage) -> String? {
        guard let data = jpegData(image), data.count <= maxBytes else { return nil }
        return data.base64EncodedString()
    }

    /// 居中裁方 + 等比缩到 `side`×`side`，输出 JPEG 数据（纯 CGContext 像素级处理，
    /// 不经 UIGraphicsImageRenderer——避开 `draw(in:from:)` 的点/像素坐标差异）。
    static func jpegData(_ image: UIImage) -> Data? {
        // 归一化 EXIF 方向（手机相册照片 cgImage 常是横向的，方向信息在 UIImage 上）
        let normalized = image.imageOrientation == .up ? image : normalizeOrientation(image)
        guard let cg = normalized.cgImage else { return nil }
        let width = cg.width, height = cg.height
        guard width > 0, height > 0, let ctx = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }

        // JPEG 无 alpha：先铺白底（透明 PNG 换头像不变黑）
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        // 居中裁方（像素坐标）→ 整体铺满 512×512
        let cropSide = min(width, height)
        let crop = CGRect(x: (width - cropSide) / 2, y: (height - cropSide) / 2,
                          width: cropSide, height: cropSide)
        guard let square = cg.cropping(to: crop) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(square, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let out = ctx.makeImage() else { return nil }
        return UIImage(cgImage: out, scale: 1, orientation: .up).jpegData(compressionQuality: quality)
    }

    /// 把带 EXIF 方向的图片重绘成 .up（像素级翻转，输出尺寸不变）
    private static func normalizeOrientation(_ image: UIImage) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }
}
