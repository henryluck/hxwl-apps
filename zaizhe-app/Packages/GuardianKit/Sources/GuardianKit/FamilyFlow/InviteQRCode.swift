import CoreImage
import UIKit

// MARK: - 邀请二维码（Task 32；内容为纯 6 位数字邀请码，原型审核示例即 123456）

/// `CIQRCodeGenerator` 生成；纠错级别 M；近邻采样放大避免模糊。
public enum InviteQRCode {
    /// 生成二维码图片；内容为空或生成失败返回 nil（调用方隐藏二维码并提示）。
    public static func image(content: String, scale: CGFloat = 6) -> UIImage? {
        let data = Data(content.utf8)
        guard !data.isEmpty, let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        // 输入键用文档口径 inputMessage / inputCorrectionLevel：旧 CoreImage 对未定义键
        // 静默容忍，iOS 26 起 CIBarcode 后端在 setValue:forUndefinedKey: 直接抛
        // NSException（EXC_CRASH SIGABRT）——「message」/「correctionLevel」旧教程键不可用
        //（2026-12-20 Task 47 模拟器实测建家成功页即崩）。
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
